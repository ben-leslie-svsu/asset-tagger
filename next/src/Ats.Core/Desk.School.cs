namespace Ats.Core;

/// <summary>Which school is being worked at, and what happens when a device from another one turns up.</summary>
public sealed partial class Desk
{
    /// <summary>
    /// Asked each time ATS opens, with the last one picked already. There is no way past it without a school. With only
    /// one in the list there is nothing to ask.
    /// </summary>
    public void Start()
    {
        var all = _st.Buildings();
        if (all.Count == 0 || Busy || (_st.Office && _st.Here != "")) return;
        if (all.Count == 1) { _st.WorkAt(all[0]); TagBuilding = all[0]; return; }
        // A tech who picked the schools they cover isn't asked again, on any computer.
        if (_st.TechCovers().Count > 0) { TagBuilding = _st.Here; return; }
        var last = _st.Here;
        AskForm("Which school are you at?", "Hand-outs, check-ins and changes are for this school's devices. You can still look up any device or person.", "Start",
            [new("school", "choice", "School", last, true, Ideas(all))], f => SetSchool(f["school"]));
        Ask = Ask! with { No = "" };
    }

    public void SetSchool(string name)
    {
        if (Busy || _st.Buildings().FirstOrDefault(b => b.Equals(name, StringComparison.OrdinalIgnoreCase)) is not { } school || (_st.Here != "" && ItDoes())) return;
        // One of the schools the tech covers: it is where new devices and carts go. Another one: they cover that one now.
        if (_st.TechCovers() is { Count: > 0 } covers)
        {
            if (!covers.Contains(school, StringComparer.OrdinalIgnoreCase)) { SetCovers([school]); return; }
            _st.WorkAt(school); TagBuilding = school; Reload = true;
            Say($"NEW DEVICES GO TO {school}", $"You still work at {_st.CoversText}. New devices and carts go to {school} unless you pick another.", "info");
            return;
        }
        _st.WorkAt(school); TagBuilding = school; _pileLeft.Clear();
        Drop();
        if (_st.Office) { Say("FRONT OFFICE", $"This is the front office of {school}. Scan a student's card, a loaner or a broken device.", "info"); return; }
        Say($"WORKING AT: {school}", $"Hand out and Check in take {school}'s devices, and the lists show those. A search still finds everything.", "info");
    }

    /// <summary>The schools the signed-in tech covers, kept with their sign-in.</summary>
    public void SetCovers(IReadOnlyList<string> schools)
    {
        if (Busy || ItDoes()) return;
        Try("NOT CHANGED", () =>
        {
            var r = _st.SetCovers(schools);
            TagBuilding = _st.Here; _pileLeft.Clear(); Drop(); Reload = true;
            Say(r);
        });
    }

    /// <summary>After the list of schools changed: the one being worked at may have gone.</summary>
    void SchoolsChanged(string was) { SetTagBuilding(TagBuilding); Reload = true; if (was != "" && _st.Here == "") Start(); }

    /// <summary>Again: what to do once it has been moved here, when something was being done with it.</summary>
    void ShowElsewhere(Device d, Action? again = null)
    {
        Select = "d" + d.Id;
        var who = d.Holder != null ? $"It is with {d.Holder}." : d.InService ? "Nobody has it." : $"It is {d.ConditionText}.";
        // Held (PLANS.md): its school is put right in SolarWinds first; ATS follows.
        var held = d.Held ? " It is held in ATS: it can't be handed out or lent until its site is put right in SolarWinds. The hold clears by itself when its panel shows SolarWinds has it here, or press Fixed in SolarWinds once it is." : "";
        Say(d.Held ? $"HELD: BELONGS TO {d.Building}" : $"BELONGS TO {d.Building}", $"{d.Tagged} belongs to {d.Building}, and this station is working at {_st.CoversText}. {who}{held} Nothing else was done.", d.Held ? "error" : "warn",
            new BannerButton(d.Held ? $"Fixed in SolarWinds: move to {_st.Here}" : $"Move to {_st.Here}", "main", () => MoveHere(d, again)),
            new BannerButton($"Keep in {d.Building}", "plain", () => Say($"KEPT IN {d.Building}", $"Nothing about {d.Asset} was changed. Open it in the list to see its details.{(HeldPerson is { } p ? $" Still holding {p}." : "")}", "info")));
    }

    void MoveHere(Device d, Action? again = null) => Try("NOT MOVED", () =>
    {
        var r = _st.MoveHere(d); var before = Banner.Id;
        Say(r);
        if (again == null) return;
        again();
        // A question that came up is asked over what was just said.
        if (Ask == null && Banner.Id > before + 1) Banner = Banner with { Sub = $"{d.Asset} belongs to {_st.Here} now. {Banner.Sub}" };
    });
}
