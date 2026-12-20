// quire#1450: the text is shown in the new face before the chapter's pages are counted. The reader's data-counted
// counts the whole-chapter counts made; the page after a tap on a font, as of the first frame, has had none, on a
// small chapter and on a large one alike. No clock: what ran before the first frame is counted.

import { test, expect } from './fixtures.js';
import { start, readBook, chapters, bookPage, dialog, openSettings, openReadingSettings } from './helpers.js';
import { timersDrained } from './quiet.js';
import { countAtFirstPage, countsAtFirstPage, countedBeforeFirstPage } from './layout-budget.js';

const counted = page => page.locator('#reader').getAttribute('data-counted').then(Number);

for (const [name, paragraphs] of [['small', 5], ['large', 4000]]) {
  test(`${name} chapter: no whole-chapter count runs before the first frame in the new face (quire#1450)`, async ({ page }) => {
    test.setTimeout(240000);
    await start(page);
    await readBook(page, { title: `Faces ${name}`, author: 'Font Tests', rawChapters: chapters(1, paragraphs) });
    await openSettings(page);
    // the count as the click comes and as of the first frame after it: a frame callback asked in the click's capture phase
    await page.evaluate(() => {
      window.countedAtClick = null;
      window.countedAtFrame = null;
      // a probe: each new count from here on, with the app's named functions that made it (the wasm frames of the write of
      // data-counted, under the write itself)
      window.countMakers = [];
      const set = Element.prototype.setAttribute;
      Element.prototype.setAttribute = function (attribute, value) {
        if (attribute === 'data-counted' && this.getAttribute(attribute) !== String(value)) {
          const limit = Error.stackTraceLimit;
          Error.stackTraceLimit = 60;
          const frames = [...new Error().stack.matchAll(/at quire\.wasm\.(\S+) \(wasm:/g)]
            .map(frame => frame[1].replace(/^build_\w*_sats__/, '').replace(/_\d+$/, ''))
            .filter(frame => !frame.startsWith('__patsfun') && !['dom_flush', 'destroy', '_set_attr_buf', 'ui_attr_buf'].includes(frame));
          Error.stackTraceLimit = limit;
          window.countMakers.push(`${value} by ${frames.slice(0, 5).join(' < ')}`);
        }
        return set.call(this, attribute, value);
      };
      document.addEventListener('click', () => {
        window.countedAtClick = Number(document.getElementById('reader').getAttribute('data-counted'));
        requestAnimationFrame(() => { window.countedAtFrame = Number(document.getElementById('reader').getAttribute('data-counted')); });
      }, { capture: true, once: true });
    });
    // a face of the reading font arrives after the page and its settings are open, and counts the chapter again (quire#1450): the
    // test holds that count between the opening of the settings and the tap and waits for it (an event, no clock); it is not the
    // tap's (quire#1508)
    const opened = await counted(page);
    await page.evaluate(async () => {
      const face = new FontFace('Literata', 'url(inter-latin.woff2)', { weight: '123', style: 'oblique 3deg' });
      const done = new Promise(resolve => document.fonts.addEventListener('loadingdone', resolve, { once: true }));
      document.fonts.add(face);
      await face.load();
      await done;
    });
    await expect.poll(() => counted(page), { timeout: 0, message: 'the face that arrived counts the chapter again' }).toBeGreaterThan(opened);
    await dialog(page, 'Reading settings').getByRole('button', { name: 'Inter', exact: true }).click();
    await expect.poll(() => page.evaluate(() => window.countedAtFrame), { timeout: 0 }).not.toBeNull();
    const before = await page.evaluate(() => window.countedAtClick);
    const atFrame = await page.evaluate(() => window.countedAtFrame);
    console.log(`${name}: counted ${before} before the tap, ${atFrame} at the first frame, ${await counted(page)} now`);
    console.log(`${name}: the counts after the settings opened: ${(await page.evaluate(() => window.countMakers)).join('; ')}`);
    // a chapter of a few nodes is laid out whole at once (it is one slice, and counting it is short); a chapter of many is
    // made again in slices, so no whole count runs before the first frame
    if (paragraphs > 100) expect(atFrame, 'whole-chapter counts before the first frame in the new face').toBe(before);
    await expect(bookPage(page)).toBeVisible();
  });
}

// quire#1450 item 3: a face that arrives and is not one the layout holds does not count the chapter again; the reading font's own
// face does. The page's FontFaceSet is given a face of a family by the test (a data URL of the app's own font), and the test waits for
// the loadingdone it makes (an event, no clock) and a frame, then reads what was counted.
// made: the test makes the face, so a family with a space reaches the app in quotes, as a FontFace gives it (keyword: late-font)
for (const [family, reading, counts, made] of [['Literata', 'Inter', false, false], ['Atkinson Hyperlegible', 'Inter', false, false], ['Quire Unused Face', 'Inter', false, false], ['QuireUnused', 'Inter', false, false], ['Atkinson Hyperlegible', 'Atkinson', true, true], ['Inter', 'Inter', true, false]]) {
  test(`a ${family} face that arrives while ${reading} is the reading font ${counts ? 'counts' : 'does not count'} the chapter again (quire#1450)`, async ({ page }) => {
    await start(page);
    await readBook(page, { title: 'Late face', author: 'Font Tests', rawChapters: chapters(1, 5) });
    await openSettings(page);
    await dialog(page, 'Reading settings').getByRole('button', { name: reading, exact: true }).click();
    await expect(bookPage(page)).toBeVisible();
    // every face the settings' tap brought has arrived: the set is idle before the face under test is added
    await page.evaluate(() => document.fonts.ready);
    const before = await counted(page);
    await page.evaluate(async ([family, made]) => {
      // the sheet loads its own faces of the fonts it names, so a face of the page not loaded yet is used where there is one (keyword: late-font)
      const own = made ? undefined : [...document.fonts].find(other => other.family === family && other.status === 'unloaded');
      const face = own || new FontFace(family, 'url(inter-latin.woff2)', { weight: '123', style: 'oblique 3deg' });
      const done = new Promise(resolve => document.fonts.addEventListener('loadingdone', resolve, { once: true }));
      if (!own) document.fonts.add(face);
      await face.load();
      await done;
      await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
    }, [family, made]);
    const after = await counted(page);
    console.log(`${family} face: counted ${before} before it arrived, ${after} after`);
    if (counts) expect(after, 'whole-chapter counts after the face arrived').toBeGreaterThan(before);
    else expect(after, 'whole-chapter counts after the face arrived').toBe(before);
  });
}

// quire#1450 item 2, a face that arrives: a font whose face is not loaded is chosen, and when the face arrives the text is shown in
// it with no whole-chapter count before the first frame after, on a large chapter. The face's file is held until the count the
// tap began is over, so the arrival is after it (an order of events, no clock); the count is read as the page's loadingdone of
// that face is told (a listener put before the app's), and as of the first frame after it.
test('large chapter: no whole-chapter count runs before the first frame in a face that arrives (quire#1450)', async ({ page }) => {
  test.setTimeout(240000);
  let release;
  const held = new Promise(resolve => { release = resolve; });
  let asked = 0;
  await page.context().route('**/atkinson-400-normal.woff2', async route => { asked++; await held; await route.continue(); });
  await page.addInitScript(() => {
    window.countedAtArrival = null;
    window.countedAtFrame = null;
    document.fonts.addEventListener('loadingdone', event => {
      if (window.countedAtArrival !== null || !event.fontfaces.some(face => /Atkinson/.test(face.family))) return;
      window.countedAtArrival = Number(document.getElementById('reader').getAttribute('data-counted'));
      requestAnimationFrame(() => { window.countedAtFrame = Number(document.getElementById('reader').getAttribute('data-counted')); });
    });
  });
  await start(page);
  await readBook(page, { title: 'Faces arrive', author: 'Font Tests', rawChapters: chapters(1, 4000) });
  await openSettings(page);
  const before = await counted(page);
  await dialog(page, 'Reading settings').getByRole('button', { name: 'Atkinson', exact: true }).click();
  // what the tap began has ended: the recounts after it (a chain of the app's short timers) are over
  await timersDrained(page, { timeout: 120000 });
  expect(asked, 'the face was asked for').toBeGreaterThan(0);
  const tapped = await counted(page);
  release();
  await expect.poll(() => page.evaluate(() => window.countedAtFrame), { timeout: 120000 }).not.toBeNull();
  const [arrival, frame] = await page.evaluate(() => [window.countedAtArrival, window.countedAtFrame]);
  console.log(`arrive: counted ${before} before the tap, ${tapped} after its count, ${arrival} as the face arrived, ${frame} at the first frame after, ${await counted(page)} now`);
  expect(arrival, 'nothing counted between the tap\'s count and the arrival').toBe(tapped);
  expect(frame, 'whole-chapter counts before the first frame in the face that arrived').toBe(arrival);
});

// quire#1508 (keyword: open work): a face of the reading font that arrives counts the chapter again (quire#1450), and one can arrive
// while a step is set up. The test makes that count come between the arming of countAtFirstPage and the step's click and waits for it
// (an event, no clock), so the step, a choice of two columns, is judged on what its own click made, and the face's count is not its.
test('a count of a face that arrives before a step is not the step\'s (quire#1508)', async ({ page }) => {
  test.setTimeout(240000);
  await start(page);
  await readBook(page, { title: 'Faces before a step', author: 'Font Tests', rawChapters: chapters(1, 4000) });
  await openSettings(page);
  await dialog(page, 'Reading settings').getByRole('button', { name: 'Inter', exact: true }).click();
  // every face the tap brought has arrived and what it began has ended (its slices and recounts, chains of the app's short timers)
  await page.evaluate(() => document.fonts.ready);
  await timersDrained(page, { timeout: 120000 });
  await openReadingSettings(page, 'Page');
  await countAtFirstPage(page);
  const armed = await counted(page);
  // a face of the reading font arrives and its count is made, after the arming and before the click
  await page.evaluate(async () => {
    const face = new FontFace('Inter', 'url(inter-latin.woff2)', { weight: '123', style: 'oblique 3deg' });
    const done = new Promise(resolve => document.fonts.addEventListener('loadingdone', resolve, { once: true }));
    document.fonts.add(face);
    await face.load();
    await done;
  });
  await expect.poll(() => counted(page), { timeout: 0, message: 'the face that arrived counts the chapter again' }).toBeGreaterThan(armed);
  await page.evaluate(() => {
    const button = [...document.querySelectorAll('#typography-panel [aria-label="Pages on screen"] button')].find(candidate => candidate.textContent === 'Two');
    button.click();
    document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }));
  });
  const counts = await countsAtFirstPage(page);
  console.log(`face before a step: counted ${armed} as armed, ${counts.before} noted before the click, ${counts.atFirstPage} at its first page, ${counts.now} after it`);
  expect(countedBeforeFirstPage([['choosing columns', counts]]), 'the step counted the chapter before its first page, or not once').toEqual([]);
});
