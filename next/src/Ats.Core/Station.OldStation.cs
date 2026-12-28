using System.Text.Json;
using Ats.Data;

namespace Ats.Core;

/// <summary>A row waiting for the old station's Sheet: its tab, and its fields by column name.</summary>
public sealed record OldRow(long Id, string Tab, Dictionary<string, string> Fields);

/// <summary>How the link to the old station's Sheet stands.</summary>
public sealed record OldState(bool On, string Sheet, int Waiting, int Sent, string SentAt, string Since);

public sealed partial class Station
{
    // ------------------------------------------------------------ the old station's shared Sheet
    //
    // While both versions are in use, each hand-out and check-in done here goes to the old station (the PowerShell ATS) as the
    // record lines it would have written itself: issues, device-places and return-reasons. They go into its shared Google Sheet,
    // and the old station adds them to its files on its next sync, as it does a front office's. Only what was done here, from
    // when the link was made: nothing the old station sent, nothing done at another desk or a front office.

    string OldSetting(string key) => _cn.Scalar("SELECT value FROM setting WHERE key = ?1", "old." + key) as string ?? "";
    void SetOld(string key, string value) => _cn.Run("INSERT INTO setting(key, value) VALUES(?1, ?2) ON CONFLICT(key) DO UPDATE SET value = ?2", "old." + key, value);

    /// <summary>The ID of the old station's Sheet, or "" when there is no link.</summary>
    public string OldSheet => OldSetting("sheet");
    public bool OldOn => OldSheet != "";

    public OldState OldStatus() => new(OldOn, OldSheet, (int)(long)_cn.Scalar("SELECT count(*) FROM old_out WHERE state = 'waiting'")!,
        (int)(long)_cn.Scalar("SELECT count(*) FROM old_out WHERE state = 'sent'")!, OldSetting("sent"), OldSetting("since"));

    /// <summary>From now on, each hand-out and check-in done here goes to the old station's Sheet.</summary>
    public void ConnectOld(string sheet)
    {
        if (Office) throw new RefusedException("A front office doesn't send to the old station: IT's station does.");
        if (OldOn) throw new RefusedException("This station already sends to the old station's Sheet. Disconnect first.");
        if (sheet.Trim() == "") throw new RefusedException("Paste the old station's Sheet link.");
        using var tx = _cn.BeginTransaction();
        SetOld("sheet", sheet.Trim()); SetOld("since", Now.UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ssZ", System.Globalization.CultureInfo.InvariantCulture)); SetOld("sent", "");
        tx.Commit();
    }

    /// <summary>Nothing more goes to the old station. Returns how many rows were still waiting: they never will go.</summary>
    public int DisconnectOld()
    {
        using var tx = _cn.BeginTransaction();
        var left = (int)(long)_cn.Scalar("SELECT count(*) FROM old_out WHERE state = 'waiting'")!;
        _cn.Run("DELETE FROM old_out WHERE state = 'waiting'");
        _cn.Run("DELETE FROM setting WHERE key LIKE 'old.%'");
        tx.Commit();
        return left;
    }

    /// <summary>The rows still to go, oldest first.</summary>
    public List<OldRow> OldWaiting(int max = 500) =>
        [.. _cn.Rows("SELECT id, tab, fields FROM old_out WHERE state = 'waiting' ORDER BY id LIMIT ?1", max)
            .Select(r => new OldRow(long.Parse(r[0]), r[1], JsonSerializer.Deserialize<Dictionary<string, string>>(r[2])!))];

    public void OldSent(IEnumerable<long> ids)
    {
        var at = Now.UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ssZ", System.Globalization.CultureInfo.InvariantCulture);
        using var tx = _cn.BeginTransaction();
        foreach (var id in ids) _cn.Run("UPDATE old_out SET state = 'sent', sent_at = ?2 WHERE id = ?1 AND state = 'waiting'", id, at);
        SetOld("sent", at);
        tx.Commit();
    }

    /// <summary>
    /// After an action done here is saved (Change.Commit): its hand-outs and check-ins, as the old station's lines. Read from what
    /// it changed, so a swap, a take-over, an undo and a check-in's reason are all caught. Loans aren't sent: only hand-outs.
    /// </summary>
    internal void OldQueue(string action, string at, string by, IReadOnlyList<Change.Step> steps)
    {
        foreach (var s in steps.Where(s => s.Table == "checkout"))
        {
            // The row as it is now, or as it was before it was taken away (an undone hand-out).
            var row = s.Col == "*" ? Fields(s.Was) : s.Col == "" ? Fields(s.Now) : _cn.Record("SELECT * FROM checkout WHERE id = ?1", s.Id) is { } r ? r.ToDictionary(x => x.Key, x => x.Value is null or DBNull ? "" : Convert.ToString(x.Value, System.Globalization.CultureInfo.InvariantCulture)!) : null;
            if (row == null || row.GetValueOrDefault("kind") != "assigned") continue;
            var who = Text(s.Col) switch
            {
                "" => ("Issued", row["started_at"], row.GetValueOrDefault("note") ?? ""),
                "*" => ("Returned", at, "hand-out undone in ATS-Next"),
                "ended_at" when Text(s.Was) == "" && Text(s.Now) != "" => ("Returned", Text(s.Now), row.GetValueOrDefault("end_reason") == "undone" ? "hand-out undone in ATS-Next" : row.GetValueOrDefault("end_note") ?? ""),
                "ended_at" when Text(s.Was) != "" && Text(s.Now) == "" => ("Issued", at, "check-in undone in ATS-Next"),
                "return_reason" when Text(s.Now) != "" => ("Reason", at, Text(s.Now)),
                _ => default,
            };
            if (who.Item1 == null) continue;
            var device = long.Parse(row["device_id"]); var person = long.Parse(row["person_id"]);
            var asset = _cn.Scalar("SELECT asset_id FROM tag WHERE device_id = ?1 ORDER BY ended_at IS NULL DESC, started_at DESC LIMIT 1", device) as string ?? "";
            var p = _cn.Record("SELECT external_id, name FROM person WHERE id = ?1", person);
            var id = p?["external_id"] as string ?? "";
            // The old station knows a device by its asset ID, and a person by their ID.
            if (asset == "" || id == "" || id.StartsWith("no-id:", StringComparison.Ordinal)) continue;
            var serial = _cn.Scalar("SELECT serial FROM device WHERE id = ?1", device) as string ?? "";
            var (kind, when, note) = who;
            if (kind == "Reason")
            {
                // Keyed by the check-in's own time, as the old station keys it.
                Queue("return-reasons", action, at, new() { ["EntryUtc"] = row.GetValueOrDefault("ended_at") ?? "", ["AssetID"] = asset, ["StudentID"] = id, ["Reason"] = note, ["TimestampUtc"] = at, ["Operator"] = by });
                continue;
            }
            Queue("issues", action, at, new() { ["AssetID"] = asset, ["Serial"] = serial, ["StudentID"] = id, ["StudentName"] = p!["name"] as string ?? "", ["Action"] = kind, ["TimestampUtc"] = when, ["Operator"] = by, ["Notes"] = note });
            // Where it belongs now: the school, with no OU. The old station only uses a place that agrees with issues, so without
            // this it could go by an older hand-out's; with no OU, its Update Google leaves the OU as ATS-Next set it.
            var school = _cn.Scalar("SELECT b.name FROM device d JOIN building b ON b.id = d.building_id WHERE d.id = ?1", device) as string ?? "";
            Queue("device-places", action, at, new() { ["AssetID"] = asset, ["Serial"] = serial, ["StudentID"] = kind == "Issued" ? id : "", ["Action"] = kind, ["School"] = school, ["Location"] = school, ["OU"] = "", ["TimestampUtc"] = when, ["Operator"] = by });
        }

        static string Text(object? v) => v switch { JsonElement { ValueKind: JsonValueKind.String } j => j.GetString()!, JsonElement { ValueKind: JsonValueKind.Number } j => j.GetRawText(), JsonElement => "", string t => t, _ => "" };
        static Dictionary<string, string>? Fields(JsonElement j) => j.ValueKind != JsonValueKind.Object ? null : j.EnumerateObject().ToDictionary(p => p.Name, p => Text(p.Value));
    }

    void Queue(string tab, string action, string at, Dictionary<string, string> fields) =>
        _cn.Run("INSERT INTO old_out(tab, fields, action_id, made_at) VALUES(?1, ?2, ?3, ?4)", tab, JsonSerializer.Serialize(fields), action, at);
}
