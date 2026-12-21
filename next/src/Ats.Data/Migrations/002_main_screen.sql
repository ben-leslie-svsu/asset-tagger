-- What the main screen needs beside the imported records.

-- 1: tagged with no label printed yet.
ALTER TABLE tag ADD COLUMN label_needed INTEGER NOT NULL DEFAULT 0 CHECK (label_needed IN (0,1));
CREATE INDEX tag_label_needed ON tag(device_id) WHERE label_needed = 1 AND ended_at IS NULL;

-- An action is undone once.
CREATE INDEX event_undoes ON event(undoes) WHERE undoes IS NOT NULL;
