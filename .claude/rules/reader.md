---
paths:
  - src/reader*.bats
  - src/settings.bats
  - src/page_size.bats
  - src/annot.bats
  - src/locator.bats
  - src/toc.bats
  - e2e/touch-selection*
  - e2e/footnotes*
  - e2e/wide*
  - e2e/stability*
  - e2e/display-size*
  - e2e/page-*
---

# The reader: notes, layout, positions and touch selection

## The place, and what keeps it

**A place is a content node and the page that holds it**, as an EPUB CFI or a
Readium locator names a text position, not a page. A layout made anew (the
counts, a resize, the type) shows the page of the node the place is kept by
(`_anchor_kept`: the one a jump took the reader to, else the first paragraph
that begins on the page last moved to) and keeps that node until the reader
moves, never the node at the top of the page it then shows, so layouts one after
another do not move the place back (quire#305, #412). Where page breaks fall is
the layout's. `e2e/stability.spec.js` changes each of theme, font, size,
spacings, margins, columns and the window (paged, two columns, scrolled,
vertical, fixed-layout), several in a row, kills the app after each, and
expects the paragraph on the page shown; a book converted from each of QLB1 to
QLB6 opens at its stored place (`e2e/legacy-library.js`).

* A chapter's pages are counted again as it is shown, for 3 s (`_settle`), and
  whenever a load of the page's fonts ends (`RFonts`): the reading face can
  arrive after those 3 s.
* **A place is recorded only on a page laid out as it was shown** (quire#484).
  A window that changed size keeps its old scroll until the debounced relayout,
  and the first node on the screen then is not the reader's place (a record made
  in that window took it, and the relayout kept it, pages on).
  `_record_position` skips while the page's measured size differs from the one
  `_show_page_down` or `_measure_pagination` recorded (`_laid_as_shown`); the
  relayout keeps the place from before the change. Fixed-layout pages are
  exempt.
* **The place survives the app's bars shown or hidden** (quire#356). The app is
  drawn edge to edge, so full screen changes the reading area only through
  `env(safe-area-inset-*)`: the window does not resize and no `resize` comes.
  The activity reports the bars at each insets dispatch (`batsNative.systemBars`,
  `RSystemBars`), and when what is shown changes
  (`screen_system_bars_changed`) the chapter is laid out again once the area
  settles (`_relayout_for_bars`; it does not hide bars the system brought back).
  `e2e/layout.spec.js`, "the place stays when the reading area changes".
* Scrolled, a hand scroll within one screenful is a move too (#485): the place
  is the node now at the top of what is seen (`reader_scrolled`, `_scroll_set`),
  and a layout made anew shows that node at the top (`_show_target`).
* **Opens at the screenful** (#784): a book reopened scrolled by hand within one screenful
  shows the paragraph now at the top, every time. The opening page is shown again whenever
  the layout is counted anew while opening (`_settle`'s count change, `_relayout`: the
  insets and the window arrive right after the first show), and showing the page alone
  is the screenful's start; scrolled, it is shown with the node the place is kept by
  (`_opening_anchor`) and kept again (`_show_kept`: showing a page clears `_anchor_kept`, so a
  second count, as a face arriving after the first, would otherwise show the screenful's start,
  #560). `e2e/stability.spec.js`, "a hand scroll within one screenful is the
  place the app opens at again after it is killed" and "...quit".
* Keys: the arrows, Page Up and Down, Space (Shift for back), the volume keys
  when the reader chooses (the app's), MediaTrackNext and MediaTrackPrevious (a
  page turner's multimedia mode; the others in the field send the arrows or Page
  Up and Down). Enter follows the focused link and is no page key. Keys are not
  the page's while a text field or a panel has the focus; a volume key is the
  system's while a panel is open.
* `gen-pwa test` serves the app at a port the kernel picks, a bare `npx
  playwright test` at `QUIRE_PORT`, so two runs from two checkouts do not serve
  each other's build.
* Display size: Android's largest is 320 CSS px wide at ratio 3.375 (default 412
  x 915 at 2.625); `e2e/display-size.spec.js` walks every screen and a chapter's
  pages at that size. The system font scale (130%, 200%) is played by
  `e2e/font-scale.spec.js` with Chromium's own `text-size-adjust: <percent>`
  on the root element (set through a constructable style sheet, since the
  app's content security policy refuses a `<style>` made by a script), which
  multiplies every computed text size and leaves a box as it is, as a
  WebView's text size percent does; it applies in a mobile viewport only, so
  the spec skips elsewhere. `--blink-settings=accessibilityFontScaleFactor`
  was measured not to scale Quire's screens (it goes through the text
  autosizer, which skips them), so a test on it would pass for nothing. It
  found, at 200%, what em lengths and fixed widths do (an em is the specified
  size, so it does not grow with the text): an icon glyph outgrew its 48 px
  button (a glyph is set `text-size-adjust: none`, as Android's icons are dp,
  not sp, and so is the theme swatch's "Aa"; that this holds the glyph in a
  real WebView is not shown, only against this Chromium stand-in), the picture viewer's Zoom buttons were
  wider than the half window they were shrunk to (`.imzoom` is `max-content`),
  the new collection field was wider than its dialog (`.mname` is 100%), a
  setting's label and value were narrower than their longest word (`.slabel`
  and `.sval` are at least `min-content`), a panel's title and Close did not
  fit one line (`.ph` wraps) and the reading settings' tabs shrank under their
  words (they wrap, not shrink). Not shown: the real WebView (that nothing in
  the Capacitor shell sets its text zoom, and how its text size percent treats
  a box), which only the emulator job can; that part of #412's font scale
  boxes stays open.

## Where a book opens the first time (#409)

A book never read opens where it says reading starts, not at its cover:
`toc_start_dest` (`src/toc.bats`) gives the chapter and fragment of the first
`bodymatter` entry of the nav document's `landmarks` nav (`nav_part`'s
`PartStart`), else, for EPUB 2, of the OPF's `<guide>` `<reference type="text">`
(`find_guide_text`; its fragment is not kept). A start that names no chapter of
the book gives none and the book opens at its first spine item, saying nothing.
`reader_open_at` takes `unread`, set by `_open_book` only when the place is the
first chapter's first page, no move has been dated (`place_modified` 0) and no
minute is read, so a book once read opens at its kept place. The chapters,
contents and fonts are made ready first (`_book_prepare`) so the cover is never
shown before the jump; the jump is not dated. **The landmarks are not listed in
Contents** (Apple Books lists none, Calibre's viewer none; publishers put the
contents page and index in the table of contents too). `e2e/landmarks.spec.js`
plays `e2e/landmark-books.js`; one invalid on purpose may give only the
errors its entry lists.

## Content that is wide, structured or styled

* **Note popups** (#414): a note opens as its text in one popup (`footnote`),
  gathered from the chapter's XHTML by the element's id (an `aside`, `div`, `li`
  or none, `hidden` or not); a block ends in a space, an inline element does
  not; a note over 4 KiB (`NOTE_CAPACITY`) ends in an ellipsis cut at a whole
  character. The popup has no links in it (an iBooks popover collapsed on them);
  the note's own links work where the note is, which Go to note reaches. **No
  unmarked footnote is detected** (a heuristic opens a popup for a "see 3"
  cross-reference): an unmarked link is a link. `e2e/footnotes.spec.js` plays
  `e2e/note-books.js`.
* **A table is its own scroll container** (#413, `.caf table`: `overflow: auto`),
  at most as wide as the column and as tall as the reading area, since a block
  that scrolls cannot be split between columns (a taller table lost every row
  past the page's foot). `pre` wraps (`pre-wrap`) and continues over the pages.
  Verse keeps its `<br/>` lines and no-break-space indents; indents made of the
  book's CSS are not kept (#411). `e2e/wide.spec.js` plays `e2e/wide-books.js`.
* **No part of a book's own styling reaches the page** (#411): the CSS (`<style>`,
  style attribute, `!important`, media rule) and the obsolete presentational
  attributes (`<font>`, `bgcolor`, `width`) are dropped, so a book's sizes,
  colours, margins, alignment, line height and font cannot fight the reader's
  settings, and no theme has a light slab. This is the opposite of Readium CSS
  (Thorium), on purpose.
  `e2e/publisher.spec.js`.
* **The alignment of a table's elements is kept** (#868, keyword: publisher alignment).
  The `text-align` and `justify-items` of the book's sheets (`<link>` sheets and `<style>`, the same
  joined sheet as the sizes, #431) and of a cell's `style` attribute are read for `table`, `thead`,
  `tbody`, `tfoot`, `tr`, `td`, `th` and MathML's `mtable`, `mtr` and `mtd` only: `left`, `right` and
  `center`, and `start` and `end` of `justify-items` (a math cell is set left to right), never
  `!important`. The cascade of `src/css_cascade.bats` picks the winning rule of each element and the element
  carries `data-align` (`_align_mark` in `src/reader.bats`), which the rules of `style-sizes`
  (`src/size_rules.bats`) turn into `text-align` and `justify-items`. Why both: Chromium sets a MathML
  cell `-webkit-center`, and a plain `right` leaves its content where it was while `justify-items: end`
  moves it (measured on Chromium 149); the book's own sheet writes both for this reason
  (`e2e/calculus101-mathml-test.epub`, `_static/sphinx-typst-math.css`, Typst's exporter). Selectors
  may hold `:first-child`, `:last-child` and `:nth-child(odd, even or a number)` (`pseudo_read` in
  `src/css_size.bats`, used by the sizes too); the cascade needs an element's place among its parent's
  elements, which the walk counts. What the real sheet leaves dropped: its selector
  `.typst-math math:is(:not([display])) > mtable.multiline-equation mtd` (`:is()` and the child
  combinator are not read), and every rule that sets another property (`padding`, `math-depth`,
  `math-style`, `math-shift`, `font-feature-settings`, `max-width`, `overflow`, `color`), which stays
  dropped as the rest of the book's CSS. Why this and no other: a table's cells are aligned by their
  content (numbers right, labels left), so a setting of the reader's has nothing to say about them,
  where Justify, spacing and Font are the reader's for the text; Readium CSS leaves tables out of its
  text-align setting for the same reason (readium/css#5: headings, tables and `pre` are not
  overridden). `e2e/table-alignment.spec.js` plays the real book and `e2e/table-alignment-books.js`
  (a plain table, the case that is not mathematics); `tests/css-size/run.sh` plays the real book's
  chapter and sheets through the reader (`css_book_test.bats`) and the cascade.
* **A default math font is bundled** (#867, keyword: math font). Android's system fonts have no OpenType `MATH`
  table, which Chromium needs to size large operators, stretch delimiters, build radicals and place accents, so
  a book that embeds no math font lost its equations' layout. `assets/fonts/latinmodern-math.otf` (Latin Modern
  Math 1.959, copied by `gen-pwa` beside the page) is named by `src/book_rules.bats` (the reader's stylesheet
  `style-book`): `@layer reader-base{:where(math){font-family:'Quire Math Default',math}}`, zero specificity
  in the layer under the book's, so a book rule that reaches math wins. Why this font and not STIX Two Math
  (OFL): the GUST Font License is an instance of the LPPL, shipping the file unmodified needs nothing, and it
  is the font of the book's own control (`calculus101-mathml-embedded-font.epub` embeds it), so the layout
  with and without the book's copy is the same; STIX Two Math is larger. The file is not subset or converted
  to WOFF2: that makes a derived work, which clause 1 of the GFL asks to be renamed (`assets/fonts/GUST-LatinModernMath.txt`).
  `tests/static/math_font.py` fails when the stylesheet has no such rule, the family has no `@font-face`, the file
  is not in `assets/fonts` with a `MATH` table, or `gen-pwa` does not copy it. `e2e/math-font.spec.js` plays the real
  book. **Not met: a book's own math font** (the fifth point of #867, quire#1178): the css package keeps a book's rule only for
  the book's elements, and a math element is made by dom's `add_math_element`, so a book's `math{font-family}` never
  reaches it; that test is a `test.fixme` naming the reason.
* **The print page list** (#415): the Pages tab lists the entries as the book
  gives them (not sorted, duplicates kept); an entry whose chapter the book lacks
  is listed and leads nowhere (the panel stays), one whose fragment is missing
  goes to its chapter, an empty list shows no tab. The footer names the latest
  page the screen reaches from the break's `title`, else its `aria-label`
  (`epub:type="pagebreak"` or `role="doc-pagebreak"`); a break with neither
  names no page. `e2e/pagelist.spec.js`.
* **EPUB 2 packages** (#416) open as EPUB 3 ones: contents are the NCX
  (`navPoint`s in document order whatever their `playOrder`; no `content` leads
  nowhere, no label is "Untitled"), the cover is the manifest item a `<meta
  name="cover">` names, the author the first `dc:creator` as written, XHTML
  1.1's named entities are decoded, a DTBook or OEB 1 spine item is read as XML
  and its text shown, a Hebrew book whose spine names no direction reads right
  to left. A row of the contents or page list that leads nowhere keeps the panel
  up (`reader_goto_entry`, `reader_goto_page`). `e2e/epub2.spec.js`.
* **Book images** are filled once the chapter is rendered: each `src` is
  resolved against the chapter's directory, its entry read into an arena piece
  (inflated into another when deflated) and handed to the element as a blob URL;
  an SVG `<image>` the same way.
* **Ruby** is kept as itself (`_tag_of`), `rp` not shown. The Ruby row (Show /
  Hide, byte 19 of the "S2" record, `ruby` in the backup) is held apart from the
  settings record in memory, since each setter writes the record whole (quire#210),
  and offered once a chapter has shown a ruby (`_ruby_seen`); Hide adds
  `.caf rt,.caf rtc{display:none}` to `style-type`. Search (`_scan_node`) does not
  match inside `rt`, `rtc` or `rp` but counts their content nodes as render
  does, so a hit or annotation after a ruby keeps its node number.

## Where a place is, and search

* **One wording** (#383): the footer, the bar's label (`scrubber-percent`) and
  its tip say "6% of book" (`_put_book_percent`; "<1%" once reading has begun). A
  Contents row and an annotation's chapter say where the chapter starts, by
  `toc_place_of` over `src/locator.bats` (the same `locator_kind` and number as a
  search hit; `ByPage` in a fixed-layout book; `locator_thousandth` is the one
  rule of the percent). The Contents place is a span (`toc-place`), not text of
  the button, so a row's name stays its label. Not done: a place for each
  annotation row (the chapter's is shown).
* **A search result row** (#381) shows the hit in its snippet, the match in bold
  (`.mk`), cut into three spans by `hit_at` and `hit_len`, which `hits_cons`
  carries with the proof `hit_at + hit_len <= snippet_len`, so a row cannot take
  a span outside its snippet. The place is a `locator_kind`: `ByPercent` (the
  thousandths of the book at the hit, by the chapters' sizes, `_hit_locator`) or
  `ByPage`. A page of the current layout is not used: it is unknown for a chapter
  not laid out and changes with the font. Each chapter's heading counts its hits.
* **Search finds a phrase across inline elements** (#437). The text of a block's
  inline nodes is searched as one text (`_scan_text`, `_find_in_block` in
  `src/reader.bats`): a tail of the last query length - 1 bytes, each with its
  content node and UTF-16 offset, is searched for hits that start in it and end
  in the next text node. A hit has a start and an end (content node, offset),
  and `mark_range` takes both. Blocks (what `_tag_of` does not show inline),
  `br`, `hr` and images end a phrase; a ruby's `rt`, `rtc` and `rp` are neither
  searched nor a break. Node numbering is unchanged, so annotation offsets do
  not move.

## Touch selection (#428)

`e2e/touch-selection.spec.js` plays a long press, a handle drag (the browser
draws the handles, not quire), a selection across a column gap and an image, the
footnote popup, the toolbar's place and a tap that ends a selection. Decisions:

* **A selection holds the page.** While text is selected, or was when the pointer
  went down on the page (`_press_selected`; Chrome clears the selection on the
  press), a pan does nothing and a commit puts the page back
  (`_selection_holds`, `_on_gestures`).
* **A tap that began on a selection only ends it**: the click that follows turns
  nothing and brings up no bars.
* **The toolbar is for the chapter's text**: it shows only when the selection
  starts in a content node of the page (`annot_selection_in_page`); a control that
  cannot work is not shown.
* **The toolbar lies over neither the text, the handles nor the system's menu
  (keyword: selection-menu-band).** It is placed from the selection's rectangle
  on every `selectionchange` (`_toolbar_place`, `ui_toolbar_at`, which writes only
  `--seltb-top` and `--seltb-height`) outside the band, in this order: above the
  band (the selection's top minus `SELECTION_MENU_BAND` minus the 8 px gap) where
  it fits under the window's top and the safe area; else, when the menu is above
  the selection, below the end handle with 20 px clearance; else, when the menu
  is below, below the menu (the handle clearance, the band and the gap under the
  selection's bottom). `.seltb` clamps to the window and the safe area. Wasm
  cannot read the inset, so a hidden probe (`selection-toolbar-floor`) is as tall
  as `max(8px, var(--safe-top))` and is measured.
* **The band** (keyword: selection-menu-band) is where Android's floating
  selection menu (`ActionMode.TYPE_FLOATING`, the platform's floating toolbar,
  about 48 dp tall: the framework's `floating_toolbar_height`) is drawn: the strip `SELECTION_MENU_BAND`
  (48 CSS px, equal to dp in a WebView) high just above the selection's top edge,
  or, when there is no room above (the strip would reach above the window's top
  or the safe area), the strip of that height just below the handles. The system
  draws it over the page, so a toolbar inside it has its buttons covered (quire#753:
  the menu hid the second row and Copy). Chromium cannot draw that menu, so
  `e2e/touch-selection.spec.js` ("floating menu band") computes the band from the
  selection's rectangle and fails when the toolbar's rectangle meets it, for a
  selection on the first line, in the middle and on the last line of a page, at a
  font scale of 100% and 200% (`e2e/font-scale.js`'s `scaledBy`) in a portrait
  and a landscape window; the real WebView is the `android` job's emulator run,
  which long-presses a word and taps every toolbar button at its centre
  (`android/smoke-select-point.js`, `smoke-tap-points.js`, `smoke-tap-result.js`,
  pwa#205), and fails naming the buttons the page saw no click on.
* **A selection stops at the page**: the page does not turn while a handle is
  held at its edge; a highlight across two pages is two highlights.
* **Tapping a highlight selects it** (`annot_tap_select`, the page's click in
  `src/bin/quire.bats`; bridge's `select_range`, `clear_selection`). A tap
  between the sides' zones finds the highlight holding the tapped point
  (`caret_position_from_point`), makes its range the selection (so the one
  toolbar is up with it) and remembers it by chapter, start node and offset,
  never by index. Apple Books and the Kindle apps show a highlight's menu on a
  tap; Kobo's handles are disliked because they will not move while the menu is
  up. Highlight, Orange and Underline then replace that annotation's range when
  the selection still overlaps it (`_reshape` deletes and adds, so sync passes on
  a deletion and a new annotation; the note is kept; `undo_offer(
  HighlightRangeChanged())` puts the old range back); Note changes the range the
  same way and opens that highlight's note. After Highlight, Orange and
  Underline the selection is cleared (`annot_selection_end`). A `select_range`
  that is refused or finds no element is said (`HighlightNotSelected`, and
  `SelectionNotEnded`).

## The book's edge (#860, keyword: book-edge)

A turn refused on the book's last page (forward) or first page (back) shows a
bar on the edge the reader pushed against (the right for a forward turn read
left to right, the left right to left, the bottom when pages go down; the
opposite for back) and says "End of the book" or "Start of the book" in a
status toast (`edge-status`, `role=status`). Every way of turning ends in
`_page_next`, `_page_previous` or `reader_turn_on` (read aloud), so the one
`_edge_show` serves tap, key, button, swipe and reading aloud.

* **Research** (ticket comment 6427152579): no comparable reader documents a cue
  for a refused turn (Apple Books, Play Books, Moon+ Reader, KOReader and
  Readium were searched and nothing was found; Kindle ends a book with a
  dialog); the platform's own convention for a gesture refused at the end of
  content is an edge effect on the side pushed against (Android's glow or
  stretch, Flutter's `GlowingOverscrollIndicator`, iOS's rubber band), and WCAG
  4.1.3 asks for the words to be a status message.
* **Colour**: the bar is a `fill` in role `edge` (style.bats' proven ground with no
  text, 3:1 against the grounds), 6px wide in the page's margin;
  `expectNoTextUnder` (e2e/page-turn.spec.js) checks, at every edge shown, that no rectangle of text in
  the page meets the bar's, in every project (a bar widened to 200px fails it). There is no shadow: a black shadow is invisible on
  Night's ground (its veil strength is 0, `V_night_0`).
* **Motion**: none, the bar appears and goes at once, so `prefers-reduced-motion`
  changes nothing and the static indication stays (WCAG 2.3.3).
* **Never stuck**: the edge is one linear mark (`edge_mark`) that only
  `_edge_clear` consumes, held in `edge_cell` with the serial of its timeout
  (1.5 s); a timeout of an older serial puts it back and does nothing, and a new
  refusal clears the old edge first. `tests/static/reject/book-edge-unfinished`
  drops a shown edge and must not type-check; `accept/book-edge-ended` is its control.
* **Tests**: `e2e/page-turn.spec.js` ("The book's edge"), every project, with and
  without less motion: key, tap and button, a swipe, a repeated refusal, right to left.
