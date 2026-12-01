// A fixed-layout page keeps its book's CSS, clipped at the page's box, and in the dark
// themes the theme takes its colours (quire#1066, keyword: book fixed). The sheet is
// the fixed grammar of the css package (the Box and Colour rows): absolute boxes, a
// background, borders and a first-letter colour. In Light and Sepia they are the book's;
// in Dark, Grey and Night every colour property of the Colour row is the theme's, for the
// elements and for their pseudo-elements, and a box that reaches past the page is cut at it.

import { test, expect } from './fixtures.js';
import { start, readFixed, bookPage } from './helpers.js';
import { fixedSheetBook, chooseTheme, themeColour } from './book-css-books.js';

const SHEET = `
body { margin: 0; }
.far { position: absolute; left: -2000px; top: -2000px; width: 6000px; height: 6000px; background-color: #00aa00; }
.box { position: absolute; left: 10px; top: 20px; width: 200px; height: 100px; background-color: #3366cc; color: #ffffff;
  border-width: 3px; border-style: solid; border-color: #ff0000; }
.note { position: absolute; left: 10px; top: 400px; width: 300px; }
.note::first-letter { color: #cc0000; }
`;
const BODY = `<div class="far"></div>
<div class="box">Alpha box</div>
<p class="note" id="note">Initial letter. ${'lorem ipsum dolor sit amet '.repeat(6)}</p>`;
const book = title => fixedSheetBook(title, SHEET, [BODY, BODY]);

const BOOK_BLUE = 'rgb(51, 102, 204)';
const BOOK_RED = 'rgb(255, 0, 0)';
const BOOK_LETTER = 'rgb(204, 0, 0)';
const BOOK_GREEN = 'rgb(0, 170, 0)';
const NONE = 'rgba(0, 0, 0, 0)';

/** The styles of the page's parts, by what the sheet gave them */
const parts = page => bookPage(page).evaluate(root => {
  const named = text => [...root.querySelectorAll('[data-book-element]')].filter(e => e.textContent.trim().startsWith(text)).pop();
  const box = named('Alpha box'), note = named('Initial letter'), far = root.querySelector('[data-book-element="div"]');
  const container = root.querySelector('[data-book-container]');
  const style = getComputedStyle(box);
  return {
    layout: container?.getAttribute('data-book-layout'),
    position: style.position, left: box.offsetLeft, top: box.offsetTop,
    background: style.backgroundColor, border: style.borderTopColor, colour: style.color,
    far: getComputedStyle(far).backgroundColor,
    letter: getComputedStyle(note, '::first-letter').color, noteColour: getComputedStyle(note).color,
  };
});

test('a fixed page keeps its book\'s sheet in Light and Sepia: absolute boxes, colours, first letter', async ({ page }) => {
  const errors = await start(page);
  await readFixed(page, book('Fixed Styled'));
  for (const name of ['Light', 'Sepia']) {
    await chooseTheme(page, name);
    await expect.poll(async () => (await parts(page)).position, `in ${name}`).toBe('absolute');
    const shown = await parts(page);
    expect(shown.layout).toBe('2');
    // placed where the book put it, in the page's own pixels (the box's zoom scales them all)
    expect([shown.left, shown.top]).toEqual([10, 20]);
    expect(shown.background).toBe(BOOK_BLUE);
    expect(shown.border).toBe(BOOK_RED);
    expect(shown.far).toBe(BOOK_GREEN);
    expect(shown.letter).toBe(BOOK_LETTER);
  }
  expect(errors).toEqual([]);
});

for (const name of ['Dark', 'Grey', 'Night']) {
  test(`a fixed page in ${name} takes the theme's colours: its elements and its first letter`, async ({ page }) => {
    const errors = await start(page);
    await readFixed(page, book(`Fixed ${name}`));
    await chooseTheme(page, 'Light');
    await expect.poll(async () => (await parts(page)).background).toBe(BOOK_BLUE);
    await chooseTheme(page, name);
    const text = await themeColour(page);
    await expect.poll(async () => (await parts(page)).background, `the box's ground in ${name}`).toBe(NONE);
    const dark = await parts(page);
    // the geometry is still the book's
    expect(dark.position).toBe('absolute');
    expect([dark.left, dark.top]).toEqual([10, 20]);
    expect(dark.far).toBe(NONE);
    expect(dark.colour).toBe(text);
    expect(dark.border).toBe(text);
    expect(dark.noteColour).toBe(text);
    expect(dark.letter, 'the first letter').toBe(text);
    // and back: the book's colours return with no new render
    await chooseTheme(page, 'Light');
    await expect.poll(async () => (await parts(page)).background).toBe(BOOK_BLUE);
    expect((await parts(page)).letter).toBe(BOOK_LETTER);
    expect(errors).toEqual([]);
  });
}

test('a fixed page clips what a book box reaches past the page: the container is the page\'s box, whole', async ({ page }) => {
  const errors = await start(page);
  await readFixed(page, book('Fixed Clipped'));
  await expect.poll(async () => (await parts(page)).position).toBe('absolute');
  const shown = await page.evaluate(() => {
    const container = document.querySelector('[data-book-container]');
    const frame = document.getElementById('page-box');
    const far = [...container.querySelectorAll('[data-book-element="div"]')][0];
    const at = (x, y) => document.elementFromPoint(x, y);
    const box = frame.getBoundingClientRect();
    // the letterbox: a point of the reader's view outside the box, on the side it has room
    const bands = [
      [box.left / 2, innerHeight / 2, box.left], [(box.right + innerWidth) / 2, innerHeight / 2, innerWidth - box.right],
      [innerWidth / 2, box.top / 2, box.top], [innerWidth / 2, (box.bottom + innerHeight) / 2, innerHeight - box.bottom],
    ];
    const band = bands.find(b => b[2] > 40);
    return {
      contain: getComputedStyle(container).contain,
      container: { w: container.offsetWidth, h: container.offsetHeight }, box: { w: frame.offsetWidth, h: frame.offsetHeight },
      parent: container.parentElement === frame,
      reaches: far.getBoundingClientRect().width > box.width * 2,
      inside: at(box.left + box.width * 0.98, box.top + box.height * 0.98) === far,
      outside: band ? at(band[0], band[1]) === far : null,
    };
  });
  expect(shown.parent).toBe(true);
  expect(shown.container).toEqual(shown.box);
  expect(shown.contain).toMatch(/paint|content/);
  expect(shown.reaches, 'the book\'s box is much larger than the page').toBe(true);
  expect(shown.inside, 'the box is painted on the page').toBe(true);
  expect(shown.outside, 'and is cut at the page\'s edge').toBe(false);
  expect(errors).toEqual([]);
});
