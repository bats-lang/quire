// A styled reflowable book in every theme (quire#1131, keyword: book css): the
// book's own sheet shows where it is legible (Light and Sepia keep the colours the
// css package proved at 4.5:1; the dark themes take the theme's text colour), and in
// every theme each text is measured against the ground behind it, so a hard-coded
// black on white never reaches Night. The book is in book-css-books.js.

import { test, expect } from './fixtures.js';
import { start, readBook, bookPage } from './helpers.js';
import { styledBook, part, chooseTheme, styleOf, themeColour, contrastFaults } from './book-css-books.js';

const BOOK_RED = 'rgb(153, 0, 0)';
const BOOK_DARK_GREY = 'rgb(51, 51, 51)';
const FAINT_GREY = 'rgb(119, 119, 119)';
const named = ['rule', 'faint', 'dark', 'imp', 'big'];
const colourOf = async (page, selector) => (await styleOf(named.includes(selector) ? part(page, selector) : bookPage(page).locator(selector).first(), ['color'])).color;

for (const name of ['Light', 'Sepia', 'Dark', 'Grey', 'Night']) {
  test(`a styled book is legible in the ${name} theme, its own colours kept only where proved`, async ({ page }) => {
    const errors = await start(page);
    await readBook(page, styledBook(`Styled in ${name}`));
    await chooseTheme(page, name);
    // the book's sheet is applied (its rule on a border no setting overrides)
    await expect.poll(async () => (await styleOf(part(page, 'rule'), ['borderLeftWidth'])).borderLeftWidth).toBe('4px');
    const { faults, measured } = await contrastFaults(page);
    expect(measured, 'the text measured').toBeGreaterThan(5);
    expect(faults, `in the ${name} theme`).toEqual([]);
    if (name === 'Light' || name === 'Sepia') {
      expect(await colourOf(page, 'h1'), 'the book heading colour').toBe(BOOK_RED);
      expect(await colourOf(page, 'dark'), 'a legible grey').toBe(BOOK_DARK_GREY);
      expect(await colourOf(page, 'faint'), 'an illegible grey is dropped').not.toBe(FAINT_GREY);
    } else {
      const text = await themeColour(page);
      for (const selector of ['h1', 'dark', 'faint', 'imp', 'em', 'li']) {
        expect(await colourOf(page, selector), `${selector} in ${name}`).toBe(text);
      }
    }
    expect(errors).toEqual([]);
  });
}

test('changing the theme of a styled book follows at once, in both directions', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, styledBook('Styled Switch'));
  await chooseTheme(page, 'Light');
  await expect.poll(() => colourOf(page, 'h1')).toBe(BOOK_RED);
  await chooseTheme(page, 'Night');
  await expect.poll(async () => (await colourOf(page, 'h1')) === (await themeColour(page))).toBe(true);
  expect((await contrastFaults(page)).faults).toEqual([]);
  await chooseTheme(page, 'Light');
  await expect.poll(() => colourOf(page, 'h1')).toBe(BOOK_RED);
  expect((await contrastFaults(page)).faults).toEqual([]);
  expect(errors).toEqual([]);
});
