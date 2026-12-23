namespace Ats.Core;

/// <summary>Sharing with a front office: connecting the Sheet, and what IT decides when both did something to the same device.</summary>
public sealed partial class Desk
{
    /// <summary>A Sheet to connect. The hub does that, because it has to talk to Google.</summary>
    public sealed record Join(string School, string Sheet, string Passphrase);

    public Join? Joining { get; set; }
    /// <summary>The Sheets that were disconnected: their keys can go.</summary>
    public List<string> Left { get; } = [];
    public bool SyncNow { get; set; }
    /// <summary>Whether Google Sheets has been allowed on this computer, and what a link's Sheet is. Both are the hub's to know.</summary>
    public Func<bool> SheetsAllowed { get; set; } = () => false;
    public Func<string, string> SheetId { get; set; } = link => link;

    void DoShare(long id, string action) => Try("NOT CHANGED", () =>
    {
        if (action == "sync") { SyncNow = true; return; }
        if (action == "connect") { AskJoin(id); return; }
        if (action != "leave" || _st.Shares().Find(s => s.Id == id) is not { } s) return;
        var waiting = s.Waiting == 0 ? "" : s.It ? "" : $"\n\n{(s.Waiting == 1 ? "1 thing" : $"{s.Waiting} things")} done here {(s.Waiting == 1 ? "hasn't" : "haven't")} reached IT yet, and won't.";
        AskYesNo("Disconnect this Google Sheet?", $"{(s.It ? $"The front office of {s.School} keeps working with what it has, but nothing it does arrives here any more, and it gets nothing new." : "This front office keeps working with what it has, but IT doesn't see what is done here any more, and nothing new comes from IT.")}{waiting}",
            "Yes, disconnect", () => Try("NOT DISCONNECTED", () => { var r = _st.DisconnectShare(id); Left.Add(s.Sheet); Say(r); }), () => Say("Ready", "Nothing was changed.", "idle"));
    });

    void AskJoin(long schoolId)
    {
        if (!SheetsAllowed()) throw new RefusedException("Allow Google Sheets on this computer first, with the button in Settings.");
        if (_st.Office)
        {
            AskForm("Connect to IT", "Type the 6-digit code IT read out, then scan the setup card on IT's screen, or put in the USB stick with the card. Then this computer gets IT's records of this school, in place of the ones it has.", "Connect",
                JoinFields(), f => StartJoin("", f));
            return;
        }
        var all = _st.Schools();
        if (all.Count == 0)
        {
            Say("ADD A SCHOOL FIRST", "A front office is for one school, and there is no school in the list yet. Add it with its OU in Google: the front office gets the students in that OU.", "warn", new BannerButton("Add a school...", "main", () => AskSchool(null)));
            return;
        }
        var shared = _st.Shares().Select(s => s.School).ToHashSet();
        var open = all.Where(s => !shared.Contains(s.Name)).ToList();
        if (open.Count == 0) throw new RefusedException("Every school in the list has a front office already. Add the school first, or disconnect its Sheet.");
        var at = open.Find(s => s.Id == schoolId) ?? open.Find(s => s.Name == _st.Here) ?? (open.Count == 1 ? open[0] : null);
        var noOu = (at == null ? open : [at]).Where(s => s.Ou == "").Select(s => s.Name).ToList();
        var warn = noOu.Count == 0 ? "" : $"\n\n{string.Join(", ", noOu)} {(noOu.Count == 1 ? "has" : "have")} no OU in the list of schools, so {(noOu.Count == 1 ? "its" : "their")} front office would get no students. Change the school first, under Schools.";
        var school = at != null && schoolId != 0 ? [] : new[] { new Field("school", "choice", "School", at?.Name ?? "", true, Ideas(open.Select(s => s.Name))) };
        AskForm(at != null && schoolId != 0 ? $"Connect the front office of {at.Name}" : "Connect a front office",
            $"1. In the ATS-Next shared drive, make a folder for the school with limited access, and an empty Google Sheet in it.\n2. Share the folder with the front office's account.\n3. Paste the Sheet's link here.\n\nATS makes the passphrase itself, and then shows a setup card for the front office: a QR code to scan there, or a file for a USB stick, with a 6-digit code to read out.{warn}", "Connect",
            [.. school, new("sheet", "text", "Link of the Google Sheet", "", true)], f =>
            {
                var name = school.Length == 0 ? at!.Name : f["school"];
                StartJoin(name, f["sheet"], SetupCard.NewPassphrase());
                _making = name;
            });
    }

    /// <summary>Add a school's Sheet, made by ATS in the ATS-Next drive: connected at once, with a passphrase ATS makes, and the setup card follows.</summary>
    public void ConnectMade(string school, string link)
    {
        if (_st.Office) throw new RefusedException("A front office doesn't connect other schools.");
        if (_st.Shares().Any(s => s.School == school)) throw new RefusedException($"{school} has a front office already.");
        StartJoin(school, link, SetupCard.NewPassphrase());
        _making = school;
    }

    // ------------------------------------------------------------ the setup card

    /// <summary>The school IT is connecting now: when it works, its setup card is shown.</summary>
    string? _making;
    /// <summary>The last card made here, kept only in memory so it can be shown again. Never saved or logged.</summary>
    (string School, string Text, string Code, DateTimeOffset Until)? _card;
    /// <summary>The card file the front office used: deleted once it has connected.</summary>
    string? _usedFile;
    /// <summary>Where USB sticks are. The tests point it at a folder.</summary>
    public Func<IReadOnlyList<string>> UsbRoots { get; set; } = SetupCard.RemovableRoots;

    void MakeCard(string school, Join j)
    {
        var code = SetupCard.NewCode(); var until = _st.Now + SetupCard.Lasts;
        _card = (school, SetupCard.Make(new(school, j.Sheet, j.Passphrase, until), code), code, until);
    }

    void ShowCard()
    {
        if (_card is not { } c) return;
        if (_st.Now > c.Until) { _card = null; Say("SETUP CARD RAN OUT", $"The setup card for {c.School} ran out. For a new one, disconnect its Sheet, make a new empty Sheet in the school's folder, and connect that.", "warn"); return; }
        var rows = QrCode.Encode(c.Text);
        var qr = string.Join('\n', Enumerable.Range(0, rows.GetLength(0)).Select(y => new string([.. Enumerable.Range(0, rows.GetLength(1)).Select(x => rows[y, x] ? '1' : '0')])));
        AskForm($"Setup card for {c.School}",
            $"At the front office: Settings, Make this the front office desk. Type the code, then scan this QR code with the barcode scanner (or save it to a USB stick and put that in there).\n\nCode: {SetupCard.Spaced(c.Code)}\n\nRead the code out in person; don't write it on the stick. The card works until {Words.LocalTime(c.Until.ToString("o"))}, and the code is not kept anywhere once ATS closes.",
            "Save to USB stick", [new("qr", "qr", "Setup card", qr)], _ =>
            {
                var path = SetupCard.Save(c.Text, c.School, UsbRoots());
                Say("SAVED TO THE USB STICK", $"The setup card for {c.School} is {path}. At the front office, type the code {SetupCard.Spaced(c.Code)} and leave the scan box empty: ATS finds the card on the stick and deletes it once it is connected.", "ok", CardButton());
            }, "Done");
    }

    BannerButton[] CardButton() => _card == null ? [] : [new("Show the setup card again", "plain", ShowCard)];

    /// <summary>What the front office types or scans to connect: the card and its code, or the old link and passphrase.</summary>
    static Field[] JoinFields(bool optional = false) =>
    [
        new("code", "digits", optional ? "The 6-digit code IT read out (to connect to IT)" : "The 6-digit code IT read out"),
        new("card", "scan", "Setup card: scan the QR code on IT's screen, or leave it empty to use the USB stick"),
        new("sheet", "text", "Or, without a card: the link of IT's Google Sheet"),
        new("pass", "pin", "and IT's passphrase"),
    ];

    /// <summary>The Sheet and passphrase from the form, or null when nothing was given and that's allowed.</summary>
    (string Sheet, string Pass, string? File)? ReadJoin(Form f, bool optional)
    {
        string code = f["code"].Trim(), card = f["card"].Trim(), link = f["sheet"].Trim(), pass = f["pass"];
        if (link != "" || pass != "")
        {
            if (link == "") throw new RefusedException("Paste the link of IT's Google Sheet too, or leave the passphrase empty.");
            if (pass.Trim().Length < 8) throw new RefusedException("IT's passphrase has at least 8 characters.");
            SheetId(link);
            return (link, pass, null);
        }
        if (code == "" && card == "") return optional ? null : throw new RefusedException("Type the 6-digit code IT read out, then scan the setup card.");
        string? file = null;
        if (card == "")
        {
            if (SetupCard.Find(UsbRoots()) is not { } found) throw new RefusedException("No setup card: scan the QR code on IT's screen, or put in the USB stick that has the card.");
            (file, card) = found;
        }
        var c = SetupCard.Open(card, code, _st.Now);
        return (c.Sheet, c.Passphrase, file);
    }

    void StartJoin(string at, Form f)
    {
        if (ReadJoin(f, false) is not { } j) return;
        StartJoin(at, j.Sheet, j.Pass); _usedFile = j.File;
    }

    void StartJoin(string at, string link, string pass)
    {
        if (pass.Trim().Length < 8) throw new RefusedException("The passphrase needs at least 8 characters. A few words together is best.");
        var sheet = SheetId(link);
        _st.NeedShareable(at, sheet);
        Joining = new(at, sheet, pass);
        Say("CONNECTING...", "Looking at the Sheet. This takes a few seconds.", "info");
    }

    /// <summary>Google said who it is, so they are signed in with it too, unless somebody is.</summary>
    public void Allowed(string email) { if (_st.SignedIn == "" && _st.SignInReady()) _st.SignIn(email); if (!Busy) Say("GOOGLE SHEETS ALLOWED", $"ATS uses {email} for the Sheet it shares. Now connect it, in Settings.", "ok"); }
    public void NotAllowed(string why) { if (!Busy) Say("NOT ALLOWED", why, "error"); }

    public void Joined(Result r, Join? j = null)
    {
        if (_usedFile is { } f) { try { File.Delete(f); } catch (IOException) { } catch (UnauthorizedAccessException) { } _usedFile = null; }
        // The banner first: once the card is up the desk is busy, and the banner would stay at CONNECTING...
        if (_making is { } school && j != null) { _making = null; MakeCard(school, j); Say(r, buttons: CardButton()); ShowCard(); return; }
        if (!Busy) Say(r);
    }
    public void NotJoined(string why) { _making = null; _usedFile = null; if (!Busy) Say("NOT CONNECTED", why, "error"); }

    /// <summary>IT's records took the place of the ones here. What was in hand, or could be undone, belonged to those.</summary>
    public void Renewed()
    {
        Ask = null; Lock = null;
        MatchMode(); TagBuilding = _st.Here; Reload = true;
        Say("IT'S RECORDS ARE HERE", $"This is the front office of {_st.Here}, with IT's records as they are now. If you were in the middle of something, start again.", "ok");
    }

    void DoClash(long id, string action)
    {
        if (_st.Clashes().Find(c => c.Id == id) is not { } c || action is not ("theirs" or "keep")) return;
        AskYesNo(action == "theirs" ? "Use what the front office did?" : "Keep it as it is here?", $"The front office of {c.School}: {c.What}.\n\nHere: {c.Why}\n\n{(action == "theirs" ? "What was done here gives way to it." : "What the front office did is not used, and it is told how things stand.")}{(c.Behind == 0 ? "" : $" {(c.Behind == 1 ? "1 thing" : $"{c.Behind} things")} it did after that {(c.Behind == 1 ? "follows" : "follow")}.")}",
            action == "theirs" ? "Yes, use the front office's" : "Yes, keep what is here", () => Try("NOT DONE", () => Say(_st.Settle(id, action == "theirs"))), () => Say("Ready", "Nothing was decided.", "idle"));
    }
}
