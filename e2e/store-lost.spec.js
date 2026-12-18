// quire#1449: when a book's file is gone, the report that Copy details
// makes says which stores still held anything (the library's records, the
// settings, the kept view), so a store lost across the board is told apart
// from one book's file failing. Deterministic: the file's record (key "b"
// and 14 hex digits, src/stored_key.bats) is deleted from the store, where the
// app keeps it, and the book is opened again; no wait, no retry.

import { test, expect, onAndroid } from './fixtures.js';
import { start, readBook, chapters, reload, card } from './helpers.js';
import { storeKeys, put, copiedReport, deviceFacts } from './legacy-library.js';

const alert = page => page.getByRole('alert');

/** Deletes every book file record of the store, where the app keeps them (in the app its files of store/, quire#1474);
    the others stay. How many it deleted */
async function loseBookFiles(page) {
  const keys = await storeKeys(page, /^b[0-9a-f]{14}$/);
  for (const key of keys) await put(page, key, null);
  return keys.length;
}

test('a book whose file is gone, with the records, settings and view kept: the report names each store and what it held (quire#1449), and the device\'s facts (quire#1479)', async ({ page, context }, testInfo) => {
  await context.grantPermissions(['clipboard-read', 'clipboard-write']);
  await start(page);
  await readBook(page, { title: 'Vanished', author: 'Store Tests', rawChapters: chapters(2) });
  expect(await loseBookFiles(page)).toBeGreaterThan(0);
  await reload(page);
  // the kept view reopens the book, whose file is gone
  await expect(alert(page)).toContainText("This book's file is not in Quire's storage");
  const report = await copiedReport(page);
  expect(report).toContain('Failure: BookFileLost');
  expect(report).toMatch(/\nLibrary records: 1\n/);
  // the record exists only once a setting was changed or saved: the line says which, whichever it is
  expect(report).toMatch(/\nSettings: (held|empty)\n/);
  expect(report).toMatch(/\nKept view: held\n/);
  expect(report).toMatch(deviceFacts(onAndroid(testInfo)));
  await expect(card(page, 'Vanished')).toBeVisible();
});
