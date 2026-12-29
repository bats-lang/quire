/**
 * The flight recorder (#575): what happened in the seconds before a page froze, kept in rings
 * while the e2e run goes on and written out only when a renderer is frozen. Keyword: flight recorder.
 *  - the kernel's ring (flight-tracefs.js): futex waits and wakes, wakeups, switches, signals and
 *    the byte traffic of the run's process tree, in an ftrace instance of its own;
 *  - Chrome's own ring (the DevTools `Tracing` domain, `recordContinuously`): the categories of `TRACE_CATEGORIES`.
 * On in CI, and anywhere with QUIRE_FLIGHT=1; QUIRE_NO_RECORDER=1 turns it off.
 */

import { execFile, spawn } from 'node:child_process';
import { createGunzip, createGzip } from 'node:zlib';
import { createReadStream, existsSync } from 'node:fs';
import { createInterface } from 'node:readline';
import { createWriteStream, statSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { pipeline } from 'node:stream/promises';
import { Readable } from 'node:stream';
import { fileURLToPath } from 'node:url';
import * as tracefs from './flight-tracefs.js';

export const INSTANCE_VARIABLE = 'QUIRE_FLIGHT_INSTANCE';
const ROOT_SCRIPT = join(dirname(fileURLToPath(import.meta.url)), 'flight-tracefs.js');
export const ROOT_MS = 60000;
export const TRACE_END_MS = 15000; // for Chrome to answer `Tracing.end` (a command of the DevTools protocol)
// For `Tracing.tracingComplete` after it: an event Chrome always sends, so the wait is for Chrome, not a guess at its speed. A renderer in a group stop (the
// frozen renderer this recorder exists for) hands over nothing, and Chrome gives up on it by its own timeout of 5 s before it exports the ring (measured: 5.1 s
// with one stopped renderer in an idle browser, 9.7 s with fifteen whose pages had just made traffic; run 48717870072 of the merge queue, a loaded runner,
// took over 15 s). The bound is only there so a browser that never answers does not hold a capture for ever, and says how long it waited.
export const TRACE_COMPLETE_MS = 60000;
export const TRACE_BUFFER_KB = 32768;
// devtools.timeline adds ResourceSendRequest and ResourceFinish: a fetch a service worker never answers reaches no network layer, so only these show it (+1%)
// input and latencyInfo (quire#1079) hold the browser's side of a press: RenderWidgetHostImpl::ForwardMouseEvent and InputRouterImpl::FilterAndSendWebInputEvent
// (a MouseUp there is the release reaching the renderer) and the renderer's MainThreadEventQueue::HandleEvent; they cost nothing but while an input event goes through,
// and the price is the `[cost]` line of every job (the same loop of page cycles, a click each, with this set on); it moves to pwa's preload with pwa#289
// disabled-by-default-v8.cpu_profiler, v8.wasm and disabled-by-default-v8.wasm.detailed (quire#1422) say what V8 ran: the profiler's samples (each thread's JS and
// wasm stacks, about one every 0.2 ms, some 16 bytes each) and each wasm compile, with the tier it compiled to (wasm.TopTierCompilation is the tier-up a debugger stops);
// a renderer's script 2.4 times slower than the others' left a trace that could not say why. `scriptOf` reads them
export const TRACE_CATEGORIES = ['toplevel', 'ipc', 'mojom', 'sync', 'devtools.timeline', 'input', 'latencyInfo', 'disabled-by-default-v8.cpu_profiler', 'v8.wasm', 'disabled-by-default-v8.wasm.detailed'];

// QUIRE_FLIGHT_VIA_SUDO=1 takes the runner's path (every root step through `sudo -n`, as on CI's non-root user) even where the machine is root, so a
// worker's machine reproduces what CI does; no job sets it. Keyword: via sudo.
export const isRoot = typeof process.getuid === 'function' && process.getuid() === 0 && !process.env.QUIRE_FLIGHT_VIA_SUDO;

/** Whether this run records: CI or QUIRE_FLIGHT=1, on Linux, unless QUIRE_NO_RECORDER is set. */
export function wanted(env = process.env) {
  const on = (name) => env[name] !== undefined && env[name] !== '' && env[name] !== '0';
  return process.platform === 'linux' && !on('QUIRE_NO_RECORDER') && (on('CI') || on('QUIRE_FLIGHT'));
}

// as root in this process, else through sudo (the runners allow it without a password)
// A root step has no clock but where its process may never answer (quire#1445): it ends when its own process ends. The snapshot reads the
// whole ring and its time follows the ring's size and the machine's load (run 49016302957: 3.9M events at load 14 on 4 cores ran past 60 s and was killed, so its
// capture had no kernel ring); every step of it ends by itself (its readers are ended on every outcome, "ring readers"; a lock held by a live holder is waited for and a dead
// holder's is taken). start, stop, stats, state, pause, resume and silence write or read a few tracefs files. readmem and readsyscall read /proc/<pid>/mem and
// /proc/<pid>/syscall of a renderer that is frozen, and a read of a process in an uninterruptible state may never return: they keep ROOT_MS, as readblock does (the watchdog's).
export const rootLimit = (op) => (['readmem', 'readsyscall', 'readblock'].includes(op) ? ROOT_MS : null);
// clock: a root step has a limit only where rootLimit(op) says so (readmem and readsyscall read a frozen renderer, readblock a blocked watchdog); every other step has none and ends with its process
export const rootOptions = (op, limitMs = rootLimit(op)) => ({ ...(limitMs === null ? {} : { timeout: limitMs, killSignal: 'SIGKILL' }), maxBuffer: 1 << 20, encoding: 'utf8' });

// `limitMs` is a caller's own limit of the step: the step is then a process of its own for a root runner too, since no timer of this process ends an open(2) made in it
function asRoot(op, args, limitMs = null) {
  if (isRoot && limitMs === null) return Promise.resolve(tracefs[op](args));
  // clock: the sudo step of the recorder (it runs outside any test): readmem and readsyscall read a frozen renderer and may never answer, so rootLimit gives them ROOT_MS; every other step ends with its process
  return new Promise((resolve) => {
    // clock: the sudo call of the promise above: readmem and readsyscall have ROOT_MS, every other step ends with its process
    const [command, ...before] = isRoot ? [process.execPath] : ['sudo', '-n', process.execPath];
    // clock: the same call: the caller's limit when it gives one (the end of the run, `fatal`), else rootLimit's
    execFile(command, [...before, ROOT_SCRIPT, op, JSON.stringify(args)], rootOptions(op, limitMs ?? rootLimit(op)), (error, stdout, stderr) => {
      // what the root step said on stderr is said here as it is by the in-process path of a root runner: the runner on CI is not root
      if (stderr) process.stderr.write(String(stderr));
      const last = String(stdout).trim().split('\n').pop();
      try { resolve(JSON.parse(last)); } catch (bad) { resolve({ error: `sudo node ${op} gave no answer (exit ${error && error.code}${error && error.killed ? ', killed after its limit' : ''}): stderr ${String(stderr).slice(0, 300)}; stdout ${String(stdout).slice(0, 200)}` }); }
    });
  });
}

/** Starts the kernel ring for this process tree; the instance goes to the workers by the environment. */
export async function startKernel(env = process.env) {
  if (!wanted(env)) return null;
  // The specs' ways to make the ring fail to start or to record (evidence-real.spec.js; nothing else sets them):
  // QUIRE_FLIGHT_TRACEFS a directory that is no tracefs; QUIRE_FLIGHT_REQUIRE_EVENT an event this kernel has not, required as the others are;
  // QUIRE_FLIGHT_TRACE_PID the process the ring is scoped to, one that is not this run's, so the ring is made and on and records nothing of it
  const started = await asRoot('start', {
    name: `quire-${process.pid}`, pid: Number(env.QUIRE_FLIGHT_TRACE_PID) || process.pid,
    ...(env.QUIRE_FLIGHT_TRACEFS ? { tracefs: env.QUIRE_FLIGHT_TRACEFS } : {}),
    ...(env.QUIRE_FLIGHT_REQUIRE_EVENT ? { alsoRequired: env.QUIRE_FLIGHT_REQUIRE_EVENT.split(',') } : {}),
  });
  if (started.instance) env[INSTANCE_VARIABLE] = started.instance;
  return started;
}

export async function stopKernel(started, env = process.env) {
  if (!started || !started.instance) return null;
  return asRoot('stop', { instance: started.instance, dir: env[OUT_VARIABLE] });
}

export const nowSeconds = () => Number(process.hrtime.bigint()) / 1e9; // CLOCK_MONOTONIC, the clock of the ring
// a ring that reaches the red ends no earlier than the red: the snapshot is taken after it, and the snapshot's own process adds events. The slack is for the
// clock reads that differ by a few thousand cycles
export const REACH_SLACK_S = 0.5;

/**
 * Writes the kernel ring's record to `out` (gzipped): a snapshot of the live ring, which goes on recording (ring snapshot, flight-tracefs.js). A capture
 * stops nothing, so a freeze that begins in another worker while this one reads is in the ring.
 * The answer has `reach` (the red's time, the last event's time, whether the file reaches the red).
 * `clock` is the time the red is taken at, in the ring's seconds (a test of a ring a fault stopped gives a clock later than the
 * ring's last event, so that no time is waited for the gap, quire#985). `limitMs` ends the snapshot's process (the end of the run gives one, `fatal`).
 */
export async function keepKernel(out, env = process.env, clock = nowSeconds, limitMs = null) {
  const instance = env[INSTANCE_VARIABLE];
  if (!instance) return { unavailable: wanted(env) ? 'the kernel ring did not start (no tracefs, or sudo refused: see the run\'s first lines)' : 'not recording (neither CI nor QUIRE_FLIGHT=1, or QUIRE_NO_RECORDER)' };
  const dir = env[OUT_VARIABLE];
  const redAt = clock();
  let kept;
  try { kept = await asRoot('snapshot', { instance, out, dir }, limitMs); } catch (error) { kept = { error: String((error && error.message) || error) }; }
  if (kept.file) {
    try { kept.bytes = statSync(kept.file).size; } catch (gone) { /* kept.file is not there */ }
    const lastAt = typeof kept.lastAt === 'number' ? kept.lastAt : null;
    kept.reach = { redAt, lastAt, reaches: lastAt !== null && lastAt >= redAt - REACH_SLACK_S };
    if (!kept.reach.reaches) kept.reach.why = lastAt === null ? 'the snapshot holds no event since the capture before it' : `the last event is ${(redAt - lastAt).toFixed(1)} s before the red`;
    try { writeFileSync(`${out}.reach.json`, JSON.stringify(kept.reach)); kept.reachFile = `${out}.reach.json`; } catch (error) { /* the directory is gone */ }
  }
  return kept;
}

export const OUT_VARIABLE = 'QUIRE_FLIGHT_OUT';
// clock: a browser's Tracing.end and its completion may never answer from a frozen renderer: TRACE_END_MS and TRACE_COMPLETE_MS end the wait (the recorder's own, outside any test)
export const within = (promise, ms) => new Promise((resolve) => {
  // clock: the limit of a browser's Tracing step that may never answer from a frozen renderer (see above); the recorder's own, outside any test
  const timer = setTimeout(() => resolve({ timedOut: true }), ms);
  promise.then((value) => { clearTimeout(timer); resolve({ value }); }, (error) => { clearTimeout(timer); resolve({ error: String((error && error.message) || error) }); });
});

const traces = new WeakMap(); // browser -> its trace (a promise of { session } or { unavailable })

/** Starts Chrome's ring on the browser (once for it). Never throws. */
export function startBrowserTrace(browser, env = process.env) {
  if (!wanted(env) || typeof browser.newBrowserCDPSession !== 'function') return null;
  if (traces.has(browser)) return traces.get(browser);
  const trace = (async () => {
    try {
      const session = await browser.newBrowserCDPSession();
      await session.send('Tracing.start', {
        traceConfig: { recordMode: 'recordContinuously', includedCategories: TRACE_CATEGORIES, traceBufferSizeInKb: TRACE_BUFFER_KB },
        transferMode: 'ReturnAsStream',
        streamFormat: 'json',
      });
      return { session };
    } catch (error) { return { unavailable: `Tracing.start failed: ${String((error && error.message) || error).slice(0, 300)}` }; }
  })();
  traces.set(browser, trace);
  return trace;
}

/** Ends Chrome's ring and writes it to `out` (gzipped): every process that answers hands over what it holds. */
export async function keepBrowserTrace(browser, out) {
  const trace = traces.get(browser);
  if (!trace) return { unavailable: 'not recording (neither CI nor QUIRE_FLIGHT=1, or QUIRE_NO_RECORDER)' };
  const started = await trace;
  if (!started.session) return { unavailable: started.unavailable };
  const { session } = started;
  const began = Date.now();
  try {
    // clock: Chrome's tracingComplete may never come from a frozen renderer: the `within` below ends the wait at TRACE_COMPLETE_MS
    const complete = new Promise((resolve) => session.once('Tracing.tracingComplete', resolve));
    const ended = await within(session.send('Tracing.end'), TRACE_END_MS);
    if (ended.timedOut || ended.error) return { unavailable: `Tracing.end ${ended.error || `was not answered within ${TRACE_END_MS} ms`}` };
    const done = await within(complete, TRACE_COMPLETE_MS);
    if (!done.value) return { unavailable: `the browser did not finish the trace within ${TRACE_COMPLETE_MS} ms` };
    const flushed = done.value;
    // read the stream out chunk by chunk into the gzip file
    const parts = [];
    const chunks = (async function* () {
      for (;;) {
        const part = await session.send('IO.read', { handle: flushed.stream, size: 1 << 20 });
        const piece = part.base64Encoded ? Buffer.from(part.data, 'base64') : part.data;
        parts.push(piece);
        yield piece;
        if (part.eof) break;
      }
    })();
    // clock: the browser trace written from memory to a file: ends by itself, nothing outside this process is waited for
    await pipeline(Readable.from(chunks), createGzip({ level: 6 }), createWriteStream(out));
    // the text is parsed once for both readings (the requests no one answered, the input events that went through the browser)
    let events = null;
    let unreadable = null;
    try { events = traceEvents(parts.map(String).join('')); } catch (error) { unreadable = { error: String((error && error.message) || error).slice(0, 200) }; }
    // what V8 ran, read once and written beside the trace (quire#1422)
    const script = events ? scriptOf(events) : unreadable;
    const scriptFile = `${out}.script.json`;
    writeFileSync(scriptFile, JSON.stringify(script, null, 1)); // the trace was just written beside it: a write that fails is the outer catch's `unavailable`
    return { file: out, bytes: statSync(out).size, dataLoss: !!flushed.dataLossOccurred, ms: Date.now() - began, pendingRequests: events ? requestsPending(events) : unreadable, inputPath: events ? inputPathOf(events) : unreadable, scriptFile };
  } catch (error) { return { unavailable: `reading the trace failed: ${String((error && error.message) || error).slice(0, 300)}` }; }
}

/** Both records for one capture, kernel first (its snapshot is taken at once); each says why when it cannot. Neither ring stops. */
export async function keepBoth(browser, pathFor, env = process.env) {
  return keepBothStaged(browser, pathFor, env, () => {});
}

/**
 * keepBoth that says which step it is in: `stage('kernel ring')` before the ring's snapshot (which waits for the ring lock while its holder is live, and then
 * reads the ring) and `stage('browser trace')` before the browser's trace (up to TRACE_END_MS and TRACE_COMPLETE_MS), so a caller that waits for the record can name the step
 * that held it (quire#1055: a record not made in 60 s after a browser was killed said nothing of why).
 */
export async function keepBothStaged(browser, pathFor, env, stage) {
  stage('kernel ring');
  const kernel = await keepKernel(pathFor('kernel.txt.gz'), env);
  stage('browser trace');
  const browserTrace = await keepBrowserTrace(browser, pathFor('browser-trace.json.gz'));
  stage('restarting the trace');
  // the trace starts again for the tests that follow (the first record is kept; a later failure has a record of its own)
  if (typeof browser.isConnected === 'function' && browser.isConnected()) { traces.delete(browser); startBrowserTrace(browser, env); }
  return { kernel, browserTrace };
}

/** Whether a Playwright command line is the run of the @serial tests (`--grep @serial`, as gen-pwa passes it; `--grep-invert` is the other run). */
export function serialRun(argv = process.argv) {
  return argv.some((argument, index) => {
    if (argument === '--grep' || argument === '-g') return String(argv[index + 1] || '').includes('@serial');
    return argument.startsWith('--grep=') && argument.includes('@serial');
  });
}

/** Memory of a process (root reads /proc/<pid>/mem): { address, bytes: hex } or { address, error }. */
export function readMemory(pid, address, length = 64) { return asRoot('readmem', { pid, address, length }); }

/** The system call the main thread of a process is in (root reads /proc/<pid>/task/<pid>/syscall): { syscall: '202 0xaddress 0x189 ...' } or { error }. */
export function readSyscall(pid) { return asRoot('readsyscall', { pid }); }

/** Where a process is in the kernel right now, read as root: { state, wchan, syscall, stack } or { error } (woken watchdog, quire#1585). */
export function readBlock(pid) { return asRoot('readblock', { pid }); }

// FUTEX_WAIT 0, WAKE 1, REQUEUE 3, WAKE_OP 5, WAIT_BITSET 9, WAKE_BITSET 10 (flags 0x80 private and 0x100 realtime are masked off)
const FUTEX_WAITS = new Set([0, 9, 11, 13]);
const FUTEX_WAKES = new Set([1, 3, 4, 5, 10, 12]);
const { RING_LINE } = tracefs; // the one reading of a ring line (flight-tracefs.js), the task to the first `-<pid> [<cpu>]`
// the kernel prints the arguments in hex with a 0x on some versions (6.18) and without on others (7.0, the runners'): both are read
const SEGMENT_COUNTS = /^# entries-in-buffer\/entries-written: (\d+)\/(\d+)/;
const SEGMENT_MARK = /^# the snapshot of the ring taken for this capture/;
const FUTEX_CALL = /sys_futex\(uaddr: (?:0x)?([0-9a-f]+), op: (?:0x)?([0-9a-f]+), val: (\S+), utime: (\S+?),/;

/**
 * What a ring file proves of a wait (keyword: ring reach, quire#993): 'reaches' when every CPU's buffer holds all its events from `ringCompleteFrom`
 * (futexAnalysis: the latest first event of the segments that overwrote, ring segments, #1137) and the wait cannot have begun before that, 'misses' when even the
 * oldest event of any CPU (`ringStart`) is later than the wait's entry, and 'unknown' between, where the file proves neither. `waitBegan` is the
 * watchdog's bound on the wait's entry in the ring's clock: not before the scan that last saw the main thread run (`notBefore`, null when there was
 * none), not after the scan that saw it blocked (`notAfter`). A ring of no events misses.
 */
export function ringReach({ ringStart, ringCompleteFrom, waitBegan }) {
  if (ringStart === null || ringStart === undefined) return 'misses';
  if (ringStart > waitBegan.notAfter) return 'misses';
  if (waitBegan.notBefore !== null && waitBegan.notBefore !== undefined && ringCompleteFrom <= waitBegan.notBefore) return 'reaches';
  return 'unknown';
}

/**
 * The lines of a gzipped ring file, a line at a time, for every reader of a ring (#1387). One pipeline from the file into the gunzip holds the errors of both: a
 * Gunzip ends what it gives at zero bytes after a member (zlib's padding), while the file goes on into it, and a later byte that begins no member is an error
 * that comes after readline has closed and let go of its listener (CI run 48404368280: the watchdog ended on `incorrect header check`). After the last line the
 * pipeline's end is awaited, so a ring that is not valid gzip rejects with zlib's error; a reader that stops early ends the streams it no longer reads.
 */
async function* ringLines(file) {
  const gunzip = createGunzip();
  // clock: a ring file read through gunzip to its end: ends by itself, and an error of either stream ends it (ringLines is read by lines below)
  const ended = pipeline(createReadStream(file), gunzip).then(() => null, (error) => error);
  // clock: the lines of the file above, to its end
  const reader = createInterface({ input: gunzip, crlfDelay: Infinity });
  let whole = false;
  try {
    // clock: the lines of the file above, to its end
    for await (const line of reader) yield line;
    whole = true;
  } finally {
    reader.close();
    if (!whole) gunzip.destroy();
  }
  const error = await ended;
  if (error) throw error;
}

/**
 * What the kernel ring says of one futex word and the thread that waits on it (#575): the waiter's last wait
 * (its op and whether it has a timeout), every wait and wake on the address, who woke the waiter last and when, and
 * how long the ring has been silent about it. `address` is hex (no 0x), `tid` the waiter's. Streams the gzipped
 * ring; keeps the last 40 events on the address.
 * Ring segments (#1137): a capture's file is the gzip members of the segments before it and then its own snapshot, each begun by the header line
 * `# entries-in-buffer/entries-written: <in the buffer>/<written>` and the line `# the snapshot of the ring taken for this capture`. A snapshot is the live
 * ring since the swap before it, and the buffers wrap by themselves: `written - entries` of a segment is what its buffers overwrote, 0 when nothing was lost. `segments`
 * says so for each, with the first event of each CPU in it, and `ringCompleteFrom` is the latest time from which every CPU's events are all there: the latest first
 * event of each segment that overwrote (or whose count is not a number), the ring's start when none did. The first event of each CPU over the whole file (`cpuStarts`)
 * is the earliest segment's: CI's run 45630690254 had all four at 513.19 where the segment of the wait began at 577.83, 578.23, 578.85 and 579.70.
 */
export async function futexAnalysis(ringFile, { address, tid }) {
  if (!existsSync(ringFile)) throw new Error(`${ringFile} is not there`);
  const wanted = address.toLowerCase().replace(/^0x/, '').replace(/^0+/, '');
  const last = [];
  const wakers = new Map();
  const waiterWaits = [];
  let lastWait = null, wokenLast = null, switchedOut = null, ringStart = null, ringEnd = 0, cpuStarts = new Map(), lines = 0, onAddress = 0;
  const segments = [];
  let counted = { entries: null, written: null }, segment = null;
  // clock: a ring file read by lines to its end: ends by itself (ringLines)
  for await (const line of ringLines(ringFile)) {
    if (line.startsWith('#')) {
      const counts = SEGMENT_COUNTS.exec(line);
      if (counts) counted = { entries: Number(counts[1]), written: Number(counts[2]) };
      else if (SEGMENT_MARK.test(line)) { segment = { ...counted, cpuStarts: new Map() }; segments.push(segment); }
      continue;
    }
    const parts = RING_LINE.exec(line);
    if (!parts) continue;
    lines += 1;
    const [, task, thread, cpu, stamp, text] = parts;
    const at = Number(stamp);
    if (ringStart === null) ringStart = at;
    if (!cpuStarts.has(cpu)) cpuStarts.set(cpu, at);
    if (segment === null) { segment = { ...counted, cpuStarts: new Map() }; segments.push(segment); } // a file with no segment line is one segment
    if (!segment.cpuStarts.has(cpu)) segment.cpuStarts.set(cpu, at);
    ringEnd = at;
    const call = FUTEX_CALL.exec(text);
    if (call) {
      const where = call[1].replace(/^0+/, '');
      const op = parseInt(call[2], 16) & 0x7f;
      const untimed = FUTEX_WAITS.has(op) && /^(0x)?0+$/.test(call[4]);
      const entry = { at, task: task.trim(), tid: Number(thread), op: `0x${call[2]}`, kind: FUTEX_WAITS.has(op) ? 'wait' : FUTEX_WAKES.has(op) ? 'wake' : 'other', untimed };
      if (Number(thread) === tid && entry.kind === 'wait') {
        lastWait = { ...entry, address: call[1] };
        // #1095: the waiter's own waits, newest last, so a miss of the address shows which address the ring has for it (keyword: waiter-waits)
        waiterWaits.push({ at, address: call[1], op: entry.op, untimed });
        if (waiterWaits.length > 10) waiterWaits.shift();
      }
      if (where === wanted) {
        onAddress += 1;
        last.push(entry);
        if (last.length > 40) last.shift();
        if (entry.kind === 'wake') wakers.set(`${entry.task}-${entry.tid}`, { task: entry.task, tid: entry.tid, lastAt: at });
      }
      continue;
    }
    const woken = /^sched_wakeup: comm=(.*) pid=(\d+) /.exec(text);
    if (woken && Number(woken[2]) === tid) wokenLast = { at, by: `${task.trim()}-${thread}` };
    const switched = /^sched_switch: prev_comm=.* prev_pid=(\d+) prev_prio=\d+ prev_state=(\S+) ==>/.exec(text);
    if (switched && Number(switched[1]) === tid) switchedOut = { at, state: switched[2] };
  }
  const seen = segments.filter((each) => each.cpuStarts.size > 0).map((each) => {
    const overwritten = Number.isFinite(each.entries) && Number.isFinite(each.written) ? each.written - each.entries : null;
    return { entries: each.entries, written: each.written, overwritten, cpuStarts: Object.fromEntries(each.cpuStarts), completeFrom: overwritten === 0 ? null : Math.max(...each.cpuStarts.values()) };
  });
  const completeFrom = seen.reduce((latest, each) => (each.completeFrom !== null && each.completeFrom > latest ? each.completeFrom : latest), ringStart);
  return {
    address: `0x${wanted}`, waiterTid: tid, ringLines: lines, ringStart, ringCompleteFrom: ringStart === null ? null : completeFrom, ringEnd,
    // #1095: each CPU's first event over the whole file; #1137: the file's segments hold the ones that say where a wait could be lost (keyword: waiter-waits, ring segments)
    cpuStarts: Object.fromEntries(cpuStarts), segments: seen,
    waiter: {
      lastWait, switchedOut, wokenLast, waits: waiterWaits,
      silentMs: wokenLast ? Math.round((ringEnd - wokenLast.at) * 1000) : null,
      sleepingMs: switchedOut ? Math.round((ringEnd - switchedOut.at) * 1000) : null,
    },
    onAddress: { events: onAddress, wakers: [...wakers.values()], last },
  };
}

/** Whether a kept ring file has content: { ok, lines } or { ok: false, why }. */
/**
 * The first line of the ring file that each pattern matches: { name: line | null }, read as a stream a line at a time. A ring that
 * recorded a whole run is larger than a string can be (0x1fffffe8 characters), so no reader of a ring builds one string of it.
 */
export async function ringSeen(file, patterns) {
  const seen = Object.fromEntries(Object.keys(patterns).map((name) => [name, null]));
  let open = Object.keys(patterns).length;
  // clock: a ring file read by lines to its end: ends by itself (ringLines)
  for await (const line of ringLines(file)) {
    for (const [name, pattern] of Object.entries(patterns)) {
      if (seen[name] === null && pattern.test(line)) { seen[name] = line; open -= 1; }
    }
    if (open === 0) break;
  }
  return seen;
}

export async function ringContent(file) {
  if (!existsSync(file)) return { ok: false, why: `unreadable: ${file} is not there` };
  try {
    let header = false, lines = 0;
    // clock: a ring file read by lines to its end: ends by itself (ringLines)
    for await (const line of ringLines(file)) { if (line.includes('entries-in-buffer')) header = true; else if (!line.startsWith('#') && line.trim()) lines += 1; if (lines > 0 && header) break; }
    return lines > 0 && header ? { ok: true, lines } : { ok: false, why: `the ring file holds ${lines} events${header ? '' : ' and no header'}` };
  } catch (error) { return { ok: false, why: `unreadable: ${String((error && error.message) || error).slice(0, 200)}` }; }
}

export const WATCHDOG_DIRECTORY = 'flight-watchdog';
const WATCHDOG_SCRIPT = join(dirname(fileURLToPath(import.meta.url)), 'flight-watchdog.js');

/** Starts the watchdog (flight-watchdog.js) as root for this process tree; { child } or { unavailable }. Ends with `stopWatchdog`. */
export function startWatchdog(instance, env = process.env, out = join(process.cwd(), WATCHDOG_DIRECTORY), sustainMs = 10000, match = '') {
  if (!wanted(env)) return null;
  // QUIRE_FLIGHT_WATCHDOG_SCRIPT: the spec's way to make the watchdog really fail (a script that dies); nothing else sets it
  const args = [env.QUIRE_FLIGHT_WATCHDOG_SCRIPT || WATCHDOG_SCRIPT, String(process.pid), out, instance || '', String(sustainMs), match, env[OUT_VARIABLE] || ''];
  // what became of the child is kept, never swallowed: the preflight and the monitor read it
  const started = { out, stopping: false, exited: null, error: null, child: null };
  try {
    const child = isRoot ? spawn(process.execPath, args, { stdio: ['pipe', 'inherit', 'inherit'] }) : spawn('sudo', ['-n', process.execPath, ...args], { stdio: ['pipe', 'inherit', 'inherit'] });
    child.on('error', (error) => { started.error = String((error && error.message) || error); });
    // clock: a record of how the watchdog's process ended, read by the diagnosis; nothing waits for it
    child.on('exit', (code, signal) => { started.exited = { code, signal }; });
    started.child = child;
  } catch (error) { started.error = String((error && error.message) || error); }
  return started;
}

export function stopWatchdog(started) {
  if (started && started.child) { started.stopping = true; try { started.child.kill('SIGTERM'); } catch (gone) { /* already gone */ } }
}

/** The ring's readings: { on, written } (the heartbeat), and the probe of the preflight. */
export function ringStats(env = process.env) {
  const instance = env[INSTANCE_VARIABLE];
  return instance ? asRoot('stats', { instance }) : Promise.resolve({ error: 'no ring' });
}
/** Whether the browser's trace ring is on: the answer of Tracing.start, awaited. Throws PREFLIGHT FAILED where it is wanted and is not. */
export async function traceReady(browser, env = process.env) {
  if (!wanted(env)) return null;
  const trace = traces.get(browser) || startBrowserTrace(browser, env);
  const started = await trace;
  if (!started || !started.session) throw new Error(`PREFLIGHT FAILED: browser trace ring: ${(started && started.unavailable) || 'it did not start'}`);
  return started;
}

/** Whether the ring records now: { on: '1' | '0' } or { error }. */
export function ringState(env = process.env) {
  const instance = env[INSTANCE_VARIABLE];
  return instance ? asRoot('state', { instance }) : Promise.resolve({ unavailable: 'no ring' });
}

/**
 * The requests the renderer began and did not see finish, from Chrome's trace text (ResourceSendRequest against
 * ResourceReceiveResponse and ResourceFinish): the only record of a fetch a service worker holds, which reaches no network
 * layer. [{ url, requestId, ageMs }], ageMs from the request to the last event of the trace.
 */
export function pendingRequests(text) {
  try {
    return requestsPending(traceEvents(text));
  } catch (error) { return { error: String((error && error.message) || error).slice(0, 200) }; }
}

/** The events of a Chrome trace's text (the array form, or the object with `traceEvents`). */
export function traceEvents(text) {
  const parsed = JSON.parse(text);
  return Array.isArray(parsed) ? parsed : parsed.traceEvents || [];
}

// The events of a mouse, a touch or a pointer press on its way through the browser process and into the renderer (quire#1079, categories `input` and `latencyInfo`):
// the browser got the event (ForwardMouseEvent), sent it on (FilterAndSendWebInputEvent, its `type` MouseDown or MouseUp), the renderer's main thread handled it
// (HandleEvent, `event_type`) and the browser read the answer (MouseEventHandled, `ack`). A release absent from the renderer's events but present in the browser's was lost between
// them; absent from both, it was never sent to the browser.
const INPUT_NAMES = new Set([
  'RenderWidgetHostImpl::ForwardMouseEvent', 'RenderWidgetHostImpl::ForwardTouchEventWithLatencyInfo', 'RenderWidgetHostImpl::ForwardGestureEventWithLatencyInfo',
  'InputRouterImpl::FilterAndSendWebInputEvent', 'InputRouterImpl::MouseEventHandled', 'InputRouterImpl::TouchEventHandled', 'InputRouterImpl::GestureEventHandled',
  'WidgetInputHandlerImpl::DispatchEvent', 'MainThreadEventQueue::HandleEvent', 'InputEventSentBlocking',
  'InputLatency::MouseDown', 'InputLatency::MouseUp', 'InputLatency::MouseMove',
]);
export const INPUT_PATH_MOST = 100;

/**
 * The last INPUT_PATH_MOST input events of a Chrome trace, oldest first: [{ name, cat, pid, tid, type, ack, msBeforeEnd }], `msBeforeEnd` from the
 * event to the last event of the trace (the trace's clock is the monotonic one, not the page's epoch, so the press is found by order and by type).
 */
export function inputPathOf(events) {
  let last = 0;
  const found = [];
  for (const event of events) {
    if (event.ts > last) last = event.ts;
    if (!INPUT_NAMES.has(event.name) || !/input|latencyInfo/.test(event.cat || '')) continue;
    const args = event.args || {};
    found.push({ name: event.name, cat: event.cat, pid: event.pid, tid: event.tid, ts: event.ts, ...(args.type !== undefined ? { type: String(args.type) } : {}), ...(args.event_type !== undefined ? { type: String(args.event_type) } : {}), ...(args.ack !== undefined ? { ack: String(args.ack) } : {}) });
  }
  // processes write their events into the trace one after the other, so the order of the file is not the order of time
  return found.sort((a, b) => a.ts - b.ts).slice(-INPUT_PATH_MOST).map(({ ts, ...kept }) => ({ ...kept, msBeforeEnd: Math.round((last - ts) / 1000) }));
}

export const SCRIPT_THREADS_MOST = 40;
export const SCRIPT_STACKS_MOST = 20;
const WASM_CATEGORY = /(^|,)(v8\.wasm|disabled-by-default-v8\.wasm\.detailed)(,|$)/;
const frameName = (frame) => `${frame.functionName || '(anonymous)'}${frame.url ? ` ${frame.url}:${frame.lineNumber}` : ''}`;

/**
 * What V8 ran, from a Chrome trace's CPU profiler and wasm events (quire#1422): `threads`, the SCRIPT_THREADS_MOST profiled threads that ran
 * most, each { pid, tid, samples, idle, sampledMs, stacks } where `stacks` are its SCRIPT_STACKS_MOST stacks sampled most (frames from the
 * outermost, `function url:line`, wasm frames as `wasm-function[i] wasm://...`), and `wasm`, each process's wasm events by name and count (a
 * module that tiered up has wasm.TopTierCompilation; one a debugger holds in its debugging tier has none). A sample whose node the trace lost
 * (the ring overwrote the chunk that named it) is the stack `(node not kept)`.
 */
export function scriptOf(events) {
  const profiles = new Map();
  const profileOf = (event) => {
    const key = `${event.pid}:${event.id}`;
    if (!profiles.has(key)) profiles.set(key, { pid: event.pid, tid: null, nodes: new Map(), counts: new Map(), samples: 0, sampledUs: 0 });
    return profiles.get(key);
  };
  const wasm = {};
  for (const event of events) {
    if (event.name === 'Profile' && event.id !== undefined) profileOf(event).tid = event.tid; // the profiled thread (a chunk's tid is the profiler's)
    else if (event.name === 'ProfileChunk' && event.id !== undefined) {
      const profile = profileOf(event);
      // V8 (CpuProfile::StreamPendingTraceEvents) writes `cpuProfile` only with new nodes or samples, `nodes` only for new nodes, `samples` and
      // `timeDeltas` only with new samples, and ends a profile with a chunk of `endTime` alone (FinishProfile)
      const { cpuProfile = {}, timeDeltas = [] } = event.args.data;
      for (const node of cpuProfile.nodes || []) profile.nodes.set(node.id, node);
      for (const id of cpuProfile.samples || []) { profile.counts.set(id, (profile.counts.get(id) || 0) + 1); profile.samples += 1; }
      for (const delta of timeDeltas) profile.sampledUs += delta;
    } else if (WASM_CATEGORY.test(event.cat)) {
      const names = (wasm[event.pid] = wasm[event.pid] || {});
      names[event.name] = (names[event.name] || 0) + 1;
    }
  }
  const threads = [...profiles.values()].map((profile) => {
    const stacks = new Map();
    let idle = 0;
    for (const [id, count] of profile.counts) {
      const frames = [];
      for (let node = profile.nodes.get(id); node; node = profile.nodes.get(node.parent)) {
        frames.unshift(frameName(node.callFrame));
      }
      if (frames[0] === '(root)') frames.shift();
      const stack = frames.length ? frames.join(' > ') : '(node not kept)';
      if (stack === '(idle)') idle += count;
      stacks.set(stack, (stacks.get(stack) || 0) + count);
    }
    const most = [...stacks].sort((a, b) => b[1] - a[1]).slice(0, SCRIPT_STACKS_MOST).map(([stack, samples]) => ({ stack, samples }));
    return { pid: profile.pid, tid: profile.tid, samples: profile.samples, idle, sampledMs: Math.round(profile.sampledUs / 1000), stacks: most };
  });
  return { threads: threads.sort((a, b) => (b.samples - b.idle) - (a.samples - a.idle)).slice(0, SCRIPT_THREADS_MOST), wasm };
}

/** The requests the renderer began and did not see finish, from a trace's events. */
export function requestsPending(events) {
  try {
    const sent = new Map();
    let last = 0;
    for (const event of events) {
      if (event.ts > last) last = event.ts;
      const id = event.args && event.args.data && event.args.data.requestId;
      if (!id) continue;
      if (event.name === 'ResourceSendRequest') sent.set(`${event.pid}:${id}`, { url: event.args.data.url, requestId: id, at: event.ts });
      else if (event.name === 'ResourceReceiveResponse' || event.name === 'ResourceFinish') sent.delete(`${event.pid}:${id}`);
    }
    return [...sent.values()].map((each) => ({ url: each.url, requestId: each.requestId, ageMs: Math.round((last - each.at) / 1000) })).slice(-100);
  } catch (error) { return { error: String((error && error.message) || error).slice(0, 200) }; }
}

/** Stops the recording of a ring by its instance path (what a fault in the run does; the spec's way to kill a ring mid-run). */
export function pauseInstance(instance) { return asRoot('pause', { instance }); }
/** Starts a ring recording again after `pauseInstance` (the cost measurement before the tests; a capture never pauses a ring). */
export function resumeInstance(instance) { return asRoot('resume', { instance }); }
/** Removes a ring by its instance path (the spec's way to make the red-time snapshot fail). */
export function removeInstance(instance) { return asRoot('stop', { instance }); }
/** Disables every event of the ring while it stays on (a test's: the ring then takes no events). */
export function silenceInstance(instance) { return asRoot('silence', { instance }); }

// Work the runner has started that needs the ring (the reporter's snapshots): the global teardown waits for it before the ring is removed.
const outstanding = new Set();
export function track(promise) { outstanding.add(promise); promise.finally(() => outstanding.delete(promise)); return promise; }
// clock: waits for the recorder's own tracked steps (track), each of which ends by itself or by its own limit named at its call; it runs outside any test (the fixture's teardown)
export async function settleOutstanding() { await Promise.allSettled([...outstanding]); }
