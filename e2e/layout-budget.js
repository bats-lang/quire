// The budget of a test that works on a long chapter in columns is the work it
// counts, not a time (quire#1494, keyword: layout work; #600 before it). Chrome
// lays the columns of a text of 64 KiB or more out as one task after each
// change of the page (#423, #522), and a step that follows it (a search, a
// selection, a click) is answered when that task has ended, so on a loaded
// runner every step is later. The budget was made from the layout read here
// and the time elapsed since the test began (#600, #1389): a runner that read
// fast and then slowed, or that was slow before the reading, failed a correct
// test. Now nothing is read of the machine or of the clock:
//
// * a step's wait ends when the page is in the state it waits for, with no
//   limit of its own (`expectMs` 0): the test's budget is its only limit, as
//   for every wait of budget-wait.js (quire#1445);
// * the test's budget is the layouts the test counts (`layouts`, and
//   `markedLayouts` once marks exist, each MARKED_TIMES as much: 3.2 s against
//   1.85 s measured, given 2), each at LAYOUT_CAP_MS (helpers.js), the most the
//   reading could give before, and FIXED_MS for what is no layout. It is the
//   ceiling of the budget the reading made, so no budget is longer than one
//   the old reading could make; a hang is told by the stall watch's capture
//   when the page stops answering (stall-capture.js), and by this budget when
//   a state never comes.
//
// The time Playwright takes after a failed test (After Hooks, the stall
// capture's flight dump and browser trace) is not in the budget: it runs after
// the test's timeout, and a test that passes writes none.

import { LAYOUT_CAP_MS } from './helpers.js';

/** What a layout costs once marks exist, in times one before them:
    measured 3.2 s against 1.85 s (1.7), given 2 */
export const MARKED_TIMES = 2;
/** What the test does that is no layout (file work, the backup, timers) */
export const FIXED_MS = 20000;

/** The timeout of a test that will do `layouts` layouts and `markedLayouts`
    where marks exist, each at the cap: never less than `currentMs` (the config's) */
export function testBudgetMs({ currentMs, layouts, markedLayouts }) {
  return Math.max(currentMs, FIXED_MS + layouts * LAYOUT_CAP_MS + markedLayouts * MARKED_TIMES * LAYOUT_CAP_MS);
}

/** The test's budget from the layouts it counts, set as its timeout, and the
    limit of a step's wait (none: 0). `layoutMs` is the cap, for the helpers
    that take the layout's cost (helpers.js). */
export function layoutBudget(testInfo, { layouts = 0, markedLayouts = 0 } = {}) {
  const testMs = testBudgetMs({ currentMs: testInfo.timeout, layouts, markedLayouts });
  testInfo.setTimeout(testMs);
  return { layoutMs: LAYOUT_CAP_MS, expectMs: 0, testMs };
}

/** The layouts the reader made of the inputs it holds (its data-layouts, quire#1326): 1 when the chapter shown was laid out once for them */
export async function layoutsHeld(page) {
  return Number(await page.locator('#reader').getAttribute('data-layouts'));
}

/** Opening steps over their budget (quire#1494, keyword: open work): notes are [what, the app's ms, Chrome's ms for the same DOM, the layouts the
    reader made of the inputs it holds]. A step is judged by its work, the layouts, and each lays the chapter out once; the times are only printed
    (a loaded runner makes both later, and a chapter that opens quickly is one laid out once, not one timed) */
export function openWorkOver(notes) {
  return notes.filter(([, , , layouts]) => layouts !== 1).map(([what, , , layouts]) => `${what}: the chapter laid out ${layouts} times for the inputs held`);
}
