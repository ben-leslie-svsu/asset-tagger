using System.Globalization;
using Ats.Data;

namespace Ats.Core;

/// <summary>Repairs, maintenance, and what keeps coming back broken (31-Repairs.ps1, 24-Audit.ps1, 37-RepeatRepairs.ps1).</summary>
public sealed partial class Station
{
    public static readonly string[] RepairProblems = ["Cracked screen", "Will not power on", "Will not charge", "Keyboard or trackpad", "Hinge or case damage", "Water damage"];

    // ------------------------------------------------------------ finding them

    const string RepairSql = """
        SELECT r.id, r.device_id, coalesce(t.asset_id, (SELECT x.asset_id FROM tag x WHERE x.device_id = r.device_id ORDER BY x.started_at DESC LIMIT 1)), d.serial, r.person_id, p.external_id, p.name,
          r.problem, r.ticket, r.loaner_device_id, coalesce(lt.asset_id, ld.serial),
          r.loaner_back = 0 AND EXISTS (SELECT 1 FROM checkout c WHERE c.device_id = r.loaner_device_id AND c.person_id = r.person_id AND c.ended_at IS NULL),
          r.warranty, r.opened_at, r.opened_by, r.ready_at, r.closed_at, r.outcome, b.name
        FROM repair r JOIN device d ON d.id = r.device_id
        LEFT JOIN tag t ON t.device_id = d.id AND t.ended_at IS NULL
        LEFT JOIN building b ON b.id = d.building_id
        LEFT JOIN person p ON p.id = r.person_id
        LEFT JOIN device ld ON ld.id = r.loaner_device_id
        LEFT JOIN tag lt ON lt.device_id = ld.id AND lt.ended_at IS NULL

        """;

    List<Repair> ReadRepairs(string where, params object?[] args) => [.. _cn.Rows(RepairSql + where, args).Select(r => new Repair(
        long.Parse(r[0]), long.Parse(r[1]), r[2], r[3], r[4] == "" ? null : long.Parse(r[4]), r[5], r[6], r[7], r[8], r[9] == "" ? null : long.Parse(r[9]), r[10], r[11] == "1", r[12] == "1", r[13], r[14], r[15], r[16], r[17], r[18]))];

    /// <summary>The open repairs and, when asked, the ones finished in the last year; the oldest first.</summary>
    public List<Repair> Repairs(bool finished = false) => finished
        ? ReadRepairs("WHERE r.closed_at IS NULL OR r.closed_at >= ?1 ORDER BY r.closed_at IS NOT NULL, r.opened_at", Now.UtcDateTime.AddDays(-365).ToString("yyyy-MM-ddTHH:mm:ssZ", CultureInfo.InvariantCulture))
        : ReadRepairs("WHERE r.closed_at IS NULL ORDER BY r.opened_at");

    /// <summary>Marked In repair with no repair on record: they are listed too, so none is forgotten.</summary>
    public List<Device> InRepairWithoutRecord() => ReadDevices("WHERE t.id IS NOT NULL AND d.condition = 'InRepair' AND NOT EXISTS (SELECT 1 FROM repair r WHERE r.device_id = d.id AND r.closed_at IS NULL) ORDER BY t.asset_id");

    public Repair? OpenRepair(Device d) => d.RepairId is { } id ? ReadRepairs("WHERE r.id = ?1", id).FirstOrDefault() : null;

    /// <summary>The open repair this device was lent for, while it is still out.</summary>
    public Repair? RepairOfLoaner(Device d) => ReadRepairs("WHERE r.loaner_device_id = ?1 AND r.closed_at IS NULL AND r.loaner_back = 0 ORDER BY r.id DESC LIMIT 1", d.Id).FirstOrDefault();

    /// <summary>A few devices free to lend during a repair.</summary>
    public IReadOnlyList<string> Spares(int max = 5) => [.. ReadDevices("""
        WHERE t.id IS NOT NULL AND c.id IS NULL AND d.condition = 'InService' AND d.returned = 1 AND d.flag_note IS NULL AND d.is_loaner = 0 AND m.id IS NULL AND cs.device_id IS NULL
        """ + HereSql() + $" ORDER BY t.asset_id LIMIT {max}").Select(d => d.Asset)];

    /// <summary>For the tabs: devices in repair, and loans that are late.</summary>
    public (long Repairs, long Late) Waiting() => ((long)_cn.Scalar("SELECT count(*) FROM device d WHERE d.condition = 'InRepair' AND EXISTS (SELECT 1 FROM tag t WHERE t.device_id = d.id AND t.ended_at IS NULL)" + HereSql())!,
        (long)_cn.Scalar("SELECT count(*) FROM checkout c JOIN device d ON d.id = c.device_id WHERE c.ended_at IS NULL AND c.kind = 'loan' AND c.due_at < ?1" + HereSql(), Now.UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ssZ", CultureInfo.InvariantCulture))!);

    // ------------------------------------------------------------ a repair, from start to finish

    /// <summary>A helpdesk ticket number: digits, or nothing.</summary>
    static string Ticket(string text)
    {
        var t = string.Concat(text.Trim().TrimStart('#').Where(c => !char.IsWhiteSpace(c)));
        return t.Length <= 12 && t.All(char.IsAsciiDigit) ? t : throw new RefusedException($"A ticket number is digits only (up to 12): '{text.Trim()}'.");
    }

    static string OneLine(string text) => string.Join(' ', text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));

    Repair OpenRepairNow(long id) => ReadRepairs("WHERE r.id = ?1", id) is [{ Open: true } r] ? r : throw new RefusedException("That repair is finished.");

    /// <summary>
    /// Sends a device for repair. Whoever has it is checked in, and stays on the repair as the one it goes back to;
    /// owner is for a device checked in just before. With a loaner, they get that meanwhile, in the same save.
    /// </summary>
    public Result StartRepair(Device device, string problem, string ticket = "", bool warranty = false, long? owner = null, string loaner = "")
    {
        var d = NeedTag(GetDevice(device.Id));
        problem = OneLine(problem); ticket = Ticket(ticket);
        if (problem == "") throw new RefusedException("Say what is wrong with it.");
        if (Office && (Words.Clean(loaner) != "" || ticket != "" || warranty)) throw new RefusedException(ItDoesThat);
        owner = d.Holder?.PersonId ?? owner;

        using var c = new Change(this, _cn);
        var id = RepairStep(c, d, problem, ticket, warranty, owner, main: true);
        var r = OpenRepairNow(id);
        var lent = Words.Clean(loaner) == "" ? "" : " " + RepairLoanerStep(c, r, loaner);
        c.Commit();
        return new($"IN REPAIR {d.Asset}", $"{(d.Holder == null ? "" : $"Checked in from {d.Holder}. ")}{d.Tagged} is in repair: {problem}.{(ticket == "" ? "" : $" Ticket #{ticket}.")}{(warranty ? " Warranty repair, shipped out." : "")}{(owner == null ? "" : $" It is {r.Who}'s.")}{RepeatText(d.Id, owner)}{lent}", "ok", c.Id);
    }

    /// <summary>Loaner: one that is being lent for it in the same save.</summary>
    long RepairStep(Change c, Device d, string problem, string ticket, bool warranty, long? owner, long? loaner = null, bool main = false)
    {
        if (d.RepairId != null) throw new RefusedException($"{d.Asset} is already in repair.");
        if (d.Condition == "Decommissioned") throw new RefusedException($"{d.Asset} is decommissioned.");
        if (d.Gone) throw new RefusedException($"{d.Asset} was reported {d.LostOrStolen}. Mark it recovered first.");
        if (d.Holder is { Loan: true } l) throw new RefusedException($"{d.Asset} is on loan to {l}. Check the loaner in first.");
        if (RepairOfLoaner(d) is { } mine) throw new RefusedException($"{d.Asset} is out as the loaner for {mine.Asset}'s repair. Check it in first.");
        if (d.Holder is { } h)
        {
            CheckInStep(c, d, $"sent for repair: {problem}");
            ReasonStep(c, d, h, $"Sent for repair: {problem}");
        }
        if (d.Condition != "InRepair") ConditionStep(c, d, "InRepair", problem, log: false);
        var id = c.Insert("repair", ("key", c.NewKey()), ("device_id", d.Id), ("person_id", owner), ("problem", problem), ("ticket", ticket), ("loaner_device_id", loaner), ("warranty", warranty ? 1 : 0), ("opened_at", c.At), ("opened_by", Operator));
        InHand(c, d);
        MaintenanceStep(c, d, "Sent for repair", problem, ticket, log: false);
        c.Log("repair.opened", d, owner, $"{problem}{(ticket == "" ? "" : $" (ticket #{ticket})")}{(warranty ? ", warranty" : "")}", main: main);
        return id;
    }

    /// <summary>A loaner for whoever is waiting for this repair. It is theirs until the repaired one comes back.</summary>
    public Result RepairLoaner(long repairId, string loaner)
    {
        var r = OpenRepairNow(repairId);
        using var c = new Change(this, _cn);
        var said = RepairLoanerStep(c, r, loaner);
        c.Commit();
        return new($"LOANER {OpenRepairNow(repairId).Loaner}", said, "ok", c.Id);
    }

    string RepairLoanerStep(Change c, Repair r, string text)
    {
        if (r.PersonId == null) throw new RefusedException($"No student is on the repair of {r.Asset}, so there's no one to lend to.");
        if (r.LoanerOut) throw new RefusedException($"{r.Who} already has {r.Loaner} as a loaner.");
        var p = FindPerson(r.PersonKey) ?? throw new RefusedException($"{r.Who} is no longer on the list.");
        NeedHere(p);
        var found = Find(text);
        if (found.Device is not { } d) throw new RefusedException(found.UnusedAsset != "" ? $"{found.UnusedAsset} is not on any device yet." : $"'{Words.Clean(text)}' is not a tagged device. Scan the loaner's asset tag.");
        if (d.Id == r.DeviceId) throw new RefusedException($"{d.Asset} is the device in repair. Scan another one as the loaner.");
        if (!p.Staff && DevicesOf(p) is { Count: > 0 } owned) throw new RefusedException($"{p} already has {Names(owned)}. Check it in first.");
        if (d.Holder is { } h) throw new RefusedException($"{d.Asset} is {(h.Loan ? "on loan to" : "with")} {h}. Pick another loaner.");
        if (d.Held) throw new RefusedException(HeldText(d));
        if (!d.InService) throw new RefusedException(OutOfServiceText(d));
        HandOutStep(c, p, d, $"loaner while {r.Asset} is in repair");
        c.Set("repair", r.Id, ("loaner_device_id", d.Id), ("loaner_back", 0));
        c.Log("repair.loaner", GetDevice(r.DeviceId), p.Id, "", d.Asset);
        return $"{d.Tagged} is handed out to {p}. It is a loaner while {r.Asset} is in repair.";
    }

    /// <summary>
    /// The front office started this repair by mistake: it isn't an official ticket, so the office can take it back
    /// (PLANS.md), as long as IT hasn't done anything with it since. It is the repair's own undo.
    /// </summary>
    public Result CancelRepair(long repairId)
    {
        var r = OpenRepairNow(repairId);
        if (r.State == "Ready") throw new RefusedException($"IT has repaired {r.Asset} already, so the repair can't be cancelled.");
        // Moved to another serial since (Reassign): taking it back would put the old serial in repair again. It is finished instead.
        if (Opened(r) == null && _cn.Scalar("SELECT 1 FROM event WHERE action = 'tag.assigned' AND device_id = ?1 AND at >= ?2", r.DeviceId, r.Opened) != null)
            throw new RefusedException($"{r.Asset} was moved to another serial after the repair started, so it can't be cancelled. Finish the repair instead.");
        var opened = Opened(r) ?? throw new RefusedException($"The repair of {r.Asset} wasn't started here, so it can't be cancelled here.");
        if (Office && !opened.Station.Equals(Name, StringComparison.OrdinalIgnoreCase)) throw new RefusedException($"IT started the repair of {r.Asset}, so only IT can close it.");
        var u = Undo(opened.Id, "repair cancelled: started by mistake");
        return new($"REPAIR CANCELLED {r.Asset}", u.Sub, "ok", u.Undo);
    }

    /// <summary>The save that started this repair (its main line may be the loan made with it), and the station that made it.</summary>
    (string Id, string Station)? Opened(Repair r) => _cn.Rows("SELECT coalesce(json_extract(data, '$.action'), id), station FROM event WHERE action = 'repair.opened' AND device_id = ?1 AND at >= ?2 ORDER BY seq DESC LIMIT 1", r.DeviceId, r.Opened)
        .Select(x => ((string, string)?)(x[0], x[1])).FirstOrDefault();

    /// <summary>Started at this station: the front office may cancel only what it started itself.</summary>
    public bool StartedHere(Repair r) => Opened(r) is { } o && o.Station.Equals(Name, StringComparison.OrdinalIgnoreCase);

    public Result SetRepairTicket(long repairId, string ticket)
    {
        var r = OpenRepairNow(repairId); ticket = Ticket(ticket);
        if (ticket == r.Ticket) throw new RefusedException(ticket == "" ? "It has no ticket number." : $"Its ticket is #{ticket} already.");
        using var c = new Change(this, _cn);
        c.Set("repair", r.Id, ("ticket", ticket));
        c.Log("repair.ticket", GetDevice(r.DeviceId), r.PersonId, ticket == "" ? "cleared" : $"#{ticket}");
        c.Commit();
        return new($"REPAIR {r.Asset}", ticket == "" ? "Ticket cleared." : $"Ticket #{ticket} saved.", "ok", c.Id);
    }

    /// <summary>
    /// It came back. Next: back (to its student now, swapping their loaner), hold (kept for them), spare, or dead
    /// (it can't be repaired, and is marked broken; decommissioning is a separate step; a loaner stays with the student).
    /// </summary>
    /// <summary>The outcome of an open repair that can't be repaired, waiting for its student's new device.</summary>
    public const string NeedsNewDevice = "Needs a new device";

    public Result FinishRepair(long repairId, string next, string note = "")
    {
        var r = OpenRepairNow(repairId); note = OneLine(note);
        var d = GetDevice(r.DeviceId);
        if (next is not ("back" or "hold" or "spare" or "dead")) throw new RefusedException("Pick what happens to it now.");
        if (r.Outcome == NeedsNewDevice) throw new RefusedException($"{r.Asset} can't be repaired. Its repair closes when {r.Who} is given a new device.");
        // Only a tech closes a repair (PLANS.md): once IT marks it Ready for pickup, the front office can give it back.
        if (Office && !(next == "back" && r.State == "Ready")) throw new RefusedException($"Only IT closes a repair. When IT marks {r.Asset} Ready for pickup, the front office can give it back.");
        // The front office takes the loaner back by scanning it, so nothing is checked in that isn't in their hands.
        if (Office && r.LoanerOut) throw new RefusedException($"Take loaner {r.Loaner} back first: scan it. Then give {r.Asset} back.");
        if (next is "back" or "hold" && r.PersonId == null) throw new RefusedException($"No student is on the repair of {r.Asset}. Make it a spare instead.");
        if (next == "hold" && r.State == "Ready") throw new RefusedException($"{r.Asset} is already kept for {r.Who}.");
        if (d.Holder != null) throw new RefusedException($"{r.Asset} is with {d.Holder} now. Check it in first.");
        var back = note == "" ? "Back from repair" : $"Back from repair: {note}";

        using var c = new Change(this, _cn);
        if (r.State != "Ready") MaintenanceStep(c, d, "Back from repair", next == "dead" ? (note == "" ? "Can't be repaired" : $"Can't be repaired: {note}") : note, log: false);
        void Close(string outcome) { c.Set("repair", r.Id, ("closed_at", c.At), ("outcome", outcome)); c.Log("repair.closed", d, r.PersonId, note, outcome.ToLowerInvariant(), main: true); }
        void Spare() { if (!d.InService) ConditionStep(c, d, "InService", back, log: false); c.Set("device", d.Id, ("returned", 1)); }

        if (next == "back")
        {
            var p = FindPerson(r.PersonKey) ?? throw new RefusedException($"{r.Who} is no longer on the list. Make it a spare instead.");
            if (!p.Staff && DevicesOf(p).Where(x => !(r.LoanerOut && x.Id == r.LoanerId)).ToList() is { Count: > 0 } other) throw new RefusedException($"{p} has {Names(other)}. Check it in first.");
            var text = "";
            if (r.LoanerOut)
            {
                var l = GetDevice(r.LoanerId!.Value);
                if (l.Holder!.Loan) { EndCheckout(c, l.Holder, "returned", $"{r.Asset} back from repair"); c.Log("loan.back", l, p.Id, $"{r.Asset} back from repair", l.Asset); }
                else { CheckInStep(c, l, $"loaner returned: {r.Asset} back from repair"); ReasonStep(c, l, l.Holder, "Loaner returned"); }
                c.Set("repair", r.Id, ("loaner_back", 1));
                text = $"Loaner {l.Asset} checked in. ";
            }
            Spare();
            Close(r.LoanerOut ? "Swapped back" : "Back to student");
            HandOutStep(c, p, d, "back from repair");
            c.Commit();
            return new($"BACK TO STUDENT {r.Asset}", $"{text}{d.Tagged} is handed out to {p}.", "ok", c.Id);
        }
        if (next == "hold")
        {
            c.Set("repair", r.Id, ("ready_at", c.At));
            c.Log("repair.ready", d, r.PersonId, note, main: true);
            c.Commit();
            return new($"READY FOR PICKUP {r.Asset}", $"{r.Asset} is repaired and kept for {r.Who}.{(r.LoanerOut ? $" When they bring {r.Loaner} back, check it in: Swap back is on the banner." : " Give it back, on its panel, hands it to them.")}", "ok", c.Id);
        }
        if (next == "dead")
        {
            // With a loaner out: the student keeps it until they are given a new device. Then the repair closes and the loaner is due.
            if (r.LoanerOut && r.PersonId != null)
            {
                if (d.Condition != "Broken") ConditionStep(c, d, "Broken", note == "" ? "Can't be repaired" : $"Can't be repaired: {note}", log: false);
                c.Set("repair", r.Id, ("outcome", NeedsNewDevice));
                c.Log("repair.dead", d, r.PersonId, note, main: true);
                c.Commit();
                return new($"REPAIR {r.Asset}", $"{r.Asset} can't be repaired and is marked broken. {r.Who} keeps loaner {r.Loaner} until they are given a new device: then this repair closes, and the loaner is due back.", "warn", c.Id);
            }
            if (d.Condition != "Broken") ConditionStep(c, d, "Broken", note == "" ? "Can't be repaired" : $"Can't be repaired: {note}", log: false);
            Close("Can't be repaired");
            c.Commit();
            return new($"REPAIR {r.Asset}", $"{r.Asset} can't be repaired and is marked broken. Decommission it on its own when you retire it.{(r.LoanerOut ? $" {r.Who} keeps {r.Loaner} as their device." : "")}", "warn", c.Id);
        }
        Spare();
        Close("Repaired");
        c.Commit();
        return new($"REPAIR {r.Asset}", $"{r.Asset} is repaired and a spare again, ready to hand out.{(r.LoanerOut ? $" {r.Who} still has loaner {r.Loaner}." : "")}", "ok", c.Id);
    }

    // ------------------------------------------------------------ maintenance

    void MaintenanceStep(Change c, Device d, string type, string note, string ticket = "", bool log = false)
    {
        c.Insert("maintenance", ("device_id", d.Id), ("asset_text", d.Asset), ("serial_text", d.Serial), ("type", type), ("at", c.At), ("operator", Operator), ("note", OneLine(note)), ("ticket", ticket));
        if (log) c.Log("maintenance", d, null, $"{OneLine(note)}{(ticket == "" ? "" : $" (ticket #{ticket})")}".Trim(), type);
    }

    public Result LogMaintenance(Device device, string type, string note = "", string ticket = "")
    {
        var d = NeedTag(GetDevice(device.Id));
        type = Settings.MaintenanceTypes.FirstOrDefault(t => t.Equals(type.Trim(), StringComparison.OrdinalIgnoreCase)) ?? throw new RefusedException("Pick what was done.");
        ticket = Ticket(ticket);
        using var c = new Change(this, _cn);
        MaintenanceStep(c, d, type, note, ticket, log: true);
        c.Commit();
        return new("MAINTENANCE LOGGED", $"{type} logged for {d.Tagged}{(ticket == "" ? "" : $" (ticket #{ticket})")}.", "ok", c.Id);
    }

    public Result SetMaintenanceTicket(long id, string ticket)
    {
        ticket = Ticket(ticket);
        var m = _cn.Rows("SELECT device_id, type, ticket FROM maintenance WHERE id = ?1", id).FirstOrDefault() ?? throw new RefusedException("That entry is not in the records.");
        if (m[2] == ticket) throw new RefusedException(ticket == "" ? "It has no ticket number." : $"Its ticket is #{ticket} already.");
        var d = GetDevice(long.Parse(m[0]));
        using var c = new Change(this, _cn);
        c.Set("maintenance", id, ("ticket", ticket));
        c.Log("maintenance-ticket", d, null, $"{m[1]}: {(ticket == "" ? "cleared" : $"#{ticket}")}");
        c.Commit();
        return new("TICKET SAVED", $"{m[1]} on {d.Asset}: {(ticket == "" ? "ticket cleared" : $"ticket #{ticket}")}.", "ok", c.Id);
    }

    public List<MaintenanceEntry> Maintenance(long deviceId) => [.. _cn.Rows("SELECT id, at, type, operator, note, ticket FROM maintenance WHERE device_id = ?1 AND type <> 'Audited' ORDER BY at DESC, id DESC", deviceId)
        .Select(r => new MaintenanceEntry(long.Parse(r[0]), r[1], r[2], r[3], r[4], r[5]))];

    /// <summary>A check-in reason that sounds like a repair.</summary>
    public bool SoundsBroken(string reason) => reason.StartsWith("Sent for repair", StringComparison.OrdinalIgnoreCase) || Settings.MaintenanceReasonWords.Any(w => reason.Contains(w, StringComparison.OrdinalIgnoreCase));

    // ------------------------------------------------------------ again and again

    DateTime SchoolYearStart()
    {
        var now = Now.LocalDateTime; var m = Settings.SchoolYearStartMonth;
        return DateTime.SpecifyKind(new DateTime(now.Month >= m ? now.Year : now.Year - 1, m, 1), DateTimeKind.Local);
    }

    /// <summary>
    /// How many days this school year a device, or a student's devices, came in for repair or damaged. A damaged
    /// check-in and a repair of one device on one day count once.
    /// </summary>
    int TimesBroken(string column, long id)
    {
        var from = Utc(SchoolYearStart());
        return _cn.Rows($"SELECT device_id, opened_at, 'Sent for repair' FROM repair WHERE {column} = ?1 AND opened_at >= ?2 UNION ALL SELECT device_id, ended_at, return_reason FROM checkout WHERE {column} = ?1 AND ended_at >= ?2 AND return_reason IS NOT NULL", id, from)
            .Where(r => SoundsBroken(r[2])).Select(r => (r[0], Words.Parse(r[1])?.LocalDateTime.Date)).Distinct().Count();
    }

    /// <summary>" REPEAT REPAIRS: ..." when a device or a student is at the limit, or "".</summary>
    string RepeatText(long deviceId, long? personId)
    {
        var said = "";
        if (TimesBroken("device_id", deviceId) is var n && n >= Settings.RepeatRepairCount) said = $" REPEAT REPAIRS: {GetDevice(deviceId).Asset} has been in for repair or damage {n} times this school year.";
        if (personId is { } p && TimesBroken("person_id", p) is var k && k >= Settings.RepeatRepairCount) said += $" This student has brought devices back damaged or for repair {k} times this school year.";
        return said;
    }
}
