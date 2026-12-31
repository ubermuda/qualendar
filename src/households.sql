ALTER TABLE invitations ADD COLUMN reusable INTEGER NOT NULL DEFAULT 0;
CREATE UNIQUE INDEX household_link ON invitations(calendar) WHERE reusable=1;
CREATE TABLE managed (
    login TEXT PRIMARY KEY REFERENCES users ON DELETE CASCADE,
    calendar TEXT NOT NULL REFERENCES calendars ON DELETE CASCADE
);
CREATE TABLE claims (
    hash TEXT PRIMARY KEY,
    login TEXT UNIQUE REFERENCES managed ON DELETE CASCADE,
    expires INTEGER NOT NULL
);
PRAGMA user_version=2;
