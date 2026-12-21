using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using Microsoft.Data.Sqlite;

namespace Ats.Data.Import;

/// <summary>
/// Turns the station's records into a new database.
///
/// The station keys what it knows by asset ID; the database keys it by device
/// (serial). For anything still going on (a hand-out, a loan, a cart slot),
/// the device is the one wearing the asset ID now, because that is what the
/// station shows. For history it is the serial written on the row.
///
/// A row that breaks a rule is reported, never dropped: every row is also kept
/// as it was in legacy_row.
/// </summary>
public sealed class Importer
{
    sealed class Device
    {
        public int Id; public string Serial = "", Type = "", Condition = "InService", ConditionNote = "", ConditionAt = "", ConditionBy = "";
        public int? Building, LoanerBuilding; public string? Location, Ou, Flag, LoanerNote; public bool Returned, Loaner;
    }
    sealed class Person
    {
        public int Id; public string Kind = "", Key = "", Name = "", Grade = "", GradeFrom = "", Homeroom = "", Email = "", Ou = "", Role = "";
        public int? Building; public bool Active;
    }
    sealed class Building { public int Id; public string Name = ""; public bool Listed; public string? Ou, Site; public Dictionary<string, string> Grades = New<string>(); }
    sealed class Tag { public string Asset = "", Serial = "", Start = "", By = "", Note = ""; public string? End, Reason; public int Line; }
    sealed class Checkout
    {
        public string Key = "", Asset = "", Kind = "", Start = "", By = "", Note = ""; public string? Due, End, EndBy, Reason, EndNote, ReturnReason;
        public Device Device = null!; public Person Person = null!; public bool One; public CsvRow Row = null!;
    }
    sealed record Event(CsvRow Row, string Action, DateTime At, int File, Device? Device, Person? Person);

    static Dictionary<string, T> New<T>() => new(StringComparer.OrdinalIgnoreCase);
    static bool Is(string a, string b) => a.Equals(b, StringComparison.OrdinalIgnoreCase);
    static object? Blank(string? s) => string.IsNullOrEmpty(s) ? null : s;

    readonly LegacyRecords _rec;
    readonly SqliteConnection _cn;
    readonly Dictionary<string, Device> _devices = New<Device>();
    readonly Dictionary<string, Person> _people = New<Person>();
    readonly Dictionary<string, Building> _buildings = New<Building>();
    readonly List<Tag> _tags = [];
    readonly Dictionary<string, Tag> _tagNow = New<Tag>();
    readonly Dictionary<string, Tag> _tagLast = New<Tag>();
    readonly Dictionary<string, string> _hold = New<string>();
    readonly List<Checkout> _checkouts = [];
    readonly Dictionary<CsvRow, Checkout> _returnedBy = [];
    readonly HashSet<string> _spare = new(StringComparer.OrdinalIgnoreCase);

    public List<Problem> Problems { get; } = [];

    Importer(LegacyRecords rec, SqliteConnection cn) { _rec = rec; _cn = cn; }

    public static List<Problem> Run(LegacyRecords rec, SqliteConnection cn)
    {
        var im = new Importer(rec, cn);
        using var tx = cn.BeginTransaction();
        im.CheckShape();
        im.ReadBuildings();
        im.ReadPeople();
        im.ReadTags();
        im.ReadHandOuts();
        im.ReadLoans();
        im.SettleCheckouts();
        im.ReadDeviceState();
        var events = im.ReadEvents();
        im.WriteCore();
        im.WriteEvents(events);
        im.WriteMissing();
        im.WriteCarts();
        im.WriteRepairs();
        im.WriteMaintenance();
        im.WriteLists();
        im.WriteServices();
        im.WriteImports();
        im.WriteRest();
        im.WriteLegacyRows();
        tx.Commit();
        return im.Problems;
    }

    void Say(Severity s, CsvRow? r, string asset, string topic, string text, string also = "") =>
        Problems.Add(new(s, r?.File.Name ?? "", r?.Line ?? 0, asset.Trim(), topic, text, also));

    /// <summary>Something is still going on under an asset ID that is on no device now.</summary>
    void SayUntagged(CsvRow r, string asset, string topic, string what, Device? device)
    {
        var wears = device == null ? "" : _tagNow.Values.FirstOrDefault(t => Is(t.Serial, device.Serial))?.Asset ?? "";
        Say(Severity.Fix, r, asset, topic, $"{asset} {what}, but it is not on a device now.{(wears == "" ? "" : $" Its device wears {wears} now, and it is kept with that.")}", wears);
    }

    // ------------------------------------------------------------ shape

    /// <summary>Every column and every kind of row has to be one the importer knows.</summary>
    void CheckShape()
    {
        foreach (var f in _rec.All)
        {
            var spec = LegacyFiles.Find(f.Name)!;
            if (f.UnclosedQuoteLine > 0)
                Problems.Add(new(Severity.Unknown, f.Name, f.UnclosedQuoteLine, "", "", "A quote mark opens here and never closes, so the rows after it can't be read."));
            if (f.Header.Length == 0) continue;
            var needs = spec.Columns == "" ? [_rec.Config.AssetIdColumn] : spec.NeedList;
            foreach (var c in needs.Where(c => !f.Columns.ContainsKey(c)))
                Problems.Add(new(Severity.Unknown, f.Name, 1, "", "", $"There is no {c} column."));
            if (spec.Columns != "")
                foreach (var c in f.Header.Where(c => !spec.ColumnList.Contains(c, StringComparer.OrdinalIgnoreCase)))
                    Problems.Add(new(Severity.Unknown, f.Name, 1, "", "", $"The importer doesn't know the column '{c}'."));
            foreach (var r in f.Rows)
            {
                if (r.Fields.Length != f.Header.Length)
                    Say(Severity.Note, r, r["AssetID"], "", $"Has {r.Fields.Length} columns instead of {f.Header.Length}. Edited by hand?");
                if (spec.KindColumn != null && !spec.KindList.Contains(r[spec.KindColumn], StringComparer.OrdinalIgnoreCase))
                    Say(Severity.Unknown, r, r["AssetID"], "", $"The importer doesn't know this {spec.KindColumn}.");
                if (spec.TimeColumn != null && ParseTime(r[spec.TimeColumn]) == null)
                    Say(Severity.Note, r, r["AssetID"], "", "The time can't be read as a date.");
            }
        }
    }

    static DateTime? ParseTime(string s) =>
        DateTime.TryParse(s, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal | DateTimeStyles.AdjustToUniversal, out var d) ? d : null;

    /// <summary>One way of writing a time. Anything that isn't a time stays as it was.</summary>
    static string Time(string s) =>
        ParseTime(s) is { } d ? d.ToString(d.Ticks % TimeSpan.TicksPerSecond == 0 ? "yyyy-MM-ddTHH:mm:ssZ" : "yyyy-MM-ddTHH:mm:ss.fffffffZ", CultureInfo.InvariantCulture) : s;

    // ------------------------------------------------------------ who and where

    Building? BuildingOf(string name, bool listed = false)
    {
        name = name.Trim();
        if (name == "") return null;
        if (!_buildings.TryGetValue(name, out var b)) _buildings[name] = b = new() { Id = _buildings.Count + 1, Name = name };
        b.Listed |= listed;
        return b;
    }

    /// <summary>The station's own pairs of school and SolarWinds site, used until some are saved.</summary>
    static readonly (string School, string Site)[] DefaultSites =
    [
        ("AMHS", "AMHS"), ("Bennington Elementary", "Bennington Elementary"), ("Fisher Elementary", "Fisher Elementary"), ("MAUHS", "MAUHS"),
        ("MAUMS", "MAUMS"), ("Molly Stark School", "Molly Stark Elementary"), ("Monument Elementary", "Monument Elementary"),
        ("Pownal Elementary", "Pownal Elementary"), ("Shaftsbury Elementary", "Shaftsbury Elementary"), ("Woodford Elementary", "Woodford Hollow"),
    ];

    void ReadBuildings()
    {
        foreach (var r in _rec.Rows("schools.csv"))
        {
            var ou = r["OU"].Trim();
            if (r["School"].Trim() == "") continue;
            if (ou != "" && !ou.StartsWith('/')) { Say(Severity.Note, r, "", "", "An OU starts with /. This row is ignored, as the station does."); continue; }
            var b = BuildingOf(r["School"], true)!;
            var grade = GradeKey(r["Grade"]);
            if (grade == "") b.Ou = ou; else if (ou != "") b.Grades[grade] = ou;
        }
        if (_rec.File("solarwinds-sites.csv") == null)
            foreach (var (school, site) in DefaultSites) { if (_buildings.TryGetValue(school, out var b)) b.Site = site; }
        else
            foreach (var r in _rec.Rows("solarwinds-sites.csv"))
                if (r["SolarWindsSite"].Trim() is { Length: > 0 } site && BuildingOf(r["School"]) is { } b) b.Site = site;
    }

    /// <summary>One spelling per grade: '01', '1st', 'Grade 1' are all '1' (ConvertTo-GradeKey).</summary>
    public static string GradeKey(string grade)
    {
        var g = string.Join(' ', grade.ToUpperInvariant().Replace(".", "").Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));
        if (g.StartsWith("GRADE ", StringComparison.Ordinal)) g = g[6..];
        if (g.EndsWith(" GRADE", StringComparison.Ordinal)) g = g[..^6];
        var digits = g.Length > 2 && g[^2..] is "ST" or "ND" or "RD" or "TH" ? g[..^2] : g;
        if (digits != "" && digits.All(char.IsAsciiDigit) && int.TryParse(digits, out var n)) return n.ToString(CultureInfo.InvariantCulture);
        return g is "K" or "KG" or "KINDERGARTEN" ? "K" : g;
    }

    void ReadPeople()
    {
        foreach (var r in _rec.Rows("students.csv"))
        {
            var id = r["StudentID"].Trim();
            if (id == "" || _people.ContainsKey(id)) continue;
            _people[id] = new()
            {
                Id = _people.Count + 1, Kind = "student", Key = id, Active = true, Name = r["Name"].Trim(), Grade = r["Grade"].Trim(),
                GradeFrom = r["GradeFrom"].Trim(), Homeroom = r["Homeroom"].Trim(), Email = r["Email"].Trim(), Ou = r["OU"].Trim(),
            };
        }
        foreach (var r in _rec.Rows("staff.csv"))
        {
            var e = StaffEmail.Clean(r["Email"]);
            if (e == "") { Say(Severity.Note, r, "", "", "Not an email address, so this isn't a staff member. The station ignores it too."); continue; }
            if (_people.ContainsKey(e)) continue;
            _people[e] = new()
            {
                Id = _people.Count + 1, Kind = "staff", Key = e, Active = true, Name = r["Name"].Trim(), Email = e, Role = r["Role"].Trim(),
                Building = BuildingOf(r["School"])?.Id,
            };
        }
    }

    /// <summary>The person with this ID. One who has left is made from the row, inactive.</summary>
    Person? PersonOf(string id, string name)
    {
        id = id.Trim();
        if (id == "") return null;
        if (!_people.TryGetValue(id, out var p))
            _people[id] = p = new() { Id = _people.Count + 1, Kind = id.Contains('@') ? "staff" : "student", Key = id, Email = id.Contains('@') ? id : "" };
        if (!p.Active && name.Trim() != "") p.Name = name.Trim();
        return p;
    }

    /// <summary>Whoever has a device handed out with no ID on the row: one entry per device.</summary>
    Person Nobody(string asset, string name)
    {
        var key = "no-id:" + asset.Trim();
        if (!_people.TryGetValue(key, out var p)) _people[key] = p = new() { Id = _people.Count + 1, Kind = "unknown", Key = key };
        if (name.Trim() != "") p.Name = name.Trim();
        return p;
    }

    // ------------------------------------------------------------ devices and tags

    Device? DeviceBySerial(string serial, bool create)
    {
        serial = serial.Trim();
        if (serial == "") return null;
        if (!_devices.TryGetValue(serial, out var d) && create) _devices[serial] = d = new() { Id = _devices.Count + 1, Serial = serial, Type = _rec.Config.DefaultDeviceType };
        return d;
    }

    /// <summary>For history: the serial on the row, else whatever last wore the asset ID.</summary>
    Device? DeviceThen(CsvRow r, bool create = true, string assetColumn = "AssetID") =>
        DeviceBySerial(r["Serial"], create) ?? (_tagLast.TryGetValue(r[assetColumn].Trim(), out var t) ? DeviceBySerial(t.Serial, create) : null);

    /// <summary>For something going on now: the device wearing the asset ID.</summary>
    Device? DeviceNow(string asset) => _tagNow.TryGetValue(asset.Trim(), out var t) ? _devices[t.Serial] : null;

    void ReadTags()
    {
        foreach (var r in _rec.Rows("assignments.csv"))
        {
            string a = r["AssetID"].Trim(), s = r["Serial"].Trim(), at = Time(r["TimestampUtc"]);
            _tagNow.TryGetValue(a, out var now);
            if (Is(r["Status"], "Assigned"))
            {
                if (a == "" || s == "") { Say(Severity.Fix, r, a, Topics.Tags, "Tagged with no asset ID or no serial."); if (now != null) End(now, at, "replaced"); continue; }
                DeviceBySerial(s, true);
                if (now != null && Is(now.Serial, s)) { Say(Severity.Note, r, a, "", $"{a} is tagged twice in a row on the same device."); continue; }
                if (now != null) { Say(Severity.Note, r, a, "", $"{a} went on {s} while it was still on {now.Serial}: no Void between them."); End(now, at, "replaced"); }
                _tags.Add(now = new() { Asset = a, Serial = s, Start = at, By = r["Operator"], Note = r["Notes"], Line = r.Line });
                _tagNow[a] = _tagLast[a] = now;
            }
            else if (Is(r["Status"], "Void"))
            {
                if (now == null) { Say(Severity.Note, r, a, "", $"A Void for {a}, but it was not on a device."); continue; }
                if (s != "" && !Is(now.Serial, s)) Say(Severity.Note, r, a, "", $"A Void for {a} names {s}, but it was on {now.Serial}.");
                End(now, at, r["Notes"] is { Length: > 0 } n ? n : "void");
            }
        }
        // One device, two asset IDs: the station shows both. The newest pairing is kept.
        foreach (var g in _tagNow.Values.GroupBy(t => t.Serial, StringComparer.OrdinalIgnoreCase).Where(g => g.Count() > 1).ToList())
        {
            var all = g.OrderBy(t => t.Line).ToList();
            foreach (var t in all.SkipLast(1))
            {
                Say(Severity.Fix, null, t.Asset, Topics.Tags, $"Serial {g.Key} is on more than one asset ID: {string.Join(", ", all.Select(x => x.Asset))}. Kept {all[^1].Asset}, the newest.");
                End(t, all[^1].Start, "import: the serial is on another asset ID");
                _hold[t.Asset] = $"A label with it may be on a device: its serial, {g.Key}, was also on {all[^1].Asset}.";
            }
        }
        foreach (var r in _rec.Rows("device-types.csv"))
            if (r["Type"].Trim() is { Length: > 0 } t && DeviceBySerial(r["Serial"], true) is { } d) d.Type = t;
    }

    void End(Tag t, string at, string reason) { t.End = at; t.Reason = reason; _tagNow.Remove(t.Asset); }

    // ------------------------------------------------------------ hand-outs and loans

    void ReadHandOuts()
    {
        var open = New<Checkout>();
        foreach (var r in _rec.Rows("issues.csv"))
        {
            string a = r["AssetID"].Trim(), at = Time(r["TimestampUtc"]);
            open.TryGetValue(a, out var was);
            if (Is(r["Action"], "Issued"))
            {
                if (was != null)
                {
                    Say(Severity.Note, r, a, "", $"{a} is handed out while it was still out: no check-in between.");
                    (was.End, was.EndBy, was.Reason) = (at, r["Operator"], "handed out again");
                    open.Remove(a);
                }
                var d = DeviceThen(r);
                if (d == null) { Say(Severity.Fix, r, a, Topics.Holders, $"{a} is handed out, but it was never on a device."); continue; }
                var p = PersonOf(r["StudentID"], r["StudentName"]);
                if (p == null) { Say(Severity.Note, r, a, "", $"{a} is handed out with no student ID."); p = Nobody(a, r["StudentName"]); }
                _checkouts.Add(open[a] = new() { Key = Uuid(r), Asset = a, Kind = "assigned", Device = d, Person = p, Start = at, By = r["Operator"], Note = r["Notes"], Row = r });
            }
            else if (Is(r["Action"], "Returned"))
            {
                if (was == null) { Say(Severity.Note, r, a, "", $"{a} is checked in, but it was not handed out."); continue; }
                (was.End, was.EndBy, was.Reason, was.EndNote) = (at, r["Operator"], "returned", r["Notes"]);
                _returnedBy[r] = was;
                open.Remove(a);
            }
        }
        // Why it came back: keyed by the check-in's own time. The last line wins.
        var reasons = New<CsvRow>();
        foreach (var r in _rec.Rows("return-reasons.csv")) reasons[$"{r["AssetID"]}|{r["EntryUtc"]}"] = r;
        foreach (var (row, c) in _returnedBy)
            if (reasons.Remove($"{row["AssetID"]}|{row["TimestampUtc"]}", out var why)) c.ReturnReason = why["Reason"].Trim();
        foreach (var r in reasons.Values.Where(r => r["Reason"].Trim() != "")) Say(Severity.Note, r, r["AssetID"], "", "A return reason with no check-in to go with it.");
    }

    void ReadLoans()
    {
        var open = New<Checkout>();
        var keys = new HashSet<string>(StringComparer.Ordinal);
        foreach (var r in _rec.Rows("loans.csv"))
        {
            string a = r["AssetID"].Trim(), at = Time(r["TimestampUtc"]);
            if (a == "") { Say(Severity.Fix, r, "", "", "A loan with no asset ID."); continue; }
            open.TryGetValue(a, out var was);
            if (Is(r["Event"], "Out"))
            {
                if (was != null)
                {
                    Say(Severity.Note, r, a, "", $"{a} is lent while it was still out: no return between.");
                    (was.End, was.EndBy, was.Reason) = (at, r["Operator"], "lent again");
                    open.Remove(a);
                }
                var d = DeviceThen(r);
                if (d == null) { Say(Severity.Fix, r, a, Topics.Loans, $"{a} is lent, but it was never on a device."); continue; }
                var p = PersonOf(r["StudentID"], r["StudentName"]) ?? Nobody(a, r["StudentName"]);
                var key = r["LoanId"].Trim();
                if (key == "" || !keys.Add(key)) key = Uuid(r);
                _checkouts.Add(open[a] = new() { Key = key, Asset = a, Kind = "loan", Device = d, Person = p, Start = at, By = r["Operator"], Note = r["Notes"], Due = r["DueUtc"], Row = r });
            }
            else if (was == null) Say(Severity.Note, r, a, "", $"{a} has a loan entry, but it was not on loan.");
            else if (Is(r["Event"], "Back")) { (was.End, was.EndBy, was.Reason, was.EndNote) = (at, r["Operator"], "returned", r["Notes"]); open.Remove(a); }
            else if (Is(r["Event"], "Due") && Is(was.Row["LoanId"], r["LoanId"])) was.Due = r["DueUtc"];
        }
    }

    /// <summary>What is out now, put on the device that wears the tag now, and made to fit the database's rules.</summary>
    void SettleCheckouts()
    {
        foreach (var c in _checkouts.Where(c => c.End == null))
        {
            var topic = c.Kind == "loan" ? Topics.Loans : Topics.Holders;
            var now = DeviceNow(c.Asset);
            if (now == null) SayUntagged(c.Row, c.Asset, topic, c.Kind == "loan" ? "is on loan" : "is handed out", c.Device);
            else if (now != c.Device)
            {
                Say(Severity.Note, c.Row, c.Asset, "", $"{c.Asset} was on {c.Device.Serial} when it went out and is on {now.Serial} now. Kept with {now.Serial}, as the station shows it.");
                c.Device = now;
            }
        }
        foreach (var g in _checkouts.Where(c => c.End == null).GroupBy(c => c.Device).Where(g => g.Count() > 1).ToList())
        {
            var all = g.OrderBy(c => c.Start, StringComparer.Ordinal).ToList();
            foreach (var c in all.SkipLast(1))
            {
                Say(Severity.Fix, c.Row, c.Asset, c.Kind == "loan" ? Topics.Loans : Topics.Holders, $"The device {g.Key.Serial} is out twice at once ({string.Join(", ", all.Select(x => $"{x.Asset} {(x.Kind == "loan" ? "on loan" : "handed out")}"))}). Kept the newest.");
                (c.End, c.Reason) = (all[^1].Start, "import: out twice at once");
            }
        }
        // One device each for students, so an extra is marked as one. Staff can have any number.
        foreach (var c in _checkouts) c.One = c.Person.Kind == "student";
        foreach (var g in _checkouts.Where(c => c.End == null && c.One).GroupBy(c => (c.Person, c.Kind)).Where(g => g.Count() > 1).ToList())
        {
            var all = g.OrderBy(c => c.Start, StringComparer.Ordinal).ToList();
            foreach (var c in all.SkipLast(1)) c.One = false;
            Say(Severity.Fix, all[^1].Row, all[^1].Asset, "", $"One student has {all.Count} {(g.Key.Kind == "loan" ? "loaners" : "devices")}: {string.Join(", ", all.Select(c => c.Asset))}. All were brought over.");
        }
    }

    // ------------------------------------------------------------ what each device is like now

    void ReadDeviceState()
    {
        // Spares and check-in flags.
        var flags = New<string>();
        foreach (var r in _rec.Rows("issues.csv"))
        {
            var a = r["AssetID"].Trim();
            if (Is(r["Action"], "Issued")) { _spare.Remove(a); flags.Remove(a); }
            else if (Is(r["Action"], "Returned"))
            {
                _spare.Add(a);
                if (r["Notes"].StartsWith("EXCEPTION:", StringComparison.OrdinalIgnoreCase)) flags[a] = r["Notes"]; else flags.Remove(a);
            }
        }

        // Conditions: the last row for each asset ID, and for each serial.
        var byAsset = New<CsvRow>(); var bySerial = New<CsvRow>();
        foreach (var r in _rec.Rows("device-status.csv"))
        {
            var a = r["AssetID"].Trim();
            if (a != "") { byAsset[a] = r; if (Is(r["Status"], "Spare")) _spare.Add(a); }
            if (DeviceThen(r) is { } d) bySerial[d.Serial] = r;
        }
        static string Out(CsvRow r) => Array.Find(["Broken", "Decommissioned", "NotCollected", "InRepair", "Stolen"], k => Is(k, r["Status"])) ?? "";
        static void Set(Device d, CsvRow r) { d.Condition = Out(r); d.ConditionNote = r["Notes"]; d.ConditionAt = Time(r["TimestampUtc"]); d.ConditionBy = r["Operator"]; }
        var tagOf = _tagNow.Values.ToDictionary(t => t.Serial, t => t.Asset, StringComparer.OrdinalIgnoreCase);
        foreach (var d in _devices.Values)
        {
            var asset = tagOf.GetValueOrDefault(d.Serial);
            bySerial.TryGetValue(d.Serial, out var own);
            if (asset == null) { if (own != null && Out(own) != "") Set(d, own); continue; }
            d.Returned = _spare.Contains(asset);
            d.Flag = flags.GetValueOrDefault(asset);
            if (byAsset.TryGetValue(asset, out var r) && Out(r) != "" && (r["Serial"] == "" || Is(r["Serial"].Trim(), d.Serial))) Set(d, r);
            else if (own != null && Out(own) != "" && !Is(own["AssetID"].Trim(), asset))
                Say(Severity.Note, own, asset, "", $"{d.Serial} was marked {Out(own)} under {own["AssetID"].Trim()}. It is on {asset} now, and in service there, as the station shows it.");
        }

        // Where it belongs. Staging counts until the device is handed out or checked in after it.
        var places = New<CsvRow>(); var staged = New<CsvRow>();
        foreach (var r in _rec.Rows("device-places.csv")) places[r["AssetID"].Trim()] = r;
        foreach (var r in _rec.Rows("device-staging.csv")) if (r["School"].Trim() != "") staged[r["AssetID"].Trim()] = r; else staged.Remove(r["AssetID"].Trim());
        foreach (var asset in _tagNow.Keys)
        {
            var d = DeviceNow(asset)!;
            places.TryGetValue(asset, out var p); staged.TryGetValue(asset, out var s);
            if (p != null) { d.Location = p["Location"]; d.Ou = p["OU"]; }
            var name = s != null && (p == null || string.CompareOrdinal(s["TimestampUtc"], p["TimestampUtc"]) > 0) ? s["School"]
                : new[] { p?["School"], p?["Location"], s?["School"] }.FirstOrDefault(x => !string.IsNullOrWhiteSpace(x)) ?? "";
            d.Building = BuildingOf(name)?.Id;
        }

        // The loaner pool.
        var pool = New<CsvRow>();
        foreach (var r in _rec.Rows("loaner-pool.csv")) if (Is(r["Action"], "Added")) pool[r["AssetID"].Trim()] = r; else if (Is(r["Action"], "Removed")) pool.Remove(r["AssetID"].Trim());
        foreach (var (asset, r) in pool)
        {
            if (DeviceNow(asset) is not { } d) { Say(Severity.Fix, r, asset, Topics.Loaners, $"{asset} is in the loaner pool, but it is not on a device now."); continue; }
            (d.Loaner, d.LoanerNote, d.LoanerBuilding) = (true, r["Notes"], BuildingOf(r["School"])?.Id);
        }
    }

    // ------------------------------------------------------------ history

    List<Event> ReadEvents()
    {
        var events = new List<Event>();
        for (var i = 0; i < LegacyFiles.Specs.Length; i++)
        {
            var spec = LegacyFiles.Specs[i];
            if (spec.Event == null) continue;
            // A scan that isn't one of our devices doesn't become one.
            var create = !spec.Event.StartsWith("maintenance", StringComparison.Ordinal);
            var last = DateTime.UnixEpoch;
            foreach (var r in _rec.Rows(spec.Name))
            {
                last = ParseTime(r[spec.TimeColumn!]) ?? last;   // an unreadable time: it stays after the row before it
                var kind = spec.KindColumn == null ? "" : r[spec.KindColumn].ToLowerInvariant();
                events.Add(new(r, kind == "" ? spec.Event : $"{spec.Event}.{kind}", last, i, DeviceThen(r, create), PersonOf(r["StudentID"], r["StudentName"])));
            }
        }
        return [.. events.OrderBy(e => e.At).ThenBy(e => e.File).ThenBy(e => e.Row.Line)];
    }

    void WriteEvents(List<Event> events)
    {
        using var ins = new Inserter(_cn, "event", "id,at,station,operator,action,device_id,person_id,note,data");
        foreach (var e in events)
            ins.Add(Uuid(e.Row), Time(e.At.ToString("o", CultureInfo.InvariantCulture)), "legacy", e.Row["Operator"], e.Action, e.Device?.Id, e.Person?.Id, e.Row["Notes"], Json(e.Row));
    }

    // ------------------------------------------------------------ writing

    void WriteCore()
    {
        // The rest that name people or buildings, so all of them exist before anything is written.
        foreach (var r in _rec.Rows("carts.csv")) BuildingOf(r["School"]);

        using (var ins = new Inserter(_cn, "building", "id,name,listed,student_ou,solarwinds_site"))
            foreach (var b in _buildings.Values) ins.Add(b.Id, b.Name, b.Listed, Blank(b.Ou), Blank(b.Site));
        using (var ins = new Inserter(_cn, "building_ou", "building_id,grade,ou"))
            foreach (var b in _buildings.Values) foreach (var (g, ou) in b.Grades) ins.Add(b.Id, g, ou);
        using (var ins = new Inserter(_cn, "person", "id,kind,external_id,name,grade,grade_from,homeroom,email,ou,role,building_id,active"))
            foreach (var p in _people.Values)
                ins.Add(p.Id, p.Kind, p.Key, p.Name, Blank(p.Grade), Blank(p.GradeFrom), Blank(p.Homeroom), Blank(p.Email), Blank(p.Ou), Blank(p.Role), p.Building, p.Active);
        using (var ins = new Inserter(_cn, "device", "id,serial,type,building_id,google_location,google_ou,condition,condition_note,condition_at,condition_by,returned,flag_note,is_loaner,loaner_building_id,loaner_note"))
            foreach (var d in _devices.Values)
                ins.Add(d.Id, d.Serial, d.Type, d.Building, Blank(d.Location), Blank(d.Ou), d.Condition, d.ConditionNote, Blank(d.ConditionAt), Blank(d.ConditionBy), d.Returned, d.Flag, d.Loaner, d.LoanerBuilding, Blank(d.LoanerNote));

        var ids = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        using (var ins = new Inserter(_cn, "asset_id", "asset_id,pool_order,hold"))
        {
            foreach (var r in _rec.Rows("asset_ids.csv"))
                if (r[_rec.Config.AssetIdColumn].Trim() is { Length: > 0 } id && ids.Add(id)) ins.Add(id, ids.Count, _hold.GetValueOrDefault(id));
            foreach (var t in _tags) if (ids.Add(t.Asset)) ins.Add(t.Asset, null, _hold.GetValueOrDefault(t.Asset));
        }
        using (var ins = new Inserter(_cn, "tag", "asset_id,device_id,started_at,started_by,note,ended_at,end_reason"))
            foreach (var t in _tags) ins.Add(t.Asset, _devices[t.Serial].Id, t.Start, t.By, t.Note, t.End, t.Reason);
        using (var ins = new Inserter(_cn, "checkout", "key,device_id,person_id,kind,one_per_person,started_at,started_by,note,due_at,ended_at,ended_by,end_reason,end_note,return_reason"))
            foreach (var c in _checkouts)
                ins.Add(c.Key, c.Device.Id, c.Person.Id, c.Kind, c.One, c.Start, c.By, c.Note, Blank(c.Due), c.End, c.EndBy, c.Reason, Blank(c.EndNote), Blank(c.ReturnReason));

        var marks = New<CsvRow>();
        foreach (var r in _rec.Rows("no-device.csv")) if (Is(r["Action"], "Skip")) marks[r["StudentID"].Trim()] = r; else marks.Remove(r["StudentID"].Trim());
        using (var ins = new Inserter(_cn, "no_device", "person_id,reason,at,operator"))
            foreach (var (id, r) in marks) if (id != "") ins.Add(PersonId(id), r["Reason"], Time(r["TimestampUtc"]), r["Operator"]);
    }

    int? PersonId(string id) => _people.TryGetValue(id.Trim(), out var p) ? p.Id : null;

    void WriteMissing()
    {
        using var ins = new Inserter(_cn, "missing", "device_id,person_id,started_at,started_by,note,ended_at,ended_by,end_note");
        var open = New<CsvRow>();
        void Add(Device d, CsvRow m, CsvRow? f) =>
            ins.Add(d.Id, PersonId(m["StudentID"]), Time(m["TimestampUtc"]), m["Operator"], m["Notes"], f == null ? null : Time(f["TimestampUtc"]), f?["Operator"], f?["Notes"]);
        foreach (var r in _rec.Rows("missing.csv"))
        {
            var a = r["AssetID"].Trim();
            if (a == "") continue;
            if (Is(r["Event"], "Missing")) open[a] = r;
            else if (Is(r["Event"], "Found") && open.Remove(a, out var m) && DeviceThen(m) is { } d) Add(d, m, r);
        }
        var used = new HashSet<Device>();
        foreach (var (a, m) in open)
        {
            if (DeviceNow(a) is not { } d || !used.Add(d)) { Say(Severity.Fix, m, a, Topics.Missing, $"{a} is marked missing, but it is not on a device now."); continue; }
            Add(d, m, null);
        }
    }

    void WriteCarts()
    {
        var carts = New<int>();
        using (var ins = new Inserter(_cn, "cart", "id,code,name,building_id,ou,slots"))
            foreach (var r in _rec.Rows("carts.csv"))
                if (r["CartID"].Trim() is { Length: > 0 } id && carts.TryAdd(id, carts.Count + 1))
                    ins.Add(carts[id], id, r["Name"].Trim(), BuildingOf(r["School"])?.Id, Blank(r["OU"].Trim()), int.TryParse(r["Slots"].Trim(), out var n) ? n : 0);

        var inCart = New<CsvRow>();
        foreach (var r in _rec.Rows("cart-log.csv")) if (Is(r["Action"], "In")) inCart[r["AssetID"].Trim()] = r; else inCart.Remove(r["AssetID"].Trim());
        using (var ins = new Inserter(_cn, "cart_slot", "device_id,cart_id,slot,since"))
        {
            var used = New<string>(); var devices = new HashSet<Device>();
            // The newest first, so it keeps a slot two devices claim.
            foreach (var (a, r) in inCart.OrderByDescending(p => p.Value.Line))
            {
                if (a == "") continue;
                if (!carts.TryGetValue(r["CartID"], out var cart)) { Say(Severity.Note, r, a, "", $"{a} was in cart {r["CartID"]}, which was removed."); continue; }
                if (DeviceNow(a) is not { } d || !devices.Add(d)) { Say(Severity.Fix, r, a, Topics.Carts, $"{a} is in cart {r["CartID"]}, but it is not on a device now."); continue; }
                int? slot = int.TryParse("0" + r["Slot"], out var n) && n > 0 ? n : null;
                if (slot != null && !used.TryAdd($"{cart}/{slot}", a))
                {
                    Say(Severity.Fix, r, a, Topics.Carts, $"Cart {r["CartID"]} slot {slot} has two devices: {a} and {used[$"{cart}/{slot}"]}. {a} is in the cart with no slot.");
                    slot = null;
                }
                ins.Add(d.Id, cart, slot, Time(r["TimestampUtc"]));
            }
        }
        using (var ins = new Inserter(_cn, "cart_audit", "cart_code,cart_id,at,operator,present,missing,wrong,loose,unknown"))
            foreach (var r in _rec.Rows("cart-audits.csv"))
                ins.Add(r["CartID"], carts.TryGetValue(r["CartID"].Trim(), out var id) ? id : null, Time(r["TimestampUtc"]), r["Operator"], Num(r["Present"]), Num(r["Missing"]), Num(r["Wrong"]), Num(r["Loose"]), Num(r["Unknown"]));
    }

    static int? Num(string s) => int.TryParse(s.Trim(), out var n) ? n : null;

    void WriteRepairs()
    {
        using var ins = new Inserter(_cn, "repair", "key,device_id,person_id,problem,ticket,loaner_device_id,loaner_back,warranty,opened_at,opened_by,ready_at,closed_at,outcome");
        foreach (var g in _rec.Rows("repairs.csv").Where(r => r["RepairID"].Trim() != "").GroupBy(r => r["RepairID"].Trim(), StringComparer.OrdinalIgnoreCase))
        {
            CsvRow? opened = null, ready = null, closed = null; string ticket = "", loaner = ""; bool back = false, warranty = false;
            foreach (var r in g)
                switch (r["Event"].ToLowerInvariant())
                {
                    case "opened": opened = r; ticket = r["Ticket"]; break;
                    case "ticket": ticket = r["Ticket"]; break;
                    case "loaner": loaner = r["LoanerAssetID"].Trim(); back = false; break;
                    case "loanerback": back = true; break;
                    case "ready": ready = r; break;
                    case "warranty": warranty = true; break;
                    case "closed": closed = r; break;
                }
            if (opened == null || opened["AssetID"].Trim() == "") { Say(Severity.Fix, g.First(), g.First()["AssetID"], "", "A repair with no Opened row. The station doesn't show it."); continue; }
            var a = opened["AssetID"].Trim();
            var d = closed == null ? DeviceNow(a) : DeviceThen(opened);
            if (d == null)
            {
                d = DeviceThen(opened);
                SayUntagged(opened, a, Topics.Repairs, closed == null ? "has an open repair" : "has a closed repair", d);
                if (d == null) continue;
            }
            var ld = loaner == "" ? null : (closed == null && !back ? DeviceNow(loaner) : null) ?? (_tagLast.TryGetValue(loaner, out var lt) ? _devices[lt.Serial] : null);
            if (loaner != "" && ld == null) Say(Severity.Note, opened, loaner, Topics.Repairs, $"The loaner {loaner} on a repair was never on a device.");
            ins.Add(g.Key, d.Id, PersonId(opened["StudentID"]), opened["Problem"], ticket, ld?.Id, back, warranty, Time(opened["TimestampUtc"]), opened["Operator"],
                ready == null ? null : Time(ready["TimestampUtc"]), closed == null ? null : Time(closed["TimestampUtc"]), closed?["Outcome"]);
        }
    }

    void WriteMaintenance()
    {
        static string Key(string when, CsvRow r) => $"{when}|{r["AssetID"]}|{r["Serial"].Trim()}|{r["Type"]}";
        var tickets = New<string>();
        foreach (var r in _rec.Rows("maintenance-tickets.csv")) tickets[Key(r["EntryUtc"], r)] = r["Ticket"];
        using var ins = new Inserter(_cn, "maintenance", "device_id,asset_text,serial_text,type,at,operator,note,ticket");
        foreach (var r in _rec.Rows("maintenance.csv"))
            ins.Add(DeviceThen(r, false)?.Id, r["AssetID"], r["Serial"], r["Type"], Time(r["TimestampUtc"]), r["Operator"], r["Notes"], tickets.GetValueOrDefault(Key(r["TimestampUtc"], r), ""));
    }

    void WriteLists()
    {
        using var list = new Inserter(_cn, "scan_list", "id,kind,name,data");
        using var row = new Inserter(_cn, "scan_list_row", "scan_list_id,device_id,at,operator,data");
        var id = 0;
        foreach (var (folder, kind) in new[] { ("audits", "audit"), ("recycle", "recycle"), ("collections", "collection") })
        {
            const string scans = "-scans";
            var files = _rec.InFolder(folder).ToDictionary(f => { var n = Path.GetFileNameWithoutExtension(f.Name); return kind == "collection" && n.EndsWith(scans, StringComparison.OrdinalIgnoreCase) ? n[..^scans.Length] : n; }, StringComparer.OrdinalIgnoreCase);
            var json = kind == "collection" ? _rec.Collections.ToDictionary(c => Path.GetFileNameWithoutExtension(c.Name), c => c.Json, StringComparer.OrdinalIgnoreCase) : [];
            foreach (var name in files.Keys.Union(json.Keys, StringComparer.OrdinalIgnoreCase).Order(StringComparer.OrdinalIgnoreCase))
            {
                var data = json.GetValueOrDefault(name)?.TrimStart('\uFEFF');
                if (data != null && !IsJson(data)) { Problems.Add(new(Severity.Unknown, $"{folder}/{name}.json", 1, "", "", "This collection day can't be read.")); data = null; }
                list.Add(++id, kind, name, data);
                if (!files.TryGetValue(name, out var f)) continue;
                foreach (var r in f.Rows)
                    row.Add(id, DeviceThen(r, false)?.Id, Time(r[kind == "recycle" ? "TimeUtc" : "ScannedUtc"]), r["Operator"], Json(r));
            }
        }
    }

    static bool IsJson(string s) { try { using var _ = JsonDocument.Parse(s); return true; } catch (JsonException) { return false; } }

    void WriteServices()
    {
        using (var ins = new Inserter(_cn, "sync_log", "target,at,operator,device_id,result,data"))
            foreach (var target in new[] { "google", "jamf", "solarwinds" })
                foreach (var r in _rec.Rows($"{target}-changes.csv"))
                    ins.Add(target, Time(r["TimestampUtc"]), r["Operator"], DeviceThen(r, false)?.Id, r["Result"], Json(r));

        // Still waiting to be sent: kept, but held, so the new version never sends it by itself.
        using (var ev = new Inserter(_cn, "event", "id,at,station,operator,action,device_id,data"))
        using (var ins = new Inserter(_cn, "outbox", "event_id,target,payload,state,last_error"))
            foreach (var (target, column, error) in new[] { ("google", "Result", "Error"), ("solarwinds", "State", "Message") })
            {
                var waiting = New<CsvRow>();
                foreach (var r in _rec.Rows($"{target}-pending.csv")) if (Is(r[column], "pending")) waiting[r["AssetID"].Trim()] = r; else waiting.Remove(r["AssetID"].Trim());
                foreach (var r in waiting.Values)
                {
                    ev.Add(Uuid(r), Time(r["TimestampUtc"]), "legacy", r["Operator"], $"{target}.waiting", DeviceThen(r, false)?.Id, Json(r));
                    ins.Add(Uuid(r), target, Json(r), "held", Blank(r[error]));
                }
            }

        using (var ins = new Inserter(_cn, "google_exception", "at,operator,device_id,data"))
            foreach (var r in _rec.Rows("google-exceptions.csv")) ins.Add(Time(r["TimestampUtc"]), r["Operator"], DeviceBySerial(r["Serial"], false)?.Id, Json(r));
        using (var ins = new Inserter(_cn, "email_log", "type,key,sent_to,at"))
            foreach (var r in _rec.Rows("email-log.csv")) ins.Add(r["Type"], r["Key"], r["To"], Time(r["TimestampUtc"]));

        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        using (var ins = new Inserter(_cn, "signin_day", "serial,email,day"))
            foreach (var r in _rec.Rows("signin-history.csv"))
                foreach (var d in r["Days"].Split(' ', StringSplitOptions.RemoveEmptyEntries))
                    if (int.TryParse(d, out var n) && r["Serial"].Trim() is { Length: > 0 } s && r["Email"].Trim() is { Length: > 0 } e && seen.Add($"{s}|{e}|{n}"))
                        ins.Add(s, e, new DateTime(2020, 1, 1).AddDays(n).ToString("yyyy-MM-dd", CultureInfo.InvariantCulture));   // counted from SignInEpoch (32-SignIns.ps1)
    }

    void WriteImports()
    {
        var undone = New<CsvRow>();
        foreach (var r in _rec.Rows("imports.csv")) if (Is(r["Action"], "Undone")) undone.TryAdd(r["ImportId"], r);
        var keys = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        using (var ins = new Inserter(_cn, "import_batch", "key,at,operator,source,tagged,handed_out,waiting,note,undone_at"))
            foreach (var r in _rec.Rows("imports.csv"))
                if (Is(r["Action"], "Imported") && keys.Add(r["ImportId"]))
                    ins.Add(r["ImportId"], Time(r["TimestampUtc"]), r["Operator"], r["Source"], Num(r["Tagged"]), Num(r["HandedOut"]), Num(r["Waiting"]), r["Notes"], undone.TryGetValue(r["ImportId"], out var u) ? Time(u["TimestampUtc"]) : null);

        var waiting = new Dictionary<string, CsvRow>(StringComparer.OrdinalIgnoreCase);
        foreach (var r in _rec.Rows("old-list.csv"))
        {
            string a = r["AssetID"].Trim(), s = r["Serial"].Trim();
            if ((a == "") == (s == "")) { Say(Severity.Note, r, a, "", "An old-list entry that isn't just an asset ID or just a serial. The station ignores it too."); continue; }
            if (r["Source"].StartsWith("undone:", StringComparison.OrdinalIgnoreCase) || r["Source"].StartsWith("removed:", StringComparison.OrdinalIgnoreCase)) waiting.Remove($"{a}|{s}");
            else waiting.TryAdd($"{a}|{s}", r);
        }
        using (var ins = new Inserter(_cn, "old_list_waiting", "asset_id,serial,student_id,student_name,student_text,source,source_row"))
            foreach (var r in waiting.Values)
                ins.Add(Blank(r["AssetID"].Trim()), Blank(r["Serial"].Trim()), r["StudentID"].Trim(), r["StudentName"].Trim(), r["StudentText"].Trim(), r["Source"], r["Row"]);

        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        using (var ins = new Inserter(_cn, "import_followup", "import_key,source_row,asset_text,serial_text,student_text,kind,needs_hand_out,problem,source"))
            foreach (var r in _rec.Rows("import-followups.csv"))
                if (!undone.ContainsKey(r["ImportId"]) && seen.Add($"{r["AssetID"].Trim()}|{r["Serial"].Trim()}"))
                    ins.Add(r["ImportId"], r["Row"], r["AssetID"].Trim(), r["Serial"].Trim(), r["StudentText"], r["Kind"], Is(r["NeedsHandOut"], "yes"), r["Problem"], r["Source"]);
    }

    void WriteRest()
    {
        using (var ins = new Inserter(_cn, "reviewed_problem", "key")) foreach (var k in _rec.Reviewed.Distinct(StringComparer.Ordinal)) ins.Add(k);
        var settings = New<string>();
        foreach (var r in _rec.Rows("email-settings.csv")) if (r["Setting"].Trim() != "") settings["email." + r["Setting"].Trim()] = r["Value"].Trim();
        foreach (var (k, v) in _rec.Config.Station) settings["station." + k] = v;
        settings["default_device_type"] = _rec.Config.DefaultDeviceType;
        settings["mode"] = "practice";
        using (var ins = new Inserter(_cn, "setting", "key,value")) foreach (var (k, v) in settings) ins.Add(k, v);
    }

    void WriteLegacyRows()
    {
        var wrong = Problems.Where(p => p.Line > 0).GroupBy(p => (p.File, p.Line)).ToDictionary(g => g.Key, g => string.Join(" ", g.Select(p => p.Text)));
        using var ins = new Inserter(_cn, "legacy_row", "file,line,raw,problem");
        foreach (var f in _rec.All)
        {
            if (f.Header.Length > 0 && !f.Rows.Exists(r => r.Line == 1)) ins.Add(f.Name, 0, f.HeaderRaw, wrong.GetValueOrDefault((f.Name, 1)));
            foreach (var r in f.Rows) ins.Add(f.Name, r.Line, r.Raw, wrong.GetValueOrDefault((f.Name, r.Line)));
        }
    }

    // ------------------------------------------------------------ helpers

    /// <summary>The same row gives the same ID every time it is imported.</summary>
    static string Uuid(CsvRow r)
    {
        var h = SHA256.HashData(Encoding.UTF8.GetBytes($"{r.File.Name.ToLowerInvariant()}|{r.Line}|{r.Raw}"));
        h[6] = (byte)((h[6] & 0x0F) | 0x80); h[8] = (byte)((h[8] & 0x3F) | 0x80);
        return new Guid(h.AsSpan(0, 16), true).ToString();
    }

    static readonly JsonWriterOptions JsonOptions = new() { Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping };

    static string Json(CsvRow r)
    {
        using var ms = new MemoryStream();
        using (var w = new Utf8JsonWriter(ms, JsonOptions))
        {
            w.WriteStartObject();
            foreach (var (name, i) in r.File.Columns) if (i < r.Fields.Length && r.Fields[i] != "") w.WriteString(name, r.Fields[i]);
            w.WriteEndObject();
        }
        return Encoding.UTF8.GetString(ms.ToArray());
    }
}
