import { useState, useEffect } from 'preact/hooks';
import {
    Search,
    SearchX,
    ChevronDown,
    ChevronLeft,
    ChevronRight,
    ShieldCheck,
    Ban,
    CircleCheck,
    Mail,
    MailCheck,
    MailQuestion,
    Send,
    KeyRound,
    UserMinus,
    UserRoundPen,
    Trash2,
    Pencil,
    Check,
    Smartphone,
    CircleAlert,
    Bell,
    Users,
    CalendarDays,
    ArrowRight,
    AtSign,
} from 'lucide-preact';

const fields = (e) => Object.fromEntries(new FormData(e.currentTarget));
export function AccessPage({ action, token, api, Brand, Field }) {
    const [busy, setBusy] = useState(false),
        [error, fail] = useState(''),
        [sent, setSent] = useState('');
    const setup =
        action === 'verify' &&
        new URLSearchParams(location.hash.slice(1)).has('setup');
    const title = {
        register: 'Create an account',
        reset: 'Choose a new password',
        forgot: 'Reset your password',
        verify: setup ? 'Finish signing up' : 'Verify your email',
        resend: 'Resend verification',
    }[action];
    async function send(e) {
        e.preventDefault();
        if (busy) return;
        setBusy(true);
        try {
            const body = fields(e);
            if (action === 'reset') body.enabled = !!body.enabled;
            if (token) body.token = token;
            await api(action, body);
            history.replaceState(null, '', '/');
            setSent(
                action === 'verify'
                    ? 'Your email is verified.'
                    : action === 'reset'
                      ? 'Your password has been changed.'
                      : 'If the address is eligible, a link will arrive in your inbox.',
            );
        } catch (e) {
            fail(e.message);
        } finally {
            setBusy(false);
        }
    }
    return (
        <main class="center">
            <section class="card login">
                <Brand />
                <h2>{sent ? 'All done' : title}</h2>
                {sent ? (
                    <p>{sent}</p>
                ) : (
                    <form onSubmit={send}>
                        {action === 'register' && (
                            <>
                                <Field
                                    label="Your name"
                                    name="display"
                                    maxLength={80}
                                />
                                <Field
                                    label="Username"
                                    name="login"
                                    pattern="[a-z0-9_\-]{2,32}"
                                    autoComplete="username"
                                />
                                <small>
                                    Use 2–32 lowercase letters, digits,
                                    underscores or hyphens.
                                </small>
                            </>
                        )}
                        {['register', 'forgot', 'resend'].includes(action) && (
                            <Field
                                label="Email"
                                type="email"
                                name="email"
                                autoComplete="email"
                            />
                        )}
                        {(setup || action === 'reset') && (
                            <Field
                                label="New password"
                                name="password"
                                type="password"
                                minLength={12}
                                autoComplete="new-password"
                                placeholder="At least 12 characters"
                            />
                        )}
                        {action === 'reset' && (
                            <label class="check">
                                <input type="checkbox" name="enabled" />{' '}
                                Disconnect all calendar apps
                            </label>
                        )}
                        {error && <p role="alert">{error}</p>}
                        <button class="primary" disabled={busy}>
                            {action === 'reset'
                                ? 'Save password'
                                : action === 'verify'
                                  ? 'Verify email'
                                  : 'Send link'}{' '}
                            <ArrowRight />
                        </button>
                    </form>
                )}
                {action === 'register' && (
                    <a href="#resend">Resend verification</a>
                )}
                <a href="/">Back to Qualendar</a>
            </section>
        </main>
    );
}

export function ProfileFields({ profile, personal = false }) {
    const [email, change] = useState(profile.email || '');
    return (
        <>
            <label>
                Name
                <input
                    required
                    name="display"
                    defaultValue={profile.display || profile.login}
                    maxLength={80}
                />
            </label>
            <label>
                Email
                <input
                    type="email"
                    name="email"
                    value={email}
                    onInput={(e) => change(e.target.value)}
                    placeholder="Optional"
                />
            </label>
            {personal && email !== (profile.email || '') && (
                <>
                    <small>
                        Changing your email clears notification preferences
                        until you opt in again.
                    </small>
                    <label>
                        Current password
                        <input
                            required
                            name="current"
                            type="password"
                            autoComplete="current-password"
                        />
                    </label>
                </>
            )}
        </>
    );
}

export function Profile({ data, show, run }) {
    const [sent, set] = useState(false);
    return (
        <section class="card">
            <div class="row">
                <h2>
                    <AtSign />
                    Profile
                </h2>
                <button onClick={() => show('profile')}>Edit profile</button>
            </div>
            <div class="item">
                <b>{data.display || data.login}</b>
                <span class="badge">@{data.login}</span>
            </div>
            {!!data.email && (
                <div class="item">
                    <b>{data.email}</b>
                    {data.verified ? (
                        <span class="badge">Verified</span>
                    ) : data.mail ? (
                        <button
                            disabled={sent}
                            onClick={async () => {
                                if (await run('send-verification')) set(true);
                            }}
                        >
                            {sent
                                ? 'Verification requested'
                                : 'Send verification'}
                        </button>
                    ) : (
                        <small>Unverified</small>
                    )}
                </div>
            )}
        </section>
    );
}
export function Notifications({ calendar, data, run, account, busy }) {
    if (!data.mail) return null;
    return (
        <section class="card">
            <h2>
                <Bell />
                Event notifications
            </h2>
            {data.verified ? (
                <label class="check">
                    <input
                        type="checkbox"
                        disabled={busy}
                        checked={!!calendar.notify}
                        onChange={(e) =>
                            run('notifications', {
                                enabled: e.currentTarget.checked,
                            })
                        }
                    />{' '}
                    Email me when someone else adds an event.
                </label>
            ) : (
                <p>
                    <button class="plain" onClick={account}>
                        Verify your email in My account
                    </button>{' '}
                    to get new event alerts.
                </p>
            )}
        </section>
    );
}

const operations = {
    edit: [UserRoundPen, 'Account updated'],
    verify: [MailCheck, 'Email verified'],
    resend: [Send, 'Verification requested'],
    'force-change': [KeyRound, 'Password change required'],
    'delete-user': [Trash2, 'Account deleted'],
    rename: [Pencil, 'Calendar renamed'],
    'delete-calendar': [Trash2, 'Calendar deleted'],
    promote: [ShieldCheck, 'Owner added'],
    block: [Ban, 'Member blocked'],
    unblock: [CircleCheck, 'Access restored'],
    remove: [UserMinus, 'Member removed'],
};
function Operation({ op, confirm = false }) {
    const Icon =
        confirm && ['rename', 'edit'].includes(op) ? Check : operations[op][0];
    return <Icon aria-hidden="true" />;
}
function count(n, word) {
    return n + ' ' + word + (n === 1 ? '' : 's');
}
export function Admin({ api, data, load, Dialog, Avatar, notify }) {
    const [info, set] = useState(null),
        [tab, select] = useState('users'),
        [query, search] = useState(''),
        [action, ask] = useState(null),
        [error, fail] = useState(''),
        [busy, wait] = useState(false),
        [page, go] = useState(0);
    async function reload() {
        set(await api('admin'));
    }
    useEffect(() => {
        reload().catch((e) => fail(e.message));
    }, []);
    function open(op, label, who, extra = {}) {
        fail('');
        ask({ op, label, who, ...extra });
    }
    const close = () => {
        if (!busy) {
            ask(null);
            fail('');
        }
    };
    async function submit(e) {
        e.preventDefault();
        if (busy) return;
        const { op, login, calendar } = action;
        const body = { login, calendar, ...fields(e) };
        if (op === 'edit' && login !== data.login && !action.profile.pending)
            body.admin = !!body.admin;
        wait(true);
        notify('');
        let committed = false;
        try {
            await api('admin/' + op, body);
            committed = true;
            ask(null);
            fail('');
            await Promise.all([reload(), load()]);
            notify(operations[op][1]);
        } catch (e) {
            fail(
                committed
                    ? 'Saved. Reload to see the latest changes.'
                    : e.message,
            );
        } finally {
            wait(false);
        }
    }
    const warning = error && <p role="alert">{error}</p>;
    if (!info) return warning || <p>Loading…</p>;
    const items = info[tab].filter((i) =>
        [i.login, i.display, i.email, i.title].some((value) =>
            value?.toLowerCase().includes(query.trim().toLowerCase()),
        ),
    );
    const last = Math.max(0, Math.ceil(items.length / 15) - 1);
    const index = Math.min(last, page);
    return (
        <>
            <div class="headline">
                <h1>
                    <span class="tile admin-tile">
                        <ShieldCheck aria-hidden="true" />
                    </span>
                    Administration
                </h1>
            </div>
            <section class="card administration">
                <div
                    class="switcher"
                    data-view={tab}
                    role="group"
                    aria-label="Manage"
                >
                    {[
                        ['users', 'People', Users],
                        ['calendars', 'Calendars', CalendarDays],
                    ].map(([type, label, Icon]) => (
                        <button
                            key={type}
                            aria-pressed={tab === type}
                            class={tab === type ? 'chosen' : ''}
                            onClick={() => {
                                if (type === tab) return;
                                select(type);
                                search('');
                                go(0);
                            }}
                        >
                            <Icon aria-hidden="true" />
                            {label} <span>{info[type].length}</span>
                        </button>
                    ))}
                </div>
                <div class="search">
                    <Search aria-hidden="true" />
                    <input
                        aria-label="Search"
                        type="search"
                        placeholder={
                            tab === 'users'
                                ? 'Search by name, username or email'
                                : 'Search calendars'
                        }
                        value={query}
                        onInput={(e) => {
                            search(e.target.value);
                            go(0);
                        }}
                    />
                </div>
                {!action && warning}
                <div class="results" key={tab}>
                    {items.slice(index * 15, index * 15 + 15).map((item) => {
                        if (tab === 'users') {
                            const u = item,
                                who = u.login;
                            const button = (op, label) => (
                                <button
                                    class={op === 'delete-user' ? 'red' : ''}
                                    onClick={() =>
                                        open(op, label, who, {
                                            login: who,
                                            profile: u,
                                        })
                                    }
                                >
                                    <Operation op={op} />
                                    {label}
                                </button>
                            );
                            const EmailIcon = !u.email
                                ? Mail
                                : u.verified
                                  ? MailCheck
                                  : MailQuestion;
                            return (
                                <details key={who}>
                                    <summary>
                                        <Avatar name={who} />
                                        <span class="identity">
                                            <strong>{u.display || who}</strong>
                                            <small>
                                                @{who} ·{' '}
                                                {count(u.devices, 'device')}
                                            </small>
                                        </span>
                                        {!!u.admin && (
                                            <span class="badge">
                                                <ShieldCheck aria-hidden="true" />
                                                Admin
                                            </span>
                                        )}
                                        <ChevronDown
                                            class="caret"
                                            aria-hidden="true"
                                        />
                                    </summary>
                                    <div class="record">
                                        <p>
                                            <EmailIcon aria-hidden="true" />
                                            {u.email || 'No email'}{' '}
                                            {u.email &&
                                                (u.verified
                                                    ? ' · Verified'
                                                    : ' · Unverified')}
                                        </p>
                                        {!!u.mustChange && (
                                            <p>
                                                <CircleAlert aria-hidden="true" />
                                                Password change required
                                            </p>
                                        )}
                                        <div class="actions">
                                            {button('edit', 'Edit account')}
                                            {!!u.email && !u.verified && (
                                                <>
                                                    {!u.pending &&
                                                        button(
                                                            'verify',
                                                            'Mark verified',
                                                        )}
                                                    {!!data.mail &&
                                                        button(
                                                            'resend',
                                                            'Resend verification',
                                                        )}
                                                </>
                                            )}
                                            {who !== data.login && (
                                                <>
                                                    {button(
                                                        'force-change',
                                                        'Require new password',
                                                    )}
                                                    {button(
                                                        'delete-user',
                                                        'Delete account',
                                                    )}
                                                </>
                                            )}
                                        </div>
                                    </div>
                                </details>
                            );
                        }
                        const c = item;
                        const owners = c.members.filter(
                            (m) => m.role === 'owner' && !m.blocked,
                        );
                        const calendarAction = (op, label, text = label) => (
                            <button
                                class={op === 'delete-calendar' ? 'red' : ''}
                                onClick={() =>
                                    open(op, label, c.title, { calendar: c.id })
                                }
                            >
                                <Operation op={op} />
                                {text}
                            </button>
                        );
                        return (
                            <details key={c.id}>
                                <summary>
                                    <span
                                        class="calendar-mark"
                                        style={{ '--calendar': c.color }}
                                    >
                                        <CalendarDays aria-hidden="true" />
                                    </span>
                                    <span class="identity">
                                        <strong>{c.title}</strong>
                                        <small>
                                            {count(c.members.length, 'member')}{' '}
                                            · {count(c.events, 'event')}
                                        </small>
                                    </span>
                                    <ChevronDown
                                        class="caret"
                                        aria-hidden="true"
                                    />
                                </summary>
                                <div class="record">
                                    <div class="actions">
                                        {calendarAction(
                                            'rename',
                                            'Rename calendar',
                                            'Rename',
                                        )}
                                        {calendarAction(
                                            'delete-calendar',
                                            'Delete calendar',
                                        )}
                                    </div>
                                    {c.members.map((m) => {
                                        const button = (op, label) => (
                                            <button
                                                class={
                                                    op === 'remove'
                                                        ? 'plain red'
                                                        : 'plain'
                                                }
                                                onClick={() =>
                                                    open(
                                                        op,
                                                        label,
                                                        m.login +
                                                            ' · ' +
                                                            c.title,
                                                        {
                                                            login: m.login,
                                                            calendar: c.id,
                                                        },
                                                    )
                                                }
                                            >
                                                <Operation op={op} />
                                                {label}
                                            </button>
                                        );
                                        const Role = m.blocked
                                            ? Ban
                                            : m.managed
                                              ? Smartphone
                                              : m.role === 'owner'
                                                ? ShieldCheck
                                                : null;
                                        return (
                                            <div class="item" key={m.login}>
                                                <Avatar name={m.login} />
                                                <span class="identity">
                                                    <strong>{m.login}</strong>
                                                    <small>
                                                        {Role && (
                                                            <Role aria-hidden="true" />
                                                        )}
                                                        {m.blocked
                                                            ? 'Blocked'
                                                            : m.managed
                                                              ? 'Managed device'
                                                              : {
                                                                    reader: 'Read only',
                                                                    editor: 'Can edit',
                                                                    owner: 'Owner',
                                                                }[m.role]}
                                                    </small>
                                                </span>
                                                {owners.length === 1 &&
                                                owners[0] === m ? (
                                                    <small class="badge">
                                                        Only active owner
                                                    </small>
                                                ) : (
                                                    <div class="actions">
                                                        {!m.blocked &&
                                                            !m.managed &&
                                                            m.role !==
                                                                'owner' &&
                                                            button(
                                                                'promote',
                                                                'Make owner',
                                                            )}
                                                        {m.blocked
                                                            ? button(
                                                                  'unblock',
                                                                  'Unblock',
                                                              )
                                                            : button(
                                                                  'block',
                                                                  'Block',
                                                              )}
                                                        {button(
                                                            'remove',
                                                            'Remove',
                                                        )}
                                                    </div>
                                                )}
                                            </div>
                                        );
                                    })}
                                </div>
                            </details>
                        );
                    })}
                    {!items.length && (
                        <div class="empty-result" role="status">
                            <SearchX aria-hidden="true" />
                            <p>
                                No matching{' '}
                                {tab === 'users' ? 'people' : 'calendars'}.
                            </p>
                            {query && (
                                <button
                                    onClick={() => {
                                        search('');
                                        go(0);
                                    }}
                                >
                                    Clear search
                                </button>
                            )}
                        </div>
                    )}
                </div>
                {last > 0 && (
                    <div class="row">
                        <button disabled={!index} onClick={() => go(index - 1)}>
                            <ChevronLeft /> Previous
                        </button>
                        {index + 1} / {last + 1}
                        <button
                            disabled={index === last}
                            onClick={() => go(index + 1)}
                        >
                            Next <ChevronRight />
                        </button>
                    </div>
                )}
            </section>
            {action && (
                <Dialog title={action.label} close={close} busy={busy}>
                    <form onSubmit={submit}>
                        <b>{action.who}</b>
                        {action.op === 'edit' ? (
                            <>
                                <ProfileFields profile={action.profile} />
                                {action.login !== data.login &&
                                    !action.profile.pending && (
                                        <label class="check">
                                            <input
                                                name="admin"
                                                type="checkbox"
                                                defaultChecked={
                                                    !!action.profile.admin
                                                }
                                            />{' '}
                                            Site administrator
                                        </label>
                                    )}
                            </>
                        ) : action.op === 'rename' ? (
                            <label>
                                Calendar name
                                <input
                                    required
                                    name="title"
                                    defaultValue={action.who}
                                    maxLength={80}
                                />
                            </label>
                        ) : (
                            <p>
                                {
                                    {
                                        'delete-user':
                                            'Deletes this account and every calendar with no remaining members. This cannot be undone.',
                                        'delete-calendar':
                                            'Deletes all events, managed profiles and invitations for this calendar. This cannot be undone.',
                                        promote:
                                            'This person can manage members and sharing.',
                                        'force-change':
                                            'The user will be signed out and must change their password at the next login.',
                                        verify: 'Only confirm if you independently verified ownership of this address.',
                                        resend: 'Send a new verification link to the account email.',
                                        block: 'Revokes this member’s access and subscription link.',
                                        unblock:
                                            'Restores this member’s access.',
                                        remove: 'Removes this member and permanently deletes their managed profile, if any.',
                                    }[action.op]
                                }
                            </p>
                        )}
                        {warning}
                        <button
                            class={
                                action.op.startsWith('delete') ||
                                ['remove', 'block'].includes(action.op)
                                    ? 'danger'
                                    : 'primary'
                            }
                            disabled={busy}
                        >
                            <Operation op={action.op} confirm />
                            {action.op === 'edit'
                                ? 'Save account'
                                : action.op === 'rename'
                                  ? 'Save name'
                                  : action.label}
                        </button>
                    </form>
                </Dialog>
            )}
        </>
    );
}
