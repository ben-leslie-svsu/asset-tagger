namespace Ats.Core.Tests;

public sealed class CheckInTests : IDisposable
{
    readonly Room _r = new Room().Mode(ScanMode.CheckIn);
    public void Dispose() => _r.Dispose();

    void Unchanged(Action act) { var was = _r.Everything(); act(); Assert.Equal(was, _r.Everything()); }

    [Fact]
    public void Device_then_its_student()
    {
        _r.Scan("31001"); Assert.Equal("RETURNING 31001", _r.Main); Assert.DoesNotContain("Ada", _r.Sub);
        _r.Scan("ada lark"); Assert.Equal("CHECKED IN 31001", _r.Main); Assert.Contains("Verified: Ada Lark (1000001)", _r.Sub);
        Assert.Equal("Available", _r.Device("31001").Status);
    }

    [Fact]
    public void Someone_else_is_refused_and_not_told_whose_it_is() => Unchanged(() =>
    {
        _r.Scan("31001", "1000002");
        Assert.Equal("WRONG STUDENT", _r.Main); Assert.DoesNotContain("Ada", _r.Sub); Assert.NotNull(_r.Desk.HeldDevice);
        _r.Press("Cancel"); Assert.Null(_r.Desk.HeldDevice);
    });

    [Fact]
    public void An_exception_flags_it_until_it_goes_out_again()
    {
        _r.Scan("31001", "1000002"); _r.Press("Exception: check in");
        Assert.Equal("EXCEPTION 31001", _r.Main); Assert.Equal("EXCEPTION: returned by Ben Moss (1000002); checked out to Ada Lark (1000001)", _r.Device("31001").Flag);
        Assert.NotEqual("31001", _r.Station.NextFree()?.Asset);
        _r.Mode(ScanMode.HandOut).Scan("1000001", "31001"); Assert.Equal("", _r.Device("31001").Flag);
    }

    [Theory]
    [InlineData("1999999", "STUDENT NOT FOUND")] [InlineData("zed", "NO SUCH STUDENT")] [InlineData("5CND7777Q", "STUDENT NOT FOUND")]
    public void Someone_not_on_the_list_can_only_be_an_exception(string who, string says)
    {
        Unchanged(() => { _r.Scan("31001", who); Assert.Equal(says, _r.Main); });
        _r.Press("Exception: check in"); Assert.Contains($"returned by '{who}' (not on the list)", _r.Device("31001").Flag);
    }

    [Theory]
    [InlineData("1000001", "SCAN THE DEVICE FIRST")] [InlineData("31003", "NOT CHECKED OUT")] [InlineData("31005", "NOT CHECKED OUT")] [InlineData("5CND7777Q", "NOT A TAGGED DEVICE")] [InlineData("31010", "REPORTED LOST 31010")]
    public void Nothing_to_check_in(string scan, string says) => Unchanged(() => { _r.Scan(scan); Assert.Equal(says, _r.Main); });

    [Fact]
    public void Another_device_takes_its_place() { _r.Scan("31001", "31002"); Assert.Contains("31001 was not checked in.", _r.Sub); _r.Scan("1000002"); Assert.Equal("", _r.Holder("31002")); Assert.Equal("1000001", _r.Holder("31001")); }

    [Fact]
    public void An_uncollected_device_is_collected() { _r.Scan("31006"); Assert.Equal("COLLECTED 31006", _r.Main); Assert.Contains("from Cy Reed (1000003)", _r.Sub); Assert.Equal("Available", _r.Device("31006").Status); }

    [Fact]
    public void It_waits_two_minutes_for_the_student() => Unchanged(() => { _r.Scan("31001"); _r.Clock.Pass(121); _r.Scan("1000001"); Assert.Equal("CHECK-IN EXPIRED", _r.Main); });

    [Fact]
    public void Bulk_return_needs_no_student_but_refuses_todays_hand_outs()
    {
        _r.Mode(ScanMode.HandOut).Scan("1000006", "31003"); _r.Mode(ScanMode.CheckIn); _r.Desk.SetBulkReturn(true);
        _r.Scan("31001", "31006"); Assert.Equal(2, _r.Desk.BulkReturnCount); Assert.Equal("", _r.Holder("31001"));
        Unchanged(() =>
        {
            _r.Scan("31003"); Assert.Equal("HANDED OUT TODAY", _r.Main);
            _r.Scan("31001"); Assert.Equal("ALREADY IN", _r.Main); _r.Scan("31005"); Assert.Equal("NOTHING TO CHECK IN", _r.Main); _r.Scan("1000002"); Assert.Equal("SCAN THE DEVICE", _r.Main);
        });
    }

    [Fact]
    public void The_reason_is_asked_after_and_can_be_skipped()
    {
        using var r = new Room("""{"AskCheckInReason":true}""").Mode(ScanMode.CheckIn);
        r.Scan("31001", "1000001"); Assert.Equal("Why is it coming back?", r.Desk.Ask?.Title); Assert.Equal("", r.Holder("31001"));
        r.Answer("Battery or charging problem"); Assert.EndsWith("Reason: Battery or charging problem.", r.Sub);
        r.Scan("31002", "1000002"); r.Answer(null); Assert.Null(r.Desk.Ask); Assert.Equal("CHECKED IN 31002", r.Main);
        Assert.Equal(1L, r.Sql("SELECT count(*) FROM checkout WHERE return_reason IS NOT NULL"));
        // The first check-in can still be undone, reason and all.
        r.Desk.UndoLast(); r.Desk.UndoLast(); Assert.Equal("1000001", r.Holder("31001")); Assert.Equal(0L, r.Sql("SELECT count(*) FROM checkout WHERE return_reason IS NOT NULL"));
    }

    [Fact]
    public void Broken_and_back()
    {
        _r.Desk.Do(_r.Device("31003").Id, "broken"); _r.Answer("Cracked screen"); Assert.Equal("BROKEN 31003", _r.Main); Assert.Equal("Broken", _r.Device("31003").Status);
        _r.Desk.Do(_r.Device("31003").Id, "service"); _r.Answer("Repaired"); Assert.Equal("BACK IN SERVICE 31003", _r.Main);
        _r.Desk.Do(_r.Device("31010").Id, "service"); _r.Answer("Found"); Assert.Equal("RECOVERED 31010", _r.Main); Assert.Equal("Available", _r.Device("31010").Status);
        Unchanged(() =>
        {
            _r.Desk.Do(_r.Device("31001").Id, "broken"); Assert.Null(_r.Desk.Ask);                                  // a student has it
            _r.Desk.Do(_r.Device("31014").Id, "service"); Assert.Null(_r.Desk.Ask);                                // an open repair is finished instead
            Assert.Contains("open repair", Assert.Throws<RefusedException>(() => _r.Station.SetCondition(_r.Device("31014"), "InService", "")).Message);
        });
    }
}
