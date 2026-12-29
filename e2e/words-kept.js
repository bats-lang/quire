// The words kept, for the specs that keep many of them (keyword: vocabulary): their two screens, a backup file of as many as a test needs,
// and the steps they are read in, held.

import { expect } from './fixtures.js';
import { dialog, libraryMenu, menuItem, rawFile, librarySettings, settingsScreen, exportedBackup, restoreInput } from './helpers.js';

export const wordsScreen = page => dialog(page, 'Words');
export const reviewScreen = page => dialog(page, 'Review');

export async function openWords(page) {
  await libraryMenu(page);
  await menuItem(page, 'Words').click();
  await expect(wordsScreen(page)).toBeVisible();
}

export async function closeWords(page) {
  await wordsScreen(page).getByRole('button', { name: 'Back' }).click();
  await expect(wordsScreen(page)).toBeHidden();
}

export const STAMP = 1780000020000;
export const STAMP_MINUTE = STAMP / 60000;

/** A backup file holding count words named name0.. (their ids are 1.. in 14 hex digits), all due, each with a short sentence, word i last
    looked up `after(i)` minutes past the stamp and due `overdue(i)` minutes before it */
export const wordsBackup = (count, name, after = () => 0, overdue = () => 0) => JSON.stringify({
  quire: 1,
  words: Array.from({ length: count }, (_, i) => ({
    id: (i + 1).toString(16).padStart(14, '0'), word: `${name}${i}`, language: 'en', sentence: `A sentence with ${name}${i} in it.`,
    lookups: 1, mastered: 0, streak: 0, due: STAMP_MINUTE - overdue(i), first: STAMP_MINUTE, last: STAMP_MINUTE + after(i), modified: STAMP, deleted: 0,
    chapter: 0, node: 0, offset: 0,
  })),
});

/** Restores the words of a backup file and returns to the library; `slow` is the test's `expect` with the limit it allows the restored dialog */
export async function restoreWords(page, json, slow) {
  await librarySettings(page);
  await restoreInput(page).setInputFiles(rawFile('quire-backup.json', json));
  await slow(dialog(page, 'Backup restored')).toBeVisible();
  await dialog(page, 'Backup restored').getByRole('button', { name: 'Done' }).click();
  await page.keyboard.press('Escape');
  await expect(settingsScreen(page)).toBeHidden();
}

/** Checks that the store holds count words, through a backup: the restore puts them into the store after it has reported, and the store is
    read through a backup, not through the Words screen, which opened over and over holds the store's updates back (quire#565, keyword: vocabulary).
    The test repeats it with `toPass`, and opens the Words screen once the store holds them */
export async function wordsHeld(page, count) {
  await librarySettings(page);
  const held = JSON.parse(await exportedBackup(page)).words.length;
  await page.keyboard.press('Escape');
  await expect(settingsScreen(page)).toBeHidden();
  expect(held).toBe(count);
}

/** What the Words screen says of count words, all due */
export const wordsDue = (count) => `${count} due, ${count} learning, 0 mastered`;

/** The most words one task of the page reads: no more than the Words screen draws */
export const WORDS_DRAWN = 500;

/** Holds the steps the words are read in, for the Words screen and for Review: each step after the first waits for a timer of no delay
    (_list_steps and _review_steps of src/words.bats) */
export async function holdSteps(page) {
  await page.evaluate(() => {
    const set = window.setTimeout;
    window.heldSteps = [];
    window.setTimeout = function (callback, delay, ...given) {
      if (delay === 0) { window.heldSteps.push(() => callback(...given)); return 0; }
      return set.call(window, callback, delay, ...given);
    };
    window.letStepsGo = () => {
      window.setTimeout = set;
      for (const step of window.heldSteps.splice(0)) step();
    };
  });
}

/** Lets each step held now go, and no step after it */
export const letOneStepGo = page => page.evaluate(() => { for (const step of window.heldSteps.splice(0)) step(); });

/** Where the reading for a screen rests: 'held' at a step, or 'done', its status line (#words-status, #review-progress) saying how many words are due;
    `slow` is the test's `expect` with the limit it allows a reading */
export async function readingRests(page, status, slow) {
  const at = () => page.evaluate(line => (/ due\b/.test(document.querySelector(line).textContent) ? 'done' : window.heldSteps.length > 0 ? 'held' : 'reading'), status);
  await slow.poll(at, { message: 'the reading waits at a step or is done' }).not.toBe('reading');
  return at();
}
