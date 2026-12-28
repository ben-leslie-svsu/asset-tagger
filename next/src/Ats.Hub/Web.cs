using System.Net;
using System.Reflection;
using Ats.Core;

namespace Ats.Hub;

/// <summary>The pages and what they can ask for. Only this PC can reach it, and only its own pages.</summary>
public static class Web
{
    public const string SessionHeader = "X-ATS-Session";

    sealed record ScanBody(string Text, bool Typed);
    sealed record LabelBody(long Id);
    sealed record AnswerBody(int Id, string? Value);
    sealed record PressBody(int Banner, int Button);
    sealed record ModeBody(ScanMode Mode);
    sealed record OptionBody(string Name, string Value);
    sealed record DoBody(string Key, string Action);
    sealed record UndoBody(string Id);
    sealed record PlanBody(string Kind, Dictionary<string, string> Values, bool Replace, string Shown = "");
    sealed record NameBody(string Name);
    sealed record AdhocBody(AdhocSpec Spec, bool Everywhere, string? Name);
    sealed record IdBody(long Id);
    sealed record NameLabelBody(string Name, string Id, int Copies);
    sealed record JamfGroupBody(string Group, bool Add);
    sealed record JamfKeyBody(string Url, string ClientId, string Secret, string? WriteClientId, string? WriteSecret);
    sealed record SolarWindsKeyBody(string Api, string Token);
    sealed record SchoolSheetBody(string Folder, string? ShareWith);
    sealed record JamfActBody(string What, List<string> Serials, string? Building = null, string? Room = null, string? Po = null);
    sealed record RecycleBody(long List, long[] Rows, string Action);
    sealed record PileBody(long[] Devices);
    sealed record FillBody(int Id, Dictionary<string, string> Values, string[] Typed);
    sealed record DeskStartBody(string Name, string? ShareWith, string Passphrase);
    sealed record DeskJoinBody(string Link, string Passphrase);
    sealed record OldConnectBody(string Link, string Passphrase, bool Test);

    public static WebApplication Build(Station station, int port, bool demo = false, Outside? outside = null, Labels? labels = null, Shell? shell = null)
    {
        labels ??= new Labels(demo, [station.Folder]);
        var builder = WebApplication.CreateSlimBuilder(new WebApplicationOptions { ContentRootPath = AppContext.BaseDirectory });
        builder.Logging.SetMinimumLevel(LogLevel.Warning);
        builder.WebHost.ConfigureKestrel(k => { k.Listen(IPAddress.Loopback, port); k.AddServerHeader = false; k.Limits.MaxRequestBodySize = 100_000_000; });
        builder.Services.ConfigureHttpJsonOptions(o => o.SerializerOptions.Converters.Add(new System.Text.Json.Serialization.JsonStringEnumConverter()));
        var app = builder.Build();
        var desk = new Desk(station);
        // A tech desk starts on Manage > Devices: checking devices out and in is a button, not where ATS opens.
        if (!station.Office) desk.SetMode(ScanMode.Look);
        desk.Start();
        var view = new View(station, desk, demo);
        var gate = new Lock();
        var session = "";
        var google = new GoogleSignIn(station.Folder);
        station.SignInReady = () => google.Ready;
        var keys = new SheetKeys(station.Folder); var sheets = new GoogleSheets(keys, google); var sharing = new Sharing(station, desk, gate, sheets, keys);
        (view.Sharing, view.SheetsAccount) = (sharing, keys.Account);
        desk.SheetsAllowed = () => keys.Permission != ""; desk.SheetId = GoogleSheets.IdFrom;
        // For the screen tests: a folder stands in for the USB stick that carries the setup card.
        if (Environment.GetEnvironmentVariable("ATS_USB_FOLDER") is { Length: > 0 } usb) desk.UsbRoots = () => [usb];
        // Hand-outs and check-ins for Google and SolarWinds (locked: recorded, not sent). Never with made-up records: they aren't linked.
        Sender[] senders = outside == null ? [] : [new GoogleSender(station, gate, outside), new SolarWindsSender(station, gate, outside), new JamfSender(station, gate, outside)];
        foreach (var s in senders) app.Lifetime.ApplicationStarted.Register(() => _ = s.Run(app.Lifetime.ApplicationStopping));
        var desks = new DeskLoop(station, gate, outside, keys, sheets);
        view.Desks = desks;
        (sharing.Turn, sharing.Connected, sharing.Disconnected, sharing.Changed) = (desks.Turn, desks.Connected, desks.Disconnected, desks.Soon);
        app.Lifetime.ApplicationStarted.Register(desks.Start);
        app.Lifetime.ApplicationStopping.Register(desks.Dispose);
        // Hand-outs and check-ins done here, for the old station's shared Sheet (only once it is connected).
        var old = new OldStationSender(station, gate, sheets, keys);
        app.Lifetime.ApplicationStarted.Register(old.Start);
        app.Lifetime.ApplicationStopping.Register(old.Dispose);
        object Send(Action<Desk> act) { view.Do(act); sharing.Look(); foreach (var s in senders) s.Poke(); old.Poke(); view.SheetsAccount = keys.Account; return view.After(_ => { }); }

        app.Use(async (ctx, next) =>
        {
            var h = ctx.Response.Headers;
            h.ContentSecurityPolicy = "default-src 'self'; img-src 'self' data:; style-src 'self' 'unsafe-inline'; frame-ancestors 'none'; form-action 'none'; base-uri 'none'";
            h.XContentTypeOptions = "nosniff"; h["Referrer-Policy"] = "no-referrer";
            // Another site can point its own name at this PC, or send a request from its page. Neither gets in.
            var host = ctx.Request.Host.Host;
            var origin = ctx.Request.Headers.Origin.ToString(); var site = ctx.Request.Headers["Sec-Fetch-Site"].ToString();
            var api = ctx.Request.Path.StartsWithSegments("/api");
            if (host is not ("localhost" or "127.0.0.1") || (origin != "" && origin != $"{ctx.Request.Scheme}://{ctx.Request.Host}") || (api && site is not ("" or "same-origin" or "none")))
            {
                ctx.Response.StatusCode = 403;
                return;
            }
            if (api)
            {
                h.CacheControl = "no-store";
                // One person at a time: the newest window has it, and an older one is told so.
                string now; lock (gate) now = session;
                if (ctx.Request.Path != "/api/hello" && ctx.Request.Path != "/api/open" && (now == "" || ctx.Request.Headers[SessionHeader] != now))
                {
                    ctx.Response.StatusCode = 409;
                    return;
                }
            }
            // The screen says what went wrong, rather than that ATS isn't running.
            try { await next(ctx); }
            catch (Exception e) when (api && !ctx.Response.HasStarted)
            {
                Console.Error.WriteLine($"{DateTime.Now:HH:mm:ss} {ctx.Request.Path}: {e}");
                ctx.Response.StatusCode = 500;
                await ctx.Response.WriteAsJsonAsync(new { error = e.Message });
            }
        });

        app.MapGet("/api/hello", () => "ATS");
        // The header can't be sent from another site's page, so this can't either.
        app.MapPost("/api/open", (HttpContext ctx) =>
        {
            if (!ctx.Request.Headers.ContainsKey(SessionHeader)) return Results.StatusCode(403);
            lock (gate) { session = Guid.NewGuid().ToString("N"); view.Do(d => d.Opened()); return Results.Json(view.Everything(session)); }
        });
        app.MapGet("/api/all", () => { lock (gate) return Results.Json(view.Everything(session)); });
        // Google's page, then back here. The answer comes from another site, so it proves itself with what Start gave it.
        app.MapPost("/api/sign-in", (HttpContext ctx) =>
        {
            try { return Results.Json(new { url = google.Start(ctx.Connection.LocalPort, ctx.Request.Query.ContainsKey("sheets")) }); }
            catch (RefusedException e) { lock (gate) view.Do(d => d.SignInFailed(e.Message)); return Results.Json(new { url = "" }); }
        });
        app.MapGet(GoogleSignIn.Path, async (HttpContext ctx, string? state, string? code, string? error) =>
        {
            Action<Desk> done;
            try
            {
                var who = await google.Finish(state, code, error); done = d => d.SignIn(who.Email);
                if (who.Admin)
                {
                    string text;
                    if (outside == null || !OperatingSystem.IsWindows()) text = "This copy keeps no sign-ins.";
                    else
                    {
                        outside.Keys.SaveGoogle(who.Email, who.Permission, DateTimeOffset.UtcNow, who.Drive); await outside.Reload();
                        try { text = await outside.Test("google"); } catch (Exception e) when (e is not OperationCanceledException) { text = $"Signed in, but the test read failed: {e.Message}"; }
                        if (!who.Drive) text += " Drive was not allowed, so Add a school can't make folders.";
                    }
                    done = d => d.Linked("GOOGLE LINKED", $"ATS-Next uses {who.Email} for Google. {text}", true);
                }
                if (who.Sheets) done = d =>
                {
                    try { station.NeedAccount(who.Email); keys.Allow(who.Email, who.Permission); view.SheetsAccount = who.Email; d.Allowed(who.Email); d.SyncNow = true; }
                    catch (RefusedException e) { d.NotAllowed(e.Message); }
                };
            }
            catch (RefusedException e) { done = d => d.SignInFailed(e.Message); }
            lock (gate) Send(done);
            ctx.Response.Headers.CacheControl = "no-store";
            // ATS-Next's own window sent the sign-in to the browser (Google refuses one inside an app's window): the browser tab
            // only says so, and the window reloads and comes to the front.
            if (shell != null)
            {
                shell.SignedIn?.Invoke();
                return Results.Content("<!DOCTYPE html><html lang=\"en\"><meta charset=\"utf-8\"><title>ATS-Next</title><body style=\"font: 16px system-ui; margin: 3em\"><h1 style=\"font-size: 22px\">Done</h1><p>Go back to the ATS-Next window. You can close this tab.</p></body></html>", "text/html");
            }
            return Results.Redirect($"http://127.0.0.1:{ctx.Connection.LocalPort}/");
        });
        app.MapPost("/api/sign-out", () => { lock (gate) return Results.Json(view.After(d => d.SignOut())); });
        app.MapGet("/api/settings", () => { lock (gate) return Results.Json(view.Settings()); });
        app.MapGet("/api/collections", () => { lock (gate) return Results.Json(view.Collections()); });
        app.MapGet("/api/audits", () => { lock (gate) return Results.Json(view.Audits()); });
        app.MapGet("/api/batch", () => { lock (gate) return Results.Json(view.Pile()); });
        app.MapGet("/api/schools", () => { lock (gate) return Results.Json(view.Schools()); });
        app.MapGet("/api/recycles", () => { lock (gate) return Results.Json(view.Recycles()); });
        app.MapGet("/api/ping", () => { lock (gate) return Results.Json(new { news = sharing.News + desks.News }); });
        app.MapPost("/api/news", () => { lock (gate) return Results.Json(view.After(_ => { })); });
        app.MapGet("/api/clashes", () => { lock (gate) return Results.Json(view.Clashes()); });
        app.MapGet("/api/people", (string q) => { lock (gate) return Results.Json(station.Suggestions(q, 8).Select(x => new { id = x.Person.Key, name = x.Person.Name, info = x.Elsewhere == "" ? x.Person.Info : $"{x.Person.Info}{(x.Person.Info == "" ? "" : ", ")}{x.Elsewhere}" })); });
        void Look(string path, Func<long, object> read) => app.MapGet(path, (long id) => { lock (gate) { try { return Results.Json(read(id)); } catch (RefusedException) { return Results.NotFound(); } } });
        Look("/api/devices/{id:long}", view.Detail);
        // What Google, Jamf and SolarWinds say, read-only (Outside.cs). Asked outside the lock: they can be slow.
        Outside.Ours? Ours(long id)
        {
            lock (gate)
            {
                try { var d = station.GetDevice(id); return new(d.Serial, d.Asset, d.Type, station.OutsideUser(d), d.Building, d.Condition); }
                catch (RefusedException) { return null; }
            }
        }
        app.MapGet("/api/sends/{to}", (Outward to) =>
        {
            lock (gate) return Results.Json(new
            {
                linked = to switch { Outward.Google => outside?.GoogleLinked == true, Outward.SolarWinds => outside?.SolarWindsLinked == true, _ => outside?.JamfLinked == true },
                unlocked = to switch { Outward.Google => outside?.Writes.Unlocked == true, Outward.SolarWinds => outside?.SolarWindsWrites.Unlocked == true, _ => outside?.JamfWrites.Unlocked == true },
                rows = station.Sends(to).Select(g => new { id = g.Id, at = g.AskedAt, asset = g.Asset, serial = g.Serial, state = g.State, kind = g.Kind, plan = g.Plan, note = g.Note, tries = g.Tries }),
            });
        });
        app.MapGet("/api/outside", () => Results.Json(outside?.Status ?? new { linked = false }));
        // A front office looks up nothing in Google or Jamf (it has no business with their users and setup).
        bool AtOffice() { lock (gate) return station.Office; }
        app.MapGet("/api/outside/{id:long}", async (long id) =>
            outside == null || AtOffice() ? Results.Json(new { answers = Array.Empty<object>(), stopped = 0 })
            : Ours(id) is not { } ours ? Results.NotFound()
            : Looked(id, await outside.Look(ours)));
        // What Jamf has on an iPad or Mac: profiles, apps, groups, a Mac's policies. Read-only, never kept.
        app.MapGet("/api/outside/{id:long}/jamf", async (long id) =>
        {
            if (outside == null || AtOffice() || Ours(id) is not { } ours) return Results.NotFound();
            try
            {
                return await outside.JamfSetup(ours) is { } r
                    ? Results.Json(new { found = true, rows = r.Rows, missed = r.Missed, groups = r.Static, locked = !outside.JamfWrites.Unlocked })
                    : Results.Json(new { found = false, rows = Array.Empty<object>(), missed = Array.Empty<string>(), groups = Array.Empty<object>(), locked = !outside.JamfWrites.Unlocked });
            }
            catch (Exception e) when (e is not OperationCanceledException) { return Results.Json(new { error = e.Message }, statusCode: 502); }
        });
        // Adds an iPad or Mac to an existing static group in Jamf, or takes it off one (locked in a practice copy: what would be done is kept).
        app.MapPost("/api/outside/{id:long}/jamf/group", async (long id, JamfGroupBody b) =>
        {
            if (outside == null || Ours(id) is not { } ours) return Results.NotFound();
            Device d;
            lock (gate) try { station.MayChangeJamf(); d = station.GetDevice(id); } catch (RefusedException e) { return Results.Json(new { error = e.Message }); }
            (string State, string Plan, string Note) r;
            try { r = await outside.JamfGroupChange(ours, b.Group, b.Add); }
            catch (Exception e) when (e is not OperationCanceledException) { return Results.Json(new { error = e.Message }); }
            lock (gate) station.JamfDone(d, "Group", r.State, r.Plan, r.Note);
            return Results.Json(new { state = r.State, plan = r.Plan, note = r.Note });
        });
        // iPads and Macs in Jamf: the saved copy matched to ATS, and reading it again from Jamf (read-only).
        app.MapGet("/api/jamf/devices", () =>
        {
            lock (gate)
            {
                var (at, rows) = station.JamfInventory();
                return Results.Json(new
                {
                    at, linked = outside?.JamfLinked == true,
                    rows = rows.Select(r => new
                    {
                        type = r.Type, serial = r.Serial, name = r.Jamf?.Name ?? "", jamfTag = r.Jamf?.Asset ?? "", asset = r.AtsAsset, atsType = r.AtsType, device = r.DeviceId,
                        model = r.Jamf?.Model ?? "", os = r.Jamf?.Os ?? "", managed = r.Jamf?.Managed, lastSeen = r.Jamf?.LastSeen ?? "", building = r.Jamf?.Building ?? "", room = r.Jamf?.Room ?? "",
                        po = r.Jamf?.Po ?? "", key = r.Key, status = r.Status, flags = r.Flags,
                    }),
                });
            }
        });
        app.MapPost("/api/jamf/refresh", async () =>
        {
            if (outside?.JamfLinked != true) return Results.Json(new { error = "ATS-Next isn't signed in to Jamf on this PC (Settings, Connections)." });
            lock (gate) if (station.Office) return Results.Json(new { error = "A front office doesn't read Jamf." });
            List<JamfRow> rows;
            try { rows = await outside.ReadAllJamf(); }
            catch (Exception e) when (e is not OperationCanceledException) { return Results.Json(new { error = $"Jamf couldn't be read: {e.Message}" }); }
            lock (gate) return Results.Json(new { text = station.SaveJamfCopy(rows) });
        });
        // Ad hoc reports: ATS's devices beside saved copies of Jamf, Google and SolarWinds. Read-only.
        object Adhocs() => new
        {
            sources = Station.AdhocSources.Select(x => new { key = x.Key, text = x.Text, at = station.CopiesAt().GetValueOrDefault(x.Key, ""), linked = x.Key switch { "jamf" => outside?.JamfLinked == true, "google" => outside?.GoogleLinked == true, "solarwinds" => outside?.SolarWindsLinked == true, _ => true } }),
            fields = Station.AdhocFields.Select(f => new { key = f.Key, source = f.Source, text = f.Text, kind = f.Kind }),
            ops = Station.AdhocOps,
            saved = station.SavedReports().Select(r => new { id = r.Id, name = r.Name, spec = r.Spec, at = r.SavedAt }),
        };
        app.MapGet("/api/adhoc", () => { lock (gate) return Results.Json(Adhocs()); });
        app.MapPost("/api/adhoc/run", (AdhocBody b) =>
        {
            lock (gate)
                try
                {
                    var t = station.Adhoc(b.Spec, b.Everywhere, (b.Name ?? "").Trim() is { Length: > 0 } n ? n : "Ad hoc report");
                    return Results.Json(new { title = t.Title, totals = t.Totals.Select(x => new { text = x.Text, value = x.Value }), columns = t.Columns.Select(c => new { text = c.Text, kind = c.Kind }), rows = t.Rows, keys = t.Keys });
                }
                catch (RefusedException e) { return Results.Json(new { error = e.Message }); }
        });
        app.MapPost("/api/adhoc/save", (AdhocBody b) =>
        {
            lock (gate)
                try { var r = station.SaveReport(b.Name ?? "", b.Spec); return Results.Json(new { id = r.Id, text = $"Saved as \"{r.Name}\"." }); }
                catch (RefusedException e) { return Results.Json(new { error = e.Message }); }
        });
        app.MapPost("/api/adhoc/delete", (IdBody b) => { lock (gate) station.DeleteSavedReport(b.Id); return Results.Json(new { text = "Deleted." }); });
        app.MapPost("/api/copies/{source}/refresh", async (string source) =>
        {
            if (source is not ("google" or "solarwinds")) return Results.NotFound();
            var linked = source == "google" ? outside?.GoogleLinked == true : outside?.SolarWindsLinked == true;
            var name = source == "google" ? "Google" : "SolarWinds";
            if (!linked) return Results.Json(new { error = $"ATS-Next isn't signed in to {name} on this PC (Settings, Connections)." });
            lock (gate) if (station.Office) return Results.Json(new { error = $"A front office doesn't read {name}." });
            try
            {
                if (source == "google") { var rows = await outside!.ReadAllChromebooks(); lock (gate) return Results.Json(new { text = station.SaveGoogleCopy(rows) }); }
                var assets = await outside!.ReadAllSolarWinds(); lock (gate) return Results.Json(new { text = station.SaveSolarWindsCopy(assets) });
            }
            catch (Exception e) when (e is not OperationCanceledException) { return Results.Json(new { error = $"{name} couldn't be read: {e.Message}" }); }
        });
        // Connections: ATS-Next's own sign-ins (StationSignIns, beside the database). A secret goes in once and is never sent back.
        IResult? NoConnect() { lock (gate) try { station.MayConnect(); return outside == null ? Results.Json(new { error = "This copy (made-up records, or started without links) keeps no sign-ins." }) : null; } catch (RefusedException e) { return Results.Json(new { error = e.Message }); } }
        object Box(string file, bool linked, bool locked) { var (who, at) = outside!.Keys.About(file); return new { linked, who = linked ? who : "", at = linked ? at : "", locked }; }
        app.MapGet("/api/connections", () =>
        {
            if (outside == null) return Results.Json(new { practice = true });
            lock (gate) if (station.Office) return Results.Json(new { office = true });
            return Results.Json(new
            {
                google = Box(StationSignIns.GoogleFile, outside.GoogleLinked, !outside.Writes.Unlocked), googleClient = google.Ready, googleDrive = outside.GoogleDrive,
                jamf = Box(StationSignIns.JamfFile, outside.JamfLinked, !outside.JamfWrites.Unlocked), jamfUpdate = outside.Keys.HasWriteClient,
                solarWinds = Box(StationSignIns.SolarWindsFile, outside.SolarWindsLinked, !outside.SolarWindsWrites.Unlocked),
                old = outside.Keys.OldFolder != "" && Directory.Exists(outside.Keys.OldFolder),
            });
        });
        app.MapPost("/api/connections/google", (HttpContext ctx) =>
        {
            if (NoConnect() is { } no) return no;
            try { return Results.Json(new { url = google.Start(ctx.Connection.LocalPort, admin: true) }); }
            catch (RefusedException e) { return Results.Json(new { error = e.Message }); }
        });
        async Task<IResult> Saved(Action save, string system)
        {
            if (!OperatingSystem.IsWindows()) return Results.Json(new { error = "Sign-ins are kept only on Windows." });
            try { save(); } catch (RefusedException e) { return Results.Json(new { error = e.Message }); }
            await outside!.Reload();
            try { return Results.Json(new { text = await outside.Test(system) }); }
            catch (Exception e) when (e is not OperationCanceledException) { return Results.Json(new { error = $"Kept, but the test read failed: {e.Message}" }); }
        }
        app.MapPost("/api/connections/jamf", async (JamfKeyBody b) => NoConnect() ?? (OperatingSystem.IsWindows()
            ? await Saved(() => outside!.Keys.SaveJamf(b.Url, b.ClientId, b.Secret, b.WriteClientId ?? "", b.WriteSecret ?? "", DateTimeOffset.UtcNow), "jamf") : Results.Json(new { error = "Sign-ins are kept only on Windows." })));
        app.MapPost("/api/connections/solarwinds", async (SolarWindsKeyBody b) => NoConnect() ?? (OperatingSystem.IsWindows()
            ? await Saved(() => outside!.Keys.SaveSolarWinds(b.Api, b.Token, DateTimeOffset.UtcNow), "solarwinds") : Results.Json(new { error = "Sign-ins are kept only on Windows." })));
        static string? FileOf(string system) => system switch { "google" => StationSignIns.GoogleFile, "jamf" => StationSignIns.JamfFile, "solarwinds" => StationSignIns.SolarWindsFile, _ => null };
        app.MapPost("/api/connections/{system}/out", async (string system) =>
        {
            if (NoConnect() is { } no) return no;
            if (FileOf(system) is not { } file) return Results.NotFound();
            outside!.Keys.Remove(file); await outside.Reload();
            return Results.Json(new { text = "Signed out: the sign-in is gone from this PC. Signing in again means typing it again." });
        });
        app.MapPost("/api/connections/{system}/test", async (string system) =>
        {
            if (NoConnect() is { } no) return no;
            try { return Results.Json(new { text = await outside!.Test(system) }); }
            catch (Exception e) when (e is not OperationCanceledException) { return Results.Json(new { error = e.Message }); }
        });
        app.MapPost("/api/connections/bring-over", async () =>
        {
            if (NoConnect() is { } no) return no;
            var got = outside!.Keys.BringOver(outside.Keys.OldFolder); await outside.Reload();
            return Results.Json(got.Count == 0 ? new { error = "Nothing was brought over: ATS-Next has sign-ins of its own already, or the old station has none." } : (object)new { text = $"Brought over from the old station: {string.Join(", ", got)}." });
        });
        // Tech desks: back-office desks that keep one set of records through a folder in the ATS-Next drive (Station.Desks.cs).
        app.MapGet("/api/desks", () =>
        {
            lock (gate)
            {
                var d = station.DeskStatus();
                return Results.Json(new
                {
                    d.On, d.Folder, d.Waiting, d.SyncedAt, d.Desks, problem = desks.Problem, offline = desks.Offline, office = station.Office,
                    google = outside?.GoogleLinked == true, drive = outside?.GoogleDrive == true, practice = outside == null,
                    notUsed = station.DeskNotUsedList().Select(n => new { n.Id, n.At, n.By, n.What, n.Why }),
                    sheets = desks.Sheets.Known, turns = desks.Sheets.Held, sheetsAllowed = keys.Permission != "",
                });
            }
        });
        static string FolderId(string link) => System.Text.RegularExpressions.Regex.Match(link.Trim(), @"folders/([\w-]+)") is { Success: true } m ? m.Groups[1].Value
            : System.Text.RegularExpressions.Regex.IsMatch(link.Trim(), @"^[\w-]{10,}$") ? link.Trim() : "";
        IResult? NoDesks(string passphrase)
        {
            if (NoConnect() is { } no) return no;
            lock (gate) if (station.DeskOn) return Results.Json(new { error = "This desk is in a group already." });
            if (passphrase.Trim().Length < 8) return Results.Json(new { error = "The passphrase needs at least 8 characters. A few words together is best." });
            return null;
        }
        app.MapPost("/api/desks/start", async (DeskStartBody b) =>
        {
            if (NoDesks(b.Passphrase) is { } no) return no;
            try
            {
                var (folder, text) = await outside!.MakeDeskFolder(b.Name, [.. (b.ShareWith ?? "").Split([',', ';', ' ', '\n'], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)]);
                var key = await Task.Run(() => DeskCipher.KeyFrom(b.Passphrase, folder));
                keys.Keep(DeskLoop.KeyName(folder), key);
                lock (gate) station.StartDesks(folder);
                desks.Soon();
                return Results.Json(new { text = $"{text} This desk's records go up to it in a minute. On each other desk: Settings, Tech desks, Join, with the folder's link and the passphrase." });
            }
            catch (Exception e) when (e is DeskException or RefusedException) { return Results.Json(new { error = e.Message }); }
        });
        app.MapPost("/api/desks/join", async (DeskJoinBody b) =>
        {
            if (NoDesks(b.Passphrase) is { } no) return no;
            var folder = FolderId(b.Link);
            if (folder == "") return Results.Json(new { error = "Paste the folder's link from Google Drive (it has /folders/ in it)." });
            try
            {
                var name = await outside!.DeskFolderName(folder);
                var key = await Task.Run(() => DeskCipher.KeyFrom(b.Passphrase, folder));
                var (copies, _) = await outside.DeskList(folder, "copy", "");
                var newest = copies.OrderBy(c => c.Created, StringComparer.Ordinal).LastOrDefault();
                if (newest == null) return Results.Json(new { error = $"{name} has no copy of the records yet. Start ATS on the desk that started the group, wait a minute, and try again." });
                var copy = new DeskCipher(key).Open("copy/" + newest.Name, await outside.DeskRead(newest));
                if (copy == null) return Results.Json(new { error = "That is not the group's passphrase. Type it exactly as it was typed on the first desk." });
                var groupLive = System.Text.Json.JsonDocument.Parse(copy).RootElement.TryGetProperty("live", out var l) && l.ValueKind == System.Text.Json.JsonValueKind.True;
                lock (gate) if (groupLive == station.Settings.Practice) return Results.Json(new { error = groupLive ? "That group is live, and this is a practice copy: it can't join." : "That group is a practice one, and this desk is live: it can't join." });
                keys.Keep(DeskLoop.KeyName(folder), key);
                lock (gate) station.JoinDesks(folder);
                desks.Soon();
                return Results.Json(new { text = $"Joined {name}. This desk's records are replaced by the group's in a minute." });
            }
            catch (Exception e) when (e is DeskException or RefusedException) { return Results.Json(new { error = e.Message }); }
        });
        app.MapPost("/api/desks/leave", () =>
        {
            string folder;
            lock (gate) { folder = station.DeskFolder; station.LeaveDesks(); }
            try { if (folder != "") keys.Forget(DeskLoop.KeyName(folder)); } catch (RefusedException) { }
            return Results.Json(new { text = "This desk has left the group. Its records stay as they are, and nothing more goes up or comes down." });
        });
        app.MapPost("/api/desks/sync", () => { desks.Soon(); return Results.Json(new { text = "Syncing now." }); });
        app.MapPost("/api/desks/seen", () => { lock (gate) station.DeskNotUsedSeen(); return Results.Json(new { text = "" }); });
        // Help, About: where the records are, and when this program was built. File, Open the station folder: in Explorer.
        app.MapGet("/api/about", () =>
        {
            var built = Environment.ProcessPath is { } exe && File.Exists(exe) ? File.GetLastWriteTime(exe).ToString("yyyy-MM-dd HH:mm", System.Globalization.CultureInfo.InvariantCulture) : "";
            return Results.Json(new { folder = station.Folder, built });
        });
        app.MapPost("/api/folder", () =>
        {
            if (!OperatingSystem.IsWindows()) return Results.Json(new { error = $"The records are in {station.Folder}." });
            System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("explorer.exe", $"\"{station.Folder}\"") { UseShellExecute = true });
            return Results.Json(new { text = "" });
        });
        // The old station's shared Sheet: each hand-out and check-in done here goes to it as the old station's own record lines.
        app.MapGet("/api/old-station", () =>
        {
            lock (gate)
            {
                var o = station.OldStatus();
                return Results.Json(new
                {
                    o.On, o.Sheet, o.Waiting, o.Sent, o.SentAt, o.Since, name = OldStationSender.Name(station), problem = old.Problem, offline = old.Offline,
                    office = station.Office, practice = station.Settings.Practice, sheetsAllowed = keys.Permission != "", account = keys.Account,
                });
            }
        });
        app.MapPost("/api/old-station/connect", async (OldConnectBody b) =>
        {
            bool practice;
            lock (gate)
            {
                try { station.MayConnect(); } catch (RefusedException e) { return Results.Json(new { error = e.Message }); }
                if (station.Office) return Results.Json(new { error = "A front office doesn't send to the old station: IT's station does." });
                if (station.OldOn) return Results.Json(new { error = "This station already sends to the old station's Sheet. Disconnect first." });
                practice = station.Settings.Practice;
            }
            // Made-up hand-outs must never reach the real old station.
            if (practice && !b.Test) return Results.Json(new { error = "This is a practice copy. Connect it only to a test Sheet, never the old station's real one, and tick that it is a test Sheet." });
            if (keys.Permission == "") return Results.Json(new { error = "Allow Google Sheets on this computer first: Settings, Connections." });
            string sheet;
            try { sheet = GoogleSheets.IdFrom(b.Link); } catch (RefusedException e) { return Results.Json(new { error = e.Message }); }
            if (b.Passphrase.Length < 12) return Results.Json(new { error = "Type the old station's shared passphrase (it has at least 12 characters)." });
            try
            {
                var key = await Task.Run(() => OldSheetCipher.KeyFrom(b.Passphrase, sheet));
                if (await old.Refused(sheet, new OldSheetCipher(key)) is { } no) return Results.Json(new { error = no });
                keys.Keep(OldStationSender.KeyName(sheet), key);
                lock (gate) station.ConnectOld(sheet);
                old.Reset(); old.Poke();
                return Results.Json(new { text = "Connected. From now on each hand-out and check-in done here goes to the old station's Sheet. The old station adds it at its next sync." });
            }
            catch (Exception e) when (e is SheetException or RefusedException) { return Results.Json(new { error = e.Message }); }
        });
        app.MapPost("/api/old-station/disconnect", () =>
        {
            string sheet; int left;
            lock (gate) { sheet = station.OldSheet; left = station.DisconnectOld(); }
            try { if (sheet != "") keys.Forget(OldStationSender.KeyName(sheet)); } catch (RefusedException) { }
            old.Reset();
            return Results.Json(new { text = "Disconnected: nothing more goes to the old station." + (left == 0 ? "" : $" {left} {(left == 1 ? "row that hadn't gone yet was" : "rows that hadn't gone yet were")} dropped.") });
        });
        app.MapPost("/api/old-station/send", () => { old.Poke(); return Results.Json(new { text = "Sending now." }); });
        // Add a school, at IT: its folder and empty Sheet in the ATS-Next drive (Outside.MakeSchoolSheet), then connected as usual.
        app.MapPost("/api/schools/{id:long}/sheet", async (long id, SchoolSheetBody b) =>
        {
            if (NoConnect() is { } no) return no;
            string school;
            lock (gate) try { school = station.GetSchool(id).Name; } catch (RefusedException e) { return Results.Json(new { error = e.Message }); }
            (string Link, string Text) made;
            try { made = await outside!.MakeSchoolSheet(b.Folder, b.ShareWith ?? ""); }
            catch (Exception e) when (e is not OperationCanceledException) { return Results.Json(new { error = e.Message }); }
            var connect = false;
            lock (gate) if (view.SheetsAccount != "") { try { view.Do(d => d.ConnectMade(school, made.Link)); connect = true; } catch (RefusedException) { } }
            return Results.Json(new { text = connect ? $"{made.Text} Connecting it now: the setup card follows." : $"{made.Text} Now allow Google Sheets, then Connect a front office with its link.", link = made.Link });
        });
        // The checked rows of the Jamf list: add to ATS, set the type (ATS only), or change them in Jamf through the write lock.
        app.MapPost("/api/jamf/act", async (JamfActBody b) =>
        {
            List<JamfListed> rows;
            lock (gate)
                try
                {
                    station.MayChangeJamf();
                    if (b.What == "add") return Results.Json(new { text = station.JamfAddChecked(b.Serials) });
                    if (b.What == "type") return Results.Json(new { text = station.JamfSetTypes(b.Serials) });
                    if (b.What is not ("edit" or "tags" or "retire")) return Results.Json(new { error = "That isn't a change from the Jamf list." });
                    if (b.What == "retire" && (b.Building ?? "").Trim() == "") return Results.Json(new { error = "Give the Jamf building retired devices go to." });
                    rows = station.JamfChecked(b.Serials);
                }
                catch (RefusedException e) { return Results.Json(new { error = e.Message }); }
            if (outside?.JamfLinked != true) return Results.Json(new { error = "ATS-Next isn't signed in to Jamf on this PC (Settings, Connections)." });
            int sent = 0, locked = 0, same = 0; var skipped = new List<string>();
            foreach (var r in rows)
            {
                if (r.DeviceId is not { } id || r.Jamf == null) { skipped.Add($"{r.Serial}: {(r.Jamf == null ? "not in Jamf" : "not in ATS")}"); continue; }
                Device d; lock (gate) d = station.GetDevice(id);
                if (b.What == "tags" && r.AtsAsset == "") { skipped.Add($"{r.Serial}: no asset ID in ATS"); continue; }
                Outside.JamfDevice? j;
                try { j = await outside.FindJamf(r.Serial, r.Jamf.Kind); }
                catch (Exception e) when (e is not OperationCanceledException) { skipped.Add($"{r.Serial}: {e.Message.TrimEnd('.')}"); continue; }
                if (j == null) { skipped.Add($"{r.Serial}: Jamf doesn't have it now"); continue; }
                var plan = Station.JamfListPlan(j.Fields, b.What, r.AtsAsset, b.Building, b.Room, b.Po);
                var kind = b.What switch { "tags" => "Asset tag", "retire" => "Retired", _ => "Edit" };
                string state, note;
                if (plan.Count == 0) { (state, note) = ("matched", "Jamf has that already."); same++; }
                else
                    try
                    {
                        var back = await outside.PutJamf(j, plan);
                        var now = back == null ? [] : Station.JamfListPlan(back.Fields, b.What, r.AtsAsset, b.Building, b.Room, b.Po);
                        (state, note) = now.Count == 0 ? ("sent", "Checked: Jamf shows it now.") : ("unconfirmed", "Sent, but Jamf doesn't show it yet: look at the device in Jamf.");
                        sent++;
                    }
                    catch (SendLockedException e) { (state, note) = ("locked", e.Message); locked++; }
                    catch (Exception e) when (e is not OperationCanceledException) { skipped.Add($"{r.Serial}: {e.Message.TrimEnd('.')}"); continue; }
                lock (gate)
                {
                    station.JamfDone(d, kind, state, Plans.Text(plan), note);
                    if (b.What == "retire" && station.JamfRetireHere(d) is { } why) skipped.Add($"{(r.AtsAsset == "" ? r.Serial : r.AtsAsset)}: not decommissioned in ATS ({why})");
                }
            }
            var what = b.What switch { "tags" => "asset tags", "retire" => "retired devices", _ => "changes" };
            var text = $"Jamf {what}: {sent:N0} sent, {locked:N0} would send (locked, nothing left), {same:N0} already so.{(b.What == "retire" ? " The ones that could be are decommissioned in ATS." : "")}" +
                (skipped.Count == 0 ? "" : $" Not done ({skipped.Count:N0}): {string.Join("; ", skipped.Take(10))}{(skipped.Count > 10 ? "; ..." : "")}.");
            return Results.Json(new { text });
        });
        // A held device (Station.Hold.cs): when SolarWinds has it at a school being worked at, ATS follows and the hold clears.
        IResult Looked(long id, List<Outside.Answer> answers)
        {
            var site = answers.FirstOrDefault(a => a.System == "SolarWinds" && a.State == "found")?.Fields.FirstOrDefault(f => f.Name == "Site")?.Theirs ?? "";
            string settled = "";
            if (site != "") lock (gate) try { settled = station.SchoolFromSolarWinds(id, site)?.Sub ?? ""; } catch (RefusedException) { }
            return Results.Json(new { answers, stopped = outside!.Gate.Stopped, settled });
        }
        Look("/api/person/{id:long}", view.Person);
        Look("/api/collections/{id:long}", view.Collection);
        Look("/api/audits/{id:long}", view.Audit);
        Look("/api/recycles/{id:long}", view.Recycle);
        app.MapGet("/api/repairs", (bool? finished) => { lock (gate) return Results.Json(view.Repairs(finished == true)); });
        app.MapGet("/api/loaners", () => { lock (gate) return Results.Json(view.Loaners()); });
        app.MapGet("/api/everyone", () => { lock (gate) return Results.Json(view.Everyone()); });
        app.MapGet("/api/carts", () => { lock (gate) return Results.Json(view.Carts()); });
        Look("/api/carts/{id:long}", view.Cart);
        Look("/api/carts/{id:long}/labels", view.Labels);
        app.MapGet("/api/cards", (string? grade, bool? without) => { lock (gate) return Results.Json(view.Cards(grade ?? "", without == true)); });
        app.MapPost("/api/name-label", (NameLabelBody b) => Results.Json(View.NameLabel(b.Name, b.Id, b.Copies)));
        // On the Brother, outside the lock (it takes seconds). Not recorded, like the paper ones.
        app.MapPost("/api/name-label/brother", async (NameLabelBody b) =>
        {
            Labels.Job? job; string error;
            try { lock (gate) (job, error) = labels.ForName(station.Settings, NameLabel.Make(b.Name, b.Id, Math.Min(b.Copies, 10))); }
            catch (RefusedException e) { (job, error) = (null, e.Message); }
            var done = job == null ? new Labels.Outcome(false, error, 0) : await labels.Print(job);
            return Results.Json(new { error = done.Error, copies = done.Ok ? done.Copies : 0 });
        });
        app.MapGet("/api/report", (string key, DateOnly from, DateOnly to, string? grade, long? before, long? after, bool? everywhere) => { lock (gate) { try { return Results.Json(view.Report(key, from, to, grade ?? "", before ?? 0, after ?? 0, everywhere == true)); } catch (RefusedException) { return Results.NotFound(); } } });
        // A Brother label: made ready inside the lock, printed outside it (it takes seconds), then recorded. Id 0 is a test label.
        app.MapPost("/api/label", async (LabelBody b) =>
        {
            Labels.Job? job = null; var error = "";
            lock (gate)
            {
                if (station.NeedsSignIn) error = Station.SignInFirst;
                else if (b.Id == 0) (job, error) = labels.For(station.Settings, "00000", "TESTLABEL");
                else
                    try { var d = station.GetDevice(b.Id); (job, error) = d.Asset == "" ? (null, $"{d.Serial} has no asset ID, so it has no label.") : labels.For(station.Settings, d.Asset, d.Serial); }
                    catch (RefusedException e) { error = e.Message; }
            }
            var done = job == null ? new Labels.Outcome(false, error, 0) : await labels.Print(job);
            lock (gate) return Results.Json(Send(d => d.LabelOutcome(b.Id, done.Copies, done.Error)));
        });
        // The student label after a hand-out (Student label on): printed outside the lock, then only a failure is said.
        app.MapPost("/api/name-label/handout", async (NameLabelBody b) =>
        {
            Labels.Job? job; string error;
            try { lock (gate) (job, error) = labels.ForName(station.Settings, NameLabel.Make(b.Name, b.Id, 1)); }
            catch (RefusedException e) { (job, error) = (null, e.Message); }
            var done = job == null ? new Labels.Outcome(false, error, 0) : await labels.Print(job);
            lock (gate) return Results.Json(Send(d => d.NameLabelOutcome(done.Error)));
        });
        app.MapGet("/api/label/printers", async () => Results.Json(await labels.Printers()));
        app.MapGet("/api/label/templates", () => Results.Json(labels.Templates()));
        // Settings, Browse..., Choose a file...: the Windows Open dialog on this computer. Null when closed without a file.
        app.MapPost("/api/label/pick", async () =>
        {
            try { var file = await FilePicker.Template(labels.PickFolder()); return Results.Json(new { path = file == null ? null : labels.Setting(file) }); }
            catch (RefusedException e) { return Results.Json(new { error = e.Message }); }
        });
        app.MapGet("/api/log", (string? q, long? before, int? count) => { lock (gate) return Results.Json(station.AdminLog(q ?? "", before ?? long.MaxValue, Math.Clamp(count ?? 200, 1, 200))); });
        app.MapGet("/api/backups", () => { lock (gate) return Results.Json(view.Backups()); });

        // A list to import: read, looked at as often as needed, then brought in. Only the last one read is kept.
        app.MapPost("/api/list/read", async (HttpContext ctx, string kind, string name) =>
        {
            using var ms = new MemoryStream();
            await ctx.Request.Body.CopyToAsync(ms);
            lock (gate) return Results.Json(view.ReadList(kind, name, ms.ToArray()));
        });
        app.MapPost("/api/list/plan", (PlanBody b) => { lock (gate) return Results.Json(view.Plan(b.Kind, b.Values, b.Replace)); });

        void Act<T>(string path, Action<Desk, T> act) => app.MapPost(path, (T body) => { lock (gate) return Results.Json(Send(d => act(d, body))); });
        Act<ScanBody>("/api/scan", (d, b) => d.Scan(b.Text, b.Typed));
        Act<AnswerBody>("/api/answer", (d, b) => d.Answer(b.Id, b.Value));
        Act<PressBody>("/api/press", (d, b) => d.Press(b.Banner, b.Button));
        Act<ModeBody>("/api/mode", (d, b) => d.SetMode(b.Mode));
        Act<DoBody>("/api/do", (d, b) => d.Do(b.Key, b.Action));
        Act<FillBody>("/api/fill", (d, b) => d.Fill(b.Id, b.Values, b.Typed));
        app.MapPost("/api/cancel", () => { lock (gate) return Results.Json(view.After(d => d.Cancel())); });
        app.MapPost("/api/undo", () => { lock (gate) return Results.Json(Send(d => d.UndoLast())); });
        Act<UndoBody>("/api/undo-step", (d, b) => d.UndoStep(b.Id));
        Act<PlanBody>("/api/list/apply", (d, b) => d.Import(view.PlanFor(b.Kind, b.Values, b.Replace), b.Shown));
        Act<Dictionary<string, string>>("/api/settings", (d, b) => d.SaveSettings(b));
        Act<NameBody>("/api/restore", (d, b) => d.AskRestore(b.Name));
        app.MapPost("/api/backup", () => { lock (gate) return Results.Json(view.After(d => d.BackUpNow())); });
        Act<RecycleBody>("/api/recycle", (d, b) => d.Recycle(b.List, b.Rows, b.Action));
        Act<PileBody>("/api/batch", (d, b) => d.Take(b.Devices));
        Act<OptionBody>("/api/option", (d, b) =>
        {
            switch (b.Name)
            {
                case "bulkSwap": d.SetBulkSwap(b.Value == "true"); break;
                case "bulkReturn": d.SetBulkReturn(b.Value == "true"); break;
                case "batch": d.SetBatch(b.Value); break;
                case "checkLabels": d.SetCheckLabels(b.Value == "true"); break;
                case "slot" when int.TryParse(b.Value, out var n): d.PickSlot(n); break;
                case "loansDue": d.SetLoansDue(b.Value == "true"); break;
                case "workingOn": d.SetWorkingOn(b.Value); break;
                case "school": d.SetSchool(b.Value); break;
                case "covers": d.SetCovers(b.Value.Split('\n')); break;   // one school to a line
                case "tagType": d.SetTagType(b.Value); break;
                case "tagBuilding": d.SetTagBuilding(b.Value); break;
                case "serialMustContain": d.SetSerialMustContain(b.Value); break;
                case "nameLabel": d.SetNameLabel(b.Value == "true"); break;
                case "nameLabelTemplate": d.SetNameLabelTemplate(b.Value); break;
            }
        });

        // Copies: when it starts, every few minutes if something changed, and when it stops.
        var stopped = false; var copied = DateTime.UtcNow; var minute = TimeSpan.FromMinutes(1);
        void Copy(bool last)
        {
            lock (gate)
            {
                if (stopped) return;
                stopped = last; copied = DateTime.UtcNow;
                try { station.Backup(); view.BackupProblem = ""; }
                // Whatever it is: a copy that fails is shown on the screen, and never stops the work.
                catch (Exception e) { view.BackupProblem = e.Message; }
            }
        }
        var timer = new Timer(_ => { if (DateTime.UtcNow - copied >= TimeSpan.FromMinutes(station.Settings.BackupEveryMinutes) - minute / 2) Copy(false); }, null, Timeout.InfiniteTimeSpan, Timeout.InfiniteTimeSpan);
        app.Lifetime.ApplicationStarted.Register(() => { Copy(false); timer.Change(minute, minute); sharing.Start(); });
        app.Lifetime.ApplicationStopping.Register(() => { timer.Dispose(); sharing.Dispose(); Copy(true); });

        var asm = Assembly.GetExecutingAssembly();
        var files = asm.GetManifestResourceNames().Where(n => n.StartsWith("web/", StringComparison.Ordinal)).ToDictionary(n => n[3..], StringComparer.Ordinal);
        app.MapGet("/{**path}", (HttpContext ctx) =>
        {
            var path = ctx.Request.Path == "/" ? "/index.html" : ctx.Request.Path.Value!;
            if (!files.TryGetValue(path, out var name)) return Results.NotFound();
            ctx.Response.Headers.CacheControl = path.StartsWith("/assets/", StringComparison.Ordinal) ? "public, max-age=31536000, immutable" : "no-cache";
            return Results.Stream(asm.GetManifestResourceStream(name)!, Path.GetExtension(path) switch
            {
                ".html" => "text/html; charset=utf-8", ".js" => "text/javascript; charset=utf-8", ".css" => "text/css; charset=utf-8",
                ".svg" => "image/svg+xml", ".woff2" => "font/woff2", _ => "application/octet-stream",
            });
        });
        return app;
    }
}
