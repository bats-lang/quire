// quire#1458: the library, the settings and the annotations are staged through bridge's kv: in the Android app each key is a
// file under store/ of the app's private storage (what the platform does not evict), in a browser it is IndexedDB. A
// setting written in a run is read back after a restart in each. Deterministic: the device's files are the fixture's, kept
// across the reload (e2e/fixtures.js), and the page's answers are waited for by what it shows.

import { test, expect, onAndroid, androidInsets } from './fixtures.js';
import { start, readBook, chapters, openSettings, reload, toLibrary, openBook, selectText, selectionButton, marks, card, dialog, libraryShown, libraryMenu } from './helpers.js';
import { syncEnded, storeRecords, put, reloadSettled, copiedReport, deviceFacts } from './legacy-library.js';
import { hide } from './sync-devices.js';
import { writesDone } from './quiet.js';
import { relaunch } from './relaunch.js';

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

/** The files of store/ that are kv's keys (bridge's escaped names, not a temporary file or the journal, and not the marker),
    by name, with their data as the plugin keeps it (base64) */
const keyFiles = page => page.evaluate(() => Object.fromEntries([...window.__android.files.entries()]
  .filter(([path]) => path.startsWith('store/') && /^([A-Za-z0-9_-]|%[0-9A-F]{2})+$/.test(path.slice(6)) && path !== 'store/migrated')
  .map(([path, data]) => [path.slice(6), data])));

/** The app ended with no event at all (its process killed) and started again over the device's files, as choose keeps them; when
    through is not negative, the plugin writes that many files of store/ and leaves every later write of store/ unanswered (the
    copy stops there, as a killed app's does), and window.__copyHeld counts the writes it held */
async function restart(page, choose, through) {
  const context = page.context();
  const files = choose(await page.evaluate(() => [...window.__android.files.entries()]));
  await page.evaluate(() => {
    for (const type of ['pagehide', 'visibilitychange', 'beforeunload', 'unload', 'freeze'])
      window.addEventListener(type, event => event.stopImmediatePropagation(), true);
  });
  await page.close();
  const next = await context.newPage();
  await androidInsets(next);
  await next.addInitScript(([kept, through]) => {
    window.__deviceFilesReplace(kept);
    if (through < 0) return;
    const fs = window.Capacitor.Plugins.Filesystem;
    const write = fs.writeFile;
    let left = through;
    fs.writeFile = options => {
      if (String(options && options.path).startsWith('store/')) {
        if (left === 0) { window.__copyHeld = (window.__copyHeld || 0) + 1; return new Promise(() => {}); }
        left -= 1;
      }
      return write.call(fs, options);
    };
  }, [files, through]);
  await next.goto('/');
  return next;
}

// a listing that walked every file of the device made a restore of many words quadratic in them (quire#1523)
test('the stand-in lists a folder from its own names, without reading the other files of the device', async ({ page }, testInfo) => {
  test.skip(!onAndroid(testInfo), 'only the app keeps its store in files');
  await page.goto('/');
  await expect.poll(() => storedNames(page)).toContain('migrated');
  const seen = await page.evaluate(async () => {
    const files = window.__android.files, fs = window.Capacitor.Plugins.Filesystem;
    let walks = 0;
    for (const walk of ['keys', 'values', 'entries', 'forEach', Symbol.iterator]) {
      const own = files[walk];
      files[walk] = (...args) => { walks += 1; return own.apply(files, args); };
    }
    const names = async path => (await fs.readdir({ path, directory: 'DATA' })).files.map(file => file.name).sort();
    const write = path => fs.writeFile({ path, data: 'AAAA', directory: 'DATA', recursive: true });
    await write('listed/one.tmp');
    await fs.rename({ from: 'listed/one.tmp', to: 'listed/one', directory: 'DATA', toDirectory: 'DATA' });
    await write('listed/deep/two');
    await write('listed/deep/three');
    const made = await names('listed'), top = (await names('')).includes('listed');
    await fs.deleteFile({ path: 'listed/deep/two', directory: 'DATA' });
    const less = await names('listed');
    await fs.deleteFile({ path: 'listed/deep/three', directory: 'DATA' });
    const last = await names('listed');
    await fs.deleteFile({ path: 'listed/one', directory: 'DATA' });
    const gone = await names('listed').then(() => 'listed', error => error.message);
    return { made, top, less, last, gone, topAfter: (await names('')).includes('listed'), walks };
  });
  expect(seen).toEqual({ made: ['deep', 'one'], top: true, less: ['deep', 'one'], last: ['one'], gone: 'Folder does not exist', topAfter: false, walks: 0 });
});

/** A chain of the device's calls as the app makes one: a file written and read, the read held until window.releaseChain() lets it answer, and 100 files written after it */
async function chainHeld(page) {
  await page.goto('/');
  await expect.poll(() => storedNames(page)).toContain('migrated');
  await page.evaluate(() => {
    const fs = window.Capacitor.Plugins.Filesystem, directory = 'DATA';
    // no database to wait for: what the helpers wait for is the files alone
    indexedDB.databases = async () => [];
    window.__deviceFilesHold = (go, { path }) => { if (path === 'chain/0') window.releaseChain = go; else go(); };
    const write = path => fs.writeFile({ path, data: 'AAAA', directory, recursive: true });
    write('chain/0').then(() => fs.readFile({ path: 'chain/0', directory })).then(async () => {
      for (let link = 1; link <= 100; link++) await write(`chain/${link}`);
    });
  });
  await expect.poll(() => page.evaluate(() => typeof window.releaseChain)).toBe('function');
}

const chainFiles = page => page.evaluate(() => [...window.__android.files.keys()].filter(path => path.startsWith('chain/')).length);

// held, not timed: a chain's read is held, so an evaluate asked after the helper's is answered first only if the helper waits for the chain (quire#1523)
test('the wait for the writes the app started waits for the device calls of a chain, the one open and those after it', async ({ page }, testInfo) => {
  test.skip(!onAndroid(testInfo), 'only the app keeps its store in files');
  await chainHeld(page);
  let over = false;
  const done = writesDone(page).then(() => { over = true; });
  await page.evaluate(() => {});
  expect(over, 'the wait is over with a device call open').toBe(false);
  await page.evaluate(() => window.releaseChain());
  await done;
  expect(await chainFiles(page)).toBe(101);
});

test('a reload waits for the device calls of a chain, and every file of it is there after', async ({ page }, testInfo) => {
  test.skip(!onAndroid(testInfo), 'only the app keeps its store in files');
  await chainHeld(page);
  let asked = false;
  const own = page.reload.bind(page);
  page.reload = (...options) => { asked = true; return own(...options); };
  const done = reload(page);
  await page.evaluate(() => {});
  expect(asked, 'the page is reloaded with a device call open').toBe(false);
  await page.evaluate(() => window.releaseChain());
  await done;
  expect(await chainFiles(page)).toBe(101);
});

// the app closed and opened again while a file is written over (a chain of calls): what it wrote last is what the next start finds, not a copy taken before (quire#1523)
for (const how of ['quit', 'killed']) {
  test(`the app opened again (${how}) has the file as it was written last, a device call open as it is asked`, async ({ page }, testInfo) => {
    test.skip(!onAndroid(testInfo), 'only the app keeps its store in files');
    await chainHeld(page);
    await page.evaluate(() => {
      const fs = window.Capacitor.Plugins.Filesystem, directory = 'DATA';
      const own = window.releaseChain;
      window.releaseChain = () => { fs.writeFile({ path: 'chain/0', data: 'BBBB', directory, recursive: true }); own(); };
    });
    // the page's own close, once asked, is held until the read is let go, so the page still answers
    let asked = false;
    const own = page.close.bind(page), letGo = Promise.withResolvers();
    page.close = async (...options) => { asked = true; await letGo.promise; return own(...options); };
    const opened = relaunch(page, how);
    await page.evaluate(() => {});
    await page.evaluate(() => {});
    expect(asked, 'the page is closed with a device call open').toBe(false);
    await page.evaluate(() => window.releaseChain());
    letGo.resolve();
    const next = await opened;
    expect(await next.evaluate(() => window.__android.files.get('chain/0'))).toBe('BBBB');
    expect(await chainFiles(next)).toBe(101);
  });
}

// a read of IndexedDB comes after the writes asked before it, and a change stops the app: each in the app only when no call of its is open (quire#1523)
for (const [what, asked] of [
  ['a read of the store', page => storeRecords(page, { pattern: '^set$', bytes: false })],
  ['a change of the store behind the app', page => put(page, 'sync-state', null)],
]) {
  test(`${what} waits for the device calls of a chain, and every file of it is there after`, async ({ page }, testInfo) => {
    test.skip(!onAndroid(testInfo), 'only the app keeps its store in files');
    await chainHeld(page);
    let over = false;
    const done = asked(page).then(() => { over = true; });
    // the helper asks the page twice, the second time once the first is answered
    for (let ask = 0; ask < 3; ask++) await page.evaluate(() => {});
    expect(over, 'the store is asked with a device call open').toBe(false);
    await page.evaluate(() => window.releaseChain());
    await done;
    expect(await chainFiles(page)).toBe(101);
  });
}

/** The files the app has under outside/ (the book's outside copies, its styles, quire#1474), by name, with their data as the
    plugin keeps it (base64): not a temporary file */
const outsideFiles = page => page.evaluate(() => Object.fromEntries([...window.__android.files.entries()]
  .filter(([path]) => path.startsWith('outside/') && !path.endsWith('.tmp'))
  .map(([path, data]) => [path.slice(8), data])));

/** The bytes the second IndexedDB database, bats-outside, holds under each key, as base64 (none when it holds none) */
const outsideIdbValues = (page, keys) => page.evaluate(keys => new Promise((resolve, reject) => {
  const opened = indexedDB.open('bats-outside', 1);
  opened.onupgradeneeded = () => opened.result.createObjectStore('files');
  opened.onerror = () => reject(opened.error);
  opened.onsuccess = () => {
    const db = opened.result;
    const store = db.transaction('files').objectStore('files');
    const values = {};
    let left = keys.length;
    if (!left) { db.close(); resolve(values); return; }
    for (const key of keys) {
      const request = store.get(key);
      request.onsuccess = () => {
        const value = request.result;
        values[key] = value === undefined ? null : btoa(String.fromCharCode(...new Uint8Array(value)));
        if (--left === 0) { db.close(); resolve(values); }
      };
      request.onerror = () => { db.close(); reject(request.error); };
    }
  };
}), keys);

/** The bytes IndexedDB holds under each key, as base64 (none when it holds none) */
const idbValues = (page, keys) => page.evaluate(keys => new Promise((resolve, reject) => {
  const opened = indexedDB.open('bats');
  opened.onerror = () => reject(opened.error);
  opened.onsuccess = () => {
    const db = opened.result;
    const store = db.transaction('kv').objectStore('kv');
    const values = {};
    let left = keys.length;
    if (!left) { db.close(); resolve(values); return; }
    for (const key of keys) {
      const request = store.get(key);
      request.onsuccess = () => {
        const value = request.result;
        values[key] = value === undefined ? null : btoa(String.fromCharCode(...new Uint8Array(value.buffer ?? value, value.byteOffset ?? 0, value.byteLength)));
        if (--left === 0) { db.close(); resolve(values); }
      };
      request.onerror = () => { db.close(); reject(request.error); };
    }
  };
}), keys);

test('records an app of before kept in IndexedDB are moved to files at start, its outside copies too, the marker last, and a copy cut short is made again whole (quire#1459, quire#1474)', async ({ page }, testInfo) => {
  await start(page);
  await readBook(page, { title: 'Moved', author: 'Store Tests', rawChapters: chapters(2) });
  await selectText(page, 0, 8);
  await selectionButton(page, 'Highlight').click();
  await expect.poll(() => marks(page)).toEqual({ size: 1, text: 'Para 1.0' });
  await openSettings(page);
  await page.getByRole('button', { name: 'Sepia theme', exact: true }).click();
  await expect.poll(() => rootClass(page)).toContain('th-sepia');
  await page.keyboard.press('Escape');
  await toLibrary(page);
  if (!onAndroid(testInfo)) {
    // a browser: IndexedDB is the store, and nothing is moved (no file of store/, the marker included)
    await expect.poll(() => idbKeys(page)).toContain('set');
    expect(await page.evaluate(() => [...window.__deviceFiles.keys()].filter(path => path.startsWith('store/')))).toEqual([]);
    await reload(page);
    await expect.poll(() => rootClass(page)).toContain('th-sepia');
    return;
  }
  // the records as this app wrote them: the settings, the library's and the highlight's, each a file
  await syncEnded(page);
  const kept = await keyFiles(page);
  const names = Object.keys(kept);
  expect(names).toContain('set');
  expect(names.some(name => name.startsWith('library%2F'))).toBe(true);
  expect(names.some(name => /^a[0-9a-f]{14}$/.test(name))).toBe(true);
  // an app of before: the same records in IndexedDB, and no file of store/
  await page.evaluate(records => new Promise((resolve, reject) => {
    const opened = indexedDB.open('bats');
    opened.onerror = () => reject(opened.error);
    opened.onsuccess = () => {
      const db = opened.result;
      const tx = db.transaction('kv', 'readwrite');
      for (const [name, data] of Object.entries(records))
        tx.objectStore('kv').put(Uint8Array.from(atob(data), c => c.charCodeAt(0)), decodeURIComponent(name));
      tx.oncomplete = () => { db.close(); resolve(); };
      tx.onerror = () => { db.close(); reject(tx.error); };
    };
  }), kept);
  // the book's file (b and the book's id, quire#1474's key family) is one of them, and the copy takes it too
  const isBookKey = key => /^b[0-9a-f]{14}$/.test(key);
  const bookKey = names.find(isBookKey);
  expect(bookKey, "the book's file is a file of store/").toBeTruthy();
  const bookBytes = kept[bookKey];
  const copied = kept;
  // the book's outside copy (its file, for the renderer: quire#1474), a file of outside/ as this app wrote it; an app of before
  // kept it in the second IndexedDB database, bats-outside
  await expect.poll(async () => Object.keys(await outsideFiles(page)), { message: "the book's outside copy is a file of outside/" }).toEqual([bookKey]);
  const outside = await outsideFiles(page);
  await page.evaluate(records => new Promise((resolve, reject) => {
    const opened = indexedDB.open('bats-outside', 1);
    opened.onupgradeneeded = () => opened.result.createObjectStore('files');
    opened.onerror = () => reject(opened.error);
    opened.onsuccess = () => {
      const db = opened.result;
      const tx = db.transaction('files', 'readwrite');
      for (const [name, data] of Object.entries(records))
        tx.objectStore('files').put(Uint8Array.from(atob(data), c => c.charCodeAt(0)), decodeURIComponent(name));
      tx.oncomplete = () => { db.close(); resolve(); };
      tx.onerror = () => { db.close(); reject(tx.error); };
    };
  }), outside);
  const withoutAppFiles = files => files.filter(([path]) => !path.startsWith('store/') && !path.startsWith('outside/'));
  // the copy cut short after two files: those two are there, whole, and there is no marker
  const cut = await restart(page, withoutAppFiles, 2);
  await expect.poll(() => cut.evaluate(() => window.__copyHeld || 0), { message: 'the copy reached its third file' }).toBe(1);
  const partial = await keyFiles(cut);
  expect(Object.keys(partial)).toHaveLength(2);
  // the copy takes every key IndexedDB holds (the book's file and cover too), so each file is compared with its own key
  const partialSource = await idbValues(cut, Object.keys(partial).map(name => decodeURIComponent(name)));
  for (const [name, data] of Object.entries(partial)) expect(data, name).toBe(partialSource[decodeURIComponent(name)]);
  expect(await cut.evaluate(() => window.__android.files.has('store/migrated'))).toBe(false);
  // the outside copies are copied after the store's keys, so none is there yet
  expect(await outsideFiles(cut)).toEqual({});
  // the next start copies every record again, and writes the marker last
  const moved = await restart(cut, files => files, -1);
  await expect(card(moved, 'Moved')).toBeVisible();
  await expect.poll(() => rootClass(moved)).toContain('th-sepia');
  await expect.poll(() => moved.evaluate(() => window.__android.files.has('store/migrated'))).toBe(true);
  const calls = await moved.evaluate(() => window.__android.calls.filter(c => c.plugin === 'Filesystem')
    .map(c => ({ method: c.method, path: c.options.path ?? null, to: c.options.to ?? null, data: c.options.data ?? null })));
  const marker = calls.findIndex(c => c.method === 'rename' && c.to === 'store/migrated');
  expect(marker, 'the marker is written').toBeGreaterThan(-1);
  for (const name of Object.keys(copied)) {
    const path = `store/${name}`;
    // before the marker: the record written whole (its very bytes), renamed over its file, and read back
    const written = calls.slice(0, marker).filter(c => c.method === 'writeFile' && c.path === `${path}.tmp`).pop();
    expect(written?.data, `${name} written before the marker`).toBe(copied[name]);
    const renamed = calls.slice(0, marker).findLastIndex(c => c.method === 'rename' && c.to === path);
    expect(renamed, `${name} renamed before the marker`).toBeGreaterThan(-1);
    expect(calls.slice(renamed, marker).some(c => c.method === 'readFile' && c.path === path), `${name} read back before the marker`).toBe(true);
  }
  // and each outside copy the same way, to its file of outside/, after every key of the store and before the marker
  const lastStoreRename = calls.slice(0, marker).findLastIndex(c => c.method === 'rename' && Object.keys(copied).some(name => c.to === `store/${name}`));
  for (const name of Object.keys(outside)) {
    const path = `outside/${name}`;
    const written = calls.slice(0, marker).filter(c => c.method === 'writeFile' && c.path === `${path}.tmp`).pop();
    expect(written?.data, `${path} written before the marker`).toBe(outside[name]);
    const renamed = calls.slice(0, marker).findLastIndex(c => c.method === 'rename' && c.to === path);
    expect(renamed, `${path} renamed after the store's keys, before the marker`).toBeGreaterThan(lastStoreRename);
    expect(calls.slice(renamed, marker).some(c => c.method === 'readFile' && c.path === path), `${path} read back before the marker`).toBe(true);
  }
  // nothing was lost: the highlight is there, and IndexedDB still holds every record as it was
  await openBook(moved, 'Moved');
  await expect.poll(() => marks(moved)).toEqual({ size: 1, text: 'Para 1.0' });
  // the book's file is a file of store/ under its own key, its bytes those IndexedDB holds
  expect((await keyFiles(moved))[bookKey], `store/${bookKey}`).toBe(bookBytes);
  const stillInIndexedDB = await idbValues(moved, Object.keys(copied).map(name => decodeURIComponent(name)));
  for (const name of Object.keys(copied)) expect(stillInIndexedDB[decodeURIComponent(name)], name).toBe(copied[name]);
  // the outside copy is a file of outside/ with the bytes bats-outside holds, which still holds them
  expect(await outsideFiles(moved), 'outside/').toEqual(outside);
  const outsideStill = await outsideIdbValues(moved, Object.keys(outside).map(name => decodeURIComponent(name)));
  for (const name of Object.keys(outside)) expect(outsideStill[decodeURIComponent(name)], `bats-outside ${name}`).toBe(outside[name]);
});

// quire#1460: when the library's records are gone (the app's files lost, or a browser's store), the backup the device kept is
// offered for restoring, and with nothing to restore the failure's report names each store that held nothing (#1457's words).
// Deterministic: the app is killed with no event, the store's records are taken away while it is not running, and the next
// start's answers are waited for by what it shows.

/** Whether the view kept for the next start names a book: its first four bytes, the book's key (little-endian), not negative */
async function viewNamesBook(page) {
  const { view } = await storeRecords(page, { pattern: '^view$' });
  if (!view) return false;
  const bytes = Uint8Array.from(view);
  return bytes.length >= 4 && new DataView(bytes.buffer).getInt32(0, true) >= 0;
}

/** The app killed with no event and started again with the library's records gone: in the app every file of store/ (and,
    unless backupKept, the backup/ that Auto Backup keeps) is taken from the device's files; in a browser the records kv keeps in
    IndexedDB (the library's, the settings and a book's annotations) are deleted. The view kept for a reload stays */
async function restartLost(page, testInfo, { backupKept }) {
  if (onAndroid(testInfo)) return restart(page, files => files.filter(([path]) => (path === 'store/view' || !path.startsWith('store/')) && (backupKept || !path.startsWith('backup/'))), -1);
  const context = page.context();
  await page.evaluate(() => {
    for (const type of ['pagehide', 'visibilitychange', 'beforeunload', 'unload', 'freeze'])
      window.addEventListener(type, event => event.stopImmediatePropagation(), true);
  });
  const deleted = await page.evaluate(() => new Promise((resolve, reject) => {
    const opened = indexedDB.open('bats');
    opened.onerror = () => reject(opened.error);
    opened.onsuccess = () => {
      const db = opened.result;
      const tx = db.transaction('kv', 'readwrite');
      let count = 0;
      tx.objectStore('kv').openCursor().onsuccess = event => {
        const cursor = event.target.result;
        if (!cursor) return;
        const key = String(cursor.key);
        if (key.startsWith('library/') || key === 'set' || /^a[0-9a-f]{14}$/.test(key)) { cursor.delete(); count++; }
        cursor.continue();
      };
      tx.oncomplete = () => { db.close(); resolve(count); };
      tx.onerror = () => { db.close(); reject(tx.error); };
    };
  }));
  expect(deleted, 'the library\'s records and the settings were in IndexedDB').toBeGreaterThan(1);
  await page.close();
  const next = await context.newPage();
  await next.goto('/');
  return next;
}

test('the library\'s records gone with no backup to restore: the failure says so, and its report names each store that held nothing (quire#1460) and the device\'s facts (quire#1479)', async ({ page, context }, testInfo) => {
  await context.grantPermissions(['clipboard-read', 'clipboard-write']);
  await start(page);
  await readBook(page, { title: 'Gone', author: 'Store Tests', rawChapters: chapters(2) });
  await openSettings(page);
  await page.getByRole('button', { name: 'Sepia theme', exact: true }).click();
  await expect.poll(() => rootClass(page)).toContain('th-sepia');
  await page.keyboard.press('Escape');
  // the settings are stored, and the view kept for the next start is the book
  if (onAndroid(testInfo)) await expect.poll(() => storedNames(page)).toContain('set');
  else await expect.poll(() => idbKeys(page)).toContain('set');
  await expect.poll(() => viewNamesBook(page)).toBe(true);
  const next = await restartLost(page, testInfo, { backupKept: false });
  const alert = next.getByRole('alert');
  await expect(alert).toContainText('Your library is no longer stored on this device');
  await expect(card(next, 'Gone')).toHaveCount(0);
  await expect(dialog(next, 'Restore your library?')).toHaveCount(0);
  const report = await copiedReport(next);
  expect(report).toContain('Failure: LibraryLost');
  expect(report).toMatch(/\nLibrary records: 0\n/);
  expect(report).toMatch(/\nSettings: empty\n/);
  expect(report).toMatch(/\nKept view: held\n/);
  expect(report).toMatch(deviceFacts(onAndroid(testInfo)));
});

/** How long the reader rests on a place before the app makes its CFI and saves the library (PLACE_CFI_REST_MS of src/reader.bats) */
const PLACE_REST_MS = 1500;

// the save the reader's rest makes is held until the records are taken away, then let go before the page closes: the order a
// loaded machine gave (quire#1564)
test('a save of the library the app comes to after its records are taken away is not kept: the next start finds them gone', async ({ page }, testInfo) => {
  test.skip(onAndroid(testInfo), "in the app the next start has the files the test chose, whatever the app writes after them");
  await page.addInitScript(rest => {
    const set = window.setTimeout;
    window.heldSaves = [];
    window.setTimeout = function (callback, delay, ...given) {
      if (delay === rest) { window.heldSaves.push(callback); return 0; }
      return set.call(window, callback, delay, ...given);
    };
  }, PLACE_REST_MS);
  await start(page);
  await readBook(page, { title: 'Gone Late', author: 'Store Tests', rawChapters: chapters(2) });
  await openSettings(page);
  await page.getByRole('button', { name: 'Sepia theme', exact: true }).click();
  await expect.poll(() => idbKeys(page)).toContain('set');
  await expect.poll(() => viewNamesBook(page)).toBe(true);
  await expect.poll(() => page.evaluate(() => window.heldSaves.length), { message: 'a save waits for the reader to rest' }).toBeGreaterThan(0);
  const close = page.close.bind(page);
  page.close = async (...options) => {
    await page.evaluate(() => {
      const transaction = IDBDatabase.prototype.transaction;
      window.savesAsked = 0;
      IDBDatabase.prototype.transaction = function (stores, mode, ...given) {
        if (mode === 'readwrite') window.savesAsked += 1;
        return transaction.call(this, stores, mode, ...given);
      };
      for (const save of window.heldSaves.splice(0)) save();
    });
    await expect.poll(() => page.evaluate(() => window.savesAsked), { message: 'the app saved the library behind the test' }).toBeGreaterThan(0);
    await writesDone(page);
    return close(...options);
  };
  const next = await restartLost(page, testInfo, { backupKept: false });
  await expect(next.getByRole('alert')).toContainText('Your library is no longer stored on this device');
  await expect(card(next, 'Gone Late')).toHaveCount(0);
});

/** The books of the backup the app keeps for Auto Backup (backup/quire-sync.json), as its JSON has them */
const backedUpBooks = page => page.evaluate(() => {
  const data = window.__android.files.get('backup/quire-sync.json');
  return data ? JSON.parse(atob(data)).books : [];
});

test('the app\'s files gone and the backup Auto Backup keeps there: its restore is offered, and Restore puts it back (quire#1460)', async ({ page }, testInfo) => {
  test.skip(!onAndroid(testInfo), "the app's files and the backup Android's Auto Backup keeps are the app's: a browser has neither");
  await start(page);
  await readBook(page, { title: 'Backed Up', author: 'Store Tests', rawChapters: chapters(2) });
  await selectText(page, 0, 8);
  await selectionButton(page, 'Highlight').click();
  await expect.poll(() => marks(page)).toEqual({ size: 1, text: 'Para 1.0' });
  // the app put in the background: a sync writes the backup, the highlight in it
  await hide(page);
  await expect.poll(async () => (await backedUpBooks(page)).map(book => (book.annotations || []).length)).toEqual([1]);
  await expect.poll(() => viewNamesBook(page)).toBe(true);
  const next = await restartLost(page, testInfo, { backupKept: true });
  const offer = dialog(next, 'Restore your library?');
  await expect(offer).toContainText('the device kept a backup of it');
  // the restore is offered in place of the failure, which says none was found
  await expect(next.getByText('Quire found none of its books here')).toHaveCount(0);
  await offer.getByRole('button', { name: 'Restore' }).click();
  const restored = dialog(next, 'Backup restored');
  await expect(restored).toContainText('Restored 1 highlight or bookmark');
  await expect(restored).toContainText('1 book in the backup is not in your library');
});

test('the marker gone from a store the app kept, and the backup its sync wrote there: the next start offers no restore (quire#1474)', async ({ page }, testInfo) => {
  test.skip(!onAndroid(testInfo), "the marker and the backup Android's Auto Backup keeps are the app's files: a browser has neither");
  await start(page);
  await syncEnded(page);
  await expect.poll(() => page.evaluate(() => window.__android.files.has('backup/quire-sync.json')), { message: 'the sync wrote the backup' }).toBe(true);
  // a start that finds no marker, IndexedDB empty and the files holding the store a start before began
  await put(page, 'migrated', null);
  await reloadSettled(page);
  await expect(libraryShown(page)).toBeVisible();
  await expect.poll(() => page.evaluate(() => window.__android.files.has('store/migrated')), { message: 'the marker written again' }).toBe(true);
  await expect(dialog(page, 'Restore your library?')).toHaveCount(0);
  // the library takes a click: no dialog is over it
  await libraryMenu(page);
});
