using System.Globalization;
using Ats.Data;

namespace Ats.Core;

/// <summary>Students and staff: what each has and had, and who needs nothing (34-NoDevice.ps1, 23-Reports.ps1).</summary>
public sealed partial class Station
{
    public static readonly string[] NoDeviceReasons = ["Uses their own device", "Family opted out", "Online or home school", "Not attending yet", "Shares a sibling's device"];

    const string PersonSql = """
        SELECT p.id, p.external_id, p.name, p.kind = 'staff', p.active, p.grade, p.homeroom, b.name,
          (SELECT group_concat(coalesce(t.asset_id, d.serial), ', ') FROM checkout c JOIN device d ON d.id = c.device_id LEFT JOIN tag t ON t.device_id = d.id AND t.ended_at IS NULL WHERE c.person_id = p.id AND c.ended_at IS NULL AND c.kind = 'assigned'),
          (SELECT group_concat(coalesce(t.asset_id, d.serial), ', ') FROM checkout c JOIN device d ON d.id = c.device_id LEFT JOIN tag t ON t.device_id = d.id AND t.ended_at IS NULL WHERE c.person_id = p.id AND c.ended_at IS NULL AND c.kind = 'loan'),
          n.reason, p.ou
        FROM person p LEFT JOIN building b ON b.id = p.building_id LEFT JOIN no_device n ON n.person_id = p.id

        """;

    List<PersonRow> ReadPeople(string where, params object?[] args)
    {
        var ous = SchoolOus();
        return [.. _cn.Rows(PersonSql + where, args).Select(r => new PersonRow(long.Parse(r[0]), r[1].StartsWith("no-id:", StringComparison.Ordinal) ? "no ID" : r[1], r[2], r[3] == "1", r[4] == "1",
        int.TryParse(r[5], NumberStyles.None, CultureInfo.InvariantCulture, out var g) ? g.ToString(CultureInfo.InvariantCulture) : r[5], r[6], r[7] != "" || r[3] == "1" ? r[7] : SchoolByOu(ous, r[11]), r[8], r[9], r[10]))];
    }

    /// <summary>Everybody on the list now, and anybody who has left and still has a device.</summary>
    public List<PersonRow> PeopleRows() => ReadPeople("WHERE (p.active = 1 AND p.kind <> 'unknown') OR EXISTS (SELECT 1 FROM checkout c WHERE c.person_id = p.id AND c.ended_at IS NULL) ORDER BY p.name COLLATE NOCASE, p.external_id");

    public PersonRow GetPerson(long id) => ReadPeople("WHERE p.id = ?1", id) is [var p] ? p : throw new RefusedException("That person is not in the records.");

    /// <summary>Every device they have had, the newest first (Get-StudentDeviceHistory). A hand-out that was undone isn't one.</summary>
    public List<HadDevice> Had(long personId) => [.. _cn.Rows("""
        SELECT d.id, coalesce((SELECT x.asset_id FROM tag x WHERE x.device_id = d.id AND x.started_at <= c.started_at ORDER BY x.started_at DESC LIMIT 1), (SELECT x.asset_id FROM tag x WHERE x.device_id = d.id ORDER BY x.started_at LIMIT 1)), d.serial,
          c.kind = 'loan', c.started_at, c.started_by, c.ended_at, c.ended_by, c.note, c.end_note, c.return_reason
        FROM checkout c JOIN device d ON d.id = c.device_id WHERE c.person_id = ?1 AND coalesce(c.end_reason, '') <> 'undone' ORDER BY c.ended_at IS NOT NULL, c.started_at DESC, c.id DESC
        """, personId).Select(r => new HadDevice(long.Parse(r[0]), r[1], r[2], r[3] == "1", r[4], r[5], r[6], r[7], string.Join("; ", new[] { r[8], r[9] }.Where(x => x != "")), r[10], r[9]))];

    /// <summary>The repairs of their devices, the newest first.</summary>
    public List<Repair> RepairsOf(long personId) => ReadRepairs("WHERE r.person_id = ?1 ORDER BY r.opened_at DESC", personId);

    /// <summary>Marks a student as not needing a device (with why), or as needing one again (""). A device can still be handed to them.</summary>
    public Result SetNoDevice(long personId, string reason)
    {
        var p = GetPerson(personId); reason = OneLine(reason);
        if (p.Staff) throw new RefusedException("Only students are listed as needing a device.");
        if (reason == p.NoDevice) throw new RefusedException(reason == "" ? $"{p.Name} is not marked." : $"{p.Name} is marked with that already.");
        using var c = new Change(this, _cn);
        if (reason == "") c.Delete("no_device", p.Id);
        else if (p.NoDevice != "") c.Set("no_device", p.Id, ("reason", reason), ("at", c.At), ("operator", Operator));
        else c.Insert("no_device", ("person_id", p.Id), ("reason", reason), ("at", c.At), ("operator", Operator));
        c.Log(reason == "" ? "no-device.needs" : "no-device.skip", null, p.Id, reason);
        c.Commit();
        return new(reason == "" ? "NEEDS A DEVICE" : "DOESN'T NEED ONE", reason == "" ? $"{p.Name} ({p.Key}) counts as needing a device again." : $"{p.Name} ({p.Key}) doesn't need a device: {reason}. Handing one out later still works.", "ok", c.Id);
    }
}
