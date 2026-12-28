using System.Diagnostics;
using System.Globalization;
using System.IO.Compression;
using System.Text.Json;
using System.Text.RegularExpressions;
using Ats.Core;

namespace Ats.Hub;

/// <summary>
/// Prints Brother labels through ats-print.exe, a 32-bit helper beside ats.exe: Brother's b-PAC only works in a 32-bit program.
/// With made-up records nothing is ever sent to a printer.
/// </summary>
public sealed partial class Labels(bool demo, IReadOnlyList<string> folders)
{
    /// <summary>
    /// A Brother template in a templates folder ATS looks in. Path: as it goes in Settings (inside its folder, like
    /// templates\Brother\label.lbx). Tape and Length in mm. Objects: the names its text and barcodes can be filled in by.
    /// </summary>
    public sealed record Template(string Path, string Name, string Folder, int Tape, int Length, List<string> Objects);

    [GeneratedRegex("objectName=\"([^\"]*)\"")] private static partial Regex ObjectName();
    [GeneratedRegex("<style:paper [^>]*\\bwidth=\"([\\d.]+)pt\"[^>]*\\bheight=\"([\\d.]+)pt\"")] private static partial Regex Paper();

    /// <summary>The templates ATS can find by a short name: in a templates folder beside the database, or in the station's folder. The first of a name is the one used.</summary>
    public List<Template> Templates()
    {
        var found = new Dictionary<string, Template>(StringComparer.OrdinalIgnoreCase);
        foreach (var folder in folders.Distinct(StringComparer.OrdinalIgnoreCase))
        {
            var root = Path.Combine(folder, "templates");
            if (!Directory.Exists(root)) continue;
            IEnumerable<string> files;
            try { files = Directory.EnumerateFiles(root, "*.lbx", SearchOption.AllDirectories).Order(StringComparer.OrdinalIgnoreCase).ToList(); }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { continue; }
            foreach (var file in files)
            {
                var path = Path.GetRelativePath(folder, file);
                if (!found.ContainsKey(path)) found[path] = Read(path, file, folder);
            }
        }
        return [.. found.Values];
    }

    /// <summary>Where Choose a file... opens: the first templates\Brother there is, else the first templates folder.</summary>
    public string? PickFolder()
    {
        var all = folders.Distinct(StringComparer.OrdinalIgnoreCase).ToList();
        return all.Select(f => Path.Combine(f, "templates", "Brother")).FirstOrDefault(Directory.Exists)
            ?? all.Select(f => Path.Combine(f, "templates")).FirstOrDefault(Directory.Exists);
    }

    /// <summary>A picked file as it goes in Settings: inside a folder ATS looks in, the short path (templates\Brother\x.lbx); anywhere else, the full path.</summary>
    public string Setting(string file)
    {
        var full = Path.GetFullPath(file);
        foreach (var f in folders.Distinct(StringComparer.OrdinalIgnoreCase))
        {
            var rel = Path.GetRelativePath(Path.GetFullPath(f), full);
            if (rel != full && !rel.StartsWith("..", StringComparison.Ordinal) && !Path.IsPathRooted(rel)) return rel;
        }
        return full;
    }

    /// <summary>The file a template setting names. A short path is looked for in each folder in turn; a leading \ (typed by mistake) is ignored, since a template is never at the top of a drive.</summary>
    public string Find(string setting)
    {
        if (Path.IsPathFullyQualified(setting)) return setting;
        var rel = setting.TrimStart('\\', '/');
        return folders.Select(f => Path.Combine(f, rel)).FirstOrDefault(File.Exists) ?? "";
    }

    static Template Read(string path, string file, string folder)
    {
        static int Mm(string pt) => (int)Math.Round(double.Parse(pt, CultureInfo.InvariantCulture) * 25.4 / 72);
        try
        {
            using var zip = ZipFile.OpenRead(file);
            using var r = new StreamReader(zip.GetEntry("label.xml")!.Open());
            var xml = r.ReadToEnd();
            var paper = Paper().Match(xml);
            var (w, h) = paper.Success ? (Mm(paper.Groups[1].Value), Mm(paper.Groups[2].Value)) : (0, 0);
            return new(path, Path.GetFileNameWithoutExtension(file), folder, Math.Min(w, h), Math.Max(w, h), [.. ObjectName().Matches(xml).Select(m => m.Groups[1].Value).Where(n => n != "").Distinct()]);
        }
        // Not one Brother's P-touch Editor made, or damaged: it is listed, and printing it says what is wrong.
        catch (Exception e) when (e is IOException or InvalidDataException or NullReferenceException or FormatException or UnauthorizedAccessException) { return new(path, Path.GetFileNameWithoutExtension(file), folder, 0, 0, []); }
    }

    public sealed record Job(string Template, string Printer, int Copies, Dictionary<string, string> Fields, bool Optional = false);
    public sealed record Outcome(bool Ok, string Error, int Copies);

    static readonly string Helper = Path.Combine(AppContext.BaseDirectory, "ats-print.exe");

    /// <summary>The job for one label, or why there can't be one.</summary>
    public (Job? Job, string Error) For(Settings s, string asset, string serial)
    {
        if (s.LabelTemplate == "") return (null, "No label template is set. Pick one in Settings, Labels.");
        var path = Find(s.LabelTemplate);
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
        var path = Find(s.NameLabelTemplate);
        if (!demo && !File.Exists(path)) return (null, $"The name label template {s.NameLabelTemplate} isn't there. Check Settings, Labels, or print these on paper.");
        return (new(path, s.LabelPrinter, l.Copies, new() { ["StudentName"] = l.Name, ["StudentID"] = l.Id, ["StudentIDBarcode"] = l.Id }, Optional: true), "");
    }

    public async Task<Outcome> Print(Job job)
    {
        if (demo) return new(true, "", job.Copies);
        var (ok, _, error) = await Run(["print"], JsonSerializer.Serialize(job));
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
