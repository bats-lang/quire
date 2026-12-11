#!/bin/sh
# Static tests: every element id made at one place and every id named
# made (ids.py); every match a case+ (case_plus.py); code that must
# type-check, and code that must not.
# What they test is private to a module (a dataprop's constructor, a
# cell's states), so a fixture is not a package of its own: it is a
# snippet (snippet.bats) that is put into a copy of this checkout, in the
# file named in its `file`, before the line equal to its `before`.
# Each fixture under tests/static/accept/ must then pass `bats check`;
# each under tests/static/reject/ must fail it, exactly as its `expect`
# says (below).
#
# With members named, it runs only those (CI's static groups, in
# tests/groups.json, each run by a job of its own): `check` (bats check of
# the app itself), `checkers` (ids.py, case_plus.py, groups.py, with their
# fixtures, the bats lints anchors, among, ci_groups, ci_groups_test, pre_push_test, page_state_no_value, proofs_audit and e2e_waits with their cases (tests/static/lints, tests/static/proofs-audit, tests/static/e2e_waits), affected_test.py, guidelines.py with its test, and the app's native tests), `solver`, `mutation/<module>`, and fixtures, `accept/<name>` or `reject/<name>`. With none,
# it runs the checkers and every fixture (the mutation members, which take
# minutes a module, only when named: mutation/<module>, see below).
#
# A fixture knows what proof fails when it is built. A reject fixture's
# `expect` names the function of its snippet, the line of the snippet
# patsopt reports, and patsopt's error word for word:
#
#   function <name>
#   line <n>
#   <the error, after "error(N): ", and the lines patsopt adds to it>
#
# and passes only when that is what the check fails with and nothing else:
# in the module the snippet is in, at that line, in that function. A
# substring another error could also hold is not enough.
#
# The fixtures are run by `bats fixtures` (bats-lang/bats#267, quire#598),
# not by this script: it copies the checkout to <work>/app, checks it whole
# first (the fixtures mean nothing if the app does not check), and puts each
# snippet into that copy with its build as the check left it, so only the
# module the snippet is in is checked again. It keeps the result of each
# fixture in a memo (<work>/memo), served only when every file patsopt reads
# for the module is unchanged, so a typical group re-runs the fixtures a
# change can reach. --cold (first argument) is its --cold: no memo is
# served, and one that would have been is audited against the cold result
# (CI's push to main, the nightly run). It is not BATS_COLD, which would also
# make every check cold: 3 to 5 minutes a fixture. Which compiler, ATS2, C compiler or
# flags made a build/ is bats's to judge (its stamp): nothing here does.
#
# (A pull request restores the newest earlier cache whatever made it: a restore
# of another bats, ATS2 or C compiler is dropped by bats's stamp, #622.)
# usage: tests/static/run.sh [--cold] <repository-dir> [<member> ...]
#        (bats must be on PATH)
set -eu
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
# QUIRE_STATIC_WORK names the working directory (CI, #460): kept at the end,
# so that a cache can save what bats keeps there (app/build, memo) and a later
# job restore it before the run. It need not be at the same path (bats strips
# the checkout's path from what it keeps, bats-lang/bats#250). Otherwise a
# temporary one.
if [ -n "${QUIRE_STATIC_WORK:-}" ]; then
  TMP=$QUIRE_STATIC_WORK
  # a scratch left by a kept run that stopped inside pre_push_test (#1345, below)
  rm -rf "$TMP/scratch"
  mkdir -p "$TMP"
else
  # STOPGAP (#1345): shell of ours (#646); the avenue exhausted is that this script is
  # shell already and must clean up before any bats program is built. Moved into a bats
  # program by #1352, and this block is deleted then.
  # The directory is quire-static.<pid> in TMPDIR, removed on every exit path of a
  # run: the EXIT trap, and a trap on TERM, INT and HUP that exits (timeout sends
  # TERM, and a shell killed by a signal runs no EXIT trap). SIGKILL cannot be
  # trapped: the next start removes the directories of processes that are gone. A
  # process is alive when /proc/<pid>/status exists and its State is not Z (a killed
  # shell whose parent does not reap it is a zombie); /proc is read, not signalled,
  # so a process of another user counts.
  base=${TMPDIR:-/tmp}
  for old in "$base"/quire-static.*; do
    [ -d "$old" ] || continue
    if grep -q '^State:' "/proc/${old##*.}/status" 2>/dev/null && ! grep -q '^State:[[:space:]]*Z' "/proc/${old##*.}/status"; then continue; fi
    rm -rf "$old"
  done
  TMP=$base/quire-static.$$
  # a stale directory of this very pid (the sweep keeps it: the pid is alive, it is ours)
  rm -rf "$TMP"
  mkdir -p "$TMP"
  trap 'rm -rf "$TMP"' EXIT
  trap 'exit 143' TERM
  trap 'exit 130' INT
  trap 'exit 129' HUP
fi
cold=""
if [ "${1:-}" = --cold ]; then cold=--cold; shift; fi
repository=$1
shift
all=yes
[ $# -eq 0 ] || all=no
named() { # member -> 0 when it is to run
  [ $all = yes ] && [ "$1" != check ] && return 0
  for member in $selected; do [ "$member" = "$1" ] && return 0; done
  return 1
}
selected="$*"
for member in $selected; do
  case $member in
    check|checkers|solver) ;;
    mutation/*) python3 "$ROOT/tests/static/mutation_check.py" --list --root "$ROOT" --member "$member" >/dev/null 2>&1 || { echo "no proof module $member"; exit 2; } ;;
    accept/*|reject/*) [ -d "$ROOT/tests/static/$member" ] || { echo "no fixture $member"; exit 2; } ;;
    *) echo "not a member: $member"; exit 2 ;;
  esac
done

# The fixtures to run, as accept/<name> and reject/<name>
fixtures=""
# The proof modules to mutate: members mutation/<module> or
# mutation/<module>-part<i>of<n> (tests/static/mutation_modules.txt)
mutation_members=""
for member in $selected; do
  case $member in mutation/*) mutation_members="$mutation_members $member" ;; esac
done
# With QUIRE_MUTATION_BASE (a git revision: CI's pull requests), only the lemmas
# the change since it can have made vacuous (mutation_check.py --diff); a member
# with none needs no compiled app
mutation_diff=""
[ -z "${QUIRE_MUTATION_BASE:-}" ] || mutation_diff="--diff $QUIRE_MUTATION_BASE"
mutation_run=""
for member in $mutation_members; do
  if python3 "$ROOT/tests/static/mutation_check.py" --list --root "$ROOT" $mutation_diff --member "$member" | grep -q '^control'; then
    mutation_run="$mutation_run $member"
  else
    echo "ok   $member: no lemma to mutate (the change since ${QUIRE_MUTATION_BASE:-the start} touches none, or the part has none)"
  fi
done
for verdict in accept reject; do
  for d in "$ROOT"/tests/static/$verdict/*/; do
    [ -d "$d" ] || continue
    n=$(basename "$d")
    if named "$verdict/$n"; then fixtures="$fixtures $verdict/$n"; fi
  done
done

fail=0

# The app itself, checked whole in a copy of the checkout (with its
# fetched modules, not its outputs): as `check`, and as what the mutation
# members start from
app="$TMP/app"
# The copy has no .git, and bats writes the commit's facts (the version,
# src/version.bats) from git: it reads the checkout's repository
GIT_DIR=$(git -C "$ROOT" rev-parse --absolute-git-dir)
export GIT_DIR
if named check || [ -n "$mutation_run" ]; then
  mkdir -p "$app"
  (cd "$ROOT" && tar cf - --exclude=./node_modules --exclude=./dist \
    --exclude=./build --exclude=./test-results --exclude=./.git .) | (cd "$app" && tar xf -)
  if (cd "$app" && bats check --repository "$repository") > "$TMP/app.log" 2>&1; then
    if named check; then echo "ok   check"; fi
  elif named check; then echo "FAIL check:"; cat "$TMP/app.log"; fail=1
  else echo "FAIL check (the app, which the mutation members start from):"; cat "$TMP/app.log"; fail=1; fi
fi

# Element ids (ids.py): the app's own, and the checker's fixtures, each
# a src.bats that must pass it or (reject/) fail it with its `expect`
if named checkers; then
if python3 "$ROOT/tests/static/ids.py" "$ROOT/src" > "$TMP/ids.log" 2>&1; then echo "ok   ids: $(tail -1 "$TMP/ids.log")"
else echo "FAIL ids:"; cat "$TMP/ids.log"; fail=1; fi
for d in "$ROOT"/tests/static/ids/accept/*/; do
  [ -d "$d" ] || continue
  n=$(basename "$d")
  if python3 "$ROOT/tests/static/ids.py" "$d" > "$TMP/ids-$n.log" 2>&1; then echo "ok   ids/accept/$n"
  else echo "FAIL ids/accept/$n: should pass"; cat "$TMP/ids-$n.log"; fail=1; fi
done
for d in "$ROOT"/tests/static/ids/reject/*/; do
  [ -d "$d" ] || continue
  n=$(basename "$d")
  if python3 "$ROOT/tests/static/ids.py" "$d" > "$TMP/ids-$n.log" 2>&1; then echo "FAIL ids/reject/$n: should be rejected"; fail=1
  elif grep -qF -- "$(cat "$d/expect")" "$TMP/ids-$n.log"; then echo "ok   ids/reject/$n"
  else echo "FAIL ids/reject/$n: rejected, but not with: $(cat "$d/expect")"; cat "$TMP/ids-$n.log"; fail=1; fi
done

# The mutation checker, on lemmas whose verdict is known (mutation_test.py,
# quire#594): the operators, the edit of a recursive lemma, the choice of
# lemmas by a diff, and that a vacuous lemma is flagged
if python3 "$ROOT/tests/static/mutation_test.py" > "$TMP/mutation_test.log" 2>&1; then echo "ok   mutation_test: $(tail -1 "$TMP/mutation_test.log")"
else echo "FAIL mutation_test:"; cat "$TMP/mutation_test.log"; fail=1; fi

# How check.yml's jobs read the plan (affected_test.py, quire#619, #656): the text of the workflow
if python3 "$ROOT/tests/static/affected_test.py" > "$TMP/affected_test.log" 2>&1; then echo "ok   affected_test: $(tail -1 "$TMP/affected_test.log")"
else echo "FAIL affected_test:"; cat "$TMP/affected_test.log"; fail=1; fi

# The agents' guidelines and the phrases and form of what they write
# (guidelines.py, quire#751): the guideline files hold no exit clause, no rule
# the owner never wrote and no contradiction; the checker's own cases
if python3 "$ROOT/tests/static/guidelines.py" "$ROOT" > "$TMP/guidelines.log" 2>&1; then echo "ok   guidelines: $(tail -1 "$TMP/guidelines.log")"
else echo "FAIL guidelines:"; cat "$TMP/guidelines.log"; fail=1; fi
if python3 "$ROOT/tests/static/guidelines_test.py" > "$TMP/guidelines_test.log" 2>&1; then echo "ok   guidelines_test: $(tail -1 "$TMP/guidelines_test.log")"
else echo "FAIL guidelines_test:"; cat "$TMP/guidelines_test.log"; fail=1; fi

# A fixture anchors on a marker line, not on a comment's prose (lints/anchors, quire#983, quire#1212): the
# fixtures here, and the checker's own, each a tree of fixtures that must pass it (accept/) or fail it with its
# `expect` (reject/). The lints are bats programs (tests/static/lints), built once in a copy that is kept in
# the work directory; each exits 1 when it refuses anything
lints="$TMP/lints"
mkdir -p "$lints"
cp -R "$ROOT/tests/static/lints/src" "$ROOT/tests/static/lints/bats.toml" "$ROOT/tests/static/lints/bats.lock" "$lints/"
if (cd "$lints" && bats build --only debug --repository "$repository") > "$TMP/lints-build.log" 2>&1; then echo "ok   lints build"
else echo "FAIL lints build:"; cat "$TMP/lints-build.log"; fail=1; fi
if "$lints/dist/debug/anchors" "$ROOT/tests/static" "$ROOT" > "$TMP/anchors.log" 2>&1; then echo "ok   anchors: $(tail -n 1 "$TMP/anchors.log")"
else echo "FAIL anchors:"; cat "$TMP/anchors.log"; fail=1; fi
for d in "$ROOT"/tests/static/anchors/accept/*/; do
  [ -d "$d" ] || continue
  n=$(basename "$d")
  if "$lints/dist/debug/anchors" "$d" "$d" > "$TMP/anchors-$n.log" 2>&1; then echo "ok   anchors/accept/$n"
  else echo "FAIL anchors/accept/$n: should pass"; cat "$TMP/anchors-$n.log"; fail=1; fi
done
for d in "$ROOT"/tests/static/anchors/reject/*/; do
  [ -d "$d" ] || continue
  n=$(basename "$d")
  if "$lints/dist/debug/anchors" "$d" "$d" > "$TMP/anchors-$n.log" 2>&1; then echo "FAIL anchors/reject/$n: should be rejected"; fail=1
  elif grep -qF -- "$(cat "$d/expect")" "$TMP/anchors-$n.log"; then echo "ok   anchors/reject/$n"
  else echo "FAIL anchors/reject/$n: rejected, but not with: $(cat "$d/expect")"; cat "$TMP/anchors-$n.log"; fail=1; fi
done

# The pre-push hook's four checks, each failed by an injected class, and the hook run by
# `git push` (lints/pre_push_test, quire#973, quire#1213); the program under test is lints/pre_push and the tree
# it exports is the HEAD of $ROOT; it exits 1 when a case is refused and its last line is `<n> cases, <m> refused`
# (run.sh exports GIT_DIR for bats; the repositories the cases make must not inherit it)
# its scratch directory (mktemp -d, about 1 GB) is made inside $TMP/scratch, which is
# removed after the step; a run that stops before that leaves it to the removal of $TMP,
# or, when the work directory is kept (QUIRE_STATIC_WORK), to the start of the next
# run (#1345)
mkdir -p "$TMP/scratch"
if env -u GIT_DIR TMPDIR="$TMP/scratch" "$lints/dist/debug/pre_push_test" "$lints/dist/debug/pre_push" "$ROOT" > "$TMP/pre_push_test.log" 2>&1; then echo "ok   pre_push_test: $(tail -n 1 "$TMP/pre_push_test.log")"
else echo "FAIL pre_push_test:"; cat "$TMP/pre_push_test.log"; fail=1; fi
rm -rf "$TMP/scratch"

# The fixed waits of the e2e specs and the quarantine marks (lints/e2e_waits, quire#976, quire#1205): no new
# waitForTimeout or sleep and every mark names its ticket; the lint's own cases are trees under
# tests/static/e2e_waits/ (accept/ must pass, and say its `expect` if it has one; reject/ must fail with its
# `expect`, and with `count` findings (default 1)); the last line is `<n> fixed waits in <k> files of e2e/, <m> refused`, and
# it exits 1 when m > 0
if "$lints/dist/debug/e2e_waits" "$ROOT" > "$TMP/e2e_waits.log" 2>&1; then echo "ok   e2e_waits: $(tail -n 1 "$TMP/e2e_waits.log")"
else echo "FAIL e2e_waits:"; cat "$TMP/e2e_waits.log"; fail=1; fi
for d in "$ROOT"/tests/static/e2e_waits/accept/*/; do
  [ -d "$d" ] || continue
  n=$(basename "$d")
  if "$lints/dist/debug/e2e_waits" "$d" > "$TMP/e2e_waits-$n.log" 2>&1 \
     && { [ ! -f "$d/expect" ] || grep -qF -- "$(cat "$d/expect")" "$TMP/e2e_waits-$n.log"; }; then echo "ok   e2e_waits/accept/$n"
  else echo "FAIL e2e_waits/accept/$n: should pass"; cat "$TMP/e2e_waits-$n.log"; fail=1; fi
done
for d in "$ROOT"/tests/static/e2e_waits/reject/*/; do
  [ -d "$d" ] || continue
  n=$(basename "$d")
  count=1
  [ ! -f "$d/count" ] || count=$(cat "$d/count")
  if "$lints/dist/debug/e2e_waits" "$d" > "$TMP/e2e_waits-$n.log" 2>&1; then echo "FAIL e2e_waits/reject/$n: should be rejected"; fail=1
  elif ! tail -n 1 "$TMP/e2e_waits-$n.log" | grep -q ", $count refused$"; then echo "FAIL e2e_waits/reject/$n: not $count refused"; cat "$TMP/e2e_waits-$n.log"; fail=1
  elif grep -qF -- "$(cat "$d/expect")" "$TMP/e2e_waits-$n.log"; then echo "ok   e2e_waits/reject/$n"
  else echo "FAIL e2e_waits/reject/$n: rejected, but not with: $(cat "$d/expect")"; cat "$TMP/e2e_waits-$n.log"; fail=1; fi
done

# The page-state script of the locked pwa package names a DevTools answer with no value
# (lints/page_state_no_value, quire#1141, pwa#335, quire#1215; keyword: android-smoke): the cases of
# tests/static/page_state_no_value (named/ must exit 0 with the text, old/ must die: the control) are run
# against the answer functions of the archive bats.lock names, read from the package repository; it exits 1 when a
# case is refused and its last line is `<n> cases, <m> refused`
if "$lints/dist/debug/page_state_no_value" "$ROOT/tests/static/page_state_no_value" --lock "$ROOT/bats.lock" "$repository" > "$TMP/page_state_no_value.log" 2>&1; then echo "ok   page_state_no_value: $(tail -n 1 "$TMP/page_state_no_value.log")"
else echo "FAIL page_state_no_value:"; cat "$TMP/page_state_no_value.log"; fail=1; fi

# Every spec and static member is in exactly one group of tests/groups.json and the android project runs every spec
# (lints/ci_groups, quire#919; keyword: static groups)
if GITHUB_OUTPUT= "$lints/dist/debug/ci_groups" "$ROOT" matrix > "$TMP/ci_groups.out" 2> "$TMP/ci_groups.log"; then echo "ok   ci_groups: $(tail -n 1 "$TMP/ci_groups.log")"
else echo "FAIL ci_groups:"; cat "$TMP/ci_groups.out" "$TMP/ci_groups.log"; fail=1; fi

# Which groups a change can affect (lints/ci_groups_test, quire#619, quire#919; keyword: affected): the rule's cases
# (tests/static/affected/cases.txt), the e2e import graph (tests/static/affected/graph), and that every spec and fixture is
# selected by a change to itself; its last line is `<n> cases, <m> refused`
if "$lints/dist/debug/ci_groups_test" "$lints/dist/debug/ci_groups" "$ROOT" > "$TMP/ci_groups_test.log" 2>&1; then echo "ok   ci_groups_test: $(tail -n 1 "$TMP/ci_groups_test.log")"
else echo "FAIL ci_groups_test:"; grep -v '^ok ' "$TMP/ci_groups_test.log"; fail=1; fi

# A reject fixture's expect names the one constructor it is about (lints/among, quire#984, quire#1212): the
# fixtures here, and the checker's own, each a tree of expects that must pass it (accept/) or fail it with its
# `expect` (reject/)
if "$lints/dist/debug/among" "$ROOT/tests/static" > "$TMP/among.log" 2>&1; then echo "ok   among: $(tail -n 1 "$TMP/among.log")"
else echo "FAIL among:"; cat "$TMP/among.log"; fail=1; fi
for d in "$ROOT"/tests/static/among/accept/*/; do
  [ -d "$d" ] || continue
  n=$(basename "$d")
  if "$lints/dist/debug/among" "$d" > "$TMP/among-$n.log" 2>&1; then echo "ok   among/accept/$n"
  else echo "FAIL among/accept/$n: should pass"; cat "$TMP/among-$n.log"; fail=1; fi
done
for d in "$ROOT"/tests/static/among/reject/*/; do
  [ -d "$d" ] || continue
  n=$(basename "$d")
  if "$lints/dist/debug/among" "$d" > "$TMP/among-$n.log" 2>&1; then echo "FAIL among/reject/$n: should be rejected"; fail=1
  elif grep -qF -- "$(cat "$d/expect")" "$TMP/among-$n.log"; then echo "ok   among/reject/$n"
  else echo "FAIL among/reject/$n: rejected, but not with: $(cat "$d/expect")"; cat "$TMP/among-$n.log"; fail=1; fi
done

# The solver's 32 bits (literals.py) and the library's keys (keys.py)
if python3 "$ROOT/tests/static/literals.py" "$ROOT/src" > "$TMP/literals.log" 2>&1; then echo "ok   literals: $(tail -1 "$TMP/literals.log")"
else echo "FAIL literals:"; cat "$TMP/literals.log"; fail=1; fi
if python3 "$ROOT/tests/static/keys.py" "$ROOT/src" > "$TMP/keys.log" 2>&1; then echo "ok   keys: $(tail -1 "$TMP/keys.log")"
else echo "FAIL keys:"; cat "$TMP/keys.log"; fail=1; fi

# The HIGH rows of the proofs audit each have a verdict, and the verdict's fixtures are there (lints/proofs_audit,
# quire#1208; verdicts quire#840 over src/ and #841 over the locked packages); the audit's own cases, each a tree
# that must pass it with the summary line its `expect` is (accept/) or fail it with its `expect` (reject/: a row
# injected without a verdict, a missing fixture and a malformed line among them). It exits 1 when a run fails.
audit_verdicts="$ROOT/tests/static/proofs_audit_verdicts.txt"
audit_fixtures="$ROOT/tests/static/solver/reject"
if "$lints/dist/debug/proofs_audit" --fail-on high --verdicts "$audit_verdicts" --fixtures "$audit_fixtures" "$ROOT/src" > "$TMP/proofs_audit.log" 2>&1; then echo "ok   proofs_audit src: $(tail -n 1 "$TMP/proofs_audit.log")"
else echo "FAIL proofs_audit src:"; grep -E '^(NO VERDICT|BAD VERDICT|#|FAILED)' "$TMP/proofs_audit.log"; fail=1; fi
if "$lints/dist/debug/proofs_audit" --fail-on high --lock "$ROOT/bats.lock" --repository "$repository" --verdicts "$audit_verdicts" --fixtures "$audit_fixtures" > "$TMP/proofs_audit_lock.log" 2>&1; then echo "ok   proofs_audit lock: $(tail -n 1 "$TMP/proofs_audit_lock.log")"
else echo "FAIL proofs_audit lock:"; grep -E '^(NO VERDICT|BAD VERDICT|#|FAILED)' "$TMP/proofs_audit_lock.log"; fail=1; fi
for d in "$ROOT"/tests/static/proofs-audit/accept/*/; do
  [ -d "$d" ] || continue
  n=$(basename "$d")
  if "$lints/dist/debug/proofs_audit" --fail-on high --verdicts "${d}verdicts.txt" --fixtures "$audit_fixtures" "${d}src" > "$TMP/proofs_audit-$n.log" 2>&1 && grep -qxF -- "$(cat "${d}expect")" "$TMP/proofs_audit-$n.log"; then echo "ok   proofs_audit/accept/$n"
  else echo "FAIL proofs_audit/accept/$n: should pass with the line: $(cat "${d}expect")"; cat "$TMP/proofs_audit-$n.log"; fail=1; fi
done
for d in "$ROOT"/tests/static/proofs-audit/reject/*/; do
  [ -d "$d" ] || continue
  n=$(basename "$d")
  if "$lints/dist/debug/proofs_audit" --fail-on high --verdicts "${d}verdicts.txt" --fixtures "$audit_fixtures" "${d}src" > "$TMP/proofs_audit-$n.log" 2>&1; then echo "FAIL proofs_audit/reject/$n: should fail"; fail=1
  elif grep -qF -- "$(cat "${d}expect")" "$TMP/proofs_audit-$n.log"; then echo "ok   proofs_audit/reject/$n"
  else echo "FAIL proofs_audit/reject/$n: failed, but not with: $(cat "${d}expect")"; cat "$TMP/proofs_audit-$n.log"; fail=1; fi
done

# A group added to the records is "added", with the library of the table
# before it (groups.py, quire#515): the app's own, and the checker's fixtures,
# each a checkout's tools/record-gen/tables.json and e2e/old-library.spec.js
# that must fail it with its `expect`
if python3 "$ROOT/tests/static/groups.py" "$ROOT" > "$TMP/groups.log" 2>&1; then echo "ok   groups: $(tail -1 "$TMP/groups.log")"
else echo "FAIL groups:"; cat "$TMP/groups.log"; fail=1; fi
for d in "$ROOT"/tests/static/groups/reject/*/; do
  [ -d "$d" ] || continue
  n=$(basename "$d")
  if python3 "$ROOT/tests/static/groups.py" "$d" > "$TMP/groups-$n.log" 2>&1; then echo "FAIL groups/reject/$n: should be rejected"; fail=1
  elif grep -qF -- "$(cat "$d/expect")" "$TMP/groups-$n.log"; then echo "ok   groups/reject/$n"
  else echo "FAIL groups/reject/$n: rejected, but not with: $(cat "$d/expect")"; cat "$TMP/groups-$n.log"; fail=1; fi
done

# Every match a case+ (case_plus.py): the app's own, and the checker's
# fixtures, each a src.bats that must fail it with its `expect`
if python3 "$ROOT/tests/static/case_plus.py" "$ROOT/src" > "$TMP/case.log" 2>&1; then echo "ok   case+: $(tail -1 "$TMP/case.log")"
else echo "FAIL case+:"; cat "$TMP/case.log"; fail=1; fi
for d in "$ROOT"/tests/static/case/reject/*/; do
  [ -d "$d" ] || continue
  n=$(basename "$d")
  if python3 "$ROOT/tests/static/case_plus.py" "$d" > "$TMP/case-$n.log" 2>&1; then echo "FAIL case/reject/$n: should be rejected"; fail=1
  elif grep -qF -- "$(cat "$d/expect")" "$TMP/case-$n.log"; then echo "ok   case/reject/$n"
  else echo "FAIL case/reject/$n: rejected, but not with: $(cat "$d/expect")"; cat "$TMP/case-$n.log"; fail=1; fi
done

# No button's text holds the chevron (glyphs.py, quire#361): the app's
# own, and the checker's fixtures, each a src.bats that must fail it
# with its `expect`
if python3 "$ROOT/tests/static/glyphs.py" "$ROOT/src" > "$TMP/glyphs.log" 2>&1; then echo "ok   glyphs: $(tail -1 "$TMP/glyphs.log")"
else echo "FAIL glyphs:"; cat "$TMP/glyphs.log"; fail=1; fi
for d in "$ROOT"/tests/static/glyphs/reject/*/; do
  [ -d "$d" ] || continue
  n=$(basename "$d")
  if python3 "$ROOT/tests/static/glyphs.py" "$d" > "$TMP/glyphs-$n.log" 2>&1; then echo "FAIL glyphs/reject/$n: should be rejected"; fail=1
  elif grep -qF -- "$(cat "$d/expect")" "$TMP/glyphs-$n.log"; then echo "ok   glyphs/reject/$n"
  else echo "FAIL glyphs/reject/$n: rejected, but not with: $(cat "$d/expect")"; cat "$TMP/glyphs-$n.log"; fail=1; fi
done

# The reader's stylesheet names a bundled math font for math (math_font.py,
# quire#867, keyword: math font): the app's own root, and the checker's
# fixtures, each a root that must fail it with its `expect`
if python3 -B -I "$ROOT/tests/static/math_font.py" "$ROOT" > "$TMP/math_font.log" 2>&1; then echo "ok   math_font: $(tail -1 "$TMP/math_font.log")"
else echo "FAIL math_font:"; cat "$TMP/math_font.log"; fail=1; fi
for d in "$ROOT"/tests/static/math_font/reject/*/; do
  [ -d "$d" ] || continue
  n=$(basename "$d")
  if python3 -B -I "$ROOT/tests/static/math_font.py" "$d" > "$TMP/math_font-$n.log" 2>&1; then echo "FAIL math_font/reject/$n: should be rejected"; fail=1
  elif grep -qF -- "$(cat "$d/expect")" "$TMP/math_font-$n.log"; then echo "ok   math_font/reject/$n"
  else echo "FAIL math_font/reject/$n: rejected, but not with: $(cat "$d/expect")"; cat "$TMP/math_font-$n.log"; fail=1; fi
done

# No :has() on an ancestor of the chapter (has_root.py, quire#538): the
# app's own, and the checker's fixtures
if python3 "$ROOT/tests/static/has_root.py" "$ROOT/src" > "$TMP/has_root.log" 2>&1; then echo "ok   has_root: $(tail -1 "$TMP/has_root.log")"
else echo "FAIL has_root:"; cat "$TMP/has_root.log"; fail=1; fi
for d in "$ROOT"/tests/static/has_root/reject/*/; do
  [ -d "$d" ] || continue
  n=$(basename "$d")
  if python3 "$ROOT/tests/static/has_root.py" "$d" > "$TMP/has_root-$n.log" 2>&1; then echo "FAIL has_root/reject/$n: should be rejected"; fail=1
  elif grep -qF -- "$(cat "$d/expect")" "$TMP/has_root-$n.log"; then echo "ok   has_root/reject/$n"
  else echo "FAIL has_root/reject/$n: rejected, but not with: $(cat "$d/expect")"; cat "$TMP/has_root-$n.log"; fail=1; fi
done

# A choice of more than three is not cycled by a button (next.py,
# quire#377): the app's own, and the checker's fixtures
if python3 "$ROOT/tests/static/next.py" "$ROOT/src" > "$TMP/next.log" 2>&1; then echo "ok   next: $(tail -1 "$TMP/next.log")"
else echo "FAIL next:"; cat "$TMP/next.log"; fail=1; fi
for d in "$ROOT"/tests/static/next/reject/*/; do
  [ -d "$d" ] || continue
  n=$(basename "$d")
  if python3 "$ROOT/tests/static/next.py" "$d" > "$TMP/next-$n.log" 2>&1; then echo "FAIL next/reject/$n: should be rejected"; fail=1
  elif grep -qF -- "$(cat "$d/expect")" "$TMP/next-$n.log"; then echo "ok   next/reject/$n"
  else echo "FAIL next/reject/$n: rejected, but not with: $(cat "$d/expect")"; cat "$TMP/next-$n.log"; fail=1; fi
done

# The error banner is said from a failure (notice.py, quire#360): the
# app's own, and the checker's fixtures, each a src.bats that must fail
# it with its `expect`
if python3 "$ROOT/tests/static/notice.py" "$ROOT/src" > "$TMP/notice.log" 2>&1; then echo "ok   notice: $(tail -1 "$TMP/notice.log")"
else echo "FAIL notice:"; cat "$TMP/notice.log"; fail=1; fi
for d in "$ROOT"/tests/static/notice/reject/*/; do
  [ -d "$d" ] || continue
  n=$(basename "$d")
  if python3 "$ROOT/tests/static/notice.py" "$d" > "$TMP/notice-$n.log" 2>&1; then echo "FAIL notice/reject/$n: should be rejected"; fail=1
  elif grep -qF -- "$(cat "$d/expect")" "$TMP/notice-$n.log"; then echo "ok   notice/reject/$n"
  else echo "FAIL notice/reject/$n: rejected, but not with: $(cat "$d/expect")"; cat "$TMP/notice-$n.log"; fail=1; fi
done

# The app's native tests (`bats test --only native`; keyword: w3c report commit, #924): the commit check of
# w3c-epub-tests report (src/w3c_commit.bats), forty zeros among the commits it refuses. Run in a copy kept in
# the work directory, as the lints are; one call of bats, which has no driver the groups could name instead
native="$TMP/native"
mkdir -p "$native"
cp -R "$ROOT/src" "$ROOT/bats.toml" "$ROOT/bats.lock" "$native/"
if (cd "$native" && bats test --only native --repository "$repository") > "$TMP/native-tests.log" 2>&1; then echo "ok   native tests: $(grep -c '^  PASS' "$TMP/native-tests.log") passed"
else echo "FAIL native tests:"; cat "$TMP/native-tests.log"; fail=1; fi
fi

# The solver's own fixtures (the bats program of tests/static/solver/runner, quire#594, quire#1209): true and false statements
# of the shapes the proofs use, run by the patsopt on the machine (CI's is the
# infinite-precision build; the -int build is known to accept 5 of the false
# ones), so a move back to a solver that cannot be trusted fails here. Each reject fixture says how it is
# rejected (its .expect). The fixtures written from the sources (quire#837 to #841: the palette's luminance
# constants, the lemmas no mutation reaches, the guard of each dataprop constructor, the contexts the audit
# flags) are written again from the modules and the locked packages and must be what is committed
if named solver; then
  if ! (cd "$ROOT/tests/static/solver/runner" && bats build --only debug --repository "$repository") > "$TMP/solver-build.log" 2>&1; then
    echo "FAIL solver: the runner does not build:"; cat "$TMP/solver-build.log"; fail=1
  elif "$ROOT/tests/static/solver/runner/dist/debug/solver" --ats-home "$HOME/.bats/ats2" --dir "$ROOT/tests/static/solver" --work "$TMP" > "$TMP/solver.log" 2>&1; then echo "ok   solver: $(tail -1 "$TMP/solver.log")"
  else echo "FAIL solver:"; grep -v '^ok' "$TMP/solver.log"; fail=1; fi
  tool="$ROOT/tools/solver-fixtures"
  if (cd "$tool" && bats build --repository "$repository") > "$TMP/solver-fixtures-build.log" 2>&1; then
    for generator in shade blend contrast harmony luminance lemmas guards vacuity; do
      if "$tool/dist/debug/solver_fixtures" "$generator" --check --root "$ROOT" \
          --modules "$tool/bats_modules" --lock "$tool/bats.lock" > "$TMP/solver-$generator.log" 2>&1; then echo "ok   solver/$generator: $(tail -1 "$TMP/solver-$generator.log")"
      else echo "FAIL solver/$generator:"; cat "$TMP/solver-$generator.log"; fail=1; fi
    done
  else echo "FAIL solver/solver_fixtures (build):"; cat "$TMP/solver-fixtures-build.log"; fail=1; fi
fi

# The fixtures (bats-lang/bats#267): `bats fixtures` copies the checkout to
# $TMP/app, which the check above left its build in, and keeps its memo in
# $TMP/memo. With none named, every fixture
if [ -n "$fixtures" ]; then
  only=""
  if [ $all = no ]; then
    for member in $fixtures; do only="$only --only $member"; done
  fi
  if (cd "$ROOT" && bats fixtures tests/static $only $cold --work "$TMP" --memo "$TMP/memo" \
        --repository "$repository"); then :
  else fail=1; fi
fi
# Every lemma of the proof modules has its false variant rejected
# (mutation_check.py, quire#594): a mutant the compiler accepts is a lemma
# whose context is contradictory. Runs in the checked copy after the
# fixtures (it leaves its build changed) and puts each module back.
for member in $mutation_run; do
  # the compiler's answers are kept in the group's memo (#1113, keyword: mutation memo)
  if (cd "$app" && QUIRE_MUTATION_MEMO="$TMP/memo" BATS_CHECK="bats check --repository $repository" python3 "$ROOT/tests/static/mutation_check.py" \
        --run "$app" --root "$ROOT" $mutation_diff --known "$ROOT/tests/static/mutation_known.txt" \
        --member "$member") > "$TMP/mutation.log" 2>&1; then echo "ok   $member: $(tail -1 "$TMP/mutation.log")"
  else echo "FAIL $member:"; cat "$TMP/mutation.log"; fail=1; fi
done
exit $fail
