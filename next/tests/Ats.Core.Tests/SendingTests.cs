using System.Net;
using System.Text;
using Ats.Hub;

namespace Ats.Core.Tests;

/// <summary>Hand-outs and check-ins for Google and SolarWinds: what is worked out, what is recorded, and that the lock keeps it all here.</summary>
public sealed class SendingTests : IDisposable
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

    List<Sent> Waiting() => [.. _r.Station.Sends(Outward.Google).Where(g => g.State == "waiting")];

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
        var ask = Assert.Single(_r.Station.Waiting(Outward.Google, TimeSpan.Zero)); Assert.Equal(("HandOut", "1000006"), (ask.Kind, ask.User));
        _r.Desk.UndoLast(); Assert.Null(_r.Device("31003").Holder); Assert.Single(Waiting());   // the same device: still one
        // It changed while Google was being asked: not settled, so the newest is sent.
        _r.Station.Settle(Outward.Google, ask, "locked", "x", ""); Assert.Single(Waiting());
        var now = Assert.Single(_r.Station.Waiting(Outward.Google, TimeSpan.Zero)); Assert.Equal(("CheckIn", ""), (now.Kind, now.User));
        _r.Station.Settle(Outward.Google, now, "matched", "", ""); Assert.Empty(Waiting());
        _r.Station.CheckIn(_r.Device("31001")); Assert.Equal("31001", Assert.Single(Waiting()).Asset);
        // Tagging alone doesn't.
        _r.Mode(ScanMode.Tag).Scan("5CND2001A"); Assert.Single(Waiting());
    }

    [Fact]
    public void A_retry_waits_its_turn()
    {
        _r.Station.CheckIn(_r.Device("31001"));
        var ask = Assert.Single(_r.Station.Waiting(Outward.Google, TimeSpan.FromMinutes(5)));
        _r.Station.Retry(Outward.Google, ask, "Google can't be reached.");
        Assert.Empty(_r.Station.Waiting(Outward.Google, TimeSpan.FromMinutes(5)));
        _r.Clock.Pass(360); Assert.Single(_r.Station.Waiting(Outward.Google, TimeSpan.FromMinutes(5)));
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
        Assert.IsType(kind ? typeof(SendLockedException) : typeof(ReadOnlyException), e);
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
        var g = Assert.Single(_r.Station.Sends(Outward.Google));
        Assert.Equal(("locked", "HandOut"), (g.State, g.Kind));
        Assert.Equal("annotatedAssetId: (none) to 31003\nannotatedUser: 9999999 to 1000006", g.Plan);
        Assert.All(w.Sent, s => Assert.True(s.StartsWith("GET https://admin.googleapis.com/") || s == "POST https://oauth2.googleapis.com/token", s));
        Assert.DoesNotContain(w.Sent, s => s.StartsWith("PATCH"));
        Assert.Equal("1000006", _r.Device("31003").Holder!.PersonKey);   // Google's user is never copied back

        // An iPad is Jamf's: Google is not asked.
        _r.Station.CheckIn(_r.Device("31001")); _r.Sql("UPDATE device SET type = 'iPad' WHERE id = ?1 RETURNING 1", _r.Device("31001").Id);
        var n = w.Sent.Count; await sender.Once();
        Assert.Equal("skipped", _r.Station.Sends(Outward.Google)[0].State); Assert.Equal(n, w.Sent.Count);
    }

    [Fact]
    public void SolarWinds_gets_the_status_site_and_service_date()
    {
        var today = new DateOnly(2026, 12, 22);
        var spare = _r.Device("31003");
        Assert.Equal(("Spare", false), (SolarWindsPlan.Status(spare).Status, SolarWindsPlan.Status(spare).Skip));
        Assert.Equal("Operational", SolarWindsPlan.Status(_r.Device("31001")).Status);   // handed out
        Assert.Equal("Operational", SolarWindsPlan.Status(_r.Device("31009")).Status);   // a loaner out on loan
        Assert.Equal("Spare", SolarWindsPlan.Status(_r.Device("31008")).Status);         // a loaner in the pool
        Assert.Equal("Stolen", SolarWindsPlan.Status(_r.Device("31010")).Status);
        Assert.True(SolarWindsPlan.Status(_r.Device("31006")).Skip);                     // not collected
        Assert.Equal("", SolarWindsPlan.Status(_r.Device("31005")).Status);               // broken: left as it is
        Assert.Equal("Molly Stark Elementary", SolarWindsPlan.Site("Molly Stark School")); Assert.Equal("AMHS", SolarWindsPlan.Site("AMHS"));
        var d = spare with { Building = "AMHS" };
        Assert.Equal(["status: Operational to Spare", "site: (none) to AMHS", "Service Date: Dec 01, 2026 to Dec 22, 2026"], Plans.Text(SolarWindsPlan.For(d, today, "Operational", "", "Dec 01, 2026")).Split('\n'));
        Assert.Empty(SolarWindsPlan.For(d, today, "Spare", "AMHS", "Dec 22, 2026"));
        // Stolen: the status only, the date and site stay.
        Assert.Equal("status: Spare to Stolen", Plans.Text(SolarWindsPlan.For(_r.Device("31010") with { Building = "AMHS" }, today, "Spare", "", "")));
    }

    [Fact]
    public void An_IT_repair_loaner_gets_no_user_in_Google_like_any_loaner()
    {
        _r.Do("31001", "repair"); _r.Fill(("problem", "Cracked screen"), ("loaner", "31003"));
        Assert.Equal("1000001", _r.Holder("31003"));   // theirs in ATS while the repair lasts
        var a = Assert.Single(_r.Station.Waiting(Outward.Google, TimeSpan.Zero), x => x.Device.Asset == "31003");
        Assert.Equal(("", "CheckIn"), (a.User, a.Kind));
        Assert.Equal("", _r.Station.OutsideUser(_r.Device("31003")));
        // Its own device, once back with them, is theirs in Google again.
        _r.Do("31001", "repairdone"); _r.Fill(("next", "back"), ("note", ""));
        Assert.Equal("1000001", _r.Station.OutsideUser(_r.Device("31001")));
    }

    [Fact]
    public void Tagging_a_hand_out_and_a_check_in_ask_SolarWinds()
    {
        _r.Mode(ScanMode.Tag).Scan("5CND2001A");
        Assert.Single(_r.Station.Sends(Outward.SolarWinds)); Assert.Empty(_r.Station.Sends(Outward.Google));
        _r.Station.CheckIn(_r.Device("31001")); Assert.Equal(2, _r.Station.Sends(Outward.SolarWinds).Count); Assert.Single(_r.Station.Sends(Outward.Google));
    }

    [Theory]
    [InlineData("PUT", "https://api.example.test/other_assets/12.json", """{"other_asset":{"status":{"name":"Spare"}}}""", true)]
    [InlineData("PUT", "https://api.example.test/other_assets/12.json", """{"other_asset":{"site":{"name":"AMHS"},"custom_fields_values":{"custom_fields_value":[{"name":"Service Date","value":"Dec 22, 2026"}]}}}""", true)]
    [InlineData("PUT", "https://api.example.test/other_assets/12.json", """{"other_asset":{"custom_fields_values":{"custom_fields_value":[{"name":"Owner","value":"x"}]}}}""", false)]
    [InlineData("PUT", "https://api.example.test/other_assets/12.json", """{"other_asset":{"status":{"name":"Spare"},"add_to_tag_list":"x"}}""", false)]
    [InlineData("PUT", "https://api.example.test/other_assets/12.json", """{"other_asset":{"owner":{"email":"x@example.test"}}}""", false)]
    [InlineData("PUT", "https://api.example.test/other_assets/12.json", """{"other_asset":{"status":{"name":"Spare","id":1}}}""", false)]
    [InlineData("PUT", "https://api.example.test/other_assets/12.json", """{"other_asset":{}}""", false)]
    [InlineData("DELETE", "https://api.example.test/other_assets/12.json", "", false)]
    [InlineData("POST", "https://api.example.test/other_assets.json", """{"other_asset":{"status":{"name":"Spare"}}}""", false)]
    [InlineData("PUT", "https://api.example.test/hardwares/12.json", """{"other_asset":{"status":{"name":"Spare"}}}""", false)]
    [InlineData("PUT", "https://elsewhere.example.test/other_assets/12.json", """{"other_asset":{"status":{"name":"Spare"}}}""", false)]
    public async Task The_SolarWinds_lock_lets_out_one_kind_of_change_and_only_when_unlocked(string method, string url, string body, bool kind)
    {
        Assert.Equal(kind, SolarWindsWriteGate.Allowed(new HttpMethod(method), new Uri(url), "api.example.test", body));
        var w = new Wire();
        using var locked = new HttpClient(new SolarWindsWriteGate(false, "api.example.test", w));
        var e = await Assert.ThrowsAnyAsync<Exception>(() => locked.SendAsync(new HttpRequestMessage(new HttpMethod(method), url) { Content = new StringContent(body) }));
        Assert.IsType(kind ? typeof(SendLockedException) : typeof(ReadOnlyException), e);
        Assert.Empty(w.Sent);
    }

    [Fact]
    public async Task Locked_SolarWinds_is_looked_up_and_what_would_be_sent_recorded()
    {
        if (!OperatingSystem.IsWindows()) return;
        File.WriteAllText(Path.Combine(_dir, "solarwinds-signin.dat"), $$"""{"Api":"https://api.example.test","Token":"{{StationSignIns.Close("tok")}}"}""", Encoding.UTF8);
        _r.Station.CheckIn(_r.Device("31001")); var serial = _r.Device("31001").Serial;
        var w = new SwWire { Asset = $$"""[{"id":12,"serial_number":"{{serial}}","asset_id":"31001","status":{"name":"Operational"},"site":{"name":""},"custom_fields_values":[{"name":"Service Date","value":"Dec 01, 2026"}]}]""" };
        var sender = new SolarWindsSender(_r.Station, new Lock(), new Outside(new StationSignIns(_dir), w));
        await sender.Once();
        var g = _r.Station.Sends(Outward.SolarWinds)[0];
        Assert.Equal(("locked", "Spare"), (g.State, g.Kind));
        Assert.StartsWith("status: Operational to Spare", g.Plan); Assert.Contains("Service Date: Dec 01, 2026 to", g.Plan);
        Assert.All(w.Sent, s => Assert.StartsWith("GET https://api.example.test/other_assets.json?", s));
        // One SolarWinds keeps as a duplicate is never changed.
        w.Asset = w.Asset.Replace("Operational", "Duplicate"); _r.Station.CheckIn(_r.Device("31002")); w.Asset = w.Asset.Replace(serial, _r.Device("31002").Serial);
        await sender.Once();
        Assert.Equal("skipped", _r.Station.Sends(Outward.SolarWinds)[0].State);
    }

    [System.Runtime.Versioning.SupportedOSPlatform("windows")]
    SolarWindsSender SwSender(SwWire w, bool unlocked = false)
    {
        File.WriteAllText(Path.Combine(_dir, "solarwinds-signin.dat"), $$"""{"Api":"https://api.example.test","Token":"{{StationSignIns.Close("tok")}}"}""", Encoding.UTF8);
        return new SolarWindsSender(_r.Station, new Lock(), new Outside(new StationSignIns(_dir), w, sendToSolarWinds: unlocked));
    }

    [Fact]
    public void Lost_or_stolen_asks_SolarWinds()
    {
        _r.Do("31014", "gone"); _r.Fill(("kind", "lost"), ("what", "Left on a bus"));
        Assert.Contains(_r.Station.Sends(Outward.SolarWinds), s => s.Asset == "31014");
    }

    [Fact]
    public async Task A_timeout_leaves_it_waiting_and_the_sender_going()
    {
        if (!OperatingSystem.IsWindows()) return;
        _r.Station.CheckIn(_r.Device("31001"));
        var sender = SwSender(new SwWire { Slow = true });
        await sender.Once();   // a timeout no longer escapes and ends the loop
        var g = _r.Station.Sends(Outward.SolarWinds)[0];
        Assert.Equal(("waiting", 1), (g.State, g.Tries)); Assert.Contains("didn't answer in time", g.Note);
    }

    [Fact]
    public async Task An_asset_ID_on_another_serial_in_SolarWinds_is_not_changed()
    {
        if (!OperatingSystem.IsWindows()) return;
        _r.Station.CheckIn(_r.Device("31001"));
        var w = new SwWire { ById = """[{"id":12,"serial_number":"OLDSERIAL1","asset_id":"31001","status":{"name":"Operational"},"site":{"name":""}}]""" };
        await SwSender(w).Once();
        var g = _r.Station.Sends(Outward.SolarWinds)[0];
        Assert.Equal("waiting", g.State); Assert.Contains("has no asset with serial", g.Note);
        // With no serial there, the asset ID is enough.
        w.ById = w.ById.Replace("OLDSERIAL1", ""); _r.Clock.Pass(400); await SwSender(w).Once();
        Assert.Equal("locked", _r.Station.Sends(Outward.SolarWinds)[0].State);
    }

    [Fact]
    public async Task Sent_but_not_shown_is_sent_a_few_times_then_left()
    {
        if (!OperatingSystem.IsWindows()) return;
        _r.Station.CheckIn(_r.Device("31001")); var serial = _r.Device("31001").Serial;
        var asset = $$"""{"id":12,"serial_number":"{{serial}}","asset_id":"31001","status":{"name":"Operational"},"site":{"name":""},"custom_fields_values":[{"name":"Service Date","value":"{{_r.Station.Today.ToString("MMM dd, yyyy", System.Globalization.CultureInfo.InvariantCulture)}}"}]}""";
        var w = new SwWire { Asset = $"[{asset}]", Back = asset };   // SolarWinds takes the change but still shows Operational
        var sender = SwSender(w, unlocked: true);
        for (var i = 1; i < Sender.MostResends; i++) { await sender.Once(); _r.Clock.Pass(400); Assert.Equal("waiting", _r.Station.Sends(Outward.SolarWinds)[0].State); }
        await sender.Once();
        var g = _r.Station.Sends(Outward.SolarWinds)[0];
        Assert.Equal("skipped", g.State); Assert.Contains("check it there", g.Note);
        Assert.Equal(Sender.MostResends, w.Sent.Count(s => s.StartsWith("PUT", StringComparison.Ordinal)));
    }

    sealed class SwWire : HttpMessageHandler
    {
        public readonly List<string> Sent = [];
        public string Asset = "[]", ById = "[]", Back = "{}";
        public bool Slow;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage q, CancellationToken ct)
        {
            Sent.Add($"{q.Method} {q.RequestUri}");
            if (Slow) throw new TaskCanceledException("The request was canceled due to the configured HttpClient.Timeout of 20 seconds elapsing.");
            if (q.Method == HttpMethod.Put) return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(Back) });
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(q.RequestUri!.Query.StartsWith("?serial_number") ? Asset : q.RequestUri!.Query.StartsWith("?asset_id") ? ById : "[]") });
        }
    }
}
