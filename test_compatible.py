"""Exercise existing accounts, device grants and sync state in a disposable SQLite database."""
import base64
from concurrent.futures import ThreadPoolExecutor
import hashlib
import hmac
import http.client
import json
import os
from pathlib import Path
import re
import secrets
import sqlite3
import subprocess
import sys
import tempfile
from uuid import uuid4

here = Path(__file__).resolve().parent
binary = sys.argv[1] if len(sys.argv) > 1 else "zig-out/bin/qualendar"
principal, calendar, device = (str(uuid4()) for _ in range(3))
secret, password = secrets.token_hex(32), secrets.token_hex(8)
digest = hmac.new(secret.encode(), password.encode(), "sha256").hexdigest()
token = secrets.token_urlsafe(16)
feed = "/feed/" + token + "/calendar.ics"
home = f"/caldav/calendars/{principal}/"
collection = home + calendar + "/"
event = "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VEVENT\r\nUID:item\r\nDTSTART:20280101T120000Z\r\nSUMMARY:Test\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"
tag = "0123456789abcdef" * 2
# bcrypt 2y fixture for "A test credential!"
bcrypt = "$2y$05$wiGQhfM97x12bcWw2351EOz2hDQFl58nuJuFvHbCUAB4Lympy1.jS"


def request(method, path, status, body="", **headers):
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=10)
    try:
        conn.request(method, path, body, headers)
        response = conn.getresponse()
        result = response.read()
        assert response.status == status, (method, response.status, status)
        return result, response.headers
    finally:
        conn.close()


def basic(username, key):
    return "Basic " + base64.b64encode((username + ":" + key).encode()).decode()


def sync(number, status=207):
    xml = (f'<d:sync-collection xmlns:d="DAV:"><d:sync-token>http://sabre.io/ns/sync/{number}</d:sync-token>'
           '<d:sync-level>1</d:sync-level><d:prop><d:getetag/></d:prop></d:sync-collection>')
    return request("REPORT", collection, status, xml, **auth)[0]


with tempfile.TemporaryDirectory() as temp:
    path = Path(temp) / "compatible.db"
    with sqlite3.connect(path) as db:
        db.execute("PRAGMA foreign_keys=ON")
        for schema in ("schema", "households", "accounts", "pairing", "legacy"):
            db.executescript((here / "src" / (schema + ".sql")).read_text())
        db.execute("DELETE FROM calendars WHERE id='home'")
        db.execute("INSERT INTO calendars VALUES (?, 'Family', '#4078D0')", (calendar,))
        db.execute("INSERT INTO legacy_sync VALUES (?, 6)", (calendar,))
        db.execute("""INSERT INTO users(login,password,display,email,verified,admin,dav_uuid)
                      VALUES ('alex',?,'Alex & Sam','alex@example.org',1,1,?)""", (bcrypt, principal))
        db.execute("""INSERT INTO members(calendar,login,role,feed,notify)
                      VALUES (?,'alex','owner',?,1)""", (calendar, hashlib.sha256(token.encode()).hexdigest()))
        db.execute("INSERT INTO devices(id,login,label,hash) VALUES (?,'alex','Tablet',?)",
                   (device, "php:" + digest))
        db.execute("INSERT INTO events VALUES (?,'item@client.ics',4,?,'item',?)",
                   (calendar, event, f'"{tag}"'))
        db.execute("INSERT INTO events VALUES (?,'gone.ics',5,NULL,NULL,NULL)", (calendar,))
        db.execute("INSERT INTO users(login,password,verified) VALUES ('sam',?,1)",
                   ("$2y$05$KTa702ceJ3vlr3eccLthiuujB3dDyCntBtWiLj74PBpFtS6WqSUm6",))
    db.close()
    missing = subprocess.run([binary], env={"QUALENDAR_DB": str(path), "QUALENDAR_PORT": "0"},
                             capture_output=True, timeout=5)
    assert missing.returncode and b"MissingLegacyAppSecret" in missing.stderr
    env = dict(QUALENDAR_DB=str(path), QUALENDAR_PORT="0", QUALENDAR_LEGACY_APP_SECRET=secret)
    with subprocess.Popen([binary], env=env, stderr=subprocess.PIPE) as proc:
        try:
            port = int(re.search(rb"127.0.0.1:(\d+)", proc.stderr.readline())[1])
            assert request("GET", "/login", 302)[1]["Location"] == "/"
            assert request("PROPFIND", "/caldav/", 401)[1]["WWW-Authenticate"] == 'Basic realm="sabre/dav", charset="UTF-8"'
            auth = {"Authorization": basic("Alex@QUALENDAR.APP", password)}
            url = collection + "item@client.ics"
            request("GET", url, 401, Authorization=basic("alex@wrong.example", password))
            request("GET", url, 401, Authorization=basic("alex@qualendar.app", password + "x"))
            request("GET", url, 401, Authorization=basic("sam@qualendar.app", password))
            with sqlite3.connect(path) as db:
                assert db.execute("SELECT hash,last_used FROM devices").fetchone() == ("php:" + digest, None)
            with ThreadPoolExecutor(max_workers=4) as pool:
                list(pool.map(lambda _: request("GET", url, 200, **auth), range(8)))
            with sqlite3.connect(path) as db:
                assert db.execute("SELECT id,label,login,hash,last_used IS NOT NULL FROM devices").fetchall() == [
                    (device, "Tablet", "alex", hashlib.sha256(password.encode()).hexdigest(), 1)]
            request("GET", url.replace(principal, str(uuid4())), 404, **auth)
            discovery = request("PROPFIND", "/caldav/", 207, Depth="0", **auth)[0]
            assert f"/caldav/principals/{principal}/".encode() in discovery
            info = request("PROPFIND", f"/caldav/principals/{principal}/", 207, Depth="0", **auth)[0]
            assert b"<d:displayname>Alex &amp; Sam</d:displayname>" in info
            assert collection.encode() in request("PROPFIND", home, 207, Depth="1", **auth)[0]
            data, headers = request("GET", url, 200, **auth)
            assert data == event.encode() and headers["ETag"] == f'"{tag}"'
            request("GET", url, 304, **auth, **{"If-None-Match": headers["ETag"]})
            assert f"urn:qualendar:sync:{calendar}:6".encode() in sync(6)
            assert tag.encode() in sync(3) and b"gone.ics" in sync(4)
            assert b"item@client" not in sync(4) and b"gone.ics" not in sync(6)
            sync(7, 403)
            assert request("HEAD", feed, 200)[1]["Content-Type"].startswith("text/calendar")
            assert b"UID:item" in request("GET", feed, 200)[0]
            request("GET", feed.replace(token, secrets.token_urlsafe(16)), 404)
            put = {"If-Match": headers["ETag"], "Content-Type": "text/calendar"}
            request("PUT", url, 204, event.replace("Test", "Updated"), **auth, **put)
            request("PUT", url, 412, event, **auth, **put)
            assert b"item@client" in sync(6)
            fields = {"login": "Alex@example.org", "password": "A test credential!"}
            custom = {"X-Qualendar": "1"}
            request("POST", "/api/login", 401, json.dumps(dict(fields, password="wrong")), **custom)
            with sqlite3.connect(path) as db:
                assert db.execute("SELECT password FROM users WHERE login='alex'").fetchone()[0] == bcrypt
            short = json.dumps({"login": "sam", "password": "short-test"})
            request("POST", "/api/login", 200, short, **custom)
            _, headers = request("POST", "/api/login", 200, json.dumps(fields), **custom)
            custom["Cookie"] = headers["Set-Cookie"].split(";")[0]
            state = json.loads(request("GET", "/api/state", 200, **custom)[0])
            assert state["davUsername"] == "alex@qualendar.app" and state["principal"] == principal
            key = json.loads(request("POST", "/api/device", 200, json.dumps({"title":"Fastmail"}), **custom)[0])["token"]
            for user in ("alex", "alex@qualendar.app", "Alex@QUALENDAR.APP"):
                request("GET", url, 200, Authorization=basic(user, key))
            request("GET", url, 401, Authorization=basic("alex@wrong.example", key))
            with sqlite3.connect(path) as db:
                assert db.execute("SELECT count(*) FROM users WHERE password LIKE '$argon2id$%'").fetchone()[0] == 2
                assert db.execute("SELECT legacy_etag FROM events WHERE uid='item'").fetchone() == (None,)
                db.execute("UPDATE members SET blocked=1")
            request("GET", feed, 404)
            request("GET", url, 404, **auth)
            with sqlite3.connect(path) as db:
                db.execute("UPDATE members SET blocked=0")
        finally:
            proc.terminate()
            proc.wait(timeout=5)

    # The key can be retired once every old device has synced or been revoked.
    del env["QUALENDAR_LEGACY_APP_SECRET"]
    with subprocess.Popen([binary], env=env, stderr=subprocess.PIPE) as proc:
        try:
            port = int(re.search(rb"127.0.0.1:(\d+)", proc.stderr.readline())[1])
            request("GET", url, 200, **auth)
            request("GET", url, 200, Authorization=basic("alex@qualendar.app", key))
            request("GET", url, 401, Authorization=basic("alex@wrong.example", password))
            assert b"UID:item" in request("GET", feed, 200)[0]
            assert b"item@client" in sync(6)
            state = json.loads(request("GET", "/api/state", 200, **custom)[0])
            assert state["davUsername"] == "alex@qualendar.app" and state["principal"] == principal
            request("POST", "/api/login", 200, short, **{"X-Qualendar": "1"})
            request("POST", "/api/revoke-device", 200, json.dumps({"id": device}), **custom)
            request("GET", url, 401, **auth)
            request("POST", "/api/revoke-feed", 200, json.dumps({"calendar": calendar}), **custom)
            request("GET", feed, 404)
        finally:
            proc.terminate()
            proc.wait(timeout=5)
print("Account login, device, discovery, feed, ETag, sync, access and revocation checks passed")
