using System.Text;
using Ats.Data;

namespace Ats.Core.Tests;

public sealed class DeviceImportTests : IDisposable
{
    readonly Room _r = new();
    public void Dispose() => _r.Dispose();
    static TableFile Csv(params string[] lines) => TableFile.Read("old.csv", Encoding.UTF8.GetBytes(string.Join("\r\n", lines)));
    const string Head = "Asset Tag,Serial Number,Assigned To";
    ListPlan Plan(params string[] rows) => Of(Csv([Head, .. rows]));
    ListPlan Of(TableFile f, params (string Name, string Value)[] more) { var c = Station.GuessColumns("devices", f); foreach (var (n, v) in more) c[n] = v; return _r.Station.PlanList("devices", f, c, false); }
    static IEnumerable<string> Lines(ListPlan p) => p.Details!.SelectMany(d => d.Lines);
    void Import(params string[] rows) { var p = Plan(rows); _r.Desk.Import(p, p.Text); }
    string Open(string asset) => _r.Station.Find(asset).Device?.FollowUp ?? "-";

    [Fact]
    public void Columns_are_guessed()
    {
        var g = Station.GuessColumns("devices", Csv("Device ID,Serial Number,Annotated Asset ID,Annotated User,Most Recent User", "1,2,3,4,5")); Assert.Equal(("Annotated Asset ID", "Serial Number", "Annotated User"), (g["asset"], g["serial"], g["student"]));   // Google Admin's export
        g = Station.GuessColumns("devices", Csv("Our asset no.,Device serial #,Student (2026)", "1,2,3")); Assert.Equal(("Our asset no.", "Device serial #", "Student (2026)"), (g["asset"], g["serial"], g["student"]));
        Assert.Contains("or both", Assert.Throws<RefusedException>(() => Of(Csv("A,B", "1,2"))).Message); Assert.Contains("same column", Assert.Throws<RefusedException>(() => Of(Csv("Tag,B", "1,2"), ("serial", "Tag"))).Message);
    }

    [Fact]
    public void Each_kind_of_row()
    {
        var was = _r.Everything(); var p = Plan("OLD-1,5CND3001A,1000006", "OLD-2,5CND3002A,", ",5CND3003A,1000008", "OLD-4,,", "31001,5CND1001X,1000001", ",,1000006");
        Assert.Equal("4 devices from 6 rows: 2 tagged, 1 handed out, 2 waiting for a scan. 0 left out.", p.Text); Assert.Equal(4, p.Count); Assert.Contains(p.Notes, n => n.Contains("1 row is in the records already")); Assert.Contains(p.Notes, n => n.Contains("nothing to bring in: row 7"));
        Assert.Equal(was, _r.Everything()); Assert.Empty(_r.Station.Backups());
        _r.Desk.Import(p, p.Text); Assert.Equal("EXISTING DEVICES IMPORTED", _r.Main); Assert.Single(_r.Station.Backups());
        var d = _r.Device("OLD-1"); Assert.Equal(("5CND3001A", "1000006", false, "Chromebook"), (d.Serial, d.Holder!.PersonKey, d.LabelNeeded, d.Type)); Assert.Equal("Available", _r.Device("OLD-2").Status);
        Assert.NotNull(_r.Station.OldBySerial("5CND3003A")); Assert.NotNull(_r.Station.OldByAsset("OLD-4")); Assert.Equal("31015", _r.Station.NextId().Next);
        // The ones that wait are settled by a scan, and go to who the list said.
        _r.Mode(ScanMode.Tag).Scan("5CND3003A"); Assert.Equal("ON THE OLD LIST", _r.Main); Assert.Contains("Gus O'Dell", _r.Sub); _r.Scan("5CND3003A"); Assert.Equal("1000008", _r.Holder("31015"));
        _r.Scan("OLD-4", "5CND3004A"); Assert.Equal("5CND3004A", _r.Device("OLD-4").Serial);
        // The same file again finds nothing new.
        Assert.Equal(0, Plan("OLD-1,5CND3001A,1000006", "OLD-2,5CND3002A,", ",5CND3003A,1000008", "OLD-4,,").Count);
    }

    [Theory]
    [InlineData("1000006")] [InlineData("1000006@students.example.org")] [InlineData("Fay Marsh")] [InlineData("Marsh, Fay")] [InlineData("marsh  FAY")] [InlineData("fay.marsh@example.org")] [InlineData("Fay Marsh (1000006)")]
    public void Who_has_it(string text) { Import($"OLD-1,5CND3001A,\"{text}\""); Assert.Equal("1000006", _r.Holder("OLD-1")); }

    [Fact]
    public void Staff_can_have_several()
    {
        Import("OLD-1,5CND3001A,pat@example.org", "OLD-2,5CND3002A,Pat Quill"); Assert.Equal(["pat@example.org", "pat@example.org"], new[] { "OLD-1", "OLD-2" }.Select(_r.Holder));
    }

    [Fact]
    public void Brought_in_but_not_handed_out()
    {
        var p = Plan("OLD-1,5CND3001A,Nobody Here", "OLD-2,5CND3002A,1000001", "OLD-3,5CND3003A,1000006", "OLD-4,5CND3004A,1000006", ",5CND3005A,Zed"); Assert.True(p.Warn);
        Assert.Equal(["Row 2: OLD-1: 'Nobody Here' is not on the student or staff list", "Row 6: 5CND3005A: 'Zed' is not on the student or staff list", "Row 3: OLD-2: Ada Lark (1000001) already has 31001 (one device per student)", "Row 5: OLD-4: Fay Marsh (1000006) already has OLD-3 (one device per student)"], Lines(p));
        _r.Desk.Import(p, p.Text); Assert.Contains("3 listed as Check import", _r.Sub); Assert.Equal(["", "", "1000006", ""], new[] { "OLD-1", "OLD-2", "OLD-3", "OLD-4" }.Select(_r.Holder)); Assert.Equal("Check import", _r.Device("OLD-1").Status);
        // Never offered as the next one to hand out, until somebody has sorted it.
        _r.Sql("UPDATE device SET condition = 'Broken' WHERE serial LIKE '5CND10%'"); Assert.Null(_r.Station.NextFree());
        _r.Mode(ScanMode.HandOut).Scan("1000007", "OLD-1"); Assert.Equal("1000007", _r.Holder("OLD-1")); Assert.Equal("", Open("OLD-1"));
    }

    [Fact]
    public void Two_people_with_one_name_are_not_guessed_between()
    {
        _r.Sql("INSERT INTO person(kind, external_id, name, active) VALUES('student', '1000020', 'Fay Marsh', 1)"); _r.Restart();
        Assert.Equal(["Row 2: OLD-1: 'Fay Marsh' fits 2 people"], Lines(Plan("OLD-1,5CND3001A,Fay Marsh")));
    }

    [Theory]
    [InlineData("31002,5CND1001X,", "serial 5CND1001X is already tagged here as 31001, not 31002")] [InlineData("31001,5CND3001A,", "asset ID 31001 is already on serial 5CND1001X here, not 5CND3001A")] [InlineData("31015,5CND3001A,", "kept for new devices")]
    [InlineData("OLD-1,31002,", "the serial '31002' is one of this station's asset IDs")] [InlineData("OLD-1,AB,", "does not look like a serial number")] [InlineData("1000001,5CND3001A,", "is a student's ID")]
    public void Rows_that_are_left_out(string row, string why)
    {
        var was = _r.Everything(); var p = Plan(row); Assert.Contains(why, Assert.Single(Lines(p))); Assert.StartsWith("Row 2: ", Lines(p).First()); Assert.Equal(0, p.Count); _r.Desk.Import(p, p.Text); Assert.Equal("NOT IMPORTED", _r.Main); Assert.Equal(was, _r.Everything());
    }

    [Fact]
    public void One_reported_lost_here_is_left_out()
    {
        _r.Sql("UPDATE tag SET ended_at = '2026-12-01T00:00:00Z' WHERE asset_id = '31010'"); Assert.Contains("was reported lost here", Assert.Single(Lines(Plan("OLD-1,5CND1010X,"))));
    }

    [Fact]
    public void The_same_device_twice()
    {
        var p = Plan("OLD-1,5CND3001A,", "OLD-1,5CND3001A,1000006", "OLD-2,5CND3002A,", "OLD-3,5CND3002A,", "OLD-4,5CND3004A,1000007", "OLD-4,5CND3004A,1000008", "OLD-5,,", "OLD-5,5CND3005A,");
        Assert.Equal<string>(["Row 3: serial 5CND3001A is listed again: row 2 is used", "Row 4: serial 5CND3002A is on rows 4, 5 with different asset IDs (OLD-2, OLD-3): fix the sheet", "Row 5: serial 5CND3002A is on rows 4, 5 with different asset IDs (OLD-2, OLD-3): fix the sheet",
            "Row 7: serial 5CND3004A is listed again: row 6 is used", "Row 8: asset ID OLD-5 is listed again: row 9 is used", "Row 6: OLD-4: listed for 2 people on rows 6, 7 (1000007; 1000008)"], Lines(p));
        _r.Desk.Import(p, p.Text); Assert.Equal("1000006", _r.Holder("OLD-1")); Assert.Equal("", _r.Holder("OLD-4")); Assert.Equal("5CND3005A", _r.Device("OLD-5").Serial); Assert.Null(_r.Station.Find("OLD-2").Device);
    }

    [Fact]
    public void Rows_are_numbered_as_in_the_sheet() =>
        Assert.StartsWith("Row 6: ", Assert.Single(Lines(Of(TableFile.Read("x.csv", Encoding.UTF8.GetBytes("Asset ID,Serial,Note\n,,\nOLD-1,5CND3001A,\"two\nlines\"\n\n,,\nOLD-2,AB,\n"))))));

    [Fact]
    public void Type_and_school()
    {
        var f = Csv("Asset ID,Serial,Device type,School", "OLD-1,5CND3001A,ipad,north school", "OLD-2,5CND3002A,Toaster,West"); var p = Of(f); Assert.True(p.Warn); Assert.Contains(p.Notes, n => n.Contains("Toaster")); Assert.Contains(p.Notes, n => n.Contains("West"));
        p.Apply(); Assert.Equal(("iPad", "North School"), (_r.Device("OLD-1").Type, _r.Device("OLD-1").Building)); Assert.Equal(("Chromebook", ""), (_r.Device("OLD-2").Type, _r.Device("OLD-2").Building));
        Of(Csv("Asset ID,Serial", "OLD-3,5CND3003A"), ("each", "Mac")).Apply(); Assert.Equal("Mac", _r.Device("OLD-3").Type);
    }

    [Fact]
    public void Halves_that_were_waiting_are_done()
    {
        Import("31016,5CND9999X,"); Assert.Equal("5CND9999X", _r.Device("31016").Serial); Assert.Empty(_r.Station.OldList());
    }

    [Fact]
    public void A_known_device_keeps_what_is_known()
    {
        _r.Do("31005", "untag"); _r.Answer("x"); Import("OLD-1,5CND1005X,1000006"); var d = _r.Device("OLD-1"); Assert.Equal(("Broken", null), (d.Condition, d.Holder)); Assert.Contains("Tagged 31005", _r.Station.Timeline(d.Id).Select(t => t.Text));
    }

    [Fact]
    public void An_import_can_be_taken_back()
    {
        var was = _r.Everything(); Import("OLD-1,5CND3001A,1000006", "OLD-2,5CND3002A,Nobody", ",5CND3003A,", "OLD-4,,"); Assert.Equal(4, Convert.ToInt32(_r.Sql("SELECT count(*) FROM import_followup")) + 1);
        _r.Desk.Do("i0", "undo"); Assert.Contains("old.csv, imported", _r.Desk.Ask!.Text); Assert.Contains("2 devices it tagged", _r.Desk.Ask.Text); Assert.Contains("2 entries", _r.Desk.Ask.Text); _r.Answer("yes");
        Assert.Equal("IMPORT UNDONE", _r.Main); Assert.Equal(was, _r.Everything()); Assert.Equal(0L, _r.Sql("SELECT count(*) FROM import_followup")); Assert.Equal(2, _r.Station.Backups().Count);
        _r.Desk.Do("i0", "undo"); Assert.Equal("NOTHING TO UNDO", _r.Main);
        // Put right in the sheet, it comes in again.
        _r.Clock.Pass(60); Import("OLD-9,5CND3001A,1000007"); Assert.Equal("1000007", _r.Holder("OLD-9"));
    }

    [Fact]
    public void What_was_done_since_is_not_lost()
    {
        Import("OLD-1,5CND3001A,1000006", "OLD-2,5CND3002A,", "OLD-3,5CND3003A,", "OLD-4,5CND3004A,", "OLD-5,5CND3005A,1000008", "OLD-6,5CND3006A,", ",5CND3007A,"); _r.Clock.Pass(60);
        _r.Mode(ScanMode.CheckIn).Scan("OLD-1", "1000006"); _r.Mode(ScanMode.HandOut).Scan("1000007", "OLD-2"); _r.Do("OLD-3", "broken"); _r.Answer("x"); _r.Mode(ScanMode.Tag).Scan("5CND3007A", "5CND3007A"); _r.Do("OLD-6", "untag"); _r.Answer("x");
        _r.Desk.Do("i0", "undo"); Assert.Contains("4 devices stay as they are", _r.Desk.Ask!.Text); Assert.Contains("OLD-1: checked in since", _r.Desk.Ask.Text); Assert.Contains("OLD-2: handed out since", _r.Desk.Ask.Text); _r.Answer("yes");
        Assert.Equal("1000007", _r.Holder("OLD-2")); Assert.Equal("Broken", _r.Device("OLD-3").Condition); Assert.NotNull(_r.Station.Find("OLD-1").Device); Assert.Null(_r.Station.Find("OLD-4").Device); Assert.Null(_r.Station.Find("OLD-5").Device); Assert.Equal("5CND3007A", _r.Device("31015").Serial);
        Assert.Equal("", _r.Station.LastHolderText(_r.Station.GetDevice((long)_r.Sql("SELECT id FROM device WHERE serial = '5CND3005A'")!)));
    }

    [Fact]
    public void One_marked_missing_since_is_not_lost()
    {
        Import("OLD-1,5CND3001A,", "OLD-2,5CND3002A,"); _r.Clock.Pass(60); _r.Do("OLD-1", "missing");
        _r.Desk.Do("i0", "undo"); Assert.Contains("OLD-1: marked missing since", _r.Desk.Ask!.Text); _r.Answer("yes"); Assert.NotEqual("", _r.Device("OLD-1").MissingSince); Assert.Null(_r.Station.Find("OLD-2").Device);
    }

    [Fact]
    public void A_better_list_settles_what_the_first_left_open()
    {
        Import(",5CND3001A,Nobody Known", "OLD-2,,Nobody Known"); _r.Clock.Pass(60); Import("OLD-1,5CND3001A,", "OLD-2,5CND3002A,");
        Assert.Equal(("", ""), (Open("OLD-1"), Open("OLD-2"))); Assert.Null(_r.Station.OldBySerial("5CND3001A")); Assert.Null(_r.Station.OldByAsset("OLD-2")); Assert.Equal(0L, _r.Sql("SELECT count(*) FROM import_followup"));
    }

    /// <summary>Whether what is open is known by its asset ID or by its serial.</summary>
    [Fact]
    public void One_whose_owner_has_to_be_found_is_never_next()
    {
        foreach (var d in _r.Station.TaggedDevices().Where(d => d.Status == "Available")) { _r.Do(d.Asset, "broken"); _r.Answer("x"); };
        Import("OLD-1,,Nobody Known", ",5CND3002A,Nobody Known"); _r.Mode(ScanMode.Tag).Scan("OLD-1", "5CND3001A"); _r.Scan("5CND3002A", "5CND3002A"); _r.Clock.Pass(300);
        var open = _r.Station.TaggedDevices().Where(d => d.Serial is "5CND3001A" or "5CND3002A").ToList(); Assert.Equal(2, open.Count); Assert.All(open, d => Assert.Equal("Check import", d.Status));
        Assert.Null(_r.Station.NextFree());
    }

    [Fact]
    public void An_import_made_in_the_old_station_can_be_taken_back_too()
    {
        using var r = new Room(more: [("imports.csv", "ImportId,Action,TimestampUtc,Operator,Source,Tagged,HandedOut,Waiting,Notes\r\n20260901-120000,Imported,2026-09-01T12:00:00Z,kim,old.csv,0,0,1,\r\n"),
            ("import-followups.csv", "ImportId,Row,AssetID,Serial,StudentText,Kind,NeedsHandOut,Problem,Source,TimestampUtc\r\n20260901-120000,2,31016,,,link,no,no serial,old.csv,2026-09-01T12:00:00Z\r\n")]);
        r.Desk.Do("i0", "undo"); Assert.Contains("by kim", r.Desk.Ask!.Text); r.Answer("yes"); Assert.Equal("IMPORT UNDONE", r.Main); Assert.Null(r.Station.OldByAsset("31016")); Assert.NotNull(r.Station.OldBySerial("5CND9999X"));
    }

    // ------------------------------------------------------------ by hand

    void Add(params (string, string)[] values) { _r.Desk.Do("i0", "add"); _r.Fill(values); }

    [Fact]
    public void One_by_hand()
    {
        var was = _r.Everything(); Add(("asset", "OLD-1"), ("serial", " 5CND3001A "), ("who", "Fay Marsh"), ("type", "iPad")); Assert.Equal("ADDED OLD-1", _r.Main); Assert.Contains("handed out to Fay Marsh (1000006). To see iPad devices", _r.Sub);
        var d = _r.Device("OLD-1"); Assert.Equal(("5CND3001A", "1000006", "iPad", false), (d.Serial, d.Holder!.PersonKey, d.Type, d.LabelNeeded)); Assert.Equal("d" + d.Id, _r.Desk.Select);
        _r.Desk.UndoLast(); Assert.Equal(was, _r.Everything()); Assert.Equal("31015", _r.Station.NextId().Next);
    }

    [Theory]
    [InlineData("31001", "5CND3001A", "", "already on serial 5CND1001X here")] [InlineData("OLD-1", "5CND1001X", "", "already tagged here as 31001")] [InlineData("31001", "5CND1001X", "", "Nothing to add")] [InlineData("OLD-1", "AB", "", "does not look like a serial")]
    [InlineData("OLD-1", "5CND3001A", "Nobody", "can't be handed out: 'Nobody' is not on the student or staff list. Change")] [InlineData("OLD-1", "5CND3001A", "1000001", "already has 31001")] [InlineData("OLD-1", "5CND3001A", "Fay", "fits 2 people")]
    public void By_hand_it_refuses_and_asks_again(string asset, string serial, string who, string why)
    {
        var was = _r.Everything(); Add(("asset", asset), ("serial", serial), ("who", who)); Assert.Contains(why, _r.Desk.Ask!.Error); Assert.Equal(asset, _r.Desk.Ask.Fields![0].Value); Assert.Equal(was, _r.Everything());
    }

    [Fact]
    public void A_label_with_an_id_kept_for_new_devices()
    {
        var was = _r.Everything(); Add(("asset", "31015"), ("serial", "5CND3001A")); Assert.Equal("yesno", _r.Desk.Ask!.Kind); _r.Answer(null); Assert.Equal(was, _r.Everything());
        Add(("asset", "31015"), ("serial", "5CND3001A")); _r.Answer("yes"); Assert.Equal("5CND3001A", _r.Device("31015").Serial); Assert.Equal("31017", _r.Station.NextId().Next);
        Assert.Throws<RefusedException>(() => _r.Station.AddExisting("31017", "5CND3002A"));
    }

    [Fact]
    public void A_typed_serial_is_asked_for_twice()
    {
        var was = _r.Everything(); _r.Desk.Do("i0", "add"); var f = _r.Desk.Ask!; _r.Desk.Fill(f.Id, new Dictionary<string, string> { ["asset"] = "OLD-1", ["serial"] = "5CND3001A", ["type"] = "Chromebook" }, ["serial"]);
        Assert.Equal("retype", _r.Desk.Ask!.Kind); _r.Answer("5CND3OO1A"); Assert.Equal("NOT CONFIRMED", _r.Main); Assert.Equal(was, _r.Everything());
    }

    [Fact]
    public void Several_one_after_another()
    {
        _r.Desk.Do("i0", "several"); Assert.Equal("Done", _r.Desk.Ask!.No); foreach (var n in new[] { 1, 2 }) { _r.Fill(("asset", $"OLD-{n}"), ("serial", $"5CND300{n}A")); Assert.Contains($"OLD-{n} is added: {n} so far", _r.Desk.Ask!.Text); Assert.Equal("", _r.Desk.Ask.Fields![0].Value); }
        _r.Fill(("asset", "OLD-1"), ("serial", "5CND3003A")); Assert.Contains("already on serial", _r.Desk.Ask!.Error); _r.Answer(null); Assert.Null(_r.Desk.Ask); Assert.Equal("ADDED OLD-2", _r.Main); Assert.Equal("5CND3001A", _r.Device("OLD-1").Serial);
    }

    /// <summary>With thousands of rows left open, one look at the whole table for every device made each scan take seconds.</summary>
    [Fact]
    public void What_an_import_left_open_is_looked_up_not_read_through()
    {
        var sql = (string)typeof(Station).GetField("DeviceSql", System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Static)!.GetRawConstantValue()!;
        using var cn = Database.Open(":memory:");
        var plan = cn.Rows("EXPLAIN QUERY PLAN " + sql + "WHERE t.id IS NOT NULL").Select(r => r[3]).ToList();
        Assert.Equal(2, plan.Count(p => p.StartsWith("SEARCH f USING INDEX import_followup_"))); Assert.DoesNotContain(plan, p => p.StartsWith("SCAN f") || p.StartsWith("SCAN r"));
    }
}
