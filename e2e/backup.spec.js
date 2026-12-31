// Backup and restore: the library's state in one JSON file, put back
// into the library, and kept for a book that comes back later.

import { test, expect } from './fixtures.js';
import { readFileSync, writeFileSync } from 'node:fs';
import {
  showCollection, start, epubFile, rawFile, importFiles, card, cards, openBook, readBook, place, toLibrary,
  selectText, marks, chapters, dialog, menuItem, libraryMenu, bookMenu, importInput, openSettings, chooseInSortMenu, sortMenuChecked,
  selectionButton, selectionPick, colours, bookPage, pagedBook, showChrome, control,
  librarySettings, settingsButton, restoreInput, exportedBackup,
  readingSettings, openReadingSettings, importOffered, emptyTrash,
} from './helpers.js';
import { store } from './legacy-library.js';

const restored = page => dialog(page, 'Backup restored');
const refused = page => dialog(page, 'Backup');
const bg = async page => (await colours(page)).bg.join(',');

async function exportBackup(page) {
  await librarySettings(page);
  const text = await exportedBackup(page);
  await settingsButton(page, 'Back').click();
  return text;
}

async function restoreBackup(page, path) {
  await librarySettings(page);
  await restoreInput(page).setInputFiles([path]);
  await expect(page.getByRole('dialog')).toBeVisible();
}

// A reset with its Trash emptied: nothing of the library is left
async function factoryReset(page) {
  await librarySettings(page);
  await settingsButton(page, 'Remove all books').click();
  await expect(cards(page)).toHaveCount(0);
  await emptyTrash(page);
  await expect(importOffered(page)).toBeVisible();
  await expect(cards(page)).toHaveCount(0);
}

// The theme is Auto until a reader chooses one, and Auto is the night theme
// from 22:00 to 07:00 by the clock (#570): a test that reads the ground
// before and after something that takes a while (a restore) must not cross
// that hour on the runner's clock, so every test here starts at noon, the clock then running on.
test.beforeEach(async ({ context }) => {
  await context.clock.install({ time: new Date('2026-06-01T12:00:00Z') });
  await context.clock.resume();
});

test('a backup holds the settings, the books, their places and annotations', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, { title: 'Backed "Up"', author: 'Keeper', rawChapters: chapters(2) });
  await page.keyboard.press('ArrowRight');
  await expect.poll(async () => (await place(page)).p).toBe(2);
  await selectText(page, 0, 8);
  await selectionButton(page, 'Note').click();
  await dialog(page, 'Note').getByRole('textbox', { name: 'Note' }).fill('Line one\nwith "quotes" and ünïcode');
  await dialog(page, 'Note').getByRole('button', { name: 'Save' }).click();
  await selectText(page, 9, 14);
  await selectionPick(page, 'Underlined');
  await openSettings(page);
  await page.getByRole('slider', { name: 'Size' }).fill('24');
  await openReadingSettings(page, 'Look');
  await page.getByRole('slider', { name: 'Word spacing' }).fill('10');
  await page.keyboard.press('Escape');
  await toLibrary(page);
  const json = await exportBackup(page);
  const b = JSON.parse(json);
  expect(b.quire).toBe(2);
  // the version of Quire that wrote it, as About shows it (#219)
  expect(b.appVersion).toMatch(/^\d{4}\.\d{1,2}\.\d{1,2}\.\d+ \([0-9a-f]{7,}\)$/);
  expect(b.settings).toMatchObject({
    size: 24, lineHeight: 16, margins: 2, font: 'literata', theme: 'auto', sort: 'last-opened',
    align: 'ragged', hyphens: 'on', paragraphSpacing: 8, letterSpacing: 0, wordSpacing: 10, dimImages: 'dimmed', tapZones: 'sides', volumeKeys: 'volume', ruby: 'shown',
  });
  expect(b.books).toHaveLength(1);
  const book = b.books[0];
  expect(book).toMatchObject({ title: 'Backed "Up"', author: 'Keeper', shelf: 'shelf', chapter: 0, chapters: 2, done: 0 });
  expect(book.id).toMatch(/^[0-9a-f]{14}$/);
  expect(book.pages).toBeGreaterThan(1);
  expect(book.annotations).toHaveLength(2);
  expect(book.annotations[0]).toMatchObject({ kind: 'highlight', style: 'yellow', chapter: 0, note: 'Line one\nwith "quotes" and ünïcode' });
  expect(book.annotations[1]).toMatchObject({ kind: 'highlight', style: 'underline', chapter: 0, text: 'lorem' });
  expect(errors).toEqual([]);
});

test('a backup restored after a reset brings everything back, and a book imported later takes its record', async ({ page }) => {
  await start(page);
  const one = epubFile({ title: 'Kept One', author: 'A', rawChapters: chapters(2) });
  const two = epubFile({ title: 'Kept Two', author: 'B', rawChapters: chapters(2, 20, 'Bpar') });
  await importFiles(page, [one, two], 2);
  await openBook(page, 'Kept Two');
  for (let k = 0; k < 3; k++) await page.keyboard.press('ArrowRight');
  await expect.poll(async () => (await place(page)).p).toBe(4);
  const at = await place(page);
  await selectText(page, 0, 8);
  await selectionPick(page, 'Orange');
  const hl = await marks(page);
  await openSettings(page);
  const plain = await bg(page);
  await page.getByRole('button', { name: 'Sepia theme', exact: true }).click();
  await expect.poll(() => bg(page)).not.toBe(plain);
  await openReadingSettings(page, 'Page');
  await readingSettings(page).getByRole('button', { name: 'Justify text', exact: true }).click();
  await page.keyboard.press('Escape');
  // the place as the book is left: justified text can move a page's
  // first paragraph to the page before
  await expect(page.getByRole('dialog', { name: 'Reading settings' })).toBeHidden();
  const left = await place(page);
  expect(left.ch).toBe(at.ch);
  await toLibrary(page);
  const sepia = await bg(page);
  await bookMenu(page, 'Kept One');
  await menuItem(page, 'Hide').click();
  // the last sort order, Series
  await chooseInSortMenu(page, 'Series');
  const path = rawFile('quire-backup.json', await exportBackup(page));

  await factoryReset(page);
  expect(await bg(page)).not.toBe(sepia);
  // only book one comes back first
  await importFiles(page, [one], 1);
  // the library's order is its own, not a setting: changed by hand (an empty library has no sort to change)
  await chooseInSortMenu(page, 'Title');
  await restoreBackup(page, path);
  await expect(restored(page)).toContainText('Restored 1 book, 1 highlight or bookmark, your settings');
  // the book the library does not have is said, not counted as restored
  await expect(restored(page)).toContainText('1 book in the backup is not in your library');
  await restored(page).getByRole('button', { name: 'Done' }).click();
  await expect.poll(() => bg(page)).toBe(sepia);
  // book one is hidden again
  await expect(card(page, 'Kept One')).toHaveCount(0);
  // book two, imported after, takes its place and highlight back
  await importFiles(page, [two], 1);
  expect((await sortMenuChecked(page))[0]).toBe('Series');
  await openBook(page, 'Kept Two');
  expect(await place(page)).toEqual(left);
  await expect.poll(() => marks(page)).toEqual(hl);
  // in its style
  expect(await page.evaluate(() => CSS.highlights.has('bats-mark-3'))).toBe(true);
  // and the settings came back with the rest
  expect(await bookPage(page).locator('p').first().evaluate(e => getComputedStyle(e).textAlign)).toBe('justify');
});

test('a highlight\'s print page is in the backup, and a restore keeps it', async ({ page }) => {
  const errors = await start(page);
  const paged = pagedBook('Printed Backup', 'Print Tests');
  const file = epubFile(paged);
  await importFiles(page, [file], 1);
  await openBook(page, 'Printed Backup');
  await page.keyboard.press('End');
  await page.keyboard.press('ArrowRight');
  await expect.poll(async () => (await place(page)).ch).toBe(2);
  await selectText(page, 0, 8);
  await selectionButton(page, 'Highlight').click();
  await page.keyboard.press('End');
  await page.keyboard.press('ArrowRight');
  await expect.poll(async () => (await place(page)).ch).toBe(3);
  await selectText(page, 0, 8);
  await selectionButton(page, 'Highlight').click();
  await toLibrary(page);
  const json = await exportBackup(page);
  const [book] = JSON.parse(json).books;
  expect(book.annotations).toHaveLength(2);
  expect(book.annotations[0]).toMatchObject({ kind: 'highlight', chapter: 1, text: 'Para 2.0', printPage: '4' });
  // a highlight on no print page has no member for it
  expect(book.annotations[1]).toMatchObject({ kind: 'highlight', chapter: 2, text: 'Para 3.0' });
  expect(book.annotations[1]).not.toHaveProperty('printPage');
  const path = rawFile('quire-backup.json', json);

  await factoryReset(page);
  await importFiles(page, [file], 1);
  await restoreBackup(page, path);
  await expect(restored(page)).toContainText('Restored 1 book, 2 highlights and bookmarks, your settings');
  await restored(page).getByRole('button', { name: 'Done' }).click();
  // the restored highlight cites its page in the export, and is in the
  // next backup with it
  await openBook(page, 'Printed Backup');
  await showChrome(page);
  await control(page, 'Annotations').click();
  const panel = dialog(page, 'Annotations');
  const download = page.waitForEvent('download');
  await panel.getByRole('button', { name: 'Export', exact: true }).click();
  const md = readFileSync(await (await download).path(), 'utf8');
  expect(md).toMatch(/> Para 2\.0\n\n— Print Tests, \*Printed Backup\*, [^\n]+, page 4\n/);
  expect(md).toMatch(/> Para 3\.0\n\n— Print Tests, \*Printed Backup\*, [^\n,]+\n/);
  await panel.getByRole('button', { name: 'Close' }).click();
  await toLibrary(page);
  const [again] = JSON.parse(await exportBackup(page)).books;
  expect(again.annotations[0]).toMatchObject({ text: 'Para 2.0', printPage: '4' });
  expect(errors).toEqual([]);
});

// A highlight's CFIs (#903): made as its chapter is shown, carried by the backup (cfi, endCfi), restored from it, and in the
// Markdown export; a backup without them restores the highlight with none, and the chapter shown makes them again
test('a highlight\'s CFIs are in the backup and the export, a restore keeps them, and a backup without them restores none (#903)', async ({ page }) => {
  const errors = await start(page);
  const paged = pagedBook('Cfi Backup', 'Cfi Tests');
  const file = epubFile(paged);
  await importFiles(page, [file], 1);
  await openBook(page, 'Cfi Backup');
  await page.keyboard.press('End');
  await page.keyboard.press('ArrowRight');
  await expect.poll(async () => (await place(page)).ch).toBe(2);
  await selectText(page, 0, 8);
  await selectionButton(page, 'Highlight').click();
  await toLibrary(page);
  // the chapter shown again makes the CFIs of its highlights that have none
  await openBook(page, 'Cfi Backup');
  await expect.poll(async () => (await place(page)).ch).toBeGreaterThan(0);
  await toLibrary(page);
  const json = await exportBackup(page);
  const [book] = JSON.parse(json).books;
  expect(book.annotations).toHaveLength(1);
  expect(book.annotations[0]).toMatchObject({ kind: 'highlight', text: 'Para 2.0' });
  expect(book.annotations[0].cfi).toMatch(/^epubcfi\(\/6\/\d+!\/.+:\d+\)$/);
  expect(book.annotations[0].endCfi).toMatch(/^epubcfi\(\/6\/\d+!\/.+:\d+\)$/);
  const path = rawFile('quire-backup.json', json);

  // the restore keeps them: they are in the export and in the next backup
  await factoryReset(page);
  await importFiles(page, [file], 1);
  await restoreBackup(page, path);
  await expect(restored(page)).toContainText('Restored 1 book, 1 highlight or bookmark, your settings');
  await restored(page).getByRole('button', { name: 'Done' }).click();
  await toLibrary(page).catch(() => {});
  const [again] = JSON.parse(await exportBackup(page)).books;
  expect(again.annotations[0].cfi).toBe(book.annotations[0].cfi);
  expect(again.annotations[0].endCfi).toBe(book.annotations[0].endCfi);
  await openBook(page, 'Cfi Backup');
  await showChrome(page);
  await control(page, 'Annotations').click();
  const panel = dialog(page, 'Annotations');
  const download = page.waitForEvent('download');
  await panel.getByRole('button', { name: 'Export', exact: true }).click();
  const md = readFileSync(await (await download).path(), 'utf8');
  expect(md).toContain('**CFI:** `' + book.annotations[0].cfi + '` to `' + book.annotations[0].endCfi + '`');
  await panel.getByRole('button', { name: 'Close' }).click();
  await toLibrary(page);

  // a backup of a build without the members restores the highlight with none
  const bare = JSON.parse(json);
  for (const annotation of bare.books[0].annotations) { delete annotation.cfi; delete annotation.endCfi; }
  await factoryReset(page);
  await importFiles(page, [file], 1);
  await restoreBackup(page, rawFile('quire-backup-bare.json', JSON.stringify(bare)));
  await expect(restored(page)).toContainText('Restored 1 book, 1 highlight or bookmark, your settings');
  await restored(page).getByRole('button', { name: 'Done' }).click();
  const [none] = JSON.parse(await exportBackup(page)).books;
  expect(none.annotations).toHaveLength(1);
  expect(none.annotations[0]).toMatchObject({ kind: 'highlight', text: 'Para 2.0' });
  expect(none.annotations[0]).not.toHaveProperty('cfi');
  expect(none.annotations[0]).not.toHaveProperty('endCfi');
  // the export of the highlight restored without them gives it its CFIs: they are made from the chapter's text first
  await openBook(page, 'Cfi Backup');
  await showChrome(page);
  await control(page, 'Annotations').click();
  const barePanel = dialog(page, 'Annotations');
  const bareDownload = page.waitForEvent('download');
  await barePanel.getByRole('button', { name: 'Export', exact: true }).click();
  const bareMd = readFileSync(await (await bareDownload).path(), 'utf8');
  expect(bareMd).toContain('**CFI:** `' + book.annotations[0].cfi + '` to `' + book.annotations[0].endCfi + '`');
  await barePanel.getByRole('button', { name: 'Close' }).click();
  expect(errors).toEqual([]);
});

/** Whether a book's record holds the CFI text cfi (its cfip group, #903) */
const recordHolds = async (page, cfi) => Object.entries(await store(page))
  .some(([key, value]) => key.startsWith('library/book/') && String.fromCharCode(...Array.from(value)).includes(cfi));

// The CFI of the place a book is left at (#903): in the backup (placeCfi) once the reader has rested there; a restore whose place
// is taken puts the file's back, for a book imported after the restore too; a backup without the member restores the place with none
test('the CFI of a book\'s place is in the backup, a restore puts it back, and a backup without it restores none (#903)', async ({ page }) => {
  const errors = await start(page);
  const file = epubFile(pagedBook('Cfi Place Backup', 'Cfi Tests'));
  await importFiles(page, [file], 1);
  await openBook(page, 'Cfi Place Backup');
  await page.keyboard.press('End');
  await page.keyboard.press('ArrowRight');
  await expect.poll(async () => (await place(page)).ch).toBe(2);
  await expect.poll(() => recordHolds(page, 'epubcfi(/6/'), { timeout: 0 }).toBe(true);
  await toLibrary(page);
  const json = await exportBackup(page);
  const [book] = JSON.parse(json).books;
  expect(book.placeCfi).toMatch(/^epubcfi\(\/6\/\d+!\/.+\)$/);

  // a file's CFI, not one made here: the restore takes the file's place, and the CFI with it
  const cfi = 'epubcfi(/6/4!/4/2/1:3)';
  const other = JSON.parse(json);
  other.books[0].placeCfi = cfi;
  const otherPath = rawFile('quire-backup-cfi.json', JSON.stringify(other));
  await factoryReset(page);
  await importFiles(page, [file], 1);
  await restoreBackup(page, otherPath);
  await expect(restored(page)).toContainText('Restored 1 book');
  await restored(page).getByRole('button', { name: 'Done' }).click();
  await toLibrary(page).catch(() => {});
  expect(JSON.parse(await exportBackup(page)).books[0].placeCfi).toBe(cfi);

  // a book the library does not have keeps it until it is imported
  await factoryReset(page);
  await restoreBackup(page, otherPath);
  await expect(restored(page)).toContainText('1 book in the backup is not in your library');
  await restored(page).getByRole('button', { name: 'Done' }).click();
  await toLibrary(page).catch(() => {});
  await importFiles(page, [file], 1);
  await expect.poll(() => recordHolds(page, cfi), { timeout: 0 }).toBe(true);
  expect(JSON.parse(await exportBackup(page)).books[0].placeCfi).toBe(cfi);

  // a backup of a build without the member: the place is restored, with no CFI
  const bare = JSON.parse(json);
  delete bare.books[0].placeCfi;
  await factoryReset(page);
  await importFiles(page, [file], 1);
  await restoreBackup(page, rawFile('quire-backup-bare-place.json', JSON.stringify(bare)));
  await expect(restored(page)).toContainText('Restored 1 book');
  await restored(page).getByRole('button', { name: 'Done' }).click();
  await toLibrary(page).catch(() => {});
  const [none] = JSON.parse(await exportBackup(page)).books;
  expect(none).toMatchObject({ chapter: book.chapter, anchor: book.anchor });
  expect(none).not.toHaveProperty('placeCfi');
  expect(errors).toEqual([]);
});

test('a file that is not a backup is refused with a message', async ({ page }) => {
  await start(page);
  await restoreBackup(page, rawFile('notes.json', Buffer.from('{"hello": [1, 2, 3]}')));
  await expect(refused(page)).toContainText('not a Quire backup');
  await refused(page).getByRole('button', { name: 'Done' }).click();
  await restoreBackup(page, rawFile('broken.json', Buffer.from('{"quire":1,"books":[{"id":"00')));
  await expect(refused(page)).toContainText('not a Quire backup');
});

test('the same backup can be restored twice in a row', async ({ page }) => {
  await start(page);
  await importFiles(page, [epubFile({ title: 'Twice Restored', author: 'R' })], 1);
  const path = rawFile('twice.json', await exportBackup(page));
  await restoreBackup(page, path);
  await restored(page).getByRole('button', { name: 'Done' }).click();
  await restoreBackup(page, path);
  await expect(restored(page)).toBeVisible();
});

test('a backup holds the collections, and restoring it puts each book back in its own', async ({ page }) => {
  await start(page);
  const one = epubFile({ title: 'Grouped One', author: 'A' });
  const two = epubFile({ title: 'Grouped Two', author: 'B' });
  await importFiles(page, [one, two], 2);
  for (const [title, collection] of [['Grouped One', 'Poetry'], ['Grouped Two', 'Essays']]) {
    await bookMenu(page, title);
    await menuItem(page, 'Collections').click();
    await dialog(page, 'Collections').getByRole('button', { name: 'New collection' }).click();
    await dialog(page, 'New collection').getByRole('textbox', { name: 'Name' }).fill(collection);
    await dialog(page, 'New collection').getByRole('button', { name: 'Create' }).click();
    await dialog(page, 'Collections').getByRole('button', { name: 'Done' }).click();
  }
  const json = await exportBackup(page);
  const b = JSON.parse(json);
  expect(b.collections).toEqual(['Poetry', 'Essays']);
  expect(b.books.find(x => x.title === 'Grouped One').collections).toEqual([0]);
  expect(b.books.find(x => x.title === 'Grouped Two').collections).toEqual([1]);
  const path = rawFile('quire-backup.json', json);

  await factoryReset(page);
  await importFiles(page, [one, two], 2);
  await restoreBackup(page, path);
  await restored(page).getByRole('button', { name: 'Done' }).click();
  await showCollection(page, 'Essays');
  await expect(cards(page)).toHaveCount(1);
  await expect(card(page, 'Grouped Two')).toHaveCount(1);
  await showCollection(page, 'Poetry');
  await expect(card(page, 'Grouped One')).toHaveCount(1);
  await expect(cards(page)).toHaveCount(1);
});

// The Android app's plugins, each call kept; and a speech engine with
// voices (none says anything here)
async function deviceStubs(page) {
  await page.addInitScript(() => {
    window.calls = [];
    // which system bars are hidden (both, with no bar named)
    window.hidden = false;
    const call = name => a => { window.calls.push(name + (a ? ' ' + JSON.stringify(a) : '')); return Promise.resolve(); };
    window.Capacitor = { isNativePlatform: () => true, Plugins: {
      SystemBars: {
        hide: a => { window.hidden = true; return call('hide')(a); },
        show: a => { window.hidden = false; return call('show')(a); },
      },
      ScreenOrientation: { lock: call('lock'), unlock: call('unlock') },
      ScreenBrightness: { setBrightness: call('brightness') },
    } };
    window.SpeechSynthesisUtterance = class { constructor(text) { this.text = text; } };
    const voices = [
      { name: 'Reader', lang: 'en-US', voiceURI: 'reader-en', default: true },
      { name: 'Narrator', lang: 'en-GB', voiceURI: 'narrator-en', default: false },
    ];
    Object.defineProperty(window, 'speechSynthesis', { value: {
      getVoices: () => voices, speak() {}, cancel() {}, pause() {}, resume() {}, addEventListener() {},
    } });
  });
}

test('a backup holds reading aloud\'s speed and voices, the brightness, the rotation lock and full screen, a reset and its Undo carry them, and a restore puts them back', async ({ page }) => {
  await deviceStubs(page);
  await start(page);
  await readBook(page, { title: 'Device Backup', author: 'Keeper', rawChapters: chapters(1, 5) });
  await openReadingSettings(page, 'Read aloud');
  const sheet = readingSettings(page);
  await sheet.getByRole('combobox', { name: 'Reading speed' }).selectOption('1.5');
  await sheet.getByRole('combobox', { name: 'Voice' }).selectOption({ label: 'Narrator' });
  await openReadingSettings(page, 'Page');
  await sheet.getByRole('slider', { name: 'Brightness while reading' }).fill('37');
  await sheet.getByRole('button', { name: 'Lock rotation', exact: true }).click();
  await expect(sheet.getByRole('button', { name: 'Lock rotation', exact: true })).toHaveAttribute('aria-pressed', 'true');
  // full screen, kept by the app (#313)
  await sheet.getByRole('button', { name: 'Full screen while reading', exact: true }).click();
  await expect(sheet.getByRole('button', { name: 'Full screen while reading', exact: true })).toHaveAttribute('aria-pressed', 'true');
  await page.keyboard.press('Escape');
  await toLibrary(page);
  const json = await exportBackup(page);
  const b = JSON.parse(json);
  expect(b.settings).toMatchObject({ readingSpeed: 150, brightness: 37, rotationLocked: true, fullScreen: true, voices: { en: 'Narrator' } });
  // reset: out of full screen; its Undo: back in it (the system's bars
  // are shown in the library whatever is set, and hidden when a book is
  // read with its own bars away: quire#348)
  await librarySettings(page);
  await settingsButton(page, 'Reset reading settings').click();
  await expect.poll(() => page.evaluate(() => window.hidden)).toBe(false);
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect.poll(() => page.evaluate(() => window.hidden)).toBe(false);
  await settingsButton(page, 'Back').click();
  const undone = JSON.parse(await exportBackup(page));
  expect(undone.settings).toMatchObject({ rotationLocked: true, fullScreen: true });
  // reset, then restored
  await librarySettings(page);
  await settingsButton(page, 'Reset reading settings').click();
  await settingsButton(page, 'Back').click();
  await expect(page.getByRole('button', { name: 'Undo' })).toBeVisible();
  const reset = JSON.parse(await exportBackup(page));
  expect(reset.settings).toMatchObject({ readingSpeed: 100, brightness: 'system', rotationLocked: false, fullScreen: false, voices: {} });
  expect(await page.evaluate(() => window.hidden)).toBe(false);
  const path = rawFile('device-backup.json', json);
  await restoreBackup(page, path);
  await expect(restored(page)).toBeVisible();
  await restored(page).getByRole('button', { name: 'Done' }).click();
  await expect.poll(() => page.evaluate(() => window.calls.slice(-3))).toContain('brightness {"brightness":0.37}');
  await openBook(page, 'Device Backup');
  await openReadingSettings(page, 'Read aloud');
  await expect(sheet.getByRole('combobox', { name: 'Reading speed' })).toHaveValue('1.5');
  await expect(sheet.getByRole('combobox', { name: 'Voice' }).locator('option:checked')).toHaveText('Narrator');
  await openReadingSettings(page, 'Page');
  await expect(sheet.getByRole('slider', { name: 'Brightness while reading' })).toHaveValue('37');
  await expect(sheet.getByRole('button', { name: 'Same as device', exact: true })).toHaveAttribute('aria-pressed', 'false');
  await expect(sheet.getByRole('button', { name: 'Lock rotation', exact: true })).toHaveAttribute('aria-pressed', 'true');
  await expect(sheet.getByRole('button', { name: 'Full screen while reading', exact: true })).toHaveAttribute('aria-pressed', 'true');
  // the restored setting hides the bars when the book is read with its own away
  await page.keyboard.press('Escape');
  await page.keyboard.press('t');
  await expect.poll(() => page.evaluate(() => window.hidden)).toBe(true);
});

test('a restore can be undone: the settings, the notes and the places it replaced come back', async ({ page }) => {
  await start(page);
  await importFiles(page, [epubFile({ title: 'Undo Restore', author: 'A', rawChapters: chapters(2) })], 1);
  // the state the backup holds: no highlight, the plain theme
  const path = rawFile('quire-backup.json', await exportBackup(page));
  await openBook(page, 'Undo Restore');
  const plain = await bg(page);
  await openSettings(page);
  await page.getByRole('button', { name: 'Sepia theme', exact: true }).click();
  await expect.poll(() => bg(page)).not.toBe(plain);
  const sepia = await bg(page);
  await page.keyboard.press('Escape');
  await selectText(page, 0, 8);
  await selectionButton(page, 'Highlight').click();
  await expect.poll(() => marks(page)).toEqual({ size: 1, text: 'Para 1.0' });
  await toLibrary(page);
  await restoreBackup(page, path);
  await expect(restored(page)).toContainText('Restored 1 book, your settings');
  await restored(page).getByRole('button', { name: 'Done' }).click();
  // what the backup held is back: the plain theme, and no highlight
  await expect.poll(() => bg(page)).toBe(plain);
  await openBook(page, 'Undo Restore');
  await expect.poll(() => marks(page)).toEqual({ size: 0, text: '' });
  await toLibrary(page);
  // the Undo puts back what it replaced
  await page.getByRole('button', { name: 'Undo', exact: true }).click();
  await expect.poll(() => bg(page)).toBe(sepia);
  await openBook(page, 'Undo Restore');
  await expect.poll(() => marks(page)).toEqual({ size: 1, text: 'Para 1.0' });
});
