import { devices, subscriptions, profileSteps, feedNote } from './guides.mjs';
const chevron =
    '<svg class="lucide" aria-hidden="true" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="m9 18 6-6-6-6"/></svg>';
function appGuides(guides) {
    return guides
        .map(
            ([key, title, steps]) => `<details class="instructions" id="${key}">
    <summary>${chevron}${title}</summary>
    <ol>${steps.map((step) => `<li>${step}</li>`).join('')}</ol>
    ${profileSteps[key] ? `<details><summary>${chevron}Using a downloaded Apple profile?</summary><p>${profileSteps[key]} The file contains your device password. Delete it after installation.</p></details>` : ''}
    </details>`,
        )
        .join('');
}
import { readFile, writeFile } from 'node:fs/promises';

const repo = 'https://github.com/ubermuda/qualendar';
const pages = [
    [
        'docs',
        'Getting started',
        'Share a calendar with your household and keep using the calendar app you already know.',
        `
<h2>Join your household</h2>
<p>Open the invitation from a calendar owner. Enter your full name, check the suggested username and choose a password. You can also sign in to an existing account. If the link has expired, ask the owner for another one.</p>
<h2>Connect a device</h2>
<ol><li>Open <strong>Devices</strong> in the sidebar and choose <strong>Add device</strong>. Give it a name you’ll recognize.</li>
<li>On a computer, choose <strong>Connect by QR code</strong> to pair a phone. Use an HTTPS address the phone can reach. Scan within 15 minutes, select your app and tap <strong>Get device password</strong>. On Apple devices, you can download a profile instead. You can cancel a pending link under <strong>Devices</strong>.</li>
<li>On the same device, choose <strong>Generate password</strong>. In either case, open <strong>Setup instructions</strong>. Use the address and username shown there. The password appears only once.</li>
</ol>
${appGuides(devices)}
<p>To check sync, create a test event in a calendar you can edit and refresh on a second device.</p>
<h2>Subscribe to a read-only calendar</h2>
<p>Open your calendar in Qualendar. Under <strong>Read-only subscription</strong>, choose <strong>Create link</strong> and copy it before closing the dialog. You don’t need a device password.</p>
${appGuides(subscriptions)}
<p class="tip">${feedNote}</p>
<h2>Share the right access</h2>
<p>Choose <strong>Invite</strong> to issue a single-use invitation or a reusable household link. A managed profile gives someone read-only access without a web login. A subscription link lets anyone with the URL read events. Revoke it if it gets shared by mistake.</p>
<h2>Having trouble?</h2>
<p>If a phone cannot connect, check that the address opens on that phone. On a phone, localhost refers to the phone itself. For repeated password prompts, generate a replacement under <strong>Devices</strong> and update the app. Ask your host for help with account recovery if email is disabled.</p>`,
    ],
    [
        'docs/self-hosting',
        'Self-hosting',
        'Run Qualendar on a NAS or a small server with Docker Compose.',
        `
<h2>Start a new instance</h2>
<p>From the <a href="${repo}">project checkout</a>, run these commands in a private terminal. Save the setup key until you finish creating your account.</p>
<pre>export QUALENDAR_SETUP_KEY="$(openssl rand -hex 24)"
printf '%s\\n' "$QUALENDAR_SETUP_KEY"
docker compose up --build --wait</pre>
<p>Open <code>http://127.0.0.1:8080</code> on the host. For a remote NAS, use an SSH tunnel or an HTTPS reverse proxy. Enter the key, create an administrator and name your first calendar.</p>
<pre>unset QUALENDAR_SETUP_KEY
docker compose up --force-recreate --wait</pre>
<h2>Connect other devices</h2>
<p>Forward the entire HTTPS origin to the loopback port, including <code>/.well-known/caldav</code>, DAV methods and authorization headers. Set <code>QUALENDAR_SECURE_COOKIE=1</code> and recreate the container. Open the HTTPS address before you generate links.</p>
<h2>Back up the database</h2>
<p>Keep the data volume on local storage. Use a new name for each snapshot and copy it off the host. Backups contain private events and active credentials.</p>
<pre>file="calendar-$(date +%Y%m%d-%H%M%S).db"
docker compose exec -T qualendar qualendar backup "/data/$file"
docker compose cp "qualendar:/data/$file" .</pre>
<p>See the <a href="${repo}#readme">server guide</a> for recovery, SMTP settings and the offline PostgreSQL importer.</p>`,
    ],
    [
        'docs/architecture',
        'Architecture',
        'One Zig process serves the account interface, calendar clients and subscription feeds.',
        `
<h2>What runs where</h2><p>Preact runs in the browser. The build embeds the interface and these pages in the server binary. The running container needs neither Node nor a separate database service.</p>
<h2>Calendar storage</h2><p>SQLite stores original iCalendar data, memberships and device grants in a local volume. Four workers use separate connections. A write transaction checks permissions, the prior event version and the storage quota together.</p>
<h2>Sync</h2><p>Clients discover the account at <code>/.well-known/caldav</code>. Each calendar has a sync token and each event has an ETag. The server keeps deletion records so clients returning after a break can remove old copies.</p>
<h2>Limits</h2><p>Use an event calendar with VEVENT data. The default limits are 1 MiB per object and 50 MiB across a writer’s active calendars. The server streams large sync responses. Calendar apps can filter by event time, alarm time, text and attendee parameters. They can request selected fields or individual occurrences of a recurring series. Expansion is limited to 4,096 occurrences per object and 2 MiB per report. If a query reaches those limits, try a shorter date range or request fewer calendars and events. Floating times use the time zone supplied with the query or UTC when the app omits it. Calendar scheduling invitations and task lists are outside this edition’s current scope.</p>`,
    ],
    [
        'docs/open-source',
        'Open source',
        'Qualendar is a self-hosted project by Geoffrey Bachelet and contributors.',
        `
<h2>Source and license</h2><p>Browse the <a href="${repo}">source on GitHub</a>. The project uses the <a href="${repo}/blob/main/LICENSE">GNU Affero General Public License v3.0 or later</a>. Ask the operator for the source of any changes specific to this installation.</p>
<h2>Dependencies</h2><p>The server uses SQLite, libical, Expat, libsodium and libcurl. The web interface uses Preact, Lucide icons, Fredoka and Nunito. Read the <a href="/licenses.txt">web dependency notices</a>.</p>`,
    ],
    [
        'docs/contributing',
        'Contributing',
        'A small reproducible example is especially useful for calendar sync bugs.',
        `
<h2>Report a problem</h2><p>Include your client version, operating system, time zone and the steps that triggered the problem. Replace real events with a fictional example. Remove credentials, subscription URLs, invite links and personal data before <a href="${repo}/issues">opening an issue</a>.</p>
<h2>Test a change</h2><p>From the repository root, build the image to run Zig and HTTP tests. The Thunderbird check uses a disposable profile.</p><pre>docker build -t qualendar:household .
sh interop/check.sh
python3 migration/test.py</pre><p>Include a regression test with your change. For recurrence bugs, show which occurrences should fall inside the requested time window.</p>`,
    ],
    [
        'privacy',
        'Privacy',
        'Your instance operator controls this installation and its backups.',
        `
<h2>Information stored here</h2><p>The database holds usernames, profile details, optional email addresses, password hashes, sessions, device grants, membership records and calendar data. Event contents are readable by the host operator. Members can sync local copies. Revoked device names and dates stay under Devices until removed.</p><p>Remember me keeps the sign-in cookie for 30 days. Otherwise it lasts for the browser session. Your theme preference is saved in this browser.</p>
<h2>Sharing and email</h2><p>Anyone holding a subscription URL can read that feed. When email is configured, the relay receives addresses and message contents. Optional event notifications include the calendar name, creator’s username and event summary.</p>
<h2>Managing your data</h2><p>Update your profile in My account. Revoke device passwords under Devices. Revocation cannot erase copies already downloaded. Ask your operator about account deletion, proxy logs, backup retention and access to your data.</p>`,
    ],
    [
        'terms',
        'Terms of use',
        'This copy of Qualendar is run by its instance operator.',
        `
<h2>Using shared calendars</h2><p>Use only accounts and calendars you have permission to access. Keep device passwords, invitations and subscription links private. Check who can see a calendar before adding information about someone else.</p>
<h2>Access and availability</h2><p>Calendar owners can change membership. The operator controls accounts, updates and backups. Export important events and check the operator’s own rules and recovery arrangements before relying on this service.</p>
<h2>Software</h2><p>See the <a href="/docs/open-source">open source page</a> for the project license and source.</p>`,
    ],
    [
        'ai-policy',
        'AI policy',
        'AI coding tools helped build this edition of Qualendar.',
        `
<h2>Calendar data</h2><p>The server has no AI service integration. It processes events locally for storage, sync and date filtering. It does not send calendar contents to a model for analysis or training.</p>
<h2>Messages</h2><p>Verification, recovery and notification emails use fixed templates. No model generates messages at runtime.</p>
<h2>Other software</h2><p>Calendar clients, email providers and tools added by your operator have their own data practices. Ask your operator about any local changes.</p>`,
    ],
];
const layout = (await readFile('index.html', 'utf8')).replace(
    '<script defer src="/app.js"></script>',
    '',
);
for (const [index, [route, title, intro, article]] of pages.entries()) {
    const link = ([path, name]) =>
        `<a href="/${path}" ${route === path ? 'aria-current="page"' : ''}>${name}</a>`;
    const content = `<div class="guide">
<header><div class="wrap row"><a href="/" class="brand">Qualendar</a><a href="/">Open app →</a></div></header>
<div class="wrap book"><nav aria-label="Documentation">${pages.map(link).join('')}</nav>
<main class="card"><h1>${title}</h1><p class="lead">${intro}</p>${article}
<footer>Next · ${link(pages[(index + 1) % pages.length])} →</footer></main></div></div>`;
    await writeFile(
        '../src/dist/' + route.replace('/', '-') + '.html',
        layout
            .replace('<title>Qualendar', '<title>' + title + ' · Qualendar')
            .replace('<div id="app"></div>', () => content),
    );
}
