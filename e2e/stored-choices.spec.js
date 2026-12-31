// A stored choice is read by its name, and by the number written before names (quire#1632, keyword: stored choice).
// e2e/old-libraries/d84a890e.json is what the build before names wrote, made by using it: its whole store (four books, one on
// each shelf, an annotation of each kind, and no setting at its default but those a browser does not keep) and the backup it
// exported of it; never regenerated, so that a number that changed its meaning is seen.

import { test, expect } from './fixtures.js';
import { readFileSync } from 'node:fs';
import {
  start, rawFile, epubFile, importFiles, importInput, card, cards, openShelf, openBook, dialog, librarySettings, settingsButton, restoreInput, exportedBackup,
  libraryMenu, menuItem, reload, bookMenu,
} from './helpers.js';
import { store, put, syncEnded, reloadSettled, chunk, chunksOf } from './legacy-library.js';
import { webdav, folder, USER, PASSWORD } from './sync-stores.js';

// the app's words for a book's choice it does not know
const BOOK_CHOICE = "A newer Quire kept a book's shelf, cover or text direction that this one does not know";

test.describe.configure({ mode: 'parallel' }); // parallel-tests: each test takes a worker's turn, not each file (quire#1468)

const old = JSON.parse(readFileSync(new URL('./old-libraries/d84a890e.json', import.meta.url), 'utf8'));

/** The name of each choice a backup's settings hold, by its frozen number */
const NAMES = {
  font: ['literata', 'inter', 'book', 'atkinson'],
  theme: ['auto', 'light', 'sepia', 'dark', 'night', 'grey'],
  align: ['ragged', 'justified'],
  hyphens: ['off', 'on'],
  dimImages: ['as-they-are', 'dimmed'],
  tapZones: ['sides', 'forward', 'one-hand'],
  volumeKeys: ['volume', 'turn-pages'],
  footerReadout: ['pages-left', 'page-of-pages', 'chapter-of-chapters', 'time-left-in-chapter', 'time-left-in-book'],
  scrolled: ['pages', 'scroll', 'by-book'],
  columns: ['auto', 'one', 'two'],
  ruby: ['hidden', 'shown'],
  publisherSizes: ['in-proportion', 'as-published'],
  bookStyles: ['on', 'off'],
  look: ['device', 'material', 'hig', 'adwaita', 'fluent'],
  readingRuler: ['off', 'underline', 'grey-bar', 'shade', 'lightbox'],
  readingRulerLines: ['one', 'three', 'five'],
  sort: ['last-opened', 'title', 'author', 'date-added', 'series'],
  libraryGrid: ['list', 'grid'],
  libraryFilter: ['all', 'unread', 'being-read', 'finished'],
};
const CHOICES = Object.keys(NAMES);

/** The settings with each choice as named gives it from its member and its number */
const withChoices = (settings, named) => ({ ...settings, ...Object.fromEntries(CHOICES.map(key => [key, named(key, settings[key])])) });
const byName = (key, number) => NAMES[key][number];

const bytesOf = value => [...new TextEncoder().encode(JSON.stringify(value))];
const alert = page => page.getByRole('alert');
const restored = page => dialog(page, 'Backup restored');

/** The app started with exactly the keys of a store */
async function startWith(page, keys) {
  await start(page);
  await syncEnded(page);
  for (const key of Object.keys(await store(page))) await put(page, key, null);
  for (const [key, bytes] of Object.entries(keys)) await put(page, key, bytes);
  await reloadSettled(page);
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
  expect(now.settings).toEqual(old.backup.settings);
  const byId = books => Object.fromEntries(books.map(book => [book.id, book]));
  expect(byId(now.books)).toEqual(byId(old.backup.books));
  expect((await store(page)).set, 'the record is as it was').toEqual(old.store.set);
});

test('a backup of the build before names restores every setting as it was', async ({ page }) => {
  await start(page);
  const said = await restore(page, settingsOnly(old.backup.settings));
  expect(said).not.toContain('not known');
  expect((await backup(page)).settings).toEqual(old.backup.settings);
});

test('a backup whose choices are names restores what their numbers do', async ({ page }) => {
  await start(page);
  const said = await restore(page, settingsOnly(withChoices(old.backup.settings, byName)));
  expect(said).toContain('your settings');
  expect(said).not.toContain('not known');
  expect((await backup(page)).settings).toEqual(old.backup.settings);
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
    expect((await backup(page)).settings).toEqual({ ...old.backup.settings, size: 20 });
  });
}

test('one choice not known is one, and the brightness and the speed not known are left as they were', async ({ page }) => {
  await start(page);
  await restore(page, settingsOnly(old.backup.settings));
  expect(await restore(page, settingsOnly({ look: 'Chartreuse' }))).toContain('1 choice in the backup is not known to this version of Quire, and left out.');
  expect(await restore(page, settingsOnly({ brightness: 'Chartreuse', readingSpeed: 110, wordsKept: 'Chartreuse' }))).toContain('3 choices in the backup are not known');
  expect((await backup(page)).settings).toEqual(old.backup.settings);
});

test('a settings record of names is read as its numbers are', async ({ page }) => {
  await startWith(page, { ...old.store, set: bytesOf({ ...withChoices(old.backup.settings, byName), shelfLook: 'painted' }) });
  await expect(cards(page)).toHaveCount(1);
  await expect(alert(page)).toBeHidden();
  const now = await backup(page);
  // a goal of the day is not in the record
  expect(now.settings).toEqual(old.backup.settings);
  // the record the app writes next is the one the old build wrote, the bookshelf's look with it
  await restore(page, settingsOnly({}));
  await expect.poll(async () => (await store(page)).set).toEqual(old.store.set);
});

test('a settings record with a name not known is said, and is not written over', async ({ page }) => {
  const newer = bytesOf({ ...withChoices(old.backup.settings, byName), look: 'Chartreuse' });
  await startWith(page, { ...old.store, set: newer });
  await expect(alert(page)).toContainText('settings');
  // the rest of it is used
  expect((await backup(page)).settings).toEqual({ ...old.backup.settings, look: 0 });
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

for (const [number, name, shelf] of [[1, 'hidden', 'Hidden'], [2, 'archived', 'Archived']]) {
  test(`a backup's book on the shelf ${name}, by its name, is put there`, async ({ page }) => {
    await start(page);
    const content = await withBook(page, book => ({ ...book, shelf: name, shelfModified: LATER }));
    expect(await restore(page, content)).not.toContain('not known');
    await expect(cards(page)).toHaveCount(0);
    await openShelf(page, shelf);
    await expect(card(page, 'Kept')).toBeVisible();
    expect((await backup(page)).books[0].shelf).toBe(number);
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

const i32 = number => [0, 8, 16, 24].map(shift => (number >> shift) & 255);
const largestFirst = number => i32(number).reverse(); // as "dicts" has its numbers
const letters = text => [...new TextEncoder().encode(text)];
const named = name => [letters(name).length, ...letters(name)];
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
  // the record the app writes next has every one, in numbers: Gamma's state alone is another
  const restoredGamma = dictionaryRecord('QDC1', (files, state) => [files + (files === 2 ? 0 : 4 * state)]);
  await expect.poll(async () => (await store(page)).dicts).toEqual(restoredGamma);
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
  for (const [key, bytes] of Object.entries({ ...syncing(page, choice), 'sync-state': null })) await put(page, key, bytes);
  await reload(page);
  await expect(alert(page)).toContainText('A newer Quire chose where this device syncs to, so sync is off here. Update Quire.');
  const kept = await store(page);
  expect(kept.sync).toEqual(choice);
  expect(kept['sync-state'], 'not synced to the backed-up file either').toBeUndefined();
  expect(server.gets + server.puts).toBe(0);
});

/** What the Sync screen says with a "sync-state" record */
async function syncStatus(page, record) {
  await startWith(page, { ...old.store, 'sync-state': null });
  await put(page, 'sync-state', record);
  await reload(page);
  await librarySettings(page);
  await settingsButton(page, 'Sync').click();
  const status = dialog(page, 'Sync').getByRole('status');
  await expect(status).not.toHaveText('');
  return status.textContent();
}

test('how the last sync ended, by its name, is read as by its number', async ({ page }, testInfo) => {
  test.skip(testInfo.project.name === 'android', 'the Android app syncs as it opens, so its state is that of this sync');
  const numbered = result => [...letters('QS1\n'), ...i32(7), ...i32(29671920), ...i32(result), ...i32(0)];
  const byResultName = name => [...letters('QS2\n'), ...i32(7), ...i32(29671920), ...i32(0), ...named(name)];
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

/** A book's record with these choices: a number of its shelf, its cover and its directions where given, and its names (the
    shelf's, the cover's, the title's direction's and the author's direction's, null where there is none) */
function bookRecord(record, { shelf, cover, directions, names }) {
  const changed = { SHLF: [0, shelf], SIZE: [4, cover], tdir: [0, directions] };
  const chunks = chunksOf(record).filter(one => one.tag !== 'name').map(one => {
    const [at, number] = changed[one.tag] ?? [0, undefined];
    if (number === undefined) return one;
    const data = one.bytes.slice(8, -4);
    data.splice(at, 4, ...i32(number));
    return { tag: one.tag, bytes: chunk(one.tag, data) };
  });
  if (names) {
    const written = names.flatMap(name => (name === null ? [0] : named(name)));
    chunks.push({ tag: 'name', bytes: chunk('name', [written.length, ...written]) });
  }
  const end = chunks.filter(one => one.tag === 'IEND');
  const rest = chunks.filter(one => one.tag !== 'IEND').sort((a, b) => (a.tag < b.tag ? -1 : 1));
  return [...record.slice(0, 7), ...[...rest, ...end].flatMap(one => one.bytes)];
}

/** A record's choices as they are stored: the numbers and the bytes of the names */
function storedChoices(record) {
  const data = tag => chunksOf(record).find(one => one.tag === tag)?.bytes.slice(8, -4) ?? [];
  return { shelf: data('SHLF').slice(0, 4), cover: data('SIZE').slice(4, 8), directions: data('tdir'), names: data('name').slice(1) };
}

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
  expect((await backup(page)).books.find(book => book.title === 'On Shelf').shelf).toBe(1);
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

test('a book on a shelf not known, moved by the reader, is on the shelf the reader chose, and its other names stay', async ({ page }) => {
  const key = await startWithBook(page, { shelf: -1, cover: -1, names: ['lent', 'heif', null, null] });
  await expect(alert(page)).toContainText(BOOK_CHOICE);
  await bookMenu(page, 'On Shelf');
  await menuItem(page, 'Hide').click();
  await expect.poll(async () => storedChoices((await store(page))[key]).shelf).toEqual(i32(1));
  expect(storedChoices((await store(page))[key]).names).toEqual([0, ...named('heif'), 0, 0]);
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

test('a backup\'s book that is not in the library, on a shelf not known, is kept as given no shelf, and no number stands for the shelf not known', async ({ page }) => {
  await start(page);
  const content = await withBook(page, book => ({ ...book, shelf: 'Chartreuse', shelfModified: LATER }));
  await startWith(page, {});
  expect(await restore(page, content)).toContain('1 choice in the backup is not known to this version of Quire, and left out.');
  const kept = (await store(page))['o' + content.books[0].id];
  expect(kept.slice(0, 4)).toEqual(letters('QO1\n'));
  const numbers = Array.from({ length: 18 }, (_, at) => kept.slice(4 + 4 * at, 8 + 4 * at));
  expect(numbers[0]).toEqual(i32(-1));
  expect(numbers).not.toContainEqual(i32(-2));
});

// The record kept for a book that is not in the library ("o" and its id), taken as the book is imported

const keptBook = epubFile({ title: 'Kept', author: 'A' });
const orphanNumbers = shelf => [shelf, 100, 0, 0, 0, 0, 0, -1, 0, -1, -1, -1, -1, 5, -1, -1, -1, 0].flatMap(i32);
const orphanByName = (number, name) => [...letters('QO2\n'), ...orphanNumbers(number), 0, ...named(name)];
const orphanByNumber = number => [...letters('QO1\n'), ...orphanNumbers(number)];

/** The book imported where its record is already kept; the record's key */
async function importOverOrphan(page, record) {
  await start(page);
  await importFiles(page, [keptBook], 1);
  const key = 'o' + (await backup(page)).books[0].id;
  await startWith(page, { [key]: record });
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

/** The device synced once to a new folder, and then again to what changed makes of the file */
async function syncedAgain(page, keys, changed) {
  const server = webdav();
  await page.route('**/dav/books/quire-sync.json', server.handle);
  await start(page);
  await startWith(page, { ...syncing(page, [...letters('QS2\n'), 1]), ...keys });
  await expect.poll(() => server.puts).toBeGreaterThan(0);
  await syncOver(page);
  const file = server.json();
  server.body = JSON.stringify({ ...file, books: file.books.map(book => (book.title === 'On Shelf' ? changed(book) : book)) });
  server.version++;
  const before = server.puts;
  await reload(page);
  await expect.poll(() => server.puts).toBeGreaterThan(before);
  return server;
}

/** The sync under way has ended: its state is stored with its last step */
const syncOver = page => expect.poll(async () => (await store(page))['sync-state']?.length ?? 0).toBeGreaterThan(0);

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
