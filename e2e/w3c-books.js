// The books of e2e/w3c-epub-tests.spec.js: each a small EPUB made for one
// statement of the W3C's EPUB 3 test suite (https://github.com/w3c/epub-tests,
// quire#419), named by the suite's test it reproduces. A book is a valid
// EPUB, or invalid only in the way the test is about (`errors` names epubcheck's ids for it).
//
// make-epub.js makes the books whose package is Quire's own usual one;
// these need a package of their own (a manifest fallback, a package
// attribute, a title with a direction), so the package is written here.

import { readFileSync } from 'node:fs';
import { bytesOf, makeZip, solidPng, TINY_PNG } from './make-epub.js';

export const BOOK_ID = 'urn:uuid:3f2b7a52-0000-4000-8000-000000000419';

/** An XHTML content document: body in its body, head more of its head,
    attributes on its html element */
export const xhtml = (body, { head = '', attributes = '', titleElement = '<title>Test page</title>' } = {}) => `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"${attributes}>
<head>${titleElement}${head}</head>
<body>
${body}
</body>
</html>`;

/**
 * A package, as a zip. All of the book's files are under OEBPS/.
 *
 * - title, titles: the dc:title (more of them in titles, as XML text)
 * - creators: the dc:creator elements
 * - language, packageAttributes: the dc:language and the attributes of the
 *   package element
 * - titleAttributes, creatorAttributes: attributes of the first dc:title, of the first dc:creator
 * - items: [{ id, href, type, properties, fallback, data, store }]: the manifest's items and their files
 * - spine: [{ idref, properties }]
 * - toc: [{ href, label }] the navigation document's entries (label is XHTML), by default each
 *   XHTML item of the spine
 * - navBody: the navigation document's body, in place of the list made of toc
 * - archive: a function that is given the zip entries and returns them changed
 * - patch: a function that is given the zip's bytes and returns them changed
 */
export function packageEpub({
  title = 'W3C test', titles = '', creators = ['W3C Tests'], language = 'en', packageAttributes = '',
  titleAttributes = '', creatorAttributes = '', items = [], spine = [], toc = null, extraMetadata = '', navBody = null,
  archive = entries => entries, patch = bytes => bytes,
} = {}) {
  const manifest = items.map(i => `    <item id="${i.id}" href="${i.href}" media-type="${i.type}"` +
    `${i.properties ? ` properties="${i.properties}"` : ''}${i.fallback ? ` fallback="${i.fallback}"` : ''}${i.overlay ? ` media-overlay="${i.overlay}"` : ''}/>\n`).join('');
  const entries = toc || spine.map(r => items.find(i => i.id === r.idref))
    .filter(i => i && i.type === 'application/xhtml+xml' && !i.properties?.includes('nav'))
    .map((i, k) => ({ href: i.href, label: `Entry ${k + 1}` }));
  const nav = xhtml(navBody || `<nav epub:type="toc"><ol>\n${entries.map(e => `<li><a href="${e.href}">${e.label}</a></li>`).join('\n')}\n</ol></nav>`);
  const opf = `<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid"${packageAttributes ? ' ' + packageAttributes : ''}>
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:identifier id="uid">${BOOK_ID}</dc:identifier>
    <dc:title${titleAttributes ? ' ' + titleAttributes : ''}>${title}</dc:title>
${titles}${creators.map((c, k) => `    <dc:creator${k === 0 && creatorAttributes ? ' ' + creatorAttributes : ''}>${c}</dc:creator>\n`).join('')}    <dc:language>${language}</dc:language>
    <meta property="dcterms:modified">2026-01-01T00:00:00Z</meta>
${extraMetadata}  </metadata>
  <manifest>
${manifest}    <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
  </manifest>
  <spine>
${spine.map(r => `    <itemref idref="${r.idref}"${r.properties ? ` properties="${r.properties}"` : ''}/>\n`).join('')}  </spine>
</package>`;
  const container = `<?xml version="1.0" encoding="UTF-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>`;
  return patch(makeZip(archive([
    { name: 'mimetype', data: 'application/epub+zip', store: true },
    { name: 'META-INF/container.xml', data: container, store: true },
    { name: 'OEBPS/content.opf', data: opf, store: true },
    { name: 'OEBPS/nav.xhtml', data: nav, store: true },
    ...items.filter(i => i.data !== undefined).map(i => ({ name: 'OEBPS/' + i.href, data: i.data, store: !i.deflated, damaged: i.damaged })),
  ])));
}

/** An XHTML item of the package */
const page = (id, body, options = {}, more = {}) =>
  ({ id, href: `${id}.xhtml`, type: 'application/xhtml+xml', data: xhtml(body, options), ...more });

/** The archive's entries with the one named name marked as compressed with method (its bytes are
    not, and could not be inflated by it: the archive is read by its headers first) */
function withMethod(name, method) {
  return entries => {
    entries.find(e => e.name === name).method = method;
    return entries;
  };
}

/** The zip's end record changed to say the archive is the second of two segments (a split archive's
    last disk is not disk 0) */
function split(bytes) {
  const end = bytes.lastIndexOf(Buffer.from([0x50, 0x4b, 0x05, 0x06]));
  bytes.writeUInt16LE(1, end + 4); // number of this disk
  bytes.writeUInt16LE(1, end + 6); // disk where the central directory starts
  return bytes;
}

/** A pre-paginated book of grid pages, one a spine item (lay-pp-xhtml-icb*, quire#1066): each page's
    viewport meta is the content in its element of `viewports`, the page's own sheet draws a
    blue grid page of `size` (width, height) and a red cell in its first quarter */
const gridBook = (title, viewports, sizes) => () => packageEpub({
  title,
  extraMetadata: '    <meta property="rendition:layout">pre-paginated</meta>\n    <meta property="rendition:spread">none</meta>\n',
  items: [
    ...viewports.map((viewport, k) => page(`grid${k + 1}`, `<div class="grid"><div class="cell"></div></div>`, {
      head: `${viewport}<link rel="stylesheet" type="text/css" href="grid${k + 1}.css"/>`,
    })),
    ...sizes.map(([width, height], k) => ({ id: `css${k + 1}`, href: `grid${k + 1}.css`, type: 'text/css', data:
      `body { margin: 0; }\n.grid { position: absolute; left: 0; top: 0; width: ${width}px; height: ${height}px; background-color: #0000ff; }\n` +
      `.cell { position: absolute; left: 0; top: 0; width: ${width / 2}px; height: ${height / 2}px; background-color: #ff0000; }\n` })),
  ],
  spine: viewports.map((_, k) => ({ idref: `grid${k + 1}` })),
});
const meta = content => `<meta name="viewport" content="${content}"/>`;

/** A book is { valid, errors, bytes() }: the epub's bytes made on demand */
const book = (make, { valid = true, errors = [] } = {}) => ({ valid, errors, bytes: make });

const SVG_INLINE = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 60" style="width: 70%">
      <defs><style type="text/css"><![CDATA[ .fil0 { fill: red } ]]></style></defs>
      <g id="layer"><rect class="fil0" x="0" y="0" width="100" height="60"/></g>
    </svg>`;
/** An svg with its own style as plain text (no CDATA section, which the chapter parser skips whole): its <style> has a text child */
const SVG_OWN_STYLE_TEXT = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 60" style="width: 70%">
      <defs><style type="text/css">.fil0 { fill: red }</style></defs>
      <g id="layer"><rect class="fil0" x="0" y="0" width="100" height="60"/></g>
    </svg>`;
const SVG_PAINTED_BY_PAGE = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 60" style="width: 70%">
      <g id="layer"><rect class="fil0" x="0" y="0" width="100" height="60"/></g>
    </svg>`;
/** Rules that paint nothing of the svg and take more than the 16384 bytes of the svg style */
const SVG_STYLE_PADDING = Array.from({ length: 1500 }, (_, i) => `.pad${i} { fill: blue; }`).join('');
const SVG_DOCUMENT = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 60">
  <defs><style type="text/css"><![CDATA[ .fil0 { fill: red } ]]></style></defs>
  <g id="layer"><rect class="fil0" x="0" y="0" width="100" height="60"/></g>
  <text x="0" y="10">Test passes if you see this text on top of an image.</text>
</svg>`;

// A JPEG XL image 64 by 48 pixels (lossless, made by libjxl), and a file that is no JPEG XL image
const JXL_IMAGE = Buffer.from('ff0acb40240800010098004b188b1500d4d889317edcbf4008008004020096eb908104e7118062050441cd4f35b259e201', 'hex');
/** The words of the file that is no JPEG XL image, for holdTexts to hold it by */
export const JXL_BROKEN_TEXT = 'JPEG XL, not an image the engine can decode';
const JXL_BROKEN = Buffer.from(JXL_BROKEN_TEXT);

const PAGE_TEXT = 'The text of the page.';
// An svg 60 by 40, percent-encoded as a data URL carries it (single quotes: it sits in a double-quoted attribute)
const PERCENT_SVG = "%3Csvg xmlns='http://www.w3.org/2000/svg' width='60' height='40' viewBox='0 0 60 40'%3E%3Crect width='60' height='40' fill='%23652d59'/%3E%3C/svg%3E";
const FALLBACK_TEXT = 'The fallback page is shown.';
const fallbackItem = page('fallback', `<p>${FALLBACK_TEXT}</p>`);
const closing = page('closing', '<p>The last page.</p>');

export const w3cBooks = {
  // Package Documents
  'two-titles': book(() => packageEpub({
    title: 'First title in the package', titles: '    <dc:title>Second title in the package</dc:title>\n    <dc:title>Third title in the package</dc:title>\n',
    items: [page('one', `<p>${PAGE_TEXT}</p>`)], spine: [{ idref: 'one' }],
  })),
  'two-creators': book(() => packageEpub({
    title: 'Creators in order', creators: ['First Creator', 'Second Creator', 'Third Creator'],
    items: [page('one', `<p>${PAGE_TEXT}</p>`)], spine: [{ idref: 'one' }],
  })),
  // Publication Resources and Manifest Fallbacks: a spine item of a type the reader does not show
  'json-spine': book(() => packageEpub({
    title: 'JSON in the spine',
    items: [
      { id: 'primary', href: 'novel.json', type: 'application/json', fallback: 'fallback', data: '{ "novel": [ { "para": "The JSON text, not shown." } ] }' },
      fallbackItem, closing,
    ],
    spine: [{ idref: 'primary' }, { idref: 'closing' }],
  })),
  'xml-spine': book(() => packageEpub({
    title: 'XML in the spine',
    items: [
      { id: 'primary', href: 'novel.xml', type: 'application/xml', fallback: 'fallback', data: '<?xml version="1.0"?><novel><para>The XML text, not shown.</para></novel>' },
      fallbackItem, closing,
    ],
    spine: [{ idref: 'primary' }, { idref: 'closing' }],
  })),
  'xml-suffix-spine': book(() => packageEpub({
    title: 'XML suffix in the spine',
    items: [
      { id: 'primary', href: 'novel.xml', type: 'application/x-novel+xml', fallback: 'fallback', data: '<?xml version="1.0"?><novel><para>The XML suffix text, not shown.</para></novel>' },
      fallbackItem, closing,
    ],
    spine: [{ idref: 'primary' }, { idref: 'closing' }],
  })),
  'image-spine': book(() => packageEpub({
    title: 'Image in the spine',
    items: [
      { id: 'primary', href: 'images/photograph.png', type: 'image/png', fallback: 'fallback', data: solidPng(1200, 900, [40, 90, 160], { noise: true }) },
      fallbackItem, closing,
    ],
    spine: [{ idref: 'primary' }, { idref: 'closing' }],
  })),
  'scripted-spine': book(() => packageEpub({
    title: 'Scripted page with a fallback',
    items: [
      page('primary', '<p id="state">The scripted page, not shown.</p>', { head: '<script>document.getElementById("state").textContent = "Scripted.";</script>' },
        { properties: 'scripted', fallback: 'fallback' }),
      fallbackItem, closing,
    ],
    spine: [{ idref: 'primary' }, { idref: 'closing' }],
  })),
  'unsupported-fallback': book(() => packageEpub({
    title: 'Both unsupported',
    items: [
      { id: 'primary', href: 'disk.dmg', type: 'application/x-apple-diskimage', fallback: 'second', data: 'BINARYMARK primary \u0000\u0001\u0002'.repeat(20) },
      { id: 'second', href: 'disk.psd', type: 'image/vnd.adobe.photoshop', data: 'BINARYMARK second \u0000\u0001\u0002'.repeat(20) },
      closing,
    ],
    spine: [{ idref: 'primary' }, { idref: 'closing' }],
  }), { valid: false, errors: ['OPF-044'] }),
  'foreign-image': book(() => packageEpub({
    title: 'Photoshop image with a fallback',
    items: [
      page('one', '<p>The snowflake below.</p><p><img src="snowflake.psd" alt="A snowflake"/></p>'),
      { id: 'photoshop', href: 'snowflake.psd', type: 'image/vnd.adobe.photoshop', fallback: 'snowflake', data: 'PSD, not an image Quire shows' },
      { id: 'snowflake', href: 'snowflake.png', type: 'image/png', data: solidPng(64, 64) },
    ],
    spine: [{ idref: 'one' }],
  })),
  // JPEG XL is a core image type the engine decodes (pub-cmt-jxl, quire#1061): the
  // images below are 64 by 48 pixels, their fallbacks (a PNG) 32 by 32, so which was drawn is told by the width
  'jxl-image': book(() => packageEpub({
    title: 'JPEG XL images',
    items: [
      page('one', `<p>JPEG XL images.</p><p><img src="photo.jxl" alt="Plain JPEG XL"/></p><p><img src="spare.jxl" alt="JPEG XL with a fallback"/></p>
<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="64" height="48"><image width="64" height="48" xlink:href="vector.jxl"/></svg>
<picture><source srcset="picture.jxl" type="image/jxl"/><img src="picture.jxl" alt="JPEG XL in a picture"/></picture>`),
      { id: 'photo', href: 'photo.jxl', type: 'image/jxl', data: JXL_IMAGE },
      { id: 'spare', href: 'spare.jxl', type: 'image/jxl', fallback: 'spare-png', data: JXL_IMAGE },
      { id: 'spare-png', href: 'spare.png', type: 'image/png', data: solidPng(32, 32) },
      { id: 'vector', href: 'vector.jxl', type: 'image/jxl', data: JXL_IMAGE },
      { id: 'picture', href: 'picture.jxl', type: 'image/jxl', data: JXL_IMAGE },
    ],
    spine: [{ idref: 'one' }],
  })),
  // a JPEG XL file the engine cannot decode: its fallback is drawn in its place, and one with none stays undrawn
  'jxl-broken': book(() => packageEpub({
    title: 'Broken JPEG XL images',
    items: [
      page('one', '<p>Broken JPEG XL images.</p><p><img src="broken.jxl" alt="Broken with a fallback"/></p><p><img src="alone.jxl" alt="Broken alone"/></p>'),
      { id: 'broken', href: 'broken.jxl', type: 'image/jxl', fallback: 'broken-png', data: JXL_BROKEN },
      { id: 'broken-png', href: 'broken.png', type: 'image/png', data: solidPng(32, 32) },
      { id: 'alone', href: 'alone.jxl', type: 'image/jxl', data: JXL_BROKEN },
    ],
    spine: [{ idref: 'one' }],
  })),
  // the broken file compressed, so that it is read in steps
  'jxl-broken-deflated': book(() => packageEpub({
    title: 'Broken JPEG XL image, compressed',
    items: [
      page('one', '<p>A broken JPEG XL image, compressed.</p><p><img src="broken.jxl" alt="Broken with a fallback"/></p>'),
      { id: 'broken', href: 'broken.jxl', type: 'image/jxl', fallback: 'broken-png', data: JXL_BROKEN, deflated: true },
      { id: 'broken-png', href: 'broken.png', type: 'image/png', data: solidPng(32, 32) },
    ],
    spine: [{ idref: 'one' }],
  })),
  // files that cannot be read from the book (one it lacks, one whose compressed data is damaged): the fallback is drawn in their place
  'jxl-unreadable': book(() => packageEpub({
    title: 'Unreadable JPEG XL images',
    items: [
      page('one', '<p>Unreadable JPEG XL images.</p><p><img src="missing.jxl" alt="Missing with a fallback"/></p><p><img src="damaged.jxl" alt="Damaged with a fallback"/></p>'),
      { id: 'missing', href: 'missing.jxl', type: 'image/jxl', fallback: 'spare-png' },
      { id: 'damaged', href: 'damaged.jxl', type: 'image/jxl', fallback: 'spare-png', data: JXL_IMAGE, deflated: true, damaged: true },
      { id: 'spare-png', href: 'spare.png', type: 'image/png', data: solidPng(32, 32) },
    ],
    spine: [{ idref: 'one' }],
  }), { valid: false, errors: ['RSC-001'] }),
  // the broken file before a chapter that cannot be read
  'jxl-broken-unclosed': book(() => packageEpub({
    title: 'Broken JPEG XL image, unclosed chapter',
    items: [
      page('one', '<p>A broken JPEG XL image.</p><p><img src="broken.jxl" alt="Broken with a fallback"/></p><p><a href="two.xhtml">To the unclosed chapter</a></p>'),
      page('two', '<p>This paragraph has an unclosed tag.</p><p>Another paragraph'),
      { id: 'broken', href: 'broken.jxl', type: 'image/jxl', fallback: 'broken-png', data: JXL_BROKEN },
      { id: 'broken-png', href: 'broken.png', type: 'image/png', data: solidPng(32, 32) },
    ],
    spine: [{ idref: 'one' }, { idref: 'two' }],
  }), { valid: false, errors: ['RSC-016'] }),
  // a JPEG XL cover, shown on the book's card in the library
  'jxl-cover': book(() => packageEpub({
    title: 'JPEG XL cover',
    items: [
      page('one', '<p>A book whose cover is a JPEG XL image.</p>'),
      { id: 'cover', href: 'cover.jxl', type: 'image/jxl', properties: 'cover-image', data: JXL_IMAGE },
    ],
    spine: [{ idref: 'one' }],
  })),
  // XML that is not well formed: the reader must report it
  'unclosed-tag': book(() => packageEpub({
    title: 'Unclosed tag',
    items: [page('one', '<p>This paragraph has an unclosed tag.</p><p>Another paragraph')],
    spine: [{ idref: 'one' }],
  }), { valid: false, errors: ['RSC-016'] }),
  'double-colon-name': book(() => packageEpub({
    title: 'Invalid element name',
    items: [page('one', '<p>This page has an element with an invalid name.</p><a::b>text</a::b>')],
    spine: [{ idref: 'one' }],
  }), { valid: false, errors: ['RSC-016'] }),
  'odd-markup': book(() => packageEpub({
    title: 'Odd but well formed markup',
    items: [page('one', '<!-- a <comment> with <tags> and no end tags --><p title="a > b">Both paragraphs<br/> are <![CDATA[ <b> ]]>shown.</p><?pi <x> ?>')],
    spine: [{ idref: 'one' }],
  })),
  // Internationalization: a title and a creator with a direction of their own, or the package's
  'directed-title': book(() => packageEpub({
    title: 'CSS: הרפתקה חדשה!', titleAttributes: 'dir="rtl" xml:lang="he"',
    creators: ['דוד קרמר'], creatorAttributes: 'dir="rtl" xml:lang="he"',
    items: [page('one', `<p>${PAGE_TEXT}</p>`)], spine: [{ idref: 'one' }],
  })),
  'root-directed-title': book(() => packageEpub({
    title: 'CSS: הרפתקה חדשה!', packageAttributes: 'dir="rtl"', language: 'ar',
    creators: ['דוד קרמר'],
    items: [page('one', `<p>${PAGE_TEXT}</p>`)], spine: [{ idref: 'one' }],
  })),
  'own-direction-over-root': book(() => packageEpub({
    title: 'CSS: הרפתקה חדשה!', titleAttributes: 'dir="ltr"', packageAttributes: 'dir="rtl"', language: 'ar',
    creators: ['דוד קרמר'], creatorAttributes: 'dir="ltr"',
    items: [page('one', `<p>${PAGE_TEXT}</p>`)], spine: [{ idref: 'one' }],
  })),
  // Publication Resources: addresses
  'path-absolute-image': book(() => packageEpub({
    title: 'Image by an absolute path',
    items: [
      page('one', '<p>The photograph below.</p><p><img src="/OEBPS/images/photograph.png" alt="A photograph"/></p>'),
      { id: 'photograph', href: 'images/photograph.png', type: 'image/png', data: solidPng(80, 80) },
    ],
    spine: [{ idref: 'one' }],
  }), { valid: false, errors: ['RSC-026'] }),
  'data-url-image': book(() => packageEpub({
    title: 'Image as a data URL',
    items: [page('one', `<p>The image below is a data URL.</p><p><img src="data:image/png;base64,${bytesOf(TINY_PNG).toString('base64')}" alt="A pixel" width="40" height="40"/></p>`)],
    spine: [{ idref: 'one' }],
  })),
  'data-url-percent-encoded': book(() => packageEpub({
    title: 'Images as percent-encoded data URLs',
    items: [page('one', `<p>The images below are percent-encoded data URLs.</p><p><img src="data:image/svg+xml,${PERCENT_SVG}" alt="Plain"/> <img src="data:image/svg+xml;charset=utf-8,${PERCENT_SVG}" alt="With a charset"/> <img src="data:image/svg+xml;charset=utf-8;base64,${Buffer.from(decodeURIComponent(PERCENT_SVG)).toString('base64')}" alt="Base64 after a charset"/></p>`)],
    spine: [{ idref: 'one' }],
  })),
  // Navigation Documents
  'nav-image-label': book(() => packageEpub({
    title: 'Image in a navigation label',
    items: [page('one', '<p>First page.</p>'), page('two', '<p>Second page.</p>'),
      { id: 'abbey', href: 'abbey.png', type: 'image/png', data: solidPng(64, 64) }],
    spine: [{ idref: 'one' }, { idref: 'two' }],
    toc: [{ href: 'one.xhtml', label: 'Start page' }, { href: 'two.xhtml', label: '<img src="abbey.png" alt="Description of the Abbey" title="The Abbey"/>' }],
  })),
  'nav-in-spine-hidden': book(() => packageEpub({
    title: 'Navigation document in the spine, an entry hidden',
    items: [page('one', '<p>First page.</p>'), page('two', '<p>Second page.</p>')],
    spine: [{ idref: 'nav' }, { idref: 'one' }, { idref: 'two' }],
    navBody: '<h1>Contents</h1><nav epub:type="toc"><ol>\n<li><a href="one.xhtml">The first link</a></li>\n<li hidden="hidden"><a href="two.xhtml">The second link</a></li>\n</ol></nav>',
  })),
  // the same, the entry hidden by display:none in a style attribute (quire#1062)
  'nav-in-spine-hidden-css': book(() => packageEpub({
    title: 'Navigation document in the spine, an entry hidden by its style',
    items: [page('one', '<p>First page.</p>'), page('two', '<p>Second page.</p>')],
    spine: [{ idref: 'nav' }, { idref: 'one' }, { idref: 'two' }],
    navBody: '<h1>Contents</h1><nav epub:type="toc"><ol>\n<li><a href="one.xhtml">The first link</a></li>\n<li style="display:none"><a href="two.xhtml">The second link</a></li>\n</ol></nav>',
  })),
  // Internationalization: a Hebrew book whose spine names no direction, and a chapter that names none and is in English (quire#1062)
  'dir-but-not-content': book(() => packageEpub({
    title: 'Direction of a chapter that names none',
    language: 'he',
    packageAttributes: 'xml:lang="he" dir="rtl"',
    items: [page('one', '<p>Short English paragraph.</p><ul><li>First English item</li><li>Second English item</li></ul>' +
      Array.from({ length: 40 }, (_, k) => `<p>English filler ${k}. ${'Words to fill the line. '.repeat(10)}</p>`).join(''))],
    spine: [{ idref: 'one' }],
  })),
  // Layout: pre-paginated pages whose viewport meta sets the page's size and whose sheet draws a grid of that size (quire#1066)
  'grid-icb': book(gridBook('Grid page', [meta('width=900, height=600')], [[900, 600]])),
  'grid-icb-multi': book(gridBook('Grid pages of two sizes', [meta('width=900, height=600'), meta('width=600, height=900')], [[900, 600], [600, 900]])),
  'grid-icb-declarations': book(gridBook('Grid page with two viewport metas', [meta('width=900, height=600') + meta('width=300, height=300')], [[900, 600]])),
  'grid-icb-repeated': book(gridBook('Grid page with a repeated width', [meta('width=900, height=600, width=300, height=300')], [[900, 600]])),
  'grid-icb-units': book(gridBook('Grid page in units', [meta('width=900px, height=600px')], [[900, 600]])),
  // Publication Resources: links out of the book are asked about
  'external-links': book(() => packageEpub({
    title: 'Links out of the book',
    items: [page('one', '<p>A <a href="https://example.com/page">link to the web</a> and a <a href="mailto:reader@example.com">link to mail</a>.</p>')],
    spine: [{ idref: 'one' }],
  })),
  // Layout: a book that asks to be scrolled, one chapter long enough to scroll
  'flow-scrolled': book(() => packageEpub({
    title: 'Scrolled flow',
    extraMetadata: '    <meta property="rendition:flow">scrolled-doc</meta>\n',
    items: [page('one', Array.from({ length: 40 }, (_, k) => `<p>Scrolled paragraph ${k}. ${'Words to fill the line. '.repeat(10)}</p>`).join('')), closing],
    spine: [{ idref: 'one' }, { idref: 'closing' }],
  })),
  'flow-paginated': book(() => packageEpub({
    title: 'Paginated flow',
    items: [page('one', Array.from({ length: 40 }, (_, k) => `<p>Paginated paragraph ${k}. ${'Words to fill the line. '.repeat(10)}</p>`).join('')), closing],
    spine: [{ idref: 'one' }, { idref: 'closing' }],
  })),
  'roll-layout': book(() => packageEpub({
    title: 'A roll of pictures',
    extraMetadata: '    <meta property="rendition:layout">roll</meta>\n',
    items: [
      page('one', '<p><img src="a.png" alt="A tall picture" width="300" height="1500"/></p>'),
      page('two', '<p><img src="b.png" alt="Another tall picture" width="300" height="1500"/></p>'),
      { id: 'a', href: 'a.png', type: 'image/png', data: solidPng(300, 1500, [40, 90, 160]) },
      { id: 'b', href: 'b.png', type: 'image/png', data: solidPng(300, 1500, [160, 90, 40]) },
    ],
    spine: [{ idref: 'one' }, { idref: 'two' }],
  }), { valid: false, errors: ['RSC-005'] }), // epubcheck 5.2.1 does not know roll: "must be reflowable or pre-paginated"
  // Content Documents: a font in the package, for the Book font setting
  'book-font': book(() => packageEpub({
    title: 'A book with a font',
    items: [
      page('one', '<p>Text in the book\'s own font.</p>'),
      { id: 'font', href: 'fonts/book.woff2', type: 'font/woff2', data: readFileSync(new URL('../assets/fonts/inter-latin.woff2', import.meta.url)) },
    ],
    spine: [{ idref: 'one' }],
  })),
  // Media Overlays: a SMIL with no audio, to be read by speech
  'smil-no-audio': book(() => packageEpub({
    title: 'A SMIL with no audio',
    items: [
      page('one', '<p id="sentence">The extract the SMIL names, read by speech synthesis.</p>', {}, { overlay: 'smil' }),
      { id: 'smil', href: 'one.smil', type: 'application/smil+xml', data: '<?xml version="1.0" encoding="UTF-8"?>\n<smil xmlns="http://www.w3.org/ns/SMIL" xmlns:epub="http://www.idpf.org/2007/ops" version="3.0"><body><par id="par1"><text src="one.xhtml#sentence"/></par></body></smil>' },
    ],
    spine: [{ idref: 'one' }],
    extraMetadata: '    <meta property="media:duration" refines="#smil">0:00:01</meta>\n    <meta property="media:duration">0:00:01</meta>\n',
  })),
  // Structural semantics: the head is not the page
  'title-as-note': book(() => packageEpub({
    title: 'A title marked as a note',
    items: [page('one', '<p>Tap <a href="#the_note" epub:type="noteref">this link</a> and no note opens.</p>', { titleElement: '<title epub:type="footnote" id="the_note">A title that says it is a footnote</title>' })],
    spine: [{ idref: 'one' }],
  }), { valid: false, errors: ['RSC-005'] }), // the suite's own: epub:type on a title is not allowed
  // OCF: the zip container
  // SVG
  'svg-inline': book(() => packageEpub({
    title: 'Inline SVG',
    items: [page('one', `<p>Test passes if you can see an image.</p>
    ${SVG_INLINE}`, {}, { properties: 'svg' })],
    spine: [{ idref: 'one' }],
  })),
  // the page's own <style> paints the svg (cnt-svg-css-inclusion, quire#1149): the svg itself says no fill
  'svg-page-style': book(() => packageEpub({
    title: 'Inline SVG painted by the page',
    items: [page('one', `<p>Test passes if you can see a red image.</p>
    ${SVG_PAINTED_BY_PAGE}`, { head: '<style type="text/css">.fil0 { fill: red; }</style>' }, { properties: 'svg' })],
    spine: [{ idref: 'one' }],
  })),
  // an svg's own <style> is not collected for the pictures of the chapter (quire#1149): the second svg has no style and no
  // page style paints it, so it is black, as it would not be were the first one's rule held for it
  'svg-style-not-shared': book(() => packageEpub({
    title: 'Two inline SVGs, one with its own style',
    items: [page('one', `<p>The first image is red, the second is black.</p>
    ${SVG_OWN_STYLE_TEXT}
    ${SVG_PAINTED_BY_PAGE}`, {}, { properties: 'svg' })],
    spine: [{ idref: 'one' }],
  })),
  // the budget of the page's svg style (16384 bytes in all, a text as a whole): the first text is over it
  'svg-page-style-over': book(() => packageEpub({
    title: 'Inline SVG with a page style over the budget',
    items: [page('one', `<p>The page's style is too long, so the svg is not painted by it.</p>
    ${SVG_PAINTED_BY_PAGE}`, { head: `<style type="text/css">.fil0 { fill: red; }${SVG_STYLE_PADDING}</style>` }, { properties: 'svg' })],
    spine: [{ idref: 'one' }],
  })),
  // a text over the budget is dropped and the second text, which fits, is kept
  'svg-page-style-later': book(() => packageEpub({
    title: 'Inline SVG with a later page style that fits',
    items: [page('one', `<p>Test passes if you can see a red image.</p>
    ${SVG_PAINTED_BY_PAGE}`, { head: `<style type="text/css">${SVG_STYLE_PADDING}</style><style type="text/css">.fil0 { fill: red; }</style>` }, { properties: 'svg' })],
    spine: [{ idref: 'one' }],
  })),
  'svg-document': book(() => packageEpub({
    title: 'SVG as a content document',
    items: [{ id: 'scene', href: 'scene.svg', type: 'image/svg+xml', data: SVG_DOCUMENT }],
    spine: [{ idref: 'scene' }],
    toc: [{ href: 'scene.svg', label: 'Scene' }],
  })),
  // MathML
  'mathml': book(() => packageEpub({
    title: 'MathML in a page',
    items: [page('one', `<p>Test passes if you see an equation.</p>
    <math xmlns="http://www.w3.org/1998/Math/MathML" display="block">
      <mi mathvariant="bold">x</mi><mo>=</mo>
      <mfrac><mn>1</mn><mn>2</mn></mfrac>
      <mo>+</mo><msqrt><mi>y</mi></msqrt>
      <maction actiontype="toggle"><mi>hidden</mi></maction>
    </math>
    <p>After the equation.</p>`, {}, { properties: 'mathml' })],
    spine: [{ idref: 'one' }],
  })),
  'zip-bzip2': book(() => packageEpub({
    title: 'Compressed with bzip2',
    items: [page('one', `<p>${PAGE_TEXT}</p>`)], spine: [{ idref: 'one' }],
    archive: withMethod('OEBPS/one.xhtml', 12),
  }), { valid: false, errors: ['PKG-027'] }),
  'zip-split': book(() => packageEpub({
    title: 'A split archive',
    items: [page('one', `<p>${PAGE_TEXT}</p>`)], spine: [{ idref: 'one' }],
    patch: split,
  })), // epubcheck does not see the end record's disk numbers: valid to it, a split archive to the test
};

/** The texts the books are made to show */
export const W3C_TEXT = { PAGE_TEXT, FALLBACK_TEXT };
