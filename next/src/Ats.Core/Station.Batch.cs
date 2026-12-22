using System.Text.Json;

namespace Ats.Core;

/// <summary>What one action would do to a whole list: which devices it is for, and why each of the others is left. Note: worth knowing first.</summary>
public sealed record BatchPlan(string Action, string Value, List<Device> Go, List<(Device Device, string Why)> Left, string Note = "")
{
    /// <summary>"31001 is with ...; 31002 is ...", the first few.</summary>
    public string LeftText => string.Join("; ", Left.Take(4).Select(l => $"{l.Device.Asset} {l.Why}")) + (Left.Count > 4 ? $"; and {Left.Count - 4:N0} more." : ".");
}

/// <summary>
/// One action for a whole list of devices (Manage > Batch, and Stage for school on several rows), done and undone as one.
/// What changes Google or Jamf comes with step 4.
/// </summary>
public sealed partial class Station
{
    /// <summary>These devices as they are now, in this order. One that isn't in the records any more is left out.</summary>
    public List<Device> GetDevices(IReadOnlyCollection<long> ids)
    {
        var all = ReadDevices("WHERE d.id IN (SELECT value FROM json_each(?1))", JsonSerializer.Serialize(ids)).ToDictionary(d => d.Id);
        return [.. ids.Distinct().Where(all.ContainsKey).Select(id => all[id])];
    }

    /// <summary>What it would do. Action: cartin (value: the cart's ID), cartout, school (its name, "" for none) or type.</summary>
    public BatchPlan PlanBatch(IReadOnlyCollection<long> ids, string action, string value = "")
    {
        var go = new List<Device>(); var left = new List<(Device, string)>(); var note = "";
        var cart = action == "cartin" ? long.TryParse(value, out var n) ? GetCart(n) : throw new RefusedException("Pick a cart.") : null;
        var there = cart == null ? [] : InCart(cart.Id).ToDictionary(x => x.Device.Id, x => x.Slot);
        var free = cart == null ? 0 : cart.Slots - there.Values.Count(s => s > 0);
        if (action == "type") value = Settings.DeviceTypes.FirstOrDefault(t => t.Equals(value.Trim(), StringComparison.OrdinalIgnoreCase)) ?? throw new RefusedException("Pick a device type.");
        if (action == "school" && value != "") value = Buildings().FirstOrDefault(b => b.Equals(value, StringComparison.OrdinalIgnoreCase)) ?? throw new RefusedException($"'{value}' is not one of the schools.");
        foreach (var d in GetDevices(ids))
        {
            // The same rule as for a scan: Chromebooks and iPads are never done together.
            var why = d.Asset == "" ? $"{d.Serial} has no asset tag now" : d.Type != Settings.WorkingType ? $"is recorded as {d.Type}, and the station is working on {Settings.WorkingType}" : action != "school" && AtOther(d) ? $"belongs to {d.Building}: move it here first" : action switch
            {
                "cartin" => NotForCarts(d) is { Why: not "" } no ? no.Why : there.GetValueOrDefault(d.Id) > 0 ? $"is in {d.Cart} already" : go.Count >= free ? "doesn't fit: the cart is full" : "",
                "cartout" => d.Cart == "" ? "is in no cart" : "",
                "school" => !value.Equals(d.Building, StringComparison.OrdinalIgnoreCase) ? "" : value == "" ? "has no school" : $"is set aside for {d.Building} already",
                "type" => value == d.Type ? $"is recorded as {value} already" : "",
                _ => throw new RefusedException("Pick what to do."),
            };
            if (why == "") go.Add(d); else left.Add((d, why));
        }
        if (action == "cartin" && go.Count(d => d.Cart != "" && !there.ContainsKey(d.Id)) is > 0 and var moved) note += $" {moved:N0} {(moved == 1 ? "comes" : "come")} out of another cart.";
        if (action is "cartin" or "cartout" && go.Count(d => d.Holder != null) is > 0 and var held) note += $" {held:N0} {(held == 1 ? "is" : "are")} handed out, and {(held == 1 ? "stays" : "stay")} so.";
        return new(action, value, go, left, note);
    }

    /// <summary>Does it, all of it or none, as one action to undo.</summary>
    public (Result Result, BatchPlan Done) DoBatch(BatchPlan shown)
    {
        var plan = PlanBatch([.. shown.Go.Concat(shown.Left.Select(l => l.Device)).Select(d => d.Id)], shown.Action, shown.Value);
        var (action, value, go, left, _) = plan;
        if (go.Count == 0) throw new RefusedException(left.Count == 0 ? "The list is empty: scan devices onto it first." : $"There is nothing to do for {(left.Count == 1 ? "it" : "any of them")}. {plan.LeftText}");
        using var c = new Change(this, _cn);
        var cart = action == "cartin" ? GetCart(long.Parse(value)) : null;
        var slots = cart == null ? [] : new Queue<int>(Enumerable.Range(1, cart.Slots).Except(InCart(cart.Id).Select(x => x.Slot)));
        var at = new List<int>();
        foreach (var d in go)
        {
            if (cart != null) { at.Add(slots.Dequeue()); InCartStep(c, d, cart, at[^1]); }
            else if (action == "cartout") OutOfCartStep(c, d, "");
            else if (action == "school") BuildingStep(c, d, value);
            else TypeStep(c, d, value);
        }
        c.Commit();
        var one = go.Count == 1; var them = one ? go[0].Tagged + " is" : $"{go.Count:N0} devices are"; var name = one ? go[0].Asset : $"{go.Count:N0} DEVICES";
        var (main, sub) = action switch
        {
            "cartin" => ($"IN CART {cart!.Code}: {name}", $"{them} in {cart.Name}, {(one ? "slot" : "slots")} {Words.Runs(at)}."),
            "cartout" => ($"OUT OF THE CART: {name}", $"{them} out of {(one ? go[0].Cart : "their carts")}."),
            "school" => ($"SCHOOL: {name}", $"{them} set aside for {(value == "" ? "no school now" : value)}."),
            _ => ($"TYPE: {name}", $"{them} recorded as {value} now."),
        };
        return (new(main, $"{sub}{(left.Count == 0 ? "" : $" {left.Count:N0} left as {(left.Count == 1 ? "it was" : "they were")}: {plan.LeftText}")}", left.Count == 0 ? "ok" : "warn", c.Id), plan);
    }
}
