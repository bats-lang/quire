// Reading settings: each control changes the page as it moves, and
// every setting is kept without being saved by hand.

import { test, expect, onAndroid } from './fixtures.js';
import { start, readBook, toLibrary, openBook, chapters, bookPage, dialog, openSettings, colours, reload,
  readingSettings, openReadingSettings, quiet,
} from './helpers.js';
import { writesDone } from './relaunch.js';
import { TINY_PNG } from './create-epub.js';

const para = page => bookPage(page).locator('p').first();
const style = (page, prop) => para(page).evaluate((e, p) => getComputedStyle(e)[p], prop);
// the margins setting is the book container's paddings (the container is the page's child, quire#1131)
const containerPadding = page => bookPage(page).locator('[data-book-container]').first().evaluate(e => getComputedStyle(e).paddingLeft);
const sheet = page => dialog(page, 'Reading settings');
const slider = (page, name) => sheet(page).getByRole('slider', { name });
const choose = (page, name) => sheet(page).getByRole('button', { name, exact: true }).click();
// the sheet as a whole, on whichever tab, and its sliders
const more = page => readingSettings(page);
const moreSlider = (page, name) => more(page).getByRole('slider', { name });

// The sheet's tabs (#288): every reading setting one tap away in the one
// sheet, with nothing opened over it; WAI-ARIA's tabs pattern (one tab
// selected and in the Tab order, the arrow keys, Home and End moving
// the focus and the panel with it)
test('the reading settings are tabs in the one sheet, by tap and by keyboard', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, { title: 'Tabbed Sheet', author: 'Settings Tests', rawChapters: chapters(1) });
  await openSettings(page);
  const tabs = sheet(page).getByRole('tablist', { name: 'Reading settings' });
  const tab = name => tabs.getByRole('tab', { name, exact: true });
  const panel = name => sheet(page).getByRole('tabpanel', { name, exact: true });
  const names = ['Look', 'Page', 'Turning', 'Read aloud'];
  await expect(tabs.getByRole('tab')).toHaveText(names);
  // no control says only "More"
  await expect(sheet(page).getByRole('button', { name: /^More\b/ })).toHaveCount(0);
  const shown = async chosen => {
    for (const name of names) {
      await expect(tab(name)).toHaveAttribute('aria-selected', String(name === chosen));
      await expect(tab(name)).toHaveAttribute('tabindex', name === chosen ? '0' : '-1');
      if (name === chosen) await expect(panel(name)).toBeVisible();
      else await expect(panel(name)).toBeHidden();
    }
    // one modal layer: the sheet, and nothing over it
    await expect(page.locator('[aria-modal="true"]:visible')).toHaveCount(1);
  };
  // the sheet opens on Look
  await shown('Look');
  await expect(panel('Look').getByRole('group', { name: 'Theme', exact: true })).toBeVisible();
  // by tap
  await tab('Turning').click();
  await shown('Turning');
  await expect(panel('Turning').getByRole('group', { name: 'Tap to turn pages' })).toBeVisible();
  await tab('Page').click();
  await shown('Page');
  await expect(panel('Page').getByRole('button', { name: 'Justify text', exact: true })).toBeVisible();
  // by keyboard: the arrows move along, round at the ends, and Home and End
  await expect(tab('Page')).toBeFocused();
  await page.keyboard.press('ArrowRight');
  await expect(tab('Turning')).toBeFocused();
  await shown('Turning');
  await page.keyboard.press('ArrowRight');
  await expect(tab('Read aloud')).toBeFocused();
  await shown('Read aloud');
  await expect(panel('Read aloud').getByRole('combobox', { name: 'Reading speed' })).toBeVisible();
  await page.keyboard.press('ArrowRight');
  await expect(tab('Look')).toBeFocused();
  await shown('Look');
  await page.keyboard.press('ArrowLeft');
  await expect(tab('Read aloud')).toBeFocused();
  await page.keyboard.press('Home');
  await expect(tab('Look')).toBeFocused();
  await page.keyboard.press('End');
  await expect(tab('Read aloud')).toBeFocused();
  await shown('Read aloud');
  // Tab leaves the tabs for the panel, not the next tab
  await page.keyboard.press('Tab');
  await expect(panel('Read aloud').getByRole('combobox', { name: 'Reading speed' })).toBeFocused();
  // one Escape closes the sheet, and it opens on Look again
  await page.keyboard.press('Escape');
  await expect(sheet(page)).toBeHidden();
  await openSettings(page);
  await shown('Look');
  expect(errors).toEqual([]);
});

test('size, line spacing and margins change the page, and are kept', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, { title: 'Typeset', author: 'Settings Tests', rawChapters: chapters(2) });
  await openSettings(page);
  await slider(page, 'Size').fill('28');
  await expect.poll(() => style(page, 'fontSize')).toBe('28px');
  await slider(page, 'Line spacing').fill('20');
  await expect.poll(() => style(page, 'lineHeight')).toBe(`${28 * 2}px`);
  const narrow = await containerPadding(page);
  await openReadingSettings(page, 'Page');
  await moreSlider(page, 'Margins').fill('4');
  await expect.poll(() => containerPadding(page)).not.toBe(narrow);
  const wide = await containerPadding(page);
  await choose(page, 'Close');
  await expect(sheet(page)).toBeHidden();
  await toLibrary(page);
  await reload(page);
  await openBook(page, 'Typeset');
  await expect.poll(() => style(page, 'fontSize')).toBe('28px');
  expect(await style(page, 'lineHeight')).toBe(`${28 * 2}px`);
  expect(await containerPadding(page)).toBe(wide);
  await openSettings(page);
  await expect(slider(page, 'Size')).toHaveValue('28');
  expect(errors).toEqual([]);
});

test('alignment, hyphenation and the spacings change the page, and are kept', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, { title: 'Spaced', author: 'Settings Tests', rawChapters: chapters(2) });
  const toggle = name => more(page).getByRole('button', { name, exact: true });
  // ragged and hyphenated to start with (WCAG 1.4.8: not justified)
  expect(await style(page, 'textAlign')).toBe('start');
  expect(await style(page, 'hyphens')).toBe('auto');
  expect(await style(page, 'letterSpacing')).toBe('normal');
  await openReadingSettings(page, 'Page');
  await expect(toggle('Justify text')).toHaveAttribute('aria-pressed', 'false');
  await toggle('Justify text').click();
  await expect.poll(() => style(page, 'textAlign')).toBe('justify');
  await expect(toggle('Justify text')).toHaveAttribute('aria-pressed', 'true');
  await expect(toggle('Hyphenation')).toHaveAttribute('aria-pressed', 'true');
  await toggle('Hyphenation').click();
  await expect.poll(() => style(page, 'hyphens')).toBe('manual');
  // the spacings reach what WCAG 1.4.12 asks a page to take
  await openReadingSettings(page, 'Look');
  await moreSlider(page, 'Paragraph spacing').fill('20');
  await expect.poll(() => style(page, 'marginBottom')).toBe(`${18 * 2}px`);
  await moreSlider(page, 'Letter spacing').fill('12');
  await expect.poll(async () => parseFloat(await style(page, 'letterSpacing'))).toBeCloseTo(18 * 0.12, 1);
  await moreSlider(page, 'Word spacing').fill('16');
  await expect.poll(async () => parseFloat(await style(page, 'wordSpacing'))).toBeCloseTo(18 * 0.16, 1);
  await expect(more(page)).toContainText('0.12');
  await choose(page, 'Close');
  await toLibrary(page);
  await reload(page);
  await openBook(page, 'Spaced');
  await expect.poll(() => style(page, 'textAlign')).toBe('justify');
  expect(await style(page, 'hyphens')).toBe('manual');
  expect(await style(page, 'marginBottom')).toBe(`${18 * 2}px`);
  expect(parseFloat(await style(page, 'letterSpacing'))).toBeCloseTo(18 * 0.12, 1);
  expect(parseFloat(await style(page, 'wordSpacing'))).toBeCloseTo(18 * 0.16, 1);
  // the sheet scrolls on a short window to its last row
  await openReadingSettings(page, 'Look');
  const reset = more(page).getByRole('button', { name: 'Reset reading settings', exact: true });
  await reset.scrollIntoViewIfNeeded();
  await expect(reset).toBeInViewport();
  expect(errors).toEqual([]);
});

test('a book\'s images are dimmed in the dark theme, unless that is turned off', async ({ page }) => {
  await start(page);
  await readBook(page, {
    title: 'Dim', author: 'Settings Tests',
    rawChapters: [{ body: '<p><img src="images/a.png" alt="picture"/></p><p>Words.</p>' }],
    extraEntries: [{ name: 'OEBPS/images/a.png', data: TINY_PNG, store: true }],
  });
  const filter = () => bookPage(page).getByRole('img', { name: 'picture' }).evaluate(e => getComputedStyle(e).filter);
  await openSettings(page);
  await choose(page, 'Light theme');
  await expect.poll(filter).toBe('none');
  await choose(page, 'Dark theme');
  await expect.poll(filter).toBe('brightness(0.8)');
  // and in the other dark-ground themes
  await choose(page, 'Night theme');
  await expect.poll(filter).toBe('brightness(0.8)');
  await choose(page, 'Grey theme');
  await expect.poll(filter).toBe('brightness(0.8)');
  await choose(page, 'Sepia theme');
  await expect.poll(filter).toBe('none');
  await choose(page, 'Dark theme');
  const dim = more(page).getByRole('button', { name: 'Dim images in the dark themes', exact: true });
  await expect(dim).toHaveAttribute('aria-pressed', 'true');
  await dim.click();
  await expect(dim).toHaveAttribute('aria-pressed', 'false');
  await expect.poll(filter).toBe('none');
  await choose(page, 'Close');
  // a reload comes back to the book, and the setting was kept
  await reload(page);
  await expect(bookPage(page)).toBeVisible();
  await expect.poll(filter).toBe('none');
});

test('the fonts can be chosen', async ({ page }) => {
  await start(page);
  await readBook(page, { title: 'Faces', author: 'Settings Tests', rawChapters: chapters(1, 5) });
  await openSettings(page);
  await choose(page, 'Inter');
  await expect.poll(() => style(page, 'fontFamily')).toMatch(/^Inter/);
  await choose(page, 'Literata');
  await expect.poll(() => style(page, 'fontFamily')).toMatch(/^Literata/);
  // the page's text is set in the bundled font, upright
  await expect.poll(() => page.evaluate(() => document.fonts.check('18px Literata'))).toBe(true);
  expect(await style(page, 'fontStyle')).toBe('normal');
});

test('Atkinson Hyperlegible can be chosen, and is fetched only then', async ({ page }) => {
  await start(page);
  await readBook(page, { title: 'Legible', author: 'Settings Tests', rawChapters: chapters(1, 5) });
  const status = () => page.evaluate(() =>
    [...document.fonts].filter(f => f.family.replace(/["']/g, '') === 'Atkinson Hyperlegible').map(f => f.status));
  // declared, not loaded
  expect(await status()).toContain('unloaded');
  expect(await status()).not.toContain('loaded');
  await openSettings(page);
  await choose(page, 'Atkinson');
  await expect(sheet(page).getByRole('button', { name: 'Atkinson', exact: true })).toHaveAttribute('aria-pressed', 'true');
  await expect.poll(() => style(page, 'fontFamily')).toMatch(/^["']?Atkinson Hyperlegible/);
  await expect.poll(status).toContain('loaded');
});

test('the themes change the colours, the choice is kept, and auto follows the system', async ({ page }) => {
  // midday: at night, auto is the night theme whatever the system asks
  await page.clock.install({ time: new Date('2026-06-01T12:00:00Z') });
  await start(page);
  await readBook(page, { title: 'Colours', author: 'Settings Tests', rawChapters: chapters(1, 5) });
  const bg = async () => (await colours(page)).bg.join(',');
  const lum = ([r, g, b]) => 0.2126 * r + 0.7152 * g + 0.0722 * b;
  await openSettings(page);
  await choose(page, 'Light theme');
  const light = await bg();
  expect(lum(light.split(',').map(Number))).toBeGreaterThan(200);
  await choose(page, 'Dark theme');
  await expect.poll(bg).not.toBe(light);
  const dark = await colours(page);
  expect(lum(dark.bg)).toBeLessThan(60);
  expect(lum(dark.fg)).toBeGreaterThan(160);
  await choose(page, 'Sepia theme');
  await expect.poll(bg).not.toBe(dark.bg.join(','));
  const sepia = await bg();
  expect(sepia).not.toBe(light);
  const [r, , b] = sepia.split(',').map(Number);
  expect(r - b).toBeGreaterThan(20);
  // kept after a reload, which comes back to the book
  await page.keyboard.press('Escape');
  await reload(page);
  await expect(bookPage(page)).toBeVisible();
  expect(await bg()).toBe(sepia);
  // auto: light, then dark when the system asks for it
  await openSettings(page);
  await sheet(page).getByRole('group', { name: 'Theme' }).getByRole('button', { name: 'Auto', exact: true }).click();
  await page.emulateMedia({ colorScheme: 'light' });
  await expect.poll(bg).toBe(light);
  await page.emulateMedia({ colorScheme: 'dark' });
  await expect.poll(bg).toBe(dark.bg.join(','));
});

// quire#501: the themes are swatches of their palettes, not six wrapping
// words: each button wears its theme's classes, so its sample and ground are
// that theme's own pair, whatever theme is on the page
test('each theme is a swatch of its own palette, named by its word, the chosen one ringed', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, { title: 'Swatches', author: 'Settings Tests', rawChapters: chapters(1, 3) });
  await openSettings(page);
  const group = sheet(page).getByRole('group', { name: 'Theme' });
  const names = ['Light', 'Sepia', 'Dark', 'Night', 'Grey'];
  const rgb = text => (text.match(/[\d.]+/g) || []).map(Number).slice(0, 3);
  const luminance = ([r, g, b]) => {
    const f = v => { v /= 255; return v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4; };
    return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b);
  };
  const looks = {};
  for (const name of names) {
    const button = group.getByRole('button', { name: `${name} theme`, exact: true });
    await expect(button).toBeVisible();
    // its name is shown under the sample (#863) and is its aria-label, its sample a drawn "Aa"
    await expect(button).toHaveText(name);
    looks[name] = await button.evaluate(e => {
      const own = getComputedStyle(e);
      const box = e.getBoundingClientRect();
      return { ground: own.backgroundColor, text: own.color, sample: getComputedStyle(e, '::before').content, width: box.width, height: box.height };
    });
    expect(looks[name].sample, `${name} shows a sample of the type`).toBe('"Aa"');
    expect(looks[name].width).toBeGreaterThanOrEqual(48);
    expect(looks[name].height).toBeGreaterThanOrEqual(48);
    const [a, b] = [luminance(rgb(looks[name].ground)), luminance(rgb(looks[name].text))];
    const ratio = (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05);
    expect(ratio, `${name}'s sample is legible on its swatch`).toBeGreaterThanOrEqual(4.5);
  }
  // five palettes: five different grounds
  expect(new Set(names.map(name => looks[name].ground)).size).toBe(5);
  // the chosen one is ringed in its accent, the others are not
  await choose(page, 'Sepia theme');
  const ring = name => group.getByRole('button', { name, exact: true }).evaluate(e => getComputedStyle(e).borderTopWidth);
  await expect(group.getByRole('button', { name: 'Sepia theme', exact: true })).toHaveAttribute('aria-pressed', 'true');
  expect(await ring('Sepia theme')).toBe('3px');
  expect(await ring('Dark theme')).toBe('1px');
  expect(errors).toEqual([]);
});

test('the night theme is warm and dim, the grey one between dark and light, and both are kept', async ({ page }) => {
  await start(page);
  await readBook(page, { title: 'Evening', author: 'Settings Tests', rawChapters: chapters(1, 5) });
  const lum = ([r, g, b]) => 0.2126 * r + 0.7152 * g + 0.0722 * b;
  await openSettings(page);
  await choose(page, 'Dark theme');
  const dark = await colours(page);
  await choose(page, 'Night theme');
  await expect.poll(async () => (await colours(page)).bg.join(',')).not.toBe(dark.bg.join(','));
  const night = await colours(page);
  // a dark ground, not black, and text low in blue and dimmer than the
  // dark theme's
  expect(lum(night.bg)).toBeLessThan(60);
  expect(Math.max(...night.bg)).toBeGreaterThan(17);
  expect(night.fg[0] - night.fg[2]).toBeGreaterThan(30);
  expect(lum(night.fg)).toBeLessThan(lum(dark.fg));
  await choose(page, 'Grey theme');
  await expect.poll(async () => (await colours(page)).bg.join(',')).not.toBe(night.bg.join(','));
  const grey = await colours(page);
  const [r, g, b] = grey.bg;
  expect(r).toBe(g);
  expect(g).toBe(b);
  expect(lum(grey.bg)).toBeGreaterThan(lum(dark.bg));
  expect(lum(grey.bg)).toBeLessThan(100);
  await expect(sheet(page).getByRole('button', { name: 'Grey theme', exact: true })).toHaveAttribute('aria-pressed', 'true');
  // kept after a reload, which comes back to the book
  await page.keyboard.press('Escape');
  await reload(page);
  await expect(bookPage(page)).toBeVisible();
  await expect.poll(async () => (await colours(page)).bg.join(',')).toBe(grey.bg.join(','));
});

test('reset puts the defaults back', async ({ page }) => {
  await start(page);
  await readBook(page, { title: 'Defaults', author: 'Settings Tests', rawChapters: chapters(1, 5) });
  const before = await style(page, 'fontSize');
  await openSettings(page);
  await slider(page, 'Size').fill('30');
  await expect.poll(() => style(page, 'fontSize')).toBe('30px');
  // resetting (at the end of the sheet, under every tab) asks nothing,
  // and can be undone
  await openReadingSettings(page, 'Page');
  const reset = more(page).getByRole('button', { name: 'Reset reading settings', exact: true });
  await reset.click();
  await expect.poll(() => style(page, 'fontSize')).toBe(before);
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect.poll(() => style(page, 'fontSize')).toBe('30px');
  await more(page).getByRole('button', { name: 'Justify text', exact: true }).click();
  await expect.poll(() => style(page, 'textAlign')).toBe('justify');
  await reset.click();
  await expect.poll(() => style(page, 'fontSize')).toBe(before);
  expect(await style(page, 'textAlign')).toBe('start');
  await openReadingSettings(page, 'Look');
  await expect(slider(page, 'Size')).toHaveValue(String(parseInt(before, 10)));
});

// Auto by the clock: night by the local time (local_time.bats, from the
// host's clock and time zone), which the theme follows at the next page
// turn
test.describe('auto at night', () => {
  test.use({ timezoneId: 'Europe/Paris', colorScheme: 'light' });
  test('auto turns to Night at 22:00 local time, at the next page turn, and back by morning', async ({ page }) => {
    // 21:58 in Paris (UTC+2 in June)
    await page.clock.install({ time: new Date('2026-06-01T19:58:00Z') });
    await start(page);
    await readBook(page, { title: 'Late', author: 'Settings Tests', rawChapters: chapters(1, 60) });
    const theme = () => page.evaluate(() => document.getElementById('bats-root').className);
    expect(await theme()).toContain('th-light');
    await page.clock.runFor('03:00');
    await page.keyboard.press('ArrowRight');
    await expect.poll(theme).toContain('th-night');
    // chosen, a theme is kept at night
    await openSettings(page);
    await choose(page, 'Sepia theme');
    await expect.poll(theme).toContain('th-sepia');
    await sheet(page).getByRole('group', { name: 'Theme' }).getByRole('button', { name: 'Auto', exact: true }).click();
    await expect.poll(theme).toContain('th-night');
    await page.keyboard.press('Escape');
    // 07:01
    await page.clock.runFor('09:00:00');
    await page.keyboard.press('ArrowRight');
    await expect.poll(theme).toContain('th-light');
  });
});

// The Android app's plugins played: SystemBars keeps which bars are
// hidden (no bar named is both, as Capacitor's own SystemBars.java
// hides WindowInsetsCompat.Type.systemBars()), and each call. As pwa's
// activity does at the window insets dispatch that follows, each bar's
// visibility is reported to the page (bridge's batsNative.systemBars);
// systemShows plays the system bringing the bars back (a swipe from the
// screen's edge), reported the same way
function barsPlayed() {
  window.calls = [];
  window.hidden = { status: false, navigation: false };
  const report = () => setTimeout(() => {
    if (globalThis.batsNative && globalThis.batsNative.systemBars) globalThis.batsNative.systemBars(!window.hidden.status, !window.hidden.navigation);
  }, 0);
  window.systemShows = () => { window.hidden = { status: false, navigation: false }; report(); };
  const bars = a => (a && a.bar === 'StatusBar') ? ['status'] : (a && a.bar === 'NavigationBar') ? ['navigation'] : ['status', 'navigation'];
  const call = name => a => { window.calls.push(name + (a ? ' ' + JSON.stringify(a) : '')); return Promise.resolve(); };
  window.Capacitor = { isNativePlatform: () => true, Plugins: {
    SystemBars: {
      hide: a => { for (const bar of bars(a)) window.hidden[bar] = true; report(); return call('hide')(a); },
      show: a => { for (const bar of bars(a)) window.hidden[bar] = false; report(); return call('show')(a); },
    },
    ScreenOrientation: { lock: call('lock'), unlock: call('unlock') },
    ScreenBrightness: { setBrightness: call('brightness') },
  } };
}

/** Whether switch shows on: pressed, and its knob at the track's end */
async function switchOn(toggle) {
  return toggle.evaluate(e => {
    const track = e.querySelector('.track').getBoundingClientRect();
    const knob = e.querySelector('.knob').getBoundingClientRect();
    const atEnd = knob.left - track.left > track.right - knob.right;
    return e.getAttribute('aria-pressed') === 'true' && atEnd ? 'on' : e.getAttribute('aria-pressed') === 'false' && !atEnd ? 'off' : 'mixed';
  });
}

// quire#300: full screen in the app hides both system bars, the status
// bar and the navigation bar, and shows them again; its switch shows
// which, by its knob, not only aria-pressed; the rotation lock and the
// brightness each have a row of their own, the brightness named by what
// it does
test('in the Android app, the screen: full screen hides both bars while reading, the rotation locked and the brightness', async ({ page }) => {
  await page.addInitScript(barsPlayed);
  await start(page);
  await readBook(page, { title: 'Screened', author: 'Settings Tests', rawChapters: chapters(3) });
  await openReadingSettings(page, 'Page');
  const full = more(page).getByRole('button', { name: 'Full screen while reading', exact: true });
  const lock = more(page).getByRole('button', { name: 'Lock rotation', exact: true });
  const brightness = more(page).getByRole('slider', { name: 'Brightness while reading', exact: true });
  const device = more(page).getByRole('button', { name: 'Same as device', exact: true });
  await expect(more(page).getByText('Brightness while reading', { exact: true })).toBeVisible();
  await expect(device).toHaveAccessibleDescription('Uses the brightness the device is set to');
  expect(await switchOn(device)).toBe('on');
  await expect(full).toHaveAccessibleDescription('Hides the status and navigation bars while you read; the menus and the library show them');
  expect(await switchOn(full)).toBe('off');
  // turned on in the in-book menu: the switch is on, the bars stay (quire#348)
  await full.click();
  await expect.poll(() => switchOn(full)).toBe('on');
  await quiet(page);
  expect(await page.evaluate(() => window.hidden)).toEqual({ status: false, navigation: false });
  // the menu put away, the reader's own bars gone: the page is immersive and the system's bars go
  await page.keyboard.press('Escape');
  await page.keyboard.press('t');
  await expect.poll(() => page.evaluate(() => window.hidden)).toEqual({ status: true, navigation: true });
  // the in-book menu back: they are there again
  await page.keyboard.press('t');
  await expect.poll(() => page.evaluate(() => window.hidden)).toEqual({ status: false, navigation: false });
  // turned off: immersive reading no longer hides them
  await openReadingSettings(page, 'Page');
  await full.click();
  await expect.poll(() => switchOn(full)).toBe('off');
  await page.keyboard.press('Escape');
  await page.keyboard.press('t');
  await quiet(page);
  expect(await page.evaluate(() => window.hidden)).toEqual({ status: false, navigation: false });
  await openReadingSettings(page, 'Page');
  // the lock is offered, and works: shown and enabled (quire#355)
  await expect(lock).toBeVisible();
  await expect(lock).toBeEnabled();
  await lock.click();
  await expect.poll(() => switchOn(lock)).toBe('on');
  await brightness.fill('25');
  await expect.poll(() => page.evaluate(() => window.calls.map(c => c.split(' ')[0]).filter(c => c === 'lock' || c === 'brightness'))).toEqual(['lock', 'brightness']);
  // the slider is the brightness as it moves (#392): each step reaches the
  // screen at once, and its own brightness is then chosen
  await brightness.fill('90');
  await expect.poll(() => page.evaluate(() => window.calls.slice(-2))).toEqual(['brightness {"brightness":0.25}', 'brightness {"brightness":0.9}']);
  expect(await switchOn(device)).toBe('off');
  // Same as device gives the screen back to the system, and again the level the slider shows
  await device.click();
  await expect.poll(() => switchOn(device)).toBe('on');
  await expect.poll(() => page.evaluate(() => window.calls.at(-1))).toBe('brightness {"brightness":-1}');
  await expect(brightness).toHaveValue('90');
  await device.click();
  await expect.poll(() => switchOn(device)).toBe('off');
  await expect.poll(() => page.evaluate(() => window.calls.at(-1))).toBe('brightness {"brightness":0.9}');
});

// quire#300: Android shows the hidden bars again at a swipe from the
// edge (immersive mode's way out) and full screen stays on: the next
// page turned hides them again. quire#348: full screen is the setting,
// kept, and only the immersive reading screen hides the bars: the app
// opened again is in the library with them shown, and hides them when a
// book is read with the reader's own bars away
test('in the Android app, full screen holds: bars the system brought back are hidden at the next page, and a reopened app starts in the library with them shown', async ({ page }) => {
  await page.addInitScript(barsPlayed);
  await start(page);
  await readBook(page, { title: 'Held', author: 'Settings Tests', rawChapters: chapters(3, 60) });
  await openReadingSettings(page, 'Page');
  const full = more(page).getByRole('button', { name: 'Full screen while reading', exact: true });
  await full.click();
  await page.keyboard.press('Escape');
  await page.keyboard.press('t');
  await expect.poll(() => page.evaluate(() => window.hidden)).toEqual({ status: true, navigation: true });
  // the system brings the bars back (a swipe from the edge)
  await page.evaluate(() => { window.hidden = { status: false, navigation: false }; });
  await page.keyboard.press('ArrowRight');
  await expect.poll(() => page.evaluate(() => window.hidden)).toEqual({ status: true, navigation: true });
  await page.keyboard.press('t');
  await openReadingSettings(page, 'Page');
  expect(await switchOn(full)).toBe('on');
  await page.keyboard.press('Escape');
  // reopened: in the library, where the system's bars are shown, and the
  // setting kept
  await page.addInitScript(() => { const kept = sessionStorage.getItem('bars'); if (kept) window.hidden = JSON.parse(kept); });
  await page.evaluate(() => sessionStorage.setItem('bars', JSON.stringify({ status: true, navigation: true })));
  await reload(page);
  await expect.poll(() => page.evaluate(() => window.hidden)).toEqual({ status: false, navigation: false });
  await openReadingSettings(page, 'Page');
  expect(await switchOn(full)).toBe('on');
  // read again with its own bars away, they go; turned off, they stay
  await page.keyboard.press('Escape');
  await page.keyboard.press('t');
  await expect.poll(() => page.evaluate(() => window.hidden)).toEqual({ status: true, navigation: true });
  await page.keyboard.press('t');
  await openReadingSettings(page, 'Page');
  await full.click();
  await expect.poll(() => switchOn(full)).toBe('off');
  await page.keyboard.press('Escape');
  await page.keyboard.press('t');
  await expect.poll(() => page.evaluate(() => window.hidden)).toEqual({ status: false, navigation: false });
});

// quire#313: a browser enters full screen only at a click (the
// Fullscreen API needs the user's activation), so it keeps none: the
// page opened again is out of full screen, its switch off, and what the
// app keeps is as it was
test('in a browser, full screen is not kept: the page opened again starts out of it, the switch off', async ({ page }, testInfo) => {
  test.skip(onAndroid(testInfo), "the Fullscreen API of a browser: the Android app keeps its full screen (the test before this one)");
  await start(page);
  await readBook(page, { title: 'Unkept', author: 'Settings Tests', rawChapters: chapters(1) });
  // the settings' record ("S2"), as its bytes
  const record = () => page.evaluate(() => new Promise((resolve, reject) => {
    const opened = indexedDB.open('bats');
    opened.onerror = () => reject(opened.error);
    opened.onsuccess = () => {
      const db = opened.result;
      const tx = db.transaction('kv', 'readonly');
      let found = null;
      tx.objectStore('kv').openCursor().onsuccess = event => {
        const cursor = event.target.result;
        if (!cursor) return;
        const value = cursor.value;
        const bytes = ArrayBuffer.isView(value) ? new Uint8Array(value.buffer, value.byteOffset, value.byteLength)
          : value instanceof ArrayBuffer ? new Uint8Array(value) : null;
        if (bytes && bytes.length > 20 && bytes[0] === 83 && bytes[1] === 50) found = [...bytes];
        cursor.continue();
      };
      tx.oncomplete = () => { db.close(); resolve(found); };
      tx.onerror = () => { db.close(); reject(tx.error); };
    };
  }));
  await openReadingSettings(page, 'Page');
  const full = more(page).getByRole('button', { name: 'Full screen while reading', exact: true });
  const before = await record();
  await full.click();
  await expect.poll(() => page.evaluate(() => !!document.fullscreenElement)).toBe(true);
  await expect(full).toHaveAttribute('aria-pressed', 'true');
  // every write the app started has reached the store, and the record is as it was
  await quiet(page);
  await writesDone(page);
  expect(await record()).toEqual(before);
  await reload(page);
  await openReadingSettings(page, 'Page');
  await expect(full).toHaveAttribute('aria-pressed', 'false');
  expect(await page.evaluate(() => !!document.fullscreenElement)).toBe(false);
});

// quire#314, quire#348: bars the system brought back by a swipe from the
// screen's edge stay while the page does (the swipe is the reader's own
// way out of immersive mode), and the next page shown hides them again;
// the Full screen switch says the setting, not what the bars show
test('in the Android app, bars the system brought back stay until the next page, and the switch says the setting', async ({ page }) => {
  await page.addInitScript(barsPlayed);
  await start(page);
  await readBook(page, { title: 'Swiped', author: 'Settings Tests', rawChapters: chapters(3, 60) });
  await openReadingSettings(page, 'Page');
  const full = more(page).getByRole('button', { name: 'Full screen while reading', exact: true });
  await full.click();
  await expect.poll(() => switchOn(full)).toBe('on');
  await page.keyboard.press('Escape');
  await page.keyboard.press('t');
  await expect.poll(() => page.evaluate(() => window.hidden)).toEqual({ status: true, navigation: true });
  await page.evaluate(() => window.systemShows());
  await quiet(page);
  expect(await page.evaluate(() => window.hidden)).toEqual({ status: false, navigation: false });
  await page.keyboard.press('ArrowRight');
  await expect.poll(() => page.evaluate(() => window.hidden)).toEqual({ status: true, navigation: true });
  await page.keyboard.press('t');
  await openReadingSettings(page, 'Page');
  expect(await switchOn(full)).toBe('on');
  await page.evaluate(() => window.systemShows());
  await quiet(page);
  expect(await switchOn(full)).toBe('on');
});

// quire#355: the app asks the Capacitor plugin (never the web API), with
// the screen's orientation; a plugin that refuses is a case of its own,
// the error it gave kept in the details, and the switch does not stay on
// the screen springing back: it goes, and the banner says what to do
test('a rotation lock the plugin refuses takes Lock rotation away and keeps its error', async ({ page, context }) => {
  await context.grantPermissions(['clipboard-read', 'clipboard-write']);
  await page.addInitScript(() => {
    window.calls = [];
    window.Capacitor = { isNativePlatform: () => true, Plugins: {
      SystemBars: { hide: () => Promise.resolve(), show: () => Promise.resolve() },
      ScreenOrientation: { lock: a => { window.calls.push('lock ' + JSON.stringify(a)); const e = new Error('Plugin refused: orientation not allowed'); e.code = 'UNIMPLEMENTED'; return Promise.reject(e); }, unlock: () => Promise.resolve() },
      ScreenBrightness: { setBrightness: () => Promise.resolve() },
    } };
  });
  await start(page);
  await readBook(page, { title: 'Refused', author: 'Settings Tests', rawChapters: chapters(1) });
  await openReadingSettings(page, 'Page');
  const lock = more(page).getByRole('button', { name: 'Lock rotation', exact: true });
  await expect(lock).toBeVisible();
  await lock.click();
  await expect.poll(() => page.evaluate(() => window.calls.length)).toBe(1);
  expect(await page.evaluate(() => window.calls[0])).toMatch(/^lock \{"orientation":"(portrait|landscape)-primary"\}$/);
  await expect(lock).toBeHidden();
  const banner = page.getByRole('alert');
  await expect(banner).toContainText('Lock rotation is no longer offered');
  await expect(banner).toContainText('post them in a report');
  // the reading settings sheet is a modal layer, which the banner is under
  // (#556): it is back, still up, when the sheet closes
  await page.keyboard.press('Escape');
  await expect(page.locator('#panel-scrim')).toBeHidden();
  await expect(banner).toBeVisible();
  await page.evaluate(() => navigator.clipboard.writeText(''));
  await banner.getByRole('button', { name: 'Copy details' }).click();
  await expect.poll(() => page.evaluate(() => navigator.clipboard.readText())).toContain('Plugin refused: orientation not allowed');
  expect(await page.evaluate(() => navigator.clipboard.readText())).toContain('LockRefused');
});

// quire#355: inside the app the plugin is used, not the web API: a web
// lock that rejects (Chromium's WebView has none) changes nothing
test('in the Android app a rejecting web lock does not stop the plugin locking the rotation', async ({ page }) => {
  await page.addInitScript(() => {
    window.calls = [];
    window.Capacitor = { isNativePlatform: () => true, Plugins: {
      SystemBars: { hide: () => Promise.resolve(), show: () => Promise.resolve() },
      ScreenOrientation: { lock: a => { window.calls.push('lock ' + JSON.stringify(a)); return Promise.resolve(); }, unlock: () => Promise.resolve() },
      ScreenBrightness: { setBrightness: () => Promise.resolve() },
    } };
    try { screen.orientation.lock = () => { window.calls.push('web lock'); return Promise.reject(new DOMException('no', 'NotSupportedError')); }; } catch (e) { /* kept as it is */ }
  });
  await start(page);
  await readBook(page, { title: 'Plugin', author: 'Settings Tests', rawChapters: chapters(1) });
  await openReadingSettings(page, 'Page');
  const lock = more(page).getByRole('button', { name: 'Lock rotation', exact: true });
  await expect(lock).toBeVisible();
  await lock.click();
  await expect.poll(() => switchOn(lock)).toBe('on');
  const calls = await page.evaluate(() => window.calls);
  expect(calls.filter(c => c.startsWith('lock '))).toHaveLength(1);
  expect(calls).not.toContain('web lock');
  await expect(page.getByRole('alert')).toBeHidden();
});

test('in a browser tab, the screen offers only what it can: no rotation lock or brightness', async ({ page }, testInfo) => {
  test.skip(onAndroid(testInfo), "a browser tab's screen: the Android app has the rotation lock and the brightness (the test before this one)");
  await start(page);
  await readBook(page, { title: 'Tabbed', author: 'Settings Tests', rawChapters: chapters(1) });
  await openReadingSettings(page, 'Page');
  await expect(more(page).getByRole('button', { name: 'Lock rotation', exact: true })).toBeHidden();
  await expect(more(page).getByRole('slider', { name: 'Brightness while reading' })).toBeHidden();
  await expect(more(page).getByRole('button', { name: 'Same as device', exact: true })).toBeHidden();
});

// The night's edges, exactly, in another zone: New York in June is
// UTC-4, so 21:59 there is 01:59 UTC
test.describe('auto at night, to the minute', () => {
  test.use({ timezoneId: 'America/New_York', colorScheme: 'light' });
  test('night starts at 22:00 and ends at 07:00 local time', async ({ page }) => {
    await page.clock.install({ time: new Date('2026-06-02T01:59:00Z') });
    await start(page);
    await readBook(page, { title: 'Edges', author: 'Settings Tests', rawChapters: chapters(1, 80) });
    const theme = () => page.evaluate(() => document.getElementById('bats-root').className);
    const turn = () => page.keyboard.press('ArrowRight');
    expect(await theme()).toContain('th-light');
    // 21:59:30: still the day
    await page.clock.runFor('00:30');
    await turn();
    await quiet(page);
    expect(await theme()).toContain('th-light');
    // 22:00
    await page.clock.runFor('00:30');
    await turn();
    await expect.poll(theme).toContain('th-night');
    // 06:59
    await page.clock.runFor('08:59:00');
    await turn();
    await quiet(page);
    expect(await theme()).toContain('th-night');
    // 07:00
    await page.clock.runFor('01:00');
    await turn();
    await expect.poll(theme).toContain('th-light');
  });
});

test('in a browser, Full screen goes into full screen and out of it, its button pressed as it is', async ({ page }, testInfo) => {
  test.skip(onAndroid(testInfo), "the Fullscreen API of a browser: the Android app's full screen hides the system bars (the app's screen tests, before these)");
  await start(page);
  await readBook(page, { title: 'Fullscreened', author: 'Settings Tests', rawChapters: chapters(1) });
  await openReadingSettings(page, 'Page');
  const full = more(page).getByRole('button', { name: 'Full screen while reading', exact: true });
  await expect(full).toHaveAttribute('aria-pressed', 'false');
  await full.click();
  await expect.poll(() => page.evaluate(() => !!document.fullscreenElement)).toBe(true);
  await expect(full).toHaveAttribute('aria-pressed', 'true');
  await full.click();
  await expect.poll(() => page.evaluate(() => !!document.fullscreenElement)).toBe(false);
  await expect(full).toHaveAttribute('aria-pressed', 'false');
});

// The Android app's plugins, each call kept; and a speech engine with
// voices (none says anything here)
async function deviceStubs(page) {
  await page.addInitScript(() => {
    window.calls = [];
    const call = name => a => { window.calls.push(name + (a ? ' ' + JSON.stringify(a) : '')); return Promise.resolve(); };
    window.Capacitor = { isNativePlatform: () => true, Plugins: {
      SystemBars: { hide: call('hide'), show: call('show') },
      ScreenOrientation: { lock: call('lock'), unlock: call('unlock') },
      ScreenBrightness: { setBrightness: call('brightness') },
    } };
    window.SpeechSynthesisUtterance = class { constructor(text) { this.text = text; } };
    const voices = [
      { name: 'Reader', lang: 'en-US', voiceURI: 'reader-en', default: true },
      { name: 'Narrator', lang: 'en-GB', voiceURI: 'narrator-en', default: false },
    ];
    Object.defineProperty(window, 'speechSynthesis', { value: {
      getVoices: () => voices, speak() {}, cancel() {}, pause() {}, resume() {}, addEventListener() {},
    } });
  });
}

test('reset puts reading aloud\'s speed and voice, the brightness and the rotation lock back too, and Undo returns them', async ({ page }) => {
  await deviceStubs(page);
  await start(page);
  await readBook(page, { title: 'Device Reset', author: 'Settings Tests', rawChapters: chapters(1, 5) });
  await openReadingSettings(page, 'Read aloud');
  const speed = more(page).getByRole('combobox', { name: 'Reading speed' });
  const voice = more(page).getByRole('combobox', { name: 'Voice' });
  const brightness = more(page).getByRole('slider', { name: 'Brightness while reading' });
  const device = more(page).getByRole('button', { name: 'Same as device', exact: true });
  const lock = more(page).getByRole('button', { name: 'Lock rotation', exact: true });
  await speed.selectOption('1.5');
  await voice.selectOption({ label: 'Narrator' });
  await openReadingSettings(page, 'Page');
  await brightness.fill('25');
  await lock.click();
  await expect(lock).toHaveAttribute('aria-pressed', 'true');
  await more(page).getByRole('button', { name: 'Reset reading settings', exact: true }).click();
  await expect(device).toHaveAttribute('aria-pressed', 'true');
  await expect(brightness).toHaveValue('50');
  await expect(lock).toHaveAttribute('aria-pressed', 'false');
  await openReadingSettings(page, 'Read aloud');
  await expect(speed).toHaveValue('1');
  await expect(voice.locator('option:checked')).toHaveText('Automatic');
  await expect.poll(() => page.evaluate(() => window.calls.slice(-2))).toEqual(['brightness {"brightness":-1}', 'unlock']);
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(speed).toHaveValue('1.5');
  await expect(voice.locator('option:checked')).toHaveText('Narrator');
  await openReadingSettings(page, 'Page');
  await expect(brightness).toHaveValue('25');
  await expect(device).toHaveAttribute('aria-pressed', 'false');
  await expect(lock).toHaveAttribute('aria-pressed', 'true');
  await expect.poll(() => page.evaluate(() => window.calls.slice(-2).map(c => c.split(' ')[0]))).toEqual(['brightness', 'lock']);
  expect(await page.evaluate(() => window.calls.slice(-2)[0])).toBe('brightness {"brightness":0.25}');
});

// Auto by the clock, without a page turned: night is checked each
// minute while a book is open
test.describe('auto at night, while the page stays', () => {
  test.use({ timezoneId: 'Europe/Paris', colorScheme: 'light' });
  test('auto turns to Night at 22:00 and back at 07:00 with no page turned', async ({ page }) => {
    // 21:58 in Paris (UTC+2 in June)
    await page.clock.install({ time: new Date('2026-06-01T19:58:00Z') });
    await start(page);
    await readBook(page, { title: 'Still', author: 'Settings Tests', rawChapters: chapters(1, 5) });
    const theme = () => page.evaluate(() => document.getElementById('bats-root').className);
    expect(await theme()).toContain('th-light');
    await page.clock.runFor('03:00');
    await expect.poll(theme).toContain('th-night');
    // 07:01
    await page.clock.runFor('09:00:00');
    await expect.poll(theme).toContain('th-light');
  });
});

test('each slider says its unit, and the read aloud tab names its two selects (#389)', async ({ page }) => {
  await start(page);
  await readBook(page, { title: 'Units', author: 'L', rawChapters: chapters(1) });
  await openReadingSettings(page, 'Look');
  const sheet = readingSettings(page);
  await expect(sheet.locator('#size-value')).toHaveText(/\d+\u00a0px/);
  await expect(sheet.locator('#line-height-value')).toHaveText(/\d\.\d\u00d7/);
  for (const id of ['paragraph', 'letter', 'word']) await expect(sheet.locator(`#${id}-value`)).toHaveText(/^\d\.\d+\u00a0em$/);
  await expect(sheet.locator('#margins-value')).toHaveText(/\d of 5/);
  // a label for each of the read aloud tab's selects, the words of its name
  await openReadingSettings(page, 'Read aloud');
  for (const name of ['Reading speed', 'Voice']) {
    const select = sheet.getByRole('combobox', { name });
    if (await select.count() === 0) continue;
    await expect(sheet.locator('.slabel', { hasText: name })).toHaveCount(1);
  }
});
