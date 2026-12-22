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
        if (action == "connect") { AskJoin(); return; }
        if (action != "leave" || _st.Shares().Find(s => s.Id == id) is not { } s) return;
        var waiting = s.Waiting == 0 ? "" : s.It ? "" : $"\n\n{(s.Waiting == 1 ? "1 thing" : $"{s.Waiting} things")} done here {(s.Waiting == 1 ? "hasn't" : "haven't")} reached IT yet, and won't.";
        AskYesNo("Disconnect this Google Sheet?", $"{(s.It ? $"The front office of {s.School} keeps working with what it has, but nothing it does arrives here any more, and it gets nothing new." : "This front office keeps working with what it has, but IT doesn't see what is done here any more, and nothing new comes from IT.")}{waiting}",
            "Yes, disconnect", () => Try("NOT DISCONNECTED", () => { var r = _st.DisconnectShare(id); Left.Add(s.Sheet); Say(r); }), () => Say("Ready", "Nothing was changed.", "idle"));
    });

    void AskJoin()
    {
        if (!SheetsAllowed()) throw new RefusedException("Allow Google Sheets on this computer first, with the button in Settings.");
        var school = _st.Office ? [] : new[] { new Field("school", "choice", "School", _st.Here, true, Ideas(_st.Buildings())) };
        AskForm(_st.Office ? "Connect to IT" : "Connect a front office", _st.Office ? "The link and the passphrase that IT used. Then this computer gets IT's records of this school, in place of the ones it has."
            : "Make a new, empty Google Sheet for this school, share it with the front office's account as an editor, and use its link. The passphrase locks what is in it, and is typed once at each side. Tell it to them in person: it is not kept anywhere, and can't be looked up.", "Connect",
            [.. school, new("sheet", "text", "Link of the Google Sheet", "", true), new("pass", "pin", "Passphrase, 8 characters or more", "", true), new("again", "pin", "The passphrase again", "", true)], f =>
            {
                if (f["pass"] != f["again"]) throw new RefusedException("The two passphrases are not the same.");
                if (f["pass"].Trim().Length < 8) throw new RefusedException("The passphrase needs at least 8 characters. A few words together is best.");
                var sheet = SheetId(f["sheet"]); var at = _st.Office ? "" : f["school"];
                _st.NeedShareable(at, sheet);
                Joining = new(at, sheet, f["pass"]);
                Say("CONNECTING...", "Looking at the Sheet. This takes a few seconds.", "info");
            });
    }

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
