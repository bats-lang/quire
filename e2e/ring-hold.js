/**
 * The injection harness of quire#1445, run by hand against a checkout (`node e2e/ring-hold.js <repository root>`; the hold ends when standard input ends, so `<command that ends when the hold should> | node e2e/ring-hold.js <root>` holds as long as that command runs, and `</dev/null` holds not at all): a ring
 * capture is made behind the ring lock, which this process holds until the capture's snapshot process is waiting for it and then until its standard input ends, and the answer says
 * whether the snapshot was KILLED AT THE LIMIT of its root call or WAITED. It imports the recorder of the root it is given, so it runs the same code against main and
 * against the head: with the root limit shortened to 3 s in a scratch copy of each (the one number ROOT_MS) a hold of 6 s kills the snapshot on main and not at the head.
 * A stand-alone script (nothing here is a test): it ends when the capture's child closes.
 */
import { pathToFileURL } from 'node:url';
import { mkdirSync, mkdtempSync, readdirSync, readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { spawn } from 'node:child_process';

const root = resolve(process.argv[2] || '.');
const directory = join(mkdtempSync(join(tmpdir(), 'ring-hold-')), 'ring');
mkdirSync(directory);
const { withRingLockAsync } = await import(pathToFileURL(join(root, 'e2e/flight-tracefs.js')).href);
const script = `import(${JSON.stringify(pathToFileURL(join(root, 'e2e/flight-recorder.js')).href)}).then(async (recorder) => { const kept = await recorder.keepKernel(process.argv[1], { QUIRE_FLIGHT_INSTANCE: process.argv[2], QUIRE_FLIGHT_OUT: process.argv[3] }); process.stdout.write(JSON.stringify(kept) + '\\n'); });`;
const child = spawn(process.execPath, ['-e', script, join(directory, 'out.txt.gz'), join(directory, 'no-instance'), directory], { env: { ...process.env, QUIRE_FLIGHT_VIA_SUDO: '1' }, stdio: ['ignore', 'pipe', 'inherit'] });
let said = '';
child.stdout.on('data', (piece) => { said += piece; });
const closed = new Promise((done) => { child.on('close', done); });
// the snapshot's process, in the lock's wait while this script holds it: its arguments are the snapshot's JSON, which names the directory
const waiting = () => readdirSync('/proc').some((entry) => {
  if (!/^\d+$/.test(entry) || Number(entry) === process.pid || Number(entry) === child.pid) return false;
  try { const line = readFileSync(`/proc/${entry}/cmdline`, 'utf8'); return line.includes('snapshot') && line.includes(directory); } catch (gone) { return false; }
});
const held = withRingLockAsync(directory, async () => {
  while (!waiting()) await new Promise((next) => setImmediate(next));
  await new Promise((done) => { process.stdin.on('end', done); process.stdin.resume(); });
});
await Promise.all([held, closed]);
const kept = JSON.parse(said.trim().split('\n').pop());
console.log(/no answer|killed after its limit/.test(String(kept.error)) ? `KILLED AT THE LIMIT: ${String(kept.error).slice(0, 90)}` : `WAITED: ${String(kept.error).slice(0, 90)}`);
