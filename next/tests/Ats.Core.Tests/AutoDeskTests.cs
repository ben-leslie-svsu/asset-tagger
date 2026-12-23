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
        _r.Press("Hold it aside"); Assert.Equal("HELD ASIDE", _r.Main); Assert.NotEqual("", _r.Device("31004").MissingSince);
        _r.Scan("31004"); _r.Press("Found"); Assert.Equal("", _r.Device("31004").MissingSince);
    }

    [Fact]
    public void A_broken_device_only_shows_its_details() { Unchanged(() => _r.Scan("31005")); Assert.Equal("ASSET 31005", _r.Main); }
}
