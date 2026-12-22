namespace Ats.Core.Tests;

public sealed class ReportTests : IDisposable
{
    readonly Room _r = new();
    public void Dispose() => _r.Dispose();
    static DateOnly Day(DateTimeOffset at) => DateOnly.FromDateTime(at.LocalDateTime);
    DateOnly Today => Day(_r.Clock.Time);
    ReportTable Get(string key, string grade = "") => _r.Station.Report(key, Today, Today, grade);
    static int Col(ReportTable t, string name) => t.Columns.ToList().FindIndex(c => c.Text == name);
    static string Of(ReportTable t, string[] row, string name) => row[Col(t, name)];

    [Fact]
    public void Every_report_has_as_many_cells_as_columns()
    {
        _r.Scan("1000006", "31003"); _r.Do("31001", "repair"); _r.Fill(("problem", "Cracked"));
        foreach (var info in Station.ReportList)
        {
            var t = _r.Station.Report(info.Key, new(2026, 8, 1), Today);
            Assert.All(t.Rows, row => Assert.Equal(t.Columns.Count, row.Length)); Assert.Equal(t.Rows.Count, t.Keys.Count);
            Assert.All(t.Rows.SelectMany(row => row), Assert.NotNull);
        }
        Assert.Throws<RefusedException>(() => Get("nothing"));
    }

    [Fact]
    public void Daily_activity_is_what_was_done_that_day()
    {
        Assert.Empty(Get("activity").Rows);
        _r.Scan("1000006", "31003"); _r.Mode(ScanMode.CheckIn).Scan("31002", "1000002"); _r.Mode(ScanMode.HandOut).Scan("1000001", "31004"); _r.Answer("yes"); _r.Answer("Sticky keys");
        _r.Do("31002", "broken"); _r.Answer("Cracked"); _r.Scan("1000008", "31008"); _r.Mode(ScanMode.CheckIn).Scan("31009");
        var t = Get("activity"); var totals = t.Totals.ToDictionary(x => x.Text, x => x.Value);
        Assert.Equal(("2", "2", "2", "1", "1"), (totals["Hand-outs"], totals["Check-ins"], totals["Loans out and back"], totals["Status changes"], totals["Swaps, counted in the check-ins"]));
        Assert.Contains(t.Rows, r => Of(t, r, "What") == "Handed out" && Of(t, r, "Asset ID") == "31003" && Of(t, r, "Who") == "Fay Marsh (1000006)");
        Assert.Contains(t.Rows, r => Of(t, r, "Detail").Contains("Sticky keys") && Of(t, r, "Asset ID") == "31001");

        // Yesterday isn't today, and undone is as if it never was.
        _r.Clock.Pass(86400); Assert.Empty(Get("activity").Rows);
        _r.Mode(ScanMode.CheckIn).Scan("31003", "1000006"); Assert.Single(Get("activity").Rows); _r.Desk.UndoLast(); Assert.Empty(Get("activity").Rows);
        _r.Do("31002", "service"); if (_r.Desk.Ask != null) _r.Answer("yes"); Assert.Single(Get("activity").Rows); _r.Desk.UndoLast(); Assert.Empty(Get("activity").Rows);
    }

    [Fact]
    public void Reasons_are_counted()
    {
        _r.Scan("1000001", "31003"); _r.Answer("yes"); _r.Answer("Damaged"); _r.Scan("1000002", "31004"); _r.Answer("yes"); _r.Answer("Damaged");
        Assert.Equal(["Damaged", "2"], Assert.Single(Get("reasons").Rows));
    }

    [Fact]
    public void Who_has_none_and_the_last_one_they_had()
    {
        var t = Get("nodevice"); var fay = t.Rows.Single(r => r[1] == "1000006");
        Assert.Equal("31003", Of(t, fay, "Last device")); Assert.Equal(["1000004", "1000006", "1000007", "1000008"], t.Rows.Select(r => r[1]).Order());
        Assert.Equal("31009", Of(t, t.Rows.Single(r => r[1] == "1000004"), "Loaner"));
        _r.Station.SetNoDevice(_r.Station.FindPerson("1000008")!.Id, "Has their own"); Assert.DoesNotContain(Get("nodevice").Rows, r => r[1] == "1000008");
    }

    [Fact]
    public void Grades_add_up()
    {
        var t = Get("grades"); Assert.Equal("8", t.Totals[0].Value); Assert.Equal("4", t.Totals[1].Value);
        var six = t.Rows.Single(r => r[0].Contains('6')); Assert.Equal(["2", "2", "0", "0", "100%"], six[1..]);
        Assert.Equal(2, Get("students", six[0]).Rows.Count);
    }

    [Fact]
    public void Inventory_counts_every_tagged_device_once()
    {
        var t = Get("inventory"); Assert.Equal(14, t.Rows.Sum(r => int.Parse(r[2])));
        Assert.Equal(14, t.Rows.Sum(r => r[3..].Sum(x => x == "" ? 0 : int.Parse(x)))); Assert.Equal(14, Get("assignments").Rows.Count);
    }

    [Fact]
    public void The_asset_system_gets_serial_and_asset_only()
    {
        _r.Mode(ScanMode.Tag).Scan("5CND2001A"); var t = Get("assetsystem");
        Assert.Equal(["SerialNumber", "AssetNumber"], t.Columns.Select(c => c.Text)); Assert.Contains(t.Rows, r => r is ["5CND2001A", "31015"]); Assert.Equal(15, t.Rows.Count);
        _r.Station.Dispose(); _r.Sql("UPDATE tag SET note = 'imported from old.csv' WHERE asset_id = '31001'"); _r.Restart(); Assert.Equal(14, Get("assetsystem").Rows.Count);
    }

    [Fact]
    public void Needs_attention_says_why()
    {
        var t = Get("attention"); var why = t.Rows.Select(r => (r[0], r[1])).ToList();
        Assert.Contains(("Missing", "31011"), why); Assert.Contains(("Not collected", "31006"), why); Assert.Contains(("Loaner overdue", "31009"), why); Assert.Contains(("Waiting on the old list", "31016"), why); Assert.Contains(("In repair 30 days or more", "31014"), why);
    }

    [Fact]
    public void Three_repairs_are_a_repeat()
    {
        for (var i = 0; i < 3; i++)
        {
            Assert.Empty(Get("repeat").Rows);
            _r.Do("31001", "repair"); _r.Fill(("problem", $"Crack {i}")); _r.Do("31001", "repairdone"); _r.Fill(("next", "back")); Assert.Equal("1000001", _r.Holder("31001"));
            _r.Clock.Pass(86400 * 2);
        }
        Assert.Contains(Get("repeat").Rows, r => r[0] == "Device" && r[1] == "31001" && r[3] == "3");
    }
}
