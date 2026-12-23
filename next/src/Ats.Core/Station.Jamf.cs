using System.Globalization;
using Ats.Data;

namespace Ats.Core;

/// <summary>One iPad or Mac as Jamf has it, for the saved copy. No user fields. LastSeen: UTC ISO, "" when Jamf didn't say.</summary>
public sealed record JamfRow(string Kind, string JamfId, string Serial, string Name, string Asset, string Model, string Os, bool Managed, bool Supervised, string LastSeen, string Building, string Room, string Po);

/// <summary>A line of "iPads and Macs in Jamf": Jamf's device matched to ATS by serial, or one tagged here that Jamf hasn't (Jamf null).</summary>
public sealed record JamfListed(JamfRow? Jamf, string Serial, string Type, long? DeviceId, string AtsAsset, string AtsType, string Key, string Status, List<string> Flags);

public sealed partial class Station
{
    public static readonly IReadOnlyDictionary<string, string> JamfStatusText = new Dictionary<string, string>
    {
        ["NotInAts"] = "Not in ATS: can be added", ["NoTag"] = "Not in ATS: no asset tag in Jamf", ["TagUsed"] = "Not in ATS: its asset tag is used here",
        ["WrongType"] = "In ATS as another type", ["TagDiffers"] = "In ATS: asset tag differs", ["InAts"] = "In ATS", ["NotInJamf"] = "Tagged here, not in Jamf",
    };

    /// <summary>Replaces the saved copy with what Jamf has now. Not a change to the records: nothing here is history.</summary>
    public string SaveJamfCopy(IReadOnlyList<JamfRow> rows)
    {
        var at = SendStamp();
        using var tx = _cn.BeginTransaction();
        _cn.Run("DELETE FROM jamf_device");
        foreach (var r in rows.Where(r => r.Serial.Trim() != "").DistinctBy(r => r.Serial.Trim().ToUpperInvariant()))
            _cn.Run("INSERT INTO jamf_device(serial, kind, jamf_id, name, asset_tag, model, os, managed, supervised, last_seen, building, room, po, refreshed_at) VALUES(?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14)",
                r.Serial.Trim(), r.Kind, r.JamfId, r.Name, r.Asset.Trim(), r.Model, r.Os, r.Managed ? 1 : 0, r.Supervised ? 1 : 0, r.LastSeen, r.Building.Trim(), r.Room.Trim(), r.Po.Trim(), at);
        tx.Commit();
        var n = rows.Count(r => r.Kind == "mobiledevices"); var m = rows.Count(r => r.Kind == "computers");
        return $"Read {n:N0} iPad{(n == 1 ? "" : "s")} and {m:N0} Mac{(m == 1 ? "" : "s")} from Jamf.";
    }

    static string JamfType(string kind) => kind == "computers" ? "Mac" : "iPad";

    /// <summary>The saved copy matched to ATS by serial (Get-JamfInventoryRows), with the iPads and Macs tagged here that Jamf hasn't. At: when it was read ("" never).</summary>
    public (string At, List<JamfListed> Rows) JamfInventory()
    {
        var at = Convert.ToString(_cn.Scalar("SELECT MAX(refreshed_at) FROM jamf_device"), CultureInfo.InvariantCulture) ?? "";
        var list = new List<JamfListed>();
        if (at == "") return (at, list);
        foreach (var r in _cn.Rows("""
            SELECT j.kind, j.jamf_id, j.serial, j.name, j.asset_tag, j.model, j.os, j.managed, j.supervised, j.last_seen, j.building, j.room, j.po,
              COALESCE(d.id, ''), COALESCE(d.type, ''), COALESCE(t.asset_id, ''), COALESCE(d.condition, ''),
              EXISTS (SELECT 1 FROM tag u WHERE u.ended_at IS NULL AND j.asset_tag <> '' AND u.asset_id = j.asset_tag)
            FROM jamf_device j
            LEFT JOIN device d ON d.id = (SELECT x.id FROM device x JOIN tag y ON y.device_id = x.id AND y.ended_at IS NULL WHERE x.serial = j.serial COLLATE NOCASE ORDER BY x.id DESC LIMIT 1)
            LEFT JOIN tag t ON t.device_id = d.id AND t.ended_at IS NULL
            ORDER BY j.kind DESC, j.serial
            """).ToList())
        {
            var j = new JamfRow(r[0], r[1], r[2], r[3], r[4], r[5], r[6], r[7] == "1", r[8] == "1", r[9], r[10], r[11], r[12]);
            var (ats, atsType, condition) = (r[15], r[14], r[16]);
            var type = JamfType(j.Kind);
            var key = ats == "" ? (j.Asset == "" ? "NoTag" : r[17] == "1" ? "TagUsed" : "NotInAts")
                : JamfPlan.Kind(atsType) != j.Kind ? "WrongType" : j.Asset != "" && !j.Asset.Equals(ats, StringComparison.OrdinalIgnoreCase) ? "TagDiffers" : "InAts";
            DateTimeOffset? seen = DateTimeOffset.TryParse(j.LastSeen, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var s) ? s : null;
            var flags = JamfPlan.Flags(new(j.Kind == "computers", j.Managed, j.Supervised, null, null, false, j.Asset, seen, j.Kind == "computers"), ats, condition, Now)
                .Where(f => !f.StartsWith("Jamf has asset tag", StringComparison.Ordinal)).ToList();   // that one is its status
            list.Add(new(j, j.Serial, type, r[13] == "" ? null : long.Parse(r[13], CultureInfo.InvariantCulture), ats, atsType, key, JamfStatusText[key], flags));
        }
        foreach (var r in _cn.Rows("""
            SELECT d.id, d.serial, d.type, t.asset_id FROM device d JOIN tag t ON t.device_id = d.id AND t.ended_at IS NULL
            WHERE d.condition <> 'Decommissioned' AND d.serial <> '' AND (d.type LIKE '%ipad%' OR d.type LIKE '%iphone%' OR (d.type LIKE '%mac%' AND d.type NOT LIKE '%chromebook%'))
              AND NOT EXISTS (SELECT 1 FROM jamf_device j WHERE j.serial = d.serial COLLATE NOCASE)
            ORDER BY t.asset_id
            """).ToList())
            list.Add(new(null, r[1], JamfType(JamfPlan.Kind(r[2])), long.Parse(r[0], CultureInfo.InvariantCulture), r[3], r[2], "NotInJamf", JamfStatusText["NotInJamf"], []));
        return (at, list);
    }
}
