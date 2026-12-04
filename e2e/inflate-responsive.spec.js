// A click is handled while a large chapter is still inflating (quire#1303, piece 5 of #1080): the
// search takes a chapter's text in steps of a few inflate blocks with the timer between them, so
// an input made while a chapter of several MB is inflated is handled between two steps and not
// after the whole chapter. On the synchronous inflate the chapter is one task and the click
// waits for it. The book is made by code (e2e/pathological-books.js): a short chapter, then one of
// about 8 MB (many deflate blocks), none holding the searched word.

import { test, expect } from './fixtures.js';
import { start, readBook, dialog } from './helpers.js';
import { book, plainChapter, singleFileChapter } from './pathological-books.js';

const LARGE_BYTES = 8 * 1024 * 1024;

const largeChapterBook = () => book('Large Chapter', [plainChapter(3, 'Short', false), singleFileChapter(LARGE_BYTES)]);

const panel = page => dialog(page, 'Search in book');
const box = page => panel(page).getByRole('searchbox', { name: 'Search in book' });
const summary = page => panel(page).getByRole('status');

test('a click while a large chapter is inflating is handled before the chapter is done', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, largeChapterBook());
  await page.keyboard.press('/');
  await expect(box(page)).toBeFocused();
  // the page notes when a click is handled and when the search says it is done
  await page.evaluate(() => {
    const times = { click: null, done: null };
    window.inflateTimes = times;
    document.addEventListener('click', () => { times.click ??= performance.now(); }, true);
    const status = document.getElementById('search-status');
    new MutationObserver(() => {
      if (status.textContent === 'No results') times.done ??= performance.now();
    }).observe(status, { childList: true, characterData: true, subtree: true });
  });
  await box(page).fill('Wordnoparagraphhas');
  await expect(summary(page)).toHaveText('Searching…');
  // an input made while the large chapter inflates
  await box(page).click();
  await expect(summary(page)).toHaveText('No results', { timeout: 120000 });
  const times = await page.evaluate(() => window.inflateTimes);
  expect(times.click).not.toBeNull();
  expect(times.done).not.toBeNull();
  expect(times.click).toBeLessThan(times.done);
  expect(errors).toEqual([]);
});
