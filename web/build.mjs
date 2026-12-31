import { build } from 'esbuild';
import { copyFile, mkdir, readFile, writeFile } from 'node:fs/promises';
const outdir = '../src/dist';
await mkdir(outdir, { recursive: true });
await copyFile('theme.mjs', outdir + '/theme.js');
await copyFile('index.html', outdir + '/index.html');
await build({
    entryPoints: ['app.jsx'],
    jsx: 'automatic',
    jsxImportSource: 'preact',
    outdir,
    bundle: true,
    minify: true,
    loader: { '.woff2': 'dataurl' },
    legalComments: 'inline',
});

const licenses = [
    '@fontsource-variable/fredoka/LICENSE',
    '@fontsource-variable/nunito/LICENSE',
    'preact/LICENSE',
    'qrcode/license',
    'dijkstrajs/LICENSE.md',
    'lucide-preact/LICENSE',
];
const notices = await Promise.all(
    licenses.map(
        async (name) =>
            name + '\n\n' + (await readFile('node_modules/' + name, 'utf8')),
    ),
);
await writeFile(outdir + '/licenses.txt', notices.join('\n\n'));
await import('./docs.mjs');
