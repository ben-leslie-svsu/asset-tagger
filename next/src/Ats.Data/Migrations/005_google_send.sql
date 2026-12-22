-- What Google is to be told: a Chromebook whose hand-out or check-in changed here (or was undone). It is worked out
-- from the records as they are when it is looked at, so an undo is sent as things now stand. Rows are kept, as the
-- record of what was sent, or would have been while sending is locked.
CREATE TABLE google_send (
  id INTEGER PRIMARY KEY,
  device_id INTEGER NOT NULL REFERENCES device(id),
  asked_at TEXT NOT NULL,
  asks INTEGER NOT NULL DEFAULT 1,   -- how many changes it is for: one made while Google was being asked isn't lost
  state TEXT NOT NULL DEFAULT 'waiting' CHECK (state IN ('waiting','locked','sent','matched','skipped')),
  tries INTEGER NOT NULL DEFAULT 0,
  tried_at TEXT,
  kind TEXT NOT NULL DEFAULT '',      -- HandOut or CheckIn, as it stood when Google was looked at
  plan TEXT NOT NULL DEFAULT '',      -- what was sent, or would have been: one field to a line
  note TEXT NOT NULL DEFAULT ''       -- why it is still waiting, or why nothing was sent
) STRICT;
CREATE UNIQUE INDEX google_send_one_waiting ON google_send(device_id) WHERE state = 'waiting';
