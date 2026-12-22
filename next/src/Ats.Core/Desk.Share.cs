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
            AskForm("Connect to IT", "The link and the passphrase that IT used. Then this computer gets IT's records of this school, in place of the ones it has.", "Connect",
                [new("sheet", "text", "Link of the Google Sheet", "", true), new("pass", "pin", "Passphrase, 8 characters or more", "", true), new("again", "pin", "The passphrase again", "", true)], f =>
                {
                    if (f["pass"] != f["again"]) throw new RefusedException("The two passphrases are not the same.");
                    StartJoin("", f["sheet"], f["pass"]);
                });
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
            $"1. In the ATS-Next shared drive, make a folder for the school with limited access, and an empty Google Sheet in it.\n2. Share the folder with the front office's account.\n3. Paste the Sheet's link here, with a passphrase. One you could use: {Passphrase()}\n\nAt the front office: Settings, Make this the front office desk, with the same link and passphrase. Tell it to them in person: it is not kept anywhere, and can't be looked up.{warn}", "Connect",
            [.. school, new("sheet", "text", "Link of the Google Sheet", "", true), new("pass", "pin", "Passphrase, 8 characters or more", "", true), new("again", "pin", "The passphrase again", "", true)], f =>
            {
                if (f["pass"] != f["again"]) throw new RefusedException("The two passphrases are not the same.");
                StartJoin(school.Length == 0 ? at!.Name : f["school"], f["sheet"], f["pass"]);
            });
    }

    void StartJoin(string at, string link, string pass)
    {
        if (pass.Trim().Length < 8) throw new RefusedException("The passphrase needs at least 8 characters. A few words together is best.");
        var sheet = SheetId(link);
        _st.NeedShareable(at, sheet);
        Joining = new(at, sheet, pass);
        Say("CONNECTING...", "Looking at the Sheet. This takes a few seconds.", "info");
    }

    static readonly string[] PassWords = ["apple", "badger", "bridge", "candle", "canoe", "cedar", "comet", "copper", "cotton", "crystal", "desert", "dolphin", "eagle", "ember", "falcon", "feather", "forest", "garden", "glacier", "harbor",
        "hazel", "island", "jacket", "kettle", "lantern", "lemon", "maple", "meadow", "mitten", "nickel", "ocean", "orchard", "otter", "pepper", "pebble", "pillow", "planet", "pocket", "prairie", "puzzle",
        "rabbit", "river", "rocket", "saddle", "salmon", "shadow", "silver", "spruce", "summit", "thunder", "timber", "tulip", "valley", "velvet", "violin", "walnut", "willow", "window", "winter", "zebra"];

    /// <summary>Easy to say at the front office, and hard to guess.</summary>
    static string Passphrase() => string.Join(' ', Enumerable.Range(0, 4).Select(_ => PassWords[System.Security.Cryptography.RandomNumberGenerator.GetInt32(PassWords.Length)]));

    /// <summary>Google said who it is, so they are signed in with it too, unless somebody is.</summary>
    public void Allowed(string email) { if (_st.SignedIn == "" && _st.SignInReady()) _st.SignIn(email); if (!Busy) Say("GOOGLE SHEETS ALLOWED", $"ATS uses {email} for the Sheet it shares. Now connect it, in Settings.", "ok"); }
    public void NotAllowed(string why) { if (!Busy) Say("NOT ALLOWED", why, "error"); }

    public void Joined(Result r) { if (!Busy) Say(r); }
    public void NotJoined(string why) { if (!Busy) Say("NOT CONNECTED", why, "error"); }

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
