/**
 * The app's browser under AddressSanitizer (#575): the class "memory corruption in Chromium" is seen by running a
 * sanitizer build, which names the bad access where a release build hangs or dies later. check.yml's sanitizer step
 * (the e2e group reading-tools) downloads Chromium's public ASan build, points QUIRE_BROWSER_EXECUTABLE at it and
 * QUIRE_SANITIZER_LOGS at a directory, and runs this spec; any report in that directory fails the step, with the report.
 * The induced half (a sanitizer's report reaching the artifact) is in evidence.spec.js and always runs. Keyword: sanitizer.
 */

import { mkdirSync, readdirSync } from 'node:fs';
import { chromium } from '@playwright/test';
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
// sandbox still reaches log_path (the sandbox limits what the process may open): its outcome is recorded, whichever it is.
// The renderer's memory is bounded where the sanitizer ends it (quire#1358, keyword: exhaust bound): Chromium's ExhaustMemory asks
// malloc(0x10000000) in a loop, and unbounded it took the runner's memory until the kernel refused an mmap (errno 12), which with
// three projects at once (pwa#368's workers) took the runner down. ASan refuses the first 256 MiB request over max_allocation_size_mb
// (Chromium leaves allocator_may_return_null off) with an allocation-size-too-big report, before the renderer holds any of it;
// symbolize=0, since that report has a stack and a symbolizer reads the 4 GB binary once for each renderer.
const EXHAUST_REQUEST = '0x10000000';
const EXHAUST_BOUND_MB = 128;
const boundReport = new RegExp(`ERROR: AddressSanitizer: requested allocation size ${EXHAUST_REQUEST} .*exceeds maximum supported size of 0x${(EXHAUST_BOUND_MB * 1024 * 1024).toString(16)}\\b`);

/** What a report that is not the bound's refusal says, with the next step; null when every report is that refusal. */
function exhaustBoundFailure(summaries, directory) {
  const others = summaries.filter((summary) => !boundReport.test(summary));
  if (others.length === 0) return null;
  return `${others.length} of ${summaries.length} report(s) in ${directory} are not ASan refusing memory-exhaust's ${EXHAUST_REQUEST}-byte malloc over max_allocation_size_mb=${EXHAUST_BOUND_MB}: `
    + `${others.join(' | ')}; next step: an errno 12 report means the bound was not applied and the renderer took the machine's memory (check the launch's ASAN_OPTIONS), any other means a smaller allocation reached the bound (read the report's stack)`;
}

// Runs in every project, no ASan build needed: the reports main's unbounded exhaust left (run 47715930529, the artifact
// e2e-screenshots-reading-tools) fail the check, and the refusal the bound gives passes it.
test('the exhaust check refuses a report of the machine\'s memory and takes only the bound\'s refusal', () => {
  const machine = [
    'ERROR: AddressSanitizer: out of memory: failed to allocate 0x1a0000 (1703936) bytes of InternalMmapVector (error code: 12)',
    'ERROR: AddressSanitizer failed to allocate 0x1fff000 (33550336) bytes at address 0x0b3d56064000 (errno: 12)',
  ];
  const bound = 'ERROR: AddressSanitizer: requested allocation size 0x10000000 (0x10001000 after adjustments for alignment, red zones etc.) exceeds maximum supported size of 0x8000000 (thread T0)';
  const smaller = 'ERROR: AddressSanitizer: requested allocation size 0x9000000 (0x9001000 after adjustments for alignment, red zones etc.) exceeds maximum supported size of 0x8000000 (thread T0)';
  expect(exhaustBoundFailure(machine, 'reports')).toContain('2 of 2 report(s) in reports are not ASan refusing');
  expect(exhaustBoundFailure(machine, 'reports')).toContain('next step: an errno 12 report means the bound was not applied');
  expect(exhaustBoundFailure([bound, smaller], 'reports')).toContain('1 of 2 report(s)');
  expect(exhaustBoundFailure([bound], 'reports')).toBeNull();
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
      page.goto('chrome://memory-exhaust').catch(() => {});
      await expect.poll(() => readdirSync(directory).filter((name) => name.startsWith('asan')).length, { timeout: 120000, message: `a report in ${directory}` }).toBeGreaterThan(0);
      const summaries = sanitizerReports(directory).map((each) => each.summary);
      expect(summaries.length).toBeGreaterThan(0);
      expect(exhaustBoundFailure(summaries, directory)).toBeNull();
      testInfo.annotations.push({ type: 'sandbox', description: `${sandboxed ? 'sandboxed' : 'no sandbox'}: the report reached log_path: ${summaries[0]}` });
      console.error(`[sanitizer] ${sandboxed ? 'sandboxed' : 'no sandbox'}: the report reached log_path: ${summaries[0]}`);
    } finally { await browser.close().catch(() => {}); }
  });
}
