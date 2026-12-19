// One paragraph without a space (e2e/pathological-books.js): Close made before the columns just chosen are laid out, in a
// megabyte (#522), and a move made while a jump is held, in a short chapter (quire#1318, #1333). These tests measure no
// time, so they are not @serial and not in the perf group (quire#1332): pathological.spec.js times the megabyte.

import { test, expect } from './fixtures.js';
import { start, bookPage, indicator, openReadingSettings, readingSettings } from './helpers.js';
import { unbrokenBook, NEEDLE_WORD } from './pathological-books.js';
import {
  arrange, closeSearch, countedAfterFirstPage, goToResult, heldTools, openTimed, searchFor, searchPanel, settled, sizedTo, where,
} from './pathological-steps.js';
import { countsAtFirstPage } from './layout-budget.js';

// Playwright's trace and screenshots snapshot the whole DOM at every action, 2 to 3 s on a long chapter (pathological.spec.js
// says why): the trace keeps the actions and no snapshot, and a screenshot is taken for a failure only
test.use({ trace: { mode: 'on', snapshots: false, screenshots: false }, screenshot: 'only-on-failure' });

test.describe('one paragraph of a megabyte without a space', () => {
  // #522: Close does not wait for the layout of what was just chosen. The
  // click on Two and the Escape are one script, so no frame (and so no
  // layout of the columns) lies between them: the dialog's hide must
  // already be made when the script ends, and the layout then follows
  test('Close takes effect before the layout of the columns just chosen', async ({ page }) => {
    test.setTimeout(sizedTo(page) < 0.5 ? 420000 : 300000);
    const slow = expect.configure({ timeout: 240000 });
    const errors = await start(page);
    await openTimed(page, unbrokenBook(), slow);
    await settled(page);
    await openReadingSettings(page, 'Page');
    const hide = await page.evaluate(() => {
      const two = [...document.querySelectorAll('#typography-panel [aria-label="Pages on screen"] button')].find(button => button.textContent === 'Two');
      two.click();
      document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }));
      return document.getElementById('typography-panel').getAttribute('data-hide');
    });
    expect(hide, 'the dialog is hidden when the script that chose the columns and pressed Escape ends').toBe('1');
    await slow(readingSettings(page)).toBeHidden();
    await slow.poll(() => indicator(page).textContent()).toMatch(/pages 1–2 of/);
    expect(errors).toEqual([]);
  });
});

// quire#1318: a jump (closing a search returns to where the reader was by loading the chapter again) is a step the reader
// may move during. The step is held by the test: the browser's decompression of the chapter, which the app asks for at
// every size of chapter, waits for the release (heldTools), so nothing depends on how fast the machine is, and the
// chapter is as long as the moves need pages (HELD_PAGES_LEAST), not a megabyte: a landing is a layout of the chapter, a
// megabyte's is seconds (quire#1333; pathological.spec.js times the megabyte). Every move made while the step is held (a
// key, a tap, either way) is the reader's last word: the step lands where the move said, and the page stays
const HELD_BYTES = 30 * 1024;
const HELD_PAGES_LEAST = 6;

test.describe(`one paragraph of ${HELD_BYTES / 1024} KB without a space`, () => {
  for (const held of ['jump', 'search']) test(`every move made while a ${held === 'search' ? 'search result\'s jump' : held} is held is where the reader ends, and stays`, async ({ page }) => {
    test.setTimeout(240000);
    const slow = expect.configure({ timeout: 240000 });
    const errors = await start(page);
    await openTimed(page, unbrokenBook(HELD_BYTES), slow);
    await settled(page);
    await slow(bookPage(page)).toContainText('Unbroken chapter');
    // from page 4, a move on has a page of its own and so has the move back
    expect((await where(page)).t, 'the chapter has the pages the moves need').toBeGreaterThanOrEqual(HELD_PAGES_LEAST);
    const { moves, holdLoad, releaseLoad, expectEnd } = await heldTools(page);
    // the page a jump with no move made returns to: on and back are by it (the chapter is one paragraph, whose node the position keeps)
    let returned = 0;
    if (held === 'jump') {
      await page.keyboard.press('Home');
      for (let i = 0; i < 3; i++) await page.keyboard.press('ArrowRight');
      await settled(page);
      await slow(await searchFor(page, NEEDLE_WORD)).toHaveText('1 result');
      await goToResult(page, slow);
      await settled(page);
      await closeSearch(page);
      await settled(page);
      returned = (await where(page)).p;
    }
    if (held === 'jump') for (const move of moves) {
      // from page 4, so that a move back or on has a page of its own
      await page.keyboard.press('Home');
      for (let i = 0; i < 3; i++) await page.keyboard.press('ArrowRight');
      await settled(page);
      const from = returned;
      await slow(await searchFor(page, NEEDLE_WORD)).toHaveText('1 result');
      await goToResult(page, slow);
      await settled(page);
      await holdLoad();
      await closeSearch(page);
      await move.make();
      await releaseLoad();
      await expectEnd(move, from, 'the jump is held');
    }
    // a jump to a result's node (the jump's page is 0 and the node it shows is on another): on and back are by the page of the node
    if (held === 'search') {
      await slow(await searchFor(page, NEEDLE_WORD)).toHaveText('1 result');
      await goToResult(page, slow);
      await settled(page);
      const hit = (await where(page)).p;
      await closeSearch(page);
      await settled(page);
      const result = () => searchPanel(page).getByRole('region', { name: 'Results' }).getByRole('button').first();
      for (const move of moves.slice(2)) {
        await slow(await searchFor(page, NEEDLE_WORD)).toHaveText('1 result');
        await holdLoad();
        await result().click();
        await move.make();
        await releaseLoad();
        await expectEnd(move, hit, 'the search result\'s jump is held');
        await closeSearch(page);
        await settled(page);
      }
    }
    expect(errors).toEqual([]);
  });
});

// quire#1508 owes these steps their order: the opening of one long paragraph, and choosing an arrangement in it, count the
// whole chapter before the first page. Each is a known failure (test.fail), so it fails once the ticket moves the count after
// the page (quire#1494, keyword: open work)
test.describe('one paragraph of a megabyte without a space, the order quire#1508 owes', () => {
  test('opening it counts the chapter only after its first page (quire#1508)', async ({ page }) => {
    test.fail(true, 'quire#1508: opening one long paragraph counts the whole chapter before its first page');
    test.setTimeout(sizedTo(page) < 0.5 ? 420000 : 300000);
    const slow = expect.configure({ timeout: 240000 });
    await start(page);
    await openTimed(page, unbrokenBook(), slow);
    await countedAfterFirstPage(page, 'opening');
  });

  for (const mode of ['pages', 'scrolled', 'columns']) {
    test(`choosing ${mode} counts the chapter only after its first page (quire#1508)`, async ({ page }) => {
      test.fail(true, 'quire#1508: choosing an arrangement counts the whole chapter before its first page');
      test.setTimeout(sizedTo(page) < 0.5 ? 420000 : 300000);
      const slow = expect.configure({ timeout: 240000 });
      await start(page);
      await openTimed(page, unbrokenBook(), slow);
      await countsAtFirstPage(page);
      await settled(page);
      await arrange(page, mode, slow);
      await countedAfterFirstPage(page, `choosing ${mode}`);
    });
  }
});
