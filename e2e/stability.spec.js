// The place is a content node, not a page (#412): whatever changes how
// the chapter is laid out (the theme, the font, the margins, the columns,
// the spacings, the window) leaves the paragraph the reader was at on
// the page shown, in every reading mode, several changes in a row end on
// the same paragraph, and an app killed after each opens at it.

import { test, expect, onAndroid } from './fixtures.js';
import { start, clickControl, dialog, epubFile, importFiles, openBook, pageShown, card, placeChanged, toLibrary, bookPage, place, chapters, openReadingSettings, readingSettings, fixedLayoutBook, readFixed, fixedPlace, japaneseChapters, clockNow, pauseClock, marks, selectText, selectionButton, showChrome, rawMouse, jumpBack, alertsKept, control, cards } from './helpers.js';
import { launch, relaunch, rested, settled, chapterShown, nextChapter } from './relaunch.js';
import { styledLong } from './book-css-books.js';
import { legacyLibrary, store, put, forgetRecords, syncEnded, reloadSettled } from './legacy-library.js';
import { markerFont } from './font-books.js';
import { bookmarkPage } from './replace-steps.js';
import { holdDamaged, holdStored, holdTexts, markedSheet, timersDrained, writesDone } from './quiet.js';
import { onScreen, change, group, row, slider, changes, scrollListening, part, jumpTo, sheetBook } from './stability-steps.js';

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

// quire#1573, keyword: load-superseded: the opening of a book is a load like a jump's. A jump to a chapter that cannot be read, kept (a Contents entry),
// made while the opening's first chapter is read, takes the opening's place and fails with nothing of the book in the page: the opening ends as its
// own failure does, in the library, not as one a later jump took the place of. The opening's read is held until the jump has failed
test('a jump to a chapter that cannot be read, made while a book opens, takes the reader to the library as the opening failing does', async ({ page }) => {
  const errors = await start(page);
  const [first, second, third] = chapters(3, 40);
  const opts = {
    title: 'Opening Overtaken', author: 'Stability', storeChapters: false,
    rawChapters: [{ body: part('slow', 'Slow first') + first.body }, second, third], damagedChapters: [3],
    toc: ['First', 'Second', 'Third'].map((label, k) => ({ label, href: `chapter${k + 1}.xhtml` })),
  };
  await importFiles(page, [epubFile(opts)], 1);
  await timersDrained(page);
  await alertsKept(page);
  const loads = await holdTexts(page, ['Slow first']);
  await card(page, opts.title).click();
  await loads.held('Slow first');
  await clickControl(page, 'Contents');
  await dialog(page, 'Contents').getByRole('tabpanel', { name: 'Contents' }).getByRole('button', { name: 'Third', exact: true }).click();
  await expect.poll(() => page.evaluate(() => window.saidAlerts.length)).toBeGreaterThan(0);
  await loads.letGo('Slow first');
  await expect(cards(page).first()).toBeVisible();
  await expect(control(page, 'Previous page')).toBeHidden();
  expect((await page.evaluate(() => window.saidAlerts)).join(), 'the chapter that could not be read is named').toContain('Chapter 3');
  expect(errors).toEqual([]);
});

// the other order: the opening's read ends while the failing jump's is still under way (its damaged data held until the browser's refusal is
// let go), so the opening ends first and the jump's failure is the last word on a page that is no book's
test('a jump to a chapter that cannot be read, still read when the book\'s opening ends, takes the reader to the library once it fails', async ({ page }) => {
  await page.addInitScript(() => {
    const Real = window.DecompressionStream;
    window.damaged = { held: 0 };
    const gate = new Promise(resolve => { window.damaged.release = resolve; });
    window.DecompressionStream = function (format) {
      const real = new Real(format);
      const reader = real.readable.getReader();
      const readable = new ReadableStream({ async pull(controller) {
        const { done, value } = await reader.read().catch(async error => {
          window.damaged.held++;
          await gate;
          throw error;
        });
        if (done) controller.close();
        else controller.enqueue(value);
      } });
      return { writable: real.writable, readable };
    };
  });
  const errors = await start(page);
  const [first, second, third] = chapters(3, 40);
  const opts = {
    title: 'Opening Ends First', author: 'Stability', storeChapters: false,
    rawChapters: [{ body: part('slow', 'Slow first') + first.body }, second, third], damagedChapters: [3],
    toc: ['First', 'Second', 'Third'].map((label, k) => ({ label, href: `chapter${k + 1}.xhtml` })),
  };
  await importFiles(page, [epubFile(opts)], 1);
  await timersDrained(page);
  await alertsKept(page);
  const loads = await holdTexts(page, ['Slow first']);
  await card(page, opts.title).click();
  await loads.held('Slow first');
  await clickControl(page, 'Contents');
  await dialog(page, 'Contents').getByRole('tabpanel', { name: 'Contents' }).getByRole('button', { name: 'Third', exact: true }).click();
  await expect.poll(() => page.evaluate(() => window.damaged.held)).toBe(1);
  // letGo answers once the opening's read has been delivered and its chain has ended, the jump's damaged data still held: the opening ends first
  await loads.letGo('Slow first');
  await page.evaluate(() => window.damaged.release());
  await expect(cards(page).first()).toBeVisible();
  await expect(control(page, 'Previous page')).toBeHidden();
  expect((await page.evaluate(() => window.saidAlerts)).join(), 'the chapter that could not be read is named').toContain('Chapter 3');
  expect(errors).toEqual([]);
});

// quire#1570, keyword: load-superseded: what the reader did while the style sheet of a jump's chapter was read is kept when a later jump fails
/** The damaged book opened, with every text of the banner kept from then on */
async function openDamaged(page, title = 'Handed Back', total = 1, tail = 0) {
  await start(page);
  const opts = { ...sheetBook(title), damagedChapters: [3] };
  opts.rawChapters[1].body += Array.from({ length: tail }, (_, k) => `<p>Tail ${k}.</p>`).join('');
  await importFiles(page, [epubFile(opts)], total);
  await openBook(page, opts.title);
  await timersDrained(page);
  await alertsKept(page);
}
const failureSaid = page => expect.poll(async () => (await page.evaluate(() => window.saidAlerts)).join()).toContain('Chapter 3 of this book could not be read');

for (const label of ['Third', 'Third part']) {
  for (const failsFirst of [true, false]) {
    test(`a search hit whose chapter's style sheet is read while a jump to ${label} fails is marked, the ${failsFirst ? 'failure' : 'sheet'} first`, async ({ page }) => {
      await openDamaged(page);
      await page.keyboard.press('/');
      const search = dialog(page, 'Search in book');
      const field = search.getByRole('searchbox', { name: 'Search in book' });
      await field.fill('deep in the second');
      await expect(search.getByRole('status')).toContainText('1 result');
      await page.evaluate(holdDamaged);
      const loads = await holdTexts(page, ['Slow second']);
      await field.press('Enter');
      await loads.held('Slow second');
      await jumpTo(page, label);
      await expect.poll(() => page.evaluate(() => window.damaged.held)).toBe(1);
      const fail = async () => {
        await page.evaluate(() => window.damaged.release());
        await failureSaid(page);
      };
      if (failsFirst) await fail();
      await loads.letGo('Slow second');
      if (!failsFirst) await fail();
      await timersDrained(page);
      expect(await onScreen(page, 'Deep in the second'), 'the page of the hit').toBe(true);
      expect(await marks(page), 'the hit marked').toEqual({ size: 1, text: 'Deep in the second' });
    });
  }
}

/** A jump to the second chapter's part, its style sheet held, and a jump to later (none for null) that failed meanwhile */
async function overtakenByFailure(page, later) {
  const loads = await holdTexts(page, ['Slow second']);
  await jumpTo(page, 'Second part');
  await loads.held('Slow second');
  if (later) {
    await jumpTo(page, later);
    await failureSaid(page);
  }
  return loads;
}
for (const label of ['Third', 'Third part']) {
  test(`a page turned while the style sheet of a jump's chapter is read is the same whether or not a jump to ${label} failed before the turn`, async ({ page }) => {
    const turnedAfter = async later => {
      const loads = await overtakenByFailure(page, later);
      await page.keyboard.press('ArrowRight');
      await loads.letGo('Slow second');
      return place(page);
    };
    await openDamaged(page, 'Turned Alone', 1);
    const alone = await turnedAfter(null);
    expect(await onScreen(page, 'Deep in the second'), 'the page after the part').toBe(false);
    await toLibrary(page);
    await writesDone(page);
    await openDamaged(page, 'Turned After Damage', 2);
    expect(await turnedAfter(label)).toEqual(alone);
  });
}

for (const label of ['Third', 'Third part']) {
  for (const [length, tail] of [['short', 0], ['long', 6000]]) {
    test(`the type's size changed after a jump to ${label} failed, while the style sheet of a ${length} chapter jumped to is read, keeps the part jumped to on the page`, async ({ page }) => {
      await openDamaged(page, 'Sized After Damage', 1, tail);
      const loads = await overtakenByFailure(page, label);
      await change(page, 'Look', sheet => slider(sheet, 'Size', 26));
      await loads.letGo('Slow second');
      expect((await place(page)).ch).toBe('Second');
      expect(await onScreen(page, 'Deep in the second'), 'the part jumped to').toBe(true);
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
