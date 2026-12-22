using System.Net;
using System.Text;
using Ats.Hub;

namespace Ats.Core.Tests;

/// <summary>The read-only lock on Google, Jamf and SolarWinds, and reading the station's sign-ins. All made up: nothing here goes out.</summary>
public sealed class OutsideTests : IDisposable
{
    readonly string _dir = Directory.CreateTempSubdirectory("ats-outside-").FullName;
    public void Dispose() => Directory.Delete(_dir, true);

    /// <summary>Stands in for the network: answers everything, and keeps what it was sent.</summary>
    sealed class Wire : HttpMessageHandler
    {
        public readonly List<string> Sent = [];
        public Func<HttpRequestMessage, HttpResponseMessage> Answer = _ => new(HttpStatusCode.OK) { Content = new StringContent("{}") };
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage q, CancellationToken ct) { Sent.Add($"{q.Method} {q.RequestUri}"); return Task.FromResult(Answer(q)); }
    }

    static ReadOnlyGate Gate(Wire w) => new(["admin.googleapis.com", "jamf.example.test", "api.example.test"],
        [new Uri("https://oauth2.googleapis.com/token"), new Uri("https://jamf.example.test/api/oauth/token")], w);

    [Theory]
    [InlineData("POST", "https://admin.googleapis.com/admin/directory/v1/customer/my_customer/devices/chromeos/x/action")]
    [InlineData("PUT", "https://admin.googleapis.com/admin/directory/v1/customer/my_customer/devices/chromeos/x")]
    [InlineData("PATCH", "https://admin.googleapis.com/admin/directory/v1/customer/my_customer/devices/chromeos/x")]
    [InlineData("DELETE", "https://api.example.test/other_assets/1.json")]
    [InlineData("PUT", "https://jamf.example.test/JSSResource/mobiledevices/id/1")]
    [InlineData("POST", "https://jamf.example.test/api/v1/mobile-devices/1/erase")]
    [InlineData("POST", "https://oauth2.googleapis.com/revoke")]
    [InlineData("POST", "https://oauth2.googleapis.com/token?x=1")]
    [InlineData("GET", "https://elsewhere.example.test/")]
    [InlineData("GET", "http://admin.googleapis.com/")]
    [InlineData("GET", "https://user:pw@admin.googleapis.com/")]
    [InlineData("GET", "https://sheets.googleapis.com/v4/spreadsheets/x")]
    public async Task Changes_and_other_places_never_leave(string method, string url)
    {
        var w = new Wire(); var gate = Gate(w);
        using var http = new HttpClient(gate);
        await Assert.ThrowsAsync<ReadOnlyException>(() => http.SendAsync(new HttpRequestMessage(new HttpMethod(method), url)));
        Assert.Empty(w.Sent);
        Assert.Equal(1, gate.Stopped);
    }

    [Theory]
    [InlineData("GET", "https://admin.googleapis.com/admin/directory/v1/customer/my_customer/devices/chromeos?query=id:X")]
    [InlineData("GET", "https://jamf.example.test/JSSResource/mobiledevices/serialnumber/X")]
    [InlineData("GET", "https://api.example.test/other_assets.json?serial_number=X")]
    [InlineData("POST", "https://oauth2.googleapis.com/token")]
    [InlineData("POST", "https://jamf.example.test/api/oauth/token")]
    public async Task Reading_and_getting_a_token_are_let_through(string method, string url)
    {
        var w = new Wire(); var gate = Gate(w);
        using var http = new HttpClient(gate);
        using var r = await http.SendAsync(new HttpRequestMessage(new HttpMethod(method), url));
        Assert.Single(w.Sent);
        Assert.Equal(0, gate.Stopped);
    }

    [Fact]
    public async Task A_redirect_is_not_followed()
    {
        var w = new Wire { Answer = _ => new(HttpStatusCode.Found) { Headers = { Location = new Uri("https://elsewhere.example.test/") } } };
        using var http = new HttpClient(Gate(w));
        using var r = await http.GetAsync("https://admin.googleapis.com/x");
        Assert.Equal(HttpStatusCode.Found, r.StatusCode);
        Assert.Single(w.Sent);
    }

    void Save(string name, string json) => File.WriteAllText(Path.Combine(_dir, name), json, Encoding.UTF8);

    [Fact]
    public async Task The_station_sign_ins_are_read_and_only_read()
    {
        if (!OperatingSystem.IsWindows()) return;   // the station's sign-ins are Windows-only
        Save("jamf-signin.dat", $$"""{"Url":"https://jamf.example.test/","ClientId":"reader","Secret":"{{StationSignIns.Close("s3cret")}}","WriteClientId":"writer","WriteSecret":"{{StationSignIns.Close("never")}}"}""");
        Save("solarwinds-signin.dat", $$"""{"Api":"https://api.example.test","Token":"{{StationSignIns.Close("tok")}}"}""");
        var before = Directory.GetFiles(_dir).ToDictionary(f => f, File.ReadAllText);

        var keys = new StationSignIns(_dir);
        Assert.Equal(new StationSignIns.JamfKey(new Uri("https://jamf.example.test"), "reader", "s3cret"), keys.Jamf());
        Assert.Equal("tok", keys.SolarWinds()!.Token);
        Assert.Null(keys.Google());   // not signed in

        var w = new Wire
        {
            Answer = q => q.RequestUri!.AbsolutePath switch
            {
                "/api/oauth/token" => new(HttpStatusCode.OK) { Content = new StringContent("""{"access_token":"a","expires_in":600}""") },
                "/JSSResource/mobiledevices/serialnumber/SN1" => new(HttpStatusCode.OK) { Content = new StringContent("""{"mobile_device":{"general":{"asset_tag":"31001","name":"x"},"location":{"username":"000","building":"North"}}}""") },
                _ => new(HttpStatusCode.OK) { Content = new StringContent("[]") },
            },
        };
        var outside = new Outside(keys, w);
        var answers = await outside.Look(new("SN1", "31001", "iPad", "999", "North"));
        Assert.Equal(["Jamf", "SolarWinds"], answers.Select(a => a.System));
        var jamf = answers[0];
        Assert.Equal("found", jamf.State);
        Assert.Contains(jamf.Fields, f => f.Name == "Username" && f.Theirs == "000" && f.Ours == "999");
        Assert.Equal("not found", answers[1].State);
        Assert.All(w.Sent, s => Assert.True(s.StartsWith("GET ") || s == "POST https://jamf.example.test/api/oauth/token", s));
        Assert.Equal(0, outside.Gate.Stopped);
        // The update client is never used, and nothing in the folder changed.
        Assert.DoesNotContain(answers.SelectMany(a => a.Fields), f => f.Theirs.Contains("never"));
        Assert.Equal(before, Directory.GetFiles(_dir).ToDictionary(f => f, File.ReadAllText));
    }

    [Fact]
    public async Task Google_shows_who_signed_in_lately_newest_first()
    {
        if (!OperatingSystem.IsWindows()) return;
        Save("client_secret_test.apps.json", """{"installed":{"client_id":"id.example.test","client_secret":"made-up","token_uri":"https://oauth2.googleapis.com/token"}}""");
        Save("google-signin.dat", $$"""{"Email":"tech@example.test","Token":"{{StationSignIns.Close("refresh")}}"}""");
        var w = new Wire
        {
            Answer = q => q.RequestUri!.Host == "oauth2.googleapis.com"
                ? new(HttpStatusCode.OK) { Content = new StringContent("""{"access_token":"a","expires_in":600}""") }
                : new(HttpStatusCode.OK) { Content = new StringContent("""{"chromeosdevices":[{"serialNumber":"SN1","annotatedAssetId":"31001","recentUsers":[{"type":"USER_TYPE_MANAGED","email":"newest@example.test"},{"type":"USER_TYPE_UNMANAGED"},{"type":"USER_TYPE_MANAGED","email":"older@example.test"}]}]}""") },
        };
        var google = (await new Outside(new StationSignIns(_dir), w).Look(new("SN1", "31001", "Chromebook", "", ""))).Single(a => a.System == "Google");
        Assert.Equal("found", google.State);
        Assert.Equal(["newest@example.test", "Someone outside the school (not a managed account)", "older@example.test"], google.Recent);
        Assert.All(w.Sent, x => Assert.True(x.StartsWith("GET https://admin.googleapis.com/") || x == "POST https://oauth2.googleapis.com/token", x));
    }

    [Fact]
    public async Task Without_sign_ins_it_says_not_linked_and_sends_nothing()
    {
        var w = new Wire();
        var answers = await new Outside(new StationSignIns(Path.Combine(_dir, "nowhere")), w).Look(new("SN1", "1", "Chromebook", "", ""));
        Assert.All(answers, a => Assert.Equal("not linked", a.State));
        Assert.Empty(w.Sent);
    }
}
