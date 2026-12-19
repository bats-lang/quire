import { expect } from '@playwright/test';

/** The judgements of event order (quire#1494, keyword: event-order), apart from budget-wait.js, which the static job loads with no node_modules. */

/**
 * A step and the thing the test holds open that it must not wait for (quire#1494, keyword: event-order): `hold` is `{ promise, release }` (a capture
 * still running, a page in a loop, Contents made inaccessible, a nested case's `go` not made). The step must settle while `hold.promise` is still
 * pending; then the hold is let go. A step that waited for what is held would never settle, and ends at the test's timeout, the config's: no bound
 * of the site's own. No clock is read, so a loaded runner, which makes every step later, changes nothing it judges.
 */
export async function whileHeld(message, step, hold) {
  let letGo = false;
  Promise.resolve(hold.promise).then(() => { letGo = true; }, () => { letGo = true; });
  try {
    const value = await step();
    expect(letGo, `${message}: it ended only once what it must not wait for was let go`).toBe(false);
    return value;
  } finally {
    await hold.release();
  }
}

/** Readings of the one clock around a step (quire#1494, keyword: event-order): each not before the one before it, however far apart a loaded runner
    reads them */
export function readsInOrder(message, readings) {
  expect(readings, message).toEqual([...readings].sort((earlier, later) => earlier - later));
}
