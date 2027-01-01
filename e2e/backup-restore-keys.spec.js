// Every key a backup writes is read back by a restore (quire#1635). The keys
// are the writer's own: they are taken from an exported backup, so a key
// added to the writer is held to this with no list here to add it to.

import { test, expect } from './fixtures.js';
import {
  start, epubFile, rawFile, importFiles, cards, dialog, openBook, chapters, place, toLibrary, selectText, selectionPick,
  librarySettings, settingsButton, restoreInput, exportedBackup, emptyTrash,
} from './helpers.js';
import { NAMES } from './stored-names.js';

async function exportBackup(page) {
  await librarySettings(page);
  const text = await exportedBackup(page);
  await settingsButton(page, 'Back').click();
  return JSON.parse(text);
}

async function restoreBackup(page, backup) {
  await librarySettings(page);
  await restoreInput(page).setInputFiles([rawFile('quire-backup.json', JSON.stringify(backup))]);
  const said = dialog(page, 'Backup restored');
  await expect(said).toBeVisible();
  await said.getByRole('button', { name: 'Done' }).click();
}

// Other values a member of the writer's may take, by the type of the one it
// wrote: a reader refuses a number out of its range or off its step, so a
// number has a neighbour on each side, near and a step of 25 away
function otherValues(key, value) {
  if (typeof value === 'boolean') return [!value];
  if (typeof value === 'number') return [value + 1, value - 1, value + 25, value - 25];
  // the brightness, when it is the system's own
  if (value === 'system') return [50];
  // a choice, by its name (keyword: stored choice): the others there are
  if (typeof value === 'string') return (NAMES[key] ?? []).filter(name => name !== value);
  // the voices, by language
  if (value && typeof value === 'object' && !Array.isArray(value)) return [{ ...value, en: 'Narrator' }];
  return [];
}

// A backup of a library of one book, its settings' keys, and the other values of each
async function writtenSettings(page) {
  await importFiles(page, [epubFile({ title: 'Keys Kept', author: 'A' })], 1);
  const written = await exportBackup(page);
  const keys = Object.keys(written.settings);
  const candidates = Object.fromEntries(keys.map(key => [key, otherValues(key, written.settings[key])]));
  expect(keys.filter(key => candidates[key].length === 0), 'keys whose value this test cannot change').toEqual([]);
  return { written, keys, candidates, rounds: Math.max(...keys.map(key => candidates[key].length)) };
}

test('every setting key a backup writes is restored', async ({ page }) => {
  // the rotation is locked by the app's plugin: with none, the lock is a setting taken back
  await page.addInitScript(() => {
    const done = () => Promise.resolve();
    window.Capacitor = { isNativePlatform: () => true, Plugins: {
      SystemBars: { hide: done, show: done }, ScreenOrientation: { lock: done, unlock: done }, ScreenBrightness: { setBrightness: done },
    } };
  });
  const errors = await start(page);
  const { written, keys, candidates, rounds } = await writtenSettings(page);
  const kept = new Set();
  for (let round = 0; round < rounds; round++) {
    const settings = Object.fromEntries(keys.map(key => [key, candidates[key][round] ?? written.settings[key]]));
    await restoreBackup(page, { ...written, settings });
    const back = (await exportBackup(page)).settings;
    expect(Object.keys(back)).toEqual(keys);
    for (const key of keys) {
      if (round < candidates[key].length && JSON.stringify(back[key]) === JSON.stringify(settings[key])) kept.add(key);
    }
    // what this round changed is put back for the next
    await restoreBackup(page, written);
  }
  expect(keys.filter(key => !kept.has(key)), 'keys written and not restored').toEqual([]);
  expect(errors).toEqual([]);
});

// The longer key's value is not taken for the setting whose name it begins with
test('a setting key with more bytes after it is not read as that setting', async ({ page }) => {
  const errors = await start(page);
  const { written, keys, candidates, rounds } = await writtenSettings(page);
  for (let round = 0; round < rounds; round++) {
    const longer = Object.fromEntries(keys.filter(key => round < candidates[key].length)
      .flatMap(key => ['X', 'LongerThanAnyNameTheReaderKnows'].map(more => [key + more, candidates[key][round]])));
    await restoreBackup(page, { ...written, settings: longer });
    expect((await exportBackup(page)).settings).toEqual(written.settings);
  }
  expect(errors).toEqual([]);
});

// What a restore leaves as the library has it: the book's own facts, read from its file, and the device of its place,
// which only sync says
const NOT_RESTORED = ['id', 'title', 'author', 'size', 'placeDevice'];

test('every book key a backup writes is restored, with the collections and the reading log', async ({ page }) => {
  const errors = await start(page);
  // the page's time held, and moved exactly one minute between the first import and the second (quire#1643): the time the
  // import stamps is the same whatever the machine takes
  const firstImport = Date.UTC(2026, 5, 1, 12, 0, 30);
  await page.clock.setFixedTime(firstImport);
  const file = epubFile({ title: 'Book Keys Kept', author: 'A', rawChapters: chapters(2) });
  await importFiles(page, [file], 1);
  await openBook(page, 'Book Keys Kept');
  await page.keyboard.press('ArrowRight');
  await expect.poll(async () => (await place(page)).p).toBe(2);
  await selectText(page, 0, 8);
  await selectionPick(page, 'Underlined');
  await toLibrary(page);
  const written = await exportBackup(page);
  const [book] = written.books;
  // every number of the book is one the library does not have: one more, and a time where a change was never made (a
  // stamp is kept to its minute)
  const later = Math.floor(firstImport / 60000) * 60000;
  // `added` is a minute since the epoch that the import stamps at its own time: one more than the first import's would be the time of
  // an import a minute later, so it is planted a day earlier
  const STAMPED_BY_IMPORT = ['added'];
  const changed = Object.fromEntries(Object.entries(book).filter(([key, value]) => typeof value === 'number' && !NOT_RESTORED.includes(key))
    .map(([key, value]) => [key, key.endsWith('Modified') ? later : STAMPED_BY_IMPORT.includes(key) ? value - 1440 : value + 1]));
  // and another shelf than the library's
  changed.shelf = 'hidden';
  const day = Math.floor(later / 86400000) - 3;
  const backup = { ...written, readingLog: [[day, 7]], collections: ['Poetry'], books: [{ ...book, ...changed, collections: [0] }] };

  // the library emptied, and the book imported anew
  await librarySettings(page);
  await settingsButton(page, 'Remove all books').click();
  await expect(cards(page)).toHaveCount(0);
  await emptyTrash(page);
  await page.clock.setFixedTime(firstImport + 60000);
  await importFiles(page, [file], 1);
  const [anew] = (await exportBackup(page)).books;
  const restorable = Object.keys(book).filter(key => !NOT_RESTORED.includes(key));
  const same = restorable.filter(key => JSON.stringify(anew[key]) === JSON.stringify(backup.books[0][key]));
  expect(same, 'keys whose planted value the import itself gives, so a restore of them could not be seen').toEqual([]);

  await restoreBackup(page, backup);
  const back = await exportBackup(page);
  expect(back.books).toEqual(backup.books);
  expect(back.collections).toEqual(backup.collections);
  expect(back.readingLog).toEqual(backup.readingLog);
  expect(errors).toEqual([]);
});
