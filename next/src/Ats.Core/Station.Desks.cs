using System.Globalization;
using System.Text.Json;
using System.Text.Json.Nodes;
using Ats.Data;
using Microsoft.Data.Sqlite;

namespace Ats.Core;

/// <summary>One change to one row, with keys in place of row numbers (they differ between desks). K: the row's key as it was.</summary>
sealed record DeskOp(string T, List<JsonElement> K, string O, Dictionary<string, JsonElement>? Was, Dictionary<string, JsonElement>? Now);
/// <summary>One action done at one desk, row by row. Steps: it can be undone (not a whole list at once).</summary>
sealed record DeskCard(string Id, string At, string Desk, bool Steps, List<DeskOp> Ops);
/// <summary>What one desk sent up in one go, in the order it was done. Live: from a live database, not a practice copy.</summary>
sealed record DeskBatch(int V, string Desk, List<DeskCard> Cards, bool Live = false);
/// <summary>A change as it is in this database, to take it back.</summary>
sealed record DeskRaw(string T, long Row, string O, string? Old, string? New);

/// <summary>A file in the group's folder. Created: Drive's own time for it, which puts every desk's files in one order.</summary>
public sealed record DeskFile(string Id, string Name, string Created)
{
    public string Order => $"{Created}|{Name}";
}

/// <summary>Something done here that wasn't used: another desk got there first.</summary>
public sealed record DeskNotUsed(long Id, string At, string By, string What, string Why);

/// <summary>How this desk stands with its group.</summary>
public sealed record DeskState(bool On, string Folder, string Me, int Waiting, string SyncedAt, int NotUsed, int Desks);

/// <summary>
/// Tech desks: two or more back-office computers that keep one set of records between them, with none of them the main one.
/// Every change to the shared records is caught row by row (triggers), put in a card with keys in place of row numbers,
/// and sent up to a folder in the shared drive. Every desk does every card in the one order Drive's times give them.
/// A card that no longer fits when its turn comes is not done on any desk: the first to reach the folder wins.
/// What was done here and hasn't come back in that order yet is taken back while earlier cards from other desks are
/// done, and then done again on top.
/// </summary>
public sealed partial class Station
{
    /// <summary>The records every desk keeps the same, parents before what belongs to them.</summary>
    internal static readonly string[] DeskShared = ["building", "building_ou", "person", "no_device", "device", "asset_id", "tag", "checkout", "missing", "repair", "maintenance",
        "cart", "cart_slot", "cart_audit", "scan_list", "scan_list_row", "held_barcode", "import_batch", "old_list_waiting", "import_followup", "event"];

    /// <summary>What finds a row on every desk. The rest have a column called key.</summary>
    static readonly Dictionary<string, string[]> DeskKeys = new()
    {
        ["building"] = ["name"], ["building_ou"] = ["building_id", "grade"], ["person"] = ["external_id"], ["no_device"] = ["person_id"], ["device"] = ["serial"],
        ["asset_id"] = ["asset_id"], ["cart"] = ["code"], ["cart_slot"] = ["device_id"], ["scan_list"] = ["kind", "name"], ["held_barcode"] = ["barcode"],
        ["old_list_waiting"] = ["asset_id", "serial"], ["event"] = ["id"],
    };

    /// <summary>Tables whose key is filled in just after the row is made (012_desks.sql).</summary>
    static readonly HashSet<string> DeskLateKey = ["tag", "missing", "maintenance", "cart_audit", "scan_list_row", "import_followup"];

    /// <summary>Columns that hold another table's row number, and what stands for that row on every desk.</summary>
    static readonly Dictionary<string, (string Table, string Expr)> DeskRefs = new()
    {
        ["building_id"] = ("building", "name"), ["loaner_building_id"] = ("building", "name"), ["device_id"] = ("device", "serial"), ["loaner_device_id"] = ("device", "serial"),
        ["person_id"] = ("person", "external_id"), ["lent_from_id"] = ("person", "external_id"), ["cart_id"] = ("cart", "code"), ["scan_list_id"] = ("scan_list", "kind || '|' || name"),
    };

    sealed record DeskTable(string Name, List<string> Cols, string? Alias, List<string> Kept);

    Dictionary<string, DeskTable>? _deskTables;
    Dictionary<string, DeskTable> DeskTables => _deskTables ??= DeskShared.ToDictionary(t => t, t =>
    {
        var info = _cn.Rows($"SELECT name, type, pk FROM pragma_table_info('{t}')").ToList();
        var alias = info.Count(r => r[2] != "0") == 1 && info.First(r => r[2] != "0") is var p && p[1].Equals("INTEGER", StringComparison.OrdinalIgnoreCase) ? p[0] : null;
        var cols = info.Select(r => r[0]).ToList();
        // The row number itself means nothing on another desk, unless it is another table's row (a cart slot is its device's).
        return new DeskTable(t, cols, alias, [.. cols.Where(c => c != alias || DeskRefs.ContainsKey(c))]);
    });

    static string Q(string name) => $"\"{name}\"";

    /// <summary>The row with keys in place of row numbers, as SQL. r: NEW, OLD, or the table.</summary>
    string DeskNk(DeskTable t, string r) => "json_object(" + string.Join(", ", t.Kept.Select(c => $"'{c}', " + (DeskRefs.TryGetValue(c, out var p) ? $"(SELECT {p.Expr} FROM {Q(p.Table)} WHERE id = {r}.{Q(c)})" : $"{r}.{Q(c)}"))) + ")";

    /// <summary>The row as it is here, row number and all.</summary>
    static string DeskRawSql(DeskTable t, string r) => "json_object(" + (t.Alias == null ? $"'rowid', {r}.rowid, " : "") + string.Join(", ", t.Cols.Select(c => $"'{c}', {r}.{Q(c)}")) + ")";

    static string[] KeyColsOf(string table) => DeskKeys.TryGetValue(table, out var k) ? k : ["key"];

    // ------------------------------------------------------------ settings of the group, this desk's own

    string DeskSetting(string key) => _cn.Scalar("SELECT value FROM setting WHERE key = ?1", "desk." + key) as string ?? "";
    void SetDesk(string key, string value) => _cn.Run("INSERT INTO setting(key, value) VALUES(?1, ?2) ON CONFLICT(key) DO UPDATE SET value = ?2", "desk." + key, value);

    /// <summary>In a group of tech desks.</summary>
    public bool DeskOn => DeskSetting("folder") != "";
    public string DeskFolder => DeskSetting("folder");
    /// <summary>This database among the desks: two desks of the same name are still two.</summary>
    internal string DeskMe => DeskSetting("me");
    /// <summary>The turns this desk took with front office Sheets (DeskTurns), kept as it says.</summary>
    internal string DeskTurnMarks { get => DeskSetting("turns"); set => SetDesk("turns", value); }
    /// <summary>The last file done here, in the folder's order.</summary>
    internal string DeskMark => DeskSetting("mark");
    /// <summary>Files up to here were in the copy this desk started from.</summary>
    internal string DeskSince => DeskSetting("since");
    /// <summary>The records have to be made again from the folder: joined, or a file came late.</summary>
    internal bool DeskNeedsRebuild => DeskSetting("rebuild") == "1";

    public DeskState DeskStatus() => new(DeskOn, DeskFolder, DeskMe, (int)(long)_cn.Scalar("SELECT count(*) FROM desk_out")!, DeskSetting("synced"),
        (int)(long)_cn.Scalar("SELECT count(*) FROM desk_not_used WHERE seen = 0")!, int.TryParse(DeskSetting("desks"), out var n) ? n : 0);

    /// <summary>This desk starts a group: its records are the group's.</summary>
    public void StartDesks(string folder)
    {
        if (DeskOn) throw new RefusedException("This desk is in a group already.");
        if (Office) throw new RefusedException("A front office can't be a tech desk.");
        using var tx = _cn.BeginTransaction();
        foreach (var t in DeskLateKey) _cn.Run($"UPDATE {t} SET key = lower(hex(randomblob(16))) WHERE key IS NULL");
        SetDesk("folder", folder); SetDesk("me", Guid.NewGuid().ToString("N")); SetDesk("mark", ""); SetDesk("since", ""); SetDesk("rebuild", "0"); SetDesk("snapshot", "1");
        Capture(true);
        tx.Commit();
    }

    /// <summary>This desk joins a group: its records are replaced by the group's at the next sync.</summary>
    public void JoinDesks(string folder)
    {
        if (DeskOn) throw new RefusedException("This desk is in a group already.");
        if (Office) throw new RefusedException("A front office can't be a tech desk.");
        Backup(true);    // what was here, should it be wanted
        using var tx = _cn.BeginTransaction();
        SetDesk("folder", folder); SetDesk("me", Guid.NewGuid().ToString("N")); SetDesk("mark", ""); SetDesk("since", ""); SetDesk("rebuild", "1");
        Capture(true);
        tx.Commit();
    }

    /// <summary>Out of the group: the records stay as they are here, and nothing more goes up or comes down.</summary>
    public void LeaveDesks()
    {
        using var tx = _cn.BeginTransaction();
        Capture(false);
        _cn.Run("DELETE FROM desk_capture"); _cn.Run("DELETE FROM desk_out"); _cn.Run("DELETE FROM desk_seen");
        _cn.Run("DELETE FROM setting WHERE key LIKE 'desk.%'");
        tx.Commit();
    }

    /// <summary>The triggers that catch every change to the shared records.</summary>
    void Capture(bool on)
    {
        foreach (var name in _cn.Rows("SELECT name FROM sqlite_master WHERE type = 'trigger' AND name LIKE 'desk\\_%' ESCAPE '\\'").Select(r => r[0]).ToList()) _cn.Run($"DROP TRIGGER {Q(name)}");
        if (!on) return;
        foreach (var t in DeskTables.Values)
        {
            var late = DeskLateKey.Contains(t.Name);
            string Ins(string op, string r, bool old, bool @new) => $"INSERT INTO desk_capture(tbl, row, op, raw_old, raw_new, old, new) VALUES('{t.Name}', {r}.rowid, '{op}', " +
                $"{(old ? DeskRawSql(t, "OLD") : "NULL")}, {(@new ? DeskRawSql(t, "NEW") : "NULL")}, {(old ? DeskNk(t, "OLD") : "NULL")}, {(@new ? DeskNk(t, "NEW") : "NULL")});";
            _cn.Run($"CREATE TRIGGER {Q($"desk_{t.Name}_ins")} AFTER INSERT ON {Q(t.Name)} {(late ? "WHEN NEW.key IS NOT NULL " : "")}BEGIN {Ins("+", "NEW", false, true)} END");
            _cn.Run($"CREATE TRIGGER {Q($"desk_{t.Name}_upd")} AFTER UPDATE ON {Q(t.Name)} {(late ? "WHEN OLD.key IS NOT NULL " : "")}BEGIN {Ins("~", "NEW", true, true)} END");
            // A row whose key was only just filled in was only just made.
            if (late) _cn.Run($"CREATE TRIGGER {Q($"desk_{t.Name}_key")} AFTER UPDATE ON {Q(t.Name)} WHEN OLD.key IS NULL AND NEW.key IS NOT NULL BEGIN {Ins("+", "NEW", false, true)} END");
            _cn.Run($"CREATE TRIGGER {Q($"desk_{t.Name}_del")} AFTER DELETE ON {Q(t.Name)} BEGIN {Ins("-", "OLD", true, false)} END");
        }
    }

    // ------------------------------------------------------------ what is done here

    /// <summary>Where the changes caught so far end: an action's own start after this.</summary>
    internal long DeskStart() => DeskOn ? (long)_cn.Scalar("SELECT coalesce(max(id), 0) FROM desk_capture")! : -1;

    /// <summary>An action is saved: what it changed goes in a card for the other desks.</summary>
    internal void DeskDone(string id, string at, long start)
    {
        if (start < 0) return;
        var (card, raw) = DeskCardFrom(id, at, start);
        if (card.Ops.Count > 0) _cn.Run("INSERT INTO desk_out(action_id, body, raw) VALUES(?1, ?2, ?3)", id, JsonSerializer.Serialize(card, DeskJson), JsonSerializer.Serialize(raw, DeskJson));
    }

    /// <summary>Changes made outside an action (a list brought in from Google, say) go up as one card of their own.</summary>
    internal void DeskSweep()
    {
        if (!DeskOn || _cn.Scalar("SELECT 1 FROM desk_capture") == null) return;
        using var tx = _cn.BeginTransaction();
        DeskDone(Guid.NewGuid().ToString(), Now.UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ssZ", CultureInfo.InvariantCulture), 0);
        tx.Commit();
    }

    static readonly JsonSerializerOptions DeskJson = new() { PropertyNamingPolicy = JsonNamingPolicy.CamelCase, Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping };

    (DeskCard Card, List<DeskRaw> Raw) DeskCardFrom(string id, string at, long start)
    {
        var ops = new List<DeskOp>(); var raw = new List<DeskRaw>(); var steps = false;
        foreach (var r in _cn.Rows("SELECT tbl, row, op, raw_old, raw_new, old, new FROM desk_capture WHERE id > ?1 ORDER BY id", start).ToList())
        {
            raw.Add(new(r[0], long.Parse(r[1]), r[2], r[3] == "" ? null : r[3], r[4] == "" ? null : r[4]));
            var (o, n) = (Dict(r[5]), Dict(r[6]));
            switch (r[2])
            {
                case "+":
                    if (r[0] == "event") n = Unstepped(n!, ref steps, id);
                    ops.Add(new(r[0], KeyOf(r[0], n!), "+", null, n)); break;
                case "-": ops.Add(new(r[0], KeyOf(r[0], o!), "-", o, null)); break;
                default:
                    var changed = o!.Keys.Where(k => !Eq(o[k], n![k])).ToList();
                    if (changed.Count > 0) ops.Add(new(r[0], KeyOf(r[0], o), "~", changed.ToDictionary(k => k, k => o[k]), changed.ToDictionary(k => k, k => n![k])));
                    break;
            }
        }
        _cn.Run("DELETE FROM desk_capture WHERE id > ?1", start);
        return (new(id, at, DeskMe, steps, ops), raw);
    }

    /// <summary>The steps of an action are row numbers here: each desk keeps its own.</summary>
    static Dictionary<string, JsonElement> Unstepped(Dictionary<string, JsonElement> e, ref bool steps, string id)
    {
        if (e["data"].ValueKind != JsonValueKind.String || JsonNode.Parse(e["data"].GetString()!) is not JsonObject data || !data.ContainsKey("steps")) return e;
        if (e["id"].GetString() == id) steps = true;
        data.Remove("steps");
        return new(e) { ["data"] = JsonSerializer.SerializeToElement(data.ToJsonString()) };
    }

    static Dictionary<string, JsonElement>? Dict(string json) => json == "" ? null : JsonSerializer.Deserialize<Dictionary<string, JsonElement>>(json);
    static List<JsonElement> KeyOf(string table, Dictionary<string, JsonElement> row) => [.. KeyColsOf(table).Select(c => row[c])];
    static string KeyText(List<JsonElement> key) => string.Join("|", key.Select(k => k.ValueKind == JsonValueKind.Null ? "" : k.ToString()));

    static bool Eq(JsonElement a, JsonElement b) => (a.ValueKind, b.ValueKind) switch
    {
        (JsonValueKind.Null, JsonValueKind.Null) => true,
        (JsonValueKind.Number, JsonValueKind.Number) => a.GetRawText() == b.GetRawText() || (a.TryGetDouble(out var x) && b.TryGetDouble(out var y) && x == y),
        (JsonValueKind.String, JsonValueKind.String) => a.GetString() == b.GetString(),
        _ => false,
    };

    // ------------------------------------------------------------ taking back what hasn't come round yet

    /// <summary>Puts the records back as they were before the actions not yet in order, newest first: exactly, row numbers and all.</summary>
    void RollBack(List<List<DeskRaw>> pending)
    {
        foreach (var raw in Enumerable.Reverse(pending))
            foreach (var r in Enumerable.Reverse(raw))
            {
                var t = DeskTables[r.T];
                switch (r.O)
                {
                    case "+": _cn.Run($"DELETE FROM {Q(t.Name)} WHERE rowid = ?1", r.Row); break;
                    case "-": InsertRaw(t, Dict(r.Old!)!); break;
                    default:
                        var (o, n) = (Dict(r.Old!)!, Dict(r.New!)!);
                        var back = o.Where(c => c.Key != "rowid" && !Eq(c.Value, n[c.Key])).ToList();
                        if (back.Count > 0) _cn.Run($"UPDATE {Q(t.Name)} SET {string.Join(", ", back.Select((c, i) => $"{Q(c.Key)} = ?{i + 2}"))} WHERE rowid = ?1", [r.Row, .. back.Select(c => Change.Value(c.Value))]);
                        break;
                }
            }
    }

    void InsertRaw(DeskTable t, Dictionary<string, JsonElement> row)
    {
        var cols = row.Keys.Where(k => k == "rowid" || t.Cols.Contains(k)).ToList();
        _cn.Run($"INSERT INTO {Q(t.Name)}({string.Join(", ", cols.Select(Q))}) VALUES({string.Join(", ", cols.Select((_, i) => $"?{i + 1}"))})", [.. cols.Select(c => Change.Value(row[c]))]);
    }

    /// <summary>History can't be changed or taken away, except here, for actions that were never in order.</summary>
    T WithHistoryOpen<T>(Func<T> f)
    {
        var sql = _cn.Scalar("SELECT sql FROM sqlite_master WHERE type = 'trigger' AND name = 'event_no_delete'") as string;
        if (sql != null) _cn.Run("DROP TRIGGER event_no_delete");
        try { return f(); }
        finally { if (sql != null) _cn.Run(sql); }
    }

    /// <summary>
    /// Rows of this desk's own (what is waiting to go to Google, say) that point at shared rows that may get another number,
    /// or be gone. To: the column pointed at, "" for the row number.
    /// </summary>
    List<(string Table, string Col, string Parent, string To)> LocalRefs() => [.. LocalTables()
        .SelectMany(t => _cn.Rows($"SELECT \"from\", \"table\", coalesce(\"to\", '') FROM pragma_foreign_key_list('{t}')").ToList()
            .Where(f => DeskTables.TryGetValue(f[1], out var p) && (f[2] == "" || f[2] == p.Alias || KeyColsOf(f[1]) is [var k] && k == f[2]))
            .Select(f => (t, f[0], f[1], f[2] == DeskTables[f[1]].Alias ? "" : f[2])))];

    List<string> LocalTables() => [.. _cn.Rows("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite\\_%' ESCAPE '\\' AND name NOT LIKE 'desk\\_%' ESCAPE '\\'")
        .Select(r => r[0]).Where(t => !DeskShared.Contains(t))];

    /// <summary>A row of this desk's own taken out, with the key of what it points at, and its own rows that would go with it.</summary>
    sealed record Parked(string Table, string Col, string Parent, bool ByKey, Dictionary<string, JsonElement> Row, List<JsonElement> Key, List<(string Table, Dictionary<string, JsonElement> Row)> Kids);

    Dictionary<string, JsonElement> RowOf(string table, string where, params object?[] args)
    {
        var cols = _cn.Rows($"SELECT name FROM pragma_table_info('{table}')").Select(r => r[0]).ToList();
        return Dict((string)_cn.Scalar($"SELECT json_object({string.Join(", ", cols.Select(c => $"'{c}', {Q(c)}"))}) FROM {Q(table)} WHERE {where}", args)!)!;
    }

    /// <summary>
    /// Takes those rows out, with the key of what they point at, while the shared rows are put back or replaced. Rows of
    /// this desk's that would be deleted with them (what is waiting to go to a front office) are taken out too, and kept.
    /// </summary>
    List<Parked> Park(Func<string, HashSet<long>?> which)
    {
        var parked = new List<Parked>();
        var cascades = LocalTables().SelectMany(k => _cn.Rows($"SELECT \"table\", \"from\" FROM pragma_foreign_key_list('{k}') WHERE on_delete = 'CASCADE'").Select(f => (Kid: k, Parent: f[0], Col: f[1]))).ToList();
        foreach (var (table, col, parent, to) in LocalRefs())
        {
            var ids = which(parent);
            if (ids is { Count: 0 }) continue;
            var p = DeskTables[parent];
            var join = to == "" ? "x.rowid" : $"x.{Q(to)}";
            var rows = _cn.Rows($"SELECT {Q(table)}.rowid, (SELECT x.rowid FROM {Q(parent)} x WHERE {join} = {Q(table)}.{Q(col)}), (SELECT {DeskNk(p, "x")} FROM {Q(parent)} x WHERE {join} = {Q(table)}.{Q(col)}) FROM {Q(table)} WHERE {Q(col)} IS NOT NULL").ToList();
            foreach (var r in rows.Where(r => ids == null || r[1] != "" && ids.Contains(long.Parse(r[1]))))
            {
                var rowid = long.Parse(r[0]);
                var kids = new List<(string, Dictionary<string, JsonElement>)>();
                foreach (var c in cascades.Where(c => c.Parent == table))
                {
                    var cols = _cn.Rows($"SELECT name FROM pragma_table_info('{c.Kid}')").Select(x => x[0]).ToList();
                    kids.AddRange(_cn.Rows($"SELECT json_object({string.Join(", ", cols.Select(k => $"'{k}', {Q(k)}"))}) FROM {Q(c.Kid)} WHERE {Q(c.Col)} = ?1", rowid).Select(x => (c.Kid, Dict(x[0])!)).ToList());
                }
                parked.Add(new(table, col, parent, to != "", RowOf(table, "rowid = ?1", rowid), r[2] == "" ? [] : KeyOf(parent, Dict(r[2])!), kids));
                _cn.Run($"DELETE FROM {Q(table)} WHERE rowid = ?1", rowid);
            }
        }
        return parked;
    }

    /// <summary>Back in, pointing at the same thing by its new number. What it pointed at may be gone: then it goes too.</summary>
    void Unpark(List<Parked> parked)
    {
        void Put(string table, Dictionary<string, JsonElement> row)
        {
            var cols = row.Keys.ToList();
            _cn.Run($"INSERT INTO {Q(table)}({string.Join(", ", cols.Select(Q))}) VALUES({string.Join(", ", cols.Select((_, i) => $"?{i + 1}"))})", [.. cols.Select(c => Change.Value(row[c]))]);
        }
        foreach (var p in parked)
        {
            if (p.Key.Count == 0 || Find(DeskTables[p.Parent], p.Key) is not { } id) continue;
            Put(p.Table, p.ByKey ? p.Row : new(p.Row) { [p.Col] = JsonSerializer.SerializeToElement(id) });
            foreach (var (t, row) in p.Kids) Put(t, row);
        }
    }

    // ------------------------------------------------------------ doing a card from any desk

    /// <summary>Doesn't fit the records as they are now.</summary>
    sealed class DeskClash(string why) : Exception(why);

    long? Find(DeskTable t, List<JsonElement> key)
    {
        var cols = KeyColsOf(t.Name);
        if (key.Count != cols.Length) throw new DeskClash("It was done by a newer version of ATS. Update this one first.");
        var args = new object?[cols.Length];
        for (var i = 0; i < cols.Length; i++)
        {
            args[i] = Local(cols[i], key[i], out var missing);
            if (missing) return null;
        }
        return _cn.Scalar($"SELECT rowid FROM {Q(t.Name)} WHERE {string.Join(" AND ", cols.Select((c, i) => $"{Q(c)} IS ?{i + 1}"))}", args) as long?;
    }

    /// <summary>A value as it is kept here: another table's key becomes its row number here.</summary>
    object? Local(string col, JsonElement v, out bool missing)
    {
        missing = false;
        if (v.ValueKind == JsonValueKind.String && DeskRefs.TryGetValue(col, out var p))
        {
            if (_cn.Scalar($"SELECT id FROM {Q(p.Table)} WHERE {p.Expr} = ?1", v.GetString()) is long id) return id;
            missing = true; return null;
        }
        return v.ValueKind switch { JsonValueKind.Null => null, JsonValueKind.Number => v.GetInt64(), JsonValueKind.String => v.GetString(), _ => throw new DeskClash("It was done by a newer version of ATS. Update this one first.") };
    }

    object? Need(string col, JsonElement v) => Local(col, v, out var missing) is var x && !missing ? x : throw new DeskClash($"{v.GetString()} is not in the records here.");

    /// <summary>
    /// Does the card here, or nothing of it. Null when it was done; else why it doesn't fit. The changes it made here come
    /// back in raw, to take it back again.
    /// </summary>
    string? Apply(DeskCard card, out List<DeskRaw> raw)
    {
        raw = [];
        if (_cn.Scalar("SELECT 1 FROM event WHERE id = ?1", card.Id) != null) return null;   // here already
        var start = (long)_cn.Scalar("SELECT coalesce(max(id), 0) FROM desk_capture")!;
        _cn.Run("SAVEPOINT desk_card");
        try
        {
            foreach (var op in card.Ops)
            {
                if (!DeskTables.TryGetValue(op.T, out var t)) throw new DeskClash("It was done by a newer version of ATS. Update this one first.");
                foreach (var c in (op.Was?.Keys.AsEnumerable() ?? []).Concat(op.Now?.Keys.AsEnumerable() ?? [])) if (!t.Kept.Contains(c)) throw new DeskClash("It was done by a newer version of ATS. Update this one first.");
                switch (op.O)
                {
                    case "+":
                        if (Find(t, op.K) != null) throw new DeskClash(Why(op, "is there already"));
                        var now = op.Now!;
                        if (op.T == "event" && card.Steps && now["id"].GetString() == card.Id) now = Stepped(now, start);
                        var cols = now.Keys.ToList();
                        _cn.Run($"INSERT INTO {Q(t.Name)}({string.Join(", ", cols.Select(Q))}) VALUES({string.Join(", ", cols.Select((_, i) => $"?{i + 1}"))})", [.. cols.Select(c => Need(c, now[c]))]);
                        break;
                    case "-":
                        {
                            var row = Find(t, op.K) ?? throw new DeskClash(Why(op, "is gone"));
                            var here = Dict((string)_cn.Scalar($"SELECT {DeskNk(t, Q(t.Name))} FROM {Q(t.Name)} WHERE rowid = ?1", row)!)!;
                            if (op.Was!.Any(c => !Eq(c.Value, here[c.Key]))) throw new DeskClash(Why(op, "was changed"));
                            _cn.Run($"DELETE FROM {Q(t.Name)} WHERE rowid = ?1", row);
                            break;
                        }
                    default:
                        {
                            var row = Find(t, op.K) ?? throw new DeskClash(Why(op, "is gone"));
                            var here = Dict((string)_cn.Scalar($"SELECT {DeskNk(t, Q(t.Name))} FROM {Q(t.Name)} WHERE rowid = ?1", row)!)!;
                            if (op.Was!.Any(c => !Eq(c.Value, here[c.Key]))) throw new DeskClash(Why(op, "was changed"));
                            var set = op.Now!.ToList();
                            _cn.Run($"UPDATE {Q(t.Name)} SET {string.Join(", ", set.Select((c, i) => $"{Q(c.Key)} = ?{i + 2}"))} WHERE rowid = ?1", [row, .. set.Select(c => Need(c.Key, c.Value))]);
                            break;
                        }
                }
            }
        }
        catch (Exception e) when (e is DeskClash or SqliteException { SqliteErrorCode: 19 })
        {
            _cn.Run("ROLLBACK TO desk_card"); _cn.Run("RELEASE desk_card");
            return e is DeskClash ? e.Message : Why(card.Ops.FirstOrDefault(), "doesn't fit");
        }
        raw = [.. _cn.Rows("SELECT tbl, row, op, raw_old, raw_new FROM desk_capture WHERE id > ?1 ORDER BY id", start).Select(r => new DeskRaw(r[0], long.Parse(r[1]), r[2], r[3] == "" ? null : r[3], r[4] == "" ? null : r[4]))];
        _cn.Run("DELETE FROM desk_capture WHERE id > ?1", start);
        _cn.Run("RELEASE desk_card");
        return null;
    }

    /// <summary>The main line of history keeps the steps as row numbers here, so it can be undone here.</summary>
    Dictionary<string, JsonElement> Stepped(Dictionary<string, JsonElement> e, long start)
    {
        var steps = new List<Change.Step>();
        static JsonElement Norm(Dictionary<string, JsonElement> row) => JsonSerializer.SerializeToElement(row.Where(c => c.Key != "rowid").ToDictionary(c => c.Key, c => Change.Value(c.Value)));
        static JsonElement One(JsonElement v) => JsonSerializer.SerializeToElement(Change.Value(v));
        foreach (var r in _cn.Rows("SELECT tbl, row, op, raw_old, raw_new FROM desk_capture WHERE id > ?1 AND tbl <> 'event' ORDER BY id", start).ToList())
        {
            var (o, n) = (Dict(r[3]), Dict(r[4]));
            var id = long.Parse(r[1]);
            if (r[2] == "+") steps.Add(new(r[0], id, "", JsonSerializer.SerializeToElement<object?>(null), Norm(n!)));
            else if (r[2] == "-") steps.Add(new(r[0], id, "*", Norm(o!), JsonSerializer.SerializeToElement<object?>(null)));
            else steps.AddRange(o!.Where(c => c.Key != "rowid" && !Eq(c.Value, n![c.Key])).Select(c => new Change.Step(r[0], id, c.Key, One(c.Value), One(n![c.Key]))));
        }
        var data = e["data"].ValueKind == JsonValueKind.String && JsonNode.Parse(e["data"].GetString()!) is JsonObject d ? d : [];
        data["steps"] = JsonSerializer.SerializeToNode(steps);
        return new(e) { ["data"] = JsonSerializer.SerializeToElement(data.ToJsonString()) };
    }

    /// <summary>Why a card doesn't fit, about the device or person when there is one.</summary>
    string Why(DeskOp? op, string what)
    {
        if (op == null) return "It doesn't fit the records any more.";
        var row = op.Was ?? op.Now ?? [];
        string? serial = op.T is "device" or "cart_slot" && op.K.Count > 0 ? op.K[0].ToString() : row.TryGetValue("device_id", out var d) && d.ValueKind == JsonValueKind.String ? d.GetString() : null;
        if (serial != null)
        {
            var asset = _cn.Scalar("SELECT t.asset_id FROM tag t JOIN device v ON v.id = t.device_id WHERE v.serial = ?1 AND t.ended_at IS NULL", serial) as string;
            var name = asset ?? serial;
            return op.T switch
            {
                "checkout" => $"{name} was handed out or taken back at another desk first.",
                "repair" => $"The repair of {name} was changed at another desk first.",
                "missing" => $"{name} was marked missing or found at another desk first.",
                "tag" => $"{name} was tagged at another desk first.",
                "cart_slot" => $"{name} was moved in or out of a cart at another desk first.",
                _ => $"{name} was changed at another desk first.",
            };
        }
        if (row.TryGetValue("person_id", out var p) && p.ValueKind == JsonValueKind.String) return $"{p.GetString()} was changed at another desk first.";
        return op.T switch
        {
            "person" => $"{KeyText(op.K)} was changed at another desk first.",
            "building" or "building_ou" => "The list of schools was changed at another desk first.",
            "cart" => $"Cart {KeyText(op.K)} was changed at another desk first.",
            "scan_list" or "scan_list_row" => "The list was changed at another desk first.",
            "asset_id" => $"Asset ID {KeyText(op.K)} was changed at another desk first.",
            _ => $"It {what} at another desk first.",
        };
    }

    /// <summary>What a card did, in a few words: its main line of history.</summary>
    static (string Action, string Device, string Note) Said(DeskCard card)
    {
        var e = card.Ops.Find(o => o.T == "event" && o.O == "+" && o.Now!["id"].GetString() == card.Id)?.Now;
        if (e == null) return ("changes", "", "");
        string S(string c) => e.TryGetValue(c, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString()! : "";
        return (S("action"), S("device_id"), S("note"));
    }

    // ------------------------------------------------------------ from the folder

    /// <summary>What is waiting to go up: cards done here not in a file yet.</summary>
    internal List<(long Seq, DeskCard Card)> DeskToSend() => [.. _cn.Rows("SELECT seq, body FROM desk_out WHERE file = '' ORDER BY seq").Select(r => (long.Parse(r[0]), JsonSerializer.Deserialize<DeskCard>(r[1], DeskJson)!))];

    internal void DeskSent(IEnumerable<long> seqs, string file) { foreach (var s in seqs) _cn.Run("UPDATE desk_out SET file = ?2 WHERE seq = ?1", s, file); }

    /// <summary>The files from Created on that have been done here.</summary>
    internal HashSet<string> DeskSeen() => [.. _cn.Rows("SELECT file_id FROM desk_seen").Select(r => r[0])];

    /// <summary>
    /// The next files in the folder's order. Cards of this desk's that are still the first in order were done already;
    /// once another desk's comes before them, what is waiting here is taken back, theirs is done, and this desk's again.
    /// </summary>
    internal void DeskTakeIn(List<(DeskFile File, DeskBatch Batch)> files)
    {
        if (files.Count == 0) return;
        var me = DeskMe; _tellAgain.Clear();
        using var tx = _cn.BeginTransaction();
        var pending = _cn.Rows("SELECT seq, action_id, body, raw, state FROM desk_out ORDER BY seq").Select(r => (Seq: long.Parse(r[0]), Id: r[1], Card: JsonSerializer.Deserialize<DeskCard>(r[2], DeskJson)!,
            Raw: JsonSerializer.Deserialize<List<DeskRaw>>(r[3], DeskJson)!, Ok: r[4] == "ok")).ToList();
        var mine = pending.ToDictionary(p => p.Id);
        if (files.All(f => f.Batch.Desk == me))
        {
            // Only this desk's, in the order they were done: the records here have them already.
            foreach (var c in files.SelectMany(f => f.Batch.Cards))
                if (mine.TryGetValue(c.Id, out var p))
                {
                    if (!p.Ok) NotUsed(c, _cn.Scalar("SELECT why FROM desk_out WHERE seq = ?1", p.Seq) as string ?? "");
                    _cn.Run("DELETE FROM desk_out WHERE seq = ?1", p.Seq);
                }
        }
        else WithHistoryOpen(() =>
        {
            var made = pending.Where(p => p.Ok).SelectMany(p => p.Raw).Where(r => r.O == "+").GroupBy(r => r.T).ToDictionary(g => g.Key, g => g.Select(r => r.Row).ToHashSet());
            var parked = Park(t => made.GetValueOrDefault(t) ?? []);
            RollBack([.. pending.Where(p => p.Ok).Select(p => p.Raw)]);
            foreach (var c in files.SelectMany(f => f.Batch.Cards))
            {
                var why = Apply(c, out _);
                if (why != null && c.Desk == me) NotUsed(c, why);
                if (mine.TryGetValue(c.Id, out var p)) { _cn.Run("DELETE FROM desk_out WHERE seq = ?1", p.Seq); mine.Remove(c.Id); }
            }
            // What is still waiting here goes on top again, in the order it was done.
            foreach (var p in pending.Where(p => mine.ContainsKey(p.Id)))
            {
                var why = Apply(p.Card, out var raw);
                _cn.Run("UPDATE desk_out SET raw = ?2, state = ?3, why = ?4 WHERE seq = ?1", p.Seq, JsonSerializer.Serialize(raw, DeskJson), why == null ? "ok" : "clash", why ?? "");
            }
            Unpark(parked);
            return 0;
        });
        foreach (var (f, _) in files) _cn.Run("INSERT OR IGNORE INTO desk_seen(file_id, name, created) VALUES(?1, ?2, ?3)", f.Id, f.Name, f.Created);
        SetDesk("mark", files[^1].File.Order);
        // Files from well before the mark are never looked at again (DeskSync looks back an hour).
        var keepFrom = DateTimeOffset.Parse(files[^1].File.Created, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal).AddDays(-2).UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ss.fffZ", CultureInfo.InvariantCulture);
        _cn.Run("DELETE FROM desk_seen WHERE created < ?1", keepFrom);
        DeskTellAgain();
        _cn.Run("DELETE FROM desk_capture");
        tx.Commit();
        Load();
    }

    void NotUsed(DeskCard c, string why)
    {
        if (_cn.Scalar("SELECT 1 FROM desk_not_used WHERE action_id = ?1", c.Id) != null) return;
        var (action, serial, note) = Said(c);
        var what = string.Join(" ", new[] { action, serial }.Where(x => x != ""));
        var by = c.Ops.Find(o => o.T == "event" && o.Now!["id"].GetString() == c.Id)?.Now?["operator"].GetString() ?? Operator;
        _cn.Run("INSERT INTO desk_not_used(action_id, at, operator, what, why) VALUES(?1, ?2, ?3, ?4, ?5)", c.Id, c.At, by, what == "" ? note : what, why);
        // Google, Jamf and SolarWinds may have been told already, before the other desk's came first: they are told again,
        // as things now stand, once the records are whole again (DeskTellAgain).
        _tellAgain.UnionWith(c.Ops.SelectMany(o => (o.T == "device" ? o.K : []).Concat(new[] { o.Was, o.Now }.Where(r => r != null).SelectMany(r => new[] { "device_id", "loaner_device_id" }.Where(r!.ContainsKey).Select(k => r![k]))))
            .Where(v => v.ValueKind == JsonValueKind.String).Select(v => v.GetString()!));
    }

    readonly HashSet<string> _tellAgain = new(StringComparer.OrdinalIgnoreCase);

    void DeskTellAgain()
    {
        if (!Office)
        {
            var at = Now.UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ssZ", CultureInfo.InvariantCulture);
            foreach (var sn in _tellAgain)
                if (_cn.Scalar("SELECT id FROM device WHERE serial = ?1", sn) is long id)
                {
                    Change.Ask(_cn, "google_send", id, at); Change.Ask(_cn, "solarwinds_send", id, at); Change.AskJamf(_cn, id, at);
                }
        }
        _tellAgain.Clear();
    }

    /// <summary>A file in the folder no desk can read: it is gone without, and said here once.</summary>
    internal void DeskSkipped(DeskFile f) => _cn.Run("INSERT INTO desk_not_used(action_id, at, operator, what, why) SELECT ?1, ?2, '', ?3, ?4 WHERE NOT EXISTS (SELECT 1 FROM desk_not_used WHERE action_id = ?1)",
        "file:" + f.Id, f.Created, $"A file in the group's folder ({f.Name})", "It can't be read: it was changed, or locked with another passphrase. Every desk goes on without it, and what was in it isn't in the records.");

    public List<DeskNotUsed> DeskNotUsedList() => [.. _cn.Rows("SELECT id, at, operator, what, why FROM desk_not_used WHERE seen = 0 ORDER BY id").Select(r => new DeskNotUsed(long.Parse(r[0]), r[1], r[2], r[3], r[4]))];
    public void DeskNotUsedSeen() => _cn.Run("UPDATE desk_not_used SET seen = 1 WHERE seen = 0");

    internal void DeskSynced(string at, int desks) { SetDesk("synced", at); SetDesk("desks", desks.ToString(CultureInfo.InvariantCulture)); }

    // ------------------------------------------------------------ a copy of the whole records, to start from

    /// <summary>
    /// A copy of the shared records as every desk has them, when nothing done here is still waiting. Null otherwise. Made
    /// by SQLite itself, so a scan waits as little as can be: {"v":1,"mark":...,"tables":{"device":[{...}],...},"live":...}.
    /// </summary>
    internal string? DeskSnapshot()
    {
        if (_cn.Scalar("SELECT 1 FROM desk_out") != null) return null;
        var sb = new System.Text.StringBuilder($"{{\"v\":1,\"mark\":{JsonSerializer.Serialize(DeskMark)},\"tables\":{{");
        var first = true;
        foreach (var t in DeskTables.Values)
        {
            sb.Append(first ? "" : ",").Append(JsonSerializer.Serialize(t.Name)).Append(':');
            sb.Append((string)_cn.Scalar($"SELECT coalesce(json_group_array(json(x)), '[]') FROM (SELECT {DeskRawSql(t, Q(t.Name))} AS x FROM {Q(t.Name)} ORDER BY rowid)")!);
            first = false;
        }
        return sb.Append($"}},\"live\":{(Settings.Practice ? "false" : "true")}}}").ToString();
    }

    internal bool DeskWantsSnapshot => DeskSetting("snapshot") == "1";
    internal void DeskSnapshotDone() => SetDesk("snapshot", "0");

    /// <summary>
    /// The records made again: the copy, then every file after it in order, then what is waiting here on top. What this
    /// desk keeps of its own (what is waiting to go to Google) stays, pointing at the same devices.
    /// </summary>
    internal void DeskRebuild(string copy, List<(DeskFile File, DeskBatch Batch)> files)
    {
        using var doc = JsonDocument.Parse(copy);
        var c = doc.RootElement;
        if (c.GetProperty("v").GetInt32() != 1) throw new RefusedException("The group's records were saved by a newer version of ATS. Update this one first.");
        var live = c.TryGetProperty("live", out var l) && l.ValueKind == JsonValueKind.True; var copyMark = c.GetProperty("mark").GetString() ?? "";
        // A practice copy never takes in live records, and nothing done in one ever reaches live desks.
        if (live == Settings.Practice) throw new RefusedException(live ? "That group is live, and this is a practice copy: it can't join." : "That group is a practice one, and this desk is live: it can't join.");
        var me = DeskMe; _tellAgain.Clear();
        using var tx = _cn.BeginTransaction();
        var pending = _cn.Rows("SELECT seq, action_id, body FROM desk_out ORDER BY seq").Select(r => (Seq: long.Parse(r[0]), Id: r[1], Card: JsonSerializer.Deserialize<DeskCard>(r[2], DeskJson)!)).ToList();
        var mine = pending.ToDictionary(p => p.Id);
        WithHistoryOpen(() =>
        {
            var parked = Park(_ => null);
            Capture(false);
            foreach (var t in Enumerable.Reverse(DeskShared)) _cn.Run($"DELETE FROM {Q(t)}");
            var tables = c.GetProperty("tables");
            foreach (var name in DeskShared)
            {
                if (!tables.TryGetProperty(name, out var rows) || rows.GetArrayLength() == 0) continue;
                // In one statement for each table, by SQLite: a rebuild holds up the desk for as short a time as can be.
                var t = DeskTables[name];
                var cols = rows[0].EnumerateObject().Select(p => p.Name).Where(k => k == "rowid" || t.Cols.Contains(k)).ToList();
                _cn.Run($"INSERT INTO {Q(name)}({string.Join(", ", cols.Select(Q))}) SELECT {string.Join(", ", cols.Select(k => $"value ->> '{k}'"))} FROM json_each(?1)", rows.GetRawText());
            }
            Capture(true);
            foreach (var card in files.SelectMany(f => f.Batch.Cards))
            {
                var why = Apply(card, out _);
                if (why != null && card.Desk == me) NotUsed(card, why);
                if (mine.TryGetValue(card.Id, out var p)) { _cn.Run("DELETE FROM desk_out WHERE seq = ?1", p.Seq); mine.Remove(card.Id); }
            }
            foreach (var p in pending.Where(p => mine.ContainsKey(p.Id)))
            {
                var why = Apply(p.Card, out var raw);
                _cn.Run("UPDATE desk_out SET raw = ?2, state = ?3, why = ?4 WHERE seq = ?1", p.Seq, JsonSerializer.Serialize(raw, DeskJson), why == null ? "ok" : "clash", why ?? "");
            }
            Unpark(parked);
            return 0;
        });
        _cn.Run("DELETE FROM desk_seen");
        foreach (var (f, _) in files) _cn.Run("INSERT OR IGNORE INTO desk_seen(file_id, name, created) VALUES(?1, ?2, ?3)", f.Id, f.Name, f.Created);
        SetDesk("since", copyMark); SetDesk("mark", files.Count > 0 ? files[^1].File.Order : copyMark); SetDesk("rebuild", "0");
        DeskTellAgain();
        _cn.Run("DELETE FROM desk_capture");
        tx.Commit();
        Load(); _deskTables = null;
    }

    internal void DeskLate() => SetDesk("rebuild", "1");
}
