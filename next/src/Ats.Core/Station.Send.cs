using System.Globalization;
using System.Text.RegularExpressions;
using Ats.Data;

namespace Ats.Core;

/// <summary>An outside system ATS tells about devices: each has its own list (google_send, solarwinds_send, jamf_send).</summary>
public enum Outward { Google, SolarWinds, Jamf }

/// <summary>One device an outside system is to be told about, as ATS has it now. Kind: for Google HandOut or CheckIn, for SolarWinds the status, for Jamf HandOut, CheckIn or Cart.</summary>
public sealed record SendAsk(long Id, int Asks, Device Device, string Kind, string User, int Tries, JamfFacts? Jamf = null);

/// <summary>What else ATS has that Jamf is told: the school's Jamf building, the cart slot (null: in a cart, slot not known; "": in no cart), the Batch / PO text from tagging.</summary>
public sealed record JamfFacts(string Building, string? Room, string Po, bool MovesToSchool);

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
        "NotCollected" => ("", "Not returned yet: SolarWinds is not told.", true, false),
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

/// <summary>
/// What a hand-out, check-in or cart move tells Jamf about an iPad or Mac, as the current ATS does (26-Jamf.ps1,
/// Get-JamfUpdatePlan). Asset tag: ATS's, only when Jamf has none. Username: the student ID (nothing else about them),
/// or cleared. Building: the school, only one Jamf has, and on a check-in only with CheckInMovesToSchool. Room: the cart
/// slot ("Cart A #12"); a slot label left from a cart is cleared. PO number: the Batch / PO text from tagging, when Jamf
/// has none. Only what differs is sent; nothing in Jamf is ever copied back into ATS.
/// </summary>
public static partial class JamfPlan
{
    public sealed record Theirs(string Asset, string User, string Building, string Room, string Po);
    public const string AssetTag = "asset tag", Username = "username", Building = "building", Room = "room", Po = "PO number";

    /// <summary>Where Jamf keeps it: "mobiledevices" (iPad, iPhone), "computers" (Mac), "" (not Jamf's).</summary>
    public static string Kind(string type)
    {
        var t = type.ToLowerInvariant();
        return t.Contains("ipad") || t.Contains("iphone") ? "mobiledevices" : t.Contains("mac") && !t.Contains("chromebook") ? "computers" : "";
    }

    /// <summary>The tag's note is a Batch / PO when it isn't one of ATS's own notes.</summary>
    public static string PoFrom(string note)
    {
        var n = note.Trim();
        return n == "" || n.StartsWith("imported", StringComparison.OrdinalIgnoreCase) || n.Contains("[import", StringComparison.OrdinalIgnoreCase)
            || n.StartsWith("reassigned from", StringComparison.OrdinalIgnoreCase) || n.StartsWith("old list:", StringComparison.OrdinalIgnoreCase)
            || n.StartsWith("added by hand", StringComparison.OrdinalIgnoreCase) ? "" : n;
    }

    [GeneratedRegex(@" #\d+$")] private static partial Regex SlotLabel();

    /// <summary>How Jamf has an iPad or Mac, for the audit's flags. Ade, FileVault: null when Jamf didn't say (iPads: always).</summary>
    public sealed record Health(bool Mac, bool Managed, bool Supervised, bool? Ade, bool? FileVault, bool LostMode, string Asset, DateTimeOffset? LastSeen, bool CheckIn);

    /// <summary>The current ATS audits' Jamf age limit (AuditStaleDays).</summary>
    public const int StaleDays = 30;

    /// <summary>What doesn't add up for one iPad or Mac (Get-JamfAuditFlags). Asset: ATS's ("" not tagged).</summary>
    public static List<string> Flags(Health h, string asset, string condition, DateTimeOffset now)
    {
        var f = new List<string>();
        if (!h.Managed) f.Add("Not managed in Jamf.");
        else if (!h.Mac && !h.Supervised) f.Add("Not supervised.");
        if (h.Mac && h.Ade == false) f.Add("Not enrolled through Automated Device Enrollment.");
        if (h.Mac && h.FileVault == false) f.Add("FileVault is off.");
        if (h.LostMode) f.Add("Lost Mode is on.");
        if (condition == "Decommissioned" && h.Managed) f.Add("Decommissioned here, still managed in Jamf.");
        if (asset != "" && h.Asset.Trim() != "" && !h.Asset.Trim().Equals(asset, StringComparison.OrdinalIgnoreCase)) f.Add($"Jamf has asset tag {h.Asset.Trim()}.");
        if (asset != "" && h.Asset.Trim() == "") f.Add("No asset tag in Jamf.");
        if (h.LastSeen is { } seen && (now - seen).TotalDays is var days && days >= StaleDays) f.Add($"No Jamf {(h.CheckIn ? "check-in" : "update")} for {(int)days} days.");
        return f;
    }

    /// <summary>What to send, and why something was left. buildings: Jamf's building names, null when they couldn't be read.</summary>
    public static (List<PlanField> Plan, List<string> Notes) For(string kind, string asset, string user, JamfFacts ours, Theirs j, IReadOnlyCollection<string>? buildings)
    {
        var plan = new List<PlanField>(); var notes = new List<string>();
        var (jAsset, jUser, jBuilding, jRoom) = (j.Asset.Trim(), j.User.Trim(), j.Building.Trim(), j.Room.Trim());
        if (asset != "" && jAsset == "") plan.Add(new(AssetTag, "", asset));
        else if (asset != "" && !jAsset.Equals(asset, StringComparison.OrdinalIgnoreCase)) notes.Add($"Jamf has a different asset tag ({jAsset}): left as it is.");
        if (jUser != user) plan.Add(new(Username, jUser, user));
        if ((kind != "CheckIn" || ours.MovesToSchool) && ours.Building.Trim() is { Length: > 0 } school)
        {
            var match = buildings?.FirstOrDefault(b => b.Trim().Equals(school, StringComparison.OrdinalIgnoreCase))?.Trim();
            if (buildings == null) notes.Add("Jamf's buildings couldn't be read: the building wasn't sent.");
            else if (match == null) notes.Add($"Jamf has no building named {school}: the building wasn't sent.");
            else if (!jBuilding.Equals(match, StringComparison.OrdinalIgnoreCase)) plan.Add(new(Building, jBuilding, match));
        }
        if (ours.Room is { Length: > 0 } slot) { if (jRoom != slot) plan.Add(new(Room, jRoom, slot)); }
        else if (ours.Room == "" && SlotLabel().IsMatch(jRoom)) plan.Add(new(Room, jRoom, ""));
        if (ours.Po != "" && j.Po.Trim() == "") plan.Add(new(Po, "", ours.Po));
        return (plan, notes);
    }
}

public sealed partial class Station
{
    static string Table(Outward to) => to switch { Outward.Google => "google_send", Outward.SolarWinds => "solarwinds_send", _ => "jamf_send" };

    /// <summary>The Jamf building (the school's own Jamf name when set), the cart slot and the Batch / PO text.</summary>
    JamfFacts JamfFactsFor(Device d)
    {
        var building = Convert.ToString(_cn.Scalar("SELECT COALESCE(NULLIF(TRIM(b.jamf_building), ''), b.name, '') FROM device d LEFT JOIN building b ON b.id = d.building_id WHERE d.id = ?1", d.Id), CultureInfo.InvariantCulture) ?? "";
        var cart = _cn.Rows("SELECT c.name, COALESCE(s.slot, '') FROM cart_slot s JOIN cart c ON c.id = s.cart_id WHERE s.device_id = ?1", d.Id).FirstOrDefault();
        string? room = cart == null ? "" : cart[1] == "" ? null : $"{cart[0]} #{cart[1]}";
        var note = Convert.ToString(_cn.Scalar("SELECT note FROM tag WHERE device_id = ?1 AND ended_at IS NULL", d.Id), CultureInfo.InvariantCulture) ?? "";
        return new(building, room, JamfPlan.PoFrom(note), Settings.CheckInMovesToSchool);
    }

    /// <summary>
    /// The user Google and Jamf are given for a device: the student ID of whoever has it as their own. None for a loaner
    /// (the front office's, or IT's for a repair), and none for a holder the old records had no ID for.
    /// </summary>
    public string OutsideUser(Device d) => d.Holder is { Loan: false } h && h.PersonKey != Holder.NoId && RepairOfLoaner(d) == null ? h.PersonKey : "";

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
            // Jamf: the same, and a device in a cart is told as a cart move (its building and slot).
            // A holder the old records had no ID for ("no ID") has no user to send: it is told as checked in.
            var user = to != Outward.SolarWinds ? OutsideUser(d) : "";
            var kind = to == Outward.SolarWinds ? SolarWindsPlan.Status(d).Status : user != "" ? "HandOut" : to == Outward.Jamf && d.Cart != "" ? "Cart" : "CheckIn";
            list.Add(new(id, int.Parse(r[3], CultureInfo.InvariantCulture), d, kind, user, int.Parse(r[2], CultureInfo.InvariantCulture), to == Outward.Jamf ? JamfFactsFor(d) : null));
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

    /// <summary>Whether a tech may change Jamf by hand from here (not a front office, and signed in when sign-in is needed).</summary>
    public void MayChangeJamf()
    {
        if (Office) throw new RefusedException("A front office doesn't change Jamf.");
        if (NeedsSignIn) throw new RefusedException(SignInFirst);
    }

    /// <summary>Whether a tech may sign ATS-Next in to Google, Jamf or SolarWinds here (Connections): a tech desk, signed in.</summary>
    public void MayConnect()
    {
        if (Office) throw new RefusedException("A front office has no sign-ins to Google, Jamf or SolarWinds.");
        if (NeedsSignIn) throw new RefusedException(SignInFirst);
    }

    /// <summary>A change made in Jamf by hand (a group), or what it would have been while locked: kept in the Jamf list.</summary>
    public void JamfDone(Device d, string kind, string state, string plan, string note)
    {
        var at = SendStamp();
        _cn.Run("INSERT INTO jamf_send(device_id, asked_at, state, kind, plan, note, tries, tried_at) VALUES(?1, ?2, ?3, ?4, ?5, ?6, 1, ?2)", d.Id, at, state, kind, plan, Operator == "" ? note : $"{note} ({Operator})");
    }

    /// <summary>Today, here: the Service Date.</summary>
    public DateOnly Today => DateOnly.FromDateTime(TimeZoneInfo.ConvertTime(Now, TimeZoneInfo.Local).DateTime);

    string SendStamp() => Now.UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ssZ", CultureInfo.InvariantCulture);
}
