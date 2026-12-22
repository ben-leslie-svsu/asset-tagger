using System.Reflection;
using Ats.Data.Import;

namespace Ats.Hub;

/// <summary>Made-up records (the station's own demo), imported fresh each time.</summary>
public static class Demo
{
    public static string Create(int port, bool schools = true)
    {
        var root = Path.Combine(Path.GetTempPath(), $"ats-demo-{Environment.UserName}-{port}");
        var data = Path.Combine(root, "data"); var output = Path.Combine(root, "new");
        foreach (var d in new[] { data, output }) { if (Directory.Exists(d)) Directory.Delete(d, true); Directory.CreateDirectory(d); }
        var asm = Assembly.GetExecutingAssembly();
        foreach (var name in asm.GetManifestResourceNames().Where(n => n.StartsWith("demo/", StringComparison.Ordinal)))
        {
            using var from = asm.GetManifestResourceStream(name)!;
            using var to = File.Create(Path.Combine(data, name[5..]));
            from.CopyTo(to);
        }
        if (schools) AddSchools(data);
        ImportRun.Run(data, output);
        return Path.Combine(output, ImportRun.DatabaseName);
    }

    /// <summary>Two schools: the last four students are at the second one, with their devices and two spares.</summary>
    static void AddSchools(string data)
    {
        const string north = "North High", south = "South High";
        File.WriteAllLines(Path.Combine(data, "schools.csv"), ["School,Grade,OU", $"{north},,/Students/{north}", $"{south},,/Students/{south}"]);
        var students = Path.Combine(data, "students.csv"); var lines = File.ReadAllLines(students);
        File.WriteAllLines(students, lines.Select((l, i) => i == 0 ? l + ",OU" : l.Trim() == "" ? l : $"{l},/Students/{(i > lines.Length - 5 ? south : north)}"));
        string[] there = ["DEMO1012", "DEMO1013", "DEMO1014", "DEMO1015", "DEMO1021", "DEMO1022"];
        File.WriteAllLines(Path.Combine(data, "device-staging.csv"), ["AssetID,Serial,School,TimestampUtc,Operator",
            .. File.ReadLines(Path.Combine(data, "assignments.csv")).Skip(1).Select(l => l.Split(',')).Where(c => c.Length > 1).Select(c => $"{c[0]},{c[1]},{(there.Contains(c[0].Trim('"')) ? south : north)},2026-11-03T12:00:00Z,demo")]);
    }
}
