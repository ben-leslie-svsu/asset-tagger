using System.Text;
using Ats.Data;
using Ats.Data.Import;
using Microsoft.Data.Sqlite;

namespace Ats.Core.Tests;

/// <summary>A clock the test moves.</summary>
sealed class Clock : TimeProvider
{
    public DateTimeOffset Time = new(2026, 12, 21, 17, 0, 0, TimeSpan.Zero);
    public override DateTimeOffset GetUtcNow() => Time;
    public void Pass(double seconds) => Time = Time.AddSeconds(seconds);
}

/// <summary>
/// A scan desk on made-up records, brought in by the real importer.
/// 1001 Ada (1000001), 1002 Ben (1000002); 1003 and 1004 spare; 1005 broken; 1006 not collected from Cy (1000003), who has 1007;
/// 1008 a loaner; 1009 a loaner out to Dee (1000004), late; 1010 stolen; 1011 missing, with Eli (1000005); 1012 with Pat (staff);
/// 1013 in cart C1; 1014 in repair; 1015 to 1018 not on anything, 1016 waiting on an old list.
/// </summary>
sealed class Room : IDisposable
{
    readonly string _dir = Directory.CreateTempSubdirectory("ats-core-").FullName;
    public Clock Clock { get; } = new();
    public string Db { get; }
    /// <summary>Who is at the PC, from the next start.</summary>
    public string User { get; set; } = "sam";
    public Station Station { get; private set; }
    public Desk Desk { get; private set; }

    public Room(string config = """{"SerialMustContain":"CND","AskCheckInReason":false}""", params (string Name, string Text)[] more)
    {
        var data = Directory.CreateDirectory(Path.Combine(_dir, "data")).FullName;
        void Csv(string name, params string[] lines) => File.WriteAllLines(Path.Combine(data, name), lines, new UTF8Encoding(true));
        File.WriteAllText(Path.Combine(_dir, "config.json"), config);
        Csv("asset_ids.csv", ["AssetID", .. Enumerable.Range(1001, 18).Select(i => $"3{i}")]);
        Csv("schools.csv", "School,Grade,OU", "North School,,/North", "South School,,/South");
        Csv("students.csv", "StudentID,Name,Grade,Homeroom,Email", "1000001,Ada Lark,05,Room 1,", "1000002,Ben Moss,6,,", "1000003,Cy Reed,6,,", "1000004,Dee Holt,7,,", "1000005,Eli Voss,7,,",
            "1000006,Fay Marsh,8,,", "1000007,Fay Mars Lind,8,,", "1000008,Gus O'Dell,8,,");
        Csv("staff.csv", "Email,Name,School,Role", "pat@example.org,Pat Quill,North School,Para");
        Csv("assignments.csv", ["AssetID,Serial,Status,TimestampUtc,Operator,Notes", .. Enumerable.Range(1001, 14).Select(i => $"3{i},5CND{i}X,Assigned,2026-09-01T12:00:00Z,sam,")]);
        const string sep = "2026-09-02T12:00:00Z", oct = "2026-10-02T12:00:00Z";
        Csv("issues.csv", "AssetID,Serial,StudentID,StudentName,Action,TimestampUtc,Operator,Notes",
            $"31001,5CND1001X,1000001,Ada Lark,Issued,{sep},sam,", $"31002,5CND1002X,1000002,Ben Moss,Issued,{sep},sam,", $"31006,5CND1006X,1000003,Cy Reed,Issued,{sep},sam,",
            $"31006,5CND1006X,1000003,Cy Reed,Returned,{oct},sam,returned on the record: replaced by 31007 in a bulk hand-out (old device not collected yet)", $"31007,5CND1007X,1000003,Cy Reed,Issued,{oct},sam,",
            $"31011,5CND1011X,1000005,Eli Voss,Issued,{sep},sam,", $"31012,5CND1012X,pat@example.org,Pat Quill,Issued,{sep},sam,", $"31003,5CND1003X,1000006,Fay Marsh,Issued,{sep},sam,", $"31003,5CND1003X,1000006,Fay Marsh,Returned,{oct},sam,");
        Csv("device-status.csv", "AssetID,Serial,Status,TimestampUtc,Operator,Notes", $"31005,5CND1005X,Broken,{oct},sam,cracked screen", $"31006,5CND1006X,NotCollected,{oct},sam,\"from Cy Reed (1000003), replaced by 31007\"",
            $"31010,5CND1010X,Stolen,{oct},sam,Lost: on the bus", $"31014,5CND1014X,InRepair,{oct},sam,screen");
        Csv("repairs.csv", "RepairID,Event,AssetID,Serial,StudentID,Problem,Ticket,LoanerAssetID,Outcome,TimestampUtc,Operator", $"R1,Opened,31014,5CND1014X,,screen,,,,{oct},sam");
        Csv("loaner-pool.csv", "AssetID,Serial,Action,School,TimestampUtc,Operator,Notes", $"31008,5CND1008X,Added,,{sep},sam,", $"31009,5CND1009X,Added,,{sep},sam,");
        Csv("loans.csv", "LoanId,Event,AssetID,Serial,StudentID,StudentName,DueUtc,TimestampUtc,Operator,Notes", "L1,Out,31009,5CND1009X,1000004,Dee Holt,2026-12-18T20:30:00Z,2026-12-18T13:00:00Z,sam,");
        Csv("missing.csv", "AssetID,Serial,Event,StudentID,TimestampUtc,Operator,Notes", $"31011,5CND1011X,Missing,1000005,{oct},sam,");
        Csv("carts.csv", "CartID,School,Name,OU,Slots", "C1,North School,Cart one,,10"); Csv("cart-log.csv", "TimestampUtc,AssetID,Serial,CartID,Slot,Action,Operator,Notes", $"{sep},31013,5CND1013X,C1,3,In,sam,");
        Csv("old-list.csv", "AssetID,Serial,StudentID,StudentName,StudentText,Source,Row,ImportedUtc", "31016,,,,,old.csv,2,", ",5CND9999X,,,,old.csv,3,");
        foreach (var (name, text) in more) { Directory.CreateDirectory(Path.GetDirectoryName(Path.Combine(data, name))!); File.WriteAllText(Path.Combine(data, name), text, new UTF8Encoding(true)); }
        var output = Path.Combine(_dir, "new");
        var run = ImportRun.Run(data, output);
        Assert.True(run.Outcome == Outcome.Match, run.Report);
        Db = Path.Combine(output, ImportRun.DatabaseName);
        (Station, Desk) = Start();
    }

    (Station, Desk) Start() { var s = new Station(Db, "test-pc", User, Clock); return (s, new(s)); }

    /// <summary>Close the program and open it again.</summary>
    public void Restart() { Station.Dispose(); (Station, Desk) = Start(); }

    public Room Scan(params string[] values) { foreach (var v in values) { Desk.Scan(v, false); Said(); } return this; }
    /// <summary>Set, the front office's "What is wrong with it?" is answered with it at once, as when the tests don't look at it.</summary>
    public string? SaysWhatIsWrong;
    /// <summary>Set, a student with no device on record who gets a loaner at the front office hands nothing in.</summary>
    public bool NothingHandedIn;
    void Said()
    {
        if (SaysWhatIsWrong is { } said && Desk.Ask is { Kind: "form", Title: "What is wrong with it?" }) Fill(("problem", said));
        if (NothingHandedIn && Desk.Ask == null && Sub.Contains("they have none on record") && Desk.Banner.Buttons.Any(b => b.Text == "No, just the loaner")) Press("No, just the loaner");
    }
    public Room Mode(ScanMode m) { Desk.SetMode(m); return this; }
    public string Main => Desk.Banner.Main;
    public string Sub => Desk.Banner.Sub;
    public void Answer(string? value) { Assert.NotNull(Desk.Ask); Desk.Answer(Desk.Ask.Id, value); }
    public void Press(string text) { var i = Desk.Banner.Buttons.ToList().FindIndex(b => b.Text == text); Assert.True(i >= 0, $"No button '{text}' on {Main}"); Desk.Press(Desk.Banner.Id, i); Said(); }
    /// <summary>Fills in the form on the screen and sends it.</summary>
    public void Fill(params (string Name, string Value)[] values)
    {
        Assert.Equal("form", Desk.Ask?.Kind);
        foreach (var (name, _) in values) Assert.Contains(Desk.Ask!.Fields!, f => f.Name == name);
        var all = Desk.Ask!.Fields!.ToDictionary(f => f.Name, f => f.Value);
        foreach (var (name, value) in values) all[name] = value;
        Desk.Fill(Desk.Ask.Id, all, []);
    }
    public Room Do(string asset, string action) { Assert.Contains(Desk.DeviceActions(Device(asset)), a => a.Name == action); Desk.Do("d" + Device(asset).Id, action); return this; }
    public Device Device(string asset) => Station.Find(asset).Device ?? throw new InvalidOperationException($"{asset} is on nothing");
    public string Holder(string asset) => Device(asset).Holder?.PersonKey ?? "";
    /// <summary>Everything the records say now, apart from the history: the same before and after means nothing changed.</summary>
    public string Everything() => string.Join('\n', Station.TaggedDevices().Select(d => $"{d.Asset}|{d.Serial}|{d.Status}|{d.Condition}|{d.ConditionNote}|{d.ConditionAt}|{d.Returned}|{d.Flag}|{d.Holder}|{d.Holder?.Since}|{d.Holder?.Due}|{d.Holder?.Loan}|{d.LabelNeeded}|{d.Loaner}|{d.Type}|{d.Building}|{d.Cart}|{d.MissingSince}").Append($"next {Station.NextId()}")
        .Concat(new[] { "building", "building_ou", "cart", "repair", "missing", "maintenance", "cart_slot", "no_device", "old_list_waiting", "scan_list", "scan_list_row" }.SelectMany(Dump)));
    IEnumerable<string> Dump(string table) { using var cn = Database.Open(Db); return [.. cn.Rows($"SELECT '{table}', * FROM {table}").Select(r => string.Join('|', r)).Order(StringComparer.Ordinal)]; }
    public object? Sql(string sql, params object?[] args) { using var cn = Database.Open(Db); return cn.Scalar(sql, args); }

    public void Dispose() { Station.Dispose(); SqliteConnection.ClearAllPools(); Directory.Delete(_dir, true); }
}
