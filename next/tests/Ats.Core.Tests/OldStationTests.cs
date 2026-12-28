namespace Ats.Core.Tests;

/// <summary>Hand-outs and check-ins done here go to the old station's shared Sheet as its own record lines.</summary>
public sealed class OldStationTests : IDisposable
{
    readonly Room _r = new();
    public void Dispose() => _r.Dispose();

    // Made with the old station's own functions (lib\station\47-SheetSync.ps1) and the same made-up passphrase, Sheet and line.
    const string Sheet = "TestSheet0000000000000000000000", Pass = "test passphrase only";
    const string Line = "\"40001\",\"5CNDTEST1\",\"1000001\",\"Ada Lark\",\"Issued\",\"2026-12-21T17:00:00Z\",\"sam\",\"\"";
    static readonly OldSheetCipher Cipher = new(OldSheetCipher.KeyFrom(Pass, Sheet));

    [Fact]
    public void The_key_check_and_row_key_are_the_old_stations()
    {
        Assert.Equal("66e115ccab242b3dd4d7eda2cf1294ad8964c81bc2bf48915be5d94ee264faef2c167719f6ef172f7ce8ba489e348cf2b2990503aba3755932da4e2b408c6446", Convert.ToHexStringLower(OldSheetCipher.KeyFrom(Pass, Sheet)));
        Assert.Equal("a7ed8d962a8ed676c2ccc43fe1d50c284d0f9ffc214c2e2b5a109860bad0d385", Cipher.Check());
        Assert.Equal("975539aa35503af73c050c5f", Cipher.RowKey(Line));
    }

    [Fact]
    public void A_row_locked_by_the_old_station_opens_and_one_locked_here_opens_again()
    {
        Assert.Equal(Line, Cipher.Open("v1:g9lZixUoWd/CJsLLXyLA2zhw8FmZbUX/ucRPH3+4mQqLRLLnvlStR5zEU4sEKaaAJbeaCWR7SEVNFK0I/9WPzCyuDAT3BoBR6sgxu253hNJ8hxtFaxHSSCKVLqrFFpRSpK42Q//MVfoah77jMKfKuL3cp589AbMuxXlqa36BLwPrTIpkTFbIyCECtaPaq0nY"));
        var locked = Cipher.Lock(Line);
        Assert.StartsWith("v1:", locked); Assert.Equal(Line, Cipher.Open(locked));
        Assert.Null(new OldSheetCipher(OldSheetCipher.KeyFrom("another passphrase", Sheet)).Open(locked));
        Assert.Null(Cipher.Open("v1:" + Convert.ToBase64String(new byte[64])));
    }

    [Fact]
    public void Lines_and_columns_are_written_and_read_as_the_old_station_does()
    {
        Assert.Equal("\"a\",\"say \"\"hi\"\"\",\"\"", OldSheetCipher.Line(["a", "say \"hi\"", ""]));
        Assert.Equal(["AssetID", "Serial", "Notes"], OldSheetCipher.Columns("\uFEFF\"AssetID\",\"Serial\",Notes"));
    }

    List<OldRow> Rows() => _r.Station.OldWaiting();

    [Fact]
    public void Nothing_is_kept_until_it_is_connected()
    {
        _r.Scan("1000006", "31003");
        Assert.Empty(Rows());
        Assert.Equal(0L, _r.Sql("SELECT count(*) FROM old_out"));
    }

    [Fact]
    public void A_hand_out_is_an_issues_line_and_a_place()
    {
        _r.Station.ConnectOld(Sheet);
        _r.Scan("1000006", "31003");
        var rows = Rows();
        Assert.Equal(["issues", "device-places"], rows.Select(r => r.Tab));
        var i = rows[0].Fields;
        Assert.Equal(("31003", "1000006", "Issued", "sam"), (i["AssetID"], i["StudentID"], i["Action"], i["Operator"]));
        Assert.Equal(_r.Device("31003").Serial, i["Serial"]);
        Assert.Equal(_r.Device("31003").Holder!.Since, i["TimestampUtc"]);
        Assert.NotEqual("", i["StudentName"]);
        var p = rows[1].Fields;
        Assert.Equal(("31003", "1000006", "Issued", ""), (p["AssetID"], p["StudentID"], p["Action"], p["OU"]));
        Assert.Equal(p["School"], p["Location"]);
    }

    [Fact]
    public void A_swap_with_a_reason_is_a_check_in_its_reason_and_a_hand_out()
    {
        _r.Station.ConnectOld(Sheet);
        _r.Scan("1000001", "31003"); _r.Answer("yes"); _r.Answer("Damaged");
        var rows = Rows();
        var issues = rows.Where(r => r.Tab == "issues").Select(r => (r.Fields["AssetID"], r.Fields["Action"])).ToList();
        Assert.Equal([("31001", "Returned"), ("31003", "Issued")], issues);
        var why = Assert.Single(rows, r => r.Tab == "return-reasons").Fields;
        Assert.Equal(("31001", "1000001", "Damaged"), (why["AssetID"], why["StudentID"], why["Reason"]));
        // Keyed by the check-in's own time, as the old station keys it.
        Assert.Equal(rows.First(r => r.Tab == "issues" && r.Fields["Action"] == "Returned").Fields["TimestampUtc"], why["EntryUtc"]);
        Assert.Equal("", rows.First(r => r.Tab == "device-places" && r.Fields["AssetID"] == "31001").Fields["StudentID"]);
    }

    [Fact]
    public void An_undone_hand_out_goes_back_as_a_check_in()
    {
        _r.Station.ConnectOld(Sheet);
        _r.Scan("1000006", "31003"); _r.Desk.UndoLast();
        var issues = Rows().Where(r => r.Tab == "issues").Select(r => (r.Fields["Action"], r.Fields["Notes"])).ToList();
        Assert.Equal([("Issued", ""), ("Returned", "hand-out undone in ATS-Next")], issues);
    }

    [Fact]
    public void An_undone_check_in_goes_back_as_a_hand_out()
    {
        _r.Station.ConnectOld(Sheet);
        _r.Station.Undo(_r.Station.CheckIn(_r.Device("31001")).Undo!);
        Assert.Equal(["Returned", "Issued"], Rows().Where(r => r.Tab == "issues").Select(r => r.Fields["Action"]));
        Assert.Equal("1000001", _r.Holder("31001"));
    }

    [Fact]
    public void Sent_rows_stop_waiting_and_disconnecting_drops_the_rest()
    {
        _r.Station.ConnectOld(Sheet);
        _r.Scan("1000006", "31003");
        _r.Station.OldSent(Rows().Take(1).Select(r => r.Id));
        var s = _r.Station.OldStatus();
        Assert.Equal((true, 1, 1), (s.On, s.Waiting, s.Sent)); Assert.NotEqual("", s.SentAt);
        Assert.Throws<RefusedException>(() => _r.Station.ConnectOld(Sheet));
        Assert.Equal(1, _r.Station.DisconnectOld());
        Assert.False(_r.Station.OldOn); Assert.Empty(Rows());
        _r.Station.CheckIn(_r.Device("31003"));
        Assert.Empty(Rows());
    }

}
