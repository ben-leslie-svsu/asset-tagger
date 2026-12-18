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
