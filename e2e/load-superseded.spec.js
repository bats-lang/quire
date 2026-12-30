// quire#1541, keyword: load-superseded: what an opening waits for (its book's file, the copy its styles are read from, its annotations and, never read,
// its fonts) and what is asked for in that wait. These tests were in stability.spec.js, which stability-ruler.spec.js runs again with the
// reading ruler on (#566); here they run once, in a group of their own (tests/groups.json).

import { test, expect, onAndroid } from './fixtures.js';
import { start, clickControl, dialog, epubFile, importFiles, openBook, pageShown, card, toLibrary, bookPage, place, chapters, selectText, selectionButton, showChrome, rawMouse, jumpBack, alertsKept } from './helpers.js';
import { store, put } from './legacy-library.js';
import { markerFont } from './font-books.js';
import { bookmarkPage } from './replace-steps.js';
import { holdStored, holdTexts, timersDrained } from './quiet.js';
import { onScreen, change, group, row, slider, changes, scrollListening, part, jumpTo, sheetBook } from './stability-steps.js';

test.describe.configure({ mode: 'parallel' }); // parallel-tests: each test takes a worker's turn, not each file (quire#1468)

// quire#1541, keyword: load-superseded: an opening waits for its book's file, for the copy its styles are read from, for its annotations
// and, never read, for its fonts. What is asked for in one of those waits, another book, the library or a place, is what
// the reader has once the wait ends. Each wait is held until the later request has been answered
/** Books of three chapters, each with a part that begins with its book's title, imported in this order, the last one left in hand
    (its file is not read from storage at its opening) */
async function shelf(page, titles) {
  for (const [k, title] of titles.entries()) {
    const opts = sheetBook(title);
    opts.rawChapters = opts.rawChapters.map(chapter => ({ ...chapter, body: chapter.body.replace('Deep in', `${title}, deep in`) }));
    await importFiles(page, [epubFile(opts)], k + 1);
  }
  await timersDrained(page);
  await alertsKept(page);
}
const alertsSaid = page => page.evaluate(() => window.saidAlerts);
/** The book in hand is title's: a chapter its contents go to, with its style sheet */
async function reading(page, title) {
  await jumpTo(page, 'Second part');
  await expect.poll(() => onScreen(page, `${title}, deep in the second`)).toBe(true);
  expect(await bookPage(page).getByText(`${title}, deep in the second`).evaluate(e => getComputedStyle(e).color), 'the style sheet of its chapter').toBe('rgb(18, 52, 86)');
}
for (const [name, titles, what, gone] of [
  ['whose file is read after a later book, in hand, was opened', ['Early Book', 'Later Book'], 'file', false],
  ['whose file is read after a later book was opened from storage', ['Early Book', 'Later Book', 'Last Book'], 'file', false],
  ['whose file is found gone after a later book was opened', ['Early Book', 'Later Book'], 'file', true],
  ['whose styles are read after a later book was opened', ['Early Book', 'Later Book'], 'outside', false],
]) {
  test(`an opening ${name} leaves the later book as it is`, async ({ page }, testInfo) => {
    const errors = await start(page);
    await shelf(page, titles);
    const read = await holdStored(page, what, { gone });
    await card(page, 'Early Book').click();
    await read.held();
    await toLibrary(page);
    if (onAndroid(testInfo)) {
      // the app's store answers its reads in turn, so the later book's end after the one held
      await card(page, 'Later Book').click();
      await read.letGo();
      await pageShown(page);
    } else {
      await openBook(page, 'Later Book');
      await jumpTo(page, 'Third part');
      await expect.poll(() => onScreen(page, 'Later Book, deep in the third')).toBe(true);
      await read.letGo();
      await expect(bookPage(page), 'the reader').toBeVisible();
      expect(await onScreen(page, 'Later Book, deep in the third'), 'the page of the later book').toBe(true);
    }
    await reading(page, 'Later Book');
    expect(await alertsSaid(page)).toEqual([]);
    expect(errors).toEqual([]);
  });
}

test('an opening left for the library before its file was read says nothing there', async ({ page }) => {
  const errors = await start(page);
  await shelf(page, ['Early Book', 'Later Book']);
  const read = await holdStored(page, 'file', { gone: true });
  await card(page, 'Early Book').click();
  await read.held();
  await toLibrary(page);
  await read.letGo();
  await expect(card(page, 'Early Book')).toBeVisible();
  expect(await alertsSaid(page)).toEqual([]);
  expect(errors).toEqual([]);
});

test('an opening of a book never read keeps a contents jump made while its font is read', async ({ page }) => {
  const errors = await start(page);
  await importFiles(page, [epubFile(sheetBook('Font Behind', {}, [{ name: 'marker.ttf', mediaType: 'font/ttf', data: markerFont }]))], 1);
  await timersDrained(page);
  await alertsKept(page);
  const loads = await holdTexts(page, ['Quire Marker']);
  await card(page, 'Font Behind').click();
  await loads.held('Quire Marker');
  await jumpTo(page, 'Third part');
  await expect.poll(() => onScreen(page, 'Deep in the third')).toBe(true);
  await loads.letGo('Quire Marker');
  expect(await onScreen(page, 'Deep in the third'), 'the place the jump was going to').toBe(true);
  expect(await alertsSaid(page)).toEqual([]);
  expect(errors).toEqual([]);
});

/** The words highlighted in the chapter in the page, and whether the page shown is bookmarked */
const annotationsShown = page => page.evaluate(() => [
  [...CSS.highlights.values()].flatMap(marks => [...marks].map(range => range.toString())),
  document.getElementById('bookmark-button').getAttribute('aria-pressed'),
]);
test('an opening of a book read before keeps a contents jump made while its annotations are read, and shows them there', async ({ page }) => {
  const errors = await start(page);
  await shelf(page, ['Later Book']);
  await openBook(page, 'Later Book');
  await jumpTo(page, 'Third');
  await expect.poll(() => onScreen(page, 'Para 3.0 ')).toBe(true);
  await selectText(page, 0, 8);
  await selectionButton(page, 'Highlight').click();
  await jumpTo(page, 'Third part');
  await expect.poll(() => onScreen(page, 'Later Book, deep in the third')).toBe(true);
  await bookmarkPage(page);
  const shown = await annotationsShown(page);
  expect(shown).toEqual([['Para 3.0'], 'true']);
  await jumpTo(page, 'First');
  await expect.poll(() => onScreen(page, 'Para 1.0 ')).toBe(true);
  await toLibrary(page);
  await timersDrained(page);
  const read = await holdStored(page, 'annotations');
  await card(page, 'Later Book').click();
  await read.held();
  await jumpTo(page, 'Third part');
  await expect.poll(() => onScreen(page, 'Later Book, deep in the third')).toBe(true);
  await read.letGo();
  expect(await onScreen(page, 'Later Book, deep in the third'), 'the place the jump was going to').toBe(true);
  expect(await annotationsShown(page), 'the highlight and the bookmark there').toEqual(shown);
  expect(await alertsSaid(page)).toEqual([]);
  expect(errors).toEqual([]);
});

for (const [name, turn, lands] of [
  ['a page turned', page => page.keyboard.press('ArrowRight'), { ch: 'First', p: 2 }],
  ['a step to the next chapter', page => clickControl(page, 'Next chapter'), { ch: 'Second', p: 1 }],
]) {
  test(`an opening of a book read before keeps ${name} while its annotations are read`, async ({ page }) => {
    const errors = await start(page);
    await shelf(page, ['Later Book']);
    await openBook(page, 'Later Book');
    expect(await place(page)).toMatchObject({ ch: 'First', p: 1 });
    await toLibrary(page);
    await timersDrained(page);
    const read = await holdStored(page, 'annotations');
    await card(page, 'Later Book').click();
    await read.held();
    await turn(page);
    await expect.poll(() => place(page)).toMatchObject(lands);
    await read.letGo();
    expect(await place(page), 'the page the reader went to').toMatchObject(lands);
    expect(await alertsSaid(page)).toEqual([]);
    expect(errors).toEqual([]);
  });
}

test('an opening of another book shows it at its place, a page turned before it was shown', async ({ page }) => {
  const errors = await start(page);
  await shelf(page, ['Early Book', 'Later Book']);
  await openBook(page, 'Early Book');
  await jumpTo(page, 'Second part');
  await expect.poll(() => onScreen(page, 'Early Book, deep in the second')).toBe(true);
  await toLibrary(page);
  await openBook(page, 'Later Book');
  await toLibrary(page);
  await timersDrained(page);
  const read = await holdStored(page, 'annotations');
  await card(page, 'Early Book').click();
  await read.held();
  // the page is still the later book's: a turn there asks for no place of the early one's
  await page.keyboard.press('ArrowRight');
  await read.letGo();
  await pageShown(page);
  await expect.poll(() => onScreen(page, 'Early Book, deep in the second')).toBe(true);
  expect(await alertsSaid(page)).toEqual([]);
  expect(errors).toEqual([]);
});

/** A book of three chapters, as sheetBook's, for asking for a place in every way: the part of each names its book, and links to the third
    chapter's part and to a note there; the contents and the print pages list the parts; its font is read as its spine is built */
function placesBook(title) {
  const opts = sheetBook(title, {}, [{ name: 'marker.ttf', mediaType: 'font/ttf', data: markerFont }]);
  // onward is 9pt: 12px where the publisher's sizes are respected, in proportion to the reader's size else
  const links = ' <a href="chapter3.xhtml#part" style="font-size: 9pt">onward</a> <a epub:type="noteref" href="chapter3.xhtml#note">noted</a></p>';
  // and in capitals by the book's style sheet
  opts.extraFiles.push({ name: 'places.css', mediaType: 'text/css', data: Buffer.from('a { text-transform: uppercase; }') });
  opts.rawChapters = opts.rawChapters.map((chapter, k) => ({
    ...chapter,
    head: `${chapter.head ?? ''}<link rel="stylesheet" type="text/css" href="places.css"/>`,
    body: chapter.body.replace(/Deep in the (\w+)<\/p>/, `${title}, deep in the $1${links}${k === 2 ? `<aside id="note"><p>${title}, the note</p></aside>` : ''}`),
  }));
  opts.pageList = [1, 2, 3].map(k => ({ label: String(k), href: `chapter${k}.xhtml#part` }));
  return opts;
}
const contentsPanel = page => dialog(page, 'Contents');
const searchPanel = page => dialog(page, 'Search in book');
async function scrubTo(page, share) {
  await showChrome(page);
  const box = await page.getByRole('slider', { name: 'Place in book' }).boundingBox();
  await rawMouse(page, 'move', box.x + box.width * share, box.y + box.height / 2);
  await rawMouse(page, 'down');
  await rawMouse(page, 'up');
}
async function searchHit(page) {
  await page.keyboard.press('/');
  const field = searchPanel(page).getByRole('searchbox', { name: 'Search in book' });
  await field.fill('deep in the third');
  await expect(searchPanel(page).getByRole('status')).toHaveText('1 result');
  await field.press('Enter');
}
async function printPage(page) {
  await clickControl(page, 'Contents');
  await contentsPanel(page).getByRole('tab', { name: 'Pages' }).click();
  await contentsPanel(page).getByRole('button', { name: '3', exact: true }).click();
}
const linkOf = (page, name) => bookPage(page).getByRole('link', { name, exact: true });
/** Every way to ask for a place from the page shown, a page of the second chapter's part: how, and the chapter, and the page or the words, it goes to (from is
    the page's place) */
const ways = [
  ['the next page', page => page.keyboard.press('ArrowRight'), from => ({ ch: 'Second', p: from.p + 1 })],
  ['the previous page', page => page.keyboard.press('ArrowLeft'), from => ({ ch: 'Second', p: from.p - 1 })],
  ['Home', page => page.keyboard.press('Home'), () => ({ ch: 'Second', p: 1 })],
  ['End', page => page.keyboard.press('End'), from => ({ ch: 'Second', p: from.t })],
  ['a step to the next chapter', page => clickControl(page, 'Next chapter'), () => ({ ch: 'Third', p: 1 })],
  ['a step to the previous chapter', page => clickControl(page, 'Previous chapter'), () => ({ ch: 'First', p: 1 })],
  ['a link', page => linkOf(page, 'onward').click(), () => 'deep in the third'],
  ['the scrubber', page => scrubTo(page, 0.02), () => ({ ch: 'First' })],
];
const noteWay = ['a note', page => linkOf(page, 'noted').click()];
/** The chapter title is Loading... until a page of the book opened is shown, and the page of the book before it is the one shown until then */
const goes = (page, title, to) => (typeof to === 'string'
  ? expect.poll(() => onScreen(page, `${title}, ${to}`), { message: `${title}, ${to}` }).toBe(true)
  : expect.poll(() => place(page)).toMatchObject(to));
/** The number words (Para 1.36) of the first paragraph that begins on the page shown: a place is kept by what begins its page, whatever a layout after
    holds below that */
const topWords = page => bookPage(page).evaluate(doc => {
  const c = doc.getBoundingClientRect();
  return [...doc.querySelectorAll('p')].find(e => {
    const r = e.getClientRects()[0];
    return r && r.left >= c.left && r.left < c.right && r.top >= c.top && r.top < c.bottom;
  }).textContent.match(/^\S+ \S+ /)[0];
});
async function topKept(page, title, words) {
  await expect.poll(() => onScreen(page, words), { message: `${title}, ${words}` }).toBe(true);
}
/** Contents offers no way back: the button of a jump goes by itself after some seconds, its row there does not */
async function noWayBack(page) {
  await clickControl(page, 'Contents');
  await expect(contentsPanel(page).getByRole('button', { name: 'Close' })).toBeVisible();
  expect(await contentsPanel(page).getByRole('button', { name: /^Back to / }).count(), 'a way back').toBe(0);
  await page.keyboard.press('Escape');
}
/** Books of placesBook, imported in this order and each read to the part of the chapter named (null: never opened), in the library. The
    place the last one was left at, and by title the top of the page each was left at */
async function readTo(page, places) {
  let left = null;
  const tops = {};
  for (const [k, title] of Object.keys(places).entries()) await importFiles(page, [epubFile(placesBook(title))], k + 1);
  for (const [title, part] of Object.entries(places).filter(([, part]) => part)) {
    await openBook(page, title);
    await jumpTo(page, `${part[0].toUpperCase()}${part.slice(1)} part`);
    await goes(page, title, `deep in the ${part}`);
    left = await place(page);
    tops[title] = await topWords(page);
    await toLibrary(page);
  }
  await timersDrained(page);
  await alertsKept(page);
  return { ...left, tops };
}

// the page is the opened book's own, read before and still in hand: what is asked for from it is where the reader is
for (const [name, ask, lands] of [
  ...ways,
  ['a note gone to', async page => {
    await linkOf(page, 'noted').click();
    await dialog(page, 'Footnote').getByRole('button', { name: 'Go to note' }).click();
  }, () => 'the note'],
  ['a print page', printPage, () => 'deep in the third'],
  ['a search hit', searchHit, () => 'deep in the third'],
]) {
  test(`an opening of the book in hand keeps ${name} asked for while its annotations are read`, async ({ page }) => {
    const errors = await start(page);
    const from = await readTo(page, { 'Later Book': 'second' });
    const read = await holdStored(page, 'annotations');
    await card(page, 'Later Book').click();
    await read.held();
    await ask(page);
    await goes(page, 'Later Book', lands(from));
    await read.letGo();
    await goes(page, 'Later Book', lands(from));
    expect(await alertsSaid(page)).toEqual([]);
    expect(errors).toEqual([]);
  });
}

// the page is still another book's: nothing asked for from it is a place of the book opened, in each wait it is still there for
/** Holds the wait of an opening that is asked for, and gives it back once card has been pressed and the wait is held */
const waits = {
  'its annotations are read': async page => holdStored(page, 'annotations'),
  'its font is read': async page => {
    const loads = await holdTexts(page, ['Quire Marker']);
    return { held: () => loads.held('Quire Marker'), letGo: () => loads.letGo('Quire Marker') };
  },
};
// the type changed asks for no place: the page before is not laid out anew in the opened book, where a page turned then would be asked for
const typeWay = ['a page turned after the type changed', async page => {
  await change(page, 'Look', changes.size);
  await timersDrained(page);
  await page.keyboard.press('ArrowRight');
}];
// its spine is not read yet, so no word of its is found, and none of the book before's
const staleWays = [...ways, noteWay, typeWay,
  ['a word', async page => {
    await page.keyboard.press('/');
    await searchPanel(page).getByRole('searchbox', { name: 'Search in book' }).fill('deep in the third');
    await expect(searchPanel(page).getByRole('status')).toHaveText('No results');
    await page.keyboard.press('Escape');
    await expect(searchPanel(page)).toBeHidden();
  }]];
for (const [when, hold] of Object.entries(waits)) {
  for (const [name, ask] of when === 'its font is read' ? [...ways, noteWay, typeWay] : staleWays) {
    test(`an opening of another book shows it at its place, ${name} asked for on the page before it while ${when}`, async ({ page }) => {
      const errors = await start(page);
      const { tops } = await readTo(page, { 'Early Book': 'first', 'Later Book': 'second' });
      const read = await hold(page);
      await card(page, 'Early Book').click();
      await read.held();
      await ask(page);
      await read.letGo();
      await pageShown(page);
      if (name === typeWay[0]) await topKept(page, 'Early Book', tops['Early Book']);
      else await goes(page, 'Early Book', 'deep in the first');
      await expect(dialog(page, 'Footnote')).toBeHidden();
      await noWayBack(page);
      expect(await alertsSaid(page)).toEqual([]);
      expect(errors).toEqual([]);
    });
  }
}

// never read, it opens where its reading starts, its contents and its text known once its font is waited for: a place of theirs is kept
for (const [name, ask] of [...ways, noteWay, typeWay]) {
  test(`an opening of a book never read shows its start, ${name} asked for on the page of another while its font is read`, async ({ page }) => {
    const errors = await start(page);
    await readTo(page, { 'Early Book': null, 'Later Book': 'second' });
    const read = await waits['its font is read'](page);
    await card(page, 'Early Book').click();
    await read.held();
    await ask(page);
    await read.letGo();
    await pageShown(page);
    await goes(page, 'Early Book', { ch: 'First', p: 1 });
    await noWayBack(page);
    await jumpTo(page, 'First part');
    await goes(page, 'Early Book', 'deep in the first');
    expect(errors).toEqual([]);
  });
}

// a setting the page is given as its chapter is loaded (the publisher's sizes, the book's styles) loads the chapter again: the page before, another book's, is no
// chapter of the opened one, which goes to its place and has the setting as it is loaded
const sizeSwitch = sheet => sheet.getByRole('button', { name: 'Respect the publisher\'s sizes', exact: true }).click();
const onwardSize = page => linkOf(page, 'onward').evaluate(link => parseFloat(getComputedStyle(link).fontSize));
const bodySize = page => bookPage(page).locator('p').first().evaluate(text => parseFloat(getComputedStyle(text).fontSize));
/** Each setting: how it is set, what is set before the opening, and how the page of the opened book shows it */
const reset = sheet => sheet.getByRole('button', { name: 'Reset reading settings', exact: true }).click();
const loadedSettings = [
  ['the publisher\'s sizes respected', sizeSwitch, null, page => expect.poll(() => onwardSize(page)).toBeCloseTo(12, 0)],
  ['the size changed with the publisher\'s sizes respected', changes.size, sizeSwitch, page => expect.poll(() => bodySize(page)).toBe(26)],
  ['the settings reset with the publisher\'s sizes respected', reset, sizeSwitch,
    page => expect.poll(async () => await onwardSize(page) / await bodySize(page)).toBeCloseTo(0.75, 2)],
  ['the settings reset with the publisher\'s sizes respected and that undone', async sheet => {
    await reset(sheet);
    await sheet.page().getByRole('button', { name: 'Undo' }).click();
  }, sizeSwitch, page => expect.poll(() => onwardSize(page)).toBeCloseTo(12, 0)],
  ['the book\'s styles turned off', sheet => sheet.getByRole('button', { name: 'Book\'s styles', exact: true }).click(), null,
    page => expect.poll(() => linkOf(page, 'onward').evaluate(link => getComputedStyle(link).textTransform)).toBe('none')],
];
for (const [name, set, before, shows] of loadedSettings) {
  for (const [kind, part, when] of [['another book', 'first', 'its annotations are read'], ['another book', 'first', 'its font is read'], ['a book never read', null, 'its font is read']]) {
    test(`an opening of ${kind} shows it at its ${part ? 'place' : 'start'} with the settings, ${name} on the page before it while ${when}`, async ({ page }) => {
      const errors = await start(page);
      const { tops } = await readTo(page, { 'Early Book': part, 'Later Book': 'second' });
      if (before) {
        await openBook(page, 'Later Book');
        await change(page, 'Look', before);
        await toLibrary(page);
        await timersDrained(page);
      }
      const read = await waits[when](page);
      await card(page, 'Early Book').click();
      await read.held();
      await change(page, 'Look', set);
      await timersDrained(page);
      await read.letGo();
      await pageShown(page);
      if (part) await topKept(page, 'Early Book', tops['Early Book']);
      else await goes(page, 'Early Book', { ch: 'First', p: 1 });
      await noWayBack(page);
      await shows(page);
      await jumpTo(page, 'First part');
      await goes(page, 'Early Book', 'deep in the first');
      expect(errors).toEqual([]);
    });
  }
}

// a search is of the book in hand, whole: its chapters are counted by its spine, not by the page of the book before
test('an opening of a book finds a word of its last chapter searched for while its font is read, a book of one chapter opened before it', async ({ page }) => {
  const errors = await start(page);
  await importFiles(page, [epubFile(placesBook('Early Book'))], 1);
  await importFiles(page, [epubFile({ title: 'Short Book', author: 'Stability', rawChapters: chapters(1, 3) })], 2);
  await openBook(page, 'Short Book');
  await toLibrary(page);
  await timersDrained(page);
  const read = await waits['its font is read'](page);
  await card(page, 'Early Book').click();
  await read.held();
  await searchHit(page);
  await goes(page, 'Early Book', 'deep in the third');
  await read.letGo();
  await goes(page, 'Early Book', 'deep in the third');
  await noWayBack(page);
  expect(errors).toEqual([]);
});
// an annotation's own place in the book is said once its chapter's nodes are counted
test('an opening of a book says where in it its highlight is, listed while its font is read, a book of one chapter opened before it', async ({ page }) => {
  const errors = await start(page);
  await readTo(page, { 'Early Book': 'third' });
  await openBook(page, 'Early Book');
  await selectText(page, 0, 8);
  await selectionButton(page, 'Highlight').click();
  await toLibrary(page);
  await importFiles(page, [epubFile({ title: 'Short Book', author: 'Stability', rawChapters: chapters(1, 3) })], 2);
  await openBook(page, 'Short Book');
  await toLibrary(page);
  await timersDrained(page);
  const read = await waits['its font is read'](page);
  await card(page, 'Early Book').click();
  await read.held();
  await clickControl(page, 'Annotations');
  await expect(dialog(page, 'Annotations').locator('[id^=highlight-place]')).toHaveText(/^ · \d+%$/);
  await read.letGo();
  expect(errors).toEqual([]);
});

// a list of the book before is not one of the book opened, whose entries, pages and annotations its rows would lead to
for (const [name, list, row] of [
  ['the contents', page => clickControl(page, 'Contents'), page => contentsPanel(page).getByRole('button', { name: 'Third part', exact: true })],
  ['the print pages', async page => {
    await clickControl(page, 'Contents');
    await contentsPanel(page).getByRole('tab', { name: 'Pages' }).click();
  }, page => contentsPanel(page).getByRole('button', { name: '3', exact: true })],
  ['the bookmarks', async page => {
    await clickControl(page, 'Contents');
    await contentsPanel(page).getByRole('tab', { name: 'Bookmarks' }).click();
  }, page => contentsPanel(page).locator('[id^=bookmark-go]')],
  ['the annotations', page => clickControl(page, 'Annotations'), page => dialog(page, 'Annotations').locator('[id^=highlight-go]')],
]) {
  test(`an opening of another book closes ${name} of the book before, listed while its file was read`, async ({ page }) => {
    const errors = await start(page);
    await readTo(page, { 'Early Book': 'first', 'Later Book': 'second' });
    await openBook(page, 'Later Book');
    await bookmarkPage(page);
    await selectText(page, 0, 8);
    await selectionButton(page, 'Highlight').click();
    await toLibrary(page);
    await timersDrained(page);
    const read = await holdStored(page, 'file');
    await card(page, 'Early Book').click();
    await read.held();
    await list(page);
    await expect(row(page).first()).toBeVisible();
    await read.letGo();
    await pageShown(page);
    await expect(row(page)).toHaveCount(0);
    await goes(page, 'Early Book', 'deep in the first');
    expect(errors).toEqual([]);
  });
}

// its contents are read with its spine, after its annotations: none is listed until then, and its own as they are
for (const [kind, more, entry, lands] of [
  ['a book', {}, 'Third part', 'deep in the third'],
  ['a book that lists no contents', { toc: [] }, 'Chapter 3', { ch: 3, p: 1 }],
]) {
  test(`an opening of ${kind} lists its own contents, asked for on the page of another while its annotations are read`, async ({ page }) => {
    const errors = await start(page);
    await importFiles(page, [epubFile({ ...placesBook('Early Book'), ...more })], 1);
    await importFiles(page, [epubFile({ title: 'Short Book', author: 'Stability', rawChapters: chapters(1, 3) })], 2);
    await openBook(page, 'Short Book');
    await toLibrary(page);
    await timersDrained(page);
    const read = await holdStored(page, 'annotations');
    const loads = await waits['its font is read'](page);
    await card(page, 'Early Book').click();
    await read.held();
    await clickControl(page, 'Contents');
    await expect(contentsPanel(page).getByRole('button', { name: 'Close' })).toBeVisible();
    const rows = contentsPanel(page).getByRole('tabpanel', { name: 'Contents' }).locator('[id^=toc-row]');
    await expect(rows).toHaveCount(0);
    await expect(contentsPanel(page).getByRole('tab', { name: 'Pages' })).toBeHidden();
    await read.letGo();
    await loads.held();
    await expect(contentsPanel(page).getByRole('tab', { name: 'Pages' })).toBeVisible();
    await rows.filter({ hasText: entry }).last().click();
    await goes(page, 'Early Book', lands);
    await loads.letGo();
    await goes(page, 'Early Book', lands);
    expect(errors).toEqual([]);
  });
}
// its annotations are listed as they are read, by the names its contents then give their chapters
for (const [name, list, row, chapter, lands] of [
  ['bookmarks', async page => {
    await clickControl(page, 'Contents');
    await contentsPanel(page).getByRole('tab', { name: 'Bookmarks' }).click();
  }, page => contentsPanel(page).locator('[id^=bookmark-go]'), page => contentsPanel(page).locator('[id^=bookmark-title]'), 'deep in the third'],
  ['annotations', page => clickControl(page, 'Annotations'), page => dialog(page, 'Annotations').locator('[id^=highlight-go]'), page => dialog(page, 'Annotations').locator('[id^=annot-heading]'), { ch: 'Third', p: 1 }],
]) {
  test(`an opening of a book lists its own ${name}, asked for on the page of another while they are read`, async ({ page }) => {
    const errors = await start(page);
    await readTo(page, { 'Early Book': 'third', 'Later Book': 'second' });
    await openBook(page, 'Early Book');
    await bookmarkPage(page);
    await selectText(page, 0, 8);
    await selectionButton(page, 'Highlight').click();
    await toLibrary(page);
    await openBook(page, 'Later Book');
    await toLibrary(page);
    await timersDrained(page);
    const read = await holdStored(page, 'annotations');
    const loads = await waits['its font is read'](page);
    await card(page, 'Early Book').click();
    await read.held();
    await list(page);
    await expect(row(page)).toHaveCount(0);
    await read.letGo();
    await loads.held();
    await expect(row(page)).toHaveCount(1);
    await expect(chapter(page)).toHaveText(/^Third/);
    await expect(row(page)).toHaveText(/\d+%/);
    await row(page).click();
    await goes(page, 'Early Book', lands);
    await loads.letGo();
    await goes(page, 'Early Book', lands);
    expect(errors).toEqual([]);
  });
}
for (const [name, ask] of [
  ['a contents entry', page => jumpTo(page, 'Third part')],
  ['a print page', printPage],
  ['a search hit', searchHit],
]) for (const [read, part] of [['never read', null], ['read before', 'first']]) {
  test(`an opening of a book ${read} keeps ${name} asked for while its font is read, with no way back to the book before`, async ({ page }) => {
    const errors = await start(page);
    await readTo(page, { 'Early Book': part, 'Later Book': 'second' });
    const loads = await waits['its font is read'](page);
    await card(page, 'Early Book').click();
    await loads.held();
    await ask(page);
    await goes(page, 'Early Book', 'deep in the third');
    await loads.letGo();
    await goes(page, 'Early Book', 'deep in the third');
    await noWayBack(page);
    expect(await alertsSaid(page)).toEqual([]);
    expect(errors).toEqual([]);
  });
}

// while its file is read the book before is still the one in hand: what is asked for there is that book's, and over once the file is read
for (const [name, ask] of [
  ['a page turned', page => page.keyboard.press('ArrowRight')],
  ['a contents entry', page => jumpTo(page, 'Third part')],
  ['a search hit', searchHit],
]) {
  test(`an opening of another book shows it at its place, with no way back to the book before, ${name} asked for there while its file is read`, async ({ page }) => {
    const errors = await start(page);
    await readTo(page, { 'Early Book': 'first', 'Later Book': 'second' });
    const read = await holdStored(page, 'file');
    await card(page, 'Early Book').click();
    await read.held();
    await ask(page);
    await read.letGo();
    await pageShown(page);
    await goes(page, 'Early Book', 'deep in the first');
    await noWayBack(page);
    await expect(page.getByRole('toolbar', { name: 'Search results' }), 'the results of the search').toBeHidden();
    expect(await alertsSaid(page)).toEqual([]);
    expect(errors).toEqual([]);
  });
}
test('an opening of another book closes the note of the book before, opened while its file was read', async ({ page }) => {
  const errors = await start(page);
  await readTo(page, { 'Early Book': 'first', 'Later Book': 'second' });
  const read = await holdStored(page, 'file');
  await card(page, 'Early Book').click();
  await read.held();
  await linkOf(page, 'noted').click();
  await expect(dialog(page, 'Footnote')).toBeVisible();
  await read.letGo();
  await expect(dialog(page, 'Footnote')).toBeHidden();
  await goes(page, 'Early Book', 'deep in the first');
  expect(errors).toEqual([]);
});

test('an opening keeps the place it was going back to while its annotations are read', async ({ page }) => {
  const errors = await start(page);
  await readTo(page, { 'Later Book': 'second' });
  const read = await holdStored(page, 'annotations');
  await card(page, 'Later Book').click();
  await read.held();
  await page.keyboard.press('Home');
  await goes(page, 'Later Book', { ch: 'Second', p: 1 });
  await jumpTo(page, 'Third part');
  await goes(page, 'Later Book', 'deep in the third');
  await jumpBack(page).click();
  await goes(page, 'Later Book', { ch: 'Second', p: 1 });
  await read.letGo();
  await goes(page, 'Later Book', { ch: 'Second', p: 1 });
  expect(errors).toEqual([]);
});

// scrolled, a scroll by hand is a move as a page turned is
for (const [name, opened, lands] of [
  ['of the book in hand keeps', 'Later Book', false],
  ['of another book shows it at its place, not at', 'Early Book', true],
]) {
  test(`an opening ${name} a scroll by hand made while its annotations are read`, async ({ page }) => {
    const errors = await start(page);
    const { tops } = await readTo(page, { 'Early Book': 'first', 'Later Book': 'second' });
    await openBook(page, 'Later Book');
    await change(page, 'Page', sheet => group(sheet, 'Layout', 'Scroll'));
    await toLibrary(page);
    await timersDrained(page);
    const read = await holdStored(page, 'annotations');
    await card(page, opened).click();
    await read.held();
    await scrollListening(page);
    await bookPage(page).evaluate(doc => { doc.scrollTop = 0; });
    await page.evaluate(() => window.scrolled);
    await timersDrained(page);
    await read.letGo();
    if (lands) await topKept(page, opened, tops[opened]);
    else expect(await bookPage(page).evaluate(doc => doc.scrollTop)).toBe(0);
    expect(errors).toEqual([]);
  });
}

// the place a book was read to is written only from a page of its own
for (const [name, ask] of [
  ['a page turned', page => page.keyboard.press('ArrowRight')],
  ['the app put in the background', page => page.evaluate(() => { document.dispatchEvent(new Event('visibilitychange')); })],
]) {
  test(`an opening left for the library before its annotations were read keeps the place of its book, ${name} meanwhile`, async ({ page }) => {
    const errors = await start(page);
    await readTo(page, { 'Early Book': 'first', 'Later Book': 'second' });
    const read = await holdStored(page, 'annotations');
    await card(page, 'Early Book').click();
    await read.held();
    await ask(page);
    await toLibrary(page);
    await read.letGo();
    await openBook(page, 'Early Book');
    await goes(page, 'Early Book', 'deep in the first');
    expect(errors).toEqual([]);
  });
}

// a jump in the book before, its chapter's sheet still read as the file of the book opened is: its chapter is not laid out as that book's
test('an opening of another book shows it at its place, a jump in the book before ending after its file was read', async ({ page }) => {
  const errors = await start(page);
  await readTo(page, { 'Early Book': 'first', 'Later Book': 'first' });
  const loads = await holdTexts(page, ['Slow second']);
  const file = await holdStored(page, 'file');
  await card(page, 'Early Book').click();
  await file.held();
  await jumpTo(page, 'Second');
  await loads.held('Slow second');
  const read = await holdStored(page, 'annotations');
  await file.letGo();
  await read.held();
  await loads.letGo('Slow second');
  await page.keyboard.press('ArrowRight');
  await read.letGo();
  await pageShown(page);
  await goes(page, 'Early Book', 'deep in the first');
  expect(errors).toEqual([]);
});

// the chapter in the page is the reader's until another's text is read, so a later jump that fails takes none of its style sheets and fonts from
// it. The first sheet read is held until the jump has failed; the chapter opened with nothing held says how it looks whole
test('a chapter has its style sheets and fonts after a jump to a chapter that cannot be read, made while they are read', async ({ page }) => {
  const errors = await start(page);
  const opts = { ...sheetBook('Sheets After Damage', {}, [
    { name: 'marker.ttf', mediaType: 'font/ttf', data: markerFont, store: true },
    { name: 'face.css', mediaType: 'text/css', data: Buffer.from('@font-face { font-family: "Marker"; src: url(marker.ttf) }\np { font-family: "Marker", serif; text-transform: uppercase }\n') },
  ]), damagedChapters: [3] };
  opts.rawChapters[1].head += '<link rel="stylesheet" type="text/css" href="face.css"/>';
  await importFiles(page, [epubFile(opts)], 1);
  await openBook(page, opts.title);
  await timersDrained(page);
  await alertsKept(page);
  // a book's face has a family of its container's, which begins with book-
  const look = () => bookPage(page).getByText('Deep in the second').evaluate(text => {
    const { color, textTransform } = getComputedStyle(text);
    const faces = [...document.fonts].filter(face => face.family.replace(/["']/g, '').startsWith('book-'));
    return { color, textTransform, faces: faces.length };
  });
  const whole = { color: 'rgb(18, 52, 86)', textTransform: 'uppercase', faces: 1 };
  await jumpTo(page, 'Second part');
  await expect.poll(look, { message: 'the chapter opened with nothing held' }).toEqual(whole);
  await jumpTo(page, 'First');
  await expect.poll(() => onScreen(page, 'Para 1.0 ')).toBe(true);
  await timersDrained(page);
  const loads = await holdTexts(page, ['Slow second']);
  await jumpTo(page, 'Second part');
  await loads.held('Slow second');
  await jumpTo(page, 'Third');
  await expect.poll(async () => (await alertsSaid(page)).join()).toContain('Chapter 3 of this book could not be read');
  await loads.letGo('Slow second');
  await expect.poll(look, { message: 'the chapter whose sheets were read as the jump failed' }).toEqual(whole);
  // the jump lands once the last of the chapter's sheets and fonts is read
  await expect.poll(() => onScreen(page, 'Deep in the second'), { message: 'the chapter in the page' }).toBe(true);
  expect(errors).toEqual([]);
});
