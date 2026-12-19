import { expect } from './fixtures.js';

// What a turn does before its first frame, as work and not as time (quire#1456, keyword: turn work): the paragraphs added to
// the document from the key's press until the press has been handled. The copy of the page is kept between turns, so a turn
// only scrolls it and shows it and adds none; a copy made at the turn (one that went stale under it) adds the page's whole
// text, 900 paragraphs here (making it, appending it and laying out its columns is what took 110 to 200 ms). No clock
// The same for any step, from its first `event`, with the reader's whole-chapter counts meanwhile (data-counted, quire#1450; quire#1509, keyword: turn work)
export const watchWork = (page, event) => page.evaluate((event) => {
  const counted = () => Number(document.getElementById('reader').getAttribute('data-counted'));
  const onEvent = () => {
    window.removeEventListener(event, onEvent, true);
    window.workAdded = 0;
    window.workCounted = counted();
    window.workObserver = new MutationObserver((records) => {
      for (const record of records) {
        for (const node of record.addedNodes) {
          if (node.nodeType !== 1) continue;
          window.workAdded += (node.localName === 'p' ? 1 : 0) + node.querySelectorAll('p').length;
        }
      }
    });
    window.workObserver.observe(document, { childList: true, subtree: true });
  };
  window.addEventListener(event, onEvent, true);
}, event);
// read after the step has been handled: the observer's callback has run by then (a microtask after the handler)
export const workDone = (page) => page.evaluate(() => {
  window.workObserver.disconnect();
  return { paragraphs: window.workAdded, counts: Number(document.getElementById('reader').getAttribute('data-counted')) - window.workCounted };
});
// The steps, [what, work], that added a paragraph or counted the chapter, each said (keyword: turn work)
export const overWork = (steps) => steps.filter(([, work]) => work.paragraphs !== 0 || work.counts !== 0)
  .map(([what, work]) => `${what}: ${work.paragraphs} paragraphs added, the chapter counted ${work.counts} times`);
export const expectNoWork = (steps, log) => expect.soft(overWork(steps), log).toEqual([]);
