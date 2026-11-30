---
paths:
  - .github/workflows/**
  - .github/actions/**
---

# Shell of ours in quire's workflows and actions (quire#917, keyword: shell inventory workflows)

Every `run:` body of `.github/workflows/*.yml` and `.github/actions/*` that does more than call one bats subcommand or one third-party tool is code we wrote (CLAUDE.md, "We write bats, not shell"). Categories: (a) impossible in bats today, the missing capability a ticket in the package that owns the platform; (b) a dependency's own format, kept; (c) ours and movable, a ticket.

A body that is one call (`bats build`, `cp`, `chmod`, `sleep`, `npm test`, `node file.js`, one script of ours) is not a row: the script it calls is a row of quire#915 (scripts/), quire#916 (tests/) or quire#918 (e2e/ and ux-review/). Files with no `run:` body: `canonical-files.yml`, `relock.yml`, `text-lint.yml`.

| File and step | Category | Ticket |
|---|---|---|
| `.github/actions/build-cache/action.yml`, "Name the cache" (two `echo`) | (c) | quire#727 |
| `check.yml`, 7 "Start the job's clock" and 7 "How long the job took" steps | (c) | quire#1195 |
| `check.yml`, "What this run has to run" and "What this group compares with" (`case` on the event, `git rev-parse`) | (c) | quire#1196 |
| `check.yml`, "Play signing SHA-1", and `sync-identity.yml`, "Sync client IDs" | (c) | quire#1197 (after quire#923) |
| `check.yml`, "Verify PWA output" | (c) | quire#1198 |
| `check.yml`, "Make the book to share" (`node -e`) | (c) | quire#1199 (follows quire#918) |
| `check.yml`, "The queue run's number" | (c) | quire#1200 |
| `check.yml`, job `check`: "What the plan selected", "The app passed its check", "Why the groups did not run again", "A draft ran plan and build only" | (c) | quire#1201 |
| `check.yml`, "Run e2e tests" | (c) | quire#1202 (with pwa#260) |
| `check.yml`, "Download Chromium's AddressSanitizer build" (`curl`, `sha256sum`, `unzip`, `df`, `apt-get`) | (a): bats cannot fetch a URL and check its sha256 | bats#667 |
| `mutation.yml`, the matrix step (`echo`, `sed`, `python3 -c`) | (c) | quire#1203 |
| `mutation.yml`, "Open an issue" (`date`) | (c) | quire#1204 |
| `supersede.yml`, "Cancel the queue runs this group supersedes" (25 lines) | (c) | quire#729 and quire#914 |
| `check.yml` and `deploy.yml`, calls of `scripts/ci-groups.py`, `scripts/sync-clients.sh`, `tests/*/run.sh`, `tests/version/same.sh`, `tests/static/guidelines.py` | one call each; the scripts are rows of | quire#919, quire#923, quire#916 |
| `sync-providers.yml`, three calls of `scripts/sync-providers.py` | one call each; the script is a row of | quire#923 |
| Android, release, version, stall capture, Pages deploy copies | moved to pwa | quire#913 |

(b) has no row: no `run:` body of quire is a dependency's own format.
