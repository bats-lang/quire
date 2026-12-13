import { spawn } from 'node:child_process';

/**
 * A wait for an event that is limited by the test's own budget alone, and says what it waited for and in what state when that budget is about to end
 * (quire#1445, keyword: budget wait). Playwright ends a test that runs out of its budget with "Test timeout of N ms exceeded" and nothing else, so a
 * wait with no limit of its own would end with no diagnosis; this one fails a little before the budget does, with the reason and the state.
 */

/** How long before the test's budget a wait gives up: the time its diagnosis needs to be written and the test's teardown to start. */
export const BUDGET_MARGIN_MS = 3000;

const began = new WeakMap();

/**
 * Notes when the test began (Date.now() scale), once, and answers it. Playwright's TestInfo has no start time (`duration` is 0 until the test ends), so the
 * first call is the start: the auto fixture of fixtures.js makes it before any step of the test, and a later call answers the same time.
 */
export const testBegan = (testInfo) => {
  if (!began.has(testInfo)) began.set(testInfo, Date.now());
  return began.get(testInfo);
};

/** The time (Date.now() scale) at which the test's budget ends, less the margin; it follows `test.setTimeout`, which a test may call after it began. */
export const budgetEnd = (testInfo) => testBegan(testInfo) + testInfo.timeout - BUDGET_MARGIN_MS;

/**
 * Waits until `ready()` gives a value other than undefined, woken by `subscribe(wake)` (an event: a file written, a capture ended; it returns the function
 * that unsubscribes). With no `ms` the only limit is the test's budget: the wait fails a little before it, with `what` and `describe()` (the state then), so a
 * wait that never ends is told and not left as Playwright's "Test timeout". A test of a limit passes `ms`, and the wait fails with `what within ms ms` when that
 * passes first. This is the one wait of the recorder's specs: the stall watch's `waitFor` (stall-capture.js) calls it.
 */
export async function untilEvent(testInfo, { ready, subscribe, what, describe = () => '', ms }) {
  const deadline = ms === undefined ? Infinity : Date.now() + ms;
  let wake = () => {};
  const unsubscribe = subscribe(() => wake());
  try {
    for (;;) {
      const value = ready();
      if (value !== undefined) return value;
      if (Date.now() >= deadline) throw new Error(`${what} within ${ms} ms`);
      const budget = budgetEnd(testInfo);
      if (Date.now() >= budget) throw new Error(`${what}: the test's budget of ${testInfo.timeout} ms is nearly over; state: ${describe()}`);
      let limit;
      const over = new Promise((resolve) => { limit = setTimeout(resolve, Math.max(Math.min(deadline, budget) - Date.now(), 0)); });
      const woken = new Promise((resolve) => { wake = resolve; });
      await Promise.race([woken, over]);
      clearTimeout(limit);
    }
  } finally { unsubscribe(); }
}

/**
 * Runs a child that ends by itself and answers when it has: its exit status, its output as text and the error that kept it from starting, if any. The exit is
 * the event, so it is a wait of `untilEvent` (quire#1445): the test's own budget is the only limit, and a child still running a little before it fails the wait
 * with the command and what it had written so far (and is killed), instead of Playwright's "Test timeout" with no step. `testInfo` is the test's.
 */
export async function ended(testInfo, command, args, options = {}) {
  const child = spawn(command, args, { ...options, stdio: ['ignore', 'pipe', 'pipe'] });
  let stdout = '';
  let stderr = '';
  let outcome;
  let wake = () => {};
  child.stdout.setEncoding('utf8').on('data', (piece) => { stdout += piece; });
  child.stderr.setEncoding('utf8').on('data', (piece) => { stderr += piece; });
  child.on('error', (error) => { outcome = { status: null, stdout, stderr, error }; wake(); });
  child.on('close', (status, signal) => { outcome = { status, signal, stdout, stderr }; wake(); });
  const tail = (text) => JSON.stringify(text.slice(-300));
  try {
    return await untilEvent(testInfo, {
      ready: () => outcome,
      subscribe: (woken) => { wake = woken; return () => { wake = () => {}; }; },
      what: `the child ${command} ${args.map(String).join(' ').slice(0, 120)} did not end`,
      describe: () => `pid ${child.pid}, stdout so far ${tail(stdout)}, stderr so far ${tail(stderr)}`,
    });
  } finally {
    if (!outcome) child.kill('SIGKILL');
  }
}
