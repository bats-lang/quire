// A stored choice is read by its name, and by the number written before names (quire#1632, keyword: stored choice).
// e2e/old-libraries/d84a890e.json is what the build before names wrote, made by using it: its whole store (four books, one on
// each shelf, an annotation of each kind, and no setting at its default but those a browser does not keep) and the backup it
// exported of it; never regenerated, so that a number that changed its meaning is seen.

import { test, expect } from './fixtures.js';
import { readFileSync } from 'node:fs';
import {
  start, rawFile, epubFile, importFiles, importInput, card, cards, openShelf, openBook, dialog, librarySettings, settingsButton, restoreInput, exportedBackup,
  libraryMenu, menuItem, reload, bookMenu, emptyTrash, showChrome, openSettings,
} from './helpers.js';
import { store, put, syncEnded, reloadSettled, chunk, chunksOf } from './legacy-library.js';
import { webdav, folder, USER, PASSWORD } from './sync-stores.js';

// the app's words for a book's choice it does not know
const BOOK_CHOICE = "A newer Quire kept a book's shelf, cover or text direction that this one does not know";
// and for a record a newer Quire wrote, which it reads and does not write (keyword: newer form)
const KEPT = 'A newer Quire wrote some of what is stored here, so this one reads it and does not change it';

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

/** What the Sync screen says with a "sync-state" record, or with one under another key too */
async function syncStatus(page, record, others = {}) {
  await startWith(page, { ...old.store, 'sync-state': null });
  for (const [key, bytes] of Object.entries({ 'sync-state': record, ...others })) await put(page, key, bytes);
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

/** A book's record with these choices: a number of its shelf, its cover and its directions where given, and its names (the
    shelf's, the cover's, the title's direction's and the author's direction's, null where there is none), and its header's two
    versions, the format's and the least that reads it */
function bookRecord(record, { shelf, cover, directions, names, version = 1 }) {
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
  return [...record.slice(0, 5), version, version, ...[...rest, ...end].flatMap(one => one.bytes)];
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
  const { puts, gets, body } = server;
  await reload(page);
  // a file of names is read and not written over
  if (version === 1) await expect.poll(() => server.puts).toBeGreaterThan(puts);
  else await expect.poll(() => server.gets).toBeGreaterThan(gets);
  return Object.assign(server, { before: { puts, body } });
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

// The forms with names, where the Quire that writes them puts them (src/record_choices.bats, keyword: named key): a record under a
// key of its own, read before the one of numbers that an older Quire goes on with, and a book's record, a backup and a sync file
// whose version is 2. What is of names is read and used, and nothing of it is written or deleted (keyword: newer form). Each record of numbers beside one of names says something else, so that the one read is seen

const idOf = title => old.backup.books.find(book => book.title === title).id;
const annotationsNamedKey = 'annotations/' + idOf('On Shelf');
const settingsByName = bytesOf({ ...withChoices(old.backup.settings, byName), shelfLook: 'painted' });
const otherSettings = settingsBytes.map((byte, at) => (at === 5 ? 0 : byte)); // the font
const otherAnnotations = old.store[annotationsKey].map((byte, at) => (at === 8 ? 1 : byte)); // the bookmark a highlight
const dictionariesByName = (states = STATES, files = FILES) => dictionaryRecord('QDC2', (file, state) => [...named(states[state]), ...named(files[file])]);
const otherDictionaries = dictionaryRecord('QDC1', (files, state) => [files + 4 * (1 - state)]);
const NAMED_KEYS = /^(settings|dictionaries|sync-store|sync-last|annotations\/.*|unimported\/.*)$/;
const namedKeys = async page => Object.keys(await store(page)).filter(key => NAMED_KEYS.test(key));

/** The reader is told that a newer Quire's record is kept, and the store has these keys as they were given (undefined: none) */
async function keptForNewer(page, keys) {
  await expect(alert(page)).toContainText(KEPT);
  await storedAsGiven(page, keys);
}

async function storedAsGiven(page, keys) {
  const now = await store(page);
  for (const [key, bytes] of Object.entries(keys)) expect(now[key], key).toEqual(bytes);
}

/** The notice dismissed: over a screen it covers the first rows, and one seen after this is another */
async function dismissAlert(page) {
  await alert(page).getByRole('button', { name: 'Dismiss' }).click();
  await expect(alert(page)).toBeHidden();
}

/** The app started with the old library and these keys, its first sync ended with nothing merged: the sync file is of a version not
    read. The Android app syncs as it opens, and a merge saves each book's annotations, so the notice, said once for each kind of
    record, would be of that save and not of the test's own */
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

test('the settings are read from their record of names, and a save leaves both records alone and says so', async ({ page }) => {
  const both = { set: otherSettings, settings: settingsByName };
  await startWith(page, { ...old.store, ...both });
  await expect(alert(page)).toBeHidden();
  expect((await backup(page)).settings).toEqual(old.backup.settings);
  const kept = await store(page);
  expect([kept.settings, kept.set], 'reading writes neither').toEqual([settingsByName, otherSettings]);
  await restore(page, settingsOnly({ size: 13 }));
  await keptForNewer(page, both);
  await dismissAlert(page);
  expect((await backup(page)).settings.size, 'the change is made here').toBe(13);
  await storedAsGiven(page, both);
  // and the next start reads the newer Quire's
  await reloadSettled(page);
  expect((await backup(page)).settings).toEqual(old.backup.settings);
});

test('a setting changed in the reader beside a record of names is said not to be saved, and neither record is written', async ({ page }) => {
  const both = { set: otherSettings, settings: settingsByName };
  await startWith(page, { ...old.store, ...both });
  await openBook(page, 'On Shelf');
  await openSettings(page);
  await page.getByRole('button', { name: 'Dark theme', exact: true }).click();
  await keptForNewer(page, both);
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

test('the dictionaries are read from their record of names, and a save leaves both records alone and says so', async ({ page }) => {
  const both = { dicts: otherDictionaries, dictionaries: dictionariesByName() };
  await startWith(page, { ...old.store, ...both });
  expect((await backup(page)).dictionaries.map(one => one.name)).toEqual(['Alpha', 'Beta']);
  await libraryMenu(page);
  await menuItem(page, 'Trash').click();
  await page.getByRole('group', { name: 'Gamma · English' }).getByRole('button', { name: 'Restore' }).click();
  await keptForNewer(page, both);
});

test('Empty Trash keeps the files of the dictionaries that a record of names still has', async ({ page }) => {
  const gammaIndex = 'I' + (1003).toString(16).padStart(14, '0');
  const kept = { dicts: otherDictionaries, dictionaries: dictionariesByName(), [gammaIndex]: [1, 2, 3] };
  await startWith(page, { ...old.store, ...kept });
  await emptyTrash(page);
  await keptForNewer(page, kept);
});

test('dictionaries of names with one not known are said, and neither record is written over', async ({ page }) => {
  const newer = dictionariesByName(['installed', 'chartreuse']);
  await startWith(page, { ...old.store, dicts: otherDictionaries, dictionaries: newer });
  await expect(alert(page)).toContainText('could not read your dictionaries');
  const kept = await store(page);
  expect([kept.dictionaries, kept.dicts]).toEqual([newer, otherDictionaries]);
});

test('a book\'s annotations are read from their record of names, and a save leaves both records alone and says so', async ({ page }) => {
  const byNames = annotationsByName(old.store[annotationsKey], number => KINDS[number]);
  const cfis = 'f' + idOf('On Shelf');
  const both = { [annotationsKey]: otherAnnotations, [annotationsNamedKey]: byNames };
  await startUnmerged(page, both);
  const annotations = books => books.flatMap(book => book.annotations);
  expect(annotations((await backup(page)).books)).toEqual(annotations(old.backup.books));
  const kept = await store(page);
  expect([kept[annotationsNamedKey], kept[annotationsKey]], 'reading writes neither').toEqual([byNames, otherAnnotations]);
  // one more, from a backup: the annotations' CFIs, which have a record of their own, are not written either
  const book = old.backup.books.find(one => one.title === 'On Shelf');
  const more = { ...book.annotations[0], offset: 2 };
  await expect(alert(page), 'nothing is said before the restore').toBeHidden();
  await restore(page, { quire: 1, books: [{ ...book, annotations: [more] }] });
  await keptForNewer(page, { ...both, [cfis]: old.store[cfis] });
  await dismissAlert(page);
  expect(annotations((await backup(page)).books)).toHaveLength(4);
});

test('a bookmark added beside a record of names is said not to be saved, and neither record is written', async ({ page }) => {
  const both = { [annotationsKey]: otherAnnotations, [annotationsNamedKey]: annotationsByName(old.store[annotationsKey], number => KINDS[number]) };
  await startUnmerged(page, both);
  await openBook(page, 'On Shelf');
  await showChrome(page);
  const star = page.getByRole('button', { name: 'Bookmark this page' });
  await expect(alert(page), 'nothing is said before the bookmark').toBeHidden();
  const pressed = await star.getAttribute('aria-pressed');
  await star.click();
  await expect(star).not.toHaveAttribute('aria-pressed', pressed);
  await keptForNewer(page, both);
});

test('a book\'s annotations of names with a kind not known are said, and neither record is written over', async ({ page }) => {
  const newer = annotationsByName(old.store[annotationsKey], number => (number === 2 ? 'chartreuse' : KINDS[number]));
  await startWith(page, { ...old.store, [annotationsKey]: otherAnnotations, [annotationsNamedKey]: newer });
  await openBook(page, 'On Shelf');
  await expect(alert(page)).toContainText('highlights and notes could not be read');
  const kept = await store(page);
  expect([kept[annotationsNamedKey], kept[annotationsKey]]).toEqual([newer, otherAnnotations]);
});

test('a book deleted takes its annotations with it, and no other book\'s', async ({ page }) => {
  const id = idOf('In Trash');
  const byNames = annotationsByName(old.store[annotationsKey], number => KINDS[number]);
  await startWith(page, { ...old.store, [annotationsNamedKey]: byNames, ['a' + id]: old.store[annotationsKey] });
  await emptyTrash(page);
  await expect.poll(async () => Object.keys(await store(page)).filter(key => key.endsWith(id))).toEqual([]);
  expect(await namedKeys(page)).toEqual([annotationsNamedKey]);
});

test('a book deleted whose annotations have a record of names leaves both their records, and says so', async ({ page }) => {
  const id = idOf('In Trash');
  const both = { ['a' + id]: old.store[annotationsKey], ['annotations/' + id]: annotationsByName(old.store[annotationsKey], number => KINDS[number]) };
  await startUnmerged(page, both);
  await emptyTrash(page);
  await keptForNewer(page, both);
  await expect.poll(async () => Object.keys(await store(page)).filter(key => key.endsWith(id)).sort()).toEqual(Object.keys(both).sort());
});

test('a book in the Trash whose record is of version 2 is not deleted: its record and its file stay, and it is in the Trash at the next start', async ({ page }) => {
  const id = idOf('In Trash');
  const key = recordKey('In Trash');
  const kept = { [key]: bookRecord(old.store[key], { shelf: 3, names: ['trash', null, null, null], version: 2 }), ['b' + id]: old.store['b' + id] };
  await startWith(page, { ...old.store, ...kept });
  await emptyTrash(page);
  await keptForNewer(page, kept);
  await reloadSettled(page);
  await openShelf(page, 'Trash');
  await expect(card(page, 'In Trash')).toBeVisible();
});

test('the store sync was set to and how the last sync ended are read from their records of names, which stay as sync ends and as it is turned off', async ({ page }) => {
  const server = webdav();
  await page.route('**/dav/books/quire-sync.json', server.handle);
  await start(page);
  await startWith(page, syncing(page, null));
  const both = { 'sync-store': [...letters('QS3\n'), ...named('webdav')], 'sync-last': byResultName('sign-in-canceled') };
  for (const [key, bytes] of Object.entries({ ...both, 'sync-state': null })) await put(page, key, bytes);
  await reload(page);
  await expect.poll(() => server.puts).toBeGreaterThan(0);
  // said as the sync ended, of how it ended; dismissed, for it is over Settings' Sync
  await keptForNewer(page, { ...both, 'sync-state': undefined });
  await dismissAlert(page);
  await librarySettings(page);
  await settingsButton(page, 'Sync').click();
  await dialog(page, 'Sync').getByRole('button', { name: 'Turn off' }).click();
  await page.getByRole('status').filter({ hasText: 'Sync turned off' }).getByRole('button', { name: 'Dismiss' }).click();
  // what the reader asked to forget is forgotten all the same
  await expect.poll(async () => 'sync-webdav' in await store(page)).toBe(false);
  // said again, of the store sync was set to: each kind of record is said once
  await keptForNewer(page, both);
});

test('a store sync was set to by a name not known is said, whatever the record of numbers has, and both are kept', async ({ page }) => {
  const server = webdav();
  await page.route('**/dav/books/quire-sync.json', server.handle);
  await start(page);
  await syncEnded(page);
  const newer = [...letters('QS3\n'), ...named('chartreuse')];
  const older = [...letters('QS2\n'), 1];
  for (const [key, bytes] of Object.entries({ ...syncing(page, older), 'sync-store': newer, 'sync-state': null })) await put(page, key, bytes);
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

test('a book imported again is on the shelf its kept record of names has, and both its kept records stay, which is said', async ({ page }) => {
  const key = await importOverOrphan(page, orphanByNumber(1), orphanByName(-1, 'archived'));
  await openShelf(page, 'Archived');
  await expect(card(page, 'Kept')).toBeVisible();
  await keptForNewer(page, { [key]: orphanByNumber(1), ['unimported/' + key.slice(1)]: orphanByName(-1, 'archived') });
});

test('a book imported again whose kept record of names is of a shelf not known is said, and both its kept records stay', async ({ page }) => {
  const newer = orphanByName(-1, 'lent');
  const key = await importOverOrphan(page, orphanByNumber(1), newer);
  await expect(alert(page)).toContainText(BOOK_CHOICE);
  await expect(card(page, 'Kept')).toBeVisible();
  const kept = await store(page);
  expect([kept['unimported/' + key.slice(1)], kept[key]]).toEqual([newer, orphanByNumber(1)]);
});

test('a backup\'s book that is not in the library leaves what a newer Quire kept of it by name, and says so', async ({ page }) => {
  await start(page);
  const content = await withBook(page, book => ({ ...book, shelf: 'hidden', shelfModified: LATER }));
  const { id } = content.books[0];
  await startWith(page, { ['unimported/' + id]: orphanByName(-1, 'archived') });
  await restore(page, content);
  await keptForNewer(page, { ['unimported/' + id]: orphanByName(-1, 'archived'), ['o' + id]: undefined });
});

test('a book\'s record of version 2 is read by its names, and a save of the book writes nothing and says so', async ({ page }) => {
  const key = await startWithBook(page, { shelf: -1, cover: -1, directions: -1, names: ['shelf', 'none', 'rtl', 'auto'], version: 2 });
  await expect(alert(page)).toBeHidden();
  await expect(titleOf(page)).toHaveAttribute('dir', 'rtl');
  const ofBook = ['book', 'previous', 'stamp'].map(kind => `library/${kind}/${idOf('On Shelf')}`);
  const before = await store(page);
  expect(before[key].slice(5, 7)).toEqual([2, 2]);
  await bookMenu(page, 'On Shelf');
  await menuItem(page, 'Add to Want to read').click();
  await keptForNewer(page, Object.fromEntries(ofBook.map(one => [one, before[one]])));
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
  expect((await backup(page)).settings).toEqual(old.backup.settings);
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
  expect((await backup(page)).settings).toEqual(old.backup.settings);
});

test('a sync file of version 2, with names not known, is merged here, and is not written over, which is said', async ({ page }) => {
  const server = await syncedAgain(page, {}, book => ({ ...book, shelf: 'archived', shelfModified: LATER, binding: 'chartreuse',
    annotations: [...book.annotations, { ...book.annotations[1], style: 'chartreuse', offset: 2 }] }), 2);
  await expect(alert(page)).toContainText(KEPT);
  await expect(cards(page)).toHaveCount(0);
  await openShelf(page, 'Archived');
  await expect(card(page, 'On Shelf')).toBeVisible();
  expect({ puts: server.puts, body: server.body }).toEqual(server.before);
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
