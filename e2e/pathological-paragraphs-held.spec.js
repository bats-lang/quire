// Ten thousand short paragraphs in one chapter (e2e/pathological-books.js), a move made while the
// window's relayout is held (quire#1318). These tests measure no time: the page's clock is paused to
// hold the relayout, so nothing depends on how fast the machine is. They are not @serial and not in
// the perf group (quire#1332): pathological.spec.js times the same chapter.

import { test, expect } from './fixtures.js';
import { start, bookPage, cards, card, epubFile, importFiles, indicator, rawMouse } from './helpers.js';
import { shortParagraphsBook, SHORT_PARAGRAPHS } from './pathological-books.js';
import { arrange, heldTools, openTimed, screens, settled, where } from './pathological-steps.js';

// Playwright's trace and screenshots snapshot the whole DOM at every action, 2 to 3 s on a long chapter (pathological.spec.js
// says why): the trace keeps the actions and no snapshot, and a screenshot is taken for a failure only
test.use({ trace: { mode: 'on', snapshots: false, screenshots: false }, screenshot: 'only-on-failure' });

test.describe('ten thousand short paragraphs in one chapter', () => {
  // quire#1318: the window narrowed, its relayout not yet made (the page's clock is paused to hold it), and a move made: the
  // reader ends on the move's page of the layout the area has now. The page counts differ between the two layouts, so the
  // moves on and back are by the new layout's own page of the reader's place (read from a relayout made with no move), and
  // the chapter's pages are many, so that place has pages on both sides
  test('every move made while a relayout is held is where the reader ends, and stays', async ({ page }) => {
    test.setTimeout(300000);
    const errors = await start(page);
    await openTimed(page, shortParagraphsBook());
    await settled(page);
    await expect(bookPage(page)).toContainText('Short chapter');
    const { moves, hold, release, expectEnd } = await heldTools(page);
    const size = page.viewportSize();
    const fromPageFour = async () => {
      await page.keyboard.press('Home');
      for (let i = 0; i < 3; i++) await page.keyboard.press('ArrowRight');
      await settled(page);
    };
    const narrow = () => page.setViewportSize({ width: size.width - 80, height: size.height });
    await fromPageFour();
    await narrow();
    await settled(page);
    const failed = [];
    const placed = (await where(page)).p;
    expect(placed, 'the place is on a page with pages before and after it').toBeGreaterThan(1);
    await page.setViewportSize(size);
    await settled(page);
    for (const move of moves) {
      await fromPageFour();
      await hold();
      await narrow();
      await move.make();
      await release();
      // every move is judged, so that one that fails does not hide the next
      await expectEnd(move, placed, 'the relayout is held').catch((e) => { failed.push(e.message.split('\n')[0]); });
      await page.setViewportSize(size);
      await settled(page);
    }
    expect(failed).toEqual([]);
    expect(errors).toEqual([]);
  });

  // the same, scrolled: the wheel turns the screen on by a screenful of the layout it scrolled in, and the reader ends
  // a screenful on from the place in the layout the area has now
  test('a wheel turn made while a relayout is held ends a screen on, and stays', async ({ page }) => {
    test.setTimeout(300000);
    const errors = await start(page);
    await openTimed(page, shortParagraphsBook());
    await arrange(page, 'scrolled');
    await settled(page);
    await expect(bookPage(page)).toContainText('Short chapter');
    const { hold, release } = await heldTools(page);
    const size = page.viewportSize();
    const fromScreenFour = async () => {
      await page.keyboard.press('Home');
      for (let i = 0; i < 3; i++) await page.keyboard.press('ArrowRight');
      await settled(page);
    };
    const narrow = () => page.setViewportSize({ width: size.width - 80, height: size.height });
    await fromScreenFour();
    await narrow();
    await settled(page);
    const placed = (await where(page)).fraction;
    // the screens of the layout the narrowed window has: the reader's end is a screen of it
    const count = await screens(page);
    await page.setViewportSize(size);
    await settled(page);
    // a screen's pixels: how far a turn on scrolls
    const top = () => bookPage(page).evaluate(doc => doc.scrollTop);
    await fromScreenFour();
    const before = await top();
    await page.keyboard.press('ArrowRight');
    await settled(page);
    const step = (await top()) - before;
    const box = await bookPage(page).boundingBox();
    const wheel = async () => {
      await rawMouse(page, 'move', box.x + box.width / 2, box.y + box.height / 2);
      await rawMouse(page, 'wheel', 0, step);
    };
    // the wheel in a window narrowed and laid out: where a screen on from the place ends
    await fromScreenFour();
    await narrow();
    await settled(page);
    await wheel();
    await settled(page);
    const expected = (await where(page)).fraction;
    expect(expected, 'the wheel turns a screen on in the laid out window').toBeGreaterThan(placed + 0.5 / count);
    await page.setViewportSize(size);
    await settled(page);
    // the same wheel while the window's relayout is held
    await fromScreenFour();
    await hold();
    await narrow();
    await wheel();
    await release();
    const seen = (await where(page)).fraction;
    expect(Math.abs(seen - expected) * count, `the wheel's screen on, ${seen} against ${expected} (screens of ${count}): the same place`).toBeLessThan(0.5);
    await settled(page);
    expect((await where(page)).fraction, 'stays where it is').toBeCloseTo(seen, 6);
    expect(errors).toEqual([]);
  });
  // quire#1422: a chapter opens at its first page, the rest of the chapter put in the page after it (the reader waits for
  // what it can show, not for the count). The page's own DOM is the witness: no time is read, so no machine's speed is in it.
  // The first paragraph the reader can see is on the page when the observer first finds a paragraph in the book; the
  // chapter is all in the page only later
  test('the first page is shown with the chapter not yet all in the page', async ({ page }) => {
    test.setTimeout(240000);
    const errors = await start(page);
    const book = shortParagraphsBook();
    await importFiles(page, [epubFile(book)], (await cards(page).count()) + 1);
    await page.evaluate(() => {
      const seen = { atFirst: -1, atLast: -1 };
      window.openedParagraphs = seen;
      const count = () => document.querySelectorAll('[role="document"] p').length;
      new MutationObserver(() => {
        const now = count();
        if (now > 0 && seen.atFirst < 0) seen.atFirst = now;
        seen.atLast = now;
      }).observe(document.body, { childList: true, subtree: true });
    });
    await card(page, book.title).click();
    await expect.poll(() => page.evaluate(() => window.openedParagraphs.atFirst), { message: 'the first paragraphs are in the page' }).toBeGreaterThan(0);
    const first = await page.evaluate(() => window.openedParagraphs.atFirst);
    await expect(indicator(page)).toContainText('in chapter', { timeout: 200000 });
    const last = await page.evaluate(() => window.openedParagraphs.atLast);
    expect(last, 'the whole chapter is in the page in the end').toBeGreaterThanOrEqual(SHORT_PARAGRAPHS);
    expect(first, `the page showed ${first} paragraphs when the first ones were put in it, of ${last}`).toBeLessThan(SHORT_PARAGRAPHS / 2);
    expect(errors).toEqual([]);
  });
});
