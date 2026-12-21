namespace Ats.Core.Tests;

public sealed class OldListTests : IDisposable
{
    readonly Room _r = new Room().Mode(ScanMode.Tag);
    public void Dispose() => _r.Dispose();
    void Unchanged(Action act) { var was = _r.Everything(); act(); Assert.Equal(was, _r.Everything()); }
    void Refused(string why, Action act) => Unchanged(() => Assert.Contains(why, Assert.Throws<RefusedException>(act).Message));

    [Fact]
    public void A_label_then_its_serial()
    {
        _r.Sql("UPDATE old_list_waiting SET student_id = '1000006', student_name = 'Fay Marsh' WHERE asset_id = '31016'");
        Unchanged(() => { _r.Scan("31016"); Assert.Equal("NOW SCAN ITS SERIAL", _r.Main); Assert.Contains("for Fay Marsh (1000006)", _r.Sub); _r.Scan("AB"); Assert.Equal("NOT A SERIAL NUMBER", _r.Main); Assert.NotNull(_r.Desk.Linking); });
        _r.Scan("5CND2001A"); Assert.Equal("LINKED 31016", _r.Main); Assert.Contains("Handed out to Fay Marsh (1000006), as on the old list.", _r.Sub);
        var d = _r.Device("31016"); Assert.Equal(("5CND2001A", false, "1000006"), (d.Serial, d.LabelNeeded, _r.Holder("31016"))); Assert.Null(_r.Desk.Linking); Assert.Null(_r.Station.OldByAsset("31016")); Assert.Equal("d" + d.Id, _r.Desk.Select);
        Assert.Equal("31015", _r.Station.NextId().Item1);                                                        // no new ID was used
    }

    [Fact]
    public void Linking_stops_for_another_scan_a_cancel_or_time()
    {
        Unchanged(() =>
        {
            _r.Scan("31016"); _r.Desk.Cancel(); Assert.Null(_r.Desk.Linking);
            _r.Scan("31016", "31001"); Assert.Equal("ASSET TAG SCANNED", _r.Main); Assert.Null(_r.Desk.Linking);
            _r.Scan("31016", "5CND1001X"); Assert.Equal("NOT LINKED", _r.Main); Assert.Contains("already tagged here as 31001", _r.Sub);
            _r.Scan("31016"); _r.Mode(ScanMode.HandOut); Assert.Null(_r.Desk.Linking); _r.Mode(ScanMode.Tag);
            _r.Scan("31016"); _r.Desk.Scan("5CND2001A", true); _r.Answer("5CND2OO1A"); Assert.Equal("NOT CONFIRMED", _r.Main);
        });
        _r.Scan("31016"); _r.Clock.Pass(121); _r.Scan("5CND2001A"); Assert.Equal("5CND2001A", _r.Device("31015").Serial);
    }

    [Fact]
    public void A_serial_is_looked_at_first()
    {
        Unchanged(() => { _r.Scan("5CND9999X"); Assert.Equal("ON THE OLD LIST", _r.Main); _r.Clock.Pass(121); _r.Scan("5CND9999X"); Assert.Equal("ON THE OLD LIST", _r.Main); });
        _r.Scan("5CND9999X"); Assert.Equal("31015", _r.Main); Assert.Equal("5CND9999X", _r.Device("31015").Serial); Assert.True(_r.Device("31015").LabelNeeded); Assert.Null(_r.Station.OldBySerial("5CND9999X"));
    }

    [Fact]
    public void It_has_a_label_already()
    {
        _r.Scan("5CND9999X"); _r.Press("It has a label...");
        Unchanged(() => { _r.Fill(("asset", "31001")); Assert.Contains("already on serial 5CND1001X", _r.Desk.Ask!.Error); _r.Fill(("asset", "1000001")); Assert.Contains("does not look like an asset ID", _r.Desk.Ask!.Error); });
        // The other half was waiting too: both are done.
        _r.Fill(("asset", "31016")); Assert.Equal("LINKED 31016", _r.Main); Assert.Empty(_r.Station.OldList());
    }

    [Fact]
    public void Not_handed_out_when_something_is_in_the_way()
    {
        _r.Sql("UPDATE old_list_waiting SET student_id = '1000001', student_name = 'Ada Lark' WHERE asset_id = '31016'");
        _r.Scan("31016", "5CND2001A"); Assert.Contains("it was not handed out: they have 31001", _r.Sub); Assert.Equal("", _r.Holder("31016"));
    }

    [Fact]
    public void Taken_off_the_list()
    {
        var o = _r.Station.OldByAsset("31016")!; _r.Desk.Do("o" + o.Id, "remove"); _r.Answer("Not a real device"); Assert.Equal("OFF THE OLD LIST", _r.Main); Assert.Null(_r.Station.OldByAsset("31016"));
        _r.Desk.UndoLast(); Assert.Equal(o, _r.Station.OldByAsset("31016"));
    }

    [Fact]
    public void Moved_to_the_right_serial()
    {
        Assert.NotNull(_r.Station.AddLoaner(_r.Device("31003")));
        foreach (var asset in new[] { "31001", "31011", "31013", "31014", "31009", "31003" })
        {
            var was = _r.Device(asset); var serial = $"5CND7{asset}"; _r.Do(asset, "reassign"); _r.Fill(("serial", serial)); var now = _r.Device(asset);
            Assert.Equal(asset, _r.Main); Assert.Equal((serial, was.Holder, was.Status, was.ConditionNote, was.Cart, was.MissingSince, was.Loaner, was.RepairId), (now.Serial, now.Holder, now.Status, now.ConditionNote, now.Cart, now.MissingSince, now.Loaner, now.RepairId)); Assert.True(now.LabelNeeded);
            var old = _r.Station.GetDevice(was.Id); Assert.Equal(("", null, true, false, "", ""), (old.Asset, old.Holder, old.InService, old.Loaner, old.Cart, old.MissingSince));
        }
        _r.Scan("5CND1001X"); Assert.Equal("5CND1001X", _r.Device("31015").Serial);                              // the old serial can be tagged
        foreach (var (serial, why) in new[] { ("5CND1002X", "already tagged as 31002"), ("31002", "is an asset ID"), ("1000001", "card"), ("5CND731001", "already the serial"), ("AB", "does not look like"), ("5CND9999X", "waiting on the old list") })
            Refused(why, () => _r.Station.Reassign(_r.Device("31001"), serial));
    }
}
