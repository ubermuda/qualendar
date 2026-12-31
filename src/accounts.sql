ALTER TABLE users ADD COLUMN display TEXT NOT NULL DEFAULT '';
ALTER TABLE users ADD COLUMN email TEXT COLLATE NOCASE;
ALTER TABLE users ADD COLUMN verified INTEGER NOT NULL DEFAULT 0;
ALTER TABLE users ADD COLUMN admin INTEGER NOT NULL DEFAULT 0;
ALTER TABLE users ADD COLUMN must_change INTEGER NOT NULL DEFAULT 0;
ALTER TABLE users ADD COLUMN pending INTEGER NOT NULL DEFAULT 0;
CREATE UNIQUE INDEX email_unique ON users(email);
UPDATE users SET admin=1 WHERE login='owner' AND EXISTS
 (SELECT 1 FROM members WHERE calendar='home' AND login='owner' AND role='owner');
ALTER TABLE members ADD COLUMN notify INTEGER NOT NULL DEFAULT 0;
ALTER TABLE devices ADD COLUMN last_used INTEGER;
CREATE TABLE email_tokens (
  login TEXT NOT NULL REFERENCES users ON DELETE CASCADE,
  purpose TEXT NOT NULL CHECK(purpose IN ('verify','reset')),
  hash TEXT UNIQUE NOT NULL,
  expires INTEGER NOT NULL,
  PRIMARY KEY(login,purpose)
);
CREATE TABLE mail_limits (
  calendar TEXT PRIMARY KEY REFERENCES calendars ON DELETE CASCADE,
  started INTEGER NOT NULL, sent INTEGER NOT NULL
);
CREATE TRIGGER delete_managed BEFORE DELETE ON calendars BEGIN
  DELETE FROM users WHERE login IN (SELECT login FROM managed WHERE calendar=OLD.id);
END;
PRAGMA user_version=3;

-- Keep aggregate quota checks proportional to memberships, even with large calendars.
CREATE TABLE usage_bytes (
    calendar TEXT PRIMARY KEY REFERENCES calendars ON DELETE CASCADE,
    bytes INTEGER NOT NULL CHECK(bytes >= 0)
);
INSERT INTO usage_bytes SELECT calendar,sum(coalesce(length(CAST(data AS BLOB)),0))
 FROM events GROUP BY calendar;
CREATE TRIGGER count_new AFTER INSERT ON events BEGIN
    INSERT INTO usage_bytes VALUES(NEW.calendar,coalesce(length(CAST(NEW.data AS BLOB)),0))
    ON CONFLICT(calendar) DO UPDATE SET bytes=bytes+excluded.bytes;
END;
CREATE TRIGGER count_change AFTER UPDATE OF data ON events BEGIN
    UPDATE usage_bytes SET bytes=bytes+coalesce(length(CAST(NEW.data AS BLOB)),0)
        -coalesce(length(CAST(OLD.data AS BLOB)),0) WHERE calendar=NEW.calendar;
END;
CREATE TRIGGER count_deleted AFTER DELETE ON events BEGIN
    UPDATE usage_bytes SET bytes=bytes-coalesce(length(CAST(OLD.data AS BLOB)),0)
        WHERE calendar=OLD.calendar;
END;
