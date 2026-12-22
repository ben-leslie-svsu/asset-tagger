using System.Security.Cryptography;
using System.Text;

namespace Ats.Core.Tests;

public sealed class CartTests : IDisposable
{
    readonly Room _r = new();
    public void Dispose() => _r.Dispose();
    Cart C1 => _r.Station.FindCart("C1")!;
    string Slot(string asset) => _r.Device(asset).Cart;

    /// <summary>The bars ATS itself draws (Get-Code128Modules), for a cart, a number, and every character there is.</summary>
    [Fact]
    public void Barcodes_are_the_ones_ATS_prints()
    {
        Assert.Equal("2112141313211113232311312133111221321113231232211232212212313211222331112", Barcode.Widths("CART-A114"));
        Assert.Equal("2112141232211231221231222232112211322212312211142331112", Barcode.Widths("100234"));
        Assert.Equal("852C75BF74CCA4055773799588E3B7FEDB2964550DE09D291BEFC311229B42F1", Convert.ToHexString(SHA256.HashData(Encoding.ASCII.GetBytes(Barcode.Widths(string.Concat(Enumerable.Range(32, 95).Select(i => (char)i)))))));
        Assert.Throws<RefusedException>(() => Barcode.Widths("Caf\u00e9"));
    }

    [Fact]
    public void Scanning_fills_the_lowest_empty_slot()
    {
        _r.Mode(ScanMode.Cart).Scan("CART-C1"); Assert.Equal("CART C1", _r.Main);
        _r.Scan("31003"); Assert.Equal("SLOT 1: 31003", _r.Main); Assert.Equal("C1 slot 1", Slot("31003"));
        _r.Scan("31004"); Assert.Equal("C1 slot 2", Slot("31004"));
        _r.Scan("31001"); Assert.Equal("C1 slot 4", Slot("31001")); Assert.Contains("still handed out to Ada Lark", _r.Sub); Assert.Equal("1000001", _r.Holder("31001"));
    }

    [Fact]
    public void A_picked_slot_is_used_once()
    {
        _r.Mode(ScanMode.Cart).Scan("CART-C1"); _r.Desk.PickSlot(7); _r.Scan("31003", "31004");
        Assert.Equal("C1 slot 7", Slot("31003")); Assert.Equal("C1 slot 1", Slot("31004"));
        _r.Desk.PickSlot(3); _r.Scan("31001"); Assert.Equal("NOT PUT IN THE CART", _r.Main); Assert.Contains("already has 31013", _r.Sub); Assert.Equal("", Slot("31001"));
        _r.Desk.Cancel(); Assert.Equal(0, _r.Desk.Slot);
        _r.Desk.PickSlot(9); _r.Scan("31013"); Assert.Equal("C1 slot 9", Slot("31013")); Assert.Contains("It was in C1 slot 3", _r.Sub);
    }

    [Theory] [InlineData("31005", "marked Broken")] [InlineData("31008", "is a loaner")] [InlineData("31013", "already in C1 slot 3")]
    public void Some_devices_stay_out(string asset, string why)
    {
        _r.Mode(ScanMode.Cart).Scan("CART-C1"); var was = _r.Everything(); _r.Scan(asset);
        Assert.Contains(why, _r.Sub, StringComparison.OrdinalIgnoreCase); Assert.Equal(was, _r.Everything());
    }

    [Fact]
    public void Without_a_cart_a_scan_does_nothing()
    {
        var was = _r.Everything(); _r.Mode(ScanMode.Cart).Scan("31003"); Assert.Equal("WHICH CART?", _r.Main); Assert.Equal(was, _r.Everything());
        _r.Mode(ScanMode.HandOut).Scan("CART-C1"); Assert.Equal(ScanMode.HandOut, _r.Desk.Mode); _r.Press("Open this cart"); Assert.Equal((ScanMode.Cart, C1.Id), (_r.Desk.Mode, _r.Desk.Cart!.Value));
    }

    [Fact]
    public void Counting_moves_nothing_and_is_kept()
    {
        _r.Station.PutInCart(_r.Device("31003"), C1.Id); _r.Station.PutInCart(_r.Device("31004"), C1.Id);
        // Only that each one found was seen, as an audit does.
        string Now() => string.Join('\n', _r.Everything().Split('\n').Where(l => !l.StartsWith("maintenance|", StringComparison.Ordinal)));
        var was = Now(); _r.Desk.Do($"c{C1.Id}", "count");
        _r.Scan("31003"); Assert.Equal("SLOT 1: 31003", _r.Main); Assert.Contains("2 still to scan", _r.Sub);
        _r.Scan("31003"); Assert.Contains("Already scanned", _r.Sub);
        _r.Scan("31001"); Assert.Equal("DOESN'T BELONG: 31001", _r.Main); _r.Scan("ZZZ9"); _r.Scan("ZZZ9"); Assert.Equal("NOT A TAGGED DEVICE", _r.Main);
        // Something else in between: the count goes on.
        _r.Mode(ScanMode.HandOut).Mode(ScanMode.Cart); Assert.StartsWith("COUNTING", _r.Main);
        _r.Press("Finish count"); Assert.Equal("CART C1: 2 MISSING", _r.Main); Assert.Equal(was, Now()); Assert.Equal(2L, _r.Sql("SELECT count(*) FROM maintenance WHERE type = 'Audited' AND note = 'cart C1'")); Assert.Equal("2 missing, 2 that don't belong", C1.CountedAs);
        _r.Desk.StartCount(); _r.Scan("31003", "31004", "31013"); Assert.Contains("Everything is here", _r.Sub); _r.Press("Finish count"); Assert.Equal("CART C1 IS COMPLETE", _r.Main); Assert.Equal("Complete", C1.CountedAs);
        _r.Desk.StartCount(); _r.Scan("31003"); _r.Press("Stop without saving"); Assert.Equal("Complete", C1.CountedAs);
    }

    [Fact]
    public void Adding_changing_and_deleting()
    {
        _r.Mode(ScanMode.Cart); _r.Desk.Do("c0", "edit"); _r.Fill(("code", "bad id"), ("name", "Room 2"), ("school", "North School"), ("slots", "2")); Assert.Contains("letters, digits and dashes", _r.Desk.Ask!.Error);
        _r.Fill(("code", "c1"), ("name", "Room 2"), ("school", "North School")); Assert.Contains("already", _r.Desk.Ask!.Error);
        _r.Fill(("code", "R2"), ("name", "Room 2"), ("school", "North School"), ("slots", "2")); var id = _r.Station.FindCart("CART-r2")!.Id; Assert.Equal(id, _r.Desk.Cart);
        _r.Scan("31003", "31004", "31001"); Assert.Contains("full", _r.Sub);
        _r.Desk.Do($"c{id}", "edit"); _r.Fill(("slots", "1")); Assert.Contains("Slot 2 has a device", _r.Desk.Ask!.Error); _r.Desk.Cancel();
        _r.Desk.Do($"c{id}", "delete"); Assert.Contains("still has 2 devices", _r.Sub);
        _r.Do("31003", "uncart").Do("31004", "uncart"); _r.Desk.Do($"c{id}", "delete"); _r.Answer("yes"); Assert.Null(_r.Station.FindCart("R2")); Assert.Null(_r.Desk.Cart);
        _r.Desk.UndoLast(); Assert.Equal("Room 2", _r.Station.FindCart("R2")!.Name);
    }

    [Fact]
    public void Undo_puts_a_cart_back_as_it_was()
    {
        void PutsBack(Action act) { var was = _r.Everything(); act(); Assert.NotEqual(was, _r.Everything()); _r.Desk.UndoLast(); Assert.StartsWith("UNDONE", _r.Main); Assert.Equal(was, _r.Everything()); }
        _r.Mode(ScanMode.Cart).Scan("CART-C1");
        PutsBack(() => _r.Scan("31003")); PutsBack(() => { _r.Desk.PickSlot(9); _r.Scan("31013"); }); PutsBack(() => _r.Do("31013", "uncart"));
        PutsBack(() => { _r.Do("31013", "untag"); _r.Answer("Wrong"); });
        _r.Do("31013", "uncart"); _r.Desk.PickSlot(3); _r.Scan("31003"); _r.Desk.UndoLast(); _r.Desk.UndoLast(); Assert.Equal("C1 slot 3", Slot("31013"));
    }

    /// <summary>The slot number it has now is taken in the other cart: that is only in the way for a moment, and mustn't stop it.</summary>
    [Fact]
    public void A_device_moves_to_another_cart_whatever_is_in_the_same_slot_there()
    {
        _r.Station.SaveCart(null, "C2", "Cart two", "North School", "", 5); var c2 = _r.Station.FindCart("C2")!.Id;
        _r.Station.PutInCart(_r.Device("31003"), c2, 3); var was = _r.Everything();                    // 31013 is in C1 slot 3
        _r.Station.PutInCart(_r.Device("31003"), C1.Id, 5); Assert.Equal("C1 slot 5", Slot("31003"));
        _r.Station.PutInCart(_r.Device("31004"), c2, 5); _r.Station.TakeOutOfCart(_r.Device("31004"));
        _r.Mode(ScanMode.Cart).Scan("CART-C2"); _r.Desk.PickSlot(3); _r.Scan("31013"); Assert.Equal("C2 slot 3", Slot("31013")); _r.Desk.UndoLast(); Assert.Equal("C1 slot 3", Slot("31013"));
        // And back: C1 slot 5 is where it came from, and C2 slot 5 is taken by now.
        _r.Station.PutInCart(_r.Device("31004"), c2, 5); _r.Mode(ScanMode.Cart).Scan("CART-C2"); _r.Desk.PickSlot(1); _r.Scan("31003"); Assert.Equal("C2 slot 1", Slot("31003")); _r.Desk.UndoLast(); Assert.Equal("C1 slot 5", Slot("31003"));
    }
}
