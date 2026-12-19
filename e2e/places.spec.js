// Where a place is, in one wording and one scale (#383): a Contents row and
// an annotation's chapter say where in the book they start, the bar's label
// and the footer say the same "N% of book", and Delete is the quiet button
// of a row whose whole is a way to its place.

import { test, expect } from './fixtures.js';
import { start, readBook, place, indicator, showChrome, chapters, chapterBody, control, dialog, selectText, selectionButton, bookPage } from './helpers.js';

const book = { title: 'Where Things Are', author: 'Places Tests', rawChapters: chapters(3, 30) };
const contentsRows = page => dialog(page, 'Contents').getByRole('tabpanel', { name: 'Contents' }).locator('.tocline');
const percentOf = text => { const m = /(<1|\d+)%/.exec(text); return m ? (m[1] === '<1' ? 0 : +m[1]) : null; };

test('Contents says where each chapter starts, on the footer\'s scale', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, book);
  await showChrome(page);
  await control(page, 'Contents').click();
  const rows = contentsRows(page);
  await expect(rows).toHaveCount(3);
  const places = await rows.locator('.tocplace').allInnerTexts();
  expect(places).toHaveLength(3);
  for (const text of places) expect(text).toMatch(/^(0|<1|\d+)%$/);
  const numbers = places.map(percentOf);
  expect(numbers[0]).toBeLessThan(numbers[1]);
  expect(numbers[1]).toBeLessThan(numbers[2]);
  // the place beside a row does not take the row's name or its tap
  await rows.nth(1).locator('.tocplace').click({ force: true });
  await expect(dialog(page, 'Contents')).toBeHidden();
  await expect.poll(async () => (await place(page)).ch).toBe(2);
  // the same number, said as the bar says it and as the footer says it
  await showChrome(page);
  const bar = await page.locator('#scrubber-percent').innerText();
  expect(bar).toMatch(/% of book$/);
  expect(percentOf(bar)).toBe(numbers[1]);
  await page.keyboard.press('t');
  await expect(control(page, 'Next page')).toBeHidden();
  const footer = await page.locator('#footer-book').innerText();
  expect(footer).toMatch(/% of book$/);
  expect(percentOf(footer)).toBe(numbers[1]);
  expect(errors).toEqual([]);
});

test('annotations say where their chapter starts, go to it by the whole row, and Delete is quiet', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, book);
  await selectText(page, 0, 8);
  await selectionButton(page, 'Highlight').click();
  await showChrome(page);
  await control(page, 'Annotations').click();
  const panel = dialog(page, 'Annotations');
  await expect(panel).toBeVisible();
  // the chapter's heading says where it starts
  await expect(panel.locator('[id^=annot-place]')).toHaveText(/^ · (0|<1|\d+)%$/);
  // each style's filter shows its swatch beside its name
  for (const swatch of ['filter-yellow-swatch', 'filter-orange-swatch', 'filter-underlined-swatch']) {
    await expect(panel.locator('#' + swatch)).toBeVisible();
  }
  // Add note keeps its edge; Delete has none and is not the same colour
  const add = panel.getByRole('button', { name: 'Add note' });
  const remove = panel.getByRole('button', { name: 'Delete' });
  expect(await add.evaluate(e => getComputedStyle(e).borderTopWidth)).toBe('1px');
  expect(await remove.evaluate(e => getComputedStyle(e).borderTopWidth)).toBe('0px');
  // the row has a go-to cue at its end
  const cue = await panel.locator('.hgo').first().evaluate(e => getComputedStyle(e, '::after').content);
  expect(cue).toContain('›');
  // a tap on the row goes to the highlight
  await panel.locator('.hgo').first().click();
  await expect(panel).toBeHidden();
  expect(errors).toEqual([]);
});

test('a highlight says where in the book it is, not only where its chapter starts (#525)', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, book);
  // a highlight deep in the first chapter (its 25th paragraph of 30)
  await bookPage(page).locator('p').nth(24).evaluate(el => {
    const text = document.createTreeWalker(el, NodeFilter.SHOW_TEXT).nextNode();
    const range = document.createRange();
    range.setStart(text, 0);
    range.setEnd(text, 8);
    getSelection().removeAllRanges();
    getSelection().addRange(range);
  });
  await selectionButton(page, 'Highlight').click();
  await showChrome(page);
  await control(page, 'Annotations').click();
  const panel = dialog(page, 'Annotations');
  await expect(panel).toBeVisible();
  const own = panel.locator('[id^=highlight-place]');
  await expect(own).toHaveText(/^ · (0|<1|\d+)%$/);
  const heading = percentOf(await panel.locator('[id^=annot-place]').innerText());
  const within = percentOf(await own.innerText());
  // past the chapter's start, and still inside the first of three chapters
  expect(within).toBeGreaterThan(heading);
  expect(within).toBeLessThan(34);
  expect(errors).toEqual([]);
});

test('a place is read from the text it was checked in (quire#1508)', async ({ page }) => {
  await page.setContent('<p role="status" aria-label="Page">Chapter 1 · page 1 of 1 in chapter</p>');
  const locator = Object.getPrototypeOf(indicator(page));
  const read = locator.textContent;
  // the next chapter's first slice lands between a check and a read, its count after (keyword: render-slice)
  const shown = ['Chapter 2 · page 1 in chapter', 'Chapter 2 · page 1 of 32 in chapter'];
  locator.textContent = async function (...args) {
    if (shown.length) await this.evaluate((element, text) => { element.textContent = text; }, shown.shift());
    return read.apply(this, args);
  };
  try {
    expect(await place(page)).toEqual({ ch: 2, p: 1, t: 32 });
  } finally {
    locator.textContent = read;
  }
});

test('a turn into a chapter made in slices shows that chapter uncounted, never the chapter before it (quire#1508)', async ({ page }) => {
  // each text the indicator is given, with the chapter whose paragraphs the page holds at that moment (keyword: render-slice)
  await page.addInitScript(() => {
    window.__shown = [];
    new MutationObserver(() => {
      const status = [...document.querySelectorAll('[role="status"]')].find(e => e.getAttribute('aria-label') === 'Page');
      const text = status ? status.textContent.trim() : '';
      const held = /Para (\d+)\.\d+/.exec(document.body.textContent);
      const last = window.__shown[window.__shown.length - 1];
      if (text && (!last || last.text !== text)) window.__shown.push({ text, held: held ? +held[1] : 0 });
    }).observe(document, { subtree: true, childList: true, characterData: true });
  });
  await start(page);
  await readBook(page, { title: 'Turned Into Slices', author: 'Places Tests', rawChapters: [{ body: chapterBody(1, 1) }, { body: chapterBody(2, 400) }] });
  const before = await place(page);
  await page.keyboard.press('ArrowRight');
  await expect.poll(async () => (await place(page)).ch).not.toBe(before.ch);
  const shown = await page.evaluate(() => window.__shown);
  console.log(`the indicator's texts: ${shown.map(e => `${e.text} [page holds chapter ${e.held}]`).join(' | ')}`);
  const uncounted = shown.filter(e => !/ of \d+ in chapter$/.test(e.text));
  expect(uncounted.length).toBeGreaterThan(0);
  for (const e of uncounted) {
    expect(shown.slice(0, shown.indexOf(e)).filter(c => c.held === e.held && / of \d+ in chapter$/.test(c.text)), `a count of chapter ${e.held} shown before "${e.text}"`).toEqual([]);
    expect(e.held, `"${e.text}" shown while the page holds the chapter before the turn`).not.toBe(shown[0].held);
  }
});
