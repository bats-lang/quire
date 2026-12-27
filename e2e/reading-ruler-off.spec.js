// The reading ruler stays off in a spec that did not ask for it, whatever specs run beside it (quire#1558). This file is in
// the group of stability-ruler.spec.js (tests/groups.json), which asks for the ruler: the two run in one Playwright run.

import { test, expect } from './fixtures.js';
import { start, readBook, chapters, openReadingSettings, readingSettings } from './helpers.js';

test('a book opened in the same run as stability-ruler.spec.js has the reading ruler off', async ({ page }) => {
  await start(page);
  await readBook(page, { title: 'No Ruler Asked', author: 'Ruler Tests', rawChapters: chapters(1, 5) });
  await openReadingSettings(page, 'Look');
  const ruler = readingSettings(page).getByRole('group', { name: 'Reading ruler', exact: true });
  await expect(ruler.getByRole('button', { name: 'Off', exact: true })).toHaveAttribute('aria-pressed', 'true');
  await expect(ruler.getByRole('button', { name: 'Lightbox', exact: true })).toHaveAttribute('aria-pressed', 'false');
});
