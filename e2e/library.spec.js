// The library: importing, the cards, sorting, shelves, the book menu,
// search, and what survives a reload.

import { test, expect, onAndroid } from './fixtures.js';
import {
  collectionButton, showCollection, expectBannerSaysWhatToDo, start, epubFile, rawFile, importFiles, importInput, importEnded, card, cards, titles, openBook, toLibrary,
  chapters, dialog, menuItem, bookMenu, libraryMenu, librarySearch, bookPage,
  openSettings, colours, reload, place, pageShown,
  librarySettings, settingsButton, settingsScreen, continueReading,
  emptyImportInput, openSortMenu, sortMenu, chooseInSortMenu, sortMenuChecked,
  openShelf, shelfTitle, shelfBack, emptyTrash, emptyTrashDialog,
  rawMouse, quiet, pinLocalHour,
} from './helpers.js';
import { ioDone } from './relaunch.js';
import { held } from './budget-wait.js';
import { whileHeld } from './event-order.js';
import { holdLibraryRead, libraryReadHeld, importGoneAsFar, libraryReadLetGo } from './storage-stub.js';

test.describe.configure({ mode: 'parallel' }); // parallel-tests: each test takes a worker's turn, not each file (quire#1468)

const empty = /Import an EPUB file/;

/** A file handed to the app opens its book (#959): the reader shows it, and the library is back for the
    cards the test looks at */
async function handedBookOpened(page) {
  await pageShown(page);
  await toLibrary(page);
}

/** Leaves a shelf's screen by its back button: the library is shown */
async function leaveShelf(page) {
  await shelfBack(page).click();
  await expect(shelfTitle(page)).toBeHidden();
}

test('an empty library says how to start', async ({ page }) => {
  const errors = await start(page);
  await expect(page.getByText(empty)).toBeVisible();
  await expect(cards(page)).toHaveCount(0);
  expect(errors).toEqual([]);
});

// quire#375 (NN/g on empty states: communicate system status, provide
// learning cues, direct pathways for key tasks): a library with no book
// has nothing to search, sort or filter, so the bar keeps its name and
// menu, and the message offers what to do
test('an empty library hides search, sort and filters, and offers Import EPUB and Get free books', async ({ page }) => {
  const errors = await start(page);
  await expect(librarySearch(page)).toBeHidden();
  await expect(page.getByRole('button', { name: 'Sort and view' })).toBeHidden();
  await expect(page.getByRole('group', { name: 'Show' })).toBeHidden();
  // the empty region holds at least one visible button, and the message is a heading's worth of words
  const offers = page.locator('#library-empty-actions');
  await expect(offers).toBeVisible();
  expect(await offers.getByRole('button').count()).toBeGreaterThan(0);
  await expect(page.locator('#empty-import')).toBeVisible();
  await expect(page.locator('#empty-import')).toContainText('Import EPUB');
  await expect(offers.getByRole('button', { name: 'Get free books' })).toBeVisible();
  // the bar's own Import (the plus) is not shown beside it
  await expect(page.locator('#import-button')).toBeHidden();
  // Get free books opens the catalogues
  await offers.getByRole('button', { name: 'Get free books' }).click();
  await expect(dialog(page, 'Catalogues')).toBeVisible();
  await page.keyboard.press('Escape');
  await expect(dialog(page, 'Catalogues')).toBeHidden();
  // Import EPUB there imports, and then the tools and the bar's Import appear
  await emptyImportInput(page).setInputFiles([epubFile({ title: 'First Book', author: 'A' })]);
  await expect(card(page, 'First Book')).toHaveCount(1);
  await expect(offers).toBeHidden();
  await expect(librarySearch(page)).toBeVisible();
  await expect(page.getByRole('button', { name: 'Sort and view' })).toBeVisible();
  await expect(page.getByRole('group', { name: 'Show' })).toBeVisible();
  await expect(page.locator('#import-button')).toBeVisible();
  expect(errors).toEqual([]);
});

test('only a library with no book yet offers to import; a view that is empty for another reason does not', async ({ page }) => {
  await start(page);
  const offers = page.locator('#library-empty-actions');
  await expect(offers).toBeVisible();
  await importFiles(page, [epubFile({ title: 'Lone Book', author: 'A' })], 1);
  const show = page.getByRole('group', { name: 'Show' });
  // no match, no finished books, an empty shelf: said, with nothing to do there but change the view
  await librarySearch(page).fill('zzzz');
  await expect(page.getByText('No books match')).toBeVisible();
  await expect(offers).toBeHidden();
  await expect(librarySearch(page)).toBeVisible();
  await librarySearch(page).fill('');
  await show.getByRole('button', { name: 'Finished' }).click();
  await expect(page.getByText('No finished books')).toBeVisible();
  await expect(offers).toBeHidden();
  await expect(show).toBeVisible();
  await show.getByRole('button', { name: 'All' }).click();
  await openShelf(page, 'Hidden');
  await expect(page.getByText('No hidden books')).toBeVisible();
  await expect(offers).toBeHidden();
  await leaveShelf(page);
});

// quire#404: the bar is the name, Import, the sort and view menu and the
// overflow menu, in one row (Material 3's top app bar: a title and up to
// three actions); no selector of shelves, no chip for sort or import
test('the library bar is one row: the name, Import, Sort and view, More options', async ({ page }) => {
  await start(page);
  await importFiles(page, [epubFile({ title: 'Bar Book', author: 'A' })], 1);
  const bar = page.locator('#library-bar');
  const title = bar.getByRole('heading', { name: 'Quire' });
  const sortAndView = bar.getByRole('button', { name: 'Sort and view' });
  const more = bar.getByRole('button', { name: 'More options' });
  const plus = bar.locator('#import-button');
  for (const control of [title, sortAndView, more, plus]) await expect(control).toBeVisible();
  const mid = async l => { const b = await l.boundingBox(); return b.y + b.height / 2; };
  const row = await mid(title);
  for (const control of [sortAndView, more, plus]) expect(Math.abs((await mid(control)) - row)).toBeLessThan(8);
  // Import is an icon button named Import EPUB, one tap from the header (its input lies over it)
  await expect(plus.locator('input[type=file]')).toHaveAccessibleName('Import EPUB');
  const box = await plus.boundingBox();
  expect(box.width).toBeGreaterThanOrEqual(48);
  expect(box.height).toBeGreaterThanOrEqual(48);
  // no selector of shelves, no Sort chip: Hidden and Archived are in the overflow menu
  await expect(page.locator('#shelf-button')).toHaveCount(0);
  await expect(page.getByRole('button', { name: /^(Library|Hidden|Archived|Trash)$/ })).toHaveCount(0);
  await expect(page.getByRole('button', { name: /^Sort:/ })).toHaveCount(0);
  // the list and grid choice is not a pair of chips either
  await expect(page.getByRole('group', { name: 'View' })).toHaveCount(0);
  await libraryMenu(page);
  for (const name of ['Hidden', 'Archived', 'Trash']) await expect(menuItem(page, name)).toBeVisible();
  await page.keyboard.press('Escape');
  // the filters stay: All, Unread, Reading, Finished
  const show = page.getByRole('group', { name: 'Show' });
  for (const name of ['All', 'Unread', 'Reading', 'Finished']) await expect(show.getByRole('button', { name, exact: true })).toBeVisible();
});

// quire#376: chromeBeforeContent. The first book starts within 40% of the
// viewport (it was 27% at 412 px and 53% at 320 px with the bar in five rows)
test('the first book starts in the top 40% of the screen', async ({ page }) => {
  await start(page);
  await importFiles(page, [epubFile({ title: 'Near The Top', author: 'A' }), epubFile({ title: 'Second', author: 'B' })], 2);
  const top = (await cards(page).first().boundingBox()).y;
  const viewport = page.viewportSize().height;
  expect(top / viewport).toBeLessThanOrEqual(0.4);
});

test('imported books show their title and author, and survive a reload', async ({ page }) => {
  const errors = await start(page);
  await importFiles(page, [
    epubFile({ title: 'Alpha Book', author: 'Ann Author', coverImage: true }),
    epubFile({ title: 'Beta Book', author: 'Bob Writer' }),
  ], 2);
  await expect(card(page, 'Alpha Book')).toContainText('Ann Author');
  await expect(card(page, 'Beta Book')).toContainText('Bob Writer');
  await expect(page.getByText(empty)).toBeHidden();
  // the cover is shown from the book's image. It is decorative (alt=""),
  // the title being beside it, so it has no role to find it by: it is
  // the card's one image element
  await expect.poll(() => card(page, 'Alpha Book').locator('img').evaluate(i => i.complete && i.naturalWidth > 0)).toBe(true);
  await reload(page);
  await expect(cards(page)).toHaveCount(2);
  await expect(card(page, 'Beta Book')).toContainText('Bob Writer');
  expect(errors).toEqual([]);
});

test('the last book imported opens after a file that is not a book is refused', async ({ page }) => {
  await start(page);
  await importFiles(page, [epubFile({ title: 'Kept Book', author: 'A', rawChapters: chapters(2, 20, 'Kept') })], 1);
  await importInput(page).setInputFiles([rawFile('notes.epub', Buffer.from('this is not a zip file at all'))]);
  await expect(page.getByRole('alert')).toContainText('is not an EPUB');
  await openBook(page, 'Kept Book');
  await expect(bookPage(page)).toContainText('Kept 1.');
});

test('a file that is not an EPUB is refused with a message', async ({ page }, testInfo) => {
  await start(page);
  await importInput(page).setInputFiles([rawFile('notes.epub', Buffer.from('this is not a zip file at all'))]);
  const alert = page.getByRole('alert');
  await expect(alert).toBeVisible();
  await expect(alert).toContainText('so it could not be imported');
  await expectBannerSaysWhatToDo(page, testInfo);
  await expect(cards(page)).toHaveCount(0);
  await alert.getByRole('button', { name: 'Dismiss' }).click();
  await expect(alert).toBeHidden();
});

test('importing the same book again asks, and Skip keeps one copy', async ({ page }) => {
  await start(page);
  const f = epubFile({ title: 'Twice Told', author: 'Echo' });
  await importFiles(page, [f], 1);
  await importInput(page).setInputFiles([f]);
  const ask = dialog(page, 'Already in library');
  await expect(ask).toBeVisible();
  await ask.getByRole('button', { name: 'Skip' }).click();
  await expect(ask).toBeHidden();
  await expect(cards(page)).toHaveCount(1);
  // nothing is left saying the file is being read
  await expect(page.getByRole('status').filter({ hasText: 'Reading file' })).toBeHidden();
});

// quire#377 (Apple Books' Sort By menu offers the orders in one menu; Play
// Books keeps its sort in a menu): the orders are one menu with the current
// one checked, so any is two activations away (it was four taps to Series
// and four back)
test('the sort and view menu offers every order, checks the current one, and keeps it', async ({ page }) => {
  await start(page);
  await importFiles(page, [
    epubFile({ title: 'Mango', author: 'Zed' }),
    epubFile({ title: 'Apple', author: 'Yan' }),
    epubFile({ title: 'Kiwi', author: 'Abe' }),
  ], 3);
  await openSortMenu(page);
  const choices = sortMenu(page).getByRole('menuitemradio');
  expect(await choices.allTextContents()).toEqual(['Last opened', 'Title', 'Author', 'Date added', 'Series', 'List', 'Grid']);
  await page.keyboard.press('Escape');
  expect(await sortMenuChecked(page)).toEqual(['Last opened', 'List']);
  await chooseInSortMenu(page, 'Title');
  expect(await titles(page)).toEqual(['Apple', 'Kiwi', 'Mango']);
  expect(await sortMenuChecked(page)).toEqual(['Title', 'List']);
  await chooseInSortMenu(page, 'Author');
  expect(await titles(page)).toEqual(['Kiwi', 'Apple', 'Mango']);
  await reload(page);
  expect(await sortMenuChecked(page)).toEqual(['Author', 'List']);
  expect(await titles(page)).toEqual(['Kiwi', 'Apple', 'Mango']);
  // from any order to any other in two activations: the button and the choice
  await chooseInSortMenu(page, 'Last opened');
  expect(await sortMenuChecked(page)).toEqual(['Last opened', 'List']);
  // the menu is a menu: Escape closes it, and so does a click outside it
  await openSortMenu(page);
  await page.keyboard.press('Escape');
  await expect(sortMenu(page)).toBeHidden();
});

test('last opened comes first when sorting by last opened', async ({ page }) => {
  await start(page);
  await importFiles(page, [
    epubFile({ title: 'First In', author: 'A' }),
    epubFile({ title: 'Second In', author: 'B' }),
  ], 2);
  await openBook(page, 'First In');
  await toLibrary(page);
  expect((await titles(page))[0]).toBe('First In');
});

test('the search box filters by title and author', async ({ page }) => {
  await start(page);
  await importFiles(page, [
    epubFile({ title: 'Ocean Tales', author: 'Marina' }),
    epubFile({ title: 'Desert Songs', author: 'Sandy' }),
  ], 2);
  const q = librarySearch(page);
  await q.fill('ocean');
  await expect(cards(page)).toHaveCount(1);
  await expect(cards(page)).toContainText('Ocean Tales');
  await q.fill('sandy');
  await expect(cards(page)).toHaveCount(1);
  await expect(cards(page)).toContainText('Desert Songs');
  await q.fill('nothing like it');
  await expect(cards(page)).toHaveCount(0);
  await expect(page.getByText('No books match')).toBeVisible();
  await q.fill('');
  await expect(cards(page)).toHaveCount(2);
  // the clear button shows only while there is something to clear
  const clear = page.getByRole('button', { name: 'Clear search' });
  await expect(clear).toBeHidden();
  await librarySearch(page).fill('ocean');
  await expect(cards(page)).toHaveCount(1);
  await clear.click();
  await expect(cards(page)).toHaveCount(2);
  await expect(librarySearch(page)).toHaveValue('');
  await expect(librarySearch(page)).toBeFocused();
  await expect(clear).toBeHidden();
});

test('a hidden book moves to the hidden shelf and back', async ({ page }) => {
  await start(page);
  await importFiles(page, [epubFile({ title: 'Secret Diary', author: 'Me' }), epubFile({ title: 'Open Book', author: 'You' })], 2);
  await bookMenu(page, 'Secret Diary');
  await menuItem(page, 'Hide').click();
  await expect(cards(page)).toHaveCount(1);
  await expect(card(page, 'Secret Diary')).toHaveCount(0);
  // Hidden is a screen of its own, from the overflow menu, with a back button
  await openShelf(page, 'Hidden');
  await expect(librarySearch(page)).toBeHidden();
  await expect(page.getByRole('group', { name: 'Show' })).toBeHidden();
  await expect(cards(page)).toHaveCount(1);
  await bookMenu(page, 'Secret Diary');
  await menuItem(page, 'Unhide').click();
  await expect(cards(page)).toHaveCount(0);
  await expect(page.getByText('No hidden books')).toBeVisible();
  // back to the library: the unhidden book is there again
  await leaveShelf(page);
  await expect(cards(page)).toHaveCount(2);
  await expect(card(page, 'Secret Diary')).toHaveCount(1);
});

test('an archived book keeps its record, and is read again by importing it', async ({ page }) => {
  await start(page);
  const f = epubFile({ title: 'Old Volume', author: 'Past' });
  await importFiles(page, [f], 1);
  await bookMenu(page, 'Old Volume');
  await menuItem(page, 'Archive').click();
  await expect(cards(page)).toHaveCount(0);
  await openShelf(page, 'Archived');
  await card(page, 'Old Volume').click();
  const said = dialog(page, 'Archived');
  await expect(said).toBeVisible();
  await said.getByRole('button', { name: 'Done' }).click();
  await expect(bookPage(page)).toBeHidden();
  // importing it again restores it to the shelf
  await importInput(page).setInputFiles([f]);
  await leaveShelf(page);
  await expect(card(page, 'Old Volume')).toHaveCount(1);
  await openBook(page, 'Old Volume');
});

const bg = async page => (await colours(page)).bg.join(',');
const undo = page => page.getByRole('button', { name: 'Undo' });

// quire#364 (Material 3: a snackbar with an action stays until the
// reader acts on it or dismisses it, or another takes its place; WCAG
// 2.2.1): the Undo toast does not go by itself, says what it undoes,
// and an offer taken by another is made final
test('an Undo offer stays until it is used, dismissed or replaced, and says what it undoes', async ({ page }) => {
  await page.clock.install({ time: new Date('2026-06-01T12:00:00Z') });
  await start(page);
  await importFiles(page, [epubFile({ title: 'First', author: 'X' }), epubFile({ title: 'Second', author: 'Y' }), epubFile({ title: 'Third', author: 'Z' })], 3);
  const toast = page.getByRole('status').filter({ has: undo(page) });
  await bookMenu(page, 'First');
  await menuItem(page, 'Move to Trash').click();
  await expect(toast).toContainText("'First' moved to Trash");
  await page.clock.runFor(15000);
  await expect(toast).toBeVisible();
  await page.clock.runFor(60000);
  await expect(toast).toBeVisible();
  // another offer takes its place: the first is final, the second is shown
  await bookMenu(page, 'Second');
  await menuItem(page, 'Archive').click();
  await expect(toast).toContainText('Book archived');
  await expect(cards(page)).toHaveCount(1);
  await undo(page).click();
  await expect(cards(page)).toHaveCount(2);
  await expect(card(page, 'First')).toHaveCount(0);
  // dismissed, it goes and stays gone
  await bookMenu(page, 'Third');
  await menuItem(page, 'Move to Trash').click();
  await expect(toast).toBeVisible();
  await toast.getByRole('button', { name: 'Dismiss' }).click();
  await expect(toast).toBeHidden();
  await page.clock.runFor(15000);
  await expect(toast).toBeHidden();
});

test('a book moved to the Trash can be undone, and restored from it', async ({ page }) => {
  await start(page);
  await importFiles(page, [epubFile({ title: 'Doomed', author: 'X' }), epubFile({ title: 'Kept', author: 'Y' })], 2);
  // moving it to the Trash asks nothing, and offers Undo
  await bookMenu(page, 'Doomed');
  await menuItem(page, 'Move to Trash').click();
  await expect(page.getByRole('dialog')).toHaveCount(0);
  await expect(cards(page)).toHaveCount(1);
  await undo(page).click();
  await expect(cards(page)).toHaveCount(2);
  await expect(undo(page)).toBeHidden();
  // in the Trash it is kept, across a reload
  await bookMenu(page, 'Doomed');
  await menuItem(page, 'Move to Trash').click();
  await expect(cards(page)).toHaveCount(1);
  await reload(page);
  await expect(cards(page)).toHaveCount(1);
  await openShelf(page, 'Trash');
  await expect(card(page, 'Doomed')).toHaveCount(1);
  // a book in the Trash can only be restored: it leaves for good only
  // when the Trash is emptied
  await bookMenu(page, 'Doomed');
  await expect(menuItem(page, 'Restore')).toBeVisible();
  // Restore is the first item (quire#385)
  await expect(page.getByRole('menu', { name: 'Book menu' }).getByRole('menuitem').first()).toHaveText('Restore');
  await expect(menuItem(page, 'Move to Trash')).toBeHidden();
  await expect(menuItem(page, 'Archive')).toBeHidden();
  await menuItem(page, 'Restore').click();
  await expect(page.getByText('The Trash is empty')).toBeVisible();
  await leaveShelf(page);
  await expect(cards(page)).toHaveCount(2);
  await reload(page);
  await expect(cards(page)).toHaveCount(2);
});

test('emptying the Trash asks, and deletes only what is in it', async ({ page }) => {
  // each book is imported in a minute of its own on the page's fake clock (#657, #899): the
  // library lists the later import first, and the wall clock decides nothing
  await page.clock.install({ time: new Date('2026-06-01T12:00:00Z') });
  await start(page);
  await importFiles(page, [epubFile({ title: 'Trash One', author: 'A' })], 1);
  await page.clock.fastForward(60000);
  await importFiles(page, [epubFile({ title: 'Trash Two', author: 'B' })], 2);
  await page.clock.fastForward(60000);
  await importFiles(page, [epubFile({ title: 'Stays', author: 'C' })], 3);
  for (const t of ['Trash One', 'Trash Two']) {
    await bookMenu(page, t);
    await menuItem(page, 'Move to Trash').click();
    // the offer stays until it is used or dismissed (#364): it would cover the next card
    await page.getByRole('status').getByRole('button', { name: 'Dismiss' }).click();
  }
  // Empty Trash is not in the library menu (nor on any shelf but the Trash's)
  await libraryMenu(page);
  await expect(menuItem(page, 'Empty Trash')).toHaveCount(0);
  await menuItem(page, 'Trash').click();
  // the Trash says what it holds and that it is kept, with Empty beside it
  const summary = page.locator('#trash-summary');
  await expect(summary).toContainText(/^2 books · \d+(\.\d)? (KB|MB)\. Kept until you empty the Trash\.$/);
  const colour = l => l.evaluate(e => getComputedStyle(e).color);
  // the one irreversible action is the one marked: red, unlike the
  // button beside it
  const emptyButton = page.getByRole('button', { name: 'Empty Trash' });
  const red = await colour(emptyButton);
  expect(red).not.toBe(await colour(page.locator('#shelf-back')));
  await emptyButton.click();
  const ask = emptyTrashDialog(page);
  // the question counts what goes and names it
  await expect(ask).toHaveAccessibleName('Delete 2 books forever?');
  // the library lists the later import first, and the question names the books in that order
  await expect(ask).toContainText("'Trash Two' and 'Trash One' will be deleted for good");
  expect(await colour(ask.getByRole('button', { name: 'Delete forever' }))).toBe(red);
  expect(await colour(ask.getByRole('button', { name: 'Cancel' }))).not.toBe(red);
  await ask.getByRole('button', { name: 'Cancel' }).click();
  await expect(cards(page)).toHaveCount(2);
  await leaveShelf(page);
  await emptyTrash(page);
  await openShelf(page, 'Trash');
  await expect(page.getByText('The Trash is empty')).toBeVisible();
  // an empty Trash is not asked to be emptied
  await expect(page.getByRole('button', { name: 'Empty Trash' })).toHaveCount(0);
  await leaveShelf(page);
  // what the Trash held can no longer be offered back
  await expect(undo(page)).toBeHidden();
  await reload(page);
  await expect(cards(page)).toHaveCount(1);
  await expect(card(page, 'Stays')).toHaveCount(1);
});

test('archiving can be undone, and the book still opens', async ({ page }) => {
  await start(page);
  await importFiles(page, [epubFile({ title: 'Nearly Archived', author: 'A', rawChapters: chapters(1, 5) })], 1);
  await bookMenu(page, 'Nearly Archived');
  await menuItem(page, 'Archive').click();
  await expect(cards(page)).toHaveCount(0);
  await undo(page).click();
  await expect(cards(page)).toHaveCount(1);
  await openBook(page, 'Nearly Archived');
});

test('book info shows the book and its progress', async ({ page }) => {
  await start(page);
  await importFiles(page, [epubFile({ title: 'Info Book', author: 'Informant', rawChapters: chapters(2) })], 1);
  await bookMenu(page, 'Info Book');
  await menuItem(page, 'Book info').click();
  const info = dialog(page, 'Book info');
  await expect(info).toBeVisible();
  await expect(info).toContainText('Info Book');
  await expect(info).toContainText('Informant');
  await expect(info).toContainText(/Last read\s*Never/);
  // a book without a cover shows no image (covers are decorative, so
  // they are found as the view's image element, not by role)
  await expect(info.locator('img')).toBeHidden();
  await info.getByRole('button', { name: '← Library' }).click();
  // one with a cover shows it, at a size that can be seen
  await importFiles(page, [epubFile({ title: 'Covered Book', author: 'Pictor', coverImage: true })], 2);
  await bookMenu(page, 'Covered Book');
  await menuItem(page, 'Book info').click();
  const cover = info.locator('img');
  await expect.poll(() => cover.evaluate(i => i.complete && i.naturalWidth > 0)).toBe(true);
  expect((await cover.boundingBox()).width).toBeGreaterThanOrEqual(100);
  await info.getByRole('button', { name: '← Library' }).click();
  await expect(info).toBeHidden();
});

test('a factory reset moves the library to the Trash and resets the settings, and can be undone', async ({ page }) => {
  await start(page);
  await importFiles(page, [epubFile({ title: 'Ephemeral', author: 'Z' }), epubFile({ title: 'Lasting', author: 'W' })], 2);
  await bookMenu(page, 'Lasting');
  await menuItem(page, 'Hide').click();
  const plain = await bg(page);
  await openBook(page, 'Ephemeral');
  await openSettings(page);
  await page.getByRole('button', { name: 'Sepia theme', exact: true }).click();
  await page.keyboard.press('Escape');
  await toLibrary(page);
  await expect.poll(() => bg(page)).not.toBe(plain);
  const sepia = await bg(page);
  // it asks nothing, and offers Undo
  await librarySettings(page);
  await settingsButton(page, 'Remove all books').click();
  await expect(page.getByRole('dialog')).toHaveCount(0);
  await expect(cards(page)).toHaveCount(0);
  await expect(page.getByText(empty)).toBeVisible();
  await expect.poll(() => bg(page)).toBe(plain);
  // Undo puts back every book on its own shelf, and the settings
  await undo(page).click();
  await expect(card(page, 'Ephemeral')).toHaveCount(1);
  await expect(card(page, 'Lasting')).toHaveCount(0);
  await expect.poll(() => bg(page)).toBe(sepia);
  await openShelf(page, 'Hidden');
  await expect(card(page, 'Lasting')).toHaveCount(1);
  await leaveShelf(page);
  // without Undo, the books wait in the Trash
  await librarySettings(page);
  await settingsButton(page, 'Remove all books').click();
  await expect(cards(page)).toHaveCount(0);
  await reload(page);
  await expect(cards(page)).toHaveCount(0);
  await openShelf(page, 'Trash');
  await expect(cards(page)).toHaveCount(2);
});

// A test that needs an hour other than the fixtures' noon pins it with pinLocalHour, which keeps the page's Date the real one (quire#1464, keyword: local hour)
async function pinnedHourTheme(page, hour, theme) {
  await pinLocalHour(page, hour);
  await start(page);
  await expect.poll(() => page.locator('#bats-root').getAttribute('class')).toContain(theme);
  const before = Date.now();
  const secondRead = held();
  let after = null;
  const read = await whileHeld('the page\'s Date was read before the runner\'s second read', () => page.evaluate(() => Date.now()),
    { promise: secondRead.promise, release: () => { after = Date.now(); secondRead.release(); } });
  expect(read, 'the page\'s Date is the real one: not before the runner\'s first read').toBeGreaterThanOrEqual(before);
  expect(read, 'the page\'s Date is the real one: not after the runner\'s second read').toBeLessThanOrEqual(after);
}

for (const [hour, theme] of [[12, 'th-light'], [23, 'th-night']]) {
  test(`with the local hour pinned to ${hour}, auto is the ${theme} theme at any real time, and the page's Date is the real one (quire#1464)`, async ({ page }) => {
    await pinnedHourTheme(page, hour, theme);
  });
}

// the clock the page reads crosses 22:00 by the machine's own zone between the two reads, made by the test (a clock installed at
// 21:59 local, run for 2 minutes), so it is the same at any real time of day; the test pins no hour: the fixtures' noon is what
// keeps the colour, and with the fixtures of before (the machine's zone) the reset gets the night colour every time (quire#1464)
test('a factory reset gives the colour the library had when the clock passes 22:00, with no hour of its own (quire#1464)', async ({ page }) => {
  await page.clock.install({ time: new Date(2026, 5, 1, 21, 59, 0) });
  await start(page);
  await importFiles(page, [epubFile({ title: 'Evening', author: 'Z' })], 1);
  const day = await bg(page);
  await page.clock.runFor(2 * 60 * 1000);
  await librarySettings(page);
  await settingsButton(page, 'Remove all books').click();
  await expect(cards(page)).toHaveCount(0);
  await expect.poll(() => bg(page)).toBe(day);
  await expect.poll(() => page.locator('#bats-root').getAttribute('class')).toContain('th-light');
});

// the same reset after 22:00 by that clock: auto is what the clock says now, Night, not what the library showed before
test('a factory reset after 22:00 gives the night theme auto shows then (quire#1464)', async ({ page }) => {
  await page.clock.install({ time: new Date(2026, 5, 1, 12, 0, 0) });
  await start(page);
  await importFiles(page, [epubFile({ title: 'Evening', author: 'Z' })], 1);
  const day = await bg(page);
  await librarySettings(page);
  await settingsButton(page, 'Remove all books').click();
  await expect(cards(page)).toHaveCount(0);
  await expect.poll(() => bg(page)).toBe(day);
  await undo(page).click();
  await expect(card(page, 'Evening')).toHaveCount(1);
  await page.clock.runFor(10 * 60 * 60 * 1000 + 5000);
  await librarySettings(page);
  await settingsButton(page, 'Remove all books').click();
  await expect(cards(page)).toHaveCount(0);
  await expect.poll(async () => (await colours(page)).bg.join(',')).toBe('31,26,20');
  await expect.poll(() => page.locator('#bats-root').getAttribute('class')).toContain('th-night');
});

// quire#494: after a factory reset whose Undo is gone, the Trash restores
// every book at once (Windows' Recycle Bin has "Restore all items"), offered
// back by Undo, and not red since nothing is lost
test('the Trash restores every book at once after a factory reset, and that can be undone', async ({ page }) => {
  await start(page);
  await importFiles(page, [epubFile({ title: 'Restore One', author: 'A' }), epubFile({ title: 'Restore Two', author: 'B' })], 2);
  await librarySettings(page);
  await settingsButton(page, 'Remove all books').click();
  await expect(cards(page)).toHaveCount(0);
  // the offer to undo the reset goes away; the books wait in the Trash
  await page.getByRole('status').getByRole('button', { name: 'Dismiss' }).click();
  await expect(undo(page)).toBeHidden();
  await openShelf(page, 'Trash');
  await expect(cards(page)).toHaveCount(2);
  const restoreAll = page.getByRole('button', { name: 'Restore all books' });
  const emptyButton = page.getByRole('button', { name: 'Empty Trash' });
  // Restore comes first, and only Empty is red
  const colour = l => l.evaluate(e => getComputedStyle(e).color);
  expect(await colour(restoreAll)).not.toBe(await colour(emptyButton));
  const restoreBox = await restoreAll.boundingBox();
  const emptyBox = await emptyButton.boundingBox();
  expect(restoreBox.x < emptyBox.x || restoreBox.y < emptyBox.y).toBe(true);
  await restoreAll.click();
  await expect(page.getByText('The Trash is empty')).toBeVisible();
  await expect(page.locator('#undo-text')).toHaveText('Books restored from the Trash');
  // Undo puts exactly those books back in the Trash
  await undo(page).click();
  await expect(cards(page)).toHaveCount(2);
  await restoreAll.click();
  await leaveShelf(page);
  await expect(card(page, 'Restore One')).toHaveCount(1);
  await expect(card(page, 'Restore Two')).toHaveCount(1);
  // restored for good: it survives a reload
  await reload(page);
  await expect(cards(page)).toHaveCount(2);
  await openShelf(page, 'Trash');
  await expect(page.getByText('The Trash is empty')).toBeVisible();
  await expect(restoreAll).toHaveCount(0);
});

/** What a drop of the file at path gives the page: a DataTransfer that holds it */
async function dropped(page, path) {
  const data = [...(await import('node:fs')).readFileSync(path)];
  return page.evaluateHandle(bytes => {
    const dt = new DataTransfer();
    dt.items.add(new File([new Uint8Array(bytes)], 'dropped.epub', { type: 'application/epub+zip' }));
    return dt;
  }, data);
}

test('dropping a file on the library imports it', async ({ page }) => {
  await start(page);
  const dt = await dropped(page, epubFile({ title: 'Dropped In', author: 'Gravity' }));
  const lib = page.getByRole('main');
  await lib.dispatchEvent('dragover', { dataTransfer: dt });
  await lib.dispatchEvent('drop', { dataTransfer: dt });
  await expect(card(page, 'Dropped In')).toHaveCount(1, { timeout: 30000 });
});

test('importing the same book again and choosing Replace keeps one copy that still opens', async ({ page }) => {
  await start(page);
  const f = epubFile({ title: 'Replaced Twice', author: 'Echo', rawChapters: chapters(1, 5) });
  await importFiles(page, [f], 1);
  await importInput(page).setInputFiles([f]);
  const ask = dialog(page, 'Already in library');
  await ask.getByRole('button', { name: 'Replace' }).click();
  await expect(ask).toBeHidden();
  await expect(cards(page)).toHaveCount(1);
  await importEnded(page);
  await openBook(page, 'Replaced Twice');
});

test('the book menu and the library menu close without doing anything', async ({ page }) => {
  await start(page);
  await importFiles(page, [epubFile({ title: 'Left Alone', author: 'A' })], 1);
  await bookMenu(page, 'Left Alone');
  await page.keyboard.press('Escape');
  await expect(page.getByRole('menu')).toBeHidden();
  await bookMenu(page, 'Left Alone');
  // a click outside the menu
  await rawMouse(page, 'click', 5, 5);
  await expect(page.getByRole('menu')).toBeHidden();
  // a right-click on the card opens the same menu
  await card(page, 'Left Alone').getByRole('button').first().click({ button: 'right' });
  await expect(page.getByRole('menu', { name: 'Book menu' })).toBeVisible();
  await page.keyboard.press('Escape');
  await libraryMenu(page);
  await menuItem(page, 'Close').click();
  await expect(page.getByRole('menu')).toBeHidden();
  await expect(cards(page)).toHaveCount(1);
});

test('book info hides, archives and trashes the book it shows', async ({ page }) => {
  await start(page);
  await importFiles(page, [
    epubFile({ title: 'Info Hide', author: 'A' }),
    epubFile({ title: 'Info Archive', author: 'B' }),
    epubFile({ title: 'Info Delete', author: 'C' }),
  ], 3);
  const info = dialog(page, 'Book info');
  const viaInfo = async (title, button) => {
    await bookMenu(page, title);
    await menuItem(page, 'Book info').click();
    // the earlier action's Undo offer stays until dismissed (#364) and, on a short screen, is over the buttons
    const offer = page.getByRole('status').filter({ has: page.getByRole('button', { name: 'Dismiss' }) });
    if (await offer.isVisible()) await offer.getByRole('button', { name: 'Dismiss' }).click();
    await info.getByRole('button', { name: button, exact: true }).click();
  };
  await viaInfo('Info Hide', 'Hide');
  await expect(info).toBeHidden();
  await expect(card(page, 'Info Hide')).toHaveCount(0);
  await viaInfo('Info Archive', 'Archive');
  await expect(card(page, 'Info Archive')).toHaveCount(0);
  await viaInfo('Info Delete', 'Move to Trash');
  await expect(cards(page)).toHaveCount(0);
  // the other shelves hold them
  await openShelf(page, 'Hidden');
  await expect(card(page, 'Info Hide')).toHaveCount(1);
  await leaveShelf(page);
  await openShelf(page, 'Archived');
  await expect(card(page, 'Info Archive')).toHaveCount(1);
  await leaveShelf(page);
  await openShelf(page, 'Trash');
  await expect(card(page, 'Info Delete')).toHaveCount(1);
  await leaveShelf(page);
});

test('restoring an archived book from its menu says to import it again', async ({ page }) => {
  await start(page);
  await importFiles(page, [epubFile({ title: 'Stored Away', author: 'A' })], 1);
  await bookMenu(page, 'Stored Away');
  await menuItem(page, 'Archive').click();
  await openShelf(page, 'Archived');
  await bookMenu(page, 'Stored Away');
  await menuItem(page, 'Unarchive').click();
  const said = dialog(page, 'Unarchive');
  await expect(said).toContainText('import its file again');
  await said.getByRole('button', { name: 'Done' }).click();
  await expect(said).toBeHidden();
});

test('after a duplicate is skipped, the other files picked with it are imported', async ({ page }) => {
  await start(page);
  const first = epubFile({ title: 'Already Here', author: 'A' });
  await importFiles(page, [first], 1);
  await importInput(page).setInputFiles([first, epubFile({ title: 'Brand New', author: 'B' })]);
  await dialog(page, 'Already in library').getByRole('button', { name: 'Skip' }).click();
  await expect(card(page, 'Brand New')).toHaveCount(1, { timeout: 30000 });
  await expect(cards(page)).toHaveCount(2);
});

// As the Android app hands over a file another app shared or opened with
// it: fetched from a local URL, under the name the other app gave it
test('a file handed over by the host is imported', async ({ page }) => {
  const errors = await start(page);
  const epub = epubFile({ title: 'Shared With Quire', author: 'Smoke Test', chapters: 2, storeChapters: true });
  await page.route('**/_capacitor_file_/**', r => r.fulfill({ path: epub, contentType: 'application/octet-stream' }));
  await page.evaluate(() => globalThis.batsNative.deliverFile('/_capacitor_file_/data/cache/incoming/in1.bin', 'smoke-share'));
  await handedBookOpened(page);
  await expect(card(page, 'Shared With Quire')).toContainText('Smoke Test', { timeout: 30000 });
  expect(errors).toEqual([]);
});

/** A file the host handed over has been taken in: the import has ended, no request, write or call of the device's files is
    open, the app has nothing short pending and a frame is drawn, so a second import (the thing the callers look for) would
    have begun (#985, quire#1523) */
async function handedOver(page) {
  await importEnded(page);
  await ioDone(page);
  await quiet(page);
}

// As the Android app is started with a file (#247): its activity hands
// the file over once, as soon as the page has bridge's batsNative, and
// nothing when it is recreated (here, the page loaded again). The book
// is imported once, nothing asks whether to replace it, and a file
// handed over while the app is open is imported once too
test('a file the app is started with is imported once, and one handed over while it is open once', async ({ page }) => {
  const started = epubFile({ title: 'Started With It', author: 'Intent Test', chapters: 1 });
  const opened = epubFile({ title: 'Opened While Open', author: 'Intent Test', chapters: 1 });
  const fetched = { started: 0, opened: 0 };
  await page.route('**/_capacitor_file_/started', r => {
    fetched.started++;
    return r.fulfill({ path: started, contentType: 'application/octet-stream' });
  });
  await page.route('**/_capacitor_file_/opened', r => {
    fetched.opened++;
    return r.fulfill({ path: opened, contentType: 'application/octet-stream' });
  });
  // the activity's one hand-over as the app starts, retried until the
  // page has batsNative; none once it is recreated
  await page.addInitScript(() => {
    if (sessionStorage.getItem('launch-handed-over')) return;
    sessionStorage.setItem('launch-handed-over', 'yes');
    const handOver = () => {
      if (globalThis.batsNative) globalThis.batsNative.deliverFile('/_capacitor_file_/started', 'started.epub');
      else requestAnimationFrame(handOver);
    };
    handOver();
  });
  // start() waits for the library, which the book handed over replaces as the app starts
  const errors = [];
  page.on('pageerror', e => errors.push('pageerror: ' + e.message));
  page.on('console', m => { if (m.type() === 'error') errors.push('console: ' + m.text()); });
  await page.goto('/');
  await handedBookOpened(page);
  await expect(card(page, 'Started With It')).toBeVisible({ timeout: 30000 });
  await handedOver(page);
  await expect(cards(page)).toHaveCount(1);
  await expect(dialog(page, 'Already in library')).toBeHidden();
  await reload(page);
  await expect(card(page, 'Started With It')).toBeVisible({ timeout: 30000 });
  await handedOver(page);
  await expect(cards(page)).toHaveCount(1);
  await expect(dialog(page, 'Already in library')).toBeHidden();
  await page.evaluate(() => globalThis.batsNative.deliverFile('/_capacitor_file_/opened', 'opened.epub'));
  await handedBookOpened(page);
  await expect(card(page, 'Opened While Open')).toBeVisible({ timeout: 30000 });
  await handedOver(page);
  await expect(cards(page)).toHaveCount(2);
  await expect(dialog(page, 'Already in library')).toBeHidden();
  expect(fetched).toEqual({ started: 1, opened: 1 });
  expect(errors).toEqual([]);
});

// A handed-over file whose URL cannot be fetched is named in the error
// banner, and the files handed over after it are still imported
test('a file handed over by the host that cannot be read is said, and the next is imported', async ({ page }, testInfo) => {
  const errors = await start(page);
  const epub = epubFile({ title: 'After The Gone One', author: 'Smoke Test', chapters: 1 });
  await page.route('**/_capacitor_file_/gone', r => r.fulfill({ status: 404, body: '' }));
  await page.route('**/_capacitor_file_/next', r => r.fulfill({ path: epub, contentType: 'application/octet-stream' }));
  await page.evaluate(() => globalThis.batsNative.deliverFile('/_capacitor_file_/gone', 'gone.epub'));
  const alert = page.getByRole('alert');
  await expect(alert).toContainText('gone.epub could not be read. Choose another file');
  await expectBannerSaysWhatToDo(page, testInfo);
  await expect(cards(page)).toHaveCount(0);
  await page.evaluate(() => globalThis.batsNative.deliverFile('/_capacitor_file_/next', 'next.epub'));
  await handedBookOpened(page);
  await expect(card(page, 'After The Gone One')).toBeVisible({ timeout: 30000 });
  // the browser's own report of the 404 is the one message
  expect(errors).toEqual(['console: Failed to load resource: the server responded with a status of 404 (Not Found)']);
});

// A file handed over as the app starts, while its stored library is
// still being read, is imported once the library is read, and so is not
// put in a library the read then replaces (#262: the Android app opened
// with a shared book anew, which the library then hid)
test('a file handed over before the stored library is read is imported once, beside its books', async ({ page }) => {
  const errors = await start(page);
  await importFiles(page, [epubFile({ title: 'Already Here', author: 'Intent Test', chapters: 1 })], 1);
  const shared = epubFile({ title: 'Handed At Start', author: 'Intent Test', chapters: 1 });
  let fetched = 0;
  await page.route('**/_capacitor_file_/at-start', r => {
    fetched++;
    return r.fulfill({ path: shared, contentType: 'application/octet-stream' });
  });
  // on the next start the stored library's read is held, and the file is
  // handed over before the bridge loads
  await holdLibraryRead(page);
  await page.addInitScript(() => {
    if (sessionStorage.getItem('handed-at-start')) return;
    sessionStorage.setItem('handed-at-start', 'yes');
    (globalThis.batsExternalEarly = []).push({ url: '/_capacitor_file_/at-start', name: 'at-start.epub' });
  });
  await reload(page);
  await libraryReadHeld(page);
  await libraryReadLetGo(page);
  await handedBookOpened(page);
  await expect(card(page, 'Handed At Start')).toBeVisible({ timeout: 30000 });
  await expect(card(page, 'Already Here')).toBeVisible();
  await handedOver(page);
  await expect(cards(page)).toHaveCount(2);
  expect(fetched).toBe(1);
  // and it is in the stored library: a reload shows both
  await reload(page);
  await libraryReadHeld(page);
  await libraryReadLetGo(page);
  await expect(card(page, 'Handed At Start')).toBeVisible({ timeout: 30000 });
  await expect(cards(page)).toHaveCount(2);
  expect(errors).toEqual([]);
});

/** The ways the reader brings a file from the page itself */
const broughtIn = {
  picked: (page, file) => importInput(page).setInputFiles([file]),
  dropped: async (page, file) => page.locator('#library').dispatchEvent('drop', { dataTransfer: await dropped(page, file) }),
};

// A book imported while the stored library is still being read is added to it once it is read. Before, it was added at once
// to the library in memory, which the read then replaced, and the next save deleted its stored record (quire#1525)
for (const [way, bring] of Object.entries(broughtIn)) {
  test(`a file ${way} before the stored library is read is imported beside its books`, async ({ page }, testInfo) => {
    const errors = await start(page);
    await importFiles(page, [epubFile({ title: 'Already Here', author: 'Early Test', chapters: 1 })], 1);
    await holdLibraryRead(page);
    await reload(page);
    await libraryReadHeld(page);
    await bring(page, epubFile({ title: 'Brought Early', author: 'Early Test', chapters: 1 }));
    await importGoneAsFar(page, onAndroid(testInfo));
    await libraryReadLetGo(page);
    await expect(card(page, 'Already Here')).toBeVisible();
    await expect(card(page, 'Brought Early')).toBeVisible();
    await expect(cards(page)).toHaveCount(2);
    // and it is in the stored library: the next start shows both, and it opens
    await reload(page);
    await libraryReadHeld(page);
    await libraryReadLetGo(page);
    await expect(card(page, 'Brought Early')).toBeVisible();
    await expect(cards(page)).toHaveCount(2);
    await openBook(page, 'Brought Early');
    expect(errors).toEqual([]);
  });
}

// EPUB Accessibility 1.1's discovery metadata, shown in the W3C
// Publishing CG's display guidelines' words
const infoOf = async (page, title) => {
  await bookMenu(page, title);
  await menuItem(page, 'Book info').click();
  return dialog(page, 'Book info').getByRole('region', { name: 'Accessibility' });
};

test('Book info shows the book\'s accessibility metadata in plain words', async ({ page }) => {
  await start(page);
  const metadata = `    <meta property="schema:accessMode">textual</meta>
    <meta property="schema:accessMode">visual</meta>
    <meta property="schema:accessModeSufficient">textual</meta>
    <meta property="schema:accessibilityFeature">displayTransformability</meta>
    <meta property="schema:accessibilityFeature">alternativeText</meta>
    <meta property="schema:accessibilityFeature">tableOfContents</meta>
    <meta property="schema:accessibilityFeature">structuralNavigation</meta>
    <meta property="schema:accessibilityHazard">none</meta>
    <meta property="schema:accessibilitySummary">Images are described; no hazards &amp; no tables.</meta>
    <link rel="dcterms:conformsTo" href="http://www.idpf.org/epub/a11y/accessibility-20170105.html#wcag-aa"/>
`;
  await importFiles(page, [epubFile({ title: 'Accessible', author: 'A', metadata, rawChapters: chapters(1) })], 1);
  const a11y = await infoOf(page, 'Accessible');
  await expect(a11y.locator('div div')).toHaveText([
    'Ways of reading', 'Appearance can be modified', 'Readable in read aloud or dynamic braille', 'Has alternative text',
    'Conformance', 'This publication meets accepted accessibility standards',
    'Navigation', 'Table of contents', 'Headings',
    'Hazards', 'No hazards',
    'Accessibility summary', 'Images are described; no hazards & no tables.',
  ]);
});

test('Book info reads EPUB 2\'s accessibility metadata too, and says when there is none', async ({ page }) => {
  await start(page);
  const metadata = `    <meta name="schema:accessibilityHazard" content="noFlashingHazard"/>
    <meta name="schema:accessibilityHazard" content="sound"/>
    <meta name="dcterms:conformsTo" content="EPUB Accessibility 1.1 - WCAG 2.1 Level AAA"/>
`;
  await importFiles(page, [
    epubFile({ title: 'Two', author: 'A', metadata, rawChapters: chapters(1) }),
    epubFile({ title: 'Bare', author: 'B', rawChapters: chapters(1) }),
  ], 2);
  let a11y = await infoOf(page, 'Two');
  await expect(a11y).toContainText('This publication exceeds accepted accessibility standards');
  await expect(a11y).toContainText('Sounds');
  await expect(a11y).toContainText('No flashing hazards');
  await dialog(page, 'Book info').getByRole('button', { name: /Library/ }).click();
  a11y = await infoOf(page, 'Bare');
  // a book that says nothing is told so once, not by a "No information" under each heading (quire#386)
  await expect(a11y.locator('div div')).toHaveText(['This book gives no accessibility information.']);
});

// quire#459: a book that says something is shown that, and no "No information" line or empty heading
test('Book info leaves out a group the book says nothing of', async ({ page }) => {
  await start(page);
  const hazardOnly = '    <meta property="schema:accessibilityHazard">none</meta>\n';
  const summaryOnly = '    <meta property="schema:accessibilitySummary">Read it with care.</meta>\n';
  await importFiles(page, [
    epubFile({ title: 'Hazard Only', author: 'A', metadata: hazardOnly, rawChapters: chapters(1) }),
    epubFile({ title: 'Summary Only', author: 'B', metadata: summaryOnly, rawChapters: chapters(1) }),
  ], 2);
  let a11y = await infoOf(page, 'Hazard Only');
  await expect(a11y.locator('div div')).toHaveText(['Hazards', 'No hazards']);
  await dialog(page, 'Book info').getByRole('button', { name: /Library/ }).click();
  a11y = await infoOf(page, 'Summary Only');
  await expect(a11y.locator('div div')).toHaveText(['Accessibility summary', 'Read it with care.']);
});

// quire#386 (Material 3: a menu's items are grouped by a divider or a small
// gap): reading first, filing apart from taking out of view, and Read or
// Continue in Book info, whose author is on the page's own ground
test('the book menu leads with Read, groups its items and sets Move to Trash apart', async ({ page }) => {
  await start(page);
  await importFiles(page, [epubFile({ title: 'Menu Book', author: 'M', rawChapters: chapters(2) })], 1);
  await bookMenu(page, 'Menu Book');
  const menu = page.getByRole('menu', { name: 'Book menu' });
  await expect(menu.getByRole('menuitem')).toHaveText(['Read', 'Book info', 'Collections', 'Add to Want to read', 'Hide', 'Archive', 'Move to Trash']);
  await expect(menu.getByRole('separator')).toHaveCount(1);
  expect(await menuItem(page, 'Move to Trash').evaluate(e => getComputedStyle(e).borderTopWidth)).toBe('1px');
  expect(await menuItem(page, 'Archive').evaluate(e => getComputedStyle(e).borderTopWidth)).toBe('0px');
  // Book info: Read, and the author on the page's ground, not a card's
  await menuItem(page, 'Book info').click();
  const info = dialog(page, 'Book info');
  await expect(info.getByRole('button', { name: 'Read', exact: true })).toBeVisible();
  const ground = l => l.evaluate(e => getComputedStyle(e).backgroundColor);
  expect(await ground(info.getByText('M', { exact: true }))).toBe(await ground(info));
  await info.getByRole('button', { name: 'Read', exact: true }).click();
  await expect(bookPage(page)).toBeVisible();
  await toLibrary(page);
  // opened, it is Continue
  await bookMenu(page, 'Menu Book');
  await expect(menuItem(page, 'Continue')).toBeVisible();
  await menuItem(page, 'Continue').click();
  await expect(bookPage(page)).toBeVisible();
  await toLibrary(page);
  // a book in the Trash cannot be read: no Read there
  await bookMenu(page, 'Menu Book');
  await menuItem(page, 'Move to Trash').click();
  await page.getByRole('status').getByRole('button', { name: 'Dismiss' }).click();
  await openShelf(page, 'Trash');
  await bookMenu(page, 'Menu Book');
  await expect(menuItem(page, 'Read')).toHaveCount(0);
  await expect(menuItem(page, 'Continue')).toHaveCount(0);
});

// A larger library: which books, as a list or a grid, and the one to
// continue
const show = page => page.getByRole('group', { name: 'Show' });

test('the library shows all, unread, reading or finished books, and the choice is kept', async ({ page }) => {
  await start(page);
  await importFiles(page, [
    epubFile({ title: 'Untouched', author: 'A', rawChapters: chapters(1, 3) }),
    epubFile({ title: 'Begun', author: 'B', rawChapters: chapters(2, 20) }),
    epubFile({ title: 'Ended', author: 'C', rawChapters: chapters(1, 3) }),
  ], 3);
  await openBook(page, 'Begun');
  await toLibrary(page);
  await openBook(page, 'Ended');
  await page.keyboard.press('End');
  await toLibrary(page);
  await show(page).getByRole('button', { name: 'Unread' }).click();
  await expect.poll(() => titles(page)).toEqual(['Untouched']);
  await show(page).getByRole('button', { name: 'Reading' }).click();
  await expect.poll(() => titles(page)).toEqual(['Begun']);
  await show(page).getByRole('button', { name: 'Finished' }).click();
  await expect.poll(() => titles(page)).toEqual(['Ended']);
  await expect(show(page).getByRole('button', { name: 'Finished' })).toHaveAttribute('aria-pressed', 'true');
  await reload(page);
  await expect.poll(() => titles(page)).toEqual(['Ended']);
  await show(page).getByRole('button', { name: 'All' }).click();
  await expect(cards(page)).toHaveCount(3);
});

test('the library is a list or a grid of covers, kept with the settings', async ({ page }) => {
  await start(page);
  await importFiles(page, [
    epubFile({ title: 'Grid One', author: 'A', coverImage: true, rawChapters: chapters(1) }),
    epubFile({ title: 'Grid Two', author: 'B', rawChapters: chapters(1) }),
  ], 2);
  const list = page.getByRole('region', { name: 'Books' });
  expect(await list.evaluate(e => getComputedStyle(e).display)).toBe('flex');
  // List and Grid are a view choice in the sort and view menu, not filter chips (quire#376, #404)
  await chooseInSortMenu(page, 'Grid');
  expect(await sortMenuChecked(page)).toEqual(['Last opened', 'Grid']);
  await expect.poll(() => list.evaluate(e => getComputedStyle(e).display)).toBe('grid');
  // the covers stand upright, as tall as 3 to their 2
  const cover = card(page, 'Grid One').locator('img');
  const box = await cover.boundingBox();
  expect(box.height / box.width).toBeCloseTo(1.5, 1);
  await reload(page);
  await expect.poll(() => list.evaluate(e => getComputedStyle(e).display)).toBe('grid');
  await chooseInSortMenu(page, 'List');
  await expect.poll(() => list.evaluate(e => getComputedStyle(e).display)).toBe('flex');
});

test('the book last opened and not finished is offered to continue, above the rest', async ({ page }) => {
  await start(page);
  await importFiles(page, [
    epubFile({ title: 'Earlier', author: 'A', rawChapters: chapters(2, 20) }),
    epubFile({ title: 'Later', author: 'B', rawChapters: chapters(2, 20) }),
  ], 2);
  await expect(continueReading(page)).toBeHidden();
  await openBook(page, 'Earlier');
  await toLibrary(page);
  await openBook(page, 'Later');
  await page.keyboard.press('ArrowRight');
  await toLibrary(page);
  await expect(continueReading(page)).toBeVisible();
  await expect(continueReading(page).getByRole('group')).toHaveCount(1);
  await expect(continueReading(page)).toContainText('Later');
  // not while searching
  await librarySearch(page).fill('Earl');
  await expect(continueReading(page)).toBeHidden();
  await librarySearch(page).fill('');
  // it opens the book where it was left
  await continueReading(page).getByRole('button').first().click();
  await pageShown(page);
  await expect.poll(async () => (await place(page)).p).toBe(2);
});

// The book to continue is shown once (#273): its card above, not again
// in the list, whatever the sort; and its card has the list's Book menu
const named = (page, title) => page.getByRole('group', { name: title, exact: true });

test('a library of one book being read shows it once, with its Book menu', async ({ page }) => {
  await start(page);
  await importFiles(page, [epubFile({ title: 'Only One', author: 'A', rawChapters: chapters(2, 20) })], 1);
  await openBook(page, 'Only One');
  await page.keyboard.press('ArrowRight');
  await toLibrary(page);
  await expect(continueReading(page)).toBeVisible();
  await expect(named(page, 'Only One')).toHaveCount(1);
  await expect(page.getByRole('region', { name: 'Books' }).getByRole('group')).toHaveCount(0);
  await expect(page.getByText(empty)).toBeHidden();
  // the card's menu is the list's
  await continueReading(page).getByRole('button', { name: 'Book menu' }).click();
  await expect(page.getByRole('menu', { name: 'Book menu' })).toBeVisible();
  await menuItem(page, 'Archive').click();
  await expect(continueReading(page)).toBeHidden();
  await expect(cards(page)).toHaveCount(0);
});

test('with several books, in each sort, the book to continue is shown exactly once', async ({ page }) => {
  await start(page);
  await importFiles(page, [
    epubFile({ title: 'Alpha', author: 'Zed', rawChapters: chapters(2, 20) }),
    epubFile({ title: 'Mid', author: 'Mann', rawChapters: chapters(2, 20) }),
    epubFile({ title: 'Zulu', author: 'Abel', rawChapters: chapters(2, 20) }),
  ], 3);
  // the one being read (opened times are to the minute, so one only)
  await openBook(page, 'Mid');
  await page.keyboard.press('ArrowRight');
  await toLibrary(page);
  const seen = [];
  for (const order of ['Last opened', 'Title', 'Author', 'Date added', 'Series']) {
    await chooseInSortMenu(page, order);
    seen.push((await sortMenuChecked(page))[0]);
    await expect(continueReading(page).getByRole('group')).toHaveCount(1);
    await expect(continueReading(page)).toContainText('Mid');
    await expect(named(page, 'Mid')).toHaveCount(1);
    await expect(cards(page)).toHaveCount(3);
    await expect.poll(async () => (await titles(page)).sort()).toEqual(['Alpha', 'Mid', 'Zulu']);
  }
  expect(new Set(seen).size).toBe(5);
});

test('books of a series are shown with their number, and sorted by series together, in order', async ({ page }) => {
  await start(page);
  // EPUB 3's collection, Calibre's series, and a book of none
  const epub3 = `    <meta property="belongs-to-collection" id="c1">Foundation</meta>
    <meta refines="#c1" property="collection-type">series</meta>
    <meta refines="#c1" property="group-position">2</meta>
`;
  const calibre = `    <meta name="calibre:series" content="Foundation"/>
    <meta name="calibre:series_index" content="1.0"/>
`;
  await importFiles(page, [
    epubFile({ title: 'Foundation and Empire', author: 'Asimov', metadata: epub3, rawChapters: chapters(1) }),
    epubFile({ title: 'Alone', author: 'Nobody', rawChapters: chapters(1) }),
    epubFile({ title: 'Foundation', author: 'Asimov', metadata: calibre, rawChapters: chapters(1) }),
  ], 3);
  await expect(card(page, 'Foundation and Empire')).toContainText('Foundation · 2');
  await expect(card(page, 'Alone')).not.toContainText('·');
  await chooseInSortMenu(page, 'Series');
  await expect.poll(() => titles(page)).toEqual(['Foundation', 'Foundation and Empire', 'Alone']);
  // kept, and read back
  await reload(page);
  expect(await sortMenuChecked(page)).toEqual(['Series', 'List']);
  await expect.poll(() => titles(page)).toEqual(['Foundation', 'Foundation and Empire', 'Alone']);
  await expect(cards(page).first()).toContainText('Foundation · 1');
});

// Collections: a book's menu puts it in any of them, the library shows
// one, and one is renamed or deleted (with Undo)
const collectionsPanel = page => dialog(page, 'Collections');

test('a collection is made from a book\'s menu, shows its books, and is renamed or deleted', async ({ page }) => {
  const errors = await start(page);
  await importFiles(page, [
    epubFile({ title: 'Kept One', author: 'A' }),
    epubFile({ title: 'Kept Two', author: 'B' }),
    epubFile({ title: 'Left Out', author: 'C' }),
  ], 3);
  await expect(collectionButton(page)).toBeHidden();
  // made from the first book's menu, the book in it
  await bookMenu(page, 'Kept One');
  await menuItem(page, 'Collections').click();
  await expect(collectionsPanel(page).getByText('No collections yet')).toBeVisible();
  await collectionsPanel(page).getByRole('button', { name: 'New collection' }).click();
  const name = dialog(page, 'New collection').getByRole('textbox', { name: 'Name' });
  await expect(name).toBeFocused();
  await name.fill('  To read  ');
  await name.press('Enter');
  const toRead = collectionsPanel(page).getByRole('button', { name: 'To read', exact: true });
  await expect(toRead).toHaveAttribute('aria-pressed', 'true');
  await expect(collectionsPanel(page).getByText('No collections yet')).toBeHidden();
  await collectionsPanel(page).getByRole('button', { name: 'Done' }).click();
  await expect(collectionsPanel(page)).toBeHidden();
  // the second one put in with its toggle
  await bookMenu(page, 'Kept Two');
  await menuItem(page, 'Collections').click();
  await expect(toRead).toHaveAttribute('aria-pressed', 'false');
  await toRead.click();
  await expect(toRead).toHaveAttribute('aria-pressed', 'true');
  await page.keyboard.press('Escape');
  await expect(collectionsPanel(page)).toBeHidden();
  // the library shows the collection's books only
  await showCollection(page, 'To read');
  await expect(cards(page)).toHaveCount(2);
  await expect(card(page, 'Left Out')).toHaveCount(0);
  await showCollection(page, 'All books');
  await expect(cards(page)).toHaveCount(3);
  // kept
  await reload(page);
  await showCollection(page, 'To read');
  await expect(cards(page)).toHaveCount(2);
  // renamed, the dialog holding its name
  await collectionButton(page).click();
  await page.getByRole('menuitem', { name: 'Rename collection' }).click();
  const rename = dialog(page, 'Rename collection').getByRole('textbox', { name: 'Name' });
  await expect(rename).toHaveValue('To read');
  await rename.fill('Favourites');
  await dialog(page, 'Rename collection').getByRole('button', { name: 'Rename' }).click();
  await expect(collectionButton(page)).toHaveText(/Favourites/);
  await expect(cards(page)).toHaveCount(2);
  // deleted: every book shown, none lost; Undo puts it back with its books
  await collectionButton(page).click();
  await page.getByRole('menuitem', { name: 'Delete collection' }).click();
  await expect(collectionButton(page)).toBeHidden();
  await expect(cards(page)).toHaveCount(3);
  await page.getByRole('button', { name: 'Undo' }).click();
  await showCollection(page, 'Favourites');
  await expect(cards(page)).toHaveCount(2);
  await expect(card(page, 'Left Out')).toHaveCount(0);
  expect(errors).toEqual([]);
});

// Installing (platform.bats, on bridge's app atoms): the browser's offer
// (beforeinstallprompt, here made by the test, which counts the prompts
// it is asked for); and iOS Safari outside the Home Screen
// (navigator.standalone false, which only iOS defines)
const offerInstall = page => page.evaluate(() => {
  const offer = new Event('beforeinstallprompt', { cancelable: true });
  offer.prompt = () => { window.prompted = (window.prompted || 0) + 1; return Promise.resolve(); };
  offer.userChoice = Promise.resolve({ outcome: 'dismissed' });
  window.dispatchEvent(offer);
});
const iosBrowser = page => page.addInitScript(() => {
  Object.defineProperty(Navigator.prototype, 'standalone', { get: () => false, configurable: true });
});

test('Install Quire is offered in the library menu only where the browser can install it', async ({ page }) => {
  const errors = await start(page);
  await libraryMenu(page);
  const install = menuItem(page, 'Install Quire');
  await expect(install).toBeHidden();
  await page.keyboard.press('Escape');
  await offerInstall(page);
  await libraryMenu(page);
  await expect(install).toBeVisible();
  await install.click();
  await expect(page.getByRole('menu', { name: 'Library menu' })).toBeHidden();
  await expect.poll(() => page.evaluate(() => window.prompted)).toBe(1);
  // the offer is used up
  await libraryMenu(page);
  await expect(install).toBeHidden();
  expect(errors).toEqual([]);
});

test('on iOS Safari, once there is a book, a hint says to add Quire to the Home Screen, until it is dismissed', async ({ page }) => {
  await iosBrowser(page);
  const errors = await start(page);
  const hint = page.getByRole('status').filter({ hasText: 'Add Quire to your Home Screen' });
  // not before there is a book
  await expect(hint).toBeHidden();
  await importFiles(page, [epubFile({ title: 'Kept', author: 'A' })], 1);
  await expect(hint).toBeVisible();
  await expect(hint).toContainText('tap Share, then Add to Home Screen');
  await hint.getByRole('button', { name: 'Got it' }).click();
  await expect(hint).toBeHidden();
  // never again
  await reload(page);
  await expect(card(page, 'Kept')).toBeVisible();
  await expect(hint).toBeHidden();
  expect(errors).toEqual([]);
});

test('elsewhere, the Home Screen hint is not shown', async ({ page }) => {
  await start(page);
  await importFiles(page, [epubFile({ title: 'Kept', author: 'A' })], 1);
  await expect(page.getByText('Add Quire to your Home Screen')).toBeHidden();
});

// The browser's storage, as navigator.storage says: kept or not (here
// by what the test put in localStorage), with each persist() counted
const storageOf = page => page.addInitScript(() => {
  window.persistCalls = 0;
  const kept = () => localStorage.getItem('test-kept') === 'y';
  const storage = {
    persisted: () => Promise.resolve(kept()),
    persist: () => { window.persistCalls++; return Promise.resolve(kept()); },
  };
  Object.defineProperty(Navigator.prototype, 'storage', { get: () => storage, configurable: true });
});

/** Settings' line saying whether the browser keeps the books */
const storageLine = page => settingsScreen(page).getByText(/^This browser (keeps|may clear) your books/);

// In a browser the line under Backup says whether it keeps the books,
// as navigator.storage says (quire#333: a status, not a menu item)
test('Settings says whether the browser keeps the books, and the library menu does not', async ({ page }, testInfo) => {
  test.skip(onAndroid(testInfo), "a browser's storage, which may be cleared: the Android app's own storage is always kept (the Android test below)");
  await storageOf(page);
  const errors = await start(page);
  // as the browser says: here, at risk
  await libraryMenu(page);
  await expect(page.getByRole('menuitem', { name: /books/ })).toHaveCount(0);
  await page.keyboard.press('Escape');
  await librarySettings(page);
  await expect(storageLine(page)).toHaveText(/^This browser may clear your books when it runs short of space\..*Keep your EPUB files/);
  await page.evaluate(() => localStorage.setItem('test-kept', 'y'));
  await reload(page);
  await librarySettings(page);
  await expect(storageLine(page)).toHaveText('This browser keeps your books until you remove them.');
  expect(errors).toEqual([]);
});

test('an EPUB the system opens with the installed app is imported', async ({ page }) => {
  await page.addInitScript(() => {
    Object.defineProperty(window, 'launchQueue', { value: { setConsumer: f => { window.consume = f; } }, configurable: true });
  });
  const errors = await start(page);
  const bytes = (await import('node:fs')).readFileSync(epubFile({ title: 'Opened From Files', author: 'System' })).toString('base64');
  await page.evaluate(b64 => {
    const data = Uint8Array.from(atob(b64), c => c.charCodeAt(0));
    window.consume({ files: [{ getFile: () => Promise.resolve(new File([data], 'opened.epub', { type: 'application/epub+zip' })) }] });
  }, bytes);
  await handedBookOpened(page);
  await expect(card(page, 'Opened From Files')).toBeVisible({ timeout: 30000 });
  expect(errors).toEqual([]);
});

// Persistence is asked for once, after the first book is imported (the
// files here are handed over by the host: a picked file is also asked
// for by pwa's own page script until bats-lang/pwa#49's step 3 removes
// it). The browser here refuses it, so every ask reaches persist()
test('the storage is asked to be kept once, after the first book is imported', async ({ page }, testInfo) => {
  test.skip(onAndroid(testInfo), "a browser's storage, which may be cleared: the Android app's own storage is always kept (the Android test below)");
  await storageOf(page);
  const errors = await start(page);
  const first = epubFile({ title: 'First Kept', author: 'Storage Test', chapters: 1 });
  const second = epubFile({ title: 'Second Kept', author: 'Storage Test', chapters: 1 });
  await page.route('**/_capacitor_file_/first', r => r.fulfill({ path: first, contentType: 'application/octet-stream' }));
  await page.route('**/_capacitor_file_/second', r => r.fulfill({ path: second, contentType: 'application/octet-stream' }));
  expect(await page.evaluate(() => window.persistCalls)).toBe(0);
  await page.evaluate(() => globalThis.batsNative.deliverFile('/_capacitor_file_/first', 'first.epub'));
  await handedBookOpened(page);
  await expect(card(page, 'First Kept')).toBeVisible({ timeout: 30000 });
  await expect.poll(() => page.evaluate(() => window.persistCalls)).toBe(1);
  await page.evaluate(() => globalThis.batsNative.deliverFile('/_capacitor_file_/second', 'second.epub'));
  await handedBookOpened(page);
  await expect(card(page, 'Second Kept')).toBeVisible({ timeout: 30000 });
  await quiet(page);
  expect(await page.evaluate(() => window.persistCalls)).toBe(1);
  await librarySettings(page);
  await expect(storageLine(page)).toHaveText(/^This browser may clear your books/);
  expect(errors).toEqual([]);
});

// The Android app's storage is its own, always kept: nothing says
// otherwise, and the browser is never asked to keep it
test('in the Android app, nothing is said about keeping the books, and nothing is asked', async ({ page }, testInfo) => {
  test.skip(!onAndroid(testInfo), "the Android app's storage (Capacitor, played by fixtures.js's androidApp)");
  await storageOf(page);
  const errors = await start(page);
  await importFiles(page, [epubFile({ title: 'Kept In The App', author: 'Storage Test', chapters: 1 })], 1);
  await librarySettings(page);
  await expect(settingsScreen(page).getByText(/This browser/)).toHaveCount(0);
  await expect(page.getByRole('menuitem', { name: /books/ })).toHaveCount(0);
  expect(await page.evaluate(() => window.persistCalls)).toBe(0);
  expect(errors).toEqual([]);
});

// A file shared with the installed web app (its manifest's
// share_target): POSTed to share-target as a navigation, kept by bridge's service
// worker, and handed to the app as an external file once it opens at
// ?shared=
test('an EPUB shared with the installed web app is imported', async ({ page }) => {
  const errors = await start(page);
  await page.evaluate(() => navigator.serviceWorker.ready);
  await reload(page);
  await page.waitForFunction(() => !!navigator.serviceWorker.controller, { timeout: 15000 });
  const bytes = (await import('node:fs')).readFileSync(epubFile({ title: 'Shared To The App', author: 'Share Target' })).toString('base64');
  // the platform's share target is a navigation: a multipart form post the page submits,
  // which bridge's service worker keeps only for a navigation (bridge#268) and answers with
  // the redirect to /?shared=1, which the browser follows. Playwright reports only the request
  // the redirect lands on (the worker-answered POST has no request event and no redirectedFrom()),
  // so the proof that the worker kept the POST is the book it hands over below
  const landed = page.waitForRequest(r => r.isNavigationRequest() && r.url().endsWith('/?shared=1'));
  await page.evaluate(async b64 => {
    const data = Uint8Array.from(atob(b64), c => c.charCodeAt(0));
    const transfer = new DataTransfer();
    transfer.items.add(new File([data], 'shared.epub', { type: 'application/epub+zip' }));
    const form = document.createElement('form');
    form.method = 'POST';
    form.action = 'share-target';
    form.enctype = 'multipart/form-data';
    const input = document.createElement('input');
    input.type = 'file';
    input.name = 'file';
    input.files = transfer.files;
    form.append(input);
    document.body.append(form);
    form.submit();
  }, bytes);
  await landed;
  await handedBookOpened(page);
  await expect(card(page, 'Shared To The App')).toBeVisible({ timeout: 30000 });
  expect(await page.evaluate(() => location.search)).toBe('');
  expect(errors).toEqual([]);
});

// quire#376: every shelf is reachable in at most two activations (the
// overflow menu, then the shelf), where the shelf button took up to four
// taps round Library, Hidden, Archived, Trash
test('each shelf opens in two activations, and Escape or the back button returns to the library', async ({ page }) => {
  await start(page);
  await importFiles(page, [epubFile({ title: 'On The Shelf', author: 'A' }), epubFile({ title: 'Stays Out', author: 'B' })], 2);
  for (const name of ['Hidden', 'Archived', 'Trash']) {
    await page.getByRole('button', { name: 'More options' }).click();
    await menuItem(page, name).click();
    await expect(shelfTitle(page)).toHaveText(name);
    // a title and a back button; the library's own search, sort and filters are not on this screen
    await expect(shelfBack(page)).toBeVisible();
    await expect(librarySearch(page)).toBeHidden();
    await expect(page.getByRole('button', { name: 'Sort and view' })).toBeHidden();
    await expect(cards(page)).toHaveCount(0);
    await page.keyboard.press('Escape');
    await expect(shelfTitle(page)).toBeHidden();
    await expect(cards(page)).toHaveCount(2);
  }
  // the filters are the library's alone: one chosen there does not empty a shelf
  const show = page.getByRole('group', { name: 'Show' });
  await bookMenu(page, 'On The Shelf');
  await menuItem(page, 'Hide').click();
  await show.getByRole('button', { name: 'Finished' }).click();
  await openShelf(page, 'Hidden');
  await expect(card(page, 'On The Shelf')).toHaveCount(1);
  await leaveShelf(page);
  await expect(show.getByRole('button', { name: 'Finished' })).toHaveAttribute('aria-pressed', 'true');
});

// quire#404: the row's actions open on a long press (a touch device's
// contextmenu) as on the row's own More button
test('a long press on a row opens the same actions as its menu button', async ({ page }) => {
  await start(page);
  await importFiles(page, [epubFile({ title: 'Pressed Book', author: 'A' })], 1);
  const items = async () => (await page.getByRole('menu', { name: 'Book menu' }).getByRole('menuitem').allTextContents());
  await bookMenu(page, 'Pressed Book');
  const fromButton = await items();
  expect(fromButton.length).toBeGreaterThan(2);
  await page.keyboard.press('Escape');
  await expect(page.getByRole('menu', { name: 'Book menu' })).toBeHidden();
  // what a long press makes of a touch: the contextmenu event on the row (a right click makes the same)
  await card(page, 'Pressed Book').click({ button: 'right' });
  await expect(page.getByRole('menu', { name: 'Book menu' })).toBeVisible();
  expect(await items()).toEqual(fromButton);
  await page.keyboard.press('Escape');
  // in a shelf's screen too
  await bookMenu(page, 'Pressed Book');
  await menuItem(page, 'Hide').click();
  await openShelf(page, 'Hidden');
  await card(page, 'Pressed Book').click({ button: 'right' });
  await expect(menuItem(page, 'Unhide')).toBeVisible();
  await page.keyboard.press('Escape');
});

test('a book opened from a shelf\'s screen closes to the library', async ({ page }) => {
  await start(page);
  await importFiles(page, [epubFile({ title: 'Read From Hidden', author: 'A', rawChapters: chapters(2) })], 1);
  await bookMenu(page, 'Read From Hidden');
  await menuItem(page, 'Hide').click();
  await openShelf(page, 'Hidden');
  await openBook(page, 'Read From Hidden');
  await toLibrary(page);
  await expect(shelfTitle(page)).toBeHidden();
  await expect(page.locator('#library-title')).toBeVisible();
  await expect(page.getByText('No hidden books')).toBeHidden();
});
