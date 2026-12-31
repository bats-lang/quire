/**
 * Evidence for a page that stops answering (#244): where its main thread
 * is when it hangs, taken while it hangs.
 *
 * This watch makes no DevTools client of its own (pwa#289, quire#1133): the
 * page's one DevTools client is gen-pwa test's preload (pwa's `src/test_run.bats`),
 * which enables the debugger, pauses a page that does not answer and takes the
 * profile. What is left here needs none: Playwright's own connection and /proc.
 *
 * A watch (`stallWatch`) asks each page to evaluate `1` every 2 s.
 * A page that does not answer within 5 s, and every page of a test that
 * is about to time out, is captured (`capture`):
 *   - whether the page answers an evaluate (`evaluate`), and what its renderer
 *     answers when it does not;
 *   - each renderer's main thread over 1 s: the sleeps it began and its state
 *     at each read, which tell a busy main thread (fewer than BUSY_SLEEPS_MOST
 *     sleeps, runnable at the end) from a blocked one (`busyRenderers`);
 *   - when the page is frozen (it answers nothing and no renderer is busy,
 *     #575 and #591; a page that is only busy is left alone,
 *     since gdb stops the process), the renderer's native stacks: gdb's
 *     backtrace of every thread, the kernel's stack, wait channel and system
 *     call of every thread, and what resolves the raw offsets offline (the
 *     binary's path and build id, the load address of every module, the
 *     executable anonymous regions where JIT code lives);
 *   - when gdb gives no stacks (not installed, or the kernel will not let it
 *     attach) the user-space stacks are asked of `eu-stack` and then `pstack`,
 *     and what none could give is said as `not available: <why>`
 *     (`userSpaceStacks`, `fallbackStacks`), never a failure of the test;
 *   - the kernel's view of the other browser processes too (the browser
 *     process, the GPU process: `native.browserProcesses`), with their
 *     user-space stacks from the fallback tools when a renderer is frozen;
 *   - the kernel's record (`kernel`): each renderer's cgroup and the OOM and
 *     hung-task lines of dmesg, read before the native stacks;
 *   - what the page did before it stopped (`history`, e2e/page-history.js);
 *   - when the page is frozen, first of all, the flight recorder's two rings, written out
 *     (`flight`, e2e/flight-recorder.js): the kernel's record of the run's processes and Chrome's trace.
 */

import { execFile } from 'node:child_process';
import { accessSync, closeSync, constants, existsSync, openSync, readdirSync, readFileSync, readlinkSync, readSync, statSync, unlinkSync, writeFileSync } from 'node:fs';
import { delimiter, isAbsolute, join } from 'node:path';
import { bindAttempts } from './attempt-log.js';
import { lasting } from './preflight.js';
import { keepHistory } from './page-history.js';
import { keepBoth, keepBothStaged, readMemory, startBrowserTrace, traceReady, wanted, TRACE_COMPLETE_MS, TRACE_END_MS } from './flight-recorder.js';
import { callOfThread, diskEvidence, futexEvidence, futexWordMemory, missingEvidence, pageProbes, sanitizerReports, symbolEvidence } from './evidence.js';
import { runnerLoad, sampleRunner } from './runner-load.js';
import { waitedCall } from './flight-watchdog.js';
import { pressRecord } from './press-record.js';
import { held, untilEvent } from './budget-wait.js';

// the duration of an instrument (the CPU window, the probe's cadence) is `lasting` of preflight.js, the one span helper (quire#976, keyword: window)
export { lasting };

const ANSWER_MS = 5000;     // a page that takes longer to evaluate is captured
const PROBE_EVERY_MS = 2000;
const SCAN_EVERY_MS = 1000; // new contexts and pages are armed this often
const COMMAND_MS = 2000;    // how long a DevTools command is waited for
const HARVEST_MS = 1000;
// After a read the page did not answer, none is made for this long (#715), unless the
// probe hears from the page sooner (it asks every PROBE_EVERY_MS and resets it). 5 s,
// by what comparable breakers do: Hystrix's circuit stays open for sleepWindowInMilliseconds
// 5000 after calls that time out at 1000 ms, the same ratio as HARVEST_MS here (the
// Hystrix wiki, Configuration); resilience4j's waitDurationInOpenState (60 s) and Envoy's
// outlier base_ejection_time (30 s) protect a service from load and guard a remote
// dependency, where this guards only a diagnostic read, whose cost is a lost sample, so it
// is the short end. It is also ANSWER_MS: a page silent that long is captured by the probe.
const DEAF_MS = 5000;
const LONG_TASKS_MOST = 300;
const ATTEMPTS_MOST = 300;
const LOAD_WINDOW_MS = 60000; // the runner's load, as far back as a capture reports it (#600)
// a test's pages are captured this long before its timeout (a third of a shorter one)
const TIMEOUT_MARGIN_MS = 15000;

// The native stacks (#575, #591) of a page judged frozen. Every external
// command that can never answer (a frozen renderer's gdb, stack tools, /proc reads) has a limit, so a capture never hangs the run; a command that ends by itself (dmesg,
// readelf, dpkg, the version calls, gzip) has none: its exit is the event (quire#1445)
// the renderers' main threads and CPU time are read over this long; main-thread-sleeps.js measures the same window (keyword: main thread sleeps)
export const CPU_WINDOW_MS = 1000;
// What a frozen renderer's CPU is under over CPU_WINDOW_MS; the capture does not decide by it (a starved busy renderer is under it too): it decides by
// the sleeps of the main thread (quire#1493, keyword: main thread sleeps). Its one use is the spec's bound on a SIGSTOPped renderer's CPU. Measured when the constant was set, before quire#1493 (a 2 s window, Chrome headless shell): a
// renderer in a synchronous loop used 0.98 s of CPU per second, an idle
// one and a SIGSTOPped one 0 s, and the frozen renderers of #575 and #591
// 0 s and 0.02 s. Whether a page that is only slow (heavy layout:
// pathological.spec.js, #522's 15 s layout) is attached to is busyRenderers'
// (a page that sleeps often, collecting garbage while it lays out, can be
// judged frozen: its limits).
export const FROZEN_CPU_SECONDS = 0.1;
const GDB_SECONDS = 15;                 // the backtraces: `timeout` ends gdb after this plus CORE_SECONDS (and kills it 1 s later)
// A core file of each frozen renderer is written by the same gdb, after the
// backtraces (stack first, then core), so the renderer is stopped once. The
// whole of gdb's time, the backtraces and the core, is bounded by `timeout`
const CORE_SECONDS = 15;
// Limits on what is kept: the core as gdb writes it, and gzipped (what is uploaded)
export const CORE_MAX_BYTES = 1024 * 1024 * 1024;
export const CORE_GZ_MAX_BYTES = 200 * 1024 * 1024;
const GZIP_MS = 60000; // the budget a test is given for gzip of a core (the call itself has no limit: it ends with the process, quire#1445)
const CORE_QUIET_MIN_BYTES = 16 * 1024 * 1024; // an empty mapping at least this large is left out of the core
const CORE_QUIET_MOST = 200;
const GDB_MS = (GDB_SECONDS + CORE_SECONDS) * 1000 + 2000; // node's own limit on the same command: after `timeout -s KILL`, so a backstop
const HELPER_MS = 5000;                 // the sudo tail of /proc (it can block on a frozen process) and the teardown's abort; readelf, dpkg, the version calls and gzip end by themselves and have none
const NATIVE_MOST = 6;                  // renderers whose stacks are taken, at once
const CORE_MOST = 2;                    // and whose core is written too (a core is up to CORE_MAX_BYTES of disk until it is gzipped)
const STACK_FRAMES = 40;
const FALLBACK_MS = 10000;              // eu-stack, pstack: each, when gdb gave no stacks
export const TEARDOWN_MS = 10000;

/**
 * The room a test's budget is given for the kernel ring's snapshot, which has no limit of its own since quire#1445 (it waits for the ring lock and reads the whole
 * ring): not a limit, an allowance. A test that runs alone has a young ring, and the crash tests ran 4.4 to 4.8 s in all (run 49047418131); one
 * that takes more is ended by the test's budget with what it waited for and the state (budget-wait.js), not by this.
 */
const SNAPSHOT_ALLOWANCE_MS = 60000;
/**
 * The room a test's budget is given for the capture of a page that answers; not a bound of the capture (quire#1445): the DevTools waits in `record` and
 * `captureArmed` have limits (the arming (1 command) and the page's evaluate (1)), the kernel's log (dmesg) ends by itself and has none, and a test that waits
 * for the capture waits for its end, with the test's budget as the only limit. The renderers' CPU time is taken alongside. 2 x 2 s + 5 s = 9 s.
 */
export const CAPTURE_MOST_MS = 2 * COMMAND_MS + HELPER_MS;
/**
 * The time a test is given for a crash's record after the browser is gone (quire#1055): the kernel ring's snapshot, which has no limit of its own (the ring lock,
 * then the read of the whole ring: SNAPSHOT_ALLOWANCE_MS) and the browser's trace (TRACE_END_MS for the end and TRACE_COMPLETE_MS for its completion, limits that stay:
 * a frozen browser may never answer). The wait for the record has no limit but the test's budget; this is the room that budget is given.
 */
export const CRASH_RECORD_MOST_MS = SNAPSHOT_ALLOWANCE_MS + TRACE_END_MS + TRACE_COMPLETE_MS;

/**
 * The room a test's budget is given for what the native stacks of a frozen page add; not a bound of the capture (quire#1445). The steps that keep a limit: an
 * evaluate of the page (1 command); the renderers' CPU time awaited (the browser session, two reads and CPU_WINDOW_MS); the kernel ring's snapshot and Chrome's
 * trace (FLIGHT_MOST_MS); `sudo tail` for the kernel stacks (HELPER_MS); gdb on the stopped renderer (GDB_MS), after another tracer of it has ended (GDB_MS); the two fallback stack tools when gdb gave none
 * (FALLBACK_MS), again for the browser and GPU processes. The steps that end by themselves have none and are in the room only as what a test is given: gdb's
 * version, readelf (the binary's notes, sections and version, the system libraries' notes), dpkg, dmesg and gzip of the core (GZIP_MS). The test waits for the
 * capture's end, and the test's budget is its only limit.
 */
export const FLIGHT_MOST_MS = SNAPSHOT_ALLOWANCE_MS + TRACE_END_MS + TRACE_COMPLETE_MS; // the kernel's ring written, Chrome's trace ended and its completion awaited
export const NATIVE_MOST_MS = FLIGHT_MOST_MS + COMMAND_MS + (3 * COMMAND_MS + CPU_WINDOW_MS) + HELPER_MS + 8 * HELPER_MS + 2 * GDB_MS + GZIP_MS + 2 * FALLBACK_MS
  + 2 * FALLBACK_MS; // the browser's and the GPU's fallback tools


/** How a promise ended within `ms`: { answered, ms, value } or { error } or { answered: false }. */
async function within(promise, ms) {
  const started = Date.now();
  let timer;
  // clock: a DevTools command or a page's evaluate that a frozen page may never answer: COMMAND_MS and ANSWER_MS end the wait (the watch's own, outside the test's steps)
  const silent = new Promise((resolve) => { timer = setTimeout(() => resolve({ answered: false, ms }), ms); });
  const outcome = Promise.resolve(promise).then(
    (value) => ({ answered: true, ms: Date.now() - started, value }),
    (error) => ({ answered: true, ms: Date.now() - started, error: String(error && error.message || error).slice(0, 300) }));
  // clock: the limit of a step the caller names (`within(promise, ms)`): the test of a limit itself, and the recorder's own steps whose peer may never answer
  try { return await Promise.race([outcome, silent]); } finally { clearTimeout(timer); }
}

/**
 * A page's watch: its history and its timing. No DevTools client is made (pwa#289, quire#1133: gen-pwa test's preload is the page's one),
 * so a page that is already stuck in a loop is watched all the same, and a test that freezes one asks for a session of its own first
 * (`session` of the watch).
 */
export async function arm(page) {
  const armed = { history: keepHistory(page) };
  await watchTiming(page, armed);
  return armed;
}

/**
 * What decides a failure on a page that was slow to answer, not frozen (#600),
 * kept while the page is alive, since its pages are closed before a failed
 * test's fixtures end: the long tasks and long animation frames the
 * page's own PerformanceObserver saw (the page's script keeps them in
 * `__quireStall`, a property nothing enumerates; the probe takes them every
 * 2 s), and the attempts themselves. Nothing here fails: a read that cannot
 * be made is written as "not available: why".
 */
const NO_METRICS = 'Performance.getMetrics needs a DevTools client, and this watch makes none (pwa#289)';
const OBSERVE_LONG_TASKS = `(() => { try {
  if (globalThis.__quireStall) return;
  const kept = [];
  Object.defineProperty(globalThis, '__quireStall', { value: kept });
  const note = (entry) => { if (kept.length >= 200) return;
    // which entry of the app took the time (quire#1438, the opening of quire#1422; area: a page that was slow, not frozen): its invoker's type, char position, start
    const scripts = (entry.scripts || []).slice(0, 3).map((script) => ({ source: String(script.sourceURL || '').slice(-80), invoker: String(script.invoker || '').slice(0, 80), ms: Math.round(script.duration),
      ...(script.invokerType ? { invokerType: String(script.invokerType).slice(0, 40) } : {}),
      ...(script.sourceFunctionName ? { function: String(script.sourceFunctionName).slice(0, 80) } : {}),
      ...(typeof script.sourceCharPosition === 'number' ? { charPosition: script.sourceCharPosition } : {}),
      ...(typeof script.executionStart === 'number' ? { startOffsetMs: Math.round(script.executionStart - entry.startTime) } : {}),
      ...(typeof script.forcedStyleAndLayoutDuration === 'number' ? { layoutMs: Math.round(script.forcedStyleAndLayoutDuration) } : {}),
      ...(typeof script.pauseDuration === 'number' ? { pauseMs: Math.round(script.pauseDuration) } : {}) }));
    kept.push({ type: entry.entryType, at: Math.round(performance.timeOrigin + entry.startTime), ms: Math.round(entry.duration),
      ...(entry.blockingDuration !== undefined ? { blockingMs: Math.round(entry.blockingDuration) } : {}),
      ...(entry.renderStart ? { renderStartMs: Math.round(entry.renderStart - entry.startTime) } : {}),
      ...(entry.styleAndLayoutStart ? { styleAndLayoutStartMs: Math.round(entry.styleAndLayoutStart - entry.startTime) } : {}),
      ...(scripts.length ? { scripts } : {}) }); };
  for (const type of ['longtask', 'long-animation-frame']) {
    try { new PerformanceObserver((list) => list.getEntries().forEach(note)).observe({ type, buffered: true }); } catch (unsupported) { /* this browser lacks the type */ }
  }
} catch (failure) { /* the page goes on without it */ } })()`;

async function watchTiming(page, armed) {
  const timing = { entries: [], longTasks: [], notes: [], unavailable: null };
  armed.timing = timing;
  timing.push = (entry) => { timing.entries.push(entry); if (timing.entries.length > ATTEMPTS_MOST) timing.entries.shift(); };
  // A page that did not answer the harvest just now will not answer the next (#715): the harvest after a failed one waits HARVEST_MS, and
  // the reads in the DEAF_MS after it are not made. Any read that is answered ends it.
  let harvestDeafSince = 0;
  const harvestDeaf = () => harvestDeafSince !== 0 && Date.now() - harvestDeafSince < DEAF_MS;
  // the probe had an answer from the page: it is not deaf to the harvest
  timing.heardFrom = () => { harvestDeafSince = 0; };
  // DevTools' Performance metrics need a DevTools client, which this watch does not make (pwa#289): an attempt says so
  timing.metrics = async () => ({ unavailable: NO_METRICS });
  // the long tasks seen since the last harvest: the page keeps them, this takes them
  // `answering`: the probe has just had an answer from the page, whatever the last read did
  timing.harvest = async (answering = false) => {
    if (page.isClosed() || (!answering && harvestDeaf())) return;
    const read = await within(page.evaluate(() => { const kept = globalThis.__quireStall; return kept ? kept.splice(0) : []; }), HARVEST_MS);
    harvestDeafSince = read.answered ? 0 : Date.now();
    if (Array.isArray(read.value)) {
      timing.longTasks.push(...read.value);
      if (timing.longTasks.length > LONG_TASKS_MOST) timing.longTasks.splice(0, timing.longTasks.length - LONG_TASKS_MOST);
    }
  };
  timing.snapshot = () => ({
    note: 'long tasks are the page\'s PerformanceObserver entries (longtask: a task over 50 ms; long-animation-frame: a frame over 50 ms, with its blocking time, where rendering and style and layout began, and each script\'s source, invoker and its type, function, char position, start in the frame, forced layout and pause), `at` in epoch ms, the same clock as an attempt\'s startedAt; devtools is not available: this watch makes no DevTools client',
    notAvailable: timing.unavailable,
    attempts: timing.entries,
    longTasks: timing.longTasks,
  });
  bindAttempts(page, timing);
  timing.unavailable = `not available: ${NO_METRICS}`;
  // the page's own observer, for the pages made later by a navigation and the one already there (page.evaluate: no DevTools client)
  try {
    await page.addInitScript(OBSERVE_LONG_TASKS);
    await within(page.evaluate(OBSERVE_LONG_TASKS), COMMAND_MS);
  } catch (error) {
    timing.unavailable = `not available: ${String(error && error.message || error)}`;
  }
}

/**
 * What each thread of a process is doing, from /proc (Linux): its name,
 * state (R running, S sleeping, D waiting on the disk) and the kernel
 * function it waits in, counted. A renderer that answers nothing and uses
 * no CPU is waiting for something outside script (#575): this says what.
 */
function threadStates(pid) {
  try {
    const counts = new Map();
    for (const thread of readdirSync(`/proc/${pid}/task`)) {
      const read = (file) => { try { return readFileSync(`/proc/${pid}/task/${thread}/${file}`, 'utf8').trim(); } catch (error) { return '?'; } };
      const stat = read('stat');
      const state = stat.slice(stat.lastIndexOf(')') + 2, stat.lastIndexOf(')') + 3);
      const key = `${read('comm')} ${state} ${read('wchan')}`;
      counts.set(key, (counts.get(key) || 0) + 1);
    }
    return [...counts].map(([thread, count]) => `${count} x ${thread}`);
  } catch (error) {
    return [String(error && error.message || error)];
  }
}

/** A file's text, or its error code in parentheses, as the kernel views here write a file that cannot be read. */
const readOrCode = (path) => { try { return readFileSync(path, 'utf8'); } catch (error) { return `(${error.code || error.message})`; } };

/**
 * What a process's main thread is blocked in (#591): the system call it
 * sleeps in and its arguments (`syscall`: for a futex, the address it
 * waits on, so two processes' threads waiting on one another can be told
 * from a thread waiting for nothing) and, where the kernel lets this user
 * read it, its kernel stack. Every thread of the process whose state is
 * not S or R, or every one that waits in a futex or a poll, is not listed:
 * only the main thread, which is the one a page's script runs on.
 */
function mainThreadWait(pid) {
  const read = (file) => { try { return readFileSync(`/proc/${pid}/${file}`, 'utf8').trim(); } catch (error) { return `(${error.code || error.message})`; } };
  // read past the signals of V8's profiler (keyword: flight recorder, quire#1427)
  return { syscall: waitedCall(pid, { read: readOrCode }).trim(), kernelStack: read('stack') };
}

/**
 * The open files of a process that are sockets or pipes, counted by kind
 * (a renderer that waits on a browser process waits on one of its mojo
 * pipes, a unix socket): with the threads' states, whether the process
 * waits on another one.
 */
function openChannels(pid) {
  try {
    const counts = new Map();
    for (const fd of readdirSync(`/proc/${pid}/fd`)) {
      let target = '?';
      try { target = readlinkSync(`/proc/${pid}/fd/${fd}`); } catch (error) { target = '?'; }
      const kind = target.startsWith('socket:') ? 'socket' : target.startsWith('pipe:') ? 'pipe' : target.startsWith('/') ? 'file' : target.replace(/[:\[].*/, '') || 'other';
      counts.set(kind, (counts.get(kind) || 0) + 1);
    }
    return [...counts].map(([kind, count]) => `${count} x ${kind}`);
  } catch (error) {
    return [String(error && error.message || error)];
  }
}

/** The machine's load, pressure and free memory when a page stalls: a starved machine is not the page's fault. */
function machineState() {
  const text = (file) => { try { return readFileSync(file, 'utf8'); } catch (error) { return ''; } };
  const free = /MemAvailable:\s+(\d+) kB/.exec(text('/proc/meminfo'));
  // pressure stall information (cpu, io, memory): the share of the last 10 s that tasks waited for the resource
  const pressure = {};
  for (const resource of ['cpu', 'io', 'memory']) pressure[resource] = text(`/proc/pressure/${resource}`).trim().split('\n');
  return { loadAverage: text('/proc/loadavg').trim(), memoryAvailableMiB: free ? Math.round(+free[1] / 1024) : null, pressure };
}

// Kernel evidence: read-only, bounded, and a failure is written as `unavailable: <why>`.
export const CGROUP_FILES = ['memory.events', 'memory.current', 'memory.max', 'cpu.stat', 'cgroup.freeze'];
export const KERNEL_LOG_PATTERN = /oom|killed process|out of memory|hung task|blocked for more than/i;
export const KERNEL_LOG_LINES = 200;
export const READ_MOST = 16384;

/** A file's text, at most READ_MOST bytes of it, trimmed. Throws as a read does. */
function readBounded(file) {
  // clock: a regular file or a /proc file read once: it ends by itself
  const descriptor = openSync(file, 'r');
  try {
    const buffer = Buffer.alloc(READ_MOST);
    const bytes = readSync(descriptor, buffer, 0, READ_MOST, 0);
    return buffer.subarray(0, bytes).toString('utf8').trim();
  } finally {
    closeSync(descriptor);
  }
}

/**
 * One process's cgroup (v2), as /proc/<pid>/cgroup names it, and the files
 * CGROUP_FILES names in that cgroup's directory. `roots` replaces /proc and
 * /sys/fs/cgroup (the tests' stand-in trees).
 */
export function cgroupEvidence(pid, roots = {}) {
  const procRoot = roots.proc || '/proc';
  const cgroupRoot = roots.cgroup || '/sys/fs/cgroup';
  let text;
  try {
    text = readBounded(join(procRoot, String(pid), 'cgroup'));
  } catch (error) {
    return { pid, unavailable: `unavailable: /proc/${pid}/cgroup: ${error.code || error.message}` };
  }
  const v2 = text.split('\n').find((line) => line.startsWith('0::'));
  if (!v2) return { pid, unavailable: 'unavailable: no cgroup v2 line in /proc/<pid>/cgroup (cgroup v1 only, or none)' };
  const path = v2.slice(3);
  const directory = join(cgroupRoot, path);
  const files = {};
  for (const name of CGROUP_FILES) {
    try {
      files[name] = readBounded(join(directory, name));
    } catch (error) {
      files[name] = `unavailable: ${error.code || error.message}`;
    }
  }
  return { pid, path, directory, files };
}

/**
 * The last KERNEL_LOG_LINES lines of the kernel's log that match
 * KERNEL_LOG_PATTERN (`dmesg`, as root or through sudo, as the gdb path
 * runs its commands): { lines, matched } or { unavailable }.
 */
export async function kernelLog(scope) {
  const path = whichExecutable('dmesg');
  if (!path) return { unavailable: 'unavailable: dmesg is not installed' };
  const out = await runPrivileged([path], null, undefined, scope);
  if (!out.ok) return { unavailable: `unavailable: ${(cap((out.stderr || '').trim(), 200) || out.error || 'dmesg gave no output').replace(/\s+/g, ' ')}` };
  const matched = out.stdout.split('\n').filter((line) => KERNEL_LOG_PATTERN.test(line));
  return { lines: matched.slice(-KERNEL_LOG_LINES), matched: matched.length };
}

/** The cgroups of these processes and the kernel's log, never throws. */
export async function kernelEvidence(pids, scope = nativeScope(), roots = {}) {
  return { cgroups: pids.map((pid) => cgroupEvidence(pid, roots)), kernelLog: await kernelLog(scope) };
}

const TICKS_PER_SECOND = 100; // USER_HZ, 100 on Linux for every architecture the runners use
// V8's CPU profiler thread (`v8:ProfEvntProc`) samples every thread of a renderer while Chrome's ring holds the profiler's category (quire#1422, TRACE_CATEGORIES
// of flight-recorder.js): about 0.1 to 0.15 s of CPU a second in a renderer that does nothing. That is the recorder's own cost, not the page's, so it is not the
// page's CPU: a renderer that used only that is idle (a frozen page, a page that waits), as it was before the recorder held the category.
const PROFILER_THREAD = /^v8:Prof/;
// How many times a reading reads the state of each renderer's main thread over its window (keyword: main thread sleeps)
export const MAIN_THREAD_READS = 10;

// A read of /proc that failed because the process exited: its directory is gone (ENOENT) or it went while read (ESRCH) (keyword: main thread sleeps)
const exited = (error) => error.code === 'ENOENT' || error.code === 'ESRCH';

/** The state letter of a process's main thread (the leader, /proc/<pid>/stat: R runnable, S or D waiting, T stopped), or ? when the process exited. `root` is /proc. */
export function mainThreadState(pid, root = '/proc') {
  try {
    const stat = readFileSync(`${root}/${pid}/stat`, 'utf8');
    return stat.slice(stat.lastIndexOf(')') + 2, stat.lastIndexOf(')') + 3);
  } catch (error) {
    if (exited(error)) return '?';
    throw error;
  }
}

/**
 * How many times a process's main thread has gone to sleep (voluntary_ctxt_switches of /proc/<pid>/task/<pid>/status: the kernel counts one each time
 * the thread blocks, and none for a run of it that is preempted or waits for a CPU), or null when the process exited (a status with no count throws). `root` is /proc (keyword: main thread sleeps)
 */
export function mainThreadSleeps(pid, root = '/proc') {
  try {
    const found = /^voluntary_ctxt_switches:\s*(\d+)$/m.exec(readFileSync(`${root}/${pid}/task/${pid}/status`, 'utf8'));
    return Number(found[1]);
  } catch (error) {
    if (exited(error)) return null;
    throw error;
  }
}

// A main thread that runs script begins fewer sleeps than this over the window, and a hung one under V8's profiler begins more: main-thread-sleeps.js
// measures both on real Chrome, with the profiler off and on and with spinning programs (keyword: main thread sleeps); the pull request that set it
// (quire#1504) holds its runs, and a change of the bound runs it again
export const BUSY_SLEEPS_MOST = 500;

/**
 * The renderers of a reading (`rendererCpu`) that are busy, not frozen, when their page does not answer: the one decision `capture` makes of it
 * (keyword: main thread sleeps). A renderer is busy when its main thread began fewer than BUSY_SLEEPS_MOST sleeps over the window and was runnable (R)
 * at the last read: a thread that runs script does not block, whether the runner gives it the CPU or keeps it waiting for one. A frozen one sleeps:
 * under V8's profiler each signal wakes it and it sleeps again (thousands of times a second, and the handler or the wait for a CPU can keep it
 * runnable at every read, flight-watchdog.js's `waitedCall`), and with no profiler it sleeps through the window, waiting (S, D) or stopped (T) at the
 * last read. How much CPU or time it had, or how many reads found it runnable, do not decide. Its limits: a busy page whose main thread blocks
 * BUSY_SLEEPS_MOST times or more in the window (it waits on other threads that often, as a page that collects garbage in parallel while it lays out
 * can) is judged frozen; a frozen thread that the scheduler gives so little CPU that it handles fewer than BUSY_SLEEPS_MOST of the profiler's signals
 * in the window, and that is runnable at the last read, is judged busy; and every renderer is judged, not only the page's own, so an idle neighbour
 * whose main thread is runnable at the one last read (a timer it runs at that instant) is busy, and the page that does not answer is presumed busy and
 * not attached to: one read decides, where main's rule (a renderer that used FROZEN_CPU_SECONDS or more) counted an idle one busy only when it used that
 * much. main-thread-sleeps.js counts how many reads found its idle page runnable (the pull request that set the rule holds its runs)
 */
export function busyRenderers(renderers) {
  return renderers.filter((process) => process.mainThreadSleeps < BUSY_SLEEPS_MOST && process.mainThreadStates.endsWith('R'));
}

/** The renderers of a reading that `capture` gives `busyRenderers`: those there at the window's start (a renderer that began in it has no earlier CPU, null) */
export function judgedRenderers(reading) {
  return reading.filter((process) => process.type === 'renderer' && process.cpuSeconds !== null);
}

/** Each thread of a process, tid -> { comm, ticks } (user + system), from /proc/<pid>/task (`root` is /proc). A process that is gone throws. */
export function threadTicks(pid, root = '/proc') {
  const threads = new Map();
  for (const tid of readdirSync(`${root}/${pid}/task`)) {
    try {
      const stat = readFileSync(`${root}/${pid}/task/${tid}/stat`, 'utf8');
      const fields = stat.slice(stat.lastIndexOf(')') + 2).split(' ');
      threads.set(tid, { comm: readFileSync(`${root}/${pid}/task/${tid}/comm`, 'utf8').trim(), ticks: +fields[11] + +fields[12] });
    } catch (error) {
      if (error.code !== 'ENOENT' && error.code !== 'ESRCH') throw error; // a thread that ended between the listing and the read; any other error is real
    }
  }
  return threads;
}

/** The seconds of CPU the profiler threads used between two reads of `threadTicks`; a thread the first read does not have (the profiler's starts with the trace) used all its ticks. */
export function profilerSeconds(before, after) {
  let ticks = 0;
  for (const [tid, thread] of after) if (PROFILER_THREAD.test(thread.comm)) ticks += thread.ticks - (before.has(tid) ? before.get(tid).ticks : 0);
  return ticks / TICKS_PER_SECOND;
}

/**
 * Each renderer process's CPU time (s) over `window`, from the browser's own session, less what the recorder's profiler thread used (`profilerSeconds`).
 * `root` is /proc, or a stand-in of it (a test's). `window` is a number of ms, or a promise (quire#1462, keyword: cpu-gate): the second read is then made when it settles, so a test that holds
 * work open reads the CPU of that work, not of a span of the clock the runner may have given the renderer less than a span of (`overSeconds` is null).
 * `window` may also be a function, called with each step's number (0 to MAIN_THREAD_READS - 1) for a promise that ends the step: a test's, which sets what each read finds.
 * Each renderer there at the window's start has the state letters of its main thread, one a step (`mainThreadStates`), and the sleeps it began
 * from the window's start to its last read (`mainThreadSleeps`, a number: keyword: main thread sleeps; a stand-in tree without the main thread reads as 0 sleeps and state ?, not busy); one there
 * at both reads of the browser also has what the browser counted before the take-off (`processSeconds`), the profiler threads it has
 * (`profilerThreads`) and, when they ticked, the seconds taken off (`profilerSeconds`, keyword: cpu record).
 */
export async function rendererCpu(browser, window, root = '/proc') {
  const ms = typeof window === 'number' ? window : null;
  // a window of a number of ms is MAIN_THREAD_READS steps of a part of it, a promise one step, and a function a step a call (a test's, which sets each one): after
  // each step the state of every renderer's main thread is read (keyword: main thread sleeps)
  const steps = typeof window === 'function' ? window : ms === null ? null : () => lasting(ms / MAIN_THREAD_READS);
  let session;
  try {
    session = (await within(browser.newBrowserCDPSession(), COMMAND_MS)).value;
    if (!session) return { error: 'no browser session' };
    const read = async () => {
      const result = await within(session.send('SystemInfo.getProcessInfo'), COMMAND_MS);
      // every process of the browser, not only the renderers (#591): a
      // renderer that waits on the browser process or the GPU process is
      // told from one that waits for nothing by what those are doing
      return result.value ? result.value.processInfo : null;
    };
    const before = await read();
    const threadsBefore = new Map((before || []).filter((process) => process.type === 'renderer').map((process) => [process.id, threadTicks(process.id, root)]));
    const states = new Map([...threadsBefore.keys()].map((pid) => [pid, '']));
    const readStates = () => { for (const [pid, letters] of states) states.set(pid, letters + mainThreadState(pid, root)); };
    // the sleeps are counted from the window's start to its last read (keyword: main thread sleeps)
    const sleepsBefore = new Map([...states.keys()].map((pid) => [pid, mainThreadSleeps(pid, root)]));
    const sleepsAfter = new Map();
    const readSleeps = () => { for (const pid of states.keys()) sleepsAfter.set(pid, mainThreadSleeps(pid, root)); };
    if (steps) {
      for (let step = 0; step < MAIN_THREAD_READS; step += 1) { await steps(step); readStates(); }
    } else {
      await window;
      readStates();
    }
    readSleeps();
    const after = await read();
    if (!before || !after) return { error: 'SystemInfo.getProcessInfo did not answer' };
    return after.map((process) => {
      const earlier = before.find((other) => other.id === process.id);
      // a renderer that began after the first read has no earlier CPU (null) and no earlier threads; the clamp is the ticks' 10 ms against cpuTime's exact seconds
      const threadsAfter = earlier && process.type === 'renderer' ? threadTicks(process.id, root) : null;
      const profiler = threadsAfter ? profilerSeconds(threadsBefore.get(process.id), threadsAfter) : 0;
      const result = { pid: process.id, type: process.type, cpuSeconds: earlier ? +Math.max(0, process.cpuTime - earlier.cpuTime - profiler).toFixed(3) : null, overSeconds: ms === null ? null : ms / 1000 };
      if (profiler) result.profilerSeconds = profiler;
      if (states.has(process.id)) {
        result.mainThreadStates = states.get(process.id);
        // on a real /proc both reads are counts: a renderer whose read found it exited (null) is not in the second read, or its threadTicks above threw;
        // a stand-in tree with other threads but not the main thread's stat and status reads null twice, so 0 sleeps beside state ?, which is not busy
        result.mainThreadSleeps = sleepsAfter.get(process.id) - sleepsBefore.get(process.id);
      }
      // what the browser counted before the profiler thread was taken off, so the take-off is read from the record (keyword: cpu record)
      if (threadsAfter) {
        result.processSeconds = +(process.cpuTime - earlier.cpuTime).toFixed(3);
        // the profiler threads the renderer has, whatever CPU the runner gave them (keyword: cpu record)
        result.profilerThreads = [...threadsAfter.values()].filter((thread) => PROFILER_THREAD.test(thread.comm)).length;
      }
      return result;
    });
  } catch (error) {
    return { error: String(error && error.message || error) };
  } finally {
    if (session) session.detach().catch(() => {});
  }
}

/**
 * An external command, run to its end or to `ms` (none when `ms` is null: it ends with its own exit, or the watch's teardown (`scope.abort`) kills it),
 * whichever is first, and never rejected: { ok, code, stdout, stderr, ms, timedOut, error }. It runs
 * in a process group of its own, which is killed (SIGKILL) at `ms` when there is one; a command with none is one that ends by itself. A command that needs root and so runs
 * through sudo is also wrapped, inside sudo, in `timeout -s KILL` (see
 * `privileged`), because a SIGKILL of sudo reaches no process of root's:
 * `timeout` is the one that ends the command, `ms` being the later backstop.
 */
function run(command, args, ms, env, scope) {
  // clock: a child that ends by itself, or at `ms` where it has one (a frozen renderer's gdb and stack tools); the watch's teardown (`scope.abort`) ends the rest
  return new Promise((resolve) => {
    const started = Date.now();
    const done = (outcome) => resolve({ stdout: '', stderr: '', timedOut: false, ...outcome, ms: Date.now() - started });
    let child;
    if (scope && scope.aborted) return done({ ok: false, code: 'aborted', error: 'not started: the watch was stopped' });
    try {
      // clock: the child of the promise above: it ends by itself or at `ms`, and the watch's teardown ends the rest
      // clock: the limit is the caller's `ms`, null (none) for every step that ends by itself; a number only for a step whose peer may never answer (a frozen renderer's stack)
      child = execFile(command, args, { timeout: ms == null ? 0 : ms, killSignal: 'SIGKILL', maxBuffer: 16 * 1024 * 1024, env: { ...process.env, ...env }, encoding: 'utf8', detached: true },
        (error, stdout, stderr) => {
          // whatever is left in the group (a grandchild that kept running) goes too
          if (scope && child) scope.children.delete(child);
          try { if (child && child.pid) process.kill(-child.pid, 'SIGKILL'); } catch (gone) { /* no such group: nothing left */ }
          done({
            ok: !error,
            code: error ? (typeof error.code === 'number' ? error.code : String(error.code || error.signal || 'error')) : 0,
            stdout: stdout || '',
            stderr: stderr || '',
            timedOut: !!(error && error.killed),
            error: error ? String(error.message || error).slice(0, 300) : undefined,
          });
        });
      if (scope) scope.children.add(child);
    } catch (error) {
      done({ ok: false, code: 'error', error: String(error && error.message || error).slice(0, 300) });
    }
  });
}

const isRoot = typeof process.getuid === 'function' && process.getuid() === 0;
/**
 * A command that needs root, ended by `timeout -s KILL <seconds>` as root (so
 * the real command is killed even if sudo is not), through sudo without a
 * password prompt where this user is not root (the runners allow it).
 */
function privileged(args, ms) {
  // KILL, not TERM then KILL: a gdb that is ended with TERM or INT leaves the process it is attached to
  // stopped for good (measured by the review), and a killed gdb is detached from it by the kernel
  // no `ms` (null): a command that ends by itself is waited for to its exit, and the watch's teardown (scope.abort) ends it with the test
  const limited = ms == null ? args : ['timeout', '-s', 'KILL', String(Math.max(1, Math.floor(ms / 1000) - 2)), ...args];
  return isRoot ? limited : ['sudo', '-n', ...limited];
}
const runPrivileged = (args, ms, env, scope) => { const full = privileged(args, ms); return run(full[0], full.slice(1), ms, env, scope); };

/**
 * What a watch has running outside node: its commands' children, and whether
 * it was stopped (then none starts). `abort` ends them, SIGTERM to each
 * process group (sudo relays it to `timeout`, which ends gdb; as root the group
 * is killed outright) and SIGKILL a second later, so a gdb that is attached to a
 * renderer lets go and the renderer runs again.
 */
export function nativeScope() {
  const token = `QUIRE_STALL_${Math.random().toString(36).slice(2, 10)}`;
  return {
    aborted: false,
    token,
    children: new Set(),
    attached: new Set(),   // the pids gdb is attached to now
    /**
     * Ends what this watch runs: SIGKILL to each child's process group (all a root user can
     * reach; sudo's group is root's, out of reach of one that is not) and `pkill -KILL -f` of the
     * token that gdb's command line carries, as root through sudo, so `timeout` and gdb are
     * killed whoever started them (KILL: gdb ended by TERM or INT leaves its process stopped),
     * and then SIGCONT to every pid gdb was attached to, which a gdb ended in the middle of a call
     * into the process can still leave stopped. Without any of it gdb still ends by `timeout -s
     * KILL`, about 30 s after it started. A gdb ended during a call into the renderer can leave
     * it broken, not only stopped: that is a renderer that was frozen.
     */
    async abort() {
      this.aborted = true;
      const groups = [...this.children].map((child) => child.pid).filter(Boolean);
      for (const group of groups) { try { process.kill(-group, 'SIGKILL'); } catch (gone) { /* it ended, or it is root's */ } }
      // the pattern matches the token in gdb's command line and not pkill's own
      const pattern = `[${token[0]}]${token.slice(1)}`;
      await runPrivileged(['pkill', '-KILL', '-f', pattern], null);
      await Promise.all([...this.attached].map((pid) => resume(pid)));
      return groups.length;
    },
  };
}

/** SIGCONT, as root through sudo where this user cannot: a renderer a gdb let go of stopped runs again. */
async function resume(pid) {
  try { process.kill(pid, 'SIGCONT'); return true; } catch (error) { /* not ours to signal: root's? try sudo */ }
  const out = await runPrivileged(['kill', '-CONT', String(pid)], null);
  return out.ok;
}

const cap = (text, most) => (text.length > most ? `${text.slice(0, most)}\n... (${text.length - most} more characters cut)` : text);

// A path to gdb, instead of the one PATH finds (the specs' stand-in). An
// absolute path, not a PATH entry: the privileged command runs under sudo,
// whose own PATH (secure_path) is not this process's
const GDB_PATH_VARIABLE = 'QUIRE_STALL_GDB';

/** The absolute path of an executable on this process's PATH, or null. */
export function whichExecutable(name) {
  if (isAbsolute(name)) { try { accessSync(name, constants.X_OK); return name; } catch (missing) { return null; } }
  for (const directory of (process.env.PATH || '').split(delimiter)) {
    if (!directory) continue;
    try { accessSync(join(directory, name), constants.X_OK); return join(directory, name); } catch (missing) { /* not in this directory */ }
  }
  return null;
}

/**
 * gdb, if the machine has it, as an absolute path (the same one the
 * privileged command then runs). Nothing is installed here (a capture that
 * installs packages in the middle of a test run is a supply chain
 * decision): the e2e jobs install it in a visible step of check.yml
 * (a stopgap, bats-lang/pwa#109). Looked for when a page is frozen, so a
 * healthy job runs nothing.
 */
async function findGdb(scope) {
  const path = whichExecutable(process.env[GDB_PATH_VARIABLE] || 'gdb');
  if (!path) return { available: false, version: null, path: null, error: 'gdb is not installed' };
  const version = await run(path, ['--version'], null, undefined, scope);
  return { available: version.ok, version: version.ok ? version.stdout.split('\n')[0] : null, path, error: version.ok ? undefined : (version.error || 'gdb does not answer --version') };
}

// What a machine that cannot take the stacks says: gdb's own words when the kernel refuses to
// let it attach (Yama's ptrace_scope or a missing privilege), or sudo's when it wants a password
// or a terminal. The capture then says `unavailable` and goes on without them
export const CANNOT_ATTACH = /ptrace: (Operation not permitted|Permission denied)|Could not attach to process|yama\/ptrace_scope|sudo: (a password is required|a terminal is required|sorry, you are not allowed)|spawn sudo ENOENT|sudo: (command )?not found/;
/** This machine does not let gdb attach; a process another tracer holds is not that (keyword: one tracer). */
export const cannotAttach = (stacks) => !stacks.ok && !stacks.tracedBy && CANNOT_ATTACH.test(`${stacks.stderr}\n${stacks.text}\n${stacks.error}`);

// The tools that give a process's user-space stacks when gdb does not (not installed, or not
// allowed to attach), tried in this order and the first that answers is kept. eu-stack is
// elfutils' (Ubuntu's `elfutils`; `-m` names the module of each frame), pstack is the old
// script (`pstack` of Red Hat's, absent on Ubuntu)
// eu-stack prints "#0  0x...", pstack "0x...: ????"
const FRAME_LINE = /^(#0\s|0x[0-9a-f]+: )/m;
const FALLBACK_TOOLS = [
  { tool: 'eu-stack', args: (pid) => ['-p', String(pid), '-m', '-n', String(STACK_FRAMES)] },
  { tool: 'pstack', args: (pid) => [String(pid)] },
];

/**
 * The stacks of one process by the fallback tools: { ok, tried }, `tried` the
 * tools in order, each { tool, available, ... } and, for one that gave none,
 * `note: 'not available: <why>'`. Never throws.
 */
async function fallbackStacks(pid, scope) {
  const tried = [];
  for (const { tool, args } of FALLBACK_TOOLS) {
    const path = whichExecutable(tool);
    if (!path) { tried.push({ tool, available: false, note: `not available: ${tool} is not installed` }); continue; }
    const out = await runPrivileged([path, ...args(pid)], FALLBACK_MS, undefined, scope);
    // the frames decide, whatever the exit code (eu-stack exits 1 after printing some)
    const ok = FRAME_LINE.test(out.stdout);
    const why = (cap(out.stderr.trim(), 200) || out.error || 'it printed no frames').replace(/\s+/g, ' ');
    tried.push({ tool, available: true, path, ok, exitCode: out.code, ms: out.ms, stderr: cap(out.stderr, 2000), text: cap(out.stdout, 100000), note: ok ? undefined : `not available: ${tool} gave no stacks: ${why}` });
    if (ok) break;
  }
  return { ok: tried.some((each) => each.ok), tried };
}

const ANONYMOUS_CODE = '(anonymous executable memory)';

/** What the maps of a process say about where its code is: see `identity`. */
function parseMaps(text, exe) {
  const modules = new Map();     // path -> the lowest address of its first mapping
  const regions = [];            // every mapping, to say which one an address is in
  const exeMaps = [];
  const anonymousCode = [];      // executable memory with no file: JIT code (V8's), the vdso
  for (const line of text.split('\n')) {
    const found = /^([0-9a-f]+)-([0-9a-f]+) (\S+) ([0-9a-f]+) \S+ \d+\s*(.*)$/.exec(line);
    if (!found) continue;
    const [, start, end, perms, offset, name] = found;
    const path = name.replace(/ \(deleted\)$/, '');
    regions.push({ start: BigInt(`0x${start}`), end: BigInt(`0x${end}`), perms, path: path.startsWith('/') ? path : (perms.includes('x') ? ANONYMOUS_CODE : null) });
    if (path === exe) exeMaps.push(line.replace(/\s+/g, ' '));
    if (path.startsWith('/')) {
      if (!modules.has(path) || (BigInt(`0x${offset}`) === 0n && BigInt(`0x${start}`) < BigInt(`0x${modules.get(path)}`))) modules.set(path, start);
    } else if (perms.includes('x')) {
      anonymousCode.push(`${start}-${end} ${perms} ${name}`.trim());
    }
  }
  const info = { exeBase: modules.get(exe) || null, exeMaps, modules: [...modules].map(([path, base]) => ({ path, base })), anonymousCode: anonymousCode.slice(0, 64) };
  return { info, regions, bases: modules };
}

/**
 * What resolves a raw address of the process's stacks offline: the
 * binary's path, its GNU build id (readelf -n; the same download then
 * gives the symbols), the address it is loaded at and every other
 * module's, so address - exeBase is the offset in the binary. Kept apart
 * from gdb's text because the maps change when the process runs again.
 */
async function identity(pid, scope) {
  const result = { pid };
  let exe = null;
  try { exe = readlinkSync(`/proc/${pid}/exe`).replace(/ \(deleted\)$/, ''); } catch (error) { result.exeError = String(error.code || error.message); }
  result.exe = exe;
  let maps = null;
  try {
    maps = parseMaps(readFileSync(`/proc/${pid}/maps`, 'utf8'), exe);
    Object.assign(result, maps.info);
  } catch (error) { result.mapsError = String(error.code || error.message); }
  if (exe) {
    const notes = await run('readelf', ['-n', exe], null, undefined, scope);
    const id = /Build ID:\s*([0-9a-f]+)/.exec(notes.stdout);
    result.buildId = id ? id[1] : null;
    if (!id) result.buildIdError = notes.error || cap(notes.stderr || notes.stdout, 300) || 'no build id note';
    // what the browser binary is, so a core or an address can be matched to symbols later
    const sections = await run('readelf', ['-S', '-W', exe], null, undefined, scope);
    const version = await run(exe, ['--version'], null, undefined, scope);
    let size = null;
    try { size = statSync(exe).size; } catch (gone) { /* the binary was replaced */ }
    result.binary = {
      version: version.ok ? version.stdout.split('\n')[0].trim() : null,
      bytes: size,
      hasSymtab: /\s\.symtab\s/.test(sections.stdout),     // function names, if not stripped
      hasDebugLink: /\s\.gnu_debuglink\s/.test(sections.stdout), // names a separate debug file, which no public source of this browser holds
      hasDebugInfo: /\s\.debug_info\s/.test(sections.stdout),
    };
  }
  if (maps) {
    // the system libraries a stack runs through (libc, the loader, libstdc++): their build ids and
    // the libc package, which name the separate debug files that symbolise them (Debian and
    // Ubuntu's debuginfod, libc6-dbg) later, when this machine is gone
    const wanted = maps.info.modules.filter((module) => /\/(libc|ld-linux[^/]*|libpthread|libstdc\+\+|libm)\.so/.test(module.path)).slice(0, 6);
    result.libraries = await Promise.all(wanted.map(async (module) => {
      const notes = await run('readelf', ['-n', module.path], null, undefined, scope);
      const id = /Build ID:\s*([0-9a-f]+)/.exec(notes.stdout);
      return { path: module.path, base: module.base, buildId: id ? id[1] : null };
    }));
    const release = (() => { try { return /^PRETTY_NAME="?([^"\n]*)/m.exec(readFileSync('/etc/os-release', 'utf8'))[1]; } catch (error) { return null; } })();
    const libc = await run('dpkg-query', ['-W', '-f', '${Version}', 'libc6'], null, undefined, scope);
    const libcDebug = await run('dpkg-query', ['-W', '-f', '${Version}', 'libc6-dbg'], null, undefined, scope);
    result.system = { os: release, libc6: libc.ok ? libc.stdout : null, libc6Dbg: libcDebug.ok ? libcDebug.stdout : null };
  }
  return { result, maps };
}

/**
 * The kernel's view of every thread: its name, state, wait channel,
 * system call (a futex's address and operation) and stack. The stack is
 * readable by root only, so it is read through sudo when this user cannot.
 */
async function kernelTasks(pid, scope) {
  let tids = [];
  try { tids = readdirSync(`/proc/${pid}/task`); } catch (error) { return { error: String(error.code || error.message) }; }
  const read = (tid, file) => { try { return readFileSync(`/proc/${pid}/task/${tid}/${file}`, 'utf8').trim(); } catch (error) { return `(${error.code || error.message})`; } };
  const tasks = tids.map((tid) => {
    const stat = read(tid, 'stat');
    // the main thread's call is read past the signals of V8's profiler, which sample that thread (keyword: flight recorder, quire#1427)
    const syscall = +tid === pid ? waitedCall(pid, { read: readOrCode }).trim() : read(tid, 'syscall');
    return { tid: +tid, comm: read(tid, 'comm'), state: stat.slice(stat.lastIndexOf(')') + 2, stat.lastIndexOf(')') + 3), wchan: read(tid, 'wchan'), syscall, kernelStack: read(tid, 'stack') };
  });
  const denied = tasks.filter((task) => /^\((EACCES|EPERM)\b/.test(task.kernelStack));
  if (denied.length) {
    // one sudo for all of them: `tail -v` heads each file with its name
    const files = denied.map((task) => `/proc/${pid}/task/${task.tid}/stack`);
    const out = await runPrivileged(['tail', '-v', '-n', '+1', ...files], HELPER_MS, undefined, scope);
    for (const block of out.stdout.split(/^==> /m).slice(1)) {
      const head = /^\/proc\/\d+\/task\/(\d+)\/stack <==\n([\s\S]*)$/.exec(block);
      const task = head && denied.find((each) => each.tid === +head[1]);
      if (task) task.kernelStack = head[2].trim();
    }
    for (const task of denied) if (/^\(E/.test(task.kernelStack)) task.kernelStackError = out.error || cap(out.stderr, 200) || 'not read';
  }
  // a thread the freeze stopped as a signal's handler began shows that handler's arguments, not its call's (keyword: signal frame, quire#1427)
  for (const task of tasks) Object.assign(task, await callOfThread(task.syscall, (address, length) => readMemory(pid, address, length).catch((error) => ({ error: String(error) }))));
  return { tasks };
}

/**
 * gdb's text, taken apart: `Thread 3 (Thread 0x7f.. (LWP 123) "name"):`
 * heads the frames below it. The thread whose LWP is the process id is
 * the main thread, the one a page's script runs on.
 */
function parseGdb(text, pid, maps) {
  const threads = [];
  let current = null;
  for (const line of text.split('\n')) {
    const head = /^Thread (\d+) \((.*)\):\s*$/.exec(line);
    if (head) {
      // a process that has not loaded its threads library yet is headed `process <pid>`, not `LWP <tid>`
      const lwp = /(?:LWP|process) (\d+)/.exec(head[2]);
      const name = /"([^"]*)"/.exec(head[2]);
      current = { number: +head[1], lwp: lwp ? +lwp[1] : null, name: name ? name[1] : null, frames: [] };
      threads.push(current);
    } else if (current && /^#\d+ /.test(line)) {
      current.frames.push(frameLocated(line.trim(), maps));
    }
  }
  const main = threads.find((thread) => thread.lwp === pid) || null;
  return { threads, mainThread: main };
}

/**
 * A frame of gdb's text with where its address is: the module whose
 * mapping holds it (a path, or the anonymous executable memory JIT code
 * lives in) and, for a module, the offset in it from its first mapping,
 * which is what an offline symbol lookup (addr2line, a symbol server)
 * takes for a stripped binary.
 */
function frameLocated(text, maps) {
  const found = /^#\d+\s+(0x[0-9a-f]+)/.exec(text);
  const frame = { text };
  if (!found) return frame;
  frame.pc = found[1];
  if (!maps) return frame;
  const pc = BigInt(found[1]);
  const region = maps.regions.find((each) => pc >= each.start && pc < each.end);
  frame.module = region ? region.path : null;
  if (region && region.path && region.path !== ANONYMOUS_CODE && maps.bases.has(region.path)) {
    frame.offset = `0x${(pc - BigInt(`0x${maps.bases.get(region.path)}`)).toString(16)}`;
  }
  return frame;
}

/**
 * The mappings that hold nothing (no resident page) and are large, from the
 * process's smaps: a Chromium renderer reserves over a terabyte of address space
 * (PROT_NONE cages of V8 and PartitionAlloc, 1.4 TB here, 64 MB resident), and
 * gdb's core writer reads every page of what it is not told to leave out: 52 s of
 * system time and no core in 60 s, measured. Marked MADV_DONTDUMP in the stopped
 * process (`madvise(..., 16)` called by gdb, after the backtraces), they are left out,
 * and the core takes 2 s and is the resident memory.
 */
function quietRanges(pid) {
  const ranges = [];
  let current = null;
  let text = '';
  try { text = readFileSync(`/proc/${pid}/smaps`, 'utf8'); } catch (error) { return ranges; }
  for (const line of text.split('\n')) {
    const header = /^([0-9a-f]+)-([0-9a-f]+) \S+ /.exec(line);
    if (header) {
      current = { start: BigInt(`0x${header[1]}`), end: BigInt(`0x${header[2]}`) };
    } else if (current && line.startsWith('Rss:')) {
      if (/^Rss:\s+0 kB/.test(line) && current.end - current.start >= BigInt(CORE_QUIET_MIN_BYTES)) ranges.push(current);
      current = null;
    }
  }
  return ranges.slice(0, CORE_QUIET_MOST);
}

/** The process gdb names as the one already attached to its target (gdb then exits 0 and lists no thread), or null. */
const tracerOf = (out) => (/is already traced by process (\d+)/.exec(out.stderr) || [])[1] || null;

/** gdb attached to one process, to its end or GDB_MS, then let go. */
async function backtrace(pid, maps, scope, gdbPath, corePath) {
  // The core is asked only where `prlimit` can bound the file gdb writes (CORE_MAX_BYTES):
  // when the empty reservations cannot be left out (a call in the process fails: a process
  // that is in a group stop, SIGSTOPped, cannot run one) the dump is the whole address space,
  // 5 GB measured, and the limit ends gdb at the cap
  const prlimit = corePath ? whichExecutable('prlimit') : null;
  const core = prlimit ? corePath : null;
  const args = [gdbPath, '-batch', '-nx', '-q',
    '-iex', 'set auto-load off', '-iex', 'set debuginfod enabled off', '-iex', 'set pagination off', '-iex', 'set confirm off',
    // an address on every frame: gdb leaves it out of a frame whose pc is the start of a source line, and the
    // frame's module and offset (and the core's comparison with it) come from the address
    '-iex', 'set print frame-info location-and-address',
    // a signal that reaches the process in a call gdb made (a SIGCONT from a stack tool's detach or a resume) stops gdb in the called function;
    // by default gdb leaves the process there and detaches, and the process runs on from a frame no code made and dies: the renderer of a test
    // under its timeout ended it `failed` ("Target crashed", quire#1424). Unwound, the process is as it was and the call is counted as failed.
    '-iex', 'set unwind-on-signal on',
    // the watch's token on the command line, so teardown can find this command by it (`abort`)
    ...(scope ? ['-iex', `echo ${scope.token}\\n`] : []),
    '-ex', 'info threads', '-ex', `thread apply all bt ${STACK_FRAMES}`,
    // after the backtraces, in the same attach (what is stopped is stopped once): the empty
    // reservations are left out of the dump, then the core is written
    // only this thread runs during a call, so the other threads' state is the stack's (the core is still
    // written after the stacks, not at the same instant)
    ...(core ? ['-ex', 'set scheduler-locking on'] : []),
    ...(core ? quietRanges(pid).flatMap((range) => ['-ex', `call (int)madvise(${range.start}UL, ${range.end - range.start}UL, 16)`]) : []),
    ...(core ? ['-ex', `generate-core-file ${core}`] : []),
    '-p', String(pid)];
  if (scope) scope.attached.add(pid);
  const attach = () => runPrivileged(core ? [prlimit, `--fsize=${CORE_MAX_BYTES}`, '--', ...args] : args, GDB_MS, { DEBUGINFOD_URLS: '' }, scope);
  let out = await attach();
  // the kernel lets one tracer in, and gen-pwa test's own hang evidence attaches a gdb to the same renderer: when that one has ended, attach again (keyword: one tracer)
  let tracer = tracerOf(out);
  while (tracer && (await run('tail', [`--pid=${tracer}`, '-f', '/dev/null'], GDB_MS, undefined, scope)).ok) {
    out = await attach();
    tracer = tracerOf(out);
  }
  if (scope) scope.attached.delete(pid);
  // a gdb that did not finish (the limit, the size cap, an abort) can leave the renderer stopped: let it run
  if (!out.ok) await resume(pid);
  const parsed = parseGdb(out.stdout, pid, maps);
  const timedOut = out.timedOut || out.code === 124 || out.code === 137;
  // the backtraces come first: a gdb that ended while it wrote the core (the time limit, the size
  // limit) still gave the stacks, and the core's failure is the core's (`keepCore` says it), never the stacks'
  const listed = !!parsed.mainThread && parsed.mainThread.frames.length > 0;
  const stacksBeforeEnd = !!core && !out.ok && listed;
  return {
    // gdb exits 0 when it could not attach too, so its exit alone does not say it gave the stacks
    ok: (out.ok && listed) || stacksBeforeEnd,
    tracedBy: tracer,
    coreEndedEarly: stacksBeforeEnd,
    coreSaved: !!core && out.stdout.includes('Saved corefile'),
    // a call into the process that could not run (a process in a group stop cannot run one): the reservations stay in the dump
    coreCallsFailed: (out.stderr.match(/Evaluation of the expression containing\s+the function/g) || []).length,
    coreAsked: !!core,
    exitCode: out.code,
    timedOut,
    ms: out.ms,
    error: out.error || (listed ? undefined : 'gdb listed no thread'),
    stderr: cap(out.stderr, 4000),
    // the whole text too, in case the parts miss a form of gdb's output
    text: cap(out.stdout, 200000),
    threadCount: parsed.threads.length,
    mainThread: parsed.mainThread,
    threads: parsed.threads,
  };
}

/**
 * The core gdb wrote (or not): gzipped to `<core>.gz` and the raw file removed,
 * or removed when it is over CORE_MAX_BYTES or its gzip over CORE_GZ_MAX_BYTES.
 * Never throws and never fails a test: the answer says what became of it.
 */
async function keepCore(corePath, scope, saved, callsFailed) {
  const gz = `${corePath}.gz`;
  const remove = (path) => { try { unlinkSync(path); } catch (gone) { /* not there */ } };
  try {
    if (!existsSync(corePath)) return { written: false, kept: false, reason: 'gdb wrote no core (it failed, or was ended first)' };
    if (!saved) { const partial = statSync(corePath).size; remove(corePath); return { written: false, kept: false, bytes: partial, reason: 'gdb did not finish the core (ended by the size or time limit, or failed): a partial core is useless and was removed' }; }
    if (callsFailed) { const partial = statSync(corePath).size; remove(corePath); return { written: true, kept: false, bytes: partial, reason: `${callsFailed} call(s) into the process failed (it is in a group stop, SIGSTOPped, and cannot run one), so the empty reservations could not be left out and the dump is not a core of its memory` }; }
    const bytes = statSync(corePath).size;
    if (bytes > CORE_MAX_BYTES) { remove(corePath); return { written: true, kept: false, bytes, reason: `over the cap of ${CORE_MAX_BYTES} bytes` }; }
    const packed = await run('gzip', ['-1', '-f', corePath], null, undefined, scope);
    remove(corePath);
    if (!packed.ok || !existsSync(gz)) { remove(gz); return { written: true, kept: false, bytes, reason: `gzip failed: ${packed.error || packed.stderr}` }; }
    const gzBytes = statSync(gz).size;
    if (gzBytes > CORE_GZ_MAX_BYTES) { remove(gz); return { written: true, kept: false, bytes, gzBytes, reason: `compressed over the cap of ${CORE_GZ_MAX_BYTES} bytes` }; }
    return { written: true, kept: true, file: gz, bytes, gzBytes, gzipMs: packed.ms };
  } catch (error) {
    remove(corePath);
    return { written: false, kept: false, reason: String(error && error.message || error).slice(0, 300) };
  }
}

/**
 * The native stacks of these renderers (a page judged stalled: see the top
 * of this file). Nothing here throws, and every command that may never answer is limited (the ones that end by themselves are not, quire#1445).
 */
export async function nativeStacks(renderers, scope, corePathFor, others = [], before = new Map()) {
  const result = { ptraceScope: '(absent)' };
  try { result.ptraceScope = readFileSync('/proc/sys/kernel/yama/ptrace_scope', 'utf8').trim(); } catch (error) { /* no Yama: ptrace is the kernel's usual rule */ }
  result.root = isRoot;
  const gdb = await findGdb(scope);
  result.gdb = gdb;
  const taken = renderers.slice(0, NATIVE_MOST);
  const aside = Promise.all(others.slice(0, NATIVE_MOST).map(async (other) => ({ pid: other.pid, type: other.type, cpuSeconds: other.cpuSeconds, kernel: await kernelTasks(other.pid, scope) })));
  result.renderers = await Promise.all(taken.map(async (renderer, index) => {
    // the kernel's view and the addresses first: gdb stops the process
    const { result: entry, maps } = await identity(renderer.pid, scope);
    // the capture read it when the freeze was seen, before the rings (a renderer can be gone by now); read again only when that read failed
    const early = before.get(renderer.pid);
    entry.kernel = early && early.kernel && early.kernel.tasks ? early.kernel : await kernelTasks(renderer.pid, scope);
    if (early && early.futexMemory) entry.futexMemory = early.futexMemory;
    // A process in a group stop (SIGSTOP, state T) cannot run the calls that leave the empty
    // reservations out of the core, and a call abandoned there leaves it broken: no core of it
    const main = entry.kernel.tasks && entry.kernel.tasks.find((task) => task.tid === renderer.pid);
    const stopped = !!main && main.state === 'T';
    const corePath = corePathFor && index < CORE_MOST && !stopped ? corePathFor(renderer.pid) : null;
    entry.gdbStacks = gdb.available ? await backtrace(renderer.pid, maps, scope, gdb.path, corePath) : { ok: false, error: gdb.error };
    if (corePath && entry.gdbStacks.coreAsked) entry.core = await keepCore(corePath, scope, entry.gdbStacks.coreSaved, entry.gdbStacks.coreCallsFailed);
    else if (corePath) entry.core = { written: false, kept: false, reason: gdb.available ? 'no prlimit to bound the file' : gdb.error };
    else if (stopped && corePathFor) entry.core = { written: false, kept: false, reason: 'the process is in a group stop (SIGSTOP): no call can run in it to leave the empty reservations out, and a core of all of its address space is not possible' };
    // gdb gave no stacks: the next tools may, or the entry says why none could (never a failure)
    if (entry.gdbStacks.ok) {
      entry.userSpaceStacks = 'gdb';
    } else {
      entry.fallbackStacks = await fallbackStacks(renderer.pid, scope);
      const used = entry.fallbackStacks.tried.find((each) => each.ok);
      entry.userSpaceStacks = used ? used.tool : `not available: gdb (${entry.gdbStacks.error || cap((entry.gdbStacks.stderr || '').trim(), 200) || 'no stacks'}); ${entry.fallbackStacks.tried.map((each) => each.note).join('; ')}`;
    }
    return entry;
  }));
  result.browserProcesses = await aside;
  // the browser's and the GPU's stacks, by the fallback tools only (never gdb)
  await Promise.all(result.browserProcesses.filter((other) => /^(browser|gpu)$/i.test(other.type)).map(async (other) => {
    other.fallbackStacks = await fallbackStacks(other.pid, scope);
    const used = other.fallbackStacks.tried.find((each) => each.ok);
    other.userSpaceStacks = used ? used.tool : other.fallbackStacks.tried.map((each) => each.note).join('; ');
  }));
  // no gdb, or none that may attach: the capture carries on without the stacks, and says so
  if (!gdb.available) result.unavailable = `native capture unavailable: ${gdb.error}`;
  else if (result.renderers.length && result.renderers.every((renderer) => cannotAttach(renderer.gdbStacks))) {
    result.unavailable = `native capture unavailable: gdb cannot attach (ptrace_scope ${result.ptraceScope}, root ${isRoot}): ${result.renderers[0].gdbStacks.stderr.trim().slice(0, 200)}`;
  }
  return result;
}

/** Where a page's main thread is: see the top of this file. */
export async function capture(page, armed, reason, browser, save = () => {}, scope = nativeScope(), corePathFor = null, flight = null) {
  return captureArmed(page, armed, reason, browser, save, scope, corePathFor, flight);
}

async function captureArmed(page, armed, reason, browser, save, scope, corePathFor, flight) {
  const result = { reason, at: new Date().toISOString(), url: page.url() };
  result.history = armed.history ? armed.history.snapshot() : 'not available: the page was still being watched when it stopped answering';
  const cpu = browser ? rendererCpu(browser, CPU_WINDOW_MS) : Promise.resolve(null);
  // Does the page's main thread run a task? Asked with an evaluate of the watch's own: Playwright's connection, no DevTools client of ours
  const evaluated = await within(page.evaluate(() => 1), COMMAND_MS);
  result.evaluate = { answered: evaluated.answered, ms: evaluated.ms, error: evaluated.error };
  const answers = evaluated.answered;
  let processes = null;
  const before = new Map(); // a frozen renderer's pid -> { kernel, futexMemory }, read before the rings and the native step
  const kernelOf = (list) => kernelEvidence(Array.isArray(list) ? list.filter((process) => process.type === 'renderer').map((process) => process.pid) : [], scope).catch((error) => ({ error: String(error && error.stack || error) }));
  if (!answers) {
    // No answer, and only then: a renderer whose main thread began fewer than
    // BUSY_SLEEPS_MOST sleeps over the window and is runnable at its end is
    // busy (a loop), still running, and is left alone: gdb stops the process it
    // is attached to. The others are frozen, as #575 and #591 were
    processes = await cpu;
    if (Array.isArray(processes)) {
      // Which renderer is the page's own is not known (no pid for a target in
      // the DevTools protocol or the process info), so the rule is about all of
      // them: if any renderer is busy, the page that answers nothing is
      // presumed to be that busy one, and nothing is attached; only when no
      // renderer is busy is the page presumed frozen, and the renderers
      // attached to are the others (the other pages' too: collateral, next
      // to a page that is frozen, which is a failing test anyway)
      const renderers = judgedRenderers(processes);
      const busy = busyRenderers(renderers);
      result.busyWhen = `the main thread began fewer than ${BUSY_SLEEPS_MOST} sleeps over ${CPU_WINDOW_MS / 1000} s and was runnable at the last read`;
      if (busy.length) {
        result.presumedBusy = `renderer ${busy.map((process) => `${process.pid}'s main thread began ${process.mainThreadSleeps} sleeps and ran or waited to run (${process.mainThreadStates}, ${process.cpuSeconds} s of CPU)`).join(', ')} over ${CPU_WINDOW_MS / 1000} s, so the page is presumed busy, not frozen, and nothing is attached`;
      } else if (renderers.length) {
        // everything /proc holds of the frozen processes is read now, before the rings and the native step, which take tens of seconds
        // and outlast the test: a context that closes under them takes the renderers, and a read made after finds /proc/<pid> gone
        // (quire#575: the futex word's memory, ENOENT on a runner). Reading changes nothing in a renderer. Keyword: capture before close.
        for (const process of processes) {
          process.threads = threadStates(process.pid);
          process.mainThread = mainThreadWait(process.pid);
          process.channels = openChannels(process.pid);
        }
        for (const renderer of renderers) {
          const kernel = await kernelTasks(renderer.pid, scope);
          before.set(renderer.pid, { kernel, futexMemory: await futexWordMemory(kernel, renderer.pid) });
        }
        // the rings (flight recorder): what led up to the freeze, before anything touches the renderer
        if (flight) result.flight = await flight().catch((error) => ({ error: String(error && error.stack || error) }));
        // before the stacks, which a teardown can cut off
        result.kernel = await kernelOf(processes);
        save(result);
        result.native = await nativeStacks(renderers, scope, corePathFor, processes.filter((process) => process.type !== 'renderer' && process.cpuSeconds !== null), before).catch((error) => ({ error: String(error && error.stack || error) }));
        save(result);
      }
    }
  }
  processes = processes || await cpu;
  if (Array.isArray(processes)) {
    for (const process of processes) {
      // a frozen process's were read before the rings (above)
      if (!process.threads) process.threads = threadStates(process.pid);
      if (!process.mainThread) process.mainThread = mainThreadWait(process.pid);
      if (!process.channels) process.channels = openChannels(process.pid);
    }
    result.rendererCpu = processes.filter((process) => process.type === 'renderer');
    result.otherProcesses = processes.filter((process) => process.type !== 'renderer');
  } else {
    result.rendererCpu = processes;
  }
  if (!result.kernel) result.kernel = await kernelOf(processes);
  result.machine = machineState();
  // what identifies each class (evidence.js): the futex word and its candidates for a signaller, the symbols,
  // the disk, and for a page that answers its service worker and whether it produces frames
  try {
    result.futex = await futexEvidence(result.native, result.flight && result.flight.kernel && result.flight.kernel.file);
    result.symbols = symbolEvidence(result.native);
    result.disk = diskEvidence();
    if (answers) Object.assign(result, await pageProbes(page));
  } catch (error) { result.evidenceError = String(error && error.stack || error); }
  // the runner's load over the last minute, and the page's attempts and long
  // tasks (#600): a slow page is told from a slow runner by these
  try { result.runnerLoad = runnerLoad(LOAD_WINDOW_MS); } catch (error) { result.runnerLoad = `not available: ${String(error && error.message || error)}`; }
  if (armed.timing) {
    try { await armed.timing.harvest(); result.pageTiming = armed.timing.snapshot(); } catch (error) { result.pageTiming = `not available: ${String(error && error.message || error)}`; }
  }
  result.verdict = verdict(result);
  return result;
}

function verdict(result) {
  if (result.evaluate.answered) return 'the main thread is free: it answers an evaluate';
  return 'the page answers no evaluate: its main thread is busy or blocked, or the renderer is frozen (busyRenderers decides which, by each renderer\'s main thread: the sleeps it began over the window and its state at the last read)';
}

export function summary(result) {
  const lines = [`[stall-capture] ${result.reason}: ${result.url}`, `  ${result.verdict}`];
  if (result.test) lines.push(`  test: ${result.test} (${result.project}); the page was ${result.pageAgeMs} ms old at the capture, armed after ${result.armedAfterMs} ms`);
  if (Array.isArray(result.rendererCpu)) {
    // what busyRenderers decided by (the main thread's sleeps and states), and the CPU beside it (keyword: main thread sleeps)
    lines.push(`  renderers over ${CPU_WINDOW_MS / 1000} s: ${result.rendererCpu.map((process) => `${process.pid} ${process.cpuSeconds}s${process.mainThreadStates === undefined ? '' : ` ${process.mainThreadSleeps} sleeps ${process.mainThreadStates}`}`).join(', ')}`);
    if (result.presumedBusy) lines.push(`  ${result.presumedBusy}`);
    for (const process of result.rendererCpu) {
      if (process.threads) lines.push(`  renderer ${process.pid} threads: ${process.threads.join('; ')}`);
      if (process.mainThread) lines.push(`  renderer ${process.pid} main thread: syscall ${process.mainThread.syscall}; kernel stack ${process.mainThread.kernelStack.replace(/\s+/g, ' ').slice(0, 300)}`);
      if (process.channels) lines.push(`  renderer ${process.pid} open: ${process.channels.join(', ')}`);
    }
  }
  for (const each of result.futex || []) {
    if (each.notInFutex) { lines.push(`  futex: renderer ${each.pid} ${each.notInFutex}`); continue; }
    const ring = each.ring && each.ring.waiter ? each.ring : null;
    lines.push(`  futex: renderer ${each.pid} main thread waits on 0x${each.address} (op ${each.op}, ${each.untimed ? 'NO timeout' : 'with a timeout'}); word and neighbours ${each.memory && (each.memory.bytes || each.memory.error)}`);
    if (ring) lines.push(`    ring: ${ring.onAddress.events} events on the word, wakers ${ring.onAddress.wakers.map((w) => `${w.task}-${w.tid}`).join(', ') || 'none'}; waiter slept ${ring.waiter.sleepingMs} ms, woken last ${ring.waiter.wokenLast ? `by ${ring.waiter.wokenLast.by} ${ring.waiter.silentMs} ms before the end` : 'never in the ring'}`);
    lines.push(`    candidates: ${(each.candidates || []).map((c) => `${c.comm}/${c.tid} ${c.state} ${c.wchan}`).join('; ')}`);
  }
  for (const each of result.symbols || []) lines.push(`  symbols: renderer ${each.pid}: ${each.state}; ${each.named} of ${each.frames} main-thread frames named`);
  if (result.serviceWorker) lines.push(`  service worker: ${JSON.stringify(result.serviceWorker).slice(0, 300)}; frames: ${JSON.stringify(result.frames)}`);
  if (result.disk) lines.push(`  disk: ${result.disk.map((d) => `${d.path} ${d.error || `${Math.round(d.freeBytes / 1048576)} MiB free, ${d.freeInodes} inodes free`}`).join('; ')}`);
  if (result.flight) {
    const { kernel, browserTrace, error } = result.flight;
    if (error) lines.push(`  flight recorder: ${error}`);
    for (const [name, each] of [['kernel ring', kernel], ['browser trace', browserTrace]]) {
      if (!each) continue;
      lines.push(`  flight ${name}: ${each.file ? `${each.file} (${each.bytes} bytes${each.lines ? `, ${each.lines} of ${each.seen} events` : ''}${each.dataLoss ? ', the ring wrapped' : ''})` : (each.unavailable || each.error)}`);
    }
  }
  if (result.native) {
    if (result.native.error) lines.push(`  native stacks: ${result.native.error}`);
    else {
      if (result.native.unavailable) lines.push(`  ${result.native.unavailable}`);
      lines.push(`  native stacks: gdb ${result.native.gdb.available ? result.native.gdb.version : 'not available'}, ptrace_scope ${result.native.ptraceScope}`);
      for (const renderer of result.native.renderers) {
        const stacks = renderer.gdbStacks;
        lines.push(`  renderer ${renderer.pid}: ${renderer.exe}, build id ${renderer.buildId}, loaded at ${renderer.exeBase}; gdb ${stacks.ok ? 'ok' : `failed (${stacks.error})`}, ${stacks.threadCount || 0} threads`);
        // why gdb listed nothing is only in what it printed
        if (!stacks.threadCount) for (const [name, printed] of [['stdout', stacks.text], ['stderr', stacks.stderr]]) if (printed) lines.push(...cap(printed.trim(), 4000).split('\n').map((line) => `    gdb ${name}: ${line}`));
        if (renderer.binary) lines.push(`    binary: ${renderer.binary.version}, ${renderer.binary.bytes} bytes, symbols ${renderer.binary.hasSymtab ? 'in .symtab' : 'none (stripped)'}${renderer.binary.hasDebugLink ? ', .gnu_debuglink' : ''}`);
        if (renderer.core) lines.push(`    core: ${renderer.core.kept ? `kept ${renderer.core.file} (${renderer.core.bytes} bytes, ${renderer.core.gzBytes} gzipped)` : `not kept: ${renderer.core.reason}`}`);
        lines.push(`    user-space stacks: ${renderer.userSpaceStacks}`);
        if (renderer.fallbackStacks) for (const each of renderer.fallbackStacks.tried) if (each.ok) lines.push(...each.text.split('\n').slice(0, 14).map((line) => `    ${each.tool}: ${line}`));
        if (stacks.mainThread) for (const frame of stacks.mainThread.frames.slice(0, 12)) lines.push(`    main thread ${frame.text}${frame.module ? ` [${frame.module}${frame.offset ? ` +${frame.offset}` : ''}]` : ''}`);
      }
    }
  }
  if (result.native && Array.isArray(result.native.browserProcesses)) for (const other of result.native.browserProcesses) {
    const tasks = other.kernel.tasks || [];
    lines.push(`  ${other.type} ${other.pid}: ${tasks.length} threads by the kernel${other.kernel.error ? ` (${other.kernel.error})` : ''}, main thread syscall ${(tasks.find((task) => task.tid === other.pid) || {}).syscall}`);
    if (other.userSpaceStacks) {
      lines.push(`    ${other.type} ${other.pid} user-space stacks: ${other.userSpaceStacks}`);
      if (other.fallbackStacks) for (const each of other.fallbackStacks.tried) if (each.ok) lines.push(...each.text.split('\n').slice(0, 14).map((line) => `    ${each.tool}: ${line}`));
    }
  }
  if (Array.isArray(result.otherProcesses)) for (const process of result.otherProcesses) {
    lines.push(`  ${process.type} ${process.pid}: CPU ${process.cpuSeconds}s over 1 s; threads: ${process.threads.join('; ')}`);
  }
  if (result.kernel && result.kernel.cgroups) {
    for (const each of result.kernel.cgroups) {
      if (each.unavailable) lines.push(`  renderer ${each.pid} cgroup: ${each.unavailable}`);
      else lines.push(`  renderer ${each.pid} cgroup ${each.path}: ${Object.entries(each.files).map(([name, value]) => `${name} ${value.replace(/\s+/g, ' ')}`).join(' | ').slice(0, 400)}`);
    }
  }
  if (result.kernel && result.kernel.kernelLog) {
    const log = result.kernel.kernelLog;
    if (log.unavailable) lines.push(`  kernel log: ${log.unavailable}`);
    else lines.push(`  kernel log: ${log.matched} matching lines${log.lines.length ? `, the last: ${log.lines[log.lines.length - 1].slice(0, 200)}` : ''}`);
  }
  if (result.machine) {
    lines.push(`  machine: load ${result.machine.loadAverage}, ${result.machine.memoryAvailableMiB} MiB available`);
    for (const [resource, rows] of Object.entries(result.machine.pressure)) if (rows[0]) lines.push(`  pressure ${resource}: ${rows.join(' | ')}`);
  }
  if (result.runnerLoad && result.runnerLoad.summary) lines.push(`  runner: ${result.runnerLoad.summary.reading}`);
  if (result.history && result.history.inFlight) {
    const history = result.history;
    const flying = history.inFlight.slice(0, 3).map((each) => `${each.method} ${each.url} for ${each.ageMs} ms`).join('; ');
    lines.push(`  page history: ${history.console.length} console, ${history.pageerror.length} errors, ${history.requestfailed.length} failed requests; ${history.inFlight.length} requests in flight${flying ? `: ${flying}` : ''}`);
  }
  if (result.pageTiming && result.pageTiming.attempts) {
    const late = result.pageTiming.attempts.filter((entry) => entry.outcome === 'failed').slice(-3);
    for (const entry of late) lines.push(`  attempt ${entry.step} #${entry.attempt} failed after ${entry.ms} ms: ${entry.why}${entry.devtools && entry.devtools.reading ? ` (${entry.devtools.reading})` : ''}`);
    lines.push(`  ${result.pageTiming.attempts.length} attempts and ${result.pageTiming.longTasks.length} long tasks noted`);
  }
  return lines.join('\n');
}

/**
 * The watch over one test's pages: arms each page as it is made (a
 * context's 'page' event; a context made with browser.newContext, or
 * given to watchContext, is watched at once, any other within 1 s), probes
 * each, captures a page that stops answering (once) and every page when
 * the test is about to time out. `captures` holds what it took;
 * `next(page)` waits for a capture of that page, and
 * `started(page)` for one to begin, `ringing(page)` for it to come to the rings, `answered(page, count)` for
 * its probes to be answered; each waits for its event, with the test's budget as its only limit (`ms` is for a test of a limit, budget-wait.js).
 */
export function stallWatch(browser, testInfo) {
  const armed = new Map();     // page -> its watch (a promise)
  const ready = new Map();     // page -> its watch, once made
  const sessions = new Map();  // page -> a test's DevTools session (a promise), made by `session`
  const seen = new Map();      // page -> when the watch first saw it, and how long arming took
  const state = { frozen: false, captureFile: null, flight: null, browserGone: false }; // what the failure check reads (missingEvidence)
  const watchedContexts = new Set();
  const running = new Set();   // captures in progress
  const scope = nativeScope(); // what they run outside node
  const captures = [];
  const starts = [];           // the pages whose capture has begun
  const ringing = [];          // the pages whose capture has come to the rings
  const answers = new Map();   // page -> how many of its probes were answered
  const waiters = [];
  let stopped = false;
  let count = 0;
  const leaveSampler = sampleRunner(testInfo.title); // the runner's load, from now on (#600), kept across the worker's tests (#715)

  const watchPage = (page) => {
    if (stopped || armed.has(page) || page.isClosed()) return;
    const pending = arm(page);
    armed.set(page, pending);
    seen.set(page, { at: Date.now() });
    page.on('crash', () => crashed(`page crashed (its renderer died)`));
    pending.then((done) => { ready.set(page, done); seen.get(page).armedAfterMs = Date.now() - seen.get(page).at; });
    probe(page);
  };
  // The press record (press-record.js, quire#1079; moves with pwa#289): the context's DevTools clients are followed from here on, and its pages report their pointer events through a binding and an init script, with no DevTools client of ours.
  const press = pressRecord();
  const listening = new Map(); // context -> the promise of its init script, which a caller waits for before the context makes its first page
  const watchContext = (context) => {
    if (watchedContexts.has(context)) return listening.get(context);
    watchedContexts.add(context);
    press.track(context);
    listening.set(context, press.listen(context).catch((error) => console.error(`[stall-capture] the press record could not be armed: ${error && error.message || error}`)));
    context.on('page', watchPage);
    for (const page of context.pages()) watchPage(page);
    return listening.get(context);
  };
  const scan = () => { for (const context of browser.contexts()) watchContext(context); };

  const record = async (page, reason) => {
    const arming = await within(armed.get(page), COMMAND_MS);
    const armedPage = arming.value || { history: null };
    count += 1;
    const path = testInfo.outputPath(`stall-capture-${count}.json`);
    // written when the native stacks are in and again at the end, so what the
    // native step found survives a teardown that does not wait for the rest
    // which test, how old the page was, when it was armed (G5, G6 of #575): a deliberate freeze names its test
    const first = seen.get(page);
    const identity = { test: testInfo.title, project: testInfo.project.name, pageAgeMs: first ? Date.now() - first.at : null, armedAfterMs: first && first.armedAfterMs !== undefined ? first.armedAfterMs : null };
    const save = (partial) => { try { writeFileSync(path, JSON.stringify({ ...identity, ...partial }, null, 2)); } catch (error) { /* the output directory is gone: the test is over */ } };
    const number = count;
    const result = await capture(page, armedPage, reason, browser, save, scope, (pid) => testInfo.outputPath(`stall-core-${count}-${pid}.core`),
      async () => { ringing.push(page); for (const waiter of waiters.splice(0)) waiter(); const kept = await keepBoth(browser, (name) => testInfo.outputPath(`flight-${number}-${name}`)); state.flight = kept; await attachFlight(testInfo, kept); return kept; });
    Object.assign(result, identity);
    if (result.flight) { state.frozen = true; state.captureFile = path; if (!state.captureResult) state.captureResult = result; }
    save(result);
    await testInfo.attach(`stall-capture-${count}`, { path, contentType: 'application/json' }).catch(() => {});
    console.error(summary(result));
    captures.push({ page, result });
    for (const waiter of waiters.splice(0)) waiter();
    return result;
  };
  // A renderer or the browser died (#599-class: a crash is not a freeze, and the record is the kernel's: the signal, the exit, dmesg)
  const crashed = (reason, browserGone = false) => {
    if (stopped && !browserGone) return;
    const job = (async () => {
      count += 1;
      const number = count;
      const path = testInfo.outputPath(`crash-${number}.json`);
      state.browserGone = state.browserGone || browserGone;
      state.crashing = { at: Date.now(), stage: 'starting', stageAt: Date.now(), reason };
      const flight = await keepBothStaged(browser, (name) => testInfo.outputPath(`flight-${number}-${name}`), process.env, (stage) => { state.crashing.stage = stage; state.crashing.stageAt = Date.now(); });
      state.flight = flight;
      for (const waiter of waiters.splice(0)) waiter();
      state.frozen = true;
      state.captureFile = path;
      const log = await kernelLog(scope).catch((error) => ({ unavailable: String(error) }));
      const body = { reason, at: new Date().toISOString(), test: testInfo.title, project: testInfo.project.name, flight, kernelLog: log, disk: diskEvidence(), sanitizer: sanitizerReports() };
      try { writeFileSync(path, JSON.stringify(body, null, 2)); } catch (gone) { /* the output directory is gone */ }
      await attachFlight(testInfo, flight);
      await testInfo.attach(`crash-${number}`, { path, contentType: 'application/json' }).catch(() => {});
      console.error(`[stall-capture] ${reason}: kernel ring ${flight.kernel.file || flight.kernel.unavailable || flight.kernel.error}; browser trace ${flight.browserTrace.file || flight.browserTrace.unavailable || flight.browserTrace.error}`);
    })().catch((error) => console.error(`[stall-capture] crash evidence failed: ${error && error.stack || error}`));
    running.add(job);
    job.finally(() => running.delete(job));
  };
  const onDisconnected = () => crashed('the browser process went away while the test ran (crash or kill)', true);
  const start = (page, reason) => {
    starts.push(page);
    for (const waiter of waiters.splice(0)) waiter();
    const job = record(page, reason).catch((error) => console.error(`[stall-capture] failed: ${error && error.stack || error}`));
    running.add(job);
    job.finally(() => running.delete(job));
  };

  async function probe(page) {
    while (!stopped && !page.isClosed()) {
      const answer = await within(page.evaluate(() => 1), ANSWER_MS);
      if (stopped || page.isClosed()) return;
      if (!answer.answered) {
        start(page, `page did not answer an evaluate within ${ANSWER_MS / 1000} s`);
        return;
      }
      answers.set(page, (answers.get(page) || 0) + 1);
      for (const waiter of waiters.splice(0)) waiter();
      const timing = ready.has(page) && ready.get(page).timing;
      if (timing) { timing.heardFrom(); await timing.harvest(true).catch(() => {}); }
      await lasting(PROBE_EVERY_MS);
    }
  }

  // A test that did not end as it should have (failed, timed out) keeps the
  // runner's load over the last minute and each page's attempts, durations and
  // long tasks (#600), whether or not a page was captured: a page that was
  // only slow is not. Never fails the teardown.
  const evidence = async () => {
    const load = (() => { try { return runnerLoad(LOAD_WINDOW_MS); } catch (error) { return `not available: ${String(error && error.message || error)}`; } })();
    const pages = [];
    for (const [page, pending] of armed) {
      const arming = await within(pending, 500);
      const timing = arming.value && arming.value.timing;
      let url = '';
      try { url = page.url(); } catch (gone) { url = ''; }
      pages.push({ url, ...(timing ? timing.snapshot() : { notAvailable: 'not available: the page was still being armed' }) });
    }
    return { runnerLoad: load, pageTiming: pages };
  };
  const keepEvidence = async () => {
    try {
      if (!testInfo.status || testInfo.status === 'skipped' || testInfo.status === testInfo.expectedStatus) return;
      const found = await evidence();
      const attach = async (name, body) => {
        const path = testInfo.outputPath(`${name}.json`);
        writeFileSync(path, JSON.stringify(body, null, 2));
        await testInfo.attach(name, { path, contentType: 'application/json' });
      };
      const load = found.runnerLoad;
      await attach('runner-load', { status: testInfo.status, at: new Date().toISOString(), ...(typeof load === 'string' ? { notAvailable: load } : load) });
      await attach('page-timing', { status: testInfo.status, at: new Date().toISOString(), pages: found.pageTiming });
    } catch (error) {
      console.error(`[stall-capture] the runner's load could not be kept: ${error && error.message || error}`);
    }
  };

  // checked at each scan, so a timeout the test changes is followed
  const started = Date.now();
  let timeoutCaptured = false;
  const nearTimeout = () => {
    if (timeoutCaptured || !testInfo.timeout) return;
    const margin = Math.min(TIMEOUT_MARGIN_MS, testInfo.timeout / 3);
    if (Date.now() < started + testInfo.timeout - margin) return;
    timeoutCaptured = true;
    for (const page of armed.keys()) if (!page.isClosed()) start(page, 'test about to time out');
  };

  // a context the test makes is watched as soon as it is made; the scan
  // is for any other way a context comes to be
  const newContext = browser.newContext;
  browser.newContext = async (...options) => {
    const context = await newContext.apply(browser, options);
    await watchContext(context);
    return context;
  };

  // every test records, a @serial one too: the recorder costs about 7% (a red in the @serial run had no record when it was exempt, quire#575)
  startBrowserTrace(browser);
  browser.on('disconnected', onDisconnected);
  scan();
  // clock: the watch's scan period, a period at which it looks at the browser: not a wait of a test (the tests' waits are the events below)
  const scanTimer = setInterval(() => { scan(); nearTimeout(); }, SCAN_EVERY_MS);

  // what `found` gives once it gives anything, woken by a capture's start or end (an event). With no `ms` the only limit is the test's own budget, and the wait
  // fails a little before it, saying `missing` and the watch's state (quire#1445: a fixed limit ran out at load 14 on 4 cores whatever the capture did, and a wait
  // with no limit ended as "Test timeout" with no diagnosis); a test of the limit itself passes `ms`, and it fails, saying `missing`, when `ms` pass first
  const describeWatch = () => `captures ${captures.length} (${captures.filter((each) => each.result).length} with a result), starts ${starts.length}, at the rings ${ringing.length}, probes answered ${[...answers.values()].join(',') || 'none'}, flight ${state.flight ? 'kept' : 'none'}, crashing ${state.crashing ? `${state.crashing.stage} for ${((Date.now() - state.crashing.stageAt) / 1000).toFixed(1)} s` : 'no'}`;
  // the one wait of the recorder's specs (budget-wait.js): woken by the capture events that empty `waiters`, each wake renewing the listener
  const waitFor = (found, ms, missing) => untilEvent(testInfo, {
    ready: found, ms, what: missing, describe: describeWatch,
    subscribe: (wake) => {
      let live = true;
      const hook = () => { if (live) { wake(); waiters.push(hook); } };
      waiters.push(hook);
      return () => { live = false; const at = waiters.indexOf(hook); if (at >= 0) waiters.splice(at, 1); };
    },
  });

  // A test that failed keeps the press record (press-record.js): what the page received of each press, the browser's side from the ring, and the
  // DevTools clients with their commands. Never fails the teardown; a part it cannot read is said as the reason.
  const keepPressRecord = async () => {
    try {
      const trace = state.flight && state.flight.browserTrace;
      const inputPath = !trace ? undefined : trace.inputPath || { unavailable: trace.unavailable || trace.error || 'the browser trace holds no input events' };
      const path = testInfo.outputPath('press-record.json');
      writeFileSync(path, JSON.stringify(press.snapshot({ test: testInfo.title, project: testInfo.project.name, inputPath }), null, 2));
      await testInfo.attach('press-record', { path, contentType: 'application/json' });
    } catch (error) {
      console.error(`[stall-capture] the press record could not be kept: ${error && error.message || error}`);
    }
  };

  return {
    captures,
    watchContext,
    /** The test ended unexpectedly: the DevTools clients attached now are those attached at the failure (press-record.js). */
    markFailed() { press.markFailed(); },
    /** What a failed test keeps (#600): the runner's load and each page's attempts and long tasks. */
    evidence,
    async next(page, ms) {
      const found = () => { const entry = captures.find((each) => each.page === page); return entry && entry.result; };
      return waitFor(found, ms, 'no stall capture of the page');
    },
    async started(page, ms) {
      await waitFor(() => (starts.includes(page) ? true : undefined), ms, 'no stall capture of the page began');
    },
    /** Resolves when `count` probes of the page were answered (the watch asked and the page answered: it is not frozen). */
    async answered(page, count, ms) {
      await waitFor(() => ((answers.get(page) || 0) >= count ? true : undefined), ms, `the page's probes were not answered ${count} times`);
    },
    /**
     * Resolves with the record of a crash (the kernel ring and the browser trace) once it is made, at the latest when the test's budget ends (the wait has no limit of its own, `ms` is for a test of a limit). When it is not, the error
     * names why: whether the browser is still connected and its process still there (`pid`), whether the record began (the browser's `disconnected`
     * event came) and the step it is in and for how long (quire#1055).
     */
    async crashRecorded(pid, ms) {
      try {
        return await waitFor(() => state.flight || undefined, ms, 'no crash record');
      } catch (error) {
        let alive = 'gone';
        try { alive = `there (${readFileSync(`/proc/${pid}/stat`, 'utf8').replace(/^\d+ \(.*\) (\S).*$/s, 'state $1')})`; } catch (gone) { /* /proc/<pid> is not there */ }
        const crashing = state.crashing;
        const record = crashing ? `began ${((Date.now() - crashing.at) / 1000).toFixed(1)} s ago and is in "${crashing.stage}" for ${((Date.now() - crashing.stageAt) / 1000).toFixed(1)} s (${crashing.reason})` : 'never began: the browser\'s disconnected event did not come';
        throw new Error(`${error.message}: the browser is ${browser.isConnected() ? 'still connected' : 'disconnected'}, its process ${pid} is ${alive}, the record ${record}`);
      }
    },
    /** Resolves when the capture of the page has come to the rings (its questions to the page are over). */
    async ringing(page, ms) {
      await waitFor(() => (ringing.includes(page) ? true : undefined), ms, 'the capture of the page did not come to the rings');
    },
    /**
     * A DevTools session for a test that freezes or loops its page, made on the first call (the watch makes none of its own, pwa#289) and
     * ended by stop(): ask for it while the page answers, a page already stuck in a loop can no longer be attached to.
     */
    async session(page) {
      if (!sessions.has(page)) sessions.set(page, page.context().newCDPSession(page));
      return sessions.get(page);
    },
    /** A capture the test holds running, among those stop() waits for, until `release()` (keyword: event-order) */
    holdCapture() {
      const hold = held();
      running.add(hold.promise);
      hold.promise.finally(() => running.delete(hold.promise));
      return hold;
    },
    /**
     * The test is over: no capture starts, and the ones running are waited for, but not for ever (a native step started at the margin
     * before the timeout would hold the teardown). The `context` fixture calls it before the context closes, because a closed context
     * takes its renderers with it and a capture still reading one finds `/proc/<pid>` gone (quire#575: `kernel view of renderer N`).
     * Keyword: capture before close.
     */
    async settle() {
      stopped = true;
      const settled = await within(Promise.all([...running]), TEARDOWN_MS);
      if (!settled.answered) {
        // a capture still running outside node (gdb attached to a renderer that
        // the browser, shared by the worker's next tests, would keep stopped) is
        // ended, and none starts
        await within(scope.abort(), HELPER_MS);
        await within(Promise.all([...running]), 1500);
      }
    },
    async stop() {
      stopped = true;
      browser.newContext = newContext;
      clearInterval(scanTimer);
      for (const context of watchedContexts) context.off('page', watchPage);
      await this.settle();
      await keepEvidence();
      browser.off('disconnected', onDisconnected);
      // a test that failed with no frozen page leaves the rings too: any red has its history (a timeout with the page
      // answering, a network or service worker stall, a harness error), and the rings go on for the tests after it
      const failed = testInfo.status && testInfo.status !== 'skipped' && testInfo.status !== testInfo.expectedStatus;
      if (failed && !state.flight && wanted()) {
        state.browserGone = !browser.isConnected();
        state.flight = await keepBoth(browser, (name) => testInfo.outputPath(`flight-failed-${name}`)).catch((error) => ({ kernel: { error: String(error) }, browserTrace: { error: String(error) } }));
        await attachFlight(testInfo, state.flight);
      }
      if (failed) await keepPressRecord();
      press.release();
      leaveSampler();
      for (const pending of sessions.values()) pending.then((session) => session.detach()).catch(() => {});
      // a red whose evidence is missing is its own failure, named, and the one to fix first
      const missing = await this.verify();
      if (missing.length) throw new Error(`EVIDENCE MISSING: ${missing.join('; ')}`);
      // a freeze a test made on purpose, in a test that passed, is not kept: the record is for a red (the files are tens of MB)
      if (state.flight && !failed && testInfo.status === testInfo.expectedStatus && !process.env.QUIRE_KEEP_FLIGHT) {
        for (const entry of [state.flight.kernel, state.flight.browserTrace]) if (entry && entry.file) { try { unlinkSync(entry.file); } catch (gone) { /* it was not there */ } }
      }
    },
    /** What a failing test is missing of its evidence (the fields, named); none when it passed. */
    async verify() {
      return missingEvidence({ status: testInfo.status, expectedStatus: testInfo.expectedStatus, frozen: state.frozen, captureFile: state.captureFile, captureResult: state.captureResult, flight: state.flight, browserGone: state.browserGone, cutOnPurpose: state.cutOnPurpose });
    },
    /** The browser's trace ring is on, or this throws PREFLIGHT FAILED. */
    async ready() {
      await traceReady(browser);
    },
    state,
  };
}

/** The record's two files as attachments of the test, so the report names them: the job-level check finds a red's record there. */
async function attachFlight(testInfo, flight) {
  for (const [name, entry] of [['flight-kernel', flight && flight.kernel], ['flight-browser-trace', flight && flight.browserTrace]]) {
    if (entry && entry.file) await testInfo.attach(name, { path: entry.file, contentType: 'application/gzip' }).catch(() => {});
  }
  // whether the kernel ring reaches the red (the job-level check reads it)
  // what V8 ran, read from the browser's trace (quire#1422)
  const script = flight && flight.browserTrace && flight.browserTrace.scriptFile;
  if (script) await testInfo.attach('flight-browser-script', { path: script, contentType: 'application/json' });
  const reach = flight && flight.kernel && flight.kernel.reachFile;
  if (reach) await testInfo.attach('flight-kernel-reach', { path: reach, contentType: 'application/json' }).catch(() => {});
}
