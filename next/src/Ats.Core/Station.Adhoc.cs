using System.Globalization;
using System.Text.Json;
using Ats.Data;

namespace Ats.Core;

/// <summary>One Chromebook as Google has it, for the saved copy. No user fields, no notes. LastSync: UTC ISO. UpdateUntil: a date.</summary>
public sealed record GoogleRow(string GoogleId, string Serial, string Asset, string Location, string Model, string Os, string Status, string OrgUnit, string LastSync, string UpdateUntil);

/// <summary>One SolarWinds asset, for the saved copy. ServiceDate: yyyy-MM-dd when it could be read as a date.</summary>
public sealed record SolarWindsRow(string Id, string Serial, string Asset, string Name, string Type, string Status, string Site, string ServiceDate);

/// <summary>A column an ad hoc report can have. Kind: text, mono, number, time (UTC ISO) or date (yyyy-MM-dd).</summary>
public sealed record AdhocField(string Key, string Source, string Text, string Kind);

/// <summary>Op: is, isnt, has, hasnt, empty, filled, before, after, older (more than Value days ago), newer (within Value days).</summary>
public sealed record AdhocFilter(string Field, string Op, string Value);

/// <summary>From: the source each row is (ats, jamf, google, solarwinds). The others are matched to it by serial (SolarWinds: else by asset ID).</summary>
public sealed record AdhocSpec(string From, List<string> Columns, List<AdhocFilter> Filters);

public sealed record SavedReport(long Id, string Name, AdhocSpec Spec, string SavedAt);

/// <summary>Ad hoc reports: ATS's devices beside the saved copies of Jamf, Google and SolarWinds. They change nothing.</summary>
public sealed partial class Station
{
    public static readonly (string Key, string Text)[] AdhocSources = [("ats", "ATS"), ("jamf", "Jamf"), ("google", "Google"), ("solarwinds", "SolarWinds")];
    public static readonly string[] AdhocOps = ["is", "isnt", "has", "hasnt", "empty", "filled", "before", "after", "older", "newer"];

    /// <summary>What one row has from each source; null where that source has no such device.</summary>
    sealed record Joined(Device? Ats, JamfRow? Jamf, GoogleRow? Google, SolarWindsRow? Sw, AtsMore? More);
    sealed record AtsMore(PersonRow? Person, Repair? Repair, int RepairsThisYear, string Touch, string Audit);

    static string YesNo(bool b) => b ? "Yes" : "No";

    static readonly (AdhocField Field, Func<Joined, string> Get)[] Fields =
    [
        (new("ats.in", "ats", "In ATS", "text"), j => YesNo(j.Ats != null)),
        (new("ats.asset", "ats", "Asset ID", "mono"), j => j.Ats?.Asset ?? ""),
        (new("ats.serial", "ats", "Serial", "mono"), j => j.Ats?.Serial ?? ""),
        (new("ats.type", "ats", "Type", "text"), j => j.Ats?.Type ?? ""),
        (new("ats.status", "ats", "Status", "text"), j => j.Ats?.Status ?? ""),
        (new("ats.school", "ats", "School", "text"), j => j.Ats?.Building ?? ""),
        (new("ats.cart", "ats", "Cart", "text"), j => j.Ats?.Cart ?? ""),
        (new("ats.holder", "ats", "Who has it", "text"), j => j.Ats?.Holder?.Name ?? ""),
        (new("ats.holderId", "ats", "Their ID", "mono"), j => j.Ats?.Holder?.PersonKey ?? ""),
        (new("ats.grade", "ats", "Grade", "text"), j => j.More?.Person is { } p ? (p.Staff ? "Staff" : p.Grade) : ""),
        (new("ats.homeroom", "ats", "Homeroom", "text"), j => j.More?.Person?.Homeroom ?? ""),
        (new("ats.since", "ats", "Had it since", "time"), j => j.Ats?.Holder?.Since ?? ""),
        (new("ats.loaner", "ats", "Loaner", "text"), j => j.Ats == null ? "" : YesNo(j.Ats.Loaner)),
        (new("ats.due", "ats", "Loan due", "time"), j => j.Ats?.Holder is { Loan: true } h ? h.Due ?? "" : ""),
        (new("ats.missing", "ats", "Missing since", "time"), j => j.Ats?.MissingSince ?? ""),
        (new("ats.flag", "ats", "Exception", "text"), j => j.Ats?.Flag ?? ""),
        (new("ats.repair", "ats", "Open repair", "text"), j => j.More?.Repair?.Problem ?? ""),
        (new("ats.repairOpened", "ats", "Repair opened", "time"), j => j.More?.Repair?.Opened ?? ""),
        (new("ats.repairs", "ats", "Repairs this school year", "number"), j => j.Ats == null ? "" : $"{j.More!.RepairsThisYear}"),
        (new("ats.tagged", "ats", "Tagged", "time"), j => j.Ats?.TaggedAt ?? ""),
        (new("ats.touched", "ats", "Last recorded", "time"), j => j.More?.Touch ?? ""),
        (new("ats.audited", "ats", "Last audited", "time"), j => j.More?.Audit ?? ""),
        (new("jamf.in", "jamf", "In Jamf", "text"), j => YesNo(j.Jamf != null)),
        (new("jamf.serial", "jamf", "Jamf serial", "mono"), j => j.Jamf?.Serial ?? ""),
        (new("jamf.kind", "jamf", "Jamf kind", "text"), j => j.Jamf == null ? "" : JamfType(j.Jamf.Kind)),
        (new("jamf.name", "jamf", "Jamf name", "text"), j => j.Jamf?.Name ?? ""),
        (new("jamf.asset", "jamf", "Jamf asset tag", "mono"), j => j.Jamf?.Asset ?? ""),
        (new("jamf.model", "jamf", "Jamf model", "text"), j => j.Jamf?.Model ?? ""),
        (new("jamf.os", "jamf", "Jamf OS", "text"), j => j.Jamf?.Os ?? ""),
        (new("jamf.managed", "jamf", "Managed", "text"), j => j.Jamf == null ? "" : YesNo(j.Jamf.Managed)),
        (new("jamf.supervised", "jamf", "Supervised", "text"), j => j.Jamf == null ? "" : YesNo(j.Jamf.Supervised)),
        (new("jamf.lastSeen", "jamf", "Jamf last seen", "time"), j => j.Jamf?.LastSeen ?? ""),
        (new("jamf.building", "jamf", "Jamf building", "text"), j => j.Jamf?.Building ?? ""),
        (new("jamf.room", "jamf", "Jamf room", "text"), j => j.Jamf?.Room ?? ""),
        (new("jamf.po", "jamf", "Jamf PO", "text"), j => j.Jamf?.Po ?? ""),
        (new("google.in", "google", "In Google", "text"), j => YesNo(j.Google != null)),
        (new("google.serial", "google", "Google serial", "mono"), j => j.Google?.Serial ?? ""),
        (new("google.asset", "google", "Google asset ID", "mono"), j => j.Google?.Asset ?? ""),
        (new("google.location", "google", "Google location", "text"), j => j.Google?.Location ?? ""),
        (new("google.model", "google", "Google model", "text"), j => j.Google?.Model ?? ""),
        (new("google.os", "google", "ChromeOS version", "text"), j => j.Google?.Os ?? ""),
        (new("google.status", "google", "Google status", "text"), j => j.Google?.Status ?? ""),
        (new("google.orgUnit", "google", "Org unit", "text"), j => j.Google?.OrgUnit ?? ""),
        (new("google.lastSync", "google", "Google last sync", "time"), j => j.Google?.LastSync ?? ""),
        (new("google.updateUntil", "google", "Updates until", "date"), j => j.Google?.UpdateUntil ?? ""),
        (new("sw.in", "solarwinds", "In SolarWinds", "text"), j => YesNo(j.Sw != null)),
        (new("sw.serial", "solarwinds", "SolarWinds serial", "mono"), j => j.Sw?.Serial ?? ""),
        (new("sw.asset", "solarwinds", "SolarWinds asset ID", "mono"), j => j.Sw?.Asset ?? ""),
        (new("sw.name", "solarwinds", "SolarWinds name", "text"), j => j.Sw?.Name ?? ""),
        (new("sw.type", "solarwinds", "SolarWinds type", "text"), j => j.Sw?.Type ?? ""),
        (new("sw.status", "solarwinds", "SolarWinds status", "text"), j => j.Sw?.Status ?? ""),
        (new("sw.site", "solarwinds", "SolarWinds site", "text"), j => j.Sw?.Site ?? ""),
        (new("sw.serviceDate", "solarwinds", "Service Date", "date"), j => j.Sw?.ServiceDate ?? ""),
    ];

    public static IEnumerable<AdhocField> AdhocFields => Fields.Select(f => f.Field);

    // ------------------------------------------------------------ the saved copies

    /// <summary>Replaces the saved copy with what Google has now. Not a change to the records.</summary>
    public string SaveGoogleCopy(IReadOnlyList<GoogleRow> rows)
    {
        var at = SendStamp();
        using var tx = _cn.BeginTransaction();
        _cn.Run("DELETE FROM google_device");
        foreach (var r in rows.Where(r => r.Serial.Trim() != "").DistinctBy(r => r.Serial.Trim().ToUpperInvariant()))
            _cn.Run("INSERT INTO google_device(serial, google_id, asset_id, location, model, os, status, org_unit, last_sync, update_until, refreshed_at) VALUES(?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)",
                r.Serial.Trim(), r.GoogleId, r.Asset.Trim(), r.Location.Trim(), r.Model, r.Os, r.Status, r.OrgUnit, r.LastSync, r.UpdateUntil, at);
        tx.Commit();
        return $"Read {rows.Count:N0} Chromebook{(rows.Count == 1 ? "" : "s")} from Google.";
    }

    /// <summary>Replaces the saved copy with what SolarWinds has now. Not a change to the records.</summary>
    public string SaveSolarWindsCopy(IReadOnlyList<SolarWindsRow> rows)
    {
        var at = SendStamp();
        using var tx = _cn.BeginTransaction();
        _cn.Run("DELETE FROM solarwinds_asset");
        foreach (var r in rows.Where(r => r.Id != "").DistinctBy(r => r.Id))
            _cn.Run("INSERT INTO solarwinds_asset(sw_id, serial, asset_id, name, type, status, site, service_date, refreshed_at) VALUES(?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9)",
                r.Id, r.Serial.Trim(), r.Asset.Trim(), r.Name, r.Type, r.Status, r.Site, r.ServiceDate, at);
        tx.Commit();
        return $"Read {rows.Count:N0} asset{(rows.Count == 1 ? "" : "s")} from SolarWinds.";
    }

    /// <summary>When each saved copy was read ("" never).</summary>
    public Dictionary<string, string> CopiesAt() => new()
    {
        ["jamf"] = Convert.ToString(_cn.Scalar("SELECT MAX(refreshed_at) FROM jamf_device"), CultureInfo.InvariantCulture) ?? "",
        ["google"] = Convert.ToString(_cn.Scalar("SELECT MAX(refreshed_at) FROM google_device"), CultureInfo.InvariantCulture) ?? "",
        ["solarwinds"] = Convert.ToString(_cn.Scalar("SELECT MAX(refreshed_at) FROM solarwinds_asset"), CultureInfo.InvariantCulture) ?? "",
    };

    List<JamfRow> JamfCopy() => [.. _cn.Rows("SELECT kind, jamf_id, serial, name, asset_tag, model, os, managed, supervised, last_seen, building, room, po FROM jamf_device ORDER BY serial")
        .Select(r => new JamfRow(r[0], r[1], r[2], r[3], r[4], r[5], r[6], r[7] == "1", r[8] == "1", r[9], r[10], r[11], r[12]))];
    List<GoogleRow> GoogleCopy() => [.. _cn.Rows("SELECT google_id, serial, asset_id, location, model, os, status, org_unit, last_sync, update_until FROM google_device ORDER BY serial")
        .Select(r => new GoogleRow(r[0], r[1], r[2], r[3], r[4], r[5], r[6], r[7], r[8], r[9]))];
    List<SolarWindsRow> SolarWindsCopy() => [.. _cn.Rows("SELECT sw_id, serial, asset_id, name, type, status, site, service_date FROM solarwinds_asset ORDER BY serial, asset_id")
        .Select(r => new SolarWindsRow(r[0], r[1], r[2], r[3], r[4], r[5], r[6], r[7]))];

    // ------------------------------------------------------------ running one

    /// <summary>The spec checked: a known source, known columns, known filters. Throws RefusedException.</summary>
    public static AdhocSpec CheckSpec(AdhocSpec? s)
    {
        if (s == null || !AdhocSources.Any(x => x.Key == s.From)) throw new RefusedException("Pick what the report starts from.");
        var known = Fields.Select(f => f.Field.Key).ToHashSet();
        var columns = (s.Columns ?? []).Where(known.Contains).Distinct().ToList();
        if (columns.Count == 0) throw new RefusedException("Pick at least one column.");
        var filters = (s.Filters ?? []).Where(f => f != null && known.Contains(f.Field) && AdhocOps.Contains(f.Op)).Select(f => f with { Value = (f.Value ?? "").Trim() }).ToList();
        return new(s.From, columns, filters);
    }

    /// <summary>
    /// The rows of the starting source, each matched by serial to the others (SolarWinds by asset ID when the serial isn't
    /// there), filtered, with the columns asked for. Only this school's ATS devices unless everywhere; a row ATS doesn't
    /// have is kept (it has no school here).
    /// </summary>
    public ReportTable Adhoc(AdhocSpec spec, bool everywhere = false, string title = "Ad hoc report")
    {
        spec = CheckSpec(spec);
        var used = spec.Columns.Concat(spec.Filters.Select(f => f.Field)).Select(k => k[..k.IndexOf('.')]).Append(spec.From switch { "solarwinds" => "sw", var x => x }).ToHashSet();
        static string U(string s) => s.Trim().ToUpperInvariant();
        bool In(string school) => everywhere || !Other(school);

        var devices = TaggedDevices();
        var bySerial = devices.Where(d => d.Serial != "").GroupBy(d => U(d.Serial)).ToDictionary(g => g.Key, g => g.First());
        var jamf = used.Contains("jamf") ? JamfCopy() : [];
        var jamfBy = jamf.GroupBy(r => U(r.Serial)).ToDictionary(g => g.Key, g => g.First());
        var google = used.Contains("google") ? GoogleCopy() : [];
        var googleBy = google.GroupBy(r => U(r.Serial)).ToDictionary(g => g.Key, g => g.First());
        var sw = used.Contains("sw") ? SolarWindsCopy() : [];
        var swBySerial = sw.Where(r => r.Serial != "").GroupBy(r => U(r.Serial)).ToDictionary(g => g.Key, g => g.First());
        var swByAsset = sw.Where(r => r.Asset != "").GroupBy(r => U(r.Asset)).ToDictionary(g => g.Key, g => g.First());

        // ATS's own extras, only when a column needs them.
        var needMore = spec.Columns.Concat(spec.Filters.Select(f => f.Field)).Any(k => k is "ats.grade" or "ats.homeroom" or "ats.repair" or "ats.repairOpened" or "ats.repairs" or "ats.touched" or "ats.audited");
        var people = needMore ? PeopleRows().ToDictionary(p => p.Id) : [];
        var touches = needMore ? LastTouches() : [];
        var repairs = needMore ? ReadRepairs("WHERE r.closed_at IS NULL").GroupBy(r => r.DeviceId).ToDictionary(g => g.Key, g => g.First()) : [];
        var yearCounts = needMore ? _cn.Rows("SELECT device_id, count(*) FROM repair WHERE opened_at >= ?1 GROUP BY device_id", Utc(SchoolYearStart())).ToDictionary(r => long.Parse(r[0], CultureInfo.InvariantCulture), r => int.Parse(r[1], CultureInfo.InvariantCulture)) : [];
        AtsMore? More(Device? d) => d == null ? null : new(d.Holder == null ? null : people.GetValueOrDefault(d.Holder.PersonId), repairs.GetValueOrDefault(d.Id), yearCounts.GetValueOrDefault(d.Id), touches.GetValueOrDefault(d.Id).Touch ?? "", touches.GetValueOrDefault(d.Id).Audit ?? "");

        Joined Join(string serial, string asset, Device? d = null, JamfRow? j = null, GoogleRow? g = null, SolarWindsRow? s = null)
        {
            var k = U(serial);
            d ??= k == "" ? null : bySerial.GetValueOrDefault(k);
            j ??= k == "" ? null : jamfBy.GetValueOrDefault(k);
            g ??= k == "" ? null : googleBy.GetValueOrDefault(k);
            s ??= (k == "" ? null : swBySerial.GetValueOrDefault(k)) ?? (U(d?.Asset ?? asset) is { Length: > 0 } a ? swByAsset.GetValueOrDefault(a) : null);
            return new(d, j, g, s, More(d));
        }

        var rows = spec.From switch
        {
            "ats" => devices.Where(d => In(d.Building)).OrderBy(d => d.Asset, StringComparer.OrdinalIgnoreCase).Select(d => Join(d.Serial, d.Asset, d: d)),
            "jamf" => jamf.Select(r => Join(r.Serial, r.Asset, j: r)),
            "google" => google.Select(r => Join(r.Serial, r.Asset, g: r)),
            _ => sw.Select(r => Join(r.Serial, r.Asset, s: r)),
        };
        var get = Fields.ToDictionary(f => f.Field.Key);
        var filters = spec.Filters.Select(f => (f, get[f.Field])).ToList();
        var columns = spec.Columns.Select(k => get[k]).ToList();
        var outRows = new List<string[]>(); var keys = new List<string>();
        foreach (var j in rows)
        {
            if (spec.From != "ats" && j.Ats != null && !In(j.Ats.Building)) continue;
            if (!filters.All(x => Keeps(x.Item2.Field, x.Item2.Get(j), x.f))) continue;
            outRows.Add([.. columns.Select(c => c.Get(j))]);
            keys.Add(j.Ats == null ? "" : $"d{j.Ats.Id}");
        }

        var totals = new List<(string, string)> { ("Rows", outRows.Count.ToString("N0", CultureInfo.InvariantCulture)) };
        var at = CopiesAt();
        foreach (var (key, text) in AdhocSources.Skip(1).Where(s => used.Contains(s.Key == "solarwinds" ? "sw" : s.Key)))
            totals.Add(($"{text} copy read", at[key] == "" ? "never: refresh it" : Words.LocalTime(at[key])));
        var here = everywhere ? "" : Here;
        return new(here == "" ? title : $"{title}, {here}", totals, [.. columns.Select(c => new ReportColumn(c.Field.Text, c.Field.Kind))], outRows, keys);
    }

    /// <summary>Whether a value passes a filter. Numbers and dates compare as such; text ignores case.</summary>
    bool Keeps(AdhocField field, string value, AdhocFilter f)
    {
        var v = f.Value;
        static bool Num(string s, out double n) => double.TryParse(s, NumberStyles.Float, CultureInfo.InvariantCulture, out n);
        DateTimeOffset? When(string s) => s == "" ? null : DateTimeOffset.TryParse(s, CultureInfo.InvariantCulture, field.Kind == "time" ? DateTimeStyles.AssumeUniversal : DateTimeStyles.AssumeLocal, out var t) ? t : null;
        int? Compare()
        {
            if (value == "" || v == "") return null;
            if (Num(value, out var a) && Num(v, out var b)) return a.CompareTo(b);
            if (field.Kind is "time" or "date" && When(value) is { } x && When(v) is { } y) return x.CompareTo(y);
            return string.Compare(value, v, StringComparison.OrdinalIgnoreCase);
        }
        double? DaysOld() => When(value) is { } t ? (Now - t).TotalDays : null;
        return f.Op switch
        {
            "is" => value.Equals(v, StringComparison.OrdinalIgnoreCase),
            "isnt" => !value.Equals(v, StringComparison.OrdinalIgnoreCase),
            "has" => value.Contains(v, StringComparison.OrdinalIgnoreCase),
            "hasnt" => !value.Contains(v, StringComparison.OrdinalIgnoreCase),
            "empty" => value == "",
            "filled" => value != "",
            "before" => Compare() < 0,
            "after" => Compare() > 0,
            "older" => Num(v, out var days) && DaysOld() > days,
            "newer" => Num(v, out var days2) && DaysOld() is { } d2 && d2 <= days2,
            _ => true,
        };
    }

    // ------------------------------------------------------------ saved ones

    static readonly JsonSerializerOptions SpecJson = new(JsonSerializerDefaults.Web);

    public List<SavedReport> SavedReports() => [.. _cn.Rows("SELECT id, name, spec, saved_at FROM saved_report ORDER BY name COLLATE NOCASE")
        .Select(r => new SavedReport(long.Parse(r[0], CultureInfo.InvariantCulture), r[1], JsonSerializer.Deserialize<AdhocSpec>(r[2], SpecJson)!, r[3]))];

    /// <summary>Kept under its name; one with the same name is replaced. Not a change to the records.</summary>
    public SavedReport SaveReport(string name, AdhocSpec spec)
    {
        name = (name ?? "").Trim();
        if (name == "") throw new RefusedException("Give the report a name.");
        if (name.Length > 80) throw new RefusedException("That name is too long.");
        spec = CheckSpec(spec);
        _cn.Run("INSERT INTO saved_report(name, spec, saved_at) VALUES(?1, ?2, ?3) ON CONFLICT(name) DO UPDATE SET spec = excluded.spec, saved_at = excluded.saved_at", name, JsonSerializer.Serialize(spec, SpecJson), SendStamp());
        return SavedReports().First(r => r.Name.Equals(name, StringComparison.OrdinalIgnoreCase));
    }

    public void DeleteSavedReport(long id) => _cn.Run("DELETE FROM saved_report WHERE id = ?1", id);
}
