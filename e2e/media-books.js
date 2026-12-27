// EPUB 3 books with audio and video elements in a chapter (#424). Only the
// mp3 is a real clip; the others are a few bytes of the right type.

import { readFileSync } from 'node:fs';

const bytes = n => Buffer.alloc(n, 7);
/** A real clip (the W3C suite's pub-cmt-mp3, a second of a tone) that a browser decodes */
const clip = readFileSync(new URL('./media-clip.mp3', import.meta.url));
/** A real video (a second of blue, VP8 in WebM, which Playwright's Chromium decodes) and its poster (red, 96 by 54) */
const movie = readFileSync(new URL('./media-clip.webm', import.meta.url));
const poster = readFileSync(new URL('./media-poster.png', import.meta.url));

/** What ends the compressed audio of beforeDamaged, for holdTexts to hold it by */
export const heldAudio = 'The end of the compressed audio.';

/** What ends the chapter of beforeAudio that has the audio, for holdTexts to hold it by */
export const heldChapter = 'The end of the chapter with the audio.';

export const mediaBooks = {
  media: { valid: true, opts: {
    title: 'Media', author: 'Media', toc: [{ label: 'Media', href: 'chapter1.xhtml' }],
    extraFiles: [
      { name: 'audio/clip.mp3', mediaType: 'audio/mpeg', data: clip, store: true },
      { name: 'audio/clip.m4a', mediaType: 'audio/mp4', data: bytes(64), store: true },
      { name: 'video/clip.mp4', mediaType: 'video/mp4', data: bytes(64), store: true },
    ],
    rawChapters: [{ body:
      '<h1>Media</h1>\n' +
      '<p>Before the audio.</p>\n' +
      '<audio id="withtext" controls="controls" src="audio/clip.mp3">Fallback words for the audio.</audio>\n' +
      '<audio id="sources" controls="controls"><source src="audio/clip.mp3" type="audio/mpeg"/><source src="audio/clip.m4a" type="audio/mp4"/></audio>\n' +
      '<video id="movie" controls="controls" width="640" height="360" src="video/clip.mp4">Fallback words for the video.</video>\n' +
      '<p>After the media.</p>' }] } },

  /** Media that plays (#450): the chapters are in text/ and their files in audio/ and video/, so every src is
      resolved against the chapter's directory; one clip is stored in the archive, another deflated; the
      video has a poster; a <source> list of an MP3 and an M4A (the browser plays the first it can) */
  play: { valid: true, opts: {
    title: 'Playing media', author: 'Media',
    toc: [{ label: 'Playing', href: 'text/chapter1.xhtml' }, { label: 'Second', href: 'text/chapter2.xhtml' }],
    extraFiles: [
      { name: 'audio/clip.mp3', mediaType: 'audio/mpeg', data: clip, store: true },
      { name: 'audio/deflated.mp3', mediaType: 'audio/mpeg', data: clip, store: false },
      { name: 'audio/clip.m4a', mediaType: 'audio/mp4', data: bytes(64), store: true },
      { name: 'video/clip.webm', mediaType: 'video/webm', data: movie, store: true },
      { name: 'video/poster.png', mediaType: 'image/png', data: poster, store: true },
    ],
    rawChapters: [
      { file: 'text/chapter1.xhtml', body:
        '<h1>Playing</h1>\n' +
        '<p>Before the audio.</p>\n' +
        '<audio controls="controls" src="../audio/clip.mp3">Fallback words for the audio.</audio>\n' +
        '<audio controls="controls" src="../audio/deflated.mp3">Fallback words for the deflated audio.</audio>\n' +
        '<audio controls="controls"><source src="../audio/clip.mp3" type="audio/mpeg"/><source src="../audio/clip.m4a" type="audio/mp4"/>Fallback words for the audio with sources.</audio>\n' +
        '<video controls="controls" width="1600" height="900" poster="../video/poster.png" src="../video/clip.webm">Fallback words for the video.</video>\n' +
        '<p>After the media.</p>' },
      { file: 'text/chapter2.xhtml', body: '<h1>Second</h1>\n<p>The second chapter has no media.</p>' },
    ] } },

  /** The same elements where the archive has no entry for the file (the manifest lists it, as a book that lost a
      file does), and where a <source> that is missing comes before one that is there (invalid on purpose: RSC-001) */
  missing: { valid: false, errors: ['RSC-001'], opts: {
    title: 'Media missing', author: 'Media',
    toc: [{ label: 'Missing', href: 'chapter1.xhtml' }],
    extraFiles: [{ name: 'audio/clip.mp3', mediaType: 'audio/mpeg', data: clip, store: true }],
    manifestOnly: [{ name: 'audio/lost.mp3', mediaType: 'audio/mpeg' }],
    rawChapters: [{ body:
      '<h1>Missing</h1>\n' +
      '<p>Before the audio.</p>\n' +
      '<audio controls="controls" src="audio/lost.mp3">Fallback words for the lost audio.</audio>\n' +
      '<audio controls="controls"><source src="audio/lost.mp3" type="audio/mpeg"/><source src="audio/clip.mp3" type="audio/mpeg"/></audio>\n' +
      '<p>After the audio.</p>' }] } },
  /** Files the book has but the app cannot read, and a poster the book lacks: an audio whose deflated data cannot be
      inflated, a video whose poster is a manifest item with no entry (invalid on purpose: RSC-001), and a video
      whose poster's data cannot be inflated. (epubcheck was not run on the damaged entries.) */
  unplayable: { valid: false, errors: ['RSC-001'], opts: {
    title: 'Media unplayable', author: 'Media',
    toc: [{ label: 'Unplayable', href: 'chapter1.xhtml' }],
    extraFiles: [
      { name: 'audio/broken.mp3', mediaType: 'audio/mpeg', data: clip, store: false, damaged: true },
      { name: 'video/clip.webm', mediaType: 'video/webm', data: movie, store: true },
      { name: 'video/poster-broken.png', mediaType: 'image/png', data: poster, store: false, damaged: true },
    ],
    manifestOnly: [{ name: 'video/poster-lost.png', mediaType: 'image/png' }],
    rawChapters: [{ body:
      '<h1>Unplayable</h1>\n' +
      '<audio controls="controls" src="audio/broken.mp3">Fallback words for the broken audio.</audio>\n' +
      '<video controls="controls" width="640" height="360" poster="video/poster-lost.png" src="video/clip.webm">Fallback words for the video with no poster.</video>\n' +
      '<video controls="controls" width="640" height="360" poster="video/poster-broken.png" src="video/clip.webm">Fallback words for the video with a broken poster.</video>\n' +
      '<p>After the media.</p>' }] } },
  /** An audio stored and one compressed, whose data ends in the words heldAudio, before a chapter that cannot be inflated */
  beforeDamaged: { valid: false, errors: ['PKG-008'], opts: {
    title: 'Media before damage', author: 'Media',
    toc: [{ label: 'Playing', href: 'chapter1.xhtml' }, { label: 'Damaged', href: 'chapter2.xhtml' }],
    storeChapters: false, damagedChapters: [2],
    extraFiles: [
      { name: 'audio/clip.mp3', mediaType: 'audio/mpeg', data: clip, store: true },
      { name: 'audio/held.mp3', mediaType: 'audio/mpeg', data: Buffer.concat([clip, Buffer.from(heldAudio)]), store: false },
    ],
    rawChapters: [
      { body: '<h1>Playing</h1>\n<audio controls="controls" src="audio/clip.mp3">Stored.</audio>\n<audio controls="controls" src="audio/held.mp3">Compressed.</audio>\n<p><a href="chapter2.xhtml">To the damaged chapter</a></p>' },
      { body: '<p>Damaged.</p>' },
    ] } },
  /** A chapter before a compressed one that has a stored audio and ends in the words heldChapter */
  beforeAudio: { valid: true, opts: {
    title: 'Media after a page', author: 'Media',
    toc: [{ label: 'Silent', href: 'chapter1.xhtml' }, { label: 'Playing', href: 'chapter2.xhtml' }],
    storeChapters: false,
    extraFiles: [{ name: 'audio/clip.mp3', mediaType: 'audio/mpeg', data: clip, store: true }],
    rawChapters: [
      { body: '<h1>Silent</h1>\n<p><a href="chapter2.xhtml">To the audio</a></p>' },
      { body: `<h1>Playing</h1>\n<audio controls="controls" src="audio/clip.mp3">Stored.</audio>\n<p>${heldChapter}</p>` },
    ] } },
};
