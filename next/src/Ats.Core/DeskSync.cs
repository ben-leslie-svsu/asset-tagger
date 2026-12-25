using System.Globalization;
using System.IO.Compression;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace Ats.Core;

/// <summary>
/// The group's folder in the shared drive. Files are only ever added, never changed. A desk moves its own old files to
/// the trash once no desk needs them any more (a shared drive holds 400,000 items). Created is Drive's own time, the same
/// for every desk.
/// </summary>
public interface IDeskFolder
{
    /// <summary>The files of one kind (log, copy) made from that time on (ISO, or "" for all), and Drive's time now.</summary>
    Task<(List<DeskFile> Files, DateTimeOffset Now)> List(string kind, string from);
    Task<byte[]> Read(DeskFile file);
    Task<DeskFile> Write(string kind, string desk, string name, byte[] body);
    /// <summary>The oldest files of one kind this desk made before that time (ISO), at most max.</summary>
    Task<List<DeskFile>> Mine(string kind, string desk, string before, int max);
    /// <summary>Into the trash: only a file this desk made, that no desk needs any more.</summary>
    Task Trash(DeskFile file);
}

/// <summary>The folder can't be reached now, or said no.</summary>
public sealed class DeskException(string message, bool offline = false) : Exception(message) { public bool Offline => offline; }

/// <summary>What goes in the folder is compressed and encrypted with the group's passphrase, bound to its file name.</summary>
public sealed class DeskCipher
{
    const int Nonce = 12, Tag = 16;
    readonly byte[] _key;
    public DeskCipher(byte[] key) => _key = key.Length == 32 ? key : throw new RefusedException("The key to the group is damaged. Join it again.");

    /// <summary>Slow on purpose, so a passphrase can't be guessed quickly from a file.</summary>
    public static byte[] KeyFrom(string passphrase, string folder) => Rfc2898DeriveBytes.Pbkdf2(passphrase.Trim().Normalize(), Encoding.UTF8.GetBytes($"ATS desks|{folder}"), 600_000, HashAlgorithmName.SHA256, 32);

    public byte[] Lock(string name, string text)
    {
        using var packed = new MemoryStream();
        using (var gz = new GZipStream(packed, CompressionLevel.Optimal)) gz.Write(Encoding.UTF8.GetBytes(text));
        var plain = packed.ToArray(); var all = new byte[Nonce + plain.Length + Tag];
        RandomNumberGenerator.Fill(all.AsSpan(0, Nonce));
        using var aes = new AesGcm(_key, Tag);
        aes.Encrypt(all.AsSpan(0, Nonce), plain, all.AsSpan(Nonce, plain.Length), all.AsSpan(Nonce + plain.Length), Encoding.UTF8.GetBytes(name));
        return all;
    }

    /// <summary>Null when it was changed, renamed, or locked with another passphrase.</summary>
    public string? Open(string name, byte[] all)
    {
        if (all.Length < Nonce + Tag) return null;
        try
        {
            var plain = new byte[all.Length - Nonce - Tag];
            using var aes = new AesGcm(_key, Tag);
            aes.Decrypt(all.AsSpan(0, Nonce), all.AsSpan(Nonce, plain.Length), all.AsSpan(Nonce + plain.Length), plain, Encoding.UTF8.GetBytes(name));
            using var gz = new GZipStream(new MemoryStream(plain), CompressionMode.Decompress);
            using var sr = new StreamReader(gz, Encoding.UTF8);
            return sr.ReadToEnd();
        }
        catch (Exception e) when (e is CryptographicException or InvalidDataException) { return null; }
    }
}

/// <summary>
/// Carries cards between this desk and the group's folder. The records are only touched with the gate shut, and the
/// folder only talked to with it open, so a scan never waits for Drive.
/// </summary>
public sealed class DeskSync(IDeskFolder folder, Station st, Lock gate, byte[] key)
{
    /// <summary>A file is only taken in once it is this old by Drive's clock: one Drive lists late can't jump the queue.</summary>
    public TimeSpan Settle { get; init; } = TimeSpan.FromMinutes(2);
    /// <summary>How often a fresh copy of the whole records goes up, for a new desk to start from.</summary>
    public TimeSpan CopyEvery { get; init; } = TimeSpan.FromHours(24);
    /// <summary>How far back the folder is looked at again, for a file that turns up late.</summary>
    public TimeSpan LookBack { get; init; } = TimeSpan.FromHours(1);
    /// <summary>
    /// How long a desk's files stay in the folder once a copy of the records has them. A desk that was away longer starts
    /// again from the newest copy.
    /// </summary>
    public TimeSpan Keep { get; init; } = TimeSpan.FromDays(7);
    public TimeSpan TidyEvery { get; init; } = TimeSpan.FromHours(1);
    /// <summary>Why old files couldn't be moved to the trash last time, or "".</summary>
    public string TidyProblem { get; private set; } = "";

    readonly DeskCipher _cipher = new(key);
    static readonly JsonSerializerOptions Json = new() { PropertyNamingPolicy = JsonNamingPolicy.CamelCase, Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping };
    int _sent;
    bool _live;
    DeskFile? _copy; DateTimeOffset _tidied = DateTimeOffset.MinValue;
    readonly HashSet<string> _bad = [];

    static string Iso(DateTimeOffset t) => t.UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ss.fffZ", CultureInfo.InvariantCulture);
    static DateTimeOffset Time(string iso) => DateTimeOffset.Parse(iso, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal);
    static string CreatedOf(string order) => order.Split('|')[0];
    /// <summary>A copy's name says how far its records go: the time of the last file in it.</summary>
    static string CopyName(string me, string mark) => $"{me}-{DateTime.UtcNow.Ticks}-m{(mark == "" ? 0 : Time(CreatedOf(mark)).UtcTicks)}.ats";
    static DateTimeOffset CopyMark(DeskFile copy) => copy.Name.Split('-') is [.., var m] && m.StartsWith('m') && long.TryParse(m[1..^4], NumberStyles.None, CultureInfo.InvariantCulture, out var t) && t > 0
        ? new DateTimeOffset(t, TimeSpan.Zero) : DateTimeOffset.MinValue;

    /// <summary>One round: what was done here goes up, what the other desks did comes down and is done here.</summary>
    public async Task Once()
    {
        string me, mark, since; bool rebuild; List<(long Seq, DeskCard Card)> send; HashSet<string> seen;
        lock (gate)
        {
            if (!st.DeskOn) return;
            st.DeskSweep();
            (me, mark, since, rebuild, send, seen, _live) = (st.DeskMe, st.DeskMark, st.DeskSince, st.DeskNeedsRebuild, st.DeskToSend(), st.DeskSeen(), !st.Settings.Practice);
        }
        if (rebuild) { await Rebuild(); return; }
        if (send.Count > 0)
        {
            var name = $"{me}-{DateTime.UtcNow.Ticks}-{++_sent}.ats";
            var body = JsonSerializer.Serialize(new DeskBatch(1, me, [.. send.Select(s => s.Card)], _live), Json);
            await folder.Write("log", me, name, _cipher.Lock("log/" + name, body));
            lock (gate) st.DeskSent(send.Select(s => s.Seq), name);
        }
        var from = mark == "" ? "" : Iso(Time(CreatedOf(mark)) - LookBack);
        var (files, now) = await folder.List("log", from);
        // Away longer than files are kept: what this desk missed may be in the trash, and is in the newest copy.
        if (mark != "" && Time(CreatedOf(mark)) < now - Keep + TimeSpan.FromDays(1) && await NewestCopy(now) is { } newest && CopyMark(newest) > Time(CreatedOf(mark)))
        {
            lock (gate) st.DeskLate();
            await Rebuild(); return;
        }
        var ready = files.Where(f => Time(f.Created) <= now - Settle && !seen.Contains(f.Id)).OrderBy(f => f.Created, StringComparer.Ordinal).ThenBy(f => f.Name, StringComparer.Ordinal).ToList();
        // One that should have been done before what was done here already: the records are made again, in order.
        if (ready.Any(f => string.CompareOrdinal(f.Order, mark) <= 0 && string.CompareOrdinal(f.Order, since) > 0))
        {
            lock (gate) st.DeskLate();
            await Rebuild(); return;
        }
        ready = [.. ready.Where(f => string.CompareOrdinal(f.Order, mark) > 0)];
        var batches = new List<(DeskFile, DeskBatch)>();
        foreach (var f in ready) batches.Add((f, await Batch(f)));
        lock (gate) { st.DeskTakeIn(batches); st.DeskSynced(Iso(now), Desks(files, me)); }
        await MaybeCopy(now);
        await Tidy(now, me);
    }

    /// <summary>The newest copy of the records in the folder, looked for again only when the one known is a day old.</summary>
    async Task<DeskFile?> NewestCopy(DateTimeOffset now)
    {
        if (_copy != null && Time(_copy.Created) >= now - CopyEvery) return _copy;
        var (copies, _) = await folder.List("copy", "");
        return _copy = copies.OrderBy(c => c.Created, StringComparer.Ordinal).ThenBy(c => c.Name, StringComparer.Ordinal).LastOrDefault();
    }

    /// <summary>Once an hour: this desk's files that the newest copy has, and that are older than a week, go to the trash.</summary>
    async Task Tidy(DateTimeOffset now, string me)
    {
        if (_tidied > now - TidyEvery) return;
        _tidied = now;
        try
        {
            if (await NewestCopy(now) is not { } copy) return;
            if (CopyMark(copy) is var held && held > DateTimeOffset.MinValue)
                foreach (var f in await folder.Mine("log", me, Iso(new[] { held - TimeSpan.FromDays(1), now - Keep }.Min()), 100)) await folder.Trash(f);
            foreach (var f in await folder.Mine("copy", me, Iso(now - Keep), 20)) if (f.Id != copy.Id) await folder.Trash(f);
            TidyProblem = "";
        }
        catch (DeskException e) when (!e.Offline) { TidyProblem = $"Old files in the group's folder can't be moved to the trash ({e.Message}). The techs need to be content managers of the ATS-Next drive."; }
    }

    static int Desks(List<DeskFile> files, string me) => files.Select(f => f.Name.Split('-')[0]).Append(me).Distinct().Count();

    async Task<DeskBatch> Batch(DeskFile f)
    {
        var text = _cipher.Open("log/" + f.Name, await folder.Read(f));
        if (text == null)
        {
            // Once could be the internet. The second time it is the file: no desk can read it, and every desk goes on without it.
            if (_bad.Add(f.Id)) throw new DeskException($"A file in the group's folder can't be read ({f.Name}): it was changed, or locked with another passphrase. It is tried once more.");
            lock (gate) st.DeskSkipped(f);
            return new(1, "", [], _live);
        }
        var b = JsonSerializer.Deserialize<DeskBatch>(text, Json)!;
        if (b.V != 1) throw new DeskException("Another desk has a newer version of ATS. Update this one first.");
        // From a practice copy into a live group, or the other way: no desk uses it.
        return b.Live == _live ? b : b with { Cards = [] };
    }

    /// <summary>A copy of the whole records goes up now and then, when nothing here is waiting, for a new desk to start from.</summary>
    async Task MaybeCopy(DateTimeOffset now)
    {
        bool wanted; lock (gate) wanted = st.DeskWantsSnapshot;
        if (!wanted) wanted = await NewestCopy(now) is not { } known || Time(known.Created) < now - CopyEvery;
        if (!wanted) return;
        string? copy; string me, mark;
        lock (gate) (copy, me, mark) = (st.DeskSnapshot(), st.DeskMe, st.DeskMark);
        if (copy == null) return;
        var name = CopyName(me, mark);
        _copy = await folder.Write("copy", me, name, _cipher.Lock("copy/" + name, copy));
        lock (gate) st.DeskSnapshotDone();
    }

    /// <summary>The newest copy, then every file after it.</summary>
    async Task Rebuild()
    {
        lock (gate) _live = !st.Settings.Practice;
        var (copies, now) = await folder.List("copy", "");
        var newest = _copy = copies.OrderBy(c => c.Created, StringComparer.Ordinal).ThenBy(c => c.Name, StringComparer.Ordinal).LastOrDefault()
            ?? throw new DeskException("The group's folder has no copy of the records yet. Start ATS on the desk that started the group, and try again in a few minutes.");
        var copy = _cipher.Open("copy/" + newest.Name, await folder.Read(newest)) ?? throw new DeskException("That is not the group's passphrase, or its copy of the records was changed.");
        var mark = JsonSerializer.Deserialize<JsonElement>(copy).GetProperty("mark").GetString() ?? "";
        var (files, _) = await folder.List("log", mark == "" ? "" : Iso(Time(CreatedOf(mark)) - LookBack));
        var ready = files.Where(f => Time(f.Created) <= now - Settle && string.CompareOrdinal(f.Order, mark) > 0).OrderBy(f => f.Created, StringComparer.Ordinal).ThenBy(f => f.Name, StringComparer.Ordinal).ToList();
        var batches = new List<(DeskFile, DeskBatch)>();
        foreach (var f in ready) batches.Add((f, await Batch(f)));
        string me;
        lock (gate) { st.DeskRebuild(copy, batches); me = st.DeskMe; st.DeskSynced(Iso(now), Desks(files, me)); }
    }
}
