"""Guided, disposable loopback check for Calendar on macOS. No access to local calendars."""
import base64
from datetime import datetime, timedelta, timezone
import http.client
import os
import secrets
import subprocess
import time
from xml.etree import ElementTree as ET

HOME = "/caldav/calendars/owner/home/"
IMAGE = "qualendar:household"


def docker(*args, **kwargs):
    return subprocess.check_output(["docker", *args], text=True, **kwargs).strip()


def check(port, password):
    auth = base64.b64encode(("owner:" + password).encode()).decode()

    def request(method, path, expected, body=None, **headers):
        conn = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
        try:
            headers["Authorization"] = "Basic " + auth
            conn.request(method, path, body, headers)
            reply = conn.getresponse()
            result = reply.read()
            if reply.status != expected:
                raise RuntimeError(f"{method} returned {reply.status}, expected {expected}")
            return result, reply.getheader("ETag")
        finally:
            conn.close()

    def wait(message, predicate):
        print(message, flush=True)
        deadline = time.monotonic() + 600
        while time.monotonic() < deadline:
            xml = """<c:calendar-query xmlns:c="urn:ietf:params:xml:ns:caldav" xmlns:d="DAV:">
              <d:prop><c:calendar-data/></d:prop>
              <c:filter><c:comp-filter name="VCALENDAR"><c:comp-filter name="VEVENT"/></c:comp-filter></c:filter>
              </c:calendar-query>"""
            tree = ET.fromstring(request("REPORT", HOME, 207, xml)[0])
            events = {row.findtext("{DAV:}href"): row.findtext(".//{urn:ietf:params:xml:ns:caldav}calendar-data")
                      for row in tree.findall("{DAV:}response")}
            if predicate(events):
                return
            time.sleep(1)
        raise TimeoutError(message)

    now = datetime.now(timezone.utc)
    start = (now + timedelta(minutes=30)).replace(second=0, microsecond=0)
    end = start + timedelta(minutes=30)
    event = ("BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//Qualendar//Test//EN\r\nBEGIN:VEVENT\r\n"
             f"UID:{secrets.token_hex(16)}\r\nDTSTAMP:{now:%Y%m%dT%H%M%SZ}\r\n"
             f"DTSTART:{start:%Y%m%dT%H%M%SZ}\r\nDTEND:{end:%Y%m%dT%H%M%SZ}\r\n"
             "SUMMARY:Qualendar test\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n")
    path = HOME + "probe.ics"
    request("PUT", path, 201, event, **{"Content-Type": "text/calendar"})
    print(f"""Use a disposable macOS user. In Calendar, add an Other CalDAV account, Advanced.
Server 127.0.0.1   Path /caldav/   Port {port}   SSL off   Kerberos off
Username owner   Temporary password {password}
Use only this account's Home calendar. The test starts at {start.astimezone():%Y-%m-%d %H:%M %Z}.""")
    wait("Rename 'Qualendar test' to 'Mac edit'.", lambda events: "SUMMARY:Mac edit" in events.get(path, ""))
    data, tag = request("GET", path, 200)
    request("PUT", path, 204, data.replace(b"SUMMARY:Mac edit", b"SUMMARY:Server edit"),
            **{"If-Match": tag, "Content-Type": "text/calendar"})
    wait("Refresh Calendar. When 'Server edit' appears, delete that event.", lambda events: path not in events)
    wait("Create 'Mac create' in the test Home calendar.",
         lambda events: any("SUMMARY:Mac create" in data for data in events.values()))
    print("Round trip complete. Remove the temporary account in Calendar.")


if __name__ == "__main__":
    password = secrets.token_urlsafe(24)
    container = docker("run", "--rm", "-d", "-p", "127.0.0.1::8080", "-e", "QUALENDAR_PASSWORD",
                       IMAGE, env={**os.environ, "QUALENDAR_PASSWORD": password})
    try:
        port = int(docker("port", container, "8080/tcp").split(":")[-1])
        check(port, password)
    finally:
        docker("stop", "-t", "1", container)
