using System.Globalization;
using Ats.Data;

namespace Ats.Core;

/// <summary>Loaners: a pool lent beside a student's own device (43-Loaners.ps1).</summary>
public sealed partial class Station
{
    static string Utc(DateTime local) => local.ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ", CultureInfo.InvariantCulture);

    DateTime Later(DateTime due) => due > Now.LocalDateTime ? due : throw new RefusedException($"The due time ({due.ToString("yyyy-MM-dd h:mm tt", CultureInfo.InvariantCulture)}) has already passed.");

    /// <summary>When a loan for the day is due: today at LoanerDueTime or, once that has passed, the next weekday. This PC's time.</summary>
    public DateTime DefaultDue()
    {
        var now = Now.LocalDateTime;
        var due = DateTime.SpecifyKind(now.Date, DateTimeKind.Local) + Settings.LoanerDueTime.ToTimeSpan();
        if (due <= now) do due = due.AddDays(1); while (due.DayOfWeek is DayOfWeek.Saturday or DayOfWeek.Sunday);
        return due;
    }

    /// <summary>The device as it is now, when it can be lent to them.</summary>
    Device CanLend(Person p, Device device)
    {
        var d = NeedTag(GetDevice(device.Id));
        if (!d.Loaner) throw new RefusedException($"{d.Asset} is not a loaner.");
        if (d.Holder is { } h) throw new RefusedException(h.Loan ? $"{d.Asset} is already on loan to {h}, {Words.Due(h.Due, Now)}. Check it in first." : $"{d.Asset} is with {h}. Check it in first.");
        if (!d.InService) throw new RefusedException($"{d.Asset} is {d.ConditionText}: it can't be lent.");
        if (d.Held) throw new RefusedException(HeldText(d));
        if (DevicesOf(p, loans: true) is [var has, ..]) throw new RefusedException($"{p} already has loaner {has.Asset}, {Words.Due(has.Holder!.Due, Now)}. Check it in first.");
        NeedHere(p);
        return d;
    }

    void LoanStep(Change c, Person p, Device d, string note, string? dueAt, long? lentFrom = null)
    {
        c.Insert("checkout", [("key", c.Id), ("device_id", d.Id), ("person_id", p.Id), ("kind", "loan"), ("one_per_person", p.Staff ? 0 : 1), ("started_at", c.At), ("started_by", Operator), ("note", note), ("due_at", dueAt), .. lentFrom is { } from ? new (string, object?)[] { ("lent_from_id", from) } : []]);
        InHand(c, d);
        c.Log("loan.out", d, p.Id, note, d.Asset, main: true);
    }

    public Result Lend(Person p, Device device, string note = "", DateTime? due = null)
    {
        if (Office) throw new RefusedException("At the front office a loaner is lent for a device that is brought in.");
        var d = CanLend(p, device);
        var dueAt = due == null ? null : Utc(Later(due.Value));
        using var c = new Change(this, _cn);
        LoanStep(c, p, d, note, dueAt);
        c.Commit();
        var own = DevicesOf(p);
        return new($"LOANED {d.Asset}", $"{d.Tagged} is lent to {p}, {Words.Due(dueAt, Now)}.{(own.Count == 0 ? "" : $" They keep their own {Names(own)}.")}", "ok", c.Id);
    }

    public Result LoanBack(Device device, string note = "")
    {
        var d = GetDevice(device.Id);
        if (d.Holder is not { Loan: true } h) throw new RefusedException($"{d.Asset} is not on loan.");
        var late = h.Due != null && Words.Parse(h.Due) < Now;
        using var c = new Change(this, _cn);
        EndCheckout(c, h, "returned", note == "" && late ? "late" : note);
        InHand(c, d);
        c.Log("loan.back", d, h.PersonId, note == "" && late ? "late" : note, d.Asset, main: true);
        var repair = "";
        // Lent at the front office while theirs is in repair.
        if (RepairOfLoaner(d) is { } r && r.PersonId == h.PersonId)
        {
            c.Set("repair", r.Id, ("loaner_back", 1));
            c.Log("repair.loanerback", GetDevice(r.DeviceId), r.PersonId, "", d.Asset);
            repair = r.State == "Ready" ? $" {r.Asset} is repaired and kept for {r.Who}." : $" {r.Asset}, which it was lent for, is still in repair.";
        }
        // A temp loaner: it is its student's own again, when they have none meanwhile.
        var owner = h.FromId is { } from && _cn.Scalar("SELECT external_id FROM person WHERE id = ?1", from) is string key ? FindPerson(key) : null;
        var theirs = owner != null && DevicesOf(owner).Count == 0 && !d.Loaner;
        if (theirs) HandOutStep(c, owner!, d, $"back from a temp loan to {h}");
        c.Commit();
        var where = theirs ? $"and is {owner}'s again. Give it back to them." : owner != null ? $"It is {owner}'s device, but they have {Names(DevicesOf(owner))} now: give it to IT." : d.Loaner ? "and in the loaner pool again" : "(it was a one-time loaner, not in the pool)";
        return new($"LOANER BACK {d.Asset}", $"{d.Tagged} is back from {h} {where}{(where.EndsWith('.') ? "" : ".")}{(late ? $" It was {Words.Due(h.Due, Now).Replace("OVERDUE", "overdue")}." : "")}{repair}", late ? "warn" : "ok", c.Id);
    }

    /// <summary>Another due date for a loaner that is out. Null: no due date.</summary>
    public Result SetDue(Device device, DateTime? due)
    {
        var d = GetDevice(device.Id);
        if (d.Holder is not { Loan: true } h) throw new RefusedException($"{d.Asset} is not on loan.");
        var at = due == null ? null : Utc(Later(due.Value));
        if (at == h.Due) throw new RefusedException($"{d.Asset}: that is its due date already.");
        using var c = new Change(this, _cn);
        c.Set("checkout", h.CheckoutId, ("due_at", at));
        c.Log("loan.due", d, h.PersonId, Words.Due(at, Now), d.Asset);
        c.Commit();
        return new($"LOANER {d.Asset}", $"{d.Tagged}, lent to {h}, is {(at == null ? "lent with no due date" : Words.Due(at, Now))} now (it was {Words.Due(h.Due, Now).Replace("OVERDUE", "overdue")}).", "ok", c.Id);
    }

    /// <summary>Makes a device a loaner. Only one nobody has, in service, and not in a cart.</summary>
    public Result AddLoaner(Device device)
    {
        var d = NeedTag(GetDevice(device.Id));
        if (d.Loaner) throw new RefusedException($"{d.Asset} is already a loaner.");
        if (d.Holder != null) throw new RefusedException($"{d.Asset} is with {d.Holder}. Check it in first.");
        if (d.Cart != "") throw new RefusedException($"{d.Asset} is in a cart. Take it out of the cart first.");
        if (!d.InService) throw new RefusedException($"{d.Asset} is {d.ConditionText}. Put it back in service first.");
        using var c = new Change(this, _cn);
        c.Set("device", d.Id, ("is_loaner", 1), ("loaner_note", ""), ("loaner_building_id", _cn.Scalar("SELECT building_id FROM device WHERE id = ?1", d.Id) is long b ? b : null));
        c.Log("loaner-pool.added", d, null, "", d.Asset);
        c.Commit();
        return new($"LOANER {d.Asset}", $"{d.Tagged} is in the loaner pool{(d.Building == "" ? "" : $" for {d.Building}")}. To lend it, scan the student in Hand out, then this loaner. They keep their own device.", "ok", c.Id);
    }

    public Result RemoveLoaner(Device device)
    {
        var d = NeedTag(GetDevice(device.Id));
        if (!d.Loaner) throw new RefusedException($"{d.Asset} is not a loaner.");
        if (d.Holder is { Loan: true } h) throw new RefusedException($"{d.Asset} is on loan to {h}. Check the loaner in first.");
        using var c = new Change(this, _cn);
        c.Set("device", d.Id, ("is_loaner", 0), ("loaner_note", null), ("loaner_building_id", null));
        if (d.Holder == null) c.Set("device", d.Id, ("returned", 1));
        c.Log("loaner-pool.removed", d, null, "", d.Asset);
        c.Commit();
        return new($"NOT A LOANER {d.Asset}", $"{d.Tagged} is out of the loaner pool{(d.Holder == null ? " and is a spare now" : $". It is still with {d.Holder}")}.", "ok", c.Id);
    }

    /// <summary>Every loaner, and any other device out on loan: the overdue ones first (Get-LoanerRows).</summary>
    public List<Device> Loaners() =>
        [.. ReadDevices("WHERE t.id IS NOT NULL AND (d.is_loaner = 1 OR c.kind = 'loan')").OrderBy(d => LoanerState(d) switch { "Overdue" => 0, "On loan" => 1, "In" => 2, _ => 3 }).ThenBy(d => d.Holder?.Due ?? "~", StringComparer.Ordinal).ThenBy(d => d.Asset, StringComparer.OrdinalIgnoreCase)];

    public string LoanerState(Device d) => d.Holder is { Loan: true } h ? (h.Due != null && Words.Parse(h.Due) < Now ? "Overdue" : "On loan") : d.Holder != null || d.MissingSince != "" ? d.Status : d.InService ? "In" : d.Status;
}
