# Roadmap: from today's ATS to the new version

How to build the new version while the current ATS keeps running, then move the
records across on the last day. The reasons behind the choices are in
MIGRATION.md.

Written 2026-12-21. **Now on steps 1 to 3:** the database, the importer and the main
screen without label printing are built, in `next/`. The importer waits for a
first run on the real records. The language is C#.

## The short version

1. **The current ATS stays the real system until go-live day.** Everyone keeps
   using it as normal.
2. **The new version is built beside it** and practises on copies of the records.
3. **The import is rehearsed many times.** Each run starts from an empty
   database, so the last run is a repeat, not a first try.
4. **On go-live day** both stations close, the final records are imported and
   checked, and everyone starts on the new version.
5. **There's a tested way back** if something goes wrong.

At no point are both versions live.

## Rules while both exist

| Rule | Why |
|---|---|
| The new version lives in its own folder with its own database | It can't touch the station's files |
| It works from its own **copy** of `data\`, and only ever reads the original | It can't change your live records, and ATS can stay open |
| Google, Jamf, SolarWinds and email are **off** in the new version until go-live | Only one system may change devices. It lists what it *would* have sent |
| It practises on a **separate test Sheet** | The live Sheet stays untouched |
| It shows a **PRACTICE** banner on every screen | Nobody hands out a real device in it by mistake |
| **Practice work is thrown away** at each import | Nothing done there counts until go-live |
| Real records never go to GitHub or a Claude cloud session | The importer runs on your PC. Its report gives counts and asset IDs, not names |

### Changing the current ATS in the meantime

You can keep fixing and improving it.

- **Until step 5: anything goes.** Each new feature also has to be built in the
  new version, so small ones are better.
- **From step 5: fixes only.**
- **If a change adds a file or column to `data\`, or a new kind of row,** note it
  in the list at the end of this file so the importer learns it. The importer
  also stops and says so if it meets a file, column or row type it doesn't know.
- Leave the folder-per-building work out of the current ATS. The new version
  covers it.

## The steps

### Step 0: Prove it can work

*Current ATS: normal use.*

**Put off on 2026-12-21** to start the database first. The main screen was then
built without labels. The label test now has to pass before rehearsal 2, and running the importer on the tech PC does part of the
second check.

- [x] A tiny program prints one real label on the PT-E550W (`ats-print.exe`, 2026-12-22).
- [ ] The same program runs on the tech PC and the front office PC without being
      blocked.
- [ ] Settle: C#, and whether the tech PC is the hub with no other devices using
      it.

**Move on when** the label scans and nothing is blocked. If not, stop here and
rethink; almost nothing has been spent.

### Step 1: Database and importer

*Current ATS: normal use.*

- [x] Build the database and the importer (`next/README.md`).
- [ ] **Rehearsal 1:** import a copy of your real records on the tech PC.
- [ ] Go through the problem rows. Fix real mistakes in the current ATS, so they
      stay fixed. The CND clean-up belongs here.
- [ ] Import again until everything matches.

**Move on when** every tag, holder, loan, repair and condition matches ATS.

### Step 2: The rules

*Current ATS: normal use.*

- [x] Hand-out, check-in, swap, undo, tagging, conditions, lending a loaner and
      the duplicate guard, with tests. What's on purpose not the same as today is
      in `next/README.md`.
- [x] Repairs, lost and stolen, reassigning, devices on an old list, loan due
      dates.
- [ ] The record check.
- [ ] You answer questions where today's behaviour is unclear or unwanted.

**Move on when** the tests pass, with the ones we chose to drop written down.

### Step 3: The main screen and printing

*Current ATS: normal use.*

- [x] Scan box, device list, Hand out, Check in, Tag, bulk modes.
- [x] Sign-in with Google (still to try against the real one).
- [x] Labels, on the Brother PT-E550W (2026-12-22): Print label, Reprint label, after tagging,
      and a test label. Printed labels come off \"Needs a label\".
- [ ] **Rehearsal 2:** a tech runs a practice hand-out with the real scanner and
      printer.

**Move on when** a tech can get through a practice day without help.

### Step 4: Google, Jamf, SolarWinds and email

*Current ATS: normal use, and still the only one sending changes.*

- [ ] Look-ups first, then the changes, listed but not sent. Done for Google hand-outs and check-ins
      (asset ID and user) and SolarWinds (status, site, Service Date), 2026-12-22. Then Jamf, OUs and email.
- [ ] Compare the "would send" list with what ATS really sent for the same work.
- [ ] Send a few real changes from the new version to one or two spare test
      devices that ATS isn't using.

**Move on when** a week of comparisons agrees.

### Step 5: Everything else, and the front office

*Current ATS: fixes only from here.*

- [ ] Go through every menu item: keep, change or drop.
- [x] Carts, reports, imports of students, staff and asset IDs, and backups.
- [x] Audits, collection days and settings.
- [x] Recycling (marking devices here; Google and SolarWinds come with step 4)
      and old-list imports.
- [x] Batch actions (what changes Google or Jamf comes with step 4) and the list
      of schools.
- [x] One school per station: it asks which one at the start. Search and details
      cover every school, changes only the station's own. A device from another
      school can be moved in or kept there. Still to come: moving its OU or Jamf
      building and a loaner OU per school (step 4), and a Sheet for each school
      (below).
- [x] Front office mode with its own database, locked to its school. It lends and
      takes back loaners, sends devices for repair, and sees what IT marked missing.
      Nothing else (decided 2026-12-22).
- [x] The front office syncing with IT through a Sheet, tested with two copies of
      the program and a stand-in for Google.
- [ ] The same with a real test Sheet and real Google.
- [ ] **Rehearsal 3:** the front office lends, takes back and takes in a repair,
      including with the internet unplugged.
- [ ] Build and test the way back (see below).
- [ ] Add a switch to the current ATS that makes it view-only, for go-live day.

**Move on when** every kept item has been used, and the way back works.

### Step 6: Trial and go-live

*Current ATS: the real system until the go-live morning.*

- [ ] **Two-week trial.** The new version imports a fresh copy each night. Staff
      repeat some of the day's real work in it and compare.
- [ ] **Full dress rehearsal,** timed, using the go-live checklist below.
- [ ] Go or no-go, then go-live.

**Go only if all of these are true:**

- [ ] The last three imports matched with nothing unexplained.
- [ ] No serious faults left open, and staff who'll use it agree it's ready.
- [ ] A restore from backup and the way back have both been done once.
- [ ] It's a quiet week: no big hand-out, collection or swap.

### Step 7: Settle in and retire the old one

- [ ] First week: compare devices and loans with what's in your hands each day.
- [ ] For a month: keep the current ATS installed but view-only.
- [ ] Then store its `data\` folder safely, and remove the program.

## Go-live day

Pick a time with nobody waiting. The dress rehearsal tells you how long it takes.

**Close the current ATS**

1. Finish open work on both stations. Print any waiting Avery sheet.
2. Send or clear everything waiting for Google, Jamf and SolarWinds.
3. Sync the Sheet on both stations until nothing is waiting on either.
4. Run **Check the records** on the tech station.
5. **Back up now**, turn on view-only and close ATS on **both** stations. Then
   copy the tech station's whole `data\` folder somewhere safe: Back up now
   leaves out missing devices, audits, collection days and recycle lists.

**Move the records**

6. Import that copy into an empty new database.
7. Read the comparison report. **Anything unexplained means stop:** turn off
   view-only and carry on with the current ATS. Nothing is lost.
8. Hand check ten devices: a few with students, a loaner, a repair, a cart device
   and a spare.

**Start the new version**

9. Turn off practice mode, sign in to Google, Jamf and SolarWinds, and connect
   the new live Sheet.
10. Load the front office copy and check its loaner list against the shelf.
11. Do one real hand-out, check-in, loan, return and label. Check Google shows
    the changes.
12. Back up the new database and tell everyone it's live.

## The way back

| When | What to do | What you lose |
|---|---|---|
| Before step 9 on the day | Turn off view-only in the current ATS | Nothing |
| After go-live | Close the new version. Its export adds everything done since go-live to the current ATS's logs as new rows. Turn off view-only | Nothing ATS has a place for. Features only the new version has don't carry back |

The old logs are only added to, never replaced, and the old Sheet is left as it
was, so the current ATS picks up where it stopped. Google, Jamf and SolarWinds
already have the changes and don't need them sent again.

**Decide by the end of the first week** if you're going back. It gets harder the
longer you wait.

## Who does what

| | You and the techs | Claude |
|---|---|---|
| Building | Answer questions, choose what to keep | Write the code and tests |
| Testing | Printer, scanner, Windows PCs, real records | Everything that works with made-up data |
| Records | Run the importer, share the report | Explain mismatches and fix the importer |
| Go-live | Decide, and run the checklist | Prepare the checklist, export and fixes |

## How long it takes

Writing the code isn't the slow part. These are what set the calendar:

| Wait | At least |
|---|---|
| Comparing what would be sent (step 4) | 1 week |
| Staff trial (step 6) | 2 weeks |
| Keeping the old one view-only (step 7) | 1 month |

So **go-live is at least three weeks away** even if everything else is instant,
and more realistically depends on how quickly each step gets tested. No date is
set. Go by the "move on when" lines, then pick the next quiet week.

## Record changes the importer must know about

Add a line whenever the current ATS starts saving something new.

| Date | File | What changed | In the importer? |
|---|---|---|---|
| 2026-12-21 | all | Starting point: `main` at `550f098` | Yes |
