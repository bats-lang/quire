// The default math font (#867, keyword: math font): Android's system fonts
// have no OpenType MATH table, which Chromium needs to size large operators,
// stretch delimiters and place accents, so Quire bundles Latin Modern Math
// and names it for math in the reader's stylesheet, under the book's layer.
// The book is the real calculus book of e2e/calculus101-mathml-test.epub
// (made by Typst's exporter, which embeds no font).

import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { test, expect } from './fixtures.js';
import { start, importFiles, epubFile, openBook, cards, bookPage } from './helpers.js';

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

test('the display sum is a larger variant than the same sum inline', async ({ page }) => {
  const errors = await start(page);
  await readCalculus(page);
  await mathFontLoaded(page);
  // Done-when 2 of quire#867 reads so since its correction (a display sum is not taller than a line of body text even in the control font:
  // 25px against a 28.8px line, the same sum inline 19px, and 16px and 16px with no MATH table).
  // Only a font with a MATH table has a larger variant of a sum for a display equation (math-style: normal);
  // without one, the display sum and a sum in a line of text are the same glyph at the same size.
  // The inline sum is made in the page, in the first paragraph, so it has the text's font size and the font of math.
  const sizes = () => bookPage(page).evaluate(root => {
    const ns = 'http://www.w3.org/1998/Math/MathML';
    const inline = document.createElementNS(ns, 'math');
    inline.append(document.createElementNS(ns, 'mo'));
    inline.firstChild.textContent = '\u2211';
    root.querySelector('p').append(inline);
    const sum = root.querySelector('math[display=block] munderover > mo');
    const sizes = { display: sum.getBoundingClientRect().height, inline: inline.firstChild.getBoundingClientRect().height };
    inline.remove();
    return sizes;
  });
  await expect.poll(async () => { const { display, inline } = await sizes(); return display > inline * 1.2; }, { message: JSON.stringify(await sizes()) }).toBe(true);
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
  // the whole box of the accent is within the box of its letter, not to its left (Done-when 4); a combining accent is a zero-width mark
  // over its letter, so its edges are the letter's own where the font places it, and the browser's rounding is half a pixel
  expect(found.accent.left, JSON.stringify(found)).toBeGreaterThanOrEqual(found.letter.left - 0.5);
  expect(found.accent.right, JSON.stringify(found)).toBeLessThanOrEqual(found.letter.right + 0.5);
  expect(errors).toEqual([]);
});

// Done-when 5: a book that embeds a math font and names it for math keeps it. The book's face is the
// bundled font's own file, embedded in a book of its own (its sheet is a rule for math and the face),
// so the layout is that of the control book. The css package writes a MathML type selector as its name
// (quire#1178), so the book's rule reaches dom's math element, in the layer over the default's.
const mathFile = readFileSync(new URL('../assets/fonts/latinmodern-math.otf', import.meta.url));
const embeddedMathBook = {
  title: 'Embedded Math Font', author: 'Math Font Tests',
  toc: [{ label: 'Math', href: 'chapter1.xhtml' }],
  extraFiles: [
    { name: 'math-face.otf', data: mathFile, mediaType: 'font/otf', store: true },
    { name: 'math-face.css', mediaType: 'text/css', data:
      '@font-face{font-family:"Latin Modern Math";src:url(math-face.otf)}\nmath{font-family:"Latin Modern Math",math}' },
  ],
  rawChapters: [{
    head: '<link rel="stylesheet" type="text/css" href="math-face.css"/>',
    body: '<h1>Math</h1>\n<p>The sum <math xmlns="http://www.w3.org/1998/Math/MathML"><mrow><mi>x</mi><mo>=</mo><mn>1</mn></mrow></math> is one.</p>',
  }],
};

test('a book that embeds its own math font keeps it over the default', async ({ page }) => {
  const errors = await start(page);
  await importFiles(page, [epubFile(embeddedMathBook)], 1);
  await openBook(page, embeddedMathBook.title);
  await expect(bookPage(page).locator('math')).toBeVisible();
  const used = await bookPage(page).evaluate(root => getComputedStyle(root.querySelector('math')).fontFamily);
  const first = used.replace(/["']/g, '').split(',')[0].trim();
  expect(first, used).not.toBe(FAMILY);
  // the face the rule names is the book's: a face of the page with that family, loaded from the book's file.
  // The reader adds a book's faces when it has read the sheet and the font bytes (after the chapter is shown), so
  // the face is waited for, and asked to load once it is there (math uses it, so it loads)
  await expect.poll(() => page.evaluate(async family => {
    await document.fonts.load(`16px "${family}"`);
    return [...document.fonts].filter(face => face.family.replace(/["']/g, '') === family).map(face => face.status);
  }, first), { message: used }).toEqual(['loaded']);
  expect(errors).toEqual([]);
});
