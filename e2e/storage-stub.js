// Storage that fails to read, as a browser's does, or to save, or whose read is held: shared by the specs that check
// what is shown when a record cannot be read (#174, #374) and what is done before the library is (#1525).

import { expect, onAndroid } from './fixtures.js';
import { writesDone } from './quiet.js';

const UNEXPECTED = 'An unexpected error stopped Quire from reading your library.';

/** The ways the library's read fails where the project keeps it (quire#1458): what failLibrary is given (fail), the
    screen's text, whether Try again is offered, whether the banner of an unexpected error is up, and what the details
    hold (on the screen, Details: ..., when there is no banner; else what Copy details copies). In a browser the library is
    IndexedDB and a read fails with the names #374 decodes; in the app it is files under store/ and the Filesystem
    plugin rejects the read with a text of its own, which is unexpected and kept (the outcome rules of bridge's CLAUDE.md) */
export function libraryFailures(testInfo) {
  if (onAndroid(testInfo)) {
    // the plugin's rejections (FileRejected), and a read whose answer bridge cannot decode (FileThrown)
    return ['Unable to read file', 'Filesystem permission denied', 'EIO: i/o error, read', 'InvalidCharacterError']
      .map(fail => ({ fail, text: UNEXPECTED, tryAgain: false, banner: true, details: fail }));
  }
  return [
    { fail: 'SecurityError', text: 'Your browser is not letting Quire use its storage (a private window, or site data blocked). Allow site data for this address, or leave the private window, then reopen Quire.', tryAgain: false, banner: false, details: 'Details: SecurityError.' },
    { fail: 'UnknownError', text: 'Quire could not read your library this time.', tryAgain: true, banner: false, details: 'Details: UnknownError.' },
    { fail: 'VersionError', text: 'This device holds data from a newer version of Quire. Update Quire.', tryAgain: false, banner: false, details: 'Details: VersionError.' },
    // AbortError has no hope: nothing says an abort is transient (see unreadable.bats)
    { fail: 'AbortError', text: 'The browser stopped Quire\'s read of your library. Reopen Quire to read it again.', tryAgain: false, banner: false, details: 'Details: AbortError.' },
    // a name the specification does not list is an unexpected error, with the name in the details
    { fail: 'WeirdBrowserError', text: UNEXPECTED, tryAgain: false, banner: true, details: 'WeirdBrowserError\nthe library could not be read' },
  ];
}

/** The store's first failure that offers no Try again, and its first that does (null when its store has none) */
export const lastingFailure = testInfo => libraryFailures(testInfo).find(f => !f.tryAgain);
export const hopefulFailure = testInfo => libraryFailures(testInfo).find(f => f.tryAgain) ?? null;
/** The store's unexpected failure, whose banner offers Copy details */
export const unexpectedFailure = testInfo => libraryFailures(testInfo).find(f => f.banner);

/** From the next load on, every IndexedDB read of a key that which
    names fails, as a read does when storage is failing: its request
    fires error. which is 'lib', 'settings', or 'annotations' (a book's
    record). The keys are kept in localStorage, so a reload keeps them
    failing until healReads */
export async function failReads(page, which) {
  await page.evaluate(which => localStorage.setItem('failReads', which), which);
}

export async function healReads(page) {
  await page.evaluate(() => localStorage.removeItem('failReads'));
}

/** The library's records are read together, by their prefix (#354).
    From the next load on, that read fails: in a browser with a DOMException
    named name, as a browser's does (bridge reads the name, #374); in the
    app the Filesystem plugin rejects the read of the files with name as
    its message (quire#1458). For the next times reads (every one when
    times is -1). The count is kept in localStorage, so a reload carries it on. The page loaded already neither fails
    nor counts a read of the library: in the app it reads a book's record as it saves while it is hidden by the reload
    (the place's CFI made at hide, quire#903), which is no read of the library at a start */
export async function failLibrary(page, name, times = -1) {
  await page.evaluate(([name, times]) => {
    localStorage.setItem('failLibraryFromLoad', String(Number(localStorage.getItem('stubLoads') || '0') + 1));
    localStorage.setItem('failReads', 'lib');
    localStorage.setItem('failName', name);
    localStorage.setItem('failLeft', String(times));
  }, [name, times]);
}

/** Installed before every load: a read of a failing key errs */
export async function stubReads(page) {
  await page.addInitScript(() => {
    // which load this page is, for failLibrary's next load on
    const load = Number(localStorage.getItem('stubLoads') || '0') + 1;
    localStorage.setItem('stubLoads', String(load));
    const libraryFailing = () => localStorage.getItem('failReads') === 'lib'
      && load >= Number(localStorage.getItem('failLibraryFromLoad') || '0');
    const failing = key => {
      const which = localStorage.getItem('failReads');
      if (!which || typeof key !== 'string') return false;
      if (which === 'annotations') return /^annotations\/[0-9a-f]{14}$/.test(key);
      // a book's file ("b" record): fails as many times as failTimes
      // says (negative: always), then reads (#360)
      if (which === 'bookfile') {
        if (!(key.length === 15 && key[0] === 'b')) return false;
        const left = Number(localStorage.getItem('failTimes'));
        if (left === 0) return false;
        if (left > 0) localStorage.setItem('failTimes', String(left - 1));
        window.bookFileReadsFailed = (window.bookFileReadsFailed || 0) + 1;
        return true;
      }
      return key === which;
    };
    const erring = () => {
      const request = { result: undefined, error: new DOMException('read failed', 'UnknownError') };
      setTimeout(() => { if (request.onerror) request.onerror(new Event('error')); });
      return request;
    };
    const get = IDBObjectStore.prototype.get;
    IDBObjectStore.prototype.get = function (key) {
      return failing(key) ? erring() : get.call(this, key);
    };
    // the library's records are read together, by their prefix (#354)
    const getAll = IDBObjectStore.prototype.getAll;
    IDBObjectStore.prototype.getAll = function (range, ...rest) {
      const lower = range && typeof range.lower === 'string' ? range.lower : '';
      if (lower.startsWith('library/') && libraryFailing()) {
        const left = Number(localStorage.getItem('failLeft') ?? '-1');
        if (left !== 0) {
          if (left > 0) localStorage.setItem('failLeft', String(left - 1));
          // the browser's own error, named as the specification names it
          throw new DOMException('the library could not be read', localStorage.getItem('failName') ?? 'UnknownError');
        }
      }
      return getAll.call(this, range, ...rest);
    };
    // the app keeps the library, the settings and the annotations in files under store/ (bridge's kv, quire#1458): a read of
    // a failing key's file is rejected by the Filesystem plugin. The library's records are read together, each file in one
    // burst of calls, so a burst is one read of the library, counted once
    const capacitor = window.Capacitor;
    const files = capacitor && typeof capacitor.isNativePlatform === 'function' && capacitor.isNativePlatform()
      && capacitor.Plugins && capacitor.Plugins.Filesystem;
    if (!files) return;
    let libraryRead = null;
    const libraryFails = () => {
      if (libraryRead === null) {
        const left = Number(localStorage.getItem('failLeft') ?? '-1');
        libraryRead = left !== 0;
        if (left > 0) localStorage.setItem('failLeft', String(left - 1));
        queueMicrotask(() => { libraryRead = null; });
      }
      return libraryRead;
    };
    const readFile = files.readFile;
    files.readFile = options => {
      const path = String(options && options.path);
      if (path.startsWith('store/')) {
        const key = decodeURIComponent(path.slice(6));
        if (key.startsWith('library/') && libraryFailing() && libraryFails()) {
          const name = localStorage.getItem('failName') ?? 'Unable to read file';
          // a read that answers what is no base64: bridge's decoding of it throws (FileThrown, with what threw)
          if (name === 'InvalidCharacterError') return Promise.resolve({ data: '%' });
          return Promise.reject(new Error(name));
        }
        // a file that holds nothing (FileEmpty)
        if (key === 'settings' && localStorage.getItem('failReads') === 'settings-empty') return Promise.resolve({ data: '' });
        if (failing(key)) return Promise.reject(new Error('read failed'));
      }
      return readFile.call(files, options);
    };
  });
}

/** From the next load on, the start's reading of the stored library does not end until libraryReadLetGo: in the app the
    device's read of store/rlog-elsewhere, which the library's own read waits behind, is held; in a browser the answer of
    IndexedDB's read of the library's records is (quire#1525), or, with settings true, that of the settings, which the start
    reads before the library (for a library's read that then fails, failLibrary). The files the page opens are counted as
    they are read */
export async function holdLibraryRead(page, { settings = false } = {}) {
  await page.addInitScript(settings => {
    const kept = [];
    window.__libraryRead = { held: () => kept.length > 0, letGo: () => { for (const go of kept.splice(0)) go(); }, begun: 0, ended: 0 };
    let done = false;
    const hold = go => { if (done) go(); else { done = true; kept.push(go); } };
    window.__deviceFilesHold = (go, options) => { if (options.path === 'store/rlog-elsewhere') hold(go); else go(); };
    // the answer the bridge sets as target's handler name comes once it is let go
    const holdAnswer = (target, prototype, name) => {
      const own = Object.getOwnPropertyDescriptor(prototype, name);
      Object.defineProperty(target, name, { set(answer) { own.set.call(target, e => hold(() => answer.call(target, e))); } });
    };
    const { get, getAll } = IDBObjectStore.prototype;
    IDBObjectStore.prototype.get = function (key) {
      const request = get.call(this, key);
      if (settings && key === 'settings') holdAnswer(request, IDBRequest.prototype, 'onsuccess');
      return request;
    };
    IDBObjectStore.prototype.getAll = function (range, ...rest) {
      if (!settings && range && String(range.lower).startsWith('library/')) holdAnswer(this.transaction, IDBTransaction.prototype, 'oncomplete');
      return getAll.call(this, range, ...rest);
    };
    const readAsArrayBuffer = FileReader.prototype.readAsArrayBuffer;
    FileReader.prototype.readAsArrayBuffer = function (blob) {
      window.__libraryRead.begun++;
      // after the app's own onload, which takes the file's bytes and goes on with the import
      this.addEventListener('loadend', () => { window.__libraryRead.ended++; });
      return readAsArrayBuffer.call(this, blob);
    };
  }, settings);
}

/** Waits until the start's reading of the library is held */
export const libraryReadHeld = page => page.waitForFunction(() => window.__libraryRead.held());

/** Waits until the import begun has gone as far as it goes while the library's reading is held. The file is read: the import
    waits for the library then, and one that does not wait has asked the store for what a backup kept of the book, which in
    the app is answered after the held read. In a browser it is answered at once, and no import is in progress when that
    import has ended */
export const importGoneAsFar = (page, app) => page.waitForFunction(app => {
  const { begun, ended } = window.__libraryRead;
  return begun > 0 && begun === ended && (app || getComputedStyle(document.getElementById('import-progress')).display === 'none');
}, app);

/** The held reading is let go; it was held until now */
export async function libraryReadLetGo(page) {
  expect(await page.evaluate(() => {
    const held = window.__libraryRead.held();
    window.__libraryRead.letGo();
    return held;
  }), 'the library was still being read').toBe(true);
}

/** In the app, what change does is not kept, for the device refuses every write, rename and delete of the store's files (its
    journal, a key's own file), and the banner says so; the saves after it are kept */
export async function savesNotKept(page, change) {
  await writesDone(page);
  await page.evaluate(() => {
    const files = window.Capacitor.Plugins.Filesystem;
    const kept = { writeFile: files.writeFile, rename: files.rename, deleteFile: files.deleteFile };
    const ofStore = path => String(path).startsWith('store/');
    for (const [name, call] of Object.entries(kept)) files[name] = options =>
      (ofStore(options.path ?? options.from) ? Promise.reject(new Error('No space left on device')) : call.call(files, options));
    window.__savesKeptAgain = () => Object.assign(files, kept);
  });
  await change();
  await expect(page.getByRole('alert')).toContainText('Quire could not save your changes');
  await writesDone(page);
  await page.evaluate(() => window.__savesKeptAgain());
}
