// The time a test that works on a long chapter in columns may take is the
// layout's, not a fixed number (#600). Chrome lays the columns of a text of
// 64 KiB or more out as one task after each change of the page (#423, #522),
// and a step that follows it (a search, a selection, a click) is answered when
// that task has ended. On a runner that is twice as slow the task is twice as
// long, the step is, and so the test: a fixed 15 s for an assertion and 90 s
// for the test fail a test that is correct (the failing run of #600 took 71 s
// where the same test took 24 s on a normal runner).
//
// The measure is `bareFrameMs`, Chrome's own time to lay out and draw a copy
// of the page's DOM here and now, so a slow runner is slow in it as in the
// page. It is read as the test begins, before it has made a mark, and again
// at each `follow` (below), and a layout once marks exist costs more than the
// reading taken before them (#600, 2026-12-08): the failing run read
// 1.85 s, and its 24 layouts in the four highlight rounds took 2.3 to 3.2 s
// each (61 s for the rounds; the 83 s the first model gave the whole test was
// below its 90 s floor, and the test needed 98.5 s). So the budget is made
// from the layouts the test will do: each one a step of the test is answered
// after, counted by the test (`markedLayouts` where marks exist, `layouts`
// before them), at the cost the reading gives, the marked ones MARKED_TIMES
// as much (3.2 / 1.85 = 1.7, given 2). One reading at the start did not hold
// either (#1389: the load of the runner grew after it), so the test reads the
// layout again where its state changes. Nothing is read of the machine's
// speed but the layout itself, and nothing waits for a time to pass.
//
// The time Playwright takes after a failed test (the 37.9 s of After Hooks,
// the stall capture's flight dump and browser trace) is not in the budget:
// it runs after the test's timeout, and a test that passes writes none.

import { bareFrameMs, layoutCapped, stepExpectMs } from './helpers.js';

/** What a layout costs once marks exist, in times what the reading gives:
    measured 3.2 s against a reading of 1.85 s (1.7), given 2 */
export const MARKED_TIMES = 2;
/** What the test does that is no layout (file work, the backup, timers) */
export const FIXED_MS = 20000;

/** The timeout of a test that has run `elapsedMs`, reads a layout of
    `layoutMs` and will do `layouts` layouts at that cost and `markedLayouts`
    where marks exist: never less than `currentMs` (the config's) */
export function testBudgetMs({ currentMs, elapsedMs, layoutMs, layouts, markedLayouts }) {
  const cappedMs = layoutCapped(layoutMs);
  return Math.max(currentMs, elapsedMs + FIXED_MS + layouts * cappedMs + markedLayouts * MARKED_TIMES * cappedMs);
}

/** Measures the layout the page is in and makes the test's budgets from it:
    the test's timeout (set here and again at each `follow`, never lowered)
    and the timeout of an assertion that follows a layout. Notes what was
    measured in the test's attachments, so a failure shows the layout it was
    given.
    `layouts` and `markedLayouts` are what the test counts it will do (see
    above). `startedAt` is `Date.now()` taken as the test began: Playwright's timeout
    counts from there, so what has run already is part of it.

    One reading is a prediction, and the load of the runner changes while the
    test runs (#1389: four workers run this spec's tests side by side, the
    reading of 1.14 s was taken before the other three had begun their
    layouts, and the layouts that followed took 3.5 s on the same four cores).
    So the budget is made again where the test says its state changed:
    `follow(page, { layouts, markedLayouts })` reads the layout as it is now,
    in the arrangement and with the marks the page has now, and sets the
    budgets for what is left to do (the counts are the ones left). The layout
    taken is the largest read so far, so a budget only grows. */
export async function layoutBudget(page, testInfo, startedAt, { floorExpectMs = 15000, layouts = 0, markedLayouts = 0, now = Date.now } = {}) {
  const budget = { layoutMs: 0, expectMs: floorExpectMs, testMs: testInfo.timeout };
  const readings = [];
  async function follow(pageNow, left, reads) {
    for (let read = 0; read < reads; read++) readings.push(await bareFrameMs(pageNow)); // the first read includes warming up: the larger is taken
    const layoutMs = Math.max(budget.layoutMs, ...readings.slice(-reads));
    // the budgets take the layout as LAYOUT_CAP_MS bounds it (helpers.js), so a
    // reading of a minute gives the timeouts of 30 s, not of a minute
    const cappedMs = layoutCapped(layoutMs);
    const elapsedMs = now() - startedAt;
    const expectMs = stepExpectMs(layoutMs, floorExpectMs);
    const testMs = testBudgetMs({ currentMs: testInfo.timeout, elapsedMs, layoutMs, layouts: left.layouts, markedLayouts: left.markedLayouts });
    testInfo.setTimeout(testMs);
    Object.assign(budget, { layoutMs, expectMs, testMs });
    await testInfo.attach(`layout-budget-${readings.length}.json`, {
      body: JSON.stringify({ readingsMs: [...readings], layoutMs, layoutCappedMs: cappedMs, expectMs, testMs, elapsedMs, left }, null, 2),
      contentType: 'application/json',
    });
    return budget;
  }
  await follow(page, { layouts, markedLayouts }, 2);
  budget.follow = (pageNow, left) => follow(pageNow, { layouts: left.layouts ?? 0, markedLayouts: left.markedLayouts ?? 0 }, 1);
  return budget;
}

/** Opening steps over their budget (quire#1494, keyword: open work): notes are [what, the app's ms, Chrome's ms for the same DOM, the layouts the
    reader made of the inputs it holds], judged as main judged them: the app's time at most OPEN_TIMES Chrome's and OPEN_ALLOWANCE_MS more */
export const OPEN_TIMES = 3;
export const OPEN_ALLOWANCE_MS = 1000;
export function openWorkOver(notes) {
  return notes.filter(([, tookMs, baseMs]) => tookMs > OPEN_TIMES * baseMs + OPEN_ALLOWANCE_MS).map(([what, tookMs, baseMs]) => `${what}: ${Math.round(tookMs)} ms against Chrome's ${Math.round(baseMs)} ms`);
}
