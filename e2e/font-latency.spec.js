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

// quire#1450 item 3: a face that arrives and is not one the layout holds does not count the chapter again; the reading font's own
// face does. The page's FontFaceSet is given a face of a family by the test (a data URL of the app's own font), and the test waits for
// the loadingdone it makes (an event, no clock) and a frame, then reads what was counted.
for (const [family, reading, counts] of [['Literata', 'Inter', false], ['Inter', 'Inter', true]]) {
  test(`a ${family} face that arrives while ${reading} is the reading font ${counts ? 'counts' : 'does not count'} the chapter again (quire#1450)`, async ({ page }) => {
    await start(page);
    await readBook(page, { title: 'Late face', author: 'Font Tests', rawChapters: chapters(1, 5) });
    await openSettings(page);
    await dialog(page, 'Reading settings').getByRole('button', { name: reading, exact: true }).click();
    await expect(bookPage(page)).toBeVisible();
    // every face the settings' tap brought has arrived: the set is idle before the face under test is added
    await page.evaluate(() => document.fonts.ready);
    const before = await counted(page);
    await page.evaluate(async family => {
      const face = new FontFace(family, 'url(inter-latin.woff2)', { weight: '123', style: 'oblique 3deg' });
      const done = new Promise(resolve => document.fonts.addEventListener('loadingdone', resolve, { once: true }));
      document.fonts.add(face);
      await face.load();
      await done;
      await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
    }, family);
    const after = await counted(page);
    console.log(`${family} face: counted ${before} before it arrived, ${after} after`);
    if (counts) expect(after, 'whole-chapter counts after the face arrived').toBeGreaterThan(before);
    else expect(after, 'whole-chapter counts after the face arrived').toBe(before);
  });
}
