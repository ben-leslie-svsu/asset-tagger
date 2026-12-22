using System.Globalization;
using Ats.Data;

namespace Ats.Core;

/// <summary>An outside system ATS tells about devices: each has its own list (google_send, solarwinds_send).</summary>
public enum Outward { Google, SolarWinds }

/// <summary>One device an outside system is to be told about, as ATS has it now. Kind: for Google HandOut or CheckIn, for SolarWinds the status.</summary>
public sealed record SendAsk(long Id, int Asks, Device Device, string Kind, string User, int Tries);

/// <summary>A line of the record of what was sent, or would have been.</summary>
public sealed record Sent(long Id, string AskedAt, string Asset, string Serial, string State, string Kind, string Plan, string Note, int Tries);

/// <summary>A field to change: what it is now there, and what ATS sends.</summary>
public sealed record PlanField(string Name, string Was, string Now);

public static class Plans
{
    public static string Text(IEnumerable<PlanField> plan) => string.Join('\n', plan.Select(f => $"{f.Name}: {Shown(f.Was)} to {Shown(f.Now)}"));
    static string Shown(string v) => v == "" ? "(none)" : v;
}

/// <summary>
/// What a hand-out or check-in tells Google, as the current ATS does (21-Workspace.ps1, Get-GoogleSyncRows): a hand-out
/// sets the asset ID and the user (the student ID, nothing else); a check-in clears the user and fills in an asset ID
/// Google doesn't have. Only what differs is sent.
/// </summary>
public static class GooglePlan
{
    public static List<PlanField> For(string kind, string asset, string user, string googleAsset, string googleUser)
    {
        var list = new List<PlanField>();
        if (kind == "HandOut")
        {
            if (asset != "" && googleAsset.Trim() != asset) list.Add(new("annotatedAssetId", googleAsset, asset));
            if (user != "" && googleUser.Trim() != user) list.Add(new("annotatedUser", googleUser, user));
        }
        else
        {
            if (asset != "" && googleAsset.Trim() == "") list.Add(new("annotatedAssetId", googleAsset, asset));
            if (googleUser.Trim() != "") list.Add(new("annotatedUser", googleUser, ""));
        }
        return list;
    }

    public static string Text(IEnumerable<PlanField> plan) => Plans.Text(plan);

    /// <summary>Google keeps Chromebooks only: an iPad or Mac is Jamf's, a Windows PC neither.</summary>
    public static bool Keeps(string type) => type.Contains("chromebook", StringComparison.OrdinalIgnoreCase);
}

/// <summary>
/// What SolarWinds Service Desk is told, as the current ATS does (45-SolarWindsSync.ps1): the status, the site (the
/// device's school) and the Service Date (today), each time a tech handles a device. Never anything about a student.
/// </summary>
public static class SolarWindsPlan
{
    public const string ServiceDate = "Service Date";
    /// <summary>How SolarWinds shows a date, so it is sent the same way.</summary>
    public const string DateFormat = "MMM dd, yyyy";
    /// <summary>Records SolarWinds keeps as these are never changed.</summary>
    public static readonly string[] Protected = ["Duplicate", "Hold", "Replacement"];
    /// <summary>A school's SolarWinds site, where the names differ (the current ATS's defaults, Dec 2026).</summary>
    static readonly Dictionary<string, string> Sites = new(StringComparer.OrdinalIgnoreCase) { ["Molly Stark School"] = "Molly Stark Elementary", ["Woodford Elementary"] = "Woodford Hollow" };

    /// <summary>(Status, Why, Skip, StatusOnly). Status "": left as it is.</summary>
    public static (string Status, string Why, bool Skip, bool StatusOnly) Status(Device d) => d.Condition switch
    {
        "Decommissioned" => ("Disposed", "Decommissioned here.", false, false),
        "Lost" => ("Lost", "Marked lost here.", false, true),
        "Stolen" => ("Stolen", "Marked stolen here.", false, true),
        "InRepair" => ("", "In repair: SolarWinds is only told about warranty repairs shipped out.", false, false),
        "Broken" => ("", "Broken: the status is left as it is.", false, false),
        "NotCollected" => ("", "Not collected yet: SolarWinds is not told.", true, false),
        _ when d.Holder is { Loan: false } => ("Operational", "Handed out.", false, false),
        _ when d.Loaner => d.Holder != null ? ("Operational", "A loaner, out on loan.", false, false) : ("Spare", "A loaner, in the pool.", false, false),
        _ when d.Cart != "" => ("Operational", "In a cart.", false, false),
        _ => ("Spare", "Available here (a spare).", false, false),
    };

    public static string Site(string school) => school.Trim() == "" ? "" : Sites.GetValueOrDefault(school.Trim(), school.Trim());

    public static DateOnly? Date(string text) => DateOnly.TryParseExact(text.Trim(), [DateFormat, "MMM d, yyyy", "yyyy-MM-dd"], CultureInfo.InvariantCulture, DateTimeStyles.None, out var d) ? d : null;

    /// <summary>What differs: the status, the site and the Service Date. Lost or stolen: the status only.</summary>
    public static List<PlanField> For(Device d, DateOnly today, string swStatus, string swSite, string swDate)
    {
        var (status, _, skip, statusOnly) = Status(d);
        var list = new List<PlanField>();
        if (skip) return list;
        if (status != "" && swStatus != status) list.Add(new("status", swStatus, status));
        if (statusOnly) return list;
        if (Site(d.Building) is { Length: > 0 } site && swSite != site) list.Add(new("site", swSite, site));
        if (Date(swDate) != today) list.Add(new(ServiceDate, swDate, today.ToString(DateFormat, CultureInfo.InvariantCulture)));
        return list;
    }
}

public sealed partial class Station
{
    static string Table(Outward to) => to == Outward.Google ? "google_send" : "solarwinds_send";

    /// <summary>The devices waiting to be told about, oldest first; one tried lately waits its turn.</summary>
    public List<SendAsk> Waiting(Outward to, TimeSpan retryAfter, int max = 20)
    {
        var before = Now.Add(-retryAfter).UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ssZ", CultureInfo.InvariantCulture);
        var list = new List<SendAsk>();
        foreach (var r in _cn.Rows($"SELECT id, device_id, tries, asks FROM {Table(to)} WHERE state = 'waiting' AND (tried_at IS NULL OR tried_at < ?1) ORDER BY id LIMIT ?2", before, max))
        {
            var id = long.Parse(r[0], CultureInfo.InvariantCulture);
            Device d;
            try { d = GetDevice(long.Parse(r[1], CultureInfo.InvariantCulture)); }
            catch (RefusedException) { _cn.Run($"UPDATE {Table(to)} SET state = 'skipped', note = 'The device isn''t in the records any more.', tried_at = ?2 WHERE id = ?1", id, SendStamp()); continue; }
            // A loaner's Google user isn't set (the current ATS gives loaners none): it is told as checked in.
            var user = to == Outward.Google && d.Holder is { Loan: false } h ? h.PersonKey : "";
            var kind = to == Outward.Google ? (user == "" ? "CheckIn" : "HandOut") : SolarWindsPlan.Status(d).Status;
            list.Add(new(id, int.Parse(r[3], CultureInfo.InvariantCulture), d, kind, user, int.Parse(r[2], CultureInfo.InvariantCulture)));
        }
        return list;
    }

    /// <summary>Settled: sent, matched already, locked (would have been sent) or skipped. Not if it changed again meanwhile: then it is looked at again.</summary>
    public void Settle(Outward to, SendAsk a, string state, string plan, string note) =>
        _cn.Run($"UPDATE {Table(to)} SET state = ?3, kind = ?4, plan = ?5, note = ?6, tries = tries + 1, tried_at = ?7 WHERE id = ?1 AND asks = ?2 AND state = 'waiting'", a.Id, a.Asks, state, a.Kind, plan, note, SendStamp());

    /// <summary>Not settled: tried again later.</summary>
    public void Retry(Outward to, SendAsk a, string note) =>
        _cn.Run($"UPDATE {Table(to)} SET kind = ?3, note = ?4, tries = tries + 1, tried_at = ?5 WHERE id = ?1 AND asks = ?2 AND state = 'waiting'", a.Id, a.Asks, a.Kind, note, SendStamp());

    public List<Sent> Sends(Outward to, int max = 200) => [.. _cn.Rows(
        $"SELECT g.id, g.asked_at, COALESCE(t.asset_id, ''), d.serial, g.state, g.kind, g.plan, g.note, g.tries FROM {Table(to)} g JOIN device d ON d.id = g.device_id " +
        "LEFT JOIN tag t ON t.device_id = d.id AND t.ended_at IS NULL ORDER BY g.id DESC LIMIT ?1", max)
        .Select(r => new Sent(long.Parse(r[0], CultureInfo.InvariantCulture), r[1], r[2], r[3], r[4], r[5], r[6], r[7], int.Parse(r[8], CultureInfo.InvariantCulture)))];

    /// <summary>Today, here: the Service Date.</summary>
    public DateOnly Today => DateOnly.FromDateTime(TimeZoneInfo.ConvertTime(Now, TimeZoneInfo.Local).DateTime);

    string SendStamp() => Now.UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ssZ", CultureInfo.InvariantCulture);
}
