// stability.spec.js with the reading ruler on (#566): the same tests, unchanged, each book opened with the Lightbox ruler chosen.
// The ruler is an option of this file's tests (fixtures.js, readingRuler), so no other spec of the run has it (quire#1558).
// This file and stability.spec.js are in different groups (tests/groups.json): Playwright refuses a run that has both, since
// one test file imports the other. No test is written here: Playwright counts these tests as stability.spec.js's, and a test of
// this file's own would make it a second file, which scripts/ci-groups.py refuses (a group's run has one file for each spec).
import { test } from './fixtures.js'; // global-setup.js asks every spec for the stall watch: the tests are stability.spec.js's own
import './stability.spec.js';

test.use({ readingRuler: 'Lightbox' });
