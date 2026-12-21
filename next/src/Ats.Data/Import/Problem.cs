namespace Ats.Data.Import;

public enum Severity
{
    /// <summary>Worth knowing. The importer dealt with it the way the station does.</summary>
    Note,
    /// <summary>The records contradict themselves. Settle it in the station.</summary>
    Fix,
    /// <summary>The importer doesn't understand it, so nobody can rely on this import.</summary>
    Unknown,
}

/// <param name="Topic">Which comparison it explains a difference in (Topics), or "".</param>
/// <param name="Also">Another asset ID the same trouble shows up under: the one the device wears now.</param>
/// <param name="Text">Shown in the report, so never a name or a student ID.</param>
public sealed record Problem(Severity Severity, string File, int Line, string Asset, string Topic, string Text, string Also = "");

public static class Topics
{
    public const string Tags = "Tags", Holders = "Who has what", Loans = "Loans", Conditions = "Conditions", Spares = "Spares",
        Flags = "Check-in flags", Loaners = "Loaner pool", Missing = "Missing devices", Carts = "Cart slots", Buildings = "Buildings",
        Types = "Device types", Repairs = "Open repairs", Old = "Old list waiting";
}
