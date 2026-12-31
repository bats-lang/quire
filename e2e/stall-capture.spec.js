/**
 * The stall watch itself (e2e/stall-capture.js, #244): a page that runs
 * an endless loop on purpose, in script and in wasm, is captured by the
 * watch on its own, and the capture names the loop's function. The page
 * is a test page of its own (setContent), not the app.
 *
 * The same capture holds the native stacks (#575, #591) of a renderer that is
 * frozen, no CPU and no answer: gdb's backtrace of every thread, the kernel's
 * stack, wait channel and system call of every thread, and what resolves their
 * raw addresses offline. A renderer that is only busy (a loop, a heavy layout)
 * is never attached to: gdb stops the process. Frozen is made by SIGSTOP of the
 * renderer, armed or not. Where gdb, sudo or ptrace is not there a test says so
 * and skips, on CI too: nothing about gdb turns a run red (a stall-capture
 * failure with gdb present and allowed still fails this spec's group).
 */

import { createServer } from 'node:http';
import { chmodSync, mkdirSync, mkdtempSync, readFileSync, rmSync, unlinkSync, writeFileSync } from 'node:fs';
import { spawn, spawnSync } from 'node:child_process';
import { EventEmitter } from 'node:events';
import { mock } from 'node:test';
import { tmpdir } from 'node:os';
import { delimiter, join } from 'node:path';
import { test, expect } from './fixtures.js';
import { inputCalls } from './press-record.js';
import { attempted, attemptsOf, metricsBetween, noted } from './attempt-log.js';
import { SAMPLE_EVERY_MS, runnerLoad, sampleRunner } from './runner-load.js';
import { keepHistory } from './page-history.js';
import { BUSY_FOR_12_S, BUSY_PAGE, HUNG_PAGE, heldUntilOver, hungRequest, IDLE_PAGE, LOOPS, SPIN_FOREVER } from './busy-pages.js';
import { gunzipSync } from 'node:zlib';
import { LOOP_MODULE, calibrate } from './calibration.js';
import { keepBrowserTrace, keepKernel, ringSeen, scriptOf, serialRun, startBrowserTrace, startKernel, stopKernel, TRACE_COMPLETE_MS, traceEvents, wanted } from './flight-recorder.js';
import { ended, eventOf, gate, held, untilEvent, whenEnded } from './budget-wait.js';
import { whileHeld } from './event-order.js';
import { arm, capture, lasting, CANNOT_ATTACH, cannotAttach, cgroupEvidence, summary, CAPTURE_MOST_MS, CORE_GZ_MAX_BYTES, CORE_MAX_BYTES, busyRenderers, KERNEL_LOG_LINES, MAIN_THREAD_READS, mainThreadSleeps, mainThreadState, kernelLog, nativeScope, nativeStacks, NATIVE_MOST_MS, profilerSeconds, READ_MOST, rendererCpu, threadTicks, whichExecutable } from './stall-capture.js';

/**
 * What a reading of the renderers' CPU (`rendererCpu`) or a kept trace's script reading (`scriptOf`) recorded, judged from the record
 * (quire#1493, keyword: cpu record): an idle renderer is one whose reading took the profiler thread off, a sampled script is one
 * whose stack the profile sampled most, and a capture (a record with neither) is of a busy page when the capture chose so.
 * `sampled` is the script's name and stack, `{ profiled: true }` for a reading that ran under the ring's profiler, or `{ takenOff: true }` for a reading
 * whose profiler thread ticked in the window, so that it took the profiler's seconds off what the browser counted. A script reading's thread that
 * sampled the script is returned
 */
function expectRecorded(record, sampled) {
  if (sampled && sampled.takenOff) {
    // a profiler thread that ticked in the window: the reading took its seconds off what the browser counted (quire#1422's bug is a take-off of 0, which
    // leaves no profilerSeconds)
    expect(Math.max(...record.map((process) => process.profilerSeconds || 0)), `the profiler thread's seconds taken off, ${JSON.stringify(record)}`).toBeGreaterThan(0);
    for (const process of record) expect(process.cpuSeconds, `${process.pid}: less than what the browser counted, ${JSON.stringify(process)}`).toBeLessThan(process.processSeconds);
    return;
  }
  if (sampled && sampled.profiled) {
    // the reading saw V8's profiler thread in a renderer, so it is what was taken off; how much CPU that thread got is the runner's
    expect(Math.max(...record.map((process) => process.profilerThreads || 0)), `the profiler thread of an idle renderer, ${JSON.stringify(record)}`).toBeGreaterThan(0);
    return;
  }
  if (!Array.isArray(record) && !record.threads) {
    // what the capture chose: it presumed the page busy and attached to nothing; the CPU it read is not judged again here
    expect(record.native, 'a busy renderer is not attached to').toBeUndefined();
    expect(record.presumedBusy, 'the capture presumed the page busy').toContain('presumed busy');
    return;
  }
  if (Array.isArray(record)) {
    const renderers = record.filter((process) => process.cpuSeconds !== null);
    expect(renderers.length, 'a renderer read').toBeGreaterThan(0);
    // each renderer's CPU is what the browser counted less what the profiler thread used, to the reading's 3 digits; how much that is is the runner's
    for (const process of renderers) expect(process.cpuSeconds, `${process.pid}: what the browser counted, less the profiler thread's ${JSON.stringify(process)}`).toBeCloseTo(Math.max(0, process.processSeconds - (process.profilerSeconds || 0)), 3);
    return;
  }
  const busy = record.threads.find((thread) => thread.stacks.some((each) => each.stack.includes(sampled.name)));
  expect(busy, JSON.stringify(record.threads.map((thread) => thread.stacks.slice(0, 2)))).toBeTruthy();
  expect(busy.stacks[0].stack, 'the stack sampled most is the script\'s').toMatch(sampled.stack);
  return busy;
}

/** The script of the ring's sampling test: its call of the wasm is the stack sampled most */
const BUSY_SCRIPT_SAMPLED = { name: 'quireBusyScript', stack: /quireBusyScript .*> wasm-function\[0\] wasm:\/\// };

/** Resolves when the child has been started (its program is running): a wait of untilEvent, under the test's budget. */
const started = (testInfo, child) => eventOf(testInfo, child, 'spawn', 'the child did not start');


/**
 * Starts an endless loop on the page, through a session the watch gives the test: a
 * Playwright action would wait for its trace snapshot after it, which a
 * page that loops never answers.
 */
async function startLoop(page, stallWatch, expression) {
  await page.setContent(LOOPS);
  const session = await stallWatch.session(page);
  await session.send('Runtime.evaluate', { expression });
}

/** startLoop, resolved when the page is in the loop: it says so (a console message reaches this process while the page loops). */
async function startLoopHeard(page, stallWatch, testInfo) {
  await page.setContent(LOOPS);
  const heard = eventOf(testInfo, page, 'console', 'the page said spinning', undefined, (message) => message.text() === 'spinning');
  const session = await stallWatch.session(page);
  await session.send('Runtime.evaluate', { expression: 'setTimeout(spinForeverAnnounced, 0)' });
  await heard;
}

/**
 * Ends the page's endless loop, so the page answers again and closes as
 * usual: through the watch's session, since a session made now could not
 * attach to the page while it loops.
 */
async function endLoop(page, stallWatch) {
  const session = await stallWatch.session(page);
  // the terminate command interrupts running script, so it is answered
  await session.send('Runtime.terminateExecution');
  await expect.poll(() => page.evaluate(() => 1), { timeout: 0 }).toBe(1);
}

/**
 * A machine that cannot take the native stacks (gdb missing, ptrace or sudo
 * refused): the capture says `native capture unavailable` and carries on, and
 * the test skips with that reason, on CI too: a missing gdb must never turn a
 * run red (the first CI run shows whether the runner takes the stacks).
 */
function unavailable(reason) {
  test.skip(true, reason);
}

/**
 * The long tests (a 12 s busy page, a frozen renderer, a teardown) look at the renderer
 * and the machine, which no project changes, and cost 2 to 3 minutes: they run in desktop
 * only, and skip, saying why, in the others.
 */
function desktopOnly(testInfo) {
  test.skip(testInfo.project.name !== 'desktop', 'the renderer and the machine do not depend on the project: once, in desktop, is enough');
}

/** Every renderer process of the browser: the pids. */
async function rendererPids(browser) {
  const session = await browser.newBrowserCDPSession();
  try {
    const { processInfo } = await session.send('SystemInfo.getProcessInfo');
    return processInfo.filter((process) => process.type === 'renderer').map((process) => process.id);
  } finally {
    await session.detach();
  }
}

/**
 * Freezes these renderers (SIGSTOP: no CPU, no answer to anything, as #575's and
 * #591's), runs `during`, and always lets them go again (SIGCONT).
 * One that ended meanwhile was not frozen to the end: the failure names it, with what `during` failed with as its cause.
 */
async function frozen(pids, during) {
  for (const pid of pids) process.kill(pid, 'SIGSTOP');
  const outcome = await during().then((value) => ({ value }), (failure) => ({ failure }));
  const notResumed = [];
  for (const pid of pids) { try { process.kill(pid, 'SIGCONT'); } catch (error) { notResumed.push(`${pid} (${error.code})`); } }
  if (notResumed.length) throw new Error(`ended while frozen: ${notResumed.join(', ')}`, { cause: outcome.failure });
  if ('failure' in outcome) throw outcome.failure;
  return outcome.value;
}

/** stop() returns with a capture of the test's own held running (keyword: event-order) */
function stoppedWhileCaptureHeld(stallWatch) {
  return whileHeld('stop() returned with a capture still running', () => stallWatch.stop(), stallWatch.holdCapture());
}

/** The page's endless loop, held (quire#1494, keyword: event-order): `release()` ends it, once however often it is called */
function loopHeld(page, stallWatch) {
  const hold = held();
  let ending = null;
  return { promise: hold.promise, release: () => { ending = ending || endLoop(page, stallWatch).then(() => hold.release()); return ending; } };
}

/** The attempt, the harvest and the evidence on a looping page, taken while the loop is held (keyword: event-order) */
async function evidenceWhileLooping(page, stallWatch, log, loop) {
  const step = async () => {
    await attempted(page, 'stuck', 1, async () => 'done');
    await log.harvest();
    return stallWatch.evidence();
  };
  return whileHeld('the attempt, the harvest and the evidence ended while the page looped', step, loop);
}

/**
 * What a capture of a busy page holds: gdb was never attached to a renderer whose main thread ran script (began fewer than BUSY_SLEEPS_MOST sleeps in the window and was runnable at its end). The capture decides that by
 * `busyRenderers` (quire#1493, keyword: main thread sleeps), and the spec judges what it chose (keyword: cpu record)
 */
function expectBusyNotFrozen(capture) {
  expectRecorded(capture);
}

/**
 * What a capture of a frozen renderer holds of its native side (#575, #591):
 * skips where gdb or ptrace is not there, otherwise asserts everything.
 */
function expectNativeStacks(capture, pids) {
  expect(capture.native.error).toBeUndefined();
  if (capture.native.unavailable) unavailable(capture.native.unavailable);
  const renderer = capture.native.renderers.find((each) => pids.includes(each.pid));
  expect(renderer, 'the frozen renderer has native stacks').toBeTruthy();
  const stacks = renderer.gdbStacks;
  if (cannotAttach(stacks)) {
    unavailable(`gdb cannot attach on this machine (ptrace_scope ${capture.native.ptraceScope}, root ${capture.native.root}): ${stacks.stderr}`);
  }
  // what resolves addresses offline: the binary, its build id, where it is loaded
  expect(renderer.exe).toMatch(/headless_shell|chrome/);
  expect(renderer.buildId).toMatch(/^[0-9a-f]{16,}$/);
  expect(renderer.exeBase).toMatch(/^[0-9a-f]+$/);
  expect(renderer.exeMaps.length).toBeGreaterThan(0);
  expect(renderer.modules.some((module) => module.path === renderer.exe && module.base === renderer.exeBase)).toBe(true);
  expect(renderer.anonymousCode.length, 'JIT code lives in executable memory with no file').toBeGreaterThan(0);
  // the kernel's view of every thread, the main thread (tid = pid) among them
  expect(renderer.kernel.tasks.length).toBeGreaterThan(2);
  // the new fields (#575): where the user-space stacks came from, ptrace's setting, the other browser processes
  expect(renderer.userSpaceStacks).toBe('gdb');
  expect(renderer.fallbackStacks, 'the fallback tools are asked only when gdb gave none').toBeUndefined();
  expect(typeof capture.native.ptraceScope).toBe('string');
  expect(typeof capture.native.root).toBe('boolean');
  expect(renderer.exe).toBeTruthy();
  expect(capture.native.browserProcesses.length, 'the browser process is noted').toBeGreaterThan(0);
  for (const other of capture.native.browserProcesses) expect(other.kernel.tasks.length, `${other.type} ${other.pid} has threads`).toBeGreaterThan(0);
  expect(capture.native.browserProcesses.some((other) => other.type === 'browser')).toBe(true);
  const main = renderer.kernel.tasks.find((task) => task.tid === renderer.pid);
  expect(main, 'the main thread is a task').toBeTruthy();
  expect(main.state).toMatch(/^[RSDtT]$/);
  for (const task of renderer.kernel.tasks) expect(task.syscall, `the syscall of ${task.comm}`).not.toBe('');
  // gdb's backtrace of every thread
  expect(stacks.ok, `${stacks.error} ${stacks.text} ${stacks.stderr}`).toBe(true);
  expect(stacks.threadCount, `gdb: ${stacks.text} ${stacks.stderr}`).toBe(renderer.kernel.tasks.length);
  expect(stacks.threads.length, 'the thread list of a hung page is not empty').toBeGreaterThan(0);
  expect(stacks.mainThread, 'gdb listed the main thread (LWP = pid)').toBeTruthy();
  const frames = stacks.mainThread.frames;
  expect(frames.length).toBeGreaterThan(0);
  // every frame's address is in a mapping, and the stack reaches the binary at an offset that resolves offline
  expect(frames[0].module).toBeTruthy();
  expect(frames.some((frame) => frame.module === renderer.exe && /^0x[0-9a-f]+$/.test(frame.offset))).toBe(true);
  // symbols (B): the system library's frames are named (exported functions by the dynamic symbols
  // alone; libc6-dbg, installed by the job where it can be, names the internal ones too); the
  // browser's are named when it is not stripped, and else an offset from its recorded load address
  // (any thread's: the main thread of a renderer stopped at a random moment may be in Blink's code)
  expectLibraryFramesNamed(stacks.threads.flatMap((thread) => thread.frames));
  expect(renderer.binary.version).toMatch(/\d+\.\d+/);
  expect(typeof renderer.binary.hasSymtab).toBe('boolean');
  const inBinary = frames.filter((frame) => frame.module === renderer.exe);
  if (renderer.binary.hasSymtab) expect(inBinary.some((frame) => namedFrame(frame.text))).toBe(true);
  else for (const frame of inBinary) expect(frame.offset).toMatch(/^0x[0-9a-f]+$/);
  expect(renderer.libraries.some((library) => /libc\.so/.test(library.path) && /^[0-9a-f]{16,}$/.test(library.buildId))).toBe(true);
}

/** A frame of gdb's text that has a function's name (and not ?? or ???). */
function namedFrame(text) {
  return /^#\d+\s+0x[0-9a-f]+ in (?!\?)\S+/.test(text) || /^#\d+\s+(?!0x)\S+ \(/.test(text);
}

/** At least one frame in the C library or the loader is named: what symbols the machine has. */
function expectLibraryFramesNamed(frames) {
  const library = frames.filter((frame) => frame.module && /(libc|ld-linux[^/]*|libpthread)\.so/.test(frame.module));
  expect(library.length, 'the stack runs through the C library').toBeGreaterThan(0);
  expect(library.some((frame) => namedFrame(frame.text)), `a named frame among ${library.map((frame) => frame.text.slice(0, 60)).join(' | ')}`).toBe(true);
}

test('a page in an endless script loop is captured, and gdb is not attached to it', { tag: '@serial' }, async ({ page, stallWatch }) => {
  await startLoop(page, stallWatch, SPIN_FOREVER);
  const capture = await stallWatch.next(page);
  expect(capture.reason).toContain('did not answer');
  expect(capture.evaluate.answered).toBe(false);
  await endLoop(page, stallWatch);
  // a loop is busy, not frozen: its main thread begins fewer than BUSY_SLEEPS_MOST sleeps in the window and is runnable at the last read, however much CPU the runner gives it
  expectBusyNotFrozen(capture);
});

// The record of the client's pointer calls, on a stand-in for the client's instrumentation: a call is a press from its begin to its end,
// a button down is a press until its up, a move is none, and an instrumentation that cannot take a listener is said as not followed.
test('the pointer calls of the client: a click in flight, a button held, a move that is none (quire#1117)', () => {
  const listeners = [];
  const instrumentation = { addListener: (listener) => listeners.push(listener), removeListener: (listener) => listeners.splice(listeners.indexOf(listener), 1) };
  const calls = inputCalls(instrumentation);
  const begin = (zone, type, method) => listeners.forEach((listener) => listener.onApiCallBegin(zone, { type, method }));
  const end = (zone) => listeners.forEach((listener) => listener.onApiCallEnd(zone));
  expect(calls.followed).toBe(true);
  expect(calls.pressing()).toBe(false);
  const move = {}; begin(move, 'Page', 'mouseMove');
  const hover = {}; begin(hover, 'Frame', 'hover');
  expect(calls.pressing(), 'a move or a hover is no press').toBe(false);
  end(move); end(hover);
  const click = {}; begin(click, 'Frame', 'click');
  expect(calls.pressing()).toBe(true);
  end(click);
  expect(calls.pressing(), 'the click is over').toBe(false);
  const down = {}; begin(down, 'Page', 'mouseDown');
  expect(calls.pressing(), 'the down call has not returned, and holds nothing yet').toBe(false);
  end(down);
  expect(calls.pressing(), 'the button is held after the call returned').toBe(true);
  const up = {}; begin(up, 'Page', 'mouseUp'); end(up);
  expect(calls.pressing()).toBe(false);
  const failed = { error: new Error('no') }; begin(failed, 'Page', 'mouseDown'); end(failed);
  expect(calls.pressing(), 'a down that failed holds no button').toBe(false);
  calls.release();
  expect(listeners.length).toBe(0);
  expect(inputCalls({}).followed).toBe(false);
  expect(inputCalls(undefined).pressing()).toBe(false);
});

test('a page\'s recent console messages, errors and requests are in its capture, with the requests in flight (#575)', { tag: '@serial' }, async ({ page, stallWatch }, testInfo) => {
  await page.route('**/history-never-answered', () => {});
  await page.route('**/history-refused', (route) => route.abort('failed'));
  await page.setContent('<!doctype html><title>History</title><p>History</p>');
  // the page's error and its unanswered request reach this process as events: they are in the history when both have been heard
  const heard = Promise.all([eventOf(testInfo, page, 'pageerror', 'the page\'s error reached this process'), eventOf(testInfo, page, 'request', 'the unanswered request reached this process', undefined, (request) => /\/history-never-answered$/.test(request.url()))]);
  await page.evaluate(async () => {
    console.warn('history-marker');
    // clock: a turn of the page's own loop (0 ms) that throws, the source of the page error the test hears; not a wait
    setTimeout(() => { throw new Error('history-error'); }, 0);
    await fetch('http://history.test/history-refused').catch(() => {});
    fetch('http://history.test/history-never-answered').catch(() => {});
  });
  await heard;
  await startLoop(page, stallWatch, SPIN_FOREVER);
  const capture = await stallWatch.next(page);
  await endLoop(page, stallWatch);
  const history = capture.history;
  expect(history.console.some((each) => each.type === 'warning' && each.text === 'history-marker')).toBe(true);
  expect(history.pageerror.some((each) => each.message === 'history-error')).toBe(true);
  expect(history.requestfailed.some((each) => /\/history-refused$/.test(each.url) && /ERR_FAILED/.test(each.failure))).toBe(true);
  const flying = history.inFlight.map((each) => each.url);
  expect(flying.some((url) => /\/history-never-answered$/.test(url))).toBe(true);
  expect(flying.some((url) => /\/history-refused$/.test(url))).toBe(false);
  expect(history.inFlight.every((each) => each.ageMs >= 0)).toBe(true);
  expect(history.request.every((each) => typeof each.at === 'number' && each.method === 'GET')).toBe(true);
  expect(Object.keys(history).sort()).toEqual(['console', 'inFlight', 'note', 'pageerror', 'request', 'requestfailed', 'requestfinished']);
});

test('a very long console message, error and URL are kept as their first 300 characters, each a copy (#575)', async ({ page }) => {
  const history = keepHistory(page);
  await page.route('**/long-url/**', (route) => route.fulfill({ body: 'ok' }));
  const longUrl = `http://history.test/long-url/${'u'.repeat(1_000_000)}`;
  await page.setContent('<!doctype html><title>Long</title><p>Long</p>');
  await page.evaluate((url) => {
    console.log('c'.repeat(1_000_000));
    // clock: a turn of the page's own loop (0 ms) that throws, the source of the page error the test hears; not a wait
    setTimeout(() => { throw new Error('e'.repeat(1_000_000)); }, 0);
    fetch(url).catch(() => {});
  }, longUrl);
  await expect.poll(() => {
    const snap = history.snapshot();
    return snap.console.length + snap.pageerror.length + snap.requestfinished.length;
  }, { timeout: 0 }).toBe(3);
  const snap = history.snapshot();
  expect(snap.console[0].text).toBe('c'.repeat(300));
  expect(snap.pageerror[0].message).toBe('e'.repeat(300));
  expect(snap.requestfinished[0].url).toBe(longUrl.slice(0, 300));
});

test('the history takes its listeners off when its page closes (#575)', async ({ browser }) => {
  const events = ['console', 'pageerror', 'request', 'requestfinished', 'requestfailed', 'close'];
  const listeners = (page) => events.reduce((count, event) => count + page.listenerCount(event), 0);
  const other = await browser.newPage();
  const before = listeners(other);
  keepHistory(other);
  expect(listeners(other)).toBe(before + 6);
  // Playwright clears a closed page's listeners itself, so the page's off calls are recorded instead
  const removed = [];
  const off = other.off.bind(other);
  other.off = (event, listener) => { removed.push(event); return off(event, listener); };
  other.emit('close');
  expect([...new Set(removed)].sort()).toEqual(['console', 'pageerror', 'request', 'requestfailed', 'requestfinished']);
  await other.close();
});

test('a page busy for 12 s that then recovers is captured, not attached to, and runs on', { tag: '@serial' }, async ({ page, stallWatch }, testInfo) => {
  desktopOnly(testInfo);
  await page.setContent(BUSY_PAGE);
  const session = await stallWatch.session(page);
  // heavy layout, a loaded runner: a synchronous task that ends by itself
  await session.send('Runtime.evaluate', { expression: BUSY_FOR_12_S });
  const capture = await stallWatch.next(page);
  expect(capture.evaluate.answered, 'the evaluate came after the busy time or not at all').toBe(false);
  expectBusyNotFrozen(capture);
  await expect.poll(() => page.evaluate(() => 1 + 1), { timeout: 0 }).toBe(2);
});

test('a renderer that ends while it is frozen fails the step with its pid, and what the step failed with is the cause (quire#1520)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  for (const failure of [undefined, new Error('the step failed')]) {
    const child = spawn('sleep', ['infinity']);
    await started(testInfo, child);
    const step = frozen([child.pid], async () => {
      const over = eventOf(testInfo, child, 'close', 'the frozen child did not end');
      child.kill('SIGKILL');
      await over;
      if (failure) throw failure;
    });
    const thrown = await step.then(() => null, (error) => error);
    expect(thrown && thrown.message).toBe(`ended while frozen: ${child.pid} (ESRCH)`);
    expect(thrown.cause).toBe(failure);
  }
});

test('a renderer that is frozen (no CPU, no answer) has its native stacks captured', { tag: '@serial' }, async ({ page, browser, stallWatch }, testInfo) => {
  desktopOnly(testInfo);
  test.setTimeout(testInfo.timeout + NATIVE_MOST_MS);
  await page.setContent('<!doctype html><title>Frozen</title><p>Frozen</p>');
  const pids = await rendererPids(browser);
  expect(pids.length).toBeGreaterThan(0);
  const capture = await frozen(pids, () => stallWatch.next(page));
  expect(capture.reason).toContain('did not answer');
  expect(capture.evaluate.answered).toBe(false);
  // the kernel says each was stopped (T, or t under a tracer) at every read of the window: how much CPU it was charged is not judged (keyword: main thread sleeps)
  for (const pid of pids) expect(capture.rendererCpu.find((process) => process.pid === pid).mainThreadStates, `the states of ${pid}'s main thread`).toMatch(/^[Tt]+$/);
  expectNativeStacks(capture, pids);
  expect(capture.kernel.error).toBeUndefined();
  expect(capture.kernel.cgroups.map((each) => each.pid)).toEqual(expect.arrayContaining(pids));
  expect(capture.kernel.kernelLog).toBeTruthy();
  await expect.poll(() => page.evaluate(() => 1 + 1), { timeout: 0 }).toBe(2);
});

// Keyword: trace end of a frozen renderer. Chrome ends its trace only after every process has handed over what it holds, and a SIGSTOPped
// renderer hands over nothing: Chrome gives up on it by its own 5 s timeout (measured: 5.1 s with one stopped renderer in an idle browser, 6.3 s with
// fifteen, 9.7 s with fifteen whose pages had just made traffic; the passing frozen captures of run 48717870072 took 5.7 s, 5.9 s and 7.1 s), and the
// export of the ring comes after it, so how long `Tracing.tracingComplete` takes is Chrome's and the runner's, not a number the recorder may fix at 15 s.
// The browser here is a stand-in whose trace the test completes after the test has seen the recorder wait, and the time is virtual (node:test's mock timers):
// 20 s pass at once, so nothing depends on a runner's speed and nothing sleeps.
/**
 * A stand-in browser on the virtual clock, `waiting`, the event the tests move the clock at (the recorder began its wait for the trace's completion), and
 * `complete`, by which the test ends the trace: one that is not called is a trace that never completes (keyword: trace end of a frozen renderer).
 */
function standInTracer(testInfo) {
  const session = new EventEmitter();
  session.send = async (method) => {
    if (method === 'IO.read') return { data: '{"traceEvents":[]}', eof: true, base64Encoded: false };
    return {};
  };
  const waiting = gate(testInfo, 'the recorder waits for the trace to complete');
  const virtual = globalThis.setTimeout;
  globalThis.setTimeout = (callback, ms, ...rest) => { if (ms === TRACE_COMPLETE_MS) waiting.open(); return virtual(callback, ms, ...rest); };
  return { browser: { newBrowserCDPSession: async () => session, isConnected: () => true }, waiting, complete: () => session.emit('Tracing.tracingComplete', { stream: 'stream-1', dataLossOccurred: false }) };
}

test('the wait for Chrome\'s trace to complete is not given up after 15 s, the time a frozen renderer and a loaded runner can take', async ({}, testInfo) => {
  desktopOnly(testInfo);
  mock.timers.enable({ apis: ['setTimeout'] });
  try {
    const { browser, waiting, complete } = standInTracer(testInfo);
    await startBrowserTrace(browser, { CI: 'true' });
    const kept = keepBrowserTrace(browser, testInfo.outputPath('virtual-trace.json.gz'));
    await waiting.wait();
    mock.timers.tick(20000);
    complete();
    const result = await kept;
    expect(result.unavailable, 'the browser finished the trace 20 s after it was asked to end it').toBeUndefined();
    expect(result.file, JSON.stringify(result)).toBeTruthy();
  } finally {
    mock.timers.reset();
  }
});

test('a browser that never completes its trace is given up on at TRACE_COMPLETE_MS, not before, and the record says how long it waited', async ({}, testInfo) => {
  desktopOnly(testInfo);
  mock.timers.enable({ apis: ['setTimeout'] });
  try {
    const { browser, waiting } = standInTracer(testInfo);
    await startBrowserTrace(browser, { CI: 'true' });
    const kept = keepBrowserTrace(browser, testInfo.outputPath('never-trace.json.gz'));
    await waiting.wait();
    mock.timers.tick(TRACE_COMPLETE_MS - 1);
    // every microtask the tick set off has run once an immediate does
    await new Promise((resolve) => setImmediate(resolve));
    const pending = Symbol('pending');
    // clock: a race against a promise that is already settled: it answers in one turn of the microtask queue whether `kept` is still pending, a check of state and not a wait
    expect(await Promise.race([kept, Promise.resolve(pending)]), `still waiting 1 ms before ${TRACE_COMPLETE_MS} ms`).toBe(pending);
    mock.timers.tick(1);
    const result = await kept;
    expect(result.file).toBeUndefined();
    expect(result.unavailable).toBe(`the browser did not finish the trace within ${TRACE_COMPLETE_MS} ms`);
  } finally {
    mock.timers.reset();
  }
});

// Keyword: flight recorder (#575). Where the rings run (CI, or QUIRE_FLIGHT=1 for the worker) a frozen
// renderer's capture holds both written out; where they do not it says why, and nothing fails.
test('a frozen renderer\'s capture holds the flight recorder\'s kernel ring and Chrome\'s trace, or says why not (#575)', { tag: '@serial' }, async ({ page, browser, stallWatch }, testInfo) => {
  desktopOnly(testInfo);
  test.setTimeout(testInfo.timeout + NATIVE_MOST_MS);
  await page.setContent('<!doctype html><title>Frozen</title><p>Frozen</p>');
  for (let i = 0; i < 5; i += 1) await page.evaluate(() => 1);
  const pids = await rendererPids(browser);
  const capture = await frozen(pids, () => stallWatch.next(page));
  expect(capture.test, 'the capture names its test (G6 of #575)').toBe(testInfo.title);
  expect(capture.pageAgeMs, 'and the page\'s age at the capture, armed after (G5)').toBeGreaterThan(0);
  expect(capture.armedAfterMs).toBeGreaterThanOrEqual(0);
  expect(capture.flight, 'a frozen renderer\'s capture has the flight recorder\'s record').toBeTruthy();
  expect(capture.flight.error).toBeUndefined();
  for (const [name, ring] of [['kernel', capture.flight.kernel], ['browserTrace', capture.flight.browserTrace]]) {
    if (!wanted()) { expect(ring.unavailable, `${name} says it is not recording`).toMatch(/not recording/); continue; }
    if (ring.unavailable || ring.error) { expect(`${ring.unavailable || ring.error}`, `${name} says why it cannot`).toMatch(/\w{4}/); continue; }
    expect(ring.bytes, `${name} ring has content`).toBeGreaterThan(100);
  }
  if (capture.flight.kernel.file) {
    const seen = await ringSeen(capture.flight.kernel.file, { futex: /sys_futex/, wakeup: /sched_wakeup/ });
    expect(seen.futex, 'the kernel ring holds the run\'s futex calls').not.toBeNull();
    expect(seen.wakeup, 'and its wakeups').not.toBeNull();
  }
  if (capture.flight.browserTrace.file) {
    const trace = JSON.parse(gunzipSync(readFileSync(capture.flight.browserTrace.file)).toString());
    const events = trace.traceEvents || trace;
    expect(events.length, 'Chrome\'s trace holds events').toBeGreaterThan(100);
    expect(new Set(events.map((event) => event.cat)).size, 'of more than one category').toBeGreaterThan(1);
  }
  expect(summary(capture)).toContain('flight kernel ring');
  await expect.poll(() => page.evaluate(() => 1 + 1), { timeout: 0 }).toBe(2);
});

// Keyword: flight recorder. quire#1422: a renderer whose script ran 2.4 times slower than the others left a trace of Chrome's ring that could not
// say what V8 ran (no V8 category). The ring holds the CPU profiler's samples (the stacks of the JS and wasm functions each renderer ran) and the
// wasm module's compiles, so the trace kept for the next slow opening names what its time went to. The browser is one of the test's own, so the
// ring of the run's browser goes on as it was.
test('Chrome\'s ring holds what V8 ran: the samples of a page\'s script and of its wasm, and the wasm module\'s compile (quire#1422)', async ({ playwright, launchOptions }, testInfo) => {
  desktopOnly(testInfo);
  const browser = await playwright.chromium.launch(launchOptions);
  try {
    const started = await startBrowserTrace(browser, { QUIRE_FLIGHT: '1' });
    expect(started && started.session, JSON.stringify(started && started.unavailable)).toBeTruthy();
    const page = await browser.newPage();
    await page.setContent('<p>script</p>');
    // 200 calls of a million rounds: about 300 ms on a worker's machine, so the profiler (a sample every 0.2 to 1 ms) samples it many times
    const total = await page.evaluate(async (bytes) => {
      const { instance } = await WebAssembly.instantiate(new Uint8Array(bytes), {});
      function quireBusyScript() {
        let sum = 0;
        for (let call = 0; call < 200; call += 1) sum = (sum + instance.exports.f(1000000)) | 0;
        return sum;
      }
      return quireBusyScript();
    }, LOOP_MODULE);
    expect(typeof total, 'the script ran').toBe('number');
    const kept = await keepBrowserTrace(browser, testInfo.outputPath('browser-trace.json.gz'));
    expect(kept.file, JSON.stringify(kept)).toBeTruthy();
    const events = traceEvents(gunzipSync(readFileSync(kept.file)).toString());
    const frames = events.filter((event) => event.name === 'ProfileChunk').flatMap((event) => ((event.args.data.cpuProfile || {}).nodes || []).map((node) => node.callFrame));
    expect(frames.map((frame) => frame.functionName), 'the CPU profile samples the page\'s script').toContain('quireBusyScript');
    expect(frames.filter((frame) => frame.codeType === 'wasm').length, 'and the wasm it calls').toBeGreaterThan(0);
    const wasm = events.filter((event) => /wasm/.test(event.cat || '')).map((event) => event.name);
    expect(wasm, 'the module\'s compile').toContain('wasm.AsyncCompile');
    // and the reading written beside the trace (the failed test's attachment flight-browser-script): the page's thread, its script's stack the one sampled most
    expect(kept.scriptFile, JSON.stringify(kept)).toBe(`${kept.file}.script.json`);
    const script = JSON.parse(readFileSync(kept.scriptFile, 'utf8'));
    const busy = expectRecorded(script, BUSY_SCRIPT_SAMPLED);
    expect(script.wasm[busy.pid], 'the wasm events of the page\'s process').toEqual(expect.objectContaining({ 'wasm.AsyncCompile': 1 }));
  } finally {
    await browser.close();
  }
});

test('the kernel ring starts for a process tree, keeps its futex calls and wakeups, and is removed (#575)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const env = { CI: 'true' };
  const started = await startKernel(env);
  if (!started.instance) {
    // no tracefs, or sudo refused: said, not failed
    expect(started.error, 'the ring says why it did not start').toMatch(/\w{4}/);
    return;
  }
  try {
    expect(env.QUIRE_FLIGHT_INSTANCE).toBe(started.instance);
    // this process is the tree's root: its own waits and wakeups are the record (a worker's message is both)
    await page_free_work(testInfo);
    const out = testInfo.outputPath('kernel.txt.gz');
    const kept = await keepKernel(out, env);
    expect(kept.error, JSON.stringify(kept)).toBeUndefined();
    expect(kept.lines).toBeGreaterThan(0);
    const seen = await ringSeen(out, { header: /# the snapshot of the ring taken for this capture/, events: /sys_futex|sched_switch|sched_wakeup/, clock: /clock: mono/ });
    expect(seen.header).not.toBeNull();
    expect(seen.events).not.toBeNull();
    expect(seen.clock, 'timestamps are CLOCK_MONOTONIC (the clock of Chrome\'s trace)').not.toBeNull();
  } finally {
    const stopped = await stopKernel(started);
    expect(stopped.removed, JSON.stringify(stopped)).toBe(true);
  }
});

// run 48927501328 (evidence-real.spec.js:695): V8's profiler thread in every renderer (quire#1422) made the ring take 3 times main's events, so a snapshot
// outlasted its limit; its own switches, wakeups, signals and futex calls are not recorded, and a thread of another name doing the same is (quire#1427)
test('the kernel ring leaves out what V8\'s profiler thread does, and keeps a thread of another name doing the same (quire#1427, profiler thread)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const env = { CI: 'true' };
  const started = await startKernel(env);
  if (!started.instance) {
    expect(started.error, 'the ring says why it did not start').toMatch(/\w{4}/);
    return;
  }
  try {
    // two threads of a child (the ring follows this process's children), each named, each a timed futex wait and a signal to the main thread 300 times
    const threads = [
      'import ctypes, signal, threading',
      'libc = ctypes.CDLL(None)',
      'signal.signal(signal.SIGPROF, lambda *each: None)',
      'main = threading.get_ident()',
      'def run(name):',
      '    libc.prctl(15, name.encode(), 0, 0, 0)',
      '    event = threading.Event()',
      '    for _ in range(300):',
      '        event.wait(0.001)',
      '        signal.pthread_kill(main, signal.SIGPROF)',
      'each = [threading.Thread(target=run, args=(name,)) for name in ("v8:ProfEvntProc", "v8:Control")]',
      'for thread in each: thread.start()',
      'for thread in each: thread.join()',
    ].join('\n');
    const child = await test.step('the profiler threads run to their end', () => ended(testInfo, 'python3', ['-c', threads]));
    expect(child.status, String(child.stderr)).toBe(0);
    const out = testInfo.outputPath('kernel.txt.gz');
    const kept = await keepKernel(out, env);
    expect(kept.error, JSON.stringify(kept)).toBeUndefined();
    // read by what each event recorded, the names of a switch and of the woken task, and the sender of a signal (sent once the thread has its name):
    // a line's task is printed with the name its pid has when the ring is read, so a switch made before the thread took its name (`prev_comm=python3`)
    // is printed as the thread's (run 48931276275)
    const count = { 'v8:ProfEvntProc': 0, 'v8:Control': 0 };
    for (const line of gunzipSync(readFileSync(out)).toString('utf8').split('\n')) {
      for (const name of Object.keys(count)) {
        const recorded = new RegExp(`(prev_comm|next_comm)=${name} |sched_wakeup: comm=${name} |^\\s*${name}-\\d+ .*signal_generate:`);
        if (recorded.test(line)) count[name] += 1;
      }
    }
    expect(count['v8:Control'], 'the other thread\'s switches, wakeups and signals are kept').toBeGreaterThan(300);
    expect(count['v8:ProfEvntProc'], 'the profiler thread\'s are not').toBe(0);
  } finally {
    const stopped = await stopKernel(started);
    expect(stopped.removed, JSON.stringify(stopped)).toBe(true);
  }
});

// a little work in this process: timers and a worker thread's messages are futex waits and wakes
async function page_free_work(testInfo) {
  const { Worker } = await import('node:worker_threads');
  // clock: the worker's answer is awaited by eventOf on the next line, under the test's budget
  const worker = new Worker('require("worker_threads").parentPort.postMessage(1)', { eval: true });
  await eventOf(testInfo, worker, 'message', 'the worker answered');
  // clock: the worker has answered and is idle, so its thread stops at once: nothing in it can hold the stop
  await worker.terminate();
}

test('with neither CI nor QUIRE_FLIGHT, or with QUIRE_NO_RECORDER, nothing is recorded and the capture says so (#575)', async ({ browser }, testInfo) => {
  desktopOnly(testInfo);
  for (const env of [{}, { CI: 'true', QUIRE_NO_RECORDER: '1' }, { QUIRE_FLIGHT: '1', QUIRE_NO_RECORDER: '1' }]) {
    expect(wanted(env), JSON.stringify(env)).toBe(false);
    expect(await startKernel(env)).toBeNull();
    expect((await keepKernel(testInfo.outputPath('x.gz'), env)).unavailable).toMatch(/not recording/);
  }
  expect(wanted({ CI: 'true' })).toBe(process.platform === 'linux');
  expect(wanted({ QUIRE_FLIGHT: '1' })).toBe(process.platform === 'linux');
  expect(wanted({ CI: '0' })).toBe(false);
  expect(startBrowserTrace(browser, {})).toBeNull();
});

test('the run of the serial tests is told from the other by its command line, as gen-pwa passes it (#575)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  expect(serialRun(['node', 'playwright', 'test', '--project=x', '--grep', '@serial', 'e2e/a.spec.js'])).toBe(true);
  expect(serialRun(['test', '--grep=@serial'])).toBe(true);
  expect(serialRun(['test', '-g', '@serial'])).toBe(true);
  expect(serialRun(['test', '--grep-invert', '@serial'])).toBe(false);
  expect(serialRun(['test', '--grep-invert=@serial'])).toBe(false);
  expect(serialRun(['test', '--grep', 'dictionary'])).toBe(false);
  expect(serialRun(['test'])).toBe(false);
  expect(serialRun(['test', '--grep'])).toBe(false);
});

test('without gdb the capture of a frozen renderer says so and carries on', { tag: '@serial' }, async ({ page, browser, stallWatch }, testInfo) => {
  desktopOnly(testInfo);
  test.setTimeout(testInfo.timeout + NATIVE_MOST_MS);
  const kept = process.env.QUIRE_STALL_GDB;
  process.env.QUIRE_STALL_GDB = '/nonexistent/gdb';
  try {
    await page.setContent('<!doctype html><title>Frozen</title><p>Frozen</p>');
    const pids = await rendererPids(browser);
    const capture = await frozen(pids, () => stallWatch.next(page));
    expect(capture.native.unavailable).toMatch(/^native capture unavailable: gdb is not installed/);
    // the rest of the capture is what it is without the native side
    expect(capture.evaluate.answered).toBe(false);
    expect(capture.rendererCpu.length).toBeGreaterThan(0);
    expect(capture.verdict).toContain('blocked');
    expect(capture.native.renderers.every((renderer) => renderer.exe && renderer.kernel.tasks.length > 0 && !renderer.gdbStacks.ok)).toBe(true);
    // the fallback tools were asked in order; what none could give is said, with a reason
    for (const renderer of capture.native.renderers) {
      expect(renderer.fallbackStacks.tried.map((each) => each.tool)).toEqual(expect.arrayContaining(['eu-stack']));
      expect(renderer.userSpaceStacks).toMatch(/^(eu-stack|pstack|not available: .+)$/);
      for (const each of renderer.fallbackStacks.tried) if (!each.ok) expect(each.note).toMatch(/^not available: /);
      // one stack per kernel thread at most
      if (renderer.userSpaceStacks === 'eu-stack') {
        const text = renderer.fallbackStacks.tried.find((each) => each.ok).text;
        const blocks = text.match(/^TID \d+:/mg) || [];
        expect(blocks.length, `eu-stack gave ${blocks.length} thread blocks for ${renderer.kernel.tasks.length} kernel threads`).toBeLessThanOrEqual(renderer.kernel.tasks.length);
        expect(blocks, 'the main thread (TID = pid) has a block').toContain(`TID ${renderer.pid}:`);
        expect(text).toMatch(/^#0\s+0x[0-9a-f]+ \S+/m);
      }
    }
  } finally {
    if (kept === undefined) delete process.env.QUIRE_STALL_GDB; else process.env.QUIRE_STALL_GDB = kept;
  }
});

/** A directory with an executable stand-in for a stack tool, first on PATH while `during` runs. */
async function withTools(tools, during) {
  const directory = mkdtempSync(join(tmpdir(), 'stack-tool-stubs-'));
  const kept = process.env.PATH;
  try {
    for (const [name, script] of Object.entries(tools)) { writeFileSync(join(directory, name), `#!/bin/sh\n${script}\n`); chmodSync(join(directory, name), 0o755); }
    process.env.PATH = `${directory}${delimiter}${kept}`;
    return await during();
  } finally {
    process.env.PATH = kept;
    rmSync(directory, { recursive: true, force: true });
  }
}

const NO_GDB = '/nonexistent/gdb';

test('without gdb the stacks come from eu-stack, else pstack, else the capture says why none can', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const hung = spawn('sleep', ['300'], { stdio: 'ignore' });
  const kept = process.env.QUIRE_STALL_GDB;
  process.env.QUIRE_STALL_GDB = NO_GDB;
  try {
    await started(testInfo, hung);   // the program is running, not on its way to it
    const FRAMES = 'echo "PID $2 - process"; echo "TID $2:"; echo "#0  0x00007f0000001000 - /lib/libc.so.6 + 0x1000 nanosleep"; echo "#1  0x0000555500002000 - /usr/bin/sleep + 0x2000 main"';
    // eu-stack answers: it is used, pstack is not asked
    const first = await withTools({ 'eu-stack': FRAMES, pstack: 'echo "#0 pstack should not run"' }, () => nativeStacks([{ pid: hung.pid }], nativeScope()));
    expect(first.renderers[0].userSpaceStacks).toBe('eu-stack');
    expect(first.renderers[0].fallbackStacks.tried.map((each) => each.tool)).toEqual(['eu-stack']);
    expect(first.renderers[0].fallbackStacks.tried[0].text).toContain('nanosleep');
    // eu-stack fails (ptrace refused), pstack answers
    const second = await withTools({ 'eu-stack': 'echo "eu-stack: cannot attach to process: Operation not permitted" >&2; exit 1', pstack: 'echo "#0  0x00007f0000001000 in nanosleep ()"' }, () => nativeStacks([{ pid: hung.pid }], nativeScope()));
    expect(second.renderers[0].userSpaceStacks).toBe('pstack');
    const [failed, answered] = second.renderers[0].fallbackStacks.tried;
    expect(failed.ok).toBe(false);
    expect(failed.note).toMatch(/^not available: eu-stack gave no stacks: .*Operation not permitted/);
    expect(answered.ok).toBe(true);
    // both fail: the entry says why, and nothing throws
    const third = await withTools({ 'eu-stack': 'exit 3', pstack: 'echo nothing to show' }, () => nativeStacks([{ pid: hung.pid }], nativeScope()));
    expect(third.error).toBeUndefined();
    expect(third.renderers[0].userSpaceStacks).toMatch(/^not available: gdb \(gdb is not installed\); not available: eu-stack gave no stacks.*; not available: pstack gave no stacks/);
    // the kernel's view and the maps are there whatever the tools said
    expect(third.renderers[0].kernel.tasks.length).toBeGreaterThan(0);
    expect(third.renderers[0].mapsError).toBeUndefined();
    expect(third.renderers[0].modules.length).toBeGreaterThan(0);
  } finally {
    hung.kill('SIGKILL');
    if (kept === undefined) delete process.env.QUIRE_STALL_GDB; else process.env.QUIRE_STALL_GDB = kept;
  }
});

/** Whether this machine has the tool: the tests of the real ones skip, saying so, where it does not. */
const installed = (tool) => whichExecutable(tool) !== null;

test('a stack tool that prints frames and exits 1, or prints pstack\'s lines, has given its stacks', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const hung = spawn('sleep', ['300'], { stdio: 'ignore' });
  const kept = process.env.QUIRE_STALL_GDB;
  process.env.QUIRE_STALL_GDB = NO_GDB;
  try {
    await started(testInfo, hung);   // the program is running, not on its way to it
    const UNWOUND = 'echo "TID $2:"; echo "#0  0x00007f0000001000 nanosleep - /lib/libc.so.6"; echo "eu-stack: tid 9: no matching address range" >&2; exit 1';
    const partial = await withTools({ 'eu-stack': UNWOUND, pstack: 'echo "#0 pstack should not run"' }, () => nativeStacks([{ pid: hung.pid }], nativeScope()));
    expect(partial.renderers[0].userSpaceStacks, 'frames with exit code 1 are stacks').toBe('eu-stack');
    expect(partial.renderers[0].fallbackStacks.tried[0].exitCode).toBe(1);
    const PSTACK = 'echo ""; echo "$1: sleep 300"; echo "(No symbols found)"; echo "0x7effb28ecb7a: ????"; echo "0x7effb28f9b27: ???? (c000, 100000010600000) + 60"';
    const lines = await withTools({ 'eu-stack': 'exit 3', pstack: PSTACK }, () => nativeStacks([{ pid: hung.pid }], nativeScope()));
    expect(lines.renderers[0].userSpaceStacks, 'pstack\'s own frame lines are stacks').toBe('pstack');
    const none = await withTools({ 'eu-stack': 'exit 3', pstack: 'echo "(No symbols found)"; echo "ptrace: Input/output error can\'t read target." >&2; exit 1' }, () => nativeStacks([{ pid: hung.pid }], nativeScope()));
    expect(none.renderers[0].userSpaceStacks).toMatch(/^not available: gdb .*pstack gave no stacks: ptrace: Input\/output error/);
  } finally {
    hung.kill('SIGKILL');
    if (kept === undefined) delete process.env.QUIRE_STALL_GDB; else process.env.QUIRE_STALL_GDB = kept;
  }
});

test('the real eu-stack and pstack give the stacks of a hung process when gdb does not', async ({}, testInfo) => {
  desktopOnly(testInfo);
  test.skip(!installed('eu-stack') || !installed('pstack'), 'eu-stack (elfutils) and pstack are not both installed on this machine');
  const hung = spawn('sleep', ['300'], { stdio: 'ignore' });
  const kept = process.env.QUIRE_STALL_GDB;
  process.env.QUIRE_STALL_GDB = NO_GDB;
  try {
    await started(testInfo, hung);   // the program is running, not on its way to it
    const real = await nativeStacks([{ pid: hung.pid }], nativeScope());
    if (real.renderers[0].userSpaceStacks.startsWith('not available') && CANNOT_ATTACH.test(real.renderers[0].fallbackStacks.tried.map((each) => each.stderr).join('\n'))) unavailable('the kernel does not let this user attach');
    expect(real.renderers[0].userSpaceStacks).toBe('eu-stack');
    expect(real.renderers[0].fallbackStacks.tried[0].text).toMatch(/^#0\s+0x[0-9a-f]+ \S*nanosleep/m);
    const handed = await withTools({ 'eu-stack': 'exit 3' }, () => nativeStacks([{ pid: hung.pid }], nativeScope()));
    expect(handed.renderers[0].userSpaceStacks).toBe('pstack');
    expect(handed.renderers[0].fallbackStacks.tried[1].text).toMatch(/^0x[0-9a-f]+: /m);
  } finally {
    hung.kill('SIGKILL');
    if (kept === undefined) delete process.env.QUIRE_STALL_GDB; else process.env.QUIRE_STALL_GDB = kept;
  }
});

test('the browser and GPU processes are asked for their stacks by the fallback tools, and a utility process is not (#575)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const hung = spawn('sleep', ['300'], { stdio: 'ignore' });
  const browser = spawn('sleep', ['300'], { stdio: 'ignore' });
  const gpu = spawn('sleep', ['300'], { stdio: 'ignore' });
  const utility = spawn('sleep', ['300'], { stdio: 'ignore' });
  const kept = process.env.QUIRE_STALL_GDB;
  process.env.QUIRE_STALL_GDB = NO_GDB;
  try {
    await started(testInfo, utility);   // the program is running, not on its way to it
    const FRAMES = 'echo "TID $2:"; echo "#0  0x00007f0000001000 nanosleep - /lib/libc.so.6"; echo "#1  0x0000555500002000 main - /usr/bin/sleep"';
    const others = [
      { pid: browser.pid, type: 'browser', cpuSeconds: 0 },
      { pid: gpu.pid, type: 'GPU', cpuSeconds: 0 },
      { pid: utility.pid, type: 'utility', cpuSeconds: 0 },
    ];
    const found = await withTools({ 'eu-stack': FRAMES, pstack: 'echo "#0 pstack should not run"' }, () => nativeStacks([{ pid: hung.pid }], nativeScope(), null, others));
    const entry = (pid) => found.browserProcesses.find((each) => each.pid === pid);
    expect(found.renderers[0].userSpaceStacks).toBe('eu-stack');
    expect(entry(browser.pid).userSpaceStacks, 'the browser process: eu-stack answered').toBe('eu-stack');
    expect(entry(gpu.pid).userSpaceStacks, 'the GPU process: eu-stack answered').toBe('eu-stack');
    expect(entry(gpu.pid).fallbackStacks.tried.map((each) => each.tool)).toEqual(['eu-stack']);
    expect(entry(gpu.pid).fallbackStacks.tried[0].text).toContain('nanosleep');
    expect(entry(utility.pid).userSpaceStacks, 'a utility process is not asked').toBeUndefined();
    expect(entry(utility.pid).fallbackStacks).toBeUndefined();
    const none = await withTools({ 'eu-stack': 'exit 3', pstack: 'echo nothing to show' }, () => nativeStacks([], nativeScope(), null, others.slice(0, 1)));
    expect(none.error).toBeUndefined();
    expect(none.browserProcesses[0].userSpaceStacks).toMatch(/^not available: eu-stack gave no stacks.*; not available: pstack gave no stacks/);
  } finally {
    hung.kill('SIGKILL');
    browser.kill('SIGKILL');
    gpu.kill('SIGKILL');
    utility.kill('SIGKILL');
    if (kept === undefined) delete process.env.QUIRE_STALL_GDB; else process.env.QUIRE_STALL_GDB = kept;
  }
});

test('the real eu-stack gives a browser or GPU process\'s stacks, and leaves the process running (#575)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  test.skip(!installed('eu-stack'), 'eu-stack (elfutils) is not installed on this machine');
  const browser = spawn('sleep', ['300'], { stdio: 'ignore' });
  const gpu = spawn('sleep', ['300'], { stdio: 'ignore' });
  const kept = process.env.QUIRE_STALL_GDB;
  process.env.QUIRE_STALL_GDB = NO_GDB;
  try {
    await started(testInfo, gpu);   // the program is running, not on its way to it
    const found = await nativeStacks([], nativeScope(), null, [{ pid: browser.pid, type: 'browser', cpuSeconds: 0 }, { pid: gpu.pid, type: 'GPU', cpuSeconds: 0 }]);
    expect(found.browserProcesses.length).toBe(2);
    for (const other of found.browserProcesses) {
      if (other.userSpaceStacks.startsWith('not available') && CANNOT_ATTACH.test(other.fallbackStacks.tried.map((each) => each.stderr).join('\n'))) unavailable('the kernel does not let this user attach');
      expect(other.userSpaceStacks).toBe('eu-stack');
      expect(other.fallbackStacks.tried[0].text).toMatch(/^#0\s+0x[0-9a-f]+ \S*nanosleep/m);
      expect(stateOf(other.pid), 'the process is left running, not stopped').toMatch(/^[SR]$/);
    }
  } finally {
    browser.kill('SIGKILL');
    gpu.kill('SIGKILL');
    if (kept === undefined) delete process.env.QUIRE_STALL_GDB; else process.env.QUIRE_STALL_GDB = kept;
  }
});

test('a renderer\'s cgroup files and the kernel\'s log lines are read, and say why when they cannot be (#575)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const root = mkdtempSync(join(tmpdir(), 'stall-cgroup-'));
  const kept = process.env.PATH;
  try {
    const procRoot = join(root, 'proc');
    const cgroupRoot = join(root, 'cgroup');
    const directory = join(cgroupRoot, 'user.slice', 'renderer.scope');
    mkdirSync(directory, { recursive: true });
    mkdirSync(join(procRoot, '4242'), { recursive: true });
    writeFileSync(join(procRoot, '4242', 'cgroup'), '0::/user.slice/renderer.scope\n');
    writeFileSync(join(directory, 'memory.events'), 'low 0\nhigh 0\nmax 0\noom 1\noom_kill 1\n');
    writeFileSync(join(directory, 'memory.current'), '123456\n');
    writeFileSync(join(directory, 'cpu.stat'), `usage_usec 9\nnr_throttled 3\nthrottled_usec 700\n${'x'.repeat(READ_MOST)}`);
    writeFileSync(join(directory, 'cgroup.freeze'), '1\n');
    const found = cgroupEvidence(4242, { proc: procRoot, cgroup: cgroupRoot });
    expect(found.path).toBe('/user.slice/renderer.scope');
    expect(found.files['memory.events']).toContain('oom_kill 1');
    expect(found.files['memory.current']).toBe('123456');
    expect(found.files['cgroup.freeze']).toBe('1');
    expect(found.files['memory.max']).toMatch(/^unavailable: ENOENT/);
    expect(found.files['cpu.stat'].length, 'a file is read to READ_MOST bytes at most').toBeLessThanOrEqual(READ_MOST);
    mkdirSync(join(procRoot, '4243'), { recursive: true });
    writeFileSync(join(procRoot, '4243', 'cgroup'), '1:cpu:/\n');
    expect(cgroupEvidence(4243, { proc: procRoot, cgroup: cgroupRoot }).unavailable).toMatch(/^unavailable: no cgroup v2 line/);
    expect(cgroupEvidence(4244, { proc: procRoot, cgroup: cgroupRoot }).unavailable).toMatch(/^unavailable: \/proc\/4244\/cgroup: ENOENT/);
    const real = cgroupEvidence(process.pid);
    expect(real.unavailable || typeof real.path, 'the real cgroup is read or its reason is said').toBeTruthy();
    if (!real.unavailable) for (const value of Object.values(real.files)) expect(typeof value).toBe('string');
    const logFile = join(root, 'dmesg.txt');
    writeFileSync(logFile, [
      ...Array.from({ length: 230 }, (_, index) => `[${index}.0] Out of memory: Killed process ${index} (renderer)`),
      '[300.0] an ordinary line',
      '[301.0] INFO: task x:9 blocked for more than 120 seconds.',
      '',
    ].join('\n'));
    const log = await withTools({ dmesg: `cat ${logFile}` }, () => kernelLog(nativeScope()));
    if (log.unavailable) unavailable(log.unavailable);
    expect(log.matched).toBe(231);
    expect(log.lines.length).toBe(KERNEL_LOG_LINES);
    expect(log.lines[0]).toContain('Killed process 31 ');
    expect(log.lines.at(-1)).toContain('blocked for more than 120 seconds');
    const realLog = await kernelLog(nativeScope());
    expect(realLog.unavailable || Array.isArray(realLog.lines), 'the real kernel log is read or its reason is said').toBeTruthy();
  } finally {
    process.env.PATH = kept;
    rmSync(root, { recursive: true, force: true });
  }
});

test('a hung stand-in process is read through the same path: its library frames are named', async ({}, testInfo) => {
  desktopOnly(testInfo);
  // a process that is hung for good (it sleeps), in the same sudo and gdb path as a renderer
  const hung = spawn('sleep', ['300'], { stdio: 'ignore' });
  try {
    await started(testInfo, hung);   // the program is running, not on its way to it
    const found = await nativeStacks([{ pid: hung.pid }], nativeScope());
    if (found.unavailable) unavailable(found.unavailable);
    const stacks = found.renderers[0].gdbStacks;
    if (cannotAttach(stacks)) unavailable(`gdb cannot attach on this machine: ${stacks.stderr}`);
    expect(stacks.ok, `${stacks.error} ${stacks.stderr}`).toBe(true);
    expectLibraryFramesNamed(stacks.mainThread.frames);
    expect(stacks.mainThread.frames[0].text, 'the first frame is the sleep').toMatch(/nanosleep/);
  } finally {
    hung.kill('SIGKILL');
  }
});

// quire#1637, keyword: one tracer. gen-pwa test's own hang evidence attaches a gdb to the renderer this capture attaches to, and the kernel lets one tracer
// in: the second gdb is refused, exits 0 and lists no thread. The holder here stays attached until the capture's gdb has ended once (the stand-in lets it go), so
// the refusal always happens, and only a capture that attaches again has the stacks.
test('a process another gdb is attached to has its stacks taken once that gdb lets go (quire#1637)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const real = whichExecutable('gdb');
  if (!real) unavailable('gdb is not installed');
  const directory = mkdtempSync(join(tmpdir(), 'gdb-held-'));
  const hold = join(directory, 'hold');
  const refusal = join(directory, 'refusal');
  const stand = join(directory, 'gdb');
  await ended(testInfo, 'mkfifo', [hold]);
  writeFileSync(stand, `#!/bin/sh\ncase " $* " in *" -p "*) ;; *) exec ${real} "$@" ;; esac\n[ -e ${refusal} ] && exec ${real} "$@"\n${real} "$@" 2> ${refusal}\ncat ${refusal} >&2\necho > ${hold}\n`);
  chmodSync(stand, 0o755);
  const kept = process.env.QUIRE_STALL_GDB;
  process.env.QUIRE_STALL_GDB = stand;
  const target = spawn('sleep', ['300'], { stdio: 'ignore' });
  try {
    await started(testInfo, target);
    process.kill(target.pid, 'SIGSTOP');   // the group stop of the frozen renderer
    const attach = [real, '-batch', '-nx', '-q', '-iex', 'set debuginfod enabled off', '-p', String(target.pid), '-ex', 'echo held\\n', '-ex', `shell cat ${hold}`];
    const holder = process.getuid() === 0 ? spawn(attach[0], attach.slice(1)) : spawn('sudo', ['-n', ...attach]);
    let said = '';
    let over = false;
    holder.stderr.on('data', (chunk) => { said += chunk; });
    const heard = untilEvent(testInfo, {
      ready: () => (said.includes('held\n') || over ? true : undefined),
      subscribe: (wake) => { const note = (chunk) => { said += chunk; wake(); }; holder.stdout.on('data', note); whenEnded(holder, () => { over = true; wake(); }); return () => holder.stdout.off('data', note); },
      what: 'the other gdb is attached',
      describe: () => said,
    });
    await heard;
    if (cannotAttach({ stderr: said })) unavailable(`gdb cannot attach on this machine: ${said}`);
    expect(over, `the other gdb holds the process: ${said}`).toBe(false);
    const found = await nativeStacks([{ pid: target.pid }], nativeScope());
    expect(readFileSync(refusal, 'utf8'), 'the first attach was refused').toContain('is already traced by process');
    const stacks = found.renderers[0].gdbStacks;
    expect(stacks.threadCount, `gdb: ${stacks.text} ${stacks.stderr}`).toBe(1);
    expect(stacks.ok).toBe(true);
    expect(found.renderers[0].userSpaceStacks).toBe('gdb');
  } finally {
    if (kept === undefined) delete process.env.QUIRE_STALL_GDB; else process.env.QUIRE_STALL_GDB = kept;
    target.kill('SIGKILL');
    rmSync(directory, { recursive: true, force: true });
  }
});

/** The native stacks of a sleeping process, and its pid, taken with a gdb that only runs these lines of shell. */
async function stacksBy(testInfo, lines) {
  const directory = mkdtempSync(join(tmpdir(), 'gdb-printed-'));
  const stand = join(directory, 'gdb');
  writeFileSync(stand, `#!/bin/sh\n${lines}\n`);
  chmodSync(stand, 0o755);
  const kept = process.env.QUIRE_STALL_GDB;
  process.env.QUIRE_STALL_GDB = stand;
  const target = spawn('sleep', ['300'], { stdio: 'ignore' });
  try {
    await started(testInfo, target);
    return { native: await nativeStacks([{ pid: target.pid }], nativeScope()), pid: target.pid };
  } finally {
    if (kept === undefined) delete process.env.QUIRE_STALL_GDB; else process.env.QUIRE_STALL_GDB = kept;
    target.kill('SIGKILL');
    rmSync(directory, { recursive: true, force: true });
  }
}

test('a gdb that lists no thread is a failure whose text holds what gdb printed (quire#1637)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const { native } = await stacksBy(testInfo, 'echo "No threads."\necho "warning: said on stderr" >&2');
  expect(native.renderers[0].gdbStacks.ok).toBe(false);
  const text = summary({ reason: 'frozen', url: 'about:blank', native });
  expect(text).toContain('gdb failed (gdb listed no thread), 0 threads');
  expect(text).toContain('gdb stdout: No threads.');
  expect(text).toContain('gdb stderr: warning: said on stderr');
});

test('the main thread of a process that has not loaded its threads library is read (quire#1637)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  // the last argument of the capture's gdb is the pid
  const { native, pid } = await stacksBy(testInfo, 'for pid; do :; done\necho "Thread 1 (process $pid \\"sleep\\"):"\necho "#0  0x0000000000000001 in _start () from /lib64/ld-linux-x86-64.so.2"');
  const stacks = native.renderers[0].gdbStacks;
  expect(stacks.mainThread, stacks.text).toMatchObject({ lwp: pid, name: 'sleep' });
  expect(stacks.mainThread.frames.length).toBe(1);
  expect(stacks.ok).toBe(true);
});

// quire#1424: a signal that reaches a process while gdb runs a call in it (here a SIGCONT, which a stack tool's detach or a resume sends)
// stops gdb inside the call. gdb's default leaves the process in the called function, detaches, and the process runs on from a frame no
// code made: it died, and a renderer under a test's timeout ended the test `failed` ("Target crashed") before the timeout. The signal is
// made by gdb itself at the one call the capture makes, a hook of generate-core-file in a gdb stand-in, so no time decides the order.
test('a signal that reaches a process in gdb\'s call leaves it as it was, and the call is counted as failed (quire#1424)', async ({}, testInfo) => {
  desktopOnly(testInfo);
  const real = whichExecutable('gdb');
  if (!real || !whichExecutable('prlimit')) unavailable('gdb or prlimit is not installed');
  const directory = mkdtempSync(join(tmpdir(), 'gdb-signal-'));
  const hook = join(directory, 'hook.gdb');
  const stand = join(directory, 'gdb');
  // SIGCONT is 18 on Linux, the platform the capture runs on (it reads /proc)
  writeFileSync(hook, 'define hook-generate-core-file\ncall (int)raise(18)\nend\n');
  writeFileSync(stand, `#!/bin/sh\nexec ${real} -iex 'source ${hook}' "$@"\n`);
  chmodSync(stand, 0o755);
  const kept = process.env.QUIRE_STALL_GDB;
  process.env.QUIRE_STALL_GDB = stand;
  // a process that answers a line it is given, so that what is left of it is asked of it, not slept on
  const target = spawn(process.execPath, ['-e', "process.stdin.on('data', (line) => process.stdout.write('echo ' + line)); console.log('ready')"], { stdio: ['pipe', 'pipe', 'inherit'] });
  const lines = [];
  const waiters = [];
  target.stdout.on('data', (chunk) => { lines.push(...chunk.toString().split('\n').filter(Boolean)); for (const wake of waiters.splice(0)) wake(); });
  let exitedHow;
  whenEnded(target, (code, signal) => { exitedHow = `exited (code ${code}, signal ${signal})`; for (const wake of waiters.splice(0)) wake(); });
  const lineWith = (text) => untilEvent(testInfo, {
    ready: () => { if (lines.includes(text)) return true; if (exitedHow) throw new Error(`the process ${exitedHow} while the test waited for "${text}"`); return undefined; },
    subscribe: (wake) => { let live = true; const hook = () => { if (live) { wake(); waiters.push(hook); } }; waiters.push(hook); return () => { live = false; }; },
    what: `the process wrote "${text}"`,
    describe: () => `lines ${JSON.stringify(lines)}`,
  });
  try {
    await lineWith('ready');
    const found = await nativeStacks([{ pid: target.pid }], nativeScope(), (pid) => join(directory, `core-${pid}`));
    if (found.unavailable) unavailable(found.unavailable);
    const stacks = found.renderers[0].gdbStacks;
    if (cannotAttach(stacks)) unavailable(`gdb cannot attach on this machine: ${stacks.stderr}`);
    expect(stacks.ok, `${stacks.error} ${stacks.stderr}`).toBe(true);
    expect(stacks.coreCallsFailed, `the call the signal stopped is counted: ${stacks.stderr}`).toBe(1);
    expect(found.renderers[0].core.kept, 'a core made with the call failed is not kept').toBe(false);
    // the process is as it was: it takes a line and answers it
    target.stdin.write('ping\n');
    await lineWith('echo ping');
  } finally {
    if (kept === undefined) delete process.env.QUIRE_STALL_GDB; else process.env.QUIRE_STALL_GDB = kept;
    target.kill('SIGKILL');
    rmSync(directory, { recursive: true, force: true });
  }
});

test('the core of a really hung renderer is bounded, kept compressed and opens in gdb with the stack the capture gave', { tag: '@serial' }, async ({ page, stallWatch }, testInfo) => {
  desktopOnly(testInfo);
  test.setTimeout(testInfo.timeout + NATIVE_MOST_MS);
  // the hang the real freeze is (idle, no answer, an untimed futex wait; seen on a hosted runner as the
  // runner user through sudo: gdb stopped it 0.7 s, a 758 MB core, 15 MB gzipped), not a SIGSTOP (no core of that)
  const hung = await hangPage(page, stallWatch);
  let capture;
  try {
    capture = await stallWatch.next(page);
  } finally {
    hung.release();
  }
  expect(capture.evaluate.answered).toBe(false);
  expect(capture.presumedBusy).toBeUndefined();
  if (capture.native.unavailable) unavailable(capture.native.unavailable);
  const renderer = capture.native.renderers.find((each) => each.gdbStacks && each.core);
  expect(renderer, 'a renderer has native stacks and a core to say').toBeTruthy();
  if (cannotAttach(renderer.gdbStacks)) unavailable(`gdb cannot attach on this machine: ${renderer.gdbStacks.stderr}`);
  expect(renderer.gdbStacks.ok).toBe(true);
  // a core not kept (no prlimit, a call that could not run, a cap, the disk) is the machine's, not the
  // code's: the test says so and skips
  if (!renderer.core.kept) unavailable(`no core was kept on this machine: ${JSON.stringify(renderer.core)}`);
  expect(renderer.core.bytes).toBeLessThanOrEqual(CORE_MAX_BYTES);
  expect(renderer.core.gzBytes).toBeLessThanOrEqual(CORE_GZ_MAX_BYTES);
  const coreFacts = `${renderer.core.bytes} bytes, ${renderer.core.gzBytes} gzipped, gdb stopped the renderer ${renderer.gdbStacks.ms} ms, gzip ${renderer.core.gzipMs} ms`;
  testInfo.annotations.push({ type: 'core', description: coreFacts });
  console.error(`[stall-core] ${coreFacts}`);
  // the core opens later with the binary it names, its thread 1 is the process's main thread (the pid is
  // its LWP), and it gives the stack the live gdb gave
  const raw = testInfo.outputPath('opened.core');
  const unpacked = await test.step('gzip -dc of the core', () => ended(testInfo, 'sh', ['-c', 'gzip -dc "$1" > "$2"', 'sh', renderer.core.file, raw]));
  expect(unpacked.status).toBe(0);
  const opened = await test.step('gdb opens the core', () => ended(testInfo, 'gdb', ['-batch', '-nx', '-q', '-iex', 'set debuginfod enabled off', '-ex', 'thread 1', '-ex', 'info threads', '-ex', 'bt 3', renderer.exe, raw]));
  unlinkSync(raw);
  expect(opened.stdout + opened.stderr).toContain('#0');
  expect(opened.stdout, 'thread 1 of the core is the main thread').toMatch(new RegExp(`\\* 1\\s+Thread \\S+ \\(LWP ${renderer.pid}\\)`));
  const live = renderer.gdbStacks.mainThread.frames[0].pc;
  expect(opened.stdout, 'the core\'s main thread is where the live one was').toContain(live.replace(/^0x0*/, ''));
  await expect.poll(() => page.evaluate(() => 1 + 1), { timeout: 0 }).toBe(2);
});

/** A second, idle page of the browser in a context of its own, so a renderer of its own: { context, page, pids }. */
async function otherPage(browser) {
  const before = await rendererPids(browser);
  const context = await browser.newContext();   // watched at once, like the test's
  const page = await context.newPage();
  await page.setContent(IDLE_PAGE);
  const pids = (await rendererPids(browser)).filter((pid) => !before.includes(pid));
  expect(pids.length, 'a renderer of its own').toBe(1);
  return { context, page, pids };
}

// A busy page captured next to another healthy page, which answers throughout and is not attached to: what makes it so is
// what the capture chose (no renderer attached to, the other one among those it read), never what the other renderer did
// over the window (quire#1488, keyword: window). The capture attaches to nothing once a renderer is busy (`busyRenderers`: its
// main thread began fewer than BUSY_SLEEPS_MOST sleeps and was runnable at the last read, keyword: main thread sleeps),
// and the busy page's is, however the other one's main thread is read: idle and asleep in the first case, and in the
// second working 40 ms of every 50 between its answers, so runnable at some reads, and it still answers and is not attached to
const healthyPages = [
  ['a busy page next to an idle healthy one: nothing is attached, the idle page answers throughout', null],
  ['a busy page next to a healthy one that works between its answers: nothing is attached, it answers throughout',
    'setInterval(() => { const end = performance.now() + 40; while (performance.now() < end); }, 50)'],
];
for (const [title, work] of healthyPages) {
  test(title, { tag: '@serial' }, async ({ page, browser, stallWatch }, testInfo) => {
    desktopOnly(testInfo);
    await page.setContent(BUSY_PAGE);
    const other = await otherPage(browser);
    try {
      if (work) await other.page.evaluate(work);
      const session = await stallWatch.session(page);
      await session.send('Runtime.evaluate', { expression: BUSY_FOR_12_S });
      // the other page is asked all the while the busy page is captured, and answers every time
      let answered = 0;
      let capture;
      stallWatch.next(page).then((found) => { capture = found; });
      while (!capture) {
        expect(await other.page.evaluate(() => 1)).toBe(1);
        answered += 1;
        // one question every 100 ms, the sampler of this test
        await lasting(100);
      }
      expect(capture.native, 'the busy page is presumed busy, so no renderer is attached to').toBeUndefined();
      expect(capture.presumedBusy).toContain('presumed busy');
      expect(answered, 'the other page answered while the busy page was captured').toBeGreaterThan(2);
      // the capture read the other page's renderer, and (no native step above) attached to none (keyword: window)
      expect(capture.rendererCpu.map((process) => process.pid), 'the capture read the other renderer').toContain(other.pids[0]);
      await expect.poll(() => page.evaluate(() => 1 + 1), { timeout: 0 }).toBe(2);
    } finally {
      await other.context.close();
    }
  });
}

test('a frozen page next to an idle healthy one: every idle renderer is attached to (collateral)', { tag: '@serial' }, async ({ page, browser, stallWatch }, testInfo) => {
  desktopOnly(testInfo);
  test.setTimeout(testInfo.timeout + NATIVE_MOST_MS);
  await page.setContent('<!doctype html><title>Frozen</title><p>Frozen</p>');
  const frozenPids = await rendererPids(browser);
  const other = await otherPage(browser);
  try {
    const capture = await frozen(frozenPids, () => stallWatch.next(page));
    expect(capture.presumedBusy).toBeUndefined();
    expectNativeStacks(capture, frozenPids);
    // documented: the idle page's renderer, which is not busy either (asleep at the last read), is attached to as well
    expect(capture.native.renderers.map((renderer) => renderer.pid)).toContain(other.pids[0]);
  } finally {
    await other.context.close();
  }
});

/**
 * Hangs a page's main thread the way a freeze does, with no SIGSTOP (a group-stopped process can run
 * no call, so it gets no core): a synchronous XHR to a local server that never answers, which leaves
 * the main thread blocked and idle in an untimed wait. { release } lets it go (the request fails).
 */
async function hangPage(page, stallWatch) {
  const held = new Set();
  const server = createServer(() => { /* never answers */ });
  server.on('connection', (socket) => held.add(socket));
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();
  await page.setContent(HUNG_PAGE);
  const session = await stallWatch.session(page);
  await session.send('Runtime.evaluate', { expression: hungRequest(port) });
  return { release() { for (const socket of held) socket.destroy(); server.close(); } };
}

/** The state letter of a process (R, S, T stopped, t traced), or null when it is gone. */
function stateOf(pid) {
  try { const stat = readFileSync(`/proc/${pid}/stat`, 'utf8'); return stat.slice(stat.lastIndexOf(')') + 2, stat.lastIndexOf(')') + 3); } catch (gone) { return null; }
}

test('teardown ends a gdb attached to a hung renderer: gdb lets go and the renderer runs again', { tag: '@serial' }, async ({ page, browser, stallWatch }, testInfo) => {
  desktopOnly(testInfo);
  stallWatch.state.cutOnPurpose = 'whole capture'; // this test ends the whole capture itself (a gdb that stays), before it keeps anything: nothing of it is owed
  test.setTimeout(testInfo.timeout + NATIVE_MOST_MS);
  const real = (await ended(testInfo, 'sh', ['-c', 'command -v gdb'])).stdout.trim();
  if (!real) unavailable('gdb is not installed on this machine');
  // A gdb that is the real one, attached to the renderer, and then stays (a `shell sleep` after its
  // commands), named by QUIRE_STALL_GDB (an absolute path: the capture runs it under sudo, whose PATH is
  // not this process's). A shell script, written here, because it must run as root under sudo's own PATH,
  // where node is not (a runner's node lives under its tool cache) and /bin/sh always is, and no existing
  // program does this: gdb itself has to be attached when the teardown ends it.
  const shim = testInfo.outputPath('staying-gdb');
  mkdirSync(shim, { recursive: true });
  const standIn = `${shim}/gdb`;
  // this test's own number in the stay's command (`sleep <marker>`), so what it looks for and kills is
  // what it started, never another run's or another checkout's
  const marker = 100000 + Math.floor(Math.random() * 899999);
  // The stand-in leaves out the capture's core commands (the madvise calls and generate-core-file): the
  // stay runs after every `-ex`, and a core of a CI renderer took until `timeout -s KILL` ended gdb
  // (run 39716613681: 748 MB written at 32 s), before the stay, so no gdb was left to find (#807, e2e
  // keyword stall-capture). This test is about teardown ending a gdb that is attached; cores have their own tests.
  writeFileSync(standIn, [
    '#!/bin/sh',
    `[ "$1" = --version ] && exec ${real} --version`,
    'remaining=$#',
    'while [ "$remaining" -gt 0 ]; do',
    '  argument=$1; shift; remaining=$((remaining - 1))',
    '  if [ "$argument" = -ex ] && [ "$remaining" -gt 0 ]; then',
    '    command=$1; shift; remaining=$((remaining - 1))',
    '    case "$command" in',
    "      generate-core-file*|'call (int)madvise'*) continue ;;",
    '    esac',
    '    set -- "$@" "$argument" "$command"',
    '  else',
    '    set -- "$@" "$argument"',
    '  fi',
    'done',
    `exec ${real} "$@" -ex 'shell sleep ${marker}'`,
    ''].join('\n'));
  chmodSync(standIn, 0o755);
  const kept = process.env.QUIRE_STALL_GDB;
  // clock: ps ends by itself at once and is read in the polls of the test, under its budget; it is no wait for anything that may never answer
  const processes = () => spawnSync('ps', ['-eo', 'stat=,args='], { encoding: 'utf8' }).stdout.split('\n').map((line) => line.trim());
  const staying = () => processes().filter((line) => new RegExp(`^[^Z]\\S*\\s+sleep ${marker}$`).test(line)).join('\n');
  // gdb (its command ends in the stay's `shell sleep <marker>`) and the `timeout` that runs the stand-in (its path)
  const gdbRunning = () => processes().filter((line) => /^[^Z]/.test(line) && (line.includes(`shell sleep ${marker}`) || line.includes(standIn))).join('\n');
  process.env.QUIRE_STALL_GDB = standIn;
  let hung;
  try {
    hung = await hangPage(page, stallWatch);
    const pids = await rendererPids(browser);
    // gdb has attached, written the stacks and the core, and stays
    // e2e stall-capture: the native step follows the kernel ring and Chrome's trace, which ended 47.5 s after the hang on a CI
    // runner (run 40081059903, job 120837242373), so a fixed 45 s gave up before gdb started and the finally below put the real
    // gdb back; it waits for the stay, or for the capture to end without one, within the capture's own bound
    const captured = () => !!(stallWatch.captures[0] && stallWatch.captures[0].result);
    await expect.poll(() => !!staying() || captured(), { timeout: 0, intervals: [250] }).toBe(true);
    if (!staying()) {
      const capture = stallWatch.captures[0] && stallWatch.captures[0].result;
      if (capture && capture.native && capture.native.unavailable) unavailable(capture.native.unavailable);
    }
    expect(staying(), 'gdb is attached to the hung renderer and staying').not.toBe('');
    expect(pids.some((pid) => ['t', 'T'].includes(stateOf(pid))), 'gdb holds the renderer stopped').toBe(true);
    await stallWatch.stop();
    await expect.poll(gdbRunning, { message: 'stop() ended gdb: nothing of the capture left behind', timeout: 0, intervals: [250] }).toBe('');
    expect(pids.some((pid) => ['t', 'T'].includes(stateOf(pid))), 'no renderer is left stopped').toBe(false);
    // and the renderer works: the request is let go, the main thread returns, the page answers
    hung.release();
    await expect.poll(() => page.evaluate(() => 1 + 1), { timeout: 0 }).toBe(2);
  } finally {
    if (hung) hung.release();
    // clock: pkill ends by itself at once, in the cleanup of a test whose budget may be over (an untilEvent there would hide the failure)
    spawnSync('pkill', ['-KILL', '-f', `sleep ${marker}`]);
    if (kept === undefined) delete process.env.QUIRE_STALL_GDB; else process.env.QUIRE_STALL_GDB = kept;
  }
});

/** A frozen page's capture begun, then stop() (keyword: event-order) */
async function teardownOfFrozen(page, browser, stallWatch, testInfo) {
  desktopOnly(testInfo);
  stallWatch.state.cutOnPurpose = 'whole capture'; // the teardown here ends the whole capture, before it keeps anything: nothing of it is owed
  await page.setContent('<!doctype html><title>Frozen</title><p>Frozen</p>');
  const pids = await rendererPids(browser);
  await frozen(pids, async () => {
    await stallWatch.started(page);
    // the capture of a frozen page takes longer than this: stop gives it TEARDOWN_MS, then ends its commands
    await stoppedWhileCaptureHeld(stallWatch);
  });
}

test('teardown does not wait for a native capture to end: stop() returns within its bound', { tag: '@serial' }, async ({ page, browser, stallWatch }, testInfo) => {
  await teardownOfFrozen(page, browser, stallWatch, testInfo);
});

test('the kernel evidence is saved before the native step, which a teardown can cut off (#575)', { tag: '@serial' }, async ({ page, browser, stallWatch }, testInfo) => {
  desktopOnly(testInfo);
  stallWatch.state.cutOnPurpose = 'native step'; // the freeze here is cut off by the teardown on purpose, in the native step: the rings are owed, that step's fields are not
  test.setTimeout(testInfo.timeout + CAPTURE_MOST_MS + NATIVE_MOST_MS);
  await page.setContent('<!doctype html><title>Frozen</title><p>Frozen</p>');
  const armed = await arm(page);
  const pids = await rendererPids(browser);
  const saved = [];
  const result = await frozen(pids, () => capture(page, armed, 'a capture asked for', browser, (partial) => saved.push({ kernel: partial.kernel, native: partial.native })));
  expect(result.native, 'the renderer was frozen, so the native step ran').toBeDefined();
  expect(saved[0].native, 'the first save is before the native step').toBeUndefined();
  expect(saved[0].kernel.cgroups.length).toBeGreaterThan(0);
  expect(saved[saved.length - 1].native).toBeDefined();
});

test('a page that answers is not captured', { tag: '@serial' }, async ({ page, stallWatch }) => {
  await page.setContent(IDLE_PAGE);
  // the watch has probed the page twice and the page answered both: a page that answers is not captured
  await stallWatch.answered(page, 2);
  expect(stallWatch.captures).toEqual([]);
});

// pwa#289, quire#1133: gen-pwa test's preload is the one DevTools client of a page (it makes its own `newCDPSession` call, which CI's run of
// this test sees too). The watch asks the context for none beyond it: a call is the watch's when its stack runs through `stall-capture.js`,
// whether it arms the page through the fixture or `arm` is called on it; its log line is `the watch made 0 DevTools clients`.
test('the watch makes no DevTools client of its own', { tag: '@serial' }, async ({ browser, stallWatch }) => {
  const context = await browser.newContext();
  const made = [];
  const newCDPSession = context.newCDPSession;
  context.newCDPSession = function (...target) { made.push(new Error('newCDPSession').stack); return newCDPSession.apply(this, target); };
  try {
    const page = await context.newPage();
    await page.setContent(IDLE_PAGE);
    await arm(page);
    await stallWatch.answered(page, 1);
    const watchs = made.filter((stack) => /stall-capture\.js/.test(stack));
    console.log(`the watch made ${watchs.length} DevTools clients (${made.length} calls in all, the preload's included)`);
    expect(watchs).toEqual([]);
  } finally {
    context.newCDPSession = newCDPSession;
    await context.close();
  }
});

// keyword: input apart from the pause (quire#1533). Blink drops every input event that reaches a page paused in the debugger, and answers it as if it was
// handled, so a key pressed while the page was busy was lost when the page watch of `gen-pwa test` paused that page for its evidence: the call returned and the
// page never saw the key. Each step waits for the one before it, whatever the runner's speed: the page's script asks the test's server again and again and ends
// only once the browser has said that it paused (or the watch asked for no pause), and the watch's resume is sent only once the key was answered (a paused
// page dropped it) or was kept from the browser. A key of Playwright's keyboard is sent during the pause (its trace takes the page's snapshot first), a key of
// the test's own DevTools session is on its way before it.
const KEYS_SENT = {
  'pressed on Playwright\'s keyboard': (page) => page.keyboard.press('Escape'),
  'sent by the test\'s own DevTools session': (page, session) => session.send('Input.dispatchKeyEvent', { type: 'rawKeyDown', key: 'Escape', code: 'Escape', windowsVirtualKeyCode: 27 }),
};

/**
 * Calls `settled` when a key Playwright sends is answered, or is kept from the browser: its connection numbers what it writes, so a call that moved no number
 * wrote nothing. It wraps the send of Playwright's DevTools sessions outside the page watch's own wrap; it returns the function that puts that one back.
 */
function keysFollowed(session, settled) {
  const sessions = Object.getPrototypeOf(session._connection.toImpl(session)._session);
  const send = sessions.send;
  sessions.send = function (method, ...rest) {
    const written = this._connection._lastId;
    const answer = send.call(this, method, ...rest);
    if (method === 'Input.dispatchKeyEvent') {
      if (this._connection._lastId === written) settled();
      answer.then(settled, settled);
    }
    return answer;
  };
  return () => { sessions.send = send; };
}

for (const [how, send] of Object.entries(KEYS_SENT)) test(`a key ${how} reaches a busy page that the page watch takes evidence of`, async ({ browser }, testInfo) => {
  const requested = gate(testInfo, 'the page did not begin its synchronous request');
  const taken = gate(testInfo, 'the page watch (the preload of `gen-pwa test`) neither paused the page nor took evidence without a pause');
  const settled = gate(testInfo, 'the key was neither answered nor kept from the browser');
  const evidence = held();
  const pause = held();
  let over = false;
  const takenNow = () => { over = true; taken.open(); };
  const server = createServer(async (request, response) => {
    requested.open();
    await evidence.promise;
    response.writeHead(200, { 'access-control-allow-origin': '*' });
    response.end(over ? 'over' : 'again');
  });
  const listening = eventOf(testInfo, server, 'listening', 'the held server did not listen');
  server.listen(0, '127.0.0.1');
  await listening;
  const context = await browser.newContext();
  const asked = [];
  const newCDPSession = context.newCDPSession;
  context.newCDPSession = async function (...target) {
    const watchs = /watch\.cjs/.test(new Error('newCDPSession').stack);
    const session = await newCDPSession.apply(this, target);
    if (!watchs) return session;
    session.on('Debugger.paused', takenNow);
    const forward = session.send;
    session.send = async function (method, ...rest) {
      // evidence with no pause: none was asked for, or the one asked for is withdrawn
      if (method === 'Debugger.disable' || (method === 'Profiler.enable' && !asked.includes('Debugger.pause'))) takenNow();
      asked.push(method);
      if (method === 'Debugger.pause' || method === 'Profiler.enable') evidence.release();
      if (method === 'Debugger.resume') await pause.promise;
      return forward.call(this, method, ...rest);
    };
    return session;
  };
  let unfollow = () => {};
  try {
    const page = await context.newPage();
    await page.setContent('<!doctype html><title>Keys:</title><script>addEventListener("keydown", (event) => { document.title += ` ${event.key}`; });</script>');
    const session = await newCDPSession.call(context, page);
    // the same key on the idle page: it is seen, and the watch has learned the page its session goes to, so what it does with the next is done in the call
    await send(page, session);
    expect(await page.title()).toBe('Keys: Escape');
    unfollow = keysFollowed(session, settled.open);
    await page.evaluate(heldUntilOver(server.address().port));
    await requested.wait();
    const key = send(page, session);
    await taken.wait();
    await settled.wait();
    pause.release();
    await key;
    expect(await page.title(), `the keys the page got; the watch asked for ${asked.join(', ')}`).toBe('Keys: Escape Escape');
  } finally {
    unfollow();
    over = true;
    evidence.release();
    pause.release();
    await context.close();
    server.close();
  }
});

const NEAR_TIMEOUT_MS = 30000;

test('every page of a test about to time out is captured', { tag: '@serial' }, async ({ page, stallWatch }, testInfo) => {
  // the answering page's capture begins before the test's timeout, and ends: the test waits for its end
  test.setTimeout(NEAR_TIMEOUT_MS);
  await page.setContent(IDLE_PAGE);
  await stallWatch.started(page);
  // the room the capture's end is given in the test's budget (its dmesg has no limit of its own): the wait is for the capture's end and ends there
  test.setTimeout(testInfo.timeout + 2 * CAPTURE_MOST_MS);
  const capture = await stallWatch.next(page);
  expect(capture.reason).toBe('test about to time out');
  expect(capture.evaluate.answered).toBe(true);
  expect(capture.verdict).toContain('free');
  // a page that answers is not stalled: gdb never stops its renderer
  expect(capture.native).toBeUndefined();
  // and the page still runs script
  expect(await page.evaluate(() => 1 + 1)).toBe(2);
});

// ---- the evidence for a page that was slow, not frozen (#600) ----
//
// A test that fails on a page that answered slowly keeps what tells a slow
// runner from a slow page: the runner's load over the last minute
// (runner-load.json), and each helper attempt's duration, why it was tried
// again, DevTools' metrics around it, and the long tasks the page saw
// (page-timing.json). These tests check the fields are there, and that
// taking them never fails or hangs a test.

test('a capture holds the runner\'s load over the last minute and the page\'s attempts', async ({ page, browser, stallWatch }) => {
  await page.setContent(IDLE_PAGE);
  const armed = await arm(page);
  // two samples at least, 2 s apart: the sampler has taken them
  await expect.poll(() => runnerLoad(60000).samples.length, { timeout: 0 }).toBeGreaterThanOrEqual(2);
  const result = await capture(page, armed, 'a capture asked for', browser);
  const load = result.runnerLoad;
  expect(typeof load, `runnerLoad is ${JSON.stringify(load).slice(0, 200)}`).toBe('object');
  expect(load.everyMs).toBe(SAMPLE_EVERY_MS);
  expect(load.samples.length).toBeGreaterThan(0);
  for (const field of ['cpuPressureSomeAvg10', 'ioPressureSomeAvg10', 'memoryPressureSomeAvg10', 'stealPercent', 'iowaitPercent', 'idlePercent', 'workerLateMs', 'browserCores']) {
    expect(load.summary, field).toHaveProperty(field);
  }
  expect(load.summary.cores).toBeGreaterThan(0);
  expect(load.summary.reading).toContain('CPU pressure');
  // a source the machine lacks is a note, never a missing field
  for (const each of load.samples) {
    for (const resource of ['cpu', 'io', 'memory']) {
      const pressure = each.pressure[resource];
      expect(typeof pressure === 'string' ? pressure.startsWith('not available: ') : 'some' in pressure, `pressure ${resource}`).toBe(true);
    }
    expect(typeof each.loadAverage).toBe('string');
    expect(each.lateMs).toBeGreaterThanOrEqual(0);
  }
  const later = load.samples.find((each) => each.intervalMs !== null && each.intervalMs !== undefined && typeof each.cpuShare === 'object');
  if (later) for (const name of ['user', 'system', 'idle', 'iowait', 'steal']) expect(typeof later.cpuShare[name], `cpuShare.${name}`).toBe('number');
  // the old fields are as they were
  for (const field of ['reason', 'at', 'url', 'rendererCpu', 'machine', 'verdict']) expect(result, field).toHaveProperty(field);
  // the page's timing is in the capture too
  expect(Array.isArray(result.pageTiming.attempts)).toBe(true);
  expect(Array.isArray(result.pageTiming.longTasks)).toBe(true);
  expect(summary(result)).toContain('runner: over the last');
});

test('an attempt is noted with its duration, why its metrics are not available and the long tasks the page saw', { tag: '@serial' }, async ({ page, stallWatch }) => {
  await page.setContent('<!doctype html><title>Busy</title><p>Busy</p>');
  const log = attemptsOf(page);
  expect(log, 'the watch bound a log to the page').toBeTruthy();
  await attempted(page, 'busy', 1, () => page.evaluate(() => new Promise((done) => setTimeout(() => { const began = performance.now(); while (performance.now() - began < 400); done(); }, 10))), { detail: 'kept' }); // clock: the page's own busy period of 400 ms is the long task the test makes
  await expect(attempted(page, 'broken', 2, () => { throw new Error('it did not work\nsecond line'); })).rejects.toThrow('it did not work');
  noted(page, 'busy', 3, { why: 'a note' });
  const [busy, broken, note] = log.entries.slice(-3);
  expect(busy).toMatchObject({ step: 'busy', attempt: 1, outcome: 'ok', detail: 'kept' });
  expect(busy.ms).toBeGreaterThanOrEqual(390);
  expect(busy.startedAt).toMatch(/^\d{4}-\d\d-\d\dT/);
  expect(busy.devtools.unavailable, 'the watch makes no DevTools client, so no metrics').toMatch(/^not available: .*pwa#289/);
  expect(broken).toMatchObject({ step: 'broken', outcome: 'failed', why: 'it did not work' });
  expect(note).toMatchObject({ outcome: 'note', why: 'a note' });
  // the long task of the loop is seen by the page's observer and taken
  await log.harvest();
  const tasks = log.snapshot().longTasks;
  expect(tasks.some((task) => task.ms >= 300), JSON.stringify(tasks)).toBe(true);
  const kept = await stallWatch.evidence();
  expect(kept.pageTiming.some((each) => each.attempts.length >= 3)).toBe(true);
  expect(kept.runnerLoad.summary.samples).toBeGreaterThan(0);
});

test('a long animation frame names where in its source the script that ran it began, its invoker\'s type and where in the frame it ran (quire#1438)', async ({ page }) => {
  // the shape of quire#1422's slow opening: a script of the page's own file, run by the then of Response.arrayBuffer (a function the
  // page evaluated from DevTools has no source, so its name is not given: the file is served here, never reaching the network)
  const SCRIPT = 'globalThis.quireOpen = () => new Promise((done) => setTimeout(() => new Response(\'book\').arrayBuffer().then(function quireLongOpening() {\n'
    + '  const began = performance.now(); while (performance.now() - began < 300); done();\n}), 10));\n';
  await page.route('http://localhost/quire-1422/**', (route) => route.request().url().endsWith('.js')
    ? route.fulfill({ contentType: 'text/javascript', body: SCRIPT })
    : route.fulfill({ contentType: 'text/html', body: '<!doctype html><title>Opening</title><script src="opening.js"></script><p>Opening</p>' }));
  await page.goto('http://localhost/quire-1422/');
  const log = attemptsOf(page);
  await page.evaluate(() => globalThis.quireOpen());
  const long = (task) => task.type === 'long-animation-frame' && (task.scripts || []).some((script) => script.ms >= 250);
  await expect.poll(async () => { await log.harvest(); return log.snapshot().longTasks.filter(long).length; }, { timeout: 0 }).toBeGreaterThan(0);
  const frame = log.snapshot().longTasks.find(long);
  const script = frame.scripts.find((each) => each.ms >= 250);
  expect(script, JSON.stringify(frame)).toMatchObject({ invoker: 'Response.arrayBuffer.then', invokerType: 'resolve-promise' });
  expect(script.source).toMatch(/opening\.js$/);
  // Chrome 159 gives no name for a promise's callback; its char position is in the call that set the then, which names the site in bridge.js
  expect(script.charPosition, 'where in its source the call is').toBeGreaterThan(SCRIPT.indexOf('new Response'));
  expect(script.charPosition, 'where in its source the call is').toBeLessThanOrEqual(SCRIPT.indexOf('function quireLongOpening'));
  expect([undefined, 'quireLongOpening'], 'a name, when Chrome gives one, is the function\'s').toContain(script.function);
  expect(script.startOffsetMs, 'when in the frame it began').toBeGreaterThanOrEqual(0);
  expect(script.layoutMs, 'the style and layout it forced').toBeGreaterThanOrEqual(0);
  expect(script.pauseMs, 'the time it was paused').toBeGreaterThanOrEqual(0);
  expect(frame.renderStartMs === undefined || frame.renderStartMs >= 0, JSON.stringify(frame)).toBe(true);
});

test('taking the evidence never fails or hangs a test, and says why when it cannot', { tag: '@serial' }, async ({ page, stallWatch }, testInfo) => {
  // no log bound to a page: the work runs as it always did
  expect(await attempted({}, 'plain', 1, async () => 7)).toBe(7);
  noted({}, 'plain', 1, { why: 'nothing to note in' });
  await expect(attempted({}, 'plain', 1, () => { throw new Error('own failure'); })).rejects.toThrow('own failure');
  // metrics that are missing are a note
  expect(metricsBetween(null, {}, 5).unavailable).toMatch(/^not available: /);
  expect(metricsBetween({ unavailable: 'no page' }, {}, 5).unavailable).toBe('not available: no page');
  await evidenceOfLoop(page, stallWatch, testInfo);
});

/** A page stuck in a loop: the attempt, its metrics and the evidence end while it loops (keyword: event-order) */
async function evidenceOfLoop(page, stallWatch, testInfo) {
  await startLoopHeard(page, stallWatch, testInfo);
  const loop = loopHeld(page, stallWatch);
  try {
    const log = attemptsOf(page);
    const kept = await evidenceWhileLooping(page, stallWatch, log, loop);
    const stuck = log.entries.find((each) => each.step === 'stuck');
    expect(stuck.outcome).toBe('ok');
    expect(stuck.devtools.unavailable).toMatch(/^not available: /);
    // and the evidence is still given
    expect(kept.pageTiming[0].attempts.some((each) => each.step === 'stuck')).toBe(true);
  } finally {
    await loop.release();
  }
}

test('the runner\'s samples taken under the name of an earlier test remain after that test left (#715)', async ({ page }) => {
  const leave = sampleRunner('an earlier test');
  // the sampler has taken a sample under the name
  await expect.poll(() => runnerLoad(60000).samples.some((each) => each.test === 'an earlier test'), { timeout: 0 }).toBe(true);
  leave();
  // stallWatch is a user of the sampler too, so the timer runs on; the earlier test's samples must be kept, not dropped with its user: a later sample says no test
  await expect.poll(() => { const taken = runnerLoad(60000).samples; return taken[taken.length - 1].test; }, { timeout: 0 }).toBe('');
  const samples = runnerLoad(60000).samples;
  expect(samples.some((each) => each.test === 'an earlier test'), 'the earlier test\'s samples are still there').toBe(true);
  expect(samples[samples.length - 1].test, 'and the later ones say no test').toBe('');
});

// quire#1422: a renderer that ran the app 2.4 times slower than the others left a runner-load.json that said it used a core, and not whether in user
// or system time or what it faulted: a process in a state of its own (memory, pages) shows in those, a slow script does not.
test('each browser process of a sample says its user and system seconds and its page faults (quire#1422)', async ({ page, browser }) => {
  await page.setContent('<!doctype html><title>Busy</title><p>Busy</p>');
  // this page's renderer, in this test's samples: the window holds the worker's earlier renderers too, and one that only ran the profiler's
  // signal handlers used system time alone (run 48924361996, quire#1427)
  const pids = await rendererPids(browser);
  const leave = sampleRunner('user and system');
  try {
    const mine = () => runnerLoad(60000).samples.filter((each) => each.test === 'user and system').flatMap((each) => each.browserProcesses || [])
      .filter((each) => each.kind === 'renderer' && pids.includes(each.pid) && typeof each.userSeconds === 'number');
    await expect.poll(async () => {
      await page.evaluate(() => { const until = performance.now() + 300; let sum = 0; while (performance.now() < until) sum = (sum + 1) | 0; return sum; });
      return mine().some((each) => each.userSeconds > 0);
    }, { message: 'the script ran in user time', timeout: 0 }).toBe(true);
    const renderer = mine().find((each) => each.userSeconds > 0);
    expect(renderer.userSeconds + renderer.systemSeconds, 'the two are the process\'s CPU time').toBeCloseTo(renderer.cpuSeconds, 2);
    expect(Number.isInteger(renderer.minorFaults) && renderer.minorFaults >= 0, `minor faults ${renderer.minorFaults}`).toBe(true);
    expect(Number.isInteger(renderer.majorFaults) && renderer.majorFaults >= 0, `major faults ${renderer.majorFaults}`).toBe(true);
  } finally {
    leave();
  }
});

/**
 * Writes thread `tid` of process `pid` into a stand-in /proc at `root`: its stat (its state letter and `ticks` of user time: the fields after
 * "(comm) " are the state, then 11 more before utime, fields[11], and stime, fields[12]) and its comm. The stat is returned.
 */
function standInThread(root, pid, tid, comm, state, ticks) {
  mkdirSync(`${root}/${pid}/task/${tid}`, { recursive: true });
  const stat = `${tid} (${comm}) ${state} 1 1 1 0 -1 0 0 0 0 0 ${ticks} 0 0 0 20 0 1 0 0 0 0\n`;
  writeFileSync(`${root}/${pid}/task/${tid}/stat`, stat);
  writeFileSync(`${root}/${pid}/task/${tid}/comm`, `${comm}\n`);
  return stat;
}

/** Writes renderer `pid`'s main thread into a stand-in /proc at `root`: in `state`, having begun `sleeps` sleeps (keyword: main thread sleeps). */
function standInMainThread(root, pid, state, sleeps) {
  writeFileSync(`${root}/${pid}/stat`, standInThread(root, pid, pid, 'CrRendererMain', state, 0));
  writeFileSync(`${root}/${pid}/task/${pid}/status`, `Name:\tCrRendererMain\nState:\t${state}\nvoluntary_ctxt_switches:\t${sleeps}\nnonvoluntary_ctxt_switches:\t3\n`);
}

/** A stand-in browser whose session answers its `read`-th SystemInfo.getProcessInfo (from 1) with `processesAt(read)`. */
function standInBrowser(processesAt) {
  let reads = 0;
  return { newBrowserCDPSession: async () => ({ send: async () => { reads += 1; return { processInfo: processesAt(reads) }; }, detach: async () => {} }) };
}

// quire#1422: the profiler's category made V8's profiler thread (v8:ProfEvntProc) sample every renderer, 0.13 to 0.15 s of CPU a second in one that did nothing, over
// the CPU a frozen one was then judged by, so a hung or idle renderer was presumed busy (run 48716876378: stall-capture.spec.js:725, :777, :805 and :844). A reading is of /proc's threads
// here, a tree written for it, so no speed of a runner is in it.
test('the CPU the profiler thread used is not the renderer\'s: a renderer that only profiled is idle, one that ran script is not (quire#1422)', async () => {
  const root = mkdtempSync(join(tmpdir(), 'proc-'));
  const write = (pid, threads) => { for (const [tid, comm, ticks] of threads) standInThread(root, pid, tid, comm, 'S', ticks); };
  try {
    write(10, [[10, 'chrome-headless', 1], [11, 'v8:ProfEvntProc', 100], [12, 'Compositor', 5]]);
    const before = threadTicks(10, root);
    expect([...before.keys()].sort(), 'every thread is read').toEqual(['10', '11', '12']);
    expect(before.get('11'), 'with its name and its ticks').toEqual({ comm: 'v8:ProfEvntProc', ticks: 100 });
    write(10, [[10, 'chrome-headless', 1], [11, 'v8:ProfEvntProc', 114], [12, 'Compositor', 5], [13, 'v8:ProfEvntProc', 2]]);
    const idle = threadTicks(10, root);
    expect(profilerSeconds(before, idle), 'the profiler thread\'s 14 ticks and a new one\'s 2').toBeCloseTo(0.16, 5);
    write(10, [[10, 'chrome-headless', 60], [11, 'v8:ProfEvntProc', 114], [12, 'Compositor', 5], [13, 'v8:ProfEvntProc', 2]]);
    expect(profilerSeconds(idle, threadTicks(10, root)), 'the main thread\'s ticks are the page\'s, not taken off').toBe(0);
    expect(() => threadTicks(99, root), 'a process that is gone is an error, not an empty answer').toThrow(/ENOENT/);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

// quire#1462: a worker of a fixed count of dependent multiply-adds; it tells the test when it is done
const WORKER_OF_STEPS = `(() => { const worker = new Worker(URL.createObjectURL(new Blob(['let x = 1; for (let i = 0; i < 1e9; i++) x = (Math.imul(x, 1664525) + 1013904223) | 0; postMessage(x);']))); worker.onmessage = () => window.workerFinished(); })()`;

// quire#1422, red first: the ring's profiler category starts V8's profiler thread in every renderer; the CPU of a renderer that does nothing must not hold it.
// The browser is one of the test's own, with the ring's categories on; `rendererCpu` is what the stall watch reads. How much CPU the runner gives the
// profiler thread is not judged here (quire#1493): that the take-off is made is the stand-in test's below, on ticks it sets.
test('an idle renderer under Chrome\'s ring has V8\'s profiler thread, its reading is what the browser counted less that thread\'s, and so is the reading of a worker\'s work held open to its end (quire#1422)', async ({ playwright, launchOptions }, testInfo) => {
  desktopOnly(testInfo);
  const browser = await playwright.chromium.launch(launchOptions);
  try {
    const started = await startBrowserTrace(browser, { QUIRE_FLIGHT: '1' });
    expect(started && started.session, JSON.stringify(started && started.unavailable)).toBeTruthy();
    const page = await browser.newPage();
    await page.setContent('<p>idle</p>');
    const idle = (await rendererCpu(browser, 2000)).filter((process) => process.type === 'renderer');
    expect(idle.length, 'the page\'s renderer').toBeGreaterThan(0);
    expectRecorded(idle, { profiled: true });
    expectRecorded(idle);
    // the window is held open until the worker says it is done
    const finished = gate(testInfo, 'the worker finished its steps');
    await page.exposeFunction('workerFinished', () => finished.open());
    await page.evaluate(WORKER_OF_STEPS);
    const busy = (await rendererCpu(browser, finished.wait())).filter((process) => process.type === 'renderer');
    expectRecorded(busy);
    expect(Math.max(...busy.map((process) => process.cpuSeconds)), `the work is not taken off with the profiler thread, ${JSON.stringify(busy)}`).toBeGreaterThan(0);
  } finally {
    await browser.close();
  }
});

// quire#1462, red first: a renderer's CPU is read over the work a test holds open, not over a span of the clock. The browser is a stand-in that answers
// the two reads of `SystemInfo.getProcessInfo` and says which one was made when; the renderer's id is this process's, whose threads are real.
test('rendererCpu given a promise makes its second read when the promise settles (quire#1462)', async ({}, testInfo) => {
  const reads = [];
  const work = gate(testInfo, 'the stand-in work is released');
  const held = work.wait();
  const browser = standInBrowser((read) => { reads.push('read'); return [{ id: process.pid, type: 'renderer', cpuTime: read === 1 ? 10 : 10.99 }]; });
  const measured = rendererCpu(browser, held);
  await new Promise((resolve) => setImmediate(resolve));
  await new Promise((resolve) => setImmediate(resolve));
  expect(reads.length, 'one read, the second waits for the work').toBe(1);
  work.open();
  // the stand-in renderer is this process, whose main thread reads its own state while it runs: one read, at the promise's end (keyword: main thread sleeps)
  // how many times this process's main thread slept while the test held the window is its event loop's, so the count is any number (keyword: main thread sleeps)
  expect(await measured).toEqual([{ pid: process.pid, type: 'renderer', cpuSeconds: 0.99, overSeconds: null, processSeconds: 0.99, profilerThreads: 0, mainThreadStates: 'R', mainThreadSleeps: expect.any(Number) }]);
  expect(reads.length).toBe(2);
});

// quire#1493, red first: an idle renderer's reading is judged by what the reading took off, not by how much CPU the runner gave the renderer
// (keyword: cpu record). The browser is a stand-in, as in quire#1462's test: its second read is made when the test releases the work it holds
// open, and answers a quarter of a second more than the first, which a runner under load gives an idle renderer
test('an idle renderer\'s reading is judged by what it recorded, however much CPU the window gave it (quire#1493)', async ({}, testInfo) => {
  const work = gate(testInfo, 'the stand-in window is released');
  const browser = standInBrowser((read) => [{ id: process.pid, type: 'renderer', cpuTime: read === 1 ? 10 : 10.25 }]);
  const measured = rendererCpu(browser, work.wait());
  work.open();
  expectRecorded(await measured);
});

// quire#1493, red first: the ring's sampling test is judged by the stack the profile sampled most, not by how many samples the runner's CPU
// gave the script (keyword: cpu record). The trace is a fixed one, the script's call of the wasm sampled three times and nothing else
test('a script\'s profile is judged by the stack it sampled most, however few samples the runner gave it (quire#1493)', async () => {
  const nodes = [
    { id: 1, callFrame: { functionName: '(root)', url: '', lineNumber: -1 } },
    { id: 2, parent: 1, callFrame: { functionName: 'quireBusyScript', url: '', lineNumber: 0 } },
    { id: 3, parent: 2, callFrame: { functionName: 'wasm-function[0]', url: 'wasm://wasm/0', lineNumber: 0 } },
  ];
  const events = [
    { name: 'Profile', id: '0x1', pid: 7, tid: 8, args: { data: {} } },
    { name: 'ProfileChunk', id: '0x1', pid: 7, tid: 9, args: { data: { cpuProfile: { nodes, samples: [3, 3, 3] }, timeDeltas: [1000, 1000, 1000] } } },
  ];
  expectRecorded(scriptOf(events), BUSY_SCRIPT_SAMPLED);
});

// quire#1493, red first: a reading under the ring's profiler is judged by the profiler thread the renderer has, not by how much CPU the runner
// gave that thread (keyword: cpu record). The browser is a stand-in whose second read is made when the test releases the window it holds open,
// and /proc is a stand-in too: the renderer has V8's profiler thread, which used no tick in the window, as a starved runner leaves it
test('a reading under the ring\'s profiler is judged by the profiler thread it has, however little CPU that thread got (quire#1493)', async ({}, testInfo) => {
  const root = mkdtempSync(join(tmpdir(), 'quire-proc-'));
  try {
    standInThread(root, 10, 11, 'v8:ProfEvntProc', 'S', 7);
    const work = gate(testInfo, 'the stand-in window is released');
    const browser = standInBrowser((read) => [{ id: 10, type: 'renderer', cpuTime: read === 1 ? 10 : 10.01 }]);
    const measured = rendererCpu(browser, work.wait(), root);
    work.open();
    expectRecorded(await measured, { profiled: true });
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

// quire#1493's review, red first: the take-off of quire#1422 is measured, not restated: on a stand-in /proc whose profiler thread has ticked 30 times when
// the window the test holds open is read again, the reading takes those 0.3 s off what the stand-in browser counted (keyword: cpu record). A take-off measured as
// 0 (quire#1422's bug, or the threads read before the window from the wrong place) leaves the renderer's CPU at what the browser counted
test('a reading takes off the seconds the profiler thread ticked inside the window, so an idle renderer is less than what the browser counted (quire#1493)', async ({}, testInfo) => {
  const root = mkdtempSync(join(tmpdir(), 'quire-proc-'));
  const profilerAt = (ticks) => standInThread(root, 10, 11, 'v8:ProfEvntProc', 'S', ticks);
  try {
    profilerAt(7);
    const work = gate(testInfo, 'the stand-in window is released');
    // the threads are read with the first read, at 7 ticks; the second read, made once the test releases the window, finds the profiler thread 30 ticks on
    const browser = standInBrowser((read) => { if (read === 2) profilerAt(37); return [{ id: 10, type: 'renderer', cpuTime: read === 1 ? 10 : 10.5 }]; });
    const measured = rendererCpu(browser, work.wait(), root);
    work.open();
    expectRecorded(await measured, { takenOff: true });
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

// quire#1493, red first: whether the renderer of a page that does not answer is busy or frozen is what `capture` decides, by `busyRenderers`, before it
// attaches gdb. A renderer that runs script is runnable (R) and begins fewer than BUSY_SLEEPS_MOST sleeps whether the runner gives it the CPU or makes it wait
// for it, and a frozen one sleeps, or waits (S) or is stopped (T) (keyword: main thread sleeps). The stand-in /proc gives each read of the main thread the state and the sleeps the test
// set for that step, and the stand-in browser counts the CPU each used: little for the starved busy renderer, half a second for the waiting one
test('a renderer whose main thread stays runnable is busy however little CPU it got, and one that waits is frozen however much it used (quire#1493)', async () => {
  const root = mkdtempSync(join(tmpdir(), 'quire-proc-'));
  try {
    // 10 runs script and gets 0.05 s of CPU; 20 waits in a futex, and is runnable at one read, handling a profiler's signal; 30 is stopped
    const states = { 10: 'RRRRRRRRRR', 20: 'SSSSRSSSSS', 30: 'TTTTTTTTTT' };
    const cpu = { 10: 0.05, 20: 0.5, 30: 0 };
    // the sleeps the kernel counted by each step: the one that runs script begins none here, the waiting one sleeps again after each signal it handles
    const sleeps = { 10: () => 23, 20: (step) => 100 + 10 * (step + 1), 30: () => 5 };
    const browser = standInBrowser((read) => [10, 20, 30].map((id) => ({ id, type: 'renderer', cpuTime: read === 1 ? 10 : 10 + cpu[id] })));
    for (const pid of [10, 20, 30]) standInMainThread(root, pid, '?', sleeps[pid](-1));
    const reading = await rendererCpu(browser, async (step) => { for (const pid of [10, 20, 30]) standInMainThread(root, pid, states[pid][step], sleeps[pid](step)); }, root);
    expect(reading.map((process) => process.mainThreadStates), 'one read of each main thread a step').toEqual([states[10], states[20], states[30]]);
    expect(states[10].length).toBe(MAIN_THREAD_READS);
    expect(busyRenderers(reading).map((process) => process.pid), `the busy renderers of ${JSON.stringify(reading)}`).toEqual([10]);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

// quire#1493's review, red first: V8's profiler signals a frozen main thread, which then handles the signal and sleeps again: a reading can find it
// runnable at every read (the handler, or the wait for a CPU to run it on, on a loaded runner), but the kernel counts each sleep. A thread that runs
// script begins fewer than BUSY_SLEEPS_MOST, however long the runner keeps it from the CPU (keyword: main thread sleeps). The stand-in /proc gives each read the state and
// the count of sleeps the test set for that step
test('a frozen main thread that the profiler keeps runnable at every read is frozen, by the sleeps the kernel counts, and a starved busy one, or one that began fewer than BUSY_SLEEPS_MOST sleeps, is busy (quire#1493)', async () => {
  const root = mkdtempSync(join(tmpdir(), 'quire-proc-'));
  try {
    // 10 runs script on a loaded runner (runnable, never asleep, 0.05 s of CPU); 20 is frozen under the profiler (runnable at every read, asleep
    // 500 times between them, 0.02 s of CPU); 30 is frozen with no profiler (asleep, no sleep begun in the window); 40 is stopped; 50 runs script and
    // began 194 sleeps, and 60 is frozen under the profiler and began 1200: a busy thread and a frozen one well on each side of BUSY_SLEEPS_MOST
    const states = { 10: 'RRRRRRRRRR', 20: 'RRRRRRRRRR', 30: 'SSSSSSSSSS', 40: 'TTTTTTTTTT', 50: 'RRRRRRRRRR', 60: 'RRRRRRRRRR' };
    const sleeps = { 10: () => 23, 20: (step) => 8604 + 500 * (step + 1), 30: () => 21, 40: () => 5, 50: (step) => (step < 0 ? 40 : 234), 60: (step) => (step < 0 ? 300 : 1500) };
    const cpu = { 10: 0.05, 20: 0.02, 30: 0, 40: 0, 50: 0.9, 60: 0.03 };
    const pids = [10, 20, 30, 40, 50, 60];
    const browser = standInBrowser((read) => pids.map((id) => ({ id, type: 'renderer', cpuTime: read === 1 ? 10 : 10 + cpu[id] })));
    for (const pid of pids) standInMainThread(root, pid, '?', sleeps[pid](-1));
    const reading = await rendererCpu(browser, async (step) => { for (const pid of pids) standInMainThread(root, pid, states[pid][step], sleeps[pid](step)); }, root);
    expect(reading.map((process) => process.mainThreadSleeps), 'the sleeps each main thread began in the window').toEqual([0, 5000, 0, 0, 194, 1200]);
    expect(busyRenderers(reading).map((process) => process.pid), `the busy renderers of ${JSON.stringify(reading)}`).toEqual([10, 50]);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

// quire#1493's review, red first: a capture's summary says what busyRenderers decided by (each renderer's sleeps and states) and what the capture
// presumed, beside each renderer's CPU (keyword: main thread sleeps)
test('a capture\'s summary says each renderer\'s sleeps and states and what the capture presumed (quire#1493)', () => {
  const result = {
    reason: 'the page did not answer', url: 'about:blank', verdict: 'the page answers no evaluate', evaluate: { answered: false },
    rendererCpu: [{ pid: 10, type: 'renderer', cpuSeconds: 0.05, mainThreadStates: 'RRRRRRRRRR', mainThreadSleeps: 0 }, { pid: 20, type: 'renderer', cpuSeconds: 0, mainThreadStates: 'SSSSSSSSSS', mainThreadSleeps: 3 }],
    presumedBusy: 'renderer 10\'s main thread began 0 sleeps, so the page is presumed busy, not frozen, and nothing is attached',
  };
  const said = summary(result);
  expect(said, 'the busy renderer').toContain('10 0.05s 0 sleeps RRRRRRRRRR');
  expect(said, 'the waiting renderer').toContain('20 0s 3 sleeps SSSSSSSSSS');
  expect(said, 'what the capture presumed').toContain(result.presumedBusy);
});

// quire#1493's review, red first: a main thread that cannot be read because its renderer exited reads as '?' and null; any other failure to read it
// is not a renderer that exited, and is thrown, not taken for one (keyword: main thread sleeps)
test('a main thread whose renderer exited reads as unknown, and one that cannot be read for another reason throws (quire#1493)', async () => {
  const root = mkdtempSync(join(tmpdir(), 'quire-proc-'));
  try {
    // 10 exited (no entry at all); 20's stat and status are directories, which no exited renderer leaves; 30's status has no count of sleeps
    mkdirSync(`${root}/20/stat`, { recursive: true });
    mkdirSync(`${root}/20/task/20/status`, { recursive: true });
    mkdirSync(`${root}/30/task/30`, { recursive: true });
    writeFileSync(`${root}/30/task/30/status`, 'Name:\tCrRendererMain\nState:\tS\n');
    expect(mainThreadState(10, root), 'the state of an exited renderer').toBe('?');
    expect(mainThreadSleeps(10, root), 'the sleeps of an exited renderer').toBe(null);
    expect(() => mainThreadState(20, root), 'a stat that is a directory').toThrow(/EISDIR/);
    expect(() => mainThreadSleeps(20, root), 'a status that is a directory').toThrow(/EISDIR/);
    expect(() => mainThreadSleeps(30, root), 'a status with no count of sleeps').toThrow();
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test('the calibration times a script loop and a wasm loop in the page and gives the same sum each time (quire#1422)', async ({ page }) => {
  const first = await calibrate(page);
  const second = await calibrate(page);
  for (const each of [first, second]) {
    for (const name of ['scriptMs', 'wasmMs', 'wasmFirstMs']) expect(Number.isInteger(each[name]) && each[name] >= 0, `${name} ${each[name]}`).toBe(true);
    expect(each.wasmMs, 'the first call is part of the wasm total').toBeGreaterThanOrEqual(each.wasmFirstMs);
  }
  expect(second.checksum, 'the loops are the same work each time').toBe(first.checksum);
});

test('an attempt says the metrics are not available, as the watch makes no DevTools client', async ({ page }) => {
  const watched = await arm(page);
  const log = attemptsOf(page);
  await attempted(page, 'plain', 1, async () => 1);
  const entry = log.entries.find((each) => each.step === 'plain');
  expect(entry.devtools.unavailable).toMatch(/^not available: /);
  expect(watched.timing.snapshot().notAvailable).toMatch(/^not available: /);
});

test('crashRecorded: a record that is not made says why', { tag: '@serial' }, async ({ stallWatch }) => {
  // the watch never records (nothing crashes), and the pid is this process, which is there: the message names the stage, not just the wait
  const error = await stallWatch.crashRecorded(process.pid, 300).then(() => null, (thrown) => thrown); // clock: a test of the watch's own limit: the error it gives when no record comes
  expect(error, 'a record that is not made throws').not.toBeNull();
  expect(error.message).toMatch(/no crash record within 300 ms/);
  expect(error.message).toContain('the browser is still connected');
  expect(error.message).toMatch(new RegExp(`its process ${process.pid} is there \\(state [A-Za-z]\\)`));
  expect(error.message).toContain("the record never began: the browser's disconnected event did not come");
});
