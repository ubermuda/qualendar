import { useEffect, useLayoutEffect, useRef, useState } from 'preact/hooks';
import { Check, LoaderCircle, X } from 'lucide-preact';

export function Feedback({ busy, message, inline = false }) {
    const [waiting, wait] = useState(false);
    useEffect(() => {
        if (!busy) {
            wait(false);
            return;
        }
        const timer = setTimeout(() => wait(true), 250);
        return () => clearTimeout(timer);
    }, [busy]);
    const progress = waiting && busy;
    const label = progress ? 'Saving…' : !busy && message;
    return (
        <div role="status" aria-atomic="true" class={inline ? '' : 'feedback'}>
            {label && (
                <span class={inline ? 'waiting' : ''}>
                    {progress ? (
                        <LoaderCircle class="spinner" aria-hidden="true" />
                    ) : (
                        <Check aria-hidden="true" />
                    )}
                    {inline ? <span class="sr">{label}</span> : label}
                </span>
            )}
        </div>
    );
}

export function Dialog({ title, close, children, busy = false }) {
    const ref = useRef();
    useLayoutEffect(() => {
        const dialog = ref.current;
        const opener = document.activeElement;
        dialog.showModal();
        dialog
            .querySelector(
                'input:not([type=hidden]):not([readonly]),.choice-button',
            )
            ?.focus();
        return () => {
            dialog.close();
            if (
                opener instanceof HTMLElement &&
                opener.isConnected &&
                opener !== document.body
            )
                opener.focus({ preventScroll: true });
            else
                document
                    .querySelector('nav .chosen')
                    ?.focus({ preventScroll: true });
        };
    }, []);
    return (
        <dialog
            ref={ref}
            aria-busy={busy}
            onCancel={(e) => {
                e.preventDefault();
                if (!busy) close();
            }}
            aria-label={title}
        >
            <div class="row">
                <h2>{title}</h2>
                <button
                    class="icon"
                    disabled={busy}
                    onClick={close}
                    aria-label="Close"
                >
                    <X />
                </button>
                <Feedback busy={busy} inline />
            </div>
            {children}
        </dialog>
    );
}

// Only a new calendar's name and color may enter browser storage.
export function useCalendarDraft(login, colors) {
    const key = login ? 'qualendar.new-calendar.' + login : null;
    const [draft, set] = useState(null);
    useEffect(() => {
        let saved = null;
        try {
            const value = key && JSON.parse(sessionStorage.getItem(key));
            if (
                typeof value?.title === 'string' &&
                colors.includes(value.color)
            )
                saved = { title: value.title.slice(0, 80), color: value.color };
        } catch {}
        set(saved);
    }, [key]);
    function update(title, color) {
        const value = title || color !== colors[1] ? { title, color } : null;
        set(value);
        try {
            if (value) sessionStorage.setItem(key, JSON.stringify(value));
            else sessionStorage.removeItem(key);
        } catch {} // In private contexts the in-memory draft still works.
    }
    return [draft, update, () => update('', colors[1])];
}
