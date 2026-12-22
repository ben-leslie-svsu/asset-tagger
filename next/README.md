# The new ATS

The C# and database version, built beside the current station (see
`../ROADMAP.md`). **The station in the parent folder is still the real one.**
Nothing here changes its files, and nothing here talks to Google, Jamf or
SolarWinds.

Built so far: **the database and importer (step 1), the rules and the main screen
without label printing (steps 2 and 3), and carts, reports, list imports and
backups from step 5.**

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

Import with the `ats-import.exe` that came with it, because older ones didn't
bring the scan settings across. Close ATS before importing. An import replaces the
database, so practice work is thrown away.

Only this PC can open it, in one window at a time. What works:

| Where | What |
|---|---|
| **Hand out, Check in, Tag** | Swaps, bulk swap, bulk return, exceptions, the duplicate lock, "Working on" one type, devices waiting on an old list, undo |
| **Devices** | Broken, lost, stolen, missing, reassign or untag, type and school, maintenance, tickets, history |
| **Repairs, Loaners** | Send for repair with or without a loaner, ready, back or beyond repair. Loans with a due date, and what's overdue |
| **People** | Who has what, who needs a device, who left with one. Add staff. Student IDs as barcodes, a homeroom to a page |
| **Carts** | Add, fill by scanning, count, print the cart's label and slot numbers |
| **Reports** | 13 of them, by date or grade where it fits. Any list or report prints, or saves as a CSV |
| **Records** | Bring in students, staff or asset IDs (CSV, text or `.xlsx`), or make a run of asset IDs. Backups, and putting one back |

A list import says what it would do before it does it, and makes a backup first.
It can't be undone with Undo: put that backup back instead.

Backups go in `backups` beside the database: when ATS starts and stops, and every
10 minutes if something changed. It keeps the newest 30, and the last of each day
for 90 days. They hold student data.

**On purpose, not the same as the station:**

- **No labels.** Tagging puts a device on the "Needs a label" list instead.
- **Undo puts back exactly what was there,** or says why it can't. It won't undo
  something that has changed since, or that was done in the old ATS.
- **The next free device** is never a loaner, a cart device or a missing one.
- **"Available" always means a tagged device that's ready.** An unused ID is
  "Not tagged".
- **A tagged-again device keeps its condition.** If it was broken, it says so.
- **Untagging or decommissioning takes a device out of its cart.**
- **A loaner can't go in a cart.** Take it out of the loaners first.
- **A count of a cart** can be left for something else and gone back to.
- **One student list import replaces the list,** as before, but warns when more
  than half of the students would come off it.
- **Old Excel files (`.xls`)** have to be saved as `.xlsx` or CSV first.

**Not in yet:**

- Label printing, and sign-in (it uses the computer's user name).
- Audits of a pile of devices, collection days and recycling.
- Importing an old list, and adding a device that already has a tag.
- A settings screen, command barcodes, and backups to a second place.
- The "check the records" report, and a student's own printed history.
- School and OU checks, and everything that talks to Google, Jamf, SolarWinds or
  email.

## Work on it

Needs the .NET 10 SDK, and Node 22 for the screen (the build runs it).

```
dotnet test tests/Ats.Data.Tests
dotnet test tests/Ats.Core.Tests
dotnet run --project src/Ats.Hub -- --demo
node --test tests/screen/*.test.cjs
```

To make the programs, once for `src/Ats.Import` and once for `src/Ats.Hub`. For
another system, put `linux-x64`, `linux-arm64`, `osx-arm64` or `osx-x64` in place
of `win-x64`:

```
dotnet publish src/Ats.Hub -c Release -r win-x64 --self-contained -p:PublishSingleFile=true -p:EnableCompressionInSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -o publish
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
| `src/Ats.Hub/` | The program you run: serves the screen to this PC only |
| `web/src/` | The screen. It shows and asks, and never decides |
| `tests/screen/` | The screen in a real browser. Needs Playwright |
| `tests/station-view/` | Runs the station's own loading code from `lib\station` |

How it's checked: `MessyRecords.cs` makes up records with the damage real logs
get. `StationView` must agree with the station's own PowerShell on them, and the
database must agree with `StationView`. The PowerShell half is skipped where
there is no PowerShell (`ATS_PWSH` names one that isn't on the path).
