using Ats.Core;

namespace Ats.Hub;

/// <summary>
/// Keeps this desk in step with the other tech desks: a minute after it starts, then every minute, and soon after Sync now.
/// How it goes is on the screen, and never in the way of a scan.
/// </summary>
sealed class DeskLoop(Station st, Lock gate, Outside? outside, SheetKeys keys) : IDisposable
{
    static readonly TimeSpan Every = TimeSpan.FromMinutes(1), First = TimeSpan.FromSeconds(10);
    readonly SemaphoreSlim _one = new(1, 1);
    Timer? _timer;
    DeskSync? _sync; string _for = "";

    /// <summary>What went wrong last time, or "".</summary>
    public string Problem { get; private set; } = "";
    public bool Offline { get; private set; }
    /// <summary>Goes up when the records were changed by another desk: the screen looks again.</summary>
    public long News { get; private set; }

    public static string KeyName(string folder) => "desks:" + folder;

    public void Start() => _timer = new(async _ => await Round(), null, First, Every);
    public void Soon() => _timer?.Change(TimeSpan.FromSeconds(1), Every);
    public void Dispose() => _timer?.Dispose();

    async Task Round()
    {
        if (!await _one.WaitAsync(0)) return;
        try
        {
            string folder; long before;
            lock (gate) { if (!st.DeskOn) { Problem = ""; return; } folder = st.DeskFolder; before = st.LastEvent; }
            if (outside == null) { Problem = "Tech desks share through Google Drive: sign in to Google in Connections first."; return; }
            if (keys.Key(KeyName(folder)) is not { } key) { Problem = "This desk doesn't have the group's passphrase any more. Leave the group and join it again."; return; }
            if (_sync == null || _for != folder) (_sync, _for) = (new DeskSync(new DriveDeskFolder(outside, folder), st, gate, key), folder);
            await _sync.Once();
            (Problem, Offline) = ("", false);
            lock (gate) if (st.LastEvent != before) News++;
        }
        catch (DeskException e) { (Problem, Offline) = (e.Message, e.Offline); }
        catch (RefusedException e) { (Problem, Offline) = (e.Message, false); }
        catch (Exception e) { (Problem, Offline) = ($"Something went wrong: {e.Message}", false); Console.Error.WriteLine($"{DateTime.Now:HH:mm:ss} desks: {e}"); }
        finally { _one.Release(); }
    }
}
