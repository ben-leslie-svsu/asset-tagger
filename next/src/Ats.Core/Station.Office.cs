using System.Security.Cryptography;
using System.Text;
using Ats.Data;

namespace Ats.Core;

/// <summary>
/// Front office mode (47-SheetSync.ps1, MIGRATION.md): a desk with records of its own that lends its school's loaners and
/// takes them back, takes in broken devices, and marks what is missing. Everything else is IT's, and is refused here
/// whatever asks for it.
/// </summary>
public sealed partial class Station
{
    public const string ItDoesThat = "This computer is the front office desk. IT does that at their own station. Nothing was changed.";
    public const string OfficeProblem = "Brought to the office (see the ticket)";
    /// <summary>A loan of something that isn't a loaner has a note that starts with this, as in ATS.</summary>
    public const string OneTimeTag = "One-time loaner:";

    public bool Office => Settings.Office;

    /// <summary>What a front office may do, by the main line of its history. Finishing a repair is looked at again in FinishRepair.</summary>
    static bool OfficeMay(string action) => action is "loan.out" or "loan.back" or "loan.due" or "repair.opened" or "repair.closed" or "repair.ticket" or "missing.missing" or "missing.found" or "undo" or "station-mode";

    internal void NeedAllowed(string action) { if (Office && !OfficeMay(action)) throw new RefusedException(ItDoesThat); }

    // ------------------------------------------------------------ turning it on and off

    /// <summary>As the current ATS keeps it, so the PIN stays the same when its settings are imported.</summary>
    static string PinHash(string pin) => Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes($"ATS-office|{pin}")));

    public bool OfficePin => Settings.OfficePinHash != "";

    public Result UseOffice(string pin)
    {
        if (Office) throw new RefusedException("This is the front office desk already.");
        if (Here == "" && Buildings().Count > 0) throw new RefusedException("Pick the school this station is working at first.");
        if (pin.Length is > 0 and < 4) throw new RefusedException("A PIN needs at least 4 characters.");
        SaveMode("Office", pin == "" ? "" : PinHash(pin), "front office");
        return new("FRONT OFFICE", $"This computer is the front office desk{(Here == "" ? "" : $" of {Here}")} now. {(pin == "" ? "There is no PIN: anyone can change it back in Settings." : "Changing it back, in Settings, takes the PIN.")}", "ok");
    }

    public Result LeaveOffice(string pin)
    {
        if (!Office) throw new RefusedException("This is not a front office desk.");
        if (OfficePin && !CryptographicOperations.FixedTimeEquals(Encoding.ASCII.GetBytes(PinHash(pin)), Encoding.ASCII.GetBytes(Settings.OfficePinHash.ToLowerInvariant()))) throw new RefusedException("That is not the PIN.");
        SaveMode("Full", Settings.OfficePinHash, "tech desk");
        return new("TECH DESK", "This computer does everything again: hand-outs, check-ins, tagging and the rest.", "ok");
    }

    /// <summary>For IT, at the computer itself, when the PIN is lost (ats --leave-office). The PIN is gone after it.</summary>
    public void ResetOffice() { if (Office) SaveMode("Full", "", "tech desk, without the PIN", true); }

    void SaveMode(string mode, string pin, string note, bool always = false)
    {
        using (var c = new Change(this, _cn, always))
        {
            foreach (var (key, value) in new[] { ("StationMode", mode), ("OfficePinHash", pin) }) c.Bulk("INSERT INTO setting(key, value) VALUES(?1, ?2) ON CONFLICT(key) DO UPDATE SET value = ?2", "station." + key, value);
            c.Log("station-mode", null, null, note);
            c.Commit();
        }
        Settings = new(_cn);
    }

    // ------------------------------------------------------------ the loaner desk

    /// <summary>Why it can't be lent just this once, or "". Only a spare can: nobody's, in service, not in a cart.</summary>
    public string NotLentOnce(Device d) =>
        d.Holder is { } h ? $"{d.Asset} is {(h.Loan ? "on loan" : "handed out")} already."
        : d.Cart != "" ? $"{d.Asset} is in {d.Cart}. Only a spare can be lent."
        : !d.InService ? $"{d.Asset} is {d.ConditionText}: it can't be lent."
        : d.FollowUp != "" || d.Flag != "" ? $"{d.Asset} needs a look from IT first."
        : "";

    /// <summary>What a student is waiting for: their open repairs, without a loaner for them.</summary>
    public Repair? WaitingFor(Person p) => ReadRepairs("WHERE r.person_id = ?1 AND r.closed_at IS NULL ORDER BY r.id DESC", p.Id).FirstOrDefault(r => !r.LoanerOut);

    /// <summary>
    /// Lends a loaner for the device they brought, which goes in repair in the same save: the loan has no due date, and the
    /// repair knows its loaner. Without a device, theirs is marked missing and the loaner is due in 3 days. With nothing
    /// of their own on record, it is for a repair of theirs that is still open. Once: why something that isn't a loaner is lent.
    /// </summary>
    public Result OfficeLend(Person p, Device loaner, Device? broken = null, string once = "")
    {
        if (!Office) throw new RefusedException("This is not a front office desk.");
        if (p.Staff) throw new RefusedException($"{p} is not a student. IT lends to staff.");
        once = OneLine(once);
        var l = CanLend(p, loaner, once != "");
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
            RepairStep(c, d, $"{OfficeProblem}; loaner {l.Asset} lent", "", false, p.Id, l.Id);
            (note, before) = ($"for {d.Asset} in repair", $"{d.Asset} is in repair now. ");
        }
        else
        {
            foreach (var o in own.Where(o => o.MissingSince == "" && !o.Gone)) MissingStep(c, o, $"not turned in at the loaner desk; loaner {l.Asset} lent");
            due = InDays(3);
            (note, before) = ("no device turned in", own.Count == 0 ? "They have no device of their own on record. " : $"{Names(own)} {(own.Count == 1 ? "was" : "were")} not turned in, and {(own.Count == 1 ? "is" : "are")} marked missing. ");
        }
        var dueAt = due is { } at ? Utc(at) : null;
        LoanStep(c, p, l, once == "" ? note : $"{OneTimeTag} {once}; {note}", dueAt);
        c.Commit();
        return new($"LOANED {l.Asset}", $"{before}{l.Tagged} is lent to {p}, {(dueAt == null ? "until their own is back" : Words.Due(dueAt, Now))}.{(once == "" ? "" : " It is not a loaner: this is a one-time loan.")}", "ok", c.Id);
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
