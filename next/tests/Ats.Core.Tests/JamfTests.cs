using System.Net;
using System.Text;
using Ats.Hub;

namespace Ats.Core.Tests;

/// <summary>Hand-outs, check-ins and cart moves of iPads and Macs for Jamf: what is worked out, and that the lock keeps it here.</summary>
public sealed class JamfTests : IDisposable
{
    readonly Room _r = new();
    readonly string _dir = Directory.CreateTempSubdirectory("ats-jamf-").FullName;
    public void Dispose() { _r.Dispose(); Directory.Delete(_dir, true); }

    static readonly JamfFacts Spare = new("North School", "", "", false);
    static List<string> Lines(string kind, string asset, string user, JamfFacts ours, JamfPlan.Theirs j, IReadOnlyCollection<string>? b) => [.. JamfPlan.For(kind, asset, user, ours, j, b).Plan.Select(f => Plans.Text([f]))];

    [Fact]
    public void A_hand_out_sets_the_username_building_and_a_missing_asset_tag()
    {
        string[] north = ["North School", "South School"];
        Assert.Equal(["asset tag: (none) to 31001", "username: (none) to 1000001", "building: (none) to North School"], Lines("HandOut", "31001", "1000001", Spare, new("", "", "", "", ""), north));
        Assert.Empty(Lines("HandOut", "31001", "1000001", Spare, new("31001", "1000001", "north school", "", ""), north));
        // A different asset tag is left as it is, and said so.
        var (plan, notes) = JamfPlan.For("HandOut", "31001", "1000001", Spare, new("OTHER", "1000001", "North School", "", ""), north);
        Assert.Empty(plan); Assert.Contains("different asset tag (OTHER)", Assert.Single(notes));
        // A building Jamf hasn't, or Jamf's buildings unread: not sent.
        Assert.Contains("no building named North School", Assert.Single(JamfPlan.For("HandOut", "31001", "1000001", Spare, new("31001", "1000001", "", "", ""), ["South School"]).Notes));
        Assert.Contains("couldn't be read", Assert.Single(JamfPlan.For("HandOut", "31001", "1000001", Spare, new("31001", "1000001", "", "", ""), null).Notes));
    }

    [Fact]
    public void A_check_in_clears_the_username_and_moves_the_building_only_with_the_setting()
    {
        string[] north = ["North School"];
        Assert.Equal(["username: 1000001 to (none)"], Lines("CheckIn", "31001", "", Spare, new("31001", "1000001", "South School", "", ""), north));
        Assert.Equal(["username: 1000001 to (none)", "building: South School to North School"], Lines("CheckIn", "31001", "", Spare with { MovesToSchool = true }, new("31001", "1000001", "South School", "", ""), north));
        // Out of a cart: the slot label is cleared, a room that isn't one is left.
        Assert.Equal(["room: Cart one #4 to (none)"], Lines("CheckIn", "31001", "", Spare, new("31001", "", "", "Cart one #4", ""), north));
        Assert.Empty(Lines("CheckIn", "31001", "", Spare, new("31001", "", "", "Room 114", ""), north));
        // In a cart: the slot; slot not known: the room is left.
        Assert.Equal(["room: Room 114 to Cart one #5"], Lines("Cart", "31001", "", Spare with { Room = "Cart one #5" }, new("31001", "", "North School", "Room 114", ""), north));
        Assert.Empty(Lines("Cart", "31001", "", Spare with { Room = null }, new("31001", "", "North School", "Cart one #4", ""), north));
        // The PO from tagging, only when Jamf has none; ATS's own notes aren't one.
        Assert.Equal(["PO number: (none) to PO 2291"], Lines("CheckIn", "31001", "", Spare with { Po = "PO 2291" }, new("31001", "", "", "", ""), north));
        Assert.Empty(Lines("CheckIn", "31001", "", Spare with { Po = "PO 2291" }, new("31001", "", "", "", "PO 1"), north));
        Assert.Equal("", JamfPlan.PoFrom("Imported from the old list")); Assert.Equal("", JamfPlan.PoFrom("Reassigned from 31009")); Assert.Equal("", JamfPlan.PoFrom("added by hand: it had its label already")); Assert.Equal("PO 2291", JamfPlan.PoFrom(" PO 2291 "));
        Assert.Equal(("mobiledevices", "computers", "", ""), (JamfPlan.Kind("iPad"), JamfPlan.Kind("MacBook Air"), JamfPlan.Kind("Chromebook"), JamfPlan.Kind("Windows laptop")));
    }

    void Apple(string asset, string type = "iPad") => _r.Sql("UPDATE device SET type = ?2 WHERE id = ?1 RETURNING 1", _r.Device(asset).Id, type);

    [Fact]
    public void An_iPad_handed_out_checked_in_or_moved_into_a_cart_asks_Jamf_and_a_Chromebook_doesnt()
    {
        _r.Station.CheckIn(_r.Device("31002")); Assert.Empty(_r.Station.Sends(Outward.Jamf));   // a Chromebook
        Apple("31001"); _r.Station.CheckIn(_r.Device("31001"));
        var ask = Assert.Single(_r.Station.Waiting(Outward.Jamf, TimeSpan.Zero)); Assert.Equal(("CheckIn", ""), (ask.Kind, ask.User));
        Assert.Equal("", ask.Jamf!.Room);
        _r.Station.Settle(Outward.Jamf, ask, "locked", "", "");
        _r.Station.PutInCart(_r.Device("31001"), _r.Station.FindCart("C1")!.Id, 5);
        ask = Assert.Single(_r.Station.Waiting(Outward.Jamf, TimeSpan.Zero));
        Assert.Equal(("Cart", "Cart one #5"), (ask.Kind, ask.Jamf!.Room));
        Apple("31003", "MacBook Air"); _r.Station.HandOut(_r.Station.FindPerson("1000006")!, _r.Device("31003"));
        Assert.Contains(_r.Station.Waiting(Outward.Jamf, TimeSpan.Zero), a => a.Kind == "HandOut" && a.User == "1000006");
    }

    [Fact]
    public void A_school_can_have_its_own_Jamf_building_name()
    {
        var north = _r.Station.Schools().First(x => x.Name == "North School");
        _r.Station.SaveSchool(north.Id, "North School", north.Ou, "", "North Elementary (iPads)");
        Assert.Equal("North Elementary (iPads)", _r.Station.GetSchool(north.Id).Jamf);
        _r.Station.SetBuilding(_r.Device("31001"), "North School"); Apple("31001"); _r.Station.CheckIn(_r.Device("31001"));
        Assert.Equal("North Elementary (iPads)", Assert.Single(_r.Station.Waiting(Outward.Jamf, TimeSpan.Zero)).Jamf!.Building);
        _r.Station.SaveSchool(north.Id, "North School", north.Ou, "", "north school");   // its own name again: cleared
        Assert.Equal("", _r.Station.GetSchool(north.Id).Jamf);
        Assert.Throws<RefusedException>(() => _r.Station.SaveSchool(north.Id, "North School", north.Ou, ""));   // nothing changed, Jamf name left
    }

    [Fact]
    public void Jamf_flags_what_doesnt_add_up()
    {
        var now = new DateTimeOffset(2026, 12, 23, 12, 0, 0, TimeSpan.Zero);
        var ok = new JamfPlan.Health(false, true, true, null, null, false, "31001", now.AddDays(-2), false);
        Assert.Empty(JamfPlan.Flags(ok, "31001", "InService", now));
        Assert.Equal(["Not supervised.", "Lost Mode is on.", "Jamf has asset tag 31009.", "No Jamf update for 45 days."],
            JamfPlan.Flags(ok with { Supervised = false, LostMode = true, Asset = "31009", LastSeen = now.AddDays(-45) }, "31001", "InService", now));
        Assert.Equal(["Not managed in Jamf.", "No asset tag in Jamf."], JamfPlan.Flags(ok with { Managed = false, Asset = "" }, "31001", "Decommissioned", now));
        Assert.Equal(["Decommissioned here, still managed in Jamf."], JamfPlan.Flags(ok, "31001", "Decommissioned", now));
        var mac = new JamfPlan.Health(true, true, false, false, false, false, "31001", now.AddDays(-31), true);
        Assert.Equal(["Not enrolled through Automated Device Enrollment.", "FileVault is off.", "No Jamf check-in for 31 days."], JamfPlan.Flags(mac, "31001", "InService", now));
    }

    [Fact]
    public void A_Macs_record_is_read_for_its_flags()
    {
        using var doc = System.Text.Json.JsonDocument.Parse("""
            {"general":{"asset_tag":"31001","supervised":false,"remote_management":{"managed":true},"management_status":{"enrolled_via_dep":true},"last_contact_time_epoch":1766000000000},
             "security":{"lost_mode_enabled":false},
             "hardware":{"storage":[{"device":{"partitions":[{"name":"Macintosh HD (Boot Partition)","type":"boot","filevault2_status":"Encrypted"}]}}]}}
            """);
        var h = Outside.JamfHealth(doc.RootElement, true);
        Assert.Equal((true, true, (bool?)true, (bool?)true, false, true), (h.Mac, h.Managed, h.Ade, h.FileVault, h.LostMode, h.CheckIn));
        Assert.Equal(DateTimeOffset.FromUnixTimeMilliseconds(1766000000000), h.LastSeen);
    }

    [Fact]
    public void Jamfs_copy_is_matched_to_ATS_by_serial()
    {
        Apple("31001"); Apple("31002"); Apple("31003", "MacBook Air");
        var seen = _r.Station.Now.UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ssZ");
        JamfRow J(string serial, string asset, string kind = "mobiledevices", bool managed = true) => new(kind, "1", serial, "", asset, "", "", managed, true, seen, "", "", "");
        Assert.Equal("Read 4 iPads and 0 Macs from Jamf.", _r.Station.SaveJamfCopy([
            J(_r.Device("31001").Serial, "31001"), J(_r.Device("31002").Serial.ToLowerInvariant(), "31099", managed: false), J("NEWSERIAL1", ""), J("NEWSERIAL2", "31004")]));
        var (at, rows) = _r.Station.JamfInventory();
        Assert.NotEqual("", at);
        string Key(string serial) => rows.Single(r => r.Serial.Equals(serial, StringComparison.OrdinalIgnoreCase)).Key;
        Assert.Equal("InAts", Key(_r.Device("31001").Serial));
        Assert.Equal("TagDiffers", Key(_r.Device("31002").Serial));
        Assert.Contains("Not managed in Jamf.", rows.Single(r => r.Key == "TagDiffers").Flags);
        Assert.Equal("NoTag", Key("NEWSERIAL1"));
        Assert.Equal("TagUsed", Key("NEWSERIAL2"));   // 31004 is on another device here
        Assert.Equal("NotInJamf", Key(_r.Device("31003").Serial));   // the Mac
        Assert.Equal("Read 0 iPads and 0 Macs from Jamf.", _r.Station.SaveJamfCopy([]));   // replaced, not added to
    }

    [Fact]
    public void Checked_rows_of_the_Jamf_list_are_added_or_get_their_type()
    {
        Apple("31001"); Apple("31003", "MacBook Air");
        var seen = _r.Station.Now.UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ssZ");
        JamfRow J(string serial, string asset) => new("mobiledevices", "1", serial, "", asset, "", "", true, true, seen, "", "", "");
        var mac = _r.Device("31003").Serial;
        _r.Station.SaveJamfCopy([J(_r.Device("31001").Serial, "31001"), J(mac, "31003"), J("5CND7777X", "31077"), J("NEWSERIAL4", "")]);
        var said = _r.Station.JamfAddChecked(["5CND7777X", "NEWSERIAL4"]);
        Assert.StartsWith("Added 1 to ATS", said);
        Assert.Contains("NEWSERIAL4: not in ats: no asset tag in jamf", said);
        Assert.Equal(("iPad", "5CND7777X"), (_r.Device("31077").Type, _r.Device("31077").Serial));
        Assert.StartsWith("Set the type of 1 from Jamf.", _r.Station.JamfSetTypes([mac, "5CND7777X"]));
        Assert.Equal("iPad", _r.Device("31003").Type);
        Assert.Equal("InAts", _r.Station.JamfChecked([mac]).Single().Key);
    }

    [Fact]
    public void A_change_from_the_Jamf_list_sends_only_what_differs()
    {
        var now = new JamfPlan.Theirs("31001", "9100001", "North", "Cart 1", "PO-1");
        Assert.Equal("room: Cart 1 to Room 5", Plans.Text(Station.JamfListPlan(now, "edit", "31001", null, "Room 5", "PO-1")));
        Assert.Empty(Station.JamfListPlan(now, "tags", "31001", null, null, null));
        Assert.Equal("asset tag: (none) to 31001", Plans.Text(Station.JamfListPlan(now with { Asset = "" }, "tags", "31001", null, null, null)));
        Assert.Equal("building: North to Recycled\nroom: Cart 1 to (none)\nusername: 9100001 to (none)", Plans.Text(Station.JamfListPlan(now, "retire", "31001", "Recycled", null, null)));
        Assert.Throws<RefusedException>(() => Station.JamfListPlan(now, "wipe", "", null, null, null));
    }

    [Fact]
    public void Marking_retired_decommissions_in_ATS_unless_somebody_has_it()
    {
        Apple("31001"); Apple("31003");   // 31001 is handed out, 31003 isn't
        Assert.Null(_r.Station.JamfRetireHere(_r.Device("31003")));
        Assert.Equal("Decommissioned", _r.Device("31003").Condition);
        Assert.Contains("Check it in first", _r.Station.JamfRetireHere(_r.Device("31001")));
    }

    [Fact]
    public async Task Every_iPad_and_Mac_is_read_page_by_page_without_user_fields()
    {
        if (!OperatingSystem.IsWindows()) return;
        SignIn();
        var w = new JamfWire { Serial = "SER-1" };
        var rows = await new Outside(new StationSignIns(_dir), w).ReadAllJamf();
        Assert.Equal(["mobiledevices SER-1 31001 Pages lab true 2026-12-01T10:00:00Z", "mobiledevices SER-2   true ", "computers MAC-1 31007 North School 14.2 (23C64)"],
            rows.Select(r => r.Kind == "computers" ? $"{r.Kind} {r.Serial} {r.Asset} {r.Building} {r.Os}" : $"{r.Kind} {r.Serial} {r.Asset} {r.Room} {r.Managed.ToString().ToLowerInvariant()} {r.LastSeen}"));
        Assert.Contains(w.Sent, s => s.Contains("/api/v2/mobile-devices/detail?") && s.Contains("page=1"));
        Assert.Contains(w.Sent, s => s.Contains("/api/v1/computers-inventory?"));
        Assert.DoesNotContain(w.Sent, s => s.StartsWith("PUT") || s.Contains("/api/v2/computers-inventory"));
    }

    const string Host = "jamf.example.test";
    const string Put = "https://jamf.example.test/JSSResource/mobiledevices/id/7";

    [Theory]
    [InlineData("PUT", Put, "<mobile_device><location><username>1000001</username></location></mobile_device>", true)]
    [InlineData("PUT", Put, """<?xml version="1.0" encoding="UTF-8"?><mobile_device><general><asset_tag>31001</asset_tag></general><location><username/><building>North</building><room>Cart one #5</room></location><purchasing><po_number>PO 1</po_number></purchasing></mobile_device>""", true)]
    [InlineData("PUT", "https://jamf.example.test/JSSResource/computers/id/7", "<computer><location><room/></location></computer>", true)]
    [InlineData("PUT", "https://jamf.example.test/JSSResource/computers/id/7", "<mobile_device><location><room/></location></mobile_device>", false)]
    [InlineData("PUT", Put, "<mobile_device><general><name>x</name></general></mobile_device>", false)]
    [InlineData("PUT", Put, "<mobile_device><general><managed>false</managed></general></mobile_device>", false)]
    [InlineData("PUT", Put, "<mobile_device><location><email_address>x@example.test</email_address></location></mobile_device>", false)]
    [InlineData("PUT", Put, "<mobile_device><location><username>1</username><username>2</username></location></mobile_device>", false)]
    [InlineData("PUT", Put, "<mobile_device><location><username><b>1</b></username></location></mobile_device>", false)]
    [InlineData("PUT", Put, "<mobile_device><extension_attributes/></mobile_device>", false)]
    [InlineData("PUT", Put, "<mobile_device></mobile_device>", false)]
    [InlineData("PUT", Put, "<!DOCTYPE x [<!ENTITY e 'a'>]><mobile_device><location><room>&e;</room></location></mobile_device>", false)]
    [InlineData("PUT", "https://jamf.example.test/JSSResource/mobiledevicegroups/id/4", "<mobile_device_group><mobile_device_additions><mobile_device><id>7</id></mobile_device></mobile_device_additions></mobile_device_group>", true)]
    [InlineData("PUT", "https://jamf.example.test/JSSResource/mobiledevicegroups/id/4", "<mobile_device_group><mobile_device_deletions><mobile_device><id>7</id></mobile_device></mobile_device_deletions></mobile_device_group>", true)]
    [InlineData("PUT", "https://jamf.example.test/JSSResource/computergroups/id/4", "<computer_group><computer_additions><computer><id>7</id></computer></computer_additions></computer_group>", true)]
    [InlineData("PUT", "https://jamf.example.test/JSSResource/mobiledevicegroups/id/4", "<mobile_device_group><name>Renamed</name></mobile_device_group>", false)]
    [InlineData("PUT", "https://jamf.example.test/JSSResource/mobiledevicegroups/id/4", "<mobile_device_group><is_smart>true</is_smart></mobile_device_group>", false)]
    [InlineData("PUT", "https://jamf.example.test/JSSResource/mobiledevicegroups/id/4", "<mobile_device_group><mobile_devices><mobile_device><id>7</id></mobile_device></mobile_devices></mobile_device_group>", false)]
    [InlineData("PUT", "https://jamf.example.test/JSSResource/mobiledevicegroups/id/4", "<mobile_device_group><mobile_device_additions><mobile_device><id>7</id></mobile_device><mobile_device><id>8</id></mobile_device></mobile_device_additions></mobile_device_group>", false)]
    [InlineData("PUT", "https://jamf.example.test/JSSResource/mobiledevicegroups/id/4", "<mobile_device_group><mobile_device_additions><mobile_device><serial_number>X</serial_number></mobile_device></mobile_device_additions></mobile_device_group>", false)]
    [InlineData("PUT", "https://jamf.example.test/JSSResource/mobiledevicegroups/id/4", "<mobile_device_group><mobile_device_additions><mobile_device><id>7</id></mobile_device></mobile_device_additions><name>x</name></mobile_device_group>", false)]
    [InlineData("PUT", "https://jamf.example.test/JSSResource/computergroups/id/4", "<mobile_device_group><mobile_device_additions><mobile_device><id>7</id></mobile_device></mobile_device_additions></mobile_device_group>", false)]
    [InlineData("POST", "https://jamf.example.test/JSSResource/mobiledevicegroups/id/0", "<mobile_device_group><name>New</name></mobile_device_group>", false)]
    [InlineData("DELETE", "https://jamf.example.test/JSSResource/mobiledevicegroups/id/4", "", false)]
    [InlineData("POST", "https://jamf.example.test/JSSResource/mobiledevicecommands/command/EraseDevice/id/7", "", false)]
    [InlineData("DELETE", Put, "", false)]
    [InlineData("PUT", "https://jamf.example.test/JSSResource/mobiledevices/serialnumber/X", "<mobile_device><location><room/></location></mobile_device>", false)]
    [InlineData("PUT", "https://elsewhere.example.test/JSSResource/mobiledevices/id/7", "<mobile_device><location><room/></location></mobile_device>", false)]
    public async Task The_Jamf_lock_lets_out_one_kind_of_change_and_only_when_unlocked(string method, string url, string body, bool kind)
    {
        Assert.Equal(kind, JamfWriteGate.Allowed(new HttpMethod(method), new Uri(url), Host, body));
        var w = new JamfWire();
        using var locked = new HttpClient(new JamfWriteGate(false, Host, w));
        var e = await Assert.ThrowsAnyAsync<Exception>(() => locked.SendAsync(new HttpRequestMessage(new HttpMethod(method), url) { Content = new StringContent(body) }));
        Assert.IsType(kind ? typeof(SendLockedException) : typeof(ReadOnlyException), e);
        Assert.Empty(w.Sent);
    }

    [System.Runtime.Versioning.SupportedOSPlatform("windows")]
    void SignIn() => File.WriteAllText(Path.Combine(_dir, "jamf-signin.dat"),
        $$"""{"Url":"https://{{Host}}","ClientId":"read","Secret":"{{StationSignIns.Close("r")}}","WriteClientId":"write","WriteSecret":"{{StationSignIns.Close("w")}}"}""", Encoding.UTF8);

    [Fact]
    public async Task Locked_Jamf_is_looked_up_and_what_would_be_sent_recorded()
    {
        if (!OperatingSystem.IsWindows()) return;   // the station's sign-ins are Windows-only
        SignIn();
        Apple("31001"); _r.Station.CheckIn(_r.Device("31001"));
        var w = new JamfWire { Serial = _r.Device("31001").Serial };
        var outside = new Outside(new StationSignIns(_dir), w);
        Assert.False(outside.JamfWrites.Unlocked);
        await new JamfSender(_r.Station, new Lock(), outside).Once();
        var g = Assert.Single(_r.Station.Sends(Outward.Jamf));
        Assert.Equal(("locked", "CheckIn", "asset tag: (none) to 31001\nusername: 1000001 to (none)"), (g.State, g.Kind, g.Plan));
        Assert.All(w.Sent, s => Assert.True(s.StartsWith("GET https://jamf.example.test/JSSResource/") || s == "POST https://jamf.example.test/api/oauth/token read", s));
        Assert.Null(_r.Device("31001").Holder);   // Jamf's user is never copied back
    }

    [Fact]
    public async Task Unlocked_the_update_client_sends_only_the_plan_and_reads_it_back()
    {
        if (!OperatingSystem.IsWindows()) return;
        SignIn();
        Apple("31001"); _r.Station.PutInCart(_r.Device("31001"), _r.Station.FindCart("C1")!.Id, 5);
        var w = new JamfWire { Serial = _r.Device("31001").Serial };
        var outside = new Outside(new StationSignIns(_dir), w, sendToJamf: true);
        await new JamfSender(_r.Station, new Lock(), outside).Once();
        var g = Assert.Single(_r.Station.Sends(Outward.Jamf));
        Assert.Equal("sent", g.State); Assert.Contains("room: (none) to Cart one #5", g.Plan);
        Assert.Contains("POST https://jamf.example.test/api/oauth/token write", w.Sent);
        var put = Assert.Single(w.Sent, s => s.StartsWith("PUT"));
        Assert.Contains("<room>Cart one #5</room>", put); Assert.DoesNotContain("<username>", put.Replace("<username></username>", ""));
    }

    [Fact]
    public async Task An_iPads_profiles_apps_and_groups_are_read_and_nothing_is_sent()
    {
        if (!OperatingSystem.IsWindows()) return;
        SignIn(); Apple("31001");
        var w = new JamfWire { Serial = _r.Device("31001").Serial };
        var r = await new Outside(new StationSignIns(_dir), w).JamfSetup(new(w.Serial, "31001", "iPad", "", "")) ?? throw new Xunit.Sdk.XunitException("not found");
        Assert.Equal(["Profile Wi-Fi version 2", "App Pages 14.1", "Group Grade 3 iPads static"], r.Rows.Select(x => $"{x.What} {x.Name} {x.Detail}"));
        Assert.Equal([new("4", "Grade 3 iPads", true), new("6", "Library iPads", false)], r.Static);   // the smart group isn't offered
        Assert.Empty(r.Missed);
        Assert.All(w.Sent, s => Assert.True(s.StartsWith("GET ") || s.StartsWith("POST https://jamf.example.test/api/oauth/token read"), s));
    }

    [Fact]
    public async Task A_static_group_change_is_locked_and_only_static_groups_are_offered()
    {
        if (!OperatingSystem.IsWindows()) return;
        SignIn(); Apple("31001");
        var w = new JamfWire { Serial = _r.Device("31001").Serial };
        Outside.Ours ours = new(w.Serial, "31001", "iPad", "", "");
        var locked = new Outside(new StationSignIns(_dir), w);
        Assert.Equal(("locked", "group: added to Library iPads"), (await locked.JamfGroupChange(ours, "6", true)) is var r ? (r.State, r.Plan) : default);
        Assert.Equal("matched", (await locked.JamfGroupChange(ours, "4", true)).State);   // in it already
        await Assert.ThrowsAnyAsync<Exception>(() => locked.JamfGroupChange(ours, "5", true));   // smart
        Assert.DoesNotContain(w.Sent, s => s.StartsWith("PUT"));
        _r.Station.JamfDone(_r.Device("31001"), "Group", "locked", "group: added to Library iPads", "locked");
        Assert.Equal(("Group", "locked"), (_r.Station.Sends(Outward.Jamf)[0].Kind, _r.Station.Sends(Outward.Jamf)[0].State));

        var open = new Outside(new StationSignIns(_dir), w, sendToJamf: true);
        Assert.Equal(("sent", "Checked: Jamf shows it now."), (await open.JamfGroupChange(ours, "4", false)) is var t ? (t.State, t.Note) : default);
        Assert.Contains(w.Sent, s => s.StartsWith("PUT https://jamf.example.test/JSSResource/mobiledevicegroups/id/4 ") && s.Contains("<mobile_device_deletions><mobile_device><id>7</id>"));
        Assert.False(w.InGroup);
    }

    /// <summary>A made-up Jamf: one iPad (id 7), two buildings; a PUT changes it.</summary>
    sealed class JamfWire : HttpMessageHandler
    {
        public readonly List<string> Sent = [];
        public string Serial = "", Asset = "", User = "1000001", Building = "", Room = "";
        public bool InGroup = true;   // in static group 4
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage q, CancellationToken ct)
        {
            var path = q.RequestUri!.AbsolutePath; var body = q.Content == null ? "" : await q.Content.ReadAsStringAsync(ct);
            Sent.Add(q.Method == HttpMethod.Post ? $"POST {q.RequestUri} {(body.Contains("client_id=write") ? "write" : "read")}" : q.Method == HttpMethod.Put ? $"PUT {q.RequestUri} {body}" : $"{q.Method} {q.RequestUri}");
            if (q.Method == HttpMethod.Put && path == "/JSSResource/mobiledevicegroups/id/4") { InGroup = body.Contains("_additions"); return new(HttpStatusCode.Created); }
            if (q.Method == HttpMethod.Put)
            {
                var x = System.Xml.Linq.XElement.Parse(body);
                string? F(string part, string f) => x.Element(part)?.Element(f)?.Value;
                (Asset, User, Building, Room) = (F("general", "asset_tag") ?? Asset, F("location", "username") ?? User, F("location", "building") ?? Building, F("location", "room") ?? Room);
                return new(HttpStatusCode.Created);
            }
            var json = path == "/api/oauth/token" ? """{"access_token":"a","expires_in":600}"""
                : path == "/api/v2/mobile-devices/7/detail" ? """{"ios":{"configurationProfiles":[{"displayName":"Wi-Fi","version":"2"}],"applications":[{"name":"Pages","shortVersion":"14.1"}]}}"""
                : path == "/JSSResource/mobiledevices/id/7/subset/MobileDeviceGroups" ? """{"mobile_device":{"mobile_device_groups":[{"id":4,"name":"Grade 3 iPads"}]}}"""
                : path == "/JSSResource/mobiledevicegroups" ? """{"mobile_device_groups":[{"id":4,"name":"Grade 3 iPads","is_smart":false},{"id":5,"name":"All iPads","is_smart":true},{"id":6,"name":"Library iPads","is_smart":false}]}"""
                : path == "/JSSResource/mobiledevicegroups/id/4" ? "{\"mobile_device_group\":{\"id\":4,\"mobile_devices\":[" + (InGroup ? "{\"id\":7}" : "") + "]}}"
                : path == "/JSSResource/mobiledevicegroups/id/6" ? """{"mobile_device_group":{"id":6,"mobile_devices":[]}}"""
                : path == "/api/v2/mobile-devices/detail" ? (q.RequestUri.Query.Contains("page=0")
                    ? """{"totalCount":2,"results":[{"mobileDeviceId":"7","general":{"assetTag":"31001","managed":true,"supervised":true,"lastInventoryUpdateDate":"2026-12-01T10:00:00Z"},"hardware":{"serialNumber":"SER-1"},"userAndLocation":{"room":"Pages lab","username":"1000001"}}]}"""
                    : """{"totalCount":2,"results":[{"mobileDeviceId":"8","general":{"managed":true},"hardware":{"serialNumber":"SER-2"}}]}""")
                : path == "/api/v1/computers-inventory" ? """{"totalCount":1,"results":[{"id":"3","general":{"assetTag":"31007","remoteManagement":{"managed":true}},"hardware":{"serialNumber":"MAC-1"},"operatingSystem":{"version":"14.2","build":"23C64"},"userAndLocation":{"buildingId":"1"}}]}"""
                : path == "/api/v1/buildings" ? """{"totalCount":1,"results":[{"id":"1","name":"North School"}]}"""
                : path == "/JSSResource/buildings" ? """{"buildings":[{"id":1,"name":"North School"},{"id":2,"name":"South School"}]}"""
                : path == $"/JSSResource/mobiledevices/serialnumber/{Serial}" || path == "/JSSResource/mobiledevices/id/7"
                    ? $$$$"""{"mobile_device":{"general":{"id":7,"asset_tag":"{{{{Asset}}}}"},"location":{"username":"{{{{User}}}}","building":"{{{{Building}}}}","room":"{{{{Room}}}}"},"purchasing":{"po_number":""}}}"""
                : null;
            return json == null ? new(HttpStatusCode.NotFound) : new(HttpStatusCode.OK) { Content = new StringContent(json) };
        }
    }
}
