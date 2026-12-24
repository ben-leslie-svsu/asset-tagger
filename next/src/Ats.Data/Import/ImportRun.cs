using System.Text;
using Microsoft.Data.Sqlite;

namespace Ats.Data.Import;

public enum Outcome { Match, Different, Stopped }

/// <summary>One whole import: copy the records, build a new database, compare, report.</summary>
public sealed class ImportRun
{
    public const string DatabaseName = "ats.db", ReportName = "import-report.txt", PrivateName = "import-details-PRIVATE.txt";

    public Outcome Outcome { get; private init; }
    public string Report { get; private init; } = "";
    public IReadOnlyList<Problem> Problems { get; private init; } = [];
    public IReadOnlyList<Check> Checks { get; private init; } = [];

    /// <param name="source">The station's data folder. Only read.</param>
    /// <param name="output">Where the database, the report and the copy of the records go.</param>
    /// <param name="leaveOut">Files the person says aren't the station's.</param>
    public static ImportRun Run(string source, string output, IReadOnlyCollection<string>? leaveOut = null)
    {
        source = Path.TrimEndingDirectorySeparator(Path.GetFullPath(source));
        output = Path.TrimEndingDirectorySeparator(Path.GetFullPath(output));
        CheckOutput(source, output);
        Directory.CreateDirectory(output);
        using var only = Claim(Path.Combine(output, DatabaseName));

        var snap = Snapshot.Take(source, Path.Combine(output, "snapshot"));
        snap.Unknown.RemoveAll(u => (leaveOut ?? []).Contains(u, StringComparer.OrdinalIgnoreCase));
        if (snap.Unknown.Count > 0)
            return Finish(output, new() { Outcome = Outcome.Stopped, Report = Stopped(source, snap) }, null);

        var rec = new LegacyRecords(snap);
        // Built beside the last one, which stays until this one is finished.
        var db = Path.Combine(output, DatabaseName);
        var building = db + ".building";
        File.Delete(building);
        List<Problem> problems; Comparison cmp;
        using (var cn = Database.Open(building))
        {
            problems = Importer.Run(rec, cn);
            cmp = Comparison.Run(rec, new StationView(rec), cn, problems);
            if (cn.Scalar("PRAGMA integrity_check") as string != "ok" || cn.Rows("PRAGMA foreign_key_check").Any())
                throw new InvalidOperationException("The new database failed its own check.");
        }
        // The one it replaces is kept first, in backups beside it: an import can't be undone otherwise.
        if (File.Exists(db))
        {
            var keep = Path.Combine(output, "backups");
            Directory.CreateDirectory(keep);
            File.Copy(db, Path.Combine(keep, $"ats-before-import-{DateTime.Now:yyyyMMdd-HHmmss}.db"), true);
        }
        File.Move(building, db, true);

        var outcome = problems.Exists(p => p.Severity == Severity.Unknown) ? Outcome.Stopped : cmp.Matches ? Outcome.Match : Outcome.Different;
        var run = new ImportRun { Outcome = outcome, Problems = problems, Checks = cmp.Checks, Report = Describe(source, snap, rec, outcome, problems, cmp) };
        return Finish(output, run, PrivateDetails(cmp));
    }

    /// <summary>
    /// Keeps a database to one program for as long as it's held: two scanning at once would each think they were the
    /// only one, and an import would replace the records underneath ATS.
    /// </summary>
    public static IDisposable Claim(string db)
    {
        try { return new FileStream(db + ".in-use", FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None, 1, FileOptions.DeleteOnClose); }
        catch (IOException) { throw new ImportException($"{db} is open in ATS or being imported. Close that first, then try again."); }
    }

    static void CheckOutput(string source, string output)
    {
        const StringComparison ignore = StringComparison.OrdinalIgnoreCase;
        var sep = Path.DirectorySeparatorChar;
        if ((output + sep).StartsWith(source + sep, ignore) || (source + sep).StartsWith(output + sep, ignore))
            throw new ImportException("The new database can't go in the station's own folder. Pick another place, like C:\\ATS-next.");
        for (var d = output; d != null; d = Path.GetDirectoryName(d))
            if (Directory.Exists(Path.Combine(d, ".git")) || File.Exists(Path.Combine(d, ".git")))
                throw new ImportException($"{d} is a git folder. Student records must not go where they could be put on GitHub. Pick another place, like C:\\ATS-next.");
        var db = Path.Combine(output, DatabaseName);
        if (!File.Exists(db)) return;
        string? mode;
        // Read only, with no migrations: a live database isn't changed even to be turned down.
        try { using var cn = new SqliteConnection($"Data Source={db};Mode=ReadOnly;Pooling=False"); cn.Open(); mode = cn.Scalar("SELECT value FROM setting WHERE key = 'mode'") as string; }
        catch (SqliteException) { throw new ImportException($"{db} is not an ATS database, or another program has it open. Move or close it first."); }
        if (mode != "practice") throw new ImportException($"{db} is not a practice database, so it is not replaced.");
        // A practice one: opened as ATS opens it, which also folds in what its -wal file holds before it is backed up.
        try { using var cn = Database.Open(db); }
        catch (Exception e) when (e is SqliteException or InvalidOperationException) { throw new ImportException($"{db} couldn't be opened ({e.Message}). Move or close it first."); }
    }

    static ImportRun Finish(string output, ImportRun run, string? details)
    {
        File.WriteAllText(Path.Combine(output, ReportName), run.Report, new UTF8Encoding(true));
        var path = Path.Combine(output, PrivateName);
        File.Delete(path);
        if (details != null) File.WriteAllText(path, details, new UTF8Encoding(true));
        return run;
    }

    static StringBuilder Head(string source, Snapshot snap)
    {
        var sb = new StringBuilder().AppendLine("ATS import report").AppendLine($"Made {DateTime.Now:yyyy-MM-dd HH:mm} from {source}")
            .AppendLine("It has asset IDs, serials and counts, but no names or student IDs.").AppendLine();
        // Back up now doesn't copy these (Get-BackupFiles, 05-Backup.ps1).
        if (Path.GetFileName(source) is { Length: 15 } n && n[8] == '-' && n.Remove(8, 1).All(char.IsAsciiDigit))
            sb.AppendLine("NOTE: this is a backup folder. Backups leave out missing devices, audits, collection days, recycle lists,")
              .AppendLine("email settings and sign-in history. Import from the station's data folder to bring those over.").AppendLine();
        return sb;
    }

    static string Stopped(string source, Snapshot snap)
    {
        var sb = Head(source, snap).AppendLine("RESULT: STOPPED. Nothing was imported.").AppendLine()
            .AppendLine("The importer doesn't know these files, so it can't tell whether they matter:");
        foreach (var u in snap.Unknown) sb.AppendLine($"  {LegacyFiles.Shown(u)}");
        return sb.AppendLine().AppendLine("If one isn't the station's (a copy somebody made), move it out of the data folder, or run again with")
            .AppendLine("--leave-out \"its name\". If it is the station's, the importer has to learn it first.").ToString();
    }

    static string Describe(string source, Snapshot snap, LegacyRecords rec, Outcome outcome, List<Problem> problems, Comparison cmp)
    {
        var sb = Head(source, snap);
        var open = cmp.Checks.SelectMany(c => c.Differences).Count(d => !d.Explained);
        var fix = problems.Count(p => p.Severity == Severity.Fix);
        sb.AppendLine(outcome switch
        {
            Outcome.Match => "RESULT: MATCH. The new database agrees with the station.",
            Outcome.Different => $"RESULT: DIFFERENT. {open} difference(s) nobody has explained. Don't rely on this database.",
            _ => "RESULT: STOPPED. There is something in the records the importer doesn't understand. Don't rely on this database.",
        });
        if (fix > 0) sb.AppendLine($"{fix} thing(s) to settle in the station, listed below.");
        sb.AppendLine().AppendLine("Compared").AppendLine($"  {"",-28}{"Station",10}{"New",10}   Differences");
        foreach (var c in cmp.Checks)
        {
            var bad = c.Differences.Count(d => !d.Explained); var known = c.Differences.Count - bad;
            sb.AppendLine($"  {c.Topic,-28}{c.Station,10}{c.Database,10}   {(c.Differences.Count == 0 ? "none" : bad == 0 ? $"{known}, explained below" : $"{bad} NOT EXPLAINED{(known > 0 ? $", {known} explained" : "")}")}");
        }
        foreach (var c in cmp.Checks.Where(c => c.Differences.Exists(d => !d.Explained)))
        {
            var bad = c.Differences.Where(d => !d.Explained).ToList();
            sb.AppendLine().AppendLine($"Not explained: {c.Topic} ({bad.Count})");
            if (c.Private) { sb.AppendLine($"  Listed in {PrivateName}, because the details name students."); continue; }
            foreach (var d in bad.Take(200)) sb.AppendLine($"  {d.Key}: station {d.Station ?? "(nothing)"}, new {d.Database ?? "(nothing)"}");
            if (bad.Count > 200) sb.AppendLine($"  ... and {bad.Count - 200} more");
        }
        foreach (var (severity, title) in new[]
        {
            (Severity.Unknown, "Not understood: the importer has to learn these"),
            (Severity.Fix, "To settle in the station, then import again"),
            (Severity.Note, "Worth knowing: nothing to do, unless it surprises you"),
        })
        {
            var list = problems.Where(p => p.Severity == severity).ToList();
            if (list.Count == 0) continue;
            sb.AppendLine().AppendLine($"{title} ({list.Count})");
            foreach (var g in list.GroupBy(p => p.File))
            {
                foreach (var p in g.Take(200)) sb.AppendLine($"  {(p.File == "" ? "" : p.Line > 0 ? $"{p.File} line {p.Line}: " : $"{p.File}: ")}{p.Text}");
                if (g.Count() > 200) sb.AppendLine($"  ... and {g.Count() - 200} more in {g.Key}");
            }
        }
        sb.AppendLine().AppendLine($"Read: {string.Join(", ", rec.All.Select(f => $"{f.Name} ({f.Rows.Count})"))}");
        if (snap.Skipped.Count > 0) sb.AppendLine($"Left out on purpose (lists read again from Google and Jamf, sign-ins, locks, exports and reports, the Google client file): {string.Join(", ", snap.Skipped.Select(LegacyFiles.Shown))}");
        return sb.ToString();
    }

    static string? PrivateDetails(Comparison cmp)
    {
        var bad = cmp.Checks.Where(c => c.Private && c.Differences.Exists(d => !d.Explained)).ToList();
        if (bad.Count == 0) return null;
        var sb = new StringBuilder().AppendLine("PRIVATE: this names students. Don't send it to anyone, and delete it when you're done.");
        foreach (var c in bad)
        {
            sb.AppendLine().AppendLine(c.Topic);
            foreach (var d in c.Differences.Where(d => !d.Explained)) sb.AppendLine($"  {d.Key}: station {d.Station ?? "(nothing)"}, new {d.Database ?? "(nothing)"}");
        }
        return sb.ToString();
    }
}
