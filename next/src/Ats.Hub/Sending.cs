using System.Text.Json;
using System.Text.RegularExpressions;
using Ats.Core;

namespace Ats.Hub;

/// <summary>A change to Google or SolarWinds that a write lock kept on this computer.</summary>
public sealed class SendLockedException(string why) : Exception(why);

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
        if (!unlocked) throw new SendLockedException("Sending to Google is locked in a practice copy: nothing was sent.");
        return await base.SendAsync(q, ct);
    }

    protected override HttpResponseMessage Send(HttpRequestMessage q, CancellationToken ct) => throw new NotSupportedException();
}

/// <summary>
/// The write lock for SolarWinds, apart from the read-only one. It lets out one kind of request only: a PUT of one asset's
/// status, site and Service Date, over https, to the station's SolarWinds API, with nothing else in it (never a tag,
/// never a delete, never anything about a student). And only when unlocked, which this build never is (Program.cs).
/// </summary>
public sealed partial class SolarWindsWriteGate(bool unlocked, string host, HttpMessageHandler? inner = null)
    : DelegatingHandler(inner ?? new SocketsHttpHandler { AllowAutoRedirect = false })
{
    [GeneratedRegex(@"^/other_assets/\d+\.json$")] private static partial Regex AssetPath();
    public bool Unlocked => unlocked;

    public static bool Allowed(HttpMethod method, Uri u, string host, string body)
    {
        if (method != HttpMethod.Put || u.Scheme != Uri.UriSchemeHttps || u.UserInfo != "" || !u.Host.Equals(host, StringComparison.OrdinalIgnoreCase) || !u.IsDefaultPort) return false;
        if (!AssetPath().IsMatch(u.AbsolutePath) || u.Query != "") return false;
        try
        {
            using var doc = JsonDocument.Parse(body);
            if (doc.RootElement.ValueKind != JsonValueKind.Object || doc.RootElement.EnumerateObject().Select(p => p.Name).SingleOrDefault() != "other_asset") return false;
            var o = doc.RootElement.GetProperty("other_asset");
            if (o.ValueKind != JsonValueKind.Object || !o.EnumerateObject().Any()) return false;
            static bool Named(JsonElement e) => e.ValueKind == JsonValueKind.Object && e.EnumerateObject().Count() == 1 && e.TryGetProperty("name", out var n) && n.ValueKind == JsonValueKind.String;
            foreach (var p in o.EnumerateObject())
            {
                var ok = p.Name switch
                {
                    "status" or "site" => Named(p.Value),
                    "custom_fields_values" => p.Value.ValueKind == JsonValueKind.Object && p.Value.EnumerateObject().Count() == 1 && p.Value.TryGetProperty("custom_fields_value", out var list)
                        && list.ValueKind == JsonValueKind.Array && list.GetArrayLength() == 1 && list[0].ValueKind == JsonValueKind.Object && list[0].EnumerateObject().Count() == 2
                        && list[0].TryGetProperty("name", out var n) && n.GetString() == SolarWindsPlan.ServiceDate && list[0].TryGetProperty("value", out var v) && v.ValueKind == JsonValueKind.String,
                    _ => false,
                };
                if (!ok) return false;
            }
            return true;
        }
        catch (JsonException) { return false; }
    }

    protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage q, CancellationToken ct)
    {
        var body = q.Content == null ? "" : await q.Content.ReadAsStringAsync(ct);
        if (!Allowed(q.Method, q.RequestUri!, host, body)) throw new ReadOnlyException($"ATS didn't send {q.Method} {q.RequestUri!.Host}{q.RequestUri.AbsolutePath}: only an asset's status, site and Service Date may be changed.");
        if (!unlocked) throw new SendLockedException("Sending to SolarWinds is locked in a practice copy: nothing was sent.");
        return await base.SendAsync(q, ct);
    }

    protected override HttpResponseMessage Send(HttpRequestMessage q, CancellationToken ct) => throw new NotSupportedException();
}

/// <summary>
/// The write lock for Jamf, apart from the read-only one. It lets out one kind of request only: a PUT of one iPad's or
/// Mac's asset tag, username, building, room and PO number, as XML, over https, to the station's Jamf, with nothing else
/// in it; or a PUT adding one device to an existing static group, or taking it off one (never an MDM command, a delete,
/// a new profile, policy or group, or a group's name or rules). And only when unlocked, which this build never is
/// (Program.cs).
/// </summary>
public sealed partial class JamfWriteGate(bool unlocked, string host, HttpMessageHandler? inner = null)
    : DelegatingHandler(inner ?? new SocketsHttpHandler { AllowAutoRedirect = false })
{
    [GeneratedRegex(@"^/JSSResource/(mobiledevices|computers)/id/\d+$")] private static partial Regex DevicePath();
    [GeneratedRegex(@"^/JSSResource/(mobiledevicegroups|computergroups)/id/\d+$")] private static partial Regex GroupPath();
    [GeneratedRegex(@"^\d+$")] private static partial Regex Digits();
    static readonly Dictionary<string, string[]> Parts = new() { ["general"] = ["asset_tag"], ["location"] = ["username", "building", "room"], ["purchasing"] = ["po_number"] };
    public bool Unlocked => unlocked;

    public static bool Allowed(HttpMethod method, Uri u, string host, string body)
    {
        if (method != HttpMethod.Put || u.Scheme != Uri.UriSchemeHttps || u.UserInfo != "" || host == "" || !u.Host.Equals(host, StringComparison.OrdinalIgnoreCase) || !u.IsDefaultPort) return false;
        if (u.Query != "") return false;
        if (GroupPath().Match(u.AbsolutePath) is { Success: true } g) return GroupChange(g.Groups[1].Value == "computergroups" ? "computer" : "mobile_device", body);
        if (DevicePath().Match(u.AbsolutePath) is not { Success: true } m) return false;
        try
        {
            var root = Xml(body);
            if (root.Name.LocalName != (m.Groups[1].Value == "computers" ? "computer" : "mobile_device") || root.Name.NamespaceName != "" || root.HasAttributes) return false;
            var parts = root.Elements().ToList(); var leaves = 0;
            if (root.Nodes().Any(n => n is not System.Xml.Linq.XElement) || parts.Select(p => p.Name.LocalName).Distinct().Count() != parts.Count) return false;
            foreach (var part in parts)
            {
                if (!Parts.TryGetValue(part.Name.LocalName, out var allowed) || part.Name.NamespaceName != "" || part.HasAttributes || part.Nodes().Any(n => n is not System.Xml.Linq.XElement)) return false;
                var fields = part.Elements().ToList();
                if (fields.Count == 0 || fields.Select(f => f.Name.LocalName).Distinct().Count() != fields.Count) return false;
                if (fields.Any(f => !allowed.Contains(f.Name.LocalName) || f.Name.NamespaceName != "" || f.HasAttributes || f.HasElements)) return false;
                leaves += fields.Count;
            }
            return leaves > 0;
        }
        catch (System.Xml.XmlException) { return false; }
    }

    static System.Xml.Linq.XElement Xml(string body)
    {
        using var reader = System.Xml.XmlReader.Create(new StringReader(body), new() { DtdProcessing = System.Xml.DtdProcessing.Prohibit, XmlResolver = null });
        return System.Xml.Linq.XElement.Load(reader);
    }

    /// <summary>Exactly: &lt;one_group&gt;&lt;one_additions or one_deletions&gt;&lt;one&gt;&lt;id&gt;N&lt;/id&gt;&lt;/one&gt;...: one device, nothing else.</summary>
    static bool GroupChange(string one, string body)
    {
        try
        {
            static bool Only(System.Xml.Linq.XElement e, string name) => e.Name.LocalName == name && e.Name.NamespaceName == "" && !e.HasAttributes;
            static System.Xml.Linq.XElement? Single(System.Xml.Linq.XElement e) => e.Nodes().Count() == 1 && e.Nodes().First() is System.Xml.Linq.XElement c ? c : null;
            var root = Xml(body);
            if (!Only(root, $"{one}_group") || Single(root) is not { } change || !(Only(change, $"{one}_additions") || Only(change, $"{one}_deletions"))) return false;
            if (Single(change) is not { } device || !Only(device, one) || Single(device) is not { } id || !Only(id, "id") || id.HasElements) return false;
            return Digits().IsMatch(id.Value);
        }
        catch (System.Xml.XmlException) { return false; }
    }

    protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage q, CancellationToken ct)
    {
        var body = q.Content == null ? "" : await q.Content.ReadAsStringAsync(ct);
        if (!Allowed(q.Method, q.RequestUri!, host, body)) throw new ReadOnlyException($"ATS didn't send {q.Method} {q.RequestUri!.Host}{q.RequestUri.AbsolutePath}: only a device added to or taken off a static group, or an iPad's or Mac's asset tag, username, building, room and PO number may be changed.");
        if (!unlocked) throw new SendLockedException("Sending to Jamf is locked in a practice copy: nothing was sent.");
        return await base.SendAsync(q, ct);
    }

    protected override HttpResponseMessage Send(HttpRequestMessage q, CancellationToken ct) => throw new NotSupportedException();
}

/// <summary>
/// Tells an outside system about devices, one at a time, from the records as they are now: what ATS has is set, and
/// their data is never copied back into ATS. Locked, it records what it would have sent. Not reachable, or the device
/// not found there, it tries again later.
/// </summary>
public abstract class Sender(Station st, Lock gate, Outward to)
{
    readonly SemaphoreSlim _poke = new(0, 1);
    public static readonly TimeSpan RetryAfter = TimeSpan.FromMinutes(5);

    public void Poke() { try { _poke.Release(); } catch (SemaphoreFullException) { } }

    public async Task Run(CancellationToken stop)
    {
        while (!stop.IsCancellationRequested)
        {
            // A timeout is an OperationCanceledException too: only stopping ends the loop.
            try { await Once(stop); } catch (Exception e) when (!stop.IsCancellationRequested) { Console.Error.WriteLine($"{DateTime.Now:HH:mm:ss} {to}: {e.Message}"); }
            try { await _poke.WaitAsync(TimeSpan.FromMinutes(1), stop); } catch (OperationCanceledException) { return; }
        }
    }

    /// <summary>Tries after which a change that was sent but doesn't show there stops being sent again.</summary>
    public const int MostResends = 5;

    public async Task Once(CancellationToken stop = default)
    {
        List<SendAsk> asks; DateOnly today; lock (gate) { asks = st.Waiting(to, RetryAfter); today = st.Today; }
        foreach (var a in asks)
        {
            (string State, string Plan, string Note) r;
            try { r = await One(a, today); }
            catch (Exception e) when (!stop.IsCancellationRequested) { r = ("waiting", "", e is OperationCanceledException ? "It didn't answer in time." : e.Message); }
            // Sent, but it still shows something else: not sent again and again.
            if (r.State == "waiting" && r.Plan != "" && a.Tries + 1 >= MostResends) r = ("skipped", r.Plan, $"{r.Note} Sent {MostResends} times: check it there.");
            lock (gate) { if (r.State == "waiting") st.Retry(to, a, r.Note); else st.Settle(to, a, r.State, r.Plan, r.Note); }
        }
    }

    /// <summary>("waiting", "", why) to try again later.</summary>
    protected abstract Task<(string State, string Plan, string Note)> One(SendAsk a, DateOnly today);
}

/// <summary>A Chromebook's asset ID and user, for each hand-out and check-in.</summary>
public sealed class GoogleSender(Station st, Lock gate, Outside outside) : Sender(st, gate, Outward.Google)
{
    protected override async Task<(string State, string Plan, string Note)> One(SendAsk a, DateOnly today)
    {
        var d = a.Device;
        if (!GooglePlan.Keeps(d.Type)) return ("skipped", "", $"{d.Type}: Google keeps Chromebooks only.");
        if (d.Serial == "") return ("skipped", "", "It has no serial in ATS.");
        if (!outside.GoogleLinked) return ("waiting", "", "ATS-Next isn't signed in to Google on this PC (Settings, Connections).");
        var hits = await outside.FindChromebooks(d.Serial);
        if (hits.Count == 0) return ("waiting", "", $"Google has no Chromebook with serial {d.Serial} (not enrolled yet?).");
        if (hits.Count > 1) return ("waiting", "", $"Google has {hits.Count} Chromebooks with serial {d.Serial}.");
        var g = hits[0];
        var plan = GooglePlan.For(a.Kind, d.Asset, a.User, g.Asset, g.User);
        if (plan.Count == 0) return ("matched", "", "Google already matched.");
        var text = Plans.Text(plan);
        try { await outside.PatchChromebook(g.Id, plan.ToDictionary(f => f.Name, f => f.Now)); }
        catch (SendLockedException e) { return ("locked", text, e.Message); }
        var back = await outside.ReadChromebook(g.Id);
        var off = plan.Where(f => (f.Name == "annotatedAssetId" ? back?.Asset : back?.User)?.Trim() != f.Now).Select(f => f.Name).ToList();
        return off.Count == 0 ? ("sent", text, "Checked: Google shows it now.") : ("waiting", text, $"Sent, but Google doesn't show {string.Join(" and ", off)} yet.");
    }
}

/// <summary>An asset's status, site and Service Date in SolarWinds, each time a tech handles the device.</summary>
public sealed class SolarWindsSender(Station st, Lock gate, Outside outside) : Sender(st, gate, Outward.SolarWinds)
{
    protected override async Task<(string State, string Plan, string Note)> One(SendAsk a, DateOnly today)
    {
        var d = a.Device;
        var (_, why, skip, _) = SolarWindsPlan.Status(d);
        if (skip) return ("skipped", "", why);
        if (!outside.SolarWindsLinked) return ("waiting", "", "ATS-Next isn't signed in to SolarWinds on this PC (Settings, Connections).");
        var hits = await outside.FindAssets(d.Serial, d.Asset);
        if (hits.Count == 0) return ("waiting", "", $"SolarWinds has no asset with serial {d.Serial}{(d.Asset == "" ? "" : $" or asset ID {d.Asset}")}.");
        if (hits.Count > 1) return ("waiting", "", $"SolarWinds has {hits.Count} assets for {d.Asset} ({d.Serial}).");
        var sw = hits[0];
        if (SolarWindsPlan.Protected.Contains(sw.Status, StringComparer.OrdinalIgnoreCase)) return ("skipped", "", $"SolarWinds has it as {sw.Status}: ATS never changes that.");
        var plan = SolarWindsPlan.For(d, today, sw.Status, sw.Site, sw.ServiceDate);
        if (plan.Count == 0) return ("matched", "", $"SolarWinds already matched. {why}");
        var text = Plans.Text(plan);
        Outside.SolarWindsAsset back;
        try { back = await outside.PutAsset(sw.Id, plan); }
        catch (SendLockedException e) { return ("locked", text, $"{e.Message} {why}"); }
        var off = plan.Where(f => f.Name switch { "status" => back.Status, "site" => back.Site, _ => SolarWindsPlan.Date(back.ServiceDate)?.ToString(SolarWindsPlan.DateFormat, System.Globalization.CultureInfo.InvariantCulture) } != f.Now).Select(f => f.Name).ToList();
        return off.Count == 0 ? ("sent", text, "Checked: SolarWinds shows it now.") : ("waiting", text, $"Sent, but SolarWinds shows a different {string.Join(" and ", off)}.");
    }
}

/// <summary>An iPad's or Mac's asset tag, username (the student ID), building, cart slot and PO number in Jamf, for each hand-out, check-in and cart move.</summary>
public sealed class JamfSender(Station st, Lock gate, Outside outside) : Sender(st, gate, Outward.Jamf)
{
    protected override async Task<(string State, string Plan, string Note)> One(SendAsk a, DateOnly today)
    {
        var d = a.Device; var kind = JamfPlan.Kind(d.Type);
        if (kind == "") return ("skipped", "", $"{d.Type}: Jamf keeps iPads and Macs only.");
        if (d.Serial == "") return ("skipped", "", "It has no serial in ATS.");
        if (!outside.JamfLinked) return ("waiting", "", "ATS-Next isn't signed in to Jamf on this PC (Settings, Connections).");
        var j = await outside.FindJamf(d.Serial, kind);
        if (j == null) return ("waiting", "", $"Jamf has no {(kind == "computers" ? "Mac" : "iPad")} with serial {d.Serial} (not enrolled yet?).");
        var buildings = await outside.JamfBuildings();
        // Jamf's buildings unread: wait a few tries rather than settle without the building.
        if (buildings == null && a.Tries < 3) return ("waiting", "", "Jamf's list of buildings couldn't be read: trying again.");
        var (plan, notes) = JamfPlan.For(a.Kind, d.Asset, a.User, a.Jamf!, j.Fields, buildings);
        var left = string.Join(" ", notes);
        if (plan.Count == 0) return ("matched", "", $"Jamf already matched. {left}".Trim());
        var text = Plans.Text(plan);
        Outside.JamfDevice? back;
        try { back = await outside.PutJamf(j, plan); }
        catch (SendLockedException e) { return ("locked", text, $"{e.Message} {left}".Trim()); }
        string Now(string field) => back == null ? "?" : field switch { JamfPlan.AssetTag => back.Fields.Asset, JamfPlan.Username => back.Fields.User, JamfPlan.Building => back.Fields.Building, JamfPlan.Room => back.Fields.Room, _ => back.Fields.Po };
        var off = plan.Where(f => !Now(f.Name).Trim().Equals(f.Now, StringComparison.OrdinalIgnoreCase)).Select(f => f.Name).ToList();
        return off.Count == 0 ? ("sent", text, $"Checked: Jamf shows it now. {left}".Trim()) : ("waiting", text, $"Sent, but Jamf shows a different {string.Join(" and ", off)}.");
    }
}
