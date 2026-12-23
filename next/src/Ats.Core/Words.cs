using System.Globalization;
using System.Text.RegularExpressions;

namespace Ats.Core;

/// <summary>Reading what a scanner or a person put in, and writing things out the way ATS does.</summary>
public static partial class Words
{
    /// <summary>Without spaces at either end, including the ones that can't be seen (Get-CleanText).</summary>
    public static string Clean(string? value) => Invisible().Replace(value ?? "", "").Trim();

    /// <summary>
    /// The serial in a scan (Get-CleanSerial). At most one prefix comes off, the longest that fits. One run straight
    /// into the serial ("SN5CG...") comes off only when the whole thing isn't a serial and the rest is.
    /// </summary>
    public static string CleanSerial(string? raw, Settings cfg)
    {
        var s = Clean(raw);
        var best = cfg.StripPrefixes.Where(p => s.StartsWith(p, StringComparison.OrdinalIgnoreCase)).MaxBy(p => p.Length) ?? "";
        if (best != "" && !s.Contains('@'))   // an email (sn.jones@...) is a person, never a serial
        {
            var rest = s[best.Length..];
            var separate = !char.IsLetterOrDigit(best[^1]) || (rest != "" && !char.IsLetterOrDigit(rest[0]));
            rest = rest.TrimStart(' ', '\t', ':', '#').Trim();
            if (separate || (!Regex.IsMatch(s, cfg.SerialPattern) && Regex.IsMatch(rest, cfg.SerialPattern))) s = rest;
        }
        // The QR code on a box is a web address or a string of numbered parts: part 21 is the serial.
        if (Link().IsMatch(s)) { if (LinkSerial().Match(s) is { Success: true } m) s = Uri.UnescapeDataString(m.Groups[1].Value).Trim(); }
        else if (Element().Match(s) is { Success: true } e) s = e.Groups[1].Value.Trim();
        return s;
    }

    /// <summary>The 5 digits of something shaped like an asset ID: a short prefix without digits, then exactly 5 (Get-AssetIdDigits).</summary>
    public static string AssetDigits(string? value) => FiveDigits().Match(Clean(value)) is { Success: true } m ? m.Groups[1].Value : "";

    public static string LocalTime(string utc) => Parse(utc) is { } d ? d.ToLocalTime().ToString("yyyy-MM-dd h:mm tt", CultureInfo.InvariantCulture) : utc;

    public static DateTimeOffset? Parse(string utc) =>
        DateTimeOffset.TryParse(utc, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var d) ? d : null;

    public static string Condition(string condition) => condition switch { "NotCollected" => "Not returned", "InRepair" => "In repair", _ => condition };

    /// <summary>To sort by: Room 2 comes before Room 10.</summary>
    public static string Natural(string text) => Digits().Replace(text, m => m.Value.PadLeft(12, '0'));

    /// <summary>"grade 5" for 05; K and the like as they are.</summary>
    public static string Grade(string grade) => $"grade {(int.TryParse(grade, out var n) ? n.ToString(CultureInfo.InvariantCulture) : grade.Trim())}";

    /// <summary>"4 to 7, 9 and 12" for numbers in order.</summary>
    public static string Runs(IReadOnlyList<int> numbers)
    {
        var runs = new List<(int From, int To)>();
        foreach (var n in numbers) if (runs.Count > 0 && runs[^1].To == n - 1) runs[^1] = (runs[^1].From, n); else runs.Add((n, n));
        var texts = runs.Select(r => r.From == r.To ? $"{r.From}" : $"{r.From} to {r.To}").ToList();
        return texts.Count < 2 ? string.Concat(texts) : $"{string.Join(", ", texts[..^1])} and {texts[^1]}";
    }

    /// <summary>"due today 3:30 PM", "OVERDUE since yesterday 3:30 PM", "no due date" (Format-LoanDue).</summary>
    public static string Due(string? dueUtc, DateTimeOffset now)
    {
        if (string.IsNullOrEmpty(dueUtc) || Parse(dueUtc) is not { } utc) return "no due date";
        var due = utc.ToLocalTime(); now = now.ToLocalTime();
        var day = (due.Date - now.Date).Days switch { 0 => "today", 1 => "tomorrow", -1 => "yesterday", _ => due.ToString("ddd M/d", CultureInfo.InvariantCulture) };
        var t = $"{day} {due.ToString("h:mm tt", CultureInfo.InvariantCulture)}";
        return due < now ? $"OVERDUE since {t}" : $"due {t}";
    }

    [GeneratedRegex("[\u200B-\u200D\u2060\uFEFF]")] private static partial Regex Invisible();
    [GeneratedRegex("[0-9]+")] private static partial Regex Digits();
    [GeneratedRegex(@"^[A-Za-z][A-Za-z0-9+.\-]*://")] private static partial Regex Link();
    [GeneratedRegex(@"/21/([^/?#\s]+)")] private static partial Regex LinkSerial();
    [GeneratedRegex(@"^\(01\)[0-9]{14}\(21\)([^(]+)")] private static partial Regex Element();
    [GeneratedRegex(@"^[^0-9]{0,6}([0-9]{5})$")] private static partial Regex FiveDigits();
}
