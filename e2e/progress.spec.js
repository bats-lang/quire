// How far through the book the reader is (#426). The percentage is the
// text read, weighted by the chapters' sizes as the reader's footer and
// scrubber weigh it (Readium's positions and Kobo do the same), ends where
// the book's text ends (the landmarks' back matter weighs nothing), and a
// fixed-layout book counts its spine items as the page indicator does. The
// footer's "% of book", the scrubber, the library card and Book info say
// the same number. The books are in progress-books.js.

import { test, expect } from './fixtures.js';
import {
  start, readBook, openBook, card, cards, place, toLibrary, bookMenu, menuItem, dialog, showChrome, titles,
  importFiles, epubFile, rawFile, oneColumn, readFixed, fixedPlace, libraryMenu, importInput,
  librarySettings, settingsButton, restoreInput, exportedBackup, importOffered, emptyTrash,
  rawMouse, bookPage, fixedBoxes, fixedLayoutBook, chapters, holdFrame, resizeFrameHeld,
} from './helpers.js';
import { solidPng } from './create-epub.js';
import { progressBooks } from './progress-books.js';
import { holdTexts, timersDrained } from './quiet.js';

const show = page => page.getByRole('group', { name: 'Show' });
const ofBook = page => page.locator('[aria-hidden="true"]').getByText(/· (<1|\d+)% of book$/);
const scrubber = page => page.getByRole('slider', { name: 'Place in book', includeHidden: true });

/** The footer's "% of book" (never 0 once begun: "<1" reads as 0) */
async function footerPercent(page) {
  const m = /· (<1|\d+)% of book$/.exec((await ofBook(page).textContent()).trim());
  expect(m, 'the footer says how far into the book').not.toBeNull();
  return m[1] === '<1' ? 0 : +m[1];
}

const scrubberPercent = async page => +(await scrubber(page).getAttribute('aria-valuenow'));

/** The footer's and the scrubber's percentages, which are one number */
async function percent(page) {
  const footer = await footerPercent(page);
  expect(await scrubberPercent(page)).toBe(footer);
  return footer;
}

/** The library card's percentage ("Finished" is 100) */
async function cardPercent(page, title) {
  const text = await card(page, title).innerText();
  if (/\bFinished\b/.test(text)) return 100;
  const m = /(\d+)%/.exec(text);
  expect(m, `card "${text}" says how far`).not.toBeNull();
  return +m[1];
}

/** Book info's percentage */
async function infoPercent(page, title) {
  await bookMenu(page, title);
  await menuItem(page, 'Book info').click();
  const info = dialog(page, 'Book info');
  await expect(info).toBeVisible();
  const m = /(\d+)%\s*·\s*Ch/.exec(await info.innerText());
  expect(m, 'Book info says how far').not.toBeNull();
  await info.getByRole('button', { name: '← Library' }).click();
  await expect(info).toBeHidden();
  return +m[1];
}

/** On the last page of the chapter shown */
const onLastPage = async page => { const here = await place(page); return here.p === here.t; };

/** The first page of chapter (from 1), by the keys */
async function toChapter(page, chapter) {
  for (;;) {
    const here = await place(page);
    if (here.ch >= chapter) return;
    await page.keyboard.press('End');
    await expect.poll(() => onLastPage(page)).toBe(true);
    await page.keyboard.press('ArrowRight');
    await expect.poll(async () => (await place(page)).ch).toBeGreaterThan(here.ch);
  }
}

/** The last page of chapter (from 1) */
async function toChapterEnd(page, chapter) {
  await toChapter(page, chapter);
  await page.keyboard.press('End');
  await expect.poll(() => onLastPage(page)).toBe(true);
}

/** What the footer, the scrubber, the card and Book info say at the page
    shown, which is back in the reader after: all one number */
async function everywhere(page, title) {
  const shown = await percent(page);
  await toLibrary(page);
  const onCard = await cardPercent(page, title);
  const inInfo = await infoPercent(page, title);
  expect(onCard).toBe(shown);
  expect(inInfo).toBe(shown);
  await openBook(page, title);
  return shown;
}

test('three chapters of one size read about a third, two thirds and all at their ends, and the card, Book info, the footer and the scrubber agree', async ({ page }) => {
  const errors = await start(page);
  const { title } = progressBooks.threeEqual.opts;
  await readBook(page, progressBooks.threeEqual.opts);
  await oneColumn(page);
  await page.keyboard.press('t');
  await toChapterEnd(page, 1);
  const first = await everywhere(page, title);
  expect(first).toBeGreaterThanOrEqual(24);
  expect(first).toBeLessThanOrEqual(34);
  await toChapterEnd(page, 2);
  const second = await everywhere(page, title);
  expect(second).toBeGreaterThanOrEqual(57);
  expect(second).toBeLessThanOrEqual(67);
  // the end of the text is the end: 100% everywhere, and the book is finished
  await toChapterEnd(page, 3);
  expect(await percent(page)).toBe(100);
  await toLibrary(page);
  expect(await cardPercent(page, title)).toBe(100);
  await expect(card(page, title)).toContainText('Finished');
  expect(await infoPercent(page, title)).toBe(100);
  expect(errors).toEqual([]);
});

// quire#1546: the window has its new size when End is pressed, and the app is told of it only then
const NARROW = { width: 700, height: 600 }, WIDE = { width: 1024, height: 768 };
for (const [name, from, to] of [['a narrower window', WIDE, NARROW], ['a window wide enough for two pages', NARROW, WIDE]]) {
  test(`End pressed just before the resize to ${name} is told ends on the last page of the chapter`, async ({ page }) => {
    await page.setViewportSize(from);
    await page.addInitScript(holdFrame);
    const errors = await start(page);
    await readBook(page, { title: 'End Before Resize', author: 'Progress', rawChapters: chapters(1, 90) });
    await timersDrained(page);
    const before = await place(page);
    await resizeFrameHeld(page, to);
    await page.keyboard.press('End');
    await page.evaluate(() => window.frameLet());
    await timersDrained(page);
    const here = await place(page);
    expect(here.t, 'the chapter is laid out for the window it is in').not.toBe(before.t);
    expect(here.p, 'the last page').toBe(here.t);
    expect(errors).toEqual([]);
  });
}

test('back matter after the text weighs nothing: the end of the text reads 100%, and the last page of the index shows no jump', async ({ page }) => {
  const errors = await start(page);
  const { title } = progressBooks.backMatter.opts;
  await readBook(page, progressBooks.backMatter.opts);
  await oneColumn(page);
  await page.keyboard.press('t');
  // three chapters of text and three of back matter: counted by chapters
  // the text would end at 50%
  await toChapter(page, 3);
  const third = await percent(page);
  expect(third).toBeGreaterThanOrEqual(60);
  expect(third).toBeLessThanOrEqual(70);
  await toChapterEnd(page, 3);
  expect(await percent(page)).toBe(100);
  // the page before it is close: the last page is no jump
  await page.keyboard.press('ArrowLeft');
  await expect.poll(() => onLastPage(page)).toBe(false);
  const before = await percent(page);
  expect(before).toBeGreaterThanOrEqual(85);
  expect(before).toBeLessThan(100);
  await page.keyboard.press('ArrowRight');
  await expect.poll(() => onLastPage(page)).toBe(true);
  // into the notes, the index and the colophon: still 100%, to the last page of the last
  await page.keyboard.press('ArrowRight');
  await expect.poll(async () => (await place(page)).ch).toBe(4);
  expect(await percent(page)).toBe(100);
  await toChapterEnd(page, 5);
  expect(await percent(page)).toBe(100);
  await toChapterEnd(page, 6);
  expect(await percent(page)).toBe(100);
  // reaching the end of the text finished the book
  await toLibrary(page);
  await expect(card(page, title)).toContainText('Finished');
  await show(page).getByRole('button', { name: 'Finished' }).click();
  await expect.poll(() => titles(page)).toEqual([title]);
  expect(errors).toEqual([]);
});

test('a cover, a title page and a copyright page before chapter 1 do not start the book at a large percentage', async ({ page }) => {
  const errors = await start(page);
  // no landmarks: the book opens at its cover
  await readBook(page, progressBooks.frontMatter.opts);
  await page.keyboard.press('t');
  expect(await percent(page)).toBe(0);
  await toChapter(page, 4);
  const body = await percent(page);
  expect(body).toBeLessThanOrEqual(5);
  await toChapterEnd(page, 4);
  const end = await percent(page);
  expect(end).toBeGreaterThanOrEqual(25);
  expect(end).toBeLessThanOrEqual(37);
  await toLibrary(page);
  // landmarks name where the text starts: the book opens there
  await readBook(page, progressBooks.frontMatterLandmarks.opts);
  await expect.poll(async () => (await place(page)).ch).toBe(4);
  await page.keyboard.press('t');
  expect(await percent(page)).toBeLessThanOrEqual(5);
  expect(errors).toEqual([]);
});

test('chapters of very unequal length give a percentage that moves with the text read', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, progressBooks.unequal.opts);
  await page.keyboard.press('t');
  expect(await percent(page)).toBe(0);
  // the middle of the scrubber is the middle of the long chapter: by
  // chapters it would be the fifth
  await showChrome(page);
  const box = await scrubber(page).boundingBox();
  await rawMouse(page, 'move', box.x + box.width * 0.45, box.y + box.height / 2);
  await rawMouse(page, 'down');
  await rawMouse(page, 'up');
  await expect.poll(async () => (await place(page)).ch).toBe(1);
  await page.keyboard.press('t');
  await expect.poll(async () => { const p = await percent(page); return p >= 38 && p <= 50; }).toBe(true);
  // the long chapter's end is nearly all of the book; the next chapter starts after it
  await page.keyboard.press('End');
  await expect.poll(() => onLastPage(page)).toBe(true);
  const longEnd = await percent(page);
  expect(longEnd).toBeGreaterThanOrEqual(85);
  expect(longEnd).toBeLessThanOrEqual(92);
  await toChapter(page, 2);
  const next = await percent(page);
  expect(next).toBeGreaterThanOrEqual(longEnd);
  expect(next).toBeLessThanOrEqual(93);
  await toChapterEnd(page, 10);
  expect(await percent(page)).toBe(100);
  expect(errors).toEqual([]);
});

test('a fixed-layout book counts its spine items as the indicator does, and is finished at its last', async ({ page }) => {
  const errors = await start(page);
  const { title } = progressBooks.fixedUnequal.opts;
  await readFixed(page, progressBooks.fixedUnequal.opts);
  await page.keyboard.press('t');
  // the first page carries 30 KB of comment: by bytes the second page would read 90%
  for (const [p, expected] of [[1, 0], [2, 20], [3, 40], [4, 60]]) {
    await expect.poll(async () => (await fixedPlace(page)).p).toBe(p);
    expect(await percent(page)).toBe(expected);
    await page.keyboard.press('ArrowRight');
  }
  await expect.poll(async () => (await fixedPlace(page)).p).toBe(5);
  expect(await percent(page)).toBe(100);
  await toLibrary(page);
  await expect(card(page, title)).toContainText('Finished');
  expect(await infoPercent(page, title)).toBe(100);
  await show(page).getByRole('button', { name: 'Finished' }).click();
  await expect.poll(() => titles(page)).toEqual([title]);
  expect(errors).toEqual([]);
});

test('a fixed-layout book\'s replaced picture is revoked only once no image still loading holds it (#532)', async ({ page }) => {
  // the page-turn copy of the page holds the picture's blob URL in an image that may not have
  // loaded yet when the next page replaces the picture: revoking it then makes that load fail
  // (net::ERR_FILE_NOT_FOUND). Every revoke is checked at the moment it is made.
  await page.addInitScript(() => {
    const revoke = URL.revokeObjectURL.bind(URL);
    window.revokedWhileLoading = [];
    URL.revokeObjectURL = url => {
      for (const image of document.querySelectorAll('img')) {
        if (image.getAttribute('src') === url && !image.complete) window.revokedWhileLoading.push(url);
      }
      revoke(url);
    };
  });
  const errors = await start(page);
  await readFixed(page, progressBooks.fixedUnequal.opts);
  for (const p of [1, 2, 3, 4]) {
    await expect.poll(async () => (await fixedPlace(page)).p).toBe(p);
    await page.keyboard.press('ArrowRight');
  }
  await expect.poll(async () => (await fixedPlace(page)).p).toBe(5);
  await toLibrary(page);
  expect(await page.evaluate(() => window.revokedWhileLoading)).toEqual([]);
  expect(errors).toEqual([]);
});

const LANDSCAPE = { width: 1024, height: 768 };

/** What a page's picture has after its PNG's end for holdTexts to hold it by */
const pictureOf = number => `Picture of page ${number}.`;

/** Seven fixed pages, two by two when wide, each with a link to pages 2 and 6; the pictures of pages 2 and 3 are compressed and
    page 6 cannot be read */
function compressedPictures() {
  const opts = fixedLayoutBook('Compressed Pictures', 7, { spread: 'landscape' });
  opts.rawChapters.forEach(chapter => { chapter.body += [2, 6].map(number => `<p><a href="chapter${number}.xhtml">To page ${number}</a></p>`).join(''); });
  opts.storeChapters = false;
  opts.damagedChapters = [6];
  opts.extraImages = opts.extraImages.filter(image => !/page[23]\.png$/.test(image.name));
  opts.extraFiles = [2, 3].map(number => ({
    name: `images/page${number}.png`, mediaType: 'image/png', store: false, data: Buffer.concat([solidPng(300, 400), Buffer.from(pictureOf(number))]),
  }));
  return opts;
}

const turnOn = page => page.keyboard.press('ArrowRight');
const linkTo = (page, number) => bookPage(page).getByText(`To page ${number}`).first().evaluate(link => link.click());
const sideNames = async page => (await fixedBoxes(page)).sides.map(side => side.image && side.image.name);
const rotated = async page => {
  await page.setViewportSize(LANDSCAPE);
  await expect.poll(async () => (await fixedBoxes(page)).sides.length).toBe(2);
  await timersDrained(page);
};
const jumpThatFails = async page => {
  await linkTo(page, 6);
  await expect(page.getByRole('alert')).toContainText('Chapter 6 of this book could not be read');
};
// each begins while the picture is read, and leaves the page it is on in place
for (const { name, held, before = [], after, shown } of [
  { name: 'a rotation and a link to the page shown', held: 3, before: [rotated], after: [page => linkTo(page, 2)], shown: ['Page 2', 'Page 3'] },
  { name: 'a rotation and a jump that fails', held: 3, before: [rotated], after: [jumpThatFails], shown: ['Page 2', 'Page 3'] },
  { name: 'a jump that fails, a rotation and a jump that fails', held: 3, before: [jumpThatFails, rotated], after: [jumpThatFails], shown: ['Page 2', 'Page 3'] },
  { name: 'a jump that fails from a page alone', held: 2, after: [jumpThatFails], shown: ['Page 2'] },
  { name: 'a jump that fails and a rotation', held: 2, after: [jumpThatFails, rotated], shown: ['Page 2', 'Page 3'] },
]) {
  test(`a compressed picture still being read when a later load begins is shown: ${name}`, async ({ page }) => {
    await page.setViewportSize({ width: 375, height: 667 });
    const errors = await start(page);
    await readFixed(page, compressedPictures());
    await timersDrained(page);
    const pictures = await holdTexts(page, [pictureOf(held)]);
    await turnOn(page);
    await expect.poll(() => sideNames(page)).toEqual(['Page 2']);
    for (const act of before) await act(page);
    await pictures.held(pictureOf(held));
    for (const act of after) await act(page);
    await timersDrained(page);
    await expect.poll(() => sideNames(page)).toEqual(shown);
    await pictures.letGo(pictureOf(held));
    await expect.poll(async () => (await fixedBoxes(page)).sides.map(side => side.image && side.image.loaded && side.image.name)).toEqual(shown);
    expect(errors).toEqual([]);
  });
}

test('a backup keeps how far into the book the place is, weighted by the chapters, and a restore shows it on the card', async ({ page }) => {
  const errors = await start(page);
  const { title } = progressBooks.unequal.opts;
  const file = epubFile(progressBooks.unequal.opts);
  await importFiles(page, [file], 1);
  await openBook(page, title);
  await page.keyboard.press('t');
  // a turn is the reader's first move, which dates the place
  await page.keyboard.press('ArrowRight');
  await page.keyboard.press('End');
  await expect.poll(() => onLastPage(page)).toBe(true);
  const read = await percent(page);
  // by chapters it would be 10%
  expect(read).toBeGreaterThanOrEqual(85);
  await toLibrary(page);
  expect(await cardPercent(page, title)).toBe(read);
  await librarySettings(page);
  const backup = JSON.parse(await exportedBackup(page));
  // the thousandth plus one
  expect(backup.books[0].progressWeighted).toBeGreaterThan(read * 10);
  expect(backup.books[0].progressWeighted).toBeLessThanOrEqual(read * 10 + 10);
  await settingsButton(page, 'Back').click();
  await librarySettings(page);
  const path = rawFile('quire-backup.json', JSON.stringify(backup));
  // a reset with its Trash emptied, the book imported again: new, until the backup is restored
  await settingsButton(page, 'Remove all books').click();
  await expect(cards(page)).toHaveCount(0);
  await emptyTrash(page);
  await expect(importOffered(page)).toBeVisible();
  await importFiles(page, [file], 1);
  await expect(card(page, title)).toContainText('Unread');
  await librarySettings(page);
  await restoreInput(page).setInputFiles([path]);
  await dialog(page, 'Backup restored').getByRole('button', { name: 'Done' }).click();
  await expect.poll(() => cardPercent(page, title)).toBe(read);
  expect(errors).toEqual([]);
});
