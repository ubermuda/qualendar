// Run from the repository root after npm ci and npx playwright install chromium.
const { chromium, expect } = require('@playwright/test');
const { execFileSync } = require('node:child_process');
const { randomBytes } = require('node:crypto');
const password = randomBytes(24).toString('hex');
const setupKey = randomBytes(24).toString('hex');
const docker = (...args) =>
    execFileSync('docker', args, {
        encoding: 'utf8',
        env: { ...process.env, QUALENDAR_SETUP_KEY: setupKey },
    }).trim();
const container = docker(
    'run',
    '--rm',
    '-d',
    '--memory=64m',
    '--memory-swap=64m',
    '-p',
    '127.0.0.1::8080',
    '-e',
    'QUALENDAR_SETUP_KEY',
    process.env.IMAGE || 'qualendar:household',
);
async function main() {
    const url = 'http://' + docker('port', container, '8080/tcp');
    const browser = await chromium.launch();
    const errors = [];
    try {
        const owner = await browser.newPage({
            viewport: { width: 1280, height: 830 },
        });
        const guest = await browser.newPage({
            hasTouch: true,
            viewport: { width: 375, height: 812 },
        });
        for (const page of [owner, guest]) {
            page.setDefaultTimeout(8000);
            page.on('pageerror', (e) => {
                console.error(e);
                errors.push(e);
            });
            page.on('console', (m) => {
                if (m.type() === 'error') console.error(m.text());
            });
        }
        const click = (page, name) =>
            page.getByRole('button', { name, exact: true }).click();
        const fill = (page, name, value) =>
            page.getByLabel(name, { exact: true }).fill(value);
        const capture = async (p, name) => {
            await p.evaluate(async () => {
                await document.fonts.ready;
                await new Promise((resolve) => requestAnimationFrame(resolve));
                await Promise.allSettled(
                    document
                        .getAnimations()
                        .filter(
                            (anim) =>
                                anim.effect?.getTiming().iterations !==
                                Infinity,
                        )
                        .map((anim) => anim.finished),
                );
            });
            expect(
                await p.evaluate(
                    () => document.documentElement.scrollWidth <= innerWidth,
                ),
            ).toBeTruthy();
            if (process.env.CAPTURE)
                await p.screenshot({
                    path: '.tools/' + name + '.png',
                    fullPage: true,
                    animations: 'disabled',
                });
        };
        for (const page of [owner, guest]) {
            await page.goto(url + '/docs');
            await expect(page.locator('.instructions')).toHaveCount(10);
            await page.getByText('Fantastical', { exact: true }).click();
            await expect(page.locator('#fantastical ol')).toBeVisible();
            const pages = await page
                .locator('nav a')
                .evaluateAll((nodes) => nodes.map((n) => n.pathname));
            expect(pages).toHaveLength(8);
            for (const path of pages) {
                const response = await page.goto(url + path);
                expect(response.status()).toBe(200);
                const header = await page.locator('header').boundingBox();
                const book = await page.locator('.book').boundingBox();
                expect(header.x).toBe(0);
                expect(header.width).toBe(
                    await page.evaluate(
                        () => document.documentElement.clientWidth,
                    ),
                );
                expect(
                    book.y - header.y - header.height,
                ).toBeGreaterThanOrEqual(24);
                await expect(page.locator('h1')).toHaveCount(1);
                await expect(
                    page.locator('nav [aria-current]'),
                ).toHaveAttribute('href', path);
                await capture(
                    page,
                    (page === owner ? 'wide' : 'small') +
                        path.replaceAll('/', '-'),
                );
            }
        }
        await owner.goto(url);
        await fill(owner, 'Setup key', setupKey);
        await fill(owner, 'Your name', 'My household');
        await fill(owner, 'Username', 'owner');
        await fill(owner, 'New password', password);
        await click(owner, 'Finish setup');
        await owner.getByRole('heading', { name: 'Home' }).waitFor();
        const retry = await owner.request.post(url + '/api/setup', {
            headers: { 'X-Qualendar': '1' },
            data: { token: setupKey },
        });
        expect(retry.status()).toBe(404);
        await click(owner, 'Sign out');
        await owner.getByRole('heading', { name: 'Welcome back' }).waitFor();
        await capture(owner, 'login');
        await owner.emulateMedia({ colorScheme: 'dark' });
        await capture(owner, 'login-dark');
        await owner.emulateMedia({ colorScheme: 'light' });
        await fill(owner, 'Username or email', 'owner');
        await fill(owner, 'Password', password);
        await owner.getByRole('checkbox', { name: /Remember me/ }).check();
        await click(owner, 'Sign in');
        await click(owner, 'My account');
        expect(
            (await owner.context().cookies()).find(
                (c) => c.name === 'qualendar',
            ).expires,
        ).toBeGreaterThan(Date.now() / 1000 + 29 * 86400);
        const theme = owner.getByRole('button', { name: /^Theme,/ });
        await theme.click();
        await owner.getByRole('menuitemradio', { name: 'Dark' }).click();
        await owner.reload();
        await expect(owner.locator('html')).toHaveCSS('color-scheme', 'dark');
        await click(owner, 'My account');
        await theme.click();
        await owner
            .getByRole('menuitemradio', { name: 'Use system setting' })
            .click();
        await expect(
            owner.getByRole('button', { name: 'Add device' }),
        ).toHaveCount(0);
        await click(owner, 'Devices');
        await expect(owner.locator('nav [aria-current]')).toHaveText('Devices');
        await click(owner, 'Add device');
        await fill(owner, 'Device name', 'Personal phone');
        await click(owner, 'Connect by QR code');
        await expect(owner.getByRole('dialog').locator('canvas')).toBeVisible();
        const pairing = await owner
            .getByRole('dialog')
            .locator('input[readonly]')
            .inputValue();
        expect(pairing.startsWith(url + '/#pair=')).toBeTruthy();
        await click(owner, 'Done');
        await guest.goto(pairing);
        await guest.getByRole('button', { name: /^Calendar app,/ }).tap();
        await guest
            .getByRole('menuitemradio', {
                name: 'Apple Calendar on iPhone or iPad',
            })
            .tap();
        const pairedProfile = guest.waitForEvent('download');
        await click(guest, 'Download Apple profile');
        expect((await pairedProfile).suggestedFilename()).toBe(
            'Qualendar.mobileconfig',
        );
        await expect(guest.getByText(/Profile Downloaded/)).toBeVisible();
        await click(guest, 'Show manual setup');
        await expect(guest.locator('.instructions ol')).toContainText(
            'Add CalDAV Account',
        );
        await expect(guest.getByLabel('Username', { exact: true })).toHaveValue(
            'owner',
        );
        expect(new URL(guest.url()).hash).toBe('');
        await expect(
            owner.getByRole('button', { name: 'Revoke', exact: true }),
        ).toBeVisible({ timeout: 10000 });
        await click(owner, 'Revoke');
        await click(owner, 'Disconnect device');
        await owner.getByText(/Revoked devices/).click();
        await click(owner, 'Remove from history');
        await expect(owner.getByText(/Revoked devices/)).toHaveCount(0);
        await guest.goto(url);
        await expect(
            guest.getByRole('heading', { name: 'Welcome back' }),
        ).toBeVisible();
        await capture(guest, 'login-mobile');
        await click(owner, 'My account');
        await click(owner, 'Edit profile');
        await fill(owner, 'Name', 'Alex');
        await click(owner, 'Save profile');
        await owner.getByRole('dialog').waitFor({ state: 'hidden' });
        await owner.setViewportSize({ width: 948, height: 989 });
        await click(owner, 'Administration');
        await fill(owner, 'Search', 'Alex');
        await owner.locator('summary').filter({ hasText: 'Alex' }).click();
        await capture(owner, 'admin-people');
        const left = async (selector) =>
            (await owner.locator(selector).boundingBox()).x;
        expect(
            Math.abs(
                (await left('summary .identity')) - (await left('.record p')),
            ),
        ).toBeLessThan(2);
        await click(owner, 'Edit account');
        await expect(owner.getByLabel('Name', { exact: true })).toHaveValue(
            'Alex',
        );
        await owner.keyboard.press('Escape');
        const calendarSwitch = owner.locator('.switcher button').nth(1);
        await calendarSwitch.click();
        await expect(calendarSwitch).toHaveAttribute('aria-pressed', 'true');
        const summary = owner.locator('.administration summary').first();
        await summary.focus();
        await owner.keyboard.press('Enter');
        await expect(
            owner.getByRole('button', { name: 'Rename', exact: true }),
        ).toBeVisible();
        await expect(owner.getByText('Only active owner')).toBeVisible();
        await expect(
            owner.locator('.administration .record .lucide').first(),
        ).toBeVisible();
        await capture(owner, 'admin-calendars');
        await click(owner, 'Rename');
        await fill(
            owner,
            'Calendar name',
            'A very long calendar name '.repeat(3),
        );
        await click(owner, 'Save name');
        await expect(owner.locator('.feedback')).toContainText(
            'Calendar renamed',
        );
        await owner.setViewportSize({ width: 375, height: 812 });
        await owner.emulateMedia({ colorScheme: 'dark' });
        await capture(owner, 'admin-mobile');
        await expect(owner.locator('nav [aria-current]')).toBeInViewport({
            ratio: 0.99,
        });
        await expect(
            owner.locator('.switcher button[aria-pressed=true]'),
        ).toContainText('Calendars');
        await owner.emulateMedia({
            reducedMotion: 'reduce',
            colorScheme: 'dark',
        });
        expect(
            await owner
                .locator('.switcher')
                .evaluate(
                    (el) => getComputedStyle(el, '::before').transitionDuration,
                ),
        ).toBe('0s');
        await fill(owner, 'Search', 'no such calendar');
        await click(owner, 'Clear search');
        await owner.emulateMedia({
            colorScheme: 'light',
            reducedMotion: 'no-preference',
        });
        await owner.setViewportSize({ width: 1280, height: 830 });
        await owner.reload();
        await click(owner, 'New calendar');
        const title = owner.getByLabel('Calendar name');
        await expect(title).toBeFocused();
        await title.fill('Family');
        await click(owner, 'Purple');
        await owner.keyboard.press('Escape');
        const resume = owner.getByRole('button', {
            name: 'Continue calendar',
            exact: true,
        });
        await expect(resume).toBeFocused();
        await owner.reload();
        await click(owner, 'Continue calendar');
        await expect(title).toHaveValue('Family');
        await expect(
            owner.getByRole('button', { name: 'Purple' }),
        ).toHaveAttribute('aria-pressed', 'true');
        await owner.route(
            '**/api/create',
            (route) => route.fulfill({ status: 503, body: '{}' }),
            { times: 1 },
        );
        await click(owner, 'Create calendar');
        await expect(owner.getByRole('alert')).toBeVisible();
        await expect(title).toHaveValue('Family');
        let proceed;
        const gate = new Promise((resolve) => {
            proceed = resolve;
        });
        await owner.route(
            '**/api/create',
            async (route) => {
                await gate;
                await route.continue();
            },
            { times: 1 },
        );
        await click(owner, 'Create calendar');
        await expect(owner.locator('dialog .spinner')).toBeVisible();
        await owner.keyboard.press('Escape');
        await expect(owner.getByRole('dialog')).toBeVisible();
        proceed();
        await owner.getByRole('heading', { name: 'Family' }).waitFor();
        await owner.setViewportSize({ width: 948, height: 989 });
        await capture(owner, 'home');
        await click(owner, 'Calendar settings');
        await capture(owner, 'calendar-settings');
        const modal = await owner.getByRole('dialog').boundingBox();
        const close = await owner
            .getByRole('button', { name: 'Close', exact: true })
            .boundingBox();
        expect(modal.x + modal.width - close.x - close.width).toBeLessThan(18);
        expect(close.y - modal.y).toBeLessThan(18);
        await click(owner, 'Close');
        await owner.setViewportSize({ width: 1280, height: 830 });
        await expect(resume).toHaveCount(0);
        await owner.emulateMedia({
            colorScheme: 'dark',
            reducedMotion: 'reduce',
        });
        await capture(owner, 'home-dark');
        await click(owner, 'New calendar');
        await title.fill('Long calendar name '.repeat(4));
        expect(
            await owner
                .getByRole('dialog')
                .evaluate((d) => getComputedStyle(d).animationName),
        ).toBe('none');
        await capture(owner, 'dialog-dark');
        await click(owner, 'Discard draft');
        await owner.emulateMedia({ forcedColors: 'active' });
        await capture(owner, 'high-contrast');
        await owner.emulateMedia({
            forcedColors: 'none',
            colorScheme: 'light',
            reducedMotion: 'no-preference',
        });
        await click(owner, 'Invite');
        const nav = (await owner.locator('nav button').allTextContents()).map(
            (t) => t.trim(),
        );
        expect(nav.indexOf('Devices')).toBe(nav.indexOf('My account') - 1);
        expect(nav.indexOf('Administration')).toBe(
            nav.indexOf('My account') + 1,
        );
        const method = owner.getByRole('button', {
            name: /^How should they join/,
        });
        const option = (p, name) =>
            p.getByRole('menuitemradio', { name, exact: true });
        await method.press('ArrowDown');
        await expect(option(owner, 'One-time invitation')).toBeFocused();
        await capture(owner, 'invite-menu');
        await owner.keyboard.press('Escape');
        await expect(method).toBeFocused();
        const access = owner.getByRole('button', { name: /^Access,/ });
        await access.click();
        await owner.keyboard.press('c');
        await owner.keyboard.press('Enter');
        await expect(access).toContainText('Can edit');
        await access.click();
        await option(owner, 'Read only').click();
        await click(owner, 'Create invitation');
        const link = await owner
            .getByRole('dialog')
            .locator('input[readonly]')
            .inputValue();
        await click(owner, 'Done');
        expect(
            await owner.evaluate(() => JSON.stringify(sessionStorage)),
        ).not.toContain(link.split('=')[1]);
        await guest.goto(link);
        await fill(guest, 'Full name', 'Alex 2');
        await expect(guest.getByLabel('Username', { exact: true })).toHaveValue(
            'alex-2',
        );
        await fill(guest, 'Username', 'alice');
        await fill(guest, 'Password', password);
        await click(guest, 'Create account and join');
        await guest.getByRole('heading', { name: 'Family' }).waitFor();
        await expect(guest.getByRole('button', { name: 'Invite' })).toHaveCount(
            0,
        );
        await capture(guest, 'mobile');
        await guest.emulateMedia({ colorScheme: 'dark' });
        await capture(guest, 'mobile-dark');
        await guest.emulateMedia({ colorScheme: 'light' });
        await expect(
            guest.getByText('Connect a device', { exact: true }),
        ).toHaveCount(0);
        await click(guest, 'Devices');
        await capture(guest, 'devices-mobile');
        await click(guest, 'Add device');
        await fill(guest, 'Device name', 'Phone');
        await click(guest, 'Generate password');
        await guest
            .getByRole('heading', { name: 'Connect your device' })
            .waitFor();
        const instructions = guest.getByText('Setup instructions');
        await expect(instructions.locator('svg')).toHaveCount(1);
        await instructions.tap();
        const app = guest.getByRole('button', { name: /^Calendar app,/ });
        await app.tap();
        await option(guest, 'Thunderbird').tap();
        await expect(guest.locator('.instructions ol')).toContainText(
            'Find Calendars',
        );
        await app.tap();
        await option(guest, 'Apple Calendar on Mac').tap();
        await expect(
            guest.getByRole('button', { name: 'Download Apple profile' }),
        ).toBeHidden();
        await guest.getByText('Use an Apple profile instead').tap();
        const download = guest.waitForEvent('download');
        await click(guest, 'Download Apple profile');
        execFileSync('python3', [
            '-c',
            `import plistlib,sys
p=plistlib.load(open(sys.argv[1],'rb'))["PayloadContent"][0]
assert p["CalDAVAccountDescription"]=="Qualendar"
assert p["CalDAVUsername"]=="alice" and p["CalDAVPassword"]
assert p["CalDAVPrincipalURL"]==sys.argv[2]+"/caldav/principals/alice/"`,
            await (await download).path(),
            url,
        ]);
        await click(guest, 'Done');
        await click(guest, 'Family');
        await click(guest, 'Create link');
        const feed = await guest
            .getByRole('dialog')
            .locator('input[readonly]')
            .inputValue();
        expect((await guest.request.get(feed)).status()).toBe(200);
        await instructions.tap();
        await app.tap();
        await option(guest, 'Outlook').tap();
        await expect(guest.locator('.instructions ol')).toContainText(
            'Subscribe from web',
        );
        await expect
            .poll(() =>
                guest
                    .locator('.done button')
                    .evaluate((el) =>
                        Math.abs(
                            el.getBoundingClientRect().right -
                                el.parentElement.getBoundingClientRect().right,
                        ),
                    ),
            )
            .toBeLessThan(1);
        await click(guest, 'Done');
        await owner.reload();
        await click(owner, 'Family');
        const role = owner.getByRole('button', { name: /^Role for alice,/ });
        await owner.route(
            '**/api/role',
            (route) => route.fulfill({ status: 403, body: '{}' }),
            { times: 1 },
        );
        await role.click();
        await option(owner, 'Can edit').click();
        await expect(owner.getByRole('alert')).toBeVisible();
        await expect(role).toContainText('Read only');
        await role.click();
        await option(owner, 'Can edit').click();
        await expect(owner.getByRole('status')).toContainText('Access updated');
        await expect(role).toContainText('Can edit');
        await click(owner, 'Block');
        await click(owner, 'Block member');
        await owner.getByRole('button', { name: 'Unblock' }).waitFor();
        expect((await guest.request.get(feed)).status()).toBe(404);
        await guest.reload();
        await guest
            .getByRole('heading', { name: 'No calendars yet' })
            .waitFor();
        await click(owner, 'Invite');
        await method.click();
        await option(owner, 'Managed device only').click();
        await fill(owner, 'Username', 'child');
        await click(owner, 'Add member');
        await click(owner, 'Connect');
        const claim = await owner
            .getByRole('dialog')
            .locator('input[readonly]')
            .inputValue();
        const canvas = owner.locator('canvas');
        await expect(canvas).toBeVisible();
        await expect
            .poll(() => canvas.evaluate((node) => node.width))
            .toBe(184);
        await click(owner, 'Done');
        await guest.goto(claim);
        await click(guest, 'Get device password');
        await expect(guest.getByLabel('Username', { exact: true })).toHaveValue(
            'child',
        );
        await owner.reload();
        await click(owner, 'Family');
        await click(owner, 'Disconnect');
        await click(owner, 'Disconnect device');
        await owner
            .getByRole('button', { name: 'Connect', exact: true })
            .waitFor();
        await click(owner, 'Sign out');
        await owner.getByRole('heading', { name: 'Welcome back' }).waitFor();
        expect(errors).toHaveLength(0);
        console.log('Chromium desktop and mobile household flows passed');
    } finally {
        await browser.close();
    }
}
main()
    .catch((e) => {
        console.error(e);
        process.exitCode = 1;
    })
    .finally(() => docker('stop', '-t', '1', container));
