// Narration: a book's Media Overlays (EPUB 3.3 §9) read aloud by its own
// recorded voice, the text each phrase reads marked and kept on the
// page, into the next chapter, at the speed chosen, page numbers and
// notes passed over, a table left. The narration here is silence (a WAV,
// which Playwright's Chromium plays), cut into clips of 0.6 s.

import { test, expect } from './fixtures.js';
import { readFileSync } from 'node:fs';
import { silentWav } from './create-epub.js';
import {
  start, readBook, place, bookPage, chapterTitle, control, dialog, openSettings, reload, startsOnPage,
  readingSettings, openReadingSettings, framesPassed,
  clickControl, card, epubFile, importFiles, pauseClock,
} from './helpers.js';
import { holdTexts, markedSheet, timersDrained } from './quiet.js';

const CLIP = 0.6;
/** A poll every 20 ms: expect.poll's own backs off to a second, longer
    than a clip, so it can miss a phrase marked only while it is read */
const FAST = { intervals: [20] };

/** A chapter's SMIL: a seq of pars, each { id, type, seconds } or a
    nested seq { seq: type, pars }; the clips follow each other in
    audio/name, 0.6 s each unless seconds says, the last with no clipEnd
    (to the audio's end) when open */
function smil(chapter, items, { audio = 'audio/chapter1.wav', start = 0, openEnd = false } = {}) {
  let at = start;
  const total = items.reduce((n, i) => n + (i.seq ? i.pars.length : 1), 0);
  let k = 0;
  // the clock values in each of EPUB 3.3's forms
  const forms = [
    s => `0:00:${s.toFixed(3).padStart(6, '0')}`,
    s => `00:${s.toFixed(3).padStart(6, '0')}`,
    s => `${s.toFixed(1)}s`,
    s => `${Math.round(s * 1000)}ms`,
    s => `${s.toFixed(2)}`,
  ];
  const par = p => {
    const begin = forms[k % forms.length](at);
    at += p.seconds || CLIP;
    k++;
    const end = (openEnd && k === total) ? '' : ` clipEnd="${forms[(k + 2) % forms.length](at)}"`;
    return `<par id="par${k}"${p.type ? ` epub:type="${p.type}"` : ''}><text src="chapter${chapter}.xhtml#${p.id}"/>` +
      `<audio src="${audio}" clipBegin="${begin}"${end}/></par>\n`;
  };
  const body = items.map(i => i.seq
    ? `<seq epub:type="${i.seq}" epub:textref="chapter${chapter}.xhtml#${i.id}">\n${i.pars.map(par).join('')}</seq>\n`
    : par(i)).join('');
  return `<?xml version="1.0" encoding="UTF-8"?>
<smil xmlns="http://www.w3.org/ns/SMIL" xmlns:epub="http://www.idpf.org/2007/ops" version="3.0">
<body>
<seq id="body${chapter}" epub:textref="chapter${chapter}.xhtml" epub:type="bodymatter chapter">
${body}</seq>
</body>
</smil>`;
}

const filler = 'lorem ipsum dolor sit amet '.repeat(16);

/** Two narrated chapters: paragraphs one and two, then pages of text no
    clip reads, then paragraph three (on a later page); chapter 2 one
    paragraph */
function turningBook(title, store = true) {
  const unread = Array.from({ length: 14 }, (_, k) => `<p>Unread ${k} ${filler}</p>`).join('');
  return {
    title, author: 'Narration Tests',
    rawChapters: [
      {
        body: `<h1>Part 1</h1><p id="p1">Paragraph one is read first.</p><p id="p2">Paragraph two is read next.</p>${unread}<p id="p3">Paragraph three is on a later page.</p>`,
        overlay: smil(1, [{ id: 'p1' }, { id: 'p2' }, { id: 'p3' }], { openEnd: true }),
      },
      {
        body: '<h1>Part 2</h1><p id="q1">Chapter two first words.</p>',
        overlay: smil(2, [{ id: 'q1' }], { audio: 'audio/chapter2.wav' }),
      },
    ],
    extraFiles: [
      { name: 'audio/chapter1.wav', data: silentWav(3 * CLIP), mediaType: 'audio/wav', store },
      { name: 'audio/chapter2.wav', data: silentWav(CLIP), mediaType: 'audio/wav', store },
    ],
  };
}

/** Many short narrated paragraphs, several to a page */
function denseBook(title) {
  const ids = Array.from({ length: 40 }, (_, k) => `d${k + 1}`);
  return {
    title, author: 'Narration Tests',
    rawChapters: [{
      body: '<h1>Part 1</h1>' + ids.map((id, k) => `<p id="${id}">Line ${k + 1} of the many short lines here.</p>`).join(''),
      overlay: smil(1, ids.map(id => ({ id }))),
    }],
    extraFiles: [{ name: 'audio/chapter1.wav', data: silentWav(ids.length * CLIP), mediaType: 'audio/wav', store: true }],
  };
}

/** A page number between two paragraphs, and a table whose cells are
    read for 4 s each (time for its Skip table to be pressed while in
    it, whatever the machine's load) */
const CELL = 4;
function structuredBook(title) {
  return {
    title, author: 'Narration Tests',
    rawChapters: [{
      body: '<h1>Part 1</h1><p id="s1">First words.</p><div id="page2" epub:type="pagebreak" title="2">Page 2</div>' +
        '<p id="s2">Second words.</p>' +
        '<table id="tbl"><tr><td id="c1">Cell one</td></tr><tr><td id="c2">Cell two</td></tr><tr><td id="c3">Cell three</td></tr></table>' +
        '<p id="s3">After the table.</p>',
      overlay: smil(1, [
        { id: 's1' }, { id: 'page2', type: 'pagebreak' }, { id: 's2' },
        { seq: 'table', id: 'tbl', pars: [{ id: 'c1', seconds: CELL }, { id: 'c2', seconds: CELL }, { id: 'c3', seconds: CELL }] },
        { id: 's3' },
      ]),
    }],
    extraFiles: [{ name: 'audio/chapter1.wav', data: silentWav(4 * CLIP + 3 * CELL), mediaType: 'audio/wav', store: true }],
  };
}

/** The text the narration marks, its ranges joined by | */
const marked = page => page.evaluate(() => {
  const h = CSS.highlights.get('bats-mark-5');
  return h ? [...h].map(r => r.toString()).join('|') : '';
});

/** The narration's audio element's state */
const audio = page => page.evaluate(() => {
  const a = document.getElementById('narration');
  return { paused: a.paused, time: a.currentTime, rate: a.playbackRate };
});

/** Records every text the narration marks, from now on, in the page
    (every 20 ms, so a phrase of 0.6 s is never missed however slow the
    test's own steps are), and whether it was on the page shown when it
    was marked */
const watchMarks = page => page.evaluate(() => {
  window.narrationSeen = [];
  window.narrationShown = {};
  clearInterval(window.narrationWatch);
  window.narrationWatch = setInterval(() => {
    const h = CSS.highlights.get('bats-mark-5');
    const ranges = h ? [...h] : [];
    const text = ranges.map(r => r.toString()).join('|');
    if (!text || window.narrationSeen[window.narrationSeen.length - 1] === text) return;
    window.narrationSeen.push(text);
    const shown = document.querySelector('[role=document][aria-label=Page]').getBoundingClientRect();
    window.narrationShown[text] = ranges.some(r => [...r.getClientRects()].some(c => c.right > shown.left && c.left < shown.right));
  }, 20);
});
const seen = page => page.evaluate(() => window.narrationSeen);
const shownWhenMarked = (page, text) => page.evaluate(text => window.narrationShown[text], text);

/** Brings the bars up by the keyboard (a tap on the page would be a tap
    on the text the narration reads), and clicks the control name */
async function press(page, name) {
  if (!(await control(page, 'Previous page').isVisible())) await page.keyboard.press('t');
  await control(page, name).click();
}

const readAloud = page => control(page, 'Read aloud');

test('Read aloud plays the narration, marking each phrase as it is read', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, turningBook('Narrated'));
  await watchMarks(page);
  await press(page, 'Read aloud');
  await expect(readAloud(page)).toHaveAttribute('aria-pressed', 'true');
  await expect.poll(async () => (await audio(page)).time).toBeGreaterThan(0);
  expect((await audio(page)).paused).toBe(false);
  // a clip on a later page turns to it, as it is marked
  await expect.poll(() => seen(page)).toContain('Paragraph three is on a later page.');
  expect((await seen(page)).slice(0, 3)).toEqual(['Paragraph one is read first.', 'Paragraph two is read next.',
    'Paragraph three is on a later page.']);
  expect(await shownWhenMarked(page, 'Paragraph one is read first.')).toBe(true);
  expect(await shownWhenMarked(page, 'Paragraph three is on a later page.')).toBe(true);
  // the chapter's end goes on into the next
  await expect(chapterTitle(page)).toHaveText('Chapter 2', { timeout: 15000 });
  await expect.poll(() => seen(page)).toContain('Chapter two first words.');
  expect(await seen(page)).toEqual(['Paragraph one is read first.', 'Paragraph two is read next.',
    'Paragraph three is on a later page.', 'Chapter two first words.']);
  expect(errors).toEqual([]);
});

// quire#1539, keyword: render-slice: the clips of a chapter still being put in the page are its own until another chapter takes its place: one that
// cannot be read (a paragraph never closed) takes none. The page's clock is held, so the last paragraph is in the page only after the jump failed
test('a jump to a chapter that fails to load leaves the narration of the chapter whose rest is still to come', async ({ page }) => {
  const errors = await start(page);
  const { rawChapters: [first, second], ...rest } = turningBook('Narrated Unread');
  const lines = Array.from({ length: 900 }, (_, k) => `<p>Unread line ${k}</p>`).join('');
  const long = `<h1>Part 1</h1><p id="p1">Paragraph one is read first.</p>${lines}<p id="p3">Paragraph three is on a later page.</p>`;
  const opts = { ...rest, rawChapters: [{ ...first, body: long, overlay: smil(1, [{ id: 'p1' }, { id: 'p3' }], { openEnd: true }) },
    { ...second, body: `${second.body}<p>A paragraph never closed.` }] };
  await importFiles(page, [epubFile(opts)], 1);
  await page.clock.install();
  await pauseClock(page);
  await card(page, opts.title).click();
  await expect(bookPage(page)).toContainText('Paragraph one');
  await expect(bookPage(page), 'the rest of the chapter is held').not.toContainText('Paragraph three');
  await page.keyboard.press('t');
  await control(page, 'Contents').click();
  await dialog(page, 'Contents').getByRole('tabpanel', { name: 'Contents' }).getByRole('button', { name: 'Chapter 2', exact: true }).click();
  await expect(page.getByRole('alert')).toContainText('Chapter 2 of this book could not be read');
  await expect(bookPage(page), 'the rest of the chapter is held').not.toContainText('Paragraph three');
  await page.clock.resume();
  await expect(bookPage(page)).toContainText('Paragraph three');
  await watchMarks(page);
  await press(page, 'Read aloud');
  await expect.poll(() => seen(page)).toContain('Paragraph three is on a later page.');
  expect(errors).toEqual([]);
});

test('pausing stops the audio, and Read aloud goes on from the same phrase', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, denseBook('Paused'));
  await press(page, 'Read aloud');
  await expect.poll(() => marked(page), FAST).toMatch(/^Line [2-9] /);
  await press(page, 'Read aloud');
  await expect(readAloud(page)).toHaveAttribute('aria-pressed', 'false');
  const phrase = await marked(page);
  const { time, paused } = await audio(page);
  expect(paused).toBe(true);
  // paused, it plays no more: the frames in which it would have
  await framesPassed(page);
  expect((await audio(page)).time).toBe(time);
  expect(await marked(page)).toBe(phrase);
  await readAloud(page).click();
  await expect(readAloud(page)).toHaveAttribute('aria-pressed', 'true');
  expect(await marked(page)).toBe(phrase);
  await expect.poll(async () => (await audio(page)).time).toBeGreaterThan(time);
  expect(errors).toEqual([]);
});

test('a page turned by hand while the narration plays moves it to that page', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, denseBook('Turned'));
  const first = await place(page);
  expect(first.t).toBeGreaterThan(1);
  await watchMarks(page);
  await press(page, 'Read aloud');
  await expect.poll(() => marked(page), FAST).toBe('Line 1 of the many short lines here.');
  await page.keyboard.press('ArrowRight');
  await expect.poll(async () => (await place(page)).p).toBe(2);
  const opening = (await startsOnPage(page))[0];
  await expect.poll(async () => (await marked(page)).slice(0, 12), FAST).toBe(opening);
  expect((await place(page)).p).toBe(2);
  // straight there: the lines between were not read
  expect(await seen(page)).not.toContain('Line 3 of the many short lines here.');
  expect(errors).toEqual([]);
});

// quire#1538, keyword: load-superseded: the narration going on into the next chapter is a load like any other, and a jump of the reader's takes
// its place. It did not fail: the narration goes on from the page the jump shows, as it does from a page turned to while it plays, whichever
// of the two loads ends first, and stops in a chapter with nothing to read aloud
for (const [name, lands, first, says] of [
  ['before the jump lands', 'Third', 'Chapter two', 'Chapter three first words.'],
  ['after the jump landed', 'Third', 'Chapter three', 'Chapter three first words.'],
  ['before the jump lands in a chapter not narrated', 'Fourth', 'Chapter two', null],
]) {
  test(`a jump made while the narration goes on into the next chapter takes the narration with it, that load ending ${name}`, async ({ page }) => {
    const errors = await start(page);
    const words = ['Chapter one first words.', 'Chapter two first words.', 'Chapter three first words.', 'Chapter four first words.'];
    const long = 60;
    await readBook(page, {
      title: 'Overtaken', author: 'Narration Tests', storeChapters: false,
      rawChapters: words.map((text, k) => ({
        body: `<h1>Part ${k + 1}</h1><p id="w${k + 1}">${text}</p>`,
        ...(k < 3 ? { overlay: smil(k + 1, [{ id: `w${k + 1}`, seconds: k ? long : CLIP }], { audio: `audio/chapter${k + 1}.wav` }) } : {}),
      })),
      toc: ['First', 'Second', 'Third', 'Fourth'].map((label, k) => ({ label, href: `chapter${k + 1}.xhtml` })),
      extraFiles: [CLIP, long, long].map((seconds, k) => ({ name: `audio/chapter${k + 1}.wav`, data: silentWav(seconds), mediaType: 'audio/wav', store: true })),
    });
    const texts = ['Chapter two', lands === 'Third' ? 'Chapter three' : 'Chapter four'];
    const loads = await holdTexts(page, texts);
    await watchMarks(page);
    await press(page, 'Read aloud');
    await loads.held(texts[0]);
    await clickControl(page, 'Contents');
    await dialog(page, 'Contents').getByRole('tabpanel', { name: 'Contents' }).getByRole('button', { name: lands, exact: true }).click();
    await loads.held(texts[1]);
    await loads.letGo(first);
    await loads.letGo(texts.find(text => text !== first));
    await expect(bookPage(page)).toContainText(words[lands === 'Third' ? 2 : 3]);
    if (says) {
      await expect.poll(() => marked(page), FAST).toBe(says);
      await expect.poll(async () => (await audio(page)).paused).toBe(false);
    } else await expect.poll(async () => (await audio(page)).paused).toBe(true);
    if (!(await control(page, 'Previous page').isVisible())) await page.keyboard.press('t');
    await expect(readAloud(page)).toHaveAttribute('aria-pressed', says ? 'true' : 'false');
    expect(await seen(page), 'nothing of the chapter the jump took the place of').toEqual([words[0], ...(says ? [says] : [])]);
    expect(errors).toEqual([]);
  });
}

// the same once the next chapter's text is in the page and its style sheet is read: what is read is the phrase of the page the jump shows, not the first of its chapter
for (const [name, first] of [['before the jump lands', 'Slow second'], ['after the jump landed', 'Deep narrated words.']]) {
  test(`a jump made while the style sheet of the narration's next chapter is read takes the narration with it, the sheet ending ${name}`, async ({ page }) => {
    const errors = await start(page);
    const long = 60;
    const deep = 'Deep narrated words.';
    const lines = tag => Array.from({ length: 60 }, (_, k) => `<p>${tag} line ${k + 1}.</p>`).join('');
    const sheet = markedSheet('second.css', 'Slow second');
    await readBook(page, {
      title: 'Overtaken Sheet', author: 'Narration Tests', storeChapters: false,
      rawChapters: [
        { body: '<p id="w1">Chapter one first words.</p>', overlay: smil(1, [{ id: 'w1', seconds: CLIP }], { audio: 'audio/chapter1.wav' }) },
        { body: '<p id="w2">Chapter two first words.</p>', head: sheet.head, overlay: smil(2, [{ id: 'w2', seconds: long }], { audio: 'audio/chapter2.wav' }) },
        { body: `<p id="w3">Chapter three first words.</p>${lines('Early')}<p id="w4">${deep}</p>${lines('Late')}`,
          overlay: smil(3, [{ id: 'w3', seconds: long / 2 }, { id: 'w4', seconds: long / 2 }], { audio: 'audio/chapter3.wav' }) },
      ],
      toc: [{ label: 'First', href: 'chapter1.xhtml' }, { label: 'Third part', href: 'chapter3.xhtml#w4' }],
      extraFiles: [sheet.file, ...[CLIP, long, long].map((seconds, k) => ({ name: `audio/chapter${k + 1}.wav`, data: silentWav(seconds), mediaType: 'audio/wav', store: true }))],
    });
    const loads = await holdTexts(page, ['Slow second', deep]);
    await watchMarks(page);
    await press(page, 'Read aloud');
    await loads.held('Slow second');
    await clickControl(page, 'Contents');
    await dialog(page, 'Contents').getByRole('tabpanel', { name: 'Contents' }).getByRole('button', { name: 'Third part', exact: true }).click();
    await loads.held(deep);
    await loads.letGo(first);
    await loads.letGo(['Slow second', deep].find(mark => mark !== first));
    await expect.poll(() => marked(page), FAST).toBe(deep);
    await expect.poll(async () => (await audio(page)).paused).toBe(false);
    expect(await seen(page), 'neither the chapter the jump took the place of nor the first page of its own').toEqual(['Chapter one first words.', deep]);
    expect(errors).toEqual([]);
  });
}

test('the narration speed is kept, and plays the audio at it', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, denseBook('Faster'));
  await openReadingSettings(page, 'Read aloud');
  const sheet = readingSettings(page);
  const speed = sheet.getByRole('slider', { name: 'Narration speed' });
  await expect(speed).toHaveValue('4');
  await speed.fill('6');
  await expect(sheet.getByText('1.5×', { exact: true }).filter({ visible: true })).toHaveCount(1);
  await page.keyboard.press('Escape');
  await press(page, 'Read aloud');
  await expect.poll(async () => (await audio(page)).rate).toBe(1.5);
  await press(page, 'Read aloud');
  await reload(page);
  await expect(bookPage(page)).toBeVisible();
  await openReadingSettings(page, 'Read aloud');
  await expect(readingSettings(page).getByRole('slider', { name: 'Narration speed' })).toHaveValue('6');
  await page.keyboard.press('Escape');
  await press(page, 'Read aloud');
  await expect.poll(async () => (await audio(page)).rate).toBe(1.5);
  expect(errors).toEqual([]);
});

test('page numbers are passed over, unless the reader asks for them; a table can be left', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, structuredBook('Structured'));
  await watchMarks(page);
  await press(page, 'Read aloud');
  await expect.poll(() => marked(page), FAST).toBe('Cell one');
  // inside the table, it can be left
  await press(page, 'Skip table');
  // nothing between: the page number passed over, the table left. Polled
  // on what the page recorded, not on the mark itself: the recorder samples
  // every 20 ms, so it can lag a mark the test has already seen, and the
  // last phrase's mark goes when the chapter ends
  await expect.poll(() => seen(page), FAST).toEqual(['First words.', 'Second words.', 'Cell one', 'After the table.']);
  // the chapter's end, with no chapter after it, stops the narration
  await expect(readAloud(page)).toHaveAttribute('aria-pressed', 'false');
  await expect(control(page, 'Skip table')).toBeHidden();
  // read: the page number is read too
  await openReadingSettings(page, 'Read aloud');
  const group = readingSettings(page).getByRole('group', { name: 'Page numbers and notes' });
  await expect(group.getByRole('button', { name: 'Skip' })).toHaveAttribute('aria-pressed', 'true');
  await group.getByRole('button', { name: 'Read' }).click();
  await expect(group.getByRole('button', { name: 'Read' })).toHaveAttribute('aria-pressed', 'true');
  await page.keyboard.press('Escape');
  await page.keyboard.press('Home');
  await watchMarks(page);
  await press(page, 'Read aloud');
  await expect.poll(() => seen(page), FAST).toEqual(['First words.', 'Page 2', 'Second words.', 'Cell one']);
  expect(errors).toEqual([]);
});

test('a book without overlays offers reading aloud by speech, and no narration', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, { title: 'Unvoiced', author: 'Narration Tests', rawChapters: [{ body: '<p id="a">Nothing recorded.</p>' }] });
  if (!(await control(page, 'Previous page').isVisible())) await page.keyboard.press('t');
  await expect(readAloud(page)).toBeVisible();
  await expect(control(page, 'Previous phrase')).toBeHidden();
  await expect(control(page, 'Next phrase')).toBeHidden();
  await openReadingSettings(page, 'Read aloud');
  await expect(readingSettings(page).getByRole('slider', { name: 'Narration speed' })).toBeHidden();
  await expect(readingSettings(page).getByRole('group', { name: 'Page numbers and notes' })).toBeHidden();
  expect(errors).toEqual([]);
});

test('a narration whose audio is deflated in the book plays', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, turningBook('Deflated', false));
  await watchMarks(page);
  await press(page, 'Read aloud');
  await expect(readAloud(page)).toHaveAttribute('aria-pressed', 'true');
  await expect.poll(async () => (await audio(page)).time).toBeGreaterThan(0);
  await expect.poll(() => seen(page)).toContain('Paragraph two is read next.');
  expect((await seen(page)).slice(0, 2)).toEqual(['Paragraph one is read first.', 'Paragraph two is read next.']);
  expect(errors).toEqual([]);
});

/** An audio element of the chapter, between the narrated paragraphs (#450): one chapter, so the narration has
    nothing after it to read on to */
function embeddedBook(title) {
  const book = turningBook(title);
  book.rawChapters = [book.rawChapters[0]];
  book.extraFiles = book.extraFiles.filter(f => f.name === 'audio/chapter1.wav');
  book.rawChapters[0].body = book.rawChapters[0].body.replace('<p id="p2">',
    '<audio controls="controls" src="audio/clip.mp3">An embedded clip.</audio><p id="p2">');
  book.extraFiles.push({ name: 'audio/clip.mp3', data: readFileSync(new URL('./media-clip.mp3', import.meta.url)), mediaType: 'audio/mpeg', store: true });
  return book;
}

const embedded = page => bookPage(page).locator('audio');

test('an audio element of the chapter and the narration play one at a time (#450)', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, embeddedBook('One at a time'));
  await expect(embedded(page)).toHaveAttribute('src', /^blob:/);
  // the narration's own audio element loops, so it never ends, whatever the delay between the steps of this test:
  // the narration stays what is playing until the element takes over from it
  await page.evaluate(() => { document.getElementById('narration').loop = true; });
  await press(page, 'Read aloud');
  await expect(readAloud(page)).toHaveAttribute('aria-pressed', 'true');
  await expect.poll(async () => (await audio(page)).time).toBeGreaterThan(0);
  expect((await audio(page)).paused).toBe(false);
  // the clip plays (muted: a test has no sound to make), by script: bridge's listener hears the play event of the
  // whole document, whoever starts it, and the app takes over from the narration, which pauses where it is. A press
  // on the browser's own controls is not made here: where its play button is differs by engine, bar and touch
  await embedded(page).evaluate(async a => { a.muted = true; a.loop = true; await a.play(); });
  await expect(readAloud(page)).toHaveAttribute('aria-pressed', 'false');
  expect((await audio(page)).paused).toBe(true);
  // the clip is playing, and Read aloud takes over from it
  expect(await embedded(page).evaluate(a => a.paused)).toBe(false);
  await press(page, 'Read aloud');
  await expect(readAloud(page)).toHaveAttribute('aria-pressed', 'true');
  await expect.poll(() => embedded(page).evaluate(a => a.paused)).toBe(true);
  await expect.poll(async () => (await audio(page)).paused).toBe(false);
  expect(errors).toEqual([]);
});
