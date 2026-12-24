using System.Text.Json;
using Ats.Data;
using Microsoft.Data.Sqlite;

namespace Ats.Core;

/// <summary>
/// IT's side: how things stand goes to the front office, and what it did is done here too. When that doesn't fit with
/// what was done here meanwhile, nothing is changed and IT is asked: ATS never picks a winner by itself.
/// </summary>
public sealed partial class Station
{
    /// <summary>Doesn't fit. Final: the front office's can't be used at all.</summary>
    sealed class ClashException(string why, bool final = false) : Exception(why) { public bool Final => final; }

    /// <summary>The last line of history when each front office was brought up to date.</summary>
    readonly Dictionary<long, long> _sentAt = [];

    // ------------------------------------------------------------ to the front office

    /// <summary>
    /// The devices at the school, the ones its students have, and with no school recorded, loaners and what its students
    /// are missing or have in repair; and its students.
    /// Nothing of the other schools.
    /// </summary>
    (List<PersonCard> People, List<DeviceCard> Devices) CardsFor(string school)
    {
        var ous = SchoolOus();
        // With no OUs in the list of schools it isn't known who is where: then nobody is sent, never the whole district.
        bool Ours(string ou) => ous.Count > 0 && SchoolByOu(ous, ou).Equals(school, StringComparison.OrdinalIgnoreCase);
        var people = _cn.Rows("SELECT external_id, name, grade, homeroom, email, ou FROM person WHERE active = 1 AND kind = 'student' ORDER BY external_id").Where(r => Ours(r[5])).Select(r => new PersonCard(r[0], r[1], "student", r[2], r[3], r[4], r[5])).ToList();
        var ids = people.Select(p => p.Id).ToHashSet(StringComparer.OrdinalIgnoreCase);
        return (people, [.. Cards("ORDER BY d.serial").Where(d => d.School.Equals(school, StringComparison.OrdinalIgnoreCase) || (d.Holder is { } h && ids.Contains(h.Person)) || (d is { School: "", Holder: null } && (ids.Contains(d.Repair?.Person ?? "") || ids.Contains(d.Missing?.Person ?? ""))) || (d is { School: "", Loaner: true } && (d.Holder == null || ids.Contains(d.Holder.Person))))]);
    }

    void SendCards(Share s)
    {
        var row = _cn.Rows("SELECT them, me, fresh, building_id FROM share WHERE id = ?1", s.Id).First();
        if (row[0] == "") return;                                          // nobody there yet
        var fresh = row[2] == "1"; var at = LastEvent;
        if (!fresh && _sentAt.GetValueOrDefault(s.Id, -1) == at) return;

        var (people, devices) = CardsFor(s.School);
        var seen = fresh ? [] : _cn.Rows("SELECT key, hash FROM share_seen WHERE share_id = ?1", s.Id).ToDictionary(r => r[0], r => r[1], StringComparer.OrdinalIgnoreCase);
        // What IT still has to decide about is told once that is done. Somebody who starts afresh gets that too, as it is here.
        var open = fresh ? [] : OpenKeys(s.Id);
        var school = new SchoolCard(s.School, _cn.Scalar("SELECT student_ou FROM building WHERE id = ?1", long.Parse(row[3])) as string ?? "", _cn.Rows("SELECT grade, ou FROM building_ou WHERE building_id = ?1 ORDER BY grade", long.Parse(row[3])).ToDictionary(r => r[0], r => r[1]));
        var settings = SharedSettings.Select(k => (Key: k, Value: _cn.Scalar("SELECT value FROM setting WHERE key = ?1", k) as string)).Where(x => x.Value != null).ToDictionary(x => x.Key, x => x.Value!);

        List<(string Key, object Card)> now = [.. people.Select(p => ("p" + p.Id, (object)p)), .. devices.Where(d => !open.Contains(d.Serial)).Select(d => ("d" + d.Serial, (object)d)), ("school", new { school, settings })];
        var changed = now.Select(n => (n.Key, n.Card, Hash: Hash(n.Card))).Where(n => seen.GetValueOrDefault(n.Key) != n.Hash).ToList();
        var here = now.Select(n => n.Key).ToHashSet(StringComparer.OrdinalIgnoreCase);
        var gone = seen.Keys.Where(k => !here.Contains(k) && !(k[0] == 'd' && open.Contains(k[1..]))).ToList();
        if (changed.Count + gone.Count > 0 || fresh)
        {
            // In as few rows as fit, the school first.
            var rows = new List<ShareMessage>(); var p = new List<PersonCard>(); var d = new List<DeviceCard>(); var size = JsonSerializer.Serialize(new { school, settings }, ShareJson).Length;
            void Cut()
            {
                var first = rows.Count == 0;
                rows.Add(new("cards", row[1]) { To = row[0], Ack = s.InSeq, Start = fresh && first, More = true, School = first ? school : null, Settings = first ? settings : null, People = p.Count == 0 ? null : p, Devices = d.Count == 0 ? null : d });
                (p, d, size) = ([], [], 0);
            }
            foreach (var card in changed.Select(n => n.Card).Concat(gone.Select(k => k[0] == 'p' ? new PersonCard(k[1..], "", "", "", "", "", "", true) : (object)new DeviceCard(k[1..], "", Gone: true))))
            {
                var length = JsonSerializer.Serialize(card, ShareJson).Length;
                if (size + length > CellMax) Cut();
                size += length + 1;
                if (card is PersonCard x) p.Add(x); else if (card is DeviceCard y) d.Add(y);
            }
            Cut();
            rows[^1] = rows[^1] with { More = false };
            // Only a whole set waits for its last row. Otherwise each is complete in itself.
            if (!fresh) rows = [.. rows.Select(r => r with { More = false })];

            using var tx = _cn.BeginTransaction();
            foreach (var r in rows) Queue(s.Id, Text(r), []);
            if (fresh) _cn.Run("DELETE FROM share_seen WHERE share_id = ?1", s.Id);
            foreach (var k in gone) _cn.Run("DELETE FROM share_seen WHERE share_id = ?1 AND key = ?2", s.Id, k);
            foreach (var n in changed) _cn.Run("INSERT INTO share_seen(share_id, key, hash) VALUES(?1, ?2, ?3) ON CONFLICT(share_id, key) DO UPDATE SET hash = ?3", s.Id, n.Key, n.Hash);
            _cn.Run("UPDATE share SET fresh = 0 WHERE id = ?1", s.Id);
            tx.Commit();
        }
        _sentAt[s.Id] = at;
    }

    // ------------------------------------------------------------ from the front office

    void FromOffice(Share s, long seq, ShareMessage m)
    {
        if (m.Type == "hello") { _cn.Run("UPDATE share SET them = ?2, fresh = 1 WHERE id = ?1", s.Id, m.From); return; }
        if (m.Type != "done" || m.Action is not { } a) return;
        // It can come twice, when the front office wasn't sure it had arrived.
        if (_cn.Scalar("SELECT 1 FROM share_in WHERE json_extract(body, '$.id') = ?1", a.Id) != null || _cn.Scalar("SELECT 1 FROM event WHERE action = 'share.kept' AND json_extract(data, '$.detail') = ?1", a.Id) != null) return;
        // A row that is missing parts is kept for IT to see, with only the parts that can be read.
        if (Malformed(a)) { a = a with { Id = a.Id ?? Guid.NewGuid().ToString(), At = a.At ?? "", Station = a.Station ?? "", Operator = a.Operator ?? "", Main = 0, Lines = [.. (a.Lines ?? []).Where(WellFormed)], Steps = [] }; Put("clash", Unreadable); return; }
        var open = OpenKeys(s.Id);
        if (KeysOf(a).Any(open.Contains)) { Put("waiting", ""); return; }
        // Anything else that goes wrong with it waits for IT too, so what came after it isn't held up. A busy disk or database is tried again.
        try { DoTheirs(a, false, s.Id); Again(s.Id, a); } catch (ClashException e) { Put("clash", e.Message); } catch (Exception e) when (Unusable(e)) { Put("clash", CouldNot(e)); }
        // Nothing is said about these until IT has decided, only that it was read.
        void Put(string state, string why)
        {
            using var tx = _cn.BeginTransaction();
            _cn.Run("INSERT INTO share_in(share_id, seq, body, state, why) VALUES(?1, ?2, ?3, ?4, ?5)", s.Id, seq, JsonSerializer.Serialize(a, ShareJson), state, why);
            Queue(s.Id, Text(new("cards", Me(s.Id)) { To = Them(s.Id), Ack = seq }), []);
            tx.Commit();
        }
    }

    /// <summary>The front office hears how these stand, even when nothing about them is different here.</summary>
    void Again(long share, ActionCard a)
    {
        foreach (var d in a.Lines.Select(l => l.Device).Where(d => d != "")) _cn.Run("INSERT INTO share_seen(share_id, key, hash) VALUES(?1, ?2, '') ON CONFLICT(share_id, key) DO UPDATE SET hash = ''", share, "d" + d);
        _sentAt.Remove(share);
    }

    /// <summary>The devices and people it is about.</summary>
    static IEnumerable<string> KeysOf(ActionCard a) => a.Lines.SelectMany(l => new[] { l.Device, l.Person }).Where(k => k != "").Distinct(StringComparer.OrdinalIgnoreCase);

    HashSet<string> OpenKeys(long share) => _cn.Rows("SELECT body FROM share_in WHERE share_id = ?1", share).SelectMany(r => KeysOf(Card(r[0]))).ToHashSet(StringComparer.OrdinalIgnoreCase);

    static ActionCard Card(string body) => JsonSerializer.Deserialize<ActionCard>(body, ShareJson)!;

    // ------------------------------------------------------------ what a front office may send

    // IT checks for itself what a front office sends. A front office only refuses IT's work on its own computer, and a
    // changed copy, or anybody with the passphrase, could send anything. Only what its own work changes is done here.

    /// <summary>The main line of what a front office may do here.</summary>
    static bool OfficeMain(string action) => action is "loan.out" or "loan.back" or "loan.due" or "repair.opened" or "repair.closed" or "undo";

    /// <summary>What it may change in a row here, table by table. Who a device is handed out to is not among them.</summary>
    static readonly Dictionary<string, string[]> OfficeChanges = new()
    {
        ["checkout"] = ["ended_at", "ended_by", "end_reason", "end_note", "return_reason", "due_at"],
        ["device"] = ["returned", "condition", "condition_note", "condition_at", "condition_by"],
        ["repair"] = ["loaner_device_id", "loaner_back", "person_id", "ticket"],
        ["missing"] = ["ended_at", "ended_by", "end_note"],
        ["maintenance"] = ["ticket"],
    };

    /// <summary>The rows it may add, and take away again when it undoes them. A checkout only when it is a loan.</summary>
    static readonly string[] OfficeRows = ["checkout", "repair", "maintenance"];

    const string Unreadable = "ATS couldn't read all of what the front office sent. Nothing was changed here. Keep what is here, and do it again at IT if it is needed.";

    static bool WellFormed(LineCard? l) => l is { Action: not null, Device: not null, Person: not null, Note: not null };

    static bool Malformed(ActionCard a) => a.Id == null || a.At == null || a.Station == null || a.Operator == null || a.Lines == null || a.Steps == null
        || a.Main < 0 || a.Main >= a.Lines.Count || !a.Lines.All(WellFormed) || a.Steps.Any(s => s is not { Table: not null, Key: not null, Col: not null });

    /// <summary>
    /// A front office works only on the devices IT shares with it (its school's, and its students'): a device
    /// of another school named in what it sent is refused, even from someone with the passphrase.
    /// </summary>
    string? NotTheirDevice(ActionCard a, long share)
    {
        if (_cn.Scalar("SELECT b.name FROM share s JOIN building b ON b.id = s.building_id WHERE s.id = ?1", share) is not string school) return "The school this front office is for isn't in the records here any more. Nothing was changed here.";
        var named = a.Lines.Select(l => l.Device).Concat(a.Steps.SelectMany(DevicesOfStep)).Where(x => x != "").Distinct(StringComparer.OrdinalIgnoreCase).ToList();
        if (named.Count == 0) return null;
        var theirs = CardsFor(school).Devices.Select(d => d.Serial).ToHashSet(StringComparer.OrdinalIgnoreCase);
        return named.FirstOrDefault(x => !theirs.Contains(x)) is { } serial
            ? $"The front office sent something it can't do: {serial} isn't one of {school}'s devices here. Nothing was changed here. Keep what is here." : null;
    }

    /// <summary>
    /// Every device a step touches, by serial: the device row itself, a device named in a column (a checkout's or a
    /// repair's device, a repair's loaner), and the device of a checkout, repair, missing or maintenance row it changes.
    /// </summary>
    IEnumerable<string> DevicesOfStep(StepCard x)
    {
        if (x.Table == "device") yield return x.Key;
        if (x.Col is "device_id" or "loaner_device_id")
            foreach (var v in new[] { x.Was, x.Now }) if (v.ValueKind == JsonValueKind.String) yield return v.GetString()!;
        // A new row: its columns are in one object.
        foreach (var o in new[] { x.Was, x.Now }.Where(v => v.ValueKind == JsonValueKind.Object))
            foreach (var col in new[] { "device_id", "loaner_device_id" })
                if (o.TryGetProperty(col, out var v) && v.ValueKind == JsonValueKind.String) yield return v.GetString()!;
        if (x.Table is "missing" or "maintenance") yield return x.Key.Split('|')[0];
        if (x.Table is "checkout" or "repair")
            foreach (var r in _cn.Rows($"SELECT d.serial FROM {x.Table} t JOIN device d ON d.id = t.device_id WHERE t.key = ?1" +
                (x.Table == "repair" ? " UNION SELECT d.serial FROM repair t JOIN device d ON d.id = t.loaner_device_id WHERE t.key = ?1" : ""), x.Key)) yield return r[0];
    }

    /// <summary>Why this isn't front office work, or null when it is.</summary>
    string? NotOfficeWork(ActionCard a)
    {
        if (Malformed(a)) return Unreadable;
        string No(string what) => $"The front office sent something it can't do: {what}. Nothing was changed here. Keep what is here.";
        if (!OfficeMain(a.Lines[a.Main].Action)) return No($"\"{a.Lines[a.Main].Action}\"");
        // Giving a repaired device back (PLANS.md: only IT closes a repair; the office gives it back once it is Ready).
        var giveBack = a.Lines[a.Main].Action == "repair.closed";
        if (giveBack && GiveBackProblem(a) is { } why) return No(why);
        // A temp loaner coming back goes to its own student again (PLANS.md, decisions 2026-12-23).
        var tempBack = a.Lines[a.Main].Action == "loan.back" && a.Steps.Any(s => s.Table == "checkout" && s.Col == "" && s.Now.ValueKind == JsonValueKind.Object && !(s.Now.TryGetProperty("kind", out var k) && k.ValueKind == JsonValueKind.String && k.GetString() == "loan"));
        if (tempBack && TempBackProblem(a) is { } whyNot) return No(whyNot);
        foreach (var s in a.Steps)
        {
            if (s.Col == "*" || s.Col == "")
            {
                if (!OfficeRows.Contains(s.Table)) return No($"{(s.Col == "" ? "adding to" : "taking away from")} {s.Table}");
                if (s.Col == "*") continue;
                if (s.Now.ValueKind != JsonValueKind.Object) return No($"a {s.Table} row with nothing in it");
                var columns = Columns(s.Table);
                var unknown = s.Now.EnumerateObject().Select(p => p.Name).FirstOrDefault(n => !columns.Contains(n));
                if (unknown != null) return No($"{s.Table}.{unknown}");
                if (s.Table == "checkout" && !giveBack && !tempBack && !(s.Now.TryGetProperty("kind", out var k) && k.ValueKind == JsonValueKind.String && k.GetString() == "loan")) return No("handing out a device that isn't a loan");
            }
            // Its work puts a device in repair or back in service; never Decommissioned, Lost or Stolen.
            else if (s.Table == "device" && s.Col == "condition" && !(s.Now.ValueKind == JsonValueKind.String && s.Now.GetString() is "InService" or "InRepair" or "NotCollected")) return No("making a device something other than in repair or in service");
            else if (!(OfficeChanges.TryGetValue(s.Table, out var cols) && cols.Contains(s.Col))
                && !(giveBack && (s.Table == "repair" && s.Col is "closed_at" or "outcome" || s.Table == "device" && s.Col is "building_id" or "flag_note"))
                && !(tempBack && s.Table == "device" && s.Col is "building_id" or "flag_note")) return No($"changing {s.Table}.{s.Col}");
        }
        return null;
    }

    /// <summary>
    /// A temp loaner back: the loan that ends was one of a student's own device, here, and the only device handed out is
    /// that one, to that student. Why not, or null.
    /// </summary>
    string? TempBackProblem(ActionCard a)
    {
        static string Text(JsonElement e) => e.ValueKind == JsonValueKind.String ? e.GetString()! : "";
        var ends = a.Steps.Where(s => s.Table == "checkout" && s.Col == "ended_at").Select(s => s.Key).ToList();
        var handed = a.Steps.Where(s => s.Table == "checkout" && s.Col == "" && s.Now.ValueKind == JsonValueKind.Object && !(s.Now.TryGetProperty("kind", out var k) && Text(k) == "loan")).ToList();
        if (ends.Count != 1 || handed.Count != 1) return "handing out a device that isn't a loan";
        if (_cn.Rows("SELECT d.serial, coalesce(p.external_id, '') FROM checkout c JOIN device d ON d.id = c.device_id LEFT JOIN person p ON p.id = c.lent_from_id WHERE c.key = ?1 AND c.kind = 'loan'", ends[0]).FirstOrDefault() is not { } l || l[1] == "")
            return "handing out a device that wasn't a temp loaner";
        var s = handed[0].Now;
        return s.TryGetProperty("device_id", out var dv) && Text(dv).Equals(l[0], StringComparison.OrdinalIgnoreCase) && s.TryGetProperty("person_id", out var pv) && Text(pv).Equals(l[1], StringComparison.OrdinalIgnoreCase)
            ? null : "handing a temp loaner to someone other than its own student";
    }

    /// <summary>
    /// A give-back is one repair closed by going back to its student, and IT marked it Ready here. The only device handed
    /// out is that repair's, to that repair's student. Why not, or null.
    /// </summary>
    string? GiveBackProblem(ActionCard a)
    {
        static string Text(JsonElement e) => e.ValueKind == JsonValueKind.String ? e.GetString()! : "";
        var closes = a.Steps.Where(s => s.Table == "repair" && s.Col == "closed_at").ToList();
        if (closes.Count != 1) return "closing a repair";
        var key = closes[0].Key;
        if (a.Steps.FirstOrDefault(s => s.Table == "repair" && s.Col == "outcome" && s.Key == key) is not { } outcome || Text(outcome.Now) is not ("Back to student" or "Swapped back"))
            return "closing a repair other than by giving it back";
        if (_cn.Rows("SELECT d.serial, coalesce(p.external_id, ''), coalesce(r.ready_at, '') FROM repair r JOIN device d ON d.id = r.device_id LEFT JOIN person p ON p.id = r.person_id WHERE r.key = ?1", key).FirstOrDefault() is not { } r || r[2] == "")
            return "giving back a repair IT hasn't marked Ready for pickup";
        var handed = a.Steps.Where(s => s.Table == "checkout" && s.Col == "" && s.Now.ValueKind == JsonValueKind.Object && !(s.Now.TryGetProperty("kind", out var k) && Text(k) == "loan")).ToList();
        if (handed.Count > 1 || handed.Any(s => !(s.Now.TryGetProperty("device_id", out var d) && Text(d).Equals(r[0], StringComparison.OrdinalIgnoreCase)
            && s.Now.TryGetProperty("person_id", out var p) && Text(p).Equals(r[1], StringComparison.OrdinalIgnoreCase))))
            return "handing out a device that isn't the repaired one, to its student";
        return null;
    }

    /// <summary>The columns a table has here.</summary>
    HashSet<string> Columns(string table) => [.. _cn.Rows("SELECT name FROM pragma_table_info(?1)", table).Select(r => r[0])];

    /// <summary>Not a clash, and not something that goes away by trying again: a row that doesn't fit these records.</summary>
    static bool Unusable(Exception e) => e is not (ClashException or IOException or OperationCanceledException or OutOfMemoryException) && e is not SqliteException { SqliteErrorCode: 5 or 6 };

    static string CouldNot(Exception e) => $"ATS couldn't do what the front office sent ({e.Message}). Nothing was changed here. Keep what is here, or update ATS on both computers and use the front office's.";

    /// <summary>Does here what was done there, as it was done there. Force: what is in its way here gives way.</summary>
    void DoTheirs(ActionCard a, bool force, long share)
    {
        if (NotOfficeWork(a) is { } no) throw new ClashException(no, true);
        if (NotTheirDevice(a, share) is { } other) throw new ClashException(other, true);
        if (_cn.Scalar("SELECT 1 FROM event WHERE id = ?1", a.Id) != null) return;     // read twice
        using var c = new Change(this, _cn, a.Id, a.At, a.Station, a.Operator);
        long Dev(string serial) => _cn.Scalar("SELECT id FROM device WHERE serial = ?1", serial) as long? ?? throw new ClashException($"There is no device with serial {serial} in the records here.", true);
        long Who(string key) => _cn.Scalar("SELECT id FROM person WHERE external_id = ?1", key) as long? ?? throw new ClashException($"{key} is not a student in the records here.", true);
        object? Value(string col, JsonElement v) => v.ValueKind != JsonValueKind.String ? Change.Value(v) : col switch { "device_id" or "loaner_device_id" => Dev(v.GetString()!), "person_id" or "lent_from_id" => Who(v.GetString()!), _ => v.GetString() };
        long? Row(StepCard s)
        {
            if (Keyed.TryGetValue(s.Table, out var key)) return _cn.Scalar($"SELECT id FROM {s.Table} WHERE {key} = ?1", s.Key) as long?;
            var k = s.Key.Split('|', 3);
            return s.Table == "missing" ? _cn.Scalar("SELECT max(id) FROM missing WHERE device_id = ?1 AND started_at = ?2", Dev(k[0]), k[1]) as long?
                : s.Table == "maintenance" ? _cn.Scalar("SELECT max(id) FROM maintenance WHERE device_id = ?1 AND at = ?2 AND type = ?3", Dev(k[0]), k[1], k[2]) as long? : throw new ClashException("It was done by a newer version of ATS. Update this one first.", true);
        }
        // Somebody has it here, or they have another one.
        void Free(long device, long person, string kind, bool one, string key)
        {
            var d = GetDevice(device);
            if (d.Asset == "") throw new ClashException($"{d.Serial} has no asset tag here any more.", true);
            var inWay = ReadDevices("WHERE c.key <> ?3 AND (d.id = ?1 OR (?4 = 1 AND c.person_id = ?2 AND c.kind = ?5 AND c.one_per_person = 1))", device, person, key, one ? 1 : 0, kind);
            if (inWay.Count > 0 && !force) throw new ClashException(string.Join(" ", inWay.Select(x => $"{x.Asset} is {(x.Holder!.Loan ? "on loan to" : "with")} {x.Holder} here.")));
            foreach (var x in inWay) { EndCheckout(c, x.Holder!, "returned", "the front office's record was used"); c.Log(x.Holder!.Loan ? "loan.back" : "handout.returned", x, x.Holder.PersonId, "the front office's record was used", x.Asset); }
        }
        var done = new HashSet<(string, string)>();        // that part is so here already
        try
        {
            foreach (var s in a.Steps)
            {
                if (done.Contains((s.Table, s.Key))) continue;
                var id = Row(s);
                if (s.Col == "")
                {
                    if (id != null && s.Table != "maintenance") continue;
                    var cells = s.Now.EnumerateObject().Select(p => (p.Name, Value(p.Name, p.Value))).ToArray();
                    object? Cell(string col) => cells.First(x => x.Name == col).Item2;
                    if (s.Table == "checkout") Free((long)Cell("device_id")!, (long)Cell("person_id")!, (string)Cell("kind")!, Cell("one_per_person") is 1L, s.Key);
                    if (s.Table == "repair" && OpenRepair(GetDevice((long)Cell("device_id")!)) is { } mine)
                    {
                        if (!force) throw new ClashException($"{mine.Asset} was sent for repair here too: {mine.Problem}.");
                        c.Set("repair", mine.Id, ("closed_at", c.At), ("outcome", "The front office's repair was used"));
                    }
                    c.Insert(s.Table, cells);
                    continue;
                }
                // Something they did before was not used here, or was undone here: there is nothing to do this to.
                if (id is not { } row) continue;
                if (s.Col == "*")
                {
                    if (s.Table == "repair" && !force && _cn.Record("SELECT ready_at, closed_at, ticket, problem FROM repair WHERE id = ?1", row)!.Any(x => !Change.Same(x.Value, s.Was.GetProperty(x.Key))))
                        throw new ClashException($"The repair of {GetDevice(DeviceOf("repair", row)!.Value).Asset} has been worked on here since.");
                    if (s.Table == "checkout" && _cn.Scalar("SELECT kind FROM checkout WHERE id = ?1", row) as string != "loan")
                        throw new ClashException("The front office sent something it can't do: taking back a device that isn't a loan. Nothing was changed here. Keep what is here.", true);
                    c.Delete(s.Table, row);
                    continue;
                }
                var here = _cn.Scalar($"SELECT {s.Col} FROM {s.Table} WHERE rowid = ?1", row); if (here is DBNull) here = null;
                object? was = Value(s.Col, s.Was), now = Value(s.Col, s.Now);
                if (s.Col == "ended_at" && now != null && here != null) { done.Add((s.Table, s.Key)); continue; }         // both took it back
                if (s.Col == "condition" && Equals(here, now)) { done.Add((s.Table, s.Key)); continue; }
                if (!Equals(here, was) && !Equals(here, now) && !force && s.Col is "ended_at" or "condition" or "due_at" or "loaner_back" or "loaner_device_id" or "person_id")
                    throw new ClashException(Differs(s, row));
                if (s.Col == "ended_at" && now == null && s.Table == "checkout")
                {
                    var o = _cn.Record("SELECT device_id, person_id, kind, one_per_person, key FROM checkout WHERE id = ?1", row)!;
                    Free((long)o["device_id"]!, (long)o["person_id"]!, (string)o["kind"]!, o["one_per_person"] is 1L, (string)o["key"]!);
                }
                c.Set(s.Table, row, (s.Col, now));
            }
        }
        catch (SqliteException e) when (e.SqliteErrorCode == 19) { throw new ClashException("Something else has taken its place here."); }
        for (var i = 0; i < a.Lines.Count; i++)
        {
            var l = a.Lines[i]; var undoes = i == a.Main && a.Undoes is { } u && _cn.Scalar("SELECT 1 FROM event WHERE id = ?1", u) != null ? u : null;
            c.Log(l.Action, l.Device == "" ? null : GetDevice(Dev(l.Device)), l.Person == "" ? null : Who(l.Person), l.Note, l.Detail, i == a.Main, undoes);
        }
        c.Commit();
    }

    string Differs(StepCard s, long row)
    {
        var d = GetDevice(DeviceOf(s.Table, row)!.Value); var name = d.Asset == "" ? d.Serial : d.Asset;
        return s.Col switch
        {
            "condition" => $"{name} is marked {d.ConditionText} here.",
            "due_at" => $"Its due date was changed here too: {name} is {Words.Due(d.Holder?.Due, Now)}.",
            "ended_at" => $"{name}: {(d.Holder != null ? $"it is with {d.Holder}" : "it was taken back")} here since.",
            _ => $"The repair of {name} was changed here too.",
        };
    }

    // ------------------------------------------------------------ what IT decides

    public List<Clash> Clashes() => [.. _cn.Rows("""
        SELECT i.id, b.name, i.body, i.why, i.share_id FROM share_in i JOIN share s ON s.id = i.share_id JOIN building b ON b.id = s.building_id WHERE i.state = 'clash' ORDER BY i.share_id, i.seq
        """).Select(r =>
        {
            var a = Card(r[2]);
            return new Clash(long.Parse(r[0]), r[1], a.At, a.Operator, TheyDid(a), r[3], _cn.Rows("SELECT body FROM share_in WHERE share_id = ?1 AND state = 'waiting'", long.Parse(r[4])).Count(w => KeysOf(Card(w[0])).Intersect(KeysOf(a), StringComparer.OrdinalIgnoreCase).Any()));
        })];

    /// <summary>What the front office did, in a sentence: "31008: Lent to Ada Lark (1000001). 31001: Sent for repair".</summary>
    string TheyDid(ActionCard a) => string.Join(". ", a.Lines.Where((l, i) => i == a.Main || l.Action.StartsWith("loan.", StringComparison.Ordinal) || l.Action == "repair.opened").Select(l =>
    {
        var who = l.Person == "" ? "" : _cn.Scalar("SELECT name || ' (' || external_id || ')' FROM person WHERE external_id = ?1", l.Person) as string ?? l.Person;
        var name = _cn.Scalar("SELECT t.asset_id FROM tag t JOIN device d ON d.id = t.device_id WHERE d.serial = ?1 AND t.ended_at IS NULL", l.Device) as string ?? l.Device;
        return $"{name}: {Describe(l.Action, who, l.Detail is { ValueKind: JsonValueKind.String } t ? t.GetString()! : "", "")}";
    }));

    /// <summary>Use the front office's, or keep what is here. What waited behind it follows.</summary>
    public Result Settle(long clash, bool theirs)
    {
        if (NeedsSignIn) throw new RefusedException(SignInFirst);
        var row = _cn.Rows("SELECT share_id, body FROM share_in WHERE id = ?1 AND state = 'clash'", clash).FirstOrDefault() ?? throw new RefusedException("That has been settled already.");
        var share = long.Parse(row[0]); var a = Card(row[1]); var what = TheyDid(a);
        if (theirs)
        {
            try { DoTheirs(a, true, share); }
            catch (ClashException e) { throw new RefusedException($"The front office's can't be used: {e.Message} Keep what is here."); }
            catch (Exception e) when (Unusable(e)) { throw new RefusedException($"The front office's can't be used: {CouldNot(e)}"); }
        }
        else
        {
            using var c = new Change(this, _cn) { AnySchool = true };
            var lines = 0;
            foreach (var l in a.Lines.DistinctBy(l => l.Device))
                if (_cn.Scalar("SELECT id FROM device WHERE serial = ?1", l.Device) is long d) { c.Log("share.kept", GetDevice(d), null, what, a.Id); lines++; }
            if (lines == 0) c.Log("share.kept", null, null, what, a.Id);
            // Not known what it was about: the front office gets all of IT's records again.
            if (a.Lines.Count == 0) _cn.Run("UPDATE share SET fresh = 1 WHERE id = ?1", share);
            c.Commit();
        }
        _cn.Run("DELETE FROM share_in WHERE id = ?1", clash);
        Again(share, a);
        // In the order they were done. One may not fit either, and then the ones after it still wait.
        foreach (var w in _cn.Rows("SELECT id, body FROM share_in WHERE share_id = ?1 AND state = 'waiting' ORDER BY seq", share).ToList())
        {
            var next = Card(w[1]); var before = _cn.Rows("SELECT body FROM share_in WHERE share_id = ?1 AND id < ?2", share, long.Parse(w[0])).SelectMany(r => KeysOf(Card(r[0]))).ToHashSet(StringComparer.OrdinalIgnoreCase);
            if (KeysOf(next).Any(before.Contains)) continue;
            try { DoTheirs(next, false, share); _cn.Run("DELETE FROM share_in WHERE id = ?1", w[0]); Again(share, next); }
            catch (ClashException e) { _cn.Run("UPDATE share_in SET state = 'clash', why = ?2 WHERE id = ?1", w[0], e.Message); }
            catch (Exception e) when (Unusable(e)) { _cn.Run("UPDATE share_in SET state = 'clash', why = ?2 WHERE id = ?1", w[0], CouldNot(e)); }
        }
        return new(theirs ? "FRONT OFFICE'S USED" : "KEPT AS IT IS HERE", $"{what}. {(theirs ? "That is in the records here now." : "That was not done here. The front office is told how it stands.")}", "ok");
    }
}
