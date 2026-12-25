using System.Security.Cryptography;

namespace Ats.Core.Tests;

/// <summary>Two tech desks in a group, and a front office whose Sheet whichever desk is on keeps up to date.</summary>
public sealed class DeskTurnTests : IDisposable
{
    const string Words = "correct horse battery", Fay = "1000006";
    static readonly (string, string) Students = ("students.csv", """
        StudentID,Name,Grade,Homeroom,Email,OU
        1000001,Ada Lark,05,Room 1,,/North/5
        1000002,Ben Moss,6,,,/North/6
        1000003,Cy Reed,6,,,/North/6
        1000004,Dee Holt,7,,,/North/7
        1000005,Eli Voss,7,,,/North/7
        1000006,Fay Marsh,8,,,/North/8
        1000007,Fay Mars Lind,8,,,/South/8
        1000008,Gus O'Dell,8,,,/South/8
        """);
    readonly FakeFolder _f = new(); readonly FakeSheets _g = new();
    readonly byte[] _key = RandomNumberGenerator.GetBytes(32);
    readonly Room _a, _b, _office;
    readonly Dictionary<Room, Dictionary<string, byte[]>> _keys = [];
    readonly Dictionary<Room, (DeskSync Sync, DeskTurns Turns, Lock Gate)> _d = [];
    readonly SheetSync _oa;

    public DeskTurnTests()
    {
        _a = new(more: Students); _a.Station.WorkAt("North School"); _a.Station.StartDesks("folder1"); Add(_a);
        _b = new(); _b.Station.WorkAt("North School"); _b.Station.JoinDesks("folder1"); Add(_b);
        _office = new() { SaysWhatIsWrong = "", NothingHandedIn = true };
        _office.Station.WorkAt("North School"); _office.Station.UseOffice(""); _office.User = "kim"; _office.Restart();
        _keys[_office] = [];
        _oa = new(_g, _office.Station, new Lock(), s => _keys[_office].GetValueOrDefault(s));
    }
    public void Dispose() { _a.Dispose(); _b.Dispose(); _office.Dispose(); }

    void Add(Room r)
    {
        var k = _keys[r] = []; var gate = new Lock();
        _d[r] = (new(_f, r.Station, gate, _key) { Settle = TimeSpan.Zero },
            new(_f, r.Station, gate, _key, _g, s => k.GetValueOrDefault(s), (s, v) => k[s] = v) { Settle = TimeSpan.Zero, Forget = s => k.Remove(s) }, gate);
    }
    SheetSync It(Room r) => new(_g, r.Station, _d[r].Gate, s => _keys[r].GetValueOrDefault(s));
    bool Holds(Room r) => _d[r].Turns.Holds("sheet1");
    /// <summary>One round of the desks, as DeskLoop does it.</summary>
    async Task Round(params Room[] rooms) { foreach (var r in rooms) { await _d[r].Sync.Once(); await _d[r].Turns.Round(); } }
    /// <summary>The front office and the Sheet, as Sharing does it: only the desk whose turn it is.</summary>
    async Task Go()
    {
        await _oa.Once(_office.Station.Shares().Single().Id);
        foreach (var r in new[] { _a, _b }.Where(Holds)) await It(r).Once(r.Station.Shares().Single().Id);
        await _oa.Once(_office.Station.Shares().Single().Id);
    }
    /// <summary>A has the Sheet, the front office is connected to it, and B knows about it.</summary>
    async Task Linked()
    {
        await Round(_a, _b);
        var key = (await It(_a).Connect("North School", "sheet1", Words)).Key; _keys[_a]["sheet1"] = key;
        await _d[_a].Turns.Connected("sheet1", "North School", key);
        _keys[_office]["sheet1"] = (await _oa.Connect("North School", "sheet1", Words)).Key;
        await Go(); Renewed(_office); await Go();
        await Round(_a, _b);
    }
    /// <summary>A is turned off: its turn runs out.</summary>
    void Quiet() { _f.Time = _f.Time.AddMinutes(11); _a.Clock.Pass(660); _b.Clock.Pass(660); }
    static void Renewed(Room r) => Assert.Equal("IT'S RECORDS ARE HERE", r.Main);

    [Fact]
    public async Task Another_desk_takes_the_turn_when_the_first_is_off()
    {
        await Linked();
        Assert.True(Holds(_a)); Assert.False(Holds(_b)); Assert.Empty(_b.Station.Shares());
        Assert.Equal(_keys[_a]["sheet1"], _keys[_b]["sheet1"]);

        _office.Scan(Fay, "31008"); Assert.Equal(Fay, _office.Holder("31008")); await Go();
        Assert.Equal(Fay, _a.Holder("31008"));
        await Round(_a, _b); Assert.Equal(Fay, _b.Holder("31008"));

        Quiet(); Assert.False(Holds(_a));
        await Round(_b); Assert.False(Holds(_b));
        await Round(_b); Assert.True(Holds(_b)); Assert.Single(_b.Station.Shares());
        await Go(); Renewed(_office); Assert.Equal(Fay, _office.Holder("31008"));

        _office.Desk.Cancel(); _office.Scan("31008"); Assert.Equal("LOANER BACK 31008", _office.Main); await Go();
        Assert.Equal("", _b.Holder("31008")); Assert.Empty(_b.Station.Clashes());

        // A is back: it gets what B did through the group's folder, and leaves the Sheet to B.
        await Round(_b, _a);
        Assert.Equal("", _a.Holder("31008")); Assert.False(Holds(_a)); Assert.True(Holds(_b));
        Assert.Equal(_a.Everything(), _b.Everything());
    }

    [Fact]
    public async Task A_desk_that_comes_back_in_time_keeps_its_turn_without_starting_over()
    {
        await Linked();
        _f.Time = _f.Time.AddMinutes(4); _a.Clock.Pass(240); _b.Clock.Pass(240);
        var before = _f.Files.Count(f => f.Kind == "turn");
        await Round(_a, _b);
        Assert.Equal(before + 1, _f.Files.Count(f => f.Kind == "turn"));
        Assert.True(Holds(_a)); Assert.False(Holds(_b));
        _office.Desk.Cancel(); _office.Scan(Fay, "31008"); await Go(); Assert.Equal(Fay, _a.Holder("31008"));
        Assert.NotEqual("IT'S RECORDS ARE HERE", _office.Main);
    }

    [Fact]
    public async Task Only_one_desk_gets_a_free_turn()
    {
        await Linked();
        Quiet();
        // Both take the free turn at the same moment: neither sees the other's file yet.
        await _d[_a].Sync.Once(); _f.HideNext = true; await _d[_a].Turns.Round();
        await Round(_b); _f.Hidden.Clear();
        await Round(_a, _b);
        Assert.False(Holds(_a)); Assert.True(Holds(_b));
        await Go(); Renewed(_office);
        _office.Desk.Cancel(); _office.Scan(Fay, "31008"); await Go();
        Assert.Equal(Fay, _b.Holder("31008")); Assert.Empty(_b.Station.Clashes());
        await Round(_b, _a); Assert.Equal(Fay, _a.Holder("31008"));
    }

    [Fact]
    public async Task A_Sheet_connected_before_the_group_is_shared_with_it()
    {
        var key = (await It(_a).Connect("North School", "sheet1", Words)).Key; _keys[_a]["sheet1"] = key;
        Assert.False(Holds(_a));
        await Round(_a, _b);
        Assert.True(Holds(_a)); Assert.Equal(key, _keys[_b]["sheet1"]); Assert.False(Holds(_b));
    }

    [Fact]
    public async Task Disconnecting_at_one_desk_lets_go_of_it_at_every_desk()
    {
        await Linked(); Quiet(); await Round(_b); await Round(_b); Assert.True(Holds(_b));
        await Round(_a); Assert.Single(_a.Station.Shares());
        _b.Station.DisconnectShare(_b.Station.Shares().Single().Id); await _d[_b].Turns.Disconnected("sheet1");
        Assert.False(Holds(_b));
        await Round(_a, _b);
        Assert.Empty(_a.Station.Shares()); Assert.False(_keys[_a].ContainsKey("sheet1")); Assert.False(Holds(_a));
        Quiet(); await Round(_a, _b); await Round(_a, _b);
        Assert.False(Holds(_a)); Assert.False(Holds(_b)); Assert.Empty(_b.Station.Shares());
    }

    [Fact]
    public async Task Records_made_again_keep_what_goes_to_the_front_office()
    {
        await Linked();
        _a.Mode(ScanMode.HandOut).Scan(Fay, "31005");
        long Count(string table) => (long)_a.Sql($"SELECT count(*) FROM {table}")!;
        var (seen, pending) = (Count("share_seen"), Count("share_out"));
        Assert.True(seen > 0);
        _a.Station.DeskLate(); await _d[_a].Sync.Once();
        Assert.Equal((seen, pending), (Count("share_seen"), Count("share_out")));
        await Go(); Assert.Empty(_a.Station.Clashes());
    }

    [Fact]
    public async Task Old_turn_files_go_to_the_trash()
    {
        await Linked();
        var old = _f.Files.Where(f => f.Kind == "turn").Select(f => f.File.Id).ToList();
        _f.Time = _f.Time.AddDays(4); _a.Clock.Pass(4 * 86400); _b.Clock.Pass(4 * 86400);
        await Round(_a);
        Assert.All(old, id => Assert.Contains(id, _f.Trashed));
        Assert.DoesNotContain(_f.Files.Where(f => f.Kind == "sheet").Select(f => f.File.Id), _f.Trashed.Contains);
    }

    [Fact]
    public async Task A_desk_without_Google_Sheets_leaves_the_turn_to_others()
    {
        await Linked();
        var t = _d[_b];
        _d[_b] = (t.Sync, new(_f, _b.Station, t.Gate, _key, _g, s => _keys[_b].GetValueOrDefault(s), (s, v) => _keys[_b][s] = v) { Settle = TimeSpan.Zero, CanSheets = () => false }, t.Gate);
        Quiet(); await Round(_b); await Round(_b);
        Assert.False(Holds(_b)); Assert.Empty(_b.Station.Shares());
        await Round(_a); await Round(_a); Assert.True(Holds(_a));
    }
}
