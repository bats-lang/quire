test.setTimeout(300000);
const timer = setTimeout(() => resolve({ answered: false }), ms);
await startLoop(page, `setTimeout(() => spin(), 0)`);
await startLoop(page, 'setTimeout(spinForever, 0)');
// await page.waitForTimeout(500) was here
 * a sleep, setTimeout(resolve, 5), is refused
