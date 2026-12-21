using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using Ats.Hub;
using Microsoft.AspNetCore.Builder;

namespace Ats.Core.Tests;

public sealed class HubTests : IAsyncLifetime
{
    readonly Room _r = new();
    WebApplication _app = null!;
    Uri _at = null!;

    public async Task InitializeAsync() { _app = Web.Build(_r.Station, 0); await _app.StartAsync(); _at = new(_app.Urls.First()); }
    public async Task DisposeAsync() { await _app.DisposeAsync(); _r.Dispose(); }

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
