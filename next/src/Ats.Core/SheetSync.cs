using System.Globalization;

namespace Ats.Core;

/// <summary>What is needed of Google Sheets. Each throws a SheetException when Google can't be reached, or says no.</summary>
public interface ISheets
{
    Task<List<string>> Tabs(string sheet);
    Task AddTabs(string sheet, IReadOnlyList<string> names);
    /// <summary>Columns A and B from that row down, as text. Nothing when the tab doesn't go that far.</summary>
    Task<List<(string A, string B)>> Read(string sheet, string tab, long from);
    Task Append(string sheet, string tab, IReadOnlyList<(string A, string B)> rows);
}

/// <summary>Offline: Google can't be reached now. Otherwise somebody has to do something about it.</summary>
public sealed class SheetException(string message, bool offline = false) : Exception(message) { public bool Offline => offline; }

/// <summary>
/// Carries rows between the records and the Sheet. Google is only talked to with the gate open, so a scan never waits for it.
/// Each side only ever adds to its own tab, a row number and what is locked beside it.
/// </summary>
public sealed class SheetSync(ISheets google, Station st, Lock gate, Func<string, byte[]?> keys)
{
    public const string AboutTab = "ATS";
    const string CheckName = "check";
    /// <summary>In one call, so one slow upload doesn't start over from the beginning.</summary>
    const int AtOnce = 40;

    /// <summary>
    /// The Sheet is looked at, set up when it is new, and connected. Returns the key to keep: the passphrase isn't kept.
    /// </summary>
    public async Task<(Result Result, byte[] Key)> Connect(string school, string sheet, string passphrase)
    {
        lock (gate) st.NeedShareable(school, sheet);
        if (passphrase.Trim().Length < 8) throw new RefusedException("The passphrase needs at least 8 characters. A few words together is best.");
        var key = await Task.Run(() => SheetCipher.KeyFrom(passphrase, sheet)); var check = new SheetCipher(key).Check();
        var tabs = await google.Tabs(sheet);
        if (tabs.Contains("_ats")) throw new RefusedException("That is the Sheet the current ATS uses. This version needs one of its own: make a new, empty Sheet and use its link.");
        bool Has(string tab) => tabs.Contains(tab, StringComparer.OrdinalIgnoreCase);
        var said = Has(AboutTab) ? (await google.Read(sheet, AboutTab, 1)).Find(r => r.A == CheckName).B ?? "" : "";
        if (said != "" && said != check) throw new RefusedException("That is not the passphrase this Sheet was set up with. Type it exactly as it was typed at the other computer.");
        var missing = new[] { AboutTab, Station.ItTab, Station.OfficeTab }.Where(t => !Has(t)).ToList();
        if (missing.Count > 0) await google.AddTabs(sheet, missing);
        if (said == "") await google.Append(sheet, AboutTab, [("This Sheet carries records between IT and a front office. ATS writes it, and it is encrypted.", ""), ("Please don't edit it, sort it or delete anything in it.", ""), (CheckName, check)]);
        var office = st.Office; var (mine, theirs) = office ? (Station.OfficeTab, Station.ItTab) : (Station.ItTab, Station.OfficeTab);
        var cipher = new SheetCipher(key); var outRows = Opened(cipher, mine, await google.Read(sheet, mine, 1)); var inRows = Opened(cipher, theirs, await google.Read(sheet, theirs, 1));
        lock (gate) return (st.ConnectShare(school, sheet, outRows, inRows), key);
    }

    /// <summary>This tech desk takes its turn with a Sheet another desk of the group set up, with the key that desk shared.</summary>
    public async Task TakeTurn(string school, string sheet)
    {
        var key = keys(sheet) ?? throw new SheetException("This desk doesn't have that Sheet's key.");
        var cipher = new SheetCipher(key);
        var tabs = await google.Tabs(sheet);
        bool Has(string tab) => tabs.Contains(tab, StringComparer.OrdinalIgnoreCase);
        if (!Has(AboutTab) || !Has(Station.ItTab) || !Has(Station.OfficeTab)) throw new SheetException("That Sheet isn't set up for ATS any more.");
        if ((await google.Read(sheet, AboutTab, 1)).Find(r => r.A == CheckName).B != cipher.Check()) throw new SheetException("The Sheet's passphrase isn't the one the other tech desk shared.");
        var outRows = Opened(cipher, Station.ItTab, await google.Read(sheet, Station.ItTab, 1)); var inRows = Opened(cipher, Station.OfficeTab, await google.Read(sheet, Station.OfficeTab, 1));
        lock (gate) st.TakeTurn(school, sheet, outRows, inRows);
    }

    static List<(long Seq, string? Body)> Opened(SheetCipher cipher, string tab, List<(string A, string B)> rows) => [.. rows.Where(r => Seq(r.A) > 0).Select(r => (Seq(r.A), cipher.Open(tab, Seq(r.A), r.B)))];

    static long Seq(string a) => long.TryParse(a, NumberStyles.None, CultureInfo.InvariantCulture, out var n) ? n : 0;
    static long Tail(List<(string A, string B)> rows) => rows.Count == 0 ? 0 : rows.Max(r => Seq(r.A));

    /// <summary>Reads what is new, does it, and sends what is new here.</summary>
    public async Task Once(long id)
    {
        Share s; SheetCipher cipher;
        lock (gate)
        {
            if (st.Shares().Find(x => x.Id == id) is not { Replaced: false } found) return;
            s = found; cipher = new(keys(s.Sheet) ?? throw new SheetException("The passphrase isn't on this computer any more. Disconnect the Sheet and connect it again."));
        }
        var (mine, theirs) = s.It ? (Station.ItTab, Station.OfficeTab) : (Station.OfficeTab, Station.ItTab);

        // Before anything is made to send: these records may be older than what is in the Sheet, after a backup was put back.
        bool first; lock (gate) first = !st.ShareChecked.Contains(id);
        if (first && !await Look()) return;

        // The last row read is read again: when it isn't there any more, somebody has been in the Sheet and all of it is read.
        var from = Math.Max(1, s.InRow); var rows = await google.Read(s.Sheet, theirs, from);
        if (s.InRow > 0 && (rows.Count == 0 || Seq(rows[0].A) != s.InSeq)) (from, rows) = (1, await google.Read(s.Sheet, theirs, 1));
        var read = Opened(cipher, theirs, rows);
        lock (gate)
        {
            // It may have been disconnected, or the records put back, meanwhile.
            if (st.Shares().Find(x => x.Id == id) is not { } now || now.Sheet != s.Sheet || now.InSeq != s.InSeq) return;
            st.ShareIncoming(id, read, from - 1 + rows.Count);
            id = st.Shares().Find(x => x.Sheet == s.Sheet)!.Id;
        }

        List<(long Seq, string Body)> rest;
        lock (gate) rest = st.ShareOutgoing(id);
        if (rest.Count > 0)
        {
            // It may have arrived last time, though Google's answer didn't.
            if (!first) { if (!await Look()) return; lock (gate) rest = st.ShareOutgoing(id); }
            foreach (var part in rest.Chunk(AtOnce))
            {
                await google.Append(s.Sheet, mine, [.. part.Select(r => ($"{r.Seq}", cipher.Lock(mine, r.Seq, r.Body)))]);
                // Put back meanwhile: what was sent is noticed as the end of the tab, next time.
                lock (gate) { if (!Still() || !st.ShareChecked.Contains(id)) return; st.ShareSent(id, part[^1].Seq); }
            }
        }
        lock (gate) if (Still()) st.ShareSynced(id);
        async Task<bool> Look()
        {
            var tail = Tail(await google.Read(s.Sheet, mine, 1));
            lock (gate) { if (!Still()) return false; st.ShareTail(id, tail); st.ShareChecked.Add(id); return true; }
        }
        bool Still() => st.Shares().Exists(x => x.Id == id && x.Sheet == s.Sheet);
    }
}
