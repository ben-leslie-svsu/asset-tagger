# Moving ATS to a database and the browser

A plan for replacing the CSV files with a real database, and PowerShell with a
language that has more room to grow. Nothing here is built yet.

Written 2026-12-21 against `main` at `550f098`.

## Summary

- **Recommendation:** rebuild ATS as a **C# (.NET 10) program with a SQL
  database (SQLite), used through the browser**. A small helper program on each
  PC with a label printer does the Brother printing.
- **Browser, file imports, database writes and Brother printing together:**
  yes, all four work. A web page can't do them alone; the program behind it
  does the parts a browser isn't allowed to do.
- **Any operating system.** The screens work on Windows, Mac, Chromebook, Linux
  and iPad. Only Brother printing needs Windows, so it's an optional add-on. See
  [Working on any operating system](#working-on-any-operating-system).
- **Not an emergency.** The CSV logs are add-only and backed up, and ATS keeps
  working while this is built. The old and new versions run side by side until
  the new one has proved itself.
- **Decide this before the "one building per station" build.** In a database a
  building is one column. Building the folder-per-building version first means
  building it twice. See [Effect on PLANS.md](#effect-on-plansmd).
- **The biggest open question is where the database lives.** Recommended: one
  hub for IT. **Decided 2026-12-21:** the front office runs independently, with
  its own copy, and syncs through a Google Sheet. See
  [Decision 1](#decision-1-where-the-database-lives).

## What ATS is today

Measured from the code:

| | |
|---|---|
| Station code | about 32,200 lines of PowerShell in 53 parts, plus 2,950 for Avery, DYMO and previews |
| Functions | about 1,100, sharing about 380 script-wide variables |
| Windows and dialogs | more than 40 |
| Tests | 70 suites, about 11,600 lines |
| Record files | about 40 CSV, JSON and text files in `data\` |
| Places that read a CSV | about 86 |
| Places that add to a log | about 47 |

It depends on Windows for: Brother b-PAC (COM), Excel (COM, for `.xls` and
`.xlsx` imports), DPAPI (saved sign-ins), the Windows print spooler (printer
status) and WinForms (every window).

### What's wrong with the CSV files

| Problem | What it means here |
|---|---|
| **No all-or-nothing saves across files** | One swap writes `issues.csv`, `device-places.csv`, `device-status.csv` and the Sheet queue one after another. A crash in the middle leaves them disagreeing. Device 3391 ("In repair" with no repair record) is the kind of mismatch this allows; its actual cause isn't confirmed. |
| **No rules in the data itself** | "One tag per device" and "one device per student" are only checked by code. Any path that forgets the check can break them. |
| **Everything is replayed at start** | Every log is read from the first row to work out who has what now. It gets slower every year. |
| **The same rule written several times** | For speed, the list's status logic exists in PowerShell and again in compiled C#. They drifted apart, and loaners on loan showed as Available. |
| **Sharing is home-made** | About 1,200 lines (`47-SheetSync.ps1`) copy rows between stations through an encrypted Google Sheet, on a timer. Two stations can act on the same device before they sync. |
| **Files get locked** | Excel or Drive holding a file open can block a save. |

### What's right with them

Keep these in the new version:

- History is never rewritten. An undo is a new row.
- A person can open the records without ATS.
- Losing power costs at most the last row.
- ATS never edits a log to "fix" it; it reports the problem.

### What's limiting about PowerShell

- Windows PowerShell 5.1 gets no new features, and the WinForms code can't be
  opened from another device.
- It does one thing at a time. A slow Google call or Sheet sync can freeze the
  window; the recent freeze fixes work around that.
- Row-by-row work is slow, which is why there is already C# inside it.
- Script-wide variables mean a change in one part can break another, and
  nothing warns you until it runs.
- The tests need Windows and real-shaped records, so they can't run on GitHub
  or in a cloud session.

### What a migration will not fix

- A card scanned twice in a bulk hand-out. A database would have saved the CND
  swaps just as happily; the duplicate guard is what prevents them.
- Wrong or missing data in Google, Jamf or SolarWinds.
- Rules nobody has decided yet (temp loaners, for example).

## What a browser can and can't do

| Need | In a web page alone | With a local or hub program behind it |
|---|---|---|
| Barcode scanner | Yes, it's a keyboard | Yes |
| Telling a scan from typing (key timing) | Yes | Yes |
| Import CSV or Excel | Yes, the user picks or drops the file | Yes, and Excel isn't needed |
| Save to a database | Only a private one inside that browser. Not shared, and clearing browser data can erase it | **Yes, a real one** |
| Brother b-PAC printing | Only through Brother's browser extension | **Yes** |
| DYMO | DYMO's own local service | Yes, as now |
| Avery sheets | Yes, the print dialog appears | Yes, without the dialog |
| Printer status and queue | No | Yes |
| Alarm sound | After the first click on the page | Yes |
| Keep sign-ins encrypted | Not safely | Yes |
| Write backups to a folder | Awkward | Yes |
| Own window and taskbar icon | Yes, installed as an app from Edge or Chrome | Yes |

### Three ways to print to the Brother from a browser

| | How | For | Against |
|---|---|---|---|
| **A. Print helper (recommended)** | A small Windows program on the printer's PC runs b-PAC, as ATS does now | Keeps your `.lbx` designs, the barcode fit check, previews and printer checks. Nobody installs a browser extension | One more program to install on PCs with a printer |
| **B. Brother's browser extension** | Brother's Chrome, Edge and Firefox extension lets page script use b-PAC | Official, no helper to write | Windows only. b-PAC *and* an extension on each PC. A browser update or policy can break it. Whether the fit check works through it is untested |
| **C. Talk to the printer directly** | Send Brother's raster commands over USB or Wi-Fi | No b-PAC, not tied to Windows | Labels must be redrawn in our own code; `.lbx` designs are lost |

Brother lists the PT-E550W as supported by b-PAC 3.2 to 3.4, in 32-bit and
64-bit, and Windows 11 from version 3.4.003. The SDK's bitness has to match the
program's. Today's 32-bit relaunch goes away once the right SDK is installed.

**A is the pick, with B as the fallback** if the helper can't be installed.

## Working on any operating system

Brother's b-PAC only runs on Windows. That limits **where the print helper
runs**, not where ATS runs.

| Piece | Windows | Mac | Linux | Chromebook | iPad |
|---|---|---|---|---|---|
| Screens (browser) | Yes | Yes | Yes | Yes | Yes |
| The ATS program itself | Yes | Yes | Yes | Yes, as a Linux app | No |
| Brother printing with b-PAC | **Yes, optional** | No | No | No | No |
| Sending a label to a Windows PC's printer | Yes | Yes | Yes | Yes | Yes |

- **Printing is an optional feature.** With no print helper connected, hand-out,
  check-in, loans, repairs, audits and reports all still work. Print buttons are
  greyed out and say why.
- **You can still print from any device.** A Chromebook at a cart can choose
  "Tech station printer", and that Windows PC's helper prints the label.
- **Tagging is the exception.** It normally prints before it saves. With no
  printer, ATS offers "Tag without printing" and lists those devices as needing
  a label.
- **Avery sheets** can be made as a PDF and printed from any system.
- **Later, if needed:** Brother publishes the PT-E550W's raster commands, which
  could allow printing with no Windows PC at all. The label designs would have
  to be redrawn, so it isn't in this plan.

Using other devices together with your stations needs a hub (option A or
B in [Decision 1](#decision-1-where-the-database-lives)).

### Chromebooks: web app or Linux app

| | Installed web app (use this day to day) | Linux app |
|---|---|---|
| What it is | The hub's page, installed from Chrome with its own icon and window | The whole ATS program running on the Chromebook |
| Setup | One click, or pushed out from Google Admin | The Linux feature turned on for each Chromebook, then installed and updated on each |
| Records | The shared ones on the hub | Its own separate copy, unless syncing is built |
| Works without the network | No | Yes, on its own copy |
| Student data on the Chromebook | None kept | Yes, the full database |

Both can be offered, because the same program builds for Linux on Intel and ARM.
The Linux app suits a demo, training, or a one-person setup. For real work next
to other stations, use the web app.

- District-managed Chromebooks may have the Linux feature blocked in Google
  Admin, and some models don't support it.
- A Chromebook shouldn't be the hub: ATS would stop when it sleeps or the user
  signs out.
- **Offline cart work** (scan with no Wi-Fi, send later) is a separate feature.
  The web app can do it for simple scans such as audits; hand-outs need the
  live records to avoid conflicts. Not in this plan yet.

### What it takes

Only `Ats.Print` may use Windows-only features. Today's Windows encryption for
saved sign-ins, the printer status check and the Avery drawing code each need a
version that works everywhere, or move to the helper. Chromebooks and iPads also
need testing with your scanners.

## The options

### Option 1: Keep PowerShell, swap CSV for SQLite

- **Good:** the smallest change; fixes unsafe saves and slow starts; staff see
  no difference.
- **Bad:** touches about 130 read and write places in code you want to leave.
  No browser, and the same freezes and limits.
- **Pick it if** a rewrite is off the table.

### Option 2: C# program, browser screens, SQL database (recommended)

- **Good:** all four things you asked for. PowerShell already runs on .NET, so
  b-PAC, DPAPI, spooler and Google code translate closely, and ATS already
  contains C#. Mistakes are caught when it's built. One `.exe`, nothing else to
  install. Most tests can run anywhere.
- **Any system:** the hub and screens aren't tied to Windows; only the print
  helper is.
- **Bad:** a real rewrite. A new `.exe` may need approval from whoever manages
  the PCs. Changes need a build step instead of editing a script.

### Option 3: Python program, browser screens, SQL database

- **Good:** easy to read; the enrollment stick is already Python; b-PAC works
  through `pywin32`.
- **Bad:** packaging and updating Python on Windows PCs is fiddly, it's looser
  about mistakes, and none of the existing C# or .NET code carries over.
- **Pick it if** whoever maintains this knows Python and not C#.

### Option 4: Electron or Node (JavaScript throughout)

- **Good:** one language for screens and logic.
- **Bad:** b-PAC, DPAPI and the spooler need third-party bridges. Larger
  installs, and many outside packages to keep patched.

### Option 5: A pure web page, no program behind it

- **Good:** nothing to install.
- **Bad:** no shared database, no printer status, printing only through the
  extension. **It doesn't meet the need.**

### Option 6: Cloud-hosted (Google Cloud and similar)

- **Good:** works from anywhere, managed backups, nothing to run on site.
- **Bad:** student records in a new hosted system need a privacy review and
  probably a district agreement. Running cost. Stops when the internet does.
  Still needs the print helper.
- Option 2 can move here later without a rewrite.

### Option 7: An existing product (Snipe-IT and similar)

- **Good:** someone else maintains it. Snipe-IT is free, open source and has an
  API.
- **Bad:** I found no evidence that it covers your Brother labels, Jamf,
  SolarWinds, the front office loaner desk or bulk swap days, so those would be
  custom work around it.
- Worth an hour's look before committing to a rewrite.

### Side by side

| | 1 PS + SQLite | **2 C#** | 3 Python | 4 Electron | 5 Page only | 6 Cloud | 7 Product |
|---|---|---|---|---|---|---|---|
| Safe database | Yes | **Yes** | Yes | Yes | No | Yes | Yes |
| Browser | No | **Yes** | Yes | In a wrapper | Yes | Yes | Yes |
| Works beyond Windows | No | **Yes, except b-PAC** | Yes, except b-PAC | Yes, except b-PAC | Yes, except b-PAC | Yes, except b-PAC | Yes |
| b-PAC printing | Yes | **Yes** | Yes | With a bridge | Extension | With helper | Custom |
| Reuses today's code | Most | **Some, and all the rules** | Rules | Rules | Rules | Rules | Little |
| Easy to install | As now | **One exe** | Fiddly | Large | Nothing | Helper | Server |
| Effort | Medium | **Large** | Large | Large | n/a | Large, plus approval | Medium, with gaps |

## Decision 1: where the database lives

This matters more than the language.

### A. One hub for everyone

One computer runs ATS and holds the database. Every station, front office
included, opens it in a browser.

```
  Tech station PC          Front office PC          Laptop at a cart
  browser + print helper   browser + print helper   browser
          \                       |                    /
           \______________________|___________________/
                                  | HTTPS, district network
                         ATS hub: program + database
                                  |
                  Google, Jamf, SolarWinds, Gmail
```

- Everyone sees the same thing at once. **The Google Sheet sync goes away**,
  with its passphrase, outbox and merge rules.
- API sign-ins and backups are in one place, and an update happens once.
- **Needs:** a computer that's always on (a small dedicated PC or a server; a
  tech's PC works too, but restarts and sleep stop everyone), a name and an HTTPS certificate, and the district
  network reachable from each building.
- **If the hub or network is down, every station stops.** Plan for it with a
  printed hand-out sheet, entered afterwards.

### B. One hub, and an independent front office (recommended)

The same as A, except the front office PC runs ATS itself, in front office mode,
with its own small database. The two never connect to each other: they exchange
changes through an encrypted Google Sheet, as today. Everyone else uses the hub
in a browser.

**Decided 2026-12-21:** the front office is independent and syncs through a
Google Sheet. Where the hub runs is still open.

```
  Tech station, laptops, Chromebooks          Front office PC
  browser (print helper optional)             ATS in front office mode
          |                                   + its own small database
          | HTTPS                                      |
          |                                            |
       ATS hub  <---->  encrypted Google Sheet  <------+
  program + database      (one per building)
          |
  Google, Jamf, SolarWinds, Gmail
```

- **The desk never waits on the hub.** Every action saves locally first, so
  lending, returns and repair intake work with the hub off or the internet down.
- **It holds only what the desk needs:** its building's students, loaners, open
  loans, repairs and missing devices.
- **It shows where it stands:** "Up to date", or "Working offline, 4 changes
  waiting, last synced 8:12".
- **It never contacts Jamf or SolarWinds, or updates devices in Google.** The
  hub does that once the changes arrive.
- **Costs:** a sync to build and test, and one more PC holding student records
  (as it does today), so its disk should be encrypted.

**Who owns what.** Clear ownership prevents most clashes while the two are apart:

| Front office | IT, on the hub |
|---|---|
| Lending and taking back its building's loaners | Assigning devices to students |
| Taking devices in for repair | Completing repairs |
| Marking a device missing | The loaner pool |
| | Google, Jamf and SolarWinds |

IT can still act on the front office's items from the hub. If both sides change
the same device before they sync, **both records are kept and IT is asked**. ATS
never picks a winner by itself.

**While offline** the desk may not know about a student added today, or a repair
IT just finished. Google updates and emails wait for the hub. Someone already
signed in can keep working; how long that lasts is a setting.

**How the Google Sheet sync works:**

- **The Sheet carries changes; it isn't the database.** Each side works from its
  own database and uses the Sheet to pass changes along.
- **One tab per sender.** The hub only adds to its tab and the front office only
  adds to its own, so they never write over each other.
- **One row per action,** with the action's own ID and an encrypted body. A row
  read twice is applied once.
- **Each side remembers the last row it read** and asks only for newer ones,
  about every 30 seconds while ATS is open. Changes waiting to go out are kept in
  the database, so a restart loses nothing.
- **A fresh start is easy.** The hub also posts an encrypted copy of what the
  desk needs. A new or repaired office PC loads that, then the changes since.
- **Tidying:** the hub clears rows both sides have applied, so the Sheet stays
  small. The full history stays in the hub's database.
- **Encrypted as now:** student names and IDs can't be read in the Sheet. The
  passphrase is typed once on each side.

**Compared with today's sync:** today it copies about 20 files both ways and
merges them line by line. This sends finished actions for one building, so there
is less to go wrong. It keeps the same Google sign-in, one Sheet per building and
the passphrase.

**What the independent route gives you:** the hub and front office needn't be on
together, the hub can be a tech's PC, and the front office needs no access to the
hub over the network. Student data on its way between them stays in the
district's Google, as PLANS.md requires.

**What it costs:** changes take up to a minute or so to arrive instead of
appearing at once, and an internet outage delays them until it's back. If the
same loaner could be handled at both places within that minute, it shows up as a
clash for IT. A direct connection could be added later if that's ever too slow.

### C. One database per PC

- Works with no network and needs nothing from district IT.
- **Needs a full sync between every station**, which must be rewritten and stays the most delicate
  part of the system.

### Not an option: a database file on a shared drive

SQLite's own documentation says its main multi-user mode doesn't work over a
network drive. For the same reason, **the live database must never sit in a
Google Drive or OneDrive folder**. Only finished backup copies go there.

### SQLite or a database server?

**Start with SQLite.** It's a full SQL database in one file, with nothing to
administer. A handful of stations and thousands of devices is well within its
range, because only the ATS program on that computer opens the file. The front
office's own copy is SQLite too. Move to PostgreSQL or SQL
Server only if district IT requires it or ATS outgrows one machine.

### The student data rule

PLANS.md says student data stays in the district's Google. The records already
sit on station PCs. If a tech or office PC is the hub, they stay on the same kind
of machine; what's new is that other devices can reach them over the network. On
a server, that server becomes their main home. **Either way it needs a deliberate
yes from whoever owns that rule**, and the wording in PLANS.md changed to match.

## The recommended design

| Piece | Choice | Why |
|---|---|---|
| Language | C# on .NET 10 | Closest to today's code. Supported until 14 November 2028; the next long-term version is a routine upgrade |
| Server | ASP.NET Core, in one `.exe` | Web pages, API and background jobs together |
| Database | SQLite, plain SQL migrations | Easy to read, back up and move |
| Screens | TypeScript and React | Fast scan box, long lists, keyboard shortcuts |
| Live updates | SignalR | The list changes on every screen as it happens |
| Printing | A print helper in the Windows tray | b-PAC, DYMO, Avery, printer status |
| Excel files | A .NET library | Excel no longer needed |
| Tests | xUnit, plus Playwright for screens | Run on GitHub for every change |

```
 src\
   Ats.Core\      the rules: hand-out, check-in, loans, repairs. No screens, no files
   Ats.Data\      the database: migrations, queries, the CSV importer
   Ats.Google\ Ats.Jamf\ Ats.SolarWinds\
   Ats.Hub\       web server, API, sign-in, background jobs
   Ats.Print\     the print helper (Windows only)
   web\           the screens
 tests\
```

Design rules:

1. **Every rule lives once, in `Ats.Core`.** Screens ask; they never decide.
2. **One action is one transaction:** the change, its history row and the
   messages owed to Google, Jamf and SolarWinds save together or not at all.
3. **Outside services are never called during a scan.** They're queued and sent
   in the background, so a slow Google never freezes the desk.
4. **History is add-only**, enforced by the database.
5. **The print helper calls the hub, not the other way round.** Chrome now asks
   permission when a page contacts the user's own PC; this avoids it.
6. **The helper runs as the signed-in user, not as a Windows service.** Printers
   and b-PAC belong to the user's session.

### A scan, start to finish

1. The browser sends the scan, with key timing, to the hub.
2. `Ats.Core` works out what it means and saves it in one transaction.
3. Every open screen updates.
4. The hub sends a print job to that PC's helper, which reports printed or why
   not.
5. The queue tells Google and the others.

**Tagging keeps today's order:** the asset ID is reserved, the label prints, and
only then is the tag saved. A failed print releases the ID. If the helper goes
quiet mid-print, ATS asks whether the label came out instead of guessing.

### Security

- **Sign-in:** Google, limited to the district's domain and an allowed list,
  with roles for IT, tech and front office checked by the hub. Google requires
  HTTPS and a real name for this (not an IP address), except on `localhost`.
- **Every request is checked**, because anything on the network can reach a hub.
  The office PIN is replaced by roles.
- **API secrets** stay encrypted on the hub and never reach a browser.
- **The database file isn't encrypted by SQLite.** Use BitLocker on the hub and
  encrypt backups before they go to Drive.
- **Sign-ins can't be copied over.** Google, Jamf and SolarWinds are each signed
  in again once.


## The database

A starting point covering the core records. It has been tried: the demo records
in `demo\data\` were loaded into it, and the current tags and holders matched a
separate replay of the CSV files. That's 55 history rows, not your real data.

```sql
-- One row per physical device. The serial is the identity; the asset tag can change.
CREATE TABLE building (
  id INTEGER PRIMARY KEY,
  name TEXT NOT NULL UNIQUE COLLATE NOCASE,
  student_ou TEXT, loaner_ou TEXT, jamf_building TEXT, solarwinds_site TEXT
) STRICT;

CREATE TABLE device (
  id INTEGER PRIMARY KEY,
  serial TEXT NOT NULL UNIQUE COLLATE NOCASE,
  type TEXT NOT NULL DEFAULT 'Chromebook',
  building_id INTEGER REFERENCES building(id),
  condition TEXT NOT NULL DEFAULT 'InService'
    CHECK (condition IN ('InService','Broken','InRepair','NotCollected','Decommissioned','Lost','Stolen')),
  condition_note TEXT NOT NULL DEFAULT '',
  is_loaner INTEGER NOT NULL DEFAULT 0 CHECK (is_loaner IN (0,1))
) STRICT;

-- Students and staff. Rows are deactivated, never deleted, so history keeps its names.
CREATE TABLE person (
  id INTEGER PRIMARY KEY,
  kind TEXT NOT NULL CHECK (kind IN ('student','staff')),
  external_id TEXT NOT NULL UNIQUE COLLATE NOCASE,   -- student ID, or staff email
  name TEXT NOT NULL,
  grade TEXT, homeroom TEXT, email TEXT, ou TEXT,
  building_id INTEGER REFERENCES building(id),
  active INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0,1))
) STRICT;

-- The pool of asset IDs, in printing order.
CREATE TABLE asset_id (
  asset_id TEXT PRIMARY KEY COLLATE NOCASE,
  pool_order INTEGER                                  -- NULL: not from the pool
) STRICT;

-- Which tag is on which device, over time. ended_at NULL = current.
CREATE TABLE tag (
  id INTEGER PRIMARY KEY,
  asset_id TEXT NOT NULL REFERENCES asset_id(asset_id),
  device_id INTEGER NOT NULL REFERENCES device(id),
  started_at TEXT NOT NULL, ended_at TEXT, end_reason TEXT
) STRICT;
CREATE UNIQUE INDEX one_device_per_tag ON tag(asset_id)  WHERE ended_at IS NULL;
CREATE UNIQUE INDEX one_tag_per_device ON tag(device_id) WHERE ended_at IS NULL;

-- Who has which device, over time. kind 'loan' = a loaner, beside their own device.
CREATE TABLE checkout (
  id INTEGER PRIMARY KEY,
  device_id INTEGER NOT NULL REFERENCES device(id),
  person_id INTEGER NOT NULL REFERENCES person(id),
  kind TEXT NOT NULL CHECK (kind IN ('assigned','loan')),
  one_per_person INTEGER NOT NULL CHECK (one_per_person IN (0,1)), -- 1 students, 0 staff
  started_at TEXT NOT NULL, due_at TEXT,
  ended_at TEXT, end_reason TEXT
) STRICT;
CREATE UNIQUE INDEX one_holder_per_device ON checkout(device_id) WHERE ended_at IS NULL;
CREATE UNIQUE INDEX one_device_per_student ON checkout(person_id, kind)
  WHERE ended_at IS NULL AND one_per_person = 1;

-- Every action, forever. Written in the same transaction as the change itself.
CREATE TABLE event (
  id TEXT PRIMARY KEY,                                -- UUID made where it happened
  at TEXT NOT NULL,
  station TEXT NOT NULL, operator TEXT NOT NULL,
  action TEXT NOT NULL,
  device_id INTEGER REFERENCES device(id),
  person_id INTEGER REFERENCES person(id),
  note TEXT NOT NULL DEFAULT '',
  data TEXT CHECK (data IS NULL OR json_valid(data)),
  undoes TEXT REFERENCES event(id)
) STRICT;
CREATE INDEX event_device ON event(device_id, at);
CREATE INDEX event_person ON event(person_id, at);
CREATE TRIGGER event_no_update BEFORE UPDATE ON event BEGIN SELECT RAISE(ABORT,'events are add-only'); END;
CREATE TRIGGER event_no_delete BEFORE DELETE ON event BEGIN SELECT RAISE(ABORT,'events are add-only'); END;

-- Work for Google, Jamf, SolarWinds and Gmail, queued in the same transaction.
CREATE TABLE outbox (
  id INTEGER PRIMARY KEY,
  event_id TEXT NOT NULL REFERENCES event(id),
  target TEXT NOT NULL CHECK (target IN ('google','jamf','solarwinds','email')),
  payload TEXT NOT NULL CHECK (json_valid(payload)),
  state TEXT NOT NULL DEFAULT 'waiting' CHECK (state IN ('waiting','sent','failed')),
  tries INTEGER NOT NULL DEFAULT 0, next_try_at TEXT, last_error TEXT,
  UNIQUE (event_id, target)
) STRICT;

-- Every line of every old CSV, exactly as it was.
CREATE TABLE legacy_row (
  file TEXT NOT NULL, line INTEGER NOT NULL, raw TEXT NOT NULL,
  problem TEXT,                                       -- why it could not be applied
  PRIMARY KEY (file, line)
) STRICT;
```

What the database now refuses by itself, whatever the code does: a tag on two
devices, two tags on one device, a device held by two people, a second assigned
device for a student, and any edit to history. A loaner beside a student's own
device is allowed, and staff can hold several devices.

**For the front office sync:** row numbers (`id`) differ between the two
databases, so changes travel by serial, asset ID, student ID and event ID, never
by row number. Checkouts and repairs also get an ID of their own. The outside
service `outbox` is only used on the hub.

### Where each file goes

| Today | Becomes |
|---|---|
| `asset_ids.csv` | `asset_id` |
| `assignments.csv` | `tag`, plus events for reprints and voids |
| `issues.csv`, `return-reasons.csv` | `checkout`, plus events |
| `loans.csv` | `checkout` with kind `loan` |
| `loaner-pool.csv` | `device.is_loaner`, plus events |
| `device-status.csv`, `device-types.csv` | `device`, plus events |
| `missing.csv` | a `missing` table: a missing device stays assigned, so it isn't a condition |
| `device-places.csv`, `device-staging.csv` | `device.building_id`, plus events |
| `students.csv`, `staff.csv` | `person` |
| `schools.csv`, `solarwinds-sites.csv` | `building`, and a `building_ou` table for grade OUs |
| `carts.csv`, `cart-log.csv`, `cart-audits.csv` | `cart`, `cart_slot`, `cart_audit` |
| `repairs.csv` | `repair` (one row each), plus events |
| `maintenance.csv`, `maintenance-tickets.csv` | `maintenance`, with the ticket as a column |
| `audits\`, `collections\`, `recycle\` | a header table and a row table for each |
| `old-list.csv`, `imports.csv`, `import-followups.csv` | `import_batch`, `import_row` |
| `google-devices.csv`, `jamf-devices.csv`, `recent-users.csv`, `signin-history.csv` | cache tables, read again rather than migrated (except sign-in history, which can't be) |
| `google-pending.csv`, `solarwinds-pending.csv` | `outbox` |
| `google-changes.csv`, `jamf-changes.csv`, `solarwinds-changes.csv`, `email-log.csv` | one `sync_log` table |
| `no-device.csv`, `google-exceptions.csv`, `records-reviewed.txt` | small tables of their own |
| `config.json`, `email-settings.csv` | a `setting` table; printer and label choices stay with each PC |
| `sheet-*` files, `office-devices.csv` | `sync_out`, `sync_state` and `sync_conflict` tables. The Sheet starts fresh; old Sheet rows aren't carried over |

### Moving the records across

The importer only reads the CSV files. It never changes them, and it can be run
again from scratch as often as needed.

1. Work from a copy taken by **Back up now**, from the station with the fullest
   records, after a last Sheet sync.
2. Store **every line of every file untouched** in `legacy_row`.
3. Replay the logs in the order they apply, not only by time: merged Sheet rows
   and PC clocks can be out of order.
4. A row that breaks a rule is **listed, never dropped or guessed at**.
5. Compare with ATS and print a report. **It must match before anyone relies
   on it:**
   - every current tag, serial by serial;
   - every current holder, loan and open repair;
   - each device's condition, cart slot and building;
   - row counts per file, and history for a sample of devices.

Expect some problem rows. The record check and the CND clean-up in PLANS.md
already show a few. Settle those in ATS first, where the tools exist.

### Backups

- SQLite's own backup command makes a safe copy while ATS is running. Copying
  the live file by hand doesn't.
- Keep today's schedule: every 10 minutes when something changed, daily copies
  for 90 days, one place off the machine.
- **Test a restore** before go-live, and once a term.
- A nightly CSV export of every table keeps the records readable without ATS.

## The phases

Each phase ends in something you can check, and you can stop after any of them.
ATS stays the live system until phase 6.

### Phase 0: Decide and prove the risky parts

- Settle the [decisions](#decisions-needed).
- **Print test:** a tiny C# program prints one real label on the PT-E550W from
  `SVSU-24mm.lbx`, and reads the barcode positions back for the fit check.
- **Install test:** run that unsigned `.exe` on a managed tech PC and a front
  office PC.
- **Done when** a real label scans and the program is allowed to run.
  **If either fails, stop and rethink** before anything bigger is written.

### Phase 1: Database and importer

- The full schema, the importer and the comparison report.
- **Done when** your real records import and every comparison matches.
- **Useful by itself:** you can query the records and find mismatches.

### Phase 2: The rules

- Move hand-out, check-in, swap, undo, tagging, loans, repairs, conditions, the
  duplicate guard and the record check into `Ats.Core`.
- Turn today's test suites into the checklist; each check becomes a test.
- **Done when** every rule in those suites passes on made-up data.

### Phase 3: The main screen and printing

- Sign-in, scan box, banners, the device list, Hand out, Check in, Tag, bulk
  modes, the print helper, label setup and previews.
- **Done when** a tech can run a practice hand-out day on a copy of the records.

### Phase 4: Google, Jamf, SolarWinds and email

- Look-ups first, then writes, each behind its own switch.
- **Only one system may write to the outside services.** Until go-live that's
  ATS; the new one only logs what it *would* send, to compare.
- **Done when** a week of "would send" matches what ATS sent.

### Phase 5: Everything else

- Front office mode with its own database and the Google Sheet sync, tested by
  cutting the internet in the middle of a loan, a return and a repair.
- Loaners, repairs, missing, carts, audits, collection day,
  recycling, batch actions, reports, imports, buildings.
- Go through every menu item in ATS: **keep, change or drop**. Dropping unused
  ones is the cheapest work in the project.
- **Done when** every kept item has been used on real-shaped data.

### Phase 6: Trial and go-live

1. **Shadow:** the new system re-imports ATS's records nightly. Staff try it;
   nothing they do counts.
2. **Pick a quiet week.** Not the start of the year, a collection, or a swap.
3. **Switch every station that shares records on the same day.** Two live
   systems on one set of records would disagree within the hour.
4. ATS stays installed, read-only.
5. **The way back:** a tested export writes the new records in ATS's CSV format.
   Rehearse it before go-live. Without it there's no real way back.
6. After a month without needing it, retire ATS and archive its `data\`.

### Size of each phase

| Phase | Size | Mostly limited by |
|---|---|---|
| 0 Prove it | Small | Your printer and PC policies |
| 1 Database, importer | Medium | Problem rows in the real records |
| 2 Rules | Large | Getting every exception right |
| 3 Main screen, printing | Large | Testing with a scanner and printer |
| 4 Integrations | Medium | A week of comparison |
| 5 Everything else | **Largest** | How much you choose to keep |
| 6 Trial, go-live | Small to build | Calendar: a quiet week, then a month |

## Risks

| Risk | What to do |
|---|---|
| b-PAC misbehaves from the new program | Phase 0, before anything else |
| The `.exe` is blocked on district PCs | Phase 0. Ask IT about code signing or an allow rule |
| Rules lost in the rewrite | The 70 test suites and README.md are the specification |
| A rewrite that never finishes | Phases that stand alone; new features in ATS limited to fixes once phase 2 starts |
| Hub or network down | The front office keeps working on its own copy. For everyone else: an always-on computer, a tested restore, a paper fallback |
| The front office and hub disagree | Clear ownership, both records kept, clashes shown to IT |
| One person knows the system | Ordinary tools, tests on every change, DEV.md kept current |
| Student data on a networked server | HTTPS, sign-in, roles, encrypted backups, a deliberate decision |
| Staff dislike the change | Same words, colours, shortcuts and command barcodes |

## Effect on PLANS.md

| Item | Suggestion |
|---|---|
| **One building per station** | **Wait for Decision 1.** With a hub it becomes a `building_id` column and a filter. The folders, moving records between folders and switching would all be thrown away. One Sheet per building stays, for the front office sync. If the front office can't wait, do only the "show this building" filters in ATS |
| Performance review | Fix what hurts daily. Start-up replay and freezes go away with the move |
| CND clean-up | Do it now, in ATS |
| Preferred-name labels, Pico | Do them now; both are small |
| Temp loaner | Decide the rules now, build it once |
| Automatic setup for a new building | Becomes adding a row |

## Feature ideas the rewrite opens up

**Ideas only.** A blank Decision means undecided, not approved. Except for 2,
nothing here gets built until the new version does what today's ATS does.

**One user per station at a time** is a rule, not only a no to idea 1. Opening
ATS on a station that's in use says who has it. The tech station and the front
office are separate stations, so each can have its own user at the same time.

| # | Idea | What it gives you | Watch out for | Decision |
|---|---|---|---|---|
| 1 | Several people scanning at once | A hand-out day on several devices, one live list | Affects the core design, so decide before phase 2 | **No** (2026-12-21): one user per station at a time |
| 2 | Full device timeline | Tags, students, repairs, loans and Google changes on one page | Affects the database, so decide before phase 1 | |
| 3 | Camera scanning on a phone or tablet | Audits and look-ups without a scanner | Slower than a scanner; needs HTTPS | |
| 4 | Photos on repairs | A record of the damage at intake | Storage and backup size; no students in photos | |
| 5 | Better undo | More actions reversed cleanly | Google and Jamf need a second update to reverse | |
| 6 | Repair trends | Which models break most, repair times, loaner times | Only as good as the reasons recorded | |
| 7 | Replacement planning | Devices needed next year, by age and end of updates | | **No** (2026-12-21) |
| 8 | Repeat damage across years | Students who need a different approach | Sensitive; limit who sees it | |
| 9 | Scheduled reports by email | Overdue loaners every Monday, for example | Student names in email | |
| 10 | Alerts | A stolen device coming back online, for example | Depends on how often Google is checked | |
| 11 | Ready-for-pickup display | Shows finished repairs at the desk | Ticket numbers only, never names | |
| 12 | Student or parent self-service | Report a broken device, check a due date | Privacy approval; an always-on hub reachable by them | **No** (2026-12-21) |
| 13 | Teacher view | Who in a homeroom has no working device | Privacy approval; an always-on hub | |
| 14 | Parts and costs | Screens, keyboards, chargers, repair fees | Fees may belong in another district system | **No** (2026-12-21) |
| 15 | Student system (SIS) link | New students and transfers arrive automatically | Depends on the SIS and district approval | |

## Decisions needed

1. **Where does the database live (A, B or C)?** Recommended: B. The
   independent front office and its Google Sheet sync are **decided**.
2. **If a hub, which machine, and who looks after it?** A small
   always-on computer is enough. District IT is probably needed for its network
   name and certificate.
   Also: do other devices, such as a Chromebook at a cart, open the hub at all?
   If not, it needs no network name or certificate.
3. **May the main copy of student records live on a district server?**
4. **C#, or Python** because of who will maintain it? Recommended: C#.
5. **Pause the building work in ATS** until 1 is settled? Recommended: yes.
6. **Can new programs be installed** on the tech and front office PCs?
7. **Which [feature ideas](#feature-ideas-the-rewrite-opens-up) are a yes, later or
   no?** 1, 7, 12 and 14 are a no. Idea 2 needs an answer first.

Phase 0's print and install tests don't depend on any of these.

## What was checked, and what wasn't

**Checked:** the code counts above; the schema and its rules, on the demo
records; that a .NET 10 web program with SQLite builds and runs, and also
builds into a Windows `.exe` of about 100 MB; that the same program builds for
Mac and for Linux on Intel and ARM, and runs on Intel Linux.

**Not checked:** the Windows, Mac and ARM builds actually running; anything on a
Chromebook; printing from C#; the front office sync; your real records; district
PC and network rules; Snipe-IT beyond a quick search.

## Sources

- Brother: [b-PAC operating environment](https://support.brother.com/g/s/es/dev/en/bpac/environment/index.html),
  [b-PAC on the web](https://support.brother.com/g/s/es/dev/en/bpac/use/web/index.html),
  [browser extension](https://chromewebstore.google.com/detail/brother-b-pac-extension/ilpghlfadkjifilabejhhijpfphfcfhb),
  [raster command references](https://support.brother.com/g/s/es/dev/en/command/reference/index.html)
- Microsoft: [.NET support policy](https://dotnet.microsoft.com/platform/support/policy/dotnet-core)
- SQLite: [WAL mode](https://www.sqlite.org/wal.html),
  [SQLite over a network](https://sqlite.org/useovernet.html)
- Chrome: [local network access prompt](https://developer.chrome.com/blog/local-network-access)
- Google: [sign-in for web server apps](https://developers.google.com/identity/protocols/oauth2/web-server)
