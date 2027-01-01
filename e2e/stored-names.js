// The names stored choices are kept by, and records made with them or with the numbers of before names
// (quire#1632, quire#1633, keyword: stored choice). Written out here, not read from src/choices.bats, so that a name
// changed there is seen.

import { chunk, chunksOf } from './legacy-library.js';

/** The name of each choice a backup's settings hold, by its frozen number */
export const NAMES = {
  font: ['literata', 'inter', 'book', 'atkinson'],
  theme: ['auto', 'light', 'sepia', 'dark', 'night', 'grey'],
  align: ['ragged', 'justified'],
  hyphens: ['off', 'on'],
  dimImages: ['as-they-are', 'dimmed'],
  tapZones: ['sides', 'forward', 'one-hand'],
  volumeKeys: ['volume', 'turn-pages'],
  footerReadout: ['pages-left', 'page-of-pages', 'chapter-of-chapters', 'time-left-in-chapter', 'time-left-in-book'],
  scrolled: ['pages', 'scroll', 'by-book'],
  columns: ['auto', 'one', 'two'],
  ruby: ['hidden', 'shown'],
  publisherSizes: ['in-proportion', 'as-published'],
  bookStyles: ['on', 'off'],
  look: ['device', 'material', 'hig', 'adwaita', 'fluent'],
  readingRuler: ['off', 'underline', 'grey-bar', 'shade', 'lightbox'],
  readingRulerLines: ['one', 'three', 'five'],
  sort: ['last-opened', 'title', 'author', 'date-added', 'series'],
  libraryGrid: ['list', 'grid'],
  libraryFilter: ['all', 'unread', 'being-read', 'finished'],
};
export const SHELVES = ['shelf', 'hidden', 'archived', 'trash'];
const COVERS = ['none', 'png', 'jpeg', 'gif', 'svg', 'webp', 'jxl'];
const DIRECTIONS = ['unset', 'ltr', 'rtl', 'auto'];

export const i32 = number => [0, 8, 16, 24].map(shift => (number >> shift) & 255);
export const letters = text => [...new TextEncoder().encode(text)];
/** A name as a record of bytes holds it: its length, a byte, and its bytes */
export const named = name => [letters(name).length, ...letters(name)];

/** A book's record with these choices: a number of its shelf, its cover and its directions where given, and its names (the
    shelf's, the cover's, the title's direction's and the author's direction's, null where there is none), and its header's two
    versions, the format's and the least that reads it */
export function bookRecord(record, { shelf, cover, directions, names, version = 1 }) {
  const changed = { SHLF: [0, shelf], SIZE: [4, cover], tdir: [0, directions] };
  const chunks = chunksOf(record).filter(one => one.tag !== 'name').map(one => {
    const [at, number] = changed[one.tag] ?? [0, undefined];
    if (number === undefined) return one;
    const data = one.bytes.slice(8, -4);
    data.splice(at, 4, ...i32(number));
    return { tag: one.tag, bytes: chunk(one.tag, data) };
  });
  if (names) {
    const written = names.flatMap(name => (name === null ? [0] : named(name)));
    chunks.push({ tag: 'name', bytes: chunk('name', [written.length, ...written]) });
  }
  const end = chunks.filter(one => one.tag === 'IEND');
  const rest = chunks.filter(one => one.tag !== 'IEND').sort((a, b) => (a.tag < b.tag ? -1 : 1));
  return [...record.slice(0, 5), version, version, ...[...rest, ...end].flatMap(one => one.bytes)];
}

/** A record's choices as they are stored: the numbers and the bytes of the names */
export function storedChoices(record) {
  const data = tag => chunksOf(record).find(one => one.tag === tag)?.bytes.slice(8, -4) ?? [];
  return { shelf: data('SHLF').slice(0, 4), cover: data('SIZE').slice(4, 8), directions: data('tdir'), names: data('name').slice(1) };
}

/** The four names a record holds, '' where there is none */
export function storedNames(record) {
  const { names } = storedChoices(record);
  const out = [];
  for (let at = 0; out.length < 4; at += 1 + (names[at] ?? 0)) out.push(String.fromCharCode(...names.slice(at + 1, at + 1 + (names[at] ?? 0))));
  return out;
}

/** A record whose choices are all names, as a Quire of before names wrote it: each its number, and no name */
export function numbered(record) {
  const [shelf, cover, title, author] = storedNames(record);
  const numbers = [SHELVES.indexOf(shelf), COVERS.indexOf(cover), DIRECTIONS.indexOf(title), DIRECTIONS.indexOf(author)];
  if (numbers.includes(-1)) throw new Error(`a choice of the record is not a name: ${JSON.stringify([shelf, cover, title, author])}`);
  return bookRecord(record, { shelf: numbers[0], cover: numbers[1], directions: numbers[2] + 4 * numbers[3], names: [null, null, null, null] });
}
