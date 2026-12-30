// The steps the specs of the pathological books share (e2e/pathological-books.js): opening a book
// timed, choosing an arrangement, where the reader is, waiting for the layout to hold still, a search,
// and the tools of a test that holds a step open (quire#1318). The tests of these books that measure
// nothing (the held ones and #522's Close) are in specs of their own, in groups other than perf
// (quire#1332): tests/groups.json assigns whole specs, and every test of a perf spec runs in its job.

import { expect } from './fixtures.js';
import { expectNoWork, watchWork, workDone } from './turn-work.js';
import {
  bookPage, cards, card, dialog, epubFile, framesPassed, importFiles, indicator, marks, openReadingSettings,
  pauseClock, place, rawMouse, readingSettings,
} from './helpers.js';
import { timersDrained } from './quiet.js';
import { countAtFirstPage } from './layout-budget.js';
import { held } from './budget-wait.js';
import { whileHeld } from './event-order.js';


/** How much of a long book a window shows as many columns as the desktop's
    1024 x 768 does: its area against that. Chrome's cost of drawing a page
    of a paged chapter grows with its columns times its boxes (a second a
    page at 1800 columns of 5 MB, measured in pathological.spec.js), and a phone fits
    a third of the desktop's text on a page, so the same 5 MB has three
    times the columns there and a turn takes seconds; the books are sized
    to the window so that every project walks the same number of columns */
export const sizedTo = (page) => {
  const view = page.viewportSize();
  return Math.min(1, (view.width * view.height) / (1024 * 768));
};

/** The reading arrangement: Pages (the default), Scroll, or Two columns */
export async function arrange(page, mode, slow) {
  await openReadingSettings(page, 'Page');
  const started = Date.now();
  // one page a screen, whatever the window (a wide one shows a spread at Auto)
  const [group, choice] = mode === 'pages' ? ['Pages on screen', 'One'] : mode === 'scrolled' ? ['Layout', 'Scroll'] : ['Pages on screen', 'Two'];
  // the choice and the Escape are one script (#809): the choice lays the
  // chapter out inside its handler (a megabyte of one word on a phone holds
  // the main thread for 10 s), and the Escape sent by the harness after a
  // separate click reached the page as a keyup with no keydown after such a
  // block (run 39725356584: no keydown in the renderer's trace, the
  // dialog's data-hide stayed 0 for 15 s with the main thread idle), so no
  // input of the harness lies between them, as in #522's test (pathological-megabyte-held.spec.js)
  // the counts at its first page are noted (layout-budget.js, keyword: open work)
  await countAtFirstPage(page);
  await page.evaluate(([group, choice]) => {
    const button = [...document.querySelectorAll(`#typography-panel [aria-label="${group}"] button`)].find(candidate => candidate.textContent === choice);
    button.click();
    document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }));
  }, [group, choice]);
  // the dialog is hidden at once (#522: its data-hide flips within a few
  // milliseconds of the key, measured), but whether Playwright finds it
  // hidden needs the page laid out, and the columns just chosen are laid
  // out in the next frame: a megabyte of one word on a phone takes Chrome
  // over 15 s of one task on a loaded runner, with the answer waiting
  // behind it. So the app's part, the hide, is asserted by its attribute
  // (no layout needed), and the dialog gone from the screen waits as long
  // as the layout it follows
  await expect(page.locator('#typography-panel')).toHaveAttribute('data-hide', '1');
  await slow(readingSettings(page)).toBeHidden();
  // the count comes with the last slice (keyword: render-slice): the wait ends when it is shown, the test's timeout its only bound
  await expect(indicator(page)).toHaveText(mode === 'scrolled' ? /% of chapter/ : mode === 'columns' ? /pages 1–2 of/ : / page 1 of/, { timeout: 0 });
  return Date.now() - started;
}

/** Imports a book and opens it from its card: the time from the tap to
    the chapter's indicator, in ms */
export async function openTimed(page, opts, slow) {
  await importFiles(page, [epubFile(opts)], (await cards(page).count()) + 1);
  // the counts at its first page are noted (layout-budget.js, keyword: open work)
  await countAtFirstPage(page);
  const started = Date.now();
  await card(page, opts.title).click();
  await slow(bookPage(page)).toBeVisible();
  await slow(indicator(page)).toContainText('in chapter');
  const elapsed = Date.now() - started;
  // the rest of the chapter follows the first page in slices (quire#1422): what the steps after the open read, the chapter's
  // pages, are there once the count is whole, which is not what the open is measured by
  await slow(indicator(page)).toHaveText(/ of \d+ in chapter|% of chapter/);
  return elapsed;
}

/** Opens `opts` with the rest of its chapter's build held by the paused page clock, judged by what the reader shows meanwhile, and by
    what `during` does and expects while it is still held, given the reader's place and how many paragraphs are in the page (keyword: open held) */
export async function openHeld(page, opts, slow, { firstText, paragraphs, during = async () => {} }) {
  await importFiles(page, [epubFile(opts)], (await cards(page).count()) + 1);
  await page.clock.install();
  await pauseClock(page);
  const build = held();
  // the copy of the page a turn slides off (hidden from readers of the screen) is not the page
  const inPage = () => page.evaluate(() => [...document.querySelectorAll('[role="document"] p')].filter(paragraph => !paragraph.closest('[aria-hidden="true"]')).length);
  const place = async () => {
    const text = (await indicator(page).textContent()).trim();
    expect(text, 'no count of pages is stated while the chapter is held open').not.toMatch(/ of \d+ in chapter|% of chapter/);
    const found = / (\d+) in chapter$/.exec(text);
    expect(found, `the indicator says the place alone: "${text}"`).not.toBeNull();
    return Number(found[1]);
  };
  await whileHeld('the first page and a key answered while the rest of the chapter was held', async () => {
    await card(page, opts.title).click();
    await slow(bookPage(page)).toContainText(firstText);
    const shown = await inPage();
    expect(shown, 'the first page is shown with some of the chapter in the page').toBeGreaterThan(0);
    expect(shown, 'the chapter is not all in the page while it is held').toBeLessThan(paragraphs);
    const before = await place();
    await page.keyboard.press('ArrowRight');
    await expect.poll(place, { message: 'the key is answered while the chapter is held open' }).toBeGreaterThan(before);
    expect(await inPage(), 'still held after the key').toBeLessThan(paragraphs);
    await during({ place, inPage });
  }, { promise: build.promise, release: async () => { await page.clock.resume(); build.release(); } });
  await slow(indicator(page)).toHaveText(/ of \d+ in chapter$/);
  expect(await inPage(), 'the whole chapter is in the page after the release').toBeGreaterThanOrEqual(paragraphs);
}

/** Where the reader is, in one shape for every arrangement: the chapter,
    how far into it as a fraction of 0 to 1, and whether it is at the end */
export async function where(page) {
  const text = (await indicator(page).textContent()).trim();
  const percent = /(\d+)% of chapter$/.exec(text);
  // scrolled, the percentage is whole: how far the page is scrolled is finer
  if (percent) {
    const fine = await bookPage(page).evaluate(doc => doc.scrollTop / Math.max(1, doc.scrollHeight - doc.clientHeight));
    return { text, fraction: fine, percent: +percent[1], end: +percent[1] === 100 };
  }
  const here = await place(page);
  return { text, ...here, fraction: here.t > 1 ? (here.p - 1) / (here.t - 1) : 1, end: here.p === here.t };
}

/** How many screens the chapter fills: its pages, or scrolled its height
    in screenfuls */
export const screens = async (page) => {
  const here = await where(page);
  if (here.t) return here.t;
  return bookPage(page).evaluate(doc => Math.ceil(doc.scrollHeight / doc.clientHeight));
};

/** Waits for the page's layout to hold still: the app has no short timer left
    (a chapter's pages are counted again as it is shown, by a chain of timers,
    for 3 s, and each count is made once the one before has ended), and the
    place and count are the same a frame later. Each wait ends by that event,
    the test's timeout its only bound (quire#1518) */
export async function settled(page) {
  await timersDrained(page, { timeout: 0 });
  await expect.poll(async () => {
    const first = (await indicator(page).textContent()).trim();
    await framesPassed(page);
    return first === (await indicator(page).textContent()).trim();
  }, { timeout: 0 }).toBe(true);
}

export const searchPanel = page => dialog(page, 'Search in book');
export const searchBar = page => page.getByRole('toolbar', { name: 'Search results' });

/** Searches the book for word: the panel's summary, once it has one */
export async function searchFor(page, word) {
  await page.keyboard.press('/');
  const box = searchPanel(page).getByRole('searchbox', { name: 'Search in book' });
  await expect(box).toBeFocused();
  await box.fill(word);
  return searchPanel(page).getByRole('status');
}

/** Goes to the first result of the search just made, and waits for the
    match to be marked on the page */
export async function goToResult(page, slow) {
  await searchPanel(page).getByRole('region', { name: 'Results' }).getByRole('button').first().click();
  await expect(searchPanel(page)).toBeHidden();
  await slow.poll(async () => (await marks(page)).size).toBe(1);
}

/** Closes a search's result bar, back to reading */
export async function closeSearch(page) {
  await searchBar(page).getByRole('button', { name: 'Close search' }).click();
  await expect(searchBar(page)).toBeHidden();
}

/** The tools of a spec that holds a step open (quire#1318, #1333): the moves a reader makes, and what a move must end on.
    Two steps are held, each by its own pair: `hold` and `release` pause the page's clock and let it run (the relayout's
    200 ms and the load's yields are timers); `holdLoad` and `releaseLoad` hold the browser's decompression of the chapter,
    which the app asks for at every size of chapter (decompress_outside of the bridge makes a DecompressionStream for each
    load), so a jump is open until the release whatever the chapter's size and the machine's speed. The clock is installed
    here, once; each hold pauses it, each release lets it run */
export async function heldTools(page) {
  const tap = async (fraction) => {
    const box = await bookPage(page).boundingBox();
    await rawMouse(page, 'click', box.x + box.width * fraction, box.y + box.height * 0.5);
  };
  // each move, and the page it ends on: the first, the last, or by from the page the held step lands on
  const moves = [
    { name: 'Home', make: () => page.keyboard.press('Home'), ends: () => 'first' },
    { name: 'End', make: () => page.keyboard.press('End'), ends: () => 'last' },
    { name: 'ArrowRight', make: () => page.keyboard.press('ArrowRight'), ends: (from) => from + 1 },
    { name: 'ArrowLeft', make: () => page.keyboard.press('ArrowLeft'), ends: (from) => from - 1 },
    { name: 'tap forward', make: () => tap(0.9), ends: (from) => from + 1 },
    { name: 'tap back', make: () => tap(0.1), ends: (from) => from - 1 },
  ];
  // installed once; each hold pauses it, each release lets it run
  await page.clock.install();
  const hold = () => pauseClock(page);
  const release = async () => { await page.clock.resume(); await settled(page); };
  // a load hold makes the output of each decompression made from then on wait for the release
  await page.evaluate(() => {
    const Real = window.DecompressionStream;
    window.DecompressionStream = function (format) {
      const real = new Real(format);
      const gate = window.__decompressGate;
      if (!gate) return real;
      const reader = real.readable.getReader();
      const readable = new ReadableStream({ async pull(controller) { await gate; const { done, value } = await reader.read(); if (done) controller.close(); else controller.enqueue(value); } });
      return { writable: real.writable, readable };
    };
  });
  const holdLoad = async () => page.evaluate(() => { window.__decompressGate = new Promise((resolve) => { window.__decompressRelease = resolve; }); });
  const releaseLoad = async () => { await page.evaluate(() => { window.__decompressGate = null; window.__decompressRelease(); }); await settled(page); };
  const expectEnd = async (move, from, held) => {
    const want = move.ends(from);
    const last = (await where(page)).t;
    // a move past either end of the chapter stays on its first or last page
    const target = want === 'first' ? 1 : want === 'last' ? last : Math.min(last, Math.max(1, want));
    await expect.poll(async () => (await where(page)).p, { message: `${move.name} while ${held}: page ${target}`, timeout: 30000 }).toBe(target);
    await settled(page);
    expect((await where(page)).p, `${move.name} while ${held}: stays on page ${target}`).toBe(target);
  };
  return { moves, hold, release, holdLoad, releaseLoad, expectEnd };
}

const watchFirstFrame = (page) => page.evaluate(() => {
  window.firstFrame = new Promise((resolve) => {
    const onKey = () => {
      window.removeEventListener('keydown', onKey, true);
      const pressed = performance.now();
      requestAnimationFrame(() => resolve(performance.now() - pressed));
      window.addEventListener('keydown', () => { window.keyScript = performance.now() - pressed; }, { once: true });
    };
    window.addEventListener('keydown', onKey, true);
  });
});

/** Six turns on and back, their times to the first frame and their scripts sorted, their work in order (keyword: turn work) */
export async function turnTimes(page, take = (press) => press()) {
  const times = [];
  const scripts = [];
  const work = [];
  for (let i = 0; i < 6; i++) {
    const before = (await where(page)).fraction;
    await watchFirstFrame(page);
    await watchWork(page, 'keydown');
    await take(() => page.keyboard.press(i % 2 ? 'ArrowLeft' : 'ArrowRight'));
    times.push(await page.evaluate(() => window.firstFrame));
    work.push(await workDone(page));
    scripts.push(await page.evaluate(() => window.keyScript));
    await expect.poll(async () => (await where(page)).fraction).not.toBe(before);
  }
  return Object.assign(times.sort((x, y) => x - y), { scripts: scripts.sort((x, y) => x - y), work });
}
export const ms = (times) => times.map(Math.round).join(', ');

const motionOf = new WeakMap();
export async function motion(page, preference) {
  if ((motionOf.get(page) || 'no-preference') === preference) return;
  motionOf.set(page, preference);
  await page.emulateMedia({ reducedMotion: preference });
}

export async function measureTurns(page) {
  // the motion is changed once, since a change restyles every element, a cost of the harness and of no reader (keyword: turn work)
  await motion(page, 'no-preference');
  const animated = await turnTimes(page);
  await motion(page, 'reduce');
  const instant = await turnTimes(page);
  return { instant, animated };
}

// A chapter's turns judged by their work, their times only printed (quire#1509, keyword: turn work)
export const turnsWork = (name, times) => times.work.map((work, i) => [`${name} turn ${i + 1}`, work]);
export const expectTurns = (turns, log) => expectNoWork([...turnsWork('animated', turns.animated), ...turnsWork('instant', turns.instant)], log);
