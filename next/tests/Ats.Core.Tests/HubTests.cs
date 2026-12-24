using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using Ats.Hub;
using Microsoft.AspNetCore.Builder;

namespace Ats.Core.Tests;

public sealed class HubTests : IAsyncLifetime
{
    /// <summary>No schools: nothing is asked at the start.</summary>
    readonly Room _r = new(more: ("schools.csv", "School,Grade,OU\n"));
    WebApplication _app = null!;
    Uri _at = null!;

    public async Task InitializeAsync() { _app = Web.Build(_r.Station, 0); await _app.StartAsync(); _at = new(_app.Urls.First()); }
    public async Task DisposeAsync() { await _app.StopAsync(); await _app.DisposeAsync(); _r.Dispose(); }

    async Task<HttpResponseMessage> Send(HttpMethod method, string path, object? body = null, params (string, string)[] headers)
    {
        using var http = new HttpClient { BaseAddress = _at };
        var q = new HttpRequestMessage(method, path) { Content = body == null ? null : JsonContent.Create(body) };
        foreach (var (k, v) in headers) q.Headers.TryAddWithoutValidation(k, v);
        return await http.SendAsync(q);
    }
    async Task<JsonElement> Open() => await (await Send(HttpMethod.Post, "api/open", null, (Web.SessionHeader, "new"))).Content.ReadFromJsonAsync<JsonElement>();

    [Fact]
    public async Task A_scan_sends_back_the_rows_it_changed()
    {
        var all = await Open(); var me = (Web.SessionHeader, all.GetProperty("session").GetString()!);
        Assert.Equal(19, all.GetProperty("rows").GetArrayLength());
        // ATS opens on Manage; checking out is F2.
        Assert.Equal("Look", all.GetProperty("state").GetProperty("mode").GetString());
        await Send(HttpMethod.Post, "api/mode", new { mode = "HandOut" }, me);
        await Send(HttpMethod.Post, "api/scan", new { text = "1000006", typed = false }, me);
        var r = await (await Send(HttpMethod.Post, "api/scan", new { text = "31003", typed = false }, me)).Content.ReadFromJsonAsync<JsonElement>();
        Assert.Equal("HANDED OUT 31003", r.GetProperty("state").GetProperty("banner").GetProperty("main").GetString());
        var row = Assert.Single(r.GetProperty("rows").EnumerateArray()); Assert.Equal("Fay Marsh (1000006)", row.GetProperty("who").GetString());

        await Send(HttpMethod.Post, "api/mode", new { mode = "Tag" }, me);
        r = await (await Send(HttpMethod.Post, "api/scan", new { text = "5CND2001A", typed = false }, me)).Content.ReadFromJsonAsync<JsonElement>();
        Assert.Equal("a31015", Assert.Single(r.GetProperty("gone").EnumerateArray()).GetString());
        r = await (await Send(HttpMethod.Post, "api/undo", null, me)).Content.ReadFromJsonAsync<JsonElement>();
        Assert.Equal("a31015", Assert.Single(r.GetProperty("rows").EnumerateArray()).GetProperty("key").GetString()); Assert.Single(r.GetProperty("gone").EnumerateArray());
    }

    [Fact]
    public async Task A_list_is_only_brought_in_as_it_was_shown()
    {
        var me = (Web.SessionHeader, (await Open()).GetProperty("session").GetString()!);
        async Task<JsonElement> Post(string path, object body) => await (await Send(HttpMethod.Post, path, body, me)).Content.ReadFromJsonAsync<JsonElement>();
        var ask = new { kind = "sequence", values = new Dictionary<string, string> { ["prefix"] = "Z", ["start"] = "1", ["digits"] = "3", ["count"] = "2" }, replace = false };
        var text = (await Post("api/list/plan", ask)).GetProperty("text").GetString()!; var ids = _r.Station.FreeIds().Count;
        _r.Mode(ScanMode.Tag).Scan("5CND2001A");                                                       // one fewer left than it said
        var r = await Post("api/list/apply", new { ask.kind, ask.values, ask.replace, shown = text }); Assert.Equal("LOOK AGAIN", r.GetProperty("state").GetProperty("banner").GetProperty("main").GetString()); Assert.Equal(ids - 1, _r.Station.FreeIds().Count);
        text = (await Post("api/list/plan", ask)).GetProperty("text").GetString()!; r = await Post("api/list/apply", new { ask.kind, ask.values, ask.replace, shown = text });
        Assert.True(r.GetProperty("reload").GetBoolean()); Assert.Equal(ids + 1, _r.Station.FreeIds().Count);
        Assert.Contains("Choose the file", (await Post("api/list/plan", new { kind = "students", ask.values, ask.replace })).GetProperty("error").GetString());
    }

    [Fact]
    public async Task Stopping_makes_a_copy()
    {
        Assert.Single(_r.Station.Backups()); _r.Scan("1000006", "31003"); _r.Clock.Pass(60); await _app.StopAsync(); Assert.Equal(2, _r.Station.Backups().Count);
    }

    [Fact]
    public async Task A_backup_that_fails_is_shown_and_stops_nothing()
    {
        var folder = Path.Combine(Path.GetDirectoryName(_r.Db)!, "backups"); Directory.Delete(folder, true); File.WriteAllText(folder, "in the way");
        var me = (Web.SessionHeader, (await Open()).GetProperty("session").GetString()!); await Send(HttpMethod.Post, "api/mode", new { mode = "HandOut" }, me); await Send(HttpMethod.Post, "api/scan", new { text = "1000006", typed = false }, me);
        var r = await (await Send(HttpMethod.Post, "api/backup", null, me)).Content.ReadFromJsonAsync<JsonElement>(); Assert.Equal("NOT BACKED UP", r.GetProperty("state").GetProperty("banner").GetProperty("main").GetString());
        r = await (await Send(HttpMethod.Post, "api/scan", new { text = "31003", typed = false }, me)).Content.ReadFromJsonAsync<JsonElement>(); Assert.Equal("1000006", _r.Holder("31003"));
        await _app.StopAsync();
    }

    [Fact]
    public async Task The_newest_window_has_it()
    {
        var first = (Web.SessionHeader, (await Open()).GetProperty("session").GetString()!); await Open();
        Assert.Equal(HttpStatusCode.Conflict, (await Send(HttpMethod.Post, "api/scan", new { text = "1000006", typed = false }, first)).StatusCode);
        Assert.Equal(HttpStatusCode.Conflict, (await Send(HttpMethod.Get, "api/people?q=ada")).StatusCode);
    }

    [Theory]
    [InlineData("Host", "evil.example")] [InlineData("Origin", "https://evil.example")] [InlineData("Origin", "null")] [InlineData("Sec-Fetch-Site", "cross-site")] [InlineData("Sec-Fetch-Site", "same-site")]
    public async Task Other_sites_are_turned_away(string header, string value)
    {
        var me = (Web.SessionHeader, (await Open()).GetProperty("session").GetString()!);
        Assert.Equal(HttpStatusCode.Forbidden, (await Send(HttpMethod.Get, "api/people?q=ada", null, me, (header, value))).StatusCode);
        Assert.Equal(HttpStatusCode.Forbidden, (await Send(HttpMethod.Post, "api/open", null, (Web.SessionHeader, "new"), (header, value))).StatusCode);
    }

    [Fact]
    public async Task Opening_needs_the_header_another_site_cant_send() => Assert.Equal(HttpStatusCode.Forbidden, (await Send(HttpMethod.Post, "api/open")).StatusCode);

    [Fact]
    public void An_import_keeps_the_database_it_replaces()
    {
        var output = Path.GetDirectoryName(_r.Db)!; var data = Path.Combine(output, "../data");
        _r.Station.Dispose();
        Ats.Data.Import.ImportRun.Run(data, output);
        Assert.Single(Directory.GetFiles(Path.Combine(output, "backups"), "ats-before-import-*.db"));
        _r.Restart();
    }

    [Fact]
    public void An_import_waits_until_ats_is_closed()
    {
        var output = Path.GetDirectoryName(_r.Db)!; var data = Path.Combine(output, "../data");
        using (Ats.Data.Import.ImportRun.Claim(_r.Db))
            Assert.Contains("Close that first", Assert.Throws<Ats.Data.Import.ImportException>(() => Ats.Data.Import.ImportRun.Run(data, output)).Message);
        Assert.False(File.Exists(_r.Db + ".in-use"));
    }

    [Fact]
    public async Task The_page_is_inside_the_program()
    {
        var page = await Send(HttpMethod.Get, "/"); var html = await page.Content.ReadAsStringAsync();
        Assert.Contains("frame-ancestors 'none'", page.Headers.GetValues("Content-Security-Policy").Single());
        var script = System.Text.RegularExpressions.Regex.Match(html, "/assets/[^\"]+\\.js").Value;
        Assert.Equal("text/javascript", (await Send(HttpMethod.Get, script)).Content.Headers.ContentType?.MediaType);
        Assert.Equal(HttpStatusCode.NotFound, (await Send(HttpMethod.Get, "/../ats.db")).StatusCode);
    }
}
