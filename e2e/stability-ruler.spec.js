// stability.spec.js with the reading ruler on (#566): the same tests, unchanged, each book opened with the Lightbox ruler chosen.
// The ruler is an option of this file's tests (fixtures.js, readingRuler), so no other spec of the run has it (quire#1558).
// This file and stability.spec.js are in different groups (tests/groups.json): Playwright refuses a run that has both, since
// one test file imports the other.
import { test, expect } from './fixtures.js'; // global-setup.js asks every spec for the stall watch: the tests are stability.spec.js's own
import { start, readBook, chapters, openReadingSettings, readingSettings } from './helpers.js';
import './stability.spec.js';

test.use({ readingRuler: 'Lightbox' });

test('the books of this spec are opened with the Lightbox ruler chosen', async ({ page }) => {
  await start(page);
  await readBook(page, { title: 'Ruler Asked', author: 'Ruler Tests', rawChapters: chapters(1, 5) });
  await openReadingSettings(page, 'Look');
  await expect(readingSettings(page).getByRole('group', { name: 'Reading ruler', exact: true })
    .getByRole('button', { name: 'Lightbox', exact: true })).toHaveAttribute('aria-pressed', 'true');
});
