/**
 * A Playwright reporter, in the runner process (#575): the net under the net. A test that did not end as expected and left no
 * kernel ring in its attachments (the worker died, the browser failed to launch before the stall watch existed, a fixture threw) has
 * the ring written here, by the runner, which no worker's death can take. Named in the report as `runner-evidence-<pid>.json`;
 * `tools/evidence-check` (bats) reads it. If even that fails the reporter fails the run with `EVIDENCE MISSING`. Keyword: runner evidence.
 * Used as `--reporter=list,html,json,./e2e/evidence-reporter.js` (check.yml).
 */

import { existsSync, mkdirSync, readFileSync, statSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { keepKernel, track, wanted } from './flight-recorder.js';

const ANSI = /\u001b\[[0-9;]*m/g;
const RED_ERROR_MAX = 700;

/** The machine's load and CPU, IO and memory pressure now (keyword: red line). */
export function machineNow(read = (file) => { try { return readFileSync(file, 'utf8'); } catch (unreadable) { return ''; } }) {
  const some = (resource) => { const found = /^some avg10=([\d.]+) avg60=([\d.]+)/m.exec(read(`/proc/pressure/${resource}`)); return found ? `${resource} some avg10=${found[1]} avg60=${found[2]}` : `${resource} none`; };
  return `load ${read('/proc/loadavg').trim().split(' ').slice(0, 3).join(' ') || 'unknown'}, pressure ${['cpu', 'io', 'memory'].map(some).join(', ')}`;
}

/** The line a red test prints in the job log (quire#1445, keyword: red line): the test, how it ended, where, the assertion's own words and the machine's pressure when it ended. */
export function redLine(title, status, error, machine, step = null) {
  const words = String((error && error.message) || 'no error was reported').replace(ANSI, '').trim().slice(0, RED_ERROR_MAX).replace(/\s*\n\s*/g, ' | ');
  const at = error && error.location ? ` at ${error.location.file.split('/').slice(-2).join('/')}:${error.location.line}` : '';
  return `[red] ${status}: ${title}${at}: ${words}${step ? ` (in the step: ${String(step).replace(ANSI, '').slice(0, 300)})` : ''}; machine: ${machine}`;
}

const HOLDS = (attachment) => attachment.name === 'flight-kernel' && attachment.path && existsSync(attachment.path) && statSync(attachment.path).size > 0;

export default class EvidenceReporter {
  constructor() {
    this.directory = process.env.QUIRE_RUNNER_EVIDENCE || join(process.cwd(), 'test-results', 'runner-evidence');
    this.work = Promise.resolve();
    this.records = [];
    this.count = 0;
    this.steps = new Map();
  }

  printsToStdio() { return false; }

  // the step that was running when a test ended in an error is the first to end with one (the deepest ends first): a test that runs out of its budget says nothing else
  onStepEnd(test, result, step) { if (step.error && !this.steps.has(result)) this.steps.set(result, step.title); }

  onTestEnd(test, result) {
    if (['passed', 'skipped'].includes(result.status) || result.status === test.expectedStatus) return;
    console.error(redLine(test.titlePath().slice(2).join(' > '), result.status, result.error, machineNow(), this.steps.get(result)));
    if (!wanted()) return;
    if (result.attachments.some(HOLDS)) { this.records.push({ test: test.titlePath().join(' > '), status: result.status, source: 'the worker' }); return; }
    // the worker left nothing: the runner writes the ring now, one at a time (each takes seconds and the ring is shared)
    this.count += 1;
    const number = this.count;
    this.work = track(this.work.then(async () => {
      mkdirSync(this.directory, { recursive: true });
      const file = join(this.directory, `runner-flight-${process.pid}-${number}-kernel.txt.gz`);
      const kept = await keepKernel(file, process.env);
      this.records.push({ test: test.titlePath().join(' > '), status: result.status, source: 'the runner', file: kept.file || null, reach: kept.reach || null, problem: kept.file ? (kept.reach && !kept.reach.reaches ? `does not reach the red: ${kept.reach.why}` : null) : (kept.unavailable || kept.error || 'not written'), error: result.error ? String(result.error.message).split('\n')[0].slice(0, 200) : null });
    }));
  }

  async onEnd() {
    await this.work;
    const failed = this.records.filter((record) => record.source === 'the runner' && record.problem);
    if (this.records.length) {
      mkdirSync(this.directory, { recursive: true });
      writeFileSync(join(this.directory, `runner-evidence-${process.pid}.json`), JSON.stringify(this.records, null, 2));
    }
    for (const record of failed) console.error(`::error title=EVIDENCE MISSING::EVIDENCE MISSING: kernel ring of "${record.test}" (${record.problem})`);
    if (failed.length) return { status: 'failed' };
    return undefined;
  }
}
