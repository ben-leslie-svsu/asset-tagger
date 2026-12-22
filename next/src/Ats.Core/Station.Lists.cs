using System.Globalization;
using System.Text.RegularExpressions;
using Ats.Data;

namespace Ats.Core;

/// <summary>What importing a list would do. Notes: what is worth a second look. Nothing is changed until Apply.</summary>
public sealed record ListPlan(int Count, string Text, IReadOnlyList<string> Notes, bool Warn, Func<Result> Apply, IReadOnlyList<ListDetail>? Details = null);

/// <summary>Rows of the list worth a look, each in its own words.</summary>
public sealed record ListDetail(string Title, IReadOnlyList<string> Lines);

/// <summary>A column a list can have. Names: what other systems call it.</summary>
public sealed record ListColumn(string Name, string Label, bool Required, string[] Names);

/// <summary>Bringing in students, staff and asset IDs (02-Records.ps1, 15-StudentWindows.ps1, 46-Staff.ps1, 11-LabelSetup.ps1).</summary>
public sealed partial class Station
{
    static readonly ListColumn[] NameColumns =
    [
        new("name", "Full name", false, ["studentname", "staffname", "fullname", "name", "displayname", "employeename", "teachername"]),
        new("first", "First name", false, ["firstname", "first", "givenname", "legalfirstname", "preferredfirstname", "fname"]),
        new("last", "Last name", false, ["lastname", "last", "surname", "familyname", "legallastname", "lname"]),
    ];

    public static IReadOnlyList<ListColumn> ListColumns(string kind) => kind switch
    {
        "students" =>
        [
            new("id", "Student ID", true, ["studentid", "studentnumber", "studentno", "studentidnumber", "idnumber", "sisid", "localid", "permid", "permanentid", "id"]), .. NameColumns,
            new("grade", "Grade", false, ["grade", "gradelevel", "currentgrade", "grd", "gr", "yearlevel", "year"]),
            new("homeroom", "Homeroom", false, ["homeroomteacher", "homeroom", "homeroomname", "hr", "hrteacher", "advisory", "advisor", "teacher", "room"]),
            new("email", "Email", false, ["email", "studentemail", "emailaddress", "googleemail", "username", "login"]),
        ],
        "staff" =>
        [
            new("email", "Email", true, ["email", "emailaddress", "mail", "primaryemail", "workemail", "schoolemail", "staffemail", "username"]), .. NameColumns,
            new("school", "School", false, ["school", "building", "site", "location", "schoolname", "campus"]),
            new("role", "Role", false, ["role", "title", "jobtitle", "position", "staffrole", "type", "stafftype"]),
        ],
        "assets" => [new("asset", "Asset ID", true, ["assetid", "assettag", "assetnumber", "assetno", "asset", "tagnumber", "tagid", "tag", "id"])],
        "devices" => DeviceColumns,
        _ => throw new RefusedException("Pick what the list holds."),
    };

    /// <summary>The best guess at which column is which.</summary>
    public static Dictionary<string, string> GuessColumns(string kind, TableFile file)
    {
        static string Plain(string s) => Regex.Replace(s, "[^A-Za-z0-9]", "").ToLowerInvariant();
        var guess = new Dictionary<string, string>();
        foreach (var c in ListColumns(kind))
            guess[c.Name] = c.Names.Select(n => file.Columns.FirstOrDefault(x => Plain(x) == n && !guess.ContainsValue(x))).FirstOrDefault(x => x != null) ?? "";
        if (kind == "assets" && guess["asset"] == "") guess["asset"] = file.Columns.FirstOrDefault(x => Plain(x).Contains("asset")) ?? "";
        if (kind == "devices")
            foreach (var part in new[] { "asset", "serial", "student" })
                if (guess[part] == "") guess[part] = file.Columns.FirstOrDefault(x => Plain(x).Contains(part) && !guess.ContainsValue(x)) ?? "";
        if (guess.GetValueOrDefault("name", "") != "") guess["first"] = guess["last"] = "";
        return guess;
    }

    public ListPlan PlanList(string kind, TableFile file, IReadOnlyDictionary<string, string> columns, bool replace)
    {
        foreach (var c in ListColumns(kind)) if (c.Required && columns.GetValueOrDefault(c.Name, "") == "") throw new RefusedException($"Pick the column with the {c.Label}.");
        return kind switch { "students" => PlanStudents(file, columns), "staff" => PlanStaff(file, columns, replace), "devices" => PlanDevices(file, columns), _ => PlanAssets([.. file.Rows.Select(r => Words.Clean(file.Cell(r, columns["asset"])))], replace) };
    }

    static string Some(IReadOnlyCollection<string> list) => string.Join(", ", list.Take(5)) + (list.Count > 5 ? ", ..." : "");
    static string Many(int n, string one, string more) => $"{n.ToString("N0", CultureInfo.InvariantCulture)} {(n == 1 ? one : more)}";
    static string NameIn(TableFile f, string[] r, IReadOnlyDictionary<string, string> c) =>
        OneLine(c.GetValueOrDefault("name", "") != "" ? f.Cell(r, c["name"]) : $"{f.Cell(r, c.GetValueOrDefault("first", ""))} {f.Cell(r, c.GetValueOrDefault("last", ""))}");

    // ------------------------------------------------------------ students

    /// <summary>The file replaces the student list. Whoever isn't in it is off the list, and keeps any device they have until it is checked in.</summary>
    ListPlan PlanStudents(TableFile file, IReadOnlyDictionary<string, string> col)
    {
        string C(string name) => col.GetValueOrDefault(name, "");
        var people = _cn.Rows("SELECT id, external_id, kind, name, grade, grade_from, homeroom, email, active FROM person").ToDictionary(r => r[1], StringComparer.OrdinalIgnoreCase);
        var take = new Dictionary<string, (string Name, string Grade, string From, string Homeroom, string Email)>(StringComparer.OrdinalIgnoreCase);
        var bad = new List<string>(); var differ = new List<string>(); int blank = 0, twice = 0;
        foreach (var r in file.Rows)
        {
            var id = Words.Clean(file.Cell(r, C("id"))); var name = NameIn(file, r, col);
            if (id == "") { blank++; continue; }
            if (!Regex.IsMatch(id, Settings.StudentIdPattern) || people.GetValueOrDefault(id)?[2] == "staff") { bad.Add(id); continue; }
            if (take.TryGetValue(id, out var first)) { twice++; if (first.Name != name) differ.Add($"{id} ({first.Name} / {name})"); continue; }
            // What the file doesn't say stays as it was.
            var old = people.GetValueOrDefault(id); var grade = file.Cell(r, C("grade"));
            take[id] = (name, C("grade") == "" ? old?[4] ?? "" : grade, C("grade") == "" ? old?[5] ?? "" : grade == "" ? "" : "CSV", C("homeroom") == "" ? old?[6] ?? "" : file.Cell(r, C("homeroom")), file.Cell(r, C("email")) is { Length: > 0 } mail ? mail : old?[7] ?? "");
        }
        if (take.Count == 0) throw new RefusedException($"No student IDs were found in '{C("id")}'.{(bad.Count == 0 ? "" : $" {Many(bad.Count, "value doesn't", "values don't")} look like one, for example {Some(bad)}.")}");

        var now = people.Values.Where(p => p[2] == "student" && p[8] == "1").ToList();
        var gone = now.Where(p => !take.ContainsKey(p[1])).ToList(); var goneIds = gone.Select(p => p[1]).ToHashSet(StringComparer.OrdinalIgnoreCase);
        var added = take.Keys.Count(k => !(people.GetValueOrDefault(k) is { } p && p[2] == "student" && p[8] == "1"));
        var holding = TaggedDevices().Where(d => d.Holder != null && goneIds.Contains(d.Holder.PersonKey)).Select(d => $"{d.Holder} has {d.Asset}").ToList();
        var assets = _cn.Rows("SELECT asset_id FROM asset_id").Select(r => r[0]).Where(take.ContainsKey).ToList();
        var noName = take.Values.Count(t => t.Name == "");

        var notes = new List<string>();
        if (blank > 0) notes.Add($"{Many(blank, "row has", "rows have")} no student ID and will be skipped.");
        if (bad.Count > 0) notes.Add($"{Many(bad.Count, "ID doesn't", "IDs don't")} look like student IDs and will be skipped: {Some(bad)}.");
        if (twice > 0) notes.Add($"{Many(twice, "row repeats", "rows repeat")} an ID that came before; the first is kept.{(differ.Count == 0 ? "" : $" {differ.Count} of them have DIFFERENT names: {Some(differ)}.")}");
        if (noName > 0) notes.Add($"{Many(noName, "student has", "students have")} no name.");
        if (holding.Count > 0) notes.Add($"{Many(holding.Count, "device is", "devices are")} with students who are NOT in this file: {Some(holding)}. They stay checked out, and People lists them under Left with a device.");
        if (assets.Count > 0) notes.Add($"{Many(assets.Count, "student ID is", "student IDs are")} also asset IDs: {Some(assets)}. Scanning one reads as the asset tag. Type the student's name instead.");
        // Half the list gone is more likely the wrong file.
        var half = now.Count >= 20 && gone.Count > now.Count / 2;
        if (half) notes.Insert(0, $"{gone.Count} of the {now.Count} students on the list now are not in this file. Check it is the whole list.");
        return new(take.Count, $"{Many(take.Count, "student", "students")}: {added} new, {take.Count - added} on the list already, {gone.Count} no longer on it. This replaces the current list of {now.Count}.", notes, half || bad.Count > 0 || differ.Count > 0 || holding.Count > 0 || assets.Count > 0, () =>
        {
            Backup(true);
            using var c = new Change(this, _cn);
            foreach (var (id, t) in take)
                if (people.TryGetValue(id, out var p)) c.Bulk("UPDATE person SET kind = 'student', name = ?2, grade = ?3, grade_from = ?4, homeroom = ?5, email = ?6, active = 1 WHERE id = ?1", long.Parse(p[0]), t.Name == "" ? p[3] : t.Name, Null(t.Grade), Null(t.From), Null(t.Homeroom), Null(t.Email));
                else c.Bulk("INSERT INTO person(kind, external_id, name, grade, grade_from, homeroom, email, active) VALUES('student', ?1, ?2, ?3, ?4, ?5, ?6, 1)", id, t.Name, Null(t.Grade), Null(t.From), Null(t.Homeroom), Null(t.Email));
            foreach (var p in gone) c.Bulk("UPDATE person SET active = 0 WHERE id = ?1", long.Parse(p[0]));
            c.Log("students.imported", null, null, $"{take.Count} students, {added} new, {gone.Count} off the list");
            c.Commit(); Load();
            return new("STUDENT LIST IMPORTED", $"{Many(take.Count, "student", "students")}: {added} new, {gone.Count} no longer on the list.", "ok");
        });
    }

    static string? Null(string s) => s == "" ? null : s;

    // ------------------------------------------------------------ staff

    /// <summary>"Jane.Doe@District.org", "mailto:..." and "&lt;...&gt;" as jane.doe@district.org; "" when it isn't an email address.</summary>
    static string StaffEmail(string text) => Regex.Match(text.Trim(), @"^(?:mailto:)?<?\s*([^@\s<>,;]+@[^@\s<>,;]+\.[^@\s<>,;]+?)\s*>?$", RegexOptions.IgnoreCase) is { Success: true } m ? m.Groups[1].Value.TrimEnd('.').ToLowerInvariant() : "";

    /// <summary>A student's account is never staff.</summary>
    bool IsStudentEmail(string email)
    {
        var at = email.IndexOf('@');
        if (_people.GetValueOrDefault(email[..at]) is { Staff: false } && (Settings.StudentEmailDomain == "" || email[(at + 1)..].Equals(Settings.StudentEmailDomain, StringComparison.OrdinalIgnoreCase))) return true;
        return _cn.Scalar("SELECT 1 FROM person WHERE kind = 'student' AND active = 1 AND email = ?1 COLLATE NOCASE", email) != null;
    }

    ListPlan PlanStaff(TableFile file, IReadOnlyDictionary<string, string> col, bool replace)
    {
        string C(string name) => col.GetValueOrDefault(name, "");
        var now = _cn.Rows("SELECT p.id, p.external_id, p.name, b.name, p.role, p.active, EXISTS (SELECT 1 FROM checkout c WHERE c.person_id = p.id AND c.ended_at IS NULL) FROM person p LEFT JOIN building b ON b.id = p.building_id WHERE p.kind = 'staff'").ToDictionary(r => r[1], StringComparer.OrdinalIgnoreCase);
        var take = new Dictionary<string, (string Name, string School, string Role)>(StringComparer.OrdinalIgnoreCase);
        var bad = new List<string>(); var students = new List<string>(); int twice = 0, added = 0, changed = 0;
        foreach (var r in file.Rows)
        {
            var raw = file.Cell(r, C("email")); if (raw == "") continue;
            var mail = StaffEmail(raw);
            if (mail == "") { bad.Add(raw); continue; }
            if (IsStudentEmail(mail)) { students.Add(mail); continue; }
            if (take.ContainsKey(mail)) { twice++; continue; }
            var old = now.GetValueOrDefault(mail) is { } o && o[5] == "1" ? o : null;
            var name = NameIn(file, r, col); if (name == "") name = old?[2] ?? mail;
            var t = (name, C("school") == "" ? old?[3] ?? "" : file.Cell(r, C("school")), C("role") == "" ? old?[4] ?? "" : file.Cell(r, C("role")));
            if (old == null) added++; else if (t != (old[2], old[3], old[4])) changed++;
            take[mail] = t;
        }
        if (take.Count == 0) throw new RefusedException($"No staff email addresses were found in '{C("email")}'.{(bad.Count == 0 ? "" : $" For example: {Some(bad)}.")}");
        var others = replace ? now.Values.Where(p => p[5] == "1" && !take.ContainsKey(p[1])).ToList() : [];
        var kept = others.Where(p => p[6] == "1").ToList(); var gone = others.Except(kept).ToList();

        var notes = new List<string>();
        if (bad.Count > 0) notes.Add($"{Many(bad.Count, "row is", "rows are")} not an email address and will be skipped: {Some(bad)}.");
        if (students.Count > 0) notes.Add($"{Many(students.Count, "row is a student's account", "rows are students' accounts")} and will be skipped.");
        if (twice > 0) notes.Add($"{Many(twice, "row repeats", "rows repeat")} an email that came before; the first is kept.");
        if (kept.Count > 0) notes.Add($"{Many(kept.Count, "person", "people")} not in this file still have a device, so they stay: {Some([.. kept.Select(p => p[2])])}.");
        return new(take.Count, $"{Many(take.Count, "staff member", "staff members")}: {added} new, {changed} changed, {take.Count - added - changed} the same{(replace ? $", {gone.Count} taken off the list" : ". Anyone not in the file stays on the list")}.", notes, bad.Count > 0 || students.Count > 0, () =>
        {
            Backup(true);
            using var c = new Change(this, _cn);
            foreach (var (mail, t) in take) StaffRow(c, mail, t.Name, t.School, t.Role);
            foreach (var p in gone) c.Bulk("UPDATE person SET active = 0 WHERE id = ?1", long.Parse(p[0]));
            c.Log("staff.imported", null, null, $"{take.Count} staff, {added} new, {gone.Count} off the list");
            c.Commit(); Load();
            return new("STAFF LIST IMPORTED", $"{Many(take.Count, "staff member", "staff members")}: {added} new, {changed} changed{(gone.Count == 0 ? "" : $", {gone.Count} taken off the list")}.", "ok");
        });
    }

    void StaffRow(Change c, string mail, string name, string school, string role)
    {
        object? place = null;
        if (school != "" && (place = _cn.Scalar("SELECT id FROM building WHERE name = ?1 COLLATE NOCASE", school)) == null)
        {
            c.Bulk("INSERT INTO building(name, listed) VALUES(?1, 0)", school);
            place = _cn.Scalar("SELECT id FROM building WHERE name = ?1", school);
        }
        c.Bulk("INSERT INTO person(kind, external_id, name, building_id, role, email, active) VALUES('staff', ?1, ?2, ?3, ?4, ?1, 1) ON CONFLICT(external_id) DO UPDATE SET kind = 'staff', name = ?2, building_id = ?3, role = ?4, active = 1", mail, name, place, Null(role));
    }

    public Result AddStaff(string email, string name, string school, string role)
    {
        var mail = StaffEmail(email); name = OneLine(name);
        if (mail == "") throw new RefusedException($"'{email.Trim()}' isn't an email address.");
        if (IsStudentEmail(mail)) throw new RefusedException($"{mail} is a student's account, not staff.");
        if (name == "") throw new RefusedException("Type their name.");
        var known = _people.ContainsKey(mail);
        using var c = new Change(this, _cn);
        StaffRow(c, mail, name, OneLine(school), OneLine(role));
        c.Log("staff.saved", null, (long)_cn.Scalar("SELECT id FROM person WHERE external_id = ?1", mail)!, mail, name);
        c.Commit(); Load();
        return new(known ? "STAFF MEMBER CHANGED" : "STAFF MEMBER ADDED", $"{name} ({mail}) {(known ? "is changed" : "is on the staff list. Devices can be handed out to them")}.", "ok");
    }

    // ------------------------------------------------------------ asset IDs

    /// <summary>LSV-00100 and up (New-SequenceIds).</summary>
    public ListPlan PlanSequence(string prefix, string start, string digits, string count, bool replace)
    {
        prefix = Words.Clean(prefix);
        if (!long.TryParse(start, NumberStyles.None, CultureInfo.InvariantCulture, out var from) || !int.TryParse(digits, NumberStyles.None, CultureInfo.InvariantCulture, out var wide) || !int.TryParse(count, NumberStyles.None, CultureInfo.InvariantCulture, out var n)) throw new RefusedException("Start, digits and how many are whole numbers.");
        if (n is < 1 or > 100_000) throw new RefusedException("How many must be between 1 and 100,000.");
        if (wide > 12) throw new RefusedException("Digits must be between 0 and 12.");
        if (from > 999_999_999_999) throw new RefusedException("The start number is too big.");
        return PlanAssets([.. Enumerable.Range(0, n).Select(i => prefix + (from + i).ToString(CultureInfo.InvariantCulture).PadLeft(wide, '0'))], replace);
    }

    /// <summary>Adds asset IDs to the end of the list. Replacing takes the unused ones off first; one that is on a device stays on it.</summary>
    ListPlan PlanAssets(IReadOnlyList<string> given, bool replace)
    {
        var ids = given.Where(x => x != "").Distinct(StringComparer.OrdinalIgnoreCase).ToList();
        var bad = ids.Where(x => x.Length > 40 || x.Any(ch => ch is < ' ' or > '~')).ToList(); ids = [.. ids.Except(bad)];
        if (ids.Count == 0) throw new RefusedException("No asset IDs were found.");
        var known = _cn.Rows("SELECT asset_id, pool_order FROM asset_id").ToDictionary(r => r[0], r => r[1], StringComparer.OrdinalIgnoreCase);
        var tagged = _cn.Rows("SELECT asset_id FROM tag WHERE ended_at IS NULL").Select(r => r[0]).ToHashSet(StringComparer.OrdinalIgnoreCase);
        var free = FreeIds().Select(f => f.Asset).ToHashSet(StringComparer.OrdinalIgnoreCase);
        var added = ids.Where(x => known.GetValueOrDefault(x, "") == "").ToList(); var on = ids.Count(tagged.Contains);
        var gone = replace ? free.Except(ids, StringComparer.OrdinalIgnoreCase).ToList() : [];
        var people = ids.Where(_people.ContainsKey).ToList();
        var left = (replace ? 0 : free.Count) + ids.Count(x => !tagged.Contains(x) && (replace || !free.Contains(x)));

        var notes = new List<string>();
        if (bad.Count > 0) notes.Add($"{Many(bad.Count, "value", "values")} can't go on a barcode label and will be skipped: {Some(bad)}.");
        if (on > 0) notes.Add($"{Many(on, "ID is", "IDs are")} on a device already and stay on it.");
        if (gone.Count > 0) notes.Add($"{Many(gone.Count, "unused ID", "unused IDs")} on the list now will come off it: {Some(gone)}.");
        if (people.Count > 0) notes.Add($"{Many(people.Count, "ID is", "IDs are")} also a student's ID: {Some(people)}. Scanning that card would read as the asset tag.");
        if (added.Count == 0 && !replace) throw new RefusedException("All of these are on the list already.");
        return new(ids.Count, $"{Many(ids.Count, "asset ID", "asset IDs")}, {ids[0]} to {ids[^1]}: {added.Count} new. That leaves {left.ToString("N0", CultureInfo.InvariantCulture)} to use.", notes, bad.Count > 0 || gone.Count > 0 || people.Count > 0, () =>
        {
            Backup(true);
            using var c = new Change(this, _cn);
            var next = 1 + Convert.ToInt64(_cn.Scalar("SELECT coalesce(max(pool_order), 0) FROM asset_id"), CultureInfo.InvariantCulture);
            foreach (var x in gone) c.Bulk("UPDATE asset_id SET pool_order = NULL WHERE asset_id = ?1", x);
            // Replacing: in the file's order, after everything there was.
            foreach (var x in replace ? ids : added) c.Bulk("INSERT INTO asset_id(asset_id, pool_order) VALUES(?1, ?2) ON CONFLICT(asset_id) DO UPDATE SET pool_order = ?2", x, next++);
            c.Log("asset-ids.added", null, null, $"{added.Count} new{(replace ? $", {gone.Count} taken off" : "")}", $"{ids[0]} to {ids[^1]}");
            c.Commit();
            return new("ASSET IDS ADDED", $"{added.Count} new, {NextId().Left.ToString("N0", CultureInfo.InvariantCulture)} left to use. Next: {NextId().Next}.", "ok");
        });
    }
}
