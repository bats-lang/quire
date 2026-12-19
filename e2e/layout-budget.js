// The giant-text tests wait on the page, not on a budget (quire#1494, keyword:
// layout work; #600 and #1389 before it). Chrome lays the columns of a text of
// 64 KiB or more out as one task after each change of the page (#423, #522),
// and a step that follows it (a search, a selection, a click) is answered when
// that task has ended, so on a loaded runner every step is later. The budget
// was first made from a layout read and the time elapsed (#600, #1389), then
// from the layouts counted at the cap: each grew with the work, which is a
// runner's speed by another name. Now:
//
// * a step's wait ends when the page is in the state it waits for (its marks,
//   its panel hidden, its indicator), with no limit of its own (`expectMs` 0),
//   so the test's ordinary timeout, the config's, is its only limit, as for
//   every wait of budget-wait.js (quire#1445);
// * a click waits for the page to answer first (pageAnswered: its next frame,
//   which comes when the layout's task has ended), and is then given the
//   helpers' ordinary allowance: no wait sized from a layout's time (the
//   helpers that still size one are quire#1510).

import { expect } from '@playwright/test';
import { bareFrameMs, layoutCapped, stepExpectMs } from './helpers.js';

/** What main's budget gave a layout once marks exist, in times the reading, and what is no layout (main's figures, #600) */
const MARKED_TIMES = 2;
const FIXED_MS = 20000;
/** The layouts the giant-text tests do, counted from the failing run of 2026-12-08 (#600) */
const LAYOUTS = { markedLayouts: 24, layouts: 20 };

/** The waits of a test on a long chapter in columns, judged as main judged them: the layout read twice on `page`, the test's timeout made from
    the time elapsed since `startedAt` on `now` and the layouts at the reading, and a step's wait from the reading */
export async function layoutBudget(testInfo, { page, startedAt, now = Date.now }) {
  const layoutMs = Math.max(await bareFrameMs(page), await bareFrameMs(page));
  const cappedMs = layoutCapped(layoutMs);
  const testMs = Math.max(testInfo.timeout, now() - startedAt + FIXED_MS + (LAYOUTS.layouts + MARKED_TIMES * LAYOUTS.markedLayouts) * cappedMs);
  testInfo.setTimeout(testMs);
  return { layoutMs, expectMs: stepExpectMs(layoutMs, 15000), testMs };
}

/** The test's budget is the config's (quire#1494, keyword: layout work): none was made from the work or the runner's clock */
export function expectConfigBudget(testInfo) {
  expect(testInfo.timeout, 'the test\'s timeout is the config\'s: no budget grows with the work or the runner').toBe(testInfo.project.timeout);
}

/** Opening steps over their budget, judged as main judged them: notes are [what, the app's ms, Chrome's ms for the same DOM], and a step is
    over at more than three times Chrome's time and a second */
export function openWorkOver(notes) {
  return notes.filter(([, tookMs, baseMs]) => tookMs > 3 * baseMs + 1000).map(([what, tookMs, baseMs]) => `${what}: ${Math.round(tookMs)} ms against Chrome's ${Math.round(baseMs)} ms`);
}

/** Ends when the page has drawn a frame after the task it is in, an event: a click made then is not behind a layout (quire#1494, keyword:
    layout work) */
export async function pageAnswered(page) {
  await page.evaluate(() => new Promise(done => requestAnimationFrame(() => requestAnimationFrame(done))));
}

/**
 * Arms the page for its next click (quire#1494, keyword: open work): at the first frame after it that shows a page of the book (the reader's
 * document visible and its indicator saying the place in the chapter), the whole-chapter counts the reader had made (its data-counted,
 * quire#1450) are noted, beside the counts before the click. A chapter opens or is laid out again quickly when its first page needs no count of
 * the whole chapter (quire#1422, Moshe's rulings of 2026-12-12: "Chapters should open quickly, even if [we] haven't counted the pages", "user
 * responsiveness"): work counted, not a time, so a loaded runner, which makes every step later, changes nothing it judges.
 */
export async function countAtFirstPage(page) {
  await page.evaluate(() => {
    const counted = () => Number(document.getElementById('reader').getAttribute('data-counted'));
    const notes = { before: counted(), atFirstPage: null };
    window.quireFirstPageCounts = notes;
    document.addEventListener('click', () => {
      const frame = () => {
        const doc = document.querySelector('[role=document][aria-label=Page]');
        const place = document.getElementById('indicator-pages');
        if (doc && doc.checkVisibility() && place && /chapter$/.test(place.textContent.trim())) notes.atFirstPage = counted();
        else requestAnimationFrame(frame);
      };
      requestAnimationFrame(frame);
    }, { capture: true, once: true });
  });
}

/** The counts countAtFirstPage noted (before the click, at the first page) and the counts now, once the chapter was counted after the click
    (data-counted past the count before it): it waits for the first page's frame and for the count, both events */
export async function countsAtFirstPage(page) {
  await expect.poll(() => page.evaluate(() => window.quireFirstPageCounts.atFirstPage), { timeout: 0 }).not.toBeNull();
  await expect.poll(() => page.evaluate(() => Number(document.getElementById('reader').getAttribute('data-counted')) > window.quireFirstPageCounts.before), { timeout: 0 }).toBe(true);
  return page.evaluate(() => ({ ...window.quireFirstPageCounts, now: Number(document.getElementById('reader').getAttribute('data-counted')) }));
}

/** Opening steps over their work (quire#1494, keyword: open work): notes are [what, counts, the ticket that owes the step its order, if one
    does]. A step counts the chapter once, after its first page; a step a ticket owes (quire#1508: choosing an arrangement, and the opening of
    one long paragraph, count before it) counts it once, before its first page, until the ticket moves the count after it, when the line
    that names the ticket says so */
export function countedBeforeFirstPage(notes) {
  const over = [];
  for (const [what, counts, owed] of notes) {
    const beforeFirstPage = counts.atFirstPage - counts.before;
    const inAll = counts.now - counts.before;
    if (owed !== undefined) {
      if (beforeFirstPage !== 1 || inAll !== 1) over.push(`${what}: ${beforeFirstPage} whole-chapter counts before its first page and ${inAll} in all, where ${owed} has one before it`);
    } else if (beforeFirstPage !== 0 || inAll !== 1) {
      over.push(`${what}: ${beforeFirstPage} whole-chapter counts before its first page and ${inAll} in all`);
    }
  }
  return over;
}
