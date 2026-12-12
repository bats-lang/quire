/**
 * A wait for an event that is limited by the test's own budget alone, and says what it waited for and in what state when that budget is about to end
 * (quire#1445, keyword: budget wait). Playwright ends a test that runs out of its budget with "Test timeout of N ms exceeded" and nothing else, so a
 * wait with no limit of its own would end with no diagnosis; this one fails a little before the budget does, with the reason and the state.
 */

/** How long before the test's budget a wait gives up: the time its diagnosis needs to be written and the test's teardown to start. */
export const BUDGET_MARGIN_MS = 3000;

/** The time (Date.now() scale) at which the test's budget ends, less the margin; it follows `test.setTimeout`, which a test may call after it began. */
export const budgetEnd = (testInfo) => testInfo.startTime.getTime() + testInfo.timeout - BUDGET_MARGIN_MS;

/**
 * Waits until `ready()` gives a value other than undefined, woken by `subscribe(wake)` (an event: a file written, a capture ended; it returns the function
 * that unsubscribes). Fails at the end of the test's budget with `what` and `describe()` (the state then).
 */
export async function untilEvent(testInfo, { ready, subscribe, what, describe = () => '' }) {
  let wake = () => {};
  let woken = Promise.resolve();
  const unsubscribe = subscribe(() => wake());
  try {
    for (;;) {
      const value = ready();
      if (value !== undefined) return value;
      const left = budgetEnd(testInfo) - Date.now();
      if (left <= 0) throw new Error(`${what}: the test's budget of ${testInfo.timeout} ms is nearly over; state: ${describe()}`);
      let limit;
      const over = new Promise((resolve) => { limit = setTimeout(resolve, left); });
      woken = new Promise((resolve) => { wake = resolve; });
      await Promise.race([woken, over]);
      clearTimeout(limit);
    }
  } finally { unsubscribe(); }
}
