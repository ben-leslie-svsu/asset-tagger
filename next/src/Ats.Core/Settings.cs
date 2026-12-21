using System.Globalization;
using System.Text.Json;
using Ats.Data;
using Microsoft.Data.Sqlite;

namespace Ats.Core;

/// <summary>The scanning settings: the station's own names and defaults (01-Config.ps1), as imported.</summary>
public sealed class Settings(SqliteConnection cn)
{
    readonly Dictionary<string, string> _all = cn.Rows("SELECT key, value FROM setting").ToDictionary(r => r[0], r => r[1], StringComparer.OrdinalIgnoreCase);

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
    public IReadOnlyList<string> CheckInReasons => List("CheckInReasons",
    [
        "Damaged (screen, keyboard, case)", "Not working (won't turn on, software)", "Battery or charging problem", "Replaced with a newer model",
        "Leaving the school or district", "End of the school year", "Loaner returned", "No longer needs a device",
    ]);
    public string DefaultDeviceType => _all.GetValueOrDefault("default_device_type") is { Length: > 0 } t ? t : "Chromebook";
    public IReadOnlyList<string> DeviceTypes => [.. List("DeviceTypes", ["Chromebook", "iPad", "Mac", "Windows", "Other"]).Prepend(DefaultDeviceType).Distinct(StringComparer.OrdinalIgnoreCase)];

    /// <summary>What every serial in the batch contains, as typed: "MPT, CND".</summary>
    public string SerialMustContain
    {
        get => Text("SerialMustContain", "");
        set
        {
            _all["station.SerialMustContain"] = value;
            cn.Run("INSERT INTO setting(key, value) VALUES('station.SerialMustContain', ?1) ON CONFLICT(key) DO UPDATE SET value = ?1", value);
        }
    }
    public string[] SerialQualifiers => SerialMustContain.Split([',', ';'], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);

    string Text(string key, string fallback) => _all.GetValueOrDefault("station." + key) ?? fallback;
    int Number(string key, int fallback) => int.TryParse(Text(key, ""), NumberStyles.Integer, CultureInfo.InvariantCulture, out var n) ? n : fallback;

    IReadOnlyList<string> List(string key, string[] fallback)
    {
        if (!_all.TryGetValue("station." + key, out var json)) return fallback;
        try { return JsonSerializer.Deserialize<string[]>(json) is { Length: > 0 } a ? [.. a.Where(s => !string.IsNullOrWhiteSpace(s)).Select(s => s.Trim())] : fallback; }
        catch (JsonException) { return fallback; }
    }
}
