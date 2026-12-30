// The giant-text tests wait on the page: a step's wait ends when the page is in its state, the test's timeout its only limit (keyword: layout work)

import { expect } from '@playwright/test';
/** Arms the page's next click: the whole-chapter counts are noted before it and at its first page's frame (keyword: open work) */
export async function countAtFirstPage(page) {
  await page.evaluate(() => {
    const counted = () => Number(document.getElementById('reader').getAttribute('data-counted'));
    const notes = { before: counted(), atFirstPage: null, firstPageAt: null, countedAt: null };
    window.quireFirstPageCounts = notes;
    document.addEventListener('click', () => {
      // the counts as the click comes: a face's count while the step was set up is not the step's (keyword: open work)
      notes.before = counted();
      // when the chapter was first counted whole after the click, to print and never to judge (keyword: open work)
      const watch = new MutationObserver(() => {
        if (counted() <= notes.before) return;
        notes.countedAt = performance.now();
        watch.disconnect();
      });
      watch.observe(document.getElementById('reader'), { attributes: true, attributeFilter: ['data-counted'] });
      const frame = () => {
        const doc = document.querySelector('[role=document][aria-label=Page]');
        const place = document.getElementById('indicator-pages');
        if (doc && doc.checkVisibility() && place && /chapter$/.test(place.textContent.trim())) {
          notes.atFirstPage = counted();
          notes.firstPageAt = performance.now();
        } else requestAnimationFrame(frame);
      };
      requestAnimationFrame(frame);
    }, { capture: true, once: true });
  });
}

/** The counts countAtFirstPage noted and the counts once the chapter was counted after the click (keyword: open work) */
export async function countsAtFirstPage(page) {
  await expect.poll(() => page.evaluate(() => window.quireFirstPageCounts.atFirstPage), { timeout: 0 }).not.toBeNull();
  await expect.poll(() => page.evaluate(() => Number(document.getElementById('reader').getAttribute('data-counted')) > window.quireFirstPageCounts.before), { timeout: 0 }).toBe(true);
  return page.evaluate(() => ({ ...window.quireFirstPageCounts, now: Number(document.getElementById('reader').getAttribute('data-counted')) }));
}

/** Opening steps over their work: each counts the chapter once, after its first page (keyword: open work) */
export function countedBeforeFirstPage(notes) {
  const over = [];
  for (const [what, counts] of notes) {
    const beforeFirstPage = counts.atFirstPage - counts.before;
    const inAll = counts.now - counts.before;
    if (beforeFirstPage !== 0 || inAll !== 1) over.push(`${what}: ${beforeFirstPage} whole-chapter counts before its first page and ${inAll} in all`);
  }
  return over;
}
