# The new ATS

The C# and database version, built beside the current station (see
`../ROADMAP.md`). **The station in the parent folder is still the real one.**
Nothing here changes its files, and nothing here talks to Google, Jamf or
SolarWinds.

Built so far: **step 1, the database and the importer.**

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

## Work on it

Needs the .NET 10 SDK.

```
dotnet test tests/Ats.Data.Tests
dotnet publish src/Ats.Import -c Release -r win-x64 --self-contained -p:PublishSingleFile=true -p:EnableCompressionInSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -o publish
```

| Where | What |
|---|---|
| `src/Ats.Data/Migrations/` | The tables. A change is a new numbered file, never an edit to an old one once it has been used for real |
| `src/Ats.Data/Import/LegacyFiles.cs` | Every station file, its columns and kinds of row. **A new one in the station goes here** |
| `src/Ats.Data/Import/Importer.cs` | Records to database |
| `src/Ats.Data/Import/StationView.cs` | What the station would show, for the comparison |
| `src/Ats.Import/` | The program you run |
| `tests/station-view/` | Runs the station's own loading code from `lib\station` |

How it's checked: `MessyRecords.cs` makes up records with the damage real logs
get. `StationView` must agree with the station's own PowerShell on them, and the
database must agree with `StationView`. The PowerShell half is skipped where
there is no PowerShell (`ATS_PWSH` names one that isn't on the path).
