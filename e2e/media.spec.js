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
import {
  start, readBook, importFiles, epubFile, openBook, bookPage, card, control, toLibrary, indicator,
} from './helpers.js';
import { heldAudio, heldChapter, mediaBooks } from './media-books.js';
import { holdTexts } from './quiet.js';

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
  // the browser pauses an element that is taken out of the document by itself: that is all this asserts of leaving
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
  // closing the book pauses what plays, while its element is still on the page (a removed one is paused by the
  // browser, which would hide a call that is not made): the pauses the app asks for are recorded
  await page.evaluate(() => {
    window.pauseCalls = [];
    const pause = HTMLMediaElement.prototype.pause;
    HTMLMediaElement.prototype.pause = function () { window.pauseCalls.push(this); return pause.call(this); };
  });
  await toLibrary(page);
  await expect.poll(() => revoked(again)).toBe(false);
  expect(await page.evaluate(() => window.pauseCalls.includes(window.closedAudio))).toBe(true);
  expect(await page.evaluate(() => window.closedAudio.paused)).toBe(true);
  expect(revokedProbes).toBe(4);
  expect(errors).toEqual(Array(revokedProbes).fill('console: Failed to load resource: net::ERR_FILE_NOT_FOUND'));
});

// The turn sheet's copy of the page clones the chapter's audio and video with their URLs, and each clone schedules its
// resource selection as a task of its own. A book closed in the task that inserts the copy clears the copy and revokes
// the URLs before those tasks run, so each clone that was not stopped fetches a revoked URL (net::ERR_FILE_NOT_FOUND;
// quire#1398, bats-lang/bridge#315, keyword: stop-media). The close is made in that task: a MutationObserver's callback
// runs as a microtask of the insertion, before any media task, so no clone's loadstart has fired. A control element
// given a URL that is already revoked is made after it, and the browser runs media tasks in order, so its error comes
// after any of the clones'
test('a book closed as the turn copy is made fetches no revoked URL (#1398)', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, mediaBooks.play.opts);
  await expect(bookPage(page).locator('audio').first()).toHaveAttribute('src', /^blob:/);
  await barsUp(page);
  await control(page, 'Next chapter').click();
  await expect.poll(() => bookPage(page).evaluate(doc => doc.innerText)).toContain('The second chapter has no media.');
  await page.evaluate(() => {
    window.closedOnCopy = false;
    const sheet = document.getElementById('turn-sheet');
    const observer = new MutationObserver(() => {
      if (!document.getElementById('turn-copy')?.querySelector('audio, video')) return;
      observer.disconnect();
      window.closedOnCopy = true;
      document.getElementById('back-to-library').click();
    });
    observer.observe(sheet, { childList: true });
  });
  await barsUp(page);
  await control(page, 'Previous chapter').click();
  await expect.poll(() => page.evaluate(() => window.closedOnCopy)).toBe(true);
  await expect(page.locator('#library-title')).toBeVisible();
  await page.evaluate(() => new Promise(resolve => {
    const url = URL.createObjectURL(new Blob(['control'], { type: 'audio/ogg' }));
    URL.revokeObjectURL(url);
    const audio = document.createElement('audio');
    audio.addEventListener('error', resolve, { once: true });
    audio.src = url;
    document.body.append(audio);
  }));
  // the control's own fetch is the one failed load
  expect(errors).toEqual(['console: Failed to load resource: net::ERR_FILE_NOT_FOUND']);
});

test('a jump that fails leaves the page its audio, the one shown and the compressed one still being read when it began (quire#1548)', async ({ page }) => {
  const errors = await start(page);
  const texts = await holdTexts(page, [heldAudio]);
  await readBook(page, mediaBooks.beforeDamaged.opts);
  await texts.held(heldAudio);
  const audio = bookPage(page).locator('audio');
  await expect(audio.first()).toHaveAttribute('src', /^blob:/);
  await bookPage(page).getByText('To the damaged chapter').evaluate(link => link.click());
  await expect(page.getByRole('alert')).toContainText('Chapter 2 of this book could not be read');
  await texts.letGo(heldAudio);
  for (const element of [audio.first(), audio.last()]) {
    await expect(element).toHaveAttribute('src', /^blob:/);
    expect(await readable(page, await element.getAttribute('src'))).toBe(true);
  }
  expect(errors).toEqual([]);
});

/** Keeps the URLs of audio the page has made and not revoked; answers how many there are */
async function audioUrlsKept(page) {
  await page.evaluate(() => {
    window.liveAudioUrls = new Set();
    const create = URL.createObjectURL;
    const revoke = URL.revokeObjectURL;
    URL.createObjectURL = blob => {
      const url = create.call(URL, blob);
      if (blob.type.startsWith('audio/')) window.liveAudioUrls.add(url);
      return url;
    };
    URL.revokeObjectURL = url => { window.liveAudioUrls.delete(url); revoke.call(URL, url); };
  });
  return () => page.evaluate(() => window.liveAudioUrls.size);
}

// quire#1552: closing the book did not end the load whose chapter was in the page, so a file read to its end later was given a URL nothing revoked
for (const failed of [false, true]) {
  test(`a compressed audio still being read when the book is closed${failed ? ' after a jump that failed' : ''} leaves no URL (quire#1552)`, async ({ page }) => {
    const errors = await start(page);
    const texts = await holdTexts(page, [heldAudio]);
    const liveUrls = await audioUrlsKept(page);
    await readBook(page, mediaBooks.beforeDamaged.opts);
    await texts.held(heldAudio);
    // the stored audio's, so the count sees the app's
    expect(await liveUrls()).toBe(1);
    if (failed) {
      await bookPage(page).getByText('To the damaged chapter').evaluate(link => link.click());
      await expect(page.getByRole('alert')).toContainText('Chapter 2 of this book could not be read');
    }
    await toLibrary(page);
    expect(await liveUrls()).toBe(0);
    await texts.letGo(heldAudio);
    expect(await liveUrls()).toBe(0);
    expect(errors).toEqual([]);
  });
}

test('a chapter with an audio still being read when the book is closed is not shown, and leaves no URL (quire#1552)', async ({ page }) => {
  const errors = await start(page);
  const texts = await holdTexts(page, [heldChapter]);
  const liveUrls = await audioUrlsKept(page);
  await readBook(page, mediaBooks.beforeAudio.opts);
  await bookPage(page).getByText('To the audio').evaluate(link => link.click());
  await texts.held(heldChapter);
  await toLibrary(page);
  await texts.letGo(heldChapter);
  expect(await liveUrls()).toBe(0);
  expect(errors).toEqual([]);
});

test('audio that cannot be read, and a poster the book lacks or cannot read, say so on the element (#450)', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, mediaBooks.unplayable.opts);
  // the files come in as the entries are read (a deflated one once it is found damaged)
  await expect.poll(async () => (await players(page)).map(p => p.label)).toEqual([
    'This file cannot be read from the book, so it cannot be played',
    'The poster of this video is not in the book',
    'The poster of this video cannot be read from the book',
  ]);
  const found = await players(page);
  // the audio has no URL, and the videos' own file is the book's and plays
  expect(found[0].source).toBe('');
  expect(found[1].source).toMatch(/^blob:/);
  expect(found[2].source).toMatch(/^blob:/);
  expect(found[1].poster).toBe('');
  expect(found[2].poster).toBe('');
  expect(errors).toEqual([]);
});

/** A click made by script on the first element matched, at x (in the window) and at the middle of the element */
const clickOn = (page, selector, x) => bookPage(page).locator(selector).first().evaluate((element, x) => {
  const box = element.getBoundingClientRect();
  element.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true, view: window, clientX: x, clientY: box.top + box.height / 2 }));
}, x);

test('a click on an audio element turns no page and brings up no bars (#450)', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, mediaBooks.play.opts);
  await expect(bookPage(page).locator('audio').first()).toHaveAttribute('src', /^blob:/);
  if (await control(page, 'Previous page').isVisible()) await page.keyboard.press('t');
  await expect(control(page, 'Previous page')).toBeHidden();
  const place = await indicator(page).textContent();
  const width = await page.evaluate(() => window.innerWidth);
  // the side where a tap turns the page, and the middle where it brings up the bars: on the element, neither happens
  await clickOn(page, 'audio', width - 4);
  await clickOn(page, 'audio', width / 2);
  // the same two clicks on text are the page's: the bars come up (the click on the text is made after those on the
  // element, so what they did is done by then: a bar they had brought up would be put away by this one)
  await clickOn(page, 'p', width / 2);
  await expect(control(page, 'Previous page')).toBeVisible();
  await expect(indicator(page)).toHaveText(place);
  expect(errors).toEqual([]);
});

/** A speech engine that says nothing and keeps what it was asked to say (reader.spec.js's, as little of it as this needs) */
async function fakeSpeech(page) {
  await page.addInitScript(() => {
    window.spoken = [];
    window.SpeechSynthesisUtterance = class { constructor(text) { this.text = text; } };
    const voices = [{ name: 'Reader', lang: 'en-US', voiceURI: 'reader-en', default: true }];
    const synth = {
      current: null,
      getVoices: () => voices,
      speak(u) { window.spoken.push(u.text); this.current = u; },
      cancel() { const u = this.current; this.current = null; if (u && u.onerror) u.onerror({ error: 'interrupted' }); },
      addEventListener() {},
    };
    Object.defineProperty(window, 'speechSynthesis', { value: synth });
  });
}

test('Read aloud as speech and an audio element of the chapter play one at a time (#450)', async ({ page }) => {
  await fakeSpeech(page);
  const errors = await start(page);
  await readBook(page, mediaBooks.play.opts);
  const audio = bookPage(page).locator('audio').first();
  await expect(audio).toHaveAttribute('src', /^blob:/);
  const readAloud = control(page, 'Read aloud');
  await barsUp(page);
  await readAloud.click();
  await expect(readAloud).toHaveAttribute('aria-pressed', 'true');
  await expect.poll(() => page.evaluate(() => window.spoken.length)).toBe(1);
  // the element plays (muted: a test has no sound to make): Read aloud stops
  await audio.evaluate(async a => { a.muted = true; a.loop = true; await a.play(); });
  await expect(readAloud).toHaveAttribute('aria-pressed', 'false');
  expect(await audio.evaluate(a => a.paused)).toBe(false);
  // Read aloud again: the element stops, and the page is read from the top
  await barsUp(page);
  await readAloud.click();
  await expect(readAloud).toHaveAttribute('aria-pressed', 'true');
  await expect.poll(() => audio.evaluate(a => a.paused)).toBe(true);
  expect(errors).toEqual([]);
});

/** A book of one long chapter, of paragraphs of two nodes: its first slice ends after SLICE_FIRST_NODES (120) nodes of
    src/reader.bats, the sixtieth paragraph, some screens on every window */
const PARAGRAPHS = 300;
const longChapter = title => ({
  title, author: 'Media', toc: [{ label: 'The only chapter', href: 'chapter1.xhtml' }],
  rawChapters: [{ body: Array.from({ length: PARAGRAPHS }, (_, k) => `<p>${k + 1} ${'lorem ipsum dolor sit amet '.repeat(8)}</p>`).join('') }],
});

/** Holds the slices of a chapter that follow the one shown: each waits for a timer of no delay (_slice_step of src/reader.bats) */
async function holdSlices(page) {
  await page.evaluate(() => {
    const set = window.setTimeout;
    window.heldSlices = [];
    window.setTimeout = function (callback, delay, ...given) {
      if (delay === 0) { window.heldSlices.push(() => callback(...given)); return 0; }
      return set.call(window, callback, delay, ...given);
    };
    window.letSlicesGo = () => {
      window.setTimeout = set;
      for (const slice of window.heldSlices.splice(0)) slice();
    };
  });
}

/** The chapter is not whole: the rest of it is held, and no count of its pages is stated */
async function chapterHeld(page) {
  await expect(indicator(page)).toHaveText(/ pages? [\d–]+ in chapter$/);
  expect(await bookPage(page).locator('p').count()).toBeLessThan(PARAGRAPHS);
  expect(await page.evaluate(() => window.heldSlices.length)).toBeGreaterThan(0);
}

/** Turns the page once: the indicator says another page */
async function turnPage(page) {
  const before = await indicator(page).textContent();
  await page.keyboard.press('ArrowRight');
  await expect(indicator(page)).not.toHaveText(before);
}

test('a one-chapter book closed before its chapter is whole is not Finished in the library, nor at its end in the footer (quire#1563)', async ({ page }) => {
  const errors = await start(page);
  const opts = longChapter('Hardly begun');
  await importFiles(page, [epubFile(opts)], 1);
  await holdSlices(page);
  await openBook(page, opts.title);
  await chapterHeld(page);
  // to the last of the pages there are so far: a turn past it would make the rest
  const screens = await bookPage(page).evaluate(doc => Math.ceil(doc.scrollWidth / doc.clientWidth - 0.01));
  expect(screens, 'the book is closed on its second turn or a later one').toBeGreaterThanOrEqual(3);
  for (let turned = 1; turned < screens; turned++) await turnPage(page);
  await chapterHeld(page);
  const footer = await page.locator('[aria-hidden="true"]').getByText(/% of book$/).textContent();
  await toLibrary(page);
  await expect(card(page, opts.title)).toContainText('%');
  await expect(card(page, opts.title)).not.toContainText('Finished');
  expect(footer).toContain('<1% of book');
  // the slices held are of a book closed: let go, they change nothing
  await page.evaluate(() => window.letSlicesGo());
  await expect(card(page, opts.title)).not.toContainText('Finished');
  expect(errors).toEqual([]);
});

test('a one-chapter book opened again and closed before its chapter is whole keeps in the library how far it was read (quire#1563)', async ({ page }) => {
  const errors = await start(page);
  const opts = longChapter('Read before');
  await readBook(page, opts);
  await expect(indicator(page)).toHaveText(/ of \d+ in chapter$/);
  await turnPage(page);
  await turnPage(page);
  await toLibrary(page);
  const read = /\d+%/.exec(await card(page, opts.title).innerText());
  expect(read, 'the card says how far the book was read').not.toBeNull();
  expect(read[0]).not.toBe('0%');
  await holdSlices(page);
  await openBook(page, opts.title);
  await chapterHeld(page);
  await toLibrary(page);
  await expect(card(page, opts.title)).toContainText(new RegExp(`(^|\\D)${read[0]}`));
  expect(errors).toEqual([]);
});
