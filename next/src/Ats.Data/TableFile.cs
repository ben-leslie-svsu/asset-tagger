using System.Globalization;
using System.IO.Compression;
using System.Text;
using System.Xml;
using System.Xml.Linq;
using Ats.Data.Import;

namespace Ats.Data;

/// <summary>A list somebody exported from another system: CSV, text, or an Excel workbook (Read-TabularFile, 06-AssetImport.ps1).</summary>
public sealed record TableFile(IReadOnlyList<string> Columns, IReadOnlyList<string[]> Rows)
{
    const long Most = 200_000_000;

    public string Name { get; private init; } = "";
    /// <summary>Which row of the sheet each row is, where the heading is row 1.</summary>
    IReadOnlyList<int> Lines { get; init; } = [];
    public int Line(int row) => row < Lines.Count ? Lines[row] : row + 2;

    /// <summary>The column with this name in a row, or "".</summary>
    public string Cell(string[] row, string column) => column != "" && Columns.ToList().FindIndex(c => c.Equals(column, StringComparison.OrdinalIgnoreCase)) is >= 0 and var i && i < row.Length ? row[i].Trim() : "";

    public static TableFile Read(string name, byte[] bytes)
    {
        var rows = bytes.AsSpan().StartsWith("PK"u8) ? Excel(bytes)
            : bytes.AsSpan().StartsWith((ReadOnlySpan<byte>)[0xD0, 0xCF, 0x11, 0xE0]) ? throw new InvalidDataException($"{name} is an older Excel file (.xls). In Excel, save it as .xlsx or CSV and import that.")
            : Delimited(bytes, name);
        rows.RemoveAll(r => r.Cells.All(c => c.Trim() == ""));
        if (rows.Count < 2) throw new InvalidDataException($"{name} needs a row of column names and at least one row under it.");
        // Two columns with one name, or none, are told apart.
        var seen = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
        var columns = rows[0].Cells.Select((c, i) => c.Trim() == "" ? $"Column {i + 1}" : c.Trim()).Select(c => (seen[c] = seen.GetValueOrDefault(c) + 1) is > 1 and var n ? $"{c} ({n})" : c).ToList();
        return new(columns, rows.Skip(1).Select(r => r.Cells).ToList()) { Name = name, Lines = rows.Skip(1).Select(r => r.Line).ToList() };
    }

    static List<(int Line, string[] Cells)> Delimited(byte[] bytes, string name)
    {
        var text = Decode(bytes);
        var first = text.TrimStart('\uFEFF', '\r', '\n').Split('\n')[0];
        var comma = new[] { ',', '\t', ';', '|' }.MaxBy(c => first.Count(x => x == c));
        var file = CsvFile.Parse(text, name, comma);
        if (file.UnclosedQuoteLine > 0) throw new InvalidDataException($"{name}: a quote on line {file.UnclosedQuoteLine} is never closed, so the rows after it can't be read. Fix that line and try again.");
        // A cell with line breaks in it is still one row of the sheet.
        var more = file.HeaderRaw.Count(c => c == '\n');
        return [(1, file.Header), .. file.Rows.Select(r => { var at = r.Line - more; more += r.Raw.Count(c => c == '\n'); return (at, r.Fields); })];
    }

    /// <summary>Exports often don't say how they are written: UTF-8 if it can be, and Windows' own otherwise.</summary>
    static string Decode(byte[] b)
    {
        if (b is [0xFF, 0xFE, ..]) return Encoding.Unicode.GetString(b);
        if (b is [0xFE, 0xFF, ..]) return Encoding.BigEndianUnicode.GetString(b);
        try { return new UTF8Encoding(false, true).GetString(b); }
        catch (DecoderFallbackException) { return CodePagesEncodingProvider.Instance.GetEncoding(1252)!.GetString(b); }
    }

    /// <summary>The first sheet's values.</summary>
    static List<(int Line, string[] Cells)> Excel(byte[] bytes)
    {
        try
        {
            using var zip = new ZipArchive(new MemoryStream(bytes));
            XDocument? Part(string path)
            {
                if (zip.GetEntry(path.TrimStart('/')) is not { } e) return null;
                if (e.Length > Most) throw new InvalidDataException("The workbook is too big to read. Save the sheet as CSV and import that.");
                using var x = XmlReader.Create(e.Open(), new XmlReaderSettings { DtdProcessing = DtdProcessing.Prohibit, MaxCharactersInDocument = Most });
                return XDocument.Load(x);
            }
            XNamespace m = "http://schemas.openxmlformats.org/spreadsheetml/2006/main", r = "http://schemas.openxmlformats.org/officeDocument/2006/relationships";
            var book = Part("xl/workbook.xml") ?? throw new InvalidDataException("This is not an Excel workbook that can be read. Save the sheet as CSV and import that.");
            var link = book.Descendants(m + "sheet").First().Attribute(r + "id")?.Value;
            var target = Part("xl/_rels/workbook.xml.rels")!.Root!.Elements().First(e => e.Attribute("Id")?.Value == link).Attribute("Target")!.Value;
            var sheet = Part(target.StartsWith('/') ? target : "xl/" + target) ?? throw new InvalidDataException("The first sheet can't be read. Save it as CSV and import that.");
            static string Words(XElement e, XNamespace m) => string.Concat(e.Descendants(m + "t").Where(t => t.Ancestors(m + "rPh").FirstOrDefault() == null).Select(t => t.Value));
            var shared = Part("xl/sharedStrings.xml")?.Root!.Elements(m + "si").Select(e => Words(e, m)).ToList() ?? [];

            var rows = new List<(int Line, string[] Cells)>();
            foreach (var row in sheet.Descendants(m + "row"))
            {
                var cells = new List<string>();
                foreach (var c in row.Elements(m + "c"))
                {
                    // "BC12" is column 55: the empty ones before it aren't in the file.
                    var at = c.Attribute("r")?.Value is { } place ? place.TakeWhile(char.IsAsciiLetter).Aggregate(0, (n, ch) => n * 26 + (char.ToUpperInvariant(ch) - 'A' + 1)) - 1 : cells.Count;
                    if (at is < 0 or > 16384) continue;
                    while (cells.Count < at) cells.Add("");
                    var v = c.Element(m + "v")?.Value ?? "";
                    cells.Add(c.Attribute("t")?.Value switch
                    {
                        "s" => int.TryParse(v, out var i) && i < shared.Count ? shared[i] : "",
                        "inlineStr" => Words(c, m), "str" => v, "b" => v == "1" ? "TRUE" : "FALSE", "e" => "",
                        // 100234 may be stored as 1.00234E5.
                        _ => double.TryParse(v, NumberStyles.Float, CultureInfo.InvariantCulture, out var d) && Math.Floor(d) == d && Math.Abs(d) < 1e15 ? ((long)d).ToString(CultureInfo.InvariantCulture) : v,
                    });
                }
                rows.Add((int.TryParse(row.Attribute("r")?.Value, out var line) ? line : rows.Count == 0 ? 1 : rows[^1].Line + 1, [.. cells]));
            }
            return rows;
        }
        catch (Exception e) when (e is XmlException or NullReferenceException or InvalidOperationException) { throw new InvalidDataException("This workbook can't be read. Save the sheet as CSV and import that."); }
    }
}
