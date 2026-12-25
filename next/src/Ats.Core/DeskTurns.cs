using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace Ats.Core;

/// <summary>A front office Sheet one tech desk of the group connected. The others get its key, so any of them can take a turn with it.</summary>
public sealed record DeskSheet(string Sheet, string School, string Key, bool Gone = false);

/// <summary>
/// Which tech desk keeps each school's front office Sheet up to date. The desk that wrote the newest turn file for a Sheet
/// has the turn, and writes another every few minutes. When that stops, because the desk was turned off or lost the
/// internet, another desk that is on takes the turn after a while and carries on where the Sheet is: the front office then
/// gets IT's records afresh. Only the desk with the turn talks to the Sheet.
/// </summary>
public sealed class DeskTurns(IDeskFolder folder, Station st, Lock gate, byte[] groupKey, ISheets google, Func<string, byte[]?> sheetKey, Action<string, byte[]> keep)
{
    public TimeSpan Renew { get; init; } = TimeSpan.FromMinutes(3);
    /// <summary>A turn nobody said they still have for this long is free for another desk.</summary>
    public TimeSpan Expire { get; init; } = TimeSpan.FromMinutes(10);
    /// <summary>A desk that couldn't say it still has the turn stops well before another may take it.</summary>
    public TimeSpan Stop { get; init; } = TimeSpan.FromMinutes(6);
    /// <summary>A turn taken counts once it is clear no other desk took it at the same moment.</summary>
    public TimeSpan Settle { get; init; } = TimeSpan.FromSeconds(30);
    /// <summary>Whether Google Sheets is allowed on this desk: without that it can't take a turn.</summary>
    public Func<bool> CanSheets { get; init; } = () => true;
    /// <summary>The key of a Sheet the group let go of isn't kept.</summary>
    public Action<string> Forget { get; init; } = _ => { };
    /// <summary>How long this desk's turn files stay in the folder before they go to the trash.</summary>
    public TimeSpan Keep { get; init; } = TimeSpan.FromDays(3);
    DateTimeOffset _tidied = DateTimeOffset.MinValue;

    sealed record Mark(string Last = "", bool Retake = false, bool Leave = false);

    readonly DeskCipher _cipher = new(groupKey);
    readonly Dictionary<string, DeskSheet> _read = [];
    readonly Dictionary<string, DateTimeOffset> _held = [];
    readonly Dictionary<string, string> _problems = [];
    readonly Lock _mine = new();
    static readonly JsonSerializerOptions Json = new() { PropertyNamingPolicy = JsonNamingPolicy.CamelCase, Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping };

    static string Iso(DateTimeOffset t) => t.UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ss.fffZ", CultureInfo.InvariantCulture);
    static DateTimeOffset Time(string iso) => DateTimeOffset.Parse(iso, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal);
    static string Who(DeskFile f) => f.Name.Split('-')[1];
    static List<DeskFile> Sorted(IEnumerable<DeskFile> files) => [.. files.OrderBy(f => f.Created, StringComparer.Ordinal).ThenBy(f => f.Name, StringComparer.Ordinal)];

    /// <summary>Stands for the Sheet in file names, so the folder doesn't say which Sheets there are.</summary>
    string Tag(string sheet) => Convert.ToHexStringLower(HMACSHA256.HashData(groupKey, Encoding.UTF8.GetBytes("sheet|" + sheet)))[..16];

    /// <summary>Whether this desk has the turn with that Sheet now. Asked without the gate.</summary>
    public bool Holds(string sheet) { lock (_mine) return _held.TryGetValue(sheet, out var at) && st.Now - at < Stop; }

    /// <summary>The group's front office Sheets as last seen, and how many this desk has the turn for.</summary>
    public (int Known, int Held) Counts { get { List<string> held; lock (_mine) held = [.. _held.Keys]; return (_known, held.Count(Holds)); } }
    int _known;

    /// <summary>Why a turn couldn't be taken, for each Sheet that had a problem last time.</summary>
    public List<string> Problems { get { lock (_mine) return [.. _problems.Values]; } }

    Dictionary<string, Mark> Marks() { var t = st.DeskTurnMarks; return t == "" ? [] : JsonSerializer.Deserialize<Dictionary<string, Mark>>(t, Json)!; }
    void Save(string sheet, Func<Mark, Mark> change) { lock (gate) { var m = Marks(); m[sheet] = change(m.GetValueOrDefault(sheet) ?? new()); st.DeskTurnMarks = JsonSerializer.Serialize(m, Json); } }

    /// <summary>Connected at this desk: the group gets the key, and this desk has the turn.</summary>
    public async Task Connected(string sheet, string school, byte[] key)
    {
        string me; lock (gate) me = st.DeskMe;
        await Say(new(sheet, school, Convert.ToBase64String(key)), me);
        await Turn(sheet, me, hold: true);
    }

    /// <summary>Disconnected at this desk: every desk lets go of it.</summary>
    public async Task Disconnected(string sheet)
    {
        string me; lock (gate) me = st.DeskMe;
        lock (_mine) _held.Remove(sheet);
        // Said again next round when the folder can't be reached now.
        Save(sheet, m => m with { Leave = true });
        await Say(new(sheet, "", "", true), me);
        Save(sheet, m => m with { Leave = false });
    }

    async Task Say(DeskSheet d, string me)
    {
        var name = $"{Tag(d.Sheet)}-{me}-{DateTime.UtcNow.Ticks}.ats";
        var f = await folder.Write("sheet", me, name, _cipher.Lock("sheet/" + name, JsonSerializer.Serialize(d, Json)));
        _read[f.Id] = d;
    }

    async Task Turn(string sheet, string me, bool hold)
    {
        var name = $"{Tag(sheet)}-{me}-{DateTime.UtcNow.Ticks}.ats";
        var f = await folder.Write("turn", me, name, _cipher.Lock("turn/" + name, sheet));
        Save(sheet, m => m with { Last = f.Created });
        if (hold) lock (_mine) _held[sheet] = st.Now;
    }

    /// <summary>After each round of the desks that went well: says this desk still has its turns, and takes free ones.</summary>
    public async Task Round()
    {
        string me; List<Share> here; Dictionary<string, Mark> marks; List<string> schools;
        lock (gate) { if (!st.DeskOn || st.Office) return; me = st.DeskMe; here = [.. st.Shares().Where(s => s.It)]; marks = Marks(); schools = [.. st.Buildings()]; }

        var (files, now) = await folder.List("sheet", "");
        foreach (var f in files.Where(f => !_read.ContainsKey(f.Id)))
            _read[f.Id] = JsonSerializer.Deserialize<DeskSheet>(_cipher.Open("sheet/" + f.Name, await folder.Read(f))
                ?? throw new DeskException($"A file in the group's folder can't be read ({f.Name}): it was changed, or locked with another passphrase."), Json)!;
        var sheets = Sorted(files).Select(f => _read[f.Id]).GroupBy(d => d.Sheet).ToDictionary(g => g.Key, g => g.Last());

        // Connected here before this desk was in the group: the others get its key, and this desk keeps the turn it had.
        foreach (var s in here.Where(s => !sheets.ContainsKey(s.Sheet)))
            if (sheetKey(s.Sheet) is { } k) { await Connected(s.Sheet, s.School, k); sheets[s.Sheet] = new(s.Sheet, s.School, ""); }

        foreach (var (sheet, _) in marks.Where(m => m.Value.Leave && sheets.GetValueOrDefault(m.Key) is { Gone: false }))
        {
            await Disconnected(sheet); sheets[sheet] = sheets[sheet] with { Gone = true };
        }

        _known = sheets.Values.Count(d => !d.Gone);
        var turns = (await folder.List("turn", Iso(now - Expire - Expire))).Files;
        foreach (var d in sheets.Values)
        {
            if (d.Gone)
            {
                lock (_mine) _held.Remove(d.Sheet);
                bool left; lock (gate) { st.DropShare(d.Sheet); left = !st.Shares().Exists(s => s.Sheet == d.Sheet); }
                if (left && sheetKey(d.Sheet) != null) Forget(d.Sheet);
                continue;
            }
            if (d.Key != "" && sheetKey(d.Sheet) == null) keep(d.Sheet, Convert.FromBase64String(d.Key));
            var tag = Tag(d.Sheet) + "-";
            var all = Sorted(turns.Where(f => f.Name.StartsWith(tag, StringComparison.Ordinal)));
            var newest = all.LastOrDefault();
            var age = newest == null ? TimeSpan.MaxValue : now - Time(newest.Created);
            var mark = marks.GetValueOrDefault(d.Sheet) ?? new();
            var hasShare = here.Exists(s => s.Sheet == d.Sheet);
            var mine = newest != null && Who(newest) == me && age < Expire;
            bool holding; lock (_mine) holding = _held.ContainsKey(d.Sheet);
            try
            {
                if (mine && holding && !mark.Retake)
                {
                    if (age >= Renew) await Turn(d.Sheet, me, hold: true);
                }
                else if (mine)
                {
                    // Taken a moment ago: it counts once it is clear no other desk took it too.
                    if (age < Settle) continue;
                    if (mark.Retake || !hasShare)
                    {
                        await new SheetSync(google, st, gate, sheetKey).TakeTurn(d.School, d.Sheet);
                        Save(d.Sheet, m => m with { Retake = false });
                    }
                    lock (_mine) _held[d.Sheet] = st.Now - age;
                    if (age >= Renew) await Turn(d.Sheet, me, hold: true);
                }
                else if (newest != null && age < Expire)
                    lock (_mine) _held.Remove(d.Sheet);
                else
                {
                    lock (_mine) _held.Remove(d.Sheet);
                    if (sheetKey(d.Sheet) == null || !CanSheets() || !schools.Contains(d.School)) continue;
                    // Whose turn it was last: when another desk had it since, this desk's records of the Sheet are out of date.
                    // Turn files go to the trash after a few days: a turn older than that can't be told apart.
                    var wasMine = newest != null ? Who(newest) == me
                        : mark.Last != "" && Time(mark.Last) > now - Keep + TimeSpan.FromDays(1) && (await folder.List("turn", mark.Last)).Files.Where(f => f.Name.StartsWith(tag, StringComparison.Ordinal)).All(f => Who(f) == me);
                    if (!wasMine || !hasShare) Save(d.Sheet, m => m with { Retake = true });
                    await Turn(d.Sheet, me, hold: false);
                }
                lock (_mine) _problems.Remove(d.Sheet);
            }
            catch (Exception e) when (e is SheetException or RefusedException) { lock (_mine) _problems[d.Sheet] = $"Front office Sheet of {d.School}: {e.Message}"; }
        }
        // Once an hour, this desk's old turn files go to the trash: one every few minutes would fill the shared drive.
        if (_tidied <= now - TimeSpan.FromHours(1))
        {
            _tidied = now;
            try { foreach (var f in await folder.Mine("turn", me, Iso(now - Keep), 200)) await folder.Trash(f); lock (_mine) _problems.Remove("\0tidy"); }
            catch (DeskException e) when (!e.Offline) { lock (_mine) _problems["\0tidy"] = $"Old turn files can't be moved to the trash ({e.Message})."; }
        }
    }
}
