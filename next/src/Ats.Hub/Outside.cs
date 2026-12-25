using System.Globalization;
using System.Net;
using System.Net.Http.Headers;
using System.Runtime.Versioning;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Ats.Core;

namespace Ats.Hub;

/// <summary>A request the read-only lock stopped before it left this computer.</summary>
public sealed class ReadOnlyException(string why) : Exception(why);

/// <summary>
/// The lock. Every request to Google, Jamf and SolarWinds goes through here, and only reading gets out: GET, over https,
/// to the hosts that were signed in to. The one other thing let through is getting an access token, a POST to the exact
/// address for it. Anything else (a change, a move, a delete, another host, a redirect) is stopped before it is sent,
/// whatever asked for it. Nothing turns it off: the sign-ins can change things, so this is what keeps them from it.
/// </summary>
public sealed class ReadOnlyGate : DelegatingHandler
{
    readonly HashSet<string> _hosts;
    readonly Uri[] _signIns;
    int _stopped;

    public ReadOnlyGate(IEnumerable<string> readHosts, IEnumerable<Uri> signIns, HttpMessageHandler? inner = null)
        // A redirect would be followed below this, unchecked: none are.
        : base(inner ?? new SocketsHttpHandler { AllowAutoRedirect = false, PooledConnectionLifetime = TimeSpan.FromMinutes(10) })
    {
        _hosts = new(readHosts, StringComparer.OrdinalIgnoreCase);
        _signIns = [.. signIns];
    }

    /// <summary>How many requests were stopped since ATS started.</summary>
    public int Stopped => Volatile.Read(ref _stopped);

    public bool Allows(HttpMethod method, Uri u) => u.Scheme == Uri.UriSchemeHttps && u.UserInfo == "" && (
        (method == HttpMethod.Get && _hosts.Contains(u.Host))
        || (method == HttpMethod.Post && u.Query == "" && _signIns.Any(s => Uri.Compare(s, u, UriComponents.SchemeAndServer | UriComponents.Path, UriFormat.Unescaped, StringComparison.OrdinalIgnoreCase) == 0)));

    protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage q, CancellationToken ct)
    {
        if (!Allows(q.Method, q.RequestUri!))
        {
            Interlocked.Increment(ref _stopped);
            throw new ReadOnlyException($"Read-only: ATS didn't send {q.Method} {q.RequestUri!.Host}{q.RequestUri.AbsolutePath}.");
        }
        return base.SendAsync(q, ct);
    }

    protected override HttpResponseMessage Send(HttpRequestMessage q, CancellationToken ct) => throw new NotSupportedException();
}

/// <summary>
/// The station's own sign-ins, read from its data folder as it saved them (17-Google.ps1, 26-Jamf.ps1, 44-SolarWinds.ps1):
/// encrypted for this Windows user on this PC, so they open only here. They are read, never written, copied or shown, and
/// the station keeps working with them as before. Of Jamf's, the update client's secret is opened only when sending to
/// Jamf is unlocked (Program.cs), which this build never is.
/// </summary>
public sealed class StationSignIns(string folder, string? clientFolder = null)
{
    public const string GoogleFile = "google-signin.dat", JamfFile = "jamf-signin.dat", SolarWindsFile = "solarwinds-signin.dat";
    static readonly string[] Files = [GoogleFile, JamfFile, SolarWindsFile];

    public sealed record GoogleKey(string ClientId, string ClientSecret, Uri TokenUri, string RefreshToken, string Account);
    public sealed record JamfKey(Uri Url, string ClientId, string Secret);
    public sealed record SolarWindsKey(Uri Api, string Token);

    public string Folder => folder;
    /// <summary>The old station's data folder, to bring its sign-ins over from ("" none).</summary>
    public string OldFolder { get; set; } = "";
    public bool Found => Directory.Exists(folder);

    static readonly Uri GoogleToken = new("https://oauth2.googleapis.com/token");

    public GoogleKey? Google()
    {
        var file = Read("google-signin.dat"); if (file == null) return null;
        var client = Directory.Exists(clientFolder ?? folder) ? Directory.GetFiles(clientFolder ?? folder, "client_secret*.json").Order(StringComparer.Ordinal).FirstOrDefault() : null;
        if (client == null) return null;
        using var c = JsonDocument.Parse(ReadText(client));
        if (!c.RootElement.TryGetProperty("installed", out var i)) return null;
        // Only Google's own address: a client file can't send the sign-in anywhere else.
        var token = i.TryGetProperty("token_uri", out var t) && t.GetString() is { Length: > 0 } s ? new Uri(s) : GoogleToken;
        if (token != GoogleToken) return null;
        var refresh = Open(Get(file, "Token")); if (refresh == "") return null;
        return new(Get(i, "client_id"), Get(i, "client_secret"), token, refresh, Get(file, "Email"));
    }

    public JamfKey? Jamf()
    {
        var file = Read("jamf-signin.dat"); if (file == null) return null;
        var url = Get(file, "Url").Trim().TrimEnd('/');
        if (!url.StartsWith("https://", StringComparison.OrdinalIgnoreCase) || !Uri.TryCreate(url, UriKind.Absolute, out var u)) return null;
        var secret = Open(Get(file, "Secret")); var id = Get(file, "ClientId");
        return secret == "" || id == "" ? null : new(u, id, secret);
    }

    /// <summary>The update client (Setup > Jamf sign-in's second client), on the same Jamf.</summary>
    public JamfKey? JamfWrite()
    {
        var file = Read("jamf-signin.dat"); if (file == null || Jamf() is not { } read) return null;
        var id = Get(file, "WriteClientId"); if (id == "") return null;
        var secret = Open(Get(file, "WriteSecret"));
        return secret == "" ? null : new(read.Url, id, secret);
    }

    public SolarWindsKey? SolarWinds()
    {
        var file = Read("solarwinds-signin.dat"); if (file == null) return null;
        var api = Get(file, "Api").Trim().TrimEnd('/');
        if (!api.StartsWith("https://", StringComparison.OrdinalIgnoreCase) || !Uri.TryCreate(api, UriKind.Absolute, out var u)) return null;
        var token = Open(Get(file, "Token"));
        return token == "" ? null : new(u, token);
    }

    // ------------------------------------------------------------ ATS-Next's own (Connections)

    /// <summary>Who or what each is signed in as, and when: never a secret.</summary>
    public (string Who, string At) About(string file) { var f = Read(file); return (Get(f, file == GoogleFile ? "Email" : file == JamfFile ? "Url" : "Api"), Get(f, "At")); }
    public bool HasWriteClient => Get(Read(JamfFile), "WriteClientId") != "";

    /// <summary>Google: the account and the permission it gave (kept encrypted for this Windows user on this PC).</summary>
    [SupportedOSPlatform("windows")]
    public void SaveGoogle(string email, string refresh, DateTimeOffset at, bool drive = false) => Write(GoogleFile, new() { ["Email"] = email, ["Token"] = Close(refresh), ["At"] = Stamp(at), ["Drive"] = drive ? "yes" : "" });
    /// <summary>Whether the Google sign-in allowed Drive (Add a school's folder and Sheet).</summary>
    public bool GoogleDrive => Get(Read(GoogleFile), "Drive") == "yes";

    /// <summary>Jamf: the address, the read-only client and, if given, the update client. Secrets left empty keep the ones there for the same client.</summary>
    [SupportedOSPlatform("windows")]
    public void SaveJamf(string url, string clientId, string secret, string writeClientId, string writeSecret, DateTimeOffset at)
    {
        url = url.Trim().TrimEnd('/');
        if (!url.StartsWith("https://", StringComparison.OrdinalIgnoreCase) || !Uri.TryCreate(url, UriKind.Absolute, out var u) || u.Host == "") throw new RefusedException("Give Jamf's address, starting with https://");
        var old = Read(JamfFile); var same = Get(old, "Url").Trim().TrimEnd('/').Equals(url, StringComparison.OrdinalIgnoreCase);
        string Keep(string given, string idNow, string idField, string secretField) => given != "" ? Close(given) : same && Get(old, idField) == idNow && idNow != "" ? Get(old, secretField) : "";
        clientId = clientId.Trim(); writeClientId = writeClientId.Trim();
        var read = Keep(secret.Trim(), clientId, "ClientId", "Secret");
        if (clientId == "" || read == "") throw new RefusedException("Give the read-only client's ID and secret.");
        var write = writeClientId == "" ? "" : Keep(writeSecret.Trim(), writeClientId, "WriteClientId", "WriteSecret");
        if (writeClientId != "" && write == "") throw new RefusedException("Give the update client's secret too, or leave its ID empty.");
        Write(JamfFile, new() { ["Url"] = url, ["ClientId"] = clientId, ["Secret"] = read, ["WriteClientId"] = writeClientId, ["WriteSecret"] = write, ["At"] = Stamp(at) });
    }

    [SupportedOSPlatform("windows")]
    public void SaveSolarWinds(string api, string token, DateTimeOffset at)
    {
        api = api.Trim().TrimEnd('/');
        if (!api.StartsWith("https://", StringComparison.OrdinalIgnoreCase) || !Uri.TryCreate(api, UriKind.Absolute, out var u) || u.Host == "") throw new RefusedException("Give SolarWinds' API address, starting with https://");
        if (token.Trim() == "") throw new RefusedException("Give the API token.");
        Write(SolarWindsFile, new() { ["Api"] = api, ["Token"] = Close(token.Trim()), ["At"] = Stamp(at) });
    }

    /// <summary>Signs out: the file goes, and with it the secret.</summary>
    public void Remove(string file) { if (Files.Contains(file) && File.Exists(Path.Combine(folder, file))) File.Delete(Path.Combine(folder, file)); }

    /// <summary>
    /// When a tech asks (Connections), while ATS-Next has none of its own: the old station's sign-ins are copied as they are (they open only for this
    /// Windows user on this PC, here as there). The Google client file comes too when there isn't one beside the database.
    /// Returns what was brought.
    /// </summary>
    public List<string> BringOver(string from)
    {
        if (!Directory.Exists(from) || Files.Any(f => File.Exists(Path.Combine(folder, f)))) return [];
        var got = new List<string>();
        foreach (var f in Files.Where(f => File.Exists(Path.Combine(from, f))))
        {
            Directory.CreateDirectory(folder);
            File.WriteAllText(Path.Combine(folder, f), ReadText(Path.Combine(from, f)));
            got.Add(f == GoogleFile ? "Google" : f == JamfFile ? "Jamf" : "SolarWinds");
        }
        var here = clientFolder ?? folder;
        if (got.Contains("Google") && Directory.Exists(here) && Directory.GetFiles(here, "client_secret*.json").Length == 0 && Directory.GetFiles(from, "client_secret*.json").Order(StringComparer.Ordinal).FirstOrDefault() is { } c)
            File.Copy(c, Path.Combine(here, Path.GetFileName(c)));
        return got;
    }

    static string Stamp(DateTimeOffset at) => at.UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ssZ", System.Globalization.CultureInfo.InvariantCulture);

    void Write(string name, Dictionary<string, string> values)
    {
        Directory.CreateDirectory(folder);
        var path = Path.Combine(folder, name); var temp = path + ".new";
        File.WriteAllText(temp, JsonSerializer.Serialize(values));
        File.Move(temp, path, true);
    }

    JsonElement? Read(string name)
    {
        var path = Path.Combine(folder, name);
        if (!File.Exists(path)) return null;
        try { using var doc = JsonDocument.Parse(ReadText(path)); return doc.RootElement.Clone(); }
        catch (Exception e) when (e is JsonException or IOException or UnauthorizedAccessException) { return null; }
    }

    /// <summary>Without locking it: the station may have it open.</summary>
    static string ReadText(string path)
    {
        using var f = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
        using var r = new StreamReader(f, Encoding.UTF8, true);
        return r.ReadToEnd();
    }

    static string Get(JsonElement? e, string name) => e is { ValueKind: JsonValueKind.Object } o && o.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString()! : "";

    /// <summary>What PowerShell's ConvertFrom-SecureString wrote: DPAPI for this Windows user, as hex, of UTF-16 text.</summary>
    static string Open(string hex)
    {
        if (hex == "" || !OperatingSystem.IsWindows()) return "";
        try { return Dpapi(Convert.FromHexString(hex)); }
        catch (Exception e) when (e is FormatException or CryptographicException) { return ""; }
    }

    [SupportedOSPlatform("windows")]
    static string Dpapi(byte[] b) => Encoding.Unicode.GetString(ProtectedData.Unprotect(b, null, DataProtectionScope.CurrentUser));

    /// <summary>For the tests: a value as the station saves it.</summary>
    [SupportedOSPlatform("windows")]
    internal static string Close(string text) => Convert.ToHexString(ProtectedData.Protect(Encoding.Unicode.GetBytes(text), null, DataProtectionScope.CurrentUser));
}

/// <summary>
/// What Google, Jamf and SolarWinds say about one device right now, beside what ATS has. Read-only (ReadOnlyGate): the
/// new version looks, and never sends.
/// </summary>
public sealed partial class Outside
{
    public sealed record Field(string Name, string Theirs, string Ours);
    /// <summary>Recent: who signed in to it lately, newest first (Google only). Shown, never kept.</summary>
    /// <summary>Flags: what doesn't add up (Jamf only), shown as warnings.</summary>
    public sealed record Answer(string System, string State, string Note, List<Field> Fields, List<string>? Recent = null, List<string>? Flags = null);
    /// <summary>What ATS has about the device, to set beside theirs.</summary>
    public sealed record Ours(string Serial, string Asset, string Type, string Holder, string School, string Condition = "");

    readonly StationSignIns _keys;
    // Read again after a sign-in or sign-out on Connections (Reload).
    StationSignIns.GoogleKey? _google;
    StationSignIns.JamfKey? _jamf;
    StationSignIns.SolarWindsKey? _sw;
    StationSignIns.JamfKey? _jamfWriteKey;
    HttpClient _http = null!, _write = null!, _swWrite = null!, _jamfWrite = null!, _drive = null!;
    readonly HttpMessageHandler? _inner;
    readonly bool _sendToGoogle, _sendToSolarWinds, _sendToJamf;
    public StationSignIns Keys => _keys;
    public ReadOnlyGate Gate { get; private set; } = null!;
    /// <summary>The separate lock for the one change to Google there is (GoogleSend.cs).</summary>
    public GoogleWriteGate Writes { get; private set; } = null!;
    public bool GoogleLinked => _google != null;
    /// <summary>The same for SolarWinds: status, site and Service Date only.</summary>
    public SolarWindsWriteGate SolarWindsWrites { get; private set; } = null!;
    public bool SolarWindsLinked => _sw != null;
    /// <summary>The same for Jamf: an iPad's or Mac's asset tag, username, building, room and PO number only.</summary>
    public JamfWriteGate JamfWrites { get; private set; } = null!;
    public bool JamfLinked => _jamf != null;
    (string Token, DateTimeOffset Until)? _googleAccess, _jamfAccess, _jamfWriteAccess;
    (List<string> Names, DateTimeOffset At)? _jamfBuildings;
    readonly SemaphoreSlim _one = new(1, 1);

    internal Outside(StationSignIns keys, HttpMessageHandler? inner = null, bool sendToGoogle = false, bool sendToSolarWinds = false, bool sendToJamf = false)
    {
        (_keys, _inner, _sendToGoogle, _sendToSolarWinds, _sendToJamf) = (keys, inner, sendToGoogle, sendToSolarWinds, sendToJamf);
        Load();
    }

    /// <summary>After a sign-in or sign-out: the sign-ins are read again, and nothing in flight is cut off.</summary>
    public async Task Reload()
    {
        await _one.WaitAsync();
        try { (_googleAccess, _jamfAccess, _jamfWriteAccess, _jamfBuildings) = (null, null, null, null); Load(); }
        finally { _one.Release(); }
    }

    void Load()
    {
        var (keys, inner, sendToGoogle, sendToSolarWinds, sendToJamf) = (_keys, _inner, _sendToGoogle, _sendToSolarWinds, _sendToJamf);
        (_google, _jamf, _sw, _jamfWriteKey) = (null, null, null, null);
        if (keys.Found) (_google, _jamf, _sw) = (keys.Google(), keys.Jamf(), keys.SolarWinds());
        var hosts = new List<string>(); var signIns = new List<Uri>();
        if (_google != null) { hosts.Add("admin.googleapis.com"); signIns.Add(_google.TokenUri); }
        if (_jamf != null) { hosts.Add(_jamf.Url.Host); signIns.Add(new Uri(_jamf.Url, "/api/oauth/token")); }
        if (_sw != null) hosts.Add(_sw.Api.Host);
        Gate = new ReadOnlyGate(hosts, signIns, inner);
        _http = new HttpClient(Gate) { Timeout = TimeSpan.FromSeconds(20) };
        Writes = new GoogleWriteGate(sendToGoogle && _google != null, inner);
        _write = new HttpClient(Writes) { Timeout = TimeSpan.FromSeconds(20) };
        SolarWindsWrites = new SolarWindsWriteGate(sendToSolarWinds && _sw != null, _sw?.Api.Host ?? "", inner);
        _swWrite = new HttpClient(SolarWindsWrites) { Timeout = TimeSpan.FromSeconds(20) };
        if (sendToJamf && _jamf != null) _jamfWriteKey = keys.JamfWrite();
        JamfWrites = new JamfWriteGate(_jamfWriteKey != null, _jamf?.Url.Host ?? "", inner);
        _jamfWrite = new HttpClient(JamfWrites) { Timeout = TimeSpan.FromSeconds(20) };
        _drive = new HttpClient(new DriveGate(inner)) { Timeout = TimeSpan.FromSeconds(30) };
    }

    /// <summary>Which are linked, for the screen.</summary>
    public object Status => new
    {
        folder = _keys.Folder, found = _keys.Found,
        google = _google != null, jamf = _jamf != null, solarWinds = _sw != null, stopped = Gate.Stopped,
    };

    public async Task<List<Answer>> Look(Ours d)
    {
        await _one.WaitAsync();
        try
        {
            var type = d.Type.ToLowerInvariant();
            var apple = type.Contains("ipad") || type.Contains("mac") || type.Contains("iphone");
            var list = new List<Answer>();
            if (!apple) list.Add(await Safely("Google", _google != null, () => Google(d)));
            if (!type.Contains("chromebook")) list.Add(await Safely("Jamf", _jamf != null, () => Jamf(d, type)));
            list.Add(await Safely("SolarWinds", _sw != null, () => SolarWinds(d)));
            return list;
        }
        finally { _one.Release(); }
    }

    async Task<Answer> Safely(string system, bool linked, Func<Task<Answer>> look)
    {
        if (!linked) return new(system, "not linked", _keys.Found ? $"ATS-Next isn't signed in to {system} on this PC (Settings, Connections), or its sign-in can't be opened by this Windows user." : $"The station's data folder wasn't found ({_keys.Folder}).", []);
        try { return await look(); }
        catch (ReadOnlyException e) { return new(system, "stopped", e.Message, []); }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException) { return new(system, "error", $"{system} can't be reached: {e.Message}", []); }
        catch (Exception e) when (e is JsonException or KeyNotFoundException or InvalidOperationException or FormatException) { return new(system, "error", $"{system}'s answer couldn't be read.", []); }
        catch (OutsideException e) { return new(system, "error", e.Message, []); }
    }

    sealed class OutsideException(string why) : Exception(why);

    static Field F(string name, string theirs, string ours = "") => new(name, theirs, ours);
    static string S(JsonElement e, params string[] path)
    {
        foreach (var p in path) { if (e.ValueKind != JsonValueKind.Object || !e.TryGetProperty(p, out e)) return ""; }
        return e.ValueKind switch { JsonValueKind.String => e.GetString()!, JsonValueKind.Number => e.ToString(), JsonValueKind.True => "true", JsonValueKind.False => "false", _ => "" };
    }

    public bool GoogleDrive => _google != null && _keys.GoogleDrive;

    /// <summary>
    /// Add a school: its folder (limited access) in the ATS-Next shared drive, and an empty Sheet "ATS-Next {name}" in it,
    /// as IT made them by hand. Ones already there are used, not made twice. Shared with the office's account when one is
    /// given (it must be a member of the drive too). Nothing is deleted or moved. Returns the Sheet's link.
    /// </summary>
    public async Task<(string Link, string Text)> MakeSchoolSheet(string folder, string shareWith)
    {
        if (_google == null) throw new OutsideException("ATS-Next isn't signed in to Google (Settings, Connections).");
        if (!_keys.GoogleDrive) throw new OutsideException("ATS-Next's Google sign-in didn't allow Drive. Sign in to Google again in Connections, and tick Drive on Google's page.");
        folder = folder.Trim(); shareWith = shareWith.Trim();
        if (folder == "" || folder.Contains('\'') || folder.Contains('\\')) throw new OutsideException("Give the folder a name without quotes or backslashes.");
        await _one.WaitAsync();
        try
        {
            var token = await GoogleToken();
            const string root = "https://www.googleapis.com/drive/v3";
            async Task<JsonElement> Call(HttpMethod m, string url, object? body = null)
            {
                using var q = new HttpRequestMessage(m, url);
                q.Headers.Authorization = new("Bearer", token);
                if (body != null) q.Content = System.Net.Http.Json.JsonContent.Create(body);
                using var r = await _drive.SendAsync(q);
                var text = await r.Content.ReadAsStringAsync();
                if (r.StatusCode is HttpStatusCode.Unauthorized or HttpStatusCode.Forbidden) throw new OutsideException($"Google Drive refused ({(int)r.StatusCode}): the account needs to be a Manager of the ATS-Next drive, and Drive allowed at sign-in.");
                if (!r.IsSuccessStatusCode) throw new OutsideException($"Google Drive answered {(int)r.StatusCode} {r.ReasonPhrase}.");
                using var doc = JsonDocument.Parse(text == "" ? "{}" : text);
                return doc.RootElement.Clone();
            }
            string Q(string v) => Uri.EscapeDataString(v);
            var drives = Items(await Call(HttpMethod.Get, $"{root}/drives?pageSize=10&q={Q("name = 'ATS-Next'")}"), "drives").ToList();
            if (drives.Count != 1) throw new OutsideException(drives.Count == 0 ? "There is no shared drive called ATS-Next that this account can see." : "There is more than one shared drive called ATS-Next.");
            var drive = S(drives[0], "id");
            string Find(JsonElement list) => Items(list, "files").Select(f => S(f, "id")).FirstOrDefault() ?? "";
            const string all = "corpora=drive&includeItemsFromAllDrives=true&supportsAllDrives=true";
            var made = new List<string>();
            var folderId = Find(await Call(HttpMethod.Get, $"{root}/files?{all}&driveId={drive}&fields=files(id)&q={Q($"name = '{folder}' and mimeType = 'application/vnd.google-apps.folder' and '{drive}' in parents and trashed = false")}"));
            if (folderId == "")
            {
                folderId = S(await Call(HttpMethod.Post, $"{root}/files?supportsAllDrives=true&fields=id", new { name = folder, mimeType = "application/vnd.google-apps.folder", parents = new[] { drive } }), "id");
                made.Add($"the folder {folder}");
            }
            // Limited access: only people added to this folder open it, not every member of the drive.
            await Call(HttpMethod.Patch, $"{root}/files/{folderId}?supportsAllDrives=true&fields=id", new { inheritedPermissionsDisabled = true });
            var name = $"ATS-Next {folder}";
            var sheet = Find(await Call(HttpMethod.Get, $"{root}/files?{all}&driveId={drive}&fields=files(id)&q={Q($"name = '{name}' and mimeType = 'application/vnd.google-apps.spreadsheet' and '{folderId}' in parents and trashed = false")}"));
            if (sheet == "")
            {
                sheet = S(await Call(HttpMethod.Post, $"{root}/files?supportsAllDrives=true&fields=id", new { name, mimeType = "application/vnd.google-apps.spreadsheet", parents = new[] { folderId } }), "id");
                made.Add($"the Sheet {name}");
            }
            if (shareWith != "")
            {
                if (!shareWith.Contains('@')) throw new OutsideException("The front office's account is an email address.");
                await Call(HttpMethod.Post, $"{root}/files/{folderId}/permissions?supportsAllDrives=true&sendNotificationEmail=false", new { type = "user", role = "writer", emailAddress = shareWith });
            }
            var text = $"{(made.Count == 0 ? $"The folder {folder} and its Sheet were there already." : $"Made {string.Join(" and ", made)} in the ATS-Next drive.")} The folder has limited access{(shareWith == "" ? "" : $", and {shareWith} can edit it (it must be a member of the ATS-Next drive too)")}.";
            return ($"https://docs.google.com/spreadsheets/d/{sheet}/edit", text);
        }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException) { throw new OutsideException("Google Drive can't be reached. Check the internet connection."); }
        finally { _one.Release(); }
    }

    /// <summary>Connections' Test: one read, nothing changed. Says what came back, or throws OutsideException.</summary>
    public async Task<string> Test(string system)
    {
        await _one.WaitAsync();
        try
        {
            switch (system)
            {
                case "google":
                    if (_google == null) throw new OutsideException("ATS-Next isn't signed in to Google.");
                    { var token = await GoogleToken(); using var doc = await Get($"{ChromeOs}?projection=BASIC&maxResults=1", q => q.Headers.Authorization = new("Bearer", token)); }
                    return $"Google answered: {_google.Account} can read Chrome devices.";
                case "jamf":
                    if (_jamf == null) throw new OutsideException("ATS-Next isn't signed in to Jamf.");
                    {
                        var token = await JamfToken();
                        using var doc = await Get($"{JamfRoot}/JSSResource/buildings", q => q.Headers.Authorization = new("Bearer", token));
                        var n = doc != null && doc.RootElement.TryGetProperty("buildings", out var l) && l.ValueKind == JsonValueKind.Array ? l.GetArrayLength() : 0;
                        return $"Jamf answered: the read-only client works ({n} building{(n == 1 ? "" : "s")}).{(_keys.HasWriteClient ? " The update client is kept for when sending is unlocked." : "")}";
                    }
                case "solarwinds":
                    if (_sw == null) throw new OutsideException("ATS-Next isn't signed in to SolarWinds.");
                    { using var doc = await Get($"{_sw.Api.GetLeftPart(UriPartial.Authority)}/other_assets.json?per_page=1", SignSolarWinds); }
                    return "SolarWinds answered: the token can read assets.";
                default: throw new OutsideException("There is no such connection.");
            }
        }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException) { throw new OutsideException("It can't be reached. Check the address and the internet connection."); }
        finally { _one.Release(); }
    }

    async Task<JsonDocument?> Get(string url, Action<HttpRequestMessage> sign)
    {
        using var q = new HttpRequestMessage(HttpMethod.Get, url);
        q.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("application/json"));
        sign(q);
        using var r = await _http.SendAsync(q);
        if (r.StatusCode == HttpStatusCode.NotFound) return null;
        if (r.StatusCode is HttpStatusCode.Unauthorized or HttpStatusCode.Forbidden) throw new OutsideException($"It refused the station's sign-in ({(int)r.StatusCode}). Sign in again in Settings, Connections.");
        if (!r.IsSuccessStatusCode) throw new OutsideException($"It answered {(int)r.StatusCode} {r.ReasonPhrase}.");
        return JsonDocument.Parse(await r.Content.ReadAsStringAsync());
    }

    async Task<string> Token(Uri at, Dictionary<string, string> form, Func<(string, DateTimeOffset)?> cached, Action<(string, DateTimeOffset)> keep)
    {
        if (cached() is { } c && c.Item2 > DateTimeOffset.UtcNow) return c.Item1;
        using var q = new HttpRequestMessage(HttpMethod.Post, at) { Content = new FormUrlEncodedContent(form) };
        q.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("application/json"));
        using var r = await _http.SendAsync(q);
        using var doc = JsonDocument.Parse(await r.Content.ReadAsStringAsync());
        if (!r.IsSuccessStatusCode || S(doc.RootElement, "access_token") is not { Length: > 0 } token)
            throw new OutsideException($"The station's sign-in didn't work ({S(doc.RootElement, "error")}{(int)r.StatusCode}). Sign in again in Settings, Connections.");
        var life = doc.RootElement.TryGetProperty("expires_in", out var e) && e.TryGetInt32(out var n) && n > 0 ? n : 300;
        keep((token, DateTimeOffset.UtcNow.AddSeconds(life - 60)));
        return token;
    }

    async Task<Answer> Google(Ours d)
    {
        var k = _google!;
        var token = await Token(k.TokenUri, new() { ["client_id"] = k.ClientId, ["client_secret"] = k.ClientSecret, ["refresh_token"] = k.RefreshToken, ["grant_type"] = "refresh_token" }, () => _googleAccess, t => _googleAccess = t);
        using var doc = await Get($"https://admin.googleapis.com/admin/directory/v1/customer/my_customer/devices/chromeos?projection=FULL&maxResults=5&query={Uri.EscapeDataString("id:" + d.Serial)}",
            q => q.Headers.Authorization = new("Bearer", token));
        var hits = doc != null && doc.RootElement.TryGetProperty("chromeosdevices", out var a) ? a.EnumerateArray().Where(x => S(x, "serialNumber").Equals(d.Serial, StringComparison.OrdinalIgnoreCase)).ToList() : [];
        if (hits.Count == 0) return new("Google", "not found", $"No Chromebook with serial {d.Serial} in Google Admin.", []);
        var g = hits[0];
        return new("Google", "found", $"Signed in as {k.Account}.", [
            F("Asset ID", S(g, "annotatedAssetId"), d.Asset), F("User", S(g, "annotatedUser"), d.Holder), F("Location", S(g, "annotatedLocation"), d.School),
            F("OU", S(g, "orgUnitPath")), F("Status", S(g, "status")), F("Model", S(g, "model")), F("Last sync", S(g, "lastSync")),
        ], Recent(g));
    }

    public sealed record Chromebook(string Id, string Asset, string User);
    const string ChromeOs = "https://admin.googleapis.com/admin/directory/v1/customer/my_customer/devices/chromeos";
    Task<string> GoogleToken() { var k = _google!; return Token(k.TokenUri, new() { ["client_id"] = k.ClientId, ["client_secret"] = k.ClientSecret, ["refresh_token"] = k.RefreshToken, ["grant_type"] = "refresh_token" }, () => _googleAccess, t => _googleAccess = t); }
    static Chromebook Book(JsonElement g) => new(S(g, "deviceId"), S(g, "annotatedAssetId"), S(g, "annotatedUser"));

    /// <summary>The Chromebooks Google has with this serial, read through the read-only lock.</summary>
    public async Task<List<Chromebook>> FindChromebooks(string serial)
    {
        await _one.WaitAsync();
        try
        {
            var token = await GoogleToken();
            using var doc = await Get($"{ChromeOs}?projection=BASIC&maxResults=5&query={Uri.EscapeDataString("id:" + serial)}", q => q.Headers.Authorization = new("Bearer", token));
            return doc != null && doc.RootElement.TryGetProperty("chromeosdevices", out var a)
                ? [.. a.EnumerateArray().Where(x => S(x, "serialNumber").Equals(serial, StringComparison.OrdinalIgnoreCase) && S(x, "deviceId") != "").Select(Book)] : [];
        }
        finally { _one.Release(); }
    }

    /// <summary>
    /// Every Chromebook Google has, for the saved copy, through the read-only client. Only the fields asked for come back:
    /// no user, no recent sign-ins, no notes. All of it or nothing.
    /// </summary>
    public async Task<List<GoogleRow>> ReadAllChromebooks()
    {
        if (_google == null) throw new OutsideException("ATS-Next isn't signed in to Google on this PC (Settings, Connections).");
        await _one.WaitAsync();
        try
        {
            var token = await GoogleToken();
            var rows = new List<GoogleRow>(); var next = "";
            const string fields = "nextPageToken,chromeosdevices(deviceId,serialNumber,annotatedAssetId,annotatedLocation,model,osVersion,status,orgUnitPath,lastSync,autoUpdateThrough,autoUpdateExpiration)";
            for (var page = 0; page < 1000; page++)
            {
                using var doc = await Get($"{ChromeOs}?projection=FULL&maxResults=300&fields={Uri.EscapeDataString(fields)}{(next == "" ? "" : "&pageToken=" + Uri.EscapeDataString(next))}", q => q.Headers.Authorization = new("Bearer", token))
                    ?? throw new OutsideException("Google didn't give its list of Chromebooks. The saved copy is kept as it was.");
                foreach (var x in Items(doc.RootElement, "chromeosdevices"))
                    rows.Add(new(S(x, "deviceId"), S(x, "serialNumber").Trim(), S(x, "annotatedAssetId").Trim(), S(x, "annotatedLocation").Trim(), S(x, "model"), S(x, "osVersion"),
                        S(x, "status"), S(x, "orgUnitPath"), Iso(S(x, "lastSync")), UpdateUntil(S(x, "autoUpdateThrough"), S(x, "autoUpdateExpiration"))));
                if ((next = S(doc.RootElement, "nextPageToken")) == "") return rows;
            }
            throw new OutsideException("Google's list went on too long. The saved copy is kept as it was.");
        }
        finally { _one.Release(); }
    }

    /// <summary>The last day of updates: a date, or the older milliseconds since 1970.</summary>
    static string UpdateUntil(string through, string ms) =>
        through != "" ? through[..Math.Min(10, through.Length)]
        : long.TryParse(ms, out var n) && n > 0 ? DateTimeOffset.FromUnixTimeMilliseconds(n).UtcDateTime.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture) : "";

    /// <summary>One Chromebook by its Google ID, to check a change: Google's search can lag behind it.</summary>
    public async Task<Chromebook?> ReadChromebook(string id)
    {
        await _one.WaitAsync();
        try { var token = await GoogleToken(); using var doc = await Get($"{ChromeOs}/{Uri.EscapeDataString(id)}?projection=BASIC", q => q.Headers.Authorization = new("Bearer", token)); return doc == null ? null : Book(doc.RootElement); }
        finally { _one.Release(); }
    }

    /// <summary>Sets a Chromebook's asset ID and user, through the write lock. Locked, it throws SendLockedException and nothing leaves.</summary>
    public async Task PatchChromebook(string id, Dictionary<string, string> fields)
    {
        await _one.WaitAsync();
        try
        {
            // Locked, not even a token is asked for.
            if (!Writes.Unlocked) throw new SendLockedException("Sending to Google is locked in a practice copy: nothing was sent.");
            var token = await GoogleToken();
            using var q = new HttpRequestMessage(HttpMethod.Patch, $"{ChromeOs}/{Uri.EscapeDataString(id)}?projection=BASIC") { Content = new StringContent(JsonSerializer.Serialize(fields), System.Text.Encoding.UTF8, "application/json") };
            q.Headers.Authorization = new("Bearer", token);
            using var r = await _write.SendAsync(q);
            if (r.StatusCode is HttpStatusCode.Unauthorized or HttpStatusCode.Forbidden) throw new OutsideException($"Google refused the change ({(int)r.StatusCode}): the station's sign-in may only allow look-ups. Sign in again at the station and allow changes to Chrome devices.");
            if (!r.IsSuccessStatusCode) throw new OutsideException($"Google answered {(int)r.StatusCode} {r.ReasonPhrase}.");
        }
        finally { _one.Release(); }
    }

    /// <summary>Google keeps the last few sign-ins, newest first. One without an email is from outside the school.</summary>
    static List<string> Recent(JsonElement g) => g.TryGetProperty("recentUsers", out var r) && r.ValueKind == JsonValueKind.Array
        ? [.. r.EnumerateArray().Select(u => S(u, "email") is { Length: > 0 } e ? e : "Someone outside the school (not a managed account)")]
        : [];

    /// <summary>How Jamf has it, from its classic record (ConvertTo-JamfDevice). Only management facts: no user fields.</summary>
    internal static JamfPlan.Health JamfHealth(JsonElement x, bool mac)
    {
        static DateTimeOffset? Epoch(string ms) => long.TryParse(ms, NumberStyles.None, CultureInfo.InvariantCulture, out var n) && n > 0 ? DateTimeOffset.FromUnixTimeMilliseconds(n) : null;
        var contact = mac ? Epoch(S(x, "general", "last_contact_time_epoch")) : null;
        var seen = contact ?? Epoch(S(x, "general", "last_inventory_update_epoch")) ?? Epoch(S(x, "general", "report_date_epoch"));
        var ade = S(x, "general", "management_status", "enrolled_via_dep") switch { "true" => true, "false" => (bool?)false, _ => null };
        return new(mac, (mac ? S(x, "general", "remote_management", "managed") : S(x, "general", "managed")) == "true", S(x, "general", "supervised") == "true",
            mac ? ade : null, mac ? FileVault(x) : null, S(x, "security", "lost_mode_enabled") == "true" || S(x, "general", "lost_mode_enabled") == "true",
            S(x, "general", "asset_tag"), seen, contact != null);
    }

    /// <summary>A Mac's boot volume's FileVault: true or false, null when Jamf didn't say. The storage section's shape varies, so it is searched.</summary>
    static bool? FileVault(JsonElement x)
    {
        bool? found = null;
        void Walk(JsonElement e)
        {
            if (e.ValueKind == JsonValueKind.Array) { foreach (var i in e.EnumerateArray()) Walk(i); return; }
            if (e.ValueKind != JsonValueKind.Object) return;
            var st = S(e, "filevault2_status") is { Length: > 0 } v ? v : S(e, "filevault_status");
            if (st != "" && (S(e, "type") == "boot" || S(e, "name").Contains("boot", StringComparison.OrdinalIgnoreCase))) found = st.StartsWith("Encrypted", StringComparison.OrdinalIgnoreCase);
            foreach (var p in e.EnumerateObject()) Walk(p.Value);
        }
        if (x.TryGetProperty("hardware", out var h) && h.TryGetProperty("storage", out var s)) Walk(s);
        return found;
    }

    Task<string> JamfToken() => Token(new Uri(_jamf!.Url, "/api/oauth/token"), new() { ["grant_type"] = "client_credentials", ["client_id"] = _jamf.ClientId, ["client_secret"] = _jamf.Secret }, () => _jamfAccess, t => _jamfAccess = t);
    string JamfRoot => _jamf!.Url.GetLeftPart(UriPartial.Authority);

    async Task<Answer> Jamf(Ours d, string type)
    {
        var k = _jamf!;
        var token = await JamfToken();
        var kinds = type.Contains("mac") ? new[] { "computers" } : type.Contains("ipad") || type.Contains("iphone") ? ["mobiledevices"] : ["mobiledevices", "computers"];
        foreach (var kind in kinds)
        {
            using var doc = await Get($"{k.Url.GetLeftPart(UriPartial.Authority)}/JSSResource/{kind}/serialnumber/{Uri.EscapeDataString(d.Serial)}", q => q.Headers.Authorization = new("Bearer", token));
            if (doc == null) continue;
            var x = doc.RootElement.TryGetProperty(kind == "computers" ? "computer" : "mobile_device", out var v) ? v : default;
            if (x.ValueKind != JsonValueKind.Object) continue;
            var health = JamfHealth(x, kind == "computers");
            return new("Jamf", "found", kind == "computers" ? "A computer (Mac) in Jamf. Read-only client." : "A mobile device (iPad) in Jamf. Read-only client.", [
                F("Asset tag", S(x, "general", "asset_tag"), d.Asset), F("Username", S(x, "location", "username"), d.Holder), F("Building", S(x, "location", "building"), d.School),
                F("Room", S(x, "location", "room")), F("Name", S(x, "general", "name")), F("PO number", S(x, "purchasing", "po_number")),
                F("Managed", !health.Managed ? "no" : health.Mac ? "yes" : health.Supervised ? "yes, supervised" : "yes, not supervised"),
                F(health.CheckIn ? "Last check-in" : "Last update", health.LastSeen is { } seen ? seen.ToLocalTime().ToString("yyyy-MM-dd HH:mm", CultureInfo.InvariantCulture) : ""),
            ], Flags: JamfPlan.Flags(health, d.Asset, d.Condition, DateTimeOffset.UtcNow));
        }
        return new("Jamf", "not found", $"No iPad or Mac with serial {d.Serial} in Jamf.", []);
    }

    /// <summary>An iPad or Mac in Jamf: where (mobiledevices or computers), its Jamf id, and the fields ATS sends.</summary>
    public sealed record JamfDevice(string Kind, string Id, JamfPlan.Theirs Fields);

    static JamfDevice? JamfOne(JsonDocument? doc, string kind)
    {
        if (doc == null || !doc.RootElement.TryGetProperty(kind == "computers" ? "computer" : "mobile_device", out var x) || x.ValueKind != JsonValueKind.Object) return null;
        return new(kind, S(x, "general", "id"), new(S(x, "general", "asset_tag"), S(x, "location", "username"), S(x, "location", "building"), S(x, "location", "room"), S(x, "purchasing", "po_number")));
    }

    /// <summary>The iPad or Mac Jamf has with this serial, through the read-only client. Null: Jamf hasn't one.</summary>
    public async Task<JamfDevice?> FindJamf(string serial, string kind)
    {
        await _one.WaitAsync();
        try { var token = await JamfToken(); using var doc = await Get($"{JamfRoot}/JSSResource/{kind}/serialnumber/{Uri.EscapeDataString(serial)}", q => q.Headers.Authorization = new("Bearer", token)); return JamfOne(doc, kind); }
        finally { _one.Release(); }
    }

    async Task<JamfDevice?> ReadJamf(string kind, string id)
    {
        await _one.WaitAsync();
        try { var token = await JamfToken(); using var doc = await Get($"{JamfRoot}/JSSResource/{kind}/id/{Uri.EscapeDataString(id)}", q => q.Headers.Authorization = new("Bearer", token)); return JamfOne(doc, kind); }
        finally { _one.Release(); }
    }

    /// <summary>One thing Jamf has on an iPad or Mac. What: Profile, Policy (Macs), App, Group.</summary>
    public sealed record SetupRow(string What, string Name, string Detail);
    /// <summary>A static group in Jamf (one ATS may add a device to or take it off), and whether this device is in it.</summary>
    public sealed record JamfGroup(string Id, string Name, bool Member);
    public sealed record JamfSetupResult(List<SetupRow> Rows, List<string> Missed, List<JamfGroup> Static, string Kind);

    static string GroupsPath(string kind) => kind == "computers" ? "computergroups" : "mobiledevicegroups";

    /// <summary>Jamf's static groups for iPads or Macs (smart ones are Jamf's own rules, and never changed). Call inside _one.</summary>
    async Task<List<(string Id, string Name)>> StaticGroups(string kind, string token)
    {
        using var doc = await Get($"{JamfRoot}/JSSResource/{GroupsPath(kind)}", q => q.Headers.Authorization = new("Bearer", token));
        return doc == null ? [] : [.. Items(doc.RootElement, kind == "computers" ? "computer_groups" : "mobile_device_groups")
            .Where(g => S(g, "is_smart") != "true" && S(g, "id") != "" && S(g, "name").Trim() != "").Select(g => (S(g, "id"), S(g, "name").Trim()))
            .OrderBy(g => g.Item2, StringComparer.OrdinalIgnoreCase)];
    }

    static IEnumerable<JsonElement> Items(JsonElement e, params string[] path)
    {
        foreach (var p in path) { if (e.ValueKind != JsonValueKind.Object || !e.TryGetProperty(p, out e)) return []; }
        return e.ValueKind == JsonValueKind.Array ? [.. e.EnumerateArray()] : [];
    }

    /// <summary>
    /// The profiles, apps, groups (and a Mac's policies) Jamf has on one iPad or Mac (Get-JamfDeviceSetup): read each time
    /// with the read-only client, never kept. Only names, versions and dates. Null: Jamf has no such device. Missed: parts
    /// that couldn't be read.
    /// </summary>
    public async Task<JamfSetupResult?> JamfSetup(Ours d)
    {
        if (_jamf == null) throw new OutsideException("ATS-Next isn't signed in to Jamf on this PC (Settings, Connections).");
        var kind = JamfPlan.Kind(d.Type);
        var j = kind != "" ? await FindJamf(d.Serial, kind) : await FindJamf(d.Serial, "mobiledevices") ?? await FindJamf(d.Serial, "computers");
        if (j == null) return null;
        await _one.WaitAsync();
        try
        {
            var token = await JamfToken(); var root = JamfRoot; var id = Uri.EscapeDataString(j.Id);
            void Sign(HttpRequestMessage q) => q.Headers.Authorization = new("Bearer", token);
            var rows = new List<SetupRow>(); var missed = new List<string>();
            void Add(string what, string name, string detail) { if (name.Trim() != "") rows.Add(new(what, name.Trim(), detail.Trim())); }
            static string Name(JsonElement x) => x.ValueKind == JsonValueKind.String ? x.GetString()! : S(x, "name");
            if (j.Kind == "computers")
            {
                using (var c = await Get($"{root}/api/v1/computers-inventory/{id}?section=CONFIGURATION_PROFILES&section=APPLICATIONS", Sign))
                {
                    if (c == null) return null;
                    foreach (var x in Items(c.RootElement, "configurationProfiles"))
                        Add("Profile", S(x, "displayName") is { Length: > 0 } n ? n : S(x, "name"), DateTimeOffset.TryParse(S(x, "lastInstalled"), CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var at) ? $"installed {at.ToLocalTime():yyyy-MM-dd HH:mm}" : "");
                    foreach (var x in Items(c.RootElement, "applications"))
                        Add("App", S(x, "name"), $"{S(x, "version")}{(S(x, "macAppStore") == "true" ? " (App Store)" : "")}{(S(x, "updateAvailable") == "true" ? ", update available" : "")}");
                }
                try
                {
                    using var m = await Get($"{root}/JSSResource/computermanagement/id/{id}", Sign);
                    if (m != null && m.RootElement.TryGetProperty("computer_management", out var cm))
                    {
                        foreach (var x in Items(cm, "policies")) Add("Policy", Name(x), S(x, "triggers"));
                        foreach (var x in Items(cm, "static_groups")) Add("Group", Name(x), "static");
                        foreach (var x in Items(cm, "smart_groups")) Add("Group", Name(x), "smart");
                    }
                    else missed.Add("policies and groups");
                }
                catch (Exception e) when (e is OutsideException or HttpRequestException or JsonException) { missed.Add($"policies and groups ({e.Message})"); }
            }
            else
            {
                using (var m = await Get($"{root}/api/v2/mobile-devices/{id}/detail", Sign))
                {
                    if (m == null) return null;
                    var ios = m.RootElement.TryGetProperty("ios", out var i) ? i : default;
                    foreach (var x in Items(ios, "configurationProfiles")) Add("Profile", S(x, "displayName") is { Length: > 0 } n ? n : S(x, "name"), S(x, "version") is { Length: > 0 } v ? $"version {v}" : "");
                    foreach (var x in Items(ios, "applications")) Add("App", S(x, "name"), S(x, "shortVersion") is { Length: > 0 } v ? v : S(x, "version"));
                }
                try
                {
                    using var g = await Get($"{root}/JSSResource/mobiledevices/id/{id}/subset/MobileDeviceGroups", Sign);
                    if (g != null && g.RootElement.TryGetProperty("mobile_device", out var md)) foreach (var x in Items(md, "mobile_device_groups")) Add("Group", Name(x), "");
                    else missed.Add("groups");
                }
                catch (Exception e) when (e is OutsideException or HttpRequestException or JsonException) { missed.Add($"groups ({e.Message})"); }
            }
            var groups = new List<JamfGroup>();
            try
            {
                var member = rows.Where(r => r.What == "Group").Select(r => r.Name).ToHashSet(StringComparer.OrdinalIgnoreCase);
                groups = [.. (await StaticGroups(j.Kind, token)).Select(g => new JamfGroup(g.Id, g.Name, member.Contains(g.Name)))];
                // An iPad's groups don't say which are static: Jamf's group list does.
                var stat = groups.Select(g => g.Name).ToHashSet(StringComparer.OrdinalIgnoreCase);
                rows = [.. rows.Select(r => r.What == "Group" && r.Detail == "" ? r with { Detail = stat.Contains(r.Name) ? "static" : "smart" } : r)];
            }
            catch (Exception e) when (e is OutsideException or HttpRequestException or JsonException) { missed.Add($"static groups ({e.Message})"); }
            string[] order = ["Profile", "Policy", "App", "Group"];
            return new([.. rows.OrderBy(r => Array.IndexOf(order, r.What)).ThenBy(r => r.Name, StringComparer.OrdinalIgnoreCase)], missed, groups, j.Kind);
        }
        finally { _one.Release(); }
    }

    /// <summary>
    /// Adds an iPad or Mac to an existing static group in Jamf, or takes it off one: the profiles and policies Jamf scopes
    /// to that group then follow. Never a smart group, never a new one. Through the write lock with the update client;
    /// locked, nothing leaves and what would have been done is said. (State, Plan, Note) as for the Jamf list.
    /// </summary>
    public async Task<(string State, string Plan, string Note)> JamfGroupChange(Ours d, string groupId, bool add)
    {
        if (_jamf == null) throw new OutsideException("ATS-Next isn't signed in to Jamf on this PC (Settings, Connections).");
        var kind = JamfPlan.Kind(d.Type);
        var j = (kind != "" ? await FindJamf(d.Serial, kind) : await FindJamf(d.Serial, "mobiledevices") ?? await FindJamf(d.Serial, "computers"))
            ?? throw new OutsideException($"Jamf has no iPad or Mac with serial {d.Serial}.");
        await _one.WaitAsync();
        try
        {
            var token = await JamfToken();
            var g = (await StaticGroups(j.Kind, token)).FirstOrDefault(x => x.Id == groupId);
            if (g.Id == null) throw new OutsideException("That isn't one of Jamf's static groups: ATS only changes those.");
            var plan = $"group: {(add ? "added to" : "taken off")} {g.Name}";
            async Task<bool> In()
            {
                using var doc = await Get($"{JamfRoot}/JSSResource/{GroupsPath(j.Kind)}/id/{Uri.EscapeDataString(g.Id)}", q => q.Headers.Authorization = new("Bearer", token));
                var one = j.Kind == "computers" ? "computer" : "mobile_device";
                return doc != null && doc.RootElement.TryGetProperty($"{one}_group", out var x) && Items(x, j.Kind == "computers" ? "computers" : "mobile_devices").Any(m => S(m, "id") == j.Id);
            }
            if (await In() == add) return ("matched", plan, add ? "It's in that group already." : "It isn't in that group.");
            if (!JamfWrites.Unlocked || _jamfWriteKey is not { } k) return ("locked", plan, "Sending to Jamf is locked in a practice copy: nothing was sent.");
            var write = await Token(new Uri(k.Url, "/api/oauth/token"), new() { ["grant_type"] = "client_credentials", ["client_id"] = k.ClientId, ["client_secret"] = k.Secret }, () => _jamfWriteAccess, t => _jamfWriteAccess = t);
            var one = j.Kind == "computers" ? "computer" : "mobile_device";
            var xml = $"<?xml version=\"1.0\" encoding=\"UTF-8\"?><{one}_group><{one}_{(add ? "additions" : "deletions")}><{one}><id>{long.Parse(j.Id, CultureInfo.InvariantCulture)}</id></{one}></{one}_{(add ? "additions" : "deletions")}></{one}_group>";
            using (var q = new HttpRequestMessage(HttpMethod.Put, $"{JamfRoot}/JSSResource/{GroupsPath(j.Kind)}/id/{Uri.EscapeDataString(g.Id)}") { Content = new StringContent(xml, System.Text.Encoding.UTF8, "application/xml") })
            {
                q.Headers.Authorization = new("Bearer", write);
                using var r = await _jamfWrite.SendAsync(q);
                if (r.StatusCode is HttpStatusCode.Unauthorized or HttpStatusCode.Forbidden) throw new OutsideException($"Jamf refused the change ({(int)r.StatusCode}): the update client needs Update Static Mobile Device Groups and Update Static Computer Groups.");
                if (!r.IsSuccessStatusCode) throw new OutsideException($"Jamf answered {(int)r.StatusCode} {r.ReasonPhrase}.");
            }
            return await In() == add ? ("sent", plan, "Checked: Jamf shows it now.") : ("unconfirmed", plan, "Sent, but Jamf doesn't show it yet: look at the device in Jamf.");
        }
        finally { _one.Release(); }
    }

    /// <summary>Every result of a paged Jamf Pro API list (Get-JamfPaged). Null: Jamf hasn't that list (an older or newer Jamf).</summary>
    async Task<List<JsonElement>?> Paged(string path, string query, string token, Action<int>? onPage = null)
    {
        const int size = 200;
        var all = new List<JsonElement>(); var total = -1;
        for (var page = 0; page < 1000; page++)
        {
            using var doc = await Get($"{JamfRoot}{path}?{query}&page={page}&page-size={size}", q => q.Headers.Authorization = new("Bearer", token));
            if (doc == null) return null;   // all of it or nothing: a list missing pages would look like devices gone
            var got = Items(doc.RootElement, "results").Select(e => e.Clone()).ToList();
            all.AddRange(got);
            if (total < 0 && int.TryParse(S(doc.RootElement, "totalCount"), out var n)) total = n;
            onPage?.Invoke(all.Count);
            // Jamf may give fewer than asked for: its total says when it is all here.
            if (got.Count == 0 || (total >= 0 ? all.Count >= total : got.Count < size)) break;
        }
        return all;
    }

    static string Iso(string when) => DateTimeOffset.TryParse(when, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var t) ? t.UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ssZ", CultureInfo.InvariantCulture) : "";
    static string Os(string version, string build) => build == "" ? version : $"{version} ({build})";

    /// <summary>
    /// Every iPad and Mac Jamf has (Update-JamfDeviceCopy), through the read-only client: serial, name, asset tag, model,
    /// OS, managed, supervised, last seen, building, room, PO. The user fields Jamf keeps alongside are not read.
    /// </summary>
    public async Task<List<JamfRow>> ReadAllJamf()
    {
        if (_jamf == null) throw new OutsideException("ATS-Next isn't signed in to Jamf on this PC (Settings, Connections).");
        await _one.WaitAsync();
        try
        {
            var token = await JamfToken();
            var rows = new List<JamfRow>();
            foreach (var x in await Paged("/api/v2/mobile-devices/detail", "section=GENERAL&section=HARDWARE&section=USER_AND_LOCATION&section=PURCHASING&sort=serialNumber:asc", token) ?? throw new OutsideException("Jamf didn't give its list of iPads. The saved copy is kept as it was."))
                rows.Add(new("mobiledevices", S(x, "mobileDeviceId") is { Length: > 0 } id ? id : S(x, "id"), S(x, "hardware", "serialNumber").Trim(),
                    S(x, "general", "displayName") is { Length: > 0 } n ? n : S(x, "general", "name"), S(x, "general", "assetTag").Trim(), S(x, "hardware", "model"),
                    Os(S(x, "general", "osVersion"), S(x, "general", "osBuild")), S(x, "general", "managed") == "true", S(x, "general", "supervised") == "true",
                    Iso(S(x, "general", "lastInventoryUpdateDate")), S(x, "userAndLocation", "building"), S(x, "userAndLocation", "room"), S(x, "purchasing", "poNumber")));
            List<JsonElement>? macs = null;
            foreach (var v in new[] { "v1", "v2", "v3", "v4" })
                if ((macs = await Paged($"/api/{v}/computers-inventory", "section=GENERAL&section=HARDWARE&section=OPERATING_SYSTEM&section=USER_AND_LOCATION&section=PURCHASING&sort=id:asc", token)) != null) break;
            if (macs == null) throw new OutsideException("Jamf didn't give its list of Macs. The saved copy is kept as it was.");
            if (macs is { Count: > 0 })
            {
                // A Mac says only its building's id.
                var names = (await Paged("/api/v1/buildings", "sort=id:asc", token) ?? []).ToDictionary(b => S(b, "id"), b => S(b, "name").Trim());
                foreach (var x in macs)
                {
                    var bid = S(x, "userAndLocation", "buildingId");
                    rows.Add(new("computers", S(x, "id"), S(x, "hardware", "serialNumber").Trim(), S(x, "general", "name"), S(x, "general", "assetTag").Trim(), S(x, "hardware", "model"),
                        Os(S(x, "operatingSystem", "version"), S(x, "operatingSystem", "build")), S(x, "general", "remoteManagement", "managed") == "true", S(x, "general", "supervised") == "true",
                        Iso(S(x, "general", "lastContactTime") is { Length: > 0 } c ? c : S(x, "general", "reportDate")),
                        names.GetValueOrDefault(bid) ?? (bid is "" or "-1" ? "" : $"Building #{bid}"), S(x, "userAndLocation", "room"), S(x, "purchasing", "poNumber")));
                }
            }
            return rows;
        }
        finally { _one.Release(); }
    }

    /// <summary>The building names Jamf has, read every 10 minutes at most. Null when they can't be read (the client needs Read Buildings).</summary>
    public async Task<List<string>?> JamfBuildings()
    {
        if (_jamfBuildings is { } b && b.At > DateTimeOffset.UtcNow.AddMinutes(-10)) return b.Names;
        await _one.WaitAsync();
        try
        {
            var token = await JamfToken();
            using var doc = await Get($"{JamfRoot}/JSSResource/buildings", q => q.Headers.Authorization = new("Bearer", token));
            if (doc == null || !doc.RootElement.TryGetProperty("buildings", out var list) || list.ValueKind != JsonValueKind.Array) return null;
            var names = list.EnumerateArray().Select(x => S(x, "name").Trim()).Where(n => n != "").ToList();
            _jamfBuildings = (names, DateTimeOffset.UtcNow);
            return names;
        }
        catch (OutsideException) { return null; }
        finally { _one.Release(); }
    }

    /// <summary>The PUT body: only the fields being sent (ConvertTo-JamfXml).</summary>
    public static string JamfXml(string kind, IEnumerable<PlanField> plan)
    {
        static string X(string v) => System.Security.SecurityElement.Escape(v);
        var fields = plan.ToList();
        string Part(string name, params (string Field, string Tag)[] tags) =>
            tags.Where(t => fields.Any(f => f.Name == t.Field)).Select(t => $"<{t.Tag}>{X(fields.First(f => f.Name == t.Field).Now)}</{t.Tag}>").ToList() is { Count: > 0 } l ? $"<{name}>{string.Concat(l)}</{name}>" : "";
        var root = kind == "computers" ? "computer" : "mobile_device";
        return $"<?xml version=\"1.0\" encoding=\"UTF-8\"?><{root}>{Part("general", (JamfPlan.AssetTag, "asset_tag"))}" +
            $"{Part("location", (JamfPlan.Username, "username"), (JamfPlan.Building, "building"), (JamfPlan.Room, "room"))}{Part("purchasing", (JamfPlan.Po, "po_number"))}</{root}>";
    }

    /// <summary>Sets the fields through the write lock with the update client, then reads them back. Locked, it throws and nothing leaves.</summary>
    public async Task<JamfDevice?> PutJamf(JamfDevice j, IReadOnlyList<PlanField> plan)
    {
        if (!JamfWrites.Unlocked || _jamfWriteKey is not { } k) throw new SendLockedException("Sending to Jamf is locked in a practice copy: nothing was sent.");
        await _one.WaitAsync();
        try
        {
            var token = await Token(new Uri(k.Url, "/api/oauth/token"), new() { ["grant_type"] = "client_credentials", ["client_id"] = k.ClientId, ["client_secret"] = k.Secret }, () => _jamfWriteAccess, t => _jamfWriteAccess = t);
            using var q = new HttpRequestMessage(HttpMethod.Put, $"{JamfRoot}/JSSResource/{j.Kind}/id/{Uri.EscapeDataString(j.Id)}") { Content = new StringContent(JamfXml(j.Kind, plan), System.Text.Encoding.UTF8, "application/xml") };
            q.Headers.Authorization = new("Bearer", token);
            using var r = await _jamfWrite.SendAsync(q);
            if (r.StatusCode is HttpStatusCode.Unauthorized or HttpStatusCode.Forbidden) throw new OutsideException($"Jamf refused the change ({(int)r.StatusCode}): the update client needs Update Mobile Devices and Update Computers.");
            if (!r.IsSuccessStatusCode) throw new OutsideException($"Jamf answered {(int)r.StatusCode} {r.ReasonPhrase}.");
        }
        finally { _one.Release(); }
        return await ReadJamf(j.Kind, j.Id);
    }

    void SignSolarWinds(HttpRequestMessage q) { q.Headers.Add("X-Samanage-Authorization", $"Bearer {_sw!.Token}"); q.Headers.Accept.Clear(); q.Headers.Accept.ParseAdd("application/vnd.samanage.v2.1+json"); }

    public sealed record SolarWindsAsset(string Id, string Status, string Site, string ServiceDate);
    static SolarWindsAsset Asset(JsonElement a) => new(S(a, "id"), S(a, "status", "name"), S(a, "site", "name"),
        a.TryGetProperty("custom_fields_values", out var c) && c.ValueKind == JsonValueKind.Array ? c.EnumerateArray().Where(x => S(x, "name") == SolarWindsPlan.ServiceDate).Select(x => S(x, "value")).FirstOrDefault() ?? "" : "");

    /// <summary>The assets SolarWinds has with this serial, else with this asset ID (as the current ATS finds them). Read-only.</summary>
    public async Task<List<SolarWindsAsset>> FindAssets(string serial, string asset)
    {
        await _one.WaitAsync();
        try
        {
            var root = _sw!.Api.GetLeftPart(UriPartial.Authority);
            foreach (var (by, value) in new[] { ("serial_number", serial), ("asset_id", asset) }.Where(x => x.Item2 != ""))
            {
                using var doc = await Get($"{root}/other_assets.json?{by}={Uri.EscapeDataString(value)}", SignSolarWinds);
                // By asset ID only when that asset has no serial or the same one: an asset ID can move to a new device.
                var hits = doc?.RootElement is { ValueKind: JsonValueKind.Array } list ? list.EnumerateArray().Where(x => S(x, by).Trim().Equals(value, StringComparison.OrdinalIgnoreCase)
                    && (by == "serial_number" || S(x, "serial_number").Trim() is var sn && (sn == "" || sn.Equals(serial.Trim(), StringComparison.OrdinalIgnoreCase)))).Select(Asset).ToList() : [];
                if (hits.Count > 0) return hits;
            }
            return [];
        }
        finally { _one.Release(); }
    }

    /// <summary>Every asset SolarWinds has, for the saved copy, through the read-only client. All of it or nothing.</summary>
    public async Task<List<SolarWindsRow>> ReadAllSolarWinds()
    {
        if (_sw == null) throw new OutsideException("ATS-Next isn't signed in to SolarWinds on this PC (Settings, Connections).");
        await _one.WaitAsync();
        try
        {
            var root = _sw.Api.GetLeftPart(UriPartial.Authority);
            var rows = new List<SolarWindsRow>();
            const int size = 100;
            for (var page = 1; page <= 2000; page++)
            {
                using var doc = await Get($"{root}/other_assets.json?per_page={size}&page={page}", SignSolarWinds);
                if (doc?.RootElement is not { ValueKind: JsonValueKind.Array } list) throw new OutsideException("SolarWinds didn't give its list of assets. The saved copy is kept as it was.");
                var got = 0;
                foreach (var a in list.EnumerateArray())
                {
                    got++;
                    var x = Asset(a);
                    rows.Add(new(x.Id, S(a, "serial_number").Trim(), S(a, "asset_id").Trim(), S(a, "name"), S(a, "asset_type", "name"), x.Status, x.Site, DayOf(x.ServiceDate)));
                }
                if (got < size) return rows;
            }
            throw new OutsideException("SolarWinds' list went on too long. The saved copy is kept as it was.");
        }
        finally { _one.Release(); }
    }

    /// <summary>A Service Date as yyyy-MM-dd, so it sorts; as it was when it isn't a date.</summary>
    static string DayOf(string s) => s == "" ? "" : DateTime.TryParse(s, CultureInfo.InvariantCulture, DateTimeStyles.None, out var d) ? d.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture) : s;

    /// <summary>Sets an asset's status, site and Service Date, through the write lock; SolarWinds sends the asset back. Locked, it throws and nothing leaves.</summary>
    public async Task<SolarWindsAsset> PutAsset(string id, IReadOnlyList<PlanField> plan)
    {
        await _one.WaitAsync();
        try
        {
            if (!SolarWindsWrites.Unlocked) throw new SendLockedException("Sending to SolarWinds is locked in a practice copy: nothing was sent.");
            var o = new Dictionary<string, object>();
            foreach (var f in plan)
                if (f.Name == SolarWindsPlan.ServiceDate) o["custom_fields_values"] = new { custom_fields_value = new[] { new { name = SolarWindsPlan.ServiceDate, value = f.Now } } };
                else o[f.Name] = new { name = f.Now };
            using var q = new HttpRequestMessage(HttpMethod.Put, $"{_sw!.Api.GetLeftPart(UriPartial.Authority)}/other_assets/{Uri.EscapeDataString(id)}.json")
                { Content = new StringContent(JsonSerializer.Serialize(new { other_asset = o }), System.Text.Encoding.UTF8, "application/json") };
            SignSolarWinds(q);
            using var r = await _swWrite.SendAsync(q);
            if (r.StatusCode is HttpStatusCode.Unauthorized or HttpStatusCode.Forbidden) throw new OutsideException($"SolarWinds refused the change ({(int)r.StatusCode}). Check the station's SolarWinds sign-in.");
            if (!r.IsSuccessStatusCode) throw new OutsideException($"SolarWinds answered {(int)r.StatusCode} {r.ReasonPhrase}.");
            using var doc = JsonDocument.Parse(await r.Content.ReadAsStringAsync());
            return Asset(doc.RootElement);
        }
        finally { _one.Release(); }
    }

    async Task<Answer> SolarWinds(Ours d)
    {
        var k = _sw!;
        void Sign(HttpRequestMessage q) => SignSolarWinds(q);
        var root = k.Api.GetLeftPart(UriPartial.Authority);
        JsonElement? hit = null;
        foreach (var (by, value) in new[] { ("serial_number", d.Serial), ("asset_id", d.Asset) }.Where(x => x.Item2 != ""))
        {
            using var doc = await Get($"{root}/other_assets.json?{by}={Uri.EscapeDataString(value)}", Sign);
            if (doc?.RootElement is { ValueKind: JsonValueKind.Array } list && list.EnumerateArray().FirstOrDefault(x => S(x, by).Equals(value, StringComparison.OrdinalIgnoreCase)) is { ValueKind: JsonValueKind.Object } x) { hit = x.Clone(); break; }
        }
        if (hit is not { } a) return new("SolarWinds", "not found", $"No asset with serial {d.Serial}{(d.Asset == "" ? "" : $" or asset ID {d.Asset}")} in SolarWinds.", []);
        return new("SolarWinds", "found", "An asset in Service Desk.", [
            F("Asset ID", S(a, "asset_id"), d.Asset), F("Status", S(a, "status", "name")), F("Site", S(a, "site", "name"), d.School), F("Name", S(a, "name")),
        ]);
    }
}

/// <summary>
/// The one way to Google Drive, for Add a school and the tech desks' folder: reading, making a folder, a Sheet or a file,
/// turning on limited access, sharing a folder. Never a delete, a move, a copy or a change to a file: DELETE is stopped,
/// and so is anything that isn't Drive's own address.
/// </summary>
public sealed class DriveGate(HttpMessageHandler? inner = null)
    : DelegatingHandler(inner ?? new SocketsHttpHandler { AllowAutoRedirect = false, PooledConnectionLifetime = TimeSpan.FromMinutes(10) })
{
    public static bool Allows(HttpMethod m, Uri u) => u.Scheme == Uri.UriSchemeHttps && u.UserInfo == "" && u.Host.Equals("www.googleapis.com", StringComparison.OrdinalIgnoreCase)
        && ((u.AbsolutePath.StartsWith("/drive/v3/", StringComparison.Ordinal) && !u.AbsolutePath.Contains("/copy", StringComparison.Ordinal)
            && (m == HttpMethod.Get || m == HttpMethod.Post || (m == HttpMethod.Patch && u.Query.Contains("fields=id", StringComparison.Ordinal) && !u.Query.Contains("Parents", StringComparison.OrdinalIgnoreCase))))
        // A new file, sent up in one go or in a resumable upload: never one that is there already.
        || (u.AbsolutePath == "/upload/drive/v3/files" && (m == HttpMethod.Post || (m == HttpMethod.Put && u.Query.Contains("upload_id=", StringComparison.Ordinal)))));

    protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage q, CancellationToken ct) =>
        Allows(q.Method, q.RequestUri!) ? base.SendAsync(q, ct) : throw new ReadOnlyException($"ATS didn't send {q.Method} {q.RequestUri!.Host}{q.RequestUri.AbsolutePath}: not something ATS does in Drive.");

    protected override HttpResponseMessage Send(HttpRequestMessage q, CancellationToken ct) => throw new NotSupportedException();
}
