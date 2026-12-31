export function Mark() {
    return (
        <svg
            width="42"
            height="44"
            viewBox="0 0 50 52"
            fill="none"
            stroke="currentColor"
            stroke-width="2.7"
            stroke-linejoin="round"
            stroke-linecap="round"
            aria-hidden="true"
        >
            <g transform="rotate(-7 25 26)">
                <rect x="4" y="10" width="42" height="37" rx="9" fill="#fff" />
                <path
                    d="M4 22v-4a8 8 0 0 1 8-8h26a8 8 0 0 1 8 8v4Z"
                    fill="#ff91ac"
                />
                <path d="M15 5v10M35 5v10M16 31v2m18-2v2m-13 3q4 5 8 0" />
            </g>
        </svg>
    );
}

export function Artwork() {
    return (
        <svg
            class="art"
            viewBox="0 0 380 295"
            fill="none"
            stroke="#33293b"
            stroke-width="3.5"
            stroke-linejoin="round"
            stroke-linecap="round"
            aria-hidden="true"
        >
            <ellipse
                cx="194"
                cy="263"
                rx="141"
                ry="13"
                fill="#decabc"
                stroke="none"
            />
            <g transform="rotate(-9 185 150)">
                <rect
                    x="74"
                    y="52"
                    width="237"
                    height="193"
                    rx="24"
                    fill="#372b40"
                />
                <rect
                    x="67"
                    y="45"
                    width="237"
                    height="193"
                    rx="24"
                    fill="#fffdfa"
                />
                <path
                    d="M67 93V69q0-24 24-24h189q24 0 24 24v24Z"
                    fill="#fa86a6"
                />
                {[103, 158, 213, 268].map((x) => (
                    <rect
                        x={x}
                        y="28"
                        width="13"
                        height="43"
                        rx="7"
                        fill="#fff8e6"
                    />
                ))}
                {Array.from({ length: 15 }, (_, i) => (
                    <rect
                        x={85 + (i % 5) * 42}
                        y={110 + Math.floor(i / 5) * 39}
                        width="31"
                        height="28"
                        rx="8"
                        fill={
                            [
                                '#eee6e1',
                                '#b2ddfe',
                                '#ffda77',
                                '#d3bbf7',
                                '#a6e3c9',
                            ][{ 1: 1, 3: 2, 5: 3, 9: 4, 11: 2, 13: 1 }[i] || 0]
                        }
                        stroke="none"
                    />
                ))}
                <path
                    d="M170 165q17-29 34 0l-17 18Z"
                    fill="#ff91ac"
                    stroke="none"
                />
                <circle cx="185" cy="162" r="24" fill="#fff2d7" />
                <path d="M175 157v3m19-3v3m-14 6q5 6 10 0" />
            </g>
            <path
                d="M49 115C-2 82 42 48 55 80c29-29 54 12-6 35Z"
                fill="#ff9fb8"
            />
            <path
                d="m310 174 11 26 29 1-22 19 6 27-25-15-24 14 6-28-21-18 28-1Z"
                fill="#ffda71"
            />
            <path
                d="m321 55 6 14 16 6-16 5-6 17-6-17-15-5 15-6ZM47 190l5 12 12 4-12 5-5 12-5-12-12-5 12-4Z"
                fill="#b8a3f6"
            />
            <path d="M78 42 66 27m30 10-3-17M339 165l13-11m-2 25 17-3" />
        </svg>
    );
}
