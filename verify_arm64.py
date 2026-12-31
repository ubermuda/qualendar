"""Exercise the real Compose configuration on a native ARM64 Docker engine."""
import base64
import http.client
import os
from pathlib import Path
import secrets
import subprocess
import tempfile

root = Path(__file__).resolve().parent
image = "qualendar:arm64-test"
project = "qualendar-arm64-" + secrets.token_hex(8)
env = {k: v for k, v in os.environ.items() if not k.startswith(("QUALENDAR_", "COMPOSE_"))}
env["QUALENDAR_PORT"] = "0"


def docker(*args):
    return subprocess.check_output(["docker", *args], cwd=root, env=env, text=True).strip()


def check():
    arch = docker("info", "--format", "{{.OSType}}/{{.Architecture}}")
    if arch not in ("linux/aarch64", "linux/arm64"):
        raise SystemExit("This check requires a native Linux ARM64 Docker engine.")
    docker("build", "--platform", "linux/arm64", "-t", image, ".")
    assert docker("image", "inspect", image, "--format", "{{.Os}}/{{.Architecture}}") == "linux/arm64"
    with tempfile.TemporaryDirectory() as tmp:
        override = Path(tmp) / "arm64.yaml"
        override.write_text(f"services:\n  qualendar:\n    image: {image}\n    platform: linux/arm64\n")
        def compose(*args):
            return docker("compose", "--env-file", os.devnull, "-p", project,
                          "-f", "compose.yaml", "-f", str(override), *args)

        def start():
            compose("up", "--no-build", "--force-recreate", "--wait", "--wait-timeout", "60")
            cid = compose("ps", "-q", "qualendar")
            assert docker("exec", cid, "uname", "-m") == "aarch64"
            assert docker("exec", cid, "id", "-u") == "65532"
            settings = "{{.HostConfig.ReadonlyRootfs}} {{.HostConfig.Memory}} {{.HostConfig.MemorySwap}}"
            assert docker("inspect", cid, "--format", settings) == "true 67108864 67108864"
            ip, port = compose("port", "qualendar", "8080").rsplit(":", 1)
            assert ip == "127.0.0.1"
            return int(port)

        password = secrets.token_hex(24)
        auth = base64.b64encode(("owner:" + password).encode()).decode()
        path = "/caldav/calendars/owner/home/arm.ics"
        event = (b"BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VEVENT\r\nUID:arm\r\n"
                 b"DTSTART:20280101T090000Z\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n")

        def request(port, method, status, data=None):
            conn = http.client.HTTPConnection("127.0.0.1", port, timeout=10)
            try:
                conn.request(method, path, data, {"Authorization": "Basic " + auth})
                response = conn.getresponse()
                assert response.status == status, (method, response.status)
                return response.getheader("ETag"), response.read()
            finally:
                conn.close()

        try:
            env["QUALENDAR_PASSWORD"] = password
            tag, _ = request(start(), "PUT", 201, event)
            assert tag
            compose("exec", "-T", "qualendar", "qualendar", "backup", "/data/backup.db")
            del env["QUALENDAR_PASSWORD"]
            port = start()
            assert request(port, "GET", 200) == (tag, event)
            compose("exec", "-T", "qualendar", "test", "-s", "/data/backup.db")
            request(port, "DELETE", 204)
            print("Native ARM64 Compose, 64 MiB, backup and persistent CalDAV read/write passed")
        finally:
            compose("down", "--volumes", "--timeout", "2")


if __name__ == "__main__":
    check()
