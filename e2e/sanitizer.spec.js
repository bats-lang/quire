/**
 * The app's browser under AddressSanitizer (#575): the class "memory corruption in Chromium" is seen by running a
 * sanitizer build, which names the bad access where a release build hangs or dies later. check.yml's sanitizer step
 * (the e2e group reading-tools) downloads Chromium's public ASan build, points QUIRE_BROWSER_EXECUTABLE at it and
 * QUIRE_SANITIZER_LOGS at a directory, and runs this spec; any report in that directory fails the step, with the report.
 * The induced half (a sanitizer's report reaching the artifact) is in evidence.spec.js and always runs. Keyword: sanitizer.
 */

import { mkdirSync, readdirSync } from 'node:fs';
import { chromium, errors } from '@playwright/test';
import { test, expect } from './fixtures.js';
import { sanitizerReports } from './evidence.js';

// only the sanitizer step runs this spec on the sanitizer build; elsewhere the project's browser is the release one
const required = !!process.env.QUIRE_REQUIRE_SANITIZER;

test('the app opens and answers under AddressSanitizer, and the sanitizer reports nothing', async ({ page, browser }) => {
  test.skip(!required && !process.env.QUIRE_BROWSER_EXECUTABLE, 'run by check.yml\'s sanitizer step, with the ASan Chromium (QUIRE_REQUIRE_SANITIZER=1)');
  expect(process.env.QUIRE_SANITIZER_LOGS, 'the step names where the reports go').toBeTruthy();
  await page.goto('/');
  await expect(page.locator('#library-title')).toBeVisible({ timeout: 60000 });
  expect(await page.evaluate(() => 1 + 1)).toBe(2);
  // an ASan build says so in its launch line: a release browser would make this run prove nothing
  expect(process.env.QUIRE_BROWSER_EXECUTABLE, 'the browser is the sanitizer build').toMatch(/ASAN|asan/);
  expect(browser.version()).toBeTruthy();
  const found = sanitizerReports();
  expect(found.map((each) => each.summary), `reports in ${process.env.QUIRE_SANITIZER_LOGS}: ${readdirSync(process.env.QUIRE_SANITIZER_LOGS)}`).toEqual([]);
});

// The report path itself (#575): a renderer the sanitizer ends must leave its report in log_path, or "no report" proves nothing.
// chrome://memory-exhaust makes a renderer allocate until the sanitizer ends it. Each launch has a directory of its own, so these
// deliberate reports are not the first test's. The sandboxed launch is the question whether a sanitized renderer under Chromium's
// sandbox still reaches log_path (the sandbox limits what the process may open).
// The renderer's memory is bounded where the sanitizer ends it (quire#1358, keyword: exhaust bound): Chromium's ExhaustMemory asks
// malloc(0x10000000) in a loop; unbounded, each 256 MiB mapping costs the kernel memory until the process reaches vm.max_map_count
// (262144 on the runner image) and an mmap fails with errno 12, measured at 4.5 GB of the machine per launch, so three projects at
// once (pwa#368's workers) took the 16 GB runner down. ASan refuses the first 256 MiB request over max_allocation_size_mb (Chromium
// leaves allocator_may_return_null off) with an allocation-size-too-big report, before the renderer holds any of it; symbolize=0,
// since that report has a stack and a symbolizer reads the 4 GB binary once for each renderer. The test waits for the renderer's
// crash, after which its report is written; no report is a failure for both launches.
const EXHAUST_REQUEST = '0x10000000';
const EXHAUST_BOUND_MB = 128;
const EXHAUST_CRASH_MS = 120000; // the bound ends the renderer at its first malloc: 2.0 to 2.7 s on CI (run 48048129035)
const boundReport = new RegExp(`ERROR: AddressSanitizer: requested allocation size ${EXHAUST_REQUEST} .*exceeds maximum supported size of 0x${(EXHAUST_BOUND_MB * 1024 * 1024).toString(16)}\\b`);

/**
 * What a launch's end means: whether its renderer crashed within EXHAUST_CRASH_MS and the reports in log_path then; `failure`
 * (with its next step) when it is not what the bound gives, else null, and `note`, the outcome recorded on the test.
 */
function exhaustOutcome(sandboxed, crashed, summaries, directory) {
  const launch = sandboxed ? 'sandboxed' : 'no sandbox';
  if (!crashed) {
    return { note: `${launch}: the renderer did not end`, failure: `the renderer did not crash within ${EXHAUST_CRASH_MS / 1000} s of chrome://memory-exhaust; next step: check that ASAN_OPTIONS reached the renderer with max_allocation_size_mb=${EXHAUST_BOUND_MB} (the bound ends it at its first ${EXHAUST_REQUEST}-byte malloc), and read ${directory} for a report` };
  }
  const others = summaries.filter((summary) => !boundReport.test(summary));
  if (others.length > 0) {
    return { note: `${launch}: ${others.length} report(s) not the bound's`, failure: `${others.length} of ${summaries.length} report(s) in ${directory} are not ASan refusing memory-exhaust's ${EXHAUST_REQUEST}-byte malloc over max_allocation_size_mb=${EXHAUST_BOUND_MB}: `
      + `${others.join(' | ')}; next step: an errno 12 report means the bound was not applied and the renderer took the machine's memory (check the launch's ASAN_OPTIONS), any other means a smaller allocation reached the bound (read the report's stack)` };
  }
  if (summaries.length > 0) return { note: `${launch}: the report reached log_path: ${summaries[0]}`, failure: null };
  return { note: `${launch}: no report`, failure: `the renderer was ended and no report reached ${directory}; next step: run the launch with DEBUG=pw:browser and read the renderer's stderr for ASan's "Can't open file" or its report` };
}

// Runs in every project, no ASan build needed: each outcome of the check. The reports main's unbounded exhaust left (run 47715930529,
// the artifact e2e-screenshots-reading-tools) fail it; the bound's refusal is the text this build writes (thread "T0 (chrome)").
test('the exhaust check refuses a report of the machine\'s memory and takes only the bound\'s refusal', () => {
  const machine = [
    'ERROR: AddressSanitizer: out of memory: failed to allocate 0x1a0000 (1703936) bytes of InternalMmapVector (error code: 12)',
    'ERROR: AddressSanitizer failed to allocate 0x1fff000 (33550336) bytes at address 0x0b3d56064000 (errno: 12)',
  ];
  const bound = 'ERROR: AddressSanitizer: requested allocation size 0x10000000 (0x10001000 after adjustments for alignment, red zones etc.) exceeds maximum supported size of 0x8000000 (thread T0 (chrome))';
  const smaller = 'ERROR: AddressSanitizer: requested allocation size 0x9000000 (0x9001000 after adjustments for alignment, red zones etc.) exceeds maximum supported size of 0x8000000 (thread T0 (chrome))';
  for (const sandboxed of [false, true]) {
    expect(exhaustOutcome(sandboxed, true, machine, 'reports').failure).toContain('2 of 2 report(s) in reports are not ASan refusing');
    expect(exhaustOutcome(sandboxed, true, machine, 'reports').failure).toContain('next step: an errno 12 report means the bound was not applied');
    expect(exhaustOutcome(sandboxed, true, [bound, smaller], 'reports').failure).toContain('1 of 2 report(s)');
    expect(exhaustOutcome(sandboxed, true, [bound], 'reports')).toEqual({ note: `${sandboxed ? 'sandboxed' : 'no sandbox'}: the report reached log_path: ${bound}`, failure: null });
  }
  for (const sandboxed of [false, true]) {
    expect(exhaustOutcome(sandboxed, true, [], 'reports').failure).toContain('no report reached reports; next step:');
    expect(exhaustOutcome(sandboxed, false, [], 'reports').failure).toContain('did not crash within 120 s of chrome://memory-exhaust; next step: check that ASAN_OPTIONS reached the renderer with max_allocation_size_mb=128');
  }
});

for (const sandboxed of [false, true]) {
  test(`a renderer ended by the sanitizer leaves its report in log_path (${sandboxed ? 'sandboxed' : 'no sandbox'})`, async ({}, testInfo) => {
    test.skip(!required, 'run by check.yml\'s sanitizer step, with the ASan Chromium (QUIRE_REQUIRE_SANITIZER=1)');
    test.setTimeout(240000);
    const directory = testInfo.outputPath('asan-reports');
    mkdirSync(directory, { recursive: true });
    let browser;
    try {
      browser = await chromium.launch({
        executablePath: process.env.QUIRE_BROWSER_EXECUTABLE, chromiumSandbox: sandboxed, timeout: 60000,
        env: { ...process.env, ASAN_OPTIONS: `log_path=${directory}/asan:detect_leaks=0:symbolize=0:max_allocation_size_mb=${EXHAUST_BOUND_MB}` },
      });
    } catch (error) {
      const why = String(error && error.message || error).split('\n')[0].slice(0, 300);
      testInfo.annotations.push({ type: 'sandbox', description: `the sanitizer build did not start ${sandboxed ? 'sandboxed' : 'without the sandbox'}: ${why}` });
      console.error(`[sanitizer] ${sandboxed ? 'sandboxed' : 'no sandbox'}: the browser did not start: ${why}`);
      expect(sandboxed, 'the browser must start without the sandbox').toBe(true);
      return;
    }
    try {
      const page = await (await browser.newContext()).newPage();
      const crash = page.waitForEvent('crash', { timeout: EXHAUST_CRASH_MS }).then(() => true, (error) => {
        if (error instanceof errors.TimeoutError) return false;
        throw error;
      });
      page.goto('chrome://memory-exhaust').catch(() => {});
      const crashed = await crash;
      const outcome = exhaustOutcome(sandboxed, crashed, sanitizerReports(directory).map((each) => each.summary), directory);
      testInfo.annotations.push({ type: 'sandbox', description: outcome.note });
      console.error(`[sanitizer] ${outcome.note}`);
      expect(outcome.failure).toBeNull();
    } finally { await browser.close().catch(() => {}); }
  });
}
