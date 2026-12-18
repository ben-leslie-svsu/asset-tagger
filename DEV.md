# Developing ATS

How the ATS folders relate to each other and to GitHub, and how a change gets
from an idea to the stations. For what's in each folder, see README.md,
"Folder layout". For what's planned next, see PLANS.md.

## The places ATS lives

| Place | What it is |
|---|---|
| GitHub: `ben-leslie-svsu/asset-tagger`, branch `main` | The shared history of the code. Never holds student data. |
| `Documents\asset-tagger` | **The live tech station.** A git clone of the GitHub repo, on `main`. This is the copy techs run. |
| A test copy (a git *worktree*, e.g. `...\scratchpad\wt8`) | A second working folder on its own branch (e.g. `feat/restyle`), sharing the live clone's git history. Changes are built and tested here first. It has no `data\` of its own. |
| `Documents\front office ATS` (test front office) | A plain copy of the program files, set to Office mode, with its own `data\`. Not a git clone. |
| Front office PCs | Copies of the program files. They get new versions through signed Drive updates (below), not GitHub. |

## How a change moves

```
 test copy (branch)  --apply-->  live station (main)  --push-->  GitHub (main)
        |                               |
   tests run here              Help > Publish update...
                                        |
                                        v
                             Drive updates folder  -->  front office PCs
```

1. **Build in the test copy.** Edit on the branch in the worktree.
2. **Test there.** `tests\Run-Tests.ps1` runs every suite against a
   temporary copy of the station in `%TEMP%`. A worktree has no `data\`, so
   point it at the live records (they are copied, never changed):

   ```
   powershell -NoProfile -ExecutionPolicy Bypass -File tests\Run-Tests.ps1 -DataFrom C:\Users\<you>\Documents\asset-tagger\data
   ```

   `-Only Email,Loaners` runs just some suites while working; run them all
   once before applying. Use the 32-bit PowerShell
   (`C:\Windows\SysWOW64\WindowsPowerShell\v1.0\powershell.exe`), like the
   station.
3. **Commit** on the branch in the test copy.
4. **Apply** = merge the branch into the live station's `main`:

   ```
   cd C:\Users\<you>\Documents\asset-tagger
   git merge --no-ff feat/restyle
   ```

   Restart ATS to load it. The live station is changed only by merges, never
   by editing it directly.
5. **Push** `main` to GitHub when you want the history saved there:
   `git push origin main`. Pushing is separate from applying, so the live
   station can be ahead of GitHub for a while.
6. **Front office:** either
   - run the robocopy copy script (program files only; `data\` untouched),
     then restart that copy, or
   - publish a signed update (Help > Publish update... on the tech station),
     which front office stations pick up on their own (README.md, "Updates
     from a Drive folder").

## What never goes to GitHub

`.gitignore` keeps these out of git:

- `data\` (every record, the roster, Google sign-in, the OAuth client file),
  `data-full\` and `archive\`.
- `enroll-stick\private\` and `*.private.txt`.
- Build and run leftovers: `.preview-cache\`, `lib\.native\`, `previous\`,
  `version.json`, `*.lock`, `*.tmp`, `*.bak`.
- Test output: `tests\regression\student-test\`, `tests\**\*.png`.

The only records in git are the made-up ones in `demo\data\`.

`config.json` **is** in git, holding the default settings. Each station's own
edits to it stay local: don't commit them, and updates never overwrite it.

Before a push, check that nothing from `data\`, `archive\` or any secret is
in it:

```
git diff --name-only origin/main...main
```

## Rules for changes

- Test in a test copy first; never edit the live station directly.
- Update Help.html and README.md with every change people will see.
- Whatever iPads get from Jamf, Macs get too.
- Tests use made-up values (`example.test` emails, `DEMO`/`ZZT` IDs). A kept
  test copy (`-Keep`) holds real student data: delete it when done.
- Student data stays in the district's Google (Workspace and the building
  Sheets). Never put it on GitHub or in outside services.
