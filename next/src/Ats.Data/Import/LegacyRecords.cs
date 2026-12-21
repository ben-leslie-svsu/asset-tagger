namespace Ats.Data.Import;

/// <summary>Every record file of a snapshot, read.</summary>
public sealed class LegacyRecords
{
    readonly Dictionary<string, CsvFile> _csv = new(StringComparer.OrdinalIgnoreCase);

    public LegacyConfig Config { get; }
    public IEnumerable<CsvFile> All => _csv.Values;
    public List<string> Reviewed { get; } = [];
    /// <summary>Collection days: file name and its JSON.</summary>
    public List<(string Name, string Json)> Collections { get; } = [];

    public LegacyRecords(Snapshot snap)
    {
        Config = snap.Config;
        foreach (var name in snap.Files)
        {
            var path = Path.Combine(snap.Folder, name);
            if (name.Equals(LegacyFiles.Reviewed, StringComparison.OrdinalIgnoreCase)) Reviewed.AddRange(System.IO.File.ReadLines(path).Where(l => l.Length > 0));
            else if (name.EndsWith(".json", StringComparison.OrdinalIgnoreCase)) Collections.Add((name, System.IO.File.ReadAllText(path)));
            else _csv[name] = CsvFile.Read(path, name);
        }
    }

    public List<CsvRow> Rows(string name) => _csv.TryGetValue(name, out var f) ? f.Rows : [];
    public CsvFile? File(string name) => _csv.GetValueOrDefault(name);
    public IEnumerable<CsvFile> InFolder(string folder) =>
        _csv.Values.Where(f => f.Name.StartsWith(folder + "/", StringComparison.OrdinalIgnoreCase));
}
