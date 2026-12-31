"""Disposable local Docker smoke workload. Run after building qualendar:household."""
import base64
import http.client
import os
import secrets
import statistics
import subprocess
import time


def docker(*args):
    return subprocess.check_output(["docker", *args], text=True).strip()


def memory(label):
    print(label, docker("exec", container, "grep", "-E", "^Vm(RSS|HWM):", "/proc/1/status"))


def request(method, name, body, status):
    connection = http.client.HTTPConnection("127.0.0.1", port, timeout=10)
    try:
        connection.request(method, "/caldav/calendars/owner/home/" + name, body, headers)
        response = connection.getresponse()
        assert response.status == status, response.status
        return response.read()
    finally:
        connection.close()


password = secrets.token_hex(24)
os.environ["QUALENDAR_PASSWORD"] = password
headers = {"Authorization": "Basic " + base64.b64encode(("owner:" + password).encode()).decode()}
container = docker("run", "--rm", "-d", "--memory=64m", "--memory-swap=64m", "--cpus=1",
                   "-p", "127.0.0.1::8080", "-e", "QUALENDAR_PASSWORD", "-e", "QUALENDAR_USER_QUOTA_BYTES=104857600", os.getenv("IMAGE", "qualendar:household"))
try:
    port = int(docker("port", container, "8080/tcp").split(":")[-1])
    memory("Idle")
    for i in range(1000):
        event = ("BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VEVENT\r\n"
                 f"UID:{i}\r\nDTSTART:20270101T120000Z\r\nSUMMARY:Meeting {i}\r\n"
                 "END:VEVENT\r\nEND:VCALENDAR\r\n")
        request("PUT", f"{i}.ics", event, 201)
    memory("After 1,000 writes")
    report = ("<sync-collection xmlns='DAV:'><sync-token/><sync-level>1</sync-level>"
              "<prop><getetag/><calendar-data xmlns='urn:ietf:params:xml:ns:caldav'/></prop></sync-collection>")
    times = []
    for _ in range(20):
        start = time.perf_counter()
        result = request("REPORT", "", report, 207)
        times.append(1000 * (time.perf_counter() - start))
        assert result.count(b"BEGIN:VEVENT") == 1000
    print(f"Full sync, {len(result)} bytes, median of 20: {statistics.median(times):.2f} ms")
    memory("After 20 full syncs")
    # Full sync larger than the memory limit, with folded description lines.
    large = "DESCRIPTION:large\r\n" + (" " + "x" * 70 + "\r\n") * 11000
    for i in range(100):
        item = event.replace("UID:999", f"UID:large-{i}").replace("END:VEVENT", large + "END:VEVENT")
        request("PUT", f"large-{i}.ics", item, 201)
    connection = http.client.HTTPConnection("127.0.0.1", port, timeout=30)
    connection.request("REPORT", "/caldav/calendars/owner/home/", report, headers)
    response = connection.getresponse()
    assert response.status == 207
    total = 0
    while chunk := response.read(65536):
        total += len(chunk)
    connection.close()
    assert total > 80_000_000
    memory(f"After streaming {total:,} bytes")
finally:
    docker("stop", "-t", "2", container)
