# Migrating from PHP

Restore a recent backup to an isolated PostgreSQL instance. Both import modes require a new SQLite file. Use a private directory outside the repository. Never log the export stream.

## Keep existing connections

Use this mode for the archived PHP service on qualendar.app. The source installation must use the same handle domain, UUID principals and calendar IDs. With PostgreSQL client variables pointing at the restored copy, run from the repository root in Bash.

```sh
set -eo pipefail
umask 077
export DATA="$(mktemp -d "$HOME/qualendar-import.XXXXXXXX")"
psql -XqAt -v ON_ERROR_STOP=1 -f migration/compatible.sql |
  python3 migration/import.py --preserve-access "$DATA/qualendar.db"
```

Provide the original PHP `APP_PASSWORD_SECRET` as `QUALENDAR_LEGACY_APP_SECRET` to the Zig server. Keep it in protected deployment secrets and back it up separately. Do not use the framework secret or the feed encryption key. The server refuses to start with imported device hashes and no key. An incorrect key will prevent existing devices from authenticating. Keep it available until all imported credentials have been rotated or revoked.

* Verified accounts can sign in with the same email and PHP bcrypt password. Successful logins upgrade passwords of 12–71 bytes to Argon2id. Other legacy passwords retain bcrypt until changed. Unverified users need email verification. Managed profiles have no web password. Browser sessions, pending invites and recovery tokens do not transfer.
* Active PHP app passwords keep their original username (handle@qualendar.app), label and last use. Revoked credentials are excluded. New devices also accept handle@qualendar.app when the legacy secret is configured. Bare handles still work for Zig-issued passwords. Both use the original UUID principal and calendar home. The server retains the PHP Basic authentication realm.
* The importer validates calendar paths, saves the latest change per object including deletions, and preserves each original ETag until the next write. Existing SabreDAV sync tokens work through the snapshot watermark. Subsequent responses issue Zig tokens.
* Existing read-only URLs continue to work using the SHA-256 lookup index. The SQLite database cannot display the original URLs. Replacing or revoking a link invalidates it.

Test with a separate database and outbound mail disabled. Check discovery, a known device and subscription, and incremental sync. The host reset command below revokes credentials and links. Do not run it on the access-preserving copy for testing.

Before cutover, pause PHP writes, repeat the backup and import to a fresh path, verify counts, ownership, content and access, then route the original hostname to a single writable instance. Preserve PHP and its database for rollback. If Zig has accepted writes, pause it and reconcile changes before switching back.

## Locked rehearsal

This mode excludes credentials and links. The exporter
uses the PHP application's current schema and a single read-only transaction.
It exports handles, names, email addresses and verification status, site
administrator roles, membership roles, notification preferences, blocks,
calendar names, managed relationships and event bodies. Treat the stream
as private. Password hashes, sessions, invitations and device secrets stay
on the original server.

From the repository root, point the usual PostgreSQL client environment variables at the
restored copy. Choose a private, empty directory outside the repository for
the new database. Keep it on a local filesystem.

```sh
umask 077
mkdir "$HOME/qualendar-rehearsal"
export DATA="$HOME/qualendar-rehearsal"
set -o pipefail
psql -XqAt -v ON_ERROR_STOP=1 -f migration/export.sql |
  python3 migration/import.py "$DATA/qualendar.db"
```

The importer stages the data in a private temporary directory. It checks
record counts, foreign keys, active owners and SQLite integrity before
publishing the new file. Existing files are never replaced. Invalid object
names, duplicate UIDs, unmapped calendars and events above 1 MiB stop the
import. Correct those in the rehearsal copy before trying again.

Each active calendar administrator becomes an owner. Members become editors,
and managed profiles remain read-only. Account names use the original CalDAV
handle without the domain suffix. Web logins start locked. Reset each password from the host or use email
recovery with a verified address and configured SMTP. No default owner is
added. Older version 1 exports lack contact details, preferences and site
administrators. Use `qualendar make-admin ACCOUNT_HANDLE` to grant site
access after importing one.

### Run the locked copy

On Linux, ensure the invoking user owns the data directory and its contents.
Run the container as that user. From the repository root, build the image first with
`docker build -t qualendar:household .`.

```sh
docker run --rm -d --name qualendar-rehearsal \
  --user "$(id -u):$(id -g)" -p 127.0.0.1:8090:8080 \
  -v "$DATA:/data" qualendar:household
```

For an imported account, set `QUALENDAR_NEW_PASSWORD` in your shell and
replace `ACCOUNT_HANDLE` with the corresponding username.

```sh
docker exec -e QUALENDAR_NEW_PASSWORD qualendar-rehearsal \
  qualendar reset-password ACCOUNT_HANDLE
unset QUALENDAR_NEW_PASSWORD
```

Sign in at http://127.0.0.1:8090/ and compare calendar counts and events
against the original data. Create new device credentials and add a fresh
CalDAV account. Collection URLs, ETags, sync tokens and subscription links
change. Do not point existing clients with unsynced edits at this database.
Stop the rehearsal with `docker stop qualendar-rehearsal`.

For a production migration, independently verify the source backup, pause
writes before the final snapshot, and keep the original service recoverable.
The automated test uses synthetic tables and data. It cannot verify the
contents or consistency of a particular live database.
