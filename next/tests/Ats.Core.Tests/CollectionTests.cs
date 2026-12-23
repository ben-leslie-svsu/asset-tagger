namespace Ats.Core.Tests;

public sealed class CollectionTests : IDisposable
{
    readonly Room _r = new();
    public void Dispose() => _r.Dispose();
    ScanList List => _r.Station.GetList("collection", _r.Desk.Collection!.Value);
    IEnumerable<string> Assets(string kind, params string[] values) => _r.Station.CollectionExpected(kind, values).Select(e => e.AssetId);
    void Start(string kind, string values = "", string reason = "", string name = "June")
    {
        _r.Desk.OpenCollection(null); _r.Desk.Do("l0", "start");
        _r.Fill(("kind", kind), ("values", values), ("reason", reason), ("name", name));
    }

    [Fact]
    public void Who_is_expected()
    {
        Assert.Equal(["31006", "31007", "31002"], Assets("Grade", "6").OrderByDescending(a => a is "31006" or "31007").ThenBy(a => a));
        Assert.Equal(["31001"], Assets("Homeroom", "Room 1"));
        Assert.Equal(["31006"], Assets("Old"));                                             // a new one was handed out, and this one never came back
        Assert.Equal(["31001", "31002", "31006", "31007", "31011", "31012"], Assets("All").Order());
        var e = _r.Station.CollectionExpected("Grade", ["6"]).Single(x => x.AssetId == "31006"); Assert.Equal(("Not returned", "1000003", "Grade 6"), (e.Out, e.StudentId, e.Group));
        Assert.Equal("Staff", _r.Station.CollectionExpected("All", []).Single(x => x.AssetId == "31012").Group);
    }

    [Fact]
    public void A_student_with_two_owes_the_older_one()
    {
        // Only old records have one like this: a hand-out here is one device a student. Pat is staff, who may have several.
        _r.Sql("INSERT INTO checkout(key, device_id, person_id, kind, one_per_person, started_at, started_by) SELECT 'extra', ?1, id, 'assigned', 0, '2026-11-01T12:00:00Z', 'sam' FROM person WHERE external_id = '1000001'", _r.Device("31003").Id);
        _r.Station.HandOut(_r.Station.FindPerson("pat@example.org")!, _r.Device("31004"));
        Assert.Equal(["31001", "31006"], Assets("Old").Order());
    }

    [Fact]
    public void A_device_swapped_in_bulk_later_is_still_not_back()
    {
        _r.Desk.OpenCollection(null); _r.Desk.Do("l0", "start"); _r.Fill(("kind", "Grade"), ("values", "Grade:6"), ("name", "Sixth"));
        // Bulk swap ends the student's checkout and leaves their old device Not collected.
        const string his = "(SELECT device_id FROM checkout WHERE ended_at IS NULL AND person_id = (SELECT id FROM person WHERE external_id = '1000002'))";
        _r.Sql($"UPDATE device SET condition = 'NotCollected' WHERE id = {his} RETURNING 1");
        _r.Sql("UPDATE checkout SET ended_at = '2026-01-01T00:00:00Z', end_reason = 'swapped' WHERE ended_at IS NULL AND person_id = (SELECT id FROM person WHERE external_id = '1000002') RETURNING 1");
        Assert.Equal((3, 0), (_r.Station.Progress(List).Total, _r.Station.Progress(List).Back));
    }

    [Fact]
    public void Starting_one_needs_a_group_with_something_out()
    {
        _r.Desk.OpenCollection(null); _r.Desk.Do("l0", "start"); var was = _r.Everything();
        _r.Fill(("kind", "Grade"), ("values", "Homeroom:Room 1")); Assert.Contains("Tick the grades", _r.Desk.Ask!.Error);
        _r.Fill(("kind", "Grade"), ("values", "Grade:8")); Assert.Contains("Nobody in that group", _r.Desk.Ask!.Error); Assert.Equal(was, _r.Everything());
        _r.Fill(("kind", "Grade"), ("values", "Grade:6"), ("name", "Sixth")); Assert.Equal("COLLECTING: Sixth", _r.Main); Assert.Equal((3, 0), (_r.Station.Progress(List).Total, _r.Station.Progress(List).Back));
    }

    [Fact]
    public void A_scan_checks_in_with_the_reason_and_is_undone_whole()
    {
        Start("Grade", "Grade:6", "Moving schools"); var was = _r.Everything();
        _r.Scan("5CND1002X"); Assert.Equal("BACK 31002", _r.Main); Assert.Equal("", _r.Holder("31002")); Assert.DoesNotContain("not on this", _r.Sub);
        Assert.Equal("Moving schools", _r.Sql("SELECT return_reason FROM checkout c JOIN tag t ON t.device_id = c.device_id WHERE t.asset_id = '31002' ORDER BY c.id DESC")); Assert.Equal("collection: June", _r.Sql("SELECT end_note FROM checkout c JOIN tag t ON t.device_id = c.device_id WHERE t.asset_id = '31002' ORDER BY c.id DESC"));
        Assert.Equal("1 of 3 back (33%), 2 still out.", _r.Station.Progress(List).ToString());
        var row = Assert.Single(_r.Station.CollectionScans(List.Id)); Assert.Equal(("31002", "1000002", "Checked in", "sam"), (row.Asset, row.StudentId, row.Result, row.By));
        _r.Desk.UndoLast(); Assert.Equal(was, _r.Everything()); Assert.Equal(0, _r.Station.Progress(List).Back);
    }

    [Fact]
    public void One_that_was_not_collected_becomes_a_spare()
    {
        _r.Sql("UPDATE device SET returned = 0 WHERE id = ?1", _r.Device("31006").Id);                              // never checked in, as some old records have it
        Start("Old"); var was = _r.Everything(); _r.Scan("31006");
        Assert.Equal("BACK 31006", _r.Main); Assert.True(_r.Device("31006") is { InService: true, Returned: true, Holder: null }); Assert.Equal("1000003", Assert.Single(_r.Station.CollectionScans(List.Id)).StudentId);
        _r.Desk.UndoLast(); Assert.Equal(was, _r.Everything());
    }

    [Fact]
    public void One_that_is_not_on_the_list_counts_but_is_said()
    {
        Start("Grade", "Grade:6"); _r.Scan("31001"); Assert.Equal("warn", _r.Desk.Banner.Kind); Assert.Contains("not on this collection's list", _r.Sub); Assert.Equal("", _r.Holder("31001")); Assert.Equal(0, _r.Station.Progress(List).Back);
    }

    /// <summary>A lost one, a card, a spare, a loaner out, and something nobody knows.</summary>
    [Theory] [InlineData("31010", "REPORTED LOST")] [InlineData("1000001", "SCAN THE DEVICE")] [InlineData("31003", "ALREADY IN 31003")] [InlineData("31009", "ON LOAN 31009")] [InlineData("ZZ99999", "")]
    public void Some_scans_change_no_device(string scan, string says)
    {
        Start("All"); string Devices() => string.Join('\n', _r.Everything().Split('\n').Where(l => !l.StartsWith("scan_list_row|", StringComparison.Ordinal))); var was = Devices();
        _r.Scan(scan); Assert.Contains(says, _r.Main); Assert.NotEqual("ok", _r.Desk.Banner.Kind); Assert.Equal(was, Devices());
    }

    [Fact]
    public void Checked_in_another_way_counts_and_an_earlier_one_is_carried_on()
    {
        Start("Grade", "Grade:6"); var id = List.Id; _r.Restart();
        _r.Station.CheckIn(_r.Device("31007")); Assert.Equal(1, _r.Station.Progress(_r.Station.GetList("collection", id)).Back);
        _r.Station.HandOut(_r.Station.FindPerson("1000006")!, _r.Device("31007")); Assert.Equal(1, _r.Station.Progress(_r.Station.GetList("collection", id)).Back);   // out again, to somebody else
        _r.Desk.Do($"l{id}", "open"); Assert.Equal((ScanMode.Collect, "June"), (_r.Desk.Mode, _r.Main)); _r.Scan("31002"); Assert.Equal(2, _r.Station.Progress(List).Back);
    }

    /// <summary>One made by the station (35-Collection.ps1), part way through.</summary>
    [Fact]
    public void One_from_the_station_opens_and_goes_on()
    {
        using var r = new Room(more: [("collections/collection-20260901-101500.json", """
            {"Name":"Year end","Kind":"Grade","Values":"6","Reason":"","Started":"2026-09-01T14:15:00Z","By":"sam","Expected":[
              {"AssetId":"31002","Serial":"5CND1002X","StudentId":"1000002","Name":"Ben Moss","Group":"Grade 6","Out":"Handed out"},
              {"AssetId":"31003","Serial":"5CND1003X","StudentId":"1000006","Name":"Fay Marsh","Group":"Grade 8","Out":"Handed out"},
              {"AssetId":"31006","Serial":"5CND1006X","StudentId":"1000003","Name":"Cy Reed","Group":"Grade 6","Out":"Not collected"}]}
            """), ("collections/collection-20260901-101500-scans.csv", "ScannedUtc,AssetID,Serial,StudentID,Result,Operator\n2026-09-01T14:20:00Z,31003,5CND1003X,1000006,Checked in,sam\n")]);
        var l = Assert.Single(r.Station.ScanLists("collection")); Assert.Equal(("Year end", "6"), (l.Info.Name, Assert.Single(l.Info.Values))); Assert.Equal("1 of 3 back (33%), 2 still out.", r.Station.Progress(l).ToString());
        Assert.Equal("31003", Assert.Single(r.Station.CollectionScans(l.Id)).Asset);
        r.Desk.OpenCollection(l.Id); r.Scan("31002", "31006"); Assert.Equal(0, r.Station.Progress(l).Left); Assert.Equal(3, r.Station.CollectionScans(l.Id).Count);
    }

    [Fact]
    public void Without_one_open_a_scan_does_nothing()
    {
        var was = _r.Everything(); _r.Mode(ScanMode.Collect).Scan("31001"); Assert.Equal("WHICH COLLECTION?", _r.Main); Assert.Equal(was, _r.Everything());
    }

    [Fact]
    public void A_broken_one_is_marked_on_the_spot()
    {
        Start("Grade", "Grade:6"); _r.Scan("31002"); Assert.Contains(_r.Desk.Banner.Buttons, b => b.Text.Contains("Broken", StringComparison.OrdinalIgnoreCase));
    }
}
