using Ats.Core;
using Microsoft.Data.Sqlite;

namespace Ats.Hub;

/// <summary>What the screen is sent: the desk as it stands, and the rows that changed.</summary>
sealed class View(Station st, Desk desk, bool demo)
{
    HashSet<string> _old = [];

    public object Everything(string session)
    {
        st.Touched.Clear(); st.TouchedIds.Clear();
        var old = st.OldList(); _old = [.. old.Select(o => "o" + o.Id)];
        return new
        {
            session, state = State(), rows = st.TaggedDevices().Select(Row).Concat(Free(old).Select(Row)).Concat(old.Select(Row)),
            types = st.Settings.DeviceTypes, defaultType = st.Settings.DefaultDeviceType, buildings = st.Buildings(), typedGapMs = st.Settings.TypedKeyGapMs, alarmVolume = st.Settings.DupAlarmVolume,
        };
    }

    public object After(Action<Desk> act)
    {
        try { act(desk); }
        catch (Exception e) when (e is SqliteException or IOException or RefusedException) { desk.Failed(e.Message); }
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
        st.Touched.Clear(); st.TouchedIds.Clear();
        return new { state = State(), rows, gone };
    }

    /// <summary>The asset IDs to use. One waiting on the old list is on a device somewhere, and is listed as that.</summary>
    IEnumerable<FreeId> Free(List<OldEntry> old) { var on = old.Select(o => o.Asset).ToHashSet(StringComparer.OrdinalIgnoreCase); return st.FreeIds().Where(f => !on.Contains(f.Asset)); }

    object State()
    {
        var (next, left) = st.NextId(); var (repairs, late) = st.Waiting();
        return new
        {
            practice = st.Settings.Practice, demo, @operator = st.Operator, station = st.Name,
            mode = desk.Mode,
            banner = new { id = desk.Banner.Id, main = desk.Banner.Main, sub = desk.Banner.Sub, kind = desk.Banner.Kind, buttons = desk.Banner.Buttons.Select(b => new { text = b.Text, style = b.Style }) },
            hold = desk.HeldPerson is { } p ? new { kind = "person", name = p.Name, detail = p.Info == "" ? p.Key : $"{p.Key}, {p.Info}", seconds = desk.SecondsHeldLeft }
                : desk.HeldDevice is { } d ? new { kind = "device", name = d.Asset, detail = $"serial {d.Serial}", seconds = desk.SecondsHeldLeft }
                : desk.Linking is { } o ? new { kind = "label", name = o.Asset, detail = $"on the old list{o.For}", seconds = desk.SecondsLinkLeft } : null,
            ask = desk.Ask is { } a ? new { id = a.Id, kind = a.Kind, title = a.Title, text = a.Text, yes = a.Yes, no = a.No, required = a.Required, suggestions = a.Suggestions, ignored = desk.Ignored, error = a.Error,
                fields = a.Fields?.Select(f => new { name = f.Name, kind = f.Kind, label = f.Label, value = f.Value, required = f.Required, options = (f.Options ?? []).Select(x => new { value = x.Value, text = x.Text, when = x.When }) }) } : null,
            @lock = desk.Lock == null ? null : new { seconds = desk.LockSecondsLeft, alarms = desk.Alarms },
            options = new { bulkSwap = desk.BulkSwap, bulkReturn = desk.BulkReturn, batch = desk.Batch, tagType = desk.TagType, tagBuilding = desk.TagBuilding, serialMustContain = st.Settings.SerialMustContain, loansDue = desk.LoansDue, workingOn = desk.WorkingOn },
            repairs, late,
            undo = desk.LastUndo, select = desk.Select, keepText = desk.KeepText,
            nextId = next, idsLeft = left, idsLow = left <= st.Settings.LowStockWarning, nextFree = st.NextFree() is { } f ? new { key = "d" + f.Id, asset = f.Asset } : null,
        };
    }

    static object Row(FreeId f) => new { key = "a" + f.Asset, asset = f.Asset, serial = "", status = f.Hold == "" ? "Not tagged" : "On hold", who = f.Hold, type = "", building = "", tagged = "", order = (long?)f.PoolOrder, flag = false, label = false };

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
        if (d.Holder is { Loan: true } l) return $"On loan: {l}, {Words.Due(l.Due, st.Now)}{missing}";
        if (d.Holder is { } h) return $"{h}{(d.Cart == "" ? "" : $" - {d.Cart}")}{missing}";
        if (!d.InService) return d.ConditionNote.Trim();
        if (d.Flag != "") return d.Flag;
        if (d.FollowUp != "") return $"Import: {d.FollowUp}";
        return d.Cart + missing;
    }

    public object Detail(long id)
    {
        var d = st.GetDevice(id);
        return new
        {
            id = d.Id, row = Row(d), condition = d.InService ? "" : d.ConditionText, conditionAt = d.ConditionAt, flag = d.Flag, loaner = d.Loaner, cart = d.Cart, label = d.LabelNeeded,
            missing = d.MissingSince,
            holder = d.Holder is { } h ? new { key = "p" + h.PersonId, name = h.Name, id = h.PersonKey, loan = h.Loan, since = h.Since, due = h.Loan ? Words.Due(h.Due, st.Now) : "" } : null,
            actions = Actions(desk.DeviceActions(d)),
            repair = st.OpenRepair(d) is { } r ? Row(r) : null,
            maintenance = st.Maintenance(id).Select(m => new { key = "m" + m.Id, at = m.At, by = m.Operator, type = m.Type, note = m.Note, ticket = m.Ticket }),
            timeline = st.Timeline(id).Select(t => new { at = t.At, by = t.Operator, text = t.Text, note = t.Note, undone = t.Undone }),
        };
    }

    static object Actions(IEnumerable<DeskAction> list) => list.Select(a => new { name = a.Name, text = a.Text, main = a.Main, more = a.More });

    object Row(Repair r) => new
    {
        id = r.Id, key = "d" + r.DeviceId, asset = r.Asset, serial = r.Serial, who = r.Who, problem = r.Problem, ticket = r.Ticket, warranty = r.Warranty, opened = r.Opened, by = r.OpenedBy,
        days = (int?)r.Days(st.Now), loaner = r.Loaner == "" ? "" : r.LoanerOut ? r.Loaner : $"{r.Loaner} (back)", state = r.State, open = r.Open, closed = r.Closed,
    };

    public object Repairs(bool finished) => st.Repairs(finished).Select(Row).Concat(st.InRepairWithoutRecord().Select(d => (object)new
    {
        id = -d.Id, key = "d" + d.Id, asset = d.Asset, serial = d.Serial, who = "", problem = d.ConditionNote.Trim(), ticket = "", warranty = false, opened = d.ConditionAt, by = "",
        days = Words.Parse(d.ConditionAt) is { } at ? (int?)Math.Floor((st.Now - at).TotalDays) : null, loaner = "", state = "Status only", open = true, closed = "",
    }));

    public object Loaners() => st.Loaners().Select(d => new
    {
        key = "d" + d.Id, asset = d.Asset, serial = d.Serial, state = st.LoanerState(d), who = d.Holder is { } h ? $"{h}" : d.InService ? "" : d.ConditionNote.Trim(),
        since = d.Holder?.Since ?? "", due = d.Holder is { Loan: true } l ? l.Due ?? "" : "", dueText = d.Holder is { Loan: true } x ? Words.Due(x.Due, st.Now) : "", building = d.Building, type = d.Type, pool = d.Loaner,
    });

    public object Everyone() => st.PeopleRows().Select(Row);

    static object Row(PersonRow p) => new { key = "p" + p.Id, id = p.Key, name = p.Name, staff = p.Staff, grade = p.Grade, homeroom = p.Homeroom, building = p.Building, devices = p.Devices, loaner = p.Loaner, noDevice = p.NoDevice, status = p.Status };

    public object Person(long id)
    {
        var p = st.GetPerson(id);
        return new
        {
            row = Row(p), active = p.Active, actions = Actions(Desk.PersonActions(p)),
            had = st.Had(id).Select(h => new { key = "d" + h.DeviceId, asset = h.Asset, serial = h.Serial, loan = h.Loan, from = h.From, fromBy = h.FromBy, to = h.To, toBy = h.ToBy, note = h.Note, reason = h.Reason }),
            repairs = st.RepairsOf(id).Select(Row),
        };
    }
}
