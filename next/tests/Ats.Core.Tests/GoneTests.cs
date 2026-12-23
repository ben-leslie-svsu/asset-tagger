namespace Ats.Core.Tests;

public sealed class GoneTests : IDisposable
{
    readonly Room _r = new();
    public void Dispose() => _r.Dispose();
    void Refused(string why, Action act) { var was = _r.Everything(); Assert.Contains(why, Assert.Throws<RefusedException>(act).Message); Assert.Equal(was, _r.Everything()); }

    [Fact]
    public void An_untagged_device_or_one_an_asset_ID_moves_onto_is_looked_for_no_more()
    {
        var open = () => _r.Sql("SELECT count(*) FROM missing WHERE ended_at IS NULL"); var was = (long)open()!;   // the made-up records have some already
        var serial = _r.Device("31004").Serial;
        _r.Do("31004", "missing"); _r.Station.Untag(_r.Device("31004"), "x"); Assert.Equal(was, open());
        // An older record may still have it open: the asset ID moved onto it ends that one.
        _r.Sql("UPDATE missing SET ended_at = NULL WHERE end_note = 'untagged: x' RETURNING 1"); _r.Do("31005", "missing"); Assert.Equal(was + 2, open());
        _r.Station.Reassign(_r.Device("31005"), serial); Assert.Equal(was + 1, open()); Assert.Equal(serial, _r.Device("31005").Serial);
    }

    [Fact]
    public void Missing_and_found()
    {
        _r.Do("31001", "missing"); Assert.Equal("MISSING 31001", _r.Main); Assert.Equal(("Missing", "1000001"), (_r.Device("31001").Status, _r.Holder("31001")));
        _r.Do("31001", "found"); Assert.Equal("FOUND 31001", _r.Main); Assert.Equal("Assigned", _r.Device("31001").Status);
        _r.Do("31001", "missing"); _r.Mode(ScanMode.CheckIn).Scan("31001"); Assert.Contains("is found", _r.Sub); Assert.Equal("", _r.Device("31001").MissingSince);
        Refused("already marked lost", () => _r.Station.MarkMissing(_r.Device("31010"))); Refused("already marked missing", () => _r.Station.MarkMissing(_r.Device("31011")));
    }

    [Theory] [InlineData("lost", "LOST", "Lost")] [InlineData("stolen", "STOLEN", "Stolen")]
    public void Lost_or_stolen(string kind, string says, string status)
    {
        _r.Do("31011", "gone"); _r.Fill(("kind", kind), ("what", "Left on a bus"), ("police", "26-114"));
        var d = _r.Device("31011"); Assert.Equal($"{says} 31011", _r.Main); Assert.Equal((status, "", ""), (d.Status, d.MissingSince, _r.Holder("31011"))); Assert.Equal("Left on a bus; police report 26-114; was with Eli Voss (1000005)", d.ConditionNote);
        _r.Scan("31011"); Assert.Equal($"REPORTED {says} 31011", _r.Main);
        _r.Scan("1000006", "31011"); Assert.Equal("", _r.Holder("31011"));
        _r.Desk.Cancel(); _r.Do("31011", "service"); _r.Answer("Found at school"); Assert.Equal("RECOVERED 31011", _r.Main); Assert.Equal("Available", _r.Device("31011").Status);
        Assert.Equal(["Recovered", $"Reported {kind}"], _r.Station.Maintenance(d.Id).Select(m => m.Type));
    }

    [Fact]
    public void Lost_while_in_repair_closes_the_repair()
    {
        _r.Do("31014", "gone"); _r.Fill(("kind", "lost")); Assert.Contains("What happened", _r.Desk.Ask!.Error); _r.Fill(("what", "Lost in the post"));
        Assert.Equal("Lost", _r.Device("31014").Status); Assert.Empty(_r.Station.Repairs()); Assert.Null(_r.Device("31014").RepairId);
        Refused("on loan to Dee", () => _r.Station.ReportGone(_r.Device("31009"), true, "x"));
    }

    [Fact]
    public void Type_school_and_no_device()
    {
        _r.Do("31001", "type"); _r.Fill(("type", "iPad")); Assert.Equal("iPad", _r.Device("31001").Type);
        _r.Do("31001", "school"); _r.Fill(("school", "South School")); Assert.Equal("South School", _r.Device("31001").Building); Refused("not one of the schools", () => _r.Station.SetBuilding(_r.Device("31001"), "West"));
        var fay = _r.Station.PeopleRows().Single(p => p.Key == "1000006"); Assert.Equal(("8", "Needs a device"), (fay.Grade, fay.Status));
        _r.Desk.Do("p" + fay.Id, "nodevice"); _r.Answer("Family opted out"); Assert.Equal("Doesn't need one", _r.Station.GetPerson(fay.Id).Status);
        _r.Desk.Do("p" + fay.Id, "nodevice"); _r.Answer("Uses their own device"); Assert.Equal("Uses their own device", _r.Station.GetPerson(fay.Id).NoDevice);
        _r.Desk.UndoLast(); Assert.Equal("Family opted out", _r.Station.GetPerson(fay.Id).NoDevice);
        _r.Desk.Do("p" + fay.Id, "needsdevice"); Assert.Equal("Needs a device", _r.Station.GetPerson(fay.Id).Status);
        var had = Assert.Single(_r.Station.Had(fay.Id)); Assert.Equal(("31003", "sam"), (had.Asset, had.ToBy)); Assert.NotEqual("", had.To);
    }

    [Fact]
    public void One_type_at_a_time()
    {
        _r.Do("31003", "type"); _r.Fill(("type", "iPad")); var was = _r.Everything();
        _r.Scan("1000006", "31003"); Assert.Equal("WRONG DEVICE TYPE", _r.Main); Assert.Equal(was, _r.Everything());
        _r.Press("Work on iPad"); Assert.Equal(("iPad", "iPad"), (_r.Desk.WorkingOn, _r.Desk.TagType)); Assert.Equal("31003", _r.Station.NextFree()?.Asset);
        _r.Scan("1000006", "31003"); Assert.Equal("HANDED OUT 31003", _r.Main); _r.Scan("1000008", "31004"); Assert.Equal("WRONG DEVICE TYPE", _r.Main);
        _r.Restart(); Assert.Equal("iPad", _r.Desk.WorkingOn);
        _r.Scan("1000001", "31008"); Assert.Equal("LOANED 31008", _r.Main);                                       // a loaner of any type can be lent
    }
}
