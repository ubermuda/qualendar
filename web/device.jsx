import { useState } from 'preact/hooks';
import { devices, subscriptions, profileSteps, feedNote } from './guides.mjs';
import { Choose } from './choose';
import {
    Download,
    ChevronRight,
    CalendarDays,
    Monitor,
    Smartphone,
    Globe,
    Mail,
} from 'lucide-preact';

// Build a profile locally while the one-time device password is visible.
// The secret never appears in a URL or a persistent browser store.
export function profile(login, password, principal) {
    const id = () => crypto.randomUUID().toUpperCase();
    const account = id(),
        container = id();
    const escape = (v) =>
        v
            .replaceAll('&', '&amp;')
            .replaceAll('<', '&lt;')
            .replaceAll('>', '&gt;');
    const string = (key, value) =>
        '<key>' + key + '</key><string>' + escape(value) + '</string>';
    const common = (type, uuid) =>
        string('PayloadType', type) +
        string('PayloadUUID', uuid) +
        string('PayloadIdentifier', 'app.qualendar.' + uuid) +
        string('PayloadDisplayName', 'Qualendar · ' + login) +
        '<key>PayloadVersion</key><integer>1</integer>';
    const ssl = location.protocol === 'https:';
    const content = [
        '<?xml version="1.0" encoding="UTF-8"?>',
        '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">',
        '<plist version="1.0"><dict>',
        common('Configuration', container),
        '<key>PayloadContent</key><array><dict>',
        common('com.apple.caldav.account', account),
        string('CalDAVAccountDescription', 'Qualendar'),
        string('CalDAVHostName', location.hostname),
        '<key>CalDAVPort</key><integer>' +
            (location.port || (ssl ? '443' : '80')) +
            '</integer>',
        string(
            'CalDAVPrincipalURL',
            location.origin + '/caldav/principals/' + principal + '/',
        ),
        '<key>CalDAVUseSSL</key>' + (ssl ? '<true/>' : '<false/>'),
        string('CalDAVUsername', login),
        string('CalDAVPassword', password),
        '</dict></array></dict></plist>',
    ].join('\n');
    const link = document.createElement('a');
    link.href = URL.createObjectURL(
        new Blob([content], { type: 'application/x-apple-aspen-config' }),
    );
    link.download = 'Qualendar.mobileconfig';
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 30000);
}
const icons = {
    ios: Smartphone,
    mac: CalendarDays,
    davx5: Smartphone,
    thunderbird: Monitor,
    fantastical: CalendarDays,
    fastmail: Mail,
    other: Globe,
    google: CalendarDays,
    outlook: Monitor,
    subscribe: Globe,
};

export function suggestedApp() {
    const ua = navigator.userAgent;
    if (/Android/.test(ua)) return 'davx5';
    if (
        /iPhone|iPad/.test(ua) ||
        (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1)
    )
        return 'ios';
    return /Macintosh/.test(ua) ? 'mac' : 'thunderbird';
}

export function AppPicker({ app, choose, guides = devices }) {
    return (
        <Choose
            label="Calendar app"
            value={app}
            pick={choose}
            options={guides.map(([key, title]) => [key, title, icons[key]])}
        />
    );
}

export function DeviceGuide({
    login,
    principal,
    password,
    subscription = false,
    initialApp,
}) {
    const guides = subscription ? subscriptions : devices;
    const [app, choose] = useState(
        initialApp || (subscription ? 'google' : suggestedApp()),
    );
    const [, , steps] = guides.find(([key]) => key === app);
    return (
        <details class="instructions" open={!!initialApp}>
            <summary>
                <ChevronRight aria-hidden="true" />
                Setup instructions
            </summary>
            <AppPicker app={app} choose={choose} guides={guides} />
            <ol>
                {steps.map((step) => (
                    <li key={step}>{step}</li>
                ))}
            </ol>
            {subscription && <p>{feedNote}</p>}
            {app === 'mac' && (
                <details key={app}>
                    <summary>
                        <ChevronRight aria-hidden="true" />
                        Advanced server settings
                    </summary>
                    <p>
                        Use <b>{location.hostname}</b> as the server,{' '}
                        <b>/caldav/</b> as the path and{' '}
                        <b>
                            {location.port ||
                                (location.protocol === 'https:' ? '443' : '80')}
                        </b>{' '}
                        as the port.
                    </p>
                </details>
            )}
            {profileSteps[app] && window.isSecureContext && (
                <details key={'profile-' + app}>
                    <summary>
                        <ChevronRight aria-hidden="true" />
                        Use an Apple profile instead
                    </summary>
                    <p>
                        Download only on your own device. The unsigned profile
                        contains your device password.
                    </p>
                    <button
                        type="button"
                        onClick={() => profile(login, password, principal)}
                    >
                        <Download /> Download Apple profile
                    </button>
                    <p>
                        {profileSteps[app]} Delete the file after installation.
                    </p>
                </details>
            )}
            {location.protocol !== 'https:' && (
                <p role="alert">Use HTTPS before connecting over a network.</p>
            )}
        </details>
    );
}
