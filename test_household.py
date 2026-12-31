"""Exercise membership and secret lifetimes through the real HTTP service."""
import base64
import html
from email import policy
from email.parser import Parser
import socket
import socketserver
import threading
import queue
from concurrent.futures import ThreadPoolExecutor
import http.client
import json
import os
import re
import secrets
import sqlite3
import subprocess
import tempfile
from pathlib import Path

password = secrets.token_hex(20)
event = b"BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VEVENT\r\nUID:meeting\r\nDTSTART:20270101T140000Z\r\nSUMMARY:Test\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"


def basic(user, token):
    return "Basic " + base64.b64encode(f"{user}:{token}".encode()).decode()


def request(path, status=200, method="GET", body=None, **headers):
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
    try:
        conn.request(method, path, body, headers)
        response = conn.getresponse()
        data = response.read()
        assert response.status == status, (path, response.status, status, data[:100])
        return data, response.getheader("Set-Cookie")
    finally:
        conn.close()


class Client:
    cookie = ""

    def api(self, op="state", status=200, **fields):
        data, cookie = request("/api/" + op, status, "GET" if op in ("state", "admin") else "POST",
                               json.dumps(fields) if op != "state" else None,
                               Cookie=self.cookie, **{"X-Qualendar": "1"})
        if cookie:
            assert "HttpOnly" in cookie
            if op == "login":
                assert ("Max-Age=2592000" in cookie) == fields.get("remember", False)
            self.cookie = cookie.split(";")[0]
        return json.loads(data)


with tempfile.TemporaryDirectory() as tmp:
    db = str(Path(tmp) / "test.db")
    with sqlite3.connect(db) as conn:
        conn.execute("CREATE TABLE objects(name TEXT PRIMARY KEY,revision INTEGER UNIQUE,data TEXT,uid TEXT UNIQUE)")
        conn.execute("INSERT INTO objects VALUES ('test.ics',7,?,'meeting')", (event.decode(),))

    proc = subprocess.Popen(["zig-out/bin/qualendar"], stderr=subprocess.PIPE, env={
        **os.environ, "QUALENDAR_DB": db, "QUALENDAR_PASSWORD": password, "QUALENDAR_PORT": "0"})
    try:
        port = int(re.search(rb":(\d+)/caldav", proc.stderr.readline())[1])
        owner, guest, other = Client(), Client(), Client()
        assert not owner.api()["login"]
        request("/api/login", 403, "POST", "{}")
        owner.api("login", 401, login="owner", password="incorrect")
        owner.api("login", login="owner", password=password)
        assert owner.api()["calendars"][0]["events"] == 1
        new = owner.api("create", title="Trip & <family>", color="#112233")["id"]
        home = "/caldav/calendars/owner/home/test.ics"
        second = f"/caldav/calendars/owner/{new}/test.ics"
        root = basic("owner", password)
        assert request(home, Authorization=root)[0] == event
        phone = Client()
        phone.api("pairing", 401, title="Phone")
        old = owner.api("pairing", title="First")["token"]
        link = owner.api("pairing", title="Phone")["token"]
        assert owner.api()["pairing"] == "Phone"
        phone.api("pair", 410, token=old)
        phone.api("claim", 410, token=link)
        paired = phone.api("pair", token=link)
        assert paired["login"] == "owner" and not phone.api()["login"]
        phone.api("pair", 410, token=link)
        assert not owner.api()["pairing"]
        mobile = basic("owner", paired["token"])
        assert request(home, Authorization=mobile)[0] == event
        assert request(home, Authorization=root)[0] == event
        device_id = next(d["id"] for d in owner.api()["devices"] if d["label"] == "Phone")
        owner.api("revoke-device", id=device_id)
        request(home, 401, Authorization=mobile)
        assert owner.api()["revoked"][0]["label"] == "Phone"
        owner.api("forget-device", id=device_id)
        assert not owner.api()["revoked"]
        cancelled = owner.api("pairing", title="Old")["token"]
        owner.api("cancel-pairing")
        phone.api("pair", 410, token=cancelled)
        expired = owner.api("pairing", title="Expired")["token"]
        with sqlite3.connect(db) as fixture:
            fixture.execute("UPDATE pairings SET expires=0")
        phone.api("pair", 410, token=expired)
        assert not owner.api()["pairing"]
        request(second, 404, Authorization=root)
        request(second, 201, "PUT", event, Authorization=root)
        assert b"Trip &amp; &lt;family&gt;" in request("/caldav/calendars/owner/", 207, "PROPFIND", Authorization=root, Depth="1")[0]
        invite = owner.api("invite", calendar="home", role="reader")["token"]
        guest.api("join", token=invite, login="guest", display="Alex 2", password=password)
        assert guest.api()["display"] == "Alex 2"
        other.api("join", 410, token=invite, login="test", password=password)
        assert [c["id"] for c in guest.api()["calendars"]] == ["home"]
        request("/api/export/home.ics",404)
        assert event.split(b"BEGIN:VEVENT")[1].split(b"END:VEVENT")[0] in request("/api/export/home.ics",Cookie=guest.cookie)[0]
        request(f"/api/export/{new}.ics",404,Cookie=guest.cookie)
        guest.api("invite", 403, calendar="home", role="editor")
        guest.api("feed", 403, calendar=new)
        device = guest.api("device", title="Phone")["token"]
        auth = basic("guest", device)
        request("/caldav/calendars/guest/home/",403,"PROPPATCH",b'<propertyupdate xmlns="DAV:"/>',Authorization=auth)
        own = home.replace("/owner/", "/guest/")
        request(home, 404, Authorization=auth)
        request(second.replace("/owner/", "/guest/"), 404, Authorization=auth)
        request(own, 200, Authorization=auth)
        request(own, 403, "DELETE", Authorization=auth)
        request(own, 403, "PUT", event, Authorization=auth)
        url = "/feed/" + guest.api("feed", calendar="home")["token"] + "/calendar.ics"
        assert request(url)[0].count(b"BEGIN:VEVENT") == 1
        owner.api("role", calendar="home", login="guest", role="editor")
        request(own, 204, "PUT", event.replace(b"Test", b"Change"), Authorization=auth)
        assert b"Change" in request(home, Authorization=root)[0]
        assert request(second, Authorization=root)[0] == event
        owner.api("block", calendar="home", login="guest")
        request(own, 404, Authorization=auth)
        request(url, 404)
        assert guest.api()["calendars"] == []
        owner.api("unblock", calendar="home", login="guest")
        request(own, 200, Authorization=auth)
        request(url, 404)
        guest.api("revoke-device", id=guest.api()["devices"][0]["id"])
        request(own, 401, Authorization=auth)
        guest.api("managed",403,calendar="home",login="kid")
        owner.api("managed",calendar="home",login="kid")
        owner.api("role",403,calendar="home",login="kid",role="editor")
        other.api("login",401,login="kid",password=password)
        claim=owner.api("issue",calendar="home",login="kid")["token"]
        device=other.api("claim",token=claim)
        assert device["login"]=="kid" and not other.api()["login"]
        other.api("claim",410,token=claim)
        managed=basic("kid",device["token"])
        kidhome=home.replace("/owner/","/kid/")
        request(kidhome,Authorization=managed)
        request(kidhome,403,"DELETE",Authorization=managed)
        owner.api("disconnect",calendar="home",login="kid")
        request(kidhome,401,Authorization=managed)
        owner.api("remove",calendar="home",login="kid")
        collective=owner.api("household",calendar=new)["token"]
        guest.api("join",token=collective)
        other.api("join",token=collective,login="jules",password=password)
        assert other.api()["calendars"][0]["role"]=="editor"
        owner.api("household",calendar=new)
        Client().api("join",410,token=collective)
        snapshot=str(Path(tmp)/"backup.db")
        backup=["zig-out/bin/qualendar","backup",snapshot]
        env={**os.environ,"QUALENDAR_DB":db}
        subprocess.run(backup,env=env,check=True)
        assert subprocess.run(backup,env=env,stderr=subprocess.DEVNULL).returncode!=0
        with sqlite3.connect(snapshot) as snap:
            assert snap.execute("PRAGMA integrity_check").fetchone()==("ok",)
            assert snap.execute("SELECT count(*) FROM events").fetchone()==(2,)
        subprocess.run(["zig-out/bin/qualendar","reset-password","jules"],
                       env={**env,"QUALENDAR_NEW_PASSWORD":"new-local-password"},check=True)
        assert not other.api()["login"]
        other.api("login",login="jules",password="new-local-password")
        # A partial upload must not block other requests or outlive revocation.
        token = guest.api("device", title="Second phone")["token"]
        with socket.create_connection(("127.0.0.1",port),timeout=5) as sock:
            headers = (f"PUT {own} HTTP/1.1\r\nHost: localhost\r\nAuthorization: {basic('guest',token)}\r\n"
                       f"Content-Length: {len(event)}\r\nExpect: 100-continue\r\n\r\n")
            sock.sendall(headers.encode())
            assert b"100 Continue" in sock.recv(4096)
            owner.api("block",calendar="home",login="guest")
            sock.sendall(event)
            assert b"403" in sock.recv(4096)
        # Only one conditional write can consume the current ETag.
        def compete(_):
            c=http.client.HTTPConnection("127.0.0.1",port,timeout=5)
            try:
                c.request("PUT",home,event,{"Authorization":root,"If-Match":'"8"'})
                return c.getresponse().status
            finally:
                c.close()
        with ThreadPoolExecutor(max_workers=4) as pool:
            assert sorted(pool.map(compete,range(4)))==[204,412,412,412]
        guest.api("logout")
        assert not guest.api()["login"]
        owner.api("password", current=password, password="another-test-password")
        request(home, 401, Authorization=root)
        other.api("login", login="owner", password="another-test-password")
    finally:
        proc.terminate()
        proc.wait(timeout=5)
        print(proc.stderr.read().decode())
print("Migration, accounts, sharing, multi-calendar DAV and subscriptions passed")

# Upgrade a populated v3 database without replacing devices or sessions.
with tempfile.TemporaryDirectory() as tmp:
    db = str(Path(tmp) / "v3.db")
    with sqlite3.connect(db) as conn:
        for file in ("schema.sql", "households.sql", "accounts.sql"):
            conn.executescript((Path("src") / file).read_text())
        conn.execute("INSERT INTO users(login,password) VALUES('alex','!')")
        conn.execute("INSERT INTO devices(id,login,label,hash) VALUES('d','alex','Existing','example')")
        conn.execute("INSERT INTO sessions VALUES('test','alex',unixepoch()+60)")
    proc = subprocess.Popen(["zig-out/bin/qualendar"], stderr=subprocess.PIPE, env={
        **os.environ, "QUALENDAR_DB": db, "QUALENDAR_PORT": "0"})
    try:
        assert b"/caldav" in proc.stderr.readline()
        with sqlite3.connect(db) as conn:
            assert conn.execute("PRAGMA user_version").fetchone() == (5,)
            assert conn.execute("SELECT label FROM devices").fetchone() == ("Existing",)
            assert conn.execute("SELECT login FROM sessions").fetchone() == ("alex",)
            assert not conn.execute("PRAGMA foreign_key_check").fetchall()
    finally:
        proc.terminate()
        proc.wait(timeout=5)

# All mail in this suite stays on loopback, even if the host has configured SMTP.
messages = queue.Queue()


class Relay(socketserver.StreamRequestHandler):
    def handle(self):
        self.wfile.write(b"220 localhost SMTP\r\n")
        while line := self.rfile.readline():
            if line.startswith(b"DATA"):
                self.wfile.write(b"354 Send\r\n")
                chunks = []
                while (chunk := self.rfile.readline()) and chunk != b".\r\n":
                    chunks.append(chunk)
                messages.put(b"".join(chunks).decode())
            elif line.startswith(b"QUIT"):
                self.wfile.write(b"221 Closing\r\n")
                return
            self.wfile.write(b"250 ok\r\n")


def mail_parts(raw):
    message = Parser(policy=policy.default).parsestr(raw)
    assert message["To"] == "alex@example.org"
    assert message.get_content_type() == "multipart/alternative"
    plain, rich = message.iter_parts()
    assert plain.get_content_type() == "text/plain" and rich.get_content_type() == "text/html"
    assert not any(part.defects for part in message.walk())
    assert rich.get_content().endswith("</html>")
    return plain.get_content(), rich.get_content()


def link(kind, setup=False):
    plain, rich = mail_parts(messages.get(timeout=4))
    match = re.search(r"https://calendar[.]example[.]org/#" + kind + r"=([a-f0-9]{48})(?:&setup=1)?", plain)
    assert match and match[0].endswith("&setup=1") == setup
    urls = re.findall(r'href="([^"]+)"', rich)
    assert len(urls) == 1 and html.unescape(urls[0]) == match[0]
    assert ("&amp;setup=1" in rich) == setup
    assert "background:#ff96b2" in rich and "<img" not in rich
    expiry = "one hour" if kind == "reset" else "24 hours"
    assert expiry in plain and expiry in rich
    assert ("Complete signup" if setup else "Verify email" if kind == "verify" else "Choose a new password") in rich
    return match[1]


with tempfile.TemporaryDirectory() as tmp, socketserver.ThreadingTCPServer(("127.0.0.1",0),Relay) as relay:
    threading.Thread(target=relay.serve_forever,daemon=True).start()
    proc = subprocess.Popen(["zig-out/bin/qualendar"],stderr=subprocess.PIPE,env={
        "QUALENDAR_USER_QUOTA_BYTES":"4096","QUALENDAR_DB":tmp+"/accounts.db","QUALENDAR_PASSWORD":password,"QUALENDAR_PORT":"0",
        "QUALENDAR_SMTP_URL":f"smtp://127.0.0.1:{relay.server_address[1]}","QUALENDAR_SIGNUP":"1",
        "QUALENDAR_URL":"https://calendar.example.org","QUALENDAR_FROM":"noreply@example.org"})
    try:
        port=int(re.search(rb":(\d+)/caldav",proc.stderr.readline())[1])
        owner, guest = Client(),Client()
        owner.api("login",login="owner",password=password)
        assert owner.api()["admin"] and owner.api()["mail"]
        assert len(owner.api("admin")["users"]) == 1
        assert guest.api()["signup"]
        guest.api("register",login="alex",email="alex@example.org",display="Alex")
        verify=link("verify", setup=True)
        guest.api("login",401,login="alex",password=password)
        guest.api("verify",token=verify,password=password)
        guest.api("verify",410,token=verify,password=password)
        guest.api("login",login="alex@example.org",password=password)
        assert guest.api()["verified"]
        guest.api("admin",403)
        guest.api("admin/delete-user",403,login="owner")
        owner.api("admin/delete-user",403,login="owner")
        fields=dict(display="Alex",email="alex@example.org",login="alex")
        owner.api("admin/edit",admin=True,**fields)
        assert len(guest.api("admin")["users"])==2
        guest.api("admin/edit",403,admin=False,**fields)
        owner.api("admin/edit",admin=False,**fields)
        guest.api("admin",403)
        invitation=owner.api("invite",calendar="home",role="editor")["token"]
        invite_id=owner.api()["calendars"][0]["invites"][0]["id"]
        next_key=owner.api("rotate-invite",calendar="home",id=invite_id)["token"]
        guest.api("join",410,token=invitation)
        guest.api("join",token=next_key)
        guest.api("notifications",calendar="home",enabled=True)
        root=basic("owner",password)
        home="/caldav/calendars/owner/home/"
        request(home+"one.ics",201,"PUT",event,Authorization=root)
        body=messages.get(timeout=4)
        plain, rich = mail_parts(body)
        for part in (plain, rich):
            assert "Test" in part and "January 1, 2027 · 2:00 PM UTC" in part
        assert "background:#fff7ef" in rich and "<img" not in rich
        request(home+"one.ics",204,"PUT",event,Authorization=root)
        longer=event.replace(b"Test", b"x"*3000)
        request(home+"one.ics",204,"PUT",longer,Authorization=root)
        request(home+"big.ics",507,"PUT",longer.replace(b"meeting",b"large"),Authorization=root)
        request(home+"one.ics",204,"PUT",event,Authorization=root)
        old=guest.api("device",title="Phone")["token"]
        device_id=guest.api()["devices"][0]["id"]
        rotated=guest.api("rotate-device",id=device_id)["token"]
        shared=home.replace("owner","alex")
        request(shared+"one.ics",401,Authorization=basic("alex",old))
        request(shared+"two.ics",201,"PUT",event.replace(b"meeting",b"two"),Authorization=basic("alex",rotated))
        owner.api("admin/block",422,calendar="home",login="owner")
        owner.api("admin/block",calendar="home",login="alex")
        request(home+"three.ics",201,"PUT",event.replace(b"meeting",b"three"),Authorization=root)
        assert messages.empty()
        owner.api("admin/unblock",calendar="home",login="alex")
        guest.api("forgot",email="alex@example.org")
        reset=link("reset")
        with sqlite3.connect(tmp+"/accounts.db") as conn:
            conn.execute("UPDATE email_tokens SET expires=0 WHERE purpose='reset'")
        guest.api("reset",410,token=reset,password=password)
        pending=guest.api("pairing", title="Before reset")["token"]
        guest.api("forgot",email="alex@example.org")
        reset=link("reset")
        guest.api("reset",token=reset,password="replacement-password",enabled=True)
        request(shared+"one.ics",401,Authorization=basic("alex",rotated))
        guest.api("pair",410,token=pending)
        guest.api("reset",410,token=reset,password=password)
        assert not guest.api()["login"]
        guest.api("login",login="alex",password="replacement-password")
        rotated=guest.api("device",title="After reset")["token"]
        request(shared+"one.ics",Authorization=basic("alex",rotated))
        pending=guest.api("pairing", title="Before revoke")["token"]
        guest.api("revoke-all")
        guest.api("pair",410,token=pending)
        request(shared+"one.ics",401,Authorization=basic("alex",rotated))
        key=guest.api("create",title="Second")["id"]
        owner.api("admin/rename",calendar=key,title="New name")
        assert guest.api()["calendars"][-1]["title"]=="New name"
        owner.api("admin/force-change",login="alex")
        guest.api("login",login="alex",password="replacement-password")
        assert guest.api()=={"login":"alex","mustChange":1}
        guest.api("device",403,title="Forbidden")
        guest.api("pairing",403,title="Forbidden")
        guest.api("password",current="replacement-password",password=password)
        invite=guest.api("invite",calendar=key,role="editor")["token"]
        owner.api("join",token=invite)
        owner.api("admin/delete-user",422,login="alex")
        owner.api("admin/promote",calendar=key,login="owner")
        relay.shutdown()
        relay.server_close()
        request(home+"four.ics",201,"PUT",event.replace(b"meeting",b"four"),Authorization=root)
        owner.api("admin/delete-user",login="alex")
        assert not guest.api()["login"]
        owner.api("admin/delete-calendar",calendar=key)
        assert len(owner.api("admin")["calendars"])==1
    finally:
        proc.terminate()
        proc.wait(timeout=5)
        print(proc.stderr.read().decode())
print("Local SMTP, signup, recovery, notifications, device rotation and admin controls passed")

# A restricted SMTP deployment must never forward another user's mail to the tester.
with tempfile.TemporaryDirectory() as tmp, socketserver.ThreadingTCPServer(("127.0.0.1",0),Relay) as relay:
    threading.Thread(target=relay.serve_forever,daemon=True).start()
    db = tmp + "/restricted.db"
    env = dict(QUALENDAR_DB=db, QUALENDAR_PORT="0", QUALENDAR_PASSWORD=password,
               QUALENDAR_FROM="calendar@example.org", QUALENDAR_URL="https://calendar.example.org",
               QUALENDAR_SMTP_URL=f"smtp://127.0.0.1:{relay.server_address[1]}")
    for invalid in ("", "a@example.org,b@example.org"):
        result = subprocess.run(["zig-out/bin/qualendar"],capture_output=True,timeout=5,
                                env=dict(env, QUALENDAR_SMTP_ONLY_TO=invalid))
        assert result.returncode and b"InvalidMailRecipient" in result.stderr
    proc = subprocess.Popen(["zig-out/bin/qualendar"], stderr=subprocess.PIPE,
                            env=dict(env, QUALENDAR_SMTP_ONLY_TO="alex@example.org"))
    try:
        port = int(re.search(rb":(\d+)/caldav",proc.stderr.readline())[1])
        with sqlite3.connect(db) as conn:
            for login in ("other", "alex", "pending"):
                conn.execute("INSERT INTO users(login,email,password,verified) VALUES(?,?,'!',?)",
                             (login,login+"@example.org",int(login!="pending")))
                conn.execute("INSERT INTO members(calendar,login,role,notify) VALUES('home',?,'editor',1)",(login,))
        client = Client()
        client.api("forgot", email="other@example.org")
        client.api("resend", email="pending@example.org")
        with sqlite3.connect(db) as conn:
            conn.execute("UPDATE users SET verified=0 WHERE login='alex'")
        client.api("resend", email="alex@example.org")
        client.api("verify", token=link("verify"))
        client.api("forgot", email="alex@example.org")
        assert link("reset")
        with sqlite3.connect(db) as conn:
            conn.execute("UPDATE users SET display='Alex & Jamie' WHERE login='owner'")
        special = event.replace(b"DTSTART:20270101T140000Z",b"DTSTART;VALUE=DATE:20270101").replace(
            b"SUMMARY:Test", "SUMMARY;LANGUAGE=en:Café & <img>\\, lun\r\n ch".encode())
        request("/caldav/calendars/owner/home/sample.ics",201,"PUT",special,Authorization=basic("owner",password))
        body = messages.get(timeout=4)
        plain, rich = mail_parts(body)
        assert "Café & <img>, lunch" in plain and "Alex & Jamie" in plain
        assert "Café &amp; &lt;img&gt;, lunch" in rich and "Alex &amp; Jamie" in rich
        assert "January 1, 2027 · All day" in rich and "<img" not in rich
        proc.terminate()
        proc.wait(timeout=5)
        with sqlite3.connect(db) as conn:
            assert conn.execute("SELECT login FROM email_tokens").fetchall()==[("alex",)]
        assert messages.empty()
    finally:
        proc.terminate()
        proc.wait(timeout=5)
        relay.shutdown()
print("Restricted SMTP recipients and account tokens passed")
