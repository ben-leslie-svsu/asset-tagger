using Ats.Core;
using Ats.Data;
using Microsoft.Data.Sqlite;

namespace Ats.Hub;

/// <summary>What the screen is sent: the desk as it stands, and the rows that changed.</summary>
sealed class View(Station st, Desk desk, bool demo)
{
    HashSet<string> _old = [];
    TableFile? _list;

    /// <summary>Why the last copy couldn't be made, or "".</summary>
    public string BackupProblem { get; set; } = "";
    public Sharing? Sharing { get; set; }
    internal DeskLoop? Desks { get; set; }
    public string SheetsAccount { get; set; } = "";

    public object Everything(string session)
    {
        st.Touched.Clear(); st.TouchedIds.Clear();
        try { st.SettleHolds(); } catch (Exception) { }   // a bad hold never stops the screen loading
        var old = st.OldList(); _old = [.. old.Select(o => "o" + o.Id)]; _held = [.. st.HeldBarcodes().Select(b => "k" + b.Id)];
        return new
        {
            session, state = State(), rows = st.TaggedDevices().Select(Row).Concat(Free(old).Select(Row)).Concat(old.Select(Row)).Concat(Held()),
            types = st.Settings.DeviceTypes, defaultType = st.Settings.DefaultDeviceType, buildings = st.Buildings(), typedGapMs = st.Settings.TypedKeyGapMs, alarmVolume = st.Settings.DupAlarmVolume,
            reports = Station.ReportList.Where(_ => !st.Office).Select(r => new { key = r.Key, group = r.Group, title = r.Title, about = r.About, asks = r.Asks }), grades = st.Grades(), ticketUrl = st.Settings.HelpdeskTicketUrl,
        };
    }

    public void Do(Action<Desk> act)
    {
        try { act(desk); }
        catch (Exception e) when (e is SqliteException or IOException or UnauthorizedAccessException or RefusedException) { desk.Failed(e.Message); }
    }

    public object After(Action<Desk> act)
    {
        Do(act);
        try { st.SettleHolds(); } catch (Exception) { }   // a sync or SolarWinds look may have settled a hold
        var rows = new List<object>(); var gone = new List<string>();
        foreach (var id in st.Touched)
            if (st.GetDevice(id) is { Asset: not "" } d) rows.Add(Row(d)); else gone.Add("d" + id);
        if (st.TouchedIds.Count > 0)
        {
            var old = st.OldList(); var now = old.Select(o => "o" + o.Id).ToHashSet();
            gone.AddRange(_old.Except(now)); rows.AddRange(old.Where(o => !_old.Contains("o" + o.Id)).Select(Row)); _old = now;
            var free = Free(old).ToDictionary(f => f.Asset, StringComparer.OrdinalIgnoreCase);
            foreach (var a in st.TouchedIds) if (free.TryGetValue(a, out var f)) rows.Add(Row(f)); else gone.Add("a" + a);
        }
        // Barcodes held as unknown: a few at most, sent each time, so one let go or known now leaves the list.
        var held = Held().ToList(); var heldKeys = st.HeldBarcodes().Select(b => "k" + b.Id).ToHashSet();
        gone.AddRange(_held.Except(heldKeys)); rows.AddRange(held); _held = heldKeys;
        st.Touched.Clear(); st.TouchedIds.Clear();
        var reload = desk.Reload; desk.Reload = false;
        // Just tagged, and labels are printed then: the screen asks for it, so the print goes outside the lock.
        var tagged = desk.JustTagged; desk.JustTagged = null;
        var printLabel = st.Settings.LabelAfterTag && st.Settings.LabelTemplate != "" ? tagged : null;
        // Just handed out, with Student label on: the same, for the student's name label.
        var named = desk.JustHandedOut; desk.JustHandedOut = null;
        var printName = named == null ? null : new { name = named.Name, id = named.Id };
        return new { state = State(), rows, gone, reload, printLabel, printName };
    }

    /// <summary>The asset IDs to use. One waiting on the old list is on a device somewhere, and is listed as that.</summary>
    IEnumerable<FreeId> Free(List<OldEntry> old) { var on = old.Select(o => o.Asset).ToHashSet(StringComparer.OrdinalIgnoreCase); return st.FreeIds().Where(f => !on.Contains(f.Asset)); }

    object State()
    {
        var (next, left) = st.NextId(); var (repairs, late) = st.Waiting();
        return new
        {
            practice = st.Settings.Practice, demo, @operator = st.Operator, station = st.Name,
            signIn = new { ready = st.SignInReady(), needed = st.NeedsSignIn, email = st.SignedIn },
            mode = desk.Mode, office = st.Office, officePin = st.OfficePin,
            banner = new { id = desk.Banner.Id, main = desk.Banner.Main, sub = desk.Banner.Sub, kind = desk.Banner.Kind, buttons = desk.Banner.Buttons.Select(b => new { text = b.Text, style = b.Style }) },
            hold = desk.HeldLoan is { } w ? new { kind = "loaner", name = w.Person.Name, detail = $"loaner {w.Loaner.Asset}", seconds = desk.SecondsLoanLeft }
                : desk.HeldPerson is { } p ? new { kind = "person", name = p.Name, detail = p.Info == "" ? p.Key : $"{p.Key}, {p.Info}", seconds = desk.SecondsHeldLeft }
                : desk.HeldDevice is { } d ? new { kind = "device", name = d.Asset, detail = $"serial {d.Serial}", seconds = desk.SecondsHeldLeft }
                : desk.Linking is { } o ? new { kind = "label", name = o.Asset, detail = $"on the old list{o.For}", seconds = desk.SecondsLinkLeft }
                : desk.Label is { } l ? new { kind = "sticker", name = l.Asset, detail = $"serial {l.Serial}", seconds = 0 } : null,
            ask = desk.Ask is { } a ? new { id = a.Id, kind = a.Kind, title = a.Title, text = a.Text, yes = a.Yes, no = a.No, required = a.Required, suggestions = a.Suggestions, ignored = desk.Ignored, error = a.Error,
                fields = a.Fields?.Select(f => new { name = f.Name, kind = f.Kind, label = f.Label, value = f.Value, required = f.Required, options = (f.Options ?? []).Select(x => new { value = x.Value, text = x.Text, when = x.When }) }) } : null,
            @lock = desk.Lock == null ? null : new { seconds = desk.LockSecondsLeft, alarms = desk.Alarms },
            options = new { bulkSwap = desk.BulkSwap, bulkReturn = desk.BulkReturn, batch = desk.Batch, tagType = desk.TagType, tagBuilding = desk.TagBuilding, serialMustContain = st.Settings.SerialMustContain, loansDue = desk.LoansDue, checkLabels = desk.CheckLabels, workingOn = desk.WorkingOn, nameLabel = st.Settings.NameLabelAtHandOut, nameLabelTemplate = st.Settings.NameLabelTemplate },
            news = (Sharing?.News ?? 0) + (Desks?.News ?? 0), sheets = SheetsAccount,
            desks = st.DeskStatus() is { On: true } ds ? new { waiting = ds.Waiting, synced = ds.SyncedAt, notUsed = ds.NotUsed, count = ds.Desks, problem = Desks?.Problem ?? "", offline = Desks?.Offline ?? false } : null,
            shares = st.Shares().Select(s => (s, how: Sharing?.How(s.Sheet) ?? new())).Select(x => new { id = x.s.Id, school = x.s.School, link = $"https://docs.google.com/spreadsheets/d/{x.s.Sheet}", known = x.s.Known, replaced = x.s.Replaced, waiting = x.s.Waiting, clashes = x.s.Clashes, synced = x.s.SyncedAt, offline = x.how.Offline, problem = x.how.Problem }),
            here = st.Here, covers = st.Covers, techCovers = st.TechCovers(), repairs, late, backupProblem = BackupProblem,
            cart = desk.Cart is { } c ? new { id = c, slot = desk.Slot, counting = desk.Counted != null } : null, collection = desk.Collection ?? 0, audit = desk.AuditId ?? 0, recycle = desk.RecycleId ?? 0,
            undo = desk.LastUndo, select = desk.Select, keepText = desk.KeepText,
            nextId = next, idsLeft = left, idsLow = left <= st.Settings.LowStockWarning, nextFree = desk.Mode == ScanMode.HandOut && st.NextFree() is { } f ? new { key = "d" + f.Id, asset = f.Asset } : null,
        };
    }

    static object Row(FreeId f) => new { key = "a" + f.Asset, asset = f.Asset, serial = "", status = f.Hold == "" ? "Not tagged" : "On hold", who = f.Hold, type = "", building = "", tagged = "", order = (long?)f.PoolOrder, flag = false, label = false };

    HashSet<string> _held = [];
    /// <summary>A barcode held as unknown (Station.Hold.cs): in the list as Held, until ATS knows it.</summary>
    IEnumerable<object> Held() => st.HeldBarcodes().Select(b => (object)new { key = "k" + b.Id, asset = b.Barcode, serial = "", status = "Held", who = $"Unknown barcode, held {Words.LocalTime(b.At)}: check it in SolarWinds", type = "", building = "", tagged = "", order = (long?)null, flag = false, label = false });

    static object Row(OldEntry o) => new { key = "o" + o.Id, asset = o.Asset, serial = o.Serial, status = "On old list", who = o.For == "" ? "" : o.For[5..], type = "", building = "", tagged = "", order = (long?)null, flag = false, label = false };

    object Row(Device d) => new
    {
        key = "d" + d.Id, asset = d.Asset, serial = d.Serial, status = d.Status, who = Who(d), type = d.Type, building = d.Building, tagged = d.TaggedAt, order = d.PoolOrder,
        flag = d.Flag != "", label = d.LabelNeeded,
    };

    /// <summary>The list's "Issued to" column.</summary>
    string Who(Device d)
    {
        var missing = d.MissingSince == "" ? "" : $" - missing since {Words.LocalTime(d.MissingSince)}";
        if (d.Holder is { Loan: true } l) return $"On loan: {l}, {Words.Due(l.Due, st.Now)}{(l.From == "" ? "" : $", temp loaner ({l.From}'s device)")}{missing}";
        if (d.Holder is { } h) return $"{h}{(d.Cart == "" ? "" : $" - {d.Cart}")}{missing}";
        if (!d.InService) return st.Office ? "" : d.ConditionNote.Trim();   // the office sees the state only
        if (d.Flag != "") return d.Flag;
        if (d.FollowUp != "") return $"Import: {d.FollowUp}";
        return d.Cart != "" || missing == "" ? d.Cart + missing : $"Missing since {Words.LocalTime(d.MissingSince)}";
    }

    public object Clashes() => st.Clashes().Select(c => new { key = "x" + c.Id, school = c.School, at = c.At, by = c.By, what = c.What, why = c.Why, behind = c.Behind });

    public object Detail(long id)
    {
        var d = st.GetDevice(id);
        return new
        {
            id = d.Id, row = Row(d), condition = d.InService ? "" : st.Office ? Words.Condition(d.Condition) : d.ConditionText, conditionAt = d.ConditionAt, flag = d.Flag, loaner = d.Loaner, cart = d.Cart, label = d.LabelNeeded && !st.Office,   // labels are IT's

            missing = d.MissingSince,
            holder = d.Holder is { } h ? new { key = "p" + h.PersonId, name = h.Name, id = h.PersonKey, loan = h.Loan, since = h.Since, due = h.Loan ? Words.Due(h.Due, st.Now) : "" } : null,
            actions = Actions(desk.DeviceActions(d)),
            repair = st.OpenRepair(d) is { } r ? Row(r) : null,
            // The front office sees where a repair stands, not IT's notes (PLANS.md).
            maintenance = st.Maintenance(id).Where(_ => !st.Office).Select(m => new { key = "m" + m.Id, at = m.At, by = m.Operator, type = m.Type, note = m.Note, ticket = m.Ticket }),
            timeline = st.Timeline(id).Select(t => new { at = t.At, by = t.Operator, text = t.Text, note = st.Office ? "" : t.Note, undone = t.Undone }),
        };
    }

    static object Actions(IEnumerable<DeskAction> list) => list.Select(a => new { name = a.Name, text = a.Text, main = a.Main, more = a.More, danger = a.Danger });

    object Row(Repair r) => new
    {
        id = r.Id, key = "d" + r.DeviceId, asset = r.Asset, serial = r.Serial, who = r.Who, problem = !st.Office || st.StartedHere(r) ? r.Problem : "", ticket = st.Office ? "" : r.Ticket, warranty = r.Warranty, opened = r.Opened, by = r.OpenedBy,
        building = r.Building, days = (int?)r.Days(st.Now), loaner = r.Loaner == "" ? "" : r.LoanerOut ? r.Loaner : $"{r.Loaner} (back)", state = r.State, open = r.Open, closed = r.Closed,
    };

    public object Repairs(bool finished) => st.Repairs(finished).Select(Row).Concat(st.InRepairWithoutRecord().Select(d => (object)new
    {
        id = -d.Id, key = "d" + d.Id, asset = d.Asset, serial = d.Serial, who = "", problem = st.Office ? "" : d.ConditionNote.Trim(), ticket = "", warranty = false, building = d.Building, opened = d.ConditionAt, by = "",
        days = Words.Parse(d.ConditionAt) is { } at ? (int?)Math.Floor((st.Now - at).TotalDays) : null, loaner = "", state = "Status only", open = true, closed = "",
    }));

    public object Loaners() => st.Loaners().Select(d => new
    {
        key = "d" + d.Id, asset = d.Asset, serial = d.Serial, state = st.LoanerState(d), who = d.Holder is { } h ? $"{h}{(h.From == "" ? "" : $" (it is {h.From}'s)")}" : d.InService || st.Office ? "" : d.ConditionNote.Trim(),
        since = d.Holder?.Since ?? "", due = d.Holder is { Loan: true } l ? l.Due ?? "" : "", dueText = d.Holder is { Loan: true } x ? Words.Due(x.Due, st.Now) : "", building = d.Building, type = d.Type, pool = d.Loaner,
    });

    static object Row(Cart c) => new { key = "c" + c.Id, id = c.Id, code = c.Code, name = c.Name, building = c.Building, ou = c.Ou, slots = c.Slots, filled = c.Filled, counted = c.Counted, countedAs = c.CountedAs };
    public object Carts() => st.Carts().Select(Row);

    /// <summary>A cart's slots; while it is counted, which have been scanned and what doesn't belong.</summary>
    public object Cart(long id)
    {
        var c = st.GetCart(id); var n = desk.Cart == id && desk.Counted is { } seen ? st.CompareCart(id, seen, desk.CountedUnknown) : null;
        return new
        {
            cart = Row(c),
            devices = st.InCart(id).Select(x => new { slot = x.Slot, key = "d" + x.Device.Id, asset = x.Device.Asset, status = x.Device.Status, who = x.Device.Holder?.ToString() ?? "", seen = n != null && n.Present.Any(p => p.Device.Id == x.Device.Id) }),
            strays = n == null ? [] : n.Wrong.Select(d => new { asset = d.Asset, about = $"belongs in {d.Cart}" }).Concat(n.Loose.Select(d => new { asset = d.Asset, about = d.Holder is { } h ? $"with {h}" : "in no cart" })).Concat(n.Unknown.Select(u => new { asset = u, about = "not in the records" })),
        };
    }

    public object Labels(long id) { var c = st.GetCart(id); return new { code = c.Barcode, name = c.Name, building = c.Building, slots = c.Slots, barcode = Barcode.Svg(c.Barcode, 0.018, 0.55) }; }

    /// <summary>Students with their IDs as barcodes, for those without a card.</summary>
    public object Cards(string grade, bool without) => st.PeopleRows().Where(p => !p.Staff && p.Active && (grade == "" || p.Grade == grade) && (!without || p.Status == "Needs a device") && p.Key.All(ch => ch is >= ' ' and <= '~'))
        .Select(p => new { id = p.Key, name = p.Name, grade = p.Grade, homeroom = p.Homeroom, devices = p.Devices, barcode = Barcode.Svg(p.Key, 0.013, 0.42) });

    /// <summary>A label with any name and ID. Nothing is looked up or kept.</summary>
    public static object NameLabel(string name, string id, int copies)
    {
        try { var l = Core.NameLabel.Make(name, id, copies); return new { error = "", label = new { name = l.Name, id = l.Id, copies = l.Copies, barcode = l.Barcode } }; }
        catch (RefusedException e) { return new { error = e.Message, label = (object?)null }; }
    }

    // ------------------------------------------------------------ collection days, audits and settings

    static object Row(ScanList l, string name) => new { key = "l" + l.Id, id = l.Id, name, started = l.Info.Started, by = l.Info.By, about = About(l) };
    static string About(ScanList l) => l.Info.Kind switch { "" => "", "All" => "Everyone with a device", "Old" => "Old devices still out", var k => $"{(l.Info.Values.Count == 1 ? k : k + "s")} {string.Join(", ", l.Info.Values)}" };

    public object Collections() => st.ScanLists("collection").Select(l => { var p = st.Progress(l); return new { key = "l" + l.Id, list = Row(l, l.Info.Name == "" ? l.Key : l.Info.Name), total = p.Total, back = p.Back }; });

    public object Collection(long id)
    {
        var l = st.GetList("collection", id); var p = st.Progress(l);
        var ids = st.TaggedIds().ToDictionary(x => x.Key, x => "d" + x.Value, StringComparer.OrdinalIgnoreCase);
        return new
        {
            list = Row(l, l.Info.Name == "" ? l.Key : l.Info.Name), reason = l.Info.Reason, progress = p.ToString(), total = p.Total, back = p.Back,
            groups = p.Groups.Select(g => new { key = g.Group, expected = g.Expected, back = g.Back }),
            items = p.Items.Select((x, i) => new { key = $"{i}", device = ids.GetValueOrDefault(x.Item.AssetId, ""), asset = x.Item.AssetId, serial = x.Item.Serial, id = x.Item.StudentId, name = x.Item.Name, group = x.Item.Group, old = x.Item.Out is "Not returned" or "Not collected", back = x.Back }),
            scans = st.CollectionScans(id).Select(s => new { key = "s" + s.Id, device = s.DeviceId is { } d ? "d" + d : "", at = s.At, asset = s.Asset, serial = s.Serial, who = Named(s.StudentId), result = s.Result, by = s.By }),
        };
    }

    string Named(string id) => id == "" ? "" : st.FindPerson(id)?.ToString() ?? id;

    public object Audits() => st.ScanLists("audit").Select(a =>
    {
        var rows = st.AuditRows(a.Id);
        return new { key = "u" + a.Id, list = Row(a, Station.AuditTitle(a)), scanned = rows.Count, flagged = rows.Count(r => r.Flags.Count > 0), expected = a.Info.Expected.Count, missing = a.Info.Expected.Count == 0 ? 0 : st.AuditMissing(a).Count };
    });

    public object Audit(long id)
    {
        // Only the devices on the screen are read: the scanned ones and the ones still expected.
        var a = st.GetList("audit", id); var scanned = st.AuditRows(id); var missing = st.AuditMissing(a); var tags = st.TaggedIds();
        var now = st.TaggedById(scanned.Select(r => r.DeviceId ?? 0).Concat(missing.Select(e => tags.GetValueOrDefault(e.AssetId))));
        Device? By(string asset) => tags.TryGetValue(asset, out var d) ? now.GetValueOrDefault(d) : null;
        string Now(Device? d) => d == null ? "Not tagged" : d.Holder is { } h ? h.ToString() : d.Status;
        return new
        {
            list = Row(a, Station.AuditTitle(a)), expected = a.Info.Expected.Count,
            rows = scanned.Select(r => new { key = "r" + r.Id, device = r.DeviceId is { } d ? "d" + d : "", at = r.At, asset = r.Asset, serial = r.Serial, then = r.StudentId == "" ? r.AtStation : r.Who == "" ? r.StudentId : $"{r.Who} ({r.StudentId})", now = Now(now.GetValueOrDefault(r.DeviceId ?? 0)), flags = string.Join("; ", r.Flags), label = r.LabelCheck, by = r.By, missing = false })
                .Concat(missing.Select(e => { var d = By(e.AssetId); return new { key = "x" + e.AssetId, device = d == null ? "" : "d" + d.Id, at = "", asset = e.AssetId, serial = e.Serial, then = e.StudentId == "" ? e.Out : $"{e.Name} ({e.StudentId})", now = Now(d), flags = "Not scanned", label = "", by = "", missing = true }; })),
        };
    }

    public object Recycles() => st.ScanLists("recycle").Select(l => { var rows = st.RecycleRows(l.Id); return new { key = "r" + l.Id, list = Row(l, Station.RecycleTitle(l)), scanned = rows.Count, done = rows.Count(r => r.Done != "") }; });

    /// <summary>Hold: why one should be looked at first, or can't be marked here.</summary>
    public object Recycle(long id)
    {
        var l = st.GetList("recycle", id); var items = st.RecycleRows(id); var now = st.TaggedById(items.Select(r => r.DeviceId ?? 0));
        return new
        {
            list = Row(l, Station.RecycleTitle(l)),
            rows = items.Select(r =>
            {
                var d = now.GetValueOrDefault(r.DeviceId ?? 0);
                return new
                {
                    key = "r" + r.Id, id = r.Id, device = d == null ? "" : "d" + d.Id, at = r.At, asset = d?.Asset ?? r.Asset, serial = r.Serial, then = r.AtStation, now = d == null ? "Not tagged here" : d.Status, done = r.Done, note = r.Note, by = r.By, google = r.Google,
                    hold = d == null ? "Not tagged here" : d.Condition == "Decommissioned" ? "" : d.Gone ? $"Reported {d.LostOrStolen}" : st.RecycleHold(d), ready = st.RecycleReady(d),
                };
            }),
        };
    }

    /// <summary>The Batch list, in the order it was scanned.</summary>
    public object Pile() => st.GetDevices(desk.Pile).Select((d, i) => new { key = "d" + d.Id, id = d.Id, order = i + 1, asset = d.Asset, serial = d.Serial, status = d.Status, who = d.Holder?.ToString() ?? "", cart = d.Cart, building = d.Building, type = d.Type, left = desk.PileLeft.GetValueOrDefault(d.Id, "") });

    public object Schools() => st.Schools().Select(s => new { id = s.Id, name = s.Name, ou = s.Ou, grades = s.Grades.Count, devices = s.Devices, people = s.People, carts = s.Carts });

    public object Settings() => Station.SettingList.Select(s => new { key = s.Key, group = s.Group, text = s.Text, kind = s.Kind, min = s.Min, max = s.Max, about = s.About, unit = s.Unit, box = s.Box, value = st.Settings.Shown(s.Key), usual = Ats.Core.Settings.Usual.Shown(s.Key) });

    public object Report(string key, DateOnly from, DateOnly to, string grade, long before, long after, bool everywhere)
    {
        var t = st.Report(key, from, to, grade, before, after, everywhere);
        return new { title = t.Title, totals = t.Totals.Select(x => new { text = x.Text, value = x.Value }), columns = t.Columns.Select(c => new { text = c.Text, kind = c.Kind }), rows = t.Rows, keys = t.Keys };
    }

    public object Backups() => st.Backups().Select(b => new { name = b.Name, at = b.When.ToString("yyyy-MM-dd h:mm tt", System.Globalization.CultureInfo.InvariantCulture), mb = Math.Round(b.Bytes / 1048576.0, 1) });

    // ------------------------------------------------------------ lists to import

    public object ReadList(string kind, string name, byte[] bytes)
    {
        try
        {
            _list = TableFile.Read(name, bytes);
            return new { error = "", columns = _list.Columns, rows = _list.Rows.Count, sample = _list.Rows.Take(3), guess = Station.GuessColumns(kind, _list), asks = Station.ListColumns(kind).Select(c => new { name = c.Name, text = c.Label, required = c.Required }) };
        }
        catch (Exception e) when (e is InvalidDataException or RefusedException) { _list = null; return new { error = e.Message }; }
    }

    public ListPlan PlanFor(string kind, Dictionary<string, string> v, bool replace) => kind == "sequence"
        ? st.PlanSequence(v.GetValueOrDefault("prefix", ""), v.GetValueOrDefault("start", ""), v.GetValueOrDefault("digits", ""), v.GetValueOrDefault("count", ""), replace)
        : st.PlanList(kind, _list ?? throw new RefusedException("Choose the file again."), v, replace);

    public object Plan(string kind, Dictionary<string, string> values, bool replace)
    {
        try { var p = PlanFor(kind, values, replace); return new { error = "", count = p.Count, text = p.Text, notes = p.Notes, warn = p.Warn, details = (p.Details ?? []).Select(d => new { title = d.Title, lines = d.Lines }) }; }
        catch (RefusedException e) { return new { error = e.Message }; }
    }

    public object Everyone() => st.PeopleRows().Select(Row);

    static object Row(PersonRow p) => new { key = "p" + p.Id, id = p.Key, name = p.Name, staff = p.Staff, grade = p.Grade, homeroom = p.Homeroom, building = p.Building, devices = p.Devices, loaner = p.Loaner, noDevice = p.NoDevice, status = p.Status };

    public object Person(long id)
    {
        var p = st.GetPerson(id);
        return new
        {
            row = Row(p), active = p.Active, actions = Actions(desk.PersonActions(p)),
            had = st.Had(id).Select(h => new { key = "d" + h.DeviceId, asset = h.Asset, serial = h.Serial, loan = h.Loan, from = h.From, fromBy = h.FromBy, to = h.To, toBy = h.ToBy, note = h.Note, reason = h.Reason, why = string.Join(". ", new[] { h.Reason, h.EndNote }.Where(x => x != "")) }),
            repairs = st.RepairsOf(id).Select(Row),
        };
    }
}
