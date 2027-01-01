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
  librarySettings, exportedBackup, restoreInput, appleDevice, epubFile, importFiles, menuItem, bookMenu, libraryMenu, openSortMenu,
  collectionButton, rawMouse,
} from './helpers.js';
import { walkEveryScreen, appPlayed } from './walk.js';
import { toastClear } from './controls-shown.js';
import { noteBooks } from './note-books.js';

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

// The choice is stored by its name (quire#1633, keyword: stored choice), and the codes a stored library or a backup of before
// names holds: Adwaita's (3) and Fluent's (4, quire#1433), and those before them (0 the device's, 1 Material, 2 Apple, 3 Adwaita) mean what they meant (quire#1434)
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
    expect(backup.settings.look).toBe(worn);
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

// Apple's structure (quire#1336, keyword: look structure), as the HIG has it: a pushed screen's bar goes back by a chevron
// and centres its title (Toolbars), a sheet is dismissed by Done at its head's trailing end (Sheets), a menu of actions is
// an action sheet whose last button is Cancel (Action sheets). Material's stands as it did. Each control keeps its id in
// both looks, so each screen of the walk is named here with the ids it is told by, and what each look gives it
const CHEVRON = '\ue5cb', ARROW = '\ue5c4', CROSS = '\ue5cd';
// screen: [the back item, the title, whether Apple's look centres the title in the bar]
const BARS = {
  'the Hidden screen': ['shelf-back', 'shelf-title', true],
  'the Archived screen': ['shelf-back', 'shelf-title', true],
  'the Trash screen': ['shelf-back', 'shelf-title', true],
  'a catalogue\'s page': ['catalogue-back', 'catalogue-title', true],
  Settings: ['settings-back', 'settings-title', true],
  Sync: ['sync-back', 'sync-title', true],
  Dictionaries: ['dictionaries-back', 'dictionaries-title', true],
  'About Quire': ['about-back', 'about-title', true],
  Words: ['words-back', 'words-title', true],
  Review: ['review-back', 'review-title', true],
  'the reader with its bars': ['back-to-library', 'chapter-title', false],
};
// screen: [the dismissal, the title it stands beside (none: tabs or a field do), its words in Material, where it stands there]
const SHEETS = {
  'the collections panel': ['collections-done', 'collections-title', 'Done', 'foot'],
  'Reading statistics': ['stats-done', 'stats-title', 'Done', 'foot'],
  Catalogues: ['catalogues-done', 'catalogues-title', 'Done', 'foot'],
  Bookshelf: ['bookshelf-done', 'bookshelf-title', 'Done', 'foot'],
  'a catalogue\'s page': ['catalogue-close', null, CROSS, 'head'],
  Contents: ['contents-close', null, CROSS, 'head'],
  Annotations: ['annotations-close', null, CROSS, 'head'],
  'Search in book': ['search-close', null, CROSS, 'head'],
  'Reading settings, Look': ['typography-close', 'typography-title', 'Close', 'head'],
  'a footnote': ['footnote-close', 'footnote-title', 'Close', 'foot'],
  'a word looked up': ['dictionary-close', 'dictionary-word', 'Close', 'foot'],
};
// screen: [the menu, its last item in Material]
const MENUS = {
  'the sort and view menu': ['sort-menu-box', 'Close'],
  'the book menu': ['card-menu-box', 'Move to Trash'],
  'the library menu': ['library-menu-box', 'Close'],
};

/** Where the text of the element id is, against the box of its bar or sheet: how far its middle is from the box's */
const offCentre = (page, id, within) => page.evaluate(([id, within]) => {
  const range = document.createRange();
  range.selectNodeContents(document.getElementById(id));
  const text = range.getBoundingClientRect(), box = document.getElementById(id).closest(within).getBoundingClientRect();
  return Math.abs((text.left + text.right) / 2 - (box.left + box.right) / 2);
}, [id, within]);

/** Where the dismissal id stands in its dialog: at its head or its foot, and how far its end is from the dialog's */
const dismissalPlace = (page, id) => page.evaluate(id => {
  const button = document.getElementById(id), dialog = button.closest('[role=dialog]');
  const at = button.getBoundingClientRect(), box = dialog.getBoundingClientRect();
  return { place: at.top - box.top < 48 ? 'head' : 'foot', trailing: box.right - at.right < 32 };
}, id);

/** The screen shown has the structure of the look worn (hig, or Material's) */
async function structured(page, screen, hig) {
  if (BARS[screen]) {
    const [back, title, centred] = BARS[screen];
    await expect(page.locator(`#${back}`), `the back item of ${screen}`).toHaveText(hig ? CHEVRON : ARROW);
    if (hig && centred) expect(await offCentre(page, title, '#shelf-header,#catalogue-header,.tbar'), `the title of ${screen} is off the middle by`).toBeLessThan(16);
  }
  if (screen === 'book info') {
    const back = page.locator('#book-info-back');
    await expect(back, 'the back item of book info').toHaveText(hig ? 'Library' : '\u2190 Library');
    expect(await back.evaluate(e => getComputedStyle(e, '::before').content), 'the chevron of book info').toMatch(hig ? /^"\u2039"/ : /^none$/);
  }
  if (SHEETS[screen]) {
    const [dismissal, title, words, place] = SHEETS[screen];
    const button = page.locator(`#${dismissal}`);
    await expect(button, `the dismissal of ${screen}`).toHaveCount(1);
    await expect(button, `the dismissal of ${screen}`).toHaveText(hig ? 'Done' : words);
    expect(await dismissalPlace(page, dismissal), `the dismissal of ${screen}`).toEqual({ place: hig ? 'head' : place, trailing: hig || expect.any(Boolean) });
    if (hig && title) expect(await offCentre(page, title, '[role=dialog]'), `the title of ${screen} is off the middle by`).toBeLessThan(16);
  }
  if (MENUS[screen]) {
    const [menu, last] = MENUS[screen];
    const items = page.locator(`#${menu}`).getByRole('menuitem');
    await expect(items.last(), `the last item of ${screen}`).toHaveText(hig ? 'Cancel' : last);
    await expect(items.filter({ hasText: /^(Close|Cancel)$/ }), `the ways to leave ${screen}`).toHaveCount(hig || last === 'Close' ? 1 : 0);
  }
}

for (const design of ['Apple', 'Material']) {
  test(`in ${design}'s look every bar, sheet and menu has ${design}'s structure`, async ({ page }, testInfo) => {
    desktopOnly(testInfo);
    test.setTimeout(240000);
    await page.addInitScript(appPlayed);
    const walked = [];
    await walkEveryScreen(page, {
      design,
      look: async screen => {
        walked.push(screen);
        await structured(page, screen, design === 'Apple');
      },
      back: () => page.keyboard.press('Escape'),
    });
    expect(Object.keys({ ...BARS, ...SHEETS, ...MENUS }).filter(screen => !walked.includes(screen)), 'screens named here the walk never showed').toEqual([]);
  });
}

// On a phone an action sheet rises from the window's foot, the way out of it nearest the thumb; Cancel changes nothing, the
// focus goes back to what opened it, and the Undo toast is not over it. A window with room for it keeps the menu in its middle
test('in Apple\'s look each menu on a phone is an action sheet at the window\'s foot, and Cancel leaves it', async ({ page }, testInfo) => {
  desktopOnly(testInfo);
  await page.setViewportSize({ width: 390, height: 844 });
  await page.addInitScript(appleDevice);
  const errors = await start(page);
  await importFiles(page, [epubFile({ title: 'Shelved', author: 'A' }), epubFile({ title: 'Taken Away', author: 'B' })], 2);
  await bookMenu(page, 'Shelved');
  await menuItem(page, 'Collections').click();
  const collections = dialog(page, 'Collections');
  await collections.getByRole('button', { name: 'New collection' }).click();
  const field = dialog(page, 'New collection').getByRole('textbox', { name: 'Name' });
  await field.fill('Read soon');
  await field.press('Enter');
  await collections.getByRole('button', { name: 'Done', exact: true }).click();
  await expect(collections).toBeHidden();
  // the Undo offer stays up while the menus open
  await bookMenu(page, 'Taken Away');
  await menuItem(page, 'Move to Trash').click();
  await expect(page.getByRole('button', { name: 'Undo', exact: true })).toBeVisible();
  const menus = [
    ['Library menu', () => libraryMenu(page), page.getByRole('button', { name: 'More options' })],
    ['Sort and view', () => openSortMenu(page), page.getByRole('button', { name: 'Sort and view', exact: true })],
    ['Book menu', () => bookMenu(page, 'Shelved'), page.getByRole('button', { name: 'Book menu' })],
    ['Collection', () => collectionButton(page).click(), collectionButton(page)],
  ];
  for (const [name, open, opener] of menus) {
    await open();
    const menu = page.getByRole('menu', { name, exact: true });
    await expect(menu).toBeVisible();
    const box = await menu.boundingBox();
    expect(box.y + box.height, `${name} ends at the window's foot`).toBe(844);
    expect([box.x, box.width], `${name} is as wide as the phone, less its margins`).toEqual([8, 374]);
    const cancel = menu.getByRole('menuitem', { name: 'Cancel', exact: true });
    await expect(cancel, `${name}'s Cancel`).toBeInViewport({ ratio: 1 });
    expect(await toastClear(page), `items of ${name} under the toast`).toEqual([]);
    await cancel.click();
    await expect(menu).toBeHidden();
    await expect(opener, `the focus after ${name}`).toBeFocused();
  }
  await page.setViewportSize({ width: 1024, height: 768 });
  await libraryMenu(page);
  const box = await page.getByRole('menu', { name: 'Library menu' }).boundingBox();
  expect(Math.abs(box.y + box.height / 2 - 384), 'in a tablet\'s window the menu is in the middle').toBeLessThan(2);
  await menuItem(page, 'Cancel').click();
  expect(errors).toEqual([]);
});

// An iPhone turned sideways: the room its cutout and its home bar take of the window
const SIDEWAYS = { width: 844, height: 390 }, INSETS = { top: 0, right: 59, bottom: 21, left: 59 };

/** The Collections of the book named title, open, with eight made in it, the most there can be */
async function eightCollections(page, title) {
  await bookMenu(page, title);
  await menuItem(page, 'Collections').click();
  const collections = dialog(page, 'Collections');
  for (let n = 1; n <= 8; n++) {
    await collections.getByRole('button', { name: 'New collection' }).click();
    const field = dialog(page, 'New collection').getByRole('textbox', { name: 'Name' });
    await field.fill(`Shelf ${n}`);
    await field.press('Enter');
    await expect(collections.getByRole('button', { name: `Shelf ${n}`, exact: true })).toBeVisible();
  }
  return collections;
}

// A sheet's head stays at its top as the rest scrolls, and nothing of the rest shows above it: a head held under the box's
// padding leaves a strip of it over the title and Done. A dialog and a sheet over the page pad their tops differently
// (16 px and 12), so one of each is scrolled, end to end; and so is a menu, whose Cancel is held at its foot in the same way.
// The window is an iPhone's turned sideways, its cutout and home bar over the page: a dialog too tall for it is as tall as the
// room they leave, so Done is not under the window's edge
test('in Apple\'s look nothing of a sheet shows above its head as it scrolls', async ({ page }, testInfo) => {
  desktopOnly(testInfo);
  await page.addInitScript(appleDevice);
  const devtools = await page.context().newCDPSession(page);
  await devtools.send('Emulation.setSafeAreaInsetsOverride', { insets: INSETS });
  /** What is in the middle of the box, 6 px below its top or 3 px above its foot, at each step of its scrolling, each thing
      once; held is the id of what is held there */
  const seenAt = (box, edge, held) => box.evaluate((box, [edge, held]) => {
    const { left, width, top, bottom } = box.getBoundingClientRect(), range = box.scrollHeight - box.clientHeight, seen = new Set();
    if (range < 80) return [`it scrolls ${range} px, too few for its rows to pass what is held`];
    for (let scrolled = 0; scrolled <= range; scrolled += 8) {
      box.scrollTop = scrolled;
      const hit = document.elementFromPoint(left + width / 2, edge === 'top' ? top + 6 : bottom - 3);
      seen.add(!hit ? 'outside the window' : hit.closest(`#${held}`) ? held : hit === box ? 'its padding' : `${hit.id}: ${hit.textContent.slice(0, 40)}`);
    }
    return [...seen];
  }, [edge, held]);
  const done = sheet => sheet.getByRole('button', { name: 'Done', exact: true });
  /** How far the sheet's Done is outside the room the insets leave, over each edge (0: inside) */
  const doneOutside = async sheet => {
    const box = await done(sheet).boundingBox();
    return {
      top: Math.max(0, INSETS.top - box.y), right: Math.max(0, box.x + box.width - (SIDEWAYS.width - INSETS.right)),
      bottom: Math.max(0, box.y + box.height - (SIDEWAYS.height - INSETS.bottom)), left: Math.max(0, INSETS.left - box.x),
    };
  };
  const INSIDE = { top: 0, right: 0, bottom: 0, left: 0 };
  const errors = await start(page);
  await importFiles(page, [epubFile({ title: 'Shelved', author: 'A' })], 1);
  const collections = await eightCollections(page, 'Shelved');
  await page.setViewportSize(SIDEWAYS);
  expect.soft(await doneOutside(collections), 'Done of Collections outside the window').toEqual(INSIDE);
  expect.soft(await seenAt(collections, 'top', 'collections-head'), 'at the top of Collections').toEqual(['collections-head']);
  await done(collections).click();
  await expect(collections).toBeHidden();
  await libraryMenu(page);
  expect.soft(await seenAt(page.getByRole('menu', { name: 'Library menu' }), 'foot', 'menu-close'), 'at the foot of the library menu').toEqual(['menu-close']);
  await menuItem(page, 'Bookshelf').click();
  const bookshelf = dialog(page, 'Bookshelf');
  await expect(bookshelf).toBeVisible();
  expect.soft(await doneOutside(bookshelf), 'Done of Bookshelf outside the window').toEqual(INSIDE);
  await done(bookshelf).click();
  await expect(bookshelf).toBeHidden();
  await page.setViewportSize({ width: 1024, height: 768 });
  await readBook(page, noteBooks.notes.opts);
  await bookPage(page).getByRole('link', { name: '5', exact: true }).click();
  const note = dialog(page, 'Footnote');
  await expect(note).toBeVisible();
  expect.soft(await seenAt(note, 'top', 'footnote-head'), 'at the top of a footnote').toEqual(['footnote-head']);
  expect(errors).toEqual([]);
});

/** How far a dialog's or a menu's first row is over the room the insets leave, scrolled to its start, and its last row under
    it, scrolled to its end (0: inside); taller says it has more than that room holds */
const rowsOutside = box => box.evaluate((box, room) => {
  const rows = [...box.querySelectorAll('button,[role^=menuitem],[id$="-title"]')].filter(row => row.checkVisibility() && row.getClientRects().length > 0);
  const edges = side => rows.map(row => row.getBoundingClientRect()[side]);
  box.scrollTop = 0;
  const first = Math.max(0, room.top - Math.min(...edges('top')));
  box.scrollTop = box.scrollHeight;
  const last = Math.max(0, Math.max(...edges('bottom')) - room.bottom);
  return { taller: box.scrollHeight > room.bottom - room.top, first, last };
}, { top: INSETS.top, bottom: SIDEWAYS.height - INSETS.bottom });

// A dialog or menu is as tall as the room the safe area leaves at most, its padding counted, and scrolls inside it, so its
// ends are never past the window's edge or under a system bar (quire#1627, keyword: menu-room)
for (const design of ['Material', 'Apple', 'Adwaita', 'Fluent']) {
  test(`in ${design}'s look a dialog or menu taller than the window keeps its first and last row inside the safe area`, async ({ page }, testInfo) => {
    desktopOnly(testInfo);
    const devtools = await page.context().newCDPSession(page);
    await devtools.send('Emulation.setSafeAreaInsetsOverride', { insets: INSETS });
    const INSIDE = { taller: true, first: 0, last: 0 };
    const errors = await start(page);
    await readBook(page, { title: 'Shelved', author: 'A', rawChapters: chapters(1, 4) });
    await openReadingSettings(page, 'Look');
    await designChosen(page, design);
    await page.keyboard.press('Escape');
    await expect(readingSettings(page)).toBeHidden();
    await toLibrary(page);
    // a spine on the Bookshelf, as a reader's has
    await bookMenu(page, 'Shelved');
    await menuItem(page, 'Add to Want to read').click();
    const collections = await eightCollections(page, 'Shelved');
    await page.setViewportSize(SIDEWAYS);
    expect.soft(await rowsOutside(collections), 'the rows of Collections').toEqual(INSIDE);
    await page.keyboard.press('Escape');
    await expect(collections).toBeHidden();
    await libraryMenu(page);
    expect.soft(await rowsOutside(page.getByRole('menu', { name: 'Library menu' })), 'the rows of the library menu').toEqual(INSIDE);
    await menuItem(page, 'Bookshelf').click();
    const bookshelf = dialog(page, 'Bookshelf');
    await expect(bookshelf).toBeVisible();
    expect.soft(await rowsOutside(bookshelf), 'the rows of the Bookshelf').toEqual(INSIDE);
    expect(errors).toEqual([]);
  });
}

// A menu gives the focus back to what opened it in every look and whichever way it is left (layer.bats, _gives_back): here
// Material's, by Escape and by a press outside it
test('in Material\'s look each menu left by Escape or by a press outside gives the focus back to what opened it', async ({ page }, testInfo) => {
  desktopOnly(testInfo);
  const errors = await start(page);
  await importFiles(page, [epubFile({ title: 'Shelved', author: 'A' })], 1);
  const menus = [
    ['Library menu', page.getByRole('button', { name: 'More options' })],
    ['Sort and view', page.getByRole('button', { name: 'Sort and view', exact: true })],
    ['Book menu', page.getByRole('button', { name: 'Book menu' })],
  ];
  const ways = [
    ['Escape', () => page.keyboard.press('Escape')],
    ['a press outside', () => rawMouse(page, 'click', 5, 5)],
  ];
  for (const [name, opener] of menus) for (const [way, leave] of ways) {
    await opener.click();
    const menu = page.getByRole('menu', { name, exact: true });
    await expect(menu).toBeVisible();
    await leave();
    await expect(menu).toBeHidden();
    await expect(opener, `the focus after ${name}, left by ${way}`).toBeFocused();
  }
  expect(errors).toEqual([]);
});

// The structure follows the setting at once, with the sheet it is chosen in open: the pressed choice keeps the focus, and
// Material's structure comes back whole
test('the structure changes with the Design setting, and the choice keeps the focus', async ({ page }, testInfo) => {
  desktopOnly(testInfo);
  const errors = await start(page);
  await readBook(page, { title: 'Designed', author: 'Chooser', rawChapters: chapters(1) });
  await openReadingSettings(page, 'Look');
  const close = page.locator('#typography-close');
  const design = readingSettings(page).getByRole('group', { name: 'Design' });
  for (const [choice, words, glyph] of [['Apple', 'Done', CHEVRON], ['Adwaita', 'Close', ARROW], ['Apple', 'Done', CHEVRON],
    ['Fluent', 'Close', ARROW], ['Apple', 'Done', CHEVRON], ['Material', 'Close', ARROW]]) {
    await designChosen(page, choice);
    await expect(design.getByRole('button', { name: choice, exact: true })).toBeFocused();
    await expect(close).toHaveText(words);
    await expect(page.locator('#back-to-library')).toHaveText(glyph);
    // a dismissal is one button, wherever it stands, and Cancel is Apple's alone
    for (const id of ['collections-done', 'contents-close', 'search-close', 'menu-close']) await expect(page.locator(`#${id}`)).toHaveCount(1);
    await expect(page.locator('#card-menu-cancel')).toHaveCount(choice === 'Apple' ? 1 : 0);
  }
  await close.click();
  await expect(readingSettings(page)).toBeHidden();
  expect(errors).toEqual([]);
});
