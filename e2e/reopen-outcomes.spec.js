// quire#1448: reopening a stored book says each outcome as its own case: its words, its
// next step and its name in the report Copy details makes. Deterministic: the book's file
// record (key "b" and 14 hex digits, src/stored_key.bats) is deleted or its bytes replaced in
// the one IndexedDB store, and the page is reloaded, so the kept view reopens the book.
//
// A reopen cannot answer the rest of what an import can, and its type says so (src/import.bats,
// book_opening): it does not look for protection (`_open_archive` goes to `_open_archive_plain`
// when `_is_reopen`), its `_opf_store` answers BookReopened and never adds or replaces a book,
// and its book_begin, zip reads and book_finish run in one synchronous step. An archive answer
// of that kind is BookReopenUnexpected, which no stored bytes can make; drm.spec.js plays what an
// import answers.

import { test, expect } from './fixtures.js';
import { start, readBook, chapters, reload, card } from './helpers.js';
import { storedBytes } from './stored-bytes.js';

const alert = page => page.getByRole('alert');

const BOOK_FILE = /^b[0-9a-f]{14}$/;

/** Deletes every book file record (bytes null) or replaces its bytes; the other records stay */
const changeBookFiles = (page, bytes) => page.evaluate(({ bytes, pattern }) => new Promise((resolve, reject) => {
  const bookFile = new RegExp(pattern);
  const opened = indexedDB.open('bats');
  opened.onerror = () => reject(opened.error);
  opened.onsuccess = () => {
    const db = opened.result;
    const tx = db.transaction('kv', 'readwrite');
    const store = tx.objectStore('kv');
    let changed = 0;
    store.openCursor().onsuccess = event => {
      const cursor = event.target.result;
      if (!cursor) return;
      if (typeof cursor.key === 'string' && bookFile.test(cursor.key)) {
        if (bytes === null) cursor.delete();
        else cursor.update(new Uint8Array(bytes).buffer);
        changed++;
      }
      cursor.continue();
    };
    tx.oncomplete = () => { db.close(); resolve(changed); };
    tx.onerror = () => { db.close(); reject(tx.error); };
  };
}), { bytes, pattern: BOOK_FILE.source });

const IMPORT_AGAIN = 'Import the book again and choose Replace when Quire says it is already in your library.';
const REPLACE_COPY = 'The copy Quire stored is damaged: import the book again from the file you have and choose Replace when Quire says it is already in your library.';

// Each outcome of item 1 of quire#1448: how its stored bytes are made, what the banner says,
// its next step and the name its report gives
const outcomes = [
  { name: 'not stored', bytes: () => null, text: "This book's file is not in Quire's storage", remedy: IMPORT_AGAIN, failure: 'BookFileLost' },
  { name: 'stored empty', bytes: () => [], text: "This book's stored file is empty", remedy: REPLACE_COPY, failure: 'BookFileEmptied' },
  { name: 'stored without a container', bytes: storedBytes.noContainer, text: "This book's stored file is no longer an EPUB: it has no container.xml", remedy: REPLACE_COPY, failure: 'StoredNoContainer' },
  { name: 'stored as a split zip', bytes: storedBytes.split, text: "This book's stored file reads as a zip split into segments", remedy: REPLACE_COPY, failure: 'StoredSplit' },
  { name: 'stored with another compression', bytes: storedBytes.compression, text: "This book's stored file has a file compressed in a way an EPUB may not use", remedy: REPLACE_COPY, failure: 'StoredCompression' },
  { name: 'stored with a damaged container', bytes: storedBytes.containerDamaged, text: "This book's stored file has a damaged container.xml", remedy: REPLACE_COPY, failure: 'StoredContainerDamaged' },
  { name: 'stored naming no package', bytes: storedBytes.noPackagePath, text: "This book's stored file names no package document (.opf)", remedy: REPLACE_COPY, failure: 'StoredNoPackagePath' },
  { name: 'stored without its package', bytes: storedBytes.noPackage, text: "This book's stored file has no package document (.opf)", remedy: REPLACE_COPY, failure: 'StoredNoPackage' },
  { name: 'stored with a damaged package', bytes: storedBytes.packageDamaged, text: "This book's stored file has a damaged package document (.opf)", remedy: REPLACE_COPY, failure: 'StoredPackageDamaged' },
];

for (const outcome of outcomes) {
  test(`a book ${outcome.name} is told as its own case, in the banner and the report (quire#1448)`, async ({ page, context }) => {
    await context.grantPermissions(['clipboard-read', 'clipboard-write']);
    await start(page);
    await readBook(page, { title: 'Reopened', author: 'Reopen Tests', rawChapters: chapters(2) });
    const bytes = outcome.bytes();
    expect(await changeBookFiles(page, bytes === null ? null : [...bytes])).toBeGreaterThan(0);
    await reload(page);
    // the kept view reopens the book, which fails for this cause alone
    await expect(alert(page)).toContainText(outcome.text);
    await expect(alert(page)).toContainText(outcome.remedy);
    await alert(page).getByRole('button', { name: 'Copy details' }).click();
    const report = await page.evaluate(() => navigator.clipboard.readText());
    expect(report).toContain(`\nFailure: ${outcome.failure}\n`);
    for (const other of outcomes) {
      if (other.failure !== outcome.failure) expect(report).not.toContain(`Failure: ${other.failure}\n`);
    }
    expect(report).toMatch(/\nLibrary records: 1\n/);
    await expect(card(page, 'Reopened')).toBeVisible();
  });
}
