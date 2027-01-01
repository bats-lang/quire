/**
 * The e2e suite's `test`: Playwright's, with the stall watch of
 * stall-capture.js on every test (#244). Every spec imports `test` from
 * here (global-setup.js checks it).
 */

import { writeFileSync } from 'node:fs';
import { testBegan } from './budget-wait.js';
import { test as base, expect } from '@playwright/test';
import { stallWatch } from './stall-capture.js';
import { lastFrame, pageDom, pageState } from './evidence.js';
import { keepHistory } from './page-history.js';
import { MARGIN_PROJECTS, checkPageMargins } from './page-margins.js';
import { askReadingRuler, keepRealMouse } from './helpers.js';
import { trackTimers, trackRequests } from './quiet.js';

/** Google's sign-in script, stubbed with one that defines nothing: the
    build has a Google client (scripts/sync-clients.env), so the Sync
    screen loads the script, and the suite never reaches Google. A spec
    that plays Google (sync-android.spec.js) routes its own over this */
export async function googleStubbed(context) {
  await context.route('https://accounts.google.com/**', route => route.fulfill({
    status: 200, headers: { 'content-type': 'text/javascript' }, body: '',
  }));
}

/** The build's OAuth clients, as sync-clients.json serves them, in place
    of the ones committed in scripts/sync-clients.env: a spec that plays
    a provider serves its own test client, and one that tests a build
    with no client serves none ({}) */
export async function clientsServed(context, clients) {
  await context.route('**/sync-clients.json', route => route.fulfill({
    status: 200, headers: { 'content-type': 'application/json' }, body: JSON.stringify(clients),
  }));
}

/** Android's insets on a Pixel-class phone, in CSS px: its status bar
    above (with the camera's cutout) and its gesture navigation's handle
    below, which an app drawn edge to edge (Android 15's rule) gets as
    the safe area's insets */
export const ANDROID_INSETS = { top: 45, left: 0, right: 0, bottom: 24 };

/** Whether the test runs in the android project (playwright.config.js) */
export const onAndroid = testInfo => testInfo.project.name === 'android';

/** Gives page Android's insets, as the WebView gives an app drawn edge
    to edge (Chromium's DevTools set them) */
export async function androidInsets(page) {
  const devtools = await page.context().newCDPSession(page);
  await devtools.send('Emulation.setSafeAreaInsetsOverride', { insets: ANDROID_INSETS });
  await devtools.detach();
}

/** The app's Capacitor as the Android app has it (pwa's project: the
    plugins bridge calls), played in the page: the app runs natively, so
    bridge takes its Android branch (the system bars for full screen,
    ScreenOrientation, ScreenBrightness, Share, the files Auto Backup
    keeps, the Browser tab and app links, Google's authorization, the
    package manager's facts of the app and the WebView).
    What each plugin was asked is kept in window.__android, and which
    system bars are hidden (`hidden`: SystemBars with no bar named hides
    or shows both, as Capacitor's SystemBars.java does; a new process
    starts with them shown). The device's Google account has granted
    Quire nothing, and the reader backs out of Google's consent screen
    (GoogleAuthorize: a spec that plays an account makes its own device,
    as sync-android.spec.js does). Android's Back is pressed by
    window.__android.back(), which calls the App plugin's backButton
    listeners as Android does; minimizeApp is kept with the calls */
export function androidApp() {
  // getAppPackage's and getWebViewPackage's answers, as the plugin documents them (its definitions.ts); an init script runs
  // alone, so they are here and not at the module's top
  const ANDROID_PACKAGE = {
    packageName: 'dev.middlefield.quire', versionName: '1.0', firstInstallTime: '1765000000000', lastUpdateTime: '1765500000000',
    signingCertificatesSha256: ['0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef'],
  };
  const ANDROID_WEBVIEW_PACKAGE = {
    webViewPackage: { packageName: 'com.google.android.webview', versionName: '140.0.7339.207', lastUpdateTime: '1764000000000' },
  };
  // the device's files, which deviceFiles (below) reads from the origin's local storage: the ones the app keeps across a restart (quire#1458)
  const asked = window.__android = { calls: [], files: new Map(), brightness: -1, hidden: { status: false, navigation: false }, listeners: {} };
  // Android's Back, as the App plugin hands it to the page once a
  // backButton listener is set (AppPlugin.java: then it no longer goes
  // back in the WebView's history itself)
  asked.back = () => (asked.listeners.backButton || []).forEach(f => f({ canGoBack: window.history.length > 1 }));
  const bars = o => (o && o.bar === 'StatusBar') ? ['status'] : (o && o.bar === 'NavigationBar') ? ['navigation'] : ['status', 'navigation'];
  const call = (plugin, method, answer = () => ({})) => (options = {}) => {
    asked.calls.push({ plugin, method, options });
    try { return Promise.resolve(answer(options)); } catch (e) { return Promise.reject(e); }
  };
  const missing = what => { throw new Error(`${what} does not exist`); };
  window.Capacitor = {
    isNativePlatform: () => true,
    getPlatform: () => 'android',
    Plugins: {
      SystemBars: {
        hide: call('SystemBars', 'hide', o => { for (const bar of bars(o)) asked.hidden[bar] = true; return {}; }),
        show: call('SystemBars', 'show', o => { for (const bar of bars(o)) asked.hidden[bar] = false; return {}; }),
      },
      ScreenOrientation: { lock: call('ScreenOrientation', 'lock'), unlock: call('ScreenOrientation', 'unlock') },
      ScreenBrightness: {
        getBrightness: call('ScreenBrightness', 'getBrightness', () => ({ brightness: asked.brightness })),
        setBrightness: call('ScreenBrightness', 'setBrightness', o => { asked.brightness = o.brightness; return {}; }),
      },
      Share: { share: call('Share', 'share') },
      Browser: { open: call('Browser', 'open'), close: call('Browser', 'close') },
      App: {
        addListener: (name, listener) => {
          asked.calls.push({ plugin: 'App', method: 'addListener', options: name });
          (asked.listeners[name] = asked.listeners[name] || []).push(listener);
          return Promise.resolve({ remove: () => Promise.resolve() });
        },
        minimizeApp: call('App', 'minimizeApp'),
      },
      // the package manager's facts of the app and of the WebView (bats-lang/capacitor-plugins' package-info, keyword: device-facts,
      // quire#1479): e2e/device-facts.spec.js plays its other answers
      PackageInfo: {
        getAppPackage: call('PackageInfo', 'getAppPackage', () => ANDROID_PACKAGE),
        getWebViewPackage: call('PackageInfo', 'getWebViewPackage', () => ANDROID_WEBVIEW_PACKAGE),
      },
      GoogleAuthorize: {
        authorizationForScopes: call('GoogleAuthorize', 'authorizationForScopes', () => ({ authorization: null })),
        authorizeScopes: call('GoogleAuthorize', 'authorizeScopes', () => { throw Object.assign(new Error('CANCELED'), { code: 'CANCELED' }); }),
        clearAuthorizationToken: call('GoogleAuthorize', 'clearAuthorizationToken'),
        revokeAccess: call('GoogleAuthorize', 'revokeAccess'),
      },
    },
  };
}

/** The device's files as the app has them (Capacitor's Filesystem, which every Android app has, quire#1458): bridge's kv keeps the
    library, the settings and the annotations in files under store/, and the app's other files (the one Auto Backup keeps) are there
    too. A Capacitor a spec plays that is native and names no Filesystem is given this one, whatever the spec plays besides, so a
    spec's own device is not an app that cannot keep a file. In the android project the files are window.__android.files, and what
    the plugin was asked is in its calls; the files outlive the page, as the app's private storage outlives the process (a reload is
    the app restarted over the same files), kept in the origin's local storage, each file under a key of its own that the page
    never uses (a page killed and started again finds them). A call writes the one file it changes, not every file: in the app
    every key of the store is a file (quire#1474), so a reader's 10000 words are 10000 files, and writing them all at each call
    was quadratic in them */
function deviceFiles() {
  const asked = window.__android;
  // FILE and a path is a file's key; VERSION counts the writes of every tab of the app
  const FILE = 'android-file:', VERSION = 'android-files-version';
  // a file's bytes are kept two to a character: the origin's storage holds about 5 million characters, whatever they are, and
  // the app's files of a reader with 10000 words and a backup of them are more than that as base64 text. The first character
  // says how: 'e' an even count of bytes, 'o' an odd one (the last character's high byte is not one), 't' text that is no base64
  const pack = data => {
    let bytes;
    try { bytes = atob(data); } catch (e) { return 't' + data; }
    const codes = [];
    for (let i = 0; i < bytes.length; i += 2) codes.push(bytes.charCodeAt(i) | ((i + 1 < bytes.length ? bytes.charCodeAt(i + 1) : 0) << 8));
    let packed = bytes.length % 2 ? 'o' : 'e';
    for (let i = 0; i < codes.length; i += 8192) packed += String.fromCharCode(...codes.slice(i, i + 8192));
    return packed;
  };
  const unpack = kept => {
    if (kept[0] === 't') return kept.slice(1);
    const bytes = [];
    for (let i = 1; i < kept.length; i++) { const code = kept.charCodeAt(i); bytes.push(code & 255, code >> 8); }
    if (kept[0] === 'o') bytes.pop();
    let text = '';
    for (let i = 0; i < bytes.length; i += 8192) text += String.fromCharCode(...bytes.slice(i, i + 8192));
    return btoa(text);
  };
  const load = into => {
    into.clear();
    for (let i = 0; i < localStorage.length; i++) {
      const key = localStorage.key(i);
      if (key.startsWith(FILE)) into.set(key.slice(FILE.length), unpack(localStorage.getItem(key)));
    }
  };
  // the files with each folder's entries counted, so a listing (bridge's kv makes two for each key it reads) reads its own folder's names alone (quire#1523)
  class Files extends Map {
    #folders = new Map();
    #count(path, by) {
      const names = path.split('/');
      names.forEach((name, depth) => {
        const folder = names.slice(0, depth).join('/');
        const entries = this.#folders.get(folder) || new Map();
        const held = (entries.get(name) || 0) + by;
        if (held) entries.set(name, held); else entries.delete(name);
        if (entries.size) this.#folders.set(folder, entries); else this.#folders.delete(folder);
      });
    }
    set(path, data) { if (!this.has(path)) this.#count(path, 1); return super.set(path, data); }
    delete(path) { if (this.has(path)) this.#count(path, -1); return super.delete(path); }
    clear() { this.#folders.clear(); super.clear(); }
    names(folder) { return [...(this.#folders.get(folder) || new Map()).keys()]; }
  }
  const files = new Files();
  if (asked) asked.files = files;
  load(files);
  window.__deviceFiles = files;
  // the files are the device's, which every tab of the app sees: what another tab wrote (the count moved) is read again before each call
  let seen = localStorage.getItem(VERSION);
  const reread = () => { const now = localStorage.getItem(VERSION); if (now !== seen) { load(files); seen = now; } };
  const wrote = () => { seen = String(Number(localStorage.getItem(VERSION) || 0) + 1); localStorage.setItem(VERSION, seen); };
  const keep = (path, data) => { localStorage.setItem(FILE + path, pack(data)); wrote(); };
  const forget = path => { localStorage.removeItem(FILE + path); wrote(); };
  // the device's files replaced by entries ([path, base64] pairs), kept as the calls keep them (a spec that starts the app over
  // files of its choosing)
  window.__deviceFilesReplace = entries => {
    for (const path of [...files.keys()]) forget(path);
    files.clear();
    for (const [path, data] of entries) { files.set(path, data); keep(path, data); }
  };
  // the app stopped (__deviceFilesStop): its calls from then on never answer and change nothing, as a process killed writes
  // nothing more, so what a spec changed behind its back is what the next start finds (its sync as the page hides at a reload
  // would otherwise write the library it holds over the change)
  let stopped = false;
  window.__deviceFilesStop = () => { stopped = true; };
  const answered = answer => options => {
    reread();
    try { return Promise.resolve(answer(options)); } catch (e) { return Promise.reject(e); }
  };
  // each answer reaches the app as a task of the page, as Capacitor's bridge gives it (native-bridge.js, androidBridge.onmessage), so the page answers between two calls (quire#1523)
  const messages = new MessageChannel(), told = [];
  messages.port1.onmessage = () => told.shift()();
  const tell = go => { told.push(go); messages.port2.postMessage(null); };
  // the calls not answered yet: window.__deviceFilesRested() resolves when none is open, looked at a task after an answer, when a
  // chain has made its next call (`writesDone` of quiet.js, quire#1523)
  let open = 0;
  const resting = [];
  const look = () => { if (!open) for (const go of resting.splice(0)) go(); };
  const counted = answer => { open += 1; return answer.finally(() => { open -= 1; if (resting.length) tell(look); }); };
  window.__deviceFilesRested = () => new Promise(resolve => { resting.push(resolve); tell(look); });
  const asMessage = answer => new Promise((resolve, reject) => { answer.then(value => tell(() => resolve(value)), error => tell(() => reject(error))); });
  const call = (method, answer) => (options = {}) => {
    if (stopped) return new Promise(() => {});
    if (asked) asked.calls.push({ plugin: 'Filesystem', method, options });
    // a spec's hold on a read (window.__deviceFilesHold(go, options)) or on a write (window.__deviceFilesHoldWrite), which calls go()
    // when the call may be made: go's promise settles as the app is given the answer
    const hold = { readFile: window.__deviceFilesHold, writeFile: window.__deviceFilesHoldWrite }[method];
    if (hold) return counted(new Promise((resolve, reject) => hold(() => asMessage(answered(answer)(options)).then(resolve, reject), options)));
    return counted(asMessage(answered(answer)(options)));
  };
  const missing = what => { throw new Error(`${what} does not exist`); };
  const operations = {
    writeFile: o => { files.set(o.path, o.data); keep(o.path, o.data); return { uri: 'file:///' + o.path }; },
    rename: o => {
      if (!files.has(o.from)) missing('Source');
      const data = files.get(o.from);
      files.set(o.to, data); files.delete(o.from); keep(o.to, data); forget(o.from);
      return {};
    },
    deleteFile: o => { if (!files.has(o.path)) missing('File'); files.delete(o.path); forget(o.path); return {}; },
    readdir: o => {
      const names = files.names(o.path || '');
      if (o.path && !names.length) missing('Folder');
      return { files: names.map(name => ({ name, type: 'file' })) };
    },
    stat: o => files.has(o.path) ? { type: 'file' } : missing('File'),
    readFile: o => files.has(o.path) ? { data: files.get(o.path) } : missing('File'),
  };
  const filesystem = Object.fromEntries(Object.entries(operations).map(([method, answer]) => [method, call(method, answer)]));
  // a spec's own calls (legacy-library.js): its change to the device's files, made while the app is stopped
  window.__deviceFilesDirect = Object.fromEntries(Object.entries(operations).map(([method, answer]) => [method, (options = {}) => answered(answer)(options)]));
  const give = capacitor => {
    if (capacitor && typeof capacitor.isNativePlatform === 'function' && capacitor.isNativePlatform() && capacitor.Plugins && !capacitor.Plugins.Filesystem) capacitor.Plugins.Filesystem = filesystem;
    return capacitor;
  };
  let held = give(window.Capacitor);
  Object.defineProperty(window, 'Capacitor', { configurable: true, get: () => held, set: capacitor => { held = give(capacitor); } });
}

/** The context's pages have the device's files (deviceFiles): the test's own context has them from the fixture */
export async function deviceFilesPlayed(context) {
  await context.addInitScript(deviceFiles);
}

/** The app reinstalled in a context that plays the device's files: of files (deviceEntries of the device before) it starts with backup/,
    the one folder Auto Backup keeps (bridge's backup_file); store/ is gone with the app (quire#1458) */
export async function deviceFilesGivenBack(context, files) {
  await context.addInitScript(given => { if (!window.__deviceFiles.size) window.__deviceFilesReplace(given); },
    files.filter(([path]) => path.startsWith('backup/')));
}

/** The device's files as the page has them, [path, base64] pairs */
export const deviceEntries = page => page.evaluate(() => [...window.__deviceFiles.entries()]);

/** One of them, its data as base64 (undefined: there is no such file) */
export const deviceFile = (page, path) => page.evaluate(path => window.__deviceFiles.get(path), path);

// The local hour (quire#1464, keyword: local hour): the Auto theme is Night from 22:00 to 07:00 by the page's local time, the clock's
// time less the zone's offset (bridge reads `new Date().getTimezoneOffset()` at each check). Every test's page has its local hour held
// at noon when its clock starts, the real time or the time a test sets on its clock (`install({ time })`, `setFixedTime`,
// `setSystemTime`), so a test never crosses 22:00 or 07:00 unless it runs its clock nine hours. The offset is whole hours, so the
// local minutes are the clock's own, and between -720 and 660 minutes, so the local date is the clock's UTC date. A test that sets
// its own zone (`timezoneId`) keeps it; one that names an hour calls pinLocalHour (helpers.js), which this script yields to.

/** The offset (minutes west, as getTimezoneOffset) that makes `at` noon, to the whole hour */
export const noonOffset = at => (new Date(at).getUTCHours() - 12) * 60;

/** The page's getTimezoneOffset: the hour pinLocalHour pinned, else the zone the test set, else noon at the clock's start */
function localHourHeld([offset, ownZone]) {
  const zone = Date.prototype.getTimezoneOffset;
  globalThis.__quireNoonOffset = offset;
  Date.prototype.getTimezoneOffset = function () {
    if (typeof globalThis.__quirePinnedOffset === 'number') return globalThis.__quirePinnedOffset;
    if (ownZone) return zone.call(this);
    return globalThis.__quireNoonOffset;
  };
}

/** The clock's methods that set its time also move the noon to that time: for the pages to come (an init script, after the
    first, so it runs later) and the pages that have loaded (page.clock is the context's clock, so one wrap serves both) */
async function holdLocalNoon(context, ownZone) {
  await context.addInitScript(localHourHeld, [noonOffset(Date.now()), ownZone]);
  const clock = context.clock;
  const moved = async time => {
    const offset = noonOffset(time);
    await context.addInitScript(o => { globalThis.__quireNoonOffset = o; }, offset);
    for (const page of context.pages()) {
      if (page.url() !== 'about:blank') await page.evaluate(o => { globalThis.__quireNoonOffset = o; }, offset).catch(() => {});
    }
  };
  for (const method of ['install', 'setFixedTime', 'setSystemTime']) {
    const own = clock[method].bind(clock);
    clock[method] = async (...args) => {
      const time = method === 'install' ? args[0]?.time : args[0];
      if (time !== undefined) await moved(time);
      return own(...args);
    };
  }
}

// Raw pointer events go through rawMouse (helpers.js, #630), and only through
// it: the page's own mouse is replaced by one whose methods throw, and the real
// one is kept for rawMouse alone. A raw call, however it is written (a computed
// key, an alias), then fails the test at run time. Playwright keeps the mouse as
// the page's own property, so the replacement is the page's mouse from now on.
export function refuseRawMouse(page) {
  // a page guarded once (the context's own event, then the page fixture) is left as it is
  if (Object.getOwnPropertyDescriptor(page, 'mouse')?.writable === false) return;
  const refused = () => {
    throw new Error("use rawMouse (e2e/helpers.js): a page's mouse is not called directly");
  };
  const guard = { click: refused, dblclick: refused, down: refused, move: refused, up: refused, wheel: refused };
  keepRealMouse(page, page.mouse);
  // Playwright's own mouse is writable and configurable: its attributes are set here, not kept
  Object.defineProperty(page, 'mouse', { value: guard, writable: false, configurable: false });
}

// QUIRE_NO_STALL_WATCH=1 (anything but empty or 0): the stall watch does nothing at all, with no arming, no probe, no capture and no trace ring of
// its own, so a freeze has only what lies outside it (the kernel ring, the watchdog, the runner's reporter). Nothing sets it: evidence-real.spec.js
// does, to show a freeze is recorded with the stall watch off (the table of quire#575, "a bug that vanishes under recording").
const noStallWatch = () => !['', '0'].includes(process.env.QUIRE_NO_STALL_WATCH || '');
const idleWatch = { watchContext() {}, markFailed() {}, async settle() {}, async ready() {}, async stop() {} };

export const test = base.extend({
  // the reading ruler's style chosen in every book the spec opens (helpers.js, openBook), null for none: a spec asks with
  // test.use({ readingRuler: 'Lightbox' }), and it holds for that spec's tests alone, whatever runs beside it (quire#1558)
  readingRuler: [null, { option: true }],
  readingRulerAsked: [async ({ readingRuler }, use) => {
    askReadingRuler(readingRuler);
    await use();
  }, { auto: true }],
  stallWatch: [async ({ browser }, use, testInfo) => {
    testBegan(testInfo);
    if (noStallWatch()) { await use(idleWatch); return; }
    const watch = stallWatch(browser, testInfo);
    // the browser's trace ring is on or the run fails here, by name (a @serial test records nothing)
    await watch.ready();
    await use(watch);
    await watch.stop();
  }, { auto: true }],
  // the test's own context is watched before its page is made
  context: async ({ context, stallWatch, timezoneId }, use, testInfo) => {
    // waited for: the press record's init script (press-record.js, quire#1079) is in the context before its first page
    await stallWatch.watchContext(context);
    // every page of the context, made by a spec (newPage, a popup) or by the
    // app, is guarded when it is made; the pages already there are guarded now
    context.on('page', refuseRawMouse);
    for (const page of context.pages()) refuseRawMouse(page);
    await googleStubbed(context);
    // the app's short timers and the page's requests are kept, so a step waits for them to end (e2e/quiet.js, #985)
    await trackTimers(context);
    trackRequests(context);
    if (onAndroid(testInfo)) await context.addInitScript(androidApp);
    await deviceFilesPlayed(context);
    // noon when the clock starts, unless the test set its own zone (keyword: local hour)
    await holdLocalNoon(context, timezoneId !== undefined);
    await use(context);
    // the stall watch's captures finish while the renderers are still there: a context that closes first takes them (quire#575, capture before close)
    await stallWatch.settle();
  },
  // in the android project, every page of the test's context has
  // Android's insets before it loads anything; and a test that passed
  // and leaves the reader showing a reflowed page, paged or scrolled,
  // with the bars down has that page's head and foot measured (#296),
  // in the phone-sized projects: no spec has to remember to
  page: async ({ page, stallWatch, screenshot }, use, testInfo) => {
    refuseRawMouse(page);
    // the page's console, errors and requests, kept in node for a red's capture (#1008)
    const history = keepHistory(page);
    if (onAndroid(testInfo)) await androidInsets(page);
    await use(page);
    // the DevTools clients attached now are those attached at the failure (the press record, press-record.js, quire#1079)
    if (testInfo.status && !['passed', 'skipped'].includes(testInfo.status) && testInfo.status !== testInfo.expectedStatus) stallWatch.markFailed();
    // a test that did not end as expected keeps the page's DOM and its console, errors and requests beside Playwright's trace and
    // screenshot (#1008, keyword: failure capture): always attached, a reason as the text when the page cannot answer
    if (testInfo.status && !['passed', 'skipped'].includes(testInfo.status) && testInfo.status !== testInfo.expectedStatus) {
      await testInfo.attach('page-dom', { body: await pageDom(page), contentType: 'text/html' }).catch(() => {});
      await testInfo.attach('page-history', { body: JSON.stringify(history.snapshot(), null, 2), contentType: 'application/json' }).catch(() => {});
      // Playwright's own screenshot waits for the page's answer: without one, the last frame drawn is the screenshot (quire#1523, keyword: failure capture)
      if (!['off', undefined].includes(screenshot?.mode ?? screenshot) && !testInfo.attachments.some(({ name }) => name === 'screenshot')) {
        const frame = await lastFrame(page);
        if (frame) {
          const path = testInfo.outputPath('last-frame.png');
          writeFileSync(path, frame);
          await testInfo.attach('screenshot', { path, contentType: 'image/png' }).catch(() => {});
        }
      }
    }
    // a test that did not end as expected leaves what the page shows (a banner or toast over a control, #556; the focus,
    // the scroll, the dialogs): the fixture's page is closed before the stall watch's teardown, so it is read here
    if (testInfo.status && !['passed', 'skipped'].includes(testInfo.status) && testInfo.status !== testInfo.expectedStatus && !page.isClosed()) {
      await testInfo.attach('page-state', { body: JSON.stringify(await pageState(page), null, 2), contentType: 'application/json' }).catch(() => {});
    }
    if (!MARGIN_PROJECTS.includes(testInfo.project.name)) return;
    if (testInfo.status !== 'passed' || page.isClosed()) return;
    await checkPageMargins(page, 'as the test ended');
  },
});

export { expect };
