using System.Reflection;
using Ats.Core;
using Ats.Data.Import;

namespace Ats.Hub;

/// <summary>Made-up records (the station's own demo), imported fresh each time.</summary>
public static class Demo
{
    public static string Create(int port, bool schools = true, bool office = false)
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
        if (office) AddLoaners(data);
        ImportRun.Run(data, output);
        return Path.Combine(output, ImportRun.DatabaseName);
    }

    /// <summary>For a front office: three loaners, one of them late.</summary>
    static void AddLoaners(string data)
    {
        string[] pool = ["DEMO1023", "DEMO1024", "DEMO1025"];
        File.WriteAllLines(Path.Combine(data, "loaner-pool.csv"), ["AssetID,Serial,Action,School,TimestampUtc,Operator,Notes", .. pool.Select((a, i) => $"{a},DMX241{23 + i}{"XYZ"[i]},Added,,2026-11-05T12:00:00Z,demo,")]);
        File.WriteAllLines(Path.Combine(data, "loans.csv"), ["LoanId,Event,AssetID,Serial,StudentID,StudentName,DueUtc,TimestampUtc,Operator,Notes", "L1,Out,DEMO1025,DMX24125Z,9100006,Malik Thompson,2026-12-08T20:30:00Z,2026-12-07T13:00:00Z,demo,"]);
    }

    /// <summary>And two repairs, one ready to go back, and one missing.</summary>
    public static void OpenOffice(Station st)
    {
        if (st.Buildings() is [var first, ..]) st.WorkAt(first);
        st.StartRepair(st.Find("DEMO1003").Device!, "Will not charge");
        st.StartRepair(st.Find("DEMO1011").Device!, "Cracked screen");
        st.FinishRepair(st.OpenRepair(st.Find("DEMO1011").Device!)!.Id, "hold", "New screen");
        st.MarkMissing(st.Find("DEMO1007").Device!, "not seen since Friday");
        st.UseOffice("");
    }

    /// <summary>A saved Jamf copy with two iPads ATS hasn't: one tagged (can be added), one with no tag. Made-up serials.</summary>
    public static void Jamf(Station st)
    {
        var seen = st.Now.UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ssZ", System.Globalization.CultureInfo.InvariantCulture);
        st.SaveJamfCopy([new("mobiledevices", "901", "DMX29001A", "Demo iPad 1", "DEMO1090", "iPad (10th generation)", "18.2", true, true, seen, "North High", "Library", ""),
            new("mobiledevices", "902", "DMX29002B", "Demo iPad 2", "", "iPad (10th generation)", "18.2", true, true, seen, "", "", "")]);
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
