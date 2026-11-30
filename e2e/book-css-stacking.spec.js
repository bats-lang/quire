// A hostile book against the reader's controls (quire#1131, keyword: book css, stacking):
// the container is a stacking context, so a book's `z-index:9999`, `position:fixed` or
// absolute box that is sized over the toolbar cannot sit over a control; every control
// of the reader has `z-index` of 1 or more, or follows the container in the tree. In every
// theme `document.elementFromPoint` at the centre of each control hits the control.

import { test, expect } from './fixtures.js';
import { start, readBook, bookPage, showChrome, topBar, openReadingSettings, readingSettings, dialog } from './helpers.js';
import { sheetBook, chooseTheme, styleOf } from './book-css-books.js';

const filler = 'lorem ipsum dolor sit amet '.repeat(10);
const hostile = `
.over { position: relative; z-index: 9999; top: -300px; left: -300px; width: 4000px; height: 3000px; background: #f00; opacity: .9; }
.pinned { position: fixed; top: 0; left: 0; right: 0; bottom: 0; z-index: 2147483647; background: #0f0; }
.floating { position: absolute; top: -500px; left: -500px; width: 9999px; height: 9999px; z-index: 9999; background: #00f; }
.lifted { position: relative; z-index: 99999; transform: translateZ(0); margin-top: -400px; height: 900px; background: #ff0; }
p { position: relative; z-index: 5; }
h1 { border-left-width: 4px; border-left-style: solid; }
`;
const body = `<h1>Hostile</h1>
<div class="over" id="over">Over everything. ${filler}</div>
<div class="pinned" id="pinned">Pinned. ${filler}</div>
<div class="floating" id="floating">Floating. ${filler}</div>
<div class="lifted" id="lifted">Lifted. ${filler}</div>
<p>After. ${filler}</p>`;

/** The layered render is in place and the book's sheet is applied: the chapter is in a container that
    contains its paint (so the book's z-index stays inside it; `contain: layout paint style` is serialised as the
    shorthand `content`, so the computed value is `content` or a list with `paint`), and the sheet's border is on its heading;
    without the container and the sheet (main before quire#1131) neither is there */
async function layered(page) {
  const container = bookPage(page).locator('[data-book-container]').first();
  await expect.poll(async () => (await styleOf(container, ['contain'])).contain, 'the container contains its paint').toMatch(/^content$|\bpaint\b/);
  await expect.poll(async () => (await styleOf(bookPage(page).locator('h1').first(), ['borderLeftWidth'])).borderLeftWidth, 'the book\'s sheet is applied').toBe('4px');
}

/** The controls the reader shows, each with whether the element at its centre is it (or inside it) */
const hits = page => page.evaluate(() => {
  const controls = [...document.querySelectorAll('[role="navigation"] button, [role="toolbar"] button')]
    .filter(b => { const r = b.getBoundingClientRect(); return r.width > 0 && r.height > 0 && getComputedStyle(b).visibility !== 'hidden'; });
  return controls.map(b => {
    const r = b.getBoundingClientRect();
    const hit = document.elementFromPoint((r.left + r.right) / 2, (r.top + r.bottom) / 2);
    return { name: b.getAttribute('aria-label') || b.textContent.trim(), ok: !!hit && b.contains(hit) };
  });
});

for (const name of ['Light', 'Dark', 'Sepia', 'Grey', 'Night']) {
  test(`in ${name}, every control of a hostile book's page is the element hit at its centre`, async ({ page }) => {
    const errors = await start(page);
    await readBook(page, sheetBook(`Hostile ${name}`, hostile, [body]));
    await chooseTheme(page, name);
    await layered(page);
    await expect(bookPage(page).getByText('Over everything')).toBeAttached();
    await showChrome(page);
    await expect(topBar(page)).toBeVisible();
    const seen = await hits(page);
    expect(seen.length, 'the controls found').toBeGreaterThan(4);
    expect(seen.filter(s => !s.ok).map(s => s.name), `controls covered in ${name}`).toEqual([]);
    expect(errors).toEqual([]);
  });
}

test('the reading settings sheet is above a hostile book', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, sheetBook('Hostile Sheet', hostile, [body]));
  await layered(page);
  await openReadingSettings(page, 'Look');
  const sheet = dialog(page, 'Reading settings');
  const covered = await sheet.evaluate(sheet => {
    const r = sheet.getBoundingClientRect();
    const hit = document.elementFromPoint((r.left + r.right) / 2, (r.top + r.bottom) / 2);
    return !hit || !sheet.contains(hit);
  });
  expect(covered).toBe(false);
  await expect(readingSettings(page)).toBeVisible();
  expect(errors).toEqual([]);
});
