// A book's `p::first-letter{color:#333}` in the dark themes (quire#1131, keyword: book
// first-letter): a pseudo-element is not matched by a colour set on its element, so the
// reader writes the colour override for ::first-letter when a sheet of the book names it,
// and #333 never lands on Night's ground. In Light the book's colour stays.

import { test, expect } from './fixtures.js';
import { start, readBook, bookPage } from './helpers.js';
import { sheetBook, chooseTheme, chapterNamed } from './book-css-books.js';

const filler = 'lorem ipsum dolor sit amet '.repeat(10);
const body = tag => `<h1>${tag}</h1>\n<p id="one">Initial one. ${filler}</p>\n<p id="two">Another start. ${filler}</p>`;
const book = title => sheetBook(title, 'p::first-letter{color:#333}', [body('First'), body('Second')]);

/** The colours of the first letter of the first paragraph, of the paragraph, and the ground behind it */
const letter = page => bookPage(page).locator('p').first().evaluate(p => {
  const rgba = s => { const m = s.match(/[\d.]+/g).map(Number); return { r: m[0], g: m[1], b: m[2], a: m.length > 3 ? m[3] : 1 }; };
  const lum = c => {
    const f = v => { v /= 255; return v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4; };
    return 0.2126 * f(c.r) + 0.7152 * f(c.g) + 0.0722 * f(c.b);
  };
  let ground = { r: 255, g: 255, b: 255, a: 1 };
  for (let el = p; el; el = el.parentElement) {
    const c = rgba(getComputedStyle(el).backgroundColor);
    if (c.a > 0.5) { ground = c; break; }
  }
  const first = getComputedStyle(p, '::first-letter').color;
  const fg = lum(rgba(first)), bg = lum(ground);
  return { first, text: getComputedStyle(p).color, ratio: (Math.max(fg, bg) + 0.05) / (Math.min(fg, bg) + 0.05) };
});

test('p::first-letter{color:#333} in Night shows the Night text colour', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, book('Night Initial'));
  // the book's rule is applied at all (in Light the first letter is the book's #333); without the book's sheet this fails
  await chooseTheme(page, 'Light');
  await expect.poll(async () => (await letter(page)).first, 'the book\'s first-letter rule is applied').toBe('rgb(51, 51, 51)');
  await chooseTheme(page, 'Night');
  await expect(page.locator('#bats-root')).toHaveClass(/th-night/);
  await expect.poll(async () => { const l = await letter(page); return l.first === l.text; }).toBe(true);
  const night = await letter(page);
  expect(night.first).not.toBe('rgb(51, 51, 51)');
  expect(night.ratio).toBeGreaterThanOrEqual(4.5);
  expect(errors).toEqual([]);
});

test('the first letter follows the theme: the book\'s colour in Light and Sepia, the theme\'s in the dark ones, in the next chapter too', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, book('Initials'));
  for (const name of ['Light', 'Sepia']) {
    await chooseTheme(page, name);
    await expect.poll(async () => (await letter(page)).first, `in ${name}`).toBe('rgb(51, 51, 51)');
  }
  for (const name of ['Dark', 'Grey', 'Night']) {
    await chooseTheme(page, name);
    await expect.poll(async () => { const l = await letter(page); return l.first === l.text; }, `in ${name}`).toBe(true);
    expect((await letter(page)).ratio, `in ${name}`).toBeGreaterThanOrEqual(4.5);
  }
  // the rule is written again for the next chapter, whose sheet names it too
  await chapterNamed(page, 'Chapter 2');
  await expect(bookPage(page).locator('h1')).toHaveText('Second');
  await expect.poll(async () => { const l = await letter(page); return l.first === l.text; }).toBe(true);
  expect((await letter(page)).ratio).toBeGreaterThanOrEqual(4.5);
  expect(errors).toEqual([]);
});
