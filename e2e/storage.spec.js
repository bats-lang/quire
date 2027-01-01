// A record that could not be read from storage is never taken for an
// empty one (#174): the banner says so, nothing is saved over it this
// session, and it is all there again once it can be read.

import { test, expect, onAndroid } from './fixtures.js';
import {
  expectBannerSaysWhatToDo, chapterTitle, start, readBook, toLibrary, openBook, chapters, reload, importFiles, epubFile, cards, card,
  selectText, selectionButton, marks, dialog, openSettings, bookPage, librarySearch,
  librarySettings, libraryMenu, menuItem, settingsButton,
  readingSettings, openReadingSettings, showChrome, settingsScreen, pageShown, libraryShown, quiet, bookMenu, openShelf,
} from './helpers.js';
import { ioDone } from './relaunch.js';
import { writesDone } from './quiet.js';
import { webdav, folder, USER, PASSWORD } from './sync-stores.js';
import { coveredByBanner } from './controls-shown.js';
import {
  failReads, healReads, failLibrary, stubReads, libraryFailures, lastingFailure, hopefulFailure, unexpectedFailure,
  holdLibraryRead, libraryReadHeld, importGoneAsFar, libraryReadLetGo,
} from './storage-stub.js';

const alert = page => page.getByRole('alert');

const libraryScreen = page => page.locator('#library-empty');
const tryAgain = page => page.getByRole('button', { name: 'Try again' });
const clipboard = page => page.evaluate(() => navigator.clipboard.readText());
const ALWAYS = 'Quire has not changed anything and will not save until it can read your library.';

/** The library is unreadable: its text, no offer to import, Import off */
async function expectUnreadable(page, text) {
  await expect(libraryScreen(page)).toBeVisible();
  await expect(libraryScreen(page)).toContainText(text);
  await expect(libraryScreen(page)).toContainText(ALWAYS);
  await expect(page.getByText('Import an EPUB', { exact: false })).toHaveCount(0);
  await expect(page.locator('#import-file')).toHaveAttribute('inert', '');
}

/** What the failure's store says beside the screen: its details on the screen and no banner, or the banner of an
    unexpected error whose Copy details holds them (libraryFailures, storage-stub.js) */
async function expectFailureSaid(page, failure) {
  if (!failure.banner) {
    await expect(libraryScreen(page)).toContainText(failure.details);
    await expect(alert(page)).toBeHidden();
    return;
  }
  await expect(alert(page)).toContainText('An unexpected error occurred while reading your library.');
  await page.evaluate(() => navigator.clipboard.writeText(''));
  await alert(page).getByRole('button', { name: 'Copy details' }).click();
  await expect(page.getByText('Copied', { exact: true })).toBeVisible();
  await expect.poll(() => clipboard(page)).toContain(failure.details);
}

test('a library that cannot be read is said, takes no book, and is not saved over', async ({ page, context }, testInfo) => {
  await context.grantPermissions(['clipboard-read', 'clipboard-write']);
  const failure = lastingFailure(testInfo);
  await stubReads(page);
  await start(page);
  await importFiles(page, [epubFile({ title: 'Kept Safe', author: 'Storage Tests', rawChapters: chapters(1) })], 1);
  await failLibrary(page, failure.fail);
  await reload(page);
  await expectUnreadable(page, failure.text);
  await expectFailureSaid(page, failure);
  if (failure.banner) await alert(page).getByRole('button', { name: 'Dismiss' }).click();
  await expect(cards(page)).toHaveCount(0);
  // a book is not added: the library it would be saved in is not the one stored
  await page.locator('#import-file').setInputFiles([epubFile({ title: 'Not Added', author: 'Storage Tests', rawChapters: chapters(1) })]);
  await expect(alert(page)).toContainText('Books cannot be added until Quire can read your library.');
  await expect(cards(page)).toHaveCount(0);
  // once it can be read, it is all there
  await healReads(page);
  await reload(page);
  await expect(cards(page)).toHaveCount(1);
  await expect(card(page, 'Kept Safe')).toBeVisible();
  await expect(alert(page)).toBeHidden();
  await expect(page.locator('#import-file')).not.toHaveAttribute('inert', '');
});

// A book brought while the library is being read waits for how that ends (quire#1525): when it fails, the book is not
// added, as one brought after the failure is not, and nothing of it is stored
test('a file picked before a library read that fails is not added, and the banner says so', async ({ page }, testInfo) => {
  await stubReads(page);
  await start(page);
  await importFiles(page, [epubFile({ title: 'Kept Safe', author: 'Storage Tests', rawChapters: chapters(1) })], 1);
  await failLibrary(page, lastingFailure(testInfo).fail);
  await holdLibraryRead(page, { settings: true });
  await reload(page);
  await libraryReadHeld(page);
  await page.locator('#import-file').setInputFiles([epubFile({ title: 'Not Added', author: 'Storage Tests', rawChapters: chapters(1) })]);
  await importGoneAsFar(page, onAndroid(testInfo));
  await libraryReadLetGo(page);
  await expectUnreadable(page, lastingFailure(testInfo).text);
  await expect(alert(page)).toContainText('Books cannot be added until Quire can read your library.');
  await healReads(page);
  await reload(page);
  await libraryReadHeld(page);
  await libraryReadLetGo(page);
  await expect(card(page, 'Kept Safe')).toBeVisible();
  await expect(cards(page)).toHaveCount(1);
});

// What the screen says and offers depends on why the read failed (#374), in each way the store the project has fails
// (libraryFailures: IndexedDB's names in a browser, the Filesystem plugin's rejections in the app, quire#1458)
test('a library read that fails says why, with its details, and offers Try again only where it can help', async ({ page, context }, testInfo) => {
  await context.grantPermissions(['clipboard-read', 'clipboard-write']);
  await stubReads(page);
  await start(page);
  await importFiles(page, [epubFile({ title: 'Kept Safe', author: 'Storage Tests', rawChapters: chapters(1) })], 1);
  for (const failure of libraryFailures(testInfo)) {
    await failLibrary(page, failure.fail);
    await reload(page);
    await expectUnreadable(page, failure.text);
    // the screen or the banner says it all, with the store's own words for it, and no banner can cover Try again
    await expectFailureSaid(page, failure);
    expect(await coveredByBanner(page), failure.fail).toEqual([]);
    if (failure.tryAgain) await expect(tryAgain(page)).toBeVisible();
    else await expect(tryAgain(page)).toBeHidden();
    await healReads(page);
    await reload(page);
    await expect(card(page, 'Kept Safe')).toBeVisible();
  }
});

// Where the store's failure offers Try again it reads the library once more; where none does (a file read the app could
// not make, quire#1458) there is no button, and the next start reads it
test('a read that works again shows the books (by Try again where it is offered), and a later change is saved', async ({ page }, testInfo) => {
  const failure = hopefulFailure(testInfo) ?? lastingFailure(testInfo);
  await stubReads(page);
  await start(page);
  await importFiles(page, [epubFile({ title: 'Kept Safe', author: 'Storage Tests', rawChapters: chapters(1) })], 1);
  await failLibrary(page, failure.fail, 1);
  await reload(page);
  await expectUnreadable(page, failure.text);
  if (failure.tryAgain) await tryAgain(page).click();
  else {
    await expect(tryAgain(page)).toBeHidden();
    await reload(page);
  }
  await expect(card(page, 'Kept Safe')).toBeVisible();
  await expect(tryAgain(page)).toBeHidden();
  await expect(alert(page)).toBeHidden();
  await expect(libraryScreen(page)).toBeHidden();
  await expect(page.locator('#import-file')).not.toHaveAttribute('inert', '');
  // saving works again: a book added now is there after a reload
  await importFiles(page, [epubFile({ title: 'Added After', author: 'Storage Tests', rawChapters: chapters(1) })], 2);
  await healReads(page);
  await reload(page);
  await expect(cards(page)).toHaveCount(2);
  await expect(card(page, 'Kept Safe')).toBeVisible();
  await expect(card(page, 'Added After')).toBeVisible();
});

test('Try again is one retry: when it fails too, the button is gone for the session (none where none is offered)', async ({ page }, testInfo) => {
  const failure = hopefulFailure(testInfo) ?? lastingFailure(testInfo);
  await stubReads(page);
  await start(page);
  await importFiles(page, [epubFile({ title: 'Kept Safe', author: 'Storage Tests', rawChapters: chapters(1) })], 1);
  await failLibrary(page, failure.fail, 2);
  await reload(page);
  await expectUnreadable(page, failure.text);
  if (failure.tryAgain) {
    await tryAgain(page).click();
    await expectUnreadable(page, 'Quire still could not read your library after trying again.');
    await expect(alert(page)).toBeHidden();
  } else {
    // no button; the next start fails the same way, and says so again
    await expect(tryAgain(page)).toBeHidden();
    await reload(page);
    await expectUnreadable(page, failure.text);
  }
  await expect(tryAgain(page)).toBeHidden();
  await expect(cards(page)).toHaveCount(0);
  // nothing was saved over it: it is all there once it can be read
  await healReads(page);
  await reload(page);
  await expect(card(page, 'Kept Safe')).toBeVisible();
});

test('a book\'s file that fails to read is read again by itself, and said only when it keeps failing', async ({ page }, testInfo) => {
  await stubReads(page);
  await start(page);
  await importFiles(page, [epubFile({ title: 'Slow Disk', author: 'Storage Tests', rawChapters: chapters(2) })], 1);
  // two failed reads, then it reads: the book opens, nothing is said
  await page.evaluate(() => { localStorage.setItem('failTimes', '2'); localStorage.setItem('failReads', 'bookfile'); });
  await reload(page);
  await openBook(page, 'Slow Disk');
  await expect(chapterTitle(page)).not.toHaveText(/Loading/);
  await expect(alert(page)).toBeHidden();
  expect(await page.evaluate(() => window.bookFileReadsFailed)).toBe(2);
  await toLibrary(page);
  // it never reads: after the tries, the banner says so and what to do
  await page.evaluate(() => localStorage.setItem('failTimes', '-1'));
  await reload(page);
  await card(page, 'Slow Disk').click();
  await expect(alert(page)).toContainText('This book could not be read from storage. Quire tried three times');
  await expectBannerSaysWhatToDo(page, testInfo);
  await healReads(page);
});

test('a book\'s annotations that cannot be read are said, none is made, and none is lost', async ({ page }) => {
  await stubReads(page);
  await start(page);
  await readBook(page, { title: 'Marked Once', author: 'Storage Tests', rawChapters: chapters(2) });
  await selectText(page, 0, 8);
  await selectionButton(page, 'Highlight').click();
  await expect.poll(() => marks(page)).toEqual({ size: 1, text: 'Para 1.0' });
  await toLibrary(page);
  await failReads(page, 'annotations');
  await reload(page);
  await openBook(page, 'Marked Once');
  await expect(alert(page)).toContainText('This book\'s highlights and notes could not be read, so new ones cannot be made and the old ones are kept. Reopen Quire to try again.');
  await alert(page).getByRole('button', { name: 'Dismiss' }).click();
  // a highlight made now is not made (it could only be kept by saving
  // over the ones that could not be read)
  await selectText(page, 9, 17);
  await selectionButton(page, 'Highlight').click();
  await expect.poll(() => marks(page)).toEqual({ size: 0, text: '' });
  // the place is still kept, and the old highlight is there once read
  await page.keyboard.press('ArrowRight');
  await toLibrary(page);
  await healReads(page);
  await reload(page);
  await openBook(page, 'Marked Once');
  await expect.poll(() => marks(page)).toEqual({ size: 1, text: 'Para 1.0' });
  await expect(alert(page)).toBeHidden();
});

test('settings that cannot be read are said, the defaults used, and not saved over', async ({ page }) => {
  await stubReads(page);
  await start(page);
  await readBook(page, { title: 'Set Once', author: 'Storage Tests', rawChapters: chapters(1) });
  const sheet = dialog(page, 'Reading settings');
  const fontSize = () => bookPage(page).locator('p').first().evaluate(e => getComputedStyle(e).fontSize);
  await openSettings(page);
  await sheet.getByRole('slider', { name: 'Size' }).fill('28');
  await expect.poll(fontSize).toBe('28px');
  await sheet.getByRole('button', { name: 'Close', exact: true }).click();
  await toLibrary(page);
  await failReads(page, 'settings');
  await reload(page);
  await expect(alert(page)).toContainText('Quire could not read your settings, so it is using the defaults and changes will not be saved. Reopen Quire to try again.');
  await alert(page).getByRole('button', { name: 'Dismiss' }).click();
  await openBook(page, 'Set Once');
  await expect.poll(fontSize).toBe('18px');
  // a change now is used, but not saved over the settings stored
  await openSettings(page);
  await sheet.getByRole('slider', { name: 'Size' }).fill('14');
  await expect.poll(fontSize).toBe('14px');
  await sheet.getByRole('button', { name: 'Close', exact: true }).click();
  await toLibrary(page);
  await healReads(page);
  await reload(page);
  await expect(libraryShown(page)).toBeVisible();
  await openBook(page, 'Set Once');
  await expect.poll(fontSize).toBe('28px');
});

test('a backup that could not read a book\'s notes is not made', async ({ page }) => {
  await stubReads(page);
  await start(page);
  await readBook(page, { title: 'Noted', author: 'Storage Tests', rawChapters: chapters(1) });
  await selectText(page, 0, 8);
  await selectionButton(page, 'Highlight').click();
  await expect.poll(() => marks(page)).toEqual({ size: 1, text: 'Para 1.0' });
  await toLibrary(page);
  await failReads(page, 'annotations');
  let downloaded = false;
  page.on('download', () => { downloaded = true; });
  await librarySettings(page);
  await settingsButton(page, 'Export backup').click();
  const said = dialog(page, 'Backup');
  await expect(said).toContainText('The backup could not be made: a book\'s notes could not be read. Try again.');
  await said.getByRole('button', { name: 'Done' }).click();
  expect(downloaded).toBe(false);
});

// Reading aloud's speed is kept in the settings record (bytes 20 on),
// so it follows the settings' flag: not saved over settings that could
// not be read
test('reading aloud\'s speed is not saved over settings that cannot be read', async ({ page }) => {
  await stubReads(page);
  await page.addInitScript(() => {
    window.SpeechSynthesisUtterance = class { constructor(text) { this.text = text; } };
    const voices = [{ name: 'Reader', lang: 'en-US', voiceURI: 'reader-en', default: true }];
    const synth = { getVoices: () => voices, speak() {}, cancel() {}, addEventListener() {} };
    Object.defineProperty(window, 'speechSynthesis', { value: synth });
  });
  await start(page);
  await readBook(page, { title: 'Spoken Once', author: 'Storage Tests', rawChapters: chapters(1) });
  const sheet = readingSettings(page);
  const speed = sheet.getByRole('combobox', { name: 'Reading speed' });
  await openReadingSettings(page, 'Read aloud');
  await speed.selectOption('1.5');
  await page.keyboard.press('Escape');
  await toLibrary(page);
  await failReads(page, 'settings');
  await reload(page);
  await expect(alert(page)).toContainText('Quire could not read your settings');
  await alert(page).getByRole('button', { name: 'Dismiss' }).click();
  await openBook(page, 'Spoken Once');
  await openReadingSettings(page, 'Read aloud');
  await expect(speed).toHaveValue('1');
  // a change now is used, but not saved over the settings stored
  await speed.selectOption('2');
  await page.keyboard.press('Escape');
  await toLibrary(page);
  await healReads(page);
  await reload(page);
  await expect(libraryShown(page)).toBeVisible();
  await openBook(page, 'Spoken Once');
  await openReadingSettings(page, 'Read aloud');
  await expect(speed).toHaveValue('1.5');
});

// A change whose save failed is sent again at the next save of the library (quire#1670). A save fails here because the
// store's journal holds what no replay can read; in a browser the store has no journal

const JOURNAL = { path: 'store/journal.batch', directory: 'DATA' };
const fontSize = page => bookPage(page).locator('p').first().evaluate(e => getComputedStyle(e).fontSize);

/** What change does is not kept, and the banner says so; the saves after it are kept */
async function savesNotKept(page, change) {
  await writesDone(page);
  await page.evaluate(journal => window.__deviceFilesDirect.writeFile({ ...journal, data: btoa('xyz') }), JOURNAL);
  await change();
  await expect(alert(page)).toContainText('Quire could not save your changes');
  await writesDone(page);
  await page.evaluate(journal => window.__deviceFilesDirect.deleteFile(journal), JOURNAL);
}

/** The reading settings' text size set to each of sizes, in turn */
async function setSizes(page, sizes) {
  const sheet = dialog(page, 'Reading settings');
  await openSettings(page);
  for (const size of sizes) {
    await sheet.getByRole('slider', { name: 'Size' }).fill(size);
    await expect.poll(() => fontSize(page)).toBe(`${size}px`);
  }
  await sheet.getByRole('button', { name: 'Close', exact: true }).click();
}

/** The open book closed and hidden, which is a save of the library, and opened again after a reload */
async function hiddenAndReopened(page, title) {
  await alert(page).getByRole('button', { name: 'Dismiss' }).click();
  await toLibrary(page);
  await bookMenu(page, title);
  await menuItem(page, 'Hide').click();
  await expect(cards(page)).toHaveCount(0);
  await reload(page);
  await openShelf(page, 'Hidden');
  await openBook(page, title);
}

test('a setting not kept is sent again at the next save (#1670)', async ({ page }, testInfo) => {
  test.skip(!onAndroid(testInfo), 'only the app keeps its store in files, with a journal');
  await start(page);
  await readBook(page, { title: 'Set Once', author: 'Storage Tests', rawChapters: chapters(1) });
  await savesNotKept(page, () => setSizes(page, ['28']));
  await hiddenAndReopened(page, 'Set Once');
  await expect.poll(() => fontSize(page)).toBe('28px');
});

test('the later of two settings not kept is the one sent again (#1670)', async ({ page }, testInfo) => {
  test.skip(!onAndroid(testInfo), 'only the app keeps its store in files, with a journal');
  await start(page);
  await readBook(page, { title: 'Set Twice', author: 'Storage Tests', rawChapters: chapters(1) });
  await savesNotKept(page, () => setSizes(page, ['28', '24']));
  await hiddenAndReopened(page, 'Set Twice');
  await expect.poll(() => fontSize(page)).toBe('24px');
});

test('a highlight not kept is sent again at the next save (#1670)', async ({ page }, testInfo) => {
  test.skip(!onAndroid(testInfo), 'only the app keeps its store in files, with a journal');
  await start(page);
  await readBook(page, { title: 'Marked Once', author: 'Storage Tests', rawChapters: chapters(2) });
  await savesNotKept(page, async () => {
    await selectText(page, 0, 8);
    await selectionButton(page, 'Highlight').click();
    await expect.poll(() => marks(page)).toEqual({ size: 1, text: 'Para 1.0' });
  });
  await hiddenAndReopened(page, 'Marked Once');
  await expect.poll(() => marks(page)).toEqual({ size: 1, text: 'Para 1.0' });
});

// #374's leftovers

// The error banner is fixed at the top over the reader; with the bars up
// it must sit under the top bar (Material 3 puts a banner under the top
// app bar), and clear of the bottom bar
test('the error banner over the reader covers neither of its bars', async ({ page }) => {
  await stubReads(page);
  await start(page);
  await readBook(page, { title: 'Marked Once', author: 'Storage Tests', rawChapters: chapters(2) });
  await selectText(page, 0, 8);
  await selectionButton(page, 'Highlight').click();
  await expect.poll(() => marks(page)).toEqual({ size: 1, text: 'Para 1.0' });
  await toLibrary(page);
  await failReads(page, 'annotations');
  await reload(page);
  await openBook(page, 'Marked Once');
  await expect(alert(page)).toBeVisible();
  await showChrome(page);
  await expect(page.locator('#reader-top-bar')).toBeVisible();
  await expect(page.locator('#reader-bottom-bar')).toBeVisible();
  expect(await coveredByBanner(page, '#reader-top-bar')).toEqual([]);
  expect(await coveredByBanner(page, '#reader-bottom-bar')).toEqual([]);
});

// The details of an unexpected failure outlive its banner: About copies them
test('the details of an unexpected error can still be copied from About after the banner is dismissed', async ({ page, context }, testInfo) => {
  await context.grantPermissions(['clipboard-read', 'clipboard-write']);
  const failure = unexpectedFailure(testInfo);
  await stubReads(page);
  await start(page);
  // no failure yet, no row
  await libraryMenu(page);
  await menuItem(page, 'About Quire').click();
  await expect(page.getByRole('button', { name: 'Copy last error details' })).toBeHidden();
  await failLibrary(page, failure.fail);
  await reload(page);
  await expect(alert(page)).toContainText('An unexpected error occurred');
  await alert(page).getByRole('button', { name: 'Dismiss' }).click();
  await expect(alert(page)).toBeHidden();
  await libraryMenu(page);
  await menuItem(page, 'About Quire').click();
  await page.evaluate(() => navigator.clipboard.writeText(''));
  await page.getByRole('button', { name: 'Copy last error details' }).click();
  await expect(page.getByText('Copied', { exact: true })).toBeVisible();
  await expect.poll(() => clipboard(page)).toContain(failure.details);
});

// With the first read failed, what waits for the read (the sync and the
// stored view) waits for the next read: Try again where it is offered, after
// which both run; else the next start, which syncs
test('a sync and the stored view wait for the next read, and happen once the library is read', async ({ page, context }, testInfo) => {
  const failure = hopefulFailure(testInfo) ?? lastingFailure(testInfo);
  const server = webdav();
  await context.route('**/dav/books/quire-sync.json', server.handle);
  await stubReads(page);
  await start(page);
  await importFiles(page, [epubFile({ title: 'Kept Safe', author: 'Storage Tests', rawChapters: chapters(2) })], 1);
  await librarySettings(page);
  await settingsButton(page, 'Sync').click();
  const panel = dialog(page, 'Sync');
  await panel.getByRole('button', { name: 'WebDAV', exact: true }).click();
  await panel.getByLabel('Folder URL').fill(folder(page));
  await panel.getByLabel('User name').fill(USER);
  await panel.getByLabel('Password', { exact: true }).fill(PASSWORD);
  await panel.getByRole('button', { name: 'Sign in to WebDAV' }).click();
  await expect(panel.getByRole('status')).toHaveText(/^Last synced on /);
  await panel.getByRole('button', { name: 'Back' }).click();
  await settingsButton(page, 'Back').click();
  await expect(settingsScreen(page)).toBeHidden();
  // a book open, so the view kept is that book
  await openBook(page, 'Kept Safe');
  await failLibrary(page, failure.fail, 1);
  await reload(page);
  await expectUnreadable(page, failure.text);
  const before = server.gets;
  // no request, write or call of the device's files is open (a sync reads its settings first) and the app has nothing
  // short pending: a sync would have been asked for (quire#1523)
  await ioDone(page);
  await quiet(page);
  expect(server.gets, 'no sync before the library is read').toBe(before);
  await expect(bookPage(page)).toBeHidden();
  if (failure.tryAgain) {
    await tryAgain(page).click();
    await expect.poll(() => server.gets, 'the sync runs once the retry ends').toBeGreaterThan(before);
    await pageShown(page);
  } else {
    // no retry is offered, so the run went on at the library and kept it as its view (quire.bats, _library_shown, #374):
    // the next start reads the library, syncs, and shows the library
    await expect(tryAgain(page)).toBeHidden();
    await reload(page);
    await expect.poll(() => server.gets, 'the sync runs once the next read ends').toBeGreaterThan(before);
    await expect(card(page, 'Kept Safe')).toBeVisible();
    await expect(bookPage(page)).toBeHidden();
  }
});

// Import is off while the library cannot be read, and looks it
test('Import looks disabled while the library cannot be read', async ({ page }, testInfo) => {
  const failure = lastingFailure(testInfo);
  await stubReads(page);
  await start(page);
  // with a book, so the bar's Import (a plus) is the one shown, as it is while the library cannot be read
  await importFiles(page, [epubFile({ title: 'Kept For Look', author: 'Storage Tests', rawChapters: chapters(1) })], 1);
  const look = () => page.locator('#import-button').evaluate(e => {
    const s = getComputedStyle(e);
    return { background: s.backgroundColor, color: s.color, cursor: s.cursor, height: e.getBoundingClientRect().height };
  });
  const readable = await look();
  expect(readable.cursor).not.toBe('not-allowed');
  await failLibrary(page, failure.fail);
  await reload(page);
  await expectUnreadable(page, failure.text);
  const off = await look();
  expect(off.cursor).toBe('not-allowed');
  expect(off.background).not.toBe(readable.background);
  expect(off.color).not.toBe(readable.color);
  // the same size, and its text still readable (muted on the card is proven 4.5:1)
  expect(off.height).toBe(readable.height);
});
