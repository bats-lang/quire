import { expect } from './fixtures.js';

// A step's work from its first `event`: the paragraphs added and the reader's whole-chapter counts (quire#1456, #1509, keyword: turn work)
export const watchWork = (page, event) => page.evaluate((event) => {
  const counted = () => Number(document.getElementById('reader').getAttribute('data-counted'));
  const step = { event, started: false };
  step.onEvent = () => {
    window.removeEventListener(event, step.onEvent, true);
    step.started = true;
    step.added = 0;
    step.counted = counted();
    step.observer = new MutationObserver((records) => { for (const record of records) { for (const node of record.addedNodes) { if (node.nodeType !== 1) continue; step.added += (node.localName === 'p' ? 1 : 0) + node.querySelectorAll('p').length; } } });
    step.observer.observe(document, { childList: true, subtree: true });
  };
  window.addEventListener(event, step.onEvent, true);
  window.stepWork = step;
}, event);
// Read once the step is handled, its observer's callback run (keyword: turn work); a step whose event never came is said
export const workDone = (page) => page.evaluate(() => {
  const step = window.stepWork;
  window.stepWork = undefined;
  if (!step.started) {
    window.removeEventListener(step.event, step.onEvent, true);
    throw new Error(`the step's ${step.event} never came`);
  }
  step.observer.disconnect();
  return { paragraphs: step.added, counts: Number(document.getElementById('reader').getAttribute('data-counted')) - step.counted };
});
// The steps, [what, work], that added a paragraph or counted the chapter, each said (keyword: turn work)
const overWork = (steps) => steps.filter(([, work]) => work.paragraphs !== 0 || work.counts !== 0)
  .map(([what, work]) => `${what}: ${work.paragraphs} paragraphs added, the chapter counted ${work.counts} times`);
export const expectNoWork = (steps, log) => expect.soft(overWork(steps), log).toEqual([]);
