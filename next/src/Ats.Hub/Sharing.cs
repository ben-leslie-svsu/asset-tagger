using Ats.Core;

namespace Ats.Hub;

/// <summary>
/// Keeps each Sheet up to date: every half a minute, and a moment after something was done at a front office. IT's side has
/// every device to look through, so that isn't done between two scans. How it goes is on the screen, and never in the way of a scan.
/// </summary>
sealed class Sharing(Station st, Desk desk, Lock gate, GoogleSheets google, SheetKeys keys) : IDisposable
{
    public sealed record Status(bool Offline = false, string Problem = "");

    static readonly TimeSpan Every = TimeSpan.FromSeconds(30), Soon = TimeSpan.FromSeconds(1.5), Slow = TimeSpan.FromMinutes(5);
    readonly SemaphoreSlim _one = new(1, 1);
    readonly Dictionary<string, Status> _how = []; readonly Dictionary<string, DateTime> _hold = [];
    Timer? _timer; long _seen; bool _now; string _shown = "";

    /// <summary>Goes up when the screen should look again.</summary>
    public long News { get; private set; }
    public Status How(string sheet) => _how.GetValueOrDefault(sheet) ?? new();
    /// <summary>In a group of tech desks only the desk whose turn it is talks to a Sheet (DeskLoop). Asked with the gate shut.</summary>
    public Func<string, bool> Turn { get; set; } = _ => true;
    /// <summary>A Sheet was connected or disconnected here: the other tech desks of the group are told.</summary>
    public Func<string, string, byte[], Task> Connected { get; set; } = (_, _, _) => Task.CompletedTask;
    public Func<string, Task> Disconnected { get; set; } = _ => Task.CompletedTask;
    /// <summary>What a front office did was done here: the other tech desks should have it soon, not in a minute.</summary>
    public Action Changed { get; set; } = () => { };

    public void Start() => _timer = new(async _ => await Round(), null, Soon, Every);
    public void Dispose() => _timer?.Dispose();

    /// <summary>With the gate closed, after something was asked of the desk.</summary>
    public void Look()
    {
        if (desk.Joining is { } j) { desk.Joining = null; _ = Task.Run(() => Join(j)); }
        foreach (var sheet in desk.Left) { _how.Remove(sheet); try { keys.Forget(sheet); } catch (RefusedException) { } _ = Disconnected(sheet).ContinueWith(t => _ = t.Exception, TaskScheduler.Default); }
        // With nothing left to share, the permission isn't needed any more. A tech desk of a group may still take turns with others.
        if (desk.Left.Count > 0 && st.Shares().Count == 0 && !st.DeskOn) try { keys.Allow("", ""); } catch (RefusedException) { }
        desk.Left.Clear();
        if (desk.SyncNow) { desk.SyncNow = false; _hold.Clear(); (_seen, _now) = (-1, true); }
        if (st.LastEvent is var last && last != _seen) { _seen = last; if (_now || (st.Office && st.Shares().Count > 0)) _timer?.Change(Soon, Every); _now = false; }
    }

    async Task Join(Desk.Join j)
    {
        await _one.WaitAsync();
        try
        {
            var (r, key) = await new SheetSync(google, st, gate, keys.Key).Connect(j.School, j.Sheet, j.Passphrase);
            keys.Keep(j.Sheet, key);
            try { await Connected(j.Sheet, j.School, key); } catch (Exception) { /* The desks' next round tells the group. */ }
            lock (gate) { desk.Joined(r, j); News++; _seen = -1; }
            _timer?.Change(TimeSpan.Zero, Every);
        }
        catch (Exception e) when (e is SheetException or RefusedException) { lock (gate) { desk.NotJoined(e.Message); News++; } }
        catch (Exception e) { lock (gate) { desk.NotJoined($"Something went wrong: {e.Message}"); News++; } }
        finally { _one.Release(); }
    }

    async Task Round()
    {
        // Still busy with the last one: that is soon enough.
        if (!await _one.WaitAsync(0)) return;
        try
        {
            List<Share> all; long before; lock (gate) (all, before) = ([.. st.Shares().Where(s => !s.It || Turn(s.Sheet))], st.LastEvent);
            foreach (var s in all.Where(s => !s.Replaced && _hold.GetValueOrDefault(s.Sheet) <= DateTime.UtcNow))
            {
                Status how;
                try { await new SheetSync(google, st, gate, keys.Key).Once(s.Id); how = new(); }
                catch (SheetException e) { how = new(e.Offline, e.Offline ? "" : e.Message); }
                catch (Exception e) { how = new(false, $"The records couldn't be brought up to date: {e.Message}"); }
                lock (gate)
                {
                    _how[s.Sheet] = how;
                    if (how.Problem != "") _hold[s.Sheet] = DateTime.UtcNow + Slow; else _hold.Remove(s.Sheet);
                }
            }
            bool changed; lock (gate) changed = st.LastEvent != before;
            if (changed) Changed();
            lock (gate)
            {
                // What is on the screen: the devices that are different, and how the sharing goes. The time of the last one alone is no news.
                var now = string.Join('|', st.Shares().Select(s => $"{s.Id},{s.Known},{s.Replaced},{s.Waiting},{s.Clashes},{How(s.Sheet)}"));
                if (now != _shown || st.Touched.Count > 0 || st.TouchedIds.Count > 0 || desk.Reload) { _shown = now; News++; }
            }
        }
        catch (Exception) { /* The records are closing. */ }
        finally { _one.Release(); }
    }
}
