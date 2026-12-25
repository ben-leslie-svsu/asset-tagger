using Ats.Core;

namespace Ats.Hub;

/// <summary>
/// Keeps this desk in step with the other tech desks: a minute after it starts, then every minute, and soon after Sync now.
/// How it goes is on the screen, and never in the way of a scan.
/// </summary>
sealed class DeskLoop(Station st, Lock gate, Outside? outside, SheetKeys keys, ISheets sheets) : IDisposable
{
    static readonly TimeSpan Every = TimeSpan.FromMinutes(1), First = TimeSpan.FromSeconds(10);
    readonly SemaphoreSlim _one = new(1, 1);
    Timer? _timer;
    DeskSync? _sync; DeskTurns? _turns; string _for = "";

    /// <summary>What went wrong last time, or "".</summary>
    public string Problem { get; private set; } = "";
    public bool Offline { get; private set; }
    /// <summary>Goes up when the records were changed by another desk: the screen looks again.</summary>
    public long News { get; private set; }

    public static string KeyName(string folder) => "desks:" + folder;

    public void Start() => _timer = new(async _ => await Round(), null, First, Every);
    public void Soon() => _timer?.Change(TimeSpan.FromSeconds(1), Every);
    public void Dispose() => _timer?.Dispose();

    /// <summary>Whether this desk talks to that front office Sheet now: alone it always does, in a group only on its turn. With the gate shut.</summary>
    public bool Turn(string sheet) => !st.DeskOn || (_turns?.Holds(sheet) ?? false);
    public (int Known, int Held) Sheets => _turns?.Counts ?? (0, 0);

    /// <summary>For the group's folder and key as they are now; null when this desk isn't in a group or can't reach it. With the gate shut.</summary>
    (DeskSync Sync, DeskTurns Turns)? Ready()
    {
        if (!st.DeskOn || outside == null || keys.Key(KeyName(st.DeskFolder)) is not { } key) return null;
        var folder = st.DeskFolder;
        if (_sync == null || _turns == null || _for != folder)
        {
            var drive = new DriveDeskFolder(outside, folder);
            (_sync, _turns, _for) = (new DeskSync(drive, st, gate, key), new DeskTurns(drive, st, gate, key, sheets, keys.Key, keys.Keep) { CanSheets = () => keys.Permission != "", Forget = keys.Forget }, folder);
        }
        return (_sync, _turns);
    }

    /// <summary>Not while a round is going: the two would be in the same files at once.</summary>
    public async Task Connected(string sheet, string school, byte[] key)
    {
        await _one.WaitAsync();
        try { DeskTurns? turns; lock (gate) turns = Ready()?.Turns; if (turns != null) await turns.Connected(sheet, school, key); }
        finally { _one.Release(); }
    }

    public async Task Disconnected(string sheet)
    {
        await _one.WaitAsync();
        try { DeskTurns? turns; lock (gate) turns = Ready()?.Turns; if (turns != null) await turns.Disconnected(sheet); }
        finally { _one.Release(); }
    }

    async Task Round()
    {
        if (!await _one.WaitAsync(0)) return;
        try
        {
            long before; (DeskSync Sync, DeskTurns Turns)? ready;
            lock (gate) { if (!st.DeskOn) { Problem = ""; return; } before = st.LastEvent; ready = Ready(); }
            if (outside == null) { Problem = "Tech desks share through Google Drive: sign in to Google in Connections first."; return; }
            if (ready is not var (sync, turns)) { Problem = "This desk doesn't have the group's passphrase any more. Leave the group and join it again."; return; }
            await sync.Once();
            await turns.Round();
            (Problem, Offline) = (string.Join(" ", turns.Problems.Append(sync.TidyProblem).Where(p => p != "")), false);
            lock (gate) if (st.LastEvent != before) News++;
        }
        catch (DeskException e) { (Problem, Offline) = (e.Message, e.Offline); }
        catch (RefusedException e) { (Problem, Offline) = (e.Message, false); }
        catch (Exception e) { (Problem, Offline) = ($"Something went wrong: {e.Message}", false); Console.Error.WriteLine($"{DateTime.Now:HH:mm:ss} desks: {e}"); }
        finally { _one.Release(); }
    }
}
