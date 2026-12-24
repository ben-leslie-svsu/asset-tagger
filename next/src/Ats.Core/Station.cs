using System.Diagnostics.CodeAnalysis;
using System.Text.RegularExpressions;
using Ats.Data;
using Microsoft.Data.Sqlite;

namespace Ats.Core;

/// <summary>
/// The records and the rules. Every change goes through here, whichever screen asks. This half finds things; the
/// changes are in Station.Actions.cs and Station.Undo.cs. Used by one person at a time.
/// </summary>
public sealed partial class Station : IDisposable
{
    readonly SqliteConnection _cn;
    readonly TimeProvider _clock;
    readonly string _path;
    Dictionary<string, Person> _people;
    int _studentDigits;

    public string Name { get; }
    /// <summary>Where the database is, with the backups beside it.</summary>
    public string Folder => Path.GetDirectoryName(_path)!;
    /// <summary>Who does what is done now: whoever signed in, or the computer's user.</summary>
    public string Operator { get; private set; }
    readonly string _computerUser;
    public Settings Settings { get; private set; }
    public DateTimeOffset Now => _clock.GetUtcNow();
    public IReadOnlyCollection<Person> People => _people.Values;

    /// <summary>Devices the last actions changed, and asset IDs that went on or came off one: what a screen has to draw again.</summary>
    public HashSet<long> Touched { get; } = [];
    public HashSet<string> TouchedIds { get; } = new(StringComparer.OrdinalIgnoreCase);

    public Station(string databasePath, string name, string operatorName, TimeProvider? clock = null)
    {
        (Name, Operator, _computerUser, _clock, _path) = (name, operatorName, operatorName, clock ?? TimeProvider.System, Path.GetFullPath(databasePath));
        _cn = Database.Open(databasePath);
        // Every scan is on the disk before the banner says so.
        _cn.Run("PRAGMA journal_mode = WAL"); _cn.Run("PRAGMA synchronous = FULL");
        Load(); Remember();
    }

    /// <summary>What is kept in memory: the settings and the people.</summary>
    [MemberNotNull(nameof(Settings), nameof(_people))]
    void Load()
    {
        Settings = new(_cn);
        _people = _cn.Rows("""
            SELECT p.id, p.external_id, p.name, p.kind, p.grade, p.homeroom, p.role, b.name, p.ou
            FROM person p LEFT JOIN building b ON b.id = p.building_id WHERE p.active = 1 AND p.kind <> 'unknown'
            """).Select(r => new Person(long.Parse(r[0]), r[1], r[2], r[3] == "staff", r[3] == "staff"
                ? string.Join(", ", new[] { "staff", r[6], r[7] }.Where(x => x != ""))
                : string.Join(", ", new[] { r[4] == "" ? "" : Words.Grade(r[4]), r[5] == "" ? "" : $"homeroom {r[5]}" }.Where(x => x != "")), r[8]))
            .ToDictionary(p => p.Key, StringComparer.OrdinalIgnoreCase);
        // When nearly every student ID is digits of one length, an unknown number of that length is a card the
        // list is missing, not a serial to tag.
        var students = _people.Values.Where(p => !p.Staff).ToList();
        var top = students.Where(p => p.Key.All(char.IsAsciiDigit)).GroupBy(p => p.Key.Length).MaxBy(g => g.Count());
        _studentDigits = 0;
        if (students.Count >= 5 && top != null && top.Count() >= 0.9 * students.Count) _studentDigits = top.Key;
    }

    public void Dispose() => _cn.Dispose();

    // ------------------------------------------------------------ people

    /// <summary>By student ID, a student's email, or a staff member's email. Null when they aren't on the list now (Find-Student).</summary>
    public Person? FindPerson(string text)
    {
        var v = Words.Clean(text);
        if (v == "") return null;
        if (Email().Match(v) is { Success: true } m)
        {
            string id = m.Groups[1].Value, domain = m.Groups[2].Value.TrimEnd('.');
            if (_people.TryGetValue($"{id}@{domain}", out var staff)) return staff;
            v = _people.ContainsKey(id) || LooksLikeStudent(id) || (Settings.StudentEmailDomain != "" && domain.Equals(Settings.StudentEmailDomain, StringComparison.OrdinalIgnoreCase)) ? id : v;
        }
        return _people.GetValueOrDefault(v);
    }

    public bool LooksLikeStudent(string text) => _studentDigits > 0 && text.Length == _studentDigits && text.All(char.IsAsciiDigit);

    /// <summary>
    /// People from what was typed: "Jane Doe (100234)", "100234 Jane Doe", or the start of a name in either order.
    /// Text with a digit is never matched by name, so a serial can't be mistaken for one (Resolve-StudentText).
    /// </summary>
    public IReadOnlyList<Person> MatchPeople(string text)
    {
        var t = Words.Clean(text);
        if (t.Contains('@') && !t.Any(char.IsWhiteSpace) && FindPerson(t) is { } byEmail) return [byEmail];
        if (InBrackets().Match(t) is { Success: true } a && FindPerson(a.Groups[1].Value) is { } picked) return [picked];
        if (IdFirst().Match(t) is { Success: true } b && FindPerson(b.Groups[1].Value) is { } first) return [first];
        if (t.Length < 2 || t.Any(char.IsAsciiDigit)) return [];
        var q = Spaces().Replace(t, " ");
        var hits = new List<Person>(); var exact = new List<Person>();
        foreach (var p in _people.Values)
        {
            var forms = NameForms(p.Name);
            if (forms.Exists(f => f.Equals(q, StringComparison.OrdinalIgnoreCase))) exact.Add(p);
            else if (forms.Exists(f => f.StartsWith(q, StringComparison.OrdinalIgnoreCase))) hits.Add(p);
        }
        return exact.Count == 1 ? exact : [.. exact.Concat(hits).OrderBy(p => p.Name, StringComparer.OrdinalIgnoreCase)];
    }

    /// <summary>What to offer while somebody types: by name as above, or by the start of the ID.</summary>
    public IReadOnlyList<Person> Suggest(string text, int max)
    {
        var t = Words.Clean(text);
        if (t.Length < 2) return [];
        return [.. (t.Any(char.IsAsciiDigit) ? _people.Values.Where(p => p.Key.StartsWith(t, StringComparison.OrdinalIgnoreCase)).OrderBy(p => p.Key, StringComparer.OrdinalIgnoreCase) : (IEnumerable<Person>)MatchPeople(t)).OrderBy(AtOtherTest()).Take(max)];
    }

    /// <summary>Suggest, with the school of each one from another school, as the typing box shows them. The schools are read once.</summary>
    public List<(Person Person, string Elsewhere)> Suggestions(string text, int max)
    {
        var found = Suggest(text, max);
        if (found.Count == 0 || CoverSchools() is not { Count: > 0 } covers) return [.. found.Select(p => (p, ""))];
        var ous = SchoolOus();
        return [.. found.Select(p =>
        {
            var s = p.Staff || p.Ou == "" ? "" : SchoolByOu(ous, p.Ou);
            return (p, s != "" && !covers.Exists(c => c.Name.Equals(s, StringComparison.OrdinalIgnoreCase)) ? s : "");
        })];
    }

    /// <summary>Jane Mary Doe; Mary Doe, Jane; Mary Doe Jane; Doe, Jane Mary; Doe Jane Mary.</summary>
    static List<string> NameForms(string name)
    {
        var w = name.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
        var forms = new List<string>();
        if (w.Length > 0) forms.Add(string.Join(' ', w));
        for (var k = 1; k < w.Length; k++)
        {
            string last = string.Join(' ', w[k..]), rest = string.Join(' ', w[..k]);
            forms.Add($"{last}, {rest}"); forms.Add($"{last} {rest}");
        }
        return forms;
    }

    /// <summary>What somebody has now: their own devices, or the loaners lent to them.</summary>
    public List<Device> DevicesOf(Person p, bool loans = false) =>
        ReadDevices("WHERE c.person_id = ?1 AND c.kind = ?2 ORDER BY t.asset_id", p.Id, loans ? "loan" : "assigned");

    // ------------------------------------------------------------ devices

    // Each look into import_followup is on its own: with an OR, SQLite reads the whole table for every device.
    const string DeviceSql = """
        SELECT d.id AS v_id, d.serial AS v_serial, t.asset_id AS v_asset, d.type AS v_type, b.name AS v_school, d.condition AS v_condition,
          d.condition_note AS v_condition_note, d.condition_at AS v_condition_at, d.condition_by AS v_condition_by, d.returned AS v_returned,
          d.flag_note AS v_flag_note, d.is_loaner AS v_is_loaner, d.hold_note AS v_hold_note,
          c.id AS v_c_id, c.key AS v_c_key, c.person_id AS v_c_person, p.external_id AS v_p_id, p.name AS v_p_name, c.kind AS v_c_kind,
          c.started_at AS v_c_since, c.due_at AS v_c_due, c.lent_from_id AS v_c_from, (SELECT lp.name || ' (' || lp.external_id || ')' FROM person lp WHERE lp.id = c.lent_from_id) AS v_c_from_name, m.started_at AS v_missing_since,
          ct.code AS v_cart, cs.slot AS v_slot, t.label_needed AS v_label_needed, t.started_at AS v_tagged_at, a.pool_order AS v_pool_order,
          CASE WHEN c.id IS NULL THEN coalesce(
            (SELECT f.problem FROM import_followup f WHERE f.asset_text = t.asset_id AND f.asset_text <> '' AND f.needs_hand_out = 1 LIMIT 1),
            (SELECT f.problem FROM import_followup f WHERE f.serial_text = d.serial COLLATE NOCASE AND f.serial_text <> '' AND f.needs_hand_out = 1 LIMIT 1)) END AS v_followup,
          (SELECT max(r.id) FROM repair r WHERE r.device_id = d.id AND r.closed_at IS NULL) AS v_repair
        FROM device d
        LEFT JOIN tag t ON t.device_id = d.id AND t.ended_at IS NULL
        LEFT JOIN asset_id a ON a.asset_id = t.asset_id
        LEFT JOIN building b ON b.id = d.building_id
        LEFT JOIN checkout c ON c.device_id = d.id AND c.ended_at IS NULL
        LEFT JOIN person p ON p.id = c.person_id
        LEFT JOIN missing m ON m.device_id = d.id AND m.ended_at IS NULL
        LEFT JOIN cart_slot cs ON cs.device_id = d.id
        LEFT JOIN cart ct ON ct.id = cs.cart_id

        """;

    List<Device> ReadDevices(string where, params object?[] args) => [.. _cn.Named(DeviceSql + where, args).Select(r => new Device(
        long.Parse(r["v_id"]), r["v_serial"], r["v_asset"], r["v_type"], r["v_school"], r["v_condition"], r["v_condition_note"], r["v_condition_at"], r["v_condition_by"],
        r["v_returned"] == "1", r["v_flag_note"], r["v_is_loaner"] == "1",
        r["v_c_id"] == "" ? null : new(long.Parse(r["v_c_id"]), r["v_c_key"], long.Parse(r["v_c_person"]), r["v_p_id"].StartsWith("no-id:", StringComparison.Ordinal) ? Holder.NoId : r["v_p_id"],
            r["v_p_name"], r["v_c_kind"] == "loan", r["v_c_since"], r["v_c_due"] == "" ? null : r["v_c_due"], r["v_c_from"] == "" ? null : long.Parse(r["v_c_from"]), r["v_c_from_name"]),
        r["v_missing_since"], r["v_cart"] == "" ? "" : r["v_slot"] == "" ? r["v_cart"] : $"{r["v_cart"]} slot {r["v_slot"]}", r["v_followup"], r["v_label_needed"] == "1",
        r["v_tagged_at"], r["v_pool_order"] == "" ? null : long.Parse(r["v_pool_order"]), r["v_repair"] == "" ? null : long.Parse(r["v_repair"]), r["v_hold_note"]))];

    const string ListOrder = "ORDER BY a.pool_order IS NULL, a.pool_order, t.asset_id";

    /// <summary>Every tagged device, in the order of the asset ID list.</summary>
    public List<Device> TaggedDevices() => ReadDevices("WHERE t.id IS NOT NULL " + ListOrder);

    /// <summary>Only these devices, and only the tagged ones: for a screen that shows a few, rather than reading them all.</summary>
    public Dictionary<long, Device> TaggedById(IEnumerable<long> ids)
    {
        var want = ids.Where(i => i > 0).Distinct().ToList();
        return want.Count == 0 ? [] : ReadDevices($"WHERE t.id IS NOT NULL AND d.id IN ({string.Join(',', want)})").ToDictionary(d => d.Id);
    }

    /// <summary>Asset ID to device id for every tagged device, without reading the devices.</summary>
    public Dictionary<string, long> TaggedIds() =>
        _cn.Rows("SELECT asset_id, device_id FROM tag WHERE ended_at IS NULL").ToDictionary(r => r[0], r => long.Parse(r[1]), StringComparer.OrdinalIgnoreCase);

    public Device GetDevice(long id) => ReadDevices("WHERE d.id = ?1", id) is [var d] ? d : throw new RefusedException("That device is not in the records.");

    Device? ByAsset(string asset) => ReadDevices("WHERE t.asset_id = ?1", asset) is [var d] ? d : null;
    Device? BySerial(string serial) => ReadDevices("WHERE d.serial = ?1", serial) is [var d] ? d : null;

    /// <summary>
    /// What was scanned (Resolve-Device): an asset tag, a serial, an asset ID on no device yet, or an older spelling of
    /// an asset ID (MS-26293 for 26293) when just one device has those 5 digits.
    /// </summary>
    public Found Find(string text)
    {
        var v = Words.Clean(text);
        if (v == "") return new(null, "");
        if (ByAsset(v) is { } tagged) return new(tagged, "");
        if (BySerial(Words.CleanSerial(v, Settings)) is { Asset: not "" } serial) return new(serial, "");
        if (UnusedAsset(v) is { Length: > 0 } unused) return new(null, unused);
        if (Words.AssetDigits(v) is { Length: > 0 } digits
            && _cn.Rows("SELECT asset_id FROM tag WHERE ended_at IS NULL AND asset_id LIKE ?1", "%" + digits).Select(r => r[0]).Where(a => Words.AssetDigits(a) == digits).ToList() is [var only])
            return new(ByAsset(only), "");
        return new(null, "");
    }

    /// <summary>An asset ID from the list, or from an old list, that is on no device. "" when it isn't one.</summary>
    string UnusedAsset(string v) => _cn.Scalar("""
        SELECT asset_id FROM asset_id a WHERE a.asset_id = ?1 AND a.pool_order IS NOT NULL AND NOT EXISTS (SELECT 1 FROM tag t WHERE t.asset_id = a.asset_id AND t.ended_at IS NULL)
        UNION SELECT asset_id FROM old_list_waiting WHERE asset_id = ?1 LIMIT 1
        """, v) as string ?? "";

    // An ID an old list has on a device nobody has scanned yet is not free, nor is one on hold.
    const string FreeIdSql = """
        SELECT a.asset_id, a.pool_order, a.hold FROM asset_id a WHERE a.pool_order IS NOT NULL
          AND NOT EXISTS (SELECT 1 FROM tag t WHERE t.asset_id = a.asset_id AND t.ended_at IS NULL)
          AND NOT EXISTS (SELECT 1 FROM old_list_waiting o WHERE o.asset_id = a.asset_id)
        """;

    /// <summary>The asset IDs on no device, in order. One on hold is listed, but never used.</summary>
    public List<FreeId> FreeIds() => [.. _cn.Rows(FreeIdSql + " ORDER BY a.pool_order").Select(r => new FreeId(r[0], long.Parse(r[1]), r[2]))];

    /// <summary>The asset ID the next tagged device gets ("" when there are none), and how many are left.</summary>
    public (string Next, int Left) NextId()
    {
        const string free = FreeIdSql + " AND a.hold IS NULL";
        return (_cn.Scalar(free + " ORDER BY a.pool_order LIMIT 1") as string ?? "", Convert.ToInt32(_cn.Scalar($"SELECT count(*) FROM ({free})")));
    }

    /// <summary>The next device to hand out: the first in the list that is in service, here, and nobody's (Get-NextFreeDevice).</summary>
    public Device? NextFree() => ReadDevices("""
        WHERE t.id IS NOT NULL AND c.id IS NULL AND d.condition = 'InService' AND d.flag_note IS NULL AND d.is_loaner = 0 AND d.type = ?1 COLLATE NOCASE AND m.id IS NULL AND cs.device_id IS NULL
          AND NOT EXISTS (SELECT 1 FROM import_followup f WHERE f.asset_text = t.asset_id AND f.needs_hand_out = 1)
          AND NOT EXISTS (SELECT 1 FROM import_followup f WHERE f.serial_text = d.serial COLLATE NOCASE AND f.needs_hand_out = 1)
        """ + HereSql() + " " + ListOrder + " LIMIT 1", Settings.WorkingType) is [var d] ? d : null;

    public IReadOnlyList<string> Buildings() => [.. _cn.Rows("SELECT name FROM building WHERE listed = 1 ORDER BY name").Select(r => r[0])];

    /// <summary>" Last handed out to Jane Doe (100234), checked in 2026-12-10 8:15 AM." or "".</summary>
    public string LastHolderText(Device d) => LastHandOut(d) is { } h ? $" Last handed out to {h.Name} ({h.Key}){(h.Ended == "" ? "" : $", checked in {Words.LocalTime(h.Ended)}")}." : "";

    (string Key, string Name, string Ended)? LastHandOut(Device d) =>
        _cn.Rows("SELECT p.external_id, p.name, c.ended_at FROM checkout c JOIN person p ON p.id = c.person_id WHERE c.device_id = ?1 AND c.kind = 'assigned' AND (c.end_reason IS NULL OR c.end_reason <> 'undone') ORDER BY c.started_at DESC, c.id DESC LIMIT 1", d.Id)
            .Select(r => ((string, string, string)?)(r[0], r[1], r[2])).FirstOrDefault();

    // ------------------------------------------------------------ history

    /// <summary>Everything that happened to a device, the newest first.</summary>
    public List<TimelineEntry> Timeline(long deviceId, int max = 200) => [.. _cn.Rows("""
        SELECT e.at, e.operator, e.action, e.note, p.name, p.external_id, json_extract(e.data, '$.AssetID'), json_extract(e.data, '$.detail'),
          EXISTS (SELECT 1 FROM event u WHERE u.undoes IS NOT NULL AND u.undoes = coalesce(json_extract(e.data, '$.action'), e.id)), json_extract(e.data, '$.Type'), json_extract(e.data, '$.Reason')
        FROM event e LEFT JOIN person p ON p.id = e.person_id WHERE e.device_id = ?1 ORDER BY e.seq DESC LIMIT ?2
        """, deviceId, max).Select(r => new TimelineEntry(r[0], r[1], Describe(r[2], r[4] == "" ? "" : r[5].StartsWith("no-id:", StringComparison.Ordinal) ? r[4] : $"{r[4]} ({r[5]})", r[6] != "" && r[2].StartsWith("tag.", StringComparison.Ordinal) ? r[6] : r[7], r[9]), r[2] == "return-reason" && r[10] != "" ? r[10] : r[3], r[8] == "1"))];

    static string Describe(string action, string who, string detail, string type) => action switch
    {
        "tag.assigned" => $"Tagged {detail}",
        "tag.void" => $"Untagged {detail}",
        "tag.reprint" => "Label printed again",
        "tag.labelled" => "Label put on",
        "tag.printed" => "Label printed",
        "handout.issued" => $"Handed out to {who}",
        "handout.returned" => $"Checked in from {who}",
        "return-reason" => "Why it came back",
        "condition.spare" => "Back in service",
        "condition.broken" => "Marked broken",
        "condition.decommissioned" => "Decommissioned",
        "condition.inrepair" => "Went for repair",
        "condition.stolen" or "condition.lost" => detail is "lost" or "stolen" ? $"Reported {detail}" : "Reported lost or stolen",
        "loan.out" => $"Lent to {who}",
        "loan.back" => $"Loaner back from {who}",
        "loan.due" => "Loan due date changed",
        "loaner-pool.added" => "Added to the loaners",
        "loaner-pool.removed" => "Taken out of the loaners",
        "missing.missing" => "Marked missing",
        "missing.found" => "Found",
        "device.held" => "Held in ATS (another school's)",
        "device.released" => "No longer held",
        "barcode.known" => "Was held as an unknown barcode",
        "condition.notcollected" => "Not returned",
        "place" => "Location recorded",
        "staged" => detail == "" ? "Set aside for a school" : $"Set aside for {detail}",
        "type" => $"Type set: {(type == "" ? detail : type)}",
        "audited" or "maintenance" when action == "audited" || type == "Audited" => "Seen in an audit",
        "recycle.added" => "Put on a recycling list",
        "recycle.removed" => "Taken off a recycling list",
        "collection.scan" => "Scanned on a collection day",
        "maintenance" => $"Maintenance: {(type == "" ? detail : type)}",
        "maintenance-ticket" => "Maintenance ticket",
        "repair.opened" => who == "" ? "Sent for repair" : $"Sent for repair, for {who}",
        "repair.loaner" => detail == "" ? "A loaner was given for it" : $"Loaner {detail} given for it",
        "repair.loanerback" => detail == "" ? "Its loaner came back" : $"Its loaner {detail} came back",
        "repair.ticket" => "Repair ticket number",
        "repair.warranty" => "Warranty repair",
        "repair.ready" => $"Ready for pickup, for {(who == "" ? "its student" : who)}",
        "repair.dead" => "Can't be repaired: the repair closes when its student is given a new device",
        "repair.closed" => detail == "" ? "Repair finished" : $"Repair finished: {detail}",
        "undo" => detail == "" ? "Undone" : detail,
        "it.update" => "IT's records",
        "share.kept" => "The front office did this too, and it was not used",
        _ when action.StartsWith("cart.", StringComparison.Ordinal) => (action == "cart.in" ? "Put in " : "Taken out of ") + (detail == "" ? "a cart" : detail),
        _ => action,
    };

    [GeneratedRegex(@"^(?:mailto:)?<?\s*([^@\s<>]+)@([^\s<>]+?)\s*>?$", RegexOptions.IgnoreCase)] private static partial Regex Email();
    [GeneratedRegex(@"\(([^()\s]+)\)$")] private static partial Regex InBrackets();
    [GeneratedRegex(@"^(\S+)\s+\D")] private static partial Regex IdFirst();
    [GeneratedRegex(@"\s+")] private static partial Regex Spaces();
}
