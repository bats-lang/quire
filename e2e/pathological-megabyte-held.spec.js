// One paragraph of a megabyte without a space (e2e/pathological-books.js): Close made before the
// columns just chosen are laid out (#522), and a move made while a jump is held (quire#1318). These
// tests measure no time, so they are not @serial and not in the perf group (quire#1332):
// pathological.spec.js times the same chapter.

import { test, expect } from './fixtures.js';
import { start, bookPage, indicator, openReadingSettings, readingSettings } from './helpers.js';
import { unbrokenBook, NEEDLE_WORD } from './pathological-books.js';
import {
  closeSearch, goToResult, heldTools, openTimed, searchFor, searchPanel, settled, sizedTo, slow, where,
} from './pathological-steps.js';

// Playwright's trace and screenshots snapshot the whole DOM at every action, 2 to 3 s on a long chapter (pathological.spec.js
// says why): the trace keeps the actions and no snapshot, and a screenshot is taken for a failure only
test.use({ trace: { mode: 'on', snapshots: false, screenshots: false }, screenshot: 'only-on-failure' });

test.describe('one paragraph of a megabyte without a space', () => {
  // #522: Close does not wait for the layout of what was just chosen. The
  // click on Two and the Escape are one script, so no frame (and so no
  // layout of the columns) lies between them: the dialog's hide must
  // already be made when the script ends, and the layout then follows
  test.skip('Close takes effect before the layout of the columns just chosen', async ({ page }) => {
    test.setTimeout(sizedTo(page) < 0.5 ? 420000 : 300000);
    const errors = await start(page);
    await openTimed(page, unbrokenBook());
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

  // quire#1318: a jump (closing a search returns to where the reader was by loading the chapter again, and a megabyte takes
  // seconds to lay out) and a relayout (the window changed, laid out again after a pause) are steps the reader may move
  // during. The page's clock is paused to hold each open: the load's yields and the relayout's pause are timers, so nothing
  // depends on how fast the machine is. Every move made while the step is held (a key, a tap, either way) is the reader's
  // last word: the step lands where the move said, and the page stays
  // scratch branch for the size of the chapter (quire#1333, never merged): the sizes at which the tests fail with the landing of #1318 removed, on the desktop
  for (const bytes of [30 * 1024, 100 * 1024]) for (const held of ['jump', 'search']) test(`${bytes / 1024} KB and a comment of 1024 KB: every move made while a ${held === 'search' ? 'search result\'s jump' : held} is held is where the reader ends, and stays`, async ({ page }) => {
    test.skip(test.info().project.name !== 'desktop', 'the size is measured on the desktop');
    test.setTimeout(sizedTo(page) < 0.5 ? 1500000 : 1200000);
    // quire#1333: the time of each step, in the run's output (the machine's clock: the page's is held)
    let mark = performance.now();
    const steps = [];
    const step = (name) => { const now = performance.now(); steps.push(`${name} ${Math.round(now - mark)}`); mark = now; };
    const logSteps = (what) => { console.log(`quire#1333 ${held} ${test.info().project.name} ${what}: ${steps.join(', ')} ms`); steps.length = 0; };
    const errors = await start(page);
    await openTimed(page, unbrokenBook(bytes, 1024 * 1024));
    await settled(page);
    await slow(bookPage(page)).toContainText('Unbroken chapter');
    const { moves, hold, release, expectEnd } = await heldTools(page);
    step('open');
    // the page a jump with no move made returns to: on and back are by it (the chapter is one paragraph, whose node the position keeps)
    let returned = 0;
    if (held === 'jump') {
      await page.keyboard.press('Home');
      for (let i = 0; i < 3; i++) await page.keyboard.press('ArrowRight');
      await settled(page);
      step('walk');
      await slow(await searchFor(page, NEEDLE_WORD)).toHaveText('1 result');
      step('search');
      await goToResult(page);
      await settled(page);
      step('result');
      await closeSearch(page);
      await settled(page);
      step('close');
      returned = (await where(page)).p;
      logSteps('setup');
    }
    if (held === 'jump') for (const move of moves) {
      // from page 4, so that a move back or on has a page of its own
      await page.keyboard.press('Home');
      for (let i = 0; i < 3; i++) await page.keyboard.press('ArrowRight');
      await settled(page);
      step('walk');
      const from = returned;
      await slow(await searchFor(page, NEEDLE_WORD)).toHaveText('1 result');
      step('search');
      await goToResult(page);
      await settled(page);
      step('result');
      await hold();
      step('hold');
      await closeSearch(page);
      step('close');
      await move.make();
      step('move');
      await release();
      step('release');
      await expectEnd(move, from, 'the jump is held');
      step('check');
      logSteps(move.name);
    }
    // a jump to a result's node (the jump's page is 0 and the node it shows is on another): on and back are by the page of the node
    if (held === 'search') {
      await slow(await searchFor(page, NEEDLE_WORD)).toHaveText('1 result');
      step('search');
      await goToResult(page);
      await settled(page);
      step('result');
      const hit = (await where(page)).p;
      await closeSearch(page);
      await settled(page);
      step('close');
      logSteps('setup');
      const result = () => searchPanel(page).getByRole('region', { name: 'Results' }).getByRole('button').first();
      for (const move of moves.slice(2)) {
        await slow(await searchFor(page, NEEDLE_WORD)).toHaveText('1 result');
        step('search');
        await hold();
        step('hold');
        await result().click();
        step('click');
        await move.make();
        step('move');
        await release();
        step('release');
        await expectEnd(move, hit, 'the search result\'s jump is held');
        step('check');
        await closeSearch(page);
        await settled(page);
        step('close');
        logSteps(move.name);
      }
    }
    expect(errors).toEqual([]);
  });
});
