namespace Ats.Core.Tests;

/// <summary>Ad hoc reports: ATS's devices beside saved copies of Jamf, Google and SolarWinds, filtered and saved.</summary>
public sealed class AdhocTests : IDisposable
{
    readonly Room _r = new();
    public void Dispose() => _r.Dispose();
    static AdhocSpec Spec(string from, string[] columns, params AdhocFilter[] filters) => new(from, [.. columns], [.. filters]);
    ReportTable Run(AdhocSpec s) => _r.Station.Adhoc(s, everywhere: true);

    [Fact]
    public void Rows_are_matched_by_serial_and_SolarWinds_also_by_asset_ID()
    {
        string s1 = _r.Device("31001").Serial, s2 = _r.Device("31002").Serial;
        _r.Station.SaveGoogleCopy([new("g1", s1.ToLowerInvariant(), "31001", "Library", "Chromebook 1", "120", "ACTIVE", "/Students", "2026-12-20T15:00:00Z", "2029-06-01"), new("g2", "NOTINATS1", "", "", "", "", "ACTIVE", "/", "", "")]);
        _r.Station.SaveSolarWindsCopy([new("7", s1, "31001", "Book", "Chromebook", "Operational", "North", "2026-12-01"), new("8", "", "31002", "Other", "Chromebook", "Spare", "North", "")]);
        var t = Run(Spec("ats", ["ats.asset", "google.orgUnit", "google.in", "sw.status", "sw.serviceDate"]));
        var byAsset = t.Rows.ToDictionary(r => r[0]);
        Assert.Equal(["31001", "/Students", "Yes", "Operational", "2026-12-01"], byAsset["31001"]);
        Assert.Equal(["31002", "", "No", "Spare", ""], byAsset["31002"]);
        Assert.All(t.Rows, r => Assert.Equal(5, r.Length)); Assert.Equal(t.Rows.Count, t.Keys.Count);
        Assert.Contains(("Google copy read", Words.LocalTime("2026-12-21T17:00:00Z")), t.Totals);
        Assert.Contains(t.Totals, x => x.Text == "SolarWinds copy read");
        Assert.DoesNotContain(t.Totals, x => x.Text == "Jamf copy read");

        // Starting from Google: one ATS hasn't is there too, with nothing to open.
        var g = Run(Spec("google", ["google.serial", "ats.asset", "ats.in"]));
        Assert.Equal(2, g.Rows.Count);
        Assert.Contains(g.Rows, r => r[0] == "NOTINATS1" && r[1] == "" && r[2] == "No");
        Assert.Equal("", g.Keys[g.Rows.ToList().FindIndex(r => r[0] == "NOTINATS1")]);
        Assert.StartsWith("d", g.Keys[g.Rows.ToList().FindIndex(r => r[1] == "31001")]);
        _ = s2;
    }

    [Fact]
    public void Filters_compare_text_numbers_and_dates()
    {
        _r.Station.SaveSolarWindsCopy([new("1", "", "31001", "", "", "Operational", "", "2025-01-15"), new("2", "", "31002", "", "", "Spare", "", "2026-12-10"), new("3", "", "31003", "", "", "Operational", "", "")]);
        int N(params AdhocFilter[] f) => Run(Spec("solarwinds", ["sw.asset"], f)).Rows.Count;
        Assert.Equal(3, N());
        Assert.Equal(2, N(new AdhocFilter("sw.status", "is", "operational")));
        Assert.Equal(1, N(new AdhocFilter("sw.status", "isnt", "Operational")));
        Assert.Equal(2, N(new AdhocFilter("sw.status", "has", "erat")));
        Assert.Equal(1, N(new AdhocFilter("sw.serviceDate", "empty", "")));
        Assert.Equal(2, N(new AdhocFilter("sw.serviceDate", "filled", "")));
        Assert.Equal(1, N(new AdhocFilter("sw.serviceDate", "before", "2026-01-01")));
        Assert.Equal(1, N(new AdhocFilter("sw.serviceDate", "after", "2026-01-01")));
        // Older than a year: the one from 2025; within 30 days: the one from this month. Empty dates are neither.
        Assert.Equal(1, N(new AdhocFilter("sw.serviceDate", "older", "365")));
        Assert.Equal(1, N(new AdhocFilter("sw.serviceDate", "newer", "30")));
        Assert.Equal(1, N(new AdhocFilter("sw.status", "is", "Operational"), new AdhocFilter("sw.serviceDate", "filled", "")));
        _r.Scan("1000006", "31003");
        Assert.Single(Run(Spec("ats", ["ats.asset"], new AdhocFilter("ats.holderId", "is", "1000006"))).Rows);
        Assert.Contains(Run(Spec("ats", ["ats.asset", "ats.grade", "ats.repairs"], new AdhocFilter("ats.asset", "is", "31003"))).Rows, r => r[2] == "0");
    }

    [Fact]
    public void A_spec_must_make_sense_and_saved_ones_come_back()
    {
        Assert.Throws<RefusedException>(() => Run(Spec("nowhere", ["ats.asset"])));
        Assert.Throws<RefusedException>(() => Run(Spec("ats", ["nothing.here"])));
        // Unknown filters are dropped, not run.
        Assert.Equal(Run(Spec("ats", ["ats.asset"])).Rows.Count, Run(Spec("ats", ["ats.asset"], new AdhocFilter("ats.asset", "sounds like", "x"))).Rows.Count);

        Assert.Throws<RefusedException>(() => _r.Station.SaveReport(" ", Spec("ats", ["ats.asset"])));
        var a = _r.Station.SaveReport("Old service dates", Spec("solarwinds", ["sw.asset", "sw.serviceDate"], new AdhocFilter("sw.serviceDate", "older", "365")));
        var b = _r.Station.SaveReport("old SERVICE dates", Spec("solarwinds", ["sw.asset"]));
        Assert.Equal(a.Id, b.Id);
        var saved = Assert.Single(_r.Station.SavedReports());
        Assert.Equal(["sw.asset"], saved.Spec.Columns); Assert.Empty(saved.Spec.Filters);
        _r.Station.DeleteSavedReport(saved.Id);
        Assert.Empty(_r.Station.SavedReports());
    }

    [Fact]
    public void Refreshing_a_copy_replaces_it_and_changes_no_records()
    {
        var before = _r.Everything();
        _r.Station.SaveGoogleCopy([new("g1", "A1", "", "", "", "", "", "", "", ""), new("g1b", "a1", "", "", "", "", "", "", "", "")]);
        Assert.Single(Run(Spec("google", ["google.serial"])).Rows);
        _r.Station.SaveGoogleCopy([]);
        Assert.Empty(Run(Spec("google", ["google.serial"])).Rows);
        Assert.Equal(before, _r.Everything());
        Assert.Equal("", _r.Station.CopiesAt()["jamf"]);
    }
}
