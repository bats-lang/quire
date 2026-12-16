// A click is handled while a large chapter is still inflating (quire#1303, piece 5 of #1080): the
// search takes a chapter's text in steps of a few inflate blocks with a timer between them, so an
// input made while a chapter of several MB is inflated is handled between two steps and not after
// the whole chapter. On the synchronous inflate the chapter is one task and the click waits for it.
// The book is made by code (e2e/pathological-books.js): a short chapter, then one of about 8 MB
// (many deflate blocks), none holding the searched word.
//
// The steps are held open, not timed: the page's clock is paused, so a timer of the page runs only
// when the test runs it, and each `runFor(1)` runs the timers due at that instant, one task each,
// and not the ones they set (the clock puts those a millisecond on, for the next). The page is idle between two of them, so a
// click made there is handled at once; what the spec shows is that the search is still going then,
// after a number of tasks the synchronous inflate (one task for the chapter) does not have.

import { test, expect } from './fixtures.js';
import { start, readBook, dialog, rawMouse } from './helpers.js';
import { book, plainChapter } from './pathological-books.js';

test.describe.configure({ mode: 'parallel' }); // parallel-tests: each test takes a worker's turn, not each file (quire#1468)

const LARGE_BYTES = 8 * 1024 * 1024;

// the tasks the search is held through before the click: more than the synchronous inflate has before it is done (the
// typing pause and a task for each chapter are all it has), and fewer than the steps of the chapter (the spec reads
// the tasks the search took in all, and checks this number is below it)
const TASKS_BEFORE_CLICK = 12;

// pseudo-random words from a fixed seed (a linear congruential generator), so the text does not deflate into a few
// long matches: it needs many deflate blocks, each a step of the inflate
const randomChapter = bytes => {
  let seed = 20261204;
  const next = () => { seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0; return seed; };
  const word = () => Array.from({ length: 3 + (next() >>> 28) % 8 }, () => String.fromCharCode(97 + (next() >>> 24) % 26)).join('');
  const paragraphs = [];
  for (let size = 0; size < bytes;) {
    const text = Array.from({ length: 60 }, word).join(' ');
    paragraphs.push(`<p>${text}</p>`);
    size += text.length + 7;
  }
  return { body: '<h1>Large chapter</h1>' + paragraphs.join('') };
};

const largeChapterBook = () => book('Large Chapter', [plainChapter(3, 'Short', false), randomChapter(LARGE_BYTES)]);

const panel = page => dialog(page, 'Search in book');
const box = page => panel(page).getByRole('searchbox', { name: 'Search in book' });
const summary = page => panel(page).getByRole('status');

test('a click made between two steps of a large chapter\'s inflate is handled, and the search is still going', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, largeChapterBook());
  await page.keyboard.press('/');
  await expect(box(page)).toBeFocused();
  // from here the page's timers run only when the test runs them (the page's own now: it is ahead of the machine's)
  await page.clock.install();
  await page.clock.pauseAt(new Date(await page.evaluate(() => Date.now()) + 1000));
  await page.evaluate(() => {
    window.clicks = 0;
    document.addEventListener('click', () => { window.clicks += 1; }, true);
  });
  await box(page).fill('Wordnoparagraphhas');
  // the typing pause ends: the search starts
  await page.clock.runFor(300);
  await expect(summary(page)).toHaveText('Searching…');
  const searching = async () => (await summary(page).innerText()) === 'Searching…';
  let tasks = 0;
  for (; tasks < TASKS_BEFORE_CLICK; tasks++) {
    await page.clock.runFor(1);
    expect(await searching(), `the search is still going after ${tasks + 1} tasks of the page`).toBe(true);
  }
  // the click, made between two steps
  const at = await box(page).boundingBox();
  await rawMouse(page, 'click', at.x + at.width / 2, at.y + at.height / 2);
  expect(await page.evaluate(() => window.clicks), 'the click is handled between two steps').toBe(1);
  expect(await searching(), 'the search is still going when the click is handled').toBe(true);
  // the rest of the search, a task at a time
  for (; await searching(); tasks++) {
    await page.clock.runFor(1);
  }
  await expect(summary(page)).toHaveText('No results');
  expect(tasks, 'the search took more tasks than the click waited through').toBeGreaterThan(TASKS_BEFORE_CLICK);
  test.info().annotations.push({ type: 'tasks', description: `${tasks}` });
  expect(errors).toEqual([]);
});
