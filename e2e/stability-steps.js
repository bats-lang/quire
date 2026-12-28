// The steps the tests of stability.spec.js and load-superseded.spec.js share (quire#1541): one module, so a spec file does not import another's tests

import { clickControl, dialog, bookPage, chapters, openReadingSettings, readingSettings } from './helpers.js';
import { holdTexts, markedSheet } from './quiet.js';

/** Whether a paragraph beginning with text has a line on the page shown */
export function onScreen(page, text) {
  return bookPage(page).evaluate((doc, text) => {
    const c = doc.getBoundingClientRect();
    return [...doc.querySelectorAll('p')].some(e => e.textContent.startsWith(text) &&
      [...e.getClientRects()].some(r => r.right > c.left && r.left < c.right && r.bottom > c.top && r.top < c.bottom));
  }, text);
}

/** Opens the reading settings on a tab, runs change, closes the sheet */
export async function change(page, tab, how) {
  await openReadingSettings(page, tab);
  await how(readingSettings(page));
  await page.keyboard.press('Escape');
}

export const group = (sheet, name, button) => sheet.getByRole('group', { name }).getByRole('button', { name: button, exact: true }).click();

export const row = (sheet, label, button) => sheet.locator('.srow', { hasText: label }).getByRole('button', { name: button, exact: true }).click();

export const slider = (sheet, name, value) => sheet.getByRole('slider', { name }).fill(String(value));

export const changes = {
  theme: sheet => group(sheet, 'Theme', 'Dark theme'),
  font: sheet => row(sheet, 'Font', 'Inter'),
  size: sheet => slider(sheet, 'Size', 26),
  lines: sheet => slider(sheet, 'Line spacing', 22),
  paragraphs: sheet => slider(sheet, 'Paragraph spacing', 20),
  margins: sheet => slider(sheet, 'Margins', 4),
  columns: sheet => group(sheet, 'Pages on screen', 'Two'),
};

/** Listens for the page's next scroll event, before the scroll is made */
export async function scrollListening(page) {
  await bookPage(page).evaluate(doc => { window.scrolled = new Promise(done => doc.addEventListener('scroll', () => done(), { once: true })); });
}

export const part = (id, text) => `<p id="${id}">${text}</p>`;

/** Every text the banner shows from now on, kept in the page */
export const alertsKept = page => page.evaluate(() => {
  window.saidAlerts = [];
  const look = () => { for (const alert of document.querySelectorAll('[role="alert"]')) if (alert.checkVisibility() && alert.textContent) window.saidAlerts.push(alert.textContent); };
  new MutationObserver(look).observe(document.body, { childList: true, subtree: true, attributes: true, characterData: true });
});

export async function jumpTo(page, label) {
  await clickControl(page, 'Contents');
  await dialog(page, 'Contents').getByRole('tabpanel', { name: 'Contents' }).getByRole('button', { name: label, exact: true }).click();
}

/** Three chapters, each with a part deep in it, the second's sheet held by holdTexts (its mark: Slow second) */
export function sheetBook(title, third = {}, files = []) {
  const [first, second, last] = chapters(3, 40);
  const sheet = markedSheet('second.css', 'Slow second');
  const deep = (chapter, words, k) => chapter.body + part('part', words) + chapter.body.replaceAll(`Para ${k}.`, `More ${k}.`);
  return {
    title, author: 'Stability', storeChapters: false,
    rawChapters: [{ body: deep(first, 'Deep in the first', 1) }, { body: deep(second, 'Deep in the second', 2), head: sheet.head }, { body: deep(last, 'Deep in the third', 3), ...third }],
    toc: ['First', 'Second', 'Third'].flatMap((label, k) => [{ label, href: `chapter${k + 1}.xhtml` }, { label: `${label} part`, href: `chapter${k + 1}.xhtml#part` }]),
    extraFiles: [sheet.file, ...files],
  };
}
