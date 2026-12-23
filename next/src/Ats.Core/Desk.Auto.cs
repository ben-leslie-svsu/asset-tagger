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

        if (d.Holder != null) Say($"ASSET {d.Asset}", $"{d.Tagged}, {d.Type}, with {d.Holder}. Nothing was changed. To check it in, press Check in.", "info", DeviceButtons(d));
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
        Say($"MISSING {d.Asset}", $"{d.Tagged} was marked missing {Words.LocalTime(d.MissingSince).Split(' ')[0]}{(d.Holder == null ? "" : $" (with {d.Holder})")}. Hold it aside for now: nothing was changed. Found takes it off the missing list.", "error",
            new BannerButton("Found", "main", () => Do(d.Id, "found")),
            new BannerButton("Hold it aside", "plain", () => Say("HELD ASIDE", $"{d.Asset} is still marked missing. Put it somewhere safe for a decision. Scan the next card or device.", "warn")));
    }
}
