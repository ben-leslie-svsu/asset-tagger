using System.Globalization;
using System.Text.Json;
using System.Text.RegularExpressions;
using Ats.Data;

namespace Ats.Core;

/// <summary>A setting to change on the screen. Kind: number (Min to Max), check, lines (one to a line), time or text.</summary>
/// <summary>
/// One setting. Group: the part of Settings it is in (a window of its own). Text: its short label. About: what it does.
/// Unit: shown beside the box (minutes, days). Box: settings shown together under a small heading in the window;
/// "Advanced" is shown closed.
/// </summary>
public sealed record SettingInfo(string Key, string Group, string Text, string Kind, int Min = 0, int Max = 0, string About = "", string Unit = "", string Box = "");

/// <summary>The settings (Show-StationSettings) and who is signed in (47-SheetSync.ps1). The ones for Google, Jamf and SolarWinds come with those.</summary>
public sealed partial class Station
{
    public static readonly SettingInfo[] SettingList =
    [
        new("AskCheckInReason", "checkout", "Ask why each device came back", "check", About: "A check-in asks for a reason, picked from the list or typed."),
        new("CheckInReasons", "checkout", "Check-in reasons", "lines", About: "Offered in this order. Any other reason can be typed."),
        new("StudentHoldSeconds", "checkout", "A scanned student waits for their device for", "number", 10, 3600, Unit: "seconds"),
        new("DupWindowMinutes", "checkout", "Lock and sound the alarm when the same student is scanned again within", "number", 0, 480, "0 turns the lock off.", "minutes", "The same student scanned twice"),
        new("DupLockSeconds", "checkout", "The lock's buttons wait", "number", 0, 120, Unit: "seconds", Box: "The same student scanned twice"),
        new("DupAlarmVolume", "checkout", "Alarm volume", "number", 0, 100, "0 is silent.", "of 100", "The same student scanned twice"),
        new("CheckInMovesToSchool", "checkout", "A check-in also sets an iPad's or Mac's building in Jamf to the school", "check", Box: "Jamf"),
        new("LoanerDueTime", "repairs", "Day loans are due back at", "time"),
        new("MaintenanceReasonWords", "repairs", "Repair words", "lines", About: "A check-in reason with one of these words offers Send for repair."),
        new("MaintenanceTypes", "repairs", "Maintenance kinds", "lines", About: "What a tech can log as maintenance on a device."),
        new("RepeatRepairCount", "repairs", "List a device or student as a repeat repair at", "number", 2, 50, Unit: "repairs this school year"),
        new("HelpdeskTicketUrl", "repairs", "Helpdesk ticket link", "text", About: "With {ticket} where the ticket number goes. Empty: ticket numbers aren't links."),
        new("ConfirmTypedSerials", "labels", "Ask for a typed serial a second time", "check", About: "A serial typed instead of scanned is typed twice, to catch a slip."),
        new("LowStockWarning", "labels", "Warn when the asset IDs left are down to", "number", 0, 100000, Unit: "or fewer"),
        new("LabelTemplate", "labels", "Asset label template", "text", About: "A Brother .lbx file: a full path, or one inside the station's folder like templates\\Brother\\label.lbx. Empty: no labels.", Box: "Brother labels"),
        new("LabelPrinter", "labels", "Printer", "text", About: "As Windows names it. Empty: the one the template was made for.", Box: "Brother labels"),
        new("LabelCopies", "labels", "Copies of each label", "number", 1, 10, Box: "Brother labels"),
        new("LabelAfterTag", "labels", "Print a label as soon as a device is tagged", "check", Box: "Brother labels"),
        new("NameLabelTemplate", "labels", "Name label template", "text", About: "For People, Print name labels, Print on the Brother. Its objects StudentName, StudentID and StudentIDBarcode get the name and ID. Empty: the usual one.", Box: "Brother labels"),
        new("NameLabelAtHandOut", "labels", "Print a student label with every hand-out", "check", About: "On the Brother, with the name label template: the student's name, ID and ID barcode. Not for staff. Also the Student label switch on the top row.", Box: "Brother labels"),
        new("LabelAssetObject", "labels", "Object for the asset ID", "text", About: "Empty: not on the label.", Box: "Advanced"),
        new("LabelAssetBarcodeObject", "labels", "Object for the asset ID barcode", "text", About: "Empty: not on the label.", Box: "Advanced"),
        new("LabelSerialObject", "labels", "Object for the serial", "text", About: "Empty: not on the label.", Box: "Advanced"),
        new("LabelSerialBarcodeObject", "labels", "Object for the serial barcode", "text", About: "Empty: not on the label.", Box: "Advanced"),
        new("AuditEveryDays", "audits", "A cart or school is due for an audit after", "number", 7, 730, Unit: "days"),
        new("MissingDays", "audits", "A device is suspected missing when nothing is recorded for", "number", 7, 730, Unit: "days"),
        new("SchoolYearStartMonth", "audits", "The school year starts in month", "number", 1, 12, "7 is July. Repeat repairs and reports count from here."),
        new("RequireSignIn", "signin", "Nobody can change anything until they sign in with Google", "check"),
        new("SignInAllowed", "signin", "Who may sign in", "lines", About: "A domain (school.org) or an address, one to a line. Empty: any Google account."),
        new("BackupEveryMinutes", "backups", "Back up every", "number", 1, 1440, "When something has changed.", "minutes"),
        new("BackupKeep", "backups", "Copies to keep", "number", 1, 1000),
        new("BackupKeepDays", "backups", "Also keep the last copy of each day for", "number", 0, 3650, "0 keeps only the newest copies.", "days"),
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
