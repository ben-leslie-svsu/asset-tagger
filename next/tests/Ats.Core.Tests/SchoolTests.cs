namespace Ats.Core.Tests;

/// <summary>The list of schools (schools.csv).</summary>
public sealed class SchoolTests : IDisposable
{
    readonly Room _r = new();
    public void Dispose() => _r.Dispose();
    School Get(string name) => _r.Station.Schools().Single(s => s.Name == name);
    string Grades(string name) => string.Join("; ", Get(name).Grades.Select(g => $"{g.Grade}={g.Ou}"));
    void Edit(string? name, params (string, string)[] values) { _r.Desk.Do($"h{(name == null ? 0 : Get(name).Id)}", "edit"); _r.Fill(values); }
    void Undone(string was) { _r.Desk.Reload = false; _r.Desk.UndoLast(); Assert.Equal(was, _r.Everything()); Assert.True(_r.Desk.Reload); }

    [Fact]
    public void A_new_one()
    {
        var was = _r.Everything(); Edit(null, ("name", "  East   School "), ("ou", "/East/"), ("grades", "3rd = /East/3\n\nGrade 10=/East/10/\nKG = /East/K"));
        Assert.Equal("SCHOOL: East School", _r.Main); Assert.True(_r.Desk.Reload); Assert.Equal("/East", Get("East School").Ou); Assert.Equal("K=/East/K; 3=/East/3; 10=/East/10", Grades("East School"));
        Assert.Contains("East School", _r.Station.Buildings()); Undone(was); Assert.Equal("UNDONE East School", _r.Main); Assert.Contains("is not in the list of schools", _r.Sub);
    }

    [Theory]
    [InlineData("", "", "", "this is needed")] [InlineData("north school", "", "", "There is a school called North School already")] [InlineData("East", "East", "", "An OU starts with /")] [InlineData("East", "", "3 /East/3", "write a grade")]
    [InlineData("East", "", "3 = East", "An OU starts with /")] [InlineData("East", "", "3 =", "write a grade")] [InlineData("East", "", "= /East", "write a grade")] [InlineData("East", "", "3 = /a\n3rd = /b", "Grade 3 is there twice")]
    public void Mistakes_are_said(string name, string ou, string grades, string why)
    {
        var was = _r.Everything(); Edit(null, ("name", name), ("ou", ou), ("grades", grades)); Assert.Contains(why, _r.Desk.Ask!.Error); Assert.Equal(was, _r.Everything());
    }

    [Fact]
    public void Its_OU_is_suggested_from_where_the_students_are()
    {
        _r.Sql("WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 30) INSERT INTO person(kind, external_id, name, grade, ou, active) SELECT 'student', 9100000 + i, 'Made Up ' || i, '6', CASE WHEN i <= 20 THEN '/Kids/East/6' ELSE '/Kids/West' END, 1 FROM n");
        _r.Sql("INSERT INTO person(kind, external_id, name, ou, active) VALUES('staff', '9800001', 'Made Up Staff', '/Staff/Office', 1)"); _r.Restart();
        Edit(null); var ideas = _r.Desk.Ask!.Fields!.Single(f => f.Name == "ou").Options!.Select(o => o.Value).ToList();
        Assert.Equal(["/Kids/East", "/Kids/East/6", "/Kids/West"], ideas.Where(i => i.StartsWith("/Kids")).ToList()); Assert.DoesNotContain("/Staff/Office", ideas);
        _r.Fill(("name", "East"), ("ou", "/Kids/East"), ("grades", "")); Edit(null); Assert.DoesNotContain(_r.Desk.Ask!.Fields!.Single(f => f.Name == "ou").Options!, o => o.Value.StartsWith("/Kids/East"));
    }

    [Fact]
    public void Connecting_a_front_office_says_what_is_missing()
    {
        _r.Desk.Do("g0", "connect"); Assert.Contains("Allow Google Sheets", _r.Sub);
        _r.Desk.SheetsAllowed = () => true; var north = Get("North School");
        _r.Desk.Do($"g{north.Id}", "connect"); Assert.Equal("Connect the front office of North School", _r.Desk.Ask!.Title); Assert.DoesNotContain(_r.Desk.Ask.Fields!, f => f.Name == "school");
        Assert.Contains(north.Ou == "" ? "no OU" : "Paste the Sheet's link", _r.Desk.Ask.Text);
        _r.Answer(null); _r.Sql("UPDATE building SET listed = 0"); _r.Restart(); _r.Desk.SheetsAllowed = () => true;
        _r.Desk.Do("g0", "connect"); Assert.Equal("ADD A SCHOOL FIRST", _r.Main); Assert.Null(_r.Desk.Ask);
    }

    [Fact]
    public void Everything_at_it_follows_a_new_name()
    {
        _r.Station.SetBuilding(_r.Device("31003"), "North School"); _r.Desk.SetTagBuilding("North School"); _r.Station.SaveSchool(Get("North School").Id, "North School", "/North", "4 = /North/4\n5 = /North/5"); var was = _r.Everything();
        Edit("North School", ("name", "North Academy"), ("grades", "5 = /North/Five\n6 = /North/6")); Assert.Contains("North School is called North Academy now", _r.Sub);
        Assert.Equal(("North Academy", "North Academy", "North Academy"), (_r.Device("31003").Building, _r.Station.FindCart("C1")!.Building, _r.Desk.TagBuilding)); Assert.Equal("5=/North/Five; 6=/North/6", Grades("North Academy"));
        Assert.Equal((1, 1, 1), (Get("North Academy").Devices, Get("North Academy").People, Get("North Academy").Carts)); Undone(was); Assert.Equal("4=/North/4; 5=/North/5", Grades("North School"));
        Edit("North School"); Assert.Contains("Nothing was changed", _r.Desk.Ask!.Error); _r.Fill(("name", "NORTH SCHOOL")); Assert.Contains("NORTH SCHOOL", _r.Station.Buildings());
    }

    [Fact]
    public void Off_the_list_the_records_still_name_it()
    {
        _r.Station.SetBuilding(_r.Device("31003"), "North School"); _r.Desk.SetTagBuilding("North School"); _r.Station.SaveSchool(Get("North School").Id, "North School", "/North", "4 = /North/4"); var was = _r.Everything(); var id = Get("North School").Id;
        _r.Desk.Do($"h{id}", "remove"); Assert.Contains("1 device, 1 person, 1 cart are at it", _r.Desk.Ask!.Text); _r.Answer(null); Assert.Equal(was, _r.Everything());
        _r.Desk.Do($"h{id}", "remove"); _r.Answer("yes"); Assert.DoesNotContain("North School", _r.Station.Buildings()); Assert.Equal(("North School", ""), (_r.Device("31003").Building, _r.Desk.TagBuilding));
        Assert.Equal("0||0", string.Join('|', _r.Sql("SELECT listed FROM building WHERE id = ?1", id), _r.Sql("SELECT coalesce(student_ou, '') FROM building WHERE id = ?1", id), _r.Sql("SELECT count(*) FROM building_ou WHERE building_id = ?1", id)));
        Assert.Throws<RefusedException>(() => _r.Station.SetBuilding(_r.Device("31004"), "North School"));
        // Another can't take the name the records still use; added again, it is the same one.
        Edit("South School", ("name", "North School")); Assert.Contains("Older records name a school North School", _r.Desk.Ask!.Error); _r.Answer(null);
        Edit(null, ("name", "North School"), ("ou", "/N")); Assert.Equal((id, 1, "/N"), (Get("North School").Id, Get("North School").Devices, Get("North School").Ou)); _r.Desk.UndoLast(); Undone(was);
    }

    [Fact]
    public void One_in_use_is_not_undone_away()
    {
        Edit(null, ("name", "East School")); _r.Station.SetBuilding(_r.Device("31003"), "East School"); var was = _r.Everything();
        _r.Desk.UndoLast(); Assert.Contains("belongs to it by now", _r.Sub); Assert.Equal(was, _r.Everything());
    }
}
