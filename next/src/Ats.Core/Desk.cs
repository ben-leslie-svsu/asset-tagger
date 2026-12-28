using System.Globalization;
using System.Text.RegularExpressions;

namespace Ats.Core;

/// <summary>Look: Manage's look-up, where a scan only shows what it found.</summary>
/// <summary>Auto is the tech's one scan desk (Desk.Auto.cs); Desk is the front office's.</summary>
public enum ScanMode { HandOut, CheckIn, Tag, Cart, Collect, Audit, Recycle, Batch, Desk, Look, Auto }

/// <summary>A button on the banner. Style: main, plain or danger.</summary>
public sealed record BannerButton(string Text, string Style, Action Run);

/// <summary>What the last scan or button did. Kind: info, ok, warn, error or idle.</summary>
public sealed record Banner(int Id, string Main, string Sub, string Kind, IReadOnlyList<BannerButton> Buttons);

/// <summary>Something to pick in a form. When: only while another field has this value ("kind=lost").</summary>
public sealed record Option(string Value, string Text, string When = "");

/// <summary>
/// A box in a form. Kind: text (its options are ideas to pick), digits, scan (a barcode may go in it), choice (one of
/// its options), pin (not shown), many (some of its options, one to a line), lines (a longer text), check, or when (a date and time on this PC, "2026-12-21T15:30").
/// </summary>
public sealed record Field(string Name, string Kind, string Label, string Value = "", bool Required = false, IReadOnlyList<Option>? Options = null);

/// <summary>
/// A question that has to be answered before anything else. Kind: yesno, reason (pick or type one), retype, or form.
/// Then gets the answer; null is No, Cancel or Skip. A form that is refused comes back with what was filled in and Error.
/// </summary>
public sealed record Ask(int Id, string Kind, string Title, string Text, string Yes, string No, bool Required, IReadOnlyList<string> Suggestions, Action<string?> Then,
    IReadOnlyList<Field>? Fields = null, Action<Form>? ThenForm = null, string Error = "");

/// <summary>A form as it was filled in. Typed: the names of the scan boxes that were keyed by hand.</summary>
public sealed class Form(IReadOnlyDictionary<string, string> values, IReadOnlyList<string> typed)
{
    public string this[string name] => values.GetValueOrDefault(name)?.Trim() ?? "";
    public bool Typed(string name) => typed.Contains(name);
}

/// <summary>Something that can be done with a device. Main: offered first. More: under More. Danger: hard to take back, set apart.</summary>
public sealed record DeskAction(string Name, string Text, bool Main = false, bool More = false, bool Danger = false);

public sealed record DupLock(Person Person, Device New, Device Old, TimeSpan Ago, DateTimeOffset Until);

/// <summary>
/// The scan desk: which mode it is in, who or what it is holding, and what a scan means because of that. The screen
/// shows what this says and sends back scans, clicks and answers; it decides nothing itself. Follows ATS's
/// 12-Scanning.ps1, 12b-DupGuard.ps1 and 14-Tagging.ps1, in the same words.
/// </summary>
public sealed partial class Desk
{
    readonly Station _st;
    readonly List<(string Id, string What)> _undo = [];
    int _next = 1;
    Person? _expiredPerson; Device? _expiredDevice;
    DateTimeOffset _heldAt;
    (OldEntry Entry, DateTimeOffset At)? _link, _looked;
    const int OldHoldSeconds = 120;

    public ScanMode Mode { get; private set; } = ScanMode.HandOut;
    public Banner Banner { get; private set; } = null!;
    public Ask? Ask { get; private set; }
    public DupLock? Lock { get; private set; }
    public Person? HeldPerson { get; private set; }
    public Device? HeldDevice { get; private set; }
    public bool BulkSwap { get; private set; }
    /// <summary>Bulk swap counts only in Hand out, where its switch shows; the tech's desk always asks.</summary>
    bool Bulk => BulkSwap && Mode == ScanMode.HandOut;
    public bool BulkReturn { get; private set; }
    public int BulkReturnCount { get; private set; }
    public string Batch { get; private set; } = "";
    public string TagType { get; private set; }
    public string TagBuilding { get; private set; } = "";
    /// <summary>The cart being filled or counted.</summary>
    public long? Cart { get; private set; }
    /// <summary>The slot the next device goes in. 0: the lowest empty one.</summary>
    public int Slot { get; private set; }
    /// <summary>What has been scanned in a count, or null when the cart isn't being counted.</summary>
    public IReadOnlyCollection<long>? Counted => _counted;
    public IReadOnlyList<string> CountedUnknown => _unknown;
    HashSet<long>? _counted; readonly List<string> _unknown = [];

    /// <summary>New loans are due at the end of the day. Otherwise they have no due date.</summary>
    public bool LoansDue { get; private set; }
    public string WorkingOn => _st.Settings.WorkingType;
    /// <summary>An old label waiting for its device's serial.</summary>
    public OldEntry? Linking => _link is { } l && (_st.Now - l.At).TotalSeconds <= OldHoldSeconds ? l.Entry : null;
    public int SecondsLinkLeft => _link is { } l ? Math.Max(0, (int)Math.Ceiling((l.At.AddSeconds(OldHoldSeconds) - _st.Now).TotalSeconds)) : 0;
    /// <summary>The row to show in the list.</summary>
    public string Select { get; private set; } = "";
    /// <summary>Goes up each time a scan is refused by the lock, so the screen sounds the alarm again.</summary>
    public int Alarms { get; private set; }
    /// <summary>What was typed, to put back in the box: it fits several people.</summary>
    public string KeepText { get; private set; } = "";
    /// <summary>Scans thrown away because a question was open.</summary>
    public int Ignored { get; private set; }
    public string LastUndo => _undo.Count == 0 ? "" : _undo[^1].What;
    public int SecondsHeldLeft => (HeldPerson != null || HeldDevice != null) && _st.Settings.StudentHoldSeconds > 0
        ? Math.Max(0, (int)Math.Ceiling((_heldAt.AddSeconds(_st.Settings.StudentHoldSeconds) - _st.Now).TotalSeconds)) : 0;
    public int LockSecondsLeft => Lock == null ? 0 : Math.Max(0, (int)Math.Ceiling((Lock.Until - _st.Now).TotalSeconds));

    public Desk(Station station)
    {
        _st = station;
        TagType = station.Settings.WorkingType;
        if (station.Office) Mode = ScanMode.Desk;
        station.WhenRenewed = Renewed;
        ShowMode();
    }

    /// <summary>Everything may be different now: the screen reads it all again.</summary>
    public bool Reload { get; set; }
    /// <summary>The device just tagged, for its label to be printed. Whoever prints it clears it.</summary>
    public long? JustTagged { get; set; }
    /// <summary>The student just handed a device, for their name label to be printed (Student label on). Whoever prints it clears it.</summary>
    public NameLabel? JustHandedOut { get; set; }

    /// <summary>How printing the student label after a hand-out went. The hand-out stands either way; only a failure is said.</summary>
    public void NameLabelOutcome(string error)
    {
        if (error != "") Say("STUDENT LABEL NOT PRINTED", $"{error} The hand-out itself is recorded. Print the label again from People, Print name labels.", "warn");
    }

    /// <summary>Student label on the top row: saved, so it stays until turned off.</summary>
    public void SetNameLabel(bool on)
    {
        if (Busy || SignInNeeded() || ItDoes()) return;
        Try("NOT CHANGED", () =>
        {
            _st.SaveSettings(new Dictionary<string, string> { ["NameLabelAtHandOut"] = on ? "true" : "false" });
            Say(on ? "STUDENT LABELS ON" : "STUDENT LABELS OFF", on
                ? $"Each hand-out prints the student's label on the Brother ({Path.GetFileNameWithoutExtension(_st.Settings.NameLabelTemplate)}). It stays on until you turn it off."
                : "Hand-outs no longer print a student label. People, Print name labels still prints one.", "ok");
        });
    }

    /// <summary>The student label size on the top row: the name label template, saved.</summary>
    public void SetNameLabelTemplate(string path)
    {
        if (Busy || SignInNeeded() || ItDoes()) return;
        Try("NOT CHANGED", () =>
        {
            _st.SaveSettings(new Dictionary<string, string> { ["NameLabelTemplate"] = path });
            Say("STUDENT LABEL SIZE", $"Student labels now print with {Path.GetFileNameWithoutExtension(path)}. Load that tape in the Brother.", "ok");
        });
    }

    /// <summary>How printing a label went: a device's label, or a test one (id 0).</summary>
    public void LabelOutcome(long id, int copies, string error)
    {
        if (error != "") { Say("LABEL NOT PRINTED", error, "error"); return; }
        if (id == 0) { Say("TEST LABEL PRINTED", $"{(copies == 1 ? "A test label was" : $"{copies} test labels were")} sent to the printer.", "ok"); return; }
        Try("LABEL NOT RECORDED", () => Say(_st.LabelPrinted(id, copies)));
    }

    /// <summary>Brings a list in, if it would still do what the screen said.</summary>
    public void Import(ListPlan plan, string shown)
    {
        if (Busy || SignInNeeded() || ItDoes()) return;
        if (plan.Text != shown) { Say("LOOK AGAIN", "The records have changed since this was shown. Nothing was imported. Check what it says now, then import.", "warn"); return; }
        Try("NOT IMPORTED", () => { var r = plan.Apply(); Drop(); Say(r); Reload = true; });
    }

    public void BackUpNow()
    {
        if (Busy) return;
        try { _st.Backup(true); Say("BACKED UP", "A copy of all the records is in the backups folder, beside the database.", "ok"); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or Microsoft.Data.Sqlite.SqliteException) { Say("NOT BACKED UP", $"{e.Message} The records themselves are fine.", "error"); }
    }

    public void AskRestore(string name)
    {
        if (Busy || SignInNeeded() || ItDoes() || _st.Backups().FirstOrDefault(b => b.Name == name) is not { } b) return;
        var when = b.When.ToString("yyyy-MM-dd h:mm tt", CultureInfo.InvariantCulture);
        AskYesNo("Put the records back?", $"Everything goes back to how it was at {when}. All that was done after that is gone from the records: hand-outs, check-ins, repairs, everything.\n\nHow things are now is backed up first, so you can change your mind.", "Yes, put them back", () => Try("NOT PUT BACK", () =>
        {
            var r = _st.Restore(name);
            // What was waiting, and what could be undone, belongs to records that are gone.
            MatchMode(); TagType = _st.Settings.WorkingType; TagBuilding = _st.Here;
            Say(r); Reload = true;
            if (_st.Here == "") Start();
        }), () => Say("Ready", "Nothing was put back.", "idle"));
    }

    // ------------------------------------------------------------ the banner and questions

    void Say(string main, string sub, string kind, params BannerButton[] buttons) => Banner = new(_next++, main, sub.Trim(), kind, buttons);

    void Say(Result r, string before = "", string after = "", params BannerButton[] buttons)
    {
        if (r.Undo != "") _undo.Add((r.Undo, r.Main));
        Say(r.Main, before + r.Sub + after, r.Kind, [.. r.Undo == "" ? [] : new[] { new BannerButton("Undo", "main", () => UndoAction(r.Undo)) }, .. buttons]);
    }

    void AskFor(string kind, string title, string text, string yes, string no, Action<string?> then, bool required = false, IReadOnlyList<string>? suggestions = null) =>
        (Ignored, Ask) = (0, new(_next++, kind, title, text, yes, no, required, suggestions ?? [], then));

    void AskYesNo(string title, string text, string yes, Action then, Action no) => AskFor("yesno", title, text, yes, "No", a => { if (a != null) then(); else no(); });

    void AskReason(string title, string text, string button, string[] suggestions, Action<string> then) =>
        AskFor("reason", title, text, button, "Cancel", a => { if (a != null) Try("NOT CHANGED", () => then(a)); }, true, suggestions);

    void AskForm(string title, string text, string button, IReadOnlyList<Field> fields, Action<Form> then, string no = "Cancel") =>
        (Ignored, Ask) = (0, new(_next++, "form", title, text, button, no, true, [], _ => { }, fields, then));

    /// <summary>A form's answer. When something in it is refused nothing was changed, so it stays up and says why.</summary>
    public void Fill(int id, IReadOnlyDictionary<string, string> values, IReadOnlyList<string> typed)
    {
        if (Ask is not { ThenForm: { } then } q || q.Id != id) return;
        var form = new Form(values, typed);
        Ask = null;
        try
        {
            if (q.Fields!.FirstOrDefault(f => f.Required && form[f.Name] == "") is { } empty) throw new RefusedException($"{empty.Label}: this is needed.");
            then(form);
        }
        catch (RefusedException e) { Ask = q with { Id = _next++, Error = e.Message, Fields = [.. q.Fields!.Select(f => f with { Value = form[f.Name] })] }; }
    }

    /// <summary>Runs a change; when it is refused, says why.</summary>
    void Try(string title, Action change, string after = "")
    {
        try { change(); }
        catch (ElsewhereException e) { ShowElsewhere(e.Device); }
        catch (RefusedException e) { Say(title, e.Message + after, "error"); }
    }

    static IReadOnlyList<Option> Ideas(IEnumerable<string> texts, string when = "") => [.. texts.Select(t => new Option(t, t, when))];

    static DateTime? When(string value) => value == "" ? null
        : DateTime.TryParse(value, CultureInfo.InvariantCulture, DateTimeStyles.AssumeLocal, out var d) ? d : throw new RefusedException($"'{value}' is not a date and time.");

    /// <summary>The answer to the question on the screen. An old answer, or an empty one that is required, does nothing.</summary>
    public void Answer(int id, string? value)
    {
        if (Ask is not { } q || q.Id != id) return;
        value = value?.Trim();
        if (value == "") { if (q.Required) return; value = null; }
        if ((q.ThenForm != null && value != null) || (q.No == "" && value == null)) return;
        Ask = null;
        q.Then(value);
    }

    /// <summary>A button on the banner. One from a banner that has gone does nothing.</summary>
    public void Press(int bannerId, int button)
    {
        if (Ask != null || Banner.Id != bannerId || button < 0 || button >= Banner.Buttons.Count) return;
        if (Lock != null && LockSecondsLeft > 0) return;
        Banner.Buttons[button].Run();
    }

    /// <summary>Something broke while saving. Nothing of that action was kept.</summary>
    public void Failed(string message)
    {
        Ask = null; Lock = null; Drop();
        Say("NOT SAVED", $"{message} That action was not saved. Check the device in the list, then scan again.", "error");
    }

    // ------------------------------------------------------------ modes and options

    /// <summary>Nothing else can be done while a question or the duplicate lock is waiting.</summary>
    bool Busy => Ask != null || Lock != null;

    public void SetMode(ScanMode mode)
    {
        if (Busy) return;
        Mode = _st.Office ? ScanMode.Desk : mode == ScanMode.Desk ? ScanMode.HandOut : mode;
        Drop(); Slot = 0;   // a cart slot picked before is for that cart only
        ShowMode();
    }

    void ShowMode()
    {
        if (Mode == ScanMode.Auto) ShowAuto();
        else if (Mode == ScanMode.HandOut)
            Say("HAND OUT", "Scan a student's card, then the asset tag (or serial) of their device. One device per student."
                + (BulkSwap ? " Bulk swap is on: a student's old device is checked off them without asking, and marked not returned." : "")
                + (_st.People.Count == 0 ? " There is no student list yet: import the station's records again." : ""), BulkSwap ? "warn" : _st.People.Count == 0 ? "info" : "idle");
        else if (Mode == ScanMode.CheckIn && BulkReturn)
            Say("BULK RETURN", "Scan each device coming back. The student isn't scanned, so nobody checks that it is the right one. Turn it off for normal check-in.", "warn");
        else if (Mode == ScanMode.CheckIn)
            Say("CHECK IN", "Scan or type the asset tag (or serial) of the device being returned, then the card, ID or name of the student returning it. It is checked in only if that student has it.", "idle");
        else if (Mode == ScanMode.Cart)
        {
            // Coming back to a count, it goes on.
            if (Cart is not { } id) CartsBanner();
            else if (_counted != null) Say($"COUNTING {_st.GetCart(id).Code}", $"{_counted.Count} scanned so far. Scan the rest, then choose Finish count.", "info", CountButtons());
            else OpenCart(id);
        }
        else if (Mode == ScanMode.Desk) Say("FRONT OFFICE", "To lend: scan the student's card, then a loaner. To take one back: scan the loaner on its own. A broken device: scan it on its own to send it for repair.", "idle");
        else if (Mode == ScanMode.Collect) ShowCollection();
        else if (Mode == ScanMode.Audit) ShowAudit();
        else if (Mode == ScanMode.Recycle) ShowRecycle();
        else if (Mode == ScanMode.Batch) ShowPile();
        else if (Mode == ScanMode.Look) Say("LOOK UP", "Scan or type an asset tag, a serial, a student's card or a name. It opens over the list. A scan here changes nothing.", "idle");
        else Say("TAG NEW DEVICES", "Scan the serial number on each box. It gets the next asset ID. No label prints yet: each one is listed as needing a label.", "idle");
    }

    public void SetBulkSwap(bool on) { if (Busy) return; BulkSwap = on; ShowMode(); }
    public void SetBulkReturn(bool on) { if (Busy) return; BulkReturn = on; BulkReturnCount = 0; Drop(); ShowMode(); }
    public void SetLoansDue(bool on) => LoansDue = on;

    /// <summary>One type at a time in Hand out and Check in, so Chromebooks and iPads are never mixed. Tagging follows it.</summary>
    public void SetWorkingOn(string type)
    {
        if (Busy || _st.Settings.DeviceTypes.FirstOrDefault(t => t.Equals(type, StringComparison.OrdinalIgnoreCase)) is not { } t || t == WorkingOn || SignInNeeded() || ItDoes()) return;
        _st.Settings.WorkingType = TagType = t;
        Drop();
        Say($"WORKING ON: {t.ToUpperInvariant()}", $"Hand out and Check in now take {t} devices only, and the list shows those. A scan of another type does nothing.", "info");
    }

    public void SetBatch(string text) => Batch = Words.Clean(text);
    public void SetTagType(string type) { if (_st.Settings.DeviceTypes.FirstOrDefault(t => t.Equals(type, StringComparison.OrdinalIgnoreCase)) is { } t) TagType = t; }
    public void SetTagBuilding(string name) => TagBuilding = _st.Buildings().FirstOrDefault(b => b.Equals(name, StringComparison.OrdinalIgnoreCase)) ?? "";

    public void SetSerialMustContain(string text)
    {
        if (Busy) return;
        var tidy = string.Join(", ", text.Split([',', ';'], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries));
        if (tidy == _st.Settings.SerialMustContain || SignInNeeded() || ItDoes()) return;
        _st.Settings.SerialMustContain = tidy;
        Say("Ready", tidy == "" ? "Any serial is accepted." : $"Only serials containing {Qualifiers} will be tagged.", "idle");
    }

    string Qualifiers => string.Join(" or ", _st.Settings.SerialQualifiers.Select(q => $"'{q}'"));

    // ------------------------------------------------------------ who or what is waiting

    void Hold(Person p) { (HeldPerson, HeldDevice, _heldAt) = (p, null, _st.Now); }
    void Hold(Device d) { (HeldDevice, HeldPerson, _heldAt) = (d, null, _st.Now); _returning = false; }   // a check-in waiting for its student is set again after this, where it is one
    void Drop() { HeldPerson = null; HeldDevice = null; _link = null; _looked = null; Label = null; _loan = null; _returning = false; }

    /// <summary>True when the hold had run out: it is dropped, and this scan does nothing, because it may not belong with it.</summary>
    bool Expired()
    {
        if ((HeldPerson == null && HeldDevice == null) || _st.Settings.StudentHoldSeconds <= 0 || (_st.Now - _heldAt).TotalSeconds <= _st.Settings.StudentHoldSeconds) return false;
        (_expiredPerson, _expiredDevice) = (HeldPerson, HeldDevice);
        Drop();
        return true;
    }

    /// <summary>Esc.</summary>
    public void Cancel()
    {
        if (Lock != null) return;
        if (Ask is { } q) { Answer(q.Id, null); return; }
        if (Slot != 0) { PickSlot(Slot); return; }
        if (Label is { } label) { Label = null; Say("AUDIT", $"Label {label.Asset} dropped. Scan an asset tag.", "info"); return; }
        if (Linking is { } old) { Drop(); Say("TAG NEW DEVICES", $"{old.Asset} was not linked. Scan the next box.", "idle"); return; }
        if (_loan is { } l) { Drop(); Say("FRONT OFFICE", $"{l.Loaner.Asset} was not lent to {l.Person.Name}. Scan the next card or device.", "info"); }
        else if (Mode == ScanMode.Desk && (HeldPerson != null || HeldDevice != null)) { var was = HeldPerson?.ToString() ?? HeldDevice!.Asset; Drop(); Say("FRONT OFFICE", $"No longer holding {was}. Scan the next card or device.", "info"); }
        else if (HeldPerson is { } p) { Drop(); Say(Mode == ScanMode.Auto ? "DESK" : "HAND OUT", $"No longer holding {p}. Scan the next {(Mode == ScanMode.Auto ? "card or device" : "student's card")}.", "info"); }
        else if (HeldDevice is { } d)
        {
            var wasReturning = _returning;
            Drop();
            if (Mode == ScanMode.Auto) Say("DESK", $"{(wasReturning ? $"{d.Asset} was not checked in." : $"Done with {d.Asset}.")} Scan the next card or device.", "info");
            else if (Mode == ScanMode.CheckIn) Say("CHECK IN", $"{d.Asset} was not checked in. Scan the next device.", "info");
            else Say("HAND OUT", $"{d.Asset} was not handed out. Scan the next student's card.", "info");
        }
    }

    // ------------------------------------------------------------ undo

    void UndoAction(string id, string why = "")
    {
        if (Busy) return;
        var was = _st.Here;
        try
        {
            var r = _st.Undo(id, why);
            _undo.RemoveAll(u => u.Id == id);
            Drop(); _pileLeft.Clear();
            Say(r);
            if (_st.SchoolsUndone) SchoolsChanged(was);
        }
        catch (RefusedException e) { _undo.RemoveAll(u => u.Id == id); Say("CAN'T UNDO", e.Message, "error"); }
    }

    /// <summary>One of the last steps on the desk's Just done list. Refused when something since changed the same device or person.</summary>
    public void UndoStep(string id)
    {
        if (Busy || SignInNeeded()) return;
        UndoAction(id);
    }

    /// <summary>The newest thing done since the program started that isn't undone yet.</summary>
    public void UndoLast()
    {
        if (Busy || SignInNeeded()) return;
        if (_undo.Count == 0) Say("NOTHING TO UNDO", "Nothing has been done here since the program was opened.", "warn");
        else UndoAction(_undo[^1].Id);
    }

    // ------------------------------------------------------------ a scan

    /// <param name="typed">Keyed in by hand, going by the gaps between the keys.</param>
    public void Scan(string raw, bool typed)
    {
        if (Lock != null) { Alarms++; ShowLock(" A scan was refused."); return; }
        if (Ask != null) { Ignored++; return; }
        KeepText = "";
        var text = Words.Clean(raw);
        if (text == "" || SignInNeeded()) return;
        if (_st.FindCart(text) is { } cart && (Mode == ScanMode.Cart || text.StartsWith(Station.CartPrefix, StringComparison.OrdinalIgnoreCase)))
        {
            if (Mode == ScanMode.Cart) OpenCart(cart.Id);
            else Say($"CART {cart.Code}", $"That is the label of {cart.Name}. Nothing was done.{(_st.Office ? Waiting : "")}", "warn", _st.Office ? LoanButtons() : [new BannerButton("Open this cart", "main", () => OpenCart(cart.Id))]);
            return;
        }
        // An audit looks at a device as it is: a missing one isn't marked found.
        if (Mode == ScanMode.Audit) { AuditScan(text); return; }
        if (Mode is ScanMode.HandOut or ScanMode.CheckIn or ScanMode.Desk or ScanMode.Look or ScanMode.Auto)
        {
            var who = _st.FindPerson(text) == null ? _st.MatchPeople(text) : [];
            if (who.Count == 1) text = who[0].Key;
            else if (who.Count > 1)
            {
                KeepText = text;
                Say("WHICH STUDENT?", $"'{text}' fits {who.Count} people: {string.Join("; ", who.Take(4))}{(who.Count > 4 ? "; ..." : "")}. Keep typing, or pick one from the list under the box.", "warn", ExceptionButtons(text));
                return;
            }
            else if (!text.Any(char.IsAsciiDigit) && text.Length >= 2 && _st.People.Count > 0 && _st.FindPerson(text) == null && _st.Find(text) is { Device: null, UnusedAsset: "" })
            {
                var waiting = (Mode == ScanMode.CheckIn || Mode == ScanMode.Auto && _returning) && HeldDevice != null && !Expired() ? $" {HeldDevice.Asset} is still waiting: use Exception to check it in anyway (it will be flagged red)." : "";
                Say("NO SUCH STUDENT", $"Nobody on the student or staff list has a name starting '{text}'. Check the spelling, or scan their card. Nothing was done.{waiting}", "error", ExceptionButtons($"'{text}' (not on the list)"));
                return;
            }
        }
        var value = Words.CleanSerial(text, _st.Settings);
        if (value == "") return;

        var found = _st.Find(value);
        if (found.Device is { } d)
        {
            Select = "d" + d.Id;
            if (d.Held) d = _st.SettleHold(d);
            if (d.Gone) { ShowStolen(d); return; }
            if (Mode == ScanMode.Desk) { DeskDevice(d); return; }
            // The tech's desk: a missing device is held for a decision, not marked found.
            if (Mode == ScanMode.Auto && d.MissingSince != "" && !(_returning && HeldDevice?.Id == d.Id)) { MissingScan(d); return; }
            var turnedUp = d.MissingSince == "" ? null : _st.MarkFound(d, "scanned"); var before = turnedUp == null ? "" : turnedUp.Sub + " ";
            if (before != "") d = _st.GetDevice(d.Id);
            if (Mode == ScanMode.Look) { Say(d.Asset == "" ? d.Serial : $"ASSET {d.Asset}", $"{before}{d.Type}{(d.Holder is { } h ? $", with {h.Name}" : "")}. It is open over the list.{(before == "" ? " Nothing was changed." : "")}", before == "" ? "info" : "warn"); return; }
            // Tagging and Batch only show or list it, and so does a count.
            if (_st.AtOther(d) && (Mode is ScanMode.HandOut or ScanMode.CheckIn or ScanMode.Auto || Mode == ScanMode.Cart && Cart != null && _counted == null || Mode == ScanMode.Collect && Collection != null)) {
                if (Mode is ScanMode.HandOut or ScanMode.CheckIn or ScanMode.Auto && !d.Held) try { _st.HoldElsewhere(d); d = _st.GetDevice(d.Id); } catch (RefusedException) { }
                ShowElsewhere(d, () => Scan(d.Asset, false));
            }
            else if (Mode is not (ScanMode.Cart or ScanMode.Collect or ScanMode.Recycle or ScanMode.Batch) && (d.Loaner || d.Holder is { Loan: true })) LoanerScan(d);
            else if ((Mode is ScanMode.HandOut or ScanMode.CheckIn or ScanMode.Batch || Mode == ScanMode.Auto && HeldPerson != null || Mode == ScanMode.Cart && Cart != null && _counted == null) && d.Type != WorkingOn)
                Say("WRONG DEVICE TYPE", $"{d.Asset} is recorded as {d.Type}, and the station is working on {WorkingOn}. Nothing was done.", "error", new BannerButton($"Work on {d.Type}", "main", () => SetWorkingOn(d.Type)));
            else ModeScan(value, new(d, ""), typed);
            if (before != "" && Ask == null) Banner = Banner with { Sub = before + Banner.Sub };
            return;
        }
        ModeScan(value, found, typed);
    }

    /// <summary>Manage's look-up: a person opens over the list, and nothing is done.</summary>
    void LookScan(string value, Found found)
    {
        if (_st.FindPerson(value) is { } p) { Select = "p" + p.Id; Say(p.Name.ToUpperInvariant(), $"{p.Key}{(p.Staff ? ", staff" : "")}. Open over the list. Nothing was changed.", "info"); }
        else if (found.UnusedAsset != "") { Select = ""; Say("NOT TAGGED YET", $"{found.UnusedAsset} is an asset ID that is not on any device yet.", "warn"); }
        else { Select = ""; Say("NOT FOUND", $"'{value}' is not an asset tag, a serial, a student or a staff member in the records.", "error"); }
    }

    void ModeScan(string value, Found found, bool typed)
    {
        switch (Mode)
        {
            case ScanMode.HandOut: HandOutScan(value, found); break;
            case ScanMode.Look: LookScan(value, found); break;
            case ScanMode.Desk: DeskScan(value, found); break;
            case ScanMode.Auto: AutoScan(value, found); break;
            case ScanMode.CheckIn when BulkReturn: BulkReturnScan(value, found); break;
            case ScanMode.CheckIn: CheckInScan(value, found); break;
            case ScanMode.Cart: CartScan(value, found); break;
            case ScanMode.Collect: CollectScan(value, found); break;
            case ScanMode.Recycle: RecycleScan(value, found); break;
            case ScanMode.Batch: PileScan(value, found); break;
            default: TagScan(value, found, typed); break;
        }
    }

    void ShowStolen(Device d) =>
        Say($"REPORTED {d.LostOrStolen.ToUpperInvariant()} {d.Asset}", $"{d.Tagged} was reported {d.LostOrStolen}{(d.ConditionAt == "" ? "" : $" on {Words.LocalTime(d.ConditionAt)}")}{(d.ConditionBy == "" ? "" : $" by {d.ConditionBy}")}.{(d.ConditionNote.Trim() == "" ? "" : $" {d.ConditionNote.Trim().TrimEnd('.')}.")} Keep it aside{(_st.Office ? $", and tell IT.{Waiting}" : ". Recovered puts it back in service as a spare.")}", "error",
            _st.Office ? LoanButtons() : [new BannerButton("Recovered...", "main", () => AskCondition(d.Id, "InService"))]);

    void NotADevice(string value, string tail) => Say("NOT A TAGGED DEVICE", $"'{value}' is not an asset tag or serial of a device in the records. {tail}", "error");

    // ------------------------------------------------------------ hand out

    void HandOutScan(string value, Found found)
    {
        if (Expired())
        {
            Say("STUDENT HOLD EXPIRED", $"Nothing was done. {_expiredPerson?.ToString() ?? _expiredDevice?.Asset} was waiting for more than {_st.Settings.StudentHoldSeconds} seconds. Scan the student's card again, then the device.", "warn");
            return;
        }
        if (_st.FindPerson(value) is { } p)
        {
            if (_st.AtOther(p))
            {
                ShowOtherSchool(p, HeldDevice is { } w ? $" {w.Asset} is still waiting for its student." : HeldPerson is { } h ? $" Still holding {h}." : "");
                return;
            }
            // The desk: one student at a time. Another card is refused until Esc drops the one waiting.
            if (Mode == ScanMode.Auto && HeldPerson is { } waiting && waiting.Id != p.Id)
            {
                Say("STUDENT WAITING", $"{waiting} is waiting for a device. {p.Name}'s card was not used. Press Esc to drop {waiting.Name}, then scan {p.Name}'s card again.", "warn");
                return;
            }
            // The device was picked with its Hand out button: this is who gets it.
            if (HeldDevice is { } picked) { Hold(p); GiveScanned(_st.GetDevice(picked.Id)); return; }
            var owned = _st.DevicesOf(p);
            var loans = _st.DevicesOf(p, loans: true) is [var l, ..] ? $" They have loaner {l.Asset}, {Words.Due(l.Holder!.Due, _st.Now)}." : "";
            var info = p.Info == "" ? "" : $" ({p.Info})";
            Hold(p);
            if (owned.Count > 0 && !p.Staff)
            {
                Select = "d" + owned[0].Id;
                var names = Station.Names(owned);
                if (Bulk) Say($"STUDENT: {p.Name}", $"{p.Key}{info} has {names}. Scan the new device - {names} is checked off them without asking and marked not returned (bulk swap is on). Esc cancels.", "info");
                else Say("ALREADY HAS A DEVICE", $"{p}{info} has {names}. To swap it for another device, scan the new one - you'll be asked to check {names} in first. To lend a loaner for the day, scan the loaner. Esc cancels.{loans}", "warn", DeviceButtons(owned[0]));
                return;
            }
            Say($"{(p.Staff ? "STAFF" : "STUDENT")}: {p.Name}", $"Now scan the asset tag (or serial) of the device for {p.Key}{info}.{(owned.Count > 0 ? $" They already have {Station.Names(owned)}." : "")} Scanning a loaner lends it instead. Esc cancels.{loans}", "info");
            return;
        }
        if (found.UnusedAsset != "") { Say("NOT TAGGED YET", _st.OldByAsset(found.UnusedAsset) != null ? $"{found.UnusedAsset} is on the old list, but its serial isn't known yet. In Tag new devices, scan this label and then the device's serial first." : $"{found.UnusedAsset} is an asset ID that is not on any device yet. Nothing was done.", "error"); return; }
        if (found.Device is not { } d)
        {
            if (_st.LooksLikeStudent(value)) Say("UNKNOWN STUDENT", $"'{value}' looks like a student ID, but that student is not on the list. Nothing was done.", "error");
            else if (_st.OldBySerial(value) != null) Say("NOT TAGGED YET", $"{value} is on the old list with no asset ID yet. Scan it in Tag new devices first.", "error");
            else HoldUnknown(value);
            return;
        }
        if (HeldPerson == null)
        {
            Drop();
            var with = d.Holder != null ? $"It is with {d.Holder}."
                : d.Condition == "NotCollected" ? $"It is {d.ConditionText}. To give it back to the student it was swapped from, scan their card, then this device."
                : !d.InService ? $"It is {d.ConditionText} - it can't be handed out."
                : d.Cart != "" ? $"Nobody has it: it is in {d.Cart}." : d.Returned ? "Nobody has it: it is a spare." : "Nobody has it.";
            Say("SCAN THE STUDENT FIRST", $"{d.Tagged}. {with} Scan the student's card first, then the device.", "warn", DeviceButtons(d));
            return;
        }
        GiveScanned(d);
    }

    void ShowOtherSchool(Person p, string still, params BannerButton[] buttons)
    {
        if (_st.DevicesOf(p) is [var theirs, ..]) Select = "d" + theirs.Id;
        Say($"STUDENT AT {_st.SchoolOf(p)}", $"{p}{(p.Info == "" ? "" : $" ({p.Info})")} is at {_st.SchoolOf(p)}, and this station is working at {_st.CoversText}. Nothing was done. If they have moved here, that has to be in Google and in the student list first.{still}", "warn", buttons);
    }

    /// <summary>The held person gets this device. Each question's answer comes back in here with one more thing settled.</summary>
    /// <summary>A barcode ATS doesn't know: checked in SolarWinds, held until ATS knows it.</summary>
    void HoldUnknown(string value) => Try("NOT HELD", () => Say(_st.HoldBarcode(value), buttons: new BannerButton("Not a device: let it go", "plain", () => Try("NOT CHANGED", () => Say(_st.ReleaseBarcode(value))))));

    /// <summary>OldBack: what they have now is back on the desk (a duplicate scan put right, or their old one handed back), so it is a spare, not Not returned.</summary>
    void GiveScanned(Device d, bool allowRecent = false, bool swapOk = false, bool takeOk = false, string reason = "", bool oldBack = false)
    {
        if (HeldPerson is not { } p) return;
        d = _st.GetDevice(d.Id);
        var still = $" Still holding {p}.";
        if (d.Holder?.PersonId == p.Id) { Drop(); Say("ALREADY HAS IT", $"{p} already has {d.Asset}. Nothing to change.", "warn"); return; }
        var back = _st.CanHandBack(p, d);
        if (d.Holder == null && !d.InService && !back) { Say("NOT HANDED OUT", _st.OutOfServiceText(d) + still, "error"); return; }
        var owned = p.Staff ? [] : _st.DevicesOf(p);
        var names = Station.Names(owned);
        if (owned.Count > 0)
        {
            if (!allowRecent && !back && _st.RecentHandOut(owned) is { } recent)
            {
                Lock = new(p, d, recent.Device, recent.Ago, _st.Now.AddSeconds(Math.Max(0, _st.Settings.DupLockSeconds)));
                Drop(); Alarms++; ShowLock();
                return;
            }
            if (!swapOk && back)
            {
                AskYesNo("Hand back their old device", $"{d.Asset} is {p}'s old device, not returned yet.\n\nThey have {names} now. Check {names} in (it becomes a spare) and give {d.Asset} back to them?", "Yes, give it back",
                    () => GiveScanned(d, true, true, takeOk, "Handed back their old device", true),
                    () => { Drop(); Say("NOT HANDED BACK", $"{p} keeps {names}. {d.Asset} is still Not returned.", "warn"); });
                return;
            }
            if (!swapOk && !Bulk)
            {
                AskYesNo("Student already has a device", $"{p} already has {names}.\n\nHanding out {d.Asset} takes {names} off them and marks {(owned.Count == 1 ? "it" : "them")} Not returned, until {(owned.Count == 1 ? "it is" : "they are")} handed in. Hand out {d.Asset} to {p.Name}?", $"Yes, hand out {d.Asset}",
                    () => GiveScanned(d, true, true, takeOk, reason, oldBack),
                    () => { Drop(); Say("NOT HANDED OUT", $"{p} keeps {names}. {d.Asset} was not handed out.", "warn"); });
                return;
            }
        }
        if (d.Holder is { } h && !takeOk)
        {
            AskYesNo("Device is checked out", $"{d.Asset} is checked out to {h} since {Words.LocalTime(h.Since).Split(' ')[0]}.\n\nCheck it in from {h.Name} and hand it out to {p}?", "Yes, hand it out",
                () => GiveScanned(d, true, true, true, reason, oldBack),
                () => Say("NOT HANDED OUT", $"{d.Asset} stays with {h}{(owned.Count > 0 ? $", and {p} keeps {names}: nothing was checked in" : "")}. Still holding {p} for their device.", "warn"));
            return;
        }
        if (owned.Count > 0 && !Bulk && reason == "")
        {
            AskFor("reason", "Why another device?", oldBack ? $"{names} is coming back from {p} and {d.Asset} goes out in its place.\n\nWhy is it being swapped?" : $"{names} will be marked Not returned and {d.Asset} goes to {p}.\n\nWhy is {p.Name} getting another device? Pick one, or type another reason.", "Hand out", "Cancel", why =>
            {
                if (why == null) Say("NOT HANDED OUT", $"No reason was given, so nothing was handed out: {p} keeps {names}. Still holding {p} for their device.", "warn");
                else GiveScanned(d, true, true, takeOk, why, oldBack);
            }, true, Station.ReplacementReasons);
            return;
        }
        Try("NOT HANDED OUT", () =>
        {
            var r = _st.HandOut(p, d, owned.Count > 0, takeOk, reason, Bulk && !back, Batch, oldBack || back);
            Drop();
            if (_st.Settings.NameLabelAtHandOut && !p.Staff && _st.Settings.NameLabelTemplate != "")
                try { JustHandedOut = NameLabel.Make(p.Name, p.Key, 1); } catch (RefusedException) { }   // a name too long for a label: the hand-out still stands
            // Not returned, but it is here after all: one click takes it in.
            // A broken one goes to Broken and on to a repair, never straight back into service.
            bool broken = reason.Equals("Broken", StringComparison.OrdinalIgnoreCase);
            BannerButton[] handedIn = owned is [var old] && !oldBack && !back
                ? [new BannerButton(broken ? $"{old.Asset} handed in: send for repair" : $"{old.Asset} handed in now", "plain", () => Try("NOT CHANGED", () =>
                {
                    Say(_st.SetCondition(_st.GetDevice(old.Id), broken ? "Broken" : "InService", broken ? "handed in broken at the swap" : "handed in at the swap"));
                    if (broken) AskRepair(old.Id, null, "Broken");
                }))]
                : [];
            Say(r, after: NextFreeText(), buttons: handedIn);
            if (_st.NextFree() is { } next) Select = "d" + next.Id;
        }, still);
    }

    string NextFreeText() => _st.NextFree() is { } n ? $" Next free device: {n.Asset}." : "";

    // ------------------------------------------------------------ the duplicate guard

    void ShowLock(string extra = "")
    {
        if (Lock is not { } l) return;
        var ago = l.Ago.TotalMinutes < 1 ? "less than a minute ago" : $"{(int)l.Ago.TotalMinutes} min ago";
        Say("DUPLICATE ASSIGNMENT", $"{l.Person} was just given {l.Old.Asset}, {ago}, and now {l.New.Asset} was scanned for them. Usually a mistake: their card scanned twice, or another student's card scanned by accident.{extra} Scans are locked until you choose. Reassign: {l.Person} gets {l.New.Asset}, and {l.Old.Asset} is checked in from them. Keep current: they keep {l.Old.Asset}, and {l.New.Asset} is not handed out.", "error",
            new BannerButton($"Reassign to {l.New.Asset}", "plain", () => { Lock = null; Hold(l.Person); GiveScanned(l.New, allowRecent: true, swapOk: true, reason: "Reassigned after a duplicate scan", oldBack: true); }),
            new BannerButton($"Keep current ({l.Old.Asset})", "main", () => { Lock = null; Say("NOT HANDED OUT", $"{l.Person} keeps {l.Old.Asset}. {l.New.Asset} was not handed out. Scan the next {(Mode == ScanMode.Auto ? "card or device" : "student")}.", "warn"); }));
    }

    // ------------------------------------------------------------ check in

    void CheckInScan(string value, Found found)
    {
        if (Expired())
        {
            Say("CHECK-IN EXPIRED", $"Nothing was checked in. {_expiredDevice?.Asset} waited more than {_st.Settings.StudentHoldSeconds} seconds for the student. Scan the device again, then the student.", "warn");
            return;
        }
        var held = HeldDevice;
        if (_st.FindPerson(value) is { } p)
        {
            if (held == null) Say("SCAN THE DEVICE FIRST", $"Check in starts with the device: scan or type its asset tag or serial, then {p.Name}'s card, ID or name. Nothing was done.", "warn");
            else ReturnedBy(held, p);
            return;
        }
        if (found.Device is not { } d)
        {
            if (held == null) { if (_st.LooksLikeStudent(value)) NotADevice(value, "Nothing was checked in."); else HoldUnknown(value); return; }
            var what = _st.LooksLikeStudent(value) ? $"'{value}' looks like a student ID, but that student is not on the list." : $"'{value}' is not somebody on the list or a tagged device.";
            Say("STUDENT NOT FOUND", $"{what} {held.Asset} was not checked in. Scan the student's card, or use Exception to check it in anyway (it will be flagged red).", "error", ExceptionButtons($"'{value}' (not on the list)"));
            return;
        }
        var dropped = held != null && held.Id != d.Id ? $" {held.Asset} was not checked in." : "";
        if (d.Holder == null)
        {
            Drop();
            if (d.Condition == "NotCollected") Try("NOT CHANGED", () => Say(_st.SetCondition(d, "InService", "handed in at check-in"), after: dropped, buttons: ConditionButtons(d)));
            else Say("NOT CHECKED OUT", $"{d.Tagged} was not handed out to anyone.{_st.LastHolderText(d)} Nothing changed.{dropped}", "warn", d.InService ? ConditionButtons(d) : DeviceButtons(d));
            return;
        }
        Hold(d);
        Say($"RETURNING {d.Asset}", $"Serial {d.Serial}. Who is returning it? Scan their card, or type their student ID or name.{dropped} Esc cancels.", "info");
    }

    /// <summary>The device is checked in only when this is who has it. Otherwise their name stays unsaid.</summary>
    void ReturnedBy(Device held, Person p)
    {
        var d = _st.GetDevice(held.Id);
        if (d.Holder is not { Loan: false } h) { Drop(); Say("NOT CHECKED OUT", $"{d.Asset} is no longer checked out to anyone. Nothing changed.", "warn"); return; }
        if (h.PersonId != p.Id)
        {
            Say("WRONG STUDENT", $"{d.Asset} is not checked out to {p}. Nothing was checked in. Check the card, or use Exception to check it in anyway (it will be flagged red).", "error", ExceptionButtons(p.ToString()));
            return;
        }
        Try("NOT CHECKED IN", () =>
        {
            var repair = _st.RepairOfLoaner(d);
            var r = _st.CheckIn(d, Batch);
            Drop();
            var buttons = repair is { State: "Ready" } ? [new("Swap back", "main", () => FinishRepair(repair.Id, "back"))] : ConditionButtons(d, p.Id);
            Say(r, after: $" Verified: {p} is the {(p.Staff ? "person" : "student")} it was checked out to.", buttons: buttons);
            // The loaner of a repair: that is why.
            if (repair != null) { _st.SetReturnReason(d, h, "Loaner returned"); return; }
            if (!_st.Settings.AskCheckInReason) return;
            AskFor("reason", "Why is it coming back?", $"{d.Asset} is checked in from {p}.\n\nWhy did it come back? Skip if there's no particular reason.", "Save reason", "Skip", why =>
            {
                if (why == null) return;
                _st.SetReturnReason(d, h, why);
                var undo = Banner.Buttons.Where(b => b.Text == "Undo");
                Banner = Banner with { Id = _next++, Sub = $"{Banner.Sub} Reason: {why}.", Buttons = [.. undo, .. ConditionButtons(d, p.Id, why)] };
            }, false, _st.Settings.CheckInReasons);
        });
    }

    /// <summary>With a device waiting: check it in anyway, or let it go.</summary>
    BannerButton[] ExceptionButtons(string by) => !(Mode == ScanMode.CheckIn || Mode == ScanMode.Auto && _returning) || HeldDevice is not { } d ? [] :
    [
        new("Exception: check in", "danger", () => Try("NOT CHECKED IN", () => { var r = _st.CheckIn(d, Batch, by); Drop(); Say(r, buttons: ConditionButtons(d)); })),
        new("Cancel", "plain", Cancel),
    ];

    void BulkReturnScan(string value, Found found)
    {
        if (found.Device is not { } d)
        {
            if (_st.FindPerson(value) is { } p) Say("SCAN THE DEVICE", $"Bulk return needs only the device. {p} was not used. Nothing changed.", "warn");
            else NotADevice(value, "Nothing was checked in.");
            return;
        }
        if (d.Holder is { } h)
        {
            if (Words.Parse(h.Since)?.ToLocalTime().Date == _st.Now.ToLocalTime().Date)
            {
                Say("HANDED OUT TODAY", $"{d.Tagged} went to {h} today - it looks like a new device, not one coming back. Nothing was checked in. To check it in, turn Bulk return off and scan it with the student.", "error");
                return;
            }
            Try("NOT CHECKED IN", () => { var r = _st.CheckIn(d, "bulk return: student not scanned"); BulkReturnCount++; Say(r, after: $" The student was not scanned (bulk return). Checked in this session: {BulkReturnCount}.", buttons: ConditionButtons(d)); });
        }
        else if (d.Condition == "NotCollected")
            Try("NOT CHANGED", () => { var r = _st.SetCondition(d, "InService", "handed in at a bulk return"); BulkReturnCount++; Say(r, after: $" Checked in this session: {BulkReturnCount}.", buttons: ConditionButtons(d)); });
        else if (!d.InService) Say("NOTHING TO CHECK IN", $"{d.Tagged} is {d.ConditionText}. Nothing changed.", "warn", DeviceButtons(d));
        else Say("ALREADY IN", $"{d.Tagged} {(d.Returned ? "is already a spare" : "was not handed out to anyone")}.{_st.LastHolderText(d)} Nothing changed.", "warn", ConditionButtons(d));
    }

    // ------------------------------------------------------------ loaners

    /// <summary>A loaner is lent, taken back or shown, whatever the mode.</summary>
    void LoanerScan(Device d)
    {
        if (d.Holder is { Loan: true } l)
        {
            // On the tech's desk a loaner that is out comes back too (a missing one was stopped before here).
            if (Mode == ScanMode.CheckIn || Mode == ScanMode.Auto && HeldPerson == null) { Drop(); LoanBack(d); return; }
            var due = Words.Due(l.Due, _st.Now); var late = due.StartsWith("OVERDUE", StringComparison.Ordinal);
            Say($"{(late ? "OVERDUE LOANER" : "LOANER")} {d.Asset}", $"{d.Tagged} is on loan to {l}, {due}. Check in takes it back.", late ? "error" : "warn", new BannerButton("Check loaner in", "main", () => LoanBack(d)), new BannerButton("Due date...", "plain", () => AskDue(d.Id)));
            return;
        }
        // In the loaner pool, but handed out as somebody's own.
        if (d.Holder != null) { ModeScan(d.Asset, new(d, ""), false); return; }
        if (Mode is ScanMode.HandOut or ScanMode.Auto && HeldPerson is { } p)
        {
            if (Expired()) { HandOutScan(d.Asset, new(d, "")); return; }
            Try("LOANER NOT CHANGED", () => { var r = _st.Lend(p, d, Batch, LoansDue ? _st.DefaultDue() : null); Drop(); Say(r, buttons: new BannerButton("Due date...", "plain", () => AskDue(d.Id))); }, $" Still holding {p}.");
            return;
        }
        Say($"LOANER {d.Asset}", $"{d.Tagged} is a loaner, in the pool. {(d.InService ? "To lend it, go to Hand out, scan the student, then this loaner. The student keeps their own device." : $"It is {d.ConditionText}, so it can't be lent.")}", "info");
    }

    /// <summary>Lent for a repair that is ready: they can have their own back in the same go.</summary>
    void LoanBack(Device d) => Try("LOANER NOT CHANGED", () =>
    {
        if (_st.Office) { TakeBack(d, Waiting, LoanButtons()); return; }
        var repair = _st.RepairOfLoaner(d);
        Say(_st.LoanBack(d), buttons: repair is { State: "Ready", PersonId: not null } ? [new($"Give {repair.Asset} back", "main", () => FinishRepair(repair.Id, "back"))] : []);
    });

    // ------------------------------------------------------------ tag

    void TagScan(string value, Found found, bool typed)
    {
        // The scan after an old label is that device's serial. Another label, or a card, starts again from there.
        if (Linking is { } link)
        {
            if (found.UnusedAsset == "" && (found.Device == null || value.Equals(found.Device.Serial, StringComparison.OrdinalIgnoreCase)) && _st.FindPerson(value) == null) { LinkScan(link, value, typed); return; }
            _link = null;
        }
        // A printed asset tag first: an ID such as 33917 looks like a serial, and would be tagged as a new device.
        if (found.Device is { } d)
        {
            var with = d.Holder == null ? "" : $" It is with {d.Holder}.";
            if (value.Equals(d.Serial, StringComparison.OrdinalIgnoreCase)) Say("ALREADY TAGGED", $"{d.Serial} is already assigned to {d.Asset}.{with} It is selected in the list.", "warn", DeviceButtons(d));
            else Say("ASSET TAG SCANNED", $"{d.Asset} is the asset tag on serial {d.Serial}.{with} It is selected in the list.", "warn", DeviceButtons(d));
            return;
        }
        if (found.UnusedAsset != "" && _st.OldByAsset(found.UnusedAsset) is { } waiting)
        {
            _looked = null; _link = (waiting, _st.Now); Select = "o" + waiting.Id;
            Say("NOW SCAN ITS SERIAL", $"{waiting.Asset} is on your old list{waiting.For}, but its serial isn't recorded. Scan the serial number on this device to link them. It keeps its label. Esc cancels.", "info", new BannerButton("Cancel", "plain", Cancel));
            return;
        }
        if (found.UnusedAsset != "")
        {
            Say("ASSET TAG, NOT A SERIAL", $"{found.UnusedAsset} is an asset ID from your list that is not on any device yet. Scan the serial number on the device or its box. No ID was used.", "error");
            return;
        }
        if (_st.FindPerson(value) is { } p) { Say("STUDENT CARD", $"That is {p}'s card. Nothing was done. To give them a device, click Hand out first.", "warn"); return; }
        var must = _st.Settings.SerialQualifiers;
        var fits = must.Length == 0 || must.Any(q => value.Contains(q, StringComparison.OrdinalIgnoreCase));
        if (_st.LooksLikeStudent(value) && !(must.Length > 0 && fits))
        {
            Say("UNKNOWN STUDENT", $"Scanned '{value}' - it looks like a student ID, but that student is not on the list. Nothing was done. If this really is a device's serial, type a few of its characters into Serial must contain.", "error");
            return;
        }
        if (!Regex.IsMatch(value, _st.Settings.SerialPattern))
        {
            Say("NOT A SERIAL NUMBER", $"Scanned '{value}' - it does not match the expected serial format. You may have hit the UPC or part-number barcode. No ID was used.", "error");
            return;
        }
        if (!fits)
        {
            Say("WRONG BARCODE", $"Scanned '{value}' - it does not contain {Qualifiers}, which every serial in this batch has. No ID was used. Find the S/N barcode and scan that one.", "error");
            return;
        }
        // Its label may be one nobody wrote down: the first scan stops for a look, and scanning it again tags it.
        var old = _st.OldBySerial(value);
        if (old != null && !(_looked is { } l && l.Entry.Id == old.Id && (_st.Now - l.At).TotalSeconds <= OldHoldSeconds))
        {
            _looked = (old, _st.Now); Select = "o" + old.Id;
            Say("ON THE OLD LIST", $"{value} is on your old list{old.For} with no asset ID. Look for an asset label on the device. If it has one, click It has a label. If not, scan the serial again to give it the next ID.", "warn", new BannerButton("It has a label...", "main", () => AskOldLabel(old, value)));
            return;
        }
        _looked = null;
        Confirmed(value, typed, "No ID was used.", () => TagNow(value));
    }

    /// <summary>A serial that was typed is asked for a second time. O and 0 look the same, and a wrong one is hard to find later.</summary>
    void Confirmed(string serial, bool typed, string otherwise, Action then)
    {
        if (!typed || !_st.Settings.ConfirmTypedSerials) { then(); return; }
        AskFor("retype", "Confirm a typed serial", "This serial number was typed, not scanned. Type it again, reading it from the device or box - not from the screen. Watch for O and 0, I and 1, S and 5, B and 8.", "Confirm", "Cancel", again =>
        {
            if (again != null && Words.CleanSerial(again, _st.Settings).Equals(serial, StringComparison.OrdinalIgnoreCase)) then();
            else Say("NOT CONFIRMED", $"{serial} was typed, and the second entry did not match. {otherwise} Scan the barcode if you can.", "warn");
        });
    }

    void LinkScan(OldEntry link, string serial, bool typed)
    {
        if (!Regex.IsMatch(serial, _st.Settings.SerialPattern))
        {
            Say("NOT A SERIAL NUMBER", $"'{serial}' does not look like a serial number. Still waiting for the serial of {link.Asset}: scan it, or press Esc.", "error", new BannerButton("Cancel", "plain", Cancel));
            return;
        }
        Confirmed(serial, typed, $"{link.Asset} was not linked.", () => Try("NOT LINKED", () => { _link = null; Linked(_st.Link(link.Asset, serial, link), serial); }, " Nothing changed."));
    }

    void Linked(Result r, string serial)
    {
        Drop(); Say(r);
        if (_st.Find(serial).Device is { } d) Select = "d" + d.Id;
    }

    void AskOldLabel(OldEntry old, string serial) => AskForm("It already has an asset label", $"Scan or type the asset ID on the label that is already on this device (serial {serial}).\n\nThe two are linked. No new asset ID is used.", "Link",
        [new("asset", "scan", "Asset ID on its label", Required: true)], f => Linked(_st.Link(f["asset"], serial, old), serial));

    void TagNow(string serial) => Try("NOT TAGGED", () =>
    {
        var r = _st.Tag(serial, TagType, TagBuilding, Batch, checkedLabel: true);
        Say(r);
        if (_st.Find(serial).Device is { } d) { Select = "d" + d.Id; JustTagged = d.Id; }
    }, " Nothing was changed.");

    // ------------------------------------------------------------ carts

    /// <summary>Picks the cart to work on. Null: back to the list of carts.</summary>
    public void OpenCart(long? id)
    {
        if (Busy) return;
        if (Mode != ScanMode.Cart) SetMode(ScanMode.Cart);
        Cart = null; Slot = 0; _counted = null; _unknown.Clear();
        if (id == null) { CartsBanner(); return; }
        Try("NO CART", () =>
        {
            var c = _st.GetCart(id.Value); Cart = c.Id;
            Say($"CART {c.Code}", $"{c.Name}: {c.Filled} of {c.Slots} slots have a device. Scan a device to put it in the next empty slot, or choose Count to check what is there.", "info");
        });
    }

    void CartsBanner() => Say("CARTS", _st.Carts().Count == 0 ? "Add a cart below, then scan its label here." : "Scan a cart's label, or pick one in the list.", "idle");

    public void PickSlot(int slot)
    {
        if (Busy || Cart == null || _counted != null) return;
        Slot = Slot == slot ? 0 : slot;
        Say(Slot == 0 ? $"CART {_st.GetCart(Cart.Value).Code}" : $"SLOT {Slot}", Slot == 0 ? "The next device goes in the lowest empty slot." : $"Scan the device for slot {Slot}.", "info");
    }

    void CartScan(string value, Found found)
    {
        if (Cart is not { } id) { Say("WHICH CART?", $"Scan the cart's label or pick it in the list first, then {(found.Device?.Asset ?? "the device")}. Nothing was done.", "warn"); return; }
        if (_counted != null) { CountScan(value, found); return; }
        if (found.Device is not { } d) { NotADevice(value, "Nothing was put in the cart."); return; }
        Try("NOT PUT IN THE CART", () => { var r = _st.PutInCart(d, id, Slot); Slot = 0; Say(r); });
    }

    void CountScan(string value, Found found)
    {
        var id = Cart!.Value;
        if (found.Device is not { } d)
        {
            if (!_unknown.Contains(value, StringComparer.OrdinalIgnoreCase)) _unknown.Add(value);
            Say("NOT A TAGGED DEVICE", $"'{value}' is not in the records. It is noted in the count.", "error", CountButtons());
            return;
        }
        var again = !_counted!.Add(d.Id);
        var mine = _st.InCart(id).FirstOrDefault(x => x.Device.Id == d.Id); var left = _st.CompareCart(id, _counted, _unknown).Missing.Count;
        if (mine != null) Say($"{(mine.Slot == 0 ? "" : $"SLOT {mine.Slot}: ")}{d.Asset}", $"{(again ? "Already scanned. " : "")}{(left == 0 ? "Everything is here. Choose Finish count." : $"In place. {left} still to scan.")}", "ok", CountButtons());
        else Say($"DOESN'T BELONG: {d.Asset}", d.Cart != "" ? $"It belongs in {d.Cart}." : d.Holder != null ? $"It is in no cart. It is with {d.Holder}." : "It is in no cart.", "warn", CountButtons());
    }

    BannerButton[] CountButtons() => [new("Finish count", "main", () => FinishCount(true)), new("Stop without saving", "plain", () => FinishCount(false))];

    public void StartCount()
    {
        if (Busy || Cart is not { } id) return;
        var c = _st.GetCart(id); _counted = []; _unknown.Clear(); Slot = 0;
        Say($"COUNTING {c.Code}", $"Scan every device in {c.Name}. Nothing is moved. Choose Finish count when you have scanned them all.", "info", CountButtons());
    }

    public void FinishCount(bool save)
    {
        if (Busy || Cart is not { } id || _counted is not { } seen) return;
        Try("NOT SAVED", () =>
        {
            var r = save ? _st.SaveCartCount(_st.CompareCart(id, seen, _unknown)) : null;
            _counted = null; _unknown.Clear();
            if (r != null) Say(r); else Say($"CART {_st.GetCart(id).Code}", "The count was stopped. Nothing was saved.", "info");
        });
    }

    /// <summary>A new cart (null), or this one's name, school and size.</summary>
    void AskCart(long? id)
    {
        var c = id == null ? null : _st.GetCart(id.Value); var schools = _st.Buildings();
        var fields = new List<Field>();
        if (c == null) fields.Add(new("code", "text", "Cart ID: letters, digits and dashes. It goes on its label", "", true));
        fields.Add(new("name", "text", "Name, for example Room 114 Cart A", c?.Name ?? "", true));
        if (schools.Count > 0) fields.Add(new("school", "choice", "School", c?.Building ?? "", true, Ideas(schools)));
        fields.Add(new("slots", "digits", "Slots (1 to 60)", $"{c?.Slots ?? 30}", true));
        fields.Add(new("ou", "text", "Google OU for its devices (optional)", c?.Ou ?? ""));
        AskForm(c == null ? "Add a cart" : $"Change cart {c.Code}", c == null ? "Its ID can't be changed later." : "", "Save", fields, f =>
        {
            var r = _st.SaveCart(id, c?.Code ?? f["code"], f["name"], f["school"], f["ou"], int.TryParse(f["slots"], out var n) ? n : 0);
            if (id == null) OpenCart(_st.FindCart(f["code"])!.Id);
            Say(r);
        });
    }

    // ------------------------------------------------------------ one device's buttons

    BannerButton[] DeviceButtons(Device d) => [.. DeviceActions(d).Where(a => a.Main).Select(a => new BannerButton(a.Text, "main", () => Do(d.Id, a.Name)))];

    /// <summary>After a check-in: it came in as a spare; these mark it otherwise. Whose it was stays on a repair.</summary>
    BannerButton[] ConditionButtons(Device d, long? owner = null, string reason = "")
    {
        var broken = reason != "" && _st.SoundsBroken(reason);
        var repair = new BannerButton("Send for repair...", broken ? "main" : "plain", () => AskRepair(d.Id, owner, reason));
        return broken
            ? [repair, new("Log maintenance...", "plain", () => AskMaintenance(d.Id, $"Came back: {reason}"))]
            : [repair, new("Broken...", "plain", () => AskCondition(d.Id, "Broken")), new("Decommission...", "plain", () => AskCondition(d.Id, "Decommissioned"))];
    }

    /// <summary>What can be done with a device now, for its panel and the banner.</summary>
    public IReadOnlyList<DeskAction> DeviceActions(Device d)
    {
        var list = new List<DeskAction>();
        if (d.Asset == "") return list;
        if (_st.Office) return OfficeActions(d);
        // Another school's: to look at, or to move here.
        if (_st.AtOther(d)) return [new("movehere", d.Held ? $"Fixed in SolarWinds: move to {_st.Here}" : $"Move to {_st.Here}", true)];
        var free = d.Holder == null;
        if (d.Holder is { Loan: true }) { list.Add(new("loanback", "Check loaner in", true)); list.Add(new("due", "Due date...")); }
        else if (d.Holder != null) list.Add(new("checkin", "Check in...", true));
        if (_st.OpenRepair(d) is { } r)
        {
            if (r.State == "Ready" && r.PersonId != null && free) list.Add(new("swapback", r.LoanerOut ? "Swap back" : $"Give back to {r.PersonName}", true));
            if (r.State != "Ready" && r.PersonId != null && free) list.Add(new("repairready", "Ready for pickup"));
            if (free) list.Add(new("repairdone", "Back from repair...", r.State != "Ready"));
            if (r.PersonId != null && !r.LoanerOut) list.Add(new("repairloaner", "Hand out a loaner..."));
            list.Add(new("repairticket", "Repair ticket #..."));
        }
        else if (d.Condition == "NotCollected") list.Add(new("service", "Handed in...", true));
        else if (d.Gone) list.Add(new("service", "Recovered...", true));
        else if (d.Condition == "InRepair") { list.Add(new("repair", "Add the repair...", true)); list.Add(new("service", "Back in service...")); }
        else if (!d.InService) list.Add(new("service", "Back in service...", true));
        else if (free && !d.Loaner) list.Add(new("handout", "Hand out...", true));
        if (d.MissingSince != "") list.Add(new("found", "Found", true));
        // The screen prints it (it goes through ats-print.exe), not the desk.
        if (_st.Settings.LabelTemplate != "") list.Add(new("print", d.LabelNeeded ? "Print label" : "Reprint label", d.LabelNeeded));
        if (d.LabelNeeded) list.Add(new("labelled", "It has a label now"));

        if (d.RepairId == null && d.Holder is not { Loan: true } && d.Condition is "InService" or "Broken" or "NotCollected") list.Add(new("repair", "Send for repair..."));
        if (free && d.InService) list.Add(new("broken", "Broken..."));
        if (free && d.RepairId == null && d.Condition != "Decommissioned" && !d.Gone) list.Add(new("decommission", "Decommission...", Danger: true));
        if (!d.Gone && d.Holder is not { Loan: true }) list.Add(new("gone", "Lost or stolen...", Danger: true));
        if (!d.Gone && d.MissingSince == "" && d.Condition != "Decommissioned") list.Add(new("missing", "Mark missing"));
        if (d.Loaner && d.Holder is not { Loan: true }) list.Add(new("notloaner", "Take out of the loaners"));
        else if (!d.Loaner && free && d.InService && d.Cart == "") list.Add(new("loaner", "Make it a loaner"));
        if (d.Cart != "") list.Add(new("uncart", "Take out of the cart"));
        list.Add(new("maintenance", "Log maintenance..."));
        list.Add(new("type", "Device type..."));
        if (_st.Buildings().Count > 0) list.Add(new("school", "School..."));
        list.Add(new("reassign", "Wrong serial...", Danger: true));
        if (d.Holder is not { Loan: true } && d.RepairId == null) list.Add(new("untag", "Untag...", Danger: true));
        return list;
    }

    /// <summary>A button on somebody's panel.</summary>
    public IReadOnlyList<DeskAction> PersonActions(PersonRow p) => _st.Office || p.Staff || !p.Active || _st.AtOther(p) ? [] : p.NoDevice == ""
        ? p.Devices == "" ? [new("nodevice", "Doesn't need a device...")] : []
        : [new("needsdevice", "Needs a device after all"), new("nodevice", "Change the reason...")];

    /// <summary>A button beside something in the list: d a device, p a person, o an entry on the old list, m a maintenance entry, c a cart, l a collection day, u an audit.</summary>
    public void Do(string key, string action)
    {
        if (Busy || key.Length < 2 || (key[0] is not ('d' or 'f' or 'g') && ItDoes())) return;
        if ((key[0] is not ('c' or 'l' or 'u' or 'r') || action is not "open") && SignInNeeded()) return;
        if (!long.TryParse(key[1..], NumberStyles.None, CultureInfo.InvariantCulture, out var id)) return;
        switch (key[0])
        {
            case 'd': Do(id, action); break;
            case 'p':
                Try("NOT CHANGED", () =>
                {
                    var p = _st.GetPerson(id);
                    if (!PersonActions(p).Any(a => a.Name == action)) return;
                    if (action == "needsdevice") Say(_st.SetNoDevice(id, ""));
                    else AskReason("Doesn't need a device", $"Why doesn't {p.Name} need a device? They come off the list of students without one. Handing one out later still works.", "Save", Station.NoDeviceReasons, why => Say(_st.SetNoDevice(id, why)));
                });
                break;
            case 'c':
                Try("NOT CHANGED", () =>
                {
                    if (action == "open") OpenCart(id == 0 ? null : id);
                    else if (action == "count") { OpenCart(id); StartCount(); }
                    else if (action == "edit") AskCart(id == 0 ? null : id);
                    else if (action == "delete")
                    {
                        var c = _st.GetCart(id);
                        if (c.Filled > 0) { Say(_st.DeleteCart(id)); return; }
                        AskYesNo("Delete this cart?", $"Delete {c.Name} ({c.Code})? It is empty. The counts made of it are kept.", "Yes, delete it", () => Try("NOT DELETED", () => { var r = _st.DeleteCart(id); OpenCart(null); Say(r); }), () => Say($"CART {c.Code}", "It was not deleted.", "info"));
                    }
                });
                break;
            case 'l': Try("NOT CHANGED", () => { if (action == "open") OpenCollection(id == 0 ? null : id); else if (action == "start") AskCollection(); }); break;
            case 'u': Try("NOT CHANGED", () => { if (action == "open") OpenAudit(id == 0 ? null : id); else if (action == "start") AskAudit(null); else if (action == "expect") AskAudit(id); }); break;
            case 'r': Try("NOT CHANGED", () => { if (action == "open") OpenRecycle(id == 0 ? null : id); else if (action == "start") AskRecycle(); else if (action == "paste") AskPaste(id); }); break;
            case 'b': DoPile(id, action); break;
            case 'g': DoShare(id, action); break;
            case 'x': DoClash(id, action); break;
            case 'f' when action == "change": AskOffice(); break;
            case 'f' when action == "handout": StartHandOut(); break;
            case 'h': Try("NOT CHANGED", () => { if (action == "edit") AskSchool(id == 0 ? null : id); else if (action == "remove") AskRemoveSchool(id); }); break;
            case 'i': Try("NOT CHANGED", () => { if (action == "add") AskExisting(); else if (action == "several") AskSeveral(); else if (action == "undo") AskUndoImport(); }); break;
            case 's' when action == "add":
                AskForm("Add a staff member", "They can be handed devices straight away. If the email is on the staff list already, their name, school and role are changed.", "Save",
                    [new("email", "text", "Email", "", true), new("name", "text", "Name", "", true), .. _st.Buildings() is { Count: > 0 } at ? new Field[] { new("school", "choice", "School", "", false, [new("", "None"), .. at.Select(b => new Option(b, b))]) } : [], new("role", "text", "Role, for example Teacher")],
                    f => { Say(_st.AddStaff(f["email"], f["name"], f["school"], f["role"])); Reload = true; });
                break;
            case 'k' when action == "letgo": Try("NOT CHANGED", () => Say(_st.ReleaseBarcode(_st.HeldBarcodes().Find(b => b.Id == id)?.Barcode ?? ""))); break;
            case 'o' when action == "remove":
                Try("NOT CHANGED", () =>
                {
                    var o = _st.GetOld(id); var name = o.Asset == "" ? o.Serial : o.Asset;
                    AskReason("Take it off the old list", $"{name}{o.For} has been waiting since the old list was imported. Take it off, so nobody looks for it?", "Take it off", ["Not a real device (typo on the list)", "Retired before the station", "On the list twice"], why => Say(_st.RemoveOld(o, why)));
                });
                break;
            case 'm' when action == "ticket":
                AskForm("Helpdesk ticket", "The helpdesk ticket number for this entry. Empty clears it.", "Save", [new("ticket", "digits", "Ticket #")], f => Say(_st.SetMaintenanceTicket(id, f["ticket"])));
                break;
        }
    }

    /// <summary>A button on a device's panel.</summary>
    public void Do(long deviceId, string action)
    {
        if (Busy) return;
        var d = _st.GetDevice(deviceId);
        if (!DeviceActions(d).Any(a => a.Name == action)) return;
        Select = "d" + d.Id;
        switch (action)
        {
            case "movehere": MoveHere(d); break;
            case "handout":
                // Somebody is waiting for a device already: this one is for them.
                if (Mode is ScanMode.HandOut or ScanMode.Auto && HeldPerson != null) { HandOutScan(d.Asset, new(d, "")); break; }
                if (Mode == ScanMode.Auto) { ShowAvailable(d); break; }
                SetMode(ScanMode.HandOut); Hold(d);
                Say($"HANDING OUT {d.Asset}", $"{d.Tagged}. Who is it for? Scan their card, or type their student ID or name. Esc cancels.", "info");
                break;
            // The student is still verified, as for a scan.
            case "checkin":
                if (Mode == ScanMode.Auto) { Hold(d); _returning = true; Say($"RETURNING {d.Asset}", $"Serial {d.Serial}. Who is returning it? Scan their card, or type their student ID or name. Esc cancels.", "info"); break; }
                if (BulkReturn) BulkReturn = false;
                SetMode(ScanMode.CheckIn); Hold(d);
                Say($"RETURNING {d.Asset}", $"Serial {d.Serial}. Who is returning it? Scan their card, or type their student ID or name. Esc cancels.", "info");
                break;
            case "loanback": LoanBack(d); break;
            case "lend": if (!DeskExpired()) DeskLoaner(d); break;
            case "due": AskDue(d.Id); break;
            case "loaner": Try("NOT CHANGED", () => Say(_st.AddLoaner(d))); break;
            case "notloaner": Try("NOT CHANGED", () => Say(_st.RemoveLoaner(d))); break;
            case "repair": AskRepair(d.Id, null, d.Condition is "Broken" or "InRepair" ? d.ConditionNote.Trim() : ""); break;
            case "repairdone": AskRepairDone(d); break;
            case "swapback": FinishRepair(d.RepairId!.Value, "back"); break;
            case "repairready": FinishRepair(d.RepairId!.Value, "hold"); break;
            case "cancelrepair": AskYesNo("Cancel the repair", $"Cancel the repair of {d.Asset}? Use this when it was sent for repair by mistake. Everything goes back as it was before, the loaner too.", "Yes, cancel it",
                () => Try("NOT CANCELLED", () => Say(_st.CancelRepair(d.RepairId!.Value))), () => Say("NOT CANCELLED", $"{d.Asset} is still in repair.", "info")); break;
            case "repairloaner": AskRepairLoaner(d); break;
            case "repairticket":
                AskForm("Helpdesk ticket", $"The helpdesk ticket number for the repair of {d.Asset}. Empty clears it.", "Save", [new("ticket", "digits", "Ticket #", _st.OpenRepair(d)!.Ticket)], f => Say(_st.SetRepairTicket(d.RepairId!.Value, f["ticket"])));
                break;
            case "service": AskCondition(d.Id, "InService"); break;
            case "broken": AskCondition(d.Id, "Broken"); break;
            case "decommission": AskCondition(d.Id, "Decommissioned"); break;
            case "gone": AskGone(d); break;
            case "missing": Try("NOT CHANGED", () => Say(_st.MarkMissing(d))); break;
            case "found": Try("NOT CHANGED", () => Say(_st.MarkFound(d, "marked found"))); break;
            case "uncart": Try("NOT CHANGED", () => Say(_st.TakeOutOfCart(d))); break;
            case "maintenance": AskMaintenance(d.Id, ""); break;
            case "type":
                AskForm("Device type", $"What is {d.Tagged}? It is recorded as {d.Type}.", "Save", [new("type", "choice", "Type", d.Type, true, Ideas(_st.Settings.DeviceTypes))], f => Say(_st.SetType(d, f["type"])));
                break;
            case "school":
                AskForm("School", $"Which school is {d.Tagged} for?", "Save", [new("school", "choice", "School", d.Building, Options: [new("", "No school"), .. Ideas(_st.Buildings())])], f => Say(_st.SetBuilding(d, f["school"])));
                break;
            case "labelled": Try("NOT CHANGED", () => Say(_st.LabelDone(d))); break;
            case "reassign":
                AskForm("Wrong serial", $"{d.Asset} is on serial {d.Serial}. Scan the serial it should be on.\n\nWhat belongs to the device goes with it{(d.Holder == null ? "" : $", and it stays with {d.Holder}")}. {d.Serial} will have no tag, and can be scanned again. The old pairing stays in the history.", "Move the asset ID",
                    [new("serial", "scan", "Correct serial number", Required: true)], f =>
                    {
                        var serial = _st.CheckNewSerial(d, f["serial"]);
                        Confirmed(serial, f.Typed("serial"), "Nothing changed.", () => Try("NOT CHANGED", () => { var r = _st.Reassign(d, serial); Say(r); if (_st.Find(d.Asset).Device is { } now) Select = "d" + now.Id; }));
                    });
                break;
            case "untag":
                AskReason("Untag this device?", $"Take {d.Asset} off serial {d.Serial}? The asset ID goes back on the list and the serial can be tagged again.{(d.Holder == null ? "" : $"\n\nIt is handed out to {d.Holder}: it will be checked in.")}", "Untag",
                    ["Wrong serial scanned", "Tagged by mistake", "Label destroyed"], why => Say(_st.Untag(d, why)));
                break;
        }
    }

    // ------------------------------------------------------------ repairs, loans, lost and stolen

    void AskRepair(long id, long? owner, string problem)
    {
        var d = _st.GetDevice(id);
        owner = d.Holder?.PersonId ?? owner;
        var who = owner is { } o ? _st.GetPerson(o) : null;
        var fields = new List<Field>
        {
            new("problem", "text", "What is wrong", problem, true, Ideas(Station.RepairProblems)),
        };
        if (!_st.Office) fields.AddRange([new("ticket", "digits", "Helpdesk ticket # (if there is one)"), new("warranty", "check", "Warranty repair, shipped to a repair facility")]);
        if (who != null && !_st.Office) fields.Add(new("loaner", "scan", $"Loaner for {who.Name} now (scan its asset tag, or leave empty)", Options: Ideas(_st.Spares())));
        AskForm("Send for repair", $"Send {d.Tagged} for repair? It can't be handed out until it comes back.{(who == null ? "" : $"\n\nIt is {who.Name}'s ({who.Key}): they stay on the repair{(d.Holder == null ? "" : ", and it is checked in from them")}.")}", "Send for repair", fields,
            f => Say(_st.StartRepair(d, f["problem"], f["ticket"], f["warranty"] == "true", owner, f["loaner"])));
    }

    void AskRepairLoaner(Device d)
    {
        var r = _st.OpenRepair(d)!;
        AskForm("Hand out a loaner", $"Lend {r.Who} a device while {d.Asset} is in repair. Scan or type its asset tag.", "Hand out", [new("loaner", "scan", "Loaner's asset tag", "", true, Ideas(_st.Spares(8)))], f => Say(_st.RepairLoaner(r.Id, f["loaner"])));
    }

    void AskRepairDone(Device d)
    {
        var r = _st.OpenRepair(d)!;
        var next = new List<Option>();
        if (r.PersonId != null)
        {
            next.Add(new("back", $"Repaired: give it back to {r.PersonName} now{(r.LoanerOut ? $" (they are here with loaner {r.Loaner})" : "")}"));
            if (r.State != "Ready") next.Add(new("hold", $"Repaired: ready for pickup, kept for {r.PersonName} until they come in"));
        }
        next.Add(new("spare", "Repaired: make it a spare"));
        next.Add(new("dead", "Can't be repaired: mark it broken"));
        AskForm("Back from repair", $"{d.Tagged} is back: {r.Problem}.{(r.PersonId == null ? "" : $" It is {r.Who}'s{(r.LoanerOut ? $"; they have loaner {r.Loaner}" : "")}.")}", "Done",
            [new("next", "choice", "What happens to it now", r.PersonId == null ? "spare" : r.State == "Ready" || r.LoanerOut ? "back" : "hold", true, next), new("note", "text", "Note (optional): what was done, parts")],
            f => Say(_st.FinishRepair(r.Id, f["next"], f["note"])));
    }

    void FinishRepair(long id, string next) => Try(next == "hold" ? "NOT CHANGED" : "NOT SWAPPED BACK", () => Say(_st.FinishRepair(id, next)));

    void AskMaintenance(long id, string note)
    {
        var d = _st.GetDevice(id);
        AskForm("Log maintenance", $"What was done to {d.Tagged}?", "Log it",
            [new("type", "choice", "What was done", "", true, Ideas(_st.Settings.MaintenanceTypes)), new("ticket", "digits", "Helpdesk ticket # (if there is one)"), new("note", "text", "Notes (optional): parts, what was wrong", note)],
            f => Say(_st.LogMaintenance(d, f["type"], f["note"], f["ticket"])));
    }

    void AskDue(long id)
    {
        var d = _st.GetDevice(id);
        if (d.Holder is not { Loan: true } h) return;
        var now = Words.Parse(h.Due ?? "")?.LocalDateTime is { } due && due > _st.Now.LocalDateTime ? due : _st.DefaultDue();
        AskForm("Due date", $"When is {d.Asset} due back from {h}? It is {Words.Due(h.Due, _st.Now).Replace("OVERDUE", "overdue")} now. Leave it empty for no due date.", "Save",
            [new("due", "when", "Due back", now.ToString("yyyy-MM-ddTHH:mm", CultureInfo.InvariantCulture))], f => Say(_st.SetDue(d, When(f["due"]))));
    }

    static readonly string[] StolenIdeas = ["Stolen from the student", "Stolen at school", "Stolen from a car", "Taken in a break-in", "Missing, believed stolen"],
        LostIdeas = ["Lost by the student", "Lost at school", "Left on a bus", "Missing from a cart"];

    void AskGone(Device d) => AskForm("Lost or stolen", $"Mark {d.Tagged} as lost or stolen? It can't be handed out, and if it is ever scanned the station says so.{(d.Holder == null ? "" : $"\n\nIt is checked in from {d.Holder} first.")}{(d.Condition == "InRepair" ? "\n\nIts repair is closed." : "")}", "Mark it",
        [new("kind", "choice", "Which", "", true, [new("lost", "Lost"), new("stolen", "Stolen")]), new("what", "text", "What happened", "", true, [.. Ideas(LostIdeas, "kind=lost"), .. Ideas(StolenIdeas, "kind=stolen")]), new("police", "text", "Police report number (if there is one)")],
        f => Say(_st.ReportGone(d, f["kind"] == "lost", f["what"], f["police"])));

    void AskCondition(long id, string condition)
    {
        var d = _st.GetDevice(id);
        var back = condition == "InService";
        var (title, text, button, ideas) = condition switch
        {
            "Broken" => ("Mark as broken", $"Mark {d.Tagged} as broken?\n\nIt stays in the list but can't be handed out until you put it back in service.", "Mark broken", Station.RepairProblems),
            "Decommissioned" => ("Decommission", $"Decommission {d.Tagged}?\n\nIt will never be handed out again. Its records are kept.", "Decommission",
                ["Beyond repair", "End of life", "Kept for parts", "Sent for recycling"]),
            _ when d.Condition == "NotCollected" => ("Handed in", $"Mark {d.Tagged} as handed in? It becomes a spare.\n\nIt is marked {d.ConditionText}.\n\nTo take many in at once, use Bulk return and scan them.", "Handed in", ["Handed in", "Found", "Returned to the office"]),
            _ when d.Gone => ("Recovered", $"Put {d.Tagged} back in service as a spare?\n\nIt is marked {d.ConditionText}.", "Recovered", ["Returned by police", "Found at school", "Returned by the family", "Turned in by someone", "Marked by mistake"]),
            _ => ("Back in service", $"Put {d.Tagged} back in service as a spare?\n\nIt is marked {d.ConditionText}.", "Back in service", ["Repaired", "Marked by mistake", "Found"]),
        };
        AskReason(title, text, button, ideas, why => Say(_st.SetCondition(d, back ? "InService" : condition, why)));
    }
}
