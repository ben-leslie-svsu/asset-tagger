using Ats.Data;

namespace Ats.Core.Tests;

/// <summary>Working at one school: everything can be found, and only its own devices change.</summary>
public sealed class HereTests : IDisposable
{
    // At South: Ben (with 31002), Dee (with loaner 31009), Gus; 31002, 31004, 31005, 31009 and 31014. No school: 31003 and 31012. The rest is at North.
    static readonly string[] South = ["31002", "31004", "31005", "31009", "31014"], None = ["31003", "31012"];
    readonly Room _r = new(more:
    [
        ("students.csv", "StudentID,Name,Grade,Homeroom,Email,OU\n1000001,Ada Lark,05,Room 1,,/North/Grade 5\n1000002,Ben Moss,6,Room 9,,/South\n1000003,Cy Reed,6,,,/north\n1000004,Dee Holt,7,,,/South/7\n1000005,Eli Voss,7,,,/North\n1000006,Fay Marsh,8,,,/Northern\n1000007,Fay Mars Lind,8,,,\n1000008,Gus O'Dell,8,,,/North/South wing\n"),
        ("schools.csv", "School,Grade,OU\nNorth School,,/North\nSouth School,,/South\nSouth School,8,/North/South wing\n"),
        ("device-staging.csv", "AssetID,Serial,School,TimestampUtc,Operator\n" + string.Join('\n', Enumerable.Range(1001, 14).Select(i => $"3{i}").Except(None).Select(a => $"{a},5CND{a[1..]}X,{(South.Contains(a) ? "South" : "North")} School,2026-11-01T12:00:00Z,sam")) + "\n"),
    ]);
    public void Dispose() => _r.Dispose();
    Station St => _r.Station;
    HereTests At(string school) { _r.Desk.SetSchool(school); Assert.Equal(school, St.Here); return this; }
    string School(string asset) => _r.Device(asset).Building;
    string[] Buttons => [.. _r.Desk.Banner.Buttons.Select(b => b.Text)];

    [Fact]
    public void It_asks_each_time_and_there_is_no_way_past_without_a_school()
    {
        Assert.Equal("", St.Here); _r.Desk.Start(); var ask = _r.Desk.Ask!; Assert.Equal(("form", "", ""), (ask.Kind, ask.No, ask.Fields![0].Value)); Assert.Equal(["North School", "South School"], ask.Fields[0].Options!.Select(o => o.Value));
        _r.Desk.Cancel(); _r.Desk.Answer(ask.Id, null); Assert.Same(ask, _r.Desk.Ask); _r.Scan("31001"); Assert.Equal(1, _r.Desk.Ignored);
        _r.Fill(); Assert.Contains("needed", _r.Desk.Ask!.Error); _r.Fill(("school", "South School")); Assert.Equal(("WORKING AT: South School", "South School", "South School"), (_r.Main, St.Here, _r.Desk.TagBuilding)); Assert.Null(_r.Desk.Ask);
        _r.Restart(); _r.Desk.Start(); Assert.Equal("South School", _r.Desk.Ask!.Fields![0].Value); _r.Fill(); Assert.Equal("South School", St.Here);
    }

    [Fact]
    public void A_tech_who_covers_two_schools_works_at_both()
    {
        At("North School"); Assert.True(St.AtOther(_r.Device("31002")));
        _r.Desk.SetCovers(["North School", "South School"]); Assert.Contains("Sign in to cover more than one school", _r.Sub); Assert.Equal(["North School"], St.Covers);
        _r.Desk.SignIn("kim@example.org"); Assert.Empty(St.TechCovers());
        _r.Desk.SetCovers(["South School", "north school"]);
        Assert.Equal(("WORKING AT: North School and South School", "North School"), (_r.Main, St.Here)); Assert.Equal(["North School", "South School"], St.Covers);
        Assert.False(St.AtOther(_r.Device("31002"))); Assert.False(St.AtOther(_r.Device("31001")));
        _r.Scan("1000008", "31004"); Assert.Equal("1000008", _r.Holder("31004"));   // a South student, a South device, while new devices go to North
        // A school outside the set is still another school.
        St.SaveSchool(null, "West School", "/West", ""); _r.Sql("UPDATE device SET building_id = (SELECT id FROM building WHERE name = 'West School') WHERE id = ?1", _r.Device("31006").Id);
        Assert.True(St.AtOther(_r.Device("31006"))); Assert.Contains("North School and South School", St.CoversText);
        // Kept with the sign-in: not asked again after a restart, and the At choice only says where new devices go.
        _r.Restart(); _r.Desk.SignIn("kim@example.org"); _r.Desk.Start(); Assert.Null(_r.Desk.Ask); Assert.Equal(["North School", "South School"], St.Covers);
        _r.Desk.SetSchool("South School"); Assert.Equal(("NEW DEVICES GO TO South School", "South School"), (_r.Main, St.Here)); Assert.Equal(2, St.Covers.Count);
        _r.Desk.SetSchool("West School"); Assert.Equal(["West School"], St.Covers); Assert.True(St.AtOther(_r.Device("31002")));
        // Another tech has their own; one who picked nothing works at the computer's school.
        _r.Desk.SignIn("lee@example.org"); Assert.Empty(St.TechCovers()); Assert.Equal(["West School"], St.Covers);
        _r.Desk.SetCovers([]); Assert.Contains("Pick at least one school", _r.Sub); _r.Desk.SetCovers(["Nowhere"]); Assert.Contains("not one of the schools", _r.Sub);
    }

    [Fact]
    public void A_front_office_covers_only_its_own_school()
    {
        At("North School"); _r.Desk.SignIn("kim@example.org"); _r.Desk.SetCovers(["North School", "South School"]); Assert.Equal(2, St.Covers.Count);
        St.UseOffice(""); Assert.Equal(["North School"], St.Covers); Assert.Empty(St.TechCovers()); Assert.True(St.AtOther(_r.Device("31002")));
    }

    [Fact]
    public void With_one_school_or_none_there_is_nothing_to_ask()
    {
        St.RemoveSchool(St.Schools()[1].Id); _r.Desk.Start(); Assert.Null(_r.Desk.Ask); Assert.Equal("North School", St.Here);
        St.RemoveSchool(St.Schools()[0].Id); Assert.Equal("", St.Here); _r.Desk.Start(); Assert.Null(_r.Desk.Ask); Assert.False(St.AtOther(_r.Device("31002")));
    }

    [Fact]
    public void A_school_by_OU_takes_the_deepest_and_whole_names_only()
    {
        string Of(string id) => St.SchoolOf(St.FindPerson(id)!);
        Assert.Equal(["North School", "South School", "North School", "South School", "North School", "", "", "South School"], Enumerable.Range(1, 8).Select(i => Of($"100000{i}")));
        Assert.Equal("South School", St.PeopleRows().Single(p => p.Key == "1000008").Building); Assert.Equal("North School", St.PeopleRows().Single(p => p.Key == "pat@example.org").Building);
    }

    [Fact]
    public void Nothing_is_limited_until_a_school_is_picked()
    {
        _r.Scan("1000002", "31001"); Assert.NotNull(_r.Desk.Ask); _r.Answer(null); _r.Desk.Cancel();
        Assert.DoesNotContain(_r.Desk.DeviceActions(_r.Device("31002")), a => a.Name == "movehere"); Assert.Equal("", School("31003"));
        Assert.True(St.Report("assignments", default, default).Rows.Count >= 14);
    }

    [Theory] [InlineData(ScanMode.HandOut, "31004")] [InlineData(ScanMode.HandOut, "31009")] [InlineData(ScanMode.CheckIn, "31002")] [InlineData(ScanMode.CheckIn, "31009")]
    public void One_from_another_school_is_held_until_it_is_fixed(ScanMode mode, string asset)
    {
        At("North School"); _r.Mode(mode);
        _r.Scan(asset); Assert.Equal("HELD: BELONGS TO South School", _r.Main); Assert.Equal(["Fixed in SolarWinds: move to North School", "Keep in South School"], Buttons); Assert.Equal("d" + _r.Device(asset).Id, _r.Desk.Select);
        Assert.Equal("Held", _r.Device(asset).Status); Assert.Equal("South School", School(asset)); var was = _r.Everything();
        _r.Press("Keep in South School"); Assert.Equal("KEPT IN South School", _r.Main); Assert.Equal(was, _r.Everything());
        // Scanned again: still held, and held only once.
        _r.Scan(asset); Assert.Equal("HELD: BELONGS TO South School", _r.Main); Assert.Equal(1L, _r.Sql("SELECT count(*) FROM event WHERE action = 'device.held'")); _r.Desk.Cancel();
        Assert.Equal(["movehere"], _r.Desk.DeviceActions(_r.Device(asset)).Select(a => a.Name)); _r.Desk.Do("d" + _r.Device(asset).Id, "checkin"); _r.Desk.Do("d" + _r.Device(asset).Id, "untag"); Assert.Null(_r.Desk.Ask); Assert.Equal(was, _r.Everything());
        if (!_r.Device(asset).Loaner) Assert.Contains("is held", Assert.Throws<RefusedException>(() => St.HandOut(St.FindPerson("1000003")!, _r.Device(asset))).Message);
        _r.Do(asset, "movehere"); Assert.Equal($"MOVED {asset}", _r.Main); Assert.Equal("North School", School(asset)); Assert.False(_r.Device(asset).Held); Assert.True(_r.Desk.DeviceActions(_r.Device(asset)).Count > 2);
        _r.Desk.UndoLast(); Assert.Equal(was, _r.Everything());
    }

    [Fact]
    public void A_held_device_clears_when_solarwinds_has_it_here_or_it_is_covered()
    {
        At("North School"); _r.Scan("31004"); Assert.True(_r.Device("31004").Held);
        Assert.Null(St.SchoolFromSolarWinds(_r.Device("31004").Id, "South School"));
        Assert.Equal("NOT HELD 31004", St.SchoolFromSolarWinds(_r.Device("31004").Id, "North School")!.Main); Assert.Equal(("North School", false), (School("31004"), _r.Device("31004").Held));
        // Held again, then the school is covered: the hold settles by itself.
        St.SetBuilding(_r.Device("31004"), "South School"); _r.Mode(ScanMode.HandOut).Scan("31004"); Assert.True(_r.Device("31004").Held);
        At("South School"); Assert.Equal(1, St.SettleHolds()); Assert.False(_r.Device("31004").Held);
        Assert.Equal("No longer held", St.Timeline(_r.Device("31004").Id).First().Text);
    }

    [Fact]
    public void Moved_in_the_middle_of_a_hand_out_it_goes_on()
    {
        At("North School"); _r.Scan("1000007", "31004"); Assert.Equal("HELD: BELONGS TO South School", _r.Main); Assert.NotNull(_r.Desk.HeldPerson); var was = _r.Everything();
        _r.Press("Fixed in SolarWinds: move to North School"); Assert.Equal("HANDED OUT 31004", _r.Main); Assert.StartsWith("31004 belongs to North School now.", _r.Sub); Assert.Equal(("1000007", "North School"), (_r.Holder("31004"), School("31004")));
        _r.Press("Undo"); Assert.Equal("", _r.Holder("31004")); _r.Desk.UndoLast(); Assert.Equal(was, _r.Everything());
    }

    [Fact]
    public void Their_old_one_from_another_school_is_not_checked_in_by_a_swap()
    {
        // Ada has 31001. It is South's on the records; the swap would check it in.
        St.SetBuilding(_r.Device("31001"), "South School"); At("North School"); var was = _r.Everything();
        _r.Scan("1000001", "31003"); _r.Answer("yes"); _r.Answer("Replaced with a newer model"); Assert.Equal("BELONGS TO South School", _r.Main); Assert.Contains("31001", _r.Sub); Assert.Equal(was, _r.Everything());
    }

    [Fact]
    public void A_student_of_another_school_is_found_but_gets_nothing_here()
    {
        At("North School"); var was = _r.Everything();
        _r.Scan("1000002"); Assert.Equal("STUDENT AT South School", _r.Main); Assert.Null(_r.Desk.HeldPerson); Assert.Equal("d" + _r.Device("31002").Id, _r.Desk.Select);
        _r.Scan("1000001", "1000002"); Assert.Equal("1000001", _r.Desk.HeldPerson!.Key); Assert.Contains("Still holding Ada", _r.Sub); _r.Desk.Cancel();
        var ben = St.FindPerson("1000002")!; Assert.Contains("is at South School", Assert.Throws<RefusedException>(() => St.HandOut(ben, _r.Device("31003"), true)).Message); Assert.Throws<RefusedException>(() => St.Lend(ben, _r.Device("31008")));
        Assert.Equal(was, _r.Everything()); Assert.Empty(_r.Desk.PersonActions(St.GetPerson(St.FindPerson("1000008")!.Id))); Assert.NotEmpty(_r.Desk.PersonActions(St.GetPerson(St.FindPerson("1000007")!.Id)));
        // Somebody with no school on record, and staff wherever they work, get one.
        _r.Scan("1000006", "31003"); Assert.Equal("HANDED OUT 31003", _r.Main);
        At("South School"); _r.Scan("pat@example.org", "31004"); Assert.Equal("HANDED OUT 31004", _r.Main);
    }

    [Fact]
    public void Checking_in_takes_a_student_from_anywhere()
    {
        St.SetBuilding(_r.Device("31002"), "North School"); At("North School"); _r.Mode(ScanMode.CheckIn).Scan("31002", "1000002"); Assert.Equal("CHECKED IN 31002", _r.Main);
    }

    [Fact]
    public void Handed_out_here_one_with_no_school_belongs_here()
    {
        At("North School"); var was = _r.Everything(); _r.Scan("1000007", "31003"); Assert.Equal("North School", School("31003")); _r.Desk.UndoLast(); Assert.Equal(was, _r.Everything());
    }

    [Fact]
    public void Whatever_forgets_to_ask_is_refused_and_changes_nothing()
    {
        St.SetBuilding(_r.Device("31008"), "South School"); At("North School"); var was = _r.Everything(); Device D(string a) => _r.Device(a);
        foreach (var act in new Action[]
        {
            () => St.CheckIn(D("31002")), () => St.HandOut(St.FindPerson("1000007")!, D("31004")), () => St.LoanBack(D("31009")), () => St.SetDue(D("31009"), null), () => St.RemoveLoaner(D("31008")), () => St.AddLoaner(D("31004")),
            () => St.SetCondition(D("31004"), "Broken", "x"), () => St.SetCondition(D("31005"), "InService", "x"), () => St.Untag(D("31004"), "x"), () => St.Reassign(D("31004"), "5CND7777X"), () => St.SetType(D("31004"), "iPad"),
            () => St.PutInCart(D("31004"), 1, 0), () => St.StartRepair(D("31004"), "x"), () => St.LogMaintenance(D("31004"), "Cleaned"),
        }) Assert.Equal("South School", Assert.Throws<ElsewhereException>(act).Device.Building);
        Assert.Equal(was, _r.Everything());
        At("South School"); St.CheckIn(D("31002")); St.LoanBack(D("31009")); St.SetCondition(D("31005"), "InService", "x"); St.PutInCart(D("31004"), 1, 0);
    }

    [Fact]
    public void What_was_done_before_is_undone_after_moving_on()
    {
        At("South School"); var was = _r.Everything(); _r.Mode(ScanMode.CheckIn).Scan("31009"); Assert.Equal("LOANER BACK 31009", _r.Main); At("North School"); _r.Desk.UndoLast(); Assert.StartsWith("UNDONE", _r.Main); Assert.Equal(was, _r.Everything());
    }

    [Fact]
    public void Tagging_is_for_any_school_and_starts_at_this_one()
    {
        At("North School"); _r.Mode(ScanMode.Tag).Scan("5CND5001X"); Assert.Equal("North School", St.Find("5CND5001X").Device!.Building);
        _r.Desk.SetTagBuilding("South School"); _r.Scan("5CND5002X"); Assert.Equal("South School", St.Find("5CND5002X").Device!.Building);
        // One from the old list, set aside for the other school, is still recorded with who has it.
        _r.Sql("UPDATE old_list_waiting SET student_id = '1000006', student_name = 'Fay Marsh' WHERE serial = '5CND9999X'"); _r.Scan("5CND9999X", "5CND9999X"); var old = St.Find("5CND9999X").Device!; Assert.Equal(("South School", "1000006"), (old.Building, _r.Holder(old.Asset)));
        _r.Scan("31004"); Assert.Equal("ASSET TAG SCANNED", _r.Main); Assert.Equal(["Move to North School"], Buttons);
    }

    [Fact]
    public void An_audit_takes_everything_says_where_it_belongs_and_can_move_it_in()
    {
        At("North School"); _r.Desk.OpenAudit(null); _r.Desk.Do("u0", "start"); _r.Fill();
        _r.Scan("31001"); Assert.Equal("31001 IS FINE", _r.Main); _r.Scan("31003"); Assert.DoesNotContain("Belongs", _r.Sub);
        _r.Scan("31004"); Assert.Equal("CHECK 31004", _r.Main); Assert.Contains("Belongs to South School", _r.Sub); Assert.Contains("Move to North School", Buttons); Assert.Equal("South School", School("31004"));
        _r.Press("Move to North School"); Assert.Equal("North School", School("31004"));
    }

    [Fact]
    public void Batch_leaves_them_and_can_set_their_school()
    {
        At("North School"); long[] all = [_r.Device("31003").Id, _r.Device("31004").Id]; _r.Mode(ScanMode.Batch).Scan("31003", "31004"); Assert.Equal(2, _r.Desk.Pile.Count);
        foreach (var (action, value) in new[] { ("cartin", "1"), ("type", "iPad") }) { var p = St.PlanBatch(all, action, value); Assert.Equal("31003", Assert.Single(p.Go).Asset); Assert.Equal("belongs to South School: move it here first", Assert.Single(p.Left).Why); }
        Assert.Equal(2, St.PlanBatch(all, "school", "North School").Go.Count);
    }

    [Fact]
    public void A_cart_is_filled_with_this_schools_and_counted_with_anything()
    {
        At("North School"); _r.Desk.OpenCart(1); _r.Scan("31004"); Assert.Equal("BELONGS TO South School", _r.Main); _r.Press("Move to North School"); Assert.Equal("SLOT 1: 31004", _r.Main);
        _r.Desk.StartCount(); _r.Scan("31002"); Assert.DoesNotContain("BELONGS", _r.Main); Assert.Contains(_r.Device("31002").Id, _r.Desk.Counted!);
    }

    [Fact]
    public void Recycling_lists_them_and_does_not_mark_them()
    {
        At("North School"); _r.Desk.OpenRecycle(null); _r.Desk.Do("r0", "start"); _r.Fill(("name", "Old")); _r.Scan("31004", "31003"); var list = _r.Desk.RecycleId!.Value;
        Assert.Equal("Belongs to South School", St.RecycleHold(_r.Device("31004"))); var plan = St.RecyclePlan(list, [.. St.RecycleRows(list).Select(r => r.Id)]); Assert.Equal("31003", Assert.Single(plan.Go).Asset); Assert.Contains("move it here first", Assert.Single(plan.Left));
    }

    [Fact]
    public void A_collection_day_and_an_audit_of_a_grade_expect_this_schools()
    {
        string[] Out(string kind, params string[] v) => [.. St.CollectionExpected(kind, v).Select(e => e.AssetId).Order()];
        Assert.Equal(["31001", "31002", "31006", "31007", "31011", "31012"], Out("All")); At("North School"); Assert.Equal(["31001", "31006", "31007", "31011", "31012"], Out("All")); Assert.Equal(["31006", "31007"], Out("Grade", "6")); Assert.Equal(["Room 1"], St.Homerooms());
        At("South School"); Assert.Equal(["31002", "31012"], Out("All")); Assert.Equal(["31002"], Out("Grade", "6")); Assert.Equal(["Room 9"], St.Homerooms());
        _r.Desk.OpenCollection(null); _r.Desk.Do("l0", "start"); _r.Fill(("kind", "All")); foreach (var a in new[] { "31001", "31008" }) { _r.Scan(a); Assert.Equal("BELONGS TO North School", _r.Main); } _r.Scan("31002"); Assert.Equal("BACK 31002", _r.Main);
    }

    [Fact]
    public void What_the_screen_counts_and_offers_is_this_schools()
    {
        Assert.Equal((1, 1), St.Waiting()); At("North School"); Assert.Equal((0, 0), St.Waiting()); Assert.Equal("31003", St.NextFree()?.Asset); Assert.DoesNotContain("31004", St.Spares());
        At("South School"); Assert.Equal((1, 1), St.Waiting()); St.SetBuilding(_r.Device("31003"), "North School"); Assert.Equal("31004", St.NextFree()?.Asset); Assert.DoesNotContain("31003", St.Spares());
        Assert.Equal(["1000006", "1000007"], St.Suggest("fay", 8).Select(p => p.Key).Order()); At("North School"); Assert.Equal("1000002", St.Suggest("100000", 8)[^3].Key); Assert.Equal(8, St.Suggest("100000", 8).Count);
    }

    [Fact]
    public void Every_report_is_of_this_school_or_of_all()
    {
        St.CheckIn(_r.Device("31002")); St.LogMaintenance(_r.Device("31004"), "Cleaned"); At("North School");
        DateOnly d0 = new(2026, 9, 1), d1 = new(2026, 12, 31); string Text(ReportTable t) => string.Join('\n', t.Rows.Select(r => string.Join('|', r)));
        foreach (var r in Station.ReportList.Where(r => r.Key != "compare"))
        {
            var here = St.Report(r.Key, d0, d1); var all = St.Report(r.Key, d0, d1, everywhere: true);
            Assert.Equal($"{r.Title}, North School", here.Title); Assert.Equal(r.Title, all.Title);
            Assert.DoesNotContain("South School", Text(here)); foreach (var a in South) Assert.DoesNotContain(a + "|", Text(here) + "|");
            At("South School"); var south = St.Report(r.Key, d0, d1); foreach (var a in new[] { "31001", "31007", "31011" }) Assert.DoesNotContain(a + "|", Text(south) + "|"); At("North School");
            Assert.True(all.Rows.Count >= here.Rows.Count);
        }
        Assert.Contains("South School", Text(St.Report("inventory", d0, d1, everywhere: true))); Assert.Contains("31004", Text(St.Report("maintenance", d0, d1, everywhere: true)));
        int Reasons(bool all) => St.Report("reasons", d0, d1, everywhere: all).Rows.Sum(r => int.Parse(r[^1])); Assert.Equal(Reasons(true) - 1, Reasons(false));
        Assert.Contains("31001", Text(St.Report("assignments", d0, d1))); Assert.Contains("31003", Text(St.Report("assignments", d0, d1)));
    }

    [Fact]
    public void Taken_off_the_list_it_asks_again_and_a_new_name_stays()
    {
        At("North School"); var id = St.Schools()[0].Id; _r.Desk.Do($"h{id}", "edit"); _r.Fill(("name", "North Academy")); Assert.Equal(("North Academy", "North Academy"), (St.Here, _r.Desk.TagBuilding)); Assert.False(St.AtOther(_r.Device("31001")));
        St.SaveSchool(null, "West", "", ""); _r.Desk.Do($"h{id}", "remove"); _r.Answer("yes"); Assert.Equal("Which school are you at?", _r.Desk.Ask!.Title); _r.Fill(("school", "West")); Assert.Equal("West", St.Here);
    }

    [Fact]
    public void A_loaner_that_moves_goes_to_that_schools_pool()
    {
        At("North School"); _r.Do("31009", "movehere"); Assert.Equal(1L, _r.Sql("SELECT count(*) FROM device d JOIN building b ON b.id = d.loaner_building_id WHERE b.name = 'North School' AND d.serial = '5CND1009X'"));
    }
}
