// The place is a content node, not a page (#412): whatever changes how
// the chapter is laid out (the theme, the font, the margins, the columns,
// the spacings, the window) leaves the paragraph the reader was at on
// the page shown, in every reading mode, several changes in a row end on
// the same paragraph, and an app killed after each opens at it.

import { test, expect } from './fixtures.js';
import {
  epubFile, importFiles, openBook, card, placeChanged, toLibrary, bookPage, place, chapters, openReadingSettings, readingSettings, fixedLayoutBook, readFixed, fixedPlace, japaneseChapters,
} from './helpers.js';
import { launch, relaunch, rested, settled, chapterShown, nextChapter } from './relaunch.js';
import { styledLong } from './book-css-books.js';
import { legacyLibrary, store, put, forgetRecords, syncEnded, reloadSettled } from './legacy-library.js';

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
  theme: sheet => group(sheet, 'Theme', 'Dark'),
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
async function swapWindow(page, size, probe = async () => {}) { // quire#1327-probe (the probe argument)
  // listening before the window changes, so the resize is never missed
  await page.evaluate(() => { window.resized = new Promise(done => window.addEventListener('resize', () => done(), { once: true })); });
  await page.setViewportSize(size);
  await page.evaluate(() => window.resized);
  await probe('resized'); // quire#1327-probe
  await page.clock.runFor(250);
  await probe('relaid'); // quire#1327-probe
}

// quire#1327-probe: temporary measurement of the scrolled window swap (quire#1327), removed in the fix commit. Every line of it
// carries the marker; a snapshot is the page's scroll, the anchor nodes 67 and 69 and their neighbours, the content box, the
// computed styles that set a line's height, every content node's height, the style elements and the fonts loaded
async function probeInstall1327(page, top) { // quire#1327-probe
  await page.evaluate(top => { // quire#1327-probe
    const doc = document.getElementById('page'); // quire#1327-probe
    const tenth = v => Math.round(v * 10) / 10; // quire#1327-probe
    const q = window.__q1327 = { top, events: [], snaps: 0 }; // quire#1327-probe
    q.snap = (step, full) => { // quire#1327-probe
      const dr = doc.getBoundingClientRect(); // quire#1327-probe
      const y = e => tenth(e.getBoundingClientRect().top - dr.top + doc.scrollTop); // quire#1327-probe
      const id = n => 'c' + String(n).padStart(3, '0'); // quire#1327-probe
      const node = n => { const e = document.getElementById(id(n)); return e ? [n, e.offsetTop, e.offsetHeight, y(e), tenth(e.getBoundingClientRect().height)] : [n, 'missing']; }; // quire#1327-probe
      const c67 = document.getElementById('c067'); // quire#1327-probe
      const box = c67 && c67.parentElement; // quire#1327-probe
      const cs = c67 ? getComputedStyle(c67) : null; // quire#1327-probe
      const ps = getComputedStyle(doc); // quire#1327-probe
      const all = [...doc.querySelectorAll('[id]')].filter(e => /^c\d+$/.test(e.id)); // quire#1327-probe
      const kept = [...doc.querySelectorAll('p')].find(e => e.textContent.startsWith(q.top || '\u0000')); // quire#1327-probe
      const keptNode = kept && kept.closest('[id^="c"]'); // quire#1327-probe
      const s = { step, now: tenth(performance.now()), win: [innerWidth, innerHeight], client: [doc.clientWidth, doc.clientHeight], scrollTop: doc.scrollTop, scrollHeight: doc.scrollHeight, // quire#1327-probe
        nodes_n_offsetTop_offsetHeight_y_h: [64, 65, 66, 67, 68, 69, 70, 71, 72].map(node), // quire#1327-probe
        kept: kept ? [keptNode && keptNode.id, y(kept), tenth(kept.getBoundingClientRect().height)] : null, // quire#1327-probe
        box: box ? [box.id, box.className, box.offsetTop, box.offsetHeight, box.scrollHeight, getComputedStyle(box).paddingTop, getComputedStyle(box).marginTop] : null, // quire#1327-probe
        c67style: cs ? [cs.fontFamily, cs.fontSize, cs.lineHeight, cs.marginTop, cs.marginBottom, cs.paddingTop, cs.overflowAnchor, cs.display] : null, // quire#1327-probe
        pagestyle: [ps.fontFamily, ps.fontSize, ps.lineHeight, ps.paddingTop, ps.paddingBottom, ps.overflowAnchor, ps.columnCount, ps.columnWidth, ps.height], // quire#1327-probe
        count: all.length, first: all.length ? [all[0].id, y(all[0])] : null, heights: all.map(e => tenth(e.getBoundingClientRect().height)) }; // quire#1327-probe
      if (full) { // quire#1327-probe
        s.styles = [...document.querySelectorAll('style')].map(e => `${e.id}:${e.sheet ? e.sheet.cssRules.length : -1}:${e.textContent.length}`); // quire#1327-probe
        s.root = [...document.getElementById('bats-root').children].map(e => e.tagName.toLowerCase() + '#' + e.id); // quire#1327-probe
        s.fonts = [...document.fonts].filter(f => f.status === 'loaded').map(f => `${f.family}/${f.weight}/${f.style}`); // quire#1327-probe
        s.htmlstyle = [getComputedStyle(document.documentElement).fontSize, getComputedStyle(document.body).fontSize, getComputedStyle(document.body).lineHeight]; // quire#1327-probe
      } // quire#1327-probe
      return s; // quire#1327-probe
    }; // quire#1327-probe
    // the resize event reads no layout (a read would lay the page out before the browser does); a scroll event, sent after the layout, snaps it // quire#1327-probe
    window.addEventListener('resize', e => q.events.push({ type: 'resize', now: tenth(performance.now()), stamp: tenth(e.timeStamp) })); // quire#1327-probe
    doc.addEventListener('scroll', e => { // quire#1327-probe
      q.events.push({ type: 'scroll', now: tenth(performance.now()), stamp: tenth(e.timeStamp), scrollTop: doc.scrollTop }); // quire#1327-probe
      if (q.snaps < 6) { q.snaps += 1; q.events.push(q.snap('scroll-event', false)); } // quire#1327-probe
    }); // quire#1327-probe
  }, top); // quire#1327-probe
} // quire#1327-probe

async function probe1327(page, step) { // quire#1327-probe
  const out = await page.evaluate(step => { const q = window.__q1327; const s = q.snap(step, step === 'before' || step === 'relaid'); const events = q.events.splice(0); return { s, events }; }, step); // quire#1327-probe
  for (const e of out.events) console.log(`quire#1327-probe ${step} event ${JSON.stringify(e)}`); // quire#1327-probe
  console.log(`quire#1327-probe ${step} snap ${JSON.stringify(out.s)}`); // quire#1327-probe
} // quire#1327-probe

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
  await probeInstall1327(page, top); // quire#1327-probe
  await probe1327(page, 'before'); // quire#1327-probe
  await swapWindow(page, { width: size.height, height: size.width }, step => probe1327(page, step)); // quire#1327-probe (was: no probe argument)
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
