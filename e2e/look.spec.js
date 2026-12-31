// The look the page wears follows the platform it runs on (quire#688, quire#1334, keyword:
// platform look): each row of src/look.bats's table, and the reader's Design setting over it.
// Each row is played by a context of its own that says what the platform says: the user agent,
// and what an init script gives navigator (platform, touch points, userAgentData) and Capacitor
// (an app shell). The page's root says the look it chose (data-look).
//
// Bridge reads the system from the user agent first, then userAgentData.platform, then
// navigator.platform (bridge's src/platform.bats, _read_os): every row sets all three to its own
// system (userAgentData only in Blink, which alone has it), so no row leans on the runner's own.
// The Mac rows share one system token, "Macintosh": Safari's row, HIG, shows it is read as a
// Mac, so Chrome's Material there is the Mac's Blink branch and not another system's Material.
//
// The engine itself is Chromium in every row: bridge reads only these facts, so a row stands for
// its platform as far as what is read goes, not as a rendering. The rows are the desktop
// project's only: a row makes its own context, so another project would play the same row again.

import { test, expect, androidApp, deviceFilesPlayed } from './fixtures.js';
import {
  start, libraryShown, bookPage, readBook, openBook, chapters, openReadingSettings, readingSettings, reload, toLibrary, dialog, rawFile,
  librarySettings, exportedBackup, restoreInput,
} from './helpers.js';

test.describe.configure({ mode: 'parallel' }); // parallel-tests: each test takes a worker's turn, not each file (quire#1468)

const WINDOWS_CHROME = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36';
const WINDOWS_EDGE = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36 Edg/140.0.0.0';
const LINUX_CHROME = 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36';
const MAC_CHROME = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36';
const MAC_SAFARI = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15';
const MAC_FIREFOX = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10.15; rv:133.0) Gecko/20100101 Firefox/133.0';
const WINDOWS_FIREFOX = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:133.0) Gecko/20100101 Firefox/133.0';
const LINUX_FIREFOX = 'Mozilla/5.0 (X11; Linux x86_64; rv:133.0) Gecko/20100101 Firefox/133.0';
const IPHONE_SAFARI = 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1';
const IPHONE_CHROME = 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/131.0.6778.73 Mobile/15E148 Safari/604.1';
const IPHONE_FIREFOX = 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) FxiOS/133.0 Mobile/15E148 Safari/605.1.15';
const IPHONE_EDGE = 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) EdgiOS/131.0.2903.92 Version/18.0 Mobile/15E148 Safari/604.1';
const IPHONE_WEBKIT_UNBRANDED = 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 Safari/604.1';
const IPHONE_WEBVIEW = 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148';
const ANDROID_CHROME = 'Mozilla/5.0 (Linux; Android 15; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36';
const IPHONE_BLINK = 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36';
const ANDROID_WEBVIEW = 'Mozilla/5.0 (Linux; Android 15; Pixel 8 Build/AP4A.250105.002; wv) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/140.0.7339.207 Mobile Safari/537.36';

// userAgentData exists in Blink only (Firefox and Safari have none): a Blink row gives it the
// row's system, the rows of other engines remove it
const ROWS = [
  // Windows is Fluent whatever the browser (quire#1433): the system decides it, not the engine
  { name: 'Chrome on Windows', userAgent: WINDOWS_CHROME, platform: 'Win32', agentPlatform: 'Windows', touch: 0, look: 'fluent' },
  { name: 'Edge on Windows', userAgent: WINDOWS_EDGE, platform: 'Win32', agentPlatform: 'Windows', touch: 0, look: 'fluent' },
  { name: 'Chrome on Linux', userAgent: LINUX_CHROME, platform: 'Linux x86_64', agentPlatform: 'Linux', touch: 0, look: 'material' },
  { name: 'Chrome on a Mac', userAgent: MAC_CHROME, platform: 'MacIntel', agentPlatform: 'macOS', touch: 0, look: 'material' },
  { name: 'Chrome on Android', userAgent: ANDROID_CHROME, platform: 'Linux armv81', agentPlatform: 'Android', touch: 5, look: 'material' },
  { name: 'Safari on a Mac', userAgent: MAC_SAFARI, platform: 'MacIntel', touch: 0, look: 'hig' },
  { name: 'Firefox on a Mac', userAgent: MAC_FIREFOX, platform: 'MacIntel', touch: 0, look: 'hig' },
  { name: 'Firefox on Windows', userAgent: WINDOWS_FIREFOX, platform: 'Win32', touch: 0, look: 'fluent' },
  { name: 'Firefox on Linux', userAgent: LINUX_FIREFOX, platform: 'Linux x86_64', touch: 0, look: 'material' },
  { name: 'Safari on an iPhone', userAgent: IPHONE_SAFARI, platform: 'iPhone', touch: 5, look: 'hig' },
  // CriOS/, FxiOS/ and EdgiOS/ are WebKit, but the owner's table names the brand: "Chrome / Chromium
  // (any OS)" and "Firefox on any other OS" are Material (bridge reads the brand beside the engine)
  { name: 'Chrome on an iPhone (WebKit)', userAgent: IPHONE_CHROME, platform: 'iPhone', touch: 5, look: 'material' },
  { name: 'Firefox on an iPhone (WebKit)', userAgent: IPHONE_FIREFOX, platform: 'iPhone', touch: 5, look: 'material' },
  { name: 'Edge on an iPhone (WebKit)', userAgent: IPHONE_EDGE, platform: 'iPhone', touch: 5, look: 'material' },
  // WebKit with no brand token: the table's "Safari / WebKit" row
  { name: 'WebKit with no brand on an iPhone', userAgent: IPHONE_WEBKIT_UNBRANDED, platform: 'iPhone', touch: 5, look: 'hig' },
  // an iPhone whose user agent says Blink: Chrome's own row of the owner's table, Material
  { name: 'Blink on an iPhone', userAgent: IPHONE_BLINK, platform: 'iPhone', agentPlatform: 'iOS', touch: 5, look: 'material' },
  { name: 'Safari on an iPad in its desktop mode', userAgent: MAC_SAFARI, platform: 'MacIntel', touch: 5, look: 'hig' },
  { name: 'an Android WebView of the app', userAgent: ANDROID_WEBVIEW, platform: 'Linux armv81', agentPlatform: 'Android', touch: 5, app: androidApp, look: 'material' },
  // Capacitor's getPlatform answers 'ios' in an app; isNativePlatform stays false here so the page
  // takes its browser branches (the app has no iOS branch to play)
  { name: 'a WKWebView of an iOS app', userAgent: IPHONE_WEBVIEW, platform: 'iPhone', touch: 5,
    app: () => { window.Capacitor = { getPlatform: () => 'ios', isNativePlatform: () => false }; }, look: 'material' },
  // a platform nobody names is Material, not a look chosen by chance
  { name: 'a user agent nobody knows', userAgent: 'Unknown/1.0', platform: '', touch: 0, look: 'material' },
  // the system is an iPhone's (navigator.platform) and the engine nobody's: Material, not HIG
  // the system is Windows (navigator.platform) and the engine nobody's: Fluent, for the engine does not matter there
  { name: 'a user agent nobody knows on Windows', userAgent: 'Unknown/1.0', platform: 'Win32', touch: 0, look: 'fluent' },
  { name: 'a user agent nobody knows on an iPhone', userAgent: 'Unknown/1.0', platform: 'iPhone', touch: 5, look: 'material' },
];

/** The choice of Settings' Design named, chosen and shown as chosen (the reading settings' Look tab is open) */
async function designChosen(page, choice) {
  const button = readingSettings(page).getByRole('group', { name: 'Design' }).getByRole('button', { name: choice, exact: true });
  await button.click();
  await expect(button).toHaveAttribute('aria-pressed', 'true');
}

const desktopOnly = testInfo => test.skip(testInfo.project.name !== 'desktop', 'a row makes its own context: once, in desktop, is enough');

for (const row of ROWS) {
  // Adwaita is a setting only (quire#1434): no browser says the desktop is GNOME, so the device's look is never
  // Adwaita, and the reader's choice of it, or of Fluent (quire#1433), gives it on every row
  test(`${row.name} wears the ${row.look} look, and Adwaita's or Fluent's when chosen`, async ({ browser }, testInfo) => {
    desktopOnly(testInfo);
    const context = await browser.newContext({ userAgent: row.userAgent, hasTouch: row.touch > 0 });
    await context.addInitScript(({ platform, touch, agentPlatform }) => {
      Object.defineProperty(navigator, 'platform', { get: () => platform });
      Object.defineProperty(navigator, 'maxTouchPoints', { get: () => touch });
      const agentData = agentPlatform === null ? undefined : { platform: agentPlatform, mobile: touch > 0, brands: [] };
      Object.defineProperty(navigator, 'userAgentData', { get: () => agentData });
    }, { platform: row.platform, touch: row.touch, agentPlatform: row.agentPlatform ?? null });
    if (row.app) await context.addInitScript(row.app);
    // the app's library reads the device's files
    await deviceFilesPlayed(context);
    const page = await context.newPage();
    const errors = await start(page);
    await expect(libraryShown(page)).toBeVisible();
    await expect(page.locator('#bats-root')).toHaveAttribute('data-look', row.look);
    await readBook(page, { title: 'Designed', author: 'Chooser', rawChapters: chapters(1) });
    await openReadingSettings(page, 'Look');
    for (const [design, worn] of [['Adwaita', 'adwaita'], ['Fluent', 'fluent']]) {
      await designChosen(page, design);
      await expect(page.locator('#bats-root')).toHaveAttribute('data-look', worn);
    }
    await designChosen(page, 'Device');
    await expect(page.locator('#bats-root')).toHaveAttribute('data-look', row.look);
    expect(errors).toEqual([]);
    await context.close();
  });
}

// Settings, Design: Apple's look on a device whose own is Material (the desktop project's Chromium
// on Linux), kept across a relaunch, and Device gives the device's look back (quire#1334)
test('the Design setting chooses the look over the device\'s, and keeps it', async ({ page }, testInfo) => {
  desktopOnly(testInfo);
  const errors = await start(page);
  const root = page.locator('#bats-root');
  await expect(root).toHaveAttribute('data-look', 'material');
  await readBook(page, { title: 'Designed', author: 'Chooser', rawChapters: chapters(2) });
  await openReadingSettings(page, 'Look');
  const design = readingSettings(page).getByRole('group', { name: 'Design' });
  await expect(design.getByRole('button', { name: 'Device' })).toHaveAttribute('aria-pressed', 'true');
  await design.getByRole('button', { name: 'Apple' }).click();
  await expect(root).toHaveAttribute('data-look', 'hig');
  await expect(design.getByRole('button', { name: 'Apple' })).toHaveAttribute('aria-pressed', 'true');
  await reload(page);
  // the book that was open is open again (as in settings.spec.js)
  await expect(bookPage(page)).toBeVisible();
  await expect(root).toHaveAttribute('data-look', 'hig');
  await openReadingSettings(page, 'Look');
  await expect(design.getByRole('button', { name: 'Apple' })).toHaveAttribute('aria-pressed', 'true');
  await design.getByRole('button', { name: 'Device' }).click();
  await expect(root).toHaveAttribute('data-look', 'material');
  expect(errors).toEqual([]);
});

// Adwaita's shapes and palettes (quire#1434), as libadwaita's stylesheet has them, and Fluent's (quire#1433), as Fluent 2's
// pages and tokens do (src/look_rules.bats and src/palette.bats say which value is whose). Each has a light and a dark
// style: Light and Dark wear them, the swatches that show them too, and the themes it has no style for (Sepia, Night, Grey)
// keep their own colours
const OWN_PALETTES = {
  Light: '#faf8f5 #ffffff #2f6f4f #333333', Sepia: '#f0e6d2 #f7efdf #7a4f1d #4a3b2a', Dark: '#1e1e1e #2a2a2a #7fc49b #111111',
  Night: '#1f1a14 #2a231b #c9a36b #15110c', Grey: '#3a3a3a #444444 #8fd0a8 #2a2a2a',
};
const DRAWN_LOOKS = [
  { design: 'Adwaita', palettes: { Light: '#fafafb #ffffff #0461be #4b4b4b', Dark: '#222226 #36363a #81d0ff #0a0a0b' },
    font: /^"Adwaita Sans", /, corner: '9px', track: [46, 26], knob: [20, 20], room: [3, 23] },
  { design: 'Fluent', palettes: { Light: '#fafafa #ffffff #115ea3 #292929', Dark: '#1f1f1f #292929 #96c6fa #141414' },
    font: /^"Segoe UI Variable", "Segoe UI", /, corner: '4px', track: [40, 20], knob: [14, 14], room: [3, 23] },
];
for (const drawn of DRAWN_LOOKS) {
  test(`${drawn.design} has its own font, corners, switch and palettes`, async ({ page }, testInfo) => {
    desktopOnly(testInfo);
    const errors = await start(page);
    await readBook(page, { title: 'Designed', author: 'Chooser', rawChapters: chapters(1) });
    await openReadingSettings(page, 'Look');
    const root = page.locator('#bats-root');
    const colours = place => place.evaluate(e => ['bg', 'card', 'accent', 'bar'].map(role => getComputedStyle(e).getPropertyValue(`--${role}`)).join(' '));
    const theme = name => readingSettings(page).getByRole('button', { name: `${name} theme`, exact: true });
    for (const [design, palettes] of [[drawn.design, { ...OWN_PALETTES, ...drawn.palettes }], ['Material', OWN_PALETTES], ['Apple', OWN_PALETTES]]) {
      await designChosen(page, design);
      for (const [name, palette] of Object.entries(palettes)) {
        expect(await colours(theme(name)), `the swatch of ${name} in ${design}`).toBe(palette);
        await theme(name).click();
        await expect(theme(name)).toHaveAttribute('aria-pressed', 'true');
        expect(await colours(root), `${name} in ${design}`).toBe(palette);
      }
    }
    await designChosen(page, drawn.design);
    expect(await root.evaluate(e => getComputedStyle(e).fontFamily)).toMatch(drawn.font);
    const toggle = readingSettings(page).locator('.switch:visible').first();
    const size = place => place.evaluate(e => { const box = e.getBoundingClientRect(); return [box.width, box.height]; });
    expect(await size(toggle.locator('.track'))).toEqual(drawn.track);
    expect(await size(toggle.locator('.knob'))).toEqual(drawn.knob);
    const material = readingSettings(page).getByRole('group', { name: 'Design' }).getByRole('button', { name: 'Material' });
    expect(await material.evaluate(e => getComputedStyle(e).borderRadius)).toBe(drawn.corner);
    // the knob stands as far from each end of the track, off and on
    const room = () => toggle.evaluate(e => {
      const track = e.querySelector('.track').getBoundingClientRect(), knob = e.querySelector('.knob').getBoundingClientRect();
      return [knob.left - track.left, track.right - knob.right];
    });
    for (let press = 0; press < 2; press += 1) {
      const on = await toggle.getAttribute('aria-pressed') === 'true';
      await expect.poll(room).toEqual(on ? drawn.room.toReversed() : drawn.room);
      await toggle.click();
      await expect(toggle).toHaveAttribute('aria-pressed', String(!on));
    }
    expect(errors).toEqual([]);
  });
}

// Fluent's look has solid grounds only (quire#1433): Mica and Acrylic show what is behind the window, which no page can
// draw and no contrast can be proven on
test('Fluent draws every ground solid, in Light and in Dark', async ({ page }, testInfo) => {
  desktopOnly(testInfo);
  const errors = await start(page);
  await readBook(page, { title: 'Designed', author: 'Chooser', rawChapters: chapters(1) });
  await openReadingSettings(page, 'Look');
  await designChosen(page, 'Fluent');
  for (const name of ['Light', 'Dark']) {
    await readingSettings(page).getByRole('button', { name: `${name} theme`, exact: true }).click();
    // each colour of the palette is six hex digits, and nothing is blurred
    const found = await page.locator('#bats-root').evaluate(root => {
      const roles = ['bg', 'card', 'line', 'bar', 'barhi', 'banner', 'ruler', 'accent', 'hl', 'hl2', 'mark'];
      const style = getComputedStyle(root);
      return {
        translucent: roles.filter(role => !/^#[0-9a-f]{6}$/.test(style.getPropertyValue(`--${role}`))),
        blurred: [root, ...root.querySelectorAll('*')].filter(e => getComputedStyle(e).backdropFilter !== 'none').map(e => e.id),
      };
    });
    expect(found, name).toEqual({ translucent: [], blurred: [] });
  }
  expect(errors).toEqual([]);
});

// The choice's stored code: Adwaita's (3) and Fluent's (4, quire#1433) are new, and the codes a stored library or a backup
// already holds (0 the device's, 1 Material, 2 Apple, 3 Adwaita) mean what they meant (quire#1434)
for (const [design, worn, stored] of [['Adwaita', 'adwaita', 3], ['Fluent', 'fluent', 4]]) {
  test(`${design} is kept across a relaunch and in the backup, and the older codes of a backup are read as before`, async ({ page }, testInfo) => {
    desktopOnly(testInfo);
    const errors = await start(page);
    const root = page.locator('#bats-root');
    await readBook(page, { title: 'Designed', author: 'Chooser', rawChapters: chapters(1) });
    await openReadingSettings(page, 'Look');
    await designChosen(page, design);
    await reload(page);
    await expect(bookPage(page)).toBeVisible();
    await expect(root).toHaveAttribute('data-look', worn);
    await toLibrary(page);
    await librarySettings(page);
    const backup = JSON.parse(await exportedBackup(page));
    expect(backup.settings.look).toBe(stored);
    for (const [code, look, choice] of [[2, 'hig', 'Apple'], [stored, worn, design], [1, 'material', 'Material'], [0, 'material', 'Device']]) {
      backup.settings.look = code;
      await restoreInput(page).setInputFiles([rawFile('quire-backup.json', JSON.stringify(backup))]);
      await dialog(page, 'Backup restored').getByRole('button', { name: 'Done' }).click();
      await expect(root, `code ${code}`).toHaveAttribute('data-look', look);
      await openBook(page, 'Designed');
      await openReadingSettings(page, 'Look');
      const chosen = readingSettings(page).getByRole('group', { name: 'Design' }).getByRole('button', { name: choice, exact: true });
      await expect(chosen, `code ${code}`).toHaveAttribute('aria-pressed', 'true');
      await page.keyboard.press('Escape');
      await toLibrary(page);
      await librarySettings(page);
    }
    expect(errors).toEqual([]);
  });
}
