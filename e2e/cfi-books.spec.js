// The way a reader's CFIs take (quire#1608, the half of quire#1403's first row that goes through the interface): for each book of the
// e2e/*-books.js registries that opens, a seeded sample of its places, at most 400 (what an import fills a book to, ANNOTATIONS_MAX of
// src/annot.bats), is written as CFIs, imported in the annotations panel and exported from it, and each CFI comes back as the same
// content node and offset. The CFIs are written by e2e/cfi-places.js from the EPUB's own files, with the browser's XML parser.
//
// The exceptions, each asserted where it has an outcome:
// * border: the first offset of a piece of a text (a text of 64 KiB or more is shown in pieces), or of a text after a comment
//   or a CDATA section, has the steps of the end of the text before it, and comes back as that end (src/content_numbers.bats);
// * pair: an offset between the two halves of a surrogate pair comes back as the start of the character (.claude/rules/cfi.md);
// * long: a place whose CFI is over 255 bytes (CFI_MAX, src/annot.bats), or over 244 before its last number, comes back as its
//   place, and the export has no CFI of it; one over 1024 bytes (IMPORT_CFI_MAX) is not read whole, so it is not imported, and a notice
//   says how many are so (quire#1652);
// * skipped: a spine item that shows nothing by itself or its fallbacks ("w3c unsupported-fallback") is not a chapter, and the
//   spine step counts the chapters, so the step of a chapter after one is less than its item's (_spine_chapters, src/reader.bats);
// * a chapter with no text an XML parser can read has no places to draw (UNREAD below names each one), and a book that does not
//   open has none (NOT_OPENED).

import { test, expect } from './fixtures.js';
import { readFileSync } from 'node:fs';
import { start, rawFile, importInput, cards, bookPage, showChrome, control, dialog } from './helpers.js';
import { storeRecords } from './legacy-library.js';
import { epubOf, samplePlaces } from './cfi-places.js';
import { containerBooks } from './container-books.js';
import { drmBooks } from './drm-books.js';
import { encodingBooks } from './encoding-books.js';
import { epub2Books } from './epub2-books.js';
import { folderBooks } from './folder-books.js';
import { fontBooks } from './font-books.js';
import { headingBooks } from './heading-books.js';
import { landmarkBooks } from './landmark-books.js';
import { languageBooks } from './language-books.js';
import { mathBooks } from './math-books.js';
import { mediaBooks } from './media-books.js';
import { noteBooks } from './note-books.js';
import { pagebreakBooks } from './pagebreak-books.js';
import { pagelistBooks } from './pagelist-books.js';
import { pathologicalBooks } from './pathological-books.js';
import { progressBooks } from './progress-books.js';
import { publisherBooks } from './publisher-books.js';
import { replaceBooks } from './replace-books.js';
import { selectionBooks } from './selection-books.js';
import { seriesBooks } from './series-books.js';
import { sizeBooks } from './size-books.js';
import { syncBooks } from './sync-books.js';
import { tableAlignmentBook } from './table-alignment-books.js';
import { tocLevelBooks } from './toc-levels-books.js';
import { twoBooks } from './two-books-books.js';
import { w3cBooks } from './w3c-books.js';
import { wideBooks } from './wide-books.js';

// every e2e/*-books.js but two: book-css-books.js has builders of books and no registry, and make-books.js is the run's setup function
const registries = {
  container: containerBooks, drm: drmBooks, encoding: encodingBooks, epub2: epub2Books, folder: folderBooks, font: fontBooks,
  heading: headingBooks, landmark: landmarkBooks, language: languageBooks, math: mathBooks, media: mediaBooks, note: noteBooks,
  pagebreak: pagebreakBooks, pagelist: pagelistBooks, pathological: pathologicalBooks, progress: progressBooks,
  publisher: publisherBooks, replace: replaceBooks, selection: selectionBooks, series: seriesBooks, size: sizeBooks, sync: syncBooks,
  'table alignment': { tableAlignmentBook }, 'toc levels': tocLevelBooks, 'two books': twoBooks, w3c: w3cBooks, wide: wideBooks,
};

/** The books that do not open, and why */
const NOT_OPENED = {
  'container rootfileMissing': 'its container names a package document the archive lacks',
  ...Object.fromEntries(['adept', 'adeptEncryptionOnly', 'lcp', 'lcpLicenseOnly', 'fairPlay', 'kobo', 'unknownAlgorithm'].map(key => [`drm ${key}`, 'it is protected'])),
  'drm damagedPackage': 'its package document cannot be inflated',
  'w3c zip-bzip2': 'an entry is compressed by a method that is not deflate',
  'w3c zip-split': 'its archive is a part of a split one',
  'w3c unclosed-tag': 'its one chapter is not well formed',
  'w3c double-colon-name': 'its one chapter is not well formed',
};

/** The chapters that give no places (by their place in the spine), and why */
const UNREAD = {
  // bytes that are in no encoding Quire reads
  'encoding undeclaredLatin1': ['1: no text'],
  'encoding utf8DeclaredLatin1': ['1: no text'],
  'encoding shiftJis': ['1: no text'],
  // a chapter outside the container
  'folder outside': ['1: no entry'],
  // a chapter that cannot be inflated
  'media beforeDamaged': ['1: no text'],
  // a spine item that is a drawing
  'w3c svg-document': ['0: an SVG'],
  // not well-formed XML, whose tree an XML parser does not give
  'w3c jxl-broken-unclosed': ['1: not well formed'],
};

const SEED = 1608;
const MOST = 400;
const CFI_MAX = 255;
const NUMBER_ROOM = 11;
const IMPORT_CFI_MAX = 1024;

const panel = page => dialog(page, 'Annotations');

async function openPanel(page) {
  await showChrome(page);
  await control(page, 'Annotations').click();
  await expect(panel(page)).toBeVisible();
}

/** The places as the annotations of a file (the W3C's model, as Readium writes them), each a note that says its number */
const annotationsOf = places => JSON.stringify({
  '@context': 'http://www.w3.org/ns/anno.jsonld',
  id: 'urn:uuid:0d2b6c1e-7f3a-4c55-9a51-160800000001',
  type: 'AnnotationSet',
  items: places.map(({ cfi }, k) => ({
    type: 'Annotation',
    target: { selector: [{ type: 'FragmentSelector', conformsTo: 'http://www.idpf.org/epub/linking/cfi/epub-cfi.html', value: cfi }] },
    body: { type: 'TextualBody', value: `Place ${k}` },
  })),
});

/** The places of the annotations kept for the open book (its "QA4" record, or "QA3" under the key of before names: src/annot.bats), by the number in each one's note */
async function placesKept(page) {
  const kept = new Map();
  for (const bytes of Object.values(await storeRecords(page, { pattern: '^(a|annotations/)[0-9a-f]{14}$' }))) {
    const record = Buffer.from(bytes);
    const version = record.toString('latin1', 0, 4);
    if (version !== 'QA3\n' && version !== 'QA4\n') continue;
    // QA4 writes each annotation's kind by name (a byte of length, then the name) where QA3 has a number of four bytes before the eight numbers
    const nameBytes = at => (version === 'QA4\n' ? 1 + record[at] : 0);
    const numbersOf = at => at + (version === 'QA4\n' ? nameBytes(at) : 4);
    for (let at = 8 + 12 * record.readInt32LE(4); numbersOf(at) + 36 <= record.length;) {
      const numbers = numbersOf(at);
      const noteAt = numbers + 34 + record.readUInt16LE(numbers + 32);
      const labelAt = noteAt + 2 + record.readUInt16LE(noteAt);
      const number = Number(record.toString('utf8', noteAt + 2, labelAt).replace('Place ', ''));
      kept.set(number, { chapter: record.readInt32LE(numbers), node: record.readInt32LE(numbers + 4), offset: record.readInt32LE(numbers + 8) });
      at = labelAt + 1 + record[labelAt];
    }
  }
  return kept;
}

/** Whether Quire keeps the CFI: it is at most CFI_MAX bytes, and there are NUMBER_ROOM of them from where its last number starts, since a
    number is written only where the longest one fits (_put_number, src/cfi.bats) */
function fits(cfi) {
  const bytes = Buffer.from(cfi).toString('latin1').replace(/\[(?:\^.|[^\]^])*\]/g, id => '#'.repeat(id.length));
  return bytes.length <= CFI_MAX && bytes.search(/\d+#*\)$/) + NUMBER_ROOM <= CFI_MAX;
}

/** What the import and the export are to give of a place: the annotation kept, and the CFI exported (null for none) */
const expectedOf = ({ chapter, node, offset, back }) => ({ chapter, node, offset, cfi: fits(back) ? back : null });

// Playwright's trace and screenshots snapshot the whole DOM at every action, seconds on a chapter of 30,000 elements (pathological.spec.js says why;
// 18 s of this spec's 90 s on the 5 MB novel): the trace keeps the actions and no snapshot, and a screenshot is taken for a failure only
test.use({ trace: { mode: 'on', snapshots: false, screenshots: false }, screenshot: 'only-on-failure' });
test.describe.configure({ mode: 'parallel' }); // parallel-tests: each test takes a worker's turn, not each file (quire#1468)
test.beforeEach(({}, testInfo) => {
  test.skip(testInfo.project.name !== 'desktop', 'a CFI does not depend on the window or the shell: once, in desktop, is enough');
});

for (const [registry, books] of Object.entries(registries)) {
  for (const [key, entry] of Object.entries(books)) {
    const name = `${registry} ${key}`;
    test(`${name}: the CFIs of its places are imported and exported as the same places (#1608)`, async ({ page }) => {
      const epub = epubOf(entry);
      const sample = name in NOT_OPENED ? null : await samplePlaces(page, epub, SEED, MOST);
      await start(page);
      await importInput(page).setInputFiles(rawFile('book.epub', epub));
      if (sample === null) {
        // it is refused by the import, or has a card that does not open
        await expect.poll(async () => (await cards(page).count()) > 0 || await page.getByRole('alert').isVisible()).toBe(true);
        if (await cards(page).count() > 0) await cards(page).first().click();
        await expect(page.getByRole('alert'), NOT_OPENED[name]).toBeVisible();
        await expect(bookPage(page)).toBeHidden();
        return;
      }
      const { total, places, unread } = sample;
      const count = exception => places.filter(place => place.exception === exception).length;
      console.log(`${name}: seed ${SEED}, ${places.length} of ${total} places, ${count('border')} at a border, ${count('pair')} in a pair, `
        + `${places.filter(({ back }) => !fits(back)).length} too long to keep`);
      expect(unread).toEqual(UNREAD[name] ?? []);
      await cards(page).first().click();
      await expect(bookPage(page)).toBeVisible();
      // nothing to import: the book's one chapter is not read
      if (places.length === 0) return;
      await openPanel(page);
      await panel(page).getByLabel('Import').setInputFiles(rawFile('places.annotation', annotationsOf(places)));
      const taken = places.flatMap(({ cfi }, k) => (Buffer.byteLength(cfi) > IMPORT_CFI_MAX ? [] : [k]));
      await expect.poll(async () => [...(await placesKept(page)).keys()].sort((one, other) => one - other)).toEqual(taken);
      // those whose CFIs are too long to be read are said so, and no others are
      const lost = places.length - taken.length;
      const notice = dialog(page, 'Import annotations');
      if (lost > 0) {
        await expect(notice).toContainText(lost === 1 ? '1 annotation was not imported: its CFI,' : `${lost} annotations were not imported: their CFIs,`);
        await expect(notice).toContainText('over 1024 bytes');
        await notice.getByRole('button', { name: 'Done' }).click();
      }
      await expect(notice).toBeHidden();
      // the panel opened again makes the CFIs that are not made, and holds Export until they are
      await panel(page).getByRole('button', { name: 'Close' }).click();
      await openPanel(page);
      const exportButton = panel(page).getByRole('button', { name: 'Export', exact: true });
      await expect(exportButton).toHaveAttribute('aria-disabled', 'false');
      const download = page.waitForEvent('download');
      await exportButton.click();
      const markdown = readFileSync(await (await download).path(), 'utf8');
      const exported = new Map([...markdown.matchAll(/\*\*Note:\*\* Place (\d+)\n\n(?:\*\*CFI:\*\* `([^`]+)`\n)?/g)].map(([, k, cfi]) => [Number(k), cfi ?? null]));
      expect(exported.size, 'every place is exported').toBe(taken.length);
      const kept = await placesKept(page);
      const wrong = taken.flatMap(k => {
        const place = places[k];
        const came = { ...kept.get(k), cfi: exported.get(k) };
        const expected = expectedOf(place);
        return JSON.stringify(came) === JSON.stringify(expected) ? [] : [{ written: place.cfi, exception: place.exception, came, expected }];
      });
      expect(wrong.slice(0, 5), `${wrong.length} of ${taken.length} places did not come back`).toEqual([]);
    });
  }
}
