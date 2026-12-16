// The bytes of a book's stored file as a reopen finds them (quire#1448): each cause the archive of a
// stored book can fail with, made once here, from the books the import tests already make.
// A reopen does not look for protection (a stored book was checked when it was imported), so no DRM
// book is here: src/import.bats `_open_archive`, `_is_reopen`.

import { createEpub, createZip } from './create-epub.js';
import { readZip } from './zip-writer.js';
import { containerBooks } from './container-books.js';
import { w3cBooks } from './w3c-books.js';

const container = 'META-INF/container.xml';
const base = () => createEpub({ title: 'Stored', author: 'Store Tests', chapters: 2, paragraphsPerChapter: 4 });

/** The book's entries with change(entries) done, written again with createZip (which can damage an entry) */
const rewritten = change => {
  const entries = readZip(base());
  return createZip(change(entries) || entries);
};
const text = entry => entry.data.toString('utf8');

export const storedBytes = {
  /** Not a zip at all: no end record, so no container.xml */
  noContainer: () => Buffer.from('not a zip'),

  /** The end record says the archive is one disk of several */
  split: () => w3cBooks['zip-split'].bytes(),

  /** An entry compressed with bzip2 (method 12) */
  compression: () => w3cBooks['zip-bzip2'].bytes(),

  /** container.xml is deflated data that cannot be inflated */
  containerDamaged: () => rewritten(entries => entries.map(entry => entry.name === container ? { ...entry, store: false, damaged: true } : entry)),

  /** container.xml names no rootfile */
  noPackagePath: () => rewritten(entries => {
    const entry = entries.find(found => found.name === container);
    entry.data = Buffer.from(text(entry).replace(/<rootfile [^>]*\/>/, ''), 'utf8');
  }),

  /** container.xml names a package the archive does not hold */
  noPackage: () => containerBooks.rootfileMissing.bytes(),

  /** The package document is deflated data that cannot be inflated */
  packageDamaged: () => createEpub({ title: 'Stored', author: 'Store Tests', damagedPackage: true }),
};
