// The book's body element carries the content document's own direction (quire#1066,
// keyword: book body): its `dir` on the html element, else `auto`, so the text of a
// document that names none is set by its own script. The container, which holds the
// page's columns, keeps the direction the package's page progression gives.

import { test, expect } from './fixtures.js';
import { start, readBook } from './helpers.js';
import { chapterNamed } from './book-css-books.js';

const filler = 'lorem ipsum dolor sit amet '.repeat(10);
const body = tag => `<h1>${tag}</h1>\n<p>${tag} text. ${filler}</p>`;

const book = title => ({
  title, author: 'Book Body',
  toc: [{ label: 'Chapter 1', href: 'chapter1.xhtml' }, { label: 'Chapter 2', href: 'chapter2.xhtml' }, { label: 'Chapter 3', href: 'chapter3.xhtml' }],
  rawChapters: [
    { dir: 'rtl', body: body('First') },
    { body: body('Second') },
    { dir: 'ltr', body: body('Third') },
  ],
});

const bodyOf = page => page.evaluate(() => {
  const body = document.getElementById('book-body');
  const container = document.querySelector('[data-book-container]');
  return body && { dir: body.getAttribute('dir'), inContainer: container.contains(body), direction: getComputedStyle(body).direction, container: container.getAttribute('dir') };
});

test('the book body\'s dir is the content document\'s own, else auto; the container keeps the package\'s', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, book('Body Direction'));
  await expect.poll(async () => (await bodyOf(page))?.dir, 'the first chapter names rtl').toBe('rtl');
  let shown = await bodyOf(page);
  expect(shown.inContainer).toBe(true);
  expect(shown.direction).toBe('rtl');
  const containerDir = shown.container;
  await chapterNamed(page, 'Chapter 2');
  await expect.poll(async () => (await bodyOf(page))?.dir, 'the second names none').toBe('auto');
  shown = await bodyOf(page);
  expect(shown.container, 'the container\'s direction does not follow the chapter').toBe(containerDir);
  await chapterNamed(page, 'Chapter 3');
  await expect.poll(async () => (await bodyOf(page))?.dir, 'the third names ltr').toBe('ltr');
  expect(errors).toEqual([]);
});
