/**
 * Completeness of the evidence (#575), proved by induced faults: for each class of failure the table on quire#575
 * lists, a test makes it happen on purpose and asserts that the artifact holds the field that identifies it. Where the
 * class is not this suite's to cause (a hypervisor stall, memory corruption), the test induces what the substitute
 * observes. The recorder must be on (CI, or QUIRE_FLIGHT=1 with sudo): these tests prove what it lands. Keyword: evidence.
 */

import { createServer } from 'node:http';
import { Worker } from 'node:worker_threads';
import { pathToFileURL } from 'node:url';
import { createRequire } from 'node:module';
import { closeSync, existsSync, watch, mkdirSync, openSync, readdirSync, readFileSync, renameSync, rmSync, statSync, truncateSync, unlinkSync, writeFileSync } from 'node:fs';
import { execFile, spawn, spawnSync } from 'node:child_process';
import { join } from 'node:path';
import { createReadStream, createWriteStream } from 'node:fs';
import { Readable } from 'node:stream';
import { pipeline } from 'node:stream/promises';
import { createGunzip, createGzip, gunzipSync, gzipSync } from 'node:zlib';
import { createInterface } from 'node:readline';
import { test, expect } from './fixtures.js';
import { arm, capture, CAPTURE_MOST_MS, CRASH_RECORD_MOST_MS, NATIVE_MOST_MS, stallWatch as makeWatch } from './stall-capture.js';
import { callOfThread, capabilities, diskEvidence, evidenceCheckBinary, evidenceCheckRun, incompleteCapture, lastFrame, missingEvidence, pageDom, pageState, parseBlocked, parseFutexSyscall, symbolEvidence } from './evidence.js';
import { pixelDiff } from './relaunch.js';
import { futexAnalysis, inputPathOf, ringContent, ringReach, scriptOf, traceEvents, SCRIPT_STACKS_MOST, SCRIPT_THREADS_MOST } from './flight-recorder.js';
import { callerOf, pressesOf } from './press-record.js';
import { INSTANCE_VARIABLE, OUT_VARIABLE, keepBoth, keepKernel, nowSeconds, pauseInstance, readSyscall, ringSeen, ringState, ringStats, startBrowserTrace, startKernel, startWatchdog, stopKernel, stopWatchdog, wanted } from './flight-recorder.js';
import * as watchdogModule from './flight-watchdog.js';
import { RING_LINES, Watchdog } from './flight-watchdog.js';
import { heartbeatLimitMs, heartbeatQuiet, processState, resumeUntilRunning } from './preflight.js';
import { startBlockedProcess } from './blocked-process.js';
import { EMPTY_LOOP, EMPTY_LOOP_PAGE, ENDLESS_ANSWERS, GREEN_PAGE, HUNG_PAGE, hungRequest } from './busy-pages.js';
import { memoryReclaim, runnerLoad } from './runner-load.js';
import { LINES_KEPT, LOCK_NAME, LOCK_RENEW_MS, RING_LINE, RING_STAMP, LOCK_UNREADABLE_MS, leaveRing, readblock, segmentsIn, withRingLock, withRingLockAsync } from './flight-tracefs.js';
import { COST_FILE } from './preflight.js';
import { rootLimit, rootOptions } from './flight-recorder.js';
import { ended, eventOf, gate, held, untilEvent, whenEnded } from './budget-wait.js';
import { whileHeld } from './event-order.js';
import EvidenceReporter, { machineNow, redLine } from './evidence-reporter.js';
import { countedBeforeFirstPage } from './layout-budget.js';

/**
 * The job's last step on `reports` (parsed JSON), run as the bats program `tools/evidence-check` runs it (quire#1193): the reports are
 * written as files, `sidecar` as the runner's records, `fatal` as the monitor's note, and the program runs in a directory of its own.
 * Answers the fields it names missing, its exit status and its whole text (its summary too, on standard output).
 */
function jobCheck(testInfo, reports, sidecar = [], { requireReport = false, fatal = [], requireCapture = false, summary = null, group = '', relativeTo = null } = {}) {
  const base = testInfo.outputPath(`job-${(jobCheck.count = (jobCheck.count || 0) + 1)}`);
  const cwd = relativeTo || join(base, 'cwd');
  mkdirSync(join(base, 'cwd', 'test-results', 'runner-evidence'), { recursive: true });
  mkdirSync(cwd, { recursive: true });
  const files = reports.map((report, at) => { const path = join(base, `report-${at}.json`); writeFileSync(path, JSON.stringify(report)); return path; });
  if (sidecar.length) writeFileSync(join(base, 'cwd', 'test-results', 'runner-evidence', 'runner-evidence-1.json'), JSON.stringify(sidecar));
  if (fatal.length) mkdirSync(join(cwd, 'flight-watchdog'), { recursive: true });
  if (fatal.length) writeFileSync(join(cwd, 'flight-watchdog', 'FATAL.txt'), `EVIDENCE MISSING: ${fatal[0]}\n`);
  const args = [...files, '--results', join(base, 'cwd', 'test-results')];
  if (requireReport) args.push('--require-report');
  if (requireCapture) args.push('--require-capture');
  if (group) args.push('--group', group);
  if (summary !== null) args.push('--summary', summary);
  const ran = evidenceCheckRun(args, { cwd });
  const marker = '::error title=EVIDENCE MISSING::EVIDENCE MISSING: ';
  return { ...ran, fields: ran.text.split('\n').filter((line) => line.startsWith(marker)).map((line) => line.slice(marker.length)) };
}
const fieldsOf = (testInfo, reports, sidecar, options) => jobCheck(testInfo, reports, sidecar, options).fields;

function desktopOnly(testInfo) {
  test.skip(testInfo.project.name !== 'desktop', 'the renderer and the machine do not depend on the project: once, in desktop, is enough');
}

/** The recorder is on: these tests prove what it records, so a run without it fails here, saying how to turn it on. */
async function recorderOn() {
  expect(wanted(), 'run with CI=true or QUIRE_FLIGHT=1 (and sudo): the evidence tests prove what the recorder lands').toBe(true);
  expect(process.env[INSTANCE_VARIABLE], 'the kernel ring started in global setup').toBeTruthy();
  // no capture stops the ring (ring snapshot, #910), so there is nothing to start again here
}

// a ring is read a line at a time (ringSeen): one that recorded a whole run is larger than a string can be
const ringHas = async (file, patterns) => ringSeen(file, patterns);
const processes = async (browser) => {
  const session = await browser.newBrowserCDPSession();
  try { return (await session.send('SystemInfo.getProcessInfo')).processInfo; } finally { await session.detach(); }
};

/** A synchronous request to a server that never answers: the main thread is blocked in an untimed futex wait, as in #575. */
async function hangPage(page, stallWatch, testInfo) {
  const held = new Set();
  const reached = gate(testInfo, 'the page\'s synchronous request reached the server');
  const server = createServer(() => { /* never answers */ });
  server.on('connection', (socket) => { held.add(socket); reached.open(); });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();
  await page.setContent(HUNG_PAGE);
  const session = await stallWatch.session(page);
  await session.send('Runtime.evaluate', { expression: hungRequest(port) });
  // `reached` is the page's synchronous request arriving: the renderer is inside the hang from then on
  return { reached: () => reached.wait(), release() { for (const socket of held) socket.destroy(); server.close(); } };
}

test('an untimed futex wait in the renderer\'s main thread: the word, its neighbours, the waker candidates, the kernel ring, the trace and the symbols land', { tag: '@serial' }, async ({ page, stallWatch }, testInfo) => {
  desktopOnly(testInfo);
  await recorderOn();
  test.setTimeout(testInfo.timeout + NATIVE_MOST_MS);
  const hang = await hangPage(page, stallWatch, testInfo);
  let found;
  try { found = await stallWatch.next(page); } finally { hang.release(); }
  expect(found.flight.error).toBeUndefined();
  const word = (found.futex || []).find((each) => each.untimed);
  expect(word, `a renderer waits in an untimed futex: ${JSON.stringify(found.futex)}`).toBeTruthy();
  // the word and what is around it, as the process holds them
  expect(word.memory.bytes, JSON.stringify(word.memory)).toMatch(/^[0-9a-f]{128}$/);
  // the threads that could signal it
  expect(word.candidates.length).toBeGreaterThan(1);
  expect(word.candidates.some((thread) => /IO|Compositor|ThreadPool/.test(thread.comm))).toBe(true);
  // the kernel ring: this thread's wait on this address, untimed, and what woke it last
  const history = word.ring;
  expect(history.error, JSON.stringify(history)).toBeUndefined();
  expect(history.waiter.lastWait.untimed).toBe(true);
  expect(history.waiter.lastWait.address.replace(/^0+/, '')).toBe(word.address.replace(/^0+/, ''));
  expect(history.waiter.sleepingMs).toBeGreaterThanOrEqual(0);
  expect(Array.isArray(history.onAddress.wakers)).toBe(true);
  // the ring is the run's, with the CPU-level story around the wait
  expect((await ringHas(found.flight.kernel.file, { switched: /sched_switch/ })).switched, 'the ring holds the scheduler').not.toBeNull();
  // Chrome's trace holds the renderer's own events
  const trace = JSON.parse(gunzipSync(readFileSync(found.flight.browserTrace.file)).toString());
  expect((trace.traceEvents || trace).some((event) => event.pid === word.pid)).toBe(true);
  // the frames: named, or unavailable with the reason and the module and offset of each frame to resolve them later
  // the frames: some are named and some are not; for the ones that are not, why, and the module and offset of each (always asserted:
  // on the runner 5 of 7 main-thread frames are named, and the unnamed ones are what an offline lookup takes)
  const symbols = found.symbols.find((each) => each.pid === word.pid);
  expect(symbols.buildId).toMatch(/^[0-9a-f]{40}$/);
  expect(symbols.frames).toBeGreaterThan(symbols.named);
  expect(symbols.unnamed.length, 'the frames without a name are listed').toBe(Math.min(symbols.frames - symbols.named, 20));
  expect(symbols.unnamed[0].module).toBeTruthy();
  expect(symbols.unnamed[0].offset).toMatch(/^0x[0-9a-f]+$/);
  expect(symbols.state).toMatch(/^(unavailable: .*build id [0-9a-f]{40}|debug file found: |named by the binary)/);
  // the registers of the wait, and the traffic: Chrome's trace names the Mojo interfaces and the ring the sockets (G1 and G4 of #575)
  expect(word.registers.sp).toMatch(/^0x[0-9a-f]+$/);
  expect(new Set(trace.traceEvents ? trace.traceEvents.map((event) => event.cat) : trace.map((event) => event.cat)).size).toBeGreaterThan(2);
  expect((await ringHas(found.flight.kernel.file, { traffic: /sys_(recvmsg|sendmsg|epoll_pwait)/ })).traffic, 'the ring holds the Mojo traffic').not.toBeNull();
  expect(found.test).toBe(testInfo.title);
  expect(found.pageAgeMs).toBeGreaterThan(0);
  expect(found.disk.length).toBeGreaterThanOrEqual(3);
});

test('a script spin: the page answers no evaluate, and no native attach is made to a busy renderer', { tag: '@serial' }, async ({ page, stallWatch }, testInfo) => {
  desktopOnly(testInfo);
  await recorderOn();
  test.setTimeout(testInfo.timeout + CAPTURE_MOST_MS);
  await page.setContent(EMPTY_LOOP_PAGE);
  const session = await stallWatch.session(page);
  await session.send('Runtime.evaluate', { expression: EMPTY_LOOP });
  const found = await stallWatch.next(page);
  expect(found.evaluate.answered).toBe(false);
  expect(found.presumedBusy).toBeTruthy();
  expect(found.native).toBeUndefined();
  await session.send('Runtime.terminateExecution');
  await expect.poll(() => page.evaluate(() => 1), { timeout: 0 }).toBe(1);
});

test('a renderer that crashes: the browser reports it, and the ring holds the signal and the exit', { tag: '@serial' }, async ({ browser, stallWatch }, testInfo) => {
  desktopOnly(testInfo);
  await recorderOn();
  // a live browser's trace may use all of its limits, so the record may take CRASH_RECORD_MOST_MS, and a record that is not made says why (quire#1055)
  test.setTimeout(testInfo.timeout + CRASH_RECORD_MOST_MS);
  const context = await browser.newContext();
  const crashing = await context.newPage();
  await crashing.setContent('<p>about to crash</p>');
  const before = (await processes(browser)).filter((each) => each.type === 'renderer').map((each) => each.id);
  const browserPid = (await processes(browser)).find((each) => each.type === 'browser').id;
  crashing.goto('chrome://crash').catch(() => {});
  await stallWatch.crashRecorded(browserPid);
  const gone = before.filter((pid) => !existsSync(`/proc/${pid}`));
  expect(gone.length, 'one renderer died').toBeGreaterThanOrEqual(1);
  const seenGone = await ringHas(stallWatch.state.flight.kernel.file, { gone: new RegExp(`(signal_generate: sig=11 .*pid=(${gone.join('|')}) )|(sched_process_exit: .*pid=(${gone.join('|')}) )`) });
  expect(seenGone.gone, 'the signal or the exit of the renderer is in the ring').not.toBeNull();
  const written = readdirSync(testInfo.outputDir).filter((name) => /^crash-\d+\.json$/.test(name));
  expect(written.length).toBeGreaterThan(0);
  const body = JSON.parse(readFileSync(join(testInfo.outputDir, written[0]), 'utf8'));
  expect(body.reason).toMatch(/crashed/);
  expect(body.kernelLog).toBeTruthy();
  expect(body.flight.browserTrace.file, 'the browser lived, so its trace is there').toBeTruthy();
  await context.close();
});

test('a memory error a sanitizer finds in a process of the run: its report is in the crash capture', { tag: '@serial' }, async ({ browser, stallWatch }, testInfo) => {
  desktopOnly(testInfo);
  await recorderOn();
  // a live browser's trace may use all of its limits, so the record may take CRASH_RECORD_MOST_MS, and a record that is not made says why (quire#1055)
  test.setTimeout(testInfo.timeout + CRASH_RECORD_MOST_MS);
  const directory = testInfo.outputPath('asan');
  mkdirSync(directory, { recursive: true });
  const source = testInfo.outputPath('use-after-free.c');
  const program = testInfo.outputPath('use-after-free');
  writeFileSync(source, '#include <stdlib.h>\nint main(void) { char *p = malloc(8); free(p); p[0] = 1; return 0; }\n');
  const built = await ended(testInfo, 'gcc', ['-fsanitize=address', '-g', source, '-o', program]);
  expect(built.status, built.stderr).toBe(0);
  const ran = await ended(testInfo, program, [], { env: { ...process.env, ASAN_OPTIONS: `log_path=${directory}/asan:detect_leaks=0` } });
  expect(ran.status).not.toBe(0);
  const kept = process.env.QUIRE_SANITIZER_LOGS;
  process.env.QUIRE_SANITIZER_LOGS = directory;
  try {
    const context = await browser.newContext();
    const crashing = await context.newPage();
    await crashing.setContent('<p>about to crash</p>');
    const browserPid = (await processes(browser)).find((each) => each.type === 'browser').id;
    crashing.goto('chrome://crash').catch(() => {});
    await stallWatch.crashRecorded(browserPid);
    await expect.poll(() => readdirSync(testInfo.outputDir).some((name) => /^crash-\d+\.json$/.test(name)), { timeout: 0 }).toBe(true);
    const body = JSON.parse(readFileSync(join(testInfo.outputDir, readdirSync(testInfo.outputDir).find((name) => /^crash-\d+\.json$/.test(name))), 'utf8'));
    expect(body.sanitizer[0].summary).toMatch(/AddressSanitizer: heap-use-after-free/);
    expect(body.sanitizer[0].head).toContain('use-after-free.c');
    await context.close();
  } finally {
    if (kept === undefined) delete process.env.QUIRE_SANITIZER_LOGS; else process.env.QUIRE_SANITIZER_LOGS = kept;
  }
});

test('a browser process killed: the ring holds the signal and the exit, and the trace says why it is not there', { tag: '@serial' }, async ({ playwright, launchOptions }, testInfo) => {
  desktopOnly(testInfo);
  await recorderOn();
  // the record of a dead browser may take as long as its own limits (CRASH_RECORD_MOST_MS), and a record that is not made says why (quire#1055)
  test.setTimeout(testInfo.timeout + CRASH_RECORD_MOST_MS);
  const own = await playwright.chromium.launch(launchOptions);
  const watch = makeWatch(own, testInfo);
  try {
    const context = await own.newContext();
    await context.newPage();
    const browserPid = (await processes(own)).find((each) => each.type === 'browser').id;
    process.kill(browserPid, 'SIGSEGV');
    await watch.crashRecorded(browserPid);
    const seenBrowser = await ringHas(watch.state.flight.kernel.file, { signal: new RegExp(`signal_generate: sig=11 .*pid=${browserPid} `), exit: new RegExp(`sched_process_exit: .*pid=${browserPid} `) });
    expect(seenBrowser.signal, 'the signal is in the ring').not.toBeNull();
    expect(seenBrowser.exit, 'the exit is in the ring').not.toBeNull();
    expect(watch.state.browserGone).toBe(true);
    expect(watch.state.flight.browserTrace.unavailable || watch.state.flight.browserTrace.error, 'the missing trace says why').toBeTruthy();
    expect(await watch.verify(), 'a dead browser needs no trace').toEqual([]);
  } finally {
    await watch.stop();
    await own.close().catch(() => {});
  }
});

test('a frozen compositor (the GPU process stopped): the page answers but makes no frame, and the capture shows the stopped process', { tag: '@serial' }, async ({ page, browser }, testInfo) => {
  desktopOnly(testInfo);
  await recorderOn();
  test.setTimeout(testInfo.timeout + CAPTURE_MOST_MS);
  await page.setContent('<p>no frames</p>');
  const gpu = (await processes(browser)).find((each) => each.type === 'GPU').id;
  const armed = await arm(page);
  process.kill(gpu, 'SIGSTOP');
  let found;
  try { found = await capture(page, armed, 'induced: the GPU process is stopped', browser); } finally { process.kill(gpu, 'SIGCONT'); }
  expect(found.evaluate.answered, 'the main thread answers').toBe(true);
  expect(found.frames.answered, 'but no frame is produced').toBe(false);
  const stopped = found.otherProcesses.find((each) => each.pid === gpu);
  expect(stopped.threads.join(' '), 'the GPU process is stopped').toMatch(/ T /);
});

test('a service worker that never answers a fetch: its state is in the capture and the request, which reaches no network layer, in the browser trace', { tag: '@serial' }, async ({ page, browser }, testInfo) => {
  desktopOnly(testInfo);
  await recorderOn();
  test.setTimeout(testInfo.timeout + CAPTURE_MOST_MS);
  const server = createServer((request, response) => {
    if (request.url === '/sw.js') {
      response.writeHead(200, { 'content-type': 'text/javascript' });
      response.end("self.addEventListener('install', () => self.skipWaiting()); self.addEventListener('activate', (event) => event.waitUntil(self.clients.claim())); self.addEventListener('fetch', (event) => { if (event.request.url.endsWith('/hang')) { event.respondWith(new Promise(() => {})); event.waitUntil(self.clients.matchAll().then((all) => all.forEach((each) => each.postMessage('hang seen')))); } });");
    } else {
      response.writeHead(200, { 'content-type': 'text/html' });
      response.end('<!doctype html><title>sw</title><p>sw</p>');
    }
  });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  try {
    const base = `http://127.0.0.1:${server.address().port}`;
    await page.goto(`${base}/`);
    await page.evaluate(() => navigator.serviceWorker.register('/sw.js'));
    await page.evaluate(() => navigator.serviceWorker.ready);
    await page.reload();
    await expect.poll(() => page.evaluate(() => !!navigator.serviceWorker.controller), { timeout: 0 }).toBe(true);
    const armed = await arm(page);
    // the worker has the request (it says so) and does not answer it
    // clock: the page's own wait for its service worker's message (it says so when it has the request), ended by that event or by the test's budget; the step names it
    await test.step('the service worker has the request', () => page.evaluate(() => new Promise((seen) => {
      navigator.serviceWorker.addEventListener('message', () => seen(), { once: true });
      fetch('/hang').catch(() => {});
    })));
    const found = await capture(page, armed, 'induced: a fetch the service worker never answers', browser);
    expect(found.serviceWorker.controller.state).toBe('activated');
    expect(found.serviceWorker.registrations[0].active).toBe('activated');
    // the request reaches no network layer, so the page's request events do not show it: Chrome's trace does
    const kept = await keepBoth(browser, (name) => testInfo.outputPath(`sw-${name}`), process.env, true);
    expect(kept.browserTrace.file, JSON.stringify(kept.browserTrace)).toBeTruthy();
    expect(kept.browserTrace.pendingRequests.some((each) => each.url.endsWith('/hang') && each.ageMs >= 1000), JSON.stringify(kept.browserTrace.pendingRequests)).toBe(true);
    expect(kept.browserTrace.pendingRequests.some((each) => each.url.endsWith('/sw.js'))).toBe(false);
  } finally {
    server.closeAllConnections();
    server.close();
  }
});

test('a full disk and a disk that is slow: the free space is in the capture, and the ring holds the block requests', { tag: '@serial' }, async ({ page, browser }, testInfo) => {
  desktopOnly(testInfo);
  await recorderOn();
  // a 1 MiB tmpfs filled to its last block (mount needs root: the runners' sudo)
  const mountpoint = testInfo.outputPath('small-disk');
  mkdirSync(mountpoint, { recursive: true });
  const root = typeof process.getuid === 'function' && process.getuid() === 0;
  const mounted = await ended(testInfo, ...(root ? ['mount', ['-t', 'tmpfs', '-o', 'size=1m', 'tmpfs', mountpoint]] : ['sudo', ['-n', 'mount', '-t', 'tmpfs', '-o', 'size=1m', 'tmpfs', mountpoint]]));
  expect(mounted.status, `mount: ${mounted.stderr}`).toBe(0);
  const kept = process.env.QUIRE_EVIDENCE_PATHS;
  process.env.QUIRE_EVIDENCE_PATHS = mountpoint;
  try {
    await ended(testInfo, 'dd', ['if=/dev/zero', `of=${join(mountpoint, 'fill')}`, 'bs=64k']); // ends with "No space left on device"
    const full = diskEvidence().find((each) => each.path === mountpoint);
    expect(full.freeBytes, JSON.stringify(full)).toBeLessThan(65536);
    await page.setContent('<p>disk</p>');
    const found = await capture(page, await arm(page), 'induced: the disk is full', browser);
    expect(found.disk.find((each) => each.path === mountpoint).freeBytes).toBeLessThan(65536);
    // a slow disk is the gap between a block request and its completion: the requests are in the ring
    const written = join(testInfo.outputPath('direct-write'));
    const wrote = await ended(testInfo, 'dd', ['if=/dev/zero', `of=${written}`, 'bs=1M', 'count=8', 'oflag=direct']);
    expect(wrote.status, wrote.stderr).toBe(0);
    const kernel = await keepKernel(testInfo.outputPath('disk-ring.txt.gz'));
    expect(kernel.error, JSON.stringify(kernel)).toBeUndefined();
    expect((await ringHas(kernel.file, { block: /block_rq_issue/ })).block, 'the ring holds the block requests').not.toBeNull();
  } finally {
    if (kept === undefined) delete process.env.QUIRE_EVIDENCE_PATHS; else process.env.QUIRE_EVIDENCE_PATHS = kept;
    await ended(testInfo, ...(root ? ['umount', [mountpoint]] : ['sudo', ['-n', 'umount', mountpoint]]));
  }
});

test('a ring larger than a string can be (a whole run recorded, as the segments of several captures) is read a line at a time by every reader', async ({}, testInfo) => {
  // no page is used: 640 million characters are written and read once, not once for each project (quire#1445, the job's time)
  desktopOnly(testInfo);
  test.setTimeout(testInfo.timeout + 240000);
  const file = testInfo.outputPath('huge-ring.txt.gz');
  const line = `   Compositor-4242  [001] .... 1000.000001: sys_enter_futex: ${'x'.repeat(900)}\n`;
  // the file of a capture is the gzip members of the segments before it and then its own snapshot (flight-tracefs.js, ring snapshot): two members here.
  // 640 million characters in all: past the 0x1fffffe8 a string can hold, which the first CI run met with a ring of a whole run
  const segment = (events, extra) => Readable.from((function* () {
    yield `# entries-in-buffer/entries-written: ${events}/${events}   #P:4\n# the snapshot of the ring taken for this capture; clock: mono\n`;
    for (let i = 0; i < events; i += 1) yield line;
    yield extra;
  })());
  // the wait of the thread is in the earlier segment, the last event in the later one
  // clock: a ring fixture written from memory to a file: ends by itself, nothing outside this process is waited for
  await pipeline(segment(350000, '   Compositor-4242  [001] .... 999.5: sys_futex(uaddr: 0x7ffe33dd6610, op: 0x189, val: 0x0, utime: 0x0, uaddr2: 0x0, val3: 0x0)\n'), createGzip({ level: 1 }), createWriteStream(file));
  // clock: a ring fixture written from memory to a file: ends by itself, nothing outside this process is waited for
  await pipeline(segment(350000, '   Chrome_ChildIOT-4243  [002] .... 1000.5: sched_process_exit: comm=last pid=4243 prio=120\n'), createGzip({ level: 1 }), createWriteStream(file, { flags: 'a' }));
  expect(() => gunzipSync(readFileSync(file)).toString(), 'the failure of the first run, reproduced: one string of the whole ring').toThrow(/string longer than|Invalid string length|Cannot create a string/);
  const seen = await ringSeen(file, { header: /entries-in-buffer/, last: /sched_process_exit: comm=last/ });
  expect(seen.header).not.toBeNull();
  expect(seen.last, 'the last line of a ring larger than a string, in its last member').not.toBeNull();
  expect((await ringContent(file)).ok).toBe(true);
  const analysed = await futexAnalysis(file, { address: '7ffe33dd6610', tid: 4242 });
  expect(analysed && analysed.error, JSON.stringify(analysed).slice(0, 300)).toBeUndefined();
  expect(analysed.waiter.lastWait && analysed.waiter.lastWait.untimed, 'the wait of the earlier member is read').toBe(true);
  expect(analysed.ringEnd, 'and the reading goes on to the last member').toBe(1000.5);
});

test('the ring is read in both forms the kernel prints a futex call in (6.18 with 0x, 7.0 on the runners without)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const { gzipSync } = await import('node:zlib');
  for (const [name, call, wake] of [
    ['with 0x', 'sys_futex(uaddr: 0x7ffe33dd6610, op: 0x189, val: 0, utime: 0, uaddr2: 0, val3: 0xffffffff)', 'sys_futex(uaddr: 0x7ffe33dd6610, op: 0x81, val: 1, utime: 0, uaddr2: 0, val3: 0)'],
    ['without', 'sys_futex(uaddr: 7ffe33dd6610, op: 189, val: 0, utime: 0, uaddr2: 0, val3: ffffffff)', 'sys_futex(uaddr: 7ffe33dd6610, op: 81, val: 1, utime: 0, uaddr2: 0, val3: 0)'],
  ]) {
    const file = testInfo.outputPath(`ring-${name.replace(' ', '-')}.txt.gz`);
    writeFileSync(file, gzipSync([
      '# entries-in-buffer/entries-written: 4/4   #P:4',
      `  chrome-headless-3289    [003] .....   239.953428: ${call}`,
      `  Chrome_ChildIOT-3293    [001] .....   241.000000: ${wake}`,
      '  Chrome_ChildIOT-3293    [001] d....   241.000100: sched_wakeup: comm=chrome-headless pid=3289 prio=120 target_cpu=003',
      '  chrome-headless-3289    [003] d....   250.000000: sched_switch: prev_comm=chrome-headless prev_pid=3289 prev_prio=120 prev_state=S ==> next_comm=swapper/3 next_pid=0 next_prio=120',
    ].join('\n')));
    const { futexAnalysis } = await import('./flight-recorder.js');
    const found = await futexAnalysis(file, { address: '7ffe33dd6610', tid: 3289 });
    expect(found.waiter.lastWait, name).toMatchObject({ untimed: true, kind: 'wait' });
    expect(found.onAddress.wakers.map((each) => each.task), name).toEqual(['Chrome_ChildIOT']);
    expect(found.waiter.wokenLast.by, name).toBe('Chrome_ChildIOT-3293');
    expect(found.waiter.sleepingMs, name).toBe(0);
  }
});

test('a ring file that is not valid gzip is a rejection of its reader, and the process that read it goes on (#1387, CI run 48404368280)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  // the file of CI's watchdog: a member, zeros where another capture's write left a hole, then bytes that begin no member, in the next 64 KiB the file stream reads.
  // The Gunzip ends what it gives at the zeros, readline closes, and the error of the next bytes came with no listener: the process ended. And bytes that are no gzip at all.
  const member = gzipSync('# entries-in-buffer/entries-written: 1/1   #P:4\n  chrome-headless-3289    [003] .....   239.953428: sched_switch: prev_comm=x prev_pid=3289 prev_prio=120 prev_state=S ==> next_comm=y\n');
  const files = { hole: Buffer.concat([member, Buffer.alloc(65536 - member.length), Buffer.alloc(65536, 'two captures written into one file\n')]), 'no gzip': Buffer.from('not a gzip member\n') };
  // each reader runs in a process of its own, as the watchdog's does: an error with no listener ends that process, not the test's
  const script = `import(${JSON.stringify(pathToFileURL(join(import.meta.dirname, 'flight-recorder.js')).href)}).then(async (recorder) => {
    const file = process.argv[1];
    const futex = await recorder.futexAnalysis(file, { address: '7ffe33dd6610', tid: 3289 }).catch((error) => ({ error: String(error && error.message || error) }));
    const seen = await recorder.ringSeen(file, { never: /no line has this/ }).catch((error) => ({ error: String(error && error.message || error) }));
    process.stdout.write(JSON.stringify({ futex, seen }) + '\\n');
  });`;
  for (const [name, bytes] of Object.entries(files)) {
    const file = testInfo.outputPath(`ring-${name.replace(' ', '-')}.txt.gz`);
    writeFileSync(file, bytes);
    const ran = await test.step(`the reader of ${name} runs to its end`, () => ended(testInfo, process.execPath, ['-e', script, file]));
    expect(ran.status, `${name}: the reading process goes on to its end: ${ran.stderr.slice(0, 400)}`).toBe(0);
    const answer = JSON.parse(ran.stdout.trim().split('\n').pop());
    expect(answer.futex, `${name}: futexAnalysis rejects with zlib's error, which the watchdog's catch keeps in its report`).toEqual({ error: 'incorrect header check' });
    expect(answer.seen, `${name}: and ringSeen`).toEqual({ error: 'incorrect header check' });
  }
});

test('a missing symbol file: the frames stay unnamed, and the capture says why and keeps what resolves them later', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const id = 'c97a9c1daed9622d2d0f626ce0e85170e6e105f2';
  const renderer = { pid: 1, buildId: id, binary: { hasSymtab: false, hasDebugLink: true }, gdbStacks: { mainThread: { frames: [{ text: '#0  0x00007f01 in __GI___futex_abstimed_wait_cancelable64 () from /lib/libc.so.6', pc: '0x00007f01' }, { text: '#1  0x00005601 in ?? ()', pc: '0x00005601', module: '/chrome/headless', offset: '0x1a5d073' }] } } };
  const lacking = symbolEvidence({ renderers: [renderer] }, { QUIRE_SYMBOLS_DIR: testInfo.outputPath('empty') })[0];
  expect(lacking.state).toMatch(/^unavailable: .*build id c97a9c1d/);
  expect(lacking.named).toBe(1);
  expect(lacking.unnamed).toEqual([{ pc: '0x00005601', module: '/chrome/headless', offset: '0x1a5d073' }]);
  // and when the debug file for the build id is there, the state says so
  const directory = testInfo.outputPath('symbols', '.build-id', id.slice(0, 2));
  mkdirSync(directory, { recursive: true });
  writeFileSync(join(directory, `${id.slice(2)}.debug`), 'x');
  expect(symbolEvidence({ renderers: [renderer] }, { QUIRE_SYMBOLS_DIR: testInfo.outputPath('symbols') })[0].state).toMatch(/^debug file found: /);
});

test('a red test prints, in the job log, the assertion that failed, where, and the machine\'s load and pressure (quire#1445)', async ({}, testInfo) => {
  const files = { '/proc/loadavg': '14.28 6.69 2.64 9/700 123\n', '/proc/pressure/cpu': 'some avg10=87.31 avg60=40.00 avg300=10.00 total=5\n', '/proc/pressure/io': 'some avg10=1.50 avg60=0.10 avg300=0.00 total=5\nfull avg10=0.00 avg60=0.00 avg300=0.00 total=0\n' };
  const machine = machineNow((file) => { if (file in files) return files[file]; return ''; });
  expect(machine).toBe('load 14.28 6.69 2.64, pressure cpu some avg10=87.31 avg60=40.00, io some avg10=1.50 avg60=0.10, memory none');
  const error = { message: '\u001b[2mexpect(\u001b[22mreceived\u001b[2m).\u001b[22mtoBe\u001b[2m(\u001b[22mexpected\u001b[2m)\u001b[22m\n\nExpected: true\nReceived: false', location: { file: '/work/quire/e2e/evidence.spec.js', line: 108 } };
  const line = redLine('evidence > a futex', 'failed', error, machine);
  expect(line).toBe('[red] failed: evidence > a futex at e2e/evidence.spec.js:108: expect(received).toBe(expected) | Expected: true | Received: false; machine: ' + machine);
  expect(redLine('t', 'timedOut', undefined, machine)).toContain('no error was reported');
  expect(redLine('t', 'timedOut', { message: 'Test timeout of 90000ms exceeded.' }, machine, 'expect.poll: the capture took its snapshot')).toContain('(in the step: expect.poll: the capture took its snapshot)');
  // the reporter, as Playwright calls it: the step that ended in an error is named, and the line goes to the job log (console.error, which the runner's log has)
  const said = [];
  const real = console.error;
  const recorder = process.env.QUIRE_NO_RECORDER;
  process.env.QUIRE_NO_RECORDER = '1'; // the reporter writes the ring only when the recorder is wanted: not here
  console.error = (line) => { said.push(String(line)); };
  try {
    const reporter = new EvidenceReporter();
    const result = { status: 'timedOut', attachments: [], error: { message: 'Test timeout of 90000ms exceeded.' } };
    reporter.onStepEnd({}, result, { title: 'expect.poll: a renderer is in an untimed futex wait', error: { message: 'x' } });
    reporter.onStepEnd({}, result, { title: 'outer step', error: { message: 'x' } });
    reporter.onTestEnd({ expectedStatus: 'passed', titlePath: () => ['', 'desktop', 'evidence.spec.js', 'a test'] }, result);
  } finally { console.error = real; if (recorder === undefined) delete process.env.QUIRE_NO_RECORDER; else process.env.QUIRE_NO_RECORDER = recorder; }
  expect(said.filter((line) => line.startsWith('[red] timedOut: evidence.spec.js > a test')).join('\n')).toContain('(in the step: expect.poll: a renderer is in an untimed futex wait)');
  expect(redLine('t', 'failed', { message: 'x'.repeat(5000) }, machine).length).toBeLessThan(1000);
});

test('a step that ends while what it must not wait for is held passes (quire#1494)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const hold = held();
  let letGo = false;
  hold.promise.then(() => { letGo = true; });
  expect(await whileHeld('the step ended while held', async () => { await Promise.resolve(); return letGo ? 'after' : 'ended'; }, hold)).toBe('ended');
  await hold.promise;
  expect(letGo, 'the hold is let go after the step').toBe(true);
});

test('a step that ends only after what it must not wait for was let go fails, however soon (quire#1494)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const hold = held();
  hold.release();
  await hold.promise;
  await expect(whileHeld('the step ended while held', async () => 'ended', hold)).rejects.toThrow('the step ended while held: it ended only once what it must not wait for was let go');
});

test('an opening that counted the chapter once, after its first page, however long a loaded runner held it, is within its work (quire#1494)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  expect(countedBeforeFirstPage([['opening', { before: 0, atFirstPage: 0, now: 1 }]])).toEqual([]);
});

test('an opening that counted the chapter before its first page, or twice, is over its work (quire#1494)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  expect(countedBeforeFirstPage([['opening', { before: 0, atFirstPage: 1, now: 1 }]]).length, 'counted before its first page').toBe(1);
  expect(countedBeforeFirstPage([['opening', { before: 0, atFirstPage: 0, now: 2 }]]).length, 'counted twice').toBe(1);
});

test('a root step ends with its process, but a read of a frozen renderer keeps its limit (quire#1445)', async ({}, testInfo) => {
  for (const op of ['snapshot', 'start', 'stop', 'stats', 'state', 'pause', 'resume', 'silence']) {
    expect(rootLimit(op), `${op} ends when its process ends`).toBeNull();
    expect(rootOptions(op), op).not.toHaveProperty('timeout');
    expect(rootOptions(op), op).not.toHaveProperty('killSignal');
  }
  for (const op of ['readmem', 'readsyscall', 'readblock']) expect(rootOptions(op), op).toMatchObject({ timeout: 60000, killSignal: 'SIGKILL' }); // clock: the read of a renderer that is frozen may never return
});

test('a ring snapshot held by another capture waits for it, and answers what its own swap said (quire#1445)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  // a ring of its own (a directory and an instance that is not there): the capture takes the ring lock, which this test holds until the snapshot's process is
  // there and waiting (an event: its command line names the directory), then gives it back; the snapshot's swap then fails for want of an instance. The root call
  // of a snapshot has no limit (rootLimit, in the test above), so what the hold lasts is nothing it answers to: on main its sudo call was killed at the limit
  // ("sudo node snapshot gave no answer (exit null, killed after its limit)") whenever a holder kept the lock past it.
  const dir = testInfo.outputPath('ring');
  mkdirSync(dir, { recursive: true });
  const script = `import(${JSON.stringify(pathToFileURL(join(import.meta.dirname, 'flight-recorder.js')).href)}).then(async (recorder) => { const kept = await recorder.keepKernel(process.argv[1], { QUIRE_FLIGHT_INSTANCE: process.argv[2], QUIRE_FLIGHT_OUT: process.argv[3] }); process.stdout.write(JSON.stringify(kept) + '\\n'); });`;
  // QUIRE_FLIGHT_VIA_SUDO=1: the runner's path, every root step through sudo, as on CI's non-root user
  const child = spawn(process.execPath, ['-e', script, join(dir, 'out.txt.gz'), join(dir, 'no-instance'), dir], { env: { ...process.env, QUIRE_FLIGHT_VIA_SUDO: '1' }, stdio: ['ignore', 'pipe', 'inherit'] });
  let said = '';
  child.stdout.on('data', (piece) => { said += piece; });
  const closed = gate(testInfo, 'the snapshot child closed');
  whenEnded(child, () => closed.open());
  // the snapshot's process, which is in the lock's wait while this test holds it: its arguments are the snapshot's JSON, which names the directory
  const snapshotWaiting = () => readdirSync('/proc').some((entry) => {
    if (!/^\d+$/.test(entry) || Number(entry) === process.pid || Number(entry) === child.pid) return false;
    try { const line = readFileSync(`/proc/${entry}/cmdline`, 'utf8'); return line.includes('snapshot') && line.includes(dir); } catch (gone) { return false; }
  });
  const held = withRingLockAsync(dir, () => expect.poll(snapshotWaiting, { timeout: 0, message: 'the snapshot of the capture was never seen waiting for the ring lock' }).toBe(true));
  await Promise.all([held, closed.wait()]);
  const kept = JSON.parse(said.trim().split('\n').pop());
  expect(kept.error, JSON.stringify(kept)).toBeTruthy();
  expect(kept.error, 'the snapshot was waited for, not killed at a limit of the root call').not.toMatch(/no answer|killed after its limit/);
});

test('a recorder that does not start is said, and the rule that names what a red is missing', { tag: '@serial' }, async ({}, testInfo) => {
  desktopOnly(testInfo);
  await recorderOn();
  // the ring cannot start where there is no tracefs
  const nowhere = await startKernel({ CI: 'true', QUIRE_FLIGHT_TRACEFS: testInfo.outputPath('no-tracefs') });
  expect(nowhere.error).toMatch(/no tracefs/);
  // the pure rule: the fields, named, for each way a record can be incomplete
  const failing = { status: 'timedOut', frozen: false, captureFile: null, browserGone: false };
  expect(await missingEvidence({ ...failing, flight: null }, { CI: 'true' })).toEqual([expect.stringMatching(/^flight recorder/)]);
  expect(await missingEvidence({ ...failing, flight: { kernel: { unavailable: 'ring off' }, browserTrace: { file: 'x' } } }, { CI: 'true' })).toEqual([expect.stringMatching(/^kernel ring \(ring off\)/)]);
  expect(await missingEvidence({ ...failing, flight: { kernel: { file: testInfo.outputPath('missing.gz') }, browserTrace: {} } }, { CI: 'true' })).toEqual([expect.stringMatching(/^kernel ring \(unreadable/), expect.stringMatching(/^browser trace/)]);
  expect(await missingEvidence({ ...failing, status: 'passed' }, { CI: 'true' }), 'a test that passed owes nothing').toEqual([]);
  expect(await missingEvidence({ ...failing, flight: null }, {}), 'a machine that does not record owes nothing').toEqual([]);
  // a test that cuts the native step of the capture on purpose ('native step') does not owe that step's fields, and owes both rings as any red does;
  // one that cuts the whole capture ('whole capture') owes nothing of it
  const ring = testInfo.outputPath('ring.txt.gz');
  writeFileSync(ring, (await import('node:zlib')).gzipSync('# tracer: nop\n# entries-in-buffer/entries-written: 1/1   #P:4\n  task-1 [000] d.... 1.000000: sched_switch: x\n'));
  const cut = { status: 'passed', expectedStatus: 'passed', frozen: true, captureFile: null, browserGone: false, captureResult: { futex: [{ pid: 7, notInFutex: 'no kernel view of the main thread' }] } };
  const rings = { kernel: { file: ring }, browserTrace: { file: 'x' } };
  expect(await missingEvidence({ ...cut, flight: rings }, { CI: 'true' }), 'without the exemption the native step\'s fields are owed').toEqual(['kernel view of renderer 7', 'stall capture']);
  expect(await missingEvidence({ ...cut, cutOnPurpose: true, flight: rings }, { CI: 'true' }), 'a value that is neither kind of cut is no exemption').toEqual(['kernel view of renderer 7', 'stall capture']);
  expect(await missingEvidence({ ...cut, cutOnPurpose: 'whole capture', flight: null }, { CI: 'true' }), 'a capture cut whole owes nothing').toEqual([]);
  expect(await missingEvidence({ ...cut, cutOnPurpose: 'native step', flight: rings }, { CI: 'true' }), 'the native step\'s fields are not owed').toEqual([]);
  expect(await missingEvidence({ ...cut, cutOnPurpose: 'native step', flight: { kernel: { unavailable: 'ring off' }, browserTrace: { file: 'x' } } }, { CI: 'true' }), 'the kernel ring is owed').toEqual([expect.stringMatching(/^kernel ring \(ring off\)/)]);
  expect(await missingEvidence({ ...cut, cutOnPurpose: 'native step', flight: { kernel: { file: ring }, browserTrace: {} } }, { CI: 'true' }), 'the browser trace is owed').toEqual([expect.stringMatching(/^browser trace/)]);
  expect(await missingEvidence({ ...cut, cutOnPurpose: 'native step', flight: null }, { CI: 'true' }), 'a record at all is owed').toEqual([expect.stringMatching(/^flight recorder/)]);
});
test('the watchdog, outside every worker and browser, sees a renderer frozen in an untimed futex wait and writes it out', { tag: '@serial' }, async ({ page, stallWatch }, testInfo) => {
  desktopOnly(testInfo);
  await recorderOn();
  test.setTimeout(testInfo.timeout + NATIVE_MOST_MS + 120000);
  const out = testInfo.outputPath('watchdog');
  const watchdog = startWatchdog(process.env[INSTANCE_VARIABLE], process.env, out, 4000);
  // the watchdog has looked at the tree once before the renderer freezes, so the wait's entry has a scan before it (ring reach)
  await expect.poll(() => existsSync(out) && readdirSync(out).some((name) => /^heartbeat-/.test(name)), { timeout: 0 }).toBe(true);
  const hang = await hangPage(page, stallWatch, testInfo);
  try {
    // a report is whole when it parses (the file is written again once the stacks are in)
    const reports = () => (existsSync(out) ? readdirSync(out).filter((name) => /^watchdog-\d+-\d+-\d+\.json$/.test(name)).flatMap((name) => { try { return [JSON.parse(readFileSync(join(out, name), 'utf8'))]; } catch (partial) { return []; } }) : []);
    await expect.poll(() => reports().length, { timeout: 0 }).toBeGreaterThan(0);
    const report = reports()[0];
    expect(report.reason).toMatch(/untimed wait \(futex\)/);
    expect(report.futex.untimed).toBe(true);
    expect(report.futex.memory.bytes, JSON.stringify(report.futex.memory)).toMatch(/^[0-9a-f]{128}$/);
    expect(report.threads.length).toBeGreaterThan(1);
    expect(report.threads.some((thread) => /\b202 0x[0-9a-f]+ 0x189\b/.test(thread.syscall))).toBe(true);
    expect(report.kernelRing.file, JSON.stringify(report.kernelRing)).toBeTruthy();
    // what the ring file proves of the wait decides what is asserted of it (quire#993, ring reach): found when the file holds every CPU's buffer from before the wait, absent when
    // even its oldest event is later than the wait, and nothing between, where the file proves neither
    const ring = report.futex.ring;
    expect(ring.error, JSON.stringify(ring)).toBeUndefined();
    const reach = ringReach({ ringStart: ring.ringStart, ringCompleteFrom: ring.ringCompleteFrom, waitBegan: report.waitBegan });
    testInfo.annotations.push({ type: 'ring reach', description: `${reach}; ring ${ring.ringStart}..${ring.ringEnd} (every CPU from ${ring.ringCompleteFrom}); wait entered ${JSON.stringify(report.waitBegan)}; held ${report.heldMs} ms; ${JSON.stringify(report.timings)}` });
    if (reach === 'reaches') expect(ring.waiter.lastWait.untimed, JSON.stringify(ring)).toBe(true);
    else if (reach === 'misses') expect(ring.waiter.lastWait, JSON.stringify(ring)).toBeNull();
    expect(report.processes.some((each) => /--type=renderer/.test(each.cmdline))).toBe(true);
    // the stall watch sees the same freeze (its capture begins about 5 s into the hang, in the Playwright worker) and is not cut short by this
    // test ending: the hang is held until that capture has read the renderer, as the test above does (a loaded run ended the test under it, quire#575)
    await stallWatch.next(page);
  } finally {
    hang.release();
    stopWatchdog(watchdog);
  }
});

test('a page closed while the stall watch is still capturing its frozen renderer: the capture reads the renderer before it goes (quire#575)', { tag: '@serial' }, async ({ page, stallWatch }, testInfo) => {
  desktopOnly(testInfo);
  await recorderOn();
  test.setTimeout(testInfo.timeout + NATIVE_MOST_MS);
  const hang = await hangPage(page, stallWatch, testInfo);
  try {
    await stallWatch.started(page);
    // past the capture's questions to the page: it is in the rings now, and the test ends under it
    await stallWatch.ringing(page);
  } finally { hang.release(); }
});

test('a renderer gone when the capture has finished its rings: what /proc held of it was read before them (quire#575, capture before close)', { tag: '@serial' }, async ({ playwright, launchOptions }, testInfo) => {
  desktopOnly(testInfo);
  await recorderOn();
  test.setTimeout(testInfo.timeout + CAPTURE_MOST_MS + NATIVE_MOST_MS);
  const own = await playwright.chromium.launch(launchOptions);
  try {
    const page = await (await own.newContext()).newPage();
    const armed = await arm(page);
    const hangSession = await page.context().newCDPSession(page); // the watch makes none (pwa#289)
    const hang = await hangPage(page, { session: async () => hangSession }, testInfo);
    try {
      // the rings are the step after which a context that closes under the capture has taken the renderers (on a runner they take longer than the
      // test): here the step kills every renderer and returns when /proc has lost them, so the capture reads what is left after the rings, every run
      const rings = async () => {
        for (const each of (await processes(own)).filter((process) => process.type === 'renderer')) process.kill(each.id, 'SIGKILL');
        await expect.poll(() => (processes(own).then((list) => list.filter((process) => process.type === 'renderer' && existsSync(`/proc/${process.id}`)).length)), { timeout: 0 }).toBe(0);
        return { rings: 'killed' };
      };
      await hang.reached();
      const found = await capture(page, armed, 'induced: a renderer gone after the rings', own, () => {}, undefined, null, rings);
      const word = (found.futex || []).find((each) => each.untimed);
      expect(word, `a renderer waited in an untimed futex: ${JSON.stringify(found.futex)}`).toBeTruthy();
      expect(word.memory.bytes, JSON.stringify(word.memory)).toMatch(/^[0-9a-f]{128}$/);
      const waiting = found.rendererCpu.find((each) => each.pid === word.pid);
      expect(waiting.threads.join(' '), 'the threads were read').not.toMatch(/ENOENT/);
      expect(waiting.mainThread.syscall, 'the main thread was read').toMatch(/^202 /);
      expect(waiting.channels.join(' '), 'the open files were read').not.toMatch(/ENOENT/);
      expect(found.native.renderers.find((each) => each.pid === word.pid).kernel.tasks.length, 'the kernel view was read').toBeGreaterThan(1);
    } finally { hang.release(); }
  } finally { await own.close().catch(() => {}); }
});

test('a stall of the machine, seen from inside: a tick that comes late is kept with the steal time that passed', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const out = testInfo.outputPath('host-stalls');
  const dog = new Watchdog({ root: process.pid, out, gapMs: 300 });
  let now = 1000;
  dog.tick(now);
  now += 100; dog.tick(now);
  now += 100 + 1800; dog.tick(now);   // nothing ran for 1.8 s: every task of the machine stood still
  expect(dog.stalls.length).toBe(1);
  expect(dog.stalls[0].gapMs).toBe(1800);
  expect(dog.stalls[0].stealMsDuring).toBeGreaterThanOrEqual(0);
  const file = JSON.parse(readFileSync(join(out, `host-stalls-${process.pid}-${process.pid}.json`), 'utf8'));
  expect(file[0].gapMs).toBe(1800);
  // and a real one: a loop that keeps this process from its timers for 1.2 s is seen by a timer of the same process
  const real = new Watchdog({ root: process.pid, out: testInfo.outputPath('real'), gapMs: 300 });
  let ticks = 0;
  // clock: the test's own source of ticks for the watchdog under test, a period and not a limit: the poll below waits for the ticks it makes
  const timer = setInterval(() => { ticks += 1; real.tick(Date.now()); }, 100);
  // the ticks are coming in time, then the loop keeps this process from its timer, then the late tick is kept
  await expect.poll(() => ticks, { timeout: 0 }).toBeGreaterThanOrEqual(3);
  // clock: the test's own stall: this thread is held 1.2 s on purpose, so the watchdog of this process has a late tick to keep
  Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 1200);
  await expect.poll(() => real.stalls.length, { timeout: 0 }).toBeGreaterThan(0);
  clearInterval(timer);
  expect(real.stalls.some((each) => each.gapMs >= 900)).toBe(true);
});

// quire#909: a stall of the machine names what the machine was doing (run 40232296271: 7965 ms, steal 0, nothing said why)
function lay909(proc, { memory, io = 0, cpu = 0, swapin = 0, swapout = 0, major = 0, reclaim = 0, steal = 0 }) {
  mkdirSync(join(proc, 'pressure'), { recursive: true });
  const psi = (some, full) => `some avg10=0.00 avg60=0.00 avg300=0.00 total=${some}\nfull avg10=0.00 avg60=0.00 avg300=0.00 total=${full}\n`;
  writeFileSync(join(proc, 'pressure', 'memory'), psi(memory, Math.floor(memory / 2)));
  writeFileSync(join(proc, 'pressure', 'io'), psi(io, io));
  writeFileSync(join(proc, 'pressure', 'cpu'), `some avg10=0.00 avg60=0.00 avg300=0.00 total=${cpu}\n`);
  writeFileSync(join(proc, 'vmstat'), `nr_free_pages 100\npswpin ${swapin}\npswpout ${swapout}\nallocstall_normal ${reclaim}\nallocstall_movable 0\npgmajfault ${major}\npgfault 99999\n`);
  writeFileSync(join(proc, 'stat'), `cpu  1 2 3 4 5 6 7 ${steal / 10} 0 0\n`);
}

test('a stall of the machine names the memory, io and cpu pressure and the swap, faults and reclaim that passed over it (quire#909)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const proc = testInfo.outputPath('proc909');
  const out = testInfo.outputPath('stalls909');
  lay909(proc, { memory: 1000000, io: 50000, cpu: 20000, swapin: 10, swapout: 20, major: 30, reclaim: 5, steal: 100 });
  const dog = new Watchdog({ root: process.pid, out, gapMs: 300, proc });
  dog.tick(1000);
  dog.tick(1100);
  // the machine stood still for 7.9 s while memory was reclaimed: 7.5 s of stalled tasks, 40 swap-outs, 8 direct reclaims
  lay909(proc, { memory: 8500000, io: 150000, cpu: 21000, swapin: 12, swapout: 60, major: 130, reclaim: 13, steal: 100 });
  dog.tick(1100 + 100 + 7900);
  expect(dog.stalls.length).toBe(1);
  const [stall] = dog.stalls;
  expect(stall.gapMs).toBe(7900);
  expect(stall.pressureDuringUs.memory, 'microseconds of memory pressure over the stall').toEqual({ some: 7500000, full: 3750000 });
  expect(stall.pressureDuringUs.io).toEqual({ some: 100000, full: 100000 });
  expect(stall.pressureDuringUs.cpu, 'cpu has no full line on this kernel').toEqual({ some: 1000, full: null });
  expect(stall.vmstatDuring).toEqual({ pswpin: 2, pswpout: 40, pgmajfault: 100, allocstall_normal: 8, allocstall_movable: 0 });
  expect(stall.stealMsDuring).toBe(0);
  expect(stall.reading).toMatch(/^memory reclaim: /);
  expect(JSON.parse(readFileSync(join(out, `host-stalls-${process.pid}-${process.pid}.json`), 'utf8'))[0].pressureDuringUs.memory.some).toBe(7500000);
  // a stall with no memory pressure names zero, and is not memory reclaim
  dog.tick(9100 + 100 + 2000);
  expect(dog.stalls.length).toBe(2);
  expect(dog.stalls[1].pressureDuringUs.memory, 'the counters did not move over this stall').toEqual({ some: 0, full: 0 });
  expect(dog.stalls[1].vmstatDuring.pswpout).toBe(0);
  expect(dog.stalls[1].reading).not.toMatch(/^memory reclaim/);
  // the counters are compared with the tick before the stall, not with the start of the run: the 7.5 s of the first stall are not in the second
  // and a kernel without pressure files says so, with the stall kept
  rmSync(join(proc, 'pressure'), { recursive: true });
  rmSync(join(proc, 'vmstat'));
  dog.tick(11200 + 100 + 2000);
  expect(dog.stalls.length).toBe(3);
  expect(dog.stalls[2].pressureDuringUs.memory).toMatch(/^not available: ENOENT/);
  expect(dog.stalls[2].vmstatDuring).toMatch(/^not available: ENOENT/);
});

test('a stall names the step of the watchdog that held it and for how long, and only the steps since the tick before (quire#1585)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const proc = testInfo.outputPath('proc1585');
  lay909(proc, { memory: 0 });
  const stat = '100 (chrome) S 1 0 0 0 0 0 0 0 0 0 5 5 0 0 20 0 1 0 0\n';
  mkdirSync(join(proc, '100', 'task', '100'), { recursive: true });
  for (const file of ['stat', 'task/100/stat']) writeFileSync(join(proc, '100', file), stat);
  writeFileSync(join(proc, '100', 'cmdline'), 'chrome\0--type=renderer');
  // the time passes only where the test holds a step: in the scan's read of the renderer, and in the heartbeat's chown
  let now = 0;
  let scanHeld = 17000;
  let chownHeld = 0;
  const dog = new Watchdog({
    root: 100, out: testInfo.outputPath('steps1585'), proc, env: { SUDO_UID: '65533', SUDO_GID: '65533' }, clock: () => now,
    read: () => { now += scanHeld; return 'running\n'; }, chown: (path) => { if (path.endsWith('.part')) now += chownHeld; },
  });
  dog.tick(now);
  await dog.scan(now);
  dog.heartbeat();
  dog.tick(now, now);
  expect(dog.stalls).toHaveLength(1);
  expect(dog.stalls[0].gapMs).toBe(16900);
  expect(dog.stalls[0].steps[0], 'the longest first').toEqual({ step: 'scan', ms: 17000 });
  expect(dog.stalls[0].steps.map((each) => each.step), 'and what else ran').toEqual(expect.arrayContaining(['heartbeat write', 'heartbeat owner', 'heartbeat rename']));
  scanHeld = 0;
  chownHeld = 4000;
  await dog.scan(now);
  dog.heartbeat();
  dog.tick(now, now);
  expect(dog.stalls).toHaveLength(2);
  expect(dog.stalls[1].steps[0]).toEqual({ step: 'heartbeat owner', ms: 4000 });
  expect(dog.stalls[1].steps.filter((each) => each.ms > 0), 'the scan of the first stall is not in the second').toHaveLength(1);
  // the ring's reading is a step too, where there is a ring
  const ringed = new Watchdog({ root: 100, out: testInfo.outputPath('ringed1585'), proc, instance: testInfo.outputPath('no-ring') });
  ringed.heartbeat();
  expect(ringed.steps.map((each) => each.step)).toContain('ring stats');
  expect(JSON.parse(readFileSync(join(dog.out, `host-stalls-100-${process.pid}.json`), 'utf8'))[0].steps[0].step).toBe('scan');
});

test('a stall holds the disk over it: what waited to be written before and after, and what each device did (quire#1585)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const proc = testInfo.outputPath('disk1585');
  const lay = (dirty, writeback, sda) => {
    lay909(proc, { memory: 0 });
    writeFileSync(join(proc, 'meminfo'), `MemTotal:       16000000 kB\nDirty:            ${dirty} kB\nWriteback:        ${writeback} kB\nWritebackTmp:          7 kB\n`);
    writeFileSync(join(proc, 'diskstats'), `   7       0 loop0 3 0 4 1 0 0 0 0 0 1 1 0 0 0 0 0 0\n   8       0 sda ${sda} 0 0 0 0 5 6\n`);
  };
  lay(900000, 0, '10 1 80 5 20 2 160 50 0 40 55');
  const dog = new Watchdog({ root: process.pid, out: testInfo.outputPath('stalls1585'), proc });
  dog.tick(1000);
  lay(200000, 51200, '11 1 88 9 120 7 90160 15050 31 16040 15059');
  dog.tick(1100 + 16000);
  expect(dog.stalls).toHaveLength(1);
  expect(dog.stalls[0].diskDuring).toEqual({
    memory: { before: { dirtyKb: 900000, writebackKb: 0 }, after: { dirtyKb: 200000, writebackKb: 51200 } },
    devices: { sda: { reads: 1, readsMerged: 0, sectorsRead: 8, readMs: 4, writes: 100, writesMerged: 5, sectorsWritten: 90000, writeMs: 15000, inFlight: 31, ioMs: 16000, weightedIoMs: 15004 } },
  });
  // a machine without these files says so, with the stall kept
  for (const file of ['meminfo', 'diskstats']) rmSync(join(proc, file));
  dog.tick(17100 + 100 + 2000);
  expect(dog.stalls).toHaveLength(2);
  expect(dog.stalls[1].diskDuring.memory.after).toBe('not available: ENOENT');
  expect(dog.stalls[1].diskDuring.devices).toBe('not available: ENOENT');
  // and the real files of this machine are read
  const real = watchdogModule.diskOf();
  expect(real.memory).toEqual({ dirtyKb: expect.any(Number), writebackKb: expect.any(Number) });
  expect(Object.values(real.devices).every((device) => Object.values(device).every(Number.isFinite)), JSON.stringify(real.devices)).toBe(true);
});

test('the reading of the runner load says memory reclaim when the memory pressure covers most of a stall (quire#909)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  expect(memoryReclaim(7965, 7500000), 'most of the gap').toBe(true);
  expect(memoryReclaim(7965, 3000000), 'less than half of the gap').toBe(false);
  expect(memoryReclaim(7965, 0), 'none').toBe(false);
  expect(memoryReclaim(7965, null), 'unreadable').toBe(false);
  const sample = (lateMs, stalledMs) => ({ at: new Date().toISOString(), lateMs, pressure: { memory: { some: { stalledMs } } } });
  const reclaim = runnerLoad(60000, [sample(0, 10), sample(7965, 7500)]);
  expect(reclaim.summary.reading).toMatch(/memory reclaim: memory pressure stalled tasks for 7500 ms of the sample .* 7965 ms late/);
  expect(reclaim.summary.stalls).toHaveLength(1);
  const none = runnerLoad(60000, [sample(0, 10), sample(7965, 100)]);
  expect(none.summary.reading, 'a stall with no memory pressure').not.toMatch(/memory reclaim/);
  expect(runnerLoad(60000, [sample(0, 1900)]).summary.reading, 'pressure with no stall').not.toMatch(/memory reclaim/);
});

test('the watchdog counts the CPU of the main thread, not of the process: a frozen renderer whose other threads tick now and then is still reported', async ({}, testInfo) => {
  desktopOnly(testInfo);
  // a /proc of its own: the runner (100) and its renderer (200), the main thread waiting in an untimed futex
  const proc = testInfo.outputPath('proc');
  const stat = (pid, parent, comm, user, system) => `${pid} (${comm}) S ${parent} 0 0 0 0 0 0 0 0 0 ${user} ${system} 0 0 20 0 1 0 0\n`;
  const lay = (pid, parent, comm, cmdline, processTicks, mainTicks, syscall) => {
    mkdirSync(join(proc, String(pid), 'task', String(pid)), { recursive: true });
    writeFileSync(join(proc, String(pid), 'stat'), stat(pid, parent, comm, processTicks, 0));
    writeFileSync(join(proc, String(pid), 'cmdline'), cmdline.replace(/ /g, '\0'));
    writeFileSync(join(proc, String(pid), 'task', String(pid), 'stat'), stat(pid, parent, comm, mainTicks, 0));
    writeFileSync(join(proc, String(pid), 'task', String(pid), 'syscall'), syscall);
  };
  const futex = '202 0x7ffe9ead5e30 0x189 0x0 0x0 0x0 0xffffffff 0x7ffe9ead5ba0 0x7fdeb3e98e51\n';
  lay(100, 1, 'node', 'node runner', 5, 5, '0 0x0\n');
  lay(200, 100, 'chrome', 'chrome --type=renderer', 40, 12, futex);
  const out = testInfo.outputPath('reports');
  const dog = new Watchdog({ root: 100, out, proc, sustainMs: 10000, stacks: false });
  expect(await dog.scan(0)).toEqual([]);
  // a thread other than the main one uses a tick; the main thread uses none
  lay(200, 100, 'chrome', 'chrome --type=renderer', 41, 12, futex);
  expect(await dog.scan(5000)).toEqual([]);
  lay(200, 100, 'chrome', 'chrome --type=renderer', 42, 12, futex);
  const written = await dog.scan(11000);
  expect(written, 'the main thread used no CPU for 11 s').toHaveLength(1);
  const report = JSON.parse(readFileSync(join(out, written[0]), 'utf8'));
  expect(report.reason).toMatch(/process 200: the main thread has been in an untimed wait \(futex\) with no CPU used for 11000 ms/);
  // and a main thread that does use CPU (a second in 5 s) starts the clock again
  const busy = new Watchdog({ root: 100, out: testInfo.outputPath('busy'), proc, sustainMs: 10000, stacks: false });
  await busy.scan(0);
  lay(200, 100, 'chrome', 'chrome --type=renderer', 150, 112, futex);
  await busy.scan(5000);
  expect(await busy.scan(11000), 'the main thread used a second at 5 s: 6 s since').toEqual([]);
  // the signals of V8's profiler are a tick or two now and then on a main thread that waits (quire#1422: 8 ticks in 4 s), which is not CPU used: reported
  const profiled = new Watchdog({ root: 100, out: testInfo.outputPath('profiled'), proc, sustainMs: 10000, stacks: false });
  lay(200, 100, 'chrome', 'chrome --type=renderer', 150, 112, futex);
  await profiled.scan(0);
  lay(200, 100, 'chrome', 'chrome --type=renderer', 150, 116, futex);
  expect(await profiled.scan(5000), 'four ticks in 5 s are waiting, 6 s short of the 10 s').toEqual([]);
  lay(200, 100, 'chrome', 'chrome --type=renderer', 150, 124, futex);
  expect(await profiled.scan(11000), 'twelve ticks in 11 s are waiting: reported').toHaveLength(1);
});

test('a main thread found running a signal handler of V8\'s profiler, however long, keeps its wait: the tick rate decides, and the report has the scan\'s read (quire#1427)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  // a /proc of its own: the runner (100) and its renderer (200), whose main thread waits in an untimed futex and is found in a signal handler now and then
  const proc = testInfo.outputPath('proc');
  const stat = (pid, parent, comm) => `${pid} (${comm}) S ${parent} 0 0 0 0 0 0 0 0 0 5 0 0 0 20 0 1 0 0\n`;
  for (const [pid, parent, comm, cmdline] of [[100, 1, 'node', 'node runner'], [200, 100, 'chrome', 'chrome --type=renderer']]) {
    mkdirSync(join(proc, String(pid), 'task', String(pid)), { recursive: true });
    writeFileSync(join(proc, String(pid), 'stat'), stat(pid, parent, comm));
    writeFileSync(join(proc, String(pid), 'cmdline'), cmdline.replace(/ /g, '\0'));
    writeFileSync(join(proc, String(pid), 'task', String(pid), 'stat'), stat(pid, parent, comm));
    writeFileSync(join(proc, String(pid), 'task', String(pid), 'syscall'), '0 0x0\n');
  }
  const futex = '202 0x7ffe9ead5e30 0x189 0x0 0x0 0x0 0xffffffff 0x7ffe9ead5ba0 0x7fdeb3e98e51\n';
  // what the main thread's syscall file says in each scan: the futex at its first read (none at 5 s), and `running` on every read after it, however many:
  // a handler that the scheduler keeps the thread in for as long as any re-read takes
  const firsts = { 0: [futex], 5000: [], 11000: [futex] };
  let answers = [];
  const main = join(proc, '200', 'task', '200', 'syscall');
  const read = (path) => (path === main ? answers.shift() ?? 'running\n' : readFileSync(path, 'utf8'));
  const out = testInfo.outputPath('reports');
  const dog = new Watchdog({ root: 100, out, proc, sustainMs: 10000, stacks: false, read });
  const scan = (now) => { answers = [...firsts[now]]; return dog.scan(now); };
  expect(await scan(0)).toEqual([]);
  expect(await scan(5000), 'a scan that finds the thread in the handler on every read does not end the wait: no CPU was used').toEqual([]);
  const written = await scan(11000);
  expect(written, 'the main thread has waited since 0').toHaveLength(1);
  const report = JSON.parse(readFileSync(join(out, written[0]), 'utf8'));
  expect(report.reason).toMatch(/process 200: the main thread has been in an untimed wait \(futex\) with no CPU used for 11000 ms/);
  expect(report.threads.find((thread) => thread.tid === 200).syscall, 'the report\'s main thread is the scan\'s read of it').toBe(futex.trim());
});

test('the call a main thread waits in is read past the signals of V8\'s profiler, however long the scheduler keeps it in a handler: only a thread that used CPU over a wait reads running (quire#1427)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const futex = '202 0x7ffe9ead5e30 0x189 0x0 0x0 0x0 0xffffffff 0x7ffe9ead5ba0 0x7fdeb3e98e51';
  // a thread played read by read: `lines` its syscall file, `count(clock)` its ticks, and the clock moving 1 ms at each read
  const play = (lines, count) => {
    let clock = 0;
    const reads = [];
    const read = (path) => { reads.push(path); clock += 1; return lines.length ? lines.shift() : 'running\n'; };
    return { reads, call: () => watchdogModule.waitedCall(200, { proc: '/fake', read, ticks: () => count(clock), now: () => clock }) };
  };
  // the queue's red (run 48946168166): a renderer hung in a synchronous XHR, read while its main thread ran a SIGPROF handler
  const queue = play(['running\n', 'running\n', `${futex}\n`], () => 40);
  expect(queue.call().trim(), 'the wait after the handler').toBe(futex);
  expect(queue.reads, 'the main thread\'s file, read until it waits').toEqual(Array(3).fill('/fake/200/task/200/syscall'));
  // a loaded runner: the thread waits 2 s for a CPU to run its handler on, and is charged no tick meanwhile
  const loaded = play([...Array(2000).fill('running\n'), `${futex}\n`], () => 40);
  expect(loaded.call().trim(), 'a thread kept runnable but off the CPU is still the thread that waits').toBe(futex);
  // a tick charged to the handler right away is not a thread that runs
  const charged = play(['running\n', 'running\n', `${futex}\n`], (clock) => 40 + (clock > 1 ? 1 : 0));
  expect(charged.call().trim(), 'one tick is within what a read in whole ticks can be over').toBe(futex);
  // a main thread that runs script: a tick each 10 ms, and its file says running at every read
  const busy = play([], (clock) => 40 + Math.floor(clock / 10));
  expect(busy.call().trim(), 'a thread that used CPU over a wait runs').toBe('running');
  expect(busy.reads.length, 'it is known to run once two ticks are over the wait\'s share').toBeLessThan(40);
});

test('a watchdog run under sudo gives its output to the invoking user: the directories it makes, the heartbeat, a stall and a report (quire#767)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  // sudo runs the watchdog as root, so what it writes is root's unless it is given to SUDO_UID; the invoking ids must differ from the process's own, or the code
  // that gives nothing over passes: as root they are nobody's, else the own uid and another group of the process's (a chown it may do), and without a second group the test cannot tell
  const other = process.getgroups().find((group) => group !== process.getgid());
  test.skip(process.getuid() !== 0 && other === undefined, 'a non-root user with one group cannot be given a different group to chown to');
  const invoking = process.getuid() === 0 ? { uid: 65534, gid: 65534 } : { uid: process.getuid(), gid: other };
  expect(invoking.uid !== process.getuid() || invoking.gid !== process.getgid(), 'the invoking ids differ from the process\'s own').toBe(true);
  const proc = testInfo.outputPath('proc');
  const lay = (pid, parent, comm, cmdline, syscall) => {
    mkdirSync(join(proc, String(pid), 'task', String(pid)), { recursive: true });
    const stat = `${pid} (${comm}) S ${parent} 0 0 0 0 0 0 0 0 0 5 5 0 0 20 0 1 0 0\n`;
    writeFileSync(join(proc, String(pid), 'stat'), stat);
    writeFileSync(join(proc, String(pid), 'cmdline'), cmdline.replace(/ /g, '\0'));
    writeFileSync(join(proc, String(pid), 'task', String(pid), 'stat'), stat);
    writeFileSync(join(proc, String(pid), 'task', String(pid), 'syscall'), syscall);
  };
  lay(100, 1, 'node', 'node runner', '0 0x0\n');
  lay(200, 100, 'chrome', 'chrome --type=renderer', '202 0x7ffe9ead5e30 0x189 0x0 0x0 0x0 0xffffffff 0x7ffe9ead5ba0 0x7fdeb3e98e51\n');
  const base = testInfo.outputPath('owned');
  const out = join(base, 'flight', 'watchdog');
  const dog = new Watchdog({ root: 100, out, proc, sustainMs: 10000, stacks: false, env: { SUDO_UID: String(invoking.uid), SUDO_GID: String(invoking.gid) } });
  dog.tick(0, 0);
  dog.tick(2000, 2000);                 // a tick 1.9 s late: host-stalls is written
  dog.heartbeat();
  expect(await dog.scan(0)).toEqual([]);
  expect(await dog.scan(11000), 'the frozen renderer is reported').toHaveLength(1);
  const names = readdirSync(out);
  expect(names, 'the heartbeat, the stall and the report are there').toEqual(expect.arrayContaining([
    expect.stringMatching(/^heartbeat-100-\d+\.json$/), expect.stringMatching(/^host-stalls-100-\d+\.json$/), expect.stringMatching(/^watchdog-100-\d+-1\.json$/),
  ]));
  const made = [base, join(base, 'flight'), out, ...names.map((name) => join(out, name))];
  for (const path of made) {
    const info = statSync(path);
    expect({ path, uid: info.uid, gid: info.gid }).toEqual({ path, uid: invoking.uid, gid: invoking.gid });
  }
});

test('a chown that fails does not stop the watchdog\'s own output: the report is written whole and the failure is in its log, and the tree is walked only when a file came (quire#767)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const proc = testInfo.outputPath('proc');
  const lay = (pid, parent, comm, cmdline, syscall) => {
    mkdirSync(join(proc, String(pid), 'task', String(pid)), { recursive: true });
    const stat = `${pid} (${comm}) S ${parent} 0 0 0 0 0 0 0 0 0 5 5 0 0 20 0 1 0 0\n`;
    writeFileSync(join(proc, String(pid), 'stat'), stat);
    writeFileSync(join(proc, String(pid), 'cmdline'), cmdline.replace(/ /g, '\0'));
    writeFileSync(join(proc, String(pid), 'task', String(pid), 'stat'), stat);
    writeFileSync(join(proc, String(pid), 'task', String(pid), 'syscall'), syscall);
  };
  lay(100, 1, 'node', 'node runner', '0 0x0\n');
  lay(200, 100, 'chrome', 'chrome --type=renderer', '202 0x7ffe9ead5e30 0x189 0x0 0x0 0x0 0xffffffff 0x7ffe9ead5ba0 0x7fdeb3e98e51\n');
  const out = testInfo.outputPath('refused');
  const refused = [];
  const chown = (path) => { refused.push(path); const error = new Error(`EPERM: operation not permitted, chown '${path}'`); error.code = 'EPERM'; throw error; };
  const said = [];
  const write = console.error;
  console.error = (...line) => said.push(line.join(' '));
  let dog;
  let written;
  try {
    dog = new Watchdog({ root: 100, out, proc, sustainMs: 10000, stacks: false, chown, env: { SUDO_UID: '65534', SUDO_GID: '65534' } });
    dog.tick(0, 0);
    dog.tick(2000, 2000);                 // host-stalls is written, and its chown is refused
    dog.heartbeat();
    await dog.scan(0);
    written = await dog.scan(11000);
  } finally { console.error = write; }
  expect(written, 'the report is written although every chown is refused').toHaveLength(1);
  const report = JSON.parse(readFileSync(join(out, written[0]), 'utf8'));
  expect(report.reason, 'and whole').toMatch(/process 200: the main thread has been in an untimed wait/);
  expect(readdirSync(out), 'with the heartbeat and the stall').toEqual(expect.arrayContaining([expect.stringMatching(/^heartbeat-100-\d+\.json$/), expect.stringMatching(/^host-stalls-100-\d+\.json$/)]));
  expect(dog.ownFailures.length, 'the failures are kept').toBeGreaterThan(0);
  expect(dog.ownFailures[0]).toMatchObject({ code: 'EPERM' });
  expect(refused.length).toBeGreaterThan(0);
  expect(said.join('\n'), 'and said in the watchdog\'s log').toMatch(/^\[watchdog\] could not give .* to 65534:65534: EPERM /m);
  // the tree is walked when a file came, not at every heartbeat
  const quiet = new Watchdog({ root: 100, out: testInfo.outputPath('quiet'), proc, sustainMs: 10000, stacks: false, env: { SUDO_UID: '65534', SUDO_GID: '65534' }, chown: () => {} });
  quiet.heartbeat();
  const walked = quiet.walks;
  for (let beat = 0; beat < 5; beat += 1) quiet.heartbeat();
  expect(quiet.walks, 'five more heartbeats of the same file walk nothing').toBe(walked);
  quiet.tick(0, 0);
  quiet.tick(2000, 2000);
  expect(quiet.walks, 'a stall file written is walked').toBe(walked + 1);
});

test('a chown that fails for good is said once for its path and kept in a bounded list across heartbeats (quire#767)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const said = [];
  const write = console.error;
  console.error = (...line) => said.push(line.join(' '));
  let dog;
  try {
    // files are refused for good, directories are given over, so the walk reaches every file
    const chown = (path) => { if (!/\.(json|part)$/.test(path)) return; const error = new Error(`EPERM: operation not permitted, chown '${path}'`); error.code = 'EPERM'; throw error; };
    dog = new Watchdog({ root: 100, out: testInfo.outputPath('permanent'), proc: testInfo.outputPath('noproc'), stacks: false, chown, env: { SUDO_UID: '65534', SUDO_GID: '65534' } });
    for (let beat = 0; beat < 5; beat += 1) dog.heartbeat();
    // many distinct paths: the list stops at the cap
    for (let file = 0; file < 150; file += 1) { writeFileSync(join(dog.out, `extra-${file}.json`), '{}'); dog.own(dog.out); }
  } finally { console.error = write; }
  const heartbeatLines = said.filter((line) => /heartbeat-100-\d+\.json\.part/.test(line));
  expect(heartbeatLines, 'the heartbeat file is said once over five heartbeats').toHaveLength(1);
  expect(dog.ownFailures.length, 'the list is bounded').toBe(100);
  expect(said.length, 'each path is said once').toBe(new Set(said).size);
});

test('a ring lock that is free is had at once, and given back (ring lock)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const free = testInfo.outputPath('free');
  mkdirSync(free, { recursive: true });
  expect(withRingLock(free, () => 'ran')).toBe('ran');
  expect(existsSync(join(free, LOCK_NAME)), 'and given back').toBe(false);
});

test('a ring lock that is empty, is not a time, or is older than the stale limit is taken; a live one is waited for until it is stale (ring lock, unreadable lock)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const limits = { stale: 60000 };
  const taken = (name, content) => {
    const dir = testInfo.outputPath(name);
    mkdirSync(dir, { recursive: true });
    writeFileSync(join(dir, LOCK_NAME), content);
    const result = { ran: withRingLock(dir, () => 'ran', limits) };
    return { ...result, left: existsSync(join(dir, LOCK_NAME)) };
  };
  // a run that hit ENOSPC while writing the lock leaves it empty
  expect.soft(taken('empty', ''), 'an empty lock is taken').toEqual({ ran: 'ran', left: false });
  expect.soft(taken('text', 'not-a-time 99\n'), 'a lock with text that is not a number is taken').toEqual({ ran: 'ran', left: false });
  const old = new Date(Date.now() - 120000).toISOString();
  expect.soft(taken('old', `${old} 4242\n`), 'a lock older than the stale limit is taken').toEqual({ ran: 'ran', left: false });
  // a live lock that is not renewed is waited for, on the test's clock, until it is older than the stale limit, and then taken
  const dir = testInfo.outputPath('live-again');
  mkdirSync(dir, { recursive: true });
  const live = playAgainstWaiter(dir, [[0, 'write', 'NOW']], limits);
  expect.soft(live.elapsed, 'a live lock is not taken while it is younger than the stale limit').toBeGreaterThan(limits.stale);
});

// CI's run 48404368280 (#1386): the watchdog held the lock for its capture and its loop stood still for 669 ms with the disk stalled (host-stalls: io full 739 ms); the
// holder's renewal is a write in place, which empties the lock until its text is written, and a capture that was waiting read the lock empty for LOCK_UNREADABLE_MS and took
// it down: two captures at once, both with the same segment number, so both wrote `ring-segment-2.tmp` (the ENOENT of the second one's rename, and a segment that is the two
// writes mixed, the "incorrect header check" of the next capture's read). The write that stalls is held here at the point the disk holds it: the file is made and its text is not
// in it yet, and what another process reads of the lock is read there: no waiter, no clock, nothing to wait for.
test('a ring lock is never read empty while its holder lives: not as it is made, not as it is renewed (ring lock, #1386)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const stalledAt = async (call) => {
    const dir = testInfo.outputPath(`stalled-at-${call}`);
    mkdirSync(dir, { recursive: true });
    const lock = join(dir, LOCK_NAME);
    const read = () => { try { return readFileSync(lock, 'utf8'); } catch (gone) { return null; } };
    const seen = [];
    let writes = 0;
    const stalled = gate(testInfo, 'the lock file was written');
    const write = (path, text, options) => {
      writes += 1;
      if (writes !== call) return writeFileSync(path, text, options);
      writeFileSync(path, '', options); // the write the disk holds: made, not yet written
      seen.push(read());
      stalled.open();
      return writeFileSync(path, text);
    };
    await withRingLockAsync(dir, () => stalled.wait(), { write });
    return { seen, left: existsSync(lock), stray: readdirSync(dir) };
  };
  const made = await stalledAt(1);
  expect.soft(made.seen, 'the lock as its holder makes it: absent or whole, never an empty file').toHaveLength(1);
  expect.soft(made.seen[0], 'the lock as its holder makes it').not.toBe('');
  expect.soft(made.left, 'and given back').toBe(false);
  expect.soft(made.stray, 'and nothing of the holder is left in the directory').toEqual([]);
  const renewed = await stalledAt(2);
  expect.soft(renewed.seen, 'the lock as its holder renews it: whole, never an empty file').toHaveLength(1);
  expect.soft(renewed.seen[0], 'the lock as its holder renews it').toMatch(/^\S+ \d+\n$/);
  expect.soft(renewed.left, 'and given back').toBe(false);
  expect.soft(renewed.stray, 'and nothing of the holder is left in the directory').toEqual([]);
});

// The re-creation of the lock (ring lock): a file with the same content replaces it at one instant, so no instant has no lock; `gap` is called after the sibling is written and before the rename.
// The new lock must get the inode of the first (#1224). ext4 gives a new file the lowest free inode of the group, not the one just freed: with lower inodes freed by another
// process (a parallel worker removing its files), repeating the replacement alternated between two of them and never returned (1000 replacements in each of 100 of 100
// rounds with 5 lower inodes free). So while the first lock still holds its inode, probe files are made and kept until one is above it (every lower free inode is then
// taken), from the start and once more at `at` for an inode freed meanwhile; then, if the path still holds the first lock, it is replaced: by a sibling (another inode, at
// the path for one create), then by the next probe, which gets the first lock's inode. The tests' waiter never reads between these steps (they are played in its pause, #1373), so it never sees the sibling, and on #844's identity
// (inode and content) the first lock's timer runs on. A probe that misses (an inode freed between the two creates) is kept and another is made, until one gets the first
// lock's inode or one is above it (another process took it). No step has a clock limit: each loop ends on what the filesystem answers; `late` (the first lock was no longer there to
// replace) cannot come in the tests, where no waiter reads while the re-creation runs. The probes are removed at the end.
const recreateSource = `
function recreate(path, gap, at, freed) {
  const before = statSync(path).ino; // the inode ext4 gives again once it is the lowest free one (tmpfs never does: it numbers new inodes in order)
  const text = readFileSync(path, 'utf8'); // the same content, so the content alone does not tell the two locks apart
  const first = () => { try { return statSync(path).ino === before && readFileSync(path, 'utf8') === text; } catch (gone) { return false; } };
  const probes = [];
  const probe = () => { const name = path + '.probe' + probes.length; writeFileSync(name, text); probes.push(name); return statSync(name).ino; };
  const fill = () => { while (probe() < before) { /* a free inode below the first lock's, now kept */ } };
  fill();
  while (Date.now() < at) { /* wait */ }
  fill();
  let outcome = 'late';
  let misses = 0;
  if (first()) {
    writeFileSync(path + '.next', text); gap(); renameSync(path + '.next', path); // the first lock's inode is free from here, and the lowest free one
    freed(before);
    outcome = 'lost';
    for (let found = 0; found < before;) {
      const name = path + '.probe' + probes.length;
      writeFileSync(name, text);
      found = statSync(name).ino;
      if (found === before) { gap(); renameSync(name, path); outcome = 'reused'; } else { probes.push(name); misses++; }
    }
  }
  for (const name of probes) unlinkSync(name);
  return { outcome, probes: probes.length, misses };
}
`;
const recreateWithin = new Function('require', `const { writeFileSync, unlinkSync, renameSync, statSync, readFileSync } = require('node:fs'); ${recreateSource} return recreate;`)(createRequire(import.meta.url));
const productionRecreate = (path, gap, freed = () => {}) => recreateWithin(path, gap, Date.now(), freed);
// Another process of the machine that makes files as the first lock's inode is freed, until it has been given that inode or one above it, and keeps them: on ext4 it
// takes the freed inode every time (ring lock, #1613; CI's run 52727213653 had such a process by chance).
const takeInode = (path) => (inode) => {
  const taker = spawnSync(process.execPath, ['-e', `
    const { writeFileSync, statSync } = require('node:fs');
    const [path, inode] = process.argv.slice(1);
    let made = 0;
    do { writeFileSync(path + '.taken' + made, ''); made += 1; } while (statSync(path + '.taken' + (made - 1)).ino < Number(inode));
  `, path, String(inode)], { encoding: 'utf8' });
  if (taker.status !== 0) throw new Error(`the process that takes the inode ended with ${taker.status}: ${taker.stderr}`);
};
// The step the holder had before (ring lock): the lock removed, then made again with an exclusive create, so the path is free between the two.
const unlinkThenCreate = (path, gap) => {
  const text = readFileSync(path, 'utf8');
  unlinkSync(path);
  gap();
  writeFileSync(path, text, { flag: 'wx' });
  return true;
};
const UNREADABLE_BRIEF_MS = 40; // a live holder's lock is empty this long: less than the window
const REPLACED_AT_MS = LOCK_UNREADABLE_MS - 50; // the first lock has been seen unreadable almost for the whole window when another holder's takes its place
const REPLACEMENT_VALID_AT_MS = REPLACED_AT_MS + 100; // the replacement is unreadable for this long, past the window of the first lock's timer but within its own
const REPLACEMENT_GIVEN_BACK_AT_MS = REPLACEMENT_VALID_AT_MS + 300;
// The re-created lock (#1224): made in the middle of the first lock's window, and valid a fixed time after it was made: past the first lock's window, inside its own.
const RECREATED_AT_MS = LOCK_UNREADABLE_MS / 2;
const RECREATED_VALID_AFTER_MS = LOCK_UNREADABLE_MS - 200;
const RECREATED_GIVEN_BACK_AFTER_MS = 300;
const RECREATED_GIVEN_BACK_AT_MS = RECREATED_AT_MS + RECREATED_VALID_AFTER_MS + RECREATED_GIVEN_BACK_AFTER_MS;

// Another holder's steps, played between the waiter's reads (ring lock, #1373). The waiter reads the test's clock, which moves only in the waiter's pause
// between two reads, and the steps due by then are played there: each step has a fixed place among the reads, however late this process is scheduled. (A
// holder in a process of its own, on its own clock, was in a disk wait for 306 ms after it re-created the lock in CI, and the waiter rightly took a lock
// unreadable past its window.) `steps` is [[ms, action, content]], `ms` on the test's clock from the start; the steps at 0 are played before the first read.
// 'write' writes `content` ('NEW' with an exclusive create; 'NOW' becomes the test's time and this process), 'swap' puts another holder's lock in the first
// one's place at one instant, 'recreate' makes the lock again with the first one's inode and content (`reused` is its outcome), and 'unlink' gives it back.
// Answers the test's time at which the waiter had the lock (`elapsed`).
const WAITER_BOUND_MS = 300000;
const playAgainstWaiter = (dir, steps, limits) => {
  const path = join(dir, LOCK_NAME);
  const begun = Date.now();
  let clock = begun;
  const played = { reused: null, probes: '' };
  const play = () => {
    while (steps.length > 0 && begun + steps[0][0] <= clock) {
      const [, action, content] = steps.shift();
      if (action === 'write') writeFileSync(path, content.replace('NOW', `${new Date(clock).toISOString()} ${process.pid}\n`), content.startsWith('NEW') ? { flag: 'wx' } : {});
      else if (action === 'swap') { writeFileSync(path + '.next', content); renameSync(path + '.next', path); }
      else if (action === 'recreate') { const made = productionRecreate(path, () => {}, takeInode(path)); played.reused = made.outcome; played.probes = `${made.probes} probes kept, ${made.misses} of them after the lock was replaced`; }
      else unlinkSync(path);
    }
  };
  play();
  // a waiter that never gets the lock ends the test on the test's clock, never in a loop that does not end
  const pause = (ms) => { clock += ms; if (clock - begun > WAITER_BOUND_MS) throw new Error(`the waiter had no lock in ${clock - begun} ms of the test's clock`); play(); };
  const ran = withRingLock(dir, () => ({ elapsed: clock - begun }), { ...limits, now: () => clock, pause });
  return { ...ran, ...played };
};

test('a ring lock that is unreadable only briefly, or that another holder replaced while its timer ran, is not taken (ring lock, unreadable lock)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const limits = { stale: 60000 };
  const outcome = (name, steps) => {
    const dir = testInfo.outputPath(name);
    mkdirSync(dir, { recursive: true });
    return playAgainstWaiter(dir, steps, limits);
  };
  // a live holder that has made its lock and has not written it yet (empty for 40 ms): the waiter waits for its release
  const brief = outcome('brief', [[0, 'write', 'NEW'], [UNREADABLE_BRIEF_MS, 'write', 'NOW'], [REPLACEMENT_GIVEN_BACK_AT_MS, 'unlink']]);
  expect.soft(brief.elapsed, 'a lock unreadable for less than the window is waited for, not taken').toBeGreaterThanOrEqual(REPLACEMENT_GIVEN_BACK_AT_MS);
  // one unreadable lock is seen, given back, and another holder's lock begins unreadable: that is a new lock, its timer starts again
  const replaced = outcome('replaced', [
    [0, 'write', 'NEW'],
    [REPLACED_AT_MS, 'swap', 'partial'], [REPLACEMENT_VALID_AT_MS, 'write', 'NOW'], [REPLACEMENT_GIVEN_BACK_AT_MS, 'unlink'],
  ]);
  expect.soft(replaced.elapsed, 'the other holder\'s lock is not taken down while it is live').toBeGreaterThanOrEqual(REPLACEMENT_GIVEN_BACK_AT_MS);
});

test('a waiter that takes the lock whenever it finds the path free is let in by the old re-creation and never by the new one (ring lock, unreadable lock)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  // the waiter's move forced into the step's gap: the exact order of the failure, with no timing involved
  const play = (name, step) => {
    const dir = testInfo.outputPath(name);
    mkdirSync(dir, { recursive: true });
    const path = join(dir, LOCK_NAME);
    writeFileSync(path, `${new Date().toISOString()} 4242\n`);
    let took = 0;
    const waiter = () => { if (!existsSync(path)) { writeFileSync(path, 'taken\n', { flag: 'wx' }); took++; } };
    let error = 'none';
    try { step(path, waiter); } catch (failure) { error = failure.code; }
    return { took, error };
  };
  expect(play('old-step', unlinkThenCreate), 'the old step finds its lock taken: the exclusive create fails').toEqual({ took: 1, error: 'EEXIST' });
  expect(play('new-step', productionRecreate), 'the production step never leaves the path free').toEqual({ took: 0, error: 'none' });
});

test('a ring lock re-created with the same inode and still unreadable when the first one\'s window ends is not taken (ring lock, unreadable lock)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const dir = testInfo.outputPath('recreated');
  mkdirSync(dir, { recursive: true });
  // the first holder's lock is unreadable and stays so; another holder removes it and makes its own at once (the same inode and content), which is unreadable
  // until its write: past the first lock's window, within its own. Another process takes the first lock's inode as it is freed (#1613)
  const ran = playAgainstWaiter(dir, [
    [0, 'write', 'NEW'], [RECREATED_AT_MS, 'recreate'],
    [RECREATED_AT_MS + RECREATED_VALID_AFTER_MS, 'write', 'NOW'], [RECREATED_GIVEN_BACK_AT_MS, 'unlink'],
  ], { stale: 60000 });
  expect(ran.reused, `the lock was made again with the inode of the first (${ran.probes})`).toBe('reused');
  expect.soft(ran.elapsed, 'the re-created lock is not taken down while its holder is live: the waiter has it only once it is given back').toBeGreaterThanOrEqual(RECREATED_GIVEN_BACK_AT_MS);
});

// CI's run 48933408890 (quire#1427): the stall capture of a freeze read a snapshot of 4,694,542 events for 44 s, renewing its lock every LOCK_RENEW_MS; the watchdog
// gave up waiting at the old limit of 40 s, swapped and read the snapshot without the lock, and the two captures' renames of one segment crossed (ENOENT).
// A holder that renews is live however long it holds: the waiter waits for it on the test's clock, past that limit, and has the lock once it is given back.
const RENEWED_FOR_MS = 45000;

test('a ring lock that its holder keeps renewing is waited for however long it is held (ring lock, renewing holder)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const dir = testInfo.outputPath('renewing');
  mkdirSync(dir, { recursive: true });
  const steps = [];
  for (let at = 0; at < RENEWED_FOR_MS; at += LOCK_RENEW_MS) steps.push([at, 'write', 'NOW']);
  steps.push([RENEWED_FOR_MS, 'unlink']);
  const said = [];
  const write = console.error;
  console.error = (...line) => said.push(line.join(' '));
  let ran;
  try { ran = playAgainstWaiter(dir, steps, {}); } finally { console.error = write; }
  expect.soft(ran.elapsed, 'the waiter has the lock only once the renewing holder gives it back').toBeGreaterThanOrEqual(RENEWED_FOR_MS);
  expect.soft(said, 'and says nothing').toEqual([]);
});

test('a capture leaves the ring recording on every outcome, and a ring a fault stopped is not the record of the next red (ring snapshot)', { tag: '@serial' }, async ({}, testInfo) => {
  desktopOnly(testInfo);
  await recorderOn();
  // a ring of its own, so the fault made here does not stop the one the run records into
  const ring = testInfo.outputPath('ring');
  mkdirSync(ring, { recursive: true });
  const env = { CI: 'true', [OUT_VARIABLE]: ring };
  const started = await startKernel(env);
  expect(started.instance, JSON.stringify(started)).toBeTruthy();
  const on = async () => (await ringState(env)).on;
  try {
    const first = await keepKernel(testInfo.outputPath('first.txt.gz'), env);
    expect(first.file, JSON.stringify(first)).toBeTruthy();
    expect(await on(), 'a capture that was written').toBe('1');
    expect(first.reach, JSON.stringify(first.reach)).toMatchObject({ reaches: true });
    const lost = await keepKernel(join(ring, 'no-such-directory', 'x.txt.gz'), env);
    expect(lost.error, 'a capture that could not be written').toBeTruthy();
    expect(await on(), 'a capture that failed').toBe('1');
    expect(readdirSync(ring).filter((name) => /\.tmp$|^ring-lock$/.test(name)), 'a failed capture leaves no lock and no half segment').toEqual([]);
    // a second capture still holds the events of the first, whose swap emptied the live ring: the later file begins with the earlier segment
    const second = await keepKernel(testInfo.outputPath('second.txt.gz'), env);
    expect(second.segments, JSON.stringify(second)).toBeGreaterThanOrEqual(1);
    expect((await ringSeen(second.file, { early: /sched_/ })).early, 'an event of the first capture is in the second').not.toBeNull();
    // a ring a fault stopped (the spec's own, as evidence-real.spec.js stops a nested run's) ends before the next red: the file has content and is not evidence
    await pauseInstance(started.instance);
    const later = () => nowSeconds() + 3;   // the red comes 3 s after the pause, on the clock handed to keepKernel: no time is waited
    const stale = await keepKernel(testInfo.outputPath('stale.txt.gz'), env, later);
    expect(stale.file).toBeTruthy();
    expect(stale.reach.reaches, JSON.stringify(stale.reach)).toBe(false);
    expect(stale.reach.why).toMatch(/s before the red$|holds no event/);
    expect(await missingEvidence({ status: 'failed', expectedStatus: 'passed', flight: { kernel: stale, browserTrace: { file: 'x' } } }, env), 'the red-time rule names it').toEqual([expect.stringMatching(/^kernel ring \(does not reach the red/)]);
  } finally { await stopKernel(started, env); }
  expect(readdirSync(ring).filter((name) => name.startsWith('ring-segment-')), 'the segments go with the ring').toEqual([]);
});

test('four captures at once on one ring: each reads the snapshot it took and no other, and the lock is given back (the ring lock)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  // a stand-in for the ring (a directory with the snapshot file that the swap writes and cat reads): the sequences are the real ones, so the race does not need a kernel to show.
  // The swap of a capture writes the snapshot buffer with the capture's own events; a second swap while a capture reads would show that capture another's events
  const directory = testInfo.outputPath('ring');
  const instance = testInfo.outputPath('instance');
  mkdirSync(directory, { recursive: true });
  mkdirSync(instance, { recursive: true });
  writeFileSync(join(instance, 'trace_clock'), '[mono] global\n');
  const module = pathToFileURL(join(import.meta.dirname, 'flight-tracefs.js')).href;
  const events = 4000;
  const code = `
    const { parentPort, workerData } = require('node:worker_threads');
    const { readFileSync, writeFileSync } = require('node:fs');
    const { gunzipSync } = require('node:zlib');
    import(workerData.module).then(async ({ snapshot }) => {
      const { instance, dir, holder, events } = workerData;
      let mixed = 0;
      let captures = 0;
      for (let round = 0; round < workerData.rounds; round += 1) {
        const tag = holder + '-' + round;
        // the swap puts this capture's events in the snapshot buffer, as the kernel's swap puts the live ring there
        const swap = () => {
          const lines = [];
          for (let i = 0; i < events; i += 1) lines.push('  ' + holder + '-1 [000] .... ' + round + '.' + String(i).padStart(6, '0') + ': sys_enter_futex: ' + tag);
          writeFileSync(instance + '/snapshot', '# tracer: nop\\n# entries-in-buffer/entries-written: ' + events + '/' + events + '   #P:4\\n#\\n' + lines.join('\\n') + '\\n');
          return { swapped: true };
        };
        const out = dir + '/' + tag + '.gz';
        const kept = await snapshot({ instance, out, dir, lines: events * 2, swap, clear: () => ({ cleared: true }) });
        captures += 1;
        // the last events of the file are this capture's: it read its own snapshot to the end
        const text = gunzipSync(readFileSync(out)).toString().split('\\n').filter((line) => line && !line.startsWith('#'));
        const own = text.slice(-events);
        if (kept.error || own.length !== events || own.some((line) => !line.endsWith(': sys_enter_futex: ' + tag))) mixed += 1;
      }
      parentPort.postMessage({ holder, mixed, captures });
    });`;
  const answers = await Promise.all(['a', 'b', 'c', 'd'].map(async (holder) => {
    // clock: the worker's answer and its error are awaited by eventOf on the next line, under the test's budget
    const worker = new Worker(code, { eval: true, workerData: { module, instance, dir: directory, holder, rounds: 6, events } });
    const [answer] = await eventOf(testInfo, worker, 'message', `the worker ${holder} answered`, 'error');
    return answer;
  }));
  expect(answers.map((each) => each.mixed), `captures that read another's events or none: ${JSON.stringify(answers)}`).toEqual([0, 0, 0, 0]);
  expect(readdirSync(directory), 'the lock is given back').not.toContain(LOCK_NAME);
  expect(readdirSync(directory).filter((name) => name.endsWith('.tmp')), 'no half segment').toEqual([]);
  expect(segmentsIn(directory).at(-1).seq, 'one segment for each swap: 4 captures of 6 rounds, the newest kept').toBe(24);
});

test('a capture whose file cannot be written ends at once, with no reader of the ring left behind (a ring too large for the pipes, the sudo call that ran its whole limit)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  // a stand-in for a ring that holds more than the pipes between cat, gzip and the file can carry (CI's quire-4296 hung its 'lost' capture for the 60 s limit of the root call)
  const instance = testInfo.outputPath('instance');
  mkdirSync(instance, { recursive: true });
  writeFileSync(join(instance, 'trace_clock'), '[mono] global\n');
  let state = 12345;
  const lines = [];
  for (let line = 0; line < 60000; line += 1) { state = (state * 1103515245 + 12345) % 2147483648; lines.push(`   node-1 [000] ..... ${line}.${state}: sys_futex(uaddr: ${state.toString(16)}${(state * 7).toString(16)})`); }
  writeFileSync(join(instance, 'snapshot'), `# entries-in-buffer/entries-written: 60000/60000   #P:4\n${lines.join('\n')}\n`);
  const ring = testInfo.outputPath('ring');
  mkdirSync(ring, { recursive: true });
  const args = JSON.stringify({ instance, out: join(ring, 'no-such-directory', 'x.txt.gz'), dir: ring });
  // as the recorder calls it (flight-recorder.js asRoot): the caller is done when the process has ended and every pipe it gave is closed, so a reader left alive holds the call.
  // The swap is the stand-in's (there is no kernel snapshot to swap): the snapshot file is as the swap left it
  const script = `import(${JSON.stringify(pathToFileURL(join(import.meta.dirname, 'flight-tracefs.js')).href)}).then(async ({ snapshot }) => { const answer = await snapshot({ ...JSON.parse(process.argv[1]), swap: () => ({ swapped: true }), clear: () => ({ cleared: true }) }); process.stdout.write(JSON.stringify(answer) + '\\n'); });`;
  // the exit is the event: a call that does not end by itself fails with the test's own budget as its only limit, naming what it had written
  const answer = await ended(testInfo, process.execPath, ['-e', script, args], { killSignal: 'SIGKILL' });
  const left = readdirSync('/proc').filter((name) => /^\d+$/.test(name)).filter((name) => { try { return readFileSync(`/proc/${name}/cmdline`, 'utf8').includes(instance); } catch (gone) { return false; } });
  for (const pid of left) { try { process.kill(Number(pid), 'SIGKILL'); } catch (gone) { /* it ended */ } }
  expect(answer.status, `the call failed: ${answer.stdout.slice(0, 300)} ${answer.stderr.slice(0, 300)}`).toBe(0);
  expect(JSON.parse(String(answer.stdout).trim().split('\n').pop()).error, 'the capture says why it has no file').toBeTruthy();
  expect(left, 'readers of the ring that outlived the capture').toEqual([]);
  expect(readdirSync(ring), 'no lock and no half segment is left').toEqual([]);
});

/** The pairs of the test's ticks between which the ring holds no event of thread `tid`, a pause; a pair a wrap lost is none (keyword: ring ticks) */
async function ticksOutOfRing(file, ticks, tid, wrapStarts = [], counted = {}) {
  const names = new RegExp(`(?:^|[\\s,(])(?:prev_|next_)?pid=${tid}(?!\\d)`);
  const own = [];
  let first = Infinity;
  let last = -Infinity;
  const lostFrom = new Map(wrapStarts.map((begins) => [begins, -Infinity]));
  // clock: a ring file read to its end by lines: it ends by itself, and a file that cannot be read is an error of its stream
  const reader = createInterface({ input: createReadStream(file).pipe(createGunzip()), crlfDelay: Infinity });
  // clock: the lines of the file above, to its end
  for await (const line of reader) {
    const parts = RING_LINE.exec(line);
    if (!parts) continue;
    const at = Number(parts[4]);
    first = Math.min(first, at);
    last = Math.max(last, at);
    for (const begins of wrapStarts) if (at < begins && at > lostFrom.get(begins)) lostFrom.set(begins, at);
    if (Number(parts[2]) === tid || names.test(parts[5])) own.push(at);
  }
  own.sort((earlier, later) => earlier - later);
  const out = [];
  counted.judged = [];
  for (let index = 1; index < ticks.length; index++) {
    const from = ticks[index - 1];
    const to = ticks[index];
    if (from < first || to > last) continue;
    if (wrapStarts.some((begins) => from < begins && to > lostFrom.get(begins))) continue;
    counted.judged.push({ from, to });
    let low = 0;
    let high = own.length;
    while (low < high) { const middle = (low + high) >> 1; if (own[middle] < from) low = middle + 1; else high = middle; }
    if (!(low < own.length && own[low] <= to)) out.push({ from, to });
  }
  return out;
}

/** Where each segment that overwrote events begins (its first event): what lies before it was lost to the wrap of the buffers and is no silence of the ring (#1305). */
const wrapStartsOf = (segments) => segments.filter((each) => each.overwritten > 0).map((each) => Math.min(...Object.values(each.cpuStarts)));

/** Every renderer whose main thread is in an untimed futex wait now: [{ pid, address, syscall, readAt }] (FUTEX_WAIT_BITSET, a null timeout). A wait that resumes is not the hang (#1129). */
async function untimedWaits(browser) {
  const found = [];
  for (const renderer of (await processes(browser)).filter((each) => each.type === 'renderer')) {
    const answer = await readSyscall(renderer.id);
    const call = /^202 (0x[0-9a-f]+) (0x[0-9a-f]+) (0x[0-9a-f]+) (0x[0-9a-f]+)/.exec(answer.syscall || '');
    if (call && (parseInt(call[2], 16) & 0x7f) === 9 && /^0x0+$/.test(call[4])) found.push({ pid: renderer.id, address: call[1].slice(2), syscall: answer.syscall, readAt: Number(process.hrtime.bigint()) / 1e9 });
  }
  return found;
}

/** The hang is the wait that is still the same wait (same thread, same address) at a later read: a renderer's main thread also waits untimed for a moment, then runs on (#1129). */
const stillBlocked = (earlier, now) => now.find((each) => earlier.some((before) => before.pid === each.pid && before.address === each.address)) || null;

/** #1129: the lines of one thread in a kept ring from `from` on (at most `most`), and each CPU's last event, for the artifact of a failure: the lines say what the thread did after its last wait the analysis saw, the CPU ends whether one CPU's buffer stops before the others. */
async function ringOfThread(file, tid, from, most) {
  const lines = [];
  const cpuStarts = {};
  const cpuEnds = {};
  // clock: a ring file read to its end by lines: it ends by itself, and a file that cannot be read is an error of its stream
  const reader = createInterface({ input: createReadStream(file).pipe(createGunzip()), crlfDelay: Infinity });
  // clock: the lines of the file above, to its end
  for await (const line of reader) {
    const parts = RING_LINE.exec(line);
    if (!parts) continue;
    if (!(parts[3] in cpuStarts)) cpuStarts[parts[3]] = Number(parts[4]);
    cpuEnds[parts[3]] = Number(parts[4]);
    if (Number(parts[2]) === tid && Number(parts[4]) >= from && lines.length < most) lines.push(line.trim());
  }
  return { lines, cpuStarts, cpuEnds };
}

/** #1129 (keyword: ring-record): what a failure of the ring-capture test keeps, as the attachments the job's `flight-*.gz` glob uploads: `flight-untimed-waiters` (the record with each CPU's first and last event of the second capture's ring and the lines of the thread read) and, when the test failed, `flight-after-capture` (that ring whole). */
async function keepRingRecord(testInfo, record, failed) {
  if (record.nextFile && record.taken) record.ringOfThread = await ringOfThread(record.nextFile, record.taken.pid, record.from, 400).catch((error) => ({ error: String(error && error.message || error) }));
  await testInfo.attach('flight-untimed-waiters', { body: gzipSync(JSON.stringify(record, null, 2)), contentType: 'application/gzip' }).catch(() => {});
  if (failed && record.nextFile) await testInfo.attach('flight-after-capture', { path: record.nextFile, contentType: 'application/gzip' }).catch(() => {});
}

/** #1294: whether a segment of the ring file lost events from after `notBefore`: the segment that holds a wait is the one the first capture's swap began, and a later capture's swap
    ends it and begins a quieter one, so it is not the last (CI's run 47322200262: the first segment overwrote 2664317 events and began again at 582.1, the last overwrote none) */
function wrappedPast(segments, notBefore) {
  return segments.some((each) => each.overwritten > 0 && each.completeFrom !== null && each.completeFrom > notBefore);
}

// The ticket's event (#910, run 40313494155): a capture of one worker held the ring paused for 13 s, a renderer in the other worker began its untimed
// wait in that window, and the ring never held the wait. The capture here is real (keepKernel, the root step and all) and cannot end: its file is a pipe
// that nobody reads, so it holds the ring lock and has taken its snapshot, and stays in the middle of reading the ring until the test reads the pipe.
test('a capture is reading the ring while a renderer in another page begins an untimed futex wait: the wait is in the ring (#910)', { tag: '@serial' }, async ({ page, playwright, launchOptions }, testInfo) => {
  // `page` is asked for so that a failure of this test has the capture of every test (Playwright's screenshot, the fixture's page-dom and page-history, #1008): a test that
  // takes no page fixture left none of the three (CI's run 41621724921: "failed and left no screenshot, no page-dom, no page-history"). The page that hangs is the one of
  // the browser made below, which the stall watch of the fixture does not watch; this one stays idle.
  void page;
  desktopOnly(testInfo);
  await recorderOn();
  test.setTimeout(testInfo.timeout + CAPTURE_MOST_MS + 60000);
  const directory = process.env[OUT_VARIABLE];
  const pipe = testInfo.outputPath('capture.pipe');
  expect((await ended(testInfo, 'mkfifo', [pipe])).status, 'mkfifo makes the pipe the capture writes to').toBe(0);
  const segmentsBegun = () => new Set(readdirSync(directory).filter((name) => /^ring-segment-\d+\.tmp$/.test(name)));
  const own = await playwright.chromium.launch(launchOptions);
  let hang = null;
  let reading = null;
  let draining = null;
  let ticking = null;
  const ticks = [];
  let finished = false;
  // #1129: what the test read, kept in its artifact so that a failure says which thread it took (the failing run's evidence did not)
  const record = { early: [], taken: null, waiter: null, ring: null, ringOfThread: null, readAgain: null, nextFile: null, from: 0 };
  try {
    const page = await (await own.newContext()).newPage();
    const armed = await arm(page);
    const before = segmentsBegun();
    // this process is in the ring's tree and idle while the capture waits: it ticks, so that a silence of the ring is a pause and not a quiet tree (the first run of
    // this test measured 2.9 s of silence in the 3 s sleep below, with the ring recording). Each tick wakes the main thread: a sched_wakeup and a sched_switch.
    // each tick is read on the ring's clock as it runs, so a pause is told by the ticks the ring has no event of (keyword: ring ticks)
    // clock: a tick that keeps this process awake (a source of wakeups for the ring), a period and not a limit: nothing waits for it
    ticking = setInterval(() => { ticks.push(Number(process.hrtime.bigint()) / 1e9); }, 100);
    let capturing = true;
    reading = keepKernel(pipe, process.env).finally(() => { capturing = false; });
    // the capture has taken its snapshot when its segment is begun (flight-tracefs.js writes the segment's file right after the swap)
    await expect.poll(() => [...segmentsBegun()].some((name) => !before.has(name)), { timeout: 0, message: 'the capture took its snapshot' }).toBe(true);
    // node's hrtime is CLOCK_MONOTONIC, the clock of the ring: the window of the checks below begins here, after the swap and before the wait
    const snapshotAt = Number(process.hrtime.bigint()) / 1e9;
    const written = (await ringStats(process.env)).written;
    // the renderer begins its wait now, while the capture is in the middle of reading
    const hangAt = Number(process.hrtime.bigint()) / 1e9;
    const hangSession = await page.context().newCDPSession(page); // the watch makes none (pwa#289)
    hang = await hangPage(page, { session: async () => hangSession }, testInfo);
    // #1095 (runs 42660119349 and 42688747248: the ring's last wait of the renderer was not the wait /proc showed): the hang is in force only when its request has reached the
    // server, so the renderer is read after that. Before it, an untimed wait of a renderer's main thread that is not the hang (or one that began before the snapshot) was taken for it
    await hang.reached();
    const arrivedAt = Number(process.hrtime.bigint()) / 1e9;
    let early = [];
    await expect.poll(async () => { early = await untimedWaits(own); return early.length > 0; }, { timeout: 0, message: 'a renderer is in an untimed futex wait' }).toBe(true);
    record.early = early;
    const waiting = early[0];
    expect(capturing, 'the capture is still reading when the wait has begun (else this test shows nothing)').toBe(true);
    // the ring recorded all the while: events came in during the capture
    await expect.poll(async () => (await ringStats(process.env)).written, { timeout: 0, message: 'the ring takes events while a capture reads it' }).toBeGreaterThan(written);
    const during = await ringStats(process.env);
    expect.soft(during.on, 'the ring records while a capture reads it').toBe('1');
    // the capture ends: its pipe is read
    // clock: the fifo the capture writes to is read until the capture closes it, which the capture does when it ends (its own steps, with their events, are above); a capture that never ends is the budget's, and `reading` below says what it returned
    draining = (async () => { for await (const chunk of createReadStream(pipe)) { void chunk; } })();
    const first = await reading;
    await draining;
    expect(first.file, JSON.stringify(first)).toBeTruthy();
    // two of the test's ticks after the snapshot, events that come by themselves, so the next capture's file holds a pair of them to judge (keyword: ring ticks)
    await expect.poll(() => ticks.filter((at) => at >= snapshotAt).length, { timeout: 0, message: 'two ticks after the snapshot' }).toBeGreaterThanOrEqual(2);
    // the next capture, whichever worker or watchdog makes it, has the wait unless the live ring wrapped past it (below): it began after the first one's snapshot, in the live ring
    const next = await keepKernel(testInfo.outputPath('after.txt.gz'), process.env);
    expect(next.file, JSON.stringify(next)).toBeTruthy();
    // #1129: the first read can be a wait that ended (a renderer's main thread waits untimed for a moment while it starts); the hang is the wait still held after both captures
    let held = null;
    await expect.poll(async () => { held = stillBlocked(early, await untimedWaits(own)); return held !== null; }, { timeout: 0, message: `a renderer is still in the untimed wait it was in before the captures: ${JSON.stringify(early)}` }).toBe(true);
    record.taken = held;
    const history = await futexAnalysis(next.file, { address: held.address, tid: held.pid });
    record.waiter = history.waiter;
    // #1129: run 45170031683 had the thread's waits in the ring all timed and none at the address /proc showed: where the ring begins and ends, and what the thread did from its first kept wait on, say whether the wait is missing from the ring or never began
    record.ring = { address: history.address, lines: history.ringLines, start: history.ringStart, end: history.ringEnd, completeFrom: history.ringCompleteFrom, segments: history.segments, cpuStarts: history.cpuStarts, onAddress: history.onAddress.events, snapshotAt, hangAt, arrivedAt, readAt: held.readAt };
    // no hole: from the first capture's snapshot to the end of the next one the ring has no silence of seconds (a ring paused for the capture has the length of the capture);
    // events the buffers overwrote are not a silence (#1305), so the segments say where a wrap begins
    const afterSnapshot = ticks.filter((at) => at >= snapshotAt);
    const counted = {};
    const paused = await ticksOutOfRing(next.file, afterSnapshot, process.pid, wrapStartsOf(history.segments), counted);
    expect.soft(paused, 'the ticks of this process after the first capture\'s snapshot with no event of it in the ring between them').toEqual([]);
    // two ticks came after the snapshot and before the next capture (waited for above), so the file holds a pair to judge unless its buffers wrapped past it (keyword: ring ticks)
    if (wrapStartsOf(history.segments).length === 0) expect.soft(counted.judged.length, `the pairs of ticks the ring was judged on (${JSON.stringify(afterSnapshot)})`).toBeGreaterThan(0);
    record.nextFile = next.file;
    record.from = history.waiter.waits.length ? history.waiter.waits[0].at : snapshotAt;
    record.readAgain = { at: Number(process.hrtime.bigint()) / 1e9, waits: await untimedWaits(own) };
    // #1137 (CI's run 45630690254): the snapshot is the live ring since the first capture's swap, and a CPU's buffer wraps by itself, so a wait whose CPU wrapped past it is
    // not in the file (the other worker's tests recorded 1.2 million events a second into the shared ring, 6.07 s between the swaps, the buffers held 4.3 to 5.7 s). The file
    // says whether it holds the hang (ring reach, #993): when it does the wait is asserted, and when the last segment overwrote the file says that instead of the wait.
    const reach = ringReach({ ringStart: history.ringStart, ringCompleteFrom: history.ringCompleteFrom, waitBegan: { notBefore: hangAt, notAfter: held.readAt } });
    const where = `/proc said ${held.syscall}; ${history.ringLines} ring lines from ${history.ringStart} to ${history.ringEnd}, complete from ${history.ringCompleteFrom}, the segments ${JSON.stringify(history.segments)}; each CPU's first event ${JSON.stringify(history.cpuStarts)}; first read ${JSON.stringify(early)}; snapshot ${snapshotAt}, hang asked ${hangAt}, request arrived ${arrivedAt}, wait read ${held.readAt}`;
    if (reach === 'reaches') {
      expect(history.waiter.lastWait, `the ring holds the renderer's wait (${where}): ${JSON.stringify(history.waiter)}`).not.toBeNull();
      expect(history.waiter.lastWait.untimed, `the waiter's last waits in the ring: ${JSON.stringify(history.waiter.waits)}`).toBe(true);
      expect(history.onAddress.events, `and the address it waits on (${history.address}; the waiter's last waits in the ring: ${JSON.stringify(history.waiter.waits)}; ${where})`).toBeGreaterThan(0);
      expect(history.waiter.lastWait.at, 'the wait began after the capture took its snapshot').toBeGreaterThan(snapshotAt);
    } else {
      expect(reach, `a ring that is not complete from the hang is one whose buffers wrapped (${where})`).toBe('unknown');
      expect(wrappedPast(history.segments, hangAt), `a segment of the ring overwrote events from after the hang began (the one that holds the wait; a capture after it makes later, quieter ones) (${where})`).toBe(true);
    }
    finished = true;
  } finally {
    await keepRingRecord(testInfo, record, !finished);
    if (ticking) clearInterval(ticking);
    if (hang) hang.release();
    // clock: the fifo the capture writes to is read until the capture closes it, which the capture does when it ends (its own steps, with their events, are above); a capture that never ends is the budget's, and `reading` below says what it returned
    if (!draining) { draining = (async () => { for await (const chunk of createReadStream(pipe)) { void chunk; } })(); }
    if (reading) await reading.catch(() => {});
    await draining.catch(() => {});
    await own.close().catch(() => {});
  }
});

/** A stand-in ring: a line of thread `tid` at each time (quire#1494, keyword: ring ticks) */
const ringOfTimes = (path, tid, times) => {
  const line = (task, at) => `  ${task}    [001] .....   ${at.toFixed(6)}: sys_enter_epoll_pwait(epfd: 0x13)`;
  // the ring holds the whole span: an event of another task before the first time and after the last (keyword: ring ticks)
  const lines = [line('kworker-7', times[0] - 1), ...times.map((at) => line(`node-${tid}`, at)), line('kworker-7', times[times.length - 1] + 1)];
  writeFileSync(path, gzipSync(`${lines.join('\n')}\n`));
};
const tickRange = (from, to) => Array.from({ length: Math.round((to - from) * 10) + 1 }, (_, index) => from + index / 10);

test('a tick the runner held late is no pause of the ring: each tick before and after it is in the ring (quire#1494)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  // a loaded runner held the test's tick 1.8 s, and nothing of the tree ran meanwhile: the ring is quiet, not paused (keyword: ring ticks)
  const ticks = [10.0, 10.1, 10.2, 12.0, 12.1];
  const ring = testInfo.outputPath('held-tick.txt.gz');
  ringOfTimes(ring, 4242, ticks.map((at) => at + 0.001));
  const counted = {};
  expect(await ticksOutOfRing(ring, ticks, 4242, [], counted), 'every pair of ticks has an event of the thread between them').toEqual([]);
  // the held pair is inside the ring's span, so it is judged, not passed over (keyword: ring ticks)
  expect(counted.judged, 'the pairs judged: the held one among them').toContainEqual({ from: 10.2, to: 12.0 });
  // and a pair past the ring's end is not judged, so a check that judged none is told from one that found no pause (keyword: ring ticks)
  const past = {};
  expect(await ticksOutOfRing(ring, [12.1, 14.0], 4242, [], past), 'a pair past the ring\'s end').toEqual([]);
  expect(past.judged, 'a pair past the ring\'s end is not judged').toEqual([]);
});

test('a pause of the ring shorter than the old bound is found by the ticks it lost (quire#1494)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  // the ring paused from 20.35 to 20.75: the events of the ticks 20.4 to 20.7 are not in it, and the widest silence is 0.5 s (keyword: ring ticks)
  const ticks = tickRange(20.0, 21.0);
  const ring = testInfo.outputPath('paused.txt.gz');
  ringOfTimes(ring, 4242, ticks.filter((at) => at < 20.35 || at > 20.75).map((at) => at + 0.001));
  const paused = await ticksOutOfRing(ring, ticks, 4242);
  expect(paused.length, `the pairs of ticks with no event between them: ${JSON.stringify(paused)}`).toBe(4);
  // and an event of another thread is not one of this one (keyword: ring ticks)
  const other = testInfo.outputPath('other-thread.txt.gz');
  ringOfTimes(other, 4343, ticks.map((at) => at + 0.001));
  expect((await ticksOutOfRing(other, ticks, 4242)).length, 'the ring holds only another thread').toBe(ticks.length - 1);
});

/** The ring of CI's run 47401540332 (#1305) written to `path`, an event's whole second left out where it is in `quiet` (keyword: ring ticks) */
function wrappedRing(path, quiet = []) {
  const line = (at) => `  chrome-headless-4242   [000] .....   ${at}: sys_futex -> 0x0`;
  const times = [];
  for (let at = 654.12; at < 676.28; at += 1) if (!quiet.includes(Math.floor(at))) times.push(at.toFixed(6));
  times.push('676.289669', '681.466806');
  for (let at = 682.4; at < 693.3; at += 1) times.push(at.toFixed(6));
  times.push('693.319503');
  writeFileSync(path, gzipSync(`${times.map(line).join('\n')}\n`));
  return path;
}
const WRAPPED_SEGMENTS = [{ overwritten: 525416, cpuStarts: { '000': 654.073851, '002': 668.462657 } }, { overwritten: 3124111, cpuStarts: { '000': 681.466806, '002': 685.361028 } }];

test('a gap where the buffers wrapped is no silence of the ring, a pause still is (#1305, CI run 47401540332: 5.18 s between the segments, the second had overwritten 3124111 of 7880038)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const wrapped = wrappedRing(testInfo.outputPath('wrapped.txt.gz'));
  const segments = WRAPPED_SEGMENTS;
  expect(wrapStartsOf(segments), 'both segments overwrote: each begins where its first event is').toEqual([654.073851, 681.466806]);
  // the test's ticks, a second apart, went on through the gap: the ring lost their events to the wrap (quire#1494, keyword: ring ticks)
  const ticks = Array.from({ length: 40 }, (_, index) => 654 + index);
  const injected = await ticksOutOfRing(wrapped, ticks, 4242);
  expect(injected, 'the cause injected (the check without the segments): the ticks in the run\'s 5.18 s gap').toEqual([677, 678, 679, 680].map((from) => ({ from, to: from + 1 })));
  expect(await ticksOutOfRing(wrapped, ticks, 4242, wrapStartsOf(segments)), 'with the wrap said, the ticks in the wrapped gap are not counted').toEqual([]);
  // a pause is still found: the same gap with no overwriting segment
  const kept = [{ overwritten: 0, cpuStarts: { '000': 654.073851 } }, { overwritten: 0, cpuStarts: { '000': 681.466806 } }];
  expect((await ticksOutOfRing(wrapped, ticks, 4242, wrapStartsOf(kept))).length, 'a segment that overwrote nothing: the gap is a pause').toBe(4);
});

// The red of the test above: a tick a loaded runner held from 660 to 662 over the wrapped ring is no pause (keyword: ring ticks)
test('a gap where the buffers wrapped is no silence of the ring, and a tick a loaded runner held 2 s is no pause (quire#1494)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const wrapped = wrappedRing(testInfo.outputPath('wrapped-held.txt.gz'), [661]);
  const ticks = Array.from({ length: 40 }, (_, index) => 654 + index).filter((at) => at !== 661);
  const counted = {};
  expect(await ticksOutOfRing(wrapped, ticks, 4242, wrapStartsOf(WRAPPED_SEGMENTS), counted), 'with the wrap said and the tick of 661 held to 662').toEqual([]);
  expect(counted.judged, 'the held pair is inside the ring and judged').toContainEqual({ from: 660, to: 662 });
});

test('a renderer that waits untimed for a moment and runs on is not taken for the hang: the wait still held is, and the ring holds it untimed (#1129)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  // the losing order of CI's run 45121069443 forced: thread 4242 waits untimed at 10.0 and runs on (a timed wait at 11.0), thread 4343 waits untimed at 10.5 and never wakes
  const line = (task, pid, at, address, op, utime) => `  ${task}-${pid}    [001] .....   ${at}: sys_futex(uaddr: 0x${address}, op: 0x${op}, val: 0x0, utime: 0x${utime}, uaddr2: 0x0, val3: 0x0)`;
  const ring = testInfo.outputPath('ring.txt.gz');
  writeFileSync(ring, gzipSync(`${[line('chrome-headless', 4242, '10.000000', 'aaaa', '89', '0'), line('chrome-headless', 4343, '10.500000', 'bbbb', '89', '0'), line('chrome-headless', 4242, '11.000000', 'cccc', '89', '7ffe0100')].join('\n')}\n`));
  const first = [{ pid: 4242, address: 'aaaa' }, { pid: 4343, address: 'bbbb' }];
  const later = [{ pid: 4343, address: 'bbbb' }];
  const old = await futexAnalysis(ring, { address: first[0].address, tid: first[0].pid });
  expect(old.waiter.lastWait.untimed, 'the old choice (the first thread read) is the wait that ran on: its last wait is timed').toBe(false);
  const held = stillBlocked(first, later);
  expect(held.pid, 'the wait still held is the hang').toBe(4343);
  expect((await futexAnalysis(ring, { address: held.address, tid: held.pid })).waiter.lastWait.untimed, 'and the ring holds it untimed').toBe(true);
  expect(stillBlocked(first, []), 'no wait still held: none is chosen').toBeNull();
  // the record of a failure, made as the ring-capture test makes it: both attachments are read back here (the names are the ones the job's flight-*.gz glob uploads)
  const record = { early: first, taken: { pid: held.pid, address: held.address }, nextFile: ring, from: 10.5 };
  await keepRingRecord(testInfo, record, true);
  const attached = (name) => testInfo.attachments.find((each) => each.name === name);
  expect(readFileSync(attached('flight-after-capture').path).equals(readFileSync(ring)), 'the second capture\'s whole ring is attached, byte for byte').toBe(true);
  expect(attached('flight-after-capture').path, 'under a name of the flight-*.gz glob').toMatch(/\/flight-[^/]*\.gz$/);
  const waiters = JSON.parse(gunzipSync(attached('flight-untimed-waiters').body).toString());
  expect(waiters.ringOfThread.cpuStarts, 'each CPU\'s first event').toEqual({ '001': 10 });
  expect(waiters.ringOfThread.cpuEnds, 'each CPU\'s last event').toEqual({ '001': 11 });
  expect(waiters.ringOfThread.lines.map((each) => each.split(/\s+/).slice(2, 4).join(' ')), 'the lines of the thread read: its own, from the time asked').toEqual(['..... 10.500000:']);
  expect(waiters.taken.pid, 'and the wait still held').toBe(4343);
  await keepRingRecord(testInfo, { ...record, nextFile: null }, false);
  expect(testInfo.attachments.filter((each) => each.name === 'flight-after-capture').length, 'a test that passed attaches no ring').toBe(1);
});

test('a line of the ring is read at its own task, pid and stamp, though a write it records carries the text of another ring line; the reader of the ring leaves the ring (#910)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  // the lines of CI's run 41621724921: a node's write whose buffer is the text of a ring line of 20 s before
  const written = '            node-7521    [002] .....   636.473446: sys_write(fd: 0x17, buf: 0x1213f250 (31) "    libuv-worker-7420    [002] .....   616.404719: sys_futex(", count: 4096)';
  const parts = RING_LINE.exec(written);
  expect([parts[1].trim(), parts[2], parts[3], parts[4]], 'the write is the write of node 7521 at 636.47, not the line inside its buffer').toEqual(['node', '7521', '002', '636.473446']);
  expect(RING_STAMP.exec(written)[1]).toBe('636.473446');
  const named = RING_LINE.exec('  .NET TP Worker-6408    [002] d..2.   636.527921: sched_switch: prev_comm=.NET TP Worker');
  expect([named[1].trim(), named[2], named[4]], 'a task with a space and a hyphen is read whole').toEqual(['.NET TP Worker', '6408', '636.527921']);
  expect(RING_LINE.exec('   libuv-worker-7420    [003] .....   636.5: sys_futex(uaddr: 0x6b563ec)')[1].trim(), 'a task with a hyphen').toBe('libuv-worker');
  // the reader leaves the ring by tracefs `set_event_notrace_pid`: written where the file is, made nowhere (a stand-in instance gets no stray file)
  const instance = testInfo.outputPath('instance');
  mkdirSync(instance, { recursive: true });
  expect(leaveRing({ instance, pid: 4242 }), 'a kernel or a stand-in with no such file says so').toMatch(/^set_event_notrace_pid: ENOENT/);
  expect(readdirSync(instance), 'and no file is made').toEqual([]);
  writeFileSync(join(instance, 'set_event_notrace_pid'), '');
  expect(leaveRing({ instance, pid: 4242 }), 'where the file is, the pid is written').toBeNull();
  expect(readFileSync(join(instance, 'set_event_notrace_pid'), 'utf8')).toBe('4242');
});

test('the job-level check with --require-capture: a failed test names each part of its capture that is missing, and the summary lists them (#1008)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const file = (name) => { const path = testInfo.outputPath(name); writeFileSync(path, 'x'); return path; };
  const kept = file('flight-1-kernel.txt.gz');
  writeFileSync(`${kept}.reach.json`, JSON.stringify({ redAt: 100, lastAt: 100.2, others: [], reaches: true }));
  const whole = [{ name: 'flight-kernel', path: kept }, { name: 'flight-kernel-reach', path: `${kept}.reach.json` }, { name: 'trace', path: file('trace.zip') }, { name: 'screenshot', path: file('shot.png') }, { name: 'page-dom', path: file('dom.html') }, { name: 'page-history', path: file('history.json') }, { name: 'press-record', path: file('press-record.json') }];
  const report = (status, attachments) => ({ suites: [{ specs: [{ title: 'the Search dialog opens', file: 'vertical.spec.js', line: 238, tests: [{ projectName: 'desktop', expectedStatus: 'passed', results: [{ status, errors: [{ message: 'Error: expect(locator).toBeVisible()\n at x' }], attachments }] }] }] }] });
  expect(fieldsOf(testInfo, [report('failed', whole)], [], { requireCapture: true }), 'a whole capture').toEqual([]);
  for (const part of ['trace', 'screenshot', 'page-dom', 'page-history', 'press-record']) {
    const found = fieldsOf(testInfo, [report('failed', whole.filter((each) => each.name !== part))], [], { requireCapture: true });
    expect(found, `without ${part}`).toEqual([`failure capture (test "the Search dialog opens" failed and left no ${part})`]);
  }
  expect(fieldsOf(testInfo, [report('failed', whole.filter((each) => each.name !== 'trace' && each.name !== 'screenshot'))], [], { requireCapture: true })[0], 'two parts').toMatch(/left no trace, no screenshot\)$/);
  expect(fieldsOf(testInfo, [report('failed', [...whole.filter((each) => each.name !== 'trace'), { name: 'trace', path: testInfo.outputPath('gone.zip') }])], [], { requireCapture: true })[0], 'a trace named in the report whose file is gone').toMatch(/left no trace\)/);
  expect(fieldsOf(testInfo, [report('failed', whole.filter((each) => each.name !== 'trace'))]), 'not asked for: as it was').toEqual([]);
  const summary = jobCheck(testInfo, [report('failed', whole.filter((each) => each.name !== 'page-dom'))], [], { summary: 'e2e-screenshots-g', group: 'g', relativeTo: testInfo.outputDir }).text;
  expect(summary).toContain('### e2e (g): failed tests and what was kept of each');
  expect(summary).toContain('`vertical.spec.js:238` the Search dialog opens (project `desktop`, failed): Error: expect(locator).toBeVisible()');
  expect(summary).toContain('e2e-screenshots-g');
  expect(summary).toContain('  * trace: `trace.zip`');
  expect(summary).toContain('  * page-dom: **missing**');
  expect(jobCheck(testInfo, [report('passed', whole)], [], { summary: '' }).text, 'nothing failed, nothing said').toBe('evidence: nothing missing in 1 report(s)\n');
});

test('the job-level check names its own outcomes: argv[0] is no argument, arguments past its bound, a summary it cannot write, a FATAL note it cannot read, a file past its bound', async ({}, testInfo) => {
  desktopOnly(testInfo);
  // keyword: evidence check outcome (quire#1193): each is an `::error title=EVIDENCE CHECK::` line and exit status 1, where the JS crashed
  const marker = '::error title=EVIDENCE CHECK::EVIDENCE CHECK: ';
  const own = (text) => text.split('\n').filter((line) => line.startsWith(marker)).map((line) => line.slice(marker.length));
  const dir = testInfo.outputPath('own');
  mkdirSync(dir, { recursive: true });
  // argv[0] is the program, not a report or an option (JS: process.argv.slice(2))
  const named = evidenceCheckRun([], { cwd: dir, argv0: '--require-report' });
  expect(named, 'an argv[0] that reads as an option is not one').toEqual({ code: 0, text: 'evidence: nothing missing in 0 report(s)\n' });
  // the arguments are at most 4096 bytes (argv[0] counted): more is refused by name, never cut
  const long = evidenceCheckRun(['a'.repeat(5000), '--require-report'], { cwd: dir });
  expect(long.code).toBe(1);
  expect(own(long.text)).toEqual([expect.stringMatching(/the arguments are longer than 4096 bytes/)]);
  expect(long.text, 'nothing else is judged').not.toContain('EVIDENCE MISSING');
  const failed = { suites: [{ specs: [{ title: 'a test', file: 'a.spec.js', line: 3, tests: [{ projectName: 'desktop', expectedStatus: 'passed', results: [{ status: 'failed', errors: [{ message: 'x' }], attachments: [] }] }] }] }] };
  const report = join(dir, 'report.json');
  writeFileSync(report, JSON.stringify(failed));
  // a summary that cannot be appended to (a directory) is named, and nothing after it is said
  const unwritable = join(dir, 'summary-is-a-directory');
  mkdirSync(unwritable, { recursive: true });
  const blocked = evidenceCheckRun([report, '--summary', 'e2e-screenshots'], { cwd: dir, summaryFile: unwritable });
  expect(blocked.code).toBe(1);
  expect(own(blocked.text)).toEqual([`the summary could not be appended to GITHUB_STEP_SUMMARY (${unwritable})`]);
  expect(blocked.text).not.toContain('EVIDENCE MISSING');
  // a GITHUB_STEP_SUMMARY of 4095 bytes or more is longer than any path the program opens
  for (const length of [4095, 6000]) {
    const path = `/${'p'.repeat(length - 1)}`;
    const over = evidenceCheckRun([report, '--summary', 'e2e-screenshots'], { cwd: dir, summaryFile: path });
    expect(over.code, `a value of ${length} bytes`).toBe(1);
    expect(own(over.text), `a value of ${length} bytes`).toEqual(['GITHUB_STEP_SUMMARY is 4095 bytes or more, longer than the longest path this program opens (4094 bytes)']);
  }
  // a FATAL note that is there and cannot be read (a directory)
  const fatalDir = testInfo.outputPath('own-fatal');
  mkdirSync(join(fatalDir, 'flight-watchdog', 'FATAL.txt'), { recursive: true });
  const fatal = evidenceCheckRun([report], { cwd: fatalDir });
  expect(fatal.code).toBe(1);
  expect(own(fatal.text)).toEqual(['flight-watchdog/FATAL.txt is there and cannot be read']);
  // a file over 16777215 bytes (one arena of array's largest class) is refused by name
  const big = join(dir, 'big.json');
  writeFileSync(big, '');
  truncateSync(big, 16777216);
  const large = evidenceCheckRun([big], { cwd: dir });
  expect(large.code).toBe(1);
  expect(own(large.text)).toEqual([`${big} is 16777216 bytes or more, over the largest file this program reads (16777215 bytes, an arena of array's largest class)`]);
  // after a named outcome nothing more is said: a later report is not read, and no report is not said missing
  const after = evidenceCheckRun([big, report, '--require-report'], { cwd: dir });
  expect(after.code).toBe(1);
  expect(after.text, 'only the outcome').toBe(`::error title=EVIDENCE CHECK::EVIDENCE CHECK: ${big} is 16777216 bytes or more, over the largest file this program reads (16777215 bytes, an arena of array's largest class)\n`);
  // a FATAL note over the bound is said once, as that bound
  const bigFatalDir = testInfo.outputPath('own-big-fatal');
  mkdirSync(join(bigFatalDir, 'flight-watchdog'), { recursive: true });
  writeFileSync(join(bigFatalDir, 'flight-watchdog', 'FATAL.txt'), '');
  truncateSync(join(bigFatalDir, 'flight-watchdog', 'FATAL.txt'), 16777216);
  const bigFatal = evidenceCheckRun([report], { cwd: bigFatalDir });
  expect(bigFatal.code).toBe(1);
  expect(bigFatal.text, 'only the outcome').toBe('::error title=EVIDENCE CHECK::EVIDENCE CHECK: flight-watchdog/FATAL.txt is 16777216 bytes or more, over the largest file this program reads (16777215 bytes, an arena of array\'s largest class)\n');
  // a current directory that is gone, when the summary is asked for (the JS's process.cwd() threw there only)
  for (const summary of [true, false]) {
    const gone = testInfo.outputPath(`own-gone-${summary}`);
    mkdirSync(gone, { recursive: true });
    const ran = await ended(testInfo, 'sh', ['-c', 'cd "$1" && rmdir "$1" && shift && exec "$0" "$@"', evidenceCheckBinary(), gone, report, ...(summary ? ['--summary', 'e2e-screenshots'] : [])], { env: { ...process.env, GITHUB_STEP_SUMMARY: '' } });
    expect(ran.status, `summary ${summary}`).toBe(1);
    if (summary) expect(ran.stdout, 'only the outcome').toBe("::error title=EVIDENCE CHECK::EVIDENCE CHECK: the current directory cannot be read (getcwd failed), so the summary's paths cannot be made relative to it\n");
    else expect(own(ran.stdout), 'no outcome without the summary').toEqual([]);
  }
});

test('the job-level check: a test that ended unexpectedly names a kernel ring or it is missing, a named error is repeated, no report is a failure', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const kept = testInfo.outputPath('flight-1-kernel.txt.gz');
  writeFileSync(kept, 'x');
  const reaching = testInfo.outputPath('flight-1-kernel.txt.gz.reach.json');
  writeFileSync(reaching, JSON.stringify({ redAt: 100, lastAt: 100.2, reaches: true }));
  const stale = testInfo.outputPath('stale.reach.json');
  writeFileSync(stale, JSON.stringify({ redAt: 100, lastAt: 40, reaches: false, why: 'the last event is 60.0 s before the red' }));
  const report = (status, message, attachments = []) => ({ suites: [{ specs: [{ title: 'a test', file: 'a.spec.js', tests: [{ expectedStatus: 'passed', results: [{ status, errors: message ? [{ message }] : [], attachments }] }] }] }] });
  expect(fieldsOf(testInfo, [report('failed', 'Error: EVIDENCE MISSING: kernel ring (not written)\n at x')])).toEqual(expect.arrayContaining(['kernel ring (not written) (test: a test)']));
  expect(fieldsOf(testInfo, [report('failed', 'Error: expected 1 to be 2')])[0], 'a plain failure with no record').toMatch(/^kernel ring \(test "a test" ended failed and left no record/);
  expect(fieldsOf(testInfo, [report('timedOut', 'Test timeout of 90000ms exceeded')])[0]).toMatch(/ended timedOut and left no record/);
  expect(fieldsOf(testInfo, [report('failed', 'x', [{ name: 'flight-kernel', path: kept }, { name: 'flight-kernel-reach', path: reaching }])]), 'a record named in the report').toEqual([]);
  expect(fieldsOf(testInfo, [report('failed', 'x', [{ name: 'flight-kernel', path: kept }, { name: 'flight-kernel-reach', path: stale }])])[0], 'a ring that ends before the red (a ring a fault stopped) is not a record of it').toMatch(/does not reach the red: the last event is 60.0 s before the red/);
  expect(fieldsOf(testInfo, [report('failed', 'x', [{ name: 'flight-kernel', path: kept }])])[0], 'a ring with no reach record').toMatch(/has no reach record/);
  expect(fieldsOf(testInfo, [report('failed', 'x', [{ name: 'flight-kernel', path: testInfo.outputPath('gone.gz') }])])[0], 'a record named but gone').toMatch(/left no record/);
  expect(fieldsOf(testInfo, [report('failed', 'x')], [{ source: 'the runner', file: kept, test: 'file > a test', reach: { reaches: true } }]), 'a record the runner wrote').toEqual([]);
  expect(fieldsOf(testInfo, [report('failed', 'x')], [{ source: 'the runner', file: kept, test: 'file > a test', reach: { reaches: false, why: 'stale' } }])[0], 'a record the runner wrote that stops before the red').toMatch(/does not reach the red: stale/);
  expect(fieldsOf(testInfo, [report('passed')])).toEqual([]);
  expect(fieldsOf(testInfo, [])).toEqual([]);
  expect(fieldsOf(testInfo, [], [], { requireReport: true })[0]).toMatch(/^report \(no Playwright JSON report/);
  expect(fieldsOf(testInfo, [{ errors: [{ message: 'Error: PREFLIGHT FAILED: watchdog: exited at start' }], suites: [] }])[0]).toMatch(/^watchdog: exited at start/);
  expect(fieldsOf(testInfo, [report('passed')], [], { fatal: ['watchdog: no heartbeat for 9000 ms'] })).toEqual(['watchdog: no heartbeat for 9000 ms']);
});

test('what a system call that waits for ever looks like: the table reads epoll, poll, ppoll and read, and tells a timeout from none', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const line = (nr, args) => `${nr} ${args.map((each) => `0x${each.toString(16)}`).join(' ')} 0x7ffd1000 0x7f0010`;
  const minusOne = 0xffffffffffffffffn;
  expect(parseBlocked(line(232, [3, 0x7ffd, 32, minusOne, 0, 0]))).toMatchObject({ name: 'epoll_wait', untimed: true, fd: 3 });
  expect(parseBlocked(line(232, [3, 0x7ffd, 32, 100, 0, 0]))).toMatchObject({ name: 'epoll_wait', untimed: false });
  expect(parseBlocked(line(281, [3, 0x7ffd, 32, 0xffffffff, 0, 0]))).toMatchObject({ name: 'epoll_pwait', untimed: true });
  expect(parseBlocked(line(7, [0x7ffd, 2, minusOne, 0, 0, 0]))).toMatchObject({ name: 'poll', untimed: true });
  expect(parseBlocked(line(7, [0x7ffd, 2, 1000, 0, 0, 0]))).toMatchObject({ name: 'poll', untimed: false });
  expect(parseBlocked(line(271, [0x7ffd, 2, 0, 0, 0, 0]))).toMatchObject({ name: 'ppoll', untimed: true });
  expect(parseBlocked(line(271, [0x7ffd, 2, 0x7ffe, 0, 0, 0]))).toMatchObject({ name: 'ppoll', untimed: false });
  expect(parseBlocked(line(0, [5, 0x7ffd, 4096, 0, 0, 0]))).toMatchObject({ name: 'read', untimed: true, fd: 5 });
  expect(parseBlocked(line(1, [6, 0x7ffd, 4096, 0, 0, 0]))).toMatchObject({ name: 'write', fd: 6 });
  expect(parseBlocked(line(202, [0x7ffc, 0x189, 0, 0, 0, 0xffffffff]))).toMatchObject({ name: 'futex', untimed: true });
  expect(parseBlocked(line(202, [0x7ffc, 0x89, 0, 0x7ffd, 0, 0xffffffff]))).toMatchObject({ name: 'futex', untimed: false });
  expect(parseBlocked(line(35, [0x7ffd, 0, 0, 0, 0, 0])), 'a sleep with a time is not a wait for ever').toBeNull();
  expect(parseBlocked('running')).toBeNull();
  expect(parseBlocked('-1 0x7ffd1000 0x7f0010')).toBeNull();
});

test('a main thread blocked in a call that is not a futex (a read on a pipe, a write to a full pipe): the watchdog names the call, the file and the other end', { tag: '@serial' }, async ({}, testInfo) => {
  desktopOnly(testInfo);
  await recorderOn();
  const out = testInfo.outputPath('blocked');
  // `cat` waits in read(0) on a pipe whose write end this process holds; `yes` in write(1) to a pipe nobody reads
  // real pipes (a named pipe is one, and node's own stdio pipes are socket pairs): this process holds each one open for reading and writing
  mkdirSync(out, { recursive: true });
  const emptyPipe = join(out, 'empty.fifo');
  const fullPipe = join(out, 'full.fifo');
  for (const fifo of [emptyPipe, fullPipe]) expect((await ended(testInfo, 'mkfifo', [fifo])).status).toBe(0);
  // clock: a fifo opened for reading and writing does not wait for its other end (open(2): O_RDWR on a FIFO is unspecified by POSIX and returns at once on Linux)
  const emptyHeld = openSync(emptyPipe, 'r+');
  // clock: the same: read and write, returns at once
  const fullHeld = openSync(fullPipe, 'r+');
  const reader = spawn('cat', [], { stdio: [emptyHeld, 'ignore', 'ignore'] });
  const writer = spawn('yes', [], { stdio: ['ignore', fullHeld, 'ignore'] });
  const watchdog = startWatchdog(process.env[INSTANCE_VARIABLE], process.env, out, 3000, '^(cat|yes)$');
  try {
    const reports = () => (existsSync(out) ? readdirSync(out).filter((name) => /^watchdog-\d+-\d+-\d+\.json$/.test(name)).flatMap((name) => { try { return [JSON.parse(readFileSync(join(out, name), 'utf8'))]; } catch (partial) { return []; } }) : []);
    // the watchdog's own event: a report written into the directory (quire#1445: a clock of 60 s ran out at load 14, the watchdog being slow to scan /proc); the test's budget ends a watchdog that never reports, saying what it had
    await untilEvent(testInfo, {
      ready: () => (reports().map((each) => each.blocked.name).sort().join() === 'read,write' ? true : undefined),
      // clock: the event source of the untilEvent around it: a file of the capture's directory changed
      subscribe: (wake) => { const watcher = watch(out, wake); return () => watcher.close(); },
      what: 'the watchdog wrote no report for both the read and the write of the blocked processes',
      describe: () => `reports ${JSON.stringify(reports().map((each) => each.blocked && each.blocked.name))}, files ${JSON.stringify(readdirSync(out))}`,
    });
    expect(reports().map((each) => each.blocked.name).sort()).toEqual(['read', 'write']);
    for (const report of reports()) {
      expect(report.blocked.untimed).toBe(true);
      // a named pipe is told by its path, an anonymous one by pipe:[inode]
      expect(report.target, `${report.blocked.name} waits on a pipe`).toMatch(report.blocked.name === 'read' ? /empty\.fifo$/ : /full\.fifo$/);
      expect(report.peers.map((peer) => peer.pid), 'the other end of the pipe is held by this process').toContain(process.pid);
      expect(report.reason).toMatch(/untimed wait \((read|write)\)/);
      expect(report.threads.length).toBeGreaterThan(0);
    }
  } finally { reader.kill('SIGKILL'); writer.kill('SIGKILL'); stopWatchdog(watchdog); closeSync(emptyHeld); closeSync(fullHeld); }
});

/** Runs a command as root (through sudo where this is not root). */
// clock: tee, mkdir, rmdir and date end by themselves at once and read what the call gives them; no process here may never answer
const asRootCommand = (command, args, input) => spawnSync(isRootUser ? command : 'sudo', isRootUser ? args : ['-n', command, ...args], { encoding: 'utf8', input });
const isRootUser = typeof process.getuid === 'function' && process.getuid() === 0;

test('a renderer killed by the kernel for want of memory: the OOM killer\'s choice is in the ring and its line in the kernel log of the crash capture', { tag: '@serial' }, async ({ browser, stallWatch }, testInfo) => {
  desktopOnly(testInfo);
  await recorderOn();
  test.setTimeout(testInfo.timeout + 120000);
  const unified = existsSync('/sys/fs/cgroup/cgroup.controllers');
  const base = unified ? '/sys/fs/cgroup' : '/sys/fs/cgroup/memory';
  const group = `${base}/quire-oom-${process.pid}`;
  const context = await browser.newContext();
  const hog = await context.newPage();
  await hog.setContent('<p>about to run out of memory</p>');
  const renderers = (await processes(browser)).filter((each) => each.type === 'renderer').map((each) => each.id);
  const victim = renderers.find((pid) => /RendererMain|renderer/.test(readFileSync(`/proc/${pid}/cmdline`, 'utf8')) && existsSync(`/proc/${pid}`));
  try {
    if (unified) asRootCommand('tee', [`${base}/cgroup.subtree_control`], '+memory');
    expect(asRootCommand('mkdir', [group]).status, 'a cgroup for the renderer').toBe(0);
    const resident = Number((/VmRSS:\s+(\d+) kB/.exec(readFileSync(`/proc/${victim}/status`, 'utf8')) || [0, 100000])[1]) * 1024;
    const limit = String(resident + 150 * 1024 * 1024);
    expect(asRootCommand('tee', [`${group}/${unified ? 'memory.max' : 'memory.limit_in_bytes'}`], limit).status).toBe(0);
    if (unified) asRootCommand('tee', [`${group}/memory.swap.max`], '0');
    expect(asRootCommand('tee', [`${group}/cgroup.procs`], String(victim)).status, 'the renderer joins it').toBe(0);
    hog.evaluate(() => { const held = []; for (let i = 0; i < 60; i += 1) held.push(new Uint8Array(20e6).fill(1)); return held.length; }).catch(() => {});
    await expect.poll(() => stallWatch.state.flight, { timeout: 0 }).toBeTruthy();
    await expect.poll(() => readdirSync(testInfo.outputDir).some((name) => /^crash-\d+\.json$/.test(name)), { timeout: 0 }).toBe(true);
    const seenOom = await ringHas(stallWatch.state.flight.kernel.file, { marked: new RegExp(`mark_victim.*pid=${victim}`), killed: new RegExp(`signal_generate: sig=9 .*pid=${victim} `) });
    expect(seenOom.marked, 'the OOM killer marked the renderer').not.toBeNull();
    expect(seenOom.killed, 'and the kill is in the ring').not.toBeNull();
    const body = JSON.parse(readFileSync(join(testInfo.outputDir, readdirSync(testInfo.outputDir).find((name) => /^crash-\d+\.json$/.test(name))), 'utf8'));
    expect(JSON.stringify(body.kernelLog), 'dmesg says it').toMatch(/Killed process|out of memory/i);
  } finally {
    await context.close().catch(() => {});
    asRootCommand('rmdir', [group]);
  }
});

test('a jump of the wall clock: the watchdog keeps the jump, against the monotonic clock the ring and the trace use', { tag: '@serial' }, async ({}, testInfo) => {
  desktopOnly(testInfo);
  await recorderOn();
  const set = (milliseconds) => asRootCommand('date', ['-s', `@${(milliseconds / 1000).toFixed(3)}`]);
  const wall = Date.now();
  const mono = performance.now();
  const out = process.env[OUT_VARIABLE];
  const jumps = () => readdirSync(out).filter((name) => /^clock-jumps-/.test(name)).flatMap((name) => JSON.parse(readFileSync(join(out, name), 'utf8')));
  expect(set(wall + 700).status, 'the clock can be set').toBe(0);
  // the clock is put back when the watchdog has kept the jump forward (its tick wrote it), not after a time
  await expect.poll(() => jumps().some((each) => each.jumpMs > 400 && each.jumpMs < 1000), { timeout: 0 }).toBe(true);
  expect(set(wall + (performance.now() - mono)).status).toBe(0);
  await expect.poll(() => { const seen = jumps().map((each) => each.jumpMs); return seen.some((jump) => jump > 400 && jump < 1000) && seen.some((jump) => jump < -400 && jump > -1000); }, { timeout: 0 }).toBe(true);
  // and the unit: a wall clock that moves 5 s while the monotonic one moves 100 ms
  const dog = new Watchdog({ root: process.pid, out: testInfo.outputPath('jumps') });
  dog.tick(0, 1000);
  dog.tick(100, 6100);
  expect(dog.clockJumps).toHaveLength(1);
  expect(dog.clockJumps[0].jumpMs).toBe(5000);
});

test('a network stall (a fetch to a server that never answers, the page free): the request is in the capture and in Chrome\'s trace, with its age', { tag: '@serial' }, async ({ page, browser }, testInfo) => {
  desktopOnly(testInfo);
  await recorderOn();
  test.setTimeout(testInfo.timeout + CAPTURE_MOST_MS);
  const held = new Set();
  // the page itself is answered; the one request under test never is
  const server = createServer((request, response) => { if (request.url === '/') { response.setHeader('content-type', 'text/html'); response.end('<p>waiting</p>'); } });
  server.on('connection', (socket) => held.add(socket));
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  try {
    const url = `http://127.0.0.1:${server.address().port}/never-answered`;
    await page.goto(`http://127.0.0.1:${server.address().port}/`);
    const armed = await arm(page);
    await page.evaluate((target) => { fetch(target, { mode: 'no-cors' }).catch(() => {}); }, url);
    // the request is in flight for 2 s (the age the capture is to say): the history, which is the page's own, says when it is
    await expect.poll(() => armed.history.snapshot().inFlight.some((each) => each.url === url && each.ageMs >= 2000), { timeout: 0 }).toBe(true);
    const found = await capture(page, armed, 'induced: a fetch nobody answers', browser);
    expect(found.evaluate.answered, 'the page is free').toBe(true);
    expect(found.history.inFlight.some((each) => each.url === url && each.ageMs >= 2000)).toBe(true);
    const kept = await keepBoth(browser, (name) => testInfo.outputPath(`net-${name}`), process.env, true);
    expect(kept.browserTrace.pendingRequests.some((each) => each.url === url && each.ageMs >= 2000), JSON.stringify(kept.browserTrace.pendingRequests)).toBe(true);
  } finally {
    // the request in flight ends with the page's document, before the server's sockets go
    await page.goto('about:blank').catch(() => {});
    for (const socket of held) socket.destroy();
    server.close();
  }
});

test('a page that is slow, not frozen (quire#600): the long task, the page\'s attempts and the runner\'s load are in the capture, and the task is in Chrome\'s trace', { tag: '@serial' }, async ({ page, browser, stallWatch }, testInfo) => {
  desktopOnly(testInfo);
  await recorderOn();
  test.setTimeout(testInfo.timeout + CAPTURE_MOST_MS);
  await page.setContent('<button id="go">go</button>');
  const armed = await arm(page);
  // 1.5 s of script on the main thread, as a heavy layout is
  // clock: a long task the page runs itself, 1.5 s, which ends by itself: the page is the test's subject
  await page.evaluate(() => new Promise((resolve) => setTimeout(() => { const start = performance.now(); while (performance.now() - start < 1500) { /* a long task */ } resolve(1); }, 0)));
  // the page's observer has the long task (it is delivered after the task, not with it)
  await expect.poll(() => page.evaluate(() => (globalThis.__quireStall || []).some((each) => each.ms >= 1000)), { timeout: 0 }).toBe(true);
  const found = await capture(page, armed, 'induced: a slow page', browser);
  expect(found.evaluate.answered).toBe(true);
  // the page's tasks are taken by whichever session harvests first (the test's own, here, and the watch's probe every 2 s): between them they hold the task
  expect(Array.isArray(found.pageTiming.longTasks) && Array.isArray(found.pageTiming.attempts), 'the capture has the fields').toBe(true);
  const watched = await stallWatch.evidence();
  const tasks = [...found.pageTiming.longTasks, ...watched.pageTiming.flatMap((each) => each.longTasks)];
  expect(tasks.some((each) => each.ms >= 1000), JSON.stringify(tasks).slice(0, 300)).toBe(true);
  expect(found.runnerLoad.summary.reading, 'the runner\'s load over the last minute').toMatch(/CPU pressure/);
  const kept = await keepBoth(browser, (name) => testInfo.outputPath(`slow-${name}`), process.env, true);
  const trace = JSON.parse(gunzipSync(readFileSync(kept.browserTrace.file)).toString());
  expect((trace.traceEvents || trace).some((event) => event.dur >= 1000000 && /FunctionCall|EvaluateScript|RunTask|TimerFire/.test(event.name)), 'a task of a second or more in Chrome\'s trace').toBe(true);
});

test('a banner or a toast over a control (quire#556): what is on the page, with the box of each overlay, and what Playwright says intercepted the click', async ({ page }, testInfo) => {
  desktopOnly(testInfo);
  await page.setContent('<style>.banner { position: fixed; top: 0; left: 0; width: 300px; height: 60px; background: #fdd; z-index: 5 } #menu { position: absolute; top: 10px; left: 10px }</style><div class="banner" role="alert" id="error-banner">Could not read the chapter</div><button id="menu">More options</button>');
  const clicked = await page.click('#menu', { timeout: 1500 }).then(() => 'clicked', (error) => String(error.message)); // clock: the click of a test of an overlay that intercepts it: how long a click waits is the subject
  expect(clicked).toMatch(/intercepts pointer events/);
  expect(clicked).toMatch(/error-banner/);
  const state = await pageState(page);
  const banner = state.overlays.find((each) => each.element.includes('error-banner'));
  expect(banner.box).toEqual([0, 0, 300, 60]);
  expect(banner.text).toBe('Could not read the chapter');
  expect(state.alerts[0]).toContain('Could not read the chapter');
});

test('a page that answers nothing (quire#1523): the last frame it drew, as its screenshot was before', async ({ page, context }, testInfo) => {
  desktopOnly(testInfo);
  // the page that compares the two pictures: the busy one cannot
  const idle = await context.newPage();
  await page.setContent(GREEN_PAGE);
  const before = { screen: await page.screenshot({ animations: 'disabled' }) };
  await page.evaluate(ENDLESS_ANSWERS);
  expect(await pageDom(page), 'the page answers nothing').toMatch(/^not available: no answer within/);
  const frame = await lastFrame(page);
  expect(frame, 'a frame of a page that answers nothing').not.toBeNull();
  expect(await pixelDiff(idle, before, { screen: frame })).toMatchObject({ count: 0, list: [] });
  await page.close();
  expect(await lastFrame(page), 'a closed page has none').toBeNull();
});

test('two screens that differ by a pixel (quire#546): where it is, both colours and the elements there', async ({ page }, testInfo) => {
  desktopOnly(testInfo);
  await page.setContent('<style>body { margin: 0; background: #fff } #dot { position: absolute; left: 300px; top: 200px; width: 1px; height: 1px; background: #000; display: none }</style><div id="dot"></div>');
  const before = { screen: await page.screenshot({ animations: 'disabled' }) };
  await page.evaluate(() => { document.getElementById('dot').style.display = 'block'; });
  const after = { screen: await page.screenshot({ animations: 'disabled' }) };
  const found = await pixelDiff(page, before, after);
  expect(found.count).toBe(1);
  expect(found.list[0]).toMatchObject({ x: 300, y: 200, before: [255, 255, 255], after: [0, 0, 0] });
  expect(found.dom[0].stack.join(' ')).toContain('div#dot');
});

test('what the recorder costs: the job\'s own measurement of a loop of page cycles with the rings on against off, made before the first test, and the numbers in the log', { tag: '@serial' }, async ({}, testInfo) => {
  desktopOnly(testInfo);
  await recorderOn();
  // The measurement needs the kernel ring off, which only the preflight can do: it pauses the ring before any worker records, and no capture ever
  // stops the ring (ring snapshot). This test reads what it wrote and holds the ratio.
  const file = join(process.env[OUT_VARIABLE], COST_FILE);
  expect(existsSync(file), `${file} is written by the preflight's measurement (QUIRE_NO_COST skips it)`).toBe(true);
  const measured = JSON.parse(readFileSync(file, 'utf8'));
  console.error(`[cost] ${measured.cycles} page cycles: x${measured.ratio.toFixed(2)} with both rings on against off; rounds off ${measured.off.map(Math.round)}, on ${measured.on.map(Math.round)}`);
  expect(measured.ratio, 'both rings together stay under 75% extra on a loop of nothing but IPC').toBeLessThan(1.75);
});

test('what the runner can do that bears on the classes the record cannot see is read each run and a change is a notice', { tag: '@serial' }, async ({}, testInfo) => {
  desktopOnly(testInfo);
  const no = async () => ({ ok: false, stdout: '', stderr: 'No supported events found.' });
  const yes = async () => ({ ok: true, stdout: ' 1,000 cycles', stderr: '' });
  const unchanged = await capabilities({ run: no, fetchHead: async () => 404, version: '149.0.7827.55' });
  expect(unchanged.counters.available).toBe(false);
  expect(unchanged.notice).toEqual([]);
  expect(unchanged.symbols.map((each) => each.status)).toEqual([404, 404, 404]);
  expect(unchanged.rr, 'rr is not installed: said so').toMatchObject({ installed: false, record: { works: false } });
  const changed = await capabilities({ run: yes, fetchHead: async (url) => (url.endsWith('symbols.zip') ? 200 : 404), version: '149.0.7827.55' });
  expect(changed.notice.join('\n')).toMatch(/rr may now work/);
  expect(changed.notice.join('\n')).toMatch(/a symbol file now exists/);
  expect(changed.notice.join('\n')).toMatch(/rr record works on this runner/);
  // rr is asked itself: installed, and refusing on the CPU as it did on the runner (2026-10-20), is read and written down without a notice
  const asked = [];
  const refusing = async (command, args, env) => {
    asked.push([command, ...args, env && env._RR_TRACE_DIR]);
    if (command === 'rr' && args[0] === 'record') return { ok: false, stdout: '', stderr: 'rr: Unhandled CPU model: Intel CPU type 0xc06f0 unknown' };
    if (command === 'rr') return { ok: true, stdout: 'rr version 5.7.0\n', stderr: '' };
    return { ok: false, stdout: '', stderr: 'No supported events found.' };
  };
  const refused = await capabilities({ run: refusing, fetchHead: async () => 404, version: '149.0.7827.55', traceDirectory: '/trace-here' });
  expect(refused.rr).toMatchObject({ installed: true, version: 'rr version 5.7.0', record: { works: false } });
  expect(refused.rr.record.text).toMatch(/Intel CPU type 0xc06f0 unknown/);
  expect(refused.notice).toEqual([]);
  expect(asked, 'rr is run, and records into the directory it was given').toContainEqual(['rr', 'record', 'true', '/trace-here']);
  // and this run's own reading, written by the preflight
  const written = process.env[OUT_VARIABLE] && join(process.env[OUT_VARIABLE], 'capabilities.json');
  expect(written && existsSync(written), 'the preflight wrote capabilities.json').toBe(true);
  const reading = JSON.parse(readFileSync(written, 'utf8'));
  console.error(`[capabilities] perf cycles available: ${reading.counters.available}; rr: ${JSON.stringify(reading.rr)}; symbols: ${JSON.stringify(reading.symbols)}`);
  expect(reading.counters).toHaveProperty('available');
  expect(reading.rr, 'the preflight asked rr itself').toHaveProperty('installed');
  expect(reading.rr.record, 'and said what its recording did').toHaveProperty('works');
});

// A watchdog blocked in the kernel (state D) is told apart from one that is quiet (keyword: blocked watchdog, quire#972; the outer monitor ended a run on
// beats 6052, 7744 and 9580 ms old, the watchdog in `tracing_check_open_get_tr`, `submit_bio_wait` and `folio_wait_bit_common`).
test('the limit of a silent heartbeat is longer for a watchdog in state D and the same for every other state (quire#972)', async () => {
  const limits = { staleMs: 6000, blockedStaleMs: 30000 };
  expect(heartbeatLimitMs({ watchdogState: 'D', ...limits }), 'blocked in the kernel').toBe(30000);
  for (const state of ['S', 'R', 'T', 't', 'Z', null]) expect(heartbeatLimitMs({ watchdogState: state, ...limits }), `state ${state}`).toBe(6000);
  expect(heartbeatLimitMs({ watchdogState: 'D', staleMs: 6000, blockedStaleMs: 1000 }), 'a blocked limit below the plain one never shortens it').toBe(6000);
  for (const age of [6052, 7744, 9580]) {
    expect(age > heartbeatLimitMs({ watchdogState: 'D', ...limits }), `blocked, beat ${age} ms old: not ended`).toBe(false);
    expect(age > heartbeatLimitMs({ watchdogState: 'S', ...limits }), `asleep, beat ${age} ms old: ended`).toBe(true);
  }
  expect(30001 > heartbeatLimitMs({ watchdogState: 'D', ...limits }), 'blocked past the longer limit: ended').toBe(true);
});

test('the monitor lateness comes off a beat age before the limit of a watchdog in state D is applied (quire#908 with quire#972)', async () => {
  const limits = { staleMs: 6000, blockedStaleMs: 30000 };
  const quiet = (beatAgeMs, monitorLateMs, watchdogState) => heartbeatQuiet({ beatAgeMs, monitorLateMs, staleMs: heartbeatLimitMs({ watchdogState, ...limits }) });
  expect(quiet(7846, 7900, 'S'), 'the machine stopped: not quiet').toBe(false);
  expect(quiet(9580, 0, 'D'), 'blocked in the kernel, 9580 ms: not quiet').toBe(false);
  expect(quiet(9580, 0, 'S'), 'asleep, 9580 ms: quiet').toBe(true);
  expect(quiet(40000, 7900, 'D'), 'blocked past the longer limit, less the lateness: quiet').toBe(true);
  expect(quiet(37000, 7900, 'D'), 'blocked, the lateness takes it under the longer limit: not quiet').toBe(false);
});

test('the state of a process is read from its stat file, a name with brackets and spaces included (quire#972)', async ({}, testInfo) => {
  const proc = testInfo.outputPath('proc');
  mkdirSync(join(proc, '4242'), { recursive: true });
  writeFileSync(join(proc, '4242', 'stat'), '4242 (node (a b) c) D 1 4242 4242 0 -1\n');
  expect(processState(4242, proc)).toBe('D');
  expect(processState(4243, proc), 'a process that is gone').toBeNull();
  expect(processState(process.pid)).toMatch(/^[RS]$/);
  const sleeper = spawn('sleep', ['30']);
  try {
    process.kill(sleeper.pid, 'SIGSTOP');
    // kill returns when the signal is queued; the stop happens when the kernel next schedules the process, so on a loaded runner the first read is still R
    await expect.poll(() => processState(sleeper.pid), { message: 'a stopped process is T, not D', timeout: 0 }).toBe('T');
  } finally { sleeper.kill('SIGKILL'); }
});

// The monitor itself, in a process of its own (it ends the run with process.exit): the heartbeat file is written once and never again, the watchdog's
// state is the one given, and the limits are shortened as the real-path tests shorten them.
async function monitorOn(testInfo, name, state, { pid = 4242, blockedStaleMs = 6000 } = {}) {
  const out = testInfo.outputPath(name);
  mkdirSync(out, { recursive: true });
  // the monitor reads `heartbeat-<its own pid>-*`, so the process that runs it writes the one beat, and writes it once
  const script = `
    import { writeFileSync } from 'node:fs';
    import { startMonitor } from ${JSON.stringify(new URL('./preflight.js', import.meta.url).href)};
    writeFileSync(${JSON.stringify(out)} + '/heartbeat-' + process.pid + '-1.json', JSON.stringify({ at: Date.now(), pid: ${pid}, scans: 1, ring: { on: '1', written: 5 } }));
    startMonitor({ watchdog: { exited: null, child: { pid: ${pid} } }, kernel: { instance: 'x' }, out: ${JSON.stringify(out)} },
      { QUIRE_FLIGHT_BEAT_STALE_MS: '1000', QUIRE_FLIGHT_BLOCKED_STALE_MS: '${blockedStaleMs}', QUIRE_FLIGHT_RING_QUIET_MS: '600000' }, ${state === undefined ? '' : `() => ${JSON.stringify(state)}`});
    // clock: the child stays alive for at most 20 s so that a monitor that never ends the run leaves no process behind; the test waits for its exit (ended), not for this time
    setTimeout(() => {}, 20000);`;
  // the exit is the event: the monitor ends the run by itself (process.exit), and the test's own budget is the only limit
  const answer = await ended(testInfo, process.execPath, ['--input-type=module', '-e', script], { cwd: process.cwd() });
  const text = answer.stdout + answer.stderr;
  // the monitor's own measure of the silence (how old the one beat was when it ended the run), not the time the child took to start and run
  const silentMs = Number(/no heartbeat for (\d+) ms/.exec(text)?.[1]);
  return { code: answer.status, text, silentMs };
}

test('the monitor lets a watchdog blocked in the kernel stay silent past the plain limit and still ends the run past the longer one (quire#972)', async ({}, testInfo) => {
  const blocked = await monitorOn(testInfo, 'blocked', 'D');
  expect(blocked.code, 'ended with a failure').toBe(1);
  expect(blocked.text).toMatch(/EVIDENCE MISSING: watchdog: no heartbeat for \d+ ms \(the watchdog's state: D\)/);
  expect(blocked.silentMs, 'not at the plain limit (1 s, the monitor looks every 2 s): at the longer one (6 s)').toBeGreaterThanOrEqual(6000);
  const quiet = await monitorOn(testInfo, 'quiet', 'S');
  expect(quiet.code).toBe(1);
  expect(quiet.text).toMatch(/no heartbeat for \d+ ms \(the watchdog's state: S\)/);
  expect(quiet.silentMs, 'asleep and quiet: the plain limit (1 s) is passed').toBeGreaterThanOrEqual(1000);
});

/**
 * The monitor over checks the test makes one by one (keyword: woken watchdog, quire#1585), with the real limits (6 s, and 30 s in state D): the interval and the
 * clock of its process are the test's (node:test's mock timers), so a check is a tick of 2 s and no time is waited. `checks` is, for each, the watchdog's `state`
 * then and whether it wrote a `beat` just before; `env` is the monitor's whole environment, which names no ring of this run; `after` is what the process does once the checks are
 * made, with its one-off timers the test's too, and `processEnv` is added to its own environment. Answers the exit status, the text and the number of the check that ended the run (null when none did).
 */
async function monitorChecks(testInfo, name, checks, env = {}, { after = '', processEnv = {} } = {}) {
  const out = testInfo.outputPath(name);
  mkdirSync(out, { recursive: true });
  const script = `
    import { mock } from 'node:test';
    import { writeFileSync } from 'node:fs';
    import { startMonitor } from ${JSON.stringify(new URL('./preflight.js', import.meta.url).href)};
    mock.timers.enable({ apis: ${JSON.stringify(['setInterval', 'Date', ...(after ? ['setTimeout'] : [])])}, now: 1800000000000 });
    let state = 'S';
    const beat = () => writeFileSync(${JSON.stringify(out)} + '/heartbeat-' + process.pid + '-1.json', JSON.stringify({ at: Date.now(), pid: process.pid, scans: 1, ring: { on: '1', written: Date.now() } }));
    beat();
    startMonitor({ watchdog: { exited: null, child: { pid: process.pid } }, kernel: { instance: 'x' }, out: ${JSON.stringify(out)} }, ${JSON.stringify(env)}, () => state);
    for (const [at, check] of ${JSON.stringify(checks)}.entries()) {
      if (check.beat) beat();
      state = check.state;
      console.error('check ' + (at + 1));
      mock.timers.tick(2000);
    }
    ${after}`;
  const answer = await ended(testInfo, process.execPath, ['--input-type=module', '-e', script], { cwd: process.cwd(), env: { ...process.env, ...processEnv } });
  const lines = answer.stderr.split('\n');
  const verdict = lines.findIndex((line) => line.includes('EVIDENCE MISSING'));
  const endedAt = verdict < 0 ? null : Number(/\d+/.exec(lines.slice(0, verdict).findLast((line) => /^check \d+$/.test(line)))[0]);
  return { code: answer.status, text: answer.stderr, endedAt, out };
}

// Run 52418355591 (quire#1585): the watchdog was blocked for 17.9 s, woke, and the monitor's check came before its first beat: state R, the plain limit, the run ended.
test('a watchdog woke from a block between two checks of the monitor: it is judged on the beat it writes after, and one that writes none is ended at the next check (quire#1585)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const times = (count, check) => Array.from({ length: count }, () => check);
  const blocked = times(8, { state: 'D' }); // the beat is 2 to 16 s old at these checks
  const woken = await monitorChecks(testInfo, 'woken', [...blocked, { state: 'R' }, { state: 'S', beat: true }, { state: 'S', beat: true }]);
  expect(woken.text, 'it woke, and its beat came before the next check').not.toMatch(/EVIDENCE MISSING/);
  expect(woken.code, woken.text).toBe(0);
  const again = await monitorChecks(testInfo, 'blocked-again', [...blocked, { state: 'R' }, { state: 'D' }, { state: 'R' }, { state: 'S', beat: true }]);
  expect(again.text, 'it woke, was blocked again before it could write, and woke').not.toMatch(/EVIDENCE MISSING/);
  expect(again.code, again.text).toBe(0);
  const silent = await monitorChecks(testInfo, 'woken-silent', [...blocked, ...times(4, { state: 'R' })]);
  expect(silent.code, silent.text).toBe(1);
  expect(silent.endedAt, 'awake at check 9 and still the same old beat at check 10').toBe(10);
  const stopped = await monitorChecks(testInfo, 'stopped', times(8, { state: 'T' }));
  expect(stopped.code, stopped.text).toBe(1);
  expect(stopped.endedAt, 'never blocked: over 6 s old at check 4, the same beat at check 5').toBe(5);
  expect(stopped.text).toMatch(/EVIDENCE MISSING: watchdog: no heartbeat for 10000 ms \(the watchdog's state: T\)/);
  const long = await monitorChecks(testInfo, 'blocked-long', times(18, { state: 'D' }));
  expect(long.code, long.text).toBe(1);
  expect(long.endedAt, 'blocked for more than 30 s').toBe(16);
});

test('the monitor says of a watchdog with an old beat how old it is, its state and where it is in the kernel, and keeps the ring before it ends the run (quire#1585)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  // a ring of plain files: the swap writes 1 over the first byte of `snapshot`, so what is read back says it was made
  const instance = testInfo.outputPath('ring');
  mkdirSync(instance, { recursive: true });
  writeFileSync(join(instance, 'trace_clock'), 'local [mono]\n');
  writeFileSync(join(instance, 'snapshot'), '0 the ring\n');
  const run = await monitorChecks(testInfo, 'said', Array.from({ length: 5 }, () => ({ state: 'T' })), { QUIRE_FLIGHT_INSTANCE: instance });
  expect(run.code, run.text).toBe(1);
  expect(run.text, 'a beat 6 s old is not over the limit').not.toMatch(/\[monitor\] check 3:/);
  expect(run.text).toMatch(/\[monitor\] check 4: the last beat is 8000 ms old, the monitor 0 ms late, the watchdog \d+ in state T\n/);
  expect(run.text).toMatch(/\[monitor\] check 5: the last beat is 10000 ms old, the monitor 0 ms late, the watchdog \d+ in state T\n/);
  for (const check of [4, 5]) expect(run.text, 'every reading is said before the exit').toMatch(new RegExp(`\\[monitor\\] check ${check}: the watchdog \\d+ read as root: \\{"state":"[RSD]","wchan":"[^"]*","syscall":"[^"]+","stack":"`));
  expect(gunzipSync(readFileSync(join(run.out, 'fatal-kernel.txt.gz'))).toString('utf8'), 'the snapshot taken for the end').toMatch(/^1 the ring$/m);
  expect(readFileSync(join(run.out, 'FATAL.txt'), 'utf8')).toMatch(/^EVIDENCE MISSING: watchdog: no heartbeat for 10000 ms/);
});

// The ring's snapshot opens tracefs and writes to the output disk, which are what blocks a watchdog: the end of the run cannot hang on it. The ring's `snapshot` is a FIFO
// nobody reads, so the capture's open(2) never returns; once its process is there the test passes two minutes of the monitor's clock, and nothing else.
for (const [who, processEnv] of [['through sudo', { QUIRE_FLIGHT_VIA_SUDO: '1' }], ['as this user', { QUIRE_FLIGHT_VIA_SUDO: '' }]]) {
  test(`a snapshot of the ring that never answers does not hold the end of the run, ${who} (quire#1585)`, async ({}, testInfo) => {
    desktopOnly(testInfo);
    const instance = testInfo.outputPath('ring');
    const snapshot = join(instance, 'snapshot');
    mkdirSync(instance, { recursive: true });
    expect((await ended(testInfo, 'mkfifo', [snapshot])).status).toBe(0);
    const after = `
      const { readdirSync, readFileSync } = await import('node:fs');
      const capturing = () => readdirSync('/proc').some((entry) => {
        if (!/^[0-9]+$/.test(entry) || Number(entry) === process.pid) return false;
        try { const line = readFileSync('/proc/' + entry + '/cmdline', 'utf8'); return line.includes('flight-tracefs.js\\0snapshot\\0') && line.includes(${JSON.stringify(instance)}); } catch (gone) { return false; }
      });
      while (!capturing()) await new Promise((next) => setImmediate(next));
      mock.timers.tick(120000);
      await new Promise((next) => setImmediate(next));
      console.error('two minutes after the verdict the run has not ended');
      process.exit(3);`;
    try {
      const run = await monitorChecks(testInfo, 'held', Array.from({ length: 16 }, () => ({ state: 'D' })), { QUIRE_FLIGHT_INSTANCE: instance }, { after, processEnv });
      expect(run.text).toMatch(/EVIDENCE MISSING: watchdog: no heartbeat for 32000 ms \(the watchdog's state: D\)/);
      expect(run.code, run.text).toBe(1);
      expect(run.text).toMatch(/\[monitor\] snapshot not had after \d+ ms\n/);
    } finally {
      // the capture's process outlives the run it was made in: one that waits in open(2) is let go, one that has not come there yet finds no file
      // clock: a fifo opened for reading and writing does not wait for its other end (open(2): unspecified by POSIX, returns at once on Linux)
      const reader = openSync(snapshot, 'r+');
      unlinkSync(snapshot);
      closeSync(reader);
    }
  });
}

test('where a process is in the kernel is read from its /proc files, and a file that cannot be read says why (quire#1585)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const proc = testInfo.outputPath('proc');
  mkdirSync(join(proc, '4242'), { recursive: true });
  writeFileSync(join(proc, '4242', 'stat'), '4242 (node (a b) c) D 1 4242 4242 0 -1\n');
  writeFileSync(join(proc, '4242', 'wchan'), 'folio_wait_bit_common');
  writeFileSync(join(proc, '4242', 'syscall'), '82 0x7ffe 0x7fff\n');
  expect(readblock({ pid: 4242, proc })).toEqual({ state: 'D', wchan: 'folio_wait_bit_common', syscall: '82 0x7ffe 0x7fff', stack: 'not available: ENOENT' });
});

// The same with a real process in state D, read from /proc by the monitor itself (no injected state): a vfork parent whose child waits on a FIFO (blocked-process.js).
test('a real process in state D, silent past the plain limit, is let live to the longer one; with the old single limit the same process ends the run (quire#972)', async ({}, testInfo) => {
  const blocked = await startBlockedProcess();
  try {
    expect(processState(blocked.pid), 'really in D, read from /proc').toBe('D');
    const longer = await monitorOn(testInfo, 'real-blocked', undefined, { pid: blocked.pid, blockedStaleMs: 6000 });
    expect(longer.text).toMatch(/no heartbeat for \d+ ms \(the watchdog's state: D\)/);
    expect(longer.silentMs, 'past the plain limit (1 s, looks every 2 s), ended only at the longer one (6 s)').toBeGreaterThanOrEqual(6000);
    // the class occurring: the old single limit (the blocked limit no longer than the plain one) ends the same process at the plain limit
    const old = await monitorOn(testInfo, 'real-blocked-old-limit', undefined, { pid: blocked.pid, blockedStaleMs: 1000 });
    expect(old.text).toMatch(/no heartbeat for \d+ ms \(the watchdog's state: D\)/);
    expect(old.silentMs, 'the old limit ends it at the plain limit: its own measure of the silence has passed 1 s').toBeGreaterThanOrEqual(1000);
  } finally { blocked.release(); }
  expect(processState(blocked.pid), 'released: gone or no longer D').not.toBe('D');
});

test('the monitor does not take a stop of the whole machine for a watchdog gone quiet (quire#908, run 40232296271: a beat 7846 ms old, the machine stopped 7965 ms)', async () => {
  expect(heartbeatQuiet({ beatAgeMs: 7846, monitorLateMs: 7900, staleMs: 6000 }), 'the monitor was as late as the beat is old').toBe(false);
  expect(heartbeatQuiet({ beatAgeMs: 7846, monitorLateMs: 0, staleMs: 6000 }), 'a watchdog quiet while the monitor was on time').toBe(true);
  expect(heartbeatQuiet({ beatAgeMs: 14000, monitorLateMs: 7900, staleMs: 6000 }), 'quiet for longer than the monitor was late').toBe(true);
});

test('a process that stops itself again after its first SIGCONT (a sudo that saw its command stopped) is continued until it runs (quire#908, run 40705566021: the nested run never closed)', async ({}, testInfo) => {
  // the stand-in stops itself the first time it is continued, as sudo does on seeing its command stopped; a second SIGCONT runs it
  const standIn = spawn(process.execPath, ['-e', "let again = true; process.on('SIGCONT', () => { if (again) { again = false; process.kill(process.pid, 'SIGSTOP'); } }); setInterval(() => {}, 1000); console.log('up');"], { stdio: ['ignore', 'pipe', 'ignore'] });
  try {
    await eventOf(testInfo, standIn.stdout, 'data', 'the stand-in said it was up');
    process.kill(standIn.pid, 'SIGSTOP');
    await expect.poll(() => processState(standIn.pid), { timeout: 0 }).toBe('T');
    // the first SIGCONT (the one the test used to send) leaves it stopped again; the helper sends more
    const left = await resumeUntilRunning([standIn.pid], { send: (pid) => process.kill(pid, 'SIGCONT'), everyMs: 200 });
    expect(left, 'continued until it runs').toEqual([]);
    expect(processState(standIn.pid)).not.toBe('T');
    // a process that is never continued is named, not waited for for ever
    process.kill(standIn.pid, 'SIGSTOP');
    await expect.poll(() => processState(standIn.pid), { timeout: 0 }).toBe('T');
    expect(await resumeUntilRunning([standIn.pid], { send: () => {}, rounds: 3, everyMs: 50 }), 'a process that stays stopped is named').toEqual([standIn.pid]);
  } finally { try { process.kill(standIn.pid, 'SIGCONT'); } catch (gone) { /* ended */ } standIn.kill('SIGKILL'); }
});

test('a futex wait older than the tail of the ring a watchdog report keeps is lost by the tail and found in the whole ring (quire#993, ring reach)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const { gzipSync } = await import('node:zlib');
  // 484203 events a second, as the outer watchdog's report of run 40705566021 had it: a wait 4 s before the end, then the noise of four busy workers
  const rate = 484203;
  const OLD_TAIL_LINES = 600000;
  const wait = '  chrome-headless-3289    [003] .....   100.000000: sys_futex(uaddr: 0x7ffe33dd6610, op: 0x189, val: 0, utime: 0, uaddr2: 0, val3: 0xffffffff)';
  // every CPU has taken events before the wait: the ring holds it only if it begins before it
  const lines = [0, 1, 2, 3].map((cpu) => `  libuv-worker-4372    [00${cpu}] .....   ${(99 + cpu / 100).toFixed(6)}: sys_futex -> 0x0`);
  lines.push(wait);
  const total = 4 * rate;
  for (let i = 1; i <= total; i++) lines.push(`  libuv-worker-4372    [00${i % 4}] .....   ${(100 + i / rate).toFixed(6)}: sys_futex -> 0x0`);
  const write = (name, kept) => { const file = testInfo.outputPath(name); writeFileSync(file, gzipSync(['# entries-in-buffer/entries-written: x/x   #P:4', ...kept].join('\n'))); return file; };
  const tail = await futexAnalysis(write('tail.txt.gz', lines.slice(-OLD_TAIL_LINES)), { address: '7ffe33dd6610', tid: 3289 });
  const whole = await futexAnalysis(write('whole.txt.gz', lines), { address: '7ffe33dd6610', tid: 3289 });
  const began = { notBefore: 99.5, notAfter: 100.2 }; // the scans before and after the wait's entry at 100.000000
  expect(tail.waiter.lastWait, 'the old tail of 600000 lines loses the wait').toBeNull();
  expect(ringReach({ ringStart: tail.ringStart, ringCompleteFrom: tail.ringCompleteFrom, waitBegan: began }), 'and says so: it begins after the wait').toBe('misses');
  expect(whole.waiter.lastWait, 'the whole ring has it').toMatchObject({ untimed: true, kind: 'wait' });
  expect(ringReach({ ringStart: whole.ringStart, ringCompleteFrom: whole.ringCompleteFrom, waitBegan: began })).toBe('reaches');
  expect(ringReach({ ringStart: null, ringCompleteFrom: null, waitBegan: began }), 'a ring of no events holds nothing').toBe('misses');
  expect(RING_LINES, 'a watchdog report keeps the whole ring, as the stall capture does').toBe(LINES_KEPT);
});

test('a ring that begins between the wait and the scan that saw it, or on one CPU only, proves nothing of the wait (quire#993, ring reach)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const { gzipSync } = await import('node:zlib');
  const call = 'sys_futex(uaddr: 0x7ffe33dd6610, op: 0x189, val: 0, utime: 0, uaddr2: 0, val3: 0xffffffff)';
  const read = async (name, rows) => {
    const file = testInfo.outputPath(`${name}.txt.gz`);
    writeFileSync(file, gzipSync(['# entries-in-buffer/entries-written: x/x   #P:4', ...rows.map(([cpu, at, text]) => `  ${text === call ? 'chrome-headless-3289' : 'libuv-worker-4372'}    [00${cpu}] .....   ${at.toFixed(6)}: ${text}`)].join('\n')));
    return futexAnalysis(file, { address: '7ffe33dd6610', tid: 3289 });
  };
  // the wait was entered at 95.0 on CPU 3, after the scan at 94.0 and before the scan at 96.0 that saw it blocked (the hold was measured from 96.0)
  const began = { notBefore: 94.0, notAfter: 96.0 };
  // the old rule (ringStart <= ringEnd - heldMs, the hold measured from the scan that saw it) said 'reaches' for both rings below, and the wait is in neither
  const heldMs = 4000;
  const old = (found) => found.ringStart <= found.ringEnd - heldMs / 1000;
  // 1. the ring begins at 95.5: after the wait (95.0), before the hold's measured start (96.0, ring end 100)
  const late = await read('late', [[1, 95.5, 'sys_futex -> 0x0'], [3, 95.6, 'sys_futex -> 0x0'], [3, 100.0, 'sys_futex -> 0x0']]);
  expect(old(late), 'the old rule asserts the wait of a ring that begins after it').toBe(true);
  expect(late.waiter.lastWait).toBeNull();
  expect(ringReach({ ringStart: late.ringStart, ringCompleteFrom: late.ringCompleteFrom, waitBegan: began }), 'now the ring may still miss it, and the file does not claim it holds it').not.toBe('reaches');
  // 2. CPU 1's buffer begins at 90.0 and CPU 3's, the waiter's, at 98.0 (it overwrote more): the merged text begins at 90.0, the wait on CPU 3 is gone
  const other = await read('other-cpu', [[1, 90.0, 'sys_futex -> 0x0'], [3, 98.0, 'sys_futex -> 0x0'], [3, 100.0, 'sys_futex -> 0x0']]);
  expect(old(other), 'the old rule asserts the wait of a ring whose waiter CPU begins after it').toBe(true);
  expect(other.waiter.lastWait).toBeNull();
  expect(other.ringStart).toBe(90.0);
  expect(other.ringCompleteFrom, 'every CPU is complete only from the latest first event').toBe(98.0);
  expect(ringReach({ ringStart: other.ringStart, ringCompleteFrom: other.ringCompleteFrom, waitBegan: began })).toBe('unknown');
  // 3. the ring holds the wait: every CPU begins before the scan that did not see the thread blocked
  const whole = await read('whole', [[1, 90.0, 'sys_futex -> 0x0'], [3, 91.0, 'sys_futex -> 0x0'], [3, 95.0, call], [3, 100.0, 'sys_futex -> 0x0']]);
  expect(whole.waiter.lastWait).toMatchObject({ untimed: true });
  expect(ringReach({ ringStart: whole.ringStart, ringCompleteFrom: whole.ringCompleteFrom, waitBegan: began })).toBe('reaches');
  // 4. no scan before: nothing bounds the wait from below, so a ring never reaches; a ring that begins after the scan that saw it misses
  expect(ringReach({ ringStart: 90.0, ringCompleteFrom: 91.0, waitBegan: { notBefore: null, notAfter: 96.0 } })).toBe('unknown');
  expect(ringReach({ ringStart: 96.5, ringCompleteFrom: 96.5, waitBegan: began })).toBe('misses');
});

test('a ring file of two captures whose later snapshot wrapped past a wait is not complete from it; one that overwrote nothing is, and a wait missing from it is a hole (quire#1137, ring reach)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const { gzipSync } = await import('node:zlib');
  const call = 'sys_futex(uaddr: 0x7ffd1209ede8, op: 0x189, val: 0, utime: 0, uaddr2: 0, val3: 0xffffffff)';
  const quiet = (cpu, at) => `  libuv-worker-4372    [00${cpu}] .....   ${at.toFixed(6)}: sys_futex -> 0x0`;
  // the file of run 45630690254, in miniature: the first capture's segment holds every CPU from 10.0; the next capture's snapshot is the live ring since the swap at 20.0, and the
  // buffers of CPUs 0, 1 and 3 wrapped (written 12, in the buffer 6: 6 overwritten), so they begin at 21.0, 22.0 and 21.5; the waiter entered its wait at 20.5 on CPU 1
  const member = (counts, rows) => gzipSync([`# entries-in-buffer/entries-written: ${counts}   #P:4`, '# the snapshot of the ring taken for this capture; clock: mono', ...rows].join('\n') + '\n');
  const first = member('4/4', [0, 1, 2, 3].map((cpu) => quiet(cpu, 10 + cpu / 10)));
  const read = async (name, counts, rows) => {
    const file = testInfo.outputPath(`${name}.txt.gz`);
    writeFileSync(file, Buffer.concat([first, member(counts, rows)]));
    return futexAnalysis(file, { address: '7ffd1209ede8', tid: 3289 });
  };
  const began = { notBefore: 20.2, notAfter: 20.9 }; // the hang asked at 20.2, the wait read at 20.9
  const wrappedRows = [quiet(2, 20.1), quiet(2, 20.3), quiet(0, 21.0), quiet(3, 21.5), quiet(1, 22.0), quiet(2, 23.0)];
  const wrapped = await read('wrapped', '6/12', wrappedRows);
  expect(wrapped.waiter.lastWait, 'the wait of CPU 1 is not in the file').toBeNull();
  // the reading of the test before #1137 (the first event of each CPU over the whole file, which the first segment gives all four of at 10.0 to 10.3)
  expect(ringReach({ ringStart: wrapped.ringStart, ringCompleteFrom: Math.max(...Object.values(wrapped.cpuStarts)), waitBegan: began }), 'the whole-file reading says the ring reaches the hang, and the spec then asserted the wait').toBe('reaches');
  expect(wrapped.segments.map((each) => each.overwritten), 'the first segment lost nothing and the last overwrote 6').toEqual([0, 6]);
  expect(wrapped.segments[1].cpuStarts, 'the first event of each CPU in the segment that wrapped').toEqual({ '002': 20.1, '000': 21.0, '003': 21.5, '001': 22.0 });
  expect(wrapped.ringCompleteFrom, 'the file is complete from the latest first event of the segment that wrapped').toBe(22.0);
  expect(ringReach({ ringStart: wrapped.ringStart, ringCompleteFrom: wrapped.ringCompleteFrom, waitBegan: began }), 'and says it does not know whether it holds the wait').toBe('unknown');
  // the same file with the buffers whole (6 written, 6 in the buffer) and the wait missing: nothing wrapped, so the missing wait is a hole (a ring paused for the capture): reaches, and the spec asserts the wait
  const paused = await read('paused', '6/6', wrappedRows);
  expect(paused.segments.map((each) => each.overwritten)).toEqual([0, 0]);
  expect(paused.waiter.lastWait).toBeNull();
  expect(ringReach({ ringStart: paused.ringStart, ringCompleteFrom: paused.ringCompleteFrom, waitBegan: began }), 'a ring that wrapped nowhere is complete: a wait missing from it is a hole').toBe('reaches');
  // the wait in a ring that wrapped on the other CPUs only (the waiter's CPU 2 begins at 20.1): the ring is complete from the latest first event, and holds the wait
  const found = await read('found', '6/12', [quiet(2, 20.1), `  chrome-headless-3289    [002] .....   20.500000: ${call}`, quiet(0, 21.0), quiet(3, 21.5), quiet(1, 22.0), quiet(2, 23.0)]);
  expect(found.waiter.lastWait).toMatchObject({ untimed: true, kind: 'wait' });
  expect(found.onAddress.events).toBe(1);
  // a file with no segment line and no count (the stand-in rings above) is one segment whose count is not a number: the first event of each CPU decides, as it did
  const plain = testInfo.outputPath('plain.txt.gz');
  writeFileSync(plain, gzipSync(['# entries-in-buffer/entries-written: x/x   #P:4', quiet(1, 90.0), quiet(3, 98.0), quiet(3, 100.0)].join('\n')));
  const unnumbered = await futexAnalysis(plain, { address: '7ffd1209ede8', tid: 3289 });
  expect(unnumbered.segments).toEqual([{ entries: null, written: null, overwritten: null, cpuStarts: { '001': 90.0, '003': 98.0 }, completeFrom: 98.0 }]);
  expect(unnumbered.ringCompleteFrom).toBe(98.0);
});

test('the segment that wrapped past a wait is not the last one: a later capture begins a quiet segment and the wait is still said to be lost to the wrap (quire#1294)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const { gzipSync } = await import('node:zlib');
  const quiet = (cpu, at) => `  libuv-worker-4372    [00${cpu}] .....   ${at.toFixed(6)}: sys_futex -> 0x0`;
  const member = (counts, rows) => gzipSync([`# entries-in-buffer/entries-written: ${counts}   #P:4`, '# the snapshot of the ring taken for this capture; clock: mono', ...rows].join('\n') + '\n');
  // the file of run 47322200262 in miniature: the first capture's swap at 20.0 begins a segment whose buffers wrapped (12 written, 6 in the buffer: they begin at 20.1 to 22.5, the last after the
  // hang asked at 20.2), and the next capture's swap at 30.0 begins the last segment, which lost nothing
  const wrapped = member('6/12', [quiet(2, 20.1), quiet(0, 21.5), quiet(3, 22.0), quiet(1, 22.5), quiet(2, 23.0), quiet(0, 24.0)]);
  const last = member('4/4', [0, 1, 2, 3].map((cpu) => quiet(cpu, 30 + cpu / 10)));
  const file = testInfo.outputPath('two-segments.txt.gz');
  writeFileSync(file, Buffer.concat([wrapped, last]));
  const history = await futexAnalysis(file, { address: '7ffd1209ede8', tid: 3289 });
  expect(history.segments.map((each) => each.overwritten), 'the segment of the wait overwrote 6 and the last 0').toEqual([6, 0]);
  expect(history.waiter.lastWait, 'the wait is not in the file').toBeNull();
  expect(ringReach({ ringStart: history.ringStart, ringCompleteFrom: history.ringCompleteFrom, waitBegan: { notBefore: 20.2, notAfter: 20.9 } }), 'the file does not say it holds the wait').toBe('unknown');
  expect(history.segments[history.segments.length - 1].overwritten, 'the check of the test before #1294, on the last segment, finds nothing').toBe(0);
  expect(wrappedPast(history.segments, 20.2), 'the segment that holds the wait wrapped past it').toBe(true);
  expect(wrappedPast([{ overwritten: 0, completeFrom: null }, { overwritten: 0, completeFrom: null }], 20.2), 'a ring that lost nothing wrapped past nothing').toBe(false);
  expect(wrappedPast([{ overwritten: 6, completeFrom: 19.0 }], 20.2), 'a segment that began again before the hang does not hide it').toBe(false);
});

test('a ring wrapped between the wait and the snapshot is no hole in the capture; one that lost nothing, with the wait missing, is (quire#1140, ring wrapped)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const { gzipSync } = await import('node:zlib');
  const quiet = (cpu, at) => `  libuv-worker-4372    [00${cpu}] .....   ${at.toFixed(6)}: sys_futex -> 0x0`;
  const rows = [quiet(2, 20.1), quiet(0, 21.0), quiet(3, 21.5), quiet(1, 22.0), quiet(2, 23.0)];
  const read = async (name, counts) => {
    const file = testInfo.outputPath(`${name}.txt.gz`);
    writeFileSync(file, gzipSync([`# entries-in-buffer/entries-written: ${counts}   #P:4`, '# the snapshot of the ring taken for this capture; clock: mono', ...rows].join('\n') + '\n'));
    return futexAnalysis(file, { address: '7ffd1209ede8', tid: 3289 });
  };
  const captureOf = (ring) => ({ futex: [{ pid: 3289, memory: { bytes: '00' }, ring }] });
  // the wait began before the ring's oldest event and the buffers overwrote events since (the run of the issue: 9758478 written, 1117184 in the buffer)
  const wrapped = await read('wrapped', '5/50');
  expect(wrapped.waiter.lastWait, 'the wait is not in the file').toBeNull();
  expect(incompleteCapture(captureOf(wrapped)), 'a wrapped ring proves nothing of the wait: no hole').toEqual([]);
  // the same events with nothing overwritten: the wait is missing from a complete ring, a hole
  const whole = await read('whole', '5/5');
  expect(incompleteCapture(captureOf(whole))).toEqual([expect.stringMatching(/^futex wait of renderer 3289 \(not in the kernel ring/)]);
});

test('the press record reads a press that was released, one that was not, and one that a capture listener on window stopped (quire#1079)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const at = (type, time, more = {}) => ({ type, at: time, page: 1, inFrame: false, pointerId: 1, target: 'button#b', atDocumentCapture: true, stoppedByWindowCapture: false, ...more });
  const presses = pressesOf([
    at('pointerdown', 10), at('mousedown', 11), at('pointerup', 90), at('mouseup', 91), at('click', 92),
    at('pointerdown', 200), at('mousedown', 201),
    at('pointerdown', 300), at('mousedown', 301, { atDocumentCapture: false, stoppedByWindowCapture: true }),
  ]);
  expect(presses.map((press) => [press.downAt, press.released, press.clickAt])).toEqual([[10, true, 92], [200, false, null], [300, false, null]]);
  expect(presses[1].events, 'a press with no release is only a pointerdown and a mousedown').toEqual(['pointerdown', 'mousedown']);
  expect(presses[2].stopped, 'the stop is said for the event').toEqual(['mousedown stopped by a capture listener on window']);
  expect(pressesOf([at('mouseup', 5)]).map((press) => press.released), 'a release with no press before it opens one').toEqual([true]);
  // who made a DevTools client: the first frame that is not this record, Playwright or node, and a script given to node on its command line
  const stack = ['Error: who', '    at BrowserContext.newCDPSession (file:///w/e2e/press-record.js:150:35)', '    at async Object.arm (/w/node_modules/playwright/lib/x.js:1:1)', '    at async arm (file:///w/e2e/stall-capture.js:241:20)'].join('\n');
  expect(callerOf(stack).endsWith('e2e/stall-capture.js:241:20')).toBe(true);
  expect(callerOf(['Error: who', '    at /w/e2e/press-record.js:1:1', '    at [eval]:9:44'].join('\n'))).toBe('[eval]:9:44');
  expect(callerOf('Error: who')).toBe('unknown');
});

test('the browser\'s input path is the last input events of the trace, with the type each carries and how long before its end (quire#1079)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const event = (name, ts, args, cat = 'input') => ({ name, cat, ts, pid: 7, tid: 1, ph: 'X', args });
  const events = [
    event('InputRouterImpl::FilterAndSendWebInputEvent', 1000000, { type: 'MouseDown' }),
    event('MainThreadEventQueue::HandleEvent', 1001000, { event_type: '{kMouseDown, kMouseTypeFirst}' }),
    event('InputRouterImpl::MouseEventHandled', 1002000, { ack: 'CONSUMED', type: 'MouseDown' }),
    event('TouchActionFilter::SetTouchAction', 1003000, {}),
    event('InputRouterImpl::FilterAndSendWebInputEvent', 1004000, { type: 'MouseUp' }, 'other'),
    event('RunTask', 4000000, {}, 'toplevel'),
  ];
  expect(inputPathOf(events)).toEqual([
    { name: 'InputRouterImpl::FilterAndSendWebInputEvent', cat: 'input', pid: 7, tid: 1, type: 'MouseDown', msBeforeEnd: 3000 },
    { name: 'MainThreadEventQueue::HandleEvent', cat: 'input', pid: 7, tid: 1, type: '{kMouseDown, kMouseTypeFirst}', msBeforeEnd: 2999 },
    { name: 'InputRouterImpl::MouseEventHandled', cat: 'input', pid: 7, tid: 1, type: 'MouseDown', ack: 'CONSUMED', msBeforeEnd: 2998 },
  ]);
  const many = Array.from({ length: 150 }, (_, index) => event('InputRouterImpl::FilterAndSendWebInputEvent', index * 1000, { type: 'MouseMove' }));
  expect(inputPathOf(many).length, 'the last hundred').toBe(100);
  expect(traceEvents('{"traceEvents":[{"name":"a"}]}'), 'the object form').toEqual([{ name: 'a' }]);
  expect(traceEvents('[{"name":"b"}]'), 'the array form').toEqual([{ name: 'b' }]);
});

test('what V8 ran is read from the CPU profiler\'s chunks of each thread and the wasm events of each process, busiest first, a lost node said (quire#1422)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const frame = (functionName, url, codeType = 'JS') => ({ codeType, functionName, ...(url ? { url, lineNumber: 0 } : {}) });
  const events = [
    { name: 'Profile', cat: 'disabled-by-default-v8.cpu_profiler', id: '0x1', pid: 7, tid: 7, args: { data: { startTime: 0 } } },
    { name: 'Profile', cat: 'disabled-by-default-v8.cpu_profiler', id: '0x1', pid: 8, tid: 8, args: { data: { startTime: 0 } } },
    // the chunks are written by the profiler's thread (tid 9), the profile is the main thread's (tid 7)
    { name: 'ProfileChunk', cat: 'disabled-by-default-v8.cpu_profiler', id: '0x1', pid: 7, tid: 9, args: { data: { cpuProfile: {
      nodes: [{ id: 1, callFrame: frame('(root)') }, { id: 2, parent: 1, callFrame: frame('(idle)', null, 'other') }, { id: 3, parent: 1, callFrame: frame('open', 'http://x/bridge.js') },
        { id: 4, parent: 3, callFrame: frame('js-to-wasm') }, { id: 5, parent: 4, callFrame: frame('wasm-function[12]', 'wasm://wasm/ab', 'wasm') }],
      samples: [5, 5, 2, 5] }, timeDeltas: [200, 200, 200, 400] } } },
    // a later chunk: a node the ring kept, and a sample of a node whose chunk the ring overwrote (99)
    { name: 'ProfileChunk', cat: 'disabled-by-default-v8.cpu_profiler', id: '0x1', pid: 7, tid: 9, args: { data: { cpuProfile: { nodes: [{ id: 6, parent: 3, callFrame: frame('layout', 'http://x/bridge.js') }], samples: [6, 99] }, timeDeltas: [200, 200] } } },
    { name: 'ProfileChunk', cat: 'disabled-by-default-v8.cpu_profiler', id: '0x1', pid: 8, tid: 10, args: { data: { cpuProfile: { nodes: [{ id: 1, callFrame: frame('(root)') }, { id: 2, parent: 1, callFrame: frame('(idle)', null, 'other') }], samples: [2, 2, 2] }, timeDeltas: [1000, 1000, 1000] } } },
    // V8's other chunks (CpuProfile::StreamPendingTraceEvents, FinishProfile): nodes and no new sample, neither, and a profile's last (endTime)
    { name: 'ProfileChunk', cat: 'disabled-by-default-v8.cpu_profiler', id: '0x1', pid: 8, tid: 10, args: { data: { source: 'Inspector', cpuProfile: { nodes: [{ id: 3, parent: 1, callFrame: frame('later') }] } } } },
    { name: 'ProfileChunk', cat: 'disabled-by-default-v8.cpu_profiler', id: '0x1', pid: 8, tid: 10, args: { data: { source: 'Inspector' } } },
    { name: 'ProfileChunk', cat: 'disabled-by-default-v8.cpu_profiler', id: '0x1', pid: 8, tid: 10, args: { data: { source: 'Inspector', endTime: 4000 } } },
    { name: 'wasm.CompileBaseline', cat: 'disabled-by-default-v8.wasm.detailed', pid: 7, tid: 7 },
    { name: 'wasm.TopTierCompilation', cat: 'v8.wasm', pid: 7, tid: 11 },
    { name: 'wasm.TopTierCompilation', cat: 'v8.wasm', pid: 7, tid: 11 },
    { name: 'RunTask', cat: 'toplevel', pid: 7, tid: 7 },
  ];
  expect(scriptOf(events)).toEqual({
    threads: [
      { pid: 7, tid: 7, samples: 6, idle: 1, sampledMs: 1, stacks: [
        { stack: 'open http://x/bridge.js:0 > js-to-wasm > wasm-function[12] wasm://wasm/ab:0', samples: 3 },
        { stack: '(idle)', samples: 1 },
        { stack: 'open http://x/bridge.js:0 > layout http://x/bridge.js:0', samples: 1 },
        { stack: '(node not kept)', samples: 1 },
      ] },
      { pid: 8, tid: 8, samples: 3, idle: 3, sampledMs: 3, stacks: [{ stack: '(idle)', samples: 3 }] },
    ],
    wasm: { 7: { 'wasm.CompileBaseline': 1, 'wasm.TopTierCompilation': 2 } },
  });
  const many = [{ name: 'ProfileChunk', id: '0x1', pid: 1, tid: 2, args: { data: { cpuProfile: { nodes: Array.from({ length: 30 }, (_, index) => ({ id: index + 1, callFrame: frame(`f${index}`) })), samples: Array.from({ length: 30 }, (_, index) => index + 1) }, timeDeltas: Array(30).fill(1) } } }];
  expect(scriptOf(many).threads[0].stacks.length, 'the stacks sampled most').toBe(SCRIPT_STACKS_MOST);
  const threads = Array.from({ length: 50 }, (_, index) => ({ name: 'ProfileChunk', id: '0x1', pid: index, tid: 1, args: { data: { cpuProfile: { nodes: [{ id: 1, callFrame: frame('f') }], samples: Array(index + 1).fill(1) }, timeDeltas: Array(index + 1).fill(1) } } }));
  const busiest = scriptOf(threads).threads;
  expect(busiest.length, 'the threads that ran most').toBe(SCRIPT_THREADS_MOST);
  expect(busiest[0].pid, 'busiest first').toBe(49);
});

// run 48924361996 (stall-capture.spec.js:530): the freeze stopped renderer 12891's main thread as V8's profiler's SIGPROF (27) had just interrupted its futex
// wait, so its syscall line held the handler's arguments (the signal, the siginfo, the ucontext) and the word was read at 0x1b (EIO, quire#1427)
test('a thread stopped as a signal handler began is read as the call it was in: the registers its signal frame saved (quire#1427)', async () => {
  const line = '202 0x1b 0x7ffd36784a30 0x7ffd36784900 0x7ffd36785768 0x0 0xffffffff 0x7ffd367848f8 0x5570fdde2920';
  // the sigcontext's registers in the kernel's order: r8 to r15, rdi, rsi, rbp, rbx, rdx, rax, rcx, rsp, rip
  const saved = { r8: 0n, r9: 0xffffffffn, r10: 0n, rdi: 0x7e0000001000n, rsi: 0x80n, rdx: 0n, rsp: 0x7ffd36784e00n, rip: 0x7f7e5e298e31n };
  const order = ['r8', 'r9', 'r10', 'r11', 'r12', 'r13', 'r14', 'r15', 'rdi', 'rsi', 'rbp', 'rbx', 'rdx', 'rax', 'rcx', 'rsp', 'rip'];
  const registers = Buffer.alloc(order.length * 8);
  order.forEach((name, index) => registers.writeBigUInt64LE(saved[name] ?? 0n, index * 8));
  const asked = [];
  const read = async (address, length) => { asked.push([address, length]); return { address, bytes: registers.toString('hex') }; };
  const call = await callOfThread(line, read);
  expect(asked, 'the sigcontext, 40 bytes into the ucontext').toEqual([['0x7ffd36784928', order.length * 8]]);
  expect(call.syscall).toBe('202 0x7e0000001000 0x80 0x0 0x0 0x0 0xffffffff 0x7ffd36784e00 0x7f7e5e298e31');
  expect(call.signalFrame).toEqual({ signal: 27, line });
  expect(parseFutexSyscall(call.syscall), 'the word is the one the wait was on').toMatchObject({ address: '7e0000001000', wait: true, untimed: true });
  // a frame whose registers cannot be read says so and keeps the line
  expect(await callOfThread(line, async (address) => ({ address, error: 'EIO' }))).toEqual({ syscall: line, signalFrame: { signal: 27, line, error: 'EIO' } });
  // a call that is no signal frame is as read, an epoll_wait whose descriptor is a signal's number too, and nothing is read for it
  asked.length = 0;
  for (const other of ['232 0x13 0x7f7dc4dee330 0x10 0x3a6 0x0 0x28cc002ba408 0x7f7dc4dee2d0 0x7f7e5e32a292', '202 0x7f7e59dfc478 0x89 0x0 0x7f7e59dfc3d8 0x0 0xffffffff 0x7f7e59dfc250 0x7f7e5e298e31', 'running', '-1 0x7ffd367848f8 0x5570fdde2920']) {
    expect(await callOfThread(other, read)).toEqual({ syscall: other });
  }
  expect(asked, 'no memory read for a line that is no signal frame').toEqual([]);
});
