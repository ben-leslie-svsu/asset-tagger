using Ats.Data;

namespace Ats.Core;

/// <summary>One step in the admin log. Undone: a later step took it back. Undo: this step takes another back.</summary>
public sealed record LogRow(long Seq, string At, string Station, string Operator, string Action, string Asset, string Serial, string Person, string Note, bool Undone, bool Undo, string Id = "", bool CanUndo = false);

public sealed partial class Station
{
    /// <summary>
    /// Everything that was recorded, newest first, for the admin log: who did each step, at which computer, what an import
    /// said, and what was undone. Before: the oldest seq shown so far, for the next page. Text: any of it.
    /// </summary>
    public List<LogRow> AdminLog(string text, long before = long.MaxValue, int count = 200)
    {
        var like = $"%{text.Trim().Replace("\\", "\\\\").Replace("%", "\\%").Replace("_", "\\_")}%";
        return [.. _cn.Rows("""
            SELECT * FROM (
              SELECT e.seq, e.at, e.station, e.operator, e.action,
                coalesce((SELECT t.asset_id FROM tag t WHERE t.device_id = e.device_id ORDER BY t.ended_at IS NULL DESC, t.id DESC LIMIT 1), '') AS asset,
                coalesce(d.serial, '') AS serial, coalesce(p.name, '') AS person, e.note,
                EXISTS (SELECT 1 FROM event u WHERE u.undoes = e.id) AS undone, e.undoes IS NOT NULL AS undo, e.id,
                coalesce(json_array_length(e.data, '$.steps'), 0) > 0 AS steps
              FROM event e LEFT JOIN device d ON d.id = e.device_id LEFT JOIN person p ON p.id = e.person_id
              WHERE e.seq < ?1)
            WHERE ?2 = '%%' OR action LIKE ?2 ESCAPE '\' OR note LIKE ?2 ESCAPE '\' OR operator LIKE ?2 ESCAPE '\' OR station LIKE ?2 ESCAPE '\'
              OR asset LIKE ?2 ESCAPE '\' OR serial LIKE ?2 ESCAPE '\' OR person LIKE ?2 ESCAPE '\'
            ORDER BY seq DESC LIMIT ?3
            """, before, like, count).Select(r => new LogRow(long.Parse(r[0]), r[1], r[2], r[3], r[4], r[5], r[6], r[7], r[8], r[9] == "1", r[10] == "1", r[11], r[12] == "1" && r[9] != "1" && r[10] != "1"))];
    }
}
