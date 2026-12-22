using Ats.Data;

namespace Ats.Core;

/// <summary>Refused because the device belongs to another school. The desk offers to move it here.</summary>
public sealed class ElsewhereException(Device device, string here) : RefusedException($"{device.Asset} belongs to {device.Building}, and this station is working at {here}. Move it to {here} first.")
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

    static bool Other(string school, string here) => here != "" && school != "" && !school.Equals(here, StringComparison.OrdinalIgnoreCase);
    public bool AtOther(Device d) => d.Building != "" && Other(d.Building, Here);
    public bool AtOther(PersonRow p) => !p.Staff && Other(p.Building, Here);
    /// <summary>Staff can be handed a device at any school.</summary>
    public bool AtOther(Person p) => !p.Staff && Other(SchoolOf(p), Here);

    /// <summary>For a query on device d: only what is here, or has no school.</summary>
    string HereSql() => Here == "" ? "" : $" AND (d.building_id IS NULL OR d.building_id = {Settings.School})";

    /// <summary>A student's school: the one whose OU their Google account is in (Get-StudentSchoolName). "" when that isn't known.</summary>
    public string SchoolOf(Person p) => p.Staff || p.Ou == "" ? "" : SchoolByOu(SchoolOus(), p.Ou);

    List<(string School, string Ou)> SchoolOus() =>
        [.. _cn.Rows("SELECT name, student_ou FROM building WHERE student_ou <> '' UNION ALL SELECT b.name, o.ou FROM building_ou o JOIN building b ON b.id = o.building_id WHERE o.ou <> ''").Select(r => (r[0], r[1].TrimEnd('/')))];

    /// <summary>The deepest one that holds it (Find-SchoolByOu).</summary>
    static string SchoolByOu(List<(string School, string Ou)> ous, string ou) => ou == "" ? "" :
        ous.Where(o => ou.Equals(o.Ou, StringComparison.OrdinalIgnoreCase) || ou.StartsWith(o.Ou + "/", StringComparison.OrdinalIgnoreCase)).OrderByDescending(o => o.Ou.Length).Select(o => o.School).FirstOrDefault() ?? "";

    void NeedHere(Person p)
    {
        if (AtOther(p)) throw new RefusedException($"{p} is at {SchoolOf(p)}, and this station is working at {Here}. A student who has moved here has to be moved in Google, and in the student list, first.");
    }

    /// <summary>A device from another school belongs here from now on.</summary>
    public Result MoveHere(Device device)
    {
        var d = GetDevice(device.Id); var here = Here;
        if (!AtOther(d)) throw new RefusedException(here == "" ? "Pick the school this station is working at first." : $"{d.Asset} is not at another school.");
        using var c = new Change(this, _cn);
        BuildingStep(c, d, here);
        c.Commit();
        return new($"MOVED {d.Asset}", $"{d.Tagged} belongs to {here} now. It was at {d.Building}.{(d.Cart == "" ? "" : $" It is still listed in {d.Cart}.")}", "ok", c.Id);
    }
}
