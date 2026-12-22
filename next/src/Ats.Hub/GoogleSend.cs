using System.Text.Json;
using System.Text.RegularExpressions;
using Ats.Core;

namespace Ats.Hub;

/// <summary>A change to Google that the write lock kept on this computer.</summary>
public sealed class GoogleLockedException(string why) : Exception(why);

/// <summary>
/// The write lock, apart from the read-only one. It lets out one kind of request only: a PATCH of one Chromebook's asset
/// ID and user, over https, to Google's Admin API, with nothing else in it. And only when it was made unlocked, which this
/// build never does (Program.cs). Locked, nothing gets out, and what would have been sent is recorded instead.
/// </summary>
public sealed partial class GoogleWriteGate(bool unlocked, HttpMessageHandler? inner = null)
    : DelegatingHandler(inner ?? new SocketsHttpHandler { AllowAutoRedirect = false })
{
    static readonly HashSet<string> Fields = ["annotatedAssetId", "annotatedUser"];
    [GeneratedRegex("^/admin/directory/v1/customer/my_customer/devices/chromeos/[A-Za-z0-9_-]+$")] private static partial Regex DevicePath();
    int _stopped;

    public bool Unlocked => unlocked;
    public int Stopped => Volatile.Read(ref _stopped);

    /// <summary>Whether this request is the one kind allowed, whatever the lock says.</summary>
    public static bool Allowed(HttpMethod method, Uri u, string body)
    {
        if (method != HttpMethod.Patch || u.Scheme != Uri.UriSchemeHttps || u.UserInfo != "" || u.Host != "admin.googleapis.com" || !u.IsDefaultPort) return false;
        if (!DevicePath().IsMatch(u.AbsolutePath) || u.Query != "?projection=BASIC") return false;
        try
        {
            using var doc = JsonDocument.Parse(body);
            return doc.RootElement.ValueKind == JsonValueKind.Object && doc.RootElement.EnumerateObject().Any()
                && doc.RootElement.EnumerateObject().All(p => Fields.Contains(p.Name) && p.Value.ValueKind == JsonValueKind.String);
        }
        catch (JsonException) { return false; }
    }

    protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage q, CancellationToken ct)
    {
        var body = q.Content == null ? "" : await q.Content.ReadAsStringAsync(ct);
        if (!Allowed(q.Method, q.RequestUri!, body)) { Interlocked.Increment(ref _stopped); throw new ReadOnlyException($"ATS didn't send {q.Method} {q.RequestUri!.Host}{q.RequestUri.AbsolutePath}: only a Chromebook's asset ID and user may be changed."); }
        if (!unlocked) throw new GoogleLockedException("Sending to Google is locked in this version: nothing was sent.");
        return await base.SendAsync(q, ct);
    }

    protected override HttpResponseMessage Send(HttpRequestMessage q, CancellationToken ct) => throw new NotSupportedException();
}

/// <summary>
/// Tells Google about each hand-out and check-in, one device at a time, from the records as they are now: what ATS
/// has is set, and Google's own data is never copied back into ATS. Locked, it records what it would have sent.
/// Google not reachable, or the Chromebook not found, it tries again later.
/// </summary>
public sealed class GoogleSender(Station st, Lock gate, Outside outside)
{
    readonly SemaphoreSlim _poke = new(0, 1);
    public static readonly TimeSpan RetryAfter = TimeSpan.FromMinutes(5);

    public void Poke() { try { _poke.Release(); } catch (SemaphoreFullException) { } }

    public async Task Run(CancellationToken stop)
    {
        while (!stop.IsCancellationRequested)
        {
            try { await Once(); } catch (Exception e) when (e is not OperationCanceledException) { Console.Error.WriteLine($"{DateTime.Now:HH:mm:ss} Google: {e.Message}"); }
            try { await _poke.WaitAsync(TimeSpan.FromMinutes(1), stop); } catch (OperationCanceledException) { return; }
        }
    }

    public async Task Once()
    {
        List<GoogleAsk> asks; lock (gate) asks = st.GoogleWaiting(RetryAfter);
        foreach (var a in asks)
        {
            var (state, plan, note) = await One(a);
            lock (gate) { if (state == "waiting") st.GoogleRetry(a, note); else st.GoogleDone(a, state, plan, note); }
        }
    }

    async Task<(string State, string Plan, string Note)> One(GoogleAsk a)
    {
        if (!GooglePlan.Keeps(a.Type)) return ("skipped", "", $"{a.Type}: Google keeps Chromebooks only.");
        if (a.Serial == "") return ("skipped", "", "It has no serial in ATS.");
        if (!outside.GoogleLinked) return ("waiting", "", "The station isn't signed in to Google on this PC.");
        try
        {
            var hits = await outside.FindChromebooks(a.Serial);
            if (hits.Count == 0) return ("waiting", "", $"Google has no Chromebook with serial {a.Serial} (not enrolled yet?).");
            if (hits.Count > 1) return ("waiting", "", $"Google has {hits.Count} Chromebooks with serial {a.Serial}.");
            var g = hits[0];
            var plan = GooglePlan.For(a.Kind, a.Asset, a.User, g.Asset, g.User);
            if (plan.Count == 0) return ("matched", "", "Google already matched.");
            var text = GooglePlan.Text(plan);
            try { await outside.PatchChromebook(g.Id, plan.ToDictionary(f => f.Name, f => f.Now)); }
            catch (GoogleLockedException e) { return ("locked", text, e.Message); }
            var back = await outside.ReadChromebook(g.Id);
            var off = plan.Where(f => (f.Name == "annotatedAssetId" ? back?.Asset : back?.User)?.Trim() != f.Now).Select(f => f.Name).ToList();
            return off.Count == 0 ? ("sent", text, "Checked: Google shows it now.") : ("waiting", text, $"Sent, but Google doesn't show {string.Join(" and ", off)} yet.");
        }
        catch (Exception e) when (e is not OperationCanceledException) { return ("waiting", "", e.Message); }
    }
}
