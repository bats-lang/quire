// Every screen, sheet, menu and dialog of the app, opened one by one,
// each closed again one step back (quire#333): layout.spec.js checks
// each one's layout as it is shown, back.spec.js that Back goes exactly
// one step from each. Then every dialog the app has made must have
// been one of those shown, so a screen added later is walked here or
// this fails, naming it.

import { expect } from './fixtures.js';
import {
  start, epubFile, importFiles, readBook, showChrome, chapters, bookPage,
  libraryMenu, menuItem, dialog, librarySettings, settingsScreen,
  settingsButton, bookMenu, clickControl, topBar,
  readingSettings, openReadingSettings, selectText, rawFile, openSortMenu, shelfTitle, openShelf, emptyTrashDialog, toLibrary, openBook, visibleText,
  emptyTrash, cards,
} from './helpers.js';
import { solidPng } from './create-epub.js';
import { createStardict } from './create-stardict.js';

/** The Android app's plugins, played (Capacitor's SystemBars, the
    rotation lock, the brightness), so the screens show the app's own
    controls; each call kept in window.calls */
export function appPlayed() {
  window.calls = [];
  const call = name => a => { window.calls.push(name + (a ? ' ' + JSON.stringify(a) : '')); return Promise.resolve(); };
  window.Capacitor = { isNativePlatform: () => true, Plugins: {
    SystemBars: { hide: call('hide'), show: call('show') },
    ScreenOrientation: { lock: call('lock'), unlock: call('unlock') },
    ScreenBrightness: { setBrightness: call('brightness') },
  } };
}

/** The first of the walk's two books, imported together */
const FIRST_BOOK = 'A Rather Long Title For A Book That Goes On And On';

/** The page's clock held still, for a walk that is the same at any time of day: the walk's two books are added in one minute
    (minuteTurns false), or the second in the next (true: the clock goes a minute ahead once the first is listed). The library
    lists books added in one minute by title, and of two minutes the later first (quire#1528) */
async function minuteHeld(page, minuteTurns) {
  await page.addInitScript(([minuteTurns, firstBook]) => {
    const at = Date.now();
    let turned = false;
    Date.now = () => {
      turned ||= minuteTurns && [...document.querySelectorAll('.bt')].some(title => title.textContent === firstBook);
      return turned ? at + 60000 : at;
    };
  }, [minuteTurns, FIRST_BOOK]);
}

/** Each service the Sync screen lists, its own sign-in step opened
    (#331) and checked, then left by back (Escape, unless given): one
    step back, within the screen */
export async function syncSteps(page, checked, back = () => page.keyboard.press('Escape')) {
  const sync = dialog(page, 'Sync');
  const rows = await sync.getByRole('group', { name: 'Sync with' }).getByRole('button').allTextContents();
  expect(rows.length, 'the services listed').toBeGreaterThan(0);
  for (const row of rows) {
    await sync.getByRole('button', { name: row, exact: true }).click();
    await expect(sync.getByRole('button', { name: 'Cancel', exact: true })).toBeVisible();
    await checked(`Sync, ${row}'s step`);
    await back('a step within Sync');
    await expect(sync.getByRole('button', { name: row, exact: true })).toBeVisible();
  }
}

/** The reader's Design (Settings of a book, Look: Device, Material,
    Apple, Adwaita or Fluent) set to the choice named, before anything is walked: a book is
    read to reach the setting, then deleted for good, so the walk starts
    from the empty library as it does with no choice (quire#1335, keyword:
    platform look) */
async function designChosen(page, choice) {
  await readBook(page, { title: 'Designed Before The Walk', author: 'Chooser', rawChapters: chapters(1) });
  await openReadingSettings(page, 'Look');
  const design = readingSettings(page).getByRole('group', { name: 'Design' });
  await design.getByRole('button', { name: choice, exact: true }).click();
  await expect(design.getByRole('button', { name: choice, exact: true })).toHaveAttribute('aria-pressed', 'true');
  await page.keyboard.press('Escape');
  await expect(readingSettings(page)).toBeHidden();
  await toLibrary(page);
  await bookMenu(page, 'Designed Before The Walk');
  await menuItem(page, 'Move to Trash').click();
  await page.getByRole('status').filter({ has: page.getByRole('button', { name: 'Undo', exact: true }) })
    .getByRole('button', { name: 'Dismiss' }).click();
  await expect(page.getByRole('button', { name: 'Undo', exact: true })).toBeHidden();
  await emptyTrash(page);
  await expect(cards(page)).toHaveCount(0);
}

/** Walks every screen: look(screen) is called on each as it is shown
    (named), and back() closes the one on top, one step back (given
    what it is when it is a step within a screen, not a screen). With a
    design (a choice of Settings' Design, 'Apple', 'Adwaita' or 'Fluent'), the walk is made in
    that look, chosen before the first screen. With minuteTurns, false or
    true, its clock is held (minuteHeld) */
export async function walkEveryScreen(page, { look, back, design, minuteTurns }) {
  if (minuteTurns !== undefined) await minuteHeld(page, minuteTurns);
  // Project Gutenberg's catalogue, played: one page holding one book,
  // with a next page, so its footer shows
  await page.route('https://www.gutenberg.org/**', route => route.fulfill({
    status: 200, headers: { 'Access-Control-Allow-Origin': '*' }, contentType: 'application/atom+xml',
    body: '<?xml version="1.0" encoding="UTF-8"?><feed xmlns="http://www.w3.org/2005/Atom"><id>urn:walk</id>' +
      '<title>A Catalogue With A Rather Long Name</title><updated>2026-10-01T00:00:00Z</updated>' +
      '<link rel="next" href="/walk-2.xml" type="application/atom+xml;profile=opds-catalog;kind=acquisition"/>' +
      '<entry><title>A Book With A Rather Long Title</title><id>walked</id><author><name>Someone</name></author>' +
      '<link rel="http://opds-spec.org/acquisition" href="/walked.epub" type="application/epub+zip"/></entry></feed>',
  }));
  await start(page);
  if (design) await designChosen(page, design);
  const seen = new Set();
  const check = async screen => {
    await look(screen);
    for (const id of await page.evaluate(() => [...document.querySelectorAll('[role=dialog]')]
      .filter(e => e.checkVisibility() && e.getClientRects().length > 0).map(e => e.id))) seen.add(id);
  };
  await check('the empty library');
  await importFiles(page, [
    epubFile({ title: FIRST_BOOK, author: 'Someone With A Rather Long Name' }),
    epubFile({ title: 'Short', author: 'S' }),
  ], 2);
  // the minute turned between the two, or did not, as asked: the later book is first, or the first by title
  if (minuteTurns !== undefined) await expect(cards(page).first(), 'the first book listed').toContainText(minuteTurns ? 'Short' : FIRST_BOOK);
  await check('the library');
  // the sort and view menu, and the shelves' own screens (quire#404)
  await openSortMenu(page);
  await check('the sort and view menu');
  await back();
  await expect(page.getByRole('menu', { name: 'Sort and view' })).toBeHidden();
  for (const shelf of ['Hidden', 'Archived', 'Trash']) {
    await libraryMenu(page);
    await menuItem(page, shelf).click();
    await expect(shelfTitle(page)).toHaveText(shelf);
    await check(`the ${shelf} screen`);
    await back();
    await expect(shelfTitle(page)).toBeHidden();
  }
  await bookMenu(page, 'Short');
  await check('the book menu');
  await menuItem(page, 'Collections').click();
  await expect(dialog(page, 'Collections')).toBeVisible();
  await check('the collections panel');
  await dialog(page, 'Collections').getByRole('button', { name: 'New collection' }).click();
  await expect(dialog(page, 'New collection')).toBeVisible();
  await check('the new collection dialog');
  await back();
  await back();
  await bookMenu(page, 'Short');
  await menuItem(page, 'Book info').click();
  await expect(dialog(page, 'Book info')).toBeVisible();
  await check('book info');
  await back();
  await libraryMenu(page);
  await check('the library menu');
  await back();
  // a book marked Want to read, so the bookshelf walked below shows a spine (keyword: bookshelf)
  await bookMenu(page, 'Short');
  await menuItem(page, 'Add to Want to read').click();
  await expect(page.getByRole('menu', { name: 'Book menu' })).toBeHidden();
  for (const name of ['Reading statistics', 'Catalogues', 'Bookshelf', 'About Quire']) {
    await libraryMenu(page);
    await menuItem(page, name).click();
    await expect(page.getByRole('dialog', { name: name === 'About Quire' ? 'About Quire' : name, exact: true })).toBeVisible();
    await check(name);
    await back();
  }
  await libraryMenu(page);
  await menuItem(page, 'Catalogues').click();
  await dialog(page, 'Catalogues').getByRole('group', { name: 'Project Gutenberg' }).getByRole('button', { name: 'Project Gutenberg' }).click();
  // its close by its id: its words are the look's (Close catalogue, or Done in Apple's; keyword: look structure)
  const browsed = page.getByRole('dialog').filter({ has: page.locator('#catalogue-close') });
  await expect(browsed.getByRole('group', { name: 'A Book With A Rather Long Title' })).toBeVisible();
  await expect(browsed.getByRole('button', { name: 'Next', exact: true })).toBeVisible();
  await check('a catalogue\'s page');
  await browsed.locator('#catalogue-close').click();
  await expect(browsed).toBeHidden();
  await librarySettings(page);
  await check('Settings');
  // a dictionary, so the Dictionaries screen lists one and a word is looked up below
  const made = createStardict({ name: 'Pocket English', entries: [{ word: 'ephemeral', article: 'lasting a very short time' }] });
  await settingsButton(page, 'Dictionaries').click();
  await page.getByLabel('Import dictionary').setInputFiles([
    rawFile('walk.ifo', made.ifo), rawFile('walk.idx', made.idx), rawFile('walk.dict', made.dict)]);
  await expect(dialog(page, 'Dictionaries').getByRole('status')).toHaveText('Dictionary added.', { timeout: 30000 });
  await back();
  for (const row of ['Sync', 'Dictionaries', 'About Quire']) {
    await settingsButton(page, row).click();
    await expect(page.getByRole('dialog', { name: row, exact: true })).toBeVisible();
    await check(row);
    if (row === 'Sync') await syncSteps(page, check, back);
    await back();
  }
  await back();
  await expect(settingsScreen(page)).toBeHidden();
  await bookMenu(page, 'Short');
  await menuItem(page, 'Move to Trash').click();
  await expect(page.getByRole('button', { name: 'Undo', exact: true })).toBeVisible();
  await check('the Undo toast');
  // the offer stays until it is dismissed (quire#364): it would cover the next steps
  await page.getByRole('status').filter({ has: page.getByRole('button', { name: 'Undo', exact: true }) })
    .getByRole('button', { name: 'Dismiss' }).click();
  await expect(page.getByRole('button', { name: 'Undo', exact: true })).toBeHidden();
  await openShelf(page, 'Trash');
  await check('the Trash with its heading and Empty');
  await page.getByRole('button', { name: 'Empty Trash' }).click();
  await expect(emptyTrashDialog(page)).toBeVisible();
  await check('the Empty the Trash dialog');
  await back();
  await back();
  // a note and a picture in its second chapter, so the note and the
  // picture's viewer open (the picture by a double tap, quire#365)
  await readBook(page, {
    title: 'A Rather Long Title, Read', author: 'L',
    rawChapters: [...chapters(1), { body: '<p>ephemeral claims<a epub:type="noteref" href="#n1">1</a>.</p><p><img src="images/map.png" alt="the map"/></p>' +
      '<aside epub:type="footnote" id="n1"><p>The note.</p></aside>' }],
    extraImages: [{ name: 'images/map.png', data: solidPng(120, 120) }],
  });
  await showChrome(page);
  await check('the reader with its bars');
  for (const name of ['Contents', 'Annotations']) {
    await clickControl(page, name);
    await expect(dialog(page, name)).toBeVisible();
    await check(name);
    await back();
  }
  for (const tab of ['Look', 'Page', 'Turning', 'Read aloud']) {
    await openReadingSettings(page, tab);
    await check(`Reading settings, ${tab}`);
  }
  // each toggle of the Page tab on, too: its look on is checked as well
  await openReadingSettings(page, 'Page');
  for (const name of ['Full screen while reading', 'Lock rotation']) {
    const toggle = readingSettings(page).getByRole('button', { name, exact: true });
    await toggle.click();
    await expect(toggle).toHaveAttribute('aria-pressed', 'true');
  }
  await check('Reading settings, Page, its switches on');
  await back();
  // with Full screen on, closing the sheet leaves browser full screen, the window is resized and the
  // chapter laid out again, and a page shown hides the bars once more (quire#314): bringing them up
  // and pressing Search are tried again together until the press lands (quire#536; clickControl's way)
  await expect(async () => {
    await showChrome(page);
    await topBar(page).getByRole('button', { name: 'Search in book' }).click({ timeout: 2000 });
  }).toPass({ timeout: 20000 });
  await expect(dialog(page, 'Search in book')).toBeVisible();
  await check('Search in book');
  await back();
  // the note, the picture and a word looked up, in the second chapter
  const map = bookPage(page).getByRole('img', { name: 'the map' });
  // (read from the page: the picture is not there until its chapter is)
  const shown = () => page.evaluate(() => [...document.querySelectorAll('[role=document] img[alt="the map"]')].some(i => {
    const r = i.getBoundingClientRect();
    return r.width > 0 && r.left >= 0 && r.right <= innerWidth && r.top >= 0 && r.bottom <= innerHeight;
  }));
  // (a chapter's pictures come in over a moment, quire#1105: a page whose picture is not yet drawn
  // is the picture's page too, and a key pressed on the chapter's last page turns nothing)
  const drawn = () => page.evaluate(() => [...document.querySelectorAll('[role=document] img[alt="the map"]')]
    .every(i => i.complete && i.naturalWidth > 0));
  for (let turn = 0; turn < 60; turn++) {
    await expect.poll(drawn).toBe(true);
    if (await shown()) break;
    const before = await visibleText(page);
    await page.keyboard.press('ArrowRight');
    // what a failure shows: the key sent and the page's state (quire#1105)
    try {
      await expect.poll(async () => (await visibleText(page)) !== before || !(await drawn()) || (await shown())).toBe(true);
    } catch (error) {
      throw new Error(`ArrowRight pressed on turn ${turn}, the page still shows ${JSON.stringify(before)}, picture shown: ${await shown()}, drawn: ${await drawn()}\n${error.message}`);
    }
  }
  await expect(map).toBeInViewport();
  await bookPage(page).getByRole('link', { name: '1', exact: true }).click();
  await expect(dialog(page, 'Footnote')).toBeVisible();
  await check('a footnote');
  await back();
  await expect.poll(() => map.evaluate(i => i.naturalWidth)).toBe(120);
  await map.dblclick();
  await expect(dialog(page, 'Image')).toBeVisible();
  await check('the picture viewer');
  await back();
  await selectText(page, 0, 9);
  await expect(page.getByRole('toolbar', { name: 'Selection' })).toBeVisible();
  await check('the selection\'s toolbar');
  await page.getByRole('toolbar', { name: 'Selection' }).getByRole('button', { name: 'Look up', exact: true }).click();
  await expect(dialog(page, 'Dictionary')).toBeVisible();
  await check('a word looked up');
  await back();
  // the word looked up is kept: the Words screen lists it, and the review shows it (keyword: vocabulary)
  await toLibrary(page);
  await libraryMenu(page);
  await menuItem(page, 'Words').click();
  const words = page.getByRole('dialog', { name: 'Words', exact: true });
  await expect(words).toBeVisible();
  await expect(words.getByRole('group', { name: /ephemeral/i })).toBeVisible();
  await check('Words');
  await words.getByRole('button', { name: 'Review', exact: true }).click();
  await expect(page.getByRole('dialog', { name: 'Review', exact: true })).toBeVisible();
  await check('Review');
  await back();
  await back();
  // and the book again, where the walk ends
  await openBook(page, 'A Rather Long Title, Read');
  const unwalked = await page.evaluate(seen => [...document.querySelectorAll('[role=dialog]')]
    .map(e => e.id).filter(id => !seen.includes(id)), [...seen]);
  expect(unwalked, 'screens this walk never checked: walk them here').toEqual([]);
}
