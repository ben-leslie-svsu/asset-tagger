using System.Text.RegularExpressions;
using Ats.Data;

namespace Ats.Core;

public sealed record Cart(long Id, string Code, string Name, string Building, string Ou, int Slots, int Filled, string Counted, string CountedAs)
{
    public string Barcode => Station.CartPrefix + Code;
}

/// <summary>One device in a cart. Slot 0: in it, and nobody knows where.</summary>
public sealed record CartDevice(int Slot, Device Device);

/// <summary>What was scanned against what should be in the cart.</summary>
public sealed record CartCount(Cart Cart, IReadOnlyList<CartDevice> Present, IReadOnlyList<CartDevice> Missing, IReadOnlyList<Device> Wrong, IReadOnlyList<Device> Loose, IReadOnlyList<string> Unknown)
{
    public bool Complete => Missing.Count + Wrong.Count + Loose.Count + Unknown.Count == 0;
}

/// <summary>Carts: a device sits in a slot, whoever it is handed out to (18-Carts.ps1).</summary>
public sealed partial class Station
{
    public const string CartPrefix = "CART-";

    List<Cart> ReadCarts(string where, params object?[] args) => [.. _cn.Rows("""
        SELECT c.id, c.code, c.name, b.name, c.ou, c.slots, (SELECT count(*) FROM cart_slot s WHERE s.cart_id = c.id), a.at, a.missing, a.wrong + a.loose + a.unknown
        FROM cart c LEFT JOIN building b ON b.id = c.building_id LEFT JOIN cart_audit a ON a.id = (SELECT id FROM cart_audit WHERE cart_id = c.id ORDER BY at DESC, id DESC LIMIT 1)

        """ + where, args).Select(r => new Cart(long.Parse(r[0]), r[1], r[2], r[3], r[4], int.Parse(r[5]), int.Parse(r[6]), r[7],
            r[7] == "" ? "" : r[8] is "" or "0" && r[9] is "" or "0" ? "Complete" : string.Join(", ", new[] { r[8] is "" or "0" ? "" : $"{r[8]} missing", r[9] is "" or "0" ? "" : $"{r[9]} that don't belong" }.Where(x => x != ""))))];

    public List<Cart> Carts() => ReadCarts("ORDER BY c.code");
    public Cart GetCart(long id) => ReadCarts("WHERE c.id = ?1", id) is [var c] ? c : throw new RefusedException("That cart is not in the records.");

    /// <summary>A cart's barcode, or its ID.</summary>
    public Cart? FindCart(string text)
    {
        var t = Words.Clean(text);
        if (t.StartsWith(CartPrefix, StringComparison.OrdinalIgnoreCase)) t = t[CartPrefix.Length..];
        return ReadCarts("WHERE c.code = ?1", t).FirstOrDefault();
    }

    public List<CartDevice> InCart(long cart)
    {
        var slots = _cn.Rows("SELECT device_id, coalesce(slot, 0) FROM cart_slot WHERE cart_id = ?1", cart).ToDictionary(r => long.Parse(r[0]), r => int.Parse(r[1]));
        return [.. ReadDevices("WHERE cs.cart_id = ?1", cart).Select(d => new CartDevice(slots[d.Id], d)).OrderBy(x => x.Slot == 0).ThenBy(x => x.Slot)];
    }

    int FreeSlot(Cart cart) => Enumerable.Range(1, cart.Slots).Except(InCart(cart.Id).Select(x => x.Slot)).FirstOrDefault();

    /// <summary>A new cart (id null), or changes to one. Its ID stays the same: it is on the cart's label.</summary>
    public Result SaveCart(long? id, string code, string name, string building, string ou, int slots)
    {
        code = code.Trim(); name = OneLine(name); ou = ou.Trim();
        if (!Regex.IsMatch(code, "^[A-Za-z0-9][A-Za-z0-9-]{0,19}$")) throw new RefusedException($"A cart ID is letters, digits and dashes (up to 20), for example A114. '{code}' isn't.");
        if (name == "") throw new RefusedException("Give the cart a name, for example Room 114 Cart A.");
        if (name.IndexOfAny(['#', ',', '"']) >= 0) throw new RefusedException("A cart's name can't have # , or \" in it.");
        var place = building == "" ? (Buildings().Count == 0 ? null : throw new RefusedException("Pick the school the cart is at.")) : _cn.Scalar("SELECT id FROM building WHERE name = ?1", building) ?? throw new RefusedException($"'{building}' is not one of the schools.");
        if (ou != "" && ou[0] != '/') throw new RefusedException($"An OU starts with /. '{ou}' doesn't.");
        if (slots is < 1 or > 60) throw new RefusedException("A cart has 1 to 60 slots.");
        using var c = new Change(this, _cn);
        if (id == null)
        {
            if (FindCart(code) is { } known) throw new RefusedException($"There is a cart {known.Code} already: {known.Name}.");
            c.Insert("cart", ("code", code), ("name", name), ("building_id", place), ("ou", ou == "" ? null : ou), ("slots", slots));
        }
        else
        {
            if (InCart(id.Value).Max(x => (int?)x.Slot) is { } high && high > slots) throw new RefusedException($"Slot {high} has a device in it, so the cart can't have fewer than {high} slots.");
            var was = GetCart(id.Value); code = was.Code;
            if (was with { Name = name, Building = building, Ou = ou, Slots = slots } == was) throw new RefusedException("Nothing was changed.");
            c.Set("cart", id.Value, ("name", name), ("building_id", place), ("ou", ou == "" ? null : ou), ("slots", slots));
            foreach (var x in InCart(id.Value)) Touched.Add(x.Device.Id);
        }
        c.Log(id == null ? "cart.added" : "cart.changed", null, null, $"{name}, {slots} slots", code);
        c.Commit();
        return new($"CART {code}", id == null ? $"{name} is added, with {slots} slots. Print its labels, then scan devices to put them in." : $"{name}, {slots} slots: saved.", "ok", c.Id);
    }

    public Result DeleteCart(long id)
    {
        var cart = GetCart(id);
        if (cart.Filled > 0) throw new RefusedException($"Cart {cart.Code} still has {cart.Filled} {(cart.Filled == 1 ? "device" : "devices")} in it. Take them out first.");
        using var c = new Change(this, _cn);
        // Its counts are kept, by its ID.
        foreach (var r in _cn.Rows("SELECT id FROM cart_audit WHERE cart_id = ?1", id).ToList()) c.Set("cart_audit", long.Parse(r[0]), ("cart_id", null));
        c.Delete("cart", id);
        c.Log("cart.deleted", null, null, cart.Name, cart.Code);
        c.Commit();
        return new($"CART {cart.Code}", $"{cart.Name} is deleted.", "warn", c.Id);
    }

    /// <summary>Into a slot, or the lowest empty one (0). From another cart, it moves.</summary>
    public Result PutInCart(Device device, long cartId, int slot = 0)
    {
        var d = NeedTag(GetDevice(device.Id)); var cart = GetCart(cartId);
        if (NotForCarts(d) is { Why: not "" } no) throw new RefusedException($"{d.Asset} {no.Why}. {no.First}");
        var there = InCart(cartId); var mine = there.FirstOrDefault(x => x.Device.Id == d.Id);
        if (mine != null && (slot == 0 ? mine.Slot > 0 : slot == mine.Slot)) throw new RefusedException($"{d.Asset} is already in {d.Cart}.");
        if (slot == 0 && (slot = FreeSlot(cart)) == 0) throw new RefusedException($"Cart {cart.Code} is full ({cart.Slots} slots).");
        if (slot < 1 || slot > cart.Slots) throw new RefusedException($"Cart {cart.Code} has slots 1 to {cart.Slots}.");
        if (there.FirstOrDefault(x => x.Slot == slot) is { } other) throw new RefusedException($"{cart.Code} slot {slot} already has {other.Device.Asset}. Take it out first, or pick another slot.");
        using var c = new Change(this, _cn);
        InCartStep(c, d, cart, slot);
        c.Commit();
        return new($"SLOT {slot}: {d.Asset}", $"{d.Tagged} is in {cart.Code} slot {slot}.{(d.Cart == "" ? "" : $" It was in {d.Cart}.")}{(d.Holder == null ? "" : $" It is still handed out to {d.Holder}.")}", "ok", c.Id);
    }

    /// <summary>Why a device can't go in any cart, or "", and what to do first.</summary>
    static (string Why, string First) NotForCarts(Device d) => !d.InService ? ($"is marked {d.ConditionText}", "Put it back in service first.") : d.Loaner ? ("is a loaner", "Take it out of the loaners first.") : ("", "");

    void InCartStep(Change c, Device d, Cart cart, int slot)
    {
        if (d.Cart != "") c.Set("cart_slot", d.Id, ("cart_id", cart.Id), ("slot", slot), ("since", c.At));
        else c.Insert("cart_slot", ("device_id", d.Id), ("cart_id", cart.Id), ("slot", slot), ("since", c.At));
        c.Log("cart.in", d, d.Holder?.PersonId, d.Cart == "" ? "" : $"was in {d.Cart}", $"{cart.Code} slot {slot}");
    }

    public Result TakeOutOfCart(Device device)
    {
        var d = GetDevice(device.Id);
        if (d.Cart == "") throw new RefusedException($"{d.Asset} is not in a cart.");
        using var c = new Change(this, _cn);
        OutOfCartStep(c, d, "");
        c.Commit();
        return new($"OUT OF THE CART {d.Asset}", $"{d.Tagged} is out of {d.Cart}.{(d.Holder == null ? "" : $" It is still with {d.Holder}.")}", "ok", c.Id);
    }

    void OutOfCartStep(Change c, Device d, string note)
    {
        if (d.Cart == "") return;
        c.Delete("cart_slot", d.Id);
        c.Log("cart.out", d, d.Holder?.PersonId, note, d.Cart);
    }

    /// <summary>Compares what was scanned with what should be there. Changes nothing (Get-CartAudit).</summary>
    public CartCount CompareCart(long cartId, IReadOnlyCollection<long> scanned, IReadOnlyList<string> unknown)
    {
        var cart = GetCart(cartId); var belong = InCart(cartId); var mine = belong.Select(x => x.Device.Id).ToHashSet();
        var strays = scanned.Where(id => !mine.Contains(id)).Select(GetDevice).ToList();
        return new(cart, [.. belong.Where(x => scanned.Contains(x.Device.Id))], [.. belong.Where(x => !scanned.Contains(x.Device.Id))], [.. strays.Where(d => d.Cart != "")], [.. strays.Where(d => d.Cart == "")], unknown);
    }

    public Result SaveCartCount(CartCount n)
    {
        using var c = new Change(this, _cn);
        c.Insert("cart_audit", ("cart_code", n.Cart.Code), ("cart_id", n.Cart.Id), ("at", c.At), ("operator", Operator), ("present", n.Present.Count), ("missing", n.Missing.Count), ("wrong", n.Wrong.Count), ("loose", n.Loose.Count), ("unknown", n.Unknown.Count));
        c.Log("cart-audit", null, null, $"{n.Present.Count} in place, {n.Missing.Count} missing, {n.Wrong.Count + n.Loose.Count + n.Unknown.Count} that don't belong", n.Cart.Code);
        // Each device that was there has been seen, as in an audit.
        foreach (var d in n.Present.Select(x => x.Device).Concat(n.Wrong).Concat(n.Loose)) SeenStep(c, d, $"cart {n.Cart.Code}");
        c.Commit();
        static string Some<T>(string what, IReadOnlyList<T> list, Func<T, string> say) => list.Count == 0 ? "" : $" {what}: {string.Join(", ", list.Take(8).Select(say))}{(list.Count > 8 ? $" and {list.Count - 8} more" : "")}.";
        return n.Complete ? new($"CART {n.Cart.Code} IS COMPLETE", $"{n.Present.Count} {(n.Present.Count == 1 ? "device" : "devices")}, all in place.", "ok")
            : new($"CART {n.Cart.Code}: {n.Missing.Count} MISSING", $"{n.Present.Count} in place, {n.Wrong.Count + n.Loose.Count + n.Unknown.Count} that don't belong.{Some("Missing", n.Missing, x => $"{x.Device.Asset} (slot {(x.Slot == 0 ? "?" : x.Slot)}{(x.Device.Holder == null ? "" : $", with {x.Device.Holder.Name}")})")}{Some("From another cart", n.Wrong, d => $"{d.Asset} ({d.Cart})")}{Some("In no cart", n.Loose, d => d.Asset)}{Some("Not tagged", n.Unknown, x => x)}", "warn");
    }
}
