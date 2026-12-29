// Review with as many words as the store holds (quire#1597, keyword: vocabulary): the page answers input while the words are still being read for
// a card, and the card is the word due the longest, wherever the store has it. The schedule and the card are in vocabulary.spec.js.

import { test, expect } from './fixtures.js';
import { start, dialog } from './helpers.js';
import {
  wordsScreen, reviewScreen, openWords, wordsBackup, restoreWords, wordsHeld, wordsDue, WORDS_DRAWN, holdSteps, letOneStepGo, readingRests,
} from './words-kept.js';

const heldSteps = page => page.evaluate(() => window.heldSteps.length);

/** Lets the reading for Review's card go a step at a time until it is done, and says how many tasks it took */
async function readInSteps(page, slow) {
  let tasks = 1;
  for (; await readingRests(page, '#review-progress', slow) === 'held'; tasks++) await letOneStepGo(page);
  return tasks;
}

// held, not timed: the words are read in steps, and each step after the first waits until the test lets it go
test('Review answers input while its words are still being read, no step of it reading more words than the Words screen draws', async ({ page }) => {
  test.setTimeout(600000);
  const errors = await start(page);
  const slow = expect.configure({ timeout: 200000 });
  const count = 10000;
  const overdue = i => (i * 7) % count; // 7 shares no factor with count: each word due at a minute of its own, in an order the store does not have
  const [longest, second] = Array.from({ length: count }, (_, i) => i).sort((one, other) => overdue(other) - overdue(one));
  await restoreWords(page, wordsBackup(count, 'due', () => 0, overdue), slow);
  await expect(() => wordsHeld(page, count)).toPass({ timeout: 400000, intervals: [20000] });
  await openWords(page);
  await expect(wordsScreen(page).getByRole('status')).toHaveText(wordsDue(count), { timeout: 180000 });
  await holdSteps(page);
  const review = reviewScreen(page);
  const status = review.getByRole('status');
  const button = name => review.getByRole('button', { name, exact: true });
  const openReview = () => wordsScreen(page).getByRole('button', { name: 'Review', exact: true }).click();

  await openReview();
  expect(await readingRests(page, '#review-progress', slow), 'the first task of Review has not read every word').toBe('held');
  await expect(status).toHaveText('Reading your words.');
  for (const name of ['Show definition', 'Got it', 'Forgot']) await expect(button(name)).toBeHidden();
  await button('Back').click();
  await expect(review).toBeHidden();
  await expect(wordsScreen(page)).toBeVisible();

  // opened again: the reading left behind stops at its next step, and the list's (Back drew it again) and the new one go on
  await openReview();
  await slow.poll(() => heldSteps(page), { message: 'the reading left behind, the list and the new reading each wait at a step' }).toBe(3);
  await letOneStepGo(page);
  await slow.poll(() => heldSteps(page), { message: 'the list and the new reading each wait at their next step' }).toBe(2);
  expect(1 + await readInSteps(page, slow), 'the tasks the words were read in').toBeGreaterThanOrEqual(Math.ceil(count / WORDS_DRAWN));
  await expect(status).toHaveText(`${count} words are due`);
  await expect(review.locator('.mk')).toHaveText(`due${longest}`);

  // answered: the next card is read for in steps too, with no button for the card that is gone
  await button('Show definition').click();
  await expect(dialog(page, 'Dictionary')).toBeVisible();
  await page.keyboard.press('Escape');
  await button('Got it').click();
  await slow.poll(() => heldSteps(page), { message: 'the reading for the next card waits at a step' }).toBeGreaterThan(0);
  for (const name of ['Show definition', 'Got it', 'Forgot']) await expect(button(name)).toBeHidden();
  await page.evaluate(() => window.letStepsGo());
  await slow(status).toHaveText(`${count - 1} words are due`);
  await expect(review.locator('.mk')).toHaveText(`due${second}`);
  await expect(button('Show definition')).toBeVisible();
  expect(errors).toEqual([]);
});
