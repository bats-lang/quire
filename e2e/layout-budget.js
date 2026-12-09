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
// page. It is read once, before the test has made a mark, and a layout once
// marks exist costs more than it (#600, 2026-12-08): the failing run read
// 1.85 s, and its 24 layouts in the four highlight rounds took 2.3 to 3.2 s
// each (61 s for the rounds; the 83 s the first model gave the whole test was
// below its 90 s floor, and the test needed 98.5 s). So the budget is made
// from the layouts the test will do: each one a step of the test is answered
// after, counted by the test (`markedLayouts` where marks exist, `layouts`
// before them), at the cost the reading gives, the marked ones MARKED_TIMES
// as much (3.2 / 1.85 = 1.7, given 2). Nothing is read of the machine's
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
    the test's timeout (set once, never lowered) and the timeout of an
    assertion that follows a layout. Notes what was measured in the test's
    attachments, so a failure shows the layout it was given.
    `layouts` and `markedLayouts` are what the test counts it will do (see
    above). `startedAt` is `Date.now()` taken as the test began: Playwright's timeout
    counts from there, so what has run already is part of it. */
export async function layoutBudget(page, testInfo, startedAt, { floorExpectMs = 15000, layouts = 0, markedLayouts = 0 } = {}) {
  const first = await bareFrameMs(page); // the first read includes warming up: the larger
  const warm = await bareFrameMs(page);
  const layoutMs = Math.max(first, warm);
  // the budgets take the layout as LAYOUT_CAP_MS bounds it (helpers.js), so a
  // reading of a minute gives the timeouts of 30 s, not of a minute
  const cappedMs = layoutCapped(layoutMs);
  const elapsedMs = Date.now() - startedAt;
  const expectMs = stepExpectMs(layoutMs, floorExpectMs);
  const testMs = testBudgetMs({ currentMs: testInfo.timeout, elapsedMs, layoutMs, layouts, markedLayouts });
  testInfo.setTimeout(testMs);
  await testInfo.attach('layout-budget.json', {
    body: JSON.stringify({ firstFrameMs: first, warmFrameMs: warm, layoutMs, layoutCappedMs: cappedMs, expectMs, testMs, elapsedMs }, null, 2),
    contentType: 'application/json',
  });
  return { layoutMs, expectMs, testMs };
}
