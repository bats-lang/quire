/**
 * The apparatus fails closed (#575): before any test, every part of the evidence is shown to work, and while the run goes on a
 * part that stops is the job's failure at that moment. `EVIDENCE MISSING` at the end of a red is the last net, not the plan.
 * Keyword: preflight. Where the recorder is not wanted (a local run) none of this runs.
 *
 *  preflight: sudo -n usable; the output directory written and read back by this user; the kernel ring made with every required
 *  event, on, and taking events from this process; the watchdog alive (its child checked, not its spawn assumed) and its first heartbeat
 *  read; the capabilities of the runner logged (capabilities.json). Each failure throws `PREFLIGHT FAILED: <part>: <why>`.
 *  monitor: every 2 s the watchdog's child, its heartbeat (content, not file times) and the ring's reading; a part that is gone
 *  prints the named error and ends the run with a failure.
 *  The browser's trace ring is checked where the browser lives, in the stall watch's fixture (`traceReady`).
 */

import { execFile } from 'node:child_process';
import { mkdirSync, readdirSync, readFileSync, rmSync, unlinkSync, writeFileSync } from 'node:fs';
import { request } from 'node:https';
import { join } from 'node:path';
import { capabilities } from './evidence.js';
import { directoryChanged } from './changed.js';
import { INSTANCE_VARIABLE, OUT_VARIABLE, ROOT_MS, WATCHDOG_DIRECTORY, keepKernel, pauseInstance, readBlock, resumeInstance, ringStats, serialRun, settleOutstanding, startBrowserTrace, startKernel, startWatchdog, stopKernel, stopWatchdog, track, wanted, within } from './flight-recorder.js';
import { HEARTBEAT_STALE_MS } from './flight-watchdog.js';

const isRoot = typeof process.getuid === 'function' && process.getuid() === 0;
const FIRST_HEARTBEAT_MS = 20000;
/** The most the ring is given to take an event of this process (the limit of a wait for it, not its expectation) */
const RECORDING_MOST_MS = 5000;
const MONITOR_EVERY_MS = 2000;
export const COST_FILE = 'cost.json';
const RING_QUIET_MS = 60000;
// A watchdog in uninterruptible sleep (state D) may be silent this long before the run is ended (keyword: blocked watchdog, quire#972): 3 of the
// 10 s probe periods that Kubernetes' liveness default (periodSeconds 10, failureThreshold 3) takes to give up on a container, 3 times the longest
// block measured (9580 ms). The kernel's hung-task detector (`hung_task_timeout_secs`, a tunable whose Kconfig default is 120 s) reports a task stuck in D only after that timeout; the 30 s is not derived from it.
const BLOCKED_BEAT_STALE_MS = 30000;
// The specs' way to see an end condition without waiting for its real limit (evidence-real.spec.js; nothing else sets these): the limit, in ms,
// that the variable names, in place of the constant. The condition and the code that ends the run are the real ones.
const limit = (env, name, fallback) => (Number(env[name]) > 0 ? Number(env[name]) : fallback);

export class PreflightFailed extends Error {
  constructor(part, why) { super(`PREFLIGHT FAILED: ${part}: ${why}`); this.part = part; }
}

const run = (command, args, ms = 15000, env = undefined) => new Promise((resolve) => {
  execFile(command, args, { timeout: ms, killSignal: 'SIGKILL', maxBuffer: 1 << 20, encoding: 'utf8', ...(env ? { env: { ...process.env, ...env } } : {}) }, (error, stdout, stderr) => resolve({ ok: !error, stdout: stdout || '', stderr: stderr || '', error: error ? String(error.message).slice(0, 200) : undefined }));
});

const head = (url) => new Promise((resolve) => {
  const call = request(url, { method: 'HEAD', timeout: 15000 }, (response) => { resolve(response.statusCode); response.resume(); });
  call.on('error', () => resolve(0));
  call.on('timeout', () => { call.destroy(); resolve(0); });
  call.end();
});

/** The heartbeat files of a watchdog directory: [{ file, at, ... }], the newest first (read by content: `at` is written by the watchdog). */
export function heartbeats(out) {
  try {
    return readdirSync(out).filter((name) => /^heartbeat-\d+-\d+\.json$/.test(name)).flatMap((name) => {
      try { return [{ file: name, ...JSON.parse(readFileSync(join(out, name), 'utf8')) }]; } catch (partial) { return []; }
    }).sort((a, b) => b.at - a.at);
  } catch (error) { return []; }
}

/**
 * What the recording costs, measured in this job's log at its start (`[cost]`, every job and both runs): the same loop of page cycles (nothing but
 * IPC, the worst case for a recorder) with the rings off (the kernel ring paused, no trace) and on (both), the least of the rounds of each. It runs before the
 * first test, when no worker records, so the pause hides nothing: a capture never pauses the ring (ring snapshot). It writes `cost.json` in the output
 * directory, which the spec of the cost reads.
 * One measurement per run is enough because the cost is a property of this runner, this Chromium and these rings, not of a spec; QUIRE_NO_COST=1 skips it
 * (the nested runs of the real-path tests). It never fails the run: a number is a report.
 */
export async function measureCost(env = process.env, launchOptions = null, { rounds = 2, cycles = 8 } = {}) {
  if (env.QUIRE_NO_COST || !env[INSTANCE_VARIABLE]) return null;
  try {
    const { chromium } = await import('@playwright/test');
    const launch = () => chromium.launch({ headless: true, ...(launchOptions || {}) });
    const loop = async (browser) => {
      const began = performance.now();
      for (let i = 0; i < cycles; i += 1) {
        const context = await browser.newContext();
        const page = await context.newPage();
        await page.setContent('<button id="b">x</button>');
        await page.click('#b');
        await page.evaluate(() => fetch('data:text/plain,hi').then((answer) => answer.text()));
        await context.close();
      }
      return performance.now() - began;
    };
    const off = [];
    const on = [];
    for (let round = 0; round < rounds; round += 1) {
      const plain = await launch();
      try { await pauseInstance(env[INSTANCE_VARIABLE]); off.push(await loop(plain)); } finally { await resumeInstance(env[INSTANCE_VARIABLE]); await plain.close(); }
      const traced = await launch();
      try { await startBrowserTrace(traced, env); on.push(await loop(traced)); } finally { await traced.close(); }
    }
    const least = (list) => Math.min(...list);
    console.error(`[cost] ${cycles} page cycles${serialRun() ? ' (the @serial run)' : ''}: ${Math.round(least(off))} ms with the rings off, ${Math.round(least(on))} ms with both on (x${(least(on) / least(off)).toFixed(2)}); rounds off ${off.map(Math.round)}, on ${on.map(Math.round)}`);
    if (env[OUT_VARIABLE]) writeFileSync(join(env[OUT_VARIABLE], COST_FILE), JSON.stringify({ cycles, off, on, ratio: least(on) / least(off) }));
    return { off, on };
  } catch (error) {
    console.error(`[cost] not measured: ${String((error && error.message) || error).split('\n')[0]}`);
    return null;
  }
}

/**
 * Runs the preflight; resolves with what the run needs to keep and to stop, null where nothing is recorded. A part that fails ends what the
 * earlier parts started (the ring and the watchdog), so a failed preflight leaves no instance in tracefs and no process.
 */
export async function preflight(env = process.env, options = {}) {
  const started = {};
  try { return await prove(env, options, started); } catch (error) {
    stopWatchdog(started.watchdog);
    await stopKernel(started.kernel, env);
    throw error;
  }
}

async function prove(env, { cwd = process.cwd(), version = '149.0.7827.55', launchOptions = null } = {}, started) {
  if (!wanted(env)) return null;
  // sudo -n: the ring, the watchdog and the memory reads need root, and a password prompt would hang
  // (QUIRE_FLIGHT_SUDO: the spec's way to make it refuse, a command in place of `sudo`, which is then asked even as root)
  if (!isRoot || env.QUIRE_FLIGHT_SUDO) {
    const sudo = await run(env.QUIRE_FLIGHT_SUDO || 'sudo', ['-n', 'true']);
    if (!sudo.ok) throw new PreflightFailed('sudo -n', `not usable (${sudo.stderr.trim() || sudo.error}): the kernel ring, the watchdog and the word reads need it`);
  }
  // the output directory: written, and read back by this user (the upload runs as this user)
  const out = join(cwd, WATCHDOG_DIRECTORY);
  try {
    mkdirSync(out, { recursive: true });
    const file = join(out, '.preflight');
    writeFileSync(file, 'written\n');
    if (readFileSync(file, 'utf8') !== 'written\n') throw new Error('read back differently');
    unlinkSync(file);
  } catch (error) { throw new PreflightFailed('output directory', `${out} cannot be written and read back (${error.message})`); }
  env[OUT_VARIABLE] = out;
  // the kernel ring: made, with every required event, on, and taking events
  const kernel = await startKernel(env);
  started.kernel = kernel;
  if (!kernel || kernel.error) throw new PreflightFailed('kernel ring', (kernel && kernel.error) || 'did not start');
  // a capture reads a snapshot of the ring and never stops it (ring snapshot): a kernel without tracefs `snapshot` cannot give one. The answer is
  // in capabilities.json, written now so that the first job that fails here still says it
  if (!kernel.snapshot || !kernel.snapshot.available) {
    writeFileSync(join(out, 'capabilities.json'), JSON.stringify({ kernelSnapshot: kernel.snapshot || { available: false, why: 'not answered' } }, null, 2));
    throw new PreflightFailed('kernel ring', `snapshot: ${(kernel.snapshot && kernel.snapshot.why) || 'not answered'}`);
  }
  if (kernel.missing && kernel.missing.length) throw new PreflightFailed('kernel ring', `${kernel.missing.join('; ')} could not be set (a kernel without these events cannot answer the question)`);
  // recording: this process is in the ring's tree, so what it does (a few reads, a timer) must add events
  const before = await ringStats(env);
  // read again until the ring has taken an event of this process, or the limit (quire#985: no fixed wait for the ring)
  const recordingBy = Date.now() + RECORDING_MOST_MS;
  let after = before;
  do {
    readFileSync('/proc/self/stat');
    after = await ringStats(env);
  } while (!after.error && after.on === '1' && !(after.written > before.written) && Date.now() < recordingBy);
  if (before.error || after.error || after.on !== '1' || !(after.written > before.written)) throw new PreflightFailed('kernel ring', `made but not recording: before ${JSON.stringify(before)}, after ${JSON.stringify(after)}`);
  // the watchdog: its child alive and its first heartbeat read back
  const watchdog = startWatchdog(kernel.instance, env, out);
  started.watchdog = watchdog;
  const firstHeartbeatMs = limit(env, 'QUIRE_FLIGHT_FIRST_BEAT_MS', FIRST_HEARTBEAT_MS);
  const deadline = Date.now() + firstHeartbeatMs;
  let first = null;
  while (Date.now() < deadline) {
    if (watchdog.error) throw new PreflightFailed('watchdog', `did not start: ${watchdog.error}`);
    if (watchdog.exited) throw new PreflightFailed('watchdog', `exited at start (code ${watchdog.exited.code}, signal ${watchdog.exited.signal})`);
    first = heartbeats(out).find((each) => each.file.startsWith(`heartbeat-${process.pid}-`));
    if (first) break;
    // the watchdog's first heartbeat is a file made in the directory
    // (or the watchdog's end, which is looked at at the top of the loop)
    await directoryChanged(out, deadline - Date.now(), watchdog.child ? [[watchdog.child, 'exit'], [watchdog.child, 'error']] : []);
  }
  if (!first) throw new PreflightFailed('watchdog', `no heartbeat in ${firstHeartbeatMs} ms`);
  if (first.ring && first.ring.on !== '1') throw new PreflightFailed('watchdog', `its first reading of the ring: ${JSON.stringify(first.ring)}`);
  // what the runner can do that bears on the classes the record cannot see (rr, symbols): in the log and in capabilities.json
  const traceDirectory = join(out, 'rr-traces');
  mkdirSync(traceDirectory, { recursive: true });
  const found = await capabilities({ run: (command, args, env) => run(command, args, 20000, env), fetchHead: head, version, traceDirectory });
  rmSync(traceDirectory, { recursive: true, force: true }); // rr's recording of `true` is not evidence
  writeFileSync(join(out, 'capabilities.json'), JSON.stringify({ ...found, kernelSnapshot: kernel.snapshot }, null, 2));
  console.error(`[capabilities] perf cycles available: ${found.counters.available}; rr: ${found.rr.installed ? `${found.rr.version}, record ${found.rr.record.works ? 'WORKS' : `refused (${found.rr.record.text.split('\n').slice(-1)[0].slice(0, 160)})`}` : 'not installed'}; symbols: ${JSON.stringify(found.symbols)}`);
  console.error(`[preflight] ok${serialRun() ? ' (the @serial run)' : ''}: sudo, ${out} written and read back, ring ${kernel.instance} recording with a snapshot to read (${(kernel.skipped || []).length} optional events skipped), watchdog ${first.pid} beating; perf cycles ${found.counters.available ? 'AVAILABLE' : 'unsupported'}; rr ${found.rr.installed ? (found.rr.record.works ? 'WORKS' : 'refused') : 'not installed'}; symbols ${JSON.stringify(found.symbols)}`);
  for (const notice of found.notice) console.error(`::notice title=capabilities changed::${notice}`);
  await measureCost(env, launchOptions);
  return { kernel, watchdog, out };
}

/**
 * Prints the named error and ends the run with a failure: a part of the evidence is gone, and the job is red now. The ring's last seconds say why, so they are
 * written out (`fatal-kernel.txt.gz`) between the error and the exit, and `reading`, what the monitor still reads of the watchdog, is waited for (woken watchdog, quire#1585).
 * Both may block on what blocked the watchdog, so they are waited for together and for ROOT_MS at most: the run ends whatever they do.
 */
export async function fatal(part, why, out, env = process.env, reading = Promise.resolve()) {
  const message = `EVIDENCE MISSING: ${part}: ${why}`;
  console.error(`::error title=EVIDENCE MISSING::${message}`);
  if (out) { try { writeFileSync(join(out, 'FATAL.txt'), `${message}\n`); } catch (error) { /* the directory is gone */ } }
  try {
    const had = async (what, promise) => {
      const { value, timedOut } = await within(promise, ROOT_MS);
      if (timedOut) console.error(`[monitor] ${what} not had after ${ROOT_MS} ms`);
      return value;
    };
    const [kept] = await Promise.all([had('snapshot', keepKernel(join(out, 'fatal-kernel.txt.gz'), env, undefined, ROOT_MS)), had('the reading of the watchdog', reading)]);
    if (kept) console.error(`[monitor] the ring at the end: ${JSON.stringify({ file: kept.file, lines: kept.lines, lastAt: kept.lastAt, error: kept.error, unavailable: kept.unavailable })}`);
  } finally { process.exit(1); }
}

/**
 * How long a watchdog's heartbeat may be silent before it is a watchdog gone quiet (keyword: blocked watchdog, quire#972). A watchdog in state D is
 * blocked in the kernel, on the disk or on the lock every tracefs instance of the host shares (wchan `submit_bio_wait`, `folio_wait_bit_common`,
 * `tracing_check_open_get_tr`), at the heartbeat's own write or ring reading: it has no beat to write and is not dead, so it gets `blockedStaleMs`; one
 * that is asleep, stopped or gone gets `staleMs`, and one that stays in D past `blockedStaleMs` is still ended. Numbers in, a number out.
 * One that is over `staleMs` and not in D may have woken from D since the check before: the monitor judges it on the beat it writes after (woken watchdog).
 */
export function heartbeatLimitMs({ watchdogState, staleMs, blockedStaleMs }) {
  return watchdogState === 'D' ? Math.max(staleMs, blockedStaleMs) : staleMs;
}

/**
 * Whether a watchdog's last heartbeat is too old to be a live one (host stall): its age less the time this monitor was itself late.
 * When the whole machine stops, the monitor's timer runs before the watchdog's on its return and finds the old beat; that is the machine's
 * stop, recorded by the watchdog as a host stall, not a watchdog gone quiet. A watchdog stopped alone leaves the monitor on time.
 */
export function heartbeatQuiet({ beatAgeMs, monitorLateMs, staleMs }) { return beatAgeMs - Math.max(0, monitorLateMs) > staleMs; }

/**
 * The state letter of a process (R, S, D, T, Z ...) from `<proc>/<pid>/stat`, or null when it cannot be read (keywords: blocked watchdog, quire#972;
 * quire#908). The name in the file may hold spaces and brackets: the state follows its last bracket. /proc/<pid>/stat is readable by every user, root's processes too.
 */
export function processState(pid, proc = '/proc') {
  try {
    const stat = readFileSync(`${proc}/${pid}/stat`, 'utf8');
    const state = stat[stat.lastIndexOf(')') + 2];
    return /^[A-Za-z]$/.test(state) ? state : null;
  } catch (gone) { return null; }
}

/** The one span helper of e2e/: a duration or a cadence that is the instrument's own (a stop held for a span, the CPU window, a poll every so often), which is what is measured, not a wait for a step of the runner (quire#976, keyword: window). The lint (tests/static/lints/src/bin/e2e_waits.bats) sees this timer, allows its one definition and prints every call as a span. */
export const lasting = (ms) => new Promise((resolve) => { setTimeout(() => { resolve(); }, ms); });

/**
 * Continues processes that were stopped until none is stopped, and says which still are (quire#908, run 40705566021). One SIGCONT is not enough for a
 * `sudo` that wraps a stopped command: sudo stops itself when it sees its command stopped (job control), and it may see that after the SIGCONT it was
 * sent, so it stays stopped, keeps the run's output pipe and the run never closes (the stopped-alone test kills it for the same reason, quire#749).
 * `pids` is in the order to continue first; `send(pid)` signals one, `stateOf(pid)` is its state letter or null.
 */
export async function resumeUntilRunning(pids, { send, stateOf = processState, rounds = 40, everyMs = 250 }) {
  let stopped = [...pids];
  for (let round = 0; round < rounds; round += 1) {
    for (const pid of round === 0 ? pids : stopped) { try { send(pid); } catch (gone) { /* it ended */ } }
    await lasting(everyMs);
    stopped = pids.filter((pid) => /^[Tt]$/.test(stateOf(pid) || ''));
    if (!stopped.length) return [];
  }
  return stopped;
}

/** Watches the parts while the run goes on. Returns a function that ends the watching. Logs a line at its start and a summary at its end (or at its fatal). */
export function startMonitor(started, env = process.env, stateOf = processState) {
  if (!started || env.QUIRE_FLIGHT_MONITOR === 'off') return () => {};
  const { watchdog, out } = started;
  const staleMs = limit(env, 'QUIRE_FLIGHT_BEAT_STALE_MS', HEARTBEAT_STALE_MS);
  const ringQuietMs = limit(env, 'QUIRE_FLIGHT_RING_QUIET_MS', RING_QUIET_MS);
  const blockedStaleMs = limit(env, 'QUIRE_FLIGHT_BLOCKED_STALE_MS', BLOCKED_BEAT_STALE_MS);
  const began = Date.now();
  let lastWritten = null;
  let lastMoved = Date.now();
  let unreadable = 0;
  let lastTick = began;
  let awakeBeat = null; // the old beat of a watchdog that was not in D at the check before this one (woken watchdog, quire#1585)
  const seen = { stalls: 0, checks: 0, beats: new Set(), lastRing: null, lastScans: null };
  const summary = () => `${seen.checks} checks in ${Math.round((Date.now() - began) / 1000)} s; ${seen.beats.size} distinct heartbeats of the watchdog read (last: ${seen.lastScans === null ? 'none' : `${seen.lastScans} scans`}); ${seen.lastRing === null ? 'no reading of the ring was made' : `the ring had written ${seen.lastRing} events at the last reading`}${seen.stalls ? `; the monitor itself was late ${seen.stalls} time(s) (host stall)` : ''}`;
  let reading = Promise.resolve(); // the readings of a watchdog with an old beat, each said when it is had
  let timer = null;
  // tracked: a run that comes to its own end meanwhile waits for the ring to be written, and ends as this failure (settleOutstanding)
  const die = (part, why) => { clearInterval(timer); console.error(`[monitor] ended the run: ${summary()}`); track(fatal(part, why, out, env, reading)); };
  console.error(`[monitor] started (${serialRun() ? 'the @serial run' : 'the run'}): every ${MONITOR_EVERY_MS} ms the watchdog ${started.watchdog.child ? started.watchdog.child.pid : '?'} (child and heartbeat), the ring ${started.kernel.instance} (on, taking events: no capture stops it)`);
  timer = setInterval(() => {
    seen.checks += 1;
    const monitorLateMs = Date.now() - lastTick - MONITOR_EVERY_MS;
    lastTick = Date.now();
    if (monitorLateMs >= staleMs) seen.stalls += 1;
    if (watchdog.exited && !watchdog.stopping) return die('watchdog', `exited during the run (code ${watchdog.exited.code}, signal ${watchdog.exited.signal})`);
    const beat = heartbeats(out).find((each) => each.file.startsWith(`heartbeat-${process.pid}-`));
    if (!beat) { unreadable += 1; if (unreadable >= 3) return die('watchdog', 'its heartbeat file is gone'); return; }
    unreadable = 0;
    seen.beats.add(beat.at);
    seen.lastScans = beat.scans;
    const beatAgeMs = Date.now() - beat.at;
    // the monitor's own lateness comes off the age first (a stop of the whole machine, quire#908), then the limit is the plain one or, for a watchdog in D, the longer one (quire#972)
    const watchdogState = beatAgeMs > staleMs ? stateOf(beat.pid) : null; // read only when the beat is old
    if (beatAgeMs > staleMs) {
      const at = `check ${seen.checks}`;
      console.error(`[monitor] ${at}: the last beat is ${beatAgeMs} ms old, the monitor ${Math.max(0, monitorLateMs)} ms late, the watchdog ${beat.pid} in state ${watchdogState === null ? 'not read or gone' : watchdogState}`);
      const read = readBlock(beat.pid).then((block) => console.error(`[monitor] ${at}: the watchdog ${beat.pid} read as root: ${JSON.stringify(block)}`));
      reading = Promise.all([reading, read]);
    }
    const quiet = heartbeatQuiet({ beatAgeMs, monitorLateMs, staleMs: heartbeatLimitMs({ watchdogState, staleMs, blockedStaleMs }) });
    // woken watchdog (quire#1585): one out of D has had from its waking to now to write a beat, which may be no time; it is quiet when the same beat is there a check later
    const woken = quiet && watchdogState !== 'D' && awakeBeat !== beat.at;
    awakeBeat = quiet && watchdogState !== 'D' ? beat.at : null;
    if (quiet && !woken) return die('watchdog', `no heartbeat for ${beatAgeMs} ms (the watchdog's state: ${watchdogState === null ? 'not read or gone' : watchdogState})`);
    const ring = beat.ring || {};
    if (ring.error) return die('kernel ring', `unreadable by the watchdog: ${ring.error}`);
    if (ring.written !== undefined) seen.lastRing = ring.written;
    // a capture never stops the ring (ring snapshot), so a ring that is not recording is the ring's failure; only a reading the watchdog made after the monitor
    // began counts (the cost measurement before the first test pauses the ring, and a heartbeat made then may be the newest one read at the first check)
    if (ring.on !== '1' && beat.at > began) return die('kernel ring', `stopped (tracing_on is ${ring.on}); no capture stops the ring`);
    if (ring.written !== lastWritten) { lastWritten = ring.written; lastMoved = Date.now(); }
    else if (ring.on === '1' && Date.now() - lastMoved > ringQuietMs) return die('kernel ring', `takes no events: ${ring.written} written, unchanged for ${Math.round((Date.now() - lastMoved) / 1000)} s`);
  }, MONITOR_EVERY_MS);
  timer.unref();
  return () => { clearInterval(timer); console.error(`[monitor] stopped: ${summary()}`); };
}

export async function teardown(started, stopMonitoring) {
  if (stopMonitoring) stopMonitoring();
  // the reporter's snapshots of reds the workers left no record for need the ring: they finish before it is removed
  await settleOutstanding();
  if (!started) return;
  stopWatchdog(started.watchdog);
  await stopKernel(started.kernel);
}
