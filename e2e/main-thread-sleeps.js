/**
 * What `busyRenderers` judges of real renderers (quire#1493, keyword: main thread sleeps): `node e2e/main-thread-sleeps.js` opens, in Chrome launched
 * with the desktop project's launch options of playwright.config.js (as the tests launch it), the pages the tests keep busy and hang (busy-pages.js: the loops, the empty loop of evidence.spec.js's script spin, the page the
 * specs' hangPage hangs in a synchronous request to a server that never answers) and an idle page, and reads them with `rendererCpu` over WINDOWS windows
 * of CPU_WINDOW_MS from the loops' start, the window `capture` reads, and judges the renderers `capture` judges (`judgedRenderers`). It does so with V8's profiler off and on (the ring's categories, TRACE_CATEGORIES), and on with
 * 4 and 8 programs that spin for each CPU of the machine. A measurement, not a test: it loads the machine on purpose, and no test runs it.
 * It prints, for each page, how many windows judged it busy, the sleeps its main thread began in a window and how many of the reads found it runnable.
 */
import { chromium } from '@playwright/test';
import { spawn } from 'node:child_process';
import { createServer } from 'node:http';
import { availableParallelism } from 'node:os';
import config from '../playwright.config.js';
import { BUSY_FOR_12_S, BUSY_PAGE, EMPTY_LOOP, EMPTY_LOOP_PAGE, HUNG_PAGE, hungRequest, IDLE_PAGE, LOOPS, SPIN_FOREVER } from './busy-pages.js';
import { TRACE_CATEGORIES } from './flight-recorder.js';
import { busyRenderers, CPU_WINDOW_MS, judgedRenderers, rendererCpu } from './stall-capture.js';

// the tests' launch options: the desktop project's (its arguments, environment and executable)
const LAUNCH = config.projects.find((project) => project.name === 'desktop').use.launchOptions;
const WINDOWS = 8; // 8 windows of CPU_WINDOW_MS (1 s) and their reads end before the 12 s page does
const RUNS = [{ spinners: 0, profiler: false }, { spinners: 0, profiler: true }, { spinners: 4 * availableParallelism(), profiler: true }, { spinners: 8 * availableParallelism(), profiler: true }];

async function measure({ spinners, profiler }) {
  const spinning = [];
  const server = createServer(() => { /* never answers */ });
  let browser;
  // the cleanup covers every spinner, the server and the browser, whichever of them was started when a step throws
  try {
    for (let each = 0; each < spinners; each += 1) spinning.push(spawn(process.execPath, ['-e', 'for (;;) {}'], { stdio: 'ignore' }));
    await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
    browser = await chromium.launch(LAUNCH);
    const session = await browser.newBrowserCDPSession();
    const renderers = async () => (await session.send('SystemInfo.getProcessInfo')).processInfo.filter((process) => process.type === 'renderer').map((process) => process.id);
    const pages = [
      { name: 'spinForever', content: LOOPS, start: SPIN_FOREVER },
      { name: 'busy for 12 s', content: BUSY_PAGE, start: BUSY_FOR_12_S },
      { name: 'empty loop', content: EMPTY_LOOP_PAGE, start: EMPTY_LOOP },
      { name: 'hung', content: HUNG_PAGE, start: hungRequest(server.address().port) },
      { name: 'idle', content: IDLE_PAGE, start: null },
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
      const reading = await rendererCpu(browser, CPU_WINDOW_MS);
      const busy = busyRenderers(judgedRenderers(reading)).map((process) => process.pid);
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
    if (browser) await browser.close();
    server.close();
    for (const child of spinning) child.kill();
  }
}

for (const run of RUNS) await measure(run);
