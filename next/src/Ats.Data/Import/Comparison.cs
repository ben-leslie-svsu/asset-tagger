using Microsoft.Data.Sqlite;

namespace Ats.Data.Import;

/// <param name="Private">Its keys or values name people: only counted in the report.</param>
public sealed record Check(string Topic, int Station, int Database, List<Difference> Differences, bool Private);
public sealed record Difference(string Key, string? Station, string? Database, bool Explained);

/// <summary>
/// Compares the finished database, read with SQL, with what the station shows
/// for the same records (StationView), one asset ID at a time.
/// </summary>
public sealed class Comparison
{
    const string Now = " FROM tag t JOIN device d ON d.id = t.device_id ";
    const string Current = " WHERE t.ended_at IS NULL ";

    readonly SqliteConnection _cn;
    readonly HashSet<(string, string)> _explained;
    public List<Check> Checks { get; } = [];
    public bool Matches => Checks.TrueForAll(c => c.Differences.TrueForAll(d => d.Explained));

    Comparison(SqliteConnection cn, IEnumerable<Problem> problems)
    {
        _cn = cn;
        _explained = problems.Where(p => p.Severity == Severity.Fix && p.Topic != "")
            .SelectMany(p => new[] { (p.Topic, p.Asset.ToUpperInvariant()), (p.Topic, p.Also.ToUpperInvariant()) }).Where(k => k.Item2 != "").ToHashSet();
    }

    public static Comparison Run(LegacyRecords rec, StationView st, SqliteConnection cn, IEnumerable<Problem> problems)
    {
        var c = new Comparison(cn, problems);
        c.Devices(st);
        c.OtherRecords(st);
        c.History(rec);
        return c;
    }

    void Devices(StationView st)
    {
        var tagged = st.TagSerial.Keys.ToList();
        // What the station holds against an asset ID that is on no device isn't in its list either.
        // The importer reports those (Severity.Fix), so they are compared too where it matters.
        Compare(Topics.Tags, st.TagSerial.Select(p => (p.Key, p.Value.Trim())), "SELECT t.asset_id, d.serial" + Now + Current);
        Compare(Topics.Holders, st.Issued.Select(p => (p.Key, p.Value.StudentId.Trim())),
            "SELECT t.asset_id, CASE p.kind WHEN 'unknown' THEN '' ELSE p.external_id END" + Now +
            "JOIN checkout c ON c.device_id = d.id AND c.ended_at IS NULL AND c.kind = 'assigned' JOIN person p ON p.id = c.person_id" + Current, true);
        Compare(Topics.Loans, st.Loans.Select(p => (p.Key, $"{p.Value.StudentId.Trim()}, due {p.Value.DueUtc}")),
            "SELECT t.asset_id, CASE p.kind WHEN 'unknown' THEN '' ELSE p.external_id END || ', due ' || ifnull(c.due_at,'')" + Now +
            "JOIN checkout c ON c.device_id = d.id AND c.ended_at IS NULL AND c.kind = 'loan' JOIN person p ON p.id = c.person_id" + Current, true);
        Compare(Topics.Conditions, tagged.Select(a => (a, st.ConditionOf(a))).Where(p => p.Item2 != ""),
            "SELECT t.asset_id, d.condition" + Now + Current + "AND d.condition <> 'InService'");
        Compare(Topics.Spares, st.Returned.Where(a => st.TagSerial.ContainsKey(a) && !st.Issued.ContainsKey(a)).Select(a => (a, "spare")),
            "SELECT t.asset_id, 'spare'" + Now + Current + "AND d.returned = 1 AND NOT EXISTS (SELECT 1 FROM checkout c WHERE c.device_id = d.id AND c.ended_at IS NULL AND c.kind = 'assigned')");
        Compare(Topics.Flags, st.Flagged.Where(p => st.TagSerial.ContainsKey(p.Key)).Select(p => (p.Key, p.Value)),
            "SELECT t.asset_id, d.flag_note" + Now + Current + "AND d.flag_note IS NOT NULL", true);
        Compare(Topics.Loaners, st.LoanerPool.Select(p => (p.Key, p.Value)),
            "SELECT t.asset_id, b.name" + Now + "LEFT JOIN building b ON b.id = d.loaner_building_id" + Current + "AND d.is_loaner = 1");
        Compare(Topics.Missing, st.Missing.Select(a => (a, "missing")), "SELECT t.asset_id, 'missing'" + Now + "JOIN missing m ON m.device_id = d.id AND m.ended_at IS NULL" + Current);
        Compare(Topics.Carts, st.CartByAsset.Where(p => st.Carts.ContainsKey(p.Value.CartId)).Select(p => (p.Key, $"{p.Value.CartId} slot {p.Value.Slot}")),
            "SELECT t.asset_id, c.code || ' slot ' || ifnull(s.slot, 0)" + Now + "JOIN cart_slot s ON s.device_id = d.id JOIN cart c ON c.id = s.cart_id" + Current);
        Compare(Topics.Buildings, tagged.Select(a => (a, st.SchoolOf(a))).Where(p => p.Item2 != ""), "SELECT t.asset_id, b.name" + Now + "JOIN building b ON b.id = d.building_id" + Current);
        Compare(Topics.Types, tagged.Select(a => (a, st.TypeOf(a))), "SELECT t.asset_id, d.type" + Now + Current);
        Compare(Topics.Repairs, st.Repairs.Values.Where(r => r.Open).Select(r => (r.AssetId.Trim(), "in repair")).DistinctBy(p => p.Item1, StringComparer.OrdinalIgnoreCase),
            "SELECT DISTINCT t.asset_id, 'in repair'" + Now + "JOIN repair r ON r.device_id = d.id AND r.closed_at IS NULL" + Current);
    }

    void OtherRecords(StationView st)
    {
        Compare("Repairs, details", st.Repairs.Select(p => (p.Key, $"{p.Value.State}|{p.Value.Ticket}|{p.Value.Problem}|{p.Value.Warranty}|{p.Value.LoanerBack}|{st.LastSerial.GetValueOrDefault(p.Value.Loaner.Trim(), "")}")),
            "SELECT r.key, CASE WHEN r.closed_at IS NOT NULL THEN r.outcome WHEN r.ready_at IS NOT NULL THEN 'Ready' ELSE 'In repair' END || '|' || r.ticket || '|' || r.problem || '|' ||" +
            " iif(r.warranty,'True','False') || '|' || iif(r.loaner_back,'True','False') || '|' || ifnull((SELECT serial FROM device WHERE id = r.loaner_device_id), '') FROM repair r", true);
        Compare("Students", st.Students.Select(p => (p.Key, $"{p.Value.Name}|{p.Value.Grade}|{p.Value.Homeroom}|{p.Value.Email}|{p.Value.Ou}")),
            "SELECT external_id, name || '|' || ifnull(grade,'') || '|' || ifnull(homeroom,'') || '|' || ifnull(email,'') || '|' || ifnull(ou,'') FROM person WHERE kind = 'student' AND active = 1", true);
        Compare("Staff", st.Staff.Select(p => (p.Key, $"{p.Value.Name}|{p.Value.Homeroom}")), "SELECT external_id, name || '|' || ifnull(role,'') FROM person WHERE kind = 'staff' AND active = 1", true);
        Compare("Students needing no device", st.NoDevice.Select(p => (p.Key, p.Value)), "SELECT p.external_id, n.reason FROM no_device n JOIN person p ON p.id = n.person_id", true);
        Compare("Carts", st.Carts.Select(p => (p.Key, $"{p.Value.Name}|{p.Value.School}|{p.Value.Ou}|{p.Value.Slots}")),
            "SELECT c.code, c.name || '|' || ifnull(b.name,'') || '|' || ifnull(c.ou,'') || '|' || c.slots FROM cart c LEFT JOIN building b ON b.id = c.building_id");
        Compare("Asset ID list", st.Pool.Select((a, i) => (a, $"{i + 1}")), "SELECT asset_id, pool_order FROM asset_id WHERE pool_order IS NOT NULL");
        Compare("Next free asset ID", st.NextId == "" ? [] : [("next", st.NextId)],
            "SELECT 'next', asset_id FROM asset_id a WHERE pool_order = (SELECT min(pool_order) FROM asset_id x WHERE x.hold IS NULL AND NOT EXISTS (SELECT 1 FROM tag t WHERE t.asset_id = x.asset_id AND t.ended_at IS NULL)" +
            " AND NOT EXISTS (SELECT 1 FROM old_list_waiting o WHERE o.asset_id = x.asset_id))");
        Compare(Topics.Old, st.OldByAsset.Select(a => (a, "asset ID")).Concat(st.OldBySerial.Select(s => ("serial " + s, "serial"))),
            "SELECT ifnull(asset_id, 'serial ' || serial), iif(asset_id IS NULL, 'serial', 'asset ID') FROM old_list_waiting");
        Compare("Import follow-ups", st.FollowUps.Select(k => (k, "")), "SELECT asset_text || '|' || serial_text, '' FROM import_followup");
        Compare("Waiting for Google", st.GooglePending.Select(a => (a.Trim(), "")), "SELECT payload ->> 'AssetID', '' FROM outbox WHERE target = 'google' AND state = 'held'");
        Compare("Waiting for SolarWinds", st.SolarWindsPending.Select(a => (a, "")), "SELECT payload ->> 'AssetID', '' FROM outbox WHERE target = 'solarwinds' AND state = 'held'");
    }

    /// <summary>Every row of every log is in the history, under the same asset ID.</summary>
    void History(LegacyRecords rec)
    {
        var logs = LegacyFiles.Specs.Where(s => s.Event != null).ToList();
        Compare("History, by asset ID", logs.SelectMany(s => rec.Rows(s.Name)).Select(r => r["AssetID"].Trim()).Where(a => a != "")
                .GroupBy(a => a, StringComparer.OrdinalIgnoreCase).Select(g => (g.Key, $"{g.Count()} entries")),
            "SELECT trim(data ->> 'AssetID'), count(*) || ' entries' FROM event WHERE action NOT IN ('google.waiting','solarwinds.waiting') AND trim(ifnull(data ->> 'AssetID','')) <> '' GROUP BY trim(data ->> 'AssetID') COLLATE NOCASE");
        Compare("Rows kept, by file", rec.All.Select(f => (f.Name, $"{f.Rows.Count} rows")).Where(p => p.Item2 != "0 rows"),
            "SELECT file, count(*) || ' rows' FROM legacy_row WHERE line > 0 GROUP BY file");
    }

    void Compare(string topic, IEnumerable<(string Key, string Value)> station, string sql, bool isPrivate = false)
    {
        var a = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (var (k, v) in station) if (k != "") a[k] = v;
        var b = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (var r in _cn.Rows(sql)) b[r[0]] = r[1];
        var diffs = new List<Difference>();
        foreach (var k in a.Keys.Union(b.Keys, StringComparer.OrdinalIgnoreCase).Order(StringComparer.OrdinalIgnoreCase))
        {
            a.TryGetValue(k, out var x); b.TryGetValue(k, out var y);
            if (x != null && y != null && x.Equals(y, StringComparison.OrdinalIgnoreCase)) continue;
            diffs.Add(new(k, x, y, _explained.Contains((topic, k.ToUpperInvariant())) ||
                // Follows from another one: no tag, so nothing else either; or somebody has it, so it isn't a spare.
                (y == null && _explained.Contains((Topics.Tags, k.ToUpperInvariant()))) || (topic == Topics.Spares && _explained.Contains((Topics.Holders, k.ToUpperInvariant())))));
        }
        Checks.Add(new(topic, a.Count, b.Count, diffs, isPrivate));
    }
}
