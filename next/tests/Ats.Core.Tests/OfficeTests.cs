using Ats.Data;

namespace Ats.Core.Tests;

/// <summary>The front office's desk (tests/ui/OfficeDesk.ps1 has the current one's): 1008 is the loaner that is in, 1009 is with Dee and late.</summary>
public sealed class OfficeTests : IDisposable
{
    readonly Room _r = new();
    public void Dispose() => _r.Dispose();
    Station St => _r.Station;
    string[] Buttons => [.. _r.Desk.Banner.Buttons.Select(b => b.Text)];
    string[] Actions(string asset) => [.. _r.Desk.DeviceActions(_r.Device(asset)).Select(a => a.Name)];
    Repair Repair(string asset) => St.OpenRepair(_r.Device(asset))!;
    const string Ada = "1000001", Ben = "1000002", Cy = "1000003", Dee = "1000004", Eli = "1000005", Fay = "1000006";

    OfficeTests Office(string pin = "", Action? first = null)
    {
        _r.SaysWhatIsWrong = ""; _r.NothingHandedIn = true; St.WorkAt("North School"); first?.Invoke(); _r.Desk.Do("f0", "change"); _r.Fill(("pin", pin), ("again", pin));
        Assert.Equal("FRONT OFFICE", _r.Main); Assert.True(St.Office); Assert.Equal(ScanMode.Desk, _r.Desk.Mode); Assert.True(_r.Desk.Reload); return this;
    }
    /// <summary>IT's own station, for a moment.</summary>
    void AsIt(Action what) { St.LeaveOffice(""); what(); St.UseOffice(""); }

    // ------------------------------------------------------------ lending

    [Fact]
    public void Card_loaner_device_lends_it_and_sends_theirs_for_repair_in_one_go()
    {
        Office(); var before = _r.Everything();
        _r.Scan(Ada); Assert.Equal("STUDENT: Ada Lark", _r.Main); Assert.Contains("They have 31001", _r.Sub);
        _r.Scan("31008"); Assert.Equal("LOANER 31008 FOR Ada Lark", _r.Main); Assert.Contains("theirs: 31001", _r.Sub); Assert.Equal(["No, just the loaner"], Buttons); Assert.Equal("", _r.Holder("31008")); Assert.Equal("Ada Lark", _r.Desk.HeldLoan!.Person.Name);
        _r.Scan("5CND1001X"); Assert.Equal("LOANED 31008", _r.Main); Assert.Contains("until their own is back", _r.Sub); Assert.Null(_r.Desk.HeldLoan);
        var l = _r.Device("31008").Holder!; Assert.Equal((Ada, true, (string?)null), (l.PersonKey, l.Loan, l.Due)); Assert.Equal("for 31001 in repair", _r.Sql("SELECT note FROM checkout WHERE id = ?1", l.CheckoutId));
        var d = _r.Device("31001"); Assert.Equal(("In repair", null), (d.Status, d.Holder)); var r = Repair("31001"); Assert.Equal((Ada, "31008", true, "Brought to the front office; loaner 31008 lent"), (r.PersonKey, r.Loaner, r.LoanerOut, r.Problem));
        _r.Press("Undo"); Assert.Equal(before, _r.Everything());
    }

    [Fact]
    public void Cant_be_repaired_keeps_the_loaner_out_until_a_new_device_then_it_is_due()
    {
        Office(); St.OfficeLend(St.FindPerson(Ada)!, _r.Device("31008"), _r.Device("31001"), "Cracked");
        AsIt(() =>
        {
            var id = Repair("31001").Id;
            Assert.Contains("until they are given a new device", St.FinishRepair(id, "dead").Sub);
            var r = Repair("31001"); Assert.Equal((true, Station.NeedsNewDevice, true), (r.Open, r.State, r.LoanerOut));
            Assert.Equal("Broken", _r.Device("31001").Status); Assert.Null(_r.Device("31008").Holder!.Due);
            Assert.Throws<RefusedException>(() => St.FinishRepair(id, "spare"));
            // The new device: the repair closes and the loaner is due now.
            _r.Clock.Pass(3600); Assert.Contains("Loaner 31008 is due back now", St.HandOut(St.FindPerson(Ada)!, _r.Device("31004")).Sub);
            var done = Assert.Single(St.Repairs(true), x => x.Asset == "31001"); Assert.Equal((false, "Replaced by 31004"), (done.Open, done.State)); Assert.Equal("Broken", _r.Device("31001").Status);
            Assert.Equal(_r.Clock.Time.UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ssZ"), _r.Device("31008").Holder!.Due);
        });
    }

    [Fact]
    public void Loaner_first_then_the_card_and_a_name_will_do()
    {
        Office(); _r.Scan("31008"); Assert.Equal("LOANER 31008", _r.Main); Assert.Equal("31008", _r.Desk.HeldDevice!.Asset);
        _r.Scan("ada l"); Assert.Equal("LOANER 31008 FOR Ada Lark", _r.Main); _r.Scan(Ada, "31008"); Assert.Equal("LOANER 31008 FOR Ada Lark", _r.Main); _r.Scan("31001"); Assert.Equal(Ada, _r.Holder("31008"));
    }

    [Fact]
    public void Skip_lends_it_for_three_days_and_leaves_theirs_as_it_is()
    {
        Office(); var before = _r.Everything(); _r.Scan(Ada, "31008"); _r.Press("No, just the loaner");
        Assert.Equal("LOANED 31008", _r.Main); Assert.Contains("31001 was not turned in", _r.Sub); Assert.DoesNotContain("missing", _r.Sub); Assert.Equal("", _r.Device("31001").MissingSince); Assert.Equal(Ada, _r.Holder("31001")); Assert.Equal(Ada, _r.Holder("31008"));
        // Monday the 21st, and three days on.
        Assert.Equal("2026-12-24", Words.Parse(_r.Device("31008").Holder!.Due!)!.Value.ToLocalTime().ToString("yyyy-MM-dd")); Assert.Contains("Due date...", Buttons);
        _r.Press("Undo"); Assert.Equal(before, _r.Everything());
        _r.Clock.Pass(86400); _r.Clock.Pass(86400); _r.Scan(Ada, "31008"); _r.Press("No, just the loaner"); Assert.Equal(DayOfWeek.Monday, Words.Parse(_r.Device("31008").Holder!.Due!)!.Value.ToLocalTime().DayOfWeek);
    }

    [Fact]
    public void Skip_leaves_what_is_missing_already_as_it_is()
    {
        Office(); _r.Scan(Eli, "31008"); var since = _r.Device("31011").MissingSince; _r.Press("No, just the loaner"); Assert.Equal(Eli, _r.Holder("31008")); Assert.Equal(since, _r.Device("31011").MissingSince); Assert.Equal(1L, _r.Sql("SELECT count(*) FROM missing"));
    }

    [Fact]
    public void Nothing_of_their_own_is_still_asked_and_No_lends_it()
    {
        Office(); _r.NothingHandedIn = false; _r.Scan(Fay, "31008"); Assert.Equal("LOANER 31008 FOR Fay Marsh", _r.Main); Assert.Contains("they have none on record", _r.Sub); Assert.Equal("", _r.Holder("31008"));
        _r.Press("No, just the loaner"); Assert.Equal("LOANED 31008", _r.Main); Assert.Contains("no device of their own on record", _r.Sub); Assert.NotNull(_r.Device("31008").Holder!.Due); Assert.Equal(1L, _r.Sql("SELECT count(*) FROM missing"));
    }

    [Fact]
    public void For_a_repair_that_is_open_already_it_is_lent_at_once()
    {
        Office(); _r.Scan("31001"); Assert.Equal("IN REPAIR 31001", _r.Main); Assert.Equal("Brought to the front office", Repair("31001").Problem); Assert.Equal(Ada, Repair("31001").PersonKey); Assert.Equal(["Undo", "Lend Ada Lark a loaner"], Buttons);
        _r.Press("Lend Ada Lark a loaner"); Assert.Equal("STUDENT: Ada Lark", _r.Main); Assert.Contains("31001 is in repair", _r.Sub); _r.Scan("31008"); Assert.Equal("LOANED 31008", _r.Main); Assert.Equal(("31008", true), (Repair("31001").Loaner, Repair("31001").LoanerOut)); Assert.Null(_r.Device("31008").Holder!.Due);
        _r.Press("Undo"); Assert.Equal(("", ""), (_r.Holder("31008"), Repair("31001").Loaner)); _r.Desk.UndoLast(); Assert.Equal(Ada, _r.Holder("31001"));
    }

    [Fact]
    public void Another_students_device_can_be_a_temp_loaner_and_goes_back_to_them()
    {
        Office(); var before = _r.Everything();
        _r.Scan(Ben, "31001"); Assert.Equal("NOT THEIR DEVICE", _r.Main); _r.Press("Lend as a temp loaner..."); Assert.Equal("yesno", _r.Desk.Ask!.Kind); Assert.Contains("Ada Lark's device", _r.Desk.Ask.Text);
        _r.Answer(null); Assert.Equal(before, _r.Everything());
        _r.Scan(Ben, "31001"); _r.Press("Lend as a temp loaner..."); _r.Answer("yes");
        Assert.Equal("LOANED 31001", _r.Main); Assert.Contains("Ada Lark (1000001)'s device", _r.Sub);
        var h = _r.Device("31001").Holder!; Assert.Equal((Ben, true, "Ada Lark (1000001)"), (h.PersonKey, h.Loan, h.From)); Assert.NotNull(h.Due);
        Assert.Equal("lent to Ben Moss (1000002) as a temp loaner", _r.Sql("SELECT end_note FROM checkout WHERE device_id = ?1 AND kind = 'assigned' ORDER BY id DESC LIMIT 1", _r.Device("31001").Id));
        Assert.Contains(St.Loaners(), d => d.Asset == "31001");
        // Back: it is Ada's again.
        _r.Desk.Cancel(); var lent = _r.Everything(); _r.Scan("31001"); Assert.Equal("LOANER BACK 31001", _r.Main); Assert.Contains("Ada Lark (1000001)'s again", _r.Sub); Assert.Equal(Ada, _r.Holder("31001"));
        _r.Press("Undo"); Assert.Equal(lent, _r.Everything()); _r.Desk.UndoLast(); Assert.Equal(before, _r.Everything());
        // A loaner in the pool, a staff member's device, and one in repair are not offered.
        _r.Scan(Ben, "31008"); Assert.DoesNotContain("Lend as a temp loaner...", Buttons); _r.Desk.Cancel();
        _r.Scan(Ben, "31012"); Assert.DoesNotContain("Lend as a temp loaner...", Buttons);
    }

    [Fact]
    public void A_broken_device_asks_what_is_wrong_and_Cancel_does_nothing()
    {
        Office(); _r.SaysWhatIsWrong = null; var before = _r.Everything();
        _r.Scan("31001"); Assert.Equal(("form", "What is wrong with it?"), (_r.Desk.Ask!.Kind, _r.Desk.Ask.Title)); Assert.Equal(before, _r.Everything());
        _r.Answer(null); Assert.Null(_r.Desk.Ask); Assert.Equal(before, _r.Everything());
        _r.Scan("31001"); _r.Fill(("problem", " Cracked screen ")); Assert.Equal("IN REPAIR 31001", _r.Main); Assert.Equal("Cracked screen", Repair("31001").Problem);
        _r.Press("Undo"); Assert.Equal(before, _r.Everything());
        _r.Scan(Ada, "31008", "31001"); Assert.Equal("Lend 31008", _r.Desk.Ask!.Yes); Assert.Equal("", _r.Holder("31008")); _r.Fill(("problem", "Will not charge"));
        Assert.Equal("LOANED 31008", _r.Main); Assert.Equal("Will not charge; loaner 31008 lent", Repair("31001").Problem);
    }

    [Fact]
    public void Card_device_loaner_works_too_and_the_student_stays_held()
    {
        Office(); _r.Scan(Ada, "31001"); Assert.Equal("IN REPAIR 31001", _r.Main); Assert.Contains("Scan a loaner to lend it to Ada Lark", _r.Sub); Assert.Equal(Ada, _r.Desk.HeldPerson!.Key); _r.Scan("31008"); Assert.Equal(Ada, _r.Holder("31008")); Assert.Equal("31008", Repair("31001").Loaner);
    }

    [Fact]
    public void Who_can_not_have_one()
    {
        Office(); _r.Scan("31008", "pat@example.org"); Assert.Equal("NOT A STUDENT", _r.Main); Assert.Contains("31008 is still waiting", _r.Sub); _r.Scan(Dee); Assert.Equal("HAS LOANER 31009", _r.Main); Assert.Contains("31008 was not lent", _r.Sub); Assert.Null(_r.Desk.HeldDevice);
        // The one they have comes back, and then another goes out.
        _r.Scan("31008"); Assert.Equal("LOANER NOT LENT", _r.Main); _r.Scan("31009"); Assert.Equal("LOANER BACK 31009", _r.Main); Assert.Contains("Still holding Dee", _r.Sub); _r.Scan("31008"); Assert.Equal(Dee, _r.Holder("31008"));
        Assert.Throws<RefusedException>(() => St.OfficeLend(St.FindPerson("pat@example.org")!, _r.Device("31009"))); Assert.Throws<RefusedException>(() => St.OfficeLend(St.FindPerson(Dee)!, _r.Device("31009")));
        Assert.Contains("someone else", Assert.Throws<RefusedException>(() => St.OfficeLend(St.FindPerson(Ada)!, _r.Device("31009"), _r.Device("31001") with { Id = _r.Device("31011").Id })).Message);
        _r.Scan("9999999"); Assert.Equal("UNKNOWN STUDENT", _r.Main); _r.Scan("31017"); Assert.Equal("NOT TAGGED YET", _r.Main); _r.Scan("XYZZY-1"); Assert.Equal("NOT A TAGGED DEVICE", _r.Main); _r.Scan("zed"); Assert.Equal("NO SUCH STUDENT", _r.Main);
    }

    [Fact]
    public void While_a_loaner_is_held_only_their_device_counts()
    {
        Office(first: () => St.AddLoaner(_r.Device("31004"))); _r.Scan(Ada, "31008"); var before = _r.Everything();
        _r.Scan("31002"); Assert.Equal("NOT THEIR DEVICE", _r.Main); Assert.DoesNotContain("Ben", _r.Sub); Assert.Equal(["No, just the loaner"], Buttons); _r.Scan("31004"); Assert.Equal("HOLDING LOANER 31008", _r.Main);
        _r.Scan("31010"); Assert.Equal("REPORTED LOST 31010", _r.Main); Assert.Equal(["No, just the loaner"], Buttons); _r.Scan("9999999"); Assert.Contains("still held for Ada", _r.Sub); Assert.Equal(before, _r.Everything()); Assert.NotNull(_r.Desk.HeldLoan);
        // Another loaner coming back doesn't lose the place.
        _r.Scan("31009"); Assert.Equal("LOANER BACK 31009", _r.Main); Assert.Contains("No, just the loaner", Buttons); _r.Scan("31001"); Assert.Equal(Ada, _r.Holder("31008"));
    }

    [Fact]
    public void Another_card_starts_again()
    {
        Office(); _r.Scan(Ada, "31008", Ben); Assert.Equal("STUDENT: Ben Moss", _r.Main); Assert.Contains("31008 was not lent to Ada Lark", _r.Sub); Assert.Null(_r.Desk.HeldLoan); _r.Scan("31008", "31002"); Assert.Equal(Ben, _r.Holder("31008")); Assert.Equal(Ada, _r.Holder("31001"));
    }

    [Fact]
    public void What_waits_too_long_is_let_go()
    {
        Office(); _r.Scan(Ada, "31008"); _r.Clock.Pass(599); Assert.Equal(1, _r.Desk.SecondsLoanLeft); _r.Clock.Pass(2); var before = _r.Everything(); _r.Scan("31001"); Assert.Equal("LOANER NOT LENT", _r.Main); Assert.Equal(before, _r.Everything()); Assert.Null(_r.Desk.HeldLoan);
        _r.Scan(Ada, "31008"); _r.Clock.Pass(601); _r.Scan(Ben); Assert.Equal("LOANER NOT LENT", _r.Main); Assert.Null(_r.Desk.HeldPerson);
        _r.Scan(Ada, "31008"); _r.Clock.Pass(601); _r.Press("No, just the loaner"); Assert.Equal("LOANER NOT LENT", _r.Main); Assert.Equal(before, _r.Everything());
        _r.Scan(Ada); _r.Clock.Pass(121); _r.Scan("31008"); Assert.Equal("WAITED TOO LONG", _r.Main); Assert.Null(_r.Desk.HeldDevice); _r.Scan("31008"); _r.Desk.Cancel(); Assert.Equal("FRONT OFFICE", _r.Main); Assert.Null(_r.Desk.HeldDevice);
        _r.Scan(Ada, "31008"); _r.Desk.Cancel(); Assert.Contains("not lent to Ada Lark", _r.Sub); Assert.Null(_r.Desk.HeldLoan);
    }

    [Fact]
    public void Only_a_loaner_can_be_lent()
    {
        Office(); _r.Scan(Ada); var before = _r.Everything(); _r.Scan("31003"); Assert.Equal("31003 IS NOT A LOANER", _r.Main); Assert.Equal(["Lend as a temp loaner...", "Send for repair"], Buttons); Assert.Equal(before, _r.Everything()); Assert.Equal(Ada, _r.Desk.HeldPerson!.Key);
        Assert.Contains("not a loaner", Assert.Throws<RefusedException>(() => St.OfficeLend(St.FindPerson(Ben)!, _r.Device("31003"))).Message); Assert.Equal(before, _r.Everything());
        // Their own, with nothing on record: it is sent for repair for them.
        _r.Press("Send for repair"); Assert.Equal("IN REPAIR 31003", _r.Main); Assert.Equal(Ada, Repair("31003").PersonKey);
    }

    // ------------------------------------------------------------ coming back

    [Fact]
    public void A_loaner_on_its_own_comes_back_and_the_repair_knows()
    {
        Office(); _r.Scan("31009"); Assert.Equal("LOANER BACK 31009", _r.Main); Assert.Equal("", _r.Holder("31009")); Assert.Equal(["Undo", "Send for repair..."], Buttons);
        _r.Scan(Ada, "31008", "31001", "31008"); Assert.Equal("LOANER BACK 31008", _r.Main); Assert.Contains("31001, which it was lent for, is still in repair", _r.Sub); Assert.False(Repair("31001").LoanerOut); Assert.Null(St.RepairOfLoaner(_r.Device("31008")));
        _r.Press("Undo"); Assert.True(Repair("31001").LoanerOut); _r.Scan("31008"); _r.Press("Send for repair..."); Assert.Equal(["problem"], _r.Desk.Ask!.Fields!.Select(f => f.Name)); _r.Fill(("problem", "Cracked screen")); Assert.Equal("In repair", _r.Device("31008").Status);
        _r.Scan("31008"); Assert.Equal("LOANER 31008", _r.Main); Assert.Contains("can't be lent", _r.Sub);
    }

    [Fact]
    public void A_repaired_device_is_for_IT_to_give_back()
    {
        Office(); _r.Scan(Ada, "31008", "31001"); _r.Scan("31001"); Assert.Equal("IN REPAIR 31001", _r.Main); Assert.Contains("already in repair", _r.Sub);
        AsIt(() => St.FinishRepair(Repair("31001").Id, "hold")); var before = _r.Everything();
        _r.Scan(Ben, "31001"); Assert.Equal("NOT THEIR DEVICE", _r.Main); _r.Desk.Cancel(); _r.Scan("31001"); Assert.Equal("READY FOR PICKUP 31001", _r.Main); Assert.Contains("for Ada Lark", _r.Sub); Assert.Contains("Take loaner 31008 back from them first: scan it", _r.Sub); Assert.Empty(Buttons); Assert.Equal(before, _r.Everything());
        Assert.Contains("Take loaner 31008 back first", Assert.Throws<RefusedException>(() => St.FinishRepair(Repair("31001").Id, "back")).Message); Assert.DoesNotContain("swapback", Actions("31001"));
        // The loaner is scanned back, and then theirs can go back to them.
        _r.Scan("31008"); Assert.Equal("LOANER BACK 31008", _r.Main); Assert.Contains("31001 is repaired and kept for Ada", _r.Sub); Assert.Contains("Give 31001 back to Ada Lark now", _r.Sub); Assert.Equal(["Undo", "Give back to Ada Lark"], Buttons); Assert.False(Repair("31001").LoanerOut);
        _r.Scan(Ada); Assert.Contains("kept for them", _r.Sub); _r.Desk.Cancel(); _r.Scan("31001"); Assert.Contains("Give it back when they are here", _r.Sub); Assert.Equal(["Give back to Ada Lark"], Buttons);
        // A loaner is held, and theirs is the repaired one.
        AsIt(() => { St.StartRepair(_r.Device("31002"), "screen"); St.FinishRepair(Repair("31002").Id, "hold"); St.HandOut(St.FindPerson(Ben)!, _r.Device("31003")); }); before = _r.Everything(); _r.Scan(Ben, "31008", "31002"); Assert.Equal("READY FOR PICKUP 31002", _r.Main); Assert.Equal(["Give back to Ben Moss", "No, just the loaner"], Buttons); Assert.Equal(before, _r.Everything());
    }


    [Fact]
    public void One_that_IT_handed_out_meanwhile_is_not_taken_in()
    {
        Office(first: () => { St.StartRepair(_r.Device("31001"), "screen", loaner: "31003"); }); var before = _r.Everything(); _r.Scan("31003"); Assert.Equal("LOANER 31003", _r.Main); Assert.Contains("while 31001 is in repair", _r.Sub); Assert.Equal(before, _r.Everything());
    }

    [Fact]
    public void IT_swaps_back_what_the_office_lent()
    {
        Office(); _r.Scan(Ada, "31008", "31001"); St.LeaveOffice(""); var d = new Desk(St); d.SetMode(ScanMode.CheckIn); St.FinishRepair(Repair("31001").Id, "hold");
        d.Scan("31008", false); Assert.Equal("LOANER BACK 31008", d.Banner.Main); Assert.Equal("Give 31001 back", d.Banner.Buttons[^1].Text); d.Press(d.Banner.Id, d.Banner.Buttons.Count - 1); Assert.Equal(Ada, _r.Holder("31001"));
        St.UseOffice(""); _r.Scan(Ada, "31008", "31001"); St.LeaveOffice(""); Assert.Equal("BACK TO STUDENT 31001", St.FinishRepair(Repair("31001").Id, "back").Main); Assert.Equal("", _r.Holder("31008"));
    }

    // ------------------------------------------------------------ devices brought in

    [Fact]
    public void What_IT_marked_missing_is_only_shown()
    {
        Office(); var before = _r.Everything(); _r.Scan("31011"); Assert.Equal("MARKED MISSING 31011", _r.Main); Assert.Contains("Eli Voss's", _r.Sub); Assert.Contains("tell IT", _r.Sub); Assert.Equal(["Send for repair"], Buttons); Assert.Equal(before, _r.Everything());
        _r.Scan(Eli, "31008"); _r.Press("No, just the loaner"); Assert.NotEqual("", _r.Device("31011").MissingSince); _r.Press("Undo"); Assert.Equal(before, _r.Everything());
    }

    [Fact]
    public void What_the_office_takes_in_or_lends_is_not_missing_any_more()
    {
        Office(first: () => { St.MarkMissing(_r.Device("31009")); St.MarkMissing(_r.Device("31008")); }); var before = _r.Everything();
        _r.Scan("31011"); _r.Press("Send for repair"); Assert.Equal("IN REPAIR 31011", _r.Main); Assert.Equal((Eli, ""), (Repair("31011").PersonKey, _r.Device("31011").MissingSince)); _r.Press("Undo"); Assert.Equal(before, _r.Everything());
        _r.Scan(Eli, "31008", "31011"); Assert.Equal("LOANED 31008", _r.Main); Assert.Equal(("", "", "In repair"), (_r.Device("31008").MissingSince, _r.Device("31011").MissingSince, _r.Device("31011").Status)); _r.Press("Undo"); Assert.Equal(before, _r.Everything());
        _r.Scan("31009"); Assert.Equal("LOANER BACK 31009", _r.Main); Assert.Equal("", _r.Device("31009").MissingSince); _r.Press("Undo"); Assert.Equal(before, _r.Everything());
    }

    [Theory]
    [InlineData("31005", "IN REPAIR 31005")] [InlineData("31006", "IN REPAIR 31006")] [InlineData("31003", "IN REPAIR 31003")] [InlineData("31012", "IN REPAIR 31012")] [InlineData("31014", "IN REPAIR 31014")] [InlineData("31010", "REPORTED LOST 31010")]
    public void Any_device_on_its_own(string asset, string says) { Office(); _r.Scan(asset); Assert.Equal(says, _r.Main); Assert.DoesNotContain(_r.Desk.Banner.Buttons, b => b.Text is "Recovered..." or "Lend Pat Quill a loaner"); }

    [Fact]
    public void Somebody_elses_with_a_student_waiting()
    {
        Office(); var before = _r.Everything(); _r.Scan(Ada, "31002"); Assert.Equal("NOT THEIR DEVICE", _r.Main); Assert.Equal(before, _r.Everything()); Assert.Equal(Ada, _r.Desk.HeldPerson!.Key);
    }

    [Fact]
    public void Another_type_and_another_school_go_to_IT()
    {
        Office(first: () => { St.SetType(_r.Device("31003"), "iPad"); St.SetBuilding(_r.Device("31004"), "South School"); St.Settings.WorkingType = "iPad"; }); var before = _r.Everything();
        Assert.Equal("Chromebook", _r.Desk.WorkingOn); _r.Scan("31003"); Assert.Equal("WRONG DEVICE TYPE", _r.Main); Assert.Empty(Buttons); _r.Scan("31004"); Assert.Equal("BELONGS TO South School", _r.Main); Assert.Empty(Buttons); Assert.Empty(Actions("31004")); Assert.Equal(before, _r.Everything());
    }

    // ------------------------------------------------------------ the rest is IT's

    [Fact]
    public void The_panel_has_only_what_the_office_does()
    {
        Office(); Assert.Equal(["repair"], Actions("31001")); Assert.Equal(["lend", "repair"], Actions("31008")); Assert.Equal(["loanback", "due"], Actions("31009")); Assert.Empty(Actions("31014")); Assert.Equal(["repair"], Actions("31011")); Assert.Empty(Actions("31010"));
        _r.Do("31008", "lend"); Assert.Equal("31008", _r.Desk.HeldDevice!.Asset); _r.Desk.Cancel(); var before = _r.Everything(); foreach (var no in new[] { "missing", "found", "repairticket", "swapback" }) _r.Desk.Do(_r.Device("31001").Id, no); Assert.Equal(before, _r.Everything());
        _r.Do("31001", "repair"); Assert.Equal(["problem"], _r.Desk.Ask!.Fields!.Select(f => f.Name)); _r.Fill(("problem", "Hinge")); Assert.Equal("Hinge", Repair("31001").Problem);
        Assert.Equal(["cancelrepair"], Actions("31001"));
        AsIt(() => St.FinishRepair(Repair("31001").Id, "hold")); Assert.Equal(["swapback"], Actions("31001"));
        _r.Do("31009", "due"); _r.Fill(("due", "2026-12-23T15:30")); _r.Do("31009", "loanback"); Assert.Equal("LOANER BACK 31009", _r.Main); Assert.Empty(_r.Desk.PersonActions(St.PeopleRows().First(p => p.Key == Fay)));
    }

    [Fact]
    public void The_office_can_cancel_a_repair_it_started_but_not_close_one()
    {
        Office(); var before = _r.Everything();
        _r.Do("31001", "repair"); _r.Fill(("problem", "Hinge")); Assert.Equal("In repair", Repair("31001").State);
        Assert.Contains("Only IT closes a repair", Assert.Throws<RefusedException>(() => St.FinishRepair(Repair("31001").Id, "spare")).Message);
        _r.Do("31001", "cancelrepair"); _r.Answer("yes"); Assert.Equal("REPAIR CANCELLED 31001", _r.Main); Assert.Equal(before, _r.Everything());
        // Started with a loaner at the desk: cancelling takes the loaner back too.
        _r.Scan(Ada, "31008", "31001"); Assert.Equal(Ada, _r.Holder("31008")); Assert.Equal(["cancelrepair"], Actions("31001"));
        _r.Do("31001", "cancelrepair"); _r.Answer("yes"); Assert.Equal("REPAIR CANCELLED 31001", _r.Main); Assert.Equal(before, _r.Everything());
    }

    [Fact]
    public void The_records_refuse_everything_else_whoever_asks()
    {
        Office(); var before = _r.Everything(); var ben = St.FindPerson(Ben)!; var r14 = Repair("31014").Id;
        Action[] no =
        [
            () => St.HandOut(St.FindPerson(Fay)!, _r.Device("31003")), () => St.CheckIn(_r.Device("31001")), () => St.Tag("5CND7777X"), () => St.SetCondition(_r.Device("31003"), "Broken", "x"), () => St.AddLoaner(_r.Device("31003")), () => St.RemoveLoaner(_r.Device("31008")),
            () => St.FinishRepair(r14, "spare"), () => St.FinishRepair(r14, "dead"), () => St.FinishRepair(r14, "hold"), () => St.FinishRepair(r14, "back"), () => St.SetRepairTicket(r14, "123"), () => St.StartRepair(_r.Device("31001"), "x", "123"), () => St.StartRepair(_r.Device("31001"), "x", warranty: true), () => St.MarkMissing(_r.Device("31001")), () => St.MarkFound(_r.Device("31011"), "x"), () => St.StartRepair(_r.Device("31001"), "x", loaner: "31003"), () => St.RepairLoaner(r14, "31003"), () => St.ReportGone(_r.Device("31001"), true, "x"), () => St.LogMaintenance(_r.Device("31001"), "Cleaned"),
            () => St.SetType(_r.Device("31001"), "iPad"), () => St.SetBuilding(_r.Device("31001"), "South School"), () => St.Untag(_r.Device("31003"), "x"), () => St.SetNoDevice(ben.Id, "x"), () => St.AddStaff("a@example.org", "A B", "", ""), () => St.SaveSettings(new Dictionary<string, string> { ["DupLockSeconds"] = "3" }),
            () => St.WorkAt("South School"), () => St.Lend(ben, _r.Device("31008")), () => St.Restore("x"), () => St.TakeOutOfCart(_r.Device("31013")), () => St.LabelDone(_r.Device("31002")),
        ];
        for (var i = 0; i < no.Length; i++) { var x = Record.Exception(no[i]); Assert.True(x is RefusedException, $"{i}: {x}"); }
        Assert.Equal(before, _r.Everything()); Assert.Equal("North School", St.Here);
    }

    [Fact]
    public void So_does_the_desk()
    {
        Office(); var before = _r.Everything(); var d = _r.Desk;
        foreach (var m in Enum.GetValues<ScanMode>()) { d.SetMode(m); Assert.Equal(ScanMode.Desk, d.Mode); }
        foreach (var act in new Action[] { () => d.SetWorkingOn("iPad"), () => d.SetSerialMustContain("X"), () => d.SetSchool("South School"), () => d.SaveSettings(new Dictionary<string, string>()), () => d.Take([1]), () => d.Recycle(1, [1], "x"), () => d.AskRestore("x"), () => d.Do("c0", "edit"), () => d.Do("p1", "nodevice"), () => d.Do("h0", "edit"), () => d.Do("s0", "add"), () => d.Do("i0", "add"), () => d.Do("u0", "start") })
        { d.SetMode(ScanMode.Desk); act(); Assert.Equal("ASK IT", _r.Main); Assert.Null(d.Ask); }
        d.Do(_r.Device("31001").Id, "untag"); d.Do(_r.Device("31001").Id, "checkin"); Assert.Null(d.HeldDevice); _r.Scan("ATS-CART-C1"); Assert.DoesNotContain("Open this cart", Buttons); Assert.Equal(before, _r.Everything());
    }

    [Fact]
    public void What_was_done_as_IT_is_not_undone_here()
    {
        var id = St.HandOut(St.FindPerson(Fay)!, _r.Device("31003")).Undo; _r.Do("31001", "missing"); Office(); Assert.Equal("", _r.Desk.LastUndo); Assert.Equal(Station.ItDoesThat, Assert.Throws<RefusedException>(() => St.Undo(id)).Message); Assert.Equal(Fay, _r.Holder("31003"));
        St.LeaveOffice(""); St.Undo(id); Assert.Equal("", _r.Holder("31003"));
    }

    // ------------------------------------------------------------ the mode

    [Fact]
    public void The_PIN_is_needed_to_leave_and_the_mode_is_kept()
    {
        St.WorkAt("North School"); _r.Desk.Do("f0", "change"); _r.Fill(("pin", "123"), ("again", "123")); Assert.Contains("4 characters", _r.Desk.Ask!.Error); _r.Fill(("pin", "1234"), ("again", "1243")); Assert.Contains("not the same", _r.Desk.Ask!.Error); _r.Desk.Cancel(); Assert.False(St.Office);
        Office("2468"); _r.Restart(); Assert.True(St.Office); Assert.Equal(ScanMode.Desk, _r.Desk.Mode); _r.Desk.Start(); Assert.Null(_r.Desk.Ask); Assert.Equal("North School", St.Here);
        _r.Desk.Do("f0", "change"); _r.Fill(("pin", "2467")); Assert.Contains("not the PIN", _r.Desk.Ask!.Error); Assert.True(St.Office); _r.Fill(("pin", "2468")); Assert.Equal("TECH DESK", _r.Main); Assert.False(St.Office); Assert.Equal(ScanMode.HandOut, _r.Desk.Mode);
        St.UseOffice("2468"); St.ResetOffice(); Assert.False(St.Office); Assert.False(St.OfficePin);
    }

    [Fact]
    public void Its_school_is_asked_for_first()
    {
        Assert.Throws<RefusedException>(() => St.UseOffice("")); St.WorkAt("South School"); St.UseOffice(""); Assert.Throws<RefusedException>(() => St.UseOffice("")); St.LeaveOffice(""); Assert.Throws<RefusedException>(() => St.LeaveOffice(""));
    }

    [Fact]
    public void A_front_offices_own_records_come_in_as_a_front_office()
    {
        // The PIN 2468, as the current ATS keeps it.
        using var r = new Room("""{"SerialMustContain":"CND","StationMode":"Office","OfficePinHash":"HASH"}""".Replace("HASH", Convert.ToHexStringLower(System.Security.Cryptography.SHA256.HashData("ATS-office|2468"u8))));
        Assert.True(r.Station.Office); Assert.Equal(ScanMode.Desk, r.Desk.Mode); r.Desk.Start(); r.Fill(("school", "North School")); Assert.Equal("FRONT OFFICE", r.Main); Assert.Equal("North School", r.Station.Here);
        Assert.Throws<RefusedException>(() => r.Station.LeaveOffice("2469")); r.Station.LeaveOffice("2468"); Assert.False(r.Station.Office);
        // Used once, it is kept the slow, salted way from then on.
        string Kept() => (string)r.Sql("SELECT value FROM setting WHERE key = 'station.OfficePinHash'")!;
        Assert.StartsWith("pbkdf2$", Kept()); Assert.DoesNotContain("2468", Kept());
        r.Station.UseOffice("1357"); var first = Kept(); Assert.StartsWith("pbkdf2$", first);
        Assert.Throws<RefusedException>(() => r.Station.LeaveOffice("2468")); r.Station.LeaveOffice("1357"); Assert.False(r.Station.Office);
        r.Station.UseOffice("1357"); Assert.NotEqual(first, Kept());   // salted: the same PIN is kept differently each time
    }

    // ------------------------------------------------------------ late ones

    [Fact]
    public void Late_loaners_are_told_once_a_day()
    {
        _r.Desk.Opened(); Assert.Equal("HAND OUT", _r.Main); Office(); _r.Desk.Opened(); Assert.Equal("1 OVERDUE LOANER", _r.Main); Assert.Contains("31009 with Dee Holt", _r.Sub);
        _r.Desk.SetMode(ScanMode.Desk); _r.Desk.Opened(); Assert.Equal("FRONT OFFICE", _r.Main); _r.Clock.Pass(86400); _r.Scan(Ada); _r.Desk.Opened(); Assert.Equal("STUDENT: Ada Lark", _r.Main); _r.Desk.Cancel(); _r.Desk.Opened(); Assert.Equal("1 OVERDUE LOANER", _r.Main);
    }

    [Fact]
    public void Signed_in_it_is_only_what_they_lent_or_made_due()
    {
        Office(); St.SignIn("kim@example.org"); Assert.Empty(St.LateLoans()); St.SetDue(_r.Device("31009"), _r.Clock.Time.LocalDateTime.AddHours(1)); Assert.Empty(St.LateLoans()); _r.Clock.Pass(7200); Assert.Equal("31009", Assert.Single(St.LateLoans()).Asset);
        St.SignIn("lee@example.org"); Assert.Empty(St.LateLoans()); St.SignIn("sam@example.org"); Assert.Empty(St.LateLoans()); St.SignOut(); Assert.Single(St.LateLoans());
    }
}
