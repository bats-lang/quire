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
import { layoutBudget, testBudgetMs, MARKED_TIMES, FIXED_MS } from '../../e2e/layout-budget.js';

// layoutBudget sets the test's timeout and reads nothing else (quire#1494, keyword: layout work)
function testInfoAt(timeout) {
  const info = { timeout, setTimeout(ms) { info.timeout = ms; } };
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

// layoutBudget (quire#1494): the budget is the layouts counted, each at the cap, and a step's wait has no limit of its own;
// nothing is read of the page or of the clock, so a clock that throws when read and no page leave the budget as it is
{
  const realNow = Date.now;
  Date.now = () => { throw new Error('the layout budget read the clock'); };
  try {
    const info = testInfoAt(90000);
    const { layoutMs, expectMs, testMs } = layoutBudget(info, { layouts: 30 });
    assert.equal(layoutMs, LAYOUT_CAP_MS, 'the helpers that take a layout are given the cap');
    assert.equal(expectMs, 0, 'a step waits for its state with the test\'s budget as its only limit');
    assert.equal(testMs, FIXED_MS + 30 * LAYOUT_CAP_MS, 'the test: 20 s + 30 layouts at the cap');
    assert.equal(info.timeout, testMs, 'set as the test\'s timeout');
  } finally {
    Date.now = realNow;
  }
}

// never below the config's budget
{
  const info = testInfoAt(90000);
  assert.equal(layoutBudget(info).testMs, 90000);
}

// the budget follows the layouts counted, at the cap and the marked ones MARKED_TIMES as much
assert.equal(testBudgetMs({ currentMs: 0, layouts: 10, markedLayouts: 5 }), FIXED_MS + 10 * LAYOUT_CAP_MS + 5 * MARKED_TIMES * LAYOUT_CAP_MS);
assert.equal(testBudgetMs({ currentMs: 5000000, layouts: 1, markedLayouts: 0 }), 5000000, 'never below the config');

// quire#600, 2026-12-08: the failing run read a layout of 1846 ms after 6339 ms and then did 24 layouts of 2.3 to 3.2 s with
// marks (four rounds, 61 s) and 20 more besides; the test took 98.5 s and the first model gave it 90 s. quire#1389, the merge
// group of #1377 (2026-12-09): a reading of 1143.5 ms, then layouts of 3.5 s, the first arrangement of two columns 8.4 s, and
// the test ran out at 104.7 s of its 105529 ms. The counted budget holds both runs, whatever the runner read on the way
{
  const info = testInfoAt(90000);
  layoutBudget(info, { layouts: 20, markedLayouts: 24 });
  assert.ok(info.timeout >= 98500, `a test that took 98.5 s is given ${info.timeout} ms`);
  assert.ok(info.timeout >= 6339 + 24 * 3200 + 20 * 1846 + FIXED_MS, 'quire#600: the rounds at 3.2 s a layout and the rest are inside it');
  const replayed = 7771 + 3 * 1143.5 + 8400 + 4 * 5 * 3500 + 20 * 3500 + FIXED_MS;
  assert.ok(replayed <= info.timeout, `quire#1389: the replay ends at ${replayed} ms, past the test's timeout of ${info.timeout} ms`);
}

console.log(`layout-cap: ok (cap ${LAYOUT_CAP_MS} ms)`);
