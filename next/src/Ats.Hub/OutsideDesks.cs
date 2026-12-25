using System.Net;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using Ats.Core;

namespace Ats.Hub;

/// <summary>
/// The tech desks' folder in the ATS-Next shared drive, with this desk's own Google sign-in (Connections, with Drive
/// allowed). Files are only ever added: nothing is changed, moved or deleted.
/// </summary>
public sealed partial class Outside
{
    const string DriveRoot = "https://www.googleapis.com/drive/v3", DriveUpload = "https://www.googleapis.com/upload/drive/v3";
    const string AllDrives = "supportsAllDrives=true&includeItemsFromAllDrives=true";
    /// <summary>Bigger than this goes up in a resumable upload.</summary>
    const int OneGo = 4_000_000;

    async Task<T> OnDrive<T>(Func<string, Task<T>> f)
    {
        if (_google == null) throw new DeskException("This desk isn't signed in to Google (Settings, Connections).");
        if (!_keys.GoogleDrive) throw new DeskException("This desk's Google sign-in didn't allow Drive. Sign in to Google again in Connections, and tick Drive on Google's page.");
        await _one.WaitAsync();
        try { return await f(await GoogleToken()); }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException) { throw new DeskException("Google Drive can't be reached. Check the internet connection.", true); }
        catch (OutsideException e) { throw new DeskException(e.Message); }
        finally { _one.Release(); }
    }

    async Task<(JsonElement Json, HttpResponseMessage Answer)> DriveSend(HttpRequestMessage q, string token)
    {
        q.Headers.Authorization = new("Bearer", token);
        var r = await _drive.SendAsync(q);
        if (r.StatusCode is HttpStatusCode.Unauthorized or HttpStatusCode.Forbidden or HttpStatusCode.NotFound)
            throw new DeskException($"Google Drive refused ({(int)r.StatusCode}): this desk's Google account needs to be added to the group's folder, and Drive allowed at sign-in.");
        if ((int)r.StatusCode >= 500 || r.StatusCode == HttpStatusCode.TooManyRequests) throw new DeskException($"Google Drive is busy ({(int)r.StatusCode}). It is tried again in a minute.", true);
        if (!r.IsSuccessStatusCode) throw new DeskException($"Google Drive answered {(int)r.StatusCode} {r.ReasonPhrase}.");
        if (q.RequestUri!.Query.Contains("alt=media", StringComparison.Ordinal)) return (default, r);
        var text = await r.Content.ReadAsStringAsync();
        using var doc = JsonDocument.Parse(text == "" ? "{}" : text);
        return (doc.RootElement.Clone(), r);
    }

    static DeskFile FileOf(JsonElement f) => new(S(f, "id"), S(f, "name"), S(f, "createdTime"));
    static string Esc(string v) => Uri.EscapeDataString(v);

    /// <summary>
    /// The group's folder, limited access, in the ATS-Next drive, shared with the techs' accounts (they must be members of
    /// the drive). One there already of that name is used.
    /// </summary>
    public Task<(string Folder, string Text)> MakeDeskFolder(string name, IReadOnlyList<string> shareWith) => OnDrive(async token =>
    {
        name = name.Trim();
        if (name == "" || name.Contains('\'') || name.Contains('\\')) throw new DeskException("Give the folder a name without quotes or backslashes.");
        if (shareWith.FirstOrDefault(x => !x.Contains('@')) is { } bad) throw new DeskException($"{bad} isn't an email address.");
        async Task<JsonElement> Call(HttpMethod m, string url, object? body = null)
        {
            using var q = new HttpRequestMessage(m, url) { Content = body == null ? null : System.Net.Http.Json.JsonContent.Create(body) };
            return (await DriveSend(q, token)).Json;
        }
        var drives = Items(await Call(HttpMethod.Get, $"{DriveRoot}/drives?pageSize=10&q={Esc("name = 'ATS-Next'")}"), "drives").ToList();
        if (drives.Count != 1) throw new DeskException(drives.Count == 0 ? "There is no shared drive called ATS-Next that this account can see." : "There is more than one shared drive called ATS-Next.");
        var drive = S(drives[0], "id");
        var id = Items(await Call(HttpMethod.Get, $"{DriveRoot}/files?corpora=drive&{AllDrives}&driveId={drive}&fields=files(id)&q={Esc($"name = '{name}' and mimeType = 'application/vnd.google-apps.folder' and '{drive}' in parents and trashed = false")}"), "files").Select(f => S(f, "id")).FirstOrDefault() ?? "";
        var made = id == "";
        if (made) id = S(await Call(HttpMethod.Post, $"{DriveRoot}/files?supportsAllDrives=true&fields=id", new { name, mimeType = "application/vnd.google-apps.folder", parents = new[] { drive } }), "id");
        await Call(HttpMethod.Patch, $"{DriveRoot}/files/{id}?supportsAllDrives=true&fields=id", new { inheritedPermissionsDisabled = true });
        foreach (var who in shareWith) await Call(HttpMethod.Post, $"{DriveRoot}/files/{id}/permissions?supportsAllDrives=true&sendNotificationEmail=false", new { type = "user", role = "writer", emailAddress = who.Trim() });
        return (id, $"{(made ? "Made" : "Used")} the folder {name} in the ATS-Next drive, with limited access{(shareWith.Count == 0 ? "" : $", shared with {string.Join(", ", shareWith)}")}.");
    });

    /// <summary>The folder is there and this desk can open it.</summary>
    public Task<string> DeskFolderName(string folder) => OnDrive(async token =>
    {
        using var q = new HttpRequestMessage(HttpMethod.Get, $"{DriveRoot}/files/{Esc(folder)}?supportsAllDrives=true&fields=id,name,mimeType");
        var f = (await DriveSend(q, token)).Json;
        if (S(f, "mimeType") != "application/vnd.google-apps.folder") throw new DeskException("That link isn't a folder.");
        return S(f, "name");
    });

    public Task<(List<DeskFile> Files, DateTimeOffset Now)> DeskList(string folder, string kind, string from) => OnDrive(async token =>
    {
        var files = new List<DeskFile>(); var page = ""; DateTimeOffset now = DateTimeOffset.UtcNow;
        var q = $"'{folder}' in parents and trashed = false and appProperties has {{ key='atsKind' and value='{kind}' }}" + (from == "" ? "" : $" and createdTime >= '{from}'");
        do
        {
            using var m = new HttpRequestMessage(HttpMethod.Get, $"{DriveRoot}/files?corpora=allDrives&{AllDrives}&pageSize=1000&orderBy=createdTime&fields=nextPageToken,files(id,name,createdTime)&q={Esc(q)}{(page == "" ? "" : $"&pageToken={Esc(page)}")}");
            var (json, answer) = await DriveSend(m, token);
            using (answer) { if (answer.Headers.Date is { } d) now = d; }
            files.AddRange(Items(json, "files").Select(FileOf));
            page = S(json, "nextPageToken");
        } while (page != "");
        return (files, now);
    });

    public Task<byte[]> DeskRead(DeskFile file) => OnDrive(async token =>
    {
        using var q = new HttpRequestMessage(HttpMethod.Get, $"{DriveRoot}/files/{Esc(file.Id)}?alt=media&supportsAllDrives=true");
        var (_, r) = await DriveSend(q, token);
        using (r) return await r.Content.ReadAsByteArrayAsync();
    });

    /// <summary>The oldest files of one kind this desk made before that time, a few at a time.</summary>
    public Task<List<DeskFile>> DeskMine(string folder, string kind, string desk, string before, int max) => OnDrive(async token =>
    {
        var q = $"'{folder}' in parents and trashed = false and appProperties has {{ key='atsKind' and value='{kind}' }} and appProperties has {{ key='atsDesk' and value='{desk}' }} and createdTime < '{before}'";
        using var m = new HttpRequestMessage(HttpMethod.Get, $"{DriveRoot}/files?corpora=allDrives&{AllDrives}&pageSize={max}&orderBy=createdTime&fields=files(id,name,createdTime)&q={Esc(q)}");
        var (json, answer) = await DriveSend(m, token); answer.Dispose();
        return Items(json, "files").Select(FileOf).ToList();
    });

    /// <summary>Into the shared drive's trash, where it can be put back for 30 days. Only ever a file this desk made, and no longer needed.</summary>
    public Task DeskTrash(DeskFile file) => OnDrive(async token =>
    {
        using var m = new HttpRequestMessage(HttpMethod.Patch, $"{DriveRoot}/files/{Esc(file.Id)}?supportsAllDrives=true&fields=id") { Content = new StringContent("""{"trashed":true}""", Encoding.UTF8, "application/json") };
        var (_, answer) = await DriveSend(m, token); answer.Dispose();
        return 0;
    });

    public Task<DeskFile> DeskWrite(string folder, string kind, string desk, string name, byte[] body) => OnDrive(async token =>
    {
        var meta = JsonSerializer.Serialize(new { name, parents = new[] { folder }, mimeType = "application/octet-stream", appProperties = new Dictionary<string, string> { ["atsKind"] = kind, ["atsDesk"] = desk } });
        const string fields = "fields=id,name,createdTime";
        if (body.Length <= OneGo)
        {
            var parts = new MultipartContent("related", "ats" + Guid.NewGuid().ToString("N"));
            parts.Add(new StringContent(meta, Encoding.UTF8, "application/json"));
            parts.Add(new ByteArrayContent(body) { Headers = { ContentType = new MediaTypeHeaderValue("application/octet-stream") } });
            using var q = new HttpRequestMessage(HttpMethod.Post, $"{DriveUpload}/files?uploadType=multipart&supportsAllDrives=true&{fields}") { Content = parts };
            var (json, r) = await DriveSend(q, token); r.Dispose();
            return FileOf(json);
        }
        using var start = new HttpRequestMessage(HttpMethod.Post, $"{DriveUpload}/files?uploadType=resumable&supportsAllDrives=true&{fields}") { Content = new StringContent(meta, Encoding.UTF8, "application/json") };
        var (_, began) = await DriveSend(start, token);
        var at = began.Headers.Location ?? throw new DeskException("Google Drive didn't say where to send the file.");
        began.Dispose();
        using var put = new HttpRequestMessage(HttpMethod.Put, at) { Content = new ByteArrayContent(body) { Headers = { ContentType = new MediaTypeHeaderValue("application/octet-stream") } } };
        var (done, end) = await DriveSend(put, token); end.Dispose();
        return FileOf(done);
    });
}

/// <summary>The group's folder, through this desk's Google sign-in.</summary>
public sealed class DriveDeskFolder(Outside outside, string folder) : IDeskFolder
{
    public Task<(List<DeskFile> Files, DateTimeOffset Now)> List(string kind, string from) => outside.DeskList(folder, kind, from);
    public Task<byte[]> Read(DeskFile file) => outside.DeskRead(file);
    public Task<DeskFile> Write(string kind, string desk, string name, byte[] body) => outside.DeskWrite(folder, kind, desk, name, body);
    public Task<List<DeskFile>> Mine(string kind, string desk, string before, int max) => outside.DeskMine(folder, kind, desk, before, max);
    public Task Trash(DeskFile file) => outside.DeskTrash(file);
}
