// The book's body element carries the content document's own direction (quire#1066,
// keyword: book body): its `dir` on the html element; one that names none has no `dir`, so it
// has the container's direction, which is the package's page progression (reader.spec.js
// reads a book right to left). The container is not changed by a chapter.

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
  return body && { dir: body.getAttribute('dir'), inContainer: container.contains(body), direction: getComputedStyle(body).direction, container: container.getAttribute('dir'), containerDirection: getComputedStyle(container).direction };
});

test('the book body\'s dir is the content document\'s own, else none; the container keeps the package\'s', async ({ page }) => {
  const errors = await start(page);
  await readBook(page, book('Body Direction'));
  await expect.poll(async () => (await bodyOf(page))?.dir, 'the first chapter names rtl').toBe('rtl');
  let shown = await bodyOf(page);
  expect(shown.inContainer).toBe(true);
  expect(shown.direction).toBe('rtl');
  const containerDir = shown.container;
  await chapterNamed(page, 'Chapter 2');
  await expect.poll(async () => (await bodyOf(page))?.dir, 'the second names none').toBeNull();
  shown = await bodyOf(page);
  expect(shown.dir, 'the second names none, so the body has none').toBeNull();
  expect(shown.direction, 'and has the container\'s').toBe(shown.containerDirection);
  expect(shown.container, 'the container\'s direction does not follow the chapter').toBe(containerDir);
  await chapterNamed(page, 'Chapter 3');
  await expect.poll(async () => (await bodyOf(page))?.dir, 'the third names ltr').toBe('ltr');
  expect(errors).toEqual([]);
});
