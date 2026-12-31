"""Pipe the read-only export into a fresh SQLite database."""
import json
import os
from pathlib import Path
import re
import sqlite3
import sys
import tempfile
from uuid import UUID

schema = Path(__file__).resolve().parent.parent / "src"


def load(db, stream, preserve=False):
    db.execute("PRAGMA foreign_keys=ON")
    db.executescript((schema / "schema.sql").read_text())
    db.executescript((schema / "households.sql").read_text())
    db.executescript((schema / "accounts.sql").read_text())
    db.executescript((schema / "pairing.sql").read_text())
    db.executescript((schema / "legacy.sql").read_text())
    db.execute("DELETE FROM calendars WHERE id='home'")
    version = json.loads(next(stream))
    if version not in (["version", 1], ["version", 2], ["version", 3]) or preserve != (version == ["version", 3]):
        raise ValueError("Unsupported export format")
    totals = None
    for line in stream:
        if totals is not None:
            raise ValueError("Unexpected trailing data")
        kind, *row = json.loads(line)
        if kind == "calendar":
            if preserve:
                token = row.pop()
                if not isinstance(token, int) or token < 1:
                    raise ValueError("Invalid Sabre sync watermark")
            key, title = row
            if str(UUID(key)) != key or not title or any(ord(c) < 32 for c in title):
                raise ValueError("Invalid calendar")
            db.execute("INSERT INTO calendars VALUES (?,?,'#4078D0')", row)
            if preserve:
                db.execute("INSERT INTO legacy_sync VALUES(?,?)", (key, token))
        elif kind == "user":
            if preserve:
                principal, password, change = row[6:]
                row = row[:6]
                if str(UUID(principal)) != principal:
                    raise ValueError("Invalid principal")
                if not row[1] and not re.fullmatch(r"\$2y\$(?:0[4-9]|1[0-4])\$[./A-Za-z0-9]{53}", password or ""):
                    raise ValueError("Unsupported web password format")
            login, managed, display, email, verified, admin = row if version[1] >= 2 else row + ["", None, False, False]
            if not re.fullmatch(r"[a-z0-9_-]{2,32}", login):
                raise ValueError("Unsupported username")
            # Managed profiles have no web login. The default export locks all other logins.
            db.execute("INSERT INTO users(login,password,display,email,verified,admin) VALUES(?,?,?,?,?,?)",
                       (login, "" if managed else "!", display or "", None if managed else email,
                        bool(email and verified and not managed), bool(admin and not managed)))
            if preserve:
                db.execute("UPDATE users SET dav_uuid=?,password=?,must_change=? WHERE login=?",
                           (principal, "" if managed else password, bool(change and not managed), login))
            if managed:
                db.execute("INSERT INTO managed VALUES(?,?)", (login, managed))
        elif kind == "member":
            if preserve:
                feed, uri = row[5:]
                row = row[:5]
                if uri != row[0] and not (row[3] and uri is None):
                    raise ValueError("Unexpected Sabre calendar path")
                if feed is not None and not re.fullmatch("[0-9a-f]{64}", feed):
                    raise ValueError("Invalid feed index")
            calendar, login, role, blocked, notify = row if version[1] >= 2 else row + [False]
            access = {"admin": "owner", "member": "editor"}[role]
            managed = db.execute("SELECT calendar FROM managed WHERE login=?", (login,)).fetchone()
            if managed:
                if managed[0] != calendar or role != "member":
                    raise ValueError("Inconsistent managed membership")
                access = "reader"
            db.execute("INSERT INTO members(calendar,login,role,blocked,notify) VALUES(?,?,?,?,?)",
                       (calendar, login, access, blocked, bool(notify and not managed)))
            if preserve:
                db.execute("UPDATE members SET feed=? WHERE calendar=? AND login=?", (feed, calendar, login))
        elif preserve and kind == "device":
            key, login, label, digest, used = row
            if str(UUID(key)) != key or not re.fullmatch("[0-9a-f]{64}", digest):
                raise ValueError("Invalid device")
            db.execute("INSERT INTO devices(id,login,label,hash,last_used) VALUES(?,?,?,?,?)",
                       (key, login, label, "php:" + digest, used))
        elif kind == ("change" if preserve else "event"):
            etag = None
            deleted = False
            if preserve:
                etag, operation = row[5:]
                row = row[:5]
                deleted = operation == 3
                if operation not in (1, 2, 3) or not isinstance(row[2], int) or row[2] <= 1:
                    raise ValueError("Missing event history")
                if deleted:
                    if any(value is not None for value in [row[3],row[4],etag]):
                        raise ValueError("Inconsistent deletion")
                elif not re.fullmatch("[a-f0-9]{32}", etag or ""):
                    raise ValueError("Invalid event tag")
                else:
                    etag = '"' + etag + '"'
            calendar, name, revision, data, uid = row
            if not calendar or not re.fullmatch(r"[\w.@~-]{1,251}\.ics", name, re.ASCII):
                raise ValueError("Unmapped calendar or unsupported object URI")
            if not deleted and (not uid or not data or "BEGIN:VEVENT" not in data or len(data.encode()) > 1048576):
                raise ValueError("Invalid event or event over 1 MiB")
            db.execute("INSERT INTO events VALUES(?,?,?,?,?,?)", row + [etag])
        elif kind == "counts":
            totals = row
        else:
            raise ValueError("Unknown record type")
    actual = [db.execute("SELECT COUNT(*) FROM " + table).fetchone()[0]
              for table in ("calendars", "users", "members", "events")]
    if preserve:
        if db.execute("SELECT 1 FROM users JOIN devices USING(login) WHERE verified=0 AND password<>''").fetchone():
            raise ValueError("Active device on an unverified account needs review")
        if db.execute("SELECT 1 FROM events JOIN legacy_sync USING(calendar) WHERE revision > token").fetchone():
            raise ValueError("Event beyond sync watermark")
        actual[3:] = [db.execute(query).fetchone()[0] for query in (
            "SELECT count(data) FROM events", "SELECT count(*) FROM devices",
            "SELECT count(feed) FROM members", "SELECT count(*) FROM events")]
    if totals != actual:
        raise ValueError("Incomplete export or record count mismatch")
    if db.execute("SELECT id FROM calendars EXCEPT SELECT calendar FROM members WHERE role='owner' AND blocked=0").fetchone():
        raise ValueError("Calendar without an active administrator")
    if db.execute("PRAGMA integrity_check").fetchone() != ("ok",) or db.execute("PRAGMA foreign_key_check").fetchone():
        raise ValueError("Database verification failed")
    db.commit()
    return actual


if __name__ == "__main__":
    preserve = sys.argv[1:2] == ["--preserve-access"]
    if len(sys.argv) != 2 + int(preserve):
        raise SystemExit("Usage: python3 migration/import.py [--preserve-access] NEW_DATABASE < export.jsonl")
    path = Path(sys.argv[-1])
    with tempfile.TemporaryDirectory(dir=path.parent) as tmp:
        staging = Path(tmp) / "new.db"
        con = sqlite3.connect(staging)
        try:
            counts = load(con, sys.stdin, preserve)
        finally:
            con.close()
        staging.chmod(0o600)
        os.link(staging, path)  # publish only after verification, never overwrite
    print("Imported calendars, users, memberships, events:", *counts[:4])
    if preserve:
        print("Active devices, feed links, latest object revisions:", *counts[4:])
