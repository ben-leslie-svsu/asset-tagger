-- Saved copies of what Google and SolarWinds have, for ad hoc reports, refreshed on request like jamf_device. They are
-- not the records: nothing here is history. No user fields: who uses a device is ATS's to say.
CREATE TABLE google_device (
  serial TEXT PRIMARY KEY COLLATE NOCASE,
  google_id TEXT NOT NULL DEFAULT '',
  asset_id TEXT NOT NULL DEFAULT '', location TEXT NOT NULL DEFAULT '', model TEXT NOT NULL DEFAULT '', os TEXT NOT NULL DEFAULT '',
  status TEXT NOT NULL DEFAULT '', org_unit TEXT NOT NULL DEFAULT '',
  last_sync TEXT NOT NULL DEFAULT '',   -- UTC, ISO
  update_until TEXT NOT NULL DEFAULT '', -- auto-update expiration, a date
  refreshed_at TEXT NOT NULL
) STRICT;

CREATE TABLE solarwinds_asset (
  sw_id TEXT PRIMARY KEY,
  serial TEXT NOT NULL DEFAULT '', asset_id TEXT NOT NULL DEFAULT '', name TEXT NOT NULL DEFAULT '', type TEXT NOT NULL DEFAULT '',
  status TEXT NOT NULL DEFAULT '', site TEXT NOT NULL DEFAULT '', service_date TEXT NOT NULL DEFAULT '',
  refreshed_at TEXT NOT NULL
) STRICT;
CREATE INDEX solarwinds_asset_serial ON solarwinds_asset(serial COLLATE NOCASE);
CREATE INDEX solarwinds_asset_asset ON solarwinds_asset(asset_id COLLATE NOCASE);

-- An ad hoc report kept to run again: what it starts from, its columns and filters (JSON).
CREATE TABLE saved_report (
  id INTEGER PRIMARY KEY,
  name TEXT NOT NULL UNIQUE COLLATE NOCASE,
  spec TEXT NOT NULL,
  saved_at TEXT NOT NULL
) STRICT;
