using Ats.Data;

namespace Ats.Core;

/// <summary>Refused because the device belongs to another school. The desk offers to move it here.</summary>
public sealed class ElsewhereException(Device device, string here, string covers) : RefusedException($"{device.Asset} belongs to {device.Building}, and this station is working at {covers}. Move it to {here} first.")
{
    public Device Device => device;
}

/// <summary>
/// The school this station is working at (PLANS.md, one building per station). Anything can be found and looked at,
/// wherever it belongs, and audits take everything. Changing a device, and handing one to a student, is only for this
/// school's own. What has no school recorded counts as being here.
/// </summary>
public sealed partial class Station
{
    /// <summary>Its name, or "" when none has been picked: then nothing is limited.</summary>
    public string Here => Settings.School == 0 ? "" : _cn.Scalar("SELECT name FROM building WHERE id = ?1 AND listed = 1", Settings.School) as string ?? "";

    public void WorkAt(string school) => Settings.School = Office && Here != "" ? throw new RefusedException(ItDoesThat) : (long)(_cn.Scalar("SELECT id FROM building WHERE name = ?1 AND listed = 1", school) ?? throw new RefusedException($"'{school}' is not one of the schools."));

    // ------------------------------------------------------------ the schools a tech covers (PLANS.md, schools I cover)

    const string CoversKey = "covers.";
    (string Key, List<(long Id, string Name)> Schools)? _covers;

    /// <summary>
    /// The schools being worked at: the ones the signed-in tech covers, or else the one picked at the start. A front office
    /// has only its own. Empty when none has been picked: then nothing is limited. Here is one of them, for new things.
    /// </summary>
    public IReadOnlyList<string> Covers => [.. CoverSchools().Select(s => s.Name)];

    /// <summary>"FES", "FES and AMHS", "AMHS, FES and NHS".</summary>
    public string CoversText => Covers is { Count: > 1 } all ? $"{string.Join(", ", all.Take(all.Count - 1))} and {all[^1]}" : Here;

    /// <summary>The ones the signed-in tech picked, kept with their sign-in. Empty: none picked (or nobody signed in).</summary>
    public IReadOnlyList<string> TechCovers() => SignedIn == "" || Office ? [] : [.. Picked(SignedIn).Select(s => s.Name)];

    List<(long Id, string Name)> Picked(string email)
    {
        var ids = (_cn.Scalar("SELECT value FROM setting WHERE key = ?1", CoversKey + email.ToLowerInvariant()) as string ?? "").Split(',', StringSplitOptions.RemoveEmptyEntries).Select(t => long.TryParse(t, out var n) ? n : 0).Where(n => n > 0).ToHashSet();
        return ids.Count == 0 ? [] : [.. _cn.Rows("SELECT id, name FROM building WHERE listed = 1 ORDER BY name").Select(r => (long.Parse(r[0]), r[1])).Where(b => ids.Contains(b.Item1))];
    }

    List<(long Id, string Name)> CoverSchools()
    {
        // Looked at for every row of a list: worked out again only when something could have changed it.
        var key = $"{SignedIn}|{Settings.School}|{Office}|{LastEvent}|{_coversChanged}";
        if (_covers is { } c && c.Key == key) return c.Schools;
        var picked = Office ? [] : SignedIn == "" ? [] : Picked(SignedIn);
        var here = Here;
        var list = picked.Count > 0 ? picked : here == "" ? [] : [(Settings.School, here)];
        _covers = (key, list);
        return list;
    }
    int _coversChanged;

    /// <summary>The signed-in tech covers these schools from now on, on any computer. Here becomes one of them.</summary>
    public Result SetCovers(IEnumerable<string> schools)
    {
        if (Office) throw new RefusedException(ItDoesThat);
        var all = _cn.Rows("SELECT id, name FROM building WHERE listed = 1").ToDictionary(r => r[1], r => long.Parse(r[0]), StringComparer.OrdinalIgnoreCase);
        var want = schools.Select(s => s.Trim()).Where(s => s != "").Distinct(StringComparer.OrdinalIgnoreCase).ToList();
        if (want.Count == 0) throw new RefusedException("Pick at least one school.");
        if (want.Find(s => !all.ContainsKey(s)) is { } unknown) throw new RefusedException($"'{unknown}' is not one of the schools.");
        var ids = want.Select(s => all[s]).ToList();
        if (SignedIn == "")
        {
            // Nobody to keep it for: this computer works at one school, as before.
            if (ids.Count > 1) throw new RefusedException("Sign in to cover more than one school: they are kept with your Google account.");
            Settings.School = ids[0];
        }
        else
        {
            _cn.Run("INSERT INTO setting(key, value) VALUES(?1, ?2) ON CONFLICT(key) DO UPDATE SET value = ?2", CoversKey + SignedIn.ToLowerInvariant(), string.Join(',', ids));
            if (!ids.Contains(Settings.School)) Settings.School = ids[0];
        }
        _coversChanged++;
        var names = Covers;
        return new($"WORKING AT: {CoversText}", names.Count == 1
            ? $"Hand out and Check in take {names[0]}'s devices, and the lists show those. A search still finds everything."
            : $"Hand out, Check in and the rest take the devices and students of {CoversText}, and the lists show all of them. New devices and carts go to {Here} unless you pick another. A search still finds everything.", "info");
    }

    bool Other(string school) => school != "" && CoverSchools() is { Count: > 0 } covers && !covers.Exists(c => c.Name.Equals(school, StringComparison.OrdinalIgnoreCase));

    /// <summary>AtOther for many people at once: the schools and OUs are read once, not once a person.</summary>
    Func<Person, bool> AtOtherTest()
    {
        var covers = CoverSchools();
        if (covers.Count == 0) return _ => false;
        var ous = SchoolOus();
        return p => !p.Staff && p.Ou != "" && SchoolByOu(ous, p.Ou) is { Length: > 0 } s && !covers.Exists(c => c.Name.Equals(s, StringComparison.OrdinalIgnoreCase));
    }
    public bool AtOther(Device d) => d.Building != "" && Other(d.Building);
    public bool AtOther(PersonRow p) => !p.Staff && Other(p.Building);
    /// <summary>Staff can be handed a device at any school.</summary>
    public bool AtOther(Person p) => !p.Staff && Other(SchoolOf(p));

    /// <summary>For a query on device d: only what is at the schools being worked at, or has no school.</summary>
    string HereSql() => CoverSchools() is { Count: > 0 } covers ? $" AND (d.building_id IS NULL OR d.building_id IN ({string.Join(',', covers.Select(c => c.Id))}))" : "";

    /// <summary>A student's school: the one whose OU their Google account is in (Get-StudentSchoolName). "" when that isn't known.</summary>
    public string SchoolOf(Person p) => p.Staff || p.Ou == "" ? "" : SchoolByOu(SchoolOus(), p.Ou);

    List<(string School, string Ou)> SchoolOus() =>
        [.. _cn.Rows("SELECT name, student_ou FROM building WHERE student_ou <> '' UNION ALL SELECT b.name, o.ou FROM building_ou o JOIN building b ON b.id = o.building_id WHERE o.ou <> ''").Select(r => (r[0], r[1].TrimEnd('/')))];

    /// <summary>The deepest one that holds it (Find-SchoolByOu).</summary>
    static string SchoolByOu(List<(string School, string Ou)> ous, string ou) => ou == "" ? "" :
        ous.Where(o => ou.Equals(o.Ou, StringComparison.OrdinalIgnoreCase) || ou.StartsWith(o.Ou + "/", StringComparison.OrdinalIgnoreCase)).OrderByDescending(o => o.Ou.Length).Select(o => o.School).FirstOrDefault() ?? "";

    void NeedHere(Person p)
    {
        if (AtOther(p)) throw new RefusedException($"{p} is at {SchoolOf(p)}, and this station is working at {CoversText}. A student who has moved here has to be moved in Google, and in the student list, first.");
    }

    /// <summary>A device from another school belongs here from now on.</summary>
    public Result MoveHere(Device device)
    {
        var d = GetDevice(device.Id); var here = Here;
        if (!AtOther(d)) throw new RefusedException(here == "" ? "Pick the school this station is working at first." : $"{d.Asset} is not at another school.");
        using var c = new Change(this, _cn);
        BuildingStep(c, d, here);
        if (d.Held) ReleaseStep(c, d, $"moved to {here}: SolarWinds was put right");
        c.Commit();
        return new($"MOVED {d.Asset}", $"{d.Tagged} belongs to {here} now. It was at {d.Building}.{(d.Cart == "" ? "" : $" It is still listed in {d.Cart}.")}", "ok", c.Id);
    }
}
