namespace Ats.Core;

/// <summary>A student or a member of staff.</summary>
public sealed record Person(long Id, string Key, string Name, bool Staff, string Info)
{
    public override string ToString() => $"{Name} ({Key})";
}

/// <summary>Who has a device now, and since when. Loan: it is lent, not theirs.</summary>
public sealed record Holder(long CheckoutId, string CheckoutKey, long PersonId, string PersonKey, string Name, bool Loan, string Since, string? Due)
{
    public override string ToString() => $"{Name} ({PersonKey})";
}

/// <summary>A device as it is now.</summary>
public sealed record Device(long Id, string Serial, string Asset, string Type, string Building, string Condition, string ConditionNote, string ConditionAt, string ConditionBy,
    bool Returned, string Flag, bool Loaner, Holder? Holder, string MissingSince, string Cart, string FollowUp, bool LabelNeeded, string TaggedAt, long? PoolOrder)
{
    public bool InService => Condition == "InService";

    /// <summary>The one word for it in the list (Update-RowItem).</summary>
    public string Status =>
        !InService ? Words.Condition(Condition)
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
}

/// <summary>What a scan was: a device this station has, an asset ID on nothing yet, or neither.</summary>
public sealed record Found(Device? Device, string UnusedAsset);

/// <summary>What happened, for the banner. Undo: the action's ID, when it can be undone.</summary>
public sealed record Result(string Main, string Sub, string Kind, string Undo = "");

/// <summary>Something that can't be done. The message is shown as it is.</summary>
public sealed class RefusedException(string message) : Exception(message);

/// <summary>An asset ID that isn't on a device.</summary>
public sealed record FreeId(string Asset, long PoolOrder, string Hold);

public sealed record TimelineEntry(string At, string Operator, string Text, string Note, bool Undone);
