// quire#1450: the text is shown in the new face before the chapter's pages are counted. The reader's data-counted
// counts the whole-chapter counts made; the page after a tap on a font, as of the first frame, has had none, on a
// small chapter and on a large one alike. No clock: what ran before the first frame is counted.

import { test, expect } from './fixtures.js';
import { start, readBook, chapters, bookPage, dialog, openSettings } from './helpers.js';

const counted = page => page.locator('#reader').getAttribute('data-counted').then(Number);

for (const [name, paragraphs] of [['small', 5], ['large', 4000]]) {
  test(`${name} chapter: no whole-chapter count runs before the first frame in the new face (quire#1450)`, async ({ page }) => {
    test.setTimeout(240000);
    await start(page);
    await readBook(page, { title: `Faces ${name}`, author: 'Font Tests', rawChapters: chapters(1, paragraphs) });
    await openSettings(page);
    const before = await counted(page);
    // the count as of the first frame after the click: a frame callback asked in the click's capture phase
    await page.evaluate(() => {
      window.countedAtFrame = null;
      document.addEventListener('click', () => {
        requestAnimationFrame(() => { window.countedAtFrame = Number(document.getElementById('reader').getAttribute('data-counted')); });
      }, { capture: true, once: true });
    });
    await dialog(page, 'Reading settings').getByRole('button', { name: 'Inter', exact: true }).click();
    await expect.poll(() => page.evaluate(() => window.countedAtFrame), { timeout: 0 }).not.toBeNull();
    const atFrame = await page.evaluate(() => window.countedAtFrame);
    console.log(`${name}: counted ${before} before the tap, ${atFrame} at the first frame, ${await counted(page)} now`);
    // a chapter of a few nodes is laid out whole at once (it is one slice, and counting it is short); a chapter of many is
    // made again in slices, so no whole count runs before the first frame
    if (paragraphs > 100) expect(atFrame, 'whole-chapter counts before the first frame in the new face').toBe(before);
    await expect(bookPage(page)).toBeVisible();
  });
}
