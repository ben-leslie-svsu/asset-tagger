namespace Ats.Core;

/// <summary>A student or a member of staff.</summary>
public sealed record Person(long Id, string Key, string Name, bool Staff, string Info, string Ou = "")
{
    public override string ToString() => $"{Name} ({Key})";
}

/// <summary>Who has a device now, and since when. Loan: it is lent, not theirs.</summary>
/// <summary>FromId and From: a temp loaner, a student's own device lent to this one; it goes back to them (From is "Name (ID)").</summary>
public sealed record Holder(long CheckoutId, string CheckoutKey, long PersonId, string PersonKey, string Name, bool Loan, string Since, string? Due, long? FromId = null, string From = "")
{
    /// <summary>The PersonKey of someone the old records had no ID for.</summary>
    public const string NoId = "no ID";
    public override string ToString() => $"{Name} ({PersonKey})";
}

/// <summary>A device as it is now.</summary>
public sealed record Device(long Id, string Serial, string Asset, string Type, string Building, string Condition, string ConditionNote, string ConditionAt, string ConditionBy,
    bool Returned, string Flag, bool Loaner, Holder? Holder, string MissingSince, string Cart, string FollowUp, bool LabelNeeded, string TaggedAt, long? PoolOrder, long? RepairId = null, string HoldNote = "")
{
    public bool InService => Condition == "InService";

    /// <summary>The one word for it in the list (Update-RowItem).</summary>
    public string Status =>
        HoldNote != "" ? "Held"
        : !InService ? (LostOrStolen == "lost" ? "Lost" : Words.Condition(Condition))
        : FollowUp != "" ? "Check import"
        : MissingSince != "" ? "Missing"
        : Holder is { Loan: true } ? "On loan"
        : Holder != null ? "Assigned"
        : Loaner ? "Loaner"
        : Cart != "" ? "In cart"
        : "Available";

    /// <summary>Broken: cracked screen.</summary>
    public string ConditionText => Words.Condition(Condition) + (ConditionNote.Trim() == "" ? "" : $": {ConditionNote.Trim()}");
    public string Tagged => $"{Asset} (serial {Serial})";
    public bool Gone => Condition is "Lost" or "Stolen";
    /// <summary>Held in ATS (its own status, never sent out): it can't be handed out or lent until the hold is cleared.</summary>
    public bool Held => HoldNote != "";
    /// <summary>ATS keeps a lost device as Stolen, with a note that starts "Lost:".</summary>
    public string LostOrStolen => Condition == "Lost" || (Condition == "Stolen" && ConditionNote.StartsWith("Lost:", StringComparison.OrdinalIgnoreCase)) ? "lost" : Condition == "Stolen" ? "stolen" : "";
}

/// <summary>A repair, open or finished. Person: whose device it is. LoanerOut: they still have the one lent meanwhile.</summary>
public sealed record Repair(long Id, long DeviceId, string Asset, string Serial, long? PersonId, string PersonKey, string PersonName, string Problem, string Ticket,
    long? LoanerId, string Loaner, bool LoanerOut, bool Warranty, string Opened, string OpenedBy, string Ready, string Closed, string Outcome, string Building = "")
{
    public bool Open => Closed == "";
    /// <summary>Open with an outcome: it can't be repaired, and waits for its student to be given a new device.</summary>
    public string State => !Open || Outcome != "" ? Outcome : Ready != "" ? "Ready" : "In repair";
    public string Who => PersonId == null ? "" : PersonName == "" ? $"({PersonKey})" : $"{PersonName} ({PersonKey})";
    public int Days(DateTimeOffset now) => Words.Parse(Opened) is { } from ? (int)Math.Floor(((Words.Parse(Closed) ?? now) - from).TotalDays) : 0;
}

/// <summary>A barcode ATS didn't know, scanned at the desk: on hold until it is checked in SolarWinds and ATS knows it.</summary>
public sealed record HeldBarcode(long Id, string Barcode, string At, string By);

/// <summary>A device an old list only half knows: a serial, or an asset ID, but not both. Student: who the list has it with.</summary>
public sealed record OldEntry(long Id, string Asset, string Serial, string StudentId, string StudentName, string StudentText)
{
    /// <summary>" for Jane Doe (1234)", or "".</summary>
    public string For => StudentId != "" ? $" for {(StudentName == "" ? StudentId : $"{StudentName} ({StudentId})")}" : StudentText != "" ? $" for '{StudentText}'" : "";
}

/// <summary>Somebody in the People list, and what they have.</summary>
public sealed record PersonRow(long Id, string Key, string Name, bool Staff, bool Active, string Grade, string Homeroom, string Building, string Devices, string Loaner, string NoDevice)
{
    public string Status => !Active ? "Left with a device" : Devices != "" ? "Has a device" : Staff ? "No device" : NoDevice != "" ? "Doesn't need one" : "Needs a device";
}

/// <summary>One time somebody had a device.</summary>
/// <param name="EndNote">What was noted when it came back (Note has the hand-out's note too).</param>
public sealed record HadDevice(long DeviceId, string Asset, string Serial, bool Loan, string From, string FromBy, string To, string ToBy, string Note, string Reason, string EndNote = "");

public sealed record MaintenanceEntry(long Id, string At, string Type, string Operator, string Note, string Ticket);

/// <summary>What a scan was: a device this station has, an asset ID on nothing yet, or neither.</summary>
public sealed record Found(Device? Device, string UnusedAsset);

/// <summary>What happened, for the banner. Undo: the action's ID, when it can be undone.</summary>
public sealed record Result(string Main, string Sub, string Kind, string Undo = "");

/// <summary>Something that can't be done. The message is shown as it is.</summary>
public class RefusedException(string message) : Exception(message);

/// <summary>An asset ID that isn't on a device.</summary>
public sealed record FreeId(string Asset, long PoolOrder, string Hold);

public sealed record TimelineEntry(string At, string Operator, string Text, string Note, bool Undone);
