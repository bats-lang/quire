// quire#1449: when a book's file is gone, the report that Copy details
// makes says which stores still held anything (the library's records, the
// settings, the kept view), so a store lost across the board is told apart
// from one book's file failing. Deterministic: the file's record (key "b"
// and 14 hex digits, src/stored_key.bats) is deleted from the one IndexedDB
// store and the book is opened again; no wait, no retry.

import { test, expect } from './fixtures.js';
import { start, readBook, chapters, reload, card } from './helpers.js';

const alert = page => page.getByRole('alert');

/** Deletes every book file record of the store; the others stay */
const loseBookFiles = page => page.evaluate(() => new Promise((resolve, reject) => {
  const opened = indexedDB.open('bats');
  opened.onerror = () => reject(opened.error);
  opened.onsuccess = () => {
    const db = opened.result;
    const tx = db.transaction('kv', 'readwrite');
    const store = tx.objectStore('kv');
    let lost = 0;
    store.openCursor().onsuccess = event => {
      const cursor = event.target.result;
      if (!cursor) return;
      if (typeof cursor.key === 'string' && /^b[0-9a-f]{14}$/.test(cursor.key)) { cursor.delete(); lost++; }
      cursor.continue();
    };
    tx.oncomplete = () => { db.close(); resolve(lost); };
    tx.onerror = () => { db.close(); reject(tx.error); };
  };
}));

test('a book whose file is gone, with the records, settings and view kept: the report names each store and what it held (quire#1449)', async ({ page, context }) => {
  await context.grantPermissions(['clipboard-read', 'clipboard-write']);
  await start(page);
  await readBook(page, { title: 'Vanished', author: 'Store Tests', rawChapters: chapters(2) });
  expect(await loseBookFiles(page)).toBeGreaterThan(0);
  await reload(page);
  // the kept view reopens the book, whose file is gone
  await expect(alert(page)).toContainText("This book's file is not in Quire's storage");
  await alert(page).getByRole('button', { name: 'Copy details' }).click();
  const report = await page.evaluate(() => navigator.clipboard.readText());
  expect(report).toContain('Failure: BookFileLost');
  expect(report).toMatch(/\nLibrary records: 1\n/);
  // the record exists only once a setting was changed or saved: the line says which, whichever it is
  expect(report).toMatch(/\nSettings: (held|empty)\n/);
  expect(report).toMatch(/\nKept view: held$/);
  await expect(card(page, 'Vanished')).toBeVisible();
});
