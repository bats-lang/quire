// Virtual Screen Reader (simulation) of the reader's controls and the nested
// Contents (#925, #692, #690). What a reader hears moving through the page:
// the order and the words, which axe (a11y.spec.js) and the aria snapshots
// (toc-levels.spec.js) do not say. It is a simulation: the phrases are the
// Virtual Screen Reader's, not NVDA's, VoiceOver's or TalkBack's
// (`.claude/rules/interface.md`, "The Virtual Screen Reader").

import { test, expect } from './fixtures.js';
import { start, readBook, showChrome, control, dialog, topBar, chapters } from './helpers.js';
import { tocLevelBooks } from './toc-levels-books.js';
import { spoken, announced } from './screen-reader.js';

// the phrases are the accessibility tree's, which the viewport does not change
test.beforeEach(({}, testInfo) => {
  test.skip(testInfo.project.name !== 'desktop', 'the accessibility tree does not depend on the project: once, in desktop, is enough');
});

const bottomBar = page => page.getByRole('toolbar', { name: 'Page controls' });

test('Virtual Screen Reader (simulation): the top bar says its controls, in order', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, { title: 'Spoken Top', author: 'Reader', rawChapters: chapters(2, 5) });
  await showChrome(page);
  const phrases = await spoken(topBar(page));
  expect(phrases[0]).toBe('navigation, Book');
  expect(announced(phrases, ['button']), phrases.join(' | ')).toEqual([
    'button, Back to library',
    'button, Bookmark this page, not pressed',
    'button, Search in book',
  ]);
  expect(errors).toEqual([]);
});

test('Virtual Screen Reader (simulation): the bottom bar says its controls, in order', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, { title: 'Spoken Bottom', author: 'Reader', rawChapters: chapters(2, 5) });
  await showChrome(page);
  const phrases = await spoken(bottomBar(page));
  expect(phrases[0]).toMatch(/^toolbar, Page controls/);
  // Next chapter (a book of more than one chapter) and Read aloud (a browser that
  // speaks) are shown only where there is something to do, so the walk of this
  // machine may or may not say them: the others are always there, in this order
  const conditional = /^button, (Next chapter|Previous chapter|Read aloud)/;
  expect(announced(phrases, ['button']).filter(p => !conditional.test(p)), phrases.join(' | ')).toEqual([
    'button, Previous page',
    'button, Next page',
    'button, Contents',
    'button, Reading settings',
    'button, Annotations',
  ]);
  // the place in the book is a slider and the page a status, each by its name
  expect(announced(phrases, ['slider']).map(p => p.split(',').slice(0, 2).join(','))).toEqual(['slider, Place in book']);
  expect(announced(phrases, ['status'])).toEqual(['status, Page']);
  expect(errors).toEqual([]);
});

test('Virtual Screen Reader (simulation): the nested Contents says each entry with its level and place', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, tocLevelBooks.fourLevels.opts);
  await showChrome(page);
  await control(page, 'Contents').click();
  const panel = dialog(page, 'Contents').getByRole('tabpanel', { name: 'Contents' });
  await expect(panel.getByRole('button')).toHaveCount(7);
  const phrases = await spoken(panel);
  expect(phrases[0]).toBe('tabpanel, Contents');
  // an entry is a list item at its depth (level), its place among its
  // siblings (position) and their number (set size), then its name and whether
  // it is the current one (the book opens at its first entry)
  expect(announced(phrases, ['listitem', 'button']), phrases.join(' | ')).toEqual([
    'listitem, level 1, position 1, set size 2',
    'button, Part One, current item',
    'listitem, level 2, position 1, set size 2',
    'button, Section A, not current item',
    'listitem, level 3, position 1, set size 1',
    'button, Subsection A1, not current item',
    'listitem, level 4, position 1, set size 1',
    'button, Detail A1a, not current item',
    'listitem, level 2, position 2, set size 2',
    'button, Section B, not current item',
    'listitem, level 1, position 2, set size 2',
    'button, Part Two, not current item',
    'listitem, level 2, position 1, set size 1',
    'button, Section C, not current item',
  ]);
  expect(errors).toEqual([]);
});
