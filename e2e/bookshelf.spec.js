// The bookshelf (quire#1275): a spine for each book read and each book
// marked want-to-read, on shelves in a look the reader chooses, which is
// kept with the reader's settings across a relaunch.

import { test, expect } from './fixtures.js';
import {
  start, readBook, place, placeChanged, toLibrary, chapters, dialog, menuItem, libraryMenu, bookMenu,
  reload, cards, importFiles, epubFile,
} from './helpers.js';

const book = (title, author) => ({ title, author, rawChapters: chapters(1, 4) });
const shelf = page => dialog(page, 'Bookshelf');
const readRow = page => page.locator('#bookshelf-read');
const wantRow = page => page.locator('#bookshelf-want');

async function openBookshelf(page) {
  await libraryMenu(page);
  await menuItem(page, 'Bookshelf').click();
  await expect(shelf(page)).toBeVisible();
}

async function closeBookshelf(page) {
  await shelf(page).getByRole('button', { name: 'Done' }).click();
  await expect(shelf(page)).toBeHidden();
}

test('the bookshelf shows a spine for each book read and each wanted, with its title and author', async ({ page }) => {
  const errors = await start(page);
  // one book read to its last page: finished
  await readBook(page, book('Read Through', 'Ann Reader'));
  for (let k = 0; k < 40; k++) {
    const at = await place(page);
    if (at.p >= at.t) break;
    await page.keyboard.press('ArrowRight');
    await placeChanged(page, at);
  }
  await toLibrary(page);
  // two more books, one of them marked Want to read from its book menu
  await importFiles(page, [epubFile(book('Wanted Next', 'Wes Wanting')), epubFile(book('Left Alone', 'Nobody Asked'))], 3);
  await bookMenu(page, 'Wanted Next');
  await menuItem(page, 'Add to Want to read').click();

  await openBookshelf(page);
  await expect(readRow(page).getByRole('listitem')).toHaveCount(1);
  await expect(readRow(page).getByRole('listitem')).toContainText(['Read Through']);
  await expect(readRow(page).getByRole('listitem')).toContainText(['Ann Reader']);
  await expect(wantRow(page).getByRole('listitem')).toHaveCount(1);
  await expect(wantRow(page).getByRole('listitem')).toContainText(['Wanted Next']);
  await expect(wantRow(page).getByRole('listitem')).toContainText(['Wes Wanting']);
  // a spine stands upright: taller than it is wide
  const box = await wantRow(page).getByRole('listitem').first().boundingBox();
  expect(box.height).toBeGreaterThan(box.width);
  await closeBookshelf(page);

  // the mark comes off again, and is kept across a relaunch either way
  await bookMenu(page, 'Wanted Next');
  await expect(menuItem(page, 'Remove from Want to read')).toBeVisible();
  await page.keyboard.press('Escape');
  await reload(page);
  await expect(cards(page)).toHaveCount(3);
  await bookMenu(page, 'Wanted Next');
  await menuItem(page, 'Remove from Want to read').click();
  await openBookshelf(page);
  await expect(wantRow(page).getByRole('listitem')).toHaveCount(0);
  await expect(readRow(page).getByRole('listitem')).toHaveCount(1);
  await closeBookshelf(page);
  expect(errors).toEqual([]);
});

test('the shelf look the reader chooses is drawn and kept after a relaunch', async ({ page }) => {
  const errors = await start(page);
  await importFiles(page, [epubFile(book('Wanted Next', 'Wes Wanting'))], 1);
  await bookMenu(page, 'Wanted Next');
  await menuItem(page, 'Add to Want to read').click();
  await openBookshelf(page);
  const look = name => shelf(page).getByRole('button', { name, exact: true });
  await expect(look('Dark wood')).toHaveAttribute('aria-pressed', 'true');
  const plank = async () => wantRow(page).evaluate(e => getComputedStyle(e).borderBottomColor);
  const dark = await plank();
  await look('Pale wood').click();
  await expect(look('Pale wood')).toHaveAttribute('aria-pressed', 'true');
  await expect(look('Dark wood')).toHaveAttribute('aria-pressed', 'false');
  await expect.poll(plank).not.toBe(dark);
  const pale = await plank();
  await closeBookshelf(page);

  await reload(page);
  await expect(cards(page)).toHaveCount(1);
  await openBookshelf(page);
  await expect(look('Pale wood')).toHaveAttribute('aria-pressed', 'true');
  await expect(look('Dark wood')).toHaveAttribute('aria-pressed', 'false');
  expect(await plank()).toBe(pale);
  await closeBookshelf(page);
  expect(errors).toEqual([]);
});
