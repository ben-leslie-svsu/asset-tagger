using System.Text;

namespace Ats.Data.Import;

/// <summary>One row of an old CSV file. A column the file or row lacks reads as "".</summary>
public sealed class CsvRow(CsvFile file, int line, string raw, string[] fields)
{
    public CsvFile File { get; } = file;
    /// <summary>The line in the file it starts on (the header is line 1).</summary>
    public int Line { get; } = line;
    public string Raw { get; } = raw;
    public string[] Fields { get; } = fields;
    public string this[string column] => File.Columns.TryGetValue(column, out var i) && i < Fields.Length ? Fields[i] : "";
}

/// <summary>
/// An old CSV file, read by the same rules as the station (Csv.Parse in
/// 02b-Native.ps1), keeping each row's own text and line number.
/// </summary>
public sealed class CsvFile
{
    public string Name { get; }
    public string[] Header { get; private set; } = [];
    public string HeaderRaw { get; private set; } = "";
    public Dictionary<string, int> Columns { get; } = new(StringComparer.OrdinalIgnoreCase);
    public List<CsvRow> Rows { get; } = [];
    /// <summary>The row a quote opens in and never closes (everything after it is swallowed), or 0.</summary>
    public int UnclosedQuoteLine { get; private set; }

    CsvFile(string name) => Name = name;

    public static CsvFile Read(string path, string name)
    {
        using var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
        using var sr = new StreamReader(fs, Encoding.UTF8, true);
        return Parse(sr.ReadToEnd(), name);
    }

    enum At { Start, Quoted, AfterQuote, Plain }

    /// <param name="comma">What is between the fields. The station's own files always use a comma.</param>
    public static CsvFile Parse(string text, string name, char comma = ',')
    {
        var file = new CsvFile(name);
        var fields = new List<string>();
        var sb = new StringBuilder();
        var pend = new StringBuilder();
        var state = At.Start;
        var any = false;
        int i = text.StartsWith('\uFEFF') ? 1 : 0, start = i, line = 1, startLine = 1;

        void EndRow(int end)
        {
            if (any || sb.Length > 0 || fields.Count > 0)
            {
                fields.Add(sb.ToString());
                file.Add(startLine, text[start..end], [.. fields]);
            }
            fields.Clear(); sb.Clear(); pend.Clear(); any = false;
        }

        while (i < text.Length)
        {
            var c = text[i];
            if (state == At.Quoted)
            {
                if (c == '"')
                {
                    if (i + 1 < text.Length && text[i + 1] == '"') { sb.Append('"'); i += 2; continue; }
                    state = At.AfterQuote; pend.Clear(); i++; continue;
                }
                if (c == '\n' || (c == '\r' && !(i + 1 < text.Length && text[i + 1] == '\n'))) line++;
                sb.Append(c); i++; continue;
            }
            if (c == comma) { fields.Add(sb.ToString()); sb.Clear(); pend.Clear(); any = true; state = At.Start; i++; continue; }
            if (c is '\r' or '\n')
            {
                EndRow(i);
                if (c == '\r' && i + 1 < text.Length && text[i + 1] == '\n') i++;
                i++; line++; start = i; startLine = line; state = At.Start;
                continue;
            }
            if (state == At.Start)
            {
                if (c is ' ' or '\t') { i++; continue; }
                any = true;
                if (c == '"') { state = At.Quoted; i++; continue; }
            }
            else if (state == At.AfterQuote)
            {
                if (c is ' ' or '\t') { pend.Append(c); i++; continue; }
                sb.Append(pend); pend.Clear();
            }
            state = At.Plain; sb.Append(c); any = true; i++;
        }
        if (state == At.Quoted) file.UnclosedQuoteLine = startLine;
        EndRow(text.Length);
        return file;
    }

    void Add(int line, string raw, string[] fields)
    {
        if (Header.Length > 0) { Rows.Add(new CsvRow(this, line, raw, fields)); return; }
        Header = fields; HeaderRaw = raw;
        for (var c = 0; c < fields.Length; c++) Columns.TryAdd(fields[c], c);
    }
}
