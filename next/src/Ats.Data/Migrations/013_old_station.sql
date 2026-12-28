-- Hand-outs and check-ins done here, for the old station (the PowerShell ATS): they go into its shared Google Sheet as
-- its own record lines, and it adds them to its files (Station.OldStation.cs, OldStationSender.cs).
CREATE TABLE old_out (
  id INTEGER PRIMARY KEY,
  tab TEXT NOT NULL CHECK (tab IN ('issues','device-places','return-reasons')),  -- the old station's record file
  fields TEXT NOT NULL CHECK (json_valid(fields)),   -- column name: value, put in the tab's own order when sent
  action_id TEXT NOT NULL,
  made_at TEXT NOT NULL,
  state TEXT NOT NULL DEFAULT 'waiting' CHECK (state IN ('waiting','sent')),
  sent_at TEXT
) STRICT;
CREATE INDEX old_out_waiting ON old_out(id) WHERE state = 'waiting';
