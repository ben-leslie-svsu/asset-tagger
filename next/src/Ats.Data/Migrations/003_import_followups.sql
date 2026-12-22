-- What an import left open is looked up for every device in the list, and a big import can leave thousands.
CREATE INDEX import_followup_asset ON import_followup(asset_text);
CREATE INDEX import_followup_serial ON import_followup(serial_text COLLATE NOCASE);
CREATE INDEX import_followup_key ON import_followup(import_key);
