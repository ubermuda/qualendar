import { profileSteps } from './guides.mjs';
import { Choose, accessOptions } from './choose';
import { Download, Link2, UserPlus, Smartphone } from 'lucide-preact';
const methods = [
    ['invite', 'One-time invitation', UserPlus],
    ['household', 'Reusable household link', Link2],
    ['managed', 'Managed device only', Smartphone],
];
import { DeviceGuide, AppPicker, suggestedApp, profile } from './device';
import { useState, useEffect, useRef } from 'preact/hooks';
import QRCode from 'qrcode';

export function QR({ value }) {
    const ref = useRef();
    useEffect(() => {
        QRCode.toCanvas(ref.current, value, {
            width: 184,
            margin: 4,
            color: { dark: '#33293b' },
        }).catch(() => {
            if (ref.current) ref.current.hidden = true;
        });
    }, [value]);
    return (
        <canvas
            class="qr"
            ref={ref}
            aria-label="Scan this link on your phone"
        />
    );
}
export function InviteForm({ submit, hasLink }) {
    const [op, choose] = useState('invite');
    const [role, setRole] = useState('reader');
    return (
        <form onSubmit={submit(op)}>
            <Choose
                label="How should they join?"
                value={op}
                options={methods}
                pick={choose}
            />
            {op === 'managed' ? (
                <>
                    <p>
                        This person can read the calendar from one device
                        without a web account. Connect it from the members list.
                    </p>
                    <label>
                        Username
                        <input
                            name="login"
                            required
                            minLength="2"
                            maxLength="32"
                            pattern="[a-z0-9_\-]+"
                        />
                    </label>
                    <small>
                        Use lowercase letters, digits, underscores or hyphens.
                    </small>
                    <button class="primary">Add member</button>
                </>
            ) : op === 'household' ? (
                <>
                    <p>
                        Anyone with the link can join and edit this calendar
                        until you revoke it.{' '}
                        {hasLink && 'Creating a new link disables the old one.'}
                    </p>
                    <button class="primary">
                        {hasLink
                            ? 'Replace household link'
                            : 'Create household link'}
                    </button>
                </>
            ) : (
                <>
                    <p>This link can be used once in the next seven days.</p>
                    <Choose
                        label="Access"
                        name="role"
                        value={role}
                        options={accessOptions}
                        pick={setRole}
                    />
                    <button class="primary">Create invitation</button>
                </>
            )}
        </form>
    );
}
export function Claim({ personal, token, api, Brand, Copy }) {
    const [credentials, set] = useState(null),
        [error, fail] = useState(''),
        [busy, setBusy] = useState(false);
    const [app, choose] = useState(suggestedApp);
    const [downloaded, markDownloaded] = useState(false);
    const apple = window.isSecureContext && !!profileSteps[app];
    async function claim(download = false) {
        if (busy) return;
        setBusy(true);
        try {
            const result = await api(personal ? 'pair' : 'claim', { token });
            set(result);
            history.replaceState(null, '', '/');
            if (download) {
                profile(result.davUsername, result.token, result.principal);
                markDownloaded(true);
            }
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
                <h2>
                    {personal
                        ? 'Connect your device'
                        : 'Connect a read-only calendar'}
                </h2>
                {credentials ? (
                    <>
                        {downloaded && (
                            <>
                                <p>
                                    {profileSteps[app]} Delete the file after
                                    installation.
                                </p>
                                <button
                                    onClick={() =>
                                        profile(
                                            credentials.davUsername,
                                            credentials.token,
                                            credentials.principal,
                                        )
                                    }
                                >
                                    <Download /> Download again
                                </button>
                                <button
                                    class="plain"
                                    onClick={() => markDownloaded(false)}
                                >
                                    Show manual setup
                                </button>
                            </>
                        )}
                        {!downloaded && (
                            <>
                                <p>
                                    Choose CalDAV in your calendar app and enter
                                    these details. You can only view this
                                    password once.
                                </p>
                                <Copy
                                    label="Server"
                                    value={location.origin + '/caldav/'}
                                />
                                <Copy
                                    label="Username"
                                    value={credentials.davUsername}
                                />
                                <Copy
                                    label="Device password"
                                    value={credentials.token}
                                />
                                <DeviceGuide
                                    initialApp={app}
                                    login={credentials.davUsername}
                                    principal={credentials.principal}
                                    password={credentials.token}
                                />
                            </>
                        )}
                        <a href="/">Done</a>
                    </>
                ) : (
                    <>
                        <p>
                            {personal
                                ? 'Get a password for this device to sync your calendars. Other devices will stay connected.'
                                : 'Redeem this one-time link to get your sign-in details. This will disconnect the previous device.'}
                        </p>
                        <AppPicker app={app} choose={choose} />
                        {apple && (
                            <>
                                <p>
                                    This unsigned profile contains your
                                    password. Install it only on your own
                                    device.
                                </p>
                                <button
                                    class="primary"
                                    disabled={busy}
                                    onClick={() => claim(true)}
                                >
                                    <Download />
                                    Download Apple profile
                                </button>
                            </>
                        )}
                        <button
                            class={apple ? '' : 'primary'}
                            disabled={busy}
                            onClick={() => claim()}
                        >
                            Get device password
                        </button>
                        {error && <p role="alert">{error}</p>}
                    </>
                )}
            </section>
        </main>
    );
}
