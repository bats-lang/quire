---
paths:
  - src/pages.bats
  - src/book.bats
  - src/reader.bats
  - src/xhtml_parse.bats
  - src/cut.bats
  - e2e/pathological*.js
  - e2e/giant-text*.js
---

# Book memory, arenas and the pathological structure

## To do: book memory in a rolling window of page arenas

Partly done: the window exists (`src/pages.bats`), and the buffers a chapter or
image is parsed from come from the current page's arena. The rest is the
intended design.

Everything that belongs to a book's content (chapter text, pictures, per-page
layout data) is allocated from arenas (array's `arena_create` / `arena_alloc`),
not with `alloc`, which is bounded at 1 MiB on purpose to limit fragmentation
(array's CLAUDE.md).

* One arena per page, sized for a page with generous limits for images.
* Five arenas live at a time: the current page, 2 before, 2 after. Turning
  forward releases the arena of the page now 3 back and prepares the one now 2
  ahead (back is the mirror image).
* Arenas are created and destroyed whole and never reused piecemeal.

The point of ATS2 here is that the discipline is checked at compile time: a piece
that does not fit its page's arena does not type-check; a page's pieces cannot be
freed on their own or given back to another page's arena; an arena cannot be
released while a piece is in use. The window itself should be in the types too:
the reader state holds exactly the five arenas, indexed by page number.

### The window today

`src/pages.bats`: `page_arena(page, pages)` is the arena of that page of a
chapter, with no piece out, and exists only for `0 <= page < pages`;
`window(page, pages)` holds exactly the arenas of pages page - 2 to page + 2 (a
page is a screenful when scrolled); `window_forward` turns it into
`window(page + 1, pages)` by releasing page - 2's arena and making page + 3's
(`window_back` is the mirror image), so keeping any other arena does not
type-check. Each arena is 4 MiB (`PAGE_BYTES`).

The reader's window lives in a `ref` taken out and put back with `ref_exch_elt`
(it is linear). `_show_page` moves it to the page shown: one page on rotates it,
any other move (a jump, a new chapter, a new page count) releases it and makes
it anew; the library releases it (`window_close`).

A buffer a book's content is parsed from (`piece_new` in `src/book.bats`) is a
piece of the current page's arena when it fits (`page_lend`); the arena leaves
the window while the piece is out (its slot is `Lent`), so the window's arena
never has a piece out, and `page_give_back` returns it, or releases it when the
window has moved on. With no window yet (the first chapter's load) or no room,
the piece is the one piece of an arena of its own; `piece_owner` says which, so
`piece_free` gives it back to the right one. A piece lives only while it is
parsed or written, except the script read aloud, which outlives page turns, and
a narrated chapter's clip table (`clip_table`, `src/overlay.bats`): the one
piece of an arena of its own, at most 1 MiB, kept until the next chapter is
rendered.

**Where content is allocated**: everything read from an archive, a backup, a
dictionary, a catalogue, the sync file (refused over 16 MiB, `SYNC_MAX_BYTES`),
read aloud's script and a narrated chapter's SMIL is a `piece`, except the text of a
chapter at its five loads (#849): the `barr` of `take_text_proved` (`barr_alloc` up to 1 MiB; a text
over 1 MiB, up to 16 MiB, is a piece of an arena of its own, the copy of zip's arena decode), which lives while the chapter is rendered, searched, counted or made a script and is
given back with `text_give_back` (its `text_owner`) at the end of the load; the compressed bytes it is taken from are
still a piece, lent as a `barr` for the take and given back. `alloc` holds
only the archive's tail and local headers while a book is opened, its central
directory (at most 1 MiB, kept for entry names, `book_index_make`), and small
buffers: element ids, event names, storage keys, paths, titles. The EPUB file
never stays in wasm memory (bridge's file module keeps it on the JS side, read
by ranges; only a book got from a catalogue passes through, in a piece).

## Pathological structure (#423)

`e2e/pathological.spec.js` (`e2e/pathological-books.js`) walks
KOReader's slow shapes: a table cell of many pages, a 5 MB single-file book, a thousand
nested elements, ten thousand short paragraphs, a megabyte without a space. It measures a
pathological chapter against a plain one of the same length in the same page, so a slower
machine slows both. Standing decisions:

* **A wide chapter must show.** xml-tree's `_parse_nodes` uses a stack frame per sibling and
  wasm's stack is 1 MiB, so about 9000 siblings overflowed it silently (a blank reader).
  `src/xhtml_parse.bats` is xml-tree's parser with a sibling list collected in a
  tail-recursive loop; every chapter parse uses it (the OPF and SMIL use xml-tree's). Tested
  with 9000 and 30,000 paragraphs, not proved. It belongs upstream (bats-lang/xml-tree), and
  this file then goes. Truncating a chapter at a guessed count was rejected: it hides text.
* **A run with no break opportunity** uses `overflow-wrap: break-word` on `.caf`; `anywhere`
  makes a table whose cell holds a long run wrap instead of scroll (#413).
* **A page turn must not cost time in proportion to the chapter.** Blink re-evaluates a
  `:has()` whose subject is an ancestor of every change over the subject's whole subtree, so
  the banner's place is a class the views set (`banner_place_set`, `src/notice.bats`) and later
  states are attributes set by the layer (`data-below`, `data-menu`, `data-veil`): **never a
  `:has()` on the root** (`tests/static/has_root.py`, #538). A chapter too big to slide a copy
  of (`_chapter_heavy`: 6000 content nodes or 600 KB; RAIL's 100 ms to respond) turns at once
  and keeps no copy ahead (`_copy_stale`).
* **Close does not wait for the layout** (#522): Chrome lays the columns out in the next frame,
  and Playwright's `toBeHidden` waits behind it, so a test asserts the app's part by its
  attribute (`arrange`), waits as long as the layout for the dialog gone (`slow`), and
  dispatches the click on Two and the Escape in one script (`arrange` too, #809: after a 10 s click the harness's own Escape reached the page as a keyup with no keydown, so the hide never came). The timeout is not raised.
* **The anchor is found by binary search, not by hit test** (`_first_on_or_after` in
  `_anchor_now`): content nodes are numbered in document order and flow in it, so where they
  start grows with the number (`_page_axis` says which way); undrawn ones are stepped over (at
  most 64 in a row); when no node starts on the page the anchor is the last drawn node before
  the first that starts after it. A fixed page keeps the hit test (`_anchor_hit`): its nodes
  are few and a spread's facing page is numbered after it.
* **A giant run of text is cut into pieces**: Chrome's cost per inline run across columns is
  quadratic in the columns (no CSS changed it), so a text of 64 KiB or more is cut into pieces
  (class `run`, shown as blocks, `.caf .run`) after the last white space in their last 512 bytes
  (`cut_find`, `src/cut.bats`; with none, at a character). A text over 64 KiB in mixed content
  breaks its line at each piece; search counts pieces with the same `cut_find`.
  * **The cut is part of the format of a stored place**: a note or highlight in such a text is
    a piece's content node and a UTF-16 offset in that piece. Changing `cut_find` moves places
    stored in the pieces after the first and needs a version of the annotations' record to
    translate by (`e2e/giant-text-highlights.spec.js` fails a changed cut). Pieces as
    `data-part` parts of one node were weighed and not taken: the reading place would be as
    coarse as the whole text (#470).
  * **The open budget** (`expectOpenBudget`): the time from the card's tap to the chapter's
    indicator, and from the choice of Two, Scroll or One to its page indicator, is at most 3
    times Chrome's own time to lay out and draw a copy of that DOM in that window
    (`bareFrameMs`) plus 1 s. No timeout is raised to meet it. Each is held to Chrome's time in the
    arrangement it laid out (keyword: open baseline, quire#1237): the opening is laid out paged
    whatever mode the test chooses after it, so its time is taken right after it (`openedBaseMs`),
    and the choice's at the end. Held to the scrolled column's time (about half a paged chapter's),
    the opening failed on a slow runner (run 46533253071: 3163 ms against 3 x 617 + 1000) while the
    same opening was within its paged budget in the other two modes of that run.
* **The cut is proved a function of the text's cells** (#568). The walks of a chapter's text
  (render's `_text_spans`, search's `_scan_text`, read aloud's `_runs_text`, `_skip_spans` /
  `_text_count`) number a text's pieces by one rule, `src/cut.bats`, stated over the cells of
  the array read from (array's `cborrow`, `cborrow_get`): `BREAKBACK`, `CUTC` and `PIECES`,
  each taking the `NTH` of the cells it was decided from and each functional.
  `tests/static/reject/cut-*` and `pieces-*` reject a cut claimed over other cells, a forged
  cut, and two counts of the same cells. `cut_find` and `pieces_find` return those proofs.
  * **The five chapter loads take the text by `take_text_proved`** (#849; `src/reader.bats`:
    render in `_chapter_render`, the facing page in `_facing_open`, search in
    `_search_chapters`, the places pass in `_places_chapters`, read aloud in
    `reader_script_load`). The entry's compressed bytes are lent as a `barr`
    (`barr_of_arrx`, array#47), inflated by zip's proved decode and read as text by
    `text_relation`'s proved functions; the text is the `barr` of the take, frozen and given
    to the walks as `cborrow_view` (`barr_freeze`). Render and the facing page take it by
    `take_text_proved_sum`, which compares the entry's CRC-32 with `crc_of_cborrow` over the
    cells `INFLATES` names. Every walk entry (`_text_spans`, `_scan_text`, `_runs_text`,
    `_text_count`, `_skip_spans`) and each function that reaches one takes the proof of the
    take (`TAKEN`, `src/text_proved.bats`: the `INFLATES`, `TEXTOF` and `HOLDS` of the
    `TextTaken`), so a chapter read any other way does not type-check. An entry whose
    text is over 16 MiB is `TextTooLarge` and the chapter is not read, as an undecodable one is; a text inflated over
    1 MiB is taken through the arena form of zip's decode (zip#95, #97) and copied to a piece of its own size
    (`_text_of_arena`, `src/text_proved.bats`), which `e2e/pathological.spec.js` and `e2e/reader.spec.js` ("a chapter over 1 MiB is shown whole") run.
  * **One task for each background load** (#849, keyword: async-yield): the loads that no input waits for
    (`_search_chapters`, `_places_chapters`, read aloud's `reader_script_load`) read the entry's bytes, give up
    the main thread with `$P.vow($TM.timer_set(0))` (a `setTimeout`, a new task) and take, make `TAKEN_of`
    and walk in the continuation, so a search or a places pass over many chapters is one task for each
    chapter. The proof is made and used inside one continuation and never crosses a task, so the promise
    carries none. The inflate runs in wasm on the main thread, in that task.
    `e2e/search-responsive.spec.js` clicks during the search of sixty chapters.
  * **Render and the facing page take no task of their own** (#849, keyword: async-yield): a chapter shown
    for a key, a tap or a jump must be whole before the next input of the reader, as on main, where a deflated
    entry's stream answered within the task that asked and a stored one at once. A task between the read and the
    render (tried at 1d7ad467) left the page of the old chapter under a second key (a turn computed from the
    chapter shown, so a burst or a held key in a fixed-layout book lost turns), under a selection (the late
    render replaced the page and the selection with it) and under a sync point (the place recorded before
    the chapter was shown). `e2e/page-keys-modes.spec.js`, `vocabulary.spec.js`, `a11y.spec.js`,
    `folders.spec.js` and `sync-idempotent.spec.js` are the tests.
  * **Proved** (#849): `pieces_of_taken_functional` (`src/cut.bats`). Two takes of one
    entry's cells by one method hold one list of octets (`text_taken_functional`), so a cell of
    one is the cell of the other at its place, and a `BREAKBACK`, a `CUTC` and a `PIECES`
    over the cells of one are the same over the cells of the other: the counts of render,
    search and read aloud are equal, and so are their cuts, as a proof and not by the walks
    sharing a function. `tests/static/accept/pieces-of-three-takes-equal` takes one entry three
    times (one by `take_text_proved_sum`) and applies it; `reject/pieces-of-other-entry` and
    `reject/pieces-of-other-method` refuse takes of two entries, and of one entry by two methods.
  * **Tested, not proved**: that the three loads read the same compressed bytes of an entry
    (each reads the entry's span of the book into a piece of its own, and the cells of that
    piece are not known: `compressed` in the three proofs are three names for it). The proof
    is owed to the book's reads; `e2e/giant-text-highlights.spec.js`, `pathological.spec.js`
    and `search.spec.js` test it meanwhile.
  * Trusted (array's, tested there): the unsafe core of `barr_of_arrx`, `cborrow_view`,
    `cborrow_get`. `white_not_white` and `starts_not_continues` prove `1 == 0` from an
    impossible pair, so the mutation check accepts them mutated to any statement; each premise
    is satisfiable alone.
* **A table is one box on one page** (#413): the cell scrolls inside its table.
