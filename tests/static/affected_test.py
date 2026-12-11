#!/usr/bin/env python3
"""Tests of check.yml's text: how its jobs read the plan (quire#619, #656), the draft (#978), the job clock
(#1113, #1195), queue-passed (#882) and the memo transfer. The plan itself, the rule of which groups a change
can affect, is the bats program tests/static/lints/src/bin/ci_groups.bats, tested by ci_groups_test (keyword:
affected). This reads the workflow's text: the expressions run only on GitHub.

usage: python3 tests/static/affected_test.py
"""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


class Workflow(unittest.TestCase):
    """The jobs read the plan so that a group it does not name is not
    skipped (#656). In an expression `null == false` is true (a loose
    comparison turns both into 0), so `!= false` would skip a missing group;
    the text of the entry, 'null' against 'false', tells them apart. This
    reads the workflow's text: the expression itself runs only on GitHub."""

    TEXT = (ROOT / '.github' / 'workflows' / 'check.yml').read_text()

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
                         ["    if: github.event.action != 'destroyed'"])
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
        bats program tools/job-clock, which prints `job took N s` (the seconds since the runner wrote
        the event file at the job's start), so a grep of the log of each job shows the cold run of a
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
        self.assertIn('tests/static/lints/dist/debug/ci_groups . plan-event ${{ github.event_name }}', scope)
        self.assertNotIn('rev-parse', scope.split('\n      - name:')[0])

    def test_no_run_body_of_check_yml_chooses_by_the_event_name(self):
        text = (ROOT / '.github' / 'workflows' / 'check.yml').read_text()
        self.assertNotIn('rev-parse HEAD^1', text)
        self.assertIn('tests/static/lints/dist/debug/ci_groups . base-event ${{ github.event_name }}', text)

    def test_both_matrices_read_the_jobs_of_the_plan(self):
        text = (ROOT / '.github' / 'workflows' / 'check.yml').read_text()
        self.assertIn('e2e_jobs: ${{ steps.scope.outputs.e2e_jobs }}', text)
        self.assertIn('static_jobs: ${{ steps.scope.outputs.static_jobs }}', text)
        self.assertIn('group: ${{ fromJSON(needs.plan.outputs.static_jobs) }}', text)
        self.assertIn('group: ${{ fromJSON(needs.plan.outputs.e2e_jobs) }}', text)
        self.assertNotIn('fromJSON(needs.plan.outputs.e2e_run)', text.split('e2e_jobs) }}')[0].rsplit('matrix:', 1)[-1])


if __name__ == '__main__':
    unittest.main(verbosity=1)
