using Ats.Data;

namespace Ats.Core;

/// <summary>Missing, lost and stolen devices (50-Missing.ps1, 33-Stolen.ps1).</summary>
public sealed partial class Station
{
    /// <summary>A missing device turned up.</summary>
    /// <summary>Found. With <paramref name="backInService"/> it is also put back in service in the same save,
    /// unless it is in repair, retired or gone: those keep their state.</summary>
    public Result MarkFound(Device device, string note, bool backInService = false)
    {
        var d = GetDevice(device.Id);
        if (d.MissingSince == "") throw new RefusedException($"{d.Asset} is not marked missing.");
        using var c = new Change(this, _cn);
        MarkFoundStep(c, d, note, main: true);
        var back = backInService && !d.InService && !d.Gone && d.Condition is not ("InRepair" or "Decommissioned");
        if (back) ConditionStep(c, d, "InService", note);
        c.Commit();
        var kept = backInService && !d.InService && !back ? $" It stays {Words.Condition(d.Condition)}." : back ? " It is back in service." : "";
        return new($"FOUND {d.Asset}", $"{d.Asset} was marked missing since {Words.LocalTime(d.MissingSince)}, and is found.{kept}", "ok", c.Id);
    }

    void MarkFoundStep(Change c, Device d, string note, bool main = false)
    {
        if (_cn.Rows("SELECT id, person_id FROM missing WHERE device_id = ?1 AND ended_at IS NULL", d.Id).FirstOrDefault() is not { } row) return;
        c.Set("missing", long.Parse(row[0]), ("ended_at", c.At), ("ended_by", Operator), ("end_note", note));
        c.Log("missing.found", d, row[1] == "" ? null : long.Parse(row[1]), note, d.Asset, main);
    }

    /// <summary>Misplaced: not lost, not stolen. It stays with its student, and any scan finds it.</summary>
    public Result MarkMissing(Device device, string note = "")
    {
        var d = NeedTag(GetDevice(device.Id));
        if (d.MissingSince != "") throw new RefusedException($"{d.Asset} is already marked missing.");
        if (d.Gone) throw new RefusedException($"{d.Asset} is already marked {d.LostOrStolen}.");
        using var c = new Change(this, _cn);
        c.Insert("missing", ("device_id", d.Id), ("person_id", d.Holder?.PersonId), ("started_at", c.At), ("started_by", Operator), ("note", OneLine(note)));
        c.Log("missing.missing", d, d.Holder?.PersonId, OneLine(note), d.Asset);
        c.Commit();
        return new($"MISSING {d.Asset}", $"{d.Tagged} is marked missing.{(d.Holder == null ? "" : $" It stays with {d.Holder}.")} Scanned anywhere, it is found.", "warn", c.Id);
    }

    /// <summary>Lost or stolen. Whoever has it is checked in, and it is out of service until it is recovered.</summary>
    public Result ReportGone(Device device, bool lost, string what, string police = "")
    {
        var d = NeedTag(GetDevice(device.Id));
        what = OneLine(what); police = OneLine(police);
        var word = lost ? "lost" : "stolen";
        if (what == "") throw new RefusedException("Say what happened (where, when).");
        if (d.Gone) throw new RefusedException($"{d.Asset} is already marked {d.LostOrStolen}.");
        if (d.Holder is { Loan: true } l) throw new RefusedException($"{d.Asset} is on loan to {l}. Check the loaner in first.");
        using var c = new Change(this, _cn);
        if (d.Holder is { } h)
        {
            CheckInStep(c, d, $"reported {word}"); LoanerBack(c, d);
            ReasonStep(c, d, h, $"{(lost ? "Lost" : "Stolen")}: {what}");
        }
        MarkFoundStep(c, d, $"marked {word}");
        var note = string.Join("; ", new[] { what, police == "" ? "" : $"police report {police}", d.Holder == null ? "" : $"was with {d.Holder}" }.Where(x => x != ""));
        ConditionStep(c, d, lost ? "Lost" : "Stolen", note, log: false);
        MaintenanceStep(c, d, $"Reported {word}", note, log: false);
        if (OpenRepair(d) is { } r) c.Set("repair", r.Id, ("closed_at", c.At), ("outcome", $"Reported {word}"));
        c.Log($"condition.{word}", d, d.Holder?.PersonId, note, word, main: true);
        c.Commit();
        return new($"{word.ToUpperInvariant()} {d.Asset}", $"{d.Tagged} is marked {word}: {note}.{(d.Holder == null ? "" : $" Checked in from {d.Holder} first.")} If it is ever scanned, the station says so.", "warn", c.Id);
    }
}
