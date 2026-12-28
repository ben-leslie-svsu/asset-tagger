using System.Globalization;
using System.Text.Json;
using Ats.Data;
using Microsoft.Data.Sqlite;

namespace Ats.Core;

/// <summary>The scanning settings: the station's own names and defaults (01-Config.ps1), as imported.</summary>
public sealed class Settings(SqliteConnection? cn)
{
    readonly Dictionary<string, string> _all = cn == null ? new(StringComparer.OrdinalIgnoreCase) : cn.Rows("SELECT key, value FROM setting").ToDictionary(r => r[0], r => r[1], StringComparer.OrdinalIgnoreCase);

    /// <summary>Every setting as it is when nothing was changed: what Settings shows as "Usual".</summary>
    public static readonly Settings Usual = new(null);

    public bool Practice => _all.GetValueOrDefault("mode") != "live";
    public string SerialPattern => Text("SerialPattern", @"^[A-Za-z0-9\-]{5,25}$");
    public IReadOnlyList<string> StripPrefixes => List("StripPrefixes", ["S/N:", "SN:", "SERIAL:", "S/N", "SN"]);
    public int LowStockWarning => Number("LowStockWarning", 10);
    public int StudentHoldSeconds => Number("StudentHoldSeconds", 120);
    public int TypedKeyGapMs => Number("TypedKeyGapMs", 45) is > 0 and var n ? n : 45;
    public bool ConfirmTypedSerials => Text("ConfirmTypedSerials", "true") != "false";
    public int DupWindowMinutes => Number("DupWindowMinutes", 30);
    public int DupLockSeconds => Number("DupLockSeconds", 15);
    public int DupAlarmVolume => Math.Clamp(Number("DupAlarmVolume", 80), 0, 100);
    public string StudentEmailDomain => Text("StudentEmailDomain", "").Trim().TrimStart('@');
    public bool AskCheckInReason => Text("AskCheckInReason", "true") != "false";
    /// <summary>A check-in also sets the iPad's or Mac's building in Jamf to the school (the current ATS's CheckInMovesToSchool).</summary>
    public bool CheckInMovesToSchool => Text("CheckInMovesToSchool", "false") == "true";
    public IReadOnlyList<string> CheckInReasons => List("CheckInReasons",
    [
        "Damaged (screen, keyboard, case)", "Not working (won't turn on, software)", "Battery or charging problem", "Replaced with a newer model",
        "Leaving the school or district", "End of the school year", "Loaner returned", "No longer needs a device",
    ]);
    public string DefaultDeviceType => _all.GetValueOrDefault("default_device_type") is { Length: > 0 } t ? t : "Chromebook";
    public IReadOnlyList<string> DeviceTypes => [.. List("DeviceTypes", ["Chromebook", "iPad", "Mac", "Windows", "Other"]).Prepend(DefaultDeviceType).Distinct(StringComparer.OrdinalIgnoreCase)];

    /// <summary>The device type being worked on: hand-outs and check-ins take only these (27-WorkType.ps1).</summary>
    public string WorkingType { get => Office ? DefaultDeviceType : DeviceTypes.FirstOrDefault(t => t.Equals(Text("WorkingType", "").Trim(), StringComparison.OrdinalIgnoreCase)) ?? DefaultDeviceType; set => Save("WorkingType", value); }

    /// <summary>The school this station is working at, by its ID. 0: none picked.</summary>
    public long School { get => long.TryParse(Text("School", ""), NumberStyles.None, CultureInfo.InvariantCulture, out var id) ? id : 0; set => Save("School", value.ToString(CultureInfo.InvariantCulture)); }

    /// <summary>The front office's desk, and not IT's. The hash of what it takes to change it back, or "".</summary>
    public bool Office => Text("StationMode", "").Equals("Office", StringComparison.OrdinalIgnoreCase);
    public string OfficePinHash => Text("OfficePinHash", "").Trim();

    /// <summary>When a loan for the day is due back: 15:30 unless the setting is a time.</summary>
    public TimeOnly LoanerDueTime => TimeOnly.TryParseExact(Text("LoanerDueTime", "").Trim(), ["H:mm", "HH:mm"], CultureInfo.InvariantCulture, DateTimeStyles.None, out var t) ? t : new(15, 30);
    public int RepeatRepairCount => Number("RepeatRepairCount", 3) is >= 2 and var n ? n : 3;
    public int SchoolYearStartMonth => Number("SchoolYearStartMonth", 7) is >= 1 and <= 12 and var m ? m : 7;
    /// <summary>A cart or a school is due for an audit after this many days, and a device nobody has seen for this many may be missing (39-AuditPlus.ps1).</summary>
    public int AuditEveryDays => Number("AuditEveryDays", 90) is > 0 and var n ? n : 90;
    public int MissingDays => Number("MissingDays", 60) is > 0 and var n ? n : 60;
    /// <summary>Words in a check-in reason that sound like a repair.</summary>
    public IReadOnlyList<string> MaintenanceReasonWords => List("MaintenanceReasonWords", ["Damaged", "Not working", "Broken", "Cracked", "Battery", "Charging", "Screen", "Keyboard"], true);
    public IReadOnlyList<string> MaintenanceTypes => List("MaintenanceTypes",
    [
        "Cleaned", "Inspected / tested", "Screen replaced", "Keyboard replaced", "Battery replaced", "Charging port repaired", "Hinge or case repaired",
        "Powerwashed / re-enrolled", "Other",
    ]);

    public string StudentIdPattern => Text("StudentIdPattern", "").Trim() is { Length: > 0 } p ? p : "^[A-Za-z0-9][A-Za-z0-9._-]{2,24}$";
    /// <summary>Kept: the newest copies, and the last of each day for some days (05-Backup.ps1).</summary>
    public int BackupKeep => Math.Max(1, Number("BackupKeep", 30));
    public int BackupKeepDays => Math.Max(0, Number("BackupKeepDays", 90));
    public int BackupEveryMinutes => Math.Max(1, Number("BackupEveryMinutes", 10));

    /// <summary>The helpdesk's page for a ticket, with {ticket} in it. "": ticket numbers aren't links.</summary>
    public string HelpdeskTicketUrl => Text("HelpdeskTicketUrl", "https://os.suzorit.com/apps/customer-support/tickets/{ticket}").Trim();
    public bool RequireSignIn => Text("RequireSignIn", "true") != "false";
    public IReadOnlyList<string> SignInAllowed => List("SignInAllowed", [], true);

    /// <summary>The Brother label (b-PAC): its template, printer, copies, and the template's object names. A relative template is looked for beside the database and in the station's folder.</summary>
    public string LabelTemplate => Text("LabelTemplate", "").Trim();
    public string NameLabelTemplate => Text("NameLabelTemplate", @"templates\Brother\student-label.lbx").Trim();
    public string LabelPrinter => Text("LabelPrinter", "").Trim();
    public int LabelCopies => Number("LabelCopies", 1) is >= 1 and <= 10 and var n ? n : 1;
    public string LabelAssetObject => Text("LabelAssetObject", "AssetID").Trim();
    public string LabelAssetBarcodeObject => Text("LabelAssetBarcodeObject", "AssetIDBarcode").Trim();
    public string LabelSerialObject => Text("LabelSerialObject", "Serial").Trim();
    public string LabelSerialBarcodeObject => Text("LabelSerialBarcodeObject", "SerialBarcode").Trim();
    public bool LabelAfterTag => Text("LabelAfterTag", "false") == "true";
    /// <summary>Each hand-out to a student prints their name label on the Brother (the top row's Student label switch).</summary>
    public bool NameLabelAtHandOut => Text("NameLabelAtHandOut", "false") == "true";

    /// <summary>A setting as the settings screen has it: lists one to a line.</summary>
    public string Shown(string key) => typeof(Settings).GetProperty(key)!.GetValue(this) switch
    {
        bool b => b ? "true" : "false", TimeOnly t => t.ToString("HH:mm", CultureInfo.InvariantCulture), IEnumerable<string> list => string.Join('\n', list), var x => Convert.ToString(x, CultureInfo.InvariantCulture)!,
    };

    /// <summary>What every serial in the batch contains, as typed: "MPT, CND".</summary>
    public string SerialMustContain
    {
        get => Text("SerialMustContain", "");
        set => Save("SerialMustContain", value);
    }
    public string[] SerialQualifiers => SerialMustContain.Split([',', ';'], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);

    /// <summary>Going live, once (ats --go-live): the records count from now on, and Google, Jamf and SolarWinds are sent to.</summary>
    public void GoLive()
    {
        _all["mode"] = "live";
        (cn ?? throw new InvalidOperationException("The usual settings can't be changed.")).Run("INSERT INTO setting(key, value) VALUES('mode', 'live') ON CONFLICT(key) DO UPDATE SET value = 'live'");
    }

    void Save(string key, string value)
    {
        _all["station." + key] = value;
        (cn ?? throw new InvalidOperationException("The usual settings can't be changed.")).Run("INSERT INTO setting(key, value) VALUES(?1, ?2) ON CONFLICT(key) DO UPDATE SET value = ?2", "station." + key, value);
    }

    string Text(string key, string fallback) => _all.GetValueOrDefault("station." + key) ?? fallback;
    int Number(string key, int fallback) => int.TryParse(Text(key, ""), NumberStyles.Integer, CultureInfo.InvariantCulture, out var n) ? n : fallback;

    IReadOnlyList<string> List(string key, string[] fallback, bool mayBeEmpty = false)
    {
        if (!_all.TryGetValue("station." + key, out var json)) return fallback;
        try { return JsonSerializer.Deserialize<string[]>(json) is { } a && (a.Length > 0 || mayBeEmpty) ? [.. a.Where(s => !string.IsNullOrWhiteSpace(s)).Select(s => s.Trim())] : fallback; }
        catch (JsonException) { return fallback; }
    }
}
