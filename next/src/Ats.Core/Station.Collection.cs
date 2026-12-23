using System.Globalization;
using System.Text.Json;
using Ats.Data;

namespace Ats.Core;

/// <summary>A device a list expects. Out: "Handed out" or "Not returned" on a collection day, or what an audit knew of it.</summary>
public sealed record Expected(string AssetId, string Serial, string StudentId, string Name, string Group, string Out);

/// <summary>
/// What a collection day or an audit is: its name, and which devices it expects, fixed when that is chosen. Kept as
/// JSON with the station's own names (collection-*.json), so an old one reads the same.
/// </summary>
public sealed record ListInfo(string Name, string Kind, IReadOnlyList<string> Values, string Reason, string Started, string By, IReadOnlyList<Expected> Expected);

/// <summary>A collection day or an audit. Key: its name in the records ("audit-20261221-140000").</summary>
public sealed record ScanList(long Id, string Key, ListInfo Info);

public sealed record ListProgress(int Total, int Back, IReadOnlyList<(string Group, int Expected, int Back)> Groups, IReadOnlyList<(Expected Item, bool Back)> Items)
{
    public int Left => Total - Back;
    public override string ToString() => $"{Back:N0} of {Total:N0} back ({(Total == 0 ? 0 : 100L * Back / Total)}%), {Left:N0} still out.";
}

/// <summary>One device scanned on a collection day.</summary>
public sealed record CollectionScan(long Id, string At, long? DeviceId, string Asset, string Serial, string StudentId, string Result, string By);

/// <summary>
/// Collection days: getting devices back from a group (35-Collection.ps1). Who is expected is fixed when it starts; how
/// far along it is comes from the records each time, so a device checked in some other way counts too.
/// </summary>
public sealed partial class Station
{
    public static readonly (string Key, string Text)[] CollectionKinds =
    [
        ("Grade", "Grades"), ("Homeroom", "Homerooms"), ("Old", "Old devices still out: students with two, and Not returned"), ("All", "Everyone with a device"),
    ];

    /// <summary>The homerooms there are, in order.</summary>
    public List<string> Homerooms() => [.. PeopleRows().Where(p => !p.Staff && p.Active && !AtOther(p) && p.Homeroom.Trim() != "").Select(p => p.Homeroom.Trim()).Distinct(StringComparer.OrdinalIgnoreCase).OrderBy(Words.Natural, StringComparer.OrdinalIgnoreCase)];

    /// <summary>Puts K before 1, and 2 before 10.</summary>
    static string GroupOrder(string group) => group.StartsWith("Grade ", StringComparison.Ordinal) ? (char.IsAsciiDigit(group[6]) ? "1" : "0") + Words.Natural(group) : "2" + group;

    // ------------------------------------------------------------ lists of scans

    static readonly JsonSerializerOptions Lenient = new() { PropertyNameCaseInsensitive = true };

    /// <summary>The newest first.</summary>
    public List<ScanList> ScanLists(string kind) => [.. _cn.Rows("SELECT id, name, data FROM scan_list WHERE kind = ?1 ORDER BY name DESC", kind).Select(r => new ScanList(long.Parse(r[0]), r[1], ReadInfo(r[1], r[2])))];

    public ScanList GetList(string kind, long id) => _cn.Rows("SELECT id, name, data FROM scan_list WHERE kind = ?1 AND id = ?2", kind, id).Select(r => new ScanList(long.Parse(r[0]), r[1], ReadInfo(r[1], r[2]))).FirstOrDefault()
        ?? throw new RefusedException(kind == "audit" ? "That audit is not in the records." : kind == "recycle" ? "That recycling list is not in the records." : "That collection is not in the records.");

    static ListInfo ReadInfo(string key, string json)
    {
        // An audit from the old station is only its scans: it is called after when it was made.
        var started = key.Length > 15 && DateTime.TryParseExact(key[^15..], "yyyyMMdd-HHmmss", CultureInfo.InvariantCulture, DateTimeStyles.AssumeLocal, out var t) ? Utc(t) : "";
        var none = new ListInfo("", "", [], "", started, "", []);
        if (json == "") return none;
        try
        {
            using var doc = JsonDocument.Parse(json); var o = doc.RootElement;
            string Get(string name) => o.TryGetProperty(name, out var v) ? v.ValueKind == JsonValueKind.String ? v.GetString()! : v.ValueKind == JsonValueKind.Number ? v.GetRawText() : "" : "";
            // PowerShell writes a list of one as the one thing, now and then.
            IEnumerable<JsonElement> Many(string name) => !o.TryGetProperty(name, out var v) || v.ValueKind == JsonValueKind.Null ? [] : v.ValueKind == JsonValueKind.Array ? v.EnumerateArray() : new[] { v }.AsEnumerable();
            return new(Get("Name"), Get("Kind"), [.. Many("Values").Select(v => v.ToString())], Get("Reason"), Get("Started") is { Length: > 0 } s ? s : started, Get("By"),
                [.. Many("Expected").Select(e => e.Deserialize<Expected>(Lenient)).OfType<Expected>().Select(e => new Expected(e.AssetId ?? "", e.Serial ?? "", e.StudentId ?? "", e.Name ?? "", e.Group ?? "", e.Out ?? ""))]);
        }
        catch (Exception e) when (e is JsonException or InvalidOperationException) { return none; }
    }

    (long Id, string Key) NewList(Change c, string kind, ListInfo info)
    {
        var at = Now.LocalDateTime; string key;
        do { key = $"{kind}-{at.ToString("yyyyMMdd-HHmmss", CultureInfo.InvariantCulture)}"; at = at.AddSeconds(1); } while (_cn.Scalar("SELECT 1 FROM scan_list WHERE kind = ?1 AND name = ?2", kind, key) != null);
        return (c.Insert("scan_list", ("kind", kind), ("name", key), ("data", JsonSerializer.Serialize(info))), key);
    }

    /// <summary>One scan in a list, in the station's own columns.</summary>
    void ListRowStep(Change c, long list, long? device, params (string Name, string Value)[] cells) =>
        c.Insert("scan_list_row", ("scan_list_id", list), ("device_id", device), ("at", c.At), ("operator", Operator), ("data", JsonSerializer.Serialize(new[] { ("ScannedUtc", c.At) }.Concat(cells).ToDictionary(x => x.Item1, x => x.Item2))));

    // ------------------------------------------------------------ who is expected

    static string GroupOf(PersonRow? p) => p is { Staff: true } ? "Staff" : $"{(p == null || p.Grade == "" ? "No grade" : $"Grade {p.Grade}")}{(p == null || p.Homeroom.Trim() == "" ? "" : $" / {p.Homeroom.Trim()}")}";

    /// <summary>The devices of this school that should come back (Get-CollectionExpected). Values: the grades or homerooms.</summary>
    public List<Expected> CollectionExpected(string kind, IReadOnlyList<string> values)
    {
        var people = ReadPeople("").ToDictionary(p => p.Id);
        var want = values.Select(v => v.Trim()).ToHashSet(StringComparer.OrdinalIgnoreCase);
        bool In(PersonRow? p) => kind is "All" or "Old" || (p is { Staff: false } && want.Contains(kind == "Grade" ? p.Grade : p.Homeroom.Trim()));
        var list = new List<Expected>();
        foreach (var g in ReadDevices("WHERE t.id IS NOT NULL AND c.kind = 'assigned' ORDER BY c.started_at, c.id").GroupBy(d => d.Holder!.PersonId))
        {
            var p = people.GetValueOrDefault(g.Key);
            if (!In(p)) continue;
            // Somebody on the staff may well have two: that isn't an old one left behind.
            var devices = kind != "Old" ? [.. g] : p is { Staff: true } ? [] : g.SkipLast(1).ToList();
            list.AddRange(devices.Where(d => !Other(d.Building)).Select(d => new Expected(d.Asset, d.Serial, d.Holder!.PersonKey, d.Holder.Name, GroupOf(p), "Handed out")));
        }
        // A bulk swap checked these off, and the student still has them.
        var last = _cn.Rows("SELECT c.device_id, c.person_id FROM checkout c JOIN device d ON d.id = c.device_id WHERE d.condition = 'NotCollected' AND c.kind = 'assigned' AND coalesce(c.end_reason, '') <> 'undone' ORDER BY c.started_at, c.id")
            .GroupBy(r => long.Parse(r[0])).ToDictionary(g => g.Key, g => long.Parse(g.Last()[1]));
        foreach (var d in ReadDevices("WHERE t.id IS NOT NULL AND c.id IS NULL AND d.condition = 'NotCollected'"))
        {
            var p = last.TryGetValue(d.Id, out var id) ? people.GetValueOrDefault(id) : null;
            if (kind is "Grade" or "Homeroom" && !In(p) || Other(d.Building)) continue;
            list.Add(new(d.Asset, d.Serial, p?.Key ?? "", p?.Name ?? "", p == null ? "No student" : GroupOf(p), "Not returned"));
        }
        return [.. list.OrderBy(x => GroupOrder(x.Group), StringComparer.OrdinalIgnoreCase).ThenBy(x => x.Name, StringComparer.OrdinalIgnoreCase).ThenBy(x => x.AssetId, StringComparer.OrdinalIgnoreCase)];
    }

    /// <summary>Starts one. Returns its ID beside what to say.</summary>
    public (long Id, Result Result) StartCollection(string name, string kind, IReadOnlyList<string> values, string reason)
    {
        var what = CollectionKinds.FirstOrDefault(k => k.Key == kind).Text ?? throw new RefusedException("Pick who is expected.");
        values = kind is "Grade" or "Homeroom" ? [.. values.Where(v => v.Trim() != "")] : [];
        if (kind is "Grade" or "Homeroom" && values.Count == 0) throw new RefusedException($"Tick the {what.ToLowerInvariant()} to collect from.");
        var expected = CollectionExpected(kind, values);
        if (expected.Count == 0) throw new RefusedException("Nobody in that group has a device out. Nothing to collect.");
        using var c = new Change(this, _cn);
        name = OneLine(name) is { Length: > 0 } n ? n : $"Collection {Now.LocalDateTime.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture)}";
        var (id, _) = NewList(c, "collection", new(name, kind, values, OneLine(reason), c.At, Operator, expected));
        c.Log("collection.started", null, null, $"{expected.Count} expected", name);
        c.Commit();
        return (id, new($"COLLECTING: {name}", $"{expected.Count:N0} {(expected.Count == 1 ? "device" : "devices")} expected back. Scan each one as it comes in. The student isn't scanned.", "info"));
    }

    // ------------------------------------------------------------ how it is going

    public ListProgress Progress(ScanList list)
    {
        // Back: no longer with that student (and not left Not collected by a bulk swap), or no longer Not returned.
        var now = _cn.Rows("SELECT t.asset_id, p.external_id, d.condition FROM tag t JOIN device d ON d.id = t.device_id LEFT JOIN checkout c ON c.device_id = d.id AND c.ended_at IS NULL AND c.kind = 'assigned' LEFT JOIN person p ON p.id = c.person_id WHERE t.ended_at IS NULL")
            .ToDictionary(r => r[0], r => (Who: r[1].StartsWith("no-id:", StringComparison.Ordinal) ? "no ID" : r[1], Condition: r[2]), StringComparer.OrdinalIgnoreCase);
        bool Back(Expected e) => !now.TryGetValue(e.AssetId, out var d) || (e.Out is "Not returned" or "Not collected" ? d.Condition != "NotCollected" : (!d.Who.Equals(e.StudentId, StringComparison.OrdinalIgnoreCase) || d.Who == "") && d.Condition != "NotCollected");   // swapped in bulk later: still not handed in
        var items = list.Info.Expected.Select(e => (Item: e, Back: Back(e))).ToList();
        return new(items.Count, items.Count(i => i.Back), [.. items.GroupBy(i => i.Item.Group).OrderBy(g => GroupOrder(g.Key), StringComparer.OrdinalIgnoreCase).Select(g => (g.Key, g.Count(), g.Count(i => i.Back)))], items);
    }

    public List<CollectionScan> CollectionScans(long id) => [.. _cn.Rows("""
        SELECT id, at, device_id, json_extract(data, '$.AssetID'), json_extract(data, '$.Serial'), json_extract(data, '$.StudentID'), json_extract(data, '$.Result'), operator FROM scan_list_row WHERE scan_list_id = ?1 ORDER BY id DESC
        """, id).Select(r => new CollectionScan(long.Parse(r[0]), r[1], r[2] == "" ? null : long.Parse(r[2]), r[3], r[4], r[5], r[6], r[7]))];

    /// <summary>
    /// One device on collection day (Invoke-CollectionScan): checked in if somebody has it, with the collection's reason,
    /// or made a spare if it was Not returned. The check-in, its reason and the scan are one action, undone as one.
    /// </summary>
    public Result Collect(ScanList list, Device device)
    {
        var d = GetDevice(device.Id); var name = list.Info.Name;
        var on = list.Info.Expected.FirstOrDefault(e => e.AssetId.Equals(d.Asset, StringComparison.OrdinalIgnoreCase));
        var note = on == null ? " It was not on this collection's list." : "";
        using var c = new Change(this, _cn);
        void Row(string student, string result) => ListRowStep(c, list.Id, d.Id, ("AssetID", d.Asset), ("Serial", d.Serial), ("StudentID", student), ("Result", result), ("Operator", Operator));
        if (d.Holder is { Loan: false } h)
        {
            var repair = CheckInAll(c, d, $"collection: {name}");
            if (list.Info.Reason != "") ReasonStep(c, d, h, list.Info.Reason);
            Row(h.PersonKey, "Checked in");
            c.Commit();
            return new($"BACK {d.Asset}", $"{d.Tagged} is checked in from {h}.{(d.Cart == "" ? "" : $" It belongs in {d.Cart}.")}{repair}{note}", on == null ? "warn" : "ok", c.Id);
        }
        if (d is { Holder: null, Condition: "NotCollected" })
        {
            ConditionStep(c, d, "InService", $"collected: {name}");
            c.Set("device", d.Id, ("returned", 1));
            Row(on?.StudentId ?? "", "Collected");
            c.Commit();
            return new($"BACK {d.Asset}", $"{d.Tagged} was not returned; now it's a spare.{note}", on == null ? "warn" : "ok", c.Id);
        }
        var what = d.Holder is { } l ? $"is a loaner, on loan to {l}. It is still on loan" : !d.InService ? $"is {d.ConditionText}" : d.Returned ? "is already a spare" : "was not handed out to anyone";
        Row("", "Already in");
        c.Log("collection.scan", d, null, name);
        c.Commit();
        return new(d.Holder != null ? $"ON LOAN {d.Asset}" : $"ALREADY IN {d.Asset}", $"{d.Tagged} {what}. Nothing changed.", "warn");
    }
}
