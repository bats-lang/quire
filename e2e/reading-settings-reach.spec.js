// quire#1184: every control in the body of each tab of the reading settings can
// be reached with a pointer, at the default font scale and at 200% (quire#705),
// at 320 x 640 where the sticky head and foot once filled the 55dvh sheet and
// left no scrolling area (same cause as quire#893). `click({ trial: true })`
// does what a click does but the press: it scrolls the control into view and
// waits until it is the topmost thing at its centre, so a control under the head
// or the foot times out. Keyword: reading-settings-reach.

import { test, expect } from './fixtures.js';
import { start, readBook, chapters, openReadingSettings, readingSettings } from './helpers.js';
import { scaledBy } from './font-scale.js';

test.use({ isMobile: true });

const TABS = ['Look', 'Page', 'Turning', 'Read aloud'];

for (const percent of [100, 200]) {
  test(`every control of the reading settings' tabs is reached by a pointer at ${percent}% at 320 x 640`, async ({ page }) => {
    await page.setViewportSize({ width: 320, height: 640 });
    await page.addInitScript(scaledBy(percent));
    await start(page);
    await readBook(page, { title: 'Reach', author: 'Settings Tests', rawChapters: chapters(1, 3) });
    for (const tab of TABS) {
      await openReadingSettings(page, tab);
      const panel = readingSettings(page).getByRole('tabpanel');
      const controls = panel.locator('button, a[href], select, input:not([type=hidden]):not([type=file]), [role=switch], [role=slider]');
      const total = await controls.count();
      for (let at = 0; at < total; at++) {
        const control = controls.nth(at);
        if (!(await control.isVisible())) continue;
        const name = (await control.getAttribute('aria-label')) || (await control.textContent()) || (await control.getAttribute('id'));
        await control.click({ trial: true, timeout: 5000 }).catch(error => {
          throw new Error(`${tab} tab: ${String(name).trim().slice(0, 40)} cannot be reached by a pointer: ${error.message.split('\n')[0]}`);
        });
      }
    }
  });
}
