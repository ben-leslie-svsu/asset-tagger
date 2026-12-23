namespace Ats.Core;

/// <summary>
/// The tech's one scan desk (the Desk screen layout): scan a card or a device and ATS works out the job. F2 (hand out) and
/// F3 (check in) stay as the modes for bulk runs. The user's rules, from PLANS.md "one scan desk":
/// a student with no device, then a device: it is handed out. A device that somebody has: its details, and Check in is a
/// button (it asks why, as check-in does). An available device: its details; a known student's card while they are still
/// showing gets it. A loaner that is out comes back. A missing device is held for a decision, not marked found.
/// Where nothing was decided yet it does what Hand out does today.
/// </summary>
public sealed partial class Desk
{
    /// <summary>Check in was pressed on the desk: the next scan is who is returning the held device.</summary>
    bool _returning;

    void ShowAuto() =>
        Say("DESK", "Scan a student's card or a device: ATS works out what to do. A card then a device hands it out; a device on its own shows what it is and what can be done. F2 and F3 are for bulk hand-out and check-in.", "idle");

    void AutoScan(string value, Found found)
    {
        if (_returning && HeldDevice != null) { CheckInScan(value, found); return; }
        var person = _st.FindPerson(value);
        if (HeldDevice != null)
        {
            // An available device was showing: a card now gets it. Anything else lets it go. Run out: it closed.
            if (person == null || Expired()) Drop();
        }
        if (person != null || found.Device is not { } d || HeldPerson != null) { HandOutScan(value, found); return; }

        if (d.RepairId != null || d.Condition == "InRepair") ShowRepair(d);
        else if (d.Holder != null) Say($"ASSET {d.Asset}", $"{d.Tagged}, {d.Type}, with {d.Holder}. Nothing was changed. To check it in, press Check in.", "info", DeviceButtons(d));
        else if (d.InService && !d.Loaner && d.RepairId == null) ShowAvailable(d);
        else Say($"ASSET {d.Asset}", $"{d.Tagged}, {d.Type}: {(d.Loaner && d.InService ? "a loaner, in the pool" : d.ConditionText)}{(d.Cart == "" ? "" : $", in {d.Cart}")}. Nothing was changed.", d.InService ? "info" : "warn", DeviceButtons(d));
    }

    /// <summary>Its details, and it waits for a card: the next student scanned gets it.</summary>
    void ShowAvailable(Device d)
    {
        Hold(d);
        Say($"AVAILABLE {d.Asset}", $"{d.Tagged}, {d.Type}. Nobody has it{(d.Cart == "" ? "" : $": it is in {d.Cart}")}. To hand it out, scan the student's card now. Anything else carries on.", "info", DeviceButtons(d));
    }

    /// <summary>Marked missing, and here it is: kept aside until somebody decides. Nothing changes until then.</summary>
    void MissingScan(Device d)
    {
        Drop();
        Say($"MISSING {d.Asset}", $"{d.Tagged} was marked missing {Words.LocalTime(d.MissingSince).Split(' ')[0]}{(d.Holder == null ? "" : $" (with {d.Holder})")}. What now? Nothing was changed yet.", "error",
            new BannerButton("Found, back in service", "main", () => Try("NOT CHANGED", () =>
            {
                var r = _st.MarkFound(d, "found at the desk");
                var now = _st.GetDevice(d.Id);
                if (now.InService || now.Gone) Say(r);
                else Say(_st.SetCondition(now, "InService", "found at the desk"), before: r.Sub + " ");
            })),
            new BannerButton("Found, to repair", "plain", () => Try("NOT CHANGED", () => { Say(_st.MarkFound(d, "found at the desk")); AskRepair(d.Id, null, ""); })),
            new BannerButton("Keep missing, hold it aside", "plain", () => Say("HELD ASIDE", $"{d.Asset} is still marked missing. Put it somewhere safe for a decision. Scan the next card or device.", "warn")),
            new BannerButton("Cancel", "plain", Cancel));
    }

    /// <summary>In repair: what is wrong and where it stands, and what can be done. It is never handed out from here.</summary>
    void ShowRepair(Device d)
    {
        Drop();
        if (_st.OpenRepair(d) is not { } r) { Say($"IN REPAIR {d.Asset}", $"{d.Tagged} is marked in repair, with no repair on record. It can't be handed out. Nothing was changed.", "warn", DeviceButtons(d)); return; }
        var who = r.PersonId == null ? "" : $" It is {r.Who}'s{(r.LoanerOut ? $"; they have loaner {r.Loaner}" : "")}.";
        var ticket = r.Ticket == "" ? "" : $" Ticket #{r.Ticket}.";
        if (r.State == "Ready") { Say($"READY FOR PICKUP {d.Asset}", $"{d.Tagged} is repaired ({r.Problem}).{who}{ticket} Nothing was changed.", "info", DeviceButtons(d)); return; }
        BannerButton[] ready = r.PersonId != null && d.Holder == null ? [new("Ready for pickup", "main", () => FinishRepair(r.Id, "hold"))] : [];
        Say($"IN REPAIR {d.Asset}", $"{d.Tagged}: {r.Problem}, in repair {r.Days(_st.Now)} {(r.Days(_st.Now) == 1 ? "day" : "days")}.{who}{ticket} It can't be handed out. Nothing was changed.", "warn", [.. ready, .. DeviceButtons(d).Where(b => b.Text != "Ready for pickup")]);
    }
}
