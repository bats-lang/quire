// The place is a content node, not a page (#412): whatever changes how
// the chapter is laid out (the theme, the font, the margins, the columns,
// the spacings, the window) leaves the paragraph the reader was at on
// the page shown, in every reading mode, several changes in a row end on
// the same paragraph, and an app killed after each opens at it.

import { test, expect, onAndroid } from './fixtures.js';
import {
  start, clickControl, dialog, epubFile, importFiles, openBook, pageShown, card, placeChanged, toLibrary, bookPage, place, chapters, openReadingSettings, readingSettings, fixedLayoutBook, readFixed, fixedPlace, japaneseChapters,
  clockNow, pauseClock, selectText, selectionButton, showChrome, rawMouse, jumpBack,
} from './helpers.js';
import { launch, relaunch, rested, settled, chapterShown, nextChapter } from './relaunch.js';
import { styledLong } from './book-css-books.js';
import { legacyLibrary, store, put, forgetRecords, syncEnded, reloadSettled } from './legacy-library.js';
import { markerFont } from './font-books.js';
import { bookmarkPage } from './replace-steps.js';
import { holdStored, holdTexts, markedSheet, timersDrained } from './quiet.js';

test.describe.configure({ mode: 'parallel' }); // parallel-tests: each test takes a worker's turn, not each file (quire#1468)

const paged = { title: 'Stable', author: 'Stability', rawChapters: chapters(1, 90) };
const vertical = { title: '縦書き', author: 'Stability', language: 'ja', rtl: true, rawChapters: japaneseChapters(1, 60) };

/** The first words of the first paragraph that begins on the page
    shown (its first line inside it), whichever way its pages go: the one
    the place is kept by */
async function middleParagraph(page) {
  return bookPage(page).evaluate(doc => {
    const c = doc.getBoundingClientRect();
    for (const e of doc.querySelectorAll('p')) {
      const r = e.getClientRects()[0];
      if (r && r.left >= c.left - 2 && r.right <= c.right + 2 && r.top >= c.top - 2 && r.bottom <= c.bottom + 2) return e.textContent.slice(0, 14);
    }
    return null;
  });
}

/** Whether a paragraph beginning with text has a line on the page shown */
function onScreen(page, text) {
  return bookPage(page).evaluate((doc, text) => {
    const c = doc.getBoundingClientRect();
    return [...doc.querySelectorAll('p')].some(e => e.textContent.startsWith(text) &&
      [...e.getClientRects()].some(r => r.right > c.left && r.left < c.right && r.bottom > c.top && r.top < c.bottom));
  }, text);
}

/** Opens the reading settings on a tab, runs change, closes the sheet */
async function change(page, tab, how) {
  await openReadingSettings(page, tab);
  await how(readingSettings(page));
  await page.keyboard.press('Escape');
}

const group = (sheet, name, button) => sheet.getByRole('group', { name }).getByRole('button', { name: button, exact: true }).click();
const row = (sheet, label, button) => sheet.locator('.srow', { hasText: label }).getByRole('button', { name: button, exact: true }).click();
const slider = (sheet, name, value) => sheet.getByRole('slider', { name }).fill(String(value));

const changes = {
  theme: sheet => group(sheet, 'Theme', 'Dark theme'),
  font: sheet => row(sheet, 'Font', 'Inter'),
  size: sheet => slider(sheet, 'Size', 26),
  lines: sheet => slider(sheet, 'Line spacing', 22),
  paragraphs: sheet => slider(sheet, 'Paragraph spacing', 20),
  margins: sheet => slider(sheet, 'Margins', 4),
  columns: sheet => group(sheet, 'Pages on screen', 'Two'),
};
const tabOf = { theme: 'Look', font: 'Look', size: 'Look', lines: 'Look', paragraphs: 'Look', margins: 'Page', columns: 'Page' };

async function readFar(page, opts) {
  await importFiles(page, [epubFile(opts)], 1);
  await openBook(page, opts.title);
  // right to left (the vertical book) turns forward to the left
  const forward = opts.rtl ? 'ArrowLeft' : 'ArrowRight';
  for (let k = 0; k < 7; k++) {
    const before = await place(page);
    await page.keyboard.press(forward);
    await expect.poll(async () => JSON.stringify(await place(page))).not.toBe(JSON.stringify(before));
  }
}

for (const [name, apply] of Object.entries(changes)) {
  test(`changing the ${name} keeps the paragraph on the page shown`, async ({ page }) => {
    await page.goto('/');
    await readFar(page, paged);
    const top = await middleParagraph(page);
    expect(top).toBeTruthy();
    await change(page, tabOf[name], apply);
    await expect.poll(() => onScreen(page, top)).toBe(true);
  });
}

/** Swaps the window to size, and waits for the app to lay the chapter out
    for it. The app lays it out again 200 ms after the last resize (a
    debounce: `_relayout_settled`), keeping the place it had, so a step
    taken in those 200 ms is laid over a moment later (a scroll at once
    after a swap was put back, and the paragraph the swap was to keep
    was not the one the reader had moved to), and a check made then
    passes before the layout it is meant to check was made. The fake
    clock (installed before the page opens) runs that debounce now, once
    the page has had the resize */
async function swapWindow(page, size) {
  await resizeWindow(page, size);
  await page.clock.runFor(250);
}

/** Changes the window to size and waits for the page to have the resize
    and the browser's own scroll that it makes (its scroll anchoring keeps
    the screen's first line in its node, keyword: reader-moved,
    quire#1347): that scroll comes with the next frame, not with the fake
    clock, and its rest (150 ms) is to be set before the clock runs the
    relayout's wait (200 ms). A window whose page did not move (its lines
    kept their length) has no such scroll */
async function resizeWindow(page, size) {
  // listening before the window changes, so neither event is missed
  await page.evaluate(() => {
    const doc = document.getElementById('page');
    window.resized = new Promise(done => window.addEventListener('resize', () => done(), { once: true }));
    window.swapFrom = [doc.scrollTop, doc.scrollLeft];
    window.swapScrolled = new Promise(done => doc.addEventListener('scroll', () => done(), { once: true }));
  });
  await page.setViewportSize(size);
  await page.evaluate(() => window.resized);
  await page.evaluate(() => {
    const doc = document.getElementById('page');
    const moved = doc.scrollTop !== window.swapFrom[0] || doc.scrollLeft !== window.swapFrom[1];
    return moved ? window.swapScrolled : null;
  });
}

/** Listens for the page's next scroll event, before the scroll is made */
async function scrollListening(page) {
  await bookPage(page).evaluate(doc => { window.scrolled = new Promise(done => doc.addEventListener('scroll', () => done(), { once: true })); });
}

/** Waits for the scroll made since `scrollListening` to reach the page's
    listener (the browser sends the event with the next frame, not with the
    clock; the app's listener sets its 150 ms rest timer in it), then lets
    the app rest on the fake clock: the place follows a scroll once the
    page rests a moment */
async function scrollRested(page) {
  await page.evaluate(() => window.scrolled);
  await rested(page);
}

// The pause of the page's clock does not depend on how long the step before it takes (#1491): on a loaded machine more
// than a second passed between the clock's read and the pause, and a pause at the read plus a second was in the past. The
// clock is moved past that point between the two, by the test, not by waiting
test('the page\'s clock is paused however far it runs between its read and the pause (#1491)', async ({ page }) => {
  await page.clock.install();
  await page.goto('/');
  await pauseClock(page, () => page.clock.fastForward(5000));
  const paused = await clockNow(page);
  await page.clock.runFor(250);
  expect(await clockNow(page)).toBe(paused + 250);
});

// the same with a book whose own sheet styles every paragraph (quire#1131, keyword: book css):
// its container, rules and sizes change nothing about where the reader is
test('a styled book keeps its paragraph on the page shown through every setting change', async ({ page }) => {
  await page.goto('/');
  await readFar(page, { ...styledLong('Stable Styled', 1, 90), title: 'Stable Styled' });
  for (const [name, apply] of Object.entries(changes)) {
    const top = await middleParagraph(page);
    expect(top, `before the ${name}`).toBeTruthy();
    await change(page, tabOf[name], apply);
    await expect.poll(() => onScreen(page, top), `after the ${name}`).toBe(true);
  }
});

test('several changes in a row, a rotation among them, end on the same paragraph', async ({ page }) => {
  await page.goto('/');
  await readFar(page, paged);
  const top = await middleParagraph(page);
  const size = page.viewportSize();
  await change(page, 'Look', changes.size);
  await expect.poll(() => onScreen(page, top)).toBe(true);
  await page.setViewportSize({ width: size.height, height: size.width });
  await expect.poll(() => onScreen(page, top)).toBe(true);
  await change(page, 'Look', changes.theme);
  await expect.poll(() => onScreen(page, top)).toBe(true);
  await change(page, 'Look', sheet => slider(sheet, 'Size', 16));
  await page.setViewportSize(size);
  await expect.poll(() => onScreen(page, top)).toBe(true);
});

test('a window swap keeps the paragraph when scrolled, in two columns, and vertically', async ({ page }) => {
  await page.clock.install();
  await page.goto('/');
  const size = page.viewportSize();
  // two columns
  await readFar(page, paged);
  await change(page, 'Page', changes.columns);
  let top = await middleParagraph(page);
  await swapWindow(page, { width: size.height, height: size.width });
  await expect.poll(() => onScreen(page, top)).toBe(true);
  await swapWindow(page, size);
  await expect.poll(() => onScreen(page, top)).toBe(true);
  // scrolled
  await change(page, 'Page', sheet => group(sheet, 'Layout', 'Scroll'));
  await scrollListening(page);
  await bookPage(page).evaluate(doc => { doc.scrollTop = doc.scrollHeight / 3; });
  // the place follows a scroll once the page rests a moment
  await scrollRested(page);
  top = await middleParagraph(page);
  await swapWindow(page, { width: size.height, height: size.width });
  await expect.poll(() => onScreen(page, top)).toBe(true);
  await swapWindow(page, size);
  await expect.poll(() => onScreen(page, top)).toBe(true);
});

/** The first words of the first paragraph whose first line begins at or
    below the top of the page shown, scrolled: the paragraph a reader sees
    first from the top */
async function topParagraph(page) {
  return bookPage(page).evaluate(doc => {
    const c = doc.getBoundingClientRect();
    for (const e of doc.querySelectorAll('p')) {
      const r = e.getClientRects()[0];
      if (r && r.top >= c.top - 2 && r.top < c.bottom) return e.textContent.slice(0, 14);
    }
    return null;
  });
}

// scrolled, the place is the paragraph at the top of what the reader sees,
// not the first paragraph of the screenful they scrolled part of (#485)
test('scrolled, a hand scroll within one screenful is the place a window swap keeps', async ({ page }) => {
  await page.clock.install();
  await page.goto('/');
  const size = page.viewportSize();
  await importFiles(page, [epubFile(paged)], 1);
  await openBook(page, paged.title);
  await change(page, 'Page', sheet => group(sheet, 'Layout', 'Scroll'));
  // one whole screenful down, so the screenful's first paragraph is known
  await scrollListening(page);
  await bookPage(page).evaluate(doc => { doc.scrollTop = doc.clientHeight; });
  await scrollRested(page);
  const first = await topParagraph(page);
  // the layout's own records (counts, fonts) have ended, so only the hand scroll can record the place (#664)
  await settled(page);
  // a hand scroll of less than half a screen, so the screenful is the same,
  // far enough that another paragraph is at the top
  await scrollListening(page);
  const moved = await bookPage(page).evaluate(doc => {
    const start = doc.scrollTop;
    const firstTop = () => { const c = doc.getBoundingClientRect(); for (const e of doc.querySelectorAll('p')) { const r = e.getClientRects()[0]; if (r && r.top >= c.top - 2 && r.top < c.bottom) return e; } return null; };
    const was = firstTop();
    while (doc.scrollTop - start < doc.clientHeight * 0.45 && firstTop() === was) doc.scrollTop += 10;
    return doc.scrollTop - start;
  });
  expect(moved).toBeGreaterThan(0);
  await scrollRested(page);
  const top = await topParagraph(page);
  expect(top).toBeTruthy();
  // the scroll moved the paragraph at the top, or the test would prove nothing
  expect(top).not.toBe(first);
  await swapWindow(page, { width: size.height, height: size.width });
  await expect.poll(() => topParagraph(page)).toBe(top);
  await swapWindow(page, size);
  await expect.poll(() => topParagraph(page)).toBe(top);
});

// the font faces and the window-size rules are in one style element (keyword: fonts-with-media, quire#1328), as the main
// sheet held them: the arrangement of main, which the cover of _fonts_arrived rests on, quire#1363 has the mechanism
// still to find. The style elements are added as the app is built, so the count is polled
test('the font faces and the window-size rules are in one style element', async ({ page }) => {
  await start(page);
  await expect.poll(() => page.evaluate(() => [...document.querySelectorAll('style')]
    .filter(style => style.textContent.includes('@font-face') && /@media[^{]*width/.test(style.textContent)).length)).toBe(1);
});

/** Counts the fonts' loadingdone events (installed before the page opens) in `window.fontsDone` */
function countFonts() {
  window.fontsDone = 0;
  document.fonts.addEventListener('loadingdone', () => { window.fontsDone += 1; });
}

// the system's motion setting changed sends no fonts' loadingdone (keyword: fonts-with-media): a query of it in a style
// element that holds a layer or a font face has Chrome make the page's font faces again, and the app lays the open
// chapter out again for the event and counts its pages anew (quire#1481's e2e (perf)). The first fonts' event has come
// and the style and two frames have run before the count is read, and again after the change before it is read again
test('the system\'s motion setting changed sends no fonts\' loadingdone', async ({ page }) => {
  await page.addInitScript(countFonts);
  await start(page);
  await expect.poll(() => page.evaluate(() => window.fontsDone)).toBeGreaterThan(0);
  const settle = () => page.evaluate(async () => {
    void document.body.offsetHeight;
    await document.fonts.ready;
    await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(resolve, 0))));
    return window.fontsDone;
  });
  const before = await settle();
  await page.emulateMedia({ reducedMotion: 'reduce' });
  expect(await settle()).toBe(before);
  await page.emulateMedia({ reducedMotion: 'no-preference' });
  expect(await settle()).toBe(before);
});

/** Holds the page's fonts' loadingdone events from the listeners the app adds (installed before the page opens, so the
    bridge's listener is one of them) while `window.fontsHeld` is true; `window.fontsLet()` ends the hold and sends what
    was held. A window that changes size can make the browser send one (its style is worked out again), and the app
    lays the chapter out at once for it, whatever the place then is */
function holdFonts() {
  const held = [];
  window.fontsHeld = false;
  window.fontsLet = () => { window.fontsHeld = false; for (const send of held.splice(0)) send(); };
  const add = FontFaceSet.prototype.addEventListener;
  FontFaceSet.prototype.addEventListener = function (type, listener, options) {
    if (type !== 'loadingdone') return add.call(this, type, listener, options);
    return add.call(this, type, event => { if (window.fontsHeld) held.push(() => listener.call(this, event)); else listener.call(this, event); }, options);
  };
}

// scrolled, the scroll the browser makes itself as the window changes size is no move of the reader's (keyword:
// reader-moved, quire#1347): its scroll anchoring keeps the first line of the screen where it was in the node that line
// is in, so with the top of the screen deep in a paragraph that the new width makes shorter (a portrait window turned
// to landscape; where the paragraphs keep their height the test proves nothing and passes), the screen's top lands in
// the paragraph the place is kept by. Taken as a move, the place would be the first node that starts below it, a
// paragraph on. The fonts' event a resize can bring lays the chapter out at once, before the scroll rests, and hides
// it; it is held until the relayout has run, so the scroll rests (150 ms) before the relayout's wait (200 ms) is over,
// in that order on the fake clock
test('scrolled, the scroll a window swap makes itself is not the reader\'s move', async ({ page }) => {
  await page.addInitScript(holdFonts);
  await page.clock.install();
  await page.goto('/');
  const size = page.viewportSize();
  await importFiles(page, [epubFile(paged)], 1);
  await openBook(page, paged.title);
  await change(page, 'Page', sheet => group(sheet, 'Layout', 'Scroll'));
  // a third of the way down, the top of the screen 8 px above the end of a paragraph: the next one is the place
  await scrollListening(page);
  await bookPage(page).evaluate(doc => {
    const c = doc.getBoundingClientRect();
    doc.scrollTop = doc.scrollHeight / 3;
    const ps = [...doc.querySelectorAll('p')];
    const at = ps.findIndex(e => e.getBoundingClientRect().top >= c.top);
    const before = ps[at - 1].getBoundingClientRect();
    doc.scrollTop += before.bottom - 8 - c.top;
  });
  await scrollRested(page);
  // the layout's own re-counts (_settle) have ended, so only the swap's relayout lays the chapter out again
  await settled(page);
  const top = await topParagraph(page);
  expect(top).toBeTruthy();
  // from here only runFor moves the app's timers: the scroll's rest (150 ms) comes before the relayout's wait (200 ms)
  await pauseClock(page);
  await page.evaluate(() => { window.fontsHeld = true; });
  await swapWindow(page, { width: size.height, height: size.width });
  await page.evaluate(() => window.fontsLet());
  await rested(page);
  await expect.poll(() => topParagraph(page)).toBe(top);
});

// scrolled, a hand scroll whose rest (150 ms) is still to come when the window swaps is the reader's move, though the
// browser's scroll at the swap has moved the page too (keyword: reader-moved, quire#1347): the page is not where the
// browser alone put it, and the swap keeps the paragraph the hand scroll brought to the top, not the place before it.
// The clock is held from the hand scroll on, so the swap comes before its rest; the hand scroll ends at a paragraph's
// start, so the browser's anchoring keeps that paragraph at the top; the fonts' event is held as above
test('scrolled, a hand scroll still resting when the window swaps is the reader\'s move', async ({ page }) => {
  await page.addInitScript(holdFonts);
  await page.clock.install();
  await page.goto('/');
  const size = page.viewportSize();
  await importFiles(page, [epubFile(paged)], 1);
  await openBook(page, paged.title);
  await change(page, 'Page', sheet => group(sheet, 'Layout', 'Scroll'));
  await scrollListening(page);
  await bookPage(page).evaluate(doc => { doc.scrollTop = doc.scrollHeight / 3; });
  await scrollRested(page);
  await settled(page);
  const was = await topParagraph(page);
  // from here only runFor moves the app's timers
  await pauseClock(page);
  // three paragraphs down by hand, the top of the screen at the start of a paragraph
  await scrollListening(page);
  await bookPage(page).evaluate(doc => {
    const c = doc.getBoundingClientRect();
    const ps = [...doc.querySelectorAll('p')];
    const at = ps.findIndex(e => e.getBoundingClientRect().top >= c.top - 2);
    doc.scrollTop += ps[at + 3].getBoundingClientRect().top - c.top;
  });
  // the app has the scroll; its rest is still to come
  await page.evaluate(() => window.scrolled);
  const top = await topParagraph(page);
  expect(top).toBeTruthy();
  expect(top).not.toBe(was);
  await page.evaluate(() => { window.fontsHeld = true; });
  await swapWindow(page, { width: size.height, height: size.width });
  await page.evaluate(() => window.fontsLet());
  await rested(page);
  await expect.poll(() => topParagraph(page)).toBe(top);
});

// scrolled, two changes of the window before the browser's first scroll has rested (a window dragged to a new size, a
// rotation and the system bars' report close together) are both the page's own scrolls (keyword: reader-moved,
// quire#1347): the browser anchors the page again at the second, and the place stays the paragraph kept. The clock is
// held, so the second change comes before the first scroll's rest; the fonts' event is held as above
test('scrolled, two window changes within a scroll\'s rest keep the paragraph', async ({ page }) => {
  await page.addInitScript(holdFonts);
  await page.clock.install();
  await page.goto('/');
  const size = page.viewportSize();
  await importFiles(page, [epubFile(paged)], 1);
  await openBook(page, paged.title);
  await change(page, 'Page', sheet => group(sheet, 'Layout', 'Scroll'));
  // a third of the way down, the top of the screen 8 px above the end of a paragraph: the next one is the place
  await scrollListening(page);
  await bookPage(page).evaluate(doc => {
    const c = doc.getBoundingClientRect();
    doc.scrollTop = doc.scrollHeight / 3;
    const ps = [...doc.querySelectorAll('p')];
    const at = ps.findIndex(e => e.getBoundingClientRect().top >= c.top);
    const before = ps[at - 1].getBoundingClientRect();
    doc.scrollTop += before.bottom - 8 - c.top;
  });
  await scrollRested(page);
  await settled(page);
  const top = await topParagraph(page);
  expect(top).toBeTruthy();
  // from here only runFor moves the app's timers
  await pauseClock(page);
  await page.evaluate(() => { window.fontsHeld = true; });
  await resizeWindow(page, { width: size.height, height: size.width });
  // the second change, inside the first scroll's rest, to a width between the two, which lays the lines out anew
  await resizeWindow(page, { width: Math.round(size.width * 1.3), height: size.width });
  await page.clock.runFor(250);
  await page.evaluate(() => window.fontsLet());
  await rested(page);
  await expect.poll(() => topParagraph(page)).toBe(top);
});

/** Holds the window's resize events and the page's scroll events from the listeners the app adds (installed before the
    page opens) while `window.frameHeld` is true; `window.frameLet()` ends the hold and sends what was held, the resizes
    first, as the browser's frame runs them. The browser sends both with the next frame after the window changed size, and
    a timer can run before it. `window.frameCaught(type)` resolves once an event of that type is held: the frame has run,
    and the app has not had it. A listener so wrapped is no longer found by removeEventListener with the listener given,
    so neither the app nor a test removes one of these while this hold is installed */
function holdFrame() {
  const held = { resize: [], scroll: [] };
  const waiting = { resize: [], scroll: [] };
  window.frameHeld = false;
  window.frameLet = () => { window.frameHeld = false; for (const send of [...held.resize.splice(0), ...held.scroll.splice(0)]) send(); };
  window.frameCaught = type => (held[type].length > 0 ? null : new Promise(done => waiting[type].push(done)));
  const hold = (type, send) => { held[type].push(send); for (const done of waiting[type].splice(0)) done(); };
  const add = EventTarget.prototype.addEventListener;
  EventTarget.prototype.addEventListener = function (type, listener, options) {
    const kept = (type === 'resize' && this === window) || (type === 'scroll' && this instanceof Element && this.id === 'page');
    if (!kept) return add.call(this, type, listener, options);
    const call = event => (typeof listener === 'function' ? listener.call(this, event) : listener.handleEvent(event));
    return add.call(this, type, event => { if (window.frameHeld) hold(type, () => call(event)); else call(event); }, options);
  };
}

/** Changes the window to size with the frame held (holdFrame), and waits until that frame has run and its events are
    held: its resize, and the browser's scroll when the page moved (its anchoring). The page is then laid out and anchored
    at the new size, and the app has had neither event, as when a timer runs before that frame; waiting for the frame
    leaves nothing to how soon the browser draws it */
async function resizeFrameHeld(page, size) {
  const from = await bookPage(page).evaluate(doc => { window.frameHeld = true; return doc.scrollTop; });
  await page.setViewportSize(size);
  await page.evaluate(() => window.frameCaught('resize'));
  await bookPage(page).evaluate((doc, from) => (doc.scrollTop === from ? null : window.frameCaught('scroll')), from);
}

// scrolled, a scroll's rest that comes after the window changed size and before the frame that brings its resize event
// is no move of the reader's (keyword: reader-moved, quire#1355): the page is laid out for the new size, the browser has
// anchored it, and no relayout waits yet. Taken as a move, the place kept by a node went, the place recorded was not
// written (the page is not laid out as shown), and the relayout then showed the old layout's screen number at the new
// size, paragraphs away (Para 1.1 for 1.4 on android, merge-group run 47668561201; 2208 for 1037 at 375x667, run
// 47633017259). The rest is the one of the first swap's relayout scroll; the clock is held, so it runs in that gap; the
// fonts' event is held as above (main's fonts relayout at a resize hides it where it comes in time). On desktop it passes
// on main's app too, and proves nothing there
test('scrolled, a scroll\'s rest before a window change\'s resize event is no move of the reader\'s', async ({ page }) => {
  await page.addInitScript(holdFonts);
  await page.addInitScript(holdFrame);
  await page.clock.install();
  await page.goto('/');
  const size = page.viewportSize();
  await importFiles(page, [epubFile(paged)], 1);
  await openBook(page, paged.title);
  await change(page, 'Page', sheet => group(sheet, 'Layout', 'Scroll'));
  await scrollListening(page);
  await bookPage(page).evaluate(doc => { doc.scrollTop = doc.clientHeight; });
  await scrollRested(page);
  await settled(page);
  await scrollByHand(page);
  const top = await topParagraph(page);
  expect(top).toBeTruthy();
  // from here only runFor moves the app's timers
  await pauseClock(page);
  await page.evaluate(() => { window.fontsHeld = true; });
  await bookPage(page).evaluate(doc => {
    window.scrollSeenAt = doc.scrollTop;
    window.scrollClock = 0;
    doc.addEventListener('scroll', () => { window.scrollSeenAt = doc.scrollTop; window.scrollClock = Date.now(); });
  });
  await swapWindow(page, { width: size.height, height: size.width });
  // the relayout's own scroll, when it moved the page: its event comes with the next frame, and its rest is 150 ms on
  await bookPage(page).evaluate(doc => (doc.scrollTop === window.scrollSeenAt ? null : new Promise(done => doc.addEventListener('scroll', () => done(), { once: true }))));
  expect(await topParagraph(page)).toBe(top);
  // a scroll's rest (150 ms on, by the held clock) is still to come, so the gap below is tested
  expect(await page.evaluate(() => Date.now() - window.scrollClock)).toBeLessThan(150);
  // the window changes back; the rest runs after the frame that brings the resize and the browser's scroll, its events held
  await resizeFrameHeld(page, size);
  await page.clock.runFor(150);
  await page.evaluate(() => window.frameLet());
  await page.clock.runFor(250);
  await page.evaluate(() => window.fontsLet());
  await rested(page);
  expect(await topParagraph(page)).toBe(top);
});

// scrolled, a hand scroll whose rest comes after the window changed size and before the frame that brings its resize
// event is the reader's move (keyword: reader-moved, quire#1355, as quire#1347's "a hand scroll still resting when the
// window swaps is the reader's move", where the resize comes first): the swap keeps the paragraph the hand scroll brought
// to the top, not the place before it nor the old layout's screen at the new size. The clock is held from the hand
// scroll on; the hand scroll ends at a paragraph's start, so the browser's anchoring keeps that paragraph at the top; the
// frame and the fonts' event are held as above
test('scrolled, a hand scroll whose rest comes before a window change\'s resize event is the reader\'s move', async ({ page }) => {
  await page.addInitScript(holdFonts);
  await page.addInitScript(holdFrame);
  await page.clock.install();
  await page.goto('/');
  const size = page.viewportSize();
  await importFiles(page, [epubFile(paged)], 1);
  await openBook(page, paged.title);
  await change(page, 'Page', sheet => group(sheet, 'Layout', 'Scroll'));
  await scrollListening(page);
  await bookPage(page).evaluate(doc => { doc.scrollTop = doc.scrollHeight / 3; });
  await scrollRested(page);
  await settled(page);
  const was = await topParagraph(page);
  // from here only runFor moves the app's timers
  await pauseClock(page);
  // three paragraphs down by hand, the top of the screen at the start of a paragraph
  await scrollListening(page);
  await bookPage(page).evaluate(doc => {
    const area = doc.getBoundingClientRect();
    const paragraphs = [...doc.querySelectorAll('p')];
    const first = paragraphs.findIndex(paragraph => paragraph.getBoundingClientRect().top >= area.top - 2);
    doc.scrollTop += paragraphs[first + 3].getBoundingClientRect().top - area.top;
  });
  // the app has the scroll; its rest is still to come
  await page.evaluate(() => window.scrolled);
  const top = await topParagraph(page);
  expect(top).toBeTruthy();
  expect(top).not.toBe(was);
  // the window swaps; the rest runs after the frame that brings the resize and the browser's scroll, its events held
  await page.evaluate(() => { window.fontsHeld = true; });
  await resizeFrameHeld(page, { width: size.height, height: size.width });
  await page.clock.runFor(150);
  await page.evaluate(() => window.frameLet());
  await page.clock.runFor(250);
  await page.evaluate(() => window.fontsLet());
  await rested(page);
  expect(await topParagraph(page)).toBe(top);
});

/** A hand scroll of less than half a screen down the page, far enough
    that another paragraph is at the top, then the app rests */
async function scrollByHand(page) {
  await scrollListening(page);
  await bookPage(page).evaluate(doc => {
    const start = doc.scrollTop;
    const firstTop = () => { const c = doc.getBoundingClientRect(); for (const e of doc.querySelectorAll('p')) { const r = e.getClientRects()[0]; if (r && r.top >= c.top - 2 && r.top < c.bottom) return e; } return null; };
    const was = firstTop();
    while (doc.scrollTop - start < doc.clientHeight * 0.45 && firstTop() === was) doc.scrollTop += 10;
  });
  await scrollRested(page);
}

/** A book scrolled by hand within one screenful, the app at rest: the paragraph now at the top */
async function handScrolledBook(context, page) {
  await launch(context, page);
  await importFiles(page, [epubFile(paged)], 1);
  await openBook(page, paged.title);
  await change(page, 'Page', sheet => group(sheet, 'Layout', 'Scroll'));
  await scrollListening(page);
  await bookPage(page).evaluate(doc => { doc.scrollTop = doc.clientHeight; });
  await scrollRested(page);
  const first = await topParagraph(page);
  // the layout's own records (counts, fonts) have ended, so only the hand scroll can record the place (#664)
  await settled(page);
  await scrollByHand(page);
  const top = await topParagraph(page);
  expect(top).toBeTruthy();
  expect(top).not.toBe(first);
  return top;
}

// the app closed after the hand scroll (quit, or killed with no event) and
// opened again shows the paragraph now at the top, every time (#784)
for (const how of ['killed', 'quit']) {
  test(`scrolled, a hand scroll within one screenful is the place the app opens at again after it is ${how}`, async ({ context, page }) => {
    const top = await handScrolledBook(context, page);
    const next = await relaunch(page, how);
    await expect(bookPage(next)).toBeVisible();
    // the layout settles (fonts and counts come in) as the clock runs, and the place is found again
    await rested(next);
    await expect.poll(() => topParagraph(next)).toBe(top);
    // and it stays there
    await rested(next);
    expect(await topParagraph(next)).toBe(top);
  });
}

// the same when a face arrives once the book is open again (keyword: relayout-sliced, quire#1486): its relayout opens at
// the page the place was kept on, by the node the hand scroll left at the top, not at that page's start, a paragraph
// before. A loaded runner brought the fonts' event after the chapter was shown (run 50292080857); here it is held
// (holdFonts) from the open on, and let once the chapter is shown
test('scrolled, a hand scroll within one screenful is the place kept when a face arrives after the app opens again', async ({ context, page }) => {
  const top = await handScrolledBook(context, page);
  await context.addInitScript(holdFonts);
  await context.addInitScript(() => { window.fontsHeld = true; });
  const next = await relaunch(page, 'quit');
  await expect(bookPage(next)).toBeVisible();
  await rested(next);
  expect(await topParagraph(next)).toBe(top);
  await next.evaluate(() => window.fontsLet());
  await rested(next);
  expect(await topParagraph(next)).toBe(top);
});

// the same in pages, where the place is the page alone, kept by no node: the layout the face brings counts the same pages
// again, and shows the page it was on, not the chapter's first (keyword: relayout-sliced, quire#1534)
test('in pages, the page the app opens at again is the place kept when a face arrives after it', async ({ context, page }) => {
  await launch(context, page);
  await readFar(page, paged);
  const top = await middleParagraph(page);
  expect(top).toBeTruthy();
  await rested(page);
  await context.addInitScript(holdFonts);
  await context.addInitScript(() => { window.fontsHeld = true; });
  const next = await relaunch(page, 'killed');
  await expect(bookPage(next)).toBeVisible();
  await rested(next);
  const kept = await place(next);
  expect(await onScreen(next, top)).toBe(true);
  await next.evaluate(() => window.fontsLet());
  await timersDrained(next);
  expect(await place(next)).toEqual(kept);
  expect(await onScreen(next, top)).toBe(true);
});

const part = (id, text) => `<p id="${id}">${text}</p>`;
/** Every text the banner shows from now on, kept in the page */
const alertsKept = page => page.evaluate(() => {
  window.saidAlerts = [];
  const look = () => { for (const alert of document.querySelectorAll('[role="alert"]')) if (alert.checkVisibility() && alert.textContent) window.saidAlerts.push(alert.textContent); };
  new MutationObserver(look).observe(document.body, { childList: true, subtree: true, attributes: true, characterData: true });
});
async function jumpTo(page, label) {
  await clickControl(page, 'Contents');
  await dialog(page, 'Contents').getByRole('tabpanel', { name: 'Contents' }).getByRole('button', { name: label, exact: true }).click();
}

// quire#1538, keyword: load-superseded: a chapter's load that a later jump took the place of is not one that failed: nothing is said, and the
// later jump ends where it was going. The chapters are deflated, so each load waits for the browser to inflate its text, and both presses
// are made in one task, so the second is always made while the first's load is under way. Every text of the
// banner is kept until a last jump's chapter is shown, which is only after both loads ended
for (const [name, away, back, lands] of [
  ['by the contents', 'Second', 'First', 'Para 1.0 '],
  ['to a place deep in it', 'Second part', 'First part', 'Deep in the first'],
  ['after a page turned into the next', null, 'First', 'Para 1.0 '],
]) {
  test(`a jump away and straight back, ${name}, says nothing and shows the chapter`, async ({ page }) => {
    const errors = await start(page);
    const [first, second, third] = chapters(3, 40);
    const opts = {
      title: 'Straight Back', author: 'Stability', storeChapters: false,
      rawChapters: [{ body: first.body + part('part', 'Deep in the first') + first.body.replaceAll('Para 1.', 'More 1.') }, { body: second.body + part('part', 'Deep in the second') }, third],
      toc: [['First', 1, ''], ['First part', 1, '#part'], ['Second', 2, ''], ['Second part', 2, '#part'], ['Third', 3, '']].map(([label, k, id]) => ({ label, href: `chapter${k}.xhtml${id}` })),
    };
    await importFiles(page, [epubFile(opts)], 1);
    await openBook(page, opts.title);
    await timersDrained(page);
    if (!away) await page.keyboard.press('End');
    await alertsKept(page);
    const entries = dialog(page, 'Contents').getByRole('tabpanel', { name: 'Contents' }).getByRole('button');
    const openContents = async () => {
      await clickControl(page, 'Contents');
      await expect(entries.filter({ hasText: 'Third' })).toBeVisible();
    };
    await openContents();
    await entries.evaluateAll((buttons, [away, back]) => {
      const press = label => buttons.find(button => button.textContent.trim() === label).click();
      if (away) press(away);
      else document.getElementById('next-page').click();
      press(back);
    }, [away, back]);
    await timersDrained(page);
    expect((await place(page)).ch).toBe('First');
    await expect.soft.poll(() => onScreen(page, lands), { message: 'the later jump ends where it was going' }).toBe(true);
    const said = () => page.evaluate(() => window.saidAlerts);
    expect(await said(), 'nothing is said of the load the later jump took the place of').toEqual([]);
    await openContents();
    await entries.filter({ hasText: 'Third' }).click();
    await expect.poll(async () => (await place(page)).ch).toBe('Third');
    expect(await said(), 'nor once every load has ended').toEqual([]);
    expect(errors).toEqual([]);
  });
}

// quire#1538, keyword: load-superseded: a chapter's text is in the page before its style sheets are read, a second wait of the same load. A jump
// made in that wait takes its place as one made while the text is read does: the page of the later jump is not laid out or turned
// by the end of the earlier load, whichever ends first
/** Three chapters, each with a part deep in it, the second's sheet held by holdTexts (its mark: Slow second) */
function sheetBook(title, third = {}, files = []) {
  const [first, second, last] = chapters(3, 40);
  const sheet = markedSheet('second.css', 'Slow second');
  const deep = (chapter, words, k) => chapter.body + part('part', words) + chapter.body.replaceAll(`Para ${k}.`, `More ${k}.`);
  return {
    title, author: 'Stability', storeChapters: false,
    rawChapters: [{ body: deep(first, 'Deep in the first', 1) }, { body: deep(second, 'Deep in the second', 2), head: sheet.head }, { body: deep(last, 'Deep in the third', 3), ...third }],
    toc: ['First', 'Second', 'Third'].flatMap((label, k) => [{ label, href: `chapter${k + 1}.xhtml` }, { label: `${label} part`, href: `chapter${k + 1}.xhtml#part` }]),
    extraFiles: [sheet.file, ...files],
  };
}
for (const [label, lands] of [['First part', 'Deep in the first'], ['Third part', 'Deep in the third']]) {
  for (const [name, first] of [['before the jump lands', 'Slow second'], ['after the jump landed', lands]]) {
    test(`a jump to ${label} made while the style sheet of another chapter is read stays where it was going, the sheet ending ${name}`, async ({ page }) => {
      const errors = await start(page);
      const opts = sheetBook('Sheet Behind');
      await importFiles(page, [epubFile(opts)], 1);
      await openBook(page, opts.title);
      await timersDrained(page);
      await alertsKept(page);
      const loads = await holdTexts(page, ['Slow second', lands]);
      await jumpTo(page, 'Second');
      await loads.held('Slow second');
      await jumpTo(page, label);
      await loads.held(lands);
      await loads.letGo(first);
      await loads.letGo(['Slow second', lands].find(mark => mark !== first));
      expect(await onScreen(page, lands), 'the place the jump was going to').toBe(true);
      expect(await page.evaluate(() => window.saidAlerts)).toEqual([]);
      expect(errors).toEqual([]);
    });
  }
}

// the later jump may fail: the chapter whose sheet was read is still in the page then, so it is laid out, at the place its own jump was going to,
// whether or not the later one was going to a part of its own (quire#1542)
for (const [label, title] of [
  ['Third', 'a jump to a chapter that cannot be read, made while the style sheet of another is read, leaves the reader there'],
  ['Third part', 'a jump to a part of a chapter, overtaken by a jump to a part of a damaged chapter while its style sheet is read, ends on the page of the part'],
]) {
  for (const together of [true, false]) {
    test(`${title}, the sheet ending ${together ? 'as it is asked for' : 'after it failed'}`, async ({ page }) => {
      await start(page);
      const opts = { ...sheetBook('Sheet Before Damage'), damagedChapters: [3] };
      await importFiles(page, [epubFile(opts)], 1);
      await openBook(page, opts.title);
      await timersDrained(page);
      await alertsKept(page);
      const loads = await holdTexts(page, ['Slow second']);
      await jumpTo(page, 'Second part');
      await loads.held('Slow second');
      if (together) {
        await clickControl(page, 'Contents');
        await page.evaluate(label => {
          [...document.querySelectorAll('[role="dialog"] button')].find(button => button.textContent.trim() === label).click();
          window.heldTexts['Slow second'].letGo();
        }, label);
      } else {
        await jumpTo(page, label);
        await expect.poll(() => page.evaluate(() => window.saidAlerts.length)).toBeGreaterThan(0);
      }
      await loads.letGo('Slow second');
      expect((await place(page)).ch).toBe('Second');
      expect(await onScreen(page, 'Deep in the second'), 'the place the jump shown was going to').toBe(true);
      expect((await page.evaluate(() => window.saidAlerts)).join(), 'the chapter that could not be read is named').toContain('Chapter 3');
    });
  }
}

// the fonts the sheets of the chapter in the page name wait in one list until its last sheet is read: the end of a load
// it took the place of leaves them there
test('the fonts of a chapter jumped to are loaded, the style sheet of the chapter left ending between its own two', async ({ page }) => {
  const errors = await start(page);
  const own = markedSheet('third.css', 'Slow third');
  const opts = sheetBook('Sheet Fonts', { head: `<link rel="stylesheet" type="text/css" href="face.css"/>${own.head}` }, [
    own.file,
    { name: 'marker.ttf', mediaType: 'font/ttf', data: markerFont, store: true },
    { name: 'face.css', mediaType: 'text/css', data: Buffer.from('@font-face { font-family: "Marker"; src: url(marker.ttf) }\np { font-family: "Marker", serif }\n') },
  ]);
  await importFiles(page, [epubFile(opts)], 1);
  await openBook(page, opts.title);
  await timersDrained(page);
  const loads = await holdTexts(page, ['Slow second', 'Slow third']);
  await jumpTo(page, 'Second');
  await loads.held('Slow second');
  await jumpTo(page, 'Third');
  await loads.held('Slow third');
  await loads.letGo('Slow second');
  await loads.letGo('Slow third');
  // a book's face has a family of its container's, which begins with book-
  expect(await page.evaluate(() => [...document.fonts].map(face => face.family.replace(/["']/g, '')).filter(family => family.startsWith('book-')).length), 'the face of its first sheet').toBe(1);
  expect(errors).toEqual([]);
});

// quire#1541, keyword: load-superseded: an opening waits for its book's file, for the copy its styles are read from, for its annotations
// and, never read, for its fonts. What is asked for in one of those waits, another book, the library or a place, is what
// the reader has once the wait ends. Each wait is held until the later request has been answered
/** Books of three chapters, each with a part that begins with its book's title, imported in this order, the last one left in hand
    (its file is not read from storage at its opening) */
async function shelf(page, titles) {
  for (const [k, title] of titles.entries()) {
    const opts = sheetBook(title);
    opts.rawChapters = opts.rawChapters.map(chapter => ({ ...chapter, body: chapter.body.replace('Deep in', `${title}, deep in`) }));
    await importFiles(page, [epubFile(opts)], k + 1);
  }
  await timersDrained(page);
  await alertsKept(page);
}
const alertsSaid = page => page.evaluate(() => window.saidAlerts);
/** The book in hand is title's: a chapter its contents go to, with its style sheet */
async function reading(page, title) {
  await jumpTo(page, 'Second part');
  await expect.poll(() => onScreen(page, `${title}, deep in the second`)).toBe(true);
  expect(await bookPage(page).getByText(`${title}, deep in the second`).evaluate(e => getComputedStyle(e).color), 'the style sheet of its chapter').toBe('rgb(18, 52, 86)');
}
for (const [name, titles, what, gone] of [
  ['whose file is read after a later book, in hand, was opened', ['Early Book', 'Later Book'], 'file', false],
  ['whose file is read after a later book was opened from storage', ['Early Book', 'Later Book', 'Last Book'], 'file', false],
  ['whose file is found gone after a later book was opened', ['Early Book', 'Later Book'], 'file', true],
  ['whose styles are read after a later book was opened', ['Early Book', 'Later Book'], 'outside', false],
]) {
  test(`an opening ${name} leaves the later book as it is`, async ({ page }, testInfo) => {
    const errors = await start(page);
    await shelf(page, titles);
    const read = await holdStored(page, what, { gone });
    await card(page, 'Early Book').click();
    await read.held();
    await toLibrary(page);
    if (onAndroid(testInfo)) {
      // the app's store answers its reads in turn, so the later book's end after the one held
      await card(page, 'Later Book').click();
      await read.letGo();
      await pageShown(page);
    } else {
      await openBook(page, 'Later Book');
      await jumpTo(page, 'Third part');
      await expect.poll(() => onScreen(page, 'Later Book, deep in the third')).toBe(true);
      await read.letGo();
      await expect(bookPage(page), 'the reader').toBeVisible();
      expect(await onScreen(page, 'Later Book, deep in the third'), 'the page of the later book').toBe(true);
    }
    await reading(page, 'Later Book');
    expect(await alertsSaid(page)).toEqual([]);
    expect(errors).toEqual([]);
  });
}

test('an opening left for the library before its file was read says nothing there', async ({ page }) => {
  const errors = await start(page);
  await shelf(page, ['Early Book', 'Later Book']);
  const read = await holdStored(page, 'file', { gone: true });
  await card(page, 'Early Book').click();
  await read.held();
  await toLibrary(page);
  await read.letGo();
  await expect(card(page, 'Early Book')).toBeVisible();
  expect(await alertsSaid(page)).toEqual([]);
  expect(errors).toEqual([]);
});

test('an opening of a book never read keeps a contents jump made while its font is read', async ({ page }) => {
  const errors = await start(page);
  await importFiles(page, [epubFile(sheetBook('Font Behind', {}, [{ name: 'marker.ttf', mediaType: 'font/ttf', data: markerFont }]))], 1);
  await timersDrained(page);
  await alertsKept(page);
  const loads = await holdTexts(page, ['Quire Marker']);
  await card(page, 'Font Behind').click();
  await loads.held('Quire Marker');
  await jumpTo(page, 'Third part');
  await expect.poll(() => onScreen(page, 'Deep in the third')).toBe(true);
  await loads.letGo('Quire Marker');
  expect(await onScreen(page, 'Deep in the third'), 'the place the jump was going to').toBe(true);
  expect(await alertsSaid(page)).toEqual([]);
  expect(errors).toEqual([]);
});

/** The words highlighted in the chapter in the page, and whether the page shown is bookmarked */
const annotationsShown = page => page.evaluate(() => [
  [...CSS.highlights.values()].flatMap(marks => [...marks].map(range => range.toString())),
  document.getElementById('bookmark-button').getAttribute('aria-pressed'),
]);
test('an opening of a book read before keeps a contents jump made while its annotations are read, and shows them there', async ({ page }) => {
  const errors = await start(page);
  await shelf(page, ['Later Book']);
  await openBook(page, 'Later Book');
  await jumpTo(page, 'Third');
  await expect.poll(() => onScreen(page, 'Para 3.0 ')).toBe(true);
  await selectText(page, 0, 8);
  await selectionButton(page, 'Highlight').click();
  await jumpTo(page, 'Third part');
  await expect.poll(() => onScreen(page, 'Later Book, deep in the third')).toBe(true);
  await bookmarkPage(page);
  const shown = await annotationsShown(page);
  expect(shown).toEqual([['Para 3.0'], 'true']);
  await jumpTo(page, 'First');
  await expect.poll(() => onScreen(page, 'Para 1.0 ')).toBe(true);
  await toLibrary(page);
  await timersDrained(page);
  const read = await holdStored(page, 'annotations');
  await card(page, 'Later Book').click();
  await read.held();
  await jumpTo(page, 'Third part');
  await expect.poll(() => onScreen(page, 'Later Book, deep in the third')).toBe(true);
  await read.letGo();
  expect(await onScreen(page, 'Later Book, deep in the third'), 'the place the jump was going to').toBe(true);
  expect(await annotationsShown(page), 'the highlight and the bookmark there').toEqual(shown);
  expect(await alertsSaid(page)).toEqual([]);
  expect(errors).toEqual([]);
});

for (const [name, turn, lands] of [
  ['a page turned', page => page.keyboard.press('ArrowRight'), { ch: 'First', p: 2 }],
  ['a step to the next chapter', page => clickControl(page, 'Next chapter'), { ch: 'Second', p: 1 }],
]) {
  test(`an opening of a book read before keeps ${name} while its annotations are read`, async ({ page }) => {
    const errors = await start(page);
    await shelf(page, ['Later Book']);
    await openBook(page, 'Later Book');
    expect(await place(page)).toMatchObject({ ch: 'First', p: 1 });
    await toLibrary(page);
    await timersDrained(page);
    const read = await holdStored(page, 'annotations');
    await card(page, 'Later Book').click();
    await read.held();
    await turn(page);
    await expect.poll(() => place(page)).toMatchObject(lands);
    await read.letGo();
    expect(await place(page), 'the page the reader went to').toMatchObject(lands);
    expect(await alertsSaid(page)).toEqual([]);
    expect(errors).toEqual([]);
  });
}

test('an opening of another book shows it at its place, a page turned before it was shown', async ({ page }) => {
  const errors = await start(page);
  await shelf(page, ['Early Book', 'Later Book']);
  await openBook(page, 'Early Book');
  await jumpTo(page, 'Second part');
  await expect.poll(() => onScreen(page, 'Early Book, deep in the second')).toBe(true);
  await toLibrary(page);
  await openBook(page, 'Later Book');
  await toLibrary(page);
  await timersDrained(page);
  const read = await holdStored(page, 'annotations');
  await card(page, 'Early Book').click();
  await read.held();
  // the page is still the later book's: a turn there asks for no place of the early one's
  await page.keyboard.press('ArrowRight');
  await read.letGo();
  await pageShown(page);
  await expect.poll(() => onScreen(page, 'Early Book, deep in the second')).toBe(true);
  expect(await alertsSaid(page)).toEqual([]);
  expect(errors).toEqual([]);
});

/** A book of three chapters, as sheetBook's, for asking for a place in every way: the part of each names its book, and links to the third
    chapter's part and to a note there; the contents and the print pages list the parts; its font is read as its spine is built */
function placesBook(title) {
  const opts = sheetBook(title, {}, [{ name: 'marker.ttf', mediaType: 'font/ttf', data: markerFont }]);
  // onward is 9pt: 12px where the publisher's sizes are respected, in proportion to the reader's size else
  const links = ' <a href="chapter3.xhtml#part" style="font-size: 9pt">onward</a> <a epub:type="noteref" href="chapter3.xhtml#note">noted</a></p>';
  // and in capitals by the book's style sheet
  opts.extraFiles.push({ name: 'places.css', mediaType: 'text/css', data: Buffer.from('a { text-transform: uppercase; }') });
  opts.rawChapters = opts.rawChapters.map((chapter, k) => ({
    ...chapter,
    head: `${chapter.head ?? ''}<link rel="stylesheet" type="text/css" href="places.css"/>`,
    body: chapter.body.replace(/Deep in the (\w+)<\/p>/, `${title}, deep in the $1${links}${k === 2 ? `<aside id="note"><p>${title}, the note</p></aside>` : ''}`),
  }));
  opts.pageList = [1, 2, 3].map(k => ({ label: String(k), href: `chapter${k}.xhtml#part` }));
  return opts;
}
const contentsPanel = page => dialog(page, 'Contents');
const searchPanel = page => dialog(page, 'Search in book');
async function scrubTo(page, share) {
  await showChrome(page);
  const box = await page.getByRole('slider', { name: 'Place in book' }).boundingBox();
  await rawMouse(page, 'move', box.x + box.width * share, box.y + box.height / 2);
  await rawMouse(page, 'down');
  await rawMouse(page, 'up');
}
async function searchHit(page) {
  await page.keyboard.press('/');
  const field = searchPanel(page).getByRole('searchbox', { name: 'Search in book' });
  await field.fill('deep in the third');
  await expect(searchPanel(page).getByRole('status')).toHaveText('1 result');
  await field.press('Enter');
}
async function printPage(page) {
  await clickControl(page, 'Contents');
  await contentsPanel(page).getByRole('tab', { name: 'Pages' }).click();
  await contentsPanel(page).getByRole('button', { name: '3', exact: true }).click();
}
const linkOf = (page, name) => bookPage(page).getByRole('link', { name, exact: true });
/** Every way to ask for a place from the page shown, a page of the second chapter's part: how, and the chapter, and the page or the words, it goes to (from is
    the page's place) */
const ways = [
  ['the next page', page => page.keyboard.press('ArrowRight'), from => ({ ch: 'Second', p: from.p + 1 })],
  ['the previous page', page => page.keyboard.press('ArrowLeft'), from => ({ ch: 'Second', p: from.p - 1 })],
  ['Home', page => page.keyboard.press('Home'), () => ({ ch: 'Second', p: 1 })],
  ['End', page => page.keyboard.press('End'), from => ({ ch: 'Second', p: from.t })],
  ['a step to the next chapter', page => clickControl(page, 'Next chapter'), () => ({ ch: 'Third', p: 1 })],
  ['a step to the previous chapter', page => clickControl(page, 'Previous chapter'), () => ({ ch: 'First', p: 1 })],
  ['a link', page => linkOf(page, 'onward').click(), () => 'deep in the third'],
  ['the scrubber', page => scrubTo(page, 0.02), () => ({ ch: 'First' })],
];
const noteWay = ['a note', page => linkOf(page, 'noted').click()];
/** The chapter title is Loading... until a page of the book opened is shown, and the page of the book before it is the one shown until then */
const goes = (page, title, to) => (typeof to === 'string'
  ? expect.poll(() => onScreen(page, `${title}, ${to}`), { message: `${title}, ${to}` }).toBe(true)
  : expect.poll(() => place(page)).toMatchObject(to));
/** The number words (Para 1.36) of the first paragraph that begins on the page shown: a place is kept by what begins its page, whatever a layout after
    holds below that */
const topWords = page => bookPage(page).evaluate(doc => {
  const c = doc.getBoundingClientRect();
  return [...doc.querySelectorAll('p')].find(e => {
    const r = e.getClientRects()[0];
    return r && r.left >= c.left && r.left < c.right && r.top >= c.top && r.top < c.bottom;
  }).textContent.match(/^\S+ \S+ /)[0];
});
async function topKept(page, title, words) {
  await expect.poll(() => onScreen(page, words), { message: `${title}, ${words}` }).toBe(true);
}
/** Contents offers no way back: the button of a jump goes by itself after some seconds, its row there does not */
async function noWayBack(page) {
  await clickControl(page, 'Contents');
  await expect(contentsPanel(page).getByRole('button', { name: 'Close' })).toBeVisible();
  expect(await contentsPanel(page).getByRole('button', { name: /^Back to / }).count(), 'a way back').toBe(0);
  await page.keyboard.press('Escape');
}
/** Books of placesBook, imported in this order and each read to the part of the chapter named (null: never opened), in the library. The
    place the last one was left at, and by title the top of the page each was left at */
async function readTo(page, places) {
  let left = null;
  const tops = {};
  for (const [k, title] of Object.keys(places).entries()) await importFiles(page, [epubFile(placesBook(title))], k + 1);
  for (const [title, part] of Object.entries(places).filter(([, part]) => part)) {
    await openBook(page, title);
    await jumpTo(page, `${part[0].toUpperCase()}${part.slice(1)} part`);
    await goes(page, title, `deep in the ${part}`);
    left = await place(page);
    tops[title] = await topWords(page);
    await toLibrary(page);
  }
  await timersDrained(page);
  await alertsKept(page);
  return { ...left, tops };
}

// the page is the opened book's own, read before and still in hand: what is asked for from it is where the reader is
for (const [name, ask, lands] of [
  ...ways,
  ['a note gone to', async page => {
    await linkOf(page, 'noted').click();
    await dialog(page, 'Footnote').getByRole('button', { name: 'Go to note' }).click();
  }, () => 'the note'],
  ['a print page', printPage, () => 'deep in the third'],
  ['a search hit', searchHit, () => 'deep in the third'],
]) {
  test(`an opening of the book in hand keeps ${name} asked for while its annotations are read`, async ({ page }) => {
    const errors = await start(page);
    const from = await readTo(page, { 'Later Book': 'second' });
    const read = await holdStored(page, 'annotations');
    await card(page, 'Later Book').click();
    await read.held();
    await ask(page);
    await goes(page, 'Later Book', lands(from));
    await read.letGo();
    await goes(page, 'Later Book', lands(from));
    expect(await alertsSaid(page)).toEqual([]);
    expect(errors).toEqual([]);
  });
}

// the page is still another book's: nothing asked for from it is a place of the book opened, in each wait it is still there for
/** Holds the wait of an opening that is asked for, and gives it back once card has been pressed and the wait is held */
const waits = {
  'its annotations are read': async page => holdStored(page, 'annotations'),
  'its font is read': async page => {
    const loads = await holdTexts(page, ['Quire Marker']);
    return { held: () => loads.held('Quire Marker'), letGo: () => loads.letGo('Quire Marker') };
  },
};
// the type changed asks for no place: the page before is not laid out anew in the opened book, where a page turned then would be asked for
const typeWay = ['a page turned after the type changed', async page => {
  await change(page, 'Look', changes.size);
  await timersDrained(page);
  await page.keyboard.press('ArrowRight');
}];
// its spine is not read yet, so no word of its is found, and none of the book before's
const staleWays = [...ways, noteWay, typeWay,
  ['a word', async page => {
    await page.keyboard.press('/');
    await searchPanel(page).getByRole('searchbox', { name: 'Search in book' }).fill('deep in the third');
    await expect(searchPanel(page).getByRole('status')).toHaveText('No results');
    await page.keyboard.press('Escape');
    await expect(searchPanel(page)).toBeHidden();
  }]];
for (const [when, hold] of Object.entries(waits)) {
  for (const [name, ask] of when === 'its font is read' ? [...ways, noteWay, typeWay] : staleWays) {
    test(`an opening of another book shows it at its place, ${name} asked for on the page before it while ${when}`, async ({ page }) => {
      const errors = await start(page);
      const { tops } = await readTo(page, { 'Early Book': 'first', 'Later Book': 'second' });
      const read = await hold(page);
      await card(page, 'Early Book').click();
      await read.held();
      await ask(page);
      await read.letGo();
      await pageShown(page);
      if (name === typeWay[0]) await topKept(page, 'Early Book', tops['Early Book']);
      else await goes(page, 'Early Book', 'deep in the first');
      await expect(dialog(page, 'Footnote')).toBeHidden();
      await noWayBack(page);
      expect(await alertsSaid(page)).toEqual([]);
      expect(errors).toEqual([]);
    });
  }
}

// never read, it opens where its reading starts, its contents and its text known once its font is waited for: a place of theirs is kept
for (const [name, ask] of [...ways, noteWay, typeWay]) {
  test(`an opening of a book never read shows its start, ${name} asked for on the page of another while its font is read`, async ({ page }) => {
    const errors = await start(page);
    await readTo(page, { 'Early Book': null, 'Later Book': 'second' });
    const read = await waits['its font is read'](page);
    await card(page, 'Early Book').click();
    await read.held();
    await ask(page);
    await read.letGo();
    await pageShown(page);
    await goes(page, 'Early Book', { ch: 'First', p: 1 });
    await noWayBack(page);
    await jumpTo(page, 'First part');
    await goes(page, 'Early Book', 'deep in the first');
    expect(errors).toEqual([]);
  });
}

// a setting the page is given as its chapter is loaded (the publisher's sizes, the book's styles) loads the chapter again: the page before, another book's, is no
// chapter of the opened one, which goes to its place and has the setting as it is loaded
const sizeSwitch = sheet => sheet.getByRole('button', { name: 'Respect the publisher\'s sizes', exact: true }).click();
const onwardSize = page => linkOf(page, 'onward').evaluate(link => parseFloat(getComputedStyle(link).fontSize));
const bodySize = page => bookPage(page).locator('p').first().evaluate(text => parseFloat(getComputedStyle(text).fontSize));
/** Each setting: how it is set, what is set before the opening, and how the page of the opened book shows it */
const reset = sheet => sheet.getByRole('button', { name: 'Reset reading settings', exact: true }).click();
const loadedSettings = [
  ['the publisher\'s sizes respected', sizeSwitch, null, page => expect.poll(() => onwardSize(page)).toBeCloseTo(12, 0)],
  ['the size changed with the publisher\'s sizes respected', changes.size, sizeSwitch, page => expect.poll(() => bodySize(page)).toBe(26)],
  ['the settings reset with the publisher\'s sizes respected', reset, sizeSwitch,
    page => expect.poll(async () => await onwardSize(page) / await bodySize(page)).toBeCloseTo(0.75, 2)],
  ['the settings reset with the publisher\'s sizes respected and that undone', async sheet => {
    await reset(sheet);
    await sheet.page().getByRole('button', { name: 'Undo' }).click();
  }, sizeSwitch, page => expect.poll(() => onwardSize(page)).toBeCloseTo(12, 0)],
  ['the book\'s styles turned off', sheet => sheet.getByRole('button', { name: 'Book\'s styles', exact: true }).click(), null,
    page => expect.poll(() => linkOf(page, 'onward').evaluate(link => getComputedStyle(link).textTransform)).toBe('none')],
];
for (const [name, set, before, shows] of loadedSettings) {
  for (const [kind, part, when] of [['another book', 'first', 'its annotations are read'], ['another book', 'first', 'its font is read'], ['a book never read', null, 'its font is read']]) {
    test(`an opening of ${kind} shows it at its ${part ? 'place' : 'start'} with the settings, ${name} on the page before it while ${when}`, async ({ page }) => {
      const errors = await start(page);
      const { tops } = await readTo(page, { 'Early Book': part, 'Later Book': 'second' });
      if (before) {
        await openBook(page, 'Later Book');
        await change(page, 'Look', before);
        await toLibrary(page);
        await timersDrained(page);
      }
      const read = await waits[when](page);
      await card(page, 'Early Book').click();
      await read.held();
      await change(page, 'Look', set);
      await timersDrained(page);
      await read.letGo();
      await pageShown(page);
      if (part) await topKept(page, 'Early Book', tops['Early Book']);
      else await goes(page, 'Early Book', { ch: 'First', p: 1 });
      await noWayBack(page);
      await shows(page);
      await jumpTo(page, 'First part');
      await goes(page, 'Early Book', 'deep in the first');
      expect(errors).toEqual([]);
    });
  }
}

// a search is of the book in hand, whole: its chapters are counted by its spine, not by the page of the book before
test('an opening of a book finds a word of its last chapter searched for while its font is read, a book of one chapter opened before it', async ({ page }) => {
  const errors = await start(page);
  await importFiles(page, [epubFile(placesBook('Early Book'))], 1);
  await importFiles(page, [epubFile({ title: 'Short Book', author: 'Stability', rawChapters: chapters(1, 3) })], 2);
  await openBook(page, 'Short Book');
  await toLibrary(page);
  await timersDrained(page);
  const read = await waits['its font is read'](page);
  await card(page, 'Early Book').click();
  await read.held();
  await searchHit(page);
  await goes(page, 'Early Book', 'deep in the third');
  await read.letGo();
  await goes(page, 'Early Book', 'deep in the third');
  await noWayBack(page);
  expect(errors).toEqual([]);
});
// an annotation's own place in the book is said once its chapter's nodes are counted
test('an opening of a book says where in it its highlight is, listed while its font is read, a book of one chapter opened before it', async ({ page }) => {
  const errors = await start(page);
  await readTo(page, { 'Early Book': 'third' });
  await openBook(page, 'Early Book');
  await selectText(page, 0, 8);
  await selectionButton(page, 'Highlight').click();
  await toLibrary(page);
  await importFiles(page, [epubFile({ title: 'Short Book', author: 'Stability', rawChapters: chapters(1, 3) })], 2);
  await openBook(page, 'Short Book');
  await toLibrary(page);
  await timersDrained(page);
  const read = await waits['its font is read'](page);
  await card(page, 'Early Book').click();
  await read.held();
  await clickControl(page, 'Annotations');
  await expect(dialog(page, 'Annotations').locator('[id^=highlight-place]')).toHaveText(/^ · \d+%$/);
  await read.letGo();
  expect(errors).toEqual([]);
});

// a list of the book before is not one of the book opened, whose entries, pages and annotations its rows would lead to
for (const [name, list, row] of [
  ['the contents', page => clickControl(page, 'Contents'), page => contentsPanel(page).getByRole('button', { name: 'Third part', exact: true })],
  ['the print pages', async page => {
    await clickControl(page, 'Contents');
    await contentsPanel(page).getByRole('tab', { name: 'Pages' }).click();
  }, page => contentsPanel(page).getByRole('button', { name: '3', exact: true })],
  ['the bookmarks', async page => {
    await clickControl(page, 'Contents');
    await contentsPanel(page).getByRole('tab', { name: 'Bookmarks' }).click();
  }, page => contentsPanel(page).locator('[id^=bookmark-go]')],
  ['the annotations', page => clickControl(page, 'Annotations'), page => dialog(page, 'Annotations').locator('[id^=highlight-go]')],
]) {
  test(`an opening of another book closes ${name} of the book before, listed while its file was read`, async ({ page }) => {
    const errors = await start(page);
    await readTo(page, { 'Early Book': 'first', 'Later Book': 'second' });
    await openBook(page, 'Later Book');
    await bookmarkPage(page);
    await selectText(page, 0, 8);
    await selectionButton(page, 'Highlight').click();
    await toLibrary(page);
    await timersDrained(page);
    const read = await holdStored(page, 'file');
    await card(page, 'Early Book').click();
    await read.held();
    await list(page);
    await expect(row(page).first()).toBeVisible();
    await read.letGo();
    await pageShown(page);
    await expect(row(page)).toHaveCount(0);
    await goes(page, 'Early Book', 'deep in the first');
    expect(errors).toEqual([]);
  });
}

// its contents are read with its spine, after its annotations: none is listed until then, and its own as they are
for (const [kind, more, entry, lands] of [
  ['a book', {}, 'Third part', 'deep in the third'],
  ['a book that lists no contents', { toc: [] }, 'Chapter 3', { ch: 3, p: 1 }],
]) {
  test(`an opening of ${kind} lists its own contents, asked for on the page of another while its annotations are read`, async ({ page }) => {
    const errors = await start(page);
    await importFiles(page, [epubFile({ ...placesBook('Early Book'), ...more })], 1);
    await importFiles(page, [epubFile({ title: 'Short Book', author: 'Stability', rawChapters: chapters(1, 3) })], 2);
    await openBook(page, 'Short Book');
    await toLibrary(page);
    await timersDrained(page);
    const read = await holdStored(page, 'annotations');
    const loads = await waits['its font is read'](page);
    await card(page, 'Early Book').click();
    await read.held();
    await clickControl(page, 'Contents');
    await expect(contentsPanel(page).getByRole('button', { name: 'Close' })).toBeVisible();
    const rows = contentsPanel(page).getByRole('tabpanel', { name: 'Contents' }).locator('[id^=toc-row]');
    await expect(rows).toHaveCount(0);
    await expect(contentsPanel(page).getByRole('tab', { name: 'Pages' })).toBeHidden();
    await read.letGo();
    await loads.held();
    await expect(contentsPanel(page).getByRole('tab', { name: 'Pages' })).toBeVisible();
    await rows.filter({ hasText: entry }).last().click();
    await goes(page, 'Early Book', lands);
    await loads.letGo();
    await goes(page, 'Early Book', lands);
    expect(errors).toEqual([]);
  });
}
// its annotations are listed as they are read, by the names its contents then give their chapters
for (const [name, list, row, chapter, lands] of [
  ['bookmarks', async page => {
    await clickControl(page, 'Contents');
    await contentsPanel(page).getByRole('tab', { name: 'Bookmarks' }).click();
  }, page => contentsPanel(page).locator('[id^=bookmark-go]'), page => contentsPanel(page).locator('[id^=bookmark-title]'), 'deep in the third'],
  ['annotations', page => clickControl(page, 'Annotations'), page => dialog(page, 'Annotations').locator('[id^=highlight-go]'), page => dialog(page, 'Annotations').locator('[id^=annot-heading]'), { ch: 'Third', p: 1 }],
]) {
  test(`an opening of a book lists its own ${name}, asked for on the page of another while they are read`, async ({ page }) => {
    const errors = await start(page);
    await readTo(page, { 'Early Book': 'third', 'Later Book': 'second' });
    await openBook(page, 'Early Book');
    await bookmarkPage(page);
    await selectText(page, 0, 8);
    await selectionButton(page, 'Highlight').click();
    await toLibrary(page);
    await openBook(page, 'Later Book');
    await toLibrary(page);
    await timersDrained(page);
    const read = await holdStored(page, 'annotations');
    const loads = await waits['its font is read'](page);
    await card(page, 'Early Book').click();
    await read.held();
    await list(page);
    await expect(row(page)).toHaveCount(0);
    await read.letGo();
    await loads.held();
    await expect(row(page)).toHaveCount(1);
    await expect(chapter(page)).toHaveText(/^Third/);
    await expect(row(page)).toHaveText(/\d+%/);
    await row(page).click();
    await goes(page, 'Early Book', lands);
    await loads.letGo();
    await goes(page, 'Early Book', lands);
    expect(errors).toEqual([]);
  });
}
for (const [name, ask] of [
  ['a contents entry', page => jumpTo(page, 'Third part')],
  ['a print page', printPage],
  ['a search hit', searchHit],
]) for (const [read, part] of [['never read', null], ['read before', 'first']]) {
  test(`an opening of a book ${read} keeps ${name} asked for while its font is read, with no way back to the book before`, async ({ page }) => {
    const errors = await start(page);
    await readTo(page, { 'Early Book': part, 'Later Book': 'second' });
    const loads = await waits['its font is read'](page);
    await card(page, 'Early Book').click();
    await loads.held();
    await ask(page);
    await goes(page, 'Early Book', 'deep in the third');
    await loads.letGo();
    await goes(page, 'Early Book', 'deep in the third');
    await noWayBack(page);
    expect(await alertsSaid(page)).toEqual([]);
    expect(errors).toEqual([]);
  });
}

// while its file is read the book before is still the one in hand: what is asked for there is that book's, and over once the file is read
for (const [name, ask] of [
  ['a page turned', page => page.keyboard.press('ArrowRight')],
  ['a contents entry', page => jumpTo(page, 'Third part')],
  ['a search hit', searchHit],
]) {
  test(`an opening of another book shows it at its place, with no way back to the book before, ${name} asked for there while its file is read`, async ({ page }) => {
    const errors = await start(page);
    await readTo(page, { 'Early Book': 'first', 'Later Book': 'second' });
    const read = await holdStored(page, 'file');
    await card(page, 'Early Book').click();
    await read.held();
    await ask(page);
    await read.letGo();
    await pageShown(page);
    await goes(page, 'Early Book', 'deep in the first');
    await noWayBack(page);
    await expect(page.getByRole('toolbar', { name: 'Search results' }), 'the results of the search').toBeHidden();
    expect(await alertsSaid(page)).toEqual([]);
    expect(errors).toEqual([]);
  });
}
test('an opening of another book closes the note of the book before, opened while its file was read', async ({ page }) => {
  const errors = await start(page);
  await readTo(page, { 'Early Book': 'first', 'Later Book': 'second' });
  const read = await holdStored(page, 'file');
  await card(page, 'Early Book').click();
  await read.held();
  await linkOf(page, 'noted').click();
  await expect(dialog(page, 'Footnote')).toBeVisible();
  await read.letGo();
  await expect(dialog(page, 'Footnote')).toBeHidden();
  await goes(page, 'Early Book', 'deep in the first');
  expect(errors).toEqual([]);
});

test('an opening keeps the place it was going back to while its annotations are read', async ({ page }) => {
  const errors = await start(page);
  await readTo(page, { 'Later Book': 'second' });
  const read = await holdStored(page, 'annotations');
  await card(page, 'Later Book').click();
  await read.held();
  await page.keyboard.press('Home');
  await goes(page, 'Later Book', { ch: 'Second', p: 1 });
  await jumpTo(page, 'Third part');
  await goes(page, 'Later Book', 'deep in the third');
  await jumpBack(page).click();
  await goes(page, 'Later Book', { ch: 'Second', p: 1 });
  await read.letGo();
  await goes(page, 'Later Book', { ch: 'Second', p: 1 });
  expect(errors).toEqual([]);
});

// scrolled, a scroll by hand is a move as a page turned is
for (const [name, opened, lands] of [
  ['of the book in hand keeps', 'Later Book', false],
  ['of another book shows it at its place, not at', 'Early Book', true],
]) {
  test(`an opening ${name} a scroll by hand made while its annotations are read`, async ({ page }) => {
    const errors = await start(page);
    const { tops } = await readTo(page, { 'Early Book': 'first', 'Later Book': 'second' });
    await openBook(page, 'Later Book');
    await change(page, 'Page', sheet => group(sheet, 'Layout', 'Scroll'));
    await toLibrary(page);
    await timersDrained(page);
    const read = await holdStored(page, 'annotations');
    await card(page, opened).click();
    await read.held();
    await scrollListening(page);
    await bookPage(page).evaluate(doc => { doc.scrollTop = 0; });
    await page.evaluate(() => window.scrolled);
    await timersDrained(page);
    await read.letGo();
    if (lands) await topKept(page, opened, tops[opened]);
    else expect(await bookPage(page).evaluate(doc => doc.scrollTop)).toBe(0);
    expect(errors).toEqual([]);
  });
}

// the place a book was read to is written only from a page of its own
for (const [name, ask] of [
  ['a page turned', page => page.keyboard.press('ArrowRight')],
  ['the app put in the background', page => page.evaluate(() => { document.dispatchEvent(new Event('visibilitychange')); })],
]) {
  test(`an opening left for the library before its annotations were read keeps the place of its book, ${name} meanwhile`, async ({ page }) => {
    const errors = await start(page);
    await readTo(page, { 'Early Book': 'first', 'Later Book': 'second' });
    const read = await holdStored(page, 'annotations');
    await card(page, 'Early Book').click();
    await read.held();
    await ask(page);
    await toLibrary(page);
    await read.letGo();
    await openBook(page, 'Early Book');
    await goes(page, 'Early Book', 'deep in the first');
    expect(errors).toEqual([]);
  });
}

// a jump in the book before, its chapter's sheet still read as the file of the book opened is: its chapter is not laid out as that book's
test('an opening of another book shows it at its place, a jump in the book before ending after its file was read', async ({ page }) => {
  const errors = await start(page);
  await readTo(page, { 'Early Book': 'first', 'Later Book': 'first' });
  const loads = await holdTexts(page, ['Slow second']);
  const file = await holdStored(page, 'file');
  await card(page, 'Early Book').click();
  await file.held();
  await jumpTo(page, 'Second');
  await loads.held('Slow second');
  const read = await holdStored(page, 'annotations');
  await file.letGo();
  await read.held();
  await loads.letGo('Slow second');
  await page.keyboard.press('ArrowRight');
  await read.letGo();
  await pageShown(page);
  await goes(page, 'Early Book', 'deep in the first');
  expect(errors).toEqual([]);
});

// reader acts, settle: the node the place is kept by outlasts each layout made while the book opens
test('scrolled, a hand scroll within one screenful is the place each layout made while the app opens keeps', async ({ context, page }) => {
  const top = await handScrolledBook(context, page);
  const size = page.viewportSize();
  const next = await relaunch(page, 'quit');
  await expect(bookPage(next)).toBeVisible();
  await swapWindow(next, { width: size.width, height: size.height - 1 });
  expect(await topParagraph(next)).toBe(top);
  await swapWindow(next, { width: size.height, height: size.width });
  expect(await topParagraph(next)).toBe(top);
  await swapWindow(next, size);
  expect(await topParagraph(next)).toBe(top);
});

// the same hand scroll, and the book closed and opened again: the place kept
// is the paragraph at the top, whichever phone or desktop shape (#485)
test('scrolled, a hand scroll within one screenful is the place the book opens at again', async ({ page }) => {
  await page.clock.install();
  await page.goto('/');
  await importFiles(page, [epubFile(paged)], 1);
  await openBook(page, paged.title);
  await change(page, 'Page', sheet => group(sheet, 'Layout', 'Scroll'));
  await scrollListening(page);
  await bookPage(page).evaluate(doc => { doc.scrollTop = doc.clientHeight; });
  await scrollRested(page);
  const first = await topParagraph(page);
  // the layout's own records (counts, fonts) have ended, so only the hand scroll can record the place (#664)
  await settled(page);
  await scrollListening(page);
  await bookPage(page).evaluate(doc => {
    const start = doc.scrollTop;
    const firstTop = () => { const c = doc.getBoundingClientRect(); for (const e of doc.querySelectorAll('p')) { const r = e.getClientRects()[0]; if (r && r.top >= c.top - 2 && r.top < c.bottom) return e; } return null; };
    const was = firstTop();
    while (doc.scrollTop - start < doc.clientHeight * 0.45 && firstTop() === was) doc.scrollTop += 10;
  });
  await scrollRested(page);
  const top = await topParagraph(page);
  expect(top).toBeTruthy();
  expect(top).not.toBe(first);
  await toLibrary(page);
  // openBook waits for a page count, which a scrolled chapter does not show
  await card(page, paged.title).click();
  await expect(bookPage(page)).toBeVisible();
  await expect.poll(() => topParagraph(page)).toBe(top);
});

// checked after the debounced relayout has run (swapWindow), not before it (#484)
test('a vertical book keeps its paragraph across a window swap', async ({ page }) => {
  await page.clock.install();
  await page.goto('/');
  const size = page.viewportSize();
  await readFar(page, vertical);
  const top = await middleParagraph(page);
  await swapWindow(page, { width: size.height, height: size.width });
  await expect.poll(() => onScreen(page, top)).toBe(true);
  await swapWindow(page, size);
  await expect.poll(() => onScreen(page, top)).toBe(true);
});

test('a fixed-layout book keeps its page across a window swap', async ({ page }) => {
  await page.goto('/');
  const size = page.viewportSize();
  await readFixed(page, fixedLayoutBook('Fixed Stable', 6));
  await page.keyboard.press('ArrowRight');
  await page.keyboard.press('ArrowRight');
  const before = await fixedPlace(page);
  await page.setViewportSize({ width: size.height, height: size.width });
  // a turned phone is wider than tall, so the page may be shown in a
  // spread: it is kept when it is one of the pages shown
  const keeps = async () => {
    const now = await fixedPlace(page);
    return now.t === before.t && now.p <= before.p && before.p <= (now.last ?? now.p);
  };
  await expect.poll(keeps).toBe(true);
  await page.setViewportSize(size);
  await expect.poll(keeps).toBe(true);
});

for (const [name, apply] of Object.entries(changes)) {
  test(`killed after changing the ${name}, the app opens at the same paragraph`, async ({ context, page }) => {
    await launch(context, page);
    await readFar(page, paged);
    await change(page, tabOf[name], apply);
    await expect.poll(() => middleParagraph(page)).toBeTruthy();
    const top = await middleParagraph(page);
    // let the place be kept (it is written as it settles)
    await rested(page);
    const next = await relaunch(page, 'killed');
    await expect(bookPage(next)).toBeVisible();
    await expect.poll(() => onScreen(next, top)).toBe(true);
  });
}

test('killed after a window swap, the app opens at the same paragraph', async ({ context, page }) => {
  await launch(context, page);
  const size = page.viewportSize();
  await readFar(page, paged);
  const top = await middleParagraph(page);
  await page.setViewportSize({ width: size.height, height: size.width });
  await expect.poll(() => onScreen(page, top)).toBe(true);
  await rested(page);
  const next = await relaunch(page, 'killed');
  await next.setViewportSize({ width: size.height, height: size.width });
  await expect(bookPage(next)).toBeVisible();
  await expect.poll(() => onScreen(next, top)).toBe(true);
});

// After an app update: a book kept by an older Quire's whole-library
// record (QLB1 to QLB6) is converted to records and opens at the chapter,
// page and anchor it was left at
for (let version = 1; version <= 6; version++) {
  for (const by of ['page', 'anchor']) {
    test(`a book converted from QLB${version} opens at its stored ${by}`, async ({ page }) => {
      await page.clock.install();
      await page.goto('/');
      const opts = { title: 'Legacy Place', author: 'Stability', rawChapters: chapters(5, 40), toc: [1, 2, 3, 4, 5].map(k => ({ label: `Chapter ${k}`, href: `chapter${k}.xhtml` })) };
      await importFiles(page, [epubFile(opts)], 1);
      await openBook(page, opts.title);
      // on to the fourth chapter, and two pages into it
      while ((await chapterShown(page)) < 4) await nextChapter(page);
      for (let k = 0; k < 2; k++) {
        const before = await place(page);
        await page.keyboard.press('ArrowRight');
        await expect.poll(async () => JSON.stringify(await place(page))).not.toBe(JSON.stringify(before));
      }
      await rested(page);
      const at = await place(page);
      const top = await middleParagraph(page);
      const node = await bookPage(page).evaluate((doc, top) => {
        const e = [...doc.querySelectorAll('p')].find(p => p.textContent.startsWith(top));
        return Number((e.firstElementChild || e).id.slice(1));
      }, top);
      await toLibrary(page);
      const key = Object.keys(await store(page)).find(k => k.startsWith('library/book/'));
      const id = key.slice('library/book/'.length);
      const idHigh = parseInt(id.slice(0, 7), 16), idLow = parseInt(id.slice(7), 16);
      const stored = by === 'page'
        ? { chapter: 3, chapters: 5, page: at.p - 1, pages: at.t, anchor: -1 }
        : { chapter: 3, chapters: 5, page: 0, pages: 0, anchor: node };
      await syncEnded(page);
      await forgetRecords(page);
      await put(page, 'lib', [...legacyLibrary(version, [], [{ idHigh, idLow, title: opts.title, author: opts.author, ...stored }])]);
      await reloadSettled(page);
      await openBook(page, opts.title);
      await expect.poll(async () => (await place(page)).ch).toBe(at.ch);
      await expect.poll(() => onScreen(page, top)).toBe(true);
    });
  }
}
