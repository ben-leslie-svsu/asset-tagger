using Ats.Data;

namespace Ats.Core;

/// <summary>Everything that can be done to the records. Each is one save, checked again as it is made.</summary>
public sealed partial class Station
{
    const string BulkNote = "returned on the record: replaced by {0} in a bulk hand-out (old device not collected yet)";

    static Device NeedTag(Device d) => d.Asset != "" ? d : throw new RefusedException($"{d.Serial} has no asset tag.");

    // ------------------------------------------------------------ handing out

    /// <summary>
    /// Gives a device to somebody. Swap: what they have now is checked in first, or in a bulk swap marked not collected.
    /// TakeOver: whoever has it is checked in first. Without those, the same case is refused.
    /// </summary>
    public Result HandOut(Person p, Device device, bool swap = false, bool takeOver = false, string reason = "", bool bulk = false, string note = "")
    {
        var d = NeedTag(GetDevice(device.Id));
        if (d.Loaner || d.Holder is { Loan: true }) throw new RefusedException($"{d.Asset} is a loaner: lend it instead.");
        if (d.Holder?.PersonId == p.Id) throw new RefusedException($"{p} already has {d.Asset}. Nothing to change.");
        var handBack = CanHandBack(p, d);
        if (d.Holder == null && !d.InService && !handBack) throw new RefusedException(OutOfServiceText(d));
        var owned = p.Staff ? [] : DevicesOf(p);
        if (owned.Count > 0 && !swap) throw new RefusedException($"{p} already has {Names(owned)}. One device per student: check that one in first.");
        if (d.Holder is { } h && !takeOver) throw new RefusedException($"{d.Tagged} is with {h}. Check it in first, then hand it out to {p}.");

        using var c = new Change(this, _cn);
        foreach (var o in owned)
        {
            CheckInStep(c, o, bulk ? string.Format(BulkNote, d.Asset) : $"returned: swapped for {d.Asset}");
            if (reason != "") ReasonStep(c, o, o.Holder!, reason);
            if (bulk) ConditionStep(c, o, "NotCollected", $"from {p}, replaced by {d.Asset}");
        }
        if (d.Holder != null) CheckInStep(c, d, $"handed to {p}");
        if (handBack) ConditionStep(c, d, "InService", $"handed back to {p}");
        c.Insert("checkout", ("key", c.Id), ("device_id", d.Id), ("person_id", p.Id), ("kind", "assigned"), ("one_per_person", p.Staff ? 0 : 1), ("started_at", c.At), ("started_by", Operator), ("note", note));
        c.Set("device", d.Id, ("returned", 0), ("flag_note", null));
        c.Log("handout.issued", d, p.Id, note, d.Asset, main: true);
        c.Commit();

        var before = owned.Count == 0 ? "" : bulk ? $"{Names(owned)} {(owned.Count == 1 ? "is" : "are")} checked off {p.Name} and marked not collected. " : $"Checked in {Names(owned)} from {p.Name}. ";
        if (d.Holder != null) before += $"Checked in {d.Asset} from {d.Holder}. ";
        var also = p.Staff && DevicesOf(p).Where(x => x.Id != d.Id).ToList() is { Count: > 0 } more ? $" They also have {Names(more)}." : "";
        return new($"HANDED OUT {d.Asset}", $"{before}{d.Tagged} is handed out to {p}.{also}{(handBack ? " It was Not collected from them; it no longer is." : "")}", "ok", c.Id);
    }

    /// <summary>Their own old device, not collected yet after a bulk swap: they are keeping it after all.</summary>
    public bool CanHandBack(Person p, Device d) => d is { Condition: "NotCollected", Holder: null } && LastHandOut(d)?.Key is { } key && key.Equals(p.Key, StringComparison.OrdinalIgnoreCase);

    /// <summary>One of these handed to them within DupWindowMinutes: likely the same card scanned twice.</summary>
    public (Device Device, TimeSpan Ago)? RecentHandOut(IEnumerable<Device> owned)
    {
        foreach (var d in owned)
            if (d.Holder != null && Words.Parse(d.Holder.Since) is { } at && Now - at is var ago && ago > TimeSpan.FromMinutes(-1) && ago.TotalMinutes <= Settings.DupWindowMinutes && Settings.DupWindowMinutes > 0)
                return (d, ago);
        return null;
    }

    public string OutOfServiceText(Device d)
    {
        var why = d.ConditionNote.Trim() == "" ? "" : $" ({d.ConditionNote.Trim()})";
        return d.Condition switch
        {
            "Decommissioned" => $"{d.Asset} is decommissioned{why}. It can't be handed out.",
            "InRepair" => $"{d.Asset} is in repair{why}. It can't be handed out until it comes back.",
            "Stolen" or "Lost" => $"{d.Asset} was reported {LostOrStolen(d)}{why}. It can't be handed out.",
            "NotCollected" => $"{d.Asset} is not collected yet{why}. Scan it in Check in when it comes back, then it can be handed out.",
            _ => $"{d.Asset} is marked broken{why}. It can't be handed out until it is put back in service.",
        };
    }

    public static string LostOrStolen(Device d) => d.Condition == "Lost" || d.ConditionNote.StartsWith("Lost:", StringComparison.OrdinalIgnoreCase) ? "lost" : "stolen";

    public static string Names(IEnumerable<Device> devices) => string.Join(", ", devices.Select(d => d.Asset == "" ? d.Serial : d.Asset));

    // ------------------------------------------------------------ checking in

    /// <summary>Takes a device back. An exception (who really brought it) flags it until it is handed out again.</summary>
    public Result CheckIn(Device device, string note = "", string exceptionBy = "")
    {
        var d = GetDevice(device.Id);
        if (d.Holder is not { Loan: false } h) throw new RefusedException($"{d.Asset} is not checked out to anyone. Nothing changed.");
        if (exceptionBy != "") note = $"EXCEPTION: returned by {exceptionBy}; checked out to {h}{(note == "" ? "" : $"; {note}")}";
        using var c = new Change(this, _cn);
        CheckInStep(c, d, note);
        var repair = "";
        foreach (var r in _cn.Rows("SELECT r.id, t.asset_id FROM repair r LEFT JOIN tag t ON t.device_id = r.device_id AND t.ended_at IS NULL WHERE r.loaner_device_id = ?1 AND r.closed_at IS NULL AND r.loaner_back = 0", d.Id).ToList())
        {
            c.Set("repair", long.Parse(r[0]), ("loaner_back", 1));
            repair = $" It was the loaner for {r[1]}'s repair.";
        }
        c.Commit();
        return exceptionBy != ""
            ? new($"EXCEPTION {d.Asset}", $"Checked in anyway and flagged red in the list. Returned by {exceptionBy}; it was checked out to {h}.{repair}", "warn", c.Id)
            : new($"CHECKED IN {d.Asset}", $"{d.Tagged} is checked in from {h} and is now a spare, ready to hand out again.{(d.Cart == "" ? "" : $" It belongs in {d.Cart}.")}{repair}", "ok", c.Id);
    }

    void CheckInStep(Change c, Device d, string note)
    {
        EndCheckout(c, d.Holder!, "returned", note);
        c.Set("device", d.Id, ("returned", 1), ("flag_note", note.StartsWith("EXCEPTION:", StringComparison.Ordinal) ? note : null));
        c.Log("handout.returned", d, d.Holder!.PersonId, note, d.Asset);
    }

    void EndCheckout(Change c, Holder h, string reason, string note) =>
        c.Set("checkout", h.CheckoutId, ("ended_at", c.At), ("ended_by", Operator), ("end_reason", reason), ("end_note", note == "" ? null : note));

    /// <summary>Why a device came back, kept with that check-in.</summary>
    public void SetReturnReason(Device d, Holder was, string reason)
    {
        using var c = new Change(this, _cn);
        ReasonStep(c, d, was, reason);
        c.Commit();
    }

    static void ReasonStep(Change c, Device d, Holder was, string reason)
    {
        reason = string.Join(' ', reason.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));
        if (reason.Length > 120) reason = reason[..120];
        c.Set("checkout", was.CheckoutId, ("return_reason", reason));
        c.Log("return-reason", d, was.PersonId, reason);
    }

    // ------------------------------------------------------------ what state it is in

    /// <summary>Broken or Decommissioned, or InService to put it back. Only for a device nobody has.</summary>
    public Result SetCondition(Device device, string condition, string note)
    {
        var d = NeedTag(GetDevice(device.Id));
        if (condition is not ("Broken" or "Decommissioned" or "InService")) throw new RefusedException($"'{condition}' can't be set here.");
        if (d.Holder != null) throw new RefusedException(d.Holder.Loan ? $"{d.Asset} is on loan to {d.Holder}. Check the loaner in first." : $"{d.Asset} is with {d.Holder}. Check it in first.");
        if (d.Condition == condition) throw new RefusedException(condition == "InService" ? $"{d.Asset} is already in service." : $"{d.Asset} is already marked {Words.Condition(condition).ToLowerInvariant()}.");
        if (d.Condition == "InRepair" && _cn.Scalar("SELECT 1 FROM repair WHERE device_id = ?1 AND closed_at IS NULL", d.Id) != null)
            throw new RefusedException($"{d.Asset} has an open repair, which has to be closed first. Repairs aren't in the new version yet.");
        using var c = new Change(this, _cn);
        ConditionStep(c, d, condition, note);
        if (condition == "InService") c.Set("device", d.Id, ("returned", 1));
        c.Commit();
        var why = note.Trim() == "" ? "" : $" ({note.Trim()})";
        return condition switch
        {
            "Broken" => new($"BROKEN {d.Asset}", $"{d.Tagged} is marked broken{why}. It won't be handed out until it is put back in service.", "warn", c.Id),
            "Decommissioned" => new($"DECOMMISSIONED {d.Asset}", $"{d.Tagged} is decommissioned{why}. It won't be handed out again. Its records are kept.", "warn", c.Id),
            _ when d.Condition == "NotCollected" => new($"COLLECTED {d.Asset}", $"{d.Tagged} is collected{(LastHandOut(d) is { } h ? $" from {h.Name} ({h.Key})" : "")} and is a spare now, ready to hand out{why}.", "ok", c.Id),
            _ => new($"BACK IN SERVICE {d.Asset}", $"{d.Tagged} is a spare again and can be handed out{why}.", "ok", c.Id),
        };
    }

    void ConditionStep(Change c, Device d, string condition, string note)
    {
        c.Set("device", d.Id, ("condition", condition), ("condition_note", condition == "InService" ? "" : note.Trim()), ("condition_at", c.At), ("condition_by", Operator));
        c.Log(condition == "InService" ? "condition.spare" : $"condition.{condition.ToLowerInvariant()}", d, null, note.Trim(), d.Asset);
    }

    /// <summary>A missing device turned up. "" when it wasn't missing.</summary>
    public string MarkFound(Device d, string note)
    {
        var row = _cn.Rows("SELECT id, person_id FROM missing WHERE device_id = ?1 AND ended_at IS NULL", d.Id).FirstOrDefault();
        if (row == null) return "";
        using var c = new Change(this, _cn);
        c.Set("missing", long.Parse(row[0]), ("ended_at", c.At), ("ended_by", Operator), ("end_note", note));
        c.Log("missing.found", d, row[1] == "" ? null : long.Parse(row[1]), note, d.Asset);
        c.Commit();
        return $"{d.Asset} was marked missing since {Words.LocalTime(d.MissingSince)}, and is found. ";
    }

    // ------------------------------------------------------------ loaners

    public Result Lend(Person p, Device device, string note = "")
    {
        var d = NeedTag(GetDevice(device.Id));
        if (!d.Loaner) throw new RefusedException($"{d.Asset} is not a loaner.");
        if (d.Holder is { } h) throw new RefusedException(h.Loan ? $"{d.Asset} is already on loan to {h}, {Words.Due(h.Due, Now)}. Check it in first." : $"{d.Asset} is with {h}. Check it in first.");
        if (!d.InService) throw new RefusedException($"{d.Asset} is {d.ConditionText}: it can't be lent.");
        if (DevicesOf(p, loans: true) is [var has, ..]) throw new RefusedException($"{p} already has loaner {has.Asset}, {Words.Due(has.Holder!.Due, Now)}. Check it in first.");
        using var c = new Change(this, _cn);
        c.Insert("checkout", ("key", c.Id), ("device_id", d.Id), ("person_id", p.Id), ("kind", "loan"), ("one_per_person", p.Staff ? 0 : 1), ("started_at", c.At), ("started_by", Operator), ("note", note));
        c.Log("loan.out", d, p.Id, note, d.Asset);
        c.Commit();
        var own = DevicesOf(p);
        return new($"LOANED {d.Asset}", $"{d.Tagged} is lent to {p}, no due date.{(own.Count == 0 ? "" : $" They keep their own {Names(own)}.")}", "ok", c.Id);
    }

    public Result LoanBack(Device device, string note = "")
    {
        var d = GetDevice(device.Id);
        if (d.Holder is not { Loan: true } h) throw new RefusedException($"{d.Asset} is not on loan.");
        var late = h.Due != null && Words.Parse(h.Due) < Now;
        using var c = new Change(this, _cn);
        EndCheckout(c, h, "returned", note == "" && late ? "late" : note);
        c.Log("loan.back", d, h.PersonId, note == "" && late ? "late" : note, d.Asset);
        c.Commit();
        var where = d.Loaner ? "and in the loaner pool again" : "(it was a one-time loaner, not in the pool)";
        return new($"LOANER BACK {d.Asset}", $"{d.Tagged} is back from {h} {where}.{(late ? $" It was {Words.Due(h.Due, Now).Replace("OVERDUE", "overdue")}." : "")}", late ? "warn" : "ok", c.Id);
    }

    // ------------------------------------------------------------ tagging

    /// <summary>
    /// Puts the next asset ID on a serial. Nothing prints yet, so the device is listed as needing a label. A serial
    /// known from before keeps what is known about it.
    /// </summary>
    public Result Tag(string serial, string type = "", string building = "", string note = "")
    {
        var known = BySerial(serial);
        if (known is { Asset: not "" }) throw new RefusedException($"{serial} is already assigned to {known.Asset}.");
        if (known is { Condition: "Stolen" or "Lost" }) throw new RefusedException($"{serial} was reported {LostOrStolen(known)}. Keep it aside.");
        if (WaitingSerial(serial)) throw new RefusedException($"{serial} is on the old list with no asset ID.");
        var asset = NextId().Next;
        if (asset == "") throw new RefusedException("Every asset ID in the list is used. Import more asset IDs to continue.");
        if (type == "") type = Settings.DefaultDeviceType;
        var place = building == "" ? null : _cn.Scalar("SELECT id FROM building WHERE name = ?1 AND listed = 1", building) ?? throw new RefusedException($"'{building}' is not one of the schools.");

        using var c = new Change(this, _cn);
        var id = known?.Id ?? c.Insert("device", ("serial", serial), ("type", type));
        c.Set("device", id, ("type", type), ("returned", 0), ("flag_note", null));
        if (place != null) c.Set("device", id, ("building_id", place));
        c.Insert("tag", ("asset_id", asset), ("device_id", id), ("started_at", c.At), ("started_by", Operator), ("note", note), ("label_needed", 1));
        c.Log("tag.assigned", GetDevice(id), null, note, asset);
        c.Commit();
        TouchedIds.Add(asset);

        var d = GetDevice(id);
        var warn = "";
        if (!d.InService) warn += $" It is still marked {d.ConditionText}.";
        if (d.Holder != null) warn += $" It is with {d.Holder}.";
        return new(asset, $"Paired to {serial}. No label printed: it is on the Needs a label list.{(type == Settings.DefaultDeviceType ? "" : $" Recorded as {type}.")}{(building == "" ? "" : $" Set aside for {building}.")}{warn}", warn == "" ? "ok" : "warn", c.Id);
    }

    /// <summary>Takes the asset ID off a device and puts it back in the list, at its place in the order.</summary>
    public Result Untag(Device device, string why)
    {
        var d = NeedTag(GetDevice(device.Id));
        if (d.Holder is { Loan: true }) throw new RefusedException($"{d.Asset} is on loan to {d.Holder}. Check the loaner in first.");
        var note = why.Trim() == "" ? "untagged" : $"untagged: {why.Trim()}";
        using var c = new Change(this, _cn);
        if (d.Holder != null) CheckInStep(c, d, note);
        c.Set("tag", (long)_cn.Scalar("SELECT id FROM tag WHERE device_id = ?1 AND ended_at IS NULL", d.Id)!, ("ended_at", c.At), ("end_reason", note), ("label_needed", 0));
        c.Log("tag.void", d, null, note, d.Asset, main: true);
        c.Commit();
        TouchedIds.Add(d.Asset);
        return new("UNTAGGED", $"{d.Asset} is available again; {d.Serial} can be scanned again.{(d.LabelNeeded ? "" : " Destroy its label if one was printed.")}{(d.Holder == null ? "" : $" It was handed out to {d.Holder}; it is now checked in.")}", "warn", c.Id);
    }

    /// <summary>Somebody made its label another way.</summary>
    public Result LabelDone(Device device)
    {
        var d = NeedTag(GetDevice(device.Id));
        if (!d.LabelNeeded) throw new RefusedException($"{d.Asset} isn't waiting for a label.");
        using var c = new Change(this, _cn);
        c.Set("tag", (long)_cn.Scalar("SELECT id FROM tag WHERE device_id = ?1 AND ended_at IS NULL", d.Id)!, ("label_needed", 0));
        c.Log("tag.labelled", d, null, "", d.Asset);
        c.Commit();
        return new($"LABELLED {d.Asset}", $"{d.Tagged} has its label, and is off the Needs a label list.", "ok", c.Id);
    }
}
