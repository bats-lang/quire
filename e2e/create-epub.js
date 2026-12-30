/**
 * Minimal EPUB creator for e2e testing.
 *
 * Builds a valid EPUB 3 file (which is a ZIP archive) from scratch
 * using Node.js zlib for deflate compression. No external dependencies.
 */

import { createHash } from 'node:crypto';
import { posix } from 'node:path';
import { deflateRawSync, deflateSync, inflateRawSync } from 'node:zlib';

// CRC-32 lookup table
const crcTable = (() => {
  const table = new Uint32Array(256);
  for (let n = 0; n < 256; n++) {
    let c = n;
    for (let k = 0; k < 8; k++) {
      c = (c & 1) ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
    }
    table[n] = c;
  }
  return table;
})();

function crc32(buf) {
  let crc = 0xFFFFFFFF;
  for (let i = 0; i < buf.length; i++) {
    crc = crcTable[(crc ^ buf[i]) & 0xFF] ^ (crc >>> 8);
  }
  return (crc ^ 0xFFFFFFFF) >>> 0;
}

function toBytes(str) {
  return Buffer.from(str, 'utf-8');
}

/**
 * Create a ZIP file from an array of { name, data, store } entries.
 * If store is true, the entry is stored uncompressed (required for mimetype).
 */
export function createZip(entries) {
  const localHeaders = [];
  const centralEntries = [];
  let offset = 0;

  for (const entry of entries) {
    const nameBytes = toBytes(entry.name);
    const rawData = typeof entry.data === 'string' ? toBytes(entry.data) : entry.data;
    const crc = crc32(rawData);
    const uncompressedSize = rawData.length;

    let compressedData;
    let method;
    if (entry.method) {
      // data marked as compressed by another method (12 is bzip2), as the zip's headers
      // say it is, whatever the bytes are
      compressedData = rawData;
      method = entry.method;
    } else if (entry.damaged) {
      // deflated data that cannot be inflated: a block of the reserved
      // type (BTYPE 3), as a damaged file has
      compressedData = Buffer.from([0xff, 0xff, 0xff, 0xff]);
      method = 8;
    } else if (entry.store) {
      compressedData = rawData;
      method = 0; // stored
    } else {
      compressedData = deflateRawSync(rawData);
      method = 8; // deflate
    }
    const compressedSize = compressedData.length;

    // Local file header (30 bytes + name + data)
    const local = Buffer.alloc(30 + nameBytes.length + compressedData.length);
    local.writeUInt32LE(0x04034B50, 0);   // signature
    local.writeUInt16LE(20, 4);            // version needed
    local.writeUInt16LE(0, 6);             // flags
    local.writeUInt16LE(method, 8);        // compression method
    local.writeUInt16LE(0, 10);            // mod time
    local.writeUInt16LE(0, 12);            // mod date
    local.writeUInt32LE(crc, 14);          // crc-32
    local.writeUInt32LE(compressedSize, 18);
    local.writeUInt32LE(uncompressedSize, 22);
    local.writeUInt16LE(nameBytes.length, 26);
    local.writeUInt16LE(0, 28);            // extra field length
    nameBytes.copy(local, 30);
    compressedData.copy(local, 30 + nameBytes.length);

    // Central directory entry (46 bytes + name)
    const central = Buffer.alloc(46 + nameBytes.length);
    central.writeUInt32LE(0x02014B50, 0);  // signature
    central.writeUInt16LE(20, 4);          // version made by
    central.writeUInt16LE(20, 6);          // version needed
    central.writeUInt16LE(0, 8);           // flags
    central.writeUInt16LE(method, 10);     // compression method
    central.writeUInt16LE(0, 12);          // mod time
    central.writeUInt16LE(0, 14);          // mod date
    central.writeUInt32LE(crc, 16);        // crc-32
    central.writeUInt32LE(compressedSize, 20);
    central.writeUInt32LE(uncompressedSize, 24);
    central.writeUInt16LE(nameBytes.length, 28);
    central.writeUInt16LE(0, 30);          // extra field length
    central.writeUInt16LE(0, 32);          // comment length
    central.writeUInt16LE(0, 34);          // disk number start
    central.writeUInt16LE(0, 36);          // internal attrs
    central.writeUInt32LE(0, 38);          // external attrs
    central.writeUInt32LE(offset, 42);     // local header offset
    nameBytes.copy(central, 46);

    localHeaders.push(local);
    centralEntries.push(central);
    offset += local.length;
  }

  const centralDirOffset = offset;
  const centralDirSize = centralEntries.reduce((s, e) => s + e.length, 0);

  // End of central directory record (22 bytes)
  const eocd = Buffer.alloc(22);
  eocd.writeUInt32LE(0x06054B50, 0);       // signature
  eocd.writeUInt16LE(0, 4);                // disk number
  eocd.writeUInt16LE(0, 6);                // disk with central dir
  eocd.writeUInt16LE(entries.length, 8);   // entries on this disk
  eocd.writeUInt16LE(entries.length, 10);  // total entries
  eocd.writeUInt32LE(centralDirSize, 12);
  eocd.writeUInt32LE(centralDirOffset, 16);
  eocd.writeUInt16LE(0, 20);               // comment length

  return Buffer.concat([...localHeaders, ...centralEntries, eocd]);
}

/**
 * Re-package an existing EPUB (ZIP) file using our createZip.
 * Reads all entries from the source ZIP, decompresses any deflated entries,
 * and re-creates the ZIP with our implementation.
 * The mimetype entry is stored uncompressed; all others are deflated.
 *
 * @param {Buffer} zipData - Raw ZIP file bytes
 * @returns {Buffer} Re-packaged ZIP file
 */
export function repackageEpub(zipData) {
  // Parse central directory from the end of the ZIP
  // Find EOCD signature (0x06054b50) scanning backwards
  let eocdOff = -1;
  for (let i = zipData.length - 22; i >= 0; i--) {
    if (zipData.readUInt32LE(i) === 0x06054B50) {
      eocdOff = i;
      break;
    }
  }
  if (eocdOff < 0) throw new Error('No EOCD found');

  const entryCount = zipData.readUInt16LE(eocdOff + 10);
  const cdSize = zipData.readUInt32LE(eocdOff + 12);
  const cdOffset = zipData.readUInt32LE(eocdOff + 16);

  const entries = [];
  let pos = cdOffset;
  for (let i = 0; i < entryCount; i++) {
    if (zipData.readUInt32LE(pos) !== 0x02014B50) throw new Error('Bad CD entry');
    const method = zipData.readUInt16LE(pos + 10);
    const crc = zipData.readUInt32LE(pos + 16);
    const csize = zipData.readUInt32LE(pos + 20);
    const usize = zipData.readUInt32LE(pos + 24);
    const nameLen = zipData.readUInt16LE(pos + 28);
    const extraLen = zipData.readUInt16LE(pos + 30);
    const commentLen = zipData.readUInt16LE(pos + 32);
    const localOff = zipData.readUInt32LE(pos + 42);
    const name = zipData.subarray(pos + 46, pos + 46 + nameLen).toString('utf-8');

    // Read data from local file header
    const localNameLen = zipData.readUInt16LE(localOff + 26);
    const localExtraLen = zipData.readUInt16LE(localOff + 28);
    const dataOff = localOff + 30 + localNameLen + localExtraLen;
    const compressedData = zipData.subarray(dataOff, dataOff + csize);

    let data;
    if (method === 0) {
      data = Buffer.from(compressedData); // stored — copy as-is
    } else if (method === 8) {
      data = inflateRawSync(compressedData); // deflated — decompress
    } else {
      throw new Error(`Unsupported compression method ${method}`);
    }

    // mimetype must be stored uncompressed per EPUB spec.
    // Images should be stored (uncompressed) to match original behavior —
    // Quire's try_set_image only handles stored images (compression=0).
    const isImage = /\.(jpg|jpeg|png|gif|svg)$/i.test(name);
    const shouldStore = name === 'mimetype' || (method === 0 && isImage);
    entries.push({ name, data, store: shouldStore });
    pos += 46 + nameLen + extraLen + commentLen;
  }

  return createZip(entries);
}

/**
 * Generate a paragraph of filler text for multi-page content.
 */
function loremParagraph(seed) {
  const paragraphs = [
    'The morning sun cast long shadows across the ancient courtyard, where ivy crept along weathered stone walls that had stood for centuries. Birds sang from the tall oaks that lined the garden path, their melodies weaving through the cool autumn air. A gentle breeze carried the scent of fallen leaves and distant rain.',
    'In the library, rows upon rows of leather-bound volumes stretched from floor to ceiling, their spines gilded with titles in languages both familiar and forgotten. The reading lamps cast pools of warm light across the polished oak tables where scholars bent over manuscripts, their pens scratching softly against parchment.',
    'The village market bustled with activity as merchants called out their wares from colorful stalls draped in embroidered cloth. Fresh bread, ripe fruit, and fragrant spices filled the air with an intoxicating blend of aromas. Children darted between the crowds, laughing and chasing after each other.',
    'Beyond the harbor, the sea stretched endlessly toward the horizon, its surface shifting between shades of deep blue and emerald green. Fishing boats bobbed gently at their moorings, their hulls painted in bright primary colors that reflected in the rippling water below.',
    'The mountain path wound upward through dense forest, where ancient trees formed a canopy so thick that only scattered beams of sunlight penetrated to the mossy ground below. Each step revealed new wonders: delicate wildflowers, chattering squirrels, and the distant sound of a waterfall.',
    'As twilight descended, the city transformed into a tapestry of light. Street lamps flickered to life along cobblestone lanes, and windows glowed with the warm amber of candlelight. The evening air carried the sound of distant music, laughter from open doorways, and the gentle hum of conversation.',
    'The old clockmaker worked with meticulous precision, his magnifying glass revealing the intricate dance of gears and springs within the antique timepiece. Each component had been crafted by hand generations ago, and he treated every one with the reverence it deserved.',
    'Rain drummed steadily against the windowpanes as the storm rolled across the valley. Lightning illuminated the landscape in brief, brilliant flashes, revealing the swollen river that rushed between the banks. Thunder echoed off the surrounding hills like the voice of the mountain itself.',
  ];
  return paragraphs[seed % paragraphs.length];
}

/**
 * Create a minimal EPUB file with the given options.
 *
 * @param {object} opts
 * @param {string} opts.title - Book title
 * @param {string} opts.author - Book author
 * @param {number} opts.chapters - Number of chapters (default 3)
 * @param {number} opts.paragraphsPerChapter - Paragraphs per chapter (default 12)
 * @param {string|null} opts.language - The OPF's dc:language (default "en"; null leaves it out)
 * @param {string} opts.metadata - More of the OPF's metadata, as XML
 * @param {number[]} opts.damagedChapters - Chapters (from 1) whose data cannot be inflated
 * @param {Buffer} opts.coverBytes - The cover image's bytes (a PNG), in place of the tiny default one
 * @param {object[]} opts.rawChapters - Chapters given whole: each {body, file?, images?, lang?,
 *   dir? (the direction on its html element), head? (more of its head, such as a viewport meta), itemref? (its itemref's properties),
 *   bodyAttributes? (its body element's attributes, as XML)}
 *   absent? (the manifest names it, the archive has no entry for it), entry? (the archive's
 *   entry name, when it is not the file's href resolved against the package)
 * @param {object[]} opts.metaInf - More files of META-INF, each {name, data}: an
 *   encryption.xml (encryptionXml), a license.lcpl, a sinf.xml, a rights.xml
 * @param {boolean} opts.encryptedChapters - The chapters' bytes are replaced by random
 *   ones, as an encrypted chapter's are (named by the encryption.xml of metaInf)
 * @param {string} opts.opfDir - Where the package document is (default "OEBPS"); the manifest's hrefs are relative to it
 * @param {string} opts.opfName - The package document's name (default "content.opf")
 * @param {string} opts.navHref - The nav document's href (default "nav.xhtml")
 * @param {boolean} opts.damagedPackage - The package document (OPF) cannot be inflated
 * @returns {Buffer} EPUB file contents
 */
// Minimal 1x1 red PNG (68 bytes) for testing image rendering
export const TINY_PNG = Buffer.from(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8D4HwAFBQIAX8jx0gAAAABJRU5ErkJggg==',
  'base64'
);

/**
 * A WAV file of silence: seconds of 8 kHz, 16-bit mono zeros. Playwright's
 * Chromium plays WAV (it has no AAC), so a book's narration in the tests
 * is one of these.
 */
export function silentWav(seconds) {
  const rate = 8000;
  const dataSize = Math.round(seconds * rate) * 2;
  const wav = Buffer.alloc(44 + dataSize);
  wav.write('RIFF', 0, 'ascii');
  wav.writeUInt32LE(36 + dataSize, 4);
  wav.write('WAVE', 8, 'ascii');
  wav.write('fmt ', 12, 'ascii');
  wav.writeUInt32LE(16, 16);        // the fmt chunk's size
  wav.writeUInt16LE(1, 20);         // PCM
  wav.writeUInt16LE(1, 22);         // mono
  wav.writeUInt32LE(rate, 24);
  wav.writeUInt32LE(rate * 2, 28);  // bytes a second
  wav.writeUInt16LE(2, 32);         // bytes a sample
  wav.writeUInt16LE(16, 34);        // bits a sample
  wav.write('data', 36, 'ascii');
  wav.writeUInt32LE(dataSize, 40);
  return wav;
}

/**
 * A PNG of width by height pixels, all of one colour (r, g, b): a fixed
 * layout's page image, whose shape the tests measure; with noise, one that
 * does not compress.
 */
export function solidPng(width, height, [r, g, b] = [40, 90, 160], { noise = false } = {}) {
  const row = Buffer.alloc(1 + 3 * width);
  for (let x = 0; x < width; x++) { row[1 + 3 * x] = r; row[2 + 3 * x] = g; row[3 + 3 * x] = b; }
  // noise: every byte of every row pseudo-random (the same each time), so the
  // PNG does not compress and is as large as the photographs of a real book
  let seed = 12345;
  const rows = Array.from({ length: height }, () => {
    if (!noise) return row;
    const own = Buffer.from(row);
    for (let k = 1; k < own.length; k++) { seed = (seed * 1103515245 + 12345) >>> 0; own[k] = seed >>> 24; }
    return own;
  });
  const raw = Buffer.concat(rows);
  const chunk = (type, data) => {
    const length = Buffer.alloc(4);
    length.writeUInt32BE(data.length);
    const body = Buffer.concat([Buffer.from(type, 'latin1'), data]);
    const crc = Buffer.alloc(4);
    crc.writeUInt32BE(crc32(body));
    return Buffer.concat([length, body, crc]);
  };
  const header = Buffer.alloc(13);
  header.writeUInt32BE(width, 0);
  header.writeUInt32BE(height, 4);
  header[8] = 8; // bit depth
  header[9] = 2; // colour type: RGB
  return Buffer.concat([
    Buffer.from([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]),
    chunk('IHDR', header), chunk('IDAT', deflateSync(raw)), chunk('IEND', Buffer.alloc(0)),
  ]);
}

export const IDPF_ALGORITHM = 'http://www.idpf.org/2008/embedding';
export const ADOBE_ALGORITHM = 'http://ns.adobe.com/pdf/enc#RC';

/**
 * A font masked as the EPUB OCF names (section 4.1.2), written here
 * independently of the app's: IDPF xors the first 1040 bytes with the
 * SHA-1 of the identifier without white space (20 bytes, going round),
 * Adobe the first 1024 with the 16 bytes of the identifier's UUID.
 * The same call unmasks.
 */
export function obfuscateFont(data, algorithm, identifier) {
  const key = algorithm === 'idpf'
    ? createHash('sha1').update(identifier.replace(/[ \t\r\n]/g, ''), 'utf8').digest()
    : Buffer.from(identifier.replace(/^urn:uuid:/, '').replace(/-/g, ''), 'hex');
  const masked = Buffer.from(data);
  const count = Math.min(masked.length, algorithm === 'idpf' ? 1040 : 1024);
  for (let i = 0; i < count; i++) masked[i] ^= key[i % key.length];
  return masked;
}

/**
 * A PNG of width by height pixels with an alpha channel: a black bar along
 * the foot of the left half and a black bar down the right half's middle,
 * the rest fully transparent, as a typeset equation's image is (black ink,
 * no ground). `inked` is the count of its black pixels.
 */
export function blackOnTransparentPng(width, height) {
  const rows = [];
  let inked = 0;
  for (let y = 0; y < height; y++) {
    const row = Buffer.alloc(1 + 4 * width); // filter 0, then RGBA: black, alpha 0 or 255
    for (let x = 0; x < width; x++) {
      const ink = (y >= height - 3 && x < width / 2) || (x >= width / 2 && x < width / 2 + 3);
      if (ink) { row[1 + 4 * x + 3] = 255; inked++; }
    }
    rows.push(row);
  }
  const chunk = (type, data) => {
    const length = Buffer.alloc(4);
    length.writeUInt32BE(data.length);
    const body = Buffer.concat([Buffer.from(type, 'latin1'), data]);
    const crc = Buffer.alloc(4);
    crc.writeUInt32BE(crc32(body));
    return Buffer.concat([length, body, crc]);
  };
  const header = Buffer.alloc(13);
  header.writeUInt32BE(width, 0);
  header.writeUInt32BE(height, 4);
  header[8] = 8; // bit depth
  header[9] = 6; // colour type: RGBA
  return Buffer.concat([
    Buffer.from([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]),
    chunk('IHDR', header), chunk('IDAT', deflateSync(Buffer.concat(rows))), chunk('IEND', Buffer.alloc(0)),
  ]);
}

/**
 * META-INF/encryption.xml (OCF 3.3 section 4.1) for the resources
 * items names, each {uri, algorithm}; more is inside the first
 * EncryptedData's KeyInfo (an ADEPT resource, say), and namespaces are
 * more attributes of the root.
 */
export function encryptionXml(items, { keyInfo = '', namespaces = '' } = {}) {
  const data = items.map(({ uri, algorithm }, k) => `  <enc:EncryptedData>
    <enc:EncryptionMethod Algorithm="${algorithm}"/>
${k === 0 && keyInfo ? `    ${keyInfo}\n` : ''}    <enc:CipherData><enc:CipherReference URI="${uri}"/></enc:CipherData>
  </enc:EncryptedData>
`).join('');
  return `<?xml version="1.0" encoding="UTF-8"?>
<encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container" xmlns:enc="http://www.w3.org/2001/04/xmlenc#"${namespaces}>
${data}</encryption>`;
}

/** n bytes that look random and are the same each time (xorshift32 from seed) */
export function randomBytes(n, seed = 0x9e3779b9) {
  const out = Buffer.alloc(n);
  let x = seed >>> 0 || 1;
  for (let i = 0; i < n; i++) {
    x ^= x << 13; x >>>= 0;
    x ^= x >>> 17;
    x ^= x << 5; x >>>= 0;
    out[i] = x & 0xff;
  }
  return out;
}

export function createEpub(opts = {}) {
  const title = opts.title || 'Test Book';
  const author = opts.author || 'Test Author';
  const numChapters = opts.chapters || 3;
  const parasPerChapter = opts.paragraphsPerChapter || 12;
  const coverImage = opts.coverImage || false;
  const svgCover = opts.svgCover || false;
  // array of {body, images?, lang?, overlay?}: overlay is a Media
  // Overlay's SMIL, kept as chapterN.smil and named by the chapter's
  // manifest item
  const rawChapters = opts.rawChapters || null;
  const language = opts.language === undefined ? 'en' : opts.language;
  // opts.epub2: an EPUB 2.0 package (OPF 2.0, XHTML 1.1, an NCX and no
  // nav document), as books made before EPUB 3 are
  const epub2 = !!opts.epub2;
  const useNcx = opts.ncx || epub2;
  const doctype = epub2
    ? '<!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.1//EN" "http://www.w3.org/TR/xhtml11/DTD/xhtml11.dtd">'
    : '<!DOCTYPE html>';
  const uid = crypto.randomUUID();
  // opts.identifier: the package's unique identifier as written (default a urn:uuid)
  const identifier = opts.identifier !== undefined ? opts.identifier : `urn:uuid:${uid}`;
  // opts.opfDir / opts.opfName: where the package document is (default
  // OEBPS/content.opf); every href of the manifest is relative to it, and
  // opts.navHref is the nav document's (default nav.xhtml). The zip entry of
  // an href is its URL decoded and normalised ("./", "../", "%20"), as a
  // reader that follows the URL standard names it.
  const opfDir = opts.opfDir === undefined ? 'OEBPS' : opts.opfDir;
  const opfName = opts.opfName || 'content.opf';
  const navHref = opts.navHref || 'nav.xhtml';
  const inBook = href => posix.join(opfDir, decodeURIComponent(href));
  // opts.obfuscatedFonts: [{ name, data, algorithm, mediaType }] fonts the package masks (OCF 3.3 section
  // 4.1.2): algorithm 'idpf' or 'adobe' masks data with the key of the identifier, any other string is
  // the algorithm's URI and leaves data as it is (an encryption Quire cannot undo); listed in encryption.xml
  const fonts = (opts.obfuscatedFonts || []).map(f => ({
    ...f,
    data: f.algorithm === 'idpf' || f.algorithm === 'adobe' ? obfuscateFont(f.data, f.algorithm, identifier) : f.data,
    uri: f.algorithm === 'idpf' ? IDPF_ALGORITHM : f.algorithm === 'adobe' ? ADOBE_ALGORITHM : f.algorithm,
  }));
  const extraFiles = [...(opts.extraFiles || []), ...fonts.map(f => ({ name: f.name, data: f.data, mediaType: f.mediaType || 'font/otf', store: true }))];
  const metaInf = [...(opts.metaInf || []), ...(fonts.length ? [{ name: 'encryption.xml', data: encryptionXml(fonts.map(f => ({ uri: inBook(f.name), algorithm: f.uri }))) }] : [])];

  // mimetype must be first entry, stored uncompressed
  const mimetype = 'application/epub+zip';

  // container.xml
  const containerXml = `<?xml version="1.0" encoding="UTF-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="${posix.join(opfDir, opfName)}" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>`;

  // Build manifest and spine items
  let manifestItems = '';
  let spineItems = '';
  const chapters = [];

  // SVG cover wrap page (like real-world EPUBs that use <svg><image> for covers)
  if (svgCover) {
    manifestItems += `    <item id="coverpage-wrapper" href="wrap0000.xhtml" media-type="application/xhtml+xml" properties="svg"/>\n`;
    manifestItems += `    <item id="cover-img" href="images/cover.png" media-type="image/png" properties="cover-image"/>\n`;
    spineItems += `    <itemref idref="coverpage-wrapper"/>\n`;
  }

  const effectiveChapters = rawChapters ? rawChapters.length : numChapters;
  // opts.extraSpine: [{ id, href, mediaType, data, fallback }] spine items
  // of other kinds (EPUB 2's DTBook or OEB 1 documents, which name an
  // XHTML fallback by its manifest id), after the chapters
  const extraSpine = opts.extraSpine || [];
  const overlays = [];
  for (let i = 1; i <= effectiveChapters; i++) {
    const overlay = rawChapters && rawChapters[i - 1] && rawChapters[i - 1].overlay;
    if (overlay) {
      manifestItems += `    <item id="mo${i}" href="chapter${i}.smil" media-type="application/smil+xml"/>\n`;
      overlays.push({ name: inBook(`chapter${i}.smil`), data: overlay });
    }
    // a raw chapter's own file name (a corrected book names its chapters the same
    // however it numbers them), else chapter<i>.xhtml
    const file = (rawChapters && rawChapters[i - 1] && rawChapters[i - 1].file) || `chapter${i}.xhtml`;
    // a raw chapter's manifest properties (mathml, svg: EPUB 3.3 section 3.4.4)
    const properties = rawChapters && rawChapters[i - 1] && rawChapters[i - 1].properties;
    manifestItems += `    <item id="ch${i}" href="${file}" media-type="application/xhtml+xml"${properties ? ` properties="${properties}"` : ''}${overlay ? ` media-overlay="mo${i}"` : ''}/>\n`;
    // a raw chapter's itemref properties (rendition:layout-pre-paginated, say)
    const itemref = rawChapters && rawChapters[i - 1] && rawChapters[i - 1].itemref;
    spineItems += `    <itemref idref="ch${i}"${itemref ? ` properties="${itemref}"` : ''}/>\n`;

    let xhtml;
    if (rawChapters && rawChapters[i - 1]) {
      // Use raw body content provided by the caller
      const rawBody = rawChapters[i - 1].body;
      // a chapter's own language, on its html element as EPUBs put it
      const lang = rawChapters[i - 1].lang;
      const langAttrs = (lang ? ` xml:lang="${lang}" lang="${lang}"` : '') + (rawChapters[i - 1].dir ? ` dir="${rawChapters[i - 1].dir}"` : '');
      xhtml = `<?xml version="1.0" encoding="UTF-8"?>
${doctype}
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"${langAttrs}>
<head><title>Chapter ${i}</title>${rawChapters[i - 1].head || ''}</head>
<body${rawChapters[i - 1].bodyAttributes ? ` ${rawChapters[i - 1].bodyAttributes}` : ''}>
${rawBody}
</body>
</html>`;
    } else {
      // Generate chapter XHTML with enough text to fill multiple pages
      let body = '';
      if (coverImage && i === 1) {
        body += `<img src="images/cover.png" alt="Cover" />\n`;
      }
      body += `<h1>Chapter ${i}</h1>\n`;
      for (let p = 0; p < parasPerChapter; p++) {
        body += `      <p>${loremParagraph(i * 100 + p)}</p>\n`;
      }
      xhtml = `<?xml version="1.0" encoding="UTF-8"?>
${doctype}
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
<head><title>Chapter ${i}</title></head>
<body>
      ${body}
</body>
</html>`;
    }
    // opts.damagedChapters: the chapters (from 1) whose data cannot be read
    // a raw chapter that is absent is named by the manifest and has no entry in the archive
    if (!(rawChapters && rawChapters[i - 1] && rawChapters[i - 1].absent)) {
      chapters.push({ name: (rawChapters && rawChapters[i - 1] && rawChapters[i - 1].entry) || inBook(file), data: xhtml, damaged: (opts.damagedChapters || []).includes(i) });
    }
  }

  // opts.extraImages are manifest items, as an EPUB must declare what it holds
  (opts.extraImages || []).forEach((img, k) => {
    const type = /\.png$/i.test(img.name) ? 'image/png' : /\.jpe?g$/i.test(img.name) ? 'image/jpeg' : /\.svg$/i.test(img.name) ? 'image/svg+xml' : null;
    if (type) manifestItems += `    <item id="extra-img${k}" href="${img.name}" media-type="${type}"/>\n`;
  });
  for (const item of extraSpine) {
    manifestItems += `    <item id="${item.id}" href="${item.href}" media-type="${item.mediaType}"${item.fallback ? ` fallback="${item.fallback}"` : ''}/>\n`;
    spineItems += `    <itemref idref="${item.id}"/>\n`;
    chapters.push({ name: inBook(item.href), data: item.data });
  }

  // Add cover image if requested (EPUB3: properties="cover-image")
  if (coverImage) {
    manifestItems += `    <item id="cover-img" href="images/cover.png" media-type="image/png"${epub2 ? '' : ' properties="cover-image"'}/>\n`;
  }

  // Build TOC nav document
  // opts.toc: [{ label, href, children }] replaces the one entry per chapter
  const tocTree = opts.toc || Array.from({ length: numChapters }, (_, k) =>
    ({ label: `Chapter ${k + 1}`, href: `chapter${k + 1}.xhtml` }));
  const navLis = (es) => es.map(e => `<li><a href="${e.href}">${e.label}</a>` +
    (e.children ? `<ol>${navLis(e.children)}</ol>` : '') + '</li>\n').join('');
  const tocItems = navLis(tocTree);
  // opts.pageList: [{ label, href }] the print edition's pages
  const pageList = opts.pageList || [];
  // opts.landmarks: [{ type, label, href }] the landmarks nav (EPUB 3.3
  // 5.4.1.2), type an epub:type such as bodymatter or toc
  const landmarks = opts.landmarks || [];
  // opts.guide: [{ type, title, href }] the OPF's <guide> (EPUB 2)
  const guide = opts.guide || [];
  let ncxOrder = 0;
  const ncxPoints = (es) => es.map(e => `<navPoint id="np${++ncxOrder}" playOrder="${ncxOrder}">` +
    `<navLabel><text>${e.label}</text></navLabel><content src="${e.href}"/>` +
    (e.children ? ncxPoints(e.children) : '') + '</navPoint>\n').join('');
  const tocNcx = `<?xml version="1.0" encoding="UTF-8"?>
<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
<head><meta name="dtb:uid" content="${identifier}"/></head><docTitle><text>${title}</text></docTitle>
<navMap>
${opts.ncxNavMap !== undefined ? opts.ncxNavMap : ncxPoints(tocTree)}</navMap>
${pageList.length ? `<pageList>${pageList.map((e, k) => `<pageTarget id="pt${k}" type="normal" value="${k + 1}">` +
    `<navLabel><text>${e.label}</text></navLabel><content src="${e.href}"/></pageTarget>`).join('\n')}</pageList>\n` : ''}</ncx>`;

  const navXhtml = `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
<head><title>Table of Contents</title></head>
<body>
  <nav epub:type="toc">
    <ol>
${tocItems}    </ol>
  </nav>
${pageList.length ? `  <nav epub:type="page-list" hidden="">\n    <ol>\n${navLis(pageList)}    </ol>\n  </nav>\n` : opts.emptyPageNav ? `  <nav epub:type="page-list" hidden="">\n    <ol>\n    </ol>\n  </nav>\n` : ''}${landmarks.length ? `  <nav epub:type="landmarks" hidden="">\n    <ol>\n${landmarks.map(e => `<li><a epub:type="${e.type}"${e.href === undefined ? '' : ` href="${e.href}"`}>${e.label}</a></li>\n`).join('')}    </ol>\n  </nav>\n` : ''}</body>
</html>`;

  // opts.extraFiles: [{ name, data, mediaType, store }] more manifest
  // items, deflated unless store
  for (const [k, f] of extraFiles.entries()) {
    manifestItems += `    <item id="x${k}" href="${f.name}" media-type="${f.mediaType}"/>\n`;
  }
  // opts.manifestOnly: [{ name, mediaType }] manifest items the archive has no entry for (a book that lost a file)
  for (const [k, f] of (opts.manifestOnly || []).entries()) {
    manifestItems += `    <item id="y${k}" href="${f.name}" media-type="${f.mediaType}"/>\n`;
  }
  // opts.ncx: an EPUB 2 table of contents (toc.ncx, named by the spine)
  if (useNcx) {
    manifestItems += `    <item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>\n`;
    // opts.alsoNav: a nav document too (a package that says 2.0 and has one)
    if (opts.alsoNav) manifestItems += `    <item id="nav" href="${navHref}" media-type="application/xhtml+xml" properties="nav"/>\n`;
  } else {
    manifestItems += `    <item id="nav" href="${navHref}" media-type="application/xhtml+xml" properties="nav"/>\n`;
  }

  // content.opf
  const contentOpf = `<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="${epub2 ? '2.0' : '3.0'}" unique-identifier="uid"${epub2 ? ' xmlns:opf="http://www.idpf.org/2007/opf"' : ''}>
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>${title}</dc:title>
    ${opts.creatorXml || `<dc:creator>${author}</dc:creator>`}
${language ? `    <dc:language>${language}</dc:language>\n` : ''}    <dc:identifier id="uid">${identifier}</dc:identifier>
${epub2 ? '' : '    <meta property="dcterms:modified">2026-01-01T00:00:00Z</meta>\n'}${epub2 && coverImage ? '    <meta name="cover" content="cover-img"/>\n' : ''}${opts.metadata || ''}  </metadata>
  <manifest>
${manifestItems}  </manifest>
  <spine${useNcx ? ' toc="ncx"' : ''}${opts.rtl ? ' page-progression-direction="rtl"' : ''}>
${spineItems}  </spine>
${guide.length ? `  <guide>\n${guide.map(g => `    <reference type="${g.type}" title="${g.title}" href="${g.href}"/>\n`).join('')}  </guide>\n` : ''}</package>`;

  // Assemble ZIP entries
  // mimetype MUST be first and stored (EPUB spec)
  // container.xml and content.opf are stored here for simplicity (deflated also works)
  const zipEntries = [
    { name: 'mimetype', data: mimetype, store: true },
    { name: 'META-INF/container.xml', data: containerXml, store: true },
    { name: posix.join(opfDir, opfName), data: contentOpf, store: true, damaged: !!opts.damagedPackage },
    useNcx ? { name: inBook('toc.ncx'), data: tocNcx, store: !!opts.storeNav } : { name: inBook(navHref), data: navXhtml, store: !!opts.storeNav },
  ];
  for (const f of metaInf) zipEntries.push({ name: 'META-INF/' + f.name, data: f.data, store: true });
  if (opts.alsoNav) zipEntries.push({ name: inBook(navHref), data: navXhtml });
  for (const f of extraFiles) zipEntries.push({ name: inBook(f.name), data: f.data, store: !!f.store, damaged: !!f.damaged });
  zipEntries.push(...overlays);

  // SVG cover wrap page (emulates real-world pattern: <svg><image xlink:href="...">)
  if (svgCover) {
    const wrapXhtml = `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml">
<head><title>Cover</title></head>
<body>
  <div>
    <svg xmlns="http://www.w3.org/2000/svg" height="100%" preserveAspectRatio="xMidYMid meet" version="1.1" viewBox="0 0 1 1" width="100%" xmlns:xlink="http://www.w3.org/1999/xlink">
      <image width="1" height="1" xlink:href="images/cover.png"/>
    </svg>
  </div>
</body>
</html>`;
    zipEntries.push({ name: inBook('wrap0000.xhtml'), data: wrapXhtml });
    zipEntries.push({ name: inBook('images/cover.png'), data: TINY_PNG, store: true });
  }

  // extraEntries: more files in the archive, e.g. a large one that makes
  // the EPUB bigger than a whole-file read could hold
  for (const e of (opts.extraEntries || [])) zipEntries.push(e);

  // storeNav: true stores the nav document (or the NCX) too, so no byte of the file is zlib's (book id, #834)
  // storeChapters: true → store chapters uncompressed (diagnostic: test sync path)
  if (opts.storeChapters) {
    chapters.forEach(ch => { ch.store = true; });
  }
  // encryptedChapters: ciphertext in place of each chapter
  if (opts.encryptedChapters) {
    chapters.forEach((ch, k) => { ch.data = randomBytes(Buffer.byteLength(ch.data), 1000 + k); ch.store = true; });
  }
  zipEntries.push(...chapters);

  // Add cover image as stored (uncompressed) entry for synchronous reading
  if (coverImage) {
    zipEntries.push({ name: inBook('images/cover.png'), data: opts.coverBytes || TINY_PNG, store: true });
  }

  // Add extra images (for rawChapters that reference images)
  if (opts.extraImages) {
    for (const img of opts.extraImages) {
      zipEntries.push({ name: inBook(img.name), data: img.data, store: true });
    }
  }

  // opts.bomEntries: names of entries that begin with a UTF-8 byte order mark;
  // opts.entryBytes: { name: bytes } replaces an entry's data as it is, in an
  // encoding the generator does not write (quire#436)
  for (const e of zipEntries) {
    if (opts.entryBytes && opts.entryBytes[e.name]) e.data = opts.entryBytes[e.name];
    if ((opts.bomEntries || []).includes(e.name)) e.data = Buffer.concat([Buffer.from([0xEF, 0xBB, 0xBF]), typeof e.data === 'string' ? toBytes(e.data) : e.data]);
  }

  return createZip(zipEntries);
}
