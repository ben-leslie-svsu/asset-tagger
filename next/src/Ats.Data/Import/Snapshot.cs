using System.Security.Cryptography;
using System.Text.Json;

namespace Ats.Data.Import;

/// <summary>Something the person running the import has to sort out. The message is shown as it is.</summary>
public sealed class ImportException(string message) : Exception(message);

/// <summary>The few settings that change how the station reads its records.</summary>
public sealed record LegacyConfig(string AssetIdColumn = "AssetID", string DefaultDeviceType = "Chromebook")
{
    /// <summary>The scanning settings that carry over, by name. Lists are kept as JSON.</summary>
    static readonly string[] Carried =
    [
        "SerialPattern", "StripPrefixes", "SerialMustContain", "LowStockWarning", "StudentHoldSeconds", "TypedKeyGapMs", "ConfirmTypedSerials",
        "DupWindowMinutes", "DupLockSeconds", "DupAlarmVolume", "StudentEmailDomain", "AskCheckInReason", "CheckInReasons", "DeviceTypes",
        "StudentIdPattern", "BackupKeep", "BackupKeepDays", "BackupEveryMinutes", "WorkingType", "LoanerDueTime", "RepeatRepairCount", "SchoolYearStartMonth", "MaintenanceReasonWords", "MaintenanceTypes",
        "AuditEveryDays", "MissingDays", "HelpdeskTicketUrl", "RequireSignIn", "StationMode", "OfficePinHash",
    ];
    public IReadOnlyDictionary<string, string> Station { get; private init; } = new Dictionary<string, string>();

    public static LegacyConfig Read(string path)
    {
        if (!File.Exists(path)) return new();
        try
        {
            using var doc = JsonDocument.Parse(File.ReadAllText(path));
            string Get(string name, string fallback) =>
                doc.RootElement.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.String && v.GetString()!.Trim() is { Length: > 0 } s ? s : fallback;
            var station = new Dictionary<string, string>();
            foreach (var k in Carried)
                if (doc.RootElement.TryGetProperty(k, out var v) && v.ValueKind != JsonValueKind.Null)
                    station[k] = v.ValueKind == JsonValueKind.String ? v.GetString()! : v.GetRawText();
            Label(doc.RootElement, station);
            return new(Get("AssetIdColumn", "AssetID"), Get("DefaultDeviceType", "Chromebook")) { Station = station };
        }
        catch (JsonException) { throw new ImportException($"{path} can't be read as settings (JSON)."); }
    }

    /// <summary>The station's label profile in use, when it prints with Brother's b-PAC.</summary>
    static void Label(JsonElement root, Dictionary<string, string> station)
    {
        if (!root.TryGetProperty("ActiveTemplate", out var a) || a.ValueKind != JsonValueKind.String || !root.TryGetProperty("Templates", out var all) || all.ValueKind != JsonValueKind.Array) return;
        foreach (var t in all.EnumerateArray())
        {
            string S(string name) => t.ValueKind == JsonValueKind.Object && t.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString()!.Trim() : "";
            if (!S("Name").Equals(a.GetString(), StringComparison.OrdinalIgnoreCase) || !S("Engine").Equals("bpac", StringComparison.OrdinalIgnoreCase)) continue;
            station["LabelTemplate"] = S("TemplatePath"); station["LabelPrinter"] = S("PrinterName");
            if (t.TryGetProperty("Copies", out var c) && c.ValueKind == JsonValueKind.Number && c.TryGetInt32(out var n)) station["LabelCopies"] = n.ToString(System.Globalization.CultureInfo.InvariantCulture);
            station["LabelAssetObject"] = S("AssetIdObjectName"); station["LabelAssetBarcodeObject"] = S("AssetIdBarcodeObjectName");
            station["LabelSerialObject"] = S("SerialObjectName"); station["LabelSerialBarcodeObject"] = S("SerialBarcodeObjectName");
            return;
        }
    }
}

/// <summary>
/// A copy of the station's records to import from. The station's own files are
/// only ever opened for reading, with sharing on, so the station can carry on.
/// </summary>
public sealed class Snapshot
{
    public string Folder { get; private init; } = "";
    public LegacyConfig Config { get; private init; } = new();
    /// <summary>The record files, named as in the data folder ("audits/audit-1.csv").</summary>
    public List<string> Files { get; } = [];
    public List<string> Skipped { get; } = [];
    public List<string> Unknown { get; } = [];

    public static Snapshot Take(string source, string folder)
    {
        source = Path.GetFullPath(source);
        if (!Directory.Exists(source)) throw new ImportException($"There is no folder {source}.");
        if (!File.Exists(Path.Combine(source, "assignments.csv")))
            throw new ImportException($"{source} has no assignments.csv. Pick the station's data folder.");
        var parent = Path.GetDirectoryName(source) ?? source;

        // The config sits beside the data folder, or inside a backup.
        var config = new[] { source, parent }.Select(d => Path.Combine(d, "config.json")).FirstOrDefault(File.Exists);
        var snap = new Snapshot { Folder = folder, Config = config == null ? new() : LegacyConfig.Read(config) };

        var from = new SortedDictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (var p in Directory.EnumerateFiles(source)) from[Path.GetFileName(p)] = p;
        foreach (var d in Directory.EnumerateDirectories(source))
        {
            var name = Path.GetFileName(d);
            if (LegacyFiles.SkipFolder(name)) { snap.Skipped.Add(name + "/"); continue; }
            if (!LegacyFiles.ListFolders.Contains(name, StringComparer.OrdinalIgnoreCase)) { snap.Unknown.Add(name + "/"); continue; }
            foreach (var p in Directory.EnumerateFiles(d)) from[$"{name.ToLowerInvariant()}/{Path.GetFileName(p)}"] = p;
            foreach (var p in Directory.EnumerateDirectories(d)) snap.Unknown.Add($"{name}/{Path.GetFileName(p)}/");
        }
        // The schools list is a program file: it sits beside the data folder.
        var schools = Path.Combine(parent, "schools.csv");
        if (!from.ContainsKey("schools.csv") && File.Exists(schools)) from["schools.csv"] = schools;

        foreach (var (name, _) in from)
            (LegacyFiles.UseOf(name) switch { LegacyUse.Records => snap.Files, LegacyUse.Skip => snap.Skipped, _ => snap.Unknown }).Add(name);

        if (Directory.Exists(folder)) Directory.Delete(folder, true);
        Directory.CreateDirectory(folder);
        // The station may be saving meanwhile: copy until nothing changed under us.
        for (var attempt = 1; ; attempt++)
        {
            var hashes = snap.Files.ToDictionary(n => n, n => Copy(from[n], Path.Combine(folder, n)));
            if (snap.Files.All(n => hashes[n].AsSpan().SequenceEqual(SHA256.HashData(ReadShared(from[n]))))) return snap;
            if (attempt == 5) throw new ImportException("The station kept saving while its records were copied. Close it, or wait for a quiet moment, and try again.");
            Thread.Sleep(500);
        }
    }

    static byte[] Copy(string from, string to)
    {
        var bytes = ReadShared(from);
        Directory.CreateDirectory(Path.GetDirectoryName(to)!);
        File.WriteAllBytes(to, bytes);
        return SHA256.HashData(bytes);
    }

    static byte[] ReadShared(string path)
    {
        using var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
        using var ms = new MemoryStream();
        fs.CopyTo(ms);
        return ms.ToArray();
    }
}
