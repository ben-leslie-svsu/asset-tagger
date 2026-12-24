namespace Ats.Core.Tests;

public sealed class RepairTests : IDisposable
{
    readonly Room _r = new();
    public void Dispose() => _r.Dispose();
    Repair Repair(string asset) => Assert.Single(_r.Station.Repairs(true), r => r.Asset == asset);
    void Refused(string why, Action act) { var was = _r.Everything(); Assert.Contains(why, Assert.Throws<RefusedException>(act).Message); Assert.Equal(was, _r.Everything()); }
    void Send(string asset, string loaner = "") { _r.Do(asset, "repair"); _r.Fill(loaner == "" ? [("problem", "Cracked screen")] : [("problem", "Cracked screen"), ("loaner", loaner)]); }
    void Finish(string asset, string next, string note = "") { _r.Do(asset, "repairdone"); _r.Fill(("next", next), ("note", note)); }

    [Fact]
    public void Sent_with_a_loaner_and_swapped_back()
    {
        _r.Do("31001", "repair"); _r.Fill(("problem", " Cracked  screen "), ("ticket", "# 12345"), ("warranty", "true"), ("loaner", "31003"));
        Assert.Equal("IN REPAIR 31001", _r.Main); Assert.Contains("Checked in from Ada Lark (1000001).", _r.Sub); Assert.Contains("in repair: Cracked screen. Ticket #12345. Warranty repair", _r.Sub); Assert.Contains("31003 (serial 5CND1003X) is handed out to Ada Lark", _r.Sub);
        Assert.Equal(("In repair", ""), (_r.Device("31001").Status, _r.Holder("31001"))); Assert.Equal("1000001", _r.Holder("31003"));
        var x = Repair("31001"); Assert.Equal(("Cracked screen", "12345", true, true, "31003", "Ada Lark (1000001)", "In repair"), (x.Problem, x.Ticket, x.Warranty, x.LoanerOut, x.Loaner, x.Who, x.State));
        Assert.Equal("Sent for repair: Cracked screen", _r.Sql("SELECT return_reason FROM checkout WHERE device_id = ?1", _r.Device("31001").Id));

        _r.Scan("1000006", "31001"); Assert.Contains("can't be handed out until it comes back", _r.Sub); _r.Desk.Cancel();
        Finish("31001", "back", "new screen");
        Assert.Equal("BACK TO STUDENT 31001", _r.Main); Assert.Equal("Loaner 31003 checked in. 31001 (serial 5CND1001X) is handed out to Ada Lark (1000001).", _r.Sub);
        Assert.Equal(("1000001", ""), (_r.Holder("31001"), _r.Holder("31003"))); Assert.Equal("Available", _r.Device("31003").Status); Assert.Equal("Swapped back", Repair("31001").State);
        Assert.Equal(["Back from repair", "Sent for repair"], _r.Station.Maintenance(_r.Device("31001").Id).Select(m => m.Type));
    }

    [Fact]
    public void A_loaner_swapped_out_no_longer_holds_its_repair()
    {
        Send("31001", "31003"); Assert.True(Repair("31001").LoanerOut);
        // The loaner breaks: the student is given 31004 in its place, and 31003 isn't handed in.
        _r.Clock.Pass(3600); _r.Mode(ScanMode.HandOut).Scan("1000001", "31004"); if (_r.Desk.Ask != null) _r.Answer("yes"); if (_r.Desk.Ask != null) _r.Answer("Broken");
        Assert.Equal("1000001", _r.Holder("31004")); Assert.False(Repair("31001").LoanerOut);
        // So 31003 can go for repair itself, once it is back.
        _r.Station.StartRepair(_r.Device("31003"), "Broken hinge"); Assert.Equal("In repair", _r.Device("31003").Status);
    }

    [Fact]
    public void Kept_until_they_bring_the_loaner_back()
    {
        Send("31001", "31003"); Finish("31001", "hold");
        Assert.Contains("kept for Ada Lark", _r.Sub); Assert.Equal("Ready", Repair("31001").State); Assert.Equal("In repair", _r.Device("31001").Status);
        _r.Mode(ScanMode.CheckIn).Scan("31003", "1000001"); Assert.Contains("It was the loaner for 31001's repair", _r.Sub); Assert.False(Repair("31001").LoanerOut);
        _r.Press("Swap back"); Assert.Equal("BACK TO STUDENT 31001", _r.Main); Assert.Equal("1000001", _r.Holder("31001"));
    }

    [Fact]
    public void A_spare_or_past_repair()
    {
        Send("31001", "31003"); Finish("31001", "spare"); Assert.Contains("still has loaner 31003", _r.Sub); Assert.Equal("Available", _r.Device("31001").Status);
        // Can't be repaired, with a loaner out: the repair stays open until the student is given a new device.
        Send("31002", "31004"); Finish("31002", "dead", "board"); Assert.Contains("keeps loaner 31004 until they are given a new device", _r.Sub); Assert.Equal(("Broken", "Can't be repaired: board"), (_r.Device("31002").Status, _r.Device("31002").ConditionNote));
        Assert.Equal(("Repaired", Station.NeedsNewDevice), (Repair("31001").State, Repair("31002").State)); Assert.Equal("1000002", _r.Holder("31004"));
        // Without a loaner it closes at once.
        Send("31005"); Finish("31005", "dead"); Assert.Equal(("Can't be repaired", "Broken"), (Repair("31005").State, _r.Device("31005").Status));
        // Decommissioning is its own step: from the panel, or the recycling list.
        Assert.True(_r.Station.RecycleReady(_r.Device("31005"))); Assert.Contains(_r.Desk.DeviceActions(_r.Device("31005")), x => x.Text == "Decommission...");
    }

    [Fact]
    public void Repairs_are_refused_when_they_make_no_sense()
    {
        var st = _r.Station;
        Refused("already in repair", () => st.StartRepair(_r.Device("31014"), "x"));
        Refused("Say what is wrong", () => st.StartRepair(_r.Device("31001"), "  "));
        Refused("digits only", () => st.StartRepair(_r.Device("31001"), "x", "INC-5"));
        Refused("reported lost", () => st.StartRepair(_r.Device("31010"), "x"));
        Refused("on loan to Dee", () => st.StartRepair(_r.Device("31009"), "x"));
        Refused("No student is on the repair", () => st.FinishRepair(Repair("31014").Id, "back"));
        Refused("No student is on the repair", () => st.RepairLoaner(Repair("31014").Id, "31003"));
        // Refused over its loaner: nothing at all has happened, and the form is still there with what was typed.
        foreach (var (loaner, why) in new[] { ("31001", "Scan another one"), ("31002", "is with Ben Moss"), ("31005", "marked broken"), ("31009", "on loan to"), ("nope", "not a tagged device") })
            Refused(why, () => st.StartRepair(_r.Device("31001"), "x", loaner: loaner));
        var was = _r.Everything(); _r.Do("31001", "repair"); _r.Fill(("problem", "Cracked screen"), ("loaner", "31002"));
        Assert.Contains("is with Ben Moss", _r.Desk.Ask!.Error); Assert.Equal("Cracked screen", _r.Desk.Ask.Fields![0].Value); Assert.Equal(was, _r.Everything());
        _r.Fill(("loaner", "31003")); Assert.Equal("IN REPAIR 31001", _r.Main);

        Refused("already has 31003 as a loaner", () => st.RepairLoaner(Repair("31001").Id, "31004"));
        Refused("out as the loaner for 31001", () => st.StartRepair(_r.Device("31003"), "x"));
        Finish("31001", "spare"); Refused("That repair is finished", () => st.SetRepairTicket(Repair("31001").Id, "1"));
    }

    [Fact]
    public void Its_student_has_to_be_free_to_get_it_back()
    {
        Send("31001"); _r.Mode(ScanMode.HandOut).Scan("1000001", "31004");
        Refused("has 31004. Check it in first", () => _r.Station.FinishRepair(Repair("31001").Id, "back"));
        Assert.DoesNotContain(_r.Desk.DeviceActions(_r.Device("31001")), a => a.Name == "swapback");
    }

    [Fact]
    public void A_damaged_check_in_offers_a_repair_and_keeps_whose_it_is()
    {
        using var r = new Room("""{"SerialMustContain":"CND","AskCheckInReason":true}""");
        r.Mode(ScanMode.CheckIn).Scan("31001", "1000001"); Assert.Equal(["Undo", "Send for repair...", "Broken...", "Decommission..."], r.Desk.Banner.Buttons.Select(b => b.Text));
        r.Answer("Damaged"); Assert.Equal(["Undo", "Send for repair...", "Log maintenance..."], r.Desk.Banner.Buttons.Select(b => b.Text));
        r.Press("Send for repair..."); Assert.Equal("Damaged", r.Desk.Ask!.Fields![0].Value); r.Fill();
        Assert.Contains("It is Ada Lark (1000001)'s.", r.Sub); Assert.Equal("Ada Lark (1000001)", r.Station.OpenRepair(r.Device("31001"))!.Who);
    }

    [Fact]
    public void The_third_time_this_school_year_is_pointed_out()
    {
        for (var i = 0; i < 3; i++)
        {
            Send("31003"); if (i < 2) Assert.DoesNotContain("REPEAT", _r.Sub);
            Finish("31003", "spare"); _r.Clock.Pass(86400);
        }
        _r.Mode(ScanMode.HandOut).Scan("1000006", "31003"); Assert.Contains("REPEAT REPAIRS: 31003 has been in for repair or damage 3 times this school year.", _r.Sub); Assert.Equal("warn", _r.Desk.Banner.Kind);
        // Twice on one day counts once, and last school year doesn't count.
        _r.Mode(ScanMode.HandOut).Scan("1000008", "31004"); Send("31004"); Finish("31004", "spare"); Send("31004"); Finish("31004", "spare"); Send("31004"); Assert.DoesNotContain("REPEAT", _r.Sub);
        _r.Mode(ScanMode.CheckIn).Scan("31003", "1000006"); _r.Clock.Pass(86400 * 250); _r.Mode(ScanMode.HandOut).Scan("1000006", "31003"); Assert.DoesNotContain("REPEAT", _r.Sub);
    }

    [Fact]
    public void Tickets_and_maintenance()
    {
        _r.Do("31014", "repairticket"); _r.Fill(("ticket", "#77")); Assert.Equal("77", Repair("31014").Ticket);
        _r.Do("31002", "maintenance"); _r.Fill(("type", "Cleaned"), ("note", "sticky  keys"), ("ticket", "9")); Assert.Equal("MAINTENANCE LOGGED", _r.Main);
        var m = Assert.Single(_r.Station.Maintenance(_r.Device("31002").Id)); Assert.Equal(("Cleaned", "sticky keys", "9", "sam"), (m.Type, m.Note, m.Ticket, m.Operator));
        _r.Desk.Do("m" + m.Id, "ticket"); _r.Fill(("ticket", "10")); Assert.Equal("10", _r.Station.Maintenance(_r.Device("31002").Id)[0].Ticket);
        _r.Do("31002", "maintenance"); _r.Fill(("type", "Painted")); Assert.Contains("Pick what was done", _r.Desk.Ask!.Error);
    }

    [Fact]
    public void Marked_in_repair_with_no_repair_on_record_is_listed()
    {
        _r.Sql("UPDATE repair SET closed_at = '2026-10-03T12:00:00Z', outcome = 'Repaired'"); Assert.Equal("31014", Assert.Single(_r.Station.InRepairWithoutRecord()).Asset);
        Send("31014"); Assert.Equal("IN REPAIR 31014", _r.Main); Assert.Empty(_r.Station.InRepairWithoutRecord());
    }
}
