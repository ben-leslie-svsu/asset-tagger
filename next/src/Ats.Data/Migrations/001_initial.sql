-- The first version of the ATS database.
-- Times are UTC text ('2026-12-21T15:04:05Z'). STRICT: a column only takes its own type.

-- ---------------------------------------------------------------- places and people

CREATE TABLE building (
  id INTEGER PRIMARY KEY,
  name TEXT NOT NULL UNIQUE COLLATE NOCASE,
  listed INTEGER NOT NULL DEFAULT 1 CHECK (listed IN (0,1)),  -- 0: only named in old records, not in schools.csv
  student_ou TEXT, loaner_ou TEXT, jamf_building TEXT, solarwinds_site TEXT
) STRICT;

CREATE TABLE building_ou (                                    -- a grade with an OU of its own
  building_id INTEGER NOT NULL REFERENCES building(id),
  grade TEXT NOT NULL COLLATE NOCASE,
  ou TEXT NOT NULL,
  PRIMARY KEY (building_id, grade)
) STRICT;

-- Students and staff. Made inactive, never deleted, so history keeps its names.
CREATE TABLE person (
  id INTEGER PRIMARY KEY,
  kind TEXT NOT NULL CHECK (kind IN ('student','staff','unknown')),  -- unknown: an old hand-out with no ID
  external_id TEXT NOT NULL UNIQUE COLLATE NOCASE,            -- student ID, or staff email
  name TEXT NOT NULL,
  grade TEXT, grade_from TEXT, homeroom TEXT, email TEXT, ou TEXT, role TEXT,
  building_id INTEGER REFERENCES building(id),
  active INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0,1))   -- 0: not in the list now
) STRICT;

-- Students marked as not needing a device.
CREATE TABLE no_device (
  person_id INTEGER PRIMARY KEY REFERENCES person(id),
  reason TEXT NOT NULL DEFAULT '', at TEXT NOT NULL, operator TEXT NOT NULL
) STRICT;

-- ---------------------------------------------------------------- devices and tags

-- One row per physical device. The serial is the identity; the asset tag can change.
CREATE TABLE device (
  id INTEGER PRIMARY KEY,
  serial TEXT NOT NULL UNIQUE COLLATE NOCASE,
  type TEXT NOT NULL,
  building_id INTEGER REFERENCES building(id),
  google_location TEXT, google_ou TEXT,                       -- where it belongs in Google Admin
  condition TEXT NOT NULL DEFAULT 'InService'
    CHECK (condition IN ('InService','Broken','InRepair','NotCollected','Decommissioned','Lost','Stolen')),
  condition_note TEXT NOT NULL DEFAULT '', condition_at TEXT, condition_by TEXT,
  returned INTEGER NOT NULL DEFAULT 0 CHECK (returned IN (0,1)), -- 1: came back, or was put back: a spare. 0: new, or handed out
  flag_note TEXT,                                             -- an exception noted at check-in
  is_loaner INTEGER NOT NULL DEFAULT 0 CHECK (is_loaner IN (0,1)),
  loaner_building_id INTEGER REFERENCES building(id),
  loaner_note TEXT
) STRICT;

-- The asset IDs. pool_order: the printing order; NULL when it isn't from the pool.
CREATE TABLE asset_id (
  asset_id TEXT PRIMARY KEY COLLATE NOCASE,
  pool_order INTEGER UNIQUE,
  hold TEXT                                                   -- why it must not be printed though it looks free
) STRICT;

-- Which tag is on which device, over time. ended_at NULL = now.
CREATE TABLE tag (
  id INTEGER PRIMARY KEY,
  asset_id TEXT NOT NULL COLLATE NOCASE REFERENCES asset_id(asset_id),
  device_id INTEGER NOT NULL REFERENCES device(id),
  started_at TEXT NOT NULL, started_by TEXT NOT NULL, note TEXT NOT NULL DEFAULT '',
  ended_at TEXT, end_reason TEXT
) STRICT;
CREATE UNIQUE INDEX one_device_per_tag ON tag(asset_id)  WHERE ended_at IS NULL;
CREATE UNIQUE INDEX one_tag_per_device ON tag(device_id) WHERE ended_at IS NULL;
CREATE INDEX tag_device ON tag(device_id);

-- ---------------------------------------------------------------- who has what

-- kind 'loan' = a loaner, beside the student's own device.
CREATE TABLE checkout (
  id INTEGER PRIMARY KEY,
  key TEXT NOT NULL UNIQUE,                                   -- the same on every station
  device_id INTEGER NOT NULL REFERENCES device(id),
  person_id INTEGER NOT NULL REFERENCES person(id),
  kind TEXT NOT NULL CHECK (kind IN ('assigned','loan')),
  one_per_person INTEGER NOT NULL CHECK (one_per_person IN (0,1)), -- 1 students; 0 staff, and extras found by the import
  started_at TEXT NOT NULL, started_by TEXT NOT NULL, note TEXT NOT NULL DEFAULT '',
  due_at TEXT,
  ended_at TEXT, ended_by TEXT, end_reason TEXT, end_note TEXT, return_reason TEXT
) STRICT;
CREATE UNIQUE INDEX one_holder_per_device ON checkout(device_id) WHERE ended_at IS NULL;
CREATE UNIQUE INDEX one_device_per_student ON checkout(person_id, kind)
  WHERE ended_at IS NULL AND one_per_person = 1;
CREATE INDEX checkout_device ON checkout(device_id);
CREATE INDEX checkout_person ON checkout(person_id);

-- Misplaced. The device stays with its student, so this isn't a condition.
CREATE TABLE missing (
  id INTEGER PRIMARY KEY,
  device_id INTEGER NOT NULL REFERENCES device(id),
  person_id INTEGER REFERENCES person(id),
  started_at TEXT NOT NULL, started_by TEXT NOT NULL, note TEXT NOT NULL DEFAULT '',
  ended_at TEXT, ended_by TEXT, end_note TEXT
) STRICT;
CREATE UNIQUE INDEX one_open_missing ON missing(device_id) WHERE ended_at IS NULL;

-- ---------------------------------------------------------------- repairs, maintenance, carts

CREATE TABLE repair (
  id INTEGER PRIMARY KEY,
  key TEXT NOT NULL UNIQUE COLLATE NOCASE,                    -- the same on every station
  device_id INTEGER NOT NULL REFERENCES device(id),
  person_id INTEGER REFERENCES person(id),
  problem TEXT NOT NULL DEFAULT '', ticket TEXT NOT NULL DEFAULT '',
  loaner_device_id INTEGER REFERENCES device(id),
  loaner_back INTEGER NOT NULL DEFAULT 0 CHECK (loaner_back IN (0,1)),
  warranty INTEGER NOT NULL DEFAULT 0 CHECK (warranty IN (0,1)),
  opened_at TEXT NOT NULL, opened_by TEXT NOT NULL,
  ready_at TEXT, closed_at TEXT, outcome TEXT
) STRICT;
CREATE INDEX repair_device ON repair(device_id);

CREATE TABLE maintenance (
  id INTEGER PRIMARY KEY,
  device_id INTEGER REFERENCES device(id),                    -- NULL: a scan ATS had no device for
  asset_text TEXT NOT NULL, serial_text TEXT NOT NULL,
  type TEXT NOT NULL, at TEXT NOT NULL, operator TEXT NOT NULL,
  note TEXT NOT NULL DEFAULT '', ticket TEXT NOT NULL DEFAULT ''
) STRICT;
CREATE INDEX maintenance_device ON maintenance(device_id);

CREATE TABLE cart (
  id INTEGER PRIMARY KEY,
  code TEXT NOT NULL UNIQUE COLLATE NOCASE,
  name TEXT NOT NULL, building_id INTEGER REFERENCES building(id),
  ou TEXT, slots INTEGER NOT NULL
) STRICT;

CREATE TABLE cart_slot (
  device_id INTEGER PRIMARY KEY REFERENCES device(id),        -- a device is in one cart
  cart_id INTEGER NOT NULL REFERENCES cart(id),
  slot INTEGER,                                               -- NULL: in the cart, slot not known
  since TEXT NOT NULL,
  UNIQUE (cart_id, slot)
) STRICT;

CREATE TABLE cart_audit (
  id INTEGER PRIMARY KEY,
  cart_code TEXT NOT NULL, cart_id INTEGER REFERENCES cart(id),
  at TEXT NOT NULL, operator TEXT NOT NULL,
  present INTEGER, missing INTEGER, wrong INTEGER, loose INTEGER, unknown INTEGER
) STRICT;

-- Audits, collection days and recycle lists: a list, and each scan in it.
CREATE TABLE scan_list (
  id INTEGER PRIMARY KEY,
  kind TEXT NOT NULL CHECK (kind IN ('audit','collection','recycle')),
  name TEXT NOT NULL,
  data TEXT CHECK (data IS NULL OR json_valid(data)),
  UNIQUE (kind, name)
) STRICT;

CREATE TABLE scan_list_row (
  id INTEGER PRIMARY KEY,
  scan_list_id INTEGER NOT NULL REFERENCES scan_list(id),
  device_id INTEGER REFERENCES device(id),
  at TEXT NOT NULL, operator TEXT NOT NULL,
  data TEXT NOT NULL CHECK (json_valid(data))
) STRICT;
CREATE INDEX scan_list_row_list ON scan_list_row(scan_list_id);
CREATE INDEX scan_list_row_device ON scan_list_row(device_id);

-- ---------------------------------------------------------------- history

-- Every action, forever. Written in the same transaction as the change itself.
CREATE TABLE event (
  seq INTEGER PRIMARY KEY,                                    -- the order things happened
  id TEXT NOT NULL UNIQUE,                                    -- UUID made where it happened
  at TEXT NOT NULL,
  station TEXT NOT NULL, operator TEXT NOT NULL,
  action TEXT NOT NULL,
  device_id INTEGER REFERENCES device(id),
  person_id INTEGER REFERENCES person(id),
  note TEXT NOT NULL DEFAULT '',
  data TEXT CHECK (data IS NULL OR json_valid(data)),
  undoes TEXT REFERENCES event(id)
) STRICT;
CREATE INDEX event_device ON event(device_id, seq);
CREATE INDEX event_person ON event(person_id, seq);
CREATE TRIGGER event_no_update BEFORE UPDATE ON event BEGIN SELECT RAISE(ABORT,'events are add-only'); END;
CREATE TRIGGER event_no_delete BEFORE DELETE ON event BEGIN SELECT RAISE(ABORT,'events are add-only'); END;

-- ---------------------------------------------------------------- outside services

-- Work for Google, Jamf, SolarWinds and Gmail, queued in the same transaction.
-- 'held': came from the old station's queue; never sent by itself.
CREATE TABLE outbox (
  id INTEGER PRIMARY KEY,
  event_id TEXT NOT NULL REFERENCES event(id),
  target TEXT NOT NULL CHECK (target IN ('google','jamf','solarwinds','email')),
  payload TEXT NOT NULL CHECK (json_valid(payload)),
  state TEXT NOT NULL DEFAULT 'waiting' CHECK (state IN ('held','waiting','sent','failed')),
  tries INTEGER NOT NULL DEFAULT 0, next_try_at TEXT, last_error TEXT,
  UNIQUE (event_id, target)
) STRICT;

-- What was sent to them, and what came of it.
CREATE TABLE sync_log (
  id INTEGER PRIMARY KEY,
  target TEXT NOT NULL CHECK (target IN ('google','jamf','solarwinds')),
  at TEXT NOT NULL, operator TEXT NOT NULL,
  device_id INTEGER REFERENCES device(id),
  result TEXT NOT NULL,
  data TEXT NOT NULL CHECK (json_valid(data))
) STRICT;
CREATE INDEX sync_log_device ON sync_log(device_id);

CREATE TABLE email_log (
  id INTEGER PRIMARY KEY,
  type TEXT NOT NULL, key TEXT NOT NULL, sent_to TEXT NOT NULL, at TEXT NOT NULL
) STRICT;

CREATE TABLE google_exception (
  id INTEGER PRIMARY KEY,
  at TEXT NOT NULL, operator TEXT NOT NULL,
  device_id INTEGER REFERENCES device(id),
  data TEXT NOT NULL CHECK (json_valid(data))
) STRICT;

-- Who signed in to a device, by day (built up over time; Google can't give it again).
CREATE TABLE signin_day (
  serial TEXT NOT NULL COLLATE NOCASE, email TEXT NOT NULL COLLATE NOCASE, day TEXT NOT NULL,
  PRIMARY KEY (serial, email, day)
) STRICT, WITHOUT ROWID;

-- ---------------------------------------------------------------- imports of existing devices

CREATE TABLE import_batch (
  id INTEGER PRIMARY KEY,
  key TEXT NOT NULL UNIQUE COLLATE NOCASE,
  at TEXT NOT NULL, operator TEXT NOT NULL, source TEXT NOT NULL,
  tagged INTEGER, handed_out INTEGER, waiting INTEGER, note TEXT NOT NULL DEFAULT '',
  undone_at TEXT
) STRICT;

-- Half-known devices from an old list, still waiting for a scan: only a serial, or only an asset ID.
CREATE TABLE old_list_waiting (
  id INTEGER PRIMARY KEY,
  asset_id TEXT UNIQUE COLLATE NOCASE, serial TEXT UNIQUE COLLATE NOCASE,
  student_id TEXT NOT NULL, student_name TEXT NOT NULL, student_text TEXT NOT NULL,
  source TEXT NOT NULL, source_row TEXT NOT NULL,
  CHECK ((asset_id IS NULL) <> (serial IS NULL))
) STRICT;

CREATE TABLE import_followup (
  id INTEGER PRIMARY KEY,
  import_key TEXT NOT NULL, source_row TEXT NOT NULL,
  asset_text TEXT NOT NULL, serial_text TEXT NOT NULL, student_text TEXT NOT NULL,
  kind TEXT NOT NULL, needs_hand_out INTEGER NOT NULL CHECK (needs_hand_out IN (0,1)),
  problem TEXT NOT NULL, source TEXT NOT NULL
) STRICT;

-- ---------------------------------------------------------------- the rest

CREATE TABLE setting (key TEXT PRIMARY KEY COLLATE NOCASE, value TEXT NOT NULL) STRICT;

-- Record-check findings somebody has looked at and accepted.
CREATE TABLE reviewed_problem (key TEXT PRIMARY KEY) STRICT;

-- Every row of every old file, exactly as it was, and anything wrong with it.
CREATE TABLE legacy_row (
  file TEXT NOT NULL, line INTEGER NOT NULL, raw TEXT NOT NULL,
  problem TEXT,
  PRIMARY KEY (file, line)
) STRICT;
