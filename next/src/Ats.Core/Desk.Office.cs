namespace Ats.Core;

/// <summary>
/// The front office's loaner desk (Invoke-OfficeDeviceScan, Start-OfficeLoanHold and Test-LoanerScan). One kind of
/// scanning: a card and a loaner lends it, a loaner alone comes back, and a broken device alone goes in repair.
/// </summary>
public sealed partial class Desk
{
    /// <summary>A loaner picked for a student: it waits for the device it stands in for. Once: why something that isn't a loaner is lent.</summary>
    public sealed record WaitingLoan(Person Person, Device Loaner, string Once, DateTimeOffset At);
    /// <summary>Getting a device out of a bag takes longer than a second scan.</summary>
    const int LoanHoldSeconds = 600;
    WaitingLoan? _loan;
    string _told = "";

    public WaitingLoan? HeldLoan => _loan;
    public int SecondsLoanLeft => _loan is { } l ? Math.Max(0, (int)Math.Ceiling((l.At.AddSeconds(LoanHoldSeconds) - _st.Now).TotalSeconds)) : 0;

    /// <summary>True, and says so, when this is the front office: IT does this.</summary>
    bool ItDoes()
    {
        if (!_st.Office) return false;
        Say("ASK IT", Station.ItDoesThat, "warn");
        return true;
    }

    // ------------------------------------------------------------ turning it on and off

    /// <summary>After the records changed as a whole: the desk is what they say it is, and nothing from before can be undone.</summary>
    void MatchMode()
    {
        Drop(); _undo.Clear(); Cart = null; Slot = 0; _counted = null; _unknown.Clear(); Collection = null; AuditId = null; RecycleId = null; ClearPile(); BulkSwap = BulkReturn = false;
        if (_st.Office) Mode = ScanMode.Desk; else if (Mode == ScanMode.Desk) Mode = ScanMode.HandOut;
    }

    void AskOffice()
    {
        if (_st.Office)
            AskForm("Change this computer back to a tech desk", "Hand-outs, check-ins, tagging and everything else can be done on it again.", "Change it back", _st.OfficePin ? [new("pin", "pin", "The front office PIN", Required: true)] : [], f => Changed(_st.LeaveOffice(f["pin"])));
        else
            AskForm("Make this the front office desk", $"{(_st.Here == "" ? "" : $"For {_st.Here}. ")}It lends loaners and takes them back, takes in broken devices, and marks what is missing. Everything else is hidden and refused until it is changed back here.\n\nWith a PIN, only somebody who knows it can change it back.", "Make it the front office",
                [new("pin", "pin", "PIN, 4 characters or more (optional)"), new("again", "pin", "The PIN again")], f =>
                {
                    if (f["pin"] != f["again"]) throw new RefusedException("The two PINs are not the same.");
                    Changed(_st.UseOffice(f["pin"]));
                });
        void Changed(Result r) { MatchMode(); Say(r); Reload = true; }
    }

    /// <summary>The page was opened. Once a day for each person, it starts with the loaners that are late.</summary>
    public void Opened()
    {
        if (!_st.Office || Busy || HeldPerson != null || HeldDevice != null || _loan != null || _st.NeedsSignIn) return;
        var today = $"{_st.Now.ToLocalTime():yyyy-MM-dd} {_st.SignedIn}";
        if (_told == today || _st.LateLoans() is not { Count: > 0 } late) return;
        _told = today;
        Say(late.Count == 1 ? "1 OVERDUE LOANER" : $"{late.Count} OVERDUE LOANERS", $"{string.Join("; ", late.Take(3).Select(d => $"{d.Asset} with {d.Holder}, {Words.Due(d.Holder!.Due, _st.Now).Replace("OVERDUE", "overdue")}"))}{(late.Count > 3 ? $"; and {late.Count - 3} more" : "")}. {(late.Count == 1 ? "It is" : "They are")} at the top of the Loaners list.", "warn");
    }

    // ------------------------------------------------------------ what is waiting

    string Waiting => _loan is { } l ? $" {l.Loaner.Asset} is still held for {l.Person.Name}." : HeldPerson is { } p ? $" Still holding {p}." : HeldDevice is { } d ? $" {d.Asset} is still waiting for its student." : "";

    BannerButton[] LoanButtons() => _loan == null ? [] : [new("Skip (no device)", "main", () => LendHeld(null))];

    bool LoanExpired()
    {
        if (_loan is not { } l || (_st.Now - l.At).TotalSeconds <= LoanHoldSeconds) return false;
        Drop();
        Say("LOANER NOT LENT", $"Nothing was done. {l.Loaner.Asset} was held for {l.Person} for more than {LoanHoldSeconds / 60} minutes. Start again with their card.", "warn");
        return true;
    }

    // ------------------------------------------------------------ a scan

    /// <summary>True when what was waiting had waited too long: this scan does nothing, because it may not belong with it.</summary>
    bool DeskExpired()
    {
        if (LoanExpired()) return true;
        if (!Expired()) return false;
        Say("WAITED TOO LONG", $"Nothing was done. {_expiredPerson?.ToString() ?? _expiredDevice?.Asset} was waiting for more than {_st.Settings.StudentHoldSeconds} seconds. Scan the student's card again, then the loaner.", "warn");
        return true;
    }

    /// <summary>A card, or something that isn't a device.</summary>
    void DeskScan(string value, Found found)
    {
        if (DeskExpired()) return;
        if (_st.FindPerson(value) is { } p) { DeskPerson(p); return; }
        if (found.UnusedAsset != "") Say("NOT TAGGED YET", $"{found.UnusedAsset} is an asset ID that is not on any device yet. Give it to IT. Nothing was done.{Waiting}", "error", LoanButtons());
        else if (_st.LooksLikeStudent(value)) Say("UNKNOWN STUDENT", $"'{value}' looks like a student ID, but that student is not on the list. Nothing was done.{Waiting}", "error", LoanButtons());
        else Say("NOT A TAGGED DEVICE", $"'{value}' is not an asset tag or serial of a device in the records. Nothing was done.{Waiting}", "error", LoanButtons());
    }

    void DeskPerson(Person p)
    {
        if (p.Staff) { Say("NOT A STUDENT", $"{p} is on the staff list. IT lends to staff. Nothing was done.{Waiting}", "warn", LoanButtons()); return; }
        if (_st.AtOther(p)) { ShowOtherSchool(p, Waiting, LoanButtons()); return; }
        if (_loan is { } l && l.Person.Id == p.Id) { ShowLoan(); return; }
        // Somebody else's turn.
        var before = l0(); var waiting = HeldDevice;
        Drop();
        var own = _st.DevicesOf(p); var info = p.Info == "" ? "" : $" ({p.Info})";
        if (own.Count > 0) Select = "d" + own[0].Id;
        if (_st.DevicesOf(p, loans: true) is [var has, ..])
        {
            Hold(p); Select = "d" + has.Id;
            Say($"HAS LOANER {has.Asset}", $"{before}{p}{info} has loaner {has.Asset}, {Words.Due(has.Holder!.Due, _st.Now)}. Scan it to take it back.{(waiting == null ? "" : $" {waiting.Asset} was not lent: one loaner at a time.")} Esc cancels.", "warn");
            return;
        }
        if (waiting != null) { PickLoaner(p, waiting, ""); return; }
        Hold(p);
        var repair = _st.WaitingFor(p);
        var theirs = repair is { State: "Ready" } ? $" {repair.Asset} is repaired and kept for them: scan it to hand it back." : repair != null ? $" {repair.Asset} is in repair." : own.Count > 0 ? $" They have {Station.Names(own)}." : " They have no device on record.";
        Say($"STUDENT: {p.Name}", $"{before}{p.Key}{info}.{theirs} Scan a loaner to lend it. Esc cancels.", "info");

        string l0() => _loan is { } was ? $"{was.Loaner.Asset} was not lent to {was.Person.Name}. " : "";
    }

    /// <summary>A device, found if it was missing. Found: what to say of that; Undo for it is still possible while nothing else is done.</summary>
    void DeskDevice(Device d, Result? found)
    {
        if (DeskExpired()) return;
        if (_st.AtOther(d)) { Say($"BELONGS TO {d.Building}", $"{d.Tagged} belongs to {d.Building}, and this is the front office of {_st.Here}. Give it to IT. Nothing was done.{Waiting}", "warn", LoanButtons()); return; }
        if (d.Holder is { Loan: true })
        {
            // Back, whoever hands it in. One that came back unseen can be lent again with a second scan.
            var held = Waiting; var buttons = LoanButtons();
            Try("LOANER NOT CHANGED", () => TakeBack(d, held, buttons));
            return;
        }
        if (d.Loaner && d.Holder == null) { DeskLoaner(d); return; }
        if (d.Type != WorkingOn) { Say("WRONG DEVICE TYPE", $"{d.Asset} is recorded as {d.Type}. This desk takes {WorkingOn} devices: give it to IT. Nothing was done.{Waiting}", "error", LoanButtons()); return; }
        if (d.Holder != null && _st.RepairOfLoaner(d) is { } mine)
        {
            Say($"LOANER {d.Asset}", $"IT handed {d.Asset} out while {mine.Asset} is in repair. {(mine.State == "Ready" ? $"{mine.Asset} is repaired: scan that one to hand it back, and keep {d.Asset} here." : $"Give it to IT if it is broken, or if {mine.Asset} is back.")} Nothing was done.{Waiting}", "warn", LoanButtons());
            return;
        }
        var repair = _st.OpenRepair(d);
        if (_loan is { } l)
        {
            if (repair is { State: "Ready", PersonId: { } theirs } && theirs == l.Person.Id) { HandBack(d, repair, $"{l.Loaner.Asset} was not lent. "); return; }
            var other = d.Holder != null && d.Holder.PersonId != l.Person.Id || repair is { PersonId: { } whose } && whose != l.Person.Id;
            if (other) { Say("NOT THEIR DEVICE", $"{d.Asset} is somebody else's, not {l.Person.Name}'s. Nothing was done. Scan their own device, or choose Skip.{Waiting}", "warn", LoanButtons()); return; }
            LendHeld(d);
            return;
        }
        if (HeldPerson is { } p && (d.Holder != null && d.Holder.PersonId != p.Id || repair is { PersonId: { } owner } && owner != p.Id))
        {
            Say("NOT THEIR DEVICE", $"{d.Asset} is somebody else's, not {p.Name}'s. Nothing was done. Scan {p.Name}'s own device, or a loaner. To send this one for repair, press Esc and scan it on its own.{Waiting}", "warn");
            return;
        }
        if (repair is { State: "Ready", PersonId: not null }) { HandBack(d, repair); return; }
        if (repair != null) { Say($"IN REPAIR {d.Asset}", $"{d.Asset} is {(repair.State == "Ready" ? "repaired, with no student on its repair: IT says where it goes" : "already in repair. IT marks it repaired, and brings it back to the office")}.{Waiting}", "info"); return; }
        if (found != null && d.InService)
        {
            // Turned up, which doesn't mean broken.
            Say(found, after: $" {(d.Holder is { } h ? $"It is {h.Name}'s." : "Nobody has it.")} If it is broken, scan it again or choose Send for repair. If it isn't, {(d.Holder == null ? "keep it for IT" : "hand it back to them")}.{Waiting}", buttons: new BannerButton("Send for repair", "plain", () => TakeIn(d)));
            return;
        }
        if (HeldPerson is { } q && d.Holder == null && d.InService && _st.NotLentOnce(d) == "")
        {
            Say($"{d.Asset} IS NOT A LOANER", $"{d.Tagged} is a spare, not in the loaner pool. Scan a loaner, or lend this one to {q.Name} just this once: IT sees it marked one-time. If it is the broken device {q.Name} brought, send it for repair. Esc cancels.", "warn",
                new BannerButton("Lend once...", "main", () => AskOnce(d)), new BannerButton("Send for repair", "plain", () => TakeIn(d)));
            return;
        }
        TakeIn(d);
    }

    void TakeBack(Device d, string held, params BannerButton[] buttons)
    {
        var r = _st.LoanBack(d);
        if (!d.Loaner || !d.InService || buttons.Length > 0) { Say(r, after: held, buttons: buttons); return; }
        Say(r, after: held + (HeldPerson is { } p ? $" Scan it again to lend it to {p.Name}." : ""), buttons: new BannerButton("Send for repair...", "plain", () => AskRepair(d.Id, null, "")));
    }

    /// <summary>One in the pool.</summary>
    void DeskLoaner(Device d)
    {
        if (!d.InService)
        {
            Say($"LOANER {d.Asset}", $"{d.Tagged} is {d.ConditionText}, so it can't be lent. {(d.RepairId != null ? "IT marks it repaired." : "Give it to IT.")}{Waiting}", "warn", LoanButtons());
            return;
        }
        if (_loan is { } l)
        {
            if (l.Loaner.Id == d.Id) ShowLoan();
            else Say($"HOLDING LOANER {l.Loaner.Asset}", $"It is for {l.Person.Name}. Scan the device they brought first, or choose Skip. To lend {d.Asset} instead, press Esc and start with their card.", "warn", LoanButtons());
            return;
        }
        if (HeldPerson is { } p) { PickLoaner(p, d, ""); return; }
        Hold(d);
        Say($"LOANER {d.Asset}", $"Now scan the student's card, or type their name, to lend {d.Asset} to them. Esc cancels.", "info");
    }

    /// <summary>This loaner for this student. When their own is in repair already there is nothing to wait for.</summary>
    void PickLoaner(Person p, Device d, string once)
    {
        if (_st.DevicesOf(p, loans: true) is [var has, ..]) { Hold(p); Say("LOANER NOT LENT", $"{p} already has loaner {has.Asset}. Scan it to take it back first.", "error"); return; }
        Drop();
        if (_st.DevicesOf(p).Count == 0) { Try("LOANER NOT LENT", () => Say(_st.OfficeLend(p, d, null, once), buttons: DueButton(d))); return; }
        _loan = new(p, d, once, _st.Now);
        ShowLoan();
    }

    void ShowLoan()
    {
        if (_loan is not { } l) return;
        Say($"LOANER {l.Loaner.Asset} FOR {l.Person.Name}", $"Now scan the device they brought (theirs: {Station.Names(_st.DevicesOf(l.Person))}). It goes in repair, and {l.Loaner.Asset} is lent. If they have no device with them (lost, at home), choose Skip: theirs is marked missing. Esc cancels.", "info", LoanButtons());
    }

    BannerButton DueButton(Device d) => new("Due date...", "plain", () => AskDue(d.Id));

    /// <summary>Broken: what they brought. Null: nothing.</summary>
    void LendHeld(Device? broken)
    {
        if (_loan is not { } l || LoanExpired()) return;
        try { var r = _st.OfficeLend(l.Person, l.Loaner, broken, l.Once); Drop(); Say(r, buttons: DueButton(l.Loaner)); Select = "d" + l.Loaner.Id; }
        catch (RefusedException e) { Say("LOANER NOT LENT", e.Message + Waiting, "error", LoanButtons()); }
    }

    void AskOnce(Device d)
    {
        if (HeldPerson is not { } p) return;
        AskReason("Lend it once", $"{d.Asset} is not a loaner. Lend it to {p} just this once? IT sees the loan marked one-time, with the reason.", "Lend once", ["No loaners left", "The loaners are all charging", "Needs this one for a test"], why => PickLoaner(p, d, why));
    }

    /// <summary>In repair, in one scan. What is wrong with it is in the teacher's ticket.</summary>
    void TakeIn(Device d) => Try("NOT SENT FOR REPAIR", () =>
    {
        d = _st.GetDevice(d.Id);
        var p = HeldPerson; var who = d.Holder?.PersonId ?? p?.Id;
        var r = _st.StartRepair(d, Station.OfficeProblem, owner: who);
        if (p != null) Hold(p);
        var owner = who is { } id && p == null && d.Holder is { } h ? _st.FindPerson(h.PersonKey) : null;
        Say(r, after: p != null ? $" Scan a loaner to lend it to {p.Name}, or press Esc." : "", buttons: owner is { Staff: false } && !_st.AtOther(owner) ? [new($"Lend {owner.Name} a loaner", "plain", () => DeskPerson(owner))] : []);
    }, Waiting);

    /// <summary>Repaired, and its student is here for it.</summary>
    void HandBack(Device d, Repair r, string before = "")
    {
        Drop();
        // IT handed one out as their own meanwhile, and a student has one device: it has to be here.
        if (r is { LoanerOut: true, LoanerId: { } id } && _st.GetDevice(id).Holder is { Loan: false })
        {
            AskYesNo("Is the other one here?", $"{r.Who} has {r.Loaner} while {d.Asset} was in repair. It is checked in when {d.Asset} is handed back.\n\nHave they given you {r.Loaner}?", "Yes, I have it", Back, () => Say("NOT HANDED BACK", $"{before}{d.Asset} stays here until they bring {r.Loaner}.", "warn"));
            return;
        }
        Back();
        void Back() => Try("NOT HANDED BACK", () => Say(_st.FinishRepair(r.Id, "back", "handed back at the front office"), before));
    }

    /// <summary>What the front office can do with a device, on its panel.</summary>
    List<DeskAction> OfficeActions(Device d)
    {
        var list = new List<DeskAction>();
        if (_st.AtOther(d) || d.Gone) return list;
        var repair = _st.OpenRepair(d);
        if (d.Holder is { Loan: true }) { list.Add(new("loanback", "Check loaner in", true)); list.Add(new("due", "Due date...")); }
        else if (d is { Loaner: true, Holder: null, InService: true }) list.Add(new("lend", "Lend...", true));
        if (repair != null)
        {
            if (repair is { State: "Ready", PersonId: not null } && d.Holder == null) list.Add(new("swapback", $"Give back to {repair.PersonName}", true));
            list.Add(new("repairticket", "Repair ticket #..."));
        }
        if (d.MissingSince != "") list.Add(new("found", "Found", true));
        if (repair == null && d.Holder is not { Loan: true } && d.Condition is "InService" or "Broken" or "NotCollected" or "InRepair" && d.Type == WorkingOn) list.Add(new("repair", "Send for repair..."));
        if (d.MissingSince == "" && d.Condition != "Decommissioned" && repair == null) list.Add(new("missing", "Mark missing"));
        return list;
    }
}
