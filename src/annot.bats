(* annot -- the open book's bookmarks and highlights, with their notes:
   kept in order of place in the book, stored under the book's "a" key,
   shown in the reader, listed and exported as Markdown *)

(* A place is a content node's number (the reader numbers a chapter's
   nodes the same way each time it is shown) and an offset in its
   text. *)

#target wasm begin

#include "share/atspre_staload.hats"
#use array as A
#use arith as AR
#use promise as P
#use result as R
#use str as S
#use sha256 as SHA
#use xml-tree as X

staload "book.sats"
staload "ui.sats"
staload "sharing.sats"
staload "notice.sats"
staload "modal.sats"
staload "undo.sats"
staload "library.sats"
staload "stored_key.sats"
staload "named_record.sats"
staload "toc.sats"
staload "locator.sats"
staload "jsonio.sats"
staload "mem.sats"
staload "clock.sats"
staload "chapter_hrefs.sats"
staload "cfi.sats"
staload "anchor_cfi.sats"
staload "content_numbers.sats"
staload "choices.sats"
staload "record_choices.sats"
staload "app.sats"
staload BF = "wasm.bats-packages.dev/bridge/src/file.sats"
staload KV = "wasm.bats-packages.dev/bridge/src/kv.sats"
staload "storage.sats"
staload DR = "wasm.bats-packages.dev/bridge/src/dom_read.sats"
staload BDOM = "wasm.bats-packages.dev/bridge/src/dom.sats"
staload BL = "wasm.bats-packages.dev/bridge/src/blob.sats"
staload BD = "wasm.bats-packages.dev/bridge/src/decompress.sats"
staload TM = "wasm.bats-packages.dev/bridge/src/timer.sats"
staload SP = "wasm.bats-packages.dev/bridge/src/speech.sats"

(* A quote's and a note's most bytes; how many annotations a book has when no more are added to it here: one that has more
   (a newer Quire's: quire#1686) is read, changed and written whole, for an older Quire still cuts what it reads to this many
   (keyword: annotation-count); the bytes one takes when stored, at most, and those of a book's record, at most (a write's
   batch, named_record.bats) *)
#define TEXT_MAX 400
#define NOTE_MAX 2000
#define ANNOTATIONS_MAX 400
#define STORED_MAX 2490
#define RECORD_BYTES_MAX 1048000
(* The bytes one takes in the Markdown file, at most, and the most of a file made in one piece *)
#define MARKDOWN_MAX 4300
#define FILE_BYTES_MAX 268435456
(* A print page's label's most bytes (the reader's, from the book's
   page-list) *)
#define LABEL_MAX 16
(* The chapter an annotation whose place a corrected file lost is kept
   under (quire#425): LOST_CHAPTER and the chapter it was in, so it is
   listed after every chapter of the book, with its text and its note, is
   marked on no page and leads nowhere, and two such annotations are two *)
#define LOST_CHAPTER 65536

fn _highlight_of (style: highlight_style): annotation_kind =
  case+ style of Yellow() => YellowHighlight() | Orange() => OrangeHighlight() | Underlined() => UnderlinedHighlight()

(* fixture: whether-an-annotation-of-kind-kind *)
(* Whether an annotation of kind kind is a highlight *)
fn _is_highlight (kind: annotation_kind): bool =
  case+ kind of Bookmark() => false | YellowHighlight() => true | OrangeHighlight() => true | UnderlinedHighlight() => true

fn _is_bookmark (kind: annotation_kind): bool = ~_is_highlight(kind)

(* Whether two kinds are both highlights or both bookmarks *)
fn _same_mark (kind: annotation_kind, other: annotation_kind): bool =
  if _is_highlight(kind) then _is_highlight(other) else _is_bookmark(other)

(* Whether an annotation's chapter is one a corrected file lost, and the
   group of the list it is under: the chapter, or LOST_CHAPTER for all of
   those *)
fn _is_lost (chapter: Int): bool = chapter >= LOST_CHAPTER

fn _group_of (chapter: Int): Int = if chapter >= LOST_CHAPTER then LOST_CHAPTER else chapter

(* Each annotation: its kind, chapter, the
   node and offset it starts at and those it ends at, the page it was
   made on, when (epoch minutes), when it last changed (a stamp,
   clock.bats: it was made, or its note set), its text text[0, text_len) (a
   highlight's quote, a bookmark's first words), its note
   note[0, note_len) and the print page it was made on,
   label[0, label_len) (none, 0, when the chapter has no page-list
   break before it) *)
datavtype annotations(int) =
  | annotations_nil(0) of ()
  | {count:nat}{text_loc,note_loc,label_loc:agz}{text_len:nat | text_len <= TEXT_MAX}{note_len:nat | note_len <= NOTE_MAX}{label_len:nat | label_len <= LABEL_MAX}
    annotations_cons(count + 1) of (annotation_kind, Int, Int, Int, Int, Int, Int, Int, Int,
      $A.arr(byte, text_loc, text_len + 1), int text_len, $A.arr(byte, note_loc, note_len + 1), int note_len,
      $A.arr(byte, label_loc, label_len + 1), int label_len, annotations(count))

fun annotations_free {count:nat} .<count>. (annotations: annotations(count)): void =
  case+ annotations of
  | ~annotations_nil() => ()
  | ~annotations_cons(_, _, _, _, _, _, _, _, _, text, _, note, _, label, _, rest) => let
      val () = $A.free<byte>(text)
      val () = $A.free<byte>(note)
      val () = $A.free<byte>(label)
    in annotations_free(rest) end

datavtype annotations_cell =
  | {count:nat} AnnotationsCell of (annotations(count), int count)

val _cell = ref<annotations_cell>(AnnotationsCell(annotations_nil(), 0))
(* The book the annotations are of *)
val _book_id_high = ref<int>(0)
val _book_id_low = ref<int>(0)
(* Whether that book is open in the reader, its annotations read: what
   sync brings for it is merged into them, not into its stored record *)
val _book_open = ref<bool>(false)
(* One more each time a book's annotations are loaded or the book is closed: a take of the CFIs before an export (reader.bats) is for
   the session it began in, and ends when it is not the current one (keyword: annotation-cfi) *)
val _session = ref<int>(0)

(* ============================================================
   Ids and deletions
   ============================================================ *)

(* An annotation's id: the first 14 hex digits of the SHA-256 of what
   never changes in it (whether it is a bookmark, its chapter, the node
   and offset it starts and ends at, and the minute it was made, as
   "b" or "h" and the six numbers, colon separated), as two halves of
   28 bits, as a book's id is. It is not stored: two devices that hold
   the same annotation (made on one and synced, or restored from the
   same backup, or made by a version before ids) give it the same id *)
fn _id_of (kind: annotation_kind, chapter: Int, start_node: Int, start_offset: Int, end_node: Int, end_offset: Int, made_at: Int): @(Int, Int) = let
  val text = $A.alloc<byte>(96)
  val () = $A.write_byte(text, 0, (if _is_highlight(kind) then 104 else 98): [mark:nat | mark < 256] int mark)
  val at = $S.int_to_str(text, 1, 96, chapter)
  val () = $A.write_byte(text, at, 58)
  val at = $S.int_to_str(text, at + 1, 96, start_node)
  val () = $A.write_byte(text, at, 58)
  val at = $S.int_to_str(text, at + 1, 96, start_offset)
  val () = $A.write_byte(text, at, 58)
  val at = $S.int_to_str(text, at + 1, 96, end_node)
  val () = $A.write_byte(text, at, 58)
  val at = $S.int_to_str(text, at + 1, 96, end_offset)
  val () = $A.write_byte(text, at, 58)
  val at = $S.int_to_str(text, at + 1, 96, made_at)
  val hasher = $SHA.proved_init()
  val () = $SHA.proved_update(hasher, text, at)
  val digest = $A.alloc<byte>(64)
  val () = $SHA.proved_finish(hasher, digest)
  val () = $A.free<byte>(text)
  val id = lib_id_of_hex(digest)
  val () = $A.free<byte>(digest)
in id end

(* The deleted annotations: each one's id and when it was deleted (a
   stamp). Sync passes a deletion on with them, and a deletion wins
   over a change made before it; each is kept TOMBSTONE_DAYS *)
#define TOMBSTONES_MAX 1000
#define TOMBSTONE_DAYS 180

datavtype tombs(int) =
  | TombsNil(0) of ()
  | {count:nat} TombsCons(count + 1) of (Int, Int, Int, tombs(count))

(* The open book's *)
val _tombs = ref<[count:nat] tombs(count)>(TombsNil())

fun _tombs_free {count:nat} .<count>. (tombs: tombs(count)): void =
  case+ tombs of
  | ~TombsNil() => ()
  | ~TombsCons(_, _, _, rest) => _tombs_free(rest)

fn _tombs_take (): [count:nat] tombs(count) = let
  var taken: [count:nat] tombs(count) = TombsNil()
  val () = ref_exch_elt<[count:nat] tombs(count)>(_tombs, taken)
in taken end

fn _tombs_put {count:nat} (tombs: tombs(count)): void = let
  var previous: [count:nat] tombs(count) = tombs
  val () = ref_exch_elt<[count:nat] tombs(count)>(_tombs, previous)
in _tombs_free(previous) end

fun _tombs_count {count:nat} .<count>. (tombs: !tombs(count)): int count =
  case+ tombs of
  | TombsNil() => 0
  | TombsCons(_, _, _, rest) => 1 + _tombs_count(rest)

(* When tombs has id_high, id_low deleted, or -1 *)
fun _tomb_stamp {count:nat} .<count>. (tombs: !tombs(count), id_high: Int, id_low: Int): Int =
  case+ tombs of
  | TombsNil() => ~1
  | TombsCons(high, low, stamp, rest) =>
    if high = id_high then (if low = id_low then stamp else _tomb_stamp(rest, id_high, id_low))
    else _tomb_stamp(rest, id_high, id_low)

(* tombs without id_high, id_low *)
fun _tomb_drop {count:nat} .<count>. (tombs: tombs(count), id_high: Int, id_low: Int): [left:nat | left <= count] tombs(left) =
  case+ tombs of
  | ~TombsNil() => TombsNil()
  | ~TombsCons(high, low, stamp, rest) =>
    if high = id_high then (if low = id_low then _tomb_drop(rest, id_high, id_low) else TombsCons(high, low, stamp, _tomb_drop(rest, id_high, id_low)))
    else TombsCons(high, low, stamp, _tomb_drop(rest, id_high, id_low))

(* tombs with id_high, id_low deleted at stamp (the later of it and when
   tombs has it deleted) *)
fn _tomb_put {count:nat} (tombs: tombs(count), id_high: Int, id_low: Int, stamp: Int): [total:nat] tombs(total) = let
  val known = _tomb_stamp(tombs, id_high, id_low)
in TombsCons(id_high, id_low, (if known > stamp then known else stamp), _tomb_drop(tombs, id_high, id_low)) end

(* tombs with others' deletions *)
fun _tombs_union {count,other_count:nat} .<other_count>. (tombs: tombs(count), others: tombs(other_count)): [total:nat] tombs(total) =
  case+ others of
  | ~TombsNil() => tombs
  | ~TombsCons(high, low, stamp, rest) => _tombs_union(_tomb_put(tombs, high, low, stamp), rest)

(* A copy of the deletions of tombs made since oldest, at most limit *)
fun _tombs_recent {count:nat}{limit:nat} .<count>. (tombs: !tombs(count), oldest: Int, limit: int limit): [kept:nat | kept <= limit] tombs(kept) =
  if limit <= 0 then TombsNil()
  else case+ tombs of
  | TombsNil() => TombsNil()
  | TombsCons(high, low, stamp, rest) =>
    if stamp < oldest then _tombs_recent(rest, oldest, limit)
    else TombsCons(high, low, stamp, _tombs_recent(rest, oldest, limit - 1))

(* A copy of the deletions still kept: those of the last TOMBSTONE_DAYS *)
fn _tombs_kept {count:nat} (tombs: !tombs(count)): [kept:nat | kept <= TOMBSTONES_MAX] tombs(kept) =
  _tombs_recent(tombs, stamp_of_minutes($TM.epoch_minutes() - TOMBSTONE_DAYS * 1440), TOMBSTONES_MAX)

(* The print page of the page shown (the reader's, from the book's
   page-list): the label a highlight or bookmark made now keeps *)
datavtype print_page =
  | NoPrintPage of ()
  | {label_loc:agz}{label_len:nat | label_len <= LABEL_MAX}
    PrintPage of ($A.arr(byte, label_loc, label_len + 1), int label_len)

val _print_page = ref<print_page>(NoPrintPage())

fn _print_page_swap (page: print_page): print_page = let
  var previous: print_page = page
  val () = ref_exch_elt<print_page>(_print_page, previous)
in previous end

fn _print_page_free (page: print_page): void =
  case+ page of
  | ~NoPrintPage() => ()
  | ~PrintPage(label, _) => $A.free<byte>(label)

fn _take (): annotations_cell = let
  var cell: annotations_cell = AnnotationsCell(annotations_nil(), 0)
  val () = ref_exch_elt<annotations_cell>(_cell, cell)
in cell end

fn _put (cell: annotations_cell): void = let
  var previous: annotations_cell = cell
  val () = ref_exch_elt<annotations_cell>(_cell, previous)
  val+ ~AnnotationsCell(annotations, _) = previous
in annotations_free(annotations) end

(* How many content nodes each chapter has (chapter, count), of the book
   serial _totals_serial, for the place of an annotation inside its chapter
   (#525). Decided by research: Readium's locators keep the progression
   they were made with, and Kobo and Apple Books keep a CFI, but a kept
   count would be stale once a book is replaced by a corrected file (the
   annotations are moved by their node numbers, not by a count), and the
   count is a property of the chapter, so it is recomputed by a pass over
   the chapters that hold annotations (reader_annotation_places, the same
   walk as a search, one chapter at a time) each time an annotations list
   opens, and kept here only so the lists drawn again meanwhile (a
   deletion, its Undo, a note, a filter) show it at once *)
datavtype totals(int) =
  | TotalsNil(0) of ()
  | {count:nat} TotalsCons(count + 1) of (Int, Int, totals(count))

fun _totals_free {count:nat} .<count>. (totals: totals(count)): void =
  case+ totals of
  | ~TotalsNil() => ()
  | ~TotalsCons(_, _, rest) => _totals_free(rest)

val _totals = ref<[count:nat] totals(count)>(TotalsNil())
val _totals_serial = ref<int>(~1)
(* Which lists are drawn, so a place found later is put in a list that has its rows *)
val _highlights_drawn = ref<bool>(false)
val _bookmarks_drawn = ref<bool>(false)

fn _totals_take (): [count:nat] totals(count) = let
  var taken: [count:nat] totals(count) = TotalsNil()
  val () = ref_exch_elt<[count:nat] totals(count)>(_totals, taken)
in taken end

fn _totals_put {count:nat} (totals: totals(count)): void = let
  var previous: [count:nat] totals(count) = totals
  val () = ref_exch_elt<[count:nat] totals(count)>(_totals, previous)
in _totals_free(previous) end

fun _total_in {count:nat} .<count>. (totals: !totals(count), chapter: Int): Int =
  case+ totals of
  | TotalsNil() => ~1
  | @TotalsCons(this_chapter, total, rest) => let
      val own = total
      val found = (if this_chapter = chapter then own else _total_in(rest, chapter)): Int
      prval () = fold@(totals)
    in found end

fun _total_without {count:nat} .<count>. (totals: totals(count), chapter: Int): [kept:nat] totals(kept) =
  case+ totals of
  | ~TotalsNil() => TotalsNil()
  | ~TotalsCons(this_chapter, total, rest) => let
      val kept = _total_without(rest, chapter)
    in if this_chapter = chapter then kept else TotalsCons(this_chapter, total, kept) end

(* Chapter chapter's content node count, or -1 when it is not known *)
fn _total_of (chapter: Int): Int = let
  val totals = _totals_take()
  val found = _total_in(totals, chapter)
  val () = _totals_put(totals)
in found end

(* Element id_prefix<i> says where content node node of chapter chapter
   is in the book (" · 32%", with its separator when dotted), once the
   chapter's node count is known; until then, or in a fixed-layout book
   (a spine item is a page, and the heading says it), it is left as it is *)
fn _own_place_show {prefix_len:pos | prefix_len <= 16}{i:nat}
  (id_prefix: string prefix_len, i: int i, chapter: Int, node: Int, dotted: bool): void = let
  val total = _total_of(chapter)
in
  if total < 0 then ()
  else if node < 0 then ()
  else if book_fixed(book_serial()) then ()
  else let
    val @(kind, number) = toc_place_at(chapter, node, total)
    val place_text = $A.alloc<byte>(32)
    (* " · " (a space, U+00B7, a space), written at the head and used when dotted *)
    val () = $A.set<byte>(place_text, 0, $A.int2byte(32))
    val () = $A.set<byte>(place_text, 1, $A.int2byte(194))
    val () = $A.set<byte>(place_text, 2, $A.int2byte(183))
    val () = $A.set<byte>(place_text, 3, $A.int2byte(32))
    val at = (if dotted then 4 else 0): [at:nat | at <= 5] int at
    val place_end = locator_put(place_text, at, kind, number)
    val @(place_id, place_id_len) = nid_make(id_prefix, i)
  in ui_text_n_buf(place_id, place_id_len, place_text, place_end) end
end

(* The mark sets highlights are shown in, one a style *)
datatype mark_set = YellowMarks | OrangeMarks | UnderlineMarks

(* A mark set's number: the stylesheet's ::highlight(bats-mark-1), 3 or
   4 (2 is the search's, 5 reading aloud's) *)
fn _mark_number (marks: mark_set): [number:nat | number <= 5] int number =
  case+ marks of YellowMarks() => 1 | OrangeMarks() => 3 | UnderlineMarks() => 4

(* The mark set a highlight of kind kind is shown in (a bookmark is
   never marked) *)
fn _mark_set (kind: annotation_kind): mark_set =
  case+ kind of
  | OrangeHighlight() => OrangeMarks() | UnderlinedHighlight() => UnderlineMarks()
  | YellowHighlight() => YellowMarks() | Bookmark() => YellowMarks()

(* destination[j, count) := source[j, count) *)
fun _copy_bytes {source_loc,destination_loc:agz}{source_size,destination_size:pos}{count:nat | count <= source_size; count <= destination_size}{j:nat | j <= count} .<count - j>.
  (source: !$A.arr(byte, source_loc, source_size), destination: !$A.arr(byte, destination_loc, destination_size), count: int count, j: int j): void =
  if j >= count then ()
  else let
    val () = $A.set<byte>(destination, j, $A.get<byte>(source, j))
  in _copy_bytes(source, destination, count, j + 1) end

(* A copy of source[0, source_len), in source_len + 1 bytes *)
fn _copy_prefix {l:agz}{n:pos}{source_len:nat | source_len <= n; source_len < 1048576} (source: !$A.arr(byte, l, n), source_len: int source_len): [copy_loc:agz] $A.arr(byte, copy_loc, source_len + 1) = let
  val prefix_copy = $A.alloc<byte>(source_len + 1)
  val () = _copy_bytes(source, prefix_copy, source_len, 0)
in prefix_copy end

(* The page shown's print page is label[0, label_len) (none when
   label_len is 0) *)
#pub fn annot_print_page_set {l:agz}{n:pos}{label_len:nat | label_len <= 16; label_len < n}
  (label: !$A.arr(byte, l, n), label_len: int label_len): void

implement annot_print_page_set (label, label_len) =
  _print_page_free(_print_page_swap(PrintPage(_copy_prefix(label, label_len), label_len)))

(* A copy of the page shown's print page's label, with its length *)
fn _print_page_copy (): [label_loc:agz][label_len:nat | label_len <= LABEL_MAX] @($A.arr(byte, label_loc, label_len + 1), int label_len) =
  case+ _print_page_swap(NoPrintPage()) of
  | ~NoPrintPage() => let val empty = $A.alloc<byte>(1) in @(empty, 0) end
  | ~PrintPage(label, label_len) => let
      val label_copy = _copy_prefix(label, label_len)
      val () = _print_page_free(_print_page_swap(PrintPage(label, label_len)))
    in @(label_copy, label_len) end

(* ============================================================
   Order: by chapter, node, offset
   ============================================================ *)

fn _before (chapter_a: int, node_a: int, offset_a: int, chapter_b: int, node_b: int, offset_b: int): bool =
  if chapter_a <> chapter_b then chapter_a < chapter_b
  else if node_a <> node_b then node_a < node_b
  else offset_a < offset_b

(* The annotation added to annotations in its place. The list is walked by reference, so a long one takes no more stack than a
   short one (keyword: annotation-count) *)
fun _insert_in {count:nat}{text_loc,note_loc,label_loc:agz}{text_len:nat | text_len <= TEXT_MAX}{note_len:nat | note_len <= NOTE_MAX}{label_len:nat | label_len <= LABEL_MAX} .<count>.
  (annotations: &annotations(count) >> annotations(count + 1),
   kind: annotation_kind, chapter: Int, start_node: Int, start_offset: Int, end_node: Int, end_offset: Int, page: Int, made_at: Int, modified: Int,
   text: $A.arr(byte, text_loc, text_len + 1), text_len: int text_len, note: $A.arr(byte, note_loc, note_len + 1), note_len: int note_len,
   label: $A.arr(byte, label_loc, label_len + 1), label_len: int label_len): void =
  case+ annotations of
  | ~annotations_nil() => annotations := annotations_cons(kind, chapter, start_node, start_offset, end_node, end_offset, page, made_at, modified, text, text_len, note, note_len, label, label_len, annotations_nil())
  | @annotations_cons(_, other_chapter, other_start_node, other_start_offset, _, _, _, _, _, _, _, _, _, _, _, rest) =>
    if _before(chapter, start_node, start_offset, other_chapter, other_start_node, other_start_offset) then let
      prval () = fold@(annotations)
      val after = annotations
    in annotations := annotations_cons(kind, chapter, start_node, start_offset, end_node, end_offset, page, made_at, modified, text, text_len, note, note_len, label, label_len, after) end
    else let
      val () = _insert_in(rest, kind, chapter, start_node, start_offset, end_node, end_offset, page, made_at, modified, text, text_len, note, note_len, label, label_len)
      prval () = fold@(annotations)
    in end

fn _insert {count:nat}{text_loc,note_loc,label_loc:agz}{text_len:nat | text_len <= TEXT_MAX}{note_len:nat | note_len <= NOTE_MAX}{label_len:nat | label_len <= LABEL_MAX}
  (kind: annotation_kind, chapter: Int, start_node: Int, start_offset: Int, end_node: Int, end_offset: Int, page: Int, made_at: Int, modified: Int,
   text: $A.arr(byte, text_loc, text_len + 1), text_len: int text_len, note: $A.arr(byte, note_loc, note_len + 1), note_len: int note_len,
   label: $A.arr(byte, label_loc, label_len + 1), label_len: int label_len,
   annotations: annotations(count)): annotations(count + 1) = let
  var list: annotations(count) = annotations
  val () = _insert_in(list, kind, chapter, start_node, start_offset, end_node, end_offset, page, made_at, modified, text, text_len, note, note_len, label, label_len)
in list end

(* before's annotations, which are in reverse, in order and then those of after *)
fun _in_order_before {before_count,count:nat} .<before_count>. (before: annotations(before_count), after: annotations(count)): annotations(before_count + count) =
  case+ before of
  | ~annotations_nil() => after
  | ~annotations_cons(kind, chapter, start_node, start_offset, end_node, end_offset, page, made_at, modified, text, text_len, note, note_len, label, label_len, rest) =>
    _in_order_before(rest, annotations_cons(kind, chapter, start_node, start_offset, end_node, end_offset, page, made_at, modified, text, text_len, note, note_len, label, label_len, after))

(* ============================================================
   Storage: the book's key, "annotations/" and its id
   ============================================================ *)

(* "QA4\n", the deletions' count (i32) and each deletion (its id's
   halves and when, 3 x i32), then each annotation: its kind's name (u8
   length, bytes; keyword: stored choice), its eight numbers (i32), its
   text (u16 length, bytes), its note (u16 length, bytes) and its print
   page's label (u8 length, bytes): at most STORED_MAX bytes. "QA3" has
   the kind's number (i32) for its name; "QA2" (written before
   annotations were dated and deletions kept) is QA3 with no deletions
   and without when each last changed (it changed when it was made);
   "QA1" (before print pages were kept) is QA2 without the label. "QA4" is
   under a key of its own, where a Quire of before names does not look: it
   shows the annotations it last saved (keyword: named key) *)

fun _put_bytes {source_loc,out_loc:agz}{arena:addr}{source_size:pos}{count:nat | count <= source_size}{out_size:nat}{position:nat | position + count <= out_size}{j:nat | j <= count} .<count - j>.
  (source: !$A.arr(byte, source_loc, source_size), count: int count, out: !$A.arrx(byte, out_loc, out_size, arena), position: int position, j: int j): void =
  if j >= count then ()
  else let
    val () = $A.write_byte(out, position + j, $AR.low_byte(byte2int0($A.get<byte>(source, j))))
  in _put_bytes(source, count, out, position, j + 1) end

(* One annotation as the record has it, in a piece of its own size *)
fn _record_chunk {text_loc,note_loc,label_loc:agz}{text_len:nat | text_len <= TEXT_MAX}{note_len:nat | note_len <= NOTE_MAX}{label_len:nat | label_len <= LABEL_MAX}
  (kind: annotation_kind, chapter: Int, start_node: Int, start_offset: Int, end_node: Int, end_offset: Int, page: Int, made_at: Int, modified: Int,
   text: !$A.arr(byte, text_loc, text_len + 1), text_len: int text_len, note: !$A.arr(byte, note_loc, note_len + 1), note_len: int note_len,
   label: !$A.arr(byte, label_loc, label_len + 1), label_len: int label_len): jchunk =
  case+ piece_new(STORED_MAX) of
  | ~NoPiece() => JNone()
  | ~Piece(owner, out) => let
      val numbers_at = choice_name_put(out, 0, annotation_kind_name(kind))
      val () = $A.write_i32(out, numbers_at, chapter)
      val () = $A.write_i32(out, numbers_at + 4, start_node)
      val () = $A.write_i32(out, numbers_at + 8, start_offset)
      val () = $A.write_i32(out, numbers_at + 12, end_node)
      val () = $A.write_i32(out, numbers_at + 16, end_offset)
      val () = $A.write_i32(out, numbers_at + 20, page)
      val () = $A.write_i32(out, numbers_at + 24, made_at)
      val () = $A.write_i32(out, numbers_at + 28, modified)
      val () = $A.write_u16le(out, numbers_at + 32, text_len)
      val () = _put_bytes(text, text_len, out, numbers_at + 34, 0)
      val () = $A.write_u16le(out, numbers_at + 34 + text_len, note_len)
      val () = _put_bytes(note, note_len, out, numbers_at + 36 + text_len, 0)
      val label_at = numbers_at + 36 + text_len + note_len
      val () = $A.write_byte(out, label_at, label_len)
      val () = _put_bytes(label, label_len, out, label_at + 1, 0)
    in jchunk_cut(owner, out, label_at + 1 + label_len) end

(* The annotations of the record after what file has, a chunk each, so its memory is that of its bytes and not of the longest
   notes there could be (keyword: annotation-count) *)
fun _record_chunks {count:nat} .<count>. (annotations: !annotations(count), file: jfile(RECORD_BYTES_MAX)): jfile(RECORD_BYTES_MAX) =
  case+ annotations of
  | annotations_nil() => file
  | annotations_cons(kind, chapter, start_node, start_offset, end_node, end_offset, page, made_at, modified, text, text_len, note, note_len, label, label_len, rest) =>
    _record_chunks(rest, jfile_push(file, RECORD_BYTES_MAX,
      _record_chunk(kind, chapter, start_node, start_offset, end_node, end_offset, page, made_at, modified, text, text_len, note, note_len, label, label_len)))

(* The first left deletions of tombs, at out[position] *)
fun _serialize_tombs {l:agz}{arena:addr}{n:int}{count:nat}{left:nat}{position:nat | position + 12 * left <= n} .<left>.
  (out: !$A.arrx(byte, l, n, arena), position: int position, tombs: !tombs(count), left: int left): void =
  if left <= 0 then ()
  else case+ tombs of
  | TombsNil() => ()
  | TombsCons(high, low, stamp, rest) => let
      val () = $A.write_i32(out, position, high)
      val () = $A.write_i32(out, position + 4, low)
      val () = $A.write_i32(out, position + 8, stamp)
    in _serialize_tombs(out, position + 12, rest, left - 1) end

(* ============================================================
   CFIs beside the annotations (quire#903, keyword: annotation-cfi)
   ============================================================ *)

(* An annotation keeps, beside its content-node anchor (which stays its place), the EPUB CFI of its start and of its end
   (quire#902's anchor_cfi), each of at most CFI_MAX bytes, none when it has none. They are kept apart from the "a" record,
   whose version an older Quire refuses when it is not one it knows: under the book's "f" key as "QF1\n" and, for each
   annotation, its id's halves (i32 x 2), the start CFI (u8 length, bytes) and the end CFI (u8 length, bytes), at most
   CFI_STORED_MAX bytes each. A book without the key, or an annotation without an entry, has no CFIs. *)
#define CFI_MAX 255
#define CFI_STORED_MAX 520

datavtype cfi_entries(int) =
  | cfi_nil(0) of ()
  | {count:nat}{start_loc,finish_loc:agz}{start_len,finish_len:nat | start_len < 256; finish_len < 256}
    cfi_cons(count + 1) of (int, int, Int, Int, $A.arr(byte, start_loc, start_len + 1), int start_len, $A.arr(byte, finish_loc, finish_len + 1), int finish_len, cfi_entries(count))

datavtype cfi_cell =
  | {count:nat} CfiCell of (cfi_entries(count))

val _cfis = ref<cfi_cell>(CfiCell(cfi_nil()))
(* The book the JSON being written or read is of (set by annot_cfi_book) *)
val _cfi_book_high = ref<int>(0)
val _cfi_book_low = ref<int>(0)

fun _cfi_free {count:nat} .<count>. (list: cfi_entries(count)): void =
  case+ list of
  | ~cfi_nil() => ()
  | ~cfi_cons(_, _, _, _, start, _, finish, _, rest) => let
      val () = $A.free<byte>(start)
      val () = $A.free<byte>(finish)
    in _cfi_free(rest) end

fn _cfi_take (): cfi_cell = let
  var cell: cfi_cell = CfiCell(cfi_nil())
  val () = ref_exch_elt<cfi_cell>(_cfis, cell)
in cell end

fn _cfi_put (cell: cfi_cell): void = let
  var current: cfi_cell = cell
  val () = ref_exch_elt<cfi_cell>(_cfis, current)
  val+ ~CfiCell(list) = current
in _cfi_free(list) end

(* The entry of the annotation (id_high, id_low) of book (book_high, book_low) dropped *)
fun _cfi_drop_one {count:nat} .<count>. (list: cfi_entries(count), book_high: int, book_low: int, id_high: Int, id_low: Int): [more:nat] cfi_entries(more) =
  case+ list of
  | ~cfi_nil() => cfi_nil()
  | ~cfi_cons(other_book_high, other_book_low, other_high, other_low, start, start_len, finish, finish_len, rest) =>
    if other_book_high = book_high && other_book_low = book_low && other_high = id_high && other_low = id_low then let
        val () = $A.free<byte>(start)
        val () = $A.free<byte>(finish)
      in _cfi_drop_one(rest, book_high, book_low, id_high, id_low) end
    else cfi_cons(other_book_high, other_book_low, other_high, other_low, start, start_len, finish, finish_len, _cfi_drop_one(rest, book_high, book_low, id_high, id_low))

(* Every entry of the book dropped *)
fun _cfi_drop_book {count:nat} .<count>. (list: cfi_entries(count), book_high: int, book_low: int): [more:nat] cfi_entries(more) =
  case+ list of
  | ~cfi_nil() => cfi_nil()
  | ~cfi_cons(other_book_high, other_book_low, other_high, other_low, start, start_len, finish, finish_len, rest) =>
    if other_book_high = book_high && other_book_low = book_low then let
        val () = $A.free<byte>(start)
        val () = $A.free<byte>(finish)
      in _cfi_drop_book(rest, book_high, book_low) end
    else cfi_cons(other_book_high, other_book_low, other_high, other_low, start, start_len, finish, finish_len, _cfi_drop_book(rest, book_high, book_low))

(* The CFIs of an annotation set, replacing its entry (none when both are empty) *)
fn _cfi_set {start_loc,finish_loc:agz}{start_size,finish_size:pos}{start_len,finish_len:nat | start_len <= start_size; finish_len <= finish_size; start_len < 256; finish_len < 256}
  (book_high: int, book_low: int, id_high: Int, id_low: Int,
   start: !$A.arr(byte, start_loc, start_size), start_len: int start_len, finish: !$A.arr(byte, finish_loc, finish_size), finish_len: int finish_len): void = let
  val+ ~CfiCell(list) = _cfi_take()
  val dropped = _cfi_drop_one(list, book_high, book_low, id_high, id_low)
in
  if start_len <= 0 then (if finish_len <= 0 then _cfi_put(CfiCell(dropped))
    else _cfi_put(CfiCell(cfi_cons(book_high, book_low, id_high, id_low, _copy_prefix(start, start_len), start_len, _copy_prefix(finish, finish_len), finish_len, dropped))))
  else _cfi_put(CfiCell(cfi_cons(book_high, book_low, id_high, id_low, _copy_prefix(start, start_len), start_len, _copy_prefix(finish, finish_len), finish_len, dropped)))
end

(* The start CFI (or the end one) of the annotation, as a copy of start_len bytes, none (0) when it has none *)
fun _cfi_find {count:nat} .<count>. (list: !cfi_entries(count), book_high: int, book_low: int, id_high: Int, id_low: Int, want_end: bool)
  : [copy_loc:agz][copy_len:nat | copy_len < 256] @($A.arr(byte, copy_loc, copy_len + 1), int copy_len) =
  case+ list of
  | cfi_nil() => let val empty = $A.alloc<byte>(1) in @(empty, 0) end
  | cfi_cons(other_book_high, other_book_low, other_high, other_low, start, start_len, finish, finish_len, rest) =>
    if other_book_high = book_high && other_book_low = book_low && other_high = id_high && other_low = id_low then
      (if want_end then let val copy = _copy_prefix(finish, finish_len) in @(copy, finish_len) end
       else let val copy = _copy_prefix(start, start_len) in @(copy, start_len) end)
    else _cfi_find(rest, book_high, book_low, id_high, id_low, want_end)

fn _cfi_of (book_high: int, book_low: int, id_high: Int, id_low: Int, want_end: bool)
  : [copy_loc:agz][copy_len:nat | copy_len < 256] @($A.arr(byte, copy_loc, copy_len + 1), int copy_len) = let
  val cell = _cfi_take()
  val+ CfiCell(list) = cell
  val found = _cfi_find(list, book_high, book_low, id_high, id_low, want_end)
  val () = _cfi_put(cell)
in found end

(* The entry of annotation (id_high, id_low) of the book at out[position], when it has one (at most CFI_STORED_MAX bytes:
   10 and two lengths under 256) *)
fun _cfi_entry_put {l:agz}{arena:addr}{n:int}{count:nat}{position:nat | position + CFI_STORED_MAX <= n} .<count>.
  (out: !$A.arrx(byte, l, n, arena), position: int position, list: !cfi_entries(count), book_high: int, book_low: int, id_high: Int, id_low: Int)
  : [next:nat | position <= next; next <= position + CFI_STORED_MAX] int next =
  case+ list of
  | cfi_nil() => position
  | @cfi_cons(other_book_high, other_book_low, other_high, other_low, start, start_len, finish, finish_len, rest) =>
    if other_book_high = book_high && other_book_low = book_low && other_high = id_high && other_low = id_low then let
        val () = $A.write_i32(out, position, id_high)
        val () = $A.write_i32(out, position + 4, id_low)
        val () = $A.write_byte(out, position + 8, start_len)
        val () = _put_bytes(start, start_len, out, position + 9, 0)
        val () = $A.write_byte(out, position + 9 + start_len, finish_len)
        val () = _put_bytes(finish, finish_len, out, position + 10 + start_len, 0)
        val next = position + 10 + start_len + finish_len
        prval () = fold@(list)
      in next end
    else let
        val next = _cfi_entry_put(out, position, rest, book_high, book_low, id_high, id_low)
        prval () = fold@(list)
      in next end

(* The entry of each of the book's live annotations that has one, a chunk each, after what file has *)
fun _cfi_chunks {entry_count,count:nat} .<count>.
  (annotations: !annotations(count), list: !cfi_entries(entry_count), book_high: int, book_low: int, file: jfile(RECORD_BYTES_MAX)): jfile(RECORD_BYTES_MAX) =
  case+ annotations of
  | annotations_nil() => file
  | annotations_cons(kind, chapter, start_node, start_offset, end_node, end_offset, _, made_at, _, _, _, _, _, _, _, rest) => let
      val @(id_high, id_low) = _id_of(kind, chapter, start_node, start_offset, end_node, end_offset, made_at)
      val with_entry = (case+ piece_new(CFI_STORED_MAX) of
        | ~NoPiece() => jfile_push(file, RECORD_BYTES_MAX, JNone())
        | ~Piece(owner, out) => let
            val entry_end = _cfi_entry_put(out, 0, list, book_high, book_low, id_high, id_low)
          in
            if entry_end <= 0 then let val () = piece_free(owner, out) in file end
            else jfile_push(file, RECORD_BYTES_MAX, jchunk_cut(owner, out, entry_end))
          end): jfile(RECORD_BYTES_MAX)
    in _cfi_chunks(rest, list, book_high, book_low, with_entry) end

fn _cfi_key (letter_book_high: int, letter_book_low: int): [l:agz] $A.arr(byte, l, 15) = lib_key(102, letter_book_high, letter_book_low)

(* The CFIs of the book's annotations written under its "f" key (none are written while none are held); an entry of an
   annotation that is not among them is not written, so none is written while a newer Quire's record of the annotations is
   kept, of which some may not be known here (keyword: newer form) *)
fn _cfi_store {count:nat} (id_high: int, id_low: int, annotations: !annotations(count)): void = let
  val cell = _cfi_take()
  val+ CfiCell(list) = cell
in
  case+ list of
  | cfi_nil() => _cfi_put(cell)
  | cfi_cons(_, _, _, _, _, _, _, _, _) => let
      val head = jfile_push(jfile_new{RECORD_BYTES_MAX}(), RECORD_BYTES_MAX, jchunk_text("QF1\n"))
      val whole = jfile_join(_cfi_chunks(annotations, list, id_high, id_low, head))
      val () = _cfi_put(cell)
    in
      case+ whole of
      | ~JNoWhole() => save_failed()
      | ~JWhole(owner, out, size) => let
          val @(out_frozen, out_bytes) = $A.freeze<byte>(out)
          val () = stored_beside_put(AnnotationsStored(id_high, id_low), _cfi_key(id_high, id_low), out_bytes, size)
          val () = $A.drop<byte>(out_frozen, out_bytes)
        in piece_free(owner, $A.thaw<byte>(out_frozen)) end
    end
end

(* How a record begins: "QA4\n", how many deletions it has, and each *)
fn _record_head {count:nat | count <= TOMBSTONES_MAX} (tombs: !tombs(count)): jchunk = let
  val count = _tombs_count(tombs)
in
  case+ piece_new(8 + 12 * count) of
  | ~NoPiece() => JNone()
  | ~Piece(owner, out) => let
      val () = $A.write_text(out, 0, $A.text_lit("QA4"), 3)
      val () = $A.write_byte(out, 3, 10)
      val () = $A.write_i32(out, 4, count)
      val () = _serialize_tombs(out, 8, tombs, count)
    in JChunk(owner, out, 8 + 12 * count) end
end

(* Stores annotations and deletions as the record of book id_high, id_low. A record with more bytes than a write takes is not
   written, and the reader is told: what is stored stays as it was *)
fn _store {count,tomb_count:nat} (id_high: int, id_low: int, annotations: !annotations(count), tombs: !tombs(tomb_count)): void =
  (* never over annotations that could not be read *)
  if ~storage_annotations_savable(id_high, id_low) then ()
  else let
    val kept = _tombs_kept(tombs)
    val head = jfile_push(jfile_new{RECORD_BYTES_MAX}(), RECORD_BYTES_MAX, _record_head(kept))
    val () = _tombs_free(kept)
  in
    case+ jfile_join(_record_chunks(annotations, head)) of
    | ~JNoWhole() => save_failed()
    | ~JWhole(owner, out, size) => let
        val @(out_frozen, out_bytes) = $A.freeze<byte>(out)
        val () = stored_record_put(AnnotationsStored(id_high, id_low), out_bytes, size)
        val () = $A.drop<byte>(out_frozen, out_bytes)
        val () = piece_free(owner, $A.thaw<byte>(out_frozen))
      in _cfi_store(id_high, id_low, annotations) end
  end

(* Whether the open book's annotations may be changed: they were read
   (#174) *)
fn _changeable (): bool = storage_annotations_savable(!_book_id_high, !_book_id_low)

fn _save (): void = let
  val cell = _take()
  val+ @AnnotationsCell(annotations, _) = cell
  val tombs = _tombs_take()
  val () = _store(!_book_id_high, !_book_id_low, annotations, tombs)
  val () = _tombs_put(tombs)
  prval () = fold@(cell)
in _put(cell) end

(* The little-endian numbers at stored[position] *)
fn _read_i32 {l:agz}{arena:addr}{n:nat}{position:nat | position + 4 <= n}
  (stored: !$A.arrx(byte, l, n, arena), position: int position): Int = let
  val byte0 = $AR.low_byte(byte2int0($A.get<byte>(stored, position)))
  val byte1 = $AR.low_byte(byte2int0($A.get<byte>(stored, position + 1)))
  val byte2 = $AR.low_byte(byte2int0($A.get<byte>(stored, position + 2)))
  val byte3 = $AR.low_byte(byte2int0($A.get<byte>(stored, position + 3)))
  val high = (if byte3 < 128 then byte3 else byte3 - 256): [high:int | ~128 <= high; high < 128] int high
in byte0 + byte1 * 256 + byte2 * 65536 + high * 16777216 end

fn _read_u16 {l:agz}{arena:addr}{n:nat}{position:nat | position + 2 <= n}
  (stored: !$A.arrx(byte, l, n, arena), position: int position): [value:nat | value < 65536] int value = let
  val byte0 = $AR.low_byte(byte2int0($A.get<byte>(stored, position)))
  val byte1 = $AR.low_byte(byte2int0($A.get<byte>(stored, position + 1)))
in byte0 + byte1 * 256 end

(* out[j, count) := stored[position + j, position + count) *)
fun _bytes_of {stored_loc:agz}{arena:addr}{stored_size:nat}{position,count:nat | position + count <= stored_size}{out_loc:agz}{out_size:pos | count <= out_size}{j:nat | j <= count} .<count - j>.
  (stored: !$A.arrx(byte, stored_loc, stored_size, arena), position: int position, count: int count, out: !$A.arr(byte, out_loc, out_size), j: int j): void =
  if j >= count then ()
  else let
    val () = $A.set<byte>(out, j, $A.get<byte>(stored, position + j))
  in _bytes_of(stored, position, count, out, j + 1) end

(* A record's version: "QA4" (its kinds by name), "QA3" (dated, with
   deletions), "QA2" (with print pages), "QA1" (without), or none of them *)
datatype record_version = QA1 | QA2 | QA3 | QA4 | NotARecord

(* The version of the record stored[0, n), read once *)
fn _version {l:agz}{arena:addr}{n:nat} (stored: !$A.arrx(byte, l, n, arena), n: int n): record_version =
  if n < 4 then NotARecord()
  else if byte2int0($A.get<byte>(stored, 0)) <> 81 then NotARecord()
  else if byte2int0($A.get<byte>(stored, 1)) <> 65 then NotARecord()
  else let
    val digit = byte2int0($A.get<byte>(stored, 2))
  in if digit = 52 then QA4() else if digit = 51 then QA3() else if digit = 50 then QA2() else if digit = 49 then QA1() else NotARecord() end

fn _is_record (version: record_version): bool =
  case+ version of NotARecord() => false | QA1() => true | QA2() => true | QA3() => true | QA4() => true

(* The print page's label stored at stored[position]: whether it is
   there whole, where its bytes start and its length *)
fn _label_at {l:agz}{arena:addr}{n:nat}{position:nat | position <= n}
  (stored: !$A.arrx(byte, l, n, arena), n: int n, position: int position)
  : [bytes_at:nat | position <= bytes_at][label_len:nat | label_len <= LABEL_MAX; bytes_at + label_len <= n] @(bool, int bytes_at, int label_len) =
  if position + 1 > n then @(false, position, 0)
  else let
    val label_len = $AR.low_byte(byte2int0($A.get<byte>(stored, position)))
  in
    if label_len > LABEL_MAX then @(false, position, 0)
    else if position + 1 + label_len > n then @(false, position, 0)
    else @(true, position + 1, label_len)
  end

(* The print page's label of the annotation whose label is stored at
   stored[position] in a record of version version (none in a "QA1"
   record): whether it is there whole, where its bytes start and its
   length *)
fn _stored_label {l:agz}{arena:addr}{n:nat}{position:nat | position <= n}
  (stored: !$A.arrx(byte, l, n, arena), n: int n, position: int position, version: record_version)
  : [bytes_at:nat | position <= bytes_at][label_len:nat | label_len <= LABEL_MAX; bytes_at + label_len <= n] @(bool, int bytes_at, int label_len) =
  case+ version of
  | QA1() => @(true, position, 0)
  | NotARecord() => @(true, position, 0)
  | QA2() => _label_at(stored, n, position)
  | QA3() => _label_at(stored, n, position)
  | QA4() => _label_at(stored, n, position)

(* The kind of the annotation stored at stored[position] (its number in annotation_kind, -1 for one not known), by its
   name or its number as the record's version has it, and where its other numbers start *)
fn _stored_kind {l:agz}{arena:addr}{n:nat}{position:nat | position <= n}
  (stored: !$A.arrx(byte, l, n, arena), n: int n, position: int position, version: record_version)
  : [kind:int | ~1 <= kind; kind < ANNOTATION_KIND_COUNT][numbers_at:nat | position <= numbers_at; numbers_at <= n] @(int kind, int numbers_at) = let
  fn numbered {l:agz}{arena:addr}{n:nat}{position:nat | position <= n}
    (stored: !$A.arrx(byte, l, n, arena), n: int n, position: int position): [numbers_at:nat | position <= numbers_at; numbers_at <= n] @(written_choice, int numbers_at) =
    if position + 4 > n then @(WrittenOther(), n) else @(WrittenNumber(_read_i32(stored, position)), position + 4)
  val @(written, numbers_at) = (case+ version of
    | QA4() => stored_name_at(stored, n, position)
    | QA3() => numbered(stored, n, position)
    | QA2() => numbered(stored, n, position)
    | QA1() => numbered(stored, n, position)
    | NotARecord() => @(WrittenOther(), n)): [numbers_at:nat | position <= numbers_at; numbers_at <= n] @(written_choice, int numbers_at)
in
  case+ annotation_kind_read(written) of
  | ~Chosen(kind) => @(kind, numbers_at)
  | ~NotKnown(_) => @(~1, numbers_at)
end

(* The annotations stored in stored[position, n), a record of version
   version whose annotations' numbers after the kind take head bytes (28,
   or 32 when they are dated), onto annotations: read as they were stored
   (the book's data, checked here once), and how many are of a kind not
   known, which are left out *)
fun _parse {l:agz}{arena:addr}{n:nat}{position:nat | position <= n}{head:int | head == 28 || head == 32}{count:nat} .<n - position>.
  (stored: !$A.arrx(byte, l, n, arena), n: int n, position: int position, head: int head, version: record_version, annotations: annotations(count), count: int count, not_known: int)
  : [total:nat] @(annotations(total), int total, int) = let
    val @(kind, numbers_at) = _stored_kind(stored, n, position, version)
    val text_at = numbers_at + head + 2
  in
    if text_at + 2 > n then @(annotations, count, not_known)
    else let
      val text_len = _read_u16(stored, numbers_at + head)
      val note_at = text_at + text_len + 2
    in
      if text_len > TEXT_MAX then @(annotations, count, not_known)
      else if note_at > n then @(annotations, count, not_known)
      else let
        val note_len = _read_u16(stored, text_at + text_len)
        val label_at = note_at + note_len
      in
        if note_len > NOTE_MAX then @(annotations, count, not_known)
        else if label_at > n then @(annotations, count, not_known)
        else let
          val @(whole, label_bytes_at, label_len) = _stored_label(stored, n, label_at, version)
        in
          if ~whole then @(annotations, count, not_known)
          else if kind < 0 then _parse(stored, n, label_bytes_at + label_len, head, version, annotations, count, not_known + 1)
          else let
            val text = $A.alloc<byte>(text_len + 1)
            val () = _bytes_of(stored, text_at, text_len, text, 0)
            val note = $A.alloc<byte>(note_len + 1)
            val () = _bytes_of(stored, note_at, note_len, note, 0)
            val label = $A.alloc<byte>(label_len + 1)
            val () = _bytes_of(stored, label_bytes_at, label_len, label, 0)
            val made_at = _read_i32(stored, numbers_at + 24)
            (* an annotation stored before they were dated changed when
               it was made *)
            val modified = (if head = 32 then _read_i32(stored, numbers_at + 28) else stamp_of_minutes(made_at)): Int
            val added = _insert(annotation_kind_of_number(kind), _read_i32(stored, numbers_at), _read_i32(stored, numbers_at + 4), _read_i32(stored, numbers_at + 8),
                          _read_i32(stored, numbers_at + 12), _read_i32(stored, numbers_at + 16), _read_i32(stored, numbers_at + 20), made_at, modified,
                          text, text_len, note, note_len, label, label_len, annotations)
          in _parse(stored, n, label_bytes_at + label_len, head, version, added, count + 1, not_known) end
        end
      end
    end
  end

(* The deletions stored at stored[position, n), at most left more, onto
   tombs; where the annotations start *)
fun _parse_tombs {l:agz}{arena:addr}{n:nat}{position:nat | position <= n}{count:nat} .<n - position>.
  (stored: !$A.arrx(byte, l, n, arena), n: int n, position: int position, left: int, tombs: tombs(count))
  : [stop:nat | stop <= n][total:nat] @(int stop, tombs(total)) =
  if left <= 0 then @(position, tombs)
  else if position + 12 > n then @(n, tombs)
  else _parse_tombs(stored, n, position + 12, left - 1,
    TombsCons(_read_i32(stored, position), _read_i32(stored, position + 4), _read_i32(stored, position + 8), tombs))

(* The annotations of an undated record ("QA1", "QA2"), which has no
   deletions *)
fn _parse_undated {l:agz}{arena:addr}{n:nat}
  (stored: !$A.arrx(byte, l, n, arena), n: int n, version: record_version)
  : [count,tomb_count:nat] @(annotations(count), int count, tombs(tomb_count), int) =
  if n < 4 then @(annotations_nil(), 0, TombsNil(), 0)
  else let
    val @(annotations, count, not_known) = _parse(stored, n, 4, 28, version, annotations_nil(), 0, 0)
  in @(annotations, count, TombsNil(), not_known) end

(* And of a dated one ("QA3", "QA4") *)
fn _parse_dated {l:agz}{arena:addr}{n:nat}
  (stored: !$A.arrx(byte, l, n, arena), n: int n, version: record_version)
  : [count,tomb_count:nat] @(annotations(count), int count, tombs(tomb_count), int) =
  if n < 8 then @(annotations_nil(), 0, TombsNil(), 0)
  else let
    val @(annotations_at, tombs) = _parse_tombs(stored, n, 8, _read_i32(stored, 4), TombsNil())
    val @(annotations, count, not_known) = _parse(stored, n, annotations_at, 32, version, annotations_nil(), 0, 0)
  in @(annotations, count, tombs, not_known) end

(* The annotations and deletions of a stored record stored[0, n), and
   how many annotations are of a kind not known: with any, the record is
   one that could not be read, and is not saved over (keyword: stored
   choice) *)
fn _parse_record {l:agz}{arena:addr}{n:nat}
  (stored: !$A.arrx(byte, l, n, arena), n: int n)
  : [count,tomb_count:nat] @(annotations(count), int count, tombs(tomb_count), int) = let
  val version = _version(stored, n)
in
  case+ version of
  | NotARecord() => @(annotations_nil(), 0, TombsNil(), 0)
  | QA4() => _parse_dated(stored, n, version)
  | QA3() => _parse_dated(stored, n, version)
  | QA2() => _parse_undated(stored, n, version)
  | QA1() => _parse_undated(stored, n, version)
end

(* The book's entries dropped from the table (before they are read again, or when the book is done with) *)
fn _cfi_forget_book (book_high: int, book_low: int): void = let
  val+ ~CfiCell(list) = _cfi_take()
in _cfi_put(CfiCell(_cfi_drop_book(list, book_high, book_low))) end

(* The CFIs stored at stored[position, n), each set for the book *)
fun _cfi_parse {l:agz}{arena:addr}{n:nat}{position:nat | position <= n} .<n - position>.
  (stored: !$A.arrx(byte, l, n, arena), n: int n, position: int position, book_high: int, book_low: int): void =
  if position + 10 > n then ()
  else let
    val start_len = $AR.low_byte(byte2int0($A.get<byte>(stored, position + 8)))
  in
    if position + 10 + start_len > n then ()
    else let
      val finish_len = $AR.low_byte(byte2int0($A.get<byte>(stored, position + 9 + start_len)))
    in
      if position + 10 + start_len + finish_len > n then ()
      else let
        val start = $A.alloc<byte>(start_len + 1)
        val () = _bytes_of(stored, position + 9, start_len, start, 0)
        val finish = $A.alloc<byte>(finish_len + 1)
        val () = _bytes_of(stored, position + 10 + start_len, finish_len, finish, 0)
        val () = _cfi_set(book_high, book_low, _read_i32(stored, position), _read_i32(stored, position + 4), start, start_len, finish, finish_len)
        val () = $A.free<byte>(start)
        val () = $A.free<byte>(finish)
      in _cfi_parse(stored, n, position + 10 + start_len + finish_len, book_high, book_low) end
    end
  end

(* The CFIs of book id_high, id_low read from storage into the table (the book's earlier entries are dropped); what is
   there is "QF1\n" and the entries, anything else is no CFIs *)
#pub fn annot_cfi_load (id_high: int, id_low: int): $P.promise(int, $P.Chained)

implement annot_cfi_load (id_high, id_low) = let
  val () = _cfi_forget_book(id_high, id_low)
  val @(key_frozen, key_bytes) = $A.freeze<byte>(_cfi_key(id_high, id_low))
  val loaded = $KV.kv_get(key_bytes, 15)
  val () = release_bytes(key_frozen, key_bytes)
in
  $P.and_then<$KV.kv_lookup><int>(loaded, llam(found) =>
    case+ kv_lookup_content(found) of
    | ~NoStoredContent() => $P.ret<int>(0)
    | ~ContentUnreadable() => $P.ret<int>(0)
    | ~StoredContent(owner, stored, stored_size) => let
        val () = (if stored_size >= 4 then
          (if byte2int0($A.get<byte>(stored, 0)) = 81 && byte2int0($A.get<byte>(stored, 1)) = 70 && byte2int0($A.get<byte>(stored, 2)) = 49
           then _cfi_parse(stored, stored_size, 4, id_high, id_low) else ()) else ())
        val () = piece_free(owner, stored)
      in $P.ret<int>(0) end)
end

(* The JSON being written or read next (annot_json, annot_sync_json, annot_json_store, annot_sync_store) is of book
   id_high, id_low: the CFIs it holds are that book's *)
#pub fn annot_cfi_book (id_high: int, id_low: int): void

implement annot_cfi_book (id_high, id_low) = let
  val () = !_cfi_book_high := id_high
in !_cfi_book_low := id_low end

(* The book's CFIs dropped from memory (they are kept stored) *)
#pub fn annot_cfi_forget (id_high: int, id_low: int): void

implement annot_cfi_forget (id_high, id_low) = _cfi_forget_book(id_high, id_low)

(* fixture: reads-the-annotations-of-the-book *)
(* Reads the annotations of the book whose id is id_high, id_low *)
#pub fn annot_load (id_high: int, id_low: int): $P.promise(int, $P.Chained)

implement annot_load (id_high, id_low) = let
  val () = !_session := !_session + 1
  val () = !_book_id_high := id_high
  val () = !_book_id_low := id_low
  val () = !_book_open := false
  val () = _put(AnnotationsCell(annotations_nil(), 0))
  val () = _tombs_put(TombsNil())
  val first = $P.and_then<stored_content><int>(stored_record_content(AnnotationsStored(id_high, id_low)), llam(found) =>
    case+ found of
    | ~NoStoredContent() => let
        val () = (if !_book_id_high = id_high then (if !_book_id_low = id_low then !_book_open := true else ()) else ())
      in $P.ret<int>(0) end
    (* not taken for none: nothing is saved for the book, or made, so
       the annotations that could not be read are kept *)
    | ~ContentUnreadable() => let
        val () = storage_annotations_unreadable(id_high, id_low)
      in $P.ret<int>(0) end
    | ~StoredContent(owner, stored, stored_size) => let
        val @(annotations, count, tombs, not_known) = _parse_record(stored, stored_size)
        val () = piece_free(owner, stored)
      in
        if not_known > 0 then let
          val () = annotations_free(annotations)
          val () = _tombs_free(tombs)
          val () = storage_annotations_unreadable(id_high, id_low)
        in $P.ret<int>(0) end
        (* only while the same book is open *)
        else if !_book_id_high = id_high then (if !_book_id_low = id_low then let
            val () = _put(AnnotationsCell(annotations, count))
            val () = _tombs_put(tombs)
            val () = !_book_open := true
          in $P.ret<int>(count) end
          else let val () = annotations_free(annotations) val () = _tombs_free(tombs) in $P.ret<int>(0) end)
        else let val () = annotations_free(annotations) val () = _tombs_free(tombs) in $P.ret<int>(0) end
      end)
in
  $P.and_then<int><int>(first, llam(count) =>
    $P.and_then<int><int>(annot_cfi_load(id_high, id_low), llam(_) => $P.ret<int>(count)))
end

(* The book is closed: what sync brings for it now goes to its stored
   record *)
#pub fn annot_close (): void
implement annot_close () = let
  val () = !_session := !_session + 1
in !_book_open := false end

(* The session of the open book's annotations, and whether it is still the current one with the book open (keyword: annotation-cfi) *)
#pub fn annot_session (): int
implement annot_session () = !_session

#pub fn annot_session_current (session: int): bool
implement annot_session_current (session) = if !_book_open then session = !_session else false

(* How many annotations the open book has: a bound of the chapters a take of their CFIs visits, one at most for each *)
#pub fn annot_count (): [count:nat] int count
implement annot_count () = let
  val cell = _take()
  val+ @AnnotationsCell(_, count) = cell
  val counted = count
  prval () = fold@(cell)
  val () = _put(cell)
in counted end

(* ============================================================
   In the reader
   ============================================================ *)

(* Marks the highlights of chapter shown_chapter *)
fun _marks {count:nat} .<count>. (annotations: !annotations(count), shown_chapter: int): void =
  case+ annotations of
  | annotations_nil() => ()
  | @annotations_cons(kind, chapter, start_node, start_offset, end_node, end_offset, _, _, _, _, _, _, _, _, _, rest) => let
      val () = (if _is_highlight(kind) then (if chapter = shown_chapter then
        (if start_node >= 0 then (if end_node >= 0 then let
           val @(start_id, start_id_len) = nid_pad3("c", start_node)
           val @(end_id, end_id_len) = nid_pad3("c", end_node)
           val @(start_frozen, start_bytes) = $A.freeze<byte>(start_id)
           val @(end_frozen, end_bytes) = $A.freeze<byte>(end_id)
           val () = $BDOM.mark_range(_mark_number(_mark_set(kind)), start_bytes, start_id_len, start_offset, end_bytes, end_id_len, end_offset)
           val () = release_bytes(end_frozen, end_bytes)
         in release_bytes(start_frozen, start_bytes) end else ()) else ()) else ()) else ())
      val () = _marks(rest, shown_chapter)
      prval () = fold@(annotations)
    in end

(* ============================================================
   A corrected file takes the book's place (quire#425)
   ============================================================ *)

(* Where annotations move to: by the map from the old file's chapters to
   the new file's (a replace), or, for the chapter shown, away from the
   book's chapters when the chapter has not the nodes they name (it was
   rendered with content_count of them) *)
datavtype relocation =
  | RelocateByMap of chapter_map
  | RelocateByNodes of (int, int)

fn _relocation_free (rule: relocation): void =
  case+ rule of
  | ~RelocateByMap(map) => chapter_map_free(map)
  | ~RelocateByNodes(_, _) => ()

(* The chapter an annotation of chapter, from start_node to end_node, is
   kept under by rule: its own when it keeps its place, else LOST_CHAPTER
   and the chapter it was in. An annotation already lost stays so. *)
fn _destination (rule: !relocation, chapter: Int, start_node: Int, end_node: Int): Int =
  if chapter < 0 then chapter
  else if _is_lost(chapter) then chapter
  else
    case+ rule of
    | RelocateByMap(map) => let
        val found = chapter_map_target(map, chapter)
      in if found >= 0 then found else LOST_CHAPTER + chapter end
    | RelocateByNodes(shown_chapter, content_count) =>
      if chapter <> shown_chapter then chapter
      else if content_count <= 0 then chapter
      else if start_node >= content_count then LOST_CHAPTER + chapter
      else if end_node >= content_count then LOST_CHAPTER + chapter
      else chapter

(* annotations, each kept where rule says, put in order onto built; an
   annotation that moves has its old id deleted now (sync passes the
   move on as a deletion and a new annotation), and how many moved is
   counted from moved *)
fun _relocate {count:nat}{built_count:nat}{tomb_count:nat} .<count>.
  (annotations: annotations(count), rule: !relocation, built: annotations(built_count), built_count: int built_count,
   tombs: tombs(tomb_count), moved: int)
  : [total,tombs_total:nat] @(annotations(total), int total, tombs(tombs_total), int) =
  case+ annotations of
  | ~annotations_nil() => @(built, built_count, tombs, moved)
  | ~annotations_cons(kind, chapter, start_node, start_offset, end_node, end_offset, page, made_at, modified, text, text_len, note, note_len, label, label_len, rest) => let
      val destination = _destination(rule, chapter, start_node, end_node)
      val moves = (destination <> chapter): bool
      val tombs_after = (if moves then let
          val @(id_high, id_low) = _id_of(kind, chapter, start_node, start_offset, end_node, end_offset, made_at)
        in _tomb_put(tombs, id_high, id_low, stamp_now()) end
        else tombs): [total:nat] tombs(total)
      val inserted = _insert(kind, destination, start_node, start_offset, end_node, end_offset, page, made_at, modified, text, text_len, note, note_len, label, label_len, built)
    in _relocate(rest, rule, inserted, built_count + 1, tombs_after, (if moves then moved + 1 else moved)) end

(* The annotations of the book (id_high, id_low), kept in a record, moved
   by map (consumed) from the chapters of an old file to those of the new
   one: one that has no chapter in the new file is kept under
   LOST_CHAPTER. The promise resolves with how many moved (0 when the
   record has none or could not be read, which is kept as it is) *)
#pub fn annot_reanchor (id_high: Int, id_low: Int, map: chapter_map): $P.promise(int, $P.Chained)

implement annot_reanchor (id_high, id_low, map) =
  $P.and_then<stored_content><int>(stored_record_content(AnnotationsStored(id_high, id_low)), llam(found) =>
    case+ found of
    | ~NoStoredContent() => let
        val () = chapter_map_free(map)
      in $P.ret<int>(0) end
    (* notes that could not be read are kept as they are, as everywhere *)
    | ~ContentUnreadable() => let
        val () = chapter_map_free(map)
      in $P.ret<int>(0) end
    | ~StoredContent(owner, stored, stored_size) => let
        val @(annotations, count, tombs, not_known) = _parse_record(stored, stored_size)
        val () = piece_free(owner, stored)
        val rule = RelocateByMap(map)
        val @(relocated, _, relocated_tombs, moved) = _relocate(annotations, rule, annotations_nil(), 0, tombs, 0)
        val () = _relocation_free(rule)
        (* notes of a kind not known are kept as they are too *)
        val moved = (if not_known > 0 then 0 else moved): int
        val () = (if moved > 0 then _store(id_high, id_low, relocated, relocated_tombs) else ())
        val () = annotations_free(relocated)
        val () = _tombs_free(relocated_tombs)
      in $P.ret<int>(moved) end)

(* The chapter the reader is in (from 0) *)
fn _chapter (): [chapter:nat] int chapter =
  case+ reading_get() of @(_, _, chapter, _) => (if chapter > 0 then chapter - 1 else 0)

(* The chapter shown has content_count content nodes: an annotation of
   it that names a node past them is not found in this version of the
   book, and is kept under LOST_CHAPTER, with its text and its note *)
#pub fn annot_chapter_shown (content_count: int): void

implement annot_chapter_shown (content_count) =
  if ~_changeable() then ()
  else let
    val+ ~AnnotationsCell(annotations, _) = _take()
    val rule = RelocateByNodes(_chapter(), content_count)
    val @(relocated, relocated_count, relocated_tombs, moved) = _relocate(annotations, rule, annotations_nil(), 0, _tombs_take(), 0)
    val () = _relocation_free(rule)
    val () = _put(AnnotationsCell(relocated, relocated_count))
    val () = _tombs_put(relocated_tombs)
  in if moved > 0 then _save() else () end

(* Shows the highlights of the chapter shown *)
#pub fn annot_marks (): void

implement annot_marks () = let
  val () = $BDOM.clear_marks(_mark_number(YellowMarks()))
  val () = $BDOM.clear_marks(_mark_number(OrangeMarks()))
  val () = $BDOM.clear_marks(_mark_number(UnderlineMarks()))
  val cell = _take()
  val+ @AnnotationsCell(annotations, _) = cell
  val () = _marks(annotations, _chapter())
  prval () = fold@(cell)
in _put(cell) end

(* Whether content node node is on the page shown; one that is not in
   the page, or is held back, is on none (content_measure) *)
fn _on_page (node: Int): bool =
  if node < 0 then false
  else if ~content_measure(node) then false
  else let
    val node_x = $DR.get_measure_x()
    val () = ui_measure("page")
    val page_x = $DR.get_measure_x()
    val page_width = $DR.get_measure_w()
  in if node_x >= page_x then node_x < page_x + page_width else false end

(* The page shown *)
fn _page (): int = case+ reading_get() of @(page, _, _, _) => page

(* The index of the bookmark of the page shown, or -1 *)
fun _bookmark_here {count:nat} .<count>. (annotations: !annotations(count), shown_chapter: int, i: int): int =
  case+ annotations of
  | annotations_nil() => ~1
  | @annotations_cons(kind, chapter, start_node, _, _, _, page, _, _, _, _, _, _, _, _, rest) =>
    if (if _is_bookmark(kind) then (if chapter = shown_chapter then (if start_node >= 0 then _on_page(start_node) else page = _page()) else false) else false) then let
      prval () = fold@(annotations)
    in i end
    else let
      val found = _bookmark_here(rest, shown_chapter, i + 1)
      prval () = fold@(annotations)
    in found end

fn _here (): int = let
  val cell = _take()
  val+ @AnnotationsCell(annotations, _) = cell
  val found = _bookmark_here(annotations, _chapter(), 0)
  prval () = fold@(cell)
  val () = _put(cell)
in found end

(* Whether the page shown has a bookmark *)
datatype bookmark_state = Marked | Unmarked

fn _state_here (): bookmark_state = if _here() >= 0 then Marked() else Unmarked()

(* The bookmark button: "added" when the page shown has a bookmark, and
   the mark in the page's corner, which shows once the bars hide (Kindle
   and Kobo draw it there; #388) *)
#pub fn annot_star (): void

implement annot_star () =
  case+ _state_here() of
  | Marked() => let
      val () = ui_icon_set("bookmark-button", IcBookmarked)
      val () = ui_attr("bookmark-mark", AClass, "bmk bmk-on")
    in ui_attr("bookmark-button", APressed, "true") end
  | Unmarked() => let
      val () = ui_icon_set("bookmark-button", IcBookmark)
      val () = ui_attr("bookmark-mark", AClass, "bmk")
    in ui_attr("bookmark-button", APressed, "false") end

(* annotations without its i-th annotation, after before, which is in reverse *)
fun _remove {before_count,count:nat} .<count>.
  (before: annotations(before_count), before_count: int before_count, annotations: annotations(count), i: int, count: int count)
  : [kept_count:nat] @(annotations(kept_count), int kept_count) =
  case+ annotations of
  | ~annotations_nil() => @(_in_order_before(before, annotations_nil()), before_count)
  | ~annotations_cons(kind, chapter, start_node, start_offset, end_node, end_offset, page, made_at, modified, text, text_len, note, note_len, label, label_len, rest) =>
    if i = 0 then let
      val () = $A.free<byte>(text)
      val () = $A.free<byte>(note)
      val () = $A.free<byte>(label)
    in @(_in_order_before(before, rest), before_count + count - 1) end
    else _remove(annotations_cons(kind, chapter, start_node, start_offset, end_node, end_offset, page, made_at, modified, text, text_len, note, note_len, label, label_len, before), before_count + 1, rest, i - 1, count - 1)

(* The id of annotation i of annotations, when there is one *)
fun _id_at {count:nat} .<count>. (annotations: !annotations(count), i: int): @(bool, Int, Int) =
  case+ annotations of
  | annotations_nil() => @(false, 0, 0)
  | @annotations_cons(kind, chapter, start_node, start_offset, end_node, end_offset, _, made_at, _, _, _, _, _, _, _, rest) =>
    if i = 0 then let
      val @(id_high, id_low) = _id_of(kind, chapter, start_node, start_offset, end_node, end_offset, made_at)
      prval () = fold@(annotations)
    in @(true, id_high, id_low) end
    else let
      val found = _id_at(rest, i - 1)
      prval () = fold@(annotations)
    in found end

(* Annotation index, about to be deleted: its deletion, dated now, kept
   for sync to pass on *)
fn _deleting (index: int): void = let
  val cell = _take()
  val+ @AnnotationsCell(annotations, _) = cell
  val @(found, id_high, id_low) = _id_at(annotations, index)
  prval () = fold@(cell)
  val () = _put(cell)
in if found then _tombs_put(_tomb_put(_tombs_take(), id_high, id_low, stamp_now())) else () end

fn _delete (index: int): void = let
  val () = _deleting(index)
  val+ ~AnnotationsCell(annotations, count) = _take()
  val @(kept, kept_count) = _remove(annotations_nil(), 0, annotations, index, count)
  val () = _put(AnnotationsCell(kept, kept_count))
in _save() end

(* out[0, count) := the blob's first count bytes *)
fn _blob_read {blob_size:nat}{l:agz}{n:pos}{count:nat | count <= blob_size; count <= n} (blob: !$BD.dblob(blob_size), out: !$A.arr(byte, l, n), count: int count): void =
  if count > 0 then $BD.blob_read(blob, 0, out, count) else ()

(* text_len, or less, so that text[0, text_len) ends before a
   character's start *)
fn _utf8_cut {l:agz}{n:pos}{text_len:nat | text_len < n} (text: !$A.arr(byte, l, n), text_len: int text_len): [cut_len:nat | cut_len <= text_len] int cut_len =
  if text_len <= 0 then 0
  else if $AR.band_int_int(byte2int0($A.get<byte>(text, text_len)), 192) <> 128 then text_len
  else if text_len >= 2 then (if $AR.band_int_int(byte2int0($A.get<byte>(text, text_len - 1)), 192) <> 128 then text_len - 1
    else if $AR.band_int_int(byte2int0($A.get<byte>(text, text_len - 2)), 192) <> 128 then text_len - 2
    else if text_len >= 3 then text_len - 3 else 0)
  else 0

(* The first bytes of a blob's text (at most most of them, cut before
   a UTF-8 character's start) in a new array of most + 1 bytes, with
   their count *)
fn _blob_text {blob_size:nat}{most:pos | most <= 2000} (blob: $BD.dblob(blob_size), most: int most): [l:agz][text_len:nat | text_len <= most] @($A.arr(byte, l, most + 1), int text_len) = let
  val blob_len = $BD.blob_len(blob)
  val read_len = (if blob_len < most then blob_len else most): [read_len:nat | read_len <= most; read_len <= blob_size] int read_len
  val text = $A.alloc<byte>(most + 1)
  val () = _blob_read(blob, text, read_len)
  val () = $BD.blob_free(blob)
  val text_len = _utf8_cut(text, read_len)
in @(text, text_len) end

(* The first words of content node node *)
fn _node_words (node: Int): [l:agz][words_len:nat | words_len <= 120] @($A.arr(byte, l, 121), int words_len) =
  if node < 0 then let val empty = $A.alloc<byte>(121) in @(empty, 0) end
  else let
    val @(node_id, node_id_len) = nid_pad3("c", node)
    val @(node_frozen, node_bytes) = $A.freeze<byte>(node_id)
    val content = $DR.read_text_content(node_bytes, node_id_len)
    val () = release_bytes(node_frozen, node_bytes)
  in
    case+ content of
    | ~$R.none() => let val empty = $A.alloc<byte>(121) in @(empty, 0) end
    | ~$R.some(blob) => _blob_text(blob, 120)
  end

(* An annotation made now put among the open book's *)
fn _put_new {text_loc,note_loc:agz}{text_len:nat | text_len <= TEXT_MAX}{note_len:nat | note_len <= NOTE_MAX}
  (kind: annotation_kind, chapter: Int, start_node: Int, start_offset: Int, end_node: Int, end_offset: Int, page: Int,
   text: $A.arr(byte, text_loc, text_len + 1), text_len: int text_len, note: $A.arr(byte, note_loc, note_len + 1), note_len: int note_len): void = let
  val+ ~AnnotationsCell(annotations, count) = _take()
  (* made on the page shown, it keeps that page's print page *)
  val @(label, label_len) = _print_page_copy()
  val () = _put(AnnotationsCell(_insert(kind, chapter, start_node, start_offset, end_node, end_offset, page, $TM.epoch_minutes(), stamp_now(), text, text_len, note, note_len, label, label_len, annotations), count + 1))
in _save() end

(* One more annotation, unless the book has as many as are added to one here (keyword: annotation-count) *)
fn _add {text_loc,note_loc:agz}{text_len:nat | text_len <= TEXT_MAX}{note_len:nat | note_len <= NOTE_MAX}
  (kind: annotation_kind, chapter: Int, start_node: Int, start_offset: Int, end_node: Int, end_offset: Int, page: Int,
   text: $A.arr(byte, text_loc, text_len + 1), text_len: int text_len, note: $A.arr(byte, note_loc, note_len + 1), note_len: int note_len): void =
  if annot_count() >= ANNOTATIONS_MAX then let
    val () = $A.free<byte>(text)
  in $A.free<byte>(note) end
  else _put_new(kind, chapter, start_node, start_offset, end_node, end_offset, page, text, text_len, note, note_len)

(* The page shown's bookmark: removed when it has one, else added, at
   content node anchor (the page's top) *)
#pub fn annot_bookmark_toggle (anchor: Int): void

implement annot_bookmark_toggle (anchor) = let
  val index = _here()
in
  if ~_changeable() then ()
  else if index >= 0 then let
    val () = _delete(index)
  in annot_star() end
  else let
    val page = (case+ reading_get() of @(shown_page, _, _, _) => shown_page): Int
    val @(words, words_len) = _node_words(anchor)
    val words_copy = _copy_prefix(words, words_len)
    val () = $A.free<byte>(words)
    val () = _add(Bookmark(), _chapter(), anchor, 0, anchor, 0, page, words_copy, words_len, $A.alloc<byte>(1), 0)
  in annot_star() end
end

(* The number of a content node id id[0, id_len) ("c" and digits), or
   -1 *)
fn _node_number {blob_size:nat} (blob: $BD.dblob(blob_size)): [number:int | number >= ~1] int number = let
  val id_len = $BD.blob_len(blob)
in
  if id_len <= 1 then let val () = $BD.blob_free(blob) in ~1 end
  else if id_len > 16 then let val () = $BD.blob_free(blob) in ~1 end
  else let
    val id = $A.alloc<byte>(id_len)
    val () = $BD.blob_read(blob, 0, id, id_len)
    val () = $BD.blob_free(blob)
    val @(id_frozen, id_bytes) = $A.freeze<byte>(id)
    val number = nid_parse(id_bytes, id_len, 0, "c")
    val () = release_bytes(id_frozen, id_bytes)
  in number end
end

fn _node_number_of (selected: $R.option([blob_size:nat] $BD.dblob(blob_size))): [number:int | number >= ~1] int number =
  case+ selected of
  | ~$R.none() => ~1
  | ~$R.some(blob) => _node_number(blob)

(* The index of the annotation at chapter chapter, node start_node,
   offset start_offset *)
fn _index_of (chapter: Int, start_node: Int, start_offset: Int): int = let
  fun find {count:nat} .<count>. (annotations: !annotations(count), i: int): int =
    case+ annotations of
    | annotations_nil() => ~1
    | @annotations_cons(_, entry_chapter, node, offset, _, _, _, _, _, _, _, _, _, _, _, rest) =>
      if (if entry_chapter = chapter then (if node = start_node then offset = start_offset else false) else false) then let
        prval () = fold@(annotations)
      in i end
      else let
        val found = find(rest, i + 1)
        prval () = fold@(annotations)
      in found end
  val cell = _take()
  val+ @AnnotationsCell(annotations, _) = cell
  val found = find(annotations, 0)
  prval () = fold@(cell)
  val () = _put(cell)
in found end

fun _note_at {count:nat} .<count>. (annotations: !annotations(count), i: int): [l:agz][note_len:nat | note_len <= NOTE_MAX] @($A.arr(byte, l, note_len + 1), int note_len) =
  case+ annotations of
  | annotations_nil() => let val empty = $A.alloc<byte>(1) in @(empty, 0) end
  | @annotations_cons(_, _, _, _, _, _, _, _, _, _, _, note, note_len, _, _, rest) =>
    if i = 0 then let
      val note_copy = _copy_prefix(note, note_len)
      val copy_len = note_len
      prval () = fold@(annotations)
    in @(note_copy, copy_len) end
    else let
      val found = _note_at(rest, i - 1)
      prval () = fold@(annotations)
    in found end


(* ============================================================
   Tapping a highlight selects it (quire#428)
   ============================================================ *)

(* The highlight a tap selected: its chapter, start node and start
   offset (a node of -1 when none), kept until the selection ends or
   Highlight replaces it. It is found again by these when it is used,
   never by an index, which an insertion or a deletion moves *)
val _tapped_chapter = ref<Int>(0)
val _tapped_node = ref<Int>(~1)
val _tapped_offset = ref<Int>(0)

(* Whether the last annot_highlight replaced the range of a highlight
   the reader had tapped, instead of making a new one *)
val _replaced = ref<bool>(false)

(* The tapped highlight is forgotten: the selection it made has ended *)
#pub fn annot_tap_forget (): void
implement annot_tap_forget () = !_tapped_node := ~1

(* Whether the last annot_highlight replaced a tapped highlight's range *)
#pub fn annot_replaced (): bool
implement annot_replaced () = !_replaced

(* Whether (node_a, offset_a) is at or before (node_b, offset_b) *)
fn _at_or_before (node_a: int, offset_a: int, node_b: int, offset_b: int): bool =
  if node_a < node_b then true
  else if node_a = node_b then offset_a <= offset_b
  else false

(* The first highlight of chapter shown_chapter that holds the point
   (node, offset): from its start up to, not including, its end. Its
   range is returned with whether there is one *)
fun _holding {count:nat} .<count>. (annotations: !annotations(count), shown_chapter: int, node: int, offset: int): @(bool, Int, Int, Int, Int) =
  case+ annotations of
  | annotations_nil() => @(false, 0, 0, 0, 0)
  | @annotations_cons(kind, chapter, start_node, start_offset, end_node, end_offset, _, _, _, _, _, _, _, _, _, rest) =>
    if (if _is_highlight(kind) then (if chapter = shown_chapter then (if start_node >= 0 then (if _at_or_before(start_node, start_offset, node, offset) then ~_at_or_before(end_node, end_offset, node, offset) else false) else false) else false) else false) then let
      val range = @(true, start_node, start_offset, end_node, end_offset)
      prval () = fold@(annotations)
    in range end
    else let
      val found = _holding(rest, shown_chapter, node, offset)
      prval () = fold@(annotations)
    in found end

(* The range from offset start_offset of content node start_node's text
   to offset end_offset of end_node's, made the selection *)
fn _select_range (start_node: Int, start_offset: Int, end_node: Int, end_offset: Int): $DR.range_selection =
  if start_node < 0 then $DR.NoSuchElement()
  else if end_node < 0 then $DR.NoSuchElement()
  else let
    val @(start_id, start_id_len) = nid_pad3("c", start_node)
    val @(end_id, end_id_len) = nid_pad3("c", end_node)
    val @(start_frozen, start_bytes) = $A.freeze<byte>(start_id)
    val @(end_frozen, end_bytes) = $A.freeze<byte>(end_id)
    val selected = $DR.select_range(start_bytes, start_id_len, start_offset, end_bytes, end_id_len, end_offset)
    val () = release_bytes(end_frozen, end_bytes)
    val () = release_bytes(start_frozen, start_bytes)
  in selected end

(* A tap on content node node, at offset offset of its text: when it
   is on a highlight of the chapter shown, that highlight is the
   selection (so the selection toolbar is up with it) and is
   remembered, and the answer is true: the tap is the highlight's. A
   selection the browser refuses is said, and the tap is still the
   highlight's *)
#pub fn annot_tap_select (node: int, offset: int): bool

implement annot_tap_select (node, offset) =
  if ~$DR.selection_available() then false
  else if node < 0 then false
  else let
    val shown_chapter = _chapter()
    val cell = _take()
    val+ @AnnotationsCell(annotations, _) = cell
    val @(found, start_node, start_offset, end_node, end_offset) = _holding(annotations, shown_chapter, node, offset)
    prval () = fold@(cell)
    val () = _put(cell)
  in
    if ~found then false
    else (case+ _select_range(start_node, start_offset, end_node, end_offset) of
      | $DR.RangeSelected() => let
          val () = !_tapped_chapter := shown_chapter
          val () = !_tapped_node := start_node
          val () = !_tapped_offset := start_offset
        in true end
      | $DR.NoSuchElement() => let val () = notice_say(HighlightNotSelected()) in true end
      | $DR.SelectionRefused() => let val () = notice_say(HighlightNotSelected()) in true end)
  end

(* The selection is ended; said when the platform cannot *)
#pub fn annot_selection_end (): void

implement annot_selection_end () =
  case+ $DR.clear_selection() of
  | $DR.SelectionCleared() => ()
  | $DR.SelectionUnavailable() => notice_say(SelectionNotEnded())

(* Annotation index's kind, chapter, range and page; false when there
   is no annotation index *)
fun _range_at {count:nat} .<count>. (annotations: !annotations(count), i: int): @(bool, annotation_kind, Int, Int, Int, Int, Int, Int) =
  case+ annotations of
  | annotations_nil() => @(false, Bookmark(), 0, 0, 0, 0, 0, 0)
  | @annotations_cons(kind, chapter, start_node, start_offset, end_node, end_offset, page, _, _, _, _, _, _, _, _, rest) =>
    if i = 0 then let
      val range = @(true, kind, chapter, start_node, start_offset, end_node, end_offset, page)
      prval () = fold@(annotations)
    in range end
    else let
      val found = _range_at(rest, i - 1)
      prval () = fold@(annotations)
    in found end

fun _text_at {count:nat} .<count>. (annotations: !annotations(count), i: int): [l:agz][text_len:nat | text_len <= TEXT_MAX] @($A.arr(byte, l, text_len + 1), int text_len) =
  case+ annotations of
  | annotations_nil() => let val empty = $A.alloc<byte>(1) in @(empty, 0) end
  | @annotations_cons(_, _, _, _, _, _, _, _, _, text, text_len, _, _, _, _, rest) =>
    if i = 0 then let
      val text_copy = _copy_prefix(text, text_len)
      val copy_len = text_len
      prval () = fold@(annotations)
    in @(text_copy, copy_len) end
    else let
      val found = _text_at(rest, i - 1)
      prval () = fold@(annotations)
    in found end

(* Annotation index given the range [start, end) in kind, with text as
   its quoted text and its note kept: the old one is deleted and the new
   one added, so sync passes on one deletion and one new annotation *)
fn _reshape {text_loc:agz}{text_len:nat | text_len <= TEXT_MAX}
  (index: int, kind: annotation_kind, chapter: Int, start_node: Int, start_offset: Int, end_node: Int, end_offset: Int, page: Int,
   text: $A.arr(byte, text_loc, text_len + 1), text_len: int text_len): void = let
  val cell = _take()
  val+ @AnnotationsCell(annotations, _) = cell
  val @(note, note_len) = _note_at(annotations, index)
  prval () = fold@(cell)
  val () = _put(cell)
  val () = _delete(index)
  val () = _put_new(kind, chapter, start_node, start_offset, end_node, end_offset, page, text, text_len, note, note_len)
in annot_marks() end

(* The highlight the tap selected, as an index: when it is still there
   and the selection (start_node ... end_offset) overlaps it, else -1.
   The selection a handle took elsewhere is a new highlight *)
fn _tapped_find (chapter: Int, start_node: Int, start_offset: Int, end_node: Int, end_offset: Int): int =
  if !_tapped_node < 0 then ~1
  else if !_tapped_chapter <> chapter then ~1
  else let
    val index = _index_of(chapter, !_tapped_node, !_tapped_offset)
    val cell = _take()
    val+ @AnnotationsCell(annotations, _) = cell
    val @(found, kind, _, old_start_node, old_start_offset, old_end_node, old_end_offset, _) = _range_at(annotations, index)
    prval () = fold@(cell)
    val () = _put(cell)
  in
    if index < 0 then ~1
    else if ~found then ~1
    else if ~_is_highlight(kind) then ~1
    else if _at_or_before(end_node, end_offset, old_start_node, old_start_offset) then ~1
    else if _at_or_before(old_end_node, old_end_offset, start_node, start_offset) then ~1
    else index
  end

(* Highlight index's range replaced by the selection's, its note kept,
   and an Undo offered that puts the old range back *)
fn _replace_range {text_loc:agz}{text_len:nat | text_len <= TEXT_MAX}
  (index: int, style: highlight_style, chapter: Int, start_node: Int, start_offset: Int, end_node: Int, end_offset: Int, page: Int,
   text: $A.arr(byte, text_loc, text_len + 1), text_len: int text_len): void = let
  val cell = _take()
  val+ @AnnotationsCell(annotations, _) = cell
  val @(_, old_kind, _, old_start_node, old_start_offset, old_end_node, old_end_offset, old_page) = _range_at(annotations, index)
  val @(old_text, old_text_len) = _text_at(annotations, index)
  prval () = fold@(cell)
  val () = _put(cell)
  val () = _reshape(index, _highlight_of(style), chapter, start_node, start_offset, end_node, end_offset, page, text, text_len)
in
  $P.finish<settled>(undo_offer(HighlightRangeChanged()), llam(how) =>
    case+ how of
    | Undone() => let
        (* the highlight, found by the range it has now *)
        val now = _index_of(chapter, start_node, start_offset)
      in
        if (if now >= 0 then _changeable() else false) then let
          val () = _reshape(now, old_kind, chapter, old_start_node, old_start_offset, old_end_node, old_end_offset, old_page, old_text, old_text_len)
        in annot_star() end
        else $A.free<byte>(old_text)
      end
    | Final() => $A.free<byte>(old_text))
end

(* The selection, as a highlight of the chapter shown in style: its index, or -1 when nothing is
   selected in the chapter's text *)
#pub fn annot_highlight (style: highlight_style): int

implement annot_highlight (style) = let
  val () = !_replaced := false
  val @(start_blob, end_blob) = $DR.get_selection_range()
  val start_offset = $DR.get_measure_x()
  val end_offset = $DR.get_measure_y()
  val start_node = _node_number_of(start_blob)
  val end_node = _node_number_of(end_blob)
in
  if ~_changeable() then ~1
  else if start_node < 0 then ~1
  else if end_node < 0 then ~1
  else if (if start_node = end_node then start_offset >= end_offset else start_node > end_node) then ~1
  else (case+ $DR.get_selection_text() of
    | ~$R.none() => ~1
    | ~$R.some(blob) => let
        val @(selected, text_len) = _blob_text(blob, TEXT_MAX)
        val text = _copy_prefix(selected, text_len)
        val () = $A.free<byte>(selected)
        val chapter = _chapter()
        val page = (case+ reading_get() of @(shown_page, _, _, _) => shown_page): Int
        (* a highlight the reader tapped, then took to another range,
           is changed, not added to (quire#428) *)
        val tapped = _tapped_find(chapter, start_node, start_offset, end_node, end_offset)
        val () = annot_tap_forget()
      in
        if tapped >= 0 then let
          val () = !_replaced := true
          val () = _replace_range(tapped, style, chapter, start_node, start_offset, end_node, end_offset, page, text, text_len)
        in _index_of(chapter, start_node, start_offset) end
        else let
          val () = _add(_highlight_of(style), chapter, start_node, start_offset, end_node, end_offset, page, text, text_len, $A.alloc<byte>(1), 0)
          val () = annot_marks()
        in _index_of(chapter, start_node, start_offset) end
      end)
end

(* Whether the selection starts in the chapter's text (a content node of
   the page), not in a note's popup, a field or a panel: only then can it
   be made a highlight (quire#428) *)
#pub fn annot_selection_in_page (): bool

implement annot_selection_in_page () = let
  val @(start_blob, end_blob) = $DR.get_selection_range()
  val start_node = _node_number_of(start_blob)
  (* the end is only freed: a selection that ends at an element's edge
     (a triple click) still starts in the text *)
  val _ = _node_number_of(end_blob)
in start_node >= 0 end

(* ============================================================
   The sentence of a selection (keyword: vocabulary)
   ============================================================ *)

fn _is_continuation (code: int): bool = $AR.band_int_int(code, 192) = 128

(* The first place at or after at, in text[0, len), where a character begins (keyword: vocabulary) *)
fun _forward_to_start {l:agz}{n:pos}{len:nat | len <= n}{at:nat | at <= len} .<len - at>.
  (text: !$A.arr(byte, l, n), len: int len, at: int at): [start:nat | at <= start; start <= len] int start =
  if at >= len then len
  else if _is_continuation(byte2int0($A.get<byte>(text, at))) then _forward_to_start(text, len, at + 1)
  else at

(* The last place at or before at, in text[0, len), where a character begins (keyword: vocabulary) *)
fun _backward_to_start {l:agz}{n:pos}{len:nat | len <= n}{at:nat | at <= len} .<at>.
  (text: !$A.arr(byte, l, n), len: int len, at: int at): [start:nat | start <= at] int start =
  if at <= 0 then 0
  else if at >= len then at
  else if _is_continuation(byte2int0($A.get<byte>(text, at))) then _backward_to_start(text, len, at - 1)
  else at

(* The byte place of the units-th UTF-16 unit of text[0, len) (JavaScript's offsets), counted from at (keyword: vocabulary) *)
fun _bytes_for_units {l:agz}{n:pos}{len:nat | len <= n}{at:nat | at <= len} .<len - at>.
  (text: !$A.arr(byte, l, n), len: int len, at: int at, units: int): [stop:nat | at <= stop; stop <= len] int stop =
  if at >= len then len
  else if units <= 0 then at
  else let
    val lead = byte2int0($A.get<byte>(text, at))
    val step = (if lead >= 240 then 2 else 1): int
    val next = _forward_to_start(text, len, at + 1)
  in _bytes_for_units(text, len, next, units - step) end

fn _is_white (code: int): bool = code <= 32

fun _skip_white {l:agz}{n:pos}{len:nat | len <= n}{at:nat | at <= len} .<len - at>.
  (text: !$A.arr(byte, l, n), len: int len, at: int at): [start:nat | at <= start; start <= len] int start =
  if at >= len then len
  else if _is_white(byte2int0($A.get<byte>(text, at))) then _skip_white(text, len, at + 1)
  else at

fun _trim_white {l:agz}{n:pos}{len:nat | len <= n}{start:nat}{stop:nat | start <= stop; stop <= len} .<stop - start>.
  (text: !$A.arr(byte, l, n), len: int len, start: int start, stop: int stop): [last:nat | start <= last; last <= stop] int last =
  if stop <= start then start
  else if _is_white(byte2int0($A.get<byte>(text, stop - 1))) then _trim_white(text, len, start, stop - 1)
  else stop

(* The start and the end of the sentence that holds byte place place, of the sentences the segmenter found (keyword: vocabulary) *)
fun _sentence_around {n:pos}{first:nat | first <= n} .<n - first>.
  (starts: $SP.sentences(n, first), n: int n, place: Int, start: Int): @(Int, Int) =
  case+ starts of
  | ~$SP.SentencesEnd() => @(start, n)
  | ~$SP.Sentence(at, rest) =>
    if at > place then let val () = $SP.sentences_free(rest) in @(start, at) end
    else _sentence_around(rest, n, place, at)

fun _copy_range {l,out_l:agz}{n:pos}{count:nat}{from:nat | from + count <= n}{i:nat | i <= count} .<count - i>.
  (text: !$A.arr(byte, l, n), from: int from, count: int count, out: !$A.arr(byte, out_l, 511), i: int i): void =
  if i >= count then ()
  else if i >= 511 then ()
  else let
    val () = $A.set<byte>(out, i, $A.get<byte>(text, from + i))
  in _copy_range(text, from, count, out, i + 1) end

(* The sentence text[start, stop) in a new array (keyword: vocabulary) *)
fn _sentence_text {l:agz}{n:pos}{len:nat | len <= n}
  (text: !$A.arr(byte, l, n), len: int len, start_at: Int, stop_at: Int, place: Int): [out_l:agz][count:nat | count <= 510] @($A.arr(byte, out_l, 511), int count) = let
  val [start:int] start = (if start_at < 0 then 0 else if start_at > len then len else start_at): [start:nat | start <= len] int start
  val [stop:int] stop = (if stop_at < start then start else if stop_at > len then len else stop_at): [stop:nat | start <= stop; stop <= len] int stop
  val skipped = _skip_white(text, len, start)
  val [first:int] first = (if skipped > stop then stop else skipped): [first:nat | start <= first; first <= stop] int first
  val last = _trim_white(text, len, first, stop)
  val out = $A.alloc<byte>(511)
in
  if last - first <= 510 then let
    val count = last - first
    val () = _copy_range(text, first, count, out, 0)
  in @(out, count) end
  else let
    val wanted = (if place - 200 > first then place - 200 else first): [w:nat] int w
    val clipped = (if wanted > last then last else wanted): [wanted:nat | wanted <= len] int wanted
    val [from:int] from = _forward_to_start(text, len, clipped)
    val [bound:int] bound = (if from + 510 > last then last else from + 510): [bound:nat | bound <= len; bound <= from + 510] int bound
    val till = _backward_to_start(text, len, bound)
  in
    if till <= from then @(out, 0)
    else let
      val count = till - from
      val () = _copy_range(text, from, count, out, 0)
    in @(out, count) end
  end
end

(* Where a selection starts and the sentence it starts in (keyword: vocabulary) *)
#pub datavtype selection_place =
  | {l:agz}{n:nat | n <= 510} SelectionPlace of (Int, Int, Int, $A.arr(byte, l, 511), int n)
  | NoSelectionPlace of ()

#pub fun selection_place_free (place: selection_place): void
implement selection_place_free (place) =
  case+ place of
  | ~SelectionPlace(_, _, _, sentence, _) => $A.free<byte>(sentence)
  | ~NoSelectionPlace() => ()

(* A blob's text read into text, when it fits: its length, else 0 (keyword: vocabulary) *)
fn _blob_fits {blob_size:nat}{l:agz}{most:pos} (blob: $BD.dblob(blob_size), text: !$A.arr(byte, l, most), most: int most): [count:nat | count <= most] int count = let
  val blob_len = $BD.blob_len(blob)
in
  if blob_len > most then let val () = $BD.blob_free(blob) in 0 end
  else let
    val read_len = (if blob_len < most then blob_len else most): [read_len:nat | read_len <= most; read_len <= blob_size] int read_len
    val () = _blob_read(blob, text, read_len)
    val () = $BD.blob_free(blob)
  in read_len end
end

(* The text of content node node, up to most bytes; none when it has no text or more (keyword: vocabulary) *)
fn _node_text {node:nat}{most:pos | most <= 65536} (node: int node, most: int most): [l:agz][text_len:nat | text_len <= most] @($A.arr(byte, l, most), int text_len) = let
  val @(node_id, node_id_len) = nid_pad3("c", node)
  val @(node_frozen, node_bytes) = $A.freeze<byte>(node_id)
  val content = $DR.read_text_content(node_bytes, node_id_len)
  val () = release_bytes(node_frozen, node_bytes)
  val text = $A.alloc<byte>(most)
in
  case+ content of
  | ~$R.none() => @(text, 0)
  | ~$R.some(blob) => let val count = _blob_fits(blob, text, most) in @(text, count) end
end

(* The chapter, content node and UTF-16 offset the selection starts at (keyword: vocabulary) *)
#pub fn annot_selection_place {lang_loc:agz}{lang_len:nat | lang_len <= 36} (lang: $A.arr(byte, lang_loc, 36), lang_len: int lang_len): selection_place

implement annot_selection_place (lang, lang_len) = let
  val @(start_blob, end_blob) = $DR.get_selection_range()
  val offset = $DR.get_measure_x()
  val node = _node_number_of(start_blob)
  val _ = _node_number_of(end_blob)
in
  if node < 0 then let val () = $A.free<byte>(lang) in NoSelectionPlace() end
  else let
    val @(text, text_len) = _node_text(node, 65536)
    val chapter = _chapter()
  in
    if text_len <= 0 then let
      val () = $A.free<byte>(text)
      val () = $A.free<byte>(lang)
    in SelectionPlace(chapter, node, offset, $A.alloc<byte>(511), 0) end
    else let
      val place = _bytes_for_units(text, text_len, 0, offset)
      val @(text_frozen, text_bytes) = $A.freeze<byte>(text)
      val @(lang_frozen, lang_bytes) = $A.freeze<byte>(lang)
      val @(used, rest) = $A.borrow_split<byte>(text_frozen, text_bytes, text_len)
      val segmented = $SP.segment_sentences(used, text_len, lang_bytes, lang_len)
      val () = release_bytes(lang_frozen, lang_bytes)
      val text_bytes = $A.borrow_join<byte>(text_frozen, used, rest)
      val () = $A.drop<byte>(text_frozen, text_bytes)
      val text = $A.thaw<byte>(text_frozen)
      val @(start, stop) = (case+ segmented of
        | ~$R.some(starts) => _sentence_around(starts, text_len, place, 0)
        | ~$R.none() => @(0, text_len)): @(Int, Int)
      val @(sentence, count) = _sentence_text(text, text_len, start, stop, place)
      val () = $A.free<byte>(text)
    in SelectionPlace(chapter, node, offset, sentence, count) end
  end
end

(* ============================================================
   Notes
   ============================================================ *)

fun _set_note {count:nat}{l:agz}{note_len:nat | note_len <= NOTE_MAX} .<count>.
  (annotations: !annotations(count), i: int, note: $A.arr(byte, l, note_len + 1), note_len: int note_len): void =
  case+ annotations of
  | annotations_nil() => $A.free<byte>(note)
  | @annotations_cons(_, _, _, _, _, _, _, _, modified, _, _, old_note, old_note_len, _, _, rest) =>
    if i = 0 then let
      val () = $A.free<byte>(old_note)
      val () = old_note := note
      val () = old_note_len := note_len
      (* a change, which sync passes on *)
      val () = modified := stamp_now()
      prval () = fold@(annotations)
    in end
    else let
      val () = _set_note(rest, i - 1, note, note_len)
      prval () = fold@(annotations)
    in end

(* How much of text[0, text_len) a note keeps: all of it, or its first
   NOTE_MAX bytes (fewer, not to cut a character) *)
fn _note_len {l:agz}{n:pos}{text_len:nat | text_len <= n} (text: !$A.arr(byte, l, n), text_len: int text_len): [kept:nat | kept <= text_len; kept <= NOTE_MAX] int kept =
  if text_len <= NOTE_MAX then text_len else _utf8_cut(text, NOTE_MAX)

(* The note of annotation index: text[0, text_len), at most NOTE_MAX
   bytes of it *)
#pub fn annot_note_set {l:agz}{n:pos}{text_len:nat | text_len <= n} (index: int, text: $A.arr(byte, l, n), text_len: int text_len): void

implement annot_note_set (index, text, text_len) =
  if ~_changeable() then $A.free<byte>(text)
  else let
  val note_len = _note_len(text, text_len)
  val note = $A.alloc<byte>(note_len + 1)
  val () = _copy_bytes(text, note, note_len, 0)
  val () = $A.free<byte>(text)
  val cell = _take()
  val+ @AnnotationsCell(annotations, _) = cell
  val () = _set_note(annotations, index, note, note_len)
  prval () = fold@(cell)
  val () = _put(cell)
in _save() end

(* The note of annotation index, in the dialog's text area *)
#pub fn annot_note_show (index: int): void

implement annot_note_show (index) = let
  val cell = _take()
  val+ @AnnotationsCell(annotations, _) = cell
  val @(note, note_len) = _note_at(annotations, index)
  prval () = fold@(cell)
  val () = _put(cell)
in ui_text_buf("dialog-note", note, note_len) end

(* Deletes annotation index. Private: outside this module an annotation
   goes only by annot_delete_highlight or annot_delete_bookmark, which
   offer it back, or as the no of a note begun from a selection
   (annot_ask_note) *)
fn _drop (index: int): void = let
  val () = _delete(index)
  val () = annot_marks()
in annot_star() end

(* An annotation taken out of the list, kept while its removal can be
   undone: the offer's number, then the annotation as annotations_cons
   holds it *)
datavtype removed =
  | NoRemoved of ()
  | {text_loc,note_loc,label_loc:agz}{text_len:nat | text_len <= TEXT_MAX}{note_len:nat | note_len <= NOTE_MAX}{label_len:nat | label_len <= LABEL_MAX}
    Removed of (int, annotation_kind, Int, Int, Int, Int, Int, Int, Int, Int,
      $A.arr(byte, text_loc, text_len + 1), int text_len, $A.arr(byte, note_loc, note_len + 1), int note_len,
      $A.arr(byte, label_loc, label_len + 1), int label_len)

fn _removed_free (held: removed): void =
  case+ held of
  | ~NoRemoved() => ()
  | ~Removed(_, _, _, _, _, _, _, _, _, _, text, _, note, _, label, _) => let
      val () = $A.free<byte>(text)
      val () = $A.free<byte>(note)
    in $A.free<byte>(label) end

val _held = ref<removed>(NoRemoved())
val _held_serial = ref<int>(0)

fn _held_swap (held: removed): removed = let
  var previous: removed = held
  val () = ref_exch_elt<removed>(_held, previous)
in previous end

(* annotations without its i-th annotation, which is returned (numbered
   offer), after before, which is in reverse *)
fun _pull {before_count,count:nat} .<count>.
  (before: annotations(before_count), before_count: int before_count, annotations: annotations(count), i: int, count: int count, offer: int)
  : [kept_count:nat] @(annotations(kept_count), int kept_count, removed) =
  case+ annotations of
  | ~annotations_nil() => @(_in_order_before(before, annotations_nil()), before_count, NoRemoved())
  | ~annotations_cons(kind, chapter, start_node, start_offset, end_node, end_offset, page, made_at, modified, text, text_len, note, note_len, label, label_len, rest) =>
    if i = 0 then @(_in_order_before(before, rest), before_count + count - 1, Removed(offer, kind, chapter, start_node, start_offset, end_node, end_offset, page, made_at, modified, text, text_len, note, note_len, label, label_len))
    else _pull(annotations_cons(kind, chapter, start_node, start_offset, end_node, end_offset, page, made_at, modified, text, text_len, note, note_len, label, label_len, before), before_count + 1, rest, i - 1, count - 1, offer)

(* The annotation held under number offer, put back in its place, however many the book has: it was among them (keyword:
   annotation-count) *)
fn _put_back (offer: int): void =
  case+ _held_swap(NoRemoved()) of
  | ~NoRemoved() => ()
  | ~Removed(held_offer, kind, chapter, start_node, start_offset, end_node, end_offset, page, made_at, modified, text, text_len, note, note_len, label, label_len) =>
    if held_offer <> offer then _removed_free(_held_swap(Removed(held_offer, kind, chapter, start_node, start_offset, end_node, end_offset, page, made_at, modified, text, text_len, note, note_len, label, label_len)))
    else let
      val+ ~AnnotationsCell(annotations, count) = _take()
      (* put back: a change after its deletion, which sync passes on *)
      val @(id_high, id_low) = _id_of(kind, chapter, start_node, start_offset, end_node, end_offset, made_at)
      val () = _tombs_put(_tomb_drop(_tombs_take(), id_high, id_low))
      val () = _put(AnnotationsCell(_insert(kind, chapter, start_node, start_offset, end_node, end_offset, page, made_at, stamp_now(), text, text_len, note, note_len, label, label_len, annotations), count + 1))
      val () = _save()
      val () = annot_marks()
    in annot_star() end

(* The annotation held under number offer, let go of *)
fn _let_go (offer: int): void =
  case+ _held_swap(NoRemoved()) of
  | ~NoRemoved() => ()
  | ~Removed(held_offer, kind, chapter, start_node, start_offset, end_node, end_offset, page, made_at, modified, text, text_len, note, note_len, label, label_len) =>
    if held_offer <> offer then _removed_free(_held_swap(Removed(held_offer, kind, chapter, start_node, start_offset, end_node, end_offset, page, made_at, modified, text, text_len, note, note_len, label, label_len)))
    else let
      val () = $A.free<byte>(text)
      val () = $A.free<byte>(note)
    in $A.free<byte>(label) end

(* The list an annotation is shown in *)
datatype annotation_list = HighlightList | BookmarkList

fn _list_render (shown: annotation_list): void =
  case+ shown of
  | HighlightList() => annot_render()
  | BookmarkList() => annot_render_bookmarks()

(* Deletes annotation index at once, offering it back: Undo puts it
   back, and then shows the list it was in (shown) again *)
fn _delete_undoable (index: int, what: offered(UntilDismissed), shown: annotation_list): void = let
  val offer = !_held_serial + 1
  val () = !_held_serial := offer
  val () = _deleting(index)
  val+ ~AnnotationsCell(annotations, count) = _take()
  val @(kept, kept_count, pulled) = _pull(annotations_nil(), 0, annotations, index, count, offer)
  val () = _put(AnnotationsCell(kept, kept_count))
  val () = _save()
  val () = annot_marks()
  val () = annot_star()
  val () = _removed_free(_held_swap(pulled))
  val () = _list_render(shown)
in
  $P.finish<settled>(undo_offer(what), llam(how) =>
    case+ how of
    | Undone() => let val () = _put_back(offer) in _list_render(shown) end
    | Final() => _let_go(offer))
end

(* Deletes highlight index, offering Undo *)
#pub fn annot_delete_highlight {index:int} (index: int index): void

implement annot_delete_highlight (index) =
  if ~_changeable() then () else _delete_undoable(index, HighlightDeleted(), HighlightList())

(* Deletes bookmark index, offering Undo *)
#pub fn annot_delete_bookmark {index:int} (index: int index): void

implement annot_delete_bookmark (index) =
  if ~_changeable() then () else _delete_undoable(index, BookmarkDeleted(), BookmarkList())

(* Both lists, after a note changed: the highlights' and the bookmarks' *)
fn _lists_render (): void = let
  val () = annot_render()
in annot_render_bookmarks() end

(* The note in the dialog's text area, kept as annotation index's *)
fn _note_save (index: int): void = let
  val id = $A.alloc<byte>(11)
  val () = $A.write_text(id, 0, $A.text_lit("dialog-note"), 11)
  val @(id_frozen, id_bytes) = $A.freeze<byte>(id)
  val value = $DR.read_input_value(id_bytes, 11)
  val () = release_bytes(id_frozen, id_bytes)
in
  case+ value of
  | ~$R.none() => let
      val empty = $A.alloc<byte>(1)
      val () = annot_note_set(index, empty, 0)
    in _lists_render() end
  | ~$R.some(blob) => let
      val value_len = $BD.blob_len(blob)
    in
      if value_len <= 0 then let
        val () = $BD.blob_free(blob)
        val empty = $A.alloc<byte>(1)
        val () = annot_note_set(index, empty, 0)
      in _lists_render() end
      else if value_len > 65536 then let
        val () = $BD.blob_free(blob)
      in end
      else let
        val value_bytes = $A.alloc<byte>(value_len)
        val () = $BD.blob_read(blob, 0, value_bytes, value_len)
        val () = $BD.blob_free(blob)
        val () = annot_note_set(index, value_bytes, value_len)
      in _lists_render() end
    end
end

(* The note dialog for annotation index: Save keeps the note. When
   fresh, the highlight was made for this note (from a selection), and
   cancelling it (by button, Escape or a click outside) takes the
   highlight away again *)
#pub fn annot_ask_note (index: int, fresh: bool): void

implement annot_ask_note (index, fresh) =
  if index < 0 then ()
  else let
    val () = $P.finish<reply>(modal_open(QNote(), "Note"), llam(answer) =>
      case+ answer of
      | Accepted() => _note_save(index)
      | Declined() => if fresh then let val () = _drop(index) in _lists_render() end else ())
    val () = modal_textarea()
  in annot_note_show(index) end

(* ============================================================
   Where one leads
   ============================================================ *)

fun _dest_at {count:nat} .<count>. (annotations: !annotations(count), i: int): @(Int, Int, Int) =
  case+ annotations of
  | annotations_nil() => @(~1, 0, ~1)
  | @annotations_cons(_, chapter, start_node, _, _, _, page, _, _, _, _, _, _, _, _, rest) =>
    if i = 0 then let
      val dest_chapter = chapter
      val dest_page = page
      val dest_node = start_node
      prval () = fold@(annotations)
    (* an annotation a corrected file lost leads nowhere *)
    in if _is_lost(dest_chapter) then @(~1, 0, ~1)
       else @((if dest_chapter >= 0 then dest_chapter else 0), (if dest_page >= 0 then dest_page else 0), (if dest_node >= 0 then dest_node else ~1)) end
    else let
      val found = _dest_at(rest, i - 1)
      prval () = fold@(annotations)
    in found end

(* Annotation index's chapter, page and content node; a chapter of -1
   when there is no annotation index *)
#pub fn annot_dest (index: int): @(Int, Int, Int)

implement annot_dest (index) = let
  val cell = _take()
  val+ @AnnotationsCell(annotations, _) = cell
  val dest = _dest_at(annotations, index)
  prval () = fold@(cell)
  val () = _put(cell)
in dest end

(* ============================================================
   The lists
   ============================================================ *)

(* A child element of numbered parent parent_prefix<i>, numbered
   child_prefix<i> *)
fn _child {parent_prefix_len,child_prefix_len:pos | parent_prefix_len <= 16; child_prefix_len <= 16}{i:nat}{class_len:pos | class_len < 256}
  (parent_prefix: string parent_prefix_len, child_prefix: string child_prefix_len, i: int i, element_tag: tag, class_name: string class_len): void = let
  val @(parent_id, parent_id_len) = nid_make(parent_prefix, i)
  val @(child_id, child_id_len) = nid_make(child_prefix, i)
  val () = ui_add_nn(parent_id, parent_id_len, child_id, child_id_len, element_tag)
  val @(child_id, child_id_len) = nid_make(child_prefix, i)
in ui_attr_n(child_id, child_id_len, AClass, class_name) end

(* A button child named by what is put in it *)
fn _child_button {parent_prefix_len,child_prefix_len:pos | parent_prefix_len <= 16; child_prefix_len <= 16}{i:nat}{class_len:pos | class_len < 256}
  (parent_prefix: string parent_prefix_len, child_prefix: string child_prefix_len, i: int i, class_name: string class_len): void = let
  val @(parent_id, parent_id_len) = nid_make(parent_prefix, i)
  val @(child_id, child_id_len) = nid_make(child_prefix, i)
in ui_btn_nn(parent_id, parent_id_len, child_id, child_id_len, class_name) end

(* A button child named by its label *)
fn _child_text_button {parent_prefix_len,child_prefix_len:pos | parent_prefix_len <= 16; child_prefix_len <= 16}{i:nat}{class_len:pos | class_len < 256}{label_len:pos | label_len < 256}
  (parent_prefix: string parent_prefix_len, child_prefix: string child_prefix_len, i: int i, class_name: string class_len, label: string label_len): void = let
  val @(parent_id, parent_id_len) = nid_make(parent_prefix, i)
  val @(child_id, child_id_len) = nid_make(child_prefix, i)
in ui_text_btn_nn(parent_id, parent_id_len, child_id, child_id_len, class_name, label) end

(* A button child named by its label, quiet: Delete has Undo, so it is
   no equal of the button beside it (#383) *)
fn _child_quiet_button {parent_prefix_len,child_prefix_len:pos | parent_prefix_len <= 16; child_prefix_len <= 16}{i:nat}{label_len:pos | label_len < 256}
  (parent_prefix: string parent_prefix_len, child_prefix: string child_prefix_len, i: int i, label: string label_len): void =
  _child_text_button(parent_prefix, child_prefix, i, "hbtn quiet", label)

(* Element id_prefix<i>'s text: text[0, text_len) *)
fn _text_of {id_prefix_len:pos | id_prefix_len <= 16}{i:nat}{l:agz}{n:pos}{text_len:nat | text_len < n; text_len < 65536}
  (id_prefix: string id_prefix_len, i: int i, text: !$A.arr(byte, l, n), text_len: int text_len): void = let
  val text_copy = $A.alloc<byte>(text_len + 1)
  val () = _copy_bytes(text, text_copy, text_len, 0)
  val @(element_id, element_id_len) = nid_make(id_prefix, i)
in ui_text_n_buf(element_id, element_id_len, text_copy, text_len) end

(* The heading of chapter chapter's annotations, in the list list_id *)
fn _heading {list_id_len:pos | list_id_len < 256}{chapter:nat} (list_id: string list_id_len, chapter: int chapter): void = let
  val @(group_id, group_id_len) = nid_make("annot-group", chapter)
  val () = ui_add_n(list_id, group_id, group_id_len, TDiv)
  val @(group_id, group_id_len) = nid_make("annot-group", chapter)
  val () = ui_attr_n(group_id, group_id_len, AClass, "grp")
  val @(group_id, group_id_len) = nid_make("annot-group", chapter)
in
  if chapter >= LOST_CHAPTER then ui_text_n(group_id, group_id_len, "Not found in this version")
  else let
    val @(title_id, title_id_len) = nid_make("annot-heading", chapter)
    val () = ui_add_nn(group_id, group_id_len, title_id, title_id_len, TSpan)
    val @(label_bytes, label_len) = toc_label_of(chapter)
    val @(title_id, title_id_len) = nid_make("annot-heading", chapter)
    val () = ui_text_n_buf(title_id, title_id_len, label_bytes, label_len)
    (* where the chapter starts in the book, as Contents says it *)
    val @(group_id, group_id_len) = nid_make("annot-group", chapter)
    val @(place_id, place_id_len) = nid_make("annot-place", chapter)
    val () = ui_add_nn(group_id, group_id_len, place_id, place_id_len, TSpan)
    val @(place_id, place_id_len) = nid_make("annot-place", chapter)
    val () = ui_attr_n(place_id, place_id_len, AClass, "cnt")
    val @(kind, number) = toc_place_of(chapter)
    val place_text = $A.alloc<byte>(32)
    (* " · " (a space, U+00B7, a space), then the place *)
    val () = $A.set<byte>(place_text, 0, $A.int2byte(32))
    val () = $A.set<byte>(place_text, 1, $A.int2byte(194))
    val () = $A.set<byte>(place_text, 2, $A.int2byte(183))
    val () = $A.set<byte>(place_text, 3, $A.int2byte(32))
    val place_end = locator_put(place_text, 4, kind, number)
    val @(place_id, place_id_len) = nid_make("annot-place", chapter)
  in ui_text_n_buf(place_id, place_id_len, place_text, place_end) end
end

(* One row of the annotations list: highlight i *)
fn _highlight_row {i:nat}{text_loc,note_loc:agz}{text_size,note_size:pos}{text_len:nat | text_len < text_size; text_len < 65536}{note_len:nat | note_len < note_size; note_len < 65536}
  (i: int i, chapter: Int, node: Int, style: highlight_style, text: !$A.arr(byte, text_loc, text_size), text_len: int text_len, note: !$A.arr(byte, note_loc, note_size), note_len: int note_len): void = let
  val @(row_id, row_id_len) = nid_make("highlight-row", i)
  val () = ui_add_n("annotations-list", row_id, row_id_len, TDiv)
  val @(row_id, row_id_len) = nid_make("highlight-row", i)
  val () = ui_attr_n(row_id, row_id_len, AClass, "hrow")
  val () = _child_button("highlight-row", "highlight-go", i, "hgo")
  (* its style, in words (not by colour alone), then its quote as it
     is marked on the page *)
  val () = _child("highlight-go", "highlight-style", i, TSpan, "hstyle")
  val @(style_id, style_id_len) = nid_make("highlight-style", i)
  val () = ui_text_n(style_id, style_id_len, style_label(style))
  (* where in the book it is (#525), known once its chapter has been counted *)
  val () = _child("highlight-go", "highlight-place", i, TSpan, "hstyle")
  val () = _own_place_show("highlight-place", i, chapter, node, true)
  val () = (case+ style of
    | Orange() => _child("highlight-go", "highlight-quote", i, TSpan, "hq hq-orange")
    | Underlined() => _child("highlight-go", "highlight-quote", i, TSpan, "hq hq-under")
    | Yellow() => _child("highlight-go", "highlight-quote", i, TSpan, "hq hq-yellow"))
  val () = _text_of("highlight-quote", i, text, text_len)
  val () = (if note_len > 0 then let
      val () = _child("highlight-go", "highlight-note", i, TSpan, "hn")
    in _text_of("highlight-note", i, note, note_len) end else ())
  val () = _child("highlight-row", "highlight-tools", i, TDiv, "hbtns")
  val () = (if note_len > 0 then _child_text_button("highlight-tools", "highlight-edit", i, "hbtn", "Edit note")
    else _child_text_button("highlight-tools", "highlight-edit", i, "hbtn", "Add note"))
in _child_quiet_button("highlight-tools", "highlight-delete", i, "Delete") end

(* The highlights the annotations list shows: every one, or one style's *)
#pub datatype style_filter = EveryStyle | OnlyYellow | OnlyOrange | OnlyUnderlined
val _filter = ref<style_filter>(EveryStyle())

(* Whether the filter is the one given *)
fn _same_filter (filter: style_filter, other: style_filter): bool = let
  fn code (filter: style_filter): int =
    case+ filter of EveryStyle() => 0 | OnlyYellow() => 1 | OnlyOrange() => 2 | OnlyUnderlined() => 3
in code(filter) = code(other) end

(* Whether a highlight of kind kind is listed *)
fn _listed (kind: annotation_kind): bool =
  case+ kind of
  | Bookmark() => false
  | YellowHighlight() => (case+ !_filter of EveryStyle() => true | OnlyYellow() => true | OnlyOrange() => false | OnlyUnderlined() => false)
  | OrangeHighlight() => (case+ !_filter of EveryStyle() => true | OnlyYellow() => false | OnlyOrange() => true | OnlyUnderlined() => false)
  | UnderlinedHighlight() => (case+ !_filter of EveryStyle() => true | OnlyYellow() => false | OnlyOrange() => false | OnlyUnderlined() => true)

(* A highlight's style (a bookmark has none, and is never asked) *)
fn _style_of (kind: annotation_kind): highlight_style =
  case+ kind of OrangeHighlight() => Orange() | UnderlinedHighlight() => Underlined() | YellowHighlight() => Yellow() | Bookmark() => Yellow()

fun _highlight_rows {count:nat}{i:nat} .<count>. (annotations: !annotations(count), i: int i, last_chapter: Int): int =
  case+ annotations of
  | annotations_nil() => i
  | @annotations_cons(kind, chapter, start_node, _, _, _, _, _, _, text, text_len, note, note_len, _, _, rest) => let
      val shown = _listed(kind)
      val group = _group_of(chapter)
      val () = (if shown then let
          val () = (if group <> last_chapter then (if group >= 0 then _heading("annotations-list", group) else ()) else ())
        in _highlight_row(i, chapter, start_node, _style_of(kind), text, text_len, note, note_len) end else ())
      val new_last_chapter = (if shown then group else last_chapter): Int
      val rows_end = _highlight_rows(rest, i + 1, new_last_chapter)
      prval () = fold@(annotations)
    in rows_end end

(* Which annotations a count counts: the highlights, the highlights the
   filter lists, or the bookmarks *)
datatype counted = CountHighlights | CountListed | CountBookmarks

fn _counts (which: counted, kind: annotation_kind): bool =
  case+ which of
  | CountHighlights() => _is_highlight(kind)
  | CountListed() => _listed(kind)
  | CountBookmarks() => _is_bookmark(kind)

(* How many of annotations are of which *)
fun _count_where {count:nat} .<count>. (annotations: !annotations(count), which: counted): int =
  case+ annotations of
  | annotations_nil() => 0
  | @annotations_cons(kind, _, _, _, _, _, _, _, _, _, _, _, _, _, _, rest) => let
      val kind_copy = kind
      val counted = _count_where(rest, which)
      prval () = fold@(annotations)
    in if _counts(which, kind_copy) then counted + 1 else counted end

(* The filter's buttons, pressed as it is *)
fn _pressed {id_len:pos | id_len < 256} (id: string id_len, on: bool): void =
  if on then ui_attr(id, APressed, "true") else ui_attr(id, APressed, "false")

fn _filter_show (): void = let
  val shown = !_filter
  val () = _pressed("filter-all", _same_filter(shown, EveryStyle()))
  val () = _pressed("filter-yellow", _same_filter(shown, OnlyYellow()))
  val () = _pressed("filter-orange", _same_filter(shown, OnlyOrange()))
in _pressed("filter-underlined", _same_filter(shown, OnlyUnderlined())) end

(* The list's message when it shows no highlight *)
fn _annotations_empty {n:pos | n < 256} (message: string n): void = let
  val () = ui_add("annotations-list", "annotations-empty", TDiv)
  val () = ui_class("annotations-empty", "cnone")
in ui_text("annotations-empty", message) end

(* Fills the annotations list: the highlights of the style shown, by
   chapter *)
#pub fn annot_render (): void

implement annot_render () = let
  val () = ui_clear("annotations-list")
  val () = !_highlights_drawn := true
  val () = _filter_show()
  val cell = _take()
  val+ @AnnotationsCell(annotations, _) = cell
  val highlight_count = _count_where(annotations, CountHighlights())
  val listed_count = _count_where(annotations, CountListed())
  val _ = _highlight_rows(annotations, 0, ~1)
  prval () = fold@(cell)
  val () = _put(cell)
in
  if highlight_count = 0 then _annotations_empty("No highlights yet. Select text to highlight it.")
  else if listed_count = 0 then _annotations_empty("No highlights in this style.")
  else ()
end

(* Lists only the highlights the filter lets through *)
#pub fn annot_filter_set (filter: style_filter): void

implement annot_filter_set (filter) = let
  val () = !_filter := filter
in annot_render() end

(* One row of the bookmarks list: bookmark i *)
fn _bookmark_row {i:nat}{chapter:nat}{text_loc,note_loc:agz}{text_size,note_size:pos}{text_len:nat | text_len < text_size; text_len < 65536}{note_len:nat | note_len < note_size; note_len < 65536}
  (i: int i, chapter: int chapter, node: Int, text: !$A.arr(byte, text_loc, text_size), text_len: int text_len, note: !$A.arr(byte, note_loc, note_size), note_len: int note_len): void = let
  val @(row_id, row_id_len) = nid_make("bookmark-row", i)
  val () = ui_add_n("bookmarks-list", row_id, row_id_len, TDiv)
  val @(row_id, row_id_len) = nid_make("bookmark-row", i)
  val () = ui_attr_n(row_id, row_id_len, AClass, "hrow")
  val () = _child_button("bookmark-row", "bookmark-go", i, "hgo")
  val () = _child("bookmark-go", "bookmark-title", i, TSpan, "bt")
  val @(title_id, title_id_len) = nid_make("bookmark-title", i)
  val () = (if chapter >= LOST_CHAPTER then ui_text_n(title_id, title_id_len, "Not found in this version")
    else let
      val @(label_bytes, label_len) = toc_label_of(chapter)
    in ui_text_n_buf(title_id, title_id_len, label_bytes, label_len) end)
  (* where the chapter starts in the book, as Contents says it *)
  val () = (if chapter >= LOST_CHAPTER then () else let
      val () = _child("bookmark-go", "bookmark-place", i, TSpan, "hstyle")
      val @(kind, number) = toc_place_of(chapter)
      val place_text = $A.alloc<byte>(32)
      val place_end = locator_put(place_text, 0, kind, number)
      val @(place_id, place_id_len) = nid_make("bookmark-place", i)
      val () = ui_text_n_buf(place_id, place_id_len, place_text, place_end)
      (* its own place, once its chapter has been counted (#525) *)
    in _own_place_show("bookmark-place", i, chapter, node, false) end)
  val () = (if text_len > 0 then let
      val () = _child("bookmark-go", "bookmark-snippet", i, TSpan, "snip")
    in _text_of("bookmark-snippet", i, text, text_len) end else ())
  val () = (if note_len > 0 then let
      val () = _child("bookmark-go", "bookmark-note", i, TSpan, "hn")
    in _text_of("bookmark-note", i, note, note_len) end else ())
  val () = _child("bookmark-row", "bookmark-tools", i, TDiv, "hbtns")
  val () = (if note_len > 0 then _child_text_button("bookmark-tools", "bookmark-edit", i, "hbtn", "Edit note")
    else _child_text_button("bookmark-tools", "bookmark-edit", i, "hbtn", "Add note"))
in _child_quiet_button("bookmark-tools", "bookmark-delete", i, "Delete") end

fun _bookmark_rows {count:nat}{i:nat} .<count>. (annotations: !annotations(count), i: int i): void =
  case+ annotations of
  | annotations_nil() => ()
  | @annotations_cons(kind, chapter, start_node, _, _, _, _, _, _, text, text_len, note, note_len, _, _, rest) => let
      val () = (if _is_bookmark(kind) then (if chapter >= 0 then _bookmark_row(i, chapter, start_node, text, text_len, note, note_len) else ()) else ())
      val () = _bookmark_rows(rest, i + 1)
      prval () = fold@(annotations)
    in end

(* Fills the bookmarks list *)
#pub fn annot_render_bookmarks (): void

implement annot_render_bookmarks () = let
  val () = ui_clear("bookmarks-list")
  val () = !_bookmarks_drawn := true
  val cell = _take()
  val+ @AnnotationsCell(annotations, _) = cell
  val bookmark_count = _count_where(annotations, CountBookmarks())
  val () = _bookmark_rows(annotations, 0)
  prval () = fold@(cell)
  val () = _put(cell)
in
  if bookmark_count = 0 then let
    val () = ui_add("bookmarks-list", "bookmarks-empty", TDiv)
    val () = ui_class("bookmarks-empty", "empty")
  in ui_text("bookmarks-empty", "No bookmarks yet. Tap the star to add one.") end
  else ()
end

(* The places of the annotations of chapter chapter, in the rows drawn *)
fun _places_show {count:nat}{i:nat} .<count>. (annotations: !annotations(count), i: int i, chapter: Int): void =
  case+ annotations of
  | annotations_nil() => ()
  | @annotations_cons(kind, this_chapter, start_node, _, _, _, _, _, _, _, _, _, _, _, _, rest) => let
      val () = (if this_chapter <> chapter then ()
        else if _is_bookmark(kind) then (if !_bookmarks_drawn then _own_place_show("bookmark-place", i, chapter, start_node, false) else ())
        else if _listed(kind) then (if !_highlights_drawn then _own_place_show("highlight-place", i, chapter, start_node, true) else ())
        else ())
      val () = _places_show(rest, i + 1, chapter)
      prval () = fold@(annotations)
    in end

(* Chapter chapter of book serial has total content nodes: the annotations
   of it are put at their place in the book (#525) *)
#pub fn annot_total_set (serial: int, chapter: Int, total: Int): void

implement annot_total_set (serial, chapter, total) = let
  val () = (if serial <> !_totals_serial then let
      val () = _totals_put(TotalsNil())
    in !_totals_serial := serial end else ())
  val () = _totals_put(TotalsCons(chapter, total, _total_without(_totals_take(), chapter)))
  val cell = _take()
  val+ @AnnotationsCell(annotations, _) = cell
  val () = _places_show(annotations, 0, chapter)
  prval () = fold@(cell)
in _put(cell) end

(* The first chapter after chapter (from 0; -1 for the start) that holds
   an annotation placed on a node, -1 when none does: the chapters
   reader_annotation_places counts *)
fun _chapter_after {count:nat} .<count>. (annotations: !annotations(count), chapter: Int): Int =
  case+ annotations of
  | annotations_nil() => ~1
  | @annotations_cons(_, this_chapter, start_node, _, _, _, _, _, _, _, _, _, _, _, _, rest) => let
      val own = (if this_chapter > chapter then (if start_node >= 0 then (if _is_lost(this_chapter) then ~1 else this_chapter) else ~1) else ~1): Int
      val later = _chapter_after(rest, chapter)
      val first = (if own < 0 then later else if later < 0 then own else if own < later then own else later): Int
      prval () = fold@(annotations)
    in first end

#pub fn annot_chapter_after (chapter: Int): [next:int | next >= ~1] int next

implement annot_chapter_after (chapter) = let
  val cell = _take()
  val+ @AnnotationsCell(annotations, _) = cell
  val next = _chapter_after(annotations, chapter)
  prval () = fold@(cell)
  val () = _put(cell)
in (if next >= 0 then next else ~1) end

(* ============================================================
   Export: Markdown
   ============================================================ *)

(* The literal literal at out[position] *)
fun _literal_at {l:agz}{arena:addr}{n:nat}{literal_len:nat}{position:nat | position + literal_len <= n}{j:nat | j <= literal_len} .<literal_len - j>.
  (out: !$A.arrx(byte, l, n, arena), position: int position, literal: string literal_len, literal_len: int literal_len, j: int j): int(position + literal_len) =
  if j >= literal_len then position + literal_len
  else let
    val () = $A.write_byte(out, position + j, $AR.byte_of_char(string_get_at(literal, j)))
  in _literal_at(out, position, literal, literal_len, j + 1) end

fn _literal {l:agz}{arena:addr}{n:nat}{literal_len:nat}{position:nat | position + literal_len <= n}
  (out: !$A.arrx(byte, l, n, arena), position: int position, literal: string literal_len): int(position + literal_len) =
  _literal_at(out, position, literal, g1u2i(string1_length(literal)), 0)

fn _flat {code:nat | code < 256} (code: int code): [flat:nat | flat < 256] int flat =
  if code = 10 then 32 else if code = 13 then 32 else code

(* source[0, count) at out[position], with its line breaks as spaces *)
fun _flat_at {source_loc,out_loc:agz}{arena:addr}{source_size:pos}{count:nat | count <= source_size}{out_size:nat}{position:nat | position + count <= out_size}{j:nat | j <= count} .<count - j>.
  (source: !$A.arr(byte, source_loc, source_size), count: int count, out: !$A.arrx(byte, out_loc, out_size, arena), position: int position, j: int j): void =
  if j >= count then ()
  else let
    val code = $AR.low_byte(byte2int0($A.get<byte>(source, j)))
    val () = $A.write_byte(out, position + j, _flat(code))
  in _flat_at(source, count, out, position, j + 1) end

fn _markdown_heading {l:agz}{arena:addr}{n:int}{position:nat | position + 206 <= n}
  (out: !$A.arrx(byte, l, n, arena), position: int position, chapter: Int): [next:nat | position <= next; next <= position + 206] int next =
  if chapter < 0 then position
  else if _is_lost(chapter) then _literal(out, position, "### Not found in this version\n\n")
  else let
    val @(label_bytes, label_len) = toc_label_of(chapter)
    val label_at = _literal(out, position, "### ")
    val () = _flat_at(label_bytes, label_len, out, label_at, 0)
    val () = $A.free<byte>(label_bytes)
  in _literal(out, label_at + label_len, "\n\n") end

fn _markdown_note {out_loc:agz}{arena:addr}{out_size:int}{position:nat | position + 2012 <= out_size}{note_loc:agz}{note_size:pos}{note_len:nat | note_len < note_size; note_len <= NOTE_MAX}
  (out: !$A.arrx(byte, out_loc, out_size, arena), position: int position, note: !$A.arr(byte, note_loc, note_size), note_len: int note_len): [next:nat | position <= next; next <= position + 2012] int next =
  if note_len <= 0 then position
  else let
    val note_at = _literal(out, position, "**Note:** ")
    val () = _flat_at(note, note_len, out, note_at, 0)
  in _literal(out, note_at + note_len, "\n\n") end

(* An annotation's CFI line, "**CFI:** `start`" or "**CFI:** `start` to `end`", when it has a start CFI (keyword: annotation-cfi) *)
fn _markdown_cfi {out_loc:agz}{arena:addr}{out_size:int}{position:nat | position + 600 <= out_size}{start_loc,finish_loc:agz}{start_size,finish_size:pos}{start_len,finish_len:nat | start_len < start_size; finish_len < finish_size; start_len <= CFI_MAX; finish_len <= CFI_MAX}
  (out: !$A.arrx(byte, out_loc, out_size, arena), position: int position, start: !$A.arr(byte, start_loc, start_size), start_len: int start_len, finish: !$A.arr(byte, finish_loc, finish_size), finish_len: int finish_len)
  : [next:nat | position <= next; next <= position + 600] int next =
  if start_len <= 0 then position
  else let
    val start_at = _literal(out, position, "**CFI:** `")
    val () = _flat_at(start, start_len, out, start_at, 0)
    val after_start = start_at + start_len
  in
    if finish_len <= 0 then _literal(out, after_start, "`\n\n")
    else let
      val finish_at = _literal(out, after_start, "` to `")
      val () = _flat_at(finish, finish_len, out, finish_at, 0)
    in _literal(out, finish_at + finish_len, "`\n\n") end
  end

fn _markdown_heading_if_new {l:agz}{arena:addr}{n:int}{position:nat | position + 206 <= n}
  (out: !$A.arrx(byte, l, n, arena), position: int position, chapter: Int, last_chapter: Int): [next:nat | position <= next; next <= position + 206] int next =
  if _group_of(chapter) <> _group_of(last_chapter) then _markdown_heading(out, position, chapter) else position

(* A highlight's style after its quote, unless yellow, the usual one *)
fn _markdown_style {l:agz}{arena:addr}{n:int}{position:nat | position + 22 <= n}
  (out: !$A.arrx(byte, l, n, arena), position: int position, style: highlight_style): [next:nat | position <= next; next <= position + 22] int next =
  case+ style of
  | Orange() => _literal(out, position, "*Orange highlight*\n\n")
  | Underlined() => _literal(out, position, "*Underlined*\n\n")
  | Yellow() => position

(* The highlights as Markdown at out[position]: each after its chapter's
   heading when it is the chapter's first *)
(* A highlight's source, after its quote: "— Author, *Title*, Chapter,
   page 214", from the book's author author[0, author_len) and title
   title[0, title_len) and the print page the highlight was made on,
   label[0, label_len) (no ", page" when it has none) *)
(* ", Chapter" in a citation, unless the highlight has no chapter *)
fn _cite_chapter {l:agz}{arena:addr}{n:int}{position:nat | position + 202 <= n}
  (out: !$A.arrx(byte, l, n, arena), position: int position, chapter: Int): [next:nat | position <= next; next <= position + 202] int next =
  if chapter < 0 then position
  else if _is_lost(chapter) then _literal(out, position, ", not found in this version")
  else let
    val @(chapter_label, chapter_label_len) = toc_label_of(chapter)
    val chapter_label_at = _literal(out, position, ", ")
    val () = _flat_at(chapter_label, chapter_label_len, out, chapter_label_at, 0)
    val () = $A.free<byte>(chapter_label)
  in chapter_label_at + chapter_label_len end

(* ", page 214" in a citation, from the print page's label
   label[0, label_len); nothing when it has none *)
fn _cite_page {out_loc,label_loc:agz}{arena:addr}{out_size:int}{position:nat | position + 7 + LABEL_MAX <= out_size}{label_size:pos}{label_len:nat | label_len < label_size; label_len <= LABEL_MAX}
  (out: !$A.arrx(byte, out_loc, out_size, arena), position: int position, label: !$A.arr(byte, label_loc, label_size), label_len: int label_len)
  : [next:nat | position <= next; next <= position + 7 + LABEL_MAX] int next =
  if label_len <= 0 then position
  else let
    val label_at = _literal(out, position, ", page ")
    val () = _flat_at(label, label_len, out, label_at, 0)
  in label_at + label_len end

fn _markdown_cite {out_loc,title_loc,author_loc,label_loc:agz}{arena:addr}{out_size:int}{position:nat | position + 750 <= out_size}{title_size,author_size,label_size:pos}{title_len:nat | title_len < title_size; title_len < 256}{author_len:nat | author_len < author_size; author_len < 256}{label_len:nat | label_len < label_size; label_len <= LABEL_MAX}
  (out: !$A.arrx(byte, out_loc, out_size, arena), position: int position, chapter: Int,
   title: !$A.arr(byte, title_loc, title_size), title_len: int title_len, author: !$A.arr(byte, author_loc, author_size), author_len: int author_len,
   label: !$A.arr(byte, label_loc, label_size), label_len: int label_len): [next:nat | position <= next; next <= position + 750] int next = let
  val author_at = _literal(out, position, "\xE2\x80\x94 ")
  val () = _flat_at(author, author_len, out, author_at, 0)
  val title_at = _literal(out, author_at + author_len, ", *")
  val () = _flat_at(title, title_len, out, title_at, 0)
  val after_title = _literal(out, title_at + title_len, "*")
  val after_chapter = _cite_chapter(out, after_title, chapter)
  val after_page = _cite_page(out, after_chapter, label, label_len)
in _literal(out, after_page, "\n\n") end

(* One annotation as Markdown, after the one that left last_chapter as the last with a heading: a highlight, or a bookmark with a
   note *)
fn _markdown_chunk {text_loc,note_loc,label_loc,title_loc,author_loc:agz}{text_len:nat | text_len <= TEXT_MAX}{note_len:nat | note_len <= NOTE_MAX}{label_len:nat | label_len <= LABEL_MAX}{title_size,author_size:pos}{title_len:nat | title_len < title_size; title_len < 256}{author_len:nat | author_len < author_size; author_len < 256}
  (kind: annotation_kind, chapter: Int, start_node: Int, start_offset: Int, end_node: Int, end_offset: Int, made_at: Int,
   text: !$A.arr(byte, text_loc, text_len + 1), text_len: int text_len, note: !$A.arr(byte, note_loc, note_len + 1), note_len: int note_len,
   label: !$A.arr(byte, label_loc, label_len + 1), label_len: int label_len, last_chapter: Int,
   title: !$A.arr(byte, title_loc, title_size), title_len: int title_len, author: !$A.arr(byte, author_loc, author_size), author_len: int author_len): jchunk =
  case+ piece_new(MARKDOWN_MAX) of
  | ~NoPiece() => JNone()
  | ~Piece(owner, out) => let
      val after_heading = _markdown_heading_if_new(out, 0, chapter, last_chapter)
      val after_source = (if _is_bookmark(kind) then let
          val text_at = _literal(out, after_heading, "**Bookmark:** ")
          val () = _flat_at(text, text_len, out, text_at, 0)
        in _literal(out, text_at + text_len, "\n\n") end
        else let
          val quote_at = _literal(out, after_heading, "> ")
          val () = _flat_at(text, text_len, out, quote_at, 0)
          val after_quote = _literal(out, quote_at + text_len, "\n\n")
          (* the style, unless yellow, the usual one *)
          val after_style = _markdown_style(out, after_quote, _style_of(kind))
        in _markdown_cite(out, after_style, chapter, title, title_len, author, author_len, label, label_len) end)
        : [after:pos | after <= 1400] int after
      val after_note = _markdown_note(out, after_source, note, note_len)
      val @(cfi_id_high, cfi_id_low) = _id_of(kind, chapter, start_node, start_offset, end_node, end_offset, made_at)
      val @(cfi_start, cfi_start_len) = _cfi_of(!_cfi_book_high, !_cfi_book_low, cfi_id_high, cfi_id_low, false)
      val @(cfi_finish, cfi_finish_len) = _cfi_of(!_cfi_book_high, !_cfi_book_low, cfi_id_high, cfi_id_low, true)
      val after_cfi = _markdown_cfi(out, after_note, cfi_start, cfi_start_len, cfi_finish, cfi_finish_len)
      val () = $A.free<byte>(cfi_start)
      val () = $A.free<byte>(cfi_finish)
    in jchunk_cut(owner, out, after_cfi) end

(* The annotations as Markdown after what file has, a chunk each (keyword: annotation-count) *)
fun _markdown_chunks {count:nat}{title_loc,author_loc:agz}{title_size,author_size:pos}{title_len:nat | title_len < title_size; title_len < 256}{author_len:nat | author_len < author_size; author_len < 256} .<count>.
  (annotations: !annotations(count), last_chapter: Int, title: !$A.arr(byte, title_loc, title_size), title_len: int title_len,
   author: !$A.arr(byte, author_loc, author_size), author_len: int author_len, file: jfile(FILE_BYTES_MAX)): jfile(FILE_BYTES_MAX) =
  case+ annotations of
  | annotations_nil() => file
  | annotations_cons(kind, chapter, start_node, start_offset, end_node, end_offset, _, made_at, _, text, text_len, note, note_len, label, label_len, rest) =>
    (* a bookmark is exported when it has a note *)
    if (if _is_bookmark(kind) then note_len <= 0 else false) then
      _markdown_chunks(rest, last_chapter, title, title_len, author, author_len, file)
    else _markdown_chunks(rest, chapter, title, title_len, author, author_len, jfile_push(file, FILE_BYTES_MAX,
      _markdown_chunk(kind, chapter, start_node, start_offset, end_node, end_offset, made_at, text, text_len, note, note_len, label, label_len, last_chapter,
        title, title_len, author, author_len)))

(* The head of the file: the book's title and its author *)
fn _markdown_head {title_loc,author_loc:agz}{title_size,author_size:pos}{title_len:nat | title_len < title_size; title_len < 256}{author_len:nat | author_len < author_size; author_len < 256}
  (title: !$A.arr(byte, title_loc, title_size), title_len: int title_len, author: !$A.arr(byte, author_loc, author_size), author_len: int author_len): jchunk =
  case+ piece_new(1024) of
  | ~NoPiece() => JNone()
  | ~Piece(owner, out) => let
      val title_at = _literal(out, 0, "# ")
      val () = _flat_at(title, title_len, out, title_at, 0)
      val author_at = _literal(out, title_at + title_len, "\n## ")
      val () = _flat_at(author, author_len, out, author_at, 0)
    in JChunk(owner, out, _literal(out, author_at + author_len, "\n\n")) end

(* The Markdown file used[0, used_len) downloaded *)
fn _markdown_download {used_loc:agz}{used_len:pos} (used: !$A.borrow(byte, used_loc, used_len), used_len: int used_len): void = let
  val mime = $A.alloc<byte>(13)
  val () = $A.write_text(mime, 0, $A.text_lit("text/markdown"), 13)
  val @(mime_frozen, mime_bytes) = $A.freeze<byte>(mime)
  val name = $A.alloc<byte>(20)
  val () = $A.write_text(name, 0, $A.text_lit("quire-annotations.md"), 20)
  val @(name_frozen, name_bytes) = $A.freeze<byte>(name)
  val () = $BL.download_blob(used, used_len, mime_bytes, 13, name_bytes, 20)
  val () = release_bytes(name_frozen, name_bytes)
in release_bytes(mime_frozen, mime_bytes) end

(* Where the annotations' Markdown file goes: downloaded, or shared (as
   a file, or as its text) *)
#pub datavtype export_to =
  | ToDownload of ()
  | ToShare of share_as

(* The highlights and notes as a Markdown file, headed by the book's
   title title[0, title_len) and author author[0, author_len):
   downloaded, or shared. The promise says how a share ended (a
   download, or nothing made, is over at once) *)
#pub fn annot_export {title_loc,author_loc:agz}{title_size,author_size:pos}{title_len:nat | title_len < title_size; title_len < 256}{author_len:nat | author_len < author_size; author_len < 256}
  (title: $A.arr(byte, title_loc, title_size), title_len: int title_len, author: $A.arr(byte, author_loc, author_size), author_len: int author_len, destination: export_to): $P.promise(share_end, $P.Chained)

implement annot_export (title, title_len, author, author_len, destination) = let
  (* the CFIs are the open book's (keyword: annotation-cfi) *)
  val () = annot_cfi_book(!_book_id_high, !_book_id_low)
  val cell = _take()
  val+ AnnotationsCell(annotations, _) = cell
  val head = jfile_push(jfile_new{FILE_BYTES_MAX}(), FILE_BYTES_MAX, _markdown_head(title, title_len, author, author_len))
  val listed = _markdown_chunks(annotations, ~1, title, title_len, author, author_len, head)
  val () = _put(cell)
  val () = $A.free<byte>(title)
  val () = $A.free<byte>(author)
in
  case+ jfile_join(jfile_push(listed, FILE_BYTES_MAX, jchunk_text("---\n*Exported from Quire*\n"))) of
  | ~JNoWhole() => let
      val () = (case+ destination of ~ToDownload() => () | ~ToShare(_) => ())
    in $P.ret<share_end>(ShareOver()) end
  | ~JWhole(owner, out, size) => let
      val @(out_frozen, out_bytes) = $A.freeze<byte>(out)
      val ending = (case+ destination of
        | ~ToDownload() => let
            val () = _markdown_download(out_bytes, size)
          in $P.ret<share_end>(ShareOver()) end
        | ~ToShare(way) => share_markdown(out_bytes, size, way)): $P.promise(share_end, $P.Chained)
      val () = $A.drop<byte>(out_frozen, out_bytes)
      val () = piece_free(owner, $A.thaw<byte>(out_frozen))
    in ending end
end

(* ============================================================
   The CFIs of the open book's annotations, made as a chapter is shown (quire#903, keyword: annotation-cfi)
   ============================================================ *)

(* The CFI of the place (node, offset) of the chapter, written into buffer: how many bytes (0 when it has none, or does not fit
   its 255 bytes: CfiNoRoom) *)
fn _cfi_text {l:agz}{n:pos}{cs:$A.cells}{tree_size:nat}{buffer_loc:agz}
  (data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), nodes: !$X.xml_node_list(n, tree_size), index: Nat, node: Int, offset: Int,
   buffer: !$A.arr(byte, buffer_loc, 255)): [k:nat | k < 256] int k =
  (* no idref: the CFI's step is the spine position alone, which a reader resolves as well *)
  let
    (* the idref is a borrow of its own (the chapter's borrow cannot be passed twice), empty: length 0 *)
    val idref = $A.alloc<byte>(1)
    val @(idref_frozen, idref_borrow) = $A.freeze<byte>(idref)
    val written = anchor_cfi(data, bytes, nodes, node, offset, index, idref_borrow, 0, 0, buffer, 255)
    val () = $A.drop<byte>(idref_frozen, idref_borrow)
    val () = $A.free<byte>($A.thaw<byte>(idref_frozen))
  in
    case+ written of
    | ~CfiWritten(length) => length
    | ~CfiNowhere() => 0
    | ~CfiNoRoom() => 0
  end

(* The CFIs of one annotation of the chapter, when it has none: whether they were made *)
fn _cfi_fill_one {l:agz}{n:pos}{cs:$A.cells}{tree_size:nat}{start_loc,finish_loc:agz}
  (kind: annotation_kind, chapter: Int, start_node: Int, start_offset: Int, end_node: Int, end_offset: Int, made_at: Int,
   data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), nodes: !$X.xml_node_list(n, tree_size), index: Nat,
   start_buffer: !$A.arr(byte, start_loc, 255), finish_buffer: !$A.arr(byte, finish_loc, 255)): bool = let
  val @(id_high, id_low) = _id_of(kind, chapter, start_node, start_offset, end_node, end_offset, made_at)
  val @(have, have_len) = _cfi_of(!_book_id_high, !_book_id_low, id_high, id_low, false)
  val () = $A.free<byte>(have)
in
  if have_len > 0 then false
  else let
    val start_len = _cfi_text(data, bytes, nodes, index, start_node, start_offset, start_buffer)
    (* a bookmark is one place *)
    val finish_len = (if _is_highlight(kind) then _cfi_text(data, bytes, nodes, index, end_node, end_offset, finish_buffer) else 0): [k:nat | k < 256] int k
  in
    if start_len > 0 then let
      val () = _cfi_set(!_book_id_high, !_book_id_low, id_high, id_low, start_buffer, start_len, finish_buffer, finish_len)
    in true end
    else false
  end
end

fun _cfi_fill_walk {count:nat}{l:agz}{n:pos}{cs:$A.cells}{tree_size:nat}{start_loc,finish_loc:agz} .<count>.
  (annotations: !annotations(count), shown_chapter: Int, data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs),
   nodes: !$X.xml_node_list(n, tree_size), index: Nat, start_buffer: !$A.arr(byte, start_loc, 255), finish_buffer: !$A.arr(byte, finish_loc, 255)): bool =
  case+ annotations of
  | annotations_nil() => false
  | @annotations_cons(kind, chapter, start_node, start_offset, end_node, end_offset, _, made_at, _, _, _, _, _, _, _, rest) => let
      val here = (if chapter = shown_chapter then _cfi_fill_one(kind, chapter, start_node, start_offset, end_node, end_offset, made_at, data, bytes, nodes, index, start_buffer, finish_buffer) else false)
      val later = _cfi_fill_walk(rest, shown_chapter, data, bytes, nodes, index, start_buffer, finish_buffer)
      prval () = fold@(annotations)
    in here || later end

(* The CFIs of the open book's annotations in the chapter shown (its text data, its cells bytes, its nodes, its place index in
   the spine) that have none, made and stored: so that an annotation made, or read from a backup without CFIs, has them once its
   chapter is shown *)
#pub fn annot_cfi_fill {l:agz}{n:pos}{cs:$A.cells}{tree_size:nat}
  (shown_chapter: Int, data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), nodes: !$X.xml_node_list(n, tree_size), index: Nat): void

implement annot_cfi_fill (shown_chapter, data, bytes, nodes, index) =
  if ~_changeable() then ()
  else let
    val start_buffer = $A.alloc<byte>(255)
    val finish_buffer = $A.alloc<byte>(255)
    val cell = _take()
    val+ @AnnotationsCell(annotations, count) = cell
    val made = _cfi_fill_walk(annotations, shown_chapter, data, bytes, nodes, index, start_buffer, finish_buffer)
    val () = (if made then _cfi_store(!_book_id_high, !_book_id_low, annotations) else ())
    prval () = fold@(cell)
    val () = _put(cell)
    val () = $A.free<byte>(start_buffer)
    val () = $A.free<byte>(finish_buffer)
  in () end

(* The first chapter after after (spine place, from 0) holding an annotation of the open book that has no CFI, or ~1: the chapters
   whose text the annotations panel takes again when it opens, before its Export and Share, so that an export gives each highlight
   and bookmark its CFI (keyword: annotation-cfi) *)
fun _cfi_missing_walk {count:nat} .<count>. (annotations: !annotations(count), after: Int, best: Int): Int =
  case+ annotations of
  | annotations_nil() => best
  | @annotations_cons(kind, chapter, start_node, start_offset, end_node, end_offset, _, made_at, _, _, _, _, _, _, _, rest) => let
      val wanted = (if chapter > after then (if best < 0 then true else chapter < best) else false): bool
      val missing = (if wanted then let
          val @(id_high, id_low) = _id_of(kind, chapter, start_node, start_offset, end_node, end_offset, made_at)
          val @(have, have_len) = _cfi_of(!_book_id_high, !_book_id_low, id_high, id_low, false)
          val () = $A.free<byte>(have)
        in have_len <= 0 end else false): bool
      val next = _cfi_missing_walk(rest, after, (if missing then chapter else best): Int)
      prval () = fold@(annotations)
    in next end

#pub fn annot_cfi_missing_after (after: Int): Int

implement annot_cfi_missing_after (after) =
  if ~_changeable() then ~1
  else let
    val cell = _take()
    val+ @AnnotationsCell(annotations, _) = cell
    val found = _cfi_missing_walk(annotations, after, ~1)
    prval () = fold@(cell)
    val () = _put(cell)
  in found end

(* The CFI of a book's place, the start of its content node anchor in the chapter whose text is data (its place index in the spine),
   written into buffer: how many bytes, 0 when it has none (quire#903, keyword: place-cfi) *)
#pub fn annot_place_cfi_text {l:agz}{n:pos}{cs:$A.cells}{tree_size:nat}{buffer_loc:agz}
  (data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), nodes: !$X.xml_node_list(n, tree_size), index: Nat, anchor: Int,
   buffer: !$A.arr(byte, buffer_loc, 255)): [k:nat | k < 256] int k

implement annot_place_cfi_text (data, bytes, nodes, index, anchor, buffer) = _cfi_text(data, bytes, nodes, index, anchor, 0, buffer)

(* ============================================================
   Backup and sync: a book's annotations as JSON
   ============================================================ *)

(* The bytes one annotation takes in JSON, at most *)
#define JSON_MAX 18200
(* The bytes one deletion takes in JSON, at most *)
#define TOMB_JSON_MAX 56

fn _kind_json {l:agz}{arena:addr}{n:nat}{position:nat | position + 44 <= n}
  (out: !$A.arrx(byte, l, n, arena), position: int position, kind: annotation_kind): [next:int | position < next; next <= position + 44] int next =
  case+ kind of
  | Bookmark() => jw_lit(out, position, "{\"kind\":\"bookmark\"")
  | OrangeHighlight() => jw_lit(out, position, "{\"kind\":\"highlight\",\"style\":\"orange\"")
  | UnderlinedHighlight() => jw_lit(out, position, "{\"kind\":\"highlight\",\"style\":\"underline\"")
  | YellowHighlight() => jw_lit(out, position, "{\"kind\":\"highlight\",\"style\":\"yellow\"")

(* An annotation's print page, ',"printPage":"214"', when it has one *)
fn _print_page_json {l,label_loc:agz}{arena:addr}{n:int}{label_size:pos}{label_len:nat | label_len < label_size; label_len <= LABEL_MAX}{position:nat | position + 15 + 6 * LABEL_MAX <= n}
  (out: !$A.arrx(byte, l, n, arena), position: int position, label: !$A.arr(byte, label_loc, label_size), label_len: int label_len)
  : [next:nat | next <= position + 15 + 6 * LABEL_MAX] int next =
  if label_len <= 0 then position
  else let
    val print_page_at = jw_lit(out, position, ",\"printPage\":")
  in jw_str(out, print_page_at, label, label_len) end

(* An annotation's CFIs, ',"cfi":"epubcfi(...)"' and ',"endCfi":"epubcfi(...)"', each when it has one (keyword: annotation-cfi) *)
fn _cfi_json {l,start_loc,finish_loc:agz}{arena:addr}{n:int}{start_size,finish_size:pos}{start_len,finish_len:nat | start_len < start_size; finish_len < finish_size; start_len <= CFI_MAX; finish_len <= CFI_MAX}{position:nat | position + 3100 <= n}
  (out: !$A.arrx(byte, l, n, arena), position: int position, start: !$A.arr(byte, start_loc, start_size), start_len: int start_len, finish: !$A.arr(byte, finish_loc, finish_size), finish_len: int finish_len)
  : [next:nat | next <= position + 3100] int next = let
  val after_start = (if start_len <= 0 then position else let
      val start_at = jw_lit(out, position, ",\"cfi\":")
    in jw_str(out, start_at, start, start_len) end): [after:nat | after <= position + 1540] int after
in
  if finish_len <= 0 then after_start
  else let
    val finish_at = jw_lit(out, after_start, ",\"endCfi\":")
  in jw_str(out, finish_at, finish, finish_len) end
end

(* One annotation as JSON, after a comma unless it is the first *)
fn _json_chunk {text_loc,note_loc,label_loc:agz}{text_len:nat | text_len <= TEXT_MAX}{note_len:nat | note_len <= NOTE_MAX}{label_len:nat | label_len <= LABEL_MAX}
  (kind: annotation_kind, chapter: Int, start_node: Int, start_offset: Int, end_node: Int, end_offset: Int, page: Int, made_at: Int, modified: Int,
   text: !$A.arr(byte, text_loc, text_len + 1), text_len: int text_len, note: !$A.arr(byte, note_loc, note_len + 1), note_len: int note_len,
   label: !$A.arr(byte, label_loc, label_len + 1), label_len: int label_len, first: bool): jchunk =
  case+ piece_new(JSON_MAX) of
  | ~NoPiece() => JNone()
  | ~Piece(owner, out) => let
      val after_comma = (if first then 0 else jw_lit(out, 0, ",")): [after:nat | after <= 1] int after
      val after_kind = _kind_json(out, after_comma, kind)
      (* its id (made from what never changes in it) and when it last
         changed, which sync goes by *)
      val @(id_high, id_low) = _id_of(kind, chapter, start_node, start_offset, end_node, end_offset, made_at)
      val id_at = jw_lit(out, after_kind, ",\"id\":")
      val after_id = jw_id(out, id_at, id_high, id_low)
      val modified_at = jw_lit(out, after_id, ",\"modified\":")
      val after_modified = jw_stamp(out, modified_at, modified)
      val chapter_at = jw_lit(out, after_modified, ",\"chapter\":")
      val after_chapter = jw_int(out, chapter_at, chapter)
      val node_at = jw_lit(out, after_chapter, ",\"node\":")
      val after_node = jw_int(out, node_at, start_node)
      val offset_at = jw_lit(out, after_node, ",\"offset\":")
      val after_offset = jw_int(out, offset_at, start_offset)
      val end_node_at = jw_lit(out, after_offset, ",\"endNode\":")
      val after_end_node = jw_int(out, end_node_at, end_node)
      val end_offset_at = jw_lit(out, after_end_node, ",\"endOffset\":")
      val after_end_offset = jw_int(out, end_offset_at, end_offset)
      val page_at = jw_lit(out, after_end_offset, ",\"page\":")
      val after_page = jw_int(out, page_at, page)
      val time_at = jw_lit(out, after_page, ",\"time\":")
      val after_time = jw_int(out, time_at, made_at)
      val text_at = jw_lit(out, after_time, ",\"text\":")
      val after_text = jw_str(out, text_at, text, text_len)
      val note_at = jw_lit(out, after_text, ",\"note\":")
      val after_note = jw_str(out, note_at, note, note_len)
      (* the print page, when it was made on one *)
      val after_print_page = _print_page_json(out, after_note, label, label_len)
      (* its CFIs, when it has them (keyword: annotation-cfi) *)
      val @(cfi_start, cfi_start_len) = _cfi_of(!_cfi_book_high, !_cfi_book_low, id_high, id_low, false)
      val @(cfi_finish, cfi_finish_len) = _cfi_of(!_cfi_book_high, !_cfi_book_low, id_high, id_low, true)
      val after_cfi = _cfi_json(out, after_print_page, cfi_start, cfi_start_len, cfi_finish, cfi_finish_len)
      val () = $A.free<byte>(cfi_start)
      val () = $A.free<byte>(cfi_finish)
      val after_brace = jw_lit(out, after_cfi, "}")
    in jchunk_cut(owner, out, after_brace) end

(* The annotations as JSON after what file has, a chunk each (keyword: annotation-count) *)
fun _json_chunks {count:nat} .<count>. (annotations: !annotations(count), first: bool, file: jfile(FILE_BYTES_MAX)): jfile(FILE_BYTES_MAX) =
  case+ annotations of
  | annotations_nil() => file
  | annotations_cons(kind, chapter, start_node, start_offset, end_node, end_offset, page, made_at, modified, text, text_len, note, note_len, label, label_len, rest) =>
    _json_chunks(rest, false, jfile_push(file, FILE_BYTES_MAX,
      _json_chunk(kind, chapter, start_node, start_offset, end_node, end_offset, page, made_at, modified, text, text_len, note, note_len, label, label_len, first)))

(* The chunks of file in one, none when one of them is none *)
fn _joined (file: jfile(FILE_BYTES_MAX)): jchunk =
  case+ jfile_join(file) of
  | ~JNoWhole() => JNone()
  | ~JWhole(owner, out, size) => JChunk(owner, out, size)

(* '[' and the annotations *)
fn _json_opened {count:nat} (annotations: !annotations(count)): jfile(FILE_BYTES_MAX) =
  _json_chunks(annotations, true, jfile_push(jfile_new{FILE_BYTES_MAX}(), FILE_BYTES_MAX, jchunk_text("[")))

(* The first left deletions of tombs, each after a comma but the first *)
fun _json_tombs {l:agz}{arena:addr}{n:int}{count:nat}{left:nat}{position:nat | position + TOMB_JSON_MAX * left <= n} .<left>.
  (out: !$A.arrx(byte, l, n, arena), position: int position, tombs: !tombs(count), left: int left, first: bool)
  : [next:nat | next <= position + TOMB_JSON_MAX * left] int next =
  if left <= 0 then position
  else case+ tombs of
  | TombsNil() => position
  | TombsCons(id_high, id_low, stamp, rest) => let
      val opened = (if first then jw_lit(out, position, "{\"id\":") else jw_lit(out, position, ",{\"id\":"))
        : [after:int | position < after; after <= position + 7] int after
      val after_id = jw_id(out, opened, id_high, id_low)
      val modified_at = jw_lit(out, after_id, ",\"modified\":")
      val after_modified = jw_stamp(out, modified_at, stamp)
      val closed = jw_lit(out, after_modified, "}")
    in _json_tombs(out, closed, rest, left - 1, false) end

(* '],"deleted":[', the deletions and ']' *)
fn _tombs_chunk {count:nat | count <= TOMBSTONES_MAX} (tombs: !tombs(count)): jchunk = let
  val count = _tombs_count(tombs)
in
  case+ piece_new(16 + TOMB_JSON_MAX * count) of
  | ~NoPiece() => JNone()
  | ~Piece(owner, out) => let
      val deleted_start = jw_lit(out, 0, "],\"deleted\":[")
      val deleted_end = _json_tombs(out, deleted_start, tombs, count, true)
      val () = $A.write_byte(out, deleted_end, 93)
    in JChunk(owner, out, deleted_end + 1) end
end

(* The annotations stored in stored[0, n) (a book's "a" record) as a
   JSON array; none when the memory cannot be had or this is no record,
   and none said apart when one of them is of a kind not known (a backup
   without it would look whole) *)
#pub datavtype annotations_json =
  | AnnotationsJson of (jchunk)
  | AnnotationsNotKnown of ()

#pub fn annot_json {l:agz}{arena:addr}{n:nat} (stored: !$A.arrx(byte, l, n, arena), n: int n): annotations_json

implement annot_json (stored, n) =
  if ~_is_record(_version(stored, n)) then AnnotationsJson(JNone())
  else let
    val @(annotations, _, tombs, not_known) = _parse_record(stored, n)
    val () = _tombs_free(tombs)
  in
    if not_known > 0 then let val () = annotations_free(annotations) in AnnotationsNotKnown() end
    else let
      val opened = _json_opened(annotations)
      val () = annotations_free(annotations)
    in AnnotationsJson(_joined(jfile_push(opened, FILE_BYTES_MAX, jchunk_text("]")))) end
  end

(* A copy of source[0, source_len), in source_len + 1 bytes *)
fn _copy_prefix_or_whole {l:agz}{n:pos}{source_len:nat | source_len <= n; source_len < 1048576} (source: !$A.arr(byte, l, n), source_len: int source_len): [copy_loc:agz] $A.arr(byte, copy_loc, source_len + 1) = let
  val prefix_copy = $A.alloc<byte>(source_len + 1)
  val () = _copy_bytes(source, prefix_copy, source_len, 0)
in prefix_copy end

(* An annotation's number members *)
datatype number_member = ChapterMember | NodeMember | OffsetMember | EndNodeMember | EndOffsetMember | PageMember | TimeMember

(* Where a number member is kept in values (_members) *)
fn _member_slot (member: number_member): [slot:pos | slot < 8] int slot =
  case+ member of
  | ChapterMember() => 1 | NodeMember() => 2 | OffsetMember() => 3 | EndNodeMember() => 4
  | EndOffsetMember() => 5 | PageMember() => 6 | TimeMember() => 7

(* The number member a key names, if it names one *)
fn _number_member {key_loc:agz}{key_len:nat | key_len <= 16} (key: !$A.arr(byte, key_loc, 16), key_len: int key_len): $R.option(number_member) =
  if jr_key_is(key, key_len, "chapter") then $R.some(ChapterMember())
  else if jr_key_is(key, key_len, "node") then $R.some(NodeMember())
  else if jr_key_is(key, key_len, "offset") then $R.some(OffsetMember())
  else if jr_key_is(key, key_len, "endNode") then $R.some(EndNodeMember())
  else if jr_key_is(key, key_len, "endOffset") then $R.some(EndOffsetMember())
  else if jr_key_is(key, key_len, "page") then $R.some(PageMember())
  else if jr_key_is(key, key_len, "time") then $R.some(TimeMember())
  else $R.none()

(* An annotation's numbers as they are read: values[0] its kind,
   values[1, 8) the numbers _number_member names, values[8] a
   highlight's style, values[9] when it last changed (0 when the file
   does not say: it changed when it was made) *)
#define VALUES 10

(* A number member's value at value_at, kept in values[member] *)
fn _number_member_at {json_loc,values_loc:agz}{arena:addr}{json_size:nat}{value_at:nat | value_at <= json_size}{member:nat | member < 8}
  (json: !$A.arrx(byte, json_loc, json_size, arena), json_size: int json_size, value_at: int value_at, values: !$A.arr(Int, values_loc, VALUES), member: int member): [next:int | value_at <= next; next <= json_size] int next = let
  val @(ok, value, next) = jr_int(json, json_size, value_at)
in
  if ok then let val () = $A.set<Int>(values, member, value) in next end
  else jr_skip(json, json_size, value_at)
end

(* The modified member's value at value_at, kept in values[9] *)
fn _modified_member_at {json_loc,values_loc:agz}{arena:addr}{json_size:nat}{value_at:nat | value_at <= json_size}
  (json: !$A.arrx(byte, json_loc, json_size, arena), json_size: int json_size, value_at: int value_at, values: !$A.arr(Int, values_loc, VALUES)): [next:int | value_at <= next; next <= json_size] int next = let
  val @(ok, stamp, next) = jr_stamp(json, json_size, value_at)
in
  if ok then let val () = $A.set<Int>(values, 9, stamp) in next end
  else jr_skip(json, json_size, value_at)
end

(* The kind member's value at value_at, kept in values[0]: 1 for a highlight ("highlight" or 1), 0 for a bookmark
   ("bookmark" or 0), -1 for a kind this version does not know (keyword: stored choice) *)
fn _kind_member_at {json_loc,key_loc,values_loc:agz}{arena:addr}{json_size:nat}{value_at:nat | value_at < json_size}
  (json: !$A.arrx(byte, json_loc, json_size, arena), json_size: int json_size, value_at: int value_at, key: !$A.arr(byte, key_loc, 16), values: !$A.arr(Int, values_loc, VALUES)): [next:int | value_at < next; next <= json_size] int next =
  if jr_is(json, json_size, value_at, 34) then let
    val @(ok, kind_len, next) = jr_str(json, json_size, value_at, key, 16)
    val () = $A.set<Int>(values, 0, (if ~ok then ~1 else if jr_text_is(key, kind_len, "highlight") then 1
      else if jr_text_is(key, kind_len, "bookmark") then 0 else ~1))
  in next end
  else let
    val @(ok, kind_number, next) = jr_int(json, json_size, value_at)
    val () = $A.set<Int>(values, 0, (if ~ok then ~1 else if kind_number = 1 then 1 else if kind_number = 0 then 0 else ~1))
  in if next > value_at then next else jr_skip(json, json_size, value_at + 1) end

(* A highlight's style member's value at value_at, kept in values[8]: 0 yellow, 1 orange, 2 underline, -1 for a
   style this version does not know (keyword: stored choice) *)
fn _style_member_at {json_loc,key_loc,values_loc:agz}{arena:addr}{json_size:nat}{value_at:nat | value_at < json_size}
  (json: !$A.arrx(byte, json_loc, json_size, arena), json_size: int json_size, value_at: int value_at, key: !$A.arr(byte, key_loc, 16), values: !$A.arr(Int, values_loc, VALUES)): [next:int | value_at <= next; next <= json_size] int next =
  if jr_is(json, json_size, value_at, 34) then let
    val @(ok, style_len, next) = jr_str(json, json_size, value_at, key, 16)
    val () = $A.set<Int>(values, 8, (if ~ok then ~1 else if jr_text_is(key, style_len, "yellow") then 0
      else if jr_text_is(key, style_len, "orange") then 1 else if jr_text_is(key, style_len, "underline") then 2 else ~1))
  in next end
  else let val () = $A.set<Int>(values, 8, ~1) in jr_skip(json, json_size, value_at) end

(* The members of an annotation's object from position, to its closing
   brace: its numbers (and a highlight's style) into values, its text
   into text_buffer[0, text_len), its note into note_buffer[0, note_len)
   and its print page into label_buffer[0, label_len) (a label longer
   than LABEL_MAX is not one the reader makes, and is left out), its CFIs
   into cfi_buffer[0, cfi_len) and finish_buffer[0, finish_len) (a CFI
   that does not fit their 255 bytes is none: keyword annotation-cfi). Its
   id is not read: it is made from what never changes in it *)
fun _members {json_loc,key_loc,text_loc,note_loc,label_loc,cfi_loc,finish_loc,values_loc:agz}{arena:addr}{json_size:nat}{position:nat | position <= json_size}{text_len:nat | text_len <= TEXT_MAX}{note_len:nat | note_len <= NOTE_MAX}{label_len:nat | label_len <= LABEL_MAX}{cfi_len,finish_len:nat | cfi_len < 256; finish_len < 256} .<json_size - position>.
  (json: !$A.arrx(byte, json_loc, json_size, arena), json_size: int json_size, position: int position, key: !$A.arr(byte, key_loc, 16),
   text_buffer: !$A.arr(byte, text_loc, TEXT_MAX), note_buffer: !$A.arr(byte, note_loc, NOTE_MAX), label_buffer: !$A.arr(byte, label_loc, LABEL_MAX + 1), cfi_buffer: !$A.arr(byte, cfi_loc, 255), finish_buffer: !$A.arr(byte, finish_loc, 255), values: !$A.arr(Int, values_loc, VALUES), text_len: int text_len, note_len: int note_len, label_len: int label_len, cfi_len: int cfi_len, finish_len: int finish_len)
  : [next:int | position <= next; next <= json_size][new_text_len:nat | new_text_len <= TEXT_MAX][new_note_len:nat | new_note_len <= NOTE_MAX][new_label_len:nat | new_label_len <= LABEL_MAX][new_cfi_len,new_finish_len:nat | new_cfi_len < 256; new_finish_len < 256] @(bool, int new_text_len, int new_note_len, int new_label_len, int new_cfi_len, int new_finish_len, int next) = let
  val member_at = jr_ws(json, json_size, position)
in
  if member_at >= json_size then @(false, text_len, note_len, label_len, cfi_len, finish_len, json_size)
  else if jr_is(json, json_size, member_at, 125) then @(true, text_len, note_len, label_len, cfi_len, finish_len, member_at + 1)
  else if jr_is(json, json_size, member_at, 44) then _members(json, json_size, member_at + 1, key, text_buffer, note_buffer, label_buffer, cfi_buffer, finish_buffer, values, text_len, note_len, label_len, cfi_len, finish_len)
  else let
    val @(read, value_at) = jr_key(json, json_size, member_at, key, 16)
  in case+ read of
    | ~KeyNone() => @(false, text_len, note_len, label_len, cfi_len, finish_len, value_at)
    | ~KeyLonger() => _members(json, json_size, jr_skip(json, json_size, value_at), key, text_buffer, note_buffer, label_buffer, cfi_buffer, finish_buffer, values, text_len, note_len, label_len, cfi_len, finish_len)
    | ~KeyWhole(key_len) =>
      if value_at >= json_size then @(false, text_len, note_len, label_len, cfi_len, finish_len, value_at)
    else if jr_key_is(key, key_len, "text") then let
      val @(read_ok, read_text_len, after) = jr_str(json, json_size, value_at, text_buffer, TEXT_MAX)
    in if read_ok then _members(json, json_size, after, key, text_buffer, note_buffer, label_buffer, cfi_buffer, finish_buffer, values, read_text_len, note_len, label_len, cfi_len, finish_len) else @(false, text_len, note_len, label_len, cfi_len, finish_len, after) end
    else if jr_key_is(key, key_len, "note") then let
      val @(read_ok, read_note_len, after) = jr_str(json, json_size, value_at, note_buffer, NOTE_MAX)
    in if read_ok then _members(json, json_size, after, key, text_buffer, note_buffer, label_buffer, cfi_buffer, finish_buffer, values, text_len, read_note_len, label_len, cfi_len, finish_len) else @(false, text_len, note_len, label_len, cfi_len, finish_len, after) end
    else if jr_key_is(key, key_len, "printPage") then let
      val @(read_ok, read_label_len, after) = jr_str(json, json_size, value_at, label_buffer, LABEL_MAX + 1)
    in
      if ~read_ok then @(false, text_len, note_len, label_len, cfi_len, finish_len, after)
      else if read_label_len > LABEL_MAX then _members(json, json_size, after, key, text_buffer, note_buffer, label_buffer, cfi_buffer, finish_buffer, values, text_len, note_len, 0, cfi_len, finish_len)
      else _members(json, json_size, after, key, text_buffer, note_buffer, label_buffer, cfi_buffer, finish_buffer, values, text_len, note_len, read_label_len, cfi_len, finish_len)
    end
    else if jr_key_is(key, key_len, "cfi") then let
      val @(read, after) = jr_str_whole(json, json_size, value_at, cfi_buffer, 255)
    in
      case+ read of
      | ~StrWhole(read_cfi_len) => _members(json, json_size, after, key, text_buffer, note_buffer, label_buffer, cfi_buffer, finish_buffer, values, text_len, note_len, label_len, read_cfi_len, finish_len)
      | ~StrCut() => _members(json, json_size, after, key, text_buffer, note_buffer, label_buffer, cfi_buffer, finish_buffer, values, text_len, note_len, label_len, 0, finish_len)
      | ~StrNone() => @(false, text_len, note_len, label_len, cfi_len, finish_len, after)
    end
    else if jr_key_is(key, key_len, "endCfi") then let
      val @(read, after) = jr_str_whole(json, json_size, value_at, finish_buffer, 255)
    in
      case+ read of
      | ~StrWhole(read_finish_len) => _members(json, json_size, after, key, text_buffer, note_buffer, label_buffer, cfi_buffer, finish_buffer, values, text_len, note_len, label_len, cfi_len, read_finish_len)
      | ~StrCut() => _members(json, json_size, after, key, text_buffer, note_buffer, label_buffer, cfi_buffer, finish_buffer, values, text_len, note_len, label_len, cfi_len, 0)
      | ~StrNone() => @(false, text_len, note_len, label_len, cfi_len, finish_len, after)
    end
    else if jr_key_is(key, key_len, "kind") then _members(json, json_size, _kind_member_at(json, json_size, value_at, key, values), key, text_buffer, note_buffer, label_buffer, cfi_buffer, finish_buffer, values, text_len, note_len, label_len, cfi_len, finish_len)
    else if jr_key_is(key, key_len, "style") then _members(json, json_size, _style_member_at(json, json_size, value_at, key, values), key, text_buffer, note_buffer, label_buffer, cfi_buffer, finish_buffer, values, text_len, note_len, label_len, cfi_len, finish_len)
    else if jr_key_is(key, key_len, "modified") then _members(json, json_size, _modified_member_at(json, json_size, value_at, values), key, text_buffer, note_buffer, label_buffer, cfi_buffer, finish_buffer, values, text_len, note_len, label_len, cfi_len, finish_len)
    else (case+ _number_member(key, key_len) of
      | ~$R.some(member) => _members(json, json_size, _number_member_at(json, json_size, value_at, values, _member_slot(member)), key, text_buffer, note_buffer, label_buffer, cfi_buffer, finish_buffer, values, text_len, note_len, label_len, cfi_len, finish_len)
      | ~$R.none() => _members(json, json_size, jr_skip(json, json_size, value_at), key, text_buffer, note_buffer, label_buffer, cfi_buffer, finish_buffer, values, text_len, note_len, label_len, cfi_len, finish_len)
      )
  end
end

fun _zero_values {values_loc:agz}{i:nat | i <= VALUES} .<VALUES - i>. (values: !$A.arr(Int, values_loc, VALUES), i: int i): void =
  if i >= VALUES then () else let val () = $A.set<Int>(values, i, 0) in _zero_values(values, i + 1) end

(* The annotations of a JSON array's items from position, to its closing
   bracket, onto annotations; one whose kind or style
   this version does not know is none of them, and is counted (keyword: stored choice) *)
fun _items {json_loc,key_loc,text_loc,note_loc,label_loc,cfi_loc,finish_loc,values_loc:agz}{arena:addr}{json_size:nat}{position:nat | position <= json_size}{count:nat} .<json_size - position>.
  (json: !$A.arrx(byte, json_loc, json_size, arena), json_size: int json_size, position: int position, key: !$A.arr(byte, key_loc, 16),
   text_buffer: !$A.arr(byte, text_loc, TEXT_MAX), note_buffer: !$A.arr(byte, note_loc, NOTE_MAX), label_buffer: !$A.arr(byte, label_loc, LABEL_MAX + 1), cfi_buffer: !$A.arr(byte, cfi_loc, 255), finish_buffer: !$A.arr(byte, finish_loc, 255), values: !$A.arr(Int, values_loc, VALUES), annotations: annotations(count), count: int count, not_known: int)
  : [total:nat] @(bool, annotations(total), int total, int) = let
  val item_at = jr_ws(json, json_size, position)
in
  if item_at >= json_size then @(false, annotations, count, not_known)
  else if jr_is(json, json_size, item_at, 93) then @(true, annotations, count, not_known)
  else if jr_is(json, json_size, item_at, 44) then _items(json, json_size, item_at + 1, key, text_buffer, note_buffer, label_buffer, cfi_buffer, finish_buffer, values, annotations, count, not_known)
  else if jr_is(json, json_size, item_at, 123) then let
    val () = _zero_values(values, 0)
    val @(ok, text_len, note_len, label_len, cfi_len, finish_len, after) = _members(json, json_size, item_at + 1, key, text_buffer, note_buffer, label_buffer, cfi_buffer, finish_buffer, values, 0, 0, 0, 0, 0)
  in
    if ~ok then @(false, annotations, count, not_known)
    else if $A.get<Int>(values, 0) < 0 || $A.get<Int>(values, 8) < 0 then
      _items(json, json_size, after, key, text_buffer, note_buffer, label_buffer, cfi_buffer, finish_buffer, values, annotations, count, not_known + 1)
    else let
      val text = _copy_prefix_or_whole(text_buffer, text_len)
      val note = _copy_prefix_or_whole(note_buffer, note_len)
      val label = _copy_prefix_or_whole(label_buffer, label_len)
      (* a highlight's kind is its style's *)
      val kind = (if $A.get<Int>(values, 0) = 0 then Bookmark() else if $A.get<Int>(values, 8) = 1 then OrangeHighlight()
        else if $A.get<Int>(values, 8) = 2 then UnderlinedHighlight() else YellowHighlight()): annotation_kind
      val made_at = $A.get<Int>(values, 7)
      val modified = $A.get<Int>(values, 9)
      val modified = (if modified > 0 then modified else stamp_of_minutes(made_at)): Int
      val added = _insert(kind, $A.get<Int>(values, 1), $A.get<Int>(values, 2), $A.get<Int>(values, 3),
                    $A.get<Int>(values, 4), $A.get<Int>(values, 5), $A.get<Int>(values, 6), made_at, modified,
                    text, text_len, note, note_len, label, label_len, annotations)
      (* the CFIs it came with (keyword: annotation-cfi) *)
      val () = (if cfi_len > 0 || finish_len > 0 then let
          val @(cfi_id_high, cfi_id_low) = _id_of(kind, $A.get<Int>(values, 1), $A.get<Int>(values, 2), $A.get<Int>(values, 3), $A.get<Int>(values, 4), $A.get<Int>(values, 5), made_at)
        in _cfi_set(!_cfi_book_high, !_cfi_book_low, cfi_id_high, cfi_id_low, cfi_buffer, cfi_len, finish_buffer, finish_len) end
        else ())
    in _items(json, json_size, after, key, text_buffer, note_buffer, label_buffer, cfi_buffer, finish_buffer, values, added, count + 1, not_known) end
  end
  else @(false, annotations, count, not_known)
end

(* The annotations of the JSON array at position (in a file the user
   picked, or sync's, checked here as it is read): whether it was read
   whole, the annotations, and how many are of a kind or style not known *)
fn _array {json_loc:agz}{arena:addr}{json_size:nat}{position:nat | position < json_size}
  (json: !$A.arrx(byte, json_loc, json_size, arena), json_size: int json_size, position: int position)
  : [count:nat] @(bool, annotations(count), int count, int) =
  if ~jr_is(json, json_size, position, 91) then @(false, annotations_nil(), 0, 0)
  else let
    val key = $A.alloc<byte>(16)
    val text_buffer = $A.alloc<byte>(TEXT_MAX)
    val note_buffer = $A.alloc<byte>(NOTE_MAX)
    val label_buffer = $A.alloc<byte>(LABEL_MAX + 1)
    val cfi_buffer = $A.alloc<byte>(255)
    val finish_buffer = $A.alloc<byte>(255)
    val values = $A.alloc<Int>(VALUES)
    val @(ok, annotations, count, not_known) = _items(json, json_size, position + 1, key, text_buffer, note_buffer, label_buffer, cfi_buffer, finish_buffer, values, annotations_nil(), 0, 0)
    val () = $A.free<byte>(key)
    val () = $A.free<byte>(text_buffer)
    val () = $A.free<byte>(note_buffer)
    val () = $A.free<byte>(label_buffer)
    val () = $A.free<byte>(cfi_buffer)
    val () = $A.free<byte>(finish_buffer)
    val () = $A.free<Int>(values)
  in @(ok, annotations, count, not_known) end

(* Stores the annotations of the JSON array at position (in a backup the
   user picked, checked here as it is read) as book id_high, id_low's;
   how many, or -1 when the array cannot be read, and how many were left
   out, their kind or style not known *)
#pub fn annot_json_store {json_loc:agz}{arena:addr}{json_size:nat}{position:nat | position <= json_size}
  (json: !$A.arrx(byte, json_loc, json_size, arena), json_size: int json_size, position: int position, id_high: int, id_low: int): @(int, int)

implement annot_json_store (json, json_size, position, id_high, id_low) =
  if position >= json_size then @(~1, 0)
  else let
    val () = annot_cfi_book(id_high, id_low)
    val () = _cfi_forget_book(id_high, id_low)
    val @(ok, annotations, count, not_known) = _array(json, json_size, position)
  in
    if ok then let
      val none = TombsNil()
      val () = _store(id_high, id_low, annotations, none)
      val () = _tombs_free(none)
      val () = annotations_free(annotations)
      val () = _cfi_forget_book(id_high, id_low)
    in @(count, not_known) end
    else let val () = annotations_free(annotations) in @(~1, not_known) end
  end

(* ============================================================
   Sync: the annotations of two devices, merged
   ============================================================ *)

(* The deletions of a JSON array of {"id", "modified"} objects from
   position, to its closing bracket, onto tombs *)
fun _tomb_members {json_loc,key_loc:agz}{arena:addr}{json_size:nat}{position:nat | position <= json_size} .<json_size - position>.
  (json: !$A.arrx(byte, json_loc, json_size, arena), json_size: int json_size, position: int position,
   key: !$A.arr(byte, key_loc, 16), found: bool, id_high: Int, id_low: Int, stamp: Int)
  : [next:int | position <= next; next <= json_size] @(bool, bool, Int, Int, Int, int next) = let
  val member_at = jr_ws(json, json_size, position)
in
  if member_at >= json_size then @(false, found, id_high, id_low, stamp, json_size)
  else if jr_is(json, json_size, member_at, 125) then @(true, found, id_high, id_low, stamp, member_at + 1)
  else if jr_is(json, json_size, member_at, 44) then _tomb_members(json, json_size, member_at + 1, key, found, id_high, id_low, stamp)
  else let
    val @(read, value_at) = jr_key(json, json_size, member_at, key, 16)
  in case+ read of
    | ~KeyNone() => @(false, found, id_high, id_low, stamp, value_at)
    | ~KeyLonger() => _tomb_members(json, json_size, jr_skip(json, json_size, value_at), key, found, id_high, id_low, stamp)
    | ~KeyWhole(key_len) =>
      if jr_key_is(key, key_len, "id") then let
      val @(id_ok, high, low, after) = jr_id(json, json_size, value_at)
    in _tomb_members(json, json_size, after, key, id_ok, high, low, stamp) end
    else if jr_key_is(key, key_len, "modified") then let
      val @(stamp_ok, read_stamp, after) = jr_stamp(json, json_size, value_at)
    in
      if stamp_ok then _tomb_members(json, json_size, after, key, found, id_high, id_low, read_stamp)
      else _tomb_members(json, json_size, jr_skip(json, json_size, value_at), key, found, id_high, id_low, stamp)
    end
    else _tomb_members(json, json_size, jr_skip(json, json_size, value_at), key, found, id_high, id_low, stamp)
  end
end

fun _tomb_items {json_loc,key_loc:agz}{arena:addr}{json_size:nat}{position:nat | position <= json_size}{count:nat} .<json_size - position>.
  (json: !$A.arrx(byte, json_loc, json_size, arena), json_size: int json_size, position: int position,
   key: !$A.arr(byte, key_loc, 16), tombs: tombs(count)): [total:nat] tombs(total) = let
  val item_at = jr_ws(json, json_size, position)
in
  if item_at >= json_size then tombs
  else if jr_is(json, json_size, item_at, 93) then tombs
  else if jr_is(json, json_size, item_at, 44) then _tomb_items(json, json_size, item_at + 1, key, tombs)
  else if jr_is(json, json_size, item_at, 123) then let
    val @(closed, found, id_high, id_low, stamp, after) = _tomb_members(json, json_size, item_at + 1, key, false, 0, 0, 0)
  in
    if ~closed then tombs
    else if found then (if stamp > 0 then _tomb_items(json, json_size, after, key, _tomb_put(tombs, id_high, id_low, stamp))
      else _tomb_items(json, json_size, after, key, tombs))
    else _tomb_items(json, json_size, after, key, tombs)
  end
  else tombs
end

(* The deletions of the JSON array at position, or none *)
fn _tomb_array {json_loc:agz}{arena:addr}{json_size:nat}{position:int | ~1 <= position; position <= json_size}
  (json: !$A.arrx(byte, json_loc, json_size, arena), json_size: int json_size, position: int position): [total:nat] tombs(total) =
  if position < 0 then TombsNil()
  else if position >= json_size then TombsNil()
  else if ~jr_is(json, json_size, position, 91) then TombsNil()
  else let
    val key = $A.alloc<byte>(16)
    val tombs = _tomb_items(json, json_size, position + 1, key, TombsNil())
    val () = $A.free<byte>(key)
  in tombs end

(* Whether first[0, first_len) comes after second[0, second_len): the
   longer, or at the first byte they differ, the greater (an order both
   devices agree on, for two changes of a note made at the same stamp) *)
fun _after {first_loc,second_loc:agz}{first_size,second_size:pos}{len:nat | len < first_size; len < second_size}{i:nat | i <= len} .<len - i>.
  (first: !$A.arr(byte, first_loc, first_size), second: !$A.arr(byte, second_loc, second_size), len: int len, i: int i): bool =
  if i >= len then false
  else let
    val first_byte = byte2int0($A.get<byte>(first, i))
    val second_byte = byte2int0($A.get<byte>(second, i))
  in if first_byte <> second_byte then first_byte > second_byte else _after(first, second, len, i + 1) end

fn _note_after {first_loc,second_loc:agz}{first_len,second_len:nat}
  (first: !$A.arr(byte, first_loc, first_len + 1), first_len: int first_len, second: !$A.arr(byte, second_loc, second_len + 1), second_len: int second_len): bool =
  if first_len <> second_len then first_len > second_len
  else _after(first, second, first_len, 0)

(* Whether two annotations are the same one, as their ids say: what never changes in them is the same *)
fn _same_annotation (kind: annotation_kind, chapter: Int, start_node: Int, start_offset: Int, end_node: Int, end_offset: Int, made_at: Int,
  other_kind: annotation_kind, other_chapter: Int, other_start_node: Int, other_start_offset: Int, other_end_node: Int, other_end_offset: Int, other_made_at: Int): bool =
  _same_mark(kind, other_kind) && chapter = other_chapter && start_node = other_start_node && start_offset = other_start_offset
  && end_node = other_end_node && end_offset = other_end_offset && made_at = other_made_at

(* Whether annotations has one that is (kind, chapter, start, end,
   made_at): the same one, as its id says *)
fun _has {count:nat} .<count>. (annotations: !annotations(count), kind: annotation_kind, chapter: Int, start_node: Int, start_offset: Int, end_node: Int, end_offset: Int, made_at: Int): bool =
  case+ annotations of
  | annotations_nil() => false
  | annotations_cons(other_kind, other_chapter, other_start_node, other_start_offset, other_end_node, other_end_offset, _, other_made_at, _, _, _, _, _, _, _, rest) =>
    if _same_annotation(other_kind, other_chapter, other_start_node, other_start_offset, other_end_node, other_end_offset, other_made_at,
         kind, chapter, start_node, start_offset, end_node, end_offset, made_at) then true
    else _has(rest, kind, chapter, start_node, start_offset, end_node, end_offset, made_at)

(* annotations with the other device's version of one of them: the
   later change of the two kept *)
fun _take_later {count:nat}{text_loc,note_loc,label_loc:agz}{text_len:nat | text_len <= TEXT_MAX}{note_len:nat | note_len <= NOTE_MAX}{label_len:nat | label_len <= LABEL_MAX} .<count>.
  (annotations: &annotations(count) >> _, kind: annotation_kind, chapter: Int, start_node: Int, start_offset: Int, end_node: Int, end_offset: Int, page: Int, made_at: Int, modified: Int,
   text: $A.arr(byte, text_loc, text_len + 1), text_len: int text_len, note: $A.arr(byte, note_loc, note_len + 1), note_len: int note_len,
   label: $A.arr(byte, label_loc, label_len + 1), label_len: int label_len): void =
  case+ annotations of
  | annotations_nil() => let
      val () = $A.free<byte>(text)
      val () = $A.free<byte>(note)
    in $A.free<byte>(label) end
  | @annotations_cons(other_kind, other_chapter, other_start_node, other_start_offset, other_end_node, other_end_offset, _, other_made_at, other_modified, _, _, other_note, other_note_len, _, _, rest) =>
    if ~_same_annotation(other_kind, other_chapter, other_start_node, other_start_offset, other_end_node, other_end_offset, other_made_at,
         kind, chapter, start_node, start_offset, end_node, end_offset, made_at) then let
      val () = _take_later(rest, kind, chapter, start_node, start_offset, end_node, end_offset, page, made_at, modified, text, text_len, note, note_len, label, label_len)
      prval () = fold@(annotations)
    in end
    else let
      val later = (if modified > other_modified then true else if modified < other_modified then false
        else _note_after(note, note_len, other_note, other_note_len)): bool
      prval () = fold@(annotations)
    in
      if later then let
        val+ ~annotations_cons(_, _, _, _, _, _, _, _, _, other_text, _, other_note, _, other_label, _, after) = annotations
        val () = $A.free<byte>(other_text)
        val () = $A.free<byte>(other_note)
        val () = $A.free<byte>(other_label)
      in annotations := annotations_cons(kind, chapter, start_node, start_offset, end_node, end_offset, page, made_at, modified, text, text_len, note, note_len, label, label_len, after) end
      else let
        val () = $A.free<byte>(text)
        val () = $A.free<byte>(note)
      in $A.free<byte>(label) end
    end

(* How many annotations a merge keeps (keyword: annotation-count): every one when either side has more than an older Quire
   holds, for a newer one wrote it and none of it is to be lost; else as many as are added to a book here *)
datatype merge_room = MergeEvery | MergeToMost

fn _merge_room (count: int, other_count: int): merge_room =
  if count > ANNOTATIONS_MAX then MergeEvery() else if other_count > ANNOTATIONS_MAX then MergeEvery() else MergeToMost()

fn _has_room (room: merge_room, count: int): bool =
  case+ room of MergeEvery() => true | MergeToMost() => count < ANNOTATIONS_MAX

(* own, merged with others: an annotation both have, the later change
   of the two; one only others has, added (while there is room) *)
fun _merge_lists {count,other_count:nat} .<other_count>.
  (own: annotations(count), count: int count, others: annotations(other_count), room: merge_room): [total:nat] @(annotations(total), int total) =
  case+ others of
  | ~annotations_nil() => @(own, count)
  | ~annotations_cons(kind, chapter, start_node, start_offset, end_node, end_offset, page, made_at, modified, text, text_len, note, note_len, label, label_len, rest) =>
    if _has(own, kind, chapter, start_node, start_offset, end_node, end_offset, made_at) then let
      var merged: annotations(count) = own
      val () = _take_later(merged, kind, chapter, start_node, start_offset, end_node, end_offset, page, made_at, modified, text, text_len, note, note_len, label, label_len)
    in _merge_lists(merged, count, rest, room) end
    else if _has_room(room, count) then
      _merge_lists(_insert(kind, chapter, start_node, start_offset, end_node, end_offset, page, made_at, modified, text, text_len, note, note_len, label, label_len, own), count + 1, rest, room)
    else let
      val () = $A.free<byte>(text)
      val () = $A.free<byte>(note)
      val () = $A.free<byte>(label)
    in _merge_lists(own, count, rest, room) end

(* annotations without those deleted after (or when) they last changed,
   after kept, which is in reverse; the deletions without those of the
   annotations kept (changed since: put back, or edited on another
   device) *)
fun _undeleted {count,tomb_count,kept_count:nat} .<count>.
  (annotations: annotations(count), tombs: tombs(tomb_count), kept: annotations(kept_count), kept_count: int kept_count)
  : [total,left:nat] @(annotations(total), int total, tombs(left)) =
  case+ annotations of
  | ~annotations_nil() => @(_in_order_before(kept, annotations_nil()), kept_count, tombs)
  | ~annotations_cons(kind, chapter, start_node, start_offset, end_node, end_offset, page, made_at, modified, text, text_len, note, note_len, label, label_len, rest) => let
      val @(id_high, id_low) = _id_of(kind, chapter, start_node, start_offset, end_node, end_offset, made_at)
      val deleted_at = _tomb_stamp(tombs, id_high, id_low)
    in
      if (if deleted_at >= 0 then deleted_at >= modified else false) then let
        val () = $A.free<byte>(text)
        val () = $A.free<byte>(note)
        val () = $A.free<byte>(label)
      in _undeleted(rest, tombs, kept, kept_count) end
      else let
        val left_tombs = (if deleted_at >= 0 then _tomb_drop(tombs, id_high, id_low) else tombs): [left:nat] tombs(left)
      in _undeleted(rest, left_tombs, annotations_cons(kind, chapter, start_node, start_offset, end_node, end_offset, page, made_at, modified, text, text_len, note, note_len, label, label_len, kept), kept_count + 1) end
    end

(* own's annotations and deletions merged with those of a file's book
   (its arrays at annotations_at and deleted_at, -1 for none): every
   annotation of either, at its latest change, unless it was deleted
   after; the deletions of the last TOMBSTONE_DAYS; and how many of the
   file's are of a kind not known, which are not among them *)
fn _merged {count,tomb_count:nat}{json_loc:agz}{arena:addr}{json_size:nat}
  {annotations_at,deleted_at:int | ~1 <= annotations_at; annotations_at <= json_size; ~1 <= deleted_at; deleted_at <= json_size}
  (own: annotations(count), count: int count, own_tombs: tombs(tomb_count),
   json: !$A.arrx(byte, json_loc, json_size, arena), json_size: int json_size, annotations_at: int annotations_at, deleted_at: int deleted_at)
  : [total:nat][left:nat | left <= TOMBSTONES_MAX] @(annotations(total), int total, tombs(left), int) = let
  val @(others, other_count, not_known) = (if annotations_at < 0 then @(annotations_nil(), 0, 0)
    else if annotations_at >= json_size then @(annotations_nil(), 0, 0)
    else let val @(_, read, read_count, passed) = _array(json, json_size, annotations_at) in @(read, read_count, passed) end)
    : [other_count:nat] @(annotations(other_count), int other_count, int)
  val @(merged, _) = _merge_lists(own, count, others, _merge_room(count, other_count))
  val tombs = _tombs_union(own_tombs, _tomb_array(json, json_size, deleted_at))
  val @(kept, kept_count, left) = _undeleted(merged, tombs, annotations_nil(), 0)
  val kept_tombs = _tombs_kept(left)
  val () = _tombs_free(left)
in @(kept, kept_count, kept_tombs, not_known) end

(* A book's stored record (its "a" key's content), read, and how many of its annotations are of a kind not known *)
fn _stored_record (own: content_bytes): [count,tomb_count:nat] @(annotations(count), int count, tombs(tomb_count), int) =
  case+ own of
  | ~NoContentBytes() => @(annotations_nil(), 0, TombsNil(), 0)
  | ~ContentBytes(owner, stored, stored_size) => let
      val read = _parse_record(stored, stored_size)
      val () = piece_free(owner, stored)
    in read end

(* Whether this session has said that sync passes over annotations of a kind not known: each sync reads them again *)
val _sync_not_known_told = ref<bool>(false)

fn _sync_not_known_said (): void =
  if !_sync_not_known_told then ()
  else let
    val () = !_sync_not_known_told := true
  in notice_say(SyncAnnotationsNotKnown()) end

(* A book's annotations as sync's file has them, after a merge of those
   stored here (own, the content of its "a" key) with a file's (its
   arrays at annotations_at and deleted_at, -1 for none):
   '[...],"deleted":[...]'; none when the memory cannot be had. Nothing
   is stored *)
#pub fn annot_sync_json {json_loc:agz}{arena:addr}{json_size:nat}
  {annotations_at,deleted_at:int | ~1 <= annotations_at; annotations_at <= json_size; ~1 <= deleted_at; deleted_at <= json_size}
  (own: content_bytes, json: !$A.arrx(byte, json_loc, json_size, arena), json_size: int json_size,
   annotations_at: int annotations_at, deleted_at: int deleted_at): jchunk

implement annot_sync_json (own, json, json_size, annotations_at, deleted_at) = let
  val @(annotations, count, tombs, own_not_known) = _stored_record(own)
  val @(merged, _, kept, file_not_known) = _merged(annotations, count, tombs, json, json_size, annotations_at, deleted_at)
  (* one of a kind not known is not written: it stays in the record of the device it was made on, which is said
     (keyword: stored choice) *)
  val () = (if own_not_known + file_not_known > 0 then _sync_not_known_said() else ())
  val opened = _json_opened(merged)
  val () = annotations_free(merged)
  val deletions = _tombs_chunk(kept)
  val () = _tombs_free(kept)
in _joined(jfile_push(opened, FILE_BYTES_MAX, deletions)) end

(* Every stamp of annotations and tombs, seen: what this device changes
   next is later than them *)
fun _stamps_seen {count:nat} .<count>. (annotations: !annotations(count)): void =
  case+ annotations of
  | annotations_nil() => ()
  | @annotations_cons(_, _, _, _, _, _, _, _, modified, _, _, _, _, _, _, rest) => let
      val () = stamp_seen(modified)
      val () = _stamps_seen(rest)
      prval () = fold@(annotations)
    in end

fun _tomb_stamps_seen {count:nat} .<count>. (tombs: !tombs(count)): void =
  case+ tombs of
  | TombsNil() => ()
  | TombsCons(_, _, stamp, rest) => let val () = stamp_seen(stamp) in _tomb_stamps_seen(rest) end

(* What a file (sync's, once it has been written) has of book id_high,
   id_low's annotations (its arrays at annotations_at and deleted_at, -1
   for none), merged with this device's and stored: with the open
   book's, in the reader (own, its stored record, is not read then);
   with those stored for another *)
#pub fn annot_sync_store {json_loc:agz}{arena:addr}{json_size:nat}
  {annotations_at,deleted_at:int | ~1 <= annotations_at; annotations_at <= json_size; ~1 <= deleted_at; deleted_at <= json_size}
  (own: content_bytes, json: !$A.arrx(byte, json_loc, json_size, arena), json_size: int json_size,
   annotations_at: int annotations_at, deleted_at: int deleted_at, id_high: int, id_low: int): void

implement annot_sync_store (own, json, json_size, annotations_at, deleted_at, id_high, id_low) = let
  (* the CFIs the file holds are this book's *)
  val () = annot_cfi_book(id_high, id_low)
in
  if (if !_book_open then (if !_book_id_high = id_high then !_book_id_low = id_low else false) else false) then let
    val () = (case+ own of
      | ~NoContentBytes() => ()
      | ~ContentBytes(owner, stored, _) => piece_free(owner, stored))
    val+ ~AnnotationsCell(annotations, count) = _take()
    val @(merged, merged_count, kept, _) = _merged(annotations, count, _tombs_take(), json, json_size, annotations_at, deleted_at)
    val () = _stamps_seen(merged)
    val () = _tomb_stamps_seen(kept)
    val () = _put(AnnotationsCell(merged, merged_count))
    val () = _tombs_put(kept)
    val () = _save()
    val () = annot_marks()
    val () = annot_star()
  in _lists_render() end
  else let
    val @(annotations, count, tombs, not_known) = _stored_record(own)
    val () = (if not_known > 0 then storage_annotations_unreadable(id_high, id_low) else ())
    val @(merged, _, kept, _) = _merged(annotations, count, tombs, json, json_size, annotations_at, deleted_at)
    val () = _stamps_seen(merged)
    val () = _tomb_stamps_seen(kept)
    val () = _store(id_high, id_low, merged, kept)
    val () = _tombs_free(kept)
    val () = _cfi_forget_book(id_high, id_low)
  in annotations_free(merged) end
end

(* ============================================================
   Annotations another reading system made, imported (quire#904, keyword: cfi-import)
   ============================================================ *)

(* Four files are read: what epub.js's reader kept (with its CFIs), KOReader's book settings and its JSON export (below, with
   CFIs or xpointers), and a Readium annotation set (github.com/readium/annotations: an object whose "items" are annotations):
   each of its items names its chapter by its target's "source" (the manifest item's href, matched as a corrected file's chapters are, quire#425) and its place by
   an "EPUBCFISelector" (the CFI's steps after the spine item) or a "FragmentSelector" of a whole CFI ("epubcfi(/6/N!...)", the
   form epub.js writes; with no source, its spine step names the chapter). Each is read into a pending import, then
   resolved in its chapter's text (reader.bats) to a highlight, or a bookmark when its CFI is not a range; one that does not
   resolve, or whose chapter this version has not, is kept under LOST_CHAPTER, "Not found in this version", never dropped. One whose
   only place is a CFI over IMPORT_CFI_MAX bytes is not imported, and the reader is told how many are so (annot_import_end, quire#1652) *)
#define IMPORT_CFI_MAX 1024
(* An xpointer's most bytes, the most of a quote looked for in the chapter, the most of what follows a place's first xpointer (an
   xpointer and a quote), and the most of a pending import's place *)
#define IMPORT_POINTER_MAX 512
#define IMPORT_QUOTE_MAX 16384
#define IMPORT_AFTER_MAX 16896
#define IMPORT_PLACE_MAX 17408
#define IMPORT_HREF_MAX 1024
#define IMPORT_FILE_MAX 16777216
#define IMPORT_WORDS_MAX 120
(* How long one slice of an import takes, in milliseconds (keyword: import-slice): about two frames at 60 a second, so the page answers and draws
   between slices, whatever a place costs in the chapter and on the machine. Each slice can cost a frame, which is dear on a long chapter, so a
   shorter slice is a slower import: with 30 the 1 MB paragraph is faster than in slices of a count of places, and a slice is under the 50 ms of a
   long task (e2e/import-budget.spec.js) *)
#define IMPORT_SLICE_MS 30

(* What a pending import's place is, as its file wrote it (cfi[0, place_len), whose start ends at first_len): a CFI, whole; two
   xpointers, a highlight's start and end (which ends at second_end), and the highlight's whole text, which must be the text
   between them; an xpointer and the highlight's whole text, whose end is where that text ends; an xpointer alone, a bookmark's or
   that of a JSON export's entry with no text; or one of these not whole (too long, or a settings highlight with no "text"), which
   could mark other words: kept as not found. A settings highlight whose "text" is empty is two xpointers and an empty text, which
   is the text between no two ends: kept as not found too *)
datavtype import_form(place_len:int, first_len:int) =
  | CfiForm(place_len, first_len)
  | {second_end:int | first_len < second_end; second_end <= place_len} XpointerRangeForm(place_len, first_len) of (int second_end)
  | XpointerQuoteForm(place_len, first_len)
  | XpointerPlaceForm(place_len, first_len)
  | CutForm(place_len, first_len)

fn _import_form_free {place_len,first_len:int} (form: import_form(place_len, first_len)): void =
  case+ form of
  | ~CfiForm() => ()
  | ~XpointerRangeForm(_) => ()
  | ~XpointerQuoteForm() => ()
  | ~XpointerPlaceForm() => ()
  | ~CutForm() => ()

(* Each pending import: its chapter (-1 when none is known yet or none matched), its number in the file, the highlight style its
   body names, its place's form, its place (as its form says), its length and its start's, its target's source (none: 0 bytes),
   its quote (a TextQuoteSelector's or KOReader's text, none: 0 bytes) and its note *)
datavtype imports(int) =
  | imports_nil(0) of ()
  | {count:nat}{cfi_loc,href_loc,text_loc,note_loc:agz}{cfi_len:pos | cfi_len <= IMPORT_PLACE_MAX}{first_len:pos | first_len <= cfi_len}
    {href_len:nat | href_len <= IMPORT_HREF_MAX}{text_len:nat | text_len <= TEXT_MAX}{note_len:nat | note_len <= NOTE_MAX}
    imports_cons(count + 1) of (Int, Int, annotation_kind, import_form(cfi_len, first_len), $A.arr(byte, cfi_loc, cfi_len), int cfi_len, int first_len, $A.arr(byte, href_loc, href_len + 1), int href_len,
      $A.arr(byte, text_loc, text_len + 1), int text_len, $A.arr(byte, note_loc, note_len + 1), int note_len, imports(count))

datavtype imports_cell =
  | {count:nat} ImportsCell of (imports(count))

val _imports = ref<imports_cell>(ImportsCell(imports_nil()))
(* The annotations' session the import is for: one that settles once the book is closed adds nothing *)
val _import_session = ref<int>(~1)

(* How many imports the file held when it was read (the end of the progress shown: keyword: import-slice) *)
val _import_total = ref<Int>(0)

(* How the file was read: not at all, read with no annotation Quire can place, read with some, or read with some (or none) and others
   lost since their CFIs are over IMPORT_CFI_MAX bytes *)
datatype import_read = ImportNotRead | ImportNothing | ImportSome | ImportCfisTooLong
val _import_read = ref<import_read>(ImportNotRead())
(* How many annotations of the file are lost since their CFIs are over IMPORT_CFI_MAX bytes *)
val _import_cfis_too_long = ref<Nat>(0)

(* How an annotation of the file was read: into a pending import; it has no place Quire reads (none, or a PDF's); or its only place is a
   CFI over IMPORT_CFI_MAX bytes, which is not taken, since a CFI cut short points elsewhere *)
datatype item_read = ItemPending | ItemNoPlace | ItemCfiTooLong

(* What the annotations read so far came to: how many are pending imports, and how many are lost since their CFIs are too long *)
typedef items_read = @{pending= Nat, cfis_too_long= Nat}

fn _items_none (): items_read = @{pending= 0, cfis_too_long= 0}

fn _items_add (items: items_read, item: item_read): items_read =
  case+ item of
  | ItemPending() => @{pending= items.pending + 1, cfis_too_long= items.cfis_too_long}
  | ItemNoPlace() => items
  | ItemCfiTooLong() => @{pending= items.pending, cfis_too_long= items.cfis_too_long + 1}

fun _imports_free {count:nat} .<count>. (list: imports(count)): void =
  case+ list of
  | ~imports_nil() => ()
  | ~imports_cons(_, _, _, form, cfi, _, _, href, _, text, _, note, _, rest) => let
      val () = _import_form_free(form)
      val () = $A.free<byte>(cfi)
      val () = $A.free<byte>(href)
      val () = $A.free<byte>(text)
      val () = $A.free<byte>(note)
    in _imports_free(rest) end

fn _imports_take (): imports_cell = let
  var cell: imports_cell = ImportsCell(imports_nil())
  val () = ref_exch_elt<imports_cell>(_imports, cell)
in cell end

fn _imports_put (cell: imports_cell): void = let
  var current: imports_cell = cell
  val () = ref_exch_elt<imports_cell>(_imports, current)
  val+ ~ImportsCell(list) = current
in _imports_free(list) end

(* ---------------- reading the file ---------------- *)

(* The string at at (none when at is -1), at most most bytes of it (cut at a character), in an array of its length + 1 bytes *)
fn _import_string {l:agz}{owner:addr}{n:nat}{at:int | ~1 <= at; at < n}{most:pos | most <= 2000}
  (buf: !$A.arrx(byte, l, n, owner), n: int n, at: int at, most: int most): [text_loc:agz][text_len:nat | text_len <= most] @($A.arr(byte, text_loc, text_len + 1), int text_len) =
  if at < 0 then let
    val empty = $A.alloc<byte>(1)
  in @(empty, 0) end
  else let
    val read = $A.alloc<byte>(most)
    val @(found, read_len, _) = jr_str(buf, n, at, read, most)
    val text_len = (if found then read_len else 0): [text_len:nat | text_len <= most] int text_len
    val text = _copy_prefix(read, text_len)
    val () = $A.free<byte>(read)
  in @(text, text_len) end

(* What a selector's "type" names: 1 an EPUBCFISelector, 2 a FragmentSelector, 3 a TextQuoteSelector, 0 any other *)
fn _import_selector_type {l,key_loc:agz}{owner:addr}{n:nat}{inside:nat | inside <= n}
  (buf: !$A.arrx(byte, l, n, owner), n: int n, inside: int inside, key: !$A.arr(byte, key_loc, 16)): int = let
  val @(kind, kind_len) = _import_string(buf, n, jr_member(buf, n, inside, key, "type"), 32)
  val code = (if jr_text_is(kind, kind_len, "EPUBCFISelector") then 1 else if jr_text_is(kind, kind_len, "FragmentSelector") then 2
    else if jr_text_is(kind, kind_len, "TextQuoteSelector") then 3 else 0): int
  val () = $A.free<byte>(kind)
in code end

(* The CFI a pending import's selectors gave so far, of cfi_len bytes: none, none but one over IMPORT_CFI_MAX bytes, a FragmentSelector's,
   or an EPUBCFISelector's, which is kept over the other *)
datatype selected_cfi(cfi_len:int) =
  | NoSelectedCfi(0)
  | SelectedCfiTooLong(0)
  | {cfi_len:pos} FragmentCfi(cfi_len)
  | {cfi_len:pos} EpubCfi(cfi_len)

(* What a pending import's selectors gave so far: the CFI kept and the quote's length *)
fn _import_selector {l,key_loc,cfi_loc,quote_loc:agz}{owner:addr}{n:nat}{inside:nat | inside <= n}{cfi_len:nat | cfi_len <= IMPORT_CFI_MAX}{quote_len:nat | quote_len <= TEXT_MAX}
  (buf: !$A.arrx(byte, l, n, owner), n: int n, inside: int inside, key: !$A.arr(byte, key_loc, 16),
   cfi: !$A.arr(byte, cfi_loc, IMPORT_CFI_MAX), cfi_len: int cfi_len, selected: selected_cfi(cfi_len),
   quote: !$A.arr(byte, quote_loc, TEXT_MAX), quote_len: int quote_len)
  : [cfi_after:nat | cfi_after <= IMPORT_CFI_MAX][quote_after:nat | quote_after <= TEXT_MAX] @(int cfi_after, selected_cfi(cfi_after), int quote_after) = let
  val code = _import_selector_type(buf, n, inside, key)
  val is_cfi = (code = 1)
  val is_fragment = (code = 2)
  val is_quote = (code = 3)
  val wanted = (case+ selected of
    | NoSelectedCfi() => if is_cfi then true else is_fragment
    | SelectedCfiTooLong() => if is_cfi then true else is_fragment
    | FragmentCfi() => is_cfi
    | EpubCfi() => false): bool
in
  if wanted then let
    val value_at = jr_member(buf, n, inside, key, "value")
  in
    if value_at < 0 then @(cfi_len, selected, quote_len)
    else let
      (* read apart: one that is not taken leaves the CFI kept so far as it is *)
      val value = $A.alloc<byte>(IMPORT_CFI_MAX)
      val @(read, _) = jr_str_whole(buf, n, value_at, value, IMPORT_CFI_MAX)
    in
      case+ read of
      | ~StrWhole(read_len) =>
        if read_len > 0 then let
          val () = _copy_bytes(value, cfi, read_len, 0)
          val () = $A.free<byte>(value)
        in if is_cfi then @(read_len, EpubCfi(), quote_len) else @(read_len, FragmentCfi(), quote_len) end
        else let val () = $A.free<byte>(value) in @(cfi_len, selected, quote_len) end
      (* a CFI cut short points elsewhere: not taken *)
      | ~StrCut() => let
          val () = $A.free<byte>(value)
        in
          case+ selected of
          | NoSelectedCfi() => @(0, SelectedCfiTooLong(), quote_len)
          | SelectedCfiTooLong() => @(0, SelectedCfiTooLong(), quote_len)
          | FragmentCfi() => @(cfi_len, selected, quote_len)
          | EpubCfi() => @(cfi_len, selected, quote_len)
        end
      | ~StrNone() => let val () = $A.free<byte>(value) in @(cfi_len, selected, quote_len) end
    end
  end
  else if is_quote then let
    val exact_at = jr_member(buf, n, inside, key, "exact")
  in
    if exact_at < 0 then @(cfi_len, selected, quote_len)
    else let
      val @(found, read_len, _) = jr_str(buf, n, exact_at, quote, TEXT_MAX)
    in if found then @(cfi_len, selected, read_len) else @(cfi_len, selected, quote_len) end
  end
  else @(cfi_len, selected, quote_len)
end

(* The selectors of a target's array from position, to its closing bracket *)
fun _import_selectors {l,key_loc,cfi_loc,quote_loc:agz}{owner:addr}{n:nat}{position:nat | position <= n}{cfi_len:nat | cfi_len <= IMPORT_CFI_MAX}{quote_len:nat | quote_len <= TEXT_MAX} .<n - position>.
  (buf: !$A.arrx(byte, l, n, owner), n: int n, position: int position, key: !$A.arr(byte, key_loc, 16),
   cfi: !$A.arr(byte, cfi_loc, IMPORT_CFI_MAX), cfi_len: int cfi_len, selected: selected_cfi(cfi_len),
   quote: !$A.arr(byte, quote_loc, TEXT_MAX), quote_len: int quote_len)
  : [cfi_after:nat | cfi_after <= IMPORT_CFI_MAX][quote_after:nat | quote_after <= TEXT_MAX] @(int cfi_after, selected_cfi(cfi_after), int quote_after) = let
  val next = jr_ws(buf, n, position)
in
  if next >= n then @(cfi_len, selected, quote_len)
  else if jr_is(buf, n, next, 93) then @(cfi_len, selected, quote_len)
  else if jr_is(buf, n, next, 44) then _import_selectors(buf, n, next + 1, key, cfi, cfi_len, selected, quote, quote_len)
  else let
    val inside = jr_object(buf, n, next)
    val @(cfi_after, selected_after, quote_after) = (if inside >= 0 then _import_selector(buf, n, inside, key, cfi, cfi_len, selected, quote, quote_len)
      else @(cfi_len, selected, quote_len)): [cfi_after:nat | cfi_after <= IMPORT_CFI_MAX][quote_after:nat | quote_after <= TEXT_MAX] @(int cfi_after, selected_cfi(cfi_after), int quote_after)
    val after = jr_skip(buf, n, next)
  in
    if after <= next then @(cfi_after, selected_after, quote_after)
    else _import_selectors(buf, n, after, key, cfi, cfi_after, selected_after, quote, quote_after)
  end
end

(* A target's selectors, from its members at target: an array of them, or one *)
fn _import_target {l,key_loc,cfi_loc,quote_loc:agz}{owner:addr}{n:nat}{target:nat | target <= n}
  (buf: !$A.arrx(byte, l, n, owner), n: int n, target: int target, key: !$A.arr(byte, key_loc, 16),
   cfi: !$A.arr(byte, cfi_loc, IMPORT_CFI_MAX), quote: !$A.arr(byte, quote_loc, TEXT_MAX))
  : [cfi_len:nat | cfi_len <= IMPORT_CFI_MAX][quote_len:nat | quote_len <= TEXT_MAX] @(int cfi_len, selected_cfi(cfi_len), int quote_len) = let
  val selector_at = jr_member(buf, n, target, key, "selector")
in
  if selector_at < 0 then @(0, NoSelectedCfi(), 0)
  else if jr_is(buf, n, selector_at, 91) then _import_selectors(buf, n, selector_at + 1, key, cfi, 0, NoSelectedCfi(), quote, 0)
  else let
    val one = jr_object(buf, n, selector_at)
  in if one >= 0 then _import_selector(buf, n, one, key, cfi, 0, NoSelectedCfi(), quote, 0) else @(0, NoSelectedCfi(), 0) end
end

(* The highlight style a body names: "underline" its highlight, else orange or yellow by its colour (yellow by default, as the
   format has it) *)
fn _import_style {l,key_loc:agz}{owner:addr}{n:nat}{inside:int | ~1 <= inside; inside <= n}
  (buf: !$A.arrx(byte, l, n, owner), n: int n, inside: int inside, key: !$A.arr(byte, key_loc, 16)): annotation_kind =
  if inside < 0 then YellowHighlight()
  else let
    val @(look, look_len) = _import_string(buf, n, jr_member(buf, n, inside, key, "highlight"), 16)
    val underlined = jr_text_is(look, look_len, "underline")
    val () = $A.free<byte>(look)
    val @(colour, colour_len) = _import_string(buf, n, jr_member(buf, n, inside, key, "color"), 16)
    val orange = jr_text_is(colour, colour_len, "orange")
    val () = $A.free<byte>(colour)
  in if underlined then UnderlinedHighlight() else if orange then OrangeHighlight() else YellowHighlight() end

(* The length of href[0, href_len) up to its fragment ("#..."), which names a place in the chapter, not the chapter *)
fun _href_file {l:agz}{size:pos}{href_len:nat | href_len <= size}{i:nat | i <= href_len} .<href_len - i>.
  (href: !$A.arr(byte, l, size), href_len: int href_len, i: int i): [file_len:nat | file_len <= href_len] int file_len =
  if i >= href_len then href_len
  else if byte2int0($A.get<byte>(href, i)) = 35 then i
  else _href_file(href, href_len, i + 1)

(* A pending import added: its place cfi[0, cfi_len) (its start cfi[0, first_len)) and its quote quote[0, quote_len) copied, its
   source href and its note kept *)
fn _import_push {cfi_loc,quote_loc,href_loc,note_loc:agz}{cfi_size,quote_size:pos}{cfi_len:pos | cfi_len <= IMPORT_PLACE_MAX; cfi_len <= cfi_size}
  {first_len:pos | first_len <= cfi_len}{quote_len:nat | quote_len <= TEXT_MAX; quote_len <= quote_size}
  {href_len:nat | href_len <= IMPORT_HREF_MAX}{note_len:nat | note_len <= NOTE_MAX}
  (number: Int, style: annotation_kind, form: import_form(cfi_len, first_len), cfi: !$A.arr(byte, cfi_loc, cfi_size), cfi_len: int cfi_len, first_len: int first_len,
   quote: !$A.arr(byte, quote_loc, quote_size), quote_len: int quote_len, href: $A.arr(byte, href_loc, href_len + 1), href_len: int href_len,
   note: $A.arr(byte, note_loc, note_len + 1), note_len: int note_len): void = let
  val cfi_copy = $A.alloc<byte>(cfi_len)
  val () = _copy_bytes(cfi, cfi_copy, cfi_len, 0)
  val text = _copy_prefix(quote, quote_len)
  val+ ~ImportsCell(list) = _imports_take()
in _imports_put(ImportsCell(imports_cons(~1, number, style, form, cfi_copy, cfi_len, first_len, href, href_len, text, quote_len, note, note_len, list))) end

(* The rest of the annotation whose members start at inside and whose target's start at target (below), a pending import; its CFI
   cfi[0, cfi_len) and its quote are freed *)
fn _import_item_at {l,key_loc,cfi_loc,quote_loc:agz}{owner:addr}{n:nat}{inside,target:nat | inside <= n; target <= n}
  {cfi_len:pos | cfi_len <= IMPORT_CFI_MAX}{quote_len:nat | quote_len <= TEXT_MAX}
  (buf: !$A.arrx(byte, l, n, owner), n: int n, inside: int inside, target: int target, key: !$A.arr(byte, key_loc, 16), number: Int,
   cfi: $A.arr(byte, cfi_loc, IMPORT_CFI_MAX), cfi_len: int cfi_len, quote: $A.arr(byte, quote_loc, TEXT_MAX), quote_len: int quote_len): void = let
  val @(source, source_len) = _import_string(buf, n, jr_member(buf, n, target, key, "source"), IMPORT_HREF_MAX)
  val href_len = _href_file(source, source_len, 0)
  val href = _copy_prefix(source, href_len)
  val () = $A.free<byte>(source)
  val body = jr_object(buf, n, jr_member(buf, n, inside, key, "body"))
  val value_at = (if body >= 0 then jr_member(buf, n, body, key, "value") else ~1): [at:int | ~1 <= at; at < n] int at
  val @(note, note_len) = _import_string(buf, n, value_at, NOTE_MAX)
  val style = _import_style(buf, n, body, key)
  val () = _import_push(number, style, CfiForm(), cfi, cfi_len, cfi_len, quote, quote_len, href, href_len, note, note_len)
  val () = $A.free<byte>(cfi)
in $A.free<byte>(quote) end

(* The annotation whose members start at inside, the number-th of the file, read into a pending import when it has a CFI *)
fn _import_item {l,key_loc:agz}{owner:addr}{n:nat}{inside:nat | inside <= n}
  (buf: !$A.arrx(byte, l, n, owner), n: int n, inside: int inside, key: !$A.arr(byte, key_loc, 16), number: Int): item_read = let
  val target = jr_object(buf, n, jr_member(buf, n, inside, key, "target"))
in
  if target < 0 then ItemNoPlace()
  else let
    val cfi = $A.alloc<byte>(IMPORT_CFI_MAX)
    val quote = $A.alloc<byte>(TEXT_MAX)
    val @(cfi_len, selected, quote_len) = _import_target(buf, n, target, key, cfi, quote)
  in
    case+ selected of
    | NoSelectedCfi() => let
        val () = $A.free<byte>(cfi)
        val () = $A.free<byte>(quote)
      in ItemNoPlace() end
    | SelectedCfiTooLong() => let
        val () = $A.free<byte>(cfi)
        val () = $A.free<byte>(quote)
      in ItemCfiTooLong() end
    | FragmentCfi() => let
        val () = _import_item_at(buf, n, inside, target, key, number, cfi, cfi_len, quote, quote_len)
      in ItemPending() end
    | EpubCfi() => let
        val () = _import_item_at(buf, n, inside, target, key, number, cfi, cfi_len, quote, quote_len)
      in ItemPending() end
  end
end

(* The CFI string at cfi_at (none at -1) read into a pending import with the note, no quote and no source, when it is whole *)
fn _import_cfi_string {l:agz}{owner:addr}{n:nat}{cfi_at:int | ~1 <= cfi_at; cfi_at < n}{note_loc:agz}{note_len:nat | note_len <= NOTE_MAX}
  (buf: !$A.arrx(byte, l, n, owner), n: int n, cfi_at: int cfi_at, number: Int, style: annotation_kind,
   note: $A.arr(byte, note_loc, note_len + 1), note_len: int note_len): item_read =
  if cfi_at < 0 then let val () = $A.free<byte>(note) in ItemNoPlace() end
  else let
    val cfi = $A.alloc<byte>(IMPORT_CFI_MAX)
    val @(read, _) = jr_str_whole(buf, n, cfi_at, cfi, IMPORT_CFI_MAX)
  in
    case+ read of
    | ~StrWhole(cfi_len) =>
      if cfi_len <= 0 then let
        val () = $A.free<byte>(cfi)
        val () = $A.free<byte>(note)
      in ItemNoPlace() end
      else let
        val quote = $A.alloc<byte>(TEXT_MAX)
        val href = $A.alloc<byte>(1)
        val () = _import_push(number, style, CfiForm(), cfi, cfi_len, cfi_len, quote, 0, href, 0, note, note_len)
        val () = $A.free<byte>(quote)
        val () = $A.free<byte>(cfi)
      in ItemPending() end
    | ~StrCut() => let
        val () = $A.free<byte>(cfi)
        val () = $A.free<byte>(note)
      in ItemCfiTooLong() end
    | ~StrNone() => let
        val () = $A.free<byte>(cfi)
        val () = $A.free<byte>(note)
      in ItemNoPlace() end
  end

(* An annotation epub.js's reader kept (futurepress/epubjs-reader: its saved settings hold "annotations", each
   {annotatedAt, anchor, body}, the anchor a CFI of a place), or one of epub.js's own Annotations ({type, cfiRange, data}, the
   cfiRange a CFI of a range; type "highlight", "underline" or "mark"), read into a pending import when it has a CFI *)
fn _import_epubjs_item {l,key_loc:agz}{owner:addr}{n:nat}{inside:nat | inside <= n}
  (buf: !$A.arrx(byte, l, n, owner), n: int n, inside: int inside, key: !$A.arr(byte, key_loc, 16), number: Int): item_read = let
  val range_at = jr_member(buf, n, inside, key, "cfiRange")
  val cfi_at = (if range_at >= 0 then range_at else jr_member(buf, n, inside, key, "anchor")): [at:int | ~1 <= at; at < n] int at
  val @(note, note_len) = _import_string(buf, n, jr_member(buf, n, inside, key, "body"), NOTE_MAX)
  val @(kind, kind_len) = _import_string(buf, n, jr_member(buf, n, inside, key, "type"), 16)
  val style = (if jr_text_is(kind, kind_len, "underline") then UnderlinedHighlight() else YellowHighlight()): annotation_kind
  val () = $A.free<byte>(kind)
in _import_cfi_string(buf, n, cfi_at, number, style, note, note_len) end

(* The highlight style KOReader's "drawer" and "color" name; both freed *)
fn _koreader_style {drawer_loc,colour_loc:agz}{drawer_size,colour_size:pos}{drawer_len:nat | drawer_len <= drawer_size}{colour_len:nat | colour_len <= colour_size}
  (drawer: $A.arr(byte, drawer_loc, drawer_size), drawer_len: int drawer_len, colour: $A.arr(byte, colour_loc, colour_size), colour_len: int colour_len): annotation_kind = let
  val style = (if jr_text_is(drawer, drawer_len, "underscore") then UnderlinedHighlight()
    else if jr_text_is(colour, colour_len, "orange") then OrangeHighlight() else YellowHighlight()): annotation_kind
  val () = $A.free<byte>(drawer)
  val () = $A.free<byte>(colour)
in style end

(* destination[at, at + count) := source[0, count) *)
fun _copy_bytes_to {source_loc,destination_loc:agz}{source_size,destination_size:pos}{count,at:nat | count <= source_size; at + count <= destination_size}{j:nat | j <= count} .<count - j>.
  (source: !$A.arr(byte, source_loc, source_size), destination: !$A.arr(byte, destination_loc, destination_size), at: int at, count: int count, j: int j): void =
  if j >= count then ()
  else let
    val () = $A.set<byte>(destination, at + j, $A.get<byte>(source, j))
  in _copy_bytes_to(source, destination, at, count, j + 1) end

(* The forms of KOReader's places, whole or not: two xpointers and the text between them, one and the text after it, one alone *)
fn _range_form {start_len,finish_len:pos}{quote_len:nat} (start_len: int start_len, finish_len: int finish_len, quote_len: int quote_len, whole: bool): import_form(start_len + finish_len + quote_len, start_len) =
  if whole then XpointerRangeForm(start_len + finish_len) else CutForm()

fn _quote_form {start_len:pos}{quote_len:nat} (start_len: int start_len, quote_len: int quote_len, whole: bool): import_form(start_len + quote_len, start_len) =
  if whole then XpointerQuoteForm() else CutForm()

fn _place_form {start_len:pos} (start_len: int start_len, whole: bool): import_form(start_len, start_len) =
  if whole then XpointerPlaceForm() else CutForm()

(* An annotation of KOReader's whose place is the xpointer start and, as the form says, what follows it in after
   (0 bytes when nothing does), with its text and its note, a pending import; all freed or kept *)
fn _import_xpointer_push {start_loc,after_loc,text_loc,note_loc:agz}{start_size,after_size,text_size:pos}
  {start_len:pos | start_len <= start_size; start_len <= IMPORT_POINTER_MAX}{after_len:nat | after_len <= after_size; after_len <= IMPORT_AFTER_MAX}
  {text_len:nat | text_len <= text_size; text_len <= TEXT_MAX}{note_len:nat | note_len <= NOTE_MAX}
  (number: Int, style: annotation_kind, form: import_form(start_len + after_len, start_len), start: $A.arr(byte, start_loc, start_size), start_len: int start_len,
   after: $A.arr(byte, after_loc, after_size), after_len: int after_len, text: $A.arr(byte, text_loc, text_size), text_len: int text_len,
   note: $A.arr(byte, note_loc, note_len + 1), note_len: int note_len): void = let
  val place_len = start_len + after_len
  val place = $A.alloc<byte>(place_len)
  val () = _copy_bytes_to(start, place, 0, start_len, 0)
  val () = _copy_bytes_to(after, place, start_len, after_len, 0)
  val () = $A.free<byte>(start)
  val () = $A.free<byte>(after)
  val href = $A.alloc<byte>(1)
  val () = _import_push(number, style, form, place, place_len, start_len, text, text_len, href, 0, note, note_len)
  val () = $A.free<byte>(place)
in $A.free<byte>(text) end

(* The string at at read whole into an array of most bytes: its length (0 when there is none), or, when it is longer, 0 and that
   it was cut *)
fn _import_string_whole {l:agz}{owner:addr}{n:nat}{at:int | ~1 <= at; at < n}{most:pos | most <= IMPORT_QUOTE_MAX}
  (buf: !$A.arrx(byte, l, n, owner), n: int n, at: int at, most: int most)
  : [text_loc:agz][text_len:nat | text_len <= most] @($A.arr(byte, text_loc, most), int text_len, bool) = let
  val text = $A.alloc<byte>(most)
in
  if at < 0 then @(text, 0, false)
  else let
    val @(read, _) = jr_str_whole(buf, n, at, text, most)
  in
    case+ read of
    | ~StrWhole(text_len) => @(text, text_len, false)
    | ~StrCut() => @(text, 0, true)
    | ~StrNone() => @(text, 0, false)
  end
end

(* The rest of an entry of KOReader's JSON export (below), whose place starts at pointer[0, pointer_len) (cut: not the whole of
   it), a pending import *)
fn _import_koreader_entry_at {l,key_loc,pointer_loc:agz}{owner:addr}{n:nat}{inside:nat | inside <= n}{pointer_size:pos}{pointer_len:pos | pointer_len <= pointer_size; pointer_len <= IMPORT_POINTER_MAX}
  (buf: !$A.arrx(byte, l, n, owner), n: int n, inside: int inside, key: !$A.arr(byte, key_loc, 16), number: Int,
   pointer: $A.arr(byte, pointer_loc, pointer_size), pointer_len: int pointer_len, cut: bool): item_read = let
  val text_at = jr_member(buf, n, inside, key, "text")
  val @(text, text_len) = _import_string(buf, n, text_at, TEXT_MAX)
  val @(quote, quote_len, quote_cut) = _import_string_whole(buf, n, text_at, IMPORT_QUOTE_MAX)
  val @(note, note_len) = _import_string(buf, n, jr_member(buf, n, inside, key, "note"), NOTE_MAX)
  val @(drawer, drawer_len) = _import_string(buf, n, jr_member(buf, n, inside, key, "drawer"), 16)
  val @(colour, colour_len) = _import_string(buf, n, jr_member(buf, n, inside, key, "color"), 16)
  val is_highlight = (if drawer_len > 0 then text_len > 0 else false): bool
  val style = _koreader_style(drawer, drawer_len, colour, colour_len)
in
  if is_highlight then let
    val whole = (if cut then false else ~quote_cut): bool
    val form = _quote_form(pointer_len, quote_len, whole)
    val () = _import_xpointer_push(number, style, form, pointer, pointer_len, quote, quote_len, text, text_len, note, note_len)
  in ItemPending() end
  else let
    val form = _place_form(pointer_len, ~cut)
    val () = _import_xpointer_push(number, Bookmark(), form, pointer, pointer_len, quote, 0, text, text_len, note, note_len)
  in ItemPending() end
end

(* An entry of KOReader's JSON export (plugins/exporter.koplugin: target/json.lua and clip.lua), read into a pending import
   when it has a place. "pn_xp" is the xpointer of its start (a number in a PDF: no place), "text" the text of the highlight,
   which says where it ends, "drawer" its style, which a page bookmark has not *)
fn _import_koreader_entry {l,key_loc:agz}{owner:addr}{n:nat}{inside:nat | inside <= n}
  (buf: !$A.arrx(byte, l, n, owner), n: int n, inside: int inside, key: !$A.arr(byte, key_loc, 16), number: Int): item_read = let
  val pointer_at = jr_member(buf, n, inside, key, "pn_xp")
  val @(pointer, pointer_len, pointer_cut) = _import_string_whole(buf, n, pointer_at, IMPORT_POINTER_MAX)
in
  if pointer_cut then let
    val () = $A.free<byte>(pointer)
    (* its first bytes, which is what is listed of it when it has no text *)
    val @(shown, shown_len) = _import_string(buf, n, pointer_at, IMPORT_POINTER_MAX)
  in
    if shown_len <= 0 then let val () = $A.free<byte>(shown) in ItemNoPlace() end
    else _import_koreader_entry_at(buf, n, inside, key, number, shown, shown_len, true)
  end
  else if pointer_len <= 0 then let val () = $A.free<byte>(pointer) in ItemNoPlace() end
  else _import_koreader_entry_at(buf, n, inside, key, number, pointer, pointer_len, false)
end

(* How a list's annotations are written: a Readium annotation set's items, epub.js's, or the entries of KOReader's JSON export *)
datatype import_list = ReadiumItems | EpubjsItems | KoreaderEntries

(* The annotations of an array from position, to its closing bracket, read as the form says, added to the ones read before *)
fun _import_items {l,key_loc:agz}{owner:addr}{n:nat}{position:nat | position <= n} .<n - position>.
  (buf: !$A.arrx(byte, l, n, owner), n: int n, position: int position, key: !$A.arr(byte, key_loc, 16), form: import_list, number: Int, read: items_read): items_read = let
  val next = jr_ws(buf, n, position)
in
  if next >= n then read
  else if jr_is(buf, n, next, 93) then read
  else if jr_is(buf, n, next, 44) then _import_items(buf, n, next + 1, key, form, number, read)
  else let
    val inside = jr_object(buf, n, next)
    val item = (if inside < 0 then ItemNoPlace() else
      (case+ form of
       | ReadiumItems() => _import_item(buf, n, inside, key, number)
       | EpubjsItems() => _import_epubjs_item(buf, n, inside, key, number)
       | KoreaderEntries() => _import_koreader_entry(buf, n, inside, key, number))): item_read
    val after = jr_skip(buf, n, next)
    val read_after = _items_add(read, item)
  in
    if after <= next then read_after
    else _import_items(buf, n, after, key, form, number + 1, read_after)
  end
end

(* The bookmarks epub.js's reader kept ("bookmarks", an array of CFIs of places) from position, to the closing bracket, added to
   the annotations read before *)
fun _import_epubjs_marks {l:agz}{owner:addr}{n:nat}{position:nat | position <= n} .<n - position>.
  (buf: !$A.arrx(byte, l, n, owner), n: int n, position: int position, number: Int, read: items_read): items_read = let
  val next = jr_ws(buf, n, position)
in
  if next >= n then read
  else if jr_is(buf, n, next, 93) then read
  else if jr_is(buf, n, next, 44) then _import_epubjs_marks(buf, n, next + 1, number, read)
  else let
    val note = $A.alloc<byte>(1)
    val item = _import_cfi_string(buf, n, next, number, YellowHighlight(), note, 0)
    val after = jr_skip(buf, n, next)
    val read_after = _items_add(read, item)
  in
    if after <= next then read_after
    else _import_epubjs_marks(buf, n, after, number + 1, read_after)
  end
end

(* The JSON file buf[0, n) whose object's members start at root, read into pending imports: a Readium annotation set's "items",
   the "entries" of KOReader's JSON export of one book, or what epub.js's reader kept ("annotations" and "bookmarks") *)
fn _import_items_in {l,key_loc:agz}{owner:addr}{n:pos}{root:nat | root <= n}
  (buf: !$A.arrx(byte, l, n, owner), n: int n, root: int root, key: !$A.arr(byte, key_loc, 16)): items_read = let
  val items = jr_member(buf, n, root, key, "items")
  val entries = jr_member(buf, n, root, key, "entries")
in
  if items >= 0 then (if jr_is(buf, n, items, 91) then _import_items(buf, n, items + 1, key, ReadiumItems(), 0, _items_none()) else _items_none())
  else if entries >= 0 then (if jr_is(buf, n, entries, 91) then _import_items(buf, n, entries + 1, key, KoreaderEntries(), 0, _items_none()) else _items_none())
  else let
    val annotations = jr_member(buf, n, root, key, "annotations")
    val read = (if annotations < 0 then _items_none() else if jr_is(buf, n, annotations, 91) then _import_items(buf, n, annotations + 1, key, EpubjsItems(), 0, _items_none()) else _items_none()): items_read
    (* numbered after the annotations, so that a bookmark kept as not found is not taken for one of them *)
    val marks = jr_member(buf, n, root, key, "bookmarks")
  in
    if marks < 0 then read
    else if jr_is(buf, n, marks, 91) then _import_epubjs_marks(buf, n, marks + 1, 65536, read)
    else read
  end
end

(* ---------------- KOReader's book settings (keyword: cfi-import) ----------------
   KOReader keeps a book's annotations in its sidecar, metadata.<extension>.lua in <book>.sdr (frontend/docsettings.lua),
   written by frontend/dump.lua: "-- we can read Lua syntax here!", "return " and a table of ["key"] = value entries, strings
   as Lua's %q writes them. Its "annotations" are a list of tables (frontend/apps/reader/modules/readerannotation.lua), each
   with "epubcfi", the range crengine writes from the highlight's xpointers ("epubcfi(/6/N!...,...,...)",
   ldomEPubCFI::toRangeString), its "text", "note", "drawer" (its style) and "color". An annotation with no "epubcfi" is read by
   its xpointers: "pos0" and "pos1", the ends of a highlight an older KOReader made, or "page", the place of a page bookmark. *)

fn _lua_byte {l:agz}{owner:addr}{n:nat}{position:nat | position < n}
  (buf: !$A.arrx(byte, l, n, owner), position: int position): [value:nat | value < 256] int value =
  $AR.low_byte(byte2int0($A.get<byte>(buf, position)))

(* Past the end of the line at position *)
fun _lua_line_end {l:agz}{owner:addr}{n:nat}{position:nat | position <= n} .<n - position>.
  (buf: !$A.arrx(byte, l, n, owner), n: int n, position: int position): [stop:int | position <= stop; stop <= n] int stop =
  if position >= n then position
  else if _lua_byte(buf, position) = 10 then position + 1
  else _lua_line_end(buf, n, position + 1)

(* Past white space and "--" comments at position *)
fun _lua_ws {l:agz}{owner:addr}{n:nat}{position:nat | position <= n} .<n - position>.
  (buf: !$A.arrx(byte, l, n, owner), n: int n, position: int position): [stop:int | position <= stop; stop <= n] int stop =
  if position >= n then position
  else let
    val c = _lua_byte(buf, position)
  in
    if (if c = 32 then true else if c = 10 then true else if c = 9 then true else c = 13) then _lua_ws(buf, n, position + 1)
    else if c <> 45 then position
    else if position + 1 >= n then position
    else if _lua_byte(buf, position + 1) <> 45 then position
    else _lua_ws(buf, n, _lua_line_end(buf, n, position + 2))
  end

(* Past the closing quote of a string whose bytes start at position (a backslash escapes the byte after it), or n *)
fun _lua_string_end {l:agz}{owner:addr}{n:nat}{position:nat | position <= n} .<n - position>.
  (buf: !$A.arrx(byte, l, n, owner), n: int n, position: int position, quote: int): [stop:int | position <= stop; stop <= n] int stop =
  if position >= n then n
  else let
    val c = _lua_byte(buf, position)
  in
    if c = 92 then (if position + 2 <= n then _lua_string_end(buf, n, position + 2, quote) else n)
    else if c = quote then position + 1
    else _lua_string_end(buf, n, position + 1, quote)
  end

(* Past the value at position (a string, a table, or a number or a word up to the "," or "}" after it), depth the tables it is
   in already *)
fun _lua_scan {l:agz}{owner:addr}{n:nat}{position:nat | position <= n} .<n - position>.
  (buf: !$A.arrx(byte, l, n, owner), n: int n, position: int position, depth: int): [stop:int | position <= stop; stop <= n] int stop =
  if position >= n then n
  else let
    val c = _lua_byte(buf, position)
  in
    if (if c = 34 then true else c = 39) then let
      val stop = _lua_string_end(buf, n, position + 1, c)
    in if depth <= 0 then stop else _lua_scan(buf, n, stop, depth) end
    else if c = 123 then _lua_scan(buf, n, position + 1, depth + 1)
    else if c = 125 then (if depth <= 0 then position else if depth = 1 then position + 1 else _lua_scan(buf, n, position + 1, depth - 1))
    else if c = 44 then (if depth <= 0 then position else _lua_scan(buf, n, position + 1, depth))
    else _lua_scan(buf, n, position + 1, depth)
  end

(* Whether the string key at position (its opening quote) is name *)
fun _lua_key_from {l:agz}{owner:addr}{n:nat}{position:nat | position <= n}{name_len:pos}{i:nat | i <= name_len} .<name_len - i>.
  (buf: !$A.arrx(byte, l, n, owner), n: int n, position: int position, name: string name_len, name_len: int name_len, i: int i): bool =
  if position + i >= n then false
  else if i >= name_len then _lua_byte(buf, position + i) = 34
  else if _lua_byte(buf, position + i) <> $AR.byte_of_char(string_get_at(name, i)) then false
  else _lua_key_from(buf, n, position, name, name_len, i + 1)

fun _lua_find_from {l:agz}{owner:addr}{n:nat}{position:nat | position <= n} .<n - position>.
  (buf: !$A.arrx(byte, l, n, owner), n: int n, position: int position, target: int): [stop:int | position <= stop; stop <= n] int stop =
  if position >= n then n
  else if _lua_byte(buf, position) = target then position
  else _lua_find_from(buf, n, position + 1, target)

(* The first byte target at or after position, or n *)
fn _lua_find {l:agz}{owner:addr}{n:nat}{position:nat | position <= n}
  (buf: !$A.arrx(byte, l, n, owner), n: int n, position: int position, target: int): [stop:int | position <= stop; stop <= n] int stop =
  _lua_find_from(buf, n, position, target)

(* The value of the entry whose "[" is at position: where it starts (past its "=" and white space), or -1 *)
fn _lua_entry_value {l:agz}{owner:addr}{n:nat}{position:nat | position < n}
  (buf: !$A.arrx(byte, l, n, owner), n: int n, position: int position): [at:int | ~1 <= at; at < n] int at = let
  val key = _lua_ws(buf, n, position + 1)
  val key_end = (if key >= n then n else let val c = _lua_byte(buf, key) in
    if (if c = 34 then true else c = 39) then _lua_string_end(buf, n, key + 1, c) else key end): [stop:int | stop <= n] int stop
  val key_end = (if key_end < position then n else key_end): [stop:int | position <= stop; stop <= n] int stop
  val close = _lua_ws(buf, n, key_end)
  (* a number key, or one a string does not end, ends at its "]" *)
  val close = _lua_find(buf, n, close, 93)
in
  if close >= n then ~1
  else let
    val equals = _lua_ws(buf, n, close + 1)
  in
    if equals >= n then ~1
    else if _lua_byte(buf, equals) <> 61 then ~1
    else let
      val value = _lua_ws(buf, n, equals + 1)
    in if value >= n then ~1 else value end
  end
end

(* Where the value of the entry ["name"] starts, in the table whose entries start at position (past its brace); -1 when it has
   none *)
fun _lua_member {l:agz}{owner:addr}{n:nat}{position:nat | position <= n}{name_len:pos} .<n - position>.
  (buf: !$A.arrx(byte, l, n, owner), n: int n, position: int position, name: string name_len, name_len: int name_len)
  : [at:int | ~1 <= at; at < n] int at = let
  val next = _lua_ws(buf, n, position)
in
  if next >= n then ~1
  else let
    val c = _lua_byte(buf, next)
  in
    if c = 125 then ~1
    else if c = 44 then _lua_member(buf, n, next + 1, name, name_len)
    else if c <> 91 then let
      (* an entry with no bracketed key: passed *)
      val after = _lua_scan(buf, n, next, 0)
    in if after <= next then ~1 else _lua_member(buf, n, after, name, name_len) end
    else let
      val value = _lua_entry_value(buf, n, next)
      val key = _lua_ws(buf, n, next + 1)
      val named = (if key < n then (if _lua_byte(buf, key) = 34 then _lua_key_from(buf, n, key + 1, name, name_len, 0) else false) else false): bool
    in
      if value < 0 then ~1
      else if named then value
      else let
        val after = _lua_scan(buf, n, value, 0)
      in if after <= next then ~1 else _lua_member(buf, n, after, name, name_len) end
    end
  end
end

(* The width in bytes of the UTF-8 sequence a byte starts (1 for a byte inside one) *)
fn _utf8_width (c: int): [width:int | 1 <= width; width <= 4] int width =
  if c < 192 then 1 else if c >= 240 then 4 else if c >= 224 then 3 else 2

fun _lua_digits {l:agz}{owner:addr}{n:nat}{position:nat | position <= n}{count:nat | count <= 3} .<3 - count>.
  (buf: !$A.arrx(byte, l, n, owner), n: int n, position: int position, value: int, count: int count): [next:int | position <= next; next <= n] @(int, int next) =
  if count >= 3 then @(value, position)
  else if position >= n then @(value, position)
  else let
    val c = _lua_byte(buf, position)
  in
    if (if c >= 48 then c <= 57 else false) then _lua_digits(buf, n, position + 1, value * 10 + (c - 48), count + 1)
    else @(value, position)
  end

(* The byte an escape stands for, whose letter e is at position (past the backslash), and where it ends: "\n", "\t", "\r", "\a",
   "\b", "\f", "\v", up to three decimal digits, or the byte itself (a quote, a backslash, a line feed) *)
fn _lua_escape {l:agz}{owner:addr}{n:nat}{position:nat | position < n}
  (buf: !$A.arrx(byte, l, n, owner), n: int n, position: int position, e: int): [value:nat | value < 256][next:int | position < next; next <= n] @(int value, int next) =
  if e = 110 then @(10, position + 1)
  else if e = 116 then @(9, position + 1)
  else if e = 114 then @(13, position + 1)
  else if e = 97 then @(7, position + 1)
  else if e = 98 then @(8, position + 1)
  else if e = 102 then @(12, position + 1)
  else if e = 118 then @(11, position + 1)
  else if (if e >= 48 then e <= 57 else false) then let
    val @(value, next) = _lua_digits(buf, n, position + 1, e - 48, 1)
    val byte_value = $AR.low_byte(value)
  in @(byte_value, next) end
  else let
    val byte_value = $AR.low_byte(e)
  in @(byte_value, position + 1) end

(* How a Lua string read into an array ended: at its quote, past the array's end, or with the file, which has no quote after it *)
datatype lua_string_end = LuaWhole | LuaTooLong | LuaUnclosed

fn _lua_whole (string_end: lua_string_end): bool =
  case+ string_end of
  | LuaWhole() => true
  | LuaTooLong() => false
  | LuaUnclosed() => false

(* The string whose bytes start at position, decoded as Lua reads it into out[at, most) (cut before a character that does not
   fit): its length, and how it ended *)
fun _lua_read {l:agz}{owner:addr}{n:nat}{position:nat | position <= n}{out_loc:agz}{most:pos}{at:nat | at <= most} .<n - position>.
  (buf: !$A.arrx(byte, l, n, owner), n: int n, position: int position, quote: int, out: !$A.arr(byte, out_loc, most), most: int most, at: int at)
  : [k:nat | k <= most] @(int k, lua_string_end) =
  if position >= n then @(at, LuaUnclosed())
  else let
    val c = _lua_byte(buf, position)
  in
    if c = quote then @(at, LuaWhole())
    else if c <> 92 then
      (if at + _utf8_width(c) > most then @(at, LuaTooLong())
       else let val () = $A.write_byte(out, at, c) in _lua_read(buf, n, position + 1, quote, out, most, at + 1) end)
    else if position + 1 >= n then @(at, LuaUnclosed())
    else let
      val e = _lua_byte(buf, position + 1)
      val @(value, next) = _lua_escape(buf, n, position + 1, e)
    in
      if at + 1 > most then @(at, LuaTooLong())
      else let val () = $A.write_byte(out, at, value) in _lua_read(buf, n, next, quote, out, most, at + 1) end
    end
  end

(* The string at at (none when at is -1 or not a string), at most most bytes of it, in an array of its length + 1 bytes, and
   how it ended (none: at its quote) *)
fn _lua_string {l:agz}{owner:addr}{n:nat}{at:int | ~1 <= at; at < n}{most:pos | most <= IMPORT_QUOTE_MAX}
  (buf: !$A.arrx(byte, l, n, owner), n: int n, at: int at, most: int most)
  : [text_loc:agz][text_len:nat | text_len <= most] @($A.arr(byte, text_loc, text_len + 1), int text_len, lua_string_end) =
  if at < 0 then let val empty = $A.alloc<byte>(1) in @(empty, 0, LuaWhole()) end
  else let
    val c = _lua_byte(buf, at)
  in
    if (if c = 34 then false else c <> 39) then let val empty = $A.alloc<byte>(1) in @(empty, 0, LuaWhole()) end
    else let
      val read = $A.alloc<byte>(most)
      val @(read_len, string_end) = _lua_read(buf, n, at + 1, c, read, most, 0)
      val text = _copy_prefix(read, read_len)
      val () = $A.free<byte>(read)
    in @(text, read_len, string_end) end
  end

(* A page bookmark of KOReader's whose entries start at inside, the number-th, read into a pending import by its "page", an
   xpointer (a number in a PDF: no place), with its text and note: whether it has one *)
fn _import_koreader_mark {l,text_loc,note_loc:agz}{owner:addr}{n:nat}{inside:nat | inside <= n}{text_len:nat | text_len <= TEXT_MAX}{note_len:nat | note_len <= NOTE_MAX}
  (buf: !$A.arrx(byte, l, n, owner), n: int n, inside: int inside, number: Int,
   text: $A.arr(byte, text_loc, text_len + 1), text_len: int text_len, note: $A.arr(byte, note_loc, note_len + 1), note_len: int note_len): bool = let
  val @(page, page_len, page_end) = _lua_string(buf, n, _lua_member(buf, n, inside, "page", 4), IMPORT_POINTER_MAX)
in
  if page_len <= 0 then let
    val () = $A.free<byte>(page)
    val () = $A.free<byte>(text)
    val () = $A.free<byte>(note)
  in false end
  else let
    val form = _place_form(page_len, _lua_whole(page_end))
    val none = $A.alloc<byte>(1)
    val () = _import_xpointer_push(number, Bookmark(), form, page, page_len, none, 0, text, text_len, note, note_len)
  in true end
end

(* KOReader's annotation whose entries start at inside and that has no CFI, the number-th, read into a pending import by its
   xpointers and its whole text, which KOReader compares with the text between them too (readerannotation.lua's
   isTextAtXPointers), with its style, text and note: whether it has any (a PDF's places are tables) *)
fn _import_koreader_pointers {l,text_loc,note_loc:agz}{owner:addr}{n:nat}{inside:nat | inside <= n}{text_len:nat | text_len <= TEXT_MAX}{note_len:nat | note_len <= NOTE_MAX}
  (buf: !$A.arrx(byte, l, n, owner), n: int n, inside: int inside, number: Int, style: annotation_kind,
   text: $A.arr(byte, text_loc, text_len + 1), text_len: int text_len, note: $A.arr(byte, note_loc, note_len + 1), note_len: int note_len): bool = let
  val @(start, start_len, start_end) = _lua_string(buf, n, _lua_member(buf, n, inside, "pos0", 4), IMPORT_POINTER_MAX)
  val @(finish, finish_len, finish_end) = _lua_string(buf, n, _lua_member(buf, n, inside, "pos1", 4), IMPORT_POINTER_MAX)
in
  if start_len <= 0 then let
    val () = $A.free<byte>(start)
    val () = $A.free<byte>(finish)
  in _import_koreader_mark(buf, n, inside, number, text, text_len, note, note_len) end
  else if finish_len <= 0 then let
    val () = $A.free<byte>(start)
    val () = $A.free<byte>(finish)
  in _import_koreader_mark(buf, n, inside, number, text, text_len, note, note_len) end
  else let
    val @(quote, quote_len, quote_end) = _lua_string(buf, n, _lua_member(buf, n, inside, "text", 4), IMPORT_QUOTE_MAX)
    val whole = (if _lua_whole(start_end) then (if _lua_whole(finish_end) then _lua_whole(quote_end) else false) else false): bool
    val form = _range_form(start_len, finish_len, quote_len, whole)
    val after_len = finish_len + quote_len
    val after = $A.alloc<byte>(after_len)
    val () = _copy_bytes_to(finish, after, 0, finish_len, 0)
    val () = _copy_bytes_to(quote, after, finish_len, quote_len, 0)
    val () = $A.free<byte>(finish)
    val () = $A.free<byte>(quote)
    val () = _import_xpointer_push(number, style, form, start, start_len, after, after_len, text, text_len, note, note_len)
  in true end
end

(* KOReader's annotation whose entries start at inside, the number-th, read into a pending import when it has a place: its CFI, or,
   when that is none or not whole, its xpointers *)
fn _import_koreader_item {l:agz}{owner:addr}{n:nat}{inside:nat | inside <= n}
  (buf: !$A.arrx(byte, l, n, owner), n: int n, inside: int inside, number: Int): item_read = let
  val @(text, text_len, _) = _lua_string(buf, n, _lua_member(buf, n, inside, "text", 4), TEXT_MAX)
  val @(note, note_len, _) = _lua_string(buf, n, _lua_member(buf, n, inside, "note", 4), NOTE_MAX)
  val @(drawer, drawer_len, _) = _lua_string(buf, n, _lua_member(buf, n, inside, "drawer", 6), 16)
  val @(colour, colour_len, _) = _lua_string(buf, n, _lua_member(buf, n, inside, "color", 5), 16)
  val style = _koreader_style(drawer, drawer_len, colour, colour_len)
  val @(cfi, cfi_len, cfi_end) = _lua_string(buf, n, _lua_member(buf, n, inside, "epubcfi", 7), IMPORT_CFI_MAX)
in
  if cfi_len <= 0 then let
    val () = $A.free<byte>(cfi)
  in if _import_koreader_pointers(buf, n, inside, number, style, text, text_len, note, note_len) then ItemPending() else ItemNoPlace() end
  else (case+ cfi_end of
    | LuaWhole() => let
        val href = $A.alloc<byte>(1)
        val () = _import_push(number, style, CfiForm(), cfi, cfi_len, cfi_len, text, text_len, href, 0, note, note_len)
        val () = $A.free<byte>(cfi)
        val () = $A.free<byte>(text)
      in ItemPending() end
    (* a CFI cut short points elsewhere: not taken *)
    | LuaTooLong() => let
        val () = $A.free<byte>(cfi)
      in if _import_koreader_pointers(buf, n, inside, number, style, text, text_len, note, note_len) then ItemPending() else ItemCfiTooLong() end
    | LuaUnclosed() => let
        val () = $A.free<byte>(cfi)
      in if _import_koreader_pointers(buf, n, inside, number, style, text, text_len, note, note_len) then ItemPending() else ItemNoPlace() end)
end

(* KOReader's annotations from position (past the list's brace), to its closing brace, added to the ones read before *)
fun _import_koreader_items {l:agz}{owner:addr}{n:nat}{position:nat | position <= n} .<n - position>.
  (buf: !$A.arrx(byte, l, n, owner), n: int n, position: int position, number: Int, read: items_read): items_read = let
  val next = _lua_ws(buf, n, position)
in
  if next >= n then read
  else let
    val c = _lua_byte(buf, next)
  in
    if c = 125 then read
    else if c = 44 then _import_koreader_items(buf, n, next + 1, number, read)
    else let
      val value = (if c = 91 then _lua_entry_value(buf, n, next) else next): [at:int | ~1 <= at; at < n] int at
    in
      if value < 0 then read
      else let
        val item = (if _lua_byte(buf, value) = 123 then _import_koreader_item(buf, n, value + 1, number) else ItemNoPlace()): item_read
        val after = _lua_scan(buf, n, value, 0)
        val read_after = _items_add(read, item)
      in
        if after <= next then read_after
        else _import_koreader_items(buf, n, after, number + 1, read_after)
      end
    end
  end
end

fun _lua_word_from {l:agz}{owner:addr}{n:nat}{position:nat | position <= n}{word_len:pos}{i:nat | i <= word_len} .<word_len - i>.
  (buf: !$A.arrx(byte, l, n, owner), n: int n, position: int position, word: string word_len, word_len: int word_len, i: int i): bool =
  if i >= word_len then true
  else if position + i >= n then false
  else if _lua_byte(buf, position + i) <> $AR.byte_of_char(string_get_at(word, i)) then false
  else _lua_word_from(buf, n, position, word, word_len, i + 1)

(* KOReader's book settings buf[0, n) from start (its "return"), read into pending imports *)
fn _import_koreader {l:agz}{owner:addr}{n:pos}{start:nat | start < n}
  (buf: !$A.arrx(byte, l, n, owner), n: int n, start: int start): items_read =
  if start + 6 > n then _items_none()
  else if ~_lua_word_from(buf, n, start, "return", 6, 0) then _items_none()
  else let
    val table = _lua_ws(buf, n, start + 6)
  in
    if table >= n then _items_none()
    else if _lua_byte(buf, table) <> 123 then _items_none()
    else let
      val annotations = _lua_member(buf, n, table + 1, "annotations", 11)
    in
      if annotations < 0 then _items_none()
      else if _lua_byte(buf, annotations) <> 123 then _items_none()
      else _import_koreader_items(buf, n, annotations + 1, 0, _items_none())
    end
  end

(* The file buf[0, n) read into pending imports: a JSON object (a Readium annotation set, KOReader's JSON export, or what
   epub.js's reader kept), or KOReader's Lua book settings *)
fn _import_set {l:agz}{owner:addr}{n:pos} (buf: !$A.arrx(byte, l, n, owner), n: int n): items_read = let
  val start = _lua_ws(buf, n, 0)
in
  if start >= n then _items_none()
  else if _lua_byte(buf, start) <> 123 then _import_koreader(buf, n, start)
  else let
    val key = $A.alloc<byte>(16)
    val read = _import_items_in(buf, n, start + 1, key)
    val () = $A.free<byte>(key)
  in read end
end

(* The chapter a spine step names: item N / 2 - 1 of the spine, as Quire writes its own; -1 for none *)
fn _chapter_of_spine (spine: cfi_spine_step): Int =
  case+ spine of
  | ~CfiSpineItem(step) => if step < 2 then ~1 else if (step / 2) * 2 <> step then ~1 else step / 2 - 1
  | ~CfiNotSpine() => ~1

(* The chapter the xpointer place[start, stop) names; -1 for none *)
fn _xpointer_chapter {place_loc:agz}{place_size:pos}{start,stop:nat | start <= stop; stop <= place_size}
  (place: !$A.borrow(byte, place_loc, place_size), start: int start, stop: int stop): Int = let
  val @(spine, _) = xpointer_spine(place, start, stop)
in _chapter_of_spine(spine) end

fn _cfi_chapter {place_loc:agz}{place_size:pos} (place: !$A.borrow(byte, place_loc, place_size), size: int place_size): Int = let
  val @(start, stop) = cfi_body(place, size)
  val @(spine, _) = cfi_spine(place, start, stop)
in _chapter_of_spine(spine) end

(* The chapter a pending import's place names: a whole CFI's spine step's, or its first xpointer's; -1 for none *)
fn _import_spine_chapter {cfi_loc:agz}{cfi_len:pos | cfi_len <= IMPORT_PLACE_MAX}{first_len:pos | first_len <= cfi_len}
  (form: !import_form(cfi_len, first_len), cfi: !$A.arr(byte, cfi_loc, cfi_len), cfi_len: int cfi_len, first_len: int first_len): Int = let
  val copy = $A.alloc<byte>(cfi_len)
  val () = _copy_bytes(cfi, copy, cfi_len, 0)
  val @(copy_frozen, copy_bytes) = $A.freeze<byte>(copy)
  val chapter = (case+ form of
    | CfiForm() => _cfi_chapter(copy_bytes, cfi_len)
    | XpointerRangeForm(_) => _xpointer_chapter(copy_bytes, 0, first_len)
    | XpointerQuoteForm() => _xpointer_chapter(copy_bytes, 0, first_len)
    | XpointerPlaceForm() => _xpointer_chapter(copy_bytes, 0, first_len)
    | CutForm() => _xpointer_chapter(copy_bytes, 0, first_len)): Int
  val () = release_bytes(copy_frozen, copy_bytes)
in chapter end

(* Each pending import's chapter: its source's in found (the book's chapters' hrefs); with no source, the one its
   place names (_import_spine_chapter); none (-1) when its source names a file this version has not *)
fun _import_chapters {count:nat} .<count>. (list: !imports(count), found: !hrefs): void =
  case+ list of
  | imports_nil() => ()
  | @imports_cons(chapter, _, _, form, cfi, cfi_len, first_len, href, href_len, _, _, _, _, rest) => let
      val matched = (if href_len > 0 then hrefs_find(found, href, href_len) else _import_spine_chapter(form, cfi, cfi_len, first_len)): Int
      val () = chapter := matched
      val () = _import_chapters(rest, found)
      prval () = fold@(list)
    in end

fun _imports_count {count:nat} .<count>. (list: !imports(count)): int count =
  case+ list of
  | imports_nil() => 0
  | imports_cons(_, _, _, _, _, _, _, _, _, _, _, _, _, rest) => 1 + _imports_count(rest)

(* The annotations panel's progress line: how many of the file's imports are resolved, "Importing places: 12 of 400" (keyword: import-slice) *)
fn _import_progress (): void = let
  val cell = _imports_take()
  val+ @ImportsCell(list) = cell
  val pending = _imports_count(list)
  prval () = fold@(cell)
  val () = _imports_put(cell)
  val total = !_import_total
  val resolved = (if total > pending then total - pending else 0): Nat
  val line = $A.alloc<byte>(96)
  val () = $A.write_text(line, 0, $A.text_lit("Importing places: "), 18)
  val at = $S.int_to_str(line, 18, 96, resolved)
  val () = $A.write_text(line, at, $A.text_lit(" of "), 4)
  val at = $S.int_to_str(line, at + 4, 96, (if total > 0 then total else 0): Nat)
  val () = ui_text_buf("annotations-import-progress", line, at)
in ui_show("annotations-import-progress", true) end

#pub fn annot_import_chapters (found: !hrefs): void

implement annot_import_chapters (found) = let
  val cell = _imports_take()
  val+ @ImportsCell(list) = cell
  val () = _import_chapters(list, found)
  val () = !_import_total := _imports_count(list)
  prval () = fold@(cell)
  val () = _imports_put(cell)
in _import_progress() end

(* The file the annotations panel's Import picked, read into pending imports for the open book (their chapters are found then,
   annot_import_chapters): the promise settles once it is read (or could not be), with how many it holds (annot_import_end says
   how it went) *)
#pub fn annot_import_file (): $P.promise(int, $P.Chained)

fn _import_input (): [l:agz] $A.arr(byte, l, 16) = let
  val input_id = $A.alloc<byte>(16)
  val () = $A.write_text(input_id, 0, $A.text_lit("annotations-file"), 16)
in input_id end

implement annot_import_file () = let
  val () = _imports_put(ImportsCell(imports_nil()))
  val () = !_import_read := ImportNotRead()
  val () = !_import_session := (if _changeable() then !_session else ~1)
  val @(id_frozen, id_bytes) = $A.freeze<byte>(_import_input())
  val file_count = $BF.file_count(id_bytes, 16)
  val () = release_bytes(id_frozen, id_bytes)
in
  (* no file chosen (the choice was cleared): nothing to import, and nothing to say *)
  if file_count <= 0 then let val () = !_import_session := ~1 in $P.ret<int>(0) end
  else if !_import_session < 0 then $P.ret<int>(0)
  else let
    val @(id_frozen, id_bytes) = $A.freeze<byte>(_import_input())
    val pending = $BF.file_open_at(id_bytes, 16, 0)
    val () = release_bytes(id_frozen, id_bytes)
  in
    $P.and_then<$BF.opened><int>(pending, llam(opened) => let
      (* the file is taken from the input: its choice is cleared *)
      val () = app_annotations_input()
    in
      case+ opened of
      | ~$BF.NotOpened() => let val () = !_import_session := ~1 in $P.ret<int>(0) end
      | ~$BF.OpenFailed() => $P.ret<int>(0)
      | ~$BF.Opened(file) => let
          val file_size = $BF.file_size(file)
        in
          if file_size <= 0 then let
            val () = $BF.file_close(file)
            val () = !_import_read := ImportNothing()
          in $P.ret<int>(0) end
          else if file_size > IMPORT_FILE_MAX then let
            val () = $BF.file_close(file)
            val () = !_import_read := ImportNothing()
          in $P.ret<int>(0) end
          else (case+ piece_new(file_size) of
            | ~NoPiece() => let
                val () = $BF.file_close(file)
              in $P.ret<int>(0) end
            | ~Piece(owner, out) => let
                val () = $BF.file_read(file, 0, out, file_size)
                val () = $BF.file_close(file)
                val read = _import_set(out, file_size)
                val () = piece_free(owner, out)
                val () = !_import_cfis_too_long := read.cfis_too_long
                val () = !_import_read := (if read.cfis_too_long > 0 then ImportCfisTooLong() else if read.pending > 0 then ImportSome() else ImportNothing())
              in $P.ret<int>(read.pending) end)
        end
    end)
  end
end

(* ---------------- resolving in a chapter ---------------- *)

(* Whether a pending import's place is a range, a highlight's (a CFI's is read from a copy: a pending import keeps its own) *)
fn _import_is_range {cfi_loc:agz}{cfi_len:pos | cfi_len <= IMPORT_PLACE_MAX}{first_len:int} (form: !import_form(cfi_len, first_len), cfi: !$A.arr(byte, cfi_loc, cfi_len), cfi_len: int cfi_len): bool =
  case+ form of
  | CfiForm() => let
      val copy = $A.alloc<byte>(cfi_len)
      val () = _copy_bytes(cfi, copy, cfi_len, 0)
      val @(copy_frozen, copy_bytes) = $A.freeze<byte>(copy)
      val is_range = cfi_is_range(copy_bytes, cfi_len)
      val () = release_bytes(copy_frozen, copy_bytes)
    in is_range end
  | XpointerRangeForm(_) => true
  | XpointerQuoteForm() => true
  | XpointerPlaceForm() => false
  (* as its style says: a bookmark's is Bookmark *)
  | CutForm() => true

(* Whether the import is still for the book open, in the session it began in *)
fn _import_current (): bool =
  if !_import_session < 0 then false
  else if ~annot_session_current(!_import_session) then false
  else _changeable()

(* The first chapter after after (from 0) a pending import is in, or ~1 *)
fun _import_after_walk {count:nat} .<count>. (list: !imports(count), after: Int, best: Int): Int =
  case+ list of
  | imports_nil() => best
  | imports_cons(chapter, _, _, _, _, _, _, _, _, _, _, _, _, rest) => let
      val wanted = (if chapter > after then (if best < 0 then true else chapter < best) else false): bool
    in _import_after_walk(rest, after, (if wanted then chapter else best): Int) end

(* How many imports are pending: a bound of the chapters their resolving takes, one at most for each *)
#pub fn annot_import_count (): [count:nat] int count

implement annot_import_count () = let
  val cell = _imports_take()
  val+ @ImportsCell(list) = cell
  val counted = _imports_count(list)
  prval () = fold@(cell)
  val () = _imports_put(cell)
in counted end

#pub fn annot_import_chapter_after (after: Int): Int

implement annot_import_chapter_after (after) =
  if ~_import_current() then ~1
  else let
    val cell = _imports_take()
    val+ @ImportsCell(list) = cell
    val found = _import_after_walk(list, after, ~1)
    prval () = fold@(cell)
    val () = _imports_put(cell)
  in found end

(* The byte position a place is at in the chapter's text (an element's name offset, or a place in text), -1 for none; and whether
   it is inside a tag (an element's, so its text starts after the tag) *)
fn _place_position (place: !cfi_place): Int =
  case+ place of
  | CfiElement(position) => position
  | CfiText(position) => position
  | CfiEmptyText(position) => position
  | CfiNoPlace() => ~1

fn _place_in_tag (place: !cfi_place): bool =
  case+ place of
  | CfiElement(_) => true
  | CfiText(_) => false
  | CfiEmptyText(_) => true
  | CfiNoPlace() => false

fn _place_free (place: cfi_place): void =
  case+ place of
  | ~CfiElement(_) => ()
  | ~CfiText(_) => ()
  | ~CfiEmptyText(_) => ()
  | ~CfiNoPlace() => ()

(* The two ends of a pending import's place place[0, place_len) in its chapter (the second is not looked at when it is not a
   range): a highlight whose end is in another chapter, or whose text is not the chapter's, has none *)
fn _import_places {l:agz}{n:pos}{tree_size:nat}{place_loc:agz}{place_len:pos | place_len <= IMPORT_PLACE_MAX}{first_len:pos | first_len <= place_len}
  (form: !import_form(place_len, first_len), chapter: Int, data: !$A.borrow(byte, l, n), size: int n, nodes: !$X.xml_node_list(n, tree_size),
   place: !$A.borrow(byte, place_loc, place_len), place_len: int place_len, first_len: int first_len): @(cfi_place, cfi_place) =
  case+ form of
  | CfiForm() => cfi_resolve_range(data, nodes, place, place_len)
  | XpointerRangeForm(second_end) => let
      val start = xpointer_resolve(data, size, nodes, place, first_len, 0)
      val second = (if _xpointer_chapter(place, first_len, second_end) = chapter then xpointer_resolve(data, size, nodes, place, second_end, first_len)
        else CfiNoPlace()): cfi_place
      val from = _place_position(start)
      val until = _place_position(second)
      val () = _place_free(second)
      val finish = (if from < 0 then CfiNoPlace() else if until < from then CfiNoPlace()
        else quote_range_end(data, nodes, from, until, place, place_len, second_end)): cfi_place
    in @(start, finish) end
  | XpointerQuoteForm() => let
      val start = xpointer_resolve(data, size, nodes, place, first_len, 0)
      val from = _place_position(start)
      val finish = (if from >= 0 then quote_end_from(data, nodes, from, place, place_len, first_len) else CfiNoPlace()): cfi_place
    in @(start, finish) end
  | XpointerPlaceForm() => let val start = xpointer_resolve(data, size, nodes, place, first_len, 0) in @(start, CfiNoPlace()) end
  | CutForm() => @(CfiNoPlace(), CfiNoPlace())

(* The text of data[from, until), its markup left out and each run of white space one space, into out[at, most): its length,
   cut before a character that does not fit (entities are kept as written) *)
fun _source_text {l:agz}{n:pos}{out_loc:agz}{most:pos | most <= TEXT_MAX}{at:nat | at <= most}{from:nat | from <= n} .<n - from>.
  (data: !$A.borrow(byte, l, n), n: int n, from: int from, until: Int, out: !$A.arr(byte, out_loc, most + 1), most: int most, at: int at,
   in_tag: bool, space: bool): [k:nat | k <= most] int k =
  if from >= n then at
  else if from >= until then at
  else let
    val c = $AR.low_byte(byte2int0($A.read<byte>(data, from)))
  in
    if in_tag then _source_text(data, n, from + 1, until, out, most, at, c <> 62, space)
    else if c = 60 then _source_text(data, n, from + 1, until, out, most, at, true, space)
    else if (if c = 32 then true else if c = 10 then true else if c = 9 then true else c = 13) then
      _source_text(data, n, from + 1, until, out, most, at, false, at > 0)
    else let
      val gap = (if space then 1 else 0): [gap:nat | gap <= 1] int gap
      val width = (if c >= 240 then 4 else if c >= 224 then 3 else if c >= 192 then 2 else 1): [width:int | 1 <= width; width <= 4] int width
      val needed = (if c >= 128 then (if c < 192 then 1 else width) else 1): [needed:int | 1 <= needed; needed <= 4] int needed
    in
      if at + gap + needed > most then at
      else let
        val () = (if gap > 0 then $A.write_byte(out, at, 32) else ())
        val () = $A.write_byte(out, at + gap, c)
      in _source_text(data, n, from + 1, until, out, most, at + gap + 1, false, false) end
    end
  end

(* An annotation imported into the open book's: the CFI was resolved, or it is kept as not found (none when the book has as many
   as are added to one here, keyword: annotation-count) *)
fn _import_add {text_loc,note_loc:agz}{text_len:nat | text_len <= TEXT_MAX}{note_len:nat | note_len <= NOTE_MAX}
  (kind: annotation_kind, chapter: Int, start_node: Int, start_offset: Int, end_node: Int, end_offset: Int,
   text: $A.arr(byte, text_loc, text_len + 1), text_len: int text_len, note: $A.arr(byte, note_loc, note_len + 1), note_len: int note_len): void = let
  val+ ~AnnotationsCell(annotations, count) = _take()
in
  if count >= ANNOTATIONS_MAX then let
    val () = $A.free<byte>(text)
    val () = $A.free<byte>(note)
  in _put(AnnotationsCell(annotations, count)) end
  else let
    (* made in no page of this reader: no page and no print page *)
    val label = $A.alloc<byte>(1)
  in _put(AnnotationsCell(_insert(kind, chapter, start_node, start_offset, end_node, end_offset, 0, $TM.epoch_minutes(), stamp_now(), text, text_len, note, note_len, label, 0, annotations), count + 1)) end
end

(* Whether text[0, text_len) is the text of annotation index *)
fn _same_text_at {text_loc:agz}{text_size:pos}{text_len:nat | text_len <= text_size} (index: int, text: !$A.arr(byte, text_loc, text_size), text_len: int text_len): bool = let
  val cell = _take()
  val+ @AnnotationsCell(annotations, _) = cell
  val @(have, have_len) = _text_at(annotations, index)
  prval () = fold@(cell)
  val () = _put(cell)
  fun same {have_loc:agz}{have_size:pos}{len:nat | len <= have_size; len <= text_size}{i:nat | i <= len} .<len - i>.
    (have: !$A.arr(byte, have_loc, have_size), text: !$A.arr(byte, text_loc, text_size), len: int len, i: int i): bool =
    if i >= len then true
    else if byte2int0($A.get<byte>(have, i)) <> byte2int0($A.get<byte>(text, i)) then false
    else same(have, text, len, i + 1)
  val equal = (if have_len <> text_len then false else same(have, text, text_len, 0)): bool
  val () = $A.free<byte>(have)
in equal end

(* The index of the annotation of kind's sort (a highlight, or a bookmark) at the place, or -1: a highlight and a bookmark at one
   place are two (as a merge takes them, _same_mark) *)
fn _mark_index_of (kind: annotation_kind, chapter: Int, start_node: Int, start_offset: Int): int = let
  fun find {count:nat} .<count>. (annotations: !annotations(count), i: int): int =
    case+ annotations of
    | annotations_nil() => ~1
    | @annotations_cons(entry_kind, entry_chapter, node, offset, _, _, _, _, _, _, _, _, _, _, _, rest) =>
      if (if _same_mark(entry_kind, kind) then (if entry_chapter = chapter then (if node = start_node then offset = start_offset else false) else false) else false) then let
        prval () = fold@(annotations)
      in i end
      else let
        val found = find(rest, i + 1)
        prval () = fold@(annotations)
      in found end
  val cell = _take()
  val+ @AnnotationsCell(annotations, _) = cell
  val found = find(annotations, 0)
  prval () = fold@(cell)
  val () = _put(cell)
in found end

(* What a pending import kept as not found shows: its quote (consumed), or, when it has none, its CFI or its first xpointer *)
fn _lost_text {cfi_loc,text_loc:agz}{cfi_len:pos}{first_len:pos | first_len <= cfi_len}{text_len:nat | text_len <= TEXT_MAX}
  (cfi: !$A.arr(byte, cfi_loc, cfi_len), first_len: int first_len, text: $A.arr(byte, text_loc, text_len + 1), text_len: int text_len)
  : [shown_loc:agz][shown_len:nat | shown_len <= TEXT_MAX] @($A.arr(byte, shown_loc, shown_len + 1), int shown_len) =
  if text_len > 0 then @(text, text_len)
  else let
    val () = $A.free<byte>(text)
    val shown_len = (if first_len <= TEXT_MAX then first_len else TEXT_MAX): [shown_len:pos | shown_len <= TEXT_MAX; shown_len <= first_len] int shown_len
    val shown = $A.alloc<byte>(shown_len + 1)
    val () = _copy_bytes(cfi, shown, shown_len, 0)
  in @(shown, shown_len) end

(* A pending import kept as not found in this version: under LOST_CHAPTER and its chapter (0 when none matched), its number in
   the file as its node so that two are two, with its quote or, when it has none, its place as its text; one already kept so (the
   same file imported again) is not added twice *)
fn _import_lost {cfi_loc,text_loc,note_loc:agz}{cfi_len:pos}{first_len:pos | first_len <= cfi_len}{text_len:nat | text_len <= TEXT_MAX}{note_len:nat | note_len <= NOTE_MAX}
  (chapter: Int, number: Int, kind: annotation_kind, cfi: !$A.arr(byte, cfi_loc, cfi_len), first_len: int first_len,
   text: $A.arr(byte, text_loc, text_len + 1), text_len: int text_len, note: $A.arr(byte, note_loc, note_len + 1), note_len: int note_len): void = let
  val kept_chapter = (if chapter >= 0 then LOST_CHAPTER + chapter else LOST_CHAPTER): Int
  val @(shown, shown_len) = _lost_text(cfi, first_len, text, text_len)
  val index = _index_of(kept_chapter, number, 0)
in
  if (if index >= 0 then _same_text_at(index, shown, shown_len) else false) then let
    val () = $A.free<byte>(shown)
  in $A.free<byte>(note) end
  else _import_add(kind, kept_chapter, number, 0, number, 0, shown, shown_len, note, note_len)
end

(* A pending import of the chapter (its text data, its cells bytes, its nodes) resolved: a highlight between the ends of its
   place, or a bookmark at a place that is not a range, with its quote or the chapter's text there; one already there
   is not added twice; one that does not resolve is kept as not found *)
fn _import_resolve_one {l:agz}{n:pos}{cs:$A.cells}{tree_size:nat}{cfi_loc,text_loc,note_loc:agz}{cfi_len:pos | cfi_len <= IMPORT_PLACE_MAX}{first_len:pos | first_len <= cfi_len}
  {text_len:nat | text_len <= TEXT_MAX}{note_len:nat | note_len <= NOTE_MAX}
  (data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), nodes: !$X.xml_node_list(n, tree_size), size: int n,
   chapter: Int, number: Int, style: annotation_kind, form: !import_form(cfi_len, first_len), cfi: !$A.arr(byte, cfi_loc, cfi_len), cfi_len: int cfi_len, first_len: int first_len,
   text: $A.arr(byte, text_loc, text_len + 1), text_len: int text_len, note: $A.arr(byte, note_loc, note_len + 1), note_len: int note_len): void = let
  val is_range = _import_is_range(form, cfi, cfi_len)
  val copy = $A.alloc<byte>(cfi_len)
  val () = _copy_bytes(cfi, copy, cfi_len, 0)
  val @(copy_frozen, copy_bytes) = $A.freeze<byte>(copy)
  val @(start_place, finish_place) = _import_places(form, chapter, data, size, nodes, copy_bytes, cfi_len, first_len)
  val () = release_bytes(copy_frozen, copy_bytes)
  val start_position = _place_position(start_place)
  val start_in_tag = _place_in_tag(start_place)
  val finish_position = _place_position(finish_place)
  val () = _place_free(start_place)
  val () = _place_free(finish_place)
  val start = content_anchor_of(data, bytes, nodes, start_position)
  val finish = (if is_range then content_anchor_of(data, bytes, nodes, finish_position) else content_anchor_of(data, bytes, nodes, start_position)): content_anchor
  val kind = (if is_range then style else Bookmark()): annotation_kind
in
  case+ start of
  | ~ContentAnchorNone() => let
      val () = (case+ finish of ~ContentAnchorAt(_, _) => () | ~ContentAnchorNone() => ())
    in _import_lost(chapter, number, kind, cfi, first_len, text, text_len, note, note_len) end
  | ~ContentAnchorAt(start_node, start_offset) =>
    (case+ finish of
     | ~ContentAnchorNone() => _import_lost(chapter, number, kind, cfi, first_len, text, text_len, note, note_len)
     | ~ContentAnchorAt(end_node, end_offset) =>
       (* a range that ends before it starts, or where it starts, marks nothing *)
       if (if is_range then (if start_node = end_node then start_offset >= end_offset else start_node > end_node) else false) then
         _import_lost(chapter, number, kind, cfi, first_len, text, text_len, note, note_len)
       else if _mark_index_of(kind, chapter, start_node, start_offset) >= 0 then let
         val () = $A.free<byte>(text)
       in $A.free<byte>(note) end
       else if text_len > 0 then _import_add(kind, chapter, start_node, start_offset, end_node, end_offset, text, text_len, note, note_len)
       else let
         (* no quote: the chapter's own text between the places, or a bookmark's first words *)
         val () = $A.free<byte>(text)
         val most = (if is_range then TEXT_MAX else IMPORT_WORDS_MAX): [most:pos | most <= TEXT_MAX] int most
         val out = $A.alloc<byte>(most + 1)
         val from = (if start_position >= 0 then (if start_position <= size then start_position else size) else size): [from:nat | from <= n] int from
         val until = (if is_range then finish_position else size): Int
         val words_len = _source_text(data, size, from, until, out, most, 0, start_in_tag, false)
         val words = _copy_prefix(out, words_len)
         val () = $A.free<byte>(out)
       in _import_add(kind, chapter, start_node, start_offset, end_node, end_offset, words, words_len, note, note_len) end)
end

(* When a slice of an import began, by the clock (bridge's epoch_millis, high * 2^30 + low) *)
typedef slice_began = @{high= int, low= int}

fn _slice_begin (): slice_began = let
  val @(high, low) = $TM.epoch_millis()
in @{high= high, low= low} end

(* Whether a slice has time left: less than IMPORT_SLICE_MS of it is gone. A clock that was set back, or that passed into the next 2^30 ms, ends the
   slice, which is then only shorter than it could be *)
fn _slice_has_time (began: slice_began): bool = let
  val @(high, low) = $TM.epoch_millis()
in
  if high <> began.high then false
  else if low < began.low then false
  else low - began.low < IMPORT_SLICE_MS
end

(* The pending imports of the chapter resolved (and taken off the list) from the first one until the slice has no time left, one at least, and
   the others kept *)
fun _import_resolve_walk {count:nat}{l:agz}{n:pos}{cs:$A.cells}{tree_size:nat} .<count>.
  (list: imports(count), shown_chapter: Int, began: slice_began, data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), nodes: !$X.xml_node_list(n, tree_size), size: int n)
  : [left:nat] imports(left) =
  case+ list of
  | ~imports_nil() => imports_nil()
  | ~imports_cons(chapter, number, style, form, cfi, cfi_len, first_len, href, href_len, text, text_len, note, note_len, rest) =>
    if chapter = shown_chapter then let
      val () = _import_resolve_one(data, bytes, nodes, size, chapter, number, style, form, cfi, cfi_len, first_len, text, text_len, note, note_len)
      val () = _import_form_free(form)
      val () = $A.free<byte>(cfi)
      val () = $A.free<byte>(href)
    in if _slice_has_time(began) then _import_resolve_walk(rest, shown_chapter, began, data, bytes, nodes, size) else rest end
    else imports_cons(chapter, number, style, form, cfi, cfi_len, first_len, href, href_len, text, text_len, note, note_len,
      _import_resolve_walk(rest, shown_chapter, began, data, bytes, nodes, size))

(* Whether a pending import of the chapter is left *)
fn _import_chapter_left (chapter: Int): bool = let
  val cell = _imports_take()
  val+ @ImportsCell(list) = cell
  val found = _import_after_walk(list, chapter - 1, ~1)
  prval () = fold@(cell)
  val () = _imports_put(cell)
in found = chapter end

(* Some of the pending imports of the chapter (its text data of size bytes, its cells bytes, its nodes) resolved into the open book's
   annotations, a slice of them (keyword: import-slice): whether the chapter has more, for the next slice; the annotations are stored
   when it has none, and the progress shown is the count resolved so far. The slice is as many places as IMPORT_SLICE_MS has time for *)
#pub fn annot_import_resolve_some {l:agz}{n:pos}{cs:$A.cells}{tree_size:nat}
  (chapter: Int, data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), nodes: !$X.xml_node_list(n, tree_size), size: int n): bool

implement annot_import_resolve_some (chapter, data, bytes, nodes, size) =
  if ~_import_current() then false
  else let
    val+ ~ImportsCell(list) = _imports_take()
    val left = _import_resolve_walk(list, chapter, _slice_begin(), data, bytes, nodes, size)
    val () = _imports_put(ImportsCell(left))
    val () = _import_progress()
    val more = _import_chapter_left(chapter)
    val () = (if more then () else _save())
  in more end

(* Every pending import left kept as not found: its chapter is not in this version, or its text could not be had *)
fun _import_lost_all {count:nat} .<count>. (list: imports(count)): void =
  case+ list of
  | ~imports_nil() => ()
  | ~imports_cons(chapter, number, style, form, cfi, cfi_len, first_len, href, _, text, text_len, note, note_len, rest) => let
      val is_range = _import_is_range(form, cfi, cfi_len)
      val () = _import_form_free(form)
      val () = _import_lost(chapter, number, (if is_range then style else Bookmark()), cfi, first_len, text, text_len, note, note_len)
      val () = $A.free<byte>(cfi)
      val () = $A.free<byte>(href)
    in _import_lost_all(rest) end

(* The reader told how many of the file's annotations were not imported, since their CFIs are over IMPORT_CFI_MAX bytes *)
fn _import_say_cfis_too_long (): void = let
  val count = !_import_cfis_too_long
  val text = $A.alloc<byte>(256)
  val at = $S.int_to_str(text, 0, 256, count)
  val () = modal_inform("Import annotations")
in
  if count = 1 then let
    val stop = _literal(text, at, " annotation was not imported: its CFI, which says where in the book it is, is over 1024 bytes, the most that Quire reads.")
  in modal_text(text, stop) end
  else let
    val stop = _literal(text, at, " annotations were not imported: their CFIs, which say where in the book they are, are over 1024 bytes, the most that Quire reads.")
  in modal_text(text, stop) end
end

(* The import ended: what is left kept as not found, the marks and the lists shown again; a file with no annotation Quire can
   read, one that could not be read, or annotations lost since their CFIs are too long, are said so *)
#pub fn annot_import_end (): void

implement annot_import_end () = let
  val+ ~ImportsCell(list) = _imports_take()
  val () = ui_clear("annotations-import-progress")
  val () = ui_show("annotations-import-progress", false)
in
  if ~_import_current() then let
    val () = _imports_free(list)
  in !_import_session := ~1 end
  else let
    val () = _import_lost_all(list)
    val () = _save()
    val () = !_import_session := ~1
    val () = annot_marks()
    val () = annot_star()
    val () = _lists_render()
  in
    case+ !_import_read of
    | ImportNotRead() => let
        val () = modal_inform("Import annotations")
      in modal_text_lit("The file could not be read.") end
    | ImportNothing() => let
        val () = modal_inform("Import annotations")
      in modal_text_lit("This file holds no annotation that Quire can read.") end
    | ImportSome() => ()
    | ImportCfisTooLong() => _import_say_cfis_too_long()
  end
end


end (* #target wasm *)
