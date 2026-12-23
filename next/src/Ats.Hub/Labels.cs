using System.Diagnostics;
using System.Text.Json;
using Ats.Core;

namespace Ats.Hub;

/// <summary>
/// Prints Brother labels through ats-print.exe, a 32-bit helper beside ats.exe: Brother's b-PAC only works in a 32-bit program.
/// With made-up records nothing is ever sent to a printer.
/// </summary>
public sealed class Labels(bool demo, IReadOnlyList<string> folders)
{
    public sealed record Job(string Template, string Printer, int Copies, Dictionary<string, string> Fields, bool Optional = false);
    public sealed record Outcome(bool Ok, string Error, int Copies);

    static readonly string Helper = Path.Combine(AppContext.BaseDirectory, "ats-print.exe");

    /// <summary>The job for one label, or why there can't be one.</summary>
    public (Job? Job, string Error) For(Settings s, string asset, string serial)
    {
        if (s.LabelTemplate == "") return (null, "No label template is set. Pick one in Settings, Labels.");
        var path = Path.IsPathRooted(s.LabelTemplate) ? s.LabelTemplate : folders.Select(f => Path.Combine(f, s.LabelTemplate)).FirstOrDefault(File.Exists) ?? "";
        if (!demo && !File.Exists(path)) return (null, $"The label template {s.LabelTemplate} isn't there. Check Settings, Labels.");
        var fields = new Dictionary<string, string>();
        void Put(string name, string value) { if (name != "") fields[name] = value; }
        Put(s.LabelAssetObject, asset); Put(s.LabelAssetBarcodeObject, asset); Put(s.LabelSerialObject, serial); Put(s.LabelSerialBarcodeObject, serial);
        if (fields.Count == 0) return (null, "The label has nothing on it. Name at least one template object in Settings, Labels.");
        return (new(path, s.LabelPrinter, s.LabelCopies, fields), "");
    }

    /// <summary>A name label on the Brother, with the hand-out label's design: whichever of StudentName, StudentID and
    /// StudentIDBarcode the template has. Nothing about it is recorded.</summary>
    public (Job? Job, string Error) ForName(Settings s, NameLabel l)
    {
        if (s.NameLabelTemplate == "") return (null, "No name label template is set. Pick one in Settings, Labels, or print these on paper.");
        var path = Path.IsPathRooted(s.NameLabelTemplate) ? s.NameLabelTemplate : folders.Select(f => Path.Combine(f, s.NameLabelTemplate)).FirstOrDefault(File.Exists) ?? "";
        if (!demo && !File.Exists(path)) return (null, $"The name label template {s.NameLabelTemplate} isn't there. Check Settings, Labels, or print these on paper.");
        return (new(path, s.LabelPrinter, l.Copies, new() { ["StudentName"] = l.Name, ["StudentID"] = l.Id, ["StudentIDBarcode"] = l.Id }, Optional: true), "");
    }

    public async Task<Outcome> Print(Job job)
    {
        if (demo) return new(true, "", job.Copies);
        var (ok, answer, error) = await Run(["print"], JsonSerializer.Serialize(job));
        return ok ? new(true, "", job.Copies) : new(false, error, job.Copies);
    }

    /// <summary>The printers b-PAC knows, and whether each is on.</summary>
    public async Task<object> Printers()
    {
        if (demo) return new { ok = true, printers = new[] { new { name = "Made-up label printer", online = true } } };
        var (ok, answer, error) = await Run(["printers"], "");
        return ok ? answer!.Value : new { ok = false, error };
    }

    static async Task<(bool Ok, JsonElement? Answer, string Error)> Run(string[] args, string input)
    {
        if (!File.Exists(Helper)) return (false, null, "ats-print.exe isn't beside ats.exe, so labels can't be printed. Copy the whole ATS folder again.");
        var info = new ProcessStartInfo(Helper) { RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true, UseShellExecute = false, CreateNoWindow = true };
        foreach (var a in args) info.ArgumentList.Add(a);
        using var p = Process.Start(info)!;
        await p.StandardInput.WriteAsync(input); p.StandardInput.Close();
        var read = p.StandardOutput.ReadToEndAsync();
        using var cut = new CancellationTokenSource(TimeSpan.FromSeconds(60));
        try { await p.WaitForExitAsync(cut.Token); }
        catch (OperationCanceledException) { p.Kill(true); return (false, null, "The label printer didn't answer within a minute. Check that it is on and has tape."); }
        try
        {
            var answer = JsonDocument.Parse(await read).RootElement.Clone();
            if (answer.TryGetProperty("ok", out var ok) && ok.ValueKind == JsonValueKind.True) return (true, answer, "");
            return (false, answer, answer.TryGetProperty("error", out var e) ? e.GetString() ?? "" : "The label wasn't printed.");
        }
        catch (JsonException) { return (false, null, "ats-print.exe gave an answer ATS can't read. The label wasn't printed."); }
    }
}
