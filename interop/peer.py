"""An independent HTTP client verifies each Thunderbird change before it proceeds."""
import base64
import http.client
from pathlib import Path
import time

event = ("BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//Qualendar//EN\r\n"
         "BEGIN:VEVENT\r\nUID:external\r\nDTSTAMP:20270101T000000Z\r\n"
         "DTSTART:20270401T120000Z\r\nSUMMARY:Remote event\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n")


def call(method, name, status, body=None):
    conn = http.client.HTTPConnection("127.0.0.1", 8080, timeout=3)
    try:
        auth = base64.b64encode(b"owner:disposable-test-only").decode()
        conn.request(method, f"/caldav/calendars/owner/home/{name}.ics", body,
                     {"Authorization": "Basic " + auth})
        response = conn.getresponse()
        assert response.status == status, (name, response.status)
        return response.read().decode()
    finally:
        conn.close()


def wait(step):
    for _ in range(600):
        if f"QUALENDAR {step}" in Path("/tmp/log").read_text():
            return
        time.sleep(0.05)
    raise TimeoutError(step)


call("PUT", "external", 201, event)
for step in ("created", "updated"):
    wait(step)
    assert f"SUMMARY:{step.title()} by Thunderbird" in call("GET", "thunderbird", 200)
    Path("/tmp/" + step).touch()
wait("deleted")
call("GET", "thunderbird", 404)
call("PUT", "external", 204, event.replace("Remote event", "Remote edit"))
Path("/tmp/deleted").touch()
wait("refreshed")
call("DELETE", "external", 204)
Path("/tmp/refreshed").touch()
