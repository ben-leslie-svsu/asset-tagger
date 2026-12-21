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
    /// <summary>A row this action made (Col ""), or a column it changed.</summary>
    internal sealed record Step(string Table, long Id, string Col, JsonElement Was, JsonElement Now);

    sealed record Entry(string Action, long? Device, long? Person, string Note, string? Undoes, object? Data);

    readonly SqliteConnection _cn;
    readonly SqliteTransaction _tx;
    readonly Station _st;
    readonly List<Step> _steps = [];
    readonly List<Entry> _entries = [];
    int _main;

    /// <summary>The action's ID: the ID of its main line of history.</summary>
    public string Id { get; } = Guid.NewGuid().ToString();
    public string At { get; }

    public Change(Station st, SqliteConnection cn) { _st = st; _cn = cn; _tx = cn.BeginTransaction(); At = st.Now.UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ssZ", CultureInfo.InvariantCulture); }

    public void Set(string table, long id, params (string Col, object? Value)[] values)
    {
        foreach (var (col, value) in values)
        {
            var was = _cn.Scalar($"SELECT {col} FROM {table} WHERE id = ?1", id);
            if (Equals(was is DBNull ? null : was, value is int i ? (long)i : value)) continue;
            _cn.Run($"UPDATE {table} SET {col} = ?2 WHERE id = ?1", id, value);
            _steps.Add(new(table, id, col, Json(was), Json(value)));
        }
    }

    public long Insert(string table, params (string Col, object? Value)[] values)
    {
        _cn.Run($"INSERT INTO {table}({string.Join(',', values.Select(v => v.Col))}) VALUES({string.Join(',', values.Select((_, i) => $"?{i + 1}"))})", [.. values.Select(v => v.Value)]);
        var id = (long)_cn.Scalar("SELECT last_insert_rowid()")!;
        _steps.Add(new(table, id, "", Json(null), Json(null)));
        return id;
    }

    /// <summary>A line of history. The main one is the action itself: it keeps the steps.</summary>
    public void Log(string action, Device? device, long? person, string note = "", object? detail = null, bool main = false, string? undoes = null)
    {
        if (main) _main = _entries.Count;
        _entries.Add(new(action, device?.Id, person, note, undoes, detail));
        if (device != null) _st.Touched.Add(device.Id);
    }

    public void Commit()
    {
        for (var i = 0; i < _entries.Count; i++)
        {
            var e = _entries[i];
            var data = new Dictionary<string, object?> { ["action"] = Id };
            if (e.Data != null) data["detail"] = e.Data;
            if (i == _main) data["steps"] = _steps;
            _cn.Run("INSERT INTO event(id, at, station, operator, action, device_id, person_id, note, data, undoes) VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10)",
                i == _main ? Id : Guid.NewGuid().ToString(), At, _st.Name, _st.Operator, e.Action, e.Device, e.Person, e.Note, JsonSerializer.Serialize(data), e.Undoes);
        }
        _tx.Commit();
    }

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
