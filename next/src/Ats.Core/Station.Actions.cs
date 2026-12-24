using System.Text.RegularExpressions;
using Ats.Data;

namespace Ats.Core;

/// <summary>Everything that can be done to the records. Each is one save, checked again as it is made.</summary>
public sealed partial class Station
{
    const string NotReturnedNote = "taken off them: replaced by {0} (not returned yet)";
    /// <summary>Why a student gets another device while they have one (PLANS.md): pick one, or type another.</summary>
    public static readonly string[] ReplacementReasons = ["Broken", "Lost", "Stolen", "Left at home", "Upgrade"];

    static Device NeedTag(Device d) => d.Asset != "" ? d : throw new RefusedException($"{d.Serial} has no asset tag.");

    // ------------------------------------------------------------ handing out

    /// <summary>
    /// Gives a device to somebody. Swap: what they have now comes off them and is marked Not returned until it is handed in
    /// (PLANS.md), unless OldBack: it is on the desk (a duplicate scan put right), so it is checked in as a spare.
    /// TakeOver: whoever has it is checked in first. Without those, the same case is refused. Bulk: a bulk swap.
    /// </summary>
    public Result HandOut(Person p, Device device, bool swap = false, bool takeOver = false, string reason = "", bool bulk = false, string note = "", bool oldBack = false)
    {
        var d = NeedTag(GetDevice(device.Id));
        if (d.Loaner || d.Holder is { Loan: true }) throw new RefusedException($"{d.Asset} is a loaner: lend it instead.");
        if (d.Held) throw new RefusedException(HeldText(d));
        if (d.Holder?.PersonId == p.Id) throw new RefusedException($"{p} already has {d.Asset}. Nothing to change.");
        var handBack = CanHandBack(p, d);
        if (d.Holder == null && !d.InService && !handBack) throw new RefusedException(OutOfServiceText(d));
        if (!handBack) NeedHere(p);
        var owned = p.Staff ? [] : DevicesOf(p);
        if (owned.Count > 0 && !swap) throw new RefusedException($"{p} already has {Names(owned)}. One device per student: check that one in first.");
        if (d.Holder is { } h && !takeOver) throw new RefusedException($"{d.Tagged} is with {h}. Check it in first, then hand it out to {p}.");

        using var c = new Change(this, _cn);
        oldBack |= handBack;
        foreach (var o in owned)
        {
            CheckInStep(c, o, oldBack ? $"returned: swapped for {d.Asset}" : string.Format(NotReturnedNote, d.Asset));
            // A repair's loaner swapped out no longer holds its repair open (Not returned, when it wasn't handed in).
            LoanerBack(c, o);
            if (reason != "") ReasonStep(c, o, o.Holder!, reason);
            if (!oldBack) ConditionStep(c, o, "NotCollected", $"from {p}, replaced by {d.Asset}{(reason == "" ? "" : $": {reason}")}");
        }
        if (d.Holder != null) { CheckInStep(c, d, $"handed to {p}"); LoanerBack(c, d); }
        if (handBack) ConditionStep(c, d, "InService", $"handed back to {p}");
        HandOutStep(c, p, d, note, main: true);
        // Their own couldn't be repaired: this is the new one. The repair closes, and a front office loaner is due now.
        var replaced = "";
        foreach (var w in ReadRepairs("WHERE r.person_id = ?1 AND r.closed_at IS NULL AND r.outcome = ?2", p.Id, NeedsNewDevice))
        {
            c.Set("repair", w.Id, ("closed_at", c.At), ("outcome", $"Replaced by {d.Asset}"));
            c.Log("repair.closed", GetDevice(w.DeviceId), w.PersonId, "", "replaced");
            replaced += $" The repair of {w.Asset} is closed.";
            if (w.LoanerOut && w.LoanerId is { } lid && lid != d.Id && GetDevice(lid).Holder is { Loan: true } lh)
            {
                c.Set("checkout", lh.CheckoutId, ("due_at", c.At));
                replaced += $" Loaner {w.Loaner} is due back now.";
            }
        }
        c.Commit();

        var before = owned.Count == 0 ? "" : !oldBack ? $"{Names(owned)} {(owned.Count == 1 ? "is" : "are")} taken off {p.Name} and marked Not returned{(bulk ? " (bulk swap)" : "")}. " : $"Checked in {Names(owned)} from {p.Name}. ";
        if (d.Holder != null) before += $"Checked in {d.Asset} from {d.Holder}. ";
        var also = p.Staff && DevicesOf(p).Where(x => x.Id != d.Id).ToList() is { Count: > 0 } more ? $" They also have {Names(more)}." : "";
        var again = RepeatText(d.Id, p.Id);
        return new($"HANDED OUT {d.Asset}", $"{before}{d.Tagged} is handed out to {p}.{also}{(handBack ? " It was Not returned by them; it no longer is." : "")}{replaced}{again}", again == "" ? "ok" : "warn", c.Id);
    }

    void HandOutStep(Change c, Person p, Device d, string note, bool main = false)
    {
        c.Insert("checkout", ("key", c.NewKey()), ("device_id", d.Id), ("person_id", p.Id), ("kind", "assigned"), ("one_per_person", p.Staff ? 0 : 1), ("started_at", c.At), ("started_by", Operator), ("note", note));
        c.Set("device", d.Id, ("returned", 0), ("flag_note", null));
        // Where it is handed out is where it belongs, when nothing else says so.
        if (c.KeepSteps && d.Building == "" && Here != "") c.Set("device", d.Id, ("building_id", Settings.School));
        c.Log("handout.issued", d, p.Id, note, d.Asset, main);
    }

    /// <summary>Their own old device, not returned yet after a bulk swap: they are keeping it after all.</summary>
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
            "InRepair" when OpenRepair(d) is { State: "Ready", PersonId: not null } r => $"{d.Asset} is back from repair and kept for {r.Who}. Give it back (on its panel) hands it to them.",
            "InRepair" => $"{d.Asset} is in repair{why}. It can't be handed out until it comes back.",
            "Stolen" or "Lost" => $"{d.Asset} was reported {d.LostOrStolen}{why}. It can't be handed out.",
            "NotCollected" => $"{d.Asset} is not returned yet{why}. Scan it in Check in when it comes back, then it can be handed out.",
            _ => $"{d.Asset} is marked broken{why}. It can't be handed out until it is put back in service.",
        };
    }

    public static string Names(IEnumerable<Device> devices) => string.Join(", ", devices.Select(d => d.Asset == "" ? d.Serial : d.Asset));

    // ------------------------------------------------------------ checking in

    /// <summary>Takes a device back. An exception (who really brought it) flags it until it is handed out again.</summary>
    public Result CheckIn(Device device, string note = "", string exceptionBy = "")
    {
        var d = GetDevice(device.Id);
        if (d.Holder is not { Loan: false } h) throw new RefusedException($"{d.Asset} is not checked out to anyone. Nothing changed.");
        if (exceptionBy != "") note = $"EXCEPTION: returned by {exceptionBy}; checked out to {h}{(note == "" ? "" : $"; {note}")}";
        using var c = new Change(this, _cn);
        var repair = CheckInAll(c, d, note);
        c.Commit();
        return exceptionBy != ""
            ? new($"EXCEPTION {d.Asset}", $"Checked in anyway and flagged red in the list. Returned by {exceptionBy}; it was checked out to {h}.{repair}", "warn", c.Id)
            : new($"CHECKED IN {d.Asset}", $"{d.Tagged} is checked in from {h} and is now a spare, ready to hand out again.{(d.Cart == "" ? "" : $" It belongs in {d.Cart}.")}{repair}", "ok", c.Id);
    }

    /// <summary>The check-in, and the repair it was the loaner for. Returns what to say of that.</summary>
    string CheckInAll(Change c, Device d, string note)
    {
        CheckInStep(c, d, note, main: true);
        if (LoanerBack(c, d) is not { } r) return "";
        return $" It was the loaner for {r.Asset}'s repair.{(r.State == "Ready" ? $" {r.Asset} is repaired and kept for {r.Who}: Swap back hands it to them." : "")}";
    }

    /// <summary>The repair this device was lent for no longer has it out: checked in, handed to someone else, untagged or gone.</summary>
    Repair? LoanerBack(Change c, Device d)
    {
        if (RepairOfLoaner(d) is not { } r) return null;
        c.Set("repair", r.Id, ("loaner_back", 1));
        c.Log("repair.loanerback", GetDevice(r.DeviceId), r.PersonId, "", d.Asset);
        return r;
    }

    void CheckInStep(Change c, Device d, string note, bool main = false)
    {
        EndCheckout(c, d.Holder!, "returned", note);
        c.Set("device", d.Id, ("returned", 1), ("flag_note", note.StartsWith("EXCEPTION:", StringComparison.Ordinal) ? note : null));
        c.Log("handout.returned", d, d.Holder!.PersonId, note, d.Asset, main);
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
        if (d.Condition == "InRepair" && d.RepairId != null) throw new RefusedException($"{d.Asset} has an open repair. Use Back from repair, which finishes it.");
        using var c = new Change(this, _cn);
        if (d.Gone && condition == "InService")
        {
            if (note.Trim() == "") note = "Recovered";
            ConditionStep(c, d, condition, $"Recovered: {note.Trim()}");
            MaintenanceStep(c, d, "Recovered", note);
        }
        else ConditionStep(c, d, condition, note);
        if (condition == "InService") c.Set("device", d.Id, ("returned", 1));
        c.Commit();
        var why = note.Trim() == "" ? "" : $" ({note.Trim()})";
        return condition switch
        {
            "Broken" => new($"BROKEN {d.Asset}", $"{d.Tagged} is marked broken{why}. It won't be handed out until it is put back in service.", "warn", c.Id),
            "Decommissioned" => new($"DECOMMISSIONED {d.Asset}", $"{d.Tagged} is decommissioned{why}. It won't be handed out again. Its records are kept.", "warn", c.Id),
            _ when d.Gone => new($"RECOVERED {d.Asset}", $"{d.Tagged} is back in service as a spare{why}. Check it over before handing it out.", "ok", c.Id),
            _ when d.Condition == "NotCollected" => new($"HANDED IN {d.Asset}", $"{d.Tagged} is handed in{(LastHandOut(d) is { } h ? $" from {h.Name} ({h.Key})" : "")} and is a spare now, ready to hand out{why}.", "ok", c.Id),
            _ => new($"BACK IN SERVICE {d.Asset}", $"{d.Tagged} is a spare again and can be handed out{why}.", "ok", c.Id),
        };
    }

    void ConditionStep(Change c, Device d, string condition, string note, bool log = true)
    {
        c.Set("device", d.Id, ("condition", condition), ("condition_note", condition == "InService" ? "" : note.Trim()), ("condition_at", c.At), ("condition_by", Operator));
        // Never handed out again, so it doesn't hold a slot either.
        if (condition == "Decommissioned") OutOfCartStep(c, d, "decommissioned");
        if (log) c.Log(condition == "InService" ? "condition.spare" : $"condition.{condition.ToLowerInvariant()}", d, null, note.Trim(), d.Asset);
    }

    // ------------------------------------------------------------ tagging

    /// <summary>
    /// Puts the next asset ID on a serial. Nothing prints yet, so the device is listed as needing a label. A serial
    /// known from before keeps what is known about it.
    /// </summary>
    /// <param name="checkedLabel">It is on an old list, and somebody has looked: it has no label yet.</param>
    public Result Tag(string serial, string type = "", string building = "", string note = "", bool checkedLabel = false)
    {
        var known = BySerial(serial);
        if (known is { Asset: not "" }) throw new RefusedException($"{serial} is already assigned to {known.Asset}.");
        if (known is { Condition: "Stolen" or "Lost" }) throw new RefusedException($"{serial} was reported {known.LostOrStolen}. Keep it aside.");
        var old = OldBySerial(serial);
        if (old != null && !checkedLabel) throw new RefusedException($"{serial} is on the old list with no asset ID.");
        var asset = NextId().Next;
        if (asset == "") throw new RefusedException("Every asset ID in the list is used. Import more asset IDs to continue.");
        if (type == "") type = Settings.DefaultDeviceType;
        var place = building == "" ? null : _cn.Scalar("SELECT id FROM building WHERE name = ?1 AND listed = 1", building) ?? throw new RefusedException($"'{building}' is not one of the schools.");

        // New devices are often tagged here for another school.
        using var c = new Change(this, _cn) { AnySchool = true };
        var id = known?.Id ?? c.Insert("device", ("serial", serial), ("type", type));
        c.Set("device", id, ("type", type), ("returned", 0), ("flag_note", null));
        if (place != null) c.Set("device", id, ("building_id", place));
        c.Insert("tag", ("asset_id", asset), ("device_id", id), ("started_at", c.At), ("started_by", Operator), ("note", note), ("label_needed", 1));
        c.Log("tag.assigned", GetDevice(id), null, note, asset, main: true);
        var gave = old == null ? "" : OldHandOutStep(c, GetDevice(id), old);
        c.Commit();
        TouchedIds.Add(asset);

        var d = GetDevice(id);
        var warn = "";
        if (!d.InService) warn += $" It is still marked {d.ConditionText}.";
        if (d.Holder != null && old == null) warn += $" It is with {d.Holder}.";
        return new(asset, $"Paired to {serial}. No label printed: it is on the Needs a label list.{(type == Settings.DefaultDeviceType ? "" : $" Recorded as {type}.")}{(building == "" ? "" : $" Set aside for {building}.")}{gave}{warn}", warn == "" ? "ok" : "warn", c.Id);
    }

    /// <summary>Takes the asset ID off a device and puts it back in the list, at its place in the order.</summary>
    public Result Untag(Device device, string why)
    {
        var d = NeedTag(GetDevice(device.Id));
        if (d.Holder is { Loan: true }) throw new RefusedException($"{d.Asset} is on loan to {d.Holder}. Check the loaner in first.");
        var note = why.Trim() == "" ? "untagged" : $"untagged: {why.Trim()}";
        using var c = new Change(this, _cn);
        if (d.Holder != null) { CheckInStep(c, d, note); LoanerBack(c, d); }
        MarkFoundStep(c, d, note);   // an untagged device is looked for no more
        OutOfCartStep(c, d, note);
        c.Set("tag", (long)_cn.Scalar("SELECT id FROM tag WHERE device_id = ?1 AND ended_at IS NULL", d.Id)!, ("ended_at", c.At), ("end_reason", note), ("label_needed", 0));
        c.Log("tag.void", d, null, note, d.Asset, main: true);
        c.Commit();
        TouchedIds.Add(d.Asset);
        return new("UNTAGGED", $"{d.Asset} is available again; {d.Serial} can be scanned again.{(d.LabelNeeded ? "" : " Destroy its label if one was printed.")}{(d.Holder == null ? "" : $" It was handed out to {d.Holder}; it is now checked in.")}", "warn", c.Id);
    }

    /// <summary>
    /// The asset ID was put on the wrong serial. The device it is really on takes over what belongs to it: who has it,
    /// its condition, its place in a cart. The wrong serial has no tag again. (Get-ReassignPlan)
    /// </summary>
    public Result Reassign(Device device, string rawSerial)
    {
        var d = NeedTag(GetDevice(device.Id));
        var serial = CheckNewSerial(d, rawSerial);
        var known = BySerial(serial);
        using var c = new Change(this, _cn);
        var id = known?.Id ?? c.Insert("device", ("serial", serial), ("type", d.Type));
        if (known != null) MarkFoundStep(c, known, $"found: {d.Asset} was reassigned onto it");   // it is in hand, and only one missing record may be open
        c.Set("tag", (long)_cn.Scalar("SELECT id FROM tag WHERE device_id = ?1 AND ended_at IS NULL", d.Id)!, ("ended_at", c.At), ("end_reason", $"reassigned to {serial}"), ("label_needed", 0));
        c.Insert("tag", ("asset_id", d.Asset), ("device_id", id), ("started_at", c.At), ("started_by", Operator), ("note", $"reassigned from {d.Serial}"), ("label_needed", 1));
        foreach (var table in new[] { "checkout", "missing" })
            foreach (var r in _cn.Rows($"SELECT id FROM {table} WHERE device_id = ?1 AND ended_at IS NULL", d.Id).ToList()) c.Set(table, long.Parse(r[0]), ("device_id", id));
        foreach (var r in _cn.Rows("SELECT id FROM repair WHERE device_id = ?1 AND closed_at IS NULL", d.Id).ToList()) c.Set("repair", long.Parse(r[0]), ("device_id", id));
        if (_cn.Rows("SELECT cart_id, slot, since FROM cart_slot WHERE device_id = ?1", d.Id).FirstOrDefault() is { } slot)
        {
            c.Delete("cart_slot", d.Id);
            c.Insert("cart_slot", ("device_id", id), ("cart_id", long.Parse(slot[0])), ("slot", slot[1] == "" ? null : long.Parse(slot[1])), ("since", slot[2]));
        }
        var row = _cn.Record("SELECT * FROM device WHERE id = ?1", d.Id)!;
        string[] moves = ["building_id", "google_location", "google_ou", "returned", "flag_note", "is_loaner", "loaner_building_id", "loaner_note", "condition", "condition_note", "condition_at", "condition_by"];
        c.Set("device", id, [("type", d.Type), .. moves.Select(m => (m, row[m]))]);
        c.Set("device", d.Id, [.. moves.Select(m => (m, m switch { "condition" => (object?)"InService", "condition_note" => "", "returned" or "is_loaner" => 0L, _ => null }))]);
        c.Log("tag.void", d, null, $"reassigned to {serial}", d.Asset, main: true);
        c.Log("tag.assigned", GetDevice(id), null, $"reassigned from {d.Serial}", d.Asset);
        c.Commit();
        return new(d.Asset, $"{d.Asset} is on {serial} now (was {d.Serial}).{(d.Holder == null ? "" : $" It is still with {d.Holder}.")} {d.Serial} has no tag and can be scanned again. The label on the device shows the old serial: it is on the Needs a label list.", "ok", c.Id);
    }

    /// <summary>The serial an asset ID is to move to, checked. Refused when it can't.</summary>
    public string CheckNewSerial(Device d, string rawSerial)
    {
        var serial = Words.CleanSerial(rawSerial, Settings);
        if (serial == "") throw new RefusedException($"Scan the serial {d.Asset} should be on.");
        if (serial.Equals(d.Serial, StringComparison.OrdinalIgnoreCase)) throw new RefusedException($"{d.Serial} is already the serial for {d.Asset}.");
        if (ByAsset(serial) is not null || UnusedAsset(serial) != "") throw new RefusedException($"'{serial}' is an asset ID, not a serial number. Scan the S/N barcode on the device or its box.");
        if (FindPerson(serial) is { } p) throw new RefusedException($"That is {p}'s card, not a serial number.");
        if (!Regex.IsMatch(serial, Settings.SerialPattern)) throw new RefusedException($"'{serial}' does not look like a serial number. Check it is the S/N barcode, not the model number or UPC.");
        if (BySerial(serial) is { } known)
        {
            if (known.Asset != "") throw new RefusedException($"{serial} is already tagged as {known.Asset}. A device can only have one asset ID: reassign or untag {known.Asset} first.");
            if (known.Gone) throw new RefusedException($"{serial} was reported {known.LostOrStolen}. Keep it aside.");
        }
        if (OldBySerial(serial) != null) throw new RefusedException($"{serial} is waiting on the old list. Link it in Tag new devices, or take it off the old list first.");
        return serial;
    }

    /// <summary>ATS printed its label. One it was waiting for takes it off the Needs a label list.</summary>
    public Result LabelPrinted(long id, int copies)
    {
        var d = NeedTag(GetDevice(id));
        using var c = new Change(this, _cn);
        if (d.LabelNeeded) c.Set("tag", (long)_cn.Scalar("SELECT id FROM tag WHERE device_id = ?1 AND ended_at IS NULL", d.Id)!, ("label_needed", 0));
        c.Log("tag.printed", d, null, copies == 1 ? "" : $"{copies} copies", d.Asset);
        c.Commit();
        return new($"LABEL PRINTED {d.Asset}", $"{d.Tagged}: {(copies == 1 ? "its label was" : $"{copies} labels were")} sent to the printer.", "ok", c.Id);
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
