// quire#1479 (keyword: device-facts): the report of a lost store ends with the device's facts, each as its platform
// reported it: the storage's quota and usage when the loss was found (navigator.storage.estimate), the WebView's version
// and the time it was last updated, and the app's install and last update times, its signing key and its id (the
// package-info plugin). Every outcome of the three atoms is played here, the ones a platform has no way to give and the
// unexpected ones included, and the text Copy details copies is checked. Deterministic: a book's stored file is deleted
// once, and each reload finds it gone again, with the atoms the scenario of that reload plays (an init script reads it
// from the tab's session storage); an answer held back is released by the test.

import { test, expect, onAndroid, androidApp } from './fixtures.js';
import { start, readBook, chapters, reload, card } from './helpers.js';
import { storeKeys, put, copiedReport } from './legacy-library.js';

test.describe.configure({ mode: 'parallel' }); // parallel-tests: each test takes a worker's turn, not each file (quire#1468)

const SCENARIO = 'quire-device-scenario';
const TIME = '(milliseconds since 1970, as the package manager gave them)';
const SEE = 'unexpected (the App package answer line says what)';
const NO_PLUGIN = 'not on this platform: there is no package-info plugin';

/** The atoms as the scenario in the tab's session storage plays them: navigator.storage.estimate (`storage`), the
    package-info plugin's presence (`plugin`), and its getAppPackage (`app`) and getWebViewPackage (`webview`). An
    answer held back (`pending`) is released by window.__deviceRelease() */
function deviceScenario(key) {
  let wanted = {};
  try { wanted = JSON.parse(sessionStorage.getItem(key) || '{}'); } catch (e) { wanted = {}; }
  const held = [];
  const later = value => new Promise(resolve => held.push(() => resolve(value)));
  window.__deviceRelease = () => held.splice(0).forEach(release => release());
  const answer = { usage: 1234, quota: 567890 };
  const thrower = message => () => { throw new Error(message); };
  const storage = {
    is: () => () => Promise.resolve(answer),
    pending: () => () => later(answer),
    absent: () => undefined,
    'presence-throws': thrower('estimate refused to be looked up'),
    refused: () => () => Promise.reject(new Error('no estimate here')),
    'throws': () => () => { throw new TypeError('estimate broke'); },
    'no-promise': () => () => answer,
    odd: () => () => Promise.resolve({ usage: '12', quota: 34 }),
    'usage-throws': () => () => Promise.resolve({ get usage() { throw new Error('usage unreadable'); }, quota: 1 }),
    'quota-throws': () => () => Promise.resolve({ usage: 5, get quota() { throw new Error('quota unreadable'); } }),
  };
  if (wanted.storage === 'lookup-throws') {
    // the check finds it, the call's own lookup throws
    let looked = 0;
    Object.defineProperty(navigator.storage, 'estimate', { configurable: true, get: () => {
      looked += 1;
      if (looked > 1) throw new Error('estimate gone');
      return () => Promise.resolve(answer);
    } });
  } else if (storage[wanted.storage]) {
    Object.defineProperty(navigator.storage, 'estimate', { configurable: true, get: storage[wanted.storage] });
  }
  const capacitor = window.Capacitor;
  if (!capacitor || !capacitor.Plugins) return;
  const rejection = (code, message) => Promise.reject(Object.assign(new Error(message), { code }));
  const deep = depth => { let v = []; for (let i = 0; i < depth; i += 1) v = [v]; return v; };
  const app = {
    packageName: 'dev.middlefield.quire', versionName: '1.0', firstInstallTime: '1765000000000', lastUpdateTime: '1765500000000',
    signingCertificatesSha256: ['0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef'],
  };
  const webview = { packageName: 'com.google.android.webview', versionName: '140.0.7339.207', lastUpdateTime: '1764000000000' };
  const answers = {
    is: whole => () => Promise.resolve(whole),
    pending: whole => () => later(whole),
    'name-not-found': () => () => rejection('NAME_NOT_FOUND', 'no such package'),
    unexpected: () => () => rejection('UNEXPECTED', 'package manager died'),
    'invalid-options': () => () => rejection('INVALID_OPTIONS', ''),
    unimplemented: () => () => rejection('UNIMPLEMENTED', 'not implemented on this platform'),
    'not-json': () => () => Promise.resolve(undefined),
    'not-object': () => () => Promise.resolve(5),
    unparsed: () => () => Promise.resolve(deep(600)),
    'call-throws': () => () => { throw new Error('method broke'); },
    'no-promise': whole => () => whole,
    none: () => () => Promise.resolve({ webViewPackage: null }),
    'no-version': () => () => Promise.resolve({ webViewPackage: { ...webview, versionName: null } }),
    'empty-version': () => () => Promise.resolve({ webViewPackage: { ...webview, versionName: '' } }),
    'field-odd': () => () => Promise.resolve({ webViewPackage: 'x' }),
    'time-odd': () => () => Promise.resolve({ ...app, firstInstallTime: 'soon' }),
    'two-keys': () => () => Promise.resolve({ ...app, signingCertificatesSha256: [app.signingCertificatesSha256[0], 'f'.repeat(64)] }),
  };
  const plugin = {};
  const method = (name, scenario, whole) => {
    if (scenario === 'method-lookup-throws') Object.defineProperty(plugin, name, { get: thrower('no such method here') });
    else plugin[name] = (answers[scenario] || answers.is)(whole);
  };
  method('getAppPackage', wanted.app, app);
  method('getWebViewPackage', wanted.webview, { webViewPackage: webview });
  // the plugin is looked up by the WebView's check (1), its call (2), the app's check (3) and its call (4)
  let looked = 0;
  const lookups = {
    absent: () => undefined,
    'presence-throws': thrower('plugin refused to be looked up'),
    'gone-at-call': () => { looked += 1; return looked % 2 === 1 ? plugin : undefined; },
    'throws-at-call': () => { looked += 1; if (looked % 2 === 0) throw new Error('plugin gone'); return plugin; },
  };
  Object.defineProperty(capacitor.Plugins, 'PackageInfo', { configurable: true, get: lookups[wanted.plugin] || (() => plugin) });
}

/** The line of the report that starts with label */
const line = (report, label) => report.split('\n').find(l => l.startsWith(label + ': ')) || `(no line ${label})`;

/** The app's four lines and its answer line */
function appLines(report) {
  return ['App installed', 'App last updated', 'Signing key fingerprint', 'App id', 'App package answer'].map(label => line(report, label));
}

/** A book read, its stored file deleted, and the scenario played: the report of the reload that finds it gone */
async function lostBook(page, context, testInfo, { asApp = false, bridge = null } = {}) {
  await context.grantPermissions(['clipboard-read', 'clipboard-write']);
  // the package-info plugin is the app's: a browser project plays the app here
  if (asApp && !onAndroid(testInfo)) await context.addInitScript(androidApp);
  await context.addInitScript(deviceScenario, SCENARIO);
  // a code JS never gives: bridge.js as served, with the answer's code rewritten
  if (bridge) await context.route('**/bridge.js', async route => {
    const served = await route.fetch();
    const text = await served.text();
    let changed = text;
    for (const [from, to] of bridge) {
      expect(changed).toContain(from);
      changed = changed.replace(from, to);
    }
    await route.fulfill({ response: served, body: changed });
  });
  await start(page);
  await readBook(page, { title: 'Facts', author: 'Device Tests', rawChapters: chapters(2) });
  const keys = await storeKeys(page, /^b[0-9a-f]{14}$/);
  expect(keys.length).toBeGreaterThan(0);
  for (const key of keys) await put(page, key, null);
}

/** The pages whose kept view no longer reopens the book: once its file was found gone, the next start shows the library */
const reopened = new WeakSet();

/** The report of the next start, with the scenario played: the kept view reopens the book the first time, and the
    book's card after that */
async function reportOf(page, scenario) {
  await page.evaluate(([key, value]) => sessionStorage.setItem(key, JSON.stringify(value)), [SCENARIO, scenario]);
  await reload(page);
  if (reopened.has(page)) await card(page, 'Facts').click();
  reopened.add(page);
  await expect(page.getByRole('alert')).toContainText("This book's file is not in Quire's storage");
  return copiedReport(page);
}

test('the storage\'s quota and usage: each answer of navigator.storage.estimate is its own line (quire#1479)', async ({ page, context }, testInfo) => {
  await lostBook(page, context, testInfo);
  const storage = async scenario => line(await reportOf(page, { storage: scenario }), 'Storage quota and usage');
  expect(await storage('is')).toBe('Storage quota and usage: 1234 bytes used of a quota of 567890 bytes');
  expect(await storage('absent')).toBe('Storage quota and usage: not on this platform: there is no navigator.storage.estimate');
  const lookedUp = await storage('presence-throws');
  expect(lookedUp).toContain('unexpected: looking navigator.storage.estimate up threw, as Quire checked for it, a value of type object, written as JSON: {');
  expect(lookedUp).toContain('estimate refused to be looked up');
  const refused = await storage('refused');
  expect(refused).toContain('Storage quota and usage: refused, with a value of type object, written as JSON: {');
  expect(refused).toContain('no estimate here');
  const called = await storage('lookup-throws');
  expect(called).toContain('unexpected: looking navigator.storage.estimate up threw, as Quire called it, a value of type object, written as JSON: {');
  expect(called).toContain('estimate gone');
  const threw = await storage('throws');
  expect(threw).toContain('unexpected: navigator.storage.estimate() threw a value of type object, written as JSON: {');
  expect(threw).toContain('estimate broke');
  expect(await storage('no-promise')).toBe('Storage quota and usage: unexpected: navigator.storage.estimate() gave no promise but a value of type object, written as JSON: {"usage":1234,"quota":567890}');
  expect(await storage('odd')).toBe('Storage quota and usage: unexpected: an answer whose usage or quota is not a whole number of bytes: the answer is a value of type object, written as JSON: {"usage":"12","quota":34}; its usage a value of type string, written as JSON: "12"; its quota a value of type number, written as JSON: 34');
  const usage = await storage('usage-throws');
  expect(usage).toContain('unexpected: reading the usage of the answer threw a value of type object, written as JSON: {');
  expect(usage).toContain('usage unreadable');
  expect(usage).toContain('; the answer is a value of type object');
  const quota = await storage('quota-throws');
  expect(quota).toContain('unexpected: reading the quota of the answer threw a value of type object, written as JSON: {');
  expect(quota).toContain('quota unreadable');
  expect(quota).toContain('; its usage a value of type number, written as JSON: 5');
});

test('the storage\'s estimate not yet answered is said as being read, then as answered (quire#1479)', async ({ page, context }, testInfo) => {
  await lostBook(page, context, testInfo);
  await page.evaluate(([key, value]) => sessionStorage.setItem(key, JSON.stringify(value)), [SCENARIO, { storage: 'pending' }]);
  await reload(page);
  const alert = page.getByRole('alert');
  await expect(alert).toContainText("This book's file is not in Quire's storage");
  await alert.getByRole('button', { name: 'Copy details' }).click();
  const before = await page.evaluate(() => navigator.clipboard.readText());
  expect(line(before, 'Storage quota and usage')).toBe('Storage quota and usage: being read');
  await page.evaluate(() => window.__deviceRelease());
  expect(line(await copiedReport(page), 'Storage quota and usage')).toBe('Storage quota and usage: 1234 bytes used of a quota of 567890 bytes');
});

test('the package manager\'s facts of the app and the WebView, as the plugin answers them (quire#1479)', async ({ page, context }, testInfo) => {
  await lostBook(page, context, testInfo, { asApp: true });
  let report = await reportOf(page, {});
  expect(line(report, 'WebView version and date')).toBe(`WebView version and date: com.google.android.webview version 140.0.7339.207, last updated 1764000000000 ${TIME}`);
  expect(appLines(report)).toEqual([
    `App installed: 1765000000000 ${TIME}`,
    `App last updated: 1765500000000 ${TIME}`,
    'Signing key fingerprint: 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef (SHA-256 of each signing certificate)',
    'App id: dev.middlefield.quire',
    '(no line App package answer)',
  ]);
  report = await reportOf(page, { webview: 'none', app: 'two-keys' });
  expect(line(report, 'WebView version and date')).toBe('WebView version and date: none: the package manager reports no WebView package');
  expect(line(report, 'Signing key fingerprint')).toBe(`Signing key fingerprint: 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef, ${'f'.repeat(64)} (SHA-256 of each signing certificate)`);
  report = await reportOf(page, { webview: 'no-version' });
  expect(line(report, 'WebView version and date')).toBe(`WebView version and date: com.google.android.webview, with no version name, last updated 1764000000000 ${TIME}`);
  report = await reportOf(page, { webview: 'empty-version' });
  expect(line(report, 'WebView version and date')).toBe(`WebView version and date: com.google.android.webview, with an empty version name, last updated 1764000000000 ${TIME}`);
});

test('the package manager refused, or the platform has no plugin: each said as its own (quire#1479)', async ({ page, context }, testInfo) => {
  await lostBook(page, context, testInfo, { asApp: true });
  let report = await reportOf(page, { app: 'name-not-found', webview: 'unexpected' });
  let app = appLines(report);
  expect(app.slice(0, 4)).toEqual(['App installed', 'App last updated', 'Signing key fingerprint', 'App id'].map(l => `${l}: refused: NAME_NOT_FOUND`));
  expect(app[4]).toContain('App package answer: refused: NAME_NOT_FOUND, with the message: no such package; the rejection is a value of type object, written as JSON: {');
  expect(line(report, 'WebView version and date')).toContain('WebView version and date: refused: UNEXPECTED, with the message: package manager died; the rejection is a value of type object');
  report = await reportOf(page, { app: 'unexpected', webview: 'invalid-options' });
  app = appLines(report);
  expect(app[0]).toBe('App installed: refused: UNEXPECTED');
  expect(app[4]).toContain('App package answer: refused: UNEXPECTED, with the message: package manager died; the rejection is');
  expect(line(report, 'WebView version and date')).toContain('WebView version and date: refused: INVALID_OPTIONS, with an empty message; the rejection is');
  report = await reportOf(page, { app: 'invalid-options', webview: 'name-not-found' });
  app = appLines(report);
  expect(app[0]).toBe('App installed: refused: INVALID_OPTIONS');
  expect(app[4]).toContain('App package answer: refused: INVALID_OPTIONS, with an empty message; the rejection is');
  // NAME_NOT_FOUND is getAppPackage's code: getWebViewPackage documents none such
  expect(line(report, 'WebView version and date')).toContain('WebView version and date: unexpected: the field code of the plugin\'s rejection is one only another method documents, in a value of type object');
  report = await reportOf(page, { app: 'unimplemented', webview: 'unimplemented' });
  app = appLines(report);
  expect(app.slice(0, 4)).toEqual(['App installed', 'App last updated', 'Signing key fingerprint', 'App id'].map(l => `${l}: not on this platform: the package-info plugin answered UNIMPLEMENTED`));
  expect(app[4]).toContain('App package answer: not on this platform: the package-info plugin answered UNIMPLEMENTED, with a value of type object');
  expect(line(report, 'WebView version and date')).toContain('WebView version and date: not on this platform: the package-info plugin answered UNIMPLEMENTED, with a value of type object');
  report = await reportOf(page, { plugin: 'absent' });
  expect([line(report, 'WebView version and date'), ...appLines(report)]).toEqual([
    `WebView version and date: ${NO_PLUGIN}`, `App installed: ${NO_PLUGIN}`, `App last updated: ${NO_PLUGIN}`,
    `Signing key fingerprint: ${NO_PLUGIN}`, `App id: ${NO_PLUGIN}`, '(no line App package answer)',
  ]);
  report = await reportOf(page, { plugin: 'gone-at-call' });
  const gone = 'not on this platform: there was no package-info plugin to call';
  expect([line(report, 'WebView version and date'), ...appLines(report)]).toEqual([
    `WebView version and date: ${gone}`, `App installed: ${gone}`, `App last updated: ${gone}`,
    `Signing key fingerprint: ${gone}`, `App id: ${gone}`, '(no line App package answer)',
  ]);
  report = await reportOf(page, { plugin: 'presence-throws' });
  app = appLines(report);
  expect(app.slice(0, 4)).toEqual(['App installed', 'App last updated', 'Signing key fingerprint', 'App id'].map(l => `${l}: ${SEE}`));
  expect(app[4]).toContain('App package answer: unexpected: looking the package-info plugin up threw, as Quire checked for it, a value of type object');
  expect(app[4]).toContain('plugin refused to be looked up');
  expect(line(report, 'WebView version and date')).toContain('WebView version and date: unexpected: looking the package-info plugin up threw, as Quire checked for it, a value of type object');
});

test('what the package-info atoms do not recognise is said with what JS wrote down (quire#1479)', async ({ page, context }, testInfo) => {
  await lostBook(page, context, testInfo, { asApp: true });
  let report = await reportOf(page, { app: 'not-json', webview: 'not-object' });
  expect(appLines(report)[0]).toBe(`App installed: ${SEE}`);
  expect(appLines(report)[4]).toBe('App package answer: unexpected: the plugin\'s answer is not written as JSON, it is a value of type undefined, with no text');
  expect(line(report, 'WebView version and date')).toBe('WebView version and date: unexpected: the plugin\'s answer is not a JSON object, it is a value of type number, written as JSON: 5');
  report = await reportOf(page, { app: 'unparsed', webview: 'field-odd' });
  expect(appLines(report)[4]).toMatch(/^App package answer: unexpected: the plugin's answer does not parse as JSON \(TooDeep at byte [0-9]+\), it is a value of type object, written as JSON: \[\[\[/);
  expect(line(report, 'WebView version and date')).toBe('WebView version and date: unexpected: the field webViewPackage of the plugin\'s answer is neither an object nor null, in a value of type object, written as JSON: {"webViewPackage":"x"}');
  report = await reportOf(page, { app: 'method-lookup-throws', webview: 'call-throws' });
  expect(appLines(report)[4]).toContain('App package answer: unexpected: looking the plugin\'s method up threw a value of type object');
  expect(appLines(report)[4]).toContain('no such method here');
  expect(line(report, 'WebView version and date')).toContain('WebView version and date: unexpected: the plugin\'s method threw a value of type object');
  expect(line(report, 'WebView version and date')).toContain('method broke');
  report = await reportOf(page, { app: 'time-odd', webview: 'no-promise' });
  expect(appLines(report)[4]).toContain('App package answer: unexpected: the field firstInstallTime of the plugin\'s answer is not decimal digits, in a value of type object');
  expect(line(report, 'WebView version and date')).toContain('WebView version and date: unexpected: the plugin\'s method gave no promise but a value of type object, written as JSON: {"webViewPackage":{');
  report = await reportOf(page, { plugin: 'throws-at-call' });
  expect(appLines(report)[4]).toContain('App package answer: unexpected: looking the package-info plugin up threw, as Quire called it, a value of type object');
  expect(line(report, 'WebView version and date')).toContain('WebView version and date: unexpected: looking the package-info plugin up threw, as Quire called it, a value of type object');
  expect(line(report, 'WebView version and date')).toContain('plugin gone');
});

test('the package-info answers not yet given are said as being read, then as answered (quire#1479)', async ({ page, context }, testInfo) => {
  await lostBook(page, context, testInfo, { asApp: true });
  await page.evaluate(([key, value]) => sessionStorage.setItem(key, JSON.stringify(value)), [SCENARIO, { app: 'pending', webview: 'pending' }]);
  await reload(page);
  const alert = page.getByRole('alert');
  await expect(alert).toContainText("This book's file is not in Quire's storage");
  await alert.getByRole('button', { name: 'Copy details' }).click();
  const before = await page.evaluate(() => navigator.clipboard.readText());
  expect([line(before, 'WebView version and date'), ...appLines(before)]).toEqual([
    'WebView version and date: being read', 'App installed: being read', 'App last updated: being read',
    'Signing key fingerprint: being read', 'App id: being read', '(no line App package answer)',
  ]);
  await page.evaluate(() => window.__deviceRelease());
  const after = await copiedReport(page);
  expect(line(after, 'App id')).toBe('App id: dev.middlefield.quire');
  expect(line(after, 'WebView version and date')).toBe(`WebView version and date: com.google.android.webview version 140.0.7339.207, last updated 1764000000000 ${TIME}`);
});

// Codes JS never gives: bridge.js with the code of an answer, or of a check, rewritten
const ANSWER_CODES = [
  ['return 1 + answer + used + 100000 * estimateKeep(id, 2, quota);', 'return 8 + answer + used + 100000 * estimateKeep(id, 2, quota);'],
  ['.then(v => 1 + 10 * estimateKeep(id, 0, v), e => 2 + 10 * estimateKeep(id, 0, e))', '.then(v => 8 + 10 * estimateKeep(id, 0, v), e => 2 + 10 * estimateKeep(id, 0, e))'],
];
const PRESENCE_CODES = [
  ['return (s && s.estimate) ? 1 : 2;', 'return 4;'],
  [" ? 1 : 2; }\n    catch (e) { return 3 + 10 * estimateKeep(-1, 1, e); }", " ? 4 : 4; }\n    catch (e) { return 3 + 10 * estimateKeep(-1, 1, e); }"],
];

test('an answer with a code JS never gives is said as such, with the texts JS kept (quire#1479)', async ({ page, context }, testInfo) => {
  await lostBook(page, context, testInfo, { asApp: true, bridge: ANSWER_CODES });
  const report = await reportOf(page, { storage: 'is' });
  expect(line(report, 'Storage quota and usage')).toMatch(/^Storage quota and usage: unexpected: answer code [0-9]+8, which JS never gives, kept with the text: \{"usage":1234,"quota":567890\}; then the text: 1234; then the text: 567890$/);
  expect(appLines(report)[0]).toBe(`App installed: ${SEE}`);
  expect(appLines(report)[4]).toMatch(/^App package answer: unexpected: answer code [0-9]+8, which JS never gives, kept with the text: \{"packageName":"dev\.middlefield\.quire",/);
  expect(line(report, 'WebView version and date')).toMatch(/^WebView version and date: unexpected: answer code [0-9]+8, which JS never gives, kept with the text: \{"webViewPackage":\{/);
});

test('a check with a code JS never gives is said as such (quire#1479)', async ({ page, context }, testInfo) => {
  await lostBook(page, context, testInfo, { asApp: true, bridge: PRESENCE_CODES });
  const report = await reportOf(page, {});
  expect(line(report, 'Storage quota and usage')).toBe('Storage quota and usage: unexpected: presence code 4, which JS never gives, kept with nothing');
  expect(appLines(report)[0]).toBe(`App installed: ${SEE}`);
  expect(appLines(report)[4]).toBe('App package answer: unexpected: presence code 4, which JS never gives, kept with nothing');
  expect(line(report, 'WebView version and date')).toBe('WebView version and date: unexpected: presence code 4, which JS never gives, kept with nothing');
});
