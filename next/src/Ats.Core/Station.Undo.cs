using System.Text.Json;
using Ats.Data;

namespace Ats.Core;

public sealed partial class Station
{
    /// <summary>
    /// Puts back exactly what an action changed: a swap comes undone on both sides, a device goes back to who had it.
    /// If anything it changed has been changed again since, nothing is undone, and the message says what to do.
    /// </summary>
    public Result Undo(string actionId, string why = "")
    {
        var row = _cn.Rows("SELECT device_id, json_extract(data, '$.steps') FROM event WHERE id = ?1", actionId).FirstOrDefault()
            ?? throw new RefusedException("There is nothing to undo.");
        if (row[1] == "") throw new RefusedException("That was done in the old ATS, so it can't be undone here.");
        if (_cn.Scalar("SELECT 1 FROM event WHERE undoes = ?1", actionId) != null) throw new RefusedException("That has been undone already.");
        var steps = JsonSerializer.Deserialize<List<Change.Step>>(row[1])!;
        steps.Reverse();

        using var c = new Change(this, _cn);
        var note = why.Trim() == "" ? "undone" : $"undone: {why.Trim()}";
        var said = new List<string>(); var lines = new List<(Device Device, long? Person, string Text)>();
        var reopened = new List<long>();
        foreach (var g in steps.GroupBy(s => (s.Table, s.Id)))
        {
            var (table, id) = g.Key;
            var made = g.Any(s => s.Col == "");
            // Columns a row was made with aren't steps, so a row this action made only has to be still open.
            foreach (var s in g.Where(s => s.Col != ""))
            {
                if (!Change.Same(_cn.Scalar($"SELECT {s.Col} FROM {table} WHERE id = ?1", id), s.Now)) throw ChangedSince(table, id);
                if (table == "checkout" && s.Col == "ended_at") NeedFree(id);
                c.Set(table, id, (s.Col, Change.Value(s.Was)));
            }
            if (made && table is "checkout" or "tag" && _cn.Scalar($"SELECT ended_at FROM {table} WHERE id = ?1", id) is string) throw ChangedSince(table, id);
            if (table == "checkout")
            {
                var (d, p, who) = Side(id);
                if (made)
                {
                    c.Set(table, id, ("ended_at", c.At), ("ended_by", Operator), ("end_reason", "undone"), ("end_note", note));
                    said.Add($"{d.Asset} is no longer with {who}.");
                    lines.Add((d, p, $"Undone: not with {who}"));
                }
                else if (g.Any(s => s.Col == "ended_at")) reopened.Add(id);
            }
            else if (table == "tag")
            {
                var t = _cn.Rows("SELECT asset_id, device_id FROM tag WHERE id = ?1", id).First();
                var d = GetDevice(long.Parse(t[1])) with { Asset = t[0] };
                if (made)
                {
                    if (d.Holder != null) throw ChangedSince(table, id);
                    c.Set(table, id, ("ended_at", c.At), ("end_reason", note), ("label_needed", 0));
                    said.Add($"{d.Asset} is available again; {d.Serial} can be scanned again.");
                    lines.Add((d, null, $"Undone: {d.Asset} taken off"));
                }
                else if (g.Any(s => s.Col == "ended_at"))
                {
                    if (_cn.Scalar("SELECT count(*) FROM tag WHERE (asset_id = ?1 OR device_id = ?2) AND ended_at IS NULL", d.Asset, d.Id) is not 1L)
                        throw new RefusedException($"{d.Asset} or {d.Serial} has been tagged again since, so this can't be undone.");
                    said.Add($"{d.Asset} is on {d.Serial} again.");
                    lines.Add((d, null, $"Undone: {d.Asset} back on"));
                }
                TouchedIds.Add(d.Asset);
            }
            else if (table == "device" && !made && g.Any(s => s.Col == "condition"))
            {
                var d = GetDevice(id);
                said.Add(d.InService ? $"{d.Asset} is back in service." : $"{d.Asset} is marked {Words.Condition(d.Condition).ToLowerInvariant()} again.");
                lines.Add((d, null, $"Undone: {(d.InService ? "back in service" : Words.Condition(d.Condition).ToLowerInvariant())}"));
            }
        }
        // Reopening is checked once everything else is back: the device has to be free, and so does the person.
        foreach (var id in reopened)
        {
            var (d, p, who) = Side(id);
            c.Set("checkout", id, ("return_reason", null));
            if (d.Asset == "") throw new RefusedException($"{d.Serial} has no asset tag now, so it can't go back to {who}.");
            if (!d.InService) throw new RefusedException($"{d.Asset} is marked {d.ConditionText} since. Put it back in service first.");
            said.Add($"{d.Asset} is with {who} again.");
            lines.Add((d, p, $"Undone: with {who} again"));
        }
        if (lines.Count == 0) throw new RefusedException("That can't be undone.");
        for (var i = 0; i < lines.Count; i++) c.Log("undo", lines[i].Device, lines[i].Person, why.Trim(), lines[i].Text, undoes: i == 0 ? actionId : null);
        var about = GetDevice(long.Parse(row[0]));
        c.Commit();
        return new($"UNDONE {(about.Asset == "" ? about.Serial : about.Asset)}", string.Join(' ', said), "warn");
    }

    /// <summary>A hand-out can only be opened again when nobody has the device, and the student has no other.</summary>
    void NeedFree(long checkout)
    {
        var (d, person, who) = Side(checkout);
        if (d.Holder != null) throw new RefusedException($"{d.Asset} is with {d.Holder} now, so it can't go back to {who}.");
        var others = ReadDevices("WHERE c.person_id = ?1 AND c.one_per_person = 1 AND c.kind = (SELECT kind FROM checkout WHERE id = ?2 AND one_per_person = 1)", person, checkout);
        if (others.Count > 0) throw new RefusedException($"{who} has {Names(others)} now, so {d.Asset} can't go back to them.");
    }

    (Device Device, long Person, string Who) Side(long checkout)
    {
        var r = _cn.Rows("SELECT c.device_id, c.person_id, p.name, p.external_id FROM checkout c JOIN person p ON p.id = c.person_id WHERE c.id = ?1", checkout).First();
        return (GetDevice(long.Parse(r[0])), long.Parse(r[1]), $"{r[2]} ({r[3]})");
    }

    /// <summary>Why it can't be undone, in terms of the device and not the table.</summary>
    RefusedException ChangedSince(string table, long id)
    {
        var device = table switch { "device" => id, "checkout" or "tag" or "missing" or "repair" => (long)_cn.Scalar($"SELECT device_id FROM {table} WHERE id = ?1", id)!, _ => 0 };
        var d = GetDevice(device);
        var now = d.Holder != null ? $"it is with {d.Holder} now" : !d.InService ? $"it is marked {d.ConditionText} now" : "it has been changed since";
        return new($"{(d.Asset == "" ? d.Serial : d.Asset)}: {now}, so this can't be undone. Fix it with a new hand-out or check-in.");
    }
}
