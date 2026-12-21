using Ats.Core;
using Microsoft.Data.Sqlite;

namespace Ats.Hub;

/// <summary>What the screen is sent: the desk as it stands, and the rows that changed.</summary>
sealed class View(Station st, Desk desk, bool demo)
{
    public object Everything(string session)
    {
        st.Touched.Clear(); st.TouchedIds.Clear();
        return new
        {
            session, state = State(), rows = st.TaggedDevices().Select(Row).Concat(st.FreeIds().Select(Row)),
            types = st.Settings.DeviceTypes, buildings = st.Buildings(), typedGapMs = st.Settings.TypedKeyGapMs, alarmVolume = st.Settings.DupAlarmVolume,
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
            var free = st.FreeIds().ToDictionary(f => f.Asset, StringComparer.OrdinalIgnoreCase);
            foreach (var a in st.TouchedIds) if (free.TryGetValue(a, out var f)) rows.Add(Row(f)); else gone.Add("a" + a);
        }
        st.Touched.Clear(); st.TouchedIds.Clear();
        return new { state = State(), rows, gone };
    }

    object State()
    {
        var (next, left) = st.NextId();
        return new
        {
            practice = st.Settings.Practice, demo, @operator = st.Operator, station = st.Name,
            mode = desk.Mode,
            banner = new { id = desk.Banner.Id, main = desk.Banner.Main, sub = desk.Banner.Sub, kind = desk.Banner.Kind, buttons = desk.Banner.Buttons.Select(b => new { text = b.Text, style = b.Style }) },
            hold = desk.HeldPerson is { } p ? new { kind = "person", name = p.Name, detail = p.Info == "" ? p.Key : $"{p.Key}, {p.Info}", seconds = desk.SecondsHeldLeft }
                : desk.HeldDevice is { } d ? new { kind = "device", name = d.Asset, detail = $"serial {d.Serial}", seconds = desk.SecondsHeldLeft } : null,
            ask = desk.Ask is { } a ? new { id = a.Id, kind = a.Kind, title = a.Title, text = a.Text, yes = a.Yes, no = a.No, required = a.Required, suggestions = a.Suggestions, ignored = desk.Ignored } : null,
            @lock = desk.Lock == null ? null : new { seconds = desk.LockSecondsLeft, alarms = desk.Alarms },
            options = new { bulkSwap = desk.BulkSwap, bulkReturn = desk.BulkReturn, batch = desk.Batch, tagType = desk.TagType, tagBuilding = desk.TagBuilding, serialMustContain = st.Settings.SerialMustContain },
            undo = desk.LastUndo, select = desk.Select, keepText = desk.KeepText,
            nextId = next, idsLeft = left, idsLow = left <= st.Settings.LowStockWarning, nextFree = st.NextFree() is { } f ? new { key = "d" + f.Id, asset = f.Asset } : null,
        };
    }

    static object Row(FreeId f) => new { key = "a" + f.Asset, asset = f.Asset, serial = "", status = f.Hold == "" ? "Not tagged" : "On hold", who = f.Hold, type = "", building = "", tagged = "", order = (long?)f.PoolOrder, flag = false, label = false };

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
            holder = d.Holder is { } h ? new { name = h.Name, id = h.PersonKey, loan = h.Loan, since = h.Since, due = h.Loan ? Words.Due(h.Due, st.Now) : "" } : null,
            actions = Desk.DeviceActions(d).Select(a => new { name = a.Name, text = a.Text, main = a.Main }),
            timeline = st.Timeline(id).Select(t => new { at = t.At, by = t.Operator, text = t.Text, note = t.Note, undone = t.Undone }),
        };
    }
}
