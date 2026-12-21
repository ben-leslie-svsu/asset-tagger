using System.Diagnostics;
using System.Text.Json;
using Ats.Data.Import;

namespace Ats.Data.Tests;

/// <summary>Skipped where there is no PowerShell. Windows always has one.</summary>
public sealed class PowerShellTheoryAttribute : TheoryAttribute
{
    public static readonly string? Exe = Find();
    public PowerShellTheoryAttribute() { if (Exe == null) Skip = "No PowerShell here (set ATS_PWSH to its path)."; }

    static string? Find()
    {
        if (Environment.GetEnvironmentVariable("ATS_PWSH") is { Length: > 0 } p) return p;
        return (Environment.GetEnvironmentVariable("PATH") ?? "").Split(Path.PathSeparator)
            .SelectMany(d => new[] { "powershell.exe", "pwsh", "pwsh.exe" }.Select(n => Path.Combine(d, n))).FirstOrDefault(File.Exists);
    }
}

/// <summary>StationView agrees with the station's own code, run on the same records.</summary>
public class StationViewTests
{
    [PowerShellTheory]
    [InlineData(0), InlineData(1), InlineData(2), InlineData(3), InlineData(4), InlineData(5)]
    public void Agrees_with_the_stations_own_code(int seed)
    {
        using var tmp = new TempFolder();
        var data = tmp.Sub("data");
        if (seed == 0) TempFolder.Copy(Repo.DemoData, data); else new MessyRecords(seed).Write(data);
        var real = RunStation(data, tmp.Sub("out"));
        var v = new StationView(new LegacyRecords(Snapshot.Take(data, tmp.Sub("snap"))));

        Same(real, "Tags", v.TagSerial.Select(p => (p.Key, p.Value.Trim())));
        Same(real, "Holders", v.Issued.Select(p => (p.Key, p.Value.StudentId)));
        Same(real, "Loans", v.Loans.Select(p => (p.Key, $"{p.Value.StudentId}|{p.Value.DueUtc}")));
        Same(real, "Conditions", v.TagSerial.Keys.Select(a => (a, v.ConditionOf(a))).Where(p => p.Item2 != ""));
        Same(real, "Spares", v.TagSerial.Keys.Where(a => v.Returned.Contains(a) && !v.Issued.ContainsKey(a)).Select(a => (a, "spare")));
        Same(real, "Flags", v.Flagged.Select(p => (p.Key, p.Value)));
        Same(real, "Loaners", v.LoanerPool.Select(p => (p.Key, p.Value)));
        Same(real, "Missing", v.Missing.Select(a => (a, "missing")));
        Same(real, "Carts", v.CartByAsset.Where(p => v.Carts.ContainsKey(p.Value.CartId)).Select(p => (p.Key, $"{p.Value.CartId}|{p.Value.Slot}")));
        Same(real, "Buildings", v.TagSerial.Keys.Select(a => (a, v.SchoolOf(a))).Where(p => p.Item2 != ""));
        Same(real, "Types", v.TagSerial.Keys.Select(a => (a, v.TypeOf(a))));
        Same(real, "Repairs", v.Repairs.Select(p => (p.Key, $"{p.Value.AssetId}|{p.Value.State}|{p.Value.Ticket}|{p.Value.Problem}|{p.Value.Loaner}|{p.Value.LoanerBack}|{p.Value.Warranty}|{p.Value.Open}")));
        Same(real, "Students", v.Students.Select(p => (p.Key, $"{p.Value.Name}|{p.Value.Grade}|{p.Value.Homeroom}|{p.Value.Email}|{p.Value.Ou}")));
        Same(real, "Staff", v.Staff.Select(p => (p.Key, $"{p.Value.Name}|{p.Value.Homeroom}")));
        Same(real, "NoDevice", v.NoDevice.Select(p => (p.Key, p.Value)));
        Same(real, "CartList", v.Carts.Select(p => (p.Key, $"{p.Value.Name}|{p.Value.School}|{p.Value.Ou}|{p.Value.Slots}")));
        Same(real, "Pool", v.Pool.Select((a, i) => (a, $"{i + 1}")));
        Same(real, "Next", v.NextId == "" ? [] : [("next", v.NextId)]);
        Same(real, "Old", v.OldByAsset.Select(a => (a, "asset")).Concat(v.OldBySerial.Select(s => ("serial " + s, "serial"))));
        Same(real, "FollowUps", v.FollowUps.Select(k => (k, "")));
        Same(real, "Google", v.GooglePending.Select(a => (a, "")));
        Same(real, "SolarWinds", v.SolarWindsPending.Select(a => (a, "")));
        if (seed > 0) foreach (var topic in new[] { "Holders", "Loans", "Conditions", "Carts", "Repairs", "Missing", "Loaners", "Google" }) Assert.NotEmpty(real[topic]);
    }

    static void Same(Dictionary<string, Dictionary<string, string>> real, string topic, IEnumerable<(string, string)> ours)
    {
        static string[] Lines(IEnumerable<(string K, string V)> x) => [.. x.Select(p => $"{p.K.ToUpperInvariant()} = {p.V}").Order(StringComparer.Ordinal)];
        Assert.Equal(Lines(real[topic].Select(p => (p.Key, p.Value))), Lines(ours));
    }

    static Dictionary<string, Dictionary<string, string>> RunStation(string data, string folder)
    {
        var json = Path.Combine(folder, "view.json");
        var psi = new ProcessStartInfo(PowerShellTheoryAttribute.Exe!) { RedirectStandardError = true, RedirectStandardOutput = true };
        foreach (var a in new[] { "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", Path.Combine(Repo.Root, "next", "tests", "station-view", "Get-StationView.ps1"), "-Station", Repo.Root, "-Data", data, "-Out", json }) psi.ArgumentList.Add(a);
        using var p = Process.Start(psi)!;
        var text = p.StandardOutput.ReadToEndAsync(); var err = p.StandardError.ReadToEnd();
        p.WaitForExit();
        Assert.True(p.ExitCode == 0 && File.Exists(json), err + text.Result);
        return JsonSerializer.Deserialize<Dictionary<string, Dictionary<string, string>>>(File.ReadAllText(json))!;
    }
}
