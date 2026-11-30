// Audio and video elements in a chapter (#424, #419). Decided from what
// readers do: Apple Books plays embedded audio and video (its asset
// guide), Kobo's iOS and Android apps do (its e-ink devices show the
// fallback content instead, Kobo's epub-spec notes, quoted on MobileRead),
// and Thorium, Foliate and Calibre's viewer are browser engines that play
// them with the engine's own controls. Quire is a browser page, so it does
// what they do: the element is made with the browser's controls, its file
// is the book's entry (a blob made on the JS side from the book's bytes),
// and nothing plays by itself. The suite's pub-cmt-mp3, -mp4 and -opus
// (must) want audio that can be heard. Leaving the chapter removes the
// element, which stops it.
//
// Playing them (#450), decided by research (Apple Books and the browser
// engines play them; Kobo's e-ink devices show the fallback): the element is
// played, with the browser's controls and never by itself (no autoplay);
// its file (and a video's poster) is the book's entry, found from the
// chapter's own directory, stored or deflated, made a blob: URL that is
// revoked when the chapter is left or the book closed; a file the book has
// not is said so on the element (its accessible name), and a <source> that
// is missing is passed over for the next; one plays at a time, so Read aloud
// and the narration (narration.spec.js) take over from an embedded element
// and a tap on one takes over from them. The decision to play is made, so the
// "shown as its fallback" case of the ticket does not arise.

import { test, expect } from './fixtures.js';
import { start, readBook, bookPage, control, toLibrary } from './helpers.js';
import { mediaBooks } from './media-books.js';

test('pub-cmt-mp3, pub-cmt-mp4, pub-cmt-opus (must): an audio or video element has the browser\'s controls and the book\'s file, and nothing plays by itself', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, mediaBooks.media.opts);
  const text = await bookPage(page).evaluate(doc => doc.innerText);
  expect(text).toContain('Before the audio.');
  expect(text).toContain('After the media.');
  const players = await bookPage(page).evaluate(doc => [...doc.querySelectorAll('audio, video')].map(e => ({
    tag: e.tagName, controls: e.controls, autoplay: e.autoplay, paused: e.paused, source: e.getAttribute('src') || '',
  })));
  expect(players.map(p => p.tag)).toEqual(['AUDIO', 'AUDIO', 'VIDEO']);
  for (const player of players) {
    expect(player.controls).toBe(true);
    expect(player.autoplay).toBe(false);
    expect(player.paused).toBe(true);
  }
  // the file is the book's: a blob, not an address of the web (the sources of the second
  // are given to the element itself)
  for (const player of players) expect(player.source).toMatch(/^blob:/);
  // the real clip is read: the browser knows its length without playing it
  const audio = bookPage(page).locator('audio').first();
  await expect.poll(() => audio.evaluate(a => a.readyState)).toBeGreaterThanOrEqual(1);
  expect(await audio.evaluate(a => a.duration)).toBeGreaterThan(0);
  expect(await audio.evaluate(a => a.paused)).toBe(true);
  expect(errors).toEqual([]);
});

/** The media elements of the chapter shown: what each says of itself */
const players = page => bookPage(page).evaluate(doc => [...doc.querySelectorAll('audio, video')].map(e => ({
  tag: e.tagName, controls: e.controls, autoplay: e.autoplay, paused: e.paused, preload: e.getAttribute('preload'),
  source: e.getAttribute('src') || '', poster: e.getAttribute('poster') || '', label: e.getAttribute('aria-label') || '',
})));

/** The bars up, by the keyboard (a tap on the page could land on a media element); 't' toggles them, so only when they are down */
async function barsUp(page) {
  if (!(await control(page, 'Previous page').isVisible())) await page.keyboard.press('t');
  await expect(control(page, 'Previous page')).toBeVisible();
}

/** Whether a URL can still be read (a revoked blob: URL cannot) */
const readable = (page, url) => page.evaluate(async url => {
  try { await fetch(url); return true; } catch { return false; }
}, url);

test('audio in a chapter of a folder: its src is found from the chapter\'s directory, stored or deflated, and plays with its controls and no autoplay (#450)', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, mediaBooks.play.opts);
  // the files come in as the entries are read (a deflated one once decompressed)
  await expect.poll(async () => (await players(page)).slice(0, 2).every(p => p.source.startsWith('blob:'))).toBe(true);
  const found = await players(page);
  expect(found.map(p => p.tag)).toEqual(['AUDIO', 'AUDIO', 'AUDIO', 'VIDEO']);
  for (const player of found) {
    expect(player.controls).toBe(true);
    expect(player.autoplay).toBe(false);
    expect(player.paused).toBe(true);
    // read ahead as far as its length and size, no more
    expect(player.preload).toBe('metadata');
  }
  // the first two have the chapter's ../audio/ files: a stored and a deflated entry, each a blob of the book
  expect(found[0].source).toMatch(/^blob:/);
  expect(found[1].source).toMatch(/^blob:/);
  expect(found[0].source).not.toBe(found[1].source);
  for (const k of [0, 1]) {
    const audio = bookPage(page).locator('audio').nth(k);
    await expect.poll(() => audio.evaluate(a => a.readyState)).toBeGreaterThanOrEqual(1);
    // the book's clip is a second of a tone: it is the clip that was read
    expect(await audio.evaluate(a => a.duration)).toBeGreaterThan(0.5);
    expect(await audio.evaluate(a => a.error)).toBeNull();
    // it plays (muted: a test has no sound to make)
    expect(await audio.evaluate(async a => { a.muted = true; await a.play(); return !a.paused || a.ended; })).toBe(true);
    await expect.poll(() => audio.evaluate(a => a.currentTime > 0 || a.ended)).toBe(true);
    await audio.evaluate(a => a.pause());
  }
  expect(errors).toEqual([]);
});

test('audio with sources: the one that plays is chosen (#450)', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, mediaBooks.play.opts);
  // the MP3 and the M4A (64 bytes that are no audio): the source that plays is the first, the MP3
  const withSources = bookPage(page).locator('audio').nth(2);
  await expect.poll(() => withSources.evaluate(a => a.readyState)).toBeGreaterThanOrEqual(1);
  expect(await withSources.evaluate(a => a.duration)).toBeGreaterThan(0.5);
  expect(await withSources.evaluate(a => a.currentSrc)).toMatch(/^blob:/);
  expect(await withSources.evaluate(a => a.error)).toBeNull();
  expect(errors).toEqual([]);
});

test('audio whose file the book lacks says so, and a missing source gives way to the next (#450)', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, mediaBooks.missing.opts);
  await expect.poll(async () => (await players(page))[1].source).toMatch(/^blob:/);
  const found = await players(page);
  expect(found.map(p => p.tag)).toEqual(['AUDIO', 'AUDIO']);
  // the element whose own file is not in the book is named so, with no URL
  expect(found[0].source).toBe('');
  expect(found[0].label).toMatch(/not in the book/);
  // the one whose first source is missing plays the second, and says nothing of the first
  expect(found[1].label).toBe('');
  const second = bookPage(page).locator('audio').nth(1);
  await expect.poll(() => second.evaluate(a => a.readyState)).toBeGreaterThanOrEqual(1);
  expect(await second.evaluate(a => a.duration)).toBeGreaterThan(0.5);
  expect(await second.evaluate(a => a.getAttribute('src'))).toMatch(/^blob:/);
  const text = await bookPage(page).evaluate(doc => doc.innerText);
  expect(text).toContain('Before the audio.');
  expect(text).toContain('After the audio.');
  expect(errors).toEqual([]);
});

test('a video with a poster shows it, fits the page and plays (#450)', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, mediaBooks.play.opts);
  const video = bookPage(page).locator('video');
  await expect(video).toHaveCount(1);
  await expect(video).toHaveAttribute('poster', /^blob:/);
  const poster = await video.getAttribute('poster');
  // the poster is the book's image, a blob URL, and an image the browser draws
  expect(poster).toMatch(/^blob:/);
  expect(await video.evaluate(v => v.getAttribute('preload'))).toBe('metadata');
  expect(await page.evaluate(url => new Promise(resolve => {
    const image = new Image();
    image.onload = () => resolve([image.naturalWidth, image.naturalHeight]);
    image.onerror = () => resolve(null);
    image.src = url;
  }), poster)).toEqual([96, 54]);
  // it is 1600 by 900 in the book and no wider than the page, nor taller than a page
  const fits = await video.evaluate(v => {
    const page = document.querySelector('[role=document][aria-label=Page]').getBoundingClientRect();
    const box = v.getBoundingClientRect();
    return { wide: box.right <= page.right + 1 && box.left >= page.left - 1, tall: box.height <= page.height, height: box.height };
  });
  expect(fits.wide).toBe(true);
  expect(fits.tall).toBe(true);
  expect(fits.height).toBeGreaterThan(0);
  // the file is read, and plays
  await expect.poll(() => video.evaluate(v => v.readyState)).toBeGreaterThanOrEqual(1);
  expect(await video.evaluate(v => v.videoWidth)).toBe(96);
  expect(await video.evaluate(async v => { v.muted = true; await v.play(); return !v.paused || v.ended; })).toBe(true);
  await expect.poll(() => video.evaluate(v => v.currentTime > 0 || v.ended)).toBe(true);
  expect(errors).toEqual([]);
});

test('leaving the chapter stops what plays and revokes the URLs, and so does closing the book (#450)', async ({ page }) => {
  const errors = await start(page);
  // the probe of a revoked URL is a fetch that fails, and the browser logs each failed fetch as a console error
  // of its own (net::ERR_FILE_NOT_FOUND): the test's probe is where they come from, so each probe that finds a
  // URL revoked is counted and the page's errors must be exactly those and nothing else
  let revokedProbes = 0;
  const revoked = async url => { const open = await readable(page, url); if (!open) revokedProbes++; return open; };
  await readBook(page, mediaBooks.play.opts);
  const audio = bookPage(page).locator('audio').first();
  const video = bookPage(page).locator('video');
  await expect(audio).toHaveAttribute('src', /^blob:/);
  await expect(video).toHaveAttribute('src', /^blob:/);
  await expect(video).toHaveAttribute('poster', /^blob:/);
  const urls = [await audio.getAttribute('src'), await video.getAttribute('src'), await video.getAttribute('poster')];
  for (const url of urls) {
    expect(url).toMatch(/^blob:/);
    expect(await readable(page, url)).toBe(true);
  }
  // an element that plays, kept to be looked at after it has gone
  await audio.evaluate(async a => { window.leftAudio = a; a.muted = true; a.loop = true; await a.play(); });
  expect(await page.evaluate(() => window.leftAudio.paused)).toBe(false);
  await barsUp(page);
  await control(page, 'Next chapter').click();
  await expect.poll(() => bookPage(page).evaluate(doc => doc.innerText)).toContain('The second chapter has no media.');
  expect(await page.evaluate(() => window.leftAudio.isConnected)).toBe(false);
  expect(await page.evaluate(() => window.leftAudio.paused)).toBe(true);
  for (const url of urls) await expect.poll(() => revoked(url)).toBe(false);
  // back in the first chapter its elements are made again, with URLs of their own; closing the book revokes them
  await barsUp(page);
  await control(page, 'Previous chapter').click();
  await expect(bookPage(page).locator('audio').first()).toHaveAttribute('src', /^blob:/);
  const again = await bookPage(page).locator('audio').first().getAttribute('src');
  expect(urls).not.toContain(again);
  expect(await readable(page, again)).toBe(true);
  await bookPage(page).locator('audio').first().evaluate(async a => { window.closedAudio = a; a.muted = true; a.loop = true; await a.play(); });
  await toLibrary(page);
  await expect.poll(() => revoked(again)).toBe(false);
  expect(await page.evaluate(() => window.closedAudio.paused)).toBe(true);
  expect(revokedProbes).toBe(4);
  expect(errors).toEqual(Array(revokedProbes).fill('console: Failed to load resource: net::ERR_FILE_NOT_FOUND'));
});
