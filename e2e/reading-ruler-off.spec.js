// The reading ruler is on in the books of the tests that ask for it (the option readingRuler of fixtures.js) and off in every
// other's, whatever specs run beside them (quire#1558). This file is in the group of stability-ruler.spec.js
// (tests/groups.json), which asks for the ruler: the two run in one Playwright run.

import { test, expect } from './fixtures.js';
import { start, readBook, chapters, openReadingSettings, readingSettings } from './helpers.js';

/** Opens a book, then the Look tab: the buttons of the reading ruler's styles */
async function rulerStyles(page) {
  await start(page);
  await readBook(page, { title: 'Ruler Or Not', author: 'Ruler Tests', rawChapters: chapters(1, 5) });
  await openReadingSettings(page, 'Look');
  const ruler = readingSettings(page).getByRole('group', { name: 'Reading ruler', exact: true });
  return name => ruler.getByRole('button', { name, exact: true });
}

test('a book opened in the same run as stability-ruler.spec.js has the reading ruler off', async ({ page }) => {
  const style = await rulerStyles(page);
  await expect(style('Off')).toHaveAttribute('aria-pressed', 'true');
  await expect(style('Lightbox')).toHaveAttribute('aria-pressed', 'false');
});

test.describe('with the ruler asked for', () => {
  test.use({ readingRuler: 'Lightbox' });

  test('a book is opened with the Lightbox ruler chosen', async ({ page }) => {
    const style = await rulerStyles(page);
    await expect(style('Lightbox')).toHaveAttribute('aria-pressed', 'true');
    await expect(style('Off')).toHaveAttribute('aria-pressed', 'false');
  });
});
