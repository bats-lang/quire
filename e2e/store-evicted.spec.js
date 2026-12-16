// quire#1449: the Android WebView answers persist() with no and can evict the page's IndexedDB when the device runs
// short of space; the library, the settings and the annotations are the app's own files since quire#1458, and so is
// a book's file (letter b and the book's 14 hex digits): after the eviction the book opens again, where it said
// BookFileLost before. Deterministic: the eviction is DevTools' clearing of the origin's IndexedDB, which resolves once
// it is done, with the device's files (e2e/fixtures.js) kept; no wait, no retry.

import { test, expect, onAndroid } from './fixtures.js';
import { start, readBook, chapters, card, pageShown } from './helpers.js';

/** The names of the files the app has under store/ in the device's files */
const storedNames = page => page.evaluate(() => [...window.__android.files.keys()].filter(k => k.startsWith('store/')).map(k => k.slice(6)));

/** The page's IndexedDB evicted, as the WebView's quota eviction does, with the app's files kept */
async function evict(page) {
  const origin = new URL(page.url()).origin;
  await page.goto('about:blank');
  const devtools = await page.context().newCDPSession(page);
  await devtools.send('Storage.clearDataForOrigin', { origin, storageTypes: 'indexeddb' });
  await devtools.detach();
}

test('the WebView evicts IndexedDB in the app: the library still holds the book, and it opens from the app\'s file (quire#1449)', async ({ page }, testInfo) => {
  test.skip(!onAndroid(testInfo), 'in a browser IndexedDB is the store, so an eviction takes the library with it: the app keeps files');
  await start(page);
  await readBook(page, { title: 'Evicted', author: 'Store Tests', rawChapters: chapters(2) });
  // the library's records are files of store/ (quire#1458)
  await expect.poll(async () => (await storedNames(page)).some(name => name === 'library%2Findex' || name === 'library/index')).toBe(true);
  await evict(page);
  // the kept view was IndexedDB's too, so the app starts on the library
  await start(page);
  await card(page, 'Evicted').click();
  await pageShown(page);
  // the book's file is the app's own (quire#1449)
  expect((await storedNames(page)).some(name => /^b[0-9a-f]{14}$/.test(name))).toBe(true);
});
