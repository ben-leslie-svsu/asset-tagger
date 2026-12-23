using System.Security.Cryptography;
using System.Text;
using Ats.Data;

namespace Ats.Core;

/// <summary>
/// Front office mode (MIGRATION.md): a desk with records of its own that lends its school's loaners and takes them back,
/// sends broken devices for repair, and sees what IT has marked missing. Everything else is IT's, and is refused here
/// whatever asks for it.
/// </summary>
public sealed partial class Station
{
    public const string ItDoesThat = "This computer is the front office desk. IT does that at their own station. Nothing was changed.";
    public const string OfficeProblem = "Brought to the front office";

    /// <summary>What the front office was told is wrong, or that it was brought in.</summary>
    public static string OfficeSaid(string problem) => problem.Trim() is "" ? OfficeProblem : problem.Trim();

    public bool Office => Settings.Office;

    /// <summary>What a front office may do, by the main line of its history.</summary>
    static bool OfficeMay(string action) => action is "loan.out" or "loan.back" or "loan.due" or "repair.opened" or "repair.closed" or "undo" or "station-mode" or "share" or "it.update";

    /// <summary>What the front office has in hand isn't missing, whatever IT marked: lending it, taking it back or sending it for repair says so.</summary>
    void InHand(Change c, Device d) { if (Office && d.MissingSince != "") MarkFoundStep(c, d, "brought to the front office"); }

    internal void NeedAllowed(string action) { if (Office && !OfficeMay(action)) throw new RefusedException(ItDoesThat); }

    // ------------------------------------------------------------ turning it on and off

    /// <summary>Salted and slow (PBKDF2), so the PIN can't be found from what is kept by trying every PIN.</summary>
    static string PinHash(string pin)
    {
        var salt = RandomNumberGenerator.GetBytes(16);
        return $"pbkdf2${PinRounds}${Convert.ToHexStringLower(salt)}${Convert.ToHexStringLower(Rfc2898DeriveBytes.Pbkdf2(pin, salt, PinRounds, HashAlgorithmName.SHA256, 32))}";
    }
    const int PinRounds = 210_000;

    /// <summary>The current ATS keeps one SHA-256 of it. That still works, and is replaced by the slow kind once the PIN is used.</summary>
    static bool PinFits(string pin, string kept)
    {
        try
        {
            if (kept.Split('$') is ["pbkdf2", var n, var salt, var hash] && int.TryParse(n, out var rounds))
            {
                var want = Convert.FromHexString(hash);
                return CryptographicOperations.FixedTimeEquals(Rfc2898DeriveBytes.Pbkdf2(pin, Convert.FromHexString(salt), rounds, HashAlgorithmName.SHA256, want.Length), want);
            }
            return CryptographicOperations.FixedTimeEquals(Encoding.ASCII.GetBytes(Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes($"ATS-office|{pin}")))), Encoding.ASCII.GetBytes(kept.ToLowerInvariant()));
        }
        catch (FormatException) { return false; }
    }

    public bool OfficePin => Settings.OfficePinHash != "";

    public Result UseOffice(string pin)
    {
        if (Office) throw new RefusedException("This is the front office desk already.");
        if (Shares().Count > 0) throw new RefusedException("This computer shares with a front office. Disconnect that Google Sheet first.");
        if (Here == "" && Buildings().Count > 0) throw new RefusedException("Pick the school this station is working at first.");
        if (pin.Length is > 0 and < 4) throw new RefusedException("A PIN needs at least 4 characters.");
        SaveMode("Office", pin == "" ? "" : PinHash(pin), "front office");
        return new("FRONT OFFICE", $"This computer is the front office desk{(Here == "" ? "" : $" of {Here}")} now. {(pin == "" ? "There is no PIN: anyone can change it back in Settings." : "Changing it back, in Settings, takes the PIN.")}", "ok");
    }

    public Result LeaveOffice(string pin)
    {
        if (!Office) throw new RefusedException("This is not a front office desk.");
        if (OfficePin && !PinFits(pin, Settings.OfficePinHash)) throw new RefusedException("That is not the PIN.");
        if (Shares().Count > 0) throw new RefusedException("These are the front office's records, shared with IT. Disconnect the Google Sheet first.");
        SaveMode("Full", OfficePin && !Settings.OfficePinHash.StartsWith("pbkdf2$", StringComparison.Ordinal) ? PinHash(pin) : Settings.OfficePinHash, "tech desk");
        return new("TECH DESK", "This computer does everything again: hand-outs, check-ins, tagging and the rest.", "ok");
    }

    /// <summary>For IT, at the computer itself, when the PIN is lost (ats --leave-office). The PIN is gone after it.</summary>
    public void ResetOffice() { if (Office) SaveMode("Full", "", "tech desk, without the PIN", true); }

    void SaveMode(string mode, string pin, string note, bool always = false)
    {
        using (var c = new Change(this, _cn, always))
        {
            if (always) c.Bulk("DELETE FROM share");
            foreach (var (key, value) in new[] { ("StationMode", mode), ("OfficePinHash", pin) }) c.Bulk("INSERT INTO setting(key, value) VALUES(?1, ?2) ON CONFLICT(key) DO UPDATE SET value = ?2", "station." + key, value);
            c.Log("station-mode", null, null, note);
            c.Commit();
        }
        Settings = new(_cn);
    }

    // ------------------------------------------------------------ the loaner desk

    /// <summary>What a student is waiting for: their open repairs, without a loaner for them.</summary>
    public Repair? WaitingFor(Person p) => ReadRepairs("WHERE r.person_id = ?1 AND r.closed_at IS NULL ORDER BY r.id DESC", p.Id).FirstOrDefault(r => !r.LoanerOut);

    /// <summary>
    /// Lends a loaner for the device they brought, which goes in repair in the same save: the loan has no due date, and the
    /// repair knows its loaner. Without a device, the loaner is due in 3 days and theirs is left as it is. With nothing of
    /// their own on record, it is for a repair of theirs that is still open.
    /// </summary>
    public Result OfficeLend(Person p, Device loaner, Device? broken = null, string problem = "")
    {
        if (!Office) throw new RefusedException("This is not a front office desk.");
        if (p.Staff) throw new RefusedException($"{p} is not a student. IT lends to staff.");
        var l = CanLend(p, loaner);
        var own = DevicesOf(p); var d = broken == null ? null : NeedTag(GetDevice(broken.Id));
        if (d?.Id == l.Id) throw new RefusedException($"{l.Asset} is the loaner. Scan the student's own device.");
        if (d is { Holder: { } h } && h.PersonId != p.Id) throw new RefusedException($"{d.Asset} is handed out to someone else, not {p.Name}.");
        var repair = d != null ? OpenRepair(d) : own.Count == 0 ? WaitingFor(p) : null;
        if (repair is { PersonId: { } whose } && whose != p.Id) throw new RefusedException($"{repair.Asset} is in repair for someone else, not {p.Name}.");
        if (repair is { LoanerOut: true }) throw new RefusedException($"{p} already has {repair.Loaner} while {repair.Asset} is in repair.");

        using var c = new Change(this, _cn);
        string note, before; DateTime? due = null;
        if (repair != null)
        {
            c.Set("repair", repair.Id, ("person_id", p.Id), ("loaner_device_id", l.Id), ("loaner_back", 0));
            (note, before) = ($"for {repair.Asset} in repair", $"{repair.Asset} is {(repair.State == "Ready" ? "repaired, and waiting for them. " : "in repair. ")}");
        }
        else if (d != null)
        {
            RepairStep(c, d, $"{OfficeSaid(problem)}; loaner {l.Asset} lent", "", false, p.Id, l.Id);
            (note, before) = ($"for {d.Asset} in repair", $"{d.Asset} is in repair now. ");
        }
        else
        {
            due = InDays(3);
            (note, before) = ("no device turned in", own.Count == 0 ? "They have no device of their own on record. " : $"{Names(own)} {(own.Count == 1 ? "was" : "were")} not turned in. ");
        }
        var dueAt = due is { } at ? Utc(at) : null;
        LoanStep(c, p, l, note, dueAt);
        c.Commit();
        return new($"LOANED {l.Asset}", $"{before}{l.Tagged} is lent to {p}, {(dueAt == null ? "until their own is back" : Words.Due(dueAt, Now))}.", "ok", c.Id);
    }

    /// <summary>
    /// Whether the front office can lend this device, which isn't a loaner, to this student for a few days: a spare of
    /// this school, or another student's own device. Why not, or null.
    /// </summary>
    public string? NoTempLoan(Person p, Device device)
    {
        var d = GetDevice(device.Id);
        if (!Office || p.Staff || d.Loaner || !d.InService || d.Held || d.Gone || AtOther(d) || OpenRepair(d) != null) return "";
        if (d.Holder is { } h && (h.Loan || h.PersonId == p.Id || FindPerson(h.PersonKey) is not { Staff: false })) return "";
        if (DevicesOf(p, loans: true) is [var has, ..]) return $"{p} already has loaner {has.Asset}. Scan it to take it back first.";
        return null;
    }

    /// <summary>
    /// A temp loaner: this device lent to the student for 3 days. When it is another student's own device, it is checked
    /// in from them, the loan says whose it is, and it goes back to them when it comes back (LoanBack).
    /// </summary>
    public Result OfficeTempLend(Person p, Device device)
    {
        var d = GetDevice(device.Id);
        if (NoTempLoan(p, d) is { } no) throw new RefusedException(no == "" ? $"{d.Asset} can't be lent as a temp loaner." : no);
        NeedHere(p);
        var owner = d.Holder is { } h ? FindPerson(h.PersonKey)! : null;
        var due = Utc(InDays(3));
        using var c = new Change(this, _cn);
        if (owner != null) CheckInStep(c, d, $"lent to {p} as a temp loaner");
        LoanStep(c, p, d, owner == null ? "temp loaner (a spare)" : $"temp loaner: {owner.Name}'s device", due, owner?.Id);
        c.Commit();
        return new($"LOANED {d.Asset}", owner == null
            ? $"{d.Tagged} is lent to {p} as a temp loaner, {Words.Due(due, Now)}."
            : $"{d.Tagged} is {owner}'s device. It is lent to {p} as a temp loaner, {Words.Due(due, Now)}, and ATS notes it on both. When it comes back it is {owner.Name}'s again.", "ok", c.Id);
    }

    /// <summary>That many days from now at LoanerDueTime, or the Monday after.</summary>
    DateTime InDays(int days)
    {
        var due = DateTime.SpecifyKind(Now.LocalDateTime.Date.AddDays(days), DateTimeKind.Local) + Settings.LoanerDueTime.ToTimeSpan();
        while (due.DayOfWeek is DayOfWeek.Saturday or DayOfWeek.Sunday) due = due.AddDays(1);
        return due;
    }

    /// <summary>
    /// The loaners that are late, for whoever opens the desk: the ones they lent or made due. Everyone's when nobody is
    /// signed in, because then the names say nothing.
    /// </summary>
    public List<Device> LateLoans() => [.. ReadDevices("""
        WHERE t.id IS NOT NULL AND c.kind = 'loan' AND c.due_at < ?1 AND (?2 = '' OR c.started_by = ?2 COLLATE NOCASE
          OR EXISTS (SELECT 1 FROM event e WHERE e.device_id = d.id AND e.action = 'loan.due' AND e.operator = ?2 COLLATE NOCASE AND e.at >= c.started_at))
        """ + HereSql() + " ORDER BY c.due_at", Now.UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ssZ", System.Globalization.CultureInfo.InvariantCulture), SignedIn)];
}
