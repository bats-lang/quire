/**
 * The watchdog (#575): a root process outside the run's workers and browsers, started by global-setup.js, that sees a
 * frozen process with no help from the page: no DevTools, no debugger, no worker. Keyword: watchdog. It covers
 *  - a freeze while the stall watch is off, unarmed, dead or itself stuck (the watch lives in the Playwright worker);
 *  - a main thread blocked in any call that has no timeout (a futex, epoll_wait, poll, read, recv, a write to a full pipe);
 *  - a gap in time that is the machine's, not a process's (a stolen second shows as a late tick of every task at once), and a
 *    jump of the wall clock against the monotonic one.
 * Every second it writes `<out>/heartbeat-<root>-<pid>.json` (when it looked, what the ring has taken): the run's monitor
 * (preflight.js) fails the job when that stops, so a dead watchdog is not found by reading a log after a loss.
 * A renderer (or a process matching `match`) whose main thread has been in an untimed wait with no CPU used for `sustainMs` is
 * written out to `<out>/watchdog-<root>-<pid>-<n>.json`; a tick late by more than `gapMs` is kept in `host-stalls-*.json`, with what the
 * machine was doing over it (pressure stall time, swap, major faults, direct reclaim, the disk: `activityOf`, quire#909) and the watchdog's own steps before it.
 */

import { execFile } from 'node:child_process';
import { chownSync, existsSync, lstatSync, mkdirSync, readdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve as absolute } from 'node:path';
import { pathToFileURL } from 'node:url';
import * as tracefs from './flight-tracefs.js';
import { futexAnalysis, nowSeconds } from './flight-recorder.js';
import { fdPeers, fdTarget, parseBlocked, parseFutexSyscall } from './evidence.js';
import { memoryReclaim } from './runner-load.js';

export const SCAN_MS = 1000;
export const SUSTAIN_MS = 10000;
const TICKS_PER_SECOND = 100; // USER_HZ, 100 on Linux for every architecture the runners use
// A main thread is waiting, not running, when it used less CPU than this per second since it was read in an untimed wait, so a thread that only runs
// script (in no system call) is never counted, however little CPU it gets (stall-capture.js's capture decides by the main thread's sleeps,
// quire#1493). Not none: V8's CPU profiler (quire#1422, the recorder's profiler category) signals the thread it samples, and the handler of each signal is a tick or two
// on a main thread that sits in a futex (measured with Chrome: 8 ticks in 4 s on a renderer hung in a synchronous XHR, none with the profiler off), so a count that
// restarted at any tick never reported a frozen renderer.
export const WAIT_CPU_SECONDS = 0.1;
export const TICK_MS = 100;
export const GAP_MS = 300;
export const CLOCK_JUMP_MS = 500;
export const HEARTBEAT_STALE_MS = 6000;
const STACK_MS = 15000;
const RINGS_MOST = 3;       // reports that keep the ring (each is up to tens of MB); later ones keep the rest
export const RING_LINES = tracefs.LINES_KEPT; // a report keeps the whole ring, not its tail: 600000 lines were 1.2 s under load and lost the wait (quire#993, keyword: ring reach)

const text = (path) => { try { return readFileSync(path, 'utf8'); } catch (error) { return ''; } };

/** The user `sudo` ran for (SUDO_UID, SUDO_GID), or null when neither is set: the output then keeps the watchdog's owner (owner). */
export function ownerOf(env = process.env) {
  const { SUDO_UID: uid, SUDO_GID: gid } = env;
  if (uid === undefined && gid === undefined) return null;
  if (!/^\d+$/.test(uid ?? '') || !/^\d+$/.test(gid ?? '')) throw new Error(`SUDO_UID and SUDO_GID must both be numbers (got ${uid} and ${gid})`);
  return { uid: Number(uid), gid: Number(gid) };
}

/** Gives `path` and everything below it (not a link's target) to `owner`, where it is not so already (owner). */
export function ownTree(path, owner, failed = null, chown = chownSync) {
  if (!owner) return;
  try {
    const stat = lstatSync(path);
    if (stat.isSymbolicLink()) return;
    if (stat.uid !== owner.uid || stat.gid !== owner.gid) chown(path, owner.uid, owner.gid);
    if (stat.isDirectory()) for (const name of readdirSync(path)) ownTree(join(path, name), owner, failed, chown);
  } catch (error) {
    if (error.code === 'ENOENT') return; // a file the run removed meanwhile
    // owner: a failure is listed in `failed` when the caller gave one (the watchdog does, and goes on), else it is thrown
    if (!failed) throw error;
    failed.push({ path, code: error.code, message: String(error.message) });
  }
}

/** The topmost directory that mkdir makes for `dir` (its missing ancestors too), or null when `dir` exists (owner). */
function topMissing(dir) {
  let top = null;
  for (let ancestor = absolute(dir); !existsSync(ancestor); ancestor = dirname(ancestor)) top = ancestor;
  return top;
}

/** pid -> { ppid, comm, state, ticks, cmdline } for every process (`proc` is a directory laid out like /proc). */
export function processTable(proc = '/proc') {
  const table = new Map();
  let names = [];
  try { names = readdirSync(proc).filter((name) => /^\d+$/.test(name)); } catch (error) { return table; }
  for (const name of names) {
    const stat = text(`${proc}/${name}/stat`);
    const close = stat.lastIndexOf(')');
    if (close < 0) continue;
    const fields = stat.slice(close + 2).split(' ');
    table.set(Number(name), {
      ppid: Number(fields[1]), comm: stat.slice(stat.indexOf('(') + 1, close), state: fields[0], ticks: Number(fields[11]) + Number(fields[12]),
      cmdline: text(`${proc}/${name}/cmdline`).replace(/\0/g, ' ').trim(),
    });
  }
  return table;
}

/**
 * The CPU the main thread of `pid` has used (utime + stime, in ticks), or null when it cannot be read. The watchdog's question is about this
 * thread: a renderer whose other threads tick now and then (a compositor, a tracing thread: 1 tick in 3 s was measured on a frozen renderer
 * of Chrome 149) is still frozen, and a process-wide count would start the clock again at each of those ticks and never report it.
 */
export function mainThreadTicks(pid, proc = '/proc') {
  const stat = text(`${proc}/${pid}/task/${pid}/stat`);
  const close = stat.lastIndexOf(')');
  if (close < 0) return null;
  const fields = stat.slice(close + 2).split(' ');
  const ticks = Number(fields[11]) + Number(fields[12]);
  return Number.isFinite(ticks) ? ticks : null;
}

// A read of /proc that failed because the process exited: its directory is gone (ENOENT) or it went while read (ESRCH) (keyword: main thread sleeps)
export const exited = (error) => error.code === 'ENOENT' || error.code === 'ESRCH';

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

/** Whether `ticks` of CPU over `ms` is more than a thread that waits uses (WAIT_CPU_SECONDS a second). */
export function ranOverWait(ticks, ms) { return ticks / TICKS_PER_SECOND > WAIT_CPU_SECONDS * (ms / 1000); }

/**
 * The call the main thread of `pid` waits in: its syscall file, read again while it says `running`. V8's CPU profiler (the recorder's category) signals the thread
 * it samples, so a thread that waits is read `running` while it runs a handler, or waits for a CPU to run one on, for as long as the scheduler keeps it so. Two
 * events end the reading: the file names the call, or the thread ran a whole tick of CPU and began no sleep in it, which a handler never does: then the line is
 * `running` (keyword: flight recorder, quire#1427).
 */
export function waitedCall(pid, { proc = '/proc', read = text, ticks = (each) => mainThreadTicks(each, proc), sleeps = (each) => mainThreadSleeps(each, proc) } = {}) {
  const path = `${proc}/${pid}/task/${pid}/syscall`;
  // the sleeps are read first here and last below, so a sleep between the two reads of the ticks is always seen
  const begin = () => ({ sleeps: sleeps(pid), ticks: ticks(pid) });
  let from = begin();
  let line = read(path);
  while (line.trim() === 'running') {
    const used = ticks(pid);
    if (sleeps(pid) !== from.sleeps) from = begin();
    else if (used - from.ticks > 1) return line; // the count is in whole ticks, so one more can be any part of a tick
    line = read(path);
  }
  return line;
}

/** `root` and every process below it. */
export function tree(table, root) {
  const found = new Set([root]);
  let grew = true;
  while (grew) {
    grew = false;
    for (const [pid, entry] of table) if (!found.has(pid) && found.has(entry.ppid)) { found.add(pid); grew = true; }
  }
  return found;
}

/** Aggregate CPU steal in milliseconds since boot (/proc/stat, 8th value of the `cpu` line, in ticks of 10 ms). */
export function stealMs(proc = '/proc') {
  const line = text(`${proc}/stat`).split('\n').find((each) => each.startsWith('cpu '));
  return line ? Number(line.trim().split(/\s+/)[8] || 0) * 10 : 0;
}

const DISK_COUNTERS = ['reads', 'readsMerged', 'sectorsRead', 'readMs', 'writes', 'writesMerged', 'sectorsWritten', 'writeMs', 'inFlight', 'ioMs', 'weightedIoMs'];

/**
 * The state of the disk, read from `proc` (woken watchdog, quire#1585): the kilobytes that wait to be written (`Dirty`) and that are being written (`Writeback`)
 * of /proc/meminfo, and the counters of each device of /proc/diskstats, by the kernel's names for its fields. A source that cannot be read is the text `not available: why`.
 */
export function diskOf(proc = '/proc') {
  let memory;
  try {
    const lines = readFileSync(`${proc}/meminfo`, 'utf8');
    const kilobytes = (name) => Number(new RegExp(`^${name}:\\s+(\\d+) kB$`, 'm').exec(lines)[1]);
    memory = { dirtyKb: kilobytes('Dirty'), writebackKb: kilobytes('Writeback') };
  } catch (error) { memory = `not available: ${error.code || error.message}`; }
  let devices;
  try {
    devices = {};
    for (const line of readFileSync(`${proc}/diskstats`, 'utf8').trim().split('\n')) {
      const [, , name, ...values] = line.trim().split(/\s+/);
      devices[name] = Object.fromEntries(DISK_COUNTERS.map((counter, at) => [counter, Number(values[at])]));
    }
  } catch (error) { devices = `not available: ${error.code || error.message}`; }
  return { memory, devices };
}

/** The disk over a stall (both from `diskOf`): what waited to be written before and after it, and, for each device that worked, its counters' change (`inFlight` is the count after). */
export function diskDuring(before, after) {
  if (typeof before.devices === 'string' || typeof after.devices === 'string') return { memory: { before: before.memory, after: after.memory }, devices: typeof after.devices === 'string' ? after.devices : before.devices };
  const devices = {};
  for (const [name, now] of Object.entries(after.devices)) {
    const was = before.devices[name];
    if (!was) continue; // a device that came during the stall has no count before it
    const change = Object.fromEntries(DISK_COUNTERS.map((counter) => [counter, counter === 'inFlight' ? now.inFlight : now[counter] - was[counter]]));
    if (Object.values(change).some((value) => value !== 0)) devices[name] = change;
  }
  return { memory: { before: before.memory, after: after.memory }, devices };
}

/**
 * What the kernel accumulated, read from `proc` (quire#909, keyword: host-stall): the `total=` microseconds of `some` and `full` of
 * /proc/pressure/{memory,io,cpu} (PSI, kernel 4.20 or later with CONFIG_PSI; a kernel before 5.13 has no `full` line for cpu), and from
 * /proc/vmstat the swap-ins and -outs, the major faults and the direct reclaims (`allocstall_*`: a task that had to free memory itself
 * because the allocation found none). A source that cannot be read is the text `not available: why`, never an exception.
 */
export function activityOf(proc = '/proc') {
  const pressure = {};
  for (const resource of ['memory', 'io', 'cpu']) {
    try {
      const found = {};
      for (const line of readFileSync(`${proc}/pressure/${resource}`, 'utf8').trim().split('\n')) {
        const [kind, ...fields] = line.trim().split(/\s+/);
        const total = fields.find((field) => field.startsWith('total='));
        if (total && /^\d+$/.test(total.slice(6))) found[kind] = Number(total.slice(6));
      }
      if (found.some === undefined) throw new Error('no "some" line with total=');
      pressure[resource] = { some: found.some, full: found.full === undefined ? null : found.full };
    } catch (error) { pressure[resource] = `not available: ${error && error.code ? error.code : String(error && error.message || error)}`; }
  }
  let vmstat;
  try {
    vmstat = {};
    for (const line of readFileSync(`${proc}/vmstat`, 'utf8').split('\n')) {
      const [name, value] = line.trim().split(/\s+/);
      if (/^(pswpin|pswpout|pgmajfault|allocstall_.*)$/.test(name) && /^\d+$/.test(value)) vmstat[name] = Number(value);
    }
    if (vmstat.pgmajfault === undefined) throw new Error('no pgmajfault line');
  } catch (error) { vmstat = `not available: ${error && error.code ? error.code : String(error && error.message || error)}`; }
  return { steal: stealMs(proc), pressure, vmstat, disk: diskOf(proc) };
}

/** What `after` accumulated over `before` (both from `activityOf`): microseconds of pressure and the vmstat counters' change. */
export function activityDuring(before, after) {
  const pressureUs = {};
  for (const resource of ['memory', 'io', 'cpu']) {
    const was = before.pressure[resource];
    const now = after.pressure[resource];
    if (typeof was === 'string' || typeof now === 'string') pressureUs[resource] = typeof now === 'string' ? now : was;
    else pressureUs[resource] = { some: now.some - was.some, full: now.full === null || was.full === null ? null : now.full - was.full };
  }
  let vmstat;
  if (typeof before.vmstat === 'string' || typeof after.vmstat === 'string') vmstat = typeof after.vmstat === 'string' ? after.vmstat : before.vmstat;
  else vmstat = Object.fromEntries(Object.keys(after.vmstat).filter((name) => name in before.vmstat).map((name) => [name, after.vmstat[name] - before.vmstat[name]]));
  return { stealMsDuring: after.steal - before.steal, pressureDuringUs: pressureUs, vmstatDuring: vmstat, diskDuring: diskDuring(before.disk, after.disk) };
}

/** The sentence that goes with a stall: memory reclaim when the memory pressure (some) covers most of the gap, else what was and was not seen. */
export function stallReading(gapMs, during) {
  const memory = during.pressureDuringUs.memory;
  if (typeof memory === 'string') return `memory pressure ${memory}`;
  if (memoryReclaim(gapMs, memory.some)) return `memory reclaim: tasks were stalled on memory for ${Math.round(memory.some / 1000)} ms of the ${gapMs} ms gap`;
  return `memory pressure stalled tasks for ${Math.round(memory.some / 1000)} ms of the ${gapMs} ms gap, not most of it`;
}

const run = (command, args, ms) => new Promise((resolve) => {
  execFile(command, args, { timeout: ms, killSignal: 'SIGKILL', maxBuffer: 4 << 20, encoding: 'utf8' }, (error, stdout, stderr) => resolve({ ok: !error, stdout: stdout || '', stderr: stderr || '', error: error ? String(error.message).slice(0, 200) : undefined }));
});

export class Watchdog {
  constructor({ root, out, instance, proc = '/proc', sustainMs = SUSTAIN_MS, gapMs = GAP_MS, stacks = true, match = '--type=renderer\\b', ringDir = null, env = process.env, chown = chownSync, read = text, clock = () => performance.now() }) {
    // read: a file's text (a thread's syscall file is read with it, so a test can play what a sampled thread says read after read, keyword: flight recorder, quire#1427)
    // clock: the milliseconds the steps are timed on (woken watchdog, quire#1585)
    Object.assign(this, { root, out, instance, proc, sustainMs, gapMs, stacks, ringDir: ringDir || out, owner: ownerOf(env), chown, read, clock });
    this.steps = [];            // the synchronous steps since the last tick, with how long each held this process
    this.written = false;       // a file was written since own() last walked (owner)
    this.listed = '';           // the names in the output and the ring's directory at that walk
    this.walks = 0;
    this.ownFailures = [];      // the first 100 paths that could not be given to the owner (owner)
    this.failedPaths = new Set(); // every such path, so each is logged once
    this.match = new RegExp(match || '--type=renderer\\b');
    this.seen = new Map();      // pid -> { since, ticks, began } (began: the bound on the wait's entry in the ring's clock, ring reach)
    this.lastScan = null;       // the ring's clock at the start of the scan before this one (ring reach)
    this.reported = new Set();
    this.stalls = [];
    this.clockJumps = [];
    this.count = 0;
    this.rings = 0;
    this.scans = 0;
    this.lastTick = null;
    this.lastWall = null;
    this.lastActivity = activityOf(proc);   // read at every tick, so a stall is compared with the tick before it (quire#909)
    const top = topMissing(out);
    mkdirSync(out, { recursive: true });
    this.own(top || out);
  }

  /** Runs a synchronous step (of an async one, what runs before its first await) and keeps its name and how long it held this process: a stall names them (woken watchdog, quire#1585). */
  step(name, action) {
    const from = this.clock();
    try { return action(); } finally { this.steps.push({ step: name, ms: Math.round(this.clock() - from) }); }
  }

  /** Gives the output and the ring's lock and segments (their directory) to the invoking user, so no file this run leaves is root's alone (owner). */
  own(path) {
    if (this.owner) this.step('output owner', () => this.giveOver(path));
  }

  giveOver(path) {
    const listing = this.listing();
    // owner: the whole tree is walked only when a file was written or a name came or went (compared by content, not by time)
    if (path === undefined && !this.written && listing === this.listed) return;
    this.walks += 1;
    const failed = [];
    ownTree(path === undefined ? this.out : path, this.owner, failed, this.chown);
    if (this.ringDir !== this.out) ownTree(this.ringDir, this.owner, failed, this.chown);
    this.written = false;
    this.listed = this.listing();
    // owner: a chown that fails (EPERM) is the watchdog's log, never an exception out of tick, heartbeat or report
    this.noteFailures(failed);
  }

  /** Logs a path that failed to be given over the first time only, and keeps at most 100 of them (owner). */
  noteFailures(failed) {
    for (const each of failed) {
      if (this.failedPaths.has(each.path)) continue;
      this.failedPaths.add(each.path);
      if (this.ownFailures.length < 100) this.ownFailures.push(each);
      console.error(`[watchdog] could not give ${each.path} to ${this.owner.uid}:${this.owner.gid}: ${each.code || 'error'} ${each.message}`);
    }
  }

  /** The names in the output and in the ring's directory (owner). */
  listing() {
    const names = (dir) => { try { return readdirSync(dir).join('\0'); } catch (error) { return ''; } };
    return `${names(this.out)}\u0001${this.ringDir === this.out ? '' : names(this.ringDir)}`;
  }

  /**
   * Called every TICK_MS with the monotonic clock and the wall clock (milliseconds): a tick later than its time by more than gapMs
   * is a stall of the machine or of this process; a wall clock that moved differently from the monotonic one is a jump of the clock.
   */
  tick(now, wall = Date.now()) {
    const steps = this.steps.sort((a, b) => b.ms - a.ms); // of the time up to this tick, the longest first
    this.steps = [];
    const activity = this.step('activity read', () => activityOf(this.proc));
    if (this.lastTick !== null) {
      if (now - this.lastTick - TICK_MS > this.gapMs) {
        const during = activityDuring(this.lastActivity, activity);
        const gapMs = now - this.lastTick - TICK_MS;
        this.stalls.push({ at: new Date().toISOString(), gapMs, ...during, steps, reading: stallReading(gapMs, during) });
        if (this.stalls.length > 100) this.stalls.shift();
        try { this.step('stall write', () => writeFileSync(join(this.out, `host-stalls-${this.root}-${process.pid}.json`), JSON.stringify(this.stalls, null, 2))); this.written = true; } catch (error) { /* the output directory is gone */ }
        this.own();
      }
      const jump = (wall - this.lastWall) - (now - this.lastTick);
      if (Math.abs(jump) > CLOCK_JUMP_MS) {
        this.clockJumps.push({ at: new Date(wall).toISOString(), jumpMs: Math.round(jump) });
        try { this.step('clock jump write', () => writeFileSync(join(this.out, `clock-jumps-${this.root}-${process.pid}.json`), JSON.stringify(this.clockJumps, null, 2))); this.written = true; } catch (error) { /* the output directory is gone */ }
        this.own();
      }
    }
    this.lastTick = now;
    this.lastWall = wall;
    this.lastActivity = activity;
  }

  /** What the monitor reads: when this looked last, what the ring has taken, and what was seen. */
  heartbeat() {
    this.scans += 1;
    const ring = this.instance ? this.step('ring stats', () => tracefs.stats({ instance: this.instance })) : { unavailable: 'no ring' };
    const body = { at: Date.now(), pid: process.pid, scans: this.scans, ring, stalls: this.stalls.length, clockJumps: this.clockJumps.length, reports: this.count };
    // written whole or not at all: the monitor reads this file while it is written, and a half-written one must not look like a missing one
    try {
      const file = join(this.out, `heartbeat-${this.root}-${process.pid}.json`);
      this.step('heartbeat write', () => writeFileSync(`${file}.part`, JSON.stringify(body)));
      // owner: only the file written is given over here; the rename keeps its owner, and the listing check in own() sees a new name
      const failed = [];
      this.step('heartbeat owner', () => ownTree(`${file}.part`, this.owner, failed, this.chown));
      this.step('heartbeat rename', () => renameSync(`${file}.part`, file));
      this.own();
      this.noteFailures(failed);
    } catch (error) { /* the output directory is gone */ }
    return body;
  }

  /** One look at the tree; resolves with the reports it wrote (their file names). */
  scan(now) { return this.step('scan', () => this.look(now)); }

  async look(now) {
    const before = this.lastScan;
    this.lastScan = nowSeconds();
    const table = processTable(this.proc);
    const below = tree(table, this.root);
    const written = [];
    for (const pid of below) {
      const entry = table.get(pid);
      if (!entry || pid === process.pid || !this.match.test(entry.cmdline)) continue;
      const syscall = this.read(`${this.proc}/${pid}/task/${pid}/syscall`);
      // V8's CPU profiler signals the thread it samples, so a thread that waits is read `running` in its handler, for as long as the scheduler keeps it there: the
      // wait is kept, and the next read in it decides by the CPU used since, as for any tick (keyword: flight recorder, quire#1427)
      if (syscall.trim() === 'running') continue;
      const blocked = parseBlocked(syscall);
      if (!blocked || !blocked.untimed) { this.seen.delete(pid); continue; }
      const seen = this.seen.get(pid);
      const ticks = mainThreadTicks(pid, this.proc) ?? entry.ticks;
      // the wait was entered after the scan before this one (which did not see the thread in it, or saw it use CPU) and before this read of its syscall
      if (!seen || ranOverWait(ticks - seen.ticks, now - seen.since)) { this.seen.set(pid, { since: now, ticks, began: { notBefore: before, notAfter: nowSeconds() } }); continue; }
      if (now - seen.since >= this.sustainMs && !this.reported.has(pid)) {
        this.reported.add(pid);
        written.push(await this.report(pid, table, below, blocked, syscall, now - seen.since, seen.began));
      }
    }
    return written;
  }

  async report(pid, table, below, blocked, syscall, heldMs, waitBegan = { notBefore: null, notAfter: nowSeconds() }) {
    this.count += 1;
    const name = `watchdog-${this.root}-${process.pid}-${this.count}`;
    const threads = (() => {
      try {
        // the main thread's call is the scan's read of it, which found the wait (a read now may find it in a signal handler, quire#1427)
        return readdirSync(`${this.proc}/${pid}/task`).map((tid) => ({
          tid: Number(tid), comm: text(`${this.proc}/${pid}/task/${tid}/comm`).trim(), state: text(`${this.proc}/${pid}/task/${tid}/stat`).split(') ')[1]?.[0],
          wchan: text(`${this.proc}/${pid}/task/${tid}/wchan`).trim(), syscall: Number(tid) === pid ? syscall.trim() : this.read(`${this.proc}/${pid}/task/${tid}/syscall`).trim(), kernelStack: text(`${this.proc}/${pid}/task/${tid}/stack`).trim(),
        }));
      } catch (error) { return `unreadable: ${error.code}`; }
    })();
    const futex = parseFutexSyscall(syscall);
    const body = {
      heldMs, waitBegan,
      reason: `process ${pid}: the main thread has been in an untimed wait (${blocked.name}) with no CPU used for ${heldMs} ms (seen by the watchdog, outside the run)`,
      at: new Date().toISOString(), blocked,
      target: blocked.fd === null ? null : fdTarget(pid, blocked.fd, this.proc),
      peers: blocked.fd === null ? [] : fdPeers(pid, blocked.fd, this.proc),
      processes: [...below].map((each) => ({ pid: each, ...table.get(each) })), threads, hostStalls: this.stalls, clockJumps: this.clockJumps,
    };
    if (futex) body.futex = { ...futex, memory: tracefs.readmem({ pid, address: `0x${futex.address}`, length: 64 }) };
    if (this.instance && this.rings >= RINGS_MOST) {
      body.kernelRing = { unavailable: `the first ${RINGS_MOST} reports of a run keep the ring; this one is the process table, the threads and the word only` };
    } else if (this.instance) {
      this.rings += 1;
      const ring = join(this.out, `${name}-kernel.txt.gz`);
      // the snapshot is read from the live ring, which goes on recording (ring snapshot), under the ring lock; the lock, the segments and the ring's file
      // are owned too, whatever the snapshot does (finally)
      const snapshotBegan = Date.now();
      const kept = await this.step('ring snapshot', () => tracefs.snapshot({ instance: this.instance, out: ring, lines: RING_LINES, dir: this.ringDir })).finally(() => { this.written = true; this.own(); });
      body.kernelRing = kept;
      const analysisBegan = Date.now();
      if (kept.file && futex) body.futex.ring = await futexAnalysis(ring, { address: futex.address, tid: pid }).catch((error) => ({ error: String(error && error.message || error) }));
      body.timings = { snapshotMs: analysisBegan - snapshotBegan, analysisMs: Date.now() - analysisBegan }; // the cost of keeping the whole ring (ring reach)
    } else body.kernelRing = { unavailable: 'no ring was started' };
    // written now and again with the stacks, which take up to STACK_MS: what is known is not held back by them
    this.step('report write', () => writeFileSync(join(this.out, `${name}.json`), JSON.stringify(body, null, 2)));
    this.written = true;
    this.own();
    if (this.stacks) {
      const stacks = await run('eu-stack', ['-p', String(pid), '-m', '-n', '40'], STACK_MS);
      body.userSpaceStacks = /#\d+\s/.test(stacks.stdout) ? stacks.stdout.slice(0, 20000) : `not available: ${stacks.error || stacks.stderr.slice(0, 200) || 'no frames'}`;
    }
    this.step('report write', () => writeFileSync(join(this.out, `${name}.json`), JSON.stringify(body, null, 2)));
    this.written = true;
    this.own();
    console.error(`[watchdog] ${body.reason}: ${name}.json`);
    return `${name}.json`;
  }
}

// node flight-watchdog.js <root pid> <out dir> [<ring instance> [<sustain ms> [<match>]]]: until the root is gone
if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const [root, out, instance, sustain, match, marker] = [Number(process.argv[2]), process.argv[3], process.argv[4] || undefined, Number(process.argv[5]) || SUSTAIN_MS, process.argv[6] || undefined, process.argv[7] || undefined];
  const dog = new Watchdog({ root, out, instance, sustainMs: sustain, match, ringDir: marker });
  const origin = performance.now();
  const ticker = setInterval(() => dog.tick(performance.now() - origin, Date.now()), TICK_MS);
  // on a timer of its own: a report that takes seconds (the ring written, the stacks) must not look like a dead watchdog
  // a look at the tree comes before the first heartbeat, so a wait seen at the next scan is known to have begun after this look (ring reach, quire#993)
  await dog.scan(performance.now() - origin).catch((error) => console.error(`[watchdog] ${error && error.stack || error}`));
  dog.heartbeat();
  const beater = setInterval(() => dog.heartbeat(), SCAN_MS);
  let busy = false;
  const scanner = setInterval(async () => {
    if (busy) return;
    busy = true;
    try {
      if (!dog.step('process table', () => processTable()).has(root)) { clearInterval(ticker); clearInterval(scanner); clearInterval(beater); return; }
      await dog.scan(performance.now() - origin);
    } catch (error) { console.error(`[watchdog] ${error && error.stack || error}`); } finally { busy = false; }
  }, SCAN_MS);
  process.on('SIGTERM', () => process.exit(0));
}
