// quire#1458: the library, the settings and the annotations are staged through bridge's kv: in the Android app each key is a
// file under store/ of the app's private storage (what the platform does not evict), in a browser it is IndexedDB. A
// setting written in a run is read back after a restart in each. Deterministic: the device's files are the fixture's, kept
// across the reload (e2e/fixtures.js), and the page's answers are waited for by what it shows.

import { test, expect, onAndroid } from './fixtures.js';
import { start, readBook, chapters, openSettings, reload, toLibrary, openBook, selectText, selectionButton, marks } from './helpers.js';

test.describe.configure({ mode: 'parallel' }); // parallel-tests: each test takes a worker's turn, not each file (quire#1468)

const sheet = page => page.getByRole('dialog', { name: 'Reading settings' });
const rootClass = page => page.locator('#bats-root').getAttribute('class');

/** The names of the files the app has under store/ in the device's files */
const storedNames = page => page.evaluate(() => [...window.__android.files.keys()].filter(k => k.startsWith('store/')).map(k => k.slice(6)));

/** The names of the keys the page's IndexedDB holds */
const idbKeys = page => page.evaluate(() => new Promise((resolve, reject) => {
  const opened = indexedDB.open('bats');
  opened.onerror = () => reject(opened.error);
  opened.onsuccess = () => {
    const db = opened.result;
    const keys = db.transaction('kv').objectStore('kv').getAllKeys();
    keys.onsuccess = () => { db.close(); resolve(keys.result.map(String)); };
    keys.onerror = () => { db.close(); reject(keys.error); };
  };
}));

test('a setting written in a run is read back after a restart, from files in the app and from IndexedDB in a browser (quire#1458)', async ({ page }, testInfo) => {
  await start(page);
  await readBook(page, { title: 'Kept', author: 'Store Tests', rawChapters: chapters(2) });
  await openSettings(page);
  await page.getByRole('button', { name: 'Sepia theme', exact: true }).click();
  await expect.poll(() => rootClass(page)).toContain('th-sepia');
  if (onAndroid(testInfo)) {
    // the settings record and the book's records are files of store/, and IndexedDB holds none of them
    await expect.poll(() => storedNames(page)).toContain('set');
    expect(await idbKeys(page)).not.toContain('set');
  } else {
    await expect.poll(() => idbKeys(page)).toContain('set');
  }
  await page.keyboard.press('Escape');
  await toLibrary(page);
  await reload(page);
  await expect.poll(() => rootClass(page)).toContain('th-sepia');
});

test('the library and a highlight written in a run are read back after a restart, from files in the app and from IndexedDB in a browser (quire#1458)', async ({ page }, testInfo) => {
  await start(page);
  await readBook(page, { title: 'Marked', author: 'Store Tests', rawChapters: chapters(2) });
  await selectText(page, 0, 8);
  await selectionButton(page, 'Highlight').click();
  await expect.poll(() => marks(page)).toEqual({ size: 1, text: 'Para 1.0' });
  // the library's records (library/...) and the book's annotations (letter a, then the book's id) are the keys
  const kept = names => names.some(name => name === 'library%2Findex' || name === 'library/index') && names.some(name => /^a[0-9a-f]+$/.test(name));
  if (onAndroid(testInfo)) {
    await expect.poll(async () => kept(await storedNames(page))).toBe(true);
    expect(kept(await idbKeys(page))).toBe(false);
  } else {
    await expect.poll(async () => kept(await idbKeys(page))).toBe(true);
  }
  await toLibrary(page);
  await reload(page);
  await openBook(page, 'Marked');
  await expect.poll(() => marks(page)).toEqual({ size: 1, text: 'Para 1.0' });
});
