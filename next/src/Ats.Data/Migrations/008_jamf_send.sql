-- What Jamf is to be told: an iPad or Mac handed out, checked in, or put in or taken out of a cart here (or undone).
-- Worked out from the records as they are when Jamf is looked at, like google_send. Rows are kept, as the record of
-- what was sent, or would have been while sending is locked.
CREATE TABLE jamf_send (
  id INTEGER PRIMARY KEY,
  device_id INTEGER NOT NULL REFERENCES device(id),
  asked_at TEXT NOT NULL,
  asks INTEGER NOT NULL DEFAULT 1,
  state TEXT NOT NULL DEFAULT 'waiting' CHECK (state IN ('waiting','locked','sent','matched','skipped')),
  tries INTEGER NOT NULL DEFAULT 0,
  tried_at TEXT,
  kind TEXT NOT NULL DEFAULT '',      -- HandOut, CheckIn or Cart, as it stood when Jamf was looked at
  plan TEXT NOT NULL DEFAULT '',      -- what was sent, or would have been: one field to a line
  note TEXT NOT NULL DEFAULT ''       -- why it is still waiting, why nothing was sent, or what was left as it is
) STRICT;
CREATE UNIQUE INDEX jamf_send_one_waiting ON jamf_send(device_id) WHERE state = 'waiting';
