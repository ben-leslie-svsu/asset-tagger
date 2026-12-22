namespace Ats.Core.Tests;

/// <summary>One action for a list of devices.</summary>
public sealed class BatchTests : IDisposable
{
    readonly Room _r = new();
    public void Dispose() => _r.Dispose();
    long C1 => _r.Station.FindCart("C1")!.Id;
    string List => string.Join(' ', _r.Station.GetDevices(_r.Desk.Pile).Select(d => d.Asset));
    void Paste(string texts) { _r.Desk.Do("b0", "paste"); _r.Fill(("texts", texts)); }
    void Pick(string action, string value) { _r.Desk.Do("b0", action); _r.Fill(("value", value)); }
    string Slot(string asset) => _r.Device(asset).Cart;
    string Left(string asset) => _r.Desk.PileLeft.GetValueOrDefault(_r.Device(asset).Id, "");

    [Fact]
    public void Scans_go_on_the_list_and_change_nothing()
    {
        var was = _r.Everything(); _r.Mode(ScanMode.Batch); Assert.Equal("BATCH", _r.Main);
        _r.Scan("31001"); Assert.Equal("1: 31001", _r.Main); Assert.Contains("with Ada Lark (1000001)", _r.Sub);
        _r.Scan("5CND1003X", "31008", "31009"); Assert.Equal("4: 31009", _r.Main); Assert.Equal("31001 31003 31008 31009", List);
        _r.Scan("31003"); Assert.Equal("ON THE LIST ALREADY", _r.Main); _r.Scan("31015"); Assert.Equal("NOT A TAGGED DEVICE", _r.Main); _r.Scan("5CND9999X", "31010"); Assert.Equal("31001 31003 31008 31009", List);
        _r.Desk.Do($"b{_r.Device("31008").Id}", "remove"); Assert.Equal("OFF THE LIST", _r.Main); Assert.Equal("31001 31003 31009", List);
        _r.Mode(ScanMode.HandOut).Mode(ScanMode.Batch); Assert.Equal("BATCH: 3 devices", _r.Main);
        _r.Desk.Do("b0", "clear"); Assert.Empty(_r.Desk.Pile); Assert.Equal(was, _r.Everything()); Assert.Equal("", _r.Desk.LastUndo);
        foreach (var a in new[] { "cartin", "cartout", "school", "type" }) { _r.Desk.Do("b0", a); Assert.Equal("NOTHING ON THE LIST", _r.Main); Assert.Null(_r.Desk.Ask); }
    }

    [Fact]
    public void A_list_can_be_pasted()
    {
        _r.Mode(ScanMode.Batch).Scan("31003"); Paste("31004, 5cnd1002x\n31003;31004 NOPE1 31015"); Assert.Equal("31003 31004 31002", List);
        Assert.Equal(("BATCH: 3 devices", "warn"), (_r.Main, _r.Desk.Banner.Kind)); Assert.Contains("2 devices added. 1 was on it already. 2 left out: NOPE1 is not on any device here; 31015 is not", _r.Sub);
        Paste("31003 5CND1003X"); Assert.Contains("on the list already", _r.Desk.Ask!.Error); _r.Fill(("texts", "NOPE2")); Assert.Contains("NOPE2 is not on any device here. Nothing was added.", _r.Desk.Ask!.Error); _r.Answer(null); Assert.Equal(3, _r.Desk.Pile.Count);
    }

    /// <summary>In the order scanned, into the empty slots. What can't go in is said first, and left.</summary>
    [Fact]
    public void Into_a_cart()
    {
        _r.Mode(ScanMode.Batch).Scan("31004", "31001", "31005", "31008", "31013", "31003"); var was = _r.Everything();
        Pick("cartin", $"{C1}"); Assert.Equal("yesno", _r.Desk.Ask!.Kind); Assert.Equal(was, _r.Everything());
        Assert.Equal("Put 3 devices in C1?", _r.Desk.Ask.Title); Assert.Contains("1 is handed out, and stays so.", _r.Desk.Ask.Text);
        Assert.Contains("3 will be left as they are: 31005 is marked ", _r.Desk.Ask.Text); Assert.Contains("31008 is a loaner", _r.Desk.Ask.Text); Assert.Contains("31013 is in C1 slot 3 already", _r.Desk.Ask.Text);
        _r.Answer(null); Assert.Equal(was, _r.Everything()); Assert.Equal(6, _r.Desk.Pile.Count); Assert.Empty(_r.Desk.PileLeft);

        Pick("cartin", $"{C1}"); _r.Answer("yes"); Assert.Equal(("IN CART C1: 3 DEVICES", "warn"), (_r.Main, _r.Desk.Banner.Kind)); Assert.Contains("slots 1 to 2 and 4", _r.Sub);
        Assert.Equal(("C1 slot 1", "C1 slot 2", "C1 slot 4", "C1 slot 3", "", ""), (Slot("31004"), Slot("31001"), Slot("31003"), Slot("31013"), Slot("31005"), Slot("31008"))); Assert.Equal("1000001", _r.Holder("31001"));
        Assert.Equal((3, ""), (_r.Desk.PileLeft.Count, Left("31004"))); Assert.StartsWith("is marked", Left("31005")); Assert.Equal(6, _r.Desk.Pile.Count);
        Assert.Equal(3L, _r.Sql("SELECT count(*) FROM event WHERE action = 'cart.in' AND operator = 'sam' AND json_extract(data, '$.action') IS NOT NULL OR action = 'cart.in' AND json_extract(data, '$.steps') IS NOT NULL"));
        _r.Desk.UndoLast(); Assert.Equal(was, _r.Everything()); Assert.Empty(_r.Desk.PileLeft);
    }

    [Fact]
    public void A_cart_only_takes_what_there_is_room_for()
    {
        _r.Station.SaveCart(null, "C2", "Cart two", "North School", "", 2); var c2 = _r.Station.FindCart("C2")!.Id;
        _r.Mode(ScanMode.Batch).Scan("31013", "31003", "31004"); var was = _r.Everything(); Pick("cartin", $"{c2}"); Assert.Contains("1 comes out of another cart.", _r.Desk.Ask!.Text); Assert.Contains("31004 doesn't fit: the cart is full.", _r.Desk.Ask.Text);
        _r.Answer("yes"); Assert.Equal(("C2 slot 1", "C2 slot 2", ""), (Slot("31013"), Slot("31003"), Slot("31004"))); _r.Desk.UndoLast(); Assert.Equal(was, _r.Everything());
        _r.Station.PutInCart(_r.Device("31001"), c2); _r.Station.PutInCart(_r.Device("31002"), c2);
        Pick("cartin", $"{c2}"); Assert.Contains("There is nothing to do for any of them.", _r.Desk.Ask!.Error); _r.Answer(null);
    }

    [Fact]
    public void Out_of_their_carts()
    {
        _r.Station.PutInCart(_r.Device("31001"), C1); _r.Mode(ScanMode.Batch).Scan("31003"); var was = _r.Everything();
        _r.Desk.Do("b0", "cartout"); Assert.Equal("NOT CHANGED", _r.Main); Assert.Contains("nothing to do for it. 31003 is in no cart.", _r.Sub);
        _r.Scan("31013", "31001"); _r.Desk.Do("b0", "cartout"); Assert.Contains("Take 2 devices out of their carts?", _r.Desk.Ask!.Text); _r.Answer("yes");
        Assert.Equal("OUT OF THE CART: 2 DEVICES", _r.Main); Assert.Equal(("", ""), (Slot("31013"), Slot("31001"))); Assert.Equal("1000001", _r.Holder("31001")); Assert.Equal("is in no cart", Left("31003"));
        _r.Desk.UndoLast(); Assert.Equal(was, _r.Everything());
    }

    [Fact]
    public void Set_aside_for_a_school()
    {
        _r.Station.SetBuilding(_r.Device("31004"), "North School"); _r.Mode(ScanMode.Batch).Scan("31003", "31004", "31001"); var was = _r.Everything();
        Pick("school", "north school"); Assert.Contains("Set 2 devices aside for North School?", _r.Desk.Ask!.Text); Assert.Contains("31004 is set aside for North School already.", _r.Desk.Ask.Text); _r.Answer("yes");
        Assert.All(new[] { "31001", "31003", "31004" }, a => Assert.Equal("North School", _r.Device(a).Building)); _r.Desk.UndoLast(); Assert.Equal(was, _r.Everything());
        Pick("school", ""); Assert.Contains("this is needed", _r.Desk.Ask!.Error); _r.Fill(("value", "Nowhere")); Assert.Contains("not one of the schools", _r.Desk.Ask!.Error);
        _r.Fill(("value", "-")); _r.Answer("yes"); Assert.Equal("SCHOOL: 31004", _r.Main); Assert.Contains("set aside for no school now. 2 left as they were: 31003 has no school", _r.Sub); Assert.Equal("", _r.Device("31004").Building);
    }

    /// <summary>Chromebooks and iPads are never done together: not in a batch, and not into a cart.</summary>
    [Fact]
    public void Only_the_type_that_is_worked_on()
    {
        _r.Mode(ScanMode.Batch).Scan("31003", "31004"); var was = _r.Everything(); Pick("type", "iPad"); _r.Answer("yes"); Assert.Equal("TYPE: 2 DEVICES", _r.Main); Assert.Equal(("iPad", "iPad"), (_r.Device("31003").Type, _r.Device("31004").Type));
        _r.Desk.UndoLast(); Assert.Equal(was, _r.Everything()); _r.Desk.Do($"b{_r.Device("31004").Id}", "remove"); Pick("type", "iPad"); _r.Answer("yes"); Assert.Equal("TYPE: 31003", _r.Main);

        _r.Scan("31004"); Pick("cartin", $"{C1}"); Assert.Contains("31003 is recorded as iPad, and the station is working on Chromebook.", _r.Desk.Ask!.Text); _r.Answer("yes"); Assert.Equal(("", "C1 slot 1"), (Slot("31003"), Slot("31004")));
        _r.Desk.Do("b0", "clear"); _r.Scan("31003"); Assert.Equal("WRONG DEVICE TYPE", _r.Main); Assert.Empty(_r.Desk.Pile); Paste("31003 31004"); Assert.Equal("31004", List); Assert.Contains("31003 is recorded as iPad", _r.Sub);
        _r.Mode(ScanMode.Cart).Scan("CART-C1", "31003"); Assert.Equal("WRONG DEVICE TYPE", _r.Main); Assert.Equal("", Slot("31003"));
        _r.Desk.StartCount(); _r.Scan("31003"); Assert.StartsWith("DOESN'T BELONG", _r.Main); _r.Desk.FinishCount(false);              // counting looks at whatever is there
        _r.Desk.SetWorkingOn("iPad"); _r.Mode(ScanMode.Batch).Scan("31003"); Assert.Equal("31004 31003", List);
    }

    [Fact]
    public void What_another_page_lists_becomes_the_list()
    {
        long Id(string a) => _r.Device(a).Id;
        _r.Mode(ScanMode.Batch).Scan("31003", "31001"); _r.Mode(ScanMode.HandOut); _r.Scan("1000006");
        _r.Desk.Take([Id("31004"), Id("31002"), Id("31003"), Id("31004"), 999999]); Assert.Equal((ScanMode.Batch, "31004 31002 31003"), (_r.Desk.Mode, List)); Assert.Null(_r.Desk.HeldPerson);
        Assert.Contains("3 devices added.", _r.Sub); Assert.Contains("1 device from the list before is off it.", _r.Sub);
        _r.Desk.Take([]); Assert.Equal("NOT PUT ON THE LIST", _r.Main); Assert.Equal("31004 31002 31003", List);
    }

    /// <summary>The records changed between the question and the answer: it is worked out again.</summary>
    [Fact]
    public void What_has_changed_since_is_seen()
    {
        _r.Mode(ScanMode.Batch).Scan("31003", "31004"); Pick("cartin", $"{C1}"); _r.Station.SetCondition(_r.Device("31003"), "Broken", "dropped"); _r.Answer("yes");
        Assert.Equal(("", "C1 slot 1"), (Slot("31003"), Slot("31004"))); Assert.StartsWith("is marked", Left("31003"));
    }

    [Theory] [InlineData("", "")] [InlineData("3", "3")] [InlineData("1 2 3", "1 to 3")] [InlineData("1 2 4", "1 to 2 and 4")] [InlineData("2 4 6 7 8", "2, 4 and 6 to 8")]
    public void Numbers_in_a_row(string numbers, string text) => Assert.Equal(text, Words.Runs([.. numbers.Split(' ', StringSplitOptions.RemoveEmptyEntries).Select(int.Parse)]));
}
