// quire#1449, quire#1474: the Android WebView answers persist() with no and can evict the page's IndexedDB when the device
// runs short of space. Every key of the store is the app's own file through bridge's kv (the library, the settings and the
// annotations since quire#1458, every other key since quire#1474: a book's file, its cover, the reading log, the kept view, the
// dictionaries and the catalogues among them), and the book's outside copy (its styles) is the app's file under outside/
// through bridge's store_file_write_outside (quire#1474), so after the eviction the book opens again with its cover, its styles
// and its place, the minutes read are still counted, and the dictionaries and catalogues are still there. Deterministic: the eviction is DevTools'
// clearing of the origin's IndexedDB, which resolves once it is done, with the device's files (e2e/fixtures.js) kept; the time
// is the page's clock; no wait, no retry.

import { test, expect, onAndroid } from './fixtures.js';
import {
  start, readBook, chapters, card, pageShown, place, placeChanged, toLibrary, oneColumn, bookMenu, menuItem, dialog, libraryMenu,
  librarySettings, settingsButton, settingsScreen, rawFile, bookPage,
} from './helpers.js';
import { createStardict } from './create-stardict.js';
import { writesDone } from './quiet.js';

test.describe.configure({ mode: 'parallel' }); // parallel-tests: each test takes a worker's turn, not each file (quire#1468)

/** The names of the files the app has under store/ in the device's files */
const storedNames = page => page.evaluate(() => [...window.__android.files.keys()].filter(k => k.startsWith('store/')).map(k => k.slice(6)));

/** The names of the files the app has under outside/ in the device's files (the outside copies, quire#1474) */
const outsideNames = page => page.evaluate(() => [...window.__android.files.keys()].filter(k => k.startsWith('outside/')).map(k => k.slice(8)));

/** The names of the keys an IndexedDB database of the page holds in its object store (none when the app never made it):
    the store's (bats, kv) and the outside copies' (bats-outside, files) */
const idbKeysOf = (page, database, objectStore) => page.evaluate(([database, objectStore]) => new Promise((resolve, reject) => {
  const opened = indexedDB.open(database);
  opened.onerror = () => reject(opened.error);
  opened.onsuccess = () => {
    const db = opened.result;
    if (!db.objectStoreNames.contains(objectStore)) { db.close(); resolve([]); return; }
    const keys = db.transaction(objectStore).objectStore(objectStore).getAllKeys();
    keys.onsuccess = () => { db.close(); resolve(keys.result.map(String)); };
    keys.onerror = () => { db.close(); reject(keys.error); };
  };
}), [database, objectStore]);

/** The keys of both IndexedDB databases of the app, the store's and the outside copies' */
const idbKeys = async page => ({ store: await idbKeysOf(page, 'bats', 'kv'), outside: await idbKeysOf(page, 'bats-outside', 'files') });
const noIdbKeys = { store: [], outside: [] };

/** A book style: the book's own sheet colours its paragraphs a dark grey, which the reader shows in its light theme (as
    book-css-themes.spec.js's) and no default of the reader gives (its text is rgb(42, 42, 42)); a saturated colour (a green)
    of a book's sheet is not shown in any project, so it could not tell a style kept from one lost */
const styledColor = 'rgb(51, 51, 51)';
const styleSheet = { name: 'evicted.css', mediaType: 'text/css', data: 'p{color:#333333}' };
const styledChapters = (n, paras) => chapters(n, paras).map(chapter => ({ ...chapter, head: '<link rel="stylesheet" type="text/css" href="evicted.css"/>' }));
const paragraphColor = page => bookPage(page).locator('p').first().evaluate(paragraph => getComputedStyle(paragraph).color);

/** The page's IndexedDB evicted, as the WebView's quota eviction does, with the app's files kept, the writes the app started among them */
async function evict(page) {
  const origin = new URL(page.url()).origin;
  await writesDone(page);
  await page.goto('about:blank');
  const devtools = await page.context().newCDPSession(page);
  await devtools.send('Storage.clearDataForOrigin', { origin, storageTypes: 'indexeddb' });
  await devtools.detach();
}

/** Turns n pages, a minute apart on the page's clock */
async function readMinutes(page, n) {
  for (let k = 0; k < n; k++) {
    const before = await place(page);
    await page.clock.fastForward('01:00');
    await page.keyboard.press('ArrowRight');
    await placeChanged(page, before);
  }
}

/** Which of the names (patterns) are files of store/ */
const filesOf = (names, wanted) => wanted.map(name => names.some(stored => name.test(stored)));

const statsPanel = page => dialog(page, 'Reading statistics');
const dictionaries = page => dialog(page, 'Dictionaries');
const catalogues = page => dialog(page, 'Catalogues');

test('the WebView evicts IndexedDB in the app: the book opens from the app\'s file with its cover, its styles and its place, and the minutes read are kept (quire#1449, quire#1474)', async ({ page }, testInfo) => {
  test.skip(!onAndroid(testInfo), 'in a browser IndexedDB is the store, so an eviction takes the library with it: the app keeps files');
  await page.clock.install({ time: new Date('2026-06-01T10:00:00Z') });
  await start(page);
  await readBook(page, { title: 'Evicted', author: 'Store Tests', coverImage: true, extraFiles: [styleSheet], rawChapters: styledChapters(2, 60) });
  // the control: the book's style is shown before the eviction
  await expect.poll(() => paragraphColor(page)).toBe(styledColor);
  await oneColumn(page);
  await readMinutes(page, 2);
  const { ch, p } = await place(page);
  await toLibrary(page);
  // each is a file of store/: the book's file (b), its cover (c), the reading log, the kept view and the library's index
  const wanted = [/^b[0-9a-f]{14}$/, /^c[0-9a-f]{14}$/, /^rlog$/, /^view$/, /^library(%2F|\/)index$/];
  await expect.poll(async () => filesOf(await storedNames(page), wanted)).toEqual(wanted.map(() => true));
  // the book's outside copy (its styles) is a file of outside/
  const outsideWanted = [/^b[0-9a-f]{14}$/];
  await expect.poll(async () => filesOf(await outsideNames(page), outsideWanted)).toEqual([true]);
  // and neither IndexedDB database holds a key
  expect(await idbKeys(page)).toEqual(noIdbKeys);
  await evict(page);
  // the kept view is the library's
  await start(page);
  // the reading log
  await libraryMenu(page);
  await menuItem(page, 'Reading statistics').click();
  await expect(page.locator('#stats-today')).toHaveText('2 min');
  await statsPanel(page).getByRole('button', { name: 'Done' }).click();
  await expect(statsPanel(page)).toBeHidden();
  // the cover
  await bookMenu(page, 'Evicted');
  await menuItem(page, 'Book info').click();
  const info = dialog(page, 'Book info');
  await expect.poll(() => info.locator('img').evaluate(image => image.complete && image.naturalWidth > 0)).toBe(true);
  await info.getByRole('button', { name: '← Library' }).click();
  await expect(info).toBeHidden();
  // the book's file, opened at the place it was left
  await card(page, 'Evicted').click();
  await pageShown(page);
  const reopened = await place(page);
  expect({ ch: reopened.ch, p: reopened.p }).toEqual({ ch, p });
  // with the book's style
  await expect.poll(() => paragraphColor(page)).toBe(styledColor);
  // and IndexedDB still holds no key of either database
  expect(await idbKeys(page)).toEqual(noIdbKeys);
});

test('the WebView evicts IndexedDB in the app: a dictionary and a catalogue added are still there (quire#1474)', async ({ page }, testInfo) => {
  test.skip(!onAndroid(testInfo), 'in a browser IndexedDB is the store, so an eviction takes the library with it: the app keeps files');
  // nothing reaches the network: a catalogue added is only kept, not fetched
  await page.route(url => url.hostname !== 'localhost', route => route.abort());
  await start(page);
  // a dictionary, imported from Settings
  await librarySettings(page);
  await settingsButton(page, 'Dictionaries').click();
  await expect(dictionaries(page)).toBeVisible();
  await dictionaries(page).getByRole('combobox', { name: 'Dictionary language' }).selectOption('en');
  const made = createStardict({ name: 'Pocket English', entries: [{ word: 'ephemeral', article: 'lasting a very short time' }] });
  await page.getByLabel('Import dictionary').setInputFiles([rawFile('test.ifo', made.ifo), rawFile('test.idx', made.idx), rawFile('test.dict', made.dict)]);
  await expect(dictionaries(page).getByRole('group', { name: 'Pocket English · English' })).toBeVisible({ timeout: 30000 });
  await expect(dictionaries(page).getByRole('status')).toHaveText('Dictionary added.');
  await page.keyboard.press('Escape');
  await expect(dictionaries(page)).toBeHidden();
  await page.keyboard.press('Escape');
  await expect(settingsScreen(page)).toBeHidden();
  // a catalogue, added from the library
  await libraryMenu(page);
  await menuItem(page, 'Catalogues').click();
  await catalogues(page).getByRole('textbox', { name: 'Catalogue name' }).fill('Kept Catalogue');
  await catalogues(page).getByRole('textbox', { name: 'Catalogue URL' }).fill('https://catalogue.test/opds/root.xml');
  await catalogues(page).getByRole('button', { name: 'Add catalogue' }).click();
  await expect(catalogues(page).getByRole('status')).toHaveText('Catalogue added.');
  await page.keyboard.press('Escape');
  await expect(catalogues(page)).toBeHidden();
  // each is a file of store/: the dictionaries' list, a dictionary's index (I), articles (D) and table (X), the catalogues
  const wanted = [/^dicts$/, /^I[0-9a-f]{14}$/, /^D[0-9a-f]{14}$/, /^X[0-9a-f]{14}$/, /^catalogues$/];
  await expect.poll(async () => filesOf(await storedNames(page), wanted)).toEqual(wanted.map(() => true));
  expect(await idbKeys(page)).toEqual(noIdbKeys);
  await evict(page);
  await start(page);
  await librarySettings(page);
  await settingsButton(page, 'Dictionaries').click();
  await expect(dictionaries(page).getByRole('group', { name: 'Pocket English · English' })).toBeVisible();
  await page.keyboard.press('Escape');
  await expect(dictionaries(page)).toBeHidden();
  await page.keyboard.press('Escape');
  await expect(settingsScreen(page)).toBeHidden();
  await libraryMenu(page);
  await menuItem(page, 'Catalogues').click();
  await expect(catalogues(page).getByRole('group', { name: 'Kept Catalogue' })).toBeVisible();
});
