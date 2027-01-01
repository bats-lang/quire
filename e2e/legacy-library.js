// The old whole-library record "lib" (QLB1 to QLB6) and the store it is in,
// as the specs that convert it need them (library-records.spec.js,
// stability.spec.js).


import { test, expect } from './fixtures.js';
import { reload } from './helpers.js';

/* ---------------- the old record, as each version of it wrote it ---------------- */

const int32 = n => { const b = new Uint8Array(4); new DataView(b.buffer).setInt32(0, n, true); return [...b]; };
const text = s => { const e = new TextEncoder().encode(s); return [e.length, ...e]; };

/** The bytes "lib" held at version 1 to 6: collections (from version 3) and books */
export function legacyLibrary(version, collections, books) {
  const out = [...'QLB'].map(c => c.charCodeAt(0));
  out.push(48 + version);
  if (version >= 3) {
    out.push(collections.length);
    for (const name of collections) out.push(...text(name));
  }
  for (const b of books) {
    out.push(...int32(b.idHigh), ...int32(b.idLow), ...text(b.title), ...text(b.author));
    out.push(...int32(b.shelf ?? 0), ...int32(b.added ?? 100), ...int32(b.opened ?? 0), ...int32(b.chapter ?? 0),
      ...int32(b.chapters ?? 0), ...int32(b.page ?? 0), ...int32(b.pages ?? 0), ...int32(b.anchor ?? -1),
      ...int32(b.size ?? 1000), ...int32((b.cover ?? 0) + (b.done ? 256 : 0)));
    if (version >= 2) out.push(...text(b.series ?? ''), ...int32(b.number ?? 0));
    if (version >= 3) out.push(...int32(b.collections ?? 0));
    if (version >= 4) out.push(...int32(b.minutes ?? 0), ...int32(b.pagesRead ?? 0), ...int32(b.finished ?? 0));
    if (version >= 5) out.push(...int32(b.shelfModified ?? 0), ...int32(b.collectionsModified ?? 0),
      ...int32(b.finishedModified ?? 0), ...int32(b.minutesElsewhere ?? 0), ...int32(b.pagesElsewhere ?? 0));
    if (version >= 6) out.push(...int32(b.placeModified ?? 0), ...int32(b.placeDeclined ?? 0));
  }
  return Uint8Array.from(out);
}

export const hex7 = n => n.toString(16).padStart(7, '0');
export const bookKey = b => `library/book/${hex7(b.idHigh)}${hex7(b.idLow)}`;

/* ---------------- the records' chunks ---------------- */

const crcTable = Array.from({ length: 256 }, (_, n) => {
  let c = n;
  for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
  return c >>> 0;
});
const crc32 = bytes => {
  let c = 0xffffffff;
  for (const b of bytes) c = crcTable[(c ^ b) & 255] ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
};
export const le32 = n => [n & 255, (n >>> 8) & 255, (n >>> 16) & 255, (n >>> 24) & 255];

/** The chunks of a record: its tag and its bytes whole (length, tag, data, CRC) */
export function chunksOf(record) {
  const out = [];
  for (let at = 7; at + 8 <= record.length;) {
    const length = record[at] + record[at + 1] * 256 + record[at + 2] * 65536 + record[at + 3] * 16777216;
    out.push({ tag: String.fromCharCode(...record.slice(at + 4, at + 8)), bytes: record.slice(at, at + 12 + length) });
    at += 12 + length;
  }
  return out;
}

/** A chunk of tag with data */
export const chunk = (tag, data) => {
  const body = [...tag].map(c => c.charCodeAt(0)).concat(data);
  return [...le32(data.length), ...body, ...le32(crc32(body))];
};

/* ---------------- the store, seen from the page ---------------- */

/** The keys the app's sync copy describes (the library's records, the settings and the annotations): a change to one
    behind the app's back drops that copy (put, below) */
const inSyncCopy = key => key.startsWith('library/') || key === 'set' || key === 'settings' || /^(a|annotations\/)[0-9a-f]{14}$/.test(key);

/** Whether the page is the app (a native Capacitor with a Filesystem, whichever project or spec plays it): there bridge's
    kv keeps every key in a file of store/ (quire#1458, and quire#1474's stored_file for the rest); in a browser IndexedDB */
const isApp = page => page.evaluate(() => {
  const capacitor = window.Capacitor;
  return !!(capacitor && typeof capacitor.isNativePlatform === 'function' && capacitor.isNativePlatform() && capacitor.Plugins && capacitor.Plugins.Filesystem);
});

/** The file of store/ bridge's kv names a key with: every byte but A-Z, a-z, 0-9, '_' and '-' percent-escaped */
const storePath = key => 'store/' + [...new TextEncoder().encode(key)].map(c =>
  (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c === 95 || c === 45
    ? String.fromCharCode(c) : '%' + c.toString(16).toUpperCase().padStart(2, '0')).join('');

/** The store's keys whose name matches pattern (a RegExp's source; every key when null), each with its bytes as numbers
    when bytes is true (else null), read where the app keeps them: in the app the files of store/, read through the page's
    Filesystem plugin, so the files are the device's whoever plays it (fixtures.js's deviceFiles, or a spec's own, as
    sync-stores.js's); in a browser IndexedDB */
export async function storeRecords(page, { pattern = null, bytes = true } = {}) {
  if (await isApp(page)) return page.evaluate(async ({ pattern, bytes }) => {
    // after the app's calls that are open, as an IndexedDB read comes after the writes asked before it (deviceCalls of quiet.js, quire#1523)
    await window.__deviceFilesRested();
    const wanted = pattern === null ? () => true : key => new RegExp(pattern).test(key);
    // the fixture's device is read past the app's calls, which answer nothing once put has stopped it
    const fs = window.Capacitor.Plugins.Filesystem === window.__deviceFilesystem ? window.__deviceFilesDirect : window.Capacitor.Plugins.Filesystem;
    const records = {};
    const top = (await fs.readdir({ path: '', directory: 'DATA' })).files.map(f => (typeof f === 'object' ? f.name : f));
    if (!top.includes('store')) return records;
    for (const entry of (await fs.readdir({ path: 'store', directory: 'DATA' })).files) {
      const name = typeof entry === 'object' ? entry.name : entry;
      // a key's file (bridge's kv names it so), not a temporary one or the journal
      if (!/^([A-Za-z0-9_-]|%[0-9A-F]{2})+$/.test(name)) continue;
      const key = decodeURIComponent(name);
      if (!wanted(key)) continue;
      records[key] = bytes ? [...atob((await fs.readFile({ path: `store/${name}`, directory: 'DATA' })).data)].map(c => c.charCodeAt(0)) : null;
    }
    return records;
  }, { pattern, bytes });
  return page.evaluate(async ({ pattern, bytes }) => {
    const wanted = pattern === null ? () => true : key => new RegExp(pattern).test(key);
    const records = {};
    // opening a database that does not exist would create it empty
    if (!(await indexedDB.databases()).some(d => d.name === 'bats')) return records;
    const db = await new Promise((resolve, reject) => {
      const request = indexedDB.open('bats');
      request.onsuccess = () => resolve(request.result);
      request.onerror = () => reject(request.error);
    });
    if (!db.objectStoreNames.contains('kv')) { db.close(); return records; }
    const [keys, values] = await new Promise((resolve, reject) => {
      const tx = db.transaction('kv', 'readonly');
      const keysRequest = tx.objectStore('kv').getAllKeys();
      const valuesRequest = bytes ? tx.objectStore('kv').getAll() : null;
      tx.oncomplete = () => resolve([keysRequest.result, valuesRequest ? valuesRequest.result : []]);
      tx.onerror = () => reject(tx.error);
    });
    db.close();
    for (let i = 0; i < keys.length; i++) {
      const key = typeof keys[i] === 'string' ? keys[i] : new TextDecoder().decode(keys[i]);
      if (!wanted(key)) continue;
      if (!bytes) { records[key] = null; continue; }
      const value = values[i];
      const buffer = value instanceof Blob ? await value.arrayBuffer()
        : value instanceof ArrayBuffer ? value
        : value.buffer.slice(value.byteOffset, value.byteOffset + value.byteLength);
      records[key] = [...new Uint8Array(buffer)];
    }
    return records;
  }, { pattern, bytes });
}

/** Every key of the store with its bytes as numbers */
export const store = page => storeRecords(page);

/** The store's keys whose name matches pattern (a RegExp), where the app keeps them */
export const storeKeys = async (page, pattern) => Object.keys(await storeRecords(page, { pattern: pattern.source, bytes: false }));

/** The app of a browser's page stopped for its store, as window.__deviceFilesStop stops the fixture's device: a transaction it asks
    of a database it has open never answers and changes nothing, so a save it comes to later (the reader's rest, a timer) does not
    write over what a spec changes behind its back; the transactions it asked before run first, in the store's order. A database
    opened after the stop is the spec's. The page started again is not stopped (quire#1564) */
export async function stopStore(page) {
  await page.evaluate(() => {
    if (window.__storeStopped) return;
    window.__storeStopped = true;
    const { open } = IDBFactory.prototype;
    const { transaction } = IDBDatabase.prototype;
    const opened = new WeakSet();
    IDBFactory.prototype.open = function (...given) {
      const request = open.apply(this, given);
      const mine = () => opened.add(request.result);
      request.addEventListener('upgradeneeded', mine);
      request.addEventListener('success', mine);
      return request;
    };
    const unanswered = new Proxy({}, { get: () => () => ({}) });
    IDBDatabase.prototype.transaction = function (...given) {
      return opened.has(this) ? transaction.apply(this, given) : { objectStore: () => unanswered };
    };
  });
}

/** Puts bytes under key (null: deletes the key), where the app keeps it; the app is stopped first (in the app, on the fixture's
    device), so a spec starts it again after its changes. With appRuns it is not: the change is one another tab makes while this
    one goes on, and what this one saves next meets it */
export async function put(page, key, bytes, { appRuns = false } = {}) {
  if (await isApp(page)) {
    await page.evaluate(async ({ path, bytes, dropSyncCopy, appRuns }) => {
      // the writes the app has started are kept before it is stopped (deviceCalls of quiet.js, quire#1523)
      await window.__deviceFilesRested();
      const device = window.Capacitor.Plugins.Filesystem === window.__deviceFilesystem;
      // the fixture's device: the app is stopped first, as a store is changed behind an app that is not running (its sync as
      // the page hides at the reload that follows would write the library it holds over the change), and the change made
      // past it
      if (device && !appRuns) window.__deviceFilesStop();
      const fs = device ? window.__deviceFilesDirect : window.Capacitor.Plugins.Filesystem;
      // the sync copy the fixture's device keeps describes the library as it was, so a record changed behind the app's back
      // drops it (a spec that plays its own files keeps its sync copy, which is its store)
      if (dropSyncCopy && device) {
        const names = (await fs.readdir({ path: '', directory: 'DATA' })).files.map(f => (typeof f === 'object' ? f.name : f));
        const backups = names.includes('backup') ? (await fs.readdir({ path: 'backup', directory: 'DATA' })).files.map(f => (typeof f === 'object' ? f.name : f)) : [];
        if (backups.includes('quire-sync.json')) await fs.deleteFile({ path: 'backup/quire-sync.json', directory: 'DATA' });
      }
      // a key not there is deleted as IndexedDB deletes one: nothing to do (the plugin rejects a delete of a missing file)
      const there = async () => {
        const top = (await fs.readdir({ path: '', directory: 'DATA' })).files.map(f => (typeof f === 'object' ? f.name : f));
        if (!top.includes('store')) return false;
        return (await fs.readdir({ path: 'store', directory: 'DATA' })).files.some(f => (typeof f === 'object' ? f.name : f) === path.slice(6));
      };
      if (bytes === null) { if (await there()) await fs.deleteFile({ path, directory: 'DATA' }); }
      else await fs.writeFile({ path, data: btoa(String.fromCharCode(...bytes)), directory: 'DATA', recursive: true });
    }, { path: storePath(key), bytes, dropSyncCopy: !appRuns && inSyncCopy(key), appRuns });
    return;
  }
  if (!appRuns) await stopStore(page);
  await page.evaluate(async ({ key, bytes }) => {
    const db = await new Promise((resolve, reject) => {
      const request = indexedDB.open('bats');
      request.onsuccess = () => resolve(request.result);
      request.onerror = () => reject(request.error);
    });
    await new Promise((resolve, reject) => {
      const tx = db.transaction('kv', 'readwrite');
      if (bytes === null) tx.objectStore('kv').delete(key);
      else tx.objectStore('kv').put(Uint8Array.from(bytes), key);
      tx.oncomplete = resolve;
      tx.onerror = () => reject(tx.error);
    });
    db.close();
  }, { key, bytes });
}

/** From now on a write of a key whose name matches pattern (a RegExp) is refused where the app keeps it, as when storage is
    full: in the app the Filesystem plugin rejects the write of its file (bridge's kv writes a key's file whole under its name
    and .tmp, then renames it), in a browser the IndexedDB put's transaction aborts (the one failure event the bridge listens for) */
export async function refuseWrites(page, pattern) {
  const app = await isApp(page);
  await page.evaluate(({ app, pattern }) => {
    const refused = key => new RegExp(pattern).test(key);
    if (app) {
      const fs = window.Capacitor.Plugins.Filesystem;
      const write = fs.writeFile;
      fs.writeFile = options => {
        const path = String(options && options.path);
        const name = path.startsWith('store/') && path.endsWith('.tmp') ? path.slice('store/'.length, -'.tmp'.length) : null;
        if (name !== null && refused(decodeURIComponent(name))) return Promise.reject(new Error('No space left on device'));
        return write.call(fs, options);
      };
      return;
    }
    const put = IDBObjectStore.prototype.put;
    IDBObjectStore.prototype.put = function (value, key) {
      if (refused(String(key))) {
        this.transaction.abort();
        return {};
      }
      return put.apply(this, arguments);
    };
  }, { app, pattern: pattern.source });
}

/** Removes every record of the library (as before it was converted) */
export async function forgetRecords(page) {
  for (const key of await storeKeys(page, /^library\//)) await put(page, key, null);
}

/** On the android project the app syncs as it opens (nothing chosen: Android's Auto Backup file is merged
    and written), and it writes the library's records, "rlog-elsewhere" and last "sync-last" as it ends.
    Those writes land when the sync does, not when the books show, so a spec that changes the store
    straight after the books show can have them land over its change (#515: the library/index the first
    load wrote after forgetRecords, so the next load found an index and no books and did not convert;
    and the renumbering of the books' ORDR the merge's save writes once a record is missing, after the
    snapshot a spec compares with). "sync-last" is written by the sync's end, after its saves, so a spec
    takes it away before it reloads and waits for it to be written again. Other projects do not sync. */
export async function syncEnded(page) {
  if (test.info().project.name !== 'android') return;
  await expect.poll(async () => (await storeKeys(page, /^sync-last$/)).length > 0, { message: 'the sync as the app opens has ended' }).toBe(true);
}

/** reload, and wait until the sync the app makes as it opens has ended */
export async function reloadSettled(page) {
  await put(page, 'sync-last', null);
  await reload(page);
  await syncEnded(page);
}

/** The report Copy details copies from the alert, once the device's facts that end it are answered (keyword: device-facts,
    quire#1479): they are read when the loss is found, and the report is made again as each answers */
export async function copiedReport(page) {
  const alert = page.getByRole('alert');
  let report = '';
  await expect.poll(async () => {
    await alert.getByRole('button', { name: 'Copy details' }).click();
    report = await page.evaluate(() => navigator.clipboard.readText());
    return report;
  }).not.toContain('being read');
  return report;
}

/** The device's facts as they end the report of a lost store, as the browser and the fixtures' app give them: the
    storage's estimate is Chromium's own, in a browser there is no package-info plugin, and the app's is the fixtures'
    (e2e/fixtures.js, androidApp) */
export function deviceFacts(inApp) {
  const none = 'not on this platform: there is no package-info plugin';
  const lines = inApp ? [
    'WebView version and date: com.google.android.webview version 140.0.7339.207, last updated 1764000000000 (milliseconds since 1970, as the package manager gave them)',
    'App installed: 1765000000000 (milliseconds since 1970, as the package manager gave them)',
    'App last updated: 1765500000000 (milliseconds since 1970, as the package manager gave them)',
    'Signing key fingerprint: 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef (SHA-256 of each signing certificate)',
    'App id: dev.middlefield.quire',
  ] : [
    `WebView version and date: ${none}`, `App installed: ${none}`, `App last updated: ${none}`, `Signing key fingerprint: ${none}`,
    `App id: ${none}`,
  ];
  const quoted = lines.map(line => line.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'));
  return new RegExp('\\nStorage quota and usage: [0-9]+ bytes used of a quota of [0-9]+ bytes\\n' + quoted.join('\\n') + '$');
}
