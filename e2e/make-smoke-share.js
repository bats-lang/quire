// The book the Android smoke test is opened with by a share (quire#1199, keyword: smoke-share):
// `node e2e/make-smoke-share.js <path>` writes it, so check.yml has one call, not JavaScript of its own.
import { writeFileSync } from 'node:fs';
import { createEpub } from './create-epub.js';

const [path] = process.argv.slice(2);
if (!path) {
  console.error('usage: node e2e/make-smoke-share.js <path>');
  process.exit(2);
}
writeFileSync(path, createEpub({ title: 'Shared With Quire', author: 'Smoke Test', chapters: 2, storeChapters: true }));
