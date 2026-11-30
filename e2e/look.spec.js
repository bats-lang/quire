// The look the page wears follows the platform it runs on (quire#688, keyword: platform look):
// Material in Chromium and in an app's WebView, Apple's HIG in Safari and WebKit and in Firefox
// on a Mac, Material in Firefox on any other system. Each row of src/look.bats's table is
// played by a context of its own that says what the platform says: the user agent, and what an
// init script gives navigator (platform, touch points, no userAgentData outside Blink) and
// Capacitor (an app shell). The page's root says the look it chose (data-look); bridge reads
// the same facts the rows set, so a row proves bridge's decoding and the table together.
//
// The engine itself is Chromium in every row: bridge reads only these facts (bridge's platform
// atom), so a row stands for its platform as far as what is read goes, not as a rendering.

import { test, expect, androidApp } from './fixtures.js';
import { start, libraryShown } from './helpers.js';

const WINDOWS_CHROME = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36';
const LINUX_CHROME = 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36';
const MAC_CHROME = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36';
const MAC_SAFARI = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15';
const MAC_FIREFOX = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10.15; rv:133.0) Gecko/20100101 Firefox/133.0';
const WINDOWS_FIREFOX = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:133.0) Gecko/20100101 Firefox/133.0';
const LINUX_FIREFOX = 'Mozilla/5.0 (X11; Linux x86_64; rv:133.0) Gecko/20100101 Firefox/133.0';
const IPHONE_SAFARI = 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1';
const IPHONE_CHROME = 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/131.0.6778.73 Mobile/15E148 Safari/604.1';
const IPHONE_WEBVIEW = 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148';
const ANDROID_CHROME = 'Mozilla/5.0 (Linux; Android 15; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36';
const ANDROID_WEBVIEW = 'Mozilla/5.0 (Linux; Android 15; Pixel 8 Build/AP4A.250105.002; wv) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/140.0.7339.207 Mobile Safari/537.36';

// userAgentData exists in Blink only (Firefox and Safari have none), and its platform is the
// system's; the rows of other engines remove it, the Blink rows leave the browser's own
const ROWS = [
  { name: 'Chrome on Windows', userAgent: WINDOWS_CHROME, platform: 'Win32', touch: 0, look: 'material' },
  { name: 'Chrome on Linux', userAgent: LINUX_CHROME, platform: 'Linux x86_64', touch: 0, look: 'material' },
  { name: 'Chrome on a Mac', userAgent: MAC_CHROME, platform: 'MacIntel', touch: 0, look: 'material' },
  { name: 'Chrome on Android', userAgent: ANDROID_CHROME, platform: 'Linux armv81', touch: 5, look: 'material' },
  { name: 'Safari on a Mac', userAgent: MAC_SAFARI, platform: 'MacIntel', touch: 0, noUserAgentData: true, look: 'hig' },
  { name: 'Firefox on a Mac', userAgent: MAC_FIREFOX, platform: 'MacIntel', touch: 0, noUserAgentData: true, look: 'hig' },
  { name: 'Firefox on Windows', userAgent: WINDOWS_FIREFOX, platform: 'Win32', touch: 0, noUserAgentData: true, look: 'material' },
  { name: 'Firefox on Linux', userAgent: LINUX_FIREFOX, platform: 'Linux x86_64', touch: 0, noUserAgentData: true, look: 'material' },
  { name: 'Safari on an iPhone', userAgent: IPHONE_SAFARI, platform: 'iPhone', touch: 5, noUserAgentData: true, look: 'hig' },
  { name: 'Chrome on an iPhone (WebKit)', userAgent: IPHONE_CHROME, platform: 'iPhone', touch: 5, noUserAgentData: true, look: 'hig' },
  { name: 'Safari on an iPad in its desktop mode', userAgent: MAC_SAFARI, platform: 'MacIntel', touch: 5, noUserAgentData: true, look: 'hig' },
  { name: 'an Android WebView of the app', userAgent: ANDROID_WEBVIEW, platform: 'Linux armv81', touch: 5, app: androidApp, look: 'material' },
  // Capacitor's getPlatform answers 'ios' in an app; isNativePlatform stays false here so the page
  // takes its browser branches (the app has no iOS branch to play)
  { name: 'a WKWebView of an iOS app', userAgent: IPHONE_WEBVIEW, platform: 'iPhone', touch: 5, noUserAgentData: true,
    app: () => { window.Capacitor = { getPlatform: () => 'ios', isNativePlatform: () => false }; }, look: 'material' },
  // a platform nobody names is Material, not a look chosen by chance
  { name: 'a user agent nobody knows', userAgent: 'Unknown/1.0', platform: '', touch: 0, noUserAgentData: true, look: 'material' },
];

for (const row of ROWS) {
  test(`${row.name} wears the ${row.look} look`, async ({ browser }, testInfo) => {
    test.skip(testInfo.project.name !== 'desktop', 'each row makes its own context, so the one project plays them');
    const context = await browser.newContext({ userAgent: row.userAgent, hasTouch: row.touch > 0 });
    await context.addInitScript(({ platform, touch, noUserAgentData }) => {
      Object.defineProperty(navigator, 'platform', { get: () => platform });
      Object.defineProperty(navigator, 'maxTouchPoints', { get: () => touch });
      if (noUserAgentData) Object.defineProperty(navigator, 'userAgentData', { get: () => undefined });
    }, { platform: row.platform, touch: row.touch, noUserAgentData: Boolean(row.noUserAgentData) });
    if (row.app) await context.addInitScript(row.app);
    const page = await context.newPage();
    const errors = await start(page);
    await expect(libraryShown(page)).toBeVisible();
    await expect(page.locator('#bats-root')).toHaveAttribute('data-look', row.look);
    expect(errors).toEqual([]);
    await context.close();
  });
}
