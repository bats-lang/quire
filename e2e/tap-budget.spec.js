// A tap on the page of the 5 MB novel answers at once (quire#1658). A tap in the middle of the page brings up the bars (or takes them down); a
// reader waits for the page to answer, so the time from the tap to the first frame that shows the bars is a budget, judged here on the page
// the reader sees and not on the work. The tap is the project's own input: a mouse click on the desktop, a finger (touch events) on the phone.
// The book is the one of pathological.spec.js at the size of the window (sizedTo), so every project draws the same number of columns; the
// budget is one number for every project and is not scaled by how fast the machine is.

import { test, expect } from './fixtures.js';
import { start, importFiles, epubFile, bookPage, rawMouse } from './helpers.js';
import { novelBook, NOVEL_BYTES } from './pathological-books.js';
import { settled, sizedTo } from './pathological-steps.js';

// Playwright's trace snapshots the whole DOM at every action (2 to 3 s on a chapter of 30,000 elements), which is the harness's cost and not the app's
test.use({ trace: 'off', screenshot: 'only-on-failure' });

const touch = testInfo => ['android', 'mobile-portrait', 'mobile-landscape'].includes(testInfo.project.name);

/** A tap at a place: a finger (touch events made from the mouse's commands, as touch-selection.spec.js plays one: the commands are not awaited, since
    Chromium answers a command after a press only once it is released) or a mouse click. Answers what ends the finger's hold on the mouse. */
async function tapAt(page, testInfo, x, y) {
  if (!touch(testInfo)) { await rawMouse(page, 'click', x, y); return async () => {}; }
  const cdp = await page.context().newCDPSession(page);
  await cdp.send('Emulation.setEmitTouchEventsForMouse', { enabled: true, configuration: 'mobile' });
  const send = (type, buttons) => cdp.send('Input.dispatchMouseEvent', { type, x, y, button: type === 'mouseMoved' ? 'none' : 'left', buttons, clickCount: 1 }).catch(() => {});
  send('mouseMoved', 0);
  send('mousePressed', 1);
  send('mouseReleased', 0);
  return async () => {
    await cdp.send('Emulation.setEmitTouchEventsForMouse', { enabled: false }).catch(() => {});
    await cdp.detach().catch(() => {});
  };
}

/** Arms the page to time its next tap: from the pointer's release (its time stamp) to the end of the first frame in which the bars are shown
    (a frame's callback sees the bars, and the message that follows it comes when that frame's rendering, PrePaint included, has ended) */
async function armTimer(page) {
  await page.evaluate(() => {
    window.quireTap = { ms: null };
    const shown = () => document.getElementById('reader-bottom-bar').checkVisibility();
    const before = shown();
    document.addEventListener('pointerup', (up) => {
      const frame = () => {
        if (shown() === before) { requestAnimationFrame(frame); return; }
        const channel = new MessageChannel();
        channel.port1.onmessage = () => { window.quireTap.ms = performance.now() - up.timeStamp; };
        channel.port2.postMessage(0);
      };
      requestAnimationFrame(frame);
    }, { capture: true, once: true });
  });
}

// What a tap cost (a trace of the tap on the desktop, 1024 x 768, the 5 MB novel): 1.3 to 1.4 s of Chrome's PrePaint, which walks the 55,000 layout objects
// of the chapter's 1800 columns (PaintInvalidator::InvalidatePaint) after a change of the class attribute of #reader, the ancestor of the chapter, which the
// bars' show and hide was (`rv` and `rv chrome-off`). A change of any other attribute of #reader (a data attribute with the same rules), or of the display of
// the bars themselves, costs 30 to 60 ms in the same frame; so the bars are a data attribute now (`data-chrome`), and a tap takes 30 to 60 ms (keyword: tap-budget).
// A tap answers within a tenth of a second (an answer within 100 ms is instant to the reader, Nielsen's limit), 150 ms here with room for a loaded runner.
const TAP_BUDGET_MS = 150;

test('@serial a tap on the page of the 5 MB novel shows the bars within the budget', async ({ page }, testInfo) => {
  test.setTimeout(180000);
  const slow = expect.configure({ timeout: 120000 });
  const errors = await start(page);
  await importFiles(page, [epubFile(novelBook(Math.round(NOVEL_BYTES * sizedTo(page))))], 1);
  await page.getByRole('region', { name: /^(Continue reading|Books)$/ }).getByRole('group').filter({ hasText: 'Single File' }).first().click();
  await slow(bookPage(page)).toBeVisible();
  await slow(page.locator('#indicator-pages')).toHaveText(/ of \d+ in chapter|% of chapter/);
  await settled(page);
  const hint = page.getByText('Tap the middle for the menu.');
  if (await hint.isVisible()) await hint.click();
  await expect(hint).toBeHidden();
  await settled(page);
  const box = await bookPage(page).boundingBox();
  const taken = [];
  for (const nth of [1, 2, 3, 4]) {
    await armTimer(page);
    const lift = await tapAt(page, testInfo, box.x + box.width / 2, box.y + box.height / 2);
    await expect.poll(() => page.evaluate(() => window.quireTap.ms), { timeout: 60000 }).not.toBeNull();
    taken.push(await page.evaluate(() => window.quireTap.ms));
    await lift();
    await settled(page);
  }
  console.log(`${testInfo.project.name}: a tap to the first frame with the bars, in ms: ${taken.map(Math.round).join(', ')}`);
  expect(Math.max(...taken), `each tap's time to the first frame with the bars (${taken.map(Math.round)} ms)`).toBeLessThan(TAP_BUDGET_MS);
  expect(errors).toEqual([]);
});
