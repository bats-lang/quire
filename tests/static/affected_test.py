#!/usr/bin/env python3
"""Tests of the rule that says which groups a change can affect (quire#619).

scripts/affected.py selects, from the paths of a change, the e2e specs and the
static members that can have a different result, and a path it does not know
selects everything. What is tested here:

* the graph of the e2e specs, on a small tree built for the purpose: a spec
  reaches what it imports, however far, by `import`, `import()` and
  `require`; a commented import is none; a module no spec reaches, an asset
  nobody names and a deletion select every spec;
* the cases in tests/static/affected/cases.json, on the real groups and the
  real specs: docs only, a spec only, a books module, a fixture only, the
  app's source, each file of the CI, the pins, an unknown path, an empty diff;
* the table over the repository: no spec and no fixture can be skipped by a
  change to itself, every file gets a rule or the fail-closed answer, and a
  change to every file is explained;
* the rules that select nothing for a kind (docs, the other workflows, the
  build job's tests, the home page for the static tests): nothing that could
  read the path names it (`Readers`), so the claim is checked against the
  text of the e2e suite, the static tests and the app's staloads, and not
  only believed. That is a test of the table, not a proof of it;
* the local run (`scripts/ci-groups.py local`, quire#957 and #1006): the rule's part of it
  (`LocalRun`), the command and its merge of the fixtures `bats fixtures --changed-since` lists
  (`LocalCommand`, `ListedFixtures`, `ChangedSince`), with a stand-in for bats: the list itself is bats's own.

No bats and no patsopt: it reads files (and runs git on a repository of its own).

usage: python3 tests/static/affected_test.py
"""
import contextlib
import importlib.util
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from collections import Counter
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'scripts'))
import affected as af  # noqa: E402

GROUPS = json.loads((ROOT / 'tests' / 'groups.json').read_text())
SKIPPED_DIRECTORIES = {'.git', 'node_modules', 'build', 'dist', 'bats_modules', 'test-results', 'playwright-report'}


def tracked_files():
    """Every file of the checkout a change could touch (no git needed)."""
    found = []
    for directory, names, files in os.walk(ROOT):
        names[:] = sorted(name for name in names if name not in SKIPPED_DIRECTORIES)
        for name in sorted(files):
            found.append(os.path.relpath(os.path.join(directory, name), ROOT))
    return found


def run_plan(changes, root=ROOT, groups=GROUPS, mutation=lambda members: False):
    return af.plan(groups, changes, af.Tree(str(root)), mutation)


def running(result):
    """(e2e groups that run, static members that run) of a plan."""
    groups = {group for group, run in result['e2e'].items() if run}
    members = set()
    for info in result['static'].values():
        members.update(info['members'].split())
    return groups, members


def non_mutation_members():
    return {member for members in GROUPS['static'].values() for member in members
            if not member.startswith('mutation/')}


class Graph(unittest.TestCase):
    """The import graph, on a tree of its own."""

    FILES = {
        'e2e/a.spec.js': "import { test } from './fixtures.js';\nimport { book } from './a-books.js';\n",
        'e2e/b.spec.js': "import { test } from './fixtures.js';\nconst { nested } = require('./sub/nested.js');\n",
        'e2e/c.spec.js': "import { test } from './fixtures.js';\nconst later = await import('./later.js');\n",
        'e2e/d.spec.js': "import './effect.js';\n// import { gone } from './commented.js';\n/* import { gone } from './block.js'; */\n",
        'e2e/fixtures.js': "export const test = 1;\n",
        'e2e/a-books.js': "import { zip } from './zip.js';\nconst font = new URL('./face.ttf', import.meta.url);\n",
        'e2e/zip.js': "export const zip = 1;\n",
        'e2e/sub/nested.js': "import { zip } from '../zip.js';\nconst data = 'old/9ce.json';\n",
        'e2e/later.js': "export const later = 1;\n",
        'e2e/effect.js': "export const effect = 1;\n",
        'e2e/commented.js': "export const gone = 1;\n",
        'e2e/block.js': "export const gone = 1;\n",
        'e2e/lonely.js': "export const alone = 1;\n",
        'e2e/face.ttf': 'font',
        'e2e/old/9ce.json': '{}',
        'e2e/unnamed.bin': 'bytes',
        'e2e/global-setup.js': "export default 1;\n",
    }

    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        for path, text in self.FILES.items():
            full = Path(self.directory.name) / path
            full.parent.mkdir(parents=True, exist_ok=True)
            full.write_text(text)
        self.tree = af.Tree(self.directory.name)

    def selected(self, path, status='M'):
        name, picked = af.classify(path, status, self.tree)
        return picked.e2e

    def test_a_spec_is_itself(self):
        self.assertEqual(self.selected('e2e/a.spec.js'), {'e2e/a.spec.js'})

    def test_what_a_spec_imports_selects_it(self):
        self.assertEqual(self.selected('e2e/a-books.js'), {'e2e/a.spec.js'})

    def test_however_far(self):
        # zip.js is imported by a-books.js (a.spec) and by sub/nested.js (b.spec)
        self.assertEqual(self.selected('e2e/zip.js'), {'e2e/a.spec.js', 'e2e/b.spec.js'})

    def test_a_shared_helper_selects_every_spec_that_imports_it(self):
        self.assertEqual(self.selected('e2e/fixtures.js'), {'e2e/a.spec.js', 'e2e/b.spec.js', 'e2e/c.spec.js'})

    def test_require_and_dynamic_import_and_side_effect_import(self):
        self.assertEqual(self.selected('e2e/sub/nested.js'), {'e2e/b.spec.js'})
        self.assertEqual(self.selected('e2e/later.js'), {'e2e/c.spec.js'})
        self.assertEqual(self.selected('e2e/effect.js'), {'e2e/d.spec.js'})

    def test_a_commented_import_is_none(self):
        self.assertEqual(self.selected('e2e/commented.js'), af.ALL)
        self.assertEqual(self.selected('e2e/block.js'), af.ALL)

    def test_a_module_no_spec_reaches_selects_every_spec(self):
        self.assertEqual(self.selected('e2e/lonely.js'), af.ALL)
        self.assertEqual(self.selected('e2e/global-setup.js'), af.ALL)

    def test_an_asset_a_module_names(self):
        self.assertEqual(self.selected('e2e/face.ttf'), {'e2e/a.spec.js'})

    def test_an_asset_by_the_directory_a_module_names(self):
        self.assertEqual(self.selected('e2e/old/9ce.json'), {'e2e/b.spec.js'})

    def test_an_asset_nobody_names_selects_every_spec(self):
        self.assertEqual(self.selected('e2e/unnamed.bin'), af.ALL)

    def test_a_deletion_selects_every_spec(self):
        self.assertEqual(self.selected('e2e/a-books.js', 'D'), af.ALL)
        self.assertEqual(self.selected('e2e/face.ttf', 'D'), af.ALL)

    def test_a_new_module_nothing_imports_yet_selects_every_spec(self):
        self.assertEqual(self.selected('e2e/brand-new.js', 'A'), af.ALL)

    def test_comments_are_dropped_and_strings_with_slashes_are_not(self):
        text = af.strip_comments("a(); // note\nconst u = 'https://x.test/y'; /* b */ c();\n")
        self.assertIn('https://x.test/y', text)
        self.assertNotIn('note', text)
        self.assertNotIn(' b ', text)


class StripComments(unittest.TestCase):
    """strip_comments and the import pattern on the text shapes that can
    hide an import (#656)."""

    def imports(self, text):
        return af.IMPORT.findall(af.strip_comments(text))

    def test_a_glob_in_a_string_starts_no_block_comment(self):
        text = "const files = 'e2e/*.js';\nimport { book } from './books.js';\nconst end = '*/';\n"
        self.assertEqual(self.imports(text), ['./books.js'])

    def test_a_glob_in_a_string_before_a_real_block_comment(self):
        text = "const g = 'e2e/*.js'; import './x.js'; /* c */ y();\n"
        self.assertEqual(self.imports(text), ['./x.js'])
        self.assertNotIn(' c ', af.strip_comments(text))

    def test_a_double_quoted_and_a_template_string_are_kept(self):
        text = 'const a = "x/*y"; const b = `p//q`; import "./z.js";\n'
        stripped = af.strip_comments(text)
        self.assertIn('"x/*y"', stripped)
        self.assertIn('`p//q`', stripped)
        self.assertEqual(self.imports(text), ['./z.js'])

    def test_a_line_comment_marker_in_a_string_is_not_a_comment(self):
        self.assertEqual(self.imports("const u = 'a//b'; import './x.js'\n"), ['./x.js'])

    def test_a_quote_in_a_comment_starts_no_string(self):
        text = "// it's here\nimport './x.js';\n/* don't */ import './y.js';\n"
        self.assertEqual(self.imports(text), ['./x.js', './y.js'])

    def test_a_commented_import_is_dropped_whatever_the_comment(self):
        text = "// import './a.js'\n/* import './b.js'; */\n/*\n * import './c.js'\n */\nimport './d.js';\n"
        self.assertEqual(self.imports(text), ['./d.js'])

    def test_a_block_comment_ends_at_the_first_close(self):
        self.assertEqual(self.imports("/* a */ import './x.js'; /* b */\n"), ['./x.js'])

    def test_a_trailing_line_comment_keeps_the_code_before_it(self):
        self.assertEqual(self.imports("import './x.js'; // import './y.js'\n"), ['./x.js'])

    def test_a_template_literal_without_substitution_is_an_import(self):
        self.assertEqual(self.imports("const m = await import(`./c.js`);\nrequire(`./d.js`);\n"), ['./c.js', './d.js'])

    def test_a_template_literal_with_substitution_is_not_a_static_specifier(self):
        # not seen: nothing in e2e/ writes one (a gap of the rule, not a pass)
        self.assertEqual(self.imports("await import(`./book-${name}.js`);\n"), [])

    def test_a_misread_quote_costs_its_line_not_the_file(self):
        text = "const quote = /'/; const x = 1;\nimport './x.js';\n"
        self.assertEqual(self.imports(text), ['./x.js'])


class Workflow(unittest.TestCase):
    """The jobs read the plan so that a group it does not name is not
    skipped (#656). In an expression `null == false` is true (a loose
    comparison turns both into 0), so `!= false` would skip a missing group;
    the text of the entry, 'null' against 'false', tells them apart. This
    reads the workflow's text: the expression itself runs only on GitHub."""

    TEXT = (ROOT / '.github' / 'workflows' / 'check.yml').read_text()

    def test_the_plan_has_an_entry_for_every_group(self):
        result = run_plan([('M', 'README.md')])
        self.assertEqual(sorted(result['e2e']), sorted(GROUPS['e2e']))
        self.assertEqual(sorted(result['static']), sorted(GROUPS['static']))

    def test_an_e2e_group_is_skipped_only_when_the_plan_says_false(self):
        reads = re.findall(r"\$\{\{[^}]*e2e_run\)\[matrix\.group\][^}]*\}\}", self.TEXT)
        self.assertEqual(len(reads), 1)
        self.assertIn("toJSON(fromJSON(needs.plan.outputs.e2e_run)[matrix.group]) == 'false' && 'no' || 'yes'", reads[0])

    def test_no_job_reads_a_group_of_the_plan_as_a_bare_truth_value(self):
        for read in re.findall(r"[^\n]*_run\)\[matrix\.group\][^\n]*", self.TEXT):
            with self.subTest(read):
                self.assertTrue("toJSON(" in read or ".members" in read or ".bats" in read, read)

    def test_a_static_group_the_plan_does_not_name_fails_its_job(self):
        self.assertIn("if: toJSON(fromJSON(needs.plan.outputs.static_run)[matrix.group]) == 'null'", self.TEXT)
        step = self.TEXT.index('- name: The plan names this group')
        self.assertIn('exit 1', self.TEXT[step:step + 600])


    def job(self, name):
        """The text of one job of check.yml (its block under `jobs:`)."""
        found = re.search(rf'(?ms)^  {re.escape(name)}:\n(.*?)(?=^  [a-z0-9-]+:\n|\Z)', self.TEXT)
        self.assertIsNotNone(found, name)
        return found.group(1)

    def test_the_build_the_android_job_and_the_release_do_not_read_the_plan(self):
        for name in ('checked', 'build', 'android', 'play-internal'):
            with self.subTest(name):
                self.assertNotIn('needs.plan', self.job(name))
                self.assertNotIn('plan.outputs', self.job(name))

    NOT_DRAFT = "(github.event_name != 'pull_request' || !github.event.pull_request.draft)"

    def test_the_build_and_the_android_job_are_never_skipped_by_the_plan(self):
        """Android's required contexts exist only if the job runs, and it needs the
        build's artifact: neither reads the plan, so the plan cannot skip them. The
        `if` of `checked` and of the build is the `destroyed` one alone (a draft runs
        them, #978, keyword: draft); the Android job's `if` is that the app check,
        the output of the job `checked`, succeeded (keyword: checked app, #974) and
        that the pull request is not a draft, which is the owner's rule and not the
        plan's skip logic, so a ready pull request reports its contexts and the
        Android job is skipped only with the build, its failed check or a draft,
        never by the plan."""
        for name in ('checked', 'build'):
            with self.subTest(name):
                self.assertEqual(re.findall(r'(?m)^    if: .*$', self.job(name)),
                                 ["    if: github.event.action != 'destroyed'"])
        self.assertEqual(re.findall(r'(?m)^    if: .*$', self.job('android')),
                         [f"    if: needs.checked.outputs.app == 'success' && {self.NOT_DRAFT}"])
        self.assertIn('needs: [build, checked]', self.job('android'))

    def test_a_draft_pull_request_runs_plan_build_and_check_and_skips_the_rest(self):
        """plan, checked and build carry no draft condition; static, e2e and android
        carry it and `check` asks for plan, checked and build only on a draft (#978). Only a
        `pull_request` event has a draft, so push, schedule, workflow_dispatch and
        merge_group stay as they were."""
        self.assertEqual(re.findall(r'(?m)^    if: .*$', self.job('plan')),
                         ["    if: ${{ !cancelled() && github.event.action != 'destroyed' }}"])
        self.assertEqual(re.findall(r'(?m)^    if: .*$', self.job('check')),
                         ["    if: always() && github.event.action != 'destroyed'"])
        self.assertIn("jobs: plan checked build\n", self.job('check'))
        for name in ('static', 'e2e', 'android'):
            with self.subTest(name):
                self.assertEqual(re.findall(r'(?m)^    if: .*$', self.job(name)),
                                 [f"    if: needs.checked.outputs.app == 'success' && {self.NOT_DRAFT}"])
        for name in ('static', 'e2e'):
            with self.subTest(name):
                self.assertIn('plan', re.search(r'(?m)^    needs: .*$', self.job(name)).group(0))
        self.assertIn('types: [opened, synchronize, reopened, ready_for_review]', self.TEXT)

    def test_every_job_of_this_workflow_prints_how_long_it_took_in_its_last_step(self):
        """#1113 (keyword: job clock), #1195: the last step of a job, which runs always, calls the
        bats program tools/job-clock, which prints `job took N s` (the seconds since the job's first
        step: the time of the event file's directory, which the runner makes then; the file itself is
        written again as each step starts, #1437), so a grep of the log of each job shows the cold run of a
        pin move under 1800 s. No job has shell of its own for the clock. A static group or an e2e
        group the plan ended after its first step has no compiler and prints no line. The android and
        play-internal jobs call pwa's workflows and have no steps of their own."""
        end = ('- name: How long the job took\n        if: always()%s\n'
               '        run: tools/job-clock/dist/debug/job_clock "$GITHUB_EVENT_PATH" "$RUNNER_TEMP/job-clock-now"')
        gates = {'static': " && env.GROUP_BATS == 'yes'", 'e2e': " && env.GROUP_RUN == 'yes'"}
        self.assertNotIn('JOB_STARTED', self.TEXT)
        self.assertNotIn('date +%s', self.TEXT)
        for name in ('queue', 'plan', 'checked', 'build', 'static', 'e2e', 'check'):
            with self.subTest(name):
                steps = self.job(name).split('    steps:\n', 1)[1]
                body = '\n'.join(line for line in steps.split('\n') if not line.lstrip().startswith('#'))
                self.assertTrue(body.rstrip().endswith(end % gates.get(name, '')), 'last step')
                self.assertEqual(body.count('job_clock "$GITHUB_EVENT_PATH"'), 1)
                self.assertIn('- name: Build the job clock command', body)
                self.assertLess(body.index('Build the job clock command'), body.index('How long the job took'))

    def test_the_queue_job_calls_queue_passed_by_commit_and_the_groups_read_its_skip(self):
        """#882: pwa's queue-passed is called by commit in its own job, the static and
        e2e groups read its `skip` and end after their first step on `true`, `check`
        needs it and reports its run-url, and the relock moves its pin."""
        self.assertRegex(self.job('queue'),
                         r'uses: bats-lang/pwa/\.github/actions/queue-passed@[0-9a-f]{40} # pwa main [0-9a-f]{7}\n')
        self.assertIn('actions: read', self.job('queue'))
        self.assertIn("needs.queue.outputs.skip != 'true'", self.job('static'))
        self.assertIn("needs.queue.outputs.skip == 'true' && 'no'", self.job('e2e'))
        for name in ('static', 'e2e', 'check'):
            with self.subTest(name):
                self.assertIn('queue', re.search(r'(?m)^    needs: .*$', self.job(name)).group(0))
        self.assertIn('needs.queue.outputs.run_url', self.job('check'))
        self.assertIn('jobs: plan queue checked build static e2e', self.job('check'))
        relock = (ROOT / '.github' / 'workflows' / 'relock.yml').read_text()
        self.assertIn('bats-lang/pwa/.github/actions/queue-passed\n', relock)

    def test_the_check_job_writes_no_summary_of_its_own(self):
        """#1201: the check job's facts are step names and the aggregator's, not `echo` into
        the step summary (we write bats, not shell)."""
        self.assertNotIn('GITHUB_STEP_SUMMARY', self.job('check'))
        self.assertIn('jobs: app', self.job('check'))

    def test_the_build_the_android_job_and_the_release_do_not_read_the_queue(self):
        for name in ('checked', 'build', 'android', 'play-internal'):
            with self.subTest(name):
                self.assertNotIn('needs.queue', self.job(name))
                self.assertNotIn('queue.outputs', self.job(name))

    def test_main_gets_the_memo_of_the_queue_run_that_passed_the_commit(self):
        """#1113 (keyword: memo transfer): a cache of a pull request or a merge group is
        readable by its ref only, and main's push runs no group when the queue passed
        the commit, so the queue's group uploads its memo and that push downloads it
        from the queue run and saves it as main's."""
        static = self.job('static')
        self.assertIn("if: github.event_name == 'merge_group' && env.GROUP_BATS == 'yes'", static)
        self.assertIn("if: github.event_name == 'push' && needs.queue.outputs.skip == 'true'", static)
        self.assertIn('run-id: ${{ needs.queue.outputs.run_id }}', static)
        self.assertIn("steps.take.outcome == 'success'", static)
        self.assertIn('actions: read', static)
        # the push without a queue run saves what its own cold run made, as before
        self.assertIn("(github.event_name == 'pull_request' || github.event_name == 'push')", static)
        self.assertIn('run_id: ${{ steps.number.outputs.id }}', self.job('queue'))
        # the number is cut by the bats program tools/run-id, not by a shell expansion (#1200)
        self.assertIn('run: tools/run-id/dist/debug/run_id "$RUN_URL" >> "$GITHUB_OUTPUT"', self.job('queue'))
        self.assertNotIn('RUN_URL##', self.job('queue'))

    def test_a_merge_group_plans_the_whole_check(self):
        scope = self.job('plan')[self.job('plan').index('id: scope'):]
        self.assertIn('scripts/ci-groups.py plan-event ${{ github.event_name }} ${{ needs.queue.outputs.skip }}', scope)
        self.assertNotIn('rev-parse', scope.split('\n      - name:')[0])

    def test_the_base_of_each_event_is_chosen_by_ci_groups(self):
        spec = importlib.util.spec_from_file_location('ci_groups_event', ROOT / 'scripts' / 'ci-groups.py')
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        self.assertEqual(module.event_base('pull_request', 'abc'), ('abc', False))
        self.assertEqual(module.event_base('merge_group', 'abc'), ('abc', True))
        for event in ('push', 'workflow_dispatch', 'schedule'):
            self.assertEqual(module.event_base(event, 'abc'), ('none', False))

    def test_no_run_body_of_check_yml_chooses_by_the_event_name(self):
        text = (ROOT / '.github' / 'workflows' / 'check.yml').read_text()
        self.assertNotIn('rev-parse HEAD^1', text)
        self.assertIn('scripts/ci-groups.py base-event ${{ github.event_name }}', text)

    def test_mutation_groups_are_the_static_groups_named_mutation(self):
        spec = importlib.util.spec_from_file_location('ci_groups_mutation', ROOT / 'scripts' / 'ci-groups.py')
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        groups = {'static': {'check': [], 'mutation-b': [], 'accepts': [], 'mutation-a': []}}
        self.assertEqual(module.mutation_groups(groups), ['mutation-a', 'mutation-b'])

    def test_the_whole_plan_ignores_the_base(self):
        spec = importlib.util.spec_from_file_location('ci_groups', ROOT / 'scripts' / 'ci-groups.py')
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        with patch.object(module.selection, 'git_changes', side_effect=AssertionError('the diff was read')):
            result = module.plan(GROUPS, 'none', full=True)
        self.assertEqual(set(result['e2e'].values()), {True})
        groups, members = running(result)
        self.assertEqual(members, non_mutation_members())

    def test_a_merge_group_runs_no_mutation_group_whatever_its_base(self):
        """quire#1274: the pull request's run did the mutants of this very diff, and the nightly run
        has them all, so the merge group (full, with a real base) asks the mutation rule with no
        base: no mutation group has a member, and the checker's own selection is never consulted."""
        spec = importlib.util.spec_from_file_location('ci_groups_merge', ROOT / 'scripts' / 'ci-groups.py')
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        with patch.object(module.selection, 'git_changes', side_effect=AssertionError('the diff was read')), \
                patch.object(module, 'mutation_arguments', side_effect=AssertionError('bats was asked')):
            result = module.plan(GROUPS, 'abc', full=True)
        self.assertEqual(set(result['e2e'].values()), {True})
        self.assertEqual(running(result)[1], non_mutation_members())
        for group, info in result['static'].items():
            if all(member.startswith('mutation/') for member in GROUPS['static'][group]):
                self.assertEqual(info, {'members': '', 'bats': False}, group)

    def test_jobs_of_has_a_job_for_each_group_on_any_other_event(self):
        """quire#1274: a push, the nightly run and a dispatch decide per group, so each group keeps its job."""
        module = self.ci_groups('ci_groups_jobs_other')
        result = {'e2e': {group: False for group in GROUPS['e2e']},
                  'static': {group: {'members': '', 'bats': False} for group in GROUPS['static']}}
        for event in ('push', 'schedule', 'workflow_dispatch', None):
            self.assertEqual(module.jobs_of(GROUPS, result, event), (sorted(GROUPS['e2e']), sorted(GROUPS['static'])), event)

    def test_jobs_of_in_a_merge_group_has_no_mutation_group(self):
        module = self.ci_groups('ci_groups_jobs_merge')
        with patch.object(module.selection, 'git_changes', side_effect=AssertionError('the diff was read')), \
                patch.object(module, 'mutation_arguments', side_effect=AssertionError('bats was asked')):
            result = module.plan(GROUPS, 'abc', full=True)
        e2e_jobs, static_jobs = module.jobs_of(GROUPS, result, 'merge_group')
        self.assertEqual(e2e_jobs, sorted(GROUPS['e2e']))
        self.assertEqual([group for group in static_jobs if group.startswith('mutation-')], [])
        self.assertEqual(set(static_jobs), {group for group, info in result['static'].items() if info['members']})

    def test_jobs_of_in_a_pull_request_keeps_a_group_with_something_to_run(self):
        module = self.ci_groups('ci_groups_jobs_pull')
        groups = {'e2e': {'a': ['a.spec.js'], 'b': ['b.spec.js'], 'c': ['c.spec.js']},
                  'static': {'x': ['m1'], 'y': ['m2'], 'z': ['m3']}}
        result = {'e2e': {'a': True, 'b': False},
                  'static': {'x': {'members': 'm1', 'bats': False}, 'y': {'members': '', 'bats': False}}}
        # c and z are not named by the plan: kept, as a group the rule does not know runs
        self.assertEqual(module.jobs_of(groups, result, 'pull_request'), (['a', 'c'], ['x', 'z']))

    def test_jobs_of_with_nothing_to_run_keeps_the_first_group_of_each_kind(self):
        """check's aggregate reads a skipped job as no pass, so one job stays (the first in sorted order)."""
        module = self.ci_groups('ci_groups_jobs_none')
        groups = {'e2e': {'zeta': [], 'beta': []}, 'static': {'rest': [], 'app': []}}
        result = {'e2e': {'zeta': False, 'beta': False},
                  'static': {'rest': {'members': '', 'bats': False}, 'app': {'members': '', 'bats': False}}}
        for event in ('pull_request', 'merge_group'):
            self.assertEqual(module.jobs_of(groups, result, event), (['beta'], ['app']), event)

    def test_jobs_of_for_a_commit_the_queue_passed_is_one_static_job_and_one_e2e_job(self):
        """quire#1408 (keyword: queue memo): a push the queue passed runs no member, so it gets
        one job of each kind and not one per group, whatever the event's own rule is."""
        module = self.ci_groups('ci_groups_jobs_queue_passed')
        groups = {'e2e': {'zeta': [], 'beta': []}, 'static': {'rest': [], 'app': []}}
        result = {'e2e': {'zeta': True, 'beta': True},
                  'static': {'rest': {'members': 'm1', 'bats': True}, 'app': {'members': 'm2', 'bats': True}}}
        for event in ('push', 'schedule', 'workflow_dispatch'):
            self.assertEqual(module.jobs_of(groups, result, event, True), (['beta'], ['app']), event)
            self.assertEqual(module.jobs_of(groups, result, event), (['beta', 'zeta'], ['app', 'rest']), event)
        self.assertEqual(len(module.jobs_of(GROUPS, result, 'push', True)[0]), 1)
        self.assertEqual(len(module.jobs_of(GROUPS, result, 'push', True)[1]), 1)

    def test_plan_event_takes_the_queues_skip_as_true_false_or_nothing(self):
        module = self.ci_groups('ci_groups_plan_event_skip')
        calls = []
        with patch.object(module, 'write_plan', side_effect=lambda *args: calls.append(args) or 0):
            for extra in ([], ['false'], ['true']):
                self.assertEqual(module.main(['plan-event', 'push'] + extra), 0)
            self.assertEqual(module.main(['plan-event', 'push', 'yes']), 2)
        self.assertEqual([call[3:] for call in calls], [('push', False), ('push', False), ('push', True)])

    def test_the_plan_waits_for_the_queue_and_runs_for_a_draft(self):
        """quire#1408: the plan reads the queue's skip, and a draft's skipped `queue` does not skip it."""
        plan = self.job('plan')
        self.assertRegex(plan, r'(?m)^    needs: queue$')
        self.assertIn("if: ${{ !cancelled() && github.event.action != 'destroyed' }}", plan)

    def test_main_takes_every_memo_of_the_queue_run_in_one_job_and_saves_them_as_one_cache(self):
        """quire#1408: one download of `static-memo-*` and one save, not a step per group; a run of
        a pull request or a merge group restores that cache and then its group's own."""
        static = self.job('static')
        self.assertIn('pattern: static-memo-*', static)
        self.assertIn('name: static-memo-all', static)
        self.assertIn("if: github.event_name == 'push' && steps.take.outcome == 'success'", static)
        self.assertLess(static.index('name: static-memo-all\n          path: ${{ runner.temp }}/quire-static/memos\n'),
                        static.index('name: static-memo-${{ matrix.group }}\n          path: ${{ runner.temp }}/quire-static/memos/static-memo-${{ matrix.group }}'))
        self.assertIn('QUIRE_STATIC_MEMO: ${{ runner.temp }}/quire-static/memos/static-memo-${{ matrix.group }}', static)
        self.assertNotIn('quire-static/memo\n', static)

    def test_both_matrices_read_the_jobs_of_the_plan(self):
        text = (ROOT / '.github' / 'workflows' / 'check.yml').read_text()
        self.assertIn('e2e_jobs: ${{ steps.scope.outputs.e2e_jobs }}', text)
        self.assertIn('static_jobs: ${{ steps.scope.outputs.static_jobs }}', text)
        self.assertIn('group: ${{ fromJSON(needs.plan.outputs.static_jobs) }}', text)
        self.assertIn('group: ${{ fromJSON(needs.plan.outputs.e2e_jobs) }}', text)
        self.assertNotIn('fromJSON(needs.plan.outputs.e2e_run)', text.split('e2e_jobs) }}')[0].rsplit('matrix:', 1)[-1])

    @staticmethod
    def ci_groups(name):
        spec = importlib.util.spec_from_file_location(name, ROOT / 'scripts' / 'ci-groups.py')
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        return module


class Repository(unittest.TestCase):
    """A git repository of the test's own, in self.directory.

    tests/static/run.sh points git at the checkout's repository (GIT_DIR, for the
    app's version): a repository made here must not see it, or `git init` and
    `git commit` act on the checkout's own, so the environment loses every GIT_*
    variable and the test refuses to go on if git does not name its own directory.
    """

    def setUp(self):
        if shutil.which('git') is None:
            self.skipTest('no git')
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        environment = patch.dict(os.environ)
        environment.start()
        self.addCleanup(environment.stop)
        for name in [name for name in os.environ if name.startswith('GIT_')]:
            del os.environ[name]
        self.git('init', '-q')
        top = subprocess.run(['git', 'rev-parse', '--show-toplevel'], cwd=self.directory.name,
                             check=True, capture_output=True).stdout.decode().strip()
        self.assertEqual(os.path.realpath(top), os.path.realpath(self.directory.name))

    def git(self, *arguments):
        subprocess.run(['git', '-c', 'user.name=t', '-c', 'user.email=t@t', *arguments],
                       cwd=self.directory.name, check=True, capture_output=True)

    def write(self, path, text):
        full = Path(self.directory.name) / path
        full.parent.mkdir(parents=True, exist_ok=True)
        full.write_text(text)


class Diff(Repository):
    """The paths a change touched, as git says them (-z: any name)."""

    def test_added_modified_deleted_and_renamed_paths(self):
        self.write('keep.txt', 'one\n')
        self.write('gone.txt', 'two\n')
        self.write('old name.txt', 'a long enough text that git sees the rename\n' * 5)
        self.git('add', '.')
        self.git('commit', '-q', '-m', 'base')
        self.write('keep.txt', 'changed\n')
        self.write('new/\u00e9 new.txt', 'x\n')
        (Path(self.directory.name) / 'gone.txt').unlink()
        (Path(self.directory.name) / 'old name.txt').rename(Path(self.directory.name) / 'new name.txt')
        self.git('add', '-A')
        self.git('commit', '-q', '-m', 'change')
        got = sorted(af.git_changes('HEAD~1', self.directory.name))
        # a rename is its two paths: the old one is gone, the new one is added
        self.assertEqual(got, [('A', 'new name.txt'), ('A', 'new/\u00e9 new.txt'), ('D', 'gone.txt'),
                               ('D', 'old name.txt'), ('M', 'keep.txt')])

    def test_a_base_git_does_not_know_is_an_error_not_an_empty_diff(self):
        self.write('a.txt', 'a\n')
        self.git('add', '.')
        self.git('commit', '-q', '-m', 'base')
        with self.assertRaises(subprocess.CalledProcessError):
            af.git_changes('no-such-revision', self.directory.name)


class MutationArguments(Repository):
    """What `bats mutate` is asked for a mutation member (quire#1351), with a stand-in for bats: which lemmas
    `--diff` and `--shard` take is bats's own, which change runs a module whole is quire's."""

    PIN = 'uses: bats-lang/bats/.github/actions/setup@'

    def setUp(self):
        super().setUp()
        self.module = Workflow.ci_groups('ci_groups_mutation_arguments')
        self.write(self.module.MUTATION_MODULES, '# c\nsrc/crc.bats 3\nsrc/seq.bats\nsrc/small.bats 1 smoke\n')
        self.write('.github/workflows/check.yml', f'{self.PIN}{"a" * 40}\nname: one\n')
        self.write('tests/static/solver/reject/a.dats', 'x\n')
        self.git('add', '.')
        self.git('commit', '-q', '-m', 'one')
        self.asked = []

    def words(self, member, base='HEAD', status=0, out='control src/seq.bats lemma control: P(a)\n'):
        def bats(command, **options):
            self.assertEqual(options['cwd'], self.directory.name)
            self.asked.append(command)
            return subprocess.CompletedProcess(command, status, out, 'no such base')
        return self.module.mutation_arguments(member, base, root=self.directory.name, run=bats)

    def test_a_member_names_its_module_and_part(self):
        parts = self.module.mutation_parts(self.directory.name)
        self.assertEqual(list(parts), ['mutation/crc-part1of3', 'mutation/crc-part2of3', 'mutation/crc-part3of3',
                                       'mutation/seq', 'mutation/small'])
        self.assertEqual(parts['mutation/crc-part2of3'], ('src/crc.bats', 2, 3, False))
        self.assertEqual(parts['mutation/small'], ('src/small.bats', 1, 1, True))

    def test_a_change_goes_by_its_diff_and_no_base_runs_the_part_whole(self):
        self.assertEqual(self.words('mutation/crc-part2of3'), ['--diff', 'HEAD', '--shard', '2/3', 'src/crc.bats'])
        self.assertEqual(self.words('mutation/seq', 'none'), ['--shard', '1/1', 'src/seq.bats'])
        self.assertEqual(self.asked[1], ['bats', 'mutate', '--list', '--shard', '1/1', 'src/seq.bats'])

    def test_no_control_listed_is_nothing_to_run(self):
        self.assertEqual(self.words('mutation/seq', out='UNCHANGED src/seq.bats: no lemma to mutate\n'), [])

    def test_a_bats_that_fails_is_an_error_not_an_empty_selection(self):
        with self.assertRaisesRegex(RuntimeError, 'status 1.*no such base'):
            self.words('mutation/seq', status=1, out='')

    def test_the_check_s_data_alone_runs_the_smoke_modules_whole(self):
        self.write(self.module.MUTATION_MODULES, 'src/seq.bats\nsrc/small.bats 1 smoke\n')
        self.assertNotIn('--diff', self.words('mutation/small'))
        self.assertIn('--diff', self.words('mutation/seq'))

    def test_the_solver_fixtures_run_every_module_whole(self):
        self.write('tests/static/solver/reject/a.dats', 'y\n')
        self.assertNotIn('--diff', self.words('mutation/seq'))

    def test_the_solver_s_pin_runs_every_module_whole_and_another_line_of_its_workflow_does_not(self):
        self.write('.github/workflows/check.yml', f'{self.PIN}{"a" * 40}\nname: two\n')
        self.assertIn('--diff', self.words('mutation/seq'))
        self.write('.github/workflows/check.yml', f'{self.PIN}{"b" * 40}\nname: one\n')
        self.assertNotIn('--diff', self.words('mutation/seq'))


class MutationMember(unittest.TestCase):
    """tests/static/run.sh with one mutation member and a stand-in for bats (quire#1351): the record a lost runner
    leaves names the check it was in (quire#1361), and a check bats stopped at its bound (bats#818) fails the member."""

    #: answers `bats mutate --list` and `bats check`, and keeps the member's own `bats mutate` and what mutation.log held in it
    BATS = '''#!/usr/bin/env python3
import json, os, shutil, sys
here = os.path.dirname(os.path.abspath(__file__))
if sys.argv[1:3] == ['mutate', '--list']:
    print('control src/bookrec.bats lemma control: P(a)')
elif sys.argv[1] == 'mutate':
    with open(os.path.join(here, 'asked.json'), 'w') as asked:
        json.dump(sys.argv[1:], asked)
    print('check src/bookrec.bats: started', file=sys.stderr, flush=True)
    shutil.copy(os.path.join(os.environ['QUIRE_STATIC_WORK'], 'mutation.log'), os.path.join(here, 'during.log'))
    with open(os.path.join(here, 'answer.json')) as answer:
        text, status = json.load(answer)
    print(text)
    sys.exit(status)
'''

    def run_member(self, text, status):
        """(the finished run.sh, the words of `bats mutate`, mutation.log as it was while the check ran)."""
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        here = Path(directory.name)
        (here / 'bats').write_text(self.BATS)
        (here / 'bats').chmod(0o755)
        (here / 'answer.json').write_text(json.dumps([text, status]))
        environment = {name: value for name, value in os.environ.items() if not name.startswith('QUIRE_') and name != 'GIT_DIR'}
        environment.update(PATH=f'{here}:{environment["PATH"]}', QUIRE_STATIC_WORK=str(here / 'work'))
        done = subprocess.run([str(ROOT / 'tests' / 'static' / 'run.sh'), '/packages', 'mutation/bookrec'],
                              env=environment, capture_output=True, text=True)
        self.assertTrue((here / 'asked.json').exists(), f'bats mutate was not asked: {done.stdout}{done.stderr}')
        return done, json.loads((here / 'asked.json').read_text()), (here / 'during.log').read_text()

    def test_a_member_is_one_bats_mutate_and_its_record_names_the_check_while_it_runs(self):
        done, asked, during = self.run_member('9 mutant(s) rejected, 0 accepted', 0)
        self.assertEqual(asked[:3], ['mutate', '--repository', '/packages'])
        self.assertEqual(asked[-3:], ['--shard', '1/1', 'src/bookrec.bats'])
        self.assertIn('--memo', asked)
        self.assertEqual(asked[asked.index('--known') + 1], str(ROOT / 'tests' / 'static' / 'mutation_known.txt'))
        self.assertEqual(during, 'check src/bookrec.bats: started\n')
        self.assertEqual((done.returncode, done.stdout), (0, 'ok   mutation/bookrec: 9 mutant(s) rejected, 0 accepted\n'))

    def test_a_check_stopped_at_its_bound_fails_the_member_with_its_verdict(self):
        for verdict in ('TIMEOUT   src/bookrec.bats: a check ran past 1800 s; its last line: no output',
                        'FLOOD     src/bookrec.bats: a check wrote more than 16777216 bytes; its last line: x'):
            with self.subTest(verdict):
                done, _, _ = self.run_member(verdict, 1)
                self.assertEqual(done.returncode, 1)
                self.assertIn('FAIL mutation/bookrec:\n', done.stdout)
                self.assertIn(verdict, done.stdout)


class Cases(unittest.TestCase):
    """tests/static/affected/cases.json, on the real groups and specs."""

    def test_cases(self):
        cases = json.loads((ROOT / 'tests' / 'static' / 'affected' / 'cases.json').read_text())
        self.assertGreaterEqual(len(cases), 30)
        for case in cases:
            with self.subTest(case['name']):
                result = run_plan([tuple(change) for change in case['changes']])
                groups, members = running(result)
                want = case['e2e']
                if want == 'all':
                    self.assertEqual(groups, set(GROUPS['e2e']))
                elif want == 'none':
                    self.assertEqual(groups, set())
                else:
                    self.assertEqual(groups, set(want))
                want = case['static']
                if want == 'all':
                    self.assertEqual(members, non_mutation_members())
                elif want == 'none':
                    self.assertEqual(members, set())
                else:
                    self.assertEqual(members, set(want))

    def test_no_base_runs_everything_but_the_mutation_groups(self):
        result = run_plan(None)
        groups, members = running(result)
        self.assertEqual(groups, set(GROUPS['e2e']))
        self.assertEqual(members, non_mutation_members())

    def test_the_mutation_groups_are_asked_when_the_rest_runs_whole(self):
        """A run with no base runs the e2e and static groups whole and the mutation groups by the rule
        `run_plan` is given (the merge group's plan asks it with no base, quire#1274)."""
        result = run_plan(None, mutation=lambda members: members[0] == 'mutation/chunk')
        self.assertEqual(result['static']['mutation-chunk']['members'], 'mutation/chunk')
        self.assertEqual(result['static']['mutation-crc-1']['members'], '')
        self.assertEqual(set(result['e2e'].values()), {True})

    def test_the_mutation_rule_decides_its_groups_only(self):
        asked = []

        def mutation(members):
            asked.append(members)
            return members[0] == 'mutation/chunk'
        result = run_plan([('M', 'README.md')], mutation=mutation)
        self.assertEqual(result['static']['mutation-chunk'], {'members': 'mutation/chunk', 'bats': True})
        self.assertEqual(result['static']['mutation-crc-1'], {'members': '', 'bats': False})
        self.assertEqual(len(asked), sum(1 for members in GROUPS['static'].values()
                                         if all(m.startswith('mutation/') for m in members)))
        self.assertEqual(running(result)[1], {'mutation/chunk'})

    def test_checkers_alone_need_the_repository(self):
        # lints/page_state_no_value reads the locked pwa archive from the repository, which only
        # the bats setup gives the job (quire#1156: it ran with repository `none`)
        result = run_plan([('M', 'tests/static/ids.py')])
        self.assertEqual(result['static']['app'], {'members': 'checkers', 'bats': True})
        self.assertEqual(result['static']['accepts'], {'members': '', 'bats': False})

    def test_the_ticket_case_sets_up_bats_for_the_checkers(self):
        # quire#1156's Done-when: a PR that changes only tests/static/guidelines.py, and quire#1154's diff (the PR it
        # failed on: guidelines.py and its test); each selects `checkers` alone, in `app`, with the setup
        for changes in ([('M', 'tests/static/guidelines.py')],
                        [('M', 'tests/static/guidelines.py'), ('M', 'tests/static/guidelines_test.py')]):
            with self.subTest(changes):
                result = run_plan(changes)
                self.assertEqual(result['static']['app'], {'members': 'checkers', 'bats': True})
                self.assertEqual(running(result)[1], {'checkers'})

    def test_a_fixture_needs_the_compiler_in_its_own_group_only(self):
        result = run_plan([('M', 'tests/static/accept/clip-last/expect')])
        own = next(group for group, members in GROUPS['static'].items() if 'accept/clip-last' in members)
        for group, plan in result['static'].items():
            with self.subTest(group):
                if group == own:
                    self.assertEqual(plan, {'members': 'accept/clip-last', 'bats': True})
                else:
                    self.assertEqual(plan['members'], '')


class Table(unittest.TestCase):
    """The table over the repository."""

    def test_every_spec_is_selected_by_a_change_to_itself(self):
        for group, specs in GROUPS['e2e'].items():
            for spec in specs:
                with self.subTest(spec):
                    groups, _ = running(run_plan([('M', f'e2e/{spec}')]))
                    self.assertIn(group, groups)

    def test_every_fixture_is_selected_by_a_change_to_itself(self):
        for group, members in GROUPS['static'].items():
            for member in members:
                if member.startswith(('accept/', 'reject/')):
                    with self.subTest(member):
                        result = run_plan([('M', f'tests/static/{member}/snippet.bats')])
                        self.assertIn(member, result['static'][group]['members'].split())

    def test_every_file_of_the_checkout_is_explained(self):
        unknown, total = [], 0
        tree = af.Tree(str(ROOT))
        for path in tracked_files():
            total += 1
            name, picked = af.classify(path, 'M', tree)
            if name == 'unknown path':
                unknown.append(path)
        print(f'{total} files, {len(unknown)} no rule names (they select everything)', file=sys.stderr)
        self.assertGreater(total, 300)

    def test_a_change_to_a_ci_file_selects_everything(self):
        for path in ('.github/workflows/check.yml', '.github/actions/build-cache/action.yml',
                     'tests/groups.json', 'scripts/ci-groups.py', 'scripts/affected.py',
                     'tests/static/run.sh', 'bats.lock', 'bats.toml', '.github/bats-version'):
            with self.subTest(path):
                name, picked = af.classify(path, 'M', af.Tree(str(ROOT)))
                self.assertEqual((picked.e2e, picked.static), (af.ALL, af.ALL))

    def test_the_mutation_files_are_not_a_fixture(self):
        for path in ('tests/static/mutation_modules.txt', 'tests/static/mutation_known.txt'):
            with self.subTest(path):
                name, picked = af.classify(path, 'M', af.Tree(str(ROOT)))
                self.assertEqual(picked.static, frozenset(['checkers']))

    def test_the_proofs_audit_selects_its_checker_and_the_fixtures_it_names(self):
        for path in ('tests/static/lints/src/proofs_analyse.bats', 'tests/static/lints/src/bin/proofs_audit.bats',
                     'tests/static/proofs-audit/accept/row-with-verdict/verdicts.txt',
                     'tests/static/proofs_audit_verdicts.txt', 'tools/solver-fixtures/src/sources.bats'):
            with self.subTest(path):
                name, picked = af.classify(path, 'M', af.Tree(str(ROOT)))
                self.assertEqual((picked.e2e, picked.static), (af.NONE, frozenset(['checkers', 'solver'])))


class Readers(unittest.TestCase):
    """A rule that selects nothing for a kind says nothing of that kind reads the
    path. Checked against the text of what could."""

    def files_of(self, rule):
        found = []
        for path in tracked_files():
            if rule.covers(path):
                found.append(path)
        return found

    def names_of(self, rule):
        """What a reader would call the files of a rule: their paths, their
        directory, and (for a rule of single files) their names."""
        names = set()
        for glob in rule.globs:
            if glob.endswith('/**'):
                names.add(glob[:-2])
            elif '*' not in glob:
                names.add(glob)
                names.add(os.path.basename(glob))
        for path in self.files_of(rule):
            names.add(path)
            if not any(glob.endswith('/**') for glob in rule.globs):
                names.add(os.path.basename(path))
        return {name for name in names if name}

    def e2e_readers(self):
        """The text the e2e suite is made of."""
        texts = {path: text for path, text in af.Tree(str(ROOT)).texts().items()}
        config = ROOT / 'playwright.config.js'
        texts['playwright.config.js'] = af.strip_comments(config.read_text())
        return texts

    def static_readers(self):
        """The text the static members read: the checkers and the runner, the
        fixtures' own files being snippets of the app and the app's staloads."""
        texts = {}
        for path in tracked_files():
            if path.startswith('tests/static/') and path.endswith(('.py', '.sh')) \
                    and not path.startswith(('tests/static/accept/', 'tests/static/reject/', 'tests/static/affected_test')):
                text = (ROOT / path).read_text(errors='replace')
                texts[path] = af.strip_comments(text) if path.endswith('.js') else strip_hash_comments(text)
            if path.startswith('src/') and path.endswith('.bats'):
                lines = [line for line in (ROOT / path).read_text(errors='replace').splitlines()
                         if re.search(r'\bstaload\b|\binclude\b|\bdynload\b', line)]
                texts[path] = '\n'.join(lines)
        texts['bats.toml'] = (ROOT / 'bats.toml').read_text()
        return texts

    def mentions(self, texts, names):
        named = re.compile(r'(?<![A-Za-z0-9_.-])(' + '|'.join(re.escape(name) for name in sorted(names)) + r')(?![A-Za-z0-9_-])')
        return [f'{path} names {name}' for path, text in texts.items() for name in sorted(set(named.findall(text)))]

    def test_what_selects_no_spec_is_named_by_none(self):
        readers = self.e2e_readers()
        for rule in af.RULES:
            if rule.e2e == af.NONE:
                with self.subTest(rule.name):
                    self.assertEqual(self.mentions(readers, self.names_of(rule)), [])

    def test_what_selects_no_static_member_is_named_by_none(self):
        readers = self.static_readers()
        for rule in af.RULES:
            if rule.static == af.NONE:
                with self.subTest(rule.name):
                    self.assertEqual(self.mentions(readers, self.names_of(rule)), [])

    def test_the_scan_sees_a_reader(self):
        """The scan fails on a file that is named: it is not vacuous."""
        rule = af.Rule('fake', ['home' + 'page/**'], af.NONE, af.NONE)
        hits = self.mentions(self.e2e_readers(), self.names_of(rule))
        self.assertTrue(any('about.spec.js' in hit for hit in hits), hits)


class LocalRun(unittest.TestCase):
    """The local run takes CI's rule for what it does not take from bats: `check`, `checkers`, a
    fixture's own directory and the specs (quire#957, keyword: affected). The fixtures a source
    module reaches are `bats fixtures --changed-since`'s (quire#1006, LocalCommand)."""

    FILES = {
        'src/a.bats': 'val a = 1\n',
        'src/d.bats': 'val d = 1\n',
        'tests/static/accept/in-d/file': 'src/d.bats',
        'tests/static/accept/in-d/before': 'val d = 1',
        'tests/static/accept/in-d/snippet.bats': 'val s = 1',
        'tests/static/reject/in-d-too/file': 'src/d.bats\n',
        'tests/static/reject/in-d-too/before': 'val d = 1',
        'tests/static/reject/in-d-too/snippet.bats': 'val s = 1',
        'tests/static/reject/in-d-too/expect': 'function s\nline 1\nerror',
        'e2e/one.spec.js': "import './shared.js';\n",
        'e2e/two.spec.js': 'export {};\n',
        'e2e/shared.js': 'export {};\n',
    }

    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        for path, text in self.FILES.items():
            full = Path(self.directory.name) / path
            full.parent.mkdir(parents=True, exist_ok=True)
            full.write_text(text)
        self.tree = af.Tree(self.directory.name)

    def plan(self, *changes):
        return af.local_plan([(status, path) for status, path in changes], self.tree)

    def test_a_source_module_selects_check_and_checkers_and_no_fixture(self):
        """The fixtures it reaches come from bats, not from this plan."""
        self.assertEqual(self.plan(('M', 'src/a.bats'))['static'], ['check', 'checkers'])
        self.assertEqual(self.plan(('M', 'src/d.bats'))['static'], ['check', 'checkers'])

    def test_a_shared_spec_module_selects_its_specs_and_the_checkers(self):
        found = self.plan(('M', 'e2e/shared.js'))
        self.assertEqual(found['static'], ['checkers'])
        self.assertEqual(found['e2e'], {'e2e/one.spec.js'})
        self.assertEqual(found['why'], ['M e2e/shared.js: e2e modules -> e2e 1 spec, static checkers'])

    def test_a_module_every_spec_reaches_is_said_as_every_spec(self):
        (Path(self.directory.name) / 'e2e/two.spec.js').write_text("import './shared.js';\n")
        self.assertEqual(af.local_plan([('M', 'e2e/shared.js')], af.Tree(self.directory.name))['why'],
                         ['M e2e/shared.js: e2e modules -> e2e every spec, static checkers'])

    def test_a_change_that_selects_every_spec_is_said_as_every_spec(self):
        """quire#1442: a source module (CI's ALL) and a deleted shared module each name no spec."""
        self.assertEqual(self.plan(('M', 'src/a.bats'))['why'], ['M src/a.bats: the app -> e2e every spec, static all'])
        os.remove(Path(self.directory.name) / 'e2e/shared.js')
        self.assertEqual(af.local_plan([('D', 'e2e/shared.js')], af.Tree(self.directory.name))['why'],
                         ['D e2e/shared.js: e2e modules -> e2e every spec, static checkers'])

    def test_a_change_that_selects_no_spec_is_said_as_none(self):
        self.assertEqual(self.plan(('M', 'tests/static/reject/in-d-too/expect'))['why'],
                         ['M tests/static/reject/in-d-too/expect: a static fixture -> e2e none, static reject/in-d-too'])

    def test_a_spec_only_change_lists_no_fixture(self):
        found = self.plan(('M', 'e2e/two.spec.js'))
        self.assertEqual(found['static'], ['checkers'])
        self.assertEqual(found['e2e'], {'e2e/two.spec.js'})
        self.assertEqual(found['whole'], [])

    def test_a_fixture_change_lists_that_fixture(self):
        self.assertEqual(self.plan(('M', 'tests/static/reject/in-d-too/expect'))['static'], ['reject/in-d-too'])

    def test_notes_list_the_checkers_only(self):
        self.assertEqual(self.plan(('M', '.claude/rules/ci.md'))['static'], ['checkers'])

    def test_a_path_that_runs_the_whole_population_in_ci_is_said_and_lists_no_member_for_it(self):
        found = self.plan(('M', 'bats.lock'), ('M', 'src/d.bats'))
        self.assertEqual(found['whole'], ['bats.lock: CI files'])
        self.assertEqual(found['static'], ['check', 'checkers'])

    def test_an_app_path_outside_src_is_whole(self):
        self.assertEqual(self.plan(('M', 'assets/x.png'))['whole'], ['assets/x.png: the app'])

    def test_no_change_to_go_by_is_whole(self):
        self.assertEqual(self.plan()['whole'], ['no change to go by: everything'])

    def test_a_deleted_module_still_selects_check_and_checkers(self):
        os.remove(Path(self.directory.name) / 'src/d.bats')
        self.assertEqual(self.plan(('D', 'src/d.bats'))['static'], ['check', 'checkers'])

    def test_a_src_change_selects_every_spec(self):
        self.assertEqual(self.plan(('M', 'src/a.bats'))['e2e'], af.ALL)


class LocalCommand(unittest.TestCase):
    """`scripts/ci-groups.py local`, with bats's list stood in for (ListedFixtures is the call) and git's changes given."""

    @classmethod
    def setUpClass(cls):
        spec = importlib.util.spec_from_file_location('ci_groups_local', ROOT / 'scripts' / 'ci-groups.py')
        cls.module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(cls.module)

    def run_local(self, changes, *options, listed=(), failure=None):
        """`local` with git's changes given and bats's list stood in for: self.asked is what it was asked."""
        self.asked = []
        def stand_in(base, repository, environment, run=None):
            self.asked.append((base, repository))
            if failure:
                raise RuntimeError(failure)
            return list(listed)
        out, err = io.StringIO(), io.StringIO()
        with patch.object(self.module.selection, 'git_changes', return_value=changes), \
                patch.object(self.module, 'listed_fixtures', side_effect=stand_in), \
                contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            status = self.module.local(GROUPS, ['origin/main', *options])
        return status, out.getvalue().split('\n')[:-1], err.getvalue()

    LISTED = ['accept/image-roundtrip', 'reject/image-roundtrip-another-book']

    def test_a_change_to_a_module_lists_the_fixtures_bats_lists(self):
        """quire#1006: the fixtures are `bats fixtures --changed-since`'s; quire#890: those anchored in src/bookimage.bats."""
        with patch.dict(os.environ, {'BATS_REPOSITORY': '/repo'}):
            status, lines, err = self.run_local([('M', 'src/bookimage.bats')], listed=self.LISTED)
        self.assertEqual(status, 0)
        self.assertEqual([line for line in lines if not line.startswith('e2e/')],
                         ['accept/image-roundtrip', 'check', 'checkers', 'reject/image-roundtrip-another-book'])
        self.assertEqual(self.asked, [('origin/main', '/repo')])
        self.assertIn('2 fixtures from `bats fixtures tests/static --changed-since origin/main`', err)

    def test_run_gives_bats_its_repository(self):
        with patch.dict(os.environ, {'BATS_REPOSITORY': '/other'}), patch('subprocess.run', return_value=subprocess.CompletedProcess([], 0)):
            self.run_local([('M', 'e2e/folders.spec.js')], '--run', '/repository')
        self.assertEqual(self.asked[0][1], '/repository')

    def test_a_fixture_both_rules_select_is_listed_once(self):
        member = 'reject/image-roundtrip-another-book'
        status, lines, _ = self.run_local([('M', f'tests/static/{member}/expect')], listed=[member])
        self.assertEqual(lines, [member])

    def test_a_bats_that_cannot_list_fails_the_command_and_lists_nothing(self):
        status, lines, err = self.run_local([('M', 'src/bookimage.bats')], failure='bats is not on PATH')
        self.assertEqual((status, lines), (1, []))
        self.assertIn('error: bats is not on PATH', err)

    def test_bats_is_asked_when_no_tracked_file_changed(self):
        """quire#1425: the untracked paths are bats's to find, so its answer is taken for a diff of none."""
        status, lines, _ = self.run_local([], listed=self.LISTED)
        self.assertEqual((status, len(self.asked)), (0, 1))
        self.assertEqual([line for line in lines if not line.startswith('e2e/')], self.LISTED)

    def test_a_spec_only_change_lists_no_fixture(self):
        status, lines, _ = self.run_local([('M', 'e2e/folders.spec.js')])
        self.assertEqual(lines, ['checkers', 'e2e/folders.spec.js'])

    def test_shared_modules_that_reach_every_spec_name_no_spec_on_standard_error(self):
        """quire#1442: a why-line says `every spec` for a shared module that reaches them all; the list is stdout's, once."""
        tree = self.module.selection.Tree(str(ROOT))
        shared = [module for module in tree.texts()
                  if not module.endswith('.spec.js') and tree.reaching([module]) == set(tree.specs())]
        self.assertGreaterEqual(len(shared), 2)
        status, lines, err = self.run_local([('M', module) for module in shared])
        self.assertEqual(status, 0)
        named = [name for name, count in Counter(re.findall(r'[\w.-]+\.spec\.js', err)).items() if count > 1]
        self.assertEqual(named, [])
        for module in shared:
            self.assertIn(f'M {module}: e2e modules -> e2e every spec, static checkers', err)
        self.assertEqual([line for line in lines if line.startswith('e2e/')], [f'e2e/{name}' for name in self.module.specs()])

    def test_the_sample_is_seeded_and_adds_other_fixtures(self):
        changes = [('M', 'src/bookimage.bats')]
        first = self.run_local(changes, '--sample', '5', '--seed', '7')
        second = self.run_local(changes, '--sample', '5', '--seed', '7')
        other = self.run_local(changes, '--sample', '5', '--seed', '8')
        base = self.run_local(changes)
        self.assertEqual(first[1], second[1])
        self.assertNotEqual(first[1], other[1])
        self.assertEqual(len(first[1]), len(base[1]) + 5)
        self.assertIn('seed 7', first[2])

    def run_recording(self, changes, returncodes=(0, 0), options=()):
        calls, codes = [], list(returncodes)
        def fake(command, **options):
            calls.append((command, options))
            return subprocess.CompletedProcess(command, codes.pop(0))
        with patch('subprocess.run', side_effect=fake):
            result = self.run_local(changes, *options, '--run', '/repository')
        return result, calls

    def test_run_passes_the_static_members_then_the_specs_to_their_runners(self):
        (status, lines, _), calls = self.run_recording([('M', 'e2e/folders.spec.js')])
        self.assertEqual(status, 0)
        self.assertEqual([command[1:] for command, _ in calls[:1]], [['/repository', 'checkers']])
        self.assertEqual(calls[1][0][1:], ['test', '--', 'e2e/folders.spec.js'])
        self.assertTrue(calls[1][0][0].endswith('dist/debug/gen-pwa'))

    def run_with(self, changes, *options):
        (status, lines, err), calls = self.run_recording(changes, options=options)
        return lines, err, [call for call, _ in calls if call[0].endswith('gen-pwa')]

    def test_a_source_change_lists_every_spec_and_runs_a_seeded_sample_of_them(self):
        every = [f'e2e/{name}' for name in self.module.specs()]
        self.assertGreater(len(every), 50)
        lines, err, runs = self.run_with([('M', 'src/bookimage.bats')], '--seed', '7')
        self.assertEqual([line for line in lines if line.startswith('e2e/')], every)
        sample = runs[0][3:]
        self.assertEqual(len(sample), self.module.E2E_CAP)
        self.assertTrue(set(sample) <= set(every))
        self.assertIn(f'{self.module.E2E_CAP} of the {len(every)} selected specs run (seed 7', err)
        self.assertIn(' '.join(sample), err)
        again = self.run_with([('M', 'src/bookimage.bats')], '--seed', '7')[2][0][3:]
        other = self.run_with([('M', 'src/bookimage.bats')], '--seed', '8')[2][0][3:]
        self.assertEqual(sample, again)
        self.assertNotEqual(sample, other)

    def test_the_seed_is_printed_when_none_is_given(self):
        err = self.run_with([('M', 'src/bookimage.bats')])[1]
        self.assertRegex(err, r'selected specs run \(seed \d+, --specs 12\)')

    def test_specs_sets_the_size_of_the_sample(self):
        runs = self.run_with([('M', 'src/bookimage.bats')], '--specs', '3', '--seed', '1')[2]
        self.assertEqual(len(runs[0][3:]), 3)

    def test_a_selection_under_the_cap_runs_whole(self):
        lines, err, runs = self.run_with([('M', 'e2e/folders.spec.js'), ('M', 'e2e/about.spec.js')], '--seed', '1')
        self.assertEqual(runs[0][3:], ['e2e/about.spec.js', 'e2e/folders.spec.js'])
        self.assertIn('fit the cap of 12 and run whole', err)

    def test_a_selection_over_a_lower_cap_is_sampled_from_the_selected_only(self):
        changes = [('M', 'e2e/folders.spec.js'), ('M', 'e2e/about.spec.js'), ('M', 'e2e/keys.spec.js')]
        runs = self.run_with(changes, '--specs', '2', '--seed', '5')[2]
        self.assertEqual(len(runs[0][3:]), 2)
        self.assertTrue(set(runs[0][3:]) <= {'e2e/folders.spec.js', 'e2e/about.spec.js', 'e2e/keys.spec.js'})

    def test_a_failing_runner_fails_the_command(self):
        (status, _, _), _ = self.run_recording([('M', 'e2e/folders.spec.js')], returncodes=(0, 3))
        self.assertEqual(status, 3)
        (status, _, _), _ = self.run_recording([('M', 'e2e/folders.spec.js')], returncodes=(1, 0))
        self.assertEqual(status, 1)


class ListedFixtures(unittest.TestCase):
    """The call of `local` to `bats fixtures tests/static --changed-since` (quire#1006, quire#1425), with a stand-in for bats given as `run`."""

    @staticmethod
    def module():
        spec = importlib.util.spec_from_file_location('ci_groups_listed', ROOT / 'scripts' / 'ci-groups.py')
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        return module

    @staticmethod
    def bats(stdout, returncode=0, stderr=''):
        calls = []
        def run(command, **options):
            calls.append((command, options))
            return subprocess.CompletedProcess(command, returncode, stdout, stderr)
        run.calls = calls
        return run

    def test_it_runs_bats_fixtures_changed_since_the_base(self):
        run = self.bats('accept/x\nreject/y\n')
        found = self.module().listed_fixtures('origin/main', '/repo', {'QUIRE_STATIC_WORK': '/work'}, run)
        self.assertEqual(run.calls[0][0], ['bats', 'fixtures', 'tests/static', '--work', '/work', '--memo', '/work/memo',
                                           '--repository', '/repo', '--changed-since', 'origin/main'])
        self.assertEqual(found, ['accept/x', 'reject/y'])
        self.assertEqual(os.path.realpath(run.calls[0][1]['cwd']), str(ROOT))

    def test_the_work_directory_defaults_to_the_cache(self):
        run = self.bats('')
        self.module().listed_fixtures('HEAD', '/r', {'XDG_CACHE_HOME': '/cache'}, run)
        self.assertEqual(run.calls[0][0][3:7], ['--work', '/cache/quire-static', '--memo', '/cache/quire-static/memo'])

    def test_no_fixture_is_an_empty_list(self):
        self.assertEqual(self.module().listed_fixtures('HEAD', '/r', {}, self.bats('')), [])

    def test_no_repository_is_refused(self):
        with self.assertRaises(RuntimeError):
            self.module().listed_fixtures('HEAD', None, {}, self.bats(''))

    def test_a_failing_bats_is_refused_with_its_words(self):
        with self.assertRaises(RuntimeError) as raised:
            self.module().listed_fixtures('HEAD', '/r', {}, self.bats('accept/x\n', 2, 'usage'))
        self.assertIn('failed (status 2): usage', str(raised.exception))

    def test_a_missing_bats_is_refused(self):
        def run(command, **_):
            raise FileNotFoundError('bats')
        with self.assertRaises(RuntimeError) as raised:
            self.module().listed_fixtures('HEAD', '/r', {}, run)
        self.assertIn('not on PATH', str(raised.exception))

    def test_a_line_that_is_no_fixture_is_refused(self):
        for line in ('check', 'accept/', 'e2e/x.spec.js', 'accept/a/b'):
            with self.subTest(line), self.assertRaises(RuntimeError):
                self.module().listed_fixtures('HEAD', '/r', {}, self.bats(f'accept/x\n{line}\n'))


class ChangedSince(Repository):
    """`local` in a repository of its own, with a program named bats on PATH (quire#1425, bats#582): the fixtures of the
    working tree's change since the base, untracked paths included, and the reason of a base git does not know."""

    # what the test needs of `bats fixtures`: both listings, --changed-since asking git as bats#675 does (rev-parse first, git's
    # words and then its own on stderr, status 1), and a fixture listed when its module or a file of its own is a changed path
    BATS = '''#!{python}
import os
import subprocess
import sys


def git(*arguments):
    done = subprocess.run(['git', *arguments], stdout=subprocess.PIPE, text=True)
    if done.returncode != 0:
        sys.exit('error: bats fixtures: --changed-since: `git ' + arguments[0] + '` failed with status ' + str(done.returncode)
                 + ' (git said why above), so the changed paths are not known and nothing is listed')
    return [path for path in done.stdout.split(chr(0)) if path]


words = sys.argv[1:]
if '--changed-since' in words:
    base = words[words.index('--changed-since') + 1]
    git('rev-parse', '--verify', base + '^{{commit}}')
    changed = git('diff', '--name-only', '--no-renames', '-z', base, '--') + git('ls-files', '--others', '--exclude-standard', '-z')
else:
    changed = words[words.index('--list-affected') + 1:]
for kind in ('accept', 'reject'):
    for name in sorted(os.listdir(os.path.join(words[1], kind))):
        fixture = os.path.join(words[1], kind, name)
        with open(os.path.join(fixture, 'file')) as module:
            reads = module.read().strip()
        if reads in changed or any(path.startswith(fixture + '/') for path in changed):
            print(kind + '/' + name)
'''

    def setUp(self):
        super().setUp()
        programs = tempfile.TemporaryDirectory()
        self.addCleanup(programs.cleanup)
        program = Path(programs.name) / 'bats'
        program.write_text(self.BATS.format(python=sys.executable))
        program.chmod(0o755)
        os.environ.update(PATH=programs.name + os.pathsep + os.environ['PATH'], BATS_REPOSITORY='/repository')
        for path, text in {'src/kept.bats': 'val kept = 1\n', 'src/edited.bats': 'val edited = 1\n',
                           'tests/static/accept/of-kept/file': 'src/kept.bats\n',
                           'tests/static/accept/of-edited/file': 'src/edited.bats\n',
                           'tests/static/reject/of-new/file': 'src/new.bats\n',
                           'e2e/one.spec.js': 'export {};\n'}.items():
            self.write(path, text)
        self.git('add', '.')
        self.git('commit', '-q', '-m', 'base')

    def local(self, base):
        """(status, the lines of standard output, standard error) of `local <base>` in the test's repository."""
        spec = importlib.util.spec_from_file_location('ci_groups_since', ROOT / 'scripts' / 'ci-groups.py')
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        out, err = io.StringIO(), io.StringIO()
        with patch.object(module, 'ROOT', self.directory.name), contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            status = module.local(GROUPS, [base])
        return status, out.getvalue().splitlines(), err.getvalue()

    def fixtures(self):
        status, lines, _ = self.local('HEAD')
        self.assertEqual(status, 0)
        return [line for line in lines if line.startswith(('accept/', 'reject/'))]

    def test_an_untracked_module_lists_its_fixtures(self):
        self.write('src/new.bats', 'val new = 1\n')
        self.assertEqual(self.fixtures(), ['reject/of-new'])

    def test_an_untracked_fixture_is_listed_beside_those_of_an_edited_module(self):
        self.write('src/edited.bats', 'val edited = 2\n')
        self.write('tests/static/reject/unadded/file', 'src/kept.bats\n')
        self.assertEqual(self.fixtures(), ['accept/of-edited', 'reject/unadded'])

    def test_a_base_git_does_not_know_fails_with_the_reason_of_bats_and_lists_nothing(self):
        self.write('src/new.bats', 'val new = 1\n')
        status, lines, err = self.local('no-such-revision')
        self.assertEqual((status, lines), (1, []))
        self.assertIn('error: bats fixtures: --changed-since: ', err)
        self.assertIn('nothing is listed', err)
        self.assertIn('Needed a single revision', err)


class SettingsParallel(unittest.TestCase):
    """parallel-tests (quire#1468): a settings group's spec file lets each test take a worker's turn."""

    CONFIGURE = "test.describe.configure({ mode: 'parallel' });"

    def settings_specs(self):
        return [name for group, members in GROUPS['e2e'].items() if group.startswith('settings') for name in members]

    def test_the_settings_specs_are_found(self):
        self.assertGreater(len(self.settings_specs()), 0)

    def test_every_settings_spec_schedules_its_tests_one_at_a_time(self):
        for name in self.settings_specs():
            with self.subTest(name):
                self.assertIn(self.CONFIGURE, (ROOT / 'e2e' / name).read_text())

    def test_no_settings_spec_asks_for_serial_order(self):
        for name in self.settings_specs():
            with self.subTest(name):
                self.assertNotIn("mode: 'serial'", (ROOT / 'e2e' / name).read_text())


class SettingsShard(unittest.TestCase):
    """quire#1454 (keyword: settings shard): the settings group of e2e specs is split so each part's summed per-test time,
    as recorded for every e2e spec (tests/static/e2e-timings.json, quire#1555), is within 25% of the others', and
    each part is well under the 26.2 minutes the one group took there (4 workers: the sum divided by 4 is the least wall time)."""

    def parts(self):
        return {name: members for name, members in GROUPS['e2e'].items() if name == 'settings' or re.fullmatch(r'settings-\d+', name)}

    def timings(self):
        recorded = json.loads((ROOT / 'tests' / 'static' / 'e2e-timings.json').read_text())['specs']
        return {name: spec['parallel'] + spec['serial'] for name, spec in recorded.items()}

    def test_the_settings_specs_are_in_more_than_one_group(self):
        self.assertGreater(len(self.parts()), 1)

    def test_the_parts_are_within_25_percent_of_each_other(self):
        sums = [sum(self.timings()[spec] for spec in members) for members in self.parts().values()]
        self.assertLessEqual(max(sums), 1.25 * min(sums), sums)

    def test_each_part_runs_in_less_than_the_old_group_on_the_slower_machine(self):
        old_wall = 26.2 * 60
        for name, members in self.parts().items():
            self.assertLess(sum(self.timings()[spec] for spec in members) / 4, old_wall / 2, name)


class E2eBalance(unittest.TestCase):
    """quire#1555, quire#1591 (keyword: e2e balance): no e2e group is predicted to take too long, and the record names every spec."""

    @staticmethod
    def module():
        spec = importlib.util.spec_from_file_location('ci_groups_balance', ROOT / 'scripts' / 'ci-groups.py')
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        return module

    def ten(self, first=3600, **changed):
        """Ten groups of one spec each, the first of `first` seconds on four workers and the others of 3600: 20 minutes with the job's 300."""
        names = [f's{number}.spec.js' for number in range(10)]
        specs = {name: {'tests': 10, 'parallel': 3600, 'serial': 0} for name in names}
        specs['s0.spec.js']['parallel'] = first
        return {'e2e': {f'g{number}': [name] for number, name in enumerate(names)}}, {'job': 300, 'steps': {}, 'specs': specs, **changed}

    def test_every_spec_has_a_time_every_time_a_spec_and_no_group_is_too_heavy(self):
        module = self.module()
        self.assertEqual(module.balance_problems(GROUPS, module.e2e_timings(), {}), [])

    def test_groups_at_the_limit_pass_and_one_over_it_is_named(self):
        module = self.module()
        self.assertEqual(module.balance_problems(*self.ten(), {}), [])
        found = module.balance_problems(*self.ten(3624), {})
        self.assertEqual(len(found), 1)
        self.assertRegex(found[0], '^e2e group g0 is predicted to take 20[.]10 minutes, over the 20 minutes')

    def test_serial_time_and_a_step_of_the_job_weigh_what_they_take(self):
        module = self.module()
        groups, timings = self.ten()
        timings['specs']['s0.spec.js'].update(parallel=0, serial=900)
        self.assertEqual(module.e2e_minutes(groups, timings)['g0'], 20)
        groups, timings = self.ten(steps={'g1': 60})
        self.assertEqual(module.e2e_minutes(groups, timings)['g1'], 21)

    def test_what_every_job_takes_beside_its_tests_counts(self):
        module = self.module()
        self.assertEqual(set(module.e2e_minutes(*self.ten(job=360)).values()), {21})

    def test_a_spec_with_no_time_and_a_time_with_no_spec_are_named(self):
        module = self.module()
        groups, timings = self.ten()
        timings['specs']['gone.spec.js'] = timings['specs'].pop('s3.spec.js')
        found = module.balance_problems(groups, timings, {})
        self.assertEqual(len(found), 2)
        self.assertIn('s3.spec.js has no time', found[0])
        self.assertIn('gone.spec.js, which is in no group', found[1])

    def test_a_spec_that_grew_weighs_more_and_one_that_shrank_as_recorded(self):
        module = self.module()
        groups, timings = self.ten(3000)
        self.assertEqual(module.balance_problems(groups, timings, {'s0.spec.js': 12}), [])
        self.assertEqual(module.e2e_minutes(groups, timings, {'s0.spec.js': 1}), module.e2e_minutes(groups, timings))
        self.assertIn('g0', module.balance_problems(groups, timings, {'s0.spec.js': 13})[0])

    def test_the_tests_are_counted_by_the_file_the_run_was_given(self):
        report = {'suites': [{'file': 'a.spec.js', 'specs': [{'tests': [1, 2], 'file': 'b.spec.js'}],
                              'suites': [{'file': 'b.spec.js', 'specs': [{'tests': [1]}]}]}]}
        self.assertEqual(self.module().listed_tests(report), {'a.spec.js': 3})


class E2eBalanceMinutes(unittest.TestCase):
    """quire#1591 (keyword: e2e balance): the limit is a group's predicted minutes, not its share, so groups that are level and slow fail."""

    LOAD = {'tests': 279, 'parallel': 2330, 'serial': 0}  # load-superseded.spec.js, and below pathological.spec.js, as recorded at 36fd9431

    def recorded(self, others):
        """The perf group of 36fd9431 as recorded there, beside nine groups of `others` seconds each."""
        names = [f's{number}.spec.js' for number in range(1, 10)]
        specs = {name: {'tests': 10, 'parallel': 0, 'serial': others} for name in names}
        specs.update({'pathological.spec.js': {'tests': 48, 'parallel': 238, 'serial': 548}, 'load-superseded.spec.js': self.LOAD})
        groups = {f'g{number}': [name] for number, name in enumerate(names, 1)}
        return {'e2e': {**groups, 'perf': ['pathological.spec.js', 'load-superseded.spec.js']}}, {'job': 124, 'steps': {}, 'specs': specs}

    def test_the_perf_group_that_took_over_twenty_minutes_is_named(self):
        found = E2eBalance.module().balance_problems(*self.recorded(915), {})
        self.assertEqual([problem.split(':')[0] for problem in found],
                         ['e2e group perf is predicted to take 21.90 minutes, over the 20 minutes one group may take'])

    def test_ten_groups_that_are_level_and_slow_are_all_named(self):
        self.assertEqual(len(E2eBalance.module().balance_problems(*self.recorded(1190), {})), 10)


class E2eBalanceListed(unittest.TestCase):
    """quire#1577 (keyword: e2e balance): `balance`, `local` and CI's e2e step weigh the groups by the same listed test counts."""

    @classmethod
    def setUpClass(cls):
        spec = importlib.util.spec_from_file_location('ci_groups_balance_listed', ROOT / 'scripts' / 'ci-groups.py')
        cls.module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(cls.module)

    def playwright(self, grown):
        """A stand-in for `npx playwright test --list --reporter=json <specs>`: each spec lists its recorded tests, `grown`'s ten times as many."""
        timings = self.module.e2e_timings()
        real_run = subprocess.run
        def run(command, **options):
            if '--list' not in command:
                return real_run(command, **options)
            suites = [{'file': spec[len('e2e/'):], 'specs': [{'tests': [0] * timings['specs'][spec[len('e2e/'):]]['tests'] * (10 if spec == f'e2e/{grown}' else 1)}]}
                      for spec in command[command.index('--reporter=json') + 1:]]
            return subprocess.CompletedProcess(command, 0, json.dumps({'errors': [], 'suites': suites}), '')
        return run

    def grown_spec(self):
        timings = self.module.e2e_timings()['specs']
        return max(timings, key=lambda name: timings[name]['parallel'] / self.module.E2E_WORKERS + timings[name]['serial'])

    def test_balance_and_the_e2e_step_both_fail_for_a_spec_that_lists_more_tests_than_recorded(self):
        grown = self.grown_spec()
        group = next(name for name, members in GROUPS['e2e'].items() if grown in members)
        out = io.StringIO()
        with patch.object(self.module.subprocess, 'run', self.playwright(grown)), contextlib.redirect_stdout(out):
            balance_status = self.module.main(['balance'])
            step_status = self.module.run_e2e(GROUPS, group, tempfile.mkdtemp())
            local_status = self.module.main(['local', 'origin/main'])
        self.assertEqual((balance_status, step_status, local_status), (1, 1, 1))
        said = f'e2e group {group} is predicted to take '
        self.assertIn(f'over: {said}', out.getvalue())
        self.assertIn(f'::error file=tests/static/e2e-timings.json::with the tests its specs have now, {said}', out.getvalue())
        self.assertIn(f'::error file=tests/groups.json::{said}', out.getvalue())

    def test_balance_as_recorded_when_every_spec_lists_what_was_recorded(self):
        with patch.object(self.module.subprocess, 'run', self.playwright(None)), contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(self.module.main(['balance']), 0)

    def test_each_group_is_listed_on_its_own(self):
        asked = []
        run = self.playwright(None)
        def recording(command, **options):
            asked.append(command[command.index('--reporter=json') + 1:])
            return run(command, **options)
        self.module.listed_counts(GROUPS, recording)
        self.assertEqual(sorted(asked), sorted(['e2e/' + member for member in members] for members in GROUPS['e2e'].values()))


def strip_hash_comments(text):
    return re.sub(r'(?m)(^|\s)#[^\n]*$', r'\1', text)


if __name__ == '__main__':
    unittest.main(verbosity=1)
