(* publisher_size -- the size most of a book's text is set in, measured when
   the book opens

   quire#431, stage 2. Each of a bounded sample of the book's chapters is
   read: its `<link rel=stylesheet>` sheets (the entries they name, read
   and joined) and its `<style>` texts, matched by src/css_cascade.bats
   against its elements, and the characters set in each size are tallied
   over the sample. The size with the most characters is the book's
   dominant size, kept in memory for the open book (it is derived from the
   book's file by an algorithm that will widen, so it is not stored: a
   stored number would go stale at each change, and re-measuring costs
   the sample's reading, the decision on quire#431). It reaches no page
   yet (stage 3 uses it).

   The sample: at most SAMPLE_MAX chapters at an even stride through the
   spine (all of them in a book of that many or fewer), so front matter
   does not stand for the book. Each chapter's sheets are at most
   SHEET_BYTES_MAX bytes joined; a sheet past that is not read. The chapter
   is read twice when it links to sheets (once to find their entries, once
   to match them): the entries are awaited between, and a chapter's tree
   and bytes do not wait with them. A chapter or sheet that cannot be read
   is passed over, as the measure is a statistic. *)

#target wasm begin

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use promise as P
#use xml-tree as X
#use zip as Z

staload "xhtml_parse.sats"
staload "paths.sats"
staload "book.sats"
staload "text_proved.sats"
staload "css_size.sats"
staload "css_cascade.sats"

(* The chapters measured at most *)
stadef SAMPLE_MAX = 16
#define SAMPLE_MAX 16

(* The most bytes of style sheets a chapter's are joined to *)
#define SHEET_BYTES_MAX 524288

(* The most bytes of chapters (decompressed) the sample reads in all, and
   the most a chapter may be compressed: a book of one chapter of megabytes
   is not measured (the open waits for the measure) *)
#define SAMPLE_BYTES_MAX 1048576
#define CHAPTER_COMPRESSED_MAX 524288

#pub datatype measured = Measured

(* How a chapter's sizes are given to the page: against the book's
   dominant size (the text of the book is the reader's size, the rest in
   proportion), or as the publisher set them with the reader's size for the
   root (an absolute size stays absolute) *)
#pub datatype sizes_mode = SizesNormalised | SizesRespected

(* What a chapter is read for: to tally its characters (the measure), or to
   map the sizes of its elements (for the page) *)
datatype chapter_purpose = Measuring | Sizing

#pub implement $P.dispose<measured>(_) = ()

(* ============================================================
   What is kept
   ============================================================ *)

(* The measure's number: a new one drops the answers of the one before *)
val _generation = ref<int>(0)

(* The dominant size of the open book in thousandths of a pixel, 0 when
   none is measured *)
val _dominant = ref<int>(0)

(* The bytes of chapters the sample may still read *)
val _budget = ref<int>(0)

#pub fn publisher_dominant_size (): int

implement publisher_dominant_size () = !_dominant

(* The characters tallied so far, by size, while a book is measured *)
datavtype tally_cell = {count:nat} TallyCell of size_tally(count)

val _tally = ref<tally_cell>(TallyCell(tally_new()))

fn _tally_take (): tally_cell = let
  var cell: tally_cell = TallyCell(tally_new())
  val () = ref_exch_elt<tally_cell>(_tally, cell)
in cell end

fn _tally_put (new_cell: tally_cell): void = let
  var cell: tally_cell = new_cell
  val () = ref_exch_elt<tally_cell>(_tally, cell)
  val+ ~TallyCell(old) = cell
in tally_free(old) end


(* The size and alignment maps of the chapter being loaded (keyword: publisher alignment) *)
datavtype sizes_pending =
  | NoSizesPending of ()
  | {mapped,placed:nat} SizesPending of (int, int, size_map(mapped), align_map(placed))

val _pending = ref<sizes_pending>(NoSizesPending())

fn _pending_put (new_cell: sizes_pending): void = let
  var cell: sizes_pending = new_cell
  val () = ref_exch_elt<sizes_pending>(_pending, cell)
in
  case+ cell of
  | ~NoSizesPending() => ()
  | ~SizesPending(_, _, old, old_aligns) => let
      val () = size_map_free(old)
    in align_map_free(old_aligns) end
end

fn _pending_take (): sizes_pending = let
  var cell: sizes_pending = NoSizesPending()
  val () = ref_exch_elt<sizes_pending>(_pending, cell)
in cell end

(* The maps of the chapter being rendered (keyword: publisher alignment) *)
datavtype sizes_active = {mapped,placed:nat} SizesActive of (size_map(mapped), align_map(placed))

val _active = ref<sizes_active>(SizesActive(size_map_new(), align_map_new()))

fn _active_take (): sizes_active = let
  var cell: sizes_active = SizesActive(size_map_new(), align_map_new())
  val () = ref_exch_elt<sizes_active>(_active, cell)
in cell end

fn _active_put (new_cell: sizes_active): void = let
  var cell: sizes_active = new_cell
  val () = ref_exch_elt<sizes_active>(_active, cell)
  val+ ~SizesActive(old, old_aligns) = cell
  val () = size_map_free(old)
in align_map_free(old_aligns) end

(* The sizes of chapter chapter_index, loaded for generation, are the page's
   from here until publisher_sizes_end; none are if they were not loaded *)
#pub fn publisher_sizes_begin (chapter_index: int, generation: int): void

implement publisher_sizes_begin (chapter_index, generation) =
  case+ _pending_take() of
  | ~NoSizesPending() => _active_put(SizesActive(size_map_new(), align_map_new()))
  | ~SizesPending(chapter, loaded, map, aligns) =>
    if chapter = chapter_index then (if loaded = generation then _active_put(SizesActive(map, aligns)) else let
        val () = size_map_free(map)
        val () = align_map_free(aligns)
      in _active_put(SizesActive(size_map_new(), align_map_new())) end)
    else let
      val () = size_map_free(map)
      val () = align_map_free(aligns)
    in _active_put(SizesActive(size_map_new(), align_map_new())) end

(* The step (from 10 to 60 twentieths of the base size) of the element whose
   name is at offset in the chapter being rendered, 0 when the publisher
   gave it no size. The elements are asked for in the document's order *)
#pub fn publisher_sizes_step (offset: int): int

implement publisher_sizes_step (offset) = let
  val+ ~SizesActive(map, aligns) = _active_take()
  val @(step, rest) = size_map_take(map, offset)
  val () = _active_put(SizesActive(rest, aligns))
in step end

(* The alignment of the table element at offset, AlignNone if none, and whether the publisher hid
   the element (keyword: publisher alignment, publisher hidden) *)
#pub fn publisher_aligns_next (offset: int): @(align_value, bool)

implement publisher_aligns_next (offset) = let
  val+ ~SizesActive(map, aligns) = _active_take()
  val @(align, hidden, rest) = align_map_take(aligns, offset)
  val () = _active_put(SizesActive(map, rest))
in @(align, hidden) end

#pub fn publisher_sizes_end (): void

implement publisher_sizes_end () = _active_put(SizesActive(size_map_new(), align_map_new()))

(* ============================================================
   Style sheets joined
   ============================================================ *)

(* The sheets read so far of a chapter, joined (each ended by a line feed) *)
datavtype sheet_acc =
  | NoSheets of ()
  | {sheet_size:pos}{arena_loc:addr}{piece_loc:agz}
    SheetsHeld of (piece_owner(sheet_size, arena_loc), $A.arrx(byte, piece_loc, sheet_size, arena_loc), int sheet_size)

implement $P.dispose<sheet_acc>(acc) =
  case+ acc of
  | ~NoSheets() => ()
  | ~SheetsHeld(owner, held, _) => piece_free(owner, held)

fn _acc_free (acc: sheet_acc): void =
  case+ acc of
  | ~NoSheets() => ()
  | ~SheetsHeld(owner, held, _) => piece_free(owner, held)

(* to[to_at, to_at + len) := from[from_at, from_at + len), from k on *)
fun _copy_range {to_loc:agz}{to_owner:addr}{to_size:pos}{from_loc:agz}{from_size:pos}{to_at,from_at,len:nat | to_at + len <= to_size; from_at + len <= from_size}{k:nat | k <= len} .<len - k>.
  (to: !$A.arrx(byte, to_loc, to_size, to_owner), to_at: int to_at, from: !$A.borrow(byte, from_loc, from_size), from_at: int from_at, len: int len, k: int k): void =
  if k >= len then ()
  else let
    val () = $A.set<byte>(to, to_at + k, $A.read<byte>(from, from_at + k))
  in _copy_range(to, to_at, from, from_at, len, k + 1) end

(* The joined sheets with from[at, at + len) after them; the same when
   there is no room *)
fn _acc_append {from_loc:agz}{from_size:pos}{at,len:nat | at + len <= from_size}
  (acc: sheet_acc, from: !$A.borrow(byte, from_loc, from_size), at: int at, len: int len): sheet_acc =
  if len <= 0 then acc
  else
    (case+ acc of
     | ~NoSheets() => let
         val total = len + 1
       in
         if total > SHEET_BYTES_MAX then NoSheets()
         else if total <= 0 then NoSheets()
         else
           (case+ piece_new(total) of
            | ~NoPiece() => NoSheets()
            | ~Piece(owner, held) => let
                val () = _copy_range(held, 0, from, at, len, 0)
                val () = $A.set<byte>(held, len, $A.int2byte(10))
              in SheetsHeld(owner, held, total) end)
       end
     | ~SheetsHeld(old_owner, old_held, old_size) => let
         val total = old_size + len + 1
       in
         if total > SHEET_BYTES_MAX then SheetsHeld(old_owner, old_held, old_size)
         else if total <= 0 then SheetsHeld(old_owner, old_held, old_size)
         else
           (case+ piece_new(total) of
            | ~NoPiece() => SheetsHeld(old_owner, old_held, old_size)
            | ~Piece(owner, held) => let
                val @(old_frozen, old_view) = $A.freeze<byte>(old_held)
                val () = _copy_range(held, 0, old_view, 0, old_size, 0)
                val () = $A.drop<byte>(old_frozen, old_view)
                val () = piece_free(old_owner, $A.thaw<byte>(old_frozen))
                val () = _copy_range(held, old_size, from, at, len, 0)
                val () = $A.set<byte>(held, old_size + len, $A.int2byte(10))
              in SheetsHeld(owner, held, total) end)
       end)

fun _append_spans {from_loc:agz}{from_size:pos}{count:nat} .<count>.
  (acc: sheet_acc, from: !$A.borrow(byte, from_loc, from_size), spans: !span_list(from_size, count)): sheet_acc =
  case+ spans of
  | SpanNil() => acc
  | SpanCons(at, len, rest) => _append_spans(_acc_append(acc, from, at, len), from, rest)

(* ============================================================
   The sheets a chapter links to
   ============================================================ *)

(* The entries of the sheets a chapter links to, count of them, in the
   document's order *)
datavtype link_entries(file_size:int, count:int) =
  | LinksNil(file_size, 0) of ()
  | {count:nat}{data_offset:nat}{data_size:pos | data_offset + data_size <= file_size; data_size <= 268435456}
    LinksCons(file_size, count + 1) of (int data_offset, int data_size, $Z.compression, link_entries(file_size, count))

(* What was found of a chapter's links in pass pass: nothing was looked for
   (pass 0, the sheets are joined already) or these entries (pass 1) *)
datavtype link_search(file_size:int, pass:int) =
  | LinksSkipped(file_size, 0) of ()
  | {count:nat} LinksFound(file_size, 1) of (link_entries(file_size, count))

datavtype link_entries_found(file_size:int) =
  | {count:nat} LinksListed(file_size) of (link_entries(file_size, count))

fun _entries_free {file_size:int}{count:nat} .<count>. (entries: link_entries(file_size, count)): void =
  case+ entries of
  | ~LinksNil() => ()
  | ~LinksCons(_, _, _, rest) => _entries_free(rest)

fun _entries_reversed {file_size:int}{a,b:nat} .<a>.
  (entries: link_entries(file_size, a), onto: link_entries(file_size, b)): link_entries(file_size, a + b) =
  case+ entries of
  | ~LinksNil() => onto
  | ~LinksCons(offset, size, method, rest) => _entries_reversed(rest, LinksCons(offset, size, method, onto))

(* The entries the hrefs spans name, relative to the chapter whose name
   is at name_offset (dir_len bytes of it are its directory), the last of
   the spans first (so_far reversed) *)
fun _entries_of {file_size:pos}{name_offset,dir_len:nat | name_offset + dir_len <= file_size; dir_len < 65536}{l:agz}{n:pos}{count:nat}{kept:nat} .<count>.
  (serial: int, file_size: int file_size, name_offset: int name_offset, dir_len: int dir_len,
   data: !$A.borrow(byte, l, n), n: int n, spans: !span_list(n, count), so_far: link_entries(file_size, kept)): link_entries_found(file_size) =
  case+ spans of
  | SpanNil() => LinksListed(so_far)
  | SpanCons(at, len, rest) => let
      val path_end = src_end(data, at, len)
    in
      if path_end <= 0 then _entries_of(serial, file_size, name_offset, dir_len, data, n, rest, so_far)
      else
        (case+ book_find_relative(serial, file_size, name_offset, dir_len, data, n, at, path_end) of
         | ~EntryHit(data_offset, data_size, method, _, _) =>
           _entries_of(serial, file_size, name_offset, dir_len, data, n, rest, LinksCons(data_offset, data_size, method, so_far))
         | ~EntryMiss() => _entries_of(serial, file_size, name_offset, dir_len, data, n, rest, so_far))
    end

(* The sheets of the entries, read and added to acc in turn *)
fun _entries_read {file_size:pos}{count:nat} .<count>. (serial: int, file_size: int file_size, entries: link_entries(file_size, count), acc: sheet_acc): $P.promise(sheet_acc, $P.Chained) =
  case+ entries of
  | ~LinksNil() => $P.ret<sheet_acc>(acc)
  | ~LinksCons(data_offset, data_size, method, rest) =>
    (case+ piece_new(data_size) of
     | ~NoPiece() => _entries_read(serial, file_size, rest, acc)
     | ~Piece(compressed_owner, compressed) => let
         val _ = book_read(serial, file_size, data_offset, compressed, data_size)
         (* the entry's bytes are lent as a barr and taken with its proofs (#1167, a piece of #850) *)
         val taken_text = (let
             val (compressed_length, compressed_lent | compressed_barr) = $A.barr_of_arrx(compressed)
             val @(compressed_back, text) = take_text_proved(compressed_length | entry_method_of(method), compressed_barr, data_size)
             val () = piece_free(compressed_owner, $A.barr_to_arrx(compressed_lent | compressed_back))
           in text end): [kind:$Z.inflate_kind][cs:$A.cells] text_taken(kind, cs)
       in
         case+ taken_text of
         | ~TextTaken(_, _, _, _ | owner, held, size) => let
             val @(frozen, cells) = $A.barr_freeze(held)
             val view = $A.cborrow_view(frozen, cells)
             val joined = _acc_append(acc, view, 0, size)
             val () = $A.cborrow_view_drop(frozen, view)
             val () = $A.cborrow_drop(frozen, cells)
             val () = text_give_back(owner, $A.barr_thaw(frozen))
           in _entries_read(serial, file_size, rest, joined) end
         | other => let val () = text_taken_free(other) in _entries_read(serial, file_size, rest, acc) end
       end)

(* ============================================================
   One chapter
   ============================================================ *)

(* The sizes map to give the page; alignments are given all the same (keyword: publisher alignment) *)
fn _sizes_unless_unmeasured {mapped:nat} (mode: sizes_mode, map: size_map(mapped)): [more:nat] size_map(more) =
  case+ mode of
  | SizesRespected() => map
  | SizesNormalised() =>
    if !_dominant <= 0 then let
      val () = size_map_free(map)
    in size_map_new() end
    else map

(* The chapter's elements' sizes, as the purpose says, under the sheets
   joined in acc (freed) and the chapter's own style elements: the characters
   tallied by the size they are set in, or the map of the sizes kept for the
   page *)
fn _chapter_walked {l:agz}{n:pos}{sz:nat}
  (purpose: chapter_purpose, mode: sizes_mode, reading_size: int, chapter_index: int, generation: int,
   xhtml: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, sz), acc: sheet_acc): void = let
  val styles = sheet_style_spans(xhtml, nodes)
  val joined = _append_spans(acc, xhtml, styles)
  val () = span_list_free(styles)
  (* the roots of the sizes: where they start, and what they are against *)
  val initial = (case+ mode of
    | SizesNormalised() => size_of_int(16000)
    | SizesRespected() => size_of_int(reading_size * 1000)): size_computed
  val base = (case+ mode of
    | SizesNormalised() => size_of_int(!_dominant)
    | SizesRespected() => size_of_int(reading_size * 1000)): size_computed
in
  case+ purpose of
  | Measuring() => let
      val ~TallyCell(tally) = _tally_take()
    in
      case+ joined of
      | ~NoSheets() => _tally_put(TallyCell(chapter_tally_unstyled(xhtml, nodes, tally)))
      | ~SheetsHeld(owner, held, size) => let
          val @(frozen, sheet) = $A.freeze<byte>(held)
          val ~SheetRead(_, _, rules) = sheet_rules_read(sheet, size)
          val tally = chapter_tally(xhtml, nodes, sheet, rules, tally)
          val () = css_rules_free(rules)
          val () = $A.drop<byte>(frozen, sheet)
          val () = piece_free(owner, $A.thaw<byte>(frozen))
        in _tally_put(TallyCell(tally)) end
    end
  | Sizing() =>
    (case+ joined of
     | ~NoSheets() => let
         val @(map, aligned) = chapter_maps_unstyled(xhtml, nodes, initial, base)
       in _pending_put(SizesPending(chapter_index, generation, _sizes_unless_unmeasured(mode, map), aligned)) end
     | ~SheetsHeld(owner, held, size) => let
         val @(frozen, sheet) = $A.freeze<byte>(held)
         val ~SheetRead(_, _, rules) = sheet_rules_read(sheet, size)
         val aligns = sheet_aligns_read(sheet, size)
         val @(map, aligned) = chapter_maps(xhtml, nodes, sheet, rules, aligns, initial, base)
         val () = css_rules_free(rules)
         val () = align_rules_free(aligns)
         val () = $A.drop<byte>(frozen, sheet)
         val () = piece_free(owner, $A.thaw<byte>(frozen))
       in _pending_put(SizesPending(chapter_index, generation, _sizes_unless_unmeasured(mode, map), aligned)) end)
end

(* Whether the sheets a chapter links to are in the joined sheets already,
   or are still to be found (the chapter is then read again) *)
datatype link_pass(pass:int) =
  | LinksUnknown(1)
  | LinksKnown(0)

(* The entries a chapter links to, in the document's order: none when the
   sheets are known already *)
fn _links_found {file_size:pos}{name_offset,dir_len:nat | name_offset + dir_len <= file_size; dir_len < 65536}{l:agz}{n:pos}{sz:nat}{pass:nat}
  (serial: int, file_size: int file_size, name_offset: int name_offset, dir_len: int dir_len,
   xhtml: !$A.borrow(byte, l, n), n: int n, nodes: !$X.xml_node_list(n, sz), links: link_pass(pass)): link_search(file_size, pass) =
  case+ links of
  | LinksKnown() => LinksSkipped()
  | LinksUnknown() => let
      val spans = sheet_link_spans(xhtml, nodes)
      val ~LinksListed(found) = _entries_of(serial, file_size, name_offset, dir_len, xhtml, n, spans, LinksNil())
      val () = span_list_free(spans)
    in LinksFound(_entries_reversed(found, LinksNil())) end

(* Whether a chapter of size bytes is over what the sample may still read
   (only the first reading of a chapter spends it) *)
fn _over_budget {pass:nat} (purpose: chapter_purpose, links: link_pass(pass), size: int): bool =
  case+ purpose of
  | Sizing() => false
  | Measuring() =>
    (case+ links of
     | LinksKnown() => false
     | LinksUnknown() => size > !_budget)

fn _budget_spend {pass:nat} (purpose: chapter_purpose, links: link_pass(pass), size: int): void =
  case+ purpose of
  | Sizing() => ()
  | Measuring() =>
    (case+ links of
     | LinksKnown() => ()
     | LinksUnknown() => !_budget := !_budget - size)

(* The load whose chapter was last asked to be sized *)
val _sizing_generation = ref<int>(0)

(* Whether a measure, or the sizing of a chapter, has been replaced by another *)
fn _stale (purpose: chapter_purpose, generation: int): bool =
  case+ purpose of
  | Sizing() => generation <> !_sizing_generation
  | Measuring() => generation <> !_generation

(* Measures chapter chapter_index of book serial *)
fun _chapter_measure {chapter_index:nat}{pass:nat | pass <= 1} .<pass>.
  (purpose: chapter_purpose, mode: sizes_mode, reading_size: int,
   serial: int, chapter_index: int chapter_index, generation: int, acc: sheet_acc, links: link_pass(pass)): $P.promise(measured, $P.Chained) =
  if _stale(purpose, generation) then let
    val () = _acc_free(acc)
  in $P.ret<measured>(Measured()) end
  else
    (case+ book_chapter_get(serial, chapter_index) of
     | ~ChaptersUnknown() => let val () = _acc_free(acc) in $P.ret<measured>(Measured()) end
     | ~ChapterNone(_) => let val () = _acc_free(acc) in $P.ret<measured>(Measured()) end
     | ~ChapterGot(file_size, chapter_start, compressed_size, method, name_offset, _, dir_len, _, _) =>
       if compressed_size > CHAPTER_COMPRESSED_MAX then let val () = _acc_free(acc) in $P.ret<measured>(Measured()) end
       else
       (case+ piece_new(compressed_size) of
        | ~NoPiece() => let val () = _acc_free(acc) in $P.ret<measured>(Measured()) end
        | ~Piece(compressed_owner, compressed) => let
            val _ = book_read(serial, file_size, chapter_start, compressed, compressed_size)
            (* the entry's bytes are lent as a barr and taken with its proofs and the sum the archive states (#1168, a piece of #850);
               an entry with no known sum is not read, as the proved read answered none *)
          in
            case+ book_entry_sum(serial, name_offset) of
            | ~SumUnknown() => let
                val () = piece_free(compressed_owner, compressed)
                val () = _acc_free(acc)
              in $P.ret<measured>(Measured()) end
            | ~SumKnown(want_high, want_low) => let
                val taken_text = (let
                    val (compressed_length, compressed_lent | compressed_barr) = $A.barr_of_arrx(compressed)
                    val @(compressed_back, text) = take_text_proved_sum(compressed_length | entry_method_of(method), compressed_barr, compressed_size, want_high, want_low)
                    val () = piece_free(compressed_owner, $A.barr_to_arrx(compressed_lent | compressed_back))
                  in text end): [kind:$Z.inflate_kind][cs:$A.cells] text_taken(kind, cs)
              in
            case+ taken_text of
            | ~TextTaken(_, _, _, _ | xhtml_owner, xhtml, xhtml_size) =>
              if _stale(purpose, generation) then let
                val () = text_give_back(xhtml_owner, xhtml)
                val () = _acc_free(acc)
              in $P.ret<measured>(Measured()) end
              else if _over_budget(purpose, links, xhtml_size) then let
                val () = text_give_back(xhtml_owner, xhtml)
                val () = _acc_free(acc)
              in $P.ret<measured>(Measured()) end
              else let
                val () = _budget_spend(purpose, links, xhtml_size)
                val @(xhtml_frozen, xhtml_cells) = $A.barr_freeze(xhtml)
                val xhtml_bytes = $A.cborrow_view(xhtml_frozen, xhtml_cells)
                val nodes = xhtml_parse(xhtml_bytes, xhtml_size)
                val search = _links_found(serial, file_size, name_offset, dir_len, xhtml_bytes, xhtml_size, nodes, links)
              in
                case+ search of
                | ~LinksSkipped() => let
                    val () = _chapter_walked(purpose, mode, reading_size, chapter_index, generation, xhtml_bytes, nodes, acc)
                    val () = $X.free_nodes(nodes)
                    val () = $A.cborrow_view_drop(xhtml_frozen, xhtml_bytes)
                    val () = $A.cborrow_drop(xhtml_frozen, xhtml_cells)
                    val () = text_give_back(xhtml_owner, $A.barr_thaw(xhtml_frozen))
                  in $P.ret<measured>(Measured()) end
                | ~LinksFound(~LinksNil()) => let
                    val () = _chapter_walked(purpose, mode, reading_size, chapter_index, generation, xhtml_bytes, nodes, acc)
                    val () = $X.free_nodes(nodes)
                    val () = $A.cborrow_view_drop(xhtml_frozen, xhtml_bytes)
                    val () = $A.cborrow_drop(xhtml_frozen, xhtml_cells)
                    val () = text_give_back(xhtml_owner, $A.barr_thaw(xhtml_frozen))
                  in $P.ret<measured>(Measured()) end
                | ~LinksFound(~LinksCons(data_offset, data_size, method, rest)) => let
                    val () = $X.free_nodes(nodes)
                    val () = $A.cborrow_view_drop(xhtml_frozen, xhtml_bytes)
                    val () = $A.cborrow_drop(xhtml_frozen, xhtml_cells)
                    val () = text_give_back(xhtml_owner, $A.barr_thaw(xhtml_frozen))
                  in
                    $P.and_then<sheet_acc><measured>(_entries_read(serial, file_size, _entries_reversed(rest, LinksCons(data_offset, data_size, method, LinksNil())), acc), llam(joined) =>
                      _chapter_measure(purpose, mode, reading_size, serial, chapter_index, generation, joined, LinksKnown()))
                  end
              end
            | other => let
                val () = text_taken_free(other)
                val () = _acc_free(acc)
              in $P.ret<measured>(Measured()) end
              end
          end))

(* Reads chapter chapter_index of book serial for the page, and keeps the map
   of its elements' sizes for publisher_sizes_begin: against the book's
   dominant size (reading_size is not used), or as the publisher set them
   with root reading_size pixels. No sizes are kept when the book has no
   dominant size measured; the alignments of the elements of tables (keyword:
   publisher alignment) are kept all the same *)
#pub fun publisher_sizes_load {chapter_index:nat}
  (serial: int, chapter_index: int chapter_index, generation: int, mode: sizes_mode, reading_size: int): $P.promise(measured, $P.Chained)

implement publisher_sizes_load (serial, chapter_index, generation, mode, reading_size) = let
  val () = _pending_put(NoSizesPending())
  val () = !_sizing_generation := generation
in
  _chapter_measure(Sizing(), mode, reading_size, serial, chapter_index, generation, NoSheets(), LinksUnknown())
end

(* ============================================================
   The sample
   ============================================================ *)

(* The index in the spine of the k-th chapter measured of total chapters *)
fn _sampled (k: int, total: int): int =
  if total <= SAMPLE_MAX then k else (k * total) / SAMPLE_MAX

(* The chapters from the k-th of the sample on, then the answer *)
fun _measure_from {count:nat | count <= SAMPLE_MAX}{k:nat | k <= SAMPLE_MAX} .<SAMPLE_MAX - k>.
  (serial: int, total: int, count: int count, k: int k, generation: int): $P.promise(measured, $P.Chained) =
  if k >= count then let
    val () = (if generation = !_generation then let
        val ~TallyCell(tally) = _tally_take()
        val () = (if tally_chars(tally) > 0 then !_dominant := tally_dominant(tally) else !_dominant := 0)
      in _tally_put(TallyCell(tally)) end
      else ())
  in $P.ret<measured>(Measured()) end
  else let
    val index = g1ofg0(_sampled(k, total))
  in
    if index >= 0 then
      $P.and_then<measured><measured>(_chapter_measure(Measuring(), SizesNormalised(), 0, serial, index, generation, NoSheets(), LinksUnknown()), llam(_) =>
        _measure_from(serial, total, count, k + 1, generation))
    else _measure_from(serial, total, count, k + 1, generation)
  end

(* Measures the open book, book serial of total chapters: the dominant
   size is kept once the sample is read *)
#pub fun publisher_size_measure (serial: int, total: int): $P.promise(measured, $P.Chained)

implement publisher_size_measure (serial, total) = let
  val generation = !_generation + 1
  val () = !_generation := generation
  val () = !_dominant := 0
  val () = !_budget := SAMPLE_BYTES_MAX
  val () = _tally_put(TallyCell(tally_new()))
  val wanted = (if total < SAMPLE_MAX then total else SAMPLE_MAX): int
  val count = g1ofg0(wanted)
in
  if count >= 0 then (if count <= SAMPLE_MAX then _measure_from(serial, total, count, 0, generation) else $P.ret<measured>(Measured()))
  else $P.ret<measured>(Measured())
end

end
