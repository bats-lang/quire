---
paths:
  - tests/**
---

# The non-bats files of tests/ (quire#916, from quire#730; keyword: tests-non-bats)

The rule (owner, quire#646): we write no non-bats code of our own unless it is impossible in bats, a
dependency's own format, or a tool used as it is. Each row is one category: (a) impossible in bats
today (the missing capability is a ticket in the package that owns it), (b) a dependency's own
format or configuration, (c) ours and movable (a ticket, label `shell`, p2). Line counts are of
main at the time of writing.

| File | Lines | Category | Why / ticket |
|---|---|---|---|
| `tests/static/run.sh` | 361 | (c) | quire#598 (fold the static-test runner into bats) |
| `tests/static/case_plus.py` | 69 | (c) | quire#912 (deleted with bats's plain-case lint) |
| `tests/version/same.sh` | 73 | (c) | quire#912 (moves to bats with the version words) |
| `tests/static/literals.py`, `keys.py`, `ids.py`, `glyphs.py`, `notice.py`, `next.py`, `has_root.py`, `groups.py` | 57, 31, 295, 36, 41, 45, 41, 92 | (c) | quire#598, its table of checkers: each goes by a type or a compiler check |
| `tests/static/groups/reject/*/scripts/record_tables.py`, `*/e2e/old-library.spec.js.fixture` (3 each) | | (c) | copies for `groups.py`'s fixtures: quire#598, and quire#920 (`scripts/record_tables.py`) |
| `tests/static/among.py`, `anchors.py` | 79, 83 | (c) | quire#1212 |
| `tests/static/e2e_waits.py`, `e2e_waits_test.py` | 161, 132 | (c) | quire#1205 |
| `tests/static/guidelines.py`, `guidelines_test.py` | 729, 1494 | (c) | quire#1206 (the bats side is bats-lang/bats#431) |
| `tests/static/mutation_check.py`, `mutation_test.py` | 916, 460 | (c) | quire#1207 |
| `tests/static/proofs_audit.py`, `proofs_audit_test.py` | 412, 98 | (c) | quire#1208 |
| `tests/static/solver.py` | 155 | (c) | quire#1209 |
| `tests/static/proof_sources.py`, `tests/static/solver/gen_*.py` (seven) | 195, 53 to 296 | (c) | quire#1210 |
| `tests/static/pre_push_test.py` | 406 | (c) | quire#1213 (with `scripts/pre-push.py`, which quire#915's table does not list) |
| `tests/static/affected_test.py` | 897 | (c) | quire#1214 (waits for quire#919, `scripts/affected.py`) |
| `tests/static/page_state_no_value.py` | 175 | (c) | quire#1215 |
| `tests/cfi/run.sh`, `tests/codec/run.sh`, `tests/css-size/run.sh` | 38, 36, 43 | (a) | no bats command builds a test package from chosen modules of a bin package, nor for native a module written for wasm: bats-lang/bats#668 |
| `tests/layout-cap/check.mjs` | 74 | (b) | a node test of `e2e/helpers.js`, Playwright's JavaScript (quire#918 inventories e2e/): JavaScript is what runs it |
| `tests/cfi/bats.toml`, `bats.lock`, `tests/codec/*`, `tests/css-size/*` (same two) | | (b) | bats's own package and lock format, read by the scripts above |
| `tests/groups.json`, `tests/static/affected/cases.json` | | data | read by quire#919's replacement and by quire#1214 |
| `tests/static/*.tsv`, `mutation_known.txt`, `mutation_modules.txt`, `proofs_audit_verdicts.txt`, `solver/known-unsound-int-0.4.1`, `pre_push/*` | | data | lists and locks the checkers above read; they move with them |
| `tests/static/guidelines/**/*.yml`, `expect`, `tests/static/**/accept`, `reject` (`.dats`, `.expect`, `.bats`, `file`, `before`), `tests/cfi/fixtures/*` | | data | test inputs, not code (the `.dats` are written by quire#1210's generators) |

Every (a) and (c) row has its ticket; the (b) and data rows have none. A file that moves is deleted
in the pull request of its ticket, and its row here with it.
