---
paths:
  - e2e/**
  - playwright.config.js
---

# The e2e suite

## Projects and groups

Each group runs every project of `playwright.config.js`: `desktop` and
`mobile-portrait` every spec, `narrow` (320 px, WCAG's reflow width),
`mobile-landscape`, `tablet` and `wide` the specs their `testMatch` names, and
`android` every spec (#295): a Pixel-class phone, its bars as the safe area's
insets, and the app's Capacitor played in the page (`androidApp` in
`e2e/fixtures.js`), so bridge takes its Android branch. `scripts/ci-groups.py`
fails the run when the `android` project is missing or narrowed (a testMatch,
testIgnore or grep in it or over the configuration, or a --project or --grep on
CI's run); a spec that cannot apply on Android skips itself, saying why
(`test.skip`). `mobile-landscape` also runs `e2e/touch-selection.spec.js` whole (#1029, #1033). The font
scale (`scaledBy`, `e2e/font-scale.js`) is `text-size-adjust`, which takes effect in a mobile
viewport only, so a case at a scale runs in the `android` project (or sets `isMobile`).
`e2e/icons.spec.js` draws every icon character on a canvas, so
it does not hang on the machine's fonts.

## No flaky waits

* **Time-measuring tests are `@serial`** (the describes of `pathological.spec.js`
  and `page-turn.spec.js` with a budget): `gen-pwa test` runs them alone on one
  worker, then the rest on half the cores (#499). They stay the `perf` group
  alone and no spec that loads the machine joins it (`stall-capture.spec.js`
  spins a page on purpose), since the serial part would lengthen any group it
  joined. A budget keeps headroom over what a loaded runner has given, and
  still fails a turn that costs twice as much; a flaky budget is not relaxed
  until it catches nothing.
* **A bar's control is clicked with `clickControl`**, which shows the bars and
  clicks together until the click lands (a turn or a jump takes the bars down; no timer does, #560).
* **Every raw pointer event goes through `rawMouse` (`e2e/helpers.js`)**, which
  calls `releaseClick` first before a click, double click or move made with no
  button held (quire#630: a timed-out locator click can leave Playwright's
  interceptor, which swallows the next raw event). `refuseRawMouse`
  (`e2e/fixtures.js`) replaces each test page's own `mouse` with an object
  whose methods throw, so a raw call fails the test however it is written;
  pages a spec makes itself are not guarded. `releaseClick` is a trial hover
  that moves the pointer to the viewport's centre, so never call it between a
  move and the press, wheel or release that depend on the pointer's place.
  The static check `lint_raw_mouse` (`tests/static/guidelines.py`, the `checkers` group, quire#1084) refuses, before the e2e job does, a use of `.mouse` in `e2e/` (any receiver, `?.`, spaces or a line break before the dot, `['mouse']`, `{ mouse } =`) in a `.js .mjs .cjs .jsx .ts .mts .cts .tsx` file outside the exact paths `e2e/helpers.js`, `e2e/fixtures.js` and `e2e/raw-mouse.spec.js`. A clean run is not proof that no raw call is left: a mouse reached through a name the text does not show (`page['mou' + 'se']`) is caught only by the run-time guard in CI's e2e job. Limits of the reader: a regular expression literal holding a quote and code inside a template literal's `${}` are read as strings.
* **The fake clock** (#657: the back button's 10 s, a toast's 2 s, the Nextcloud
  poll; the rule that a test never waits in real time for a moment of the app's own
  is pitboss's `engineering.md`). A test
  installs the fake clock before the page opens (`page.clock.install()`) and
  runs it to the moment: `expectMoment` (`e2e/helpers.js`) asserts the thing is
  there 1.5 s before the moment's end and gone 1.5 s after, `runUntil` runs the
  clock on in steps until an answer that comes in real time has come, and
  `settled` and `rested` (`e2e/relaunch.js`) do it for the relaunch and
  stability specs. Real time stays for the `@serial` budgets, the stall watch,
  media playback and anything that waits for a font or the network.
* Playwright 1.58 or later is required (the fake clock; the reason and the check are pwa's:
  `gen-pwa test` and its `e2e-setup` action, bats-lang/pwa's CLAUDE.md). That floor is the
  fake clock's and stays 1.58 (`playwright-minimum`); the version quire is pinned to is
  **1.61.0** (#599), the oldest with the headless shell of Chromium 149.0.7827.55 (revision
  1228), which has upstream's fix of the launch crash (a `setenv` of `FC_FONTATIONS` racing a
  `getenv` on another thread, fixed in 149.0.7798.0, commit 970a6d5; 1.58.2 to 1.60.0 ship 145,
  147 and 148, which still have it). A machine whose Chromium is older than the one the pin
  expects points `PLAYWRIGHT_BROWSERS_PATH` at a directory whose
  `chromium_headless_shell-1228/chrome-headless-shell-linux64/chrome-headless-shell` links to
  the installed `headless_shell`; it does not downgrade Playwright.

## Quarantine and race fixes (#976, keywords: quarantine, race-fix, fixed-wait)

Nine reds from three known-bad tests (the gdb teardown, the ring lock, Escape after a click)
each blocked an unrelated PR while their p0 tickets were open. Three rules:

* **A test failure that gets a p0 ticket is quarantined in the commit that files the ticket**
  (or the fix worker's first commit): the test becomes `test.fixme('#N what fails', ...)`, or
  `test.fixme(true, '#N ...')` as the first line of its body, with no condition but `true`, so it
  holds on every project (desktop, mobile-portrait and the rest of `playwright.config.js`).
  `tests/static/e2e_waits.py` refuses a `.fixme(` that names no ticket or holds a project
  condition. The ticket's close requires the mark's removal: the fix PR deletes the mark, and
  `guidelines.py --pr-body` (the guidelines-lint workflow reads the PR's files) refuses a body that says
  `Fixes #N` while a mark citing #N is left. The fix PR's body has a line `Quarantine: ...` listing
  each quarantined test (spec, test title, ticket) and saying the mark is removed in the PR.
  A brief, a body or a review that names a failing test and lacks its `Quarantine:` line
  (`Quarantine check:` in a review) is refused.
* **A fix for a race merges only when its PR body (1) names the root cause from the captured
  evidence of a failing run (log, trace, probes), and the event the test now waits for; (2) shows
  an injection that forces the losing order, such as a delay at the racing step, under which the
  old code fails and the fix passes; (3) cites one CI run of the spec on every project. No test
  is repeated to count failures.** A race is any test whose failure depends on the runner's speed,
  a fixed wait or an order of events. The body has a line `Race: ...` and the
  three items as lines of their own: `Root cause: ...`, `Injection: ...` and `CI run: <URL>` (the
  URL is of one run, `https://github.com/<owner>/<repo>/actions/runs/N`, of the check that ran the
  spec on every project); the injection's raw output is in Evidence. `guidelines.py` refuses a
  body that names a race and lacks the `Race:` line or any of the three, and a brief or a review
  that names a race and lacks its `Race:` (`Race check:`) line.
* **No fixed wait for a step whose duration depends on the runner** (`45 s for gdb`). A wait is for
  an event (the capture's native step ended), with a limit that is the test's budget, not its
  expectation. `e2e_waits.py` refuses `waitForTimeout` and a sleep (`setTimeout(resolve, ms)`)
  in `e2e/`, and `tests/static/e2e_waits_allowed.tsv` is empty (#985 migrated the 126 that existed
  when the lint was added; the count of a line stays exact, so a new wait fails). A zero delay
  (`setTimeout(spin, 0)`) is a yield, not a wait. A helper that wraps a sleep
  (`const wait = (t) => new Promise((r) => setTimeout(r, t))`) is counted where it is defined.
  What replaced them (keyword: event-wait), the kinds:
  * **A frame** (`framesPassed`), **fonts** (`fontsReady`), **the app's own short timers**
    (`e2e/quiet.js`: `timersDrained` waits until none is due in under a second, kept from the first
    moment of a page by an init script; under a fake clock the clock is run over the span of the
    longest chain, `_settle`'s 12 x 250 ms), **requests** (`requestsDone`), **IndexedDB writes**
    (`writesDone`), a poll of the DOM or of a stored value, and `fs.watch` for a file
    (`e2e/changed.js`).
  * **A gesture's speed is an input, not a wait**: pointer events carry an explicit `timeStamp`
    (bridge reads `e.timeStamp`), so a swipe is slow or quick by what the event says, not by when
    Node sent it.
  * **A command that is not answered while a long press is decided** (`fingerOn`): the page is
    asked, with a listener installed first (`expectEvent`, `arrived`), when the press and the
    release reached it.
  * **A window or a cadence is the instrument's own duration** (keyword: window): the renderers'
    CPU read over `CPU_WINDOW_MS`, the probe that asks
    every `PROBE_EVERY_MS` (`lasting`, defined once in `e2e/preflight.js`). The time is what is measured, so no event
    can stand for it. The lint sees the helper's braced timer (`() => { resolve(); }`), allows its one
    definition and prints every call as `span: file:line: lasting(...)`: a new call shows in the
    output, and a second definition is refused (a timer whose handle is kept and cleared within 15 lines,
    `limit = setTimeout(` ... `clearTimeout(limit)`, is a limit; `nap = setTimeout(r, 5000)` with no clear is a sleep).
  * **A clock handed in** where a test needs time to have passed: `keepKernel(out, env, false,
    clock)` takes the time the red is taken at, so a ring left paused is shown to be old by a
    clock three seconds later, not by sleeping three seconds.
  * **The pause between two tries of a poll that has a limit** (keyword: poll-interval):
    `withRingLockAsync` in `e2e/flight-tracefs.js` tries the ring lock and pauses 2 ms
    (`sleep` of `node:timers/promises`) until the lock is taken or `LOCK_MOST_MS` passes, as
    `withRingLock` pauses with `nap(2)`. The wait is for the lock, an event, with the limit of its
    budget; the 2 ms is how often it is looked at, never how long a step takes.
  * **A nested run says when** (`e2e/nested/*.case.js`): `QUIRE_NESTED_GO` makes a case wait for
    the file `go` in its directory (`fileAppears`), which the run that holds it makes after it has
    acted; a hung case waits for the request to reach its server.

## A worker's machine matches CI (#713)

What CI has, and the one command each takes here (the rule that a missing tool is
never a reason to skip a spec is pitboss's `rules.md`, "Briefs and workers"):

* **Speech voices: CI has none, and neither does a worker's machine, and the
  Read aloud tab is built either way.** #713 started from the belief that the
  tab is built only where Chromium reports voices. It is not: `aloud_offer`
  and `reader.bats` show it when `speech_available()` is true, which is
  bridge's `speechSynthesis && SpeechSynthesisUtterance` exist
  (`batsJsSpeechAvailable`), not `getVoices().length`; Chromium 149's headless
  shell has both objects with an empty voice list, here and on CI. Checked:
  the Ubuntu 24.04 runner image lists no speech-dispatcher, espeak or
  festival; CI's failing log of #705 (job 117771445057) shows the tab built
  and walked; `e2e/font-scale.spec.js` without its `voicesPlayed` stub
  passes here (android project, 7 of 7, Playwright 1.61.0, Chromium 149),
  its walk clicking the Read aloud tab. That failure was the CSS (`.ssel` capped
  at 12em, fixed in 8cb9f58), not the machine. `voicesPlayed` stays so the
  walk also has options in the Voice select. A spec that needs voices stubs
  them (`speechSynthesis` is defined by `addInitScript`, as `reader.spec.js`
  and others do): CI has no voices to count on. For a look at real ones,
  `apt-get install speech-dispatcher espeak-ng` and launch Chromium with
  `--enable-speech-dispatcher` (without the flag the headless shell asks
  speech-dispatcher for nothing, daemon or no daemon; with it, and espeak-ng's
  modules, `getVoices()` lists some 13,000 espeak variants): that is not what
  CI runs, so no spec is to depend on it.
* **epubcheck 5.2.1, by hand** (no spec runs it; #733): a book suspected of being
  invalid is written out and checked with the jar. Needs `java`. Fetch and
  verify the pinned archive (its SHA-256 is the one in `check.yml`'s history):
  `curl -fsSL -o /tmp/epubcheck.zip https://github.com/w3c/epubcheck/releases/download/v5.2.1/epubcheck-5.2.1.zip && echo "0532f6291faa2bb729dd253f958868a2a57dbd2c32f881a97c7c980c5940309e  /tmp/epubcheck.zip" | sha256sum -c - && unzip -q /tmp/epubcheck.zip -d ~`.
  Write the book out from the repository root, e.g. `tocLevelBooks.fourLevels`
  (any entry of an `e2e/*-books.js` registry): `node --input-type=module -e "import { writeFileSync } from 'node:fs'; import { createEpub } from './e2e/create-epub.js'; import { tocLevelBooks } from './e2e/toc-levels-books.js'; const e = tocLevelBooks.fourLevels; writeFileSync('/tmp/book.epub', e.bytes ? e.bytes() : createEpub(e.opts));"`,
  then `java -jar ~/epubcheck-5.2.1/epubcheck.jar /tmp/book.epub`. Checked: that
  book gives "No errors or warnings detected."
* **A CJK font** (CI: the `japanese-font` input of pwa's `e2e-setup` in `check.yml`, from its
  cache, quire#932; locally `fonts-noto-cjk`): `two-books.spec.js` and
  `vertical.spec.js` skip or fail without one. `fc-list | grep -i cjk` must
  list Noto Sans CJK.
* **gdb and elfutils** (`apt-get install gdb elfutils pstack`): the stall watch
  (`stall-capture.spec.js`) takes native stacks, and skips with a reason when
  it cannot (`eu-stack -p <pid>` and `pstack <pid>` are the fallbacks #712
  names).
* **Chromium 149 headless shell, Playwright 1.61.0**: see the pin above;
  `PLAYWRIGHT_BROWSERS_PATH` holds `chromium_headless_shell-1228`.

The skips of `e2e/` that depend on the machine and not on the project are
`two-books.spec.js` (the CJK font) and
`stall-capture.spec.js` (gdb); every other `test.skip` is on the project
(Android or a browser, touch or mouse), so it skips the same on CI.

## The android project syncs as the app opens (#515, #782)

Keyword: sync as the app opens. In the android project the app has the Android store
(`Filesystem`, played by `androidApp`) and runs a sync round as it opens: it writes the sync
file and reads every book's annotations record (`annot_sync_json`, `_annotations_take` in
`src/sync.bats`) and stores each again (`annot_sync_store`, `src/annot.bats`), then writes
`sync-state`. A spec that changes the store (`put`, `forgetRecords`, `storeAsQA1`) while that round
is under way can have its change overwritten by a store of what the round read before it (a
record rewritten as "QA1", with no print pages, stored again as "QA3" with its labels). Such a spec reloads with `reloadSettled`
(`e2e/legacy-library.js`), which removes `sync-state` and waits for the round to write it, before
it changes the store and before it opens the book it changed. The other projects do not sync.

## Nothing of one book shows in the next (#435)

`e2e/two-books.spec.js` opens a book that has every per-book feature (Alpha:
nested contents, page list, note, ruby, narration, Japanese; bookmarks, a
highlight, a search, a jump, Columns Two) and then one that has none (Beta,
Hebrew), and checks each of Beta's panels, rows, bars and records is Beta's; a
vertical (Gamma) and a fixed-layout (Delta) book are opened before Beta for the
writing mode and the page box. Beta is opened from the library, from a
catalogue's Get and after a reload; Alpha again after Beta; the records kept
for Beta after Alpha equal those of Beta opened first in a profile of its own
(`reloadSettled` waits out the sync the android project makes as the app
opens). The books are in `e2e/two-books-books.js`. A new
per-book feature is added to Alpha and checked absent in Beta.

By decision the narration's clip table is not probed (no test hook in the
shipped build): Beta offers no narration controls and the audio element is
paused and holds only a blob URL the app revoked.

## A page that stops answering in e2e explains itself (#244, #575, #591)

Every spec takes `test` from `e2e/fixtures.js` (`e2e/global-setup.js` refuses one that does
not). Its auto fixture `stallWatch` (`e2e/stall-capture.js`)
 captures a page that
does not answer within 5 s, and every page of a test 15 s before its timeout:
the renderers' CPU time, threads and `/proc` state,
the machine's load and pressure, native stacks and a core, each renderer's cgroup and the kernel's log, and the page's recent events. The capture is
`stall-capture-<n>.json` in the test's output (CI's `e2e-stall-captures-<group>` artifact).
`e2e/stall-capture.spec.js` checks it; its long tests run in the desktop project only.

* **A capture reads only what a value can hold** (quire#751, row 8). A log, ring or trace
  read into one string is read in pieces, or its size is bounded below the largest string
  the engine allows (V8's is about 512 MiB); a capture that throws on its own size turns the
  test red with no record. A class a capture says it covers (a red in an `@serial` test, a
  renderer the kernel killed) has a spec that makes the class occur and checks the capture
  holds it; a class with no such spec is not named as covered.

* **Native stacks (gdb)** are taken **only when a page answers nothing AND no renderer used
  `FROZEN_CPU_SECONDS` of CPU over the capture's 1 s window** (a DevTools target has no
  process id, so any renderer's CPU means the page is presumed busy, `presumedBusy`). Every
  idle renderer is then attached to (at most 6): gdb's backtrace of every thread, the kernel's
  stack and wait channel, and what resolves offsets later (binary path, build id, `exeBase`).
* **gdb is ended with KILL, never TERM or INT** (`stop()` after `TEARDOWN_MS`): a gdb ended by
  TERM or INT stays attached and the renderer stays stopped. Every external command runs in
  its own process group under `timeout -s KILL` inside sudo.
* **The teardown test's gdb stays without writing a core (#807).** Its stand-in
  (`stall-capture.spec.js`, 'teardown ends a gdb attached to a hung renderer') drops the capture's
  `madvise` calls and `generate-core-file` before it appends its `shell sleep`: a CI renderer's core took
  until `timeout -s KILL` ended gdb (run 39716613681: 748 MB, 32 s), before the stay, so there was no gdb
  for the test to find. Cores are checked by the other tests of the spec.
* **Nothing is installed by the capture.** gdb comes from pwa's e2e-setup action, which the e2e jobs of
  `check.yml` call with `stall-tools: "true"` (every apt call bounded, a failure never fails
  the job; bats-lang/pwa#178, quire#820); `QUIRE_STALL_GDB` names another. Without gdb, or with ptrace or sudo
  refused, the e2e run as before and nothing goes red: the capture records `native.unavailable`
  and the spec's native tests skip with that reason, on CI too.
* **When gdb gives no stacks** (not installed, or the kernel refuses its attach) the capture asks
  `eu-stack` (the job installs `elfutils` beside gdb) and then `pstack` for the renderer's
  user-space stacks, and each renderer's `userSpaceStacks` says which answered (`gdb`, `eu-stack`,
  `pstack`) or `not available: <why for each tool>` (`fallbackStacks.tried` has each tool's text,
  exit code and note). The kernel's view of the other browser processes (the browser's, the GPU's)
  is `native.browserProcesses`: their threads, wait channels and syscalls, and, with a frozen renderer,
  their user-space stacks by the fallback tools (below). gdb is never attached to them. eu-stack and
  pstack are: each attaches to the process with ptrace and stops its threads while it reads their stacks,
  at most `FALLBACK_MS` each; this runs only when a renderer is frozen, the one case native stacks are taken.
  What the real tools print: eu-stack "#0  0x... function - module" per thread, exit 1 when it could not unwind
  one (V8's code is in memory no file maps); pstack "0x...: ????" for the main thread only, no "#0" (so such a
  line counts as a stack, whatever it says), and it cannot unwind a Chromium renderer. The frames decide, not the exit code.
  `ptraceScope`, `root`, the maps, the build id and the kernel stack of every thread are always
  recorded. Pure fallback: a step that fails is a note in the capture, never a red test.
* **The browser's and the GPU's user-space stacks** (`native.browserProcesses[].userSpaceStacks`)
  are asked of the fallback tools only, eu-stack then pstack, never gdb. They are taken only when a
  renderer is frozen, after the renderers' stacks, each tool bounded by `FALLBACK_MS`. A process of
  another type (a utility, the network service) is not asked.
* **Kernel evidence** (`kernel`): for each renderer, its cgroup v2 path from `/proc/<pid>/cgroup` and
  the files of that cgroup named by `CGROUP_FILES` (each read to at most `READ_MOST` bytes; a file
  that cannot be read is `unavailable: <code>`), and the last `KERNEL_LOG_LINES` lines of `dmesg` that
  match `KERNEL_LOG_PATTERN` (as root or through sudo; `unavailable: <why>` where denied or missing).
  Read-only, and read before the native stacks and saved, so a teardown that cuts the native step keeps it.
* **Page history** (`history`, `e2e/page-history.js`): per watched page, the last 100 console messages,
  uncaught errors, requests, finished requests and failed requests, each with its time and URL (and
  its status, or its failure text), texts cut to 300 characters, no body read and nothing awaited;
  and the requests in flight with their age. 
  A kept text is a
  copy, not a slice (V8 keeps a slice's whole parent alive: 100 slices of 10 MB messages held 1000 MB on node
  22.22, 100 copies held 0).
* **The browser's own stderr is not captured.** Playwright 1.61's `logger` launch option receives
  only `api` messages, not the browser's process lines; a `Browser` has no `process()`; Chromium's
  `--log-file` writes no file in the headless shell; `DEBUG=pw:browser` prints the lines to the
  worker's stderr, from which no spec can read them (what was tried is in the pull request that
  added the history).
* **A core** of up to `CORE_MOST` renderers, gzipped, is uploaded as `e2e-stall-cores-<group>`
  only when one was kept. gdb first calls `madvise(MADV_DONTDUMP)` on the mappings with no
  resident page (`quietRanges`), or `generate-core-file` never finishes. Over `CORE_MAX_BYTES`
  or `CORE_GZ_MAX_BYTES` the core is removed and the capture says why; a core is never asked of
  a process in a group stop; a failed core never fails a test (`core.reason`).
* The Playwright headless shell has no symbols (frames are `?? ()` with an offset from
  `exeBase`); system libraries are named by libc6-dbg. debuginfod is not used (a download with
  the process stopped has no bound).

* **A page that was slow, not frozen, says whether the runner or the page was slow (#600).** The
  captures above are for a page that answers nothing; a test can also fail on a page that answered
  late (`giant-text-highlights.spec.js`, 2026-10-14: the runner looked about twice as slow, and no
  capture covered the click). Three records, all of them notes, none able to fail or hang a test (a
  source that cannot be read is written as `not available: <why>`; every DevTools read has a limit,
  `METRICS_MS`, `HARVEST_MS`):
  * `e2e/runner-load.js` samples the worker every 2 s and keeps 45 samples: `/proc/pressure/{cpu,io,memory}`
    (`some` and `full` averages, and the time stalled in the interval from the totals' difference),
    `/proc/loadavg`, `/proc/stat`'s share of the interval in user, system, iowait, steal and idle (a
    difference of the counters), the CPU seconds of each process under the worker (the browsers, with
    their `--type`) and of the four busiest other processes, and how late the worker's own timer fired.
    No threshold is applied: the kernel's PSI documentation and LWN give no value of `avg10` that
    separates contention from none, and none was found for steal, so the summary (`runnerLoad().summary`,
    with a `reading` sentence) states peaks, means and the cores' worth of CPU the browsers used, and the
    reader judges. The sampler runs for the worker's life, so its buffer (45 samples, 90 s) holds the tests
    before the current one (each sample names its `test`): the load before a test is the evidence for "the
    runner was slow" (#715; Chrome's tracing has a ring buffer, `recordContinuously`, for the same reason,
    Playwright's documentation says it records a `trace.zip` for each test; that it is per test because it is a reproduction, not a history, is this project's inference, not documented). Every capture holds
    `runnerLoad` (the last minute), and a test that did not end as expected (failed, timed out) attaches
    `runner-load.json`, captured or not; both it and `page-timing.json` are in the `e2e-stall-captures-<group>`
    artifact (#715). A page that did not answer a DevTools read is not asked again for 5 s (`DEAF_MS`, Hystrix's sleep window; the probe's next answer, within 2 s, ends it), so a
    frozen page costs an attempt one wait, not one before and one after each.
  * `e2e/attempt-log.js`: the helpers that try again (`toLibrary`, `showChrome` per tap, `clickControl`,
    `releaseClick`) run each try through `attempted(page, step, attempt, work, detail)`, which notes
    its start, duration, outcome, the first line of why it failed (and, from the helper, why it tried
    again: `noted`)
    A page with no log bound runs the work as before.
  * Long tasks: `arm` installs a `PerformanceObserver` for `longtask` and `long-animation-frame` in the
    page (`__quireStall`, not enumerable; entries with epoch `at`, duration, blocking time, where style
    and layout began, and the scripts), which the 2 s probe and a failed attempt take. They are kept in
    node, since a failed test's pages are closed before its fixtures end. Work started from DevTools
    (`Runtime.evaluate`) is not a task of the frame and is not seen; the page's own timers are.
  A failed test attaches `page-timing.json` (each page's `attempts` and `longTasks`), and a capture has
  `pageTiming`. The JSON of a capture only gained fields. `e2e/stall-capture.spec.js` checks the fields,
  the attempt log, and that a stuck page gives a note and no failure.

## The flight recorder and the evidence of a red (#575)

Keyword: flight recorder. The freeze of #575 (a fresh job's renderer, main thread in an untimed futex wait, about
1 in 900 fresh jobs) is not waited for: the history is recorded in rings during every CI e2e job and written out
only for a red. The design, with the research and what each means cannot find, is on quire#575.

* **Kernel ring** (`e2e/flight-tracefs.js`, `e2e/flight-recorder.js`): `globalSetup` makes an ftrace instance of its
  own (`/sys/kernel/tracing/instances/quire-<pid>`, root: in-process as root, else `sudo -n node`), scoped to the run's process
  tree by `set_event_pid` and `event-fork`, 64 MB a CPU, overwriting its oldest events, `trace_clock` mono (the clock of Chrome's
  trace events, so the two line up). Events: `sys_enter_futex`/`sys_exit_futex` (the address and result of the
  untimed wait and of the wake that did not come), `sched_switch`/`sched_wakeup` (who woke whom), fork, exit, exec,
  signals, and read, write, sendmsg, recvmsg, epoll_pwait, poll, ppoll, eventfd2 (the Mojo pipes). Measured on Chrome 149: about 44,000
  events a second, no slowdown beyond noise (3.9 s against 3.7 s for 30 page cycles). A capture reads a snapshot of the ring, which goes on
  recording (**ring snapshot**, below), and writes it gzipped after the segments of the captures before it (`flight-<n>-kernel.txt.gz`). The teardown removes the instance and the segments.
* **Chrome's ring** (`startBrowserTrace`, `keepBrowserTrace`): the browser's DevTools `Tracing` domain, `recordContinuously`, categories
  toplevel, ipc, mojom, sync, devtools.timeline, input and latencyInfo (`TRACE_CATEGORIES`; the last two are the browser's side of a press, quire#1079, and the `[cost]` line of every job measures the whole set), 32 MB. Ended and read only for
  a frozen renderer (`flight-<n>-browser-trace.json.gz`). Measured with one thread of a renderer stopped: `Tracing.end` answers in 79 ms
  and the trace holds the renderer's events up to the freeze, so a frozen main thread does not take the renderer's trace with it.
  A renderer with every thread stopped (SIGSTOP) answers nothing more: the browser's, GPU's and network's events are what is then in it.
* **When it records**: CI, or `QUIRE_FLIGHT=1`, on Linux, in every run, the `@serial` run too (its budgets keep headroom over a loaded runner and fail a turn that costs twice as much; the recorder costs about 6 to 8%, `[cost]`; a red there had no record when it was exempt). `QUIRE_NO_RECORDER=1` turns it off. Without
  tracefs or sudo a red says `EVIDENCE MISSING` (below); a local run without the variable records nothing and owes nothing.
* **Every red has its record.** A test that fails with nothing frozen writes both rings too (`flight-failed-*`), and they go on for the tests after it. A renderer that
  crashes or a browser that goes away writes `crash-<n>.json` (the reason, both rings, dmesg, the disk, a sanitizer's reports); the kernel ring holds the signal and the exit.
* **The watchdog** (`e2e/flight-watchdog.js`, started as root by global setup, outside every worker and browser): every second it looks at the renderers of the run; one whose
  main thread has been in an untimed futex wait with no CPU used for 10 s is written out to `flight-watchdog/` (the threads, the word and its neighbours, the ring's view of the word,
  stacks), whatever the stall watch does (off, unarmed, dead or stuck). Its output and the ring's lock and segments go to SUDO_UID and SUDO_GID when sudo set them (`ownerOf`, `ownTree`, quire#767), so a root run leaves nothing a non-root run cannot rewrite. It also keeps every tick of its own that came late by 300 ms or more, with the steal time that passed
  (`host-stalls-*.json`): a stall of the machine shows as a gap of everything at once.
  **What the machine was doing over a stall (host-stall, quire#909)**: the watchdog reads `activityOf` at every tick (the steal time, `total=` microseconds of `some` and `full` of `/proc/pressure/{memory,io,cpu}`, and `pswpin`, `pswpout`, `pgmajfault` and `allocstall_*` of `/proc/vmstat`), so a stall's entry holds the change since the tick before it: `stealMsDuring`, `pressureDuringUs.{memory,io,cpu}.{some,full}`, `vmstatDuring`, and `reading` (`memory reclaim: ...` when the memory `some` time is more than half of the gap, else the numbers). Run 40232296271 (7965 ms, steal 0) could not say why; PSI is the kernel's own accounting of time lost to waiting for memory, io or cpu (docs.kernel.org, accounting/psi), `allocstall_*` counts direct reclaims (a task freeing memory itself) and `pswpin/pswpout/pgmajfault` the swap and disk reads, which is what memory reclaim is made of. `some` is used for the rule because on a machine where one task reclaims and the rest wait, `full` is a subset of it and a 2-core runner rarely has every task stalled. A kernel without PSI (no `CONFIG_PSI`, or `psi=0`) or with no `full` line for cpu (before 5.13) is written as `not available: <code>` or `null`, never an exception. `runnerLoad().summary.reading` (`e2e/runner-load.js`) says `memory reclaim` for a worker sample whose timer was 300 ms late or more (`summary.stalls`) when the memory pressure in its interval covers more than half of the lateness (`memoryReclaim`, the same rule); the sampler's interval is 2 s, so that is a coarser reading than the watchdog's 100 ms ticks. Tested on a /proc of its own (`a stall of the machine names the memory, io and cpu pressure ...`, `the reading of the runner load says memory reclaim ...`, `evidence.spec.js`).
* **The apparatus fails closed; `EVIDENCE MISSING` is the last net (`e2e/preflight.js`).** Before any test, global setup
  proves every part works, or the job is red with `PREFLIGHT FAILED: <part>: <why>`: `sudo -n` usable; the output directory
  written and read back; the kernel ring made with every required event (futex, sched, signals, read/write/sendmsg/recvmsg/epoll;
  exec, poll, eventfd, block and oom events are optional and skipped by name), on, and taking events from the runner process
  (`stats` before and after an action of the traced process); the watchdog's child alive and its first heartbeat read; each
  browser's trace ring started (`traceReady`, in the `stallWatch` fixture). While the run goes on, a monitor in the runner
  process reads, every 2 s, the watchdog's child and its heartbeat (the file's content, never its time) and the ring's reading in
  that heartbeat, and ends the run with `::error::EVIDENCE MISSING: <part>` when the watchdog died or went quiet for 6 s, the
  ring was stopped (`tracing_on` is not 1 in a reading the watchdog made after the monitor began: no capture stops the ring, so any stop is a fault; the cost measurement before the first test pauses it and resumes it), or the ring took no events for 60 s. A reporter in the runner (`e2e/evidence-reporter.js`) writes the ring for an unexpected result no worker kept a
  record for (a killed worker, a runner killed mid-test), and the job's `Evidence check` (`--require-report`) fails with no report
  or a result without a kernel ring. A kept ring carries `reach` (the red's time and the last event's time, CLOCK_MONOTONIC; the `flight-kernel-reach` attachment); a file that ends before the red is `EVIDENCE MISSING: kernel ring (does not reach the red ...)`, which is what a ring a fault stopped looks like (a ring is never stopped by a capture, below). Tested by `evidence-real.spec.js` (three reds in one run, a ring that is not recording ends the run, a red in the `@serial` run) and `evidence.spec.js` (the captures on a ring of its own, four captures at once, and a capture that is reading the ring while a renderer begins its wait).

  **Ring snapshot** (#910, keyword: ring snapshot; `snapshot`, `takeSnapshot`, `clearSnapshot` in `flight-tracefs.js`). The ring is one instance that every worker records into. The first design paused it (`tracing_on` 0) for as long as a capture read it, because a ring read while it records never ends (`tail` ran an hour on 44,000 events a second), and a capture of a red in one worker made a hole in the record of every other test: run 40313494155 of quire-565-words had no event between 1384.311 s and 1397.755 s (13.4 s, the read of a ring of 12,000,000 lines), a renderer of the other worker forked and began its untimed futex wait in that window, and `lastWait` was null in all three readings of the ring (`TypeError ... reading 'untimed'` at `evidence.spec.js:366`). Any red's capture paused the ring for seconds (up to 120 s before the hold limit ended the run), so with two workers the event of #575 could fall in a hole. **A capture never stops the ring.** It asks tracefs for a snapshot (the `snapshot` file of the instance; the kernel's documentation: "to take a snapshot of the current running trace"; writing 1 exchanges the live ring with the snapshot buffer, writing 2 empties the snapshot buffer, reading it gives the frozen events; LTTng's snapshot mode is the same design for a flight recorder) and reads that, while every worker records into the live buffer. `tracing_on` is not written by a capture. Chosen over: keeping the pause and shortening it (a hole is a hole, and the read of a big ring is seconds), a reader that copies the live ring (`trace_pipe` and `trace_pipe_raw` consume the events, and reading `trace` while it records does not end), and a second instance (a ring that records the same events twice costs twice and has the same read).
  * **One snapshot buffer, so a lock.** The sequence of a capture (the swap, the read into the file and the segment, the clearing) is under the ring lock (below): a second swap while the first is read would swap the unread snapshot back into the live ring. The buffer is allocated when the ring starts (`start` writes 1 to `snapshot` before any event is on, so the ring of the preflight is the ring a capture swaps with, and a swap needs no memory); it is the size of the ring (65536 KB for each CPU), so the ring costs twice the memory.
  * **The swap leaves the live ring empty, so the history is kept.** After a swap the events are in the snapshot, not in the ring: the next capture's snapshot holds only what came after. Each capture therefore keeps its snapshot as a segment, `ring-segment-<seq>-<events>.gz` in `flight-watchdog/` (written while it is read: gzip's output goes to the capture's file and the segment at once), and writes its file as the segments before it (up to 12,000,000 events, the newest ones that fit, `LINES_KEPT`) and then its own snapshot: gzip members one after the other, which every reader here reads as one stream (`gunzip`, `createGunzip`). A wait that began before an earlier capture is in the later capture's file; without the segments the later capture would have the hole, made by the swap instead of the pause. The snapshot buffer is emptied (2) after it was read in full, so the next swap leaves the live ring empty; a capture that failed before it was read in full leaves the snapshot buffer as it is, and the next swap puts those events back into the live ring, where the next capture finds them. The teardown removes the segments.
  * **The preflight asks.** A kernel built without `CONFIG_TRACER_SNAPSHOT` has no `snapshot` file: the job is red with `PREFLIGHT FAILED: kernel ring: snapshot: <why>` and `capabilities.json` has `kernelSnapshot: { available, why }` (written before the failure too, so the first job says it). The kernel of the `claude.ai` container the first worker of #910 ran in (6.18.44, `# CONFIG_TRACER_SNAPSHOT is not set` in `/proc/config.gz`) is built without it: **a local e2e run of the flight recorder on such a kernel fails in the preflight**, and the runner's kernel answers in the first job's `capabilities.json`. Nothing about the ring is run on a kernel without it; the stand-in rings of `evidence.spec.js` take the swap and the clearing as arguments.
  * **What the cost measurement may do.** The measurement of the rings' cost (`[cost]`, `cost.json`) needs the kernel ring off. It pauses the ring in the preflight, before the first test, when no worker records, and resumes it; the spec of the cost reads its file. No test pauses the shared ring while workers run.
  * **Tests.** `a capture is reading the ring while a renderer in another page begins an untimed futex wait` (`evidence.spec.js`): a real capture whose file is a named pipe nobody reads (it holds the lock, has swapped and is blocked in the middle of writing what it read), a renderer of another page in an own browser begins its untimed wait, the test reads the pipe; run on origin/main 3e613ded (with the marker of the capture's begun read changed to its `ring-kept-` file) the same test fails three ways, shown in the pull request: the ring does not record while the capture reads (`tracing_on` 0), it takes no event meanwhile (ring records 0), and `lastWait.untimed` is false (the wait of the hang is not in the ring). `a capture leaves the ring recording on every outcome`, `four captures at once on one ring` (a stand-in ring whose swap writes the capture's own events: no capture reads another's), `a capture whose file cannot be written`, `a ring larger than a string can be` (two gzip members) and the preflight test of a ring with no snapshot (`evidence-real.spec.js`).

  **A watchdog blocked in the kernel** (`heartbeatLimitMs` in `preflight.js`, keyword: blocked watchdog, quire#972): the heartbeat is written and the ring read synchronously, and a watchdog in uninterruptible sleep (state D in `/proc/<pid>/stat`: `tracing_check_open_get_tr`, `submit_bio_wait`, `folio_wait_bit_common`) has no beat to write while it waits, so the outer monitor ended runs on beats 6052, 7744 and 9580 ms old. Chosen: the monitor reads the state of the heartbeat's pid when the beat is older than `QUIRE_FLIGHT_BEAT_STALE_MS` (6 s) and gives a watchdog in D `QUIRE_FLIGHT_BLOCKED_STALE_MS` (30 s); a watchdog asleep, stopped or gone keeps 6 s, and one in D past 30 s is ended. Not chosen: moving the reads off the event loop, since the heartbeat's own write blocks in the disk too (the 9580 ms red) and a thread that waits in D cannot write either. Why 30 s: Kubernetes' liveness default gives up after 3 failed probes 10 s apart, the longest block measured is 9580 ms, and the kernel's hung-task detector (`hung_task_timeout_secs`, a tunable) reports a task in D only after its timeout, which the kernel's Kconfig default (`CONFIG_DEFAULT_HUNG_TASK_TIMEOUT`, "The default is two minutes", kernel commit e11feaa1) sets to 120 s and a distribution or an admin may change, so the 30 s is not derived from it. Tested by `evidence.spec.js` (`quire#972`: the rule on numbers, the state file, the monitor in a process of its own with the state given, which fails when the longer limit is dropped, and the monitor on a real process in state D). The real D process is made by `e2e/blocked-process.js`: python3's `os.posix_spawn` (a vfork, killable, so no `fsfreeze`, root or mount) whose child opens a FIFO nobody writes; the parent waits in `kernel_clone` in state D until the test opens the FIFO. Needs no C, no root and no mount (a JS-only form was not found: libuv spawns with fork and a pipe, so its parent is in S).

  **The monitor's own lateness** (`heartbeatQuiet`, quire#908): a heartbeat is judged quiet by its age less the time the monitor itself was late, since when the whole machine stops (a host stall of 7965 ms with no steal, run 40232296271) the monitor's timer runs before the watchdog's on the return and finds the old beat; a watchdog stopped alone leaves the monitor on time and is still ended. Unit test in `evidence.spec.js`; `evidence-real.spec.js` stops runner and watchdog together and continues the runner 600 ms before the watchdog, the order of the observed stall, and lets the run end to read its stopped line (the late count): the old rule ends the run, and a dropped count fails the test (shown in the pull request of #908). The test takes the pids it stops from the nested run's output and checks each (`ownOfRun`: first that its parent chain in `/proc/<pid>/stat`, readable for every user, reaches the nested run's runner process; failing that, its working directory or an argument is inside the nested run's directory, and a working directory that cannot be read, a root watchdog on CI, is not an error; only a missing `stat` says it ended) before a signal, and its cleanup signals only those.

  **Continuing what was stopped** (`resumeUntilRunning` in `preflight.js`, quire#908, run 40705566021): on CI the watchdog runs under `sudo`, which stops itself when it sees its command stopped, and may see it after the SIGCONT it was sent; then it stays stopped, holds the run's output pipe, and a nested run that has exited (exit 0, its stopped line printed) never closes (`the nested run did not close within 60000 ms`). The stop-together test continues the runner, then the watchdog and its `sudo` until `/proc/<pid>/stat` says none is stopped, and names any that is. Unit test with a stand-in that stops itself on its first SIGCONT (`evidence.spec.js`); with the helper sending only once it fails.

  **Ring readers** (`snapshot` in `flight-tracefs.js`): `cat`, `gzip` and the file's stream are ended on every outcome (the readers were `tail` and `gzip` before #910). A capture whose file cannot be written (the `lost` step of `a capture leaves the ring recording`, job 119151454126 of 3797c21) returned its error at once but left the readers blocked on pipes nobody read (the ring is larger than the pipes carry); they held the root call's stderr, so `execFile` of `asRoot` waited for its whole `ROOT_MS` (60 s, the ring shows the worker's next `sudo` 60.0 s after the previous one) and the test ran out of its 90 s. Locally the ring was small, so the readers finished by themselves. Shown by `a capture whose file cannot be written ends at once` (`evidence.spec.js`, a stand-in ring of 60000 lines): without the fix 20 of 20 runs (10 alone, 10 beside four busy loops) end at the test's 20 s limit, with it 20 of 20 pass in under a second.

  **Ring lock** (`withRingLock`, `withRingLockAsync` in `flight-tracefs.js`): the swap, the read and the clearing of a capture are one step to the other captures (ring snapshot, above), under a lock file `ring-lock` in the same directory (made with `wx`, its time as content; the holder renews the time every 200 ms while it reads, so a read of seconds is no dead holder's; taken over after 2 s without a renewal, given up after 40 s: under the 60 s that the sudo call of a capture lives, over the 13 s that a ring of 12,000,000 lines takes to read). The waiter of a capture waits on a timer (`withRingLockAsync`), so the watchdog, which beats on a timer of its own, goes on beating; `withRingLock` is the synchronous form the lock's own tests use. Before #910 the lock covered the hold and the release, each a few milliseconds, and its limit was 5 s. **Unreadable lock** (ring lock, #844): a lock whose content is not a time (empty, from a write that hit ENOSPC, or text) is a dead holder's: it is taken over once it has been seen as the same unreadable lock (same identity: inode, birth time in nanoseconds and content; the birth is compared for equality and never against the clock, so no age is read from a file time) for `LOCK_UNREADABLE_MS` (500 ms), where it used to give `NaN`, never stale, and every later run failed with `EVIDENCE MISSING: ring lock` until the file was removed by hand. The timer belongs to one observed lock: a read that fails because the lock is gone, a valid time, or another identity starts it again, and the lock is looked at once more just before it is unlinked, so a live holder's lock (made with `wx` and read empty before its content is written) that replaced a dead one while the timer ran is never the one taken down. **The window is measured, not assumed.** A live holder's lock is empty from its `wx` create until its write; on this machine (4 cores, `writeFileSync` with `wx` then `unlink`, 100000 rounds, a reader spinning on the file, idle and beside 4 and 8 busy loops, several runs of each) the longest time a reader saw the file empty was under 60 ms in every run (a few ms idle, 24 to 52 ms beside busy loops, once 47 ms on an idle machine: a writer descheduled between its create and its write); the commands and complete outputs of one run of each are in the pull request of #844. 500 ms is more than eight times the longest empty time measured, and costs a dead unreadable lock half a second inside the 5 s limit. What comparable code does: `proper-lockfile` makes its lock with `mkdir` (a directory has no half-written state) and judges it by `mtime`; npm's `lockfile` makes it with `wx`, ignores the content, judges by `ctime`, and when the stat finds the lock gone starts over; SQLite treats a rollback journal that is empty or whose header is not well-formed as not hot, so it never acts on a half-written file but also never reads its content as a holder. **Why the identity has the birth time (#870).** An inode number is reused at once by ext4 (20000 of 20000 remove-and-create rounds on this machine's ext4 gave the removed lock's inode again, 19999 compared), not by tmpfs (0 of 1000 remove-and-create rounds on `/dev/shm`, #1224), so a stale unreadable lock removed by another process and a new holder's `wx` create that got the same inode read the same as the timed lock while the new one was still empty, and the timer ran out inside a live holder's empty phase, which unlinked a live lock. The new file's birth differs (0 of 19999 rounds repeated a birth in nanoseconds), so the re-created lock is another lock and its timer starts again. Chosen over: the inode alone or with the content (what #844 had, repeats), the modification or change time (a write moves them, and they are the clock's reading that `proper-lockfile` and `lockfile` compare against the clock, which this lock does not do), and a lock made whole by `link` from a private file (no empty phase at all, but a lock written by anything else still has one, and the timer must hold for that). A filesystem that gives no birth time reports zero for it and the identity is then the one of #844. The test's re-creation (#1224) first keeps probe files until one is above the first lock's inode, while that lock still holds it, then, if the path still holds the first lock, replaces it in the middle of the first lock's window by a sibling and at once by the next probe, which gets the first lock's inode, with no clock limit on any step and the replacement's validity timed from the replacement itself, so a late holder is told apart (`late`) instead of reading as an inode not reused: ext4 gives the lowest free inode of the group, so a lower one freed by another process made the earlier repeat-the-replacement loop alternate between two other inodes (flake, `.reused` false), and probing after the replacement left the sibling at the path longer than the waiter's 2 ms between reads, which restarted the timer on #844's identity too. Tested by `a ring lock re-created with the same inode and still unreadable when the first one's window ends is not taken` (`evidence.spec.js`: another process removes the lock and makes it again with the same inode and content, and the test fails on the code of #844 with the waiter taking the lock at the end of the first window). None of them acts on a half-written lock at once; this lock reads its content (a time and a process), so the unreadable state exists and is waited out for longer than a write takes. Tested by `a ring lock that is empty, is not a time, or is older than the stale limit is taken` (which also refuses a live lock) and `a ring lock that is unreadable only briefly, or that another holder replaced while its timer ran, is not taken` (`evidence.spec.js`, another process plays the holder with a lock that is empty for 40 ms, and with one swapped in at one instant for the first while the first's timer is almost at the window). A lock not had in its limit is not failed open silently: the action still runs (a capture is worth more than none) and a record is left, `ring-lock-failed-*` in `flight-watchdog/` and a `[ring lock]` line, which the monitor ends the run on (`EVIDENCE MISSING: ring lock`) and the job's check repeats. Tested by `a ring lock that cannot be had in its limit` (`evidence.spec.js`, limits injected) and `a ring lock that is held past its limit` (`evidence-real.spec.js`, a holder that keeps renewing the lock through a real failed test; `QUIRE_FLIGHT_LOCK_MOST_MS` shortens the capture's patience to 5 s there, set by no job). Without it two captures at once swap the one snapshot buffer: the second swap puts the first's unread snapshot back into the live ring. Shown by `four captures at once on one ring` (`evidence.spec.js`): four workers, six captures each, on a stand-in ring whose swap writes the capture's own events; each capture's file must end with its own events. (The numbers measured for the pause design, 2 to 5 captures a worker finding the ring recording with the lock off, no longer apply: that design is gone.)

  **Capture before close** (`settle` in `stall-capture.js`, called by the `context` fixture of `fixtures.js` before the context closes): the page fixture closes its context before the stall watch's own teardown, and a closed context takes its renderers with it, so a capture still in its ring read (seconds, longer under load) found `/proc/<pid>` gone and the red said `EVIDENCE MISSING: kernel view of renderer <pid>` (or `futex word memory of renderer <pid> (ENOENT)`). That was the watchdog test's red in a loaded run: its deliberate freeze is also seen by the stall watch, whose capture starts about 5 s into the hang and runs while the test, which waits only for the watchdog's report, ends. Now the captures running are waited for (10 s, then their commands are ended) while the renderers are still there. Tested by `a page closed while the stall watch is still capturing its frozen renderer` (`evidence.spec.js`).
  That is not enough alone: `settle` ends the commands after 10 s, and on a runner the rings and the native step (gdb, a 700 MB core, its gzip) outlast the test by more than that, so the context still closed under the capture, which then read the threads, the main thread's syscall, the open files and the futex word's memory from `/proc/<pid>` after the native step and got ENOENT (quire#749 job 119124736500: `futex word memory of renderer 6009 (ENOENT)`; its log shows every renderer read ENOENT, after gdb had run). So a frozen capture reads everything `/proc` holds of the processes (`threads`, `mainThread`, `channels`, the kernel view `kernelTasks` and the futex word `futexWordMemory`) first, before the rings and the native step, and `nativeStacks` takes the kernel view and the word from that read (`before`). Reading changes nothing in a renderer. Tested deterministically by `a renderer gone when the capture has finished its rings` (`evidence.spec.js`): the rings step is replaced by one that kills every renderer, so the capture's later steps always find `/proc` empty; 10 of 10 fail without the read-first change and 10 of 10 pass with it, alone and with four busy loops.
  Every job logs `[preflight]`, `[capabilities]` and `[cost]` (the loop of page cycles with the rings off and on, at the start of each run), and the monitor logs `[monitor] started` and `[monitor] stopped: <checks, heartbeats read, ring events>`. Every capture keeps `capabilities.json` (perf counters, symbol files) and logs a `::notice` when it changes.
  `e2e/evidence-real.spec.js` induces each part's failure in a nested Playwright run on the real path: for the preflight, `sudo -n` (a command that asks for a password, `QUIRE_FLIGHT_SUDO`), the output directory (a file where it has to be), a required event the kernel lacks (`QUIRE_FLIGHT_REQUIRE_EVENT`), a ring on that takes no event of the run (scoped to another process, `QUIRE_FLIGHT_TRACE_PID`), a watchdog alive that never beats (`QUIRE_FLIGHT_WATCHDOG_SCRIPT`, `QUIRE_FLIGHT_FIRST_BEAT_MS`), the browser's trace ring (a browser whose Tracing is already taken); for the monitor, a watchdog stopped with SIGSTOP and a ring whose events are all switched off (`QUIRE_FLIGHT_BEAT_STALE_MS`, `QUIRE_FLIGHT_RING_QUIET_MS` shorten the real limits; the condition and the code that ends the run are the real ones). Those variables are set by no job, only by those tests. A failed preflight stops the ring and the watchdog it had started.
  **The watchdog counts the main thread's CPU, not the process's** (`mainThreadTicks`): a frozen renderer's other threads tick now and then (1 tick in 3 s measured on Chrome 149), and a process-wide count started the clock again at each one, so a freeze could go unreported. Tested deterministically on a /proc of its own (`the watchdog counts the CPU of the main thread`); `QUIRE_NO_STALL_WATCH=1` (set by no job) makes the stall watch do nothing at all, and `a freeze with the stall watch off` shows the watchdog writes the freeze and the check passes with the watch off.
  **The rr proof is read each job from rr itself** (`capabilities`): `perf stat -e cycles` and `rr --version` and `rr record true` (e2e-setup's `stall-tools` input installs rr; not installed is logged as such), with the answer in `capabilities.json` and the `[capabilities]` line, and a `::notice` when rr works.
  **`cutOnPurpose`** (a test of the capture's own teardown) says what it cuts: `'whole capture'` owes nothing of the capture, `'native step'` owes both rings and not the native step's fields (`missingEvidence`).
* **A red without its record is its own failure.** A test that timed out, or whose renderer froze or crashed, and has no kernel ring (written and with events) or no
  browser trace (unless the browser itself is gone) fails its teardown with `EVIDENCE MISSING: <field>`; `tools/evidence-check` (bats, quire#1193; the job's `Evidence check` step) turns that into the
  job's named error and also fails a job whose tests timed out with no flight file at all; the stall artifact's upload fails when a test failed and there is nothing to upload.
  That failure is the bug to fix, ahead of the test's own.
* **What identifies each class, and the test that induces it** (`e2e/evidence.spec.js`, and `sanitizer.spec.js`): an untimed futex wait in a renderer's main thread (sync XHR to a
  server that never answers): the word's address and 64 bytes around it, the waker candidates (the process's other threads), the ring's waits and wakes on the word and who woke the waiter
  last, the browser trace with the renderer's events, the symbols' state; a renderer crash and a killed browser: the signal and the exit in the ring,
  the trace or why there is none; a frozen compositor (GPU process stopped): the page answers but `frames.answered` is false and the process is `T`; a service worker that never answers a
  fetch: its state in the capture and the request in the trace (`pendingRequests`, since it reaches no network layer and no page request event shows it); a full disk: `disk` and the
  block requests in the ring; a missing symbol file: `symbols.state` and the module and offset of each frame; a recorder that does not start and a red with no record:
  `EVIDENCE MISSING`; a sanitizer's report: in the crash capture; a stall of the machine: the watchdog's late ticks with the steal time.
  The classes added by the review, each with the field and the test (`evidence.spec.js` unless named): a main thread in an untimed
  call that is not a futex (read on an empty pipe, write to a full one; `blocked`, `target`, `peers` of the watchdog's report; "a main
  thread blocked in a call that is not a futex", on real named pipes, and the `parseBlocked` table); an OOM kill (the kernel log and the
  `oom` events in the ring; "a renderer killed by the kernel for want of memory", in a memory cgroup); a jump of the wall clock
  (`clock-jumps-*.json`, against the monotonic clock; the test sets the clock); a sandbox or zygote failure at launch and a lost DevTools
  session (quire#591, quire#599: `evidence-real.spec.js`, a browser that is `/bin/false`, one that dies of SIGSEGV, a target closed); a
  network stall (`history.inFlight` with its age, and `pendingRequests` of Chrome's trace); a slow page (quire#600: long tasks, attempts and
  the runner's load in the capture, the task in Chrome's trace); a banner over a control (quire#556: `page-state`, the box of each overlay
  and what Playwright says intercepted the click); two screens that differ by a pixel (quire#546: `pixel-diff`, where, both colours and the
  elements there); the cost (the rings' price measured in every job, `[cost]` in the log).
* **Not seen by the record, and the means that sees it** (decided): (1) A bug that vanishes under any recording: the kernel ring is outside every process and cost no
  measurable time, and the watchdog works with the stall watch off, so a freeze leaves a record without the debugger enabled, the DevTools probe or the page's session. (2) Memory
  corruption in Chromium: the `sanitizer` step of the `reading-tools` job runs the app's first screen on Chromium's public AddressSanitizer build (position 1625077,
  Chromium 149.0.7827.0, the branch of the suite's headless shell 149.0.7827.55; file and SHA-256 pinned), and any report fails it; two more
  tests there make a renderer exhaust memory (`chrome://memory-exhaust`), sandboxed and not, and require the report in `log_path`, so
  "no report" means something; Chrome for Testing has no sanitizer build, and building one is hours. (3) The ordering of a race that rr would replay: impossible on a hosted runner (measured on
  ubuntu-24.04, image 20261018.339.1: no PMU, `perf stat -e cycles` fails as root, rr 5.7.0 dies on the CPU model; `rr.soft` needs Ubuntu 24.10 and does not instrument V8's
  JIT); every job probes this again (`capabilities.json`: whether `perf stat -e cycles` works, and whether the symbol files exist) and notes a change, so the proof is not one old run; the substitute is the ring, which orders every futex wait and wake, wakeup and switch with CLOCK_MONOTONIC timestamps. (4) The hypervisor's own reasons for a stall:
  invisible from the guest by nature; the observable part is the gap in all tasks and the steal time. (5) Symbols: Chrome for Testing 149's headless shell is stripped and no public
  symbol file exists for it (every name tried in its bucket is a 404; Playwright 1.61 downloads the same build); the substitute is the thread names, the Mojo interfaces and tasks of
  Chrome's trace, and the module and offset of each frame to resolve against a build that has symbols if one appears (`QUIRE_SYMBOLS_DIR`).
* **A stopgap**: the recorder, the watchdog, the evidence check, the sanitizer step and the gdb install are what a second Playwright app would copy; they belong in pwa's
  `e2e-setup` and `gen-pwa test` (bats-lang/pwa#132 for the evidence, #109 for the tools), and this is quire's until they move.

## The capture of a failed test (#1008, keyword: failure capture)

Why: `vertical.spec.js:238` (the Search in book dialog not appearing after `/`) failed once and was never seen
again; none of the logs of the 26 failed check.yml runs since 2026-10-22 failed at that line (#932 item 5, PR #969),
so there was nothing to root-cause. Its root cause is quire#1041 (it was #932 item 5 until #932 was split); this is the capture, so a failure brings its data.

* **What is kept for a test that failed** (an unexpected `failed` result, a retried attempt included): Playwright's
  `trace` (`trace.zip`: the DOM snapshots before and after every action, the console, the network, the source) and
  `screenshot` (`playwright.config.js`: `trace: 'on'`, `screenshot: 'on'`, which hold for every project), and the page
  fixture's `page-dom` (the HTML as it is when the test ended) and `page-history` (the page's last 100 console messages,
  page errors and requests, `e2e/page-history.js`, kept in node), next to the existing `page-state` (focus, dialogs, overlays) and the stall watch's `press-record` (`e2e/press-record.js`, quire#1079).
  A page that cannot answer gives the reason as the text of `page-dom`, so the file always exists.
* **Where it goes**: `test-results/` is uploaded by `Upload test screenshots` as `e2e-screenshots-<group>` (every run, 14 days); the
  HTML report, with the same traces, as `e2e-report-<group>` when the job failed; the stall and flight files as
  `e2e-stall-captures-<group>`. The job's `Evidence check` step runs `tools/evidence-check/dist/debug/evidence_check --require-capture --summary ...`:
  a failed test with a part missing is `EVIDENCE MISSING: failure capture (test "<title>" failed and left no <part>)` and fails the
  job, and the job's summary lists each failed test as `file:line`, project, status and error, with the file of each part and the
  names of the three artifacts. Open a trace with `npx playwright show-trace <trace.zip>`.
* **Tested**: `evidence.spec.js` (`--require-capture`: each part left out, a trace named in the report whose file is gone, the
  summary) and, on the real path, `evidence-real.spec.js` (a nested run that fails an assertion with the repository's settings
  keeps its parts and the check exits 0 with the summary; the same failure with trace and screenshot off exits 1 naming
  both). `--require-capture` checks `failed` only: a timeout or a killed worker is the flight recorder's (`EVIDENCE MISSING: kernel ring`).
* **The summary goes where `$GITHUB_STEP_SUMMARY` says** (root cause of the red `evidence-real.spec.js:384` in run 40820463902): the
  check appends the summary to that file when the variable is set, and prints it only when it is not. A job sets it, so the nested
  check inherited the job's variable, wrote the summary into the job's own step summary, and the case saw only `evidence: nothing
  missing in 1 report(s)`; on a developer's machine the variable is unset and the case passed. `evidenceCheck` in `evidence-real.spec.js`
  now gives each nested check a summary file of its own and reads it, so the case is the same in both places. A test that uses no `page`
  fixture (the evidence specs) has no screenshot, `page-dom` or `page-history` when it fails, so `--require-capture` names them
  missing for it; the job is red for the failed test in any case.
* **Research** (read 2026-10-29: playwright.dev/docs/api/class-testoptions, /docs/trace-viewer-intro, /docs/ci-intro). The
  documented `trace` values: `'on'` ("Record and keep a trace for every run"), `'retain-on-failure'` ("Record a trace for every run,
  but keep it only for runs that failed"), `'on-first-retry'` ("only for the first retry of a test"; the trace viewer page's example
  with `retries: 2` on CI), `'retain-on-first-failure'`, `'retain-on-failure-and-retries'`; `screenshot` `'on'` or
  `'only-on-failure'`; `video` the same set as `trace`. This suite has no retries, so `'on-first-retry'` would never record, and the
  config already has `trace: 'on'` and `screenshot: 'on'`, which keep what a failure needs: the capture was there, but nothing
  checked it and nothing named it. The settings stay. `'retain-on-failure'` would record the same and keep fewer files (the
  artifact holds the trace of every passing test today); that saving is a separate change. `video` was not added: the trace's
  snapshots hold the DOM at every action (searchable, with the console), a video holds pixels only. Playwright's CI guide uploads
  the HTML report with `actions/upload-artifact` under `if: ${{ !cancelled() }}`, 30 days; this job does the same with its own
  artifacts. The guide has no check that a failure left its trace, and Playwright has no option that fails a run for a missing one, so
  that check is ours.
* **Where it belongs**: the check and the summary are what every app running its suite through `gen-pwa test` would copy, so
  they move to pwa's evidence check with the rest of this tooling (bats-lang/pwa#260, after #233); the `upload-artifact` steps are
  workflow steps and stay in the app's `check.yml`.

## Ring reach: what a watchdog report's ring holds (quire#993)

Keyword: ring reach. A watchdog report keeps the whole ring (`LINES_KEPT`, and the spec compares `RING_LINES` with that constant), not its tail: 600000 lines were 1.24 s of the ring under four busy Playwright workers (484203 events a second, run 40705566021), so the futex wait of a thread held for 4 s or 10 s was not in the file and `lastWait` was null. What the file proves of the wait is decided by `ringReach` (`flight-recorder.js`), on three numbers in the ring's clock (CLOCK_MONOTONIC, `process.hrtime`):

* `waitBegan.notBefore`: the start of the scan before the one that first saw the thread blocked with its CPU ticks as they are now (it did not see the thread in this wait, or saw it use CPU), null when there was no scan before. The watchdog looks once before its first heartbeat, and the spec waits for that heartbeat before it freezes the renderer.
* `waitBegan.notAfter`: the time just after the read of the thread's syscall that saw it blocked.
* `ringStart` (the oldest event of any CPU) and `ringCompleteFrom`.

`'reaches'` when `ringCompleteFrom <= notBefore` (every CPU holds all its events from before the wait), `'misses'` when `ringStart > notAfter` (or no event), else `'unknown'`: the spec asserts the wait for the first, a null `lastWait` for the second, nothing for the third. `heldMs` (the report's) is not the rule: it is measured from the scan that saw the hold, after the wait began, and the ring ends at the pause, after it was measured. A report's `timings` say what the snapshot (the ring paused) and the analysis took.

Cost, measured (quire#993) on the code before #910, where `snapshot` read `trace` with the ring paused: a snapshot of the 4.9M-line ring of run 40705566021 (a synthetic trace file of that size, the real `snapshot` and `futexAnalysis`, 4 busy loops) took 5.5 s (the read, under the ring lock) and the analysis 9.2 s, with the longest gap between two heartbeats of the process that did both 1003 ms (the limit is `HEARTBEAT_STALE_MS`, 6 s). The snapshot read of #910 (the ring goes on recording) is not yet measured; the CI run on the ready head of #910 is where it will be.

## Ring hold: the monitor judges a stop by the heartbeat's own holders (quire#993)

Keyword: ring hold (removed by quire#910). A heartbeat used to read the holders of the ring's pause with its state; a capture no longer pauses the ring, so the heartbeat reads only the state, and a ring that is not recording after the monitor began is the ring's failure (ring snapshot).

## Inventory of the non-bats files of e2e/ and ux-review/ (#918, from #730)

Every tracked file of the two directories (190), by `git ls-files` on main. Categories (the rule of #646): (a) impossible in bats
today, (b) a dependency's own format or configuration, (c) ours and movable.

| Files | Count | Category | Why / ticket |
|---|---|---|---|
| `e2e/*.spec.js`, `ux-review/capture.spec.js`, `ux-review/shown.spec.js` | 106 | (b) | Playwright specs: Playwright runs JavaScript |
| `e2e/nested/*.case.js`, `e2e/nested/playwright.nested.config.js`, `ux-review/playwright.config.js` | 12 | (b) | Playwright cases and configuration formats |
| `e2e/global-setup.js`, `evidence-reporter.js`, `fixtures.js`, `preflight.js`, `stall-capture.js`, `press-record.js`, `flight-recorder.js`, `evidence.js`, `attempt-log.js`, `runner-load.js`, `blocked-process.js`, `quiet.js`, `relaunch.js`, `changed.js`, `page-history.js`, `storage-stub.js`, `ruler-on.js`, `layout-budget.js`, `fits.js`, `font-scale.js`, `page-margins.js` | 21 | (b) | loaded by Playwright itself (global setup, reporter, fixtures) or by a spec in the test process, which holds the page: the Playwright API is JavaScript |
| `e2e/helpers.js`, `walk.js`, `controls-shown.js`, `math-helpers.js`, `sync-devices.js`, `sync-stores.js`, `dropbox-server.js`, `replace-steps.js`, `legacy-library.js`, `ux-review/shown-measures.js` | 10 | (b) | helpers the specs import and call with their `page`; `dropbox-server.js` is the stand-in server a spec starts in its own process |
| `e2e/*-books.js`, `create-epub.js`, `create-stardict.js`, `zip-writer.js` | 31 | (b) | the books and files a spec builds and hands to the page, imported by the specs; no program of their own (`check.yml` calls `create-epub.js` once from `node -e`: #917 lists that step) |
| `e2e/evidence-check.js` | 1 | (c) | quire#1193: a program of its own, run by `check.yml` outside Playwright |
| `e2e/flight-tracefs.js`, `e2e/flight-watchdog.js` | 2 | (c) | quire#1194: root processes `flight-recorder.js` starts, outside Playwright; no capability bats lacks was found (files, `/proc`, a child with a timeout), so no (a) ticket |
| `ux-review/fetch-rendered.mjs` | 1 | (b) | a Playwright script (renders a page in Chromium), as `scripts/w3c-epub-tests-*.mjs` in #915 |
| `e2e/media-clip.mp3`, `two-books-narration.mp3`, `marker-font.ttf`, `calculus101-mathml-test.epub`, `old-libraries/9ce1ae3.json`, `ux-review/README.md` | 6 | data | test inputs and a note, not code |

No (a) row. Nothing here needs a capability bats lacks; quire#1194 may find one and then files it in the owning package.
