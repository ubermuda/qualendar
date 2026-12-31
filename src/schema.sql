CREATE TABLE users (
    login TEXT PRIMARY KEY,
    password TEXT NOT NULL
);
CREATE TABLE calendars (
    id TEXT PRIMARY KEY,
    title TEXT NOT NULL,
    color TEXT NOT NULL
);
CREATE TABLE members (
    calendar TEXT NOT NULL REFERENCES calendars ON DELETE CASCADE,
    login TEXT NOT NULL REFERENCES users ON DELETE CASCADE,
    role TEXT NOT NULL CHECK(role IN ('owner','editor','reader')),
    blocked INTEGER NOT NULL DEFAULT 0,
    feed TEXT UNIQUE,
    PRIMARY KEY(calendar,login)
);
CREATE INDEX membership ON members(login,blocked);
CREATE TABLE sessions (
    hash TEXT PRIMARY KEY,
    login TEXT NOT NULL REFERENCES users ON DELETE CASCADE,
    expires INTEGER NOT NULL
);
CREATE TABLE devices (
    id TEXT PRIMARY KEY,
    hash TEXT NOT NULL UNIQUE,
    label TEXT NOT NULL,
    login TEXT NOT NULL REFERENCES users ON DELETE CASCADE
);
CREATE TABLE invitations (
    id TEXT PRIMARY KEY,
    hash TEXT NOT NULL UNIQUE,
    calendar TEXT NOT NULL REFERENCES calendars ON DELETE CASCADE,
    role TEXT NOT NULL CHECK(role IN ('reader','editor')),
    expires INTEGER NOT NULL
);
CREATE TABLE events (
    calendar TEXT NOT NULL REFERENCES calendars ON DELETE CASCADE,
    name TEXT NOT NULL,
    revision INTEGER NOT NULL,
    data TEXT,
    uid TEXT,
    PRIMARY KEY(calendar,name),
    UNIQUE(calendar,revision),
    UNIQUE(calendar,uid)
);
INSERT INTO calendars VALUES ('home','Home','#4078D0');
PRAGMA user_version=1;
