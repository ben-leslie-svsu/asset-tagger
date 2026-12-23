using System.Globalization;
using Ats.Data;

namespace Ats.Core;

/// <summary>A report to pick. Asks: what it can be narrowed by (dates, grade).</summary>
public sealed record ReportInfo(string Key, string Group, string Title, string About, string Asks = "");

/// <summary>Kind: text, mono (an ID), number, or time (UTC, shown on this PC's clock).</summary>
public sealed record ReportColumn(string Text, string Kind = "text");

/// <summary>Keys: what each row is about ("d12", "p5"), to open it, or "".</summary>
public sealed record ReportTable(string Title, IReadOnlyList<(string Text, string Value)> Totals, IReadOnlyList<ReportColumn> Columns, IReadOnlyList<string[]> Rows, IReadOnlyList<string> Keys);

/// <summary>Lists of what is and what was (23-Reports.ps1, 36-ReportsHub.ps1, 41-DailyActivity.ps1). They change nothing.</summary>
public sealed partial class Station
{
    public static readonly ReportInfo[] ReportList =
    [
        new("activity", "Work done", "Daily activity", "Every hand-out, check-in, loan, status change and maintenance in these dates.", "dates"),
        new("reasons", "Work done", "Why devices came back", "Check-ins in these dates, counted by reason.", "dates"),
        new("maintenance", "Work done", "Maintenance and touches", "What was done to devices in these dates.", "dates"),
        new("nodevice", "People", "Students without a device", "Everyone on the student list with no device, and the last one they had. Marked as not needing one: not listed.", "grade"),
        new("grades", "People", "Devices by grade", "How many students in each grade have a device."),
        new("students", "People", "Student list with devices", "Every student and what they have now.", "grade"),
        new("leavers", "People", "Devices with people who have left", "Still checked out to somebody no longer on the student or staff list."),
        new("assignments", "Devices", "Every tagged device", "Each one with its status and who has it."),
        new("inventory", "Devices", "Inventory by school", "How many devices are in each state at each school."),
        new("attention", "Devices", "Needs attention", "Exceptions, missing and not returned devices, overdue loaners, labels to print, and what the old list left open."),
        new("repeat", "Devices", "Repeat repairs", "Devices and students with repairs or damage again and again this school year."),
        new("carts", "Devices", "Devices in carts", "Every cart, slot by slot."),
        new("schedule", "Audits", "Audits due", "When each cart was last counted, and how much of each school has been seen lately. How often is in Settings."),
        new("unseen", "Audits", "Suspected missing", "Devices nothing has been recorded for in a long while: no hand-out, no audit, nothing. How long is in Settings."),
        new("compare", "Audits", "Compare two audits", "Two audits of the same place: what wasn't found the second time, what is new, and what changed.", "audits"),
        new("assetsystem", "Exports", "For the asset system", "Serial and asset number of each device tagged here. The ones an old list brought in are left out: the asset system has those."),
    ];

    /// <summary>The grades there are, as PeopleRows says them, in order.</summary>
    public List<string> Grades(bool here = false) => here
        ? [.. PeopleRows().Where(p => !AtOther(p) && !p.Staff && p.Active && p.Grade != "").Select(p => p.Grade).Distinct().OrderBy(g => int.TryParse(g, out var n) ? n : -1).ThenBy(g => g)]
        // Every school: no need to build each person's row, only the grades.
        : [.. _cn.Rows("SELECT DISTINCT p.grade FROM person p WHERE p.active = 1 AND p.kind <> 'staff' AND coalesce(p.grade, '') <> '' AND (p.kind <> 'unknown' OR EXISTS (SELECT 1 FROM checkout c WHERE c.person_id = p.id AND c.ended_at IS NULL))")
            .Select(r => int.TryParse(r[0], NumberStyles.None, CultureInfo.InvariantCulture, out var g) ? g.ToString(CultureInfo.InvariantCulture) : r[0])
            .Distinct().OrderBy(g => int.TryParse(g, out var n) ? n : -1).ThenBy(g => g)];

    /// <param name="from">The first day, on this PC's calendar.</param>
    /// <param name="to">The last day, included.</param>
    /// <param name="everywhere">Every school, not only the one being worked at.</param>
    /// <param name="before">For comparing audits: the first one, and the one after it.</param>
    public ReportTable Report(string key, DateOnly from, DateOnly to, string grade = "", long before = 0, long after = 0, bool everywhere = false)
    {
        var info = ReportList.FirstOrDefault(r => r.Key == key) ?? throw new RefusedException("There is no such report.");
        if (to < from) (from, to) = (to, from);
        string lo = Utc(from.ToDateTime(TimeOnly.MinValue, DateTimeKind.Local)), hi = Utc(to.AddDays(1).ToDateTime(TimeOnly.MinValue, DateTimeKind.Local));
        var rows = new List<string[]>(); var keys = new List<string>(); var totals = new List<(string, string)>();
        // This school's, and what has none; or everything.
        var here = everywhere ? "" : Here;
        bool In(string school) => everywhere || !Other(school);
        List<Device> Tagged() => [.. TaggedDevices().Where(d => In(d.Building))]; List<PersonRow> People() => [.. PeopleRows().Where(p => In(p.Building))]; List<Cart> CartsIn() => [.. Carts().Where(c => In(c.Building))];
        void Row(string key, params string[] cells) { keys.Add(key); rows.Add(cells); }
        void Total(string text, int n) => totals.Add((text, n.ToString("N0", CultureInfo.InvariantCulture)));
        ReportTable Done(params ReportColumn[] columns) => new(here == "" || key == "compare" ? info.Title : $"{info.Title}, {here}", totals, columns, rows, keys);
        ReportColumn asset = new("Asset ID", "mono"), serial = new("Serial", "mono"), school = new("School"), id = new("ID", "mono");
        static string Mono(string? s) => s ?? "";

        switch (key)
        {
            case "activity":
                var all = Activity(lo, hi).Where(a => In(a.School)).ToList();
                foreach (var g in new[] { ("Handed out", "Hand-outs"), ("Checked in", "Check-ins"), ("Loan", "Loans out and back"), ("Status", "Status changes"), ("Maintenance", "Maintenance") }) Total(g.Item2, all.Count(a => a.Kind == g.Item1));
                Total("Swaps, counted in the check-ins", all.Count(a => a.Kind == "Checked in" && (a.Detail.Contains("swapped for", StringComparison.OrdinalIgnoreCase) || a.Detail.Contains("replaced by", StringComparison.OrdinalIgnoreCase))));
                foreach (var a in all) Row(a.Device == 0 ? "" : $"d{a.Device}", a.At, a.What, a.Asset, a.Serial, a.Who, a.School, a.Detail, a.Ticket, a.By);
                return Done(new("Time", "time"), new("What"), asset, serial, new("Who"), school, new("Detail"), new("Ticket"), new("By"));

            case "reasons":
                foreach (var g in _cn.Rows("SELECT CASE WHEN coalesce(return_reason, '') = '' THEN 'No reason given' ELSE return_reason END, b.name FROM checkout c JOIN device d ON d.id = c.device_id LEFT JOIN building b ON b.id = d.building_id WHERE c.kind = 'assigned' AND c.ended_at >= ?1 AND c.ended_at < ?2 AND coalesce(c.end_reason, '') <> 'undone'", lo, hi)
                    .Where(r => In(r[1])).GroupBy(r => r[0].Split(": ")[0], StringComparer.OrdinalIgnoreCase).OrderByDescending(g => g.Count())) Row("", g.Key, g.Count().ToString(CultureInfo.InvariantCulture));
                Total("Check-ins", rows.Sum(r => int.Parse(r[1], CultureInfo.InvariantCulture)));
                return Done(new("Reason"), new("Check-ins", "number"));

            case "maintenance":
                foreach (var r in _cn.Rows("SELECT m.device_id, m.at, m.type, m.asset_text, m.serial_text, b.name, m.note, m.ticket, m.operator FROM maintenance m JOIN device d ON d.id = m.device_id LEFT JOIN building b ON b.id = d.building_id WHERE m.at >= ?1 AND m.at < ?2 ORDER BY m.at DESC, m.id DESC", lo, hi).Where(r => In(r[5]))) Row("d" + r[0], r[1..]);
                foreach (var g in rows.GroupBy(r => r[1]).OrderByDescending(g => g.Count()).Take(6)) Total(g.Key, g.Count());
                return Done(new("Time", "time"), new("What was done"), asset, serial, school, new("Notes"), new("Ticket"), new("By"));

            case "nodevice":
                var need = People().Where(p => !p.Staff && p.Active && (grade == "" || p.Grade == grade)).ToList();
                Total("Without a device", need.Count(p => p.Status == "Needs a device")); Total("Marked as not needing one", need.Count(p => p.Status == "Doesn't need one"));
                var last = _cn.Rows("SELECT c.person_id, coalesce(t.asset_id, d.serial), c.ended_at, c.return_reason, c.end_note FROM checkout c JOIN device d ON d.id = c.device_id LEFT JOIN tag t ON t.device_id = d.id AND t.ended_at IS NULL WHERE c.kind = 'assigned' AND c.ended_at IS NOT NULL AND coalesce(c.end_reason, '') <> 'undone' ORDER BY c.ended_at").GroupBy(r => r[0]).ToDictionary(g => long.Parse(g.Key), g => g.Last());
                foreach (var p in need.Where(p => p.Status == "Needs a device")) { var l = last.GetValueOrDefault(p.Id); Row($"p{p.Id}", p.Name, p.Key, p.Grade, p.Homeroom, p.Building, p.Loaner, Mono(l?[1]), Mono(l?[2]), l == null ? "" : l[3] != "" ? l[3] : l[4]); }
                return Done(new("Name"), id, new("Grade"), new("Homeroom"), school, new("Loaner", "mono"), new("Last device", "mono"), new("Checked in", "time"), new("Why"));

            case "grades":
                foreach (var g in People().Where(p => !p.Staff && p.Active).GroupBy(p => p.Grade).OrderBy(g => int.TryParse(g.Key, out var n) ? n : -1).ThenBy(g => g.Key))
                {
                    int n = g.Count(), with = g.Count(p => p.Devices != ""), not = g.Count(p => p.Status == "Doesn't need one");
                    Row("", g.Key == "" ? "No grade" : g.Key, $"{n}", $"{with}", $"{not}", $"{n - with - not}", $"{(n == not ? 100 : 100 * with / Math.Max(1, n - not))}%");
                }
                Total("Students", rows.Sum(r => int.Parse(r[1]))); Total("With a device", rows.Sum(r => int.Parse(r[2]))); Total("Without one", rows.Sum(r => int.Parse(r[4])));
                return Done(new("Grade"), new("Students", "number"), new("With a device", "number"), new("Don't need one", "number"), new("Without one", "number"), new("Have one", "number"));

            case "students":
                var since = Tagged().Where(d => d.Holder is { Loan: false }).ToLookup(d => d.Holder!.PersonId);
                foreach (var p in People().Where(p => !p.Staff && p.Active && (grade == "" || p.Grade == grade)))
                    Row($"p{p.Id}", p.Name, p.Key, p.Grade, p.Homeroom, p.Building, p.Devices, string.Join(", ", since[p.Id].Select(d => d.Serial)), since[p.Id].FirstOrDefault()?.Holder!.Since ?? "", p.Loaner, p.Status);
                Total("Students", rows.Count); Total("With a device", rows.Count(r => r[5] != ""));
                return Done(new("Name"), id, new("Grade"), new("Homeroom"), school, asset, serial, new("Since", "time"), new("Loaner", "mono"), new("Status"));

            case "leavers":
                foreach (var p in PeopleRows().Where(p => !p.Active)) foreach (var d in ReadDevices("WHERE c.person_id = ?1", p.Id).Where(d => In(d.Building))) Row($"d{d.Id}", p.Name, p.Key, p.Grade, d.Asset, d.Serial, d.Holder!.Since, d.Building);
                Total("Devices", rows.Count);
                return Done(new("Name"), id, new("Grade"), asset, serial, new("Since", "time"), school);

            case "assignments":
                var info2 = PeopleRows().ToDictionary(p => p.Id);
                foreach (var d in Tagged().OrderBy(d => d.Asset, StringComparer.OrdinalIgnoreCase))
                {
                    var p = d.Holder == null ? null : info2.GetValueOrDefault(d.Holder.PersonId);
                    Row($"d{d.Id}", d.Asset, d.Serial, d.Type, d.Status, d.Holder?.Name ?? "", d.Holder?.PersonKey ?? "", p == null ? "" : p.Staff ? "Staff" : p.Grade, d.Holder?.Since ?? "", d.Cart, d.Building, d.TaggedAt);
                }
                Total("Devices", rows.Count); foreach (var g in rows.GroupBy(r => r[3]).OrderByDescending(g => g.Count()).Take(5)) Total(g.Key, g.Count());
                return Done(asset, serial, new("Type"), new("Status"), new("Who has it"), id, new("Grade"), new("Since", "time"), new("Cart"), school, new("Tagged", "time"));

            case "inventory":
                var devices = Tagged(); var states = devices.GroupBy(d => d.Status).OrderByDescending(g => g.Count()).Select(g => g.Key).ToList();
                foreach (var g in devices.GroupBy(d => (d.Building, d.Type)).OrderBy(g => g.Key.Building == "").ThenBy(g => g.Key.Building).ThenBy(g => g.Key.Type))
                    Row("", [g.Key.Building == "" ? "No school" : g.Key.Building, g.Key.Type, $"{g.Count()}", .. states.Select(s => g.Count(d => d.Status == s) is > 0 and var n ? $"{n}" : "")]);
                Total("Devices", devices.Count);
                return Done([school, new("Type"), new("All", "number"), .. states.Select(s => new ReportColumn(s, "number"))]);

            case "attention":
                foreach (var d in Tagged().OrderBy(d => d.Asset, StringComparer.OrdinalIgnoreCase))
                {
                    void Why(string what, string detail) => Row($"d{d.Id}", what, d.Asset, d.Serial, d.Holder?.ToString() ?? "", detail);
                    if (d.Flag != "") Why("Exception at check-in", d.Flag);
                    if (d.FollowUp != "") Why("Left open by an import", d.FollowUp);
                    if (d.MissingSince != "") Why("Missing", $"since {Words.LocalTime(d.MissingSince)}");
                    if (d.Condition == "NotCollected") Why("Not returned", d.ConditionNote);
                    if (LoanerState(d) == "Overdue") Why("Loaner overdue", Words.Due(d.Holder!.Due, Now));
                    if (d.LabelNeeded) Why("Needs a label", "");
                    if (OpenRepair(d) is { } r && r.Days(Now) >= 30) Why("In repair 30 days or more", $"{r.Problem}, {r.Days(Now)} days");
                }
                foreach (var o in OldList()) Row("", "Waiting on the old list", o.Asset, o.Serial, o.For == "" ? "" : o.For[5..], o.Asset == "" ? "asset ID not known" : "serial not known");
                foreach (var g in rows.GroupBy(r => r[0])) Total(g.Key, g.Count());
                return Done(new("What"), asset, serial, new("Who has it"), new("Detail"));

            case "repeat":
                foreach (var x in Repeats("device_id")) { var d = GetDevice(x.Id); if (In(d.Building)) Row($"d{x.Id}", "Device", d.Asset, d.Serial, $"{x.Times}", string.Join("; ", x.Why)); }
                foreach (var x in Repeats("person_id")) { var p = GetPerson(x.Id); if (In(p.Building)) Row($"p{x.Id}", "Student", p.Name, p.Key, $"{x.Times}", string.Join("; ", x.Why)); }
                Total("Devices", rows.Count(r => r[0] == "Device")); Total("Students", rows.Count(r => r[0] == "Student"));
                return Done(new("What"), new("Asset ID or name"), new("Serial or ID", "mono"), new("Times", "number"), new("What for"));

            case "carts":
                foreach (var c in CartsIn()) foreach (var x in InCart(c.Id)) Row($"d{x.Device.Id}", c.Code, c.Name, x.Slot == 0 ? "" : $"{x.Slot}", x.Device.Asset, x.Device.Serial, x.Device.Status, x.Device.Holder?.ToString() ?? "", c.Building);
                Total("Carts", CartsIn().Count); Total("Devices", rows.Count);
                return Done(new("Cart", "mono"), new("Name"), new("Slot", "number"), asset, serial, new("Status"), new("Who has it"), school);

            case "schedule":
                var cut = DaysAgo(Settings.AuditEveryDays); var touched = LastTouches(); var due = new List<(bool Due, string Key, string[] Cells)>();
                foreach (var c in CartsIn())
                    due.Add((string.CompareOrdinal(c.Counted, cut) < 0, $"0{c.Code}", ["Cart", $"{c.Name} ({c.Code})", c.Building, $"{c.Filled}", c.Counted, c.Counted == "" ? "Never counted" : c.CountedAs]));
                foreach (var g in Tagged().Where(d => !d.Gone && d.Condition != "Decommissioned").GroupBy(d => d.Building))
                {
                    var audits = g.Select(d => touched.GetValueOrDefault(d.Id).Audit ?? "").ToList(); var lately = audits.Count(x => string.CompareOrdinal(x, cut) >= 0); var pc = 100 * lately / g.Count();
                    due.Add((pc < 90, $"1{(g.Key == "" ? "~" : g.Key)}", ["School", g.Key == "" ? "No school" : g.Key, g.Key, $"{g.Count()}", audits.Max(StringComparer.Ordinal)!, $"{pc}% seen in the last {Settings.AuditEveryDays} days (due below 90%)"]));
                }
                foreach (var x in due.OrderBy(x => x.Key[0]).ThenByDescending(x => x.Due).ThenBy(x => x.Key, StringComparer.OrdinalIgnoreCase)) Row("", [x.Due ? "Due" : "OK", .. x.Cells]);
                Total("Due", rows.Count(r => r[0] == "Due")); Total("Carts", rows.Count(r => r[1] == "Cart")); Total("Schools", rows.Count(r => r[1] == "School"));
                return Done(new("State"), new("What"), new("Name"), school, new("Devices", "number"), new("Last audited", "time"), new("Detail"));

            case "unseen":
                var since2 = DaysAgo(Settings.MissingDays); var seen = LastTouches();
                foreach (var (d, t) in Tagged().Where(d => !d.Gone && d.Condition != "Decommissioned").Select(d => (d, seen.GetValueOrDefault(d.Id))).Where(x => string.CompareOrdinal(x.Item2.Touch ?? "", since2) < 0).OrderBy(x => x.Item2.Touch ?? "", StringComparer.Ordinal).ThenBy(x => x.d.Asset, StringComparer.OrdinalIgnoreCase))
                    Row($"d{d.Id}", d.Asset, d.Serial, d.Type, d.Status, d.Holder?.ToString() ?? "", d.Cart, d.Building, t.Touch ?? "", t.Audit ?? "");
                Total($"Not seen for {Settings.MissingDays} days", rows.Count);
                return Done(asset, serial, new("Type"), new("Status"), new("Who has it"), new("Cart"), school, new("Last recorded", "time"), new("Last audited", "time"));

            case "compare":
                if (before != after && before > 0 && after > 0)
                {
                    foreach (var x in CompareAudits(GetList("audit", before).Id, GetList("audit", after).Id)) Row(x.Row.DeviceId is { } id2 ? $"d{id2}" : "", x.What, x.Row.Asset, x.Row.Serial, x.Detail);
                    foreach (var what in new[] { "Not found the second time", "New the second time", "Changed" }) Total(what, rows.Count(r => r[0] == what));
                    Total("The same", AuditRows(after).Count - rows.Count(r => r[0] != "Not found the second time"));
                }
                return Done(new("What"), asset, serial, new("Detail"));

            default:
                foreach (var r in _cn.Rows("SELECT d.id, d.serial, t.asset_id FROM tag t JOIN device d ON d.id = t.device_id WHERE t.ended_at IS NULL AND t.note NOT LIKE 'imported from%'" + (here == "" ? "" : HereSql()) + " ORDER BY t.asset_id")) Row("d" + r[0], r[1], r[2]);
                Total("Devices", rows.Count);
                return Done(new("SerialNumber", "mono"), new("AssetNumber", "mono"));
        }
    }

    sealed record Did(string Kind, string What, string At, long Device, string Asset, string Serial, string Who, string School, string Detail, string Ticket, string By);

    /// <summary>What was done between two times, the newest first. Undone things are not in it.</summary>
    List<Did> Activity(string lo, string hi)
    {
        // The asset ID it had then, or else the one it has now.
        const string about = "coalesce((SELECT x.asset_id FROM tag x WHERE x.device_id = d.id AND x.started_at <= {0} AND (x.ended_at IS NULL OR x.ended_at >= {0}) ORDER BY x.started_at DESC LIMIT 1), (SELECT x.asset_id FROM tag x WHERE x.device_id = d.id ORDER BY x.started_at DESC LIMIT 1))";
        static string Who(string name, string key) => name == "" ? key : $"{name} ({key})";
        var list = new List<Did>();
        foreach (var (at, by, note) in new[] { ("c.started_at", "c.started_by", "c.note"), ("c.ended_at", "c.ended_by", "CASE WHEN coalesce(c.return_reason, '') = '' THEN coalesce(c.end_note, '') WHEN coalesce(c.end_note, '') = '' THEN c.return_reason ELSE c.return_reason || '; ' || c.end_note END") })
            foreach (var r in _cn.Rows($"SELECT {at}, d.id, {string.Format(about, at)}, d.serial, p.name, p.external_id, b.name, {note}, {by}, c.kind FROM checkout c JOIN device d ON d.id = c.device_id JOIN person p ON p.id = c.person_id LEFT JOIN building b ON b.id = d.building_id WHERE {at} >= ?1 AND {at} < ?2 AND coalesce(c.end_reason, '') <> 'undone'", lo, hi))
            {
                var back = at == "c.ended_at";
                list.Add(new(r[9] == "loan" ? "Loan" : back ? "Checked in" : "Handed out", r[9] == "loan" ? (back ? "Loaner back" : "Loaner lent") : back ? "Checked in" : "Handed out", r[0], long.Parse(r[1]), r[2], r[3], Who(r[4], r[5]), r[6], r[7], "", r[8]));
            }
        foreach (var r in _cn.Rows($"SELECT m.at, d.id, m.asset_text, m.serial_text, b.name, m.note, m.ticket, m.operator, m.type FROM maintenance m JOIN device d ON d.id = m.device_id LEFT JOIN building b ON b.id = d.building_id WHERE m.at >= ?1 AND m.at < ?2 AND m.type <> 'Audited'", lo, hi))
            list.Add(new("Maintenance", r[8], r[0], long.Parse(r[1]), r[2], r[3], "", r[4], r[5], r[6], r[7]));
        // A repair's own lines only from the new version: the old one wrote a status line beside each.
        foreach (var r in _cn.Rows($"""
            SELECT e.at, d.id, {string.Format(about, "e.at")}, d.serial, p.name, p.external_id, b.name, e.note, e.operator, e.action, json_extract(e.data, '$.detail'), coalesce(json_extract(e.data, '$.type'), '')
            FROM event e JOIN device d ON d.id = e.device_id LEFT JOIN person p ON p.id = e.person_id LEFT JOIN building b ON b.id = d.building_id
            WHERE e.at >= ?1 AND e.at < ?2 AND (e.action LIKE 'condition.%' OR e.action LIKE 'missing.%' OR (e.action IN ('repair.opened', 'repair.ready', 'repair.closed') AND json_extract(e.data, '$.steps') IS NOT NULL))
              AND NOT EXISTS (SELECT 1 FROM event u WHERE u.undoes = e.id)
            """, lo, hi))
            list.Add(new("Status", Describe(r[9], r[10], "", r[11]), r[0], long.Parse(r[1]), r[2], r[3], r[5] == "" ? "" : Who(r[4], r[5]), r[6], r[7], "", r[8]));
        return [.. list.OrderByDescending(x => x.At, StringComparer.Ordinal)];
    }

    /// <summary>Those at the limit this school year, the worst first (37-RepeatRepairs.ps1).</summary>
    List<(long Id, int Times, List<string> Why)> Repeats(string column) =>
        [.. _cn.Rows($"SELECT {column}, device_id, opened_at, 'Sent for repair', problem FROM repair WHERE opened_at >= ?1 AND {column} IS NOT NULL UNION ALL SELECT {column}, device_id, ended_at, return_reason, return_reason FROM checkout WHERE ended_at >= ?1 AND return_reason IS NOT NULL", Utc(SchoolYearStart()))
            .Where(r => SoundsBroken(r[3])).GroupBy(r => long.Parse(r[0]))
            .Select(g => (Id: g.Key, Times: g.Select(r => (r[1], Words.Parse(r[2])?.LocalDateTime.Date)).Distinct().Count(), Why: g.Select(r => r[4]).Where(x => x != "" && !x.StartsWith("Sent for repair", StringComparison.OrdinalIgnoreCase)).Distinct().ToList()))
            .Where(x => x.Times >= Settings.RepeatRepairCount).OrderByDescending(x => x.Times)];
}
