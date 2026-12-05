// A screen reader's simulation in the page (#925, #692): the Virtual Screen
// Reader (@guidepup/virtual-screen-reader, an exact version in package.json)
// walks an element of the page the way a screen reader walks the
// accessibility tree and writes down each phrase it speaks. Keyword:
// virtual-screen-reader. It sees the accessibility tree only: not NVDA's,
// VoiceOver's or JAWS's own output, nor live-region announcements, and TalkBack
// on a device is device-only.

import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { dirname, join } from 'node:path';

// The package's browser build is one ES module with no import, whose last
// statement is `export{a as virtual, ...}` of minified names. A page script is
// not a module, so the export statement is replaced by one that puts the same
// names on globalThis.__virtualScreenReader, and the source is added to the
// page with addScriptTag (the app sets no Content-Security-Policy, so an
// inline script runs). The build is read from the installed package, so the
// version is the lock's.
const BUILD = join(dirname(createRequire(import.meta.url).resolve('@guidepup/virtual-screen-reader/package.json')),
  'lib/esm/index.browser.js');

/** The package's browser build as a classic script that sets
    globalThis.__virtualScreenReader = { virtual, Virtual } */
export function virtualScreenReaderScript() {
  const source = readFileSync(BUILD, 'utf8');
  const at = source.lastIndexOf('export{');
  const end = source.indexOf('}', at);
  if (at < 0 || end < 0) throw new Error('the Virtual Screen Reader build has no export list the helper can read');
  const names = source.slice(at + 'export{'.length, end).split(',').map(pair => pair.split(' as ').map(s => s.trim()));
  for (const [, exported] of names) {
    if (!/^[A-Za-z_$][\w$]*$/.test(exported)) throw new Error(`export name ${exported} is not a name`);
  }
  return source.slice(0, at)
    + `globalThis.__virtualScreenReader={${names.map(([local, exported]) => `${exported || local}:${local}`).join(',')}};`
    + source.slice(end + 1);
}

const MOST_STEPS = 400;

/** The phrases the Virtual Screen Reader speaks walking `locator`'s element
    from its first phrase to the one that closes it ("end of <the first>").
    A walk that does not end in MOST_STEPS fails, so a container that never
    closes is not read as a short list. */
export async function spoken(locator) {
  const page = locator.page();
  if (!await page.evaluate(() => Boolean(globalThis.__virtualScreenReader))) {
    await page.addScriptTag({ content: virtualScreenReaderScript() });
  }
  return locator.evaluate(async (container, most) => {
    const { virtual } = globalThis.__virtualScreenReader;
    await virtual.start({ container });
    try {
      const first = await virtual.lastSpokenPhrase();
      for (let step = 0; step < most; step++) {
        const phrase = await virtual.lastSpokenPhrase();
        if (phrase === `end of ${first}`) return await virtual.spokenPhraseLog();
        await virtual.next();
      }
      throw new Error(`the walk of the container did not reach "end of ${first}" in ${most} steps`);
    } finally {
      await virtual.stop();
    }
  }, MOST_STEPS);
}

/** The phrases of `phrases` that name a control, in order (a button's name and
    state, a list item's level and place): what a reader hears of the controls,
    without the text of the page between them */
export const announced = (phrases, roles) =>
  phrases.filter(phrase => roles.some(role => phrase.startsWith(`${role}, `)));
