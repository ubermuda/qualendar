import { useId, useLayoutEffect, useRef, useState } from 'preact/hooks';
import { Check, ChevronDown, Eye, LoaderCircle, Pencil } from 'lucide-preact';

export const accessOptions = [
    ['reader', 'Read only', Eye],
    ['editor', 'Can edit', Pencil],
];

// Position a top-layer menu against the stationary container. A pressed
// button scales slightly and a dialog may scroll independently of the page.
function position(box, menu) {
    const rect = box.getBoundingClientRect();
    const viewport = window.visualViewport;
    const top = (viewport?.offsetTop || 0) + 8;
    const bottom = top + (viewport?.height || innerHeight) - 16;
    const below = bottom - rect.bottom - 6;
    const above = rect.top - top - 6;
    menu.style.width = rect.width + 'px';
    menu.style.left = rect.left + 'px';
    const up = below < menu.scrollHeight + 2 && above > below;
    menu.dataset.side = up ? 'above' : 'below';
    menu.style.maxHeight = Math.max(0, up ? above : below) + 'px';
    menu.style.top =
        (up ? rect.top - 6 - menu.offsetHeight : rect.bottom + 6) + 'px';
}

function Options({ box, options, initial, label, value, close, choose, id }) {
    const ref = useRef();
    const typed = useRef({ text: '', at: 0 });
    useLayoutEffect(() => {
        const menu = ref.current;
        menu.showPopover?.();
        const place = () => position(box.current, menu);
        place();
        menu.children[initial].focus({ preventScroll: true });
        menu.children[initial].scrollIntoView({ block: 'nearest' });
        const away = (e) => {
            if (!box.current.contains(e.target)) close(false);
        };
        const resize = new ResizeObserver(place);
        resize.observe(box.current);
        document.addEventListener('pointerdown', away, true);
        document.addEventListener('focusin', away, true);
        window.addEventListener('scroll', place, true);
        window.addEventListener('resize', place);
        window.visualViewport?.addEventListener('resize', place);
        return () => {
            resize.disconnect();
            document.removeEventListener('pointerdown', away, true);
            document.removeEventListener('focusin', away, true);
            window.removeEventListener('scroll', place, true);
            window.removeEventListener('resize', place);
            window.visualViewport?.removeEventListener('resize', place);
        };
    }, []);
    function keydown(e) {
        if (e.key === 'Tab') {
            close();
            return;
        }
        if (e.key === 'Escape') {
            e.preventDefault();
            e.stopPropagation();
            close();
            return;
        }
        const buttons = Array.from(ref.current.children);
        const index = buttons.indexOf(e.target);
        const count = buttons.length;
        let next = {
            ArrowDown: (index + 1) % count,
            ArrowUp: (index + count - 1) % count,
            Home: 0,
            End: count - 1,
        }[e.key];
        if (next === undefined) {
            if (
                e.key.length !== 1 ||
                e.key === ' ' ||
                e.metaKey ||
                e.ctrlKey ||
                e.altKey
            )
                return;
            const now = performance.now();
            const char = e.key.toLowerCase();
            const text =
                now - typed.current.at < 600 ? typed.current.text + char : char;
            typed.current = { text, at: now };
            next = options.findIndex(([, title]) =>
                title.toLowerCase().startsWith(text),
            );
            if (next < 0) return;
        }
        e.preventDefault();
        buttons[next].focus({ preventScroll: true });
        buttons[next].scrollIntoView({ block: 'nearest' });
    }
    return (
        <div
            id={id}
            class="choices"
            role="menu"
            aria-label={label}
            ref={ref}
            popover="manual"
            onKeyDown={keydown}
        >
            {options.map(([key, title, Icon]) => (
                <button
                    type="button"
                    role="menuitemradio"
                    key={key}
                    tabIndex={-1}
                    aria-checked={key === value}
                    onClick={() => choose(key)}
                >
                    <Icon aria-hidden="true" />
                    <span>{title}</span>
                    {key === value && <Check aria-hidden="true" />}
                </button>
            ))}
        </div>
    );
}

export function Choose({
    label,
    value,
    options,
    pick,
    name,
    compact = false,
    disabled = false,
    locked = false,
}) {
    const id = useId(),
        box = useRef(),
        button = useRef();
    const [open, setOpen] = useState(false);
    const [state, mark] = useState('');
    const timer = useRef();
    useLayoutEffect(() => () => clearTimeout(timer.current), []);
    const index = options.findIndex(([key]) => key === value);
    const [, title, Icon] = options[index];
    function close(restore = true) {
        setOpen(false);
        if (restore) button.current?.focus({ preventScroll: true });
    }
    function toggle() {
        if (!locked && !disabled) setOpen(!open);
    }
    async function choose(key) {
        close();
        if (key === value || locked || disabled) return;
        clearTimeout(timer.current);
        mark('');
        const pending = pick(key);
        if (!pending?.then) return;
        timer.current = setTimeout(() => mark('saving'), 250);
        const saved = await pending;
        clearTimeout(timer.current);
        mark(saved ? 'saved' : '');
        if (saved) timer.current = setTimeout(() => mark(''), 1200);
    }
    return (
        <div class={compact ? 'choice compact' : 'choice'}>
            {!compact && <label htmlFor={id}>{label}</label>}
            {name && (
                <input
                    type="hidden"
                    name={name}
                    value={value}
                    disabled={disabled}
                />
            )}
            <div class="choice-box" ref={box}>
                <button
                    type="button"
                    id={id}
                    class="choice-button"
                    ref={button}
                    aria-label={label + ', ' + title}
                    aria-haspopup="menu"
                    aria-expanded={open}
                    aria-controls={open ? id + '-options' : undefined}
                    disabled={disabled}
                    aria-disabled={disabled || locked}
                    onClick={toggle}
                    onKeyDown={(e) => {
                        if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
                            e.preventDefault();
                            if (!open) toggle();
                        }
                    }}
                >
                    <Icon aria-hidden="true" />
                    <span>{title}</span>
                    {state === 'saving' ? (
                        <LoaderCircle class="spinner" aria-hidden="true" />
                    ) : state === 'saved' ? (
                        <Check class="copied" aria-hidden="true" />
                    ) : (
                        <ChevronDown class="caret" aria-hidden="true" />
                    )}
                </button>
                {open && (
                    <Options
                        box={box}
                        options={options}
                        value={value}
                        initial={index}
                        label={label}
                        close={close}
                        choose={choose}
                        id={id + '-options'}
                    />
                )}
            </div>
        </div>
    );
}
