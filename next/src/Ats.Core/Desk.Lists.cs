using System.Globalization;

namespace Ats.Core;

/// <summary>Collection days, audits, settings and who is signed in, at the scan desk.</summary>
public sealed partial class Desk
{
    /// <summary>The collection day being worked on.</summary>
    public long? Collection { get; private set; }
    /// <summary>The audit being worked on.</summary>
    public long? AuditId { get; private set; }
    /// <summary>In an audit, two scans a device: its label, then the maker's serial sticker.</summary>
    public bool CheckLabels { get; private set; }
    /// <summary>A label waiting for the serial on the device it is on.</summary>
    public Device? Label { get; private set; }

    // ------------------------------------------------------------ who is signed in

    /// <summary>True, and says so, when nothing may be changed until somebody signs in.</summary>
    bool SignInNeeded()
    {
        if (!_st.NeedsSignIn) return false;
        Say("SIGN IN FIRST", Station.SignInFirst, "warn");
        return true;
    }

    /// <summary>A question that was open stays open.</summary>
    public void SignIn(string email) => Try("NOT SIGNED IN", () => { var r = _st.SignIn(email); if (Busy) return; Drop(); Say(r); });
    public void SignInFailed(string why) { if (!Busy) Say("NOT SIGNED IN", why, "error"); }

    public void SignOut()
    {
        if (Busy || _st.SignedIn == "") return;
        Drop(); Say(_st.SignOut());
    }

    public void SaveSettings(IReadOnlyDictionary<string, string> values)
    {
        if (Busy || SignInNeeded()) return;
        Try("SETTINGS NOT SAVED", () => { Say(_st.SaveSettings(values)); Reload = true; });
    }

    // ------------------------------------------------------------ collection days

    static IReadOnlyList<string> Ticked(Form f, string kind) => [.. f["values"].Split('\n').Where(v => v.StartsWith(kind + ":", StringComparison.Ordinal)).Select(v => v[(kind.Length + 1)..])];

    List<Option> Groups(bool schools) =>
    [
        .. _st.Grades().Select(g => new Option($"Grade:{g}", g, "kind=Grade")), .. _st.Homerooms().Select(h => new Option($"Homeroom:{h}", h, "kind=Homeroom")),
        .. schools ? _st.Buildings().Select(b => new Option($"School:{b}", b, "kind=School")) : [],
    ];

    /// <summary>Picks the collection day to work on. Null: back to the list of them.</summary>
    public void OpenCollection(long? id)
    {
        if (Busy) return;
        if (Mode != ScanMode.Collect) { Mode = ScanMode.Collect; Drop(); }
        Collection = id; ShowCollection();
    }

    void ShowCollection()
    {
        if (Collection is not { } id) { Say("COLLECTION DAYS", "Start one, or pick one to carry on with.", "idle"); return; }
        Try("NO COLLECTION", () => { var l = _st.GetList("collection", id); Say(l.Info.Name == "" ? l.Key : l.Info.Name, $"{_st.Progress(l)} Scan each device as it comes in. The student isn't scanned.", "info"); });
    }

    void AskCollection()
    {
        const string year = "End of the school year"; var reasons = _st.Settings.CheckInReasons;
        AskForm("Start a collection day", "Who should be handing a device in? The list is fixed when you start.", "Start",
        [
            new("kind", "choice", "Collect from", "Grade", true, [.. Station.CollectionKinds.Select(k => new Option(k.Key, k.Text))]), new("values", "many", "Which", "", false, Groups(false)),
            new("name", "text", "Name", $"Collection {_st.Now.LocalDateTime.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture)}", true),
            new("reason", "text", "Reason recorded with each check-in (optional)", reasons.Contains(year) ? year : "", false, Ideas(reasons)),
        ], f => { var (id, r) = _st.StartCollection(f["name"], f["kind"], Ticked(f, f["kind"]), f["reason"]); Collection = id; Say(r); });
    }

    void CollectScan(string value, Found found)
    {
        if (Collection is not { } id) { Say("WHICH COLLECTION?", $"Start one or pick it in the list first, then scan {found.Device?.Asset ?? "the device"}. Nothing was done.", "warn"); return; }
        if (found.Device is not { } d)
        {
            if (_st.FindPerson(value) is { } p) Say("SCAN THE DEVICE", $"That is {p}'s card. A collection day needs only the device. Nothing changed.", "warn");
            else NotADevice(value, "Nothing changed.");
            return;
        }
        var owner = d.Holder?.PersonId;
        Try("NOT CHECKED IN", () =>
        {
            var r = _st.Collect(_st.GetList("collection", id), d);
            Say(r, buttons: d.Holder is { Loan: true } ? [new("Check loaner in", "main", () => Try("LOANER NOT CHANGED", () => Say(_st.LoanBack(d))))] : r.Undo != "" ? ConditionButtons(d, owner) : DeviceButtons(d));
        });
    }

    // ------------------------------------------------------------ audits

    /// <summary>Picks the audit to work on. Null: back to the list of them.</summary>
    public void OpenAudit(long? id)
    {
        if (Busy) return;
        if (Mode != ScanMode.Audit) { Mode = ScanMode.Audit; Drop(); }
        Label = null; AuditId = id; ShowAudit();
    }

    void ShowAudit()
    {
        if (AuditId is not { } id) { Say("AUDITS", "Start one, or pick one to look at or carry on with.", "idle"); return; }
        Try("NO AUDIT", () => Say(Station.AuditTitle(_st.GetList("audit", id)), CheckLabels ? "Checking labels: scan a device's asset tag, then the serial number on the maker's sticker." : "Scan each device. Anything that doesn't add up is flagged. Nothing is changed.", "info"));
    }

    /// <summary>A new audit (null), or what this one is called and should find.</summary>
    void AskAudit(long? id)
    {
        var a = id is { } i ? _st.GetList("audit", i) : null;
        AskForm(a == null ? "Start an audit" : "What this audit should find", "Say what should be there, and what isn't scanned is listed as missing.", a == null ? "Start" : "Save",
        [
            new("kind", "choice", "It should find", a?.Info.Kind ?? "", false, [.. Station.AuditKinds.Where(k => k.Key != "School" || _st.Buildings().Count > 0).Select(k => new Option(k.Key, k.Text))]),
            new("values", "many", "Which", a == null ? "" : string.Join('\n', a.Info.Values.Select(v => $"{a.Info.Kind}:{v}")), false, Groups(true)),
            new("name", "text", "Name (optional), for example Room 12", a?.Info.Name ?? ""),
        ], f =>
        {
            if (a != null) { Say(_st.SetExpected(a.Id, f["name"], f["kind"], Ticked(f, f["kind"]))); return; }
            var (made, r) = _st.StartAudit(f["name"], f["kind"], Ticked(f, f["kind"])); AuditId = made; Label = null; Say(r);
        });
    }

    public void SetCheckLabels(bool on) { if (Busy) return; CheckLabels = on; Label = null; if (Mode == ScanMode.Audit) ShowAudit(); }

    void AuditScan(string text)
    {
        if (AuditId is not { } id) { Say("WHICH AUDIT?", "Start one or pick it in the list first. Nothing was done.", "warn"); return; }
        var value = Words.CleanSerial(text, _st.Settings); var found = _st.Find(value);
        if (found.Device == null && _st.FindPerson(value) is { } p) { Say("STUDENT CARD", $"That is {p}'s card. An audit is only of devices. Nothing was added.", "warn"); return; }
        if (found.Device == null && Label == null && _st.LooksLikeStudent(value))
        {
            Say("UNKNOWN STUDENT", $"'{value}' looks like a student ID, but that student is not on the list. Nothing was added.", "error", new BannerButton("Add it as a device", "plain", () => Audited(id, null, value, null)));
            return;
        }
        if (!CheckLabels) { Audited(id, found.Device, value, null); return; }

        if (Label is not { } label)
        {
            if (found.Device is not { } d) { Say("NO LABEL TO CHECK", $"'{value}' isn't tagged here, so there is no label to check. Scan the asset tag on the device.", "error"); return; }
            Label = d; Select = "d" + d.Id;
            Say($"LABEL {d.Asset}", "Now scan the serial number barcode on the maker's sticker of that device. Esc cancels.", "info");
        }
        else if (found.UnusedAsset != "" || (found.Device is { } x && !value.Equals(x.Serial, StringComparison.OrdinalIgnoreCase)))
            Say("THAT IS AN ASSET TAG", $"Scan the serial number on the maker's sticker of the device labelled {label.Asset}, or press Esc to start again.", "warn");
        else if (found.Device == null)
            Say("NOT A SERIAL IN THE RECORDS", $"'{value}' may be another barcode on the sticker, like a part number. Scan the one marked S/N. If this is the serial, {label.Asset} is on the wrong device.", "error", new BannerButton("It is the serial", "plain", () => Audited(id, null, value, label)));
        else Audited(id, found.Device, value, label);
    }

    void Audited(long id, Device? d, string value, Device? label) => Try("NOT ADDED", () =>
    {
        var r = _st.Audit(_st.GetList("audit", id), d, value, label);
        Label = null; if (d != null) Select = "d" + d.Id;
        // What was flagged can often be put right on the spot.
        Say(r, buttons: d == null || r.Undo == "" ? [] : [.. DeviceActions(d).Where(a => a.Name is "found" or "service" or "repairdone").Select(a => new BannerButton(a.Text, "plain", () => Do(d.Id, a.Name)))]);
    });
}
