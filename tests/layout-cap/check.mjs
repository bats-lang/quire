// The layout cap of the e2e helpers (#600, LAYOUT_CAP_MS in e2e/helpers.js).
// Run with node: no browser, a fake page whose frame reads are given, and a
// fake test info. Checks that a reading of 3 s gives the uncapped timeouts and
// a reading of 60 s gives the timeouts of the cap, on every path a layout sets.
//
//   node tests/layout-cap/check.mjs

import assert from 'node:assert/strict';
import {
  LAYOUT_CAP_MS, layoutCapped, stepExpectMs, clickAllowanceMs, triesAllowanceMs,
} from '../../e2e/helpers.js';
import {
  layoutBudget, testBudgetMs, MARKED_TIMES, FIXED_MS, OPEN_TIMES, OPEN_ALLOWANCE_MS, SCRIPT_TIMES, REFERENCE_PARAGRAPHS, scriptAllowanceMs, openBudgetMs,
} from '../../e2e/layout-budget.js';

// bareFrameMs asks the page once per read, and the readings come in order
const pageReading = (...readings) => ({ evaluate: async () => readings.shift() });

// layoutBudget sets the test's timeout and attaches its figures
function testInfoAt(timeout) {
  const info = {
    timeout,
    attached: null,
    setTimeout(ms) { info.timeout = ms; },
    async attach(name, { body }) { info.attached = JSON.parse(body); },
  };
  return info;
}

assert.equal(LAYOUT_CAP_MS, 30000, 'the cap is 30 s (see the comment on it)');
assert.equal(layoutCapped(3000), 3000, 'a layout under the cap is not changed');
assert.equal(layoutCapped(60000), LAYOUT_CAP_MS, 'a layout over the cap is taken as the cap');

// the timeouts a layout sets, at 3 s (uncapped) and at 60 s (capped to 30 s)
assert.equal(stepExpectMs(3000), 20000, 'an assertion: 5 x 3 s + 5 s');
assert.equal(clickAllowanceMs(3000), 10000, 'a click: 3 x 3 s + 1 s');
assert.equal(triesAllowanceMs(3000), 29000, 'the tries: 20 s + 3 x 3 s');
assert.equal(stepExpectMs(60000), 155000, 'an assertion at the cap: 5 x 30 s + 5 s');
assert.equal(clickAllowanceMs(60000), 91000, 'a click at the cap: 3 x 30 s + 1 s');
assert.equal(triesAllowanceMs(60000), 110000, 'the tries at the cap: 20 s + 3 x 30 s');
assert.equal(stepExpectMs(60000), stepExpectMs(LAYOUT_CAP_MS));
assert.equal(clickAllowanceMs(60000), clickAllowanceMs(LAYOUT_CAP_MS));
assert.equal(triesAllowanceMs(60000), triesAllowanceMs(LAYOUT_CAP_MS));
// no layout: the config's 15 s, and the click and tries as before (2 s, 20 s)
assert.equal(stepExpectMs(0), 15000);
assert.equal(clickAllowanceMs(0), 2000);
assert.equal(triesAllowanceMs(0), 20000);

// layoutBudget: a reading of 3 s gives the uncapped test budget
{
  const info = testInfoAt(90000);
  const { layoutMs, expectMs } = await layoutBudget(pageReading(3000, 3000), info, Date.now(), { layouts: 30 });
  assert.equal(layoutMs, 3000);
  assert.equal(expectMs, 20000);
  assert.equal(info.attached.layoutCappedMs, 3000);
  assert.equal(info.timeout, info.attached.elapsedMs + FIXED_MS + 30 * 3000, 'the test: elapsed + 20 s + 30 layouts of 3 s');
}

// layoutBudget: a reading of 60 s gives the capped budgets
{
  const info = testInfoAt(90000);
  const { layoutMs, expectMs } = await layoutBudget(pageReading(60000, 60000), info, Date.now(), { layouts: 30 });
  assert.equal(layoutMs, 60000, 'the reading itself is kept, for the record');
  assert.equal(info.attached.layoutCappedMs, LAYOUT_CAP_MS);
  assert.equal(expectMs, 155000);
  assert.equal(info.timeout, info.attached.elapsedMs + FIXED_MS + 30 * LAYOUT_CAP_MS, 'the test: elapsed + 20 s + 30 layouts of 30 s');
}

// layoutBudget: the first read (warming up) is the larger, and is the one taken
{
  const info = testInfoAt(90000);
  const { layoutMs } = await layoutBudget(pageReading(3500, 1750), info, Date.now());
  assert.equal(layoutMs, 3500);
}

// quire#600, 2026-12-08: the failing run read a layout of 1846 ms after 6339 ms
// and then did 24 layouts of 2.3 to 3.2 s with marks (four rounds, 61 s) and
// 20 more besides; the test took 98.5 s and the first model gave it 90 s
{
  const info = testInfoAt(90000);
  const { layoutMs } = await layoutBudget(pageReading(1846, 1001), info, Date.now() - 6339, { layouts: 20, markedLayouts: 24 });
  assert.equal(layoutMs, 1846);
  assert.ok(info.timeout >= 98500, `a test that took 98.5 s is given ${info.timeout} ms`);
  const rounds = 24 * 3200; // the slowest layout measured, 24 times
  assert.ok(info.timeout >= info.attached.elapsedMs + rounds + 20 * 1846 + FIXED_MS, 'the rounds at 3.2 s a layout and the rest are inside it');
}
// the budget follows the layouts counted, at the reading and its marked cost
assert.equal(testBudgetMs({ currentMs: 0, elapsedMs: 1000, layoutMs: 2000, layouts: 10, markedLayouts: 5 }), 1000 + FIXED_MS + 10 * 2000 + 5 * MARKED_TIMES * 2000);
assert.equal(testBudgetMs({ currentMs: 90000, elapsedMs: 1000, layoutMs: 100, layouts: 10, markedLayouts: 5 }), 90000, 'never below the config');
assert.equal(testBudgetMs({ currentMs: 0, elapsedMs: 0, layoutMs: 60000, layouts: 1, markedLayouts: 0 }), FIXED_MS + LAYOUT_CAP_MS, 'a layout is taken as the cap bounds it');

// quire#1389, the merge group of #1377 (2026-12-09): the same test, replayed on
// a fake clock. The reading was 1143.5 ms, taken 7771 ms into the test while
// the other three workers had not yet begun their layouts of this spec; from
// then the layout cost 3.5 s (the long tasks of its page-timing: 3.4 to 4.5 s,
// the first arrangement of two columns 8.4 s) on the same four cores. The
// test was given 105529 ms and was at the second device when it ran out at
// 104.7 s. Each step ends where the runner's cost takes it, and the test's
// timeout, as it is then, must not be passed. Nothing sleeps and no layout is
// timed: the reading the fake page gives is the cost at the clock it is read.
{
  const READ_AT_MS = 7771, LOADED_MS = 3500, QUIET_MS = 1143.5;
  let clock = 0;
  const realNow = Date.now;
  Date.now = () => clock;
  try {
    const costNow = () => (clock <= READ_AT_MS + 2 * QUIET_MS ? QUIET_MS : LOADED_MS);
    const page = { evaluate: async () => { const cost = costNow(); clock += cost; return cost; } };
    const info = testInfoAt(90000);
    clock = READ_AT_MS;
    const budget = await layoutBudget(page, info, 0, { layouts: 20, markedLayouts: 24 });
    assert.equal(budget.layoutMs, QUIET_MS, 'the first reading is the quiet one');
    // what the spec does, in order, each layout at what the runner costs now,
    // and whether the spec calls follow before it: not before the first
    // arrangement (arrange runs right after layoutBudget), then before each
    // highlight round (highlightAll) and before the rest
    const steps = [
      ['the first arrangement of two columns', 1, 8400, false],
      ...[1, 2, 3, 4].map(round => [`highlight round ${round}`, 5, LOADED_MS, true]),
      ['the rest of the test', 20, LOADED_MS, true],
    ];
    let left = { layouts: 20, markedLayouts: 24 };
    for (const [name, layouts, cost, follows] of steps) {
      if (follows) await budget.follow(page, left);
      clock += layouts * cost;
      if (name.startsWith('highlight')) left = { ...left, markedLayouts: left.markedLayouts - 6 };
      assert.ok(clock <= info.timeout, `${name} ends at ${clock} ms, past the test's timeout of ${info.timeout} ms`);
    }
    clock += FIXED_MS;
    assert.ok(clock <= info.timeout, `the test ends at ${clock} ms, past its timeout of ${info.timeout} ms`);
  } finally {
    Date.now = realNow;
  }
}

console.log(`layout-cap: ok (cap ${LAYOUT_CAP_MS} ms)`);

// quire#1422 (keyword: open-reference), the merge group of #1246 (2026-12-10, run 48622329185): the opening of ten
// thousand paragraphs took 3625 ms against Chrome's 600 ms for the layout, the page's script 2.4 times slower than in
// the other renderers of the job. The measure was OPEN_TIMES x Chrome's time and a second: 2800 ms.
{
  const SHORT_PARAGRAPHS = 10000;
  assert.equal(OPEN_TIMES, 3);
  assert.equal(openBudgetMs(600), OPEN_TIMES * 600 + OPEN_ALLOWANCE_MS, 'the budget without a reference is the old one');
  assert.equal(openBudgetMs(600), 2800);
  assert.ok(3625 > openBudgetMs(600), 'the old budget was over');
  // the reference chapter in a page whose script is at the usual speed (500 ms against Chrome's 200 ms, as measured
  // 2026-12-12), and in the page of the failed run, whose script took 2.4 times as long (the layout the same)
  const usual = { referenceMs: 500, referenceBaseMs: 200 };
  const slow = { referenceMs: 200 + 2.4 * 300, referenceBaseMs: 200 };
  const allowance = (reference) => scriptAllowanceMs({ ...reference, paragraphs: SHORT_PARAGRAPHS });
  assert.equal(allowance(usual), SCRIPT_TIMES * (SHORT_PARAGRAPHS / REFERENCE_PARAGRAPHS) * 300, 'the script of the reference, scaled by the paragraphs');
  assert.ok(openBudgetMs(600, allowance(usual)) < 3625, 'a page whose script is at the usual speed: an opening of 3625 ms is over');
  assert.ok(openBudgetMs(600, allowance(usual)) >= 2700, 'and its budget is not tighter than 2.7 s, the old one being 2.8 s');
  assert.ok(openBudgetMs(600, allowance(slow)) >= 3625, 'a page whose script is 2.4 times slower, for the reference too: the same opening is within');
  assert.equal(scriptAllowanceMs({ referenceMs: 100, referenceBaseMs: 300, paragraphs: SHORT_PARAGRAPHS }), 0, 'a reference quicker than Chrome gives no negative allowance');
  assert.equal(scriptAllowanceMs({ referenceMs: 100, referenceBaseMs: 0, paragraphs: 1000, referenceParagraphs: 1000 }), SCRIPT_TIMES * 100, 'the reference given its own paragraphs');
}
