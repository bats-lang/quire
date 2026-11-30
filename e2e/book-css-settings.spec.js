// The reader's settings win over a book's own CSS (quire#1131, keyword: book css): the
// size, the font, the line, letter and word spacing, the alignment and hyphenation and
// the margins are the reader's, whatever the book's sheet says (design section 4), and
// what the reader does not override (a border, a heading's alignment, the font of code)
// stays the book's. The sheet is in book-css-books.js: Georgia at 12px, line-height 3,
// letter and word spacing in pixels, centred paragraphs, a body with margins and padding.

import { test, expect } from './fixtures.js';
import { start, readBook, bookPage, openReadingSettings, readingSettings } from './helpers.js';
import { styledBook, part, styleOf } from './book-css-books.js';

const named = ['rule', 'faint', 'dark', 'imp', 'big'];
const el = (page, selector) => (named.includes(selector) ? part(page, selector) : bookPage(page).locator(selector).first());
const container = page => bookPage(page).locator('[data-book-container]').first();
const px = value => parseFloat(value);
const slider = (page, name) => readingSettings(page).getByRole('slider', { name });
const toggle = (page, name) => readingSettings(page).getByRole('button', { name, exact: true });

/** Opens the book and checks the book's sheet is the one applied */
async function open(page, title) {
  const errors = await start(page);
  await readBook(page, styledBook(title));
  await expect.poll(async () => (await styleOf(el(page, 'rule'), ['borderLeftWidth'])).borderLeftWidth).toBe('4px');
  return errors;
}

test('the size setting is the book\'s text size, the book\'s own sizes and !important ones do not stop it', async ({ page }) => {
  const errors = await open(page, 'Styled Size');
  const sizes = async () => ({
    body: px((await styleOf(el(page, 'dark'), ['fontSize'])).fontSize),
    big: px((await styleOf(el(page, 'big'), ['fontSize'])).fontSize),
    important: px((await styleOf(el(page, 'imp'), ['fontSize'])).fontSize),
  });
  await openReadingSettings(page, 'Look');
  await slider(page, 'Size').fill('18');
  await expect.poll(async () => (await sizes()).body).toBeGreaterThan(0);
  const small = await sizes();
  await slider(page, 'Size').fill('28');
  await expect.poll(async () => (await sizes()).body).toBeCloseTo(small.body * 28 / 18, 0);
  const large = await sizes();
  // a size in proportion stays in proportion, and the book's 99px !important is not read
  expect(large.big / large.body).toBeCloseTo(1.5, 1);
  expect(small.big / small.body).toBeCloseTo(1.5, 1);
  expect(large.important).toBeLessThan(large.body * 3);
  expect(errors).toEqual([]);
});

test('the font setting wins over the book\'s font, except for code', async ({ page }) => {
  const errors = await open(page, 'Styled Font');
  // the reader's own stack (Literata first; Georgia is its fallback) and not the book's `Georgia, serif`
  await expect.poll(async () => (await styleOf(el(page, 'dark'), ['fontFamily'])).fontFamily).toMatch(/^"?Literata/);
  await openReadingSettings(page, 'Look');
  await readingSettings(page).locator('.srow', { hasText: 'Font' }).getByRole('button', { name: 'Inter', exact: true }).click();
  await expect.poll(async () => (await styleOf(el(page, 'dark'), ['fontFamily'])).fontFamily).toMatch(/^"?Inter/);
  for (const selector of ['dark', 'h1', 'em', 'li', 'blockquote p']) {
    expect((await styleOf(el(page, selector), ['fontFamily'])).fontFamily, selector).toMatch(/^"?Inter/);
  }
  // the css package keeps a generic family and a family the book declares a face for, so the book's
  // `'Courier New', monospace` is kept as `monospace`: code keeps the book's, not the reader's Inter
  const code = (await styleOf(el(page, 'code'), ['fontFamily'])).fontFamily;
  expect(code, 'code keeps the book\'s font').toBe('monospace');
  expect(errors).toEqual([]);
});

test('the line, letter and word spacing are the reader\'s, not the book\'s', async ({ page }) => {
  const errors = await open(page, 'Styled Spacing');
  await openReadingSettings(page, 'Look');
  await slider(page, 'Line spacing').fill('20');
  await slider(page, 'Letter spacing').fill('12');
  await slider(page, 'Word spacing').fill('16');
  for (const selector of ['dark', 'li', 'blockquote p']) {
    await expect.poll(async () => {
      const s = await styleOf(el(page, selector), ['lineHeight', 'fontSize']);
      return px(s.lineHeight) / px(s.fontSize);
    }, selector).toBeCloseTo(2, 1);
  }
  const body = px((await styleOf(el(page, 'dark'), ['fontSize'])).fontSize);
  await expect.poll(async () => px((await styleOf(el(page, 'dark'), ['letterSpacing'])).letterSpacing)).toBeCloseTo(body * 0.12, 1);
  await expect.poll(async () => px((await styleOf(el(page, 'dark'), ['wordSpacing'])).wordSpacing)).toBeCloseTo(body * 0.16, 1);
  expect(errors).toEqual([]);
});

test('the alignment and hyphenation are the reader\'s, except headings, which keep the book\'s', async ({ page }) => {
  const errors = await open(page, 'Styled Alignment');
  // not justified and hyphenated to start with, though the book centres its paragraphs and sets hyphens none
  await expect.poll(async () => (await styleOf(el(page, 'dark'), ['textAlign'])).textAlign).toBe('start');
  expect((await styleOf(el(page, 'dark'), ['hyphens'])).hyphens).toBe('auto');
  expect((await styleOf(el(page, 'li'), ['textAlign'])).textAlign).toBe('start');
  await openReadingSettings(page, 'Page');
  await toggle(page, 'Justify text').click();
  await expect.poll(async () => (await styleOf(el(page, 'dark'), ['textAlign'])).textAlign).toBe('justify');
  expect((await styleOf(el(page, 'li'), ['textAlign'])).textAlign).toBe('justify');
  await toggle(page, 'Hyphenation').click();
  await expect.poll(async () => (await styleOf(el(page, 'dark'), ['hyphens'])).hyphens).toBe('manual');
  // the heading is not body text: the book's centring stays
  expect((await styleOf(el(page, 'h1'), ['textAlign'])).textAlign).toBe('center');
  expect(errors).toEqual([]);
});

test('the margins setting is the only horizontal margin: the book body\'s do not add to it', async ({ page }) => {
  const errors = await open(page, 'Styled Margins');
  // the body is an element (book-body, quire#1066) but the reader's rule takes its inline margins and padding
  // (`margin-inline:0!important`), so the book's `body { margin: 0 80px; padding: 0 40px }` adds nothing: the first block (the heading, at the start of the first column) starts exactly at the container's padding, which the setting writes
  const left = async () => {
    const [b, c, pad] = await Promise.all([el(page, 'h1').boundingBox(), container(page).boundingBox(), styleOf(container(page), ['paddingLeft'])]);
    return { gap: b.x - c.x, padding: px(pad.paddingLeft) };
  };
  const before = await left();
  expect(before.gap).toBeCloseTo(before.padding, 0);
  await openReadingSettings(page, 'Page');
  await slider(page, 'Margins').fill('4');
  await expect.poll(async () => (await left()).padding).not.toBe(before.padding);
  const after = await left();
  expect(after.gap).toBeCloseTo(after.padding, 0);
  expect(errors).toEqual([]);
});
