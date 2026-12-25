using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using Ats.Data;

namespace Ats.Core;

// ---------------------------------------------------------------- what goes in the Sheet

/// <summary>One row of the Sheet. IT sends how things stand (cards), the front office what it did (an action).</summary>
sealed record ShareMessage(string Type, string From)
{
    /// <summary>Which front office it is for.</summary>
    public string To { get; init; } = "";
    /// <summary>The last row of the front office's that IT has read.</summary>
    public long Ack { get; init; }
    /// <summary>Start: what follows is everything, and replaces what is there. More: it goes on in the next row.</summary>
    public bool Start { get; init; }
    public bool More { get; init; }
    /// <summary>Rows after Ack got lost in the Sheet: send them again.</summary>
    public bool Again { get; init; }
    public SchoolCard? School { get; init; }
    public Dictionary<string, string>? Settings { get; init; }
    public List<PersonCard>? People { get; init; }
    public List<DeviceCard>? Devices { get; init; }
    public ActionCard? Action { get; init; }
}

sealed record SchoolCard(string Name, string Ou, Dictionary<string, string> Grades);
/// <summary>Gone: not at this school any more.</summary>
sealed record PersonCard(string Id, string Name, string Kind, string Grade, string Homeroom, string Email, string Ou, bool Gone = false);
/// <summary>From: a temp loaner's own student (their ID), or null; left out of the card when null, so older cards hash the same.</summary>
sealed record HolderCard(string Key, string Person, string Name, string Kind, bool Loan, bool One, string At, string By, string Note, string Due, string? From = null);
sealed record MissingCard(string At, string By, string Note, string Person);
sealed record RepairCard(string Key, string Person, string Name, string Kind, string Problem, string Ticket, string Loaner, bool Back, bool Warranty, string At, string By, string Ready);
sealed record DeviceCard(string Serial, string Asset, string Type = "", string School = "", string Condition = "InService", string Note = "", string At = "", string By = "", bool Returned = false, string Flag = "", bool Loaner = false,
    HolderCard? Holder = null, MissingCard? Missing = null, RepairCard? Repair = null, bool Gone = false);

/// <summary>What was done at the front office, with serials, student IDs and keys in place of row numbers, which differ between databases.</summary>
sealed record ActionCard(string Id, string At, string Station, string Operator, string? Undoes, int Main, List<LineCard> Lines, List<StepCard> Steps);
sealed record LineCard(string Action, string Device, string Person, string Note, JsonElement? Detail);
/// <summary>As in Change.Step. Key: what finds the row in any database.</summary>
sealed record StepCard(string Table, string Key, string Col, JsonElement Was, JsonElement Now);

/// <summary>A Sheet this computer shares through, and how that stands.</summary>
public sealed record Share(long Id, string School, string Sheet, bool It, long OutSeq, long InSeq, long InRow, bool Replaced, string SyncedAt, int Waiting, int Clashes, bool Known);

/// <summary>Something the front office did that doesn't fit with what was done here.</summary>
public sealed record Clash(long Id, string School, string At, string By, string What, string Why, int Behind);

/// <summary>
/// Sharing with a front office (MIGRATION.md). Each side works on its own records, and the Sheet carries what is new:
/// the front office sends each thing it did, and IT sends every device and student that is different now. Nothing here
/// talks to Google: the hub carries the rows.
/// </summary>
public sealed partial class Station
{
    public const string ItTab = "IT", OfficeTab = "Front office";
    /// <summary>A cell takes 50,000 characters, and what is encrypted is a third longer.</summary>
    const int CellMax = 30_000, TextMax = 500;

    static readonly JsonSerializerOptions ShareJson = new() { DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingDefault, PropertyNamingPolicy = JsonNamingPolicy.CamelCase, Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping };
    static string Text(ShareMessage m) => JsonSerializer.Serialize(m, ShareJson);
    static string Short(string text) => text.Length <= TextMax ? text : text[..(char.IsHighSurrogate(text[TextMax - 1]) ? TextMax - 1 : TextMax)] + "...";

    /// <summary>The records were replaced by IT's as a whole: whatever the desk had in hand is from before, before anything else is scanned.</summary>
    public Action WhenRenewed { get; set; } = () => { };

    public List<Share> Shares() => [.. _cn.Rows("""
        SELECT s.id, coalesce(b.name, ''), s.sheet, s.side, s.out_seq, s.in_seq, s.in_row, s.replaced, s.synced_at, (SELECT count(*) FROM share_out o WHERE o.share_id = s.id AND o.sent <> 1 AND (s.side = 'it' OR o.devices <> '[]')),
          (SELECT count(*) FROM share_in i WHERE i.share_id = s.id AND i.state = 'clash'), s.them
        FROM share s LEFT JOIN building b ON b.id = s.building_id ORDER BY b.name
        """).Select(r => new Share(long.Parse(r[0]), r[1], r[2], r[3] == "it", long.Parse(r[4]), long.Parse(r[5]), long.Parse(r[6]), r[7] == "1", r[8], int.Parse(r[9]), int.Parse(r[10]), r[11] != ""))];

    Share GetShare(long id) => Shares().Find(s => s.Id == id) ?? throw new RefusedException("That Sheet is not connected any more.");

    /// <summary>Goes up with everything done here: whether there may be something new to send.</summary>
    public long LastEvent => _cn.Scalar("SELECT max(seq) FROM event") as long? ?? 0;

    // ------------------------------------------------------------ connecting

    /// <summary>Whether a Sheet can be connected for this school. Asked before Google is.</summary>
    public void NeedShareable(string school, string sheet)
    {
        if (NeedsSignIn && !Office) throw new RefusedException(SignInFirst);
        if (Shares().Exists(s => s.Sheet == sheet)) throw new RefusedException("That Sheet is connected already.");
        if (Office ? Shares().Count > 0 : Shares().Exists(s => s.School == school)) throw new RefusedException($"{(Office ? "This front office" : school)} has a Sheet already. Disconnect that one first.");
        if (!Office && !Buildings().Contains(school)) throw new RefusedException(Buildings().Count == 0 ? "Add the school to the list of schools first." : "Pick the school this Sheet is for.");
    }

    /// <summary>
    /// The Sheet is there and the passphrase fits. What is in it already was read by whoever was connected before: this
    /// side starts after that, and the front office gets everything afresh.
    /// </summary>
    public Result ConnectShare(string school, string sheet, List<(long Seq, string? Body)> mine, List<(long Seq, string? Body)> theirs)
    {
        NeedShareable(school, sheet);
        var (outTail, inTail, them, fresh) = StartAt(mine, theirs);
        // Another front office computer on this Sheet with work IT hasn't read yet: that work would be lost (the two would
        // number their rows the same way). It goes up first; then this one can be set up.
        if (Office)
        {
            var done = mine.Select(r => (r.Seq, Message: r.Body == null ? null : Read(r.Body))).Where(r => r.Message?.Type == "done").ToList();
            var acks = theirs.Select(r => r.Body == null ? null : Read(r.Body)).Where(m => m != null).GroupBy(m => m!.To).ToDictionary(g => g.Key, g => g.Max(m => m!.Ack));
            var waiting = done.Count(r => r.Seq > acks.GetValueOrDefault(r.Message!.From));
            if (waiting > 0)
                throw new RefusedException($"Another front office computer used this Sheet, and {waiting} thing{(waiting == 1 ? "" : "s")} it did {(waiting == 1 ? "hasn't" : "haven't")} reached IT yet. " +
                    "Start ATS on that computer and on IT's, and wait a minute for them to go up. Then close ATS on the old computer and set this one up again.");
        }
        using (var c = new Change(this, _cn, always: Office))
        {
            var place = Office ? null : _cn.Scalar("SELECT id FROM building WHERE name = ?1 AND listed = 1", school);
            c.Bulk("INSERT INTO share(building_id, sheet, side, me, them, out_seq, in_seq, fresh) VALUES(?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)", place, sheet, Office ? "office" : "it", Guid.NewGuid().ToString("N"), them, outTail, inTail, fresh);
            if (Office) Hello((long)_cn.Scalar("SELECT last_insert_rowid()")!);
            c.Log("share", null, null, Office ? "connected to IT" : $"connected to the front office of {school}");
            c.Commit();
        }
        _sentAt.Clear();
        return Office ? new("CONNECTED TO IT", "IT's records for this school come as soon as ATS is running at IT's computer, and then replace the ones here. Until then nothing is different.", "ok")
            : new("CONNECTED", $"The front office of {school} can connect to the same Sheet now, with the same passphrase. It gets {school}'s students and devices, and nothing of the other schools.", "ok");
    }

    /// <summary>
    /// Where this side starts in a Sheet somebody used before: after what is in its own tab. The front office may have been
    /// here first; what it did since IT read that tab last still has to be done here.
    /// </summary>
    (long Out, long In, string Them, int Fresh) StartAt(List<(long Seq, string? Body)> mine, List<(long Seq, string? Body)> theirs)
    {
        static long Tail(List<(long Seq, string? Body)> rows) => rows.Count == 0 ? 0 : rows.Max(r => r.Seq);
        var (outTail, inTail, them, fresh) = (Tail(mine), Tail(theirs), "", 0);
        if (!Office && theirs.Select(r => (r.Seq, Message: r.Body == null ? null : Read(r.Body))).LastOrDefault(r => r.Message?.Type == "hello") is { Message: { } hello } first)
        {
            var read = mine.Select(r => r.Body == null ? null : Read(r.Body)).Where(m => m?.To == hello.From).Select(m => m!.Ack).DefaultIfEmpty(0).Max();
            (inTail, them, fresh) = read >= first.Seq ? (read, hello.From, 1) : (first.Seq - 1, "", 0);
        }
        return (outTail, inTail, them, fresh);
    }

    /// <summary>
    /// Another tech desk of the group had this Sheet, and now this one takes its turn: it carries on after what is in the
    /// Sheet, and the front office gets everything afresh. Done in the background, so nobody has to be signed in.
    /// </summary>
    public void TakeTurn(string school, string sheet, List<(long Seq, string? Body)> mine, List<(long Seq, string? Body)> theirs)
    {
        if (Office) throw new RefusedException("Only a tech desk takes turns with a Sheet.");
        var (outTail, inTail, them, fresh) = StartAt(mine, theirs);
        using var tx = _cn.BeginTransaction();
        if (_cn.Scalar("SELECT id FROM share WHERE sheet = ?1", sheet) is long id)
        {
            _cn.Run("UPDATE share SET out_seq = ?2, in_seq = ?3, in_row = 0, them = ?4, fresh = ?5, replaced = 0 WHERE id = ?1", id, outTail, inTail, them, fresh);
            _cn.Run("DELETE FROM share_out WHERE share_id = ?1", id);
            _cn.Run("DELETE FROM share_seen WHERE share_id = ?1", id);
        }
        else
        {
            var place = _cn.Scalar("SELECT id FROM building WHERE name = ?1", school) ?? throw new RefusedException($"{school} isn't in the list of schools here.");
            _cn.Run("INSERT INTO share(building_id, sheet, side, me, them, out_seq, in_seq, fresh) VALUES(?1, ?2, 'it', ?3, ?4, ?5, ?6, ?7)", place, sheet, Guid.NewGuid().ToString("N"), them, outTail, inTail, fresh);
            id = (long)_cn.Scalar("SELECT last_insert_rowid()")!;
        }
        tx.Commit();
        ShareChecked.Remove(id); _sentAt.Remove(id);
    }

    /// <summary>Another tech desk disconnected this Sheet: it goes here too, unless something here still needs deciding.</summary>
    public void DropShare(string sheet)
    {
        if (Shares().Find(s => s.Sheet == sheet && s.It) is not { Clashes: 0 } s) return;
        _cn.Run("DELETE FROM share WHERE id = ?1", s.Id);
        ShareChecked.Remove(s.Id); _sentAt.Remove(s.Id);
    }

    public Result DisconnectShare(long id)
    {
        var s = GetShare(id);
        if (s.Clashes > 0) throw new RefusedException("First decide what counts, for what the front office did that doesn't fit. After disconnecting that can't be done any more.");
        using (var c = new Change(this, _cn, always: Office))
        {
            c.Bulk("DELETE FROM share WHERE id = ?1", id);
            c.Log("share", null, null, s.It ? $"disconnected from the front office of {s.School}" : "disconnected from IT");
            c.Commit();
        }
        return new("DISCONNECTED", $"{(s.It ? $"Nothing is shared with the front office of {s.School} any more." : "What is done here stays here now.")} The Sheet itself is left as it is.", "warn");
    }

    /// <summary>The front office says who it is, and IT answers with everything.</summary>
    void Hello(long id)
    {
        var me = (string)_cn.Scalar("SELECT me FROM share WHERE id = ?1", id)!;
        Queue(id, Text(new("hello", me)), []);
        _cn.Run("UPDATE share SET hello = out_seq WHERE id = ?1", id);
    }

    void Queue(long id, string body, IReadOnlyCollection<string> devices)
    {
        _cn.Run("UPDATE share SET out_seq = out_seq + 1 WHERE id = ?1", id);
        _cn.Run("INSERT INTO share_out(share_id, seq, body, devices) SELECT id, out_seq, ?2, ?3 FROM share WHERE id = ?1", id, body, JsonSerializer.Serialize(devices));
    }

    // ------------------------------------------------------------ carrying rows

    /// <summary>
    /// Asked once each time ATS starts, and after a backup was put back: how far this side's own tab goes. When that is
    /// further than these records know, they are older than the Sheet.
    /// </summary>
    public void ShareTail(long id, long tail)
    {
        var s = GetShare(id);
        using var tx = _cn.BeginTransaction();
        if (tail > s.OutSeq)
        {
            // IT says it all again. What the front office still has to send goes after what is there: IT knows each by its own ID.
            var unsent = s.It ? [] : _cn.Rows("SELECT body, devices FROM share_out WHERE share_id = ?1 ORDER BY seq", id).ToList();
            _cn.Run("DELETE FROM share_out WHERE share_id = ?1", id);
            _cn.Run("UPDATE share SET out_seq = ?2, fresh = 1 WHERE id = ?1", id, tail);
            foreach (var r in unsent) Queue(id, r[0], JsonSerializer.Deserialize<string[]>(r[1])!);
            if (!s.It) Hello(id);
        }
        else if (s.It) _cn.Run("DELETE FROM share_out WHERE share_id = ?1 AND seq <= ?2", id, tail);
        else _cn.Run("UPDATE share_out SET sent = 1 WHERE share_id = ?1 AND seq <= ?2 AND sent = 0", id, tail);
        tx.Commit();
    }

    /// <summary>What has to go in the Sheet now, in order. It is asked for again until it is known to have arrived.</summary>
    public List<(long Seq, string Body)> ShareOutgoing(long id)
    {
        var s = GetShare(id);
        if (s.Replaced) return [];
        if (s.It) SendCards(s);
        return [.. _cn.Rows("SELECT seq, body FROM share_out WHERE share_id = ?1 AND sent <> 1 ORDER BY seq", id).Select(r => (long.Parse(r[0]), r[1]))];
    }

    public void ShareSent(long id, long seq) => _cn.Run(GetShare(id).It ? "DELETE FROM share_out WHERE share_id = ?1 AND seq <= ?2" : "UPDATE share_out SET sent = 1 WHERE share_id = ?1 AND seq <= ?2", id, seq);

    /// <summary>Sent and read without a problem.</summary>
    public void ShareSynced(long id) => _cn.Run("UPDATE share SET synced_at = ?2 WHERE id = ?1", id, Stamp);
    string Stamp => Now.UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ssZ", CultureInfo.InvariantCulture);

    /// <summary>
    /// Rows read from the other side's tab, Body null when one couldn't be opened, and how far down the tab they went.
    /// Each is done once, in order. When one is missing nothing after it is done: it is asked for again.
    /// </summary>
    public void ShareIncoming(long id, IEnumerable<(long Seq, string? Body)> rows, long inRow)
    {
        var s = GetShare(id); var next = s.InSeq + 1; var lost = false;
        var good = new List<(long Seq, ShareMessage Message)>();
        foreach (var r in rows.Where(r => r.Seq > s.InSeq).GroupBy(r => r.Seq).OrderBy(g => g.Key))
        {
            var m = r.Select(x => x.Body == null ? null : Read(x.Body)).FirstOrDefault(x => x != null);
            // Everything is sent from the start again: what was lost before it doesn't matter.
            if (m is { Start: true }) (lost, next) = (false, r.Key);
            if (r.Key != next || m == null) lost = true;
            if (lost) continue;
            good.Add((r.Key, m!)); next++;
        }
        if (s.It) foreach (var (seq, m) in good) { FromOffice(s, seq, m); _cn.Run("UPDATE share SET in_seq = ?2 WHERE id = ?1", id, seq); }
        // Everything at once takes several rows: it waits until the last of them is there.
        else if (!FromIt(id, good) && !lost) return;
        // With a gap the whole tab is read again next time: what was lost comes back at the end of it.
        _cn.Run("UPDATE share SET in_row = ?2 WHERE id = ?1", id, lost ? 0 : inRow);
        if (lost && _asked.GetValueOrDefault(id, -1) != next)
        {
            _asked[id] = next;
            using var tx = _cn.BeginTransaction();
            if (s.It) Queue(id, Text(new("cards", Me(id)) { To = Them(id), Ack = next - 1, Again = true }), []); else Hello(id);
            tx.Commit();
        }
        if (!lost) _asked.Remove(id);
    }

    readonly Dictionary<long, long> _asked = [];
    /// <summary>A share whose own tab hasn't been looked at since ATS started, or since the records were put back.</summary>
    public HashSet<long> ShareChecked { get; } = [];
    string Me(long id) => (string)_cn.Scalar("SELECT me FROM share WHERE id = ?1", id)!;
    string Them(long id) => (string)_cn.Scalar("SELECT them FROM share WHERE id = ?1", id)!;

    static ShareMessage? Read(string body) { try { return JsonSerializer.Deserialize<ShareMessage>(body, ShareJson); } catch (JsonException) { return null; } }

    // ------------------------------------------------------------ cards

    static readonly string CardSql = """
        SELECT d.serial AS v_serial, t.asset_id AS v_asset, d.type AS v_type, b.name AS v_school, d.condition AS v_condition, d.condition_note AS v_condition_note,
          d.condition_at AS v_condition_at, d.condition_by AS v_condition_by, d.returned AS v_returned, d.flag_note AS v_flag_note, d.is_loaner AS v_is_loaner,
          c.key AS v_c_key, p.external_id AS v_p_id, p.name AS v_p_name, p.kind AS v_p_kind, c.kind AS v_c_kind, c.one_per_person AS v_c_one,
          c.started_at AS v_c_since, c.started_by AS v_c_by, c.note AS v_c_note, c.due_at AS v_c_due, (SELECT lp.external_id FROM person lp WHERE lp.id = c.lent_from_id) AS v_c_from,
          m.started_at AS v_m_since, m.started_by AS v_m_by, m.note AS v_m_note, mp.external_id AS v_m_person,
          r.key AS v_r_key, rp.external_id AS v_r_person, rp.name AS v_r_name, rp.kind AS v_r_kind, r.problem AS v_r_problem, r.ticket AS v_r_ticket,
          ld.serial AS v_r_loaner, r.loaner_back AS v_r_loaner_back, r.warranty AS v_r_warranty, r.opened_at AS v_r_opened_at, r.opened_by AS v_r_opened_by, r.ready_at AS v_r_ready_at
        FROM device d
        JOIN tag t ON t.device_id = d.id AND t.ended_at IS NULL
        LEFT JOIN building b ON b.id = d.building_id
        LEFT JOIN checkout c ON c.device_id = d.id AND c.ended_at IS NULL LEFT JOIN person p ON p.id = c.person_id
        LEFT JOIN missing m ON m.device_id = d.id AND m.ended_at IS NULL LEFT JOIN person mp ON mp.id = m.person_id
        LEFT JOIN repair r ON r.id = (SELECT max(x.id) FROM repair x WHERE x.device_id = d.id AND x.closed_at IS NULL) LEFT JOIN person rp ON rp.id = r.person_id LEFT JOIN device ld ON ld.id = r.loaner_device_id

        """;

    IEnumerable<DeviceCard> Cards(string where, params object?[] args) => _cn.Named(CardSql + where, args).Select(r => new DeviceCard(
        r["v_serial"], r["v_asset"], r["v_type"], r["v_school"], r["v_condition"], Short(r["v_condition_note"]), r["v_condition_at"], r["v_condition_by"], r["v_returned"] == "1",
        Short(r["v_flag_note"]), r["v_is_loaner"] == "1",
        r["v_c_key"] == "" ? null : new(r["v_c_key"], r["v_p_id"], r["v_p_name"], r["v_p_kind"], r["v_c_kind"] == "loan", r["v_c_one"] == "1", r["v_c_since"], r["v_c_by"], Short(r["v_c_note"]), r["v_c_due"], r["v_c_from"] == "" ? null : r["v_c_from"]),
        r["v_m_since"] == "" ? null : new(r["v_m_since"], r["v_m_by"], Short(r["v_m_note"]), r["v_m_person"]),
        r["v_r_key"] == "" ? null : new(r["v_r_key"], r["v_r_person"], r["v_r_name"], r["v_r_kind"], Short(r["v_r_problem"]), r["v_r_ticket"], r["v_r_loaner"], r["v_r_loaner_back"] == "1",
            r["v_r_warranty"] == "1", r["v_r_opened_at"], r["v_r_opened_by"], r["v_r_ready_at"])));

    static string Hash(object card) => Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(JsonSerializer.Serialize(card, ShareJson))), 0, 12);
}
