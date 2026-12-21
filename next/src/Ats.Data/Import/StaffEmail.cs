using System.Text.RegularExpressions;

namespace Ats.Data.Import;

public static partial class StaffEmail
{
    [GeneratedRegex(@"^(?:mailto:)?<?\s*([^@\s<>,;]+@[^@\s<>,;]+\.[^@\s<>,;]+?)\s*>?$", RegexOptions.IgnoreCase)]
    private static partial Regex Pattern();

    /// <summary>The address in small letters, or "" when it isn't one (ConvertTo-StaffEmail).</summary>
    public static string Clean(string value)
    {
        var m = Pattern().Match(value.Trim());
        return m.Success ? m.Groups[1].Value.TrimEnd('.').ToLowerInvariant() : "";
    }
}
