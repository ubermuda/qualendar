# Qualendar

Share calendars with your family or team and keep using the calendar apps
you already have. Qualendar is a self-hosted CalDAV server written in Zig.
A small Preact interface handles invitations, permissions and devices.
Your events live in SQLite on your own disk.

[Hosted service](https://qualendar.app) · [Client setup](https://qualendar.app/docs) · [Self-hosting](#local-start) · [Contributing](CONTRIBUTING.md)

<p>
  <img src="screenshots/home.png" width="72%" alt="Desktop view of a family calendar with two members and sharing controls">
  <img src="screenshots/mobile-dark.png" width="24%" alt="Read-only member’s view of the same calendar on a phone in dark mode">
</p>

| Client | How to connect |
| --- | --- |
| Apple Calendar, Thunderbird, Fastmail | Open **Devices**, add a device and use its CalDAV credentials. |
| Google Calendar, Outlook | Create a read-only subscription link on the calendar and subscribe by URL. |

Use a calendar app to create and edit events. Each device can sync all the
calendars its account can access. Owners can grant edit or read-only access,
revoke individual devices and replace subscription links. Invitations work
without SMTP. Email verification, recovery, notifications and public signup
are optional.

## Footprint

One container runs the server and serves the UI. Compose limits it to 64 MiB.
On a local ARM64 Docker engine with one CPU and swap disabled, the server
used about 12 MiB RSS idle, 13 MiB after 20 full syncs of 1,000 synthetic
events and 16 MiB after streaming 85 MB. Peak RSS including startup was
30 MiB. Run `python3 measure.py` after building to measure your own host.

## Local start

With Docker Compose and OpenSSL installed, clone the project and enter its directory.

```sh
git clone https://github.com/ubermuda/qualendar.git
cd qualendar
```

From the repository root, generate a one-time setup key for an empty volume.

```sh
export QUALENDAR_SETUP_KEY="$(openssl rand -hex 24)"
printf '%s\n' "$QUALENDAR_SETUP_KEY"
docker compose up --build --wait
```

Open [Qualendar](http://127.0.0.1:8080/) and enter the key. Choose your
administrator username, password and first calendar name. The setup form
disappears after the first account is created. Remove the key from the
container environment after setup.

```sh
unset QUALENDAR_SETUP_KEY
docker compose up --force-recreate --wait
```

### Prebuilt images

For a tagged release, use the multi-platform image on AMD64 or ARM64.
Keep the same Compose file and setup key procedure. Replace the build and
image lines in the `qualendar` service with the following line, then run
`docker compose up --wait` without `--build`.

```yaml
    image: ghcr.io/ubermuda/qualendar/server:1.0.2
```

### Configuration

For unattended initialization, set `QUALENDAR_PASSWORD` instead of
`QUALENDAR_SETUP_KEY`. Use a randomly generated value at least 16 characters
long. This creates the account `owner`, calendar Home and an initial CalDAV
credential with the same password. Change the password under My account to
revoke that credential. Unset `QUALENDAR_PASSWORD` and recreate the container.
Both initialization options apply only to fresh databases.

The Compose project binds to loopback. Set `QUALENDAR_PORT` before startup to
use another host port. Data lives in the project's named volume mounted at
`/data`. Keep the database on local storage. The image runs as UID/GID 65532.

For other devices, put a TLS reverse proxy on the same host and use the
external HTTPS address in your browser before generating links. Forward the
whole origin including `/.well-known/caldav` and all DAV methods. Set
`QUALENDAR_SECURE_COOKIE=1` when serving over HTTPS. Disable access logging
of subscription URLs and Authorization headers. The server sees the proxy
as a single IP for failure throttling. Avoid exposing the development build
directly to the internet.

## Administration and email

The first owner can search accounts and calendars under Administration,
grant site access to other administrators, require a password change and
manage memberships. Site administration is separate from calendar ownership.
To grant access from the host, run
`docker compose exec -T qualendar qualendar make-admin ACCOUNT_HANDLE`.

Mail and public signup are disabled by default. To enable mail, set the
following variables in the Compose environment and recreate the container.
Keep credentials outside version control.

| Variable | Example or meaning |
| --- | --- |
| `QUALENDAR_URL` | Public HTTPS origin, e.g. `https://calendar.example.org` |
| `QUALENDAR_FROM` | Sender address, e.g. `calendar@example.org` |
| `QUALENDAR_SMTP_URL` | `smtps://smtp.example.org:465` or `smtp://smtp.example.org:587` with STARTTLS |
| `QUALENDAR_SMTP_ONLY_TO` | Optional exact recipient address for testing. Other mail is suppressed, including recovery and verification. Empty or invalid values prevent SMTP startup. |
| `QUALENDAR_SMTP_USER`, `QUALENDAR_SMTP_PASSWORD` | Optional relay credentials |
| `QUALENDAR_SIGNUP` | Set to `1` to allow public registration with email verification |

Verification links last 24 hours and password reset links last one hour.
Members with verified addresses can opt into new event emails per calendar.
Messages include the event summary. Authors and blocked members are excluded.
Each calendar can trigger up to ten notification batches per hour. Delivery
runs on a request worker after the response, with no queue or automatic
retry. Check container logs for failed deliveries.

## Sharing

- **Invite** creates a one-use link for an editor or reader. It expires after
  seven days. The recipient can create a new account or sign in to join.
- **Reusable household link** grants editing access until revoked. Rotation
  disables the old URL. Existing members remain members.
- **Managed device only** creates a reader without web access. Choose Connect
  next to their name and scan the QR code on that device within 15 minutes.
  Redeeming a replacement link revokes its previous password.
- **Devices → Add device** gives a personal CalDAV password for all accessible calendars.
  Use the server URL ending in `/caldav/`. Choose **Connect by QR code** for
  another device. Scan the code from a phone that can reach the HTTPS origin.
  Each personal link works once for 15 minutes. A new link replaces the pending
  link without disconnecting any devices. Cancel pending links under **Devices**.
  Password changes and revoking all devices also invalidate pending links.
  Revoked device names and dates stay in history until removed.
- **Read-only subscription** issues a bearer link to one calendar. It works
  without a login. Blocking a member invalidates their feed permanently.
  Download .ics exports the calendar without creating a public link.

Link and device secrets are shown once. QR codes are generated locally. An
owner manages access on the web. Readers can sync but cannot edit events.
Blocked members lose discovery, object access and subscription access.

Sign-in uses a browser session cookie by default. **Remember me** keeps it for
30 days. Existing cookies keep their previous expiry. Change the theme under
**My account** to override the system appearance in that browser.

## Backup and recovery

Create a consistent SQLite snapshot without stopping the server. Use a new
name for every backup. Keep the snapshot private and copy it off the host.

```sh
name="qualendar-$(date +%Y%m%d-%H%M%S).db"
docker compose exec -T qualendar qualendar backup "/data/$name"
docker compose cp "qualendar:/data/$name" "./$name"
```

The snapshot includes account hashes, sessions and device grants. To verify
or restore it, place a copy named `qualendar.db` in a fresh local directory
writable by UID 65532. Run a separate instance with the same image as the
original. Replace the directory below with the absolute path to the copy.

```sh
docker run --rm --name qualendar-restore --read-only \
  -p 127.0.0.1:8090:8080 -v /absolute/path/to/copy:/data \
  "$(docker compose images -q qualendar)"
```

Sign in at [the local recovery instance](http://127.0.0.1:8090) and check
the calendars and memberships. Stop it with Ctrl+C. Keep the original volume
untouched until the replacement is verified.
Avoid mixing an older snapshot with an existing WAL or SHM file.

To reset a web account from the host, set `QUALENDAR_NEW_PASSWORD` in the
current shell to the replacement password, then run

```sh
docker compose exec -T -e QUALENDAR_NEW_PASSWORD qualendar qualendar reset-password owner
unset QUALENDAR_NEW_PASSWORD
```

This revokes the user's sessions, device credentials and feeds. Managed
accounts have no web password.

Back up the database before upgrading. The server applies SQLite schema changes at startup.

## Build and verify

The Docker build includes unit tests, HTTP and recurrence tests, a schema
upgrade, and multi-user authorization and concurrency tests.

```sh
docker build -t qualendar:household .
sh interop/check.sh
python3 measure.py
npm ci
npx playwright install chromium
node browser.cjs
```

The browser test uses Chromium through Playwright. Tests use disposable data. The benchmark uses one CPU, 64 MiB
of RAM and no swap. It reports process RSS including startup, full syncs of
1,000 synthetic events and one streamed response larger than 80 MB.

### Native ARM64 deployment check

On an ARM64 Linux Docker engine (including Docker Desktop on Apple Silicon),
run these commands from the repository root. The first builds `qualendar:arm64-test`
and starts a uniquely named Compose project with a temporary volume and a
random loopback port. It checks the non-root UID, read-only root filesystem,
64 MiB memory limit and disabled swap. It writes an event, creates a SQLite
backup, recreates the container without the bootstrap password, then checks
the event body and ETag and deletes the test event. It removes the temporary
project and volume on exit. The image stays available for the other checks.

```sh
python3 verify_arm64.py
IMAGE=qualendar:arm64-test python3 measure.py
IMAGE=qualendar:arm64-test sh interop/check.sh
IMAGE=qualendar:arm64-test node browser.cjs
```

The check requires a native ARM64 engine. NAS storage permissions and network
access still depend on the host configuration.

Native builds use Zig 0.15.2, SQLite with JSON functions, libsodium, libcurl, Expat,
libical 3, timezone data, Python 3 for tests and Node 24 for bundling.

```sh
(cd web && npm ci && npm run build)
zig build test
zig build -Doptimize=ReleaseSafe
python3 test_http.py
python3 test_household.py
```

Docker is the tested build path on macOS. The native executable defaults to
127.0.0.1:8080 and ./qualendar.db. Configure using `QUALENDAR_BIND`,
`QUALENDAR_PORT` and `QUALENDAR_DB`. Health checks use `GET /healthz`.
The UI dependency notices are served at `/licenses.txt`.

## CalDAV clients and current limits

The Thunderbird check runs the packaged application under Xvfb with a disposable
Linux profile and the offline cache disabled. An independent HTTP client verifies
each remote change. The containers share loopback with external networking
disabled. The test configuration runs privileged application code at startup.
Never install it in a normal Thunderbird profile.

Run `python3 interop/apple.py` for the guided macOS Calendar check. It starts
a temporary loopback server and prints setup details. Use a disposable macOS
user and the Advanced option in [Apple's account setup](https://support.apple.com/guide/calendar/add-or-delete-calendar-accounts-icl4308d6701/mac).
Remove the test account afterward. The automated Apple-style HTTP tests do
not drive the native app.

Four workers use independent SQLite connections in WAL mode. Event writes
recheck membership and device access inside the transaction. The server limits
objects to 1 MiB and XML to 256 KiB. The default storage quota is 50 MiB
across a writer's active calendars. Set `QUALENDAR_USER_QUOTA_BYTES` to
override it. Deleting or shrinking an event is allowed above quota.
The streaming benchmark raises the quota to 100 MiB for its fixture.
Sync tokens are calendar specific. Deletion records are retained indefinitely.

Calendar owners can set the display name and opaque Apple calendar color
with PROPPATCH. Unsupported changes fail the whole batch. The server handles
VEVENT time windows, RRULEs, exceptions, explicit RDATE periods and
RANGE=THISANDFUTURE shifts, duration changes and cancellations.

Calendar queries accept a report-scoped VTIMEZONE for floating and all-day
values. UTC is the default. Filters can combine event time windows with
property and parameter presence, absence, substring and negated substring
tests. The supported collations are i;ascii-casemap and i;octet. Property
and time filters must match the same occurrence. For example, a moved
event can have a different summary from the master.

Filtered queries collect matching revision numbers in the read snapshot
before starting the response. More than 100,000 matches or exhaustion of
the 100,000-step recurrence budget returns a DAV limit error before streaming.
Unfiltered sync and downloads continue to stream directly.

Qualendar has no iTIP scheduling inbox or outbox.

### Calendar data returned by reports

Calendar-query and calendar-multiget accept a bounded `expand` range
with UTC start and end values. Expansion uses the same recurrence rules as
the time filter and returns separate events with UTC times or all-day dates.
The original resource, ETag and sync token stay unchanged. Clients can also
select components and properties, including nested alarms and parameters
without property values (`novalue="yes"`).

To keep memory use predictable, each object can produce at most 4,096
instances. The total expanded iCalendar data in one report is limited to
2 MiB before property selection and XML escaping. A larger request receives
HTTP 403 with `DAV:number-of-matches-within-limits`. Request a shorter
window or fewer resources. These limits do not apply to ordinary sync.

Time filters cover DTSTART, DTEND (including ends inferred from DURATION),
DTSTAMP, CREATED and LAST-MODIFIED. Nested VALARM filters can match a
specific action and trigger window, including relative start or end offsets,
absolute triggers and repetitions.

The HTTP fixtures cover these behaviors with disposable calendars.
Apple Calendar was confirmed working manually against the Zig staging server. This is a VEVENT service,
with no task, journal or scheduling collections. For calendar-query
and calendar-multiget, `limit-recurrence-set` preserves the master and the
exceptions that affect either their original or rescheduled time window,
including cancellations and THISANDFUTURE changes. It uses the same 2 MiB
report budget as expansion. Only one of these two options can be used at
once. Both accept a following `limit-freebusy-set`. This last option validates
the UTC bounds and leaves events unchanged because the server only stores
VEVENT resources. It does not provide a free/busy scheduling service.


## Contributing and licensing

See [the contribution guide](CONTRIBUTING.md), [security policy](SECURITY.md)
and [credits](AUTHORS.md). Qualendar is licensed under the
[GNU Affero General Public License v3 or later](LICENSE).
The public guides and policies are generated by `web/docs.mjs`. Review
them against your own hosting and backup arrangements before inviting users.
