// The places of a book's chapters as EPUB CFIs, read from the EPUB's own files by the browser's XML parser and not by Quire's
// (quire#1608): what e2e/cfi-books.spec.js imports, and the place each one names. A place is a content node and an offset in it
// (src/content_numbers.bats says what a content node is and how they are numbered; .claude/rules/cfi.md how a CFI names one).

import { createEpub } from './create-epub.js';
import { readZip } from './zip-writer.js';

/** The bytes of a registry's book */
export const epubOf = entry => (entry.bytes ? entry.bytes() : createEpub(entry.opts));

/** The text of an entry by its byte order mark, as UTF-8, or by the encoding it declares; null when it is in none of them, damaged, or
    in Shift_JIS, which Quire has no table for (e2e/encoding-books.js) */
function textOf(data) {
  if (data === null) return null;
  const declared = /^<\?xml[^>]*encoding=["'](?!shift_jis)([^"']+)/i.exec(data.subarray(0, 200).toString('latin1'));
  const marked = { fffe: 'utf-16le', feff: 'utf-16be' }[data.subarray(0, 2).toString('hex')];
  for (const encoding of marked ? [marked] : ['utf-8', ...(declared ? [declared[1]] : [])]) {
    try {
      return new TextDecoder(encoding, { fatal: true }).decode(data);
    } catch { /* not in this encoding: the next, or none */ }
  }
  return null;
}

/** Of the chapters of the EPUB epub, at most most places drawn from seed: { total, places, unread }, the count of all its places, each
    place drawn ({ cfi, chapter, node, offset, back, exception }: the CFI written, the content node and offset it is, the CFI of
    that place, and which exception it is, if any), and why a chapter gave none. page is a page that has opened nothing yet */
export const samplePlaces = (page, epub, seed, most) => {
  const texts = {};
  for (const { name, data } of readZip(epub)) {
    if (/\.(x?html?|xml|opf|svg)$/i.test(name) && !(name in texts)) texts[name] = textOf(data);
  }
  return page.evaluate(placesIn, { texts, seed, most });
};

/** samplePlaces, in the page */
function placesIn({ texts, seed, most }) {
  const XHTML = 'application/xhtml+xml';
  // the DOCTYPE that brings XHTML's named characters, which Quire reads whatever a chapter's own is
  const NAMED = '<!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.1//EN" "http://www.w3.org/TR/xhtml11/DTD/xhtml11.dtd">';
  const SKIPPED = ['head', 'title', 'meta', 'link', 'style', 'script'];
  const TRANSPARENT = ['html', 'body'];
  const CHILDLESS = ['br', 'hr', 'img', 'image'];
  const PIECE = 65536;

  // ---- the spine, by container.xml and the package document ----
  const named = name => texts[[name, `./${name}`, name.replaceAll('/', '\\')].find(form => form in texts)];
  const xml = text => new DOMParser().parseFromString(text, 'application/xml');
  const all = (document, name) => [...document.getElementsByTagNameNS('*', name)];
  const at = (href, base) => decodeURIComponent(new URL(href, `https://book.test/${base}`).pathname.slice(1));
  const packagePath = at(all(xml(named('META-INF/container.xml')), 'rootfile')[0].getAttribute('full-path'), '');
  const packaged = xml(named(packagePath));
  const items = new Map(all(packaged, 'item').map(item => [item.id, item]));
  // a spine item shows itself when it is a document (and not a scripted one with a fallback), else what its fallbacks lead to
  const DOCUMENTS = [XHTML, 'text/html', 'text/x-oeb1-document', 'application/x-dtbook+xml', 'image/svg+xml'];
  const shownOf = item => {
    const fallback = item && items.get(item.getAttribute('fallback'));
    const scripted = item && /\bscripted\b/.test(item.getAttribute('properties') ?? '');
    return !item || (DOCUMENTS.includes(item.getAttribute('media-type')) && !(scripted && fallback)) ? item : shownOf(fallback);
  };

  // ---- a chapter's content nodes: { number, steps, from, text }, text null for an element's ----
  const cutOf = bytes => {
    for (let cut = PIECE - 1; cut > PIECE - 513; cut--) if ([9, 10, 32].includes(bytes[cut - 1])) return cut;
    return [PIECE - 1, PIECE - 2, PIECE - 3].find(cut => (bytes[cut] & 0xC0) !== 0x80);
  };
  const piecesOf = text => {
    const pieces = [];
    let bytes = new TextEncoder().encode(text);
    for (; bytes.length >= PIECE; bytes = bytes.subarray(cutOf(bytes))) pieces.push(new TextDecoder().decode(bytes.subarray(0, cutOf(bytes))));
    return [...pieces, new TextDecoder().decode(bytes)];
  };
  const nodesOf = source => {
    const document = new DOMParser().parseFromString(NAMED + source.replace(/^<\?xml[^>]*\?>/, '').replace(/<!DOCTYPE[^>]*>/i, ''), XHTML);
    if (document.querySelector('parsererror')) return null;
    document.normalize();
    // the white space before the document element is numbered as its texts are
    const prolog = /^(?:[^<]|<!--[^]*?-->|<[?!][^>]*>)*/.exec(source)[0];
    let number = prolog.split(/<!--[^]*?-->|<[?!][^>]*>/).filter(Boolean).length;
    // a document element that is not html is a content node too; a CFI has no step for it, so it gives no place
    if (!TRANSPARENT.includes(document.documentElement.localName)) number += 1;
    const nodes = [];
    const walk = (element, steps) => {
      let elements = 0;
      let from = 0;
      for (const child of element.childNodes) {
        if (child.nodeType === Node.TEXT_NODE) {
          for (const text of piecesOf(child.data)) {
            nodes.push({ number: number++, steps: `${steps}/${2 * elements + 1}`, from, text });
            from += text.length;
          }
        } else if (child.nodeType === Node.ELEMENT_NODE) {
          elements += 1;
          from = 0;
          const id = child.getAttribute('id');
          const here = `${steps}/${2 * elements}${id ? `[${id.replace(/[[\](),;=^]/g, '^$&')}]` : ''}`;
          if (SKIPPED.includes(child.localName)) continue;
          if (!TRANSPARENT.includes(child.localName)) nodes.push({ number: number++, steps: here, from: 0, text: null });
          if (!CHILDLESS.includes(child.localName)) walk(child, here);
        }
      }
    };
    walk(document.documentElement, '');
    return nodes;
  };

  // ---- the places, and the draw ----
  const unread = [];
  // an item that shows nothing is not a chapter, and the spine step counts the chapters (_spine_chapters, src/reader.bats)
  const chapters = all(packaged, 'itemref').map(itemref => shownOf(items.get(itemref.getAttribute('idref')))).filter(Boolean);
  const nodes = chapters.flatMap((item, chapter) => {
    const drawing = item.getAttribute('media-type') === 'image/svg+xml';
    const source = named(at(item.getAttribute('href'), packagePath));
    const found = !drawing && source && nodesOf(source);
    if (!found) unread.push(`${chapter}: ${drawing ? 'an SVG' : source === undefined ? 'no entry' : source === null ? 'no text' : 'not well formed'}`);
    return (found || []).map(node => ({ ...node, chapter }));
  });
  const last = node => (node.text === null ? 0 : node.text.length);
  const placeAt = (index, offset) => {
    const node = nodes[index];
    const write = unit => `epubcfi(/6/${2 * (node.chapter + 1)}!${node.steps}${node.text === null ? '' : `:${node.from + unit}`})`;
    const written = { chapter: node.chapter, cfi: write(offset) };
    // the two exceptions of an offset: inside a surrogate pair it is the pair's start, and the border of two texts is the end of the
    // earlier (a pair that starts a text is both)
    const pair = node.text !== null && offset > 0 && offset < node.text.length && node.text.codePointAt(offset - 1) > 0xFFFF;
    const start = pair ? offset - 1 : offset;
    const border = node.text !== null && start === 0 && node.from > 0;
    return {
      ...written,
      ...(border ? { node: nodes[index - 1].number, offset: last(nodes[index - 1]) } : { node: node.number, offset: start }),
      back: write(start),
      exception: pair ? 'pair' : border ? 'border' : null,
    };
  };
  // mulberry32, a 32-bit generator
  let state = seed;
  const below = limit => {
    state = (state + 0x6D2B79F5) | 0;
    let mixed = Math.imul(state ^ (state >>> 15), 1 | state);
    mixed = (mixed + Math.imul(mixed ^ (mixed >>> 7), 61 | mixed)) ^ mixed;
    return Math.floor((((mixed ^ (mixed >>> 14)) >>> 0) / 4294967296) * limit);
  };
  const drawn = new Map();
  // one annotation is kept for a place, so a place is taken once, however it is written
  const take = place => {
    const key = `${place.chapter} ${place.node} ${place.offset}`;
    if (drawn.size < most && !drawn.has(key)) drawn.set(key, place);
  };
  const total = nodes.reduce((sum, node) => sum + last(node) + 1, 0);
  // the places that are exceptions are few among millions, so they have a share of the draw of their own, and are taken first
  const exceptions = nodes.flatMap((node, index) => [
    ...(node.text !== null && node.from > 0 ? [[index, 0]] : []),
    ...[...(node.text ?? '').matchAll(/[\u{10000}-\u{10FFFF}]/gu)].map(pair => [index, pair.index + 1]),
  ]);
  for (let tries = 0; exceptions.length && tries < most / 4; tries++) take(placeAt(...exceptions.splice(below(exceptions.length), 1)[0]));
  if (total <= most) nodes.forEach((node, index) => { for (let offset = 0; offset <= last(node); offset++) take(placeAt(index, offset)); });
  // a node, then an offset in it, so that a long text does not take the whole draw
  else for (let tries = 0; drawn.size < most && tries < 50 * most; tries++) {
    const index = below(nodes.length);
    take(placeAt(index, below(last(nodes[index]) + 1)));
  }
  return { total, places: [...drawn.values()], unread };
}
