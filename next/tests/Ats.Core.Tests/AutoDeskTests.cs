namespace Ats.Core.Tests;

/// <summary>The tech's one scan desk (ScanMode.Auto, the Desk screen layout): ATS works out the job from the scan.</summary>
public sealed class AutoDeskTests : IDisposable
{
    readonly Room _r = new();
    public AutoDeskTests() => _r.Mode(ScanMode.Auto);
    public void Dispose() => _r.Dispose();

    void Unchanged(Action act) { var was = _r.Everything(); act(); Assert.Equal(was, _r.Everything()); }

    [Fact]
    public void A_card_then_a_device_hands_it_out()
    {
        Assert.Equal("DESK", _r.Main);
        _r.Scan("1000006", "31003");
        Assert.Equal("HANDED OUT 31003", _r.Main); Assert.Equal("1000006", _r.Holder("31003")); Assert.Equal(ScanMode.Auto, _r.Desk.Mode);
    }

    [Fact]
    public void A_device_somebody_has_shows_its_details_and_check_in_is_a_button()
    {
        var who = _r.Holder("31001");
        Unchanged(() => _r.Scan("31001"));
        Assert.Equal("ASSET 31001", _r.Main); Assert.Contains("Nothing was changed", _r.Sub);
        _r.Press("Check in..."); Assert.Equal("RETURNING 31001", _r.Main);
        _r.Scan(who); Assert.Equal("", _r.Holder("31001")); Assert.Equal(ScanMode.Auto, _r.Desk.Mode); Assert.Null(_r.Desk.HeldDevice);
    }

    [Fact]
    public void Check_in_asks_why()
    {
        using var r = new Room("""{"SerialMustContain":"CND","AskCheckInReason":true}""");
        r.Mode(ScanMode.Auto); var who = r.Holder("31001");
        r.Scan("31001"); r.Press("Check in..."); r.Scan(who);
        Assert.NotNull(r.Desk.Ask); r.Answer("Not working"); Assert.Contains("Reason: Not working", r.Sub);
    }

    [Fact]
    public void An_available_device_goes_to_the_next_card()
    {
        Unchanged(() => _r.Scan("31004"));
        Assert.Equal("AVAILABLE 31004", _r.Main);
        _r.Scan("1000006"); Assert.Equal("HANDED OUT 31004", _r.Main); Assert.Equal("1000006", _r.Holder("31004"));
    }

    [Fact]
    public void Anything_else_after_an_available_device_carries_on()
    {
        Unchanged(() => _r.Scan("31004", "31003"));
        Assert.Equal("AVAILABLE 31003", _r.Main); Assert.Equal("31003", _r.Desk.HeldDevice?.Asset);
        _r.Clock.Pass(3600); _r.Scan("1000006");   // its details had closed: the card is just a card
        Assert.Equal("STUDENT: Fay Marsh", _r.Main); Assert.Equal("", _r.Holder("31003"));
    }

    [Fact]
    public void A_loaner_that_is_out_comes_back()
    {
        Assert.NotEqual("", _r.Holder("31009"));
        _r.Scan("31009"); Assert.Equal("", _r.Holder("31009"));
    }

    [Fact]
    public void A_missing_device_is_held_for_a_decision()
    {
        _r.Do("31004", "missing");
        Unchanged(() => _r.Scan("31004"));
        Assert.Equal("MISSING 31004", _r.Main); Assert.NotEqual("", _r.Device("31004").MissingSince);
        _r.Press("Keep missing, hold it aside"); Assert.Equal("HELD ASIDE", _r.Main); Assert.NotEqual("", _r.Device("31004").MissingSince);
        _r.Scan("31004"); _r.Press("Found, back in service"); Assert.Equal("", _r.Device("31004").MissingSince);
    }

    IEnumerable<string> Buttons => _r.Desk.Banner.Buttons.Select(b => b.Text);

    [Fact]
    public void A_second_card_is_refused_until_esc()
    {
        _r.Scan("1000002"); Assert.Equal("1000002", _r.Desk.HeldPerson!.Key);
        Unchanged(() => _r.Scan("1000006")); Assert.Equal("STUDENT WAITING", _r.Main); Assert.Equal("1000002", _r.Desk.HeldPerson!.Key);
        _r.Desk.Cancel(); _r.Scan("1000006", "31003"); Assert.Equal("1000006", _r.Holder("31003"));
    }

    [Fact]
    public void An_unknown_barcode_is_held_until_ats_knows_it()
    {
        _r.Scan("5CND7777Q"); Assert.Equal("UNKNOWN: HELD", _r.Main); Assert.Contains("SolarWinds", _r.Sub);
        Assert.Equal("5CND7777Q", Assert.Single(_r.Station.HeldBarcodes()).Barcode);
        _r.Scan("5CND7777Q"); Assert.Single(_r.Station.HeldBarcodes());
        _r.Press("Not a device: let it go"); Assert.Empty(_r.Station.HeldBarcodes());
        // Each step in Just done can be undone: the let-go, then the hold.
        var steps = _r.Station.AdminLog("", count: 2); Assert.All(steps, l => Assert.True(l.CanUndo));
        _r.Desk.UndoStep(steps[0].Id); Assert.Single(_r.Station.HeldBarcodes()); _r.Desk.UndoStep(steps[1].Id); Assert.Empty(_r.Station.HeldBarcodes());
        // Once ATS knows it (tagged here), the hold clears by itself.
        _r.Scan("5CND7777Q"); _r.Mode(ScanMode.Tag).Scan("31015", "5CND7777Q");
        Assert.Equal(1, _r.Station.SettleHolds()); Assert.Empty(_r.Station.HeldBarcodes());
    }

    [Fact]
    public void A_device_in_repair_shows_where_it_stands_and_is_never_handed_out()
    {
        _r.Station.StartRepair(_r.Device("31001"), "Cracked screen");
        Unchanged(() => _r.Scan("31001")); Assert.Equal("IN REPAIR 31001", _r.Main); Assert.Contains("Cracked screen", _r.Sub); Assert.Equal("Ready for pickup", Buttons.First());
        _r.Press("Ready for pickup"); Assert.Equal("READY FOR PICKUP 31001", _r.Main);
        _r.Scan("31001"); Assert.Equal("READY FOR PICKUP 31001", _r.Main); Assert.Contains("Give back to Ada Lark", Buttons);
        Unchanged(() => _r.Scan("1000002", "31001")); Assert.Equal("", _r.Holder("31001"));
    }

    [Fact]
    public void A_missing_device_can_go_to_repair()
    {
        _r.Do("31003", "missing"); _r.Desk.Cancel();
        _r.Scan("31003"); Assert.Equal(["Found, back in service", "Found, to repair", "Keep missing, hold it aside", "Cancel"], Buttons);
        _r.Press("Found, to repair"); Assert.Equal("", _r.Device("31003").MissingSince); Assert.NotNull(_r.Desk.Ask);
    }

    [Fact]
    public void Each_of_the_last_steps_can_be_undone()
    {
        _r.Scan("1000006", "31003"); var first = _r.Station.AdminLog("", count: 5).First(l => l.CanUndo);
        _r.Scan("1000002"); _r.Desk.Cancel(); _r.Desk.UndoStep(first.Id); Assert.Equal("", _r.Holder("31003"));
        Assert.False(_r.Station.AdminLog("", count: 5).First(l => l.Id == first.Id).CanUndo);
    }

    [Fact]
    public void A_broken_device_only_shows_its_details() { Unchanged(() => _r.Scan("31005")); Assert.Equal("ASSET 31005", _r.Main); }
}
