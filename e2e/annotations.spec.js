// Bookmarks, highlights and notes: made from the reader, listed, gone
// to, kept, and exported as Markdown.

import { test, expect, onAndroid } from './fixtures.js';
import { readFileSync } from 'node:fs';
import { reloadSettled, store, storeKeys, put } from './legacy-library.js';
import { TINY_PNG } from './make-epub.js';
import { book as madeBook } from './pathological-books.js';
import {
  start, readBook, place, showChrome, toLibrary, openBook, selectText, marks, chapters, dialog, epubFile, importFiles, rawMouse,
  control, selectionButton, selectionPick, reload, pagedBook, librarySearch, libraryShown, rawFile, pauseClock,
} from './helpers.js';

const panel = page => dialog(page, 'Annotations');
const note = page => dialog(page, 'Note');
const selection = page => page.getByRole('toolbar', { name: 'Selection' });
const star = page => page.getByRole('button', { name: 'Bookmark this page' });

async function openPanel(page) {
  await showChrome(page);
  await control(page, 'Annotations').click();
  await expect(panel(page)).toBeVisible();
}

async function writeNote(page, text) {
  await expect(note(page).getByRole('textbox', { name: 'Note' })).toBeVisible();
  await note(page).getByRole('textbox', { name: 'Note' }).fill(text);
  await note(page).getByRole('button', { name: 'Save' }).click();
}

const book = { title: 'Marked Up', author: 'Annotations Tests', rawChapters: chapters(2) };

test('a highlight is marked, kept, and listed with its note', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, book);
  await selectText(page, 0, 8);
  await expect(selection(page)).toBeVisible();
  await selectionButton(page, 'Highlight').click();
  await expect(selection(page)).toBeHidden();
  await expect.poll(() => marks(page)).toEqual({ size: 1, text: 'Para 1.0' });
  // a note on it
  await openPanel(page);
  await expect(panel(page)).toContainText('Para 1.0');
  await panel(page).getByRole('button', { name: 'Add note' }).click();
  await writeNote(page, 'A thought, with "quotes"');
  await expect(panel(page)).toContainText('A thought, with "quotes"');
  await panel(page).getByRole('button', { name: 'Close' }).click();
  // kept across a reload
  await toLibrary(page);
  await reload(page);
  await openBook(page, 'Marked Up');
  await expect.poll(() => marks(page)).toEqual({ size: 1, text: 'Para 1.0' });
  await openPanel(page);
  await expect(panel(page)).toContainText('A thought, with "quotes"');
  expect(errors).toEqual([]);
});

test('a note can be made straight from a selection', async ({ page }) => {
  await start(page);
  await readBook(page, book);
  await selectText(page, 5, 8);
  await selectionButton(page, 'Note').click();
  await writeNote(page, 'Straight away');
  await openPanel(page);
  await expect(panel(page)).toContainText('1.0');
  await expect(panel(page)).toContainText('Straight away');
});

test('an annotation in the list is gone to, and can be deleted', async ({ page }) => {
  await start(page);
  await readBook(page, book);
  await page.keyboard.press('End');
  await page.keyboard.press('ArrowRight');
  await expect.poll(async () => (await place(page)).ch).toBe(2);
  await selectText(page, 0, 8);
  await selectionButton(page, 'Highlight').click();
  await page.keyboard.press('Home');
  await page.keyboard.press('ArrowLeft');
  await expect.poll(async () => (await place(page)).ch).toBe(1);
  await openPanel(page);
  await panel(page).getByRole('button', { name: /Para 2\.0/ }).click();
  await expect.poll(async () => (await place(page)).ch).toBe(2);
  await expect.poll(() => marks(page)).toMatchObject({ size: 1 });
  await openPanel(page);
  // deleting asks nothing, and can be undone
  await panel(page).getByRole('button', { name: 'Delete' }).click();
  await expect(panel(page).getByRole('button', { name: 'Delete' })).toHaveCount(0);
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(panel(page).getByRole('button', { name: 'Delete' })).toHaveCount(1);
  await expect.poll(() => marks(page)).toMatchObject({ size: 1 });
  await panel(page).getByRole('button', { name: 'Delete' }).click();
  await expect(panel(page).getByRole('button', { name: 'Delete' })).toHaveCount(0);
  await expect(panel(page)).toContainText('No highlights yet');
  await expect.poll(() => marks(page)).toMatchObject({ size: 0 });
});

test('the export is Markdown with the book, its highlights and notes', async ({ page }) => {
  await start(page);
  await readBook(page, book);
  await selectText(page, 0, 8);
  await selectionButton(page, 'Note').click();
  await writeNote(page, 'Exported note');
  await openPanel(page);
  const download = page.waitForEvent('download');
  await panel(page).getByRole('button', { name: 'Export', exact: true }).click();
  const d = await download;
  expect(d.suggestedFilename()).toBe('quire-annotations.md');
  const md = readFileSync(await d.path(), 'utf8');
  expect(md).toMatch(/^# Marked Up\n## Annotations Tests\n/);
  expect(md).toContain('Para 1.0');
  expect(md).toContain('Exported note');
  // each quote says where it is from, as Kindle's notebook does
  expect(md).toMatch(/> Para 1\.0[^\n]*\n\n— Annotations Tests, \*Marked Up\*, Chapter 1\n\n\*\*Note:\*\* Exported note/);
});

// The next chapter's first page
async function nextChapter(page, chapter) {
  await page.keyboard.press('End');
  await page.keyboard.press('ArrowRight');
  await expect.poll(async () => (await place(page)).ch).toBe(chapter);
}

async function exportMarkdown(page) {
  await openPanel(page);
  const download = page.waitForEvent('download');
  await panel(page).getByRole('button', { name: 'Export', exact: true }).click();
  const md = readFileSync(await (await download).path(), 'utf8');
  await panel(page).getByRole('button', { name: 'Close' }).click();
  return md;
}

// The citation after the quote of quote
const citation = (md, quote) => {
  const found = md.match(new RegExp(`> ${quote.replace('.', '\\.')}\n\n(— [^\n]*)\n`));
  return found && found[1];
};

test('a highlight cites the print page it was made on, and one in a chapter without pages cites none', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, pagedBook('Paged Notes', 'Print Tests'));
  await nextChapter(page, 2);
  await page.keyboard.press('t');
  await expect(page.getByText(/^ · page \d+ in print$/)).toHaveText(' · page 4 in print');
  await selectText(page, 0, 8);
  await selectionButton(page, 'Highlight').click();
  await nextChapter(page, 3);
  await selectText(page, 0, 8);
  await selectionButton(page, 'Highlight').click();
  await expect.poll(() => marks(page)).toMatchObject({ size: 1, text: 'Para 3.0' });
  const md = await exportMarkdown(page);
  expect(citation(md, 'Para 2.0')).toMatch(/^— Print Tests, \*Paged Notes\*, [^\n]+, page 4$/);
  expect(citation(md, 'Para 3.0')).toMatch(/^— Print Tests, \*Paged Notes\*, /);
  expect(citation(md, 'Para 3.0')).not.toContain(', page');
  // kept across a reload
  await toLibrary(page);
  await reload(page);
  await openBook(page, 'Paged Notes');
  expect(citation(await exportMarkdown(page), 'Para 2.0')).toMatch(/, page 4$/);
  expect(errors).toEqual([]);
});

// Rewrites each annotations record stored as "QA4" (its kinds by name, dated, with
// deletions and print pages) as "QA1", the format before print pages;
// how many were rewritten
const storeAsQA1 = async page => {
  let rewritten = 0;
  for (const [key, bytes] of Object.entries(await store(page))) {
    if (bytes.length < 8 || String.fromCharCode(...bytes.slice(0, 4)) !== 'QA4\n') continue;
    const out = [81, 65, 49, 10];
    // past the deletions (a count, then 12 bytes each)
    let position = 8 + 12 * (bytes[4] + bytes[5] * 256);
    while (position < bytes.length) {
      // the kind's name, for its number then (keyword: stored choice)
      const numbersAt = position + 1 + bytes[position];
      const kind = ['bookmark', 'yellow', 'orange', 'underline'].indexOf(String.fromCharCode(...bytes.slice(position + 1, numbersAt)));
      const textLength = bytes[numbersAt + 32] + bytes[numbersAt + 33] * 256;
      const noteAt = numbersAt + 34 + textLength;
      const noteLength = bytes[noteAt] + bytes[noteAt + 1] * 256;
      const labelAt = noteAt + 2 + noteLength;
      // the eight numbers before when it changed, its text and note
      out.push(kind, 0, 0, 0, ...bytes.slice(numbersAt, numbersAt + 28), ...bytes.slice(numbersAt + 32, labelAt));
      position = labelAt + 1 + bytes[labelAt];
    }
    // under its key of then (keyword: named key)
    await put(page, key.replace('annotations/', 'a'), out);
    await put(page, key, null);
    rewritten++;
  }
  return rewritten;
};

test('annotations stored before print pages were kept (QA1) still load', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, pagedBook('Older Notes', 'Print Tests'));
  await nextChapter(page, 2);
  await selectText(page, 0, 8);
  await selectionButton(page, 'Note').click();
  await writeNote(page, 'Written before');
  await toLibrary(page);
  // the rewrite waits for the sync as the app opens to end (keyword: sync as the app opens, #782)
  await reloadSettled(page);
  await expect(libraryShown(page)).toBeVisible();
  expect(await storeAsQA1(page)).toBe(1);
  // the book opens after the sync as the app opens ends (keyword: sync as the app opens, #782)
  await reloadSettled(page);
  await openBook(page, 'Older Notes');
  await expect.poll(() => marks(page)).toEqual({ size: 1, text: 'Para 2.0' });
  const md = await exportMarkdown(page);
  expect(md).toContain('**Note:** Written before');
  // with no print page to cite
  expect(citation(md, 'Para 2.0')).toMatch(/^— Print Tests, \*Older Notes\*, [^\n]+$/);
  expect(citation(md, 'Para 2.0')).not.toContain(', page');
  // stored again, as now, it keeps loading
  await selectText(page, 9, 14);
  await selectionButton(page, 'Highlight').click();
  await toLibrary(page);
  await reload(page);
  await openBook(page, 'Older Notes');
  const again = await exportMarkdown(page);
  expect(citation(again, 'lorem')).toMatch(/, page 4$/);
  expect(citation(again, 'Para 2.0')).not.toContain(', page');
  expect(errors).toEqual([]);
});

// every mark set on the page, with the text of each range in it
const markSets = page => page.evaluate(() =>
  Object.fromEntries([...CSS.highlights].map(([name, h]) => [name, [...h].map(r => r.toString())])));

test('a highlight is yellow, orange or underlined: marked so, named in the list, filtered, and kept', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, book);
  await selectText(page, 0, 8);
  await selectionButton(page, 'Highlight').click();
  await selectText(page, 9, 14);
  await selectionPick(page, 'Orange');
  await selectText(page, 15, 20);
  await selectionPick(page, 'Underlined');
  const expected = { 'bats-mark-1': ['Para 1.0'], 'bats-mark-3': ['lorem'], 'bats-mark-4': ['ipsum'] };
  await expect.poll(() => markSets(page)).toEqual(expected);
  // each is named by its style in words, not by its colour alone
  await openPanel(page);
  const rows = panel(page).getByRole('button', { name: /^(Yellow|Orange|Underlined).+/ });
  await expect(rows).toHaveCount(3);
  await expect(rows.nth(0)).toContainText('Yellow');
  await expect(rows.nth(1)).toContainText('Orange');
  await expect(rows.nth(2)).toContainText('Underlined');
  // one style's are listed on their own
  const show = panel(page).getByRole('group', { name: 'Show' });
  await show.getByRole('button', { name: 'Orange' }).click();
  await expect(show.getByRole('button', { name: 'Orange' })).toHaveAttribute('aria-pressed', 'true');
  await expect(rows).toHaveCount(1);
  await expect(rows.first()).toContainText('lorem');
  await show.getByRole('button', { name: 'Underlined' }).click();
  await expect(rows).toHaveCount(1);
  await expect(rows.first()).toContainText('ipsum');
  await show.getByRole('button', { name: 'All' }).click();
  await expect(rows).toHaveCount(3);
  await panel(page).getByRole('button', { name: 'Close' }).click();
  // kept across a reload
  await toLibrary(page);
  await reload(page);
  await openBook(page, 'Marked Up');
  await expect.poll(() => markSets(page)).toEqual(expected);
  expect(errors).toEqual([]);
});

test('the export names a highlight\'s style, unless it is yellow', async ({ page }) => {
  await start(page);
  await readBook(page, book);
  await selectText(page, 0, 8);
  await selectionButton(page, 'Highlight').click();
  await selectText(page, 9, 14);
  await selectionPick(page, 'Orange');
  await selectText(page, 15, 20);
  await selectionPick(page, 'Underlined');
  await openPanel(page);
  const download = page.waitForEvent('download');
  await panel(page).getByRole('button', { name: 'Export', exact: true }).click();
  const md = readFileSync(await (await download).path(), 'utf8');
  expect(md).toMatch(/> Para 1\.0\n\n— /);
  expect(md).toMatch(/> lorem\n\n\*Orange highlight\*\n\n— /);
  expect(md).toMatch(/> ipsum\n\n\*Underlined\*\n\n— /);
});

test('a bookmark can have a note, which is listed and exported', async ({ page }) => {
  await start(page);
  await readBook(page, book);
  await page.keyboard.press('ArrowRight');
  await expect.poll(async () => (await place(page)).p).toBe(2);
  await page.keyboard.press('b');
  await showChrome(page);
  await control(page, 'Contents').click();
  await dialog(page, 'Contents').getByRole('tab', { name: 'Bookmarks' }).click();
  const list = dialog(page, 'Contents').getByRole('tabpanel', { name: 'Bookmarks' });
  await list.getByRole('button', { name: 'Add note' }).click();
  await writeNote(page, 'Come back here');
  await expect(list).toContainText('Come back here');
  await expect(list.getByRole('button', { name: 'Edit note' })).toBeVisible();
  await page.keyboard.press('Escape');
  await openPanel(page);
  const download = page.waitForEvent('download');
  await panel(page).getByRole('button', { name: 'Export', exact: true }).click();
  const md = readFileSync(await (await download).path(), 'utf8');
  expect(md).toMatch(/\*\*Bookmark:\*\* [^\n]+\n\n\*\*Note:\*\* Come back here/);
});

// The export gives each highlight and bookmark it writes its CFI (#903), one made a moment ago too: the annotations panel makes
// the CFIs not made yet from the chapter's text when it opens, and holds Export until they are made, so no reopen is needed
test('a highlight and a bookmark with a note made just now are exported with their CFIs (#903)', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, book);
  await selectText(page, 0, 8);
  await selectionButton(page, 'Highlight').click();
  await expect.poll(() => marks(page)).toEqual({ size: 1, text: 'Para 1.0' });
  await page.keyboard.press('ArrowRight');
  await expect.poll(async () => (await place(page)).p).toBe(2);
  await page.keyboard.press('b');
  await showChrome(page);
  await control(page, 'Contents').click();
  await dialog(page, 'Contents').getByRole('tab', { name: 'Bookmarks' }).click();
  const list = dialog(page, 'Contents').getByRole('tabpanel', { name: 'Bookmarks' });
  await list.getByRole('button', { name: 'Add note' }).click();
  await writeNote(page, 'Come back here');
  await expect(list).toContainText('Come back here');
  await page.keyboard.press('Escape');
  await openPanel(page);
  // Export is held while the CFIs are made, then pressed
  await expect(panel(page).getByRole('button', { name: 'Export', exact: true })).toHaveAttribute('aria-disabled', 'false');
  const download = page.waitForEvent('download');
  await panel(page).getByRole('button', { name: 'Export', exact: true }).click();
  const md = readFileSync(await (await download).path(), 'utf8');
  // the highlight: its start and its end; the bookmark, one place: its start alone, after its note
  expect(md).toMatch(/> Para 1\.0\n\n[^>]*?\*\*CFI:\*\* `epubcfi\(\/6\/\d+!\/[^`]+\)` to `epubcfi\(\/6\/\d+!\/[^`]+\)`\n/);
  expect(md).toMatch(/\*\*Note:\*\* Come back here\n\n\*\*CFI:\*\* `epubcfi\(\/6\/\d+!\/[^`]+\)`\n/);
  expect(md.match(/\*\*CFI:\*\* /g)).toHaveLength(2);
  expect(errors).toEqual([]);
});

// pseudo-random words from a fixed seed, so the chapter needs many deflate blocks, each a step of its take (as in
// inflate-responsive.spec.js)
const wordsChapter = bytes => {
  let seed = 20261218;
  const next = () => { seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0; return seed; };
  const word = () => Array.from({ length: 3 + (next() >>> 28) % 8 }, () => String.fromCharCode(97 + (next() >>> 24) % 26)).join('');
  const paragraphs = [];
  for (let size = 0; size < bytes;) {
    const text = Array.from({ length: 60 }, word).join(' ');
    paragraphs.push(`<p>${text}</p>`);
    size += text.length + 7;
  }
  return { body: '<h1>Held</h1>' + paragraphs.join('') };
};

// The panel's Export and Share are held while the CFIs are made, from the panel's opening, so a press exports inside itself
// (#903). A book closed while they are made, and another opened, has its own: the takes (the one a highlight starts as it is
// made, and the panel's) are for the annotations' session, which the close ends. They are held open, not timed: the chapter is
// about 1 MB of words (many deflate blocks, a step each, a timer between two), and the page's clock is paused before the
// highlight is made, so each take waits for a timer that runs only when the test lets it, and the book is closed meanwhile
test('a book closed while its annotations\' CFIs are made, and another opened, exports its own (#903)', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, madeBook('Cfi Held', [wordsChapter(1024 * 1024)]));
  // from here the page's timers run only when the test runs them
  await page.clock.install();
  await pauseClock(page);
  await selectText(page, 0, 8);
  await selectionButton(page, 'Highlight').click();
  await expect.poll(async () => (await marks(page)).size).toBe(1);
  await showChrome(page);
  const press = async locator => {
    const at = await locator.boundingBox();
    await rawMouse(page, 'click', at.x + at.width / 2, at.y + at.height / 2);
  };
  await press(control(page, 'Annotations'));
  const exportButton = panel(page).getByRole('button', { name: 'Export', exact: true });
  await expect(exportButton).toHaveAttribute('aria-disabled', 'true');
  // a press while held does nothing
  let downloads = 0;
  page.on('download', () => { downloads += 1; });
  await press(exportButton);
  await press(panel(page).getByRole('button', { name: 'Close' }));
  await press(page.getByRole('button', { name: 'Back to library' }));
  // the book is closed with its takes held: the page's timers run a task at a time, more than the takes' steps, and the takes,
  // ended by the close, make and store no CFI (a take that went on would store the book's under its f key)
  for (let task = 0; task < 200; task++) await page.clock.runFor(1);
  expect(await storeKeys(page, /^f[0-9a-f]{14}$/), 'the takes ended by the close stored no CFI').toEqual([]);
  await page.clock.resume();
  await importFiles(page, [epubFile({ title: 'Cfi Other', author: 'Annotations Tests', rawChapters: chapters(2) })], 2);
  await openBook(page, 'Cfi Other');
  await selectText(page, 9, 14);
  await selectionButton(page, 'Highlight').click();
  await expect.poll(() => marks(page)).toEqual({ size: 1, text: 'lorem' });
  await openPanel(page);
  await expect(exportButton).toHaveAttribute('aria-disabled', 'false');
  const otherDownload = page.waitForEvent('download');
  await exportButton.click();
  const other = readFileSync(await (await otherDownload).path(), 'utf8');
  expect(other).toMatch(/^# Cfi Other\n/);
  expect(other).toMatch(/> lorem\n\n[^>]*?\*\*CFI:\*\* `epubcfi\(/);
  expect(other).not.toContain('Para 1.0');
  expect(downloads, 'the press while held exported nothing').toBe(1);
  await panel(page).getByRole('button', { name: 'Close' }).click();
  await toLibrary(page);
  // the first book's take, ended by the close, is taken again when its panel opens
  await openBook(page, 'Cfi Held');
  await openPanel(page);
  await expect(exportButton).toHaveAttribute('aria-disabled', 'false');
  const heldDownload = page.waitForEvent('download');
  await exportButton.click();
  const held = readFileSync(await (await heldDownload).path(), 'utf8');
  expect(held).toMatch(/^# Cfi Held\n/);
  expect(held.match(/\*\*CFI:\*\* `epubcfi\(/g)).toHaveLength(1);
  expect(errors).toEqual([]);
});

test('the star bookmarks the page, lists it, and unbookmarks it', async ({ page }) => {
  await start(page);
  await readBook(page, book);
  await page.keyboard.press('ArrowRight');
  await expect.poll(async () => (await place(page)).p).toBe(2);
  await showChrome(page);
  await expect(star(page)).toHaveAttribute('aria-pressed', 'false');
  await star(page).click();
  await expect(star(page)).toHaveAttribute('aria-pressed', 'true');
  // not on another page
  await page.keyboard.press('ArrowRight');
  await showChrome(page);
  await expect(star(page)).toHaveAttribute('aria-pressed', 'false');
  // listed on the contents panel's bookmarks tab, and gone to from there
  await control(page, 'Contents').click();
  const tab = dialog(page, 'Contents').getByRole('tab', { name: 'Bookmarks' });
  await tab.click();
  await expect(tab).toHaveAttribute('aria-selected', 'true');
  const marked = dialog(page, 'Contents').getByRole('tabpanel', { name: 'Bookmarks' }).getByRole('button', { name: /Chapter 1/ });
  await expect(marked).toBeVisible();
  await marked.click();
  await expect.poll(async () => (await place(page)).p).toBe(2);
  // the b key takes it off again
  await page.keyboard.press('b');
  await showChrome(page);
  await expect(star(page)).toHaveAttribute('aria-pressed', 'false');
});

test('Copy puts the selected text on the clipboard', async ({ page, context }) => {
  await context.grantPermissions(['clipboard-read', 'clipboard-write']);
  await start(page);
  await readBook(page, book);
  await selectText(page, 0, 8);
  await selectionButton(page, 'Copy').click();
  await expect.poll(() => page.evaluate(() => navigator.clipboard.readText())).toBe('Para 1.0');
});

test('Look up opens the selection in a dictionary of the book\'s language, in a new tab', async ({ page }) => {
  await start(page);
  await readBook(page, { ...book, title: 'Livre', language: 'fr-CA' });
  await selectText(page, 0, 8);
  const toolbar = page.getByRole('toolbar', { name: 'Selection' });
  const look = toolbar.getByRole('link', { name: 'Look up online', exact: true });
  await expect(look).toHaveAttribute('href', 'https://fr.wiktionary.org/wiki/Special:Search?search=Para%201.0');
  await expect(look).toHaveAttribute('target', '_blank');
  await expect(look).toHaveAttribute('rel', /noopener/);
  // it follows the selection, and a book with no language is looked up in English
  await toLibrary(page);
  await readBook(page, { ...book, title: 'Plain', language: null });
  await selectText(page, 5, 8);
  await expect(look).toHaveAttribute('href', 'https://en.wiktionary.org/wiki/Special:Search?search=1.0');
});

test('a note that is cancelled leaves nothing behind', async ({ page }) => {
  await start(page);
  await readBook(page, book);
  await selectText(page, 0, 8);
  await selectionButton(page, 'Note').click();
  await note(page).getByRole('textbox', { name: 'Note' }).fill('Never mind');
  await note(page).getByRole('button', { name: 'Cancel' }).click();
  await expect(note(page)).toBeHidden();
  await expect.poll(() => marks(page)).toMatchObject({ size: 0 });
  await openPanel(page);
  await expect(panel(page)).toContainText('No highlights yet');
});

test('a bookmark is deleted from the bookmarks tab', async ({ page }) => {
  await start(page);
  await readBook(page, book);
  await page.keyboard.press('b');
  await showChrome(page);
  await expect(star(page)).toHaveAttribute('aria-pressed', 'true');
  await control(page, 'Contents').click();
  await dialog(page, 'Contents').getByRole('tab', { name: 'Bookmarks' }).click();
  const list = dialog(page, 'Contents').getByRole('tabpanel', { name: 'Bookmarks' });
  await list.getByRole('button', { name: 'Delete' }).click();
  await expect(list.getByRole('button', { name: 'Delete' })).toHaveCount(0);
  await page.keyboard.press('Escape');
  await showChrome(page);
  await expect(star(page)).toHaveAttribute('aria-pressed', 'false');
});

// Sharing (sharing.bats, on bridge's share atoms): here with a share
// sheet that keeps what it is given
async function fakeShare(page) {
  await page.addInitScript(() => {
    window.shared = [];
    navigator.canShare = d => !!d.files;
    navigator.share = async d => {
      const files = await Promise.all((d.files || []).map(async f => ({ name: f.name, type: f.type, text: await f.text() })));
      window.shared.push({ text: d.text, files });
    };
  });
}
const shared = page => page.evaluate(() => window.shared);

test('a selection is shared with its book, and the highlights and notes as the exported file', async ({ page }) => {
  await fakeShare(page);
  await start(page);
  await readBook(page, book);
  await selectText(page, 0, 8);
  await selectionButton(page, 'Share').click();
  await expect.poll(() => shared(page)).toEqual([{ text: '“Para 1.0”\n— Annotations Tests, Marked Up', files: [] }]);
  await selectText(page, 0, 8);
  await selectionButton(page, 'Note').click();
  await writeNote(page, 'Shared note');
  await openPanel(page);
  await panel(page).getByRole('button', { name: 'Share', exact: true }).click();
  await expect.poll(async () => (await shared(page)).length).toBe(2);
  const [file] = (await shared(page))[1].files;
  expect(file).toMatchObject({ name: 'quire-annotations.md', type: 'text/markdown' });
  expect(file.text).toMatch(/^# Marked Up\n## Annotations Tests\n/);
  expect(file.text).toMatch(/> Para 1\.0[^\n]*\n\n— Annotations Tests, \*Marked Up\*, Chapter 1\n\n\*\*Note:\*\* Shared note/);
});

test('where nothing can be shared, Share is not offered', async ({ page }, testInfo) => {
  test.skip(onAndroid(testInfo), "a browser's share sheet: the Android app shares through Capacitor's Share, which takes any file (the Android test below)");
  await page.addInitScript(() => { delete Navigator.prototype.share; delete navigator.share; });
  await start(page);
  await readBook(page, book);
  await selectText(page, 0, 8);
  await expect(selection(page).getByRole('button', { name: 'Share', exact: true })).toBeHidden();
  await openPanel(page);
  await expect(panel(page).getByRole('button', { name: 'Share', exact: true })).toBeHidden();
});

// A share sheet that takes text, and files only as canShare says
async function fakeShareOf(page, canShareFile) {
  await page.addInitScript(source => {
    window.shared = [];
    const canShareFile = eval(source);
    navigator.canShare = d => !!d.files && d.files.every(canShareFile);
    navigator.share = async d => {
      const files = await Promise.all((d.files || []).map(async f => ({ name: f.name, type: f.type, text: await f.text() })));
      window.shared.push({ title: d.title, text: d.text, files });
    };
  }, canShareFile.toString());
}

test('where files cannot be shared, the annotations are shared as their text', async ({ page }, testInfo) => {
  test.skip(onAndroid(testInfo), "a browser's share sheet: the Android app shares through Capacitor's Share, which takes any file (the Android test below)");
  await fakeShareOf(page, () => false);
  await start(page);
  await readBook(page, book);
  await selectText(page, 0, 8);
  await selectionButton(page, 'Highlight').click();
  await openPanel(page);
  await panel(page).getByRole('button', { name: 'Share', exact: true }).click();
  await expect.poll(async () => (await shared(page)).length).toBe(1);
  const [one] = await shared(page);
  expect(one.files).toEqual([]);
  expect(one.title).toBe('quire-annotations.md');
  expect(one.text).toMatch(/^# Marked Up\n## Annotations Tests\n/);
  expect(one.text).toMatch(/> Para 1\.0/);
});

test('a Markdown file the platform will not take as a file is shared as its text', async ({ page }, testInfo) => {
  test.skip(onAndroid(testInfo), "a browser's share sheet: the Android app shares through Capacitor's Share, which takes any file (the Android test below)");
  // files can be shared, but not this one (a text file can; Markdown cannot)
  await fakeShareOf(page, f => f.type !== 'text/markdown');
  await start(page);
  await readBook(page, book);
  await selectText(page, 0, 8);
  await selectionButton(page, 'Highlight').click();
  await openPanel(page);
  await panel(page).getByRole('button', { name: 'Share', exact: true }).click();
  await expect.poll(async () => (await shared(page)).length).toBe(1);
  const [one] = await shared(page);
  expect(one.files).toEqual([]);
  expect(one.title).toBe('quire-annotations.md');
  expect(one.text).toMatch(/^# Marked Up\n/);
});

// In the Android app, with no share sheet in the page: the annotations
// are written to the app's cache (Filesystem) and that file shared
// through Capacitor's Share, and a selection is shared as its text
test('in the Android app, the annotations are shared as a file through Share', async ({ page }, testInfo) => {
  test.skip(!onAndroid(testInfo), "the Android app's Share (Capacitor, played by fixtures.js's androidApp)");
  await page.addInitScript(() => { delete Navigator.prototype.share; delete navigator.share; });
  await start(page);
  await readBook(page, book);
  const calls = plugin => page.evaluate(name => window.__android.calls.filter(c => c.plugin === name), plugin);
  await selectText(page, 0, 8);
  await selectionButton(page, 'Share').click();
  await expect.poll(async () => (await calls('Share')).length).toBe(1);
  expect((await calls('Share'))[0].options).toEqual({ text: '“Para 1.0”\n— Annotations Tests, Marked Up' });
  await selectText(page, 0, 8);
  await selectionButton(page, 'Highlight').click();
  await openPanel(page);
  await panel(page).getByRole('button', { name: 'Share', exact: true }).click();
  await expect.poll(async () => (await calls('Share')).length).toBe(2);
  const written = (await calls('Filesystem')).find(c => c.method === 'writeFile' && c.options.path === 'quire-annotations.md');
  expect(written.options.directory).toBe('CACHE');
  expect(Buffer.from(written.options.data, 'base64').toString()).toMatch(/^# Marked Up\n## Annotations Tests\n/);
  expect((await calls('Share'))[1].options).toEqual({ title: 'quire-annotations.md', files: ['file:///quire-annotations.md'] });
});

// A share that ends in a failure is said (sharing.bats, keyword
// share-text-answer, bridge's share_text_answer): the banner has the
// outcome as its code in the details; a closed sheet says nothing (#937)
async function failingShare(page, canShareFile, how) {
  await page.addInitScript(([source, how]) => {
    const canShareFile = eval(source);
    navigator.canShare = d => !!d.files && d.files.every(canShareFile);
    navigator.share = eval(how);
  }, [canShareFile.toString(), how]);
}

async function shareSelection(page) {
  await start(page);
  await readBook(page, book);
  await selectText(page, 0, 8);
  await selectionButton(page, 'Share').click();
}

async function expectShareSaid(page, code, error) {
  const banner = page.getByRole('alert');
  await expect(banner).toBeVisible();
  await expect(banner).toContainText('The text could not be shared.');
  await page.evaluate(() => navigator.clipboard.writeText(''));
  await banner.getByRole('button', { name: 'Copy details' }).click();
  await expect.poll(() => page.evaluate(() => navigator.clipboard.readText())).toContain('Call: share_text_answer');
  const copied = await page.evaluate(() => navigator.clipboard.readText());
  expect(copied).toContain(`Code: ${code}`);
  expect(copied).toContain(error);
}

for (const [name, how, code, error] of [
  ['the platform refuses it (NotAllowedError)', "async () => { throw new DOMException('no activation', 'NotAllowedError'); }", 'TextAnswerFailed', 'NotAllowedError'],
  ['it is rejected with another error', "async () => { throw new RangeError('share broke'); }", 'TextAnswerRejected', 'share broke'],
  ['the call throws', "() => { throw new Error('share threw'); }", 'TextAnswerThrown', 'share threw'],
]) {
  test(`a selection's share is said when ${name}`, async ({ page, context }, testInfo) => {
    test.skip(onAndroid(testInfo), "a browser's share sheet: the Android app shares through Capacitor's Share");
    await context.grantPermissions(['clipboard-read', 'clipboard-write']);
    await failingShare(page, () => false, how);
    await shareSelection(page);
    await expectShareSaid(page, code, error);
  });
}

test('the annotations shared as their text are said when the platform refuses them', async ({ page, context }, testInfo) => {
  test.skip(onAndroid(testInfo), "a browser's share sheet: the Android app shares through Capacitor's Share");
  await context.grantPermissions(['clipboard-read', 'clipboard-write']);
  await failingShare(page, () => false, "async () => { throw new DOMException('no activation', 'NotAllowedError'); }");
  await start(page);
  await readBook(page, book);
  await selectText(page, 0, 8);
  await selectionButton(page, 'Highlight').click();
  await openPanel(page);
  await panel(page).getByRole('button', { name: 'Share', exact: true }).click();
  await expect(page.getByRole('alert')).toBeVisible();
  // the panel covers the banner's buttons
  await page.keyboard.press('Escape');
  await expect(panel(page)).toBeHidden();
  await expectShareSaid(page, 'TextAnswerFailed', 'NotAllowedError');
});

test('a share sheet the reader closes says nothing', async ({ page }, testInfo) => {
  test.skip(onAndroid(testInfo), "a browser's share sheet: the Android app shares through Capacitor's Share");
  await page.addInitScript(() => {
    window.attempts = 0;
    navigator.canShare = d => !!d.files;
    navigator.share = async () => { window.attempts++; throw new DOMException('closed', 'AbortError'); };
  });
  await shareSelection(page);
  await expect.poll(() => page.evaluate(() => window.attempts)).toBe(1);
  await expect(page.getByRole('alert')).toBeHidden();
});

// Annotations another reading system made (#904): a Readium annotation set (github.com/readium/annotations) whose items name
// their chapter by its href and their place by an EPUB CFI, the steps of an EPUBCFISelector or a whole CFI in the form
// epub.js writes, imported from the annotations panel. Each that resolves is a highlight on its text in its chapter, in the
// style its body names; one whose steps point at nothing in this version is kept under "Not found in this version", with its
// quote and its note, never dropped
test('annotations another reading system made are imported: each CFI marks its text, the one that does not resolve is kept as not found (#904)', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, { title: 'Imported Marks', author: 'Annotations Tests', rawChapters: chapters(2) });
  const set = {
    '@context': 'http://www.w3.org/ns/anno.jsonld',
    id: 'urn:uuid:0d2b6c1e-7f3a-4c55-9a51-904000000001',
    type: 'AnnotationSet',
    about: { 'dc:title': 'Imported Marks', 'dc:format': 'application/epub+zip' },
    items: [
      // the Readium form: the chapter by its href, the steps after the spine item, an orange highlight with a note
      { type: 'Annotation', target: { source: 'chapter1.xhtml', selector: [{ type: 'EPUBCFISelector', value: '/4/4,/1:0,/1:8' }] },
        body: { type: 'TextualBody', value: 'From another reader', color: 'orange' } },
      // epub.js's form: a whole CFI, its spine step naming the second chapter
      { type: 'Annotation', target: { selector: [{ type: 'FragmentSelector', conformsTo: 'http://www.idpf.org/epub/linking/cfi/epub-cfi.html',
        value: 'epubcfi(/6/4!/4/4,/1:0,/1:8)' }] } },
      // steps this version has no element for: kept, with its quote and its note
      { type: 'Annotation', target: { source: 'chapter1.xhtml', selector: [
        { type: 'TextQuoteSelector', exact: 'A passage this version lost' }, { type: 'EPUBCFISelector', value: '/4/400,/1:0,/1:5' }] },
        body: { type: 'TextualBody', value: 'Kept all the same' } },
    ],
  };
  await openPanel(page);
  await panel(page).getByLabel('Import').setInputFiles(rawFile('marks.annotation', JSON.stringify(set)));
  // the orange one is on its text in the chapter shown
  await expect.poll(() => markSets(page)).toMatchObject({ 'bats-mark-3': ['Para 1.0'] });
  await expect(panel(page).getByRole('button', { name: /^Orange.*Para 1\.0/ })).toBeVisible();
  await expect(panel(page).getByRole('button', { name: /^Yellow.*Para 2\.0/ })).toBeVisible();
  await expect(panel(page)).toContainText('From another reader');
  // the one that does not resolve, listed as not found, with its quote and its note
  await expect(panel(page)).toContainText('Not found in this version');
  await expect(panel(page)).toContainText('A passage this version lost');
  await expect(panel(page)).toContainText('Kept all the same');
  // the second chapter's is on its own text there
  await panel(page).getByRole('button', { name: /Para 2\.0/ }).click();
  await expect.poll(async () => (await place(page)).ch).toBe(2);
  await expect.poll(() => markSets(page)).toMatchObject({ 'bats-mark-1': ['Para 2.0'] });
  expect(errors).toEqual([]);
});

// KOReader's book settings (#904): the sidecar metadata.epub.lua it keeps beside a book, a Lua table its frontend/dump.lua
// writes, whose annotations each carry the epubcfi crengine makes from the highlight's xpointers (ldomEPubCFI::toRangeString,
// which puts the common steps before the first comma). Each that resolves is a highlight in its style; one whose steps point
// at nothing in this version is kept under "Not found in this version"; a page bookmark, which has no epubcfi, is read by its xpointer (below)
test('KOReader\'s book settings are imported: each epubcfi marks its text, the one that does not resolve is kept as not found (#904)', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, { title: 'KOReader Marks', author: 'Annotations Tests', rawChapters: chapters(2) });
  const settings = [
    '-- we can read Lua syntax here!',
    'return {',
    '    ["annotations"] = {',
    '        [1] = {',
    '            ["chapter"] = "Chapter 1",',
    '            ["color"] = "orange",',
    '            ["datetime"] = "2025-11-02 09:14:31",',
    '            ["drawer"] = "lighten",',
    '            ["epubcfi"] = "epubcfi(/6/2!/4/4,/1:0,/1:8)",',
    '            ["note"] = "Said \\"here\\"\\',
    'on two lines",',
    '            ["page"] = "/body/DocFragment[1]/body/p[1]/text().0",',
    '            ["pageno"] = 1,',
    '            ["pos0"] = "/body/DocFragment[1]/body/p[1]/text().0",',
    '            ["pos1"] = "/body/DocFragment[1]/body/p[1]/text().8",',
    '            ["text"] = "Para 1.0",',
    '        },',
    '        [2] = {',
    '            ["chapter"] = "Chapter 2",',
    '            ["color"] = "red",',
    '            ["datetime"] = "2025-11-02 09:20:05",',
    '            ["drawer"] = "underscore",',
    '            ["epubcfi"] = "epubcfi(/6/4!/4,/4/1:0,/4/1:8)",',
    '            ["page"] = "/body/DocFragment[2]/body/p[1]/text().0",',
    '            ["pageno"] = 3,',
    '            ["pos0"] = "/body/DocFragment[2]/body/p[1]/text().0",',
    '            ["pos1"] = "/body/DocFragment[2]/body/p[1]/text().8",',
    '            ["text"] = "Para 2.0",',
    '        },',
    '        [3] = {',
    '            ["chapter"] = "Chapter 1",',
    '            ["color"] = "yellow",',
    '            ["datetime"] = "2025-11-02 09:31:47",',
    '            ["drawer"] = "lighten",',
    '            ["epubcfi"] = "epubcfi(/6/2!/4/400,/1:0,/1:5)",',
    '            ["note"] = "Kept from KOReader",',
    '            ["page"] = "/body/DocFragment[1]/body/p[200]/text().0",',
    '            ["pageno"] = 2,',
    '            ["pos0"] = "/body/DocFragment[1]/body/p[200]/text().0",',
    '            ["pos1"] = "/body/DocFragment[1]/body/p[200]/text().5",',
    '            ["text"] = "A passage KOReader kept",',
    '        },',
    '        [4] = {',
    '            ["chapter"] = "Chapter 2",',
    '            ["datetime"] = "2025-11-02 09:40:12",',
    '            ["page"] = "/body/DocFragment[2]/body/p[3]/text().0",',
    '            ["pageno"] = 4,',
    '            ["text"] = "in Chapter 2",',
    '        },',
    '    },',
    '    ["doc_path"] = "/mnt/onboard/KOReader Marks.epub",',
    '    ["summary"] = {',
    '        ["status"] = "reading",',
    '    },',
    '}',
    '',
  ].join('\n');
  await openPanel(page);
  await panel(page).getByLabel('Import').setInputFiles(rawFile('metadata.epub.lua', settings));
  // the orange one, with its note as Lua wrote it (its escapes read back), on its text in the chapter shown
  await expect.poll(() => markSets(page)).toMatchObject({ 'bats-mark-3': ['Para 1.0'] });
  await expect(panel(page).getByRole('button', { name: /^Orange.*Para 1\.0/ })).toBeVisible();
  await expect(panel(page)).toContainText('Said "here"');
  await expect(panel(page)).toContainText('on two lines');
  // the underscore one, in the second chapter
  await expect(panel(page).getByRole('button', { name: /^Underlined.*Para 2\.0/ })).toBeVisible();
  // the one that does not resolve, listed as not found, with its text and its note
  await expect(panel(page)).toContainText('Not found in this version');
  await expect(panel(page)).toContainText('A passage KOReader kept');
  await expect(panel(page)).toContainText('Kept from KOReader');
  await panel(page).getByRole('button', { name: /Para 2\.0/ }).click();
  await expect.poll(async () => (await place(page)).ch).toBe(2);
  await expect.poll(() => markSets(page)).toMatchObject({ 'bats-mark-4': ['Para 2.0'] });
  expect(errors).toEqual([]);
});

// KOReader's JSON export of a book (#1487; plugins/exporter.koplugin, target/json.lua and clip.lua): each entry has the xpointer
// of its start ("pn_xp") and its text, which says where it ends. The one whose element this version has not, the one whose text
// is not the text there, and those whose xpointer or text is too long to be read whole (over 512 bytes, over 16384) are kept
// under "Not found in this version"
test('KOReader\'s JSON export is imported: each xpointer and its text mark the text, those that do not resolve are kept as not found (#1487)', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, { title: 'KOReader Export', author: 'Annotations Tests', rawChapters: chapters(2) });
  const exported = {
    title: 'KOReader Export',
    author: 'Annotations Tests',
    entries: [
      { sort: 'highlight', page: 1, time: 1762074871, chapter: 'Chapter 1', drawer: 'lighten', color: 'orange', text: 'Para 1.0', note: 'From the export', pn_xp: '/body/DocFragment[1]/body/p[1]/text().0' },
      { sort: 'highlight', page: 3, time: 1762075205, chapter: 'Chapter 2', drawer: 'underscore', color: 'red', text: 'Para 2.0', pn_xp: '/body[1]/DocFragment[2]/body[1]/p[1]/text()[1].0' },
      { sort: 'highlight', page: 2, time: 1762075907, chapter: 'Chapter 1', drawer: 'lighten', color: 'yellow', text: 'A passage KOReader exported', note: 'Kept from the export', pn_xp: '/body/DocFragment[1]/body/p[200]/text().0' },
      { sort: 'highlight', page: 2, time: 1762075999, chapter: 'Chapter 1', drawer: 'lighten', color: 'yellow', text: 'Words of another edition', pn_xp: '/body/DocFragment[1]/body/p[2]/text().0' },
      { sort: 'highlight', page: 2, time: 1762076011, chapter: 'Chapter 1', drawer: 'lighten', color: 'yellow', text: 'Deep in the tree', pn_xp: `/body/DocFragment[1]/body${'/div[1]'.repeat(80)}/p[1]/text().0` },
      { sort: 'highlight', page: 2, time: 1762076023, chapter: 'Chapter 1', drawer: 'lighten', color: 'yellow', text: `A chapter marked whole${' and more of it'.repeat(1200)}`, pn_xp: '/body/DocFragment[1]/body/p[3]/text().0' },
    ],
    exported: true,
    file: '/mnt/onboard/KOReader Export.epub',
    number_of_pages: 4,
    created_on: 1762076000,
    version: 'json/1.0.0',
  };
  await openPanel(page);
  await panel(page).getByLabel('Import').setInputFiles(rawFile('KOReader Export.json', JSON.stringify(exported)));
  await expect.poll(() => markSets(page)).toMatchObject({ 'bats-mark-3': ['Para 1.0'] });
  await expect(panel(page).getByRole('button', { name: /^Orange.*Para 1\.0/ })).toBeVisible();
  await expect(panel(page)).toContainText('From the export');
  await expect(panel(page).getByRole('button', { name: /^Underlined.*Para 2\.0/ })).toBeVisible();
  await expect(panel(page)).toContainText('Not found in this version');
  await expect(panel(page)).toContainText('A passage KOReader exported');
  await expect(panel(page)).toContainText('Kept from the export');
  await expect(panel(page)).toContainText('Words of another edition');
  await expect(panel(page)).toContainText('Deep in the tree');
  await expect(panel(page)).toContainText('A chapter marked whole and more of it');
  // none of them is marked in the chapter
  await expect.poll(() => markSets(page)).toEqual({ 'bats-mark-3': ['Para 1.0'] });
  await panel(page).getByRole('button', { name: /Para 2\.0/ }).click();
  await expect.poll(async () => (await place(page)).ch).toBe(2);
  await expect.poll(() => markSets(page)).toMatchObject({ 'bats-mark-4': ['Para 2.0'] });
  expect(errors).toEqual([]);
});

// KOReader's book settings with no epubcfi (#1487), as a KOReader from before it wrote them keeps them: a highlight's ends are its
// xpointers "pos0" and "pos1", a page bookmark's place its "page". One whose ends are in two chapters, and one whose text is not the
// text between its ends, are kept as not found and mark nothing
test('KOReader\'s book settings with no epubcfi are imported by their xpointers, the one that does not resolve is kept as not found (#1487)', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, { title: 'KOReader Xpointers', author: 'Annotations Tests', rawChapters: chapters(2) });
  const settings = [
    '-- we can read Lua syntax here!',
    'return {',
    '    ["annotations"] = {',
    '        [1] = {',
    '            ["chapter"] = "Chapter 1",',
    '            ["color"] = "orange",',
    '            ["datetime"] = "2024-11-02 09:14:31",',
    '            ["drawer"] = "lighten",',
    '            ["note"] = "From an older KOReader",',
    '            ["page"] = "/body/DocFragment[1]/body/p[1]/text().5",',
    '            ["pos0"] = "/body/DocFragment[1]/body/p[1]/text().5",',
    '            ["pos1"] = "/body/DocFragment[1]/body/p[1]/text().8",',
    '            ["text"] = "1.0",',
    '        },',
    '        [2] = {',
    '            ["chapter"] = "Chapter 1",',
    '            ["color"] = "yellow",',
    '            ["datetime"] = "2024-11-02 09:31:47",',
    '            ["drawer"] = "lighten",',
    '            ["note"] = "Kept from an older KOReader",',
    '            ["page"] = "/body/DocFragment[1]/body/p[200]/text().0",',
    '            ["pos0"] = "/body/DocFragment[1]/body/p[200]/text().0",',
    '            ["pos1"] = "/body/DocFragment[1]/body/p[200]/text().5",',
    '            ["text"] = "A passage it kept",',
    '        },',
    '        [3] = {',
    '            ["chapter"] = "Chapter 2",',
    '            ["datetime"] = "2024-11-02 09:40:12",',
    '            ["page"] = "/body/DocFragment[2]/body/p[1]/text().0",',
    '            ["text"] = "in Chapter 2",',
    '        },',
    '        [4] = {',
    '            ["chapter"] = "Chapter 1",',
    '            ["color"] = "yellow",',
    '            ["datetime"] = "2024-11-02 09:52:03",',
    '            ["drawer"] = "lighten",',
    '            ["page"] = "/body/DocFragment[1]/body/p[20]/text().0",',
    '            ["pos0"] = "/body/DocFragment[1]/body/p[20]/text().0",',
    '            ["pos1"] = "/body/DocFragment[2]/body/p[1]/text().8",',
    '            ["text"] = "From one chapter into the next",',
    '        },',
    '        [5] = {',
    '            ["chapter"] = "Chapter 1",',
    '            ["color"] = "yellow",',
    '            ["datetime"] = "2024-11-02 10:05:44",',
    '            ["drawer"] = "lighten",',
    '            ["page"] = "/body/DocFragment[1]/body/p[2]/text().0",',
    '            ["pos0"] = "/body/DocFragment[1]/body/p[2]/text().0",',
    '            ["pos1"] = "/body/DocFragment[1]/body/p[2]/text().8",',
    '            ["text"] = "Words the ends do not hold",',
    '        },',
    '    },',
    '}',
    '',
  ].join('\n');
  await openPanel(page);
  await panel(page).getByLabel('Import').setInputFiles(rawFile('metadata.epub.lua', settings));
  await expect.poll(() => markSets(page)).toMatchObject({ 'bats-mark-3': ['1.0'] });
  await expect(panel(page).getByRole('button', { name: /^Orange.*1\.0/ })).toBeVisible();
  await expect(panel(page)).toContainText('From an older KOReader');
  await expect(panel(page)).toContainText('Not found in this version');
  await expect(panel(page)).toContainText('A passage it kept');
  await expect(panel(page)).toContainText('Kept from an older KOReader');
  await expect(panel(page)).toContainText('From one chapter into the next');
  await expect(panel(page)).toContainText('Words the ends do not hold');
  // neither they nor the one of the element this version has not is marked in the chapter
  await expect.poll(() => markSets(page)).toEqual({ 'bats-mark-3': ['1.0'] });
  await page.keyboard.press('Escape');
  await showChrome(page);
  await control(page, 'Contents').click();
  await dialog(page, 'Contents').getByRole('tab', { name: 'Bookmarks' }).click();
  await expect(dialog(page, 'Contents').getByRole('tabpanel', { name: 'Bookmarks' })).toContainText('in Chapter 2');
  expect(errors).toEqual([]);
});

// Files of KOReader's that Quire reads nothing from (#1487): its JSON export of several books at once, whose books are under
// "documents" (target/json.lua), and the settings a KOReader from before its "annotations" table kept, whose highlights are by page
for (const [what, file] of [
  ['an export of several books', () => rawFile('KOReader Library.json', JSON.stringify({
    created_on: 1762076000,
    version: 'json/1.0.0',
    documents: ['KOReader Shelf', 'Another Book'].map(title => ({
      title,
      author: 'Annotations Tests',
      entries: [{ sort: 'highlight', page: 1, time: 1762074871, chapter: 'Chapter 1', drawer: 'lighten', color: 'yellow', text: 'Para 1.0', pn_xp: '/body/DocFragment[1]/body/p[1]/text().0' }],
      exported: true,
      number_of_pages: 4,
    })),
  }))],
  ['settings with no annotations table', () => rawFile('metadata.epub.lua', [
    '-- we can read Lua syntax here!',
    'return {',
    '    ["highlight"] = {',
    '        [1] = {',
    '            [1] = {',
    '                ["drawer"] = "lighten",',
    '                ["pos0"] = "/body/DocFragment[1]/body/p[1]/text().0",',
    '                ["pos1"] = "/body/DocFragment[1]/body/p[1]/text().8",',
    '                ["text"] = "Para 1.0",',
    '            },',
    '        },',
    '    },',
    '}',
    '',
  ].join('\n'))],
]) {
  test(`a KOReader file Quire reads nothing from is said so: ${what} (#1487)`, async ({ page }) => {
    const errors = await start(page);
    await readBook(page, { title: 'KOReader Shelf', author: 'Annotations Tests', rawChapters: chapters(2) });
    await openPanel(page);
    await panel(page).getByLabel('Import').setInputFiles(file());
    await expect(dialog(page, 'Import annotations')).toContainText('This file holds no annotation that Quire can read.');
    await expect.poll(() => markSets(page)).toEqual({});
    expect(errors).toEqual([]);
  });
}

// What epub.js's reader keeps (#904): futurepress/epubjs-reader saves its settings as JSON (saveSettings), its "annotations"
// each {annotatedAt, anchor, body}, the anchor a CFI of a place (a note on it, a bookmark here), and its "bookmarks" CFIs of
// places; one of epub.js's own Annotations ({type, cfiRange, data}) is a highlight. Each that resolves is in its chapter; the
// one whose steps point at nothing in this version is kept under "Not found in this version" with its note
test('what epub.js\'s reader kept is imported: each CFI marks its place, the one that does not resolve is kept as not found (#904)', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, { title: 'Epub.js Marks', author: 'Annotations Tests', rawChapters: chapters(2) });
  const settings = {
    bookPath: '/books/Epub.js Marks.epub',
    restore: true,
    bookmarks: ['epubcfi(/6/4!/4/4/1:0)'],
    annotations: [
      { annotatedAt: '2025-11-02T09:14:31.000Z', anchor: 'epubcfi(/6/2!/4/4/1:0)', body: 'From the epub.js reader' },
      null,
      { annotatedAt: '2025-11-02T09:31:47.000Z', anchor: 'epubcfi(/6/2!/4/400/1:3)', body: 'Kept from epub.js' },
      { type: 'highlight', cfiRange: 'epubcfi(/6/4!/4/4,/1:0,/1:8)', data: {} },
    ],
    contained: false,
    bookKey: 'epubjsreader:0.3.93:localhost:/books/Epub.js Marks.epub',
    styles: { fontSize: '100%' },
    previousLocationCfi: 'epubcfi(/6/2!/4/2/1:0)',
  };
  await openPanel(page);
  await panel(page).getByLabel('Import').setInputFiles(rawFile('epubjs-reader.json', JSON.stringify(settings)));
  // the highlight, on its text in the second chapter
  await expect(panel(page).getByRole('button', { name: /^Yellow.*Para 2\.0/ })).toBeVisible();
  await page.keyboard.press('Escape');
  await showChrome(page);
  await control(page, 'Contents').click();
  await dialog(page, 'Contents').getByRole('tab', { name: 'Bookmarks' }).click();
  const list = dialog(page, 'Contents').getByRole('tabpanel', { name: 'Bookmarks' });
  // the note on a place, a bookmark with its note; the bookmark of the second chapter; the one that does not resolve, kept
  await expect(list).toContainText('From the epub.js reader');
  await expect(list).toContainText('Para 1.0');
  await expect(list).toContainText('Para 2.0');
  await expect(list).toContainText('Not found in this version');
  await expect(list).toContainText('Kept from epub.js');
  await expect(list).toContainText('epubcfi(/6/2!/4/400/1:3)');
  expect(errors).toEqual([]);
});

// A CFI over 1024 bytes is not read (cut short, it would name another place), so an annotation with no other place is not imported:
// a notice says how many are so, in each form of file (#1652). One with another place Quire reads (a FragmentSelector's CFI, KOReader's
// xpointers) is imported by that, and one of 1024 bytes is read
const cfiOfBytes = bytes => {
  const [before, after] = ['epubcfi(/6/2!/4/4', ',/1:0,/1:8)'];
  const steps = bytes - before.length - after.length;
  return `${before}${'/2'.repeat(Math.floor(steps / 2) - steps % 2)}${steps % 2 ? '/22' : ''}${after}`;
};
const TOO_LONG = cfiOfBytes(1025);
const readiumItem = (selector, body) => ({ type: 'Annotation', target: { selector }, body: { type: 'TextualBody', ...body } });
const fragment = value => ({ type: 'FragmentSelector', conformsTo: 'http://www.idpf.org/epub/linking/cfi/epub-cfi.html', value });
const readiumSet = items => JSON.stringify({ '@context': 'http://www.w3.org/ns/anno.jsonld', id: 'urn:uuid:0d2b6c1e-7f3a-4c55-9a51-165200000001', type: 'AnnotationSet', items });
const ONE_LOST = '1 annotation was not imported: its CFI, which says where in the book it is, is over 1024 bytes, the most that Quire reads.';
const TWO_LOST = '2 annotations were not imported: their CFIs, which say where in the book they are, are over 1024 bytes, the most that Quire reads.';
for (const { what, file, notice, marks, listed } of [
  {
    what: 'a Readium annotation set',
    file: rawFile('marks.annotation', readiumSet([
      readiumItem([fragment(TOO_LONG)], { value: 'Too far down' }),
      readiumItem([fragment('epubcfi(/6/2!/4/4,/1:0,/1:8)'), { type: 'EPUBCFISelector', value: TOO_LONG }], { color: 'orange' }),
      readiumItem([fragment(cfiOfBytes(1024))], { value: 'As long as can be' }),
    ])),
    notice: ONE_LOST,
    marks: { 'bats-mark-3': ['Para 1.0'] },
    listed: ['Not found in this version', 'As long as can be'],
  },
  {
    what: 'a Readium annotation set that holds nothing else',
    file: rawFile('marks.annotation', readiumSet([readiumItem(fragment(TOO_LONG), { value: 'Too far down' })])),
    notice: ONE_LOST,
    marks: {},
    listed: [],
  },
  {
    what: 'what epub.js\'s reader kept',
    file: rawFile('epubjs-reader.json', JSON.stringify({
      annotations: [
        { annotatedAt: '2025-11-02T09:14:31.000Z', anchor: TOO_LONG, body: 'Too far down' },
        { type: 'highlight', cfiRange: 'epubcfi(/6/2!/4/4,/1:0,/1:8)', data: {} },
      ],
      bookmarks: [TOO_LONG],
    })),
    notice: TWO_LOST,
    marks: { 'bats-mark-1': ['Para 1.0'] },
    listed: [],
  },
  {
    what: 'KOReader\'s book settings',
    file: rawFile('metadata.epub.lua', [
      'return {',
      '    ["annotations"] = {',
      `        [1] = { ["drawer"] = "lighten", ["epubcfi"] = "${TOO_LONG}", ["note"] = "Too far down", ["text"] = "Lost" },`,
      `        [2] = { ["color"] = "orange", ["drawer"] = "lighten", ["epubcfi"] = "${TOO_LONG}", ["text"] = "Para 1.0",`,
      '            ["pos0"] = "/body/DocFragment[1]/body/p[1]/text().0", ["pos1"] = "/body/DocFragment[1]/body/p[1]/text().8" },',
      '    },',
      '}',
      '',
    ].join('\n')),
    notice: ONE_LOST,
    marks: { 'bats-mark-3': ['Para 1.0'] },
    listed: [],
  },
]) {
  test(`an annotation whose CFI is over 1024 bytes is said not to be imported: ${what} (#1652)`, async ({ page }) => {
    expect([TOO_LONG, cfiOfBytes(1024)].map(cfi => cfi.length)).toEqual([1025, 1024]);
    const errors = await start(page);
    await readBook(page, { title: 'Long CFIs', author: 'Annotations Tests', rawChapters: chapters(2) });
    await openPanel(page);
    await panel(page).getByLabel('Import').setInputFiles(file);
    const said = dialog(page, 'Import annotations');
    await expect(said).toContainText(notice);
    await said.getByRole('button', { name: 'Done' }).click();
    await expect(said).toBeHidden();
    await expect.poll(() => markSets(page)).toEqual(marks);
    for (const text of listed) await expect(panel(page)).toContainText(text);
    await expect(panel(page)).not.toContainText('Too far down');
    expect(errors).toEqual([]);
  });
}

// The CFIs other systems' documents and tests give, read in a chapter shown (#1403): the EPUB CFI specification's own examples,
// those epub.js's tests assert for its chapter, and those KOReader's tests assert for its highlights. Each is imported from the
// annotations panel as the whole CFI its source writes. A range is a highlight, whose text is read from the page's marks; a place
// is a bookmark with a note, whose words are the chapter's from there. The export then writes each one's CFI anew, from the content
// node and offset it resolved to, so a place one unit away, or in the element beside, has another CFI
const cfiSet = marks => JSON.stringify({
  '@context': 'http://www.w3.org/ns/anno.jsonld',
  id: 'urn:uuid:0d2b6c1e-7f3a-4c55-9a51-140300000001',
  type: 'AnnotationSet',
  about: { 'dc:format': 'application/epub+zip' },
  items: marks.map(({ cfi, body }) => ({
    type: 'Annotation',
    target: { selector: [{ type: 'FragmentSelector', conformsTo: 'http://www.idpf.org/epub/linking/cfi/epub-cfi.html', value: cfi }] },
    body: { type: 'TextualBody', ...body },
  })),
});
const placeAt = cfi => ({ cfi, body: { value: 'A place' } });
const highlightAt = (cfi, body = {}) => ({ cfi, body });
const withoutSpace = text => text.replace(/\s+/g, '');
/** The texts marked in the chapter shown, by style, white space left out */
const markedTexts = async page => Object.fromEntries(Object.entries(await markSets(page)).map(([name, texts]) => [name, texts.map(withoutSpace)]));

/** The marks imported into the book and the chapter of the one listed as listed shown: what the export has of them, each
    highlight's CFIs and each bookmark's words and CFI */
async function cfisResolved(page, opts, marked, listed) {
  await readBook(page, { author: 'Annotations Tests', ...opts });
  await openPanel(page);
  await panel(page).getByLabel('Import').setInputFiles(rawFile('cfis.annotation', cfiSet(marked)));
  await panel(page).getByRole('button', { name: listed }).click();
  await expect.poll(async () => Object.values(await markSets(page)).flat().length).toBeGreaterThan(0);
  await openPanel(page);
  const exportButton = panel(page).getByRole('button', { name: 'Export', exact: true });
  await expect(exportButton).toHaveAttribute('aria-disabled', 'false');
  const download = page.waitForEvent('download');
  await exportButton.click();
  const md = readFileSync(await (await download).path(), 'utf8');
  expect(md, 'every CFI resolved').not.toContain('Not found in this version');
  const highlights = [...md.matchAll(/\*\*CFI:\*\* `([^`]+)` to `([^`]+)`/g)].map(([, from, to]) => [from, to]);
  const places = [...md.matchAll(/\*\*Bookmark:\*\* ([^\n]*)\n\n\*\*Note:\*\* A place\n\n\*\*CFI:\*\* `([^`]+)`\n/g)].map(([, words, cfi]) => [cfi, words]);
  return { highlights, places };
}

/** The bookmarks exported are those of expected, [CFI, the first of its words], in the book's order, and no other */
function expectPlaces(places, expected) {
  expect(places.map(([cfi]) => cfi)).toEqual(expected.map(([cfi]) => cfi));
  places.forEach(([cfi, words], k) => expect(words.startsWith(expected[k][1]), `${cfi} is at "${expected[k][1]}", not "${words}"`).toBe(true));
}

test('the CFIs of the specification\'s examples resolve to their text in the chapter shown (#1403)', async ({ page }) => {
  const errors = await start(page);
  // the content document the examples are read in (https://idpf.org/epub/linking/cfi/), its "…"
  // given words; it is the second item of the spine, and the seventh, which one example names
  const chapter = {
    bodyAttributes: 'id="body01"',
    body: '<p>One.</p>\n<p>Two.</p>\n<p>Three.</p>\n<p>Four.</p>\n<p id="para05">xxx<em>yyy</em>0123456789</p>\n<p>Six.</p>\n<p>Seven.</p>\n'
      + '<img id="svgimg" src="foo.png" alt="Eight"/>\n<p>Nine.</p>\n<p>Ten.</p>',
  };
  const other = k => ({ body: `<p>Item ${k} of the spine.</p>` });
  const para = 'epubcfi(/6/4[chap01ref]!/4[body01]/10[para05]';
  const { highlights, places } = await cfisResolved(page, {
    title: 'Specification Examples',
    rawChapters: [other(1), chapter, other(3), other(4), other(5), other(6), chapter],
    extraImages: [{ name: 'foo.png', data: TINY_PNG }],
  }, [
    // the specification's range
    highlightAt(`${para},/2/1:1,/3:4)`, { color: 'orange' }),
    // ranges whose ends are its examples of places: before xxx, before yyy, after yyy, after the digit 9
    highlightAt(`${para},/1:0,/2/1:0)`),
    highlightAt(`${para},/2/1:0,/2/1:3)`),
    highlightAt(`${para},/2/1:3,/3:10)`),
    placeAt(`${para}/3:10)`),
    placeAt('epubcfi(/6/4[chap01ref]!/4[body01]/16[svgimg])'),
    placeAt(`${para}/1:0)`),
    placeAt(`${para}/2/1:0)`),
    placeAt(`${para}/2/1:3)`),
    // the text around the place, and the side it belongs with
    placeAt(`${para}/2/1:3[yyy])`),
    placeAt(`${para}/1:3[xx,y])`),
    placeAt(`${para}/2/1:3[,y])`),
    placeAt(`${para}/2/1:3[;s=b])`),
    placeAt(`${para}/2/1:3[yyy;s=b])`),
    placeAt(`${para}/2[;s=b])`),
    // characters escaped in an assertion
    placeAt('epubcfi(/6/14[chap05ref]!/4[body01]/10/2/1:3[2^[1^]])'),
    placeAt('epubcfi(/6/4!/4/10/2/1:3[Ф-"spa ce"-99%-aa^[bb^]^^])'),
  ], /^Orange.*yy0123/);
  await expect.poll(() => markedTexts(page)).toMatchObject({ 'bats-mark-1': ['xxx', 'yyy', '0123456789'], 'bats-mark-3': ['yy0123'] });
  const made = 'epubcfi(/6/4!/4[body01]/10[para05]';
  expect(highlights).toEqual([
    [`${made}/1:0)`, `${made}/2/1:0)`],
    [`${made}/2/1:0)`, `${made}/2/1:3)`],
    [`${made}/2/1:1)`, `${made}/3:4)`],
    [`${made}/2/1:3)`, `${made}/3:10)`],
  ]);
  // the examples of one place are one bookmark
  expectPlaces(places, [
    [`${made}/1:0)`, 'xxxyyy0123456789 Six.'],
    [`${made}/1:3)`, 'yyy0123456789 Six.'],
    [`${made}/2)`, 'yyy0123456789 Six.'],
    [`${made}/2/1:0)`, 'yyy0123456789 Six.'],
    [`${made}/2/1:3)`, '0123456789 Six.'],
    [`${made}/3:10)`, 'Six. Seven.'],
    ['epubcfi(/6/4!/4[body01]/16[svgimg])', 'Nine. Ten.'],
    ['epubcfi(/6/14!/4[body01]/10[para05]/2/1:3)', '0123456789 Six.'],
  ]);
  expect(errors).toEqual([]);
});

test('the CFIs epub.js\'s tests assert for its chapter resolve to their text in the chapter shown (#1403)', async ({ page }) => {
  const errors = await start(page);
  // epub.js's own chapter and the CFIs of its test/epubcfi.js (where they come from: tests/cfi/fixtures/README.md)
  const source = readFileSync(new URL('../tests/cfi/fixtures/epubjs-chapter1.xhtml', import.meta.url), 'utf8');
  const [, body] = source.match(/<body>([^]*)<\/body>/);
  /** Where the text of the span id begins in the chapter */
  const textStart = id => body.indexOf(`id="${id}">`) + `id="${id}">`.length;
  const words = (id, from, length) => body.slice(textStart(id) + from, textStart(id) + from + length);
  const across = body.slice(textStart('c001p0004') + 6, textStart('c001p0007') + 27).replace(/<[^>]*>/g, '');
  const { highlights, places } = await cfisResolved(page, {
    title: 'Epub.js Chapter', rawChapters: [{ body: '<p>A title page.</p>' }, { body }],
  }, [
    highlightAt('epubcfi(/6/4[chap01ref]!/4/2,/10/2[c001p0004]/1:6,/16/2[c001p0007]/1:27)', { color: 'orange' }),
    highlightAt('epubcfi(/6/4[chap01ref]!/4/2/10/2[c001p0004],/1:0,/1:1)'),
    highlightAt('epubcfi(/6/4[chap01ref]!/4/2/4/2[c001s0001],/1:5,/1:41)', { highlight: 'underline' }),
    placeAt('epubcfi(/6/4[chap01ref]!/4/2/4/2[c001s0001]/1:41)'),
    placeAt('epubcfi(/6/4[chap01ref]!/4/2/10/2[c001p0004])'),
    placeAt('epubcfi(/6/4[chap01ref]!/4/2/10/2[c001p0004]/1)'),
    placeAt('epubcfi(/6/4[chap01ref]!/4/2/10/2[c001p0004]/1:6)'),
    placeAt('epubcfi(/6/4[chap01ref]!/4/2/32/2[c001p0017])'),
    placeAt('epubcfi(/6/4[chap01ref]!/4/2/32/2[c001p0017]/1)'),
    placeAt('epubcfi(/6/4[chap01ref]!/4/2/32/2[c001p0017]/1:43)'),
  ], /^Orange.*ok! here come/);
  expect(across).toMatch(/^ok! here come more crowds,[^]*\nNow, when I say that I am i$/);
  await expect.poll(() => markedTexts(page)).toMatchObject({
    'bats-mark-1': ['B'],
    'bats-mark-3': [withoutSpace(across)],
    'bats-mark-4': [withoutSpace(words('c001s0001', 5, 36))],
  });
  const first = 'epubcfi(/6/4!/4/2/4/2[c001s0001]';
  const fourth = 'epubcfi(/6/4!/4/2/10/2[c001p0004]';
  const last = 'epubcfi(/6/4!/4/2/32/2[c001p0017]';
  expect(highlights).toEqual([
    [`${first}/1:5)`, `${first}/1:41)`],
    [`${fourth}/1:0)`, `${fourth}/1:1)`],
    [`${fourth}/1:6)`, 'epubcfi(/6/4!/4/2/16/2[c001p0007]/1:27)'],
  ]);
  expectPlaces(places, [
    [`${first}/1:41)`, words('c001s0001', 41, 30)],
    [`${fourth})`, 'But look! here come more crowds'],
    [`${fourth}/1:0)`, 'But look! here come more crowds'],
    [`${fourth}/1:6)`, 'ok! here come more crowds'],
    [`${last})`, 'By reason of these things'],
    [`${last}/1:0)`, 'By reason of these things'],
    [`${last}/1:43)`, words('c001p0017', 43, 30)],
  ]);
  expect(errors).toEqual([]);
});

test('the CFIs KOReader\'s tests assert for its highlights resolve to their text in the chapter shown (#1403)', async ({ page }) => {
  const errors = await start(page);
  // KOReader's spec/unit/readerhighlight_spec.lua names its book, which is not copied (tests/cfi/fixtures/README.md): the fifth item
  // of the spine is shaped to have the steps its CFIs name, 41 quotations of which these have text of their own
  const before = count => 'abcdefghijklmnopqrstuvwxyz0123456789'.slice(0, count);
  const quoted = {
    37: `First,<b>bold</b>${before(28)}thy vow<i>italic</i>${before(25)}from here`,
    38: 'to here and on',
    40: 'The fortieth.',
    41: `${before(27)} and past it`,
  };
  const quotations = Array.from({ length: 41 }, (_, k) => `<blockquote><p>${quoted[k + 1] || `Quotation ${k + 1}.`}</p></blockquote>`);
  const section = 'epubcfi(/6/10!/4/2/2[section_77306]/4';
  const { highlights } = await cfisResolved(page, {
    title: 'KOReader Highlights',
    rawChapters: [1, 2, 3, 4].map(k => ({ body: `<p>Item ${k} of the spine.</p>` }))
      .concat({ body: `<div><div id="section_77306"><h1>Scene</h1><div>${quotations.join('')}</div></div></div>` }),
  }, [
    highlightAt(`${section}/74/2,/3:28,/3:31)`, { color: 'orange' }),
    highlightAt(`${section},/74/2/5:25,/76/2/1:7)`),
    highlightAt(`${section},/80/2/1:0,/82/2/1:27)`, { highlight: 'underline' }),
  ], /^Orange.*thy/);
  await expect.poll(() => markedTexts(page)).toMatchObject({
    'bats-mark-1': ['fromheretohere'],
    'bats-mark-3': ['thy'],
    'bats-mark-4': [`Thefortieth.${before(27)}`],
  });
  expect(highlights).toEqual([
    [`${section}/74/2/3:28)`, `${section}/74/2/3:31)`],
    [`${section}/74/2/5:25)`, `${section}/76/2/1:7)`],
    [`${section}/80/2/1:0)`, `${section}/82/2/1:27)`],
  ]);
  expect(errors).toEqual([]);
});
