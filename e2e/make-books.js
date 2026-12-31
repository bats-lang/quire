/**
 * Before a run: the books the specs open are made by tools/test-books, a bats program (quire#1342), from the descriptions in
 * its directory, to dist/made-books. A file that is as described already is left alone, so a run inside another (e2e/nested)
 * changes nothing the outer one is reading.
 */

import { existsSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

export default function makeBooks() {
  const root = fileURLToPath(new URL('..', import.meta.url));
  const command = join(root, 'tools/test-books/dist/debug/test_books');
  if (!existsSync(command)) throw new Error(`no ${command}: run \`bats build\` in tools/test-books`);
  execFileSync(command, { cwd: root, stdio: 'inherit' });
}
