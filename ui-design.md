# New version: UI design review

Reviewed 2026-12-22 on the made-up demo records, in a 1366 × 768 window (a typical
station laptop) and a 1024 × 680 window. This is for the new version (ATS-Next) only.

## Built (2026-12-22)

- [x] 1. The idle banner is one slim line; "All schools" shares the Next ID row; a
      slimmer practice strip.
- [x] 2. Session settings behind **Options**, with a chip for each one that's on. A scan
      closes Options.
- [x] 3. Manage's look-up is one compact line; tabs in three groups, folded into More
      below 1280 px.
- [x] 4. The narrow-window bug: School and Tagged are left out of the column list, not
      hidden with CSS. The cause was the list's spacer rows, which still counted them.
- [x] 5. The header's At and Working on labels stay, above the choice, in a narrow window.
- [x] 6. The Next row keeps its tint without bold; "Next" is a chip in the mode's colour;
      a darker yellow dot.
- [x] 7. On a 1600 px or wider screen, a device or person window sits at the right. The
      bottom bar order and danger area wait for GUI tweak list items 2 and 3.
- [x] 8. The type scale: 13, 15, 18, 24, 30 (printed labels keep their own sizes).
- [x] 9. Placeholder contrast, a draining bar on the hold card, a quiet Undo when there
      is nothing to undo, and a focus ring in the mode's colour. Empty lists already say
      what fills them, so they're unchanged.

The notes below are the review as written.

## What to keep

The new version already has a clear identity. It doesn't need a restyle, only less
competition for attention.

- **The scan bar wears the mode's colour.** Check out is cobalt, Check in is violet and
  Manage is slate. A tech across the room can tell what a scan will do. This is the
  app's signature: protect it, and don't let other colour fields compete with it.
- **The bar turns amber with "Not ready: click the box to scan"** when the box loses
  focus. Few apps warn you before a scan is lost; this one does.
- **The striped PRACTICE strip.** It can't be mistaken for the real thing.
- **The banner turns green, amber or red with white text** for results. Readable at
  arm's length.
- **Monospace for asset IDs and serials.** Techs compare these character by
  character (0/O, 1/I), so the fixed-width face is doing real work.
- **Plain, specific copy.** For example, "Nothing was done." and "Scan the student's
  card first, then the device." Keep writing this way.

## 1. Give the list back its height (biggest win)

At 1366 × 768, Check out spends about 360 px, nearly half the screen, before the first
row of the list:

| Strip | Height | What it holds |
|---|---|---|
| Practice strip | 32 | Only in practice |
| Header | 54 | Modes, school, type, undo, user |
| Scan bar | 100 | Prompt, box, Filter, hold card, switches, Batch / PO |
| Banner | 105 | Mode name and an instruction, when idle |
| School strip | 28 | "All schools" alone on a line |
| Tools row | 40 | "Next ID …, only 5 left" alone on a line |

So only about 10 devices show. Suggestions:

- **Collapse the idle banner.** When nothing has happened, "HAND OUT / Scan a student's
  card, then the asset tag…" repeats the scan bar's own prompt. Show the full-height
  banner only for news (a result, a warning, an error). When idle, drop it to a single
  quiet line, or hide it.
- **One row for the list's own tools.** Put "All schools", the Next ID note and (in
  Manage) the Find box and Filter on the same line. Today each takes a row of its own.
- **Make the practice strip slimmer** (24 px). The stripes carry it, not the height.

Rough target for the same window:

```
┌ PRACTICE ─────────────────────────────────────────────────────────── 24 ┐
│ [Check out F2] [Check in F3] [Manage F4]   At North High ▾  …  Undo  me │ 54
│▓ Scan the student card, then the device ▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓│
│▓ [ scan box ................... ] [Filter: All 19 ▾]  (hold card)  ⚙ ▓▓▓▓│ 92
│ (banner: only when there is news, full width, coloured)                 │ 0–96
│ ☐ All schools                                  Next ID DEMO1026, 5 left │ 34
│ Asset ID   Serial   Status   Issued to   Type   School   Tagged         │
│ … 14 rows instead of 10 …                                               │
```

## 2. Session switches belong out of the scan path

Bulk swap, Loans due today, Bulk return and Batch / PO sit in the scan bar beside the
box. They are settings for a stretch of work, not part of a scan. Yet when one is on, it
changes what every scan does, and today an "on" switch looks almost the same as an
"off" one.

- Move them behind one **Options** button at the end of the scan bar.
- When any is **on**, show it as a solid chip in the bar ("Bulk swap on ✕") and in the
  idle line, so nobody scans a pile of devices without noticing it.
- Batch / PO: when it has a value, show it as a chip too ("PO-7 ✕").

## 3. Manage: a calmer frame for the pages that aren't about scanning

Under Manage, the full scan bar and the "LOOK UP" banner sit above every tab, including
Settings, Records and Reports, where nobody is scanning. Settings starts at y ≈ 340.

- **Make the look-up box compact under Manage:** one 40 px line with the box at its
  left, in the slate colour. Show no idle banner. Results still open the device or
  person window as now.
- **Group the 12 tabs by how often they're used.** The divider after Loaners is a
  start. Suggested groups:

  ```
  Devices  People  Carts  Repairs  Loaners │ New asset setup  Audit  Collection day  Recycle  Batch │ Reports  Records  Settings
  ```

  Keep the everyday group left, the occasional jobs in the middle and the admin
  group right-aligned. Below about 1280 px, fold the middle and right groups into
  **More ▾**, so the row never wraps.

## 4. Narrow windows: the list stops short (bug)

At 1024 px wide, the device list fills only about 740 px. The School and Tagged
columns are hidden by the `@media (max-width: 1240px)` rule, but the table doesn't
widen to fill their space. The right side of the list is empty while "Issued to" is
cut short ("Mateo Alvarez (…"). The cause isn't pinned down yet. Two places to look:

- The table is `table-layout: fixed`.
- The spacer rows in Table.tsx use `colSpan={columns.length}`, which still counts the
  hidden columns.

Better still, leave those columns out of the column list at that width, rather than
hiding them with CSS. While there,
also check the device and person windows at 1024 × 680, and that the Filter menu
doesn't run off the bottom of the window.

## 5. Label the header choices

Below 1500 px, the header's **At** and **Working on** labels are set to `font-size: 0`,
so the header shows only two bare drop-downs: "North High" and "Chromebook". Both
change what scans do, so they should say what they are.

- Keep a short label inside the control: "At North High ▾" and "Chromebook only ▾".
- Or show a small grey label above each value, as the Batch / PO field already does.

## 6. The list rows

- **The open or selected row is shown in bold.** The row gets bolder, so its text
  shifts and it looks like a different kind of row. Use the light tint with a 3 px
  mode-coloured bar at the left edge instead, which the list already uses for the
  device just scanned.
- **"Next"** (the next free device in Check out) is 12 px blue text after the status,
  easy to miss. Make it a small filled chip in the mode colour, the one place a chip
  appears in the list.
- **The Available dot** (#e6ac00 on white) is the faintest mark in the list. Darken it
  to about #c99400, or give the dot a 1 px darker outline.
- **Status words already go with the dots,** so colour is never the only signal. Keep
  it that way in every new list.

## 7. The device window

- It floats over the middle of the list and hides the row it came from. On wide
  screens (1600 px and up), consider docking it on the right so the list stays in
  view. Keep the centred window below that width.
- Its bottom bar is already on the tweak list (all actions shown, and a danger area).
  When building it, set the order as: main action in the mode colour, everyday
  actions as outlined buttons, then the danger area last, after a gap.
- **"History (3)"** and the "Last: …" line work well. The same pattern (count on the
  button, last event beside it) would suit Repairs and Loans in the person window.

## 8. Type scale

The type is sound (Segoe UI for text, Cascadia Mono for IDs), but the sizes have grown
one by one: 12, 13, 14, 15, 16, 17, 18, 24, 26 px. Settle on five steps and use only
these:

| Role | Size and weight |
|---|---|
| Small notes, hints, column headers | 13 px regular |
| Body, table cells, buttons | 15 px regular (600 for emphasis) |
| Window and section titles | 18 px semibold |
| Banner detail, scan box text | 22–24 px |
| Banner title | 30 px bold |

Use tabular figures (`font-variant-numeric: tabular-nums`) wherever counts and times
line up: the Filter counts, "19 listed" and the hold timer.

**The banner title in capitals** ("HAND OUT", "SCAN THE STUDENT FIRST") matches the
current ATS, and techs read it at a glance. Keep capitals for result banners only (the
coloured ones). The quiet idle line from item 1 should be sentence case.

## 9. Small fixes

- **Placeholder contrast.** The scan box's "Scan, or type to find in the list" is
  #8a96a3 on white (about 3 : 1). Use #6b7682 (about 4.6 : 1).
- **The hold card's timer.** "2:00" counts down as text. A thin bar draining along
  the card's bottom edge would show time running out without reading. It turns
  amber in the last 15 s, as the text already does.
- **Disabled "Undo last"** takes a full button's space in the header all day. When
  there's nothing to undo, show it as plain grey text, and as a button only when it
  can act.
- **Empty states.** "Nothing matches "zzzz" in All devices. Clear the search" is good.
  Give the other lists the same treatment: say what would fill them and offer the
  action (for example, Repairs with none open: "No repairs open. A device sent for
  repair shows here.").
- **Focus rings.** The scan box has a clear one. Check that tabs, Filter menu items and
  window buttons show the same 2–3 px ring when reached by keyboard. Some use the
  browser default, which is faint on grey.

## Suggested order

1. Item 4, the narrow-window bug (small, and it's a bug).
2. Item 1, the idle banner collapse and one tools row (most visible gain).
3. Item 5, header labels, and item 9, the small fixes.
4. Item 2, session switches behind Options with "on" chips.
5. Item 3, the compact Manage frame and grouped tabs.
6. Items 6–8 while building the device window and danger area from the tweak list.
