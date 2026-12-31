"""Verify export and import using an isolated PostgreSQL container."""
from pathlib import Path
import secrets
import base64
import http.client
import json
import os
import sqlite3
import subprocess
import sys
import tempfile
import time

here = Path(__file__).resolve().parent
schema = r"""
CREATE TABLE users(id uuid,caldav_handle text,managed_by_calendar_id uuid, full_name text, email text, email_verified_at timestamp, roles json);
CREATE TABLE calendar(id uuid,name text);
CREATE TABLE calendar_member(calendar_id uuid,user_id uuid,role text,blocked_at timestamp, notify_on_new_events boolean default true);
CREATE TABLE dav_calendarinstances(calendarid integer,principaluri text,access smallint);
CREATE TABLE dav_calendarobjects(id integer,calendarid integer,uri text,calendardata text,uid text);
INSERT INTO calendar VALUES(gen_random_uuid(),'My family');
INSERT INTO users VALUES(gen_random_uuid(),'alex',null,'Alex','alex@example.org',now(),'["ROLE_ADMIN"]');
INSERT INTO users SELECT gen_random_uuid(),'kid',id FROM calendar;
INSERT INTO calendar_member SELECT c.id,u.id,CASE WHEN u.caldav_handle='alex' THEN 'admin' ELSE 'member' END,NULL FROM users u CROSS JOIN calendar c;
INSERT INTO dav_calendarinstances SELECT 1,'principals/'||id,1 FROM calendar;
INSERT INTO dav_calendarobjects VALUES(1,1,'event.ics',E'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VEVENT\r\nUID:item\r\nDTSTART:20280101T120000Z\r\nSUMMARY:Café\\, lunch\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n','item');
"""
container = subprocess.check_output(["docker","run","--rm","--network","none","-d","-e",
                                     "POSTGRES_PASSWORD="+secrets.token_hex(24),"postgres:16-alpine"],text=True).strip()
try:
    for _ in range(120):
        if not subprocess.run(["docker","exec",container,"pg_isready","-h","127.0.0.1","-U","postgres"],
                              stdout=subprocess.DEVNULL).returncode:
            break
        time.sleep(0.3)
    pg = ["docker","exec","-i",container,"psql","-XqAt","-v","ON_ERROR_STOP=1","-U","postgres"]
    subprocess.run(pg,input=schema.encode(),check=True)
    data = subprocess.check_output(pg,input=(here/"export.sql").read_bytes())
finally:
    subprocess.run(["docker","stop",container],check=True,stdout=subprocess.DEVNULL)

with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp)/"data.db"
    cmd = [sys.executable,str(here/"import.py"),str(path)]
    assert subprocess.run(cmd,input=data.splitlines(keepends=True)[0],stderr=subprocess.DEVNULL).returncode != 0
    assert not path.exists()
    subprocess.run(cmd,input=data,check=True)
    assert subprocess.run(cmd,input=data,stderr=subprocess.DEVNULL).returncode != 0
    with sqlite3.connect(path) as db:
        assert db.execute("SELECT display,email,verified,admin,notify FROM users JOIN members USING(login) WHERE login='alex'").fetchone()==("Alex","alex@example.org",1,1,1)
        assert db.execute("SELECT bytes FROM usage_bytes").fetchone()==db.execute("SELECT length(CAST(data AS BLOB)) FROM events").fetchone()
        assert sorted(db.execute("SELECT login,role FROM members")) == [("alex","owner"),("kid","reader")]
        assert "Café\\, lunch\r\n" in db.execute("SELECT data FROM events").fetchone()[0]
        assert db.execute("SELECT count(*) FROM devices").fetchone()[0] == 0
    # Exercise the same image and recovery command used after a real import.
    password = secrets.token_hex(20)
    image = "qualendar:household"
    volume = "qualendar-import-" + secrets.token_hex(10)
    mount = volume + ":/data"
    subprocess.run(["docker","volume","create",volume],check=True,stdout=subprocess.DEVNULL)
    try:
        subprocess.run(["docker","run","--rm","--network","none","-i","-v",mount,
                        "--entrypoint","sh",image,"-ec","cat > /data/qualendar.db"],
                       input=path.read_bytes(),check=True)
        subprocess.run(["docker","run","--rm","--network","none","-v",mount,
                        "-e","QUALENDAR_NEW_PASSWORD",image,"reset-password","alex"],
                       env={**os.environ,"QUALENDAR_NEW_PASSWORD":password},check=True)
        cid = subprocess.check_output(["docker","run","--rm","-d","-p","127.0.0.1::8080",
                                       "-v",mount,image],text=True).strip()
        try:
            port = int(subprocess.check_output(["docker","port",cid,"8080/tcp"],text=True).split(":")[-1])
            def api(op, fields, cookie=""):
                c = http.client.HTTPConnection("127.0.0.1",port,timeout=5)
                c.request("POST","/api/"+op,json.dumps(fields),{"Cookie":cookie,"X-Qualendar":"1"})
                r=c.getresponse()
                assert r.status==200, r.status
                return r.getheader("Set-Cookie"),json.loads(r.read())
            session,_=api("login",{"login":"alex","password":password})
            _,device=api("device",{"title":"Import check"},session.split(";")[0])
            auth=base64.b64encode(("alex:"+device["token"]).encode()).decode()
            calendar = db.execute("SELECT id FROM calendars").fetchone()[0]
            c=http.client.HTTPConnection("127.0.0.1",port,timeout=5)
            c.request("GET",f"/caldav/calendars/alex/{calendar}/event.ics",headers={"Authorization":"Basic "+auth})
            r=c.getresponse()
            assert r.status==200 and r.read().decode()==db.execute("SELECT data FROM events").fetchone()[0]
        finally:
            subprocess.run(["docker","stop","-t","1",cid],check=True,stdout=subprocess.DEVNULL)
    finally:
        for _ in range(40):
            cleanup = subprocess.run(["docker","volume","rm",volume],capture_output=True)
            if cleanup.returncode == 0 or b"volume is in use" not in cleanup.stderr:
                break
            time.sleep(0.25)
        cleanup.check_returncode()
print("PostgreSQL migration and CalDAV readback passed")
