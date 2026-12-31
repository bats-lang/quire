// Layout at every screen size (the configuration runs this file in all
// its projects, down to narrow's 320 px, WCAG 1.4.10's width): nothing
// spills out of the window, the page fills it, the bars' controls fit,
// and no control's name or text is cut off on any screen (#265).

import { test, expect, onAndroid } from './fixtures.js';
import {
  collectionButton, start, epubFile, importFiles, readBook, openBook, showChrome, chapters, cards, importInput, bookPage,
  chapterTitle, bareReader, indicator, libraryMenu, menuItem, dialog, librarySettings, settingsScreen,
  settingsButton, bookMenu, clickControl, openSettings, toLibrary, topBar,
  readingSettings, openReadingSettings, openShelf, emptyTrashDialog, shelfTitle, place, placeChanged, selectText, rawFile, startsOnPage, onPage, librarySearch, chooseInSortMenu,
  rawMouse, fontsReady, framesPassed, reload,
} from './helpers.js';
import { failLibrary, healReads, stubReads, libraryFailures } from './storage-stub.js';
import { legacyLibrary, bookKey, store, put, forgetRecords, syncEnded, reloadSettled } from './legacy-library.js';
import { checkPageMargins } from './page-margins.js';
import { coveredByBanner, textContrastShort, cardMoreBoxes, switchNotesShown, switchNotesMissing, toastClear } from './controls-shown.js';
import { fits } from './fits.js';
import { timersDrained } from './quiet.js';
import { solidPng } from './create-epub.js';
import { createStardict } from './create-stardict.js';
import { walkEveryScreen, appPlayed, syncSteps } from './walk.js';

/** The names of the visible controls among locators that reach out of
    the window's width */
async function outside(page, locators) {
  const width = page.viewportSize().width;
  const bad = [];
  for (const loc of locators) {
    for (const e of await loc.all()) {
      if (!(await e.isVisible())) continue;
      const r = await e.boundingBox();
      if (r.x < -1 || r.x + r.width > width + 1) bad.push(await e.evaluate(e => e.getAttribute('aria-label') || e.textContent));
    }
  }
  return bad;
}

test('the library fits the window', async ({ page }) => {
  await start(page);
  await importFiles(page, [
    epubFile({ title: 'A Rather Long Title For A Book That Goes On', author: 'Someone With A Long Name' }),
    epubFile({ title: 'Short', author: 'S' }),
  ], 2);
  expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true);
  expect(await outside(page, [page.getByRole('button'), page.getByRole('searchbox'), importInput(page), cards(page)])).toEqual([]);
  const ib = await importInput(page).boundingBox();
  expect(ib.height).toBeGreaterThanOrEqual(32);
});

test('the page fills the window, and the bars fit it', async ({ page }) => {
  await start(page);
  await readBook(page, { title: 'Full Page', author: 'L', rawChapters: chapters(2) });
  const v = page.viewportSize();
  const c = await bookPage(page).boundingBox();
  expect(c.width).toBeGreaterThan(v.width * 0.95);
  expect(c.height).toBeGreaterThan(v.height * 0.9);
  // the text is not cut at the page's sides
  const cut = await bookPage(page).evaluate(doc => {
    const c = doc.getBoundingClientRect();
    return [...doc.querySelectorAll('p')].some(p => {
      const r = p.getClientRects();
      return [...r].some(x => x.left < c.left - 1 && x.right > c.left + 1);
    });
  });
  expect(cut).toBe(false);
  await showChrome(page);
  await expect(chapterTitle(page)).toBeVisible();
  expect(await outside(page, [
    page.getByRole('navigation', { name: 'Book' }).getByRole('button'),
    page.getByRole('toolbar', { name: 'Page controls' }).getByRole('button'),
    indicator(page),
    page.getByRole('slider', { name: 'Place in book' }),
  ])).toEqual([]);
  expect(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth)).toBe(true);
});

/** The reader's bars as laid out now, measured at once (they hide
    themselves after 5 s): each visible button's box and name, the
    label's parts' boxes, the slider's box, and each label part's text
    whole or not */
async function bars(page) {
  return page.evaluate(() => {
    const toolbar = document.querySelector('[role=toolbar][aria-label="Page controls"]');
    const shown = e => e.checkVisibility() && e.getClientRects().length > 0;
    const box = e => { const r = e.getBoundingClientRect(); return { x: r.x, y: r.y, width: r.width, height: r.height, name: e.getAttribute('aria-label') || e.textContent.trim() }; };
    const status = toolbar.querySelector('[role=status]');
    const percent = status.parentElement.lastElementChild;
    return {
      buttons: [...toolbar.querySelectorAll('button')].filter(shown).map(box),
      label: [status, percent].filter(shown).map(box),
      // (the title and " · page " are read out, not shown, on a phone: 1 px)
      slider: box(toolbar.querySelector('[role=slider]')),
      cut: [status, ...status.children, percent].filter(shown).filter(e => e.clientWidth > 1 && e.scrollWidth > e.clientWidth + 1).map(e => e.textContent),
    };
  });
}

const overlap = (a, b) => a.x < b.x + b.width - 1 && b.x < a.x + a.width - 1 && a.y < b.y + b.height - 1 && b.y < a.y + a.height - 1;

// #274: the bottom bar in two rows, the place ("6 of 40 in chapter ·
// 1%") whole over the scrubber with the page turns at its ends, and the
// tools in a row of their own, each a 48 px target, nothing over another
test("the reader's bottom bar: the progress row over the tools row, nothing cut or overlapping", async ({ page }) => {
  await start(page);
  await readBook(page, { title: 'Bars', author: 'L', rawChapters: chapters(12, 40) });
  await showChrome(page);
  const measured = await bars(page);
  expect(measured.cut, 'cut off in the label').toEqual([]);
  const all = [...measured.buttons, ...measured.label, measured.slider];
  for (let i = 0; i < all.length; i++) {
    for (let j = i + 1; j < all.length; j++) {
      expect(overlap(all[i], all[j]), `${all[i].name} over ${all[j].name}`).toBe(false);
    }
  }
  const width = page.viewportSize().width;
  for (const b of all) expect(b.x >= -1 && b.x + b.width <= width + 1, `${b.name} out of the window`).toBe(true);
  const button = name => measured.buttons.find(b => b.name === name);
  const previous = button('Previous page'), next = button('Next page');
  const middle = b => b.y + b.height / 2;
  // the page turns at the scrubber's ends, on its row
  expect(previous.x + previous.width).toBeLessThanOrEqual(measured.slider.x + 1);
  expect(next.x).toBeGreaterThanOrEqual(measured.slider.x + measured.slider.width - 1);
  expect(Math.abs(middle(previous) - middle(measured.slider))).toBeLessThan(4);
  expect(Math.abs(middle(next) - middle(measured.slider))).toBeLessThan(4);
  // the label over it
  for (const part of measured.label) expect(part.y + part.height).toBeLessThanOrEqual(measured.slider.y + 1);
  // the tools under it, in one row, each at least 48 px
  const tools = ['Contents', 'Reading settings', 'Annotations'].map(button);
  for (const tool of tools) {
    expect(tool.y).toBeGreaterThanOrEqual(measured.slider.y + measured.slider.height - 1);
    expect(tool.width).toBeGreaterThanOrEqual(48);
    expect(tool.height).toBeGreaterThanOrEqual(48);
    expect(Math.abs(middle(tool) - middle(tools[0]))).toBeLessThan(2);
  }
  await fits(page, 'the reader with its bars');
});

// #274: every icon is a glyph of the bundled icon face, drawn in the
// bar's own text colour; none is an emoji, which a platform may draw as
// a colour picture
test("no bar button's text is an emoji, and the icons' face is there", async ({ page }) => {
  await start(page);
  await readBook(page, { title: 'Icons', author: 'L', rawChapters: chapters(2) });
  const texts = await page.evaluate(() => [...document.querySelectorAll('[role=navigation][aria-label=Book] button, [role=toolbar][aria-label="Page controls"] button')]
    .map(e => ({ name: e.getAttribute('aria-label') || e.textContent, text: e.textContent })));
  // the bars' buttons, narration's included, shown or not
  expect(texts.length).toBeGreaterThanOrEqual(12);
  for (const { name, text } of texts) {
    expect(/\p{Extended_Pictographic}|\u{FE0F}/u.test(text), `${name}: ${JSON.stringify(text)} is an emoji`).toBe(false);
  }
  const icons = texts.filter(t => /^[\u{E000}-\u{F8FF}]$/u.test(t.text));
  expect(icons.length).toBeGreaterThanOrEqual(11);
  const loaded = await page.evaluate(async glyphs => (await document.fonts.load("24px 'Material Symbols'", glyphs)).length, icons.map(t => t.text).join(''));
  expect(loaded, 'the icon face is loaded').toBe(1);
});

// quire#357: a placeholder is text under the contrast proof, in the
// dark and the light themes alike (the browser's own grey failed 4.5:1
// on the dark card)
for (const scheme of ['light', 'dark']) {
  test.describe(`placeholders, ${scheme}`, () => {
    test.use({ colorScheme: scheme });
    test(`the fields' placeholders read at 4.5:1 on a ${scheme} ground`, async ({ page }) => {
      await start(page);
      await importFiles(page, [epubFile({ title: 'Short', author: 'S' })], 1);
      await bookMenu(page, 'Short');
      await menuItem(page, 'Collections').click();
      await dialog(page, 'Collections').getByRole('button', { name: 'New collection' }).click();
      await expect(dialog(page, 'New collection').getByRole('textbox', { name: 'Name' })).toBeVisible();
      expect(await textContrastShort(page), 'the new collection dialog').toEqual([]);
      await page.keyboard.press('Escape');
      await page.keyboard.press('Escape');
      await librarySearch(page).click();
      expect(await textContrastShort(page), 'the library search').toEqual([]);
    });
  });
}

test('nothing is cut off in the library, its menus and its screens', async ({ page }) => {
  await start(page);
  await fits(page, 'the empty library');
  await importFiles(page, [
    epubFile({ title: 'A Rather Long Title For A Book That Goes On And On', author: 'Someone With A Rather Long Name' }),
    epubFile({ title: 'Short', author: 'S' }),
  ], 2);
  await fits(page, 'the library');
  const listBoxes = await cardMoreBoxes(page);
  expect(listBoxes.length, 'a book menu button on each card of the list').toBe(2);
  // a collection, so its row shows
  await bookMenu(page, 'Short');
  await menuItem(page, 'Collections').click();
  const collections = dialog(page, 'Collections');
  await collections.getByRole('button', { name: 'New collection' }).click();
  const name = dialog(page, 'New collection').getByRole('textbox', { name: 'Name' });
  await fits(page, 'the new collection dialog');
  await name.fill('Books to read on the long journey home');
  await name.press('Enter');
  await expect(collections.getByRole('button', { name: 'Books to read on the long journey home' })).toBeVisible();
  await fits(page, 'the collections panel');
  await collections.getByRole('button', { name: 'Done' }).click();
  await expect(collectionButton(page)).toBeVisible();
  await fits(page, 'the library with a collection');
  await chooseInSortMenu(page, 'Grid');
  await fits(page, 'the library as a grid');
  // quire#495: the book menu button is one box, in the list and in the grid
  // (not stretched to the card's height, nor under 48 px)
  const gridBoxes = await cardMoreBoxes(page);
  expect(gridBoxes.length, 'a book menu button on each card of the grid').toBe(2);
  expect([...new Set([...listBoxes, ...gridBoxes])], 'the book menu button differs between list and grid').toHaveLength(1);
  await chooseInSortMenu(page, 'List');
  await bookMenu(page, 'Short');
  await fits(page, 'the book menu');
  await menuItem(page, 'Book info').click();
  await expect(dialog(page, 'Book info')).toBeVisible();
  await fits(page, 'book info');
  await page.keyboard.press('Escape');
  await libraryMenu(page);
  await fits(page, 'the library menu');
  await menuItem(page, 'Reading statistics').click();
  await expect(dialog(page, 'Reading statistics')).toBeVisible();
  await fits(page, 'the reading statistics');
  await page.keyboard.press('Escape');
  await libraryMenu(page);
  await menuItem(page, 'Catalogues').click();
  await expect(dialog(page, 'Catalogues')).toBeVisible();
  await fits(page, 'the catalogues');
  await page.keyboard.press('Escape');
  await librarySettings(page);
  await fits(page, 'Settings');
  await settingsButton(page, 'Sync').click();
  await expect(dialog(page, 'Sync')).toBeVisible();
  await fits(page, 'Sync');
  await syncSteps(page, screen => fits(page, screen));
  await page.keyboard.press('Escape');
  await settingsButton(page, 'Dictionaries').click();
  await expect(dialog(page, 'Dictionaries')).toBeVisible();
  await fits(page, 'Dictionaries');
  await page.keyboard.press('Escape');
  await page.keyboard.press('Escape');
  await expect(settingsScreen(page)).toBeHidden();
  // the one red question
  await bookMenu(page, 'Short');
  await menuItem(page, 'Move to Trash').click();
  // the offer stays until it is dismissed (quire#364), over the menu on a short screen
  await page.getByRole('status').filter({ has: page.getByRole('button', { name: 'Undo', exact: true }) }).getByRole('button', { name: 'Dismiss' }).click();
  await openShelf(page, 'Trash');
  await fits(page, 'the Trash with its heading and Empty');
  await page.getByRole('button', { name: 'Empty Trash' }).click();
  await expect(emptyTrashDialog(page)).toBeVisible();
  await fits(page, 'the Empty the Trash dialog');
  await page.keyboard.press('Escape');
  await page.keyboard.press('Escape');
  await expect(shelfTitle(page)).toBeHidden();
});

test('nothing is cut off in the reader, its bars and its panels', async ({ page }) => {
  await start(page);
  await readBook(page, { title: 'A Rather Long Title For A Book That Goes On And On', author: 'L', rawChapters: chapters(3) });
  await showChrome(page);
  await fits(page, 'the reader with its bars');
  await clickControl(page, 'Contents');
  await expect(dialog(page, 'Contents')).toBeVisible();
  await fits(page, 'Contents');
  await page.keyboard.press('Escape');
  await openSettings(page);
  await fits(page, 'Reading settings');
  // each of its tabs (#288)
  for (const tab of ['Look', 'Page', 'Turning', 'Read aloud']) {
    await openReadingSettings(page, tab);
    await fits(page, `Reading settings, ${tab}`);
  }
  await page.keyboard.press('Escape');
  await clickControl(page, 'Annotations');
  await expect(dialog(page, 'Annotations')).toBeVisible();
  await fits(page, 'Annotations');
  await page.keyboard.press('Escape');
  await showChrome(page);
  await topBar(page).getByRole('button', { name: 'Search in book' }).click();
  await expect(dialog(page, 'Search in book')).toBeVisible();
  await fits(page, 'Search in book');
  await page.keyboard.press('Escape');
  await toLibrary(page);
});

/** The book's text on the page shown: each line box of the page's
    paragraphs that is on screen (the page's other columns lie beside
    it, out of sight) */
async function shownLines(page) {
  return bookPage(page).evaluate(doc => {
    const box = doc.getBoundingClientRect();
    const lines = [];
    for (const p of doc.querySelectorAll('p')) {
      for (const r of p.getClientRects()) {
        if (r.width > 0 && r.right > box.left + 1 && r.left < box.right - 1) lines.push({ left: r.left, right: r.right, top: r.top, bottom: r.bottom });
      }
    }
    return lines;
  });
}

// A screen's cutout (a camera hole, a notch) and rounded corners, as
// the browser reads them out (env(safe-area-inset-*)): Android's
// WebView gives the page the cutout's insets, in full screen too, and
// the page's text keeps out of them on every side (#275). Chromium's
// DevTools set the insets here, as a phone with a cutout at its top
// (in portrait) or its side (in landscape) would
test('the page keeps its text out of the safe area: a cutout above or beside it', async ({ page }) => {
  const insets = { top: 64, left: 48, right: 24, bottom: 30 };
  const devtools = await page.context().newCDPSession(page);
  await devtools.send('Emulation.setSafeAreaInsetsOverride', { insets });
  await start(page);
  await readBook(page, { title: 'Cutout', author: 'L', rawChapters: chapters(3, 60) });
  const v = page.viewportSize();
  const twoColumns = v.width > v.height && v.width >= 960;
  for (const turn of [false, true]) {
    if (turn) await page.keyboard.press('ArrowRight');
    await expect.poll(async () => (await shownLines(page)).length).toBeGreaterThan(0);
    const lines = await shownLines(page);
    const outside = lines.filter(r => r.left < insets.left - 1 || r.right > v.width - insets.right + 1
      || r.top < insets.top - 1 || r.bottom > v.height - insets.bottom + 1);
    expect(outside, `text in the safe area's insets on ${turn ? 'the second' : 'the first'} page`).toEqual([]);
    // a spread still shows two columns beside a cutout
    const columns = new Set(lines.map(r => Math.round(r.left / 40)));
    if (twoColumns) expect(columns.size, 'a spread\'s two columns').toBeGreaterThanOrEqual(2);
  }
  await fits(page, 'the reader beside a cutout');
});

// Scrolled, the text scrolls only inside the reading area (#296): it is
// clipped below the top inset (the status bar) and above the footer,
// which keeps its own band clear of the bottom inset, so no line is
// drawn under the footer or a system bar, wherever the chapter is
// scrolled to. A turn scrolls the area's height less a line, so the
// line cut at its foot is whole at the next screen's head; and the
// bands beside the area are still the page's, for a tap or a drag
for (const insets of [
  { top: 0, left: 0, right: 0, bottom: 0 },
  { top: 45, left: 0, right: 0, bottom: 24 },
  { top: 24, left: 0, right: 0, bottom: 48 },
]) {
  test(`scrolled, the text is clipped to the reading area, clear of its footer and the screen's insets (insets ${insets.top}/${insets.bottom})`, async ({ page }) => {
    test.setTimeout(120000);
    const devtools = await page.context().newCDPSession(page);
    await devtools.send('Emulation.setSafeAreaInsetsOverride', { insets });
    await start(page);
    await readBook(page, { title: 'Scrolled', author: 'L', rawChapters: chapters(2, 60) });
    await openReadingSettings(page, 'Page');
    await readingSettings(page).getByRole('group', { name: 'Layout' }).getByRole('button', { name: 'Scroll', exact: true }).click();
    await readingSettings(page).getByRole('button', { name: 'Close', exact: true }).click();
    const view = bookPage(page);
    await expect.poll(() => view.evaluate(e => getComputedStyle(e).overflowY)).toBe('auto');
    await barsDown(page);
    // turned a screen at a time (the first turn lands on the screens'
    // steps, which the later ones are measured from), then scrolled by
    // hand to where lines fall across the area's edges
    await checkPageMargins(page, 'scrolled, at the chapter\'s head');
    for (let turn = 0; turn < 3; turn++) {
      const before = await view.evaluate(e => ({ top: e.scrollTop, height: e.clientHeight, line: parseFloat(getComputedStyle(e).lineHeight) }));
      await page.keyboard.press('ArrowRight');
      await expect.poll(() => view.evaluate(e => e.scrollTop)).toBeGreaterThan(before.top);
      const moved = (await view.evaluate(e => e.scrollTop)) - before.top;
      if (turn > 0) {
        expect(moved, 'a turn keeps the last line of the screen before').toBeLessThanOrEqual(before.height - before.line + 1);
        expect(moved, 'a turn scrolls the reading area less a line').toBeGreaterThanOrEqual(before.height - before.line - 2);
      }
      await barsDown(page);
      await checkPageMargins(page, `scrolled, turn ${turn + 1}`);
    }
    for (const by of [37, 211]) {
      await view.evaluate((e, by) => { e.scrollTop += by; }, by);
      await barsDown(page);
      const found = await checkPageMargins(page, `scrolled by hand ${by}px more`);
      expect(found, 'a scrolled page with the bars down to measure').not.toBeNull();
    }
    // a tap in a band beside the area lands on the page
    const bands = await page.evaluate(() => {
      const doc = document.querySelector('[role=document]');
      const box = doc.getBoundingClientRect();
      const on = (x, y) => !!document.elementFromPoint(x, y)?.closest('[role=document]');
      return { above: on(8, box.top / 2), below: on(8, (box.bottom + innerHeight) / 2) };
    });
    expect(bands, 'the bands above and below the reading area are the page\'s').toEqual({ above: true, below: true });
  });
}

// The reading settings' sheet scrolls within the window, and its Close
// and tabs stay in reach however far it is scrolled, in full screen too
// (#275: in full screen the sheet could no longer be scrolled to Close)
test('the reading settings sheet scrolls within the window, Close always in reach, in full screen too', async ({ page }, testInfo) => {
  await start(page);
  await readBook(page, { title: 'Sheet', author: 'L', rawChapters: chapters(1) });
  await openReadingSettings(page, 'Page');
  await readingSettings(page).getByRole('button', { name: 'Full screen while reading', exact: true }).click();
  // (in the Android app, full screen is a setting the system bars follow only
  // while a book is read with its own bars away: the sheet is open with them
  // up, so the switch is on and nothing is hidden yet; quire#348)
  if (onAndroid(testInfo)) await expect(readingSettings(page).getByRole('button', { name: 'Full screen while reading', exact: true })).toHaveAttribute('aria-pressed', 'true');
  else await expect.poll(() => page.evaluate(() => !!document.fullscreenElement)).toBe(true);
  await openReadingSettings(page, 'Look');
  const panel = dialog(page, 'Reading settings');
  const close = panel.getByRole('button', { name: 'Close', exact: true });
  const tabs = panel.getByRole('tablist', { name: 'Reading settings' });
  const last = panel.getByRole('button', { name: 'Reset reading settings', exact: true });
  const within = () => panel.evaluate(e => {
    const r = e.getBoundingClientRect();
    return r.top >= -1 && r.bottom <= innerHeight + 1;
  });
  expect(await within(), 'the sheet within the window').toBe(true);
  // scrolled from its top to its end, by the wheel as a reader would
  await panel.evaluate(e => { e.scrollTop = 0; });
  await expect(close).toBeInViewport({ ratio: 1 });
  const box = await panel.boundingBox();
  // over the rows' names, not a control, in the sheet's upper part: the
  // headless Chromium, on the tablet's 1024 px window, delivered a wheel
  // at the sheet's middle (736 px down) to the DOM without scrolling it
  // (observed with the sheet at 55%, where it must scroll; at its upper
  // part the same wheel scrolls)
  await rawMouse(page, 'move', box.x + 24, box.y + box.height * 0.2);
  for (let i = 0; i < 20; i++) await rawMouse(page, 'wheel', 0, 400);
  await expect.poll(() => panel.evaluate(e => e.scrollTop + e.clientHeight >= e.scrollHeight - 1)).toBe(true);
  await expect(last).toBeInViewport({ ratio: 1 });
  await expect(close).toBeInViewport({ ratio: 1 });
  await expect(tabs).toBeInViewport({ ratio: 1 });
  await fits(page, 'Reading settings, in full screen');
  await close.click();
  await expect(panel).toBeHidden();
  if (!onAndroid(testInfo)) await page.evaluate(() => document.exitFullscreen());
});

// Every screen, sheet and tab of the app, the Android app's own rows
// shown (the rotation lock, the brightness): no control's text cut (a
// select's too: the brightness's "System" was cut to "Syste…") and no
// toggle whose state shows only in aria-pressed (quire#300). Then every
// dialog the app has made must have been one of those checked, so a
// screen added later is walked here or this fails, naming it. The clock is
// held, and each walk made with its two books added in one minute and in two:
// the library's order, and so what lies under the Undo toast, differs (quire#1528)
for (const [minute, minuteTurns] of [['the same minute', false], ['the next minute', true]]) {
  test(`in the app, every screen shows each control's whole text and each toggle's state, and none is left unwalked, the second book added in ${minute}`, async ({ page }) => {
    await page.addInitScript(appPlayed);
    await walkEveryScreen(page, {
      minuteTurns,
      look: screen => fits(page, screen),
      back: () => page.keyboard.press('Escape'),
    });
  });

  // quire#1335, quire#1434 and quire#1433 (keyword: platform look): the same walk in Apple's look, Adwaita's and Fluent's, as the walk
  // above is made, the Android app's own rows shown, and in every project, the android one too: the reader's Design
  // (Settings of a book, Look) makes any shell HIG, Adwaita or Fluent (src/look.bats, look_choice).
  // Every screen wears it and keeps every check of fits: no text cut, 48 px targets, the placeholders' contrast, a
  // chosen tab's cue that is not a tint alone
  for (const [design, worn] of [['Apple', 'hig'], ['Adwaita', 'adwaita'], ['Fluent', 'fluent']]) {
    test(`in the app, in ${design}'s look, every screen shows each control's whole text and each toggle's state, and none is left unwalked, the second book added in ${minute}`, async ({ page }) => {
      await page.addInitScript(appPlayed);
      await walkEveryScreen(page, {
        design,
        minuteTurns,
        look: async screen => {
          await expect(page.locator('#bats-root'), `the look on ${screen}`).toHaveAttribute('data-look', worn);
          await fits(page, screen);
        },
        back: () => page.keyboard.press('Escape'),
      });
    });
  }
}

// The Design row has five choices since Fluent (quire#1434, quire#1433, keyword: platform look): on a narrow phone they take a
// second line, each whole, in the window and pressable, in every look
test('on a phone 320 or 360 px wide the Design choices are each shown whole and can be pressed, in every look', async ({ page }, testInfo) => {
  test.skip(testInfo.project.name !== 'desktop', 'the test sets its own window sizes: once, in desktop, is enough');
  await start(page);
  await readBook(page, { title: 'Designed', author: 'Chooser', rawChapters: chapters(1) });
  await openReadingSettings(page, 'Look');
  const choices = readingSettings(page).getByRole('group', { name: 'Design' }).getByRole('button');
  await expect(choices).toHaveText(['Device', 'Material', 'Apple', 'Adwaita', 'Fluent']);
  for (const width of [360, 320]) {
    await page.setViewportSize({ width, height: 800 });
    for (const [design, worn] of [['Device', 'material'], ['Material', 'material'], ['Apple', 'hig'], ['Adwaita', 'adwaita'], ['Fluent', 'fluent']]) {
      const choice = choices.filter({ hasText: design });
      await choice.click();
      await expect(choice).toHaveAttribute('aria-pressed', 'true');
      await expect(page.locator('#bats-root')).toHaveAttribute('data-look', worn);
      expect(await outside(page, [choices]), `choices out of the window in ${design} at ${width} px`).toEqual([]);
      await fits(page, `the Design row in ${design} at ${width} px`);
    }
  }
});

// What toastClear finds (quire#1528): the control Covered lies under a toast 60 px tall, 16 px above the window's foot, with
// `room` px under it to scroll into, in the page or in a box that scrolls, or fixed, where no scroll moves it
for (const [held, room, found] of [
  ['the page, with room to scroll it clear', 176, []],
  ['the page, with too little room', 20, ['Covered is under the toast']],
  ['a box that scrolls, with room to scroll it clear', 176, []],
  ['a box that scrolls, with too little room', 20, ['Covered is under the toast']],
  ['a fixed bar, over a page with room', 176, ['Covered is under the toast']],
]) {
  test(`a control under a toast is found only when it cannot be scrolled clear: ${held}`, async ({ page }) => {
    const control = 'height: 48px; width: 100%; display: block';
    const above = `<div style="height: calc(100vh - 80px)"></div>`;
    const list = `${above}<button style="${control}">Covered</button><div style="height: ${room}px"></div>`;
    const shown = held.startsWith('the page') ? list
      : held.startsWith('a box') ? `<div id="box" style="height: 100vh; overflow-y: auto">${list}</div>`
        : `${above}<div style="height: ${48 + room}px"></div><button style="position: fixed; bottom: 32px; ${control}">Covered</button>`;
    await page.setContent(`<!DOCTYPE html><body style="margin: 0">${shown}<div class="toast" style="position: fixed; bottom: 16px; left: 0; width: 100%; height: 60px">Said</div>`);
    expect(await toastClear(page)).toEqual(found);
    // the check leaves the page where the reader had it
    expect(await page.evaluate(() => [scrollY, document.getElementById('box')?.scrollTop ?? 0])).toEqual([0, 0]);
  });
}

// fits asks the page once for all its checks (keyword: fits-together): a round trip to the page costs the same whatever it asks,
// and the walk of the app's screens makes one for each screen. Fewer of them is how a walk is shorter on a busy runner
test('fits makes one round trip to the page for all its checks, and each check still finds its fault', async ({ page }) => {
  await page.setContent('<!DOCTYPE html><html style="--space-inset: 8px"><body style="margin: 0; padding: 24px"><button style="width: 20px; height: 20px">x</button>');
  let roundTrips = 0;
  const counted = { evaluate: (...asked) => { roundTrips++; return page.evaluate(...asked); } };
  await expect(fits(counted, 'the small button')).rejects.toThrow(/touch targets under 48 px on the small button/);
  expect(roundTrips, 'round trips to the page for one screen').toBe(1);
  await page.setContent('<!DOCTYPE html><html style="--space-inset: 8px"><body style="margin: 0; padding: 24px"><button style="width: 48px; height: 48px">Fine</button>');
  await fits(counted, 'the large button');
  expect(roundTrips, 'round trips to the page for two screens').toBe(2);
});

/** The book's text lines as far as they show: each line box of the
    page's paragraphs, cut to the box the page scrolls in (scrolled, a
    line half out of it shows only its part in it) */
async function seenLines(page) {
  return bookPage(page).evaluate(doc => {
    const box = doc.getBoundingClientRect();
    const lines = [];
    for (const p of doc.querySelectorAll('p')) {
      for (const r of p.getClientRects()) {
        const top = Math.max(r.top, box.top), bottom = Math.min(r.bottom, box.bottom);
        if (r.width > 0 && bottom - top > 0.5 && r.right > box.left + 1 && r.left < box.right - 1) lines.push({ top, bottom, text: p.textContent.slice(0, 20) });
      }
    }
    return lines;
  });
}

// quire#300: in the app, full screen asked for while the system still
// shows its bars (it may refuse, or bring them back at a swipe), and the
// chapter scrolled: the text keeps to the insets the WebView reports
// and stops above the running footer, scrolled part way as at its top.
// A padding scrolls with the text, so the text used to run on under the
// status bar, the footer and the navigation bar
test('in the app, scrolled and in full screen with the bars still shown, no text runs under the bars or the footer', async ({ page }) => {
  const insets = { top: 40, left: 0, right: 0, bottom: 48 };
  await page.addInitScript(appPlayed);
  const devtools = await page.context().newCDPSession(page);
  await devtools.send('Emulation.setSafeAreaInsetsOverride', { insets });
  await start(page);
  await readBook(page, { title: 'Scrolled Under', author: 'L', rawChapters: chapters(2, 80) });
  await openReadingSettings(page, 'Page');
  await readingSettings(page).getByRole('button', { name: 'Scroll', exact: true }).click();
  const full = readingSettings(page).getByRole('button', { name: 'Full screen while reading', exact: true });
  await full.click();
  await expect(full).toHaveAttribute('aria-pressed', 'true');
  await page.keyboard.press('Escape');
  const footer = page.locator('#footer');
  for (const by of [0, 333, 1000]) {
    await bookPage(page).evaluate((doc, by) => { doc.scrollTop = by; }, by);
    await expect.poll(async () => (await seenLines(page)).length).toBeGreaterThan(0);
    const v = page.viewportSize();
    const lines = await seenLines(page);
    const under = lines.filter(r => r.top < insets.top - 1 || r.bottom > v.height - insets.bottom + 1);
    expect(under, `text under the bars, scrolled ${by} px`).toEqual([]);
    if (await footer.isVisible()) {
      const f = await footer.boundingBox();
      expect(f.y + f.height, 'the footer above the bottom inset').toBeLessThanOrEqual(v.height - insets.bottom + 1);
      const covered = lines.filter(r => r.bottom > f.y + 1);
      expect(covered, `text at or under the footer, scrolled ${by} px`).toEqual([]);
    }
  }
});

/** The bars put down, so the running footer shows (a tap on the page's
    middle brings them up and puts them down) */
async function barsDown(page) {
  // reader acts: by acts, as a tap can land on the hint
  await bareReader(page);
  await expect(page.locator('#footer')).toBeVisible();
}

// A paged page keeps its last line clear of its running footer, the
// footer clear of the screen's bottom inset (Android's navigation bar,
// which the app is drawn over edge to edge), and its first line clear
// of the top inset (the status bar), so no line is cut in half (#296).
// With the bars down, on several pages and at several text sizes (a
// page's last line ends where the lines happen to fill it): with no
// insets, a gesture bar's and a three-button bar's. pageMargins says
// what each margin must be
for (const insets of [
  { top: 0, left: 0, right: 0, bottom: 0 },
  { top: 45, left: 0, right: 0, bottom: 24 },
  { top: 24, left: 0, right: 0, bottom: 48 },
]) {
  test(`the page's text keeps clear of its footer and the screen's insets (insets ${insets.top}/${insets.bottom})`, async ({ page }) => {
    test.setTimeout(180000);
    const devtools = await page.context().newCDPSession(page);
    await devtools.send('Emulation.setSafeAreaInsetsOverride', { insets });
    await start(page);
    await readBook(page, { title: 'Footer', author: 'L', rawChapters: chapters(2, 80) });
    for (const size of [18, 21, 24, 28]) {
      await openSettings(page);
      await page.getByRole('slider', { name: 'Size' }).fill(String(size));
      await page.keyboard.press('Escape');
      for (let turn = 0; turn < 4; turn++) {
        if (turn > 0) {
          const before = await place(page);
          await page.keyboard.press('ArrowRight');
          await placeChanged(page, before);
        }
        await barsDown(page);
        const found = await checkPageMargins(page, `size ${size}, page ${turn + 1}`);
        expect(found, 'a paged page with the bars down to measure').not.toBeNull();
      }
    }
    // and in full screen, measured the same way
    // (a browser's Fullscreen API, or in the Android app the status bar
    // hidden: either way the button is pressed)
    await openReadingSettings(page, 'Page');
    const full = readingSettings(page).getByRole('button', { name: 'Full screen while reading', exact: true });
    await full.click();
    await expect(full).toHaveAttribute('aria-pressed', 'true');
    await readingSettings(page).getByRole('button', { name: 'Close', exact: true }).click();
    for (let turn = 0; turn < 2; turn++) {
      const before = await place(page);
      await page.keyboard.press('ArrowRight');
      await placeChanged(page, before);
      await barsDown(page);
      const found = await checkPageMargins(page, `full screen, page ${turn + 1}`);
      expect(found, 'a paged page with the bars down to measure').not.toBeNull();
    }
  });
}

// The reading settings' sheet is as tall as its tallest tab, whichever
// tab is shown (#301): switching tabs moves neither the sheet nor its
// tabs, by tap or by key. The panels not shown still take their room,
// but nothing in them can be focused or is read out (WAI-ARIA's tabs
// pattern: only the shown panel is reachable), and nothing is cut off
// on any tab
// quire#356: the place survives a layout made anew. Going into and out
// of full screen changes the reading area (the system bars' insets), so
// the pages are laid out again and their breaks fall elsewhere; the
// place is kept by a content node (`_anchor_kept`, quire#305), as a
// CFI or a Readium locator names a node and not a page, so the text the
// reader was at stays on the page shown, whichever way the area changes
// and however many times, and the indicator follows the new layout
test('the place stays when the reading area changes, into full screen and out of it', async ({ page }, testInfo) => {
  test.skip(!onAndroid(testInfo), 'the system bars are drawn over the page in the Android app, so hiding them changes the reading area with no resize; a browser resizes');
  await start(page);
  await readBook(page, { title: 'Moving', author: 'X', rawChapters: chapters(1, 400) });
  const devtools = await page.context().newCDPSession(page);
  const bars = { top: 45, left: 0, right: 0, bottom: 24 };
  const hidden = { top: 0, left: 0, right: 0, bottom: 0 };
  await devtools.send('Emulation.setSafeAreaInsetsOverride', { insets: bars });
  // settle the fonts and the count before the place is chosen
  await expect.poll(async () => (await place(page)).t).toBeGreaterThan(10);
  await fontsReady(page);
  await timersDrained(page);
  for (let i = 0; i < 14; i++) await page.keyboard.press('ArrowRight');
  const first = (await startsOnPage(page))[0];
  expect(first, 'a paragraph at the page\'s head').toMatch(/^Para 1\./);
  const anchor = first;
  for (const insets of [hidden, bars, hidden, bars]) {
    await devtools.send('Emulation.setSafeAreaInsetsOverride', { insets });
    // as pwa's activity reports the bars at the window insets dispatch
    // that follows (bridge's batsNative.systemBars), no resize with it
    const shown = insets.top > 0;
    await page.evaluate(shown => globalThis.batsNative.systemBars(shown, shown), shown);
    // the layout made anew (the debounced relayout, then the recount of the pages) has ended
    await timersDrained(page);
    await framesPassed(page);
    expect(await onPage(page, anchor), `"${anchor}" is on the page after the area changed`).toBe(true);
  }
});

// ---- split screen and foldables (#412) ----
// The sizes are CSS pixels of real devices. A split-screen half is the
// android project's width at half its height. Pixel Fold (Google's specs:
// 1080x2092 outer, 2208x1840 inner, both 420 dpi, 2.625): folded 411x797,
// unfolded 841x701. Android's window size classes (compact under 600 dp,
// medium to 840, expanded from 840) are what an app is told to lay out by,
// and the unfolded Fold is the first expanded one.
const SPLIT_HALF = { width: 412, height: 450 };
const FOLDED = { width: 411, height: 797 };
const UNFOLDED = { width: 841, height: 701 };

/** A long one-chapter book opened, the fonts and page count settled, 14
    pages in; the paragraph at the page's head */
async function openedDeep(page, title) {
  await start(page);
  await readBook(page, { title, author: 'X', rawChapters: chapters(1, 400) });
  await expect.poll(async () => (await place(page)).t).toBeGreaterThan(10);
  await fontsReady(page);
  await timersDrained(page);
  for (let k = 0; k < 14; k++) await page.keyboard.press('ArrowRight');
  const anchor = (await startsOnPage(page))[0];
  expect(anchor, 'a paragraph at the page\'s head').toMatch(/^Para 1\./);
  return anchor;
}

/** The paragraph is on the page, and still is a moment later */
async function staysOn(page, anchor, what) {
  await expect.poll(() => onPage(page, anchor), { message: `"${anchor}" is on the page after ${what}` }).toBe(true);
  // settled: the app's timers (the recount of the pages) have all fired
  await timersDrained(page);
  await framesPassed(page);
  expect(await onPage(page, anchor), `"${anchor}" is still on the page after ${what}, settled`).toBe(true);
}

/** Chooses Auto, One or Two in Pages on screen */
async function columnsChoice(page, name) {
  await openReadingSettings(page, 'Page');
  await readingSettings(page).getByRole('group', { name: 'Pages on screen' }).getByRole('button', { name, exact: true }).click();
  await page.keyboard.press('Escape');
  await expect(readingSettings(page)).toBeHidden();
}

test('a split-screen half lays out the library and the reader without overflow', async ({ page }) => {
  await page.setViewportSize(SPLIT_HALF);
  await start(page);
  await importFiles(page, [epubFile({ title: 'Half A Screen', author: 'Someone', rawChapters: chapters(2, 30) })], 1);
  await fits(page, 'the library in a split-screen half');
  await bookMenu(page, 'Half A Screen');
  await fits(page, 'the book menu in a split-screen half');
  await page.keyboard.press('Escape');
  await openBook(page, 'Half A Screen');
  await expect(bookPage(page)).toBeVisible();
  await showChrome(page);
  await fits(page, 'the reader with its bars in a split-screen half');
  await openSettings(page);
  for (const tab of ['Look', 'Page', 'Turning']) {
    await openReadingSettings(page, tab);
    await fits(page, `Reading settings, ${tab}, in a split-screen half`);
  }
});

test('the place stays when the window goes from full to a split-screen half and back', async ({ page }) => {
  const anchor = await openedDeep(page, 'Half And Back');
  const full = page.viewportSize();
  for (const [choice, label] of [['Auto', 'one page'], ['Two', 'two columns']]) {
    if (choice !== 'Auto') await columnsChoice(page, choice);
    await page.setViewportSize(SPLIT_HALF);
    await staysOn(page, anchor, `the window went to a half (${label})`);
    await page.setViewportSize(full);
    await staysOn(page, anchor, `the window came back (${label})`);
  }
});

test('End pressed right after the window grew shows the last page (quire#1314)', async ({ page }) => {
  // the window grows, and End is pressed before the debounced relayout (200 ms, _relayout_settled) has run: End lays the chapter out
  // as the window is now (_relayout_flush) and shows its last page, which the relayout then keeps (not the node of the place before)
  const full = page.viewportSize();
  await openedDeep(page, 'End After Growing');
  const grown = { width: full.width + 300, height: full.height + 300 };
  await page.setViewportSize(grown);
  await page.keyboard.press('End');
  await expect.poll(async () => { const here = await place(page); return here.p === here.t; },
    { message: 'the last page of the grown window is shown' }).toBe(true);
  await timersDrained(page);
  const here = await place(page);
  expect(here.p, 'still the last page once the layout has settled').toBe(here.t);
});

test('a foldable folded and unfolded keeps the place, and shows a spread or one page by the Columns setting', async ({ page }) => {
  await page.setViewportSize(FOLDED);
  const anchor = await openedDeep(page, 'Folding Book');
  const spread = async () => /pages \d+–\d+ of/.test(await indicator(page).textContent());
  // Auto: one page at either size (a spread wants a landscape window of 60em, 960 px)
  await page.setViewportSize(UNFOLDED);
  await staysOn(page, anchor, 'the foldable was unfolded');
  expect(await spread(), 'Auto shows one page unfolded, 841 px wide').toBe(false);
  await page.setViewportSize(FOLDED);
  await staysOn(page, anchor, 'the foldable was folded again');
  // Two: a spread unfolded
  await columnsChoice(page, 'Two');
  await page.setViewportSize(UNFOLDED);
  await staysOn(page, anchor, 'the foldable was unfolded with Two chosen');
  await expect.poll(spread, { message: 'Two shows a spread unfolded' }).toBe(true);
  // One: one page at the unfolded size, and the place unmoved
  await columnsChoice(page, 'One');
  await expect.poll(spread, { message: 'One shows one page unfolded' }).toBe(false);
  await staysOn(page, anchor, 'One was chosen unfolded');
  await page.setViewportSize(FOLDED);
  await staysOn(page, anchor, 'the foldable was folded with One chosen');
  await fits(page, 'the reader folded');
});

test('the reading settings sheet keeps its box and its tabs in place on every tab', async ({ page }) => {
  await start(page);
  await readBook(page, { title: 'Steady Sheet', author: 'L', rawChapters: chapters(1) });
  await openReadingSettings(page, 'Look');
  const sheet = readingSettings(page);
  const tabs = sheet.getByRole('tablist', { name: 'Reading settings' });
  const tab = name => tabs.getByRole('tab', { name, exact: true });
  // each tab, and a control only its panel holds
  const held = {
    Look: sheet.getByRole('group', { name: 'Theme', exact: true }),
    Page: sheet.getByRole('button', { name: 'Justify text', exact: true }),
    Turning: sheet.getByRole('group', { name: 'Tap to turn pages' }),
    'Read aloud': sheet.getByRole('combobox', { name: 'Reading speed' }),
  };
  const names = Object.keys(held);
  const box = async () => {
    const s = await sheet.boundingBox();
    const t = await tabs.boundingBox();
    return {
      sheet: [s.x, s.y, s.width, s.height].map(Math.round),
      tabs: [t.x, t.y, t.width, t.height].map(Math.round),
    };
  };
  const first = await box();
  // the tab chosen is shown, and the others' panels are neither
  // focusable nor in the accessibility tree
  const only = async (chosen, how) => {
    await expect(tab(chosen)).toHaveAttribute('aria-selected', 'true');
    await expect(held[chosen]).toBeVisible();
    expect(await box(), `the sheet and its tabs on ${chosen}, by ${how}`).toEqual(first);
    const tree = await sheet.ariaSnapshot();
    for (const name of names) {
      const panel = `tabpanel "${name}"`;
      if (name === chosen) expect(tree, `${chosen}'s panel read out`).toContain(panel);
      else {
        expect(tree, `${name}'s panel read out on ${chosen}`).not.toContain(panel);
        await expect(held[name], `${name}'s control on ${chosen}`).toBeHidden();
      }
    }
    const focused = await sheet.evaluate(sheet => {
      const controls = 'button, select, input, textarea, a[href], [tabindex]';
      const was = document.activeElement;
      const reached = [];
      let tried = 0;
      for (const panel of sheet.querySelectorAll('[role=tabpanel]')) {
        const by = document.getElementById(panel.getAttribute('aria-labelledby'));
        if (by.getAttribute('aria-selected') === 'true') continue;
        for (const e of panel.querySelectorAll(controls)) {
          tried++;
          e.focus();
          if (document.activeElement === e) reached.push(e.getAttribute('aria-label') || e.textContent.trim() || e.id);
        }
      }
      was.focus();
      return { tried, reached };
    });
    expect(focused.tried, `the other panels' controls on ${chosen}`).toBeGreaterThan(0);
    expect(focused.reached, `focusable in the other panels on ${chosen}`).toEqual([]);
    await fits(page, `Reading settings, ${chosen}, by ${how}`);
  };
  await only('Look', 'tap');
  for (const name of names) {
    await tab(name).click();
    await only(name, 'tap');
  }
  // round by the arrows, both ways, and to the ends by Home and End
  await tab('Look').click();
  await expect(tab('Look')).toBeFocused();
  for (const [key, name] of [['ArrowRight', 'Page'], ['ArrowRight', 'Turning'], ['ArrowRight', 'Read aloud'],
    ['ArrowRight', 'Look'], ['ArrowLeft', 'Read aloud'], ['ArrowLeft', 'Turning'], ['Home', 'Look'], ['End', 'Read aloud']]) {
    await page.keyboard.press(key);
    await expect(tab(name)).toBeFocused();
    await only(name, key);
  }
});

// quire#592: a switch is its label alone, and its description is read out
// and not seen, so the Page tab takes the room of its rows and not of
// their lines. The height is measured as it is and with every
// description drawn (the class the rows had), on a 320 x 568 phone, a
// 412 x 915 Pixel and a 768 x 1024 tablet, each panel of the sheet
test('a switch in the reading settings is its label alone, its description kept for assistive technology, and the tabs are shorter for it', async ({ page }) => {
  await start(page);
  await readBook(page, { title: 'Label Alone', author: 'L', rawChapters: chapters(1) });
  await openReadingSettings(page, 'Page');
  const panels = ['look', 'page', 'turning', 'aloud'];
  const heights = () => page.evaluate(panels => panels.map(name => Math.round(document.getElementById(`typography-${name}`).getBoundingClientRect().height)), panels);
  const described = () => page.evaluate(() => [...document.querySelectorAll('button.switch')].map(b => document.getElementById(b.getAttribute('aria-describedby')).textContent.trim()));
  const drawn = on => page.evaluate(on => {
    for (const b of document.querySelectorAll('button.switch')) document.getElementById(b.getAttribute('aria-describedby')).classList.toggle('readout', !on);
  }, on);
  const lines = await described();
  expect(lines.length, 'the switches of the sheet').toBeGreaterThanOrEqual(8);
  expect(lines.filter(text => !text), 'switches with no description').toEqual([]);
  await fits(page, 'Reading settings, Page, the label alone');
  const sizes = [[320, 568], [412, 915], [768, 1024]];
  for (const [width, height] of sizes) {
    await page.setViewportSize({ width, height });
    const label = await heights();
    await drawn(true);
    const before = await heights();
    await drawn(false);
    const rows = await page.evaluate(() => [...document.querySelectorAll('#typography-page button.switch')].filter(b => b.getClientRects().length > 0).length);
    console.log(`SHEET HEIGHTS ${width} x ${height} (look, page, turning, aloud) with a line under every switch ${JSON.stringify(before)}, label alone ${JSON.stringify(label)}`);
    // the Page tab is shorter by at least a 13 px line for each of its switches that was shown
    expect(before[1] - label[1], `the Page tab's room at ${width} x ${height}`).toBeGreaterThanOrEqual(rows * 13);
    for (const [i, name] of panels.entries()) expect(label[i], `${name} panel at ${width} x ${height}`).toBeLessThanOrEqual(before[i]);
  }
  // the description of each is still the button's
  const named = await page.evaluate(() => [...document.querySelectorAll('button.switch')].map(b => `${b.textContent.trim()} / ${document.getElementById(b.getAttribute('aria-describedby')).textContent.trim()}`));
  expect(named).toContain('Lock rotation / Keeps the page in its current orientation when the device turns');
  expect(named).toContain('Justify text / Lines end evenly at both edges');
});

// quire#592: the two checks fail when the class they cover occurs
test('a switch with its description drawn, or with none, is found by the checks', async ({ page }) => {
  await start(page);
  await readBook(page, { title: 'Found Out', author: 'L', rawChapters: chapters(1) });
  await openReadingSettings(page, 'Page');
  expect(await switchNotesShown(page)).toEqual([]);
  expect(await switchNotesMissing(page)).toEqual([]);
  // a description drawn under a row
  await page.evaluate(() => document.getElementById('justify-about').classList.remove('readout'));
  const shown = await switchNotesShown(page);
  expect(shown.length).toBe(1);
  expect(shown[0]).toContain('justify-switch: "Lines end evenly at both edges" is drawn');
  await expect(fits(page, 'Reading settings, Page, a description drawn')).rejects.toThrow(/with a description line drawn under them/);
  // named with its reason, it is allowed
  expect(await switchNotesShown(page, { 'justify-switch': 'a consequence the label cannot carry' })).toEqual([]);
  await page.evaluate(() => document.getElementById('justify-about').classList.add('readout'));
  expect(await switchNotesShown(page)).toEqual([]);
  // a description emptied, and one that is not in the page
  await page.evaluate(() => { document.getElementById('hyphenation-about').textContent = ''; });
  expect(await switchNotesMissing(page)).toEqual(['hyphenation-switch: its description "hyphenation-about" has no text']);
  await page.evaluate(() => document.getElementById('hyphenation-about').remove());
  expect(await switchNotesMissing(page)).toEqual(['hyphenation-switch: aria-describedby "hyphenation-about" is not in the page']);
  // and fits says so on the screen
  await expect(fits(page, 'Reading settings, Page, a description gone')).rejects.toThrow(/description is missing/);
});

// #374: the error banner never covers the library's header
test('the error banner does not cover the library\'s header or its controls', async ({ page }) => {
  await start(page);
  await importFiles(page, [
    epubFile({ title: 'A Rather Long Title For A Book That Goes On', author: 'Someone With A Long Name' }),
    epubFile({ title: 'Short', author: 'S' }),
  ], 2);
  // a file that is no book raises the banner
  await importInput(page).setInputFiles([{ name: 'bad.epub', mimeType: 'application/epub+zip', buffer: Buffer.from('this is not a zip') }]);
  await expect(page.getByRole('alert')).toBeVisible();
  const header = await page.locator('#library-bar').boundingBox();
  const banner = await page.getByRole('alert').boundingBox();
  // it pushes the library down: above the header, over none of it
  expect(banner.y + banner.height, 'the banner is above the header').toBeLessThanOrEqual(header.y + 1);
  await fits(page, 'the library with the error banner up');
});

// #374: an unreadable library's screen is never under the error banner,
// on any window: its text, and Try again where it has one (CI found a
// foot banner over Try again on mobile-portrait), for each way the store
// the project has fails (libraryFailures: IndexedDB's names in a browser,
// the Filesystem plugin's rejections in the app, quire#1458)
test('the library that cannot be read is not under the banner, however its store failed', async ({ page }, testInfo) => {
  await stubReads(page);
  await start(page);
  await importFiles(page, [epubFile({ title: 'Kept Safe', author: 'Layout Tests' })], 1);
  for (const failure of libraryFailures(testInfo)) {
    await failLibrary(page, failure.fail);
    await reload(page);
    await expect(page.locator('#library-empty')).toContainText(failure.text);
    if (failure.tryAgain) await expect(page.getByRole('button', { name: 'Try again' })).toBeVisible();
    else await expect(page.getByRole('button', { name: 'Try again' })).toBeHidden();
    if (failure.banner) await expect(page.getByRole('alert')).toBeVisible();
    else await expect(page.getByRole('alert')).toBeHidden();
    await fits(page, `the library that cannot be read (${failure.fail})`);
    if (failure.tryAgain) await page.getByRole('button', { name: 'Try again' }).click({ trial: true });
    await healReads(page);
    await reload(page);
    await expect(cards(page)).toHaveCount(1);
  }
});

// #507: the notice of records that cannot be used has Copy details and
// Report, which wrap under its message on a phone and make it tall; the
// menus opened from the library are over it, not under it, and it is over
// none of the library's controls
test('the library menu is reachable under the banner of records that cannot be used', async ({ page }) => {
  await start(page);
  await syncEnded(page);
  await forgetRecords(page);
  const unreadable = { idHigh: 0x1234567, idLow: 0x0abcdef, title: 'Alpha Tales', author: 'Ann Writer' };
  await put(page, 'lib', [...legacyLibrary(6, [], [unreadable, { idHigh: 0x2345678, idLow: 0x1bcdef0, title: 'Beta Notes', author: 'Bo Author' }])]);
  await reloadSettled(page);
  await expect(cards(page)).toHaveCount(2);
  // cut inside its header: no chunk to keep, so the record cannot be used (a cut after it is used, #614)
  const record = (await store(page))[bookKey(unreadable)].slice(0, 6);
  await put(page, bookKey(unreadable), record);
  await reloadSettled(page);
  await expect(page.getByRole('alert')).toContainText('Some books in your library could not be read');
  await expect(page.getByRole('alert').getByRole('button', { name: 'Copy details' })).toBeVisible();
  expect(await coveredByBanner(page)).toEqual([]);
  await libraryMenu(page);
  for (const name of ['Settings', 'About Quire', 'Close']) await menuItem(page, name).click({ trial: true });
  await page.keyboard.press('Escape');
  await fits(page, 'the library with the banner of records that cannot be used');
  // a screen opened over the library does not hide the banner's buttons
  // (an error of a sync is said there): Settings, then Sync
  const banner = page.getByRole('alert');
  const reachable = async () => {
    for (const control of [banner.getByRole('button', { name: 'Copy details' }), banner.getByRole('link', { name: 'Report' }), banner.getByRole('button', { name: 'Dismiss' })]) {
      await control.click({ trial: true });
    }
  };
  await librarySettings(page);
  await reachable();
  // (on a phone the tall banner is over the Sync row: the reader dismisses
  // the banner first, so the screen is opened here by its own handler)
  await page.evaluate(() => document.getElementById('settings-sync').click());
  await expect(dialog(page, 'Sync')).toBeVisible();
  await reachable();
});

// reader acts: on a first open the hint is not covered by a bar, in every project
test('on a first open no bar covers the hint, and the bars would', async ({ page }) => {
  await start(page);
  await readBook(page, { title: 'Uncovered', author: 'Layout Tests', rawChapters: chapters(2, 20) }, { asOpened: true });
  const hint = page.getByRole('status').filter({ hasText: 'Tap the sides to turn pages. Tap the middle for the menu.' });
  await expect(hint).toBeVisible();
  await expect(page.getByRole('toolbar', { name: 'Page controls' })).toBeHidden();
  const overlap = async () => page.evaluate(() => {
    const hintBox = [...document.querySelectorAll('#turn-hint')][0].getBoundingClientRect();
    const covers = [...document.querySelectorAll('.top, .bot')].filter(bar => bar.checkVisibility({ visibilityProperty: true })).map(bar => {
      const box = bar.getBoundingClientRect();
      return box.left < hintBox.right && box.right > hintBox.left && box.top < hintBox.bottom && box.bottom > hintBox.top;
    });
    return { width: innerWidth, bars: covers.length, covered: covers.some(Boolean) };
  });
  const down = await overlap();
  expect(down.covered, `a bar over the hint at ${down.width} px with the bars down`).toBe(false);
  await showChrome(page);
  const up = await overlap();
  expect(up.bars).toBeGreaterThan(0);
  expect(up.covered, `the bars over the hint at ${up.width} px`).toBe(true);
});
