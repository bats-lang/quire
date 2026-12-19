// Virtual Screen Reader (simulation) of the reader's controls and the nested
// Contents (#925, #692, #690). What a reader hears moving through the page:
// the order and the words, which axe (a11y.spec.js) and the aria snapshots
// (toc-levels.spec.js) do not say. It is a simulation: what it cannot say is
// NOT_SIMULATED (keyword: virtual-screen-reader, e2e/screen-reader.js), which
// each test carries in its report.

import { test, expect } from './fixtures.js';
import { held, heldClock } from './budget-wait.js';
import { whileHeld } from './event-order.js';
import { start, readBook, showChrome, control, dialog, topBar, chapters } from './helpers.js';
import { tocLevelBooks } from './toc-levels-books.js';
import { spoken, announced, NOT_SIMULATED } from './screen-reader.js';

test.describe.configure({ mode: 'parallel' }); // parallel-tests: each test takes a worker's turn, not each file (quire#1468)

// the phrases are the accessibility tree's, which the viewport does not change
test.beforeEach(({}, testInfo) => {
  test.skip(testInfo.project.name !== 'desktop', 'the accessibility tree does not depend on the project: once, in desktop, is enough');
  for (const { reader, where, missed } of NOT_SIMULATED) {
    testInfo.annotations.push({ type: 'not simulated', description: `${reader} (${where}): ${missed}` });
  }
});

const bottomBar = page => page.getByRole('toolbar', { name: 'Page controls' });

// What each place says, control by control, in order
const TOP_BAR = [
  'button, Back to library',
  'button, Bookmark this page, not pressed',
  'button, Search in book',
];
// a book of two chapters open at its first, in a browser that speaks: no
// Previous chapter, Next chapter after Next page, and Read aloud last
const BOTTOM_BAR_FIRST_CHAPTER = [
  'button, Previous page',
  'button, Next page',
  'button, Next chapter',
  'button, Contents',
  'button, Reading settings',
  'button, Annotations',
  'button, Read aloud, not pressed',
];
// the same book at its last chapter: Previous chapter first, no Next chapter
const BOTTOM_BAR_LAST_CHAPTER = [
  'button, Previous chapter',
  'button, Previous page',
  'button, Next page',
  'button, Contents',
  'button, Reading settings',
  'button, Annotations',
  'button, Read aloud, not pressed',
];
// an entry is a list item at its depth (level), its place among its
// siblings (position) and their number (set size), then its name and whether
// it is the current one (the book opens at its first entry)
const NESTED_CONTENTS = [
  'listitem, level 1, position 1, set size 2',
  'button, Part One, current item',
  'listitem, level 2, position 1, set size 2',
  'button, Section A, not current item',
  'listitem, level 3, position 1, set size 1',
  'button, Subsection A1, not current item',
  'listitem, level 4, position 1, set size 1',
  'button, Detail A1a, not current item',
  'listitem, level 2, position 2, set size 2',
  'button, Section B, not current item',
  'listitem, level 1, position 2, set size 2',
  'button, Part Two, not current item',
  'listitem, level 2, position 1, set size 1',
  'button, Section C, not current item',
];

/** The walk of `locator`: every phrase, and those of `roles` */
async function said(locator, roles) {
  const phrases = await spoken(locator);
  return { phrases, controls: announced(phrases, roles) };
}

/** The one comparison of the tests: a control not said, or said in another
    place or in other words, fails with its phrase on a diff line starting "-" */
function expectSaid({ phrases, controls }, expected) {
  expect(controls, phrases.join(' | ')).toEqual(expected);
}

/** A browser that speaks (the Web Speech API, so Read aloud is offered) */
const speechOffered = page => page.addInitScript(() => {
  window.SpeechSynthesisUtterance = class { constructor(text) { this.text = text; } };
  Object.defineProperty(window, 'speechSynthesis', { value: {
    getVoices: () => [{ name: 'Reader', lang: 'en-US', voiceURI: 'reader-en', default: true }],
    speak() {}, cancel() {}, pause() {}, resume() {}, addEventListener() {},
  } });
});
/** A browser with no speech (Read aloud is not offered) */
const speechAbsent = page =>
  page.addInitScript(() => { delete window.speechSynthesis; delete window.SpeechSynthesisUtterance; });

/** The two-chapter book open at its first chapter, its bars up */
async function twoChapters(page, title) {
  await readBook(page, { title, author: 'Reader', rawChapters: chapters(2, 5) });
  await showChrome(page);
}

/** From the first chapter to the last, by Next chapter, the bars up again */
async function toLastChapter(page) {
  await control(page, 'Next chapter').click();
  await showChrome(page);
  await expect(control(page, 'Previous chapter')).toBeVisible();
}

/** The bottom bar's walk says Contents (a Contents not said fails here by
    its phrase, before any click waits for it) */
async function expectContentsSaid(page) {
  const bar = await said(bottomBar(page), ['button']);
  expect(bar.controls, bar.phrases.join(' | ')).toContain('button, Contents');
}

/** The four-level book (#690), its bars up */
async function fourLevels(page) {
  await readBook(page, tocLevelBooks.fourLevels.opts);
  await showChrome(page);
}

/** Its Contents, opened by the bottom bar's Contents */
async function nestedContents(page) {
  await expectContentsSaid(page);
  await control(page, 'Contents').click();
  const panel = dialog(page, 'Contents').getByRole('tabpanel', { name: 'Contents' });
  await expect(panel.getByRole('button')).toHaveCount(7);
  return panel;
}

test('Virtual Screen Reader (simulation): what it cannot say is listed, TalkBack as device-only', () => {
  // #925's Done-when, its third line: TalkBack on real hardware is device-only,
  // and NVDA's and VoiceOver's own output is not the simulation's
  expect(NOT_SIMULATED.map(({ reader }) => reader)).toEqual(expect.arrayContaining(['TalkBack', 'NVDA', 'VoiceOver']));
  expect(NOT_SIMULATED.find(({ reader }) => reader === 'TalkBack').where).toMatch(/^device-only: /);
  for (const entry of NOT_SIMULATED) {
    expect(Object.keys(entry), entry.reader).toEqual(['reader', 'where', 'missed']);
    expect(Object.values(entry).every(text => text.length > 0), entry.reader).toBe(true);
  }
});

test('Virtual Screen Reader (simulation): the top bar says its controls, in order', async ({ page }) => {
  const errors = await start(page);
  await twoChapters(page, 'Spoken Top');
  const top = await said(topBar(page), ['button']);
  expect(top.phrases[0]).toBe('navigation, Book');
  expectSaid(top, TOP_BAR);
  expect(errors).toEqual([]);
});

test('Virtual Screen Reader (simulation): the bottom bar says each control, at the first chapter and at the last', async ({ page }) => {
  await speechOffered(page);
  const errors = await start(page);
  await twoChapters(page, 'Spoken Bottom');
  const first = await said(bottomBar(page), ['button']);
  expect(first.phrases[0]).toMatch(/^toolbar, Page controls/);
  expectSaid(first, BOTTOM_BAR_FIRST_CHAPTER);
  // the place in the book is a slider and the page a status, each by its name
  expect(announced(first.phrases, ['slider']).map(p => p.split(',').slice(0, 2).join(','))).toEqual(['slider, Place in book']);
  expect(announced(first.phrases, ['status'])).toEqual(['status, Page']);
  await toLastChapter(page);
  expectSaid(await said(bottomBar(page), ['button']), BOTTOM_BAR_LAST_CHAPTER);
  expect(errors).toEqual([]);
});

test('Virtual Screen Reader (simulation): without speech in the browser, the bottom bar does not say Read aloud', async ({ page }) => {
  await speechAbsent(page);
  const errors = await start(page);
  await twoChapters(page, 'Spoken Silent');
  expectSaid(await said(bottomBar(page), ['button']), BOTTOM_BAR_FIRST_CHAPTER.filter(p => !p.startsWith('button, Read aloud')));
  expect(errors).toEqual([]);
});

test('Virtual Screen Reader (simulation): the nested Contents says each entry with its level and place', async ({ page }) => {
  const errors = await start(page);
  await fourLevels(page);
  const panel = await nestedContents(page);
  const contents = await said(panel, ['listitem', 'button']);
  expect(contents.phrases[0]).toBe('tabpanel, Contents');
  expectSaid(contents, NESTED_CONTENTS);
  expect(errors).toEqual([]);
});

// Injection (#925's Done-when: each test fails by name when a control is made
// inaccessible), on the app's own elements, one control at a time: the walk
// is compared by expectSaid, as the tests above compare it, and the comparison
// must fail with that control's phrase on a diff line starting "-". A name
// cannot be taken away in the source (ui_icon_btn's name is a string of
// positive length in its type), so it is taken from the element here.

const plain = text => text.replace(/\u001b\[[0-9;]*m/g, '');
const escaped = text => text.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');

/** The message of `check` where it fails, or null where it passes */
async function failureOf(check) {
  try {
    await check();
  } catch (error) {
    return plain(error.message);
  }
  return null;
}

/**
 * The check of Contents, with Contents made inaccessible by `injection`, failed while it was (quire#1494, keyword: event-order): the injection is
 * held until the check ended, then undone; what it failed with is answered. A check that waited before it failed (a poll or a locator's wait:
 * Playwright's "Timeout ... exceeded" and its call log) did not fail by name, however soon it ended, so it fails here. `runner` is the runner's
 * clock across the check (heldClock)
 */
async function contentsFailedWhileInaccessible(contents, injection, check, runner) {
  const kept = await contents.evaluate(injection.make);
  const hold = held();
  const inaccessible = { promise: hold.promise, release: async () => { await contents.evaluate(injection.undo, kept); hold.release(); } };
  const failure = await whileHeld(`Contents, ${injection.how}: failed while it was inaccessible`, runner.across(() => failureOf(check)), inaccessible);
  expect(failure ?? '', `Contents, ${injection.how}: failed by name, not by a wait`).not.toMatch(/Timeout \d+ms exceeded|call log/i);
  return failure;
}

// how a control is made inaccessible, and how it is put back as it was
const INJECTIONS = [
  { how: 'its name removed',
    make: element => { const name = element.getAttribute('aria-label'); element.removeAttribute('aria-label'); return name; },
    undo: (element, name) => element.setAttribute('aria-label', name) },
  { how: 'hidden from screen readers',
    make: element => element.setAttribute('aria-hidden', 'true'),
    undo: element => element.removeAttribute('aria-hidden') },
];

/** The walk of `place` with `phrase`'s button made inaccessible by
    `injection`, then the button put back */
async function walkWithout(place, roles, phrase, injection) {
  const button = await place.getByRole('button', { name: phrase.split(', ')[1], exact: true }).elementHandle();
  const kept = await button.evaluate(injection.make);
  try {
    return await said(place, roles);
  } finally {
    await button.evaluate(injection.undo, kept);
  }
}

/** For each button of `expected` and each injection, expectSaid on the walk
    of `place` fails naming that button */
async function expectEachFailsByName(place, roles, expected, injections) {
  const buttons = expected.filter(phrase => phrase.startsWith('button, '));
  for (const phrase of buttons) {
    for (const injection of injections) {
      const walk = await walkWithout(place, roles, phrase, injection);
      const failure = await failureOf(() => expectSaid(walk, expected));
      expect(failure, `${phrase}, ${injection.how}: the walk said ${walk.controls.join(' | ')}`)
        .toMatch(new RegExp(`^-\\s+${escaped(JSON.stringify(phrase))},?$`, 'm'));
    }
  }
  // and put back, each is said again
  expectSaid(await said(place, roles), expected);
}

test('Virtual Screen Reader (simulation): a bar control made inaccessible fails by name', async ({ page }) => {
  await speechOffered(page);
  const errors = await start(page);
  await twoChapters(page, 'Spoken Injected');
  await expectEachFailsByName(topBar(page), ['button'], TOP_BAR, INJECTIONS);
  await showChrome(page);
  await expectEachFailsByName(bottomBar(page), ['button'], BOTTOM_BAR_FIRST_CHAPTER, INJECTIONS);
  await toLastChapter(page);
  await expectEachFailsByName(bottomBar(page), ['button'], BOTTOM_BAR_LAST_CHAPTER, INJECTIONS);
  expect(errors).toEqual([]);
});

// The red of the test below (quire#1494, keyword: event-order): its own check of Contents held past its bound by a loaded runner (the runner's
// clock reads 10001 ms late across it), with Contents still inaccessible
test('Virtual Screen Reader (simulation): a Contents made inaccessible fails by name, on a runner that held the check past its bound (quire#1494)', async ({ page }) => {
  const errors = await start(page);
  await fourLevels(page);
  const contents = await bottomBar(page).getByRole('button', { name: 'Contents', exact: true }).elementHandle();
  for (const injection of INJECTIONS) {
    const failure = await contentsFailedWhileInaccessible(contents, injection, () => expectContentsSaid(page), heldClock(10001));
    expect(failure, `Contents, ${injection.how}`).toMatch(/Expected value: "button, Contents"/);
  }
  expect(errors).toEqual([]);
});

// The red of the judgement below (quire#1494, keyword: event-order): a check of Contents that waits before it fails (a poll, here of
// 100 ms) ends while Contents is held inaccessible, and well within any bound of time, yet it failed by a wait, not by name
test('Virtual Screen Reader (simulation): a check of Contents that waits before it fails is no failure by name (quire#1494)', async ({ page }) => {
  const errors = await start(page);
  await fourLevels(page);
  const contents = await bottomBar(page).getByRole('button', { name: 'Contents', exact: true }).elementHandle();
  const waiting = () => expect.configure({ timeout: 100 }).poll(async () => (await said(bottomBar(page), ['button'])).controls).toContain('button, Contents');
  await expect(contentsFailedWhileInaccessible(contents, INJECTIONS[0], waiting, heldClock(0))).rejects.toThrow(/failed by name, not by a wait/);
  expect(errors).toEqual([]);
});

test('Virtual Screen Reader (simulation): a Contents made inaccessible fails by name, not by a wait', async ({ page }) => {
  const errors = await start(page);
  await fourLevels(page);
  // the bottom bar's Contents, each way: the check before the click fails by its phrase
  const contents = await bottomBar(page).getByRole('button', { name: 'Contents', exact: true }).elementHandle();
  for (const injection of INJECTIONS) {
    const failure = await contentsFailedWhileInaccessible(contents, injection, () => expectContentsSaid(page), heldClock(0));
    expect(failure, `Contents, ${injection.how}`).toMatch(/Expected value: "button, Contents"/);
  }
  // each entry of the panel hidden, then the nesting taken away
  const panel = await nestedContents(page);
  await expectEachFailsByName(panel, ['listitem', 'button'], NESTED_CONTENTS, INJECTIONS.slice(1));
  await panel.evaluate(element => {
    for (const nested of [...element.querySelectorAll('li > ul')]) {
      nested.closest('li').after(...nested.children);
      nested.remove();
    }
  });
  const flat = await said(panel, ['listitem', 'button']);
  const failure = await failureOf(() => expectSaid(flat, NESTED_CONTENTS));
  expect(failure, `flattened: the walk said ${flat.controls.join(' | ')}`)
    .toMatch(/^-\s+"listitem, level 2, position 1, set size 2",?$/m);
  expect(errors).toEqual([]);
});
