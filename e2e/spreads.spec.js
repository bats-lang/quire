// Spreads (EPUB 3.3 §8.2.2, EPUB RS 3.3 §8.1): a fixed-layout book is
// shown two pages at a time as its rendition:spread and the Columns
// setting say, its pages paired as Apple Books pairs them: the first
// page alone on the right (on the left read right to left), each later
// one on the side after the one before it unless its itemref asks for
// one, a centred page alone; the two meet in the middle with no gap.

import { test, expect } from './fixtures.js';
import {
  start, bookPage, dialog, openSettings, fixedLayoutBook, fixedPlace, readFixed, fixedBoxes,
  readingSettings, openReadingSettings, showChrome, control, rawMouse, jumpBack, alertsKept,
} from './helpers.js';
import { mediaBooks } from './media-books.js';
import { solidPng } from './create-epub.js';
import { holdTexts, markedSheet, timersDrained } from './quiet.js';
import { goToResult, searchFor } from './pathological-steps.js';

const LANDSCAPE = { width: 1024, height: 768 };
const PORTRAIT = { width: 375, height: 667 };

/** The names of the images shown, left to right ('' for a blank side) */
async function sidesShown(page) {
  const { sides } = await fixedBoxes(page);
  return sides.map(side => side.image ? side.image.name : '');
}

/** Waits until the images shown, left to right, are names, all loaded */
async function expectSides(page, names) {
  await expect.poll(async () => {
    const { sides } = await fixedBoxes(page);
    const loaded = sides.every(side => !side.image || side.image.loaded);
    return loaded ? sides.map(side => side.image ? side.image.name : '') : 'loading';
  }).toEqual(names);
}

/** The spread fits the view whole and is centred, its two sides the
    same size, meeting with no gap */
async function expectSpread(page) {
  const { view, sides } = await fixedBoxes(page);
  expect(sides).toHaveLength(2);
  const [left, right] = sides;
  expect(Math.abs(left.x + left.w - right.x)).toBeLessThan(1.5);
  expect(Math.abs(left.w - right.w)).toBeLessThan(1);
  expect(Math.abs(left.h - right.h)).toBeLessThan(1);
  expect(left.w + right.w).toBeLessThanOrEqual(view.w + 1);
  expect(left.h).toBeLessThanOrEqual(view.h + 1);
  // as large as the view allows, centred: the middle is the view's
  expect(Math.min(view.w - 2 * left.w, view.h - left.h)).toBeLessThan(2);
  expect(Math.abs(right.x - (view.x + view.w / 2))).toBeLessThan(1.5);
}

test('in landscape, the first page is alone on the right, then the pages go in pairs with no gap between them', async ({ page }) => {
  await page.setViewportSize(LANDSCAPE);
  const errors = await start(page);
  await readFixed(page, fixedLayoutBook('Paired Pages', 5, { spread: 'auto' }));
  await expectSides(page, ['', 'Page 1']);
  expect(await fixedPlace(page)).toEqual({ p: 1, t: 5 });
  await expectSpread(page);
  await page.keyboard.press('ArrowRight');
  await expectSides(page, ['Page 2', 'Page 3']);
  expect(await fixedPlace(page)).toEqual({ p: 2, last: 3, t: 5 });
  await expectSpread(page);
  await page.keyboard.press('ArrowRight');
  await expectSides(page, ['Page 4', 'Page 5']);
  // and back, a spread at a time, to the first page alone
  await page.keyboard.press('ArrowLeft');
  await expectSides(page, ['Page 2', 'Page 3']);
  await page.keyboard.press('ArrowLeft');
  await expectSides(page, ['', 'Page 1']);
  // the facing page is shown, not selected: what is marked is the page's
  expect(await bookPage(page).evaluate(doc => [...doc.children].map(side => getComputedStyle(side).userSelect)))
    .toContain('none');
  expect(errors).toEqual([]);
});

test('read right to left, the first page is alone on the left, and the pairs go right to left', async ({ page }) => {
  await page.setViewportSize(LANDSCAPE);
  await start(page);
  await readFixed(page, fixedLayoutBook('Manga', 3, { rtl: true }));
  await expectSides(page, ['Page 1', '']);
  await page.keyboard.press('ArrowLeft');
  await expectSides(page, ['Page 3', 'Page 2']);
  await expectSpread(page);
});

test('an itemref\'s page-spread outranks the pairing, a side left blank; a centred page is alone', async ({ page }) => {
  await page.setViewportSize(LANDSCAPE);
  await start(page);
  // page 2 asks for the right, so it does not pair with page 1 (on the
  // right too) nor with page 3; page 3 is centred; page 4 then starts a
  // spread on the left, with page 5 on its right
  await readFixed(page, fixedLayoutBook('Sides Asked', 5, {
    itemrefs: [undefined, 'rendition:page-spread-right', 'rendition:page-spread-center', undefined, 'page-spread-right'],
  }));
  await expectSides(page, ['', 'Page 1']);
  await page.keyboard.press('ArrowRight');
  await expectSides(page, ['', 'Page 2']);
  await page.keyboard.press('ArrowRight');
  await expectSides(page, ['Page 3']);
  await page.keyboard.press('ArrowRight');
  await expectSides(page, ['Page 4', 'Page 5']);
});

test('a book whose spread is none is never shown in pairs', async ({ page }) => {
  await page.setViewportSize(LANDSCAPE);
  await start(page);
  await readFixed(page, fixedLayoutBook('No Spreads', 3, { spread: 'none' }));
  await expectSides(page, ['Page 1']);
  await page.keyboard.press('ArrowRight');
  await expectSides(page, ['Page 2']);
});

test('in portrait, a landscape book\'s pages are shown one at a time', async ({ page }) => {
  await page.setViewportSize(PORTRAIT);
  await start(page);
  await readFixed(page, fixedLayoutBook('Portrait Pages', 3, { spread: 'landscape' }));
  await expectSides(page, ['Page 1']);
  await page.keyboard.press('ArrowRight');
  await expectSides(page, ['Page 2']);
});

test('the Columns setting overrides: One shows single pages, Two pairs them in portrait too', async ({ page }) => {
  await page.setViewportSize(LANDSCAPE);
  await start(page);
  await readFixed(page, fixedLayoutBook('Columns Chosen', 3));
  await expectSides(page, ['', 'Page 1']);
  const columns = name => readingSettings(page).getByRole('group', { name: 'Pages on screen' })
    .getByRole('button', { name, exact: true });
  await openReadingSettings(page, 'Page');
  await columns('One').click();
  await page.keyboard.press('Escape');
  await expectSides(page, ['Page 1']);
  await page.setViewportSize(PORTRAIT);
  await openReadingSettings(page, 'Page');
  await columns('Two').click();
  await page.keyboard.press('Escape');
  await expectSides(page, ['', 'Page 1']);
  await page.keyboard.press('ArrowRight');
  await expectSides(page, ['Page 2', 'Page 3']);
  await expectSpread(page);
});

test('turned from landscape to portrait, a spread becomes its page alone, and back', async ({ page }) => {
  await page.setViewportSize(LANDSCAPE);
  await start(page);
  await readFixed(page, fixedLayoutBook('Turned Device', 3));
  await page.keyboard.press('ArrowRight');
  await expectSides(page, ['Page 2', 'Page 3']);
  await page.setViewportSize(PORTRAIT);
  await expectSides(page, ['Page 2']);
  await page.setViewportSize(LANDSCAPE);
  await expectSides(page, ['Page 2', 'Page 3']);
});

/** Keeps the image shown that is name, to say later whether the page still holds it: a page loaded again is new elements */
const keepImage = (page, name) => bookPage(page).evaluate((doc, name) => {
  window.imageKept = [...doc.querySelectorAll('img')].find(image => image.alt === name);
}, name);
const imageKept = page => page.evaluate(() => window.imageKept.isConnected);

/** The choice of Pages on screen button, in the reading settings already open at Page */
const chooseColumns = (page, button) =>
  readingSettings(page).getByRole('group', { name: 'Pages on screen' }).getByRole('button', { name: button, exact: true }).click();

// quire#1534, keyword: spread-in-place: Pages on screen changes no input of the page's own render, so the page put in a spread, or taken
// out of one, is the page as it was; the page beside it is another chapter, loaded when it comes in. The page is the spread's left or its right
for (const [side, name, turns] of [['left', 'Page 2', 1], ['right', 'Page 3', 2]]) {
  test(`a page put in a spread and taken out of it by the choice of columns is not loaded again (the ${side} page)`, async ({ page }) => {
    await page.setViewportSize(PORTRAIT);
    const errors = await start(page);
    await readFixed(page, fixedLayoutBook('Chosen Columns', 5));
    for (let turn = 0; turn < turns; turn++) await page.keyboard.press('ArrowRight');
    await expectSides(page, [name]);
    await keepImage(page, name);
    await openReadingSettings(page, 'Page');
    // twice, so the page beside it comes in again where it was taken out
    for (let time = 0; time < 2; time++) {
      await chooseColumns(page, 'Two');
      await expectSides(page, ['Page 2', 'Page 3']);
      await expectSpread(page);
      expect(await fixedPlace(page)).toEqual({ p: 2, last: 3, t: 5 });
      expect.soft(await imageKept(page), 'the page put in a spread is the page that was shown').toBe(true);
      await chooseColumns(page, 'One');
      await expectSides(page, [name]);
      expect(await fixedPlace(page)).toEqual({ p: +name.slice(5), t: 5 });
      expect.soft(await imageKept(page), 'the page taken out of the spread is the page that was shown').toBe(true);
    }
    expect(errors).toEqual([]);
  });
}

// What the reader keeps of the page beside is given up with it: its elements come in again under the same numbers
// (quire#1534, keyword: spread-in-place)

/** A fixed book of five pages whose pages 2 and 3 have extra after their image (a function of the page's number), and files beside them */
function besideBook(title, extra, files = []) {
  const opts = fixedLayoutBook(title, 5);
  for (const number of [2, 3]) opts.rawChapters[number - 1].body += extra(number);
  return { ...opts, extraFiles: files };
}

const mediaFiles = mediaBooks.play.opts.extraFiles;
const playerTags = () => '<audio controls="controls" src="audio/clip.mp3"></audio>' +
  '<video controls="controls" poster="video/poster.png" src="video/clip.webm"></video>';

/** The URLs of the audio, the video and the video's poster on the page whose image is name ('' for one it has not) */
const mediaUrls = (page, name) => bookPage(page).evaluate((doc, name) => {
  const box = [...doc.children].find(side => [...side.querySelectorAll('img')].some(image => image.alt === name));
  const said = (tag, attribute) => (box && box.querySelector(tag) && box.querySelector(tag).getAttribute(attribute)) || '';
  return [said('audio', 'src'), said('video', 'src'), said('video', 'poster')];
}, name);

/** Which of the URLs can still be read (a revoked blob: URL cannot) */
const readable = (page, urls) => page.evaluate(urls => Promise.all(urls.map(url => fetch(url).then(() => true, () => false))), urls);

const BLOBS = [/^blob:/, /^blob:/, /^blob:/].map(form => expect.stringMatching(form));

for (const [side, name, beside, turns] of [['left', 'Page 2', 'Page 3', 1], ['right', 'Page 3', 'Page 2', 2]]) {
  test(`the audio and video of the page beside have their files each time it comes in, and the page keeps its own (the ${side} page)`, async ({ page }) => {
    await page.setViewportSize(PORTRAIT);
    const errors = await start(page);
    await readFixed(page, besideBook('Media Beside', playerTags, mediaFiles));
    for (let turn = 0; turn < turns; turn++) await page.keyboard.press('ArrowRight');
    await expectSides(page, [name]);
    await expect.poll(() => mediaUrls(page, name)).toEqual(BLOBS);
    const own = await mediaUrls(page, name);
    await openReadingSettings(page, 'Page');
    for (let time = 0; time < 2; time++) {
      await chooseColumns(page, 'Two');
      await expectSides(page, ['Page 2', 'Page 3']);
      await expect.poll(() => mediaUrls(page, beside), `the files of the page beside, time ${time + 1}`).toEqual(BLOBS);
      const urls = await mediaUrls(page, beside);
      expect(await readable(page, urls)).toEqual([true, true, true]);
      await chooseColumns(page, 'One');
      await expectSides(page, [name]);
      expect.soft(await readable(page, urls), 'the files of the page taken out are given up').toEqual([false, false, false]);
      expect(await mediaUrls(page, name)).toEqual(own);
      expect(await readable(page, own), 'the files of the page that stays are kept').toEqual([true, true, true]);
    }
    // Chromium logs each read of a revoked URL: this test's own six, and nothing else
    await expect.poll(() => errors).toEqual(Array(6).fill('console: Failed to load resource: net::ERR_FILE_NOT_FOUND'));
  });

  test(`the footer names the print page of the page shown, not of the one taken out of the spread (the ${side} page)`, async ({ page }) => {
    await page.setViewportSize(PORTRAIT);
    const errors = await start(page);
    await readFixed(page, besideBook('Breaks Beside', number => `<span epub:type="pagebreak" title="${number + 10}"></span>`));
    for (let turn = 0; turn < turns; turn++) await page.keyboard.press('ArrowRight');
    await expectSides(page, [name]);
    const footer = page.getByText(/^ · page \d+ in print$/);
    const own = ` · page ${+name.slice(5) + 10} in print`;
    await expect(footer).toHaveText(own);
    await openReadingSettings(page, 'Page');
    await chooseColumns(page, 'Two');
    await expectSides(page, ['Page 2', 'Page 3']);
    await chooseColumns(page, 'One');
    await expectSides(page, [name]);
    await expect(footer).toHaveText(own);
    expect(errors).toEqual([]);
  });
}

// What is one for the page (its language, its print page) is the page's while another is beside it, and after
// (quire#1534, keyword: spread-in-place)

/** Speech that keeps what it is asked to say, in window.spoken, with an English and a French voice */
async function fakeSpeech(page) {
  await page.addInitScript(() => {
    window.spoken = [];
    window.SpeechSynthesisUtterance = class { constructor(text) { this.text = text; } };
    const voices = [
      { name: 'Reader', lang: 'en-US', voiceURI: 'reader-en', default: false },
      { name: 'Lecteur', lang: 'fr-FR', voiceURI: 'lecteur-fr', default: false },
    ];
    let current = null;
    Object.defineProperty(window, 'speechSynthesis', { value: {
      getVoices: () => voices,
      speak(said) { window.spoken.push({ text: said.text, lang: said.lang }); current = said; },
      cancel() { const said = current; current = null; if (said && said.onerror) said.onerror({ error: 'interrupted' }); },
      addEventListener() {},
    } });
  });
}

/** What is said first when the page is read aloud; the reading is stopped again */
async function firstSaid(page) {
  await page.evaluate(() => { window.spoken = []; });
  await showChrome(page);
  await control(page, 'Read aloud').click();
  await expect.poll(() => page.evaluate(() => window.spoken.length)).toBeGreaterThan(0);
  const said = await page.evaluate(() => window.spoken[0]);
  await control(page, 'Read aloud').click();
  await expect(control(page, 'Read aloud')).toHaveAttribute('aria-pressed', 'false');
  return said;
}

for (const [side, name, turns] of [['left', 'Page 2', 1], ['right', 'Page 3', 2]]) {
  test(`a page is read aloud in its own language with a page in another beside it, and once that is taken out (the ${side} page)`, async ({ page }) => {
    await page.setViewportSize(PORTRAIT);
    await fakeSpeech(page);
    const errors = await start(page);
    const own = +name.slice(5);
    const book = besideBook('Languages Beside', number => number === own ? '<p>Hello there reader.</p>' : '<p>Bonjour le monde.</p>');
    book.rawChapters[5 - own - 1].lang = 'fr';
    await readFixed(page, book);
    for (let turn = 0; turn < turns; turn++) await page.keyboard.press('ArrowRight');
    await expectSides(page, [name]);
    const inEnglish = { text: 'Hello there reader.', lang: 'en' };
    expect(await firstSaid(page)).toEqual(inEnglish);
    await openReadingSettings(page, 'Page');
    await chooseColumns(page, 'Two');
    await expectSides(page, ['Page 2', 'Page 3']);
    // the page beside is hyphenated in its own language
    await expect(bookPage(page).locator('[lang="fr"]').getByText('Bonjour le monde.')).toBeVisible();
    await page.keyboard.press('Escape');
    expect.soft(await firstSaid(page), 'said with the page beside').toEqual(inEnglish);
    await openReadingSettings(page, 'Page');
    await chooseColumns(page, 'One');
    await expectSides(page, [name]);
    await page.keyboard.press('Escape');
    expect.soft(await firstSaid(page), 'said once the page beside is taken out').toEqual(inEnglish);
    expect(errors).toEqual([]);
  });
}

test('the footer names the print page of the page shown in a spread that was turned to, not of the page beside it', async ({ page }) => {
  await page.setViewportSize(PORTRAIT);
  const errors = await start(page);
  await readFixed(page, besideBook('Breaks Turned To', number => `<span epub:type="pagebreak" title="${number + 10}"></span>`));
  await openReadingSettings(page, 'Page');
  await chooseColumns(page, 'Two');
  await expectSides(page, ['', 'Page 1']);
  await page.keyboard.press('Escape');
  await page.keyboard.press('ArrowRight');
  await expectSides(page, ['Page 2', 'Page 3']);
  expect(await fixedPlace(page)).toEqual({ p: 2, last: 3, t: 5 });
  await expect(page.getByText(/^ · page \d+ in print$/)).toHaveText(' · page 12 in print');
  expect(errors).toEqual([]);
});

test('turned from landscape to portrait and back, the page beside has its audio and video again', async ({ page }) => {
  await page.setViewportSize(LANDSCAPE);
  const errors = await start(page);
  const book = besideBook('Turned Media', playerTags, mediaFiles);
  await readFixed(page, { ...book, metadata: `${book.metadata}<meta property="rendition:spread">landscape</meta>\n` });
  await page.keyboard.press('ArrowRight');
  await expectSides(page, ['Page 2', 'Page 3']);
  await expect.poll(() => mediaUrls(page, 'Page 3')).toEqual(BLOBS);
  await page.setViewportSize(PORTRAIT);
  await expectSides(page, ['Page 2']);
  await page.setViewportSize(LANDSCAPE);
  await expectSides(page, ['Page 2', 'Page 3']);
  await expect.poll(() => mediaUrls(page, 'Page 3')).toEqual(BLOBS);
  expect(errors).toEqual([]);
});

test('a file of the page beside that is read after the page was taken out is not given a URL, and is read again when the page comes back', async ({ page }) => {
  await page.setViewportSize(PORTRAIT);
  // the video's bytes (a WebM's first four) wait for the release: each decompression ends in its own time, the chapters' at once
  await page.addInitScript(() => {
    const Real = window.DecompressionStream;
    window.videoGate = new Promise(resolve => { window.videoRelease = resolve; });
    window.videosHeld = 0;
    window.videosRead = 0;
    window.videoUrls = 0;
    const createUrl = URL.createObjectURL;
    URL.createObjectURL = blob => { if (blob.type === 'video/webm') window.videoUrls++; return createUrl.call(URL, blob); };
    window.DecompressionStream = function (format) {
      const real = new Real(format);
      const reader = real.readable.getReader();
      let video = false;
      const readable = new ReadableStream({ async pull(controller) {
        const { done, value } = await reader.read();
        if (value && value[0] === 0x1a && value[1] === 0x45 && value[2] === 0xdf && value[3] === 0xa3) {
          video = true;
          window.videosHeld++;
          await window.videoGate;
        }
        if (!done) controller.enqueue(value);
        else { controller.close(); if (video) window.videosRead++; }
      } });
      return { writable: real.writable, readable };
    };
  });
  const errors = await start(page);
  const opts = fixedLayoutBook('Late Beside', 5);
  opts.rawChapters[2].body += '<video controls="controls" src="video/clip.webm"></video>';
  opts.extraFiles = mediaFiles.map(file => file.name === 'video/clip.webm' ? { ...file, store: false } : file);
  await readFixed(page, opts);
  await page.keyboard.press('ArrowRight');
  await expectSides(page, ['Page 2']);
  await openReadingSettings(page, 'Page');
  await chooseColumns(page, 'Two');
  await expectSides(page, ['Page 2', 'Page 3']);
  await expect.poll(() => page.evaluate(() => window.videosHeld)).toBe(1);
  await chooseColumns(page, 'One');
  await expectSides(page, ['Page 2']);
  await page.evaluate(() => window.videoRelease());
  await expect.poll(() => page.evaluate(() => window.videosRead)).toBe(1);
  expect.soft(await page.evaluate(() => window.videoUrls), 'the URLs made for the page taken out').toBe(0);
  await chooseColumns(page, 'Two');
  await expectSides(page, ['Page 2', 'Page 3']);
  await expect.poll(async () => (await mediaUrls(page, 'Page 3'))[1]).toMatch(/^blob:/);
  expect(await readable(page, [(await mediaUrls(page, 'Page 3'))[1]])).toEqual([true]);
  expect(errors).toEqual([]);
});

test('a picture of the page beside that is read after the reader has turned on is not put on the page turned to', async ({ page }) => {
  await page.setViewportSize(PORTRAIT);
  // the text of page 4 and the picture of page 2 (a PNG 300 wide) each wait for their release: every other file is given at once
  await page.addInitScript(() => {
    const Real = window.DecompressionStream;
    window.late = { text: { held: 0, read: 0 }, picture: { held: 0, read: 0 } };
    for (const file of Object.values(window.late)) file.gate = new Promise(resolve => { file.release = resolve; });
    const lateOf = bytes => {
      if (new TextDecoder().decode(bytes).includes('Filler 1')) return window.late.text;
      const picture = bytes[0] === 0x89 && bytes[1] === 0x50 && new DataView(bytes.buffer, bytes.byteOffset).getUint32(16) === 300;
      return picture ? window.late.picture : null;
    };
    window.DecompressionStream = function (format) {
      const real = new Real(format);
      const reader = real.readable.getReader();
      let file = null;
      const readable = new ReadableStream({ async pull(controller) {
        const { done, value } = await reader.read();
        if (value && !file) {
          file = lateOf(value);
          if (file) { file.held++; await file.gate; }
        }
        if (!done) controller.enqueue(value);
        else { controller.close(); if (file) file.read++; }
      } });
      return { writable: real.writable, readable };
    };
  });
  const errors = await start(page);
  const opts = fixedLayoutBook('Turned Beside', 5, { spread: 'landscape' });
  // page 4 has a picture under each number that page 2's has beside page 3
  opts.rawChapters[3].body += Array.from({ length: 20 }, (_, k) => `<img alt="Filler ${k}" src="images/page4.png"/>`).join('');
  opts.extraImages = opts.extraImages.filter(image => image.name !== 'images/page2.png');
  opts.extraFiles = [{ name: 'images/page2.png', type: 'image/png', data: solidPng(300, 400), store: false }];
  opts.storeChapters = false;
  await readFixed(page, opts);
  const late = () => page.evaluate(() => [window.late.text.held, window.late.picture.held]);
  await page.keyboard.press('ArrowRight');
  await expect.poll(late).toEqual([0, 1]);
  await page.keyboard.press('ArrowRight');
  await expectSides(page, ['Page 3']);
  await page.keyboard.press('ArrowRight');
  await expect.poll(async () => (await late())[0], 'the turn to page 4 waits for its text').toBe(1);
  await page.setViewportSize(LANDSCAPE);
  // the page is laid out for the new shape, still page 3
  await expect.poll(async () => (await fixedBoxes(page)).sides.length).toBe(2);
  await page.evaluate(() => window.late.text.release());
  await expectSides(page, ['Page 4', 'Page 5']);
  await page.evaluate(() => window.late.picture.release());
  const asked = (await late())[1];
  await expect.poll(() => page.evaluate(() => window.late.picture.read)).toBe(asked);
  const widths = () => bookPage(page).evaluate(doc => [...new Set([...doc.querySelectorAll('img')].map(image => image.naturalWidth))]);
  await expect.poll(async () => (await widths()).includes(0)).toBe(false);
  expect(await widths(), 'every picture shown is page 4\'s or page 5\'s, 1200 wide').toEqual([1200]);
  expect(errors).toEqual([]);
});

/** Damaged data is held once the browser finds it cannot be read, and the app is told after window.damaged.release(); before start */
async function holdDamaged(page) {
  await page.addInitScript(() => {
    const Real = window.DecompressionStream;
    window.damaged = { held: 0 };
    const gate = new Promise(resolve => { window.damaged.release = resolve; });
    window.DecompressionStream = function (format) {
      const real = new Real(format);
      const reader = real.readable.getReader();
      const readable = new ReadableStream({ async pull(controller) {
        const { done, value } = await reader.read().catch(async error => {
          window.damaged.held++;
          await gate;
          throw error;
        });
        if (done) controller.close();
        else controller.enqueue(value);
      } });
      return { writable: real.writable, readable };
    };
  });
}

/** The words a page of damagedBook has for holdTexts to hold it by */
const wordsOf = number => `Words of page ${number}.`;

/** A fixed book of 7 pages, each with a link to pages 2, 5 and 6, whose page damaged (none for 0) cannot be read */
function damagedBook(damaged) {
  const opts = fixedLayoutBook('Damaged Page', 7, { spread: 'landscape' });
  opts.rawChapters.forEach((chapter, index) => {
    chapter.body += `<p id="words">${wordsOf(index + 1)}</p><p><a href="chapter2.xhtml#words">To the words of page 2</a></p>` + [2, 5, 6].map(number => `<p><a href="chapter${number}.xhtml">To page ${number}</a></p>`).join('');
  });
  opts.storeChapters = false;
  opts.damagedChapters = damaged ? [damaged] : [];
  return opts;
}

/** The links to the pages numbered, clicked one after another in one task */
const followLinks = (page, ...numbers) => bookPage(page).evaluate((doc, numbers) => {
  const links = numbers.map(number => [...doc.querySelectorAll('a')].find(link => link.textContent === `To page ${number}`));
  for (const link of links) link.click();
}, numbers);
const linkToSix = page => followLinks(page, 6);
const turnOn = page => page.keyboard.press('ArrowRight');

// quire#1545: the page put in a spread while the jump was under way had no page loaded beside it, and kept a blank side when the jump failed
for (const { how, from, failing, jump, sides } of [
  { how: 'a link', from: 2, failing: 6, jump: linkToSix, sides: ['Page 2', 'Page 3'] },
  { how: 'a turn', from: 3, failing: 4, jump: turnOn, sides: ['Page 2', 'Page 3'] },
]) {
  test(`a jump that fails, by ${how}, leaves the page put in a spread meanwhile with both its sides`, async ({ page }) => {
    await page.setViewportSize(PORTRAIT);
    await holdDamaged(page);
    const errors = await start(page);
    await readFixed(page, damagedBook(failing));
    for (let number = 2; number <= from; number++) {
      await page.keyboard.press('ArrowRight');
      await expectSides(page, [`Page ${number}`]);
    }
    await jump(page);
    await expect.poll(() => page.evaluate(() => window.damaged.held)).toBe(1);
    await page.setViewportSize(LANDSCAPE);
    await expect.poll(async () => (await fixedBoxes(page)).sides.length).toBe(2);
    await page.evaluate(() => window.damaged.release());
    await expect(page.getByRole('alert')).toContainText(`Chapter ${failing} of this book could not be read`);
    await expectSides(page, sides);
    expect(errors).toEqual([]);
  });
}

test('a jump that fails from a spread keeps both its sides as they were', async ({ page }) => {
  await page.setViewportSize(LANDSCAPE);
  await holdDamaged(page);
  const errors = await start(page);
  await readFixed(page, damagedBook(6));
  await page.keyboard.press('ArrowRight');
  await expectSides(page, ['Page 2', 'Page 3']);
  await bookPage(page).evaluate(doc => { window.imagesBefore = [...doc.querySelectorAll('img')]; });
  await linkToSix(page);
  await expect.poll(() => page.evaluate(() => window.damaged.held)).toBe(1);
  await page.evaluate(() => window.damaged.release());
  await expect(page.getByRole('alert')).toContainText('Chapter 6 of this book could not be read');
  await expectSides(page, ['Page 2', 'Page 3']);
  expect(await page.evaluate(() => window.imagesBefore.every(image => image.isConnected)), 'neither side was loaded again').toBe(true);
  expect(errors).toEqual([]);
});

// The page beside is owed to the page in a spread until it is in its box, whichever load was to bring it (quire#1534, keyword: spread-in-place)
/** Page 2 alone, and what is read from now on held by the pages' words */
async function besideOwed(page, damaged, held) {
  await page.setViewportSize(PORTRAIT);
  await holdDamaged(page);
  const errors = await start(page);
  await readFixed(page, damagedBook(damaged));
  await turnOn(page);
  await expectSides(page, ['Page 2']);
  await timersDrained(page);
  return { errors, texts: await holdTexts(page, held.map(wordsOf)) };
}

/** Landscape, page 2 on its side of the spread and every layout of the new shape made */
async function rotated(page) {
  await page.setViewportSize(LANDSCAPE);
  await expect.poll(async () => (await fixedBoxes(page)).sides.length).toBe(2);
  await timersDrained(page);
}

async function expectBothSides(page) {
  await expectSides(page, ['Page 2', 'Page 3']);
  expect(await fixedPlace(page)).toEqual({ p: 2, last: 3, t: 7 });
}

for (const damaged of [0, 6]) {
  test(`a link to the page shown, followed after the rotation made while a jump to ${damaged ? 'a damaged' : 'another'} page was read, shows both sides`, async ({ page }) => {
    const { errors, texts } = await besideOwed(page, damaged, [6]);
    await linkToSix(page);
    if (damaged) await expect.poll(() => page.evaluate(() => window.damaged.held)).toBe(1);
    else await texts.held(wordsOf(6));
    await rotated(page);
    await followLinks(page, 2);
    if (damaged) await page.evaluate(() => window.damaged.release());
    else await texts.letGo(wordsOf(6));
    await expectBothSides(page);
    await turnOn(page);
    await expectSides(page, ['Page 4', 'Page 5']);
    expect(errors).toEqual([]);
  });
}

const contentsTo = async (page, label) => {
  await showChrome(page);
  await control(page, 'Contents').click();
  await dialog(page, 'Contents').getByRole('button', { name: label, exact: true }).click();
};
// whatever is done while the page beside is still read, that ends on the page shown
for (const [name, act] of [
  ['a link to the page shown', page => followLinks(page, 2)],
  ['a link away and one straight back', page => followLinks(page, 5, 2)],
  ['a link to the page beside and one straight back', page => bookPage(page).evaluate(doc => { document.getElementById('next-page').click(); [...doc.querySelectorAll('a')].find(link => link.textContent === 'To page 2').click(); })],
  ['a link to a place in the page shown', page => bookPage(page).getByText('To the words of page 2').first().evaluate(link => link.click())],
  ['the scrubber let go at the page shown', async page => {
    await showChrome(page);
    const box = await page.getByRole('slider', { name: 'Place in book' }).boundingBox();
    // the middle of the second of seven pages
    await rawMouse(page, 'move', box.x + box.width * 1.5 / 7, box.y + box.height / 2);
    await rawMouse(page, 'down');
    await rawMouse(page, 'up');
  }],
  ['a link to another spread and the way back from it', async page => {
    await followLinks(page, 5);
    await expectSides(page, ['Page 4', 'Page 5']);
    await jumpBack(page).click();
  }],
  ['the entry of the page shown in the contents', page => contentsTo(page, 'Chapter 2')],
  ['a search result on the page shown', async page => { await searchFor(page, wordsOf(2)); await goToResult(page, expect); }],
  ['Home', page => page.keyboard.press('Home')],
  ['End', page => page.keyboard.press('End')],
  ['a wider window', page => page.setViewportSize({ width: 1100, height: 768 })],
  ['a rotation back and one again', async page => {
    await page.setViewportSize(PORTRAIT);
    await expect.poll(async () => (await fixedBoxes(page)).sides.length).toBe(1);
    await rotated(page);
  }],
]) {
  test(`${name}, while the page beside is still read, shows both sides`, async ({ page }) => {
    const { errors, texts } = await besideOwed(page, 0, [3]);
    await rotated(page);
    await texts.held(wordsOf(3));
    await act(page);
    await timersDrained(page);
    await texts.letGo(wordsOf(3));
    await expectBothSides(page);
    expect(errors).toEqual([]);
  });
}

test('a jump to another spread, made while the page beside is still read, shows that spread, and the page read late is on no side', async ({ page }) => {
  const { errors, texts } = await besideOwed(page, 0, [3]);
  await rotated(page);
  await texts.held(wordsOf(3));
  await followLinks(page, 5);
  await expectSides(page, ['Page 4', 'Page 5']);
  await texts.letGo(wordsOf(3));
  await expectSides(page, ['Page 4', 'Page 5']);
  expect(errors).toEqual([]);
});

for (const [name, links, sides] of [['a jump', [], ['Page 6', 'Page 7']], ['a jump that another took the place of', [5], ['Page 4', 'Page 5']]]) {
  test(`${name}, the page put in a spread while it was read, shows the spread jumped to last`, async ({ page }) => {
    const { errors, texts } = await besideOwed(page, 0, [6]);
    await linkToSix(page);
    await texts.held(wordsOf(6));
    await rotated(page);
    await followLinks(page, ...links);
    await texts.letGo(wordsOf(6));
    await expectSides(page, sides);
    expect(errors).toEqual([]);
  });
}

// quire#1547, keyword: load-superseded: the page turned on is read after the replaced jump's, so the banner's texts are looked at once that jump ended
test('a jump replaced by a later one that succeeds says nothing when its page is read', async ({ page }) => {
  const { errors, texts } = await besideOwed(page, 0, [6]);
  await alertsKept(page);
  await linkToSix(page);
  await texts.held(wordsOf(6));
  await followLinks(page, 5);
  await expectSides(page, ['Page 5']);
  await texts.letGo(wordsOf(6));
  await expectSides(page, ['Page 5']);
  await page.keyboard.press('ArrowLeft');
  await expectSides(page, ['Page 4']);
  await timersDrained(page);
  expect(await page.evaluate(() => window.saidAlerts)).toEqual([]);
  expect(errors).toEqual([]);
});

test('a page put in a spread while its own style sheet is read has the page beside it, once', async ({ page }) => {
  await page.setViewportSize(PORTRAIT);
  const errors = await start(page);
  const sheet = markedSheet('second.css', 'Slow second');
  const opts = damagedBook(0);
  opts.rawChapters[1].head = (opts.rawChapters[1].head ?? '') + sheet.head;
  opts.extraFiles = [sheet.file];
  await readFixed(page, opts);
  await timersDrained(page);
  const texts = await holdTexts(page, ['Slow second']);
  await turnOn(page);
  await texts.held('Slow second');
  await rotated(page);
  await texts.letGo('Slow second');
  await expectBothSides(page);
  await expect(bookPage(page).getByText(wordsOf(3))).toHaveCount(1);
  expect(errors).toEqual([]);
});

test('a rotation back made while a jump that fails is read leaves the page alone', async ({ page }) => {
  const { errors } = await besideOwed(page, 6, []);
  await linkToSix(page);
  await expect.poll(() => page.evaluate(() => window.damaged.held)).toBe(1);
  await rotated(page);
  await page.setViewportSize(PORTRAIT);
  await expect.poll(async () => (await fixedBoxes(page)).sides.length).toBe(1);
  await page.evaluate(() => window.damaged.release());
  await expect(page.getByRole('alert')).toContainText('Chapter 6 of this book could not be read');
  await timersDrained(page);
  await expectSides(page, ['Page 2']);
  expect(errors).toEqual([]);
});

test('a page beside that cannot be read leaves its side blank, read once, whatever is jumped to on the page shown', async ({ page }) => {
  const { errors } = await besideOwed(page, 3, []);
  await page.evaluate(() => window.damaged.release());
  await rotated(page);
  await expect.poll(() => page.evaluate(() => window.damaged.held)).toBe(1);
  await expectSides(page, ['Page 2', '']);
  await followLinks(page, 2);
  await timersDrained(page);
  await expectSides(page, ['Page 2', '']);
  expect(await page.evaluate(() => window.damaged.held)).toBe(1);
  expect(errors).toEqual([]);
});

// the page turned to is in the page and its style sheet still read: the page beside it is not asked for yet when the jump takes its place
for (const failsFirst of [true, false]) {
  test(`a jump that fails, made while the style sheet of the page turned to is read, leaves both sides, the ${failsFirst ? 'failure' : 'sheet'} first`, async ({ page }) => {
    await page.setViewportSize(LANDSCAPE);
    await holdDamaged(page);
    const errors = await start(page);
    const sheet = markedSheet('second.css', 'Slow second');
    const opts = damagedBook(6);
    opts.rawChapters[1].head = (opts.rawChapters[1].head ?? '') + sheet.head;
    opts.extraFiles = [sheet.file];
    await readFixed(page, opts);
    await expectSides(page, ['', 'Page 1']);
    await timersDrained(page);
    const texts = await holdTexts(page, ['Slow second']);
    await turnOn(page);
    await texts.held('Slow second');
    await linkToSix(page);
    await expect.poll(() => page.evaluate(() => window.damaged.held)).toBe(1);
    const fail = async () => {
      await page.evaluate(() => window.damaged.release());
      await expect(page.getByRole('alert')).toContainText('Chapter 6 of this book could not be read');
    };
    if (failsFirst) await fail();
    await texts.letGo('Slow second');
    if (!failsFirst) await fail();
    await expectBothSides(page);
    expect(errors).toEqual([]);
  });
}

for (const [name, damaged, jump] of [['a link', 6, linkToSix], ['a turn', 4, turnOn]]) {
  for (const failsFirst of [true, false]) {
    for (const turned of [false, true]) {
      test(`a jump that fails, by ${name}, made while the page beside ${turned ? 'in a spread turned to' : 'in a spread rotated to'} is still read, keeps both sides, the ${failsFirst ? 'failure' : 'page beside'} first`, async ({ page }) => {
        const { errors, texts } = await besideOwed(page, damaged, [3]);
        if (turned) {
          await page.keyboard.press('ArrowLeft');
          await expectSides(page, ['Page 1']);
          await page.setViewportSize(LANDSCAPE);
          await expectSides(page, ['', 'Page 1']);
          await timersDrained(page);
          await turnOn(page);
        } else await rotated(page);
        await texts.held(wordsOf(3));
        await jump(page);
        await expect.poll(() => page.evaluate(() => window.damaged.held)).toBe(1);
        const fail = async () => {
          await page.evaluate(() => window.damaged.release());
          await expect(page.getByRole('alert')).toContainText(`Chapter ${damaged} of this book could not be read`);
        };
        if (failsFirst) await fail();
        await texts.letGo(wordsOf(3));
        if (!failsFirst) await fail();
        await expectBothSides(page);
        expect(errors).toEqual([]);
      });
    }
  }
}

test('a page whose neighbour has a text cut into pieces turns with a copy again once the neighbour is taken out', async ({ page }) => {
  await page.setViewportSize(PORTRAIT);
  const errors = await start(page);
  // over 64 KiB, the size a text is cut at (_text_spans): while it is on screen no copy of the pages is made ahead (_chapter_heavy)
  await readFixed(page, besideBook('Long Beside', number => number === 3 ? `<p>${'word '.repeat(14000)}</p>` : ''));
  await page.keyboard.press('ArrowRight');
  await expectSides(page, ['Page 2']);
  await openReadingSettings(page, 'Page');
  await chooseColumns(page, 'Two');
  await expectSides(page, ['Page 2', 'Page 3']);
  await page.evaluate(() => { window.copyBefore = document.getElementById('turn-copy'); });
  await chooseColumns(page, 'One');
  await expectSides(page, ['Page 2']);
  await expect.poll(() => page.evaluate(() => {
    const copy = document.getElementById('turn-copy');
    return copy !== null && copy !== window.copyBefore;
  })).toBe(true);
  expect(errors).toEqual([]);
});
