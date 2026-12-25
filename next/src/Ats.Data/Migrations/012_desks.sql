-- Tech desks that share one set of records through a folder in the shared drive (Station.Desks.cs).

-- A key that is the same on every desk, for the rows that had none. A row made without one gets one at once.
ALTER TABLE tag ADD COLUMN key TEXT;
ALTER TABLE missing ADD COLUMN key TEXT;
ALTER TABLE maintenance ADD COLUMN key TEXT;
ALTER TABLE cart_audit ADD COLUMN key TEXT;
ALTER TABLE scan_list_row ADD COLUMN key TEXT;
ALTER TABLE import_followup ADD COLUMN key TEXT;
UPDATE tag SET key = lower(hex(randomblob(16)));
UPDATE missing SET key = lower(hex(randomblob(16)));
UPDATE maintenance SET key = lower(hex(randomblob(16)));
UPDATE cart_audit SET key = lower(hex(randomblob(16)));
UPDATE scan_list_row SET key = lower(hex(randomblob(16)));
UPDATE import_followup SET key = lower(hex(randomblob(16)));
CREATE UNIQUE INDEX tag_key ON tag(key);
CREATE UNIQUE INDEX missing_key ON missing(key);
CREATE UNIQUE INDEX maintenance_key ON maintenance(key);
CREATE UNIQUE INDEX cart_audit_key ON cart_audit(key);
CREATE UNIQUE INDEX scan_list_row_key ON scan_list_row(key);
CREATE UNIQUE INDEX import_followup_key2 ON import_followup(key);
CREATE TRIGGER tag_new_key AFTER INSERT ON tag WHEN NEW.key IS NULL BEGIN UPDATE tag SET key = lower(hex(randomblob(16))) WHERE rowid = NEW.rowid; END;
CREATE TRIGGER missing_new_key AFTER INSERT ON missing WHEN NEW.key IS NULL BEGIN UPDATE missing SET key = lower(hex(randomblob(16))) WHERE rowid = NEW.rowid; END;
CREATE TRIGGER maintenance_new_key AFTER INSERT ON maintenance WHEN NEW.key IS NULL BEGIN UPDATE maintenance SET key = lower(hex(randomblob(16))) WHERE rowid = NEW.rowid; END;
CREATE TRIGGER cart_audit_new_key AFTER INSERT ON cart_audit WHEN NEW.key IS NULL BEGIN UPDATE cart_audit SET key = lower(hex(randomblob(16))) WHERE rowid = NEW.rowid; END;
CREATE TRIGGER scan_list_row_new_key AFTER INSERT ON scan_list_row WHEN NEW.key IS NULL BEGIN UPDATE scan_list_row SET key = lower(hex(randomblob(16))) WHERE rowid = NEW.rowid; END;
CREATE TRIGGER import_followup_new_key AFTER INSERT ON import_followup WHEN NEW.key IS NULL BEGIN UPDATE import_followup SET key = lower(hex(randomblob(16))) WHERE rowid = NEW.rowid; END;

-- Every change to the shared records while this desk is in a group, row by row, until it is put in an action card.
-- Old and new: the row as it is here (to take it back), and with keys in place of row numbers (for the other desks).
CREATE TABLE desk_capture (
  id INTEGER PRIMARY KEY,
  tbl TEXT NOT NULL, row INTEGER NOT NULL, op TEXT NOT NULL CHECK (op IN ('+','-','~')),
  raw_old TEXT, raw_new TEXT, old TEXT, new TEXT
) STRICT;

-- What was done here that the other desks haven't all got in order yet. body: the card; raw: the steps here, to take it back.
CREATE TABLE desk_out (
  seq INTEGER PRIMARY KEY,
  action_id TEXT NOT NULL,
  body TEXT NOT NULL CHECK (json_valid(body)),
  raw TEXT NOT NULL CHECK (json_valid(raw)),
  file TEXT NOT NULL DEFAULT '',              -- the file it went up in, once it has
  state TEXT NOT NULL DEFAULT 'ok' CHECK (state IN ('ok','clash')),
  why TEXT NOT NULL DEFAULT ''
) STRICT;

-- The files read, so one that turns up late is noticed.
CREATE TABLE desk_seen (
  file_id TEXT PRIMARY KEY, name TEXT NOT NULL, created TEXT NOT NULL
) STRICT, WITHOUT ROWID;

-- What was done here and not used, because another desk got there first.
CREATE TABLE desk_not_used (
  id INTEGER PRIMARY KEY,
  action_id TEXT NOT NULL, at TEXT NOT NULL, operator TEXT NOT NULL, what TEXT NOT NULL, why TEXT NOT NULL,
  seen INTEGER NOT NULL DEFAULT 0 CHECK (seen IN (0,1))
) STRICT;
