// a test that fails on an assertion while its page answers nothing, as in quire#1523 (busy-pages.js, ENDLESS_ANSWERS)
import { test, expect } from '../fixtures.js';
import { ENDLESS_ANSWERS, GREEN_PAGE } from '../busy-pages.js';

test('busy failure', async ({ page }) => {
  await page.setContent(GREEN_PAGE);
  await page.evaluate(ENDLESS_ANSWERS);
  expect(1, 'an assertion of a busy page').toBe(2);
});
