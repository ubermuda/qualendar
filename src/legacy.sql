-- SabreDAV used an immutable UUID as the principal and calendar home.
ALTER TABLE users ADD COLUMN dav_uuid TEXT;
CREATE UNIQUE INDEX dav_uuid ON users(dav_uuid);
ALTER TABLE events ADD COLUMN legacy_etag TEXT;
CREATE TABLE legacy_sync (
    calendar TEXT PRIMARY KEY REFERENCES calendars ON DELETE CASCADE,
    token INTEGER NOT NULL
);
PRAGMA user_version=5;
