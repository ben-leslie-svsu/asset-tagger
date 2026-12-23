using System.Globalization;
using System.Text.Json;
using System.Text.RegularExpressions;
using Ats.Data;

namespace Ats.Core;

/// <summary>A setting to change on the screen. Kind: number (Min to Max), check, lines (one to a line), time or text.</summary>
public sealed record SettingInfo(string Key, string Group, string Text, string Kind, int Min = 0, int Max = 0, string About = "");

/// <summary>The settings (Show-StationSettings) and who is signed in (47-SheetSync.ps1). The ones for Google, Jamf and SolarWinds come with those.</summary>
public sealed partial class Station
{
    public static readonly SettingInfo[] SettingList =
    [
        new("StudentHoldSeconds", "Hand out and check in", "A scanned student waits for their device (seconds)", "number", 10, 3600),
        new("AskCheckInReason", "Hand out and check in", "Ask why each device came back", "check"),
        new("CheckInMovesToSchool", "Hand out and check in", "A check-in also sets an iPad's or Mac's building in Jamf to the school", "check"),
        new("CheckInReasons", "Hand out and check in", "Reasons to pick from, one to a line. Any other can be typed", "lines"),
        new("DupWindowMinutes", "Hand out and check in", "Same student again within this many minutes: lock and alarm", "number", 0, 480, "0 turns the lock off."),
        new("DupLockSeconds", "Hand out and check in", "The lock's buttons wait (seconds)", "number", 0, 120),
        new("DupAlarmVolume", "Hand out and check in", "Alarm volume", "number", 0, 100, "0 is silent."),
        new("ConfirmTypedSerials", "Tagging", "Ask for a typed serial a second time", "check"),
        new("LowStockWarning", "Tagging", "Warn when this many asset IDs or fewer are left", "number", 0, 100000),
        new("LoanerDueTime", "Loaners and repairs", "A day loan is due back at", "time"),
        new("MaintenanceReasonWords", "Loaners and repairs", "A check-in reason with one of these words offers Send for repair, one to a line", "lines"),
        new("MaintenanceTypes", "Loaners and repairs", "What maintenance can be, one to a line", "lines"),
        new("RepeatRepairCount", "Loaners and repairs", "Repeat repairs: list a device or student at this many this school year", "number", 2, 50),
        new("SchoolYearStartMonth", "Loaners and repairs", "The school year starts in month", "number", 1, 12, "7 is July."),
        new("HelpdeskTicketUrl", "Loaners and repairs", "Helpdesk ticket link, with {ticket} where the number goes", "text", About: "Empty: ticket numbers aren't links."),
        new("AuditEveryDays", "Audits", "A cart or school is due for an audit after (days)", "number", 7, 730),
        new("MissingDays", "Audits", "Suspected missing: nothing recorded for (days)", "number", 7, 730),
        new("BackupEveryMinutes", "Backups", "Back up every (minutes, when something changed)", "number", 1, 1440),
        new("BackupKeep", "Backups", "Copies to keep", "number", 1, 1000),
        new("BackupKeepDays", "Backups", "Also keep the last copy of each day for (days)", "number", 0, 3650, "0 keeps only the newest copies."),
        new("RequireSignIn", "Sign-in", "Nobody can change anything until they sign in with Google", "check"),
        new("LabelTemplate", "Labels", "Brother label template (.lbx)", "text", About: "A full path, or one inside the station's folder like templates\\Brother\\label.lbx. Empty: no labels."),
        new("NameLabelTemplate", "Labels", "Brother template for name labels (.lbx)", "text", About: "People, Print name labels, Print on the Brother. Its objects StudentName, StudentID and StudentIDBarcode get the name and ID. Empty: name labels print on paper only."),
        new("LabelPrinter", "Labels", "Printer", "text", About: "As Windows names it. Empty: the one the template was made for."),
        new("LabelCopies", "Labels", "Copies of each label", "number", 1, 10),
        new("LabelAssetObject", "Labels", "Template object for the asset ID", "text", About: "Empty: not on the label."),
        new("LabelAssetBarcodeObject", "Labels", "Template object for the asset ID barcode", "text", About: "Empty: not on the label."),
        new("LabelSerialObject", "Labels", "Template object for the serial", "text", About: "Empty: not on the label."),
        new("LabelSerialBarcodeObject", "Labels", "Template object for the serial barcode", "text", About: "Empty: not on the label."),
        new("LabelAfterTag", "Labels", "Print a label as soon as a device is tagged", "check"),
        new("SignInAllowed", "Sign-in", "Who may sign in: a domain (school.org) or an address, one to a line", "lines", About: "Empty: any Google account."),
    ];

    /// <summary>Saves the settings that are different, all of them or none.</summary>
    public Result SaveSettings(IReadOnlyDictionary<string, string> values)
    {
        var save = new List<(SettingInfo Info, string Was, string Now, string Stored)>();
        foreach (var s in SettingList)
        {
            if (!values.TryGetValue(s.Key, out var text)) continue;
            string[] lines = s.Kind == "lines" ? [.. text.Split('\n').Select(l => l.Trim()).Where(l => l != "").Distinct(StringComparer.OrdinalIgnoreCase)] : [];
            var now = s.Kind == "lines" ? string.Join('\n', lines) : text.Trim();
            RefusedException No(string why) => new($"{s.Text}: {why} Nothing was changed.");
            switch (s.Kind)
            {
                case "number": now = int.TryParse(now, NumberStyles.None, CultureInfo.InvariantCulture, out var n) && n >= s.Min && n <= s.Max ? n.ToString(CultureInfo.InvariantCulture) : throw No($"this is a number from {s.Min} to {s.Max}."); break;
                case "check": now = now == "true" ? "true" : "false"; break;
                case "time": now = TimeOnly.TryParseExact(now, ["H:mm", "HH:mm"], CultureInfo.InvariantCulture, DateTimeStyles.None, out var t) ? t.ToString("HH:mm", CultureInfo.InvariantCulture) : throw No($"'{now}' isn't a time like 15:30."); break;
                case "lines" when s.Key is "CheckInReasons" or "MaintenanceTypes" && lines.Length == 0: throw No("there has to be at least one.");
            }
            if (s.Key == "HelpdeskTicketUrl" && now != "" && !(Regex.IsMatch(now, "^https?://", RegexOptions.IgnoreCase) && now.Contains("{ticket}", StringComparison.Ordinal))) throw No("the link must start with http:// or https:// and have {ticket} in it.");
            if (s.Key is "LabelTemplate" or "NameLabelTemplate" && now != "" && !now.EndsWith(".lbx", StringComparison.OrdinalIgnoreCase)) throw No("this is a Brother template, a file ending in .lbx.");
            if (s.Key == "SignInAllowed" && lines.FirstOrDefault(l => !Regex.IsMatch(l, @"^([^@\s]+)?@?[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$")) is { } odd) throw No($"'{odd}' isn't a domain or an email address.");
            // Whoever does this has to be able to go on working.
            if (s.Key == "SignInAllowed" && SignedIn != "" && !Allowed(SignedIn, lines)) throw No($"you are signed in as {SignedIn}, who isn't on the list.");
            var was = Settings.Shown(s.Key);
            if (now != was) save.Add((s, was, now, s.Kind == "lines" ? JsonSerializer.Serialize(lines) : now));
        }
        if (save.Count == 0) return new("SETTINGS", "Nothing was different, so nothing was saved.", "idle");
        using (var c = new Change(this, _cn))
        {
            foreach (var x in save) c.Bulk("INSERT INTO setting(key, value) VALUES(?1, ?2) ON CONFLICT(key) DO UPDATE SET value = ?2", "station." + x.Info.Key, x.Stored);
            c.Log("settings", null, null, string.Join("; ", save.Select(x => x.Info.Kind == "lines" ? x.Info.Key : $"{x.Info.Key}: {(x.Was == "" ? "empty" : x.Was)} to {(x.Now == "" ? "empty" : x.Now)}")));
            c.Commit();
        }
        Settings = new(_cn);
        return new("SETTINGS SAVED", $"{(save.Count == 1 ? "One setting was" : $"{save.Count} settings were")} changed, and {(save.Count == 1 ? "is" : "are")} used from now on.", "ok");
    }

    // ------------------------------------------------------------ sign-in

    const string SignInKey = "signin";
    /// <summary>Whether signing in is possible here at all: the hub knows.</summary>
    public Func<bool> SignInReady { get; set; } = () => false;
    /// <summary>Who signed in with Google, or "". Their address goes with everything done.</summary>
    public string SignedIn { get; private set; } = "";
    /// <summary>While practising, only once it has been set up: until then the computer's user name does.</summary>
    public bool NeedsSignIn => SignedIn == "" && Settings.RequireSignIn && (!Settings.Practice || SignInReady());
    public const string SignInFirst = "ATS records who makes each change. Sign in with your Google account at the top right. Nothing was done.";

    /// <summary>Student data stays in accounts that may sign in here.</summary>
    public void NeedAccount(string email) { if (!Allowed(email, Settings.SignInAllowed)) throw new RefusedException($"{email} may not be used here. Use a school account."); }

    static bool Allowed(string email, IReadOnlyList<string> list) => list.Count == 0 || list.Any(a => a.TrimStart('@').Contains('@') ? a.Equals(email, StringComparison.OrdinalIgnoreCase) : email.EndsWith("@" + a.TrimStart('@'), StringComparison.OrdinalIgnoreCase));

    /// <summary>Google says who this is. They stay signed in, on this computer, until they sign out.</summary>
    public Result SignIn(string email)
    {
        email = email.Trim().ToLowerInvariant();
        if (!Allowed(email, Settings.SignInAllowed)) throw new RefusedException($"{email} may not sign in here. Use your school account, or ask whoever looks after ATS to add it in Settings.");
        SaveSignIn(email);
        return new("SIGNED IN", $"You are signed in as {email}. That goes with everything you do.", "ok");
    }

    public Result SignOut()
    {
        SaveSignIn("");
        return new("SIGNED OUT", Settings.RequireSignIn ? "Sign in to make changes." : $"What is done now is recorded as {Operator}.", "info");
    }

    void SaveSignIn(string email)
    {
        if (email == "") _cn.Run("DELETE FROM setting WHERE key = ?1", SignInKey);
        else _cn.Run("INSERT INTO setting(key, value) VALUES(?1, ?2) ON CONFLICT(key) DO UPDATE SET value = ?2", SignInKey, JsonSerializer.Serialize(new[] { email, Name, _computerUser }));
        Remember();
    }

    /// <summary>Who was signed in when ATS was closed. Not on another computer, for another user of it, or once they aren't allowed.</summary>
    void Remember()
    {
        var who = "";
        try { if (_cn.Scalar("SELECT value FROM setting WHERE key = ?1", SignInKey) is string json && JsonSerializer.Deserialize<string[]>(json) is [var e, var on, var user] && on == Name && user == _computerUser && Allowed(e, Settings.SignInAllowed)) who = e; }
        catch (JsonException) { }
        SignedIn = who; Operator = who == "" ? _computerUser : who;
    }
}
