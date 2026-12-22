using System.Text.Json;
using Ats.Data;

namespace Ats.Core;

/// <summary>A device on a recycling list. Done: what was done with it, or "". Note: why.</summary>
public sealed record RecycleRow(long Id, string At, long? DeviceId, string Asset, string Serial, string AtStation, string Google, string Done, string Note, string By);

/// <summary>
/// Recycling (22-Recycle.ps1): a pile of devices is scanned onto a list, looked over, and marked decommissioned
/// together. The list is saved as it goes. Nothing is wiped. Disabling and deprovisioning them in Google, and
/// disposing of them in SolarWinds, comes with step 4.
/// </summary>
public sealed partial class Station
{
    public static string RecycleTitle(ScanList l) => l.Info.Name != "" ? l.Info.Name : l.Info.Started != "" ? $"Recycling {Words.LocalTime(l.Info.Started)}" : l.Key;

    /// <summary>A new list. Returns its ID beside what to say.</summary>
    public (long Id, Result Result) StartRecycle(string name)
    {
        using var c = new Change(this, _cn);
        var (id, key) = NewList(c, "recycle", new(OneLine(name), "", [], "", c.At, Operator, []));
        c.Log("recycle.started", null, null, OneLine(name), key);
        c.Commit();
        return (id, new($"RECYCLING: {RecycleTitle(GetList("recycle", id))}", "Scan each device, or paste a list of asset IDs or serials. Nothing is changed until you mark them.", "info"));
    }

    /// <summary>What is on a list, the last scanned first. What was done with a device is a row of its own, so it is put together here.</summary>
    public List<RecycleRow> RecycleRows(long listId)
    {
        var all = new Dictionary<string, RecycleRow>(StringComparer.OrdinalIgnoreCase);
        foreach (var r in _cn.Rows("""
            SELECT id, at, device_id, json_extract(data, '$.AssetID'), json_extract(data, '$.Serial'), json_extract(data, '$.AtStation'), json_extract(data, '$.GoogleStatus'), json_extract(data, '$.Event'), json_extract(data, '$.Result'), json_extract(data, '$.Notes'), operator
            FROM scan_list_row WHERE scan_list_id = ?1 ORDER BY id
            """, listId))
        {
            var key = r[2] != "" ? "d" + r[2] : r[4] != "" ? "s" + r[4] : "a" + r[3];
            var scanned = r[7] is "" or "Scanned";
            var row = all.GetValueOrDefault(key) ?? new(long.Parse(r[0]), r[1], r[2] == "" ? null : long.Parse(r[2]), r[3], r[4], r[5], r[6], "", "", r[10]);
            // A device tried twice shows what came of it last. One that went through stays gone through.
            if (!scanned && (r[8] == "done" || row.Done is not ("Decommissioned" or "Disabled in Google" or "Deprovisioned in Google")))
                row = row with { Done = r[8] == "done" ? r[7] switch { "Disable" => "Disabled in Google", "Deprovision" => "Deprovisioned in Google", var x => x } : $"{r[7]}: {r[8]}", Note = r[9], Google = r[6] == "" ? row.Google : r[6] };
            all[key] = row;
        }
        return [.. all.Values.OrderByDescending(r => r.Id)];
    }

    /// <summary>Why a device should be looked at before it goes, or "" (Get-RecycleHolds).</summary>
    public string RecycleHold(Device d) => AtOther(d) ? $"Belongs to {d.Building}" : d.Holder is { } h ? $"{(h.Loan ? "On loan to" : "With")} {h}" : d.RepairId != null ? "Away for repair" : d.Cart != "" ? $"In cart {d.Cart}" : "";

    /// <summary>A device here that nothing stops: it can be marked with the rest.</summary>
    public bool RecycleReady(Device? d) => d is { Condition: not "Decommissioned", Gone: false } && RecycleHold(d) == "";

    string RecycleRefusal(Found found, string scanned) =>
        found.Device is { } d ? d.Gone ? $"{d.Asset} was reported {d.LostOrStolen}. Keep it aside." : ""
        : found.UnusedAsset != "" ? $"{found.UnusedAsset} is not on any device in the records. Scan the serial number instead."
        : FindPerson(scanned) is { } p ? $"That is {p}'s card."
        : LooksLikeStudent(scanned) ? $"'{scanned}' looks like a student ID, but that student is not on the list."
        : !System.Text.RegularExpressions.Regex.IsMatch(scanned, Settings.SerialPattern) ? $"'{scanned}' is not an asset tag in the records, and does not look like a serial number." : "";

    /// <summary>Adds what was scanned or pasted. Something that isn't tagged here goes on too: Google may know it.</summary>
    public Result AddToRecycle(ScanList list, IReadOnlyList<string> texts)
    {
        var on = RecycleRows(list.Id); var ids = on.Select(r => r.DeviceId).OfType<long>().ToHashSet(); var serials = on.Where(r => r.DeviceId == null).Select(r => r.Serial).ToHashSet(StringComparer.OrdinalIgnoreCase);
        var add = new List<(Device? Device, string Serial)>(); var twice = new List<string>(); var no = new List<string>();
        foreach (var text in texts.Select(t => Words.CleanSerial(t, Settings)).Where(t => t != ""))
        {
            var found = Find(text);
            if (RecycleRefusal(found, text) is { Length: > 0 } why) { no.Add(why); continue; }
            if (found.Device is { } d ? !ids.Add(d.Id) : !serials.Add(text)) { twice.Add(found.Device?.Asset ?? text); continue; }
            add.Add((found.Device, found.Device?.Serial ?? text));
        }
        if (add.Count == 0 && texts.Count == 1 && twice.Count == 1) return new("ALREADY ON THE LIST", $"{twice[0]} is on this list already.", "warn");
        if (add.Count == 0) throw new RefusedException(no.Count > 0 ? string.Join(' ', no.Take(3)) + (no.Count > 3 ? $" And {no.Count - 3:N0} more like that." : "") : twice.Count > 0 ? "All of these are on the list already." : "There is nothing there to add.");

        using var c = new Change(this, _cn);
        foreach (var (d, serial) in add)
        {
            ListRowStep(c, list.Id, d?.Id, ("Operator", Operator), ("Event", "Scanned"), ("AssetID", d?.Asset ?? ""), ("Serial", serial), ("AtStation", d == null ? "Not tagged here" : AtStation(d)), ("Result", ""), ("Notes", ""));
            c.Log("recycle.added", d, null, RecycleTitle(list), d?.Asset ?? serial);
        }
        c.Commit();
        var left = (twice.Count == 0 ? "" : $" {twice.Count:N0} {(twice.Count == 1 ? "was" : "were")} on it already.") + (no.Count == 0 ? "" : $" {no.Count:N0} left out: {string.Join(' ', no.Take(3))}{(no.Count > 3 ? " ..." : "")}");
        if (add is [var (one, sn)])
        {
            if (one == null) return new("NOT TAGGED HERE", $"'{sn}' is on the list, but it isn't in the records, so there is nothing to mark here. Google may know it.{left}", "warn", c.Id);
            var hold = RecycleHold(one);
            return one.Condition == "Decommissioned" ? new($"ON THE LIST {one.Asset}", $"{one.Tagged} is marked decommissioned already.{left}", "warn", c.Id)
                : new($"ON THE LIST {one.Asset}", $"{one.Tagged}. {(hold == "" ? $"{AtStation(one)}." : $"{hold}: look at that first.")}{left}", hold != "" || no.Count > 0 ? "warn" : "ok", c.Id);
        }
        int unknown = add.Count(x => x.Device == null), look = add.Count(x => x.Device is { } d && RecycleHold(d) != "");
        return new($"{add.Count:N0} ON THE LIST", $"{add.Count:N0} added.{(look == 0 ? "" : $" {look:N0} to look at first: with somebody, in a cart, away for repair or at another school.")}{(unknown == 0 ? "" : $" {unknown:N0} {(unknown == 1 ? "is" : "are")} not tagged here.")}{left}", look + unknown + no.Count > 0 ? "warn" : "ok", c.Id);
    }

    List<RecycleRow> RecycleTicked(long listId, IReadOnlyCollection<long> rows) => [.. RecycleRows(listId).Where(r => rows.Contains(r.Id))];

    /// <summary>What marking the ticked ones would do: which go, and why each of the others is left.</summary>
    public (List<Device> Go, List<string> Left, int Carts) RecyclePlan(long listId, IReadOnlyCollection<long> rows)
    {
        var go = new List<Device>(); var left = new List<string>();
        foreach (var r in RecycleTicked(listId, rows))
        {
            var d = r.DeviceId is { } id ? GetDevice(id) : null;
            if (d == null || d.Asset == "") left.Add($"{(r.Serial == "" ? r.Asset : r.Serial)} is not tagged here");
            else if (d.Condition == "Decommissioned") left.Add($"{d.Asset} is decommissioned already");
            else if (d.Gone) left.Add($"{d.Asset} was reported {d.LostOrStolen}");
            else if (AtOther(d)) left.Add($"{d.Asset} belongs to {d.Building}: move it here first");
            else if (d.Holder is { } h) left.Add($"{d.Asset} is {(h.Loan ? "on loan to" : "with")} {h}: check it in first");
            else if (d.RepairId != null) left.Add($"{d.Asset} is away for repair: finish that first");
            else go.Add(d);
        }
        return (go, left, go.Count(d => d.Cart != ""));
    }

    /// <summary>Marks the ticked devices decommissioned, as one action. One that somebody has is left (Set-DecommissionedAfterDeprovision).</summary>
    public Result MarkRecycled(long listId, IReadOnlyCollection<long> rows, string comment)
    {
        var list = GetList("recycle", listId); comment = OneLine(comment);
        if (comment == "") throw new RefusedException("Say why they are being recycled.");
        var (go, left, _) = RecyclePlan(listId, rows);
        if (go.Count == 0) throw new RefusedException(left.Count == 0 ? "Tick the devices first." : $"None of these can be marked. {Shortly(left)}");
        using var c = new Change(this, _cn);
        foreach (var d in go)
        {
            ConditionStep(c, d, "Decommissioned", $"Recycled: {comment}");
            ListRowStep(c, list.Id, d.Id, ("Operator", Operator), ("Event", "Decommissioned"), ("AssetID", d.Asset), ("Serial", d.Serial), ("AtStation", "Decommissioned"), ("Result", "done"), ("Notes", comment));
        }
        c.Commit();
        return new(go.Count == 1 ? $"DECOMMISSIONED {go[0].Asset}" : $"{go.Count:N0} DECOMMISSIONED", $"{(go.Count == 1 ? $"{go[0].Tagged} is" : $"{go.Count:N0} devices are")} marked decommissioned ({comment}). Their records are kept.{(left.Count == 0 ? "" : $" {left.Count:N0} left as {(left.Count == 1 ? "it was" : "they were")}. {Shortly(left)}")}", left.Count == 0 ? "ok" : "warn", c.Id);
    }

    static string Shortly(List<string> texts) => string.Join("; ", texts.Take(4)) + (texts.Count > 4 ? $"; and {texts.Count - 4:N0} more." : ".");

    /// <summary>Takes devices off a list. One that was marked through it stays: that is its record.</summary>
    public Result RemoveFromRecycle(long listId, IReadOnlyCollection<long> rows)
    {
        var list = GetList("recycle", listId); var ticked = RecycleTicked(listId, rows);
        var off = ticked.Where(r => r.Done == "").ToList(); var kept = ticked.Count - off.Count;
        if (off.Count == 0) throw new RefusedException(kept == 0 ? "Tick the devices first." : "These have been recycled, so they stay on the list as the record of it.");
        using var c = new Change(this, _cn);
        foreach (var r in off) { c.Delete("scan_list_row", r.Id); c.Log("recycle.removed", r.DeviceId is { } id ? GetDevice(id) : null, null, RecycleTitle(list), r.Asset != "" ? r.Asset : r.Serial); }
        c.Commit();
        return new("OFF THE LIST", $"{(off.Count == 1 ? $"{(off[0].Asset != "" ? off[0].Asset : off[0].Serial)} is" : $"{off.Count:N0} devices are")} off this list. Nothing else about {(off.Count == 1 ? "it" : "them")} changed.{(kept == 0 ? "" : $" {kept:N0} stay on it, because they have been recycled.")}", "ok", c.Id);
    }
}
