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
import { layoutBudget } from '../../e2e/layout-budget.js';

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

// layoutBudget (quire#1494, keyword: layout work): a step's wait has no limit of its own and the test's timeout is left as the
// config set it, whatever the work the test counts; nothing is read of the page or of the clock, so a clock that throws when
// read leaves it as it is
{
  const realNow = Date.now;
  Date.now = () => { throw new Error('the layout budget read the clock'); };
  try {
    const info = testInfoAt(90000);
    const budget = layoutBudget(info);
    const { expectMs, testMs } = budget;
    assert.equal('layoutMs' in budget, false, 'no helper is given a layout to size its waits from (quire#1510)');
    assert.equal(expectMs, 0, 'a step waits for its state with the test\'s timeout as its only limit');
    assert.equal(testMs, 90000, 'the test\'s timeout is the config\'s');
    assert.equal(info.timeout, 90000, 'and is not set');
  } finally {
    Date.now = realNow;
  }
}

console.log(`layout-cap: ok (cap ${LAYOUT_CAP_MS} ms)`);
