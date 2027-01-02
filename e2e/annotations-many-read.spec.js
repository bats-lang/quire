// A book's annotations are read whatever their number (quire#1686): a stored record, a backup and a sync file with more
// than 400 in one book, which a newer Quire may write, are read whole, and what is written back after a change or a sync holds every one.
// The records and the files are made by hand, from the one annotation the app itself wrote, since no Quire writes as many yet.

import { test, expect } from './fixtures.js';
import { readFileSync } from 'node:fs';
import {
  start, readBook, selectText, selectionButton, selectionPick, dialog, control, showChrome, toLibrary, openBook, librarySettings, settingsButton,
  restoreInput, exportedBackup, rawFile, epubFile, marks, rawMouse,
} from './helpers.js';
import { put, reloadSettled, storeRecords, le32 } from './legacy-library.js';
import { book, stores, sync, hiddenSync, highlight, importFiles, unexpected, NOON } from './sync-devices.js';

test.describe.configure({ mode: 'parallel' }); // parallel-tests: each test takes a worker's turn, not each file (quire#1468)

// the records are the same code in every window: once, in desktop, is enough
test.beforeEach(({}, testInfo) => {
  test.skip(testInfo.project.name !== 'desktop', 'the reading of a record is the same code in every window: once, in desktop, is enough');
  test.setTimeout(180000);
});

const RECORD = '^annotations/[0-9a-f]{14}$';
const panel = page => dialog(page, 'Annotations');
const noteDialog = page => dialog(page, 'Note');
const listed = page => panel(page).getByRole('button', { name: 'Delete', exact: true });

async function openPanel(page) {
  await showChrome(page);
  await control(page, 'Annotations').click();
  await expect(panel(page)).toBeVisible();
}

// ---- the stored record: "QA4\n", no deletions, and each annotation (src/annot.bats) ----

const text = (written, lengthBytes) => {
  const bytes = [...new TextEncoder().encode(written)];
  return [...le32(bytes.length).slice(0, lengthBytes), ...bytes];
};

const recordOf = annotations => [...text('QA4\n', 0), ...le32(0), ...annotations.flatMap(a => [
  ...text(a.kind, 1), ...a.numbers.flatMap(le32), ...text(a.text, 2), ...text(a.note, 2), ...text(a.label, 1),
])];

function annotationsIn(bytes) {
  const record = Buffer.from(bytes);
  expect(record.toString('latin1', 0, 4)).toBe('QA4\n');
  const annotations = [];
  let at = 8 + 12 * record.readInt32LE(4);
  const textAt = lengthBytes => {
    const length = record.readUIntLE(at, lengthBytes);
    at += lengthBytes + length;
    return record.toString('utf8', at - length, at);
  };
  while (at < record.length) {
    const kind = textAt(1);
    const numbers = Array.from({ length: 8 }, (_, k) => record.readInt32LE(at + 4 * k));
    at += 32;
    annotations.push({ kind, numbers, text: textAt(2), note: textAt(2), label: textAt(1) });
  }
  return annotations;
}

async function stored(page) {
  const records = Object.entries(await storeRecords(page, { pattern: RECORD }));
  expect(records).toHaveLength(1);
  return { key: records[0][0], annotations: annotationsIn(records[0][1]) };
}

const notes = annotations => annotations.map(a => a.note).sort();
const placeNotes = (from, to) => Array.from({ length: to - from }, (_, k) => `Place ${from + k}`);

/** The book opened with 401 annotations in its stored record: the highlight the app wrote, of two words
    in the middle of the first chapter's first line, and 400 in the chapters after */
async function bookOf401(page) {
  const errors = await start(page);
  await readBook(page, book);
  await selectText(page, 36, 47);
  await selectionButton(page, 'Highlight').click();
  await expect.poll(async () => Object.keys(await storeRecords(page, { pattern: RECORD })).length).toBe(1);
  const { key, annotations: [own] } = await stored(page);
  const [, node, startOffset, , endOffset, shownPage, madeAt, modified] = own.numbers;
  const made = Array.from({ length: 400 }, (_, k) => {
    const at = node + (k % 15);
    return { ...own, numbers: [1 + (k % 3), at, startOffset, at, endOffset, shownPage, madeAt - 1 - k, modified], note: `Place ${k + 1}` };
  });
  await toLibrary(page);
  await put(page, key, recordOf([{ ...own, note: 'Place 0' }, ...made]));
  await reloadSettled(page);
  await openBook(page, book.title);
  return errors;
}

test('a stored record of 401 annotations is listed whole, and keeps them all when one note is changed', async ({ page }) => {
  const errors = await bookOf401(page);
  await openPanel(page);
  await expect(listed(page)).toHaveCount(401);
  await panel(page).getByRole('button', { name: 'Edit note' }).first().click();
  await noteDialog(page).getByRole('textbox', { name: 'Note' }).fill('Changed');
  await noteDialog(page).getByRole('button', { name: 'Save' }).click();
  await expect.poll(async () => notes((await stored(page)).annotations)).toEqual(['Changed', ...placeNotes(1, 401)].sort());
  expect(errors).toEqual([]);
});

test('a highlight of a book with 401 annotations keeps its place among them when its range is changed', async ({ page }) => {
  const errors = await bookOf401(page);
  await expect.poll(() => marks(page)).toEqual({ size: 1, text: 'lorem ipsum' });
  // a tap on a highlight selects it, and the selection saved with a style replaces it
  const middle = await page.evaluate(() => {
    const [range] = [...CSS.highlights.values()].flatMap(ranges => [...ranges]);
    const { x, y, width, height } = range.getBoundingClientRect();
    return { x: x + width / 2, y: y + height / 2 };
  });
  await rawMouse(page, 'click', middle.x, middle.y);
  await selectionPick(page, 'Orange');
  await expect.poll(async () => (await stored(page)).annotations.filter(a => a.kind === 'orange').map(a => a.note)).toEqual(['Place 0']);
  expect(notes((await stored(page)).annotations)).toEqual(placeNotes(0, 401).sort());
  expect(errors).toEqual([]);
});

test('a highlight deleted from a book with 401 annotations comes back with Undo', async ({ page }) => {
  const errors = await bookOf401(page);
  await openPanel(page);
  await listed(page).first().click();
  await expect(listed(page)).toHaveCount(400);
  await page.getByRole('button', { name: 'Undo' }).click();
  await expect(listed(page)).toHaveCount(401);
  await expect.poll(async () => notes((await stored(page)).annotations)).toEqual(placeNotes(0, 401).sort());
  expect(errors).toEqual([]);
});

test('the Markdown export of a book with 401 annotations has them all', async ({ page }) => {
  const errors = await bookOf401(page);
  await openPanel(page);
  const exportButton = panel(page).getByRole('button', { name: 'Export', exact: true });
  await expect(exportButton).toHaveAttribute('aria-disabled', 'false', { timeout: 60000 });
  const download = page.waitForEvent('download');
  await exportButton.click();
  const markdown = readFileSync(await (await download).path(), 'utf8');
  expect([...markdown.matchAll(/\*\*Note:\*\* (Place \d+)\n/g)].map(([, note]) => note).sort()).toEqual(placeNotes(0, 401).sort());
  expect(errors).toEqual([]);
});

// ---- the files ----

/** count annotations as a file has them, made from the one the app wrote in it: each in a minute of its own, with its note and CFIs of its own */
const madeOf = (own, count) => Array.from({ length: count }, (_, k) => {
  const { id, ...rest } = own;
  const node = own.node + (k % 15);
  return { ...rest, chapter: 1 + (k % 3), node, endNode: node, time: own.time - 1 - k, note: `Place ${k}`, cfi: `epubcfi(/6/4!/4/2/1:${k})`, endCfi: `epubcfi(/6/4!/4/2/1:${k + 8})` };
});

/** What a file says of its annotations, in an order of its own and without their ids (made from what they say) */
const saidOf = annotations => annotations.map(({ id, ...rest }) => JSON.stringify(rest, Object.keys(rest).sort())).sort();

test('a backup with 401 annotations in a book is restored with them all', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, book);
  await selectText(page, 0, 8);
  await selectionButton(page, 'Highlight').click();
  await toLibrary(page);
  await librarySettings(page);
  const backup = JSON.parse(await exportedBackup(page));
  const many = madeOf(backup.books[0].annotations[0], 401);
  backup.books[0].annotations = many;
  await restoreInput(page).setInputFiles(rawFile('quire-backup.json', JSON.stringify(backup)));
  const restored = dialog(page, 'Backup restored');
  await expect(restored).toBeVisible();
  await restored.getByRole('button', { name: 'Done' }).click();
  await expect.poll(async () => notes((await stored(page)).annotations)).toEqual(placeNotes(0, 401).sort());
  // and the next backup has them, as they were
  await librarySettings(page);
  expect(saidOf(JSON.parse(await exportedBackup(page)).books[0].annotations)).toEqual(saidOf(many));
  await settingsButton(page, 'Back').click();
  await openBook(page, book.title);
  await openPanel(page);
  await expect(listed(page)).toHaveCount(401);
  expect(errors).toEqual([]);
});

test('a sync file with 700 annotations in a book is read, and written back whole by every sync after', async ({ browser }) => {
  const store = stores.webdav;
  const server = store.make();
  const device = await store.device(browser, server, NOON);
  const { page } = device;
  await importFiles(page, [epubFile(book)], 1);
  await openBook(page, book.title);
  await highlight(page, 0, 8);
  await toLibrary(page);
  await store.join(device, server);
  await expect.poll(() => server.json().books[0].annotations.length).toBe(1);
  // another device, of a newer Quire, writes the book with 700 others
  const file = server.json();
  const [own] = file.books[0].annotations;
  const many = [own, ...madeOf(own, 700)];
  file.books[0].annotations = many;
  server.body = JSON.stringify(file);
  server.version++;
  await sync(store, server, device);
  expect(saidOf(server.json().books[0].annotations)).toEqual(saidOf(many));
  await openBook(page, book.title);
  await openPanel(page);
  await expect(listed(page)).toHaveCount(701);
  await panel(page).getByRole('button', { name: 'Close' }).click();
  // and with the book open, when its annotations are merged in the reader
  await hiddenSync(store, server, device);
  expect(server.json().books[0].annotations).toHaveLength(701);
  await openPanel(page);
  await expect(listed(page)).toHaveCount(701);
  expect(unexpected(device)).toEqual([]);
  await device.context.close();
});

test('annotations of more bytes than a record takes are not stored: the reader is told, what is stored stays, and the sync file keeps them', async ({ browser }) => {
  const store = stores.webdav;
  const server = store.make();
  const device = await store.device(browser, server, NOON);
  const { page } = device;
  await importFiles(page, [epubFile(book)], 1);
  await openBook(page, book.title);
  await highlight(page, 0, 8);
  await toLibrary(page);
  await store.join(device, server);
  await expect.poll(() => server.json().books[0].annotations.length).toBe(1);
  const before = await storeRecords(page, { pattern: RECORD });
  const file = server.json();
  const [own] = file.books[0].annotations;
  // 600 notes of nearly 2000 bytes: over the 1048000 bytes of one record
  const many = [own, ...madeOf(own, 600).map(a => ({ ...a, note: a.note.padEnd(1990, '.') }))];
  file.books[0].annotations = many;
  server.body = JSON.stringify(file);
  server.version++;
  await sync(store, server, device);
  await expect(page.getByRole('alert')).toContainText('Quire could not save your changes');
  await page.getByRole('alert').getByRole('button', { name: 'Dismiss' }).click();
  expect(await storeRecords(page, { pattern: RECORD })).toEqual(before);
  expect(saidOf(server.json().books[0].annotations)).toEqual(saidOf(many));
  // and the sync after, made from the stored record, drops none of the file's
  await sync(store, server, device);
  expect(saidOf(server.json().books[0].annotations)).toEqual(saidOf(many));
  expect(unexpected(device)).toEqual([]);
  await device.context.close();
});
