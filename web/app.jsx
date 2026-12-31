import { Choose, accessOptions } from './choose';
import {
    AccessPage,
    Admin,
    ProfileFields,
    Profile,
    Notifications,
} from './accounts';
import { DeviceGuide } from './device';
import { QR, InviteForm, Claim } from './access';
import { render } from 'preact';
import { useEffect, useRef, useState } from 'preact/hooks';
import {
    QrCode,
    Sun,
    Moon,
    Palette,
    CalendarDays,
    Plus,
    Users,
    UserPlus,
    Smartphone,
    Settings2,
    LogOut,
    Copy,
    Check,
    BookOpen,
    Download,
    Ban,
    ShieldOff,
    Unplug,
    Link2,
    ArrowRight,
    KeyRound,
    Trash2,
    ChevronRight,
    ShieldCheck,
    RefreshCw,
    Monitor,
    CalendarPlus,
    UserRound,
    LockKeyhole,
} from 'lucide-preact';
import { Artwork, Mark } from './art';
import { Dialog, Feedback, useCalendarDraft } from './ui';
import './app.css';

const colors = [
    '#4078D0',
    '#E75583',
    '#E88639',
    '#23A487',
    '#9764D8',
    '#DD5554',
];
function inkFor(hex) {
    const values = hex
        .slice(1)
        .match(/../g)
        .map((h) => parseInt(h, 16) / 255)
        .map((v) => (v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4));
    return values[0] * 0.2126 + values[1] * 0.7152 + values[2] * 0.0722 > 0.18
        ? '#17121b'
        : 'white';
}
const saved = {
    role: 'Access updated',
    notifications: 'Notification preference saved',
    profile: 'Profile saved',
    password: 'Password changed',
    update: 'Calendar updated',
    remove: 'Member removed',
    block: 'Member blocked',
    unblock: 'Access restored',
    managed: 'Member added',
    disconnect: 'Device disconnected',
    'cancel-pairing': 'Pairing link cancelled',
    'forget-device': 'Device removed from history',
    'revoke-device': 'Device disconnected',
    'revoke-all': 'All devices disconnected',
    'revoke-invite': 'Invitation revoked',
    'revoke-feed': 'Subscription link revoked',
    'send-verification': 'Verification requested',
};
const roles = { reader: 'Read only', editor: 'Can edit', owner: 'Owner' };
const origin = location.origin;
const joinToken = () => new URLSearchParams(location.hash.slice(1)).get('join');
async function api(path, fields) {
    const r = await fetch(
        '/api/' + path,
        fields
            ? {
                  method: 'POST',
                  headers: {
                      'X-Qualendar': '1',
                      'Content-Type': 'application/json',
                  },
                  body: JSON.stringify(fields),
              }
            : {},
    ).catch(() => {
        throw new Error(
            'Couldn’t reach Qualendar. Check your connection and try again.',
        );
    });
    if (!r.ok)
        throw new Error(
            {
                429: 'Too many attempts. Wait a minute and try again.',
                422: 'This calendar must keep at least one active owner.',
                404: 'That item is no longer available.',
                400: 'Check your entries and try again.',
                401: 'Check your username and password.',
                403: 'You don’t have permission for that.',
                409: 'That username or email is taken, or the account is already a member.',
                410: 'This link has expired or was already used.',
            }[r.status] || 'Something went wrong. Try again.',
        );
    return r.json();
}
const Brand = () => (
    <div class="brand">
        <Mark />
        Qualendar
    </div>
);
function Avatar({ name }) {
    return (
        <span
            class="avatar"
            aria-hidden="true"
            style={{
                background: [
                    '#ffd4de',
                    '#dcd4fc',
                    '#c0ebdd',
                    '#ffe49e',
                    '#cde5ff',
                ][name.charCodeAt(0) % 5],
            }}
        >
            {name.slice(0, 1).toUpperCase()}
        </span>
    );
}
function Field({ label, ...props }) {
    return (
        <label>
            {label}
            <input required {...props} />
        </label>
    );
}
function InviteIdentity() {
    const [name, setName] = useState('');
    const [username, setUsername] = useState(null);
    const suggestion = name
        .normalize('NFKD')
        .toLowerCase()
        .replace(/\p{M}/gu, '')
        .replace(/[^a-z0-9]+/g, '-')
        .slice(0, 32)
        .replace(/^-|-$/g, '');
    return (
        <>
            <Field
                label="Full name"
                name="display"
                autoComplete="name"
                value={name}
                onInput={(e) => setName(e.currentTarget.value)}
            />
            <Field
                label="Username"
                name="login"
                autoComplete="username"
                autoCapitalize="none"
                spellCheck={false}
                value={username ?? suggestion}
                onInput={(e) => setUsername(e.currentTarget.value)}
                pattern="[a-z0-9_\-]{2,32}"
                placeholder="Choose a username"
            />
            <small>
                Use 2–32 lowercase letters, digits, underscores or hyphens.
            </small>
        </>
    );
}
function CopyValue({ label, value }) {
    const [copied, set] = useState(false);
    const input = useRef();
    async function copy() {
        try {
            await navigator.clipboard.writeText(value);
        } catch {
            input.current.select();
            if (!document.execCommand('copy')) return;
        }
        set(true);
        setTimeout(() => set(false), 2000);
    }
    return (
        <label>
            {label}
            <div class="copy">
                <input
                    ref={input}
                    value={value}
                    readOnly
                    onClick={(e) => e.target.select()}
                />
                <button
                    type="button"
                    class="icon"
                    aria-label={'Copy ' + label}
                    onClick={copy}
                >
                    {copied ? <Check class="copied" /> : <Copy />}
                    <span class="sr" role="status">
                        {copied ? 'Copied' : ''}
                    </span>
                </button>
            </div>
        </label>
    );
}
function CalendarForm({ calendar, submit, draft, updateDraft, discard, busy }) {
    const [color, set] = useState(calendar?.color || draft?.color || colors[1]);
    return (
        <form onSubmit={submit(calendar ? 'update' : 'create')}>
            <Field
                label="Calendar name"
                name="title"
                maxLength="80"
                placeholder="Family"
                defaultValue={calendar?.title ?? draft?.title}
                onInput={(e) => {
                    if (!calendar) updateDraft(e.currentTarget.value, color);
                }}
            />
            <div class="swatches">
                {colors.map((c) => (
                    <button
                        type="button"
                        aria-label={
                            [
                                'Blue',
                                'Pink',
                                'Orange',
                                'Green',
                                'Purple',
                                'Red',
                            ][colors.indexOf(c)]
                        }
                        aria-pressed={color === c}
                        style={{ background: c, color: inkFor(c) }}
                        onClick={() => {
                            set(c);
                            if (!calendar) updateDraft(draft?.title || '', c);
                        }}
                    >
                        {color === c && <Check />}
                    </button>
                ))}
            </div>
            <input type="hidden" name="color" value={color} />
            <button class="primary" disabled={busy}>
                {calendar ? 'Save changes' : 'Create calendar'}
            </button>
            {!calendar && (
                <button
                    type="button"
                    class="plain red"
                    disabled={busy}
                    style={{ visibility: draft ? 'visible' : 'hidden' }}
                    onClick={discard}
                >
                    Discard draft
                </button>
            )}
        </form>
    );
}
function App() {
    const [data, setData] = useState(null),
        [active, select] = useState(''),
        [modal, open] = useState(null),
        [error, fail] = useState(''),
        [busy, setBusy] = useState(false);
    const [token, setToken] = useState(joinToken),
        [existing, setExisting] = useState(false);
    const [draft, updateDraft, clearDraft] = useCalendarDraft(
        data?.login,
        colors,
    );
    const [message, notify] = useState('');
    useEffect(() => {
        if (!message) return;
        const timer = setTimeout(() => notify(''), 1800);
        return () => clearTimeout(timer);
    }, [message]);
    const current =
        data?.calendars?.find((c) => c.id === active) || data?.calendars?.[0];
    const devices = active === 'devices';
    const account = active === 'account';
    const admin = active === 'admin' && !!data?.admin;
    const navigation = useRef();
    useEffect(() => {
        const bar = navigation.current;
        if (!bar) return;
        function revealActive() {
            const selected = bar.querySelector('[aria-current]');
            if (!selected || bar.scrollWidth <= bar.clientWidth) return;
            const item = selected.getBoundingClientRect(),
                bounds = bar.getBoundingClientRect();
            if (item.left < bounds.left || item.right > bounds.right)
                bar.scrollLeft +=
                    item.left - bounds.left + (item.width - bounds.width) / 2;
        }
        revealActive();
        const observer = new ResizeObserver(revealActive);
        observer.observe(bar);
        return () => observer.disconnect();
    }, [active, data?.login, current?.id, draft !== null]);
    const owner = current?.role === 'owner';
    function show(kind, opts = {}) {
        fail('');
        open(kind ? { kind, ...opts } : null);
    }
    function dismiss() {
        show(null);
    }
    function cancelJoin() {
        history.replaceState(null, '', '/');
        setToken(null);
        fail('');
    }
    async function load() {
        setData(await api('state'));
    }
    useEffect(() => {
        let stopped = false,
            timer;
        async function initial() {
            try {
                const next = await api('state');
                if (!stopped) {
                    fail('');
                    setData(next);
                }
            } catch (e) {
                if (!stopped) {
                    fail(e.message);
                    timer = setTimeout(initial, 5000);
                }
            }
        }
        initial();
        const change = () => {
            setToken(joinToken());
            dismiss();
        };
        window.addEventListener('hashchange', change);
        return () => {
            stopped = true;
            clearTimeout(timer);
            window.removeEventListener('hashchange', change);
        };
    }, []);
    // Only refresh while a phone is waiting to pair. Stop on expiry or redemption.
    useEffect(() => {
        if (!data?.pairing || busy || (!devices && modal?.op !== 'pairing'))
            return;
        let cancelled = false,
            timer;
        async function refresh() {
            try {
                if (!document.hidden) {
                    const next = await api('state');
                    if (!cancelled && !next.pairing) {
                        setData(next);
                        if (modal?.op === 'pairing') dismiss();
                        return;
                    }
                }
            } catch {
                /* A later refresh can retry. */
            }
            if (!cancelled) timer = setTimeout(refresh, 5000);
        }
        timer = setTimeout(refresh, 5000);
        return () => {
            cancelled = true;
            clearTimeout(timer);
        };
    }, [data?.pairing, busy, devices, modal]);
    async function run(op, fields = {}) {
        if (busy) return;
        setBusy(true);
        notify('');
        fail('');
        const quick = op === 'role' || op === 'notifications';
        if (quick)
            setData({
                ...data,
                calendars: data.calendars.map((c) =>
                    c.id !== current.id
                        ? c
                        : op === 'role'
                          ? {
                                ...c,
                                members: c.members.map((m) =>
                                    m.login === fields.login
                                        ? { ...m, role: fields.role }
                                        : m,
                                ),
                            }
                          : { ...c, notify: fields.enabled },
                ),
            });
        let committed = false;
        try {
            const r = await api(op, { calendar: current?.id, ...fields });
            committed = true;
            if (op === 'create' || op === 'logout') clearDraft();
            if (op === 'join') cancelJoin();
            if (op === 'logout') {
                select('');
                setExisting(false);
            }
            if (r.id) select(r.id);
            if (op === 'rotate-device') op = 'device';
            if (op === 'rotate-invite') op = 'invite';
            if (r.token)
                show('secret', {
                    op,
                    value:
                        op === 'pairing'
                            ? origin + '/#pair=' + r.token
                            : op === 'issue'
                              ? origin + '/#claim=' + r.token
                              : op === 'invite' || op === 'household'
                                ? origin + '/#join=' + r.token
                                : op === 'feed'
                                  ? origin +
                                    '/feed/' +
                                    r.token +
                                    '/calendar.ics'
                                  : r.token,
                });
            else dismiss();
            if (op === 'logout')
                setData({ login: null, mail: !!data.mail, signup: false });
            await load();
            notify(saved[op] || '');
            return true;
        } catch (e) {
            if (quick && !committed) setData(data);
            fail(
                committed
                    ? 'Saved, but the page couldn’t refresh. Reload to see the latest changes.'
                    : e.message,
            );
        } finally {
            setBusy(false);
        }
    }
    const submit =
        (op, extra = {}) =>
        (e) => {
            e.preventDefault();
            const fields = Object.fromEntries(new FormData(e.currentTarget));
            if (op === 'login') fields.remember = !!fields.remember;
            run(op, {
                ...fields,
                ...extra,
            });
        };
    const confirm = (title, text, op, fields) =>
        show('confirm', { title, text, op, fields });
    const warning = error && <p role="alert">{error}</p>;
    if (!data)
        return (
            <main class="center">
                <Brand />
                {error ? (
                    <div class="error-retry">
                        {warning}
                        <small>Retrying automatically…</small>
                        <button onClick={() => location.reload()}>
                            <RefreshCw />
                            Retry now
                        </button>
                    </div>
                ) : (
                    <span role="status">Loading…</span>
                )}
            </main>
        );
    if (data.setup)
        return (
            <main class="center">
                <section class="card login">
                    <Brand />
                    <h2>Set up Qualendar</h2>
                    <p>
                        Create the first administrator and a calendar to share.
                    </p>
                    <form onSubmit={submit('setup')}>
                        <Field
                            label="Setup key"
                            name="token"
                            type="password"
                            autoComplete="off"
                        />
                        <Field
                            label="Your name"
                            name="display"
                            maxLength={80}
                        />
                        <Field
                            label="Username"
                            name="login"
                            autoComplete="username"
                            pattern="[a-z0-9_\-]{2,32}"
                        />
                        <small>
                            Use 2–32 lowercase letters, digits, underscores or
                            hyphens.
                        </small>
                        <Field
                            label="Email (optional)"
                            name="email"
                            type="email"
                            required={false}
                        />
                        <Field
                            label="New password"
                            name="password"
                            type="password"
                            minLength={12}
                            placeholder="At least 12 characters"
                            autoComplete="new-password"
                        />
                        <Field
                            label="Calendar name"
                            name="title"
                            defaultValue="Home"
                            maxLength={80}
                        />
                        {warning}
                        <button disabled={busy} class="primary">
                            Finish setup
                        </button>
                    </form>
                </section>
            </main>
        );
    if (data.login && data.mustChange)
        return (
            <main class="center">
                <section class="card login">
                    <Brand />
                    <h2>Choose a new password</h2>
                    <form onSubmit={submit('password')}>
                        <Field
                            label="Current password"
                            type="password"
                            name="current"
                            autoComplete="current-password"
                        />
                        <Field
                            label="New password"
                            type="password"
                            name="password"
                            autoComplete="new-password"
                            minLength={12}
                        />
                        <button class="primary">Save password</button>
                    </form>
                    {warning}
                    <button class="plain" onClick={() => run('logout')}>
                        Sign out
                    </button>
                </section>
            </main>
        );
    if (!data.login || token) {
        const signup = token && !existing && !data.login;
        return (
            <main class="gate">
                <div class="intro">
                    <Brand />
                    <Artwork />
                    {!token && (
                        <div class="welcome">
                            <h2>One calendar for the whole household</h2>
                            <p>
                                Share plans across Apple Calendar, Thunderbird
                                and Android. Run Qualendar on your own server.
                            </p>
                            <a href="/docs/self-hosting">Host your own</a> ·{' '}
                            <a href="/docs/open-source">Open source</a>
                        </div>
                    )}
                </div>
                <section class="card login">
                    <h1>
                        {signup || data.login
                            ? 'Join a calendar'
                            : 'Welcome back'}
                    </h1>
                    <p>
                        {data.login
                            ? 'Accept this invitation as ' + data.login + '.'
                            : signup
                              ? 'Create your account to accept the invitation.'
                              : 'Sign in to manage your calendars and devices.'}
                    </p>
                    {data.login ? (
                        <button
                            class="primary"
                            onClick={() => run('join', { token })}
                        >
                            Accept invitation <ArrowRight />
                        </button>
                    ) : (
                        <form
                            onSubmit={submit(
                                signup ? 'join' : 'login',
                                signup ? { token } : {},
                            )}
                        >
                            {signup ? (
                                <InviteIdentity />
                            ) : (
                                <Field
                                    label="Username or email"
                                    name="login"
                                    autoComplete="username"
                                    placeholder="owner"
                                />
                            )}
                            <Field
                                label="Password"
                                name="password"
                                type="password"
                                autoComplete={
                                    signup ? 'new-password' : 'current-password'
                                }
                                minLength={signup ? 12 : 1}
                                placeholder={
                                    signup
                                        ? 'At least 12 characters'
                                        : 'Your password'
                                }
                            />
                            {!signup && (
                                <label class="check">
                                    <input type="checkbox" name="remember" />{' '}
                                    Remember me for 30 days
                                </label>
                            )}
                            <button class="primary" disabled={busy}>
                                {signup ? 'Create account and join' : 'Sign in'}{' '}
                                <ArrowRight />
                            </button>
                        </form>
                    )}
                    {!token && data.mail && (
                        <div class="links">
                            <a href="#forgot">Forgot password?</a>
                            {data.signup && (
                                <a href="#register">Create account</a>
                            )}
                        </div>
                    )}
                    <a class="guide-link" href="/docs">
                        Help &amp; documentation
                    </a>
                    {token && !data.login && (
                        <button
                            class="plain"
                            onClick={() => {
                                setExisting(!existing);
                                fail('');
                            }}
                        >
                            {existing
                                ? 'Create a new account'
                                : 'I already have an account'}
                        </button>
                    )}
                    {token && (
                        <button class="plain" onClick={cancelJoin}>
                            Cancel invitation
                        </button>
                    )}
                    {warning}
                </section>
            </main>
        );
    }
    const nav = (id) => {
        notify('');
        select(id);
        fail('');
    };
    const device = (
        <button class="primary" onClick={() => show('device')}>
            <Plus /> Add device
        </button>
    );
    const members = current?.members || [];
    const feed = () => run('feed');
    const title =
        {
            profile: 'Edit profile',
            device: 'Add a device',
            create: 'New calendar',
            update: 'Calendar settings',
            invite: 'Invite someone',
            password: 'Change password',
            secret: {
                device: 'Connect your device',
                feed: 'Subscription link',
                invite: 'Invitation ready',
                issue: 'Connect a managed device',
                pairing: 'Scan with your phone',
                household: 'Household link',
            }[modal?.op],
        }[modal?.kind] || modal?.title;
    return (
        <>
            {!modal && <Feedback busy={busy} message={message} />}
            <header>
                <div class="wrap row">
                    <Brand />
                    <button class="user" onClick={() => nav('account')}>
                        <Avatar name={data.login} />
                        {data.login}
                        <ChevronRight />
                    </button>
                </div>
            </header>
            <div class="wrap layout">
                <nav ref={navigation} aria-label="Calendar navigation">
                    <h3>Calendars</h3>
                    {data.calendars.map((c) => (
                        <button
                            class={
                                !devices &&
                                !account &&
                                !admin &&
                                current.id === c.id
                                    ? 'chosen'
                                    : ''
                            }
                            key={c.id}
                            data-calendar=""
                            style={{ '--calendar': c.color }}
                            aria-current={
                                !devices &&
                                !account &&
                                !admin &&
                                current.id === c.id
                                    ? 'page'
                                    : undefined
                            }
                            onClick={() => nav(c.id)}
                        >
                            <i style={{ background: c.color }} />
                            <span title={c.title}>{c.title}</span>
                        </button>
                    ))}
                    <button class="sub" onClick={() => show('create')}>
                        <Plus /> {draft ? 'Continue calendar' : 'New calendar'}
                    </button>
                    <hr />
                    <button
                        aria-current={devices ? 'page' : undefined}
                        class={devices ? 'chosen' : ''}
                        onClick={() => nav('devices')}
                    >
                        <Smartphone /> Devices
                    </button>
                    <button
                        aria-current={account ? 'page' : undefined}
                        class={account ? 'chosen' : ''}
                        onClick={() => nav('account')}
                    >
                        <UserRound /> My account
                    </button>
                    {!!data.admin && (
                        <button
                            aria-current={admin ? 'page' : undefined}
                            class={admin ? 'chosen' : ''}
                            onClick={() => nav('admin')}
                        >
                            <ShieldCheck />
                            Administration
                        </button>
                    )}
                    <a class="guide-link" href="/docs">
                        <BookOpen /> Documentation
                    </a>
                    <button class="sub" onClick={() => run('logout')}>
                        <LogOut /> Sign out
                    </button>
                </nav>
                <main
                    key={
                        devices || account || admin
                            ? active
                            : current?.id || 'empty'
                    }
                >
                    {!modal && warning}
                    {admin ? (
                        <Admin
                            Avatar={Avatar}
                            notify={notify}
                            api={api}
                            data={data}
                            load={load}
                            Dialog={Dialog}
                        />
                    ) : devices ? (
                        <>
                            <div class="row headline device-heading">
                                <h1>
                                    <span class="tile device-tile">
                                        <Smartphone />
                                    </span>
                                    Devices
                                </h1>
                                {device}
                            </div>
                            <section class="card">
                                <div class="row">
                                    <h2>Device passwords</h2>
                                    <span class="badge device-count">
                                        {data.devices.length} active
                                    </span>
                                </div>
                                <p>
                                    {data.devices.length
                                        ? 'Each password lets one app sync all calendars you can access. Revoke it to disconnect that app.'
                                        : 'Add a device to sync your calendars with Apple Calendar, Thunderbird or another CalDAV app.'}
                                </p>
                                {data.pairing && (
                                    <div class="item">
                                        <QrCode />
                                        <b>
                                            {data.pairing}{' '}
                                            <small>· Awaiting scan</small>
                                        </b>
                                        <button
                                            class="plain red"
                                            onClick={() =>
                                                run('cancel-pairing')
                                            }
                                        >
                                            Cancel link
                                        </button>
                                    </div>
                                )}
                                {data.devices.map((d) => (
                                    <div key={d.id} class="item">
                                        <Monitor />
                                        <b>
                                            {d.label}
                                            {d.lastUsed && (
                                                <small>
                                                    {' '}
                                                    · Last used{' '}
                                                    {new Date(
                                                        d.lastUsed * 1000,
                                                    ).toLocaleDateString()}
                                                </small>
                                            )}
                                        </b>
                                        <button
                                            class="plain"
                                            onClick={() =>
                                                confirm(
                                                    'Replace password?',
                                                    d.label +
                                                        ' will stop syncing until you enter the new password.',
                                                    'rotate-device',
                                                    { id: d.id },
                                                )
                                            }
                                        >
                                            Replace
                                        </button>
                                        <button
                                            class="plain red"
                                            onClick={() =>
                                                confirm(
                                                    'Disconnect device?',
                                                    'This will stop sync for ' +
                                                        d.label +
                                                        '.',
                                                    'revoke-device',
                                                    { id: d.id },
                                                )
                                            }
                                        >
                                            Revoke
                                        </button>
                                    </div>
                                ))}
                                {data.revoked.length > 0 && (
                                    <details class="instructions">
                                        <summary>
                                            <ChevronRight aria-hidden="true" />
                                            Revoked devices (
                                            {data.revoked.length})
                                        </summary>
                                        {data.revoked.map((d) => (
                                            <div key={d.id} class="item">
                                                <Unplug />
                                                <b>
                                                    {d.label}{' '}
                                                    <small>
                                                        ·{' '}
                                                        {new Date(
                                                            d.revoked * 1000,
                                                        ).toLocaleDateString()}
                                                    </small>
                                                </b>
                                                <button
                                                    class="plain red"
                                                    onClick={() =>
                                                        run('forget-device', {
                                                            id: d.id,
                                                        })
                                                    }
                                                >
                                                    Remove from history
                                                </button>
                                            </div>
                                        ))}
                                    </details>
                                )}
                                {data.devices.length > 1 && (
                                    <button
                                        class="plain red"
                                        onClick={() =>
                                            confirm(
                                                'Disconnect all devices?',
                                                'Every device will need a new password.',
                                                'revoke-all',
                                            )
                                        }
                                    >
                                        Revoke all passwords
                                    </button>
                                )}
                            </section>
                        </>
                    ) : account ? (
                        <>
                            <h1>My account</h1>
                            <Profile data={data} show={show} run={run} />
                            <Appearance />
                            <section class="card">
                                <h2>
                                    <LockKeyhole />
                                    Sign-in
                                </h2>
                                <div class="item">
                                    <Avatar name={data.login} />
                                    <b>{data.login}</b>
                                    <button onClick={() => show('password')}>
                                        Change password
                                    </button>
                                </div>
                            </section>
                        </>
                    ) : !current ? (
                        <section class="card">
                            <h1>No calendars yet</h1>
                            <p>
                                Create one or open an invitation from a friend.
                            </p>
                            <button
                                class="primary"
                                onClick={() => show('create')}
                            >
                                <CalendarPlus />{' '}
                                {draft ? 'Continue calendar' : 'New calendar'}
                            </button>
                        </section>
                    ) : (
                        <>
                            <div class="row headline">
                                <div>
                                    <h1>
                                        <span
                                            class="tile calendar-tile"
                                            style={{
                                                '--calendar': current.color,
                                            }}
                                        >
                                            <CalendarDays />
                                        </span>
                                        {current.title}
                                    </h1>
                                    <div class="meta">
                                        {current.events}{' '}
                                        {current.events === 1
                                            ? 'event'
                                            : 'events'}{' '}
                                        · {members.length}{' '}
                                        {members.length === 1
                                            ? 'member'
                                            : 'members'}{' '}
                                        · {roles[current.role]}
                                    </div>
                                </div>
                                {owner && (
                                    <button
                                        class="icon"
                                        aria-label="Calendar settings"
                                        onClick={() => show('update')}
                                    >
                                        <Settings2 />
                                    </button>
                                )}
                            </div>
                            <section class="card">
                                <div class="row">
                                    <h2>
                                        <Users />
                                        Members
                                    </h2>
                                    {owner && (
                                        <button
                                            class="primary"
                                            onClick={() => show('invite')}
                                        >
                                            <UserPlus />
                                            Invite
                                        </button>
                                    )}
                                </div>
                                {members.map((m) => (
                                    <div class="item" key={m.login}>
                                        <Avatar name={m.login} />
                                        <b>
                                            {m.display || m.login}
                                            {m.display &&
                                                m.display !== m.login && (
                                                    <small> @{m.login}</small>
                                                )}
                                            {m.login === data.login && (
                                                <small> (you)</small>
                                            )}
                                        </b>
                                        {owner && m.role !== 'owner' ? (
                                            <>
                                                {m.managed ? (
                                                    <>
                                                        <span class="badge">
                                                            Read only
                                                        </span>
                                                        <button
                                                            disabled={
                                                                !!m.blocked
                                                            }
                                                            onClick={() =>
                                                                run('issue', {
                                                                    login: m.login,
                                                                })
                                                            }
                                                        >
                                                            {m.connected
                                                                ? 'Replace device'
                                                                : 'Connect'}
                                                        </button>
                                                        {!!m.connected && (
                                                            <button
                                                                class="plain red"
                                                                onClick={() =>
                                                                    confirm(
                                                                        'Disconnect device?',
                                                                        m.login +
                                                                            ' will need a new connection link.',
                                                                        'disconnect',
                                                                        {
                                                                            login: m.login,
                                                                        },
                                                                    )
                                                                }
                                                            >
                                                                Disconnect
                                                            </button>
                                                        )}
                                                    </>
                                                ) : (
                                                    <Choose
                                                        label={
                                                            'Role for ' +
                                                            m.login
                                                        }
                                                        compact
                                                        options={accessOptions}
                                                        value={m.role}
                                                        disabled={!!m.blocked}
                                                        locked={busy}
                                                        pick={(role) =>
                                                            run('role', {
                                                                login: m.login,
                                                                role,
                                                            })
                                                        }
                                                    />
                                                )}
                                                <button
                                                    class="plain"
                                                    onClick={() =>
                                                        m.blocked
                                                            ? run('unblock', {
                                                                  login: m.login,
                                                              })
                                                            : confirm(
                                                                  'Block member?',
                                                                  m.login +
                                                                      ' will lose access to this calendar and its subscription link.',
                                                                  'block',
                                                                  {
                                                                      login: m.login,
                                                                  },
                                                              )
                                                    }
                                                >
                                                    {m.blocked
                                                        ? 'Unblock'
                                                        : 'Block'}
                                                </button>
                                                <button
                                                    class="icon red"
                                                    aria-label={
                                                        'Remove ' + m.login
                                                    }
                                                    onClick={() =>
                                                        confirm(
                                                            'Remove member?',
                                                            m.login +
                                                                ' will need a new invitation to rejoin.',
                                                            'remove',
                                                            { login: m.login },
                                                        )
                                                    }
                                                >
                                                    <Trash2 />
                                                </button>
                                            </>
                                        ) : (
                                            <span class="badge">
                                                {roles[m.role]}
                                            </span>
                                        )}
                                    </div>
                                ))}
                                {current.invites.map((i) => (
                                    <div class="item">
                                        <Link2 />
                                        <b>
                                            {i.reusable ? (
                                                'Household link · Can edit'
                                            ) : (
                                                <>
                                                    Invite · {roles[i.role]}{' '}
                                                    <small>
                                                        {' '}
                                                        · Expires{' '}
                                                        {new Date(
                                                            i.expires * 1000,
                                                        ).toLocaleDateString()}
                                                    </small>
                                                </>
                                            )}
                                        </b>
                                        {!i.reusable && (
                                            <button
                                                class="plain"
                                                onClick={() =>
                                                    confirm(
                                                        'Replace invitation?',
                                                        'The old invitation will stop working.',
                                                        'rotate-invite',
                                                        { id: i.id },
                                                    )
                                                }
                                            >
                                                Replace
                                            </button>
                                        )}
                                        <button
                                            class="plain red"
                                            onClick={() =>
                                                confirm(
                                                    'Revoke invitation?',
                                                    'Anyone with this link will need a new invitation.',
                                                    'revoke-invite',
                                                    {
                                                        id: i.id,
                                                    },
                                                )
                                            }
                                        >
                                            Revoke
                                        </button>
                                    </div>
                                ))}
                            </section>
                            <Notifications
                                busy={busy}
                                data={data}
                                calendar={current}
                                run={run}
                                account={() => nav('account')}
                            />
                            <section class="card">
                                <h2>
                                    <Link2 />
                                    Read-only subscription
                                </h2>
                                <p>
                                    Use an iCalendar link with Google Calendar
                                    or Outlook. Anyone with the link can read
                                    this calendar.
                                </p>
                                <div class="actions">
                                    <a
                                        class="export"
                                        download={current.title + '.ics'}
                                        href={
                                            '/api/export/' + current.id + '.ics'
                                        }
                                    >
                                        <Download /> Download .ics
                                    </a>
                                    {current.feed ? (
                                        <>
                                            <button
                                                onClick={() =>
                                                    confirm(
                                                        'Replace link?',
                                                        'The current subscription will stop working.',
                                                        'feed',
                                                    )
                                                }
                                            >
                                                <RefreshCw />
                                                Replace link
                                            </button>
                                            <button
                                                class="plain red"
                                                onClick={() =>
                                                    confirm(
                                                        'Revoke link?',
                                                        'Subscribers will stop receiving updates.',
                                                        'revoke-feed',
                                                    )
                                                }
                                            >
                                                Revoke link
                                            </button>
                                        </>
                                    ) : (
                                        <button onClick={feed}>
                                            <Link2 /> Create link
                                        </button>
                                    )}
                                </div>
                            </section>
                        </>
                    )}
                </main>
            </div>
            {modal && (
                <Dialog title={title} close={dismiss} busy={busy}>
                    {modal.kind === 'confirm' && (
                        <>
                            <p>{modal.text}</p>
                            <div class="actions">
                                <button disabled={busy} onClick={dismiss}>
                                    Cancel
                                </button>
                                <button
                                    class="danger"
                                    disabled={busy}
                                    onClick={() => run(modal.op, modal.fields)}
                                >
                                    {modal.op === 'remove' ? (
                                        <Trash2 />
                                    ) : modal.op === 'block' ? (
                                        <Ban />
                                    ) : modal.op.startsWith('rev') ? (
                                        <ShieldOff />
                                    ) : modal.op === 'disconnect' ? (
                                        <Unplug />
                                    ) : (
                                        <RefreshCw />
                                    )}
                                    {modal.title.replace(/\?$/, '')}
                                </button>
                            </div>
                        </>
                    )}
                    {['create', 'update'].includes(modal.kind) && (
                        <CalendarForm
                            busy={busy}
                            draft={draft}
                            updateDraft={updateDraft}
                            discard={() => {
                                clearDraft();
                                dismiss();
                            }}
                            calendar={modal.kind === 'update' ? current : null}
                            submit={submit}
                        />
                    )}
                    {modal.kind === 'profile' && (
                        <form onSubmit={submit('profile')}>
                            <ProfileFields profile={data} personal />
                            <button class="primary">Save profile</button>
                        </form>
                    )}
                    {modal.kind === 'password' && (
                        <form onSubmit={submit('password')}>
                            <p>
                                This signs out other browsers and revokes the
                                initial connection password.
                            </p>
                            <Field
                                label="Current password"
                                name="current"
                                type="password"
                                autoComplete="current-password"
                            />
                            <Field
                                label="New password"
                                name="password"
                                minLength={12}
                                type="password"
                                autoComplete="new-password"
                            />
                            <button class="primary">Save password</button>
                        </form>
                    )}
                    {modal.kind === 'device' && (
                        <form
                            onSubmit={(e) =>
                                submit(
                                    e.submitter?.value === 'pairing'
                                        ? 'pairing'
                                        : 'device',
                                )(e)
                            }
                        >
                            <Field
                                label="Device name"
                                name="title"
                                placeholder="My phone"
                                maxLength={60}
                            />
                            <button class="primary">
                                <KeyRound />
                                Generate password
                            </button>
                            <button value="pairing">
                                <QrCode />
                                Connect by QR code
                            </button>
                            {data.pairing && (
                                <small>
                                    A new code cancels the pending link for{' '}
                                    {data.pairing}.
                                </small>
                            )}
                        </form>
                    )}
                    {modal.kind === 'invite' && (
                        <InviteForm
                            submit={submit}
                            hasLink={current.invites.some((i) => i.reusable)}
                        />
                    )}
                    {modal.kind === 'secret' && (
                        <>
                            {modal.op === 'device' ? (
                                <>
                                    <p>
                                        Choose CalDAV in your calendar app.
                                        Enter these details to sync all
                                        calendars you can access.
                                    </p>
                                    <CopyValue
                                        label="Server"
                                        value={origin + '/caldav/'}
                                    />
                                    <CopyValue
                                        label="Username"
                                        value={data.davUsername}
                                    />
                                </>
                            ) : (
                                <p>
                                    {modal.op === 'pairing'
                                        ? 'Scan once within 15 minutes to sync all your calendars on another device. Keep this code private.'
                                        : modal.op === 'issue'
                                          ? 'Scan on the new device within 15 minutes. Redeeming this link replaces any connected device.'
                                          : modal.op === 'household'
                                            ? 'Anyone with this link can join and edit. Share it only with people you trust.'
                                            : modal.op === 'invite'
                                              ? 'Share this link privately. It expires in seven days.'
                                              : 'Add this URL as a calendar subscription.'}
                                </p>
                            )}
                            <CopyValue
                                label={
                                    modal.op === 'device'
                                        ? 'Device password'
                                        : 'Link'
                                }
                                value={modal.value}
                            />
                            {modal.op !== 'device' && (
                                <QR value={modal.value} />
                            )}
                            {modal.op === 'device' && (
                                <DeviceGuide
                                    login={data.davUsername}
                                    principal={data.principal}
                                    password={modal.value}
                                />
                            )}
                            {modal.op === 'feed' && (
                                <DeviceGuide subscription />
                            )}
                            {modal.op === 'pairing' &&
                                ['localhost', '127.0.0.1', '[::1]'].includes(
                                    location.hostname,
                                ) && (
                                    <p role="alert">
                                        Your phone can’t reach localhost. Open
                                        Qualendar at its network HTTPS address
                                        and create a new code.
                                    </p>
                                )}
                            <p class="notice">
                                <ShieldCheck />
                                {modal.op === 'pairing'
                                    ? 'You can cancel this link under Devices.'
                                    : 'Copy it now. You won’t see it again.'}
                            </p>
                            <div class="done">
                                <button class="primary" onClick={dismiss}>
                                    Done
                                </button>
                            </div>
                        </>
                    )}
                    {warning}
                </Dialog>
            )}
        </>
    );
}
function Appearance() {
    const [theme, setTheme] = useState(
        document.documentElement.dataset.preference || 'system',
    );
    function change(value) {
        document.documentElement.dataset.preference = value;
        try {
            localStorage.setItem('theme', value);
        } catch {}
        setTheme(value);
    }
    return (
        <section class="card">
            <h2>
                <Palette />
                Appearance
            </h2>
            <Choose
                label="Theme"
                value={theme}
                pick={change}
                options={[
                    ['system', 'Use system setting', Monitor],
                    ['light', 'Light', Sun],
                    ['dark', 'Dark', Moon],
                ]}
            />
        </section>
    );
}
function Root() {
    const [hash, set] = useState(location.hash.slice(1));
    useEffect(() => {
        const update = () => set(location.hash.slice(1));
        window.addEventListener('hashchange', update);
        return () => window.removeEventListener('hashchange', update);
    }, []);
    const params = new URLSearchParams(hash);
    const pair = params.get('pair');
    const code = pair || params.get('claim');
    const action = ['verify', 'reset', 'resend', 'forgot', 'register'].find(
        (name) => params.has(name),
    );
    if (action)
        return (
            <AccessPage
                key={hash}
                action={action}
                token={params.get(action)}
                api={api}
                Brand={Brand}
                Field={Field}
            />
        );
    return code ? (
        <Claim
            key={hash}
            personal={!!pair}
            token={code}
            api={api}
            Brand={Brand}
            Copy={CopyValue}
        />
    ) : (
        <App />
    );
}
render(<Root />, document.querySelector('#app'));
