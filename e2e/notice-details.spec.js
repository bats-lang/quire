// A failure to read stored data or a book offers Copy details and a
// Report link in its notice, as an unexpected error does, and keeps the
// details for About's Copy last error details (#507). The details hold
// Quire's version, the platform, the failure's name and, for records,
// their ids, sizes and first bytes, and no book text: no title, no
// author, no file name.

import { test, expect } from './fixtures.js';
import { legacyLibrary, hex7, bookKey, store, put, forgetRecords, syncEnded, reloadSettled } from './legacy-library.js';
import {
  start, epubFile, importFiles, readBook, toLibrary, openBook, chapters, reload, libraryMenu, menuItem, cards, openSettings,
} from './helpers.js';
import { failReads, stubReads } from './storage-stub.js';

const alert = page => page.getByRole('alert');
const clipboard = page => page.evaluate(() => navigator.clipboard.readText());

const books = [
  { idHigh: 0x1234567, idLow: 0x0abcdef, title: 'Alpha Tales', author: 'Ann Writer' },
  { idHigh: 0x2345678, idLow: 0x1bcdef0, title: 'Beta Notes', author: 'Bo Author', collections: 1 },
];
// nothing that is a reader's own words
const OWN_WORDS = ['Alpha Tales', 'Ann Writer', 'Beta Notes', 'Bo Author', 'Kept Safe', 'Notice Details', 'Para 1'];

async function startWithRecords(page, damage) {
  await start(page);
  await syncEnded(page);
  await forgetRecords(page);
  await put(page, 'lib', [...legacyLibrary(6, ['To read'], books)]);
  await reloadSettled(page);
  await expect(cards(page)).toHaveCount(2);
  const stored = await store(page);
  const record = damage(stored[bookKey(books[0])].slice());
  await put(page, bookKey(books[0]), record);
  await reloadSettled(page);
}

/** The notice offers Copy details and Report; the copy holds every text
    of contains and none of OWN_WORDS; and, the notice dismissed, About
    keeps the same details */
async function expectDetails(page, contains, inReader = false) {
  const banner = alert(page);
  await expect(banner).toBeVisible();
  await expect(banner.getByRole('button', { name: 'Copy details' })).toBeVisible();
  const report = banner.getByRole('link', { name: 'Report' });
  await expect(report).toBeVisible();
  await expect(report).toHaveAttribute('href', /github\.com\/bats-lang\/quire\/issues/);
  await page.evaluate(() => navigator.clipboard.writeText(''));
  await banner.getByRole('button', { name: 'Copy details' }).click();
  await expect.poll(() => clipboard(page)).toContain('Quire ');
  const copied = await clipboard(page);
  for (const text of contains) expect(copied, text).toContain(text);
  for (const words of OWN_WORDS) expect(copied, words).not.toContain(words);
  expect(copied).toContain('no book text, titles or passwords');
  await banner.getByRole('button', { name: 'Dismiss' }).click();
  await expect(banner).toBeHidden();
  if (inReader) await toLibrary(page);
  await libraryMenu(page);
  await menuItem(page, 'About Quire').click();
  await page.evaluate(() => navigator.clipboard.writeText(''));
  await page.getByRole('button', { name: 'Copy last error details' }).click();
  await expect.poll(() => clipboard(page)).toBe(copied);
}

const id = `${hex7(books[0].idHigh)}${hex7(books[0].idLow)}`;

for (const [name, damage, failure, fault] of [
  // cut inside its header there is no chunk to keep (a cut after it is used, with a loss: #614)
  ['a damaged', record => record.slice(0, 6), 'BooksNotReadCanSetAside', 'damaged'],
  ['a newer', record => { record[6] = 9; return record; }, 'BooksNotRead', 'written by a newer Quire'],
  ['a not Quire\'s', record => { record[0] ^= 0x5a; return record; }, 'BooksNotReadCanSetAside', 'not a Quire record'],
]) {
  test(`${name} book record is offered with its details: Copy details, Report, and About keeps them`, async ({ page, context }) => {
    await context.grantPermissions(['clipboard-read', 'clipboard-write']);
    await startWithRecords(page, damage);
    await expectDetails(page, [
      `Failure: ${failure}`, 'Platform: ',
      `Book record ${id}: ${fault}, `, ' bytes, first bytes ',
      'Records that could not be used in the last read: 1',
    ]);
  });
}

test('a damaged collections record is offered with its details', async ({ page, context }) => {
  await context.grantPermissions(['clipboard-read', 'clipboard-write']);
  await start(page);
  await syncEnded(page);
  await forgetRecords(page);
  await put(page, 'lib', [...legacyLibrary(6, ['To read'], books)]);
  await reloadSettled(page);
  await expect(cards(page)).toHaveCount(2);
  const stored = await store(page);
  const record = stored['library/index'].slice(0, 6);
  await put(page, 'library/index', record);
  await reloadSettled(page);
  await expectDetails(page, ['Failure: CollectionsNotReadCanSetAside', 'Collections record: damaged, ']);
});

test('annotations and settings that cannot be read are offered with their details', async ({ page, context }) => {
  await context.grantPermissions(['clipboard-read', 'clipboard-write']);
  await stubReads(page);
  await start(page);
  await readBook(page, { title: 'Notice Details', author: 'Detail Tests', rawChapters: chapters(2) });
  // settings stored, for the read below to fail: in the app a key never written has no file, so its read finds none (quire#1458)
  await openSettings(page);
  await page.getByRole('button', { name: 'Sepia theme', exact: true }).click();
  await expect.poll(async () => 'set' in await store(page)).toBe(true);
  await page.keyboard.press('Escape');
  await toLibrary(page);
  await failReads(page, 'annotations');
  await reload(page);
  await openBook(page, 'Notice Details');
  await expectDetails(page, ['Failure: AnnotationsNotRead'], true);
  await failReads(page, 'set');
  await reload(page);
  await expectDetails(page, ['Failure: SettingsNotRead']);
  if (test.info().project.name !== 'android') return;
  // in the app, a settings file that holds nothing (FileEmpty) is a settings record that cannot be read
  await failReads(page, 'set-empty');
  await reload(page);
  await expectDetails(page, ['Failure: SettingsNotRead']);
});

test('a record that a newer Quire keeps under a key of its own is offered with its details as a save leaves it', async ({ page, context }) => {
  await context.grantPermissions(['clipboard-read', 'clipboard-write']);
  await start(page);
  await readBook(page, { title: 'Notice Details', author: 'Detail Tests', rawChapters: chapters(2) });
  // from the library: a reload in the reader opens the book again, and no card is shown
  await toLibrary(page);
  const newer = [...new TextEncoder().encode(JSON.stringify({ size: 20 }))];
  await put(page, 'settings', newer);
  await reload(page);
  await openBook(page, 'Notice Details');
  await openSettings(page);
  await page.getByRole('button', { name: 'Sepia theme', exact: true }).click();
  await expect(alert(page)).toContainText('Reopen Quire to get the newer one, or update it.');
  await expect(alert(page).getByRole('button', { name: 'Reopen Quire' })).toBeVisible();
  await page.keyboard.press('Escape');
  await expectDetails(page, ['Failure: KeptForNewerQuire'], true);
  expect((await store(page)).settings).toEqual(newer);
});
