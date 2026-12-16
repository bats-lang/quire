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

/* ---------------- the store, seen from the page ---------------- */

/** The keys bridge's kv keeps in files in the android app (quire#1458): the library's records, the settings and the annotations;
    every other key is in IndexedDB, as before */
const inStoreFiles = key => key.startsWith('library/') || key === 'set' || /^a[0-9a-f]{14}$/.test(key);

/** Whether the page is the app, which keeps those keys in files (a native Capacitor with a Filesystem, whichever project or spec plays it) */
const isApp = page => page.evaluate(() => {
  const capacitor = window.Capacitor;
  return !!(capacitor && typeof capacitor.isNativePlatform === 'function' && capacitor.isNativePlatform() && capacitor.Plugins && capacitor.Plugins.Filesystem);
});

/** The files of store/ of the device, by key, with their bytes as numbers: read through the page's Filesystem plugin, so
    the files are the device's whoever plays it (fixtures.js's deviceFiles, or a spec's own, as sync-stores.js's) */
const files = page => page.evaluate(async () => {
  const fs = window.Capacitor.Plugins.Filesystem;
  const records = {};
  const top = (await fs.readdir({ path: '', directory: 'DATA' })).files.map(f => (typeof f === 'object' ? f.name : f));
  if (!top.includes('store')) return records;
  for (const entry of (await fs.readdir({ path: 'store', directory: 'DATA' })).files) {
    const name = typeof entry === 'object' ? entry.name : entry;
    // a key's file (bridge's kv names it so), not a temporary one or the journal
    if (!/^([A-Za-z0-9_-]|%[0-9A-F]{2})+$/.test(name)) continue;
    const { data } = await fs.readFile({ path: `store/${name}`, directory: 'DATA' });
    records[decodeURIComponent(name)] = [...atob(data)].map(c => c.charCodeAt(0));
  }
  return records;
});

/** Every key of the store with its bytes as numbers */
export async function store(page) {
  const kept = await isApp(page) ? await files(page) : {};
  return { ...kept, ...await stored(page) };
}

async function stored(page) {
  return page.evaluate(async () => {
    const db = await new Promise((resolve, reject) => {
      const request = indexedDB.open('bats');
      request.onsuccess = () => resolve(request.result);
      request.onerror = () => reject(request.error);
    });
    const [keys, values] = await new Promise((resolve, reject) => {
      const tx = db.transaction('kv', 'readonly');
      const keysRequest = tx.objectStore('kv').getAllKeys();
      const valuesRequest = tx.objectStore('kv').getAll();
      tx.oncomplete = () => resolve([keysRequest.result, valuesRequest.result]);
      tx.onerror = () => reject(tx.error);
    });
    db.close();
    const records = {};
    keys.forEach((key, i) => {
      const value = values[i];
      const bytes = value instanceof ArrayBuffer ? new Uint8Array(value) : new Uint8Array(value.buffer, value.byteOffset, value.byteLength);
      records[key] = [...bytes];
    });
    return records;
  });
}

/** Puts bytes under key (null: deletes the key) */
export async function put(page, key, bytes) {
  if (inStoreFiles(key) && await isApp(page)) {
    await page.evaluate(async ({ path, bytes }) => {
      const fs = window.Capacitor.Plugins.Filesystem;
      // the fixture's device: the sync copy it keeps describes the library as it was, so a record changed behind the app's
      // back drops it (a spec that plays its own files keeps its sync copy, which is its store)
      if (fs === window.__deviceFilesystem) {
        const names = (await fs.readdir({ path: '', directory: 'DATA' })).files.map(f => (typeof f === 'object' ? f.name : f));
        const backups = names.includes('backup') ? (await fs.readdir({ path: 'backup', directory: 'DATA' })).files.map(f => (typeof f === 'object' ? f.name : f)) : [];
        if (backups.includes('quire-sync.json')) await fs.deleteFile({ path: 'backup/quire-sync.json', directory: 'DATA' });
      }
      if (bytes === null) await fs.deleteFile({ path, directory: 'DATA' });
      else await fs.writeFile({ path, data: btoa(String.fromCharCode(...bytes)), directory: 'DATA', recursive: true });
    }, { path: `store/${encodeURIComponent(key)}`, bytes });
    return;
  }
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

/** Removes every record of the library (as before it was converted) */
export async function forgetRecords(page) {
  for (const key of Object.keys(await store(page))) if (key.startsWith('library/')) await put(page, key, null);
}

/** On the android project the app syncs as it opens (nothing chosen: Android's Auto Backup file is merged
    and written), and it writes the library's records, "rlog-elsewhere" and last "sync-state" as it ends.
    Those writes land when the sync does, not when the books show, so a spec that changes the store
    straight after the books show can have them land over its change (#515: the library/index the first
    load wrote after forgetRecords, so the next load found an index and no books and did not convert;
    and the renumbering of the books' ORDR the merge's save writes once a record is missing, after the
    snapshot a spec compares with). "sync-state" is written by the sync's end, after its saves, so a spec
    takes it away before it reloads and waits for it to be written again. Other projects do not sync. */
export async function syncEnded(page) {
  if (test.info().project.name !== 'android') return;
  await expect.poll(async () => 'sync-state' in await store(page), { message: 'the sync as the app opens has ended' }).toBe(true);
}

/** reload, and wait until the sync the app makes as it opens has ended */
export async function reloadSettled(page) {
  await put(page, 'sync-state', null);
  await reload(page);
  await syncEnded(page);
}
