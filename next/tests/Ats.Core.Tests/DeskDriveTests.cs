using System.Globalization;
using System.Net;
using System.Security.Cryptography;
using System.Text.Json;
using Ats.Hub;

namespace Ats.Core.Tests;

/// <summary>Two tech desks through a Google Drive in memory, as the real calls go: nothing here goes out.</summary>
public sealed class DeskDriveTests : IDisposable
{
    readonly List<Room> _rooms = [];
    readonly List<string> _dirs = [];
    Outside? _outside;
    public void Dispose() { foreach (var r in _rooms) r.Dispose(); foreach (var d in _dirs) Directory.Delete(d, true); }

    /// <summary>The folder's files: what Drive keeps, and the requests it was sent.</summary>
    sealed class Drive : HttpMessageHandler
    {
        public readonly List<(string Id, string Name, string Kind, string Folder, string Created, byte[] Body)> Files = [];
        public readonly HashSet<string> Trashed = [];
        public readonly List<string> Sent = [];
        DateTimeOffset _time = new(2026, 12, 21, 17, 0, 0, TimeSpan.Zero);

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage q, CancellationToken ct)
        {
            var u = q.RequestUri!; var query = Uri.UnescapeDataString(u.Query);
            Sent.Add($"{q.Method} {u.AbsolutePath}");
            HttpResponseMessage Json(object o) => new(HttpStatusCode.OK) { Content = new StringContent(JsonSerializer.Serialize(o)), Headers = { Date = _time } };
            if (u.AbsolutePath == "/token") return Json(new { access_token = "a", expires_in = 600 });
            if (q.Method == HttpMethod.Post && u.AbsolutePath == "/upload/drive/v3/files")
            {
                var parts = ((MultipartContent)q.Content!).ToList();
                using var meta = JsonDocument.Parse(await parts[0].ReadAsStringAsync(ct));
                _time = _time.AddSeconds(1);
                var f = (Guid.NewGuid().ToString("N"), meta.RootElement.GetProperty("name").GetString()!, meta.RootElement.GetProperty("appProperties").GetProperty("atsKind").GetString()!,
                    meta.RootElement.GetProperty("parents")[0].GetString()!, _time.UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ss.fffZ", CultureInfo.InvariantCulture), await parts[1].ReadAsByteArrayAsync(ct));
                Files.Add(f);
                return Json(new { id = f.Item1, name = f.Item2, createdTime = f.Item5 });
            }
            if (q.Method == HttpMethod.Get && u.AbsolutePath.StartsWith("/drive/v3/files/", StringComparison.Ordinal) && query.Contains("alt=media"))
                return new(HttpStatusCode.OK) { Content = new ByteArrayContent(Files.Single(f => f.Id == u.AbsolutePath["/drive/v3/files/".Length..]).Body) };
            if (q.Method == HttpMethod.Get && u.AbsolutePath == "/drive/v3/files")
            {
                var kind = query.Split("value='")[1].Split('\'')[0]; var folder = query.Split("q='")[1].Split('\'')[0];
                var from = query.Contains("createdTime >= '") ? query.Split("createdTime >= '")[1].Split('\'')[0] : "";
                var before = query.Contains("createdTime < '") ? query.Split("createdTime < '")[1].Split('\'')[0] : "~";
                var desk = query.Contains("key='atsDesk' and value='") ? query.Split("key='atsDesk' and value='")[1].Split('\'')[0] : null;
                return Json(new { files = Files.Where(f => f.Kind == kind && f.Folder == folder && !Trashed.Contains(f.Id) && string.CompareOrdinal(f.Created, from) >= 0 && string.CompareOrdinal(f.Created, before) < 0
                    && (desk == null || f.Name.StartsWith(desk, StringComparison.Ordinal))).Select(f => new { id = f.Id, name = f.Name, createdTime = f.Created }) });
            }
            if (q.Method == HttpMethod.Patch && u.AbsolutePath.StartsWith("/drive/v3/files/", StringComparison.Ordinal) && query.Contains("fields=id") && await q.Content!.ReadAsStringAsync(ct) == """{"trashed":true}""")
            {
                Trashed.Add(u.AbsolutePath["/drive/v3/files/".Length..]);
                return Json(new { id = u.AbsolutePath["/drive/v3/files/".Length..] });
            }
            return new(HttpStatusCode.BadRequest);
        }
    }

    [System.Runtime.Versioning.SupportedOSPlatform("windows")]
    (Room Room, DeskSync Sync) Desk(Drive drive, byte[] key, bool start)
    {
        var dir = Directory.CreateTempSubdirectory("ats-desk-drive-").FullName; _dirs.Add(dir);
        File.WriteAllText(Path.Combine(dir, "client_secret_test.json"), """{"installed":{"client_id":"c","client_secret":"x"}}""");
        var keys = new StationSignIns(dir); keys.SaveGoogle("tech@example.org", "refresh", DateTimeOffset.UtcNow, drive: true);
        var r = new Room(); _rooms.Add(r);
        if (start) r.Station.StartDesks("F1"); else r.Station.JoinDesks("F1");
        _outside = new Outside(keys, drive);
        return (r, new DeskSync(new DriveDeskFolder(_outside, "F1"), r.Station, new Lock(), key) { Settle = TimeSpan.Zero });
    }

    [Fact]
    [System.Runtime.Versioning.SupportedOSPlatform("windows")]
    public async Task Two_desks_keep_in_step_through_Drive_adding_files_only()
    {
        if (!OperatingSystem.IsWindows()) return;   // the station's sign-ins are Windows-only
        var drive = new Drive(); var key = RandomNumberGenerator.GetBytes(32);
        var (a, sa) = Desk(drive, key, true); await sa.Once();
        var (b, sb) = Desk(drive, key, false); await sb.Once();
        Assert.Equal(a.Everything(), b.Everything());
        a.Scan("1000006", "31003"); b.Mode(ScanMode.CheckIn).Scan("31001", "1000001");
        await sa.Once(); await sb.Once(); await sa.Once();
        Assert.Equal(a.Everything(), b.Everything());
        Assert.Equal("1000006", b.Holder("31003")); Assert.Equal("", a.Holder("31001"));
        Assert.All(drive.Sent, s => Assert.Matches("^(POST /token|POST /upload/drive/v3/files|GET /drive/v3/files.*)$", s));
        // A desk's own old files go to the trash, and nothing else.
        var folder = new DriveDeskFolder(_outside!, "F1");
        var mine = await folder.Mine("log", a.Station.DeskStatus().Me, "9999", 10);
        Assert.NotEmpty(mine); Assert.All(mine, f => Assert.StartsWith(a.Station.DeskStatus().Me, f.Name, StringComparison.Ordinal));
        await folder.Trash(mine[0]);
        Assert.Contains(mine[0].Id, drive.Trashed);
        Assert.DoesNotContain(mine[0].Id, (await folder.List("log", "")).Files.Select(f => f.Id));
        Assert.Contains(drive.Files, f => f.Kind == "copy");
        // Encrypted: no student ID, name or serial can be read in the folder.
        Assert.All(drive.Files, f => Assert.DoesNotContain("1000006", System.Text.Encoding.Latin1.GetString(f.Body)));
    }

    [Theory]
    [InlineData("POST", "https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&supportsAllDrives=true", true)]
    [InlineData("PUT", "https://www.googleapis.com/upload/drive/v3/files?uploadType=resumable&upload_id=x", true)]
    [InlineData("PUT", "https://www.googleapis.com/upload/drive/v3/files?uploadType=resumable", false)]
    [InlineData("PATCH", "https://www.googleapis.com/upload/drive/v3/files/f1?uploadType=media", false)]
    [InlineData("DELETE", "https://www.googleapis.com/drive/v3/files/f1", false)]
    [InlineData("PATCH", "https://www.googleapis.com/drive/v3/files/f1?supportsAllDrives=true&fields=id", true)]   // to the trash
    [InlineData("PATCH", "https://www.googleapis.com/drive/v3/files/f1?addParents=x&fields=id", false)]
    public void Files_are_added_or_put_in_the_trash_never_deleted(string method, string url, bool allowed) => Assert.Equal(allowed, DriveGate.Allows(new HttpMethod(method), new Uri(url)));
}
