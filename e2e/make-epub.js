/**
 * The EPUBs, PNGs, WAVs and masked fonts the specs open are made by tools/test-books, a bats program (quire#1342, quire#1624):
 * this describes one as JSON, runs the program in a scratch directory and reads back what it wrote. The bytes a description names
 * are data nodes ({png}, {wav}, {random}, {encryption}), which the program builds; a Buffer is its hexadecimal digits.
 */

import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('..', import.meta.url));
// the release build: the debug one takes some 20 times as long on a book of 24 MB, and a test's own time holds the making of its books
const built = name => join(root, 'tools/test-books/dist/release', name);

/** The most bytes of a description's text or bytes that stay inside the JSON; more is written to files beside it, in pieces the program reads */
const INLINE = 200000;

/** A description as JSON: a Buffer is { hex }, and bytes over INLINE are { concat } of files of the scratch directory */
function described(value, scratch, files) {
  const pieces = bytes => ({
    concat: Array.from({ length: Math.ceil(bytes.length / INLINE) }, (_, k) => {
      const name = join(scratch, `piece-${files.count++}`);
      writeFileSync(name, bytes.subarray(k * INLINE, (k + 1) * INLINE));
      return { file: name };
    }),
  });
  if (typeof value === 'string') return Buffer.byteLength(value) > INLINE ? pieces(Buffer.from(value)) : value;
  if (Buffer.isBuffer(value) || value instanceof Uint8Array) {
    const bytes = Buffer.from(value);
    return bytes.length > INLINE ? pieces(bytes) : { hex: bytes.toString('hex') };
  }
  if (Array.isArray(value)) return value.map(one => described(one, scratch, files));
  if (value && typeof value === 'object') return Object.fromEntries(Object.entries(value).map(([key, one]) => [key, described(one, scratch, files)]));
  return value;
}

/** What read(scratch) gives once the program has run in a scratch directory where write(scratch) wrote what it reads */
function run(program, write, read) {
  const scratch = mkdtempSync(join(tmpdir(), 'quire-make-epub-'));
  try {
    write(scratch);
    execFileSync(built(program), { cwd: scratch, stdio: ['ignore', 'inherit', 'inherit'] });
    return read(scratch);
  } finally {
    rmSync(scratch, { recursive: true, force: true });
  }
}

/** What make_epub writes to `output` for the description */
const made = (description, output) => run('make_epub',
  scratch => writeFileSync(join(scratch, 'book.json'), JSON.stringify(described(description, scratch, { count: 0 }))),
  scratch => readFileSync(join(scratch, output)));

/** An EPUB made from opts: the archive's bytes. The package's identifier is a random urn:uuid unless opts names one. */
export function makeEpub(opts = {}) {
  const identifier = opts.identifier === undefined ? `urn:uuid:${crypto.randomUUID()}` : opts.identifier;
  return made({ ...opts, identifier }, 'book.epub');
}

/** The bytes a data node names */
export function bytesOf(node) {
  return made({ bytes: node }, 'made.bin');
}

/**
 * A ZIP archive of entries: [{ name, data, store?, damaged?, method? }] (method claims one that the bytes are not in), and the quirks of
 * the archives real tools make (quire#433), which tools/test-books/src/zip.bats says more of:
 * - descriptor: 'signed' or 'bare', the sizes and CRC after the data, with the descriptor's signature or without it
 * - utf8: the name is flagged UTF-8
 * - localExtras, centralExtras: the extra fields of each header: 'timestamp', 'unix', 'sizes' (ZIP64's) or { id, zeros }, so many zero bytes
 * - localName: the name in the local header, when it is not the central directory's
 * - crc: the CRC both headers say, when it is not the data's
 * - directory: a directory's entry, which has no data
 * - zip64: the sizes in a ZIP64 extra field of the central directory
 * and of the archive: { comment, zip64End } (a ZIP64 end record and its locator)
 */
export function makeZip(entries, archive = {}) {
  return bytesOf({ ...archive, zip: entries });
}

/** The entries of a ZIP archive, in its own order: [{ name, data, store }]; data is null for an entry that cannot be inflated */
export function readZip(zip) {
  return run('read_zip', scratch => writeFileSync(join(scratch, 'archive.zip'), zip), scratch =>
    JSON.parse(readFileSync(join(scratch, 'entries.json'), 'utf8')).map(({ name, store, data }, k) => (
      { name: Buffer.from(name, 'hex').toString('utf8'), store, data: data ? readFileSync(join(scratch, `entry-${k}`)) : null })));
}

/** A 1x1 red PNG */
export const TINY_PNG = { png: { kind: 'solid', width: 1, height: 1, red: 255, green: 0, blue: 0 } };

/** A WAV of silence: seconds of 8 kHz, 16-bit mono zeros (Playwright's Chromium plays WAV, it has no AAC) */
export function silentWav(seconds) {
  return { wav: { samples: Math.round(seconds * 8000) } };
}

/** A PNG of width by height pixels, all of one colour: a fixed layout's page image; with noise, one that does not compress */
export function solidPng(width, height, [red, green, blue] = [40, 90, 160], { noise = false } = {}) {
  return { png: { kind: noise ? 'noise' : 'solid', width, height, red, green, blue } };
}

/** A PNG with an alpha channel: black ink on no ground, as a typeset equation's image is */
export function blackOnTransparentPng(width, height) {
  return { png: { kind: 'ink', width, height } };
}

/** n bytes that look random and are the same each time; seed is a whole number from 1 to 2147483647, the program's own when it is not given */
export function randomBytes(count, seed) {
  return { random: { count, seed } };
}

/** META-INF/encryption.xml for the resources items names, each { uri, algorithm } */
export function encryptionXml(items, { keyInfo = '', namespaces = '' } = {}) {
  return { encryption: { items, keyInfo, namespaces } };
}
