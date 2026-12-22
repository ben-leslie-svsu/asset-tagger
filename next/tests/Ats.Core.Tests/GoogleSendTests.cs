using System.Net;
using System.Text;
using Ats.Hub;

namespace Ats.Core.Tests;

/// <summary>Hand-outs and check-ins for Google: what is worked out, what is recorded, and that the lock keeps it all here.</summary>
public sealed class GoogleSendTests : IDisposable
{
    readonly Room _r = new();
    readonly string _dir = Directory.CreateTempSubdirectory("ats-google-").FullName;
    public void Dispose() { _r.Dispose(); Directory.Delete(_dir, true); }

    sealed class Wire : HttpMessageHandler
    {
        public readonly List<string> Sent = [];
        public string Device = """{"deviceId":"g1","serialNumber":"SERIAL","annotatedAssetId":"","annotatedUser":"9999999"}""";
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage q, CancellationToken ct)
        {
            Sent.Add($"{q.Method} {q.RequestUri}");
            var body = q.RequestUri!.Host == "oauth2.googleapis.com" ? """{"access_token":"a","expires_in":600}""" : $$"""{"chromeosdevices":[{{Device}}]}""";
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(body) });
        }
    }

    List<GoogleSent> Waiting() => [.. _r.Station.GoogleSends().Where(g => g.State == "waiting")];

    [Fact]
    public void A_hand_out_sets_the_asset_ID_and_user_and_a_check_in_clears_the_user()
    {
        Assert.Equal(["annotatedAssetId: (none) to 31003", "annotatedUser: 9999999 to 1000006"], GooglePlan.Text(GooglePlan.For("HandOut", "31003", "1000006", "", "9999999")).Split('\n'));
        Assert.Empty(GooglePlan.For("HandOut", "31003", "1000006", "31003", "1000006"));
        Assert.Equal("annotatedUser: 1000006 to (none)", GooglePlan.Text(GooglePlan.For("CheckIn", "31003", "", "31003", "1000006")));
        Assert.Equal("annotatedAssetId: (none) to 31003", GooglePlan.Text(GooglePlan.For("CheckIn", "31003", "", "", "")));
        Assert.Empty(GooglePlan.For("CheckIn", "31003", "", "OTHER", ""));   // a check-in fills in an asset ID, never replaces one
        Assert.True(GooglePlan.Keeps("Chromebook")); Assert.False(GooglePlan.Keeps("iPad"));
    }

    [Fact]
    public void Each_hand_out_check_in_and_undo_asks_once_per_device()
    {
        _r.Mode(ScanMode.HandOut).Scan("1000006", "31003"); Assert.Equal("1000006", _r.Holder("31003"));
        var w = Assert.Single(Waiting()); Assert.Equal("31003", w.Asset);
        var ask = Assert.Single(_r.Station.GoogleWaiting(TimeSpan.Zero)); Assert.Equal(("HandOut", "1000006"), (ask.Kind, ask.User));
        _r.Desk.UndoLast(); Assert.Null(_r.Device("31003").Holder); Assert.Single(Waiting());   // the same device: still one
        // It changed while Google was being asked: not settled, so the newest is sent.
        _r.Station.GoogleDone(ask, "locked", "x", ""); Assert.Single(Waiting());
        var now = Assert.Single(_r.Station.GoogleWaiting(TimeSpan.Zero)); Assert.Equal(("CheckIn", ""), (now.Kind, now.User));
        _r.Station.GoogleDone(now, "matched", "", ""); Assert.Empty(Waiting());
        _r.Station.CheckIn(_r.Device("31001")); Assert.Equal("31001", Assert.Single(Waiting()).Asset);
        // Tagging alone doesn't.
        _r.Mode(ScanMode.Tag).Scan("5CND2001A"); Assert.Single(Waiting());
    }

    [Fact]
    public void A_retry_waits_its_turn()
    {
        _r.Station.CheckIn(_r.Device("31001"));
        var ask = Assert.Single(_r.Station.GoogleWaiting(TimeSpan.FromMinutes(5)));
        _r.Station.GoogleRetry(ask, "Google can't be reached.");
        Assert.Empty(_r.Station.GoogleWaiting(TimeSpan.FromMinutes(5)));
        _r.Clock.Pass(360); Assert.Single(_r.Station.GoogleWaiting(TimeSpan.FromMinutes(5)));
    }

    [Theory]
    [InlineData("PATCH", "https://admin.googleapis.com/admin/directory/v1/customer/my_customer/devices/chromeos/g1?projection=BASIC", """{"annotatedUser":"1"}""", true)]
    [InlineData("PATCH", "https://admin.googleapis.com/admin/directory/v1/customer/my_customer/devices/chromeos/g1?projection=BASIC", """{"annotatedAssetId":"1","annotatedUser":""}""", true)]
    [InlineData("PATCH", "https://admin.googleapis.com/admin/directory/v1/customer/my_customer/devices/chromeos/g1?projection=BASIC", """{"orgUnitPath":"/x"}""", false)]
    [InlineData("PATCH", "https://admin.googleapis.com/admin/directory/v1/customer/my_customer/devices/chromeos/g1?projection=BASIC", """{"annotatedUser":"1","notes":"x"}""", false)]
    [InlineData("PATCH", "https://admin.googleapis.com/admin/directory/v1/customer/my_customer/devices/chromeos/g1?projection=BASIC", "{}", false)]
    [InlineData("PATCH", "https://admin.googleapis.com/admin/directory/v1/customer/my_customer/devices/chromeos/g1?projection=FULL", """{"annotatedUser":"1"}""", false)]
    [InlineData("PATCH", "https://admin.googleapis.com/admin/directory/v1/customer/my_customer/users/g1?projection=BASIC", """{"annotatedUser":"1"}""", false)]
    [InlineData("POST", "https://admin.googleapis.com/admin/directory/v1/customer/my_customer/devices/chromeos/g1/action", """{"action":"disable"}""", false)]
    [InlineData("PUT", "https://admin.googleapis.com/admin/directory/v1/customer/my_customer/devices/chromeos/g1?projection=BASIC", """{"annotatedUser":"1"}""", false)]
    [InlineData("PATCH", "http://admin.googleapis.com/admin/directory/v1/customer/my_customer/devices/chromeos/g1?projection=BASIC", """{"annotatedUser":"1"}""", false)]
    [InlineData("PATCH", "https://elsewhere.example.test/admin/directory/v1/customer/my_customer/devices/chromeos/g1?projection=BASIC", """{"annotatedUser":"1"}""", false)]
    public async Task The_write_lock_lets_out_one_kind_of_change_and_only_when_unlocked(string method, string url, string body, bool kind)
    {
        Assert.Equal(kind, GoogleWriteGate.Allowed(new HttpMethod(method), new Uri(url), body));
        var w = new Wire();
        using var locked = new HttpClient(new GoogleWriteGate(false, w));
        var e = await Assert.ThrowsAnyAsync<Exception>(() => locked.SendAsync(new HttpRequestMessage(new HttpMethod(method), url) { Content = new StringContent(body) }));
        Assert.IsType(kind ? typeof(GoogleLockedException) : typeof(ReadOnlyException), e);
        Assert.Empty(w.Sent);
        using var open = new HttpClient(new GoogleWriteGate(true, w));
        if (kind) { using var r = await open.SendAsync(new HttpRequestMessage(new HttpMethod(method), url) { Content = new StringContent(body) }); Assert.Single(w.Sent); }
        else { await Assert.ThrowsAsync<ReadOnlyException>(() => open.SendAsync(new HttpRequestMessage(new HttpMethod(method), url) { Content = new StringContent(body) })); Assert.Empty(w.Sent); }
    }

    [Fact]
    public async Task Locked_what_would_be_sent_is_recorded_and_nothing_is_changed()
    {
        if (!OperatingSystem.IsWindows()) return;   // the station's sign-ins are Windows-only
        File.WriteAllText(Path.Combine(_dir, "client_secret_test.apps.json"), """{"installed":{"client_id":"id.example.test","client_secret":"made-up","token_uri":"https://oauth2.googleapis.com/token"}}""", Encoding.UTF8);
        File.WriteAllText(Path.Combine(_dir, "google-signin.dat"), $$"""{"Email":"tech@example.test","Token":"{{StationSignIns.Close("refresh")}}"}""", Encoding.UTF8);
        var w = new Wire(); var outside = new Outside(new StationSignIns(_dir), w);
        var sender = new GoogleSender(_r.Station, new Lock(), outside);

        _r.Station.HandOut(_r.Station.FindPerson("1000006")!, _r.Device("31003"));
        w.Device = w.Device.Replace("SERIAL", _r.Device("31003").Serial);
        await sender.Once();
        var g = Assert.Single(_r.Station.GoogleSends());
        Assert.Equal(("locked", "HandOut"), (g.State, g.Kind));
        Assert.Equal("annotatedAssetId: (none) to 31003\nannotatedUser: 9999999 to 1000006", g.Plan);
        Assert.All(w.Sent, s => Assert.True(s.StartsWith("GET https://admin.googleapis.com/") || s == "POST https://oauth2.googleapis.com/token", s));
        Assert.DoesNotContain(w.Sent, s => s.StartsWith("PATCH"));
        Assert.Equal("1000006", _r.Device("31003").Holder!.PersonKey);   // Google's user is never copied back

        // An iPad is Jamf's: Google is not asked.
        _r.Station.CheckIn(_r.Device("31001")); _r.Sql("UPDATE device SET type = 'iPad' WHERE id = ?1 RETURNING 1", _r.Device("31001").Id);
        var n = w.Sent.Count; await sender.Once();
        Assert.Equal("skipped", _r.Station.GoogleSends()[0].State); Assert.Equal(n, w.Sent.Count);
    }
}
