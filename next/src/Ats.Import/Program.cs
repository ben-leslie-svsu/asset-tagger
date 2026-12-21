using Ats.Data.Import;

// ats-import --from <data folder> --to <folder> [--leave-out <file>]...
// With no options it asks, and waits at the end so a double-clicked window can be read.
string? from = null, to = null;
var leaveOut = new List<string>();
for (var i = 0; i < args.Length; i++)
{
    var value = i + 1 < args.Length ? args[i + 1] : null;
    switch (args[i])
    {
        case "--from" when value != null: from = value; i++; break;
        case "--to" when value != null: to = value; i++; break;
        case "--leave-out" when value != null: leaveOut.Add(value.Replace('\\', '/')); i++; break;
        default:
            Console.WriteLine("ats-import --from <the station's data folder> --to <a folder for the new database> [--leave-out <file>]");
            return 2;
    }
}
var ask = args.Length == 0;
var code = 2;
try
{
    if (ask)
    {
        Console.WriteLine("ATS import: a PRACTICE copy of the station's records in the new database.");
        Console.WriteLine("The station's own files are only read. You can keep using the station.\n");
    }
    from ??= Ask("The station's data folder (for example C:\\ATS\\data): ", null);
    to ??= Ask("Where to put the new database [C:\\ATS-next]: ", "C:\\ATS-next");
    var run = ImportRun.Run(from, to, leaveOut);
    Console.WriteLine();
    Console.WriteLine(run.Report);
    Console.WriteLine($"Saved in {Path.GetFullPath(to)}: {ImportRun.ReportName}{(run.Outcome == Outcome.Stopped && run.Checks.Count == 0 ? "" : $" and {ImportRun.DatabaseName}")}");
    code = run.Outcome switch { Outcome.Match => 0, Outcome.Different => 1, _ => 2 };
}
catch (ImportException e) { Console.WriteLine($"\n{e.Message}"); }
catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Console.WriteLine($"\nA file can't be read or saved: {e.Message}"); }
if (ask) { Console.WriteLine("\nPress Enter to close."); Console.ReadLine(); }
return code;

static string Ask(string question, string? fallback)
{
    while (true)
    {
        Console.Write(question);
        var s = Console.ReadLine() ?? throw new ImportException("No folder given.");
        s = s.Trim().Trim('"');
        if (s != "") return s;
        if (fallback != null) return fallback;
    }
}
