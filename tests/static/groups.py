#!/usr/bin/env python3
"""Fails when a group of the stored records is added in a way an old record cannot read (quire#515).

A group added to the format after records were written must be "added"
(tools/record-gen/tables.json): a record written before it has no such chunk,
and a group of any other mode makes that record damaged (quire#506). So:

* the groups of the first table (the ones below) keep their modes, and no
  other group is "req" or "opt";
* every "added" group is named once in releases, in the order it was added,
  with the commit that added it;
* e2e/old-library.spec.js opens a library of every table that ever
  shipped: one of the first table's groups alone, and one more for each
  group of releases, written `groups: [...]` in its SHAPES, so adding a
  group without adding the library of the table before it fails here.

usage: tests/static/groups.py <root>   (a checkout with tools/record-gen/tables.json
       and e2e/old-library.spec.js)
"""
import json
import re
import sys
from pathlib import Path

FIRST_BOOK = {
    "AUTH": "req", "BOOK": "req", "COLL": "opt", "ELSE": "opt", "FNSH": "opt", "ORDR": "opt",
    "PLCE": "opt", "SERI": "opt", "SHLF": "opt", "SIZE": "opt", "TIME": "opt", "TITL": "req",
}
FIRST_INDEX = {"LEGA": "opt", "NAMS": "req"}
# the words looked up (quire#565): a kind of its own, whose first table is these groups
FIRST_WORD = {
    "BOOK": "req", "COUN": "opt", "LANG": "req", "MODF": "opt", "PLCE": "opt", "SENT": "opt", "STAT": "opt", "WORD": "req",
}


def load(root):
    """The groups of each kind, by its name, and the releases: the tables tools/record-gen writes the records from"""
    tables = json.loads((Path(root) / "tools" / "record-gen" / "tables.json").read_text())
    kinds = {kind["name"]: [(group[0], group[1]) for group in kind["groups"]] for kind in tables["kinds"]}
    return kinds, [(tag, commit) for tag, commit in tables["releases"]]


def shapes_in(root):
    path = Path(root) / "e2e" / "old-library.spec.js"
    if not path.exists():
        # a fixture's copy is not named *.spec.js, which the unit tests would collect
        path = Path(root) / "e2e" / "old-library.spec.js.fixture"
    text = path.read_text()
    block = re.search(r'const SHAPES = \[(.*?)\n\];', text, re.S)
    if not block:
        return None
    found = []
    for match in re.finditer(r'groups:\s*\[([^\]]*)\]', block.group(1)):
        found.append([name.strip().strip("'\"") for name in match.group(1).split(",") if name.strip()])
    return found


def main(root):
    kinds, releases = load(root)
    problems = []
    for label, first in (("book", FIRST_BOOK), ("index", FIRST_INDEX), ("word", FIRST_WORD)):
        seen = {}
        for tag, mode in kinds.get(label, []):
            seen[tag] = mode
        for tag, mode in first.items():
            if seen.get(tag) != mode:
                problems.append(f"{label} group {tag} of the first table must stay {mode}, it is {seen.get(tag)}")
        for tag, mode in seen.items():
            if tag not in first and mode != "added":
                problems.append(f"{label} group {tag} is {mode}: a group added after records were written must be \"added\" (quire#506)")
    added = [tag for groups in kinds.values() for tag, mode in groups if mode == "added"]
    released = [tag for tag, _ in releases]
    if sorted(released) != sorted(added) or len(set(released)) != len(released):
        problems.append(f"releases names {released}, the added groups are {sorted(added)}: each once")
    for tag, commit in releases:
        if not re.fullmatch(r"[0-9a-f]{7,40}", commit):
            problems.append(f"releases: {tag} has no commit")
    shapes = shapes_in(root)
    if shapes is None:
        problems.append("e2e/old-library.spec.js has no `const SHAPES = [ ... ];`")
    else:
        want = [released[:count] for count in range(len(released) + 1)]
        if shapes != want:
            problems.append(f"e2e/old-library.spec.js SHAPES has the groups {shapes}, the tables that shipped are {want}")
    for problem in problems:
        print(problem)
    print(f"{len(problems)} problem(s) in the record tables" if problems else f"the record tables: {len(released)} added group(s), {len(released) + 1} table(s) with a library each")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
