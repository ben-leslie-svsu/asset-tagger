using System.Globalization;
using System.Text.RegularExpressions;
using Ats.Data;

namespace Ats.Core;

/// <summary>An import of existing devices. What it did carries its key, so it can be taken back.</summary>
public sealed record DeviceImport(long Id, string Key, string At, string By, string Source, int Tagged, int HandedOut, int Waiting);

/// <summary>
/// Existing devices, from a list kept before this station or an export from another system (03-OldList.ps1). With an
/// asset ID and a serial a device is tagged as it is, and handed out to whoever the list says. With only one of the two
/// it waits: its first scan in Tag new devices settles it (Station.OldList.cs).
/// </summary>
public sealed partial class Station
{
    static readonly ListColumn[] DeviceColumns =
    [
        new("asset", "Asset ID", false, ["annotatedassetid", "assetid", "assettag", "assetnumber", "assetno", "asset", "tag", "tagnumber", "tagno", "propertytag", "propertynumber", "inventorynumber", "inventory"]),
        new("serial", "Serial number", false, ["serialnumber", "serial", "serialno", "sn", "deviceserial", "deviceserialnumber", "servicetag"]),
        new("student", "Who has it (ID, email or name)", false, ["annotateduser", "assignedto", "assigneduser", "studentid", "studentnumber", "studentno", "studentidnumber", "student", "studentname", "studentemail", "user", "username", "useremail", "email", "name", "owner", "mostrecentuser", "recentuser"]),
        new("type", "Device type", false, ["devicetype", "type", "category", "assettype"]),
        new("school", "School", false, ["school", "building", "site", "schoolname", "campus"]),
    ];

    /// <summary>One row of the list. Line: its row in the sheet, where the heading is row 1.</summary>
    sealed class DeviceRow(int line, string asset, string serial, string who, string type = "", string school = "")
    {
        public int Line = line; public string Asset = asset, Serial = serial, Who = who, Type = type, School = school;
        public Person? Person; public bool HandOut;
        /// <summary>What is left to do about it, and whether that is finding out who has it.</summary>
        public string Problem = ""; public bool FindOwner;
        public string Conflict = "";
        public string Name => Asset == "" ? Serial : Asset;
    }

    sealed class DevicePlan
    {
        public readonly List<DeviceRow> Tag = [], Wait = [];
        public readonly List<(int Line, string Text)> Skipped = [], NoStudent = [], NotHandedOut = [];
        public readonly List<int> NoDevice = [];
        /// <summary>An asset ID kept for new devices, as the list spells it. Only a device added by hand can have it.</summary>
        public string FromList = "";
        public int Already; public int HandOuts => Tag.Count(t => t.HandOut);
    }

    // ------------------------------------------------------------ who the list means

    /// <summary>"Doe, Jane", " Jane  Doe " and "jane.doe" as "jane doe" (Get-StudentNameKey).</summary>
    static string NameKey(string text)
    {
        var t = text.Trim().ToLowerInvariant();
        if (Regex.Match(t, @"^([^,]+),\s*(.+)$") is { Success: true } m) t = $"{m.Groups[2].Value} {m.Groups[1].Value}";
        return Regex.Replace(Regex.Replace(Regex.Replace(t, "[._]", " "), @"[^\p{L}0-9' -]", ""), @"\s+", " ").Trim();
    }

    Dictionary<string, HashSet<Person>> NameIndex()
    {
        var index = new Dictionary<string, HashSet<Person>>();
        foreach (var p in _people.Values)
        {
            var key = NameKey(p.Name); if (key == "") continue;
            var w = key.Split(' ');
            foreach (var form in w.Length < 2 ? [key] : new[] { key, $"{w[^1]} {string.Join(' ', w[..^1])}", $"{w[0]} {w[^1]}" })
                if (index.TryGetValue(form, out var all)) all.Add(p); else index[form] = [p];
        }
        return index;
    }

    /// <summary>Who is meant by an ID, an email address (its first part is tried as an ID, then as first.last) or a name; otherwise why nobody is.</summary>
    (Person? Person, string Why) WhoIs(string text, Lazy<Dictionary<string, HashSet<Person>>> names)
    {
        if (text == "") return (null, "");
        var mail = Regex.Match(text, @"^([^@\s]+)@") is { Success: true } m ? m.Groups[1].Value : "";
        if ((FindPerson(text) ?? (mail == "" ? null : FindPerson(mail))) is { } p) return (p, "");
        if (InBrackets().Match(text) is { Success: true } a && FindPerson(a.Groups[1].Value) is { } b) return (b, "");
        var fits = names.Value.GetValueOrDefault(NameKey(mail == "" ? text : mail));
        return fits is { Count: 1 } ? (fits.First(), "") : (null, fits == null ? $"'{text}' is not on the student or staff list" : $"'{text}' fits {fits.Count} people");
    }

    // ------------------------------------------------------------ what a list would do

    /// <summary>Sorts the rows, changing nothing (Get-OldListPlan).</summary>
    DevicePlan SortDevices(IEnumerable<DeviceRow> given, bool byHand = false)
    {
        var plan = new DevicePlan(); var rows = new List<DeviceRow>();
        var devices = ReadDevices("").ToDictionary(d => d.Serial, StringComparer.OrdinalIgnoreCase);
        var tagged = devices.Values.Where(d => d.Asset != "").ToDictionary(d => d.Asset, StringComparer.OrdinalIgnoreCase);
        var free = FreeIds().Select(f => f.Asset).ToHashSet(StringComparer.OrdinalIgnoreCase);
        var known = _cn.Rows("SELECT asset_id FROM asset_id").Select(r => r[0]).ToDictionary(x => x, StringComparer.OrdinalIgnoreCase);
        var old = OldList(); var oldAssets = old.Where(o => o.Asset != "").Select(o => o.Asset).ToHashSet(StringComparer.OrdinalIgnoreCase); var oldSerials = old.Where(o => o.Serial != "").Select(o => o.Serial).ToHashSet(StringComparer.OrdinalIgnoreCase);
        void Skip(DeviceRow r, string why) => plan.Skipped.Add((r.Line, why));

        foreach (var r in given)
        {
            if (r.Asset == "" && r.Serial == "") { if (r.Who != "") plan.NoDevice.Add(r.Line); continue; }
            // Not a device, only what the station thinks is one: scanned, it would read as the card or the tag.
            if (r.Asset.Length > 40 || r.Asset.Any(char.IsControl)) Skip(r, $"'{r.Asset}' does not look like an asset ID");
            else if (r.Asset != "" && _people.ContainsKey(r.Asset)) Skip(r, $"'{r.Asset}' is a student's ID, not an asset ID");
            else if (r.Serial != "" && !Regex.IsMatch(r.Serial, Settings.SerialPattern)) Skip(r, $"'{r.Serial}' does not look like a serial number");
            else if (r.Serial != "" && !r.Serial.Equals(r.Asset, StringComparison.OrdinalIgnoreCase) && (tagged.ContainsKey(r.Serial) || free.Contains(r.Serial) || oldAssets.Contains(r.Serial))) Skip(r, $"the serial '{r.Serial}' is one of this station's asset IDs");
            else { if (known.TryGetValue(r.Asset, out var spelled)) r.Asset = spelled; rows.Add(r); }
        }

        // The same serial or asset ID twice: a plain repeat keeps the first row. Rows that disagree are all left out:
        // which one is right is a question for the sheet, not a guess for the station.
        var drop = new Dictionary<DeviceRow, string>();
        foreach (var bySerial in new[] { true, false })
            foreach (var g in rows.Where(r => (bySerial ? r.Serial : r.Asset) != "").GroupBy(r => bySerial ? r.Serial : r.Asset, StringComparer.OrdinalIgnoreCase).Where(g => g.Count() > 1))
            {
                string Other(DeviceRow r) => bySerial ? r.Asset : r.Serial;
                var what = $"{(bySerial ? "serial" : "asset ID")} {g.Key}"; var others = g.Select(Other).Where(x => x != "").Distinct(StringComparer.OrdinalIgnoreCase).ToList();
                if (others.Count > 1) { foreach (var x in g) drop[x] = $"{what} is on rows {string.Join(", ", g.Select(x => x.Line))} with different {(bySerial ? "asset IDs" : "serials")} ({string.Join(", ", others)}): fix the sheet"; continue; }
                var keep = g.FirstOrDefault(x => Other(x) != "") ?? g.First();
                var who = g.Select(x => x.Who).Where(x => x != "").Distinct(StringComparer.OrdinalIgnoreCase).ToList();
                // The same rows may repeat by serial and by asset ID: said once.
                if (keep.Conflict != "") { }
                else if (who.Count > 1) { keep.Conflict = $"listed for {who.Count} people on rows {string.Join(", ", g.Select(x => x.Line))} ({string.Join("; ", who)})"; keep.Who = string.Join("; ", who); }
                else if (keep.Who == "" && who.Count == 1) keep.Who = who[0];
                foreach (var x in g) if (x != keep) drop.TryAdd(x, $"{what} is listed again: row {keep.Line} is used");
            }

        var names = new Lazy<Dictionary<string, HashSet<Person>>>(NameIndex);
        var has = tagged.Values.Where(d => d.Holder is { Loan: false }).GroupBy(d => d.Holder!.PersonId).ToDictionary(g => g.Key, g => g.Select(d => d.Asset).ToList());
        foreach (var r in rows)
        {
            if (drop.TryGetValue(r, out var why)) { Skip(r, why); continue; }
            var here = devices.GetValueOrDefault(r.Serial); var on = tagged.GetValueOrDefault(r.Asset);
            if (here is { Asset: not "" }) { if (r.Asset == "" || here.Asset.Equals(r.Asset, StringComparison.OrdinalIgnoreCase)) plan.Already++; else Skip(r, $"serial {here.Serial} is already tagged here as {here.Asset}, not {r.Asset}"); continue; }
            if (on != null) { if (r.Serial == "") plan.Already++; else Skip(r, $"asset ID {on.Asset} is already on serial {on.Serial} here, not {r.Serial}"); continue; }
            if (r.Asset == "" ? oldSerials.Contains(r.Serial) : r.Serial == "" && oldAssets.Contains(r.Asset)) { plan.Already++; continue; }
            if (here is { Gone: true }) { Skip(r, $"serial {here.Serial} was reported {here.LostOrStolen} here"); continue; }
            // The station's own asset IDs are for the new devices it tags. A list never takes one, even one still unused.
            if (free.Contains(r.Asset))
            {
                if (!byHand) { Skip(r, $"asset ID {r.Asset} is in this station's own list, which is kept for new devices"); continue; }
                plan.FromList = r.Asset;
            }

            var (person, unknown) = r.Conflict != "" ? (null, r.Conflict) : WhoIs(r.Who, names);
            r.Person = person;
            var ready = r.Asset != "" && r.Serial != "";
            if (!ready) r.Problem = r.Serial != "" ? "no asset ID on the list: waiting for the device to be scanned" : "no serial on the list: waiting for its asset label and serial to be scanned";
            (ready ? plan.Tag : plan.Wait).Add(r);
            if (r.Who == "") continue;
            var stop = person == null ? unknown : !ready ? ""
                : here is { InService: false } ? $"it is marked {here.ConditionText} here"
                : !person.Staff && has.GetValueOrDefault(person.Id) is { } more ? $"{person} already has {string.Join(", ", more)} (one device per student)" : "";
            if (stop != "")
            {
                (person == null && r.Conflict == "" ? plan.NoStudent : plan.NotHandedOut).Add((r.Line, $"{r.Name}: {stop}"));
                r.FindOwner = true; r.Problem = ready ? $"{stop}: not handed out" : $"{r.Problem}; {stop}: it will not be handed out when it is linked";
            }
            else if (ready)
            {
                r.HandOut = true;
                if (has.TryGetValue(person!.Id, out var theirs)) theirs.Add(r.Asset); else has[person.Id] = [r.Asset];
            }
        }
        return plan;
    }

    ListPlan PlanDevices(TableFile file, IReadOnlyDictionary<string, string> col)
    {
        string C(string name) => col.GetValueOrDefault(name, "");
        if (C("asset") == "" && C("serial") == "") throw new RefusedException("Pick the column with the asset ID, the one with the serial number, or both.");
        if (C("asset") != "" && C("asset") == C("serial")) throw new RefusedException("The asset ID and the serial number can't be the same column.");
        var schools = Buildings(); var notTypes = new HashSet<string>(StringComparer.OrdinalIgnoreCase); var notSchools = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        // Not one of ours: said once, and left as it would be without the column.
        string One(IEnumerable<string> from, string text, HashSet<string> not) { if (text == "") return ""; if (from.FirstOrDefault(x => x.Equals(text, StringComparison.OrdinalIgnoreCase)) is { } x) return x; not.Add(text); return ""; }
        var every = One(Settings.DeviceTypes, C("each"), []);
        var plan = SortDevices(file.Rows.Select((r, i) => new DeviceRow(file.Line(i), Words.Clean(file.Cell(r, C("asset"))), Words.CleanSerial(file.Cell(r, C("serial")), Settings), Words.Clean(file.Cell(r, C("student"))),
            C("type") == "" ? every : One(Settings.DeviceTypes, file.Cell(r, C("type")).Trim(), notTypes), One(schools, file.Cell(r, C("school")).Trim(), notSchools))));

        int assets = plan.Wait.Count(w => w.Asset != ""), serials = plan.Wait.Count - assets, take = plan.Tag.Count + plan.Wait.Count;
        var notes = new List<string>();
        if (plan.Tag.Count > 0) notes.Add($"{Many(plan.Tag.Count, "device has", "devices have")} an asset ID and a serial: tagged as {(plan.Tag.Count == 1 ? "it is" : "they are")}, with the label {(plan.Tag.Count == 1 ? "it has" : "they have")}. {(plan.HandOuts == 0 ? "None is handed out." : $"{plan.HandOuts:N0} handed out to who the list says has {(plan.HandOuts == 1 ? "it" : "them")}.")}");
        if (serials > 0) notes.Add($"{Many(serials, "serial has", "serials have")} no asset ID, and {(serials == 1 ? "waits" : "wait")}. The first scan in Tag new devices asks you to look for a label.");
        if (assets > 0) notes.Add($"{Many(assets, "asset ID has", "asset IDs have")} no serial, and {(assets == 1 ? "waits" : "wait")}. In Tag new devices, scan the label and then the device's serial.");
        if (plan.Already > 0) notes.Add($"{Many(plan.Already, "row is", "rows are")} in the records already. Nothing to do.");
        if (plan.NoDevice.Count > 0) notes.Add($"{Many(plan.NoDevice.Count, "row has", "rows have")} a student but no asset ID or serial, so there is nothing to bring in: row {Some([.. plan.NoDevice.Select(n => $"{n}")])}.");
        if (notTypes.Count > 0) notes.Add($"Not one of the device types here: {Some(notTypes)}. {(notTypes.Count == 1 ? "It is" : "They are")} recorded as {Settings.DefaultDeviceType}.");
        if (notSchools.Count > 0) notes.Add($"Not one of the schools here: {Some(notSchools)}. Those devices are recorded with no school.");
        if (plan.Wait.Count > 0 && (C("type") != "" || every != "" || C("school") != "")) notes.Add("The type and the school are only kept for a device with both an asset ID and a serial. The ones that wait get theirs when they are tagged.");
        IReadOnlyList<string> Rows(List<(int Line, string Text)> from) => [.. from.OrderBy(x => x.Line).Select(x => $"Row {x.Line}: {x.Text}")];
        ListDetail[] details = [new("Left out", Rows(plan.Skipped)), new("Not on the student or staff list: brought in, not handed out", Rows(plan.NoStudent)), new("Brought in, not handed out", Rows(plan.NotHandedOut))];
        return new(take, take == 0 ? $"Nothing new in {Many(file.Rows.Count, "row", "rows")}." : $"{Many(take, "device", "devices")} from {Many(file.Rows.Count, "row", "rows")}: {plan.Tag.Count:N0} tagged, {plan.HandOuts:N0} handed out, {plan.Wait.Count:N0} waiting for a scan. {plan.Skipped.Count:N0} left out.",
            notes, plan.Skipped.Count + plan.NoStudent.Count + plan.NotHandedOut.Count + plan.NoDevice.Count + notTypes.Count + notSchools.Count > 0,
            () => take == 0 ? throw new RefusedException("There is nothing new in this list.") : ImportDevices(plan, file.Name), [.. details.Where(d => d.Lines.Count > 0)]);
    }

    // ------------------------------------------------------------ bringing them in

    static string ImportMark(string key) => $"[import {key}]";

    Result ImportDevices(DevicePlan plan, string source)
    {
        Backup(true);
        using var c = new Change(this, _cn) { KeepSteps = false };
        var key = Now.UtcDateTime.ToString("yyyyMMdd-HHmmss", CultureInfo.InvariantCulture); var first = key;
        for (var n = 2; _cn.Scalar("SELECT 1 FROM import_batch WHERE key = ?1", key) != null; n++) key = $"{first}-{n}";
        c.Log("devices.imported", null, null, $"{plan.Tag.Count} tagged, {plan.HandOuts} handed out, {plan.Wait.Count} waiting", source, main: true);
        c.Insert("import_batch", ("key", key), ("at", c.At), ("operator", Operator), ("source", source), ("tagged", plan.Tag.Count), ("handed_out", plan.HandOuts), ("waiting", plan.Wait.Count));
        foreach (var r in plan.Tag) { ForgetOpen(c, r); TagExistingStep(c, r, $"imported from {source} (row {r.Line}) {ImportMark(key)}"); }
        foreach (var r in plan.Wait)
        {
            ForgetOpen(c, r);
            // Listed for two people: whoever links it has to find out.
            c.Insert("old_list_waiting", ("asset_id", Null(r.Asset)), ("serial", Null(r.Serial)), ("student_id", r.Person?.Key ?? ""), ("student_name", r.Person?.Name ?? ""), ("student_text", r.Conflict == "" ? r.Who : ""), ("source", source), ("source_row", $"{r.Line}"));
        }
        foreach (var r in plan.Tag.Where(t => t.Problem != "").Concat(plan.Wait))
            c.Insert("import_followup", ("import_key", key), ("source_row", $"{r.Line}"), ("asset_text", r.Asset), ("serial_text", r.Serial), ("student_text", r.Who), ("kind", r.Asset != "" && r.Serial != "" ? "hand-out" : "link"), ("needs_hand_out", r.FindOwner ? 1 : 0), ("problem", r.Problem), ("source", source));
        c.Commit();
        var look = plan.Tag.Count(t => t.FindOwner);
        return new("EXISTING DEVICES IMPORTED", $"{Many(plan.Tag.Count, "device", "devices")} tagged, {plan.HandOuts:N0} handed out, {plan.Wait.Count:N0} waiting for a scan in Tag new devices.{(look == 0 ? "" : $" {look:N0} listed as Check import: find out who has {(look == 1 ? "it" : "them")}.")}{Elsewhere(plan.Tag.Select(t => t.Type == "" ? Settings.DefaultDeviceType : t.Type))} Records has a button to undo this import.", look == 0 ? "ok" : "warn");
    }

    /// <summary>The list shows one type at a time.</summary>
    string Elsewhere(IEnumerable<string> types) => types.Where(t => t != Settings.WorkingType).Distinct().ToList() is { Count: > 0 } other ? $" To see {string.Join(" and ", other)} devices in the list, pick that under Working on." : "";

    /// <summary>What an import before this one left open about the same device doesn't count any more.</summary>
    static void ForgetOpen(Change c, DeviceRow r)
    {
        if (r.Asset != "") c.Bulk("DELETE FROM import_followup WHERE asset_text = ?1", r.Asset);
        if (r.Serial != "") c.Bulk("DELETE FROM import_followup WHERE serial_text = ?1 COLLATE NOCASE", r.Serial);
    }

    /// <summary>Tags a device with the asset ID that is on it already, and hands it out if the list says so.</summary>
    long TagExistingStep(Change c, DeviceRow r, string note, bool main = false)
    {
        var known = _cn.Scalar("SELECT id FROM device WHERE serial = ?1", r.Serial) as long?;
        var id = known ?? c.Insert("device", ("serial", r.Serial), ("type", r.Type == "" ? Settings.DefaultDeviceType : r.Type));
        if (known != null && r.Type != "") c.Set("device", id, ("type", r.Type));
        if (r.School != "") c.Set("device", id, ("building_id", _cn.Scalar("SELECT id FROM building WHERE name = ?1 AND listed = 1", r.School)));
        if (_cn.Scalar("SELECT 1 FROM asset_id WHERE asset_id = ?1", r.Asset) == null) c.Insert("asset_id", ("asset_id", r.Asset));
        c.Insert("tag", ("asset_id", r.Asset), ("device_id", id), ("started_at", c.At), ("started_by", Operator), ("note", note));
        var d = GetDevice(id);
        c.Log("tag.assigned", d, null, note, r.Asset, main);
        // Either half may have been waiting on an older list.
        foreach (var half in new[] { OldByAsset(r.Asset), OldBySerial(r.Serial) }) if (half != null) { c.Delete("old_list_waiting", half.Id); TouchedIds.Add(half.Asset == "" ? half.Serial : half.Asset); }
        if (r.HandOut) HandOutStep(c, r.Person!, d, note);
        TouchedIds.Add(r.Asset);
        return id;
    }

    // ------------------------------------------------------------ taking an import back

    /// <summary>The newest import that hasn't been undone.</summary>
    public DeviceImport? LastImport() => _cn.Rows("SELECT id, key, at, operator, source, coalesce(tagged, 0), coalesce(handed_out, 0), coalesce(waiting, 0) FROM import_batch WHERE undone_at IS NULL ORDER BY at DESC, id DESC LIMIT 1")
        .Select(r => new DeviceImport(long.Parse(r[0]), r[1], r[2], r[3], r[4], int.Parse(r[5]), int.Parse(r[6]), int.Parse(r[7]))).FirstOrDefault();

    /// <summary>What undoing an import would do. A device something has happened to since is kept as it is (Get-UndoImportPlan).</summary>
    (List<(long Tag, Device Device)> Untag, List<long> Waiting, List<string> Kept) PlanUndoImport(DeviceImport import)
    {
        var mark = ImportMark(import.Key); var untag = new List<(long, Device)>(); var waiting = new List<long>(); var kept = new List<string>();
        foreach (var t in _cn.Rows("SELECT id, asset_id, device_id, ended_at FROM tag WHERE substr(note, -length(?1)) = ?1 ORDER BY id", mark))
        {
            var d = GetDevice(long.Parse(t[2]));
            var hands = _cn.Rows("SELECT ended_at, substr(note, -length(?2)) = ?2 FROM checkout WHERE device_id = ?1 AND started_at >= ?3 AND coalesce(end_reason, '') <> 'undone'", d.Id, mark, import.At);
            var why = t[3] != "" ? "untagged or tagged again since"
                : hands.Any(h => h[1] == "0") ? "handed out since" : hands.Any(h => h[0] != "") ? "checked in since"
                : string.CompareOrdinal(d.ConditionAt, import.At) >= 0 || d.RepairId != null ? "marked broken, decommissioned, in repair or back in service since"
                : d.MissingSince != "" ? "marked missing since" : d.Loaner ? "a loaner since" : d.Cart != "" ? $"put in cart {d.Cart} since" : "";
            if (why != "") kept.Add($"{t[1]}: {why}"); else untag.Add((long.Parse(t[0]), d));
        }
        foreach (var f in _cn.Rows("SELECT asset_text, serial_text FROM import_followup WHERE import_key = ?1 AND kind = 'link'", import.Key))
            if ((f[0] != "" ? OldByAsset(f[0]) : OldBySerial(f[1])) is { } o) waiting.Add(o.Id);
        return (untag, waiting, kept);
    }

    /// <summary>What undoing the last import would do, in words. Shown before it is done, and checked against again then.</summary>
    public string UndoImportText(DeviceImport import)
    {
        var (untag, waiting, kept) = PlanUndoImport(import); var held = untag.Count(u => u.Device.Holder != null);
        return $"{Many(untag.Count, "device", "devices")} it tagged lose their asset ID here, and {held:N0} of them {(held == 1 ? "is" : "are")} no longer with who it said. {Many(waiting.Count, "entry", "entries")} still waiting for a scan {(waiting.Count == 1 ? "comes" : "come")} off."
            + (kept.Count == 0 ? "" : $"\n\n{Many(kept.Count, "device stays", "devices stay")} as {(kept.Count == 1 ? "it is" : "they are")}, because of what was done after the import: {Shortly(kept)}");
    }

    public Result UndoImport(DeviceImport import)
    {
        Backup(true);
        var (untag, waiting, kept) = PlanUndoImport(import); var note = $"import undone {ImportMark(import.Key)}";
        if (_cn.Scalar("SELECT undone_at FROM import_batch WHERE id = ?1", import.Id) is string) throw new RefusedException("That import has been undone already.");
        using var c = new Change(this, _cn) { KeepSteps = false };
        c.Log("devices.import-undone", null, null, $"{untag.Count} untagged, {waiting.Count} no longer waiting, {kept.Count} kept", import.Source, main: true);
        foreach (var (tag, d) in untag)
        {
            // It was never really handed out here, so it isn't who had it last either.
            if (d.Holder is { } h) { EndCheckout(c, h, "undone", note); c.Log("handout.returned", d, h.PersonId, note, d.Asset); }
            c.Set("tag", tag, ("ended_at", c.At), ("end_reason", note), ("label_needed", 0));
            c.Log("tag.void", d, null, note, d.Asset);
        }
        foreach (var id in waiting) c.Delete("old_list_waiting", id);
        // What was kept may still need somebody to look at it.
        var keep = kept.Select(k => k[..k.IndexOf(": ", StringComparison.Ordinal)]).ToHashSet(StringComparer.OrdinalIgnoreCase);
        foreach (var f in _cn.Rows("SELECT id, asset_text FROM import_followup WHERE import_key = ?1", import.Key)) if (f[1] == "" || !keep.Contains(f[1])) c.Bulk("DELETE FROM import_followup WHERE id = ?1", long.Parse(f[0]));
        c.Set("import_batch", import.Id, ("undone_at", c.At));
        c.Commit();
        return new("IMPORT UNDONE", $"{import.Source}: {Many(untag.Count, "device", "devices")} untagged, {Many(waiting.Count, "waiting entry", "waiting entries")} taken off.{(kept.Count == 0 ? "" : $" {kept.Count:N0} changed since the import and {(kept.Count == 1 ? "was" : "were")} left.")} A backup was made first.", "ok");
    }

    // ------------------------------------------------------------ one device, by hand

    /// <summary>
    /// Checks one existing device (Get-ExistingDevicePlan). A list brings in what it can; this refuses instead, so nothing
    /// is left to sort out later. Returns its serial, and whether its asset ID is one kept for new devices.
    /// </summary>
    public (string Serial, bool FromList) CheckExisting(string asset, string serial, string who) { var (r, p) = OneExisting(asset, serial, who, ""); return (r.Serial, p.FromList != ""); }

    (DeviceRow Row, DevicePlan Plan) OneExisting(string asset, string serial, string who, string type)
    {
        asset = Words.Clean(asset); serial = Words.CleanSerial(serial, Settings); who = Words.Clean(who);
        if (asset == "" || serial == "") throw new RefusedException("Scan or type the asset ID and the serial number.");
        if (who != "" && FindPerson(who) == null)
        {
            var fits = MatchPeople(who);
            if (fits.Count > 1) throw new RefusedException($"'{who}' fits {fits.Count} people: {string.Join("; ", fits.Take(4))}{(fits.Count > 4 ? "; ..." : "")}. Type more of the name, or the ID.");
            if (fits.Count == 1) who = fits[0].Key;
        }
        var row = new DeviceRow(1, asset, serial, who, type); var p = SortDevices([row], byHand: true);
        if (p.Skipped is [var no]) throw new RefusedException($"{char.ToUpperInvariant(no.Text[0])}{no.Text[1..]}.");
        if (p.Tag.Count == 0) throw new RefusedException($"{row.Asset} is on serial {row.Serial} here already. Nothing to add.");
        if (row.FindOwner) throw new RefusedException($"It can't be handed out: {row.Problem[..^": not handed out".Length]}. Change who has it, or clear that box to add the device with nobody.");
        return (row, p);
    }

    /// <param name="fromList">Its label has one of the asset IDs kept for new devices, and somebody has said that is right.</param>
    public Result AddExisting(string asset, string serial, string who = "", string type = "", bool fromList = false)
    {
        var (r, p) = OneExisting(asset, serial, who, type);
        if (p.FromList != "" && !fromList) throw new RefusedException($"{p.FromList} is one of the asset IDs kept for new devices.");
        using var c = new Change(this, _cn);
        var id = TagExistingStep(c, r, "added by hand: it had its label already", main: true);
        c.Commit();
        return new($"ADDED {r.Asset}", $"{GetDevice(id).Tagged} is in the records now. {(r.HandOut ? $"It is handed out to {r.Person}." : "Nobody has it yet: hand it out as usual.")}{Elsewhere([GetDevice(id).Type])}", "ok", c.Id);
    }
}
