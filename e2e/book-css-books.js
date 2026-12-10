// Books with a style sheet of their own, and the steps the book-css specs share
// (quire#1131, keyword: book css). The reader keeps a book's linked sheet
// inside the book's container, in a layer under the reader's own rules, and
// overrides a small subset with `!important`: the size, the font, the
// spacings, the alignment, the margins and, in the dark themes, the colours.
// The sheet below says each of those the way a publisher would, borders in longhands
// (the css package keeps no `border`, `border-left` shorthand, and no border colour in reflow), so a spec
// can see the book's rule lose where the reader's setting wins and win where
// nothing overrides it.

import { expect } from './fixtures.js';
import { chapterBody, bookPage, showChrome, control, dialog, openReadingSettings, readingSettings } from './helpers.js';

const filler = 'lorem ipsum dolor sit amet '.repeat(10);

/** The sheet of the styled book: a publisher's whole page, hard-coded black
    on white, its own font, margins, spacings, alignment and sizes */
export const styledSheet = `
body { color: #000; background: #fff; font-family: Georgia, serif; font-size: 12px; line-height: 1.1;
  text-align: right; hyphens: none; margin: 0 80px; padding: 0 40px; }
h1 { color: #990000; text-align: center; font-size: 2em; border-bottom-width: 3px; border-bottom-style: solid; }
p { text-indent: 1.5em; margin: 0 0 .6em; line-height: 3; text-align: center;
  letter-spacing: 4px; word-spacing: 10px; }
p.rule { border-left-width: 4px; border-left-style: solid; padding-left: .5em; }
p.faint { color: #777777; }
p.dark { color: #333333; }
p.imp { font-size: 99px !important; color: #000 !important; }
em { color: #003366; font-style: italic; }
code { font-family: 'Courier New', monospace; }
span.big { font-size: 150%; }
`;

const LINK = '<link rel="stylesheet" type="text/css" href="book.css"/>';
const FILE = { name: 'book.css', mediaType: 'text/css' };

/** The first chapter's body: one paragraph for each rule of the sheet */
const styledBody = `<h1>Styled</h1>
<p class="rule" id="rule">Ruled paragraph. ${filler}<em>emphasis</em> <code>code</code> <span class="big">big</span> ${filler}</p>
<p class="faint" id="faint">Faint grey text. ${filler}</p>
<p class="dark" id="dark">Dark grey text. ${filler}</p>
<p class="imp" id="imp">Important size. ${filler}</p>
<blockquote><p>Quoted. ${filler}</p></blockquote>
<ul><li>Listed. ${filler}</li></ul>
<p>Plain. ${filler}</p>`;

/** A reflowable book whose one chapter is styled by the sheet */
export const styledBook = (title = 'Styled Book') => ({
  title, author: 'Book CSS',
  toc: [{ label: 'Styled', href: 'chapter1.xhtml' }],
  extraFiles: [{ ...FILE, data: styledSheet }],
  rawChapters: [{ head: LINK, body: styledBody }],
});

/** A styled book of n chapters with `paras` paragraphs each, as chapters() makes
    them, every paragraph under the sheet (the long chapters of the stability and
    page turn specs) */
export const styledLong = (title, n, paras) => ({
  title, author: 'Book CSS',
  extraFiles: [{ ...FILE, data: styledSheet }],
  rawChapters: Array.from({ length: n }, (_, k) => ({ head: LINK, body: chapterBody(k + 1, paras) })),
});

/** A book whose sheet is `sheet`, over chapters given as bodies; chapter k is
    labelled `Chapter k` in the contents */
export const sheetBook = (title, sheet, bodies) => ({
  title, author: 'Book CSS',
  toc: bodies.map((_, k) => ({ label: `Chapter ${k + 1}`, href: `chapter${k + 1}.xhtml` })),
  extraFiles: [{ ...FILE, data: sheet }],
  rawChapters: bodies.map(body => ({ head: LINK, body })),
});

/** A fixed-layout book (rendition:layout pre-paginated, one page at a time) whose sheet is `sheet`, over pages
    given as bodies; each page's viewport meta is `viewport` (600 by 800 when left out) (quire#1066, keyword: book fixed) */
export const fixedSheetBook = (title, sheet, bodies, viewport = '<meta name="viewport" content="width=600, height=800"/>') => ({
  title, author: 'Book CSS', rtl: false,
  metadata: '<meta property="rendition:layout">pre-paginated</meta>\n<meta property="rendition:spread">none</meta>\n',
  toc: bodies.map((_, k) => ({ label: `Page ${k + 1}`, href: `chapter${k + 1}.xhtml` })),
  extraFiles: [{ ...FILE, data: sheet }],
  rawChapters: bodies.map(body => ({ head: viewport + LINK, body })),
});

/** Chooses a theme in the reading settings and closes the sheet */
export async function chooseTheme(page, name) {
  await openReadingSettings(page, 'Look');
  await readingSettings(page).getByRole('group', { name: 'Theme' }).getByRole('button', { name: `${name} theme`, exact: true }).click();
  await page.keyboard.press('Escape');
  await expect(dialog(page, 'Reading settings')).toBeHidden();
}

/** Opens a chapter from the contents by its label */
export async function chapterNamed(page, label) {
  await showChrome(page);
  await control(page, 'Contents').click();
  const contents = dialog(page, 'Contents');
  await contents.getByRole('tabpanel', { name: 'Contents' }).getByRole('button', { name: label, exact: true }).click();
  await expect(contents).toBeHidden();
}

/** The element's computed styles, by name */
export const styleOf = (locator, props) => locator.evaluate((e, props) => {
  const cs = getComputedStyle(e);
  return Object.fromEntries(props.map(p => [p, cs[p]]));
}, props);

/** The reading text's colour in the theme shown: the container's own */
export const themeColour = page => bookPage(page).locator('[data-book-container]').first().evaluate(e => getComputedStyle(e).color);

/** Every element of the page that has text of its own, with the contrast ratio of its
    colour against the ground behind it (the nearest opaque background, the page's own
    at the last). WCAG's 4.5:1 is the floor; the faults are the elements below it */
export function contrastFaults(page) {
  return bookPage(page).evaluate(root => {
    const rgba = s => { const m = s.match(/[\d.]+/g).map(Number); return { r: m[0], g: m[1], b: m[2], a: m.length > 3 ? m[3] : 1 }; };
    const lum = c => {
      const f = v => { v /= 255; return v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4; };
      return 0.2126 * f(c.r) + 0.7152 * f(c.g) + 0.0722 * f(c.b);
    };
    const groundOf = el => {
      for (; el; el = el.parentElement) {
        const c = rgba(getComputedStyle(el).backgroundColor);
        if (c.a > 0.5) return c;
      }
      return { r: 255, g: 255, b: 255, a: 1 };
    };
    const faults = [];
    let measured = 0;
    for (const e of [root, ...root.querySelectorAll('*')]) {
      if (!e.getClientRects().length) continue;
      if (![...e.childNodes].some(n => n.nodeType === Node.TEXT_NODE && n.textContent.trim())) continue;
      const fg = lum(rgba(getComputedStyle(e).color)), bg = lum(groundOf(e));
      const ratio = (Math.max(fg, bg) + 0.05) / (Math.min(fg, bg) + 0.05);
      measured++;
      if (ratio < 4.5) faults.push(`${e.tagName} "${e.textContent.trim().slice(0, 20)}" is ${ratio.toFixed(2)}:1`);
    }
    return { faults, measured };
  });
}

/** A part of the styled book: the paragraph or span the sheet's class names, found by its text (a
    book's class is not a class of the page, so no selector names it) */
const PARTS = { rule: ['p', 'Ruled paragraph'], faint: ['p', 'Faint grey text'], dark: ['p', 'Dark grey text'], imp: ['p', 'Important size'], big: ['span', 'big'] };
export const part = (page, key) => bookPage(page).locator(PARTS[key][0], { hasText: PARTS[key][1] }).first();
