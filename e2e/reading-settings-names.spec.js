// quire#863: the reading settings' Theme and Font rows say what each choice is.
// Every theme control shows its word, and its accessible name holds that word
// and is not only a colour ("Sepia theme"), the chosen theme is said in words,
// each font is set in its own font (Book in the book's), and no control of the two
// rows is left alone on a line or runs out of the sheet, at the default font
// scale and at 200% (quire#705), in portrait, landscape and at a narrow width.
// Keyword: reading-settings-names. The scale needs a mobile viewport
// (font-scale.js), so every project plays it as one.

import { test, expect } from './fixtures.js';
import { start, readBook, chapters, openReadingSettings, readingSettings, importFiles, epubFile, openBook, bookPage } from './helpers.js';
import { fontBooks } from './font-books.js';
import { scaledBy } from './font-scale.js';

test.use({ isMobile: true });

const THEMES = ['Auto', 'Light', 'Sepia', 'Dark', 'Night', 'Grey'];
// the words that name only a colour or a shade, which a theme's name must not be alone
const COLOURS = ['light', 'sepia', 'dark', 'night', 'grey', 'gray', 'black', 'white'];
/** A theme control's accessible name: Auto is its word, a swatch its word and "theme" */
const themeName = word => (word === 'Auto' ? 'Auto' : `${word} theme`);
// a font's name and the family its button is set in (the reader's own stacks)
const FONTS = [['Literata', 'Literata'], ['Inter', 'Inter'], ['Atkinson', '"Atkinson Hyperlegible"']];
const WINDOWS = [
  ['portrait', { width: 390, height: 844 }],
  ['landscape', { width: 844, height: 390 }],
  ['narrow', { width: 320, height: 640 }],
];

/** The buttons of a group as boxes, with the family and text they are set in */
function boxes(group) {
  return group.evaluate(element => {
    const sheet = element.closest('[role=dialog]').getBoundingClientRect();
    return [...element.querySelectorAll('button')].map(button => {
      const box = button.getBoundingClientRect();
      return {
        text: button.textContent.trim(), label: button.getAttribute('aria-label'),
        family: getComputedStyle(button).fontFamily,
        top: Math.round(box.top), left: box.left, right: box.right, width: box.width,
        inside: box.left >= sheet.left - 1 && box.right <= sheet.right + 1,
        wrapped: button.scrollWidth > button.clientWidth + 1,
      };
    });
  });
}

/** No button is the only one on its line */
function aloneOnALine(list) {
  const lines = new Map();
  for (const one of list) lines.set(one.top, (lines.get(one.top) || 0) + 1);
  return [...lines.entries()].filter(([, count]) => count < 2).map(([top]) => top);
}

for (const percent of [100, 200]) {
  for (const [shape, size] of WINDOWS) {
    test(`the theme and font choices are named, shown in their fonts and fit, at ${percent}% in ${shape}`, async ({ page }) => {
      await page.setViewportSize(size);
      await page.addInitScript(scaledBy(percent));
      await start(page);
      await readBook(page, { title: 'Names', author: 'Settings Tests', rawChapters: chapters(1, 3) });
      await openReadingSettings(page, 'Look');
      const dialog = readingSettings(page);
      const themes = dialog.getByRole('group', { name: 'Theme', exact: true });
      const fonts = dialog.getByRole('group', { name: 'Font', exact: true });
      await themes.scrollIntoViewIfNeeded();

      // every theme control: a visible word, held in its accessible name
      // (WCAG 2.5.3), and a name that is not only a colour
      const shown = await boxes(themes);
      expect(shown.map(one => one.text)).toEqual(THEMES);
      for (const word of THEMES) {
        await expect(themes.getByRole('button', { name: themeName(word), exact: true })).toHaveText(word);
      }
      const names = await themes.getByRole('button').evaluateAll(buttons => buttons.map(button => button.getAttribute('aria-label') || button.textContent.trim()));
      expect(names.filter((name, at) => !name.includes(THEMES[at])), 'names that do not hold the visible word').toEqual([]);
      expect(names.filter(name => COLOURS.includes(name.toLowerCase())), 'names that are only a colour').toEqual([]);
      // the swatches of fixed themes keep their sample
      expect(await themes.locator('button.themesw').count()).toBe(5);
      expect(aloneOnALine(shown), 'theme controls alone on a line').toEqual([]);
      expect(shown.filter(one => !one.inside || one.wrapped).map(one => one.text), 'theme controls outside the sheet or cut').toEqual([]);

      // the chosen theme says so in words, and follows the choice
      await expect(themes.getByRole('button', { name: 'Auto', exact: true })).toHaveAttribute('aria-pressed', 'true');
      await expect(dialog.locator('#theme-current')).toHaveText(/^Selected: Auto/);
      await themes.getByRole('button', { name: 'Sepia theme', exact: true }).click();
      await expect(dialog.locator('#theme-current')).toHaveText('Selected: Sepia');

      // each font is set in its own font; Book in the one the page takes
      // for Book (this book has no face of its own: the fallback)
      await fonts.scrollIntoViewIfNeeded();
      const faces = await boxes(fonts);
      expect(faces.map(one => one.text)).toEqual(['Literata', 'Inter', 'Atkinson', 'Book']);
      for (const [name, family] of FONTS) {
        const face = faces.find(one => one.text === name);
        expect(face.family.split(',')[0].trim(), `${name}'s own font`).toBe(family);
      }
      await fonts.getByRole('button', { name: 'Book', exact: true }).click();
      await expect(fonts.getByRole('button', { name: 'Book', exact: true })).toHaveAttribute('aria-pressed', 'true');
      const bookFamily = faces.find(one => one.text === 'Book').family;
      await expect.poll(() => bookPage(page).evaluate(element => getComputedStyle(element).fontFamily), "Book's own font, the page's for Book").toBe(bookFamily);
      expect(aloneOnALine(faces), 'font controls alone on a line').toEqual([]);
      expect(faces.filter(one => !one.inside || one.wrapped).map(one => one.text), 'font controls outside the sheet or cut').toEqual([]);
      expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true);
    });
  }
}

// A book with a face of its own: Book is set in that face (QuireBook, the
// family reader.bats's _font_style names), as the page is when Book is chosen
test('the Book choice is set in the book\'s own face when it has one', async ({ page }) => {
  await start(page);
  await importFiles(page, [epubFile(fontBooks.plain.opts)], 1);
  await openBook(page, fontBooks.plain.opts.title);
  await expect(bookPage(page).locator('p').first()).toBeVisible();
  await openReadingSettings(page, 'Look');
  const book = readingSettings(page).getByRole('group', { name: 'Font', exact: true }).getByRole('button', { name: 'Book', exact: true });
  await expect.poll(() => book.evaluate(button => getComputedStyle(button).fontFamily)).toBe('QuireBook, serif');
  await book.click();
  await expect.poll(() => bookPage(page).evaluate(element => getComputedStyle(element).fontFamily)).toBe('QuireBook, serif');
});
