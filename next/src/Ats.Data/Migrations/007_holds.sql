-- Held: ATS's own status, never sent to Google or SolarWinds (PLANS.md, one scan desk). A device from another school
-- is held until its school is put right in SolarWinds and ATS sees it; it can't be handed out or lent meanwhile.
ALTER TABLE device ADD COLUMN hold_note TEXT;
CREATE INDEX device_held ON device(id) WHERE hold_note IS NOT NULL;

-- A barcode scanned at the desk that ATS doesn't know: kept on hold until it is checked in SolarWinds and ATS knows it.
CREATE TABLE held_barcode (
  id INTEGER PRIMARY KEY,
  barcode TEXT NOT NULL UNIQUE COLLATE NOCASE,
  held_at TEXT NOT NULL,
  held_by TEXT NOT NULL DEFAULT '',
  station TEXT NOT NULL DEFAULT ''
) STRICT;
