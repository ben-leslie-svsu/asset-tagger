-- Sharing with a front office through a Google Sheet: one Sheet for each school. The Sheet only carries what is new.

CREATE TABLE share (
  id INTEGER PRIMARY KEY,
  building_id INTEGER UNIQUE REFERENCES building(id),         -- NULL at the front office until IT's records arrive
  sheet TEXT NOT NULL UNIQUE,
  side TEXT NOT NULL CHECK (side IN ('it','office')),         -- which one this computer is
  me TEXT NOT NULL, them TEXT NOT NULL DEFAULT '',            -- the two databases, so another one is noticed
  out_seq INTEGER NOT NULL DEFAULT 0,                         -- the last row made here
  in_seq INTEGER NOT NULL DEFAULT 0,                          -- the last of theirs that was read
  in_row INTEGER NOT NULL DEFAULT 0,                          -- and how far down their tab that was
  hello INTEGER NOT NULL DEFAULT 0,                           -- the front office: the row it introduced itself with
  fresh INTEGER NOT NULL DEFAULT 0 CHECK (fresh IN (0,1)),    -- IT: everything has to be sent, not only what is new
  replaced INTEGER NOT NULL DEFAULT 0 CHECK (replaced IN (0,1)), -- the front office: another computer is it now
  synced_at TEXT
) STRICT;

-- Made here, and not known to have arrived. IT's go once they are in the Sheet, the front office's once IT has read them.
CREATE TABLE share_out (
  share_id INTEGER NOT NULL REFERENCES share(id) ON DELETE CASCADE,
  seq INTEGER NOT NULL,
  body TEXT NOT NULL CHECK (json_valid(body)),
  devices TEXT NOT NULL DEFAULT '[]' CHECK (json_valid(devices)),
  sent INTEGER NOT NULL DEFAULT 0 CHECK (sent IN (0,1,2)),    -- 2: once more, although it is there: it can't be read
  PRIMARY KEY (share_id, seq)
) STRICT;

-- IT: what the front office was told last about each device and student, as a hash.
CREATE TABLE share_seen (
  share_id INTEGER NOT NULL REFERENCES share(id) ON DELETE CASCADE,
  key TEXT NOT NULL COLLATE NOCASE, hash TEXT NOT NULL,
  PRIMARY KEY (share_id, key)
) STRICT, WITHOUT ROWID;

-- IT: what the front office did that doesn't fit with what was done here. clash: IT decides. waiting: behind one of those.
CREATE TABLE share_in (
  id INTEGER PRIMARY KEY,
  share_id INTEGER NOT NULL REFERENCES share(id) ON DELETE CASCADE,
  seq INTEGER NOT NULL,
  body TEXT NOT NULL CHECK (json_valid(body)),
  state TEXT NOT NULL CHECK (state IN ('clash','waiting')),
  why TEXT NOT NULL DEFAULT ''
) STRICT;
