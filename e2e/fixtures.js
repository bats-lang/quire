/**
 * The e2e suite's `test`: Playwright's, with the stall watch of
 * stall-capture.js on every test (#244). Every spec imports `test` from
 * here (global-setup.js checks it).
 */

import { test as base, expect } from '@playwright/test';
import { stallWatch } from './stall-capture.js';
import { pageDom, pageState } from './evidence.js';
import { keepHistory } from './page-history.js';
import { MARGIN_PROJECTS, checkPageMargins } from './page-margins.js';
import { keepRealMouse } from './helpers.js';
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
    keeps, the Browser tab and app links, Google's authorization).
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
      Filesystem: {
        writeFile: call('Filesystem', 'writeFile', o => { asked.files.set(o.path, o.data); return { uri: 'file:///' + o.path }; }),
        readdir: call('Filesystem', 'readdir', o => {
          const prefix = o.path ? o.path + '/' : '';
          const names = [...new Set([...asked.files.keys()].filter(k => k.startsWith(prefix))
            .map(k => k.slice(prefix.length).split('/')[0]))];
          if (o.path && !names.length) missing('Folder');
          return { files: names.map(name => ({ name, type: 'file' })) };
        }),
        stat: call('Filesystem', 'stat', o => asked.files.has(o.path) ? { type: 'file' } : missing('File')),
        readFile: call('Filesystem', 'readFile', o => asked.files.has(o.path) ? { data: asked.files.get(o.path) } : missing('File')),
      },
      Browser: { open: call('Browser', 'open'), close: call('Browser', 'close') },
      App: {
        addListener: (name, listener) => {
          asked.calls.push({ plugin: 'App', method: 'addListener', options: name });
          (asked.listeners[name] = asked.listeners[name] || []).push(listener);
          return Promise.resolve({ remove: () => Promise.resolve() });
        },
        minimizeApp: call('App', 'minimizeApp'),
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

/** The host's clock moved so that its UTC time of day is `hour`:00 when the test starts, and then running as it does (quire#1219:
    the Auto theme is Night from 22:00 to 07:00 by the host's clock, so a run at that hour changed every colour a spec read).
    Date alone is moved: a page's `Date.now()` and `new Date()`, which the app's local time reads; a spec's own fake clock
    (`page.clock.install`) is installed over it and sets its own time. The shift is the least one, within 12 hours either way */
export function hostClockAt(hour) {
  const day = 86400000;
  const now = Date.now();
  const shift = ((hour * 3600000 - (now % day) + 1.5 * day) % day) - day / 2;
  return shift;
}

/** The init script of hostClockAt: the page's Date, moved by `shift` milliseconds */
export function movedDate(shift) {
  const Native = Date;
  const moved = () => Native.now() + shift;
  const Moved = new Proxy(Native, {
    construct: (target, args, newTarget) => Reflect.construct(target, args.length ? args : [moved()], newTarget),
    apply: () => new Native(moved()).toString(),
    get: (target, key, receiver) => (key === 'now' ? moved : Reflect.get(target, key, receiver)),
  });
  window.Date = Moved;
}

// QUIRE_E2E_UTC_HOUR=<0 to 23>: the suite runs with the host's clock at that UTC hour (quire#1219), so a run at 23 shows
// every spec that reads a colour the Auto theme changes; unset, the clock is the machine's own
const hostHour = () => { const v = process.env.QUIRE_E2E_UTC_HOUR ?? '23'; return v === '' ? null : Number(v); };

export const test = base.extend({
  stallWatch: [async ({ browser }, use, testInfo) => {
    if (noStallWatch()) { await use(idleWatch); return; }
    const watch = stallWatch(browser, testInfo);
    // the browser's trace ring is on or the run fails here, by name (a @serial test records nothing)
    await watch.ready();
    await use(watch);
    await watch.stop();
  }, { auto: true }],
  // the test's own context is watched before its page is made
  context: async ({ context, stallWatch }, use, testInfo) => {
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
    if (hostHour() !== null) await context.addInitScript(movedDate, hostClockAt(hostHour()));
    await use(context);
    // the stall watch's captures finish while the renderers are still there: a context that closes first takes them (quire#575, capture before close)
    await stallWatch.settle();
  },
  // in the android project, every page of the test's context has
  // Android's insets before it loads anything; and a test that passed
  // and leaves the reader showing a reflowed page, paged or scrolled,
  // with the bars down has that page's head and foot measured (#296),
  // in the phone-sized projects: no spec has to remember to
  page: async ({ page, stallWatch }, use, testInfo) => {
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
