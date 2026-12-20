import { expect } from '@playwright/test';

/** The judgements of event order (quire#1494, keyword: event-order), apart from budget-wait.js, which the static job loads with no node_modules. */

/** A step must settle while `hold.promise` is pending, then the hold is let go; no clock is read (keyword: event-order) */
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

/** Readings of one clock around a step, each not before the one before it (keyword: event-order) */
export function readsInOrder(message, readings) {
  expect(readings, message).toEqual([...readings].sort((earlier, later) => earlier - later));
}
