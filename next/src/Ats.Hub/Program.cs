using System.Diagnostics;
using Ats.Core;
using Ats.Data.Import;
using Ats.Hub;
using Microsoft.Data.Sqlite;

// ats [--db <ats.db>] [--port <n>] [--demo] [--office] [--leave-office] [--no-browser] [--station-data <folder> | --no-outside]. For the tests: --no-schools leaves them out of the made-up records.
string? db = null; var port = 5280; var demo = false; var schools = true; var browser = true; var office = false; var leave = false;
string? stationData = null; var outsideLinks = true; var goLive = false;
for (var i = 0; i < args.Length; i++)
    switch (args[i])
    {
        case "--db" when i + 1 < args.Length: db = args[++i]; break;
        case "--port" when i + 1 < args.Length && ushort.TryParse(args[i + 1], out var n): port = n; i++; break;
        case "--demo": demo = true; break;
        case "--no-schools": schools = false; break;
        case "--no-browser": browser = false; break;
        case "--office": office = true; break;         // the made-up records as a front office has them
        case "--leave-office": leave = true; break;    // the front office's PIN is lost
        case "--station-data" when i + 1 < args.Length: stationData = args[++i]; break;   // where the station keeps its sign-ins
        case "--no-outside": outsideLinks = false; break;
        case "--go-live": goLive = true; break;        // once, at the cut-over: this database's records count, and are sent out
        default: Console.WriteLine("ats [--db <the database>] [--port <number>] [--demo [--office]] [--leave-office] [--no-browser] [--station-data <folder> | --no-outside] [--go-live]"); return 2;
    }
// Not "localhost": a browser tries [::1] for that first, where another program could be listening.
var address = $"http://127.0.0.1:{port}/";

// Already running: show it, rather than start a second one on the same records.
if (await Running(address)) { Console.WriteLine($"ATS is already running at {address}"); if (browser) Open(address); return 0; }

try
{
    if (!demo && db == null)
    {
        db = Path.Combine(OperatingSystem.IsWindows() ? @"C:\ATS-next" : Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "ATS-next"), ImportRun.DatabaseName);
        if (!File.Exists(db))
        {
            Console.WriteLine($"There is no database at {db}. Run ats-import first to make one from the station's records.\n");
            Console.Write("Type where the database is, or just press Enter to try ATS with made-up records: ");
            db = Console.ReadLine()?.Trim().Trim('"');
            demo = string.IsNullOrEmpty(db);
        }
    }
    if (demo) db = Demo.Create(port, schools, office);
    if (Directory.Exists(db)) db = Path.Combine(db, ImportRun.DatabaseName);
    if (!File.Exists(db)) { Console.WriteLine($"There is no database at {db}."); Wait(); return 2; }

    // Two programs on one database would each think they were the only one scanning.
    using var only = ImportRun.Claim(db);
    using var station = new Station(db, Environment.MachineName, Environment.UserName);
    if (goLive && station.Settings.Practice)
    {
        if (demo) { Console.WriteLine("Made-up records never go live."); Wait(); return 2; }
        Console.Write($"{db} goes live: from now on what is done here counts, and changes are sent to Google, Jamf and SolarWinds.\nThe old ATS must not be used any more. Type LIVE to go on: ");
        if (Console.ReadLine()?.Trim() != "LIVE") { Console.WriteLine("Nothing was changed."); Wait(); return 2; }
        station.Settings.GoLive();
        Console.WriteLine("Live.");
    }
    var live = !station.Settings.Practice;

    if (demo && office) Demo.OpenOffice(station);
    if (demo && !office) Demo.Jamf(station);
    if (leave && station.Office) { station.ResetOffice(); Console.WriteLine("This computer is a tech desk again, and the front office PIN is gone."); }

    // Read-only links to Google, Jamf and SolarWinds, with the station's own sign-ins. Never with made-up records.
    Outside? outside = null;
    if (!demo && outsideLinks)
    {
        stationData ??= Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Documents", "asset-tagger", "data");
        // Only a live database sends to Google, SolarWinds and Jamf. A practice one records what would be sent (Sending.cs).
        bool sendToGoogle = live, sendToSolarWinds = live, sendToJamf = live;
        // ATS-Next's own sign-ins, beside the database (Settings > Connections). The old station's are brought over only when a
        // tech presses Bring over there: never by itself, so a copy started for a test never gets them.
        var keys = new StationSignIns(Path.Combine(station.Folder, "sign-ins"), station.Folder) { OldFolder = Path.GetFullPath(stationData) };
        outside = new Outside(keys, sendToGoogle: sendToGoogle, sendToSolarWinds: sendToSolarWinds, sendToJamf: sendToJamf);
    }

    // A label template named without a full path: beside the database, or in the station's folder (templates\Brother\...).
    var usual = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Documents", "asset-tagger");
    var stationFolder = stationData == null ? usual : Path.GetDirectoryName(Path.GetFullPath(stationData))!;
    var labels = new Labels(demo, [station.Folder, stationFolder, usual]);
    var app = Web.Build(station, port, demo, outside, labels);
    await app.StartAsync();
    Console.WriteLine($"ATS ({(live ? "live" : demo ? "practice, made-up records" : "practice")}) is running at {address}\nKeep this window open. Close it to stop ATS.");
    if (outside?.Status is { } s) Console.WriteLine($"Links (ATS-Next's own sign-ins, in {outside.Keys.Folder}): {Linked(s)}. {(live ? "Changes are sent to them." : "Sending to change them is locked (practice).")}");
    if (browser) Open(address);
    await app.WaitForShutdownAsync();
    return 0;
}
catch (Exception e) when (e is IOException or UnauthorizedAccessException or ImportException or InvalidOperationException or SqliteException)
{
    Console.WriteLine($"\nATS can't start: {e.Message}");
    Wait();
    return 1;
}

static async Task<bool> Running(string address)
{
    // Nothing on the port: nothing to ask. Windows takes a second or more to refuse a connection, which every start waited for.
    try { var free = new System.Net.Sockets.TcpListener(System.Net.IPAddress.Loopback, new Uri(address).Port); free.Start(); free.Stop(); return false; }
    catch (System.Net.Sockets.SocketException) { /* Something is there: is it ATS? */ }
    try { using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(1) }; return await http.GetStringAsync(address + "api/hello") == "ATS"; }
    catch (Exception e) when (e is HttpRequestException or TaskCanceledException) { return false; }
}

static void Open(string address)
{
    try { Process.Start(new ProcessStartInfo(address) { UseShellExecute = true }); }
    catch (Exception e) when (e is System.ComponentModel.Win32Exception or InvalidOperationException or PlatformNotSupportedException) { Console.WriteLine($"Open {address} in a browser."); }
}

static string Linked(object s)
{
    var j = System.Text.Json.JsonSerializer.SerializeToElement(s);
    var on = new[] { ("google", "Google"), ("jamf", "Jamf"), ("solarWinds", "SolarWinds") }.Where(x => j.GetProperty(x.Item1).GetBoolean()).Select(x => x.Item2).ToList();
    return on.Count == 0 ? "none" : string.Join(", ", on);
}

static void Wait() { if (Console.IsInputRedirected) return; Console.WriteLine("\nPress Enter to close."); Console.ReadLine(); }
