// A highlight in a text node of 64 KiB or more (#470). Such a text is drawn as
// pieces (class run, one content node each), cut by _text_cut after the last
// white space in a piece's last 512 bytes. A highlight is stored as a content
// node and a UTF-16 offset in that node's text, so it is stored against the
// piece it was made on, and the cut is a function of the text alone: render,
// search and read-aloud cut it alike. These tests make highlights at the end of
// a piece, at the start of the next, across a cut and in a third piece, in the
// three arrangements (pages, scrolled, two columns), and require the page to
// paint exactly the text that was selected after the chapter is shown again,
// after a backup is restored on another device and after a sync. The words
// carry accents and an emoji (two UTF-16 units, four bytes), so a byte offset
// taken for a unit one would move a mark.
//
// Decided (issue 470) by what the stored offset is relative to: the piece's
// text, in UTF-16 units (bridge's get_selection_range gives offsets into the
// text of the element with the id, which is the piece), so a stored place is
// exact for the cut it was made with. A cut is part of the format of a
// stored place, so it is not changed without a version of the record: the
// last test restores places stored by the build that made these cuts (GOLDEN,
// with the words each selected) and they must paint those words, so a changed
// cut fails here and not in a reader's book.

import { test, expect } from './fixtures.js';
import { writeFileSync } from 'node:fs';
import {
  start, epubFile, importFiles, card, toLibrary, reload, bookPage, dialog, marks, selectionButton,
  librarySettings, settingsButton, restoreInput, exportedBackup, openReadingSettings, readingSettings, indicator, control, pauseClock,
} from './helpers.js';
import { timersDrained } from './quiet.js';
import { held } from './budget-wait.js';
import { whileHeld } from './event-order.js';
import { stores, NOON, minutesLater, hiddenSync, unexpected, painted, clockFixed } from './sync-devices.js';

const MODES = ['pages', 'scrolled', 'columns'];
const WORDS = 36000;

/** Word i: w and five digits, with an accent or an emoji after most */
const word = i => `w${String(i).padStart(5, '0')}${['é', '😀', '', 'ü✓'][i % 4]}`;
const giantText = () => Array.from({ length: WORDS }, (_, i) => word(i)).join(' ');

const giantBook = {
  title: 'Giant Text', author: 'Cuts', storeChapters: false,
  rawChapters: [{ body: `<h1>Giant chapter</h1><p>${giantText()}</p><p>Closing paragraph.</p>` }],
  toc: [{ label: 'Chapter 1', href: 'chapter1.xhtml' }],
};

async function arrange(page, mode) {
  await openReadingSettings(page, 'Page');
  if (mode === 'pages') {
    await readingSettings(page).getByRole('group', { name: 'Pages on screen' }).getByRole('button', { name: 'One', exact: true }).click();
  } else if (mode === 'scrolled') {
    await readingSettings(page).getByRole('group', { name: 'Layout' }).getByRole('button', { name: 'Scroll', exact: true }).click();
  } else {
    await readingSettings(page).getByRole('group', { name: 'Pages on screen' }).getByRole('button', { name: 'Two', exact: true }).click();
  }
  await page.keyboard.press('Escape');
  await following()(page.locator('#typography-panel')).toHaveAttribute('data-hide', '1');
  await following()(readingSettings(page)).toBeHidden();
  await following().poll(() => indicator(page).textContent()).toMatch(mode === 'scrolled' ? /% of chapter/ : mode === 'columns' ? /pages 1–2 of/ : / page 1 of/);
}

/** A book opened from the library, whatever the arrangement (scrolled, the
    indicator counts a chapter in percent, not pages) */
async function openBook(page, title) {
  await card(page, title).click();
  await expect(bookPage(page)).toBeVisible();
  await expect(indicator(page)).toContainText(/ page \d|pages \d|% of chapter/);
}

/** The assertions after a layout end when the page is in their state, the test's budget their only limit (keyword: layout work) */
const following = () => expect.configure({ timeout: 0 });
const searchPanel = page => dialog(page, 'Search in book');
const searchBar = page => page.getByRole('toolbar', { name: 'Search results' });

/** Brings the word onto the page: searched for, and gone to */
async function goTo(page, target) {
  await page.keyboard.press('/');
  const box = searchPanel(page).getByRole('searchbox', { name: 'Search in book' });
  await following()(box).toBeFocused();
  await box.fill(target);
  await following()(searchPanel(page).getByRole('status')).toHaveText('1 result');
  await searchPanel(page).getByRole('region', { name: 'Results' }).getByRole('button').first().click();
  await following()(searchPanel(page)).toBeHidden();
  await following().poll(async () => (await marks(page)).size).toBe(expectedMarks.count + 1);
  await searchBar(page).getByRole('button', { name: 'Close search' }).click();
  await following()(searchBar(page)).toBeHidden();
  // the search's own mark is gone, so the marks left are highlights
  await following().poll(async () => (await marks(page)).size).toBe(await expectedMarks.count);
}
const expectedMarks = { count: 0 };

/** Selects from the start of the number first to the end of the number last;
    the text selected, as the page's Range gives it */
async function selectWords(page, first, last) {
  return page.evaluate(([from, to]) => {
    const owner = document.querySelector('[role=document][aria-label=Page] p');
    const find = target => {
      const walker = document.createTreeWalker(owner, NodeFilter.SHOW_TEXT);
      for (let t = walker.nextNode(); t; t = walker.nextNode()) {
        const at = t.data.indexOf(target);
        if (at >= 0) return [t, at];
      }
      throw new Error(`${target} is not in the paragraph`);
    };
    const [startNode, startAt] = find(from);
    const [endNode, endAt] = find(to);
    const range = document.createRange();
    range.setStart(startNode, startAt);
    range.setEnd(endNode, endAt + to.length);
    const selection = getSelection();
    selection.removeAllRanges();
    selection.addRange(range);
    return range.toString();
  }, [first, last]);
}

/** The first and last numbers of each piece of the giant paragraph, and how many pieces */
async function pieces(page) {
  return page.evaluate(() => {
    const owner = document.querySelector('[role=document][aria-label=Page] p');
    return [...owner.querySelectorAll(':scope > .run')].map(run => {
      const numbers = run.textContent.match(/w\d{5}/g);
      return { first: numbers.slice(0, 3), last: numbers.slice(-3), bytes: new TextEncoder().encode(run.textContent).length };
    });
  });
}

/** The highlights the test makes, from the cuts the page has */
function targets(cuts) {
  const [a, b, c] = cuts;
  return [
    { name: 'the end of the first piece', from: a.last[1], to: a.last[2] },
    { name: 'the start of the second piece', from: b.first[0], to: b.first[1] },
    { name: 'across the second cut', from: b.last[1], to: c.first[1] },
    { name: 'inside the third piece', from: c.first[2], to: 'w' + String(Number(c.first[2].slice(1)) + 3).padStart(5, '0') },
  ];
}

async function highlightAll(page, cuts) {
  const quotes = [];
  expectedMarks.count = 0;
  const rounds = targets(cuts);
  for (const target of rounds) {
    await goTo(page, target.from);
    quotes.push(await selectWords(page, target.from, target.to));
    await following()(selectionButton(page, 'Highlight')).toBeVisible();
    await selectionButton(page, 'Highlight').click();
    expectedMarks.count++;
    await following().poll(async () => (await marks(page)).size).toBe(expectedMarks.count);
  }
  return quotes;
}

/** What is painted, as the texts of the ranges, sorted */
const paintedTexts = async page => (await painted(page)).map(line => line.replace(/^[^:]*: /, '')).sort();

async function expectPainted(page, quotes) {
  await following().poll(() => paintedTexts(page)).toEqual([...quotes].sort());
}

const restoredDialog = page => dialog(page, 'Backup restored');

/** The places four highlights were stored at by the build that cut this text
    into the pieces below (content node and UTF-16 offset in that piece's text),
    with the words each selected: at the end of the first piece (node 8), at the
    start of the second (node 9), across the cut of the second and the third
    (nodes 9 and 10) and inside the third. A cut that moves would paint other
    words from these places, and this test would fail before a reader's book
    did (a highlight made before the change would move: #470). */
const GOLDEN = [
  { node: 8, offset: 55431, endNode: 8, endOffset: 55446, text: 'w06719ü✓ w06720' },
  { node: 9, offset: 0, endNode: 9, endOffset: 15, text: 'w06721😀 w06722' },
  { node: 9, offset: 55432, endNode: 10, endOffset: 13, text: 'w13440é w13441😀 w13442 w13443' },
  { node: 10, offset: 16, endNode: 10, endOffset: 46, text: 'w13444é w13445😀 w13446 w13447' },
];

/** The giant text opened with the rest of its chapter's build held by the paused page clock, its first page shown meanwhile (keyword: layout work) */
async function openedHeld(page) {
  await pauseClock(page);
  const build = held();
  await whileHeld('the giant text\'s first page shown while the rest of its chapter was held', () => openBook(page, 'Giant Text'),
    { promise: build.promise, release: async () => { await page.clock.resume(); build.release(); } });
}

/** The giant text imported and opened (keyword: layout work) */
async function openedGiant(page) {
  const file = epubFile(giantBook);
  await importFiles(page, [file], 1);
  await page.clock.install();
  await openedHeld(page);
  return file;
}

/** Two devices of one WebDAV store with the giant text, opened on the first (keyword: layout work) */
async function giantDevices(browser) {
  const store = stores.webdav;
  const server = store.make();
  const a = await store.device(browser, server, NOON);
  const b = await store.device(browser, server, minutesLater(NOON, 1));
  const file = epubFile(giantBook);
  for (const d of [a, b]) {
    await importFiles(d.page, [file], 1);
    await store.join(d, server);
  }
  await openedHeld(a.page);
  await clockFixed(a.page, a.time);
  return { store, server, a, b };
}

for (const mode of MODES) {
  // Area: "a page that was slow, not frozen" (e2e.md). Failures: 2026-10-14 (the runner looked about twice as slow) and 2026-10-15 (a different signature, the bars never came up, "Previous page" not visible in 15 s); a red here is read from runner-load.json and page-timing.json in the e2e-stall-captures artifact (#715, #749). Analysis: quire#600 (follow-up quire#604).
  test(`${mode}: highlights at, across and after the cuts of a text over 64 KiB paint their own text, after a reload and a restored backup`, async ({ browser, page }, testInfo) => {
    // #600: a runner twice as slow took 71 s where the test takes 24 s; its waits end on the page (keyword: layout work)
    const errors = await start(page);
    const file = await openedGiant(page);
    await arrange(page, mode);
    const cuts = await pieces(page);
    // three pieces or more, each under 64 KiB and cut where white space is
    expect(cuts.length).toBeGreaterThanOrEqual(3);
    for (const cut of cuts) expect(cut.bytes).toBeLessThan(65536);
    const quotes = await highlightAll(page, cuts);
    expect(quotes[2]).toContain(cuts[1].last[2]);
    await expectPainted(page, quotes);

    // the chapter shown again
    await toLibrary(page);
    await reload(page);
    await openBook(page, 'Giant Text');
    await expectPainted(page, quotes);

    // the backup restored on a device that has the book
    await toLibrary(page);
    await librarySettings(page);
    const backup = await exportedBackup(page);
    await settingsButton(page, 'Back').click();
    const path = testInfo.outputPath('giant-backup.json');
    writeFileSync(path, backup);
    const other = await browser.newContext({ viewport: page.viewportSize() });
    const second = await other.newPage();
    const secondErrors = await start(second);
    await importFiles(second, [file], 1);
    await librarySettings(second);
    await restoreInput(second).setInputFiles([path]);
    await expect(restoredDialog(second)).toBeVisible();
    await restoredDialog(second).getByRole('button').first().click();
    await openBook(second, 'Giant Text');
    // the backup holds the arrangement too
    await expect.poll(() => indicator(second).textContent()).toMatch(mode === 'scrolled' ? /% of chapter/ : mode === 'columns' ? /pages 1–2 of/ : / page 1 of/);
    await expectPainted(second, quotes);
    await other.close();
    expect(errors).toEqual([]);
    expect(secondErrors).toEqual([]);
  });

  test(`${mode}: highlights at, across and after the cuts of a text over 64 KiB are painted as made on the other device after a sync`, async ({ browser }) => {
    const { store, server, a, b } = await giantDevices(browser);
    await arrange(a.page, mode);
    const cuts = await pieces(a.page);
    const quotes = await highlightAll(a.page, cuts);
    await hiddenSync(store, server, a);
    await openBook(b.page, 'Giant Text');
    await arrange(b.page, mode);
    await hiddenSync(store, server, b);
    await expectPainted(b.page, quotes);
    // and opened again from the library
    await toLibrary(b.page);
    await openBook(b.page, 'Giant Text');
    await expectPainted(b.page, quotes);
    expect(unexpected(a)).toEqual([]);
    expect(unexpected(b)).toEqual([]);
    await a.context.close();
    await b.context.close();
  });
}

test('places stored by the build that made the cuts paint the same words now', async ({ page }, testInfo) => {
  const errors = await start(page);
  const file = epubFile(giantBook);
  await importFiles(page, [file], 1);
  await librarySettings(page);
  const backup = JSON.parse(await exportedBackup(page));
  await settingsButton(page, 'Back').click();
  const [kept] = backup.books;
  // as a version before ids wrote them, so each is given its id from what it holds
  kept.annotations = GOLDEN.map(place => ({ kind: 'highlight', style: 'yellow', chapter: 0, page: 0, time: kept.added, note: '', ...place }));
  const path = testInfo.outputPath('golden-backup.json');
  writeFileSync(path, JSON.stringify(backup));
  await librarySettings(page);
  await restoreInput(page).setInputFiles([path]);
  await expect(restoredDialog(page)).toBeVisible();
  await restoredDialog(page).getByRole('button').first().click();
  await openBook(page, 'Giant Text');
  await expectPainted(page, GOLDEN.map(place => place.text));
  expect(errors).toEqual([]);
});


// A reader's action on the giant text is answered while a build of the whole chapter is held open, then the hold is shown live (keyword: layout-held)
test('a search, a go to, a close, a selection, a Highlight click and Back to library on the giant text are answered while a build of the chapter is held (quire#1507)', async ({ page }) => {
  let release;
  const released = new Promise(resolve => { release = resolve; });
  let held = 0;
  await page.context().route('**/quire-1507-held-layout', async route => {
    held++;
    await released;
    await route.fulfill({ status: 204, body: '' });
  });
  await page.addInitScript(() => {
    window.__layoutHoldArmed = false;
    const hold = () => {
      window.__layoutHoldArmed = false;
      const request = new XMLHttpRequest();
      request.open('GET', '/quire-1507-held-layout', false);
      request.send();
    };
    // armed only once the book is open, so the page (made with the reader, kept for the app's life) is there
    const inPage = node => document.getElementById('page').contains(node);
    const clone = Node.prototype.cloneNode;
    Node.prototype.cloneNode = function (deep) {
      if (window.__layoutHoldArmed && this.id === 'page') hold();
      return clone.call(this, deep);
    };
    const append = Node.prototype.appendChild;
    Node.prototype.appendChild = function (child) {
      if (window.__layoutHoldArmed && inPage(this)) hold();
      return append.call(this, child);
    };
  });
  const errors = await start(page);
  await importFiles(page, [epubFile(giantBook)], 1);
  await openBook(page, 'Giant Text');
  // two columns, as the test of the columns that ran out of its time on a runner (quire#1506)
  await openReadingSettings(page, 'Page');
  await readingSettings(page).getByRole('group', { name: 'Pages on screen' }).getByRole('button', { name: 'Two', exact: true }).click();
  await page.keyboard.press('Escape');
  await expect(readingSettings(page)).toBeHidden({ timeout: 0 });
  await expect.poll(() => indicator(page).textContent(), { timeout: 0 }).toMatch(/pages 1–2 of/);
  // armed once the columns are chosen: a build that would come after it is held. The copy kept for turns, made a moment
  // after the page changed, may come before or after; the go to's render of the chapter, where an app makes one, comes
  // after, so such an app is held at the go to at the latest
  await page.evaluate(() => { window.__layoutHoldArmed = true; });
  const cuts = await pieces(page);
  expect(cuts.length).toBeGreaterThanOrEqual(3);
  const target = cuts[1].first[1];
  // a search, and its result gone to: the page shows another place of the chapter it holds
  await page.keyboard.press('/');
  const box = searchPanel(page).getByRole('searchbox', { name: 'Search in book' });
  await expect(box, 'the search is answered while a build of the chapter is held').toBeFocused({ timeout: 0 });
  await box.fill(target);
  await expect(searchPanel(page).getByRole('status'), 'the search is answered while a build of the chapter is held').toHaveText('1 result', { timeout: 0 });
  await searchPanel(page).getByRole('region', { name: 'Results' }).getByRole('button').first().click();
  await expect(searchPanel(page), 'the go to is answered while a build of the chapter is held').toBeHidden({ timeout: 0 });
  await expect.poll(async () => (await marks(page)).size, { timeout: 0, message: 'the hit is marked while a build of the chapter is held' }).toBe(1);
  // the close
  await searchBar(page).getByRole('button', { name: 'Close search' }).click();
  await expect(searchBar(page), 'the close is answered while a build of the chapter is held').toBeHidden({ timeout: 0 });
  await expect.poll(async () => (await marks(page)).size, { timeout: 0, message: 'the hit is unmarked while a build of the chapter is held' }).toBe(0);
  // a selection, and the Highlight click
  const quote = await selectWords(page, target, cuts[1].first[2]);
  await expect(selectionButton(page, 'Highlight'), 'the selection is answered while a build of the chapter is held').toBeVisible({ timeout: 0 });
  await selectionButton(page, 'Highlight').click();
  await expect.poll(async () => (await marks(page)).size, { timeout: 0, message: 'the Highlight click is answered while a build of the chapter is held' }).toBe(1);
  await expect.poll(() => paintedTexts(page), { timeout: 0 }).toEqual([quote]);
  // what the actions began has ended, and none of it built the chapter anew
  await timersDrained(page, { timeout: 0 });
  // Back to library, on the bar the actions above left up
  await expect(control(page, 'Previous page'), 'the bars are up while a build of the chapter is held').toBeVisible({ timeout: 0 });
  await page.getByRole('button', { name: 'Back to library' }).click();
  await expect(card(page, 'Giant Text'), 'Back to library is answered while a build of the chapter is held').toBeVisible({ timeout: 0 });
  // the hold is live: opening the chapter again builds it, and the build is held until the test lets it go. The click is
  // not awaited first: a build begun in the task of one of its input events holds the event's answer, which the click waits for
  const opening = card(page, 'Giant Text').click();
  await expect.poll(() => held, { timeout: 0, message: 'the opening\'s build of the chapter is held' }).toBe(1);
  release();
  await opening;
  await expect(indicator(page)).toContainText(/pages \d+–\d+ of/, { timeout: 0 });
  await expect.poll(() => paintedTexts(page), { timeout: 0 }).toEqual([quote]);
  expect(errors).toEqual([]);
});

/** Counts, from now on, the layouts that have all of the giant paragraph's text in them: the text's style or pieces changed and all of it is
    shown, where a layout follows, at the end of each script and at each measure a script makes (keyword: pieces-held) */
async function watchWholeLayouts(page) {
  await page.evaluate(() => {
    const giant = () => [...document.querySelectorAll('[role=document][aria-label=Page] p')].find(p => p.querySelector('.run'));
    const first = giant();
    const length = first.textContent.length;
    const watch = { whole: 0, first };
    window.quireWholeLayouts = watch;
    const type = document.getElementById('style-type');
    let changed = false;
    const look = records => {
      const paragraph = giant();
      if (records.some(({ target }) => type.contains(target) || (paragraph && (paragraph.contains(target) || target.contains(paragraph))))) changed = true;
      if (!changed || !paragraph) return;
      changed = false;
      if (paragraph.textContent.length === length && !paragraph.querySelector('.run-later')) watch.whole++;
    };
    const observer = new MutationObserver(look);
    observer.observe(type, { childList: true, characterData: true, subtree: true });
    observer.observe(document.querySelector('[role=document][aria-label=Page]'), { childList: true, attributes: true, attributeFilter: ['class'], subtree: true });
    const measured = () => { const records = observer.takeRecords(); if (records.length) look(records); };
    for (const name of ['getBoundingClientRect', 'getClientRects']) {
      const real = Element.prototype[name];
      Element.prototype[name] = function () { measured(); return real.call(this); };
    }
    for (const name of ['scrollWidth', 'scrollHeight', 'scrollLeft', 'scrollTop', 'clientWidth', 'clientHeight']) {
      const real = Object.getOwnPropertyDescriptor(Element.prototype, name);
      const wrapped = { ...real, get() { measured(); return real.get.call(this); } };
      if (real.set) wrapped.set = function (value) { measured(); real.set.call(this, value); };
      Object.defineProperty(Element.prototype, name, wrapped);
    }
  });
}
const wholeLayouts = page => page.evaluate(() => ({ whole: window.quireWholeLayouts.whole, kept: window.quireWholeLayouts.first.isConnected }));

// quire#1534: one choice of columns lays the giant text out whole once, after the place is shown, in the chapter the page holds (keyword: pieces-held)
test('choosing two columns shows the place first, then lays the giant text out whole once, without loading its chapter again', async ({ page }) => {
  const errors = await start(page);
  await openedGiant(page);
  await following()(indicator(page)).toHaveText(/ of \d+ in chapter$/);
  await timersDrained(page, { timeout: 0 });
  await openReadingSettings(page, 'Page');
  await watchWholeLayouts(page);
  const two = readingSettings(page).getByRole('group', { name: 'Pages on screen' }).getByRole('button', { name: 'Two', exact: true });
  await pauseClock(page);
  const rest = held();
  await whileHeld('two columns shown while the rest of the chapter was held', async () => {
    await two.click();
    await following()(two).toHaveAttribute('aria-pressed', 'true');
    // the frames that show the choice are the browser's own: the page's clock is held
    await page.screenshot();
    await following()(indicator(page)).toHaveText(/ in chapter$/);
    await expect(bookPage(page).getByText(word(0)).first()).toBeInViewport();
    expect.soft(await wholeLayouts(page), 'the place is shown before the whole text is laid out, in the chapter the page holds').toEqual({ whole: 0, kept: true });
  }, { promise: rest.promise, release: async () => { await page.clock.resume(); rest.release(); } });
  await following()(indicator(page)).toHaveText(/pages 1–2 of \d+ in chapter$/);
  await timersDrained(page, { timeout: 0 });
  expect(await wholeLayouts(page), 'the whole text is laid out once for the choice, in the chapter the page held').toEqual({ whole: 1, kept: true });
  expect(errors).toEqual([]);
});

// A blank text of 64 KiB or more between the page's blocks makes no element,
// but takes the numbers its pieces would (render's _skip_spans), and search and
// read aloud count them by _skip_count, where a text that is shown is cut by
// _text_cut (#568). The two rules differ (65533 against 65535 or a break at
// white space), so what follows such a text is numbered right only while render,
// search and read aloud take the same count. These lengths are on both sides of
// where the two rules count different numbers of pieces (131068 and 131070
// spaces): the paragraph after the gap is found by search, marked on the right
// word, highlighted, and painted on the right word after the chapter is shown again.
for (const spaces of [65536, 131068, 131070, 196600]) {
  test(`the paragraph after a blank text of ${spaces} bytes is searched, highlighted and painted on its own words`, async ({ page }) => {
    const errors = await start(page);
    const gapBook = {
      title: 'Blank Gap', author: 'Cuts', storeChapters: false,
      rawChapters: [{ body: `<p>Before the gap.</p>${' '.repeat(spaces)}<p>After the gap: zebra quartz.</p>` }],
      toc: [{ label: 'Chapter 1', href: 'chapter1.xhtml' }],
    };
    await importFiles(page, [epubFile(gapBook)], 1);
    await openBook(page, 'Blank Gap');
    await page.keyboard.press('/');
    const box = searchPanel(page).getByRole('searchbox', { name: 'Search in book' });
    await expect(box).toBeFocused();
    await box.fill('zebra');
    await expect(searchPanel(page).getByRole('status')).toHaveText('1 result');
    await searchPanel(page).getByRole('region', { name: 'Results' }).getByRole('button').first().click();
    await expect(searchPanel(page)).toBeHidden();
    // the search's own mark is on the word searched for
    await expect.poll(async () => (await marks(page)).text).toBe('zebra');
    await searchBar(page).getByRole('button', { name: 'Close search' }).click();
    await expect(searchBar(page)).toBeHidden();
    await expect.poll(async () => (await marks(page)).size).toBe(0);
    const quote = await page.evaluate(() => {
      const owner = [...document.querySelectorAll('[role=document][aria-label=Page] p')].find(p => p.textContent.includes('zebra'));
      const walker = document.createTreeWalker(owner, NodeFilter.SHOW_TEXT);
      let found = null;
      for (let t = walker.nextNode(); t && !found; t = walker.nextNode()) if (t.data.includes('quartz')) found = t;
      const at = found.data.indexOf('quartz');
      const range = document.createRange();
      range.setStart(found, at);
      range.setEnd(found, at + 'quartz'.length);
      getSelection().removeAllRanges();
      getSelection().addRange(range);
      return range.toString();
    });
    expect(quote).toBe('quartz');
    await expect(selectionButton(page, 'Highlight')).toBeVisible();
    await selectionButton(page, 'Highlight').click();
    await expect.poll(async () => (await marks(page)).size).toBe(1);
    await expectPainted(page, ['quartz']);
    await toLibrary(page);
    await reload(page);
    await openBook(page, 'Blank Gap');
    await expectPainted(page, ['quartz']);
    expect(errors).toEqual([]);
  });
}
