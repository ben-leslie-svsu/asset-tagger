using System.Globalization;
using Ats.Data;

namespace Ats.Core;

/// <summary>One thing scanned in an audit, as it was then. Now: what the records say of it today.</summary>
public sealed record AuditRow(long Id, string At, long? DeviceId, string Asset, string Serial, string StudentId, string Who, string AtStation, IReadOnlyList<string> Flags, string LabelCheck, string By);

/// <summary>
/// Audits: a pile of devices is scanned, and whatever doesn't add up is flagged (24-Audit.ps1). An audit is saved as it
/// goes and changes nothing about a device, except that it has been seen. What Google says of each comes with step 4.
/// </summary>
public sealed partial class Station
{
    public static readonly (string Key, string Text)[] AuditKinds =
        [("", "Nothing: just look up what is scanned"), ("Grade", "Devices handed out to grades"), ("Homeroom", "Devices handed out to homerooms"), ("School", "Every device at a school")];

    /// <summary>What it is called: its name, or when it was made.</summary>
    public static string AuditTitle(ScanList a) => a.Info.Name != "" ? a.Info.Name : a.Info.Started != "" ? $"Audit {Words.LocalTime(a.Info.Started)}" : a.Key;

    List<Expected> AuditExpected(string kind, IReadOnlyList<string> values)
    {
        if (kind == "") return [];
        var what = AuditKinds.FirstOrDefault(k => k.Key == kind).Text ?? throw new RefusedException("Pick what it should find.");
        if (values.Count == 0) throw new RefusedException($"Tick the {kind.ToLowerInvariant()}s this audit covers.");
        // In somebody's hands: a device they were supposed to hand in is not expected in the room.
        if (kind != "School") return [.. CollectionExpected(kind, values).Where(e => e.Out == "Handed out")];
        return [.. TaggedDevices().Where(d => values.Contains(d.Building, StringComparer.OrdinalIgnoreCase) && !d.Gone && d.Condition != "Decommissioned")
            .Select(d => new Expected(d.Asset, d.Serial, d.Holder?.PersonKey ?? "", d.Holder?.Name ?? "", d.Building, d.Status))];
    }

    /// <summary>A new audit. Returns its ID beside what to say.</summary>
    public (long Id, Result Result) StartAudit(string name, string kind = "", IReadOnlyList<string>? values = null)
    {
        values = kind == "" ? [] : values ?? [];
        var expected = AuditExpected(kind, values);
        if (kind != "" && expected.Count == 0) throw new RefusedException("There is no device to expect there.");
        using var c = new Change(this, _cn);
        var (id, key) = NewList(c, "audit", new(OneLine(name), kind, values, "", c.At, Operator, expected));
        c.Log("audit.started", null, null, OneLine(name), key);
        c.Commit();
        return (id, new($"AUDIT: {AuditTitle(GetList("audit", id))}", $"Scan each device. {(kind == "" ? "" : $"{expected.Count:N0} expected. ")}Anything that doesn't add up is flagged. Nothing is changed.", "info"));
    }

    /// <summary>Says what an audit should find, or changes that, part way through.</summary>
    public Result SetExpected(long auditId, string name, string kind, IReadOnlyList<string> values)
    {
        var a = GetList("audit", auditId);
        values = kind == "" ? [] : values;
        var expected = AuditExpected(kind, values);
        if (kind != "" && expected.Count == 0) throw new RefusedException("There is no device to expect there.");
        using var c = new Change(this, _cn);
        c.Set("scan_list", auditId, ("data", System.Text.Json.JsonSerializer.Serialize(a.Info with { Name = OneLine(name), Kind = kind, Values = values, Expected = expected })));
        c.Log("audit.expected", null, null, kind == "" ? "nothing" : $"{expected.Count} devices", a.Key);
        c.Commit();
        return new("AUDIT CHANGED", kind == "" ? "It doesn't expect any particular devices now." : $"It expects {expected.Count:N0} {(expected.Count == 1 ? "device" : "devices")} now: {AuditMissing(GetList("audit", auditId)).Count:N0} not scanned yet.", "info");
    }

    /// <summary>A device scanned twice in one audit shows once, as it was scanned last (Read-AuditFile).</summary>
    public List<AuditRow> AuditRows(long id) => [.. _cn.Rows("""
        SELECT r.id, r.at, r.device_id, json_extract(r.data, '$.AssetID'), json_extract(r.data, '$.Serial'), json_extract(r.data, '$.StudentID'), p.name, json_extract(r.data, '$.AtStation'), json_extract(r.data, '$.Flags'), json_extract(r.data, '$.LabelCheck'), r.operator
        FROM scan_list_row r LEFT JOIN person p ON p.external_id = json_extract(r.data, '$.StudentID') AND json_extract(r.data, '$.StudentID') <> '' WHERE r.scan_list_id = ?1 ORDER BY r.id DESC
        """, id).Select(r => new AuditRow(long.Parse(r[0]), r[1], r[2] == "" ? null : long.Parse(r[2]), r[3], r[4], r[5], r[6], r[7], [.. r[8].Split(';', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)], r[9], r[10]))
        .DistinctBy(r => r.Asset != "" ? "A" + r.Asset.ToUpperInvariant() : "S" + r.Serial.ToUpperInvariant())];

    /// <summary>The expected devices nobody has scanned, by asset ID or serial (Get-AuditMissing).</summary>
    public List<Expected> AuditMissing(ScanList audit)
    {
        var seen = AuditRows(audit.Id).SelectMany(r => new[] { r.Asset, r.Serial }).Where(x => x != "").ToHashSet(StringComparer.OrdinalIgnoreCase);
        return [.. audit.Info.Expected.Where(e => !seen.Contains(e.AssetId) && !seen.Contains(e.Serial))];
    }

    /// <summary>What doesn't add up about a device that is here, in the hand, in a few words each.</summary>
    List<string> AuditFlags(ScanList audit, Device d)
    {
        var f = new List<string>();
        if (d.Gone) f.Add($"REPORTED {d.LostOrStolen.ToUpperInvariant()}");
        if (d.Condition is "Decommissioned" or "InRepair" or "NotCollected") f.Add($"Marked {Words.Condition(d.Condition).ToLowerInvariant()}");
        if (d.MissingSince != "") f.Add("Was marked missing");
        if (d.Flag != "") f.Add("Exception at its last check-in");
        if (AtOther(d)) f.Add($"Belongs to {d.Building}");
        if (audit.Info.Expected.Count > 0 && !audit.Info.Expected.Any(e => e.AssetId.Equals(d.Asset, StringComparison.OrdinalIgnoreCase) || e.Serial.Equals(d.Serial, StringComparison.OrdinalIgnoreCase))) f.Add("Not expected in this audit");
        f.AddRange(JamfAuditFlags(d));
        return f;
    }

    static string AtStation(Device d) => d.Holder is { Loan: true } ? "On loan" : string.Join(", ", new[] { d.Holder != null ? "Handed out" : "", d.InService ? d.Holder == null && d.Returned ? "Spare" : "" : Words.Condition(d.Condition), d.Cart == "" ? "" : $"Cart {d.Cart}" }.Where(x => x != "")) is { Length: > 0 } s ? s : "Available";

    /// <summary>A device has been seen: it counts as audited (Add-MaintenanceRow, Audited).</summary>
    void SeenStep(Change c, Device d, string where) { MaintenanceStep(c, d, "Audited", where); c.Log("audited", d, null, where); }

    /// <summary>
    /// Adds what was scanned. Device: null for something not in the records. Label: with a label check, the device its
    /// label belongs to, which should be this one.
    /// </summary>
    public Result Audit(ScanList audit, Device? device, string scanned, Device? label = null)
    {
        var d = device == null ? null : GetDevice(device.Id);
        var flags = d == null ? ["Not tagged here"] : AuditFlags(audit, d);
        var wrong = label != null && label.Id != d?.Id;
        if (wrong) flags.Insert(0, $"Wrong label: {label!.Asset} belongs to serial {label.Serial}{(d == null ? "" : $", and this device is {d.Asset}")}");
        var old = AuditRows(audit.Id).Find(r => d != null ? r.DeviceId == d.Id : r.DeviceId == null && r.Serial.Equals(scanned, StringComparison.OrdinalIgnoreCase));
        if (old != null) return new("ALREADY SCANNED", $"{(d == null ? scanned : d.Tagged)} is in this audit already. Nothing was added.", "warn");
        var student = d?.Holder is { Loan: false } h ? h.PersonKey : "";
        using var c = new Change(this, _cn);
        if (d != null) SeenStep(c, d, AuditTitle(audit)); else c.Log("audited", null, null, AuditTitle(audit), scanned);
        ListRowStep(c, audit.Id, d?.Id, ("Operator", Operator), ("AssetID", d?.Asset ?? ""), ("Serial", d?.Serial ?? scanned), ("StudentID", student), ("AtStation", d == null ? "Not tagged here" : AtStation(d)),
            ("Flags", string.Join("; ", flags)), ("LabelCheck", label == null ? "" : wrong ? $"WRONG ({label.Asset})" : "OK"));
        c.Commit();
        var where = d == null ? "It is not in the records." : d.Holder is { } w ? $"{(w.Loan ? "On loan to" : "With")} {w}." : $"{AtStation(d)}.";
        return new(wrong ? $"WRONG LABEL {label!.Asset}" : flags.Count > 0 ? $"CHECK {d?.Asset ?? scanned}" : $"{d!.Asset} IS FINE",
            $"{(d == null ? $"'{scanned}'" : d.Tagged)}: {where}{(label != null && !wrong ? " The label is on the right device." : "")}{(flags.Count == 0 ? "" : $" Flagged: {string.Join("; ", flags)}.")}", flags.Count > 0 ? "warn" : "ok", c.Id);
    }

    // ------------------------------------------------------------ over time

    /// <summary>What changed between two audits of the same place (Compare-Audits).</summary>
    public List<(string What, AuditRow Row, string Detail)> CompareAudits(long before, long after)
    {
        static string Key(AuditRow r) => (r.Asset != "" ? "A" + r.Asset : "S" + r.Serial).ToUpperInvariant();
        static string Said(AuditRow r) => $"{r.AtStation}{(r.StudentId == "" ? "" : $" to {(r.Who == "" ? r.StudentId : $"{r.Who} ({r.StudentId})")}")}";
        var a = AuditRows(before).OrderBy(r => r.Asset, StringComparer.OrdinalIgnoreCase).ToDictionary(Key); var b = AuditRows(after).OrderBy(r => r.Asset, StringComparer.OrdinalIgnoreCase).ToDictionary(Key);
        var list = a.Where(x => !b.ContainsKey(x.Key)).Select(x => ("Not found the second time", x.Value, Said(x.Value))).ToList();
        list.AddRange(b.Where(x => !a.ContainsKey(x.Key)).Select(x => ("New the second time", x.Value, Said(x.Value))));
        foreach (var (k, x) in a)
            if (b.TryGetValue(k, out var y) && (Said(x) != Said(y) || !x.Flags.SequenceEqual(y.Flags)))
                list.Add(("Changed", y, string.Join("; ", new[] { Said(x) == Said(y) ? "" : $"was {Said(x)}, now {Said(y)}", x.Flags.SequenceEqual(y.Flags) ? "" : $"flags were {(x.Flags.Count == 0 ? "none" : string.Join(", ", x.Flags))}, now {(y.Flags.Count == 0 ? "none" : string.Join(", ", y.Flags))}" }.Where(t => t != ""))));
        return list;
    }

    /// <summary>When anything was last recorded for each device, and when it was last seen in an audit (Get-LastTouches).</summary>
    Dictionary<long, (string Touch, string Audit)> LastTouches() => _cn.Rows("""
        SELECT device_id, max(at), max(CASE WHEN audited THEN at END) FROM (
          SELECT device_id, at, 0 AS audited FROM event WHERE device_id IS NOT NULL AND action <> 'undo'
          UNION ALL SELECT device_id, at, type = 'Audited' FROM maintenance
          UNION ALL SELECT device_id, at, 0 FROM sync_log WHERE device_id IS NOT NULL
        ) GROUP BY device_id
        """).ToDictionary(r => long.Parse(r[0]), r => (r[1], r[2]));

    string DaysAgo(int days) => Now.UtcDateTime.AddDays(-days).ToString("yyyy-MM-ddTHH:mm:ssZ", CultureInfo.InvariantCulture);
}
