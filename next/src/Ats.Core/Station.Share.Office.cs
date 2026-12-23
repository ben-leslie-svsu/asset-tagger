using System.Text.Json;
using Ats.Data;
using Microsoft.Data.Sqlite;

namespace Ats.Core;

/// <summary>The front office's side: what it did goes to IT, and IT's records come in over its own.</summary>
public sealed partial class Station
{
    static readonly Dictionary<string, string> Keyed = new() { ["device"] = "serial", ["checkout"] = "key", ["repair"] = "key" };

    string SerialOf(long id) => (string)_cn.Scalar("SELECT serial FROM device WHERE id = ?1", id)!;
    string KeyOf(long person) => (string)_cn.Scalar("SELECT external_id FROM person WHERE id = ?1", person)!;

    /// <summary>In the save itself: what was done waits to be sent, whether there is internet or not.</summary>
    internal void ShareAction(string id, string at, string? undoes, int main, List<(string Action, long? Device, long? Person, string Note, object? Data)> lines, List<Change.Step> steps)
    {
        if (lines[main].Action is "station-mode" or "share" || _cn.Scalar("SELECT id FROM share") is not long share) return;
        // Row numbers are only this database's own.
        JsonElement Value(string col, JsonElement v) => v.ValueKind != JsonValueKind.Number ? v : col switch
        {
            "device_id" or "loaner_device_id" => JsonSerializer.SerializeToElement(SerialOf(v.GetInt64())), "person_id" or "lent_from_id" => JsonSerializer.SerializeToElement(KeyOf(v.GetInt64())), _ => v,
        };
        JsonElement Whole(JsonElement row) => row.ValueKind != JsonValueKind.Object ? row : JsonSerializer.SerializeToElement(row.EnumerateObject().Where(p => p.Name != "id").ToDictionary(p => p.Name, p => Value(p.Name, p.Value)));
        string Key(string table, long row, JsonElement deleted)
        {
            string? Cell(string col) => deleted.ValueKind == JsonValueKind.Object ? Change.Value(deleted.GetProperty(col))?.ToString() : _cn.Scalar($"SELECT {col} FROM {table} WHERE rowid = ?1", row)?.ToString();
            return Keyed.TryGetValue(table, out var key) ? Cell(key)! : string.Join('|', new[] { SerialOf(long.Parse(Cell("device_id")!)), Cell(table == "missing" ? "started_at" : "at") }.Concat(table == "maintenance" ? [Cell("type")] : []));
        }
        var gone = steps.Where(s => s.Col == "*").ToDictionary(s => (s.Table, s.Id), s => s.Was);
        var cards = steps.Select(s => new StepCard(s.Table, Key(s.Table, s.Id, gone.GetValueOrDefault((s.Table, s.Id))), s.Col, s.Col is "" or "*" ? Whole(s.Was) : Value(s.Col, s.Was), s.Col is "" or "*" ? Whole(s.Now) : Value(s.Col, s.Now))).ToList();
        var said = lines.Select(l => new LineCard(l.Action, l.Device is { } d ? SerialOf(d) : "", l.Person is { } p ? KeyOf(p) : "", l.Note, l.Data == null ? null : JsonSerializer.SerializeToElement(l.Data))).ToList();
        var body = Text(new("done", Me(share)) { Action = new(id, at, Name, Operator, undoes, main, said, cards) });
        if (body.Length > CellMax) throw new RefusedException("That is too long to share with IT. Use fewer words. Nothing was done.");
        Queue(share, body, [.. said.Select(l => l.Device).Where(d => d != "").Distinct(StringComparer.OrdinalIgnoreCase)]);
    }

    /// <summary>The requests to send again that were answered while everything else still waits.</summary>
    readonly HashSet<long> _resent = [];

    /// <summary>False when everything was being sent, and it isn't all there yet.</summary>
    bool FromIt(long id, List<(long Seq, ShareMessage Message)> rows)
    {
        for (var i = 0; i < rows.Count; i++)
        {
            var (seq, m) = rows[i]; var me = Me(id); var last = i;
            if (m.Type == "cards" && m.To == me && m.Start)
            {
                while (rows[last].Message.More) if (++last == rows.Count) return false;
                // What was done here since IT wrote it isn't in there yet. It waits until IT has read that too.
                var read = rows.Skip(i).Where(r => r.Message.To == me).Max(r => r.Message.Ack);
                if (_cn.Scalar("SELECT 1 FROM share_out WHERE share_id = ?1 AND seq > ?2 AND devices <> '[]'", id, read) != null)
                {
                    foreach (var r in rows.Skip(i)) if (r.Message is { Again: true } x && x.To == me && _resent.Add(r.Seq)) _cn.Run("UPDATE share_out SET sent = 2 WHERE share_id = ?1 AND seq > ?2", id, x.Ack);
                    return false;
                }
                // Clearing the records and taking IT's is one step: when taking them fails, the records here are put back as
                // they were, and it is tried again next time.
                using (var before = new SqliteConnection("Data Source=:memory:"))
                {
                    before.Open(); _cn.BackupDatabase(before);
                    try
                    {
                        Renew(); id = (long)_cn.Scalar("SELECT id FROM share")!;
                        WhileRenewing?.Invoke();
                        using var c = new Change(this, _cn, true) { KeepSteps = false };
                        _cn.Run("UPDATE share SET them = ?2 WHERE id = ?1", id, m.From);
                        TakeSchool(id, m);
                        for (var k = i; k <= last; k++) TakeCards(id, rows[k].Message, null);
                        _cn.Run("UPDATE share SET in_seq = ?2 WHERE id = ?1", id, rows[last].Seq);
                        c.Log("it.update", null, null, "everything");
                        c.Commit();
                    }
                    catch { before.BackupDatabase(_cn); Settings = new(_cn); Load(); throw; }
                }
                Settings = new(_cn); Load(); WhenRenewed();
                i = last;
                continue;
            }
            using (var c = new Change(this, _cn, true) { KeepSteps = false })
            {
                var lines = 0;
                if (m.Type == "cards" && m.To == me && m.From == Them(id))
                {
                    TakeSchool(id, m);
                    lines = TakeCards(id, m, c);
                    if (m.Again) _cn.Run("UPDATE share_out SET sent = 2 WHERE share_id = ?1 AND seq > ?2", id, m.Ack);
                }
                // IT has read this computer's hello, and talks to another one since.
                else if (m.Type == "cards" && m.To != "" && m.To != me && m.Ack >= (long)_cn.Scalar("SELECT hello FROM share WHERE id = ?1", id)! && Them(id) != "") _cn.Run("UPDATE share SET replaced = 1 WHERE id = ?1", id);
                _cn.Run("UPDATE share SET in_seq = ?2 WHERE id = ?1", id, seq);
                if (lines == 0) c.Log("it.update", null, null, "nothing different here");
                c.Commit();
            }
            Settings = new(_cn); Load();
        }
        return true;
    }

    /// <summary>For tests: something going wrong while IT's records are being taken.</summary>
    internal Action? WhileRenewing;

    /// <summary>
    /// The records are IT's from here on. Whatever was here is backed up and cleared; the settings, and what was done here
    /// that IT doesn't have yet, stay.
    /// </summary>
    void Renew()
    {
        Backup(true);
        using var blank = new SqliteConnection("Data Source=:memory:"); blank.Open(); Database.Migrate(blank);
        foreach (var table in new[] { "setting", "share", "share_out" })
            foreach (var key in _cn.Rows($"SELECT rowid FROM {table}").Select(r => long.Parse(r[0])).ToList())
            {
                var row = _cn.Record($"SELECT * FROM {table} WHERE rowid = ?1", key)!;
                if (table == "share") row["building_id"] = null;
                blank.Run($"INSERT INTO {table}({string.Join(',', row.Keys)}) VALUES({string.Join(',', row.Keys.Select((_, i) => $"?{i + 1}"))})", [.. row.Values]);
            }
        blank.Run("DELETE FROM setting WHERE key = 'station.School'");
        blank.BackupDatabase(_cn);
        Settings = new(_cn); Load();
    }

    /// <summary>The settings the front office follows IT in.</summary>
    static readonly string[] SharedSettings = ["station.StudentEmailDomain", "station.StudentIdPattern", "station.SerialPattern", "station.StripPrefixes", "station.LoanerDueTime", "station.DeviceTypes", "station.SignInAllowed", "station.RequireSignIn", "default_device_type"];

    void TakeSchool(long id, ShareMessage m)
    {
        if (m.School is { } s)
        {
            var place = _cn.Scalar("SELECT building_id FROM share WHERE id = ?1", id) as long? ?? BuildingId(s.Name);
            // Another one may have had that name: that is only a word on a device here.
            if (_cn.Scalar("SELECT id FROM building WHERE name = ?1 AND id <> ?2", s.Name, place) is long other) _cn.Run("UPDATE building SET name = name || ' (before)' WHERE id = ?1", other);
            _cn.Run("UPDATE building SET name = ?2, listed = 1, student_ou = ?3 WHERE id = ?1", place, s.Name, Null(s.Ou));
            _cn.Run("DELETE FROM building_ou WHERE building_id = ?1", place);
            foreach (var (grade, ou) in s.Grades) _cn.Run("INSERT INTO building_ou(building_id, grade, ou) VALUES(?1, ?2, ?3)", place, grade, ou);
            _cn.Run("UPDATE share SET building_id = ?2 WHERE id = ?1", id, place);
            _cn.Run("INSERT INTO setting(key, value) VALUES('station.School', ?1) ON CONFLICT(key) DO UPDATE SET value = ?1", $"{place}");
        }
        if (m.Settings != null) foreach (var key in SharedSettings)
            if (m.Settings.TryGetValue(key, out var v)) _cn.Run("INSERT INTO setting(key, value) VALUES(?1, ?2) ON CONFLICT(key) DO UPDATE SET value = ?2", key, v); else _cn.Run("DELETE FROM setting WHERE key = ?1", key);
    }

    long BuildingId(string name)
    {
        if (_cn.Scalar("SELECT id FROM building WHERE name = ?1", name) is long id) return id;
        _cn.Run("INSERT INTO building(name, listed) VALUES(?1, 0)", name);
        return (long)_cn.Scalar("SELECT last_insert_rowid()")!;
    }

    /// <summary>Somebody named on a device. Those who aren't this school's students are only a name: they aren't in the list.</summary>
    long? PersonId(string key, string name, string kind)
    {
        if (key == "") return null;
        if (_cn.Scalar("SELECT id FROM person WHERE external_id = ?1", key) is long id) return id;
        _cn.Run("INSERT INTO person(kind, external_id, name, active) VALUES(?1, ?2, ?3, 0)", kind == "" ? "unknown" : kind, key, name);
        return (long)_cn.Scalar("SELECT last_insert_rowid()")!;
    }

    /// <summary>Returns how many lines of history it made. No change to write them with: they aren't made.</summary>
    int TakeCards(long id, ShareMessage m, Change? c)
    {
        foreach (var p in m.People ?? [])
        {
            if (p.Gone) { _cn.Run("UPDATE person SET active = 0 WHERE external_id = ?1", p.Id); continue; }
            _cn.Run("""
                INSERT INTO person(kind, external_id, name, grade, homeroom, email, ou, active) VALUES(?1, ?2, ?3, ?4, ?5, ?6, ?7, 1)
                ON CONFLICT(external_id) DO UPDATE SET kind = ?1, name = ?3, grade = ?4, homeroom = ?5, email = ?6, ou = ?7, active = 1
                """, p.Kind, p.Id, p.Name, Null(p.Grade), Null(p.Homeroom), Null(p.Email), Null(p.Ou));
        }
        // IT hadn't read what was done to these when it wrote this. It writes them again once it has.
        _cn.Run("DELETE FROM share_out WHERE share_id = ?1 AND seq <= ?2", id, m.Ack);
        var ahead = _cn.Rows("SELECT devices FROM share_out WHERE share_id = ?1", id).SelectMany(r => JsonSerializer.Deserialize<string[]>(r[0])!).ToHashSet(StringComparer.OrdinalIgnoreCase);
        var cards = (m.Devices ?? []).Where(d => !ahead.Contains(d.Serial)).Select(d => (Card: d, Was: Cards("WHERE d.serial = ?1", d.Serial).FirstOrDefault())).Where(x => x.Card.Gone ? x.Was != null : x.Was == null || Hash(x.Was) != Hash(x.Card)).ToList();
        var at = Stamp;
        // First everything that ended, then what it is now: a loaner and a tag can go from one to another in the same list.
        var ids = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
        foreach (var (d, was) in cards)
        {
            if (_cn.Scalar("SELECT id FROM device WHERE serial = ?1", d.Serial) is not long dev)
            {
                if (d.Gone) continue;
                _cn.Run("INSERT INTO device(serial, type) VALUES(?1, ?2)", d.Serial, d.Type);
                dev = (long)_cn.Scalar("SELECT last_insert_rowid()")!;
            }
            ids[d.Serial] = dev;
            _cn.Run("UPDATE checkout SET ended_at = ?2, ended_by = 'IT', end_reason = 'returned' WHERE device_id = ?1 AND ended_at IS NULL AND key <> ?3", dev, at, d.Holder?.Key ?? "");
            _cn.Run("UPDATE missing SET ended_at = ?2, ended_by = 'IT' WHERE device_id = ?1 AND ended_at IS NULL AND started_at <> ?3", dev, at, d.Missing?.At ?? "");
            _cn.Run("UPDATE repair SET closed_at = ?2, outcome = 'Finished' WHERE device_id = ?1 AND closed_at IS NULL AND key <> ?3", dev, at, d.Repair?.Key ?? "");
            _cn.Run("UPDATE tag SET ended_at = ?2, end_reason = 'IT' WHERE ended_at IS NULL AND ((device_id = ?1 AND asset_id <> ?3) OR (device_id <> ?1 AND asset_id = ?3))", dev, at, d.Gone ? "" : d.Asset);
            if (d.Gone) _cn.Run("UPDATE device SET building_id = NULL, is_loaner = 0 WHERE id = ?1", dev);
        }
        var lines = 0;
        foreach (var (d, was) in cards)
        {
            if (!ids.TryGetValue(d.Serial, out var dev)) continue;
            Touched.Add(dev);
            if (d.Gone) { c?.Log("it.update", null, null, $"{was!.Asset} is not at this school any more", d.Serial); lines++; continue; }
            _cn.Run("UPDATE device SET type = ?2, building_id = ?3, condition = ?4, condition_note = ?5, condition_at = ?6, condition_by = ?7, returned = ?8, flag_note = ?9, is_loaner = ?10 WHERE id = ?1",
                dev, d.Type, d.School == "" ? null : BuildingId(d.School), d.Condition, d.Note, Null(d.At), Null(d.By), d.Returned ? 1 : 0, Null(d.Flag), d.Loaner ? 1 : 0);
            if (_cn.Scalar("SELECT 1 FROM tag WHERE device_id = ?1 AND ended_at IS NULL", dev) == null)
            {
                _cn.Run("INSERT OR IGNORE INTO asset_id(asset_id) VALUES(?1)", d.Asset);
                _cn.Run("INSERT INTO tag(asset_id, device_id, started_at, started_by) VALUES(?1, ?2, ?3, 'IT')", d.Asset, dev, at);
            }
            if (d.Holder is { } h)
            {
                var who = PersonId(h.Person, h.Name, h.Kind);
                // What was done here meanwhile may still have them with another one: IT settles that.
                var one = h.One && _cn.Scalar("SELECT 1 FROM checkout WHERE person_id = ?1 AND kind = ?2 AND one_per_person = 1 AND ended_at IS NULL AND key <> ?3", who, h.Loan ? "loan" : "assigned", h.Key) == null;
                _cn.Run("""
                    INSERT INTO checkout(key, device_id, person_id, kind, one_per_person, started_at, started_by, note, due_at, lent_from_id) VALUES(?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10)
                    ON CONFLICT(key) DO UPDATE SET device_id = ?2, person_id = ?3, one_per_person = ?5, note = ?8, due_at = ?9, lent_from_id = ?10, ended_at = NULL, ended_by = NULL, end_reason = NULL, end_note = NULL, return_reason = NULL
                    """, h.Key, dev, who, h.Loan ? "loan" : "assigned", one ? 1 : 0, h.At, h.By, h.Note, Null(h.Due), h.From == null ? null : _cn.Scalar("SELECT id FROM person WHERE external_id = ?1", h.From));
            }
            if (d.Missing is { } x)
            {
                if (_cn.Run("UPDATE missing SET ended_at = NULL, ended_by = NULL, end_note = NULL, note = ?3 WHERE id = (SELECT max(id) FROM missing WHERE device_id = ?1 AND started_at = ?2)", dev, x.At, x.Note) == 0)
                    _cn.Run("INSERT INTO missing(device_id, person_id, started_at, started_by, note) VALUES(?1, ?2, ?3, ?4, ?5)", dev, x.Person == "" ? null : _cn.Scalar("SELECT id FROM person WHERE external_id = ?1", x.Person), x.At, x.By, x.Note);
            }
            var now = d.Holder is { } o ? $"{(o.Loan ? "on loan to" : "with")} {o.Name} ({o.Person})" : d.Condition == "InService" ? "with nobody" : Words.Condition(d.Condition).ToLowerInvariant();
            c?.Log("it.update", GetDevice(dev), null, $"{now}{(d.Missing == null ? "" : ", marked missing")}{(d.Repair is { Ready: not "" } ? ", repaired" : "")}"); lines++;
        }
        // Once every device is there: a repair names its loaner.
        foreach (var (d, _) in cards)
            if (d.Repair is { } r && ids.TryGetValue(d.Serial, out var dev))
                _cn.Run("""
                    INSERT INTO repair(key, device_id, person_id, problem, ticket, loaner_device_id, loaner_back, warranty, opened_at, opened_by, ready_at) VALUES(?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)
                    ON CONFLICT(key) DO UPDATE SET device_id = ?2, person_id = ?3, problem = ?4, ticket = ?5, loaner_device_id = ?6, loaner_back = ?7, warranty = ?8, ready_at = ?11, closed_at = NULL, outcome = NULL
                    """, r.Key, dev, PersonId(r.Person, r.Name, r.Kind), r.Problem, r.Ticket, r.Loaner == "" ? null : _cn.Scalar("SELECT id FROM device WHERE serial = ?1", r.Loaner), r.Back ? 1 : 0, r.Warranty ? 1 : 0, r.At, r.By, Null(r.Ready));
        return lines;
    }
}
