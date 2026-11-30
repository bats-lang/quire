---
paths:
  - src/cfi.bats
  - tests/cfi/**
---

# EPUB CFI (keyword: cfi, #603, #901)

The EPUB Canonical Fragment Identifier (https://idpf.org/epub/linking/cfi/, EPUB CFI 1.1, ISO/IEC 23736-6)
is how another reading system points into a book. `src/cfi.bats` writes and reads it over a
chapter's parsed tree (`xhtml_parse`); the pieces that use it are #902 (Quire's content nodes and
offsets to a CFI and back), #903 (stored in the record, the backup, the sync file, the export)
and #904 (import). Quire's own anchor (a content node and an offset) stays the primary place; a
CFI is stored beside it, as Readium's locator keeps several location types.

## What others do (searched 2026-10-26)

* The specification: even steps are child elements, odd steps the character data between them
  (0 and n + 2 virtual), `[id]` lets a reader correct a stale path, `!` enters the spine item,
  `:N` is an offset in UTF-16 code units, `[before,after]` and `[;s=b]` are assertions and a side bias,
  a range is `epubcfi(P,S,E)`, `^` escapes `[ ] ( ) , ; =` and `^`.
* Readium's annotations (https://github.com/readium/annotations) keep `P,S,E` without the
  `epubcfi()` wrapper and the resource part, the resource apart as `source`, and say that
  implementations differ on code points against code units. Quire counts UTF-16 units, as the page
  and the annotation offsets already do.
* epub.js writes `epubcfi(/6/4[chap01ref]!/4/2,/10/2[c001p0004]/1:6,/16/2[c001p0007]/1:27)` for a range
  (`test/epubcfi.js`): the common parent first and an `[id]` on each element that has one. KOReader
  writes `epubcfi(/6/10!/4/2/2[section_77306]/4,/80/2/1:0,/82/2/1:27)` (`spec/unit/readerhighlight_spec.lua`)
  and no idref in the spine step; it has no reader of a CFI in the file that makes them
  (`frontend/document/credocument.lua`). Thorium has no CFI (EDRLab, 2025-03: not yet integrated).
  Not found: Kobo's and Apple Books's formats.

## A position is a byte of the chapter

A position is a byte position in the chapter's source: an element is its `name_offset`, a place in
text is a byte boundary of a character (or of a reference such as `&amp;`) in a text node, or its end.
`cfi_of` writes the steps from the document element (the first element of the top level: `/4[body01]/...`)
and `cfi_resolve` reads them back to a `cfi_place`, a linear datatype that every caller matches with
`case+`:

* `CfiElement(name offset)`; `CfiText(byte position)`; `CfiEmptyText(name offset)`, a place in an
  element that has no text there (an empty chunk at offset 0, or the step after the last element);
  `CfiNoPlace`, nothing. (Inside the module a walk adds `WalkLookForId`, an `[id]` to look for in the
  chapter, which `_settle` answers before anything leaves; no reader returns it.)
* The writers answer constructors too: `cfi_of`, `cfi_of_at`, `cfi_make` and `cfi_make_range` give a
  `cfi_written(bn)` (`CfiWritten(length)`, `CfiNowhere` for a position that is no element's name and in
  no text, `CfiNoRoom` for steps that do not fit the buffer: two answers a caller tells apart), and
  `cfi_put_spine` a `cfi_spine_written(bn)` (`CfiSpineWritten(length)`, `CfiSpineNoRoom`; a spine step
  is never nowhere). The private helpers that answered -1 answer `of_walk`, `units_position`,
  `terminal_found`, `comma_found` and `comma_pair` (none, one or two commas), each matched with `case+`.
  The count of bytes a writer has put saturates at `bn + 1` once the buffer was full (a quantity, tested
  once at the end), and no integer in the module stands for a case.
* The other answers are constructors too: `cfi_side` (`CfiSideNone`, `CfiSideBefore`, `CfiSideAfter`,
  from `cfi_terminal`), `cfi_spine_step` (`CfiSpineItem(n)`, `CfiNotSpine`, from `cfi_spine`), and
  `cfi_resolve_range` gives the pair of `cfi_place` of the ends. The module is new (#901), so these
  are its first signatures, not a change of a published one. `tests/static/reject/cfi-*-unmatched`
  (place, side, spine, written) leave one constructor out of a `case+` and are rejected, with `accept/cfi-*-matched` as controls.
* The text between two elements is one chunk though the parser makes several text nodes of it where
  a comment was; the offset counts the units of all of them. A place at the start of a text that follows
  a comment in a chunk that has text has the steps of the end of the text before it, so it resolves to
  that end: the same steps, the other byte.
* A unit is a UTF-16 code unit of the text as the page shows it: a reference counts what `entity.bats`
  decodes it to (`&#x1F600;` is two, an unknown `&nosuch;` stays and is eight), a character outside the BMP
  is two. An offset between the two units of one is read as the start of the character; an offset
  past the end of the text is no place.
* An `[id]` that is not the one of the element its step reaches is looked for in the whole chapter
  and the steps go on from the element found; an id that is nowhere is no place (it is a place of
  another version of the chapter, which #904 keeps as "not found in this version" rather than
  guessing from the step). Text assertions, side bias and spatial or temporal offsets are read
  (`cfi_terminal`) and kept in the string, never used to find the place and never written.
* The spine step (`/6/N[idref]!`, the item `N / 2 - 1` of the spine) is the package's: `cfi_put_spine`
  writes it, `cfi_spine` reads it, and the caller finds the chapter.
* Ranges: `cfi_make_range` writes `epubcfi(<spine>P,S,E)`, P being the steps the two ends share up to
  the last step they share whole; `cfi_resolve_range` reads one (a CFI that is not a range gives its place
  twice).

## What is proved and what is tested

Proved by types and termination metrics (no `praxi`, no `assume`, no `$UNSAFE`): every read of the
chapter and of the CFI is at an index inside its array, every walk of the tree and of the steps ends,
the writer never writes past its buffer (a full buffer is a result, `CfiNoRoom`, not a cut CFI), and a node's
span is inside the chapter (xml-tree's constructors). The module has no lemma of its own, so there is no
statement to make false for the mutation check (`tests/static/mutation_check.py` finds "no lemma to mutate").

Tested (`tests/cfi/run.sh`, native; a `build` step of `check.yml` beside the codec's): the specification's
own examples, epub.js's fixture chapter (`tests/cfi/fixtures/epubjs-chapter1.xhtml`, with the CFIs its tests
assert), KOReader's three CFIs against a chapter shaped to have their steps, an astral character and a reference,
and 399 generated chapters (a printed range of seeds) in which a generator that knows the steps of
each position it makes (text tokens of one to eight units, comments, ids, empty elements, white space)
is checked against `cfi_of` at every one, and `cfi_resolve` of those steps against the position. The
positions inside a tag and a comment must give no steps.

Limits: a path is at most 255 bytes in the tests; `cfi_of`'s buffer needs 11 bytes of room beyond the
steps (a number is written whole or not at all); `cfi_resolve_range` reads a CFI of at most 1048576 bytes
(an array's limit); a number in a step saturates at 10^8.

## Quire's place and a CFI (keyword: anchor-cfi, content-numbers, #902)

A Quire anchor is a content node's number and an offset in UTF-16 units of the node's text (a piece of
a text, #568). The numbering is `src/content_numbers.bats`, written once:

* `content_element_of` says what an element is to the numbering (`ContentHead`, `ContentSkipped`, `ContentHtml`,
  `ContentBody`, the void `ContentBreak`, `ContentRule`, `ContentImage`, `ContentSvgImage`, and `ContentOther`), and
  render, search and read aloud (`_render_node`, `_scan_node`, `_runs_node` of `src/reader.bats`) match on it with
  `case+`, so none keeps a list of names. A text takes `pieces_find` numbers (`cut.bats`). The three walks were three
  copies of the name list before.
* `content_place_of` gives the place of a node (an element's name offset, or the bytes of a piece, found with
  `cut_find`, the one cut) and `content_anchor_of` the node and offset of a byte position; the walk is the numbering's
  own. A position at the border of two pieces, or of two texts a comment splits, is the earlier one's end (the two
  have the same steps), so a round trip of the first offset of a later piece gives the earlier piece's end.
* `src/anchor_cfi.bats`: `anchor_cfi` (node and offset to `epubcfi(/6/N[idref]!steps)`; an element has the offset 0
  only, a missing node or an offset past the text is `CfiNowhere`) and `cfi_anchor` (a CFI, a range's start, to
  `ContentAnchorAt(node, offset)` or `ContentAnchorNone`: a place in no content node, such as a tag, a comment, `html`,
  `body`, `head`). A CFI offset counts the units of the whole text between two elements, so a text cut into pieces
  gives the CFI of the uncut text. Not covered: a cut inside a character reference (`&amp;` cut between its bytes)
  counts the pieces' bytes as the page shows them.

Tested natively in `tests/cfi/run.sh` (`tests/cfi/src/bin/anchor.bats`): the numbering of a chapter with a head, a
void element and an astral reference, the round trip of every node and offset of two chapters (with comments, an
empty element, text after a block), and a text of three pieces whose CFI at an offset equals `cfi_make` of the same
byte of the whole text. `cut.bats` is wasm only (it reads the book through bridge), so the test has a stand-in
(`tests/cfi/src/cut.bats`, a fixed cut at 65535) with the same names and types; the rule of the cut stays `cut.bats`'s.
Not done here: an e2e spec over the books' chapters and other reading systems' CFIs in a rendered chapter (Done-when 3
and 4 as the ticket words them): the app has no test hook (`.claude/rules/e2e.md`), and a CFI is shown nowhere until
#903 stores it; the native test is what could be made.
