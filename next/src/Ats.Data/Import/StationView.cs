namespace Ats.Data.Import;

/// <summary>
/// What the station itself shows for these records: a plain port of its own
/// loading code (the function named on each method), one file at a time, in
/// file order. The importer does not use it. It is what the finished database
/// is compared with.
/// </summary>
public sealed class StationView
{
    public sealed record Holder(string StudentId);
    public sealed record Condition(string Status, string Serial);
    public sealed record Loan(string LoanId, string StudentId, string DueUtc);
    public sealed record Cart(string Name, string School, string Ou, int Slots);
    public sealed record Person(string Name, string Grade, string Homeroom, string Email, string Ou);
    public sealed class Repair
    {
        public string AssetId = "", Problem = "", Ticket = "", Loaner = "", State = "In repair", Closed = "";
        public bool LoanerBack, Warranty, Open = true;
    }

    static Dictionary<string, T> New<T>() => new(StringComparer.OrdinalIgnoreCase);
    static bool Is(string a, string b) => a.Equals(b, StringComparison.OrdinalIgnoreCase);

    public List<string> Pool { get; } = [];
    public string NextId { get; private set; } = "";
    public Dictionary<string, string> TagSerial { get; } = New<string>();
    /// <summary>The serial each asset ID was last on, voided or not. Not something the station keeps.</summary>
    public Dictionary<string, string> LastSerial { get; } = New<string>();
    public Dictionary<string, Holder> Issued { get; } = New<Holder>();
    public Dictionary<string, string> Flagged { get; } = New<string>();
    public HashSet<string> Returned { get; } = new(StringComparer.OrdinalIgnoreCase);
    public Dictionary<string, Condition> Conditions { get; } = New<Condition>();
    public Dictionary<string, (string School, string At)> Staged { get; } = New<(string, string)>();
    public Dictionary<string, (string School, string Location, string At)> Places { get; } = New<(string, string, string)>();
    public Dictionary<string, string> LoanerPool { get; } = New<string>();
    public Dictionary<string, Loan> Loans { get; } = New<Loan>();
    public HashSet<string> Missing { get; } = new(StringComparer.OrdinalIgnoreCase);
    public Dictionary<string, Cart> Carts { get; } = New<Cart>();
    public Dictionary<string, (string CartId, int Slot)> CartByAsset { get; } = New<(string, int)>();
    public Dictionary<string, string> TypeBySerial { get; } = New<string>();
    public Dictionary<string, Repair> Repairs { get; } = New<Repair>();
    public Dictionary<string, Person> Students { get; } = New<Person>();
    public Dictionary<string, Person> Staff { get; } = New<Person>();
    public Dictionary<string, string> NoDevice { get; } = New<string>();
    public HashSet<string> OldByAsset { get; } = new(StringComparer.OrdinalIgnoreCase);
    public HashSet<string> OldBySerial { get; } = new(StringComparer.OrdinalIgnoreCase);
    public HashSet<string> GooglePending { get; } = new(StringComparer.OrdinalIgnoreCase);
    public HashSet<string> SolarWindsPending { get; } = new(StringComparer.OrdinalIgnoreCase);
    public HashSet<string> FollowUps { get; } = new(StringComparer.OrdinalIgnoreCase);
    readonly string _defaultType;

    public StationView(LegacyRecords rec)
    {
        _defaultType = rec.Config.DefaultDeviceType;
        ReadTags(rec);
        ReadOldList(rec);
        ReadPool(rec);
        ReadPeople(rec);
        ReadIssues(rec);
        ReadConditions(rec);
        ReadPlaces(rec);
        ReadLoaners(rec);
        ReadCarts(rec);
        ReadRepairs(rec);
        ReadRest(rec);
    }

    // Initialize-Data
    void ReadTags(LegacyRecords rec)
    {
        foreach (var r in rec.Rows("assignments.csv"))
        {
            if (Is(r["Status"], "Assigned")) TagSerial[r["AssetID"]] = LastSerial[r["AssetID"].Trim()] = r["Serial"].Trim();
            else if (Is(r["Status"], "Void")) TagSerial.Remove(r["AssetID"]);
        }
    }

    void ReadPool(LegacyRecords rec)
    {
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var r in rec.Rows("asset_ids.csv"))
            if (r[rec.Config.AssetIdColumn].Trim() is { Length: > 0 } id && seen.Add(id)) Pool.Add(id);
        NextId = Pool.Find(id => !TagSerial.ContainsKey(id) && !OldByAsset.Contains(id)) ?? "";
    }

    // Initialize-OldList
    void ReadOldList(LegacyRecords rec)
    {
        foreach (var r in rec.Rows("old-list.csv"))
        {
            string a = r["AssetID"].Trim(), s = r["Serial"].Trim(), src = r["Source"];
            var gone = src.StartsWith("undone:", StringComparison.OrdinalIgnoreCase) || src.StartsWith("removed:", StringComparison.OrdinalIgnoreCase);
            if (s != "" && a == "") { if (gone) OldBySerial.Remove(s); else OldBySerial.Add(s); }
            else if (a != "" && s == "") { if (gone) OldByAsset.Remove(a); else OldByAsset.Add(a); }
        }
    }

    // Initialize-Students (the list) and Initialize-Staff
    void ReadPeople(LegacyRecords rec)
    {
        foreach (var r in rec.Rows("students.csv"))
            if (r["StudentID"].Trim() is { Length: > 0 } id)
                Students.TryAdd(id, new(r["Name"].Trim(), r["Grade"].Trim(), r["Homeroom"].Trim(), r["Email"].Trim(), r["OU"].Trim()));
        foreach (var r in rec.Rows("staff.csv"))
            if (StaffEmail.Clean(r["Email"]) is { Length: > 0 } e)
                Staff.TryAdd(e, new(r["Name"].Trim(), "", r["Role"].Trim(), e, ""));
        // Get-NoDeviceMarks
        foreach (var r in rec.Rows("no-device.csv"))
        {
            var id = r["StudentID"].Trim();
            if (id == "") continue;
            if (Is(r["Action"], "Skip")) NoDevice[id] = r["Reason"]; else NoDevice.Remove(id);
        }
    }

    // Initialize-Students (the hand-outs)
    void ReadIssues(LegacyRecords rec)
    {
        foreach (var r in rec.Rows("issues.csv"))
        {
            var a = r["AssetID"];
            if (Is(r["Action"], "Issued")) { Issued[a] = new(r["StudentID"]); Flagged.Remove(a); Returned.Remove(a); }
            else if (Is(r["Action"], "Returned"))
            {
                Issued.Remove(a); Returned.Add(a);
                if (r["Notes"].StartsWith("EXCEPTION:", StringComparison.OrdinalIgnoreCase)) Flagged[a] = r["Notes"]; else Flagged.Remove(a);
            }
        }
    }

    // Initialize-Conditions
    void ReadConditions(LegacyRecords rec)
    {
        string[] known = ["Broken", "Decommissioned", "NotCollected", "InRepair", "Stolen"];
        foreach (var r in rec.Rows("device-status.csv"))
        {
            var a = r["AssetID"].Trim();
            if (a == "") continue;
            if (Array.Find(known, k => Is(k, r["Status"])) is { } st) Conditions[a] = new(st, r["Serial"]);
            else { Conditions.Remove(a); if (Is(r["Status"], "Spare")) Returned.Add(a); }
        }
    }

    // Get-DeviceCondition: tied to the serial as well as the asset ID.
    public string ConditionOf(string asset) =>
        Conditions.TryGetValue(asset, out var c) && !(c.Serial != "" && TagSerial.GetValueOrDefault(asset, "") is { Length: > 0 } now && !Is(c.Serial, now)) ? c.Status : "";

    // Initialize-Places, Initialize-Staging
    void ReadPlaces(LegacyRecords rec)
    {
        foreach (var r in rec.Rows("device-places.csv")) Places[r["AssetID"]] = (r["School"], r["Location"], r["TimestampUtc"]);
        foreach (var r in rec.Rows("device-staging.csv"))
        {
            var a = r["AssetID"].Trim();
            if (a == "") continue;
            if (r["School"].Trim() is { Length: > 0 } s) Staged[a] = (s, r["TimestampUtc"]); else Staged.Remove(a);
        }
    }

    // Get-DeviceSchool
    public string SchoolOf(string asset)
    {
        var placed = Places.TryGetValue(asset, out var p);
        var staged = Staged.TryGetValue(asset, out var s);
        if (staged && (!placed || string.CompareOrdinal(s.At, p.At) > 0)) return s.School;
        if (placed && p.School.Trim() != "") return p.School.Trim();
        if (placed && p.Location.Trim() != "") return p.Location.Trim();
        return staged ? s.School : "";
    }

    // Initialize-Loaners, Initialize-Missing
    void ReadLoaners(LegacyRecords rec)
    {
        foreach (var r in rec.Rows("loaner-pool.csv"))
        {
            var a = r["AssetID"].Trim();
            if (a == "") continue;
            if (Is(r["Action"], "Added")) LoanerPool[a] = r["School"].Trim(); else if (Is(r["Action"], "Removed")) LoanerPool.Remove(a);
        }
        foreach (var r in rec.Rows("loans.csv"))
        {
            var a = r["AssetID"].Trim();
            if (a == "") continue;
            if (Is(r["Event"], "Out")) Loans[a] = new(r["LoanId"], r["StudentID"], r["DueUtc"]);
            else if (Is(r["Event"], "Back")) Loans.Remove(a);
            else if (Is(r["Event"], "Due") && Loans.TryGetValue(a, out var l) && Is(l.LoanId, r["LoanId"])) Loans[a] = l with { DueUtc = r["DueUtc"] };
        }
        foreach (var r in rec.Rows("missing.csv"))
        {
            var a = r["AssetID"].Trim();
            if (a == "") continue;
            if (Is(r["Event"], "Missing")) Missing.Add(a); else if (Is(r["Event"], "Found")) Missing.Remove(a);
        }
    }

    // Initialize-Carts
    void ReadCarts(LegacyRecords rec)
    {
        foreach (var r in rec.Rows("carts.csv"))
            if (r["CartID"].Trim() is { Length: > 0 } id)
                Carts.TryAdd(id, new(r["Name"].Trim(), r["School"].Trim(), r["OU"].Trim(), int.TryParse(r["Slots"].Trim(), out var n) ? n : 0));
        foreach (var r in rec.Rows("cart-log.csv"))
        {
            var a = r["AssetID"].Trim();
            if (a == "") continue;
            if (Is(r["Action"], "In")) CartByAsset[a] = (r["CartID"], int.TryParse("0" + r["Slot"], out var n) ? n : 0); else CartByAsset.Remove(a);
        }
    }

    // Get-Repairs
    void ReadRepairs(LegacyRecords rec)
    {
        foreach (var r in rec.Rows("repairs.csv"))
        {
            var id = r["RepairID"].Trim();
            if (id == "") continue;
            if (!Repairs.TryGetValue(id, out var x)) Repairs[id] = x = new();
            switch (r["Event"].ToLowerInvariant())
            {
                case "opened": x.AssetId = r["AssetID"]; x.Problem = r["Problem"]; x.Ticket = r["Ticket"]; break;
                case "loaner": x.Loaner = r["LoanerAssetID"]; x.LoanerBack = false; break;
                case "loanerback": x.LoanerBack = true; break;
                case "ticket": x.Ticket = r["Ticket"]; break;
                case "ready": x.State = "Ready"; break;
                case "warranty": x.Warranty = true; break;
                case "closed": x.Open = false; x.State = r["Outcome"]; x.Closed = r["TimestampUtc"]; break;
            }
        }
        foreach (var id in Repairs.Where(p => p.Value.AssetId == "").Select(p => p.Key).ToList()) Repairs.Remove(id);
    }

    void ReadRest(LegacyRecords rec)
    {
        // Initialize-DeviceTypes
        foreach (var r in rec.Rows("device-types.csv"))
            if (r["Serial"].Trim() is { Length: > 0 } s && r["Type"].Trim() is { Length: > 0 } t) TypeBySerial[s] = t;
        // Get-GooglePending, Get-SolarWindsPending
        foreach (var r in rec.Rows("google-pending.csv"))
            if (Is(r["Result"], "pending")) GooglePending.Add(r["AssetID"]); else GooglePending.Remove(r["AssetID"]);
        foreach (var r in rec.Rows("solarwinds-pending.csv"))
        {
            var a = r["AssetID"].Trim();
            if (a == "") continue;
            if (Is(r["State"], "pending")) SolarWindsPending.Add(a); else SolarWindsPending.Remove(a);
        }
        // Initialize-ImportFollowUps
        var undone = rec.Rows("imports.csv").Where(r => Is(r["Action"], "Undone")).Select(r => r["ImportId"]).ToHashSet(StringComparer.OrdinalIgnoreCase);
        foreach (var r in rec.Rows("import-followups.csv"))
            if (!undone.Contains(r["ImportId"])) FollowUps.Add($"{r["AssetID"].Trim()}|{r["Serial"].Trim()}");
    }

    // Get-DeviceType
    public string TypeOf(string asset) => TypeBySerial.GetValueOrDefault(TagSerial.GetValueOrDefault(asset, "").Trim(), _defaultType);
}
