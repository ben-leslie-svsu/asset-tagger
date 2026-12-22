using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Ats.Hub;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Http;

namespace Ats.Core.Tests;

/// <summary>Signing in, against a stand-in for Google that checks what the real one does.</summary>
public sealed class SignInTests : IAsyncLifetime
{
    readonly Room _r = new();
    WebApplication _app = null!, _google = null!;
    Uri _at = null!;
    string _email = "kim@example.org", _aud = "the-client"; bool _verified = true, _down; int _asked; string _challenge = "";
    static string B64(byte[] b) => Convert.ToBase64String(b).TrimEnd('=').Replace('+', '-').Replace('/', '_');

    public async Task InitializeAsync()
    {
        var b = WebApplication.CreateSlimBuilder(); b.WebHost.UseUrls("http://127.0.0.1:0"); _google = b.Build();
        _google.MapPost("/token", async (HttpContext c) =>
        {
            _asked++; var f = await c.Request.ReadFormAsync();
            if (_down) return Results.Json(new { error = "server_error", error_description = "Try later" }, statusCode: 500);
            if (f["code"] != "good" || f["client_secret"] != "shh" || f["grant_type"] != "authorization_code" || !f["redirect_uri"].ToString().EndsWith("/signed-in", StringComparison.Ordinal) || B64(SHA256.HashData(Encoding.ASCII.GetBytes(f["code_verifier"]!))) != _challenge)
                return Results.Json(new { error = "invalid_grant", error_description = "Bad Request" }, statusCode: 400);
            var body = JsonSerializer.SerializeToUtf8Bytes(new { aud = _aud, email = _email, email_verified = _verified, exp = DateTimeOffset.UtcNow.AddHours(1).ToUnixTimeSeconds() });
            return Results.Json(new { access_token = "not used", id_token = $"{B64("{}"u8.ToArray())}.{B64(body)}.sig" });
        });
        await _google.StartAsync();
        Client(_google.Urls.First());
        _app = Web.Build(_r.Station, 0); await _app.StartAsync(); _at = new(_app.Urls.First());
    }
    void Client(string google) => File.WriteAllText(File_, JsonSerializer.Serialize(new { installed = new { client_id = "the-client", client_secret = "shh", auth_uri = google + "/auth", token_uri = google + "/token" } }));
    string File_ => Path.Combine(_r.Station.Folder, "client_secret_test.json");
    public async Task DisposeAsync() { await _app.StopAsync(); await _app.DisposeAsync(); await _google.StopAsync(); await _google.DisposeAsync(); _r.Dispose(); }

    async Task<HttpResponseMessage> Send(HttpMethod m, string path, string session = "")
    {
        using var http = new HttpClient(new HttpClientHandler { AllowAutoRedirect = false }) { BaseAddress = _at };
        var q = new HttpRequestMessage(m, path); if (session != "") q.Headers.Add(Web.SessionHeader, session);
        if (path.StartsWith("signed-in", StringComparison.Ordinal)) q.Headers.TryAddWithoutValidation("Sec-Fetch-Site", "cross-site");
        return await http.SendAsync(q);
    }
    /// <summary>Goes to Google's page, and returns what it was asked.</summary>
    async Task<Dictionary<string, string>> Start()
    {
        var open = JsonDocument.Parse(await (await Send(HttpMethod.Post, "api/open", "new")).Content.ReadAsStringAsync());
        var url = JsonDocument.Parse(await (await Send(HttpMethod.Post, "api/sign-in", open.RootElement.GetProperty("session").GetString()!)).Content.ReadAsStringAsync()).RootElement.GetProperty("url").GetString()!;
        var ask = url == "" ? [] : new Uri(url).Query[1..].Split('&').Select(p => p.Split('=')).ToDictionary(p => p[0], p => Uri.UnescapeDataString(p[1]));
        _challenge = ask.GetValueOrDefault("code_challenge", ""); return ask;
    }

    [Fact]
    public async Task Google_says_who_it_is()
    {
        var ask = await Start(); Assert.Equal(("openid email", "S256", "the-client"), (ask["scope"], ask["code_challenge_method"], ask["client_id"])); Assert.StartsWith("http://127.0.0.1:", ask["redirect_uri"]);
        Assert.DoesNotContain("shh", string.Join('&', ask.Values));                                            // the secret isn't in the address
        var r = await Send(HttpMethod.Get, $"signed-in?state={ask["state"]}&code=good"); Assert.Equal(HttpStatusCode.Redirect, r.StatusCode); Assert.Equal($"http://127.0.0.1:{_at.Port}/", r.Headers.Location!.ToString());
        Assert.Equal("kim@example.org", _r.Station.Operator); _r.Scan("1000006");
        await Send(HttpMethod.Get, $"signed-in?state={ask["state"]}&code=good"); Assert.Equal(1, _asked);          // good for one answer
    }

    [Theory] [InlineData("state=made-up&code=good")] [InlineData("code=good")] [InlineData("state=STATE&error=access_denied")] [InlineData("state=STATE&code=bad")] [InlineData("state=STATE")]
    public async Task Any_other_answer_signs_nobody_in(string answer)
    {
        var ask = await Start(); var r = await Send(HttpMethod.Get, "signed-in?" + answer.Replace("STATE", ask["state"], StringComparison.Ordinal)); Assert.Equal(HttpStatusCode.Redirect, r.StatusCode);
        Assert.Equal("", _r.Station.SignedIn);
    }

    [Theory] [InlineData("client")] [InlineData("unverified")] [InlineData("nobody")] [InlineData("down")] [InlineData("stranger")]
    public async Task A_wrong_one_from_Google_signs_nobody_in(string what)
    {
        if (what == "client") _aud = "another"; if (what == "unverified") _verified = false; if (what == "nobody") _email = ""; if (what == "down") _down = true;
        if (what == "stranger") { _r.Station.SignIn("sam@school.org"); _r.Station.SaveSettings(new Dictionary<string, string> { ["SignInAllowed"] = "school.org" }); _r.Station.SignOut(); }
        var ask = await Start(); await Send(HttpMethod.Get, $"signed-in?state={ask["state"]}&code=good"); Assert.Equal(1, _asked); Assert.Equal("", _r.Station.SignedIn);
    }

    [Fact]
    public async Task Without_its_file_there_is_no_sign_in()
    {
        Assert.True(_r.Station.NeedsSignIn); Client("http://example.org"); Assert.Empty(await Start());            // not https, and not this PC
        File.WriteAllText(File_, "{\"web\":{}}"); Assert.Empty(await Start()); File.Delete(File_); Assert.Empty(await Start()); Assert.False(_r.Station.NeedsSignIn);
    }

    [Fact]
    public async Task Another_site_cannot_start_it()
    {
        await Start(); Assert.Equal(HttpStatusCode.Conflict, (await Send(HttpMethod.Post, "api/sign-in", "not-this-window")).StatusCode);
    }
}
