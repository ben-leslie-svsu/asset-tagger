using Ats.Data;

namespace Ats.Core;

/// <summary>
/// Held: ATS's own status, never a Workspace or SolarWinds one, and never sent out (PLANS.md, one scan desk). A device
/// from another school scanned at the desk is held: it can't be handed out or lent until its school is put right in
/// SolarWinds and ATS sees it here. A barcode ATS doesn't know is held too, until it is checked in SolarWinds and ATS
/// knows it. Either hold clears by itself, with a line in the log.
/// </summary>
public sealed partial class Station
{
    public static string HeldText(Device d) =>
        $"{d.Asset} is held: {d.HoldNote.TrimEnd('.')}. It can't be handed out or lent until its school is put right in SolarWinds and ATS sees it at {(d.Building == "" ? "a school it covers" : "one of the schools being worked at")}.";

    /// <summary>Held, as it belongs to another school. Nothing else about it changes.</summary>
    public Result HoldElsewhere(Device device)
    {
        var d = GetDevice(device.Id);
        if (d.Held) return new($"HELD {d.Asset}", HeldText(d), "warn");
        using var c = new Change(this, _cn);
        var note = $"belongs to {d.Building}, scanned at {CoversText}: fix its site in SolarWinds";
        c.Set("device", d.Id, ("hold_note", note));
        c.Log("device.held", d, null, note);
        c.Commit();
        return new($"HELD {d.Asset}", HeldText(GetDevice(d.Id)), "warn", c.Id);
    }

    void ReleaseStep(Change c, Device d, string why)
    {
        c.Set("device", d.Id, ("hold_note", null));
        c.Log("device.released", d, null, why);
    }

    /// <summary>Its hold, if it has one and it is settled now: it belongs to a school being worked at. The device as it is after.</summary>
    public Device SettleHold(Device d)
    {
        if (!d.Held || AtOther(d) || CoverSchools().Count == 0 || Office || NeedsSignIn) return d;
        using var c = new Change(this, _cn);
        ReleaseStep(c, d, d.Building == "" ? "no longer at another school" : $"belongs to {d.Building} now");
        c.Commit();
        return GetDevice(d.Id);
    }

    /// <summary>Every hold that has settled: devices now at a school being worked at, barcodes ATS knows now. How many were cleared.</summary>
    public int SettleHolds()
    {
        var n = 0;
        if (Office || NeedsSignIn) return n;
        if (CoverSchools().Count > 0)
            foreach (var d in ReadDevices("WHERE d.hold_note IS NOT NULL")) if (!AtOther(d)) { SettleHold(d); n++; }
        foreach (var b in HeldBarcodes())
        {
            if (Find(b.Barcode).Device is not { } d) continue;
            using var c = new Change(this, _cn);
            c.Delete("held_barcode", b.Id);
            c.Log("barcode.known", d, null, $"{b.Barcode} was held as unknown since {Words.LocalTime(b.At)}: ATS knows it now");
            c.Commit();
            n++;
        }
        return n;
    }

    /// <summary>
    /// What SolarWinds says its site is, read on its panel: when that is a school being worked at, the device is moved
    /// there in ATS and its hold clears. Null when nothing changed.
    /// </summary>
    public Result? SchoolFromSolarWinds(long deviceId, string site)
    {
        var d = GetDevice(deviceId);
        if (!d.Held || site.Trim() == "") return null;
        var school = CoverSchools().Select(s => s.Name).FirstOrDefault(s => SolarWindsPlan.Site(s).Equals(site.Trim(), StringComparison.OrdinalIgnoreCase));
        if (school == null) return null;
        using var c = new Change(this, _cn);
        if (!school.Equals(d.Building, StringComparison.OrdinalIgnoreCase)) BuildingStep(c, d, school);
        ReleaseStep(c, d, $"SolarWinds has it at {site.Trim()}");
        c.Commit();
        return new($"NOT HELD {d.Asset}", $"SolarWinds has {d.Asset} at {site.Trim()}, so it belongs to {school} in ATS now and is no longer held.", "ok", c.Id);
    }

    // ------------------------------------------------------------ barcodes ATS doesn't know

    public List<HeldBarcode> HeldBarcodes() =>
        [.. _cn.Rows("SELECT id, barcode, held_at, held_by FROM held_barcode ORDER BY held_at").Select(r => new HeldBarcode(long.Parse(r[0]), r[1], r[2], r[3]))];

    /// <summary>Kept on hold: listed as Held until ATS knows it. Once is enough: scanning it again changes nothing.</summary>
    public Result HoldBarcode(string barcode)
    {
        var b = Words.Clean(barcode);
        if (b == "") throw new RefusedException("Nothing was scanned.");
        var text = $"'{b}' is not a device ATS knows. Check it in SolarWinds. It is on hold (Held in the device list) until ATS knows it, then the hold clears by itself. Nothing was handed out.";
        if (_cn.Scalar("SELECT 1 FROM held_barcode WHERE barcode = ?1", b) != null) return new("UNKNOWN: HELD", $"{text} It was held already.", "error");
        using var c = new Change(this, _cn);
        c.Insert("held_barcode", ("barcode", b), ("held_at", c.At), ("held_by", Operator), ("station", Environment.MachineName));
        c.Log("barcode.held", null, null, b, b);
        c.Commit();
        return new("UNKNOWN: HELD", text, "error");
    }

    /// <summary>It wasn't a device after all (a mistyped scan): off the Held list.</summary>
    public Result ReleaseBarcode(string barcode)
    {
        var b = Words.Clean(barcode);
        if (_cn.Scalar("SELECT id FROM held_barcode WHERE barcode = ?1", b) is not long id) throw new RefusedException($"'{b}' is not held.");
        using var c = new Change(this, _cn);
        c.Delete("held_barcode", id);
        c.Log("barcode.released", null, null, b, b);
        c.Commit();
        return new("NOT HELD", $"'{b}' is off the Held list.", "ok");
    }
}
