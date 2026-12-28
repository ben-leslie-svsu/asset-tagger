using Ats.Core;

namespace Ats.Hub;

/// <summary>
/// Puts the hand-outs and check-ins done here into the old station's shared Sheet (Station.OldStation.cs), as rows the old
/// station reads like a front office's: Key, this station's name, and the record line encrypted with the Sheet's passphrase. The
/// line follows the tab's own columns. A row is only ever added; one sent twice (Google answered too late) has the same Key, and
/// the old station adds it once. Google is only talked to with the gate open.
/// </summary>
sealed class OldStationSender(Station st, Lock gate, GoogleSheets sheets, SheetKeys keys) : IDisposable
{
    static readonly TimeSpan Every = TimeSpan.FromMinutes(1), Soon = TimeSpan.FromSeconds(3);
    readonly SemaphoreSlim _one = new(1, 1);
    Timer? _timer;
    string _checked = "";
    readonly Dictionary<string, string[]> _columns = [];

    public string Problem { get; private set; } = "";
    public bool Offline { get; private set; }

    /// <summary>Where the key is kept (SheetKeys), apart from the front office Sheets'.</summary>
    public static string KeyName(string sheet) => "old-station:" + sheet;

    /// <summary>The station's name in the Sheet's Station column.</summary>
    public static string Name(Station st) => $"ATS-Next {st.Name}".Trim();

    public void Start() => _timer = new(async _ => await Round(), null, Soon, Every);
    public void Dispose() => _timer?.Dispose();
    public void Poke() => _timer?.Change(Soon, Every);
    /// <summary>Connected or disconnected: the Sheet is checked again, and its columns read again.</summary>
    public void Reset() { _checked = ""; _columns.Clear(); (Problem, Offline) = ("", false); }

    /// <summary>Checks a passphrase against the Sheet, as the old station does: the _ats tab holds the check value.</summary>
    public async Task<string?> Refused(string sheet, OldSheetCipher cipher)
    {
        if (!(await sheets.Tabs(sheet)).Contains("_ats")) return "That Sheet isn't the old station's shared Sheet: it has no _ats tab. Copy the link from the old station (Setup, Station settings, Office and sharing).";
        var top = await sheets.Cells(sheet, "_ats", "A1:B1");
        var check = top.Count > 0 && top[0].Count > 1 ? top[0][1] : "";
        if (check == "") return "The old station hasn't started that Sheet yet. Turn sharing on at the old station first.";
        return check == cipher.Check() ? null : "That isn't the Sheet's passphrase. Type it exactly as on the old station.";
    }

    async Task Round()
    {
        if (!await _one.WaitAsync(0)) return;
        try
        {
            string sheet, name; List<OldRow> rows;
            lock (gate) { sheet = st.OldSheet; rows = sheet == "" ? [] : st.OldWaiting(); name = Name(st); }
            if (rows.Count == 0) { (Problem, Offline) = ("", false); return; }
            if (keys.Permission == "") { (Problem, Offline) = ("Google Sheets isn't allowed on this computer: Settings, Connections, Allow Google Sheets.", false); return; }
            if (keys.Key(KeyName(sheet)) is not { } key) { (Problem, Offline) = ("The passphrase for the old station's Sheet isn't on this computer. Disconnect, then connect again.", false); return; }
            var cipher = new OldSheetCipher(key);
            if (_checked != sheet)
            {
                if (await Refused(sheet, cipher) is { } no) { (Problem, Offline) = (no, false); return; }
                _checked = sheet; _columns.Clear();
            }
            var tabs = await sheets.Tabs(sheet);
            var problem = "";
            foreach (var group in rows.GroupBy(r => r.Tab))
            {
                var cols = await Columns(sheet, group.Key, tabs, cipher);
                if (cols == null) { problem = $"The old station's Sheet has no {group.Key} tab with its column names yet. It makes one at its next sync with a record of that kind."; continue; }
                var list = group.ToList();
                var lines = list.Select(r => OldSheetCipher.Line(cols.Select(c => r.Fields.GetValueOrDefault(c) ?? ""))).ToList();
                await sheets.AppendRows(sheet, group.Key, [.. lines.Select(l => new[] { cipher.RowKey(l), name, cipher.Lock(l) })]);
                lock (gate) st.OldSent(list.Select(r => r.Id));
            }
            (Problem, Offline) = (problem, false);
        }
        catch (SheetException e) { (Problem, Offline) = (e.Offline ? "Offline: the rows wait here and go when Google can be reached." : e.Message, e.Offline); }
        catch (Exception e) { (Problem, Offline) = ($"The old station's Sheet couldn't be sent to: {e.Message}", false); }
        finally { _one.Release(); }
    }

    /// <summary>The tab's columns, from its first row (Key, Station, Data, then the column names encrypted). Null when it has none yet.</summary>
    async Task<string[]?> Columns(string sheet, string tab, List<string> tabs, OldSheetCipher cipher)
    {
        if (_columns.TryGetValue(tab, out var known)) return known;
        if (!tabs.Contains(tab)) return null;
        var top = await sheets.Cells(sheet, tab, "A1:D1");
        if (top.Count == 0 || top[0].Count < 4 || top[0][0] != "Key" || cipher.Open(top[0][3]) is not { } header) return null;
        var cols = OldSheetCipher.Columns(header);
        // Without these the old station couldn't tell whose record it is.
        if (!cols.Contains("AssetID") || !cols.Contains("TimestampUtc")) return null;
        return _columns[tab] = cols;
    }
}
