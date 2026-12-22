using Ats.Data;

namespace Ats.Core;

/// <summary>Devices an old list only half knows, and the smaller facts about a device (03-OldList.ps1, 12-Scanning.ps1, 25-DeviceTypes.ps1).</summary>
public sealed partial class Station
{
    List<OldEntry> ReadOld(string where, params object?[] args) => [.. _cn.Rows("SELECT id, asset_id, serial, student_id, student_name, student_text FROM old_list_waiting " + where, args).Select(r => new OldEntry(long.Parse(r[0]), r[1], r[2], r[3], r[4], r[5]))];

    public List<OldEntry> OldList() => ReadOld("ORDER BY coalesce(asset_id, serial)");
    public OldEntry? OldBySerial(string serial) => ReadOld("WHERE serial = ?1", serial).FirstOrDefault();
    public OldEntry? OldByAsset(string asset) => ReadOld("WHERE asset_id = ?1", asset).FirstOrDefault();
    public OldEntry GetOld(long id) => ReadOld("WHERE id = ?1", id) is [var o] ? o : throw new RefusedException("That is no longer waiting on the old list.");

    /// <summary>
    /// The old list says who has it: they are given it here too, unless something is in the way. Looked up now, since
    /// the student list may have changed after the import.
    /// </summary>
    string OldHandOutStep(Change c, Device d, OldEntry old)
    {
        c.Delete("old_list_waiting", old.Id);
        TouchedIds.Add(old.Asset == "" ? old.Serial : old.Asset);
        if ((FindPerson(old.StudentId) ?? FindPerson(old.StudentText)) is not { } p)
            return old.For == "" ? "" : $" The old list has it{old.For.Replace(" for ", " with ")}, who is not on the list now. Hand it out yourself if they still have it.";
        var why = d.Holder is { } h ? $"it is with {h}" : !d.InService ? $"it is marked {d.ConditionText}" : d.Loaner ? "it is a loaner" : !p.Staff && DevicesOf(p) is { Count: > 0 } has ? $"they have {Names(has)}" : "";
        if (why != "") return $" The old list has it with {p}, but it was not handed out: {why}.";
        HandOutStep(c, p, d, "from the old list");
        return $" Handed out to {p}, as on the old list.";
    }

    /// <summary>Pairs an asset ID that is already on a device, from before the station, with its serial. No label is needed.</summary>
    public Result Link(string assetText, string serial, OldEntry old)
    {
        var asset = Words.Clean(assetText);
        if (Find(asset).Device is { } on) throw new RefusedException($"{on.Asset} is already on serial {on.Serial} here, so it can't also be on {serial}. Check the label.");
        if (asset == "" || asset.Length > 40 || asset.Any(char.IsControl) || FindPerson(asset) != null) throw new RefusedException($"'{asset}' does not look like an asset ID.");
        var known = BySerial(serial);
        if (known is { Asset: not "" }) throw new RefusedException($"{serial} is already tagged here as {known.Asset}, so it can't also be {asset}. Check which label is on the device.");
        if (known is { Gone: true }) throw new RefusedException($"{serial} was reported {known.LostOrStolen}. Keep it aside.");
        // As the list spells it.
        asset = _cn.Scalar("SELECT asset_id FROM asset_id WHERE asset_id = ?1", asset) as string ?? OldByAsset(asset)?.Asset ?? asset;

        using var c = new Change(this, _cn);
        var id = known?.Id ?? c.Insert("device", ("serial", serial), ("type", Settings.DefaultDeviceType));
        if (_cn.Scalar("SELECT 1 FROM asset_id WHERE asset_id = ?1", asset) == null) c.Insert("asset_id", ("asset_id", asset));
        c.Insert("tag", ("asset_id", asset), ("device_id", id), ("started_at", c.At), ("started_by", Operator), ("note", "old list: it had its label already"));
        c.Log("tag.assigned", GetDevice(id), null, "old list: it had its label already", asset, main: true);
        var gave = OldHandOutStep(c, GetDevice(id), old);
        // Both halves may have been waiting, each on its own row.
        foreach (var half in new[] { OldByAsset(asset), OldBySerial(serial) }) if (half != null) { c.Delete("old_list_waiting", half.Id); TouchedIds.Add(half.Asset == "" ? half.Serial : half.Asset); }
        c.Commit();
        TouchedIds.Add(asset);
        return new($"LINKED {asset}", $"Linked to serial {serial}. It keeps the label it has.{gave}", "ok", c.Id);
    }

    /// <summary>A typo on the old list, say: it stops waiting.</summary>
    public Result RemoveOld(OldEntry entry, string why)
    {
        var o = GetOld(entry.Id);
        var name = o.Asset == "" ? o.Serial : o.Asset;
        using var c = new Change(this, _cn);
        c.Delete("old_list_waiting", o.Id);
        c.Log("old-list.removed", null, null, OneLine(why), name);
        c.Commit();
        TouchedIds.Add(name);
        return new("OFF THE OLD LIST", $"{name} is no longer waiting on the old list.", "ok", c.Id);
    }

    // ------------------------------------------------------------ type and school

    public Result SetType(Device device, string type)
    {
        var d = GetDevice(device.Id);
        type = Settings.DeviceTypes.FirstOrDefault(t => t.Equals(type.Trim(), StringComparison.OrdinalIgnoreCase)) ?? throw new RefusedException("Pick a device type.");
        if (type == d.Type) throw new RefusedException($"{d.Asset} is recorded as {type} already.");
        using var c = new Change(this, _cn);
        TypeStep(c, d, type);
        c.Commit();
        return new($"TYPE {d.Asset}", $"{d.Tagged} is recorded as {type} now (was {d.Type}).", "ok", c.Id);
    }

    static void TypeStep(Change c, Device d, string type) { c.Set("device", d.Id, ("type", type)); c.Log("type", d, null, $"was {d.Type}", type); }

    void BuildingStep(Change c, Device d, string building)
    {
        var place = building == "" ? null : _cn.Scalar("SELECT id FROM building WHERE name = ?1 AND listed = 1", building) ?? throw new RefusedException($"'{building}' is not one of the schools.");
        c.Set("device", d.Id, ("building_id", place));
        if (d.Loaner) c.Set("device", d.Id, ("loaner_building_id", place));
        c.Log("staged", d, null, building == "" ? "no school" : "", building);
    }

    /// <summary>The school a device belongs to, or is set aside for. "" for none (Set-DeviceStaging).</summary>
    public Result SetBuilding(Device device, string building)
    {
        var d = GetDevice(device.Id);
        if (building.Equals(d.Building, StringComparison.OrdinalIgnoreCase)) throw new RefusedException(building == "" ? $"{d.Asset} has no school." : $"{d.Asset} is set aside for {d.Building} already.");
        using var c = new Change(this, _cn);
        BuildingStep(c, d, building);
        c.Commit();
        return new($"SCHOOL {d.Asset}", building == "" ? $"{d.Tagged} is set aside for no school now." : $"{d.Tagged} is set aside for {building}.", "ok", c.Id);
    }
}
