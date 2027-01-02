// Importing the places of an annotation file never holds the page (quire#1660). The 400 places (ANNOTATIONS_MAX, src/annot.bats) of the
// 1 MB paragraph with no break (pathological-books.js) are imported while the page watches its own main thread: a reader waits for
// the page to answer, so a task that holds the thread long is the defect whatever its total, and the import's progress is shown in the
// annotations panel while it runs. The budget is one number of milliseconds for a task, judged on the page and not scaled to the machine.
//
// What each import place cost (profile of the import on the 1 MB chapter, main at 82d9fa77, 400 ranges, debug build, Chrome's CPU profile at 0.5 ms):
// ONE task of 3767 ms (the import of the chapter is one call, annot_import_resolve, that resolved every pending import before it returned),
// 3.3 s of it in _resolve_list (cfi.bats: the CFI's steps, 2736 ms of its own time) and _unit_step (584 ms), the reading of the text's UTF-16 units,
// about 9 ms a place, and the time of a place is the length of the text read for it, not a fixed cost. Each end of a range is resolved by
// _resolve_list -> _in_chunk, which counted the units of the WHOLE 1 MB text (_units: 1,048,576 _unit_step calls) to see whether the place
// was inside it, and then walked the text again from its first byte to the place (_position_of_units: the place's offset, 0.5 MB on average):
// about 1.5 million _unit_step calls for an end, 3 million for a place, 1.2 billion for the 400 places. The rest of a place is small:
// content_anchor_of reads the piece (at most 64 KB) of the place again (cfi_units_of_span, 29 ms in all) and _import_add walks the entries
// kept. So the cost grows with the text (25 places 0.5 s, 100 places 1.5 s, 400 places 5.6 s on the ticket's quiet machine: a straight line).
// The fix is in two parts (keyword: import-place, import-slice): _in_chunk reads a text once, to the place (it counts the whole text only when the
// place is past it: half the steps: _resolve_list 1482 ms of its own time for the 400 places after it), and the import is resolved a slice of places at a time,
// each slice as many places as IMPORT_SLICE_MS has time for, with a timer between slices, so the page answers between them and the
// annotations panel shows "Importing places: n of 400". What is left of the longest task is the end of the import, which lists and marks the
// 400 highlights (about 130 to 170 ms of the browser's own layout and DOM work on a quiet machine).
//
// The 5 MB novel (quire#1676): a slice was first a count of places, one on this book, and the page draws between slices. A frame of this book takes
// about 130 ms, so the import took 20 to 45 s by how many slices the browser ran before each frame (131 to 254 frames were counted for the 400 slices);
// all the app's own scripts ran for 0.6 s of it. A slice now ends by time, and the 400 places are some 6 slices of 30 ms: 2.7 to 2.9 s. The length, 3 runs
// each (ms; the novel, then the 1 MB paragraph, which took 2706 to 2814 in slices of a count of places):
//    8 ms: 4106 to 4847, 3779 to 4205     20 ms: 3222 to 3403, 2689 to 2849
//   30 ms: 2680 to 2841, 2085 to 2122     50 ms: 2494 to 2669, 1922 to 2136, with each slice a long task
// A frame was that dear whatever changed in it, since the tap that shows the controls left a caret in the page's text and the panel makes that text
// inert. quire#1659 ends that caret; the lengths above are from before it, and the bound here is the same 15 s. What is left is one frame of 1.3 to
// 1.5 s that draws the highlights, as long for one as for 400 (quire#1674).

import { test, expect } from './fixtures.js';
import { start, importFiles, epubFile, bookPage, showChrome, control, dialog, rawFile } from './helpers.js';
import { novelBook, unbrokenBook, UNBROKEN_BYTES } from './pathological-books.js';

// Playwright's trace snapshots the whole DOM at every action (seconds on a chapter of this size), which is the harness's cost and not the app's
test.use({ trace: 'off', screenshot: 'only-on-failure' });
test.beforeEach(({}, testInfo) => {
  test.skip(testInfo.project.name !== 'desktop', 'the import is the same code in every window: once, in desktop, is enough');
});

const PLACES = 400;
/** The longest a main-thread task of the page may be while the places are imported (a quarter of a second: the end of the import, which lists and marks the 400 highlights, is the longest, under it with room for a loaded runner) */
const TASK_BUDGET_MS = 250;

/** The longest the import of the places may take on the 5 MB novel, from the file picked to the list that shows the last place (quire#1676): with a
    slice for each place it took 20 s at the least, and in slices ended by time it took 2.7 to 2.9 s before the caret's fix (quire#1659), which did not
    change this bound: a runner five times slower has room */
const TOTAL_BUDGET_MS = 15000;

/** The CFIs of the places in the 1 MB paragraph: a range of six letters of its text, the spine item's first, the body's second element (the heading is the first) */
const unbrokenPlaces = Array.from({ length: PLACES }, (_, k) => {
  const at = Math.floor((k + 0.5) * (UNBROKEN_BYTES - 1000) / PLACES) + 200;
  return `epubcfi(/6/2!/4/4,/1:${at},/1:${at + 6})`;
});

/** The CFIs of places spread over the novel's paragraphs: a range of eleven letters ("lorem ipsum" and the number before it, or a part of them) of each */
const novelPlaces = novel => {
  const paragraphs = novel.rawChapters[0].body.split('<p>').length - 2; // the text before the first paragraph is the heading's, and the last paragraph is the tail's
  return Array.from({ length: PLACES }, (_, k) => `epubcfi(/6/2!/4/${2 * (Math.floor((k + 0.5) * paragraphs / PLACES) + 2)},/1:6,/1:17)`);
};

/** The places as the annotations of a file (the W3C's model, as Readium writes them): each a note that says its number */
const annotationsOf = cfis => JSON.stringify({
  '@context': 'http://www.w3.org/ns/anno.jsonld',
  id: 'urn:uuid:0d2b6c1e-7f3a-4c55-9a51-166000000001',
  type: 'AnnotationSet',
  items: cfis.map((cfi, k) => ({
    type: 'Annotation',
    target: { selector: [{ type: 'FragmentSelector', conformsTo: 'http://www.idpf.org/epub/linking/cfi/epub-cfi.html', value: cfi }] },
    body: { type: 'TextualBody', value: `Place ${k}` },
  })),
});

/** The book opened with its first chapter whole in the page, and the places imported into it: the tasks the page was held for (all of them, and those
    that began before the highlights were drawn) and the texts the panel's progress showed, from the file picked to the list that shows the last place,
    and how long that took, by the page's own clock */
async function importPlaces(page, book, cfis) {
  test.setTimeout(240000);
  await importFiles(page, [epubFile(book)], 1);
  await page.getByRole('region', { name: /^(Continue reading|Books)$/ }).getByRole('group').filter({ hasText: book.title }).first().click();
  await expect(bookPage(page)).toBeVisible({ timeout: 120000 });
  await expect(page.locator('#indicator-pages')).toHaveText(/ of \d+ in chapter|% of chapter/, { timeout: 120000 });
  await showChrome(page);
  await control(page, 'Annotations').click();
  const panel = dialog(page, 'Annotations');
  await expect(panel).toBeVisible();
  // the page watches itself, so that no question of the test's is among its tasks: the import is over when the list shows the last place
  await page.evaluate(last => {
    const seen = window.quireImport = { tasks: [], texts: [] };
    new PerformanceObserver(list => { for (const entry of list.getEntries()) seen.tasks.push({ start: entry.startTime, ms: Math.round(entry.duration) }); }).observe({ type: 'longtask' });
    const annotations = document.getElementById('annotations-panel');
    let picked;
    annotations.addEventListener('change', () => { picked = performance.now(); }, { capture: true, once: true });
    seen.over = new Promise(over => {
      new MutationObserver(() => {
        const text = [...annotations.querySelectorAll('[role=status]')].map(status => status.textContent.trim()).join('');
        if (text !== '' && text !== seen.texts.at(-1)) seen.texts.push(text);
        // the task that shows the list sets the highlights too, and the frame that draws them comes after it (annot_import_end, src/annot.bats);
        // the task is over, and its entry is given to the observer above, two frames later
        if (document.getElementById('annotations-list').textContent.includes(last)) {
          seen.listed ??= performance.now();
          requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(() => over(Math.round(performance.now() - picked)))));
        }
      }).observe(annotations, { childList: true, characterData: true, subtree: true });
    });
  }, `Place ${cfis.length - 1}`);
  await panel.getByLabel('Import').setInputFiles(rawFile('places.annotation', annotationsOf(cfis)));
  const { tasks, tasksBeforeDrawing, texts, took } = await page.evaluate(async () => {
    const took = await window.quireImport.over;
    const { tasks, listed, texts } = window.quireImport;
    return { tasks: tasks.map(task => task.ms), tasksBeforeDrawing: tasks.filter(task => task.start < listed).map(task => task.ms), texts, took };
  });
  console.log(`import of ${cfis.length} places into ${book.title}: ${took} ms; long tasks (ms) ${tasks.join(', ') || 'none'}, of which before the highlights are drawn ${tasksBeforeDrawing.join(', ') || 'none'}; progress texts ${texts.length}: ${texts.slice(0, 3).join(' | ')} ... ${texts.at(-1)}`);
  return { tasks, tasksBeforeDrawing, texts, took };
}

/** What both books' imports must give: no long task among tasks, and the progress shown while it ran, to its end */
async function expectAnswered(page, tasks, texts) {
  expect(Math.max(0, ...tasks), `the longest task of the page while the places were imported (${tasks} ms)`).toBeLessThan(TASK_BUDGET_MS);
  expect(texts.length, `the progress text changed while the import ran (${texts})`).toBeGreaterThan(3);
  expect(texts.at(-1)).toMatch(new RegExp(`${PLACES} of ${PLACES}`));
  await expect(page.locator('#annotations-import-progress')).toHaveText('');
}

test('@serial importing 400 places into the 1 MB paragraph holds no task long and shows its progress', async ({ page }) => {
  const errors = await start(page);
  const { tasks, texts } = await importPlaces(page, unbrokenBook(), unbrokenPlaces);
  await expectAnswered(page, tasks, texts);
  expect(errors).toEqual([]);
});

test('@serial importing 400 places into the pathological novel holds no task long and finishes within 15 s', async ({ page }) => {
  const errors = await start(page);
  const novel = novelBook();
  const imported = await importPlaces(page, novel, novelPlaces(novel));
  expect.soft(imported.took, 'the import of the places, from the file picked to the list that shows the last place (ms)').toBeLessThan(TOTAL_BUDGET_MS);
  // The one frame that draws the highlights takes over a second on this book, for one highlight as for 400: it is quire#1674's, so the limit here is
  // for the tasks before it, the one that lists the places and sets the highlights included
  await expectAnswered(page, imported.tasksBeforeDrawing, imported.texts);
  expect(errors).toEqual([]);
});
