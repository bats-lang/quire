// Short paragraphs in one chapter, more than its first slice (heldParagraphsBook, keyword: held size), not @serial and not in the perf group: pathological.spec.js times the same chapter (quire#1332)

import { test, expect } from './fixtures.js';
import { solidPng } from './create-epub.js';
import { mediaBooks } from './media-books.js';
import { start, bookPage, cards, card, control, dialog, epubFile, importFiles, indicator, openBook, rawMouse, readBook, showChrome, pauseClock, openReadingSettings, readingSettings, toLibrary, framesPassed } from './helpers.js';
import { held } from './budget-wait.js';
import { holdSlices, holdStored, holdTexts, markedSheet, timersDrained } from './quiet.js';
import { whileHeld } from './event-order.js';
import { book, manyParagraphsChapter, plainChapter, heldParagraphsBook, heldParagraphsChapter, HELD_PARAGRAPHS, HELD_PLACE } from './pathological-books.js';
import { arrange, closeSearch, expectTurns, goToResult, heldTools, motion, ms, openHeld, openTimed, screens, searchFor, settled, turnTimes, where } from './pathological-steps.js';

// Playwright's trace and screenshots snapshot the whole DOM at every action, 2 to 3 s on a long chapter (pathological.spec.js
// says why): the trace keeps the actions and no snapshot, and a screenshot is taken for a failure only
test.use({ trace: { mode: 'on', snapshots: false, screenshots: false }, screenshot: 'only-on-failure' });

// a short first chapter and then the chapter of the held tests' size: a jump from the first to a place in the second loads it
const secondChapterBook = () => book('Short Second', [{ body: '<h1>First</h1><p>A first chapter.</p>' }, heldParagraphsChapter()]);
// the other way round: a chapter of the held tests' size, with one after it to turn into and back from
const heldThenSecondBook = () => book('Short First', [heldParagraphsChapter(), { body: '<h1>Second</h1><p>A second chapter.</p>' }]);

test.describe('short paragraphs in one chapter, more than its first slice', () => {
  // quire#1318: the window narrowed, its relayout not yet made (the page's clock is paused to hold it), and a move made: the
  // reader ends on the move's page of the layout the area has now. The page counts differ between the two layouts, so the
  // moves on and back are by the new layout's own page of the reader's place (read from a relayout made with no move), and
  // the chapter's pages are many, so that place has pages on both sides
  test('every move made while a relayout is held is where the reader ends, and stays', async ({ page }) => {
    test.setTimeout(300000);
    const slow = expect.configure({ timeout: 240000 });
    const errors = await start(page);
    await openTimed(page, heldParagraphsBook(), slow);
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

  // the same, scrolled (quire#1582): the window narrows under a wheel that is still turning. The wheel's first event turns the
  // screen on and the app then takes no other for 250 ms (_wheel_busy), so the next one, made while the relayout waits, is the
  // browser's scroll alone. #1318's fix does the waiting relayout by the paragraph that scroll brought to the top; before it
  // the relayout knew the number of the nearest screen alone, and showed that screen's start. (A first event made while the
  // relayout waits does not tell the two apart: the turn itself measures the narrowed page, so its place is recorded.)
  // The wheel's scrolls end PIXELS_PART of a screen past a screen's start, paragraphs away from any, and the reader is judged by
  // where the paragraph at the top is, to within a paragraph (the app shows it from its start). The clock is held from before
  // the first event, and each step waits for the event that tells the app of the one before, so the last scroll's rest
  // (150 ms) comes with the relayout (200 ms) waiting
  test('a wheel turn made while a relayout is held ends a screen on, and stays', async ({ page }) => {
    test.setTimeout(300000);
    const PIXELS_PART = 0.4;
    const slow = expect.configure({ timeout: 240000 });
    const errors = await start(page);
    await openTimed(page, heldParagraphsBook(), slow);
    await arrange(page, 'scrolled', slow);
    await settled(page);
    await expect(bookPage(page)).toContainText('Short chapter');
    const { hold, release } = await heldTools(page);
    const size = page.viewportSize();
    const top = () => bookPage(page).evaluate(doc => doc.scrollTop);
    // how far below the page's top a paragraph starts, and the first that starts on the page
    const startOf = (index) => bookPage(page).evaluate((doc, index) => doc.querySelectorAll('p')[index].getBoundingClientRect().top - doc.getBoundingClientRect().top, index);
    const firstShown = () => bookPage(page).evaluate(doc => [...doc.querySelectorAll('p')].findIndex(paragraph => paragraph.getBoundingClientRect().top >= doc.getBoundingClientRect().top));
    const awayFrom = async (index, was) => Math.abs((await startOf(index)) - was);
    // what the app has been told, by the events it listens to
    await page.evaluate(() => {
      window.toldEvents = { resized: false, scrolledTo: -1 };
      window.addEventListener('resize', () => { window.toldEvents.resized = true; });
      window.addEventListener('scroll', (event) => { if (event.target.id === 'page') window.toldEvents.scrolledTo = event.target.scrollTop; }, true);
    });
    const toldOfScroll = (end, what) => expect.poll(async () => Math.abs((await page.evaluate(() => window.toldEvents.scrolledTo)) - end), { message: `the app is told of the scroll: ${what}` }).toBeLessThan(1);
    // a screen's pixels: how far a turn on scrolls
    await page.keyboard.press('Home');
    await settled(page);
    await page.keyboard.press('ArrowRight');
    await settled(page);
    const step = await top();
    const pixels = Math.round(PIXELS_PART * step / 2);
    const paragraph = (await startOf(1)) - (await startOf(0));
    expect(2 * pixels, 'the wheel ends paragraphs past a screen\'s start').toBeGreaterThan(3 * paragraph);
    // the middle of the chapter, at a screen's start
    const screen = Math.floor((await screens(page)) / 2);
    await bookPage(page).evaluate((doc, at) => { doc.scrollTop = at; }, screen * step);
    await toldOfScroll(screen * step, 'the middle of the chapter');
    await settled(page);
    const box = await bookPage(page).boundingBox();
    await rawMouse(page, 'move', box.x + box.width / 2, box.y + box.height / 2);
    await hold();
    await rawMouse(page, 'wheel', 0, pixels);
    await toldOfScroll((screen + 1) * step + pixels, 'a screen on, and the pixels of the wheel');
    const turnedTo = await firstShown();
    const turnedAt = await startOf(turnedTo);
    await page.setViewportSize({ width: size.width - 80, height: size.height });
    await expect.poll(() => page.evaluate(() => window.toldEvents.resized), { message: 'the app is told the window narrowed' }).toBe(true);
    // the browser keeps the paragraph at the top where it is as the page narrows (its scroll anchoring)
    await expect.poll(() => awayFrom(turnedTo, turnedAt), { message: 'the narrowed page is at the same paragraph' }).toBeLessThan(1);
    const narrowed = await top();
    await rawMouse(page, 'wheel', 0, pixels);
    await toldOfScroll(narrowed + pixels, 'the pixels of the wheel alone');
    const endedOn = await firstShown();
    const endedAt = await startOf(endedOn);
    await release();
    expect(await awayFrom(endedOn, endedAt), 'how far from where the wheel ended the paragraph at the top is').toBeLessThan(paragraph);
    const shownAt = await startOf(endedOn);
    await settled(page);
    expect(await awayFrom(endedOn, shownAt), 'stays where it is').toBeLessThan(1);
    expect(errors).toEqual([]);
  });

  // quire#1422: a chapter opens at its first page, the rest of the chapter put in the page after it (the reader waits for
  // what it can show, not for the count). The page's own DOM is the witness: no time is read, so no machine's speed is in it.
  // The first paragraph the reader can see is on the page when the observer first finds a paragraph in the book; the
  // chapter is all in the page only later
  test('the first page is shown with the chapter not yet all in the page', async ({ page }) => {
    test.setTimeout(240000);
    const slow = expect.configure({ timeout: 240000 });
    const errors = await start(page);
    const book = heldParagraphsBook();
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
    await expect(indicator(page)).toHaveText(/ of \d+ in chapter/, { timeout: 200000 });
    const last = await page.evaluate(() => window.openedParagraphs.atLast);
    expect(last, 'the whole chapter is in the page in the end').toBeGreaterThanOrEqual(HELD_PARAGRAPHS);
    expect(first, `the page showed ${first} paragraphs when the first ones were put in it, of ${last}`).toBeLessThan(HELD_PARAGRAPHS / 2);
    expect(errors).toEqual([]);
  });

  // quire#1422: while the chapter is still being put in the page the reader answers a key, and never says a count of pages it
  // has not got: the indicator states a total only once every paragraph is in the page (checked at each change of the indicator,
  // by the page's own DOM, no clock)
  test('the reader answers a key before the chapter is all in the page, and states no total before it is', async ({ page }) => {
    test.setTimeout(240000);
    const slow = expect.configure({ timeout: 240000 });
    const errors = await start(page);
    const book = heldParagraphsBook();
    await importFiles(page, [epubFile(book)], (await cards(page).count()) + 1);
    await page.evaluate((all) => {
      const seen = { early: [], keyAt: -1 };
      window.openedTotals = seen;
      const count = () => document.querySelectorAll('[role="document"] p').length;
      const pages = () => document.getElementById('indicator-pages');
      new MutationObserver(() => {
        const text = pages() ? pages().textContent : '';
        if (/ of \d+ in chapter/.test(text) && count() < all) seen.early.push(`${text} with ${count()} paragraphs`);
      }).observe(document.body, { childList: true, subtree: true, characterData: true });
    }, HELD_PARAGRAPHS);
    await card(page, book.title).click();
    await expect.poll(() => page.evaluate(() => document.querySelectorAll('[role="document"] p').length), { message: 'the first paragraphs are in the page' }).toBeGreaterThan(0);
    await page.keyboard.press('ArrowRight');
    await expect(indicator(page)).toHaveText(/ pages? (2|3–4) of \d+ in chapter$/, { timeout: 200000 });
    expect(await page.evaluate(() => window.openedTotals.early), 'a total was stated before the chapter was all in the page').toEqual([]);
    expect(errors).toEqual([]);
  });

  // quire#1422: the rest of the chapter's build is held open until the test runs the page's clock (openHeld, keyword: open held)
  test('while the rest of the chapter is held open: the first page and its text are shown, a key is answered, the count is pending', async ({ page }) => {
    test.setTimeout(240000);
    const slow = expect.configure({ timeout: 240000 });
    const errors = await start(page);
    await openHeld(page, heldParagraphsBook(), slow, { firstText: 'Short 0', paragraphs: HELD_PARAGRAPHS });
    expect(errors).toEqual([]);
  });

  // quire#1604: a turn past the pages in the page so far puts in the slices up to the page turned to, not the whole chapter (keyword: render-slice)
  test('while the rest of the chapter is held open: every turn on is answered, and the chapter is not finished for it', async ({ page }) => {
    test.setTimeout(240000);
    const slow = expect.configure({ timeout: 200000 });
    const errors = await start(page);
    await openHeld(page, heldParagraphsBook(), slow, {
      firstText: 'Short 0', paragraphs: HELD_PARAGRAPHS, during: async ({ place, inPage }) => {
        for (let turn = 1; turn <= 5; turn++) {
          const before = await place();
          await page.keyboard.press('ArrowRight');
          await expect.poll(place, { message: `turn ${turn} is answered while the chapter is held open` }).toBeGreaterThan(before);
          expect(await inPage(), `turn ${turn} did not put the rest of the chapter in the page`).toBeLessThan(HELD_PARAGRAPHS / 2);
        }
      },
    });
    expect(errors).toEqual([]);
  });

  // quire#1604: End while the chapter is being made does not make the rest in its own task, and ends on the last page once the rest is in
  test('End while the rest of the chapter is held open does not finish it, and lands on the last page when it is whole', async ({ page }) => {
    test.setTimeout(240000);
    const slow = expect.configure({ timeout: 200000 });
    const errors = await start(page);
    await openHeld(page, heldParagraphsBook(), slow, {
      firstText: 'Short 0', paragraphs: HELD_PARAGRAPHS, during: async ({ place, inPage }) => {
        const before = await place();
        await page.keyboard.press('End');
        expect(await place(), 'End shows the last page so far').toBeGreaterThanOrEqual(before);
        expect(await inPage(), 'End did not put the rest of the chapter in the page').toBeLessThan(HELD_PARAGRAPHS / 2);
      },
    });
    await expect.poll(async () => (await where(page)).end, { message: 'the reader is at the end the End was for' }).toBe(true);
    expect(errors).toEqual([]);
  });

  // quire#1604: the same, scrolled: the browser stops the last screen so far short of its step, and the rest of that scroll (150 ms on, run here with
  // one slice, before the chapter is whole) is no move of the reader's that would cancel the End
  test('scrolled, End while the rest of the chapter is held open lands on the chapter\'s end when it is whole', async ({ page }) => {
    test.setTimeout(240000);
    const slow = expect.configure({ timeout: 200000 });
    const errors = await start(page);
    await openTimed(page, secondChapterBook(), slow);
    await arrange(page, 'scrolled', slow);
    await settled(page);
    await page.clock.install();
    await pauseClock(page);
    const inPage = () => bookPage(page).locator('p').count();
    const build = held();
    await whileHeld('End answered while the rest of the scrolled chapter was held', async () => {
      await page.keyboard.press('ArrowRight');
      await slow(bookPage(page)).toContainText('Short 0');
      await page.evaluate(() => {
        window.scrolledTo = 0;
        window.addEventListener('scroll', (event) => { if (event.target.id === 'page') window.scrolledTo = event.target.scrollTop; }, true);
      });
      await page.keyboard.press('End');
      await expect.poll(() => page.evaluate(() => window.scrolledTo), { message: 'the app is told of the End\'s scroll' }).toBeGreaterThan(0);
      expect(await inPage(), 'End did not put the rest of the chapter in the page').toBeLessThan(HELD_PARAGRAPHS / 2);
      // each timer due runs once: the scroll's rest, and one slice, whose next is left
      await page.clock.fastForward(200);
      expect(await inPage(), 'the chapter is still held after the scroll\'s rest').toBeLessThan(HELD_PARAGRAPHS);
    }, { promise: build.promise, release: async () => { await page.clock.resume(); build.release(); } });
    await slow(indicator(page)).toHaveText(/ 100% of chapter$/);
    expect(await inPage(), 'the whole chapter is in the page').toBeGreaterThanOrEqual(HELD_PARAGRAPHS);
    expect(errors).toEqual([]);
  });

  // quire#1604: the turn does the relayout that waits first (keyword: reader-moved), which lays out what is in the page so far, not all the chapter
  test('a turn after the window narrowed, while the rest of the chapter is held open, does not finish the chapter', async ({ page }) => {
    test.setTimeout(240000);
    const slow = expect.configure({ timeout: 200000 });
    const errors = await start(page);
    const size = page.viewportSize();
    await openHeld(page, heldParagraphsBook(), slow, {
      firstText: 'Short 0', paragraphs: HELD_PARAGRAPHS, during: async ({ place, inPage }) => {
        const before = await place();
        await page.setViewportSize({ width: size.width - 80, height: size.height });
        await page.keyboard.press('ArrowRight');
        await expect.poll(place, { message: 'the turn is answered while the chapter is held open' }).toBeGreaterThan(before);
        expect(await inPage(), 'the relayout did not put the rest of the chapter in the page').toBeLessThan(HELD_PARAGRAPHS / 2);
      },
    });
    expect(errors).toEqual([]);
  });

  // quire#1604: a move made after the End, before the chapter is whole, is where the reader is: the End no longer holds
  test('a turn back after an End, both made while the rest of the chapter is held open, is where the reader stays when it is whole', async ({ page }) => {
    test.setTimeout(240000);
    const slow = expect.configure({ timeout: 200000 });
    const errors = await start(page);
    let turned = 0;
    await openHeld(page, heldParagraphsBook(), slow, {
      firstText: 'Short 0', paragraphs: HELD_PARAGRAPHS, during: async ({ place, inPage }) => {
        await page.keyboard.press('End');
        const last = await place();
        await page.keyboard.press('ArrowLeft');
        await expect.poll(place, { message: 'the turn back is answered while the chapter is held open' }).toBeLessThan(last);
        turned = await place();
        expect(await inPage(), 'neither put the rest of the chapter in the page').toBeLessThan(HELD_PARAGRAPHS / 2);
      },
    });
    await settled(page);
    await expect(indicator(page)).toHaveText(new RegExp(` ${turned}(–\\d+)? of \\d+ in chapter$`));
    expect((await where(page)).end, 'the End does not hold after the turn').toBe(false);
    expect(errors).toEqual([]);
  });

  // quire#1604: the last page so far is neither the chapter's end nor the book's. The slices after the first are held by their timers alone
  // (holdSlices), so that the book can be left and opened again while its chapter is still being made
  const paragraphsInPage = page => bookPage(page).locator('p').count();
  // the first paragraph that starts on the page shown
  const paragraphShown = page => bookPage(page).evaluate((doc) => {
    const { left, right, top, bottom } = doc.getBoundingClientRect();
    return [...doc.querySelectorAll('p')].findIndex((paragraph) => {
      const [first] = paragraph.getClientRects();
      return first !== undefined && first.left >= left - 2 && first.right <= right + 2 && first.top >= top - 1 && first.top < bottom;
    });
  });
  // opens the book with its chapter whole in the arrangement asked for, leaves it, and opens it again with the slices held
  const reopenHeld = async (page, opts, mode, slow) => {
    await openTimed(page, opts, slow);
    await arrange(page, mode, slow);
    await settled(page);
    await toLibrary(page);
    await holdSlices(page);
    await openBook(page, opts.title);
    // the page keeps the whole chapter it had until the opening shows its own first slice: the count goes then
    await expect(indicator(page)).toHaveText(/ pages? [\d–]+ in chapter$| opening chapter$/);
    await expect(bookPage(page)).toContainText('Short 0');
    expect(await paragraphsInPage(page), 'the rest of the chapter is held').toBeLessThan(HELD_PARAGRAPHS / 2);
  };
  const endSoFar = async (page) => {
    await page.keyboard.press('End');
    await expect.poll(() => paragraphShown(page), { message: 'End shows the last page so far' }).toBeGreaterThan(0);
    expect(await paragraphsInPage(page), 'End did not put the rest of the chapter in the page').toBeLessThan(HELD_PARAGRAPHS / 2);
  };
  // the last page so far, reached a page at a time from the first: each turn is to a page of the slices there are, so none asks for more of the
  // chapter, as an End or a turn past the last page so far may; the pages are counted as the reader counts them (_count_across, src/reader.bats)
  const turnToLastSoFar = async (page) => {
    const screens = await bookPage(page).evaluate(doc => Math.floor((doc.scrollWidth + doc.clientWidth - 8) / doc.clientWidth));
    expect(screens, 'the part of the chapter in the page is more than a page').toBeGreaterThan(1);
    for (let turned = 1; turned < screens; turned++) {
      const before = await indicator(page).textContent();
      await page.keyboard.press('ArrowRight');
      await expect(indicator(page)).not.toHaveText(before);
    }
    await expect(page.locator('#page-turn'), 'the last turn has ended').toHaveClass(/idle/);
    await expect.poll(() => bookPage(page).evaluate(doc => Math.round(doc.scrollLeft / doc.clientWidth)), { message: 'the last page so far is shown' }).toBe(screens - 1);
    expect(await paragraphShown(page), 'a paragraph starts on the last page so far').toBeGreaterThan(0);
    expect(await paragraphsInPage(page), 'the turns did not put the rest of the chapter in the page').toBeLessThan(HELD_PARAGRAPHS / 2);
  };
  const letSlicesGo = async (page, slow) => {
    await page.evaluate(() => window.letSlicesGo());
    await slow(indicator(page)).toHaveText(/ of \d+ in chapter$|% of chapter$/);
    expect(await paragraphsInPage(page), 'the whole chapter is in the page').toBeGreaterThanOrEqual(HELD_PARAGRAPHS);
    await settled(page);
  };

  for (const mode of ['pages', 'scrolled']) {
    test(`${mode}: a book left on the last page so far, by an End, is not Finished, and opens at that place, not at the chapter's end`, async ({ page }) => {
      test.setTimeout(300000);
      const slow = expect.configure({ timeout: 200000 });
      const errors = await start(page);
      const opts = heldParagraphsBook();
      await reopenHeld(page, opts, mode, slow);
      await endSoFar(page);
      const left = await paragraphShown(page);
      await toLibrary(page);
      await expect(card(page, opts.title)).toContainText('%');
      await expect(card(page, opts.title), 'left while the chapter was held').not.toContainText('Finished');
      // opened again with the rest still held: the place left
      await openBook(page, opts.title);
      await expect.poll(() => paragraphShown(page), { message: 'the place left, while the chapter is held' }).toBe(left);
      expect(await paragraphsInPage(page), 'the rest of the chapter is still held').toBeLessThan(HELD_PARAGRAPHS / 2);
      await letSlicesGo(page, slow);
      await expect.poll(() => paragraphShown(page), { message: 'the place left, once the chapter is whole' }).toBe(left);
      expect((await where(page)).end, 'the place is not the chapter\'s end').toBe(false);
      await toLibrary(page);
      await expect(card(page, opts.title)).toContainText('%');
      await expect(card(page, opts.title), 'left once the chapter was whole').not.toContainText('Finished');
      // the control: the end of the whole chapter is the book's
      await openBook(page, opts.title);
      await slow(indicator(page)).toHaveText(/ of \d+ in chapter$|% of chapter$/);
      await page.keyboard.press('End');
      // the End can come before the opening shows its chapter, which says no count until it is whole (where reads one that is there)
      await slow(indicator(page)).toHaveText(/ (\d+) of \1 in chapter$| 100% of chapter$/);
      await toLibrary(page);
      await expect(card(page, opts.title)).toContainText('Finished');
      expect(errors).toEqual([]);
    });
  }

  // quire#1604: a book closed while its chapter was being made keeps the part there is in the page until it is opened again; the app put in the
  // background before that opening shows its place stores where the reader is, and the last page of the part is no end
  test('a book opened again on the last page of a part of its chapter, the app put in the background meanwhile, is not Finished', async ({ page }) => {
    test.setTimeout(300000);
    const slow = expect.configure({ timeout: 200000 });
    const errors = await start(page);
    const opts = heldParagraphsBook();
    await reopenHeld(page, opts, 'pages', slow);
    const screens = await bookPage(page).evaluate(doc => Math.ceil(doc.scrollWidth / doc.clientWidth - 0.01));
    for (let turned = 1; turned < screens; turned++) {
      const before = await indicator(page).textContent();
      await page.keyboard.press('ArrowRight');
      await expect(indicator(page)).not.toHaveText(before);
    }
    expect(await paragraphsInPage(page), 'the turns did not put the rest of the chapter in the page').toBeLessThan(HELD_PARAGRAPHS / 2);
    await toLibrary(page);
    const read = await holdStored(page, 'annotations');
    await card(page, opts.title).click();
    await read.held();
    await page.evaluate(() => { document.dispatchEvent(new Event('visibilitychange')); });
    await toLibrary(page);
    await expect(card(page, opts.title)).toContainText('%');
    await expect(card(page, opts.title), 'before the opening and the slices are let go').not.toContainText('Finished');
    await page.evaluate(() => window.letSlicesGo());
    await read.letGo();
    await expect(card(page, opts.title), 'after').not.toContainText('Finished');
    expect(errors).toEqual([]);
  });

  // quire#1604: the same part, and a turn made from its last page before the opening shows its place: the turn is kept (keyword: load-superseded),
  // the part's last page is not the chapter's, and the chapter is made whole all the same
  for (const [way, key] of [['on', 'ArrowRight'], ['back', 'ArrowLeft']]) {
    test(`a turn ${way} from the last page of a part of the chapter, made while its book is being opened again, stays in the chapter, which is then made whole (#1604)`, async ({ page }) => {
      test.setTimeout(300000);
      const slow = expect.configure({ timeout: 200000 });
      const errors = await start(page);
      const opts = heldThenSecondBook();
      await reopenHeld(page, opts, 'pages', slow);
      await turnToLastSoFar(page);
      const left = await paragraphShown(page);
      await toLibrary(page);
      const read = await holdStored(page, 'annotations');
      await card(page, opts.title).click();
      await read.held();
      expect(await paragraphsInPage(page), 'the part alone is in the page').toBeLessThan(HELD_PARAGRAPHS / 2);
      await page.keyboard.press(key);
      await read.letGo();
      await page.evaluate(() => window.letSlicesGo());
      await settled(page);
      await expect.poll(() => paragraphsInPage(page), { message: 'the whole chapter is in the page' }).toBeGreaterThanOrEqual(HELD_PARAGRAPHS);
      await expect(indicator(page)).toHaveText(/ of \d+ in chapter$/);
      const shown = expect.poll(() => paragraphShown(page), { message: `the page ${way} from the one left` });
      if (way === 'on') await shown.toBeGreaterThan(left);
      else await shown.toBeLessThan(left);
      expect((await where(page)).end, 'the place is not the chapter\'s end').toBe(false);
      await toLibrary(page);
      await expect(card(page, opts.title)).toContainText('%');
      await expect(card(page, opts.title)).not.toContainText('Finished');
      expect(errors).toEqual([]);
    });
  }

  test('scrolled, the next chapter is offered at the end of the whole chapter, not at the last screen so far', async ({ page }) => {
    test.setTimeout(300000);
    const slow = expect.configure({ timeout: 200000 });
    const errors = await start(page);
    await reopenHeld(page, heldThenSecondBook(), 'scrolled', slow);
    const offer = page.getByRole('button', { name: 'Next chapter →', exact: true });
    await endSoFar(page);
    await expect(offer, 'the last screen so far is not the chapter\'s end').toBeHidden();
    await letSlicesGo(page, slow);
    await expect(indicator(page)).toHaveText(/ 100% of chapter$/);
    await expect(offer).toBeVisible();
    expect(errors).toEqual([]);
  });

  // quire#1604: a size chosen while the End waits makes the chapter again from its first slice; that is no move of the reader's
  test('End, then another text size, both while the rest of the chapter is held, land on the last page when it is whole', async ({ page }) => {
    test.setTimeout(300000);
    const slow = expect.configure({ timeout: 200000 });
    const errors = await start(page);
    await reopenHeld(page, heldParagraphsBook(), 'pages', slow);
    await endSoFar(page);
    await bookPage(page).evaluate((doc) => { window.paragraphBefore = doc.querySelector('p'); });
    await openReadingSettings(page, 'Look');
    await readingSettings(page).getByRole('slider', { name: 'Size' }).fill('28');
    await slow.poll(() => page.evaluate(() => window.paragraphBefore.isConnected), { message: 'the chapter is made again' }).toBe(false);
    await page.keyboard.press('Escape');
    expect(await paragraphsInPage(page), 'the rest of the chapter is held').toBeLessThan(HELD_PARAGRAPHS / 2);
    await letSlicesGo(page, slow);
    await expect.poll(async () => (await where(page)).end, { message: 'the reader is at the end the End was for' }).toBe(true);
    expect(errors).toEqual([]);
  });

  // quire#1604: a choice of columns lays the part of the chapter in the page out anew as it is, not made again: that is no move of the reader's either
  test('End, then two columns, both while the rest of the chapter is held, land on the last page when it is whole (#1604)', async ({ page }) => {
    test.setTimeout(300000);
    const slow = expect.configure({ timeout: 200000 });
    const errors = await start(page);
    await reopenHeld(page, heldParagraphsBook(), 'pages', slow);
    await endSoFar(page);
    await openReadingSettings(page, 'Page');
    const two = readingSettings(page).getByRole('group', { name: 'Pages on screen' }).getByRole('button', { name: 'Two', exact: true });
    await two.click();
    await slow(two).toHaveAttribute('aria-pressed', 'true');
    await page.keyboard.press('Escape');
    // the place alone, of a spread: the last screen so far is not said to be the chapter's end
    await slow(indicator(page)).toHaveText(/ pages \d+ in chapter$/);
    expect(await paragraphsInPage(page), 'the rest of the chapter is held').toBeLessThan(HELD_PARAGRAPHS / 2);
    await letSlicesGo(page, slow);
    await expect(indicator(page), 'the chapter is in two columns').toHaveText(/ pages \d+–\d+ of \d+ in chapter$/);
    await expect.poll(async () => (await where(page)).end, { message: 'the reader is at the end the End was for' }).toBe(true);
    expect(errors).toEqual([]);
  });

  // quire#1604: a turn back into the chapter before is for its last page: the last so far now, and the chapter's once it is whole, as an End
  test('a turn back into the chapter before does not finish it while the rest of it is held, and lands on its last page when it is whole (#1604)', async ({ page }) => {
    test.setTimeout(300000);
    const slow = expect.configure({ timeout: 200000 });
    const errors = await start(page);
    await openTimed(page, heldThenSecondBook(), slow);
    await arrange(page, 'pages', slow);
    await settled(page);
    await page.keyboard.press('End');
    await expect.poll(async () => (await where(page)).end, { message: 'the last page of the first chapter' }).toBe(true);
    await page.keyboard.press('ArrowRight');
    await slow(bookPage(page)).toContainText('A second chapter.');
    await settled(page);
    await holdSlices(page);
    await page.keyboard.press('ArrowLeft');
    // the chapter before is shown past its first page: the turn has landed (the second chapter has one paragraph, number 0)
    await slow.poll(() => paragraphShown(page), { message: 'the turn back shows the last page so far' }).toBeGreaterThan(0);
    expect(await paragraphsInPage(page), 'the turn back did not put all of the chapter in the page in its own task').toBeLessThan(HELD_PARAGRAPHS / 2);
    await expect(indicator(page), 'the place alone, no total').toHaveText(/ pages? [\d–]+ in chapter$/);
    await letSlicesGo(page, slow);
    await expect.poll(async () => (await where(page)).end, { message: 'the reader is at the end the turn back was for' }).toBe(true);
    expect(errors).toEqual([]);
  });

  // quire#1604: a drag shows the page it would turn to beneath the finger (page-turn.spec.js): on the last page so far that is the chapter's next
  // page, not the blank of a chapter's end
  test('a drag on from the last page so far, while the rest of the chapter is held, has the next page beneath it, not a blank one (#1604)', async ({ page }) => {
    test.setTimeout(300000);
    const slow = expect.configure({ timeout: 200000 });
    const errors = await start(page);
    await reopenHeld(page, heldParagraphsBook(), 'pages', slow);
    await turnToLastSoFar(page);
    const left = await paragraphShown(page);
    const box = await bookPage(page).boundingBox();
    const y = box.y + box.height / 2;
    // a finger's events, each stamped 16 ms after the one before (as touchPath's), the finger staying down between the calls
    const finger = events => bookPage(page).evaluate(async (doc, [events, y]) => {
      window.fingerAt ??= new Event('begun').timeStamp;
      for (const [type, x] of events) {
        const event = new PointerEvent(type, { bubbles: true, pointerId: 34, pointerType: 'touch', isPrimary: true, clientX: x, clientY: y });
        Object.defineProperty(event, 'timeStamp', { value: window.fingerAt });
        window.fingerAt += 16;
        doc.dispatchEvent(event);
        await new Promise(next => requestAnimationFrame(next));
      }
    }, [events, y]);
    const at = part => box.x + box.width * part;
    await finger([['pointerdown', at(0.8)], ['pointermove', at(0.7)], ['pointermove', at(0.6)], ['pointermove', at(0.5)]]);
    const sheet = page.locator('#page-turn');
    await expect(sheet, 'the finger holds the page being left').toHaveClass(/to-left/);
    await expect(sheet, 'what is beneath the page being left').not.toHaveClass(/blank/);
    await expect.poll(() => paragraphShown(page), { message: 'the page beneath is the next' }).toBeGreaterThan(left);
    expect(await paragraphsInPage(page), 'the drag did not put the rest of the chapter in the page').toBeLessThan(HELD_PARAGRAPHS / 2);
    // let go, the drag turns to that page, where the reader stays
    await finger([['pointermove', at(0.4)], ['pointerup', at(0.4)]]);
    await expect(sheet, 'the turn has ended').toHaveClass(/idle/);
    const turned = await paragraphShown(page);
    expect(turned, 'the page turned to').toBeGreaterThan(left);
    await letSlicesGo(page, slow);
    expect(await paragraphShown(page), 'the page turned to, once the chapter is whole').toBe(turned);
    expect((await where(page)).end, 'the page turned to is not the chapter\'s end').toBe(false);
    expect(errors).toEqual([]);
  });

  // quire#1604: a chapter loaded or made again lands where the reader was going, one rule for every way there (keyword: landing). The publisher's
  // sizes are given to the page as a chapter is loaded, so with them respected each text size loads the chapter again. The chapter is held where
  // the order matters: its text before it is in the page, its style sheet after, its slices after it is shown
  const heldSheet = markedSheet('held.css', 'Slow held');
  const styledChapter = () => ({ ...heldParagraphsChapter(), head: heldSheet.head });
  const styledBook = (title, chapters) => ({ ...book(title, chapters), extraFiles: [heldSheet.file] });
  // a place 800 paragraphs into the second chapter, which the Contents lead to; the third cannot be read
  const farBook = () => {
    const styled = styledChapter();
    const chapters = [{ body: '<h1>First</h1><p>A first chapter.</p>' }, { ...styled, body: styled.body.replace('<p>Short 800</p>', '<p id="far">Short 800</p>') },
      { body: '<h1>Third</h1><p>A paragraph never closed.' }];
    const opts = styledBook('Short Far', chapters);
    return { ...opts, toc: [...opts.toc, { label: 'Far section', href: 'chapter2.xhtml#far' }] };
  };
  const inLook = async (page, set) => {
    await openReadingSettings(page, 'Look');
    await set(readingSettings(page));
    await page.keyboard.press('Escape');
    await expect(readingSettings(page)).toBeHidden();
  };
  const respectSizes = async (page) => {
    await inLook(page, sheet => sheet.getByRole('button', { name: 'Respect the publisher\'s sizes', exact: true }).click());
    await timersDrained(page);
  };
  const textSize = (page, size) => inLook(page, sheet => sheet.getByRole('slider', { name: 'Size' }).fill(String(size)));
  // a text size, until the chapter is made again for it: the paragraphs it had are gone
  const sizeMadeAgain = async (page, size, slow) => {
    await bookPage(page).evaluate((doc) => { window.paragraphBefore = doc.querySelector('p'); });
    await textSize(page, size);
    await slow.poll(() => page.evaluate(() => window.paragraphBefore.isConnected), { message: `the chapter is made again for the size ${size}` }).toBe(false);
  };
  const scrubToMiddle = async (page) => {
    await showChrome(page);
    const box = await page.getByRole('slider', { name: 'Place in book' }).boundingBox();
    await rawMouse(page, 'move', box.x + box.width * 0.5, box.y + box.height / 2);
    await rawMouse(page, 'down');
    await rawMouse(page, 'up');
  };
  const toContents = async (page, label) => {
    await showChrome(page);
    await control(page, 'Contents').click();
    await dialog(page, 'Contents').getByRole('button', { name: label, exact: true }).click();
  };
  const expectMiddle = async (page) => {
    await settled(page);
    await expect(indicator(page)).toHaveText(/ of \d+ in chapter$/);
    expect(await paragraphsInPage(page), 'the long chapter is in the page').toBeGreaterThanOrEqual(HELD_PARAGRAPHS);
    const at = (await where(page)).fraction;
    expect(at, 'the place is the middle of the chapter').toBeGreaterThan(0.35);
    expect(at, 'the place is the middle of the chapter').toBeLessThan(0.65);
  };
  const wordsShown = (page, words) => bookPage(page).evaluate((doc, words) => {
    const { left, right, top, bottom } = doc.getBoundingClientRect();
    const paragraph = [...doc.querySelectorAll('p')].find(candidate => candidate.textContent === words);
    return paragraph !== undefined && [...paragraph.getClientRects()].some(box => box.left >= left - 2 && box.right <= right + 2 && box.top < bottom && box.bottom > top);
  }, words);

  // the first size's chapter is in the page and not yet shown (its style sheet is held) when the second is chosen
  for (const back of [false, true]) {
    test(`End, ${back ? 'a text size, a turn back' : 'a text size'} and another size before the chapter is shown again, ${back ? 'land a page before the last so far, and stay' : 'land on the last page when it is whole'} (#1604)`, async ({ page }) => {
      test.setTimeout(300000);
      const slow = expect.configure({ timeout: 200000 });
      const errors = await start(page);
      await reopenHeld(page, styledBook('Short Styled', [styledChapter()]), 'pages', slow);
      await respectSizes(page);
      await endSoFar(page);
      const sheets = await holdTexts(page, ['Slow held']);
      await sizeMadeAgain(page, 26, slow);
      await sheets.held('Slow held');
      if (back) await page.keyboard.press('ArrowLeft');
      await sizeMadeAgain(page, 28, slow);
      await sheets.letGo('Slow held');
      await expect.poll(() => paragraphShown(page), { message: 'the chapter is shown again past its first page' }).toBeGreaterThan(0);
      const landed = await paragraphShown(page);
      // which page of those so far is shown, counted from the last
      const fromLast = await bookPage(page).evaluate(doc => Math.floor((doc.scrollWidth + doc.clientWidth - 8) / doc.clientWidth) - 1 - Math.round(doc.scrollLeft / doc.clientWidth));
      expect(fromLast, 'the pages from the one shown to the last so far').toBe(back ? 1 : 0);
      expect(await paragraphsInPage(page), 'the rest of the chapter is held').toBeLessThan(HELD_PARAGRAPHS / 2);
      await letSlicesGo(page, slow);
      if (back) expect(await paragraphShown(page), 'the reader stays on the page turned back to').toBe(landed);
      await expect.poll(async () => (await where(page)).end, { message: 'whether the reader is at the chapter\'s end' }).toBe(!back);
      expect(errors).toEqual([]);
    });
  }

  test('a place deep in the chapter is kept when a second text size is chosen before the chapter is shown again for the first (#1604)', async ({ page }) => {
    test.setTimeout(300000);
    const slow = expect.configure({ timeout: 200000 });
    const errors = await start(page);
    await openTimed(page, styledBook('Short Styled', [styledChapter()]), slow);
    await arrange(page, 'pages', slow);
    await respectSizes(page);
    await settled(page);
    await scrubToMiddle(page);
    await expectMiddle(page);
    const sheets = await holdTexts(page, ['Slow held']);
    await sizeMadeAgain(page, 26, slow);
    await sheets.held('Slow held');
    await sizeMadeAgain(page, 28, slow);
    await sheets.letGo('Slow held');
    await expectMiddle(page);
    expect(errors).toEqual([]);
  });

  test('an End and a turn back, made while the chapter a scrub goes to is read, land a page before its last so far (#1604)', async ({ page }) => {
    test.setTimeout(300000);
    const slow = expect.configure({ timeout: 200000 });
    const errors = await start(page);
    await openTimed(page, secondChapterBook(), slow);
    await arrange(page, 'pages', slow);
    await settled(page);
    await holdSlices(page);
    const texts = await holdTexts(page, ['Short 0']);
    await scrubToMiddle(page);
    await texts.held('Short 0');
    await page.keyboard.press('End');
    await page.keyboard.press('ArrowLeft');
    await texts.letGo('Short 0');
    await slow(bookPage(page)).toContainText('Short 0');
    await expect.poll(() => paragraphShown(page), { message: 'the page before the last so far, not the chapter\'s first' }).toBeGreaterThan(0);
    const landed = await paragraphShown(page);
    expect(await paragraphsInPage(page), 'the rest of the chapter is held').toBeLessThan(HELD_PARAGRAPHS / 2);
    await letSlicesGo(page, slow);
    expect(await paragraphShown(page), 'the reader stays on the page turned back to').toBe(landed);
    expect((await where(page)).end, 'the End does not hold after the turn').toBe(false);
    expect(errors).toEqual([]);
  });

  test('a scrub to the middle of the chapter, then a text size, both before the chapter is whole, land on its middle (#1604)', async ({ page }) => {
    test.setTimeout(300000);
    const slow = expect.configure({ timeout: 200000 });
    const errors = await start(page);
    await openTimed(page, secondChapterBook(), slow);
    await arrange(page, 'pages', slow);
    await respectSizes(page);
    await settled(page);
    await holdSlices(page);
    await scrubToMiddle(page);
    await slow(bookPage(page)).toContainText('Short 0');
    await timersDrained(page);
    await sizeMadeAgain(page, 26, slow);
    expect(await paragraphsInPage(page), 'the rest of the chapter is held').toBeLessThan(HELD_PARAGRAPHS / 2);
    await timersDrained(page);
    await letSlicesGo(page, slow);
    await expectMiddle(page);
    expect(errors).toEqual([]);
  });

  test('a text size chosen while the chapter a scrub goes to is read does not call the scrub back (#1604)', async ({ page }) => {
    test.setTimeout(300000);
    const slow = expect.configure({ timeout: 200000 });
    const errors = await start(page);
    await openTimed(page, secondChapterBook(), slow);
    await arrange(page, 'pages', slow);
    await respectSizes(page);
    await settled(page);
    const texts = await holdTexts(page, ['Short 0']);
    await scrubToMiddle(page);
    await texts.held('Short 0');
    await textSize(page, 26);
    await texts.letGo('Short 0');
    await expect(bookPage(page)).toContainText('Short 0');
    await expectMiddle(page);
    expect(errors).toEqual([]);
  });

  test('a text size chosen while the chapter of a Contents entry is read does not call the jump back (#1604)', async ({ page }) => {
    test.setTimeout(300000);
    const slow = expect.configure({ timeout: 200000 });
    const errors = await start(page);
    await openTimed(page, farBook(), slow);
    await arrange(page, 'pages', slow);
    await respectSizes(page);
    await settled(page);
    const texts = await holdTexts(page, ['Short 0']);
    await toContents(page, 'Far section');
    await texts.held('Short 0');
    await textSize(page, 26);
    await texts.letGo('Short 0');
    await expect(bookPage(page)).toContainText('Short 0');
    await settled(page);
    expect(await wordsShown(page, 'Short 800'), 'the place of the entry is on the page').toBe(true);
    expect(errors).toEqual([]);
  });

  // the jump to the chapter that cannot be read hands the jump under way back to the one before (keyword: jump-handed-back)
  test('a text size chosen after a jump that failed, while the style sheet of the chapter jumped to before it is read, keeps the place jumped to (#1604)', async ({ page }) => {
    test.setTimeout(300000);
    const slow = expect.configure({ timeout: 200000 });
    const errors = await start(page);
    await openTimed(page, farBook(), slow);
    await arrange(page, 'pages', slow);
    await respectSizes(page);
    await settled(page);
    const sheets = await holdTexts(page, ['Slow held']);
    await toContents(page, 'Far section');
    await sheets.held('Slow held');
    await toContents(page, 'Chapter 3');
    await slow(page.getByRole('alert')).toContainText('Chapter 3 of this book could not be read');
    await sizeMadeAgain(page, 26, slow);
    await sheets.letGo('Slow held');
    await settled(page);
    expect(await wordsShown(page, 'Short 800'), 'the place of the entry is on the page').toBe(true);
    expect(errors).toEqual([]);
  });

  // a jump whose chapter is still read when the book is closed is not under way in the book opened again: the move loads the part's chapter itself
  test('a turn on from the last page of a part, made while its book is being opened again with a jump of the reading before still being read, goes on into the chapter (#1604)', async ({ page }) => {
    test.setTimeout(300000);
    const slow = expect.configure({ timeout: 200000 });
    const errors = await start(page);
    const opts = heldThenSecondBook();
    await reopenHeld(page, opts, 'pages', slow);
    await turnToLastSoFar(page);
    const left = await paragraphShown(page);
    const texts = await holdTexts(page, ['A second chapter.']);
    await toContents(page, 'Chapter 2');
    await texts.held('A second chapter.');
    await toLibrary(page);
    const read = await holdStored(page, 'annotations');
    await card(page, opts.title).click();
    await read.held();
    expect(await paragraphsInPage(page), 'the part alone is in the page').toBeLessThan(HELD_PARAGRAPHS / 2);
    await page.keyboard.press('ArrowRight');
    await read.letGo();
    await page.evaluate(() => window.letSlicesGo());
    await expect.poll(() => paragraphsInPage(page), { message: 'the whole chapter is in the page' }).toBeGreaterThanOrEqual(HELD_PARAGRAPHS);
    await texts.letGo('A second chapter.');
    await settled(page);
    await expect(indicator(page)).toHaveText(/ of \d+ in chapter$/);
    expect(await paragraphShown(page), 'the page on from the one left').toBeGreaterThan(left);
    expect((await where(page)).end, 'the place is not the chapter\'s end').toBe(false);
    expect(errors).toEqual([]);
  });

  // opens a book of one chapter of so many short paragraphs, and counts the slices the chapter is made in
  const slicesOf = async (page, slow, chapter, paragraphs) => {
    const opts = book(`Short ${paragraphs}`, [chapter]);
    await importFiles(page, [epubFile(opts)], (await cards(page).count()) + 1);
    await page.evaluate(() => {
      // a slice is one task, and its paragraphs come to the observer in one call; the copy of the page kept for turns is no slice
      window.slicesMade = 0;
      const made = node => node.nodeType === 1 && (node.localName === 'p' || node.querySelector('p')) && node.closest('[role="document"]') && !node.closest('[aria-hidden="true"]');
      window.sliceWatch = new MutationObserver((records) => {
        if (records.some(record => [...record.addedNodes].some(made))) window.slicesMade++;
      });
      window.sliceWatch.observe(document.body, { childList: true, subtree: true });
    });
    await card(page, opts.title).click();
    // the chapter's own last paragraph first: until then the indicator may be the book's before it
    await slow(bookPage(page).getByText(`Short ${paragraphs - 1}`, { exact: true })).toHaveCount(1);
    await slow(indicator(page)).toHaveText(/ of \d+ in chapter$/);
    return page.evaluate(() => { window.sliceWatch.disconnect(); return window.slicesMade; });
  };

  // quire#1604: the browser's frame after each slice is over all the chapter so far, so their number may not grow with its length: four times the
  // chapter is at most four slices more (each half as long as what is made so far: the logarithm of 4 to the base 1.5 is 3.4) (keyword: render-slice)
  test('a chapter four times as long is not made in four times the slices', async ({ page }) => {
    test.setTimeout(240000);
    const slow = expect.configure({ timeout: 200000 });
    const errors = await start(page);
    const short = await slicesOf(page, slow, manyParagraphsChapter(HELD_PARAGRAPHS), HELD_PARAGRAPHS);
    await toLibrary(page);
    const long = await slicesOf(page, slow, manyParagraphsChapter(4 * HELD_PARAGRAPHS), 4 * HELD_PARAGRAPHS);
    console.log(`slices: ${short} for ${HELD_PARAGRAPHS} paragraphs, ${long} for ${4 * HELD_PARAGRAPHS}`);
    expect(short, 'the shorter chapter is made in slices').toBeGreaterThan(1);
    expect(long, 'the longer chapter is made in no fewer').toBeGreaterThanOrEqual(short);
    expect(long - short, `${short} slices became ${long}`).toBeLessThanOrEqual(4);
    expect(errors).toEqual([]);
  });

  // quire#1610: many books wrap a chapter in one element, whose children are the chapter's: it is made in slices as one that is not wrapped
  test('a chapter wrapped in one element is made in slices, more of them for a longer one (#1610)', async ({ page }) => {
    test.setTimeout(240000);
    const slow = expect.configure({ timeout: 200000 });
    const errors = await start(page);
    const wrapped = paragraphs => ({ body: `<div>${manyParagraphsChapter(paragraphs).body}</div>` });
    const short = await slicesOf(page, slow, wrapped(HELD_PARAGRAPHS), HELD_PARAGRAPHS);
    await toLibrary(page);
    const long = await slicesOf(page, slow, wrapped(4 * HELD_PARAGRAPHS), 4 * HELD_PARAGRAPHS);
    console.log(`slices of a wrapped chapter: ${short} for ${HELD_PARAGRAPHS} paragraphs, ${long} for ${4 * HELD_PARAGRAPHS}`);
    expect(short, 'the shorter chapter is made in slices').toBeGreaterThan(1);
    expect(long, 'the longer chapter is made in more').toBeGreaterThan(short);
    expect(long - short, `${short} slices became ${long}`).toBeLessThanOrEqual(4);
    expect(errors).toEqual([]);
  });

  // quire#1610: a wrapper in a wrapper, each with children before and after the long part, so the slices stop inside both and go on past both. A
  // script takes no number and makes no element: a slice that goes on at one is as any other
  const nestedParagraphsChapter = () => {
    const paragraphs = Array.from({ length: HELD_PARAGRAPHS }, (_, k) => `<p>Short ${k}</p>`);
    const third = HELD_PARAGRAPHS / 3;
    const part = k => `<section>${paragraphs.slice(k * third, (k + 1) * third).join('<script></script>')}</section>`;
    return { body: `<div><h1>Nested</h1><blockquote>${part(0)}${part(1)}<p>After two</p></blockquote>${part(2)}<p>After three</p></div><p>After all</p>` };
  };

  test('while the rest of a chapter wrapped in elements is held open its first page is shown and a key answered, and it is whole in its order after (#1610)', async ({ page }) => {
    test.setTimeout(240000);
    const slow = expect.configure({ timeout: 200000 });
    const errors = await start(page);
    await openHeld(page, book('Nested Paragraphs', [nestedParagraphsChapter()]), slow, { firstText: 'Short 0', paragraphs: HELD_PARAGRAPHS });
    await settled(page);
    const { runs, texts, numbers } = await bookPage(page).evaluate((doc) => {
      const paragraphs = [...doc.querySelectorAll('p')];
      const runs = [];
      for (const paragraph of paragraphs) {
        const last = runs.at(-1);
        if (last?.parent === paragraph.parentElement) last.count++;
        else runs.push({ parent: paragraph.parentElement, count: 1 });
      }
      return {
        runs: runs.map(run => run.count),
        texts: paragraphs.map(paragraph => paragraph.textContent),
        numbers: [...doc.querySelectorAll('[id]')].filter(node => /^c\d+$/.test(node.id)).map(node => Number(node.id.slice(1))),
      };
    });
    const third = HELD_PARAGRAPHS / 3;
    expect(runs, 'the paragraphs next to each other in one element').toEqual([third, third, 1, third, 1, 1]);
    const shorts = from => Array.from({ length: third }, (_, k) => `Short ${from * third + k}`);
    expect(texts).toEqual([...shorts(0), ...shorts(1), 'After two', ...shorts(2), 'After three', 'After all']);
    expect(numbers, 'the numbers go up in the order of the chapter, none twice').toEqual([...new Set(numbers)].sort((a, b) => a - b));
    expect(errors).toEqual([]);
  });

  // quire#1422: a jump to a place deep in the chapter (a search hit) puts the chapter in the page up to the place, shows it, and
  // puts the rest in after: the paragraphs in the page when the place's own paragraph first is there are the ones before it
  // and a slice, not all of the chapter
  for (const [chapter, opts] of [
    ['the chapter', secondChapterBook()],
    ['a chapter wrapped in elements', book('Nested Second', [{ body: '<h1>First</h1><p>A first chapter.</p>' }, nestedParagraphsChapter()])],
  ]) test(`a jump to a place in ${chapter} shows it with the rest of the chapter not yet in the page`, async ({ page }) => {
    test.setTimeout(240000);
    const slow = expect.configure({ timeout: 240000 });
    const errors = await start(page);
    await openTimed(page, opts, slow);
    await settled(page);
    await page.evaluate((place) => {
      const seen = { atPlace: -1, high: -1 };
      window.jumpedParagraphs = seen;
      const count = () => document.querySelectorAll('[role="document"] p').length;
      new MutationObserver(() => {
        const now = count();
        if (seen.atPlace < 0 && [...document.querySelectorAll('[role="document"] p')].some(p => p.textContent === `Short ${place}`)) seen.atPlace = now;
        if (now > seen.high) seen.high = now;
      }).observe(document.body, { childList: true, subtree: true });
    }, HELD_PLACE);
    await searchFor(page, `Short ${HELD_PLACE}`);
    await goToResult(page, slow);
    await closeSearch(page);
    const { atPlace, high } = await page.evaluate(() => window.jumpedParagraphs);
    expect(atPlace, `the place's paragraph was first seen with ${atPlace} paragraphs in the page`).toBeGreaterThan(HELD_PLACE);
    expect(atPlace, `the place's paragraph was first seen with ${atPlace} paragraphs of ${high}`).toBeLessThan(HELD_PARAGRAPHS / 2);
    await settled(page);
    expect(errors).toEqual([]);
  });

  // quire#1422: a drag of the scrubber to the middle of the chapter shows the chapter at once (its first page, the count pending)
  // and lands on the middle when the chapter is all in the page: the paragraphs in the page when the jump first shows are not all,
  // and the indicator states no count of pages (nor a percent of the chapter) before they are, in pages, scrolled and two
  // columns alike (the page's own DOM is the witness, no clock)
  for (const mode of ['pages', 'scrolled', 'columns']) {
    test(`${mode}: a jump by the scrubber shows the chapter before it is all in the page, states no count before it is, and lands on its middle after`, async ({ page }) => {
      test.setTimeout(240000);
      const slow = expect.configure({ timeout: 240000 });
      const errors = await start(page);
      await openTimed(page, secondChapterBook(), slow);
      await settled(page);
      await arrange(page, mode, slow);
      await settled(page);
      await showChrome(page);
      await page.evaluate((all) => {
        const seen = { low: -1, early: [] };
        window.scrubbedParagraphs = seen;
        const count = () => document.querySelectorAll('[role="document"] p').length;
        // the short first chapter is whole before the jump: only what the indicator says of the second chapter is the jump's
        const second = () => (document.getElementById('page-indicator')?.textContent ?? '').startsWith('Chapter 2');
        const pages = () => document.getElementById('indicator-pages');
        new MutationObserver(() => {
          const now = count();
          if (!second()) return;
          if (now > 1 && (seen.low < 0 || now < seen.low)) seen.low = now;
          const text = pages() ? pages().textContent : '';
          if (/ of \d+ in chapter|% of chapter/.test(text) && now > 1 && now < all) seen.early.push(`${text} with ${now} paragraphs`);
        }).observe(document.body, { childList: true, subtree: true, characterData: true });
      }, HELD_PARAGRAPHS);
      const scrubber = page.getByRole('slider', { name: 'Place in book' });
      const box = await scrubber.boundingBox();
      await rawMouse(page, 'move', box.x + box.width * 0.5, box.y + box.height / 2);
      await rawMouse(page, 'down');
      await rawMouse(page, 'up');
      // read once, as the indicator is: -1 while the count is pending (where() waits for a count and parses a second read)
      const fractionNow = async () => {
        const text = (await indicator(page).textContent()).trim();
        const percent = /(\d+)% of chapter$/.exec(text);
        if (percent) return bookPage(page).evaluate(doc => doc.scrollTop / Math.max(1, doc.scrollHeight - doc.clientHeight));
        const spread = /pages (\d+)–\d+ of (\d+) in chapter$/.exec(text);
        const single = /page (\d+) of (\d+) in chapter$/.exec(text);
        const m = spread ?? single;
        if (!m) return -1;
        const total = spread ? +m[2] / 2 : +m[2], at = spread ? (+m[1] + 1) / 2 : +m[1];
        return total > 1 ? (at - 1) / (total - 1) : 1;
      };
      await expect.poll(fractionNow, { timeout: 200000 }).toBeGreaterThan(0.35);
      await settled(page);
      const { low, early } = await page.evaluate(() => window.scrubbedParagraphs);
      expect(low, `the jump's first sight held ${low} paragraphs of ${HELD_PARAGRAPHS}`).toBeLessThan(HELD_PARAGRAPHS / 2);
      expect(early, 'a count was stated before the chapter was all in the page').toEqual([]);
      const at = (await where(page)).fraction;
      expect(at, 'the place is the middle of the chapter').toBeGreaterThan(0.35);
      expect(at, 'the place is the middle of the chapter').toBeLessThan(0.65);
      expect(errors).toEqual([]);
    });
  }

  // quire#1534, keyword: pieces-held, relayout-sliced: a choice of columns changes no input of the chapter's render, so the chapter's
  // paragraphs are laid out anew as they are, the ones after the place held back until the place has been shown (the page's clock is held)
  test('choosing two columns shows the place first, then the rest of the chapter, without loading it again', async ({ page }) => {
    test.setTimeout(300000);
    const slow = expect.configure({ timeout: 240000 });
    const errors = await start(page);
    await openTimed(page, heldParagraphsBook(), slow);
    await page.clock.install();
    await settled(page);
    // the place is a page on, not the chapter's start
    await page.keyboard.press('ArrowRight');
    await settled(page);
    await openReadingSettings(page, 'Page');
    const two = readingSettings(page).getByRole('group', { name: 'Pages on screen' }).getByRole('button', { name: 'Two', exact: true });
    await bookPage(page).evaluate(doc => {
      const paragraphs = [...doc.querySelectorAll('p')];
      const { left, right } = doc.getBoundingClientRect();
      const top = paragraphs.find(p => { const [r] = p.getClientRects(); return r && r.left >= left - 2 && r.right <= right + 2; });
      window.columnsChosen = { paragraphs, top };
    });
    const chapter = () => bookPage(page).evaluate(doc => {
      const { paragraphs, top } = window.columnsChosen;
      const { left, right } = doc.getBoundingClientRect();
      const shown = [...top.getClientRects()].some(r => r.right > left && r.left < right);
      return { kept: paragraphs.every(p => p.isConnected), place: shown, last: paragraphs[paragraphs.length - 1].getClientRects().length > 0 };
    });
    await pauseClock(page);
    const rest = held();
    await whileHeld('two columns shown while the rest of the chapter was held', async () => {
      await two.click();
      await slow(two).toHaveAttribute('aria-pressed', 'true');
      expect.soft(await chapter(), 'the place is shown before the chapter\'s end is laid out, in the chapter the page holds').toEqual({ kept: true, place: true, last: false });
    }, { promise: rest.promise, release: async () => { await page.clock.resume(); rest.release(); } });
    await slow(indicator(page)).toHaveText(/pages \d+–\d+ of \d+ in chapter$/);
    await settled(page);
    expect(await chapter(), 'the rest is laid out after it, in the chapter the page held').toEqual({ kept: true, place: true, last: true });
    expect(errors).toEqual([]);
  });

  // quire#1534, keyword: render-slice, layout-held: what lands in the same chapter while the rest of it is still to be put in the page keeps
  // that rest: openHeld judges the chapter whole once the page's clock runs on
  // the bars by their key: a tap in the middle is answered once its wait for a second tap is over, which the held clock does not end
  const openBar = async (page, name) => {
    await page.keyboard.press('t');
    await control(page, name).click();
    await expect(dialog(page, name)).toBeVisible();
  };

  test('a jump in the chapter while the rest of it is held open does not cut the chapter short', async ({ page }) => {
    test.setTimeout(240000);
    const slow = expect.configure({ timeout: 200000 });
    const errors = await start(page);
    await openHeld(page, heldParagraphsBook(), slow, {
      firstText: 'Short 0', paragraphs: HELD_PARAGRAPHS, during: async () => {
        // a bookmark of the page shown, a page back (a page on may be past the pages in the page so far), and the bookmark's own jump
        await page.keyboard.press('b');
        await page.keyboard.press('ArrowLeft');
        await openBar(page, 'Contents');
        const contents = dialog(page, 'Contents');
        await contents.getByRole('tab', { name: 'Bookmarks' }).click();
        await contents.getByRole('tabpanel', { name: 'Bookmarks' }).getByRole('button').first().click();
        await slow(contents).toBeHidden();
        await expect.soft(indicator(page), 'no count of pages is stated while the chapter is held open').not.toHaveText(/ of \d+ in chapter|% of chapter/);
      },
    });
    expect(errors).toEqual([]);
  });

  // both presses are made in one task, so the second is made while the other chapter's load is under way
  const awayAndBack = async (page, slow) => {
    await openBar(page, 'Contents');
    const contents = dialog(page, 'Contents');
    const entries = contents.getByRole('tabpanel', { name: 'Contents' }).getByRole('button', { name: /^Chapter \d$/ });
    await expect(entries).toHaveCount(2);
    await entries.evaluateAll(([first, second]) => { second.click(); first.click(); });
    await slow(contents).toBeHidden();
  };

  test('a jump to another chapter and back at once while the rest of the chapter is held open does not cut the chapter short', async ({ page }) => {
    test.setTimeout(240000);
    const slow = expect.configure({ timeout: 200000 });
    const errors = await start(page);
    await openHeld(page, book('Short First', [heldParagraphsChapter(), { body: '<h1>Second</h1><p>A second chapter.</p>' }]), slow, {
      firstText: 'Short 0', paragraphs: HELD_PARAGRAPHS, during: async () => {
        await awayAndBack(page, slow);
      },
    });
    expect(errors).toEqual([]);
  });

  // quire#1539, keyword: render-slice: the chapter in the page is given up when another takes its place, so a chapter that cannot be read (its
  // XML is not well formed, a paragraph never closed) takes nothing from it: neither its rest nor the place a scrub made in it is for
  const unreadSecond = title => book(title, [heldParagraphsChapter(), { body: '<h1>Second</h1><p>A paragraph never closed.' }]);
  const jumpToUnread = async (page, slow) => {
    await control(page, 'Contents').click();
    const contents = dialog(page, 'Contents');
    await contents.getByRole('tabpanel', { name: 'Contents' }).getByRole('button', { name: 'Chapter 2', exact: true }).click();
    await slow(page.getByRole('alert')).toContainText('Chapter 2 of this book could not be read');
    await expect.soft(indicator(page), 'no count of pages is stated while the chapter is held open').not.toHaveText(/ of \d+ in chapter|% of chapter/);
  };

  test('a jump to a chapter that fails to load while the rest of the chapter is held open does not cut the chapter short', async ({ page }) => {
    test.setTimeout(240000);
    const slow = expect.configure({ timeout: 200000 });
    const errors = await start(page);
    await openHeld(page, unreadSecond('Short Unread'), slow, {
      firstText: 'Short 0', paragraphs: HELD_PARAGRAPHS, during: async () => {
        await page.keyboard.press('t');
        await jumpToUnread(page, slow);
      },
    });
    expect(errors).toEqual([]);
  });

  test('a scrub to the middle of the chapter lands there after a jump to a chapter that fails to load, both made while the rest is held open', async ({ page }) => {
    test.setTimeout(240000);
    const slow = expect.configure({ timeout: 200000 });
    const errors = await start(page);
    await openHeld(page, unreadSecond('Short Scrubbed'), slow, {
      firstText: 'Short 0', paragraphs: HELD_PARAGRAPHS, during: async () => {
        await page.keyboard.press('t');
        const box = await page.getByRole('slider', { name: 'Place in book' }).boundingBox();
        await rawMouse(page, 'move', box.x + box.width * 0.5, box.y + box.height / 2);
        await rawMouse(page, 'down');
        await rawMouse(page, 'up');
        await jumpToUnread(page, slow);
      },
    });
    const at = (await where(page)).fraction;
    expect(at, 'the place is the middle of the chapter').toBeGreaterThan(0.35);
    expect(at, 'the place is the middle of the chapter').toBeLessThan(0.65);
    expect(errors).toEqual([]);
  });

  // quire#1539, quire#1548, keyword: late-file: the files of the chapter in the page are its own whatever loads began since: a compressed picture in
  // a slice still to come when the jump is made, and the audio its first page has; the chapter's rest is held by the page's clock
  const lines = 900;
  const clip = mediaBooks.media.opts.extraFiles.find(file => file.mediaType === 'audio/mpeg');
  const filed = (title, second) => ({
    ...book(title, [{ body: `<h1>First</h1><audio controls="controls" src="${clip.name}">x</audio>${manyParagraphsChapter(lines).body}<p><img src="images/late.png" alt="Late"/></p>` }, second]),
    extraFiles: [clip, { name: 'images/late.png', mediaType: 'image/png', store: false, data: solidPng(300, 200) }],
  });
  for (const [name, second, jump] of [
    ['a jump to a chapter that fails to load', '<h1>Second</h1><p>A paragraph never closed.', async (page, slow) => { await page.keyboard.press('t'); await jumpToUnread(page, slow); }],
    ['a jump to another chapter and straight back', '<h1>Second</h1><p>A second chapter.</p>', awayAndBack],
  ]) {
    const openFiled = async (page, during = async () => {}) => {
      const slow = expect.configure({ timeout: 60000 });
      await openHeld(page, filed('Filed', { body: second }), slow, {
        firstText: 'Short 0', paragraphs: lines, during: async () => {
          await expect(bookPage(page).getByAltText('Late'), 'the picture is in a slice still to come').toHaveCount(0);
          await during();
          await jump(page, slow);
        },
      });
    };

    test(`${name}, made while the rest of the chapter is held open, leaves the compressed picture of a later slice to be shown`, async ({ page }) => {
      test.setTimeout(120000);
      const errors = await start(page);
      await openFiled(page);
      await expect.poll(() => bookPage(page).getByAltText('Late').evaluate(image => image.naturalWidth), { message: 'the picture is drawn' }).toBe(300);
      expect(errors).toEqual([]);
    });

    test(`${name}, made while the rest of the chapter is held open, leaves the audio of its first page its file`, async ({ page }) => {
      test.setTimeout(120000);
      await start(page);
      const audio = bookPage(page).locator('audio');
      await openFiled(page, () => expect(audio).toHaveAttribute('src', /^blob:/));
      await expect(audio).toHaveAttribute('src', /^blob:/);
      expect(await audio.evaluate(element => fetch(element.src).then(answer => answer.ok, () => false)), 'its file can be read').toBe(true);
    });
  }

  test('the reading settings reset, and put back, while the rest of the chapter is held open do not cut the chapter short', async ({ page }) => {
    test.setTimeout(240000);
    const slow = expect.configure({ timeout: 200000 });
    const errors = await start(page);
    await openHeld(page, heldParagraphsBook(), slow, {
      firstText: 'Short 0', paragraphs: HELD_PARAGRAPHS, during: async () => {
        await openBar(page, 'Reading settings');
        await readingSettings(page).getByRole('button', { name: 'Reset reading settings', exact: true }).click();
        await page.getByRole('button', { name: 'Undo' }).click();
        await expect.soft(indicator(page), 'no count of pages is stated while the chapter is held open').not.toHaveText(/ of \d+ in chapter|% of chapter/);
      },
    });
    expect(errors).toEqual([]);
  });

  // quire#1509, keyword: turn work: each turn's first frame held on the page's clock, an animated one 400 ms and an instant one 16 ms
  test('the turns are judged alike when each turn\'s first frame is held open on the page\'s clock (quire#1509)', async ({ page }) => {
    test.setTimeout(300000);
    const slow = expect.configure({ timeout: 240000 });
    const errors = await start(page);
    await openTimed(page, heldParagraphsBook(), slow);
    await arrange(page, 'pages', slow);
    await settled(page);
    await page.clock.install();
    const held = (frame) => async (press) => {
      await pauseClock(page);
      await press();
      await page.clock.fastForward(frame);
      await page.clock.resume();
    };
    await motion(page, 'no-preference');
    const animated = await turnTimes(page, held(400));
    await motion(page, 'reduce');
    const turns = { animated, instant: await turnTimes(page, held(16)) };
    const log = `held: turns animated ${ms(turns.animated)} instant ${ms(turns.instant)}`;
    console.log(log);
    expectTurns(turns, log);
    expect(errors).toEqual([]);
  });
});

// What the reader knows of a place in the chapter (its page in print, its bookmark, the sentence read aloud first) while the rest of the
// chapter is held back for a layout anew: a held paragraph is not drawn, so it is on no page yet (quire#1534, keyword: rest-held)
test.describe('nine hundred paragraphs whose layout anew is held open', () => {
  const paragraphs = 900;
  /** A break of the print edition each hundred paragraphs: page 100 before the first, page 108 before the last hundred */
  const marked = { title: 'Held Places', author: 'Held', rawChapters: [{ body: Array.from({ length: paragraphs }, (_, k) =>
    `${k % 100 === 0 ? `<h2>Part ${k / 100}</h2><span epub:type="pagebreak" title="${100 + k / 100}"></span>` : ''}<p>Paragraph ${k} ${'lorem ipsum dolor sit '.repeat(3 + k % 5)}</p>`).join('') }] };
  const star = page => page.getByRole('button', { name: 'Bookmark this page', includeHidden: true });
  const footer = page => page.getByText(/^ \u00b7 page \d+ in print$/);
  const lastDrawn = page => bookPage(page).evaluate(doc => [...doc.querySelectorAll('p')].at(-1).getClientRects().length > 0);

  /** The book open at its first page, the chapter whole, the settings up, the clock ready to be held */
  async function openMarked(page, before = async () => {}) {
    await page.clock.install();
    await readBook(page, marked);
    await expect(indicator(page)).toHaveText(/ of \d+ in chapter$/);
    await settled(page);
    await before();
    await openReadingSettings(page, 'Page');
  }

  /** The choice made with the clock held, so that the rest of the chapter stays held back, during, and the chapter whole again */
  async function whileChosen(page, group, choice, during) {
    const button = readingSettings(page).getByRole('group', { name: group }).getByRole('button', { name: choice, exact: true });
    await pauseClock(page);
    const rest = held();
    await whileHeld(`the reader's places while the layout for ${choice} was held`, async () => {
      await button.click();
      await expect(button).toHaveAttribute('aria-pressed', 'true');
      expect(await lastDrawn(page), 'the rest of the chapter is held back').toBe(false);
      await during();
      expect(await lastDrawn(page), 'the rest of the chapter is still held back').toBe(false);
    }, { promise: rest.promise, release: async () => { await page.clock.resume(); rest.release(); } });
    await expect.poll(() => lastDrawn(page)).toBe(true);
    await settled(page);
  }

  test('the footer names the print page of the page shown, not of a break held back', async ({ page }) => {
    const errors = await start(page);
    await openMarked(page);
    await expect(footer(page)).toHaveText(' \u00b7 page 100 in print');
    await whileChosen(page, 'Pages on screen', 'Two', async () => {
      expect.soft(await footer(page).textContent()).toBe(' \u00b7 page 100 in print');
    });
    await expect(footer(page)).toHaveText(' \u00b7 page 100 in print');
    expect(errors).toEqual([]);
  });

  test('a bookmark far on in the chapter is not the page shown\'s, and the key that makes a bookmark does not delete it', async ({ page }) => {
    const errors = await start(page);
    await openMarked(page, async () => {
      await page.keyboard.press('End');
      await settled(page);
      await page.keyboard.press('b');
      await expect(star(page)).toHaveAttribute('aria-pressed', 'true');
      await page.keyboard.press('Home');
      await settled(page);
      await expect(star(page)).toHaveAttribute('aria-pressed', 'false');
    });
    await whileChosen(page, 'Pages on screen', 'Two', async () => {
      expect.soft(await star(page).getAttribute('aria-pressed'), 'the page shown has no bookmark').toBe('false');
      await page.keyboard.press('Escape');
      await expect(readingSettings(page)).toBeHidden();
      await page.keyboard.press('b');
      await expect.soft(star(page), 'the page shown has one now').toHaveAttribute('aria-pressed', 'true');
    });
    await showChrome(page);
    await control(page, 'Contents').click();
    const contents = dialog(page, 'Contents');
    await contents.getByRole('tab', { name: 'Bookmarks' }).click();
    const kept = contents.getByRole('tabpanel', { name: 'Bookmarks' }).getByRole('button');
    // each is named by the words of the paragraph its page starts with
    await expect.soft(kept.filter({ hasText: /Part 0/ }), 'the bookmark of the page shown').toHaveCount(1);
    await expect.soft(kept.filter({ hasText: /Paragraph 8\d\d/ }), 'the bookmark at the end').toHaveCount(1);
    expect(errors).toEqual([]);
  });

  test('End pressed while the rest of the chapter is held back shows the chapter\'s last page', async ({ page }) => {
    const errors = await start(page);
    await openMarked(page);
    const button = readingSettings(page).getByRole('group', { name: 'Pages on screen' }).getByRole('button', { name: 'Two', exact: true });
    await pauseClock(page);
    await button.click();
    await expect(button).toHaveAttribute('aria-pressed', 'true');
    expect(await lastDrawn(page), 'the rest of the chapter is held back').toBe(false);
    await page.keyboard.press('Escape');
    await expect(readingSettings(page)).toBeHidden();
    await page.keyboard.press('End');
    await page.clock.resume();
    await expect.poll(() => lastDrawn(page)).toBe(true);
    await settled(page);
    await expect(indicator(page)).toHaveText(/(\d+) of \1 in chapter$/);
    expect(errors).toEqual([]);
  });

  test('End pressed while the chapter is still coming into the page shows its last page', async ({ page }) => {
    const errors = await start(page);
    await page.clock.install();
    await importFiles(page, [epubFile(marked)], 1);
    await pauseClock(page);
    await page.getByRole('button', { name: /Held Places/ }).first().click();
    const made = () => bookPage(page).evaluate(doc => doc.querySelectorAll('p').length);
    for (let task = 0; task < 400 && (await made()) === 0; task++) await page.clock.runFor(1);
    expect(await made(), 'part of the chapter is in the page').toBeLessThan(paragraphs);
    await page.keyboard.press('End');
    await page.clock.resume();
    await expect.poll(made).toBe(paragraphs);
    await settled(page);
    await expect(indicator(page)).toHaveText(/(\d+) of \1 in chapter$/);
    expect(errors).toEqual([]);
  });

  test('read aloud starts at the page shown while the layout for Scroll is held', async ({ page }) => {
    await page.addInitScript(() => {
      window.spoken = [];
      window.SpeechSynthesisUtterance = class { constructor(text) { this.text = text; } };
      Object.defineProperty(window, 'speechSynthesis', { value: {
        getVoices: () => [{ name: 'Reader', lang: 'en-US', voiceURI: 'reader-en', default: true }],
        speak(said) { window.spoken.push(said.text); }, cancel() {}, addEventListener() {},
      } });
    });
    const errors = await start(page);
    await openMarked(page);
    // no frame comes, as in a hidden page: the paragraphs held back then wait for the 250 ms timer, and the clock goes on 1 ms at a time,
    // well short of it, for the timers between the steps of reading the chapter's sentences
    await page.evaluate(() => { window.frameGiven = window.requestAnimationFrame; window.requestAnimationFrame = () => 0; });
    await whileChosen(page, 'Layout', 'Scroll', async () => {
      await page.keyboard.press('Escape');
      await expect(readingSettings(page)).toBeHidden();
      await control(page, 'Read aloud').click();
      const spoken = () => page.evaluate(() => window.spoken);
      for (let task = 0; task < 100 && (await spoken()).length === 0; task++) await page.clock.runFor(1);
      expect.soft((await spoken())[0]).toMatch(/^Part 0/);
      await page.evaluate(() => { window.requestAnimationFrame = window.frameGiven; });
    });
    expect(errors).toEqual([]);
  });
});

// A link or a Contents entry to a place far on in the chapter shown lands on the place, whatever was done before it: a jump inside the
// chapter the reader holds once left the next one to put its chapter in the page in slices, its place not in them (quire#1534, keyword: render-slice)
test.describe('a jump to a place far on in the chapter shown', () => {
  const far = 'Paragraph 800 ';
  const link = '<p><a href="#far">To the far place</a></p>';
  const place = `<p id="far">${far}${'lorem ipsum dolor sit '.repeat(4)}</p>`;
  const found = '<p>The Zebra crossing.</p>';
  const toc = [{ label: 'Chapter 1', href: 'chapter1.xhtml' }, { label: 'Far section', href: 'chapter1.xhtml#far' }];
  const chapterOf = (title, body) => ({ title, author: 'Far', toc, rawChapters: [{ body: `<h1>Start</h1>${link}${body}` }] });
  const short = chapterOf('Far Paragraphs', Array.from({ length: 900 }, (_, k) =>
    k === 800 ? place : k === 755 ? found : `<p>Paragraph ${k} ${'lorem ipsum dolor sit '.repeat(3 + k % 5)}</p>`).join(''));
  const giant = chapterOf('Far Giant', `<p>${'lorem ipsum dolor sit '.repeat(15000)}</p>${found}<p>${'lorem ipsum dolor sit '.repeat(5000)}</p>${place}`);

  const search = async page => { await searchFor(page, 'Zebra'); await goToResult(page, expect); await closeSearch(page); await settled(page); };
  const home = async page => { await page.keyboard.press('Home'); await settled(page); };
  const columns = async page => {
    await openReadingSettings(page, 'Page');
    const two = readingSettings(page).getByRole('group', { name: 'Pages on screen' }).getByRole('button', { name: 'Two', exact: true });
    await two.click();
    await expect(two).toHaveAttribute('aria-pressed', 'true');
    await page.keyboard.press('Escape');
    await expect(readingSettings(page)).toBeHidden();
  };
  const two = async page => { await columns(page); await settled(page); };
  /** Two columns with the clock held, so that the jump after it finds the rest of the chapter held back */
  const twoHeld = async page => { await pauseClock(page); await columns(page); };

  const byLink = page => bookPage(page).getByText('To the far place').evaluate(element => element.click());
  const byContents = async page => {
    await showChrome(page);
    await control(page, 'Contents').click();
    await dialog(page, 'Contents').getByRole('button', { name: 'Far section' }).click();
  };
  const farShown = page => bookPage(page).evaluate((doc, words) => {
    const { left, right, top, bottom } = doc.getBoundingClientRect();
    const paragraph = [...doc.querySelectorAll('p')].find(p => p.textContent.startsWith(words));
    return paragraph !== undefined && [...paragraph.getClientRects()].some(r => r.left >= left - 2 && r.right <= right + 2 && r.top < bottom && r.bottom > top);
  }, far);

  for (const { name, book: opened, steps, jump } of [
    { name: 'a link, after a search result, Home and two columns', book: short, steps: [search, home, two], jump: byLink },
    { name: 'a link, after a search result, two columns and Home', book: short, steps: [search, two, home], jump: byLink },
    { name: 'a link, after a search result and Home', book: short, steps: [search, home], jump: byLink },
    { name: 'a Contents entry, after a search result, Home and two columns', book: short, steps: [search, home, two], jump: byContents },
    { name: 'a link past a giant paragraph, after a search result, Home and two columns', book: giant, steps: [search, home, two], jump: byLink },
    { name: 'a link, after a search result and Home, while the layout for two columns is held', book: short, steps: [search, home, twoHeld], jump: byLink },
  ]) {
    test(`by ${name}, lands on it`, async ({ page }) => {
      const errors = await start(page);
      await page.clock.install();
      await readBook(page, opened);
      await expect(indicator(page)).toHaveText(/ of \d+ in chapter$/);
      await settled(page);
      for (const step of steps) await step(page);
      expect(await farShown(page), 'the place is not on the page the jump is made from').toBe(false);
      await jump(page);
      await page.clock.resume();
      await settled(page);
      await expect.poll(() => farShown(page)).toBe(true);
      expect(errors).toEqual([]);
    });
  }
});

// quire#1518: settled() ends by its events and by no limit of its own. The page's work is held open by the test, and once settled() is in the
// wait that work holds, the test calls over(): the limits of 30 s are over, those open then and any set later, and none before, so a test ends
// the limit of its own wait and not of the one before it. A limit is a timer of this process (not of the page, whose clock page.clock moves) set
// for what is left of its 30 s, so one of more than 20 s and up to 30 s is taken for a limit; every other timer, the test's own limit and the
// stall watch's among them, is as it was. No time is waited, so no machine's speed is in it
const limitOf30 = (delay) => delay > 20000 && delay <= 30000;
async function limitsAtHand(step) {
  const { setTimeout: set, clearTimeout: clear } = globalThis;
  const open = new Map();
  let ended = false;
  globalThis.setTimeout = new Proxy(set, { apply: (target, self, [callback, delay, ...rest]) => {
    const timer = target(callback, ended && limitOf30(delay) ? 0 : delay, ...rest);
    if (!ended && limitOf30(delay)) open.set(timer, () => callback(...rest));
    return timer;
  } });
  globalThis.clearTimeout = new Proxy(clear, { apply: (target, self, [timer]) => { open.delete(timer); return target(timer); } });
  const over = () => {
    ended = true;
    for (const [timer, end] of [...open]) { clear(timer); open.delete(timer); end(); }
  };
  try { return await step(over); } finally { globalThis.setTimeout = set; globalThis.clearTimeout = clear; }
}

// What each of settled()'s two waits is for, held open in the page: hold and release run there, waitedOn
// ends the limits (over) once settled() is in that wait, and is done with the work still open
const OPEN_WORK = [
  {
    name: 'a chain of short timers',
    hold: () => { const again = () => { window.openTimer = window.setTimeout(again, 100); }; again(); },
    waitedOn: (page, over) => { over(); return framesPassed(page, 10); },
    release: () => { window.clearTimeout(window.openTimer); },
  },
  {
    name: 'the frame after which the place is read again',
    hold: () => {
      window.heldFrames = [];
      window.drawnFrame = window.requestAnimationFrame;
      window.requestAnimationFrame = (callback) => window.heldFrames.push(callback);
    },
    waitedOn: async (page, over) => {
      await page.waitForFunction(() => window.heldFrames.length > 0, null, { timeout: 0, polling: 'raf' });
      over();
    },
    release: () => {
      window.requestAnimationFrame = window.drawnFrame;
      for (const callback of window.heldFrames) window.requestAnimationFrame(callback);
    },
  },
];

test.describe('the wait for the layout to hold still', () => {
  for (const { name, hold, waitedOn, release } of OPEN_WORK) test(`${name}, open for longer than 30 s, is waited for until it ends`, async ({ page }) => {
    // the test's own limit is far from the 20 s to 30 s that limitsAtHand ends
    test.setTimeout(240000);
    const errors = await start(page);
    await openTimed(page, book('Held Still', [plainChapter(60)]), expect.configure({ timeout: 240000 }));
    await settled(page);
    await page.evaluate(hold);
    const order = [];
    await limitsAtHand(async (over) => {
      const waiting = settled(page).then(() => { order.push('settled'); });
      // a wait that gives up while the work is open is thrown by the await below, after the release
      waiting.catch(() => {});
      try {
        await waitedOn(page, over);
        order.push('released');
      } finally { await page.evaluate(release); }
      await waiting;
    });
    expect(order, 'settled() ends after the work it waits for').toEqual(['released', 'settled']);
    expect(errors).toEqual([]);
  });
});
