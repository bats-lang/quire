// The default math font (#867, keyword: math font): Android's system fonts
// have no OpenType MATH table, which Chromium needs to size large operators,
// stretch delimiters and place accents, so Quire bundles Latin Modern Math
// and names it for math in the reader's stylesheet, under the book's layer.
// The book is the real calculus book of e2e/calculus101-mathml-test.epub
// (made by Typst's exporter, which embeds no font).

import { fileURLToPath } from 'node:url';
import { test, expect } from './fixtures.js';
import { start, importFiles, openBook, cards, bookPage } from './helpers.js';

const calculus = fileURLToPath(new URL('./calculus101-mathml-test.epub', import.meta.url));
const FAMILY = 'Quire Math Default';

/** Imports the real book and opens it */
async function readCalculus(page) {
  const before = await cards(page).count();
  await importFiles(page, [calculus], before + 1);
  await openBook(page, 'Calculus 101');
}

/** Waits until the default math font is loaded: text in math asks for it, so its load is waited for as the page is */
const mathFontLoaded = page => page.evaluate(async family => {
  await document.fonts.load(`16px "${family}"`);
  await document.fonts.ready;
  return [...document.fonts].filter(face => face.family.replace(/["']/g, '') === family).map(face => face.status);
}, FAMILY);

test('with no font in the book, the default math font is loaded and is the font of math', async ({ page }) => {
  const errors = await start(page);
  await readCalculus(page);
  expect(await mathFontLoaded(page)).toEqual(['loaded']);
  const used = await bookPage(page).evaluate(root => getComputedStyle(root.querySelector('math')).fontFamily);
  expect(used.replace(/["']/g, '').split(',')[0].trim()).toBe(FAMILY);
  expect(await page.evaluate(family => document.fonts.check(`16px "${family}"`), FAMILY)).toBe(true);
  expect(errors).toEqual([]);
});

test('the display sum is taller than a line of the text around it', async ({ page }) => {
  const errors = await start(page);
  await readCalculus(page);
  await mathFontLoaded(page);
  const sizes = () => bookPage(page).evaluate(root => {
    const sum = root.querySelector('math[display=block] munderover > mo').getBoundingClientRect();
    // a line of the body text: one character of the first paragraph
    const text = document.createTreeWalker(root.querySelector('p'), NodeFilter.SHOW_TEXT).nextNode();
    const range = document.createRange();
    range.setStart(text, 0);
    range.setEnd(text, 1);
    return { sum: sum.height, line: range.getBoundingClientRect().height };
  });
  await expect.poll(async () => { const { sum, line } = await sizes(); return sum > line; }, { message: JSON.stringify(await sizes()) }).toBe(true);
  expect(errors).toEqual([]);
});

test('the brace of the cases equation spans both of its rows', async ({ page }) => {
  const errors = await start(page);
  await readCalculus(page);
  await mathFontLoaded(page);
  const boxes = () => bookPage(page).evaluate(root => {
    const table = [...root.querySelectorAll('mtable')].find(t => t.textContent.includes('otherwise'));
    const brace = table.previousElementSibling.getBoundingClientRect();
    const rows = [...table.children].filter(row => row.localName === 'mtr').map(row => row.getBoundingClientRect());
    return { brace: { top: brace.top, bottom: brace.bottom }, rows: rows.map(r => ({ top: r.top, bottom: r.bottom })) };
  });
  const found = await boxes();
  expect(found.rows.length, JSON.stringify(found)).toBe(2);
  expect(found.brace.top, JSON.stringify(found)).toBeLessThanOrEqual(found.rows[0].top + 1);
  expect(found.brace.bottom, JSON.stringify(found)).toBeGreaterThanOrEqual(found.rows[1].bottom - 1);
  expect(errors).toEqual([]);
});

test('the accent of the hat is over its letter, not to its left', async ({ page }) => {
  const errors = await start(page);
  await readCalculus(page);
  await mathFontLoaded(page);
  const found = await bookPage(page).evaluate(root => {
    const over = root.querySelector('mover[accent=true]');
    const letter = over.querySelector('mi').getBoundingClientRect();
    const accent = over.querySelector('mo').getBoundingClientRect();
    return { letter: { left: letter.left, right: letter.right }, accent: { left: accent.left, right: accent.right } };
  });
  const middle = (found.accent.left + found.accent.right) / 2;
  expect(middle, JSON.stringify(found)).toBeGreaterThanOrEqual(found.letter.left);
  expect(middle, JSON.stringify(found)).toBeLessThanOrEqual(found.letter.right);
  expect(errors).toEqual([]);
});
