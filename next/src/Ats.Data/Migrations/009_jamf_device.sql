-- A saved copy of the iPads and Macs Jamf has (the current ATS's jamf-devices.csv), refreshed from Jamf when a tech
-- asks. Only what the list shows: no user fields (username, name, email) are read or kept.
CREATE TABLE jamf_device (
  serial TEXT PRIMARY KEY COLLATE NOCASE,
  kind TEXT NOT NULL CHECK (kind IN ('mobiledevices','computers')),
  jamf_id TEXT NOT NULL DEFAULT '',
  name TEXT NOT NULL DEFAULT '', asset_tag TEXT NOT NULL DEFAULT '', model TEXT NOT NULL DEFAULT '', os TEXT NOT NULL DEFAULT '',
  managed INTEGER NOT NULL DEFAULT 0, supervised INTEGER NOT NULL DEFAULT 0,
  last_seen TEXT NOT NULL DEFAULT '',   -- a Mac's last check-in, else the last inventory update (UTC, ISO)
  building TEXT NOT NULL DEFAULT '', room TEXT NOT NULL DEFAULT '', po TEXT NOT NULL DEFAULT '',
  refreshed_at TEXT NOT NULL
) STRICT;
