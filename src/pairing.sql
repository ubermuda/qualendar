-- A personal pairing grants one new device, never a replacement.
CREATE TABLE pairings (
    login TEXT PRIMARY KEY REFERENCES users ON DELETE CASCADE,
    hash TEXT UNIQUE NOT NULL,
    label TEXT NOT NULL,
    expires INTEGER NOT NULL
);
CREATE TRIGGER cancel_pairing AFTER UPDATE OF password, must_change ON users BEGIN
    DELETE FROM pairings WHERE login=NEW.login;
END;
-- Retain only display metadata. The old credential hash is discarded.
CREATE TABLE revoked_devices (
    id TEXT NOT NULL,
    login TEXT NOT NULL REFERENCES users ON DELETE CASCADE,
    label TEXT NOT NULL,
    revoked INTEGER NOT NULL,
    PRIMARY KEY(login,id)
);
CREATE TRIGGER remember_device AFTER DELETE ON devices
WHEN EXISTS (SELECT 1 FROM users WHERE login=OLD.login)
 AND NOT EXISTS (SELECT 1 FROM managed WHERE login=OLD.login)
BEGIN
    INSERT OR REPLACE INTO revoked_devices VALUES(OLD.id,OLD.login,OLD.label,unixepoch());
END;
PRAGMA user_version=4;
