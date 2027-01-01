// The reader's panels are modal (Material 3's modal bottom sheet, the
// WAI-ARIA modal dialog): while one is open the page behind it does not
// turn (no tap, drag or key reaches it), a tap on the scrim outside it
// closes it, the focus stays inside it and goes back to the button that
// opened it, and Escape closes it.

import { test, expect, onAndroid } from './fixtures.js';
import { attemptsOf } from './attempt-log.js';
import { held } from './budget-wait.js';
import { start, readBook, chapters, bookPage, dialog, place, clickControl, control, showChrome, rawMouse, framesPassed, touchPath, straight, appleDevice, bareReader } from './helpers.js';

// Each panel the bars open: its button (the bottom bar's, or the top
// bar's Search) and its dialog's name
const panels = [
  { button: 'Reading settings', name: 'Reading settings' },
  { button: 'Contents', name: 'Contents' },
  { button: 'Annotations', name: 'Annotations' },
  { button: 'Search in book', name: 'Search in book', top: true },
];

const opener = (page, panel) => panel.top
  ? page.getByRole('navigation', { name: 'Book' }).getByRole('button', { name: panel.button, exact: true })
  : control(page, panel.button);

async function open(page, panel) {
  if (panel.top) {
    await showChrome(page);
    await opener(page, panel).click();
  } else {
    await clickControl(page, panel.button);
  }
  const sheet = dialog(page, panel.name);
  await expect(sheet).toBeVisible();
  await expect(sheet).toHaveAttribute('aria-modal', 'true');
  // the focus is inside the panel
  await expect(sheet.locator(':focus')).toHaveCount(1);
  return sheet;
}

// A point of the page's box outside the panel's, in a side's tap zone,
// where a tap would turn the page; null when the panel covers both
async function outside(page, sheet) {
  const pageBox = await bookPage(page).boundingBox();
  const box = await sheet.boundingBox();
  for (const y of [pageBox.y + pageBox.height / 3, pageBox.y + 24]) {
    for (const x of [pageBox.x + 12, pageBox.x + pageBox.width - 12]) {
      const inside = x >= box.x && x <= box.x + box.width && y >= box.y && y <= box.y + box.height;
      if (!inside) return { x, y };
    }
  }
  return null;
}

// A drag of touch pointer events on the page itself, as the gestures
// recognizer gets them (dispatched to the page, so past the scrim: what
// stops it is the reader's own check)
const touchDrag = (page, x0, x1, y) => touchPath(bookPage(page), straight(x0, x1, y), 16, { id: 41 });

// The panels are modal, and their focus goes round, in Material's look and in Apple's (keyword: look structure)
const LOOKS = ['Material', 'Apple'];
const inLook = look => (look === 'Material' ? '' : `, in ${look}'s look`);

/** The page about to open wears look: Apple's by the device it is played on */
async function lookPlayed(page, look, testInfo) {
  test.skip(look === 'Apple' && onAndroid(testInfo), 'an app shell is Material by itself');
  if (look === 'Apple') await page.addInitScript(appleDevice);
}

async function reading(page, title) {
  const errors = await start(page);
  await readBook(page, { title, author: 'Modal Tests', rawChapters: chapters(2, 40) });
  // one page on, so a turn either way would show
  await clickControl(page, 'Next page');
  await expect.poll(async () => (await place(page)).p).toBe(2);
  return errors;
}

for (const panel of panels) for (const look of LOOKS) {
  test(`${panel.button}: the page does not turn behind the panel, the scrim closes it and the focus goes back${inLook(look)}`, async ({ page }, testInfo) => {
    await lookPlayed(page, look, testInfo);
    const errors = await reading(page, `Modal ${panel.button}`);
    const before = await place(page);
    let sheet = await open(page, panel);

    // keys: none turns the page, and the panel stays
    for (const key of ['ArrowRight', 'ArrowLeft', 'PageDown', 'PageUp']) await page.keyboard.press(key);
    await expect(sheet).toBeVisible();
    // a touch drag on the page reaches no recognizer
    const pageBox = await bookPage(page).boundingBox();
    const mid = pageBox.x + pageBox.width / 2;
    await touchDrag(page, mid + 80, mid - 80, pageBox.y + pageBox.height / 2);
    await touchDrag(page, mid - 80, mid + 80, pageBox.y + pageBox.height / 2);
    await framesPassed(page);
    expect(await place(page)).toEqual(before);
    await expect(sheet).toBeVisible();

    // a drag across the page area outside the panel lands on the scrim:
    // the page stays where it was
    const point = await outside(page, sheet);
    expect(point, 'the scrim shows beside or above the panel').not.toBeNull();
    await rawMouse(page, 'move', point.x, point.y);
    await rawMouse(page, 'down');
    await rawMouse(page, 'move', point.x + 40, point.y, { steps: 4 });
    await rawMouse(page, 'up');
    await framesPassed(page);
    expect(await place(page)).toEqual(before);

    // a tap on the scrim, in a side's tap zone: the panel closes, the
    // page stays, and the focus is back on the button that opened it
    if (!(await sheet.isVisible())) sheet = await open(page, panel);
    await rawMouse(page, 'click', point.x, point.y);
    await expect(sheet).toBeHidden();
    await expect(page.locator('#panel-scrim')).toBeHidden();
    await expect(opener(page, panel)).toBeFocused();
    await framesPassed(page);
    expect(await place(page)).toEqual(before);

    // Escape closes it too, the focus back on its button
    sheet = await open(page, panel);
    await page.keyboard.press('Escape');
    await expect(sheet).toBeHidden();
    await expect(opener(page, panel)).toBeFocused();
    expect(await place(page)).toEqual(before);

    // the page turns again once the panel is gone
    await page.keyboard.press('ArrowRight');
    await expect.poll(async () => (await place(page)).p).toBe(before.p + 1);
    expect(errors).toEqual([]);
  });
}

// quire#1380: a click answered after its allowance was made all the same. The page's answer is held open (a listener
// before the app's makes a synchronous request that the test answers only once clickControl has noted the click
// failed), so the panel opens after the click timed out; the button is then inert behind it, and clickControl takes
// the panel as its click's, never clicking again. No time is waited on but the click's own allowance. A route never sees
// a request the app's service worker answers, so the worker is blocked (as reader.spec.js's late face). The held page
// answers no evaluate for over 5 s, so every passing run prints a `[stall-capture] page did not answer an evaluate within
// 5 s` and writes a pwa-evidence file named for this test: the hold, not a stall
test.describe('a click answered late', () => {
  test.use({ serviceWorkers: 'block' });

  test('a panel button whose click is answered after the click allowance opens its panel once (quire#1380)', async ({ page }) => {
    const errors = await reading(page, 'Modal Held');
    const log = attemptsOf(page);
    expect(log, 'the stall watch keeps the attempts of the page').not.toBeNull();
    const failed = () => log.entries.some(entry => entry.step === 'clickControl' && entry.outcome === 'failed');
    let asked = 0;
    await page.route('**/held-click-answer', async (route) => {
      asked += 1;
      await expect.poll(failed, { message: 'the click held open times out (its answer waits for that)', timeout: 60000 }).toBe(true);
      await route.fulfill({ body: 'answered' });
    });
    await page.evaluate(() => {
      window.heldClicks = 0;
      window.addEventListener('click', (event) => {
        if (!event.target.closest('#typography-button')) return;
        window.heldClicks += 1;
        if (window.heldClicks > 1) return;
        const request = new XMLHttpRequest();
        request.open('GET', '/held-click-answer', false);
        request.send();
      }, true);
    });
    await clickControl(page, panels[0].button);
    const sheet = dialog(page, panels[0].name);
    await expect(sheet).toBeVisible();
    expect(failed(), 'the first click timed out while its answer was held').toBe(true);
    expect(asked, 'the answer was asked for once').toBe(1);
    expect(await page.evaluate(() => window.heldClicks), 'the button was clicked once').toBe(1);
    await page.keyboard.press('Escape');
    await expect(sheet).toBeHidden();
    expect(errors).toEqual([]);
  });
});

/** The tries of the log's entries from `from` on that failed, each with why */
const failedTries = (log, from) => log.entries.slice(from).filter(entry => entry.outcome === 'failed').map(entry => `${entry.step} ${entry.attempt}: ${entry.why}`);

// quire#1510: a click behind a task the page is held in fails no try (keyword: event-wait)
test.describe('a click behind a task of the page', () => {
  test.use({ serviceWorkers: 'block' });

  test('a panel button clicked while the page is in a task opens its panel with no try failed (quire#1510)', async ({ page }) => {
    const errors = await reading(page, 'Modal Behind');
    const log = attemptsOf(page);
    expect(log, 'the stall watch keeps the attempts of the page').not.toBeNull();
    let asked = 0;
    let release;
    const released = new Promise(resolve => { release = resolve; });
    await page.route('**/held-task', async (route) => {
      asked += 1;
      await released;
      await route.fulfill({ body: 'answered' });
    });
    const from = log.entries.length;
    const { metrics, push } = log;
    const evaluate = page.evaluate.bind(page);
    let holding = false;
    let releasedBy = null;
    const letGo = (why) => {
      if (!holding) return;
      holding = false;
      releasedBy = why;
      release();
    };
    log.metrics = async (entry) => {
      if (asked === 0 && entry.step === 'showChrome' && entry.attempt === 'wait' && entry.outcome === 'ok') {
        await evaluate(() => { setTimeout(() => { const request = new XMLHttpRequest(); request.open('GET', '/held-task', false); request.send(); }, 0); });
        await expect.poll(() => asked, { message: 'the page is in the held task', timeout: 0 }).toBe(1);
        holding = true;
      }
      return metrics(entry);
    };
    log.push = (entry) => {
      if (entry.outcome === 'failed') letGo('a try failed');
      return push(entry);
    };
    page.evaluate = (work, ...rest) => {
      if (typeof work === 'function' && work.name === 'taskOver') letGo('the page asked to answer after its task');
      return evaluate(work, ...rest);
    };
    try {
      await clickControl(page, panels[0].button);
    } finally {
      Object.assign(log, { metrics, push });
      page.evaluate = evaluate;
      release();
    }
    expect(releasedBy, 'the hold ended when the helper asked the page to answer after its task').toBe('the page asked to answer after its task');
    const sheet = dialog(page, panels[0].name);
    await expect(sheet).toBeVisible();
    expect(asked, 'the page was held once').toBe(1);
    expect(failedTries(log, from), 'no try failed behind the held task').toEqual([]);
    await page.keyboard.press('Escape');
    await expect(sheet).toBeHidden();
    expect(errors).toEqual([]);
  });
});

// quire#1520: a step of the bars' tap made while the page is held in a task ends when the task does, not at a limit (keyword: event-wait).
// The hold is let go once the step was asked with no limit of its own, or once its limit failed it
test.describe('the bars\' tap behind a task of the page', () => {
  test.use({ serviceWorkers: 'block' });

  for (const step of ['boundingBox', 'hover']) {
    test(`the tap's ${step} made while the page is in a task brings the bars up with no try failed (quire#1520)`, async ({ page }) => {
      const errors = await reading(page, 'Bars Behind');
      await bareReader(page);
      const hold = held();
      let asked = 0;
      await page.route('**/held-task', async (route) => {
        asked += 1;
        await hold.promise;
        await route.fulfill({ body: 'answered' });
      });
      const log = attemptsOf(page);
      const from = log.entries.length;
      const { push } = log;
      log.push = (entry) => {
        if (entry.outcome === 'failed') hold.release();
        return push(entry);
      };
      const locators = Object.getPrototypeOf(page.locator('html'));
      const made = locators[step];
      locators[step] = async function (options) {
        locators[step] = made;
        await page.evaluate(() => { setTimeout(() => { const request = new XMLHttpRequest(); request.open('GET', '/held-task', false); request.send(); }, 0); });
        await expect.poll(() => asked, { message: 'the page is in the held task', timeout: 0 }).toBe(1);
        const answer = made.call(this, options);
        if (options.timeout === 0) hold.release();
        return answer;
      };
      try {
        await showChrome(page);
      } finally {
        locators[step] = made;
        log.push = push;
        hold.release();
      }
      expect(asked, 'the page was held once').toBe(1);
      expect(failedTries(log, from), 'no try failed behind the held task').toEqual([]);
      expect(errors).toEqual([]);
    });
  }

  test('bars an act takes down before showChrome reads them are tapped up with no try failed (quire#1520)', async ({ page }) => {
    const errors = await reading(page, 'Bars Down');
    await showChrome(page);
    const log = attemptsOf(page);
    const from = log.entries.length;
    const evaluate = page.evaluate.bind(page);
    // the act is made as showChrome first asks the page to answer
    page.evaluate = async (work, ...rest) => {
      if (work.name !== 'taskOver') return evaluate(work, ...rest);
      page.evaluate = evaluate;
      await page.keyboard.press('t');
      return evaluate(work, ...rest);
    };
    try {
      await showChrome(page);
    } finally {
      page.evaluate = evaluate;
    }
    await expect(control(page, 'Previous page')).toBeVisible();
    expect(failedTries(log, from), 'no try waited for bars that had gone').toEqual([]);
    expect(errors).toEqual([]);
  });
});

// a control that is not there fails clickControl with the locator's own call log, not a bare timeout of the tries
test('a click on a control that is not there fails naming the control (quire#1380)', async ({ page }) => {
  const errors = await reading(page, 'Modal Missing');
  const failure = await clickControl(page, 'No such control').then(() => null, (error) => error);
  expect(failure, 'the click on a control that is not there fails').not.toBeNull();
  expect(failure.message).toContain("getByRole('button', { name: 'No such control', exact: true })");
  expect(errors).toEqual([]);
});

for (const look of LOOKS) test(`Tab keeps to an open panel, round from its last element to its first and back${inLook(look)}`, async ({ page }, testInfo) => {
  await lookPlayed(page, look, testInfo);
  const errors = await reading(page, 'Modal Tab');
  const sheet = await open(page, panels[0]);
  const focusedId = () => page.evaluate(() => document.activeElement && document.activeElement.id);
  const inside = () => sheet.evaluate(el => el.contains(document.activeElement));
  // forward, past the panel's last element (Reset reading settings): round
  // to its first, Close (Done in Apple's look) in its head
  await sheet.getByRole('button', { name: 'Reset reading settings', exact: true }).focus();
  await page.keyboard.press('Tab');
  expect(await inside()).toBe(true);
  expect(await focusedId()).toBe('typography-close');
  await expect(page.locator('#typography-close')).toHaveText(look === 'Apple' ? 'Done' : 'Close');
  // back from the first: round to the last
  await page.keyboard.press('Shift+Tab');
  expect(await focusedId()).toBe('typography-reset');
  // all the way round, never leaving the panel
  for (let i = 0; i < 40; i++) {
    await page.keyboard.press('Tab');
    expect(await inside()).toBe(true);
  }
  await page.keyboard.press('Escape');
  await expect(sheet).toBeHidden();
  expect(errors).toEqual([]);
});
