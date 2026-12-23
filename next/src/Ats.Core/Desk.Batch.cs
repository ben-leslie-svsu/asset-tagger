namespace Ats.Core;

/// <summary>Batch: a list of devices, and one action for all of it. The list is only kept while ATS is open.</summary>
public sealed partial class Desk
{
    readonly List<long> _pile = []; readonly Dictionary<long, string> _pileLeft = [];
    /// <summary>The devices on the list, in the order they were scanned.</summary>
    public IReadOnlyList<long> Pile => _pile;
    /// <summary>Why the last action left a device as it was.</summary>
    public IReadOnlyDictionary<long, string> PileLeft => _pileLeft;

    void ShowPile() => Say(_pile.Count == 0 ? "BATCH" : $"BATCH: {Devices(_pile.Count)}", _pile.Count == 0 ? "Scan devices onto the list, or paste one. Then pick what to do with all of them." : "Scan more, or pick what to do with all of them.", "info");
    static string Devices(int n) => n == 1 ? "1 device" : $"{n:N0} devices";

    void ClearPile() { _pile.Clear(); _pileLeft.Clear(); }

    void PileScan(string value, Found found)
    {
        if (found.Device is not { } d) { NotADevice(value, "Nothing was put on the list."); return; }
        if (_pile.Contains(d.Id)) { Say("ON THE LIST ALREADY", $"{d.Tagged} is on the list. {Devices(_pile.Count)} so far.", "warn"); return; }
        _pile.Add(d.Id); _pileLeft.Clear();
        Say($"{_pile.Count:N0}: {d.Asset}", $"{d.Tagged} is on the list. {d.Status}{(d.Holder == null ? "" : $", with {d.Holder}")}{(d.Cart == "" ? "" : $", in {d.Cart}")}.", "ok");
    }

    void AskPastePile() => AskForm("Paste a list", "Asset IDs or serial numbers, from a sheet or an email: one to a line, or with commas or spaces between them.", "Add these", [new("texts", "lines", "Asset IDs or serials", "", true)], f =>
    {
        var add = new List<Device>(); var no = new List<string>();
        foreach (var text in f["texts"].Split((char[])[' ', '\t', '\r', '\n', ',', ';'], StringSplitOptions.RemoveEmptyEntries).Distinct(StringComparer.OrdinalIgnoreCase))
            if (_st.Find(text).Device is { } d) add.Add(d); else no.Add($"{text} is not on any device here");
        OntoPile(add, no, "Nothing was added.");
    });

    /// <summary>The devices listed on another page become the list, as they are there: whatever was on it before is off it.</summary>
    public void Take(IReadOnlyList<long> ids)
    {
        if (Busy || SignInNeeded() || ItDoes()) return;
        Try("NOT PUT ON THE LIST", () =>
        {
            var found = _st.GetDevices(ids); var before = _pile.ToList();
            ClearPile();
            try { OntoPile(found, [], ""); } catch (RefusedException) { _pile.AddRange(before); throw; }
            if (before.Except(_pile).Count() is > 0 and var off) Banner = Banner with { Sub = $"{Banner.Sub} {Devices(off)} from the list before {(off == 1 ? "is" : "are")} off it." };
            if (Mode != ScanMode.Batch) { Mode = ScanMode.Batch; Drop(); }
        });
    }

    void OntoPile(List<Device> add, List<string> no, string otherwise)
    {
        var fresh = new List<long>(); var twice = 0;
        foreach (var d in add)
        {
            if (d.Asset == "") no.Add($"{d.Serial} has no asset tag now");
            else if (d.Type != WorkingOn) no.Add($"{d.Asset} is recorded as {d.Type}, and the station is working on {WorkingOn}");
            else if (_pile.Contains(d.Id) || fresh.Contains(d.Id)) twice++;
            else fresh.Add(d.Id);
        }
        var left = no.Count == 0 ? "" : $" {no.Count:N0} left out: {string.Join("; ", no.Take(3))}{(no.Count > 3 ? "; ..." : ".")}";
        if (fresh.Count == 0) throw new RefusedException($"{(twice > 0 ? "All of these are on the list already." : add.Count + no.Count == 0 ? "There is nothing there to add." : "None of these can go on the list.")}{left} {otherwise}".TrimEnd());
        _pile.AddRange(fresh); _pileLeft.Clear();
        Say($"BATCH: {Devices(_pile.Count)}", $"{Devices(fresh.Count)} added.{(twice == 0 ? "" : $" {twice:N0} {(twice == 1 ? "was" : "were")} on it already.")}{left}", no.Count == 0 ? "ok" : "warn");
    }

    /// <summary>A button on the Batch page. Id: the device it is for, or 0 for the whole list.</summary>
    void DoPile(long id, string action)
    {
        if (action == "remove") { if (_pile.Remove(id)) { _pileLeft.Remove(id); Say("OFF THE LIST", $"{_st.GetDevice(id).Tagged} is off the list. Nothing else about it changed. {Devices(_pile.Count)} left on it.", "info"); } return; }
        if (action == "clear") { ClearPile(); Say("BATCH", "The list is empty. Nothing about the devices changed.", "info"); return; }
        if (action == "paste") { AskPastePile(); return; }
        if (_pile.Count == 0) { Say("NOTHING ON THE LIST", "Scan devices onto the list first, or paste one.", "warn"); return; }
        var all = $"the {(_pile.Count == 1 ? "device" : $"{_pile.Count:N0} devices")} on the list";
        switch (action)
        {
            case "cartin":
                var carts = _st.Carts();
                if (carts.Count == 0) { Say("NO CARTS", "Add a cart first, on the Carts page.", "warn"); return; }
                AskForm("Put in a cart", $"Which cart do {all} go in? They take the next empty slots, in the order on the list.", "Next",
                    [new("value", "choice", "Cart", "", true, [.. carts.Select(c => new Option($"{c.Id}", $"{c.Name} ({c.Code}): {c.Slots - c.Filled} empty"))])], f => ConfirmPile("cartin", f["value"]));
                break;
            case "cartout": Try("NOT CHANGED", () => ConfirmPile("cartout", "")); break;
            case "school":
                AskForm("School", $"Which school are {all} for?", "Next", [new("value", "choice", "School", "", true, [.. Ideas(_st.Buildings()), new("-", "No school")])], f => ConfirmPile("school", f["value"] == "-" ? "" : f["value"]));
                break;
            case "type":
                AskForm("Device type", $"What are {all}? They are recorded as {WorkingOn}.", "Next", [new("value", "choice", "Type", "", true, Ideas(_st.Settings.DeviceTypes.Where(t => t != WorkingOn)))], f => ConfirmPile("type", f["value"]));
                break;
        }
    }

    /// <summary>Says what it would do, and to which it can't be done, before anything is.</summary>
    void ConfirmPile(string action, string value)
    {
        var plan = _st.PlanBatch(_pile, action, value);
        if (plan.Go.Count == 0) { _st.DoBatch(plan); return; }     // says why not
        var n = Devices(plan.Go.Count);
        var (title, text) = action switch
        {
            "cartin" => ($"Put {n} in {_st.GetCart(long.Parse(value)).Code}?", $"Put {n} in {_st.GetCart(long.Parse(value)).Name}, in the next empty slots?"),
            "cartout" => ($"Take {n} out?", $"Take {n} out of {(plan.Go.Count == 1 ? "its cart" : "their carts")}?"),
            "school" => ("Change the school?", plan.Value == "" ? $"Set {n} aside for no school?" : $"Set {n} aside for {plan.Value}?"),
            _ => ("Change the type?", $"Record {n} as {plan.Value}? {(plan.Go.Count == 1 ? "It goes" : "They go")} to the {plan.Value} list: pick {plan.Value} in Working on to see {(plan.Go.Count == 1 ? "it" : "them")}."),
        };
        AskYesNo(title, $"{text}{plan.Note}{(plan.Left.Count == 0 ? "" : $"\n\n{plan.Left.Count:N0} will be left as {(plan.Left.Count == 1 ? "it is" : "they are")}: {plan.LeftText}")}", "Yes, do it", () => Try("NOTHING DONE", () =>
        {
            var (r, done) = _st.DoBatch(plan);
            _pileLeft.Clear(); foreach (var (d, why) in done.Left) _pileLeft[d.Id] = why;
            Say(r);
        }), () => Say("Nothing done", "Nothing was changed. The list is as it was.", "idle"));
    }

    // ------------------------------------------------------------ the list of schools

    void AskSchool(long? id)
    {
        var s = id == null ? null : _st.GetSchool(id.Value);
        var ideas = _st.OuIdeas(s?.Ou ?? "");
        AskForm(s == null ? "Add a school" : $"Change {s.Name}", $"{(s == null ? "" : "With a new name, everything at this school goes by that name.\n\n")}The students in its OU are at this school. Without one, its front office gets no students.{(ideas.Count == 0 ? "" : " Where the students are in Google is below the OU: pick one, or type it.")}", "Save",
            [new("name", "text", "Name", s?.Name ?? "", true), new("ou", "text", "Its OU in Google, for example /Students/North Elementary", s?.Ou ?? "", false, Ideas(ideas)),
             new("grades", "lines", "Grades with an OU of their own (optional), one to a line: 3 = /Students/North Elementary/3rd Grade", s == null ? "" : string.Join('\n', s.Grades.Select(g => $"{g.Grade} = {g.Ou}"))),
             new("jamf", "text", "Its building in Jamf, if Jamf calls it something else (optional): iPads and Macs handed out here get that building", s?.Jamf ?? "", false)],
            f => { var here = s != null && TagBuilding == s.Name; var at = _st.Here; Say(_st.SaveSchool(id, f["name"], f["ou"], f["grades"], f["jamf"])); if (here) SetTagBuilding(_st.GetSchool(id!.Value).Name); SchoolsChanged(at); });
    }

    void AskRemoveSchool(long id)
    {
        var s = _st.GetSchool(id);
        var at = new[] { (s.Devices, "device"), (s.People, "person"), (s.Carts, "cart") }.Where(x => x.Item1 > 0).Select(x => $"{x.Item1:N0} {(x.Item1 == 1 ? x.Item2 : x.Item2 == "person" ? "people" : x.Item2 + "s")}").ToList();
        AskYesNo("Take it off the list?", $"Take {s.Name} off the list of schools? It can't be picked any more.{(at.Count == 0 ? "" : $"\n\n{string.Join(", ", at)} {(s.Devices + s.People + s.Carts == 1 ? "is" : "are")} at it. The records go on saying so until you change them.")}", "Yes, take it off",
            () => Try("NOT CHANGED", () => { var at = _st.Here; Say(_st.RemoveSchool(id)); SchoolsChanged(at); }), () => Say("Nothing done", $"{s.Name} is still in the list.", "idle"));
    }
}
