using System.Text.Json;
using Ats.Data;

namespace Ats.Core;

public sealed partial class Station
{
    /// <summary>The last undo changed the list of schools: names all over the screen may be different.</summary>
    public bool SchoolsUndone { get; private set; }

    /// <summary>
    /// Puts back exactly what an action changed: a swap comes undone on both sides, a device goes back to who had it.
    /// If anything it changed has been changed again since, nothing is undone, and the message says what to do.
    /// </summary>
    public Result Undo(string actionId, string why = "")
    {
        var row = _cn.Rows("SELECT device_id, json_extract(data, '$.steps'), person_id, json_extract(data, '$.detail'), action FROM event WHERE id = ?1", actionId).FirstOrDefault()
            ?? throw new RefusedException("There is nothing to undo.");
        if (row[1] == "") throw new RefusedException("That was done in the old ATS, so it can't be undone here.");
        if (_cn.Scalar("SELECT 1 FROM event WHERE undoes = ?1", actionId) != null) throw new RefusedException("That has been undone already.");
        NeedAllowed(row[4]);
        var steps = JsonSerializer.Deserialize<List<Change.Step>>(row[1])!;
        steps.Reverse();

        using var c = new Change(this, _cn);
        var note = why.Trim() == "" ? "undone" : $"undone: {why.Trim()}";
        var said = new List<string>(); var lines = new List<(Device? Device, long? Person, string Text)>();
        var reopened = new List<long>();
        void Tell(Device? d, long? person, string sentence, string line) { said.Add(sentence); lines.Add((d, person, $"Undone: {line}")); }

        foreach (var g in steps.GroupBy(s => (s.Table, s.Id)))
        {
            var (table, id) = g.Key;
            var made = g.FirstOrDefault(s => s.Col == ""); var deleted = g.FirstOrDefault(s => s.Col == "*");
            bool Changed(string col) => made == null && g.Any(s => s.Col == col);
            if (deleted != null) c.Restore(table, deleted.Was);
            var before = new Dictionary<string, object?>();
            foreach (var s in g.Where(s => s.Col is not ("" or "*")))
            {
                if (_cn.Scalar($"SELECT 1 FROM {table} WHERE rowid = ?1", id) == null || !Change.Same(before.TryGetValue(s.Col, out var then) ? then : _cn.Scalar($"SELECT {s.Col} FROM {table} WHERE rowid = ?1", id), s.Now)) throw ChangedSince(table, id);
                if (table == "checkout" && s.Col == "ended_at") NeedFree(id);
                // A pairing put right: what has ended on the device since stays there.
                if (s.Col == "device_id" && _cn.Scalar($"SELECT {(table == "repair" ? "closed_at" : "ended_at")} FROM {table} WHERE id = ?1", id) is string) throw ChangedSince(table, id);
                before[s.Col] = Change.Value(s.Was);
            }
            if (before.Count > 0) try { c.Set(table, id, [.. before.Select(b => (b.Key, b.Value))]); }
            catch (Microsoft.Data.Sqlite.SqliteException e) when (table == "cart_slot" && e.SqliteErrorCode == 19) { throw new RefusedException("Something else is in its slot now, so this can't be undone."); }

            if (table == "checkout")
            {
                if (made != null && _cn.Scalar("SELECT ended_at FROM checkout WHERE id = ?1", id) is string) throw ChangedSince(table, id);
                var (d, p, who) = Side(id);
                if (made != null)
                {
                    c.Set(table, id, ("ended_at", c.At), ("ended_by", Operator), ("end_reason", "undone"), ("end_note", note));
                    Tell(d, p, $"{d.Asset} is no longer with {who}.", $"not with {who}");
                }
                else if (Changed("ended_at")) reopened.Add(id);
                else if (Changed("due_at")) Tell(d, p, $"{d.Asset}: {Words.Due(d.Holder?.Due, Now)} again.", $"{Words.Due(d.Holder?.Due, Now)} again");
            }
            else if (table == "tag")
            {
                if (made != null && _cn.Scalar("SELECT ended_at FROM tag WHERE id = ?1", id) is string) throw ChangedSince(table, id);
                var t = _cn.Rows("SELECT asset_id, device_id FROM tag WHERE id = ?1", id).First();
                var d = GetDevice(long.Parse(t[1])) with { Asset = t[0] };
                if (made != null)
                {
                    if (d.Holder != null || OpenRepair(d) != null || d.Cart != "") throw ChangedSince(table, id);
                    c.Set(table, id, ("ended_at", c.At), ("end_reason", note), ("label_needed", 0));
                    Tell(d, null, $"{d.Asset} is available again; {d.Serial} can be scanned again.", $"{d.Asset} taken off");
                }
                else if (Changed("ended_at"))
                {
                    if (_cn.Scalar("SELECT count(*) FROM tag WHERE (asset_id = ?1 OR device_id = ?2) AND ended_at IS NULL", d.Asset, d.Id) is not 1L)
                        throw new RefusedException($"{d.Asset} or {d.Serial} has been tagged again since, so this can't be undone.");
                    // The same asset ID may have been taken off another serial just now, to come back here.
                    said.RemoveAll(x => x.StartsWith($"{d.Asset} is available again", StringComparison.Ordinal));
                    Tell(d, null, $"{d.Asset} is on {d.Serial} again.", $"{d.Asset} back on");
                }
                else if (Changed("label_needed")) Tell(d, null, $"{d.Asset} needs a label again.", "it needs a label");
                TouchedIds.Add(d.Asset);
            }
            else if (table == "device")
            {
                if (made != null) continue;
                var d = GetDevice(id);
                if (d.Asset == "") continue;
                if (Changed("condition")) Tell(d, null, d.InService ? $"{d.Asset} is back in service." : $"{d.Asset} is marked {d.Status.ToLowerInvariant()} again.", d.InService ? "back in service" : d.Status.ToLowerInvariant());
                if (Changed("hold_note")) Tell(d, null, d.Held ? $"{d.Asset} is held again." : $"{d.Asset} is not held.", d.Held ? "held again" : "not held");
                if (Changed("is_loaner")) Tell(d, null, d.Loaner ? $"{d.Asset} is a loaner again." : $"{d.Asset} is not a loaner.", d.Loaner ? "a loaner again" : "not a loaner");
                if (Changed("type")) Tell(d, null, $"{d.Asset} is recorded as {d.Type} again.", $"type {d.Type}");
                else if (Changed("building_id") && !Changed("condition")) Tell(d, null, d.Building == "" ? $"{d.Asset} is set aside for no school." : $"{d.Asset} is set aside for {d.Building} again.", d.Building == "" ? "no school" : d.Building);
            }
            else if (table == "asset_id") continue;   // an ID stays known once it has been on something
            else if (made != null && deleted == null)
            {
                // What it made goes, but only as it was made: nothing done to it since is lost.
                if (JsonSerializer.Serialize(Change.Row(_cn, table, id)) != JsonSerializer.Serialize(made.Now)) throw ChangedSince(table, id);
                var on = DeviceOf(table, id) is { } dev ? GetDevice(dev) : null;
                try { c.Delete(table, id); }
                catch (Microsoft.Data.Sqlite.SqliteException e) when (e.SqliteErrorCode == 19) { throw new RefusedException("Something else in the records belongs to it by now, so this can't be undone."); }
                switch (table)
                {
                    case "repair": Tell(on, null, $"The repair of {on!.Asset} is off the record.", "the repair"); break;
                    case "missing": Tell(on, null, $"{on!.Asset} is not marked missing.", "not missing"); break;
                    case "maintenance": if (Change.Value(made.Now.GetProperty("type")) as string != "Audited") lines.Add((on, null, "Undone: the maintenance entry")); break;
                    case "scan_list_row" when Listed(made.Now).Kind == "audit": Tell(on, null, $"{on?.Asset ?? row[3]} is out of the audit.", "not in the audit"); break;
                    case "scan_list_row" when Listed(made.Now) is { Kind: "recycle", Event: "Scanned" } on1: Tell(on, null, $"{on1.Name} is off the recycling list.", "off the recycling list"); break;
                    case "cart_slot": Tell(on, null, $"{on!.Asset} is out of {on.Cart}.", $"out of {on.Cart}"); break;
                    case "no_device": Tell(null, id, $"{GetPerson(id).Name} counts as needing a device again.", "needs a device"); break;
                    case "cart": Tell(null, null, "The cart is gone.", "the cart"); break;
                    case "held_barcode": var held = Change.Value(made.Now.GetProperty("barcode")); Tell(null, null, $"{held} is not held.", $"{held} not held"); break;
                }
            }
            else if (deleted != null)
            {
                switch (table)
                {
                    case "scan_list_row": var l = Listed(deleted.Was); Tell(DeviceOf(table, id) is { } back ? GetDevice(back) : null, null, $"{l.Name} is on the recycling list again.", "on the recycling list again"); break;
                    case "old_list_waiting": var o = GetOld(id); TouchedIds.Add(o.Asset == "" ? o.Serial : o.Asset); Tell(null, null, $"{(o.Asset == "" ? o.Serial : o.Asset)} is waiting on the old list again.", "waiting on the old list"); break;
                    case "cart_slot": var d = GetDevice(id); Tell(d, null, $"{d.Asset} is in {d.Cart} again.", $"in {d.Cart}"); break;
                    case "no_device": Tell(null, id, $"{GetPerson(id).Name} doesn't need a device, as before.", "doesn't need a device"); break;
                    case "cart": Tell(null, null, $"Cart {_cn.Scalar("SELECT code FROM cart WHERE id = ?1", id)} is back.", "the cart is back"); break;
                    case "held_barcode": var again = Change.Value(deleted.Was.GetProperty("barcode")); Tell(null, null, $"{again} is held again.", $"{again} held again"); break;
                }
            }
            else if (DeviceOf(table, id) is { } about)
            {
                var d = GetDevice(about);
                switch (table)
                {
                    case "repair" when Changed("closed_at"): Tell(d, null, $"The repair of {d.Asset} is open again.", "the repair is open"); break;
                    case "repair" when Changed("ready_at"): Tell(d, null, $"{d.Asset} is still away for repair.", "still away for repair"); break;
                    case "repair" when Changed("ticket"): Tell(d, null, $"The ticket on the repair of {d.Asset} is as it was.", "the repair's ticket"); break;
                    case "missing" when Changed("ended_at"): Tell(d, null, $"{d.Asset} is marked missing again.", "missing"); break;
                    case "maintenance": Tell(d, null, $"The ticket is as it was.", "the ticket"); break;
                    case "cart_slot": Tell(d, null, $"{d.Asset} is in {d.Cart} again.", $"in {d.Cart}"); break;
                }
            }
            else if (table == "no_device") Tell(null, id, $"{GetPerson(id).Name}: the reason is as it was.", "the reason");
            else if (table == "cart") Tell(null, null, $"Cart {_cn.Scalar("SELECT code FROM cart WHERE id = ?1", id)} is as it was.", "the cart");
        }
        // Reopening is checked once everything else is back: the device has to be free, and so does the person.
        foreach (var id in reopened)
        {
            var (d, p, who) = Side(id);
            c.Set("checkout", id, ("return_reason", null));
            if (d.Asset == "") throw new RefusedException($"{d.Serial} has no asset tag now, so it can't go back to {who}.");
            if (!d.InService) throw new RefusedException($"{d.Asset} is marked {d.ConditionText} since. Put it back in service first.");
            Tell(d, p, $"{d.Asset} is with {who} again.", $"with {who} again");
        }
        var school = steps.Exists(s => s.Table is "building" or "building_ou");
        if (school) Tell(null, null, steps.Exists(s => s is { Table: "building", Col: "" }) ? $"{row[3]} is not in the list of schools." : "The list of schools is as it was.", "the list of schools");
        if (lines.Count == 0) throw new RefusedException("That can't be undone.");
        for (var i = 0; i < lines.Count; i++) c.Log("undo", lines[i].Device, lines[i].Person, why.Trim(), lines[i].Text, undoes: i == 0 ? actionId : null);
        // Something done to a pile at once is told as a pile.
        var many = lines.Where(l => l.Device != null).Select(l => l.Device!.Id).Distinct().Count() is > 3 and var n ? n : 0;
        var all = said.Distinct().ToList();
        var name = many > 0 ? $"{many:N0} DEVICES" : row[0] != "" ? Names([GetDevice(long.Parse(row[0]))]) : row[2] != "" ? GetPerson(long.Parse(row[2])).Name : row[3];
        c.Commit(); SchoolsUndone = school;
        return new($"UNDONE {name}", all.Count == 0 ? "It is off the record." : string.Join(' ', all.Take(6)) + (all.Count > 6 ? $" And {all.Count - 6:N0} more." : ""), "warn");
    }

    /// <summary>What a row of a collection, an audit or a recycling list is about.</summary>
    (string Kind, string Event, string Name) Listed(JsonElement row)
    {
        using var data = JsonDocument.Parse((string)Change.Value(row.GetProperty("data"))!);
        string Get(string cell) => data.RootElement.TryGetProperty(cell, out var v) ? v.ToString() : "";
        return (_cn.Scalar("SELECT kind FROM scan_list WHERE id = ?1", Change.Value(row.GetProperty("scan_list_id"))) as string ?? "", Get("Event"), Get("AssetID") is { Length: > 0 } a ? a : Get("Serial"));
    }

    /// <summary>A hand-out can only be opened again when nobody has the device, and the student has no other.</summary>
    void NeedFree(long checkout)
    {
        var (d, person, who) = Side(checkout);
        if (d.Holder != null) throw new RefusedException($"{d.Asset} is with {d.Holder} now, so it can't go back to {who}.");
        // Out to someone and back since (lent, handed out): then nobody has it now, but it has moved on.
        if (_cn.Scalar("SELECT 1 FROM checkout x, checkout c WHERE c.id = ?1 AND x.device_id = c.device_id AND x.id <> c.id AND x.started_at > c.ended_at", checkout) != null)
            throw new RefusedException($"{d.Asset} has been out again since, so it can't go back to {who}.");
        var others = ReadDevices("WHERE c.person_id = ?1 AND c.one_per_person = 1 AND c.kind = (SELECT kind FROM checkout WHERE id = ?2 AND one_per_person = 1)", person, checkout);
        if (others.Count > 0) throw new RefusedException($"{who} has {Names(others)} now, so {d.Asset} can't go back to them.");
    }

    (Device Device, long Person, string Who) Side(long checkout)
    {
        var r = _cn.Rows("SELECT c.device_id, c.person_id, p.name, p.external_id FROM checkout c JOIN person p ON p.id = c.person_id WHERE c.id = ?1", checkout).First();
        return (GetDevice(long.Parse(r[0])), long.Parse(r[1]), $"{r[2]} ({r[3]})");
    }

    long? DeviceOf(string table, long id) => table switch
    {
        "device" or "cart_slot" => id,
        "checkout" or "tag" or "missing" or "repair" or "maintenance" or "scan_list_row" => _cn.Scalar($"SELECT device_id FROM {table} WHERE id = ?1", id) as long?,
        _ => null,
    };

    /// <summary>Why it can't be undone, in terms of the device and not the table.</summary>
    RefusedException ChangedSince(string table, long id)
    {
        if (DeviceOf(table, id) is not { } device) return new("It has been changed since, so this can't be undone.");
        var d = GetDevice(device);
        var now = d.Holder != null ? $"it is with {d.Holder} now" : !d.InService ? $"it is marked {d.ConditionText} now" : "it has been changed since";
        return new($"{(d.Asset == "" ? d.Serial : d.Asset)}: {now}, so this can't be undone. Fix it with a new hand-out or check-in.");
    }
}
