// Spreads (EPUB 3.3 §8.2.2, EPUB RS 3.3 §8.1): a fixed-layout book is
// shown two pages at a time as its rendition:spread and the Columns
// setting say, its pages paired as Apple Books pairs them: the first
// page alone on the right (on the left read right to left), each later
// one on the side after the one before it unless its itemref asks for
// one, a centred page alone; the two meet in the middle with no gap.

import { test, expect } from './fixtures.js';
import {
  start, bookPage, dialog, openSettings, fixedLayoutBook, fixedPlace, readFixed, fixedBoxes,
  readingSettings, openReadingSettings,
} from './helpers.js';

const LANDSCAPE = { width: 1024, height: 768 };
const PORTRAIT = { width: 375, height: 667 };

/** The names of the images shown, left to right ('' for a blank side) */
async function sidesShown(page) {
  const { sides } = await fixedBoxes(page);
  return sides.map(side => side.image ? side.image.name : '');
}

/** Waits until the images shown, left to right, are names, all loaded */
async function expectSides(page, names) {
  await expect.poll(async () => {
    const { sides } = await fixedBoxes(page);
    const loaded = sides.every(side => !side.image || side.image.loaded);
    return loaded ? sides.map(side => side.image ? side.image.name : '') : 'loading';
  }).toEqual(names);
}

/** The spread fits the view whole and is centred, its two sides the
    same size, meeting with no gap */
async function expectSpread(page) {
  const { view, sides } = await fixedBoxes(page);
  expect(sides).toHaveLength(2);
  const [left, right] = sides;
  expect(Math.abs(left.x + left.w - right.x)).toBeLessThan(1.5);
  expect(Math.abs(left.w - right.w)).toBeLessThan(1);
  expect(Math.abs(left.h - right.h)).toBeLessThan(1);
  expect(left.w + right.w).toBeLessThanOrEqual(view.w + 1);
  expect(left.h).toBeLessThanOrEqual(view.h + 1);
  // as large as the view allows, centred: the middle is the view's
  expect(Math.min(view.w - 2 * left.w, view.h - left.h)).toBeLessThan(2);
  expect(Math.abs(right.x - (view.x + view.w / 2))).toBeLessThan(1.5);
}

test('in landscape, the first page is alone on the right, then the pages go in pairs with no gap between them', async ({ page }) => {
  await page.setViewportSize(LANDSCAPE);
  const errors = await start(page);
  await readFixed(page, fixedLayoutBook('Paired Pages', 5, { spread: 'auto' }));
  await expectSides(page, ['', 'Page 1']);
  expect(await fixedPlace(page)).toEqual({ p: 1, t: 5 });
  await expectSpread(page);
  await page.keyboard.press('ArrowRight');
  await expectSides(page, ['Page 2', 'Page 3']);
  expect(await fixedPlace(page)).toEqual({ p: 2, last: 3, t: 5 });
  await expectSpread(page);
  await page.keyboard.press('ArrowRight');
  await expectSides(page, ['Page 4', 'Page 5']);
  // and back, a spread at a time, to the first page alone
  await page.keyboard.press('ArrowLeft');
  await expectSides(page, ['Page 2', 'Page 3']);
  await page.keyboard.press('ArrowLeft');
  await expectSides(page, ['', 'Page 1']);
  // the facing page is shown, not selected: what is marked is the page's
  expect(await bookPage(page).evaluate(doc => [...doc.children].map(side => getComputedStyle(side).userSelect)))
    .toContain('none');
  expect(errors).toEqual([]);
});

test('read right to left, the first page is alone on the left, and the pairs go right to left', async ({ page }) => {
  await page.setViewportSize(LANDSCAPE);
  await start(page);
  await readFixed(page, fixedLayoutBook('Manga', 3, { rtl: true }));
  await expectSides(page, ['Page 1', '']);
  await page.keyboard.press('ArrowLeft');
  await expectSides(page, ['Page 3', 'Page 2']);
  await expectSpread(page);
});

test('an itemref\'s page-spread outranks the pairing, a side left blank; a centred page is alone', async ({ page }) => {
  await page.setViewportSize(LANDSCAPE);
  await start(page);
  // page 2 asks for the right, so it does not pair with page 1 (on the
  // right too) nor with page 3; page 3 is centred; page 4 then starts a
  // spread on the left, with page 5 on its right
  await readFixed(page, fixedLayoutBook('Sides Asked', 5, {
    itemrefs: [undefined, 'rendition:page-spread-right', 'rendition:page-spread-center', undefined, 'page-spread-right'],
  }));
  await expectSides(page, ['', 'Page 1']);
  await page.keyboard.press('ArrowRight');
  await expectSides(page, ['', 'Page 2']);
  await page.keyboard.press('ArrowRight');
  await expectSides(page, ['Page 3']);
  await page.keyboard.press('ArrowRight');
  await expectSides(page, ['Page 4', 'Page 5']);
});

test('a book whose spread is none is never shown in pairs', async ({ page }) => {
  await page.setViewportSize(LANDSCAPE);
  await start(page);
  await readFixed(page, fixedLayoutBook('No Spreads', 3, { spread: 'none' }));
  await expectSides(page, ['Page 1']);
  await page.keyboard.press('ArrowRight');
  await expectSides(page, ['Page 2']);
});

test('in portrait, a landscape book\'s pages are shown one at a time', async ({ page }) => {
  await page.setViewportSize(PORTRAIT);
  await start(page);
  await readFixed(page, fixedLayoutBook('Portrait Pages', 3, { spread: 'landscape' }));
  await expectSides(page, ['Page 1']);
  await page.keyboard.press('ArrowRight');
  await expectSides(page, ['Page 2']);
});

test('the Columns setting overrides: One shows single pages, Two pairs them in portrait too', async ({ page }) => {
  await page.setViewportSize(LANDSCAPE);
  await start(page);
  await readFixed(page, fixedLayoutBook('Columns Chosen', 3));
  await expectSides(page, ['', 'Page 1']);
  const columns = name => readingSettings(page).getByRole('group', { name: 'Pages on screen' })
    .getByRole('button', { name, exact: true });
  await openReadingSettings(page, 'Page');
  await columns('One').click();
  await page.keyboard.press('Escape');
  await expectSides(page, ['Page 1']);
  await page.setViewportSize(PORTRAIT);
  await openReadingSettings(page, 'Page');
  await columns('Two').click();
  await page.keyboard.press('Escape');
  await expectSides(page, ['', 'Page 1']);
  await page.keyboard.press('ArrowRight');
  await expectSides(page, ['Page 2', 'Page 3']);
  await expectSpread(page);
});

test('turned from landscape to portrait, a spread becomes its page alone, and back', async ({ page }) => {
  await page.setViewportSize(LANDSCAPE);
  await start(page);
  await readFixed(page, fixedLayoutBook('Turned Device', 3));
  await page.keyboard.press('ArrowRight');
  await expectSides(page, ['Page 2', 'Page 3']);
  await page.setViewportSize(PORTRAIT);
  await expectSides(page, ['Page 2']);
  await page.setViewportSize(LANDSCAPE);
  await expectSides(page, ['Page 2', 'Page 3']);
});

/** Keeps the image shown that is name, to say later whether the page still holds it: a page loaded again is new elements */
const keepImage = (page, name) => bookPage(page).evaluate((doc, name) => {
  window.imageKept = [...doc.querySelectorAll('img')].find(image => image.alt === name);
}, name);
const imageKept = page => page.evaluate(() => window.imageKept.isConnected);

// quire#1534, keyword: spread-in-place: Pages on screen changes no input of the page's own render, so the page put in a spread, or taken
// out of one, is the page as it was; the page beside it is another chapter, loaded when it comes in. The page is the spread's left or its right
for (const [side, name, turns] of [['left', 'Page 2', 1], ['right', 'Page 3', 2]]) {
  test(`a page put in a spread and taken out of it by the choice of columns is not loaded again (the ${side} page)`, async ({ page }) => {
    await page.setViewportSize(PORTRAIT);
    const errors = await start(page);
    await readFixed(page, fixedLayoutBook('Chosen Columns', 5));
    for (let turn = 0; turn < turns; turn++) await page.keyboard.press('ArrowRight');
    await expectSides(page, [name]);
    await keepImage(page, name);
    await openReadingSettings(page, 'Page');
    const choose = button => readingSettings(page).getByRole('group', { name: 'Pages on screen' }).getByRole('button', { name: button, exact: true }).click();
    // twice, so the page beside it comes in again where it was taken out
    for (let time = 0; time < 2; time++) {
      await choose('Two');
      await expectSides(page, ['Page 2', 'Page 3']);
      await expectSpread(page);
      expect(await fixedPlace(page)).toEqual({ p: 2, last: 3, t: 5 });
      expect.soft(await imageKept(page), 'the page put in a spread is the page that was shown').toBe(true);
      await choose('One');
      await expectSides(page, [name]);
      expect(await fixedPlace(page)).toEqual({ p: +name.slice(5), t: 5 });
      expect.soft(await imageKept(page), 'the page taken out of the spread is the page that was shown').toBe(true);
    }
    expect(errors).toEqual([]);
  });
}
