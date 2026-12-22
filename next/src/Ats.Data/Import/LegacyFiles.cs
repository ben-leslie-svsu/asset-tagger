using System.Text.RegularExpressions;

namespace Ats.Data.Import;

/// <summary>What the importer does with one of the station's files.</summary>
public enum LegacyUse
{
    /// <summary>Read into the database.</summary>
    Records,
    /// <summary>Left out on purpose: a copy of Google's or Jamf's list, a saved sign-in, a lock.</summary>
    Skip,
}

/// <param name="Columns">Every column the importer knows. Another one stops the import.</param>
/// <param name="Needs">The columns it can't do without.</param>
/// <param name="KindColumn">The column that says what a row is, and Kinds: the values it knows.</param>
/// <param name="TimeColumn">Set for a log: each of its rows becomes a history event at this time.</param>
public sealed record LegacySpec(
    string Name, string Columns, string Needs, string? KindColumn = null, string? Kinds = null, string? TimeColumn = null, string? Event = null)
{
    public string[] ColumnList { get; } = Columns.Split(',');
    public string[] NeedList { get; } = Needs.Split(',');
    public string[] KindList { get; } = Kinds?.Split(',') ?? [];
}

public static partial class LegacyFiles
{
    /// <summary>
    /// The station's record files. A new file, column or kind of row in the
    /// station has to be added here (ROADMAP.md, "Record changes the importer
    /// must know about"); until it is, the import stops rather than lose it.
    /// </summary>
    public static readonly LegacySpec[] Specs =
    [
        new("asset_ids.csv", "", ""),   // any columns: it is imported from the district's own list
        new("schools.csv", "School,Grade,OU", "School,OU"),
        new("students.csv", "StudentID,Name,Grade,Homeroom,Email,OU,GradeFrom", "StudentID,Name"),
        new("staff.csv", "Email,Name,School,Role", "Email"),
        new("assignments.csv", "AssetID,Serial,Status,TimestampUtc,Operator,Notes", "AssetID,Serial,Status,TimestampUtc", "Status", "Assigned,Void,Reprint", "TimestampUtc", "tag"),
        new("issues.csv", "AssetID,Serial,StudentID,StudentName,Action,TimestampUtc,Operator,Notes", "AssetID,StudentID,Action,TimestampUtc", "Action", "Issued,Returned", "TimestampUtc", "handout"),
        new("device-status.csv", "AssetID,Serial,Status,TimestampUtc,Operator,Notes", "AssetID,Status,TimestampUtc", "Status", "Broken,Decommissioned,NotCollected,InRepair,Stolen,Spare", "TimestampUtc", "condition"),
        new("device-places.csv", "AssetID,Serial,StudentID,Action,School,Location,OU,TimestampUtc,Operator", "AssetID,School,TimestampUtc", null, null, "TimestampUtc", "place"),
        new("device-staging.csv", "AssetID,Serial,School,TimestampUtc,Operator", "AssetID,School,TimestampUtc", null, null, "TimestampUtc", "staged"),
        new("device-types.csv", "Serial,Type,TimestampUtc,Operator,AssetID", "Serial,Type", null, null, "TimestampUtc", "type"),
        new("carts.csv", "CartID,School,Name,OU,Slots", "CartID"),
        new("cart-log.csv", "TimestampUtc,AssetID,Serial,CartID,Slot,Action,Operator,Notes", "TimestampUtc,AssetID,CartID,Slot,Action", "Action", "In,Out", "TimestampUtc", "cart"),
        new("cart-audits.csv", "TimestampUtc,CartID,Present,Missing,Wrong,Loose,Unknown,Operator", "TimestampUtc,CartID", null, null, "TimestampUtc", "cart-audit"),
        new("repairs.csv", "RepairID,Event,AssetID,Serial,StudentID,Problem,Ticket,LoanerAssetID,Outcome,TimestampUtc,Operator", "RepairID,Event,AssetID,TimestampUtc", "Event", "Opened,Loaner,LoanerBack,Ticket,Ready,Warranty,Closed", "TimestampUtc", "repair"),
        new("loans.csv", "LoanId,Event,AssetID,Serial,StudentID,StudentName,DueUtc,TimestampUtc,Operator,Notes", "LoanId,Event,AssetID,StudentID,TimestampUtc", "Event", "Out,Back,Due", "TimestampUtc", "loan"),
        new("loaner-pool.csv", "AssetID,Serial,Action,School,TimestampUtc,Operator,Notes", "AssetID,Action,TimestampUtc", "Action", "Added,Removed", "TimestampUtc", "loaner-pool"),
        new("missing.csv", "AssetID,Serial,Event,StudentID,TimestampUtc,Operator,Notes", "AssetID,Event,TimestampUtc", "Event", "Missing,Found", "TimestampUtc", "missing"),
        new("no-device.csv", "StudentID,Action,Reason,TimestampUtc,Operator", "StudentID,Action,TimestampUtc", null, null, "TimestampUtc", "no-device"),
        new("maintenance.csv", "AssetID,Serial,Type,TimestampUtc,Operator,Notes", "AssetID,Serial,Type,TimestampUtc", null, null, "TimestampUtc", "maintenance"),
        new("maintenance-tickets.csv", "EntryUtc,AssetID,Serial,Type,Ticket,TimestampUtc,Operator", "EntryUtc,AssetID,Serial,Type,Ticket", null, null, "TimestampUtc", "maintenance-ticket"),
        new("return-reasons.csv", "EntryUtc,AssetID,StudentID,Reason,TimestampUtc,Operator", "EntryUtc,AssetID,Reason", null, null, "TimestampUtc", "return-reason"),
        new("old-list.csv", "AssetID,Serial,StudentID,StudentName,StudentText,Source,Row,ImportedUtc", "AssetID,Serial,Source"),
        new("imports.csv", "ImportId,Action,TimestampUtc,Operator,Source,Tagged,HandedOut,Waiting,Notes", "ImportId,Action,TimestampUtc", "Action", "Imported,Undone", "TimestampUtc", "import"),
        new("import-followups.csv", "ImportId,Row,AssetID,Serial,StudentText,Kind,NeedsHandOut,Problem,Source,TimestampUtc", "ImportId,AssetID,Serial"),
        new("google-changes.csv", "TimestampUtc,AssetID,Serial,DeviceID,Field,Before,After,Result,Operator", "TimestampUtc,Result"),
        new("google-pending.csv", "TimestampUtc,AssetID,Serial,Action,Result,Error,Operator", "TimestampUtc,AssetID,Result"),
        new("google-exceptions.csv", "TimestampUtc,Serial,GoogleAssetId,StationAssetId,OU,Status,Issue,Operator", "TimestampUtc,Serial"),
        new("jamf-changes.csv", "TimestampUtc,AssetID,Serial,DeviceID,Field,Before,After,Result,Operator", "TimestampUtc,Result"),
        new("solarwinds-changes.csv", "TimestampUtc,AssetID,Serial,SolarWindsId,From,To,Result,Why,Operator,Site,ServiceDate", "TimestampUtc,Result"),
        new("solarwinds-pending.csv", "AssetID,Serial,State,TimestampUtc,Message", "AssetID,State"),
        new("solarwinds-sites.csv", "School,SolarWindsSite", "School,SolarWindsSite"),
        new("email-log.csv", "Type,Key,To,TimestampUtc", "Type,Key"),
        new("email-settings.csv", "Setting,Value", "Setting,Value"),
        new("signin-history.csv", "Serial,Email,Days", "Serial,Email,Days"),
        new("audits/", "ScannedUtc,Operator,AssetID,Serial,StudentID,AtStation,GoogleStatus,Model,OsVersion,LastUsed,LastUser,LastSync,OU,Flags,LabelCheck", "ScannedUtc,AssetID,Serial"),
        new("recycle/", "TimeUtc,Operator,Event,AssetID,Serial,GoogleStatus,Model,LastUsed,LastSync,OU,AtStation,Result,Notes", "TimeUtc,AssetID,Serial"),
        new("collections/", "ScannedUtc,AssetID,Serial,StudentID,Result,Operator", "ScannedUtc,AssetID,Serial"),
    ];

    /// <summary>Text files read line by line, not as a CSV.</summary>
    public const string Reviewed = "records-reviewed.txt";

    static readonly HashSet<string> Skipped = new(StringComparer.OrdinalIgnoreCase)
    {
        // Read again from Google and Jamf.
        "google-devices.csv", "jamf-devices.csv", "office-devices.csv", "recent-users.csv",
        // The shared Sheet's own bookkeeping: the new version starts a new Sheet.
        "sheet-sync.json", "sheet-outbox.csv", "sheet-keys.txt",
        // Beside the records in a backup, or when the station keeps them there.
        "config.json", "version.json",
    };

    // Saved sign-ins and locks, and Google's client file: the new version is given its own copy of that (README, "Sign in").
    [GeneratedRegex(@"\.(dat|lock|tmp|bak|log)$|^(Thumbs\.db|desktop\.ini|\.DS_Store)$|^client_secret.*\.json$", RegexOptions.IgnoreCase)]
    private static partial Regex SkippedPattern();

    /// <summary>Backups, and what the station saves for people to open: exports and reports are made again from the records.</summary>
    static readonly HashSet<string> SkippedFolders = new(StringComparer.OrdinalIgnoreCase) { "backups", ".preview-cache", "exports", "reports" };

    /// <summary>How a file is named in the report, which is shared: the client file's name has the Cloud project's client ID in it.</summary>
    public static string Shown(string name) => name.StartsWith("client_secret", StringComparison.OrdinalIgnoreCase) ? "the Google client file" : name;
    public static readonly string[] ListFolders = ["audits", "recycle", "collections"];

    public static LegacySpec? Find(string name)
    {
        var slash = name.IndexOf('/');
        var key = slash < 0 ? name : name[..(slash + 1)];
        return Array.Find(Specs, s => s.Name.Equals(key, StringComparison.OrdinalIgnoreCase));
    }

    /// <summary>What to do with a file in the data folder; null when the importer has never heard of it.</summary>
    public static LegacyUse? UseOf(string name)
    {
        var leaf = name[(name.IndexOf('/') + 1)..];
        if (SkippedPattern().IsMatch(leaf)) return LegacyUse.Skip;
        if (name.Contains('/'))
        {
            if (Find(name) == null) return null;
            var json = leaf.EndsWith(".json", StringComparison.OrdinalIgnoreCase);
            return leaf.EndsWith(".csv", StringComparison.OrdinalIgnoreCase) || (json && name.StartsWith("collections/", StringComparison.OrdinalIgnoreCase))
                ? LegacyUse.Records : null;
        }
        if (Skipped.Contains(leaf)) return LegacyUse.Skip;
        return Find(name) != null || leaf.Equals(Reviewed, StringComparison.OrdinalIgnoreCase) ? LegacyUse.Records : null;
    }

    public static bool SkipFolder(string name) => SkippedFolders.Contains(name);
}
