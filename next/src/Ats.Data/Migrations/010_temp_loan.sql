-- A temp loaner (the front office lends a student's own device to another student for a few days): whose device it
-- is. When the loan comes back, the device is handed back to them.
ALTER TABLE checkout ADD COLUMN lent_from_id INTEGER REFERENCES person(id);
