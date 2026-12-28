using System.Globalization;
using System.Text.Json;
using Ats.Data;
using Microsoft.Data.Sqlite;

namespace Ats.Core;

/// <summary>
/// One action: everything it changes and its history, saved together or not at all. What each column held before
/// is kept with the history, so the action can be put back exactly.
/// </summary>
sealed class Change : IDisposable
{
    /// <summary>A row this action made (Col "", Now the whole row) or deleted (Col "*", Was the whole row), or a column it changed.</summary>
    internal sealed record Step(string Table, long Id, string Col, JsonElement Was, JsonElement Now);

    sealed record Entry(string Action, long? Device, long? Person, string Note, string? Undoes, object? Data);

    readonly SqliteConnection _cn;
    readonly SqliteTransaction _tx;
    readonly Station _st;
    readonly List<Step> _steps = [];
    readonly List<Entry> _entries = [];
    int _main, _keys;

    /// <summary>The action's ID: the ID of its main line of history.</summary>
    public string Id { get; private init; } = Guid.NewGuid().ToString();
    public string At { get; private init; }
    readonly string? _station, _operator;

    /// <summary>False for a whole list at once: it is taken back another way, and thousands of steps would only fill the history.</summary>
    public bool KeepSteps { get; init; } = true;
    /// <summary>True when it may be done to a device of another school.</summary>
    public bool AnySchool { get; init; }
    void Keep(string table, long id, string col, Func<JsonElement> was, Func<JsonElement> now) { if (KeepSteps) _steps.Add(new(table, id, col, was(), now())); }

    public Change(Station st, SqliteConnection cn, bool always = false)
    {
        // The screen asks first. This is for whatever forgets to.
        if (st.NeedsSignIn && !always) throw new RefusedException(Station.SignInFirst);
        _st = st; _cn = cn; _tx = cn.BeginTransaction(); At = st.Now.UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ssZ", CultureInfo.InvariantCulture);
        _desk = st.DeskStart();
    }

    /// <summary>Where this action's changes start among those caught for the other desks; -1 when this desk isn't in a group.</summary>
    readonly long _desk;

    /// <summary>Something done on another computer, saved as it was there: its ID, its time, and who did it.</summary>
    public Change(Station st, SqliteConnection cn, string id, string at, string station, string by) : this(st, cn, true) { Id = id; At = at; _station = station; _operator = by; AnySchool = true; }
    public string By => _operator ?? _st.Operator;

    /// <summary>A key for a row that has the same one on every station.</summary>
    public string NewKey() => _keys++ == 0 ? Id : Guid.NewGuid().ToString();

    /// <summary>For a whole list at once. It can't be undone: a backup is made first.</summary>
    public void Bulk(string sql, params object?[] args) => _cn.Run(sql, args);

    public void Set(string table, long id, params (string Col, object? Value)[] values)
    {
        var row = _cn.Record($"SELECT {string.Join(',', values.Select(v => v.Col))} FROM {table} WHERE rowid = ?1", id);
        var changed = row == null ? [] : values.Where(v => !Equals(row[v.Col], v.Value is int i ? (long)i : v.Value)).ToList();
        if (changed.Count == 0) return;
        // All of them at once: a cart with a slot that belongs to the cart before could be taken.
        _cn.Run($"UPDATE {table} SET {string.Join(", ", changed.Select((v, i) => $"{v.Col} = ?{i + 2}"))} WHERE rowid = ?1", [id, .. changed.Select(v => v.Value)]);
        foreach (var (col, value) in changed) Keep(table, id, col, () => Json(row![col]), () => Json(value));
    }

    public long Insert(string table, params (string Col, object? Value)[] values)
    {
        _cn.Run($"INSERT INTO {table}({string.Join(',', values.Select(v => v.Col))}) VALUES({string.Join(',', values.Select((_, i) => $"?{i + 1}"))})", [.. values.Select(v => v.Value)]);
        var id = (long)_cn.Scalar("SELECT last_insert_rowid()")!;
        Keep(table, id, "", () => Json(null), () => Row(_cn, table, id));
        return id;
    }

    /// <summary>For what is only true now (a place in a cart, a mark). Undo puts the row back.</summary>
    public void Delete(string table, long id)
    {
        var was = Row(_cn, table, id);
        _cn.Run($"DELETE FROM {table} WHERE rowid = ?1", id);
        Keep(table, id, "*", () => was, () => Json(null));
    }

    /// <summary>A deleted row, as it was. Its place may have been taken since.</summary>
    public void Restore(string table, JsonElement row)
    {
        var cols = row.EnumerateObject().ToList();
        try { _cn.Run($"INSERT INTO {table}({string.Join(',', cols.Select(c => c.Name))}) VALUES({string.Join(',', cols.Select((_, i) => $"?{i + 1}"))})", [.. cols.Select(c => Value(c.Value))]); }
        catch (SqliteException e) when (e.SqliteErrorCode == 19) { throw new RefusedException("Something else has taken its place since, so this can't be undone."); }
    }

    internal static JsonElement Row(SqliteConnection cn, string table, long id) => Json(cn.Record($"SELECT * FROM {table} WHERE rowid = ?1", id));

    /// <summary>A line of history. The main one is the action itself: it keeps the steps.</summary>
    public void Log(string action, Device? device, long? person, string note = "", object? detail = null, bool main = false, string? undoes = null)
    {
        // Whatever asked for it: only this school's own devices are changed here.
        if (device != null && KeepSteps && !AnySchool && Limited(action) && _st.AtOther(device)) throw new ElsewhereException(device, _st.Here, _st.CoversText);
        if (main) _main = _entries.Count;
        _entries.Add(new(action, device?.Id, person, note, undoes, detail));
        if (device != null) _st.Touched.Add(device.Id);
    }

    /// <summary>Not among them: being seen in an audit, marked missing or found, set aside for a school, or undone.</summary>
    static bool Limited(string action) => action is "handout.issued" or "handout.returned" or "return-reason" or "type" or "tag.void" or "maintenance" or "repair.opened" or "repair.ready" or "repair.closed" or "repair.ticket"
        || new[] { "condition.", "cart.", "loan.", "loaner-pool." }.Any(p => action.StartsWith(p, StringComparison.Ordinal));

    public void Commit()
    {
        _st.NeedAllowed(_entries[_main].Action);
        for (var i = 0; i < _entries.Count; i++)
        {
            var e = _entries[i];
            var data = new Dictionary<string, object?> { ["action"] = Id };
            if (e.Data != null) data["detail"] = e.Data;
            if (i == _main) data["steps"] = _steps;
            _cn.Run("INSERT INTO event(id, at, station, operator, action, device_id, person_id, note, data, undoes) VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10)",
                i == _main ? Id : Guid.NewGuid().ToString(), At, _station ?? _st.Name, By, e.Action, e.Device, e.Person, e.Note, JsonSerializer.Serialize(data), e.Undoes);
        }
        // Google is told about a hand-out or check-in here, after the save (GoogleSend.cs). An office doesn't tell it.
        if (!_st.Office)
        {
            var handled = _entries.Where(e => e.Device != null && e.Action is "handout.issued" or "handout.returned" or "undo").Select(e => e.Device!.Value).Concat(CheckoutDevices()).Distinct().ToList();
            foreach (var d in handled) Ask("google_send", d);
            // SolarWinds also hears of a device tagged here (a spare, at its school, handled today) and of a status change
            // (decommissioned, lost, stolen, back in service).
            foreach (var d in handled.Concat(_entries.Where(e => e.Device != null && (e.Action == "tag.assigned" || e.Action.StartsWith("condition.", StringComparison.Ordinal))).Select(e => e.Device!.Value)).Distinct()) Ask("solarwinds_send", d);
            // Jamf hears of an iPad's or Mac's hand-out, check-in or cart move (its building and slot), as the current ATS does.
            foreach (var d in handled.Concat(_entries.Where(e => e.Device != null && e.Action is "cart.in" or "cart.out").Select(e => e.Device!.Value)).Distinct()) AskJamf(d);
        }
        // The old station hears of a hand-out or check-in done here (Station.OldStation.cs).
        if (_station == null && KeepSteps && !_st.Office && _st.OldOn) _st.OldQueue(Id, At, By, _steps);
        if (_station == null && KeepSteps && _st.Office) _st.ShareAction(Id, At, _entries[_main].Undoes, _main, [.. _entries.Select(e => (e.Action, e.Device, e.Person, e.Note, e.Data))], _steps);
        _st.DeskDone(Id, At, _desk);
        _tx.Commit();
    }

    void Ask(string table, long device) => Ask(_cn, table, device, At);
    void AskJamf(long device) => AskJamf(_cn, device, At);

    internal static void Ask(SqliteConnection cn, string table, long device, string at) =>
        cn.Run($"INSERT INTO {table}(device_id, asked_at) VALUES(?1, ?2) ON CONFLICT(device_id) WHERE state = 'waiting' DO UPDATE SET asked_at = excluded.asked_at, asks = asks + 1, tried_at = NULL", device, at);

    internal static void AskJamf(SqliteConnection cn, long device, string at) =>
        cn.Run("INSERT INTO jamf_send(device_id, asked_at) SELECT ?1, ?2 WHERE EXISTS (SELECT 1 FROM device WHERE id = ?1 AND (type LIKE '%ipad%' OR type LIKE '%iphone%' OR (type LIKE '%mac%' AND type NOT LIKE '%chromebook%'))) " +
            "ON CONFLICT(device_id) WHERE state = 'waiting' DO UPDATE SET asked_at = excluded.asked_at, asks = asks + 1, tried_at = NULL", device, at);

    /// <summary>The devices whose hand-out this changed, undone ones too.</summary>
    IEnumerable<long> CheckoutDevices() => _steps.Where(s => s.Table == "checkout").Select(s =>
        s.Col == "" ? s.Now : s.Col == "*" ? s.Was : JsonSerializer.SerializeToElement(_cn.Scalar("SELECT device_id FROM checkout WHERE id = ?1", s.Id))).Select(j =>
        j.ValueKind == JsonValueKind.Object && j.TryGetProperty("device_id", out var d) ? d : j).Where(d => d.ValueKind == JsonValueKind.Number).Select(d => d.GetInt64());

    /// <summary>Not committed: nothing happened.</summary>
    public void Dispose() => _tx.Dispose();

    static JsonElement Json(object? v) => JsonSerializer.SerializeToElement(v is DBNull ? null : v);

    internal static bool Same(object? db, JsonElement json) => json.ValueKind switch
    {
        JsonValueKind.Null => db is null or DBNull,
        JsonValueKind.Number => db is long n && n == json.GetInt64(),
        _ => db is string s && s == json.GetString(),
    };

    internal static object? Value(JsonElement json) => json.ValueKind switch { JsonValueKind.Null => null, JsonValueKind.Number => json.GetInt64(), _ => json.GetString() };
}
