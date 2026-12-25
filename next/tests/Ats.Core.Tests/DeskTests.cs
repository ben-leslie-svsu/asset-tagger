using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using Ats.Data;

namespace Ats.Core.Tests;

/// <summary>The group's folder in memory. Drive's clock moves a second with every file; a file can be listed late.</summary>
sealed class FakeFolder : IDeskFolder
{
    public DateTimeOffset Time = new(2026, 12, 21, 17, 0, 0, TimeSpan.Zero);
    public readonly List<(string Kind, DeskFile File, byte[] Body)> Files = [];
    public readonly HashSet<string> Hidden = [], Trashed = [];
    readonly Dictionary<string, string> _by = [];
    public bool Off, HideNext;
    static string Iso(DateTimeOffset t) => t.UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ss.fffZ", CultureInfo.InvariantCulture);
    Task Net() => Off ? throw new DeskException("no internet", true) : Task.CompletedTask;

    public async Task<(List<DeskFile> Files, DateTimeOffset Now)> List(string kind, string from)
    {
        await Net();
        return ([.. Files.Where(f => f.Kind == kind && !Hidden.Contains(f.File.Id) && !Trashed.Contains(f.File.Id) && string.CompareOrdinal(f.File.Created, from) >= 0).Select(f => f.File)], Time);
    }
    public async Task<byte[]> Read(DeskFile file) { await Net(); return Files.Single(f => f.File.Id == file.Id).Body; }
    public async Task<List<DeskFile>> Mine(string kind, string desk, string before, int max)
    {
        await Net();
        return [.. Files.Where(f => f.Kind == kind && _by[f.File.Id] == desk && !Trashed.Contains(f.File.Id) && string.CompareOrdinal(f.File.Created, before) < 0).Select(f => f.File).Take(max)];
    }
    public async Task Trash(DeskFile file) { await Net(); Assert.True(Trashed.Add(file.Id)); }
    public async Task<DeskFile> Write(string kind, string desk, string name, byte[] body)
    {
        await Net(); Time = Time.AddSeconds(1);
        var f = new DeskFile(Guid.NewGuid().ToString("N"), name, Iso(Time)); Files.Add((kind, f, body)); _by[f.Id] = desk;
        if (HideNext) { Hidden.Add(f.Id); HideNext = false; }
        return f;
    }
    public int Logs => Files.Count(f => f.Kind == "log");
}

/// <summary>Two or three tech desks with one set of records, and a folder between them.</summary>
public sealed class DeskTests : IDisposable
{
    readonly FakeFolder _f = new();
    readonly byte[] _key = RandomNumberGenerator.GetBytes(32);
    readonly List<Room> _rooms = [];
    readonly Dictionary<Room, DeskSync> _sync = [];

    public void Dispose() { foreach (var r in _rooms) r.Dispose(); }

    Room Desk(bool start = false)
    {
        var r = new Room(); _rooms.Add(r);
        if (start) r.Station.StartDesks("folder1"); else r.Station.JoinDesks("folder1");
        _sync[r] = new(_f, r.Station, new Lock(), _key) { Settle = TimeSpan.Zero };
        return r;
    }
    async Task Sync(params Room[] rooms) { foreach (var r in rooms) await _sync[r].Once(); }
    /// <summary>A and B started and in step.</summary>
    async Task<(Room A, Room B)> Two() { var a = Desk(true); await Sync(a); var b = Desk(); await Sync(b); Same(a, b); return (a, b); }

    static void Same(Room a, Room b)
    {
        Assert.Equal(a.Everything(), b.Everything());
        Assert.Equal(Rows(a), Rows(b));
    }
    /// <summary>The shared records as every desk should have them, with keys in place of row numbers.</summary>
    static string Rows(Room r)
    {
        var sb = new StringBuilder();
        foreach (var x in new[] {
            "SELECT p.external_id, p.name, coalesce(p.grade,''), p.active FROM person p ORDER BY 1",
            "SELECT c.key, d.serial, p.external_id, c.kind, coalesce(c.ended_at,''), coalesce(c.due_at,'') FROM checkout c JOIN device d ON d.id = c.device_id JOIN person p ON p.id = c.person_id ORDER BY 1",
            "SELECT t.key, t.asset_id, d.serial, coalesce(t.ended_at,''), t.label_needed FROM tag t JOIN device d ON d.id = t.device_id ORDER BY 1",
            "SELECT serial, type, condition, returned, is_loaner, coalesce(hold_note,'') FROM device ORDER BY 1",
            "SELECT e.id, e.action, coalesce(d.serial,''), e.note, coalesce(e.undoes,'') FROM event e LEFT JOIN device d ON d.id = e.device_id ORDER BY 1",
            "SELECT r.key, coalesce(r.closed_at,''), r.ticket FROM repair r ORDER BY 1" })
            using (var cn = Database.Open(r.Db)) foreach (var row in cn.Rows(x)) sb.AppendLine(string.Join("|", row));
        return sb.ToString();
    }

    [Fact]
    public async Task A_desk_that_joins_gets_the_group_records()
    {
        var a = Desk(true); a.Scan("1000006", "31003"); await Sync(a);
        Assert.Single(_f.Files, f => f.Kind == "copy");
        var b = Desk(); Assert.NotEqual(a.Everything(), b.Everything());
        await Sync(b); Same(a, b);
        Assert.Equal("1000006", b.Holder("31003"));
    }

    [Fact]
    public async Task What_one_desk_does_reaches_the_other()
    {
        var (a, b) = await Two();
        a.Scan("1000006", "31003"); b.Mode(ScanMode.CheckIn).Scan("31001", "1000001");
        await Sync(a, b, a, b); Same(a, b);
        Assert.Equal("1000006", b.Holder("31003")); Assert.Equal("", a.Holder("31001"));
        Assert.Equal(0, b.Station.DeskStatus().Waiting); Assert.Equal(0, a.Station.DeskStatus().Waiting);
    }

    [Fact]
    public async Task The_first_to_reach_the_folder_wins()
    {
        var (a, b) = await Two();
        a.Scan("1000006", "31004"); b.Scan("1000008", "31004");
        Assert.Equal("1000008", b.Holder("31004"));
        await Sync(a, b);
        // B has A's now, and its own is waiting to be turned down.
        Assert.Equal("1000006", b.Holder("31004"));
        await Sync(a, b); Same(a, b);
        Assert.Equal("1000006", a.Holder("31004"));
        var no = Assert.Single(b.Station.DeskNotUsedList()); Assert.Contains("31004", no.Why); Assert.Contains("another desk first", no.Why);
        Assert.Empty(a.Station.DeskNotUsedList());
    }

    [Fact]
    public async Task Only_the_desk_that_did_it_tells_Google()
    {
        var (a, b) = await Two();
        long Asks(Room r) => (long)r.Sql("SELECT count(*) FROM google_send")!;
        var (wasA, wasB) = (Asks(a), Asks(b));
        a.Scan("1000006", "31003"); await Sync(a, b);
        Assert.Equal(wasA + 1, Asks(a)); Assert.Equal(wasB, Asks(b));
    }

    long WaitingFor(Room r, string serial) => (long)r.Sql("SELECT count(*) FROM google_send g JOIN device d ON d.id = g.device_id WHERE d.serial = ?1", serial)!;

    [Fact]
    public async Task Two_desks_tagging_with_the_same_id_the_first_one_keeps_it()
    {
        var (a, b) = await Two();
        a.Mode(ScanMode.Tag).Scan("5CND2001A");                       // A takes 31015
        b.Mode(ScanMode.Tag).Scan("5CND2002A");                       // so does B, on another serial
        b.Mode(ScanMode.HandOut).Scan("1000006", "5CND2002A");
        Assert.Equal(1, WaitingFor(b, "5CND2002A"));
        await Sync(a, b, a, b); Same(a, b);
        // A's tag came first: B's device isn't in the records, so its hand-out wasn't used either, and Google isn't told.
        Assert.Equal("5CND2001A", a.Device("31015").Serial);
        Assert.Equal(2, b.Station.DeskNotUsedList().Count);
        Assert.Equal(0, WaitingFor(b, "5CND2002A"));
    }

    [Fact]
    public async Task A_new_device_here_keeps_its_place_in_the_queues_when_another_desk_comes_first()
    {
        var (a, b) = await Two();
        a.Mode(ScanMode.Tag).Scan("5CND2001A");                       // A takes 31015
        b.Sql("UPDATE asset_id SET hold = 'on a label somewhere' WHERE asset_id = '31015'");
        b.Mode(ScanMode.Tag).Scan("5CND2002A");                       // B takes 31017
        b.Mode(ScanMode.HandOut).Scan("1000008", "5CND2002A");
        var was = (long)b.Sql("SELECT id FROM device WHERE serial = '5CND2002A'")!;
        await Sync(a, b, a, b); Same(a, b);
        Assert.NotEqual(was, (long)b.Sql("SELECT id FROM device WHERE serial = '5CND2002A'")!);    // another row number now
        Assert.Equal(1, WaitingFor(b, "5CND2002A"));                  // and what waits for Google followed it
        Assert.Equal("1000008", a.Holder("31017")); Assert.Empty(b.Station.DeskNotUsedList());
    }

    [Fact]
    public async Task What_is_done_after_the_other_desks_change_reaches_everybody()
    {
        var (a, b) = await Two();
        a.Scan("1000006", "31003"); await Sync(a, b);
        b.Mode(ScanMode.CheckIn).Scan("31003", "1000006"); await Sync(b, a); Same(a, b);
        Assert.Equal("", a.Holder("31003"));
    }

    [Fact]
    public async Task An_action_from_another_desk_can_be_undone_here()
    {
        var (a, b) = await Two();
        a.Scan("1000006", "31003"); await Sync(a, b);
        var id = (string)b.Sql("SELECT id FROM event WHERE action = 'handout.issued' ORDER BY seq DESC LIMIT 1")!;
        b.Station.Undo(id); Assert.Equal("", b.Holder("31003"));
        await Sync(b, a); Same(a, b);
        Assert.Equal("", a.Holder("31003"));
    }

    [Fact]
    public async Task A_list_brought_in_at_one_desk_reaches_the_other()
    {
        var (a, b) = await Two();
        var f = TableFile.Read("list.csv", Encoding.UTF8.GetBytes(string.Join("\r\n", "Student Number,Last Name,First Name,Grade Level,Homeroom Teacher", "1000001,Lark,Ada,5,Room 1", "1000009,New,Nia,5,Room 1")));
        a.Station.PlanList("students", f, Station.GuessColumns("students", f), false).Apply();
        await Sync(a, b); Same(a, b);
        Assert.Equal("Nia New", b.Station.FindPerson("1000009")!.Name);
    }

    [Fact]
    public async Task A_file_listed_late_has_the_records_made_again_in_order()
    {
        var (a, b) = await Two();
        _f.HideNext = true; a.Scan("1000006", "31004"); await Sync(a);    // Drive doesn't list it yet
        b.Scan("1000008", "31004"); await Sync(b, b);
        Assert.Equal("1000008", b.Holder("31004"));
        _f.Hidden.Clear();
        await Sync(b, a, b); Same(a, b);
        Assert.Equal("1000006", b.Holder("31004"));
        Assert.Single(b.Station.DeskNotUsedList());
    }

    [Fact]
    public async Task Three_desks_end_up_the_same_whatever_the_order()
    {
        var (a, b) = await Two(); var c = Desk(); await Sync(c); Same(a, c);
        a.Scan("1000006", "31003"); b.Mode(ScanMode.CheckIn).Scan("31001", "1000001"); c.Scan("1000008", "31003"); c.Mode(ScanMode.CheckIn).Scan("31002", "1000002");
        await Sync(c, b, a, c, b, a, c); Same(a, b); Same(b, c);
        Assert.Equal("1000008", a.Holder("31003"));
    }

    [Fact]
    public async Task A_practice_copy_never_joins_a_live_group()
    {
        var a = Desk(true); a.Station.Settings.GoLive(); await Sync(a);
        var b = Desk(); var was = b.Everything();
        var e = await Assert.ThrowsAsync<RefusedException>(() => _sync[b].Once());
        Assert.Contains("practice copy", e.Message); Assert.Equal(was, b.Everything());
    }

    [Fact]
    public async Task The_desk_whose_change_wasnt_used_tells_Google_again()
    {
        var (a, b) = await Two();
        a.Scan("1000006", "31004"); b.Scan("1000008", "31004");
        // B told Google about its own before it heard of A's.
        b.Sql("UPDATE google_send SET state = 'sent'");
        await Sync(a, b); await Sync(a, b); Same(a, b);
        Assert.Equal(1L, b.Sql("SELECT count(*) FROM google_send g JOIN device d ON d.id = g.device_id WHERE d.serial = '5CND1004X' AND g.state = 'waiting'"));
        Assert.Equal(1L, a.Sql("SELECT count(*) FROM google_send g JOIN device d ON d.id = g.device_id WHERE d.serial = '5CND1004X'"));
    }

    [Fact]
    public async Task Records_made_again_keep_the_old_stations_queue()
    {
        var a = Desk(true); await Sync(a);
        a.Sql("INSERT INTO outbox(event_id, target, payload, state) VALUES((SELECT id FROM event ORDER BY seq LIMIT 1), 'google', '{}', 'held')");
        a.Station.DeskLate(); await Sync(a);
        Assert.Equal(1L, a.Sql("SELECT count(*) FROM outbox"));
        // A desk joining with one of its own: what it pointed at isn't in the group's records, and it goes.
        var b = new Room(); _rooms.Add(b);
        b.Sql("INSERT INTO outbox(event_id, target, payload, state) VALUES((SELECT id FROM event ORDER BY seq LIMIT 1), 'google', '{}', 'held')");
        b.Station.JoinDesks("folder1"); _sync[b] = new(_f, b.Station, new Lock(), _key) { Settle = TimeSpan.Zero };
        await Sync(b); Same(a, b);
    }

    [Fact]
    public async Task Old_files_go_to_the_trash_and_a_desk_away_longer_starts_from_the_newest_copy()
    {
        var (a, b) = await Two();
        a.Scan("1000006", "31003"); await Sync(a, b); Same(a, b);
        var old = _f.Files.Where(f => f.Kind is "log" or "copy").Select(f => f.File.Id).ToList();
        Assert.Empty(_f.Trashed);
        // Eight days on, with B turned off all that time.
        _f.Time = _f.Time.AddDays(8);
        a.Mode(ScanMode.CheckIn).Scan("31001", "1000001"); await Sync(a);
        Assert.Contains(_f.Files, f => f.Kind == "copy" && _f.Trashed.Contains(f.File.Id));
        Assert.Contains(_f.Files, f => f.Kind == "log" && _f.Trashed.Contains(f.File.Id));
        Assert.All(_f.Trashed, t => Assert.Contains(t, old));
        Assert.DoesNotContain(_f.Files.Where(f => f.Kind == "copy").OrderBy(f => f.File.Created, StringComparer.Ordinal).Last().File.Id, _f.Trashed);
        await Sync(b); Same(a, b);
        Assert.Equal("", b.Holder("31001"));
    }

    [Fact]
    public async Task A_file_no_desk_can_read_is_gone_without_on_the_second_try()
    {
        var (a, b) = await Two();
        a.Scan("1000006", "31003"); await Sync(a);
        var i = _f.Files.FindLastIndex(f => f.Kind == "log"); _f.Files[i] = (_f.Files[i].Kind, _f.Files[i].File, new byte[64]);
        await Assert.ThrowsAsync<DeskException>(() => _sync[b].Once());
        await Sync(b);
        Assert.Contains(b.Station.DeskNotUsedList(), n => n.What.StartsWith("A file in the group's folder", StringComparison.Ordinal));
        b.Mode(ScanMode.CheckIn).Scan("31001", "1000001"); await Sync(b, a);
        Assert.Equal("", a.Holder("31001"));
    }

    [Fact]
    public async Task Offline_nothing_is_lost()
    {
        var (a, b) = await Two();
        _f.Off = true; a.Scan("1000006", "31003");
        await Assert.ThrowsAsync<DeskException>(() => _sync[a].Once());
        Assert.Equal(1, a.Station.DeskStatus().Waiting);
        _f.Off = false; await Sync(a, b, a); Same(a, b);
    }
}
