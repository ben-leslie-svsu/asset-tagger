using Ats.Data;

namespace Ats.Core.Tests;

public sealed class UndoTests : IDisposable
{
    readonly Room _r = new();
    public void Dispose() => _r.Dispose();

    /// <summary>Undone, the records are as they were, to the last detail.</summary>
    void PutsBack(Action act)
    {
        var was = _r.Everything(); act(); Assert.NotEqual(was, _r.Everything());
        _r.Desk.UndoLast(); Assert.StartsWith("UNDONE", _r.Main); Assert.Equal(was, _r.Everything());
    }

    [Fact]
    public void An_old_check_in_is_not_undone_once_the_device_has_been_out_again()
    {
        var back = _r.Station.CheckIn(_r.Device("31001")).Undo;
        _r.Clock.Pass(3600); _r.Scan("1000006", "31001"); _r.Clock.Pass(3600); _r.Station.CheckIn(_r.Device("31001"));
        var was = _r.Everything();
        Assert.Contains("out again since", Assert.Throws<RefusedException>(() => _r.Station.Undo(back)).Message);
        Assert.Equal(was, _r.Everything());
    }

    [Fact] public void Hand_out() => PutsBack(() => _r.Scan("1000006", "31003"));
    [Fact] public void Swap() => PutsBack(() => { _r.Scan("1000001", "31003"); _r.Answer("yes"); _r.Answer("Damaged"); });
    [Fact] public void Bulk_swap() => PutsBack(() => { _r.Desk.SetBulkSwap(true); _r.Scan("1000001", "31003"); });
    [Fact] public void Swap_for_somebody_elses() => PutsBack(() => { _r.Scan("1000001", "31002"); _r.Answer("yes"); _r.Answer("yes"); _r.Answer("Damaged"); });
    [Fact] public void Hand_back() => PutsBack(() => { _r.Scan("1000003", "31006"); _r.Answer("yes"); });
    [Fact] public void Check_in() => PutsBack(() => _r.Mode(ScanMode.CheckIn).Scan("31001", "1000001"));
    [Fact] public void Exception() => PutsBack(() => { _r.Mode(ScanMode.CheckIn).Scan("31001", "1000002"); _r.Press("Exception: check in"); });
    [Fact] public void Collected() => PutsBack(() => _r.Mode(ScanMode.CheckIn).Scan("31006"));
    [Fact] public void Loan() => PutsBack(() => _r.Scan("1000001", "31008"));
    [Fact] public void Loan_back() => PutsBack(() => _r.Mode(ScanMode.CheckIn).Scan("31009"));
    [Fact] public void Tag() => PutsBack(() => _r.Mode(ScanMode.Tag).Scan("5CND2001A"));
    [Fact] public void Untag() => PutsBack(() => { _r.Desk.Do(_r.Device("31002").Id, "untag"); _r.Answer("Wrong"); });
    [Fact] public void Broken() => PutsBack(() => { _r.Desk.Do(_r.Device("31003").Id, "broken"); _r.Answer("Cracked"); });
    void Repair(string asset, string loaner = "") { _r.Do(asset, "repair"); _r.Fill(loaner == "" ? [("problem", "Cracked")] : [("problem", "Cracked"), ("loaner", loaner)]); }
    void Finish(string asset, string next) { _r.Do(asset, "repairdone"); _r.Fill(("next", next)); }
    [Fact] public void Repair_and_loaner() => PutsBack(() => Repair("31001", "31003"));
    [Fact] public void Repair_of_a_spare() => PutsBack(() => Repair("31004"));
    [Fact] public void Repair_loaner_later() { Repair("31001"); PutsBack(() => { _r.Do("31001", "repairloaner"); _r.Fill(("loaner", "31003")); }); }
    [Theory] [InlineData("back")] [InlineData("hold")] [InlineData("spare")] [InlineData("dead")] public void Repair_done(string next) { Repair("31001", "31003"); PutsBack(() => Finish("31001", next)); }
    [Fact] public void Kept_then_swapped() { Repair("31001", "31003"); Finish("31001", "hold"); PutsBack(() => _r.Do("31001", "swapback")); }
    [Fact] public void A_repairs_loaner_checked_in() { Repair("31001", "31003"); PutsBack(() => _r.Mode(ScanMode.CheckIn).Scan("31003", "1000001")); }
    [Fact] public void Repair_ticket() => PutsBack(() => { _r.Do("31014", "repairticket"); _r.Fill(("ticket", "5")); });
    [Fact] public void Maintenance() => PutsBack(() => { _r.Do("31001", "maintenance"); _r.Fill(("type", "Cleaned")); });
    [Fact] public void Maintenance_ticket() { _r.Station.LogMaintenance(_r.Device("31001"), "Cleaned"); PutsBack(() => { _r.Desk.Do("m" + _r.Station.Maintenance(_r.Device("31001").Id)[0].Id, "ticket"); _r.Fill(("ticket", "5")); }); }
    [Theory] [InlineData("31011", "lost")] [InlineData("31014", "stolen")] [InlineData("31006", "lost")] public void Lost(string asset, string kind) => PutsBack(() => { _r.Do(asset, "gone"); _r.Fill(("kind", kind), ("what", "On a bus")); });
    [Fact] public void Recovered() => PutsBack(() => { _r.Do("31010", "service"); _r.Answer("Found"); });
    [Fact] public void Missing() => PutsBack(() => _r.Do("31001", "missing"));
    [Fact] public void Found() => PutsBack(() => _r.Do("31011", "found"));
    [Fact] public void Into_the_loaners() => PutsBack(() => _r.Do("31003", "loaner"));
    [Fact] public void Out_of_the_loaners() => PutsBack(() => _r.Do("31008", "notloaner"));
    [Fact] public void Due_date() => PutsBack(() => { _r.Do("31009", "due"); _r.Fill(("due", "2027-01-08T09:00")); });
    [Fact] public void Type() => PutsBack(() => { _r.Do("31001", "type"); _r.Fill(("type", "iPad")); });
    [Fact] public void School() => PutsBack(() => { _r.Do("31001", "school"); _r.Fill(("school", "South School")); });
    [Theory] [InlineData("31001")] [InlineData("31011")] [InlineData("31013")] [InlineData("31014")] [InlineData("31009")] public void Right_serial(string asset) => PutsBack(() => { _r.Do(asset, "reassign"); _r.Fill(("serial", "5CND2001A")); });
    [Fact] public void Old_label_linked() { _r.Sql("UPDATE old_list_waiting SET student_id = '1000006'"); PutsBack(() => _r.Mode(ScanMode.Tag).Scan("31016", "5CND2001A")); }
    [Fact] public void Old_label_and_serial_linked() => PutsBack(() => _r.Mode(ScanMode.Tag).Scan("31016", "5CND9999X"));
    [Fact] public void Old_serial_tagged() { _r.Sql("UPDATE old_list_waiting SET student_id = '1000006'"); PutsBack(() => _r.Mode(ScanMode.Tag).Scan("5CND9999X", "5CND9999X")); }
    [Fact] public void Off_the_old_list() => PutsBack(() => { _r.Desk.Do("o" + _r.Station.OldList()[0].Id, "remove"); _r.Answer("Typo"); });
    [Fact] public void No_device() => PutsBack(() => { _r.Desk.Do("p" + _r.Station.FindPerson("1000006")!.Id, "nodevice"); _r.Answer("Opted out"); });

    [Fact]
    public void A_repair_is_not_undone_from_under_what_came_after()
    {
        Repair("31001"); var sent = Last(); _r.Do("31001", "repairticket"); _r.Fill(("ticket", "5")); Refused(sent, "can't be undone");
        Repair("31002", "31003"); sent = Last(); _r.Mode(ScanMode.CheckIn).Scan("31003", "1000002"); Refused(sent, "can't be undone");
        _r.Do("31011", "reassign"); _r.Fill(("serial", "5CND2001A")); var moved = Last(); _r.Mode(ScanMode.CheckIn).Scan("31011", "1000005"); Refused(moved, "can't be undone");
    }

    [Fact] public void An_exception_flag_comes_back() { _r.Mode(ScanMode.CheckIn).Scan("31001", "1000002"); _r.Press("Exception: check in"); PutsBack(() => _r.Mode(ScanMode.HandOut).Scan("1000006", "31001")); }

    [Fact]
    public void A_whole_mornings_work_comes_undone_backwards()
    {
        var was = _r.Everything();
        _r.Scan("1000006", "31003", "1000008", "31004"); _r.Mode(ScanMode.CheckIn).Scan("31003", "1000006", "31001", "1000001"); _r.Mode(ScanMode.HandOut).Scan("1000001", "31003");
        _r.Mode(ScanMode.Tag).Scan("5CND2001A"); _r.Mode(ScanMode.HandOut).Scan("1000006", "31015");
        for (var i = 0; i < 7; i++) { _r.Desk.UndoLast(); Assert.StartsWith("UNDONE", _r.Main); }
        Assert.Equal(was, _r.Everything()); _r.Desk.UndoLast(); Assert.Equal("NOTHING TO UNDO", _r.Main);
    }

    void Refused(string id, string why) { var was = _r.Everything(); Assert.Contains(why, Assert.Throws<RefusedException>(() => _r.Station.Undo(id)).Message); Assert.Equal(was, _r.Everything()); }
    string Last() => (string)_r.Sql("SELECT id FROM event WHERE station = 'test-pc' AND json_extract(data, '$.steps') IS NOT NULL ORDER BY seq DESC LIMIT 1")!;

    [Fact]
    public void Its_refused_when_things_have_moved_on()
    {
        _r.Scan("1000006", "31003"); var out3 = Last();
        _r.Mode(ScanMode.CheckIn).Scan("31003", "1000006"); var in3 = Last();
        Refused(out3, "can't be undone");
        _r.Mode(ScanMode.HandOut).Scan("1000008", "31003"); Refused(in3, "with Gus O'Dell (1000008) now");
        _r.Mode(ScanMode.CheckIn).Scan("31001", "1000001"); var in1 = Last();
        _r.Mode(ScanMode.HandOut).Scan("1000001", "31004"); Refused(in1, "Ada Lark (1000001) has 31004 now");
        _r.Mode(ScanMode.CheckIn).Scan("31002", "1000002"); var in2 = Last();
        _r.Desk.Do(_r.Device("31002").Id, "broken"); _r.Answer("Dropped"); Refused(in2, "marked Broken: Dropped");
        _r.Mode(ScanMode.Tag).Scan("5CND2001A"); var tag = Last();
        _r.Mode(ScanMode.HandOut).Scan("1000002", "31015"); Refused(tag, "with Ben Moss (1000002) now");
    }

    [Fact]
    public void Once_only_and_never_the_old_ats()
    {
        _r.Scan("1000006", "31003"); var id = Last(); _r.Station.Undo(id); Refused(id, "undone already");
        Refused((string)_r.Sql("SELECT id FROM event WHERE action = 'handout.issued' LIMIT 1")!, "old ATS");
    }

    [Fact]
    public void History_keeps_both_and_says_so()
    {
        _r.Scan("1000006", "31003"); _r.Desk.UndoLast();
        var t = _r.Station.Timeline(_r.Device("31003").Id);
        Assert.Equal(["Undone: not with Fay Marsh (1000006)", "Handed out to Fay Marsh (1000006)", "Checked in from Fay Marsh (1000006)", "Handed out to Fay Marsh (1000006)", "Tagged 31003"], t.Select(x => x.Text));
        Assert.Equal([false, true, false, false, false], t.Select(x => x.Undone));
    }

    [Fact]
    public void A_save_that_fails_halfway_keeps_nothing()
    {
        // The last thing a swap writes is its history: refuse that, and the check-in before it must go too.
        using (var cn = Database.Open(_r.Db)) cn.Run("CREATE TRIGGER broken BEFORE INSERT ON event WHEN new.action = 'handout.issued' BEGIN SELECT RAISE(ABORT, 'disk full'); END");
        var was = _r.Everything(); var events = _r.Sql("SELECT count(*) FROM event");
        _r.Scan("1000001", "31003"); _r.Answer("yes");
        Assert.Throws<Microsoft.Data.Sqlite.SqliteException>(() => _r.Answer("Damaged"));
        Assert.Equal(was, _r.Everything()); Assert.Equal(events, _r.Sql("SELECT count(*) FROM event"));
    }
}
