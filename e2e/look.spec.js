// The look the page wears follows the platform it runs on (quire#688, quire#1334, keyword:
// platform look): each row of src/look.bats's table, and the reader's Design setting over it.
// Each row is played by a context of its own that says what the platform says: the user agent,
// and what an init script gives navigator (platform, touch points, userAgentData) and Capacitor
// (an app shell). The page's root says the look it chose (data-look).
//
// Bridge reads the system from the user agent first, then userAgentData.platform, then
// navigator.platform (bridge's src/platform.bats, _read_os): every row sets all three to its own
// system (userAgentData only in Blink, which alone has it), so no row leans on the runner's own.
// The Mac rows share one system token, "Macintosh": Safari's row, HIG, shows it is read as a
// Mac, so Chrome's Material there is the Mac's Blink branch and not another system's Material.
//
// The engine itself is Chromium in every row: bridge reads only these facts, so a row stands for
// its platform as far as what is read goes, not as a rendering. The rows are the desktop
// project's only: a row makes its own context, so another project would play the same row again.

import { test, expect, androidApp } from './fixtures.js';
import { start, libraryShown, bookPage, readBook, chapters, openReadingSettings, readingSettings, reload } from './helpers.js';

test.describe.configure({ mode: 'parallel' }); // parallel-tests: each test takes a worker's turn, not each file (quire#1468)

const WINDOWS_CHROME = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36';
const LINUX_CHROME = 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36';
const MAC_CHROME = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36';
const MAC_SAFARI = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15';
const MAC_FIREFOX = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10.15; rv:133.0) Gecko/20100101 Firefox/133.0';
const WINDOWS_FIREFOX = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:133.0) Gecko/20100101 Firefox/133.0';
const LINUX_FIREFOX = 'Mozilla/5.0 (X11; Linux x86_64; rv:133.0) Gecko/20100101 Firefox/133.0';
const IPHONE_SAFARI = 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1';
const IPHONE_CHROME = 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/131.0.6778.73 Mobile/15E148 Safari/604.1';
const IPHONE_FIREFOX = 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) FxiOS/133.0 Mobile/15E148 Safari/605.1.15';
const IPHONE_EDGE = 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) EdgiOS/131.0.2903.92 Version/18.0 Mobile/15E148 Safari/604.1';
const IPHONE_WEBKIT_UNBRANDED = 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 Safari/604.1';
const IPHONE_WEBVIEW = 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148';
const ANDROID_CHROME = 'Mozilla/5.0 (Linux; Android 15; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36';
const IPHONE_BLINK = 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36';
const ANDROID_WEBVIEW = 'Mozilla/5.0 (Linux; Android 15; Pixel 8 Build/AP4A.250105.002; wv) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/140.0.7339.207 Mobile Safari/537.36';

// userAgentData exists in Blink only (Firefox and Safari have none): a Blink row gives it the
// row's system, the rows of other engines remove it
const ROWS = [
  { name: 'Chrome on Windows', userAgent: WINDOWS_CHROME, platform: 'Win32', agentPlatform: 'Windows', touch: 0, look: 'material' },
  { name: 'Chrome on Linux', userAgent: LINUX_CHROME, platform: 'Linux x86_64', agentPlatform: 'Linux', touch: 0, look: 'material' },
  { name: 'Chrome on a Mac', userAgent: MAC_CHROME, platform: 'MacIntel', agentPlatform: 'macOS', touch: 0, look: 'material' },
  { name: 'Chrome on Android', userAgent: ANDROID_CHROME, platform: 'Linux armv81', agentPlatform: 'Android', touch: 5, look: 'material' },
  { name: 'Safari on a Mac', userAgent: MAC_SAFARI, platform: 'MacIntel', touch: 0, look: 'hig' },
  { name: 'Firefox on a Mac', userAgent: MAC_FIREFOX, platform: 'MacIntel', touch: 0, look: 'hig' },
  { name: 'Firefox on Windows', userAgent: WINDOWS_FIREFOX, platform: 'Win32', touch: 0, look: 'material' },
  { name: 'Firefox on Linux', userAgent: LINUX_FIREFOX, platform: 'Linux x86_64', touch: 0, look: 'material' },
  { name: 'Safari on an iPhone', userAgent: IPHONE_SAFARI, platform: 'iPhone', touch: 5, look: 'hig' },
  // CriOS/, FxiOS/ and EdgiOS/ are WebKit, but the owner's table names the brand: "Chrome / Chromium
  // (any OS)" and "Firefox on any other OS" are Material (bridge reads the brand beside the engine)
  { name: 'Chrome on an iPhone (WebKit)', userAgent: IPHONE_CHROME, platform: 'iPhone', touch: 5, look: 'material' },
  { name: 'Firefox on an iPhone (WebKit)', userAgent: IPHONE_FIREFOX, platform: 'iPhone', touch: 5, look: 'material' },
  { name: 'Edge on an iPhone (WebKit)', userAgent: IPHONE_EDGE, platform: 'iPhone', touch: 5, look: 'material' },
  // WebKit with no brand token: the table's "Safari / WebKit" row
  { name: 'WebKit with no brand on an iPhone', userAgent: IPHONE_WEBKIT_UNBRANDED, platform: 'iPhone', touch: 5, look: 'hig' },
  // an iPhone whose user agent says Blink: Chrome's own row of the owner's table, Material
  { name: 'Blink on an iPhone', userAgent: IPHONE_BLINK, platform: 'iPhone', agentPlatform: 'iOS', touch: 5, look: 'material' },
  { name: 'Safari on an iPad in its desktop mode', userAgent: MAC_SAFARI, platform: 'MacIntel', touch: 5, look: 'hig' },
  { name: 'an Android WebView of the app', userAgent: ANDROID_WEBVIEW, platform: 'Linux armv81', agentPlatform: 'Android', touch: 5, app: androidApp, look: 'material' },
  // Capacitor's getPlatform answers 'ios' in an app; isNativePlatform stays false here so the page
  // takes its browser branches (the app has no iOS branch to play)
  { name: 'a WKWebView of an iOS app', userAgent: IPHONE_WEBVIEW, platform: 'iPhone', touch: 5,
    app: () => { window.Capacitor = { getPlatform: () => 'ios', isNativePlatform: () => false }; }, look: 'material' },
  // a platform nobody names is Material, not a look chosen by chance
  { name: 'a user agent nobody knows', userAgent: 'Unknown/1.0', platform: '', touch: 0, look: 'material' },
  // the system is an iPhone's (navigator.platform) and the engine nobody's: Material, not HIG
  { name: 'a user agent nobody knows on an iPhone', userAgent: 'Unknown/1.0', platform: 'iPhone', touch: 5, look: 'material' },
];

const desktopOnly = testInfo => test.skip(testInfo.project.name !== 'desktop', 'a row makes its own context: once, in desktop, is enough');

for (const row of ROWS) {
  test(`${row.name} wears the ${row.look} look`, async ({ browser }, testInfo) => {
    desktopOnly(testInfo);
    const context = await browser.newContext({ userAgent: row.userAgent, hasTouch: row.touch > 0 });
    await context.addInitScript(({ platform, touch, agentPlatform }) => {
      Object.defineProperty(navigator, 'platform', { get: () => platform });
      Object.defineProperty(navigator, 'maxTouchPoints', { get: () => touch });
      const agentData = agentPlatform === null ? undefined : { platform: agentPlatform, mobile: touch > 0, brands: [] };
      Object.defineProperty(navigator, 'userAgentData', { get: () => agentData });
    }, { platform: row.platform, touch: row.touch, agentPlatform: row.agentPlatform ?? null });
    if (row.app) await context.addInitScript(row.app);
    const page = await context.newPage();
    const errors = await start(page);
    await expect(libraryShown(page)).toBeVisible();
    await expect(page.locator('#bats-root')).toHaveAttribute('data-look', row.look);
    expect(errors).toEqual([]);
    await context.close();
  });
}

// Settings, Design: Apple's look on a device whose own is Material (the desktop project's Chromium
// on Linux), kept across a relaunch, and Device gives the device's look back (quire#1334)
test('the Design setting chooses the look over the device\'s, and keeps it', async ({ page }, testInfo) => {
  desktopOnly(testInfo);
  const errors = await start(page);
  const root = page.locator('#bats-root');
  await expect(root).toHaveAttribute('data-look', 'material');
  await readBook(page, { title: 'Designed', author: 'Chooser', rawChapters: chapters(2) });
  await openReadingSettings(page, 'Look');
  const design = readingSettings(page).getByRole('group', { name: 'Design' });
  await expect(design.getByRole('button', { name: 'Device' })).toHaveAttribute('aria-pressed', 'true');
  await design.getByRole('button', { name: 'Apple' }).click();
  await expect(root).toHaveAttribute('data-look', 'hig');
  await expect(design.getByRole('button', { name: 'Apple' })).toHaveAttribute('aria-pressed', 'true');
  await reload(page);
  // the book that was open is open again (as in settings.spec.js)
  await expect(bookPage(page)).toBeVisible();
  await expect(root).toHaveAttribute('data-look', 'hig');
  await openReadingSettings(page, 'Look');
  await expect(design.getByRole('button', { name: 'Apple' })).toHaveAttribute('aria-pressed', 'true');
  await design.getByRole('button', { name: 'Device' }).click();
  await expect(root).toHaveAttribute('data-look', 'material');
  expect(errors).toEqual([]);
});
