using System.Text.Json.Nodes;
using System.Text;
using Ats.Data;

namespace Ats.Core.Tests;

/// <summary>A Google Sheet in memory, that can be offline, lose answers, and be meddled with.</summary>
sealed class FakeSheets : ISheets
{
    public Dictionary<string, List<(string A, string B)>> Tabs { get; } = [];
    public bool Off, LoseAnswer; public int Appends, Reads; public Action? OnRead;
    Task Net() => Off ? throw new SheetException("no internet", true) : Task.CompletedTask;
    async Task<List<string>> ISheets.Tabs(string sheet) { await Net(); return [.. Tabs.Keys]; }
    public async Task AddTabs(string sheet, IReadOnlyList<string> names) { await Net(); foreach (var n in names) Tabs.Add(n, []); }
    public async Task<List<(string A, string B)>> Read(string sheet, string tab, long from) { await Net(); Reads++; List<(string, string)> r = [.. Tabs[tab].Skip((int)from - 1)]; OnRead?.Invoke(); return r; }
    public async Task Append(string sheet, string tab, IReadOnlyList<(string A, string B)> rows)
    {
        await Net(); Appends++; Assert.All(rows, r => Assert.True(r.B.Length < 50_000)); Tabs[tab].AddRange(rows);
        if (LoseAnswer) { LoseAnswer = false; throw new SheetException("no answer", true); }
    }
}

/// <summary>IT's station and a front office, each with records of its own, and a Sheet between them.</summary>
public sealed class ShareTests : IDisposable
{
    const string Words = "correct horse battery", Ada = "1000001", Ben = "1000002", Cy = "1000003", Dee = "1000004", Eli = "1000005", Fay = "1000006";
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
    readonly Room _it, _office;
    readonly FakeSheets _g = new(); readonly Dictionary<string, byte[]> _keys = [];
    SheetSync _ia, _oa;

    public ShareTests()
    {
        _it = new(more: Students); _office = new() { SaysWhatIsWrong = "", NothingHandedIn = true };
        _it.Station.WorkAt("North School"); _office.Station.WorkAt("North School"); _office.Station.UseOffice(""); _office.User = "kim"; _office.Restart();
        // The office's own records are nothing like IT's before they are connected.
        _office.Sql("UPDATE person SET name = 'Old name'");
        (_ia, _oa) = (Sync(_it), Sync(_office));
    }
    public void Dispose() { _it.Dispose(); _office.Dispose(); }
    SheetSync Sync(Room r) => new(_g, r.Station, new Lock(), s => _keys.GetValueOrDefault(s));

    Station It => _it.Station; Station Of => _office.Station;
    Share S(Station st) => st.Shares().Single();
    async Task Connect(Room r, SheetSync s, string school = "North School", string words = Words) => _keys["sheet1"] = (await s.Connect(school, "sheet1", words)).Key;
    async Task Go() { await _oa.Once(S(Of).Id); await _ia.Once(S(It).Id); await _oa.Once(S(Of).Id); }
    async Task<ShareTests> Linked() { await Connect(_it, _ia); await Connect(_office, _oa); await Go(); Renewed(_office); await Go(); Same(); return this; }
    /// <summary>What both say about every device the front office has.</summary>
    static string About(Station st, string asset) { var d = st.Find(asset).Device; return d == null ? $"{asset} -" : $"{d.Asset}|{d.Serial}|{d.Type}|{d.Building}|{d.Status}|{d.Condition}|{d.ConditionNote}|{d.Loaner}|{d.Holder}|{d.Holder?.Loan}|{d.Holder?.Due}|{d.Holder?.Since}|{d.MissingSince}|{(st.OpenRepair(d) is { } r ? $"{r.Problem}/{r.Who}/{r.Loaner}/{r.LoanerOut}/{r.State}/{r.Ticket}" : "")}"; }
    void Same() => Differs(string.Join("\n", Of.TaggedDevices().Select(d => About(It, d.Asset))), string.Join("\n", Of.TaggedDevices().Select(d => About(Of, d.Asset))));
    object? Off(string sql, params object?[] a) => _office.Sql(sql, a);

    // ------------------------------------------------------------ getting IT's records

    [Fact]
    public async Task The_front_office_gets_its_schools_records_and_nothing_else()
    {
        _it.Sql("UPDATE device SET building_id = (SELECT id FROM building WHERE name = 'South School') WHERE serial IN ('5CND1004X', '5CND1002X')");
        _it.Sql("UPDATE device SET building_id = (SELECT id FROM building WHERE name = 'North School') WHERE serial IN ('5CND1003X', '5CND1005X')");
        await Linked();
        Assert.Equal("North School", Of.Here); Assert.True(Of.Office); Assert.True(Of.Settings.Practice);
        Assert.Equal(["31001", "31002", "31003", "31005", "31007", "31008", "31009", "31011"], Of.TaggedDevices().Select(d => d.Asset).Order());
        Assert.Equal(6L, Off("SELECT count(*) FROM person WHERE active = 1")); Assert.Null(Off("SELECT 1 FROM person WHERE external_id IN ('1000007', '1000008', 'pat@example.org')")); Assert.Null(Off("SELECT 1 FROM person WHERE name = 'Old name'"));
        Assert.Equal((Ada, Ben, Dee, "Missing"), (_office.Holder("31001"), _office.Holder("31002"), _office.Holder("31009"), _office.Device("31011").Status));
        Assert.Equal("ok", Off("PRAGMA integrity_check"));
        // What was here before is in the backups.
        Assert.NotEmpty(Of.Backups());
    }

    [Fact]
    public async Task A_temp_loaner_reaches_IT_and_goes_back_to_its_student()
    {
        await Linked(); _office.Scan(Ben, "31001"); _office.Press("Lend as a temp loaner..."); _office.Answer("yes"); Assert.Equal("LOANED 31001", _office.Main); await Go();
        Assert.Empty(It.Clashes()); Same(); Assert.Equal((Ben, "Ada Lark (1000001)"), (_it.Holder("31001"), _it.Device("31001").Holder!.From));
        _office.Desk.Cancel(); _office.Scan("31001"); Assert.Equal("LOANER BACK 31001", _office.Main); await Go();
        Assert.Empty(It.Clashes()); Same(); Assert.Equal(Ada, _it.Holder("31001"));
    }

    [Fact]
    public async Task The_office_gives_back_a_repair_IT_marked_ready()
    {
        await Linked(); _office.Scan(Ada, "31008", "31001"); await Go();
        It.FinishRepair(It.Repairs().Single(r => r.Asset == "31001").Id, "hold"); await Go(); Same();
        _office.Desk.Cancel(); _office.Scan("31001"); Assert.Equal("READY FOR PICKUP 31001", _office.Main); _office.Scan("31008"); Assert.Equal("LOANER BACK 31008", _office.Main); _office.Press("Give back to Ada Lark");
        Assert.Equal("BACK TO STUDENT 31001", _office.Main); await Go();
        Assert.Empty(It.Clashes()); Same(); Assert.Equal((Ada, ""), (_it.Holder("31001"), _it.Holder("31008"))); Assert.DoesNotContain(It.Repairs(), r => r.Asset == "31001");
    }

    [Fact]
    public async Task Either_can_connect_first_and_nothing_changes_until_ITs_records_come()
    {
        var before = _office.Everything(); await Connect(_office, _oa); await _oa.Once(S(Of).Id); Assert.Equal(before, _office.Everything()); Assert.False(S(Of).Known);
        await Connect(_it, _ia); await Go(); Renewed(_office); Same(); Assert.True(S(Of).Known); Assert.Equal(0, S(Of).Waiting);
        Assert.Equal(_it.Everything(), _it.Everything());
    }

    [Fact]
    public async Task What_is_in_the_Sheet_cant_be_read_there()
    {
        await Linked(); _office.Scan(Ada, "31008", "31001"); await Go();
        var all = string.Join('\n', _g.Tabs.SelectMany(t => t.Value).Select(r => r.A + r.B)); foreach (var word in new[] { "Ada Lark", Ada, "31001", "5CND1", "North School", Words }) Assert.DoesNotContain(word, all);
        var c = new SheetCipher(_keys["sheet1"]); var row = _g.Tabs["IT"][0]; Assert.NotNull(c.Open("IT", 1, row.B)); Assert.Null(c.Open("Front office", 1, row.B)); Assert.Null(c.Open("IT", 2, row.B));
        Assert.Null(new SheetCipher(SheetCipher.KeyFrom("another passphrase", "sheet1")).Open("IT", 1, row.B)); Assert.Null(new SheetCipher(SheetCipher.KeyFrom(Words, "sheet2")).Open("IT", 1, row.B));
        foreach (var bad in new[] { "", "ats2:", "ats2:AAAA", "ats2:not base64", row.B[..^8] + "AAAAAAA=" }) Assert.Null(c.Open("IT", 1, bad));
    }

    [Fact]
    public async Task A_Sheet_that_doesnt_fit_is_refused()
    {
        await Connect(_it, _ia);
        Assert.Contains("not the passphrase", (await Assert.ThrowsAsync<RefusedException>(() => Connect(_office, _oa, words: "correct horse batterY"))).Message); Assert.Empty(Of.Shares());
        Assert.Contains("at least 8", (await Assert.ThrowsAsync<RefusedException>(() => Connect(_office, _oa, words: " short  "))).Message);
        Assert.Contains("already", (await Assert.ThrowsAsync<RefusedException>(() => Connect(_it, _ia))).Message);
        Assert.Contains("already", (await Assert.ThrowsAsync<RefusedException>(() => _ia.Connect("North School", "sheet2", Words))).Message);
        Assert.Contains("Pick the school", (await Assert.ThrowsAsync<RefusedException>(() => _ia.Connect("Nowhere", "sheet2", Words))).Message);
        _g.Tabs.Clear(); _g.Tabs["_ats"] = []; Assert.Contains("current ATS uses", (await Assert.ThrowsAsync<RefusedException>(() => Connect(_office, _oa))).Message); Assert.Single(_g.Tabs);
    }

    [Fact]
    public async Task Many_students_and_devices_take_several_rows_and_wait_for_the_last()
    {
        using (var cn = Database.Open(_it.Db))
        {
            cn.Run("WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 1500) INSERT INTO person(kind, external_id, name, grade, ou, active) SELECT 'student', 2000000 + i, 'Student ' || i, '6', '/North/6', 1 FROM n");
        }
        await Connect(_it, _ia); await Connect(_office, _oa); await _oa.Once(S(Of).Id); await _ia.Once(S(It).Id);
        var tab = _g.Tabs["IT"]; Assert.InRange(tab.Count, 5, 20); var last = tab[^1]; tab.RemoveAt(tab.Count - 1);
        await _oa.Once(S(Of).Id); Assert.NotEqual("IT'S RECORDS ARE HERE", _office.Main); Assert.Equal(0L, Off("SELECT count(*) FROM person WHERE external_id LIKE '2%'"));
        tab.Add(last); await _oa.Once(S(Of).Id); Renewed(_office); Assert.Equal(1506L, Off("SELECT count(*) FROM person WHERE active = 1"));
        var n = tab.Count; await Go(); await Go(); Assert.Equal(n, tab.Count);
    }

    // ------------------------------------------------------------ what the front office does

    [Fact]
    public async Task What_was_in_hand_when_ITs_records_come_is_let_go()
    {
        await Connect(_it, _ia); await Connect(_office, _oa); await _oa.Once(S(Of).Id); await _ia.Once(S(It).Id);
        _office.Scan(Ada, "31008"); Assert.NotNull(_office.Desk.HeldLoan); await _oa.Once(S(Of).Id); Renewed(_office); Assert.Null(_office.Desk.HeldLoan); Assert.Null(_office.Desk.HeldPerson); Assert.True(_office.Desk.Reload); Assert.Equal("", _office.Desk.LastUndo); Assert.Equal(ScanMode.Desk, _office.Desk.Mode);
        _office.Scan(Ada, "31008", "31001"); Assert.Equal(Ada, _office.Holder("31008"));
    }

    [Fact]
    public async Task What_the_front_office_does_is_done_at_IT_as_it_was_done_there()
    {
        await Linked(); _office.Clock.Pass(300); _office.Scan(Ada, "31008", "31001"); Assert.Equal("LOANED 31008", _office.Main); Assert.Equal(1, S(Of).Waiting);
        await Go(); Same(); Assert.Equal(0, S(Of).Waiting); Assert.Equal(Ada, _it.Holder("31008")); Assert.Equal("In repair", _it.Device("31001").Status);
        var id = (string)_office.Sql("SELECT id FROM event WHERE action = 'loan.out' ORDER BY seq DESC")!;
        Assert.Equal(_office.Sql("SELECT at || operator FROM event WHERE id = ?1", id), _it.Sql("SELECT at || operator FROM event WHERE id = ?1", id)); Assert.Equal("kim", _it.Sql("SELECT operator FROM event WHERE id = ?1", id)); Assert.Equal("kim", _it.Sql("SELECT started_by FROM checkout WHERE key = ?1", id) ?? "kim");
        _office.Scan("31008"); await Go(); Same(); Assert.Equal("", _it.Holder("31008")); Assert.False(It.OpenRepair(_it.Device("31001"))!.LoanerOut);
        // The one that was marked missing turned up at the desk.
        _office.Scan("31011"); _office.Desk.Do("d" + _office.Device("31011").Id, "repair"); if (_office.Desk.Ask?.Kind == "form") _office.Desk.Fill(_office.Desk.Ask.Id, _office.Desk.Ask.Fields!.ToDictionary(f => f.Name, f => f.Name == "problem" ? "wet" : f.Value), []);
        await Go(); Same();
        Assert.Equal(1L, _it.Sql("SELECT count(*) FROM share"));
    }

    [Fact]
    public async Task An_undo_there_is_an_undo_here_too()
    {
        await Linked(); var before = _it.Everything(); _office.Scan(Ada, "31008", "31001"); await Go(); Assert.NotEqual(before, _it.Everything());
        _office.Press("Undo"); await Go(); Differs(before, _it.Everything()); Same();
        // Before it was even sent.
        _office.Scan(Ada, "31008", "31001"); _office.Press("Undo"); await Go(); Assert.Equal(before, _it.Everything()); Same();
        // Taking one back, and changing one's mind.
        _office.Scan("31009"); await Go(); Assert.Equal("", _it.Holder("31009")); _office.Press("Undo"); await Go(); Assert.Equal(before, _it.Everything()); Same();
        Assert.Empty(It.Clashes());
    }

    [Fact]
    public async Task Offline_it_all_works_and_catches_up_later()
    {
        await Linked(); _g.Off = true;
        _office.Scan(Ada, "31008", "31001"); _office.Scan("31009"); _office.Scan("31008"); _office.Scan(Ben, "31008", "31002");
        Assert.True((await Assert.ThrowsAsync<SheetException>(Go)).Offline); Assert.Equal(4, S(Of).Waiting); _office.Restart(); _oa = Sync(_office); Assert.Equal(4, S(Of).Waiting);
        _it.Mode(ScanMode.HandOut).Scan(Fay, "31003"); Assert.Equal(Fay, _it.Holder("31003"));
        _g.Off = false; await Go(); Same(); Assert.Equal(0, S(Of).Waiting); Assert.Equal(Ben, _it.Holder("31008")); Assert.Empty(It.Clashes());
    }

    // ------------------------------------------------------------ what IT does

    [Fact]
    public async Task What_IT_does_shows_at_the_front_office()
    {
        await Linked(); _it.Mode(ScanMode.HandOut).Scan(Fay, "31003"); var d = _it.Device("31001"); It.StartRepair(d, "screen", "77"); await Go(); Same();
        Assert.Equal("screen", Of.OpenRepair(_office.Device("31001"))!.Problem); Assert.NotNull(Off("SELECT 1 FROM event WHERE action = 'it.update'"));
        _it.Desk.Do("d" + _it.Device("31008").Id, "notloaner"); await Go(); Same(); Assert.Null(Of.Find("31008").Device);
        // A tag that goes to another device, and one that is gone.
        It.Untag(_it.Device("31004"), "lost"); await Go(); Same(); Assert.Null(Of.Find("31004").Device);
        // Somebody who moves away takes their device with them, off this list.
        _it.Sql("UPDATE person SET ou = '/South/7' WHERE external_id = ?1", Dee); _it.Mode(ScanMode.Tag); It.SetNoDevice((long)_it.Sql("SELECT id FROM person WHERE external_id = ?1", Ben)!, "x"); await Go();
        Assert.Null(Of.Find("31009").Device); Assert.Equal(0L, Off("SELECT active FROM person WHERE external_id = ?1", Dee)); Same();
    }

    [Fact]
    public async Task Nothing_new_sends_nothing()
    {
        await Linked(); var n = _g.Appends; for (var i = 0; i < 4; i++) await Go(); Assert.Equal(n, _g.Appends); var reads = _g.Reads; await _ia.Once(S(It).Id); Assert.Equal(reads + 1, _g.Reads);
    }

    [Fact]
    public async Task What_was_just_done_at_the_desk_isnt_put_back_by_news_from_before_it()
    {
        await Linked(); It.StartRepair(_it.Device("31001"), "screen", ""); await _ia.Once(S(It).Id);
        _office.Scan(Fay, "31008"); Assert.Equal(Fay, _office.Holder("31008")); _it.Clock.Pass(5); It.SetDue(_it.Device("31009"), null); await _ia.Once(S(It).Id);
        await _oa.Once(S(Of).Id); Assert.Equal(Fay, _office.Holder("31008")); await Go(); Same(); Assert.Equal(Fay, _it.Holder("31008"));
        // The same device: IT changed its school just before it was taken back.
        _it.Sql("UPDATE device SET building_id = (SELECT id FROM building WHERE name = 'North School') WHERE serial = '5CND1008X'"); It.SetDue(_it.Device("31009"), new DateTime(2027, 1, 5, 15, 0, 0)); await _ia.Once(S(It).Id);
        _office.Scan("31008"); Assert.Equal("", _office.Holder("31008")); _g.OnRead = () => { }; await _oa.Once(S(Of).Id); Assert.Equal("", _office.Holder("31008")); await Go(); Same();
    }

    // ------------------------------------------------------------ both at once

    [Fact]
    public async Task Both_lent_it_to_somebody_else_and_IT_is_asked()
    {
        await Linked(); _office.Scan(Fay, "31008"); It.Lend(P(It, Ben), _it.Device("31008")); var before = _it.Everything();
        await Go(); Assert.Equal(before, _it.Everything()); var c = Assert.Single(It.Clashes()); Assert.Contains("Fay Marsh", c.What); Assert.Contains("31008 is on loan to Ben Moss", c.Why); Assert.Equal(1, S(It).Clashes); Assert.Equal(0, S(Of).Waiting);
        // Meanwhile the front office keeps its own, and what it does next with that waits as well.
        Assert.Equal(Fay, _office.Holder("31008")); _office.Scan("31008"); await Go(); Assert.Equal(before, _it.Everything()); Assert.Equal(1, Assert.Single(It.Clashes()).Behind);
        Assert.Contains("decide", Assert.Throws<RefusedException>(() => It.DisconnectShare(S(It).Id)).Message);
        // Used: lent to Fay, and then taken back.
        It.Settle(c.Id, true); Assert.Empty(It.Clashes()); Assert.Equal("", _it.Holder("31008")); await Go(); Same(); Assert.Throws<RefusedException>(() => It.Settle(c.Id, true));
    }

    [Fact]
    public async Task Keeping_ITs_puts_the_front_office_right()
    {
        await Linked(); _office.Scan(Fay, "31008"); It.Lend(P(It, Ben), _it.Device("31008")); await Go();
        It.Settle(It.Clashes().Single().Id, false); Assert.Equal(Ben, _it.Holder("31008")); await Go(); Assert.Equal(Ben, _office.Holder("31008")); Same(); Assert.NotNull(_it.Sql("SELECT 1 FROM event WHERE action = 'share.kept'"));
    }

    [Fact]
    public async Task Taken_back_at_both_is_no_clash()
    {
        await Linked(); _office.Scan("31009"); _it.Clock.Pass(90); It.LoanBack(_it.Device("31009")); await Go(); Assert.Empty(It.Clashes()); Same();
    }

    [Fact]
    public async Task Sent_for_repair_at_both_is_asked()
    {
        await Linked(); _office.Scan(Ada, "31008", "31001"); It.StartRepair(_it.Device("31001"), "keyboard", "12"); await Go();
        Assert.Contains("keyboard", Assert.Single(It.Clashes()).Why); It.Settle(It.Clashes()[0].Id, true); await Go(); Same(); Assert.Equal(Ada, _it.Holder("31008")); Assert.Equal(1L, _it.Sql("SELECT count(*) FROM repair WHERE closed_at IS NULL AND device_id = ?1", _it.Device("31001").Id));
    }

    // ------------------------------------------------------------ when things go wrong

    [Fact]
    public async Task An_answer_that_got_lost_doesnt_do_it_twice()
    {
        await Linked(); _office.Scan(Fay, "31008"); _g.LoseAnswer = true; await Assert.ThrowsAsync<SheetException>(() => _oa.Once(S(Of).Id)); var n = _g.Tabs["Front office"].Count;
        await Go(); Assert.Equal(n, _g.Tabs["Front office"].Count); Same(); Assert.Equal(1L, _it.Sql("SELECT count(*) FROM checkout WHERE person_id = ?1 AND ended_at IS NULL", P(It, Fay).Id));
        It.SetDue(_it.Device("31009"), null); _g.LoseAnswer = true; await Assert.ThrowsAsync<SheetException>(() => _ia.Once(S(It).Id)); n = _g.Tabs["IT"].Count; await Go(); Assert.Equal(n, _g.Tabs["IT"].Count); Same();
    }

    [Fact]
    public async Task Somebody_edits_the_Sheet_and_it_is_sent_again()
    {
        await Linked(); _office.Scan(Fay, "31008"); await _oa.Once(S(Of).Id); var tab = _g.Tabs["Front office"]; tab[^1] = (tab[^1].A, tab[^1].B[..^10] + "AAAAAAAAA="); var good = _it.Everything();
        await _ia.Once(S(It).Id); Assert.Equal(good, _it.Everything()); await Go(); await Go(); Same(); Assert.Equal(Fay, _it.Holder("31008"));
        // IT's rows: everything comes afresh.
        It.SetDue(_it.Device("31009"), null); await _ia.Once(S(It).Id); _g.Tabs["IT"].RemoveAt(_g.Tabs["IT"].Count - 1); It.StartRepair(_it.Device("31002"), "x", ""); await _ia.Once(S(It).Id); await Go(); await Go(); await Go(); Same();
        // Cleared out altogether.
        foreach (var t in new[] { "IT", "Front office" }) _g.Tabs[t].Clear(); _office.Scan("31008"); It.StartRepair(_it.Device("31003"), "y", ""); for (var i = 0; i < 4; i++) await Go(); Same(); Assert.Equal("", _it.Holder("31008"));
    }

    [Theory]
    [InlineData("issued to")]
    [InlineData("handed out")]
    [InlineData("sql")]
    [InlineData("main")]
    [InlineData("table")]
    [InlineData("decommissioned")]
    [InlineData("another school's")]
    [InlineData("another school's in a checkout")]
    public async Task IT_does_only_front_office_work_whatever_a_front_office_sends(string meddle)
    {
        await Linked(); var before = _it.Everything(); var notTheirs = _it.Device("31003").Serial;   // a spare of no school, with nobody: not shared with the front office
        _office.Scan(Fay, "31008");
        Meddle(a =>
        {
            var steps = a["steps"]!.AsArray(); var add = steps.Select(s => s!.AsObject()).First(s => (string?)s["table"] == "checkout" && (string?)s["col"] == "");
            switch (meddle)
            {
                case "issued to": steps.Add(new JsonObject { ["table"] = "checkout", ["key"] = (string)add["key"]!, ["col"] = "person_id", ["was"] = Fay, ["now"] = Ben }); break;
                case "handed out": add["now"]!["kind"] = "assigned"; break;
                case "sql": add["now"]!["note) VALUES(1); DROP TABLE device; --"] = "x"; break;
                case "main": a["lines"]![0]!["action"] = "handout.issued"; break;
                case "table": steps.Add(new JsonObject { ["table"] = "person", ["key"] = Fay, ["col"] = "name", ["was"] = "Fay Marsh", ["now"] = "Somebody" }); break;
                case "decommissioned": steps.Add(new JsonObject { ["table"] = "device", ["key"] = (string)a["lines"]![0]!["device"]!, ["col"] = "condition", ["was"] = "InService", ["now"] = "Decommissioned" }); break;
                case "another school's in a checkout": add["now"]!["device_id"] = notTheirs; break;
                case "another school's": steps.Add(new JsonObject { ["table"] = "device", ["key"] = notTheirs, ["col"] = "returned", ["was"] = 1, ["now"] = 0 }); break;
            }
        });
        await Go();
        Assert.Equal(before, _it.Everything()); Assert.NotNull(_it.Sql("SELECT 1 FROM device"));
        var c = Assert.Single(It.Clashes()); Assert.Contains("can't do", c.Why);
        Assert.Throws<RefusedException>(() => It.Settle(c.Id, true)); Assert.Equal(before, _it.Everything());
        // What it does after that is done as usual, and keeping IT's puts the front office right.
        Assert.NotEqual("", _it.Holder("31009")); _office.Scan("31009"); await Go(); Assert.Equal("", _it.Holder("31009"));
        It.Settle(c.Id, false); await Go(); Assert.Equal("", _office.Holder("31008")); Same();
    }

    [Theory]
    [InlineData("unreadable")]
    [InlineData("breaks")]
    public async Task A_row_IT_cant_use_waits_for_IT_and_holds_nothing_up(string meddle)
    {
        await Linked(); var before = _it.Everything();
        _office.Scan(Fay, "31008");
        Meddle(a =>
        {
            if (meddle == "unreadable") a.Remove("lines");
            else a["steps"]!.AsArray().Select(s => s!.AsObject()).First(s => (string?)s["table"] == "checkout" && (string?)s["col"] == "")["now"]!.AsObject().Remove("device_id");
        });
        await Go(); Assert.Equal(before, _it.Everything());
        var c = Assert.Single(It.Clashes()); Assert.Contains("Nothing was changed here", c.Why);
        Assert.Throws<RefusedException>(() => It.Settle(c.Id, true));
        Assert.NotEqual("", _it.Holder("31009")); _office.Scan("31009"); await Go(); Assert.Equal("", _it.Holder("31009"));
        It.Settle(c.Id, false); await Go(); Assert.Empty(It.Clashes()); Assert.Equal("", _office.Holder("31008")); Same();
    }

    [Fact]
    public async Task Taking_ITs_records_that_goes_wrong_leaves_the_front_offices_as_they_were()
    {
        await Connect(_it, _ia); await Connect(_office, _oa);
        string Records() => $"{_office.Everything()}\n{Off("SELECT group_concat(external_id || name, ',') FROM person")}\n{Off("SELECT count(*) FROM share_out")}";
        var before = Records();
        Of.WhileRenewing = () => throw new IOException("The disk is full");
        for (var i = 0; i < 2; i++) { try { await Go(); } catch (IOException) { } }
        Assert.Equal(before, Records()); Assert.NotEqual("IT'S RECORDS ARE HERE", _office.Main);
        // Next time it works.
        Of.WhileRenewing = null; await Go(); Renewed(_office); await Go(); Same();
    }

    /// <summary>The front office's last row, changed before it goes: as a changed copy of ATS, or somebody with the passphrase, could.</summary>
    void Meddle(Action<JsonObject> change)
    {
        var seq = (long)Off("SELECT max(seq) FROM share_out")!;
        var m = JsonNode.Parse((string)Off("SELECT body FROM share_out WHERE seq = ?1", seq)!)!.AsObject();
        change(m["action"]!.AsObject());
        Off("UPDATE share_out SET body = ?2 WHERE seq = ?1", seq, m.ToJsonString());
    }

    /// <summary>The front office's records are a copy from before it sent its last row: it sends that again, under another number.</summary>
    async Task SendOnceMore() { _office.Sql("UPDATE share SET out_seq = out_seq - 1"); _office.Restart(); _oa = Sync(_office); await _oa.Once(S(Of).Id); }

    [Fact]
    public async Task The_same_thing_under_another_number_is_done_once()
    {
        await Linked(); _office.Scan(Fay, "31008"); await _oa.Once(S(Of).Id); await SendOnceMore(); Assert.Equal(2, _g.Tabs["Front office"].Count(r => r.A is "2" or "3")); await Go(); await Go(); Same(); Assert.Equal(Fay, _it.Holder("31008")); Assert.Empty(It.Clashes());
    }

    [Fact]
    public async Task What_was_settled_isnt_asked_again()
    {
        await Linked(); _office.Scan(Fay, "31008"); It.Lend(P(It, Ben), _it.Device("31008")); await _oa.Once(S(Of).Id); await _ia.Once(S(It).Id); await SendOnceMore(); await _ia.Once(S(It).Id); Assert.Single(It.Clashes());
        It.Settle(It.Clashes()[0].Id, false); await SendOnceMore(); await Go(); await Go(); Assert.Empty(It.Clashes()); Assert.Equal(Ben, _office.Holder("31008")); Same();
    }

    [Fact]
    public async Task Old_rows_taken_out_of_the_Sheet_stop_nothing()
    {
        await Linked(); for (var i = 0; i < 3; i++) { _office.Scan(Fay, "31008"); _office.Scan("31008"); await Go(); }
        _g.Tabs["Front office"].RemoveRange(0, 4); _g.Tabs["IT"].RemoveRange(0, 3); _office.Scan(Fay, "31008"); await _oa.Once(S(Of).Id); await _ia.Once(S(It).Id); Assert.Equal(Fay, _it.Holder("31008")); await Go(); Same();
    }

    [Fact]
    public async Task A_front_office_that_starts_afresh_has_what_is_undecided_too()
    {
        await Linked(); _office.Scan(Fay, "31008"); It.Lend(P(It, Ben), _it.Device("31008")); await Go(); Assert.Single(It.Clashes());
        Of.DisconnectShare(S(Of).Id); await Connect(_office, _oa); await Go(); Renewed(_office); Assert.Equal(Ben, _office.Holder("31008")); Assert.Single(It.Clashes());
    }

    [Fact]
    public async Task Other_records_at_IT_dont_get_what_the_ones_before_had_read()
    {
        await Linked(); _office.Scan(Fay, "31008"); await Go(); Assert.Equal(Fay, _it.Holder("31008"));
        using var other = new Room(more: Students); other.Station.WorkAt("North School"); var before = other.Everything(); var s = Sync(other); await Connect(other, s); await s.Once(other.Station.Shares()[0].Id); Assert.Equal(before, other.Everything());
        // The front office gets their records, once they have read what it did meanwhile.
        _office.Scan("31009"); await _oa.Once(S(Of).Id); Assert.Equal("LOANER BACK 31009", _office.Main); await s.Once(other.Station.Shares()[0].Id); Assert.Equal("", other.Holder("31009"));
        await _oa.Once(S(Of).Id); Renewed(_office); Assert.Equal(("", ""), (_office.Holder("31008"), _office.Holder("31009")));
    }

    [Fact]
    public async Task Rows_from_somebody_without_the_passphrase_do_nothing()
    {
        await Linked(); var before = _it.Everything(); _g.Tabs["Front office"].Add(("99", "ats2:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=")); _g.Tabs["Front office"].Add(("words", "more words")); await Go(); Assert.Equal(before, _it.Everything());
    }

    [Fact]
    public async Task After_IT_puts_a_backup_back_the_front_office_follows()
    {
        await Linked(); var backup = It.Backup(true); It.StartRepair(_it.Device("31002"), "x", ""); await Go(); Assert.Equal("In repair", _office.Device("31002").Status);
        _it.Clock.Pass(100); It.Restore(backup); _ia = Sync(_it); await Go(); await Go(); Same(); Assert.Equal(Ben, _office.Holder("31002")); Assert.NotEqual("In repair", _office.Device("31002").Status);
    }

    [Fact]
    public async Task What_the_front_office_did_after_the_backup_is_done_again()
    {
        await Linked(); var backup = It.Backup(true); _office.Scan(Fay, "31008"); await Go(); Assert.Equal(Fay, _it.Holder("31008"));
        _it.Clock.Pass(100); It.Restore(backup); Assert.Equal("", _it.Holder("31008")); _ia = Sync(_it); await Go(); Assert.Equal(Fay, _it.Holder("31008")); await Go(); Same();
    }

    [Fact]
    public async Task A_new_front_office_computer_waits_until_the_old_ones_work_has_reached_IT()
    {
        await Linked(); using var second = new Room() { NothingHandedIn = true }; second.Station.WorkAt("North School"); second.Station.UseOffice(""); var s = Sync(second);
        _office.Scan(Fay, "31008"); await _oa.Once(S(Of).Id);   // in the Sheet, not read by IT yet
        Assert.Contains("hasn't reached IT yet", (await Assert.ThrowsAsync<RefusedException>(() => s.Connect("", "sheet1", Words))).Message);
        Assert.Empty(second.Station.Shares());
        await _ia.Once(S(It).Id);   // IT reads it, and says so
        await s.Connect("", "sheet1", Words); Assert.Single(second.Station.Shares()); Assert.Equal(Fay, _it.Holder("31008"));
    }

    [Fact]
    public async Task A_new_front_office_computer_takes_over_from_the_old_one()
    {
        await Linked(); using var second = new Room() { NothingHandedIn = true }; second.Station.WorkAt("North School"); second.Station.UseOffice(""); var s = Sync(second);
        await s.Connect("", "sheet1", Words); await s.Once(second.Station.Shares()[0].Id); await _ia.Once(S(It).Id); await s.Once(second.Station.Shares()[0].Id); Renewed(second);
        var n = _g.Appends; _office.Scan(Fay, "31008", "31009"); Assert.Equal(2, S(Of).Waiting); await _oa.Once(S(Of).Id); Assert.True(S(Of).Replaced); _office.Scan("31008"); await _oa.Once(S(Of).Id); Assert.Equal(n, _g.Appends);
        second.Scan(Fay, "31008"); await s.Once(second.Station.Shares()[0].Id); await _ia.Once(S(It).Id); Assert.Equal(Fay, _it.Holder("31008"));
    }

    [Fact]
    public async Task What_was_done_while_everything_was_on_its_way_isnt_lost()
    {
        await Linked(); It.DisconnectShare(S(It).Id); await Connect(_it, _ia); await _ia.Once(S(It).Id); _office.Scan(Fay, "31008"); await _oa.Once(S(Of).Id); Assert.Equal(Fay, _office.Holder("31008"));
        await Go(); await Go(); Assert.Equal(Fay, _it.Holder("31008")); Same();
    }

    [Fact]
    public async Task Put_back_while_Google_was_answering()
    {
        await Linked(); var id = S(It).Id; _office.Scan(Fay, "31008"); await _oa.Once(S(Of).Id); _g.OnRead = () => { _g.OnRead = null; It.DisconnectShare(id); }; var before = _it.Everything(); await _ia.Once(id); Assert.Equal(before, _it.Everything()); Assert.Empty(It.Shares());
    }

    [Fact]
    public async Task Too_long_to_send_is_refused_and_nothing_is_done()
    {
        await Linked(); var before = _office.Everything(); Assert.Contains("too long", Assert.Throws<RefusedException>(() => Of.StartRepair(_office.Device("31001"), new string('x', 40_000), "")).Message); Assert.Equal(before, _office.Everything()); Assert.Equal(0, S(Of).Waiting);
        // IT's own long words are cut short for the front office.
        It.StartRepair(_it.Device("31001"), new string('y', 40_000), ""); await Go(); Assert.Equal(503, Of.OpenRepair(_office.Device("31001"))!.Problem.Length);
    }

    [Fact]
    public async Task The_station_stays_what_it_is_while_connected()
    {
        await Linked(); Assert.Contains("Disconnect", Assert.Throws<RefusedException>(() => It.UseOffice("")).Message); Assert.Contains("Disconnect", Assert.Throws<RefusedException>(() => Of.LeaveOffice("")).Message);
        Of.DisconnectShare(S(Of).Id); Of.LeaveOffice(""); Assert.False(Of.Office);
    }

    static void Differs(string a, string b) => Assert.Equal("", string.Join("\n", a.Split("\n").Except(b.Split("\n")).Select(x => "- " + x).Concat(b.Split("\n").Except(a.Split("\n")).Select(x => "+ " + x))));

    static void Renewed(Room r) => Assert.Equal("IT'S RECORDS ARE HERE", r.Main);
    static Person P(Station st, string key) => st.FindPerson(key)!;

    // ------------------------------------------------------------ the questions

    [Fact]
    public async Task Connecting_makes_the_passphrase_and_a_setup_card_the_front_office_uses()
    {
        var usb = Directory.CreateTempSubdirectory("ats-usb").FullName;
        try
        {
            _it.Desk.Do("g0", "connect"); Assert.Equal("NOT CHANGED", _it.Main); Assert.Contains("Allow Google Sheets", _it.Sub);
            _it.Desk.SheetsAllowed = _office.Desk.SheetsAllowed = () => true; _it.Desk.UsbRoots = _office.Desk.UsbRoots = () => [usb];
            _it.Desk.Do("g0", "connect"); Assert.DoesNotContain(_it.Desk.Ask!.Fields!, f => f.Kind == "pin");
            _it.Fill(("sheet", "sheet1")); var j = _it.Desk.Joining!; Assert.Equal(("North School", "sheet1"), (j.School, j.Sheet)); Assert.True(j.Passphrase.Length >= 20); Assert.Equal("CONNECTING...", _it.Main);
            _it.Desk.Joining = null; _it.Desk.Joined(new("CONNECTED", "", "ok"), j);

            // The card: a QR code and a code to read out.
            var card = _it.Desk.Ask!; Assert.Equal("Setup card for North School", card.Title); Assert.Equal("CONNECTED", _it.Main); Assert.Contains("Show the setup card again", _it.Desk.Banner.Buttons.Select(b => b.Text)); Assert.Equal("Done", card.No);
            var qr = Assert.Single(card.Fields!); Assert.Equal("qr", qr.Kind); Assert.Matches("^[01]+(\n[01]+)+$", qr.Value);
            var code = System.Text.RegularExpressions.Regex.Match(card.Text, @"Code: (\d{3}) (\d{3})") is { Success: true } m ? m.Groups[1].Value + m.Groups[2].Value : throw new Xunit.Sdk.XunitException("no code");
            _it.Fill(); Assert.Equal("SAVED TO THE USB STICK", _it.Main); var file = Assert.Single(Directory.GetFiles(usb)); Assert.DoesNotContain(code, File.ReadAllText(file)); Assert.DoesNotContain(j.Passphrase, File.ReadAllText(file));
            Assert.Equal(0L, _it.Sql($"SELECT count(*) FROM event WHERE data LIKE '%{j.Passphrase}%' OR data LIKE '%{code}%'"));

            // The front office: a wrong code opens nothing; the right one connects, and the card on the stick goes.
            _office.Desk.Do("g0", "connect"); _office.Fill(("code", "000000")); Assert.Contains("doesn't open", _office.Desk.Ask!.Error); Assert.Null(_office.Desk.Joining);
            _office.Fill(("code", code)); Assert.Equal(new Desk.Join("", "sheet1", j.Passphrase), _office.Desk.Joining); Assert.True(File.Exists(file));
            _office.Desk.Joined(new("CONNECTED", "", "ok"), _office.Desk.Joining); Assert.False(File.Exists(file));
            _office.Desk.Joining = null;
            Assert.Contains("No setup card", Assert.Throws<RefusedException>(() => SetupCard.Find([usb]) is null ? throw new RefusedException("No setup card") : 0).Message);

            // Scanned off the screen works the same; so does the old link and passphrase.
            var text = SetupCard.Make(new("North School", "sheet1", j.Passphrase, DateTimeOffset.UtcNow.AddHours(1)), "246802");
            _office.Desk.Do("g0", "connect"); _office.Fill(("code", "246 802"), ("card", text)); Assert.Equal("sheet1", _office.Desk.Joining!.Sheet); _office.Desk.Joining = null;
            _office.Desk.Do("g0", "connect"); _office.Fill(("sheet", "sheet1"), ("pass", "short")); Assert.Contains("at least 8", _office.Desk.Ask!.Error);
            _office.Fill(("sheet", "sheet1"), ("pass", Words)); Assert.Equal(new Desk.Join("", "sheet1", Words), _office.Desk.Joining);
            await Linked(); _g.Off = true; _office.Scan(Fay, "31008"); _office.Desk.Do("g" + S(Of).Id, "leave"); Assert.Contains("1 thing done here hasn't reached IT", _office.Desk.Ask!.Text); _office.Answer(null); Assert.Single(Of.Shares());
            _office.Desk.Do("g" + S(Of).Id, "leave"); _office.Answer("yes"); Assert.Equal("DISCONNECTED", _office.Main); Assert.Empty(Of.Shares()); Assert.Equal(["sheet1"], _office.Desk.Left);
        }
        finally { Directory.Delete(usb, true); }
    }

    [Fact]
    public void A_setup_card_needs_its_code_and_runs_out()
    {
        var now = DateTimeOffset.UtcNow; var card = SetupCard.Make(new("North School", "sheet1", "a long passphrase", now.AddHours(24)), "123456");
        Assert.True(QrCode.TableFits()); Assert.True(QrCode.Encode(card).GetLength(0) <= 97);
        Assert.Equal(new SetupCard.Card("North School", "sheet1", "a long passphrase", DateTimeOffset.FromUnixTimeSeconds(now.AddHours(24).ToUnixTimeSeconds())), SetupCard.Open(card, "123 456", now));
        Assert.Contains("doesn't open", Assert.Throws<RefusedException>(() => SetupCard.Open(card, "123457", now)).Message);
        Assert.Contains("ran out", Assert.Throws<RefusedException>(() => SetupCard.Open(card, "123456", now.AddHours(25))).Message);
        Assert.Contains("6-digit", Assert.Throws<RefusedException>(() => SetupCard.Open(card, "1234", now)).Message);
        Assert.Contains("isn't an ATS setup card", Assert.Throws<RefusedException>(() => SetupCard.Open("31001", "123456", now)).Message);
        Assert.Contains("didn't scan whole", Assert.Throws<RefusedException>(() => SetupCard.Open(card[..40], "123456", now)).Message);
    }

    [Fact]
    public async Task IT_decides_with_a_question_first()
    {
        await Linked(); _office.Scan(Fay, "31008"); It.Lend(P(It, Ben), _it.Device("31008")); await Go(); var key = "x" + It.Clashes()[0].Id;
        _it.Desk.Do(key, "keep"); Assert.Contains("Fay Marsh", _it.Desk.Ask!.Text); _it.Answer(null); Assert.Single(It.Clashes());
        _it.Desk.Do(key, "theirs"); _it.Answer("yes"); Assert.Equal("FRONT OFFICE'S USED", _it.Main); Assert.Equal(Fay, _it.Holder("31008")); Assert.Empty(It.Clashes());
        _office.Desk.Do(key, "keep"); Assert.Equal("ASK IT", _office.Main);
    }

    [Fact]
    public async Task Undoing_at_IT_what_the_front_office_did_reaches_it_too()
    {
        await Linked(); _office.Scan("31009"); await Go(); var id = (string)_it.Sql("SELECT id FROM event WHERE action = 'loan.back' ORDER BY seq DESC")!; It.Undo(id); await Go(); Same(); Assert.Equal(Dee, _office.Holder("31009"));
    }
}
