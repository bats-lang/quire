// A stored choice is written by its name (quire#1633), and read by it and by the number written before names (quire#1632,
// keyword: stored choice). A Quire of quire#1632 reads what is written here; one of before it does not see it, or refuses it, and
// goes on with the records it wrote (keyword: named key).
// e2e/old-libraries/d84a890e.json is what the build before names wrote, made by using it: its whole store (four books, one on
// each shelf, an annotation of each kind, and no setting at its default but those a browser does not keep) and the backup it
// exported of it; never regenerated, so that a number that changed its meaning is seen.

import { test, expect, onAndroid } from './fixtures.js';
import { readFileSync } from 'node:fs';
import { gunzipSync } from 'node:zlib';
import {
  start, libraryShown, rawFile, epubFile, importFiles, importInput, card, cards, openShelf, openBook, dialog, librarySettings, settingsButton, restoreInput, exportedBackup,
  libraryMenu, menuItem, reload, bookMenu, emptyTrash, showChrome, openSettings, toLibrary,
} from './helpers.js';
import { store, storeKeys, put, syncEnded, reloadSettled } from './legacy-library.js';
import { NAMES, SHELVES, i32, letters, named, bookRecord, storedChoices } from './stored-names.js';
import { webdav, folder, USER, PASSWORD } from './sync-stores.js';
import { savesNotKept } from './storage-stub.js';

// the app's words for a book's choice it does not know
const BOOK_CHOICE = "A newer Quire kept a book's shelf, cover or text direction that this one does not know";
// and for a record of a later form than this one writes, which it leaves as it is (keyword: newer form)
const KEPT = 'A newer Quire wrote some of what is stored here, so this one reads it and does not change it';

test.describe.configure({ mode: 'parallel' }); // parallel-tests: each test takes a worker's turn, not each file (quire#1468)

const old = JSON.parse(readFileSync(new URL('./old-libraries/d84a890e.json', import.meta.url), 'utf8'));

const CHOICES = Object.keys(NAMES);

/** The settings with each choice as named gives it from its member and its number */
const withChoices = (settings, named) => ({ ...settings, ...Object.fromEntries(CHOICES.map(key => [key, named(key, settings[key])])) });
const byName = (key, number) => NAMES[key][number];
/** What the app writes for the settings and the books of the old build's backup */
const settingsNow = withChoices(old.backup.settings, byName);
const booksNow = old.backup.books.map(book => ({ ...book, shelf: SHELVES[book.shelf] }));
/** The settings' record the app writes for them: a goal of the day is not in it, and the bookshelf's look is */
const { dailyGoal: _goal, ...recordMembers } = settingsNow;
const settingsRecord = { ...recordMembers, shelfLook: 'painted' };
/** The settings' record of names as an object, undefined when there is none */
const settingsStored = async page => {
  const { settings } = await store(page);
  return settings && JSON.parse(new TextDecoder().decode(Uint8Array.from(settings)));
};

const bytesOf = value => [...new TextEncoder().encode(JSON.stringify(value))];
const alert = page => page.getByRole('alert');
const restored = page => dialog(page, 'Backup restored');

/** The app started with exactly the keys of a store, which it has read: the library is shown once they are */
async function startWith(page, keys) {
  await start(page);
  await syncEnded(page);
  for (const key of Object.keys(await store(page))) await put(page, key, null);
  for (const [key, bytes] of Object.entries(keys)) await put(page, key, bytes);
  await reloadSettled(page);
  await expect(libraryShown(page)).toBeVisible();
}

async function backup(page) {
  await librarySettings(page);
  const text = await exportedBackup(page);
  await settingsButton(page, 'Back').click();
  return JSON.parse(text);
}

async function restore(page, content) {
  await librarySettings(page);
  await restoreInput(page).setInputFiles([rawFile('quire-backup.json', JSON.stringify(content))]);
  await expect(restored(page)).toBeVisible();
  const said = await restored(page).textContent();
  await restored(page).getByRole('button', { name: 'Done' }).click();
  return said;
}

// a backup of nothing but settings
const settingsOnly = settings => ({ quire: 1, settings });

test('the fixture has every choice off its default', () => {
  const defaults = { font: 0, theme: 0, align: 0, hyphens: 1, dimImages: 1, tapZones: 0, volumeKeys: 0, footerReadout: 0, scrolled: 2, columns: 0, ruby: 1,
    publisherSizes: 0, bookStyles: 0, look: 0, readingRuler: 0, readingRulerLines: 0, sort: 0, libraryGrid: 0, libraryFilter: 0 };
  expect(Object.keys(defaults).sort()).toEqual([...CHOICES].sort());
  for (const key of CHOICES) expect(old.backup.settings[key], key).not.toBe(defaults[key]);
  expect(old.backup.books.map(book => book.shelf).sort()).toEqual([0, 1, 2, 3]);
  expect(old.backup.books.flatMap(book => book.annotations).map(one => one.style ?? one.kind).sort()).toEqual(['bookmark', 'orange', 'underline', 'yellow']);
});

test('a library of the build before names opens with every setting, shelf and annotation as it was', async ({ page }) => {
  await startWith(page, old.store);
  await expect(cards(page)).toHaveCount(1);
  await expect(alert(page)).toBeHidden();
  const now = await backup(page);
  expect(now.settings).toEqual(settingsNow);
  const byId = books => Object.fromEntries(books.map(book => [book.id, book]));
  expect(byId(now.books)).toEqual(byId(booksNow));
  const kept = await store(page);
  expect(kept.set, 'the record is as it was').toEqual(old.store.set);
  expect(kept.settings, 'and none of names is made by reading').toBeUndefined();
});

test('a backup of the build before names restores every setting as it was', async ({ page }) => {
  await start(page);
  const said = await restore(page, settingsOnly(old.backup.settings));
  expect(said).not.toContain('not known');
  expect((await backup(page)).settings).toEqual(settingsNow);
});

test('a backup whose choices are names restores what their numbers do', async ({ page }) => {
  await start(page);
  const said = await restore(page, settingsOnly(withChoices(old.backup.settings, byName)));
  expect(said).toContain('your settings');
  expect(said).not.toContain('not known');
  expect((await backup(page)).settings).toEqual(settingsNow);
});

for (const { what, written } of [
  { what: 'a name', written: () => 'Chartreuse' },
  { what: 'a name longer than any there is', written: () => 'chartreuse-'.repeat(9) },
  { what: 'a number', written: () => 99 },
  { what: 'a number below zero', written: () => -1 },
  { what: 'neither a name nor a number', written: () => [1] },
]) {
  test(`a choice that is ${what} this version does not know leaves the setting as it was, and the restore counts it`, async ({ page }) => {
    await start(page);
    await restore(page, settingsOnly(old.backup.settings));
    const said = await restore(page, settingsOnly({ ...withChoices(old.backup.settings, written), size: 20 }));
    expect(said).toContain(`${CHOICES.length} choices in the backup are not known to this version of Quire, and left out.`);
    // what is known in the same file is taken
    expect((await backup(page)).settings).toEqual({ ...settingsNow, size: 20 });
  });
}

test('one choice not known is one, and the brightness and the speed not known are left as they were', async ({ page }) => {
  await start(page);
  await restore(page, settingsOnly(old.backup.settings));
  expect(await restore(page, settingsOnly({ look: 'Chartreuse' }))).toContain('1 choice in the backup is not known to this version of Quire, and left out.');
  expect(await restore(page, settingsOnly({ brightness: 'Chartreuse', readingSpeed: 110, wordsKept: 'Chartreuse' }))).toContain('3 choices in the backup are not known');
  expect((await backup(page)).settings).toEqual(settingsNow);
});

test('a settings record of names is read as its numbers are', async ({ page }) => {
  await startWith(page, { ...old.store, set: bytesOf({ ...withChoices(old.backup.settings, byName), shelfLook: 'painted' }) });
  await expect(cards(page)).toHaveCount(1);
  await expect(alert(page)).toBeHidden();
  const now = await backup(page);
  expect(now.settings).toEqual(settingsNow);
  // the record the app writes next is of the same names, the bookshelf's look with them
  await restore(page, settingsOnly({ size: 13 }));
  await expect.poll(() => settingsStored(page)).toEqual({ ...settingsRecord, size: 13 });
});

test('a settings record with a name not known is said, and is not written over', async ({ page }) => {
  const newer = bytesOf({ ...withChoices(old.backup.settings, byName), look: 'Chartreuse' });
  await startWith(page, { ...old.store, set: newer });
  await expect(alert(page)).toContainText('settings');
  // the rest of it is used
  expect((await backup(page)).settings).toEqual({ ...settingsNow, look: 'device' });
  await restore(page, settingsOnly({ size: 13 }));
  expect((await backup(page)).settings.size).toBe(13);
  expect((await store(page)).set).toEqual(newer);
});

/** A backup's one book, imported in this library, with what changed gives changed in it */
async function withBook(page, changed) {
  await importFiles(page, [epubFile({ title: 'Kept', author: 'A' })], 1);
  const now = await backup(page);
  return { ...now, books: [changed(now.books[0])] };
}
const LATER = Date.parse('2099-01-01T00:00:00Z');

for (const [name, shelf] of [['hidden', 'Hidden'], ['archived', 'Archived']]) {
  test(`a backup's book on the shelf ${name}, by its name, is put there`, async ({ page }) => {
    await start(page);
    const content = await withBook(page, book => ({ ...book, shelf: name, shelfModified: LATER }));
    expect(await restore(page, content)).not.toContain('not known');
    await expect(cards(page)).toHaveCount(0);
    await openShelf(page, shelf);
    await expect(card(page, 'Kept')).toBeVisible();
    expect((await backup(page)).books[0].shelf).toBe(name);
  });
}

test('a backup\'s book on a shelf not known stays where it is, and the restore counts it', async ({ page }) => {
  await start(page);
  const content = await withBook(page, book => ({ ...book, shelf: 'Chartreuse', shelfModified: LATER }));
  const hidden = { ...content, books: [{ ...content.books[0], shelf: 1 }] };
  await restore(page, hidden);
  await expect(cards(page)).toHaveCount(0);
  expect(await restore(page, content)).toContain('1 choice in the backup is not known to this version of Quire, and left out.');
  await openShelf(page, 'Hidden');
  await expect(card(page, 'Kept')).toBeVisible();
});

test('a backup\'s annotation of a kind or a style not known is left out, and the restore counts it', async ({ page }) => {
  await start(page);
  const [known] = old.backup.books.filter(book => book.annotations.length);
  const content = await withBook(page, book => ({ ...book, annotations: [
    ...known.annotations,
    { ...known.annotations[1], style: 'Chartreuse', offset: 2 },
    { ...known.annotations[0], kind: 'Chartreuse', offset: 3 },
  ] }));
  const said = await restore(page, content);
  expect(said).toContain('4 highlights and bookmarks');
  expect(said).toContain('2 choices in the backup are not known to this version of Quire, and left out.');
  const kinds = annotations => annotations.map(one => `${one.kind} ${one.style ?? ''} ${one.offset}`).sort();
  expect(kinds((await backup(page)).books[0].annotations)).toEqual(kinds(known.annotations));
});

// The records of bytes: a name is its length, a byte, and its bytes, where the number was

const largestFirst = number => i32(number).reverse(); // as "dicts" has its numbers
const long = text => { const bytes = letters(text); return [bytes.length & 255, bytes.length >> 8, ...bytes]; };

/** A "QA3" record of annotations as a "QA4" one, each kind by the name kindName gives its number */
function annotationsByName(record, kindName) {
  const out = [...letters('QA4\n'), ...record.slice(4, 8)];
  let at = 8 + 12 * record[4];
  out.push(...record.slice(8, at));
  while (at < record.length) {
    const text = record[at + 36] + 256 * record[at + 37];
    const note = record[at + 38 + text] + 256 * record[at + 39 + text];
    const label = record[at + 40 + text + note];
    const end = at + 41 + text + note + label;
    out.push(...named(kindName(record[at])), ...record.slice(at + 4, end));
    at = end;
  }
  return out;
}
const KINDS = ['bookmark', 'yellow', 'orange', 'underline'];
const annotationsKey = Object.keys(old.store).find(key => /^a[0-9a-f]{14}$/.test(key));

test('a book\'s annotations of kinds by name are read as those of numbers are', async ({ page }) => {
  await startWith(page, { ...old.store, [annotationsKey]: annotationsByName(old.store[annotationsKey], number => KINDS[number]) });
  await expect(cards(page)).toHaveCount(1);
  const annotations = books => books.flatMap(book => book.annotations);
  expect(annotations((await backup(page)).books)).toEqual(annotations(old.backup.books));
  // the reader reads them too, and has nothing to say of them
  await openBook(page, 'On Shelf');
  await expect(alert(page)).toBeHidden();
});

for (const { what, record } of [
  { what: 'a name', record: annotationsByName(old.store[annotationsKey], number => (number === 2 ? 'chartreuse' : KINDS[number])) },
  { what: 'a number', record: old.store[annotationsKey].map((byte, at) => (at === 8 ? 9 : byte)) },
]) {
  test(`a book's annotations with a kind that is ${what} not known are said, kept as they are, and no backup is made without them`, async ({ page }) => {
    await startWith(page, { ...old.store, [annotationsKey]: record });
    await librarySettings(page);
    await settingsButton(page, 'Export backup').click();
    await expect(page.getByText("The backup could not be made: a book's notes could not be read.")).toBeVisible();
    await page.keyboard.press('Escape');
    await settingsButton(page, 'Back').click();
    await openBook(page, 'On Shelf');
    await expect(alert(page)).toContainText("highlights and notes could not be read");
    expect((await store(page))[annotationsKey]).toEqual(record);
  });
}

/** The "dicts" record of four English dictionaries, each its name, its files' choice and its state as written gives them */
const dictionaryRecord = (version, written) => [...letters(version), ...largestFirst(1009), ...largestFirst(4),
  ...[['Alpha', 0, 0], ['Beta', 1, 0], ['Gamma', 2, 1], ['Delta', 3, 1]].flatMap(([name, files, state], at) =>
    [...largestFirst(1001 + at), ...largestFirst(0x6e65), ...written(files, state), ...named(name), 0])];
const FILES = ['plain', 'compressed', 'plain-synonyms', 'compressed-synonyms'];
const STATES = ['installed', 'trash'];
const dictionariesByNumber = dictionaryRecord('QDC1', (files, state) => [files + 4 * state]);

test('the dictionaries\' files and state by name are read as those of numbers are', async ({ page }) => {
  await startWith(page, { ...old.store, dicts: dictionaryRecord('QDC2', (files, state) => [...named(STATES[state]), ...named(FILES[files])]) });
  expect((await backup(page)).dictionaries.map(one => one.name)).toEqual(['Alpha', 'Beta']);
  await libraryMenu(page);
  await menuItem(page, 'Trash').click();
  await page.getByRole('group', { name: 'Gamma · English' }).getByRole('button', { name: 'Restore' }).click();
  // the record the app writes next has every one, by name: Gamma's state alone is another
  const restoredGamma = dictionaryRecord('QDC2', (files, state) => [...named(STATES[files === 2 ? 0 : state]), ...named(FILES[files])]);
  await expect.poll(async () => (await store(page)).dictionaries).toEqual(restoredGamma);
});

for (const { what, record } of [
  { what: 'a state', record: dictionaryRecord('QDC2', (files, state) => [...named(state ? 'chartreuse' : 'installed'), ...named(FILES[files])]) },
  { what: 'files', record: dictionaryRecord('QDC2', (files, state) => [...named(STATES[state]), ...named(files === 3 ? 'chartreuse' : FILES[files])]) },
  { what: 'a number', record: dictionariesByNumber.map((byte, at) => (at === 20 ? 8 : byte)) },
  { what: 'a version', record: [...letters('QDC9'), ...dictionariesByNumber.slice(4)] },
]) {
  test(`dictionaries with ${what} not known are said and kept as they are`, async ({ page }) => {
    await startWith(page, { ...old.store, dicts: record });
    await expect(alert(page)).toContainText('could not read your dictionaries');
    expect((await store(page)).dicts).toEqual(record);
  });
}

/** The keys of a device that syncs to the WebDAV folder, its store chosen as choice says */
const syncing = (page, choice) => ({ ...old.store, sync: choice, 'sync-webdav': [...letters('QS1\n'), ...long(folder(page)), ...long(USER), ...long(PASSWORD)] });

for (const [how, choice] of [['its number', [...letters('QS2\n'), 1]], ['its name', [...letters('QS3\n'), ...named('webdav')]]]) {
  test(`the store sync was set to, by ${how}, is synced to as the app opens`, async ({ page }) => {
    const server = webdav();
    await page.route('**/dav/books/quire-sync.json', server.handle);
    await start(page);
    await startWith(page, syncing(page, choice));
    await expect.poll(() => server.puts).toBeGreaterThan(0);
  });
}

test('a store sync was set to that is not known is said, nothing is synced, and it is kept as it is', async ({ page }) => {
  const server = webdav();
  await page.route('**/dav/books/quire-sync.json', server.handle);
  await start(page);
  await syncEnded(page);
  const choice = [...letters('QS3\n'), ...named('chartreuse')];
  for (const [key, bytes] of Object.entries({ ...syncing(page, choice), 'sync-state': null, 'sync-last': null })) await put(page, key, bytes);
  await reload(page);
  await expect(alert(page)).toContainText('A newer Quire chose where this device syncs to, so sync is off here. Update Quire.');
  const kept = await store(page);
  expect(kept.sync).toEqual(choice);
  expect(kept['sync-last'], 'not synced to the backed-up file either').toBeUndefined();
  expect(server.gets + server.puts).toBe(0);
});

/** What the Sync screen says with a "sync-state" record, or with one of names ("sync-last") too */
async function syncStatus(page, record, others = {}) {
  await startWith(page, { ...old.store, 'sync-state': null });
  for (const [key, bytes] of Object.entries({ 'sync-state': record, 'sync-last': null, ...others })) await put(page, key, bytes);
  await reload(page);
  await librarySettings(page);
  await settingsButton(page, 'Sync').click();
  const status = dialog(page, 'Sync').getByRole('status');
  await expect(status).not.toHaveText('');
  return status.textContent();
}

/** The record of how the last sync ended: with its number, and by its name */
const numbered = result => [...letters('QS1\n'), ...i32(7), ...i32(29671920), ...i32(result), ...i32(0)];
const byResultName = name => [...letters('QS2\n'), ...i32(7), ...i32(29671920), ...i32(0), ...named(name)];

test('how the last sync ended, by its name, is read as by its number', async ({ page }, testInfo) => {
  test.skip(testInfo.project.name === 'android', 'the Android app syncs as it opens, so its state is that of this sync');
  const canceled = await syncStatus(page, numbered(17));
  expect(canceled).not.toBe('Sync is off.');
  expect(await syncStatus(page, byResultName('sign-in-canceled'))).toBe(canceled);
  const notKnown = 'Sync is off. How the last sync ended is not known to this version of Quire.';
  expect(await syncStatus(page, byResultName('chartreuse'))).toBe(notKnown);
  expect(await syncStatus(page, numbered(99))).toBe(notKnown);
});

// The library's records: a book's choices by name are in its "name" group, beside their numbers

/** The key of a book of the old library, by its title */
const recordKey = title => `library/book/${old.backup.books.find(book => book.title === title).id}`;

/** The old library with the book On Shelf's record so changed, opened */
async function startWithBook(page, choices) {
  const key = recordKey('On Shelf');
  await startWith(page, { ...old.store, [key]: bookRecord(old.store[key], choices) });
  return key;
}
const titleOf = page => card(page, 'On Shelf').getByText('On Shelf', { exact: true });
const RTL = 2 + 4 * 3; // the title right to left, the author by its first strong character

test('a book\'s shelf, cover and text direction are read by their names', async ({ page }) => {
  await startWithBook(page, { shelf: -1, cover: -1, directions: -1, names: ['hidden', 'none', 'rtl', 'auto'] });
  await expect(cards(page)).toHaveCount(0);
  await expect(alert(page)).toBeHidden();
  await openShelf(page, 'Hidden');
  await expect(titleOf(page)).toHaveAttribute('dir', 'rtl');
  expect((await backup(page)).books.find(book => book.title === 'On Shelf').shelf).toBe('hidden');
});

test('a book\'s shelf, cover and text direction are read by the numbers written before names', async ({ page }) => {
  await startWithBook(page, { shelf: 2, cover: 0, directions: RTL });
  await expect(cards(page)).toHaveCount(0);
  await expect(alert(page)).toBeHidden();
  await openShelf(page, 'Archived');
  await expect(titleOf(page)).toHaveAttribute('dir', 'rtl');
});

test('a book\'s shelf whose number an older Quire changed beside the name is the number\'s', async ({ page }) => {
  await startWithBook(page, { shelf: 2, names: ['hidden', null, null, null] });
  await expect(alert(page)).toBeHidden();
  await openShelf(page, 'Archived');
  await expect(card(page, 'On Shelf')).toBeVisible();
});

for (const { what, choices } of [
  { what: 'shelf by its name', choices: { shelf: -1, names: ['lent', null, null, null] } },
  { what: 'shelf by its number', choices: { shelf: 9 } },
  { what: 'cover by its name', choices: { cover: -1, names: [null, 'heif', null, null] } },
  { what: 'cover by its number', choices: { cover: 9 } },
  { what: 'text direction by its name', choices: { directions: -1, names: [null, null, 'vertical', 'ltr'] } },
  { what: 'text direction by its number', choices: { directions: 64 } },
]) {
  test(`a book's ${what}, not known, is said, and a save of the book keeps it as it was`, async ({ page }) => {
    const key = await startWithBook(page, choices);
    await expect(alert(page)).toContainText(BOOK_CHOICE);
    await expect(card(page, 'On Shelf')).toBeVisible();
    const before = (await store(page))[key];
    await bookMenu(page, 'On Shelf');
    await menuItem(page, 'Add to Want to read').click();
    await expect.poll(async () => (await store(page))[key]).not.toEqual(before);
    const after = (await store(page))[key];
    // a record without names is written with none
    expect(storedChoices(after)).toEqual(storedChoices(before));
  });
}

test('a book on a shelf not known, moved by the reader, is on the shelf the reader chose, and its cover not known stays', async ({ page }) => {
  const key = await startWithBook(page, { shelf: -1, cover: -1, names: ['lent', 'heif', null, null] });
  await expect(alert(page)).toContainText(BOOK_CHOICE);
  await bookMenu(page, 'On Shelf');
  await menuItem(page, 'Hide').click();
  await expect.poll(async () => storedChoices((await store(page))[key]).names).toEqual(['hidden', 'heif', 'unset', 'unset'].flatMap(named));
  // no number stands beside a name
  expect(storedChoices((await store(page))[key]).shelf).toEqual(i32(-1));
});

test('a book on a shelf not known is in a backup without a shelf, and the backup leaves it there', async ({ page }) => {
  const key = await startWithBook(page, { shelf: -1, names: ['lent', null, null, null] });
  await expect(alert(page)).toContainText(BOOK_CHOICE);
  const content = await backup(page);
  const book = content.books.find(one => one.title === 'On Shelf');
  expect(book).not.toHaveProperty('shelf');
  expect(book).not.toHaveProperty('shelfModified');
  await restore(page, content);
  expect(storedChoices((await store(page))[key])).toEqual({ ...storedChoices(old.store[key]), shelf: i32(-1), names: [...named('lent'), 0, 0, 0] });
});

// The record kept for a book that is not in the library ("unimported/" and its id, or "o" and it before names), taken as the book is
// imported

const keptBook = epubFile({ title: 'Kept', author: 'A' });
const orphanNumbers = shelf => [shelf, 100, 0, 0, 0, 0, 0, -1, 0, -1, -1, -1, -1, 5, -1, -1, -1, 0].flatMap(i32);
const orphanByName = (number, name) => [...letters('QO2\n'), ...orphanNumbers(number), 0, ...named(name)];
const orphanByNumber = number => [...letters('QO1\n'), ...orphanNumbers(number)];

/** The book imported where its record is already kept, and one under the key of names too where given; the record's key */
async function importOverOrphan(page, record, namedRecord = null) {
  await start(page);
  await importFiles(page, [keptBook], 1);
  const { id } = (await backup(page)).books[0];
  const key = 'o' + id;
  await startWith(page, { [key]: record, ...(namedRecord && { ['unimported/' + id]: namedRecord }) });
  await importInput(page).setInputFiles([keptBook]);
  await expect.poll(async () => Object.keys(await store(page)).some(one => one.startsWith('library/book/'))).toBe(true);
  return key;
}

for (const [how, record, shelf] of [
  ['its name', orphanByName(-1, 'hidden'), 'Hidden'], ['its number', orphanByNumber(2), 'Archived'], ['its number in a record of names', orphanByName(2, ''), 'Archived'],
]) {
  test(`a book imported again is on the shelf its kept record has by ${how}`, async ({ page }) => {
    const key = await importOverOrphan(page, record);
    await openShelf(page, shelf);
    await expect(card(page, 'Kept')).toBeVisible();
    await expect(alert(page)).toBeHidden();
    await expect.poll(async () => Object.keys(await store(page))).not.toContain(key);
  });
}

for (const { what, record, said } of [
  { what: 'a shelf not known by its name', record: orphanByName(-1, 'lent'), said: BOOK_CHOICE },
  { what: 'a shelf not known by its number', record: orphanByNumber(9), said: BOOK_CHOICE },
  { what: 'a version not known', record: [...letters('QO9\n'), ...orphanNumbers(1)], said: 'was written by a newer Quire' },
]) {
  test(`a book imported again whose kept record is of ${what} is said, and the record stays`, async ({ page }) => {
    const key = await importOverOrphan(page, record);
    await expect(alert(page)).toContainText(said);
    await expect(card(page, 'Kept')).toBeVisible();
    expect((await store(page))[key]).toEqual(record);
  });
}

/** The record kept for a restored backup's book that is not in the library, its shelf as given */
async function keptOf(page, shelf) {
  await start(page);
  await importFiles(page, [keptBook], 1);
  const content = await backup(page);
  const { shelf: _shelf, ...book } = content.books[0];
  await startWith(page, {});
  const said = await restore(page, { ...content, books: [shelf === undefined ? book : { ...book, shelf, shelfModified: LATER }] });
  const key = 'unimported/' + book.id;
  const record = (await store(page))[key];
  expect(record.slice(0, 4)).toEqual(letters('QO2\n'));
  // its numbers, the shelf's first, then the place's CFI and the shelf's name, each after its length
  return { said, key, record, number: record.slice(4, 8), name: record.slice(77 + record[76]) };
}
const LEFT_OUT = '1 choice in the backup is not known to this version of Quire, and left out.';

for (const [how, shelf, name] of [['its name', 'archived', 'archived'], ['its number, in a backup of before names,', 2, 'archived'], ['none', undefined, '']]) {
  test(`a backup's book that is not in the library is kept with its shelf's name, where the backup has ${how}`, async ({ page }) => {
    const kept = await keptOf(page, shelf);
    expect(kept.said).not.toContain('not known');
    expect(kept.name).toEqual(named(name));
    expect(kept.number).toEqual(i32(-1));
    await importInput(page).setInputFiles([keptBook]);
    if (name) {
      await expect.poll(async () => Object.keys(await store(page)).some(one => one.startsWith('library/book/'))).toBe(true);
      await openShelf(page, 'Archived');
    }
    await expect(card(page, 'Kept')).toBeVisible();
    await expect(alert(page)).toBeHidden();
  });
}

for (const { what, shelf, name } of [
  { what: 'a name', shelf: 'Chartreuse', name: 'Chartreuse' },
  { what: 'a name longer than any there is', shelf: 'chartreuse-'.repeat(9), name: 'not-known' },
  { what: 'a number', shelf: 9, name: 'not-known' },
  { what: 'neither a name nor a number', shelf: true, name: 'not-known' },
]) {
  test(`a backup's book that is not in the library, on a shelf not known by ${what}, is kept so, and its import says it and leaves the record`, async ({ page }) => {
    const kept = await keptOf(page, shelf);
    expect(kept.said).toContain(LEFT_OUT);
    expect(kept.name).toEqual(named(name));
    expect(kept.number).toEqual(i32(-1));
    await importInput(page).setInputFiles([keptBook]);
    await expect(alert(page)).toContainText(BOOK_CHOICE);
    await expect(card(page, 'Kept')).toBeVisible();
    expect((await store(page))[kept.key]).toEqual(kept.record);
  });
}

// What is written: each choice by its name, in every record (quire#1633)

// what the places of the numbers hold beside names, no choice's number
const NO_NUMBER = { shelf: i32(-1), cover: i32(-1), directions: i32(-1) };

test('the settings\' record is written by names, once a setting changes, and the app opened again has the same settings', async ({ page }) => {
  await startWith(page, old.store);
  await restore(page, settingsOnly({ size: 13 }));
  await expect.poll(() => settingsStored(page)).toEqual({ ...settingsRecord, size: 13 });
  expect((await store(page)).set, 'the record of before names is as it was').toEqual(old.store.set);
  await reloadSettled(page);
  await expect(alert(page)).toBeHidden();
  expect((await backup(page)).settings).toEqual({ ...settingsNow, size: 13 });
});

test('a book imported has its shelf, its cover and its directions by name, and no number beside them', async ({ page }) => {
  await start(page);
  await importFiles(page, [keptBook], 1);
  const key = 'library/book/' + (await backup(page)).books[0].id;
  const record = (await store(page))[key];
  expect(storedChoices(record)).toEqual({ ...NO_NUMBER, names: ['shelf', 'none', 'unset', 'unset'].flatMap(named) });
  expect(record.slice(5, 7), 'a Quire of before names refuses it').toEqual([2, 2]);
});

test('a book of before names keeps its numbers until its shelf changes, and has then every choice by its name, in a record of version 2', async ({ page }) => {
  await startWith(page, old.store);
  const key = recordKey('On Shelf');
  expect((await store(page))[key]).toEqual(old.store[key]);
  await bookMenu(page, 'On Shelf');
  await menuItem(page, 'Hide').click();
  await expect.poll(async () => storedChoices((await store(page))[key])).toEqual({ ...NO_NUMBER, names: ['hidden', 'none', 'unset', 'unset'].flatMap(named) });
  expect((await store(page))[key].slice(5, 7)).toEqual([2, 2]);
  // the books not changed are as the build before names wrote them
  const kept = await store(page);
  for (const other of Object.keys(old.store).filter(one => one.startsWith('library/book/') && one !== key)) expect(kept[other], other).toEqual(old.store[other]);
  await reloadSettled(page);
  await expect(alert(page)).toBeHidden();
  await openShelf(page, 'Hidden');
  await expect(card(page, 'On Shelf')).toBeVisible();
});

test('a book whose names were lost with their group is on the shelf by default, said as damaged, and is written by name again', async ({ page }) => {
  const key = await startWithBook(page, { shelf: -1, cover: -1, directions: -1 });
  await expect(card(page, 'On Shelf')).toBeVisible();
  await expect(alert(page)).toContainText('Some details of your library were damaged');
  await bookMenu(page, 'On Shelf');
  await menuItem(page, 'Hide').click();
  await expect.poll(async () => storedChoices((await store(page))[key])).toEqual({ ...NO_NUMBER, names: ['hidden', 'none', 'unset', 'unset'].flatMap(named) });
});

/** The kinds of the annotations in a "QA4" record, by their names */
function annotationKinds(record) {
  const kinds = [];
  for (let at = 8 + 12 * record[4]; at < record.length;) {
    kinds.push(String.fromCharCode(...record.slice(at + 1, at + 1 + record[at])));
    at += 1 + record[at] + 32;
    at += 2 + record[at] + 256 * record[at + 1];
    at += 2 + record[at] + 256 * record[at + 1];
    at += 1 + record[at];
  }
  return kinds.sort();
}

test('a book\'s annotations are written with the names of their kinds, once one is made', async ({ page }) => {
  await startWith(page, old.store);
  const [known] = old.backup.books.filter(book => book.annotations.length);
  // a book's annotations in a backup are put in place of its own, so the one more comes with them
  const more = { ...known.annotations[1], style: 'orange', offset: 2 };
  await restore(page, { ...old.backup, settings: {}, books: [{ ...known, annotations: [...known.annotations, more] }] });
  await expect.poll(async () => annotationKinds((await store(page))[annotationsNamedKey] ?? [])).toEqual(['bookmark', 'orange', 'orange', 'underline', 'yellow']);
  const kept = await store(page);
  expect(kept[annotationsNamedKey].slice(0, 4)).toEqual(letters('QA4\n'));
  expect(kept[annotationsKey], 'the record of before names is as it was').toEqual(old.store[annotationsKey]);
});

test('the last sync and the sync file\'s shelves are written by name, the file of version 2', async ({ page }) => {
  const server = webdav();
  await page.route('**/dav/books/quire-sync.json', server.handle);
  await start(page);
  await startWith(page, syncing(page, [...letters('QS2\n'), 1]));
  await expect.poll(() => server.puts).toBeGreaterThan(0);
  await syncOver(page);
  const state = (await store(page))['sync-last'];
  expect(state.slice(0, 4)).toEqual(letters('QS2\n'));
  expect(state.slice(16)).toEqual(named('synced'));
  expect(server.json().quire).toBe(2);
  expect(Object.fromEntries(server.json().books.map(book => [book.title, book.shelf]))).toEqual(Object.fromEntries(booksNow.map(book => [book.title, book.shelf])));
});

/** Sync's screen, opened from the library */
async function openSync(page) {
  await librarySettings(page);
  await settingsButton(page, 'Sync').click();
  return dialog(page, 'Sync');
}

/** The WebDAV folder chosen on sync's screen */
async function chooseWebdav(page) {
  const sync = dialog(page, 'Sync');
  await sync.getByRole('button', { name: 'WebDAV', exact: true }).click();
  await sync.getByLabel('Folder URL').fill(folder(page));
  await sync.getByLabel('User name').fill(USER);
  await sync.getByLabel('Password', { exact: true }).fill(PASSWORD);
  await sync.getByRole('button', { name: 'Sign in to WebDAV' }).click();
}

test('the store sync is set to is written by its name, under the key of names', async ({ page }) => {
  const server = webdav();
  await page.route('**/dav/books/quire-sync.json', server.handle);
  await start(page);
  await syncEnded(page);
  await openSync(page);
  await chooseWebdav(page);
  await expect.poll(async () => (await store(page))['sync-store']).toEqual([...letters('QS3\n'), ...named('webdav')]);
  expect((await store(page)).sync, 'nothing is written where a Quire of before names looks').toBeUndefined();
});

// The stored bytes themselves, of each kind of record that holds a choice: each choice is one of its names there, and what is a
// number is no choice. Nothing here is read by the app, so a choice written by its number is seen though every reader takes it

const IMAGE_TYPES = ['none', 'png', 'jpeg', 'gif', 'svg', 'webp', 'jxl'];
const DIRECTIONS = ['unset', 'ltr', 'rtl', 'auto'];
const SHELF_LOOKS = ['dark-wood', 'pale-wood', 'painted'];
const STORES = ['none', 'webdav', 'android', 'backup', 'dropbox', 'fastmail'];
/** The members that are numbers as they are quantities, dates, places and marks: any other that is a number is a choice's */
const QUANTITIES = {
  settings: ['size', 'lineHeight', 'margins', 'paragraphSpacing', 'letterSpacing', 'wordSpacing', 'readingSpeed', 'brightness', 'narrationSpeed', 'dailyGoal'],
  book: ['added', 'opened', 'chapter', 'chapters', 'page', 'pages', 'anchor', 'size', 'done', 'readMinutes', 'readPages', 'finished',
    'shelfModified', 'collectionsModified', 'finishedModified', 'placeModified', 'placeDevice', 'progressWeighted'],
  annotation: ['modified', 'chapter', 'node', 'offset', 'endNode', 'endOffset', 'page', 'time'],
};

/** One of names is at record[at], after its length, a byte: where it ends */
function nameAt(record, at, names, what) {
  const end = at + 1 + record[at];
  expect(names, what).toContain(String.fromCharCode(...record.slice(at + 1, end)));
  return end;
}
function onlyQuantities(object, quantities, what) {
  const numbers = Object.keys(object).filter(key => typeof object[key] === 'number');
  expect(numbers.filter(key => !quantities.includes(key)), `${what}: numbers that are no quantity`).toEqual([]);
}
function settingsAreNames(settings, what) {
  onlyQuantities(settings, QUANTITIES.settings, what);
  for (const key of CHOICES) expect(NAMES[key], `${what}: ${key}`).toContain(settings[key]);
}
/** The books of a backup or of the sync file */
function booksAreNames(books, what) {
  for (const book of books) {
    onlyQuantities(book, QUANTITIES.book, `${what}: ${book.title}`);
    expect([...SHELVES, 'not-known'], `${what}: the shelf of ${book.title}`).toContain(book.shelf);
    for (const one of book.annotations) {
      onlyQuantities(one, QUANTITIES.annotation, `${what}: an annotation`);
      expect(KINDS, `${what}: an annotation`).toContain(one.kind === 'highlight' ? one.style : one.kind);
    }
  }
}

test('no choice is a number in what is stored: the bytes of each kind of record have its name', async ({ page }) => {
  const server = webdav();
  await page.route('**/dav/books/quire-sync.json', server.handle);
  // a sync file of before names, with books this device does not have: one on a shelf by its number, one by a number no shelf has
  const away = (id, title, shelf) => ({ ...old.backup.books[2], id, title, shelf });
  const books = [away('0000000000a001', 'Away', 2), away('0000000000a002', 'Away on no shelf', 9)];
  server.body = JSON.stringify({ quire: 1, sync: 1, collections: [], devices: [], books });
  await start(page);
  // everything read is by number
  await startWith(page, { ...old.store, dicts: dictionariesByNumber });
  await openShelf(page, 'Trash');
  await page.getByRole('group', { name: 'Gamma · English' }).getByRole('button', { name: 'Restore' }).click();
  await expect.poll(async () => Boolean((await store(page)).dictionaries)).toBe(true);
  await reloadSettled(page);
  // and so is all of a backup restored: the settings, each book's shelf, and that of a book not in the library
  const moved = old.backup.books.map(book => ({ ...book, shelf: 2, shelfModified: LATER }));
  await restore(page, { ...old.backup, settings: { ...old.backup.settings, size: 13 }, books: [...moved, away('0000000000a003', 'Kept', 1)] });
  const exported = await backup(page);
  await librarySettings(page);
  await settingsButton(page, 'Sync').click();
  const sync = dialog(page, 'Sync');
  await sync.getByRole('button', { name: 'WebDAV', exact: true }).click();
  await sync.getByLabel('Folder URL').fill(folder(page));
  await sync.getByLabel('User name').fill(USER);
  await sync.getByLabel('Password', { exact: true }).fill(PASSWORD);
  await sync.getByRole('button', { name: 'Sign in to WebDAV' }).click();
  await expect.poll(() => server.puts).toBeGreaterThan(0);
  await syncOver(page);
  const kept = await store(page);
  const keysOf = pattern => Object.keys(kept).filter(key => pattern.test(key));

  // the settings
  const settings = JSON.parse(new TextDecoder().decode(Uint8Array.from(kept.settings)));
  settingsAreNames(settings, 'the settings');
  expect(SHELF_LOOKS, 'the bookshelf\'s look').toContain(settings.shelfLook);

  // the dictionaries: each its number and its language, its state and its files, its name and its types
  expect(kept.dictionaries.slice(0, 4)).toEqual(letters('QDC2'));
  let at = 12;
  for (let count = 0; count < 4; count++) {
    at = nameAt(kept.dictionaries, at + 8, STATES, 'a dictionary\'s state');
    at = nameAt(kept.dictionaries, at, FILES, 'a dictionary\'s files');
    at += 1 + kept.dictionaries[at];
    at += 1 + kept.dictionaries[at];
  }
  expect(at, 'the dictionaries\' end').toBe(kept.dictionaries.length);

  // the store sync is set to, and how the last sync ended
  expect(kept['sync-store'].slice(0, 4)).toEqual(letters('QS3\n'));
  expect(nameAt(kept['sync-store'], 4, STORES, 'the store sync is set to')).toBe(kept['sync-store'].length);
  expect(kept['sync-last'].slice(0, 4)).toEqual(letters('QS2\n'));
  expect(nameAt(kept['sync-last'], 16, ['synced'], 'how the last sync ended')).toBe(kept['sync-last'].length);

  // a book's annotations
  expect(keysOf(/^annotations\//)).toContain(annotationsNamedKey);
  for (const key of keysOf(/^annotations\//)) {
    expect(kept[key].slice(0, 4), key).toEqual(letters('QA4\n'));
    for (const kind of annotationKinds(kept[key])) expect(KINDS, key).toContain(kind);
  }

  // the records of the books that are not in the library: the backup's, and the sync file's
  expect(keysOf(/^unimported\//).sort()).toEqual(['a001', 'a002', 'a003'].map(end => 'unimported/0000000000' + end));
  for (const key of keysOf(/^unimported\//)) {
    expect(kept[key].slice(0, 4), key).toEqual(letters('QO2\n'));
    expect(kept[key].slice(4, 8), `${key}: the shelf's number`).toEqual(i32(-1));
    expect(nameAt(kept[key], 77 + kept[key][76], [...SHELVES, 'not-known'], key)).toBe(kept[key].length);
  }

  // the library's records
  expect(keysOf(/^library\/book\//)).toHaveLength(4);
  for (const key of keysOf(/^library\/book\//)) {
    const { names, ...numbers } = storedChoices(kept[key]);
    expect(numbers, key).toEqual(NO_NUMBER);
    let end = 0;
    for (const known of [SHELVES, IMAGE_TYPES, DIRECTIONS, DIRECTIONS]) end = nameAt(names, end, known, key);
    expect(end, key).toBe(names.length);
  }

  // a backup, and the sync file: this device's books, and those it does not have
  settingsAreNames(exported.settings, 'the backup\'s settings');
  expect(exported.books).toHaveLength(4);
  booksAreNames(exported.books, 'the backup');
  const file = server.json();
  booksAreNames(file.books, 'the sync file');
  const shelves = Object.fromEntries(file.books.map(book => [book.id, book.shelf]));
  expect([file.books.length, shelves['0000000000a001'], shelves['0000000000a002']]).toEqual([6, 'archived', 'not-known']);
  // but for its shelf, a book copied is as the file had it
  expect(file.books.find(book => book.id === books[0].id)).toEqual({ ...books[0], shelf: 'archived' });
});

// The accessibility record of a book (keyword: a11y-words, quire#1653): each feature and its level are written by their words, in front of
// the summary; what a reordering of the features would move, a bit's position, is not stored
const A11Y_WORDS = ['transformable', 'alternative-text', 'long-description', 'sufficient-text', 'textual-mode', 'visual-mode', 'no-hazards', 'flashing',
  'motion-simulation', 'sound', 'no-flashing-hazard', 'no-motion-hazard', 'no-sound-hazard', 'hazards-unknown', 'table-of-contents', 'term-index',
  'structural-navigation', 'page-navigation', 'math-markup', 'transcript', 'captions', 'metadata-known', 'no-level', 'level-a', 'level-aa', 'level-aaa'];

/** What a book of these tests says of its accessibility, in its OPF */
const A11Y_METADATA = `    <meta property="schema:accessMode">textual</meta>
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

/** The keys of the accessibility records, in the form of words */
const wordRecords = page => storeKeys(page, /^z[0-9a-f]{14}$/);

test('a book\'s accessibility record is the words of its features and level, then its summary, and no bits', async ({ page }) => {
  await start(page);
  await importFiles(page, [epubFile({ title: 'Accessible', author: 'A', metadata: A11Y_METADATA })], 1);
  await expect.poll(() => wordRecords(page)).toHaveLength(1);
  const kept = await store(page);
  expect(Object.keys(kept).filter(key => /^y[0-9a-f]{14}$/.test(key)), 'the record of bits is not written').toEqual([]);
  const record = kept[(await wordRecords(page))[0]];
  const words = [];
  let at = 0;
  while (record[at] !== 0) {
    words.push(String.fromCharCode(...record.slice(at + 1, at + 1 + record[at])));
    at += 1 + record[at];
  }
  for (const word of words) expect(A11Y_WORDS, 'a stored word').toContain(word);
  expect([...words].sort()).toEqual(['alternative-text', 'level-aa', 'metadata-known', 'no-hazards', 'structural-navigation', 'sufficient-text', 'table-of-contents',
    'textual-mode', 'transformable', 'visual-mode']);
  expect(String.fromCharCode(...record.slice(at + 1))).toBe('Images are described; no hazards & no tables.');
});

test('a book imported before its accessibility record was words is given one when it is opened', async ({ page }) => {
  await start(page);
  await importFiles(page, [epubFile({ title: 'Accessible', author: 'A', metadata: A11Y_METADATA })], 1);
  await expect.poll(() => wordRecords(page)).toHaveLength(1);
  await syncEnded(page);
  const [key] = await wordRecords(page);
  const record = (await store(page))[key];
  // the store as the Quire before left it: the record of bits alone
  await put(page, key, null);
  await put(page, 'y' + key.slice(1), [...letters('Y1'), ...i32(1), ...letters('Old words.')]);
  await reload(page);
  const shown = async () => {
    await bookMenu(page, 'Accessible');
    await menuItem(page, 'Book info').click();
    return dialog(page, 'Book info').getByRole('region', { name: 'Accessibility' });
  };
  await expect((await shown()).locator('div div'), 'the bits are not read').toHaveText(['Import this book\'s file again to see its accessibility information.']);
  await dialog(page, 'Book info').getByRole('button', { name: /Library/ }).click();
  await openBook(page, 'Accessible');
  await expect.poll(async () => (await store(page))[key], 'the record is made again from the book').toEqual(record);
  await toLibrary(page);
  await expect(await shown()).toContainText('Images are described; no hazards & no tables.');
});

// The settings' record of numbers: its bytes in order, the last of them after a letter for each

const settingsBytes = old.store.set;
const LAST = settingsBytes.length;
for (const { what, at, byte } of [
  { what: 'version', at: 1, byte: 57 }, { what: 'font', at: 5, byte: 9 }, { what: 'theme', at: 6, byte: 9 }, { what: 'sort order', at: 7, byte: 7 },
  { what: 'filter', at: 7, byte: 64 }, { what: 'alignment', at: 8, byte: 9 }, { what: 'reading speed', at: 20, byte: 9 }, { what: 'brightness', at: 21, byte: 200 },
  { what: 'rotation', at: 22, byte: 9 }, { what: 'ruler', at: LAST - 10, byte: 9 }, { what: 'ruler lines', at: LAST - 9, byte: 9 },
  { what: 'text sizes', at: LAST - 12, byte: 9 }, { what: 'words', at: LAST - 7, byte: 9 }, { what: 'book styles', at: LAST - 5, byte: 9 }, { what: 'look', at: LAST - 3, byte: 9 }, { what: 'bookshelf look', at: LAST - 1, byte: 9 },
]) {
  test(`a settings record whose ${what} has a number not known is said, and is not written over`, async ({ page }) => {
    const newer = settingsBytes.map((one, index) => (index === at ? byte : one));
    await startWith(page, { ...old.store, set: newer });
    await expect(alert(page)).toContainText('settings');
    await restore(page, settingsOnly({ size: 13 }));
    expect((await backup(page)).settings.size).toBe(13);
    expect((await store(page)).set).toEqual(newer);
  });
}

// Sync, with a file that a newer Quire wrote

/** The device synced once to a new folder, and then again to what changed makes of the file's book, in a file of a version */
async function syncedAgain(page, keys, changed, version = 1) {
  const server = webdav();
  await page.route('**/dav/books/quire-sync.json', server.handle);
  await start(page);
  await startWith(page, { ...syncing(page, [...letters('QS2\n'), 1]), ...keys });
  await expect.poll(() => server.puts).toBeGreaterThan(0);
  await syncOver(page);
  const file = server.json();
  server.body = JSON.stringify({ ...file, quire: version, books: file.books.map(book => (book.title === 'On Shelf' ? changed(book) : book)) });
  server.version++;
  const before = server.puts;
  await reload(page);
  await expect.poll(() => server.puts).toBeGreaterThan(before);
  return server;
}

/** The sync under way has ended: its state is stored with its last step */
const syncOver = page => expect.poll(async () => (await store(page))['sync-last']?.length ?? 0).toBeGreaterThan(0);

const SYNC_ANNOTATIONS = 'A newer Quire made highlights this one does not know, so sync leaves them out';

test('an annotation of the sync file of a style not known is said as the file is written without it', async ({ page }) => {
  const server = await syncedAgain(page, {}, book => ({ ...book, annotations: [...book.annotations, { ...book.annotations[1], style: 'Chartreuse', offset: 2 }] }));
  await expect(alert(page)).toContainText(SYNC_ANNOTATIONS);
  expect(server.json().books.find(book => book.title === 'On Shelf').annotations).toHaveLength(4);
});

test('an annotation of this device of a kind not known is said as the sync file is written without it, and is kept here', async ({ page }) => {
  const record = annotationsByName(old.store[annotationsKey], number => (number === 2 ? 'chartreuse' : KINDS[number]));
  const server = webdav();
  await page.route('**/dav/books/quire-sync.json', server.handle);
  await start(page);
  // what is said first is of the file, then of this device's record: both, in the order they come
  await page.evaluate(() => {
    sessionStorage.setItem('said', '');
  });
  await page.addInitScript(() => {
    new MutationObserver(() => {
      const banner = document.querySelector('[role=alert]');
      if (banner && banner.textContent) sessionStorage.setItem('said', (sessionStorage.getItem('said') ?? '') + banner.textContent);
    }).observe(document, { subtree: true, childList: true, characterData: true, attributes: true });
  });
  await startWith(page, { ...syncing(page, [...letters('QS2\n'), 1]), [annotationsKey]: record });
  await expect.poll(() => server.puts).toBeGreaterThan(0);
  await expect.poll(() => page.evaluate(() => sessionStorage.getItem('said'))).toContain(SYNC_ANNOTATIONS);
  expect((await store(page))[annotationsKey]).toEqual(record);
});

test('a shelf of the sync file not known, chosen later than the one here, is said, and the book stays where it is', async ({ page }) => {
  await syncedAgain(page, {}, book => ({ ...book, shelf: 'lent', shelfModified: LATER }));
  await expect(alert(page)).toContainText(BOOK_CHOICE);
  await expect(card(page, 'On Shelf')).toBeVisible();
});

// The forms with names, where the Quire that writes them puts them (src/record_choices.bats, keyword: named key): a record under a
// key of its own, read before the one of numbers that an older Quire goes on with, and a book's record, a backup and a sync file
// whose version is 2. Each record of numbers beside one of names says something else, so that the one read is seen

const idOf = title => old.backup.books.find(book => book.title === title).id;
const annotationsNamedKey = 'annotations/' + idOf('On Shelf');
const settingsByName = bytesOf({ ...withChoices(old.backup.settings, byName), shelfLook: 'painted' });
const otherSettings = settingsBytes.map((byte, at) => (at === 5 ? 0 : byte)); // the font
const otherAnnotations = old.store[annotationsKey].map((byte, at) => (at === 8 ? 1 : byte)); // the bookmark a highlight
const dictionariesByName = (states = STATES, files = FILES) => dictionaryRecord('QDC2', (file, state) => [...named(states[state]), ...named(files[file])]);
const otherDictionaries = dictionaryRecord('QDC1', (files, state) => [files + 4 * (1 - state)]);

/** The app started with the old library and these keys, its first sync ended with nothing merged: the sync file is of a version not
    read. The Android app syncs as it opens, and a merge saves each book's annotations, so a save of the test's own would not be
    told from that one */
async function startUnmerged(page, keys) {
  const server = webdav();
  server.body = JSON.stringify({ quire: 3, books: [] });
  await page.route('**/dav/books/quire-sync.json', server.handle);
  await start(page);
  await startWith(page, { ...syncing(page, [...letters('QS2\n'), 1]), ...keys });
  await syncOver(page);
  expect(server.puts).toBe(0);
  await expect(alert(page)).toBeHidden();
}

test('the settings are read from their record of names, and saved there: the record of numbers is left alone', async ({ page }) => {
  await startWith(page, { ...old.store, set: otherSettings, settings: settingsByName });
  await expect(alert(page)).toBeHidden();
  expect((await backup(page)).settings).toEqual(settingsNow);
  const kept = await store(page);
  expect([kept.settings, kept.set], 'reading writes neither').toEqual([settingsByName, otherSettings]);
  await restore(page, settingsOnly({ size: 13 }));
  await expect.poll(() => settingsStored(page)).toEqual({ ...settingsRecord, size: 13 });
  expect((await store(page)).set).toEqual(otherSettings);
  // and the next start reads what was saved
  await reloadSettled(page);
  expect((await backup(page)).settings).toEqual({ ...settingsNow, size: 13 });
});

test('settings of names with one not known are said, and neither record is written over', async ({ page }) => {
  const newer = bytesOf({ ...withChoices(old.backup.settings, byName), look: 'Chartreuse' });
  await startWith(page, { ...old.store, set: otherSettings, settings: newer });
  await expect(alert(page)).toContainText('settings');
  await restore(page, settingsOnly({ size: 13 }));
  expect((await backup(page)).settings.size).toBe(13);
  const kept = await store(page);
  expect([kept.settings, kept.set]).toEqual([newer, otherSettings]);
});

test('the dictionaries are read from their record of names, and saved there: the record of numbers is left alone', async ({ page }) => {
  await startWith(page, { ...old.store, dicts: otherDictionaries, dictionaries: dictionariesByName() });
  expect((await backup(page)).dictionaries.map(one => one.name)).toEqual(['Alpha', 'Beta']);
  await libraryMenu(page);
  await menuItem(page, 'Trash').click();
  await page.getByRole('group', { name: 'Gamma · English' }).getByRole('button', { name: 'Restore' }).click();
  await expect.poll(async () => (await store(page)).dictionaries)
    .toEqual(dictionaryRecord('QDC2', (files, state) => [...named(STATES[files === 2 ? 0 : state]), ...named(FILES[files])]));
  expect((await store(page)).dicts).toEqual(otherDictionaries);
});

test('dictionaries of names with one not known are said, and neither record is written over', async ({ page }) => {
  const newer = dictionariesByName(['installed', 'chartreuse']);
  await startWith(page, { ...old.store, dicts: otherDictionaries, dictionaries: newer });
  await expect(alert(page)).toContainText('could not read your dictionaries');
  const kept = await store(page);
  expect([kept.dictionaries, kept.dicts]).toEqual([newer, otherDictionaries]);
});

test('a book\'s annotations are read from their record of names, and saved there: the record of numbers is left alone', async ({ page }) => {
  const byNames = annotationsByName(old.store[annotationsKey], number => KINDS[number]);
  await startUnmerged(page, { [annotationsKey]: otherAnnotations, [annotationsNamedKey]: byNames });
  const annotations = books => books.flatMap(book => book.annotations);
  expect(annotations((await backup(page)).books)).toEqual(annotations(old.backup.books));
  const kept = await store(page);
  expect([kept[annotationsNamedKey], kept[annotationsKey]], 'reading writes neither').toEqual([byNames, otherAnnotations]);
  // one more, from a backup
  const book = old.backup.books.find(one => one.title === 'On Shelf');
  const more = { ...book.annotations[0], offset: 2 };
  await restore(page, { quire: 1, books: [{ ...book, annotations: [...book.annotations, more] }] });
  await expect.poll(async () => (await store(page))[annotationsNamedKey].length).toBeGreaterThan(byNames.length);
  const saved = await store(page);
  expect(saved[annotationsNamedKey].slice(0, 4)).toEqual(letters('QA4\n'));
  expect(saved[annotationsKey]).toEqual(otherAnnotations);
  expect(annotations((await backup(page)).books)).toHaveLength(5);
});

test('a book\'s annotations of names with a kind not known are said, and neither record is written over', async ({ page }) => {
  const newer = annotationsByName(old.store[annotationsKey], number => (number === 2 ? 'chartreuse' : KINDS[number]));
  await startWith(page, { ...old.store, [annotationsKey]: otherAnnotations, [annotationsNamedKey]: newer });
  await openBook(page, 'On Shelf');
  await expect(alert(page)).toContainText('highlights and notes could not be read');
  const kept = await store(page);
  expect([kept[annotationsNamedKey], kept[annotationsKey]]).toEqual([newer, otherAnnotations]);
});

test('a book deleted takes its annotations of names and of numbers with it, and no other book\'s', async ({ page }) => {
  const id = idOf('In Trash');
  const byNames = annotationsByName(old.store[annotationsKey], number => KINDS[number]);
  await startUnmerged(page, { [annotationsNamedKey]: byNames, ['a' + id]: old.store[annotationsKey], ['annotations/' + id]: byNames });
  await emptyTrash(page);
  await expect.poll(async () => Object.keys(await store(page)).filter(key => key.endsWith(id) && /^a/.test(key))).toEqual([]);
  expect(Object.keys(await store(page)).filter(key => key.startsWith('annotations/'))).toEqual([annotationsNamedKey]);
});

test('the store sync was set to and how the last sync ended are read from their records of names, and forgotten with sync turned off', async ({ page }) => {
  const server = webdav();
  await page.route('**/dav/books/quire-sync.json', server.handle);
  await start(page);
  await startWith(page, { ...syncing(page, null), 'sync-store': [...letters('QS3\n'), ...named('webdav')], 'sync-last': byResultName('sign-in-canceled') });
  await expect.poll(() => server.puts).toBeGreaterThan(0);
  // the sync's end is saved, by its name; the store, which nothing changed, is as it was
  await expect.poll(async () => (await store(page))['sync-last']?.slice(16)).toEqual(named('synced'));
  const kept = await store(page);
  expect(kept['sync-store']).toEqual([...letters('QS3\n'), ...named('webdav')]);
  expect(kept['sync-state'], 'nothing is written where a Quire of before names looks').toBeUndefined();
  await librarySettings(page);
  await settingsButton(page, 'Sync').click();
  await dialog(page, 'Sync').getByRole('button', { name: 'Turn off' }).click();
  await page.getByRole('status').filter({ hasText: 'Sync turned off' }).getByRole('button', { name: 'Dismiss' }).click();
  await expect.poll(async () => Object.keys(await store(page)).filter(key => /^sync(-store|-webdav)?$/.test(key))).toEqual([]);
});

// The store sync is set to and its credentials are one change: one that was not kept is sent again whole at the next save of the
// library (quire#1670; savesNotKept)

const webdavChosen = [...letters('QS3\n'), ...named('webdav')];
const turnedOff = page => page.getByRole('status').filter({ hasText: 'Sync turned off' });

/** The records of the store sync is set to and of every store's credentials */
const syncRecords = async page => Object.fromEntries(Object.entries(await store(page))
  .filter(([key]) => /^sync(-store|-webdav|-android|-dropbox|-fastmail|-google-token)?$/.test(key)));

/** Sync's screen left, and a save of the library made that is kept */
async function savedAgain(page) {
  await alert(page).getByRole('button', { name: 'Dismiss' }).click();
  await dialog(page, 'Sync').getByRole('button', { name: 'Back' }).click();
  await settingsButton(page, 'Back').click();
  await bookMenu(page, 'On Shelf');
  await menuItem(page, 'Add to Want to read').click();
}

test('sync turned off when no save is kept is turned off at the next save, its credentials with it (#1670)', async ({ page }, testInfo) => {
  test.skip(!onAndroid(testInfo), 'only the app keeps its store in files, whose writes savesNotKept refuses');
  await page.route('**/dav/books/quire-sync.json', webdav().handle);
  await start(page);
  // and credentials of each other store, which Turn off forgets too
  const left = Object.fromEntries(['sync-android', 'sync-dropbox', 'sync-fastmail', 'sync-google-token'].map(key => [key, [...letters('QS1\n'), ...long('left')]]));
  await startWith(page, { ...syncing(page, null), ...left, 'sync-store': webdavChosen });
  const before = await syncRecords(page);
  const sync = await openSync(page);
  await savesNotKept(page, async () => {
    await sync.getByRole('button', { name: 'Turn off' }).click();
    await turnedOff(page).getByRole('button', { name: 'Dismiss' }).click();
  });
  expect(await syncRecords(page), 'none of it is kept yet').toEqual(before);
  await savedAgain(page);
  await expect.poll(async () => Object.keys(await syncRecords(page))).toEqual([]);
  await reload(page);
  await expect((await openSync(page)).getByText('Sync is off.')).toBeVisible();
});

test('sync turned off when no save is kept and put back by Undo stays on, with its credentials (#1670)', async ({ page }, testInfo) => {
  test.skip(!onAndroid(testInfo), 'only the app keeps its store in files, whose writes savesNotKept refuses');
  await page.route('**/dav/books/quire-sync.json', webdav().handle);
  await start(page);
  await startWith(page, { ...syncing(page, null), 'sync-store': webdavChosen });
  const before = await syncRecords(page);
  const sync = await openSync(page);
  await savesNotKept(page, async () => {
    await sync.getByRole('button', { name: 'Turn off' }).click();
    await turnedOff(page).getByRole('button', { name: 'Undo' }).click();
    await expect(sync.getByRole('button', { name: 'Turn off' })).toBeVisible();
  });
  const shelved = (await store(page))[recordKey('On Shelf')];
  await savedAgain(page);
  await expect.poll(async () => (await store(page))[recordKey('On Shelf')]).not.toEqual(shelved);
  expect(await syncRecords(page)).toEqual(before);
});

test('a store chosen when no save is kept is chosen at the next save, with its credentials (#1670)', async ({ page }, testInfo) => {
  test.skip(!onAndroid(testInfo), 'only the app keeps its store in files, whose writes savesNotKept refuses');
  await page.route('**/dav/books/quire-sync.json', webdav().handle);
  await start(page);
  await startWith(page, old.store);
  await openSync(page);
  await savesNotKept(page, () => chooseWebdav(page));
  expect(Object.keys(await syncRecords(page)), 'neither is kept yet').toEqual([]);
  await savedAgain(page);
  await expect.poll(() => syncRecords(page)).toEqual({ 'sync-store': webdavChosen, 'sync-webdav': syncing(page, null)['sync-webdav'] });
  await reload(page);
  await expect((await openSync(page)).getByLabel('Password', { exact: true })).toHaveValue(PASSWORD);
});

test('a store chosen after one whose Turn off was not kept leaves none of the first one\'s credentials (#1670)', async ({ page }, testInfo) => {
  test.skip(!onAndroid(testInfo), 'only the app keeps its store in files, whose writes savesNotKept refuses');
  await page.route('**/dav/books/quire-sync.json', webdav().handle);
  await start(page);
  await startWith(page, { ...old.store, 'sync-store': [...letters('QS3\n'), ...named('dropbox')], 'sync-dropbox': [...letters('QS1\n'), ...long('refresh')] });
  const sync = await openSync(page);
  await savesNotKept(page, async () => {
    await sync.getByRole('button', { name: 'Turn off' }).click();
    await turnedOff(page).getByRole('button', { name: 'Undo' }).waitFor();
  });
  await alert(page).getByRole('button', { name: 'Dismiss' }).click();
  await chooseWebdav(page);
  await expect.poll(async () => Object.keys(await syncRecords(page)).sort()).toEqual(['sync-store', 'sync-webdav']);
});

test('a store sync was set to by a name not known is said, whatever the record of numbers has, and both are kept', async ({ page }) => {
  const server = webdav();
  await page.route('**/dav/books/quire-sync.json', server.handle);
  await start(page);
  await syncEnded(page);
  const newer = [...letters('QS3\n'), ...named('chartreuse')];
  const older = [...letters('QS2\n'), 1];
  for (const [key, bytes] of Object.entries({ ...syncing(page, older), 'sync-store': newer, 'sync-state': null, 'sync-last': null })) await put(page, key, bytes);
  await reload(page);
  await expect(alert(page)).toContainText('A newer Quire chose where this device syncs to, so sync is off here. Update Quire.');
  const kept = await store(page);
  expect([kept['sync-store'], kept.sync]).toEqual([newer, older]);
  expect(server.gets + server.puts).toBe(0);
});

test('how the last sync ended is said from its record of names, whatever the record of numbers has', async ({ page }, testInfo) => {
  test.skip(testInfo.project.name === 'android', 'the Android app syncs as it opens, so its state is that of this sync');
  const canceled = await syncStatus(page, numbered(17));
  expect(await syncStatus(page, numbered(99), { 'sync-last': byResultName('sign-in-canceled') })).toBe(canceled);
  expect(await syncStatus(page, numbered(17), { 'sync-last': byResultName('chartreuse') }))
    .toBe('Sync is off. How the last sync ended is not known to this version of Quire.');
});

test('a book imported again is on the shelf its kept record of names has, and both its kept records go', async ({ page }) => {
  await importOverOrphan(page, orphanByNumber(1), orphanByName(-1, 'archived'));
  await openShelf(page, 'Archived');
  await expect(card(page, 'Kept')).toBeVisible();
  await expect(alert(page)).toBeHidden();
  await expect.poll(async () => Object.keys(await store(page)).filter(key => /^(o|unimported\/)[0-9a-f]{14}$/.test(key))).toEqual([]);
});

test('a book imported again whose kept record of names is of a shelf not known is said, and both its kept records stay', async ({ page }) => {
  const newer = orphanByName(-1, 'lent');
  const key = await importOverOrphan(page, orphanByNumber(1), newer);
  await expect(alert(page)).toContainText(BOOK_CHOICE);
  await expect(card(page, 'Kept')).toBeVisible();
  const kept = await store(page);
  expect([kept['unimported/' + key.slice(1)], kept[key]]).toEqual([newer, orphanByNumber(1)]);
});

test('a backup\'s book that is not in the library replaces what was kept of it by name, and not what was by number', async ({ page }) => {
  await start(page);
  const content = await withBook(page, book => ({ ...book, shelf: 'hidden', shelfModified: LATER }));
  const { id } = content.books[0];
  await startWith(page, { ['o' + id]: orphanByNumber(2), ['unimported/' + id]: orphanByName(-1, 'archived') });
  await restore(page, content);
  const nameOf = record => record.slice(77 + record[76]);
  await expect.poll(async () => nameOf((await store(page))['unimported/' + id])).toEqual(named('hidden'));
  expect((await store(page))['o' + id]).toEqual(orphanByNumber(2));
});

test('a book\'s record of version 2 is read by its names, and stays of version 2 as it is saved', async ({ page }) => {
  const key = await startWithBook(page, { shelf: -1, cover: -1, directions: -1, names: ['shelf', 'none', 'rtl', 'auto'], version: 2 });
  await expect(alert(page)).toBeHidden();
  await expect(titleOf(page)).toHaveAttribute('dir', 'rtl');
  const before = (await store(page))[key];
  await bookMenu(page, 'On Shelf');
  await menuItem(page, 'Add to Want to read').click();
  await expect.poll(async () => (await store(page))[key]).not.toEqual(before);
  const after = (await store(page))[key];
  expect(after.slice(0, 7)).toEqual([...before.slice(0, 5), 2, 2]);
  expect(storedChoices(after)).toEqual(storedChoices(before));
});

test('a book\'s record of version 3 is a newer Quire\'s: said, not shown, and kept as it is', async ({ page }) => {
  const key = await startWithBook(page, { shelf: -1, names: ['hidden', null, null, null], version: 3 });
  await expect(alert(page)).toBeVisible();
  await expect(card(page, 'On Shelf')).toHaveCount(0);
  expect((await store(page))[key]).toEqual(bookRecord(old.store[key], { shelf: -1, names: ['hidden', null, null, null], version: 3 }));
});

test('a backup of version 2 restores the settings and the shelf its names say', async ({ page }) => {
  await start(page);
  const content = await withBook(page, book => ({ ...book, shelf: 'archived', shelfModified: LATER }));
  expect(await restore(page, { ...content, quire: 2, settings: withChoices(old.backup.settings, byName) })).not.toContain('not known');
  expect((await backup(page)).settings).toEqual(settingsNow);
  await openShelf(page, 'Archived');
  await expect(card(page, 'Kept')).toBeVisible();
});

test('a backup of version 3 is refused, and nothing of it is taken', async ({ page }) => {
  await start(page);
  await restore(page, settingsOnly(old.backup.settings));
  await librarySettings(page);
  await restoreInput(page).setInputFiles([rawFile('quire-backup.json', JSON.stringify({ quire: 3, settings: { size: 13 } }))]);
  await expect(dialog(page, 'Backup')).toContainText('not a Quire backup');
  // Settings closed as the file was chosen
  await dialog(page, 'Backup').getByRole('button', { name: 'Done' }).click();
  expect((await backup(page)).settings).toEqual(settingsNow);
});

test('a sync file of version 2 is merged, and its book is on the shelf its name says', async ({ page }) => {
  await syncedAgain(page, {}, book => ({ ...book, shelf: 'archived', shelfModified: LATER }), 2);
  await expect(cards(page)).toHaveCount(0);
  await expect(alert(page)).toBeHidden();
  await openShelf(page, 'Archived');
  await expect(card(page, 'On Shelf')).toBeVisible();
});

test('a sync file of version 3 is neither merged nor written over', async ({ page }) => {
  const server = webdav();
  await page.route('**/dav/books/quire-sync.json', server.handle);
  await start(page);
  const newer = JSON.stringify({ quire: 3, books: [] });
  server.body = newer;
  await startWith(page, syncing(page, [...letters('QS2\n'), 1]));
  await expect.poll(() => server.gets).toBeGreaterThan(0);
  await librarySettings(page);
  await settingsButton(page, 'Sync').click();
  await expect(dialog(page, 'Sync').getByRole('status')).toContainText("The sync file isn't one Quire can read.");
  expect([server.puts, server.body]).toEqual([0, newer]);
});

// A record of a later form than this Quire writes, put there while it is open, as a newer one in another tab does: nothing of it is
// written over or deleted, nor of the record of numbers beside it, and the reader is told (keyword: newer form)

/** The keys put in the store under the app as it runs */
async function writtenMeanwhile(page, keys) {
  await expect(alert(page), 'nothing is said before').toBeHidden();
  for (const [key, bytes] of Object.entries(keys)) await put(page, key, bytes, { appRuns: true });
}

/** The reader is told that a newer Quire's record is kept, and the store has these keys as they were given */
async function keptForNewer(page, keys) {
  await expect(alert(page)).toContainText(KEPT);
  const now = await store(page);
  for (const [key, bytes] of Object.entries(keys)) expect(now[key], key).toEqual(bytes);
}

test('a setting changed over settings of a later form is said not to be saved, and they are left', async ({ page }) => {
  await startWith(page, old.store);
  await openBook(page, 'On Shelf');
  const later = { settings: letters('QSET3') };
  await writtenMeanwhile(page, later);
  await openSettings(page);
  await page.getByRole('button', { name: 'Dark theme', exact: true }).click();
  await keptForNewer(page, { ...later, set: old.store.set });
});

test('a bookmark added over annotations of a later form is said not to be saved, and they and their CFIs are left', async ({ page }) => {
  const id = idOf('On Shelf');
  await startUnmerged(page, { [annotationsKey]: old.store[annotationsKey], ['f' + id]: old.store['f' + id] });
  await openBook(page, 'On Shelf');
  await showChrome(page);
  const later = { [annotationsNamedKey]: letters('QA5\n') };
  await writtenMeanwhile(page, later);
  const star = page.getByRole('button', { name: 'Bookmark this page' });
  const pressed = await star.getAttribute('aria-pressed');
  await star.click();
  await expect(star).not.toHaveAttribute('aria-pressed', pressed);
  await keptForNewer(page, { ...later, [annotationsKey]: old.store[annotationsKey], ['f' + id]: old.store['f' + id] });
});

test('a book deleted whose annotations are of a later form leaves both their records, and says so', async ({ page }) => {
  const id = idOf('In Trash');
  await startUnmerged(page, { ['a' + id]: old.store[annotationsKey] });
  const later = { ['annotations/' + id]: letters('QA5\n') };
  await writtenMeanwhile(page, later);
  await emptyTrash(page);
  await keptForNewer(page, { ...later, ['a' + id]: old.store[annotationsKey] });
  await expect.poll(async () => Object.keys(await store(page)).filter(key => key.endsWith(id)).sort()).toEqual(['a' + id, 'annotations/' + id]);
});

test('Empty Trash keeps the files of the dictionaries that a record of a later form still has', async ({ page }) => {
  const gammaIndex = 'I' + (1003).toString(16).padStart(14, '0');
  const dicts = dictionaryRecord('QDC1', (files, state) => [files + 4 * state]);
  await startWith(page, { ...old.store, dicts, [gammaIndex]: [1, 2, 3] });
  const later = { dictionaries: letters('QDC3') };
  await writtenMeanwhile(page, later);
  await emptyTrash(page);
  await keptForNewer(page, { ...later, dicts, [gammaIndex]: [1, 2, 3] });
});

test('a book in the Trash whose record is of version 3 by then is not deleted: its record and its file stay', async ({ page }) => {
  const id = idOf('In Trash');
  const key = recordKey('In Trash');
  await startWith(page, old.store);
  const later = { [key]: bookRecord(old.store[key], { shelf: -1, names: ['trash', null, null, null], version: 3 }) };
  await writtenMeanwhile(page, later);
  await emptyTrash(page);
  await keptForNewer(page, { ...later, ['b' + id]: old.store['b' + id] });
});

test('a book changed whose record is of version 3 by then is said not to be saved, and the record is left', async ({ page }) => {
  await startWith(page, old.store);
  const key = recordKey('On Shelf');
  const later = { [key]: bookRecord(old.store[key], { shelf: -1, names: ['shelf', null, null, null], version: 3 }) };
  await writtenMeanwhile(page, later);
  await bookMenu(page, 'On Shelf');
  await menuItem(page, 'Add to Want to read').click();
  await keptForNewer(page, later);
});

test('a backup\'s book that is not in the library leaves what is kept of it in a later form, and says so', async ({ page }) => {
  await start(page);
  const content = await withBook(page, book => ({ ...book, shelf: 'hidden', shelfModified: LATER }));
  const { id } = content.books[0];
  await startWith(page, { ['o' + id]: orphanByNumber(2) });
  const later = { ['unimported/' + id]: letters('QO3\n') };
  await writtenMeanwhile(page, later);
  await restore(page, content);
  await keptForNewer(page, { ...later, ['o' + id]: orphanByNumber(2) });
});

// e2e/old-builds/8ff25472 is the app.wasm and the bridge.js that commit of main built, before any name was read or written,
// compressed; never built again
const oldBuild = name => gunzipSync(readFileSync(new URL(`./old-builds/8ff25472/${name}.gz`, import.meta.url)));

test('a tab of the build before names, still open and saving, takes nothing from what is written by name', async ({ page, context }, testInfo) => {
  test.skip(testInfo.project.name === 'android', 'the app has one page');
  // the tab's own requests, so that the other page has the build under test
  await page.route('**/app.wasm', route => route.fulfill({ contentType: 'application/wasm', body: oldBuild('app.wasm') }));
  await page.route('**/bridge.js', route => route.fulfill({ contentType: 'text/javascript', body: oldBuild('bridge.js') }));
  await start(page);
  await importFiles(page, [keptBook], 1);
  await restore(page, settingsOnly({ size: 20 }));
  const before = await backup(page);
  expect([before.quire, before.settings.size, before.settings.font], 'the tab is of the build before names').toEqual([1, 20, 0]);
  const [book] = before.books;
  const [bookmark, highlight] = old.backup.books.find(one => one.annotations.length).annotations;

  // the build under test, in another page: a setting, the book's shelf and an annotation, each by its name
  const now = await context.newPage();
  await now.goto('/');
  await expect(cards(now)).toHaveCount(1);
  await restore(now, { quire: 1, settings: { theme: 'sepia' }, books: [{ ...book, shelf: 'hidden', shelfModified: LATER, annotations: [bookmark] }] });
  const keys = ['settings', 'library/book/' + book.id, 'annotations/' + book.id];
  const byNames = async () => { const kept = await store(now); return keys.map(key => kept[key]); };
  await expect.poll(async () => (await byNames()).every(Boolean)).toBe(true);
  await expect.poll(async () => storedChoices((await byNames())[1]).names.slice(0, 7)).toEqual(named('hidden'));
  const written = await byNames();
  const { set } = await store(now);

  // the old tab saves each of them, where it knows them
  await restore(page, { quire: 1, settings: { size: 30 }, books: [{ ...book, shelf: 2, shelfModified: LATER, annotations: [highlight] }] });
  await expect.poll(async () => { const kept = await store(page); return [kept['a' + book.id]?.slice(0, 4), kept.set.length === set.length && kept.set.some((byte, at) => byte !== set[at])]; })
    .toEqual([letters('QA3\n'), true]);
  await expect(alert(page), 'the book\'s record is a newer Quire\'s to it').toContainText('newer Quire');
  expect(await byNames()).toEqual(written);

  // and the page opened again has what was written by name
  await reload(now);
  await expect(cards(now)).toHaveCount(0);
  const after = await backup(now);
  expect([after.settings.size, after.settings.theme]).toEqual([20, 'sepia']);
  expect([after.books[0].shelf, after.books[0].annotations.map(one => one.kind)]).toEqual(['hidden', ['bookmark']]);
});
