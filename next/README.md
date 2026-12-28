# The new ATS

The C# and database version, built beside the current station (see
`../ROADMAP.md`). **The station in the parent folder is still the real one.**
Nothing here changes its files, and nothing here sends records to Jamf or
SolarWinds (what it would send is only listed, while sending is locked). Google gets records only if you connect a test Sheet for a front office,
and they're encrypted before they leave the PC. Signing in asks Google who you are,
and nothing else.

Built so far: **the database and importer (step 1), the rules, the main screen and
sign-in without label printing (steps 2 and 3), and carts, collection days, audits,
recycling, batch actions, reports, list imports, backups, settings, and front office mode
with its Google Sheet from step 5.**

## One app, on Windows, Mac and Linux

It's the same program, screens and database everywhere. Each system gets its own
download: `ats.exe` is the Windows one, and on a Mac or Linux (including Linux on
a Chromebook) the file is called `ats`. The only part that will need Windows is
printing on the Brother. So far it has only been run on Linux.

## Import the station's records

1. Run `ats-import.exe`. It asks for the station's `data` folder and for a place
   to put the new database (`C:\ATS-next`). The station can stay open.
2. Read `import-report.txt` in that place:

| Result | Means |
|---|---|
| **MATCH** | The new database agrees with the station |
| **DIFFERENT** | Something differs and nothing explains it. Send the report to whoever works on the importer |
| **STOPPED** | A file, column or kind of row the importer doesn't know |

"To settle in the station" lists records that contradict themselves, like one
student with two devices. Fix those in ATS, then import again. Each import
starts from nothing, so run it as often as you like.

**What's private:** the report has asset IDs and serials, but no names or
student IDs, so it can be shared. The database (`ats.db`), the `snapshot` folder
and `import-details-PRIVATE.txt` hold student data. Keep them on the PC, out of
Drive and GitHub.

Point it at the `data` folder rather than a backup: backups leave out missing
devices, audits, collection days, recycle lists, email settings and sign-in
history.

## Try the main screen

Run `ats.exe`. It opens in the browser, on the database `ats-import.exe` made in
`C:\ATS-next` (`ATS-next` in your home folder on a Mac or Linux). With no database it offers made-up records. Keep its black window
open: closing it stops ATS.

**Its own window (Windows):** run `ATS-Next.exe` instead, with the same `--db`, `--port` and
`--demo` as `ats.exe` (for example `ATS-Next.exe --db "C:\ATS-next\ats.db"`). It is the same ATS in
a window of its own, with no browser around it and no black console window. Closing the window
stops ATS (after its last backup).

- There is no address bar, Back, Reload or Inspect. F5, Ctrl+R, Ctrl+P and the browser's other
  keys go to ATS, so Ctrl+R is always Reprint a label. Right-click gives ATS's own menus, and Cut,
  Copy and Paste in a box.
- Links that leave ATS (a Sheet, help pages) open in the PC's browser. So does **Sign in with
  Google**, because Google refuses to sign in inside an app's window: sign in there, and the
  browser tab says "Go back to the ATS-Next window". The window then reloads and comes to the
  front, signed in.
- It needs Microsoft Edge WebView2, which Windows 11 has. Without it, ATS opens in the browser,
  and a message keeps it running until OK is pressed.
- Going live (`--go-live`) is still typed in `ats.exe`'s console. `ATS-Next.exe` starts only
  on a database that is there: it says so if there isn't one.
- Its cache is in `%LOCALAPPDATA%\ATS-Next\WebView2`. The records stay in the database.

Import with the `ats-import.exe` that came with it, because older ones didn't
bring the scan settings across. Close ATS before importing. An import replaces the
database, so practice work is thrown away.

Only this PC can open it, in one window at a time.

ATS opens on **Manage** (F4) → Devices. Checking devices out and in is one smaller button
after it, **Check in/out**: it opens the one-box desk, where a student's card then a device
checks it out, and a device on its own shows what it is with **Check in...**. F2 (check out
only) and F3 (check in only) still work, and the button then says Checking out or Checking in.
The Desk layout still opens on its desk.
Manage opens its own toolbar: Devices, People, Carts, Audit, New asset setup, Repairs
and Loaners, then the less used Collection day, Recycle, Batch, Reports, Records,
Settings and Front office. Under Manage → Devices (and People, Repairs, Loaners, Reports,
Records, Settings), a scan only looks up: the device or person opens, and
nothing is changed. The other Manage pages scan the way they always have. While you check
devices out or in, Manage shows anything overdue, a front office clash or a missing backup.

Under the scan bar, a banner shows what just happened, in green, amber or red. When
nothing has happened yet it is one quiet line, so the list has the room.

Settings for a stretch of work (Bulk swap, Loans due today, Bulk return, Batch / PO,
New asset setup's Type and School, and the audit's Check labels) are
in **Settings, General**, under "For this stretch of work". **Serial must contain** shows only
in Options while on New asset setup (tagging, or tagging again after Untag): it only guards against
scanning a barcode that isn't the serial. **Options** at the right of the scan bar
opens the same switches as a menu over the job, so a student waiting at the desk is kept;
"All settings" goes to Settings. Bulk swap counts only in Hand out. Whatever is on shows as a chip beside the scan bar ("Bulk swap on ✕"), and
clicking the chip turns it off.

Under Manage, the look-up box is one compact line. Manage's tabs go in three groups:
every day (Devices, People, Carts, Repairs, Loaners), now and then (New asset setup,
Audit, Collection day, Recycle, Batch), and at the right, looking after the station
(Reports, Records, Admin log, Settings). In a window narrower than 1280 px the last two groups fold
into **More**. Narrower than 1240 px, the lists leave out the School and Tagged columns
(a saved file or printout still has them). On a screen 1600 px or wider, a device or
person window sits at the right, so the list stays in view.

In Check out and Check in, the scan box also finds in the device list. A scanner's input
is a scan as always. Typing by hand narrows the list as you type, and the names of
students who fit show under the box. Enter acts on what you typed only when it is one
device (or a student or name): when several devices fit, it stays a filter. Esc empties
the box. The **Filter** button beside it picks what the list shows (Assigned, Available,
In repair and the rest), with a count for each. Manage → Devices keeps its own Find box.

A device or person opens in a window over the middle of the list. For a device, ATS's
record is on the left, and Google, Jamf and SolarWinds are on the right when ATS was
started with the station's sign-ins (looked up as it opens, read-only). What can be done
with it is in a bar along the bottom: every action at once, with no More. Decommission,
Lost or stolen, Wrong serial and Untag are apart at the end, under **Danger area**, in red
outline, because they are hard to take back. Esc or Close shuts it. The list around it can still
be clicked, and a scan goes on as usual. **History** and Google's **Recent users** (newest
first, read-only, not kept) each open in a window of their own. A person's window lists only
their device now (since when) and the ones before it (when each came back, and why if noted):
two at first, then **See 3 more** for the rest.

What works:

| Where | What |
|---|---|
| **School** | Asks which school you're at each time it starts, with the last one picked. Changes are for that school's devices. Search and details cover every school |
| **Check out, Check in, New asset setup** | Swaps, bulk swap, bulk return, exceptions, the duplicate lock, "Working on" one type, devices waiting on an old list, undo |
| **Devices** | Broken, lost, stolen, missing, reassign or untag, type and school, maintenance, tickets, history |
| **Right-click** | On a device or person in any list, a cart's slot, or a Jamf list row that is in ATS: **Open**, then what its panel offers (the same list, so a front office sees only its own), **Copy asset ID** and **Copy serial**, and the danger area last, in red. The menu key or Shift+F10 opens it on the row in focus; the arrow keys move, Esc closes. A scan while it is open closes it and goes to the scan box. |
| **Repairs, Loaners** | Send for repair with or without a loaner, ready, back or beyond repair. Beyond repair marks the device broken, not decommissioned: decommission it later as its own step, from its panel or the Recycling list. Beyond repair while the student has a loaner: the repair stays open ("Needs a new device") until the student is handed a new one; then it closes and a front office loaner is due back. Loans with a due date, and what's overdue |
| **People** | Who has what, who needs a device, who left with one. Add staff. Student IDs as barcodes, a homeroom to a page. Name labels with any name and ID, a preferred name say, on paper or straight to the Brother: nothing is checked or recorded |
| **Carts** | Add, fill by scanning, count, print the cart's label and slot numbers |
| **Collections** | Collect from grades, homerooms, everyone, or old devices still out. A scan checks the device in, and you see who is left. Ones started in the old ATS carry on |
| **Audits** | Scan a pile or a room: what doesn't add up is flagged, and what should be there and isn't is listed. Check that labels are on the right devices |
| **Recycling** | Scan or paste a pile. See which are ready and which somebody still has, then mark the ticked ones decommissioned in one go |
| **Batch** | Scan or paste a list, or press **Put these in Batch** under the device list or a report. Then one action for all of it: into a cart, out of their carts, a school, or a type. It says first which ones it can't be done for, and one Undo takes it all back |
| **Reports** | 16 of them, by date or grade where it fits, with audits due, suspected missing, and two audits compared. Any list or report prints, or saves as a CSV |
| **Ad hoc reports** | Reports → **New ad hoc report**: start from ATS's devices or the saved copy of Jamf, Google's Chromebooks or SolarWinds' assets; pick columns from any of them (matched by serial, SolarWinds also by asset ID) and filters (is, has, empty, before/after, more than or within so many days ago). **Save as a report** keeps it in the Reports list under Your own. The copies are read on **Refresh from …** (signed in under Settings, Google, Jamf or SolarWinds; no user fields, no notes). It changes nothing. Example: start from SolarWinds, Service Date more than 365 days ago |
| **Records** | Bring in students, staff or asset IDs (CSV, text or `.xlsx`), or make a run of asset IDs. Bring in devices that already have labels: a whole list, one by hand, or several with only the scanner. Backups, and putting one back |
| **Admin log** | Every step recorded, newest first: when, who and at which computer, the device, the person and the note. Undone steps are struck through. A Find box searches all of it, and **Show older** pages back |
| **Settings** | A menu of ten parts, grouped like the original ATS's Station settings tabs (General, Hand out and check in, Google, Reports, Loaners, Repairs, Office and sharing, Labels, Jamf, SolarWinds), each with a line saying how it stands now. A part opens in a window of its own with **Save** and **Cancel**: nothing in it is saved until Save, and then all of it or none; closing with changes asks first. Each setting shows its unit, and its usual value when it differs. Lists (check-in reasons, repair words, maintenance kinds, who may sign in) are edited a line at a time: change in place, Up/Down, Remove, Add, and "Put back the usual list"; a repeat is refused. The repair words show which check-in reasons they catch. The search box narrows the menu to the parts that have the word. General holds this station's school and layout, the schools, sign-in and backups. Schools: add, rename or take one off, with its OUs |

A list import says what it would do before it does it, and makes a backup first.
It can't be undone with Undo: put that backup back instead. A list of existing devices
has its own **Undo the last import**, which keeps any device something has happened to since.

Backups go in `backups` beside the database: when ATS starts and stops, and every
10 minutes if something changed. It keeps the newest 30, and the last of each day
for 90 days. They hold student data.

### The menu bar

A menu bar like the original ATS's sits above the tabs, with the same menus in the same order:
**File, Reports, Fix, Setup, Help**. Each item opens the ATS-Next place that does the job:

- **File:** import asset IDs, students, staff and existing devices (Records), generate asset IDs,
  student barcode sheets, add a staff member or an existing device, Back up now, Restore from a
  backup, Open the station folder.
- **Reports:** Audit devices (scan a pile), All reports, Daily activity, Why devices came back,
  Maintenance and touches, Grade report, Student device history, Repeat repairs, Loaners, iPads
  and Macs in Jamf, Manage Chromebooks, Admin log, Export for the asset system.
- **Fix:** Reprint a label (by asset ID or serial), Print name label, Undo last, Undo an earlier
  hand-out or check-in (the Admin log), Reassign or untag an asset ID, SolarWinds: check and update.
- **Setup:** Labels, Station settings, the student label at hand-out and its size, Bulk swap
  and Bulk return (ticks, the same switches as the top row), Google, Jamf and SolarWinds
  sign-in, Office and sharing.
- **Help:** Keyboard shortcuts, About ATS-Next.

The original's shortcuts work: **Ctrl+I** import asset IDs, **Ctrl+H** Daily activity, **Ctrl+M**
Manage Chromebooks, **Ctrl+E** export for the asset system, **Ctrl+R** reprint a label (it doesn't
reload the page), **Ctrl+L** labels, **Ctrl+Z** undo, **F1** the shortcuts. **Alt** with a menu's
underlined letter opens it. The front office desk has no menu bar.

### Sign in

Without this, what is done is recorded under the computer's user name.

1. Copy the `client_secret...json` that ATS uses (in its `data` folder) beside
   `ats.db`. Keep it on the PC: never in Drive or GitHub.
2. Reload the page. **Sign in with Google** appears at the top right, and nothing
   can be changed until somebody signs in.
3. In Settings, General, Sign-in, add the school's domain to "Who may sign in". Empty lets in any
   Google account.

It asks Google for the address only, keeps no password or key, and stays signed in
on that computer until **Sign out**. Tested against a stand-in for Google, not the
real one yet.

### Screen layouts

Settings, General, **Screen layout** picks how the screen is laid out, for whoever is signed in on
this computer:

- **Lists**: the device list fills the screen, with Manage and Check in/out on top. It opens on Manage → Devices.
- **Desk**: one scan desk. Scan a card or a device and ATS works out the job:
  - a student's card, then a device: handed out;
  - a device somebody has: its details only. **Check in...** is a button, and asks why;
  - an available device: its details. A student's card scanned next gets it; anything else
    carries on;
  - a loaner that is out: checked back in;
  - a device marked missing: nothing changes until you choose **Found, back in service**,
    **Found, to repair**, **Keep missing, hold it aside** or **Cancel**;
  - a broken device: its details only;
  - a device in repair: what is wrong, for how long, and whose it is, with **Ready for pickup**
    (or **Give back** once it is ready). It is never handed out from here;
  - a second student's card while one is waiting for a device: refused until **Esc** drops
    the first.

  On every layout:
  - **A device from another school** scanned in hand out, check in or the desk is **Held**:
    ATS's own status, never sent to Google or SolarWinds. It can't be handed out or lent
    until its site is put right in SolarWinds. The hold clears by itself when its panel shows
    SolarWinds has it at a school you work at (or the school is one you cover), or press
    **Fixed in SolarWinds: move to ...** once it is.
  - **A barcode ATS doesn't know** is held too: check it in SolarWinds. It is listed as Held in
    the device list until ATS knows it (tagged here), then the hold clears by itself. **Not a
    device: let it go** takes a mistyped scan off the list.
  - **A student who already has a device** can be given another only after a confirmation:
    the one they have comes off them and is marked **Not returned** (the old ATS's name; it was
    "Not collected" here) until it is handed in, and a reason is needed (Broken, Lost, Stolen,
    Left at home, Upgrade, or type another). **X handed in now** on the banner takes it in at
    once; when the reason was Broken the button is **X handed in: send for repair**, which marks
    it Broken and asks about the repair. Bulk swap skips the question and still marks it Not returned.
  - **Just done** on the desk has an **Undo** on each of the last five steps. It is refused if
    something since changed the same device or person.

  **F2** (hand out only) and **F3** (check in only) are for bulk
  runs. While checking out or in, the scan bar's top row always shows **Bulk swap** (Hand out) or
  **Bulk return** (Check in), and in Hand out and Check in/out the **Student label** switch and its
  size (18 mm label, 24 mm label: the name label templates found). With Student label on, each
  hand-out to a student prints their name, ID and ID barcode on the Brother with that template
  (never for staff); a label that fails says so and the hand-out stands. Student label and its
  size are saved (Settings, Labels, "Print a student label with every hand-out" and
  "Name label template"); **Esc** goes back to the desk. The screen shows what the next scan is for, the steps
  so far, what was just done and what is waiting. **F4 Manage** has the lists.
- **Jobs**: a home screen of jobs (Hand out, Check in, Repairs, Loaners, Collection day,
  Audit…), each opening on a screen of its own. **F4** goes back to Jobs.
  Inside a job the list is **tiles**, one card per device, person, repair or cart: the asset ID
  or name large, the status with its colour band, and the main details. The search box and
  filter cut it down as before; a click opens the panel and right-click gives the same menu.
  **Sort by** sits above the tiles; long lists show 200 at a time with **Show more**. **Show as
  rows** (and **Show as tiles** back) is kept per job for each tech. Reports stay rows.

The front office always has its own screen.

### Schools I cover

Signed in, a tech who covers more than one school ticks them under **At** at the top of
the page, once. Lists, counts, reports, hand-outs, loans and repairs then work across those
schools with no switching. The same picker sets where new devices and carts go. A school
outside the set still warns as below. Nobody signed in: one school at a time, as below.

### One school at a time

With two or more schools in the list, ATS asks **Which school are you at?** when it starts.
Change it during the day at the top of the page. With one school, or none, nothing is asked.

- **Lists, counts and reports** show the school you're at. A search also finds the other
  schools' devices and people, after your own. **All schools** shows everything.
- **A device from another school** opens with all its details and history. To change it,
  press **Move to** your school first. Scanned, it says "BELONGS TO", with
  **Move to** and **Keep in**.
- **A student of another school** can be found, and can hand a device in, but can't be given
  or lent one until the student list has them at your school. Their school comes from their OU,
  using the OUs in the list of schools. Staff can be given one anywhere.
- **Not limited:** audits, finding a missing device, tagging for another school, imports and Undo.
- **No school recorded** counts as yours, so older records aren't locked. Handing a device out
  records your school.

### Front office mode

For the computer at a school's front office. Turn it on in **Settings, Office and sharing, Front office desk**, with a
PIN if you like: changing it back then takes the PIN. Importing the records of a front office
that runs the current ATS brings its mode and PIN along.

| To | Scan |
|---|---|
| **Lend a loaner** | **Hand out device** (or just start scanning): type the student's name or scan their card, then scan the loaner. ATS asks whether they are handing in a device for repair. Yes: scan it, say what is wrong, and it goes in repair while the loaner is lent until it is back. No: **No, just the loaner**, and it is due in 3 days |
| **Take a loaner back** | The loaner on its own |
| **Take in a broken device** | The device on its own. ATS asks what is wrong with it (what the student or teacher said); left empty, the repair says "Brought to the front office" |

- **What it shows:** Loaners, Repairs, Missing, and a small Settings page. The first time it's opened each day, it starts with the overdue loaners.
- **Only loaners can be lent.** Until step 4 those are the ones in the loaner pool that was
  imported. After it, they are what is in the school's loaner OU.
- **Missing** lists what IT marked missing in ATS, and never anything from SolarWinds. The office
  only looks at it. Scanning one says to keep it and tell IT. Lending it, taking it back or
  sending it for repair clears the mark, because it's there.
- **Temp loaner:** with a student held, scanning a spare or another student's own device offers **Lend as a temp loaner...** (3 days). For another student's device, it is checked in from them with a note that it was lent, the loan says whose it is (Loaners list: "Temp loaner", "it is ...'s"), and when it comes back it is handed back to them.
- **A loaner lent for a repair** is due when the repaired device is picked up. Scanning the repaired device says to take the loaner back first: scan the loaner, then **Give back to ...** hands theirs back.
- **Overdue loaners are red:** a red note above the Loaners list, the rows in red with "Overdue" in the Due back column, and a red badge on the tab.
- **Repairs stay in ATS.** Nothing goes to the ticket system, and there's no ticket number to fill in. The Repairs list has no Ticket column there, and shows the problem only for repairs the office started.
- **Repairs start at either place, and only IT closes them.** IT marks a repair **Ready for
  pickup**; then the office's scan offers **Give back to ...**. The office can **Cancel the
  repair...** it started by mistake (it isn't an official ticket), unless IT has done something
  with it since. The office sees where a repair stands, not IT's notes or ticket.
- **What it can't do:** everything else: closing repairs, marking things missing,
  one-time loans, reports, labels. That is refused by the records
  themselves, not only hidden.
- **Its school** is asked for once and then fixed.
- **PIN lost?** Close ATS, then start it at that computer with `ats --leave-office`.

To look at it with made-up records: `ats --demo --office`.

It does less than the current ATS's front office, on purpose (see above). Also, a student whose own
device is already in repair gets the loaner without a third scan, and a loaner knows which repair
it was lent for.

### Look a device up in Google, Jamf and SolarWinds (read-only)

Open a device and choose **Look it up** under *In Google, Jamf and SolarWinds*. ATS shows what each one has for it (asset ID, user, location or building, and a few more) beside what ATS has, and marks where they differ.

- **Practice or live.** An imported database starts as practice: nothing is sent to Google, Jamf or SolarWinds, and
  the yellow PRACTICE bar shows. `ats --go-live --db <the database>` makes it live, once (type LIVE to confirm): from
  then on its changes are sent, and an import refuses to replace it. Made-up records never go live.
- **It has its own sign-ins (Settings, Google, Jamf and SolarWinds, or Setup in the menu bar).** Google (sign in as the Workspace admin account: Chrome devices, and Drive for Add a school), Jamf (the address, the read-only client and, optionally, the update client) and SolarWinds (the API token), each with **Sign in...**, **Test** (one read, nothing changed) and **Sign out**. They are kept in the `sign-ins` folder beside the database, encrypted for this Windows user on this PC, never in the database, its backups, a Sheet or a log; a secret is never shown again. While it has none of its own, **Bring over the old station's sign-ins** copies them once from `Documents\asset-tagger\data` (or `ats --station-data <folder>`), so nothing is retyped; after that it uses only its own. It never does this by itself. Sending stays locked in this version. A front office has none. `ats --no-outside` leaves the links off.
- **It is locked to reading.** Every request goes through one lock in the program (`ReadOnlyGate` in `Outside.cs`). It lets out only `GET` requests, over https, to Google's Admin API, the station's Jamf and its SolarWinds, plus the one request each that gets an access token. Anything else, such as a change, a move, a wipe, another site or a redirect, is stopped before it is sent. No setting turns the lock off.
- **Jamf warnings.** For an iPad or Mac, the look-up also says whether Jamf manages it (and supervises an iPad), when
  it last checked in, and warns when something doesn't add up: not managed, not supervised, a Mac not enrolled
  through Automated Device Enrollment or with FileVault off, Lost Mode on, a different or missing asset tag, no
  check-in for 30 days, or decommissioned here but still managed.
- **iPads and Macs in Jamf.** *Records, iPads and Macs in Jamf* keeps a copy of every iPad and Mac Jamf has, read
  again only when you choose **Refresh from Jamf** (read-only; Jamf's user fields are not read or kept). Each is
  matched to ATS by serial and marked: in ATS, not in ATS (can be added, no asset tag in Jamf, or its tag is used
  here), in ATS as another type, asset tag differs, or tagged here but not in Jamf, with the Jamf warnings. *Needs a
  look* shows all but the ones that match; **Save as CSV** saves what is shown.
- **Changing the checked ones.** Tick devices in that list (or **Check all shown**), then: **Add checked to ATS**
  (Jamf's tagged ones ATS hasn't, as iPad or Mac, with nobody), **Set type from Jamf**, **Edit checked...** (the
  building, room or PO number in Jamf), **Fix asset tags...** (ATS's asset ID, the label, goes to Jamf), or **Mark
  retired...** (in Jamf: the retired building, default *Recycled*, and no room or username; in ATS: decommissioned,
  unless somebody has it). Each says first what it will do. The Jamf ones go through the write lock and show in
  *Updates to Jamf*; nothing is wiped or deleted.
- **Jamf warnings in audits.** An iPad or Mac scanned in an audit also gets Jamf's warnings (not managed, asset
  tag differs, no check-in for 30 days...) from that saved copy, so refresh it before a big audit.
- **A school's Jamf building.** If Jamf calls a school's building something else, put that name in *Its building in
  Jamf* on the school's form; iPads and Macs handed out there get that building.
- **Profiles, apps and groups.** For an iPad or Mac Jamf has, this button lists the configuration profiles, apps
  and groups on it, and a Mac's policies, read from Jamf each time and never kept.
- **Static groups.** The same window lists the Jamf static groups the device is in, with **Take off**, and
  **Add to group** for another. Jamf then gives it the profiles and policies set for that group. ATS never makes,
  renames or changes a group, and never touches smart groups. This is locked like the updates below: nothing is
  sent, and **Records, Updates to Jamf** shows what would have been, with who asked.
- Made-up records (`--demo`) are never linked.

### Brother labels

ATS prints the asset label on the station's Brother printer, with Brother's b-PAC as the current ATS does. The import takes the label profile the station is using (its template, printer, copies and the template's object names); **Settings, Labels** (Setup, Labels; Ctrl+L) shows and changes them.

- **Print label** (or **Reprint label**) is in a device's window. A printed label takes it off *Needs a label*, and its history says so.
- **Print a label as soon as a device is tagged** does that in New asset setup. It is off until you tick it.
- **Printer** is a list of the printers b-PAC can see (one that is off says so), with **Refresh**; the first choice, the printer the template was made for, leaves it to the template. **Print a test label** prints asset ID 00000 and serial TESTLABEL.
- **Choose a file...**, under **Browse...**, opens the Windows file picker in `templates\Brother`, like the old station. A file inside a folder ATS looks in is saved by its short path. The Advanced object name boxes suggest the objects in the asset label template.
- A template path typed with a leading `\` (`\templates\Brother\label.lbx`) is read as the short path, not the top of the drive.
- A template named without a full path, like `templates\Brother\label.lbx`, is looked for beside the database, then in the folder above `--station-data`, then in `Documents\asset-tagger`.
- **Browse...** beside the asset and name label templates (Settings, Labels) lists the `.lbx` files in a `templates` folder in those places, with each one's tape size, length and the objects it fills in. The ones made for that label come first. Pick one to fill in the box, then **Save**. A new template dropped in `Documents\asset-tagger\templates\Brother` shows up there.
- b-PAC works only in a 32-bit program, so printing goes through `ats-print.exe`, which has to be beside `ats.exe`. It sends exactly what ATS gives it, and checks that each object on the template took its text before it prints.
- Made-up records (`--demo`) never reach a printer.

### Updates to Google, SolarWinds and Jamf (locked)

Each hand-out and check-in of a Chromebook is meant for Google, as the current ATS does it: a hand-out sets the
asset ID and the user (a student's ID, nothing else about them; for staff, their email); a check-in clears the user and fills in an asset ID Google
doesn't have. Only what differs is sent, from what ATS has now, so an undo is sent as things stand. Google's own
data is never copied into ATS. **Records, Updates to Google** lists each one.

- **Sending is live only in IT's live copy** (`ats --go-live`). A practice copy looks the Chromebook up (a read, through
  the read-only lock) and records what it would have sent, as "Would send (locked)".
- **A loaner gets no user in Google or Jamf**, whether the front office lent it or IT gave it for a repair: only a
  device that is the student's own carries their ID. ATS never disables, deprovisions or moves a device in Google.
- **The write lock is a second one** (`GoogleWriteGate` in `Sending.cs`). Even unlocked, it lets out one kind of
  request only: a PATCH of one Chromebook's `annotatedAssetId` and `annotatedUser`, to Google's Admin API, with
  nothing else in it. It is unlocked only for a live database, and needs the station's Google sign-in to allow
  changes to Chrome devices.
- An iPad, Mac or Windows device is not for Google. A Chromebook Google doesn't know yet (not enrolled) is tried again every 5 minutes.
- Made-up records (`--demo`) are never linked, so their list only shows what is waiting.

SolarWinds is told what the current ATS tells it, each time a device is tagged, handed out or checked in: the
**status** (handed out, in a cart or a loaner on loan: Operational; a spare or a loaner in the pool: Spare;
decommissioned: Disposed; lost or stolen: Lost or Stolen, and only the status), the **site** (the device's school;
Molly Stark School is Molly Stark Elementary there, Woodford Elementary is Woodford Hollow) and the **Service Date**
(today). Broken or in repair leaves the status as it is; not collected yet tells it nothing. A record SolarWinds has
as Duplicate, Hold or Replacement is never changed. **Records, Updates to SolarWinds** lists each one.

- **Locked the same way,** with its own lock (`SolarWindsWriteGate`): even unlocked, only a PUT of one asset's status,
  site and Service Date gets out. Never a tag, a delete, a new asset or anything about a student.
- **Not yet:** the Lost/Stolen tags, "In Repair" for warranty repairs shipped out, and the station's own site list
  (`solarwinds-sites.csv`). Until then a school's name is its site, apart from the two above.

Jamf is told what the current ATS's Update Jamf tells it, each time an iPad or Mac is handed out, checked in, or put
in or taken out of a cart: the **username** (the student ID on a hand-out, nothing else about them, or a staff member's email; cleared on a
check-in or for a loaner), the **building** (the school, only a building Jamf has; on a check-in only when
*Settings, Hand out and check in, A check-in also sets an iPad's or Mac's building in Jamf to the school* is ticked), the **room** (the cart slot, like
"Cart one #5"; a slot label left from a cart is cleared), and the **asset tag** and **PO number** (the Batch / PO
text from tagging) only when Jamf has none. A different asset tag in Jamf is left as it is, and said so.
**Records, Updates to Jamf** lists each one.

- **Locked the same way,** with its own lock (`JamfWriteGate`): even unlocked, only a PUT of one iPad's or Mac's
  asset tag, username, building, room and PO number gets out, or one device added to or taken off one static group,
  as the station's update client. Never an MDM command
  (lock, wipe), a delete, or a new profile, policy or group.

### Tech desks: one set of records on several back-office computers

Two or more back-office computers can keep one set of records, with **no computer that has to
stay on**. They share through a folder of their own in the ATS-Next shared drive. About once a
minute, each desk sends up what it did and takes in what the others did. **Tested only against
a stand-in for Google Drive so far.**

- **Start:** on the desk whose records the group should have, open Settings, Office and sharing, Tech desks, Start
  a group. Give the folder a name, the other techs' Google accounts (they must be members of
  the ATS-Next drive), and a passphrase of a few words. The passphrase isn't kept anywhere:
  write it down somewhere safe. The desk needs Google signed in (Settings, Google), with Drive ticked.
- **Join:** on each other desk, open Settings, Office and sharing, Tech desks, Join a group, paste the folder's link
  from Drive, and type the passphrase. That desk's records are **replaced** by the group's. A
  backup is made first.
- **First to sync wins:** when two desks change the same thing (both hand out 31004), the
  change that reached the folder first is kept on every desk. The other desk's is taken back,
  and Settings, Office and sharing, Tech desks lists it under "Not used", with why. The header says "1 not used"
  until someone presses Got it. If that desk had already told Google, Jamf or SolarWinds, it
  tells them again, as the records now stand.
- **Offline:** keep working. What was done goes up when Drive can be reached again.
- **Each desk keeps its own:** settings, sign-ins, the queues to Google, Jamf and SolarWinds,
  and the saved copies of them. Only the desk that did something tells Google, Jamf and
  SolarWinds.
- **Lists:** a list brought in at any desk (students, staff, devices, asset IDs) reaches every
  desk as it was brought in. If another desk changed one of its students first, the list isn't
  used on any desk: bring it in again.
- **In the folder:** files are only ever added, never changed. Each file is encrypted with the
  group's passphrase. A copy of all the records goes up once a day, for a new desk to start
  from. A shared drive holds at most 400,000 items, so each desk moves its own old files to the
  drive's trash (where they can be put back for 30 days): change files after a week, once a
  newer copy has them, and front office turn files after 3 days. A desk that was off longer
  than a week starts again from the newest copy, with what it did meanwhile on top. For this
  the techs need to be **content managers** of the ATS-Next drive; otherwise Settings, Tech
  desks says the old files can't be moved to the trash.
- **A file no desk can read** (changed, or locked with another passphrase) is tried once more,
  then every desk goes on without it, and Settings, Office and sharing, Tech desks lists it under "Not used".
- **Leave:** Settings, Office and sharing, Tech desks, Leave the group. That desk's records stay as they are.
- **Front office Sheets:** connect each school's Sheet at any one desk, as in "Share with a
  front office" below. The other desks get its key through the folder. One desk at a time keeps
  a Sheet up to date: the one with the turn. When that desk is off (or without internet) for 10
  minutes, another desk that is on takes the turn. The front office then gets IT's records
  afresh ("IT'S RECORDS ARE HERE"), and nothing it did is lost. Settings, Office and sharing, Tech desks says how
  many Sheets this desk has. A desk takes a turn only with Google Sheets allowed on it
  (Settings, Office and sharing, Allow Google Sheets). Disconnecting a Sheet at one desk disconnects
  it at every desk.
- **Practice and live never mix:** a practice copy can only start or join a practice group.

### Send hand-outs and check-ins to the old station

While both versions are in use, ATS-Next can keep the old ATS up to date. Each hand-out and
check-in done here goes to the old station through its shared Google Sheet ("ATS shared log").
The old station reads that Sheet every few minutes and adds the rows the way it adds a front
office's.

- **Connect:** Settings, Office and sharing, The old station, Connect. Paste the old station's Sheet link and its
  shared passphrase (both are at the old station: Setup, Station settings, Office and sharing).
  - Google Sheets has to be allowed here first (Settings, Office and sharing), and the Sheet must be
    shared with that account as an editor.
  - ATS-Next checks the passphrase against the Sheet before it connects. The key is kept in
    `google-sheets.key` beside the records; the passphrase itself isn't kept.
- **What goes:** the record lines the old station would have written itself.
  - `issues`: Issued or Returned, with the asset ID, serial, student ID and name, time and
    operator.
  - `device-places`: the school, with no OU, so the old station's Update Google doesn't move
    the device.
  - `return-reasons`: a check-in's reason.
  - A swap, a take-over and an undo are sent as the hand-outs and check-ins they make.
- **What doesn't go:** loans, repairs, conditions such as Not returned, carts, and anything done
  before connecting. Nothing comes back from the old station this way.
- **Only what is done here:** a front office's actions and another tech desk's aren't sent
  again. Each row goes once: one sent twice has the same key, and the old station adds it once.
- **Offline:** rows wait here and go when Google can be reached. Settings, Office and sharing, The old station shows
  how many are waiting and when the last went.
- **Practice copies** connect only to a Sheet ticked as a test Sheet, so made-up hand-outs never
  reach the real old station.
- **Disconnect** stops sending. Rows still waiting are dropped: enter those at the old station.

### Share with a front office

A Google Sheet for each school carries what's new between IT and that front office. Both keep
their own records and work without internet. **Tested only against a stand-in for Google so far.**

**Once, before connecting:**

1. In the Cloud project ATS uses, turn on the **Google Sheets API**, if it isn't already.
2. Add the school under **Settings, General, Schools**, with its OU: the front office gets the students in
   that OU. The OU box suggests where the students are in Google, from the student list.
3. In the ATS-Next shared drive, make a folder for the school with limited access, and a new,
   empty Google Sheet in it. Share the folder with the account the front office uses. The Sheet
   the current ATS uses is refused.
4. Put the `client_secret...json` beside `ats.db` on both computers (see Sign in).

**Making the school's folder and Sheet:** with ATS-Next signed in to Google with Drive allowed (Settings, Google), a
school with no front office has **Make its folder and Sheet...** under Sharing with front offices. ATS makes a folder
with limited access in the ATS-Next shared drive and an empty Sheet "ATS-Next <folder>" in it (one there already is
used), shares the folder with the front office's account if you give one (it must be a member of the drive too), and
then connects it: the setup card follows. It never deletes or moves anything in Drive.

**On IT's computer:** in **Settings, Office and sharing**, press **Allow Google Sheets**. Under **Sharing with front
offices** every school is listed: connected or not, how the sync goes, and a warning when it has
no OU. Press **Connect a front office...** beside the school and paste the Sheet's link. ATS
makes the passphrase itself (nobody types or remembers it) and shows a **setup card**: a QR code
and a 6-digit code. Read the code out to the front office in person; don't write it on the card
or the stick. **Save to USB stick** puts the card on a stick too. The card works for 24 hours.
The code and the passphrase are kept nowhere, so if the card is lost before it is used,
disconnect the Sheet, make a new empty Sheet in the school's folder and connect that ("Show the
setup card again" on the banner works until ATS closes).

**On the front office's computer:** press **Allow Google Sheets** in Settings, Office and sharing, then **Make this
the front office desk...** in the same window. Type the 6-digit code, then scan the QR code on IT's screen with the
barcode scanner (it has to read QR codes), or leave the scan box empty with IT's USB stick in:
ATS finds the card on the stick and deletes it once it is connected. Add a PIN if you want
one. That one step makes it the front office and connects it to IT. The link and a typed
passphrase still work in the same box, for a Sheet connected before the setup card. (A front office desk made
before can still use **Connect to IT...**.)

- **The front office's records are replaced** by IT's for that school, after a backup. It gets
  that school's students, loaners and devices, and nothing of the other schools.
- **What the front office does** goes out at once. IT picks it up within half a minute, and the
  other way round. The front office's page says "Up to date" or "Working offline, 4 changes
  waiting, last synced 8:12".
- **Both did something to the same device?** Nothing is changed at IT. It waits on the
  **Front office** tab until IT picks one. If both took the same loaner back, nothing is asked.
- **One front office computer per school.** Connecting a second one takes over, and the first
  one says it isn't shared any more.
- **Don't edit the Sheet.** If somebody does, ATS notices and sends again what was lost.
- **Google's permission and the Sheet's key** are in `google-sheets.key` beside the database, and
  in no backup. On Windows only the same Windows user can open it. Disconnecting the last Sheet
  deletes the permission.

**On purpose, not the same as the station:**

- **Name labels print on paper** from the browser, several to a page, or one at a time on the
  Brother with **Print on the Brother**. That uses the hand-out label's design (Settings, Labels,
  "Name label template"; `templates\Brother\student-label.lbx` unless changed):
  its objects StudentName, StudentID and StudentIDBarcode get what was typed, and the ones the
  design doesn't have are left out. Asset labels go to the Brother too (see *Brother labels*).
- **Undo puts back exactly what was there,** or says why it can't. It won't undo
  something that has changed since, or that was done in the old ATS.
- **The next free device** is never a loaner, a cart device or a missing one.
- **"Available" always means a tagged device that's ready.** An unused ID is
  "Not tagged".
- **A tagged-again device keeps its condition.** If it was broken, it says so.
- **Untagging or decommissioning takes a device out of its cart.**
- **A loaner can't go in a cart.** Take it out of the loaners first.
- **An audit doesn't show what Google says** of a device yet, so it flags only what the
  station's own records show. A missing device it finds is flagged, not marked found.
- **A device expected on a collection day** can be a staff member's too, with "Everyone".
  Staff with two devices aren't listed as having an old one.
- **A count of a cart** can be left for something else and gone back to.
- **One student list import replaces the list,** as before, but warns when more
  than half of the students would come off it.
- **Recycling marks devices here only.** Disable or deprovision them in Google, and mark
  them in SolarWinds, with the current ATS for now. One that somebody still has, or that
  is away for repair, is left as it is.
- **Batch changes the records here only.** Its Google and Jamf actions (move to an OU, disable,
  reboot and so on) come with step 4. A device of another type than "Working on" is left out, not a
  reason to do nothing. The list is kept only while ATS is open.
- **A renamed school** is renamed everywhere at once: its devices, carts and staff follow. One taken
  off the list stays in the records of what was there.
- **Old Excel files (`.xls`)** have to be saved as `.xlsx` or CSV first.

**Not in yet:**

- Command barcodes, and backups to a second place.
- The "check the records" report, and a student's own printed history.
- Moving a device in Google or Jamf when it changes school, OU checks, and everything else that
  talks to Google, Jamf, SolarWinds or email.

## Work on it

Needs the .NET 10 SDK, and Node 22 for the screen (the build runs it).

```
dotnet test tests/Ats.Data.Tests
dotnet test tests/Ats.Core.Tests
dotnet run --project src/Ats.Hub -- --demo
npm ci --prefix tests/screen
npx --prefix tests/screen playwright install chromium
node --test tests/screen/*.test.cjs
```

To make the programs, once for `src/Ats.Import` and once for `src/Ats.Hub`, and on Windows the label
helper (`dotnet publish src/Ats.Print -c Release -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -o publish`, always 32-bit). For
another system, put `linux-x64`, `linux-arm64`, `osx-arm64` or `osx-x64` in place
of `win-x64`:

```
dotnet publish src/Ats.Hub -c Release -r win-x64 --self-contained -p:PublishSingleFile=true -p:EnableCompressionInSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -o publish
```

On Windows, `ATS-Next.exe` (its own window) too:

```
dotnet publish src/Ats.Window -c Release -r win-x64 --self-contained -p:PublishSingleFile=true -p:EnableCompressionInSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -o publish
```

| Where | What |
|---|---|
| `src/Ats.Data/Migrations/` | The tables. A change is a new numbered file, never an edit to an old one once it has been used for real |
| `src/Ats.Data/Import/LegacyFiles.cs` | Every station file, its columns and kinds of row. **A new one in the station goes here** |
| `src/Ats.Data/Import/Importer.cs` | Records to database |
| `src/Ats.Data/Import/StationView.cs` | What the station would show, for the comparison |
| `src/Ats.Import/` | The program you run |
| `src/Ats.Core/Station*.cs` | **Every rule**, once. One action is one save: the change and its history together, or neither |
| `src/Ats.Data/TableFile.cs` | Reads a list from another system: CSV, text or Excel |
| `src/Ats.Core/Desk.cs` | What a scan means: who or what is being waited for, the questions, the duplicate lock |
| `src/Ats.Core/Station.Share*.cs`, `SheetSync.cs` | What is shared with a front office, and how each side takes it in. They know nothing of Google |
| `src/Ats.Hub/GoogleSheets.cs`, `Sharing.cs` | Google Sheets itself, and when to sync |
| `src/Ats.Hub/` | The program you run: serves the screen to this PC only |
| `web/src/` | The screen. It shows and asks, and never decides |
| `tests/screen/` | The screen in a real browser. Needs Playwright |
| `tests/station-view/` | Runs the station's own loading code from `lib\station` |

How it's checked: `MessyRecords.cs` makes up records with the damage real logs
get. `StationView` must agree with the station's own PowerShell on them, and the
database must agree with `StationView`. The PowerShell half is skipped where
there is no PowerShell (`ATS_PWSH` names one that isn't on the path).
