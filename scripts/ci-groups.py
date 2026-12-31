#!/usr/bin/env python3
"""The groups CI runs the tests in, side by side (tests/groups.json).

Two kinds of group:

* e2e: each a list of the specs under e2e/ one job runs, by area
  (library and import; the reader and its page turns; the reading tools;
  sync, backup, catalogues, settings and the rest);
* static: each a list of what one job of the static tests runs: `check`
  (bats check of the app itself), `checkers` (ids.py and case_plus.py,
  with their fixtures), and the fixtures, `accept/<name>` and
  `reject/<name>` under tests/static/. The `build` job checks the app once
  (the long part: 9 min on CI, #974) and every group takes that build/, so a
  job that runs a fixture only verifies it, and each fixture
  then checks only its module again: on CI about 13 s for a reject, 54 s
  for an accept (which links the app). A fixture about the stylesheet is
  put in the module of its area (src/palette.bats for the roles), not in
  one that holds the proofs, which are the slowest to check (src/style.bats
  once held all of them: 7 min for one fixture). So a group is the app's
  check and as many fixtures as keep it near the e2e path (build, 10.5
  min, then a group of e2e, 5): `app` (with `check`) takes the rejects,
  `accepts` the accepts and a few rejects. The split into groups of about
  equal time is measured (keyword: static groups, #618).

Every spec and every static member is in exactly one group of its kind,
and every name a group lists exists: anything else fails, so a spec or a
fixture added and not put in a group fails CI instead of never running.

Every e2e group runs in the `android` project too (#295): every project
of playwright.config.js runs in each group (check.yml's run, through
`gen-pwa test`, names no --project), and the `android` project must be
there and run every spec: no testMatch, testIgnore, grep or grepInvert
in it or over the whole configuration, and no --project, --grep or
--grep-invert on the run (`gen-pwa test`'s own split by @serial runs
every test, in one of its two runs). A
spec that cannot apply on Android skips itself, saying why. Removing the
project or narrowing it fails CI.

usage:
  scripts/ci-groups.py matrix          check, then write e2e=[...] and
                                       static=[...] (the matrices' group
                                       names, as JSON) to $GITHUB_OUTPUT,
                                       or to standard output
  scripts/ci-groups.py mutation-groups
                                       write groups=[...] (the static groups named mutation-*,
                                       as JSON) to $GITHUB_OUTPUT, or to standard output: the
                                       matrix of mutation.yml (#1203)
  scripts/ci-groups.py plan <base> [full]
                                       what every group runs for a change since the git
                                       revision <base> (`none`: no change to go by, a push,
                                       a dispatch, the nightly run: every group; `full`: the
                                       merge group, whose e2e and static groups run whole
                                       and whose mutation groups run none, as on a push: the
                                       pull request ran them for this diff and the nightly run
                                       has them all, quire#1274):
                                       the outputs e2e_run and static_run (JSON; plan-event also e2e_jobs and
                                       static_jobs, the groups that get a job, quire#1274) to
                                       $GITHUB_OUTPUT, or to standard output, and the reason
                                       of each path to $GITHUB_STEP_SUMMARY (#619)
  scripts/ci-groups.py plan-event <event> [true]
                                       `plan` for the workflow's event name (github.event_name, #1196):
                                       a pull request compares with its first parent (HEAD^1), the merge
                                       group too and runs whole, any other event has no change to go by;
                                       `true` (queue-passed's skip, quire#1408: the merge queue passed
                                       this commit) gives each kind one job, `false` or nothing all
  scripts/ci-groups.py base-event <event>
                                       base=<revision> to $GITHUB_OUTPUT, or to standard output: HEAD^1
                                       for a pull request and the merge group, `none` for any other event
  scripts/ci-groups.py affected <group> <base>
                                       print `yes` when the group has something to run for
                                       the same change, else `no`: the groups of mutation
                                       members run only the lemmas the change can have made
                                       vacuous (#594), the others what scripts/affected.py
                                       selects
  scripts/ci-groups.py mutation-arguments <member> <base>
                                       print the words of `bats mutate` that run a mutation member
                                       for the change since <base> (`none`: the member whole), and
                                       nothing when it has no lemma to mutate; bats must be on PATH
  scripts/ci-groups.py local <base> [--sample N] [--seed S] [--specs N] [--run <repository>]
                                       a worker's local run for the change since <base> (the
                                       merge base with origin/main, tracked files of the
                                       working tree included): the members to run, one per
                                       line, the reasons on standard error. The fixtures are
                                       what `bats fixtures tests/static --changed-since <base>`
                                       lists (bats#582: bats asks git for the changed paths, the
                                       untracked ones too, and lists by the files patsopt
                                       read for each fixture, kept by its memo; a fixture with no
                                       memo entry is listed, so no memo lists every fixture); a bats
                                       that is not on PATH or fails is an error, not an empty list.
                                       Needs the package repository, from --run or BATS_REPOSITORY;
                                       the work directory and the memo are $QUIRE_STATIC_WORK's
                                       (the ones run.sh keeps), else ~/.cache/quire-static.
                                       Beside them, by the rule CI uses (keyword: affected): `check`
                                       and `checkers` for a change under src/**, what the table
                                       selects for another path (a note: `checkers`; a fixture's
                                       directory: that fixture), and every e2e spec the rule
                                       selects as e2e/<spec> (all of them for a change under
                                       src/**). A path for which CI runs the whole static population is said, and
                                       --sample N adds N other fixtures drawn with the seed S
                                       (printed).
                                       --run runs the static members whole with
                                       tests/static/run.sh (bats on PATH), then the selected specs
                                       with `dist/debug/gen-pwa test -- <specs>` (built as in
                                       .claude/rules/ci.md, under the env file): whole when they
                                       are at most --specs N (default 12), else
                                       N of them drawn with the seed S, printed with the sample;
                                       CI runs the rest
  scripts/ci-groups.py members <kind> <group>
                                       check, then print that group's
                                       members, one per line (e2e specs
                                       as paths from the checkout's root)
  scripts/ci-groups.py balance         print each e2e group's predicted minutes by the recorded times
                                       (tests/static/e2e-timings.json) and the slowest one's, and
                                       fail when a group is over E2E_MINUTES_LIMIT (quire#1591, keyword:
                                       e2e balance); no clock is read, so one commit has one answer
  scripts/ci-groups.py e2e <group> <timings-dir>
                                       check that playwright's filters name exactly
                                       the group's specs (#1202), then run them
                                       through gen-pwa test (pwa#82, #499): dist/pwa
                                       served at a port the kernel picks, the
                                       @serial tests alone first, then the others;
                                       each run's JSON report in <timings-dir>
"""
import json
import os
import re
import subprocess
import sys

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import affected as selection  # noqa: E402  (which specs and members a change can affect, #619)


# e2e balance (quire#1591): the predicted minutes one e2e group's job may take. Minutes and not a share of the recorded time: groups
# that are all slow have level shares. A recorded second is about one on an AMD EPYC 9V45, the runner quire#1591 states its limit for.
E2E_MINUTES_LIMIT = 20
E2E_WORKERS = 4  # gen-pwa test's workers on CI's runner: the @serial tests run on one, so they weigh this much more


def e2e_timings():
    """The recorded seconds and test count of each e2e spec (tests/static/e2e-timings.json)."""
    with open(os.path.join(ROOT, 'tests', 'static', 'e2e-timings.json')) as timings_file:
        return json.load(timings_file)


def e2e_minutes(groups, timings, listed=None):
    """{group: predicted minutes of its job}: its specs' recorded time, its own steps and what every e2e job takes beside its tests
    (`job`); a spec that lists more tests than were recorded (`listed`, {spec: count}) weighs as much more."""
    def weight(member):
        spec = timings['specs'][member]
        return (spec['parallel'] / E2E_WORKERS + spec['serial']) * max(1, (listed or {}).get(member, 0) / spec['tests'])
    return {group: (timings['job'] + timings['steps'].get(group, 0) + sum(weight(member) for member in members)) / 60
            for group, members in groups['e2e'].items()}


def recorded_problems(groups, timings):
    """What keeps the record from naming the groups' specs: a spec with no time, a time with no spec."""
    members = {member for group in groups['e2e'].values() for member in group}
    found = [f'e2e: {member} has no time in tests/static/e2e-timings.json (add its tests and seconds from a run of it)'
             for member in sorted(members - set(timings['specs']))]
    found += [f'e2e: tests/static/e2e-timings.json has a time for {member}, which is in no group'
              for member in sorted(set(timings['specs']) - members)]
    return found


def balance_problems(groups, timings, listed):
    """What keeps an e2e group from ending in time by the recorded times and the tests the specs list now (`listed_counts`,
    one answer for `balance`, `local` and CI's e2e step, quire#1577): a spec with none, a time with no spec, a group too slow."""
    found = recorded_problems(groups, timings)
    if found:
        return found
    return [f'e2e group {group} is predicted to take {minutes:.2f} minutes, over the {E2E_MINUTES_LIMIT} minutes one group may take: '
            'move a spec to a lighter group (`scripts/ci-groups.py balance` prints them)'
            for group, minutes in sorted(e2e_minutes(groups, timings, listed).items()) if minutes > E2E_MINUTES_LIMIT]


def list_group(groups, group, run=None):
    """playwright's `--list` report of one group's specs, run for the group alone (a spec that imports another test file cannot
    be listed with it, stability-ruler.spec.js and stability.spec.js): (errors, {spec: tests it has now})."""
    specs_list = ['e2e/' + member for member in groups['e2e'][group]]
    report = json.loads((run or subprocess.run)(['npx', 'playwright', 'test', '--list', '--reporter=json'] + specs_list, cwd=ROOT,
                            stdout=subprocess.PIPE, universal_newlines=True).stdout)
    return report['errors'], listed_tests(report)


def listed_counts(groups, run=None):
    """{group: (errors, {spec: tests it has now})} of every e2e group, each listed on its own as CI's e2e step does (quire#1577)."""
    return {group: list_group(groups, group, run) for group in sorted(groups['e2e'])}


def listed_totals(by_group):
    """{spec: tests it has now} over every group of `listed_counts`'s answer."""
    return {spec: count for _, counts in by_group.values() for spec, count in counts.items()}


def balance(groups, timings, listed):
    """The `balance` command: each group's predicted minutes by the listed test counts, the slowest first, then
    what `balance_problems` finds; 1 when it finds any."""
    slowest = sorted(e2e_minutes(groups, timings, listed).items(), key=lambda item: (-item[1], item[0]))
    for group, minutes in slowest:
        print(f'{minutes:6.2f} minutes {group}')
    found = balance_problems(groups, timings, listed)
    for problem in found:
        print(f'over: {problem}')
    if not found:
        print(f'ok: the slowest e2e group, {slowest[0][0]}, is predicted to take {slowest[0][1]:.2f} minutes (limit {E2E_MINUTES_LIMIT})')
    return 1 if found else 0


def specs():
    """Every spec of the e2e suite, by file name."""
    return sorted(name for name in os.listdir(os.path.join(ROOT, 'e2e'))
                  if name.endswith('.spec.js'))


MUTATION_MODULES = 'tests/static/mutation_modules.txt'
#: A change of these alone runs the modules marked `smoke` whole: the nightly run has the rest
MUTATION_DATA = (MUTATION_MODULES, 'tests/static/mutation_known.txt')
SOLVER_FIXTURES = 'tests/static/solver/'
#: The action installs the solver, so a changed line that names it is a move of the solver's pin
SETUP_ACTION = 'bats-lang/bats/.github/actions/setup@'
SETUP_ACTION_WORKFLOWS = [f'.github/workflows/{name}.yml' for name in ('check', 'mutation', 'deploy')]


def mutation_modules(root=ROOT):
    """[(file, parts, smoke)] of tests/static/mutation_modules.txt: `src/crc.bats 5 smoke`."""
    with open(os.path.join(root, MUTATION_MODULES)) as modules_file:
        lines = [line.split() for line in modules_file if line.strip() and not line.startswith('#')]
    return [(fields[0], int(fields[1]) if len(fields) > 1 else 1, 'smoke' in fields[2:]) for fields in lines]


def mutation_parts(root=ROOT):
    """{member: (file, index, parts, smoke)}: mutation/<module>, or mutation/<module>-part<i>of<n>
    for a module split in n parts."""
    found = {}
    for file, parts, smoke in mutation_modules(root):
        name = f'mutation/{os.path.splitext(os.path.basename(file))[0]}'
        for index in range(1, parts + 1):
            found[name if parts == 1 else f'{name}-part{index}of{parts}'] = (file, index, parts, smoke)
    return found


def mutation_whole(root, base, smoke):
    """Whether a module runs whole for the change since `base`, not by its diff: the solver changed (its
    fixtures, or its pin, the setup action), or the module is a smoke one and the check's data changed."""
    def git_diff(*arguments):
        return subprocess.run(['git', 'diff', *arguments], cwd=root, capture_output=True, text=True, check=True).stdout
    changed = git_diff('--name-only', base).split()
    if any(path.startswith(SOLVER_FIXTURES) for path in changed):
        return True
    if any(line[:1] in ('+', '-') and SETUP_ACTION in line
           for line in git_diff('-U0', '--no-color', base, '--', *SETUP_ACTION_WORKFLOWS).splitlines()):
        return True
    return smoke and any(path in MUTATION_DATA for path in changed)


def mutation_arguments(member, base, root=ROOT, run=subprocess.run):
    """The words of `bats mutate` that run a mutation member for the change since `base` (`none`: whole),
    or [] when bats lists no lemma for them. A bats that fails or is not on PATH is an error, never []."""
    file, index, parts, smoke = mutation_parts(root)[member]
    diff = [] if base == 'none' or mutation_whole(root, base, smoke) else ['--diff', base]
    words = diff + ['--shard', f'{index}/{parts}', file]
    done = run(['bats', 'mutate', '--list'] + words, cwd=root, capture_output=True, text=True)
    if done.returncode != 0:
        raise RuntimeError(f'bats mutate --list {" ".join(words)} failed (status {done.returncode}): {done.stderr.strip()}')
    return words if any(line.startswith('control') for line in done.stdout.splitlines()) else []


def mutation_groups(groups):
    """The static groups whose name starts with mutation- (mutation.yml's matrix, #1203), sorted."""
    return sorted(group for group in groups['static'] if group.startswith('mutation-'))


def static_members():
    """Everything the static tests run: the app's check, the checkers,
    and each fixture."""
    found = ['check', 'checkers', 'solver'] + list(mutation_parts())
    for verdict in ('accept', 'reject'):
        directory = os.path.join(ROOT, 'tests', 'static', verdict)
        found += sorted(f'{verdict}/{name}' for name in os.listdir(directory)
                        if os.path.isdir(os.path.join(directory, name)))
    return found


#: How many specs a local run takes of the selected ones: a count of specs; the rest of the selection is CI's (quire#911)
E2E_CAP = 12

NARROWING = ('testMatch', 'testIgnore', 'grep', 'grepInvert')


def project_blocks(config):
    """Each project of the configuration's `projects` list: its name and
    its text, from the `{` that opens it to the `}` that closes it."""
    start = config.find('projects:')
    if start < 0:
        return []
    blocks, depth, opened = [], 0, None
    position = config.index('[', start) + 1
    while position < len(config):
        character = config[position]
        if character == '/' and config.startswith('//', position):
            position = config.index('\n', position)
            continue
        if character in '\'"`':
            end = position + 1
            while config[end] != character:
                end += 2 if config[end] == '\\' else 1
            position = end + 1
            continue
        if character in '{[(':
            if depth == 0 and character == '{':
                opened = position
            depth += 1
        elif character in '}])':
            if depth == 0:
                break
            depth -= 1
            if depth == 0 and character == '}':
                text = config[opened:position + 1]
                name = re.search(r"name:\s*'([^']*)'", text)
                blocks.append((name.group(1) if name else '', text))
        position += 1
    return blocks


def without_comments(text):
    """The text with its line comments dropped (a comment may name a key)."""
    return re.sub(r'(^|\s)//[^\n]*', r'\1', text)


def android_problems():
    """What keeps the `android` project from running every spec in every
    e2e group."""
    found = []
    with open(os.path.join(ROOT, 'playwright.config.js')) as config_file:
        config = config_file.read()
    blocks = dict(project_blocks(config))
    if 'android' not in blocks:
        found.append('playwright.config.js has no `android` project: every spec runs on Android (#295)')
    else:
        for key in NARROWING:
            if re.search(rf'\b{key}\s*:', without_comments(blocks['android'])):
                found.append(f'the `android` project is narrowed by {key}: it runs every spec (#295)')
    outside = without_comments(config[:config.find('projects:')])
    for key in NARROWING:
        if re.search(rf'\b{key}\s*:', outside):
            found.append(f'playwright.config.js narrows every project by {key}, android among them (#295)')
    with open(os.path.join(ROOT, '.github', 'workflows', 'check.yml')) as workflow_file:
        runs = [line for line in workflow_file if 'playwright test' in line or 'gen-pwa test' in line]
    if not any('gen-pwa test' in line for line in runs):
        found.append('check.yml runs no `gen-pwa test`')
    for line in runs:
        if re.search(r'--project|--grep|(^|\s)-g\s', line):
            found.append(f'check.yml narrows the e2e run, so a group may leave out the `android` project: {line.strip()}')
    return found


def problems(groups):
    """What is wrong with the groups: each name not in exactly one group
    of its kind, or not one that exists."""
    found = []
    for kind, expected in (('e2e', specs()), ('static', static_members())):
        listed = {}
        for group, members in groups[kind].items():
            if not members:
                found.append(f'{kind} group {group} is empty')
            for member in members:
                listed.setdefault(member, []).append(group)
        for member in expected:
            where = listed.pop(member, [])
            if not where:
                found.append(f'{kind}: {member} is in no group (add it to one in tests/groups.json)')
            elif len(where) > 1:
                found.append(f'{kind}: {member} is in more than one group: {", ".join(where)}')
        for member, where in sorted(listed.items()):
            found.append(f'{kind}: {member} (in {", ".join(where)}) does not exist')
    for group in sorted(set(groups['e2e']) & set(groups['static'])):
        found.append(f'{group} is the name of an e2e group and of a static one (tests/groups.json)')
    return found


def affected(members, base):
    """`yes` when a change since `base` leaves something for these members to run."""
    if not all(member.startswith('mutation/') for member in members):
        return 'yes'
    if base == 'none':
        return 'no'  # a push, a dispatch: the scheduled run (.github/workflows/mutation.yml) has them
    return 'yes' if any(mutation_arguments(member, base) for member in members) else 'no'


def event_base(event, parent=None):
    """(base, full) of a workflow event (#1196): a pull request and the merge group compare with
    their first parent, the merge group runs whole (and no mutation group, quire#1274), any other
    event has no change to go by."""
    if event not in ('pull_request', 'merge_group'):
        return 'none', False
    if parent is None:
        parent = subprocess.run(['git', 'rev-parse', 'HEAD^1'], cwd=ROOT, capture_output=True, text=True, check=True).stdout.strip()
    return parent, event == 'merge_group'


def plan(groups, base, full=False):
    """What every group runs for a change since `base` (scripts/affected.py); `full`
    runs every e2e and static group whole and no mutation group (keyword: merge-group mutation,
    quire#1274: the pull request's run did them for this very diff, the nightly run has them all)."""
    changes = None if base == 'none' or full else selection.git_changes(base, ROOT)
    mutation_base = 'none' if full else base
    return selection.plan(groups, changes, selection.Tree(ROOT),
                          lambda members: affected(members, mutation_base) == 'yes')


def group_affected(groups, group, base):
    """`yes` or `no` for one group of either kind."""
    result = plan(groups, base)
    if group in result['e2e']:
        return 'yes' if result['e2e'][group] else 'no'
    return 'yes' if result['static'][group]['members'] else 'no'


def listed_fixtures(base, repository, environment, run=subprocess.run):
    """The fixtures `bats fixtures tests/static --changed-since <base>` lists (bats#582, quire#1425,
    keyword: list-affected), one `accept/<name>` or `reject/<name>` a line, with the work directory and
    the memo that tests/static/run.sh keeps when QUIRE_STATIC_WORK names one. bats asks git for the
    changed paths, the untracked ones too. Anything that is not a fixture line, a failing bats (a base
    git does not know) or none on PATH is an error: the list is never made up, and never left short."""
    if not repository:
        raise RuntimeError('--run <repository> or BATS_REPOSITORY (the package repository) is needed for bats fixtures --changed-since')
    work = environment.get('QUIRE_STATIC_WORK') or os.path.join(
        environment.get('XDG_CACHE_HOME') or os.path.join(os.path.expanduser('~'), '.cache'), 'quire-static')
    command = ['bats', 'fixtures', 'tests/static', '--work', work, '--memo', os.path.join(work, 'memo'),
               '--repository', repository, '--changed-since', base]
    try:
        done = run(command, cwd=ROOT, capture_output=True, text=True)
    except FileNotFoundError:
        raise RuntimeError('bats is not on PATH (bats fixtures --changed-since lists the fixtures)')
    if done.returncode != 0:
        raise RuntimeError(f'bats fixtures --changed-since failed (status {done.returncode}): {done.stderr.strip()}')
    found = [line for line in done.stdout.splitlines() if line]
    for line in found:
        if not re.fullmatch(r'(accept|reject)/[^/\s]+', line):
            raise RuntimeError(f'bats fixtures --changed-since printed a line that is no fixture: {line}')
    return found


def local(groups, arguments):
    """The `local` command: print (and with --run, run) a change's members. Returns the status."""
    import random
    base, options = arguments[0], arguments[1:]
    sample, seed, repository, spec_cap = 0, None, None, E2E_CAP
    while options:
        if options[0] == '--sample' and len(options) > 1 and options[1].isdigit():
            sample, options = int(options[1]), options[2:]
        elif options[0] == '--seed' and len(options) > 1 and options[1].isdigit():
            seed, options = int(options[1]), options[2:]
        elif options[0] == '--specs' and len(options) > 1 and options[1].isdigit():
            spec_cap, options = int(options[1]), options[2:]
        elif options[0] == '--run' and len(options) > 1:
            repository, options = options[1], options[2:]
        else:
            return None
    # bats first: it says why a base git does not know lists nothing (quire#1425)
    try:
        listed = listed_fixtures(base, repository or os.environ.get('BATS_REPOSITORY'), os.environ)
    except RuntimeError as error:
        print(f'error: {error}', file=sys.stderr)
        return 1
    result = selection.local_plan(selection.git_changes(base, ROOT, head=None), selection.Tree(ROOT))
    for line in result['why']:
        print(line, file=sys.stderr)
    print(f'{len(listed)} fixtures from `bats fixtures tests/static --changed-since {base}`', file=sys.stderr)
    members = sorted(set(result['static']) | set(listed))
    if result['whole']:
        print('CI runs the whole static population for: ' + '; '.join(result['whole']), file=sys.stderr)
    if sample or repository is not None:
        seed = random.SystemRandom().randrange(10**9) if seed is None else seed
    if sample:
        pool = [member for member in selection.fixture_members(selection.Tree(ROOT)) if member not in members]
        drawn = random.Random(seed).sample(pool, min(sample, len(pool)))
        print(f'seeded sample: {len(drawn)} of {len(pool)} other fixtures, seed {seed}', file=sys.stderr)
        members += sorted(drawn)
    if result['e2e'] == selection.ALL:
        print('e2e: every spec (the app or a shared module changed; a spec reads the built app)', file=sys.stderr)
        specs_list = [f'e2e/{name}' for name in specs()]
    else:
        specs_list = sorted(result['e2e'])
    print('\n'.join(members + specs_list))
    if repository is None:
        return 0
    status = 0
    if members:
        status = subprocess.run([os.path.join(ROOT, 'tests', 'static', 'run.sh'), repository] + members).returncode
    to_run = specs_list
    if len(specs_list) > spec_cap:
        to_run = sorted(random.Random(seed).sample(specs_list, spec_cap))
        print(f'e2e: {len(to_run)} of the {len(specs_list)} selected specs run (seed {seed}, --specs {spec_cap}); CI runs the rest: ' + ' '.join(to_run),
              file=sys.stderr)
    elif specs_list:
        print(f'e2e: the {len(specs_list)} selected specs fit the cap of {spec_cap} and run whole', file=sys.stderr)
    if to_run:
        # as CI's e2e job does (check.yml, "Run e2e tests"): the generator serves dist/pwa and runs the specs
        try:
            status = subprocess.run([os.path.join(ROOT, 'dist', 'debug', 'gen-pwa'), 'test', '--'] + to_run,
                                    cwd=ROOT).returncode or status
        except FileNotFoundError:
            print('dist/debug/gen-pwa is not built: the e2e steps of .claude/rules/ci.md, "Checking locally", come first', file=sys.stderr)
            return 2
    return status


def jobs_of(groups, result, event, queue_passed=False):
    """The groups that get a job (quire#1274, keyword: empty jobs): on a pull request and a merge group
    only those with something to run, since a job with nothing to run still waits for a hosted runner
    (21 to 26 minutes in a merge group of 51 jobs) just to end after its first step; every group on any
    other event (a push to main, the nightly run, a dispatch), which decides per group itself. A commit
    the merge queue passed (quire#1408, keyword: queue memo) runs no member of any group: one static job
    takes the memo of every group from the queue's run and one e2e job ends at its first step, in place
    of 41 jobs that each wait for a hosted runner to do that."""
    if queue_passed:
        return sorted(groups['e2e'])[:1], sorted(groups['static'])[:1]
    if event not in ('pull_request', 'merge_group'):
        return sorted(groups['e2e']), sorted(groups['static'])
    e2e_jobs = sorted(group for group in groups['e2e'] if result['e2e'].get(group, True))
    static_jobs = sorted(group for group in groups['static'] if result['static'].get(group, {}).get('members', 'x'))
    # check's aggregate reads a skipped job as no pass, so a change with nothing to run keeps one job (which ends at its first step)
    return e2e_jobs or sorted(groups['e2e'])[:1], static_jobs or sorted(groups['static'])[:1]


def write_plan(groups, base, full, event=None, queue_passed=False):
    """The `plan` command: run it, write its outputs and its report."""
    result = plan(groups, base, full=full)
    if queue_passed:
        result['why'].append('the merge queue passed this commit: one static job takes the queue\'s memos, one e2e job ends at its first step (quire#1408)')
    e2e_jobs, static_jobs = jobs_of(groups, result, event, queue_passed)
    lines = [f"e2e_run={json.dumps(result['e2e'], separators=(',', ':'))}",
             f"static_run={json.dumps(result['static'], separators=(',', ':'))}",
             f"e2e_jobs={json.dumps(e2e_jobs, separators=(',', ':'))}",
             f"static_jobs={json.dumps(static_jobs, separators=(',', ':'))}"]
    output = os.environ.get('GITHUB_OUTPUT')
    if output:
        with open(output, 'a') as output_file:
            output_file.write(''.join(line + '\n' for line in lines))
    report = [f'## What this run has to run (base: {base})', '']
    report += [f'* {line}' for line in result['why']] + ['']
    report += ['e2e groups run: ' + (', '.join(group for group, run in result['e2e'].items() if run) or 'none')]
    for group, info in result['static'].items():
        members = info['members'].split()
        report.append(f'static {group}: ' + ('nothing' if not members else
                      f'{len(members)} of {len(groups["static"][group])} members' + (f' ({info["members"]})' if len(members) <= 6 else '')))
    summary = os.environ.get('GITHUB_STEP_SUMMARY')
    if summary:
        with open(summary, 'a') as summary_file:
            summary_file.write('\n'.join(report) + '\n')
    print('\n'.join(lines + report))
    return 0


def listed_tests(report):
    """{spec: how many tests it has} of playwright's JSON report of `--list`, by the file the run was given."""
    def count(suite):
        return sum(len(spec['tests']) for spec in suite.get('specs', [])) + sum(count(inner) for inner in suite.get('suites', []))
    return {suite['file']: count(suite) for suite in report['suites']}


def run_e2e(groups, group, timings):
    """The `e2e` command (#1202): the group's filters must name exactly its specs, and the tests they have now must not make
    a group too slow (e2e balance, quire#1591), then gen-pwa test runs them."""
    members = groups['e2e'][group]
    specs_list = ['e2e/' + member for member in members]
    by_group = listed_counts(groups)
    for error in by_group[group][0]:
        print(error.get('message', error))
    listed = by_group[group][1]
    print(f'Total: {sum(listed.values())} tests in {len(listed)} files')
    if set(listed) != set(members):
        print(f"::error::the group's filters do not name exactly its {len(specs_list)} specs")
        return 1
    found = balance_problems(groups, e2e_timings(), listed_totals(by_group))
    if found:
        for problem in found:
            print(f'::error file=tests/static/e2e-timings.json::with the tests its specs have now, {problem}')
        return 1
    os.makedirs(timings, exist_ok=True)
    return subprocess.run([os.path.join(ROOT, 'dist', 'debug', 'gen-pwa'), 'test', '--timings', timings, '--',
                           '--reporter=list,html,json,./e2e/evidence-reporter.js'] + specs_list, cwd=ROOT).returncode


def main(arguments):
    with open(os.path.join(ROOT, 'tests', 'groups.json')) as groups_file:
        groups = json.load(groups_file)
    if arguments == ['balance'] and not problems(groups) and set(e2e_timings()['specs']) == set(specs()):
        return balance(groups, e2e_timings(), listed_totals(listed_counts(groups)))
    found = problems(groups) + android_problems() + recorded_problems(groups, e2e_timings())
    if arguments[:1] == ['local'] and not found:
        # the listed counts, as CI's e2e step weighs them (quire#1577): a pull request that adds tests to a spec fails here as there
        found = balance_problems(groups, e2e_timings(), listed_totals(listed_counts(groups)))
    if found:
        for problem in found:
            print(f'::error file=tests/groups.json::{problem}')
        return 1
    if arguments == ['matrix']:
        lines = [f'{kind}={json.dumps(sorted(groups[kind]))}' for kind in ('e2e', 'static')]
        output = os.environ.get('GITHUB_OUTPUT')
        if output:
            with open(output, 'a') as output_file:
                output_file.write(''.join(line + '\n' for line in lines))
        print('\n'.join(lines))
        total = len(specs()), len(static_members())
        print(f'{total[0]} specs and {total[1]} static members, each in exactly one group',
              file=sys.stderr)
        return 0
    if arguments == ['mutation-groups']:
        line = 'groups=' + json.dumps(mutation_groups(groups))
        output = os.environ.get('GITHUB_OUTPUT')
        if output:
            with open(output, 'a') as output_file:
                output_file.write(line + '\n')
        print(line)
        return 0
    if arguments[:1] == ['plan'] and len(arguments) in (2, 3) and arguments[2:] in ([], ['full']):
        return write_plan(groups, arguments[1], len(arguments) == 3)
    if arguments[:1] == ['plan-event'] and len(arguments) in (2, 3) and arguments[2:] in ([], ['true'], ['false']):
        base, full = event_base(arguments[1])
        return write_plan(groups, base, full, arguments[1], arguments[2:] == ['true'])
    if arguments[:1] == ['base-event'] and len(arguments) == 2:
        line = f'base={event_base(arguments[1])[0]}'
        output = os.environ.get('GITHUB_OUTPUT')
        if output:
            with open(output, 'a') as output_file:
                output_file.write(line + '\n')
        print(line)
        return 0
    if arguments[:1] == ['local'] and len(arguments) >= 2:
        status = local(groups, arguments[1:])
        if status is not None:
            return status
    if len(arguments) == 3 and arguments[0] == 'affected' \
            and (arguments[1] in groups['static'] or arguments[1] in groups['e2e']):
        print(group_affected(groups, arguments[1], arguments[2]))
        return 0
    if len(arguments) == 3 and arguments[0] == 'mutation-arguments' and arguments[1] in mutation_parts():
        print(' '.join(mutation_arguments(arguments[1], arguments[2])))
        return 0
    if len(arguments) == 3 and arguments[0] == 'members' and arguments[1] in groups \
            and arguments[2] in groups[arguments[1]]:
        kind, group = arguments[1], arguments[2]
        prefix = 'e2e/' if kind == 'e2e' else ''
        print('\n'.join(prefix + member for member in groups[kind][group]))
        return 0
    if len(arguments) == 3 and arguments[0] == 'e2e' and arguments[1] in groups['e2e']:
        return run_e2e(groups, arguments[1], arguments[2])
    print(__doc__.split('usage:')[1], file=sys.stderr)
    return 2


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
