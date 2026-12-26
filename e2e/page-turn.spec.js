// The page turn, animated (#246): the page being left lies over the
// page and slides off, the incoming page beneath it, by a tap, a key, a
// button and a drag, on and back, into the next chapter too; a drag's
// page follows the finger. Where the system asks for less motion, a
// turn is instant. Every turn ends on the right page, in every project.
//
// The page being left is a copy of the page, shown only while the page
// turns: so while it turns, the page's text is there twice (the copy is
// hidden from assistive technology, and found here by its text alone).
//
// The turn on a long chapter is counted, as the paragraphs it adds to the document (quire#1456): the kept copy is shown
// and none is made, with the page's clock held for the case that does make one.

import { test, expect } from './fixtures.js';
import { styledLong } from './book-css-books.js';
import { start, readBook, importFiles, epubFile, openBook, indicator, place, bookPage, chapters, clickControl, rawMouse, clockNow, pauseClock, expectMoment, placeChanged, touchPath, straight } from './helpers.js';
import { watchWork, workDone } from './turn-work.js';
import { settled, turnTimes } from './pathological-steps.js';

const book = (title, rtl = false) => ({ title, author: 'Turn Tests', rawChapters: chapters(2, 20), rtl });

// Whether an element is seen (in the page's code below: not hidden, nor
// in a hidden box): the page's paragraphs always are, wherever its
// columns put them; the copy only while it lies over the page
// How many times the first paragraph's text is seen: the page's, and
// the copy's while the page turns away from it (the copy is kept, hidden,
// between turns)
const copies = (page, text = 'Para 1.0 ') => page.evaluate(([text]) => {
  const visible = (el) => el.checkVisibility({ visibilityProperty: true });
  return [...document.querySelectorAll('p')].filter(p => p.textContent.startsWith(text) && visible(p)).length;
}, [text]);

// Where the copy of the first paragraph is across the screen, frame by
// frame, until the copy is gone: how the page being left moves
// (waiting up to a second for it to come)
const slide = page => page.evaluate(() => new Promise((resolve) => {
  const visible = (el) => el.checkVisibility({ visibilityProperty: true });
  const seenAt = [];
  let waited = 0;
  const step = () => {
    const found = [...document.querySelectorAll('[aria-hidden="true"] p')]
      .find(p => p.textContent.startsWith('Para 1.0 ') && visible(p));
    if (found) seenAt.push(found.getBoundingClientRect().left);
    else if (seenAt.length > 0 || waited++ > 60) { resolve(seenAt); return; }
    requestAnimationFrame(step);
  };
  step();
}));

const sides = async (page) => {
  const box = await bookPage(page).boundingBox();
  return { y: box.y + box.height / 2, left: box.x + 10, right: box.x + box.width - 10, mid: box.x + box.width / 2 };
};

// A drag of touch pointer events, as the gestures recognizer gets them
const drag = (page, x0, x1, y, { cancel = false, id = 31 } = {}) =>
  touchPath(bookPage(page), straight(x0, x1, y), 16, { cancel, id });

// What a turn looked like: the page shown at its end, and whether the
// page being left was laid over it on the way (the copy seen in any
// frame of the turn, however short the turn)
async function turn(page, act) {
  await expect.poll(() => copies(page)).toBe(1);
  await page.evaluate(() => {
    const visible = (el) => el.checkVisibility({ visibilityProperty: true });
    window.turnLaid = false;
    window.turnWatching = true;
    const step = () => {
      if ([...document.querySelectorAll('[aria-hidden="true"] p')].some(visible)) window.turnLaid = true;
      if (window.turnWatching) requestAnimationFrame(step);
    };
    step();
  });
  await act();
  await expect.poll(() => copies(page)).toBe(1);
  const laid = await page.evaluate(() => { window.turnWatching = false; return window.turnLaid; });
  return { laid, at: (await place(page)).p };
}

test.describe('a page turn', () => {
  test('by a key, a tap and a button, on and back, slides the page being left off over the incoming one', async ({ page }) => {
    await start(page);
    await readBook(page, book('Keys and Taps'));
    const { y, left, right } = await sides(page);
    expect(await turn(page, () => page.keyboard.press('ArrowRight'))).toEqual({ laid: true, at: 2 });
    expect(await turn(page, () => page.keyboard.press('ArrowLeft'))).toEqual({ laid: true, at: 1 });
    expect(await turn(page, () => rawMouse(page, 'click', right, y))).toEqual({ laid: true, at: 2 });
    expect(await turn(page, () => rawMouse(page, 'click', left, y))).toEqual({ laid: true, at: 1 });
    expect(await turn(page, () => clickControl(page, 'Next page'))).toEqual({ laid: true, at: 2 });
    expect(await turn(page, () => clickControl(page, 'Previous page'))).toEqual({ laid: true, at: 1 });
  });

  test('on goes to the left, and back to the right, the page following its turn to its end', async ({ page }) => {
    await start(page);
    await readBook(page, book('Slides'));
    // on: the page being left (the first) goes off to the left
    const sliding = slide(page);
    await page.keyboard.press('ArrowRight');
    const on = await sliding;
    expect(on.length).toBeGreaterThan(2);
    for (let i = 1; i < on.length; i++) expect(on[i]).toBeLessThanOrEqual(on[i - 1]);
    expect(on[on.length - 1]).toBeLessThan(on[0]);
    await expect.poll(async () => (await place(page)).p).toBe(2);
    expect(await copies(page)).toBe(1);
  });

  test('right to left, a key turning on slides the page off to the right', async ({ page }) => {
    await start(page);
    await readBook(page, book('Leftward Slides', true));
    const sliding = slide(page);
    await page.keyboard.press('ArrowLeft');
    const on = await sliding;
    expect(on.length).toBeGreaterThan(2);
    expect(on[on.length - 1]).toBeGreaterThan(on[0]);
    await expect.poll(async () => (await place(page)).p).toBe(2);
  });

  test('turning on again as soon as the next chapter is shown, the page being left is the new chapter\'s', async ({ page }) => {
    await start(page);
    await readBook(page, book('At Once'));
    await page.keyboard.press('End');
    await expect.poll(async () => { const p = await place(page); return p.p === p.t; }).toBe(true);
    await expect.poll(() => copies(page)).toBe(1);
    await page.keyboard.press('ArrowRight');
    await expect.poll(async () => (await place(page)).ch, { intervals: [10] }).toBe(2);
    // at once, well within the moment before the kept copy is made again
    // (the turn into the chapter may still be sliding: the next key ends
    // it): which chapter the page being left shows, in every frame from
    // the key's on
    await page.evaluate(() => {
      window.turnSeen = new Set();
      window.turnWatching = true;
      const step = () => {
        for (const p of document.querySelectorAll('[aria-hidden="true"] p')) {
          if (p.checkVisibility({ visibilityProperty: true })) window.turnSeen.add(p.textContent.slice(0, 6));
        }
        if (window.turnWatching) requestAnimationFrame(step);
      };
      const onKey = () => { window.removeEventListener('keydown', onKey, true); requestAnimationFrame(step); };
      window.addEventListener('keydown', onKey, true);
    });
    await page.keyboard.press('ArrowRight');
    await expect.poll(async () => (await place(page)).p).toBe(2);
    await expect.poll(() => copies(page, 'Para 2.0 ')).toBe(1);
    const seenChapters = await page.evaluate(() => { window.turnWatching = false; return [...window.turnSeen]; });
    expect(seenChapters).toContain('Para 2');
    expect(seenChapters).not.toContain('Para 1');
  });

  test('into the next chapter and back, the page being left lies over the chapter coming in', async ({ page }) => {
    await start(page);
    await readBook(page, book('Chapters'));
    await page.keyboard.press('End');
    await expect.poll(async () => { const p = await place(page); return p.p === p.t; }).toBe(true);
    await expect.poll(() => copies(page)).toBe(1);
    await page.keyboard.press('ArrowRight');
    // the copy of chapter 1's last page, over chapter 2's first
    await expect.poll(async () => (await place(page)).ch).toBe(2);
    await expect.poll(() => copies(page)).toBe(0);
    expect((await place(page)).p).toBe(1);
    await page.keyboard.press('ArrowLeft');
    await expect.poll(async () => (await place(page)).ch).toBe(1);
    const back = await place(page);
    expect(back.p).toBe(back.t);
    await expect.poll(() => copies(page, 'Para 2.0 ')).toBe(0);
  });
});

// Less motion, as the system asks for it (Playwright's reducedMotion
// option is the context's; emulated here on the page itself)
const lessMotion = ({ page }) => page.emulateMedia({ reducedMotion: 'reduce' });

const watchAdded = (page) => watchWork(page, 'keydown');
const addedParagraphs = async (page) => (await workDone(page)).paragraphs;

test.describe('a page turn on a long chapter, as work', () => {
  test('a turn shows the kept copy and adds no paragraph, and one that makes the copy adds the page\'s text (quire#1456)', async ({ page }) => {
    await page.clock.install({ time: new Date('2026-06-01T12:00:00Z') });
    await start(page);
    await readBook(page, { title: 'A Long Chapter', author: 'Turn Tests', rawChapters: chapters(2, 900) });
    await expect.poll(() => page.locator('[aria-hidden="true"] p').count()).toBeGreaterThan(0);
    // the turns that show the kept copy, animated and instant, on and back: none adds a paragraph
    for (const motion of ['reduce', 'no-preference']) {
      await page.emulateMedia({ reducedMotion: motion });
      for (let i = 0; i < 4; i++) {
        await watchAdded(page);
        await page.keyboard.press(i % 2 ? 'ArrowLeft' : 'ArrowRight');
        expect(await addedParagraphs(page), `${motion}, turn ${i}`).toBe(0);
        await expect.poll(async () => (await place(page)).p).toBe(i % 2 ? 1 : 2);
        await expect.poll(() => copies(page)).toBe(1);
      }
    }
    // the count sees the cost: with the page's clock held, the layout goes stale (a resize) and the copy is not made
    // again before the turn, so the turn makes it
    await pauseClock(page);
    await page.evaluate(() => { window.resized = false; window.addEventListener('resize', () => { window.resized = true; }, { once: true }); });
    await page.setViewportSize({ ...page.viewportSize(), width: Math.floor(page.viewportSize().width / 2) });
    await expect.poll(() => page.evaluate(() => window.resized)).toBe(true);
    // the relayout waits 200 ms after the resize and makes the copy stale; the copy is made again 300 ms after that
    await page.clock.runFor(250);
    await watchAdded(page);
    await page.keyboard.press('ArrowRight');
    expect(await addedParagraphs(page)).toBeGreaterThan(100);
  });

  // The kept copy is of the whole chapter (quire#1503; keywords: turn work, render-slice): a copy made while the rest of the
  // chapter is still to come is stale when its last slice is in, and is made again a moment later, inside the next turn. The
  // slices after the first are held by the page's clock, paused before the book is opened; the clock is then run past the
  // moment a copy is made (300 ms) with one slice run and the rest held, as a slow runner's late slices are
  test('no copy is kept while the chapter is still being made, and the copy kept once it is whole adds no paragraph to a turn (quire#1503)', async ({ page }) => {
    await start(page);
    const opts = { title: 'A Chapter in Slices', author: 'Turn Tests', rawChapters: chapters(2, 900) };
    await importFiles(page, [epubFile(opts)], 1);
    await page.clock.install();
    await pauseClock(page);
    await openBook(page, opts.title, { asOpened: true });
    await expect(indicator(page), 'the count is held: the place alone, no total').toHaveText(/^Chapter 1\s· pages? 1 in chapter\s*$/);
    // each timer due fires once, and those it sets are left for later: the next slice is held
    await page.clock.fastForward(400);
    await expect(indicator(page), 'the slices are held').toHaveText(/^Chapter 1\s· pages? 1 in chapter\s*$/);
    expect(await page.locator('[aria-hidden="true"] p').count(), 'a copy of the chapter so far').toBe(0);
    await page.clock.resume();
    await expect.poll(() => page.locator('[aria-hidden="true"] p').count()).toBe(900);
    await page.emulateMedia({ reducedMotion: 'reduce' });
    await watchAdded(page);
    await page.keyboard.press('ArrowRight');
    expect(await addedParagraphs(page)).toBe(0);
    await expect.poll(async () => (await place(page)).p).toBe(2);
  });
});

// quire#1509, keyword: turn work: a watched step whose event never came is said, not read as the work of the step before it
test('a step whose event never came is said, not counted as the work of the step before it (quire#1509)', async ({ page }) => {
  await start(page);
  await readBook(page, book('A Step Not Taken'));
  await watchAdded(page);
  await page.keyboard.press('ArrowRight');
  await addedParagraphs(page);
  await watchWork(page, 'click');
  await expect(workDone(page)).rejects.toThrow(/the step's click never came/);
});

// quire#1509, keyword: turn work: a turn's first frame, which adds a paragraph here, comes only once it is asked for, so work read before that frame misses it
test('the work of a turn\'s first frame is counted in the turn (quire#1509)', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, book('First Frame'));
  await settled(page);
  await page.evaluate(() => {
    const frame = window.requestAnimationFrame.bind(window);
    let waiting = null;
    let first;
    window.requestAnimationFrame = (drawn) => waiting ? waiting.push(drawn) : frame(drawn);
    window.addEventListener('keydown', () => { waiting = [() => document.body.append(document.createElement('p'))]; }, true);
    Object.defineProperty(window, 'firstFrame', {
      set: (promise) => { first = promise; },
      get: () => { const held = waiting; waiting = null; for (const drawn of held) frame(drawn); return first; },
    });
  });
  const { work } = await turnTimes(page);
  expect(work).toEqual(Array.from({ length: 6 }, () => ({ paragraphs: 1, counts: 0 })));
  expect(errors).toEqual([]);
});

// The cost the styled first frame guards, as work done and not as time (quire#1455, #1128, #1131; keyword: book css): a rule
// for a pseudo-element (::first-line, ::first-letter) of every element of the book makes the restyle each time the kept copy
// is shown compute that pseudo-element's style for every element of the copy (3.5 ms in 1800 paragraphs, #1128). The work is
// counted in the page: the pseudo-element rules of the book's layout that are always on, times the elements of the book they
// apply to. A book whose sheet names neither has none (reader.bats writes the rule only for a book that names it). No clock
const pseudoWork = (page) => page.evaluate(() => {
  const layout = document.querySelector('[data-book-layout]')?.getAttribute('data-book-layout');
  const rules = [];
  const walk = (list) => {
    for (const rule of list) {
      if (rule.cssRules) walk(rule.cssRules);
      if (typeof rule.selectorText !== 'string') continue;
      for (const part of rule.selectorText.split(',')) {
        if (/::first-(line|letter)/.test(part) && part.includes(`[data-book-layout="${layout}"]`)) rules.push(part.trim());
      }
    }
  };
  for (const sheet of document.styleSheets) { try { walk(sheet.cssRules); } catch (e) { /* a sheet of another origin */ } }
  const elements = document.querySelectorAll('[data-book-element]').length;
  return { layout, rules, elements, work: rules.length * elements };
});

test.describe('a page turn on a long chapter of a styled book', () => {
  test('a styled book computes no pseudo-element style for every element when the kept copy is shown', { tag: '@serial' }, async ({ page }) => {
    await start(page);
    const opts = styledLong('A Long Styled Chapter', 2, 900);
    await readBook(page, { ...opts, author: 'Turn Tests' });
    await expect.poll(() => page.locator('[aria-hidden="true"] p').count()).toBeGreaterThan(0);
    // the turns that show the kept copy, animated and instant, on and back
    for (const motion of ['reduce', 'no-preference']) {
      await page.emulateMedia({ reducedMotion: motion });
      for (let i = 0; i < 4; i++) {
        await page.keyboard.press(i % 2 ? 'ArrowLeft' : 'ArrowRight');
        await expect.poll(async () => (await place(page)).p).toBe(i % 2 ? 1 : 2);
        await expect.poll(() => copies(page)).toBe(1);
      }
    }
    const counted = await pseudoWork(page);
    // the count sees the book (a chapter of layout 1, with its elements), so a zero is not for want of a look
    expect(counted.layout, JSON.stringify(counted)).toBe('1');
    expect(counted.elements, JSON.stringify(counted)).toBeGreaterThan(100);
    expect(counted.work, `pseudo-element rules always on: ${JSON.stringify(counted)}`).toBe(0);
  });
});

test.describe('with less motion', () => {
  test.beforeEach(lessMotion);

  test('a turn by a key, a tap or a button is instant: no page is laid over the page', async ({ page }) => {
    await start(page);
    await readBook(page, book('Still Keys'));
    const { y, left, right } = await sides(page);
    expect(await turn(page, () => page.keyboard.press('ArrowRight'))).toEqual({ laid: false, at: 2 });
    expect(await turn(page, () => page.keyboard.press('ArrowLeft'))).toEqual({ laid: false, at: 1 });
    expect(await turn(page, () => rawMouse(page, 'click', right, y))).toEqual({ laid: false, at: 2 });
    expect(await turn(page, () => rawMouse(page, 'click', left, y))).toEqual({ laid: false, at: 1 });
    expect(await turn(page, () => clickControl(page, 'Next page'))).toEqual({ laid: false, at: 2 });
    expect(await turn(page, () => clickControl(page, 'Previous page'))).toEqual({ laid: false, at: 1 });
  });
});

test.describe('on a touch screen', () => {
  test.use({ hasTouch: true });

  test('a drag turns on and back, the page being left following the finger, and a cancelled one goes back', async ({ page }) => {
    await start(page);
    await readBook(page, book('Dragged Turns'));
    const { y, mid } = await sides(page);
    // a flick to the left: on, from where the finger let go
    expect(await turn(page, () => drag(page, mid + 60, mid - 60, y))).toEqual({ laid: true, at: 2 });
    // to the right: back
    expect(await turn(page, () => drag(page, mid - 60, mid + 60, y))).toEqual({ laid: true, at: 1 });
    // cancelled by the system mid-drag: the page goes back
    expect((await turn(page, () => drag(page, mid + 100, mid - 100, y, { cancel: true }))).at).toBe(1);
  });

  test('held part way, the copy of the page is where the finger took it', async ({ page }) => {
    await start(page);
    await readBook(page, book('Held Turn'));
    const { y, mid } = await sides(page);
    const moved = await bookPage(page).evaluate(async (el, [mid, y]) => {
      const ev = (type, x) => el.dispatchEvent(new PointerEvent(type, {
        bubbles: true, pointerId: 33, pointerType: 'touch', isPrimary: true, clientX: x, clientY: y,
      }));
      const frame = () => new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)));
      const copy = () => [...document.querySelectorAll('[aria-hidden="true"] p')]
        .find(p => p.textContent.startsWith('Para 1.0 ') && p.checkVisibility({ visibilityProperty: true }));
      const page = [...el.querySelectorAll('p')].find(p => p.textContent.startsWith('Para 1.0 '));
      const rest = page.getBoundingClientRect().left;
      ev('pointerdown', mid + 60);
      for (const dx of [20, 40, 60]) { await frame(); ev('pointermove', mid + 60 - dx); }
      await frame(); await frame();
      const held = copy() ? copy().getBoundingClientRect().left : null;
      ev('pointercancel', mid);
      return [rest, held];
    }, [mid, y]);
    // dragged some 60 px to the left (the recognizer's slop taken off)
    expect(moved[1]).not.toBeNull();
    expect(moved[0] - moved[1]).toBeGreaterThan(30);
    await expect.poll(() => copies(page)).toBe(1);
    expect((await place(page)).p).toBe(1);
  });

  test.describe('with less motion', () => {
    test.beforeEach(lessMotion);

    test('a drag still turns on and back, and its page goes at once when let go', async ({ page }) => {
      await start(page);
      await readBook(page, book('Still Drags'));
      const { y, mid } = await sides(page);
      await drag(page, mid + 60, mid - 60, y);
      expect(await copies(page)).toBe(1);
      await expect.poll(async () => (await place(page)).p).toBe(2);
      await drag(page, mid - 60, mid + 60, y);
      expect(await copies(page)).toBe(1);
      await expect.poll(async () => (await place(page)).p).toBe(1);
    });
  });
});

// The book's edge (#860): a turn refused on the book's last page (on) or
// first page (back) shows a bar on the edge pushed against and says it in
// words (a status), by a key, a tap, a button and a swipe alike; the page
// does not move, and the edge goes by itself (EDGE_MS, 1.5 s, on the page's
// clock, #657). Under less motion it is the same: the bar has no motion.
const bookEdge = page => page.locator('#book-edge');
const edgeWords = (page, words) => page.getByRole('status').filter({ hasText: words });

// The book's last page (the last page of chapter 2), reached by the arrow
// that turns on, and its place
async function toLastPage(page, arrow = 'ArrowRight') {
  for (let i = 0; i < 60; i++) {
    const here = await place(page);
    if (here.ch === 2 && here.p === here.t) return here;
    await page.keyboard.press(arrow);
    await placeChanged(page, here);
  }
  throw new Error('no last page');
}

// The bar is in the page's margin, over no text: no rectangle of any text
// in the page meets the bar's (#860, the "covers no text" claim)
async function expectNoTextUnder(page) {
  const covered = await page.evaluate(() => {
    const bar = document.getElementById('book-edge').getBoundingClientRect();
    const walker = document.createTreeWalker(document.getElementById('page'), NodeFilter.SHOW_TEXT);
    const hits = [];
    let texts = 0;
    for (let node = walker.nextNode(); node; node = walker.nextNode()) {
      if (!node.nodeValue.trim()) continue;
      texts++;
      const range = document.createRange();
      range.selectNodeContents(node);
      for (const r of range.getClientRects()) {
        if (r.width > 0 && r.height > 0 && r.left < bar.right && r.right > bar.left && r.top < bar.bottom && r.bottom > bar.top) {
          hits.push(`${node.nodeValue.trim().slice(0, 20)} [${r.left},${r.top},${r.right},${r.bottom}]`);
        }
      }
    }
    return { texts, bar: [bar.left, bar.top, bar.right, bar.bottom], hits };
  });
  expect(covered.texts).toBeGreaterThan(0);
  expect(covered.hits, `text under the bar ${covered.bar}`).toEqual([]);
}

// The edge is up on the side, in words, and the page is where it was; then
// it goes by itself
async function expectEdge(page, here, { side, words, since }) {
  await expect(bookEdge(page)).toBeVisible();
  await expect(bookEdge(page)).toHaveClass(new RegExp(`edge-${side}`));
  await expectNoTextUnder(page);
  await expect(edgeWords(page, words)).toBeVisible();
  expect(await place(page)).toEqual(here);
  await expectMoment(page, bookEdge(page), { since, ms: 1500, slack: 1000 });
  await expect(edgeWords(page, words)).toBeHidden();
}

const edgeBook = (title, rtl = false) => ({ title, author: 'Edge Tests', rawChapters: chapters(2, 6), rtl });

for (const motion of ['no-preference', 'reduce']) {
  test.describe(`a turn past the book's end, with ${motion === 'reduce' ? 'less' : 'the usual'} motion`, () => {
    test.beforeEach(async ({ page }) => {
      await page.clock.install({ time: new Date('2026-06-01T12:00:00Z') });
      await page.emulateMedia({ reducedMotion: motion });
    });

    test('a key, a tap and the button show the edge and keep the page', async ({ page }) => {
      await start(page);
      await readBook(page, edgeBook('Edge Keys'));
      const { y, left, right } = await sides(page);
      // the first page: back is refused, on the left
      const first = await place(page);
      let since = await clockNow(page);
      await page.keyboard.press('ArrowLeft');
      await expectEdge(page, first, { side: 'left', words: 'Start of the book', since });
      since = await clockNow(page);
      await rawMouse(page, 'click', left, y);
      await expectEdge(page, first, { side: 'left', words: 'Start of the book', since });
      // the last page: on is refused, on the right
      const last = await toLastPage(page);
      since = await clockNow(page);
      await page.keyboard.press('ArrowRight');
      await expectEdge(page, last, { side: 'right', words: 'End of the book', since });
      since = await clockNow(page);
      await rawMouse(page, 'click', right, y);
      await expectEdge(page, last, { side: 'right', words: 'End of the book', since });
      since = await clockNow(page);
      await clickControl(page, 'Next page');
      await expectEdge(page, last, { side: 'right', words: 'End of the book', since });
    });

    test('a repeated refusal leaves the edge up for the last one only, and it goes', async ({ page }) => {
      await start(page);
      await readBook(page, edgeBook('Edge Repeated'));
      const last = await toLastPage(page);
      await page.keyboard.press('ArrowRight');
      await expect(bookEdge(page)).toBeVisible();
      // a second refusal a second later: the first one's timeout runs at
      // 1.5 s and must not take this one's edge away
      await page.clock.runFor(1000);
      const again = await clockNow(page);
      await page.keyboard.press('ArrowRight');
      await page.clock.runFor(700);
      await expect(bookEdge(page)).toBeVisible();
      await expectMoment(page, bookEdge(page), { since: again, ms: 1500, slack: 1000 });
      expect(await place(page)).toEqual(last);
    });

    test('right to left the edges are the other way', async ({ page }) => {
      await start(page);
      await readBook(page, edgeBook('Edge Leftward', true));
      const first = await place(page);
      let since = await clockNow(page);
      await page.keyboard.press('ArrowRight');
      await expectEdge(page, first, { side: 'right', words: 'Start of the book', since });
      const last = await toLastPage(page, 'ArrowLeft');
      since = await clockNow(page);
      await page.keyboard.press('ArrowLeft');
      await expectEdge(page, last, { side: 'left', words: 'End of the book', since });
    });
  });

  test.describe(`a swipe past the book's end, with ${motion === 'reduce' ? 'less' : 'the usual'} motion`, () => {
    test.use({ hasTouch: true });
    test.beforeEach(async ({ page }) => {
      await page.clock.install({ time: new Date('2026-06-01T12:00:00Z') });
      await page.emulateMedia({ reducedMotion: motion });
    });

    test('a swipe on the last page and on the first show the edge and keep the page', async ({ page }) => {
      await start(page);
      await readBook(page, edgeBook('Edge Swipes'));
      const { y, mid } = await sides(page);
      const first = await place(page);
      let since = await clockNow(page);
      await drag(page, mid - 60, mid + 60, y);
      await expectEdge(page, first, { side: 'left', words: 'Start of the book', since });
      const last = await toLastPage(page);
      since = await clockNow(page);
      await drag(page, mid + 60, mid - 60, y);
      await expectEdge(page, last, { side: 'right', words: 'End of the book', since });
    });
  });
}
