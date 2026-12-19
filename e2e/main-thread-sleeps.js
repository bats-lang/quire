/**
 * What `busyRenderers` judges of real renderers (quire#1493, keyword: main thread sleeps): `node e2e/main-thread-sleeps.js` opens, in Chrome as the
 * tests launch it, the pages the tests keep busy (busy-pages.js), the empty loop of evidence.spec.js's script spin, a page hung in a synchronous request
 * to a server that never answers (as stall-capture.spec.js's hangPage) and an idle page, and reads them with `rendererCpu` over WINDOWS windows of 1 s
 * from the loops' start, the window `capture` reads. It does so with V8's profiler off and on (the ring's categories, TRACE_CATEGORIES), and on with
 * 4 and 8 programs that spin for each CPU of the machine. A measurement, not a test: it loads the machine on purpose, and no test runs it.
 * It prints, for each page, how many windows judged it busy, the sleeps its main thread began in a window and how many of the reads found it runnable.
 */
import { chromium } from '@playwright/test';
import { spawn } from 'node:child_process';
import { createServer } from 'node:http';
import { availableParallelism } from 'node:os';
import { BUSY_FOR_12_S, LOOPS, SPIN_FOREVER } from './busy-pages.js';
import { TRACE_CATEGORIES } from './flight-recorder.js';
import { busyRenderers, rendererCpu } from './stall-capture.js';

const WINDOWS = 8; // 8 windows of 1 s and their reads end before the 12 s page does
const RUNS = [{ spinners: 0, profiler: false }, { spinners: 0, profiler: true }, { spinners: 4 * availableParallelism(), profiler: true }, { spinners: 8 * availableParallelism(), profiler: true }];

async function measure({ spinners, profiler }) {
  const spinning = Array.from({ length: spinners }, () => spawn(process.execPath, ['-e', 'for (;;) {}'], { stdio: 'ignore' }));
  const server = createServer(() => { /* never answers */ });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const browser = await chromium.launch();
  try {
    const session = await browser.newBrowserCDPSession();
    const renderers = async () => (await session.send('SystemInfo.getProcessInfo')).processInfo.filter((process) => process.type === 'renderer').map((process) => process.id);
    const pages = [
      { name: 'spinForever', content: LOOPS, start: SPIN_FOREVER },
      { name: 'busy for 12 s', content: '<!doctype html><title>Busy</title>', start: BUSY_FOR_12_S },
      { name: 'empty loop', content: '<!doctype html><p>spin</p>', start: 'setTimeout(function spinForeverForEvidence() { for (;;) {} }, 0)' },
      { name: 'hung', content: '<!doctype html><title>Hung</title>', start: `setTimeout(() => { const request = new XMLHttpRequest(); request.open('GET', 'http://127.0.0.1:${server.address().port}/never', false); request.send(); }, 0)` },
      { name: 'idle', content: '<!doctype html><title>Idle</title>', start: null },
    ];
    for (const each of pages) {
      const before = await renderers();
      each.page = await (await browser.newContext()).newPage();
      await each.page.setContent(each.content);
      each.pid = (await renderers()).find((pid) => !before.includes(pid));
      each.windows = [];
    }
    if (profiler) await session.send('Tracing.start', { traceConfig: { recordMode: 'recordContinuously', includedCategories: TRACE_CATEGORIES } });
    // each start is a setTimeout, so the evaluate answers at once and the loop or the hung request runs after it
    for (const each of pages) if (each.start) await each.page.evaluate(each.start);
    for (let window = 0; window < WINDOWS; window += 1) {
      const reading = await rendererCpu(browser, 1000);
      // the renderers that were there at the window's start, as capture gives busyRenderers (keyword: main thread sleeps)
      const busy = busyRenderers(reading.filter((process) => process.type === 'renderer' && process.cpuSeconds !== null)).map((process) => process.pid);
      for (const each of pages) {
        const read = reading.find((process) => process.pid === each.pid);
        each.windows.push({ busy: busy.includes(each.pid), sleeps: read.mainThreadSleeps, runnable: [...read.mainThreadStates].filter((letter) => letter === 'R').length, reads: read.mainThreadStates.length });
      }
    }
    console.log(`${spinners} programs spinning, V8's profiler ${profiler ? 'on' : 'off'}:`);
    const range = (values) => `${Math.min(...values)} to ${Math.max(...values)}`;
    for (const each of pages) {
      const windows = each.windows;
      console.log(`  ${each.name}: busy in ${windows.filter((window) => window.busy).length} of ${windows.length} windows, sleeps ${range(windows.map((window) => window.sleeps))}, runnable at ${range(windows.map((window) => window.runnable))} of ${windows[0].reads} reads`);
    }
  } finally {
    await browser.close();
    server.close();
    for (const child of spinning) child.kill();
  }
}

for (const run of RUNS) await measure(run);
