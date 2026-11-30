---
paths:
  - .github/**
  - scripts/**
  - tests/**
  - bats.lock
  - bats.toml
  - package.json
  - package-lock.json
  - playwright.config.js
---

# Quire CI

## CI is pinned

The rule that every input is pinned, and the relock, are pitboss's `ci.md`. Specifics:

* **The runner label** (#667): every job runs on `ubuntu-24.04`, written in each
  job's `runs-on` (quire has no reusable workflow to write it once in);
  `ubuntu-latest` moves with GitHub's default. The label moves by hand, in a PR of its own,
  when GitHub announces its successor. The build cache's key does not name it: bats stamps a
  `build/` with the C compiler's version, so a build made with another clang is dropped; an
  image's headers and libraries are not judged (bats#394, which holds bats#338 and bats#380; "Not judged yet" below) (#622).
* A publish never turns main red: until a lock names a package release, quire does not use
  it, so package releases publish first and the quire PR with the new lock follows.
* The relock moves a workflow pin with `RELOCK_TOKEN` (set in quire) and lists it as not
  moved without one. It moves each pin's `uses:` line, and with `pin-copies` in `relock.yml`
  (`bats-lang/pwa/.github/workflows/android.yml pwa-ref` and `.../play-release.yml pwa-ref`, area
  pwa-ref, #851) every `pwa-ref:` line of the files that call the pin to the same commit. The same
  holds for the text-lint pin: `bats-lang/repository-prototype/.github/workflows/text-lint-check.yml`
  is in `workflow-pins`, and `.../text-lint-check.yml tools-ref` is in `pin-copies`, so the relock writes the
  new commit into `text-lint.yml`'s `uses:` line and its `tools-ref:` line (#1048). `pwa-ref` repeats the pin because a reusable workflow
  cannot read its own ref, and pwa's workflows check pwa out at it; two copies of one commit
  drift at every relock unless one tool writes both (#821). So every `pwa-ref:` of `check.yml`
  equals the commit of its `android.yml@` pin and of its `play-release.yml@` pin (`play-internal`'s), and a `pwa-ref` line
  is a plain 40-hex value (a quoted or computed one is refused by the relock).
  `play-release.yml` is in `workflow-pins` and in `pin-copies` beside `android.yml`: both pins are
  pwa's main, so one relock moves them to one commit (before #851 it was called at its own commit,
  and its pwa-ref was `android.yml`'s, so the Play release ran two pwa commits). `e2e-setup` has
  no `pwa-ref` and is moved whole. The relock test that fails when pins of one repository drift is the `skew` job of repository-prototype's
  `relock-pins-test.yml` (keyword: relock heads, #494; `skew_check` on `tests/relock-pins/skew`: two pins of one
  repository and a `pwa-ref` copy for both, a stand-in `git` whose `ls-remote` answer differs at every call, one call
  required for each repository). The fixtures `tests/relock-pins/copies` test the rewrite of one pin's copies.

### The Android project's minimum SDK (keyword: android min-sdk, #1092)

`gen-pwa` calls pwa's `create_android_locked_min_sdk` with 29 (Android 10): below it the WebView may not decode
JPEG XL (quire#1061). Capacitor documents the level as the `minSdkVersion` variable of `android/variables.gradle`
(its update guide to Capacitor 6, "Update Android Project Variables": "In your variables.gradle file, update your
values to the following new minimums: minSdkVersion = 22"); `cap add android` writes the file. pwa owns the setting because only the
generator's `build-android.sh` runs between `cap add android` and the build (pwa#308, the owner's ruling on
quire#1092: pwa takes it as the only place that can). The script rewrites the `minSdkVersion` line and stops the
build when it is not there. The built app's level is not printed in CI (pwa's `android.yml` prints none); what a green `build-android` shows is that
the script found and set the line.

### The Android project's lock (keyword: android lock, #735)

`gen-pwa` writes the Android project with pwa's `create_android_locked`, whose `build-android.sh`
refuses to run without a `pnpm-lock.yaml` beside it and installs with `pnpm install
--frozen-lockfile`. The lock is quire's, `scripts/android/pnpm-lock.yaml`; `check.yml`'s `build`
job copies it to `dist/android/` after `gen-pwa`, and the `android` job's install fails when it
and the generated `package.json` disagree.

* **Moving it.** The plugin versions and commits come from bridge's table (the locked bridge
  version), so a PR that changes `bats.lock` or what `gen-pwa` writes into `package.json`
  regenerates the lock in the same PR, and runs the same CI. In a clean directory holding
  `dist/android/package.json` and a `pnpm-workspace.yaml` of `nodeLinker: hoisted`, with the pnpm
  of `dist/android/fetch-pnpm.sh`: `corepack pnpm@<its version> install --lockfile-only`. Commit the
  file it writes, unedited.

### The compiler's cache (#460, #622)

A pull request's jobs restore what bats kept in the newest earlier run
(`.github/actions/build-cache`, `actions/cache` pinned by commit) and save theirs once the
job passed. **The key is a locator, not a judgement.** It is `quire-<name>@<commit>` (a GitHub
cache is immutable, so each save needs a new key), and a restore takes the newest cache of the
name (`restore-keys` `quire-<name>@`; the `@` ends a name, so `static` never finds
`static-memo-rest@...`). It names no pin, no runner image, no hash of `bats.lock`, `bats.toml`
or the sources, and no number a developer bumps. What a restored `build/` is trusted for is
bats's judgement, by the mechanisms below.

* **What bats judges** (bats's CLAUDE.md and `.claude/rules/`, by mechanism):
  * `build/.bats_stamp` (`stamp.md`): bats's own inputs, patsopt's toolchain (the cksum listing
    of `bin/patsopt`, `prelude`, `libats`, `share`, `ccomp`), the C compiler's version, target
    and the environment clang reads, the flags, and the target and mode. A `build/` whose stamp
    differs is dropped at start, with a line saying what differs.
  * Each module in build mode (`build-freshness.md`): its `.bats` source by sha256 (`<dats>.src`),
    its closure key (the files patsopt read, as in check mode, `check-memo.md`), `build/.sats_changed`, and each object by the sha256 of its C and its
    profile.
  * Each module in check mode (`check-memo.md`): the files patsopt read for it, by size and
    sha256, and the names of the `.sats` and `.hats` under `build/`. Nothing is judged by time.
  * `bats_modules` (`lock.md`): a package copy is held only when its `.bats-version` stamp gives
    the locked version and archive sha256; a mismatch is fetched again. The closures above see
    the files of those packages.
  * Validation records (`validated.md`): keyed by each file's sha256, bats's inputs, the listing
    of `bats_modules`, the package's unsafe flag, and, for `#use` records, the file's bytes.
* **Not judged yet.** A change to one of these is not noticed by any stamp, key or record above,
  so a restored `build/` keeps what it made from the old one:
  * the system headers the C includes (bats#338, closed on 2026-10-20 as broken into bats#394, still open; none of the pieces is in the pin 2ea56e1 or in bats main d3c0791): the stamp's `cc` line is clang's version,
    target and environment, not the headers;
  * the system libraries that patsopt and the native link load, libgmp among them (the stamp's
    `patsopt` line is the cksum of `bin/patsopt`, not of the libraries it loads; bats#380, closed as broken into bats#394 the same way);
  * `bats.toml`: the rules name only its version and constraints (`lock.md`), its unsafe flag
    (validation records) and its dependencies (the listing of `bats_modules`); no rule says what
    else in it reaches the build (bats#381).
  A new runner image is judged only through what is listed here: clang's version, target and
  environment are stamped, its headers and libraries are not.
* **The fixtures' memo** (bats#303): `bats fixtures` keeps each static fixture's result, keyed by
  the toolchain's stamp, the snippet, the module with it in and every file patsopt reads for
  the module, and serves it only when all are as they were. `--cold` (run.sh's first argument,
  not `BATS_COLD`, which would also make every check cold) serves none and audits what it would
  have served. A snippet is never kept when it names `load` or `include` (it may read a file):
  `reject/export-unmatched` does, inside `ExportedByDownload`, so it runs in every restored job
  until the pin has bats#433 (bats#432).
* **Paths**: bats takes the checkout's path out of the C (bats#250), so a cache is valid
  anywhere. `QUIRE_STATIC_WORK` (CI: `$RUNNER_TEMP/quire-static`) is the directory
  `tests/static/run.sh` works in. It stays a fixed directory because the save step names the
  directory it keeps (`app/build`, `memo`), and a `mktemp` one has no name the save can know.
* **What is cached**: the `build` job caches `build/`, and the checked app's `build/` under the
  one name `static`. A static job caches its memo under `static-memo-<group>`.
* **The checked app (keyword: checked app, #974)**: `static` has `needs: build`. `build` runs
  `tests/static/run.sh check` (a copy of the checkout in `$RUNNER_TEMP/quire-static/app` and
  `bats check` of it) before `bats build`, restores and saves the `static` cache for it, and
  uploads `app/build` (hidden files included: `.bats_stamp`) as the artifact `quire-app-checked`.
  Every group that needs the compiler downloads it to the same place, on every event: a push to
  main and the nightly run restore no cache, so `build` made it from nothing. The artifact is a
  locator as the cache is: the group's own `bats fixtures` (and its `check` member) judge it by
  bats's stamp and memo and check what differs. A module that fails `bats check` therefore stops
  `build` at that step (about a minute into it) and the groups do not start, where each of them
  used to fail on the same line. **Exactly one failed job** (the ticket's test): the step has
  `continue-on-error`, every later step of `build` is skipped, `build` ends as a success with the
  output `app` (the step's outcome), `static`, `e2e` and `android` run only when it is `success`,
  and `check` (the required status) is the one job that fails, by a step naming the check. Research:
  a skipped required check passes (GitHub, troubleshooting required status checks: "Successful check
  statuses are `success`, `skipped`, and `neutral`"; a job skipped by a conditional "reports Success"), so the aggregate cannot simply be
  skipped while `build` fails unless `build` is itself a required status of the ruleset (an admin's
  change, in #974); a job's `needs` result is `skipped` for its dependents when it fails, and `if:
  always()` is what makes an aggregate run. Hence one red job needs the failing step not to fail its
  job, as here. `check` and `build` never share a `build/` (check is mode 2 and 3,
  build 0 and 1).
* **Who restores**: a pull request and the merge queue's group (#586: restoring main's cache
  keeps its build job near 3 minutes, where cold it took 13 of a 60-minute window). Main's push,
  the nightly run and a dispatched relock restore nothing (the static jobs pass `--cold`), so
  every state of main is checked from nothing, except a push whose commit the merge queue's
  run passed (queue-passed, #882): its static groups and e2e end after their first step, `build`
  still builds cold, and the nightly run checks the state from nothing; that state is the base the pull requests' caches
  start from (GitHub gives a pull request and a merge group its base branch's caches; a pull
  request's own are readable only by it). A bug of bats's incremental logic that passes a PR
  therefore shows on main or in the nightly run at the latest. A cache is saved only by a job
  that passed.
* **Sharing**: jobs of one run start together, so none sees what another saves; the gain is from
  the previous build. A key is a name plus the commit and a save of it is immutable, so one name
  is saved by one job: the `static` build (the groups take it as an artifact, #974) only by the `build` job, and
  each group saves its own `static-memo-<group>`. Two jobs saving one key print
  `Cache save failed` (seen in the run of #750). Caches are immutable, 10 GB per repository, evicted
  by last access and after 7 days.
* **Research** (what others do): Swatinem/rust-cache, ccache, sccache and Bazel key on the
  inputs because the tool computes them. Keying on the lock is the common choice where the tool
  does not see a dependency's content; bats does, so quire's key does not.
* `BATS_CACHE_DIR` (bats#250) is not used in CI (#499): a PR's `build/` restore already holds
  what it would hit, cc still runs for every module on a cache of patsopt's C (a checked tree at
  another path took 229 s against 355 s cold), and it would only speed up main, which is cold on
  purpose.

### Static fixtures

A fixture is a snippet put into one module (`file`, before the line `before`) of a copy of the
app that was checked whole; `bats fixtures` runs it. A reject fixture's `expect` names the
function, the snippet line patsopt reports and patsopt's error word for word, and passes only when
that is the one error, in that module, at that line, inside that function; an accept must check.
A fixture whose memo entry is unchanged costs nothing, else about what its snippet changes (a
changed `#pub` declaration re-checks what depends on it).

A fixture finds its edit by a marker (keyword: fixture anchors, #983): `before` is a line `(* fixture: <name> *)`
that exists in the module for that purpose, or a code line such as a function's name, never a comment's prose
(a reworded comment, or a keyword added to it, would break every fixture that anchors on it). The marker sits
directly above the place the snippet goes. `tests/static/anchors.py` (in `checkers`, with its own accept and reject
trees in `tests/static/anchors/`) refuses a `before` that is a comment with no marker, one that is a line inside a block comment (a continuation
line, found by reading the module's `(* *)` nesting; its tree has a `comment-continuation` reject), and one that no
line of its `file` equals. It is Python as a stopgap (bats's `fixtures` cannot judge a `before`): bats#577 moves it.

A reject fixture about a nonexhaustive match names the one constructor it is about (keyword: fixture among, #984): its
`expect` is `function <name>`, `line <n>`, `pattern match is nonexhaustive:` and `among <Constructor>` (bats#573, in the
compiler since the pin of 2026-10-29), written as patsopt prints the constructor, and its snippet is a match with one arm of
another constructor (nothing spells out the datatype's other constructors, so adding one breaks no fixture). The expect is
written by hand in that form: `bats fixtures --bless` writes the full error, which is the form this removes. A nested
constructor keeps the arms that make patsopt print it (`Fixed(Grey())` needs the other `Fixed` arms). `tests/static/among.py`
(in `checkers`, with its trees in `tests/static/among/`) refuses an `expect` that says `pattern match is nonexhaustive` in any
other form: constructors listed line for line (one or several) or more than one `among` line. Python as a stopgap, as anchors.py
is (bats's `fixtures` accepts both forms and cannot refuse one); it is deleted with anchors.py.

### The solver fixtures written from the sources (keyword: solver fixtures, #837 to #841, pieces of #594)

`tests/static/solver.py` runs the files of `tests/static/solver/{accept,reject}/` with the machine's
patsopt (CI's is the infinite-precision build). A reject fixture has a `.expect` beside it, one block for
each error patsopt prints (`line`, `function`, the error with its variable numbers as `_`), and passes
only when the errors are exactly those; one without it fails. `solver.py --record` writes the files to
read and commit. patsopt reports the first unsolved constraint of a file only, so a fixture holds one
false claim.

* **Written from the text, not retyped.** `tests/static/proof_sources.py` reads the declarations of
  `src/*.bats` and of the locked packages' archives (array, arith, css: `PROVIDERS`) and writes a
  declaration with what it uses as a `.dats` needing the prelude only. Four generators use it, each
  with `--check` (run by `run.sh`'s `solver` member): it writes the fixtures again and fails when a
  committed one differs, is missing, or belongs to nothing, so a changed lemma, dataprop or constant
  changes its fixture or fails the check. Each writes the unchanged text to `accept/` as the control, so a
  rejection is the change's and not a typo of the copy.
  * `gen_luminance.py`: the `prval L_<rrggbb>` constants of `src/palette_proofs.bats` (60), the low
    and the high bound of each plus one.
  * `gen_lemmas.py`: the lemmas that conclude `FALSEP()`, an `EQFD`, a tuple or a bare existential, which
    `mutation_check.py` makes no mutant of: the lemma under a statement that is false (a guard shifted
    so that the premises can both hold, or the conclusion changed).
  * `gen_guards.py`: each atom of the guard of each dataprop constructor of `src/`, shifted by one
    in a probe that states the constructor under the weaker guard (`--list` prints them), a probe that the
    guards hold of some values (also css's HUE, SATNEAR and CONTRAST), and an accept control for each
    dataprop. FALSEP's constructor, whose two atoms exclude each other, is `falsep-made-at-*`.
  * `gen_vacuity.py`: the contexts `proofs_audit.py` flags (below).
* **The audit's verdicts** (`tests/static/proofs_audit_verdicts.txt`). Each HIGH row of
  `proofs_audit.py` over `src/` and over the locked packages (`--lock bats.lock --repository`) is
  keyed by scope, file, the declaration it is in and its kind, and names the reject fixtures that put a
  false claim in its context. `--fail-on high` fails for a HIGH row with no verdict, a fixture that is
  not there, or a malformed line, and `run.sh` runs it (`checkers`); `proofs_audit_test.py` injects
  the row. A relock that adds a HIGH row to a package fails there until its verdict is written: the
  verdict is the decision that the new context was looked at. A proof construct is a line that begins a proof
  and the lines it holds (a `prval` in a function body no longer makes the rest of the function
  proof). The reasons a fixture shows a context is not contradictory: a probe `[t == t + 1] void` in the
  branch (the division terms and the hypotheses are in the context), the proof's result one more
  (rejected at the cast, which has every division of the body in it), or, for a function with no copy
  (`implement`, `fun`), the same claims written by hand (`vacuity-by-hand-*`).
  A guard written as a `stadef` (sha256's `cube_fraction_*`, `sqrt_fraction*`) is not unfolded where its arguments are
  variables, only where they are literals, so its fixtures call the guard at the literal word of the first constant
  (accept) and at the word one off (reject); the array `iarr_*` rows are the int range, with a `[1 == 2]` probe and the
  largest int plus one (#876).
* Python, as every `tests/static` checker: they extend and import `proofs_audit.py`, `mutation_check.py`
  and `solver.py`, which read text and run patsopt, before any bats program is built.

### The merge queue (#586)

A PR in the queue is tested as a group (a commit of main plus the PR and the
entries ahead; `check.yml` on `merge_group`) and is **removed when the run has
not finished within 60 minutes**, even if it passes a minute later. The group
restores main's build cache; the long pole is the slowest static group. A
change that would make its own group longer than about 45 minutes is sharded
first (the mutation check is, below).

* **No more than two entries in the queue at a time**; the next goes in when one has
  merged or been removed (five at once wanted more runners than the pool has,
  and nothing merged for 3.5 hours).
* **Superseded runs are cancelled**: GitHub rebuilds the groups behind a
  removed entry and leaves the old runs queued. `check.yml` cancels a group's
  run on the group's `destroyed` event, and `supersede.yml` (#620) cancels the
  older runs of the same PR on `checks_requested` (the file's header says
  when).
* Where an entry is: the PR timeline (`added_to_merge_queue`,
  `removed_from_merge_queue`); `auto_merge` empty means enqueued or removed.

**Why a merge-queue entry is removed (keyword: queue-removal).** An entry leaves the queue for one of two
causes, and the `merge_group` runs that read `skipped` or `cancelled` beside a removal are never the cause:

* The `destroyed` merge_group event. GitHub sends it for a group it throws away (an entry removed, a group
  rebuilt). `check.yml` listens for it (`types: [checks_requested, destroyed]`) only so that its run joins the
  concurrency group of the run it ends and cancels it. Every job of that run carries the false `if`
  `github.event.action != 'destroyed'`, so the whole run reads `skipped`, `plan` included. A `skipped` queue run
  is therefore the end of a group, and the run it cancelled reads `cancelled`: neither says why the entry was
  removed.
* The 60-minute window. The queue removes an entry whose required checks have not all passed 60 minutes after
  it was added (the queue's checks timeout, 60 minutes by default). The timeline shows it as about 60 minutes
  between `added_to_merge_queue` and `removed_from_merge_queue`, with `auto_merge` empty after.
  A group whose jobs waited for runners, or a push run of main that took the runners for the commit the queue
  had just tested, spends the window.

Read the cause from the PR timeline first: the minutes between the two events (about 60 is the window), then the
failed job of the group's run (`failure` in `check`). A removal with another cause is a ticket of its own.

The static groups (`tests/groups.json`) are balanced by measured time (#618):
`build` pays the app's cold check once, and every group that needs the compiler
starts from the `build/` it made (keyword: checked app, #974), so a group pays
its members (a reject is seconds, an accept a minute or more) and what bats
checks again of that `build/`. A new fixture goes in the group with the
least member time; `scripts/ci-groups.py` fails a spec or fixture in no group
(or two), so a new one that is not in a group fails CI instead of never
running.

### Node's packages (#637)

Both jobs that use Node install it with pwa's `e2e-setup` action (called by
commit; `npm ci`, retried on a dropped connection, Playwright checked against
`playwright-minimum`). Quire holds no install logic of its own (CLAUDE.md, "Pipeline and tooling improvements belong in bats or pwa").

The owner ruled that every pin moves from the relock and that no bot opens a pull request (pitboss's `ci.md`); #996 moves these two to the relock and deletes `.github/dependabot.yml`. Until it does, which tool moves which pin here (#760): Dependabot
(`.github/dependabot.yml`, weekly, `cooldown` 7 days) moves the npm versions and `package-lock.json`
of the root `package.json`.

One pull request for every update (#795; the first run had opened eight at once, each a whole
`check` run, and `qsweep pressure` held every push and merge): the file defines one top-level
`multi-ecosystem-groups` group, `dependencies` (weekly, `patterns: ["*"]`), and the `npm` and
`github-actions` entries join it with `multi-ecosystem-group: dependencies`; the `cooldown` and the
`bats-lang/*` ignore stay on their entries. The docs: a plain `groups` rule is per ecosystem ("You
must configure groups per individual package ecosystem",
https://docs.github.com/en/code-security/tutorials/secure-your-dependencies/optimizing-pr-creation-version-updates),
and `multi-ecosystem-groups` is the key to "Define groups that span multiple package ecosystems to
get a single Dependabot pull request"; "Updates across multiple package ecosystems in the same group
are combined into a single pull request", and it "Require[s] the `patterns` key", `["*"]` meaning all
dependencies (https://docs.github.com/en/code-security/concepts/supply-chain-security/multi-ecosystem-updates,
https://docs.github.com/en/code-security/reference/supply-chain-security/dependabot-options-reference).
The docs' examples are docker and terraform and name no npm and github-actions pair, so that one PR
holds both is shown by the Dependabot run after the config merges (the readings are on #795), not by
the docs. If it opens two, the fallback is `open-pull-requests-limit: 0` in each entry and the
updates carried by the relock PR (a ticket in repository-prototype first).

That is the only `package.json` in quire: `ux-review/` has none, and its
Playwright config runs on the root's install. A Playwright bump brings the Chromium its version
needs. The docs: "Each version of Playwright needs specific versions of browser binaries to
operate." (playwright.dev/docs/browsers), so the browser moves with `@playwright/test` and no
browser is pinned by hand in CI. A bump is a pull request like any other and runs the whole e2e
suite; a pixel or timing difference it shows is a finding to fix, not a test to relax. The floor
`playwright-minimum` (1.58, the fake clock) stays where it is. Dependabot's documentation names
`.github/workflows` and the root `action.yml` for github-actions, and not the local composite actions
(`.github/actions/build-cache`, which pins `actions/cache`): whether those are read is
shown by the first Dependabot run, not by the docs. The hand-pinned Chromium of `ux-review/` is #761.

### The mutation check in CI (#594)

The fourteen proof modules in `tests/static/mutation_modules.txt` are hours of
mutants, too long for the required `check` and for a merge queue window. So:

* **No mutation job over about 25 minutes on an idle pool.** A module is split
  into parts (`mutation/crc-part2of5`, listed in `mutation_modules.txt`, read
  by `scripts/ci-groups.py` and `run.sh`): `mutation_check.py --shard I/N`
  takes the I-th of N parts of the selected lemmas, balanced by mutant count
  and the same on every machine.
* **A PR selects by its diff** (`scripts/ci-groups.py affected <group> <base>`;
  a job with nothing ends after its first step). `QUIRE_MUTATION_BASE` makes
  `run.sh` pass `--diff`: only the lemmas the diff touches, those that mention
  a name a changed line declares, and every lemma of a module whose diff is
  outside all its lemmas. A push to main and a dispatch run none of it.
* **A change to the solver, its pin (bats's setup action) or its fixtures
  selects everything**, sharded. **A change to the checker alone**
  (`mutation_check.py`, `mutation_test.py`, `mutation_modules.txt`,
  `mutation_known.txt`, `proofs_audit.py`) selects the modules marked `smoke`,
  whole. Groups, workflows and notes select nothing.
* **Nightly, in full** (`.github/workflows/mutation.yml`, on main, from
  nothing, an issue opened when a group fails): it has what a diff cannot see
  (a relocked package whose lemmas a proof calls, a compiler move). A vacuous
  lemma that gets in is found within a day, not on a red main.
* Diff on pull requests, full on a schedule is what Stryker's incremental
  mode, PIT and cargo-mutants' `--in-diff` do (all say a diff is not a
  substitute for a full run).
* `timeout-minutes` 120 (the nightly's 150) is a backstop under the patsopt
  caps, so a runaway proof fails with its module named.

### Only the groups a change can affect run (#619)

The `plan` job decides, once, from the PR's diff, which e2e groups and static
members the change can affect (`scripts/ci-groups.py plan <base>`, the table
`RULES` in `scripts/affected.py`, first match wins; its docstring says what
each kind selects) and prints each path's reason in its summary. Rules:

* **A group with nothing selected is a job that runs and ends after its first
  step**, so `check` is unchanged (it rejects a skipped job). Not a workflow
  path filter: GitHub leaves a required check "Pending" for ever then.
* **Fail closed**: a path no rule names, a diff that cannot be read, an empty
  diff, a deletion under `e2e/` select everything. The guideline files (`CLAUDE.md`,
  `.claude/**`, and `text-lint.yml` and `guidelines-lint.yml`, which the test of the lint reads) select the `checkers` group only (`tests/static/guidelines.py` reads them,
  #751), and nothing else. A merge queue's group, a push, the nightly run and a dispatch run
  every group; the mutation groups keep their own rule.
* A new path, spec or fixture kind needs its rule: `tests/static/affected_test.py`
  (in `checkers`) tests the table on `tests/static/affected/cases.json`, that
  every spec and fixture is selected by a change to itself, and that a rule
  selecting nothing is named by nothing that could read the path. Tested, not
  proved: a spec that builds a path from pieces is not seen.
* The rule is Python in `scripts/` because it runs in the plan job, before any
  compiler exists.
* **The plan never skips `build` or `android`, by decision (#656).** `build` runs for every
  PR, and `android` for every PR whose app passed its check. The plan has no
  entry for them and they read none, so a missing or malformed entry cannot
  skip them. `android` is a call of pwa's reusable workflow, and a skipped
  caller starts none of that workflow's jobs: the required contexts
  `android / build-android` and `android / smoke-test` would never be
  reported and the PR would wait for ever (GitHub's troubleshooting page: a job
  skipped by a condition reports success, but "avoid requiring workflows that
  can be skipped"; community discussion 29825 has the nested context left
  unfulfilled). `android` needs the `build` artifact, so `build` runs too.
  Its one `if` is `needs.build.outputs.app == 'success'` (keyword: checked app, #974):
  when the app's check failed, `build` uploaded nothing for it, and the contexts
  it leaves unreported hold nothing back, because `check`, the required status,
  fails in that run. Letting the plan skip them waits for the required checks to be `check` alone, and for
  `check` to need `android` (today it needs `plan`, `queue`, `build`, `static` and
  `e2e`; only `play-internal` needs `android`), a change of the branch
  protection that is an admin's;
  tested: `Workflow` in `tests/static/affected_test.py`.
* **A draft PR runs `plan` and `build` only (#939, #978, keyword: draft).** `check.yml` has `types: [opened,
  synchronize, reopened, ready_for_review]` (GitHub's default three plus the transition to ready,
  so marking ready runs the whole check on the head). `plan` (the grouping check) and `build` (`bats
  check` of the app and the PWA, under 15 minutes) run on every push to a draft; `queue`, `static`, `e2e` and
  `android` carry `github.event_name != 'pull_request' || !github.event.pull_request.draft` (beside the
  app's check having passed, #974) and are skipped. `check` runs on a draft too and asks for `plan` and `build` only (the step "Plan and
  build passed", with a summary that says the rest was not run), so a draft head has a completed
  `check` run. Research for the choice: a skipped job counts as passed for a required check (GitHub's
  troubleshooting page), so a skipped `check` would read the same as a green one while reporting nothing;
  a `check` that ran and passed two jobs says what it did, and a draft cannot merge in any case. The
  draft and the ready runs of one head do not cancel each other (the concurrency group names a draft
  run), so a ready head's newest `check` run is the whole check. A draft's green `check` is enough for the
  Plan to be reviewed and never for a code review: the reviewer starts a code review on a PR that
  left draft, with every check finished and green (reviewer.md; `qsweep` prints
  `WAIT-FOR-CI` for a head with no completed green `check`). `guidelines.py --github` (the `guidelines-lint`
  status) refuses a review that approves a head whose newest `check` run is missing, unfinished or
  not green. Push, `workflow_dispatch`, `schedule` and `merge_group` are unchanged. Libraries: the
  condition is repository-prototype#525, their callers' types the tickets of #939.
* **A push of a commit the merge queue passed skips the static and e2e groups (#882, keyword:
  queue-passed; pwa#215).** `check.yml`'s `queue` job calls pwa's `queue-passed` action by commit
  (the relock moves its pin: `relock.yml`'s `workflow-pins`) and outputs `skip`, `run_url` and
  `reason`. The action decides by the commit alone (a `merge_group` run of this workflow, same
  `head_sha`, `success`) and gives `skip=false` for every other event, so a schedule run, a
  `workflow_dispatch` and a pull request run everything. `static` and `e2e` read `skip`: on `true`
  a group is a job that runs and ends after its first step, as an unaffected group does (a skipped
  job would fail `check`). `build`, `android` and `play-internal` never read it, so the AAB that
  goes to Play is built and signed in the push run. `check` needs `queue`, prints its reason and
  writes its `run_url` to the step summary. Tested: `Workflow` in `tests/static/affected_test.py`.
* **The merge queue's group runs everything, by decision (#656).** Its diff
  (against `HEAD^1`) is one PR's, so a selection by it would be the PR's own
  and would miss what two PRs do together, which is what the queue is for
  (the "not rocket science" rule: what reaches main passed the whole suite,
  as rust-lang's bors runs the full suite on the merge commit and a limited
  one on the PR, rustc-dev-guide, "Continuous integration"). GitHub also needs
  the required checks to report on `merge_group` (it does). The cost is the
  queue's 60 minutes, which the groups' balance keeps (#618); the PR's run is
  where the selection saves.

### Workflow files: comments, and the reasons they used to carry (#728, keyword: workflow comments)

The files of `.github/workflows/` and `.github/actions/` keep their comments few. `tests/static/guidelines.py` (the `checkers`
group, `lint_workflow_comments`) fails a step with more than one comment line (above it or inside its `run`), a file with a
fifth or more of its steps commented, a comment block of more than one line, and a header of more than five lines. A
comment says what its step's name does not, in one line, with no history: the issue holds the history. The reasons that
were comments are here, by file; each is still true, and a step that needs one names its keyword.

**check.yml, triggers and run.** `ready_for_review` is added to the default types, so the move from draft to ready starts
the whole check (a draft runs `plan`, `checked` and `build`, and `check` asks for those three; #939, #978, keyword: draft).
`merge_group` listens for `destroyed` (undocumented by GitHub, delivered) only to cancel its group's run (#586).
`workflow_dispatch` is how the relock starts it on `relock/<date>` (a pull request opened with `GITHUB_TOKEN` starts no
workflow). The nightly run is a check from nothing: pull requests and the queue restore the compiler's cache and a push
to main builds cold, so only this run does not depend on a cache, with the day's toolchain. A push to a pull request
cancels the run of its earlier head; a merge group's run is cancelled only by its own `destroyed` event, because GitHub
rebuilds the groups behind a removed entry and leaves the old ones queued (six stale runs held the pool on 2026-10-15);
a group's runs are keyed on its ref, so a `destroyed` run joins the group of the run it ends, cancels it and does nothing
itself (every job is skipped for it); push and dispatch runs are keyed on their own sha and are never cancelled.

**The upload retry (keyword: upload retry, #1109).** A GitHub service error fails an upload after its own 5 attempts. The
first upload of an artifact the later jobs need goes on as a failure and a second follows after the wait; the attempts
and the wait are written once, in the top-level `env`, and `guidelines.py` refuses a step with its own. Uploads of
`build/` and the Android project set `include-hidden-files` (`build/.bats_stamp`, which bats judges the build by, and the
project's `.nvmrc` and `.java-version`).

**Jobs.**
* `queue` (area: queue-passed, pwa#215, #882): a push to main of an entry the queue's group tested skips the static and e2e
  groups and says why. pwa's action decides by the commit alone (a `merge_group` run of this workflow, the same `head_sha`,
  success) and gives `skip=false` for every other event, so a schedule run and a dispatch run everything. `build`, `android`
  and `play-internal` never read it: the AAB that goes to Play is built and signed in this run. The queue run's number is the
  last path segment of its URL (memo transfer, below). Its `uses:` is pinned like the other pwa calls and moved by the relock.
* Job clock (keyword: job clock, #1113): the first step of each job stores the start and the last prints `job took N s`.
* `plan` checks out two commits (a pull request's checkout is the merge, its first parent the base the change is compared
  with). Every e2e spec and static test is in exactly one group of `tests/groups.json`, or it fails. What each group runs is
  decided once, from the pull request's own diff (#619). A pull request runs the groups its change can affect
  (`scripts/affected.py`: a path it does not know selects everything); a push to main and the nightly run are whole, and
  so is the merge queue's group, which has a base too: it is the whole check of the combination about to reach main, not a
  second selection by one pull request's diff (keyword: merge queue, #656); the mutation groups keep their own rule, which
  takes the group's base.
* `checked` (keyword: checked app, #974): the app is checked once, beside `build`, never skipped by the plan; its history
  is whole because the version code counts the commits (#989); the cache is saved only after the check passed, since a
  cache holds no failed build. `build` also takes the whole history (the version names the head, #219).
* `build` (keyword: quire-android artifact, #656): the app and the PWA, built once. It reads the committed Play app signing
  SHA-1 from `scripts/sync-clients.env` for the `android` job to compare with the upload key's. A pull request and a merge
  group restore the newest compiler cache and main builds cold (#460). The OAuth client IDs `sync-clients.sh` writes are
  public and committed in `scripts/sync-clients.env`. The Android project's lock goes beside it (keyword: android lock,
  #735, pwa#131). pwa's `android.yml` (pwa#136, #254) reads Node's and Java's versions from the project's own `.nvmrc` and
  `.java-version`; the locked pwa package does not write them yet, so they are committed beside the lock (keyword:
  version-file). The app's probes go beside the project's `smoke-test.sh` (keyword: android-smoke, pwa#267, #1030). The same
  commit always gives the same version, whatever the clock or time zone (#219). The icons the manifest names and the EPUB
  intent filter are checked in "Verify PWA output". "Make the book to share" is the book the smoke test opens the app with.
  The PWA and the Android project are uploaded for the Android jobs and the e2e groups, which add the home page
  themselves (the Android project never holds it). The generator is uploaded because its `test` runs the e2e groups'
  suites (#499). `e2e-setup` (pwa's action, quire#637) gives Node's packages, retried and cached, and the Playwright
  browsers, which the WASM smoke tests do not need and which are restored from the cache. The native test steps are the
  record codec (#354: the checksum's check value, the edge of 32 bits, damage to every byte, fuzz), the CSS font-size reader
  (#431), the EPUB CFI module (#901: the specification's examples, epub.js's and KOReader's CFIs, every position of
  generated chapters), the review churn command (`tools/review-churn`, #884) and the capped layout waits of the e2e helpers
  (`tests/layout-cap/check.mjs`, #600, in node with a fake page). The compiler cache is saved after everything passed.
* `static` (`tests/static/run.sh`): the app's check, the checkers and the fixtures in groups side by side, each on the app
  `build` checked (`quire-app-checked`, #974); bats judges that `build/` itself, so a group's `check` member is a check of
  what it was given. `actions: read` is for the queue's memo, downloaded from its run on a push to main. The mutation group of a
  change to `crc.bats` is the longest (keyword: mutation, #594), hence `timeout-minutes: 120`. The plan's selection (#619):
  no member ends the job after its first step, and only `checkers` (python) needs no compiler, so there is no
  `BATS_REPOSITORY` for it; a commit the queue passed runs no member (#882). A group the plan does not name fails the
  job, and is never read as nothing selected (#656). The mutation groups run only the lemmas the pull request's change can
  have made vacuous, and nothing when it touches no proof; the scheduled `mutation.yml` has all of them. What bats keeps of
  the static run lives in `QUIRE_STATIC_WORK`: the app's `build/` (every group takes it, on every event) and the fixtures'
  memo, the group's own (#622); bats judges both itself. A run that restores nothing (a push to main, the nightly run, a
  dispatch) passes `--cold`, which audits the memo instead of serving it. Memo transfer (keyword: memo transfer, #1113): the
  queue's group uploads its memo (`static-memo-<group>`), and the push to main of the same commit takes it from the queue's
  run and saves it, so main's memo is the one the queue tested.
* `e2e`: the groups by area, each on the PWA built once. The plan selected a spec of the group or not (#619); only the plan
  saying exactly `false` skips the job's steps, and the test is on the JSON text because a group the plan does not name is
  `null`, and `null == false` is true in an expression (loose comparison, both are the number 0): a group with no entry
  runs (#656). The generator is downloaded because an artifact keeps no file mode. The home page is added as `deploy.yml`
  publishes it, for the test that the service worker leaves it to the network. `e2e-setup` puts the Playwright browsers
  in one directory (`PLAYWRIGHT_BROWSERS_PATH`); 1.58 is the least Playwright the suite may run on, since its fake clock
  needs it (keyword: the fake clock); a font with Japanese characters comes from pwa's cache because the vertical book's
  shots are empty boxes without one (quire#359, #932; `vertical.spec.js` checks it). The filters of "Run e2e tests" must
  name exactly as many files as the group lists. The run is through `gen-pwa test` (pwa#82, #499): `dist/pwa` served at a
  port the kernel picks, the tests that measure time (tagged `@serial`) alone on one worker first, then the others, each
  run's JSON report in the timings directory (`serial.json`, `parallel.json`).
  The evidence check (keyword: failure capture, #575, #1008) names a red whose evidence is missing as its own failure, the
  one to fix first: a test that failed with EVIDENCE MISSING, a timeout that left no kernel ring, a failed test without its
  trace, screenshot, DOM and console; it is a STOPGAP with the rest of the evidence tooling and moves to `gen-pwa test`
  with pwa#260. The AddressSanitizer step downloads Chromium's public build (pinned by file and SHA-256: position 1625077,
  Chromium 149.0.7827.0, the branch of the headless shell the suite runs; the server's md5 was checked against the
  download) and runs the app's first screen: a memory error in the browser is named where a release build hangs or dies
  later (#575). It is a STOPGAP that belongs in pwa's `e2e-setup` (pwa#132), where #1049 (the step's disk and time limits)
  moves with it: the runner's disk was full after the whole e2e run ("No space left on device", a stalled download), the
  extracted browser is about 4.4 GB, so the step shows `df -h /`, frees the image's toolchains the suite never reads (.NET,
  Android SDK, GHC, CodeQL), and fails, naming the numbers, unless more than 2 GB is left once the browser is unpacked;
  curl has time limits for each attempt and the step has a timeout. Every run keeps each test's time per project and spec
  (#461), so the groups are balanced by measurement: sum `duration` of the report's tests by spec file (`tests/groups.json`).
  The stall captures (#244, #254) are also in the screenshots and are uploaded apart so they are found at once, with a
  failed test's `runner-load.json` and `page-timing.json` (#600, #715); the watchdog's heartbeat is always there, so an
  upload with nothing to send means there was no watchdog: an error, not an ignore (#575). The cores of a renderer that froze
  (`e2e/stall-capture.js`) are written, gzipped and capped only when a page froze, so a run without one uploads nothing;
  their retention is short because a core holds the renderer's memory, which here is the fixtures' own pages and books and
  the app, never a user's data.
* `check` is the one check main's branch protection requires: every group passed (a group skipped or cancelled is not a
  pass). A group the plan showed unaffected (#619) ran and ended after its first step, so it passes as itself, and the
  plan's selection is printed beside the results, with the reason of each path in the plan job's summary (as the aggregator
  printed it before repository-prototype's `check-aggregate`, #328, called by commit; it fails for a job missing from
  `needs`). "The app passed its check" fails here because `build` goes on to the end as a success, so this is the one failed
  job of the run (#974). Why the groups did not run again is printed from the queue run that passed the commit; this job
  has no compiler, so the shell that already prints is the avenue. A draft head has a completed `check` run a reviewer can
  read: it asks for `plan`, `checked` and `build` and says so in the summary (#978).
* `android` reads nothing of the plan and its one `if` is the app's check: a skipped job that calls a reusable workflow starts
  none of its jobs, so the required contexts `android / build-android` and `android / smoke-test` would never be reported
  and the pull request would wait for ever (GitHub: "avoid requiring workflows that can be skipped"; #656). When the
  app's check failed that wait holds nothing back, since `check` fails in the same run. Every run whose app passed its
  check builds and signs the AAB and APK and checks both against the release key; only a push to main uploads them (ANDROID.md).
  The pin is moved by the relock (#203). `pwa-ref` is the pin above it: a reusable workflow cannot read the commit it was
  called at, so the relock moves it with the pin (#821). The upload key's fingerprints are in the log and summary and a
  Play app signing SHA-1 that is the upload key's is refused (pwa#96, quire#623, which replaced `sync-identity.yml`'s own
  steps); the SHA-1 is the committed one (`scripts/sync-clients.env`). `version-code-offset: 1` is above the version code (1)
  of the build uploaded before this workflow. The smoke test runs on an emulator until the library's button
  (`Import EPUB`), which the wasm renders (the static page shows only a spinner), is on the screen; then it starts
  anew with a book (VIEW), as a file manager opens it, until the book is open in the reader (a file handed to the app opens
  its book, #959, so the text is the first chapter's heading, `Chapter 1`, which only the open book shows); it is turned and
  recreated, and the book is opened and shared while it is open (VIEW, SEND): each intent's book is handed to the page once (#247).
* `play-internal` (pwa#90, quire#623): every push to main that passed the whole check goes to Play's internal testing track
  (#308): the AAB this run built and signed, its versionName the commit's version and its versionCode the commit count plus
  an offset (`src/version.bats`, #989), the commit's subject as its release notes. Production stays a promotion made in the
  Play Console (ANDROID.md). Its `pwa-ref` is this call's own pin (area: pwa-ref): the relock moves the `play-release.yml` pin
  and this `pwa-ref` to the same commit (#851), as it does `android.yml`'s. It signs in by Workload Identity Federation, so
  no key is stored; the names are public, and Google admits only a push to main of this repository.

**The other files.**
* `deploy.yml`: the history is whole because gen-pwa counts the commits for the Android version code and refuses a shallow
  clone (#989). The version is the date and short SHA of the commit deployed (#219): HEAD's, which bats writes as the
  commit's facts (`src/version.bats` words them). The home page, privacy policy and terms (#216) are published beside the
  app at `homepage/`; they are not the app's: gen-pwa does not read them, the Android project does not hold them, and the
  service worker leaves them to the network.
* `build-cache` (action): restores or saves what bats keeps between runs (a `build/`, a fixtures memo) as a GitHub cache
  (#460, #622). Restore on a pull request and on the merge queue's group (#586); main's pushes and the nightly run build
  cold, and the pushes save, so every state of main is checked from nothing and is the base the pull requests and the
  queue start from. Save runs only after the job's work passed. The key is a locator, not a judge: what a restore is
  trusted for is bats's (keyword: build cache). A cache's name must not end the way another name continues: the prefix is
  the name and `@`, so `static` never finds `static-memo-rest@...`.
* `mutation.yml`: what the pull requests' selection cannot see (a locked package whose lemmas a proof calls, a compiler or
  solver move that is not in the diff, a bug of the selection itself) is found within a day, on main, built from nothing.
* `relock.yml`: the work is `relock-pins.yml`, called by commit; what is quire's is only what it is given. pwa's `e2e-setup`
  has no `pwa-ref` copy of its pin, so the relock moves it whole (#777); `play-release.yml` is listed beside `android.yml` and
  has its own `pwa-ref` copy (area: pwa-ref, #851); `check.yml` repeats each pin's commit as `pwa-ref`, which pwa's
  `android.yml` and `play-release.yml` read, and the relock writes the new commit into every `pwa-ref` line of the files that
  call the pin (#821, #851); both pins are pwa's main, so every `pwa-ref` equals both.
* `guidelines-lint.yml`: what agents write beyond the body of a pull request is held to the phrases and the form of
  `tests/static/guidelines.py` (#751): the newest review comment (its verdict, its head, the gate's one Reviewed line) and a
  ticket's text. The result is the commit status `guidelines-lint` on the head, so a review with an exit clause shows red
  beside the checks; a ticket gets a comment. The form of the pull request body is the shared `text-lint` (`text-lint.yml`),
  which alone writes the status `text-lint` (#1047). A STOPGAP: a second app would copy this workflow, so its move is
  bats#431 and this file is deleted when that lands; waiting would cost more than the move, since the same mistakes came back
  every session. The avenue exhausted for non-bats code (#646): bats has no command that reads the text of a comment or of a
  markdown file, and bats#431 (with bats#435 for the sweep tools) adds one. The file is allowlisted by its hash in
  repository-prototype's `tools/pin-audit/allowlist.txt` (repository-prototype#575). It is safe on `issue_comment` and
  `issues`: both run the script as the default branch has it, check out nothing of the pull request and pass the text in the
  event payload only, never through a shell, so no code of the pull request runs (the reasoning of bridge's review gate).
  It is not a required check: it reports. A comment of the workflow's own bot is the lint's answer, not a text to lint.
* `supersede.yml` (#586, #620, #650): `check.yml` cancels a group's run on the group's `destroyed` event; this cancels the
  older runs of the same pull request when a new group is requested, for the case in which `destroyed` does not come. A run is
  cancelled only when all hold: it is a `check.yml` run of the merge queue (event `merge_group`), still queued or in
  progress; its queue ref names this pull request (`gh-readonly-queue/main/pr-N-<sha>`); its head is another commit than
  the requested group's (the same commit is the same tree, kept); and it was created before the requested group's own
  `check.yml` run (a later one is newer and is kept). If the requested group's run cannot be found, nothing is cancelled.
  The job holds only the default token with `actions: write`. Its one shell step exists because GitHub's expression language
  cannot take the pull request's number out of the queue ref, so `jq` and `gh` do it; it lists the live runs only (queued, then in progress), so no finished run can fill the list.
* `sync-identity.yml` (#184, #200, #239): a check of the Google clients, Play's signing SHA-1 and Dropbox's app key committed in
  `scripts/sync-clients.env`; client IDs are public (they are in every page). That the SHA-1 is not the upload key's is
  checked by pwa's `android.yml` in `check.yml`'s `android` job (`pwa-ref`, `play-signing-sha1`).
* `sync-providers.yml` (#184, step 9): each OAuth client in `scripts/sync-clients.env` is asked for its sign-in page with no
  one signing in (a deleted client, a redirect address no longer registered or a scope refused fails the run); Fastmail's
  CORS (whether a browser page may now reach its files); and round trips with test accounts, each only when its secrets
  exist (write, read back, a stale write refused, delete). The secrets are read only here, on the schedule and on dispatch,
  never on pull requests.

## The pre-push hook (quire#973, keyword: pre-push)

`.githooks/pre-push` (tracked) runs `scripts/pre-push.py` on every `git push`, `qsweep push` included, for the
commits being pushed, in this order and stopping at the first failure: (1) `scripts/ci-groups.py matrix`, as
CI's `plan` job runs it, on the pushed commit's tree: every spec and fixture is in exactly one group of
`tests/groups.json`; (2) every `bats.lock` of the tree (`./bats.lock`, `tests/*/bats.lock`) names only
(package, version, sha256) that the package repository holds at the commit of `.github/repository-version`, read
with `git show <commit>:<package>/<package>_<version>.bats.sha256` (slashes of a namespaced package as underscores in the file name) from the clone at `$BATS_REPOSITORY`, so what that clone has checked out does
not matter; (3) the `bats` on PATH is built from the commit of `.github/bats-version`; (4)
`BATS_PATSOPT_MEM_MB` is `4096` in the pushing shell, the default of the setup action, which no workflow here
overrides. A failure prints `pre-push: check <n> (<name>) failed:` with what is wrong and `fix:` with the fix.

* **Its variables:** the hook reads `BATS_REPOSITORY` and `BATS_PATSOPT_MEM_MB` and the `bats` on PATH from the pushing
  process. `qsweep push` sources the env file for the push (tested: `test_qsweep_push_passes_the_env_file`); a
  plain `git push` gets them from `bats with-env ~/quire.env git push` or the shell's profile.
* **Every compiler a worker already has** needs its `bats.pin` written once (the recipe below), or check 3 refuses.
* **Install:** workers make their checkouts with `git worktree add` (a pitboss brief, not a quire script), so
  `qsweep` sets `core.hooksPath .githooks` in the repository's own config (`git config --local`), which every
  worktree inherits. The sweep prints `HOOKS-NOT-INSTALLED` for a checkout whose effective `core.hooksPath` differs, and
  `NO-VERIFY` for a transcript with `git push --no-verify` (tested: `SweepHooks` in `tests/static/pre_push_test.py`). `qsweep push` keeps the pressure hold only.
* **Check 3's record:** a binary does not carry its commit, so the compiler's directory holds `bats.pin`,
  `<commit> <sha256 of the binary>`, written when it is built from the bats checkout at the pin:
  `printf '%s %s\n' "$(git rev-parse HEAD)" "$(sha256sum release/bats | cut -d' ' -f1)" > release/bats.pin`.
  A binary replaced after the record, or built from another commit, or with no record, fails the check.
* **A stopgap for bats-lang/bats#575 (keyword: pre-push):** the new non-bats code is the hook wrapper and checks 2 to 4 of
  `scripts/pre-push.py`; check 1 is the existing `scripts/ci-groups.py`. Waiting costs more than the move
  (quire#973: seven of fifty runs of a week were rejected by these classes, each a second full run of 1.5 to 12.6
  hours; the bats route is `bats check-push`, a src-touching bats PR behind bats#573 and #574 and then the
  pin move through the reviewed relock: days). `scripts/pre-push.py` is deleted when `bats check-push` lands and
  quire's compiler pin moves to it; the hook then calls `bats check-push` and `scripts/ci-groups.py matrix`. The
  `bats.pin` record exists only until bats#575 gives the compiler its own commit.
  `tests/static/pre_push_test.py` (group `checkers`) fails each check by injection
  (a fixture in no group, a lock of another sha256, a version the pinned repository lacks, a compiler of
  another commit or changed after its record, the variable unset) and runs the hook through `git push`.

## Checking locally before a push

A session sets up the compiler in its own environment: what bats's composite action does
(`bats-lang/bats/.github/actions/setup`, called by commit from `check.yml`, `mutation.yml` and
`deploy.yml`; quire keeps no copy of it). That is ATS2's `patsopt` from the tarball it names
(the gmp build, whose solver computes in infinite precision, with libgmp-dev; the -int build's
solver computes in C `int` and accepts false statements, #594, so a check made with it proves
less than CI's), `lld`, the compiler built from the commit in `.github/bats-version` (its
`bootstrap/c`, `make release/bats`), and a clone of bats-lang/repository-prototype at the
commit `.github/repository-version` names. Locally run `bats check --repository <the clone>`,
or with `BATS_REPOSITORY=<the clone>` and no flag (the flag wins).

* **The command** (quire#751): in the checkout that stays, `bats with-env ~/quire.env bats check`,
  where the env file sets `BATS_SLOTS=1` (never 2), `BATS_LOCK_DIR`, `BATS_CACHE_DIR`,
  `BATS_REPOSITORY` and `BATS_PATSOPT_MEM_MB=4096` (CI's value; the pre-push hook needs it). No `timeout` wrapper: the Bash tool's own cap of 600000 ms ends a foreground
  command. A check that takes more than a few minutes, the first build of a new checkout
  included, is not run locally and CI is its evidence (worker.md, "Where you work, and how long
  a run is"; the owner's words in quire#911, 2026-10-26: "Short jobs locally, CI for the rest"). A push is
  `qsweep push <arguments>`, which reads the env file (`QUIRE_ENV`, default `~/quire.env`) for the push, so the hook sees
  its variables, and holds when `qsweep pressure` does not say `runner pressure: none`.
* **The affected members (quire#957 and #1006, keyword: affected).** Before every push, a worker
  runs `python3 scripts/ci-groups.py local $(git merge-base origin/main HEAD)`: the rule of the
  `plan` job (`scripts/affected.py`, #619) for what the table decides, and **the fixtures from
  bats's own selection** (keyword: list-affected): it calls `bats fixtures tests/static
  --list-affected <paths>` (bats#570) over the paths of the diff against the merge base, tracked
  files of the working tree included (commit new files first), and takes the fixtures it prints,
  one `accept/<name>` or `reject/<name>` a line. bats lists a fixture when a path is its module
  (`file`) or one of its own files, when the memo's entry for it records a file patsopt read that
  is a path (so a module it staloads, however far, and the lock), and when it has no usable entry
  (no memo, a `.key` or `.res` missing: it cannot be known, so it is listed; a `--memo` that is no
  memo lists every fixture); it copies the app and checks it whole first, as a run does, reusing
  the `--work` build. quire adds only the call (`listed_fixtures` in `scripts/ci-groups.py`): the
  work directory and the memo are those of `$QUIRE_STATIC_WORK`, which `tests/static/run.sh` keeps
  (set it in the env file; run.sh with none keeps nothing, and then the first list is every
  fixture, from `~/.cache/quire-static`), and the package repository is `--run <repository>` or
  `BATS_REPOSITORY`. A bats that is not on PATH, that fails, or that prints a line that is no
  fixture makes the command fail with `error:` and list nothing: the list is never made up.
  It lists the whole selected population on standard output in every case, one member a line
  (`check`, `checkers`, `accept/<name>`, `reject/<name>`, `e2e/<spec>`), and the reasons on standard
  error. Beside bats's fixtures, a source module (`src/**`) selects `check` and `checkers`; every
  other path selects what CI's table says (a note, a spec, a fixture's directory); a path for
  which CI runs the whole static population (the CI files, the pins, an unknown path, `assets/**`)
  is said (`CI runs the whole static population for: ...`) and left to CI, which runs it. A spec reads
  the built app, so a source change selects every spec. **One relation between the list and the
  run** (the ruling recorded on the ticket, until the owner says otherwise): the worker
  runs from the list only what finishes in a few minutes (`.claude/agents/worker.md`, quire#911);
  CI runs the rest and is the evidence for it. `--run <repository>` runs the selection:
  `tests/static/run.sh`, then `./dist/debug/gen-pwa test -- <specs>` (the build steps and the env
  file below come first), which is for a selection that is short (what finishes in a few minutes, the
  rule above); the options `--specs N`, `--sample N` and `--seed S` cut a selection down to that, and
  what they leave out is CI's. The PR's Evidence has the command
  and its output; a reviewer sends back a PR without it. Tested: `LocalRun`, `LocalCommand` and
  `ListedFixtures` in `tests/static/affected_test.py`, with a stand-in for bats (the list is
  bats's, tested in bats: `tests/fixtures/list.sh`); the brief line: `tests/static/guidelines.py`
  (`WORKER_LINES`). The derivation this replaces (the staload walk and the fixtures' texts, #957's
  stopgap) is deleted.
* Two bats in one checkout take turns (a lock on `bats.toml`). Two checkouts take turns by
  bats's opt-in machine-wide slots: with `BATS_SLOTS=N` (1 to 64) `check`, `build`, `test` and
  `run`'s build each hold one of N `flock` files in `BATS_LOCK_DIR`. `gen-pwa test` uses the
  same files for `PWA_TEST_SLOTS` in `PWA_TEST_LOCK_DIR`; one directory for both makes builds
  and e2e runs one pool. A machine shared by sessions sets `BATS_SLOTS=1`, `BATS_LOCK_DIR` and
  `PWA_TEST_LOCK_DIR` (one directory), `PWA_TEST_SLOTS=1`, `BATS_CACHE_DIR` and
  `BATS_REPOSITORY` in the shell's profile.
* A shell that reads no profile (an agent's) gets the same from an env file that is not in the
  repo (say `~/quire.env`) through `bats with-env <env-file> <command> [args...]` (bats#277):
  it adds the file's variables and runs the command exactly as given, e.g. `bats with-env
  ~/quire.env bats check`.
* `BATS_CACHE_DIR=<dir>` keeps patsopt's C in that directory, keyed by what patsopt reads,
  shared by every checkout of the machine (#499). Set it in the profile.
* The e2e suite runs through the app's generator, `./dist/debug/gen-pwa test [--timings
  <dir>] [-- <playwright args> <spec>...]` (pwa's `test_run`, bats-lang/pwa#82), after `bats
  build`, `./dist/debug/gen-pwa`, `scripts/sync-clients.sh dist/pwa` and `cp -R homepage
  dist/pwa/homepage` (`e2e/about.spec.js` reads the home page). It serves `dist/pwa` at a port
  the kernel picks, takes a slot, checks that `PLAYWRIGHT_BROWSERS_PATH` holds the headless
  Chromium this Playwright expects (it never downloads one), and runs the `@serial` tests alone
  and then the others. A `--grep` or `--workers` of the caller's makes it one run. A change to
  a spec or a static fixture runs that group too where the machine can (`tests/static/run.sh`,
  `gen-pwa test -- <spec>`); the rest of the population is CI's. Playwright
  1.58 or later is required (`.claude/rules/e2e.md`).
  **The tight loop** (keyword: e2e loop): to edit, build and test again, gen-pwa is not rebuilt (it
  changes only with `src/bin/gen-pwa.bats` or the way the pwa is assembled): `bats build --only debug
  --only wasm`, then `cp dist/debug/quire.wasm dist/pwa/app.wasm` (the two are byte-identical), then
  `./dist/debug/gen-pwa test -- <spec>`. The full build, gen-pwa and `scripts/sync-clients.sh` are for
  the final evidence, when the Done-when names it.

## Running the e2e flight recorder on a local machine: tracefs and a non-root user (quire#765)

The flight recorder reads the kernel's tracing filesystem and runs its root steps through
`sudo -n`, as CI does on its runner: in `e2e/flight-recorder.js` the ring's `asRoot` (line 46)
runs `sudo -n` on `ROOT_SCRIPT`, which is `e2e/flight-tracefs.js` (line 23 of
`e2e/flight-recorder.js`); line 296 is the `sudo -n` spawn of `e2e/flight-watchdog.js`
(`WATCHDOG_SCRIPT`, line 286), not a ring step; and `e2e/preflight.js` checks `sudo -n true`
at line 116. The watchdog (`e2e/flight-watchdog.js`) makes no `sudo` call; it gives its output to
the user `sudo` ran for (`SUDO_UID`, line 34). `flight-tracefs.js` sets
`TRACEFS = /sys/kernel/tracing`. Where that directory is not a mounted tracefs, the recorder
reports `the kernel ring did not start (no tracefs, or sudo refused: see the run's first lines)`
(`e2e/flight-recorder.js` line 89).

* **The mount.** The command is `mount -t tracefs nodev /sys/kernel/tracing`, run as uid 0. Run
  on 2026-10-21 in a container where tracefs was not yet mounted, it printed `rc=0` and the line
  `nodev /sys/kernel/tracing tracefs rw,relatime 0 0` in `/proc/mounts` (quire#765's ticket body).
  Run again on 2026-10-22 where it was already mounted, it failed with exit 32:

  ```
  $ mount -t tracefs nodev /sys/kernel/tracing; echo rc=$?
  mount: /sys/kernel/tracing: nodev already mounted on /sys/kernel/tracing.
  rc=32
  $ grep tracefs /proc/mounts
  nodev /sys/kernel/tracing tracefs rw,relatime 0 0
  ```

  A setup script must therefore mount only when the line is missing. Its line, tested here
  on the already-mounted path (exit 0 and no second mount), is
  `grep -q tracefs /proc/mounts || mount -t tracefs nodev /sys/kernel/tracing`.
* **Does the mount survive a container restart (quire#958).** It does not: tracefs is a mount, and
  `/proc/mounts` is per boot. Observed after the restart of 2026-10-27/28: the boot was at
  2026-10-27 23:56:40 UTC (`uptime -s`), `grep tracefs /proc/mounts` printed nothing until the
  orchestrator ran the allowed command by hand, and the preflight failed with `PREFLIGHT FAILED:
  kernel ring: no tracefs instances directory`. Why it was unmounted (the environment's setup script
  did not run at the restart, or ran and failed) is not established, and an agent in the container
  cannot establish it: the container's logs hold nothing after the boot that the script would leave
  (no apt or dpkg entry since 2026-10-21, no shell history, and the mount line leaves no trace when
  it runs). It is quire#965, for the owner. The rule does not depend on the answer: a worker on a
  container that was restarted, or whose preflight prints that message, runs once, as root, the
  allowed command `grep -q tracefs /proc/mounts || mount -t tracefs nodev /sys/kernel/tracing`
  (the compound form `.claude/settings.json` allows on line 9; it does nothing where tracefs is
  mounted), checks `grep tracefs /proc/mounts`, and runs the spec again. The preflight's message
  (`e2e/flight-tracefs.js`), `worker.md` and the worker brief (`.claude/orchestration.md`, "Briefs
  and the machine") carry the same command. No other `mount` is run.
* **Who runs the specs.** As uid 0, the specs run without any `sudo`. A run as another user
  (comment 6329897260 ran as user `quireci`, `sudo -u quireci -H env CI=true ...`) needs a user
  and a `sudo -n` grant. The ticket records no `useradd` and no `sudoers.d` command for that user,
  so neither is given here; in this container `getent passwd quireci` is empty and
  `/etc/sudoers.d` holds only its `README`. The run of comment 6325792780 passed as `quireci` with an env file that user read, so the file
  must be readable by that user.
* **The four specs that passed** (root; each command is `CI=true bats with-env <env> ./dist/debug/gen-pwa test -- <spec>`,
  shown in the comment that holds the run, for example 6325766934; `.claude/rules/e2e.md` has no
  `CI=true`):
  `e2e/evidence.spec.js` 34 passed, 62 skipped; `e2e/evidence-real.spec.js` 25 passed and the
  serial test passed; `e2e/stall-capture.spec.js` 64 passed (its comment holds only the last 150 lines, so the serial
  line is not shown there);
  `e2e/sanitizer.spec.js` against the AddressSanitizer build of Chromium, 9 passed. The raw outputs
  are on quire#765 (comments 6325766934, 6325769509, 6325792430 and 6325769875).
* **A non-root run** (`sudo -u <user> -H env CI=true ...` with the worktree owned by `<user>`):
  `e2e/evidence.spec.js` passed with 34 passed, 62 skipped (comment 6325792780);
  `e2e/stall-capture.spec.js` passed with 64 passed and the serial test passed (comment
  6329897260); `e2e/evidence-real.spec.js` failed on `EACCES` until the root-owned output directory was
  removed, then passed with 25 passed and the serial test (quire#767's body). Two defects came from those runs and are filed as p0: a root run leaves
  `test-results/**/watchdog/` owned by root, and the next run as the user fails to unlink it with
  `EACCES` (quire#767); and `PWA_TEST_LOCK_DIR` on the machine was root-owned, so the run printed
  `a lock file in PWA_TEST_LOCK_DIR could not be opened: running without the machine's lock`
  (quire#768).
* **The ASan browser** for `e2e/sanitizer.spec.js` is the archive `check.yml` names, checked against
  the SHA-256 `check.yml` pins (`.github/workflows/check.yml` lines 430 to 434, the install):

  ```
  curl -fsSL --retry 5 --retry-all-errors -o "$RUNNER_TEMP/asan.zip" https://storage.googleapis.com/chromium-browser-asan/linux-release/asan-linux-release-1625077.zip
  echo "1e4744f206e8a2eca53b3184ff673e1dbed7cdcad146a0f2efc42bdde65749bc  $RUNNER_TEMP/asan.zip" | sha256sum -c -
  unzip -q "$RUNNER_TEMP/asan.zip" -d "$RUNNER_TEMP/asan" chrome '*.pak' icudtl.dat '*.bin' '*.so' libvulkan.so.1 'locales/*' chrome_crashpad_handler vk_swiftshader_icd.json
  rm "$RUNNER_TEMP/asan.zip"
  sudo apt-get install -y -q libpci3
  ```

  Its central directory records mode 0755 for `chrome` and `chrome_crashpad_handler`, and `unzip`
  (what `check.yml` uses) restores that mode. A `bsdtar` extraction on the machine gave 0664
  instead (quire#765, comment 6325973318), and that run needed `chmod 0755` on the two before it
  could spawn them (comment 6325769875). The extracted browser is about 4.4 GB.
