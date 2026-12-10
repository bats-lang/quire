#!/usr/bin/env python3
"""The reader's stylesheet always names a bundled math font for `math`
(quire#867, keyword: math font): Android's system fonts have no OpenType MATH
table, so without a font of ours the equations of a book that embeds none
lose their layout. `src/book_rules.bats` (the reader's stylesheet, installed
at startup) must hold a rule for `math` whose font-family names a family, an
`@font-face` for that family whose `src` is a file of `assets/fonts` that has
a `MATH` table in its table directory, and `src/bin/gen-pwa.bats` must copy
that file next to the page. Prints each missing piece and fails when there is
one.

Why Latin Modern Math and not STIX Two Math (OFL), the research of the
choice: the GUST Font License (assets/fonts/GUST-LatinModernMath.txt) is an
instance of the LPPL, and shipping the file unmodified needs nothing more
than its text beside it; the font is also the one the issue's control book
embeds, so the layout with and without a book's own copy is the same; STIX
Two Math is larger. The file is not subset or converted to WOFF2: that is a
derived work, and clause 1 asks it to be renamed. A book's own math font is
the css package's to keep (a MathML type selector, quire#1178): the default
is `:where(math)`, zero specificity, in `@layer reader-base`, under the
book's layer, and e2e/math-font.spec.js plays both the default and a book
that embeds its own.

usage: math_font.py <root>   (the repository, or a fixture with the same layout)
"""
import os
import re
import struct
import sys

# the text of a raw(sheet, "...") call; the sheet is built from them
RAW = re.compile(r'raw\(sheet,\s*"((?:[^"\\]|\\.)*)"\)')
RULE = re.compile(r":where\(math\)\{font-family:'([^']+)'")
FACE = re.compile(r"@font-face\{font-family:'([^']+)';src:url\(([^)]+)\)")


def has_math_table(path):
    """Whether the sfnt at path lists a MATH table"""
    with open(path, 'rb') as font:
        head = font.read(12)
        if len(head) < 12:
            return False
        count = struct.unpack('>H', head[4:6])[0]
        directory = font.read(16 * count)
    return any(directory[16 * k:16 * k + 4] == b'MATH' for k in range(len(directory) // 16))


def main(root):
    problems = []
    rules = os.path.join(root, 'src', 'book_rules.bats')
    with open(rules, encoding='utf-8') as source:
        texts = [m.group(1).replace('\\"', '"') for m in RAW.finditer(source.read())]
    families = [m.group(1) for t in texts for m in [RULE.search(t)] if m]
    if not families:
        problems.append(f"{rules}: no rule `:where(math){{font-family:'<family>'...}}` in the reader's stylesheet")
    for family in families:
        faces = [m.group(2) for t in texts for m in [FACE.search(t)] if m and m.group(1) == family]
        if not faces:
            problems.append(f"{rules}: the math family '{family}' has no @font-face")
        for url in faces:
            path = os.path.join(root, 'assets', 'fonts', url)
            if not os.path.isfile(path):
                problems.append(f"{rules}: the math font {url} is not a file of assets/fonts")
            elif not has_math_table(path):
                problems.append(f"{path}: the math font has no MATH table")
            with open(os.path.join(root, 'src', 'bin', 'gen-pwa.bats'), encoding='utf-8') as generator:
                if f'"assets/fonts/{url}"' not in generator.read():
                    problems.append(f"gen-pwa.bats does not copy the math font assets/fonts/{url}")
    for problem in problems:
        print(problem)
    print(f'{len(problems)} problem(s) with the math font')
    return 1 if problems else 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1]))
