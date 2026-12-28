# ATS plans

Ideas and plans that have **not been built yet**. When something here is
built, move it out of this file and into README.md and Help.html.

Last updated: 2026-12-28.

## One building per station (the old version's plan, replaced in ATS-Next)

Nothing here is open. ATS-Next built "schools I cover" instead (2026-12-22): one database,
the wide read from Google and Jamf, and every list narrowed to the schools a tech covers.
Kept for the reasoning; raise any piece again if it is still wanted.

**Why:** speed (most of all on the front office PC), and fewer mistakes from
techs seeing and picking devices that aren't in their building.

### Picking the building
- Every time ATS opens, it asks for the building (school), with the last
      one already picked, so a tech at one building just presses Enter.
- Techs who cover several buildings pick a different one when they open ATS.
- **Decided 2026-12-22:** a student from another building is refused a device or
  a loaner, at the tech desk and the front office. They have to be moved in
  Google and the student list first. *(The new version does this.)*
- The front office is locked to its building (set once by IT). *(Done in the
      new version.)*
- If no building is picked, ATS pulls no lists. It never falls back to the
      whole district.

### One Sheet and one records folder per building
- schools.csv gets each building's Sheet ID (entered once in Setup).
- Each building's records go in their own folder (`data\AMHS\`,
      `data\Fisher\`): loans, repairs, hand-outs, missing devices, and the
      saved Google and Jamf copies.
- Shared by the whole station: settings, Google sign-in, printer, templates.
- Switching buildings sends any changes still waiting to the old Sheet,
      then switches to the new building's folder and Sheet and pulls the
      latest from it.
- First start after the update: the current `data\` records move into
      `data\AMHS\` (they are all AMHS). Nothing is deleted.
- **Move to building:** move selected records (for example the newly
      tagged assets for Fisher that aren't enrolled in Workspace yet) into
      another building's folder.

### Pull only the selected building
- Sync students from Google: only the building's student OUs.
      (Today it reads every school in schools.csv.)
- Refresh from Google (the Chromebook list, also the daily automatic
      refresh): only the building's OUs; cart OUs outside it are skipped.
      Open question (2026-12-21): does a building-only copy hide misplaced
      devices? Today the refresh reads every school's top OU in schools.csv
      plus cart OUs, which is in practice the whole district (about 6,500).
      Leaning: keep the wide read and narrow what is shown. Manage, Reports
      and Audit default to "this building" with an "All buildings" switch.
      A device scanned that is in another building's OU is still found and
      flagged "in <other> OU", and audits can still catch strays. If the read
      itself is narrowed, a scanned device not in the copy gets a live
      one-device Google lookup by serial or asset ID, so wrong-OU devices
      are not lost.
      **Decided 2026-12-22:** search and details cover every building. Keep
      the wide read and narrow what is shown, as above. Built in the new
      version (`next/`); its Google and Jamf half comes with step 4.
- Loaner pool: only loaner OUs under the building.
- Jamf device copy: only the building's Jamf building (each building in
      schools.csv gets its Jamf building, chosen once). Today it reads
      every iPad and Mac.
- Shared Sheet: the front office gets only its building's students.
- Finding a student's recent Chromebooks: limit the search to the
      building's OUs.
- Staff list: only the building's staff OUs (matched by name, "close
      enough", confirmed by IT once per building).

### What the building limits
- **Students:** looked up and handed devices only in the selected building.
      A student not in the building's list is refused (SIS and Google moves
      happen before a transfer student asks for a device).
      *Changed 2026-12-22:* a student of another building can be found, with
      their details, but not handed or lent a device there.
- **Staff outside the building:** "Find staff" looks up one person at
      a time by name or email in the Google directory (staff accounts only).
- **A device in hand from another building:** a status message flashes
      ("Assigned to Fisher"), with **Keep in Fisher** (view only) or
      **Move to AMHS** (moves its OU or Jamf building; then it can be edited).
- **Limited to the building:** check out, check in, loaning, and editing
      (disable, deprovision, attributes).
- **Not limited:** looking up a scanned device, and audits. An audit records
      every device scanned and marks ones from another building, with the
      option to move them in.

### Office OU matching (built on top of the building setting)
- When IT sets up a front office PC, ATS reads the office user's Google
      OU (staff OU "AMHS" -> AMHS) and fills in the building and the office
      OUs. IT confirms before it is saved. The office account is a standard
      user, so IT's station reads it.

## Loaners: front office and loaner OUs
- **Decided 2026-12-22, for the new version:** the front office does three things
  only. It scans loaners out and in (only devices from the loaner OU), it sends
  devices for repair (in ATS only, nothing goes to the ticket system), and it sees
  the devices marked missing in ATS (not SolarWinds' missing ones). So it has no
  one-time loans, doesn't mark things missing, and doesn't give repaired devices
  back: IT does.
- [x] **One-time loaner override (front office):** *(Done 2026-12-21.)* in the Loaners window, after
      scanning a student, a device that isn't in the pool can be lent once with
      a typed reason. Only a spare of the office's school, in service, not in a
      cart. The pool doesn't change; the loan is marked one-time and IT sees it.
      *Code started in the test copy (wt8), not tested or committed yet.*
- [x] *(Done 2026-12-21.)* The front office never adds or removes loaners: hide "Make it a loaner"
      in a device's Status... choices in Office mode too (written in wt8 with
      the override, not tested). The Loaners window already hides the pool row.
- [ ] **Review next week:** what counts as a loaner. Today it's the LoanerOu
      setting plus any OU with "loaner" in its name, which can pick up another
      school's loaner OUs. Plan: IT puts each school's loaners in one specific
      OU, set per school (fits the building work above).
      **Decided 2026-12-21:** a loaner is any device in the loaner OU, and
      only that (drop the "any OU with loaner in its name" match). The OU is
      picked on the tech station from a drop-down of the OUs in the saved
      Google copy (Station settings > Loaners, replacing the typed LoanerOu
      box), per building once the building work lands. The tech station's
      pool comes from that OU, and the front office loaner screen is filled
      from it through the shared Sheet (the front office never picks the OU).
- [x] **Temp loaner (front office)** *(built in ATS-Next 2026-12-23: with a student held, a spare or
      another student's own device offers "Lend as a temp loaner...": 3 days; the owner's check-in and
      the loan both say so; back, it is the owner's again; IT's sync accepts only that.)* Scan any device - even one
      assigned to another student - and make it a temporary loaner. Today's
      one-time loan only takes spares. Questions before building: what
      happens to the student it's assigned to (stays assigned, shown as "lent
      out as a temp loaner"?), does it come back to that student on return,
      and does IT get a heads-up. Builds on the one-time loan (`Invoke-Lend
      -OneTime`).
- [x] Blank-header fix for Sheet sync *(applied 2026-12-18)*: built and tested in wt8, waiting to be
      applied. Then run the front office copy script (that copy is out of date).

## Front office revision (notes from testing, 2026-12-18)
- [x] **Loaner on loan shows "Available" in the main list.** *(Done 2026-12-21: the compiled row filler skipped loaners.)* A loaner that is
      out (even overdue) must not show Available. Check whether the main
      list's Status ignores loans, or whether "Google updated: Waiting since
      Dec 17" is causing the mismatch. (Seen with 4154.)
- [x] **Lend from the main scan box, no Loaners button.** *(Done 2026-12-21.)* Scan the loaner, then
      scan or type the student. After the loaner is linked, prompt for the
      student's own device: scanned = it goes In repair; not scanned = assume
      missing/misplaced. Either way it sets the device's status in ATS only,
      which starts the email and notification timing.
- [x] **Repairs tab must list every device in repair.** *(Done 2026-12-21.)* 3391 is "already
      marked in repair" but isn't in the list. Explore one internal "In
      repair" state in ATS and how it links to the front office, the repairs
      log, and the maintenance/touches log.
- [x] **Main list (loaner view) shows loaners only.** *(Done 2026-12-21.)* Student devices in repair
      (e.g. 3391 "In repair: Cracked screen") belong only in the Repairs view,
      not in the front office's main list.
- [x] **Repairs view: every device taken in for repair,** *(Done 2026-12-21.)* whether the front
      office or IT techs took it in.
- [x] **Missing list for the front office:** *(Done 2026-12-21.)* a list of devices marked
      missing/misplaced (the ATS-only status), not lost/stolen (those change
      Workspace and SolarWinds).
- [x] **Hide more menu items in Office mode.** Go through every menu and hide
      what the front office doesn't need. *(Done in the new version. Decided
      2026-12-22: the front office doesn't print labels.)*

## Front office review (2026-12-23)

Fixed 2026-12-23:
- A broken device scanned at the office (on its own, or as the device a student brought for a
  loaner) now asks "What is wrong with it?", with the usual ideas. Empty is allowed: the repair
  then says "Brought to the front office" (it used to say "see the ticket", and the office has
  no tickets).
- The office's Repairs list has no Ticket column, and shows the problem for repairs it started.
- "Issued to" for a device that is only missing reads "Missing since ...", without a leading dash.

Decided 2026-12-23:
- No reports at the front office. It only needs to see what is on loan, what is missing and what
  is in repair: its Loaners, Missing and Repairs tabs.

Asked 2026-12-23, built 2026-12-23: a loaner without a repair.
- Students must be able to get a loaner with no repair: student (card or typed name), then the
  loaner's barcode, then done. The device-they-brought scan has to be easy to bypass.
- Today that bypass is the "Skip (no device)" button after the loaner scan; the loaner is due in
  3 days at the loaner due time. The name doesn't say "no repair", and the due time is fixed.
- Built as the user asked: a **Hand out device** button in the office header; type the name or
  scan the card, scan the loaner, then the banner asks "Is ... handing in a device for repair?":
  scan it (then "What is wrong with it?"), or **No, just the loaner** (due in 3 days). Asked even
  when no device is on record; a student already waiting on an open repair gets it at once.
- A loaner lent for a repair is due when the repair is picked up. The office scans the loaner
  back first (Give back is refused at the office while the loaner is out), then Give back.
- Overdue loaners at the office: red note above the list, red rows, "Overdue: date" in red.

## Live, 2026-12-23

- IT's copy (C:\ATS-next) went live on 2026-12-23: the user said nothing in ATS-Next was real
  data, so it was a fresh import (MATCH) from a copy of the old station's records (last
  change 2026-12-22 14:12), then `ats --go-live`. A live database sends to Google, Jamf and
  SolarWinds once ATS-Next is signed in on Connections. The old version is not to be used.
- [ ] The user: sign in on Connections (or Bring over the old station's sign-ins).
- [ ] The user: connect the front offices again (setup card); the fresh import has none.
- [ ] One Google change the old station never sent: 34025, hand-out of 2026-12-18. Check it in
      Google Admin (ATS-Next doesn't send the old station's leftovers).
- [ ] Desktop: the old "ATS" and "Front Office ATS" shortcuts still open the old version.

## Decisions, 2026-12-23 (ATS-Next only; the old version is dropped)

- **No, just the loaner** stays due in 3 days at the loaner due time ("sounds good").
- **Merging claude/next-improve into main:** probably never.
- **Build:** ATS-Next's own sign-ins (Connections), the rest of Jamf item 4, the front office
  temp loaner (another student's device; ATS notes that A's device was lent to B), and "Add a
  school" on IT's station. *All four built 2026-12-23.*
- **Going live (sends):** the user asked whether they can run real work in ATS-Next and merge
  with the old version afterwards. They can't: an import starts from nothing and replaces
  ATS-Next's database, and nothing goes back to the old station. Going live is a cut-over per
  station: a last import, then only ATS-Next from that day, then unlock the sends.

## Tech station menus
- [x] **Setup > Students window doesn't fit the workflow.** *(Done 2026-12-21.)* It repeats hand-out
      and check-in, which the main scan box already does, and it sits under
      Setup. Idea: remove it from Setup; keep Import roster under File (or
      in Manage > Students); student labels from Manage > Students or the
      device's right-click menu. Decide before removing.

- [x] **Batch add existing devices by scanning.** *(Done 2026-12-21.)* For a cart or box of devices
      that already have asset tags: scan the label, scan the serial, the
      device is added (no label printed), and it's ready for the next one.
      Today there's only File > Import existing devices (a file) and
      File > Add an existing device (one at a time, typed).

- [x] **Make "Refresh from Google" easy to find.** *(Done 2026-12-21.)* Today it's only a button on
      Manage > Reports. Ideas: a Google menu item, a button on the main
      screen, and "saved copy from <date>" shown wherever the copy is used.

## Tech station loaner view
- [x] *(Done 2026-12-21.)* A loaner view on the tech station, like the front office's Loaners
      window: every loaner in the building's pool, its status, who has it and
      since when, and what's overdue. Details still to decide (where it sits
      in the tech view, and what techs can do from it).

## Bulk hand-out safety
- [x] **Same student scanned twice in a bulk hand-out.** *(Built in ATS-Next: the DUPLICATE
      ASSIGNMENT lock; setting DupWindowMinutes, 0 turns it off.)* With Bulk swap on,
      Joey + 3434 then Joey + 3435 asks nothing: 3434 is checked off Joey,
      marked Not collected, and Joey gets 3435. Check: if the student's
      current device was handed out in the last ~30 minutes (or this bulk
      run), stop with a red STUDENT ALREADY SCANNED banner ("Joey got 3434
      2 minutes ago") and a click-only "Give 3435 instead" (3435 is not
      handed out until then). Also refuse the same student card twice in a
      row. Bulk swap on or off; a real swap of an older device works as today.
      Optional: a short "last 5 hand-outs" strip so a repeat is easy to spot.
- [x] **An alarm you hear without looking.** *(Built in ATS-Next: the lock sounds again on every
      refused scan; settings DupLockSeconds and DupAlarmVolume.)* Every banner already plays a
      Windows sound (ok, warn, error), so an error beep is easy to miss in a
      bulk run. For a repeated student: a distinct alarm (a loud two-tone
      siren made by ATS itself, not a Windows sound, so it plays the same on
      every PC) that repeats every few seconds until someone clicks; the
      whole window flashes red; and scans are refused (not queued) until it's
      cleared, so the next scans can't quietly go on. The click is
      "Give 3435 instead" or "Cancel - keep 3434". Scan lockout: the scan
      box and every typed name or asset ID are refused until one of those is
      clicked (no timeout, so walking away doesn't unlock it). The buttons
      only become clickable after 15 seconds (decided 2026-12-21; a station
      setting) so a reflex click can't dismiss it unread; they show a
      countdown until then.
      The buttons sit in the main banner (no separate window), under a
      DUPLICATE ASSIGNMENT warning: "Joey (ID) was just given 3434, 2 min
      ago. Scanned twice?" [Give 3435 instead] [Cancel - keep 3434].
      Station setting: alarm
      volume / on-off. The same alarm could later be used for other "stop
      now" cases (a device from another building, a stolen device scanned).

- [ ] **Clean up the CND bulk-swap mistakes (2026-12-21).** In this round
      of hand-outs (serials starting CND), no CND device really replaced
      another: each "replaced by ... in a bulk hand-out" on a CND device was
      the same student card scanned twice. Found 5: 34105>34109 (12-14),
      33934>34106 (12-14, 33934 since handed to someone else), 34098>34094,
      34079>34095, 34033>34011 (12-21; 34033 since handed to someone else).
      Waiting on the user: which device each student really has, and whether
      to delete the wrong rows or add correcting rows (issues.csv and
      device-status.csv also sync to the shared Sheet).

## Preferred-name labels (requested 2026-12-21, built in the new version 2026-12-23)
- [x] Print name labels with the student's preferred name. New version: People, Print name
      labels: on paper, or Print on the Brother with the student label design (copies box,
      nothing kept or logged). The old version's Fix menu item stays undone (on hold).
- Today: the student label (Invoke-PrintStudentLabel, Brother only) prints
  StudentName from students.csv, which is the legal/Google name. The roster
  import already sees a PreferredFirstName column but only as a first name.
- Decided (2026-12-21): Fix > Print name label... opens a small window:
  type any name and any ID (nothing checked against the roster), print.
  On demand only; no preferred name stored. Uses the student label design
  (StudentName, StudentID, StudentIDBarcode) on the Brother printer, so it
  looks like the hand-out label. Remaining choices: copies box? keep the
  last name/ID typed? Prints are logged nowhere (or a daily-activity line?).
- Student data rule: the preferred name stays in ATS and the district
  Google Sheet only.

## New version: its own sign-ins for Google, Jamf and SolarWinds (asked 2026-12-23, built 2026-12-23)

User: ATS-Next should have its own sign-in for Jamf and Google; the old version will be
discontinued. Today ATS-Next borrows the old station's sign-ins (`--station-data`,
StationSignIns: google-signin.dat, jamf-signin.dat, solarwinds-signin.dat) and can't sign in
itself.
- [x] A **Connections** page in Settings, one box each for Google, Jamf and SolarWinds: linked
      or not, as whom, when, what it may do (read only, or sending, and whether that is locked),
      **Sign in** / **Sign out**, and **Test** (one read, nothing changed).
- [x] Google: sign in in the browser as the Workspace admin account (the same Google client
      file as the sign-in at the top), asking only for Chrome devices (read, and change only
      once sending is unlocked). The refresh token is kept, never shown.
- [x] Jamf: the server address, the read-only client and the update client (ID and secret),
      typed once. SolarWinds: the API token, typed once.
- [x] Kept in ATS-Next's own folder (beside the database), encrypted for the Windows user on
      that PC as the old version does; never in the database, its backups, a Sheet or a log.
      A secret is never shown again: replacing it means typing it again.
- [x] **Bring over the old station's sign-ins** once, as now, so nobody retypes them while both
      run; after that ATS-Next only uses its own, and `--station-data` is no longer needed.
- Only a tech desk has these; a front office has none.
- *Built 2026-12-23:* Settings, Connections: Sign in... / Test / Sign out for each, kept in
  `sign-ins` beside the database (the old file format, DPAPI for this Windows user). Google asks
  for Chrome devices and Drive (for Add a school). Brought over only when a tech presses Bring over
  (never by itself: the screen tests showed a test copy would otherwise get them), then only its own. **Still to try with real sign-ins:** the user signs in
  to Google as the admin account, and types Jamf's and SolarWinds' once (Claude doesn't).

## New version: the Settings page redone (asked 2026-12-23, built 2026-12-23)

User: a lot of the settings page needs redoing, cleaner and easier to tell what's what.
What is wrong today: one long page (layout, work options, nine groups, schools, Sheets, front
office) with no way to jump; some parts save at once (schools, Sheets, layout) and the rest
only with Save at the bottom, which isn't said; groups mix unrelated things (the school year
and the helpdesk link sit under Loaners and repairs; the duplicate-scan lock and Jamf under
Hand out and check in; who may sign in is split from sign-in); label template object names sit
beside everyday settings; the lists are plain text boxes; the footer still says Google, Jamf
and SolarWinds settings "come with those parts".
- **Changed 2026-12-23 (user): a menu, each part in a window of its own.** Settings opens as
  a menu: one row per part below, each with its name, a line saying what is in it, and how it
  stands now ("3 reasons, alarm on", "Jamf: linked, sending locked", "last backup 10:42").
  Choosing one opens that part in its own window over the page, with its own **Save** and
  **Cancel** (closing with changes not saved asks first). Nothing else is on the page. A part
  needing attention shows it on its row (a backup that failed, a sign-in that stopped working).
  The parts, in this order:
      1. *This station*: which school it is at, tech desk or front office (and the PIN),
         the screen layout, the scanning options.
      2. *Schools*: the list, each school's OUs, grade OUs and Jamf building.
      3. *Connections*: Google, Jamf, SolarWinds (above) and the front office Sheets.
      4. *Check out and check in*: ask for a reason, the reasons, how long a scanned student
         waits, the same-student lock (minutes, wait, volume) in a box of its own, the Jamf
         building on check-in.
      5. *Repairs and loaners*: day loans due back at, the repair words (with what they catch),
         maintenance kinds, repeat repairs, the helpdesk ticket link.
      6. *Tagging and labels*: confirm typed serials, low asset IDs warning, the template,
         printer, copies, print when tagged, name label template, Check printers / test label;
         the template's object names under *Advanced*, closed.
      7. *Audits and the school year*: audit due after, suspected missing after, the school year
         starts in.
      8. *Sign-in*: who is signed in, require sign-in, who may sign in.
      9. *Backups*: how often, how many kept, Back up now, the copies.
- [x] **Built 2026-12-23:** the menu with a line per part saying how it stands (a failed backup
      is marked), the nine windows, the search box (it narrows the menu and highlights the
      matching settings in the window). Not yet: "sending locked" and the last backup's time on
      the rows; Connections still shows the station's sign-ins until ATS-Next has its own.
- [x] **One way to save:** each window has its own Save and Cancel; nothing is saved until Save.
      Things that happen at once inside a window (adding a school, connecting a Sheet, signing
      in) say so on their button, and open a smaller window of their own over it.
- [x] **Each setting:** a short label, a line under it saying what it does, its usual value
      ("Usual: 30"), and the unit beside the box (minutes, days) instead of in the label.
- [x] **Lists edited as lists** (the GUI tweak below).
- [x] A search box over the menu: typing "backup" or "alarm" narrows the menu to the parts
      that have it, and opening one shows that setting first.

## New version: bugs found in the full check, 2026-12-23 (all fixed 2026-12-23)

The first ones were fixed in commit "Bug check..."; these, left at first, are fixed too:
- [x] **A front office's changes aren't held to its own school's devices.** IT now refuses any
      condition but in repair / in service from a front office, but a changed office copy (or
      someone with the passphrase) could still lend or open a repair on a device at another
      school. Check the device's school against the Sheet's school in Station.Share.It.cs.
- [x] **Collection day progress counts a bulk-swapped device as back** (Station.Collection.cs,
      Progress): a "Handed out" device swapped later is Not collected, its holder ended.
- [x] **Cancel repair is refused after Reassign** moved the repair to the right device: the
      repair.opened event still names the old device (Station.Repairs.cs, Opened).
- [x] **Reassign onto an untagged device that is still marked missing fails** with "NOT SAVED":
      Untag doesn't end an open missing record (Station.Actions.cs).
- [x] **A Jamf group change not seen on read-back is kept as "sent"** (Outside.cs): say "sent,
      not confirmed" so it can be looked at again. Only matters once Jamf is unlocked.
- [x] **Admin log: a failed read shows nothing** instead of the error (AdminLog.tsx, no catch).
- [x] **Decided 2026-12-23 (user): "Staff email is fine."** A staff member's hand-out sends their
      email as the Chromebook's user in Google and the username in Jamf, as built. Students still
      send only their ID.

## New version: tech desks share one set of records (asked 2026-12-24, built 2026-12-25)

Several back-office desks, none of them the main one, share through a folder in the ATS-Next
shared drive (option B). The user decided: first to sync wins; lists can be brought in at any
desk; front office Sheets are handled by whichever desk is on.

- [x] Every change to the shared records is caught row by row (triggers) and goes up in an
      encrypted file. Every desk does every file in Drive's order. A change that no longer fits
      is used on no desk, and its own desk lists it as not used. Unsent work is taken back and
      done again on top when an earlier file from another desk comes in. A file that Drive lists
      late has the records rebuilt from the daily copy.
- [x] Settings, Tech desks: start (folder with limited access, shared with the techs), join
      with the folder link and passphrase (the records are replaced, after a backup), sync now,
      not used, leave. A header pill shows how the desks stand.
- [x] Only the desk that did something queues it for Google, Jamf and SolarWinds.
- [x] **Front office Sheets with tech desks** (built 2026-12-25). A Sheet connected at one
      desk is shared with the group (its key, encrypted, in a "sheet" file). The desk with the
      newest "turn" file for a Sheet keeps it up to date and writes a new one every 3 minutes.
      After 10 minutes without one, another desk that is on (with Google Sheets allowed) takes
      the turn. Once no other desk took it at the same moment, it reconnects where the Sheet
      is, and the front office gets IT's records afresh. A desk that couldn't renew stops after
      6 minutes. Disconnecting at one desk disconnects at all.
- [ ] Practice run on two copies (never the live database), then the live turn-on, step by
      step with the user.
- [x] Review fixes (2026-12-25): each desk moves its own old files to the shared drive's
      trash (change files after a week once a newer copy has them, turn files after 3 days;
      the user chose trash over only making fewer files), and a desk away longer starts from
      the newest copy. A rebuild keeps the front office bookkeeping and the old station's
      queue rows. A desk whose change wasn't used tells Google, Jamf and SolarWinds again. A
      file no desk can read is skipped on the second try. The daily copy and a rebuild are
      done by SQLite in one statement per table. Fewer Drive calls. A front office action
      goes to the other desks within seconds.

## New version: ATS-Next changes go back to the old station (asked 2026-12-28, plan only)

While both versions are in use, hand-outs and returns done in ATS-Next must reach the old
station, and the old station's work must reach ATS-Next, so the two sets of records don't drift
apart. Nothing here is built.

**What the old station already has:** it takes in other stations' work through the shared
Google Sheet ("ATS shared log", `lib/station/47-SheetSync.ps1`). The old IT station has it on.
- One tab per record file (issues, assignments, repairs, loans, missing, return-reasons, ...).
  Each row is `Key, Station, Data`:
  - Data is the record's CSV line, encrypted: `v1:` + base64(IV + AES-256-CBC text +
    HMAC-SHA256).
  - The 64-byte key is PBKDF2(passphrase, "ATS shared sheet|<Sheet ID>", 150000): 32 bytes to
    encrypt, 32 to check.
  - Key is the first 24 hex characters of HMAC("key|<line>"), so a row is only ever added once.
- Row 1 of each tab holds the column names (encrypted, 4th cell). Rows are matched by column
  name, so the column order doesn't have to match. `_ats` A1:B1 holds a check value for the
  passphrase.
- Every few minutes, when idle, the old station reads the rows after its cursor, skips keys it
  already has, adds the rest to its file and reloads them on screen.
  - It doesn't call Google, Jamf or SolarWinds for these rows: it only adds them to its files.
  - It never edits or deletes a row.
- The front office stations read the same tabs, so they would see ATS-Next's work too.

**Plan:**
- [x] **1. ATS-Next sends its changes to the Sheet** (built 2026-12-28; README, "Send hand-outs
      and check-ins to the old station"). Settings, The old station. Rows are made from what an
      action changed in `checkout`, so swaps, take-overs, undos and reasons are caught. The
      encryption was checked against the old station's own functions in both directions. Not
      yet tried against the real old station: that is step 5. Notes kept from the plan:
  - Setup: the Sheet ID and the same passphrase, typed once in Settings. The key is kept
    encrypted for the Windows user, like the other secrets, and the passphrase is never saved.
  - After each hand-out and check-in, ATS-Next adds the rows the old station would have
    written itself:
    - issues: `AssetID,Serial,StudentID,StudentName,Action (Issued/Returned),TimestampUtc,Operator,Notes`.
    - The extra rows the old station writes alongside: a check-in reason (return-reasons,
      keyed by the row's time), device-places, and maybe device-status. List these from the
      old code first, and send only what the old station needs to show the right state.
  - When offline, rows wait in an outbox table, sent by a loop built like `Sharing.cs`.
  - Only actions done at ATS-Next are sent, never rows it took in from the old station, so
    nothing comes back as a second copy.
- [ ] **2. ATS-Next takes in the old station's work.** Pick one once step 1 works:
  - a. **Refresh**: one click rebuilds ATS-Next from the old station's data folder with
    ats-import.
    - A backup is made first, and ATS-Next's own settings (station.*, email.*, mode) are
      carried over.
    - Before replacing anything, it checks that every row ATS-Next sent is in the old
      station's files. If any aren't ("the old station hasn't picked up 3 changes yet"), it
      stops.
  - b. **Live**: ATS-Next also reads the old station's new rows from the Sheet and applies them
    as they come in. There's no rebuild and it runs minutes behind, but it's more work: the
    importer has to become a row-by-row apply.
- [ ] **3. Clashes.** These come up when a device is changed in both versions before a sync,
      such as handed out to two students.
  - First check how the old station picks the current state when rows arrive out of order.
  - Then add a "differs" list in ATS-Next: devices where the two versions disagree after a
    refresh or read. The tech fixes each one in one place; nothing is changed automatically.
- [ ] **4. Outside systems.** Each station tells Google, Jamf and SolarWinds about its own
      actions only, so a hand-out done at ATS-Next updates Google once, from ATS-Next.
  - The old station already doesn't send for rows from the Sheet.
  - ATS-Next must not send for rows it takes in.
- [ ] **5. Test before live.**
  - Use a test Sheet, a practice copy of the old station (a worktree with demo data) and
    ATS-Next in practice mode.
  - Try hand-outs and returns in both directions, offline and back, a clash and a refresh.
  - Then, only on the user's go-ahead, join ATS-Next to the live Sheet.

**Rules that still hold:**
- Student data in the Sheet stays in Google, which is allowed.
- "Issued to" is never changed from Google data.
- The Sheet is not opened in a browser, and its rows are never deleted.
- The live ATS-Next database is never replaced without a backup and the user's OK.

## Ideas, 2026-12-23 (notes, not built)

- [ ] **Students from Clever.** The user is an admin of the district's Clever account. Clever
      gives data to an app through its API: a Clever developer app that the district then
      authorizes, read with a district-app token (students, teachers, sections, schools). SFTP
      in Clever only pushes data into Clever. It could replace the students.csv import:
      student ID, name, grade, school and homeroom, read every day. Read-only; it stays in
      ATS (nothing goes back to Clever). To check with Clever: whether a district can make
      its own app for its own data, and what it costs.
- [x] **Ad hoc reports** (built 2026-12-23: Reports, New ad hoc report; device rows only, people reports stay the listed ones). Pick the columns and filters, joined by serial or asset ID, from
      ATS's records (devices, people, repairs, loans, missing) and saved copies of Jamf (there
      already), Google's Chrome devices and SolarWinds' assets (new saved copies, refreshed
      on request, like Jamf's). Save a report to run again; CSV and print. Read-only. Per
      the 2026-12-23 decision, not for comparing schools.

## Code review, 2026-12-24 (all fixed)

Fixed with tests: a timeout no longer stops a sender; SolarWinds hears of decommission, lost,
stolen and back in service; a SolarWinds asset found by asset ID alone is used only when its
serial matches or is empty; Jamf's buildings unread waits a few tries; a change sent but not
shown is sent at most five times; a front office's action is checked for every device it
touches; no school OUs means no students go to an office (never the whole district); the
import reads a live database's mode without opening it for writing; a repair loaner swapped
out no longer holds its repair open; an old check-in isn't undone once the device has been
out again.

- [x] **An IT repair loaner gets no user in Google or Jamf** (decided 2026-12-24), like a front office
      loaner: only a student's own device carries their ID. Google is never deprovisioned by ATS.
- [x] **A front office loaner when a repair ends as dead or spare.** Decided and built 2026-12-24:
      can't be repaired while the student has a loaner, the device is marked broken and the repair
      stays open as "Needs a new device"; handing the student a new device closes it, and a front
      office loaner comes due then (an IT loaner goes through the usual swap). Spare is unchanged.
      Was: the office lends a loaner
      "until their own is back" (no due date). If IT closes the repair as can't-be-repaired or
      spare, the loan stays open with no due date and is never flagged. To decide: dead, the
      student keeps the loaner as their own (it leaves the pool) or the loan gets a due date;
      spare, a due date (how many days?).
- [x] **Can't be repaired marks the device Broken** (decided and built 2026-12-24), not
      Decommissioned; a repair without a loaner closes as "Can't be repaired". Decommissioning is
      its own step: one at a time from the device panel, or in bulk from the Recycling list.
- [ ] **Decommission during an audit** (note 2026-12-24, not built). Audits only flag devices
      today; there is no decommission action there, and Batch has none either. To decide: a
      Decommission button on audit results (and/or a Batch action), for Broken devices only?
- [x] **Two front office PCs on one Sheet at once** Built 2026-12-24: a new office PC (set up
      with the setup card or code) refuses to connect while the old one has work IT hasn't read
      yet, and says to start both and wait. Was: (an office PC replaced while the old one
      still runs): both number their rows the same way, so for a while one's actions can be
      lost. Fix: IT refuses a second office PC while the first was heard from lately, or each
      office PC gets its own tab.

## New version: its own app window and right-click menus (asked 2026-12-23)

- [x] **Right-click menus** on list rows (built 2026-12-23): devices and people, the same actions
      as their panel, plus copying the asset ID or serial. Cart slots and the Jamf list's rows (those in ATS) too, 2026-12-24.
- [x] **Its own window** instead of a browser tab (built 2026-12-28, the full one): `ATS-Next.exe`
      (src/Ats.Window) runs the same hub in a WebView2 window, with no console, and stops when it
      closes. The browser's menu and keys (Back, Reload, Inspect, F5, Ctrl+R/P) are off; links and
      Google's sign-in open in the PC's browser (Google refuses embedded sign-ins), and the window
      reloads when the sign-in finishes. `ats.exe` stays for the console jobs.
      - Not yet: the desktop shortcuts still run `ats.exe`; switch them to `ATS-Next.exe` (same
        arguments) when the user says. Not tried with the real Google sign-in yet.

## New version: GUI tweak list (started 2026-12-22)

Small changes to the new version's screens, gathered here and built together later.
- [x] **The scan bar turns amber behind a Settings window** (found in the GUI check 2026-12-23;
      built 2026-12-23: while any window is open the bar is grey and says "A window is open. A scan
      still works"; amber stays for a box that really lost focus).
      With a window open, focus is in the window, so the bar behind says "Not ready: click the
      box to scan" in amber. It is true but loud for something the tech chose to do. Grey it
      instead while a Settings window is open, or say "Settings open".
- [x] **Options, "All settings" opens the menu, not the switches' window** (GUI check
      2026-12-23; closed 2026-12-23 with no change: the Options pop-up already shows the work
      switches itself, so "All settings" rightly opens the whole menu). The work switches moved into Settings, This station; "All settings" could
      open that window directly.
- [x] **List settings edited as lists, not text boxes** (asked 2026-12-23, built 2026-12-23). Settings has four:
      check-in reasons, the repair words, maintenance kinds, and who may sign in. Today each is a
      plain text box, one to a line, so a typo, a blank line or a repeat isn't seen until saved.
      Make each a list: one row per item with its text editable in place, up and down to reorder
      (the check-in reasons are offered in this order), a remove button, an "Add" box at the
      bottom (Enter adds), a repeat refused as it is typed, and "Put back the usual list".
      Shorter labels with the explanation under them, and the count in the label. For the repair
      words, show which check-in reasons they catch ("Catches: Cracked screen, Not charging"), so
      a missing word is seen. Maintenance kinds: drop "Sent for repair" and "Back from repair"
      from the usual list, since repairs record those themselves, and keep "Other" last.
- [x] **Device list filters in one button.** Built 2026-12-22 for the device list (Check out, Check in and Manage, Devices); People, Loaners, audits and Recycling got the same button 2026-12-24; a collection day's Still out / Back / Groups / Scans and Batch's two stay chips (they switch views). The row of filter chips (All devices,
      Assigned, Available, Loaner, Not collected, In repair, Check import, On old
      list, Decommissioned, Asset IDs left) takes a whole line. Make it one Filter
      button next to the search box, with those as choices in a drop-down, each
      with its count. The button shows the filter that is on. Keep "Next ID …,
      only N left" where it is. Check whether the other lists (People, Repairs,
      Loaners) have chip rows that should change the same way.
- [x] **All the device window's buttons in its bottom bar.** Built 2026-12-22. The bar shows Hand out,
      Send for repair and Broken, then More, with most of the bar empty. Show every
      action there (Decommission, Lost or stolen, Mark missing, Make it a loaner, Log
      maintenance, Device type, Wrong serial, Untag…) and drop More. Keep the main
      action first. Only if they don't fit on two lines, put the least used behind More.
- [x] **A danger area in the device window for Decommission and Lost or stolen.** Built
      2026-12-22, with Wrong serial and Untag in it too. They
      are used less often and have larger consequences, so keep them apart from the
      everyday buttons: their own row at the end of the bottom bar, set off with a
      line and a heading ("Danger area"), the buttons in red outline. Other actions
      that are hard to take back (Untag, Wrong serial) may belong there too: decide
      when building. Works with the item above: everything else stays in the bar.
- [x] **Repairs start at the front office; techs log maintenance and say when it's ready.** Built 2026-12-22 as decided below (either place starts; only IT closes; the office gives back once Ready and can cancel its own).
      **Decided 2026-12-22 (replaces the first two points below): a repair can be started at
      either place, the tech desk or the front office, but only a tech closes it.** So the
      tech keeps **Send for repair...**. Built; the front office trial itself is still paused.
      **Answered 2026-12-22:**
      - **Closed = Ready.** A tech marking it **Ready for pickup** means it's repaired and the
        student can pick it up. The front office (or a tech) then hands it back.
      - **The front office can cancel a repair it started** by mistake: it isn't an official
        ticket.
      - **A loaner when the front office starts a repair:** lent then, if one is needed and
        one is available.
      - **No "received" step:** the tech doesn't mark the device's arrival from the office.
      - **The front office sees only the repair's state**, not the tech's notes.
      (2026-12-22)
      - The tech's device window drops **Send for repair...**. Techs record their work
        with **Log maintenance...** only.
      - **Send for repair** is the front office's step, when a student hands a device
        in to them directly.
      - A device the front office marked in repair shows that plainly in the tech's
        window: in repair, sent by the front office, when, and the problem given.
      - From there the tech marks it **Ready for pickup** when the work is done, and the
        front office hands it back.
      - To settle when building: a device a tech finds broken without the front office
        (does Log maintenance put it in repair, or only note the work?); repairs already
        open from the tech side; where the loaner and the Repairs list fit.
- [x] **Review later: Broken goes with the status changes.** Reviewed 2026-12-22: Broken
      stays with the everyday buttons. Back in service takes it back in one click, and it sends
      nothing outside ATS, so it isn't a danger-area step. Revisit if Broken starts sending to
      Google or SolarWinds. (2026-12-22) Today Broken only
      marks the device in ATS: it stays in the list but can't be handed out until it's put
      back in service. It sends nothing to Google or SolarWinds (the current ATS leaves the
      SolarWinds status alone for a broken device too). Consider one area, with the danger
      area above, for every choice that changes a device's status in ATS, Workspace and
      SolarWinds: Broken, Decommission, Lost or stolen, and what each would send.
- [x] **A person's Devices list shows two, then See more.** Built 2026-12-22. (2026-12-22) In the person
      window, list the first two devices (the current one first), then a **See more**
      button that shows the rest, with a count ("See 3 more"). It goes back to two when
      the window opens again.
- [x] **One box for scanning and finding.** Built 2026-12-22 for Check out and Check in.
      Enter on typed text: an exact asset ID or serial, or a name or ID with students
      under the box, goes to ATS as typed; one device fits, it scans that one; several
      fit, it stays a filter. A scan clears any half-typed filter. (2026-12-22) Check out and Check in show the
      blue scan box and, under it, the list's own "Find an asset ID, serial or name"
      box. Make them one box, the scan box:
      - A scanner's fast input (it ends in Enter) works as a scan, as now.
      - Typing by hand filters the device list as you type, and still offers the
        matching people to pick, as the scan box does now. Enter on typed text acts
        on it only when it names exactly one device or person; otherwise it stays a
        filter. Esc clears it.
      - The Filter button moves up beside the scan box; the list's Find box goes.
      - A scan never leaves its text in the list's filter.
      - To settle when building: Manage, Devices (no scanning there, so keep its Find
        box); whether a half-typed filter is kept when a scan comes in.
- [x] **Front office mode plain in the header.** Built 2026-12-22: "Front office" and the school in
      a block of the desk's own colour, a stripe along the header, and the browser tab says it.
      (2026-12-22) When the desk is a front office,
      the header should say so clearly, for example a "FRONT OFFICE" label with the school,
      in its own colour, so nobody mistakes it for a tech desk.
- [x] **Check out / Check in less prominent** (asked 2026-12-23, built 2026-12-23: ATS opens on
      Manage > Devices; one smaller "Check in/out" button after Manage opens the one-box desk;
      F2/F3 still work. The Desk layout still opens on its desk. Check in/out isn't part of the
      repair process: repairs go through Repairs and the device's panel.) Day to day, techs may not check
      devices in and out much, but the Lists layout opens in Check out, with Check out, Check in
      and Manage as the three big buttons. Not "everything under Manage" (it hides the desk's
      scan jobs and adds a click). Proposed: open on Manage > Devices; the header leads with the
      tabs; Check out and Check in become one smaller "Check in/out" button (F2/F3 still work)
      that opens the one-box desk, where a card then a device hands out and a device alone checks
      in. Alternative: make Jobs the default layout, where they are two tiles among many.
- [x] **Serial must contain only while tagging** (asked and built 2026-12-24). It only guards against
      scanning a barcode that isn't the serial, so it is no longer in Settings' "For this stretch of
      work": it shows in Options on New asset setup (tagging, and tagging again after Untag), with
      a "?" that says what it's for. Its chip still shows while it is set.
- [x] **Declutter pass** (asked and built 2026-12-24). A "?" hint (Hint.tsx) now holds the long
      help text that sat on screen: the practice strip, the idle banner line, empty lists, Admin
      log, Records (Backups, Jamf, Updates to ...), each setting's explanation, Repairs' Show
      finished, the panel's Danger area. Look up has no extra banner line (the bar says it).
      Settings is a grid of cards. Fixed style clashes: Reports/Records/Admin log/Settings tabs now
      sit on the right; "Not ready" readable on amber; main buttons and red Delete styled; Send
      tables, label tools, Admin log and Records padding lined up.
- [ ] **Left from the declutter review** (not built): one "Print" menu for People's two print
      buttons; hide Devices' Type column when it is always the Working-on type; WORKING AT and an
      empty Batch as quiet lines (C# banner kinds); a compact scan bar while no audit, collection
      or recycling list is open; the selected tab's bold shifting its neighbours; the panel's
      "Last:" line repeating "With ... since"; the Jamf window's long paragraphs as hints.
- [x] **Desk layout lined up** (asked and built 2026-12-24). The Desk column borrowed the device
      panel's "now" style, which centred everything at different widths. Now one left-aligned
      column: the mode switch, what to scan next (large), a numbered step strip, then the banner.
      Just done uses words ("Checked in", "Location recorded") instead of step codes; Keys is a
      plain list.
- [x] **Tiles instead of rows, in the Jobs layout only** (idea 2026-12-24, built 2026-12-24 as
      below; Reports stay rows). Jobs'
      home screen is tiles; inside a job (Devices, People, Loaners, Repairs, Carts, Recycle...)
      it's still the long list with columns. Idea: each item becomes a tile there too. The
      search box and filter chips stay on top, so typing cuts it down fast. Lists and Desk
      layouts keep rows. To decide before building:
      - What a tile shows: asset ID large, status as a colour band, who has it, school; for a
        person, name, grade and their devices; for a repair, asset, student, days open.
      - Clicking a tile opens the same panel; right-click gives the same menu; Recycling and
        Batch need a tick box on each tile.
      - Column sorting goes: a small "Sort by" menu instead.
      - Thousands of devices: show the first ~200 tiles with "Show more" (or only draw what is
        on screen), so the page stays quick.
      - A Tiles / Rows switch per job, remembered per tech, so rows are one click away.

- [x] **Menus and Settings laid out like the original ATS** (asked 2026-12-28; built 2026-12-28,
      keeping the tab row: the user chose "Build it, keep tabs"). The
      user is unsure about the new version's menus and Settings and wants them set up like the
      original's, so moving between the two is easy.
  - **Today:**
    - The original has a menu bar: File, Reports, Fix, Setup, Help, then Refresh from Google and
      the sign-in at the right.
    - ATS-Next has no menu bar. It has a row of tabs (Devices, People, Carts, Repairs, Loaners |
      New asset setup, Audit, Collection day, Recycle, Batch | Reports, Records, Admin log,
      Settings, Front office), and Settings is a list of 12 sections.
  - **1. A menu bar like the original's**, above the tabs, with the same menus in the same order
    and the same item names where ATS-Next has the feature. Each item opens the ATS-Next place
    that does it (check each one while building):
    - **File:** Import asset IDs, Generate asset IDs (Records, Asset IDs). Import student roster,
      Import staff list, Add staff member (Records, Students / Staff). Student barcode sheets,
      Command barcode sheet. Import existing devices, Add an existing device, Add existing
      devices by scanning (Records, Existing devices). Back up now, Restore from a backup
      (backups). Open the station folder. Exit.
    - **Reports:** Audit devices (scan a pile). All reports (Reports tab). Student device history,
      Grade report, Maintenance and touches. Today's hand-outs (live), Today's check-ins (live),
      Daily activity. Loaners. iPads and Macs in Jamf. Export for the asset system, Export the
      list as shown.
    - **Fix:** Reprint a label, Print name label, Undo last. Undo last hand-out, Undo last
      check-in, Void a check-in, Undo last import, Match imports to Google. Reassign or untag an
      asset ID. SolarWinds: check and update.
    - **Setup:** Labels. Station settings. Print a student label with every hand-out, Student
      label size, Update Google with each hand-out and check-in. Bulk swap, Bulk return (ticks,
      the same switches as the top row). Google sign-in, Jamf sign-in, SolarWinds sign-in.
    - **Help:** Help guide (F1), Keyboard shortcuts, Open the error log, About. Check for updates.
    - Items only ATS-Next has go where they fit best: Tech desks, The old station and front
      office Sheets under Setup; Admin log under Reports.
    - Same keyboard shortcuts as the original where they don't clash: Ctrl+I import asset IDs,
      Ctrl+H today's hand-outs, Ctrl+R reprint, Ctrl+Z undo, Ctrl+L labels, Ctrl+M manage, Ctrl+E
      export, F1 help.
  - **2. Settings grouped as the original's Station settings tabs:** General, Hand out and check
    in, Google, Reports, Loaners, Repairs, Office and sharing, Email. Labels stays its own window
    (Setup, Labels), as in the original.
    - ATS-Next's own sections fold in: This station and Backups into General; Check out and
      check in into Hand out and check in; Repairs and loaners split into Loaners and Repairs;
      Audits and the school year into Reports; Connections' sign-ins into Google (Jamf and
      SolarWinds as their own Setup items, like the original); Tech desks, The old station and
      front office Sheets into Office and sharing.
    - Schools and Sign-in have no tab in the original: Schools under General, Sign-in at the
      right of the menu bar as in the original.
  - **Built:** the menu bar above the tabs (not at a front office desk), the shortcuts, and
    Settings in ten parts: General (this station, schools, sign-in, backups), Hand out and check
    in, Google, Reports, Loaners, Repairs, Office and sharing (front office desk and Sheets, tech
    desks, the old station), Labels, Jamf, SolarWinds. The tab row and screen layouts stay.
    - Left out, because ATS-Next has no such feature yet: Exit, Help guide, Open the error log,
      Check for updates, Command barcode sheet, Update Google with each hand-out and check-in
      (sends are always on), Undo last import / Match imports to Google, Void a check-in, Export
      the list as shown (each list has Save as CSV), Today's hand-outs/check-ins live (Daily
      activity instead). Sign-in stays at the top right of the header, not in the menu bar.
    - Undo last hand-out / check-in are one item, "Undo an earlier hand-out or check-in", which
      opens the Admin log.

## New version: where the front office Sheets live (decided 2026-12-22)

- **One shared drive for everything: "ATS-Next".** The user doesn't want a drive per school.
  There is a folder per school (`FES`, `AMHS`, then one for each building that joins), and
  each school's Sheet goes in its folder.
- **Members:** IT are Managers. Each front office account (or a Google Group per office) is
  a **Contributor**: they can add and edit files, but not delete or move them.
- **Why the offices are drive members:** the drive's "only drive members can open files"
  setting is on, and the user can't change it (it's a Workspace setting). So a Sheet can't
  be shared with an office on its own.
- **What keeps the schools apart:**
  - Each Sheet is encrypted with its own school's passphrase (SheetCipher), so an office
    that opens another school's Sheet sees only scrambled cells.
  - A Sheet edited by mistake is repaired: ATS notices and sends again what was lost.
  - The offices will see the other schools' folder and Sheet names, so name them by
    school only.
- **Limited access is on** for the FES and AMHS folders (set 2026-12-22). Only people added
  to a folder directly can open it and its Sheet; being a drive member isn't enough. So
  each office is (1) a drive member, because the drive allows only members, and (2) added
  directly to its own school's folder as an editor. Other IT staff need adding to each
  folder too. Members may still see the other folders' names.
- **Trial:** made 2026-12-22 in the ATS-Next drive: folders `FES` and `AMHS`, each with an
  empty Sheet ("ATS-Next FES", "ATS-Next AMHS"), not yet connected or shared. ATS-Next
  refuses the current ATS's Sheet. **2026-12-23:** the same made for the other 8 schools in
  the old version's schools.csv (folder with limited access, plus an empty Sheet "ATS-Next <school>"):
  Bennington Elementary, MAUHS, MAUMS, Molly Stark School, Monument Elementary, Pownal
  Elementary, Shaftsbury Elementary, Woodford Elementary. Still to do: add the two offices to the drive and to their
  own folder, then connect each Sheet in Settings with its passphrase.
- [x] **"Add a school" on IT's station** (decided yes 2026-12-23, built 2026-12-23). It makes the school's
      folder and empty Sheet in the ATS-Next drive and asks for the passphrase. It goes
      with the automatic new-building setup planned after the trial. ATS-Next's own sign-in
      would need a Drive permission to make files, and it would turn on limited access for
      the new folder (Drive's inheritedPermissionsDisabled).
      *Built:* Sharing with front offices, **Make its folder and Sheet...** (needs Connections'
      Google sign-in with Drive): finds the ATS-Next drive, makes or reuses the folder (limited
      access) and the Sheet "ATS-Next <folder>", optionally shares the folder with the office's
      account, then connects with a passphrase ATS makes and shows the setup card. Drive goes
      through DriveGate: no delete, move or copy. Not tried against the real drive yet.

## New version: easier front office setup (requested 2026-12-22, built 2026-12-22 apart from the Drive part)

The user found connecting a front office too hard. On the first try, Connect was greyed out
with no reason given: the IT copy had no listed schools (AMHS was known only from device
records), so the dialog's School choice was empty. Ideas to make it one guided flow:

- [x] **Say why, never grey out silently.** With no listed school, Connect says "Add the
      school to the list of schools first" and offers **Add a school...** right there.
      A school without an OU gets a warning: "No OU: the front office will get no
      students".
- [x] **"Set up a front office..." on IT's station, one dialog, in steps:** *(Drive part built
      2026-12-23 as Make its folder and Sheet..., see Add a school.)* Built: the steps are
      in the Connect dialog, a passphrase of four words is suggested, and the OU box suggests
      OUs from the student list (no new Google permission). Not built: ATS making the folder
      and Sheet itself. With the drive.file permission Google lets ATS write only in folders it
      made, so it would need full Drive permission; left for now.
      1. Pick the school, or add it. Pick its student OU from a list read from Google
         (read-only), rather than typing the path.
      2. ATS makes the school's folder (limited access) and empty Sheet in the ATS-Next
         drive, and shares the folder with the office account typed in. This needs a
         Drive permission for ATS's sign-in (see the shared drive note above).
      3. ATS suggests a passphrase of a few words, shows it once, and connects.
      4. It shows a **join code** for the office: one short code holding the Sheet and the
         school (never the passphrase), to type or scan on the office computer.
- [x] **"Make this a front office..." on the office computer, one dialog:** Built in **Make
      this the front office desk...**: IT's link and passphrase, an optional PIN, and it connects.
      No join code: the Sheet's link is the code, and the office learns its school from IT's
      records. type the join
      code and the passphrase. It turns on Front office mode and sets the school from the
      code, asks for an optional PIN, then connects. Today these are three separate steps
      in Settings (mode, school, Allow Google Sheets, Connect).
- [x] **One place on IT showing every school's front office:** connected or not, last
      sync, waiting changes, clashes, with Set up / Disconnect beside each.
- **Switching schools already exists:** the header's **At** choice, which shows once two
  or more schools are listed. FES wasn't on the list yet, so the user didn't see it. The
  set-up flow above should make adding the second school obvious.

## New version: Jamf (requested 2026-12-23, building)

User: put the original ATS's Jamf features into ATS-Next; ATS reads and writes an iPad's (and
Mac's) user and location/building with a check in / check out like Chromebooks; shows the
configuration profiles and policies applied; applying *existing* profiles and policies is
wanted, never creating new ones.

- **Jamf rule changed (2026-12-23):** Jamf is no longer read-only for ATS. Still only the
  student ID goes to Jamf (username): never a name or email. No MDM command, no delete, no
  new profile, policy or group.
- [x] **1. Check in / out tells Jamf** (old Update Jamf): asset tag (only when Jamf has none),
      username = student ID on a hand-out, cleared on check-in, building = the school's Jamf
      building (one Jamf has; set per school, else the school's name), room = cart slot,
      PO number = Batch / PO text from tagging (only when Jamf has none). Queue jamf_send,
      its own write lock (only those fields, one device, PUT), the station's update client.
      Locked like Google and SolarWinds until the user says to unlock. *Built 2026-12-23:*
      `JamfPlan`, `JamfWriteGate`, `JamfSender`, Records > Updates to Jamf, the setting
      "A check-in also sets an iPad's or Mac's building in Jamf". Still to do: a place on the
      school form for its Jamf building name (the `jamf_building` column is read already).
      *Done 2026-12-23:* "Its building in Jamf" on the school form.
- [x] **2. What Jamf has on a device:** profiles, apps, groups, and a Mac's policies (read).
      *Built 2026-12-23:* "Profiles, apps and groups" under a device's Jamf look-up.
- [x] **3. Applying existing ones:** add or take a device off an existing *static* group;
      the profiles and policies scoped to that group then apply. Same write lock rules.
      *Built 2026-12-23:* "Static groups" in the device's Jamf window (smart groups are never
      offered); the lock allows only one device added to or taken off one group. Locked: what
      would be done goes in Records > Updates to Jamf. The update client will need Update
      Static Mobile Device Groups and Update Static Computer Groups.
- [x] **4. iPads and Macs in Jamf** (old window): a saved copy refreshed from Jamf, matched
      by serial; add Jamf's tagged devices to ATS, set type from Jamf, CSV; edit building /
      room / PO for checked ones, fix asset tags either way, mark retired.
      *Built 2026-12-23:* Records > iPads and Macs in Jamf: Refresh from Jamf (read-only, no
      user fields kept), matched by serial with the old statuses and the Jamf warnings,
      "Needs a look" filter, find, open the ATS device, Save as CSV. **Still to do:** add
      Jamf's tagged devices to ATS, set type, the bulk edits, fix asset tags, mark retired
      (the edits go through the Jamf lock), and the audit using this copy.
      *Done 2026-12-23:* checkboxes with Add checked to ATS, Set type from Jamf, Edit checked...
      (building, room, PO), Fix asset tags... (ATS's ID to Jamf only: the label is the truth;
      taking Jamf's tag into ATS would mean relabelling, so it isn't offered), Mark retired...
      (Jamf: retired building, no room or username; ATS: decommissioned). Jamf changes go
      through the write lock and Updates to Jamf.
- [x] **5. Audits:** Jamf's flags (not managed, not supervised, FileVault off, Lost Mode,
      asset tag differs, no check-in for N days, decommissioned but still managed).
      *Built 2026-12-23* as warnings in a device's Jamf look-up (30 days, as the old
      AuditStaleDays). Still to do: the same flags across an audit's devices (with item 4's
      saved copy, so an audit doesn't look up each device).
      *Done 2026-12-23:* an audit scan of an iPad or Mac adds "Jamf: ..." flags from the copy.

## New version: setup card for a front office (decided 2026-12-23, built 2026-12-23)

Replaces pasting the Sheet link and typing a passphrase at the front office. Chosen: option B,
so it fixes the passphrase too.

- **At IT:** Connect a front office... makes the key itself (no passphrase to make up) and
  shows a **setup card**: a QR code on screen, plus a "Save setup file..." button for a USB
  stick. The card holds the school, the Sheet and the key.
- **A short code locks the card:** 6 digits that IT reads out to the tech. The card is useless
  without it, so a lost USB stick or a photo of the screen doesn't give the key away. The code
  is used once and kept nowhere.
- **At the front office:** Make this the front office desk... gets "Scan the setup card" (the
  barcode scanner, if it reads QR codes) or "Open setup file...", then the 6-digit code. School,
  Sheet link and key all fill in; nothing to paste. ATS deletes the setup file after it's used.
- **Still works the old way:** pasting the link and typing a passphrase stays as a fallback
  (scanners that can't read QR codes, no USB).
- **To check first:** whether the front office scanners read 2D/QR codes; a phone showing the
  QR code works too.
- The key never goes to GitHub, the Sheet or the log; the card expires (say, 24 hours).
- **Built:** QR code drawn by ATS itself (no outside package; checked with OpenCV), card locked
  with AES-GCM and the code through PBKDF2. A 6-digit code can be guessed offline by someone who
  has the card itself, so it only adds to the folder's limited access; it isn't the only lock.

## New version: schools I cover (requested 2026-12-22, built 2026-12-22)

Today a tech works at one school at a time: lists can show **All schools**, but hand-outs,
loans and repairs only work at the school picked under **At**, so a tech who covers FES and
AMHS keeps switching. The user covers both and wants to see them together most of the time;
some techs never leave their building; the front office should only ever see its own.

- [x] **Each tech picks the schools they cover** (one or several), once. *(Backend: setting
      `covers.<email>`, `Station.SetCovers`, option `covers` in /api/option, `covers` and
      `techCovers` in the page's state. Nobody signed in: one school only, as before.)* Remembered with their
      Google sign-in, not the computer, so a shared desk follows whoever is signed in.
- [x] **Several schools:** *(Every limit, count, report, collection list and the lists' own
      filter uses the set.)*
      Lists, counts and reports show them together, with the School
      column. Hand-outs, check-ins, loans and repairs work for any device or student at any of
      them, with no switching and no "BELONGS TO" between them. A school outside the set still
      warns as today (Move to / Keep in; a student there can't be given a device).
- [x] **One school:** nothing is asked at start any more; everything works as today.
- [x] **The start question** ("Which school are you at?") only comes up for a tech who hasn't
      picked yet. Signed in, the header's **At** button opens the picker: tick the
      schools, and pick where new devices and carts go. Not signed in, **At** works as before.
- [x] **Where one school is still needed:** tagging a new device and making a cart. It
      defaults to the last one used, and the Tag fields' School chip changes it.
- **Front office: unchanged.** Locked to its one school by IT, and it only ever has that
  school's students, loaners and devices.
- Settled: **All schools** means every school in the list. A set is per signed-in tech;
  nobody signed in keeps one school per computer.
- [x] ~~Reports that compare schools side by side.~~ Decided 2026-12-23: not wanted. Reports are
      needed, but per school (as now), not compared.

## New version: one scan desk (decided 2026-12-22, built 2026-12-22)

The user picked layout B of the three mockups (`next/docs/mockups/layouts.html`): one desk
for a tech with a scanner, no modes to switch. Built only when the user says "build".

- **One desk in place of Check out and Check in.** Scan a card or a device and ATS works out
  the job. The front office desk already works like this (Desk.Office.cs), so its rules are
  the starting point. **The user's rules (2026-12-22):**
  - **A student with no device, then a device tag:** the device is assigned to them.
  - **A device assigned to someone, scanned on its own:** shows the device's details. It is
    **not** checked in (and never set Available) just by the scan; check-in is a choice
    from the details, or F3.
  - **Check-in always asks why**, except in bulk check-in mode.
  - **A loaner that is out** checks back in, unless it is marked missing or misplaced.
  - **A device already marked broken, scanned again:** left as it is for now (no automatic
    repair). Audits keep their own rules.
  - **An available device, scanned on its own:** shows its details. While the details are
    still open, scanning a known student's card assigns the device to that student. Any
    other scan just carries on as normal.
  - **A missing device (a loaner or anything else), scanned:** asks to hold the device for
    further action. *(Recorded 2026-12-22.)*
  - **The duplicate lock stays** (a student given a second device within the window). On the
    desk its banner asks: **Reassign** to the new device, or **Keep current**. It explains
    the likely mistake (scanned twice, or the wrong student's card) and shows both device
    ids: the one they were just given, and the one scanned now.
- **F2 and F3 stay, as overrides:** F2 makes every scan a hand-out and F3 a check-in, for
  bulk runs (bulk swap, bulk return). Esc goes back to the desk.
- **A step strip says what the next scan is for:** for example "Device: DEMO1007, broken" ✓,
  "Repair: cracked screen" ✓, "Loaner for Maya" (now), Done, with a large "Now scan a loaner
  for Maya" and buttons for the other choices (No loaner, Change the problem, Cancel).
- **Just done, at the right:** the last few steps, each with its own Undo. Undoing an older
  step is refused when something later changed the same device or person.
- **Waiting on the desk:** loaners due today, repairs ready to give back, from what ATS
  already knows. A click opens the list.
- **Manage (F4) stays** for lists, reports, jobs and settings.
- **A device from another school, scanned:** flagged, and not handed out until the flag is
  resolved. *(Decided 2026-12-22.)* Today the scan says "BELONGS TO ..." with Move to / Keep
  in and does nothing, but leaves no mark.
  - **The fix is made in SolarWinds first**, then synced to ATS. ATS doesn't move it.
  - Until then the device is in a **held status of ATS's own**, never sent out: not a
    Workspace status and not a SolarWinds one.
  - Still to confirm: the hold clears by itself when the SolarWinds sync brings the device's
    new school; where held devices are listed (a Filter choice, the device window).
- **A student who already has a device is given a second one:** the device they have moves
  to a status of its own, to be dealt with case by case, and the reason for the replacement
  must be given. *(Decided 2026-12-22.)* Today ATS asks to check the old device in, then
  asks why.
  - **The original device is marked not returned**, as in the original ATS (the new version's
    **Not collected** is that status), and **the tech must accept a manual confirmation at
    check-out** before the second device goes out. *(Decided 2026-12-22.)*
  - Still to answer: a set list of reasons (broken, lost, left at home...) or typed;
    whether Bulk swap still skips the confirmation (today it marks the old device not
    collected without asking).
- **An unknown barcode, scanned:** asks the tech to verify it in SolarWinds, and puts the
  device on hold (the same ATS-only held status as another school's device). *(Decided
  2026-12-22.)* How it's kept and cleared: see the answers below.
- **Answered 2026-12-22, built 2026-12-22** (the held status, the second-device rule and the unknown barcode above too):
  - **A missing device, scanned:** the choices are **Found, back in service**, **Found, to
    repair**, **Keep missing, hold it aside**, and **Cancel**.
  - **A device in repair, scanned:** shows the repair's details and state, with **Ready for
    pickup** and **Give back** where allowed. Never handed out.
  - **The Options switches** (Bulk swap, Tag fields) move to **Settings**.
  - **Undo on each step:** an Undo on each of the last 5 steps in Just done, refused when a
    later step changed the same device or person.
  - **The held status clears by itself** when the SolarWinds sync brings the right school (or
    the unknown device), with a note in the log.
  - **Held devices are listed** under a **Held** choice in the Filter button, and the device
    window shows a banner.
  - **"Not collected" is renamed "Not returned"**, as in the original ATS.
  - **Replacement reasons:** a set list (Broken, Lost, Stolen, Left at home, Upgrade) plus
    Other with a typed note.
  - **Bulk swap** skips the check-out confirmation and still marks the old device Not
    returned; its banner says so.
  - **A second student's card while one student is waiting:** refused until the tech presses
    Esc to drop the waiting student.
  - **An unknown barcode on hold:** a placeholder record with only the barcode, listed under
    Held, merged into the real device when the SolarWinds sync brings it in.
- Every one scan desk question is answered and built. Not built: holds aren't shared through the front office Sheet (the office refuses another school's devices already).
- **Built 2026-12-22 as a screen layout** (see Screen layouts below): the Desk layout has the
  step strip, the big next-scan line, Just done, Waiting on the desk and Keys. It still uses
  F2 hand out / F3 check in.
- **Built 2026-12-22: the rules above** (`ScanMode.Auto`, Desk.Auto.cs, Station.Hold.cs, AutoDeskTests),
  the duplicate lock's Reassign / Keep current banner, the answers above, per-step Undo in Just
  done, and the Options switches moved to Settings.
- Suggested order: the desk's rules and step strip first (core, with tests), then Just done
  with per-step Undo, then Waiting on the desk, then removing Check out / Check in.

## New version: screen layouts (built 2026-12-22)

Three layouts of the same ATS, picked under Settings > **Screen layout**. Each tech keeps
their own choice (on this computer, by Google sign-in). The front office always gets its own
screen.

- [x] **Lists** (today's screen): the list fills the screen; Check out, Check in and Manage
      across the top. For techs who work from the list: filtering, sorting, many devices.
- [x] **Desk**: the scan fills the screen, with what ATS waits for next, a step strip, what
      was just done and what is waiting (late loaners, repairs, clashes). F4 Manage has the
      lists. For a busy desk with a scanner.
- [x] **Jobs**: a home screen of job tiles (Hand out, Check in, Repairs, Loaners, Collection
      day, Audit, New devices, Carts, People, Recycle, Batch), each with a live count. A job
      opens on a screen of its own; F4 goes back to Jobs. For jobs done now and then.
- [ ] Ideas: ask techs which they use after a few weeks; drop or merge a layout nobody picks.

## New version: admin log (idea, 2026-12-22)

The device and person windows now show only what a tech needs. If the full detail is
wanted (import notes, who did each step, undone steps), it would go in an "admin log"
area of its own, under Manage. Built 2026-12-22: **Admin log** under Manage, every step
newest first, searchable, undone steps struck through.

## Enrollment stick (Pico)
Paused 2026-12-22: it's working well for now.
- [ ] After the Wi-Fi step (the SSID entry and whatever that window needs),
      once the Chromebook is connected: wait 10 seconds, then press Tab and
      Enter. Change the stick's script (`enroll-stick\`) and its tests.

## Performance
- [x] Review sluggishness in the app. Done 2026-12-22, timed on a copy of the real records:
      every request answers in 7-60 ms, a look-up scan opens in about 130 ms, and tabs
      switch in about 100-200 ms. Start-up was the slow part (3.3 s): the check for a copy
      already running waited a second for Windows to refuse a connection (now skipped when
      the port is free), and the exe is now compiled ahead (ReadyToRun). About 2.6 s now.
      Look again if a station still feels slow, with what it was doing.
- [x] Review follow-ups (2026-12-23): audit and recycle screens read only the devices they show;
      the typing box reads the schools once, not per name; grades, collection lookups and
      Next free lighter; list sorting reuses one comparer.
- [ ] Left, not needed yet: the first load sends every device row (fine at a few thousand), and
      the recycle list counts each list's rows one by one.

## After the AMHS and Fisher trial
- [ ] Automatic setup for a new building (its Sheet, passphrase and OUs).
- [ ] Loaners enabled or disabled in Google (on hold: assume loaners are
      always enabled).
- [ ] Revisit email settings per person (today they are per building).

## Pinned
- [ ] A message on the Chromebook itself for missing devices (a Missing-OU
      wallpaper or a Chrome extension), instead of only email.

## Backlog (low priority or on hold)
- [ ] Zebra ZXP Series 3 card printer support. Not designed.
- [ ] Shared-cart slot users: record which students use each shared cart
      slot (station only, never sent to Google). On hold: techs may not
      need it.

## Settled rules to keep in mind
- Student data stays in the district's Google (Workspace and the
  building Sheets). To devices, only the student ID goes to Google
  (annotated user) and Jamf (username).
- The "issued to" user in ATS is never changed by synced Google data; a tech
  changes it by hand.
- The front office never closes repairs. IT marks a repair complete
  (Repaired -> Hold), the office scans it back to the student, and the
  loaner is due then. *(In the new version IT gives it back, 2026-12-22.)*
- Missing devices stay assigned and enabled; lost devices are disabled.
  Missing-device emails go only to the last signed-in user when that isn't
  the assigned student, with a copy to the front office.
