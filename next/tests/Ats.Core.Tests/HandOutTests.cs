namespace Ats.Core.Tests;

public sealed class HandOutTests : IDisposable
{
    readonly Room _r = new();
    public void Dispose() => _r.Dispose();

    void Unchanged(Action act) { var was = _r.Everything(); act(); Assert.Equal(was, _r.Everything()); }

    [Fact]
    public void Student_then_device_hands_it_out()
    {
        _r.Scan("1000006");
        Assert.Equal("STUDENT: Fay Marsh", _r.Main); Assert.Contains("grade 8", _r.Sub);
        _r.Scan("31003");
        Assert.Equal("HANDED OUT 31003", _r.Main); Assert.Equal("ok", _r.Desk.Banner.Kind);
        Assert.Equal("1000006", _r.Holder("31003")); Assert.Null(_r.Desk.HeldPerson);
        Assert.Equal("Assigned", _r.Device("31003").Status);
        Assert.Contains("Next free device: 31004.", _r.Sub);
    }

    [Theory]
    [InlineData("5CND1004X")] [InlineData("S/N: 5cnd1004x")] [InlineData("https://example.com/01/00199251611490/21/5CND1004X?240=x")] [InlineData("(01)00199251611490(21)5CND1004X(240)A")] [InlineData("MS-31004")] [InlineData("\u200B31004 ")]
    public void A_device_is_known_by_any_of_its_barcodes(string scan)
    {
        _r.Scan("1000006", scan);
        Assert.Equal("1000006", _r.Holder("31004"));
    }

    [Theory]
    [InlineData("gus")] [InlineData("O'Dell, Gus")] [InlineData("Gus O'Dell (1000008)")] [InlineData("1000008  Gus O'Dell")] [InlineData("1000008")] [InlineData("<1000008@example.org>")]
    public void A_student_is_known_by_card_name_or_email(string text) { _r.Scan(text); Assert.Equal("1000008", _r.Desk.HeldPerson?.Key); }

    [Fact]
    public void A_name_that_fits_several_is_asked_about()
    {
        _r.Scan("fay m");
        Assert.Equal("WHICH STUDENT?", _r.Main); Assert.Equal("fay m", _r.Desk.KeepText); Assert.Null(_r.Desk.HeldPerson);
        _r.Scan("fay marsh"); Assert.Equal("1000006", _r.Desk.HeldPerson?.Key);
        _r.Scan("zed"); Assert.Equal("NO SUCH STUDENT", _r.Main);
    }

    [Theory]
    [InlineData("31003", "SCAN THE STUDENT FIRST")] [InlineData("31015", "NOT TAGGED YET")] [InlineData("31016", "NOT TAGGED YET")] [InlineData("5CND7777Q", "UNKNOWN: HELD")]
    [InlineData("1999999", "UNKNOWN STUDENT")] [InlineData("31010", "REPORTED LOST 31010")] [InlineData("31008", "LOANER 31008")] [InlineData("31009", "OVERDUE LOANER 31009")]
    public void A_scan_that_cant_hand_out_changes_nothing(string scan, string says) => Unchanged(() => { _r.Scan(scan); Assert.Equal(says, _r.Main); });

    [Theory]
    [InlineData("31005", "marked broken (cracked screen)")] [InlineData("31006", "not returned yet")] [InlineData("31014", "in repair")]
    public void An_out_of_service_device_is_refused_and_the_student_kept(string device, string why) => Unchanged(() =>
    {
        _r.Scan("1000006", device);
        Assert.Equal("NOT HANDED OUT", _r.Main); Assert.Contains(why, _r.Sub); Assert.Equal("1000006", _r.Desk.HeldPerson?.Key);
    });

    [Fact]
    public void A_second_device_marks_the_first_not_returned_with_its_reason_in_one_save()
    {
        _r.Scan("1000001"); Assert.Equal("ALREADY HAS A DEVICE", _r.Main);
        _r.Scan("31003"); Assert.Equal("yesno", _r.Desk.Ask?.Kind); Assert.Contains("Not returned", _r.Desk.Ask!.Text);
        _r.Answer("yes"); Assert.Equal("reason", _r.Desk.Ask?.Kind); Assert.Equal(Station.ReplacementReasons, _r.Desk.Ask!.Suggestions); Assert.Equal("1000001", _r.Holder("31001"));
        _r.Answer("Broken");
        Assert.Equal("HANDED OUT 31003", _r.Main); Assert.Contains("31001 is taken off Ada Lark and marked Not returned.", _r.Sub); Assert.Contains("31001 handed in: send for repair", _r.Desk.Banner.Buttons.Select(b => b.Text));
        Assert.Equal("", _r.Holder("31001")); Assert.Equal("1000001", _r.Holder("31003")); Assert.Equal("Not returned", _r.Device("31001").Status);
        Assert.Equal("Broken", _r.Sql("SELECT return_reason FROM checkout c JOIN tag t ON t.device_id = c.device_id WHERE t.asset_id = '31001'"));
        Assert.Equal(4L, _r.Sql("SELECT count(*) FROM event WHERE station = 'test-pc'"));
        Assert.Equal(1L, _r.Sql("SELECT count(DISTINCT json_extract(data, '$.action')) FROM event WHERE station = 'test-pc'"));
        // Broken, so handing it in marks it Broken and asks about a repair: it never goes straight back into service.
        _r.Press("31001 handed in: send for repair");
        Assert.Equal("Broken", _r.Device("31001").Condition); Assert.NotNull(_r.Desk.Ask);
    }

    [Fact]
    public void Saying_no_or_giving_no_reason_swaps_nothing() => Unchanged(() =>
    {
        _r.Scan("1000001", "31003"); _r.Answer(null);
        Assert.Equal("NOT HANDED OUT", _r.Main); Assert.Null(_r.Desk.HeldPerson);
        _r.Scan("1000001", "31003"); _r.Answer("yes"); _r.Answer(""); Assert.NotNull(_r.Desk.Ask);
        _r.Answer(null); Assert.Contains("No reason was given", _r.Sub); Assert.Equal("1000001", _r.Desk.HeldPerson?.Key);
    });

    [Fact]
    public void A_scan_never_answers_a_question() => Unchanged(() =>
    {
        _r.Scan("1000001", "31003"); var ask = _r.Desk.Ask!.Id;
        _r.Scan("yes", "31004", "1000006"); _r.Desk.SetMode(ScanMode.Tag); _r.Desk.Do(_r.Device("31004").Id, "broken"); _r.Desk.UndoLast();
        Assert.Equal(ask, _r.Desk.Ask?.Id); Assert.Equal(3, _r.Desk.Ignored); Assert.Equal(ScanMode.HandOut, _r.Desk.Mode);
        _r.Desk.Answer(ask - 1, "yes"); Assert.NotNull(_r.Desk.Ask);
    });

    [Fact]
    public void A_device_somebody_has_needs_a_yes()
    {
        _r.Scan("1000006", "31002"); Assert.Contains("checked out to Ben Moss (1000002) since 2026-09-02", _r.Desk.Ask?.Text);
        _r.Answer(null); Assert.Equal("1000002", _r.Holder("31002")); Assert.Equal("1000006", _r.Desk.HeldPerson?.Key);
        _r.Scan("31002"); _r.Answer("yes");
        Assert.Equal("1000006", _r.Holder("31002")); Assert.Contains("Checked in 31002 from Ben Moss (1000002).", _r.Sub);
    }

    [Fact]
    public void Swapping_for_a_device_somebody_else_has_asks_both_first()
    {
        _r.Scan("1000001", "31002"); _r.Answer("yes"); Assert.Contains("Ben Moss", _r.Desk.Ask?.Text);
        _r.Answer(null); Assert.Contains("nothing was checked in", _r.Sub); Assert.Equal("1000001", _r.Holder("31001"));
        _r.Scan("31002"); _r.Answer("yes"); _r.Answer("yes"); _r.Answer("Loaner returned");
        Assert.Equal("1000001", _r.Holder("31002")); Assert.Equal("", _r.Holder("31001"));
    }

    [Fact]
    public void Already_theirs() => Unchanged(() => { _r.Scan("1000001", "31001"); Assert.Equal("ALREADY HAS IT", _r.Main); });

    /// <summary>The records refuse these by themselves, whatever a screen forgets to ask.</summary>
    [Theory]
    [InlineData("1000001", "31003", "One device per student")] [InlineData("1000006", "31002", "Check it in first")] [InlineData("1000006", "31005", "marked broken")] [InlineData("1000006", "31006", "not returned")]
    [InlineData("1000006", "31008", "is a loaner")] [InlineData("1000001", "31001", "Nothing to change")]
    public void The_records_refuse_it_too(string who, string device, string why) => Unchanged(() =>
        Assert.Contains(why, Assert.Throws<RefusedException>(() => _r.Station.HandOut(_r.Station.FindPerson(who)!, _r.Device(device))).Message));

    [Fact]
    public void Staff_can_have_any_number()
    {
        _r.Scan("PAT@example.org"); Assert.Equal("STAFF: Pat Quill", _r.Main);
        _r.Scan("31003"); Assert.Null(_r.Desk.Ask); Assert.Contains("They also have 31012.", _r.Sub);
        _r.Scan("pat@example.org", "31004"); Assert.Equal("pat@example.org", _r.Holder("31004"));
    }

    [Fact]
    public void Bulk_swap_doesnt_ask_and_marks_the_old_one_not_returned()
    {
        _r.Desk.SetBulkSwap(true); _r.Scan("1000001", "31003");
        Assert.Null(_r.Desk.Ask); Assert.Equal("1000001", _r.Holder("31003")); Assert.Equal("Not returned", _r.Device("31001").Status);
        Assert.Contains("from Ada Lark (1000001), replaced by 31003", _r.Device("31001").ConditionNote);
    }

    [Fact]
    public void Their_own_uncollected_device_can_go_back_to_them()
    {
        _r.Scan("1000003", "31006"); Assert.Equal("Hand back their old device", _r.Desk.Ask?.Title);
        _r.Answer("yes");
        Assert.Equal("1000003", _r.Holder("31006")); Assert.True(_r.Device("31006").InService); Assert.Equal("Available", _r.Device("31007").Status);
    }

    [Fact]
    public void A_student_who_waits_too_long_is_dropped() => Unchanged(() =>
    {
        _r.Scan("1000006"); Assert.Equal(120, _r.Desk.SecondsHeldLeft); _r.Clock.Pass(121);
        _r.Scan("31003"); Assert.Equal("STUDENT HOLD EXPIRED", _r.Main); Assert.Null(_r.Desk.HeldPerson);
    });

    [Fact]
    public void Esc_lets_go() { _r.Scan("1000006"); _r.Desk.Cancel(); Assert.Null(_r.Desk.HeldPerson); _r.Scan("31003"); Assert.Equal("SCAN THE STUDENT FIRST", _r.Main); }

    [Fact]
    public void The_hand_out_button_waits_for_the_student()
    {
        _r.Mode(ScanMode.Tag); _r.Desk.Do(_r.Device("31004").Id, "handout"); Assert.Equal("HANDING OUT 31004", _r.Main);
        _r.Scan("1000006"); Assert.Equal("1000006", _r.Holder("31004"));
        _r.Scan("1000008"); _r.Desk.Do(_r.Device("31003").Id, "handout"); Assert.Equal("1000008", _r.Holder("31003"));
    }

    [Fact]
    public void Next_free_skips_what_isnt_ready()
    {
        _r.Scan("1000006", "31003", "1000008", "31004");
        Assert.Null(_r.Station.NextFree());   // broken, not collected, loaners, stolen, missing, in a cart and in repair are all left
    }

    [Fact]
    public void A_missing_device_that_is_scanned_is_found()
    {
        _r.Scan("31011"); Assert.StartsWith("31011 was marked missing since", _r.Sub); Assert.Equal("SCAN THE STUDENT FIRST", _r.Main);
        Assert.Equal("Assigned", _r.Device("31011").Status); Assert.Equal("1000005", _r.Holder("31011"));
    }

    [Fact]
    public void Loaners_are_lent_beside_their_own()
    {
        _r.Scan("1000001", "31008"); Assert.Equal("LOANED 31008", _r.Main); Assert.Contains("They keep their own 31001.", _r.Sub);
        Assert.Equal("On loan", _r.Device("31008").Status); Assert.Equal("1000001", _r.Holder("31001"));
        _r.Mode(ScanMode.CheckIn).Scan("31008"); Assert.Equal("LOANER BACK 31008", _r.Main); Assert.Equal("Loaner", _r.Device("31008").Status);
        _r.Scan("31009"); Assert.Equal("warn", _r.Desk.Banner.Kind); Assert.Contains("overdue since", _r.Sub);
        _r.Mode(ScanMode.HandOut).Scan("1000004", "31008"); _r.Scan("1000004", "31009"); Assert.Equal("LOANER NOT CHANGED", _r.Main); Assert.Contains("already has loaner 31008", _r.Sub);
    }

    // ------------------------------------------------------------ the duplicate guard

    [Fact]
    public void The_same_card_twice_locks_everything()
    {
        _r.Scan("1000006", "31003"); _r.Clock.Pass(65);
        var was = _r.Everything();
        _r.Scan("1000006", "31004");
        Assert.Equal("DUPLICATE ASSIGNMENT", _r.Main); Assert.Contains("just given 31003, 1 min ago", _r.Sub);
        var alarms = _r.Desk.Alarms;
        _r.Scan("1000008", "31004"); Assert.Equal(alarms + 2, _r.Desk.Alarms);
        _r.Desk.SetMode(ScanMode.CheckIn); _r.Desk.Cancel(); _r.Desk.UndoLast(); _r.Desk.Do(_r.Device("31004").Id, "handout");
        _r.Press("Reassign to 31004"); _r.Press("Keep current (31003)");   // too soon
        Assert.NotNull(_r.Desk.Lock); Assert.Equal(15, _r.Desk.LockSecondsLeft); Assert.Equal(was, _r.Everything());
        _r.Clock.Pass(15); _r.Press("Keep current (31003)");
        Assert.Null(_r.Desk.Lock); Assert.Equal("NOT HANDED OUT", _r.Main); Assert.Equal(was, _r.Everything());
        _r.Scan("1000008", "31004"); Assert.Equal("HANDED OUT 31004", _r.Main);
    }

    [Fact]
    public void Reassign_swaps_without_asking_again()
    {
        _r.Scan("1000006", "31003", "1000006", "31004"); _r.Clock.Pass(15);
        Assert.Contains("31003", _r.Sub); Assert.Contains("31004", _r.Sub); Assert.Contains("scanned twice", _r.Sub);
        _r.Press("Reassign to 31004"); Assert.Null(_r.Desk.Ask);
        Assert.Equal("1000006", _r.Holder("31004")); Assert.Equal("", _r.Holder("31003"));
    }

    [Fact]
    public void After_half_an_hour_it_is_an_ordinary_swap() { _r.Scan("1000006", "31003"); _r.Clock.Pass(31 * 60); _r.Scan("1000006", "31004"); Assert.Null(_r.Desk.Lock); Assert.NotNull(_r.Desk.Ask); }

    [Fact]
    public void The_guard_covers_bulk_swap() { _r.Desk.SetBulkSwap(true); _r.Scan("1000006", "31003", "1000006", "31004"); Assert.NotNull(_r.Desk.Lock); }

    [Fact]
    public void The_guard_holds_after_the_program_is_opened_again() { _r.Scan("1000006", "31003"); _r.Restart(); _r.Scan("1000006", "31004"); Assert.NotNull(_r.Desk.Lock); }
}
