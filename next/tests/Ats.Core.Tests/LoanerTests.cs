namespace Ats.Core.Tests;

public sealed class LoanerTests : IDisposable
{
    readonly Room _r = new();
    public void Dispose() => _r.Dispose();
    void Refused(string why, Action act) { var was = _r.Everything(); Assert.Contains(why, Assert.Throws<RefusedException>(act).Message); Assert.Equal(was, _r.Everything()); }

    [Fact]
    public void Into_the_pool_and_out()
    {
        _r.Do("31003", "loaner"); Assert.Equal("LOANER 31003", _r.Main); Assert.Equal("Loaner", _r.Device("31003").Status);
        _r.Scan("1000001", "31003"); Assert.Equal("LOANED 31003", _r.Main); Assert.Equal("1000001", _r.Holder("31001"));
        Refused("on loan to Ada", () => _r.Station.RemoveLoaner(_r.Device("31003")));
        _r.Mode(ScanMode.CheckIn).Scan("31003"); _r.Do("31003", "notloaner"); Assert.Equal("Available", _r.Device("31003").Status);
        foreach (var (asset, why) in new[] { ("31008", "already a loaner"), ("31001", "is with Ada"), ("31013", "Take it out of the cart first"), ("31005", "Broken") }) Refused(why, () => _r.Station.AddLoaner(_r.Device(asset)));
        Refused("is not a loaner", () => _r.Station.RemoveLoaner(_r.Device("31004")));
    }

    [Fact]
    public void Due_dates()
    {
        _r.Desk.SetLoansDue(true); _r.Scan("1000001", "31008"); var due = Words.Parse(_r.Device("31008").Holder!.Due!)!.Value.LocalDateTime;
        Assert.Equal(new TimeSpan(15, 30, 0), due.TimeOfDay); Assert.Equal(_r.Station.DefaultDue(), due); Assert.True(due > _r.Clock.Time);
        _r.Do("31008", "due"); _r.Fill(("due", "2027-01-08T09:00")); Assert.Equal(new DateTime(2027, 1, 8, 9, 0, 0), Words.Parse(_r.Device("31008").Holder!.Due!)!.Value.LocalDateTime);
        _r.Do("31008", "due"); _r.Fill(("due", "2026-01-08T09:00")); Assert.Contains("already passed", _r.Desk.Ask!.Error); _r.Fill(("due", "")); Assert.Null(_r.Device("31008").Holder!.Due);
    }

    [Fact]
    public void Past_the_time_its_the_next_weekday()
    {
        _r.Clock.Time = new DateTimeOffset(DateTime.SpecifyKind(new DateTime(2026, 12, 18, 16, 0, 0), DateTimeKind.Local));   // a Friday
        Assert.Equal(new DateTime(2026, 12, 21, 15, 30, 0), _r.Station.DefaultDue());
    }

    [Fact]
    public void The_late_ones_come_first()
    {
        _r.Scan("1000001", "31008"); _r.Do("31003", "loaner"); Assert.Equal([("31009", "Overdue"), ("31008", "On loan"), ("31003", "In")], _r.Station.Loaners().Select(d => (d.Asset, _r.Station.LoanerState(d))));
        Assert.Equal((1L, 1L), _r.Station.Waiting());
    }
}
