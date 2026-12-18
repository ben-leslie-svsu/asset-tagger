# ATS plans

Ideas and plans that have **not been built yet**. When something here is
built, move it out of this file and into README.md and Help.html.

Last updated: 2026-12-18.

## Next build: one building per station

**Why:** speed (most of all on the front office PC), and fewer mistakes from
techs seeing and picking devices that aren't in their building.

### Picking the building
- [ ] Every time ATS opens, it asks for the building (school), with the last
      one already picked, so a tech at one building just presses Enter.
- [ ] Techs who cover several buildings pick a different one when they open ATS.
- [ ] The front office is locked to its building (set once by IT).
- [ ] If no building is picked, ATS pulls no lists. It never falls back to the
      whole district.

### One Sheet and one records folder per building
- [ ] schools.csv gets each building's Sheet ID (entered once in Setup).
- [ ] Each building's records go in their own folder (`data\AMHS\`,
      `data\Fisher\`): loans, repairs, hand-outs, missing devices, and the
      saved Google and Jamf copies.
- [ ] Shared by the whole station: settings, Google sign-in, printer, templates.
- [ ] Switching buildings sends any changes still waiting to the old Sheet,
      then switches to the new building's folder and Sheet and pulls the
      latest from it.
- [ ] First start after the update: the current `data\` records move into
      `data\AMHS\` (they are all AMHS). Nothing is deleted.
- [ ] **Move to building:** move selected records (for example the newly
      tagged assets for Fisher that aren't enrolled in Workspace yet) into
      another building's folder.

### Pull only the selected building
- [ ] Sync students from Google: only the building's student OUs.
      (Today it reads every school in schools.csv.)
- [ ] Refresh from Google (the Chromebook list, also the daily automatic
      refresh): only the building's OUs; cart OUs outside it are skipped.
- [ ] Loaner pool: only loaner OUs under the building.
- [ ] Jamf device copy: only the building's Jamf building (each building in
      schools.csv gets its Jamf building, chosen once). Today it reads
      every iPad and Mac.
- [ ] Shared Sheet: the front office gets only its building's students.
- [ ] Finding a student's recent Chromebooks: limit the search to the
      building's OUs.
- [ ] Staff list: only the building's staff OUs (matched by name, "close
      enough", confirmed by IT once per building).

### What the building limits
- [ ] **Students:** looked up and handed devices only in the selected building.
      No student lookups across buildings. A student not in the building's
      list is refused (SIS and Google moves happen before a transfer
      student asks for a device).
- [ ] **Staff outside the building:** "Find staff" looks up one person at
      a time by name or email in the Google directory (staff accounts only).
- [ ] **A device in hand from another building:** a status message flashes
      ("Assigned to Fisher"), with **Keep in Fisher** (view only) or
      **Move to AMHS** (moves its OU or Jamf building; then it can be edited).
- [ ] **Limited to the building:** check out, check in, loaning, and editing
      (disable, deprovision, attributes).
- [ ] **Not limited:** looking up a scanned device, and audits. An audit records
      every device scanned and marks ones from another building, with the
      option to move them in.

### Office OU matching (built on top of the building setting)
- [ ] When IT sets up a front office PC, ATS reads the office user's Google
      OU (staff OU "AMHS" -> AMHS) and fills in the building and the office
      OUs. IT confirms before it is saved. The office account is a standard
      user, so IT's station reads it.

## Loaners: front office and loaner OUs
- [ ] **One-time loaner override (front office):** in the Loaners window, after
      scanning a student, a device that isn't in the pool can be lent once with
      a typed reason. Only a spare of the office's school, in service, not in a
      cart. The pool doesn't change; the loan is marked one-time and IT sees it.
      *Code started in the test copy (wt8), not tested or committed yet.*
- [ ] The front office never adds or removes loaners: hide "Make it a loaner"
      in a device's Status... choices in Office mode too (written in wt8 with
      the override, not tested). The Loaners window already hides the pool row.
- [ ] **Review next week:** what counts as a loaner. Today it's the LoanerOu
      setting plus any OU with "loaner" in its name, which can pick up another
      school's loaner OUs. Plan: IT puts each school's loaners in one specific
      OU, set per school (fits the building work above).
- [ ] Blank-header fix for Sheet sync: built and tested in wt8, waiting to be
      applied. Then run the front office copy script (that copy is out of date).

## Front office revision (notes from testing, 2026-12-18)
- [ ] **Loaner on loan shows "Available" in the main list.** A loaner that is
      out (even overdue) must not show Available. Check whether the main
      list's Status ignores loans, or whether "Google updated: Waiting since
      Dec 17" is causing the mismatch. (Seen with 4154.)
- [ ] **Lend from the main scan box, no Loaners button.** Scan the loaner, then
      scan or type the student. After the loaner is linked, prompt for the
      student's own device: scanned = it goes In repair; not scanned = assume
      missing/misplaced. Either way it sets the device's status in ATS only,
      which starts the email and notification timing.
- [ ] **Repairs tab must list every device in repair.** 3391 is "already
      marked in repair" but isn't in the list. Explore one internal "In
      repair" state in ATS and how it links to the front office, the repairs
      log, and the maintenance/touches log.
- [ ] **Main list (loaner view) shows loaners only.** Student devices in repair
      (e.g. 3391 "In repair: Cracked screen") belong only in the Repairs view,
      not in the front office's main list.
- [ ] **Repairs view: every device taken in for repair,** whether the front
      office or IT techs took it in.
- [ ] **Missing list for the front office:** a list of devices marked
      missing/misplaced (the ATS-only status), not lost/stolen (those change
      Workspace and SolarWinds).
- [ ] **Hide more menu items in Office mode.** Go through every menu and hide
      what the front office doesn't need.

## Tech station loaner view
- [ ] A loaner view on the tech station, like the front office's Loaners
      window: every loaner in the building's pool, its status, who has it and
      since when, and what's overdue. Details still to decide (where it sits
      in the tech view, and what techs can do from it).

## Enrollment stick (Pico)
- [ ] After the Wi-Fi step (the SSID entry and whatever that window needs),
      once the Chromebook is connected: wait 10 seconds, then press Tab and
      Enter. Change the stick's script (`enroll-stick\`) and its tests.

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
  loaner is due then.
- Missing devices stay assigned and enabled; lost devices are disabled.
  Missing-device emails go only to the last signed-in user when that isn't
  the assigned student, with a copy to the front office.
