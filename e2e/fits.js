// What every screen of the app must show at any window size or scale: nothing cut off,
// no toggle that looks the same on and off, no control under the banner and so on
// (layout.spec.js, display-size.spec.js)

import { expect } from './fixtures.js';
import { strayGrounds, cutOff, statesUnseen, insetsShort, peekAbove, sheetReach, offScale, rowIsTarget, looksActionable, toastClear, coveredByBanner, onOffPairs, textContrastShort, stateCueShort, labelsShown, labelInName, targetsShort, switchNotesShown, switchNotesMissing, evaluatedTogether } from './controls-shown.js';

/** Expects nothing cut off on the screen shown (controls-shown.js), no
    toggle whose state shows only in aria-pressed, no control nearer its
    container's edge than the spacing scale allows (#331), and nothing
    wider than the window, naming the screen when something is */
export async function fits(page, screen) {
  const wide = pageIn => pageIn.evaluate(() => document.documentElement.scrollWidth <= innerWidth);
  // one round trip to the page for all of them (controls-shown.js, keyword: fits-together)
  const [cut, states, banner, contrast, cue, pairs, labels, names, notesShown, notesMissing, grounds, targets, actionable, rows, toast, peek, reach, scale, insets, narrow] =
    await evaluatedTogether(page, [cutOff, statesUnseen, coveredByBanner, textContrastShort, stateCueShort, onOffPairs, labelsShown, labelInName,
      switchNotesShown, switchNotesMissing, strayGrounds, targetsShort, looksActionable, rowIsTarget, toastClear, peekAbove, sheetReach, offScale, insetsShort, wide]);
  expect(cut, `cut off on ${screen}`).toEqual([]);
  expect(states, `toggles on ${screen} that look the same on and off`).toEqual([]);
  expect(banner, `controls under the error banner on ${screen}`).toEqual([]);
  expect(contrast, `placeholders under 4.5:1 on ${screen}`).toEqual([]);
  expect(cue, `a chosen tab told apart by a tint alone on ${screen}`).toEqual([]);
  expect(pairs, `two-state settings on ${screen} that are not switches`).toEqual([]);
  expect(labels, `fields without a visible label on ${screen}`).toEqual([]);
  expect(names, `buttons whose name is not their words on ${screen}`).toEqual([]);
  expect(notesShown, `switches on ${screen} with a description line drawn under them`).toEqual([]);
  expect(notesMissing, `switches on ${screen} whose description is missing`).toEqual([]);
  expect(grounds, `text on a ground other than the one behind it on ${screen}`).toEqual([]);
  expect(targets, `touch targets under 48 px on ${screen}`).toEqual([]);
  expect(actionable, `chevron rows not drawn as controls on ${screen}`).toEqual([]);
  expect(rows, `rows that open a screen whose button is not the whole row on ${screen}`).toEqual([]);
  expect(toast, `controls under a toast on ${screen}`).toEqual([]);
  expect(peek, `sheets covering more than 60% of the window on ${screen}`).toEqual([]);
  expect(reach, `controls of a sheet that cannot be scrolled into reach on ${screen}`).toEqual([]);
  expect(scale, `gaps and tab paddings off the spacing scale on ${screen}`).toEqual([]);
  expect(insets, `controls nearer their container's edge than the spacing scale's least inset on ${screen}`).toEqual([]);
  expect(narrow, `${screen} is wider than the window`).toBe(true);
}
