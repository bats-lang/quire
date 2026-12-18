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
// * the time is taken at its root: the giant text is three whole pieces and
//   part of a fourth (giant-text-highlights.spec.js), the most a step reads,
//   where it was five and a half, so the layouts the steps wait for lay out
//   no text that no step reads;
// * a helper that takes a layout's cost for its own tries (helpers.js) is given
//   the cap, so its waits too end on the page, within the test's timeout.

import { LAYOUT_CAP_MS } from './helpers.js';

/** The waits of a test on a long chapter in columns: none of its own (`expectMs` 0), the helpers' layout at the cap; the test's timeout is
    left as it is (`testMs`, for the record) */
export function layoutBudget(testInfo) {
  return { layoutMs: LAYOUT_CAP_MS, expectMs: 0, testMs: testInfo.timeout };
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
