namespace Ats.Core.Tests;

public sealed class AuditTests : IDisposable
{
    readonly Room _r = new();
    public void Dispose() => _r.Dispose();
    long Id => _r.Desk.AuditId!.Value;
    List<AuditRow> Rows => _r.Station.AuditRows(Id);
    void Start(string kind = "", string values = "", string name = "Room 12")
    {
        _r.Desk.OpenAudit(null); _r.Desk.Do("u0", "start"); _r.Fill(("kind", kind), ("values", values), ("name", name));
    }
    /// <summary>What is known of the devices, without where they were seen.</summary>
    string Devices() => string.Join('\n', _r.Everything().Split('\n').Where(l => !l.StartsWith("scan_list", StringComparison.Ordinal) && !l.StartsWith("maintenance|", StringComparison.Ordinal)));

    [Fact]
    public void It_changes_nothing_but_says_they_were_seen()
    {
        Start(); var was = Devices(); var all = _r.Everything(); _r.Scan("31001");
        Assert.Equal("31001 IS FINE", _r.Main); Assert.Contains("With Ada Lark", _r.Sub); Assert.Equal(was, Devices());
        var row = Assert.Single(Rows); Assert.Equal(("31001", "1000001", "Handed out", "sam"), (row.Asset, row.StudentId, row.AtStation, row.By)); Assert.Empty(row.Flags);
        Assert.Equal("Room 12", _r.Sql("SELECT note FROM maintenance WHERE type = 'Audited' ORDER BY id DESC"));
        _r.Desk.UndoLast(); Assert.Equal(all, _r.Everything()); Assert.Empty(Rows);
    }

    [Theory] [InlineData("31010", "REPORTED")] [InlineData("31011", "Was marked missing")] [InlineData("31006", "Marked not returned")] [InlineData("31014", "Marked")] [InlineData("ZZ99999", "Not tagged here")]
    public void What_does_not_add_up_is_flagged(string scan, string flag)
    {
        Start(); var was = Devices(); _r.Scan(scan); Assert.Equal("warn", _r.Desk.Banner.Kind);
        Assert.Contains(Rows.Single().Flags, f => f.Contains(flag, StringComparison.OrdinalIgnoreCase)); Assert.Equal(was, Devices());      // a missing one isn't marked found by itself
    }

    [Fact]
    public void An_iPad_gets_Jamfs_warnings_from_the_saved_copy()
    {
        _r.Sql("UPDATE device SET type = 'iPad' WHERE id = ?1 RETURNING 1", _r.Device("31001").Id);
        var seen = _r.Station.Now.UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ssZ");
        _r.Station.SaveJamfCopy([new("mobiledevices", "1", "5CND1001X", "", "31099", "", "", false, true, seen, "", "", "")]);
        Start(); _r.Scan("31001");
        Assert.Equal("CHECK 31001", _r.Main);
        Assert.Contains(Rows.Single().Flags, f => f.StartsWith("Jamf: Not managed", StringComparison.Ordinal));
        Assert.Contains(Rows.Single().Flags, f => f.StartsWith("Jamf: Jamf has asset tag 31099", StringComparison.Ordinal));
        _r.Scan("31002"); Assert.Equal("31002 IS FINE", _r.Main);   // a Chromebook: nothing from Jamf
    }

    [Fact]
    public void Twice_is_once()
    {
        Start(); _r.Scan("31001", "ZZ99999"); var was = _r.Everything(); _r.Scan("5CND1001X"); Assert.Equal("ALREADY SCANNED", _r.Main); _r.Scan("zz99999"); Assert.Equal("ALREADY SCANNED", _r.Main); Assert.Equal(was, _r.Everything());
    }

    [Fact]
    public void Expected_devices_that_were_not_scanned_are_missing()
    {
        Start("Grade", "Grade:6"); Assert.Equal(["31002", "31007"], _r.Station.AuditMissing(_r.Station.GetList("audit", Id)).Select(e => e.AssetId).Order());   // not the one that was never collected
        _r.Scan("5CND1002X"); Assert.Equal("ok", _r.Desk.Banner.Kind); Assert.Equal(["31007"], _r.Station.AuditMissing(_r.Station.GetList("audit", Id)).Select(e => e.AssetId));
        _r.Scan("31001"); Assert.Contains("Not expected in this audit", _r.Sub);
        _r.Desk.Do($"u{Id}", "expect"); _r.Fill(("kind", "")); Assert.Empty(_r.Station.AuditMissing(_r.Station.GetList("audit", Id))); Assert.Equal(2, Rows.Count);
    }

    [Fact]
    public void A_label_on_the_wrong_device()
    {
        Start(); _r.Desk.SetCheckLabels(true);
        _r.Scan("31001"); Assert.Equal("31001", _r.Desk.Label!.Asset); Assert.Empty(Rows);
        _r.Scan("31001"); Assert.Equal("THAT IS AN ASSET TAG", _r.Main); Assert.NotNull(_r.Desk.Label);
        _r.Scan("PN12345"); Assert.Equal("NOT A SERIAL IN THE RECORDS", _r.Main); Assert.Empty(Rows);
        _r.Scan("5CND1001X"); Assert.Equal("ok", _r.Desk.Banner.Kind); Assert.Equal("OK", Rows.Single().LabelCheck); Assert.Null(_r.Desk.Label);
        _r.Scan("31002", "5CND1003X"); Assert.Equal("WRONG LABEL 31002", _r.Main); var row = Rows.First(); Assert.Equal(("31003", "WRONG (31002)"), (row.Asset, row.LabelCheck)); Assert.StartsWith("Wrong label: 31002 belongs to serial 5CND1002X", row.Flags[0]);
        _r.Scan("31004"); _r.Desk.Cancel(); Assert.Null(_r.Desk.Label); _r.Scan("ZZ99999"); Assert.Equal("NO LABEL TO CHECK", _r.Main); Assert.Equal(2, Rows.Count);
    }

    [Fact]
    public void A_card_is_not_a_device()
    {
        Start(); var was = _r.Everything(); _r.Scan("1000001"); Assert.Equal("STUDENT CARD", _r.Main); _r.Scan("1999999"); Assert.Equal("UNKNOWN STUDENT", _r.Main); Assert.Equal(was, _r.Everything());
    }

    [Fact]
    public void Two_audits_compared()
    {
        Start(name: "One"); var one = Id; _r.Scan("31001", "31002", "31003"); _r.Clock.Pass(60);
        _r.Station.CheckIn(_r.Device("31002")); Start(name: "Two"); _r.Scan("31001", "31002", "31004");
        var t = _r.Station.Report("compare", default, default, "", one, Id);
        Assert.Equal([("Not found the second time", "31003"), ("New the second time", "31004"), ("Changed", "31002")], t.Rows.Select(r => (r[0], r[1]))); Assert.Contains("Ben Moss", t.Rows[2][3]);
        Assert.Equal("1", t.Totals.Single(x => x.Text == "The same").Value);
        Assert.Empty(_r.Station.Report("compare", default, default, "", one, one).Rows);
    }

    /// <summary>One made by the station (24-Audit.ps1), with what Google said of each device then.</summary>
    [Fact]
    public void An_audit_from_the_station_opens_and_goes_on()
    {
        using var r = new Room(more: ("audits/audit-20260901-101500.csv", """
            ScannedUtc,Operator,AssetID,Serial,StudentID,AtStation,GoogleStatus,Model,OsVersion,LastUsed,LastUser,LastSync,OU,Flags,LabelCheck
            2026-09-01T14:15:00Z,sam,31001,5CND1001X,1000001,Handed out,ACTIVE,HP 11,128,,,,/North,,OK
            2026-09-01T14:15:09Z,sam,,5CDOTHER9,,Not tagged here,NOT FOUND,,,,,,,Not tagged here; Not in Google,
            2026-09-01T14:16:00Z,sam,31001,5CND1001X,1000001,Handed out,ACTIVE,HP 11,128,,,,/North,No sync for 30 days,OK
            """));
        var a = Assert.Single(r.Station.ScanLists("audit")); Assert.Equal(new DateTime(2026, 9, 1, 10, 15, 0, DateTimeKind.Local), DateTimeOffset.Parse(a.Info.Started, System.Globalization.CultureInfo.InvariantCulture).LocalDateTime); Assert.StartsWith("Audit ", Station.AuditTitle(a));
        var rows = r.Station.AuditRows(a.Id); Assert.Equal(["31001", ""], rows.Select(x => x.Asset)); Assert.Equal(["No sync for 30 days"], rows[0].Flags); Assert.Equal(["Not tagged here", "Not in Google"], rows[1].Flags); Assert.Equal("Ada Lark", rows[0].Who);
        r.Desk.OpenAudit(a.Id); r.Scan("31001"); Assert.Equal("ALREADY SCANNED", r.Main); r.Scan("31002"); Assert.Equal(3, r.Station.AuditRows(a.Id).Count);
    }

    [Fact]
    public void Nobody_has_seen_these_in_a_while()
    {
        IEnumerable<string> Unseen() => _r.Station.Report("unseen", default, default).Rows.Select(r => r[0]);
        Assert.Contains("31001", Unseen()); Assert.DoesNotContain("31010", Unseen());                         // stolen is not missing
        Start(); _r.Scan("31001"); Assert.DoesNotContain("31001", Unseen());
        var c1 = _r.Station.FindCart("C1")!; Assert.Contains("31013", Unseen()); Assert.Equal("Due", _r.Station.Report("schedule", default, default).Rows[0][0]);
        _r.Station.SaveCartCount(_r.Station.CompareCart(c1.Id, [_r.Device("31013").Id], [])); Assert.DoesNotContain("31013", Unseen()); Assert.Equal("OK", _r.Station.Report("schedule", default, default).Rows[0][0]);
        _r.Clock.Pass(91 * 86400); Assert.Contains("31013", Unseen()); Assert.Equal("Due", _r.Station.Report("schedule", default, default).Rows[0][0]);
    }
}
