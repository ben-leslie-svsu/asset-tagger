namespace Ats.Core.Tests;

public sealed class TagTests : IDisposable
{
    readonly Room _r = new Room().Mode(ScanMode.Tag);
    public void Dispose() => _r.Dispose();

    void Unchanged(Action act) { var was = _r.Everything(); act(); Assert.Equal(was, _r.Everything()); }

    [Fact]
    public void A_new_serial_gets_the_next_id_and_needs_a_label()
    {
        _r.Scan("S/N: 5CND2001A"); Assert.Equal("31015", _r.Main); Assert.Contains("No label printed", _r.Sub);
        var d = _r.Device("31015"); Assert.Equal("5CND2001A", d.Serial); Assert.True(d.LabelNeeded); Assert.Equal("Available", d.Status);
        _r.Scan("5CND2002A"); Assert.Equal("31017", _r.Main);   // 31016 is on an old list, on a device nobody has scanned yet
        _r.Desk.Do(d.Id, "labelled"); Assert.False(_r.Device("31015").LabelNeeded);
        _r.Scan("5CND2003A", "5CND2004A"); Assert.Equal("NOT TAGGED", _r.Main); Assert.Equal(("", 0), _r.Station.NextId());
    }

    [Fact]
    public void An_id_on_hold_is_never_used()
    {
        _r.Sql("UPDATE asset_id SET hold = 'Its label may be on a device' WHERE asset_id = '31015' RETURNING 1");
        Assert.Equal(("31017", 2), _r.Station.NextId()); _r.Scan("5CND2001A"); Assert.Equal("31017", _r.Main);
    }

    [Theory]
    [InlineData("31001", "ASSET TAG SCANNED")] [InlineData("5CND1001X", "ALREADY TAGGED")] [InlineData("SN:5cnd1001x", "ALREADY TAGGED")] [InlineData("31015", "ASSET TAG, NOT A SERIAL")] [InlineData("1000001", "STUDENT CARD")]
    [InlineData("1999999", "UNKNOWN STUDENT")] [InlineData("ABCD12345", "WRONG BARCODE")] [InlineData("CN#D", "NOT A SERIAL NUMBER")] [InlineData("31010", "REPORTED LOST 31010")] [InlineData("5CND9999X", "ON THE OLD LIST")]
    public void Anything_else_uses_no_id(string scan, string says) => Unchanged(() => { _r.Scan(scan); Assert.Equal(says, _r.Main); });

    [Fact]
    public void A_typed_serial_is_typed_twice()
    {
        Unchanged(() => { _r.Desk.Scan("5CND2001A", true); Assert.Equal("retype", _r.Desk.Ask?.Kind); _r.Answer("5CND2OO1A"); Assert.Equal("NOT CONFIRMED", _r.Main); });
        _r.Desk.Scan("5CND2001A", true); _r.Answer("5cnd2001a"); Assert.Equal("5CND2001A", _r.Device("31015").Serial);
    }

    [Fact]
    public void What_every_serial_contains_is_kept()
    {
        _r.Desk.SetSerialMustContain(" mpt;QRZ "); _r.Restart(); _r.Mode(ScanMode.Tag);
        Assert.Equal("mpt, QRZ", _r.Station.Settings.SerialMustContain); _r.Scan("5CND2001A"); Assert.Equal("WRONG BARCODE", _r.Main); _r.Scan("XMPT12345"); Assert.Equal("31015", _r.Main);
    }

    [Fact]
    public void Type_and_school_go_with_it()
    {
        _r.Desk.SetTagType("ipad"); _r.Desk.SetTagBuilding("south school"); _r.Scan("5CND2001A");
        Assert.Equal(("iPad", "South School"), (_r.Device("31015").Type, _r.Device("31015").Building));
        _r.Desk.SetTagType("Toaster"); Assert.Equal("iPad", _r.Desk.TagType);
    }

    [Fact]
    public void Untagging_puts_the_id_back_in_its_place()
    {
        _r.Desk.Do(_r.Device("31002").Id, "untag"); Assert.Contains("handed out to Ben Moss", _r.Desk.Ask?.Text); _r.Answer("Wrong serial scanned");
        Assert.Equal("UNTAGGED", _r.Main); Assert.Null(_r.Station.Find("31002").Device); Assert.Equal("31002", _r.Station.NextId().Next);
        _r.Scan("5CND1005Y"); Assert.Equal("31002", _r.Main);
        _r.Scan("5CND1002X"); Assert.Equal("31015", _r.Main); Assert.Contains(_r.Station.Timeline(_r.Device("31015").Id), t => t.Text == "Handed out to Ben Moss (1000002)");
    }

    [Fact]
    public void A_device_tagged_again_is_still_broken_if_it_was()
    {
        _r.Desk.Do(_r.Device("31005").Id, "untag"); _r.Answer("Label destroyed"); _r.Scan("5CND1005X");
        Assert.Equal("31005", _r.Main); Assert.Equal("warn", _r.Desk.Banner.Kind); Assert.Contains("still marked Broken: cracked screen", _r.Sub);
    }
}
