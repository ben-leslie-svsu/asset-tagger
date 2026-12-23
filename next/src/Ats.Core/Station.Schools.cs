using Ats.Data;
using Ats.Data.Import;

namespace Ats.Core;

/// <summary>A school in the list (schools.csv). Ou: its top-level Google OU. Grades: a grade with an OU of its own. Jamf: its building's name in Jamf, when that isn't its own name.</summary>
public sealed record School(long Id, string Name, string Ou, IReadOnlyList<(string Grade, string Ou)> Grades, int Devices, int People, int Carts, string Jamf = "");

public sealed partial class Station
{
    public List<School> Schools()
    {
        var grades = _cn.Rows("SELECT building_id, grade, ou FROM building_ou ORDER BY building_id, CASE WHEN grade GLOB '[0-9]*' THEN 1 ELSE 0 END, CAST(grade AS INTEGER), grade").ToLookup(r => long.Parse(r[0]), r => (r[1], r[2]));
        return [.. _cn.Rows("""
            SELECT b.id, b.name, b.student_ou, (SELECT count(*) FROM device d JOIN tag t ON t.device_id = d.id AND t.ended_at IS NULL WHERE d.building_id = b.id),
              (SELECT count(*) FROM person p WHERE p.building_id = b.id AND p.active = 1), (SELECT count(*) FROM cart c WHERE c.building_id = b.id), COALESCE(b.jamf_building, '')
            FROM building b WHERE b.listed = 1 ORDER BY b.name
            """).Select(r => new School(long.Parse(r[0]), r[1], r[2], [.. grades[long.Parse(r[0])]], int.Parse(r[3]), int.Parse(r[4]), int.Parse(r[5]), r[6]))];
    }

    /// <summary>
    /// Where the students are in Google, one or two levels below the top, with the most students first: for a school's OU.
    /// Not the ones another school has.
    /// </summary>
    public List<string> OuIdeas(string mine = "")
    {
        var taken = SchoolOus().Select(s => s.Item2).Where(o => !o.Equals(mine.TrimEnd('/'), StringComparison.OrdinalIgnoreCase)).ToList();
        var count = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
        foreach (var r in _cn.Rows("SELECT ou, count(*) FROM person WHERE kind <> 'staff' AND active = 1 AND ou LIKE '/%' GROUP BY ou"))
        {
            var parts = r[0].Trim('/').Split('/');
            for (var n = 2; n <= Math.Min(3, parts.Length); n++) { var ou = "/" + string.Join('/', parts[..n]); count[ou] = count.GetValueOrDefault(ou) + int.Parse(r[1]); }
        }
        return [.. count.Where(c => !taken.Exists(t => c.Key.Equals(t, StringComparison.OrdinalIgnoreCase) || c.Key.StartsWith(t + "/", StringComparison.OrdinalIgnoreCase)))
            .OrderByDescending(c => c.Value).ThenBy(c => c.Key, StringComparer.OrdinalIgnoreCase).Take(8).Select(c => c.Key)];
    }

    public School GetSchool(long id) => Schools().Find(s => s.Id == id) ?? throw new RefusedException("That school is not in the list.");

    static string CleanOu(string ou)
    {
        ou = ou.Trim();
        if (ou != "" && ou[0] != '/') throw new RefusedException($"An OU starts with /. '{ou}' doesn't.");
        return ou.Length > 1 ? ou.TrimEnd('/') : ou;
    }

    /// <summary>
    /// A new school (id null), or changes to one. Everything at it follows a new name. Grades: "3 = /North/3rd Grade",
    /// one to a line. Jamf: its building's name in Jamf ("" its own name; null left as it is).
    /// </summary>
    public Result SaveSchool(long? id, string name, string ou, string grades, string? jamf = null)
    {
        name = OneLine(name); ou = CleanOu(ou);
        if (jamf != null) { jamf = OneLine(jamf); if (jamf.Equals(name, StringComparison.OrdinalIgnoreCase)) jamf = ""; if (jamf.Length > 80) throw new RefusedException("That Jamf building name is too long: up to 80 characters."); }
        if (name == "") throw new RefusedException("Give the school a name.");
        if (name.Length > 80) throw new RefusedException("That name is too long: up to 80 characters.");
        var want = new List<(string Grade, string Ou)>();
        foreach (var line in grades.Split('\n', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries))
        {
            var cut = line.IndexOf('='); var grade = cut < 0 ? "" : Importer.GradeKey(line[..cut]); var to = cut < 0 ? "" : CleanOu(line[(cut + 1)..]);
            if (grade == "" || to == "") throw new RefusedException($"'{line}': write a grade, then = and its OU, for example 3 = /North/3rd Grade.");
            if (want.Any(w => w.Grade.Equals(grade, StringComparison.OrdinalIgnoreCase))) throw new RefusedException($"Grade {grade} is there twice.");
            want.Add((grade, to));
        }
        var same = _cn.Rows("SELECT id, name, listed FROM building WHERE name = ?1", name).FirstOrDefault();
        if (same != null && same[0] != $"{id}")
        {
            if (same[2] == "1") throw new RefusedException($"There is a school called {same[1]} already.");
            if (id != null) throw new RefusedException($"Older records name a school {same[1]} that isn't in the list. Add that one to the list instead of giving this one its name.");
        }
        var was = id == null ? null : GetSchool(id.Value);
        if (was != null && was.Name == name && was.Ou == ou && was.Grades.ToHashSet().SetEquals(want) && (jamf == null || jamf == was.Jamf)) throw new RefusedException("Nothing was changed.");

        using var c = new Change(this, _cn);
        // One that old records name is put in the list, with what is at it already.
        var school = id ?? (same == null ? c.Insert("building", ("name", name), ("listed", 1), ("student_ou", ou == "" ? null : ou)) : long.Parse(same[0]));
        c.Set("building", school, ("name", name), ("listed", 1), ("student_ou", ou == "" ? null : ou));
        if (jamf != null) c.Set("building", school, ("jamf_building", jamf == "" ? null : jamf));
        SchoolGrades(c, school, want);
        c.Log(was == null ? "school.added" : "school.changed", null, null, was == null || was.Name == name ? "" : $"was {was.Name}", name);
        c.Commit();
        return new($"SCHOOL: {name}", was == null ? $"{name} is in the list of schools." : was.Name == name ? $"{name} is saved." : $"{was.Name} is called {name} now, everywhere.", "ok", c.Id);
    }

    /// <summary>Off the list. What is at it stays at it in the records, under the same name.</summary>
    public Result RemoveSchool(long id)
    {
        var s = GetSchool(id);
        using var c = new Change(this, _cn);
        SchoolGrades(c, id, []);
        c.Set("building", id, ("listed", 0), ("student_ou", null));
        c.Log("school.removed", null, null, "", s.Name);
        c.Commit();
        return new($"SCHOOL: {s.Name}", $"{s.Name} is off the list of schools.", "warn", c.Id);
    }

    void SchoolGrades(Change c, long school, List<(string Grade, string Ou)> want)
    {
        var now = _cn.Rows("SELECT rowid, grade, ou FROM building_ou WHERE building_id = ?1", school).Select(r => (Id: long.Parse(r[0]), Grade: r[1], Ou: r[2])).ToList();
        foreach (var (grade, ou) in want)
            if (now.Find(g => g.Grade.Equals(grade, StringComparison.OrdinalIgnoreCase)) is { Id: > 0 } old) c.Set("building_ou", old.Id, ("grade", grade), ("ou", ou));
            else c.Insert("building_ou", ("building_id", school), ("grade", grade), ("ou", ou));
        // Last: a new row could take the number of one that has gone, and undo couldn't tell them apart.
        foreach (var g in now.Where(g => !want.Any(w => w.Grade.Equals(g.Grade, StringComparison.OrdinalIgnoreCase)))) c.Delete("building_ou", g.Id);
    }
}
