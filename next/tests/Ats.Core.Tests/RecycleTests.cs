namespace Ats.Core.Tests;

public sealed class RecycleTests : IDisposable
{
    readonly Room _r = new();
    public void Dispose() => _r.Dispose();
    long Id => _r.Desk.RecycleId!.Value;
    List<RecycleRow> Rows => _r.Station.RecycleRows(Id);
    long[] Tick(params string[] names) => [.. names.Select(n => Rows.Single(r => r.Asset == n || r.Serial == n).Id)];
    void Start(string name = "Old 3100s") { _r.Desk.OpenRecycle(null); _r.Desk.Do("r0", "start"); _r.Fill(("name", name)); }
    /// <summary>What is known of the devices, without the lists.</summary>
    string Devices() => string.Join('\n', _r.Everything().Split('\n').Where(l => !l.StartsWith("scan_list", StringComparison.Ordinal)));
    void Mark(string[] names, string why = "too old") { _r.Desk.Recycle(Id, Tick(names), "mark"); _r.Fill(("comment", why)); }

    [Fact]
    public void Scanning_changes_nothing_about_a_device()
    {
        Start(); var was = Devices(); var all = _r.Everything();
        _r.Scan("31003"); Assert.Equal(("ON THE LIST 31003", "ok"), (_r.Main, _r.Desk.Banner.Kind)); Assert.Equal(("31003", "5CND1003X", "Spare", ""), (Rows[0].Asset, Rows[0].Serial, Rows[0].AtStation, Rows[0].Done));
        _r.Desk.UndoLast(); Assert.Equal("UNDONE 31003", _r.Main); Assert.Contains("off the recycling list", _r.Sub); Assert.Equal(all, _r.Everything());
        _r.Scan("31003", "5CND1003X"); Assert.Equal("ALREADY ON THE LIST", _r.Main); Assert.Single(Rows); Assert.Equal(was, Devices());
    }

    [Theory] [InlineData("31001", "With Ada Lark (1000001)")] [InlineData("31009", "On loan to Dee Holt (1000004)")] [InlineData("31013", "In cart C1 slot 3")] [InlineData("31014", "Away for repair")]
    public void Some_are_to_be_looked_at_first(string asset, string why)
    {
        Start(); _r.Scan(asset); Assert.Equal(($"ON THE LIST {asset}", "warn"), (_r.Main, _r.Desk.Banner.Kind)); Assert.Contains(why, _r.Sub);
        Assert.Equal(why, _r.Station.RecycleHold(_r.Device(asset))); Assert.False(_r.Station.RecycleReady(_r.Device(asset)));
    }

    [Theory] [InlineData("1000001", "Ada Lark (1000001)'s card")] [InlineData("9999999", "looks like a student ID")] [InlineData("31015", "not on any device")] [InlineData("31016", "not on any device")] [InlineData("12", "does not look like a serial")]
    public void What_is_not_a_device_stays_off(string scan, string why)
    {
        Start(); var was = _r.Everything(); _r.Scan(scan); Assert.Equal("NOT ADDED", _r.Main); Assert.Contains(why, _r.Sub); Assert.Equal(was, _r.Everything());
    }

    [Fact]
    public void A_lost_one_is_kept_aside_and_a_missing_one_is_found()
    {
        Start(); _r.Scan("31010"); Assert.StartsWith("REPORTED LOST", _r.Main); Assert.Empty(Rows);
        _r.Scan("31011"); Assert.Equal("ON THE LIST 31011", _r.Main); Assert.Equal("", _r.Device("31011").MissingSince);
        _r.Desk.OpenRecycle(null); _r.Scan("31003"); Assert.Equal("WHICH LIST?", _r.Main);
    }

    [Fact]
    public void Marking_a_pile_is_one_action()
    {
        Start(); _r.Scan("31003", "31004", "31013", "31001", "31014", "ZZ99999"); Assert.Equal("NOT TAGGED HERE", _r.Main); var was = _r.Everything();
        _r.Desk.Recycle(Id, Tick("31003", "31013", "31001", "31014", "ZZ99999"), "mark");
        Assert.Equal("Mark 2 devices decommissioned?", _r.Desk.Ask!.Title); Assert.Contains("1 comes out of its cart", _r.Desk.Ask.Text); Assert.Contains("3 of the ticked ones will be left", _r.Desk.Ask.Text); Assert.Contains("31001 is with Ada Lark (1000001): check it in first", _r.Desk.Ask.Text);
        _r.Fill(("comment", " ")); Assert.Contains("needed", _r.Desk.Ask!.Error); Assert.Equal(was, _r.Everything());
        _r.Fill(("comment", "too old")); Assert.Equal(("2 DECOMMISSIONED", "warn"), (_r.Main, _r.Desk.Banner.Kind)); Assert.Contains("3 left as they were", _r.Sub);
        foreach (var a in new[] { "31003", "31013" }) { var d = _r.Device(a); Assert.Equal(("Decommissioned", "Recycled: too old", ""), (d.Condition, d.ConditionNote, d.Cart)); Assert.Equal(("Decommissioned", "too old"), (Rows.Single(r => r.Asset == a).Done, Rows.Single(r => r.Asset == a).Note)); }
        Assert.Equal("1000001", _r.Holder("31001")); Assert.True(_r.Device("31004").InService); Assert.Equal("InRepair", _r.Device("31014").Condition); Assert.Equal(6, Rows.Count);
        _r.Desk.UndoLast(); Assert.Contains("31003 is back in service.", _r.Sub); Assert.Contains("31013 is in C1", _r.Sub); Assert.Equal(was, _r.Everything());
    }

    [Fact]
    public void Nothing_to_mark_says_why()
    {
        Start(); _r.Scan("31001", "31003"); _r.Desk.Recycle(Id, [], "mark"); Assert.Contains("Tick the devices first", _r.Sub);
        _r.Desk.Recycle(Id, Tick("31001"), "mark"); Assert.Null(_r.Desk.Ask); Assert.Equal("NOT CHANGED", _r.Main); Assert.Contains("31001 is with Ada Lark (1000001)", _r.Sub);
        Mark(["31003"]); Assert.Equal("DECOMMISSIONED 31003", _r.Main); _r.Desk.Recycle(Id, Tick("31003"), "mark"); Assert.Contains("decommissioned already", _r.Sub);
    }

    [Fact]
    public void A_list_can_be_pasted()
    {
        Start(); _r.Scan("31003"); var was = _r.Everything(); _r.Desk.Do($"r{Id}", "paste"); _r.Fill(("texts", "31003, 31004;5CND1005X\r\n\tZZ99999 1000001 31001\n31004"));
        Assert.Equal(("4 ON THE LIST", "warn"), (_r.Main, _r.Desk.Banner.Kind)); Assert.Contains("1 to look at first", _r.Sub); Assert.Contains("1 is not tagged here", _r.Sub); Assert.Contains("2 were on it already", _r.Sub); Assert.Contains("1 left out: That is Ada Lark (1000001)'s card.", _r.Sub);
        Assert.Equal(["31001", "31003", "31004", "31005", "ZZ99999"], Rows.Select(r => r.Asset == "" ? r.Serial : r.Asset).Order());
        _r.Desk.UndoLast(); Assert.Equal(was, _r.Everything()); _r.Desk.Do($"r{Id}", "paste"); _r.Fill(("texts", "1000001")); Assert.Contains("card", _r.Desk.Ask!.Error);
    }

    [Fact]
    public void Off_the_list_and_back()
    {
        Start(); _r.Scan("31003", "31004", "ZZ99999"); Mark(["31003"]); var was = _r.Everything();
        _r.Desk.Recycle(Id, Tick("31003"), "remove"); Assert.Contains("record of it", _r.Sub); Assert.Equal(was, _r.Everything());
        _r.Desk.Recycle(Id, Tick("31003", "31004", "ZZ99999"), "remove"); Assert.Contains("1 stay on it", _r.Sub.Replace("stays", "stay")); Assert.Equal("31003", Assert.Single(Rows).Asset);
        _r.Desk.UndoLast(); Assert.Contains("ZZ99999 is on the recycling list again", _r.Sub); Assert.Equal(was, string.Join('\n', _r.Everything().Split('\n')));
    }

    [Fact]
    public void Lists_are_kept_and_carried_on_with()
    {
        Start("First"); _r.Scan("31003"); var id = Id; _r.Clock.Pass(5); Start(""); Assert.StartsWith("RECYCLING: Recycling 2026", _r.Main);
        _r.Restart(); Assert.Equal(["", "First"], _r.Station.ScanLists("recycle").Select(l => l.Info.Name)); _r.Desk.Do($"r{id}", "open"); Assert.Equal("First", _r.Main); Assert.Single(Rows); _r.Scan("31004"); Assert.Equal(2, Rows.Count);
    }

    [Fact]
    public void A_list_from_the_old_station_reads_the_same()
    {
        const string head = "TimeUtc,Operator,Event,AssetID,Serial,GoogleStatus,Model,LastUsed,LastSync,OU,AtStation,Result,Notes";
        using var r = new Room(more: ("recycle/recycle-20261201-090000.csv", $"{head}\r\n2026-12-01T14:00:00Z,kim,Scanned,31003,5CND1003X,ACTIVE,X,,,/A,Spare,,\r\n2026-12-01T14:01:00Z,kim,Scanned,31004,5CND1004X,ACTIVE,X,,,/A,Available,,\r\n2026-12-01T14:02:00Z,kim,Scanned,,OTHER1,ACTIVE,X,,,/A,Not tagged here,,\r\n"
            + "2026-12-01T14:05:00Z,kim,Deprovision,31003,5CND1003X,DEPROVISIONED,X,,,/A,Decommissioned,done,Replaced by the same model: old\r\n2026-12-01T14:05:01Z,kim,Disable,31004,5CND1004X,ACTIVE,X,,,/A,Available,failed,no answer\r\n"));
        var list = Assert.Single(r.Station.ScanLists("recycle")); Assert.StartsWith("Recycling 2026-12-01", Station.RecycleTitle(list)); var rows = r.Station.RecycleRows(list.Id); Assert.Equal(3, rows.Count);
        Assert.Equal(("Deprovisioned in Google", "Replaced by the same model: old", "DEPROVISIONED"), (rows.Single(x => x.Asset == "31003").Done, rows.Single(x => x.Asset == "31003").Note, rows.Single(x => x.Asset == "31003").Google)); Assert.Equal("Disable: failed", rows.Single(x => x.Asset == "31004").Done);
        r.Desk.OpenRecycle(list.Id); r.Scan("31005"); Assert.Equal(4, r.Station.RecycleRows(list.Id).Count);
    }

    [Fact]
    public void Many_undone_at_once_are_told_as_a_pile()
    {
        Start(); _r.Scan("31003", "31004", "31005", "31013", "31011"); Mark(["31003", "31004", "31005", "31013"]); _r.Desk.UndoLast(); Assert.Equal("UNDONE 4 DEVICES", _r.Main);
    }
}
