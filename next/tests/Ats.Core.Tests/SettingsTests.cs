namespace Ats.Core.Tests;

public sealed class SettingsTests : IDisposable
{
    readonly Room _r = new();
    public void Dispose() => _r.Dispose();
    void Save(params (string, string)[] v) => _r.Desk.SaveSettings(v.ToDictionary(x => x.Item1, x => x.Item2));

    [Fact]
    public void Every_setting_can_be_shown_and_saved_as_it_is()
    {
        foreach (var s in Station.SettingList) Assert.NotNull(_r.Station.Settings.Shown(s.Key));
        Save([.. Station.SettingList.Select(s => (s.Key, _r.Station.Settings.Shown(s.Key)))]); Assert.Contains("Nothing was different", _r.Sub);
    }

    [Fact]
    public void What_is_saved_is_used_and_kept()
    {
        Save(("MissingDays", "30"), ("LoanerDueTime", "9:05"), ("AskCheckInReason", "true"), ("CheckInReasons", "One\n\n Two \none"), ("MaintenanceReasonWords", "")); Assert.Equal("SETTINGS SAVED", _r.Main);
        void Check() { var s = _r.Station.Settings; Assert.Equal((30, "09:05", true), (s.MissingDays, s.Shown("LoanerDueTime"), s.AskCheckInReason)); Assert.Equal(["One", "Two"], s.CheckInReasons); Assert.Empty(s.MaintenanceReasonWords); }
        Check(); _r.Restart(); Check();
        Assert.Contains("MissingDays: 60 to 30", (string)_r.Sql("SELECT note FROM event WHERE action = 'settings'")!);
    }

    [Theory]
    [InlineData("BackupKeep", "0")] [InlineData("BackupKeep", "lots")] [InlineData("DupAlarmVolume", "101")] [InlineData("StudentHoldSeconds", "-20")] [InlineData("LoanerDueTime", "25:00")] [InlineData("CheckInReasons", " \n ")]
    [InlineData("HelpdeskTicketUrl", "https://help.example.org/")] [InlineData("HelpdeskTicketUrl", "javascript:alert({ticket})")] [InlineData("SignInAllowed", "not a domain")]
    public void One_wrong_and_none_is_saved(string key, string value)
    {
        Save(("MissingDays", "30"), (key, value)); Assert.Equal("SETTINGS NOT SAVED", _r.Main); Assert.Contains("Nothing was changed", _r.Sub); Assert.Equal(60, _r.Station.Settings.MissingDays);
    }

    [Fact]
    public void Practice_is_not_a_setting() { Assert.DoesNotContain(Station.SettingList, s => s.Key.Contains("ractice", StringComparison.Ordinal)); Save(("Practice", "false")); Assert.True(_r.Station.Settings.Practice); }

    // ------------------------------------------------------------ who is signed in

    [Fact]
    public void Once_sign_in_is_set_up_nothing_changes_without_it()
    {
        Assert.False(_r.Station.NeedsSignIn);                                                                   // practising, before it is set up
        _r.Station.SignInReady = () => true; Assert.True(_r.Station.NeedsSignIn); var was = _r.Everything(); var events = _r.Sql("SELECT count(*) FROM event");
        _r.Scan("1000006", "31003"); Assert.Equal("SIGN IN FIRST", _r.Main);
        _r.Desk.Do("d" + _r.Device("31001").Id, "checkin"); _r.Desk.Do("l0", "start"); _r.Desk.Do("u0", "start"); _r.Desk.UndoLast(); Save(("MissingDays", "30")); Assert.Null(_r.Desk.Ask);
        Assert.Throws<RefusedException>(() => _r.Station.CheckIn(_r.Device("31001")));
        Assert.Equal(was, _r.Everything()); Assert.Equal(events, _r.Sql("SELECT count(*) FROM event")); Assert.Equal(60, _r.Station.Settings.MissingDays);
        _r.Desk.SignIn("Kim@Example.org"); Assert.Equal("SIGNED IN", _r.Main); _r.Scan("1000006", "31003"); Assert.Equal("1000006", _r.Holder("31003"));
        Assert.Equal("kim@example.org", _r.Sql("SELECT operator FROM event ORDER BY seq DESC")); Assert.Equal("kim@example.org", _r.Sql("SELECT started_by FROM checkout ORDER BY id DESC"));
    }

    [Fact]
    public void Who_may_sign_in()
    {
        Save(("SignInAllowed", "example.org\nsub@other.org"));
        foreach (var no in new[] { "kim@gmail.com", "kim@notexample.org", "kim@example.org.evil.com", "x-sub@other.org" }) { _r.Desk.SignIn(no); Assert.Equal("NOT SIGNED IN", _r.Main); Assert.Equal(("", "sam"), (_r.Station.SignedIn, _r.Station.Operator)); }
        _r.Desk.SignIn("SUB@other.org"); Assert.Equal("sub@other.org", _r.Station.SignedIn);
        Save(("SignInAllowed", "example.org")); Assert.Equal("SETTINGS NOT SAVED", _r.Main);                   // that would lock out whoever is here
    }

    [Fact]
    public void They_stay_signed_in_until_they_sign_out()
    {
        _r.Desk.SignIn("kim@example.org"); _r.Restart(); Assert.Equal("kim@example.org", _r.Station.Operator);
        _r.Desk.SignOut(); Assert.Equal("sam", _r.Station.Operator); _r.Restart(); Assert.Equal("", _r.Station.SignedIn);
    }

    [Fact]
    public void Not_on_another_computer_or_for_another_user_of_it()
    {
        _r.Desk.SignIn("kim@example.org"); _r.Station.Dispose();
        using (var a = new Station(_r.Db, "other-pc", "sam", _r.Clock)) Assert.Equal("", a.SignedIn);
        using (var b = new Station(_r.Db, "test-pc", "lee", _r.Clock)) Assert.Equal(("", "lee"), (b.SignedIn, b.Operator));
        _r.Restart(); Assert.Equal("kim@example.org", _r.Station.SignedIn);
    }

    [Fact]
    public void Putting_a_backup_back_does_not_sign_in_whoever_was_there()
    {
        _r.Desk.SignIn("kim@example.org"); _r.Station.Backup(); var copy = _r.Station.Backups()[0].Name; _r.Desk.SignOut(); _r.Desk.SignIn("lee@example.org");
        _r.Clock.Pass(60); _r.Station.Restore(copy); Assert.Equal("lee@example.org", _r.Station.SignedIn); _r.Restart(); Assert.Equal("lee@example.org", _r.Station.SignedIn);
    }
}
