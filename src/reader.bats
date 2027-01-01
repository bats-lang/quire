(* reader -- Chapter rendering, pagination, navigation *)

#target wasm begin

#include "share/atspre_staload.hats"
#use array as A
#use css as C
#use arith as AR
#use promise as P
#use result as R
#use str as S
#use xml-tree as X
#use wasm.bats-packages.dev/dom as D
#use widget as W
#use zip as Z

staload "choices.sats"
staload "epub_xml.sats"
staload "xhtml_parse.sats"
staload "language.sats"
staload "cut.sats"
staload "content_numbers.sats"
staload "text_proved.sats"
staload "book.sats"
staload "outside_chain.sats"
staload "book_tags.sats"
staload CB = "css/src/book.sats"
staload DB = "wasm.bats-packages.dev/dom/src/book.sats"
staload "pages.sats"
staload "paths.sats"
staload "overlay.sats"
staload "ui.sats"
staload "reader_act.sats"
staload "notice.sats"
staload "layer.sats"
staload "image_viewer.sats"
staload "library.sats"
staload "import.sats"
staload "toc.sats"
staload "locator.sats"
staload "titles.sats"
staload "wellformed.sats"
staload "dataurl.sats"
staload "font_obfuscation.sats"
staload "settings.sats"
staload "stats.sats"
staload "annot.sats"
staload "chapter_hrefs.sats"
staload "publisher_size.sats"
staload "css_size.sats"
staload "entity.sats"
staload "mem.sats"
staload "clock.sats"
staload "screen_controls.sats"
staload "reading_ruler.sats"
staload TM = "wasm.bats-packages.dev/bridge/src/timer.sats"
staload EV = "wasm.bats-packages.dev/bridge/src/event.sats"
staload IDB = "wasm.bats-packages.dev/bridge/src/idb.sats"
staload KV = "wasm.bats-packages.dev/bridge/src/kv.sats"
staload "storage.sats"
staload ST = "wasm.bats-packages.dev/bridge/src/stash.sats"
staload DR = "wasm.bats-packages.dev/bridge/src/dom_read.sats"
staload SC = "wasm.bats-packages.dev/bridge/src/scroll.sats"
staload BDOM = "wasm.bats-packages.dev/bridge/src/dom.sats"
staload BL = "wasm.bats-packages.dev/bridge/src/blob.sats"
staload AU = "wasm.bats-packages.dev/bridge/src/audio.sats"
staload BD = "wasm.bats-packages.dev/bridge/src/decompress.sats"
staload IE = "wasm.bats-packages.dev/bridge/src/image_error.sats"
staload MP = "wasm.bats-packages.dev/bridge/src/media_play.sats"
staload BF = "wasm.bats-packages.dev/bridge/src/file.sats"
staload SP = "wasm.bats-packages.dev/bridge/src/speech.sats"
staload MEDIA = "wasm.bats-packages.dev/bridge/src/media.sats"
staload SCR = "wasm.bats-packages.dev/bridge/src/screen.sats"
staload BAPP = "wasm.bats-packages.dev/bridge/src/app.sats"

fn _apply_diff_list(diffs: $W.diff_list): void = let
  val doc = $D.open_document($A.text_lit("bats-root"), 9)
  val () = $D.apply_list(doc, diffs)
  val () = $D.destroy(doc)
in end

fn _apply_diff(diff: $W.diff): void = let
  val doc = $D.open_document($A.text_lit("bats-root"), 9)
  val () = $D.apply(doc, diff)
  val () = $D.destroy(doc)
in end

(* ============================================================
   Pagination helpers
   ============================================================ *)

(* Stash slots: 21=current_page (0-indexed), 22=total_pages, 23=current_chapter (1-indexed), 24=total_chapters *)

(* text's bytes at buf[at, at + text_len) *)
fun _put_string {l:agz}{n:pos}{text_len:nat}{at:nat | at + text_len <= n}{i:nat | i <= text_len} .<text_len - i>.
  (buf: !$A.arr(byte, l, n), at: int at, text: string text_len, text_len: int text_len, i: int i): int(at + text_len) =
  if i >= text_len then at + text_len
  else let
    val () = $A.set<byte>(buf, at + i, $A.int2byte($AR.byte_of_char(string_get_at(text, i))))
  in _put_string(buf, at, text, text_len, i + 1) end

fn _put {l:agz}{n:pos}{text_len:nat}{at:nat | at + text_len <= n}
  (buf: !$A.arr(byte, l, n), at: int at, text: string text_len): int(at + text_len) =
  _put_string(buf, at, text, g1u2i(string1_length(text)), 0)

(* The text of buf[0, text_len); frees buf *)
fn _prefix_text {l:agz}{n:pos | n <= 1048576}{text_len:pos | text_len <= n}
  (buf: $A.arr(byte, l, n), n: int n, text_len: int text_len): $A.text(text_len) = let
  val exact = $A.alloc<byte>(text_len)
  val buf = $S.copy_arr_region(buf, 0, n, exact, text_len, text_len)
  val () = $A.free<byte>(buf)
  val text = arr_to_text(exact, text_len)
  val () = $A.free<byte>(exact)
in text end

(* id_prefix, then number's decimal digits zero-padded to at least width:
   an element id that stays distinct for every number *)
fn _number_id {prefix_len:pos | prefix_len <= 3}{number:nat}{width:int | width == 2 || width == 3}
  (id_prefix: string prefix_len, number: int number, width: int width): [l:agz][id_len:pos | id_len <= 16] @($A.arr(byte, l, id_len), int id_len) = let
  (* zero_count zeros at buf[at, at + zero_count) *)
  fun zeros {l:agz}{at,zero_count:nat | at + zero_count <= 16} .<zero_count>.
    (buf: !$A.arr(byte, l, 16), at: int at, zero_count: int zero_count): int(at + zero_count) =
    if zero_count = 0 then at
    else let val () = $A.set<byte>(buf, at, $A.int2byte(48)) in zeros(buf, at + 1, zero_count - 1) end
  val zero_count = (if number < 10 then width - 1 else if number < 100 then width - 2 else 0): [zero_count:nat | zero_count <= 2] int zero_count
  val buf = $A.alloc<byte>(16)
  val offset = _put(buf, 0, id_prefix)
  val offset = zeros(buf, offset, zero_count)
  val offset = $S.int_to_str(buf, offset, 16, number)
  val exact = $A.alloc<byte>(offset)
  val buf = $S.copy_arr_region(buf, 0, 16, exact, offset, offset)
  val () = $A.free<byte>(buf)
in @(exact, offset) end

(* The text of the element whose id is the literal id: buf[0, text_len), copied
   from the buffer (no text or diff is built, so nothing is allocated);
   frees buf *)
fn _set_text_of {id_len:pos | id_len < 256}{l:agz}{n:pos}{text_len:nat | text_len <= n; text_len < 65536}
  (id: string id_len, buf: $A.arr(byte, l, n), text_len: int text_len): void = let
  val id_len = g1u2i(string1_length(id))
  val id_buf = $A.alloc<byte>(id_len)
  val () = $A.write_text(id_buf, 0, $A.text_lit(id), id_len)
  val @(id_frozen, id_bytes) = $A.freeze<byte>(id_buf)
  val @(text_frozen, text_bytes) = $A.freeze<byte>(buf)
  val doc = $D.open_document($A.text_lit("bats-root"), 9)
  val () = $D.set_text(doc, id_bytes, id_len, text_bytes, 0, text_len)
  val () = $D.destroy(doc)
  val () = release_bytes(text_frozen, text_bytes)
in release_bytes(id_frozen, id_bytes) end

(* ============================================================
   Reading speed: minutes per page, learned from the pages turned on
   ============================================================ *)

(* The minutes and the pages counted: a page turned on within 3 minutes
   of the one before counts, with the minutes between them; a longer
   pause does not *)
val _speed_minutes = ref<Int>(0)
val _speed_pages = ref<Int>(0)
(* The minute of the last page turned on, or -1 *)
val _speed_last_minute = ref<Int>(~1)
(* The open book's minutes and pages read since its place was last kept *)
val _book_minutes = ref<Int>(0)
val _book_pages = ref<Int>(0)

(* Whether the speed is known: 10 pages over 2 minutes at least *)
fn _speed_known (): bool = !_speed_pages >= 10 && !_speed_minutes >= 2

(* The minutes page_count pages take, at the speed learned; -1 when it is not
   known *)
fn _minutes_for_pages (page_count: Int): Int = let
  val minutes = !_speed_minutes
  val pages = !_speed_pages
in
  if ~_speed_known() then ~1
  else if page_count <= 0 then 0
  else if pages <= 0 then ~1
  (* page_count * minutes fits an int: the minutes counted are at most 3 a page, and
     the pages at most 2000 *)
  else if page_count > 100000 then ~1
  else if minutes > 6000 then ~1
  else page_count * minutes / pages
end

fn _speed_key (): [l:agz] $A.arr(byte, l, 3) = let
  val key = $A.alloc<byte>(3)
  val () = $A.write_text(key, 0, $A.text_lit("spd"), 3)
  in key end

(* Stores the speed under "spd": the minutes and the pages, 4 bytes each *)
fn _speed_save (): void = let
  val data = $A.alloc<byte>(8)
  val () = $A.write_i32(data, 0, !_speed_minutes)
  val () = $A.write_i32(data, 4, !_speed_pages)
  val @(data_frozen, data_bytes) = $A.freeze<byte>(data)
  val @(key_frozen, key_bytes) = $A.freeze<byte>(_speed_key())
  (* ignored: a speed not stored only starts the time-left estimates
     over; never stored over one that could not be read (#174) *)
  val () = (if storage_savable(ReadingSpeedRecord()) then $P.finish<$KV.kv_stored>($KV.kv_put(key_bytes, 3, data_bytes, 8), llam(stored) => kv_stored_free(stored)) else ())
  val () = release_bytes(key_frozen, key_bytes)
in release_bytes(data_frozen, data_bytes) end

(* A page turned on: counted, and every 10 pages kept. Past 2000 pages
   both halve, so the speed follows the reader's lately *)
fn _speed_turn (): void = let
  val now = $TM.epoch_minutes()
  val last = !_speed_last_minute
  val () = !_speed_last_minute := now
in
  if last < 0 then ()
  else if now < last then ()
  else if now - last > 3 then ()
  else let
    val () = !_speed_minutes := !_speed_minutes + (now - last)
    val () = !_speed_pages := !_speed_pages + 1
    (* the reading log's day, and the open book's time, kept with its
       place (_record_position) *)
    val () = stats_add(now - last)
    val () = !_book_minutes := !_book_minutes + (now - last)
    val () = !_book_pages := !_book_pages + 1
    val () = (if !_speed_pages > 2000 then let
        val () = !_speed_minutes := !_speed_minutes / 2
      in !_speed_pages := !_speed_pages / 2 end else ())
  in if !_speed_pages - (!_speed_pages / 10) * 10 = 0 then _speed_save() else () end
end

(* How the open book is set, from its OPF (epub_xml's spine_vertical).
   Vertically, its pages go down the page (CSS columns follow the inline
   axis, which runs down), and it is always paged *)
val _vertical = ref<writing_mode>(Horizontal())

(* How the chapter shown is laid out (its itemref's rendition:layout,
   else the book's): reflowed into the reader's pages, or a fixed page,
   one spine item a page, scaled to fit the page whole (_fixed_fit) *)
val _layout = ref<rendition_layout>(Reflowable())

fn _is_fixed (): bool =
  case+ !_layout of
  | Reflowable() => false
  | PrePaginated() => true

(* How a fixed page is shown (_shape_of): alone, the spread's other
   side not shown (spreads not wanted, or a centred page, are Single; a
   page whose side is left or right with no page beside it keeps its
   side, the other blank); or beside the spine item after it or before
   it, the facing page (_facing_open), a spread of two *)
datatype spread_shape =
  | Single
  | AloneLeft
  | AloneRight
  | WithNext
  | WithPrevious

val _shape = ref<spread_shape>(Single())

(* Whether the page shown is one of a spread of two *)
fn _paired (): bool =
  case+ !_shape of
  | WithNext() => true
  | WithPrevious() => true
  | Single() => false
  | AloneLeft() => false
  | AloneRight() => false

(* The book's rendition:spread: when its fixed pages are shown two at a
   time, unless the Columns setting says *)
val _book_spread = ref<rendition_spread>(SpreadAuto())

(* Whether spreads were wanted when the page shown was laid out
   (_spreads_wanted): a layout that wants otherwise puts it in its
   spread or takes it out (_spread_in_place) *)
val _spreads_shown = ref<bool>(false)

(* How the chapter shown is set: as the book is, unless it is a fixed
   page, which is laid out as its own size, not in the reader's columns *)
fn _writing (): writing_mode =
  case+ !_layout of
  | PrePaginated() => Horizontal()
  | Reflowable() => !_vertical

fn _is_vertical (): bool =
  case+ _writing() of
  | Horizontal() => false
  | VerticalRightToLeft() => true
  | VerticalLeftToRight() => true

(* Whether the chapter is scrolled down (the Layout setting), not turned
   across in pages. Scrolled, a page is a screenful: a turn scrolls one
   down or up, and the reader's place, its anchor and the arenas' window
   count screenfuls as they count pages. A book set vertically, and a
   fixed page, are never scrolled *)
fn _scrolled (): bool =
  if _is_vertical() then false else if _is_fixed() then false
  else flow_scrolled(set_flow_get())

(* The page's height, as it was last measured *)
val _page_height = ref<int>(0)

(* The scroll top the page was last put at, scrolled: a scroll event that
   finds the page elsewhere is the reader's hand (#485) *)
val _scroll_set = ref<int>(0)

(* Whether a scroll of the reader's has come since the last scroll's rest: one that found the page elsewhere than
   _scroll_set as it came (reader_scroll_seen), cleared by the rest (reader_scrolled; keyword: reader-moved, quire#1347) *)
val _scroll_by_hand = ref<bool>(false)

(* The way the book reads, from its spine (spine_rtl): taps, keys and
   drags take the next page of a book read right to left to be on the
   left, its pages go on to the left too (unless it is set vertically,
   _page_axis), and the bottom bar follows the reading axis (_direction_apply):
   the scrubber fills from the right, the page turns change sides
   (quire#359). A choice is a datatype, not a bool (quire#192) *)
#pub datatype reading_direction = LeftToRight | RightToLeft

val _direction = ref<reading_direction>(LeftToRight())

(* Whether the book reads right to left only because its language is written so, its spine saying
   nothing: the chapters that name no direction are then set by their own text (keyword: content
   direction, #1062) *)
val _direction_inferred = ref<bool>(false)

fn _is_rtl (): bool = case+ !_direction of RightToLeft() => true | LeftToRight() => false

(* The thousandth of a track a place at thousandth is drawn at: from the
   left reading left to right, from the right otherwise *)
fn _drawn_at {thousandth:nat | thousandth <= 1000} (thousandth: int thousandth): [drawn:nat | drawn <= 1000] int drawn =
  case+ !_direction of
  | LeftToRight() => thousandth
  | RightToLeft() => 1000 - thousandth

(* The way the pages of the chapter go on: across to the right, across
   to the left (a book read right to left), or down (scrolled, or a book
   set vertically, whose columns stack down the page) *)
datatype page_axis = Across | AcrossBack | Down

fn _page_axis (): page_axis =
  if _is_vertical() then Down
  else if _scrolled() then Down
  else if _is_rtl() then AcrossBack
  else Across

(* How far a turn scrolls: scrolled, the page's height, which is the
   reading area (its margins keep it clear of the status bar above and
   the footer below, style.bats, #296), less one line of the text, so a
   line the area's foot cuts is whole at the next screen's head; set
   vertically, the page's height, which is one column and its gap (the
   paddings, style.bats) *)
fn _step (): [step:pos] int step = let
  val height = g1ofg0(!_page_height)
in
  if _is_vertical() then (if height > 0 then height else 1)
  else let
    (* the text's line: its size times its spacing (in tenths), rounded up *)
    val line = (set_size_get() * set_lh_get() + 9) / 10
    val step = height - line
  in if step > 0 then step else 1 end
end

(* A content node of the chapter, and how far below the
   page's top it is when the chapter is scrolled to its top: where it is
   now says how far the chapter is scrolled, which the page does not
   tell *)
val _probe = ref<Int>(~1)
val _probe_offset = ref<Int>(0)

(* The minutes, as "<1 min", "12 min" or "3 h 20 min", at buf[at, end_at) *)
fn _put_duration {l:agz}{n:pos}{at:nat | at + 30 <= n}
  (buf: !$A.arr(byte, l, n), at: int at, n: int n, minutes: Int): [end_at:nat | end_at <= at + 30] int end_at =
  if minutes < 1 then _put(buf, at, "<1 min")
  else if minutes < 60 then let
    val offset = $S.int_to_str(buf, at, n, minutes)
  in _put(buf, offset, " min") end
  else let
    val offset = $S.int_to_str(buf, at, n, minutes / 60)
    val offset = _put(buf, offset, " h ")
    val offset = $S.int_to_str(buf, offset, n, minutes - (minutes / 60) * 60)
  in _put(buf, offset, " min") end

(* Where a page is in the book, by the chapters' sizes, in thousandths *)

fn _clamp1000 (value: Int): [clamped:nat | clamped <= 1000] int clamped =
  if value <= 0 then 0 else if value >= 1000 then 1000 else value

(* The thousandth of the book at a size position, of its total *)
fn _thousandth (position: Int, total: Int): [thousandth:nat | thousandth <= 1000] int thousandth =
  locator_thousandth(position, total)

(* The size position of a thousandth of total *)
fn _of_thousandth (thousandth: Int, total: Int): Int =
  if total < 2000000 then total * thousandth / 1000 else (total / 1000) * thousandth

(* Whether slices of the chapter shown are still to be made: its pages are those of what is in the page so far *)
(* keyword: render-slice *)
val _count_pending = ref<bool>(false)

(* Whether the slices still to come of the chapter in the page were given up (its book closed, or another opened): the page keeps the part there
   is until a chapter is put in it, which the reader's first move in it asks for (_rest_again; keyword: render-slice, quire#1604) *)
val _rest_given_up = ref<bool>(false)

(* Whether the page has only a part of its chapter, so that the last page of it is neither the chapter's end nor the book's: the one question
   for the finished mark, how far the book is read, the count shown, the place kept and the next chapter's offer *)
fn _part_only (): bool = if !_count_pending then true else !_rest_given_up

(* Where a page of page_count in the chapter shown (from 0) is in the book: the chapter's start while its pages are not all
   counted, since the last page so far is not its last (keyword: render-slice, quire#1563) *)
fn _permille (chapter: Int, page: Int, page_count: Int): [thousandth:nat | thousandth <= 1000] int thousandth = let
  val @(size_before, chapter_size, book_size) = book_weights(book_serial(), chapter)
  val page_thousandth = (if page_count > 0 then page * 1000 / page_count else 0): Int
  (* the last page of the text has its end on it: 100%, whatever the
     page's start is (#426); the back matter after the text is 100% too,
     since book_weights gives it no size *)
  val last_page_of_text = (if book_size > 0 then (if chapter_size > 0 then (if size_before + chapter_size >= book_size then page + 1 >= page_count else false) else false) else false): bool
in
  if _part_only() then _thousandth(size_before, book_size)
  else if last_page_of_text then 1000
  else _thousandth(size_before + _of_thousandth(page_thousandth, chapter_size), book_size)
end

(* What the library keeps of how far into the book a place is (its
   progress_weighted): the thousandth plus one, 0 when the chapters' sizes
   are not known *)
fn _weighed_stored (chapter: Int, page: Int, page_count: Int): Int = let
  val @(_, _, book_size) = book_weights(book_serial(), chapter)
in
  if book_size <= 0 then 0 else _permille(chapter, page, page_count) + 1
end

(* The pages of the rest of the book after a chapter (chapter_index), in
   its pages (page_count of them), by the chapters' sizes; -1 when that is not
   known *)
fn _rest_pages (chapter_index: Int, page_count: Int): Int = let
  val @(size_before, chapter_size, book_size) = book_weights(book_serial(), chapter_index)
  val size_after = book_size - size_before - chapter_size
in
  if chapter_size <= 0 then ~1 else if size_after <= 0 then 0
  (* size_after * page_count / chapter_size, in two steps so it fits *)
  else if size_after / chapter_size > 10000 then ~1
  else (size_after / chapter_size) * page_count + (size_after - (size_after / chapter_size) * chapter_size) * page_count / chapter_size
end

(* The footer's readouts (the setting rd), each naming its scope. The
   times are there only once the reading speed is known. *)
fn _readout_ok (readout: readout, page: Int, page_count: Int, chapter_index: Int): bool =
  (* the chapter's pages are not all known while slices are to come: only the readouts that need no total (keyword: render-slice) *)
  if _part_only() then (case+ readout of
    | PageOfPages() => true
    | ChapterOfChapters() => true
    | PagesLeft() => false
    | TimeLeftInChapter() => false
    | TimeLeftInBook() => false)
  else
  case+ readout of
  | TimeLeftInChapter() => _speed_known()
  | TimeLeftInBook() => (if _speed_known() then _rest_pages(chapter_index, page_count) >= 0 else false)
  | PagesLeft() => true
  | PageOfPages() => true
  | ChapterOfChapters() => true

(* The readout that can always be shown: pages left, or the page's place while the chapter's pages are not all known *)
fn _readout_floor (): readout = if _part_only() then PageOfPages() else PagesLeft()

(* The readout shown: the one chosen, or pages left when it cannot be *)
fn _readout_shown (page: Int, page_count: Int, chapter_index: Int): readout = let
  val readout = set_rd_get()
in if _readout_ok(readout, page, page_count, chapter_index) then readout else _readout_floor() end

(* The readout a tap turns to from the one given, in the footer's order *)
fn _readout_next (readout: readout): readout =
  case+ readout of
  | PagesLeft() => PageOfPages()
  | PageOfPages() => ChapterOfChapters()
  | ChapterOfChapters() => TimeLeftInChapter()
  | TimeLeftInChapter() => TimeLeftInBook()
  | TimeLeftInBook() => PagesLeft()

(* The readout after the one given: the next one that can be shown *)
fn _readout_after (readout: readout, page: Int, page_count: Int, chapter_index: Int): readout = let
  val next = _readout_next(readout)
in
  if _readout_ok(next, page, page_count, chapter_index) then next
  else let
    val after_next = _readout_next(next)
  in if _readout_ok(after_next, page, page_count, chapter_index) then after_next else _readout_floor() end
end

(* " · " (5 bytes, from a no-break space, 0xC2 0xA0, since a space
   would be dropped at the start of its box, and the middle dot, 0xC2
   0xB7) at buf[at, at + 5) *)
fn _put_separator {l:agz}{n:pos}{at:nat | at + 5 <= n}
  (buf: !$A.arr(byte, l, n), at: int at): int(at + 5) = let
  val () = $A.set<byte>(buf, at, $A.int2byte(194))
  val () = $A.set<byte>(buf, at + 1, $A.int2byte(160))
  val () = $A.set<byte>(buf, at + 2, $A.int2byte(194))
  val () = $A.set<byte>(buf, at + 3, $A.int2byte(183))
in _put(buf, at + 4, " ") end

(* Measures element id: its box to the measure slots *)
fn _measure_literal {id_len:pos | id_len < 256} (id: string id_len): void = let
  val id_len = g1u2i(string1_length(id))
  val id_buf = $A.alloc<byte>(id_len)
  val () = $A.write_text(id_buf, 0, $A.text_lit(id), id_len)
  val @(id_frozen, id_bytes) = $A.freeze<byte>(id_buf)
  val _ = $DR.measure(id_bytes, id_len)
in release_bytes(id_frozen, id_bytes) end

(* Whether a screen shows two columns, a spread: the probe the
   typography's style shows then (settings.bats, _put_cols) *)
fn _spread (): bool =
  (* set vertically, a screen is always one page; a fixed page's shows
     two when it is one of a spread of two *)
  if _is_vertical() then false
  else if _is_fixed() then _paired()
  else let
    val () = _measure_literal("spread-probe")
  in $DR.get_measure_w() > 0 end

(* "13 of 75 in chapter", for a page (from 0) of page_count, at buf[at, end_at); for a
   spread, both of its pages: "25–26 of 150 in chapter"; for a fixed
   page, which is a spine item, the spine item of the book's: "5 of 24 in
   book" *)
fn _put_page_of {l:agz}{at:nat | at + 55 <= 96}
  (buf: !$A.arr(byte, l, 96), at: int at, page: Int, page_count: Int): [end_at:nat | end_at <= at + 55] int end_at =
  if _is_fixed() then (case+ reading_get() of
    | @(_, _, chapter, chapter_count) => let
        (* a spread's two spine items, the first in the spine first *)
        val first = (case+ !_shape of
          | WithPrevious() => chapter - 1
          | WithNext() => chapter
          | Single() => chapter
          | AloneLeft() => chapter
          | AloneRight() => chapter): Int
        val offset = $S.int_to_str(buf, at, 96, first)
        val offset = (if _paired() then let
            (* an en dash *)
            val offset = _put(buf, offset, "\xE2\x80\x93")
          in $S.int_to_str(buf, offset, 96, first + 1) end
          else offset): [offset:nat | offset <= at + 25] int offset
        val offset = _put(buf, offset, " of ")
        val offset = $S.int_to_str(buf, offset, 96, chapter_count)
      in _put(buf, offset, " in book") end)
  else if _part_only() then let
    (* the total is not known yet: the place alone, "3 in chapter" (keyword: render-slice) *)
    val offset = $S.int_to_str(buf, at, 96, (if _spread() then 2 * page + 1 else page + 1): Int)
  in _put(buf, offset, " in chapter") end
  else if _spread() then let
    val offset = $S.int_to_str(buf, at, 96, 2 * page + 1)
    (* an en dash *)
    val offset = _put(buf, offset, "\xE2\x80\x93")
    val offset = $S.int_to_str(buf, offset, 96, 2 * page + 2)
    val offset = _put(buf, offset, " of ")
    val offset = $S.int_to_str(buf, offset, 96, 2 * page_count)
  in _put(buf, offset, " in chapter") end
  else let
    val offset = $S.int_to_str(buf, at, 96, page + 1)
    val offset = _put(buf, offset, " of ")
    val offset = $S.int_to_str(buf, offset, 96, page_count)
  in _put(buf, offset, " in chapter") end

(* "34% of chapter", for a page (from 0) of page_count, at buf[at, end_at): scrolled,
   where the screenful shown is in the chapter *)
fn _put_chapter_percent {l:agz}{at:nat | at + 40 <= 96}
  (buf: !$A.arr(byte, l, 96), at: int at, page: Int, page_count: Int): [end_at:nat | end_at <= at + 26] int end_at =
  (* the chapter's length is not known yet: no percentage (keyword: render-slice) *)
  if _part_only() then _put(buf, at, "opening chapter") else let
  val percent = (if page_count <= 1 then 100 else if page <= 0 then 0 else if page >= page_count - 1 then 100 else page * 100 / (page_count - 1)): Int
  val offset = $S.int_to_str(buf, at, 96, percent)
in _put(buf, offset, "% of chapter") end

(* The readout given, for a page of page_count in a chapter (from 1; 0 when none is
   known) of chapter_count, at buf[at, end_at) *)
fn _put_readout {l:agz}{at:nat | at + 70 <= 96}
  (buf: !$A.arr(byte, l, 96), at: int at, readout: readout, page: Int, page_count: Int, chapter: Int, chapter_count: Int)
  : [end_at:nat | end_at <= at + 70] int end_at = let
  val chapter_index = (if chapter > 0 then chapter - 1 else 0): Int
  (* the screens after the one shown (the reading speed is by screens) *)
  val left = (if page_count > page + 1 then page_count - page - 1 else 0): Int
in
  (* scrolled, the chapter's pages are its screenfuls: where the one
     shown is says more than how many there are *)
  case+ readout of
  | PageOfPages() =>
    if _scrolled() then _put_chapter_percent(buf, at, page, page_count)
    else if _spread() then _put_page_of(buf, _put(buf, at, "pages "), page, page_count)
    else _put_page_of(buf, _put(buf, at, "page "), page, page_count)
  | ChapterOfChapters() => let
    (* by the contents' top-level entries; by the spine's items when
       the contents have none *)
    val @(chapter_number, chapter_total) = toc_chapter_of(chapter_index)
    val @(chapter_number, chapter_total) = (if chapter_total > 0 then @(chapter_number, chapter_total) else @(chapter, chapter_count)): @(int, int)
    val chapter_number = g1ofg0(chapter_number)
    val chapter_total = g1ofg0(chapter_total)
  in
    if chapter_number <= 0 then let
      val offset = _put(buf, at, "before chapter 1 of ")
    in $S.int_to_str(buf, offset, 96, chapter_total) end
    else let
      val offset = _put(buf, at, "chapter ")
      val offset = $S.int_to_str(buf, offset, 96, chapter_number)
      val offset = _put(buf, offset, " of ")
    in $S.int_to_str(buf, offset, 96, chapter_total) end
  end
  | TimeLeftInChapter() => let
    val offset = _put_duration(buf, at, 96, _minutes_for_pages(left))
  in _put(buf, offset, " left in chapter") end
  | TimeLeftInBook() => let
    val rest = _rest_pages(chapter_index, page_count)
    val more = (if rest > 0 then rest else 0): Int
    val offset = _put_duration(buf, at, 96, _minutes_for_pages(left + more))
  in _put(buf, offset, " left in book") end
  | PagesLeft() =>
  if _scrolled() then _put_chapter_percent(buf, at, page, page_count)
  (* a fixed page is its chapter: the pages left are the book's *)
  else if _is_fixed() then let
    val pages_left = (if chapter_count > chapter then chapter_count - chapter else 0): Int
  in
    if pages_left = 0 then _put(buf, at, "last page")
    else let
      val offset = $S.int_to_str(buf, at, 96, pages_left)
    in
      if pages_left = 1 then _put(buf, offset, " page left in book")
      else _put(buf, offset, " pages left in book")
    end
  end
  else if left = 0 then _put(buf, at, "last page in chapter")
  else let
    (* a spread's screens are two pages each *)
    val pages = (if _spread() then 2 * left else left): Int
    val offset = $S.int_to_str(buf, at, 96, pages)
  in
    if pages = 1 then _put(buf, offset, " page left in chapter")
    else _put(buf, offset, " pages left in chapter")
  end
end

(* The percentage of a thousandth at buf[at, end_at): "<1" rather than "0"
   once reading has begun *)
fn _put_percent {l:agz}{n:pos}{at:nat | at <= 5; at + 11 <= n}{thousandth:nat | thousandth <= 1000}
  (buf: !$A.arr(byte, l, n), at: int at, n: int n, thousandth: int thousandth, begun: bool): [end_at:nat | end_at <= at + 11] int end_at =
  if thousandth >= 10 then $S.int_to_str(buf, at, n, thousandth / 10)
  else if begun then _put(buf, at, "<1")
  else _put(buf, at, "0")

(* How far into the book, in the one wording the footer, the scrubber's
   label and its tip all use (#383): "32% of book", never "<1" before
   reading has begun *)
fn _put_book_percent {l:agz}{n:pos}{at:nat | at <= 5; at + 20 <= n}{thousandth:nat | thousandth <= 1000}
  (buf: !$A.arr(byte, l, n), at: int at, n: int n, thousandth: int thousandth, begun: bool): [end_at:nat | end_at <= at + 20] int end_at = let
  val offset = _put_percent(buf, at, n, thousandth, begun)
in _put(buf, offset, "% of book") end

(* The running footer, shown while the bars are hidden, on one line: the
   chapter's title in footer-title; in footer-readout the readout, which a tap on it turns
   to the next; and in footer-book how far into the book the page is,
   never "0%" once reading has begun:
   "Title · 8 pages left in chapter · 32% of book" *)
fn _show_footer {current_page,total,chapter,chapter_count:nat} (current_page: int current_page, total: int total, chapter: int chapter, chapter_count: int chapter_count): void = let
  val () = (if chapter > 0 then toc_title_in("footer-title", chapter - 1) else ())
  val chapter_index = (if chapter > 0 then chapter - 1 else 0): Int
  val buf = $A.alloc<byte>(96)
  val offset = _put_separator(buf, 0)
  val offset = _put_readout(buf, offset, _readout_shown(current_page, total, chapter_index), current_page, total, chapter, chapter_count)
  val () = _set_text_of("footer-readout", buf, offset)
  val thousandth = _permille(chapter_index, current_page, total)
  (* " · ", the percentage (at most 11) and "% of book" *)
  val buf = $A.alloc<byte>(32)
  val offset = _put_separator(buf, 0)
  val offset = _put_book_percent(buf, offset, 32, thousandth, chapter_index > 0 || current_page > 0)
in _set_text_of("footer-book", buf, offset) end

(* The page indicator: the chapter's title (its contents entry's label,
   else "Chapter" and its number) in indicator-title, then " · page " in indicator-label and
   "M of T in chapter" in indicator-pages, which always shows in full while a long
   title is cut *)
(* The indicator's place at buf[0, end_at): "12 of 75 in chapter", or
   scrolled, "34% of chapter" *)
fn _put_place {l:agz} (buf: !$A.arr(byte, l, 96), page: Int, page_count: Int): [end_at:nat | end_at <= 55] int end_at =
  if _scrolled() then _put_chapter_percent(buf, 0, page, page_count) else _put_page_of(buf, 0, page, page_count)

fn _show_indicator {current_page,total,chapter,chapter_count:nat} (current_page: int current_page, total: int total, chapter: int chapter, chapter_count: int chapter_count): void = let
  val () = (if chapter > 0 then toc_title_in("indicator-title", chapter - 1) else ())
  val () = (if _scrolled() then ui_text("indicator-label", "\xC2\xA0\xC2\xB7 ")
    else if _spread() then ui_text("indicator-label", "\xC2\xA0\xC2\xB7 pages ")
    else ui_text("indicator-label", "\xC2\xA0\xC2\xB7 page "))
  val buf = $A.alloc<byte>(96)
  val offset = _put_place(buf, current_page, total)
  val () = _set_text_of("indicator-pages", buf, offset)
  (* the chapter steps are there where there is a chapter to go to; a
     fixed-layout book's chapters are its pages, which the page turns step *)
  val stepping = ~(_is_fixed())
  val () = ui_show("chapter-previous", stepping && chapter > 1)
  val () = ui_show("chapter-next", stepping && chapter < chapter_count)
in _show_footer(current_page, total, chapter, chapter_count) end

(* A tap on the footer's readout: the next one, which is kept with the
   settings *)
#pub fn reader_readout_next (): void

implement reader_readout_next () =
  case+ reading_get() of
  | @(page, page_count, chapter, chapter_count) => let
      val chapter_index = (if chapter > 0 then chapter - 1 else 0): Int
      val () = set_rd_set(_readout_after(_readout_shown(page, page_count, chapter_index), page, page_count, chapter_index))
    in _show_footer(page, page_count, chapter, chapter_count) end

fn _update_page_indicator(): void =
  case+ reading_get() of @(page, page_count, chapter, chapter_count) => _show_indicator(page, page_count, chapter, chapter_count)

(* The page's width, as it was last measured *)
val _page_width = ref<int>(0)



(* The content node at x, y (its number), or -1 *)
fn _node_at (x: int, y: int): [node:int | node >= ~1] int node =
  case+ $DR.element_at_point(x, y) of
  | ~$R.none() => ~1
  | ~$R.some(blob) => let
      val blob_len = $BD.blob_len(blob)
    in
      if blob_len <= 0 then let val () = $BD.blob_free(blob) in ~1 end
      else if blob_len > 16 then let val () = $BD.blob_free(blob) in ~1 end
      else let
        val id_text = $A.alloc<byte>(blob_len)
        val () = $BD.blob_read(blob, 0, id_text, blob_len)
        val () = $BD.blob_free(blob)
        val @(id_frozen, id_bytes) = $A.freeze<byte>(id_text)
        val node = nid_parse(id_bytes, blob_len, 0, "c")
        val () = release_bytes(id_frozen, id_bytes)
      in node end
    end

(* The first content node down the middle of the page, from y, in steps
   of 40 px, tries more times *)
fun _node_down {tries:nat} .<tries>. (x: int, y: int, tries: int tries): [node:int | node >= ~1] int node = let
  val node = _node_at(x, y)
in if node >= 0 then node else if tries <= 0 then ~1 else _node_down(x, y + 40, tries - 1) end

(* The first of content nodes node to node + more that has an element *)
fun _first_element {node:nat}{more:nat} .<more>. (node: int node, more: int more): [node:int | node >= ~1] int node =
  if content_measure(node) then node
  else if more <= 0 then ~1
  else _first_element(node + 1, more - 1)

(* The probe: the chapter's first content node with an element (found
   by its id, not by what is on top of the page, which may be a panel),
   and its offset below the page's top, measured with the chapter
   scrolled to its top *)
fn _probe_set (): void = let
  val () = _measure_literal("page")
  val page_top = $DR.get_measure_y()
  val node = _first_element(0, 60)
in
  if node < 0 then !_probe := ~1
  else if ~content_measure(node) then !_probe := ~1
  else let
    val () = !_probe := node
  in !_probe_offset := $DR.get_measure_y() - page_top end
end

(* How far the chapter is scrolled down now: from where the probe is;
   the page's scroll for the page when there is no probe *)
fn _scroll_top (page: Int): Int = let
  val node = !_probe
in
  if node < 0 then page * _step()
  else let
    val () = _measure_literal("page")
    val page_top = $DR.get_measure_y()
    val node = (if node > 0 then node else 0): [node:nat] int node
  in
    if ~content_measure(node) then page * _step()
    else !_probe_offset - ($DR.get_measure_y() - page_top)
  end
end

(* Whether a content node starts in [low, high) across the page (down it,
   scrolled): on the page shown, when that is the page's width *)
fn _starts_in {node:nat} (node: int node, low: int, high: int): bool =
  if ~content_measure(node) then false
  else case+ _page_axis() of
  | Down() => let val y = $DR.get_measure_y() in y >= low && y < high end
  (* right to left, a node starts at its right edge *)
  | AcrossBack() => let
      val right_edge = $DR.get_measure_x() + $DR.get_measure_w()
    in right_edge > low + 1 && right_edge <= high + 1 end
  | Across() => let val x = $DR.get_measure_x() in x >= low && x < high end

(* The first of content nodes node to node + more that starts on the page, [low,
   high) across; -1 when none does *)
fun _first_start {node:nat}{more:nat} .<more>. (node: int node, more: int more, low: int, high: int): [node:int | node >= ~1] int node =
  if _starts_in(node, low, high) then node
  else if more <= 0 then ~1
  else _first_start(node + 1, more - 1, low, high)

(* A fixed page's anchor: the first element down the middle of the page
   from its first line, or, when that one began on a page before (a
   paragraph carried over), the first of the next 40 that begins on this
   one. A fixed page is one spine item with few nodes, so a hit test
   (which costs in proportion to the column fragments of the chapter
   it tests, not here) finds it *)
fn _anchor_hit (): [node:int | node >= ~1] int node = let
  val () = _measure_literal("page")
  val page_left = $DR.get_measure_x()
  val page_top = $DR.get_measure_y()
  val page_width = $DR.get_measure_w()
  val page_height = $DR.get_measure_h()
  (* the first column's middle: of a spread's two, the left one, or the
     right one in a book read right to left *)
  val x = (if _spread() then (if _is_rtl() then page_left + 3 * page_width / 4 else page_left + page_width / 4) else page_left + page_width / 2): int
  (* a reader panel's scrim and the reader's inertness would hide the
     page from the hit test: it sees through them *)
  val seen = layer_see_through()
  val node = _node_down(x, page_top + 24, 8)
  val () = layer_see_through_end(seen)
  val low = page_left - 1
  val high = page_left + page_width
in
  if node < 0 then node
  else if _starts_in(node, low, high) then node
  else let
    val first_starting = _first_start(node + 1, 40, low, high)
  in if first_starting >= 0 then first_starting else node end
end

(* Content nodes are numbered from 0 in each chapter *)
val _content_count = ref<[count:nat] int count>(0)

(* How many text parts (_tcy_parts) the chapter has made: each one's id is
   "t" and its number, apart from the content nodes' *)
val _part_count = ref<[count:nat] int count>(0)

(* The first of content nodes node to node + more that is drawn (content_measure: not-drawn); -1 when
   none is *)
fun _first_drawn {node:nat}{more:nat} .<more>. (node: int node, more: int more): [found:int | found >= ~1; found < 0 || (found >= node && found < node + more)] int found =
  if more <= 0 then ~1
  else if content_measure(node) then node
  else _first_drawn(node + 1, more - 1)

(* Whether the node measured last starts before the page [low, high):
   above it scrolled or set vertically, to the left across, and, read
   right to left, with its right edge to the right of the page *)
fn _measured_before (low: int, high: int): bool =
  case+ _page_axis() of
  | Down() => $DR.get_measure_y() < low
  | AcrossBack() => $DR.get_measure_x() + $DR.get_measure_w() > high + 1
  | Across() => $DR.get_measure_x() < low

(* How many undrawn nodes in a row the search steps over: the blank
   text between blocks and a ruby's rp take numbers and have no box, one
   or a few at a time *)
#define SEARCH_REACH 64

(* The first drawn content node of [low_node, high_node) that does not
   start before the page [low, high), or best (the node found so far,
   -1 for none) when there is none. Content nodes are numbered in
   document order and the text flows in it, so where they start grows
   with the number (down the page, across it, or back across it): a
   binary search, log2 of the nodes' count measures however many column
   fragments the chapter has, where a hit test costs in proportion to
   them (#423: 150 to 300 ms a page on a 2 MB chapter). *)
fun _first_on_or_after {low_node,high_node:nat | low_node <= high_node} .<high_node - low_node>.
  (low_node: int low_node, high_node: int high_node, low: int, high: int, best: [b:int | b >= ~1] int b): [found:int | found >= ~1] int found =
  if low_node >= high_node then (if best >= 0 then best else ~1)
  else let
    val middle = g1ofg0(low_node + (high_node - low_node) / 2)
  in
    if middle < low_node then (if best >= 0 then best else ~1)
    else if middle >= high_node then (if best >= 0 then best else ~1)
    else let
      val reach = g1ofg0((if high_node - middle < SEARCH_REACH then high_node - middle else SEARCH_REACH): Int)
    in
      if reach <= 0 then (if best >= 0 then best else ~1)
      else let
      val drawn = _first_drawn(middle, reach)
    in
      if drawn < 0 then
        (* none to measure in the stretch: it counts as before the page *)
        (if middle + reach > high_node then (if best >= 0 then best else ~1)
         else _first_on_or_after(middle + reach, high_node, low, high, best))
      else if drawn >= high_node then (if best >= 0 then best else ~1)
      else if _measured_before(low, high) then _first_on_or_after(drawn + 1, high_node, low, high, best)
      else _first_on_or_after(low_node, middle, low, high, drawn)
    end
    end
  end

(* The last drawn content node before node, within SEARCH_REACH of it;
   -1 when there is none *)
fun _last_drawn_before {node:nat}{more:nat} .<more>. (node: int node, more: int more): [found:int | found >= ~1] int found =
  if node <= 0 then ~1
  else if more <= 0 then ~1
  else if content_measure(node - 1) then node - 1
  else _last_drawn_before(node - 1, more - 1)

(* The content node the page shown starts with (its number), or -1: the
   first one that starts on the page, found without a hit test (a reader
   panel's scrim cannot hide it either); when none does (the page is
   wholly inside a node carried over), the last that began before it, so
   that the place it names is a page back and no further than that
   node. *)
fn _anchor_now (): [node:int | node >= ~1] int node =
  if _is_fixed() then _anchor_hit()
  else let
    val () = _measure_literal("page")
    val page_left = $DR.get_measure_x()
    val page_top = $DR.get_measure_y()
    val page_width = $DR.get_measure_w()
    val page_height = $DR.get_measure_h()
    val down = (case+ _page_axis() of Down() => true | Across() => false | AcrossBack() => false): bool
    val low = (if down then page_top - 1 else page_left - 1): int
    val high = (if down then page_top + page_height else page_left + page_width): int
    (* the nodes held back start on no page yet (keyword: rest-held) *)
    val held = content_held_from()
    val count = (if held < 0 then !_content_count else if held < !_content_count then held else !_content_count): [count:nat] int count
    val first = _first_on_or_after(0, count, low, high, ~1)
  in
    if first >= 0 then
      (* it must start on the page, not past it: a page with nothing
         starting on it has the first of the next page *)
      (if _starts_in(first, low, high) then first else _last_drawn_before(first, SEARCH_REACH))
    else _last_drawn_before(count, SEARCH_REACH)
  end

(* The content node that marks the place of the page shown: node, the
   one it starts with (_anchor_now), when one starts on it; else -1, and
   the page itself is the place: a page wholly inside a paragraph carried
   over (a chapter's last page, often) would be named by the page that
   paragraph starts on, a page before (#302) *)
fn _place_of {node:int | node >= ~1} (node: int node): [node:int | node >= ~1] int node =
  if node < 0 then node
  else let
    val () = _measure_literal("page")
    val page_left = $DR.get_measure_x()
    val page_top = $DR.get_measure_y()
    val page_width = $DR.get_measure_w()
    val page_height = $DR.get_measure_h()
    val down = (case+ _page_axis() of Down() => true | Across() => false | AcrossBack() => false): bool
    val low = (if down then page_top - 1 else page_left - 1): int
    val high = (if down then page_top + page_height else page_left + page_width): int
  in if _starts_in(node, low, high) then node else ~1 end

fn _place_anchor (): [node:int | node >= ~1] int node = _place_of(_anchor_now())

(* Scrolled, the screenful of page_count shown with the chapter scrolled down by
   top: the nearest whole step, and the last at the bottom, where the
   browser stops a scroll short of a whole step. A place kept, a hand
   scroll and a node's screen are all counted this way *)
fn _screen_at {page_count:pos} (top: Int, bottom: Int, page_count: int page_count): [screen:nat | screen < page_count] int screen = let
  val step = _step()
  val screen = (if top >= bottom - 2 then page_count - 1 else if top > 0 then (top + step / 2) / step else 0): Int
in if screen <= 0 then 0 else if screen >= page_count then page_count - 1 else screen end

(* Scrolled, how far down the chapter a content node starts (the page
   shown now is current), and how far the chapter can be scrolled: ~1 for
   the first when the node is not in the chapter *)
fn _node_down_by {node:int} (node: int node, current: Int): @(Int, Int) =
  if node < 0 then @(~1, 0)
  else if ~content_measure(node) then @(~1, 0)
  else let
    val node_top = $DR.get_measure_y()
    val () = _measure_literal("page")
    val page_top = $DR.get_measure_y()
    (* the page's height as it is now, which its screens are counted by *)
    val () = !_page_height := $DR.get_measure_h()
    val bottom = $DR.get_measure_scroll_h() - $DR.get_measure_h()
    val offset = _scroll_top(current) + (node_top - page_top)
  in @((if offset > 0 then offset else 0), bottom) end

(* The page of the chapter's page_count a content node is on: none when it is not in the chapter, or not yet (keyword: rest-held) *)
datavtype node_page (page_count:int) =
  | {page:nat | page < page_count} NodeOnPage(page_count) of int page
  | NodeOnNone(page_count)

(* The page, of the chapter's page_count, that a content node is on (the page
   shown now is current) *)
fn _page_of_node {page_count:pos}{current:nat | current < page_count}{node:nat} (node: int node, page_count: int page_count, current: int current): node_page(page_count) =
  if _scrolled() then let
    val @(offset, bottom) = _node_down_by(node, current)
  in if offset < 0 then NodeOnNone() else NodeOnPage(_screen_at(offset, bottom, page_count)) end
  (* set vertically, the page it starts on, whole pages down *)
  else if _is_vertical() then let
    val @(offset, _) = _node_down_by(node, current)
  in
    if offset < 0 then NodeOnNone()
    else let
      val page = offset / _step()
    in if page < 0 then NodeOnPage(0) else if page >= page_count then NodeOnPage(page_count - 1) else NodeOnPage(page) end
  end
  else if ~content_measure(node) then NodeOnNone()
  else let
    val node_left = $DR.get_measure_x()
    val node_right = node_left + $DR.get_measure_w()
    val () = _measure_literal("page")
    val page_left = $DR.get_measure_x()
    val page_width = $DR.get_measure_w()
  in
    if page_width <= 0 then NodeOnPage(current)
    else let
      (* within a pixel or two of the page's edge is on it, as _anchor_now
         takes a node there (columns can fall between pixels); right to
         left, the pages go on to the left, and a node starts at its
         right edge *)
      val distance = (case+ _page_axis() of
        | AcrossBack() => page_left + page_width - node_right + 2
        | Across() => node_left - page_left + 2
        | Down() => node_left - page_left + 2): Int
      (* whole pages from the one shown, rounded down *)
      val pages_away = (if distance >= 0 then distance / page_width else ~((page_width - 1 - distance) / page_width)): Int
      val page = current + pages_away
    in if page < 0 then NodeOnPage(0) else if page >= page_count then NodeOnPage(page_count - 1) else NodeOnPage(page) end
  end

(* The content node at the top of the page last shown: what a new
   layout (another size or type, measured after it changed) keeps in
   view *)
val _anchor_last = ref<Int>(~1)

(* The node the reader's place is kept by, or -1: the node a jump took
   them to, or the one a new layout (another size or type, a font
   arriving) kept in view. A layout made again keeps that node, not the
   one at the top of the page it then shows, which can begin before it:
   each layout would move the place back a paragraph, and the text the
   reader was at would leave the page (quire#305). It goes as the reader
   moves: any page shown but by a jump or a layout *)
val _anchor_kept = ref<Int>(~1)

(* The chapter's pages across, its scroll width over its width: a
   spread's last screen can hold one column, half a screen, so its
   screens are counted up, past a few pixels of rounding *)
fn _count_across (): [count:int] int count = let
  val page_width = $DR.get_measure_w()
  val scroll_width = $DR.get_measure_scroll_w()
in if page_width > 8 then (scroll_width + page_width - 8) / page_width else 1 end

(* The chapter's pages as it is laid out (the page just measured):
   across, its scroll width over its width; scrolled, its screenfuls;
   set vertically, its scroll height over its height (a page is a
   column and its gap, exactly the page's height), past a few pixels of
   rounding *)
fn _count_pages (): [count:int] int count =
  (* a fixed page is the page shown whole *)
  if _is_fixed() then 1
  else case+ _page_axis() of
  | Down() => let
      val height = $DR.get_measure_h()
      val scroll_height = $DR.get_measure_scroll_h()
      val extra = scroll_height - height
      val step = _step()
    in
      if height <= 0 then 1 else if extra <= 0 then 1
      else if _is_vertical() then (scroll_height + height - 3) / height
      else 1 + (extra + step - 1) / step
    end
  | Across() => _count_across()
  | AcrossBack() => _count_across()

(* Whether the page shown, of shape, is on the left of its spread *)
fn _on_left (shape: spread_shape): bool =
  case+ shape of
  | AloneLeft() => true
  | AloneRight() => false
  | Single() => true
  | WithNext() => ~(_is_rtl())
  | WithPrevious() => _is_rtl()

(* A fixed page's box, a child of the page: the page's own (page-box), or one on either side of it for the facing page of a
   spread, blank when it has no page and hidden where the shape has no side there: a page is put in a spread and taken out of
   it with its own box as it was (keyword: spread-in-place) *)
datatype box =
  | PageBox
  | FacingBefore
  | FacingAfter

fn _facing_box (): box = if _on_left(!_shape) then FacingAfter() else FacingBefore()

fn _box_id (which: box): [l:agz][id_len:pos | id_len <= 16] @($A.arr(byte, l, id_len), int id_len) =
  case+ which of
  | PageBox() => let
      val box_id = $A.alloc<byte>(8)
      val () = $A.write_text(box_id, 0, $A.text_lit("page-box"), 8)
    in @(box_id, 8) end
  | FacingBefore() => let
      val box_id = $A.alloc<byte>(13)
      val () = $A.write_text(box_id, 0, $A.text_lit("facing-before"), 13)
    in @(box_id, 13) end
  | FacingAfter() => let
      val box_id = $A.alloc<byte>(12)
      val () = $A.write_text(box_id, 0, $A.text_lit("facing-after"), 12)
    in @(box_id, 12) end

(* The size of the last fixed page shown that had one (its viewport
   meta): a fixed page without one is given it, as EPUB RS 3.3 §8.1.2
   allows. Forgotten when a book opens (_spine_build) *)
val _page_size = ref<viewport>(NoViewport())

(* The facing page's own size, its viewport meta's (or none: it then
   takes the page's) *)
val _facing_size = ref<viewport>(NoViewport())

fn _size_take (cell_ref: ref(viewport)): viewport = let
  var cell: viewport = NoViewport()
  val () = ref_exch_elt<viewport>(cell_ref, cell)
in cell end

fn _size_put (cell_ref: ref(viewport), size: viewport): void = let
  var cell: viewport = size
  val () = ref_exch_elt<viewport>(cell_ref, cell)
in viewport_free(cell) end

(* A fixed page's viewport, kept for it and the pages after it that
   have none *)
fn _page_size_keep (size: viewport): void =
  case+ size of
  | ~NoViewport() => ()
  | ~Viewport(width, height) => _size_put(_page_size, Viewport(width, height))

(* A length measured on the screen, as a fixed page's size: 1 to 10000
   CSS pixels *)
fn _box_length (length: int): [box_length:pos | box_length <= 10000] int box_length = let
  val length = g1ofg0(length)
in if length < 1 then 1 else if length > 10000 then 10000 else length end

(* How much a page of width by height is scaled to fit whole in a slot
   of slot_width by slot_height, in thousandths: the smaller of the two
   ratios, letter-boxed (as Thorium's Fit does) *)
fn _fit_zoom (slot_width: int, slot_height: int, width: int, height: int): [zoom:pos | zoom <= 10000] int zoom = let
  val across = (if width > 0 then slot_width * 1000 / width else 1000): int
  val down = (if height > 0 then slot_height * 1000 / height else 1000): int
  val smaller = (if across < down then across else down): int
  val zoom = g1ofg0(smaller)
in if zoom < 1 then 1 else if zoom > 10000 then 10000 else zoom end

(* Box which, a page of size, fitted to a slot of slot_width by
   slot_height: size (else the slot's own) scaled to fit *)
fn _fit_box (which: box, size: !viewport, slot_width: int, slot_height: int): void = let
  val @(box_id, box_id_len) = _box_id(which)
in
  case+ size of
  | Viewport(width, height) => ui_fixed_box_n(box_id, box_id_len, width, height, _fit_zoom(slot_width, slot_height, width, height))
  | NoViewport() => ui_fixed_box_n(box_id, box_id_len, _box_length(slot_width), _box_length(slot_height), 1000)
end

(* A fixed page is laid out as its own size, its viewport (else the
   last fixed page's; else the slot's), and scaled to fit the slot: the
   page, the whole reader view, the bars over it as they are over a
   reflowed page; in a spread, its half of it, the facing page (or a
   blank of the page's size) the other half, the two meeting in the
   middle with no gap (EPUB RS 3.3). The boxes are centred in the page
   (.caf.fixed); this sizes and scales them, at each layout, so a
   resize fits them again *)
fn _fixed_fit (): void =
  if ~_is_fixed() then ()
  else let
    val () = _measure_literal("page")
    val view_width = $DR.get_measure_w()
    val slot_height = $DR.get_measure_h()
    val spread = (case+ !_shape of
      | Single() => false
      | AloneLeft() => true
      | AloneRight() => true
      | WithNext() => true
      | WithPrevious() => true): bool
    val slot_width = (if spread then view_width / 2 else view_width): int
    val size = _size_take(_page_size)
    val () = _fit_box(PageBox(), size, slot_width, slot_height)
    val () = (if spread then let
        val facing = _size_take(_facing_size)
        val () = (case+ facing of
          | Viewport(_, _) => _fit_box(_facing_box(), facing, slot_width, slot_height)
          | NoViewport() => _fit_box(_facing_box(), size, slot_width, slot_height))
      in _size_put(_facing_size, facing) end
      else ())
  in _size_put(_page_size, size) end

(* ============================================================
   The page turn, animated (#246). Pages are CSS columns of one
   element, so the page being left is a copy of it (bridge's
   copy_node, in turn-sheet) laid over it in page-turn, which slides
   off the way the turn goes, its edge casting the stylesheet's shadow
   (.sheet); the page itself already shows the incoming page, under a
   shade (turn-shade, style.bats's .shade) that lightens as the turn
   completes. Where the system asks for less motion, a turn is instant
   ============================================================ *)

(* Which way the page being left slides off *)
datatype slide = SlideLeft | SlideRight | SlideUp | SlideDown

fn _slide_same (first: slide, second: slide): bool =
  case+ first of
  | SlideLeft() => (case+ second of SlideLeft() => true | SlideRight() => false | SlideUp() => false | SlideDown() => false)
  | SlideRight() => (case+ second of SlideLeft() => false | SlideRight() => true | SlideUp() => false | SlideDown() => false)
  | SlideUp() => (case+ second of SlideLeft() => false | SlideRight() => false | SlideUp() => true | SlideDown() => false)
  | SlideDown() => (case+ second of SlideLeft() => false | SlideRight() => false | SlideUp() => false | SlideDown() => true)

(* A turn on (to the next page) or back *)
datatype turn_way = TurnOn | TurnBack

(* The page being left slides off toward where the reading started:
   to the left as a book is read left to right, to the right right to
   left, and up when its pages go down; back, the other way *)
fn _slide_of (way: turn_way): slide =
  case+ _page_axis() of
  | Across() => (case+ way of TurnOn() => SlideLeft() | TurnBack() => SlideRight())
  | AcrossBack() => (case+ way of TurnOn() => SlideRight() | TurnBack() => SlideLeft())
  | Down() => (case+ way of TurnOn() => SlideUp() | TurnBack() => SlideDown())

(* What lies beneath the page being left: the incoming page, or, while
   a drag holds the chapter's first or last page, a blank one (the
   next chapter is not loaded until the turn is committed) *)
datatype beneath = BeneathPage | BeneathBlank

(* A whole turn's time, in milliseconds, eased out: Material's for a
   transition across the whole screen *)
#define TURN_MS 280

(* How long after the page last changed its kept copy is made again, in
   milliseconds: a chapter's images come in over a moment *)
#define COPY_SETTLE_MS 300

(* About one frame, in milliseconds: a turn's first frame shows it a
   frame on *)
#define FRAME_MS 16

(* The most frames one turn asks for (a metric's bound): past them, the
   turn ends where it is going *)
#define TURN_FRAMES 600

(* The shade's levels, its strongest last (style.bats's .shade.s1 to
   .s4, each proven) *)
#define SHADE_LEVELS 4

(* Which way a scroll goes *)
datatype scroll_axis = ScrollAcross | ScrollDown

(* Element id scrolled across (or down) to value *)
fn _scroll_literal {id_len:pos | id_len < 256} (id: string id_len, axis: scroll_axis, value: int): void = let
  val id_len = g1u2i(string1_length(id))
  val id_buf = $A.alloc<byte>(id_len)
  val () = $A.write_text(id_buf, 0, $A.text_lit(id), id_len)
  val @(id_frozen, id_bytes) = $A.freeze<byte>(id_buf)
  val () = (case+ axis of
    | ScrollAcross() => $SC.set_scroll_left(id_bytes, id_len, value)
    | ScrollDown() => $SC.set_scroll_top(id_bytes, id_len, value))
in release_bytes(id_frozen, id_bytes) end

(* The page scrolled to page of the chapter, as _show_page_down puts
   it: across, its pages going on to the right (or, right to left, to
   the left: a scroll below 0); down, a step each *)
fn _page_scroll (page: int): void =
  case+ _page_axis() of
  | Across() => _scroll_literal("page", ScrollAcross(), page * !_page_width)
  | AcrossBack() => _scroll_literal("page", ScrollAcross(), ~(page * !_page_width))
  | Down() => _scroll_literal("page", ScrollDown(), page * _step())

(* Whether the system asks for less motion (prefers-reduced-motion,
   which Android's Remove animations sets too): then a turn is instant,
   as WCAG 2.3.3 asks *)
fn _motion_reduced (): bool = let
  val query = $A.alloc<byte>(32)
  val () = $A.write_text(query, 0, $A.text_lit("(prefers-reduced-motion: reduce)"), 32)
  val @(query_frozen, query_bytes) = $A.freeze<byte>(query)
  val answer = $MEDIA.match_media(query_bytes, 32)
  val () = release_bytes(query_frozen, query_bytes)
in case+ answer of $MEDIA.Matches() => true | $MEDIA.NoMatch() => false end

(* The bytes of the chapter shown (its XHTML), set as it is rendered *)
val _chapter_bytes = ref<Int>(0)

(* Whether the chapter shown has a text of 64 KiB or more, cut into pieces (_text_spans): Chrome lays a chapter out whole,
   in one task, each time the page's DOM is made anew (keyword: layout-held, quire#1507) *)
val _chapter_cut = ref<bool>(false)

(* Whether the chapter is too big to slide a copy of: a turn shows its
   first frame only after the browser has prepainted the copy, which costs
   in proportion to the chapter's boxes (10,000 one-line paragraphs: 170 ms,
   and the chapter's own prepaint, a hover hit test the browser makes after
   the scroll, is 190 ms of the turn without a copy; 1 MB without a space:
   100 ms more; a 300 KB chapter of 1000 paragraphs: under 5 ms more).
   Such a chapter turns at once, as it does where the system asks for less
   motion: a first frame 100 ms or more late is not an animation, by the
   RAIL model's 100 ms to respond, and the turn is no longer than the
   reader's own key. Chosen from measurements of this machine and its
   shape, not a rule of the platform: 6000 content nodes or 600 KB sits
   between the 300 KB chapter (about 2100 nodes) and the first that is
   late (the 10,000 paragraphs, 20,000 nodes, 140 KB; the megabyte, 5
   nodes) (#423) *)
(* A chapter with a text cut into pieces is heavy too: its copy is a second layout of the whole chapter, one task made
   where no input asks for it, which every action of the reader waits behind. The rule is the cut's own, a text cut at
   all, whatever its length past 64 KiB, as #423's counts are that rule's own; what the layout takes was seen only on
   the giant text of e2e/giant-text-highlights.spec.js, about 350 KB (keyword: layout-held, quire#1507) *)
fn _chapter_heavy (): bool = !_content_count >= 6000 || !_chapter_bytes >= 614400 || !_chapter_cut

(* page-turn's classes: the way its sheet slides (its gap, beneath the
   sheet's edge, before it when it slides right or down), and a blank
   gap *)
fn _turn_class (slide: slide, under: beneath): void =
  case+ under of
  | BeneathPage() => (case+ slide of
    | SlideLeft() => ui_class("page-turn", "turn to-left")
    | SlideRight() => ui_class("page-turn", "turn to-right")
    | SlideUp() => ui_class("page-turn", "turn to-up")
    | SlideDown() => ui_class("page-turn", "turn to-down"))
  | BeneathBlank() => (case+ slide of
    | SlideLeft() => ui_class("page-turn", "turn to-left blank")
    | SlideRight() => ui_class("page-turn", "turn to-right blank")
    | SlideUp() => ui_class("page-turn", "turn to-up blank")
    | SlideDown() => ui_class("page-turn", "turn to-down blank"))

(* The shade over the incoming page at a level (0 none) *)
fn _shade_level {level:nat | level <= SHADE_LEVELS} (level: int level): void =
  case+ level of
  | 0 => ui_class("turn-shade", "shade")
  | 1 => ui_class("turn-shade", "shade s1")
  | 2 => ui_class("turn-shade", "shade s2")
  | 3 => ui_class("turn-shade", "shade s3")
  | _ => ui_class("turn-shade", "shade s4")

(* The sheet slid off by progress thousandths of the page, and the shade
   as light as that leaves it: at its strongest as the turn starts, and
   gone as it ends *)
fn _strip_at (slide: slide, progress: int): void = let
  val width = !_page_width
  val height = !_page_height
  val () = (case+ slide of
    | SlideLeft() => _scroll_literal("page-turn", ScrollAcross(), progress * width / 1000)
    | SlideRight() => _scroll_literal("page-turn", ScrollAcross(), width - progress * width / 1000)
    | SlideUp() => _scroll_literal("page-turn", ScrollDown(), progress * height / 1000)
    | SlideDown() => _scroll_literal("page-turn", ScrollDown(), height - progress * height / 1000))
in
  if progress < 250 then _shade_level(4)
  else if progress < 500 then _shade_level(3)
  else if progress < 750 then _shade_level(2)
  else if progress < 1000 then _shade_level(1)
  else _shade_level(0)
end

(* The page's own scroll at the place's page, as _page_scroll puts it *)
fn _place_scroll (): scrolled =
  case+ reading_get() of
  | @(page, _, _, _) => (case+ _page_axis() of
    | Across() => ScrolledAcross(page * !_page_width)
    | AcrossBack() => ScrolledAcross(~(page * !_page_width))
    | Down() => ScrolledDown(page * _step()))

(* Whether the sheet is over the page (a turn going on) *)
val _sheet_laid = ref<bool>(false)

(* The number of the last refresh asked for: only the last one, a
   moment after the changes stop, makes the copy again *)
val _copy_asked = ref<int>(0)

(* The copy of the page kept in the sheet, hidden but laid out, so a
   turn only scrolls it and shows it (making one, appending it and
   laying out its columns takes a large chapter's whole frame and more).
   A turn shows it only with a fresh_copy, which only _copy_ready gives,
   having made the copy again unless it is known to show the page: so
   no turn shows a copy of a chapter or a layout gone (in the moment
   before a stale copy is made again, a turn makes it then). Its state
   and its constructors are local: none yet, one that no longer shows
   what the page does (the chapter shown again, laid out again, an
   image come in), or one that does *)
local
datatype copy_state = CopyMissing | CopyStale | CopyKept

val _copy = ref<copy_state>(CopyMissing)

(* The page as it is now, copied into the sheet (turn-copy, inert, at
   the place's scroll), in one flush, in place of any copy before it *)
fn _copy_make (): void = let
  val () = ui_clear_media_stopped("turn-sheet")
  val () = ui_copy_inert("page", "turn-sheet", "turn-copy", _place_scroll())
in !_copy := CopyKept() end

(* The kept copy at the place's page *)
fn _copy_place (): void =
  case+ _place_scroll() of
  | ~ScrolledAcross(left) => _scroll_literal("turn-copy", ScrollAcross(), left)
  | ~ScrolledDown(top) => _scroll_literal("turn-copy", ScrollDown(), top)

datavtype fresh_copy_ = FreshCopy of ()
in
vtypedef fresh_copy = fresh_copy_

(* The copy showing the page as it is now: the kept copy scrolled to
   the place's page when it shows the page, else one made now *)
fn _copy_ready (): fresh_copy = let
  val () = (case+ !_copy of
    | CopyKept() => _copy_place()
    | CopyStale() => _copy_make()
    | CopyMissing() => _copy_make())
in FreshCopy() end

(* A fresh copy, shown (by _sheet_show) *)
fn _copy_shown (copy: fresh_copy): void = let
  val+ ~FreshCopy() = copy
in end

(* The page changed under the copy: it is made again a moment after the
   changes stop (images come in one by one), unless a turn is going on
   then, which makes it again once it ends (_copy_after_turn) *)
fn _copy_stale (): void = let
  val () = !_copy := CopyStale()
  val number = !_copy_asked + 1
  val () = !_copy_asked := number
in
  $P.finish<Int>($P.vow($TM.timer_set(COPY_SETTLE_MS)), llam(_) =>
    if !_copy_asked <> number then ()
    else if !_sheet_laid then ()
    (* the chapter's slices are still to come: a copy of it so far is stale at its last slice, which asks again
       (keyword: render-slice, quire#1503) *)
    else if !_count_pending then ()
    (* a chapter too big to slide a copy of (_chapter_heavy) is turned
       at once, so a copy made ahead is only a clone of its whole DOM:
       3 s of script for 30,000 nodes, in which the page does not answer.
       A drag, which does lay a copy, makes one then (_copy_ready) *)
    else if _chapter_heavy() then ()
    else (case+ !_copy of
      | CopyStale() => _copy_make()
      | CopyKept() => ()
      | CopyMissing() => ()))
end

(* A turn over: a copy that went stale under it made again a moment
   later *)
fn _copy_after_turn (): void =
  case+ !_copy of
  | CopyStale() => _copy_stale()
  | CopyKept() => ()
  | CopyMissing() => ()

(* The book closed: no copy kept, and none to be made *)
fn _copy_drop (): void = let
  val () = !_copy_asked := !_copy_asked + 1
  (* the copy's clones of the page's audio and video stop before they leave the sheet: a detached clone keeps its
     load, and the book's close revokes their URLs in this task (keyword: stop-media) *)
  val () = ui_clear_media_stopped("turn-sheet")
in !_copy := CopyMissing() end
end

(* The page being left, laid over the page: the fresh copy, at rest,
   then the shade at its strongest and page-turn shown *)
fn _sheet_show (copy: fresh_copy, slide: slide, under: beneath): void = let
  val () = !_sheet_laid := true
  val () = _copy_shown(copy)
  val () = _strip_at(slide, 0)
  val () = _shade_level(SHADE_LEVELS)
  val () = ui_show("turn-shade", true)
in _turn_class(slide, under) end

(* Nothing over the page: page-turn hidden again (laid out still, its
   copy kept), and a copy that no longer shows the page made again a
   moment later *)
fn _sheet_hide (): void = let
  val () = !_sheet_laid := false
  val () = ui_class("page-turn", "turn idle")
  val () = ui_show("turn-shade", false)
in _copy_after_turn() end

(* A sheet over the page: held by a drag (HELD), while the page beneath
   shows another page than the reader's place, or sliding off a turn
   (SLID), the page beneath being the place. Its constructors are local,
   so a sheet is laid only by _sheet_lay_held or _sheet_lay_slid, and,
   being linear, ends only where it is taken away: a sliding one by
   _sheet_lift, a held one by _sheet_put_back, which puts the page back
   at its place, or by _sheet_commit, once the place has moved to the
   page beneath. So no turn, however it ends, leaves a copy over the
   page or the page between two places *)
stadef HELD = 0
stadef SLID = 1

local
datavtype turn_sheet_(int) =
  | SheetHeld(HELD) of ()
  | SheetSlid(SLID) of ()
in
stadef turn_sheet = turn_sheet_

(* A turn's sheet: the page being left, over the page, whose place is
   about to move to the incoming page *)
fn _sheet_lay_slid (slide: slide): turn_sheet(SLID) = let
  val () = _sheet_show(_copy_ready(), slide, BeneathPage())
in SheetSlid() end

(* A drag's sheet: the page at its place, over the page, which then
   shows the incoming page (or a blank one), not its place, until the
   sheet is put back or the turn committed *)
fn _sheet_lay_held (slide: slide, under: beneath, incoming: int): turn_sheet(HELD) = let
  val () = _sheet_show(_copy_ready(), slide, under)
  val () = (case+ under of BeneathPage() => _page_scroll(incoming) | BeneathBlank() => ())
in SheetHeld() end

(* A turn's sheet taken away: the page shows the place *)
fn _sheet_lift (sheet: turn_sheet(SLID)): void = let
  val+ ~SheetSlid() = sheet
in _sheet_hide() end

(* A drag's sheet taken away, and the page back at its place *)
fn _sheet_put_back (sheet: turn_sheet(HELD)): void = let
  val+ ~SheetHeld() = sheet
  val () = _sheet_hide()
in case+ reading_get() of @(page, _, _, _) => _page_scroll(page) end

(* A drag committed, the place moved to the page beneath: the sheet
   goes on sliding as a turn's *)
fn _sheet_commit (sheet: turn_sheet(HELD)): turn_sheet(SLID) = let
  val+ ~SheetHeld() = sheet
in SheetSlid() end
end

(* The turn: none; a drag holding the page (its number, the way the
   sheet slides, and how far, in thousandths of the page); a drag let go
   going back (how far it was, and when it started, once a frame says,
   else -1); a turn whose incoming page is not shown yet (a chapter
   loading); a turn sliding on (from how far, since when) *)
datavtype turn_cell =
  | TurnStill of ()
  | TurnHeld of (turn_sheet(HELD), int, slide, int)
  | TurnReturning of (turn_sheet(HELD), int, slide, int, int)
  | TurnWaiting of (turn_sheet(SLID), int, slide, int)
  | TurnSliding of (turn_sheet(SLID), int, slide, int, int)

val _turn = ref<turn_cell>(TurnStill())

(* The number of the last turn *)
val _turn_number = ref<int>(0)

fn _turn_take (): turn_cell = let
  var cell: turn_cell = TurnStill()
  val () = ref_exch_elt<turn_cell>(_turn, cell)
in cell end

(* A turn ended at once: a sheet lifted, a drag's put back *)
fn _turn_end (cell: turn_cell): void =
  case+ cell of
  | ~TurnStill() => ()
  | ~TurnHeld(sheet, _, _, _) => _sheet_put_back(sheet)
  | ~TurnReturning(sheet, _, _, _, _) => _sheet_put_back(sheet)
  | ~TurnWaiting(sheet, _, _, _) => _sheet_lift(sheet)
  | ~TurnSliding(sheet, _, _, _, _) => _sheet_lift(sheet)

(* Keeps the turn; whatever was kept (nothing, after a take) ends *)
fn _turn_put (cell: turn_cell): void = let
  var old: turn_cell = cell
  val () = ref_exch_elt<turn_cell>(_turn, old)
in _turn_end(old) end

(* Ends any turn at once, the page showing its place with nothing over
   it: a resize, a jump, the book closed *)
fn _turn_settle (): void = _turn_end(_turn_take())

(* ============================================================
   The book's edge (#860, keyword: book-edge): a turn refused on the
   book's last page (on) or first page (back) shows a bar on the edge
   the reader pushed against and says it in words (a status), for every
   way of turning, since each ends in _page_next, _page_previous or
   reader_turn_on. Shown by one mark, linear, that only _edge_clear
   consumes, held in the cell with the serial of its timeout: a timeout
   of an older serial is a no-op, so a late or repeated turn cannot
   leave it up
   ============================================================ *)

(* How long the edge stays, in milliseconds *)
#define BOOK_EDGE_MS 1500

stadef EDGE_UP = 1

local
datavtype edge_mark_(int) =
  | EdgeMarkUp(EDGE_UP) of ()
in
stadef edge_mark = edge_mark_

(* The edge pushed against, for the way the page being left would have
   slid: the page would have come in from the other side *)
fn _edge_side (slide: slide): void =
  case+ slide of
  | SlideLeft() => ui_class("book-edge", "edge edge-right")
  | SlideRight() => ui_class("book-edge", "edge edge-left")
  | SlideUp() => ui_class("book-edge", "edge edge-bottom")
  | SlideDown() => ui_class("book-edge", "edge edge-top")

(* The edge shown, and its words *)
fn _edge_lay (way: turn_way): edge_mark(EDGE_UP) = let
  val () = _edge_side(_slide_of(way))
  val () = (case+ way of
    | TurnOn() => ui_text("edge-status", "End of the book")
    | TurnBack() => ui_text("edge-status", "Start of the book"))
  val () = ui_show("book-edge", true)
  val () = ui_show("edge-status", true)
in EdgeMarkUp() end

(* The edge taken away *)
fn _edge_clear (mark: edge_mark(EDGE_UP)): void = let
  val+ ~EdgeMarkUp() = mark
  val () = ui_show("book-edge", false)
in ui_show("edge-status", false) end
end

(* The edge: none, or up (with the serial of the timeout that takes it away) *)
datavtype edge_cell =
  | EdgeNone of ()
  | EdgeUp of (edge_mark(EDGE_UP), int)

val _edge = ref<edge_cell>(EdgeNone())

(* The serial of the last edge shown *)
val _edge_serial = ref<int>(0)

fn _edge_take (): edge_cell = let
  var cell: edge_cell = EdgeNone()
  val () = ref_exch_elt<edge_cell>(_edge, cell)
in cell end

(* An edge taken away at once *)
fn _edge_end (cell: edge_cell): void =
  case+ cell of
  | ~EdgeNone() => ()
  | ~EdgeUp(mark, _) => _edge_clear(mark)

fn _edge_put (cell: edge_cell): void = let
  var old: edge_cell = cell
  val () = ref_exch_elt<edge_cell>(_edge, old)
in _edge_end(old) end

(* A timeout has run: the edge goes when it is the one it was armed for *)
fn _edge_timeout (serial: int): void =
  case+ _edge_take() of
  | ~EdgeNone() => ()
  | ~EdgeUp(mark, kept) =>
    if kept = serial then _edge_clear(mark) else _edge_put(EdgeUp(mark, kept))

(* A turn refused at the book's end (on) or start (back) *)
fn _edge_show (way: turn_way): void = let
  val serial = !_edge_serial + 1
  val () = !_edge_serial := serial
  (* the edge of an earlier refusal goes first, else its clearing would
     hide this one *)
  val () = _edge_end(_edge_take())
  val () = _edge_put(EdgeUp(_edge_lay(way), serial))
in
  (* a timer's status carries nothing *)
  $P.finish<Int>($P.vow($TM.timer_set(BOOK_EDGE_MS)), llam(_) => _edge_timeout(serial))
end

(* Eased out (a cubic): how far a turn is, in thousandths, when its
   time is so many thousandths gone *)
fn _eased (time: int): int =
  if time >= 1000 then 1000
  else if time <= 0 then 0
  else let val left = 1000 - time in 1000 - left * left / 1000 * left / 1000 end

(* A frame of turn number at time: a sliding sheet slid on, a returning
   one back; each ends when its time is up. A frame of a turn that is
   no longer the one kept does nothing *)
fun _turn_frame {rounds:nat} .<rounds>. (number: int, time: int, rounds: int rounds): void =
  case+ _turn_take() of
  | ~TurnSliding(sheet, kept, slide, from, start) =>
    if kept <> number then _turn_put(TurnSliding(sheet, kept, slide, from, start))
    else let
      val start = (if start >= 0 then start else time - FRAME_MS): int
      val length = TURN_MS * (1000 - from) / 1000
      val elapsed = time - start
    in
      if rounds <= 0 then _sheet_lift(sheet)
      else if length <= 0 then _sheet_lift(sheet)
      else if elapsed >= length then _sheet_lift(sheet)
      else let
        val () = _strip_at(slide, from + (1000 - from) * _eased(elapsed * 1000 / length) / 1000)
        val () = _turn_put(TurnSliding(sheet, kept, slide, from, start))
      in $P.finish<Int>($TM.animation_frame(), llam(next) => _turn_frame(number, next, rounds - 1)) end
    end
  | ~TurnReturning(sheet, kept, slide, from, start) =>
    if kept <> number then _turn_put(TurnReturning(sheet, kept, slide, from, start))
    else let
      val start = (if start >= 0 then start else time - FRAME_MS): int
      val length = TURN_MS * from / 1000
      val elapsed = time - start
    in
      if rounds <= 0 then _sheet_put_back(sheet)
      else if length <= 0 then _sheet_put_back(sheet)
      else if elapsed >= length then _sheet_put_back(sheet)
      else let
        val () = _strip_at(slide, from - from * _eased(elapsed * 1000 / length) / 1000)
        val () = _turn_put(TurnReturning(sheet, kept, slide, from, start))
      in $P.finish<Int>($TM.animation_frame(), llam(next) => _turn_frame(number, next, rounds - 1)) end
    end
  | other => _turn_put(other)

(* Turn number's frames, from the next *)
fn _turn_frames (number: int): void =
  $P.finish<Int>($TM.animation_frame(), llam(time) => _turn_frame(number, time, TURN_FRAMES))

(* A turn laid: the page being left over the page, waiting for the
   incoming page; its number (0, with nothing laid, where the system
   asks for less motion) *)
fn _turn_lay (slide: slide): int =
  if _motion_reduced() then 0
  else if _chapter_heavy() then 0
  else if !_page_width <= 0 then 0
  else let
    val number = !_turn_number + 1
    val () = !_turn_number := number
    val () = _turn_put(TurnWaiting(_sheet_lay_slid(slide), number, slide, 0))
  in number end

(* A turn starts, from the page shown: any turn before it ends at once,
   except a drag held the same way, which this turn commits, going on
   from where the finger let go. Its number, for _turn_go *)
fn _turn_begin (way: turn_way): int = let
  val slide = _slide_of(way)
in
  case+ _turn_take() of
  | ~TurnHeld(sheet, number, held_slide, progress) =>
    if _slide_same(held_slide, slide) then let
      val () = _turn_put(TurnWaiting(_sheet_commit(sheet), number, slide, progress))
    in number end
    else let val () = _sheet_put_back(sheet) in _turn_lay(slide) end
  | other => let val () = _turn_end(other) in _turn_lay(slide) end
end

(* Turn number's incoming page is shown: its sheet slides off (at once,
   where the system asks for less motion) *)
fn _turn_go (number: int): void =
  case+ _turn_take() of
  | ~TurnWaiting(sheet, kept, slide, progress) =>
    if kept <> number then _turn_put(TurnWaiting(sheet, kept, slide, progress))
    else if _motion_reduced() then _sheet_lift(sheet)
    else let
      val () = _turn_class(slide, BeneathPage())
      val () = _turn_put(TurnSliding(sheet, number, slide, progress, ~1))
    in _turn_frames(number) end
  | other => _turn_put(other)

(* Turn number's incoming page could not be shown: its sheet is taken
   away, the page staying where it was *)
fn _turn_lift (number: int): void =
  case+ _turn_take() of
  | ~TurnWaiting(sheet, kept, slide, progress) =>
    if kept <> number then _turn_put(TurnWaiting(sheet, kept, slide, progress))
    else _sheet_lift(sheet)
  | other => _turn_put(other)

(* A drag let go without a turn: the page being left goes back over
   the page *)
fn _turn_return (): void =
  case+ _turn_take() of
  | ~TurnHeld(sheet, number, slide, progress) =>
    if _motion_reduced() then _sheet_put_back(sheet)
    else let
      val () = _turn_put(TurnReturning(sheet, number, slide, progress, ~1))
    in _turn_frames(number) end
  | other => _turn_put(other)

(* A drag across starts holding the page, the sheet slid progress
   thousandths of the page: beneath it the page it would turn to, else a
   blank one *)
fn _turn_hold_new (slide: slide, progress: int): void =
  case+ reading_get() of
  | @(page, page_count, _, _) => let
      val on = (case+ _page_axis() of
        | Across() => _slide_same(slide, SlideLeft())
        | AcrossBack() => _slide_same(slide, SlideRight())
        | Down() => _slide_same(slide, SlideUp())): bool
      val incoming = (if on then page + 1 else page - 1): int
      val under = (if incoming < 0 then BeneathBlank() else if incoming >= page_count then BeneathBlank() else BeneathPage()): beneath
      val number = !_turn_number + 1
      val () = !_turn_number := number
      val sheet = _sheet_lay_held(slide, under, incoming)
      val () = _strip_at(slide, progress)
    in _turn_put(TurnHeld(sheet, number, slide, progress)) end

(* A drag across, shift px to the right of where it started: the page
   being left follows the finger, the way it went, over the page it
   would turn to *)
fn _turn_hold (shift: int): void = let
  val width = !_page_width
in
  if width <= 0 then ()
  else let
    val slide = (if shift < 0 then SlideLeft() else SlideRight()): slide
    val distance = (if shift < 0 then ~shift else shift): int
    val progress = (if distance * 1000 / width < 1000 then distance * 1000 / width else 999): int
  in
    case+ _turn_take() of
    | ~TurnHeld(sheet, number, held_slide, _) =>
      if shift = 0 then let
        val () = _strip_at(held_slide, 0)
      in _turn_put(TurnHeld(sheet, number, held_slide, 0)) end
      else if _slide_same(held_slide, slide) then let
        val () = _strip_at(slide, progress)
      in _turn_put(TurnHeld(sheet, number, slide, progress)) end
      else let
        (* turned the other way: the other page beneath *)
        val () = _sheet_put_back(sheet)
      in _turn_hold_new(slide, progress) end
    | other =>
      if shift = 0 then _turn_put(other)
      else let val () = _turn_end(other) in _turn_hold_new(slide, progress) end
  end
end

(* How many times the open chapter's pages were counted whole (every _measure_pagination), shown as the reader's
   data-counted: a test reads it to see what ran before a page was shown (quire#1450) *)
val _counted = ref<Nat>(0)

fn _counted_show (): void = let
  (* a count of the slices so far (a chapter still being made) is no whole count *)
  val () = (if !_count_pending then () else !_counted := !_counted + 1)
  val buf = $A.alloc<byte>(16)
  val offset = $S.int_to_str(buf, 0, 16, !_counted)
in ui_attr_buf("reader", ACounted, buf, offset) end

fn _measure_pagination(): void = let
  val () = _counted_show()
  val () = _fixed_fit()
  val page_id = $A.alloc<byte>(4)
  val () = $A.write_text(page_id, 0, $A.text_lit("page"), 4)
  val @(page_id_frozen, page_id_bytes) = $A.freeze<byte>(page_id)
  (* back to the first page, which the reading position now names *)
  (* both ways: a switch between pages and scrolled leaves the other *)
  val () = $SC.set_scroll_top(page_id_bytes, 4, 0)
  val () = $SC.set_scroll_left(page_id_bytes, 4, 0)
  val _ = $DR.measure(page_id_bytes, 4)
  val () = release_bytes(page_id_frozen, page_id_bytes)
  (* The page's widths, checked here: the chapter has scroll width /
     width pages, and at least one *)
  val page_width = $DR.get_measure_w()
  val () = !_page_width := page_width
  val () = !_page_height := $DR.get_measure_h()
  val total = _count_pages()
  val page_count = (if total > 1 then total else 1): [page_count:pos] int page_count
  (* paged, the scroll is the page's own: no probe *)
  val () = (if _scrolled() then _probe_set() else !_probe := ~1)
  val () = (case+ reading_get() of
    | @(_, _, chapter, chapter_count) => reading_set(@(0, page_count, chapter, chapter_count)))
  val () = window_show(0, page_count)
  (* laid out anew (a chapter shown, a resize, the typography): the
     copy kept for turns is made again *)
  val () = _copy_stale()
in _update_page_indicator() end


(* Counts chapter loads: the last one asked for is the one that may take the page *)
val _load_generation = ref<int>(0)

(* The load whose chapter is in the page: a load asked for since takes the page only once its own text is read, and until then the files of the
   page's elements still being read are awaited (_node_awaited; keyword: late-file, quire#1548) *)
val _shown_generation = ref<int>(0)

(* Whether the chapter that load generation put in the page is still in it, whatever loads began since: one may show nothing, so its style sheets
   and fonts are read on until another chapter takes the page (keyword: late-file, quire#1601) *)
fn _load_in_page (generation: int): bool = !_shown_generation = generation

(* Where a load stands when one of its waits ends (its book's parts, sizes, text, sheets, facing page): the latest one asked for; overtaken by a
   later one, its own chapter still in the page; or overtaken with nothing of it in the page. Asked after every wait of a load, before it touches
   anything (keyword: load-superseded, quire#1538) *)
datatype load_standing = LoadLatest | LoadInPage | LoadOvertaken

fn _load_standing (generation: int): load_standing =
  if generation = !_load_generation then LoadLatest()
  else if generation = !_shown_generation then LoadInPage()
  else LoadOvertaken()

(* The places asked for, counted: a book opened or left, and each place of the book in hand gone to (_place_ask). An opening goes to its place once
   its waits end, unless one was asked for since. A chapter laid out anew loads too, but asks for no place (keyword: load-superseded, quire#1541) *)
val _place_asked = ref<int>(0)

(* The book whose chapter was last put in the page (book_serial); 0 before any *)
val _page_serial = ref<int>(0)

(* The book whose contents, annotations, search's hits and places jumped from are kept (book_serial): reader_book_in_hand lets go of those of the
   one before; 0 before any *)
val _kept_serial = ref<int>(0)

(* own_place says that a place asked for is one of the book in hand. Its constructor is seen only here, so _place_if_of, which compares the two
   books, is all that makes one: elsewhere it does not compile. A chapter is loaded only with one, so neither does a way to load one that does not
   ask. The page turned within the chapter in it (_show_page, _show_target, _show_kept) takes none: a move of the reader's asked first
   (_reader_moved), and a layout, the end of a load and the sentence read aloud ask for no place (keyword: load-superseded, quire#1541) *)
local
datatype place_in_hand = PlaceInHand of ()
in

typedef own_place = place_in_hand

datavtype place_answer =
  | OwnPlace of own_place
  | OtherBook of ()

(* Whether what is of book serial is of the book in hand *)
fn _place_if_of (serial: int): place_answer =
  if serial = book_serial() then OwnPlace(PlaceInHand()) else OtherBook()

end

(* The page is of the book in hand: until an opened book's first chapter is put in it, it is the book's before it *)
fn _place_of_page (): place_answer = _place_if_of(!_page_serial)

fn _page_of_book (): bool = case+ _place_of_page() of ~OwnPlace(_) => true | ~OtherBook() => false

(* What is kept is of the book in hand, once that is said to be (reader_book_in_hand) *)
fn _place_of_kept (): place_answer = _place_if_of(!_kept_serial)

(* What a place asked for is taken from: the page shown (its links, notes, pages, and the scrubber, which counts from it), or what is kept of the
   book in hand (its contents and print pages, its annotations, its search's hits, the places jumped from, another device's place) *)
datatype place_from = FromPage | FromBook

(* A place is asked for: whether it is one of the book in hand, and then counted. Until an opened book's own page is there, the one shown is the
   book's before it: what is asked for from it is no place of the opened book, which goes to its own. Every move and
   jump of the reader's asks here first, and goes only when it is (keyword: load-superseded, quire#1541) *)
fn _place_ask (from: place_from): place_answer = let
  val answer = (case+ from of
    | FromPage() => _place_of_page()
    | FromBook() => _place_of_kept()): place_answer
  val () = (case+ answer of
    | OwnPlace(_) => !_place_asked := !_place_asked + 1
    | OtherBook() => ())
in answer end

(* The chapters of the book in hand, by its spine; 0 while that is not read yet. The page's own count is the book's before it until the opened book's
   first chapter is loaded (keyword: load-superseded, quire#1541) *)
fn _chapters_in_hand (): Nat =
  case+ book_chapter_get(book_serial(), 0) of
  | ~ChaptersUnknown() => 0
  | ~ChapterNone(chapter_count) => chapter_count
  | ~ChapterGot(_, _, _, _, _, _, _, _, chapter_count) => chapter_count

(* The contents of the book in hand, listed: its entries, or a row for each of its chapters; none until they are read. The one the reader is in is
   marked once the page is the book's (keyword: load-superseded, quire#1541) *)
#pub fn reader_contents_list (): void
implement reader_contents_list () = let
  val chapter = (if ~_page_of_book() then ~1
    else case+ reading_get() of @(_, _, chapter, _) => (if chapter > 0 then chapter - 1 else 0)): Int
  val () = toc_render(chapter, _chapters_in_hand())
  (* the Pages tab only for a book that lists its print pages *)
in ui_show("pages-tab", toc_pages_count() > 0) end

(* What is listed over the page of the book in hand, listed again: its annotations have been read since, or its contents, which name their chapters
   (keyword: load-superseded, quire#1541) *)
fn _lists_again (): void =
  if layer_is_open(LContents()) then let
    val () = reader_contents_list()
    val () = annot_render_bookmarks()
  in reader_annotation_places() end
  else if layer_is_open(LAnnotations()) then let val () = annot_render() in reader_annotation_places() end
  else ()

(* The search's number: a new search makes the one before it stop *)
val _search_generation = ref<int>(0)

(* The number of the pass that counts the content nodes of the chapters that hold annotations (#525), so an annotation row says
   where in the book its node is, as a search hit does. A new pass makes the one before it stop *)
val _places_generation = ref<int>(0)

(* The number of the latest script load (read aloud's): a newer load makes the one before it stop (quire#1302) *)
val _script_generation = ref<int>(0)

(* The number of the latest making of the CFI of the reader's place (quire#903, keyword: place-cfi): a place recorded since makes the one before it stop *)
val _place_cfi_generation = ref<int>(0)

(* Whose generation a stepped take watches (quire#1301, #1302, #903): the chapter loads', the search's, the places pass's, the script load's or the
   place CFI's, or the annotations' session for their CFIs before an export *)
datatype text_watch = WatchLoad | WatchSearch | WatchPlaces | WatchScript | WatchPlaceCfi | WatchAnnotCfi

fn _text_watch_current (watch: text_watch, generation: int): bool =
  case+ watch of
  | WatchLoad() => generation = !_load_generation
  | WatchSearch() => generation = !_search_generation
  | WatchPlaces() => generation = !_places_generation
  | WatchScript() => generation = !_script_generation
  | WatchPlaceCfi() => generation = !_place_cfi_generation
  | WatchAnnotCfi() => annot_session_current(generation)

(* The promises of this module that hold a text or an outside text give them back (keyword: outside-chain) *)
implement $P.dispose<text_either>(text) = text_either_free(text)
implement $P.dispose<outside_text>(text) = outside_text_free(text)
implement $P.dispose<hrefs>(found) = hrefs_free(found)

(* How many inflate blocks one step of a chapter's text takes before the load yields to the timer (quire#1080, #1300) *)
#define TEXT_STEP_BLOCKS 16

(* The most steps of one chapter's text: a stream of 256 MiB of at least 3 bits a block is under 700 million blocks, 16 a step, under 44 million
   steps; a step is at least one block, so the count ends the recursion, and a text that needs more is abandoned and answers none, which the callers read as an unreadable chapter *)
#define TEXT_STEPS_MOST 100000000

(* A step given up: its state is freed and the compressed entry given back *)
fn _chapter_text_dropped {arena_loc:addr}{kind:$Z.inflate_kind}{cs:$A.cells}{l:agz}{n:pos}
  (lent: $A.arrx_lent(l, n, arena_loc) | owner: piece_owner(n, arena_loc), step: text_step(kind, cs, l, n)): $P.promise(text_either, $P.Chained) = let
  val back = text_step_abandon(step)
  val () = piece_free(owner, $A.barr_to_arrx(lent | back))
in $P.ret<text_either>(TextEitherNone()) end

(* The inflate of a chapter's text a few blocks at a time, the timer between the steps: a load superseded since (its generation is
   no longer the last) frees the state and the compressed entry and answers none (keyword: text-step, #1300) *)
fun _chapter_text_steps {arena_loc:addr}{kind:$Z.inflate_kind}{cs:$A.cells}{l:agz}{n:pos}{fuel:nat} .<fuel>.
  (lent: $A.arrx_lent(l, n, arena_loc) | fuel: int fuel, watch: text_watch, generation: int, owner: piece_owner(n, arena_loc), step: text_step(kind, cs, l, n))
  : $P.promise(text_either, $P.Chained) =
  case+ step of
  | ~TextStepDone(back, taken) => let
      val () = piece_free(owner, $A.barr_to_arrx(lent | back))
    in $P.ret<text_either>(text_either_of_taken(taken)) end
  | other =>
    if fuel <= 0 then _chapter_text_dropped(lent | owner, other)
    else if not(_text_watch_current(watch, generation)) then _chapter_text_dropped(lent | owner, other)
    else let
      val next = text_step_next(other, TEXT_STEP_BLOCKS)
    in
      (* a timer's status carries nothing *)
      $P.and_then<Int><text_either>($P.vow($TM.timer_set(0)), llam(_) => _chapter_text_steps(lent | fuel - 1, watch, generation, owner, next))
    end

(* An entry's text, not checked against a sum, taken in steps while the watched generation is current: the search's and the places pass's
   take (quire#1301); the compressed entry is lent as a barr and given back with the owner, whatever the answer *)
fn _text_stepped {arena_loc:addr}{l:agz}{n:pos}{cs:$A.cells}
  (length: $A.CLEN(cs, n), lent: $A.arrx_lent(l, n, arena_loc) | watch: text_watch, generation: int, owner: piece_owner(n, arena_loc),
   compressed: $A.barr(l, n, cs), n: int n, method: $Z.compression): $P.promise(text_either, $P.Chained) = let
  val first = text_step_start(length | entry_method_of(method), compressed, n, false, 0, 0)
in _chapter_text_steps(lent | TEXT_STEPS_MOST, watch, generation, owner, first) end

(* ============================================================
   The CFI of the reader's place (quire#903, keyword: place-cfi): the record's group cfip holds the CFI of the place it holds, or
   none. A place recorded that is not the one the CFI kept is for clears it, and once the reader rests there (PLACE_CFI_REST_MS,
   or at once when the book closes or the app is hidden) the chapter's text is taken again and anchor_cfi makes it from the
   content node the place is kept by
   ============================================================ *)

(* How long the reader stays on a place before its CFI is made: a page turned meanwhile asks for the next one instead *)
#define PLACE_CFI_REST_MS 1500

(* The place the kept CFI is for, or is being made for: the book's key, its chapter (from 0) and its content node *)
val _place_cfi_key = ref<int>(0)
val _place_cfi_chapter = ref<Int>(~1)
val _place_cfi_anchor = ref<Int>(~1)

(* The CFI made (len bytes of buffer) kept for the book of key and the library saved, when one was made. A function of its
   own: the buffer is its universal, whose agz an if's branches keep (keyword: place-cfi) *)
fn _place_cfi_keep {buffer_loc:agz}{len:nat | len < 256} (key: int, buffer: !$A.arr(byte, buffer_loc, 255), len: int len): void =
  if len > 0 then let
    (* the book's index now, by its key: books may have been added or removed while the text was taken *)
    val () = lib_place_cfi_set(lib_index_of_key(key), buffer, len)
  in lib_save() end else ()

(* The CFI of the content node anchor of the chapter whose text has been taken (spine item index chapter), kept for the book of
   key and the library saved, when one is made *)
fn _place_cfi_of_text {l:agz}{n:pos}{cs:$A.cells}{tree_size:nat}
  (data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), nodes: !$X.xml_node_list(n, tree_size), chapter: Nat, anchor: Int, key: int, generation: int): void =
  (* a place recorded since asked for another: this one is stale (the arrays are parameters, so the branch keeps their address facts) *)
  if generation <> !_place_cfi_generation then () else let
    val buffer = $A.alloc<byte>(255)
    val len = annot_place_cfi_text(data, bytes, nodes, chapter, anchor, buffer)
    val () = _place_cfi_keep(key, buffer, len)
  in $A.free<byte>(buffer) end

(* The CFI of the place (chapter, anchor) of the book of key made from the chapter's text taken again, unless a place recorded
   since asked for another (generation) *)
fn _place_cfi_take (serial: int, key: int, chapter: Nat, anchor: Int, generation: int): void =
    if generation <> !_place_cfi_generation then ()
    else (case+ book_chapter_get(serial, chapter) of
      | ~ChaptersUnknown() => ()
      | ~ChapterNone(_) => ()
      | ~ChapterGot(file_size, chapter_start, compressed_size, method, _, _, _, _, _) =>
        (case+ piece_new(compressed_size) of
         | ~NoPiece() => ()
         | ~Piece(compressed_owner, compressed) => let
             val _ = book_read(serial, file_size, chapter_start, compressed, compressed_size)
             val (compressed_length, compressed_lent | compressed_barr) = $A.barr_of_arrx(compressed)
           in
             $P.finish<text_either>(_text_stepped(compressed_length, compressed_lent | WatchPlaceCfi(), generation, compressed_owner, compressed_barr,
               compressed_size, method), llam(either) =>
               case+ either of
               | ~TextEither(_, _, _ | text_array_owner, xhtml, xhtml_size, _) => let
                   val @(xhtml_frozen, xhtml_cells) = $A.barr_freeze(xhtml)
                   val xhtml_bytes = $A.cborrow_view(xhtml_frozen, xhtml_cells)
                   val nodes = xhtml_parse(xhtml_bytes, xhtml_size)
                   val () = _place_cfi_of_text(xhtml_bytes, xhtml_cells, nodes, chapter, anchor, key, generation)
                   val () = $X.free_nodes(nodes)
                   val () = $A.cborrow_view_drop(xhtml_frozen, xhtml_bytes)
                   val () = $A.cborrow_drop(xhtml_frozen, xhtml_cells)
                 in text_give_back(text_array_owner, $A.barr_thaw(xhtml_frozen)) end
               | ~TextEitherNone() => ()
               | ~TextEitherNoRoom() => ())
           end))

(* The make waiting for the reader to rest, and what it is for: the book's serial, key, chapter and content node (keyword:
   place-cfi) *)
val _place_cfi_waiting = ref<bool>(false)
val _place_cfi_serial = ref<int>(0)
val _place_cfi_waiting_chapter = ref<Nat>(0)

(* The CFI of the place made once the reader has rested on it (PLACE_CFI_REST_MS), unless a place recorded since asked for
   another (generation) *)
fn _place_cfi_make (serial: int, key: int, chapter: Nat, anchor: Int, generation: int): void = let
  val () = !_place_cfi_waiting := true
  val () = !_place_cfi_serial := serial
  val () = !_place_cfi_waiting_chapter := chapter
in
  (* a timer's status carries nothing *)
  $P.finish<Int>($P.vow($TM.timer_set(PLACE_CFI_REST_MS)), llam(_) =>
    if generation <> !_place_cfi_generation then ()
    else let
      val () = !_place_cfi_waiting := false
    in _place_cfi_take(serial, key, chapter, anchor, generation) end)
end

(* The book leaves the reader: the place's CFI waiting for the reader to rest is made at once, since the reader rests there now,
   so the library's record has it when the close's save and the syncs after it come, not at a moment of its own later
   (keyword: place-cfi) *)
#pub fn reader_place_cfi_now (): void
implement reader_place_cfi_now () =
  if ~(!_place_cfi_waiting) then ()
  else let
    val () = !_place_cfi_waiting := false
    val () = !_place_cfi_generation := !_place_cfi_generation + 1
  in _place_cfi_take(!_place_cfi_serial, !_place_cfi_key, !_place_cfi_waiting_chapter, !_place_cfi_anchor, !_place_cfi_generation) end

(* The CFIs of the open book's annotations that have none, made chapter by chapter after after from each chapter's text taken
   again: what the annotations panel takes when it opens, its Export and Share held until it settles, so that an export gives each
   highlight and bookmark its CFI, one made a moment ago, moved, or restored or merged without one, and still runs inside the press
   that asked for it. A chapter whose text is not had is passed; a book closed or another opened meanwhile (the annotations' session,
   annot_session, which annot_close and annot_load move) ends it, and so does a book whose chapters are not known (keyword:
   annotation-cfi) *)

(* The CFIs of chapter's annotations made from its text taken again, unless the session is no longer the current one *)
fn _annot_cfi_fill_if {chapter:nat}{l:agz}{n:pos}{cs:$A.cells}{tree_size:nat}
  (session: int, chapter: int chapter, data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), nodes: !$X.xml_node_list(n, tree_size)): void =
  if annot_session_current(session) then annot_cfi_fill(chapter, data, bytes, nodes, chapter) else ()

(* fuel: the chapters that may still be taken. Each step takes a chapter that holds one of the book's annotations, after the one
   before, so the book's count of annotations (annot_count) is enough: the fuel is the termination metric, its sufficiency is this
   argument, not a proof *)
fun _annot_cfi_from {fuel:nat} .<fuel>. (fuel: int fuel, serial: int, session: int, after: Int): $P.promise(int, $P.Chained) =
  if fuel <= 0 then $P.ret<int>(0)
  else if ~annot_session_current(session) then $P.ret<int>(0)
  else let
    val next = annot_cfi_missing_after(after)
  in
    if next < 0 then $P.ret<int>(0)
    else (case+ book_chapter_get(serial, next) of
      | ~ChaptersUnknown() => $P.ret<int>(0)
      | ~ChapterNone(_) => _annot_cfi_from(fuel - 1, serial, session, next)
      | ~ChapterGot(file_size, chapter_start, compressed_size, method, _, _, _, _, _) =>
        (case+ piece_new(compressed_size) of
         | ~NoPiece() => _annot_cfi_from(fuel - 1, serial, session, next)
         | ~Piece(compressed_owner, compressed) => let
             val _ = book_read(serial, file_size, chapter_start, compressed, compressed_size)
             val (compressed_length, compressed_lent | compressed_barr) = $A.barr_of_arrx(compressed)
           in
             $P.and_then<text_either><int>(_text_stepped(compressed_length, compressed_lent | WatchAnnotCfi(), session, compressed_owner, compressed_barr,
               compressed_size, method), llam(either) =>
               case+ either of
               | ~TextEither(_, _, _ | text_array_owner, xhtml, xhtml_size, _) => let
                   val @(xhtml_frozen, xhtml_cells) = $A.barr_freeze(xhtml)
                   val xhtml_bytes = $A.cborrow_view(xhtml_frozen, xhtml_cells)
                   val nodes = xhtml_parse(xhtml_bytes, xhtml_size)
                   val () = _annot_cfi_fill_if(session, next, xhtml_bytes, xhtml_cells, nodes)
                   val () = $X.free_nodes(nodes)
                   val () = $A.cborrow_view_drop(xhtml_frozen, xhtml_bytes)
                   val () = $A.cborrow_drop(xhtml_frozen, xhtml_cells)
                   val () = text_give_back(text_array_owner, $A.barr_thaw(xhtml_frozen))
                 in _annot_cfi_from(fuel - 1, serial, session, next) end
               | ~TextEitherNone() => _annot_cfi_from(fuel - 1, serial, session, next)
               | ~TextEitherNoRoom() => _annot_cfi_from(fuel - 1, serial, session, next))
           end))
  end

(* Whether the open book's annotations have every CFI that can be made now, or a take of them is needed first *)
#pub fn reader_annot_cfi_missing (): bool
implement reader_annot_cfi_missing () = annot_cfi_missing_after(~1) >= 0

#pub fn reader_annot_cfi_complete (): $P.promise(int, $P.Chained)

implement reader_annot_cfi_complete () = _annot_cfi_from(annot_count(), book_serial(), annot_session(), ~1)

(* The annotations another reading system made, read from a file into pending imports (annot.bats), resolved chapter by chapter
   (the first after after that holds one), each from its chapter's text taken again: a chapter whose text is not had is passed (its imports are kept as not found when
   the import ends), and a book closed or another opened meanwhile (the annotations' session) ends it (quire#904, keyword:
   cfi-import) *)
(* The held text of a chapter's import given back *)
fn _annot_import_slices_end {l:agz}{n:pos}{cs:$A.cells}{tree_size:nat}
  (frozen: $A.cfrozen(l, n, 2, cs), cells: $A.cborrow(l, n, cs), text_view: $A.borrow(byte, l, n), nodes: $X.xml_node_list(n, tree_size), owner: text_owner(l, n))
  : $P.promise(int, $P.Chained) = let
  val () = $X.free_nodes(nodes)
  val () = $A.cborrow_view_drop(frozen, text_view)
  val () = $A.cborrow_drop(frozen, cells)
  val () = text_give_back(owner, $A.barr_thaw(frozen))
in $P.ret<int>(0) end

(* The pending imports of the chapter whose text is held resolved a slice at a time, the timer between the slices so that the page answers
   between them (quire#1660, keyword: import-slice); the text is given back when the chapter has none left, the session is over, or the
   slices are spent: each slice resolves one pending import at least, so the count of pending imports (annot_import_count) is enough fuel *)
fun _annot_import_slices {chapter:nat}{l:agz}{n:pos}{cs:$A.cells}{tree_size:nat}{fuel:nat} .<fuel>.
  (fuel: int fuel, session: int, chapter: int chapter, frozen: $A.cfrozen(l, n, 2, cs), cells: $A.cborrow(l, n, cs), text_view: $A.borrow(byte, l, n),
   nodes: $X.xml_node_list(n, tree_size), owner: text_owner(l, n), size: int n): $P.promise(int, $P.Chained) = let
  val more = (if annot_session_current(session) then annot_import_resolve_some(chapter, text_view, cells, nodes, size) else false): bool
in
  if more then
    (if fuel <= 0 then _annot_import_slices_end(frozen, cells, text_view, nodes, owner)
    else $P.and_then<Int><int>($P.vow($TM.timer_set(0)), llam(_) => _annot_import_slices(fuel - 1, session, chapter, frozen, cells, text_view, nodes, owner, size)))
  else _annot_import_slices_end(frozen, cells, text_view, nodes, owner)
end

(* fuel: the chapters that may still be taken. Each step takes a chapter that holds one pending import at least, after the one
   before, so the count of pending imports (annot_import_count) is enough fuel for every chapter that holds one *)
fun _annot_import_from {fuel:nat} .<fuel>. (fuel: int fuel, serial: int, session: int, after: Int): $P.promise(int, $P.Chained) =
  if fuel <= 0 then $P.ret<int>(0)
  else if ~annot_session_current(session) then $P.ret<int>(0)
  else let
    val next = annot_import_chapter_after(after)
  in
    (* the page answers between the last slice and the end, which lists and marks what was imported (keyword: import-slice) *)
    if next < 0 then $P.and_then<Int><int>($P.vow($TM.timer_set(0)), llam(_) => $P.ret<int>(0))
    else (case+ book_chapter_get(serial, next) of
      | ~ChaptersUnknown() => $P.ret<int>(0)
      | ~ChapterNone(_) => _annot_import_from(fuel - 1, serial, session, next)
      | ~ChapterGot(file_size, chapter_start, compressed_size, method, _, _, _, _, _) =>
        (case+ piece_new(compressed_size) of
         | ~NoPiece() => _annot_import_from(fuel - 1, serial, session, next)
         | ~Piece(compressed_owner, compressed) => let
             val _ = book_read(serial, file_size, chapter_start, compressed, compressed_size)
             val (compressed_length, compressed_lent | compressed_barr) = $A.barr_of_arrx(compressed)
           in
             $P.and_then<text_either><int>(_text_stepped(compressed_length, compressed_lent | WatchAnnotCfi(), session, compressed_owner, compressed_barr,
               compressed_size, method), llam(either) =>
               case+ either of
               | ~TextEither(_, _, _ | text_array_owner, xhtml, xhtml_size, _) => let
                   val @(xhtml_frozen, xhtml_cells) = $A.barr_freeze(xhtml)
                   val xhtml_bytes = $A.cborrow_view(xhtml_frozen, xhtml_cells)
                   val nodes = xhtml_parse(xhtml_bytes, xhtml_size)
                 in $P.and_then<int><int>(_annot_import_slices(annot_import_count(), session, next, xhtml_frozen, xhtml_cells, xhtml_bytes, nodes,
                      text_array_owner, xhtml_size), llam(_) => _annot_import_from(fuel - 1, serial, session, next)) end
               | ~TextEitherNone() => _annot_import_from(fuel - 1, serial, session, next)
               | ~TextEitherNoRoom() => _annot_import_from(fuel - 1, serial, session, next))
           end))
  end

#pub fn reader_annot_import (): $P.promise(int, $P.Chained)

implement reader_annot_import () = let
  (* the chapters' hrefs, which the imports' sources name (quire#425's record of the open book) *)
  val loaded = (case+ lib_nums(lib_index_of_key(open_key_get())) of
    | ~$R.none() => $P.ret<hrefs>(NoHrefs())
    | ~$R.some(book_numbers) => hrefs_load(book_numbers.id_high, book_numbers.id_low)): $P.promise(hrefs, $P.Chained)
in
  $P.and_then<hrefs><int>(loaded, llam(found) => let
    val () = annot_import_chapters(found)
    val () = hrefs_free(found)
  in _annot_import_from(annot_import_count(), book_serial(), annot_session(), ~1) end)
end

(* The CFIs of the shown chapter's annotations that have none, made from its text taken again: what a highlight or a bookmark
   just made takes, so that its CFIs are stored as it is made, not when its chapter is next shown (a relaunch, a sync and the
   next show then change nothing of it; keyword: annotation-cfi) *)
#pub fn reader_annot_cfi_made (): void
implement reader_annot_cfi_made () =
  case+ reading_get() of
  | @(_, _, chapter, _) => let
      val before = (if chapter > 0 then chapter - 2 else ~1): Int
    in
      if annot_cfi_missing_after(before) <> before + 1 then ()
      else $P.finish<int>(_annot_cfi_from(1, book_serial(), annot_session(), before), llam(_) => ())
    end

(* The place (chapter, anchor) is now the one the kept CFI is for: the CFI read with the record stays when the record held this
   place, else it is cleared, and made for the place when a content node is its anchor *)
fn _place_cfi_ask {index:int} (serial: int, book_index: int index, key: int, was_chapter: Int, was_anchor: Int, chapter: Nat, anchor: Int): void = let
  val first = (key <> !_place_cfi_key): bool
  val () = !_place_cfi_key := key
  val () = !_place_cfi_chapter := chapter
  val () = !_place_cfi_anchor := anchor
  val () = !_place_cfi_generation := !_place_cfi_generation + 1
  (* a make waiting is for the place before: a new one is started below when this place needs it *)
  val () = !_place_cfi_waiting := false
  val @(kept, kept_len) = lib_place_cfi(book_index)
  val () = $A.free<byte>(kept)
  val unmoved = (if first then (if chapter = was_chapter then anchor = was_anchor else false) else false): bool
in
  if unmoved then (if kept_len > 0 then () else (if anchor >= 0 then _place_cfi_make(serial, key, chapter, anchor, !_place_cfi_generation) else ()))
  else let
    val empty = $A.alloc<byte>(1)
    val () = lib_place_cfi_set(book_index, empty, 0)
    val () = $A.free<byte>(empty)
  in if anchor >= 0 then _place_cfi_make(serial, key, chapter, anchor, !_place_cfi_generation) else () end
end

(* The place (chapter, anchor) recorded for the book at book_index (key) of the open book serial, which was at (was_chapter, was_anchor)
   before: when it is not the place the kept CFI is for, the CFI is cleared and made anew for it (none for a fixed page or a page
   no content node starts, anchor -1). The CFI the record was read with is kept for the place the record held *)
fn _place_cfi_follow {index:int} (serial: int, book_index: int index, key: int, was_chapter: Int, was_anchor: Int, chapter: Nat, anchor: Int): void = let
  val asked = (if key = !_place_cfi_key then (if chapter = !_place_cfi_chapter then anchor = !_place_cfi_anchor else false) else false): bool
in if asked then () else _place_cfi_ask(serial, book_index, key, was_chapter, was_anchor, chapter, anchor) end

(* Whether a move is dated now: not while a book opens at the place it
   was left (its chapter shown, then its page, counted again as it
   settles and as its faces come in, at any time after: no move of the
   reader's, #302), until the reader acts: a turn, a jump, the bars
   brought up, a hand scroll *)
val _dating = ref<bool>(false)

(* The place last dated (or the one a book opened at): its chapter
   (from 0), page and pages. A move is a place shown other than it, in
   another chapter or on another page of as many pages *)
val _dated_chapter = ref<Int>(~1)
val _dated_page = ref<Int>(0)
val _dated_pages = ref<Int>(0)

(* Whether the layout of a chapter just shown is still settling (_settle):
   the pages it counts and the node it keeps are then transient, so a book
   opened at its place keeps the pages and anchor it was left with until
   the settle has ended, and a sync in that time sends those, not the
   transient ones (#448) *)
val _settling = ref<bool>(false)

(* Whether the page is laid out as it was when the page shown was: its
   width and height are those _measure_pagination and _show_page_down last
   measured. A window that changed size is laid out again by the debounced
   relayout (_relayout_settled, 200 ms after the last resize), and until
   then the page's scroll is not a page of the new layout: the first node
   that starts on the screen is then not the reader's place (quire#484: a
   record made in that window took it as the place, and the relayout kept
   it, six pages on). The place is recorded again once the relayout shows
   the page *)
fn _laid_as_shown (): bool = let
  val () = _measure_literal("page")
  val width = $DR.get_measure_w()
  val height = $DR.get_measure_h()
in (width = !_page_width) && (height = !_page_height) end

(* The position read to the open book's record in the library, which is
   then stored; not while the window changed and the page is not laid out
   again yet (a fixed page is laid out as it is shown, so none), nor from the
   page of the book before the one in hand (keyword: load-superseded) *)
fn _record_position (): void = if ~_page_of_book() then () else if (~_is_fixed()) && (~_laid_as_shown()) then () else let
  val book_index = lib_index_of_key(open_key_get())
  (* a fixed page is its spine item, whole: no node marks a place in
     it (a hit test there finds one or none as its image comes in, and
     the place kept would change with no move: #302); else the node the
     place is kept by, while it is; else the node the page starts with
     (-1 when none starts on it) *)
  (* what a new layout keeps in view: that node, or the one at the
     page's top, even one carried over *)
  val fresh = (if _is_fixed() then ~1 else if !_anchor_kept >= 0 then ~1 else _anchor_now()): [node:int | node >= ~1] int node
  val placed = _place_of(fresh)
  val anchor = (if _is_fixed() then ~1 else if !_anchor_kept >= 0 then !_anchor_kept else placed): Int
  val top_node = (if _is_fixed() then ~1 else if !_anchor_kept >= 0 then !_anchor_kept else fresh): Int
  val () = !_anchor_last := top_node
  val now = $TM.epoch_minutes()
in
  case+ reading_get() of
  | @(page, page_count, chapter, chapter_count) =>
    if book_index < 0 then ()
    (* no book opened yet this run (reader_open_at): the reader shows
       none of its pages, and its place is not written over *)
    else if !_dated_chapter < 0 then ()
    else let
      val chapter_index = (if chapter > 0 then chapter - 1 else 0): Int
      val place_chapter = (if chapter > 0 then chapter - 1 else 0): Nat
      val weighed = _weighed_stored(chapter_index, page, page_count)
      (* the end of the text is the end of the book: its last page, or the
         back matter after it, finishes it (#426) *)
      val at_end = (~(_part_only()) && chapter_count > 0 && chapter >= chapter_count && page + 1 >= page_count): bool
      val at_end = (if at_end then true else weighed >= 1001): bool
      val minutes_read = !_book_minutes
      val pages_read = !_book_pages
      val () = !_book_minutes := 0
      val () = !_book_pages := 0
      val () = (case+ lib_nums(book_index) of ~$R.none() => () | ~$R.some(record) => let
        (* the reader moved: another chapter, or another page of the same
           pages (a page counted anew, as a layout or a face that came in
           changes them, is not a move); dated, so the latest move is
           the place sync keeps *)
        val moved = (if ~(!_dating) then false
          else if chapter_index <> !_dated_chapter then true
          else if page_count <> !_dated_pages then false
          else page <> !_dated_page): bool
        (* while the layout settles after a book opens at its place, its
           pages and anchor stay as they were left, while the reader is still
           on the page it was left on (#448) *)
        val holds = (if !_settling then (if ~(!_dating) then (if record.pages > 0 then
          (if chapter_index = record.chapter then page = record.page else false) else false) else false) else false): bool
        (* while the book opens, the place it opened at stays the one a
           move is told from *)
        val () = (if !_dating then let
            val () = !_dated_chapter := chapter_index
            val () = !_dated_page := page
          in !_dated_pages := page_count end else ())
        val kept_anchor = (if holds then record.anchor else anchor): Int
        (* how far the chapter was read stays as it was kept until its pages are counted (keyword: render-slice, quire#1563) *)
        val progress = (if _part_only() && chapter_index = record.chapter && record.progress_weighted > 0 then record.progress_weighted else weighed): Int
        val () = lib_nums_set(book_index, @{
        key = record.key, id_high = record.id_high, id_low = record.id_low, shelf = record.shelf, added = record.added, opened = now,
        chapter = chapter_index, chapters = (if chapter_count > 0 then (chapter_count: Int) else record.chapters), page = page,
        pages = (if holds then record.pages else page_count), anchor = kept_anchor,
        file_size = record.file_size, cover = record.cover, done = (if at_end then 1 else record.done), series_position = record.series_position, collections = record.collections,
        minutes_read = record.minutes_read + minutes_read, pages_read = record.pages_read + pages_read, finished_at = (if at_end then (if record.finished_at > 0 then record.finished_at else now) else record.finished_at),
        shelf_modified = record.shelf_modified, collections_modified = record.collections_modified,
        (* finished now: a change sync passes on *)
        finished_modified = (if at_end then (if record.done = 0 then stamp_now() else record.finished_modified) else record.finished_modified),
        minutes_elsewhere = record.minutes_elsewhere, pages_elsewhere = record.pages_elsewhere,
        place_modified = (if moved then stamp_now() else record.place_modified), place_declined = record.place_declined, progress_weighted = progress, text_directions = record.text_directions, want_to_read = record.want_to_read, want_modified = record.want_modified })
      (* the CFI of the place recorded (keyword: place-cfi) *)
      in _place_cfi_follow(book_serial(), book_index, open_key_get(), record.chapter, record.anchor, place_chapter, kept_anchor) end)
      val () = lib_touch(book_index)
    in lib_save() end
end

(* ============================================================
   The scrubber: where the page is in the book, by the chapters'
   sizes, in thousandths
   ============================================================ *)



(* The scrubber at thousandth: its thumb, its fill and the percentage *)
fn _scrub_at {thousandth:nat | thousandth <= 1000} (thousandth: int thousandth, begun: bool): void = let
  val () = ui_place("scrubber-thumb", PLeft, _drawn_at(thousandth))
  val () = ui_place("scrubber-fill", PWidth, thousandth)
  val buf = $A.alloc<byte>(32)
  val offset = _put_book_percent(buf, 0, 32, thousandth, begun)
  val () = ui_text_buf("scrubber-percent", buf, offset)
  val buf = $A.alloc<byte>(16)
  val offset = $S.int_to_str(buf, 0, 16, thousandth / 10)
in ui_attr_buf("scrubber-track", AValueNow, buf, offset) end

(* The scrubber at the page shown, its percentage with the time the rest
   of the book takes, when the speed is known: its pages are the pages
   left in this chapter, and the rest of the book's size in this
   chapter's pages *)
fn _scrub_show (): void =
  case+ reading_get() of
  | @(page, page_count, chapter, _) => let
      val chapter_index = (if chapter > 0 then chapter - 1 else 0): Int
      val thousandth = _permille(chapter_index, page, page_count)
      val () = _scrub_at(thousandth, chapter_index > 0 || page > 0)
      val left = (if page + 1 < page_count then page_count - page - 1 else 0): Int
      val rest = _rest_pages(chapter_index, page_count)
      val minutes = (if rest < 0 then ~1 else _minutes_for_pages(left + rest)): Int
    in
      if minutes < 0 then ()
      else let
        val buf = $A.alloc<byte>(64)
        val offset = _put_book_percent(buf, 0, 64, thousandth, chapter_index > 0 || page > 0)
        val offset = _put(buf, offset, " \xC2\xB7 ")
        val offset = _put_duration(buf, offset, 64, minutes)
        val offset = _put(buf, offset, " left")
      in ui_text_buf("scrubber-percent", buf, offset) end
    end

(* A tick on the scrubber where each chapter after the first starts *)
fun _ticks {i,chapter_count:nat} .<max(chapter_count - i, 0)>. (i: int i, chapter_count: int chapter_count): void =
  if i >= chapter_count then ()
  else let
    val @(size_before, _, book_size) = book_weights(book_serial(), i)
    val @(tick_id, tick_id_len) = nid_make("scrubber-tick", i)
    val () = ui_add_n("scrubber-ticks", tick_id, tick_id_len, TDiv)
    val @(tick_id, tick_id_len) = nid_make("scrubber-tick", i)
    val () = ui_attr_n(tick_id, tick_id_len, AClass, "tick")
    val thousandth = _thousandth(size_before, book_size)
    val @(tick_id, tick_id_len) = nid_make("scrubber-tick", i)
    val () = ui_place_n(tick_id, tick_id_len, PLeft, _drawn_at(thousandth))
  in _ticks(i + 1, chapter_count) end

fn _ticks_show {chapter_count:nat} (chapter_count: int chapter_count): void = let
  val () = ui_clear("scrubber-ticks")
in _ticks(1, chapter_count) end

(* The chapter, of chapter_count, at a thousandth of the book, and the thousandth
   of the chapter *)
fun _chapter_at {i,chapter_count:nat} .<max(chapter_count - i, 0)>. (thousandth: Int, i: int i, chapter_count: int chapter_count): @([chapter:nat] int chapter, [chapter_thousandth:nat | chapter_thousandth <= 1000] int chapter_thousandth) =
  if i >= chapter_count then @(0, 0)
  else let
    val @(size_before, chapter_size, book_size) = book_weights(book_serial(), i)
    val position = _of_thousandth(thousandth, book_size)
  in
    (* a chapter of no size is back matter, the text's end (#426) *)
    if (if position < size_before + chapter_size then true else if chapter_size <= 0 then true else i + 1 >= chapter_count) then
      @(i, _thousandth(position - size_before, chapter_size))
    else _chapter_at(thousandth, i + 1, chapter_count)
  end

(* The thousandth of the book at x on the scrubber's track *)
fn _track_at (x: Int): [thousandth:nat | thousandth <= 1000] int thousandth = let
  val () = _measure_literal("scrubber-track")
  val track_left = $DR.get_measure_x()
  val track_width = $DR.get_measure_w()
  val along = (if track_width <= 0 then 0 else _clamp1000((x - track_left) * 1000 / track_width)): [along:nat | along <= 1000] int along
in _drawn_at(along) end

(* Shows page p of the chapter's t pages *)
(* The print pages' breaks in the chapter shown (epub:type pagebreak, or
   role doc-pagebreak), the latest first: each one's content node and its
   label, the page's number in print *)
datavtype breaks(int) =
  | breaks_nil(0) of ()
  | {count:nat}{node:nat}{l:agz}{label_len:pos | label_len <= 16} breaks_cons(count + 1) of (int node, $A.arr(byte, l, label_len), int label_len, breaks(count))

fun breaks_free {count:nat} .<count>. (entries: breaks(count)): void =
  case+ entries of
  | ~breaks_nil() => ()
  | ~breaks_cons(_, label, _, rest) => let val () = $A.free<byte>(label) in breaks_free(rest) end

datavtype breaks_cell = {count:nat} BreaksCell of breaks(count)

val _breaks = ref<breaks_cell>(BreaksCell(breaks_nil()))

fn _breaks_take (): breaks_cell = let
  var cell: breaks_cell = BreaksCell(breaks_nil())
  val () = ref_exch_elt<breaks_cell>(_breaks, cell)
in cell end

fn _breaks_put (new_cell: breaks_cell): void = let
  var cell: breaks_cell = new_cell
  val () = ref_exch_elt<breaks_cell>(_breaks, cell)
  val+ ~BreaksCell(old) = cell
in breaks_free(old) end

(* label[j, label_len) := data[start + j, start + label_len) *)
fun _copy_span {data_location,label_location:agz}{data_size,label_size:pos}{start,label_len:nat | start + label_len <= data_size; label_len <= label_size}{j:nat | j <= label_len} .<label_len - j>.
  (data: !$A.borrow(byte, data_location, data_size), start: int start, label: !$A.arr(byte, label_location, label_size), label_len: int label_len, j: int j): void =
  if j >= label_len then ()
  else let
    val () = $A.set<byte>(label, j, $A.read<byte>(data, start + j))
  in _copy_span(data, start, label, label_len, j + 1) end

(* A content node, when it is a print page's break, kept with its
   label (its title, else its aria-label; at most 16 bytes) *)
fn _break_check {l:agz}{n:pos}{attr_count:nat}{node:nat}
  (data: !$A.borrow(byte, l, n), attrs: !$X.xml_attr_list(n, attr_count), node: int node): void = let
  var _attr_type = @[char][9]('e', 'p', 'u', 'b', ':', 't', 'y', 'p', 'e')
  var _attr_role = @[char][4]('r', 'o', 'l', 'e')
  var _pagebreak_type = @[char][9]('p', 'a', 'g', 'e', 'b', 'r', 'e', 'a', 'k')
  var _pagebreak_role = @[char][9]('p', 'a', 'g', 'e', 'b', 'r', 'e', 'a', 'k')
  var _attr_title = @[char][5]('t', 'i', 't', 'l', 'e')
  var _attr_label = @[char][10]('a', 'r', 'i', 'a', '-', 'l', 'a', 'b', 'e', 'l')
  val is_break = (case+ find_attr(data, attrs, _attr_type, 9) of
    | ~xspan_at(start, span_len) => span_has(data, start, span_len, _pagebreak_type, 9)
    | ~xspan_none() => (case+ find_attr(data, attrs, _attr_role, 4) of
      | ~xspan_at(start, span_len) => span_has(data, start, span_len, _pagebreak_role, 9)
      | ~xspan_none() => false)): bool
in
  if ~is_break then ()
  else let
    val span = (case+ find_attr(data, attrs, _attr_title, 5) of
      | ~xspan_none() => find_attr(data, attrs, _attr_label, 10)
      | span => span): xspan(n)
  in
    case+ span of
    | ~xspan_none() => ()
    | ~xspan_at(start, span_len) =>
      if span_len < 1 then () else if span_len > 16 then ()
      else let
        val label = $A.alloc<byte>(span_len)
        val () = _copy_span(data, start, label, span_len, 0)
        val+ ~BreaksCell(older) = _breaks_take()
      in _breaks_put(BreaksCell(breaks_cons(node, label, span_len, older))) end
  end
end

(* target[at + j, at + label_len) := label[j, label_len) *)
fun _label_to {label_location,target_location:agz}{label_size,target_size:pos}{at:nat}{label_len:nat | label_len <= label_size; at + label_len <= target_size}{j:nat | j <= label_len} .<label_len - j>.
  (label: !$A.arr(byte, label_location, label_size), target: !$A.arr(byte, target_location, target_size), at: int at, label_len: int label_len, j: int j): void =
  if j >= label_len then ()
  else let
    val () = $A.set<byte>(target, at + j, $A.get<byte>(label, j))
  in _label_to(label, target, at, label_len, j + 1) end

(* The label of the latest break at or before page current of page_count, copied *)
fun _break_at {count:nat}{page_count:pos}{current:nat | current < page_count} .<count>. (break_list: !breaks(count), page_count: int page_count, current: int current): [l:agz][label_len:nat | label_len <= 16] @($A.arr(byte, l, label_len + 1), int label_len) =
  case+ break_list of
  | breaks_nil() => let val empty = $A.alloc<byte>(1) in @(empty, 0) end
  | @breaks_cons(node, label, label_len, rest) =>
    if (case+ _page_of_node(node, page_count, current) of ~NodeOnPage(page) => page <= current | ~NodeOnNone() => false) then let
      val copy = $A.alloc<byte>(label_len + 1)
      val () = _label_to(label, copy, 0, label_len, 0)
      val copy_len = label_len
      prval () = fold@(break_list)
    in @(copy, copy_len) end
    else let
      val found = _break_at(rest, page_count, current)
      prval () = fold@(break_list)
    in found end

(* " in print" after the label, which ends at buf[label_end]; the text's end, or
   0 (nothing shown) when there is no label *)
fn _in_print {l:agz}{label_end:nat | label_end <= 25}{label_len:nat}
  (buf: !$A.arr(byte, l, 40), label_end: int label_end, label_len: int label_len): [end_at:nat | end_at <= 40] int end_at =
  if label_len > 0 then _put(buf, label_end, " in print") else 0

(* The footer's print page: " · page 214 in print", from the latest break at
   or before the page shown; nothing in a chapter that has none *)
fn _show_print_page {page_count:pos}{current:nat | current < page_count} (page_count: int page_count, current: int current): void = let
  val cell = _breaks_take()
  val+ @BreaksCell(break_list) = cell
  val @(label, label_len) = _break_at(break_list, page_count, current)
  prval () = fold@(cell)
  val () = _breaks_put(cell)
  (* " · page " (9 bytes), the label (at most 16) and " in print" *)
  val buf = $A.alloc<byte>(40)
  val () = $A.set<byte>(buf, 0, $A.int2byte(32))
  val () = $A.set<byte>(buf, 1, $A.int2byte(194))
  val () = $A.set<byte>(buf, 2, $A.int2byte(183))
  val offset = _put(buf, 3, " page ")
  val () = _label_to(label, buf, offset, label_len, 0)
  (* the print page a highlight or bookmark made here cites *)
  val () = annot_print_page_set(label, label_len)
  val () = $A.free<byte>(label)
in _set_text_of("footer-page", buf, _in_print(buf, offset + label_len, label_len)) end

(* Who waits for the next page shown (narration.bats: a page the reader
   moved to is where narration goes on): the resolver of its promise,
   resolved once that page is shown *)
datavtype page_waiter = PageWaiter of ($P.resolver(int)) | NoPageWaiter of ()

val _page_waiter = ref<page_waiter>(NoPageWaiter())

fn _page_waiter_swap (next: page_waiter): page_waiter = let
  var cell: page_waiter = next
  val () = ref_exch_elt<page_waiter>(_page_waiter, cell)
in cell end

(* The page shown is told to whoever waits for it *)
fn _page_waiter_resolve (): void =
  case+ _page_waiter_swap(NoPageWaiter()) of
  | ~PageWaiter(waiting) => $P.resolve<int>(waiting, 0)
  | ~NoPageWaiter() => ()

(* The page as the reading ruler holds its lines (keyword: reading ruler) *)
fn _ruler_view (): ruler_view =
  if _is_fixed() then RulerNone()
  else (case+ _writing() of
    | VerticalRightToLeft() => RulerDownRight()
    | VerticalLeftToRight() => RulerDownLeft()
    | Horizontal() => if _scrolled() then RulerScrolled() else if _is_rtl() then RulerPagedBack() else RulerPaged())

(* A page of page_count is the one shown: the reader's place, and everything that
   says it, without moving the page *)
fn _place_shown {page_count:pos}{page:nat | page < page_count}{chapter,chapter_count:nat}
  (page: int page, page_count: int page_count, chapter: int chapter, chapter_count: int chapter_count): void = let
  (* the reader moved: a jump or a layout keeps its node again after *)
  val () = !_anchor_kept := ~1
  (* and the node last recorded is of the place left: _record_position gives the new one, but not while the area changed and
     the relayout has not run (_laid_as_shown), and a relayout then took the old node for this page, a pressed End back at the
     chapter's start (keyword: anchor-last, quire#1314) *)
  val () = !_anchor_last := ~1
  val () = reading_set(@(page, page_count, chapter, chapter_count))
  val () = window_show(page, page_count)
  val () = _update_page_indicator()
  val () = _show_print_page(page_count, page)
  val () = _scrub_show()
  val () = annot_star()
  (* scrolled, the last screen offers the next chapter, never the last of those so far (keyword: render-slice, quire#1604) *)
  val () = ui_show("next-chapter", (if _scrolled() && ~(_part_only()) then (if page + 1 >= page_count then chapter < chapter_count else false) else false))
  val () = _record_position()
  val () = ruler_page_shown(_ruler_view())
in _page_waiter_resolve() end

(* Whether a layout made anew for the bars (reader_relayout_for_bars) is under way: it does not hide them *)
val _bars_left_alone = ref<bool>(false)

(* In the app's full screen, the system bars hidden again: Android
   brings them back for a while at a swipe from the screen's edge
   (immersive mode's own way out), and full screen stays on, so a page
   turned hides them again, as a reading app keeps them hidden while it
   reads (quire#300); meanwhile the Full screen switch shows them, as
   the app reports them (quire#314). Hiding hidden bars changes nothing. A browser's
   full screen is left only by the reader (Escape), never brought back
   unasked *)
fn _bars_hidden_again (): void =
  if !_bars_left_alone then ()
  else screen_bars_hidden_again()

(* Shows a page of page_count, scrolled down by top when scrolled (the page's
   own step otherwise) *)
fn _show_page_down {page_count:pos}{page:nat | page < page_count}{chapter,chapter_count:nat}
  (page: int page, page_count: int page_count, chapter: int chapter, chapter_count: int chapter_count, top: Int): void = let
  (* auto turns to Night when a page turned passes 22:00 *)
  val () = set_theme_recheck()
  val () = _bars_hidden_again()
  val () = reading_set(@(page, page_count, chapter, chapter_count))
  val () = window_show(page, page_count)
  val page_id = $A.alloc<byte>(4)
  val () = $A.write_text(page_id, 0, $A.text_lit("page"), 4)
  val @(page_id_frozen, page_id_bytes) = $A.freeze<byte>(page_id)
  val _ = $DR.measure(page_id_bytes, 4)
  val page_width = $DR.get_measure_w()
  val () = !_page_width := page_width
  val () = !_page_height := $DR.get_measure_h()
  val () = (case+ _page_axis() of
    | Down() => let
        val scrolled_to = (if top >= 0 then top else page * _step()): Int
        val () = !_scroll_set := scrolled_to
      in $SC.set_scroll_top(page_id_bytes, 4, scrolled_to) end
    (* right to left, the pages go on to the left: a scroll below 0 *)
    | AcrossBack() => $SC.set_scroll_left(page_id_bytes, 4, ~(page * page_width))
    | Across() => $SC.set_scroll_left(page_id_bytes, 4, page * page_width))
  val () = release_bytes(page_id_frozen, page_id_bytes)
in _place_shown(page, page_count, chapter, chapter_count) end

fn _show_page {page_count:pos}{page:nat | page < page_count}{chapter,chapter_count:nat}
  (page: int page, page_count: int page_count, chapter: int chapter, chapter_count: int chapter_count): void = _show_page_down(page, page_count, chapter, chapter_count, ~1)

(* ============================================================
   Content tree rendering (XHTML → DOM nodes)
   ============================================================ *)

(* Content node i's element: id "c" and i's digits, with op run on its
   id as a borrow *)
(* The id of a content node (or of the content area page, for ~1) in a
   fresh array; with its length *)
(* What a chapter is rendered into: the page, a fixed page's box in it
   (page-box, _boxes_add), or the facing page's box of a spread
   (_facing_box, _facing_open), whose content nodes go on from the
   page's *)
datatype render_into =
  | IntoPage
  | IntoPageBox
  | IntoFacingBox

val _render_into = ref<render_into>(IntoPage())

(* Whether the chapter being rendered is the page shown, not the one beside it in a spread: what the reader keeps one of for the page
   (its language, its breaks) is the page's alone, and is written by its render alone (keyword: spread-in-place) *)
fn _render_shown (): bool = case+ !_render_into of
  | IntoPage() => true
  | IntoPageBox() => true
  | IntoFacingBox() => false

fn _node_id {node:int | node >= ~1} (node: int node): [l:agz][id_len:pos | id_len <= 16] @($A.arr(byte, l, id_len), int id_len) =
  if node < 0 then (case+ !_render_into of
    | IntoPage() => let
        val page_id = $A.alloc<byte>(4)
        val () = $A.write_text(page_id, 0, $A.text_lit("page"), 4)
      in @(page_id, 4) end
    | IntoPageBox() => _box_id(PageBox())
    | IntoFacingBox() => _box_id(_facing_box()))
  else _number_id("c", node, 3)

(* A new element <tag> for a content node, the last child of the node parent *)
fn _add_node {doc_location:agz}{parent:int | parent >= ~1}{node:nat}
  (doc: !$D.document(doc_location), parent: int parent, node: int node, tag: $D.tag): void = let
  val @(parent_id, parent_id_len) = _node_id(parent)
  val @(node_id, node_id_len) = _node_id(node)
  val @(parent_frozen, parent_bytes) = $A.freeze<byte>(parent_id)
  val @(node_frozen, node_bytes) = $A.freeze<byte>(node_id)
  val () = $D.add_element(doc, parent_bytes, parent_id_len, node_bytes, node_id_len, tag)
  val () = release_bytes(node_frozen, node_bytes)
in release_bytes(parent_frozen, parent_bytes) end

(* Whether the chapter's body was made as an element of its container, which its top-level nodes are then children of (keyword: book body) *)
val _body_made = ref<bool>(false)

(* The id of the body element of a chapter's container (keyword: book body) *)
fn _body_id (): [l:agz][id_len:pos | id_len <= 16] @($A.arr(byte, l, id_len), int id_len) = let
  val body_id = $A.alloc<byte>(9)
  val () = $A.write_text(body_id, 0, $A.text_lit("book-body"), 9)
in @(body_id, 9) end

(* The id of the element a content node is a child of: the book's body for a top-level node of a chapter that made one, else its
   container (keyword: book body) *)
fn _container_parent_id {parent:int | parent >= ~1} (parent: int parent): [l:agz][id_len:pos | id_len <= 16] @($A.arr(byte, l, id_len), int id_len) =
  if parent < 0 then (if !_body_made then _body_id() else let
    val container_id = $A.alloc<byte>(14)
    val () = $A.write_text(container_id, 0, $A.text_lit("book-container"), 14)
  in @(container_id, 14) end)
  else _node_id(parent)

(* The id of the element a content node is a child of: the container's when one is open *)
fn _content_parent_id {parent:int | parent >= ~1} (parent: int parent): [l:agz][id_len:pos | id_len <= 16] @($A.arr(byte, l, id_len), int id_len) =
  if outside_sink_is_open() then _container_parent_id(parent) else _node_id(parent)

(* An app's element of the open container (kind 0 span, 1 br, 2 hr, 3 img), the last child of parent; false when none is open *)
fn _add_sink_app {parent:int | parent >= ~1}{node:nat} (parent: int parent, node: int node, kind: int): bool = let
  val @(node_id, node_id_len) = _node_id(node)
  val @(parent_id, parent_id_len) = _container_parent_id(parent)
  val @(node_frozen, node_bytes) = $A.freeze<byte>(node_id)
  val @(parent_frozen, parent_bytes) = $A.freeze<byte>(parent_id)
  val made = outside_sink_app_element(node_bytes, node_id_len, parent_bytes, parent_id_len, kind)
  val () = release_bytes(parent_frozen, parent_bytes)
in let val () = release_bytes(node_frozen, node_bytes) in made end end

(* Element id's text: data[offset, offset + text_len) decoded *)
fn _set_decoded {doc_location,id_location,data_location:agz}{id_len:pos | id_len < 256}{data_size:pos}{offset,text_len:nat | offset + text_len <= data_size; text_len < 65536; text_len > 0}
  (doc: !$D.document(doc_location), id_bytes: !$A.borrow(byte, id_location, id_len), id_len: int id_len,
   data: !$A.borrow(byte, data_location, data_size), offset: int offset, text_len: int text_len): void = let
  val buf = $A.alloc<byte>(text_len)
  val decoded_len = decode_text(data, offset, text_len, buf)
  val @(text_frozen, text_bytes) = $A.freeze<byte>(buf)
  val () = $D.set_text(doc, id_bytes, id_len, text_bytes, 0, decoded_len)
in release_bytes(text_frozen, text_bytes) end

(* A content node's text: data[offset, offset + text_len), its character
   references decoded *)
fn _node_text {doc_location,l:agz}{n:pos}{node:nat}{offset,text_len:nat | offset + text_len <= n; text_len < 65536}
  (doc: !$D.document(doc_location), node: int node, data: !$A.borrow(byte, l, n), offset: int offset, text_len: int text_len): void = let
  val @(node_id, node_id_len) = _node_id(node)
  val @(id_frozen, id_bytes) = $A.freeze<byte>(node_id)
  val () = (if text_len <= 0 then $D.set_text(doc, id_bytes, node_id_len, data, offset, text_len)
    else if has_reference(data, offset, text_len) then _set_decoded(doc, id_bytes, node_id_len, data, offset, text_len)
    else $D.set_text(doc, id_bytes, node_id_len, data, offset, text_len))
in release_bytes(id_frozen, id_bytes) end

(* A content node's attribute name: data[offset, offset + value_len) *)
fn _node_attr {doc_location,l:agz}{n:pos}{node:nat}{offset,value_len:nat | offset + value_len <= n; value_len < 65536}
  (doc: !$D.document(doc_location), node: int node, name: $D.attribute, data: !$A.borrow(byte, l, n), offset: int offset, value_len: int value_len): void = let
  val @(node_id, node_id_len) = _node_id(node)
  val @(id_frozen, id_bytes) = $A.freeze<byte>(node_id)
  val () = $D.set_attr(doc, id_bytes, node_id_len, name, data, offset, value_len)
in release_bytes(id_frozen, id_bytes) end

(* A content node's attribute name: the literal value *)
fn _node_attr_literal {doc_location:agz}{node:nat}{value_len:pos | value_len < 256}
  (doc: !$D.document(doc_location), node: int node, name: $D.attribute, value: string value_len): void = let
  val value_len = g1u2i(string1_length(value))
  val value_buf = $A.alloc<byte>(value_len)
  val () = $A.write_text(value_buf, 0, $A.text_lit(value), value_len)
  val @(value_frozen, value_bytes) = $A.freeze<byte>(value_buf)
  val () = _node_attr(doc, node, name, value_bytes, 0, value_len)
in release_bytes(value_frozen, value_bytes) end

(* A content node's URL attribute name: data[offset, offset + value_len),
   set only when dom's set_url finds it a URL that runs no script *)
fn _node_url {doc_location,l:agz}{n:pos}{node:nat}{offset,value_len:nat | offset + value_len <= n; value_len < 65536}
  (doc: !$D.document(doc_location), node: int node, name: $D.url_attribute, data: !$A.borrow(byte, l, n), offset: int offset, value_len: int value_len): void = let
  val @(node_id, node_id_len) = _node_id(node)
  val @(id_frozen, id_bytes) = $A.freeze<byte>(node_id)
  val _ = $D.set_url(doc, id_bytes, node_id_len, name, data, offset, value_len)
in release_bytes(id_frozen, id_bytes) end

(* A content node's source emptied: "data:,", an empty text, until its
   image is read *)
fn _node_src_empty {doc_location:agz}{node:nat} (doc: !$D.document(doc_location), node: int node): void = let
  val @(node_id, node_id_len) = _node_id(node)
  val @(id_frozen, id_bytes) = $A.freeze<byte>(node_id)
  val () = $D.set_url_literal(doc, id_bytes, node_id_len, $D.Src, $D.EmptyData)
in release_bytes(id_frozen, id_bytes) end

(* Get next content node index and increment counter *)
fn _next_content_node(): [node:nat] int node = let
  val node = !_content_count
  val () = !_content_count := node + 1
in node end

(* The runs of digits set upright (text-combine-upright: all, _tcy_parts)
   are scaled to their cell by the font they were laid out in: a reading
   face that arrives after the first layout (a page opened again with the
   fonts not yet loaded) leaves them scaled by the fallback's, so the
   book opened again looked different (e2e/relaunch.spec.js). Chrome lays
   them out anew when their style changes: combining switched off and on
   again, a layout between, makes them as the face now there makes them *)
fn _tcy_refit (): void =
  if ~_is_vertical() then ()
  else let
    val () = ui_text("style-tcy", ".caf.vertical .tcy,.caf.vertical-lr .tcy{text-combine-upright:none}")
    val () = _measure_literal("page")
    val () = ui_clear("style-tcy")
  in _measure_literal("page") end

(* ASCII digits and letters: text parts are found among them *)
fn _is_digit (code: int): bool = code >= 48 && code <= 57
fn _is_letter (code: int): bool = (code >= 65 && code <= 90) || (code >= 97 && code <= 122)

(* The end of the run of ASCII digits that begins at data[offset + at] *)
fun _digit_run_end {l:agz}{n:pos}{offset,text_len:nat | offset + text_len <= n}{at:nat | at <= text_len} .<text_len - at>.
  (data: !$A.borrow(byte, l, n), offset: int offset, text_len: int text_len, at: int at): [stop:nat | at <= stop; stop <= text_len] int stop =
  if at >= text_len then at
  else if _is_digit(byte2int0($A.read<byte>(data, offset + at))) then _digit_run_end(data, offset, text_len, at + 1)
  else at

(* Where a character reference that begins at data[offset + at] (an
   ampersand) ends: after its semicolon when there is one within 32
   bytes, else after the ampersand *)
fun _reference_end {l:agz}{n:pos}{offset,text_len:nat | offset + text_len <= n}{at:nat | at < text_len}{reach:nat | reach <= 32} .<32 - reach>.
  (data: !$A.borrow(byte, l, n), offset: int offset, text_len: int text_len, at: int at, reach: int reach): [stop:nat | at < stop; stop <= text_len] int stop =
  if at + 1 + reach >= text_len then at + 1
  else if reach >= 32 then at + 1
  else if byte2int0($A.read<byte>(data, offset + at + 1 + reach)) = 59 then at + 2 + reach
  else _reference_end(data, offset, text_len, at, reach + 1)

(* The first run of one or two ASCII digits at or after data[offset + at]
   that is not part of a Latin word (JLREQ: a short number stands upright
   as one cell, tate-chu-yoko; a longer number and a word are turned),
   as its start and end; both text_len when there is none. Character
   references are stepped over whole, so a digit in "&#49;" is not one *)
fun _tcy_find {l:agz}{n:pos}{offset,text_len:nat | offset + text_len <= n}{at:nat | at <= text_len} .<text_len - at>.
  (data: !$A.borrow(byte, l, n), offset: int offset, text_len: int text_len, at: int at): [start,stop:nat | start <= stop; stop <= text_len] @(int start, int stop) =
  if at >= text_len then @(text_len, text_len)
  else let
    val code = byte2int0($A.read<byte>(data, offset + at))
  in
    if code = 38 then _tcy_find(data, offset, text_len, _reference_end(data, offset, text_len, at, 0))
    else if _is_digit(code) then let
      val run_end = _digit_run_end(data, offset, text_len, at)
      val stop = (if run_end > at then run_end else at + 1): [stop:nat | at < stop; stop <= text_len] int stop
      val before_word = (if at > 0 then _is_letter(byte2int0($A.read<byte>(data, offset + at - 1))) else false): bool
      val after_word = (if stop < text_len then _is_letter(byte2int0($A.read<byte>(data, offset + stop))) else false): bool
    in
      if stop - at > 2 then _tcy_find(data, offset, text_len, stop)
      else if before_word then _tcy_find(data, offset, text_len, stop)
      else if after_word then _tcy_find(data, offset, text_len, stop)
      else @(at, stop)
    end
    else _tcy_find(data, offset, text_len, at + 1)
  end

(* A text part of content node node: the last child of its element, a
   span with the id "t" and its number and the attribute data-part, so
   that bridge counts its text as the content node's (its offsets, its
   selection and its marks), and the class tcy when it is a run of digits
   to be set upright; its text data[offset, offset + text_len) decoded *)
fn _part_add {doc_location,l:agz}{n:pos}{node:nat}{offset,text_len:nat | offset + text_len <= n; text_len < 65536; text_len > 0}
  (doc: !$D.document(doc_location), node: int node, data: !$A.borrow(byte, l, n), offset: int offset, text_len: int text_len, upright: bool): void = let
  val part = !_part_count
  val () = !_part_count := part + 1
  val @(part_id, part_id_len) = _number_id("t", part, 3)
  val @(node_id, node_id_len) = _node_id(node)
  val @(part_frozen, part_bytes) = $A.freeze<byte>(part_id)
  val @(node_frozen, node_bytes) = $A.freeze<byte>(node_id)
  val () = (if outside_sink_app_element(part_bytes, part_id_len, node_bytes, node_id_len, 0) then () else $D.add_element(doc, node_bytes, node_id_len, part_bytes, part_id_len, $D.Span))
  val () = release_bytes(node_frozen, node_bytes)
  val marker = $A.alloc<byte>(1)
  val () = $A.set<byte>(marker, 0, $A.int2byte(49))
  val @(marker_frozen, marker_bytes) = $A.freeze<byte>(marker)
  val () = $D.set_attr(doc, part_bytes, part_id_len, $D.Data("part"), marker_bytes, 0, 1)
  val () = release_bytes(marker_frozen, marker_bytes)
  val () = (if upright then let
      val class_buf = $A.alloc<byte>(3)
      val () = $A.write_text(class_buf, 0, $A.text_lit("tcy"), 3)
      val @(class_frozen, class_bytes) = $A.freeze<byte>(class_buf)
      val () = $D.set_attr(doc, part_bytes, part_id_len, $D.Class, class_bytes, 0, 3)
    in release_bytes(class_frozen, class_bytes) end else ())
  val () = (if has_reference(data, offset, text_len) then _set_decoded(doc, part_bytes, part_id_len, data, offset, text_len)
    else $D.set_text(doc, part_bytes, part_id_len, data, offset, text_len))
in release_bytes(part_frozen, part_bytes) end

(* Content node node's text data[offset, offset + text_len), as parts:
   the text between the runs of digits, and each run *)
fun _tcy_parts {doc_location,l:agz}{n:pos}{node:nat}{offset,text_len:nat | offset + text_len <= n; text_len < 65536}{from:nat | from <= text_len} .<text_len - from>.
  (doc: !$D.document(doc_location), node: int node, data: !$A.borrow(byte, l, n), offset: int offset, text_len: int text_len, from: int from): void =
  if from >= text_len then ()
  else let
    val @(start, stop) = _tcy_find(data, offset, text_len, from)
    val () = (if start > from then _part_add(doc, node, data, offset + from, start - from, false) else ())
    val () = (if stop > start then _part_add(doc, node, data, offset + start, stop - start, true) else ())
  in if stop <= from then () else _tcy_parts(doc, node, data, offset, text_len, stop) end

(* Content node node's text: when the book is set vertically and the text
   holds runs of one or two digits, in parts (the digits upright, one cell
   each: JLREQ's rule, written by the stylesheet's .tcy); else as it is.
   The content node, its number and its offsets are the same either way *)
fn _text_into {doc_location,l:agz}{n:pos}{node:nat}{offset,text_len:nat | offset + text_len <= n; text_len < 65536}
  (doc: !$D.document(doc_location), node: int node, data: !$A.borrow(byte, l, n), offset: int offset, text_len: int text_len): void =
  if ~_is_vertical() then _node_text(doc, node, data, offset, text_len)
  else let
    val @(start, _) = _tcy_find(data, offset, text_len, 0)
  in
    if start < text_len then _tcy_parts(doc, node, data, offset, text_len, 0)
    else _node_text(doc, node, data, offset, text_len)
  end

(* Text data[offset, offset + text_len) as spans, the last children of content node
   parent: one span per piece under 64 KiB (a text op's limit), split
   where white space is, else where a UTF-8 character starts. The pieces
   of a text of 64 KiB or more are class run, shown as blocks (style.bats):
   Chrome draws the one inline run of a paragraph across its columns in
   time that grows with the square of the columns (a megabyte of one word
   at 390 px: 17 s a frame; the same text as blocks of 64 KiB: 1 s), so no
   run is longer than one piece (#423) *)
(* A cut text's later pieces are held back (run-later) from node content_held_from() on and shown together in one slice; _slice_budget: the nodes a
   slice makes (keyword: pieces-held) *)
val _slice_budget = ref<int>(~1)

(* The cut texts of the chapter shown, the last first: each one's first content node and how many pieces it has (keyword: pieces-held) *)
datavtype cut_texts(int) =
  | cut_texts_nil(0) of ()
  | {count:nat}{first:nat}{pieces:pos} cut_texts_cons(count + 1) of (int first, int pieces, cut_texts(count))

fun cut_texts_free {count:nat} .<count>. (texts: cut_texts(count)): void =
  case+ texts of
  | ~cut_texts_nil() => ()
  | ~cut_texts_cons(_, _, rest) => cut_texts_free(rest)

datavtype cut_texts_cell = {count:nat} CutTextsCell of cut_texts(count)

val _cut_texts = ref<cut_texts_cell>(CutTextsCell(cut_texts_nil()))

fn _cut_texts_take (): cut_texts_cell = let
  var cell: cut_texts_cell = CutTextsCell(cut_texts_nil())
  val () = ref_exch_elt<cut_texts_cell>(_cut_texts, cell)
in cell end

fn _cut_texts_put (new_cell: cut_texts_cell): void = let
  var cell: cut_texts_cell = new_cell
  val () = ref_exch_elt<cut_texts_cell>(_cut_texts, cell)
  val+ ~CutTextsCell(old) = cell
in cut_texts_free(old) end

(* The first slice of a chapter, in content nodes: it fills a screen with room to spare (keyword: render-slice) *)
#define SLICE_FIRST_NODES 120

(* Places in the chapter's top level, SLICE_FIRST_NODES content nodes or more apart, the last first: a content node and how many elements
   the top level has before it (keyword: rest-held) *)
datavtype child_marks(int) =
  | child_marks_nil(0) of ()
  | {count:nat} child_marks_cons(count + 1) of (Int, Int, child_marks(count))

fun child_marks_free {count:nat} .<count>. (marks: child_marks(count)): void =
  case+ marks of
  | ~child_marks_nil() => ()
  | ~child_marks_cons(_, _, rest) => child_marks_free(rest)

datavtype child_marks_cell = {count:nat} ChildMarksCell of child_marks(count)

val _child_marks = ref<child_marks_cell>(ChildMarksCell(child_marks_nil()))
val _child_marked = ref<Int>(0)
val _child_count = ref<Int>(0)

fn _child_marks_take (): child_marks_cell = let
  var cell: child_marks_cell = ChildMarksCell(child_marks_nil())
  val () = ref_exch_elt<child_marks_cell>(_child_marks, cell)
in cell end

fn _child_marks_put (new_cell: child_marks_cell): void = let
  var cell: child_marks_cell = new_cell
  val () = ref_exch_elt<child_marks_cell>(_child_marks, cell)
  val+ ~ChildMarksCell(old) = cell
in child_marks_free(old) end

(* A child of the body is to be made from content node node on *)
fn _child_mark (node: Int): void =
  (* a fixed page is never held back: nothing is kept of it, nor of the page beside it (keyword: spread-in-place) *)
  if _is_fixed() then ()
  else if node - !_child_marked < SLICE_FIRST_NODES then ()
  else let
    val () = !_child_marked := node
    val+ ~ChildMarksCell(rest) = _child_marks_take()
  in _child_marks_put(ChildMarksCell(child_marks_cons(node, !_child_count, rest))) end

(* The first mark at content node wanted or after it, as its node and its count of elements; -1 and 0 when none is *)
fun _child_mark_at {count:nat} .<count>. (marks: !child_marks(count), wanted: Int, node: Int, children: Int): @(Int, Int) =
  case+ marks of
  | child_marks_nil() => @(node, children)
  | child_marks_cons(marked, before, rest) => if marked < wanted then @(node, children) else _child_mark_at(rest, wanted, marked, before)

(* The pieces of one cut text from content node from on are held back, or shown *)
fun _pieces_class {doc_location:agz}{node,left:nat} .<left>.
  (doc: !$D.document(doc_location), node: int node, left: int left, from: Int, held: bool): void =
  if left <= 0 then ()
  else let
    val () = (if node < from then () else if held then _node_attr_literal(doc, node, $D.Class, "run-later") else _node_attr_literal(doc, node, $D.Class, "run"))
  in _pieces_class(doc, node + 1, left - 1, from, held) end

fun _cut_texts_class {doc_location:agz}{count:nat} .<count>.
  (doc: !$D.document(doc_location), texts: !cut_texts(count), from: Int, held: bool): void =
  case+ texts of
  | cut_texts_nil() => ()
  | cut_texts_cons(first, pieces, rest) => let
      val () = _pieces_class(doc, first, pieces, from, held)
    in _cut_texts_class(doc, rest, from, held) end

(* Every cut text's pieces from content node from on, held back or shown in one flush, so one change of style *)
fn _pieces_from (from: Int, held: bool): void = let
  val cell = _cut_texts_take()
  val+ @CutTextsCell(texts) = cell
  val doc = $D.open_document($A.text_lit("bats-root"), 9)
  val () = _cut_texts_class(doc, texts, from, held)
  val () = $D.destroy(doc)
  prval () = fold@(cell)
in _cut_texts_put(cell) end

(* The first piece at content node anchor or after it, -1 when none is *)
fun _piece_at {count:nat} .<count>. (texts: !cut_texts(count), anchor: Int, found: Int): Int =
  case+ texts of
  | cut_texts_nil() => found
  | cut_texts_cons(first, pieces, rest) =>
    if anchor <= first then _piece_at(rest, anchor, first)
    else if anchor < first + pieces then anchor
    else found

(* The last piece of the chapter, -1 when it has none *)
fn _piece_last {count:nat} (texts: !cut_texts(count)): Int =
  case+ texts of
  | cut_texts_nil() => ~1
  | cut_texts_cons(first, pieces, _) => first + pieces - 1

(* The pieces after the one the place is in (content node anchor) are held back: the first of them, -1 when none is (keyword: pieces-held) *)
fn _pieces_hold (anchor: Int): Int = let
  val cell = _cut_texts_take()
  val+ @CutTextsCell(texts) = cell
  val shown = _piece_at(texts, anchor, ~1)
  val last = _piece_last(texts)
  prval () = fold@(cell)
  val () = _cut_texts_put(cell)
in
  if shown < 0 || shown >= last then ~1
  else let
    val () = _pieces_from(shown + 1, true)
  in shown + 1 end
end

(* The chapter's children a first slice after the place and further are held back, by one rule of style-held whatever their number: the first
   content node held, -1 when none is (keyword: rest-held). A rule by position is matched once a child; one by a sibling is not (quire#1534) *)
fn _children_hold (anchor: Int): Int = let
  val cell = _child_marks_take()
  val+ @ChildMarksCell(marks) = cell
  val @(node, children) = _child_mark_at(marks, anchor + SLICE_FIRST_NODES, ~1, 0)
  prval () = fold@(cell)
  val () = _child_marks_put(cell)
in
  if node < 0 then ~1
  else let
    val buf = $A.alloc<byte>(128)
    val offset = _put(buf, 0, ":is(.caf,.caf [data-book-element='body'])>:nth-child(n+")
    val offset = $S.int_to_str(buf, offset, 128, children + 1)
    val offset = _put(buf, offset, "){display:none!important}")
    val () = ui_text_buf("style-held", buf, offset)
  in node end
end

(* What of the chapter comes after the place (content node anchor) is held back, so a layout anew shows the place first (keyword: rest-held) *)
fn _rest_hold (anchor: Int): void =
  if anchor < 0 then ()
  else let
    val piece = _pieces_hold(anchor)
    val child = _children_hold(anchor)
  in content_held_set(if piece < 0 then child else if child < 0 then piece else if piece < child then piece else child) end

(* What is held back is shown, all in one change of style, so the browser lays the chapter out once for it (keyword: rest-held) *)
fn _held_show (): void = let
  val () = _pieces_from(content_held_from(), false)
  val () = ui_clear("style-held")
in content_held_set(~1) end

fun _text_spans {doc_location,l:agz}{n:pos}{cs:$A.cells}{parent:int | parent >= ~1}{offset,text_len:nat | offset + text_len <= n} .<text_len>.
  (taken: TEXT_TAKEN(cs, n) | doc: !$D.document(doc_location), data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), parent: int parent, offset: int offset, text_len: int text_len, split: bool, later: bool)
  : [count:pos] (PIECES(cs, offset, text_len, count) | int count) = let
  val node = _next_content_node()
  val () = (if _add_sink_app(parent, node, 0) then () else _add_node(doc, parent, node, $D.Span))
in
  if text_len < 65536 then let
    val () = (if later then _node_attr_literal(doc, node, $D.Class, "run-later") else if split then _node_attr_literal(doc, node, $D.Class, "run") else ())
    val () = _text_into(doc, node, data, offset, text_len)
  in (PIECES_last() | 1) end
  else let
    val (cut_proof | cut) = cut_find(bytes, offset, text_len)
    val () = !_chapter_cut := true
    (* the pieces after this one are held back when a slice makes it and none are held yet (keyword: pieces-held) *)
    val held = (if later then false else if !_slice_budget < 0 then false else content_held_from() < 0): bool
    val () = (if later then _node_attr_literal(doc, node, $D.Class, "run-later") else _node_attr_literal(doc, node, $D.Class, "run"))
    val () = _text_into(doc, node, data, offset, cut)
    val (rest | count) = _text_spans(taken | doc, data, bytes, parent, offset + cut, text_len - cut, true, later || held)
    val () = (if held then content_held_set(node + 1) else ())
  in (PIECES_more(cut_proof, rest) | count + 1) end
end

(* A text shown as its pieces *)
fn _text_shown {doc_location,l:agz}{n:pos}{cs:$A.cells}{parent:int | parent >= ~1}{offset,text_len:nat | offset + text_len <= n}
  (taken: TEXT_TAKEN(cs, n) | doc: !$D.document(doc_location), data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), parent: int parent, offset: int offset, text_len: int text_len): void = let
  val first = !_content_count
  val (_ | count) = _text_spans(taken | doc, data, bytes, parent, offset, text_len, false, false)
in
  if count <= 1 then ()
  (* as _child_mark's (keyword: spread-in-place) *)
  else if _is_fixed() then ()
  else let
    val+ ~CutTextsCell(rest) = _cut_texts_take()
  in _cut_texts_put(CutTextsCell(cut_texts_cons(first, count, rest))) end
end

(* Whether data[offset + i, offset + text_len) is all white space *)
fun _blank {l:agz}{n:pos}{offset,text_len:nat | offset + text_len <= n}{i:nat | i <= text_len} .<text_len - i>.
  (data: !$A.borrow(byte, l, n), offset: int offset, text_len: int text_len, i: int i): bool =
  if i >= text_len then true
  else if byte2int0($A.read<byte>(data, offset + i)) > 32 then false
  else _blank(data, offset, text_len, i + 1)

(* Takes count numbers *)
fun _take_nodes {count:nat} .<count>. (count: int count): void =
  if count <= 0 then () else let val _ = _next_content_node() in _take_nodes(count - 1) end

(* The numbers _text_spans would give text of text_len bytes, taken: as
   many as pieces_find counts (it stepped by 65533 here and by cut_find
   there, so a text of 131069 or 131070 spaces was numbered two ways, #568) *)
fn _skip_spans {l:agz}{n:pos}{cs:$A.cells}{offset,text_len:nat | offset + text_len <= n}
  (taken: TEXT_TAKEN(cs, n) | bytes: !$A.cborrow(l, n, cs), offset: int offset, text_len: int text_len): void = let
  val (_ | count) = pieces_find(bytes, offset, text_len)
in _take_nodes(count) end

(* The tag an XHTML element is shown as: itself when it is one quire
   shows, a span for a, b, i, u and s, and a div for anything else *)
fn _tag_of
  {l:agz}{n:pos}{name_offset,name_len:nat | name_offset + name_len <= n}
  (data: !$A.borrow(byte, l, n), name_offset: int name_offset, name_len: int name_len): $D.tag = let
  fn is {pattern_len:pos} (data: !$A.borrow(byte, l, n), pattern: &(@[char][pattern_len]), pattern_len: int pattern_len): bool =
    xml_name_eq(data, name_offset, name_len, pattern, pattern_len)
  var p_ = @[char][1]('p')
  var h1 = @[char][2]('h', '1')
  var h2 = @[char][2]('h', '2')
  var h3 = @[char][2]('h', '3')
  var h4 = @[char][2]('h', '4')
  var h5 = @[char][2]('h', '5')
  var h6 = @[char][2]('h', '6')
  var span = @[char][4]('s', 'p', 'a', 'n')
  var em = @[char][2]('e', 'm')
  var strong = @[char][6]('s', 't', 'r', 'o', 'n', 'g')
  var blockquote = @[char][10]('b', 'l', 'o', 'c', 'k', 'q', 'u', 'o', 't', 'e')
  var pre = @[char][3]('p', 'r', 'e')
  var code = @[char][4]('c', 'o', 'd', 'e')
  var ul = @[char][2]('u', 'l')
  var ol = @[char][2]('o', 'l')
  var li = @[char][2]('l', 'i')
  var section = @[char][7]('s', 'e', 'c', 't', 'i', 'o', 'n')
  var article = @[char][7]('a', 'r', 't', 'i', 'c', 'l', 'e')
  var small = @[char][5]('s', 'm', 'a', 'l', 'l')
  var mark = @[char][4]('m', 'a', 'r', 'k')
  var del = @[char][3]('d', 'e', 'l')
  var ins = @[char][3]('i', 'n', 's')
  var sub = @[char][3]('s', 'u', 'b')
  var sup = @[char][3]('s', 'u', 'p')
  var a_ = @[char][1]('a')
  var b_ = @[char][1]('b')
  var i_ = @[char][1]('i')
  var u_ = @[char][1]('u')
  var s_ = @[char][1]('s')
  var figure = @[char][6]('f', 'i', 'g', 'u', 'r', 'e')
  var figcaption = @[char][10]('f', 'i', 'g', 'c', 'a', 'p', 't', 'i', 'o', 'n')
  var table = @[char][5]('t', 'a', 'b', 'l', 'e')
  var tr = @[char][2]('t', 'r')
  var td = @[char][2]('t', 'd')
  var th = @[char][2]('t', 'h')
  var thead = @[char][5]('t', 'h', 'e', 'a', 'd')
  var tbody = @[char][5]('t', 'b', 'o', 'd', 'y')
  var q_ = @[char][1]('q')
  var cite = @[char][4]('c', 'i', 't', 'e')
  var abbr = @[char][4]('a', 'b', 'b', 'r')
  var kbd = @[char][3]('k', 'b', 'd')
  var dl = @[char][2]('d', 'l')
  var dt = @[char][2]('d', 't')
  var dd = @[char][2]('d', 'd')
  var caption = @[char][7]('c', 'a', 'p', 't', 'i', 'o', 'n')
  var tfoot = @[char][5]('t', 'f', 'o', 'o', 't')
  var samp = @[char][4]('s', 'a', 'm', 'p')
  var var_ = @[char][3]('v', 'a', 'r')
  var big = @[char][3]('b', 'i', 'g')
  var ruby = @[char][4]('r', 'u', 'b', 'y')
  var ruby_base = @[char][2]('r', 'b')
  var ruby_text = @[char][2]('r', 't')
  var ruby_text_container = @[char][3]('r', 't', 'c')
  var ruby_parenthesis = @[char][2]('r', 'p')
  var audio = @[char][5]('a', 'u', 'd', 'i', 'o')
  var video = @[char][5]('v', 'i', 'd', 'e', 'o')
  var source = @[char][6]('s', 'o', 'u', 'r', 'c', 'e')
in
  if is(data, p_, 1) then $D.P
  else if is(data, h1, 2) then $D.H1 else if is(data, h2, 2) then $D.H2
  else if is(data, h3, 2) then $D.H3 else if is(data, h4, 2) then $D.H4
  else if is(data, h5, 2) then $D.H5 else if is(data, h6, 2) then $D.H6
  else if is(data, span, 4) then $D.Span else if is(data, em, 2) then $D.Em
  else if is(data, strong, 6) then $D.Strong else if is(data, blockquote, 10) then $D.Blockquote
  else if is(data, pre, 3) then $D.Pre else if is(data, code, 4) then $D.Code
  else if is(data, ul, 2) then $D.Ul else if is(data, ol, 2) then $D.Ol
  else if is(data, li, 2) then $D.Li else if is(data, section, 7) then $D.Section
  else if is(data, article, 7) then $D.Article else if is(data, small, 5) then $D.Small
  else if is(data, mark, 4) then $D.Mark else if is(data, del, 3) then $D.Del
  else if is(data, ins, 3) then $D.Ins else if is(data, sub, 3) then $D.Sub
  else if is(data, sup, 3) then $D.Sup
  else if is(data, a_, 1) then $D.A else if is(data, b_, 1) then $D.B
  else if is(data, i_, 1) then $D.I else if is(data, u_, 1) then $D.U
  else if is(data, s_, 1) then $D.S
  else if is(data, q_, 1) then $D.Q else if is(data, cite, 4) then $D.Cite
  else if is(data, abbr, 4) then $D.Abbr else if is(data, kbd, 3) then $D.Kbd
  else if is(data, dl, 2) then $D.Dl else if is(data, dt, 2) then $D.Dt
  else if is(data, dd, 2) then $D.Dd else if is(data, caption, 7) then $D.Caption
  else if is(data, tfoot, 5) then $D.Tfoot else if is(data, samp, 4) then $D.Samp
  else if is(data, var_, 3) then $D.Var else if is(data, big, 3) then $D.Span
  else if is(data, figure, 6) then $D.Figure else if is(data, figcaption, 10) then $D.Figcaption
  else if is(data, table, 5) then $D.Table else if is(data, tr, 2) then $D.Tr
  else if is(data, td, 2) then $D.Td else if is(data, th, 2) then $D.Th
  else if is(data, thead, 5) then $D.Thead else if is(data, tbody, 5) then $D.Tbody
  (* a ruby keeps its parts, so its annotations sit over its base *)
  else if is(data, ruby, 4) then $D.Ruby else if is(data, ruby_base, 2) then $D.Rb
  else if is(data, ruby_text, 2) then $D.Rt else if is(data, ruby_text_container, 3) then $D.Rtc
  else if is(data, ruby_parenthesis, 2) then $D.Rp
  else if is(data, audio, 5) then $D.Audio
  else if is(data, video, 5) then $D.Video
  else if is(data, source, 6) then $D.Source
  else $D.Div
end

(* Whether a chapter of the open book has shown a ruby: the settings'
   Ruby row is offered from then on *)
val _ruby_seen = ref<bool>(false)

(* A ruby rendered: the Ruby row shown, the first time *)
fn _ruby_mark (): void =
  if !_ruby_seen then ()
  else let
    val () = !_ruby_seen := true
  in ui_show("ruby-row", true) end

(* A book opens: the Ruby row waits for its first ruby *)
#pub fn reader_ruby_forget (): void
implement reader_ruby_forget () = let
  val () = !_ruby_seen := false
in ui_show("ruby-row", false) end

(* The fragment a jump leads to: the id of an element of the chapter
   loading; its content node is found as the chapter is rendered, and is that of the chapter in the page until another takes it: a jump
   whose chapter is still in the page reads its own, whatever was asked for since (keyword: load-superseded, quire#1542) *)
datavtype fragment =
  | {l:agz}{n,id_len:pos | id_len < n} FragmentSome of ($A.arr(byte, l, n), int id_len)
  | FragmentNone of ()

val _fragment = ref<fragment>(FragmentNone())
val _fragment_node = ref<Int>(~1)

fn _fragment_free (fragment: fragment): void =
  case+ fragment of
  | ~FragmentSome(id, _) => $A.free<byte>(id)
  | ~FragmentNone() => ()

fn _fragment_take (): fragment = let
  var cell: fragment = FragmentNone()
  val () = ref_exch_elt<fragment>(_fragment, cell)
in cell end

fn _fragment_put (fragment: fragment): void = let
  var cell: fragment = fragment
  val () = ref_exch_elt<fragment>(_fragment, cell)
in _fragment_free(cell) end

(* Whether a load is to find a fragment: its content node is found only by
   a render (keyword: layout-held) *)
fn _fragment_asked (): bool = let
  val fragment = _fragment_take()
  val asked = (case+ fragment of FragmentSome(_, _) => true | FragmentNone() => false): bool
in let val () = _fragment_put(fragment) in asked end end

(* target[j, id_len) := source[j, id_len) *)
fun _fragment_duplicate {source_location,target_location:agz}{source_size,target_size:pos}{id_len:nat | id_len <= source_size; id_len <= target_size}{j:nat | j <= id_len} .<id_len - j>.
  (source: !$A.arr(byte, source_location, source_size), target: !$A.arr(byte, target_location, target_size), id_len: int id_len, j: int j): void =
  if j >= id_len then ()
  else let
    val () = $A.set<byte>(target, j, $A.get<byte>(source, j))
  in _fragment_duplicate(source, target, id_len, j + 1) end

(* Whether data[offset, offset + id_len) is id[0, id_len) *)
fun _same {data_location,id_location:agz}{data_size:pos}{id_size:pos}{offset,id_len:nat | offset + id_len <= data_size; id_len <= id_size}{i:nat | i <= id_len} .<id_len - i>.
  (data: !$A.borrow(byte, data_location, data_size), offset: int offset, id: !$A.arr(byte, id_location, id_size), id_len: int id_len, i: int i): bool =
  if i >= id_len then true
  else if byte2int0($A.read<byte>(data, offset + i)) <> byte2int0($A.get<byte>(id, i)) then false
  else _same(data, offset, id, id_len, i + 1)

(* Notes a content node as the fragment's, when its id is the fragment *)
fn _fragment_check {l:agz}{n:pos}{attr_count:nat}{node:nat}
  (data: !$A.borrow(byte, l, n), attrs: !$X.xml_attr_list(n, attr_count), fragment: !fragment, node: int node): void =
  case+ fragment of
  | FragmentNone() => ()
  | FragmentSome(id, id_len) => let
      var _attr_id = @[char][2]('i', 'd')
    in
      case+ find_attr(data, attrs, _attr_id, 2) of
      | ~xspan_at(start, span_len) =>
        if span_len <> id_len then ()
        else if _same(data, start, id, span_len, 0) then (if !_fragment_node < 0 then !_fragment_node := node else ())
        else ()
      | ~xspan_none() => ()
    end

(* The index just past the '>' that ends the tag whose inside begins at
   data[position]; n when there is none. A '>' inside a quoted value does not end it *)
fun _svg_tag_end {l:agz}{n:pos}{position:nat | position < n} .<n - position>.
  (data: !$A.borrow(byte, l, n), n: int n, position: int position, quote: int): [after:int | position < after; after <= n] int after = let
  val c = byte2int0($A.read<byte>(data, position))
in
  if position + 1 >= n then n
  else if quote > 0 then (if c = quote then _svg_tag_end(data, n, position + 1, 0) else _svg_tag_end(data, n, position + 1, quote))
  else if c = 34 || c = 39 then _svg_tag_end(data, n, position + 1, c)
  else if c = 62 then position + 1
  else _svg_tag_end(data, n, position + 1, 0)
end

(* The index just past the first run of the three bytes first, second, third
   at or after position; n when there is none *)
fun _svg_past_three {l:agz}{n:pos}{position:nat | position < n} .<n - position>.
  (data: !$A.borrow(byte, l, n), n: int n, position: int position, first: int, second: int, third: int): [after:int | position < after; after <= n] int after =
  if position + 3 > n then n
  else if byte2int0($A.read<byte>(data, position)) = first
    && byte2int0($A.read<byte>(data, position + 1)) = second
    && byte2int0($A.read<byte>(data, position + 2)) = third then position + 3
  else if position + 1 >= n then n
  else _svg_past_three(data, n, position + 1, first, second, third)

(* The same for two bytes *)
fun _svg_past_two {l:agz}{n:pos}{position:nat | position < n} .<n - position>.
  (data: !$A.borrow(byte, l, n), n: int n, position: int position, first: int, second: int): [after:int | position < after; after <= n] int after =
  if position + 2 > n then n
  else if byte2int0($A.read<byte>(data, position)) = first
    && byte2int0($A.read<byte>(data, position + 1)) = second then position + 2
  else if position + 1 >= n then n
  else _svg_past_two(data, n, position + 1, first, second)

(* Whether data[position, position + 3) is "svg" and ends the name *)
fn _svg_named {l:agz}{n:pos}{position:nat | position + 4 <= n}
  (data: !$A.borrow(byte, l, n), position: int position): bool = let
  val after = byte2int0($A.read<byte>(data, position + 3))
in
  byte2int0($A.read<byte>(data, position)) = 115
  && byte2int0($A.read<byte>(data, position + 1)) = 118
  && byte2int0($A.read<byte>(data, position + 2)) = 103
  && (after = 62 || after = 47 || after = 32 || after = 9 || after = 10 || after = 13)
end

(* The index just past the end of the svg element whose "<" is data[position],
   depth the svg elements open so far; ~1 when it is not closed. Comments,
   CDATA sections, processing instructions and quoted values are passed
   over, so a "</svg>" in one does not end it *)
fun _svg_end {l:agz}{n:pos}{position:nat | position <= n} .<n - position>.
  (data: !$A.borrow(byte, l, n), n: int n, position: int position, depth: int): [after:int | after >= ~1; after <= n] int after =
  if position >= n then ~1
  else if byte2int0($A.read<byte>(data, position)) <> 60 then _svg_end(data, n, position + 1, depth)
  else if position + 2 >= n then ~1
  else let
    val next = byte2int0($A.read<byte>(data, position + 1))
  in
    if next = 33 then let
      val second = byte2int0($A.read<byte>(data, position + 2))
    in
      if second = 45 then (if position + 4 >= n then ~1 else _svg_end(data, n, _svg_past_three(data, n, position + 4, 45, 45, 62), depth))
      else if second = 91 then (if position + 9 >= n then ~1 else _svg_end(data, n, _svg_past_three(data, n, position + 9, 93, 93, 62), depth))
      else _svg_end(data, n, _svg_tag_end(data, n, position + 2, 0), depth)
    end
    else if next = 63 then _svg_end(data, n, _svg_past_two(data, n, position + 2, 63, 62), depth)
    else if next = 47 then let
      val after = _svg_tag_end(data, n, position + 2, 0)
    in
      if position + 6 <= n && _svg_named(data, position + 2) then
        (if depth <= 1 then after else _svg_end(data, n, after, depth - 1))
      else _svg_end(data, n, after, depth)
    end
    else let
      val after = _svg_tag_end(data, n, position + 1, 0)
      val self_closing = byte2int0($A.read<byte>(data, after - 2)) = 47
    in
      if position + 5 <= n && _svg_named(data, position + 1) then
        (if self_closing then (if depth = 0 then after else _svg_end(data, n, after, depth))
         else _svg_end(data, n, after, depth + 1))
      else _svg_end(data, n, after, depth)
    end
  end

(* Whether data[position, position + 6) is "<image" and ends the name:
   the svg that holds one is not drawn as a picture of its own, since the
   picture it names is a part of the book that a picture of the svg's
   bytes could not reach *)
fun _svg_has_image {l:agz}{n:pos}{stop:nat | stop <= n}{position:nat | position <= stop} .<stop - position>.
  (data: !$A.borrow(byte, l, n), stop: int stop, position: int position): bool =
  if position + 7 > stop then false
  else if byte2int0($A.read<byte>(data, position)) = 60
    && byte2int0($A.read<byte>(data, position + 1)) = 105
    && byte2int0($A.read<byte>(data, position + 2)) = 109
    && byte2int0($A.read<byte>(data, position + 3)) = 97
    && byte2int0($A.read<byte>(data, position + 4)) = 103
    && byte2int0($A.read<byte>(data, position + 5)) = 101
    && (let val after = byte2int0($A.read<byte>(data, position + 6)) in after = 62 || after = 47 || after = 32 || after = 9 || after = 10 || after = 13 end) then true
  else _svg_has_image(data, stop, position + 1)

(* The svg elements being drawn: one inside another is a part of the
   picture, not a picture *)
val _svg_inside = ref<int>(0)

(* The index just past the svg element whose name is data[name_offset, name_offset + 3), when it is
   drawn as a picture: closed, under 512 KiB, and holding no <image>; else ~1 *)
fn _svg_extent {l:agz}{n:pos}{name_offset:nat | name_offset + 3 <= n}
  (data: !$A.borrow(byte, l, n), n: int n, name_offset: int name_offset): [after:int | after >= ~1; after <= n; after == ~1 || after >= name_offset + 3] int after =
  if !_svg_inside > 0 then ~1
  else if name_offset < 1 then ~1
  else let
    val after = _svg_end(data, n, name_offset - 1, 0)
  in
    if after < name_offset + 3 then ~1
    else if after - name_offset > 524288 then ~1
    else if _svg_has_image(data, after, name_offset) then ~1
    else after
  end

(* Which file of an audio or video element: its own src, a video's poster, or the src of a
   <source> of it (quire#450) *)
datatype media_file = MediaFileSrc | MediaFilePoster | MediaFileSource

(* What a file a chapter names is for: an image, or a file of a media element *)
datatype file_kind = FileImage | FileSrc | FilePoster | FileSource

(* The <img> elements of a chapter being rendered, count of them: each one's
   content node and its src attribute, the span [src_start, src_start + src_len) of the
   chapter's n bytes *)
datavtype images(n:int, int) =
  | images_nil(n, 0) of ()
  | {count:nat}{node:nat}{src_start,src_len:nat | src_start + src_len <= n}
    images_cons(n, count + 1) of (int node, int src_start, int src_len, images(n, count))
  (* A link within the book: the content nodes [first_node, end_node) it covers, its
     href [src_start, src_start + src_len), found once the chapter is shown, and whether it
     is a note's reference *)
  | {count:nat}{first_node,end_node:nat}{src_start,src_len:nat | src_start + src_len <= n}
    images_link(n, count + 1) of (int first_node, int end_node, int src_start, int src_len, bool, images(n, count))
  (* An inline svg drawn as a picture: its content node, the span
     [body_start, body_end) of the element after its "<svg", and whether it
     needs the namespaces it takes from its page (svg's, xlink's) written
     into the picture's own copy *)
  | {count:nat}{node,body_start,body_end:nat | body_start <= body_end; body_end <= n}
    images_svg(n, count + 1) of (int node, int body_start, int body_end, bool, bool, images(n, count))
  (* The file of an audio or video element's, or of a <source>'s of it, src, or of a
     video's poster: the media node, which of them and the span
     [src_start, src_start + src_len) (quire#450) *)
  | {count:nat}{node:nat}{src_start,src_len:nat | src_start + src_len <= n}
    images_media(n, count + 1) of (int node, media_file, int src_start, int src_len, images(n, count))

(* The links of the chapter shown: the content nodes [first_node, end_node) each covers,
   the chapter (-1 for a link out of the book, which the browser opens)
   and fragment fragment[0, fragment_len) it leads to, and whether it is a note's
   reference (epub:type noteref, or role doc-noteref) *)
datavtype links(int) =
  | links_nil(0) of ()
  | {count:nat}{l:agz}{fragment_len:nat | fragment_len <= 2048}
    links_cons(count + 1) of (Int, Int, Int, $A.arr(byte, l, fragment_len + 1), int fragment_len, bool, links(count))

fun links_free {count:nat} .<count>. (entries: links(count)): void =
  case+ entries of
  | ~links_nil() => ()
  | ~links_cons(_, _, _, fragment, _, _, rest) => let val () = $A.free<byte>(fragment) in links_free(rest) end

datavtype links_cell = {count:nat} LinksCell of links(count)

val _links = ref<links_cell>(LinksCell(links_nil()))

fn _links_take (): links_cell = let
  var cell: links_cell = LinksCell(links_nil())
  val () = ref_exch_elt<links_cell>(_links, cell)
in cell end

fn _links_put (new_cell: links_cell): void = let
  var cell: links_cell = new_cell
  val () = ref_exch_elt<links_cell>(_links, cell)
  val+ ~LinksCell(old) = cell
in links_free(old) end

(* The entries of the content nodes before limit; the others are given up (keyword: spread-in-place) *)
fun _links_below {count:nat} .<count>. (entries: links(count), limit: int): [rest:nat] links(rest) =
  case+ entries of
  | ~links_nil() => links_nil()
  | ~links_cons(first_node, end_node, chapter, fragment, fragment_len, note, rest) =>
    if first_node < limit then links_cons(first_node, end_node, chapter, fragment, fragment_len, note, _links_below(rest, limit))
    else let
      val () = $A.free<byte>(fragment)
    in _links_below(rest, limit) end

fn _links_push {l:agz}{fragment_len:nat | fragment_len <= 2048} (first_node: Int, end_node: Int, chapter: Int, fragment: $A.arr(byte, l, fragment_len + 1), fragment_len: int fragment_len, note: bool): void = let
  val+ ~LinksCell(rest) = _links_take()
in _links_put(LinksCell(links_cons(first_node, end_node, chapter, fragment, fragment_len, note, rest))) end

(* Whether data[offset, offset + span_len) starts with pattern *)
fn _starts {l:agz}{n:pos}{offset,span_len:nat | offset + span_len <= n}{pattern_len:pos}
  (data: !$A.borrow(byte, l, n), offset: int offset, span_len: int span_len, pattern: &(@[char][pattern_len]), pattern_len: int pattern_len): bool =
  if span_len < pattern_len then false else xml_name_eq(data, offset, pattern_len, pattern, pattern_len)

(* text[at, at + len) := url[0, len) *)
fun _fragment_keep_arr {lu,lt:agz}{u,t:pos}{len,at:nat | len < u; at + len < t}{k:nat | k <= len} .<len - k>.
  (url: !$A.arr(byte, lu, u), len: int len, text: !$A.arr(byte, lt, t), at: int at, k: int k): void =
  if k >= len then ()
  else let
    val () = $A.set<byte>(text, at + k, $A.get<byte>(url, k))
  in _fragment_keep_arr(url, len, text, at, k + 1) end

(* url[0, len) := data[start, start + len) *)
fun _fragment_keep {l,lu:agz}{n:pos}{start,len:nat | start + len <= n}{k:nat | k <= len}{u:pos | len < u} .<len - k>.
  (data: !$A.borrow(byte, l, n), start: int start, len: int len, url: !$A.arr(byte, lu, u), k: int k): void =
  if k >= len then ()
  else let
    val () = $A.set<byte>(url, k, $A.read<byte>(data, start + k))
  in _fragment_keep(data, start, len, url, k + 1) end

(* An element the publisher gave a size: its step, from 10 to 60 twentieths of
   the base size, is its data-fs, which the stylesheet (style-sizes) gives
   the size of; none when step is 0 *)
fn _size_mark {doc_location:agz}{node:nat} (doc: !$D.document(doc_location), node: int node, step: int): void =
  if step < 10 then ()
  else if step > 60 then ()
  else let
    val value = $A.alloc<byte>(2)
    val () = $A.set<byte>(value, 0, $A.int2byte($AR.low_byte(48 + step / 10)))
    val () = $A.set<byte>(value, 1, $A.int2byte($AR.low_byte(48 + step % 10)))
    val @(frozen, view) = $A.freeze<byte>(value)
    val () = _node_attr(doc, node, $D.Data("fs"), view, 0, 2)
    val () = $A.drop<byte>(frozen, view)
  in $A.free<byte>($A.thaw<byte>(frozen)) end

(* A table element the publisher aligned: data-align says how (keyword: publisher alignment); an element the
   publisher hid by display:none outside @media has the class the stylesheet hides, as hidden has (keyword: publisher hidden) *)
fn _align_mark {doc_location:agz}{node:nat} (doc: !$D.document(doc_location), node: int node, marks: @(align_value, bool)): void = let
  val () = (if marks.1 then _node_attr_literal(doc, node, $D.Class, "hidden-by-book") else ())
in
  case+ marks.0 of
  | AlignNone() => ()
  | AlignLeft() => _node_attr_literal(doc, node, $D.Data("align"), "left")
  | AlignRight() => _node_attr_literal(doc, node, $D.Data("align"), "right")
  | AlignCenter() => _node_attr_literal(doc, node, $D.Data("align"), "center")
end

(* The attributes of an XHTML element that are kept on its content node:
   dir, lang (and xml:lang), title, colspan and rowspan, and hidden (as a
   class the stylesheet hides) *)
fun _pass_attrs {doc_location,l:agz}{n:pos}{attr_count:nat}{node:nat} .<attr_count>.
  (doc: !$D.document(doc_location), data: !$A.borrow(byte, l, n), attrs: !$X.xml_attr_list(n, attr_count), node: int node): void =
  case+ attrs of
  | $X.xml_attrs_nil() => ()
  | $X.xml_attrs_cons(name_offset, name_len, value_offset, value_len, rest) => let
      var _dir = @[char][3]('d', 'i', 'r')
      var _lang = @[char][4]('l', 'a', 'n', 'g')
      var _xml_lang = @[char][8]('x', 'm', 'l', ':', 'l', 'a', 'n', 'g')
      var _title = @[char][5]('t', 'i', 't', 'l', 'e')
      var _colspan = @[char][7]('c', 'o', 'l', 's', 'p', 'a', 'n')
      var _rowspan = @[char][7]('r', 'o', 'w', 's', 'p', 'a', 'n')
      var _hidden = @[char][6]('h', 'i', 'd', 'd', 'e', 'n')
      val () = (if value_len >= 65536 then ()
        else if xml_name_eq(data, name_offset, name_len, _dir, 3) then _node_attr(doc, node, $D.Dir, data, value_offset, value_len)
        else if xml_name_eq(data, name_offset, name_len, _lang, 4) then _node_attr(doc, node, $D.Lang, data, value_offset, value_len)
        else if xml_name_eq(data, name_offset, name_len, _xml_lang, 8) then _node_attr(doc, node, $D.Lang, data, value_offset, value_len)
        else if xml_name_eq(data, name_offset, name_len, _title, 5) then _node_attr(doc, node, $D.Title, data, value_offset, value_len)
        else if xml_name_eq(data, name_offset, name_len, _colspan, 7) then _node_attr(doc, node, $D.Colspan, data, value_offset, value_len)
        else if xml_name_eq(data, name_offset, name_len, _rowspan, 7) then _node_attr(doc, node, $D.Rowspan, data, value_offset, value_len)
        (* the HTML's own word for hidden content, kept (no CSS is applied) *)
        else if xml_name_eq(data, name_offset, name_len, _hidden, 6) then _node_attr_literal(doc, node, $D.Class, "hidden-by-book")
        else ())
    in _pass_attrs(doc, data, rest, node) end

(* Whether an element is a note's text: its epub:type names footnote,
   endnote or rearnote, or its role is doc-footnote or doc-endnote (a note
   is set smaller than the text it is in, #422) *)
fn _note_text {l:agz}{n:pos}{attr_count:nat}
  (data: !$A.borrow(byte, l, n), attrs: !$X.xml_attr_list(n, attr_count)): bool = let
  var _attr_type = @[char][9]('e', 'p', 'u', 'b', ':', 't', 'y', 'p', 'e')
  var _attr_role = @[char][4]('r', 'o', 'l', 'e')
  var _foot = @[char][4]('f', 'o', 'o', 't')
  var _endnote = @[char][7]('e', 'n', 'd', 'n', 'o', 't', 'e')
  var _rearnote = @[char][8]('r', 'e', 'a', 'r', 'n', 'o', 't', 'e')
  var _doc_foot = @[char][12]('d', 'o', 'c', '-', 'f', 'o', 'o', 't', 'n', 'o', 't', 'e')
  var _doc_end = @[char][11]('d', 'o', 'c', '-', 'e', 'n', 'd', 'n', 'o', 't', 'e')
  val typed = (case+ find_attr(data, attrs, _attr_type, 9) of
    | ~xspan_none() => false
    | ~xspan_at(start, span_len) =>
      if span_has(data, start, span_len, _endnote, 7) then true
      else if span_has(data, start, span_len, _rearnote, 8) then true
      else span_has(data, start, span_len, _foot, 4)): bool
in
  if typed then true
  else (case+ find_attr(data, attrs, _attr_role, 4) of
    | ~xspan_none() => false
    | ~xspan_at(start, span_len) =>
      if span_has(data, start, span_len, _doc_foot, 12) then true
      else span_has(data, start, span_len, _doc_end, 11))
end

(* Whether an <a> is a note's reference: its epub:type names noteref, or
   its role is doc-noteref *)
fn _noteref {l:agz}{n:pos}{attr_count:nat}
  (data: !$A.borrow(byte, l, n), attrs: !$X.xml_attr_list(n, attr_count)): bool = let
  var _attr_type = @[char][9]('e', 'p', 'u', 'b', ':', 't', 'y', 'p', 'e')
  var _attr_role = @[char][4]('r', 'o', 'l', 'e')
  var _noteref_type = @[char][7]('n', 'o', 't', 'e', 'r', 'e', 'f')
  var _noteref_role = @[char][7]('n', 'o', 't', 'e', 'r', 'e', 'f')
  val by_type = (case+ find_attr(data, attrs, _attr_type, 9) of
    | ~xspan_none() => false
    | ~xspan_at(start, span_len) => span_has(data, start, span_len, _noteref_type, 7)): bool
in
  if by_type then true
  else (case+ find_attr(data, attrs, _attr_role, 4) of
    | ~xspan_none() => false
    | ~xspan_at(start, span_len) => span_has(data, start, span_len, _noteref_role, 7))
end

(* An <a> element, content nodes [first_node, end_node): a link out of the book (http,
   https, mailto) is made a real one, opened in a new tab; a link within
   it is kept in found, found once the chapter is shown *)
fn _link {doc_location,l:agz}{n:pos}{attr_count:nat}{first_node,end_node:nat}{found_count:nat}
  (doc: !$D.document(doc_location), data: !$A.borrow(byte, l, n), attrs: !$X.xml_attr_list(n, attr_count),
   first_node: int first_node, end_node: int end_node, found: images(n, found_count)): [new_count:nat] images(n, new_count) = let
  var _href = @[char][4]('h', 'r', 'e', 'f')
in
  case+ find_attr(data, attrs, _href, 4) of
  | ~xspan_none() => found
  | ~xspan_at(href_start, href_len) => let
      var _http = @[char][7]('h', 't', 't', 'p', ':', '/', '/')
      var _https = @[char][8]('h', 't', 't', 'p', 's', ':', '/', '/')
      var _mailto = @[char][7]('m', 'a', 'i', 'l', 't', 'o', ':')
      val outside = (if _starts(data, href_start, href_len, _http, 7) then true
        else if _starts(data, href_start, href_len, _https, 8) then true
        else _starts(data, href_start, href_len, _mailto, 7)): bool
    in
      if outside then
        (* a link out of the book is asked about before it opens (the
           suite's pub-external-links and pub-external-links_consent):
           the page's link is no anchor to follow, its address is kept for
           the question *)
        (if href_len <= 2048 then let
           val () = _node_attr_literal(doc, first_node, $D.Role, "link")
           val () = _node_attr_literal(doc, first_node, $D.Tabindex, "0")
           val url = $A.alloc<byte>(href_len + 1)
           val () = _fragment_keep(data, href_start, href_len, url, 0)
           val () = _links_push(first_node, end_node, ~1, url, href_len, false)
         in found end
         else found)
      else let
        (* announced and reached from the keyboard as a link *)
        val () = _node_attr_literal(doc, first_node, $D.Role, "link")
        val () = _node_attr_literal(doc, first_node, $D.Tabindex, "0")
      in images_link(first_node, end_node, href_start, href_len, _noteref(data, attrs), found) end
    end
end

(* Whether data[offset + i, offset + tag_len) is letters, digits and hyphens *)
(* The book's language (its OPF's dc:language), when it is a plausible
   language tag: 1 to 35 letters, digits and hyphens *)
#pub datavtype book_lang =
  | {l:agz}{lang_len:pos | lang_len <= 35} BookLang of ($A.arr(byte, l, 35), int lang_len)
  | NoBookLang of ()

val _book_lang = ref<book_lang>(NoBookLang())

fn _book_lang_put (lang: book_lang): void = let
  var cell: book_lang = lang
  val () = ref_exch_elt<book_lang>(_book_lang, cell)
in case+ cell of ~BookLang(tag, _) => $A.free<byte>(tag) | ~NoBookLang() => () end

fn _book_lang_take (): book_lang = let
  var cell: book_lang = NoBookLang()
  val () = ref_exch_elt<book_lang>(_book_lang, cell)
in cell end

(* lang[j, lang_len) := data[offset + j, offset + lang_len) *)
fun _lang_copy {data_location,lang_location:agz}{data_size:pos}{offset,lang_len:nat | offset + lang_len <= data_size; lang_len <= 35}{j:nat | j <= lang_len} .<lang_len - j>.
  (data: !$A.borrow(byte, data_location, data_size), offset: int offset, lang: !$A.arr(byte, lang_location, 35), lang_len: int lang_len, j: int j): void =
  if j >= lang_len then ()
  else let
    val () = $A.set<byte>(lang, j, $A.read<byte>(data, offset + j))
  in _lang_copy(data, offset, lang, lang_len, j + 1) end


(* The language of the chapter shown, when its html or body says one (xml:lang, else lang): it is the
   language of the page, so of its hyphenation, and of what is said aloud and looked up there, in place
   of the book's. Cleared as each chapter is shown. *)
val _chapter_lang = ref<book_lang>(NoBookLang())

fn _chapter_lang_put (lang: book_lang): void = let
  var cell: book_lang = lang
  val () = ref_exch_elt<book_lang>(_chapter_lang, cell)
in case+ cell of ~BookLang(tag, _) => $A.free<byte>(tag) | ~NoBookLang() => () end

fn _chapter_lang_take (): book_lang = let
  var cell: book_lang = NoBookLang()
  val () = ref_exch_elt<book_lang>(_chapter_lang, cell)
in cell end

(* The language in force, the chapter's if it has one, else the book's, and whether it is the chapter's *)
fn _lang_take (): @(book_lang, bool) = let
  val chapter = _chapter_lang_take()
in
  case+ chapter of
  | @BookLang(_, _) => let prval () = fold@(chapter) in @(chapter, true) end
  | ~NoBookLang() => @(_book_lang_take(), false)
end

fn _lang_put (lang: book_lang, from_chapter: bool): void =
  if from_chapter then _chapter_lang_put(lang) else _book_lang_put(lang)

(* A language dropped *)
fn _lang_drop (lang: book_lang): void =
  case+ lang of
  | ~BookLang(tag, _) => $A.free<byte>(tag)
  | ~NoBookLang() => ()

(* Whether a language is one *)
fn _has_lang (lang: !book_lang): bool =
  case+ lang of
  | @BookLang(_, _) => let prval () = fold@(lang) in true end
  | NoBookLang() => false

(* A copy of a language *)
fn _lang_copy_of (lang: !book_lang): book_lang =
  case+ lang of
  | @BookLang(tag, tag_len) => let
      val copy = $A.alloc<byte>(35)
      fun copy_into {from_loc,to_loc:agz}{len:nat | len <= 35}{i:nat | i <= len} .<len - i>.
        (from: !$A.arr(byte, from_loc, 35), to: !$A.arr(byte, to_loc, 35), len: int len, i: int i): void =
        if i >= len then ()
        else let val () = $A.set<byte>(to, i, $A.get<byte>(from, i)) in copy_into(from, to, len, i + 1) end
      val () = copy_into(tag, copy, tag_len, 0)
      val length = tag_len
      prval () = fold@(lang)
    in BookLang(copy, length) end
  | NoBookLang() => NoBookLang()

(* The language in force as the text read aloud is walked: the nearest element's that says one *)
val _run_lang = ref<book_lang>(NoBookLang())

fn _run_lang_swap (lang: book_lang): book_lang = let
  var cell: book_lang = lang
  val () = ref_exch_elt<book_lang>(_run_lang, cell)
in cell end

(* The languages of the blocks of the script being made, by their numbers: a block that has a language of
   its own, or inside an element that has one (a phrase in another language is a block of its own) *)
datavtype block_langs(n:int) =
  | BlockLangsNone(0) of ()
  | {n:nat}{l:agz}{len:pos | len <= 35} BlockLangs(n + 1) of (Nat, $A.arr(byte, l, 35), int len, block_langs(n))

(* a list of any length, as the cell holds it *)
datavtype langs_box =
  | {n:nat} LangsBox of block_langs(n)

val _block_langs = ref<langs_box>(LangsBox(BlockLangsNone()))

fn _block_langs_swap (langs: langs_box): langs_box = let
  var cell: langs_box = langs
  val () = ref_exch_elt<langs_box>(_block_langs, cell)
in cell end

fun _block_langs_free_list {n:nat} .<n>. (langs: block_langs(n)): void =
  case+ langs of
  | ~BlockLangsNone() => ()
  | ~BlockLangs(_, tag, _, rest) => let val () = $A.free<byte>(tag) in _block_langs_free_list(rest) end

fn _block_langs_free (langs: langs_box): void =
  case+ langs of ~LangsBox(list) => _block_langs_free_list(list)

fn _block_langs_empty (): langs_box = LangsBox(BlockLangsNone())

(* The language in force, for block *)
fn _block_lang_add (block: Nat): void = let
  val current = _run_lang_swap(NoBookLang())
  val ~LangsBox(list) = _block_langs_swap(_block_langs_empty())
in
  case+ current of
  | ~BookLang(tag, tag_len) => let
      val copy = $A.alloc<byte>(35)
      fun copy_into {from_loc,to_loc:agz}{len:nat | len <= 35}{i:nat | i <= len} .<len - i>.
        (from: !$A.arr(byte, from_loc, 35), to: !$A.arr(byte, to_loc, 35), len: int len, i: int i): void =
        if i >= len then ()
        else let val () = $A.set<byte>(to, i, $A.get<byte>(from, i)) in copy_into(from, to, len, i + 1) end
      val () = copy_into(tag, copy, tag_len, 0)
      val back = _run_lang_swap(BookLang(tag, tag_len))
      val () = _lang_drop(back)
      val blank = _block_langs_swap(LangsBox(BlockLangs(block, copy, tag_len, list)))
    in _block_langs_free(blank) end
  | ~NoBookLang() => let
      val blank = _block_langs_swap(LangsBox(list))
    in _block_langs_free(blank) end
end

(* The language of block, as a language (none when it has none of its own) *)
fun _block_lang_find {n:nat} .<n>. (langs: !block_langs(n), block: Nat): book_lang =
  case+ langs of
  | BlockLangsNone() => NoBookLang()
  | BlockLangs(found, tag, tag_len, rest) =>
    if found = block then let
        val copy = $A.alloc<byte>(35)
        fun copy_into {from_loc,to_loc:agz}{len:nat | len <= 35}{i:nat | i <= len} .<len - i>.
          (from: !$A.arr(byte, from_loc, 35), to: !$A.arr(byte, to_loc, 35), len: int len, i: int i): void =
          if i >= len then ()
          else let val () = $A.set<byte>(to, i, $A.get<byte>(from, i)) in copy_into(from, to, len, i + 1) end
        val () = copy_into(tag, copy, tag_len, 0)
      in BookLang(copy, tag_len) end
    else _block_lang_find(rest, block)

fun _tag_chars {l:agz}{n:pos}{offset,tag_len:nat | offset + tag_len <= n}{i:nat | i <= tag_len} .<tag_len - i>.
  (data: !$A.borrow(byte, l, n), offset: int offset, tag_len: int tag_len, i: int i): bool =
  if i >= tag_len then true
  else let
    val char_code = byte2int0($A.read<byte>(data, offset + i))
    val ok = (char_code >= 97 && char_code <= 122) || (char_code >= 65 && char_code <= 90) || (char_code >= 48 && char_code <= 57) || char_code = 45
  in if ok then _tag_chars(data, offset, tag_len, i + 1) else false end

(* Whether data[offset, offset + tag_len) is a plausible language tag *)
fn _lang_ok {l:agz}{n:pos}{offset,tag_len:nat | offset + tag_len <= n}
  (data: !$A.borrow(byte, l, n), offset: int offset, tag_len: int tag_len): bool =
  if tag_len < 1 then false else if tag_len > 35 then false else _tag_chars(data, offset, tag_len, 0)

(* The page's lang: data[offset, offset + lang_len) *)
fn _page_lang {doc_location,l:agz}{n:pos}{offset,lang_len:nat | offset + lang_len <= n; lang_len < 65536}
  (doc: !$D.document(doc_location), data: !$A.borrow(byte, l, n), offset: int offset, lang_len: int lang_len): void = let
  val @(page_id, page_id_len) = _node_id(~1)
  val @(page_id_frozen, page_id_bytes) = $A.freeze<byte>(page_id)
  val () = $D.set_attr(doc, page_id_bytes, page_id_len, $D.Lang, data, offset, lang_len)
in release_bytes(page_id_frozen, page_id_bytes) end

(* The direction the chapter's html or body names, when it names one (keyword: content direction) *)
datatype root_dir = RootDirNone | RootDirLtr | RootDirRtl

val _root_dir = ref<root_dir>(RootDirNone())

(* Whether the chapter being rendered is set by its own text where it names no direction: the page
   is a right-to-left one because of the book's language alone (keyword: content direction) *)
val _auto_direction = ref<bool>(false)

(* The direction an html or body element names, kept for the chapter's blocks (keyword: content direction) *)
fn _root_direction {l:agz}{n:pos}{attr_count:nat}
  (data: !$A.borrow(byte, l, n), attrs: !$X.xml_attr_list(n, attr_count)): void = let
  var _attr_dir = @[char][3]('d', 'i', 'r')
  var _ltr = @[char][3]('l', 't', 'r')
  var _rtl = @[char][3]('r', 't', 'l')
in
  case+ find_attr(data, attrs, _attr_dir, 3) of
  | ~xspan_none() => ()
  | ~xspan_at(start, span_len) =>
    if xml_name_eq(data, start, span_len, _ltr, 3) then !_root_dir := RootDirLtr()
    else if xml_name_eq(data, start, span_len, _rtl, 3) then !_root_dir := RootDirRtl()
    else !_root_dir := RootDirNone()
end

(* A block of the page, the direction of its own text where it names none: the chapter's, else
   auto, which HTML resolves from the block's first strong character, not from the package
   (EPUB RS 3.3, confreq-rs-pkg-lang-no-content; keyword: content direction) *)
fn _block_direction {doc_location:agz}{l:agz}{n:pos}{attr_count:nat}{node:nat}
  (doc: !$D.document(doc_location), data: !$A.borrow(byte, l, n), attrs: !$X.xml_attr_list(n, attr_count), parent: int, node: int node): void =
  if parent >= 0 then ()
  else if ~(!_auto_direction) then ()
  else let
    var _attr_dir = @[char][3]('d', 'i', 'r')
  in
    case+ find_attr(data, attrs, _attr_dir, 3) of
    | ~xspan_at(_, _) => ()
    | ~xspan_none() =>
      (case+ !_root_dir of
       | RootDirLtr() => _node_attr_literal(doc, node, $D.Dir, "ltr")
       | RootDirRtl() => _node_attr_literal(doc, node, $D.Dir, "rtl")
       | RootDirNone() => _node_attr_literal(doc, node, $D.Dir, "auto"))
  end

(* An html or body element's language (xml:lang, else lang), when it has
   one, is the page's: the chapter's content goes into the page with no
   element of its own. That of the page beside is its box's alone *)
fn _root_lang {doc_location,l:agz}{n:pos}{attr_count:nat}
  (doc: !$D.document(doc_location), data: !$A.borrow(byte, l, n), attrs: !$X.xml_attr_list(n, attr_count)): void = let
  var _attr_xml_lang = @[char][8]('x', 'm', 'l', ':', 'l', 'a', 'n', 'g')
  var _attr_lang = @[char][4]('l', 'a', 'n', 'g')
  val span = (case+ find_attr(data, attrs, _attr_xml_lang, 8) of
    | ~xspan_none() => find_attr(data, attrs, _attr_lang, 4)
    | span => span): xspan(n)
in
  case+ span of
  | ~xspan_none() => ()
  | ~xspan_at(start, span_len) => let
      val lang = $A.alloc<byte>(35)
      val written = language_normalize(data, start, span_len, lang)
    in
      if written >= 1 then let
          val @(lang_frozen, lang_bytes) = $A.freeze<byte>(lang)
          val () = _page_lang(doc, lang_bytes, 0, written)
          val () = $A.drop<byte>(lang_frozen, lang_bytes)
          val lang = $A.thaw<byte>(lang_frozen)
        in if _render_shown() then _chapter_lang_put(BookLang(lang, written)) else $A.free<byte>(lang) end
      else $A.free<byte>(lang)
    end
end

(* ============================================================
   Media Overlays: a narrated chapter's clips (overlay.bats), matched to
   its content nodes as the chapter is rendered
   ============================================================ *)

(* The overlay of the chapter loading, chapter `chapter` of chapter load
   `generation`, parsed: its SMIL (a piece, its bytes lent until the
   chapter is rendered, which finds the elements its clips' fragments
   name) and its clip table, matched up to cursor *)
datavtype overlay_pending =
  | {smil_loc:agz}{smil_size:pos}{smil_cells:$A.cells}{count:pos | count <= CLIP_MAX}{cursor:nat | cursor <= count}
    OverlayPending of (text_owner(smil_loc, smil_size), $A.cfrozen(smil_loc, smil_size, 2, smil_cells),
      $A.cborrow(smil_loc, smil_size, smil_cells), $A.borrow(byte, smil_loc, smil_size), int smil_size, clip_table(count), int count, int cursor, int, int)
  | NoOverlayPending of ()

fn _overlay_pending_free (pending: overlay_pending): void =
  case+ pending of
  | ~OverlayPending(owner, smil_frozen, smil_cells, smil_bytes, _, table, _, _, _, _) => let
      val () = $A.cborrow_view_drop(smil_frozen, smil_bytes)
      val () = $A.cborrow_drop(smil_frozen, smil_cells)
      val () = text_give_back(owner, $A.barr_thaw(smil_frozen))
    in clip_table_free(table) end
  | ~NoOverlayPending() => ()

val _overlay_pending = ref<overlay_pending>(NoOverlayPending())

fn _overlay_pending_take (): overlay_pending = let
  var cell: overlay_pending = NoOverlayPending()
  val () = ref_exch_elt<overlay_pending>(_overlay_pending, cell)
in cell end

fn _overlay_pending_put (pending: overlay_pending): void = let
  var cell: overlay_pending = pending
  val () = ref_exch_elt<overlay_pending>(_overlay_pending, cell)
in _overlay_pending_free(cell) end

(* The clips of the chapter rendered last, for the narration to take:
   its clip table, with each clip's content nodes; or that it has none;
   or nothing since they were taken *)
#pub datavtype chapter_clips =
  | {count:pos | count <= CLIP_MAX} ChapterClips of (clip_table(count), int count, int)
  | ChapterSilent of (int)
  | ClipsUnchanged of ()

fn _chapter_clips_free (clips: chapter_clips): void =
  case+ clips of
  | ~ChapterClips(table, _, _) => clip_table_free(table)
  | ~ChapterSilent(_) => ()
  | ~ClipsUnchanged() => ()

val _clips_ready = ref<chapter_clips>(ClipsUnchanged())

fn _clips_ready_take (): chapter_clips = let
  var cell: chapter_clips = ClipsUnchanged()
  val () = ref_exch_elt<chapter_clips>(_clips_ready, cell)
in cell end

(* Its clips, the last chapter rendered's; the ones not yet taken are
   freed *)
fn _clips_ready_put (clips: chapter_clips): void = let
  var cell: chapter_clips = clips
  val () = ref_exch_elt<chapter_clips>(_clips_ready, cell)
in _chapter_clips_free(cell) end

(* Whether the open book has Media Overlays: its narration is offered,
   in place of reading aloud by the browser's speech *)
val _book_narrated = ref<bool>(false)

fn _narration_offered (narrated: bool): void = let
  val () = !_book_narrated := narrated
  val () = ui_show("narration-controls", narrated)
  (* reading aloud by speech, where the platform speaks, for a book with
     no narration of its own *)
  val speaks = (if narrated then false else $SP.speech_available()): bool
  val () = ui_show("read-aloud", speaks)
  val () = ui_show("selection-read", speaks)
  val () = ui_show("speech-row", speaks)
  val () = ui_show("narration-speed-row", narrated)
  val () = ui_show("narration-skip-row", narrated)
  (* the reading settings' Read aloud tab, for either *)
in ui_show("typography-aloud-tab", (if narrated then true else speaks)) end

(* Whether data[data_offset + i, data_offset + span_len) is
   smil[smil_offset + i, smil_offset + span_len) *)
fun _same_bytes {data_loc,smil_loc:agz}{data_size,smil_size:pos}{data_offset,smil_offset,span_len:nat | data_offset + span_len <= data_size; smil_offset + span_len <= smil_size}{i:nat | i <= span_len} .<span_len - i>.
  (data: !$A.borrow(byte, data_loc, data_size), data_offset: int data_offset,
   smil: !$A.borrow(byte, smil_loc, smil_size), smil_offset: int smil_offset, span_len: int span_len, i: int i): bool =
  if i >= span_len then true
  else if byte2int0($A.read<byte>(data, data_offset + i)) <> byte2int0($A.read<byte>(smil, smil_offset + i)) then false
  else _same_bytes(data, data_offset, smil, smil_offset, span_len, i + 1)

(* Whether the fragment of clip, in the SMIL, is the id
   data[id_start, id_start + id_len) *)
fn _fragment_is {data_loc,smil_loc:agz}{data_size,smil_size:pos}{id_start,id_len:nat | id_start + id_len <= data_size}{count:pos}{clip:nat | clip < count}
  (data: !$A.borrow(byte, data_loc, data_size), id_start: int id_start, id_len: int id_len,
   smil: !$A.borrow(byte, smil_loc, smil_size), smil_size: int smil_size, table: !clip_table(count), clip: int clip): bool = let
  val fragment_offset = clip_fragment_offset(table, clip)
  val fragment_len = clip_fragment_len(table, clip)
in
  if fragment_len <> id_len then false
  else if fragment_offset < 0 then false
  else if fragment_offset > smil_size - id_len then false
  else _same_bytes(data, id_start, smil, fragment_offset, id_len, 0)
end

(* The first of the next `left` clips from clip on not yet matched whose
   fragment is the id: matched to content nodes [first_node, end_node) *)
fun _match_window {data_loc,smil_loc:agz}{data_size,smil_size:pos}{id_start,id_len:nat | id_start + id_len <= data_size}{count:pos}{clip:nat | clip <= count}{left:nat} .<count - clip>.
  (data: !$A.borrow(byte, data_loc, data_size), id_start: int id_start, id_len: int id_len,
   smil: !$A.borrow(byte, smil_loc, smil_size), smil_size: int smil_size, table: !clip_table(count), count: int count,
   clip: int clip, left: int left, first_node: int, end_node: int): void =
  if clip >= count then ()
  else if left <= 0 then ()
  else if clip_matched(table, clip) then _match_window(data, id_start, id_len, smil, smil_size, table, count, clip + 1, left, first_node, end_node)
  else if _fragment_is(data, id_start, id_len, smil, smil_size, table, clip) then clip_nodes_set(table, clip, first_node, end_node)
  else _match_window(data, id_start, id_len, smil, smil_size, table, count, clip + 1, left - 1, first_node, end_node)

(* The first clip from clip on not yet matched *)
fun _cursor_after {count:pos}{clip:nat | clip <= count} .<count - clip>.
  (table: !clip_table(count), count: int count, clip: int clip): [after:nat | clip <= after; after <= count] int after =
  if clip >= count then clip
  else if clip_matched(table, clip) then _cursor_after(table, count, clip + 1)
  else clip

(* An element rendered as content nodes [first_node, end_node): when it
   has an id, the clip that reads it, among the next 8 not yet matched,
   is matched to them *)
fn _clip_match {l:agz}{n:pos}{attr_count:nat}
  (data: !$A.borrow(byte, l, n), attrs: !$X.xml_attr_list(n, attr_count), first_node: int, end_node: int): void = let
  var _attr_id = @[char][2]('i', 'd')
in
  case+ find_attr(data, attrs, _attr_id, 2) of
  | ~xspan_none() => ()
  | ~xspan_at(id_start, id_len) =>
    if id_len <= 0 then ()
    else let
      val pending = _overlay_pending_take()
    in
      case+ pending of
      | @OverlayPending(_, _, _, smil, smil_size, table, count, cursor, _, _) => let
          val () = _match_window(data, id_start, id_len, smil, smil_size, table, count, cursor, 8, first_node, end_node)
          val () = cursor := _cursor_after(table, count, cursor)
          prval () = fold@(pending)
        in _overlay_pending_put(pending) end
      | NoOverlayPending() => _overlay_pending_put(pending)
    end
end

(* The clips from clip on not matched: no content nodes (they play with
   nothing marked) *)
fun _clips_unmatched {count:pos}{clip:nat | clip <= count} .<count - clip>.
  (table: !clip_table(count), count: int count, clip: int clip): void =
  if clip >= count then ()
  else let
    val () = (if clip_matched(table, clip) then () else clip_nodes_none(table, clip))
  in _clips_unmatched(table, count, clip + 1) end

(* Chapter chapter of load generation is rendered: its SMIL is freed, and
   its clip table kept for the narration (or that it has none) *)
fn _overlay_finish (chapter: int, generation: int): void =
  case+ _overlay_pending_take() of
  | ~OverlayPending(owner, smil_frozen, smil_cells, smil_bytes, _, table, count, _, pending_chapter, pending_generation) => let
      val () = $A.cborrow_view_drop(smil_frozen, smil_bytes)
      val () = $A.cborrow_drop(smil_frozen, smil_cells)
      val () = text_give_back(owner, $A.barr_thaw(smil_frozen))
    in
      if (if pending_chapter = chapter then pending_generation = generation else false) then let
        val () = _clips_unmatched(table, count, 0)
      in _clips_ready_put(ChapterClips(table, count, chapter)) end
      else let
        val () = clip_table_free(table)
      in _clips_ready_put(ChapterSilent(chapter)) end
    end
  | ~NoOverlayPending() => _clips_ready_put(ChapterSilent(chapter))

(* ============================================================
   MathML: a math element of a chapter is made in the MathML namespace, one
   element for one, through dom's add_math_element and set_math_attr, which
   refuse what is not MathML Core's presentation markup (maction,
   annotation-xml, colours, links, handlers). The page has no style of the
   book's, so the text colour is the page's. A refused element makes none,
   its children go to its parent; each element and each text takes the
   number it takes anywhere (quire#419, #408)
   ============================================================ *)

(* 0 outside a math element, 1 inside one, 2 inside a token (mi, mn, mo, ms,
   mtext), whose text is its own *)
val _math_inside = ref<int>(0)

(* Content node node, an element of the MathML name data[name_offset, name_offset + name_len), the
   last child of parent: whether dom made it *)
fn _math_add {doc_location,l:agz}{n:pos}{parent:int | parent >= ~1}{node:nat}{name_offset,name_len:nat | name_offset + name_len <= n}
  (doc: !$D.document(doc_location), data: !$A.borrow(byte, l, n), data_len: int n, parent: int parent, node: int node,
   name_offset: int name_offset, name_len: int name_len): bool =
  if name_len <= 0 then false
  else if name_len >= 32 then false
  else let
    val name = $A.alloc<byte>(name_len)
    val () = $S.copy_from_borrow(data, name_offset, data_len, name, 0, name_len, name_len)
    val @(name_frozen, name_bytes) = $A.freeze<byte>(name)
    val @(parent_id, parent_id_len) = _content_parent_id(parent)
    val @(node_id, node_id_len) = _node_id(node)
    val @(parent_frozen, parent_bytes) = $A.freeze<byte>(parent_id)
    val @(node_frozen, node_bytes) = $A.freeze<byte>(node_id)
    (* in a container the element is made at once, in a document of its own, so it follows the siblings made before it (keyword: book stream order) *)
    val made = (if outside_sink_is_open() then let
        val own = $D.open_document($A.text_lit("bats-root"), 9)
        val made_here = $D.add_math_element(own, parent_bytes, parent_id_len, node_bytes, node_id_len, name_bytes, name_len)
        val () = $D.destroy(own)
      in made_here end
      else $D.add_math_element(doc, parent_bytes, parent_id_len, node_bytes, node_id_len, name_bytes, name_len))
    val () = release_bytes(node_frozen, node_bytes)
    val () = release_bytes(parent_frozen, parent_bytes)
  in
    let val () = release_bytes(name_frozen, name_bytes) in made end
  end

(* The attributes of a math element that dom takes (it refuses the others) *)
fun _math_attrs {doc_location,l:agz}{n:pos}{attr_count:nat}{node:nat} .<attr_count>.
  (doc: !$D.document(doc_location), data: !$A.borrow(byte, l, n), data_len: int n, attrs: !$X.xml_attr_list(n, attr_count), node: int node): void =
  case+ attrs of
  | $X.xml_attrs_nil() => ()
  | $X.xml_attrs_cons(name_offset, name_len, value_offset, value_len, rest) => let
      var _dir = @[char][3]('d', 'i', 'r')
      val () = (if name_len <= 0 then ()
        else if name_len >= 32 then ()
        else if value_len >= 65536 then ()
        (* dir is the page's own attribute (MathML Core takes it on any math
           element): an equation reads from the left unless it says rtl *)
        else if xml_name_eq(data, name_offset, name_len, _dir, 3) then _node_attr(doc, node, $D.Dir, data, value_offset, value_len)
        else let
          val name = $A.alloc<byte>(name_len)
          val () = $S.copy_from_borrow(data, name_offset, data_len, name, 0, name_len, name_len)
          val @(name_frozen, name_bytes) = $A.freeze<byte>(name)
          val @(node_id, node_id_len) = _node_id(node)
          val @(node_frozen, node_bytes) = $A.freeze<byte>(node_id)
          val _ = $D.set_math_attr(doc, node_bytes, node_id_len, name_bytes, name_len, data, value_offset, value_len)
          val () = release_bytes(node_frozen, node_bytes)
        in release_bytes(name_frozen, name_bytes) end)
    in _math_attrs(doc, data, data_len, rest, node) end

(* Whether the name is a MathML token element: its text is its own *)
fn _math_token {l:agz}{n:pos}{name_offset,name_len:nat | name_offset + name_len <= n}
  (data: !$A.borrow(byte, l, n), name_offset: int name_offset, name_len: int name_len): bool = let
  var _mi = @[char][2]('m', 'i')
  var _mn = @[char][2]('m', 'n')
  var _mo = @[char][2]('m', 'o')
  var _ms = @[char][2]('m', 's')
  var _mtext = @[char][5]('m', 't', 'e', 'x', 't')
in
  if xml_name_eq(data, name_offset, name_len, _mi, 2) then true
  else if xml_name_eq(data, name_offset, name_len, _mn, 2) then true
  else if xml_name_eq(data, name_offset, name_len, _mo, 2) then true
  else if xml_name_eq(data, name_offset, name_len, _ms, 2) then true
  else xml_name_eq(data, name_offset, name_len, _mtext, 5)
end

(* The app's element for a content node of this kind: 0 any name, 1 br, 2 hr, 3 and 4 an image (4: an svg drawn as one) *)
fn _add_app_node {doc_location,l:agz}{n:pos}{parent:int | parent >= ~1}{node:nat}{name_offset,name_len:nat | name_offset + name_len <= n}
  (doc: !$D.document(doc_location), data: !$A.borrow(byte, l, n), parent: int parent, node: int node, kind: int,
   name_offset: int name_offset, name_len: int name_len): void =
  if _add_sink_app(parent, node, kind) then ()
  else if kind = 1 then _add_node(doc, parent, node, $D.Br)
  else if kind = 2 then _add_node(doc, parent, node, $D.Hr)
  else if kind >= 3 then _add_node(doc, parent, node, $D.Img)
  else _add_node(doc, parent, node, _tag_of(data, name_offset, name_len))

(* A new element for a content node: a book element of the chapter's container when its text is outside bytes and a container
   is open, else the app's element (keyword: book container) *)
fn _add_content_node {doc_location,l:agz}{n:pos}{cs:$A.cells}{b:bool}{parent:int | parent >= ~1}{node:nat}{name_offset,name_len:nat | name_offset + name_len <= n}
  (own: OUTSIDE_OPT(cs, b) | doc: !$D.document(doc_location), data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), as_book: bool b,
   parent: int parent, node: int node, kind: int, name_offset: int name_offset, name_len: int name_len): void =
  if as_book then let
    prval OUTSIDE_OPT_yes(readable) = own
  in
    if name_len <= 255 then let
      val @(node_id, node_id_len) = _node_id(node)
      val @(parent_id, parent_id_len) = _container_parent_id(parent)
      val @(node_frozen, node_bytes) = $A.freeze<byte>(node_id)
      val @(parent_frozen, parent_bytes) = $A.freeze<byte>(parent_id)
      val made = outside_sink_element(readable | bytes, node_bytes, node_id_len, parent_bytes, parent_id_len, kind >= 3, name_offset, name_len)
      val () = release_bytes(parent_frozen, parent_bytes)
      val () = release_bytes(node_frozen, node_bytes)
    in if made then () else _add_app_node(doc, data, parent, node, kind, name_offset, name_len) end
    else _add_app_node(doc, data, parent, node, kind, name_offset, name_len)
  end
  else _add_app_node(doc, data, parent, node, kind, name_offset, name_len)

(* The class, id and epub:type of an element of the book's container, which its sheets' selectors read (keyword: book names) *)
fn _book_names {l:agz}{n:pos}{cs:$A.cells}{b:bool}{attr_count:nat}{node:nat}
  (own: OUTSIDE_OPT(cs, b) | data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), as_book: bool b,
   attrs: !$X.xml_attr_list(n, attr_count), node: int node): void =
  if as_book then let
    prval OUTSIDE_OPT_yes(readable) = own
    var _attr_class = @[char][5]('c', 'l', 'a', 's', 's')
    var _attr_id = @[char][2]('i', 'd')
    var _attr_type = @[char][9]('e', 'p', 'u', 'b', ':', 't', 'y', 'p', 'e')
    val @(node_id, node_id_len) = _node_id(node)
    val @(node_frozen, node_bytes) = $A.freeze<byte>(node_id)
    val () = (case+ find_attr(data, attrs, _attr_class, 5) of
      | ~xspan_at(o, k) => if k <= 65535 then (if outside_sink_names(readable | bytes, node_bytes, node_id_len, 1, o, k) then () else ()) else ()
      | ~xspan_none() => ())
    val () = (case+ find_attr(data, attrs, _attr_id, 2) of
      | ~xspan_at(o, k) => if k <= 65535 then (if outside_sink_names(readable | bytes, node_bytes, node_id_len, 2, o, k) then () else ()) else ()
      | ~xspan_none() => ())
    val () = (case+ find_attr(data, attrs, _attr_type, 9) of
      | ~xspan_at(o, k) => if k <= 65535 then (if outside_sink_names(readable | bytes, node_bytes, node_id_len, 3, o, k) then () else ()) else ()
      | ~xspan_none() => ())
  in release_bytes(node_frozen, node_bytes) end
  else ()

(* The inline style of an element of a fixed page's container, read by css in the fixed grammar (keyword: book style, #1066): a
   reflowed page's inline styles are not read *)
fn _book_style {l:agz}{n:pos}{cs:$A.cells}{b:bool}{attr_count:nat}{node:nat}
  (own: OUTSIDE_OPT(cs, b) | data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), as_book: bool b,
   attrs: !$X.xml_attr_list(n, attr_count), node: int node): void =
  if as_book then (case+ !_layout of
    | Reflowable() => ()
    | PrePaginated() => let
        prval OUTSIDE_OPT_yes(readable) = own
        var _attr_style = @[char][5]('s', 't', 'y', 'l', 'e')
      in
        case+ find_attr(data, attrs, _attr_style, 5) of
        | ~xspan_at(o, k) =>
          if k <= 65535 then let
            val @(node_id, node_id_len) = _node_id(node)
            val @(node_frozen, node_bytes) = $A.freeze<byte>(node_id)
            val _ = outside_sink_style(readable | bytes, node_bytes, node_id_len, o, k)
          in release_bytes(node_frozen, node_bytes) end
          else ()
        | ~xspan_none() => ()
      end)
  else ()

(* The body's attribute name, the literal value (keyword: book body) *)
fn _body_attr_literal {doc_location:agz}{value_len:pos | value_len < 256}
  (doc: !$D.document(doc_location), name: $D.attribute, value: string value_len): void = let
  val value_len = g1u2i(string1_length(value))
  val value_buf = $A.alloc<byte>(value_len)
  val () = $A.write_text(value_buf, 0, $A.text_lit(value), value_len)
  val @(value_frozen, value_bytes) = $A.freeze<byte>(value_buf)
  val @(body_id, body_id_len) = _body_id()
  val @(id_frozen, id_bytes) = $A.freeze<byte>(body_id)
  val () = $D.set_attr(doc, id_bytes, body_id_len, name, value_bytes, 0, value_len)
  val () = release_bytes(id_frozen, id_bytes)
in release_bytes(value_frozen, value_bytes) end

(* The body of the document as an element of the book's container, which the chapter's top-level nodes are children of, with
   the direction its own text names (its html's or its own dir), else auto where the book's language alone makes the
   page right to left (as a block's, keyword: content direction), else none, so the container's progression is inherited (keyword: book body, #416) *)
fn _body_make {doc_location:agz}{l:agz}{n:pos}{cs:$A.cells}{b:bool}{name_offset,name_len:nat | name_offset + name_len <= n}
  (own: OUTSIDE_OPT(cs, b) | doc: !$D.document(doc_location), bytes: !$A.cborrow(l, n, cs), as_book: bool b,
   name_offset: int name_offset, name_len: int name_len): void =
  if as_book then let
    prval OUTSIDE_OPT_yes(readable) = own
  in
    if name_len <= 255 then let
      val @(body_id, body_id_len) = _body_id()
      val @(parent_id, parent_id_len) = _container_parent_id(~1)
      val @(body_frozen, body_bytes) = $A.freeze<byte>(body_id)
      val @(parent_frozen, parent_bytes) = $A.freeze<byte>(parent_id)
      val made = outside_sink_body(readable | bytes, body_bytes, body_id_len, parent_bytes, parent_id_len, name_offset, name_len)
      val () = release_bytes(parent_frozen, parent_bytes)
      val () = release_bytes(body_frozen, body_bytes)
      val () = !_body_made := made
    in
      if made then
        (case+ !_root_dir of
         | RootDirLtr() => _body_attr_literal(doc, $D.Dir, "ltr")
         | RootDirRtl() => _body_attr_literal(doc, $D.Dir, "rtl")
         | RootDirNone() => if !_auto_direction then _body_attr_literal(doc, $D.Dir, "auto") else ())
      else ()
    end
    else ()
  end
  else ()

(* Walk xml_node_list, rendering each node into parent (through doc's
   borrow operations: nothing is allocated for the page); the <img>
   elements met are added to found *)

(* ===== the book's sheets (keyword: book sheets) ===== *)

(* The paths of the sheets a chapter's head links (at most 16, each at most 1024 bytes), copied while its walk goes by *)
datavtype sheet_paths(int) =
  | SheetPathsNil(0) of ()
  | {l:agz}{k:pos | k <= 1024}{m:nat} SheetPathsCons(m+1) of ($A.arr(byte, l, k), int k, sheet_paths(m))

datavtype sheet_paths_cell = {count:nat} SheetPathsCell of sheet_paths(count)

(* The entries the sheets are, by the name's place in the book's file *)
datavtype sheet_names(int) =
  | SheetNamesNil(0) of ()
  | {name_offset,name_len:int}{m:nat} SheetNamesCons(m+1) of (int name_offset, int name_len, sheet_names(m))

datavtype sheet_names_cell = {count:nat} SheetNamesCell of sheet_names(count)

val _sheet_paths = ref<sheet_paths_cell>(SheetPathsCell(SheetPathsNil()))

(* The sheets read for the chapter in hand, imports included: at most 32 *)
val _sheet_total = ref<int>(0)

(* The fonts the sheets' @font-face rules name, resolved to entries of the book (keyword: book fonts): at most 64 for a chapter *)
datavtype font_jobs(int) =
  | FontJobsNil(0) of ()
  | {fs:pos}{data_offset:nat}{data_size:pos | data_offset + data_size <= fs; data_size <= 268435456}{name_offset:nat}{face:nat | face < 32}{weight:int | 1 <= weight; weight <= 1000}{style:int | 0 <= style; style <= 2}{m:nat}
    FontJobsCons(m+1) of (int fs, int data_offset, int data_size, $Z.compression, int name_offset, int face, int weight, int style, font_jobs(m))

datavtype font_jobs_cell = {count:nat} FontJobsCell of font_jobs(count)

val _font_jobs = ref<font_jobs_cell>(FontJobsCell(FontJobsNil()))
val _font_total = ref<int>(0)

fun _font_jobs_free {count:nat} .<count>. (xs: font_jobs(count)): void =
  case+ xs of
  | ~FontJobsNil() => ()
  | ~FontJobsCons(_, _, _, _, _, _, _, _, rest) => _font_jobs_free(rest)

fn _font_jobs_take (): font_jobs_cell = let
  var held: font_jobs_cell = FontJobsCell(FontJobsNil())
  val () = ref_exch_elt<font_jobs_cell>(_font_jobs, held)
in held end

fn _font_jobs_put (held: font_jobs_cell): void = let
  var previous: font_jobs_cell = held
  val () = ref_exch_elt<font_jobs_cell>(_font_jobs, previous)
in (case+ previous of ~FontJobsCell(xs) => _font_jobs_free(xs)) end

fun _sheet_paths_free {count:nat} .<count>. (xs: sheet_paths(count)): void =
  case+ xs of
  | ~SheetPathsNil() => ()
  | ~SheetPathsCons(buf, _, rest) => let
      val () = $A.free<byte>(buf)
    in _sheet_paths_free(rest) end

fun _sheet_names_free {count:nat} .<count>. (xs: sheet_names(count)): void =
  case+ xs of
  | ~SheetNamesNil() => ()
  | ~SheetNamesCons(_, _, rest) => _sheet_names_free(rest)

fn _sheet_paths_take (): sheet_paths_cell = let
  var held: sheet_paths_cell = SheetPathsCell(SheetPathsNil())
  val () = ref_exch_elt<sheet_paths_cell>(_sheet_paths, held)
in held end

(* Keeps held; what was kept is freed *)
fn _sheet_paths_put (held: sheet_paths_cell): void = let
  var previous: sheet_paths_cell = held
  val () = ref_exch_elt<sheet_paths_cell>(_sheet_paths, previous)
in (case+ previous of ~SheetPathsCell(xs) => _sheet_paths_free(xs)) end

(* ---- The page's style that paints an svg (keyword: svg style, #1149, cnt-svg-css-inclusion) ----
   An inline svg is drawn as a picture of its own bytes, so the page's <style> cannot reach it. The
   page's style texts are read in the css package's SVG paint grammar (3) and written as the css
   package's plain walk gives them (selectors as the sheet wrote them), up to 16384 bytes in all.
   The budget is for a style text as a whole: a text whose pieces do not all fit is not kept (the
   rules of it that did fit are dropped too), and a later text that fits is kept. An svg's own
   <style> is not collected (the picture holds its own bytes). The picture's copy of the svg holds
   them in a <style> after its opening tag. *)
datavtype svg_style_cell =
  | SvgStyleNone of ()
  | {l:agz}{k:nat | k <= 16384} SvgStyleHeld of ($A.arr(byte, l, 16384), int k)

val _svg_style = ref<svg_style_cell>(SvgStyleNone())

fn _svg_style_take (): svg_style_cell = let
  var held: svg_style_cell = SvgStyleNone()
  val () = ref_exch_elt<svg_style_cell>(_svg_style, held)
in held end

(* Puts held away; what was there is freed *)
fn _svg_style_put (held: svg_style_cell): void = let
  var previous: svg_style_cell = held
  val () = ref_exch_elt<svg_style_cell>(_svg_style, previous)
in
  case+ previous of
  | ~SvgStyleHeld(buf, _) => $A.free<byte>(buf)
  | ~SvgStyleNone() => ()
end

(* The pieces of a walk written at buf[at, ...) (a literal, or a span of the chapter's bytes): the end, or ~1 when they do not fit;
   no number or container id is written: the SVG paint grammar has no font family *)
fun _svg_pieces {l:agz}{n:pos}{cs:$A.cells}{lb:agz}{at:nat | at <= 16384}{t:nat} .<t>.
  (data: !$A.borrow(byte, l, n), data_len: int n, buf: !$A.arr(byte, lb, 16384), at: int at, xs: $CB.book_pieces(cs, n, t))
  : [e:int | ~1 <= e; e <= 16384] int e =
  case+ xs of
  | ~$CB.BPNil() => at
  | ~$CB.BPLit(lit, rest) => let
      val length = g1u2i(string1_length(lit))
    in
      if at + length > 16384 then let val () = $CB.book_pieces_free(rest) in ~1 end
      else _svg_pieces(data, data_len, buf, _put(buf, at, lit), rest)
    end
  | ~$CB.BPNum(_, rest) => _svg_pieces(data, data_len, buf, at, rest)
  | ~$CB.BPSpan(o, k, rest) =>
    if at + k > 16384 then let val () = $CB.book_pieces_free(rest) in ~1 end
    else let
      val () = $S.copy_from_borrow(data, o, data_len, buf, at, 16384, k)
    in _svg_pieces(data, data_len, buf, at + k, rest) end
  | ~$CB.BPContainer(rest) => _svg_pieces(data, data_len, buf, at, rest)

(* The style text data[off, off + len) of the page, kept for its svgs *)
fn _svg_style_add {l:agz}{n:pos}{cs:$A.cells}{o,k:nat | o + k <= n}
  (data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), data_len: int n, off: int o, len: int k): void =
  let
    val read = $CB.book_sheet_read_at(bytes, off, len, 3, @(250, 248, 245), @(240, 230, 210))
    val pieces = $CB.book_sheet_pieces_plain(bytes, read)
    val () = $CB.book_read_free(read)
    val held = _svg_style_take()
    val next = (case+ held of
      | ~SvgStyleNone() => let
          val buf = $A.alloc<byte>(16384)
          val e = _svg_pieces(data, data_len, buf, 0, pieces)
          val kept = (if e > 0 then e else 0): [kept_len:nat | kept_len <= 16384] int kept_len
        in SvgStyleHeld(buf, kept) end
      | ~SvgStyleHeld(buf, k) => let
          val e = _svg_pieces(data, data_len, buf, k, pieces)
          val kept = (if e >= k then e else k): [kept_len:nat | kept_len <= 16384] int kept_len
        in SvgStyleHeld(buf, kept) end): svg_style_cell
  in _svg_style_put(next) end

(* The text nodes of a style element's children *)
fun _svg_style_texts {l:agz}{n:pos}{cs:$A.cells}{sz:nat} .<sz>.
  (data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), data_len: int n, nodes: !$X.xml_node_list(n, sz)): void =
  case+ nodes of
  | $X.xml_nodes_cons(node, rest) => let
      val () = (case+ node of
        | $X.xml_text(o, k) => _svg_style_add(data, bytes, data_len, o, k)
        | $X.xml_element(_, _, _, _) => ())
    in _svg_style_texts(data, bytes, data_len, rest) end
  | $X.xml_nodes_nil() => ()

(* The style elements among the nodes (the head's children) *)
fun _svg_style_nodes {l:agz}{n:pos}{cs:$A.cells}{sz:nat} .<sz>.
  (data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), data_len: int n, nodes: !$X.xml_node_list(n, sz)): void =
  case+ nodes of
  | $X.xml_nodes_cons(node, rest) => let
      var _tag_style = @[char][5]('s', 't', 'y', 'l', 'e')
      val () = (case+ node of
        | $X.xml_element(name_offset, name_len, _, children) =>
          if xml_name_eq(data, name_offset, name_len, _tag_style, 5) then _svg_style_texts(data, bytes, data_len, children) else ()
        | $X.xml_text(_, _) => ())
    in _svg_style_nodes(data, bytes, data_len, rest) end
  | $X.xml_nodes_nil() => ()

(* A chapter begins: no sheet is linked yet *)
fn _sheets_reset (): void = let
  val () = _svg_style_put(SvgStyleNone())
  val () = _sheet_paths_put(SheetPathsCell(SheetPathsNil()))
  val () = _font_jobs_put(FontJobsCell(FontJobsNil()))
  val () = !_font_total := 0
  val () = ui_clear("style-book-first-letter")
  val () = ui_clear("style-book-first-line")
in !_sheet_total := 0 end

fn _sheet_push {l:agz}{n:pos}{o:nat}{k:pos | o + k <= n; k <= 1024}
  (data: !$A.borrow(byte, l, n), data_len: int n, o: int o, k: int k): void = let
  val buf = $A.alloc<byte>(k)
  val () = $S.copy_from_borrow(data, o, data_len, buf, 0, k, k)
  val held = _sheet_paths_take()
in (case+ held of ~SheetPathsCell(xs) => _sheet_paths_put(SheetPathsCell(SheetPathsCons(buf, k, xs)))) end

(* A <link rel="stylesheet" href> of the head: its path is kept *)
fn _sheet_link {l:agz}{n:pos}{attr_count:nat}{name_offset,name_len:nat | name_offset + name_len <= n}
  (data: !$A.borrow(byte, l, n), data_len: int n, name_offset: int name_offset, name_len: int name_len,
   attrs: !$X.xml_attr_list(n, attr_count)): void = let
  var _tag_link = @[char][4]('l', 'i', 'n', 'k')
in
  if xml_name_eq(data, name_offset, name_len, _tag_link, 4) then let
    var _attr_rel = @[char][3]('r', 'e', 'l')
    var _attr_href = @[char][4]('h', 'r', 'e', 'f')
    var _word = @[char][10]('s', 't', 'y', 'l', 'e', 's', 'h', 'e', 'e', 't')
    val is_sheet = (case+ find_attr(data, attrs, _attr_rel, 3) of
      | ~xspan_at(o, k) => xml_name_eq(data, o, k, _word, 10)
      | ~xspan_none() => false): bool
  in
    if is_sheet then
      (case+ find_attr(data, attrs, _attr_href, 4) of
       | ~xspan_at(o, k) =>
         if k > 0 then (if k <= 1024 then _sheet_push(data, data_len, o, k) else ()) else ()
       | ~xspan_none() => ())
    else ()
  end
  else ()
end

fun _sheets_collect {l:agz}{n:pos}{sz:nat} .<sz>.
  (data: !$A.borrow(byte, l, n), data_len: int n, nodes: !$X.xml_node_list(n, sz)): void =
  case+ nodes of
  | $X.xml_nodes_cons(node, rest) => let
      val () = (case+ node of
        | $X.xml_element(name_offset, name_len, attrs, _) => _sheet_link(data, data_len, name_offset, name_len, attrs)
        | $X.xml_text(_, _) => ())
    in _sheets_collect(data, data_len, rest) end
  | $X.xml_nodes_nil() => ()

(* ============================================================
   A chapter rendered in slices (keyword: render-slice, quire#1422): the reader shows the chapter's first page when its first
   elements are in the page, and the rest is put in after it, a slice at a time with the browser's task between them, so
   that a long chapter never holds the main thread for its whole build and the page count is not waited for
   ============================================================ *)

(* The content count this slice began at, the book of the slices and whether this is a later one (keyword: render-slice) *)
val _slice_began = ref<int>(0)
val _slice_serial = ref<int>(0)
val _slice_resuming = ref<bool>(false)

(* Where a slice stopped, from the body down: before a child, by its index, or inside a child made already as a content node, whose own children
   go on there (keyword: render-slice, quire#1610) *)
datavtype slice_path(int) =
  | slice_before(0) of (int)
  | {depth,node:nat} slice_inside(depth + 1) of (int, int node, slice_path(depth))

fun _slice_path_free {depth:nat} .<depth>. (path: slice_path(depth)): void =
  case+ path of
  | ~slice_before(_) => ()
  | ~slice_inside(_, _, deeper) => _slice_path_free(deeper)

(* None when the walk made all of the chapter *)
datavtype slice_stop =
  | SliceStopNone of ()
  | {depth:nat} SliceStopAt of slice_path(depth)

val _slice_stop = ref<slice_stop>(SliceStopNone())

fn _slice_stop_take (): slice_stop = let
  var cell: slice_stop = SliceStopNone()
  val () = ref_exch_elt<slice_stop>(_slice_stop, cell)
in cell end

fn _slice_stop_put (stop: slice_stop): void = let
  var cell: slice_stop = stop
  val () = ref_exch_elt<slice_stop>(_slice_stop, cell)
in case+ cell of
  | ~SliceStopNone() => ()
  | ~SliceStopAt(path) => _slice_path_free(path)
end

(* Whether children of the chapter are left for the next slice *)
fn _slice_stopped (): bool = let
  val stop = _slice_stop_take()
  val stopped = (case+ stop of SliceStopNone() => false | SliceStopAt(_) => true): bool
in let val () = _slice_stop_put(stop) in stopped end end

(* The same, asked after the child at index, which content node node is, was made: a stop in it is inside that child *)
fn _slice_stopped_in {node:nat} (index: int, node: int node): bool =
  case+ _slice_stop_take() of
  | ~SliceStopNone() => false
  | ~SliceStopAt(path) => let val () = _slice_stop_put(SliceStopAt(slice_inside(index, node, path))) in true end

(* Whose children a walk is at: the chapter's outside its body, those of the body or of an element in it that slices may stop in, or any other's
   (keyword: render-slice, quire#1610) *)
datatype walk_place = WalkOutside | WalkSliced | WalkWhole
(* the content count where a slice stopped: the next one's walk numbers the white space before the body again, so the body's children go on from here
   (keyword: render-slice, the numbers of a search hit and of a mark are the unsliced ones) *)
val _slice_resume_count = ref<[count:nat] int count>(0)

(* Whether the next chapter loaded is to be built in slices: a jump to a place in it (_goto) *)
val _slice_wanted = ref<bool>(false)

(* The thousandth of the chapter a jump (the scrubber) is for, landed on once the chapter is all in the page, -1 when none: the
   chapter is shown at its first page at once, and the reader's own move before then cancels it (keyword: render-slice) *)
val _part_wanted = ref<Int>(~1)
#define PART_END 1000

(* A search hit to mark once the chapter is all in the page, as the overlay finish rewrites its text (node, offset, end node, end
   offset), -1 for none (keyword: render-slice) *)
val _mark_node = ref<Int>(~1)
val _mark_offset = ref<Int>(0)
val _mark_end_node = ref<Int>(~1)
val _mark_end_offset = ref<Int>(0)

(* The later slices, in content nodes: SLICE_NEXT_NODES, or half of what is made so far when that is more. The frame after a slice is the browser's over
   all the chapter so far, so slices of one size take a time that grows with the square of its length; these are as many as the logarithm of it, and the
   last holds a third of it (keyword: render-slice, quire#1604) *)
#define SLICE_NEXT_NODES 400

fn _slice_nodes (): int = let
  val half = !_content_count / 2
in if half > SLICE_NEXT_NODES then half else SLICE_NEXT_NODES end

(* Whether the slice has made its nodes; it stops after a child whose text held pieces back too: those are the next slices' (keyword: pieces-held) *)
fn _slice_full (): bool =
  if !_slice_budget < 0 then false
  else !_content_count - !_slice_began >= !_slice_budget || content_held_from() >= 0

(* Whether slices may stop among the children of an element: one that holds blocks, whose children's layout does not wait for those to come, as a
   table's columns and a line's words do (keyword: render-slice, quire#1610) *)
fn _slice_enters {l:agz}{n:pos}{cs:$A.cells}{name_offset,name_len:nat | name_offset + name_len <= n}
  (bytes: !$A.cborrow(l, n, cs), name_offset: int name_offset, name_len: int name_len): bool =
  if !_slice_budget < 0 then false
  else case+ book_tag_of(bytes, name_offset, name_len) of
  | ~TagNone() => false
  | ~TagFound(tag) => (case+ tag of
    | $DB.BookTagArticle() => true
    | $DB.BookTagAside() => true
    | $DB.BookTagBlockquote() => true
    | $DB.BookTagDiv() => true
    | $DB.BookTagDl() => true
    | $DB.BookTagMain() => true
    | $DB.BookTagOl() => true
    | $DB.BookTagSection() => true
    | $DB.BookTagUl() => true
    | _ => false)

fun _render_nodes
  {doc_location,l:agz}{n:pos}{cs:$A.cells}{b:bool}{tree_size:nat}{parent:int | parent >= ~1}{found_count:nat} .<tree_size, 1>.
  (taken: TEXT_TAKEN(cs, n), own: OUTSIDE_OPT(cs, b) | doc: !$D.document(doc_location), data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), data_len: int n,
   as_book: bool b, parent: int parent, nodes: !$X.xml_node_list(n, tree_size), found: images(n, found_count), fragment: !fragment, place: walk_place): [new_count:nat] images(n, new_count) =
  case+ nodes of
  | $X.xml_nodes_cons(node, rest) => let
      val found = _render_node(taken, own | doc, data, bytes, data_len, as_book, parent, node, found, fragment, place)
    in _render_nodes(taken, own | doc, data, bytes, data_len, as_book, parent, rest, found, fragment, place) end
  | $X.xml_nodes_nil() => found

and _render_node
  {doc_location,l:agz}{n:pos}{cs:$A.cells}{b:bool}{tree_size:pos}{parent:int | parent >= ~1}{found_count:nat} .<tree_size, 0>.
  (taken: TEXT_TAKEN(cs, n), own: OUTSIDE_OPT(cs, b) | doc: !$D.document(doc_location), data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), data_len: int n,
   as_book: bool b, parent: int parent, node: !$X.xml_node(n, tree_size), found: images(n, found_count), fragment: !fragment, place: walk_place): [new_count:nat] images(n, new_count) =
  case+ node of
  | $X.xml_text(offset, text_len) => let
      (* white space between the page's blocks takes its numbers but
         makes no element: it would be a line of its own; inside a math
         element the text of a token is the token's, any other is not shown *)
      val () = (if !_math_inside > 0 then let
          val () = _skip_spans(taken | bytes, offset, text_len)
        in (if !_math_inside = 2 then (if parent >= 0 then (if text_len > 0 then (if text_len < 65536 then _node_text(doc, parent, data, offset, text_len) else ()) else ()) else ()) else ()) end
        else if parent < 0 then (if _blank(data, offset, text_len, 0) then _skip_spans(taken | bytes, offset, text_len)
          else _text_shown(taken | doc, data, bytes, parent, offset, text_len))
        else _text_shown(taken | doc, data, bytes, parent, offset, text_len))
    in found end
  | $X.xml_element(name_offset, name_len, attrs, children) => let
    var _tag_math = @[char][4]('m', 'a', 't', 'h')
  in
    (* which elements take a number, and which take none, is content_element_of's (#902) *)
    case+ content_element_of(data, name_offset, name_len) of
    (* Skipped: head, title, meta, link, style, script *)
    | ContentHead() => let
      (* its links to sheets are kept for the sheets' load (keyword: book sheets); a later slice made them in the first *)
      val () = (if !_slice_resuming then () else _sheets_collect(data, data_len, children))
      val () = (if !_slice_resuming then () else (case+ set_book_styles_get() of BookStylesOn() => _svg_style_nodes(data, bytes, data_len, children) | BookStylesOff() => ()))
    in found end
    | ContentSkipped() => found
    | ContentStyle() => let
      val () = (if !_slice_resuming then () else (case+ set_book_styles_get() of
        | BookStylesOn() => (if !_svg_inside > 0 then () else _svg_style_texts(data, bytes, data_len, children))
        | BookStylesOff() => ()))
    in found end
    (* Transparent: html, body (their children go to the same parent);
       their language is the page's *)
    | ContentHtml() => let
      val () = (if !_slice_resuming then () else _root_lang(doc, data, attrs))
      val () = (if !_slice_resuming then () else _root_direction(data, attrs))
    in _render_nodes(taken, own | doc, data, bytes, data_len, as_book, parent, children, found, fragment, (case+ place of WalkOutside() => WalkOutside() | _ => WalkWhole())) end
    | ContentBody() => let
      val () = (if !_slice_resuming then () else _root_lang(doc, data, attrs))
      val () = (if !_slice_resuming then () else _root_direction(data, attrs))
      val () = (if !_slice_resuming then () else _body_make(own | doc, bytes, as_book, name_offset, name_len))
    in
      case+ place of
      | WalkOutside() => let
          val () = (if !_slice_resuming then !_content_count := !_slice_resume_count else ())
          val () = !_slice_began := !_content_count
          val found = (case+ _slice_stop_take() of
            | ~SliceStopNone() => _render_sliced(taken, own | doc, data, bytes, data_len, as_book, parent, children, found, fragment, 0, 0)
            | ~SliceStopAt(path) => _render_from(taken, own | doc, data, bytes, data_len, as_book, parent, children, found, fragment, path)): [new_count:nat] images(n, new_count)
          (* the next slice goes on from here: what follows the body (its white space) takes numbers in each walk, and in none of them before the body's children *)
          val () = !_slice_resume_count := !_content_count
        in found end
      (* a body in the body is as any element that takes no number *)
      | _ => _render_nodes(taken, own | doc, data, bytes, data_len, as_book, parent, children, found, fragment, WalkWhole())
    end
    (* Void: br, hr, img *)
    | ContentBreak() => let
      val content_node = _next_content_node()
      val () = _add_content_node(own | doc, data, bytes, as_book, parent, content_node, 1, name_offset, name_len)
      val () = _align_mark(doc, content_node, publisher_aligns_next(name_offset))
    in found end
    | ContentRule() => let
      val content_node = _next_content_node()
      val () = _add_content_node(own | doc, data, bytes, as_book, parent, content_node, 2, name_offset, name_len)
      val () = _align_mark(doc, content_node, publisher_aligns_next(name_offset))
    in found end
    | ContentImage() => let
      (* An image: shown once its bytes are read from the book
         (_load_images); until then its src is an empty data URL *)
      val content_node = _next_content_node()
      val () = _add_content_node(own | doc, data, bytes, as_book, parent, content_node, 3, name_offset, name_len)
      val () = _align_mark(doc, content_node, publisher_aligns_next(name_offset))
      val () = _node_src_empty(doc, content_node)
      var _attr_alt = @[char][3]('a', 'l', 't')
      val () = (case+ find_attr(data, attrs, _attr_alt, 3) of
        | ~xspan_at(alt_start, alt_len) =>
          if alt_len < 65536 then _node_attr(doc, content_node, $D.Alt, data, alt_start, alt_len)
          else let
            val (_ | cut) = cut_find(bytes, alt_start, alt_len)
          in _node_attr(doc, content_node, $D.Alt, data, alt_start, cut) end
        | ~xspan_none() => _node_attr_literal(doc, content_node, $D.Alt, "image")): void
      var _attr_src = @[char][3]('s', 'r', 'c')
    in
      case+ find_attr(data, attrs, _attr_src, 3) of
      | ~xspan_at(src_start, src_len) => images_cons(content_node, src_start, src_len, found)
      | ~xspan_none() => found
    end
    (* An SVG <image> (a cover page's usual form): shown as an <img>,
       its source xlink:href, or href *)
    | ContentSvgImage() => let
      val content_node = _next_content_node()
      val () = _add_content_node(own | doc, data, bytes, as_book, parent, content_node, 4, name_offset, name_len)
      val () = _node_src_empty(doc, content_node)
      val () = _node_attr_literal(doc, content_node, $D.Alt, "image")
      var _attr_xlink_href = @[char][10]('x', 'l', 'i', 'n', 'k', ':', 'h', 'r', 'e', 'f')
      var _attr_href = @[char][4]('h', 'r', 'e', 'f')
    in
      case+ find_attr(data, attrs, _attr_xlink_href, 10) of
      | ~xspan_at(src_start, src_len) => images_cons(content_node, src_start, src_len, found)
      | ~xspan_none() => (case+ find_attr(data, attrs, _attr_href, 4) of
        | ~xspan_at(src_start, src_len) => images_cons(content_node, src_start, src_len, found)
        | ~xspan_none() => found)
    end
    | ContentOther() =>
    (if !_math_inside > 0 || xml_name_eq(data, name_offset, name_len, _tag_math, 4) then let
      val content_node = _next_content_node()
      val made = _math_add(doc, data, data_len, parent, content_node, name_offset, name_len)
      val () = (if made then _math_attrs(doc, data, data_len, attrs, content_node) else ())
      val () = (if made then _align_mark(doc, content_node, publisher_aligns_next(name_offset)) else ())
      val saved = !_math_inside
      val () = !_math_inside := (if made then (if _math_token(data, name_offset, name_len) then 2 else 1) else 1)
      val child_parent = (if made then content_node else parent): [child:int | child >= ~1] int child
      val found = _render_nodes(taken, own | doc, data, bytes, data_len, as_book, child_parent, children, found, fragment, WalkWhole())
      val () = !_math_inside := saved
    in found end
    else let
      (* an inline svg is drawn as a picture of its own bytes (an <img> whose
         source is a blob: no script, no outside load, its own style scope),
         and its children are still made, numbered as ever, but never seen:
         the page's own style must not reach into it (#411) and its <style>
         must not reach out *)
      var _tag_svg = @[char][3]('s', 'v', 'g')
      val svg_end = (if name_len = 3 then (if xml_name_eq(data, name_offset, name_len, _tag_svg, 3) then _svg_extent(data, data_len, name_offset) else ~1) else ~1): [after:int | after >= ~1; after <= n] int after
      val content_node = _next_content_node()
      val () = (if svg_end > 0 then _add_content_node(own | doc, data, bytes, as_book, parent, content_node, 4, name_offset, name_len) else _add_content_node(own | doc, data, bytes, as_book, parent, content_node, 0, name_offset, name_len))
      val () = (if svg_end > 0 then let
          val () = _node_src_empty(doc, content_node)
        in _node_attr_literal(doc, content_node, $D.Alt, "image") end else ())
      val () = (if svg_end > 0 then !_svg_inside := !_svg_inside + 1 else ())
      val () = _fragment_check(data, attrs, fragment, content_node)
      val () = _pass_attrs(doc, data, attrs, content_node)
      val () = _book_names(own | data, bytes, as_book, attrs, content_node)
      val () = _book_style(own | data, bytes, as_book, attrs, content_node)
      val () = _block_direction(doc, data, attrs, parent, content_node)
      (* an audio or video element is played, with the browser's own
         controls and never by itself; its source (or its <source>
         children's) is the book's entry, given once the chapter is shown
         (quire#424) *)
      var _tag_audio = @[char][5]('a', 'u', 'd', 'i', 'o')
      var _tag_video = @[char][5]('v', 'i', 'd', 'e', 'o')
      var _tag_source = @[char][6]('s', 'o', 'u', 'r', 'c', 'e')
      var _attr_src = @[char][3]('s', 'r', 'c')
      var _attr_poster = @[char][6]('p', 'o', 's', 't', 'e', 'r')
      val is_video = xml_name_eq(data, name_offset, name_len, _tag_video, 5)
      val is_media = (if xml_name_eq(data, name_offset, name_len, _tag_audio, 5) then true else is_video): bool
      (* the browser's own controls, and the file read ahead only as far as its
         length and size (metadata): never played by itself (no autoplay) *)
      val () = (if is_media then _node_attr_literal(doc, content_node, $D.Controls, "controls") else ())
      val () = (if is_media then _node_attr_literal(doc, content_node, $D.Preload, "metadata") else ())
      val is_source = xml_name_eq(data, name_offset, name_len, _tag_source, 6)
      (* a <source>'s file is given to the media element itself: a source
         given its src after it is inserted is not looked at again *)
      val found = (if is_media then
          (case+ find_attr(data, attrs, _attr_src, 3) of
           | ~xspan_at(src_start, src_len) => images_media(content_node, MediaFileSrc(), src_start, src_len, found)
           | ~xspan_none() => found)
        else if is_source then
          (if parent >= 0 then
            (case+ find_attr(data, attrs, _attr_src, 3) of
             | ~xspan_at(src_start, src_len) => images_media(parent, MediaFileSource(), src_start, src_len, found)
             | ~xspan_none() => found)
           else found)
        else found): [new_count:nat] images(n, new_count)
      (* a video's poster is the book's file too *)
      val found = (if is_video then
          (case+ find_attr(data, attrs, _attr_poster, 6) of
           | ~xspan_at(poster_start, poster_len) => images_media(content_node, MediaFilePoster(), poster_start, poster_len, found)
           | ~xspan_none() => found)
        else found): [new_count:nat] images(n, new_count)
      val () = _size_mark(doc, content_node, publisher_sizes_step(name_offset))
      val marks = publisher_aligns_next(name_offset)
      val () = _align_mark(doc, content_node, marks)
      (* a note's class replaces the hidden one: both when the publisher hid the note (keyword: publisher hidden) *)
      val () = (if _note_text(data, attrs) then (if marks.1 then _node_attr_literal(doc, content_node, $D.Class, "note-text hidden-by-book")
        else _node_attr_literal(doc, content_node, $D.Class, "note-text")) else ())
      val () = (if _render_shown() then _break_check(data, attrs, content_node) else ())
      var _tag_ruby = @[char][4]('r', 'u', 'b', 'y')
      val () = (if xml_name_eq(data, name_offset, name_len, _tag_ruby, 4) then _ruby_mark() else ())
      (* what is drawn as a picture of its bytes is no element whose children are shown *)
      val sliced = (case+ place of WalkSliced() => if svg_end > 0 then false else _slice_enters(bytes, name_offset, name_len) | _ => false): bool
      var _tag_a = @[char][1]('a')
      val found = (if xml_name_eq(data, name_offset, name_len, _tag_a, 1) then let
          val found = _render_nodes(taken, own | doc, data, bytes, data_len, as_book, content_node, children, found, fragment, WalkWhole())
        in _link(doc, data, attrs, content_node, !_content_count, found) end
        else if sliced then _render_sliced(taken, own | doc, data, bytes, data_len, as_book, content_node, children, found, fragment, 0, 0)
        else _render_nodes(taken, own | doc, data, bytes, data_len, as_book, content_node, children, found, fragment, WalkWhole())): [new_count:nat] images(n, new_count)
      (* the clip of the chapter's overlay that reads this element, by its
         id: its content nodes, this one's and its children's; the slice that makes the last of them does it (_render_inside) *)
      val () = (if (if sliced then _slice_stopped() else false) then () else _clip_match(data, attrs, content_node, !_content_count))
      val () = (if svg_end > 0 then !_svg_inside := !_svg_inside - 1 else ())
      var _attr_xmlns = @[char][5]('x', 'm', 'l', 'n', 's')
      var _attr_xmlns_xlink = @[char][11]('x', 'm', 'l', 'n', 's', ':', 'x', 'l', 'i', 'n', 'k')
      val found = (if svg_end >= name_offset + 3 then let
          val add_xmlns = (case+ find_attr(data, attrs, _attr_xmlns, 5) of ~xspan_at(_, _) => false | ~xspan_none() => true): bool
          val add_xlink = (case+ find_attr(data, attrs, _attr_xmlns_xlink, 11) of ~xspan_at(_, _) => false | ~xspan_none() => true): bool
        in images_svg(content_node, name_offset + 3, svg_end, add_xmlns, add_xlink, found) end
        else found): [new_count:nat] images(n, new_count)
    in found end)
  end

(* How many elements a child of the body is in the page, made of its content nodes: a text its pieces, white space none, an element one
   (nothing for one that takes no number), a body or an html in it at most its nodes (keyword: rest-held) *)
and _elements_made {l:agz}{n:pos}{tree_size:pos} .<tree_size, 0>. (data: !$A.borrow(byte, l, n), node: !$X.xml_node(n, tree_size), made: Int): Int =
  case+ node of
  | $X.xml_text(offset, text_len) => if _blank(data, offset, text_len, 0) then 0 else made
  | $X.xml_element(name_offset, name_len, _, _) => (case+ content_element_of(data, name_offset, name_len) of
    | ContentHtml() => made
    | ContentBody() => made
    | _ => if made > 0 then 1 else 0)

(* The children of the body, or of an element in it that slices may stop in, from child skip on: made while the slice's budget lasts, then
   where to go on from is left in _slice_stop (keyword: render-slice) *)
and _render_sliced
  {doc_location,l:agz}{n:pos}{cs:$A.cells}{b:bool}{tree_size:nat}{parent:int | parent >= ~1}{found_count:nat} .<tree_size, 1>.
  (taken: TEXT_TAKEN(cs, n), own: OUTSIDE_OPT(cs, b) | doc: !$D.document(doc_location), data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), data_len: int n,
   as_book: bool b, parent: int parent, nodes: !$X.xml_node_list(n, tree_size), found: images(n, found_count), fragment: !fragment, index: int, skip: int): [new_count:nat] images(n, new_count) =
  case+ nodes of
  | $X.xml_nodes_cons(node, rest) =>
    if index < skip then _render_sliced(taken, own | doc, data, bytes, data_len, as_book, parent, rest, found, fragment, index + 1, skip)
    else if _slice_full() then let
      val () = _slice_stop_put(SliceStopAt(slice_before(index)))
    in found end
    else let
      val before = !_content_count
      (* the children held back by their number are the body's (keyword: rest-held) *)
      val () = (if parent < 0 then _child_mark(before) else ())
      val found = _render_node(taken, own | doc, data, bytes, data_len, as_book, parent, node, found, fragment, WalkSliced())
      val () = (if parent < 0 then !_child_count := !_child_count + _elements_made(data, node, !_content_count - before) else ())
    in
      if _slice_stopped_in(index, before) then found
      else _render_sliced(taken, own | doc, data, bytes, data_len, as_book, parent, rest, found, fragment, index + 1, skip)
    end
  | $X.xml_nodes_nil() => found

(* The same children from where the slice before stopped, path *)
and _render_from
  {doc_location,l:agz}{n:pos}{cs:$A.cells}{b:bool}{tree_size:nat}{parent:int | parent >= ~1}{found_count:nat}{depth:nat} .<tree_size, 2>.
  (taken: TEXT_TAKEN(cs, n), own: OUTSIDE_OPT(cs, b) | doc: !$D.document(doc_location), data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), data_len: int n,
   as_book: bool b, parent: int parent, nodes: !$X.xml_node_list(n, tree_size), found: images(n, found_count), fragment: !fragment, path: slice_path(depth)): [new_count:nat] images(n, new_count) =
  case+ path of
  | ~slice_before(skip) => _render_sliced(taken, own | doc, data, bytes, data_len, as_book, parent, nodes, found, fragment, 0, skip)
  | ~slice_inside(inside, made, deeper) => _render_inside(taken, own | doc, data, bytes, data_len, as_book, parent, nodes, found, fragment, 0, inside, made, deeper)

(* The same children from inside the child inside, which is content node made: its own from where path says, then those after it *)
and _render_inside
  {doc_location,l:agz}{n:pos}{cs:$A.cells}{b:bool}{tree_size:nat}{parent:int | parent >= ~1}{found_count:nat}{made,depth:nat} .<tree_size, 1>.
  (taken: TEXT_TAKEN(cs, n), own: OUTSIDE_OPT(cs, b) | doc: !$D.document(doc_location), data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), data_len: int n,
   as_book: bool b, parent: int parent, nodes: !$X.xml_node_list(n, tree_size), found: images(n, found_count), fragment: !fragment, index: int, inside: int, made: int made, path: slice_path(depth)): [new_count:nat] images(n, new_count) =
  case+ nodes of
  | $X.xml_nodes_cons(node, rest) =>
    if index < inside then _render_inside(taken, own | doc, data, bytes, data_len, as_book, parent, rest, found, fragment, index + 1, inside, made, path)
    else let
      val found = (case+ node of
        | $X.xml_element(_, _, attrs, children) => let
            val found = _render_from(taken, own | doc, data, bytes, data_len, as_book, made, children, found, fragment, path)
            val () = (if _slice_stopped() then () else _clip_match(data, attrs, made, !_content_count))
          in found end
        | $X.xml_text(_, _) => let val () = _slice_path_free(path) in found end): [new_count:nat] images(n, new_count)
    in
      if _slice_stopped_in(index, made) then found
      else _render_sliced(taken, own | doc, data, bytes, data_len, as_book, parent, rest, found, fragment, index + 1, 0)
    end
  | $X.xml_nodes_nil() => let val () = _slice_path_free(path) in found end

(* The length of the directory part of the name [name_offset, name_offset + name_len) of the
   file: up to and including its last '/', 0 when it has none *)
fn _opf_prefix_len {file_size:pos}{name_offset:nat}{name_len:pos | name_offset + name_len <= file_size; name_len < 65536}
  (serial: int, file_size: int file_size, name_offset: int name_offset, name_len: int name_len): [dir_len:nat | dir_len <= name_len] int dir_len = let
  val buf = $A.alloc<byte>(name_len)
  val _ = book_read(serial, file_size, name_offset, buf, name_len)
  val dir_len = path_dir_end(buf, name_len)
  val () = $A.free<byte>(buf)
in dir_len end

(* ============================================================
   Images: read from the book, shown in the chapter's <img> elements
   ============================================================ *)

(* The image viewer's image's id, "image-full" *)
fn _viewer_id (): [l:agz][id_len:pos | id_len <= 16] @($A.arr(byte, l, id_len), int id_len) = let
  val id = $A.alloc<byte>(10)
  val () = $A.write_text(id, 0, $A.text_lit("image-full"), 10)
in @(id, 10) end

(* The id of the image an image's bytes go to: the content node's, or
   the viewer's *)
fn _src_id {node:nat} (node: int node, in_viewer: bool): [l:agz][id_len:pos | id_len <= 16] @($A.arr(byte, l, id_len), int id_len) =
  if in_viewer then _viewer_id() else _number_id("c", node, 3)

(* The images of the chapter shown: each one's content node and the
   path of its entry in the book, path[0, path_len) *)
datavtype pictures(int) =
  | pictures_nil(0) of ()
  | {count:nat}{l:agz}{path_len:pos | path_len < 65536} pictures_cons(count + 1) of (int, $A.arr(byte, l, path_len), int path_len, pictures(count))

fun pictures_free {count:nat} .<count>. (entries: pictures(count)): void =
  case+ entries of
  | ~pictures_nil() => ()
  | ~pictures_cons(_, path, _, rest) => let val () = $A.free<byte>(path) in pictures_free(rest) end

datavtype pictures_cell = {count:nat} PicturesCell of pictures(count)

val _pictures = ref<pictures_cell>(PicturesCell(pictures_nil()))

fn _pictures_take (): pictures_cell = let
  var cell: pictures_cell = PicturesCell(pictures_nil())
  val () = ref_exch_elt<pictures_cell>(_pictures, cell)
in cell end

fn _pictures_put (new_cell: pictures_cell): void = let
  var cell: pictures_cell = new_cell
  val () = ref_exch_elt<pictures_cell>(_pictures, cell)
  val+ ~PicturesCell(old) = cell
in pictures_free(old) end

(* The entries of the content nodes before limit; the others are given up (keyword: spread-in-place) *)
fun _pictures_below {count:nat} .<count>. (entries: pictures(count), limit: int): [rest:nat] pictures(rest) =
  case+ entries of
  | ~pictures_nil() => pictures_nil()
  | ~pictures_cons(node, path, path_len, rest) =>
    if node < limit then pictures_cons(node, path, path_len, _pictures_below(rest, limit))
    else let
      val () = $A.free<byte>(path)
    in _pictures_below(rest, limit) end

fn _pictures_push {l:agz}{path_len:pos | path_len < 65536} (node: int, path: $A.arr(byte, l, path_len), path_len: int path_len): void = let
  val+ ~PicturesCell(rest) = _pictures_take()
in _pictures_put(PicturesCell(pictures_cons(node, path, path_len, rest))) end

(* The images of the book whose manifest item has a fallback that the reader
   shows: each one's entry path, the path of the entry its fallbacks lead to,
   and whether the engine draws the item's own type. One it does not draw (EPUB
   3.3 §3.3, the suite's pub-foreign_image) is shown as its fallback; one it
   draws (JPEG XL, quire#1061) is shown as itself, and as its
   fallback only if the engine fails to draw it (_retry_show). Found once, with
   the spine (_fallbacks_collect), and forgotten with the next book's *)
datavtype image_fallbacks(int) =
  | image_fallbacks_nil(0) of ()
  | {count:nat}{item_l:agz}{item_len:pos | item_len < 65536}{target_l:agz}{target_len:pos | target_len < 65536}
    image_fallbacks_cons(count + 1) of ($A.arr(byte, item_l, item_len), int item_len, $A.arr(byte, target_l, target_len), int target_len, bool, image_fallbacks(count))

fun image_fallbacks_free {count:nat} .<count>. (entries: image_fallbacks(count)): void =
  case+ entries of
  | ~image_fallbacks_nil() => ()
  | ~image_fallbacks_cons(item, _, target, _, _, rest) => let
      val () = $A.free<byte>(item)
      val () = $A.free<byte>(target)
    in image_fallbacks_free(rest) end

datavtype image_fallbacks_cell = {count:nat} ImageFallbacksCell of image_fallbacks(count)

val _image_fallbacks = ref<image_fallbacks_cell>(ImageFallbacksCell(image_fallbacks_nil()))

fn _image_fallbacks_take (): image_fallbacks_cell = let
  var cell: image_fallbacks_cell = ImageFallbacksCell(image_fallbacks_nil())
  val () = ref_exch_elt<image_fallbacks_cell>(_image_fallbacks, cell)
in cell end

fn _image_fallbacks_put (new_cell: image_fallbacks_cell): void = let
  var cell: image_fallbacks_cell = new_cell
  val () = ref_exch_elt<image_fallbacks_cell>(_image_fallbacks, cell)
  val+ ~ImageFallbacksCell(old) = cell
in image_fallbacks_free(old) end

(* A path of a book's entry, kept; none when there is none. The index is how many are kept *)
datavtype path_kept(int) =
  | {l:agz}{path_len:pos | path_len < 65536} KeptPath(1) of ($A.arr(byte, l, path_len), int path_len)
  | NoKeptPath(0) of ()

vtypedef kept_path = [kept:nat] path_kept(kept)

fn kept_path_free (kept: kept_path): void =
  case+ kept of
  | ~KeptPath(path, _) => $A.free<byte>(path)
  | ~NoKeptPath() => ()

(* Whether the first len bytes of the array and of the borrowed path are
   the same, from byte i *)
fun _path_same {l1,l2:agz}{n1,n2:pos}{len:nat | len <= n1; len <= n2}{i:nat | i <= len} .<len - i>.
  (kept: !$A.arr(byte, l1, n1), path: !$A.borrow(byte, l2, n2), len: int len, i: int i): bool =
  if i >= len then true
  else if byte2int0($A.get<byte>(kept, i)) <> byte2int0($A.read<byte>(path, i)) then false
  else _path_same(kept, path, len, i + 1)

(* What the fallbacks of an image lead to: the path of the entry, copied, and
   whether the engine draws the image's own type; or that it has no fallback *)
datavtype fallback_found =
  | {l:agz}{path_len:pos | path_len < 65536} FallbackFound of ($A.arr(byte, l, path_len), int path_len, bool)
  | NoFallbackFound of ()

(* The fallback of the image at path[0, path_len) *)
fun _image_fallback_find {count:nat}{l:agz}{path_len:pos} .<count>.
  (entries: !image_fallbacks(count), path: !$A.borrow(byte, l, path_len), path_len: int path_len): fallback_found =
  case+ entries of
  | image_fallbacks_nil() => NoFallbackFound()
  | @image_fallbacks_cons(item, item_len, target, target_len, drawn, rest) =>
    if item_len = path_len then
      (if _path_same(item, path, item_len, 0) then let
         val copy = $A.alloc<byte>(target_len)
         val () = _fragment_duplicate(target, copy, target_len, 0)
         val copy_len = target_len
         val is_drawn = drawn
         prval () = fold@(entries)
       in FallbackFound(copy, copy_len, is_drawn) end
       else let
         val found = _image_fallback_find(rest, path, path_len)
         prval () = fold@(entries)
       in found end)
    else let
      val found = _image_fallback_find(rest, path, path_len)
      prval () = fold@(entries)
    in found end

(* A content node's image (or the viewer's, when in_viewer): the n bytes of
   data, of type mime *)
fn _set_src {node:nat}{l:agz}{n:pos}{mime_len:pos | mime_len <= 24}
  (node: int node, in_viewer: bool, data: !$A.borrow(byte, l, n), n: int n, mime: string mime_len): void = let
  val mime_len = g1u2i(string1_length(mime))
  val mime_buf = $A.alloc<byte>(mime_len)
  val _ = _put(mime_buf, 0, mime)
  val @(mime_frozen, mime_bytes) = $A.freeze<byte>(mime_buf)
  (* the content node's image, or the image viewer's (image-full) *)
  val @(image_id, image_id_len) = _src_id(node, in_viewer)
  val @(id_frozen, id_bytes) = $A.freeze<byte>(image_id)
  val () = $BDOM.set_image_src(id_bytes, image_id_len, data, n, mime_bytes, mime_len)
  val () = release_bytes(id_frozen, id_bytes)
in release_bytes(mime_frozen, mime_bytes) end

(* Whether what was read for content node node of the chapter that load generation put in the page is still for the page: that chapter is
   still in it, whatever loads began since (one may show nothing, or the page shown), and the node was not given up with the page beside
   (_facing_drop; keyword: late-file, spread-in-place) *)
fn _node_awaited (node: int, generation: int): bool = if !_shown_generation = generation then node < !_content_count else false

(* The images the engine draws whose manifest item has a fallback (JPEG XL,
   quire#1061), while the engine may still fail to draw them:
   each one's book (serial, size), content node (0 for the viewer's) and
   whether it is the viewer's, the load whose chapter it belongs to, and the path
   of the fallback's entry. Bridge tells the app which image the engine failed
   to draw, by its element's id (image_error); the fallback is then shown
   (_retry_show). An entry is there from the moment its element has the image's
   file (_file_shown), so the element failing before, on its empty source, is
   not taken for the file's failure (quire#1550), and is taken out when its
   image is shown again or fails, so a fallback that fails too is not tried
   again; all of them are dropped with the chapter *)
datavtype image_retries(int) =
  | image_retries_nil(0) of ()
  | {count:nat}{file_size:pos}{node:nat}{l:agz}{path_len:pos | path_len < 65536}
    image_retries_cons(count + 1) of (int, int file_size, int node, bool, int, $A.arr(byte, l, path_len), int path_len, image_retries(count))

fun image_retries_free {count:nat} .<count>. (entries: image_retries(count)): void =
  case+ entries of
  | ~image_retries_nil() => ()
  | ~image_retries_cons(_, _, _, _, _, path, _, rest) => let
      val () = $A.free<byte>(path)
    in image_retries_free(rest) end

datavtype image_retries_cell = {count:nat} ImageRetriesCell of image_retries(count)

val _image_retries = ref<image_retries_cell>(ImageRetriesCell(image_retries_nil()))

fn _image_retries_take (): image_retries_cell = let
  var cell: image_retries_cell = ImageRetriesCell(image_retries_nil())
  val () = ref_exch_elt<image_retries_cell>(_image_retries, cell)
in cell end

fn _image_retries_put (new_cell: image_retries_cell): void = let
  var cell: image_retries_cell = new_cell
  val () = ref_exch_elt<image_retries_cell>(_image_retries, cell)
  val+ ~ImageRetriesCell(old) = cell
in image_retries_free(old) end

(* The entries of the content nodes before limit, and the viewer's; the others are given up (keyword: spread-in-place) *)
fun _image_retries_below {count:nat} .<count>. (entries: image_retries(count), limit: int): [rest:nat] image_retries(rest) =
  case+ entries of
  | ~image_retries_nil() => image_retries_nil()
  | ~image_retries_cons(serial, file_size, node, in_viewer, generation, path, path_len, rest) =>
    if (if in_viewer then true else node < limit) then
      image_retries_cons(serial, file_size, node, in_viewer, generation, path, path_len, _image_retries_below(rest, limit))
    else let
      val () = $A.free<byte>(path)
    in _image_retries_below(rest, limit) end

(* Whether the first len bytes of two arrays are the same, from byte i *)
fun _arrays_same {l1,l2:agz}{n1,n2:pos}{len:nat | len <= n1; len <= n2}{i:nat | i <= len} .<len - i>.
  (first: !$A.arr(byte, l1, n1), second: !$A.arr(byte, l2, n2), len: int len, i: int i): bool =
  if i >= len then true
  else if byte2int0($A.get<byte>(first, i)) <> byte2int0($A.get<byte>(second, i)) then false
  else _arrays_same(first, second, len, i + 1)

(* The fallback kept for an element, taken out of the list *)
datavtype retry_found =
  | {file_size:pos}{node:nat}{l:agz}{path_len:pos | path_len < 65536}
    RetryFound of (int, int file_size, int node, bool, int, $A.arr(byte, l, path_len), int path_len)
  | NoRetry of ()

(* The entry of the list for the element whose id is id[0, id_len), taken
   out of it, and the rest of the list *)
fun _retry_pull {count:nat}{l:agz}{id_len:pos | id_len <= 16} .<count>.
  (entries: image_retries(count), id: !$A.arr(byte, l, id_len), id_len: int id_len)
  : [rest:nat] @(retry_found, image_retries(rest)) =
  case+ entries of
  | ~image_retries_nil() => @(NoRetry(), image_retries_nil())
  | ~image_retries_cons(serial, file_size, node, in_viewer, generation, path, path_len, rest) => let
      val @(own_id, own_len) = _src_id(node, in_viewer)
      val same = (if own_len = id_len then _arrays_same(own_id, id, own_len, 0) else false)
      val () = $A.free<byte>(own_id)
    in
      if same then @(RetryFound(serial, file_size, node, in_viewer, generation, path, path_len), rest)
      else let
        val @(found, others) = _retry_pull(rest, id, id_len)
      in @(found, image_retries_cons(serial, file_size, node, in_viewer, generation, path, path_len, others)) end
    end

(* Forgets the fallback kept for a content node's image (or the viewer's) *)
fn _retry_forget {node:nat} (node: int node, in_viewer: bool): void = let
  val @(id, id_len) = _src_id(node, in_viewer)
  val+ ~ImageRetriesCell(entries) = _image_retries_take()
  val @(older, others) = _retry_pull(entries, id, id_len)
  val () = _image_retries_put(ImageRetriesCell(others))
  val () = $A.free<byte>(id)
in
  case+ older of
  | ~NoRetry() => ()
  | ~RetryFound(_, _, _, _, _, path, _) => $A.free<byte>(path)
end

(* Keeps the fallback at target[0, target_len) for a content node's image
   (or the viewer's) that the engine may fail to draw *)
fn _retry_keep {file_size:pos}{node:nat}{l:agz}{target_len:pos | target_len < 65536}
  (serial: int, file_size: int file_size, node: int node, in_viewer: bool, generation: int,
   target: $A.arr(byte, l, target_len), target_len: int target_len): void = let
  val+ ~ImageRetriesCell(entries) = _image_retries_take()
in
  _image_retries_put(ImageRetriesCell(image_retries_cons(serial, file_size, node, in_viewer, generation, target, target_len, entries)))
end

(* A content node's image (or the viewer's) is given its file, the n bytes of data, of type mime: from now on a failure of the
   element is the file's, so the fallback, when it has one, is kept for it (_retry_show) *)
fn _file_shown {file_size:pos}{node:nat}{l:agz}{n:pos}{mime_len:pos | mime_len <= 24}
  (serial: int, file_size: int file_size, node: int node, in_viewer: bool, generation: int,
   fallback: kept_path, data: !$A.borrow(byte, l, n), n: int n, mime: string mime_len): void = let
  val () = _set_src(node, in_viewer, data, n, mime)
  val () = _retry_forget(node, in_viewer)
  val () = (case+ fallback of
    | ~NoKeptPath() => ()
    | ~KeptPath(target, target_len) => _retry_keep(serial, file_size, node, in_viewer, generation, target, target_len))
in if in_viewer then () else _copy_stale() end

(* A content node's image, the entry named path[0, path_len) of the book's
   file_size-byte file (book serial): shown now when it is stored, once decompressed when it
   is deflated (unless the chapter of load generation is no longer in the page);
   when it is missing or cannot be read, its fallback is shown in its place, or nothing when it has none *)
fun _show_image_entry {file_size:pos}{node,kept:nat}{l:agz}{path_len:pos} .<kept, 1>.
  (serial: int, file_size: int file_size, node: int node, in_viewer: bool, generation: int,
   fallback: path_kept(kept), path: !$A.borrow(byte, l, path_len), path_len: int path_len): void = let
  val mime = mime_of(path, path_len)
in
  case+ book_zip_read(serial, file_size, path, path_len) of
  | ~ZipMissing() => _show_fallback(serial, file_size, node, in_viewer, generation, fallback)
  | ~ZipGot(owner, compressed, compressed_size, method, _, _, _) =>
    case+ method of
    | $Z.Stored() => let
      val @(compressed_frozen, compressed_bytes) = $A.freeze<byte>(compressed)
      val () = _file_shown(serial, file_size, node, in_viewer, generation, fallback, compressed_bytes, compressed_size, mime)
      val () = $A.drop<byte>(compressed_frozen, compressed_bytes)
    in piece_free(owner, $A.thaw<byte>(compressed_frozen)) end
    | $Z.Deflated() => let
      val @(compressed_frozen, compressed_bytes) = $A.freeze<byte>(compressed)
      val decompressing = decompress(compressed_bytes, compressed_size, zip_compression(method))
      val () = $A.drop<byte>(compressed_frozen, compressed_bytes)
      val () = piece_free(owner, $A.thaw<byte>(compressed_frozen))
    in
      $P.finish<decompressed>(decompressing, llam(inflated) => let
        val awaited = (if in_viewer then !_shown_generation = generation else _node_awaited(node, generation)): bool
        val fallback = (if awaited then fallback else let val () = kept_path_free(fallback) in NoKeptPath() end): [left:nat | left <= kept] path_kept(left)
      in
        case+ take_decompressed(inflated) of
        | ~NoContentBytes() => _show_fallback(serial, file_size, node, in_viewer, generation, fallback)
        | ~ContentBytes(content_owner, content, content_len) => let
            val @(content_frozen, content_bytes) = $A.freeze<byte>(content)
            val () = (if awaited then _file_shown(serial, file_size, node, in_viewer, generation, fallback, content_bytes, content_len, mime)
              else kept_path_free(fallback))
            val () = $A.drop<byte>(content_frozen, content_bytes)
          in piece_free(content_owner, $A.thaw<byte>(content_frozen)) end
      end)
    end
end

(* The fallback of a content node's image (or the viewer's) whose file cannot be drawn; with none, it stays empty, as a
   browser leaves an image it cannot load: a book's images are decorative (alt="") *)
and _show_fallback {file_size:pos}{node,kept:nat} .<kept, 0>.
  (serial: int, file_size: int file_size, node: int node, in_viewer: bool, generation: int, fallback: path_kept(kept)): void =
  case+ fallback of
  | ~NoKeptPath() => ()
  | ~KeptPath(target, target_len) => let
      val @(target_frozen, target_bytes) = $A.freeze<byte>(target)
      val () = _show_image_entry(serial, file_size, node, in_viewer, generation, NoKeptPath(), target_bytes, target_len)
    in release_bytes(target_frozen, target_bytes) end

(* The engine failed to draw the image whose element's id is id[0, id_len):
   its fallback is shown, when one is kept for it and the chapter it belongs
   to is still in the page *)
fn _retry_show {l:agz}{id_len:pos | id_len <= 16} (id: !$A.arr(byte, l, id_len), id_len: int id_len): void = let
  val+ ~ImageRetriesCell(entries) = _image_retries_take()
  val @(found, others) = _retry_pull(entries, id, id_len)
  val () = _image_retries_put(ImageRetriesCell(others))
in
  case+ found of
  | ~NoRetry() => ()
  | ~RetryFound(serial, file_size, node, in_viewer, generation, path, path_len) =>
    if !_shown_generation = generation then _show_fallback(serial, file_size, node, in_viewer, generation, KeptPath(path, path_len))
    else $A.free<byte>(path)
end

(* A content node's image, the entry named path[0, path_len): or, when
   the manifest item of that entry is a type the reader does not show
   and its fallbacks lead to one it does, that fallback's entry. When the
   item is a type the engine draws and may fail to (JPEG XL, quire#1061),
   the entry itself is shown, and the fallback only if it cannot
   be read or the engine fails to draw it (_retry_show) *)
fn _show_image {file_size:pos}{node:nat}{l:agz}{path_len:pos}
  (serial: int, file_size: int file_size, node: int node, in_viewer: bool, generation: int,
   path: !$A.borrow(byte, l, path_len), path_len: int path_len): void = let
  val () = _retry_forget(node, in_viewer)
  val cell = _image_fallbacks_take()
  val+ @ImageFallbacksCell(entries) = cell
  val found = _image_fallback_find(entries, path, path_len)
  prval () = fold@(cell)
  val () = _image_fallbacks_put(cell)
in
  case+ found of
  | ~NoFallbackFound() => _show_image_entry(serial, file_size, node, in_viewer, generation, NoKeptPath(), path, path_len)
  | ~FallbackFound(target, target_len, drawn) =>
    if drawn then _show_image_entry(serial, file_size, node, in_viewer, generation, KeptPath(target, target_len), path, path_len)
    else _show_fallback(serial, file_size, node, in_viewer, generation, KeptPath(target, target_len))
end

(* The engine failed to draw the image whose element's id the failed event
   names (bridge's image_error): its fallback is shown, when the manifest gave
   the image one and the engine draws the image's type (JPEG XL, quire#1061).
   An id over 16 bytes is none of the app's images' *)
#pub fun reader_image_failed (failed: $IE.image_error): void

implement reader_image_failed (failed) =
  case+ failed of
  | ~$IE.ImageFailed(blob) => let
      val id_len = $BD.blob_len(blob)
    in
      if id_len <= 0 then $BD.blob_free(blob)
      else if id_len > 16 then $BD.blob_free(blob)
      else let
        val id = $A.alloc<byte>(id_len)
        val () = $BD.blob_read(blob, 0, id, id_len)
        val () = $BD.blob_free(blob)
        val () = _retry_show(id, id_len)
      in $A.free<byte>(id) end
    end

(* ============================================================
   Audio and video elements of the chapter (quire#450)
   ============================================================ *)

(* The blob: URLs made of the book's files for the media elements of the
   chapters shown: each one's content node, which URL of it (its src or its
   poster), the rank of the file in its chapter (where its src starts: a
   file earlier in the chapter wins, as a source earlier in the element does)
   and the URL, which is revoked when the chapter is left or the book is
   closed (reader_closing) *)
datavtype media_urls(int) =
  | media_urls_nil(0) of ()
  | {count:nat}{node:nat}{l:agz}{url_len:pos | url_len < 2000}
    media_urls_cons(count + 1) of (int node, media_url, int, $A.arr(byte, l, url_len), int url_len, media_urls(count))

datavtype media_cell = {count:nat} MediaCell of media_urls(count)

val _media = ref<media_cell>(MediaCell(media_urls_nil()))

fn _media_take (): media_cell = let
  var cell: media_cell = MediaCell(media_urls_nil())
  val () = ref_exch_elt<media_cell>(_media, cell)
in cell end

(* A URL made by create_blob_url, revoked, and its text freed *)
fn _media_revoke {l:agz}{url_len:pos} (url: $A.arr(byte, l, url_len), url_len: int url_len): void = let
  val @(url_frozen, url_bytes) = $A.freeze<byte>(url)
  val () = $BL.revoke_blob_url(url_bytes, url_len)
in release_bytes(url_frozen, url_bytes) end

fun _media_urls_free {count:nat} .<count>. (entries: media_urls(count)): void =
  case+ entries of
  | ~media_urls_nil() => ()
  | ~media_urls_cons(_, _, _, url, url_len, rest) => let
      val () = _media_revoke(url, url_len)
    in _media_urls_free(rest) end

fn _media_put (new_cell: media_cell): void = let
  var cell: media_cell = new_cell
  val () = ref_exch_elt<media_cell>(_media, cell)
  val+ ~MediaCell(old) = cell
in _media_urls_free(old) end

(* The URLs of the content nodes before limit; the others are revoked (keyword: spread-in-place) *)
fun _media_below {count:nat} .<count>. (entries: media_urls(count), limit: int): [rest:nat] media_urls(rest) =
  case+ entries of
  | ~media_urls_nil() => media_urls_nil()
  | ~media_urls_cons(node, kind, rank, url, url_len, rest) =>
    if node < limit then media_urls_cons(node, kind, rank, url, url_len, _media_below(rest, limit))
    else let
      val () = _media_revoke(url, url_len)
    in _media_below(rest, limit) end

(* Every URL of the chapters left is revoked (the elements they were given to
   are gone), after the audio and video of the page and of the turn sheet's
   copy of it stop loading, in this task: a load under way, or one whose
   resource selection is still to run, would read a revoked URL (the one
   place a chapter left and a book closed revoke through; keyword: stop-media,
   quire#1398) *)
fn _media_forget (): void = let
  val () = ui_stop_media("page")
  val () = ui_stop_media("turn-sheet")
in _media_put(MediaCell(media_urls_nil())) end

(* The URL a node's kind had, taken out of the list *)
datavtype media_found =
  | {l:agz}{url_len:pos | url_len < 2000} MediaFound of (int, $A.arr(byte, l, url_len), int url_len)
  | NoMedia of ()

fn _media_url_same (first: media_url, second: media_url): bool =
  case+ first of
  | MediaSrc() => (case+ second of MediaSrc() => true | MediaPoster() => false)
  | MediaPoster() => (case+ second of MediaSrc() => false | MediaPoster() => true)

fun _media_pull {count:nat} .<count>. (entries: media_urls(count), node: int, kind: media_url): [rest:nat] @(media_found, media_urls(rest)) =
  case+ entries of
  | ~media_urls_nil() => @(NoMedia(), media_urls_nil())
  | ~media_urls_cons(own_node, own_kind, rank, url, url_len, rest) =>
    if own_node = node then
      (if _media_url_same(own_kind, kind) then @(MediaFound(rank, url, url_len), rest)
       else let
         val @(found, others) = _media_pull(rest, node, kind)
       in @(found, media_urls_cons(own_node, own_kind, rank, url, url_len, others)) end)
    else let
      val @(found, others) = _media_pull(rest, node, kind)
    in @(found, media_urls_cons(own_node, own_kind, rank, url, url_len, others)) end

(* The URL given to the media element of content node node: its src, or its poster *)
fn _media_give {node:nat}{l:agz}{url_len:pos | url_len < 2000}
  (node: int node, kind: media_url, url: !$A.arr(byte, l, url_len), url_len: int url_len): void = let
  val @(id, id_len) = _number_id("c", node, 3)
  val copy = $A.alloc<byte>(url_len)
  val () = _fragment_duplicate(url, copy, url_len, 0)
in ui_media_url_n(id, id_len, kind, copy, url_len) end

(* A file of a media element made a URL: given to the element, and kept to be
   revoked. A file of the same kind earlier in the chapter than another one
   kept stays; the later one's URL is revoked at once *)
fn _media_set {node:nat}{l:agz}{url_len:pos | url_len < 2000}
  (node: int node, kind: media_url, rank: int, url: $A.arr(byte, l, url_len), url_len: int url_len): void = let
  val+ ~MediaCell(entries) = _media_take()
  val @(older, others) = _media_pull(entries, node, kind)
in
  case+ older of
  | ~MediaFound(older_rank, older_url, older_len) =>
    if older_rank <= rank then let
      val () = _media_put(MediaCell(media_urls_cons(node, kind, older_rank, older_url, older_len, others)))
    in _media_revoke(url, url_len) end
    else let
      val () = _media_revoke(older_url, older_len)
      val () = _media_give(node, kind, url, url_len)
    in _media_put(MediaCell(media_urls_cons(node, kind, rank, url, url_len, others))) end
  | ~NoMedia() => let
      val () = _media_give(node, kind, url, url_len)
    in _media_put(MediaCell(media_urls_cons(node, kind, rank, url, url_len, others))) end
end

(* Whether content node node has a media URL: it is an audio or video element with a file *)
fun _media_has {count:nat} .<count>. (entries: !media_urls(count), node: int): bool =
  case+ entries of
  | media_urls_nil() => false
  | @media_urls_cons(own_node, own_kind, own_rank, own_url, own_len, rest) =>
    if own_node = node then let
      prval () = fold@(entries)
    in true end
    else let
      val found = _media_has(rest, node)
      prval () = fold@(entries)
    in found end

(* Every media element of the entries is paused *)
fun _media_pause {count:nat} .<count>. (entries: !media_urls(count)): void =
  case+ entries of
  | media_urls_nil() => ()
  | @media_urls_cons(own_node, own_kind, own_rank, own_url, own_len, rest) => let
      val () = (case+ own_kind of
        | MediaPoster() => ()
        | MediaSrc() => let
            val @(id, id_len) = _number_id("c", own_node, 3)
            val @(id_frozen, id_bytes) = $A.freeze<byte>(id)
            val () = $AU.audio_pause(id_bytes, id_len)
          in release_bytes(id_frozen, id_bytes) end)
      val () = _media_pause(rest)
      prval () = fold@(entries)
    in () end

(* The media elements of the chapter shown are paused: Read aloud and the
   narration take over (one plays at a time: quire#450) *)
#pub fn reader_media_pause (): void

implement reader_media_pause () = let
  val cell = _media_take()
  val+ @MediaCell(entries) = cell
  val () = _media_pause(entries)
  prval () = fold@(cell)
in _media_put(cell) end

(* Whether content node node is an audio or video element playing a file of the book *)
#pub fn reader_media_node (node: int): bool

implement reader_media_node (node) = let
  val cell = _media_take()
  val+ @MediaCell(entries) = cell
  val found = _media_has(entries, node)
  prval () = fold@(cell)
  val () = _media_put(cell)
in found end

(* An audio or video element began to play (bridge's media_play, which hears the play event
   that does not bubble and that a press on native controls gives, bridge#292): whether it is
   one of the chapter's, which the caller then makes the one that plays (Read aloud and the
   narration stop, quire#450). The ids of the chapter's elements are "c" and the node's digits;
   the narration's own audio element is none of them *)
#pub fun reader_media_played (played: $MP.media_play): bool

implement reader_media_played (played) =
  case+ played of
  | ~$MP.MediaPlayed(_, blob) => let
      val id_len = $MP.media_id_len(blob)
    in
      if id_len > 16 then let
        val () = $BD.blob_free(blob)
        val () = notice_unexpected("playing audio or video", "listen_media_play", CaseNumbered("MediaPlayedIdTooLong", id_len), NoAnswer())
      in false end
      else let
        val id = $A.alloc<byte>(id_len)
        val () = $MP.media_id_read(blob, id, id_len)
        val () = $BD.blob_free(blob)
        val @(id_frozen, id_bytes) = $A.freeze<byte>(id)
        val node = nid_parse(id_bytes, id_len, 0, "c")
        val () = release_bytes(id_frozen, id_bytes)
      in if node >= 0 then reader_media_node(node) else false end
    end
  | ~$MP.MediaPlayedNoId(_) => let
      val () = notice_unexpected("playing audio or video", "listen_media_play", CaseNamed("MediaPlayedNoId"), NoAnswer())
    in false end
  | ~$MP.MediaPlayNothing() => false
  | ~$MP.MediaPlayNotMedia(blob) => let val () = $BD.blob_free(blob) in false end
  | ~$MP.MediaPlayUnexpected(code, blob) => let
      val () = $BD.blob_free(blob)
      val () = notice_unexpected("playing audio or video", "listen_media_play", CaseNumbered("MediaPlayUnexpected", code), NoAnswer())
    in false end

(* A media element's file that the book does not hold (or cannot be read) is said so
   in place: the element's accessible name, for its own file and, on the video, for its
   poster; the file of a <source> is passed over, another may play *)
fn _media_failed {node:nat} (node: int node, kind: media_file, missing: bool): void =
  case+ kind of
  | MediaFileSource() => ()
  | MediaFileSrc() => let
      val @(id, id_len) = _number_id("c", node, 3)
    in
      if missing then ui_attr_n(id, id_len, ALabel, "This file is not in the book, so it cannot be played")
      else ui_attr_n(id, id_len, ALabel, "This file cannot be read from the book, so it cannot be played")
    end
  | MediaFilePoster() => let
      val @(id, id_len) = _number_id("c", node, 3)
    in
      if missing then ui_attr_n(id, id_len, ALabel, "The poster of this video is not in the book")
      else ui_attr_n(id, id_len, ALabel, "The poster of this video cannot be read from the book")
    end

(* Which URL a media file is: a source's file and the element's own are the element's src *)
fn _media_url_of (kind: media_file): media_url =
  case+ kind of
  | MediaFileSrc() => MediaSrc()
  | MediaFileSource() => MediaSrc()
  | MediaFilePoster() => MediaPoster()

(* A media element's file, the n bytes of data of type mime, made a URL and given to its element *)
fn _media_blob {node:nat}{l:agz}{n:pos}{mime_len:pos | mime_len <= 24}
  (node: int node, kind: media_file, rank: int, data: !$A.borrow(byte, l, n), n: int n, mime: string mime_len): void = let
  val mime_len = g1u2i(string1_length(mime))
  val mime_buf = $A.alloc<byte>(mime_len)
  val _ = _put(mime_buf, 0, mime)
  val @(mime_frozen, mime_bytes) = $A.freeze<byte>(mime_buf)
  val made = $BL.create_blob_url(data, n, mime_bytes, mime_len)
  val () = release_bytes(mime_frozen, mime_bytes)
in
  case+ made of
  | ~$R.none() => _media_failed(node, kind, false)
  | ~$R.some(blob) => let
      val url_len = $BD.blob_len(blob)
    in
      if url_len <= 0 then let val () = $BD.blob_free(blob) in _media_failed(node, kind, false) end
      else if url_len >= 2000 then let val () = $BD.blob_free(blob) in _media_failed(node, kind, false) end
      else let
        val url = $A.alloc<byte>(url_len)
        val () = $BD.blob_read(blob, 0, url, url_len)
        val () = $BD.blob_free(blob)
      (* a source's file and the element's own are the element's src: one entry, the earlier file wins *)
      in _media_set(node, _media_url_of(kind), rank, url, url_len) end
    end
end

(* The file of a media element, the entry named path[0, path_len) of the book's
   file_size-byte file (book serial), as the URL of its src or poster (kind): at
   once when it is stored, once decompressed when it is deflated (unless the chapter
   of load generation is no longer in the page); a file the book has not is said so
   in the element (a <source>'s is passed over, another may play) *)
fn _show_media {file_size:pos}{node:nat}{l:agz}{path_len:pos}
  (serial: int, file_size: int file_size, node: int node, kind: media_file, rank: int, generation: int,
   path: !$A.borrow(byte, l, path_len), path_len: int path_len): void = let
  val mime = mime_of(path, path_len)
in
  case+ book_zip_read(serial, file_size, path, path_len) of
  | ~ZipMissing() => _media_failed(node, kind, true)
  | ~ZipGot(owner, compressed, compressed_size, method, _, _, _) =>
    case+ method of
    | $Z.Stored() => let
      val @(compressed_frozen, compressed_bytes) = $A.freeze<byte>(compressed)
      val () = _media_blob(node, kind, rank, compressed_bytes, compressed_size, mime)
      val () = $A.drop<byte>(compressed_frozen, compressed_bytes)
    in piece_free(owner, $A.thaw<byte>(compressed_frozen)) end
    | $Z.Deflated() => let
      val @(compressed_frozen, compressed_bytes) = $A.freeze<byte>(compressed)
      val decompressing = decompress(compressed_bytes, compressed_size, zip_compression(method))
      val () = $A.drop<byte>(compressed_frozen, compressed_bytes)
      val () = piece_free(owner, $A.thaw<byte>(compressed_frozen))
    in
      $P.finish<decompressed>(decompressing, llam(inflated) =>
        case+ take_decompressed(inflated) of
        | ~NoContentBytes() => (if _node_awaited(node, generation) then _media_failed(node, kind, false) else ())
        | ~ContentBytes(content_owner, content, content_len) => let
            val @(content_frozen, content_bytes) = $A.freeze<byte>(content)
            val () = (if _node_awaited(node, generation) then _media_blob(node, kind, rank, content_bytes, content_len, mime) else ())
            val () = $A.drop<byte>(content_frozen, content_bytes)
          in piece_free(content_owner, $A.thaw<byte>(content_frozen)) end)
    end
end

(* The image of a content node, whose src names the entry joined of the chapter's directory
   (the first dir_len bytes of its name, at name_offset in the file) and data[src_start, src_start + path_end) *)
(* The mime type of a data URL's image *)
fn _data_mime (kind: data_image): [mime_len:pos | mime_len <= 24] string mime_len =
  case+ kind of
  | NoDataImage() => "application/octet-stream"
  | DataPng() => "image/png"
  | DataJpeg() => "image/jpeg"
  | DataGif() => "image/gif"
  | DataWebp() => "image/webp"
  | DataSvg() => "image/svg+xml"

(* The image of a content node given as a data URL data[src_start, src_start + src_len)
   of an image of kind: decoded (base64 or percent-encoded) and shown as any entry's bytes are; one over
   512 KiB of text (alloc's bound is 1 MiB) is not shown. It is not kept for the image viewer *)
fn _load_data_image {l:agz}{n:pos}{src_start,src_len:nat | src_start + src_len <= n}{node:nat}
  (node: int node, generation: int, kind: data_image, data: !$A.borrow(byte, l, n), src_start: int src_start, src_len: int src_len): void =
  if src_len > 524288 then ()
  else let
    val from = data_url_payload(data, src_start, src_len)
    val count = src_len - from
  in
    if count <= 0 then ()
    else let
      val buf = $A.alloc<byte>(count)
      val decoded = data_url_decode(data, src_start, src_len, from, buf)
    in
      if decoded <= 0 then $A.free<byte>(buf)
      else let
        val exact = $A.alloc<byte>(decoded)
        val buf = $S.copy_arr_region(buf, 0, count, exact, decoded, decoded)
        val () = $A.free<byte>(buf)
        val @(exact_frozen, exact_bytes) = $A.freeze<byte>(exact)
        val () = (if _node_awaited(node, generation) then let
            val () = _set_src(node, false, exact_bytes, decoded, _data_mime(kind))
          in _copy_stale() end else ())
        val () = $A.drop<byte>(exact_frozen, exact_bytes)
      in $A.free<byte>($A.thaw<byte>(exact_frozen)) end
    end
  end

fn _load_image_from {file_size:pos}{name_offset,dir_len:nat | name_offset + dir_len <= file_size; dir_len < 65536}{l:agz}{n:pos}{src_start,path_end:nat | src_start + path_end <= n}{node:nat}
  (serial: int, file_size: int file_size, name_offset: int name_offset, dir_len: int dir_len,
   data: !$A.borrow(byte, l, n), n: int n, node: int node, kind: file_kind, src_start: int src_start, path_end: int path_end, generation: int): void =
  (* An src of 65536 bytes or more names no zip entry (a zip name is
     shorter): the book's data, checked here *)
  if path_end <= 0 then ()
  else if path_end >= 65536 then ()
  else let
    val joined_len = dir_len + path_end
    val buf = $A.alloc<byte>(joined_len)
    val _ = book_read(serial, file_size, name_offset, buf, dir_len)
    val () = $S.copy_from_borrow(data, src_start, n, buf, dir_len, joined_len, path_end)
    val decoded_len = path_unescape(buf, joined_len, dir_len)
    val path_len = path_norm_in(buf, joined_len, decoded_len)
  in
    if path_len <= 0 then $A.free<byte>(buf)
    else let
      val exact = $A.alloc<byte>(path_len)
      val buf = $S.copy_arr_region(buf, 0, joined_len, exact, path_len, path_len)
      val () = $A.free<byte>(buf)
      val @(path_frozen, path_bytes) = $A.freeze<byte>(exact)
      (* an image is shown and kept so that it can be shown again in the viewer; a media
         element's file is made a URL (quire#450) *)
      val () = (case+ kind of
        | FileImage() => _show_image(serial, file_size, node, false, generation, path_bytes, path_len)
        | FileSrc() => _show_media(serial, file_size, node, MediaFileSrc(), src_start, generation, path_bytes, path_len)
        | FilePoster() => _show_media(serial, file_size, node, MediaFilePoster(), src_start, generation, path_bytes, path_len)
        | FileSource() => _show_media(serial, file_size, node, MediaFileSource(), src_start, generation, path_bytes, path_len))
      val () = $A.drop<byte>(path_frozen, path_bytes)
    in
      case+ kind of
      | FileSrc() => $A.free<byte>($A.thaw<byte>(path_frozen))
      | FilePoster() => $A.free<byte>($A.thaw<byte>(path_frozen))
      | FileSource() => $A.free<byte>($A.thaw<byte>(path_frozen))
      | FileImage() =>
        if path_len < 65536 then _pictures_push(node, $A.thaw<byte>(path_frozen), path_len) else $A.free<byte>($A.thaw<byte>(path_frozen))
    end
  end

(* The image of a content node, whose src is data[src_start, src_start + src_len): the
   entry that src names relative to the chapter's directory (the first
   dir_len bytes of the chapter's name, at name_offset in the file), or,
   for a path-absolute src ("/..."), from the container's root; a data:
   URL is its own bytes (_load_data_image) *)
fn _load_image {file_size:pos}{name_offset,dir_len:nat | name_offset + dir_len <= file_size; dir_len < 65536}{l:agz}{n:pos}{src_start,src_len:nat | src_start + src_len <= n}{node:nat}
  (serial: int, file_size: int file_size, name_offset: int name_offset, dir_len: int dir_len,
   data: !$A.borrow(byte, l, n), n: int n, node: int node, kind: file_kind, src_start: int src_start, src_len: int src_len, generation: int): void =
  case+ data_url_kind(data, src_start, src_len) of
  | NoDataImage() => let
      val path_end = src_end(data, src_start, src_len)
    in
      if href_rooted(data, src_start, path_end) then
        (if path_end <= 1 then ()
         else _load_image_from(serial, file_size, name_offset, 0, data, n, node, kind, src_start + 1, path_end - 1, generation))
      else _load_image_from(serial, file_size, name_offset, dir_len, data, n, node, kind, src_start, path_end, generation)
    end
  | data_kind => (case+ kind of
    | FileSrc() => ()
    | FilePoster() => ()
    | FileSource() => ()
    | FileImage() => _load_data_image(node, generation, data_kind, data, src_start, src_len))

(* The length of the fragment after the '#' at path_end of an href of href_len
   bytes: 0 when there is none, or it is over 200 bytes *)
fn _fragment_len {href_len,path_end:nat | path_end <= href_len} (href_len: int href_len, path_end: int path_end): [fragment_len:nat | fragment_len <= 200; fragment_len == 0 || fragment_len == href_len - path_end - 1] int fragment_len =
  if href_len - path_end - 1 <= 0 then 0
  else if href_len - path_end - 1 > 200 then 0
  else href_len - path_end - 1

(* fragment[0, fragment_len) := data[href_start + path_end + 1, href_start + path_end + 1 + fragment_len) *)
fn _fragment_copy {data_location,fragment_location:agz}{data_size:pos}{href_start,path_end,fragment_len:nat | fragment_len == 0 || href_start + path_end + 1 + fragment_len <= data_size}
  (data: !$A.borrow(byte, data_location, data_size), data_size: int data_size, href_start: int href_start, path_end: int path_end, fragment: !$A.arr(byte, fragment_location, fragment_len + 1), fragment_len: int fragment_len): void =
  if fragment_len > 0 then $S.copy_from_borrow(data, href_start + path_end + 1, data_size, fragment, 0, fragment_len + 1, fragment_len) else ()

(* The link to data[href_start, href_start + href_len) from content nodes [first_node, end_node) of chapter
   current, whose directory is the first dir_len bytes of the name at name_offset: kept
   with the chapter and fragment it leads to *)
fn _link_resolve {file_size:pos}{name_offset,dir_len:nat | name_offset + dir_len <= file_size; dir_len < 65536}{l:agz}{n:pos}{href_start,href_len:nat | href_start + href_len <= n}
  (serial: int, file_size: int file_size, name_offset: int name_offset, dir_len: int dir_len, current: Int,
   data: !$A.borrow(byte, l, n), n: int n, first_node: Int, end_node: Int, href_start: int href_start, href_len: int href_len, note: bool): void = let
  val path_end = src_end(data, href_start, href_len)
  val chapter = (if path_end <= 0 then current
    else (case+ book_find_relative(serial, file_size, name_offset, dir_len, data, n, href_start, path_end) of
      | ~EntryHit(_, _, _, entry_name_offset, _) => book_chapter_of(serial, entry_name_offset)
      | ~EntryMiss() => ~1)): Int
  val fragment_len = _fragment_len(href_len, path_end)
  val fragment = $A.alloc<byte>(fragment_len + 1)
  val () = _fragment_copy(data, n, href_start, path_end, fragment, fragment_len)
in
  if chapter >= 0 then _links_push(first_node, end_node, chapter, fragment, fragment_len, note) else $A.free<byte>(fragment)
end

(* The picture buf[0, total) of an inline svg, shown as an svg image *)
fn _svg_shown {l:agz}{total:pos}{node:nat} (node: int node, buf: $A.arr(byte, l, total), total: int total): void = let
  val @(frozen, bytes) = $A.freeze<byte>(buf)
  val () = _set_src(node, false, bytes, total, "image/svg+xml")
  val () = _copy_stale()
  val () = $A.drop<byte>(frozen, bytes)
in $A.free<byte>($A.thaw<byte>(frozen)) end

(* A content node's picture, an inline svg: the bytes of opening then the
   body data[body_start, body_end) (what follows the element's "<svg"),
   shown as an svg image *)
fn _svg_unstyled {l:agz}{n:pos}{body_start,body_end:nat | body_start <= body_end; body_end <= n; body_end - body_start <= 524288}{prefix_len:pos | prefix_len <= 128}{node:nat}
  (node: int node, data: !$A.borrow(byte, l, n), data_len: int n, body_start: int body_start, body_end: int body_end,
   opening: string prefix_len, prefix_len: int prefix_len): void = let
  val body_len = body_end - body_start
  val total = prefix_len + body_len
  val buf = $A.alloc<byte>(total)
  val _ = _put(buf, 0, opening)
  val () = $S.copy_from_borrow(data, body_start, data_len, buf, prefix_len, total, body_len)
in _svg_shown(node, buf, total) end

(* The same with the page's style text style[0, style_len) in a <style> after the opening tag, which ends at open_end
   (keyword: svg style); the style is given back *)
fn _svg_styled {ls:agz}{style_len:pos | style_len <= 16384}{l:agz}{n:pos}{body_start,open_end,body_end:nat | body_start <= open_end; open_end <= body_end; body_end <= n; body_end - body_start <= 524288}{prefix_len:pos | prefix_len <= 128}{node:nat}
  (node: int node, data: !$A.borrow(byte, l, n), data_len: int n, body_start: int body_start, open_end: int open_end, body_end: int body_end,
   opening: string prefix_len, prefix_len: int prefix_len, style: $A.arr(byte, ls, 16384), style_len: int style_len): $A.arr(byte, ls, 16384) = let
  val head_len = open_end - body_start
  val tail_len = body_end - open_end
  val total = prefix_len + head_len + 7 + style_len + 8 + tail_len
  val buf = $A.alloc<byte>(total)
  val _ = _put(buf, 0, opening)
  val () = $S.copy_from_borrow(data, body_start, data_len, buf, prefix_len, total, head_len)
  val at_style = _put(buf, prefix_len + head_len, "<style>")
  val @(frozen, text) = $A.freeze<byte>(style)
  val () = $S.copy_from_borrow(text, 0, 16384, buf, at_style, total, style_len)
  val () = $A.drop<byte>(frozen, text)
  val at_close = _put(buf, at_style + style_len, "</style>")
  val () = $S.copy_from_borrow(data, open_end, data_len, buf, at_close, total, tail_len)
  val () = _svg_shown(node, buf, total)
in $A.thaw<byte>(frozen) end

(* An inline svg's picture, with the page's style that paints an svg in it when the page has one and the svg has children *)
fn _load_svg_with {l:agz}{n:pos}{body_start,body_end:nat | body_start <= body_end; body_end <= n; body_end - body_start <= 524288}{prefix_len:pos | prefix_len <= 128}{node:nat}
  (node: int node, data: !$A.borrow(byte, l, n), data_len: int n, body_start: int body_start, body_end: int body_end,
   opening: string prefix_len, prefix_len: int prefix_len): void =
  case+ _svg_style_take() of
  | ~SvgStyleNone() => _svg_unstyled(node, data, data_len, body_start, body_end, opening, prefix_len)
  | ~SvgStyleHeld(style, style_len) =>
    if style_len <= 0 then let
      val () = _svg_unstyled(node, data, data_len, body_start, body_end, opening, prefix_len)
    in _svg_style_put(SvgStyleHeld(style, style_len)) end
    else let
      val open_end = (if body_start < data_len then _svg_tag_end(data, data_len, body_start, 0) else body_end): [e:int | body_start <= e; e <= n] int e
    in
      if open_end < body_end then let
        val style = _svg_styled(node, data, data_len, body_start, open_end, body_end, opening, prefix_len, style, style_len)
      in _svg_style_put(SvgStyleHeld(style, style_len)) end
      else let
        val () = _svg_unstyled(node, data, data_len, body_start, body_end, opening, prefix_len)
      in _svg_style_put(SvgStyleHeld(style, style_len)) end
    end

(* An inline svg's picture: its own copy of the element, with the
   namespaces it was given by its page written in *)
fn _load_svg {l:agz}{n:pos}{body_start,body_end:nat | body_end <= n}{node:nat}
  (node: int node, data: !$A.borrow(byte, l, n), data_len: int n, body_start: int body_start, body_end: int body_end,
   add_xmlns: bool, add_xlink: bool): void =
  if body_end - body_start > 524288 then ()
  else if body_end < body_start then ()
  else if add_xmlns then
    (if add_xlink then _load_svg_with(node, data, data_len, body_start, body_end, "<svg xmlns=\"http://www.w3.org/2000/svg\" xmlns:xlink=\"http://www.w3.org/1999/xlink\"", 82)
     else _load_svg_with(node, data, data_len, body_start, body_end, "<svg xmlns=\"http://www.w3.org/2000/svg\"", 39))
  else
    (if add_xlink then _load_svg_with(node, data, data_len, body_start, body_end, "<svg xmlns:xlink=\"http://www.w3.org/1999/xlink\"", 47)
     else _load_svg_with(node, data, data_len, body_start, body_end, "<svg", 4))

(* The images found of the chapter data[0, n), chapter current, and its links *)
fun _load_images {file_size:pos}{name_offset,dir_len:nat | name_offset + dir_len <= file_size; dir_len < 65536}{l:agz}{n:pos}{count:nat} .<count>.
  (serial: int, file_size: int file_size, name_offset: int name_offset, dir_len: int dir_len,
   data: !$A.borrow(byte, l, n), n: int n, found: images(n, count), generation: int, current: Int): void =
  case+ found of
  | ~images_nil() => ()
  | ~images_cons(node, src_start, src_len, rest) => let
      val () = _load_image(serial, file_size, name_offset, dir_len, data, n, node, FileImage(), src_start, src_len, generation)
    in _load_images(serial, file_size, name_offset, dir_len, data, n, rest, generation, current) end
  | ~images_media(node, kind, src_start, src_len, rest) => let
      val file = (case+ kind of
        | MediaFileSrc() => FileSrc()
        | MediaFilePoster() => FilePoster()
        | MediaFileSource() => FileSource()): file_kind
      val () = _load_image(serial, file_size, name_offset, dir_len, data, n, node, file, src_start, src_len, generation)
    in _load_images(serial, file_size, name_offset, dir_len, data, n, rest, generation, current) end
  | ~images_svg(node, body_start, body_end, add_xmlns, add_xlink, rest) => let
      val () = _load_svg(node, data, n, body_start, body_end, add_xmlns, add_xlink)
    in _load_images(serial, file_size, name_offset, dir_len, data, n, rest, generation, current) end
  | ~images_link(first_node, end_node, src_start, src_len, note, rest) => let
      val () = _link_resolve(serial, file_size, name_offset, dir_len, current, data, n, first_node, end_node, src_start, src_len, note)
    in _load_images(serial, file_size, name_offset, dir_len, data, n, rest, generation, current) end

(* The Media Overlay of spine itemref item: its SMIL's entry, the href
   of the item its manifest item's media-overlay names, found relative
   to the OPF's directory (prefix_len bytes of the name at
   opf_name_offset); the OPF's data checked here, once *)
fn _overlay_of {file_size:pos}{opf_name_offset:nat}{prefix_len:nat | opf_name_offset + prefix_len <= file_size; prefix_len < 65536}
  {l:agz}{n:pos}{tree_size:nat}
  (serial: int, file_size: int file_size, opf_name_offset: int opf_name_offset, prefix_len: int prefix_len,
   opf_bytes: !$A.borrow(byte, l, n), opf_size: int n, nodes: !$X.xml_node_list(n, tree_size), item: int): chapter_overlay(file_size) =
  case+ find_chapter_overlay_href_n(opf_bytes, opf_size, nodes, item) of
  | ~xspan_none() => NoOverlay()
  | ~xspan_at(href_offset, href_len) =>
    if href_len <= 0 then NoOverlay()
    else (case+ book_find_relative(serial, file_size, opf_name_offset, prefix_len, opf_bytes, opf_size, href_offset, href_len) of
      | ~EntryHit(data_start, data_size, method, name_offset, name_len) =>
        Overlay(data_start, data_size, method, name_offset, name_len, _opf_prefix_len(serial, file_size, name_offset, name_len))
      | ~EntryMiss() => NoOverlay())

(* The path of the entry at the OPF's directory (prefix_len bytes of the
   name at opf_name_offset) and data[href_start, href_start + href_len),
   its "." and ".." resolved: the name an <img> that names it resolves to *)
fn _kept_path {file_size:pos}{opf_name_offset:nat}{prefix_len:nat | opf_name_offset + prefix_len <= file_size; prefix_len < 65536}
  {l:agz}{n:pos}{href_start,href_len:nat | href_start + href_len <= n}
  (serial: int, file_size: int file_size, opf_name_offset: int opf_name_offset, prefix_len: int prefix_len,
   data: !$A.borrow(byte, l, n), n: int n, href_start: int href_start, href_len: int href_len): kept_path =
  if href_len <= 0 then NoKeptPath()
  else if href_len >= 65536 then NoKeptPath()
  else if prefix_len + href_len >= 65536 then NoKeptPath()
  else let
    val joined_len = prefix_len + href_len
    val buf = $A.alloc<byte>(joined_len)
    val _ = book_read(serial, file_size, opf_name_offset, buf, prefix_len)
    val () = $S.copy_from_borrow(data, href_start, n, buf, prefix_len, joined_len, href_len)
    val decoded_len = path_unescape(buf, joined_len, prefix_len)
    val path_len = path_norm_in(buf, joined_len, decoded_len)
  in
    if path_len <= 0 then let val () = $A.free<byte>(buf) in NoKeptPath() end
    else let
      val exact = $A.alloc<byte>(path_len)
      val buf = $S.copy_arr_region(buf, 0, joined_len, exact, path_len, path_len)
      val () = $A.free<byte>(buf)
    in KeptPath(exact, path_len) end
  end

(* The images the manifest gives a fallback (find_image_fallback_n), from
   the skip-th on, kept for _show_image: at most 256 of them (and with each,
   whether the engine draws its type) *)
fun _fallbacks_collect {file_size:pos}{opf_name_offset:nat}{prefix_len:nat | opf_name_offset + prefix_len <= file_size; prefix_len < 65536}
  {l:agz}{n:pos}{tree_size:nat}{skip:nat | skip <= 256} .<256 - skip>.
  (serial: int, file_size: int file_size, opf_name_offset: int opf_name_offset, prefix_len: int prefix_len,
   opf_bytes: !$A.borrow(byte, l, n), opf_size: int n, nodes: !$X.xml_node_list(n, tree_size), skip: int skip): void =
  if skip >= 256 then ()
  else (case+ find_image_fallback_n(opf_bytes, opf_size, nodes, skip) of
    | ~ImageFallbackSkip(_) => ()
    | ~ImageFallback(item_offset, item_len, fallback_offset, fallback_len, drawn) => let
        val item = _kept_path(serial, file_size, opf_name_offset, prefix_len, opf_bytes, opf_size, item_offset, item_len)
        val target = (case+ find_image_target(opf_bytes, opf_size, nodes, fallback_offset, fallback_len) of
          | ~xspan_none() => NoKeptPath()
          | ~xspan_at(target_offset, target_len) =>
            _kept_path(serial, file_size, opf_name_offset, prefix_len, opf_bytes, opf_size, target_offset, target_len)): kept_path
        val () = (case+ item of
          | ~NoKeptPath() => (case+ target of
            | ~NoKeptPath() => ()
            | ~KeptPath(target_path, _) => $A.free<byte>(target_path))
          | ~KeptPath(item_path, item_path_len) => (case+ target of
            | ~NoKeptPath() => $A.free<byte>(item_path)
            | ~KeptPath(target_path, target_path_len) => let
                val+ ~ImageFallbacksCell(rest) = _image_fallbacks_take()
              in _image_fallbacks_put(ImageFallbacksCell(
                   image_fallbacks_cons(item_path, item_path_len, target_path, target_path_len, drawn, rest))) end))
      in _fallbacks_collect(serial, file_size, opf_name_offset, prefix_len, opf_bytes, opf_size, nodes, skip + 1) end)

(* The chapters from spine itemref item down to the first, onto found
   (found_total of them): each itemref's item, or the item its fallback
   chain shows when that is not a content document (find_chapter_shown_href_n),
   its href after the OPF's directory (prefix_len bytes of the name at
   opf_name_offset) found in book serial's index, with its layout (its
   itemref's, else book_layout). An itemref whose item and fallbacks are
   all not content documents is left out, so the reader never turns to
   it nor reads its bytes as XHTML (quire#419); the OPF's data checked
   here, once. The chapters and how many *)
fun _spine_chapters {file_size:pos}{opf_name_offset:nat}{prefix_len:nat | opf_name_offset + prefix_len <= file_size; prefix_len < 65536}
  {l:agz}{n:pos}{tree_size:nat}{item:int | item >= ~1}{found_count:nat} .<item + 1>.
  (serial: int, file_size: int file_size, opf_name_offset: int opf_name_offset, prefix_len: int prefix_len,
   opf_bytes: !$A.borrow(byte, l, n), opf_size: int n, nodes: !$X.xml_node_list(n, tree_size), book_layout: rendition_layout,
   item: int item, found: book_chapters(file_size, found_count), found_total: int found_count): [total:nat] @(book_chapters(file_size, total), int total) =
  if item < 0 then @(found, found_total)
  else (case+ find_chapter_href_n(opf_bytes, opf_size, nodes, item) of
    | ~xspan_none() => _spine_chapters(serial, file_size, opf_name_offset, prefix_len, opf_bytes, opf_size, nodes, book_layout,
                         item - 1, ChapterMissing(found), found_total + 1)
    | ~xspan_at(_, _) => (case+ find_chapter_shown_href_n(opf_bytes, opf_size, nodes, item) of
      | ~xspan_none() => _spine_chapters(serial, file_size, opf_name_offset, prefix_len, opf_bytes, opf_size, nodes, book_layout,
                           item - 1, found, found_total)
      | ~xspan_at(href_offset, href_len) => let
          val chapters = (if href_len <= 0 then ChapterMissing(found)
            else let
              (* the href is a URL relative to the OPF's directory: "./", "../" and
                 percent-escapes resolved, a path-absolute one from the container's root *)
              val hit = book_find_relative(serial, file_size, opf_name_offset, prefix_len, opf_bytes, opf_size, href_offset, href_len)
            in
              case+ hit of
              | ~EntryMiss() => ChapterMissing(found)
              | ~EntryHit(data_start, compressed_size, method, name_offset, name_len) =>
                  Chapter(data_start, compressed_size, method, name_offset, name_len, _opf_prefix_len(serial, file_size, name_offset, name_len),
                    itemref_layout_n(opf_bytes, nodes, item, book_layout), itemref_spread_n(opf_bytes, nodes, item),
                    _overlay_of(serial, file_size, opf_name_offset, prefix_len, opf_bytes, opf_size, nodes, item), found)
            end): book_chapters(file_size, found_count + 1)
        in _spine_chapters(serial, file_size, opf_name_offset, prefix_len, opf_bytes, opf_size, nodes, book_layout,
             item - 1, chapters, found_total + 1) end))

(* ============================================================
   The book's own font, for the "Book" font setting
   ============================================================ *)


(* Keeps the book's language, from its OPF opf_bytes's nodes: its first dc:language, as a BCP 47 tag
   (language.bats: "EN-us" and "en_US" are en-US, "heb" is he) *)
fn _lang_locate {l:agz}{n:pos}{tree_size:nat}
  (opf_bytes: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, tree_size)): void =
  case+ opf_language(opf_bytes, nodes) of
  | ~xspan_none() => _book_lang_put(NoBookLang())
  | ~xspan_at(offset, lang_len) => let
      val lang = $A.alloc<byte>(35)
      val written = language_normalize(opf_bytes, offset, lang_len, lang)
    in
      if written >= 1 then _book_lang_put(BookLang(lang, written))
      else let val () = $A.free<byte>(lang) in _book_lang_put(NoBookLang()) end
    end

(* The page's lang, before a chapter is shown: the book's, else "und"
   (undetermined: the app's own "en" is not the book's) *)
fn _page_book_lang {doc_location:agz} (doc: !$D.document(doc_location)): void = let
  (* the chapter's own language, if its html or body says one, is found as it is rendered *)
  val () = _chapter_lang_put(NoBookLang())
in
  case+ _book_lang_take() of
  | ~NoBookLang() => let
      val undetermined = $A.alloc<byte>(3)
      val () = $A.write_text(undetermined, 0, $A.text_lit("und"), 3)
      val @(undetermined_frozen, undetermined_bytes) = $A.freeze<byte>(undetermined)
      val () = _page_lang(doc, undetermined_bytes, 0, 3)
      val () = release_bytes(undetermined_frozen, undetermined_bytes)
    in _book_lang_put(NoBookLang()) end
  | ~BookLang(lang, lang_len) => let
      val @(lang_frozen, lang_bytes) = $A.freeze<byte>(lang)
      val () = _page_lang(doc, lang_bytes, 0, lang_len)
      val () = $A.drop<byte>(lang_frozen, lang_bytes)
    in _book_lang_put(BookLang($A.thaw<byte>(lang_frozen), lang_len)) end
end

(* The unique identifier of the package, copied: the key of a font masked by either obfuscation (quire#410) *)
datavtype font_identifier =
  | {l:agz}{n:pos | n <= 4096} FontIdentifier of ($A.arr(byte, l, n), int n)
  | NoFontIdentifier of ()

fn _font_identifier_free (identifier: font_identifier): void =
  case+ identifier of
  | ~FontIdentifier(bytes, _) => $A.free<byte>(bytes)
  | ~NoFontIdentifier() => ()

datavtype font_source =
  | {file_size:pos}{data_start:nat}{compressed_size:pos | data_start + compressed_size <= file_size; compressed_size <= 268435456}
    FontSource of (int file_size, int data_start, int compressed_size, $Z.compression, font_identifier)
  | FontNone of ()

val _font = ref<font_source>(FontNone())

fn _font_put (font: font_source): void = let
  var cell: font_source = font
  val () = ref_exch_elt<font_source>(_font, cell)
in case+ cell of
   | ~FontSource(_, _, _, _, identifier) => _font_identifier_free(identifier)
   | ~FontNone() => () end

fn _font_take (): font_source = let
  var cell: font_source = FontNone()
  val () = ref_exch_elt<font_source>(_font, cell)
in cell end

(* target[i, len) := source[offset + i, offset + len) *)
fun _copy_identifier {l,lt:agz}{n,m:pos}{offset,len:nat | offset + len <= n; len <= m}{i:nat | i <= len} .<len - i>.
  (source: !$A.borrow(byte, l, n), offset: int offset, len: int len, target: !$A.arr(byte, lt, m), i: int i): void =
  if i >= len then ()
  else let
    val () = $A.set<byte>(target, i, $A.read<byte>(source, offset + i))
  in _copy_identifier(source, offset, len, target, i + 1) end

(* The package's unique identifier of the OPF opf_bytes, when it has one of up to 4096 bytes *)
fn _identifier_copy {l:agz}{n:pos}{tree_size:nat}
  (opf_bytes: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, tree_size)): font_identifier =
  case+ opf_unique_identifier(opf_bytes, nodes) of
  | ~xspan_none() => NoFontIdentifier()
  | ~xspan_at(identifier_offset, identifier_len) =>
    if identifier_len <= 0 then NoFontIdentifier()
    else if identifier_len > 4096 then NoFontIdentifier()
    else let
      val copy = $A.alloc<byte>(identifier_len)
      val () = _copy_identifier(opf_bytes, identifier_offset, identifier_len, copy, 0)
    in FontIdentifier(copy, identifier_len) end

(* The book's first embedded font, named in the OPF opf_bytes[0, n) (whose
   directory is the first dir_len bytes of the name at opf_name_offset) *)
fn _font_locate {file_size:pos}{opf_name_offset:nat}{dir_len:nat | opf_name_offset + dir_len <= file_size; dir_len < 65536}{l:agz}{n:pos}{tree_size:nat}
  (serial: int, file_size: int file_size, opf_name_offset: int opf_name_offset, dir_len: int dir_len,
   opf_bytes: !$A.borrow(byte, l, n), n: int n, nodes: !$X.xml_node_list(n, tree_size)): void =
  case+ find_font_href(opf_bytes, nodes) of
  | ~xspan_none() => _font_put(FontNone())
  | ~xspan_at(href_start, href_len) =>
    (case+ book_find_relative(serial, file_size, opf_name_offset, dir_len, opf_bytes, n, href_start, href_len) of
     | ~EntryHit(data_start, compressed_size, method, _, _) =>
       _font_put(FontSource(file_size, data_start, compressed_size, method, _identifier_copy(opf_bytes, nodes)))
     | ~EntryMiss() => _font_put(FontNone()))

(* target[at + j, at + source_len) := source[j, source_len) *)
fun _copy_at {source_location,target_location:agz}{source_size,target_size:pos}{at:nat}{source_len:nat | source_len <= source_size; at + source_len <= target_size}{j:nat | j <= source_len} .<source_len - j>.
  (source: !$A.arr(byte, source_location, source_size), target: !$A.arr(byte, target_location, target_size), at: int at, source_len: int source_len, j: int j): void =
  if j >= source_len then ()
  else let
    val () = $A.set<byte>(target, at + j, $A.get<byte>(source, j))
  in _copy_at(source, target, at, source_len, j + 1) end

(* The style that names the font at the blob URL url[0, url_len) QuireBook, the
   family the "Book" setting asks for, on the page and on the font choice's
   Book button, which is shown in it (.seg, #863) *)
fn _font_style {url_len:pos | url_len < 2000}{l:agz}{url_size:pos | url_len <= url_size} (url: !$A.arr(byte, l, url_size), url_len: int url_len): void = let
  val style_len = url_len + 80
  val style = $A.alloc<byte>(style_len)
  val offset = _put(style, 0, "@font-face{font-family:QuireBook;src:url(")
  val () = _copy_at(url, style, offset, url_len, 0)
  val offset = _put(style, offset + url_len, ")}.caf,.seg{")
  val offset = _put(style, offset, book_font_rule())
  val offset = _put(style, offset, "}")
in ui_text_buf("style-fonts", style, offset) end

(* How the font is unmasked, once it is read: not at all (a plain font), by a key
   (which of the first bytes), or it cannot be (an algorithm Quire has no client
   for, an identifier that is no key): then no font is made of it, locally (the
   text is set in the fallback face, and no banner is raised for the book) *)
datavtype font_mask =
  | {lk:agz}{k:pos} FontMasked of ($A.arr(byte, lk, k), int k, int)
  | FontUnmasked of ()
  | FontUnusable of ()

val _font_mask = ref<font_mask>(FontUnmasked())

fn _font_mask_free (mask: font_mask): void =
  case+ mask of
  | ~FontMasked(key, _, _) => $A.free<byte>(key)
  | ~FontUnmasked() => ()
  | ~FontUnusable() => ()

fn _font_mask_put (mask: font_mask): void = let
  var cell: font_mask = mask
  val () = ref_exch_elt<font_mask>(_font_mask, cell)
in _font_mask_free(cell) end

fn _font_mask_take (): font_mask = let
  var cell: font_mask = FontUnmasked()
  val () = ref_exch_elt<font_mask>(_font_mask, cell)
in cell end

(* The mask of the identifier's IDPF key, the identifier consumed *)
fn _mask_idpf (identifier: font_identifier): font_mask =
  case+ identifier of
  | ~NoFontIdentifier() => FontUnusable()
  | ~FontIdentifier(bytes, bytes_len) => let
      val key = $A.alloc<byte>(20)
      val @(bytes_frozen, bytes_borrowed) = $A.freeze<byte>(bytes)
      val made = idpf_key(bytes_borrowed, bytes_len, key)
      val () = $A.drop<byte>(bytes_frozen, bytes_borrowed)
      val () = $A.free<byte>($A.thaw<byte>(bytes_frozen))
    in
      if made then FontMasked(key, 20, idpf_masked_bytes())
      else let val () = $A.free<byte>(key) in FontUnusable() end
    end

(* The mask of the identifier's Adobe key, the identifier consumed *)
fn _mask_adobe (identifier: font_identifier): font_mask =
  case+ identifier of
  | ~NoFontIdentifier() => FontUnusable()
  | ~FontIdentifier(bytes, bytes_len) => let
      val key = $A.alloc<byte>(16)
      val @(bytes_frozen, bytes_borrowed) = $A.freeze<byte>(bytes)
      val made = adobe_key(bytes_borrowed, bytes_len, key)
      val () = $A.drop<byte>(bytes_frozen, bytes_borrowed)
      val () = $A.free<byte>($A.thaw<byte>(bytes_frozen))
    in
      if made then FontMasked(key, 16, adobe_masked_bytes())
      else let val () = $A.free<byte>(key) in FontUnusable() end
    end

implement $P.dispose<font_cipher>(_) = ()

(* Which font_cipher the resource of encryption.xml (parsed as nodes) that is the entry at
   font_data_start names, going through the k-th resource on (at most 256 of them) *)
fun _font_cipher_among {file_size:pos}{l:agz}{n:pos}{tree_size:nat}{k:nat | k <= 256} .<256 - k>.
  (serial: int, file_size: int file_size, font_data_start: int,
   data: !$A.borrow(byte, l, n), n: int n, nodes: !$X.xml_node_list(n, tree_size), k: int k): font_cipher =
  if k >= 256 then FontNotListed()
  else
    (case+ encrypted_nth(data, nodes, k) of
     | ~encrypted_end() => FontNotListed()
     | ~encrypted_unlinked() => _font_cipher_among(serial, file_size, font_data_start, data, n, nodes, k + 1)
     | ~encrypted_at(cipher, uri_offset, uri_len) =>
       (case+ book_find_relative(serial, file_size, 0, 0, data, n, uri_offset, uri_len) of
        | ~EntryHit(data_start, _, _, _, _) =>
          if data_start = font_data_start then cipher
          else _font_cipher_among(serial, file_size, font_data_start, data, n, nodes, k + 1)
        | ~EntryMiss() => _font_cipher_among(serial, file_size, font_data_start, data, n, nodes, k + 1)))

(* How the font whose data is at font_data_start is encrypted, from the book's
   encryption.xml (not listed: a plain font) *)
fn _font_cipher_find {file_size:pos} (serial: int, file_size: int file_size, font_data_start: int): $P.promise(font_cipher, $P.Chained) = let
  var encryption_chars = @[char][23]('M', 'E', 'T', 'A', '-', 'I', 'N', 'F', '/', 'e', 'n', 'c', 'r', 'y', 'p', 't', 'i', 'o', 'n', '.', 'x', 'm', 'l')
  val encryption_name = $S.from_char_array(encryption_chars, 23)
  val @(name_frozen, name_bytes) = $A.freeze<byte>(encryption_name)
  val encryption = book_zip_read(serial, file_size, name_bytes, 23)
  val () = release_bytes(name_frozen, name_bytes)
in
  case+ encryption of
  | ~ZipMissing() => $P.ret<font_cipher>(FontNotListed())
  | ~ZipGot(encryption_owner, encryption_data, encryption_size, encryption_method, _, _, _) => let
      (* the entry's bytes are lent as a barr and taken with its proofs (#1169, a piece of #850); an entry of
         over 1048576 bytes is taken whole too (arena-text) *)
      val taken_text = (let
          val (data_length, data_lent | data_barr) = $A.barr_of_arrx(encryption_data)
          val @(data_back, text) = take_text_proved(data_length | entry_method_of(encryption_method), data_barr, encryption_size)
          val () = piece_free(encryption_owner, $A.barr_to_arrx(data_lent | data_back))
        in text end): [kind:$Z.inflate_kind][cs:$A.cells] text_taken(kind, cs)
    in
      case+ taken_text of
      | ~TextTaken(_, _, _, _ | xml_owner, xml_buffer, xml_size) => let
          val @(xml_frozen, xml_cells) = $A.barr_freeze(xml_buffer)
          val xml_bytes = $A.cborrow_view(xml_frozen, xml_cells)
          val nodes = $X.parse_document(xml_bytes, xml_size)
          val cipher = _font_cipher_among(serial, file_size, font_data_start, xml_bytes, xml_size, nodes, 0)
          val () = $X.free_nodes(nodes)
          val () = $A.cborrow_view_drop(xml_frozen, xml_bytes)
          val () = $A.cborrow_drop(xml_frozen, xml_cells)
          val () = text_give_back(xml_owner, $A.barr_thaw(xml_frozen))
        in $P.ret<font_cipher>(cipher) end
      (* an encryption.xml that cannot be read lists nothing *)
      | other => let val () = text_taken_free(other) in $P.ret<font_cipher>(FontNotListed()) end
    end
end

(* The font bytes font[0, font_len), unmasked as the mask says, made the book font: a
   blob URL named QuireBook in the style that the "Book" setting uses *)
fn _font_blob {arena_loc:addr}{piece_loc:agz}{content_size:pos}
  (font_owner: piece_owner(content_size, arena_loc), font: $A.arrx(byte, piece_loc, content_size, arena_loc), font_len: int content_size): void = let
  val usable = (case+ _font_mask_take() of
    | ~FontUnusable() => false
    | ~FontUnmasked() => true
    | ~FontMasked(key, key_len, masked) => let
        val () = font_unmask(font, font_len, key, key_len, masked)
        val () = $A.free<byte>(key)
      in true end): bool
in
  if ~usable then piece_free(font_owner, font)
  else let
    val mime_buf = $A.alloc<byte>(8)
    val _ = _put(mime_buf, 0, "font/otf")
    val @(mime_frozen, mime_bytes) = $A.freeze<byte>(mime_buf)
    val @(font_frozen, font_bytes) = $A.freeze<byte>(font)
    val url_made = $BL.create_blob_url(font_bytes, font_len, mime_bytes, 8)
    val () = $A.drop<byte>(font_frozen, font_bytes)
    val () = piece_free(font_owner, $A.thaw<byte>(font_frozen))
    val () = release_bytes(mime_frozen, mime_bytes)
  in
    case+ url_made of
    | ~$R.none() => ()
    | ~$R.some(url_blob) => let
        val url_len = $BD.blob_len(url_blob)
      in
        (* the host's URL, checked here *)
        if url_len <= 0 then $BD.blob_free(url_blob)
        else if url_len >= 2000 then $BD.blob_free(url_blob)
        else let
          val url = $A.alloc<byte>(url_len)
          val () = $BD.blob_read(url_blob, 0, url, url_len)
          val () = $BD.blob_free(url_blob)
          val () = _font_style(url, url_len)
        in $A.free<byte>(url) end
      end
  end
end

(* Reads the font found by _font_locate, undoes the obfuscation encryption.xml lists it
   with (the same each time the book is opened, the file is stored as it was made), and
   makes it the book font (or none: no font, a font in an algorithm Quire has no client
   for, or one the browser cannot use fall back to the reader's own faces) *)
fn _font_read (serial: int, cipher: font_cipher): $P.promise(int, $P.Chained) =
  (* another book was opened meanwhile: the font found is its own *)
  if serial <> book_serial() then $P.ret<int>(0)
  else case+ _font_take() of
  | ~FontNone() => $P.ret<int>(0)
  | ~FontSource(file_size, data_start, compressed_size, method, identifier) => let
      val () = _font_mask_put(
        (case+ cipher of
         | FontNotListed() => let val () = _font_identifier_free(identifier) in FontUnmasked() end
         | FontCipherOther() => let val () = _font_identifier_free(identifier) in FontUnusable() end
         | FontObfuscatedIdpf() => _mask_idpf(identifier)
         | FontObfuscatedAdobe() => _mask_adobe(identifier)): font_mask)
    in
      case+ piece_new(compressed_size) of
      | ~NoPiece() => let val () = _font_mask_put(FontUnmasked()) in $P.ret<int>(0) end
      | ~Piece(compressed_owner, compressed) => let
          val _ = book_read(serial, file_size, data_start, compressed, compressed_size)
          val @(compressed_frozen, compressed_bytes) = $A.freeze<byte>(compressed)
          val decompressing = decompress(compressed_bytes, compressed_size, zip_compression(method))
          val () = $A.drop<byte>(compressed_frozen, compressed_bytes)
          val () = piece_free(compressed_owner, $A.thaw<byte>(compressed_frozen))
        in
          $P.and_then<decompressed><int>(decompressing, llam(inflated) =>
            case+ take_decompressed(inflated) of
            | ~NoContentBytes() => let val () = (if serial = book_serial() then _font_mask_put(FontUnmasked()) else ()) in $P.ret<int>(0) end
            | ~ContentBytes(font_owner, font, font_len) =>
              if serial <> book_serial() then let val () = piece_free(font_owner, font) in $P.ret<int>(0) end
              else let
                val () = _font_blob(font_owner, font, font_len)
              in $P.ret<int>(0) end)
        end
    end

(* Makes the font found by _font_locate the book font (or none) *)
fn _font_load (serial: int): $P.promise(int, $P.Chained) = let
  val () = ui_clear("style-fonts")
in
  case+ _font_take() of
  | ~FontNone() => $P.ret<int>(0)
  | ~FontSource(file_size, data_start, compressed_size, method, identifier) => let
      (* how the font is encrypted is asked first, from the book's encryption.xml; the font waits in its cell *)
      val () = _font_put(FontSource(file_size, data_start, compressed_size, method, identifier))
    in
      $P.and_then<font_cipher><int>(_font_cipher_find(serial, file_size, data_start), llam(cipher) => _font_read(serial, cipher))
    end
end

(* The typography's rows the chapter shown takes. Set vertically, it is
   always paged, one column a screen, and its words and lines are the
   book's own, so the settings of the page's layout and of its words'
   spacing and breaking are not offered (as Readium does). A fixed page
   is not restyled at all (as Thorium does): only the theme, and what
   the reader does rather than how the page looks (taps, keys, reading
   aloud, the screen), are offered *)
fn _rows_set (): void = let
  val reflowed = ~_is_fixed()
  val horizontal = (if reflowed then ~_is_vertical() else false): bool
  val () = ui_show("font-row", reflowed)
  val () = ui_show("size-row", reflowed)
  val () = ui_show("line-height-row", reflowed)
  (* the paragraphs' spacing stays set vertically: it is logical
     (margin-block-end), between their columns of lines *)
  val () = ui_show("paragraph-row", reflowed)
  val () = ui_show("layout-row", horizontal)
  (* a fixed page's Columns are its spreads: one page, two, or as the
     book and the view's shape say *)
  val () = ui_show("columns-row", (if reflowed then horizontal else true))
  val () = ui_show("margins-row", horizontal)
  val () = ui_show("letter-row", horizontal)
  val () = ui_show("word-row", horizontal)
  val () = ui_show("align-row", horizontal)
in ui_show("hyphens-row", horizontal) end

(* The bottom bar follows the reading axis (quire#359; Apple's HIG:
   "flip controls that show progress", and next and previous buttons, in
   the right-to-left context; Material: progress runs from the right, the
   back and forward buttons are reversed): the scrubber fills from the
   right, the thumb, the chapters' ticks and the tip are drawn from the
   right (_drawn_at), and the page turns change sides, their arrows with
   them *)
fn _direction_set (direction: reading_direction): void = let
  val () = !_direction := direction
in
  case+ direction of
  | LeftToRight() => let
      val () = ui_attr("reader-bottom-bar", AClass, "bot")
      val () = ui_attr("scrubber-track", AClass, "trk")
      val () = ui_icon_set("previous-page", IcPrev)
    in ui_icon_set("next-page", IcNext) end
  | RightToLeft() => let
      val () = ui_attr("reader-bottom-bar", AClass, "bot rtl")
      val () = ui_attr("scrubber-track", AClass, "trk rtl")
      val () = ui_icon_set("previous-page", IcNext)
    in ui_icon_set("next-page", IcPrev) end
end

(* The book is set as vertical says (_vertical) *)
fn _vertical_set (vertical: writing_mode): void = let
  val () = !_vertical := vertical
in _rows_set() end

(* Keeps found as the chapter names of the open book (quire#425) *)
fn _hrefs_keep (found: hrefs): void =
  case+ lib_nums(lib_index_of_key(open_key_get())) of
  | ~$R.none() => hrefs_free(found)
  | ~$R.some(book_numbers) => hrefs_store(book_numbers.id_high, book_numbers.id_low, found)

(* Whether a book's chapters were found from its OPF *)
datatype spine_built = SpineBuilt | SpineNotBuilt

implement $P.dispose<spine_built>(_) = ()

implement $P.dispose<measured>(_) = ()

(* Finds book s's chapters from its OPF and keeps them in the book;
   SpineNotBuilt when the OPF cannot be read *)
fn _spine_build (serial: int): $P.promise(spine_built, $P.Chained) =
  case+ book_meta_get() of
  | ~$R.none() => $P.ret<spine_built>(SpineNotBuilt())
  | ~$R.some(@(file_size, opf_data_start, opf_compressed_size, opf_method, opf_name_offset, opf_name_len)) =>
    (* The OPF's compressed bytes, read at their span into a piece *)
    (case+ piece_new(opf_compressed_size) of
     | ~NoPiece() => $P.ret<spine_built>(SpineNotBuilt())
     | ~Piece(compressed_owner, opf_compressed) => let
         val _ = book_read(serial, file_size, opf_data_start, opf_compressed, opf_compressed_size)
         (* the entry's bytes are lent as a barr and taken with its proofs (#1170, a piece of #850); an entry of
            over 1048576 bytes is taken whole too (arena-text) *)
         val taken_text = (let
             val (compressed_length, compressed_lent | compressed_barr) = $A.barr_of_arrx(opf_compressed)
             val @(compressed_back, text) = take_text_proved(compressed_length | entry_method_of(opf_method), compressed_barr, opf_compressed_size)
             val () = piece_free(compressed_owner, $A.barr_to_arrx(compressed_lent | compressed_back))
           in text end): [kind:$Z.inflate_kind][cs:$A.cells] text_taken(kind, cs)
       in
           case+ taken_text of
           | ~TextTaken(_, _, _, _ | opf_owner, opf_buf, opf_size) => let
               val @(opf_frozen, opf_cells) = $A.barr_freeze(opf_buf)
               val opf_bytes = $A.cborrow_view(opf_frozen, opf_cells)
               val opf_nodes = $X.parse_document(opf_bytes, opf_size)
               val total = count_spine_items(opf_bytes, opf_nodes)
               (* The OPF's directory, e.g. "OEBPS/" of "OEBPS/content.opf",
                  prefixes chapter hrefs *)
               val prefix_len = _opf_prefix_len(serial, file_size, opf_name_offset, opf_name_len)
               val @(chapters, chapter_total) = _spine_chapters(serial, file_size, opf_name_offset, prefix_len,
                           opf_bytes, opf_size, opf_nodes, opf_layout(opf_bytes, opf_nodes), total - 1, ChaptersNil(), 0)
               val () = book_spine_set(serial, file_size, chapters, chapter_total)
               (* the chapters' names are kept, to find them again in a corrected file *)
               val () = _hrefs_keep(hrefs_of_package(opf_bytes, opf_size, opf_nodes))
               val () = _image_fallbacks_put(ImageFallbacksCell(image_fallbacks_nil()))
               val () = _fallbacks_collect(serial, file_size, opf_name_offset, prefix_len, opf_bytes, opf_size, opf_nodes, 0)
               (* a book with Media Overlays is read aloud by its narration *)
               val () = _narration_offered(case+ book_narrated_after(serial, ~1) of ~$R.some(_) => true | ~$R.none() => false)
               val () = toc_locate(serial, file_size, opf_name_offset, prefix_len, opf_bytes, opf_size, opf_nodes)
               val () = _direction_set(if spine_rtl(opf_bytes, opf_nodes) then RightToLeft() else LeftToRight())
               val () = !_direction_inferred := spine_rtl_inferred(opf_bytes, opf_nodes)
               val () = _vertical_set(spine_vertical(opf_bytes, opf_nodes))
               (* a book that asks to be scrolled (rendition:flow, roll layout) is, until the reader chooses Pages *)
               val () = set_book_scrolls_set(opf_scroll_preferred(opf_bytes, opf_nodes))
               val () = set_show()
               (* a new book's fixed pages take no size from another's *)
               val () = _size_put(_page_size, NoViewport())
               val () = !_book_spread := opf_spread(opf_bytes, opf_nodes)
               val () = _lang_locate(opf_bytes, opf_nodes)
               val () = _font_locate(serial, file_size, opf_name_offset, prefix_len, opf_bytes, opf_size, opf_nodes)
               val () = $X.free_nodes(opf_nodes)
               val () = $A.cborrow_view_drop(opf_frozen, opf_bytes)
               val () = $A.cborrow_drop(opf_frozen, opf_cells)
               val () = text_give_back(opf_owner, $A.barr_thaw(opf_frozen))
             in
               (* the size most of the book's text is set in, measured before the first chapter is shown (quire#431) *)
               $P.and_then<measured><spine_built>(publisher_size_measure(serial, chapter_total), llam(_) => $P.ret<spine_built>(SpineBuilt()))
             end
           (* an OPF that cannot be read builds no chapters *)
           | other => let val () = text_taken_free(other) in $P.ret<spine_built>(SpineNotBuilt()) end
       end)

(* The facing side of the shape the page is shown in is shown, the other hidden, both when it is alone (keyword: spread-in-place) *)
fn _boxes_show (): void = let
  val spread = (case+ !_shape of
    | Single() => false
    | AloneLeft() => true
    | AloneRight() => true
    | WithNext() => true
    | WithPrevious() => true): bool
  val left = _on_left(!_shape)
  val () = ui_show("facing-before", spread && ~left)
in ui_show("facing-after", spread && left) end

(* Whether a fixed page is shown in a spread: as the Columns setting
   says (Two always, One never), and at Auto as the book's
   rendition:spread says: never for none, always for both, and for
   landscape or auto (Apple Books' and Thorium's choice) when the view
   is wider than tall *)
fn _spreads_wanted (): bool =
  case+ set_cols_get() of
  | TwoColumns() => true
  | OneColumn() => false
  | AutoColumns() => (case+ !_book_spread of
    | SpreadNone() => false
    | SpreadBoth() => true
    | SpreadLandscape() => let
        val () = _measure_literal("page")
      in $DR.get_measure_w() > $DR.get_measure_h() end
    | SpreadAuto() => let
        val () = _measure_literal("page")
      in $DR.get_measure_w() > $DR.get_measure_h() end)

fn _is_left (slot: page_slot): bool =
  case+ slot of
  | SlotLeft() => true
  | SlotRight() => false
  | SlotCentre() => false
  | SlotNone() => false

fn _is_right (slot: page_slot): bool =
  case+ slot of
  | SlotRight() => true
  | SlotLeft() => false
  | SlotCentre() => false
  | SlotNone() => false

(* How fixed chapter chapter_index is shown: alone when spreads are not
   wanted, or it is centred; else beside the page before or after it
   that makes a spread with it (the left page then the right, or the
   right then the left read right to left), or alone on its side *)
fn _shape_of (serial: int, chapter_index: int): spread_shape =
  if ~_spreads_wanted() then Single()
  else let
    val right_to_left = _is_rtl()
    val @(before, own, after) = book_chapter_slots(serial, chapter_index, right_to_left)
  in
    case+ own of
    | SlotCentre() => Single()
    | SlotNone() => Single()
    | SlotLeft() =>
      if right_to_left then (if _is_right(before) then WithPrevious() else AloneLeft())
      else if _is_right(after) then WithNext() else AloneLeft()
    | SlotRight() =>
      if right_to_left then (if _is_left(after) then WithNext() else AloneRight())
      else if _is_left(before) then WithPrevious() else AloneRight()
  end

(* The boxes of a fixed page, children of the page (styled as .caf.fixed>* is), left first: a page's content is rendered into its box, which
   _fixed_fit sizes and scales. A facing box is not selected (.facing): what the reader marks, selects or reads aloud is the page's *)
fn _boxes_add (): void = let
  val () = ui_el("page", "facing-before", TDiv, "facing")
  val () = ui_add("page", "page-box", TDiv)
  val () = ui_el("page", "facing-after", TDiv, "facing")
in _boxes_show() end

(* How a chapter's load went: shown; or not, because the book's chapters
   could not be found, it has no such chapter, there is no room to read
   it, it could not be read, or a later jump took its place (keyword:
   load-superseded) *)
#pub datatype load_outcome = ChapterShown | SpineNotRead | NoSuchChapter | NoRoomForChapter | ChapterNotRead | ChapterSuperseded

implement $P.dispose<load_outcome>(_) = ()

(* Whether a chapter's load showed it *)
#pub fn load_shown (outcome: load_outcome): bool
implement load_shown (outcome) =
  case+ outcome of
  | ChapterShown() => true
  | SpineNotRead() => false
  | NoSuchChapter() => false
  | NoRoomForChapter() => false
  | ChapterNotRead() => false
  | ChapterSuperseded() => false

(* How load generation went: one overtaken by a later load was superseded, whether it had shown its chapter, failed or neither
   (keyword: load-superseded, quire#1538) *)
fn _load_ended (generation: int, outcome: load_outcome): load_outcome =
  case+ _load_standing(generation) of
  | LoadLatest() => outcome
  | LoadInPage() => ChapterSuperseded()
  | LoadOvertaken() => ChapterSuperseded()

(* Whether the page load generation was going to is turned to: its chapter was shown, or is still in the page, a later load under way, which may
   show nothing (keyword: load-superseded) *)
fn _load_lands (generation: int, outcome: load_outcome): bool =
  case+ _load_standing(generation) of
  | LoadLatest() => load_shown(outcome)
  | LoadInPage() => true
  | LoadOvertaken() => false

(* The text of the chapter entry [data_offset, data_offset + data_size): read as outside cells of the book's outside copy when it
   has one (the browser decompresses them), else taken in the app (zip's inflate, in steps) as before; the sum the archive states is
   checked on the inflated cells either way (quire#529, #849; keyword: outside-chain) *)
fn _chapter_text {file_size:pos}{data_offset:nat}{data_size:pos | data_offset + data_size <= file_size; data_size <= 268435456}{name_offset:nat}
  (serial: int, generation: int, file_size: int file_size, data_offset: int data_offset, data_size: int data_size, method: $Z.compression, name_offset: int name_offset)
  : $P.promise(text_either, $P.Chained) =
  case+ book_entry_sum(serial, name_offset) of
  | ~SumUnknown() => $P.ret<text_either>(TextEitherNone())
  | ~SumKnown(want_high, want_low) =>
    $P.and_then<outside_text><text_either>(outside_chapter_text(file_size, data_offset, data_size, method, want_high, want_low), llam(got) =>
      case+ got of
      | ~OutsideText(taken) => $P.ret<text_either>(text_either_of_outside(taken))
      | ~OutsideTextNone() =>
        (case+ piece_new(data_size) of
         | ~NoPiece() => $P.ret<text_either>(TextEitherNoRoom())
         | ~Piece(compressed_owner, compressed) => let
             val _ = book_read(serial, file_size, data_offset, compressed, data_size)
             val (compressed_length, compressed_lent | compressed_barr) = $A.barr_of_arrx(compressed)
             val first = text_step_start(compressed_length | entry_method_of(method), compressed_barr, data_size, true, want_high, want_low)
           in _chapter_text_steps(compressed_lent | TEXT_STEPS_MOST, WatchLoad(), generation, compressed_owner, first) end))


(* The entries the @import rules of a sheet name, in order: the paths are relative to the sheet's own directory *)
fun _imports_names {file_size:pos}{dir_name_offset,dir_len:nat | dir_name_offset + dir_len <= file_size; dir_len < 65536}{l:agz}{n:pos}{sz:nat} .<sz>.
  (serial: int, file_size: int file_size, dir_name_offset: int dir_name_offset, dir_len: int dir_len,
   data: !$A.borrow(byte, l, n), n: int n, imps: !$CB.book_imports(n, sz)): [m:nat] sheet_names(m) =
  case+ imps of
  | $CB.BImportsNil() => SheetNamesNil()
  | $CB.BImportsCons(o, k, rest) => let
      val tail = _imports_names(serial, file_size, dir_name_offset, dir_len, data, n, rest)
    in
      case+ book_find_relative(serial, file_size, dir_name_offset, dir_len, data, n, o, k) of
      | ~EntryHit(_, _, _, found_offset, found_len) => SheetNamesCons(found_offset, found_len, tail)
      | ~EntryMiss() => tail
    end

(* The @import entries of the sheet text either, an outside text of the entry name[name_offset, name_offset + name_len) *)
fn _sheet_imports_of {file_size:pos}{name_offset:nat}{name_len:pos | name_offset + name_len <= file_size; name_len < 65536}
  (serial: int, file_size: int file_size, name_offset: int name_offset, name_len: int name_len, either: text_either): sheet_names_cell =
  case+ either of
  | ~TextEither(taken, length, own | owner, array, size, as_outside) => let
      val @(frozen, cells) = $A.barr_freeze(array)
      val bytes = $A.cborrow_view(frozen, cells)
      val names = (if as_outside then let
          prval OUTSIDE_OPT_yes(readable) = own
          val read = $CB.book_sheet_read(cells, size, 1, @(250, 248, 245), @(240, 230, 210))
          val dir_len = _opf_prefix_len(serial, file_size, name_offset, name_len)
          val names = (case+ read of
            | @$CB.BookRead(rules, imps, faces) => let
                val names = _imports_names(serial, file_size, name_offset, dir_len, bytes, size, imps)
                prval () = fold@(read)
              in SheetNamesCell(names) end): sheet_names_cell
          val () = $CB.book_read_free(read)
        in names end
        else SheetNamesCell(SheetNamesNil())): sheet_names_cell
      val () = $A.cborrow_view_drop(frozen, bytes)
      val () = $A.cborrow_drop(frozen, cells)
      val () = text_give_back(owner, $A.barr_thaw(frozen))
    in names end
  | ~TextEitherNone() => SheetNamesCell(SheetNamesNil())
  | ~TextEitherNoRoom() => SheetNamesCell(SheetNamesNil())

(* The span's bytes are the text, from i on *)
fun _span_is_at {l:agz}{n:pos}{cs:$A.cells}{o,k:nat | o + k <= n}{i:nat | i <= k} .<k - i>.
  (bytes: !$A.cborrow(l, n, cs), offset: int o, text: string k, length: int k, i: int i): bool =
  if i >= length then true
  else let
    val (_ | value) = $A.cborrow_get(bytes, offset + i)
    val letter = char2int1(string_get_at(text, i))
  in
    if value = letter then _span_is_at(bytes, offset, text, length, i + 1) else false
  end

fn _span_is {l:agz}{n:pos}{cs:$A.cells}{o,k:nat | o + k <= n}{m:nat}
  (bytes: !$A.cborrow(l, n, cs), offset: int o, length: int k, text: string m): bool = let
  val text_length = g1u2i(string1_length(text))
in
  if length = text_length then _span_is_at(bytes, offset, text, text_length, 0) else false
end

(* The digits of the span as a number, or ~1 when it is anything else *)
fun _span_number {l:agz}{n:pos}{cs:$A.cells}{o,k:nat | o + k <= n}{i:nat | i <= k} .<k - i>.
  (bytes: !$A.cborrow(l, n, cs), offset: int o, length: int k, i: int i, acc: int): int =
  if i >= length then acc
  else let
    val (_ | value) = $A.cborrow_get(bytes, offset + i)
  in
    if value >= 48 then
      (if value <= 57 then (if acc > 100000 then ~1 else _span_number(bytes, offset, length, i + 1, acc * 10 + (value - 48))) else ~1)
    else ~1
  end

(* A face's weight descriptor: a number of 1 to 1000, bold, or else normal *)
fn _weight_value {l:agz}{n:pos}{cs:$A.cells}{o,k:nat | o + k <= n}
  (bytes: !$A.cborrow(l, n, cs), offset: int o, length: int k): [w:int | 1 <= w; w <= 1000] int w =
  if length <= 0 then 400
  else if _span_is(bytes, offset, length, "bold") then 700
  else let
    val value = g1ofg0(_span_number(bytes, offset, length, 0, 0))
  in if value >= 1 then (if value <= 1000 then value else 400) else 400 end

fn _style_value {l:agz}{n:pos}{cs:$A.cells}{o,k:nat | o + k <= n}
  (bytes: !$A.cborrow(l, n, cs), offset: int o, length: int k): [s:int | 0 <= s; s <= 2] int s =
  if _span_is(bytes, offset, length, "italic") then 1
  else if _span_is(bytes, offset, length, "oblique") then 2
  else 0

fun _refs_weight {l:agz}{n:pos}{cs:$A.cells}{r:nat} .<r>.
  (bytes: !$A.cborrow(l, n, cs), refs: !$CB.book_refs(n, r), num: int): [w:int | 1 <= w; w <= 1000] int w =
  case+ refs of
  | $CB.BRefsNil() => 400
  | $CB.BRefImport(_, _, rest) => _refs_weight(bytes, rest, num)
  | $CB.BRefFaceSrc(_, _, _, rest) => _refs_weight(bytes, rest, num)
  | $CB.BRefFaceStyle(_, _, _, rest) => _refs_weight(bytes, rest, num)
  | $CB.BRefFaceWeight(face, o, k, rest) =>
      if face = num then _weight_value(bytes, o, k) else _refs_weight(bytes, rest, num)

fun _refs_style {l:agz}{n:pos}{cs:$A.cells}{r:nat} .<r>.
  (bytes: !$A.cborrow(l, n, cs), refs: !$CB.book_refs(n, r), num: int): [s:int | 0 <= s; s <= 2] int s =
  case+ refs of
  | $CB.BRefsNil() => 0
  | $CB.BRefImport(_, _, rest) => _refs_style(bytes, rest, num)
  | $CB.BRefFaceSrc(_, _, _, rest) => _refs_style(bytes, rest, num)
  | $CB.BRefFaceWeight(_, _, _, rest) => _refs_style(bytes, rest, num)
  | $CB.BRefFaceStyle(face, o, k, rest) =>
      if face = num then _style_value(bytes, o, k) else _refs_style(bytes, rest, num)

(* A font file of a face: its entry is kept to be read. The face number is css's own int; it is found among 0 to 31 so that its type says it is one *)
fun _font_job_push {file_size:pos}{name_offset,dir_len:nat | name_offset + dir_len <= file_size; dir_len < 65536}{l:agz}{n:pos}{cs:$A.cells}{o,k:nat | o + k <= n}{r:nat}{i:nat | i <= 32} .<32 - i>.
  (serial: int, file_size: int file_size, name_offset: int name_offset, dir_len: int dir_len,
   bytes: !$A.borrow(byte, l, n), n: int n, cells: !$A.cborrow(l, n, cs), all: !$CB.book_refs(n, r),
   number: int, o: int o, k: int k, i: int i): void =
  if i >= 32 then ()
  else if number = i then
    (case+ book_find_relative(serial, file_size, name_offset, dir_len, bytes, n, o, k) of
     | ~EntryHit(data_offset, data_size, method, found_offset, _) => let
         val weight = _refs_weight(cells, all, number)
         val style = _refs_style(cells, all, number)
         val () = !_font_total := !_font_total + 1
       in
         case+ _font_jobs_take() of
         | ~FontJobsCell(xs) => _font_jobs_put(FontJobsCell(FontJobsCons(file_size, data_offset, data_size, method, found_offset, i, weight, style, xs)))
       end
     | ~EntryMiss() => ())
  else _font_job_push(serial, file_size, name_offset, dir_len, bytes, n, cells, all, number, o, k, i + 1)

fun _font_jobs_collect {file_size:pos}{name_offset,dir_len:nat | name_offset + dir_len <= file_size; dir_len < 65536}{l:agz}{n:pos}{cs:$A.cells}{a,r:nat} .<r>.
  (serial: int, file_size: int file_size, name_offset: int name_offset, dir_len: int dir_len,
   bytes: !$A.borrow(byte, l, n), n: int n, cells: !$A.cborrow(l, n, cs), all: !$CB.book_refs(n, a), cur: !$CB.book_refs(n, r)): void =
  case+ cur of
  | $CB.BRefsNil() => ()
  | $CB.BRefImport(_, _, rest) => _font_jobs_collect(serial, file_size, name_offset, dir_len, bytes, n, cells, all, rest)
  | $CB.BRefFaceWeight(_, _, _, rest) => _font_jobs_collect(serial, file_size, name_offset, dir_len, bytes, n, cells, all, rest)
  | $CB.BRefFaceStyle(_, _, _, rest) => _font_jobs_collect(serial, file_size, name_offset, dir_len, bytes, n, cells, all, rest)
  | $CB.BRefFaceSrc(number, o, k, rest) => let
      val () = (if !_font_total < 64 then _font_job_push(serial, file_size, name_offset, dir_len, bytes, n, cells, all, number, o, k, 0) else ())
    in _font_jobs_collect(serial, file_size, name_offset, dir_len, bytes, n, cells, all, rest) end

(* The font held by outside_font_read added as a face of the container of the chapter last shown, when the chapter is still in the page (_load_in_page),
   else dropped. A font is bytes, not text: it is not read through the text plan, which refuses what is no text (keyword: book fonts) *)
fn _font_added {face:nat | face < 32}{weight:int | 1 <= weight; weight <= 1000}{style:int | 0 <= style; style <= 2}
  (generation: int, face: int face, weight: int weight, style: int style, held: bool): int =
  if held then
    (if _load_in_page(generation) then (if outside_font_added(face, weight, style) then 1 else 0)
     else let val () = outside_font_drop() in 0 end)
  else 0

(* The bytes of the font entry, held when they are the sum the archive states *)
fn _font_bytes {file_size:pos}{data_offset:nat}{data_size:pos | data_offset + data_size <= file_size; data_size <= 268435456}{name_offset:nat}
  (serial: int, file_size: int file_size, data_offset: int data_offset, data_size: int data_size, method: $Z.compression, name_offset: int name_offset)
  : $P.promise(bool, $P.Chained) =
  case+ book_entry_sum(serial, name_offset) of
  | ~SumUnknown() => $P.ret<bool>(false)
  | ~SumKnown(want_high, want_low) => outside_font_read(file_size, data_offset, data_size, method, want_high, want_low)

fun _font_jobs_chain {count:nat} .<count>.
  (serial: int, generation: int, jobs: font_jobs(count)): $P.promise(int, $P.Chained) =
  case+ jobs of
  | ~FontJobsNil() => $P.ret<int>(0)
  | ~FontJobsCons(fs, data_offset, data_size, method, name_offset, face, weight, style, rest) =>
    if not(_load_in_page(generation)) then let val () = _font_jobs_free(rest) in $P.ret<int>(0) end
    else
      $P.and_then<bool><int>(_font_bytes(serial, fs, data_offset, data_size, method, name_offset), llam(held) => let
        val added = _font_added(generation, face, weight, style, held)
      in
        $P.and_then<int><int>(_font_jobs_chain(serial, generation, rest), llam(more) => $P.ret<int>(added + more))
      end)

(* The byte at offset + i, lower-cased as CSS reads an identifier, is the letter i of text (keyword: book first-letter) *)
fn _ascii_lower (value: int): int = if value >= 65 then (if value <= 90 then value + 32 else value) else value

fun _span_ci_at {l:agz}{n:pos}{cs:$A.cells}{o,k:nat | o + k <= n}{i:nat | i <= k} .<k - i>.
  (bytes: !$A.cborrow(l, n, cs), offset: int o, text: string k, length: int k, i: int i): bool =
  if i >= length then true
  else let
    val (_ | value) = $A.cborrow_get(bytes, offset + i)
    val letter = char2int1(string_get_at(text, i))
  in
    if _ascii_lower(value) = letter then _span_ci_at(bytes, offset, text, length, i + 1) else false
  end

(* Whether the sheet's bytes from i name first-letter (keyword: book first-letter, #1131): an escaped spelling is not found *)
fun _names_first_letter {l:agz}{n:pos}{cs:$A.cells}{i:nat | i <= n} .<n - i>.
  (bytes: !$A.cborrow(l, n, cs), size: int n, i: int i): bool =
  if i + 12 > size then false
  else if _span_ci_at(bytes, i, "first-letter", 12, 0) then true
  else _names_first_letter(bytes, size, i + 1)

(* Whether the sheet's bytes from i name first-line (keyword: book first-letter, quire#1128): an escaped spelling is not found *)
fun _names_first_line {l:agz}{n:pos}{cs:$A.cells}{i:nat | i <= n} .<n - i>.
  (bytes: !$A.cborrow(l, n, cs), size: int n, i: int i): bool =
  if i + 10 > size then false
  else if _span_ci_at(bytes, i, "first-line", 10, 0) then true
  else _names_first_line(bytes, size, i + 1)

(* The overrides of a book's ::first-line colour, written only when a sheet names it: for every element it costs the page turn's copy 3.5 ms in 1800 paragraphs (keyword: book first-letter, quire#1128) *)
fn _first_line_rule (): void =
  ui_text("style-book-first-line", ":is(.th-dark,.th-night,.th-grey) [data-book-layout=\"1\"] [data-book-element]::first-line{color:inherit!important}")

(* The overrides of a book's ::first-letter colour, written only when a sheet names it (keyword: book first-letter, #1131) *)
fn _first_letter_rule (): void =
  ui_text("style-book-first-letter", ":is(.th-dark,.th-night,.th-grey) [data-book-layout=\"1\"] [data-book-element]::first-letter{color:inherit!important}")

(* The sheet text either added to the container of the chapter, when the chapter is still in the page (_load_in_page): 1 when it was; its fonts are kept to be read *)
fn _sheet_added {g:int | g == 1 || g == 2}{file_size:pos}{name_offset:nat}{name_len:pos | name_offset + name_len <= file_size; name_len < 65536}
  (layout: int g, serial: int, file_size: int file_size, name_offset: int name_offset, name_len: int name_len, generation: int, either: text_either): int =
  case+ either of
  | ~TextEither(taken, length, own | owner, array, size, as_outside) => let
      val @(frozen, cells) = $A.barr_freeze(array)
      val added = (if as_outside then (if _load_in_page(generation) then let
          prval OUTSIDE_OPT_yes(readable) = own
          val read = $CB.book_sheet_read(cells, size, layout, @(250, 248, 245), @(240, 230, 210))
          val added = outside_sheet_add(readable | layout, cells, read)
          (* a fixed page's gate names every pseudo-element, in the reader's own sheet (keyword: book fixed) *)
          val () = (if layout = 1 then (if _names_first_letter(cells, size, 0) then _first_letter_rule() else ()) else ())
          val () = (if layout = 1 then (if _names_first_line(cells, size, 0) then _first_line_rule() else ()) else ())
          val bytes = $A.cborrow_view(frozen, cells)
          val refs = $CB.book_refs_of(cells, read)
          val all = $CB.book_refs_of(cells, read)
          val dir_len = _opf_prefix_len(serial, file_size, name_offset, name_len)
          val () = _font_jobs_collect(serial, file_size, name_offset, dir_len, bytes, size, cells, all, refs)
          val () = $CB.book_refs_free(refs)
          val () = $CB.book_refs_free(all)
          val () = $A.cborrow_view_drop(frozen, bytes)
          val () = $CB.book_read_free(read)
        in (if added then 1 else 0) end
        else 0) else 0): int
      val () = $A.cborrow_drop(frozen, cells)
      val () = text_give_back(owner, $A.barr_thaw(frozen))
    in added end
  | ~TextEitherNone() => 0
  | ~TextEitherNoRoom() => 0

(* The sheet of the book that is the entry name[name_offset, name_offset + name_len): its imports first (four deep at most), then it *)
fun _sheet_named {g:int | g == 1 || g == 2}{file_size,name_offset,name_len:int}{depth:nat | depth <= 5} .<5-depth, 0>.
  (layout: int g, serial: int, file_size: int file_size, name_offset: int name_offset, name_len: int name_len, depth: int depth, generation: int): $P.promise(int, $P.Chained) =
  if not(_load_in_page(generation)) then $P.ret<int>(0)
  else if depth >= 5 then $P.ret<int>(0)
  else if !_sheet_total >= 32 then $P.ret<int>(0)
  else if file_size <= 0 then $P.ret<int>(0)
  else if name_offset < 0 then $P.ret<int>(0)
  else if name_len <= 0 then $P.ret<int>(0)
  else if name_len >= 65536 then $P.ret<int>(0)
  else if name_offset + name_len > file_size then $P.ret<int>(0)
  else let
    val () = !_sheet_total := !_sheet_total + 1
    val name = $A.alloc<byte>(name_len)
    val _ = book_read(serial, file_size, name_offset, name, name_len)
    val @(name_frozen, name_bytes) = $A.freeze<byte>(name)
    val hit = book_find_entry(serial, file_size, name_bytes, name_len)
    val () = release_bytes(name_frozen, name_bytes)
  in
    case+ hit of
    | ~EntryMiss() => $P.ret<int>(0)
    | ~EntryHit(data_offset, data_size, method, found_offset, found_len) =>
      $P.and_then<text_either><int>(_chapter_text(serial, generation, file_size, data_offset, data_size, method, found_offset), llam(first) => let
        val ~SheetNamesCell(names) = _sheet_imports_of(serial, file_size, found_offset, found_len, first)
      in
        $P.and_then<int><int>(_sheets_chain(layout, serial, file_size, names, depth + 1, generation), llam(_) =>
          $P.and_then<text_either><int>(_chapter_text(serial, generation, file_size, data_offset, data_size, method, found_offset), llam(second) =>
            $P.ret<int>(_sheet_added(layout, serial, file_size, found_offset, found_len, generation, second))))
      end)
  end

and _sheets_chain {g:int | g == 1 || g == 2}{file_size:int}{depth:nat | depth <= 5}{count:nat} .<5-depth, count>.
  (layout: int g, serial: int, file_size: int file_size, names: sheet_names(count), depth: int depth, generation: int): $P.promise(int, $P.Chained) =
  case+ names of
  | ~SheetNamesNil() => $P.ret<int>(0)
  | ~SheetNamesCons(name_offset, name_len, rest) =>
    $P.and_then<int><int>(_sheet_named(layout, serial, file_size, name_offset, name_len, depth, generation), llam(first) =>
      $P.and_then<int><int>(_sheets_chain(layout, serial, file_size, rest, depth, generation), llam(more) => $P.ret<int>(first + more)))

(* The entries the paths of a chapter's links name, relative to the chapter's directory, in the order they were linked *)
fun _sheet_paths_names {file_size:pos}{name_offset,dir_len:nat | name_offset + dir_len <= file_size; dir_len < 65536}{count,a:nat} .<count>.
  (serial: int, file_size: int file_size, name_offset: int name_offset, dir_len: int dir_len, xs: sheet_paths(count), acc: sheet_names(a)): [m:nat] sheet_names(m) =
  case+ xs of
  | ~SheetPathsNil() => acc
  | ~SheetPathsCons(buf, k, rest) => let
      val @(frozen, bytes) = $A.freeze<byte>(buf)
      val acc = (case+ book_find_relative(serial, file_size, name_offset, dir_len, bytes, k, 0, k) of
        | ~EntryHit(_, _, _, found_offset, found_len) => SheetNamesCons(found_offset, found_len, acc)
        | ~EntryMiss() => acc): [m:nat] sheet_names(m)
      val () = release_bytes(frozen, bytes)
    in _sheet_paths_names(serial, file_size, name_offset, dir_len, rest, acc) end

(* The sheets the chapter's head links, read from the book in the grammar of its layout and added to its container (keyword: book sheets) *)
fn _sheets_run {g:int | g == 1 || g == 2}{file_size:pos}{name_offset,dir_len:nat | name_offset + dir_len <= file_size; dir_len < 65536}{count:nat}
  (layout: int g, serial: int, file_size: int file_size, name_offset: int name_offset, dir_len: int dir_len, generation: int, paths: sheet_paths(count)): $P.promise(int, $P.Chained) =
  $P.and_then<int><int>(_sheets_chain(layout, serial, file_size, _sheet_paths_names(serial, file_size, name_offset, dir_len, paths, SheetNamesNil()), 0, generation), llam(sheets) =>
    (* the fonts waiting are those of the chapter that took the page *)
    if not(_load_in_page(generation)) then $P.ret<int>(sheets)
    else (case+ _font_jobs_take() of
     | ~FontJobsCell(jobs) =>
       $P.and_then<int><int>(_font_jobs_chain(serial, generation, jobs), llam(fonts) => $P.ret<int>(sheets + fonts))))

(* The sheets the chapter's head links, read from the book and added to its container (keyword: book sheets): how many were *)
fn _sheets_load {file_size:pos}{name_offset,dir_len:nat | name_offset + dir_len <= file_size; dir_len < 65536}
  (serial: int, file_size: int file_size, name_offset: int name_offset, dir_len: int dir_len, generation: int): $P.promise(int, $P.Chained) = let
  val ~SheetPathsCell(paths) = _sheet_paths_take()
  val layout = outside_sheet_layout()
in
  if layout = 1 then _sheets_run(1, serial, file_size, name_offset, dir_len, generation, paths)
  else if layout = 2 then _sheets_run(2, serial, file_size, name_offset, dir_len, generation, paths)
  else let val () = _sheet_paths_free(paths) in $P.ret<int>(0) end
end

(* The facing pages asked for: the last alone is shown, none once the page is alone or another's (keyword: spread-in-place) *)
val _facing_asked = ref<int>(0)

(* The page shown is one of a spread and the page beside it has not come into its box: from the shape of the page shown until the load
   that brings it ends, not until one begins, which a later load may take the place of. Every load that ends as the latest pays what is
   owed (_load_chapter): one overtaken leaves it to the one that overtook it (keyword: spread-in-place, quire#1545) *)
val _facing_owed = ref<bool>(false)

fn _facing_ask (): int = let
  val () = _size_put(_facing_size, NoViewport())
  val () = !_facing_asked := !_facing_asked + 1
in !_facing_asked end

(* Whether a facing page's load that ended, of load generation, is still the one asked for: then the page beside is owed no more *)
fn _facing_ended (generation: int, asked: int): bool =
  if generation <> !_load_generation || asked <> !_facing_asked then false
  else let val () = !_facing_owed := false in true end

(* Shows chapter facing_index of book serial in the facing box of a
   spread, its content nodes going on from the page's, its size its
   viewport's (else the page's), its links and images its own. Shown
   only while load generation is the last: a later turn has cleared
   it. Its failure leaves the spread's side blank, the page shown *)
fn _facing_open {facing_index:nat} (serial: int, facing_index: int facing_index, generation: int): $P.promise(load_outcome, $P.Chained) = let
  val asked = _facing_ask()
in
  case+ book_chapter_get(serial, facing_index) of
  | ~ChaptersUnknown() => $P.ret<load_outcome>(SpineNotRead())
  | ~ChapterNone(_) => $P.ret<load_outcome>(NoSuchChapter())
  | ~ChapterGot(file_size, chapter_start, compressed_size, method, chapter_name_offset, _, dir_len, _, _) =>
    $P.and_then<text_either><load_outcome>(_chapter_text(serial, generation, file_size, chapter_start, compressed_size, method, chapter_name_offset), llam(either) =>
      case+ either of
      | ~TextEither(taken, _, outside_own | text_array_owner, xhtml, xhtml_size, as_outside) =>
             if ~_facing_ended(generation, asked) then let
               val () = text_give_back(text_array_owner, xhtml)
             in $P.ret<load_outcome>(ChapterSuperseded()) end
             else let
               (* the text is the barr of the take, whose proof the walks take (#849):
                  the cells of the text are in the type for the cut (#568), and the
                  plain borrow the parser and the page read through is a view of the
                  same bytes *)
               val @(xhtml_frozen, xhtml_cells) = $A.barr_freeze(xhtml)
               val xhtml_bytes = $A.cborrow_view(xhtml_frozen, xhtml_cells)
               val nodes = xhtml_parse(xhtml_bytes, xhtml_size)
               val () = _size_put(_facing_size, xhtml_viewport(xhtml_bytes, nodes))
               val doc = $D.open_document($A.text_lit("bats-root"), 9)
               val () = !_render_into := IntoFacingBox()
               val no_fragment = FragmentNone()
               val () = _svg_style_put(SvgStyleNone())
               val found = _render_nodes(taken, OUTSIDE_OPT_no() | doc, xhtml_bytes, xhtml_cells, xhtml_size, false, ~1, nodes, images_nil(), no_fragment, WalkOutside())
               val () = _fragment_free(no_fragment)
               val () = !_render_into := IntoPage()
               val () = $D.destroy(doc)
               val () = $X.free_nodes(nodes)
               (* its files are the page's, which it is beside, not this load's: the page may be of a load before (keyword: late-file) *)
               val () = _load_images(serial, file_size, chapter_name_offset, dir_len, xhtml_bytes, xhtml_size, found, !_shown_generation, facing_index)
               val () = $A.cborrow_view_drop(xhtml_frozen, xhtml_bytes)
               val () = $A.cborrow_drop(xhtml_frozen, xhtml_cells)
               val () = text_give_back(text_array_owner, $A.barr_thaw(xhtml_frozen))
               val () = _fixed_fit()
             in $P.ret<load_outcome>(ChapterShown()) end
      | ~TextEitherNoRoom() => $P.ret<load_outcome>(if _facing_ended(generation, asked) then NoRoomForChapter() else ChapterSuperseded())
      | ~TextEitherNone() => $P.ret<load_outcome>(if _facing_ended(generation, asked) then ChapterNotRead() else ChapterSuperseded()))
end

(* The facing page of fixed chapter chapter_index, on the other side of a spread of two; the page is shown whatever becomes of it,
   but not to a load that was overtaken (keyword: load-superseded). Nothing is loaded when it is in its box already *)
fn _facing_beside {chapter_index:nat} (serial: int, chapter_index: int chapter_index, generation: int): $P.promise(load_outcome, $P.Chained) =
  if ~(!_facing_owed) then $P.ret<load_outcome>(ChapterShown())
  else case+ !_shape of
  | WithNext() => $P.and_then<load_outcome><load_outcome>(_facing_open(serial, chapter_index + 1, generation), llam(_) => $P.ret<load_outcome>(_load_ended(generation, ChapterShown())))
  | WithPrevious() =>
    if chapter_index > 0 then $P.and_then<load_outcome><load_outcome>(_facing_open(serial, chapter_index - 1, generation), llam(_) => $P.ret<load_outcome>(_load_ended(generation, ChapterShown())))
    else $P.ret<load_outcome>(ChapterShown())
  | Single() => $P.ret<load_outcome>(ChapterShown())
  | AloneLeft() => $P.ret<load_outcome>(ChapterShown())
  | AloneRight() => $P.ret<load_outcome>(ChapterShown())

(* The page beside the one shown, loaded if it is still owed (keyword: spread-in-place, quire#1545) *)
fn _facing_owed_load (): void = case+ reading_get() of
  | @(_, _, chapter, _) =>
    if chapter <= 0 then ()
    else $P.finish<load_outcome>(_facing_beside(book_serial(), chapter - 1, !_load_generation), llam(_) => ())

(* What the render of the page itself counted, which its facing page's goes on from: its content nodes, its text parts and whether
   one of its texts was cut (keyword: spread-in-place) *)
val _page_nodes = ref<[count:nat] int count>(0)
val _page_parts = ref<[count:nat] int count>(0)
val _page_cut = ref<bool>(false)

(* The facing page is taken out: its boxes are emptied, and all that is kept by the numbers of its content nodes, the ones from
   _page_nodes on, is given up in the same task, the page's own kept; the next facing page has the same numbers. The copy of the
   page in the turn sheet stops loading first, as its URLs are revoked (keyword: stop-media). A table by content node added to
   the reader is given up here as well as where a chapter is rendered; what is kept once for the page is not written by the page beside
   (_render_shown; keyword: spread-in-place) *)
fn _facing_drop (): void = let
  val _ = _facing_ask()
  val () = ui_stop_media("turn-sheet")
  val () = ui_clear_media_stopped("facing-before")
  val () = ui_clear_media_stopped("facing-after")
  val limit = !_page_nodes
  val+ ~MediaCell(media) = _media_take()
  val () = _media_put(MediaCell(_media_below(media, limit)))
  val+ ~ImageRetriesCell(retries) = _image_retries_take()
  val () = _image_retries_put(ImageRetriesCell(_image_retries_below(retries, limit)))
  val+ ~PicturesCell(pictures) = _pictures_take()
  val () = _pictures_put(PicturesCell(_pictures_below(pictures, limit)))
  val+ ~LinksCell(links) = _links_take()
  val () = _links_put(LinksCell(_links_below(links, limit)))
  val () = !_content_count := limit
  val () = !_part_count := !_page_parts
in !_chapter_cut := !_page_cut end

(* ============================================================
   The layout held (keyword: layout-held, quire#1326): a layout of a
   chapter is made only when its inputs are not those of the layout the
   reader holds, whatever asked for it (a jump back to the place shown,
   a relayout once the area changed and changed back). Its inputs: the
   book, the chapter, what its render takes from the settings (the
   publisher's sizes and the reader's size, the book's styles, spreads)
   and the area it is laid out in. A relayout asked because something
   they do not name changed (the type, a face come in) makes new ones
   ============================================================ *)

(* The inputs of the last layout made; chapter 0 when none was. Whether
   the page holds it: not while a render replaces the page, nor after a
   spread's, whose facing page is loaded after it *)
val _held_shown = ref<bool>(false)
val _held_serial = ref<int>(0)
val _held_chapter = ref<int>(0)
val _held_sizes = ref<int>(0)
val _held_size = ref<int>(0)
val _held_styles = ref<int>(0)
val _held_spreads = ref<bool>(false)
val _held_width = ref<int>(0)
val _held_height = ref<int>(0)

(* How many layouts were made of the inputs held, 1 when each is made
   once: the reader's data-layouts *)
val _held_layouts = ref<Nat>(0)

fn _sizes_code (): int = case+ set_sizes_get() of SizesInProportion() => 1 | SizesAsPublished() => 2

fn _styles_code (): int = case+ set_book_styles_get() of BookStylesOn() => 1 | BookStylesOff() => 2

(* Whether a load of chapter (from 1) of the open book, with the settings as they are, would render what the last layout made was
   rendered with: the area and what only the page's style names (the columns, the type) are none of a render's inputs *)
fn _held_render (chapter: int): bool = let
  val size = (set_size_get()): int
in
  if !_held_chapter <= 0 then false
  else if chapter <> !_held_chapter then false
  else if book_serial() <> !_held_serial then false
  else if _sizes_code() <> !_held_sizes then false
  else if size <> !_held_size then false
  else _styles_code() = !_held_styles
end

(* Whether a layout of chapter (from 1) of the open book in an area of
   width by height, with the settings as they are, has the inputs of the
   last one made *)
fn _held_is (chapter: int, width: int, height: int): bool =
  if ~_held_render(chapter) then false
  else if width <> !_held_width then false
  else if height <> !_held_height then false
  else if _spreads_wanted() then !_held_spreads
  else ~(!_held_spreads)

(* Whether chapter (from 1) is the one shown and laid out with the inputs
   it would be laid out with now, in the area as it is now *)
fn _held_now (chapter: int): bool = let
  val shown = (case+ reading_get() of @(_, _, shown, _) => shown): int
in
  if ~(!_held_shown) then false
  else if shown <> chapter then false
  else let
    val () = _measure_literal("page")
    val width = $DR.get_measure_w()
    val height = $DR.get_measure_h()
  in _held_is(chapter, width, height) end
end

(* The page does not hold the last layout made: a render replaces it, or a
   spread's facing page is still to come *)
fn _held_drop (): void = !_held_shown := false

(* No layout is held, so a layout anew counts 1 (keyword: layout-held, relayout-sliced) *)
fn _held_forget (): void = let
  val () = !_held_shown := false
in !_held_chapter := 0 end

fn _held_layouts_show (): void = let
  val buf = $A.alloc<byte>(16)
  val offset = $S.int_to_str(buf, 0, 16, !_held_layouts)
in ui_attr_buf("reader", ALayouts, buf, offset) end

(* A layout made by a render and just measured (_measure_pagination): its inputs are held, and it is counted with
   the layouts made of the same before it *)
fn _layout_made (): void = let
  val chapter = (case+ reading_get() of @(_, _, chapter, _) => chapter): int
  val width = !_page_width
  val height = !_page_height
  val again = _held_is(chapter, width, height)
  val count = (if again then !_held_layouts + 1 else 1): Nat
  val () = !_held_layouts := count
  val () = !_held_shown := true
  val () = !_held_serial := book_serial()
  val () = !_held_chapter := chapter
  val () = !_held_sizes := _sizes_code()
  val size = set_size_get()
  val () = !_held_size := size
  val () = !_held_styles := _styles_code()
  val () = !_held_spreads := _spreads_wanted()
  val () = !_held_width := width
  val () = !_held_height := height
in _held_layouts_show() end

(* A relayout just measured the chapter shown (anew: the type or a face changed). The render's inputs stay those the
   render took: the settings may be others now, and a relayout does not render again (the publisher's sizes were given
   by the render; a reload asked after the settings changed makes it again, keyword: layout-held); only the area is
   the new one, and the spreads, which a reflowed chapter takes only from its layout and a fixed page from the render or
   from _spread_in_place, before this (quire#1507) *)
fn _layout_measured (anew: bool): void = let
  val chapter = (case+ reading_get() of @(_, _, chapter, _) => chapter): int
  val width = !_page_width
  val height = !_page_height
in
  if (if !_held_chapter <> chapter then true else book_serial() <> !_held_serial) then !_held_shown := false
  else let
    val again = (if anew then false else (if width = !_held_width then height = !_held_height else false)): bool
    val count = (if again then !_held_layouts + 1 else 1): Nat
    val () = !_held_layouts := count
    val () = !_held_shown := true
    val () = !_held_width := width
    val () = !_held_height := height
    (* the relayout laid the chapter out in the spreads wanted now, so a jump in it is shown in the layout held, not
       rendered again (keyword: layout-held, quire#1507) *)
    val () = !_held_spreads := _spreads_wanted()
  in _held_layouts_show() end
end

(* The document's queued operations are applied, and a new document is opened: what was written is there for what follows *)
fn _document_again {doc_location:agz} (doc: $D.document(doc_location)): [fresh:agz] $D.document(fresh) = let
  val () = $D.destroy(doc)
in $D.open_document($A.text_lit("bats-root"), 9) end

(* The chapter being rendered in slices (keyword: render-slice): its text and the proofs of it, its parsed tree, and what the last
   slice needs to finish it (the book, its place in it, the load it is for) *)
datavtype render_pending =
  | {l:agz}{n:pos}{cs:$A.cells}{b:bool}{tree_size:nat}{file_size:pos}{name_offset,dir_len:nat | name_offset + dir_len <= file_size; dir_len < 65536}{chapter_index:int}
    RenderPending of (TEXT_TAKEN(cs, n), OUTSIDE_OPT(cs, b) | text_owner(l, n), $A.cfrozen(l, n, 2, cs), $A.cborrow(l, n, cs), $A.borrow(byte, l, n),
      int n, $X.xml_node_list(n, tree_size), bool b, int file_size, int name_offset, int dir_len, int chapter_index)
  | NoRenderPending of ()

val _render_pending = ref<render_pending>(NoRenderPending())

fn _render_pending_take (): render_pending = let
  var cell: render_pending = NoRenderPending()
  val () = ref_exch_elt<render_pending>(_render_pending, cell)
in cell end

(* What the slices hold is given up: another chapter took the page, or another book is opened. The page then has only some of the chapter, so no
   layout of it is held: a jump back to it, or a relayout, loads it (keyword: layout-held, render-slice, quire#1534) *)
fn _render_pending_free (pending: render_pending): void =
  case+ pending of
  | ~RenderPending(_, _ | owner, frozen, cells, bytes, _, nodes, _, _, _, _, _) => let
      val () = _held_forget()
      val () = publisher_sizes_end()
      val () = !_render_into := IntoPage()
      val () = outside_sink_close()
      val () = !_rest_given_up := true
      val () = !_count_pending := false
      val () = _slice_stop_put(SliceStopNone())
      val () = content_held_set(~1)
      val () = $X.free_nodes(nodes)
      val () = $A.cborrow_view_drop(frozen, bytes)
      val () = $A.cborrow_drop(frozen, cells)
    in text_give_back(owner, $A.barr_thaw(frozen)) end
  | ~NoRenderPending() => ()

fn _render_pending_put (pending: render_pending): void = let
  var cell: render_pending = pending
  val () = ref_exch_elt<render_pending>(_render_pending, cell)
in _render_pending_free(cell) end

(* The chapter in the page leaves it: its slices still to come are given up here, never as a load begins, which may show nothing and leave the
   chapter as it is, and with them the hit to mark and the place to go to once it was whole (keyword: render-slice, quire#1539) *)
fn _chapter_leave (): void = let
  val () = _render_pending_free(_render_pending_take())
  val () = !_mark_node := ~1
in !_part_wanted := ~1 end

(* The type of the audio entry whose name is [name_offset, name_offset +
   name_len) in the book's file (audio_type_of) *)
fn _audio_kind {file_size:pos}{name_offset:nat}{name_len:pos | name_offset + name_len <= file_size; name_len < 65536}
  (serial: int, file_size: int file_size, name_offset: int name_offset, name_len: int name_len): audio_type = let
  val name = $A.alloc<byte>(name_len)
  val _ = book_read(serial, file_size, name_offset, name, name_len)
  val @(name_frozen, name_bytes) = $A.freeze<byte>(name)
  val kind = audio_type_of(name_bytes, name_len)
  val () = release_bytes(name_frozen, name_bytes)
in kind end

(* The clip's audio: the entry at [data_offset, data_offset + data_size),
   stored as method says, of type kind; none when data_size is 0 *)
fn _audio_put {count:pos}{clip:nat | clip < count}
  (table: !clip_table(count), clip: int clip, data_offset: int, data_size: int, method: $Z.compression, kind: audio_type): void =
  if data_size <= 0 then clip_audio_none(table, clip)
  else clip_audio_set(table, clip, data_offset, data_size, method, kind)

(* Each clip's audio from clip on, its src's path in the SMIL smil[0,
   smil_size), found in book serial's index relative to the SMIL's
   directory (the first dir_len bytes of its name, at name_offset): the
   entry's data, or none. A src the clip before had too (last_src,
   last_len) is the entry found for it (last_offset, last_size, 0 for
   none, last_method, last_kind) *)
fun _audio_resolve {file_size:pos}{name_offset,dir_len:nat | name_offset + dir_len <= file_size; dir_len < 65536}{l:agz}{n:pos}{count:pos}{clip:nat | clip <= count} .<count - clip>.
  (serial: int, file_size: int file_size, name_offset: int name_offset, dir_len: int dir_len,
   smil: !$A.borrow(byte, l, n), smil_size: int n, table: !clip_table(count), count: int count, clip: int clip,
   last_src: Int, last_len: Int, last_offset: int, last_size: int, last_method: $Z.compression, last_kind: audio_type): void =
  if clip >= count then ()
  else let
    val src_offset = clip_src_offset(table, clip)
    val src_len = clip_src_len(table, clip)
  in
    if src_offset < 0 then let
      val () = clip_audio_none(table, clip)
    in _audio_resolve(serial, file_size, name_offset, dir_len, smil, smil_size, table, count, clip + 1, ~1, 0, 0, 0, $Z.Stored(), AudioOther()) end
    else if src_len <= 0 then let
      val () = clip_audio_none(table, clip)
    in _audio_resolve(serial, file_size, name_offset, dir_len, smil, smil_size, table, count, clip + 1, ~1, 0, 0, 0, $Z.Stored(), AudioOther()) end
    else if src_offset > smil_size - src_len then let
      val () = clip_audio_none(table, clip)
    in _audio_resolve(serial, file_size, name_offset, dir_len, smil, smil_size, table, count, clip + 1, ~1, 0, 0, 0, $Z.Stored(), AudioOther()) end
    else let
      val same = (if last_len <> src_len then false
        else if last_src < 0 then false
        else if last_src > smil_size - src_len then false
        else $S.borrow_region_eq(smil, smil_size, last_src, src_offset, src_len)): bool
    in
      if same then let
        val () = _audio_put(table, clip, last_offset, last_size, last_method, last_kind)
      in _audio_resolve(serial, file_size, name_offset, dir_len, smil, smil_size, table, count, clip + 1, src_offset, src_len, last_offset, last_size, last_method, last_kind) end
      else (case+ book_find_relative(serial, file_size, name_offset, dir_len, smil, smil_size, src_offset, src_len) of
        | ~EntryHit(data_offset, data_size, method, entry_name_offset, entry_name_len) => let
            val kind = _audio_kind(serial, file_size, entry_name_offset, entry_name_len)
            val () = clip_audio_set(table, clip, data_offset, data_size, method, kind)
          in _audio_resolve(serial, file_size, name_offset, dir_len, smil, smil_size, table, count, clip + 1, src_offset, src_len, data_offset, data_size, method, kind) end
        | ~EntryMiss() => let
            val () = clip_audio_none(table, clip)
          in _audio_resolve(serial, file_size, name_offset, dir_len, smil, smil_size, table, count, clip + 1, src_offset, src_len, 0, 0, $Z.Stored(), AudioOther()) end)
    end
  end

(* Reads and parses the Media Overlay of chapter chapter_index of book
   serial, when it has one, for load generation: its clips, each with its
   audio found in the book, wait in the pending cell for the chapter's
   render, which has just taken the page from the chapter the clips there were for *)
fn _overlay_load {chapter_index:nat} (serial: int, chapter_index: int chapter_index, generation: int): void = let
  val () = _overlay_pending_put(NoOverlayPending())
in
  case+ book_overlay_get(serial, chapter_index) of
  | ~OverlayNone() => ()
  | ~OverlayGot(file_size, data_start, compressed_size, method, name_offset, _, dir_len) =>
    (case+ piece_new(compressed_size) of
     | ~NoPiece() => ()
     | ~Piece(compressed_owner, compressed) => let
         val _ = book_read(serial, file_size, data_start, compressed, compressed_size)
         (* the entry's bytes are lent as a barr and taken with its proofs (#1171, a piece of #850); an entry of
            over 1048576 bytes is taken whole too (arena-text) *)
         val taken_text = (let
             val (compressed_length, compressed_lent | compressed_barr) = $A.barr_of_arrx(compressed)
             val @(compressed_back, text) = take_text_proved(compressed_length | entry_method_of(method), compressed_barr, compressed_size)
             val () = piece_free(compressed_owner, $A.barr_to_arrx(compressed_lent | compressed_back))
           in text end): [kind:$Z.inflate_kind][cs:$A.cells] text_taken(kind, cs)
       in
         case+ taken_text of
         | ~TextTaken(_, _, _, _ | smil_owner, smil, smil_size) => let
             val @(smil_frozen, smil_cells) = $A.barr_freeze(smil)
             val smil_bytes = $A.cborrow_view(smil_frozen, smil_cells)
             val nodes = $X.parse_document(smil_bytes, smil_size)
             val found = overlay_count(smil_bytes, nodes)
             val count = (if found > 32768 then 32768 else found): [count:nat | count <= CLIP_MAX] int count
           in
             if count <= 0 then let
               val () = $X.free_nodes(nodes)
               val () = $A.cborrow_view_drop(smil_frozen, smil_bytes)
               val () = $A.cborrow_drop(smil_frozen, smil_cells)
               val () = text_give_back(smil_owner, $A.barr_thaw(smil_frozen))
               (* a SMIL with no audio has nothing to play: the text is read
                  by speech, where the platform speaks (the suite's mol-tts_single
                  and mol-tts_multi), as for a book with no narration *)
             in _narration_offered(false) end
             else (case+ clip_table_new(count) of
               | ~ClipTableNone() => let
                   val () = $X.free_nodes(nodes)
                   val () = $A.cborrow_view_drop(smil_frozen, smil_bytes)
                   val () = $A.cborrow_drop(smil_frozen, smil_cells)
                 in text_give_back(smil_owner, $A.barr_thaw(smil_frozen)) end
               | ~ClipTableMade(table) => let
                   val () = _narration_offered(true)
                   val _ = overlay_fill(smil_bytes, nodes, table, count)
                   val () = $X.free_nodes(nodes)
                   val () = _audio_resolve(serial, file_size, name_offset, dir_len, smil_bytes, smil_size, table, count, 0, ~1, 0, 0, 0, $Z.Stored(), AudioOther())
                 in _overlay_pending_put(OverlayPending(smil_owner, smil_frozen, smil_cells, smil_bytes, smil_size, table, count, 0, chapter_index, generation)) end)
           end
         | other => text_taken_free(other)
       end)
end

(* Shows chapter chapter_index of book serial, from its chapters, its
   overlay's clips matched to its content nodes as they are made *)
fn _chapter_render {chapter_index:nat} (serial: int, chapter_index: int chapter_index, generation: int): $P.promise(load_outcome, $P.Chained) =
  case+ book_chapter_get(serial, chapter_index) of
  | ~ChaptersUnknown() => $P.ret<load_outcome>(SpineNotRead())
  | ~ChapterNone(chapter_count) => let
      val () = (case+ reading_get() of
        | @(page, page_count, chapter, _) => reading_set(@(page, page_count, chapter, chapter_count)))
    in $P.ret<load_outcome>(NoSuchChapter()) end
  | ~ChapterGot(file_size, chapter_start, compressed_size, method, chapter_name_offset, _, dir_len, layout, chapter_count) => let
      val () = (case+ reading_get() of
        | @(page, page_count, chapter, _) => reading_set(@(page, page_count, chapter, chapter_count)))
    in
      $P.and_then<text_either><load_outcome>(_chapter_text(serial, generation, file_size, chapter_start, compressed_size, method, chapter_name_offset), llam(either) =>
      case+ either of
      | ~TextEither(taken, _, outside_own | text_array_owner, xhtml, xhtml_size, as_outside) =>
        (* a load superseded while its text was taken in steps shows nothing (#1300) *)
        if generation <> !_load_generation then let
          val () = text_give_back(text_array_owner, xhtml)
        in $P.ret<load_outcome>(ChapterSuperseded()) end
        else let
                  (* the text is the barr of the take, as the facing page's is (#568, #849) *)
                  val @(xhtml_frozen, xhtml_cells) = $A.barr_freeze(xhtml)
                  val xhtml_bytes = $A.cborrow_view(xhtml_frozen, xhtml_cells)
                in
                  (* A document that is not well formed is an error, as it is
                     for a reading system that is a non-validating XML
                     processor (EPUB RS 3.3 §3.1, the suite's
                     pub-xml-non-validating_unclosed and pub-xml-names) *)
                  case+ xml_well_formed(xhtml_bytes, xhtml_size) of
                  | Malformed() => let
                      val () = $A.cborrow_view_drop(xhtml_frozen, xhtml_bytes)
                      val () = $A.cborrow_drop(xhtml_frozen, xhtml_cells)
                      val () = text_give_back(text_array_owner, $A.barr_thaw(xhtml_frozen))
                    in $P.ret<load_outcome>(ChapterNotRead()) end
                  | WellFormed() => let
                  val () = _chapter_leave()
                  val () = _overlay_load(serial, chapter_index, generation)
                  val nodes = xhtml_parse(xhtml_bytes, xhtml_size)
                  val () = !_chapter_bytes := xhtml_size
                  val () = !_chapter_cut := false
                  val () = _cut_texts_put(CutTextsCell(cut_texts_nil()))
                  val () = _child_marks_put(ChildMarksCell(child_marks_nil()))
                  val () = !_child_marked := 0
                  val () = !_child_count := 0
                  val () = ui_clear("style-held")
                  (* what is kept for the elements of the page goes with them, not as a load begins, which may leave the page as it is: the
                     fallbacks of its images, and the URLs of its audio and video, revoked (quire#450; keyword: late-file) *)
                  val () = _image_retries_put(ImageRetriesCell(image_retries_nil()))
                  val () = _media_forget()

                  (* Clear the content area, then render the XHTML tree
                     into it: one document for the chapter *)
                  val doc = $D.open_document($A.text_lit("bats-root"), 9)
                  val @(page_id, page_id_len) = _node_id(~1)
                  val @(page_id_frozen, page_id_bytes) = $A.freeze<byte>(page_id)
                  val () = !_shown_generation := generation
                  val () = !_page_serial := serial
                  val () = !_fragment_node := ~1
                  val () = $D.remove_children(doc, page_id_bytes, page_id_len)
                  val () = _held_drop()
                  val () = release_bytes(page_id_frozen, page_id_bytes)
                  (* the page is empty before the book's container is made in it (keyword: book container) *)
                  val () = $D.destroy(doc)
                  val doc = $D.open_document($A.text_lit("bats-root"), 9)
                  val _ = (case+ layout of
                    | PrePaginated() => false
                    | Reflowable() =>
                      if as_outside then (if (case+ set_book_styles_get() of BookStylesOn() => true | BookStylesOff() => false) then let
                        prval OUTSIDE_OPT_yes(readable) = outside_own
                      in outside_sink_open(readable | xhtml_cells, xhtml_size, false) end
                      else false) else false)
                  val () = !_body_made := false
                  val () = !_content_count := 0
                  val () = !_part_count := 0
                  val () = _sheets_reset()
                  val () = _links_put(LinksCell(links_nil()))
                  val () = _pictures_put(PicturesCell(pictures_nil()))
                  val () = _breaks_put(BreaksCell(breaks_nil()))
                  (* a fixed page, its own size (_fixed_fit); reflowed, the
                     page's inline style taken away. Set vertically, not
                     rtl: direction:rtl would turn the inline axis, down
                     the page, upward *)
                  val () = !_layout := layout
                  (* shown alone or in a spread; its facing page, if any,
                     after it (_facing_open) *)
                  val _ = _facing_ask()
                  val () = !_spreads_shown := (case+ layout of PrePaginated() => _spreads_wanted() | Reflowable() => false)
                  val shape = (case+ layout of PrePaginated() => _shape_of(serial, chapter_index) | Reflowable() => Single()): spread_shape
                  val () = !_shape := shape
                  val () = !_facing_owed := _paired()
                  val size = xhtml_viewport(xhtml_bytes, nodes)
                  val () = (case+ layout of
                    | PrePaginated() => let
                        val () = ui_attr("page", AClass, "caf fixed")
                        val () = !_render_into := IntoPageBox()
                      in _page_size_keep(size) end
                    | Reflowable() => viewport_free(size))
                  (* the page is emptied before its boxes are made, and they are there before a fixed page's container is made in
                     its box (keyword: book fixed) *)
                  val doc = (case+ layout of
                    | PrePaginated() => let
                        val doc = _document_again(doc)
                        val () = _boxes_add()
                      in doc end
                    | Reflowable() => doc): [fresh:agz] $D.document(fresh)
                  val _ = (case+ layout of
                    | Reflowable() => false
                    | PrePaginated() =>
                      if as_outside then (if (case+ set_book_styles_get() of BookStylesOn() => true | BookStylesOff() => false) then let
                        prval OUTSIDE_OPT_yes(readable) = outside_own
                      in outside_sink_open(readable | xhtml_cells, xhtml_size, true) end
                      else false) else false)
                  val () = (case+ _writing() of
                    | VerticalRightToLeft() => ui_attr("page", AClass, "caf vertical")
                    | VerticalLeftToRight() => ui_attr("page", AClass, "caf vertical-lr")
                    | Horizontal() => (case+ layout of
                      | PrePaginated() => ()
                      | Reflowable() => if _is_rtl() then ui_attr("page", AClass, "caf rtl") else ui_attr("page", AClass, "caf")))
                  val () = _rows_set()
                  val () = !_root_dir := RootDirNone()
                  val () = !_auto_direction := (case+ _writing() of
                    | Horizontal() => (case+ layout of
                      | PrePaginated() => false
                      | Reflowable() => if _is_rtl() then !_direction_inferred else false)
                    | VerticalRightToLeft() => false
                    | VerticalLeftToRight() => false)
                  val () = _page_book_lang(doc)
                  val fragment = _fragment_take()
                  (* the sizes the publisher gave its elements, loaded with the chapter *)
                  val () = publisher_sizes_begin(chapter_index, generation)
                  (* a reflowed chapter asked at its first page is made in slices: the first now, the others after the page is shown
                     (keyword: render-slice) *)
                  val sliced = (case+ layout of PrePaginated() => false | Reflowable() => !_slice_wanted): bool
                  val () = !_slice_wanted := false
                  val () = !_slice_budget := (if sliced then SLICE_FIRST_NODES else ~1)
                  val () = _slice_stop_put(SliceStopNone())
                  val () = content_held_set(~1)
                  val () = !_slice_resuming := false
                  val found = _render_nodes(taken, outside_own | doc, xhtml_bytes, xhtml_cells, xhtml_size, as_outside, ~1, nodes, images_nil(), fragment, WalkOutside())
                  val stopped = (_slice_stopped() || content_held_from() >= 0): bool
                  val () = !_render_into := IntoPage()
                  val () = _fragment_put(fragment)
                  val () = $D.destroy(doc)
                  (* the CFIs of this chapter's annotations that have none (quire#903, keyword: annotation-cfi) *)
                  val () = annot_cfi_fill(chapter_index, xhtml_bytes, xhtml_cells, nodes, chapter_index)
                  (* Its images, named relative to the chapter's directory *)
                  val () = _load_images(serial, file_size, chapter_name_offset, dir_len, xhtml_bytes, xhtml_size, found, generation, chapter_index)
                  val () = !_page_nodes := !_content_count
                  val () = !_page_parts := !_part_count
                  val () = !_page_cut := !_chapter_cut
                  val () = !_count_pending := stopped
                  val () = !_rest_given_up := false
                  val () = (if stopped then let
                      val () = !_slice_serial := serial
                      (* the container is kept for the sheets, and is the sink again in the next slice *)
                      val () = outside_sink_close()
                      val () = !_slice_resuming := true
                    in _render_pending_put(RenderPending(taken, outside_own | text_array_owner, xhtml_frozen, xhtml_cells, xhtml_bytes, xhtml_size, nodes, as_outside,
                         file_size, chapter_name_offset, dir_len, chapter_index)) end
                    else let
                      val () = publisher_sizes_end()
                      val () = outside_sink_close()
                      val () = $X.free_nodes(nodes)
                      (* only the clip table is kept, for the narration *)
                      val () = _overlay_finish(chapter_index, generation)
                      val () = $A.cborrow_view_drop(xhtml_frozen, xhtml_bytes)
                      val () = $A.cborrow_drop(xhtml_frozen, xhtml_cells)
                    in text_give_back(text_array_owner, $A.barr_thaw(xhtml_frozen)) end)

                  val () = (case+ reading_get() of
                    | @(page, page_count, _, chapter_count) => reading_set(@(page, page_count, chapter_index + 1, chapter_count)))
                  (* The chapter's title in the top bar *)
                  val () = toc_title(chapter_index)
                  val () = (case+ reading_get() of @(_, _, _, chapter_count) => _ticks_show(chapter_count))
                  (* an annotation that names a node this chapter has not is not found in it (the last slice says so, when the chapter is made in slices) *)
                  val () = (if stopped then () else annot_chapter_shown(!_content_count))
                  val () = (if stopped then () else annot_marks())
                in
                  (* the book's sheets are read before the pages are counted (keyword: book sheets) *)
                  $P.and_then<int><load_outcome>(_sheets_load(serial, file_size, chapter_name_offset, dir_len, generation), llam(_) =>
                  case+ _load_standing(generation) of
                  | LoadOvertaken() => $P.ret<load_outcome>(ChapterSuperseded())
                  (* laid out all the same, not held: the page is left on it if the later load shows nothing *)
                  | LoadInPage() => let
                      val () = _tcy_refit()
                      val () = _measure_pagination()
                    in $P.ret<load_outcome>(ChapterSuperseded()) end
                  | LoadLatest() => let
                      val () = _tcy_refit()
                      val () = _measure_pagination()
                      val () = _layout_made()
                      (* a spread's facing page is loaded after it: not held (keyword: layout-held) *)
                      val () = (if _paired() then _held_drop() else ())
                    in _facing_beside(serial, chapter_index, generation) end)
                end
                end
      | ~TextEitherNoRoom() => $P.ret<load_outcome>(NoRoomForChapter())
      | ~TextEitherNone() =>
        if generation <> !_load_generation then $P.ret<load_outcome>(ChapterSuperseded())
        else $P.ret<load_outcome>(ChapterNotRead()))
    end

(* The sizes the publisher gave the elements of chapter chapter_index of
   book serial, made ready for its render (quire#431): a reflowed chapter's
   alone (a fixed page is not restyled), against the book's dominant size or as the
   publisher set them with the reader's size for the root, as the setting says *)
fn _sizes_load {chapter_index:nat} (serial: int, chapter_index: int chapter_index, generation: int): $P.promise(measured, $P.Chained) =
  case+ book_chapter_get(serial, chapter_index) of
  | ~ChapterGot(_, _, _, _, _, _, _, layout, _) =>
    (case+ layout of
     | PrePaginated() => $P.ret<measured>(Measured())
     | Reflowable() =>
       (case+ set_sizes_get() of
        | SizesInProportion() => publisher_sizes_load(serial, chapter_index, generation, SizesNormalised(), set_size_get())
        | SizesAsPublished() => publisher_sizes_load(serial, chapter_index, generation, SizesRespected(), set_size_get())))
  | ~ChapterNone(_) => $P.ret<measured>(Measured())
  | ~ChaptersUnknown() => $P.ret<measured>(Measured())

(* Shows chapter chapter_index of book serial: its publisher's sizes first, then
   the chapter *)
fn _chapter_open {chapter_index:nat} (serial: int, chapter_index: int chapter_index, generation: int): $P.promise(load_outcome, $P.Chained) =
  $P.and_then<measured><load_outcome>(_sizes_load(serial, chapter_index, generation), llam(_) =>
    case+ _load_standing(generation) of
    | LoadLatest() => _chapter_render(serial, chapter_index, generation)
    | LoadInPage() => $P.ret<load_outcome>(ChapterSuperseded())
    | LoadOvertaken() => $P.ret<load_outcome>(ChapterSuperseded()))

(* The parts of book serial its chapters are shown with: its spine, contents and fonts. SpineNotBuilt also when another book was
   opened while the spine was measured: what the contents and the fonts are then found from is that book's *)
fn _book_parts (serial: int): $P.promise(spine_built, $P.Chained) =
  $P.and_then<spine_built><spine_built>(_spine_build(serial), llam(built) =>
    case+ built of
    | SpineNotBuilt() => $P.ret<spine_built>(SpineNotBuilt())
    | SpineBuilt() =>
      if serial <> book_serial() then $P.ret<spine_built>(SpineNotBuilt())
      else $P.and_then<int><spine_built>(toc_build(serial), llam(_) => let
        val () = _lists_again()
      in $P.and_then<int><spine_built>(_font_load(serial), llam(_) => $P.ret<spine_built>(SpineBuilt())) end))

(* A load begins: those before it are superseded. Its generation *)
fn _load_begin (): int = let
  val () = !_load_generation := !_load_generation + 1
in !_load_generation end

(* Loads chapter chapter_index: first the book's chapters, from its OPF,
   when they are not found yet *)
(* The chapter (from 1) the last load asked for: the one a failed load
   names in the banner *)
val _chapter_asked = ref<int>(0)

#pub fn reader_chapter_asked (): int

implement reader_chapter_asked () = !_chapter_asked

(* Loads chapter chapter_index and renders it (_load_chapter) *)
fn _chapter_load {chapter_index:nat} (chapter_index: int chapter_index): $P.promise(load_outcome, $P.Chained) = let
  val () = !_chapter_asked := chapter_index + 1
  val serial = book_serial()
  val generation = _load_begin()
in
  case+ book_chapter_get(serial, chapter_index) of
  | ~ChaptersUnknown() =>
    $P.and_then<spine_built><load_outcome>(_book_parts(serial), llam(built) =>
      case+ built of
      | SpineNotBuilt() => $P.ret<load_outcome>(SpineNotRead())
      | SpineBuilt() =>
        (case+ _load_standing(generation) of
         | LoadLatest() => _chapter_open(serial, chapter_index, generation)
         | LoadInPage() => $P.ret<load_outcome>(ChapterSuperseded())
         | LoadOvertaken() => $P.ret<load_outcome>(ChapterSuperseded())))
  | ~ChapterNone(_) => _chapter_open(serial, chapter_index, generation)
  | ~ChapterGot(_, _, _, _, _, _, _, _, _) => _chapter_open(serial, chapter_index, generation)
end

(* own: a place of the book in hand, whose chapter it is *)
fn _load_chapter {chapter_index:nat} (own: own_place, chapter_index: int chapter_index): $P.promise(load_outcome, $P.Chained) = let
  (* the chapter shown, laid out with the inputs a load would lay it out with: shown as it is, a load begun since its own
     superseded (keyword: layout-held, quire#1326). Slices of it still to come go on (keyword: render-slice, quire#1534) *)
  val loading = (if (if _fragment_asked() then false else _held_now(chapter_index + 1)) then let
      val () = !_chapter_asked := chapter_index + 1
      val () = (if !_load_generation = !_shown_generation then () else let val _ = _load_begin() in end)
    in $P.ret<load_outcome>(ChapterShown()) end
    else _chapter_load(chapter_index)): $P.promise(load_outcome, $P.Chained)
  val generation = !_load_generation
in
  (* the one end of every load, whether it rendered, kept the page shown or failed: the page then shown gets the page beside it that the
     loads it took the place of were to bring (keyword: spread-in-place, quire#1545) *)
  $P.and_then<load_outcome><load_outcome>(loading, llam(outcome) => let
    val () = (case+ _load_standing(generation) of
      | LoadLatest() => _facing_owed_load()
      | LoadInPage() => ()
      | LoadOvertaken() => ())
  in $P.ret<load_outcome>(_load_ended(generation, outcome)) end)
end

(* Shows the page of the chapter just loaded that target names: the
   page content node anchor is on (anchor >= 0), else page page (the last
   when page is -1 or past the chapter's end) *)
fn _show_target (page: Int, anchor: Int): void =
  case+ reading_get() of
  | @(current, page_count, chapter, chapter_count) =>
    (* scrolled, the screen page when the node starts on it (the place
       a reader paged to, kept as it was: #302), else the node itself at
       the top of the screen *)
    if anchor >= 0 then (if _scrolled() then let
        val @(offset, bottom) = _node_down_by(anchor, current)
        val step = _step()
        val height = g1ofg0(!_page_height)
        (* the screen's top only when the node is the first drawn one to start
           at or below it: a node the reader scrolled to, partway down a
           screen, is shown at the top, not under the screen's first (#485) *)
        val inside = (page >= 0 && page * step <= offset && offset < page * step + height): bool
        val anchor_nat = (if anchor > 0 then anchor else 0): [n:nat] int n
        val before = (if inside then _last_drawn_before(anchor_nat, SEARCH_REACH) else ~1): Int
        val before_offset = (if before >= 0 then (let val @(above, _) = _node_down_by(before, current) in above end) else ~1): Int
        val first_below = (inside && (before < 0 || before_offset < page * step)): bool
        val top = (if first_below then page * step else offset): Int
      in
        if offset < 0 then _show_page(current, page_count, chapter, chapter_count)
        else _show_page_down(_screen_at(top, bottom, page_count), page_count, chapter, chapter_count, (if top < bottom then top else bottom))
      end
      else (case+ _page_of_node(anchor, page_count, current) of
        | ~NodeOnPage(anchor_page) => _show_page(anchor_page, page_count, chapter, chapter_count)
        | ~NodeOnNone() => _show_page(current, page_count, chapter, chapter_count)))
    else if page < 0 then _show_page(page_count - 1, page_count, chapter, chapter_count)
    else if page >= page_count then _show_page(page_count - 1, page_count, chapter, chapter_count)
    else _show_page(page, page_count, chapter, chapter_count)

(* Shows the page of the chapter laid out anew that target names, as
   _show_target does, and keeps the place by its node from then on *)
fn _show_kept (page: Int, anchor: Int): void = let
  val () = _show_target(page, anchor)
in !_anchor_kept := anchor end

(* ============================================================
   Settling: a chapter's layout can still change after its page is
   shown (a font arriving, an image loading), and with it the page its
   place is on. For a while after, the pages are counted again, and when
   they changed the place is found again: by the node it is kept by
   (_anchor_kept), until the reader moves
   ============================================================ *)

val _settle_generation = ref<int>(0)

(* What keeps the reader's place on page page of total when the chapter
   is laid out again, as _show_target takes it (a page, a node): the
   node the place is kept by, while it is; scrolled, the
   chapter's end for a reader on its last screen past the first (the
   browser stops that screen short of a whole step, so the node at its
   top starts on the screen before); else the node at the page's top.
   counted: total is of the whole chapter, so its last page is the chapter's
   end and not the last so far (keyword: render-slice, quire#1604) *)
fn _place_kept (page: Int, total: Int, counted: bool): @(Int, Int) =
  if !_anchor_kept >= 0 then @(page, !_anchor_kept)
  else if counted && _scrolled() && page > 0 && page >= total - 1 then @(~1, ~1)
  else @(page, !_anchor_last)

(* Opening, laid out as when the place was kept, the page alone is shown, as
   it was kept; scrolled, the node the place is kept by too, since a hand
   scroll within the screenful is where that node is, and the page alone
   would be the screenful's start (#784, reader.md "opens at the screenful") *)
fn _opening_anchor (): Int = if _scrolled() then !_anchor_kept else ~1

(* How many pages the chapter has now, as it is laid out *)
fn _pages_now (): Int = let
  val () = _measure_literal("page")
  val page_width = $DR.get_measure_w()
in if page_width > 0 then _count_pages() else ~1 end

(* Every quarter second, so many more times, while no other chapter has been
   shown since (generation) *)
(* Whether a book is opening at its place, and count pages are as many
   as that place was kept on (the pages of the slices so far are not the chapter's) *)
fn _opening_pages (count: Int): bool =
  if !_dating then false else if !_count_pending then false else if count <= 0 then false else count = !_dated_pages

(* The chapter counted again and its place shown again; whole: it just came whole into the page, so it is counted whole (keyword: pieces-held) *)
fn _recount_as (whole: bool): void =
  (case+ reading_get() of
        | @(page, page_count, _, _) => let
            val count_now = _pages_now()
            val anchor = !_anchor_kept
            (* the node the reader was taken to, if it is no longer on
               the page shown *)
            val moved = (if anchor < 0 then false else if page >= page_count then false
              else (case+ _page_of_node(anchor, page_count, page) of ~NodeOnPage(node_page) => node_page <> page | ~NodeOnNone() => false)): bool
          in
            if count_now <= 0 then ()
            (* opening, laid out as when the place was kept (its face
               come in): that very page *)
            (* settle: showing the page clears the node kept, so it is kept again for the next count *)
            else if count_now <> page_count && _opening_pages(count_now) then let
              val () = _measure_pagination()
            in _show_kept(!_dated_page, _opening_anchor()) end
            else if count_now <> page_count then let
              (* the pages counted before: the slices so far when the rest is still to come, or came just now *)
              val counted = (if whole then false else ~(_part_only())): bool
              val @(target_page, target_anchor) = _place_kept(page, page_count, counted)
              val () = _measure_pagination()
            in _show_kept(target_page, target_anchor) end
            (* the measure names the first page, so the page is shown again whether or not it is kept by a node *)
            else if whole then let
              val () = _measure_pagination()
            in _show_kept(page, anchor) end
            else if moved then _show_kept(page, anchor)
            else ()
          end)

fn _recount_once (): void = _recount_as(false)

(* ============================================================
   The slices after the first (keyword: render-slice, quire#1422)
   ============================================================ *)

(* The search hit marked on the page: from offset of node to end_offset of end_node (none when end_node < 0) *)
fn _mark_hit (node: Int, offset: Int, end_node: Int, end_offset: Int): void =
  if end_node >= 0 then (if node >= 0 then let
    val () = $BDOM.clear_marks(2)
    val @(start_id, start_id_len) = nid_pad3("c", node)
    val @(end_id, end_id_len) = nid_pad3("c", end_node)
    val @(start_frozen, start_bytes) = $A.freeze<byte>(start_id)
    val @(end_frozen, end_bytes) = $A.freeze<byte>(end_id)
    val () = $BDOM.mark_range(2, start_bytes, start_id_len, offset, end_bytes, end_id_len, end_offset)
    val () = release_bytes(end_frozen, end_bytes)
  in release_bytes(start_frozen, start_bytes) end
  else ())
  else ()

(* The chapter is all in the page, none of it held back: its marks, its count and the place are made of all of it (keyword: render-slice) *)
fn _chapter_whole (): void = let
  val () = !_count_pending := false
  val () = annot_chapter_shown(!_content_count)
  val () = annot_marks()
  val () = _recount_as(true)
  (* the chapter is whole: the copy kept for turns is made of it, whether or not the count changed (a turn's copy of
     the chapter so far is stale; keyword: render-slice, quire#1503) *)
  val () = _copy_stale()
  (* the count is whole now: the indicator says it, whether or not the count changed *)
  (* scrolled, the node the place is kept by is shown again: the page alone is the screenful's start, and a hand scroll within
     the screenful is where that node is (keyword: render-slice, quire#1443) *)
  val () = (case+ reading_get() of @(page, _, _, _) =>
    if !_anchor_kept >= 0 then _show_kept(page, !_anchor_kept) else _show_target(page, ~1))
  val () = (if !_mark_node >= 0 then let
      val node = !_mark_node
      val () = !_mark_node := ~1
    in _mark_hit(node, !_mark_offset, !_mark_end_node, !_mark_end_offset) end
    else ())
  val () = (if !_part_wanted >= 0 then let
      val thousandth = !_part_wanted
      val () = !_part_wanted := ~1
    in (case+ reading_get() of
      (* a book opening, laid out as when its place was kept: that very page, as _recount_as has it (keyword: relayout-sliced) *)
      | @(_, page_count, _, _) => if _opening_pages(page_count) then _show_kept(!_dated_page, _opening_anchor())
        else _show_target(thousandth * page_count / 1000, ~1)) end
    else ())
in () end

(* What a layout anew left to be shown after the place, with no slice of a render to come (keyword: pieces-held) *)
fn _rest_show (): void =
  if ~(!_count_pending) then ()
  else let
    val () = (if content_held_from() < 0 then () else _held_show())
  in _chapter_whole() end

(* One slice of the chapter rendered in slices: answers 1 when more are to come, 0 when the chapter is all in the page (or there is none). What is
   pending is always of the chapter in the page, whatever loads began since (_chapter_leave) *)
fn _slice_run (): int = let
  val pending = _render_pending_take()
in
  case+ pending of
  | ~NoRenderPending() => let val () = _rest_show() in 0 end
  | ~RenderPending(taken, own | owner, frozen, cells, bytes, size, nodes, as_book, file_size, name_offset, dir_len, chapter_index) => let
    val serial = !_slice_serial
    val generation = !_shown_generation
      (* the pieces held back are shown first, in a slice of their own; the body children follow (keyword: pieces-held) *)
      val held = content_held_from()
      val walked = (held < 0): bool
      val () = (if held < 0 then let
          val _ = outside_sink_reopen()
          val doc = $D.open_document($A.text_lit("bats-root"), 9)
          (* the fragment asked for, if any, is a jump's to another chapter: one in this chapter renders it whole (_goto_fragment) *)
          val no_fragment = FragmentNone()
          val () = !_slice_budget := _slice_nodes()
          val found = _render_nodes(taken, own | doc, bytes, cells, size, as_book, ~1, nodes, images_nil(), no_fragment, WalkOutside())
          val () = _fragment_free(no_fragment)
          val () = $D.destroy(doc)
        in _load_images(serial, file_size, name_offset, dir_len, bytes, size, found, generation, chapter_index) end
        else _held_show())
    in
      if (_slice_stopped() || content_held_from() >= 0) then let
        val () = (if walked then outside_sink_close() else ())
      in
        _render_pending_put(RenderPending(taken, own | owner, frozen, cells, bytes, size, nodes, as_book, file_size, name_offset, dir_len, chapter_index));
        1
      end
      else let
        val () = publisher_sizes_end()
        val () = !_render_into := IntoPage()
        (* the container is the sink again only in a slice that walked: after a piece shown, it is held already (keyword: pieces-held) *)
        val () = (if walked then outside_sink_close() else ())
        val () = $X.free_nodes(nodes)
        val () = _overlay_finish(chapter_index, generation)
        val () = $A.cborrow_view_drop(frozen, bytes)
        val () = $A.cborrow_drop(frozen, cells)
        val () = text_give_back(owner, $A.barr_thaw(frozen))
        val () = !_slice_resuming := false
        (* a walk of another chapter (a facing box) counts every node: no budget is left over (keyword: render-slice) *)
        val () = !_slice_budget := ~1
      in let val () = _chapter_whole() in 0 end end
  end
end

(* Slices, one after another with no task between them, until the chapter in the page holds the node (content node number) *)
fun _slice_to_node {fuel:nat} .<fuel>. (fuel: int fuel, node: Int): void =
  if fuel <= 0 then ()
  else if !_count_pending && (!_content_count <= node || (content_held_from() >= 0 && content_held_from() <= node)) then (if _slice_run() > 0 then _slice_to_node(fuel - 1, node) else ())
  else ()

(* The same until the page is laid out, from the first slice, to a page (from 0) *)
fun _slice_to_page {fuel:nat} .<fuel>. (fuel: int fuel, page: Int): void =
  if fuel <= 0 then ()
  else if !_count_pending && _pages_now() <= page then (if _slice_run() > 0 then _slice_to_page(fuel - 1, page) else ())
  else ()

(* A jump's target is in the page before it is shown: its node or its page; the chapter's end (page < 0) is shown as far as it is made
   (_end_so_far). The rest of the chapter follows in slices after it (keyword: render-slice, quire#1604) *)
fn _slice_to_target (page: Int, anchor: Int): void =
  if !_count_pending then let
    val () = (if anchor >= 0 then _slice_to_node(100000000, anchor)
      else if page < 0 then ()
      else _slice_to_page(100000000, page))
  in _measure_pagination() end
  else ()

(* The pages of the slices so far, counted with the reader's place as it is: what comes after it moves none of the pages before (keyword: render-slice) *)
fn _count_so_far (): void = case+ reading_get() of
  | @(page, page_count, chapter, chapter_count) => let
      val counted = _pages_now()
    in
      if counted > page_count then let
        val () = reading_set(@(page, counted, chapter, chapter_count))
        (* the place last dated is on the same page of them, so the move being made is still told from it (_record_position) *)
        val () = (if !_dated_pages = page_count then !_dated_pages := counted else ())
      (* a turn's copy is of the slices before *)
      in _copy_stale() end
      else ()
    end

(* A move on to a page past those counted so far: the slices up to that page are made and counted, the rest follows (keyword: render-slice, quire#1604) *)
fn _pages_reach (page: Int): void =
  if ~(!_count_pending) then ()
  else case+ reading_get() of
  | @(_, page_count, _, _) =>
    if page < page_count then ()
    else let
      val () = _slice_to_page(100000000, page)
    in if !_count_pending then _count_so_far() else () end

(* The chapter's end (an End, a turn back into the chapter) while slices are still to come: the last page so far now, and the chapter's last once
   it is whole, as a scrub to its end (_part_wanted; keyword: render-slice, quire#1604) *)
fn _end_so_far (): void = let
  val () = _count_so_far()
  val () = _show_target(~1, ~1)
  (* scrolled, the browser stops the last screen short of its step: that is no scroll of the reader's, which would cancel the End *)
  val () = (if _scrolled() then (case+ reading_get() of @(page, _, _, _) => !_scroll_set := _scroll_top(page)) else ())
in !_part_wanted := PART_END end

(* The wait for a frame before the pieces held back are shown: the last one asked for is the one that goes on *)
val _frame_asked = ref<int>(0)
#define FRAME_LATE_MS 250

(* The slices after the first, each in a task of its own: the browser paints and answers input between them. The pieces held back are one
   long layout, so they wait for the frame that shows the place, or FRAME_LATE_MS where none comes (a hidden page) (keyword: pieces-held). They are the
   slices of the chapter load generation put in the page: once another takes it, its own follow its own first page *)
fun _slice_tick {fuel:nat} .<fuel, 1>. (fuel: int fuel, generation: int): void =
  if content_held_from() < 0 then _slice_step(fuel, generation)
  else let
    val number = !_frame_asked + 1
    val () = !_frame_asked := number
    val () = $P.finish<Int>($TM.animation_frame(), llam(_) => if !_frame_asked = number then let val () = !_frame_asked := number + 1 in _slice_step(fuel, generation) end else ())
  in $P.finish<Int>($P.vow($TM.timer_set(FRAME_LATE_MS)), llam(_) => if !_frame_asked = number then let val () = !_frame_asked := number + 1 in _slice_step(fuel, generation) end else ()) end

and _slice_step {fuel:nat} .<fuel, 0>. (fuel: int fuel, generation: int): void =
  if fuel <= 0 then ()
  else $P.finish<Int>($P.and_then<Int><Int>($P.vow($TM.timer_set(0)), llam(_) => $P.ret<Int>(if generation <> !_shown_generation then 0 else if _slice_run() > 0 then 1 else 0)),
    llam(more) => if more > 0 then _slice_tick(fuel - 1, generation) else ())

(* The first slice is in the page and shown: the others follow *)
fn _slice_kick (): void = if !_count_pending then _slice_tick(100000000, !_shown_generation) else ()

(* What the reader asked for while a jump's chapter was still loading (keyword: reader-moved, quire#1318): the jump lands
   on it, in the layout the load made, not on the page it was going to. The page of a Home or an End (_jump_wish, -1
   when none) and the pages on or back since (_jump_delta), made by _reader_moved, the one place every move of the page
   goes through *)
val _jump_open = ref<bool>(false)
val _jump_token = ref<int>(0)
(* The jumps begun and not ended, and the token of the last that landed, which every earlier jump ended with (keyword: jump-handed-back,
   quire#1570): a jump that ends without landing leaves the jump under way open for the earlier ones still waiting *)
val _jump_pending = ref<int>(0)
val _jump_floor = ref<int>(0)
val _jump_wish = ref<Int>(~1)
val _jump_delta = ref<Int>(0)

(* Where a jump goes, whatever began it: a chapter (from 0; -1 for nowhere), and in it a page (the last when -1), a content node (when >= 0), a
   thousandth of it (part, PART_END its end, when >= 0) or the fragment asked for (_fragment). That of the jump under way is kept with what the
   reader asked for since, so that a chapter made again by a setting meanwhile goes on to the same place (_goto_again; keyword: landing, quire#1604) *)
typedef jump_goal = @{ chapter = Int, page = Int, anchor = Int, part = Int, fragment = bool }

fn _goal_nowhere (): jump_goal = @{ chapter = ~1, page = 0, anchor = ~1, part = ~1, fragment = false }

val _jump_goal = ref<jump_goal>(_goal_nowhere())
(* The goal of the jump before, which a later one that ends without landing hands the jump under way back to (keyword: jump-handed-back) *)
val _jump_goal_before = ref<jump_goal>(_goal_nowhere())

(* The goal of the jump under way; nowhere when there is none, or the book it was made in has been left (_page_left) *)
fn _goal_going (): jump_goal = if !_jump_open then !_jump_goal else _goal_nowhere()

fun _settle {times:nat} .<times>. (generation: int, times: int times): void =
  if times <= 0 then (if generation <> !_settle_generation then ()
    else let
      val () = !_settling := false
    in _record_position() end)
  else $P.finish<Int>($P.vow($TM.timer_set(250)), llam(_) =>
    if generation <> !_settle_generation then ()
    else let
      (* a jump under way counts the chapter as it lands (keyword: relayout-sliced) *)
      val () = (if !_jump_open then () else _recount_once())
    in _settle(generation, times - 1) end)

(* Starts settling the page just shown, which anchor (when >= 0) is on *)
fn _settle_start (anchor: Int): void = let
  val () = _slice_kick()
  val () = !_anchor_kept := anchor
  val () = !_settle_generation := !_settle_generation + 1
  val () = !_settling := true
in _settle(!_settle_generation, 12) end

(* A jump to goal begins: its token, which only the latest jump's landing holds; the fragment an earlier one was to find is not looked for,
   unless it is this one's. A render it makes is in slices unless it looks for a fragment; each jump says so, so that what an earlier one said,
   whose chapter was held and not rendered, is not this one's (keyword: render-slice). wish, delta: what the reader asked for already *)
fn _jump_begin (goal: jump_goal, wish: Int, delta: Int): int = let
  val () = (if goal.fragment then () else _fragment_put(FragmentNone()))
  val () = !_slice_wanted := ~(goal.fragment)
  val () = !_jump_token := !_jump_token + 1
  val () = !_jump_goal_before := _goal_going()
  val () = !_jump_goal := goal
  val () = !_jump_open := true
  val () = !_jump_pending := !_jump_pending + 1
  val () = !_jump_wish := wish
  val () = !_jump_delta := delta
in !_jump_token end

(* Who waits for the jump under way to land (reader_jump_landed) *)
datavtype landing_waiters(count:int) =
  | {rest:nat} LandingWaiter(rest + 1) of ($P.resolver(int), landing_waiters(rest))
  | LandingNoWaiter(0) of ()

vtypedef landing_waiting = [count:nat] landing_waiters(count)

val _landing = ref<landing_waiting>(LandingNoWaiter())

fun _landing_tell {count:nat} .<count>. (waiting: landing_waiters(count)): void =
  case+ waiting of
  | ~LandingWaiter(waiter, rest) => let
      val () = $P.resolve<int>(waiter, 0)
    in _landing_tell(rest) end
  | ~LandingNoWaiter() => ()

fn _landing_take (): landing_waiting = let
  var cell: landing_waiting = LandingNoWaiter()
  val () = ref_exch_elt<landing_waiting>(_landing, cell)
in cell end

fn _landing_put (waiting: landing_waiting): void = let
  var cell: landing_waiting = waiting
  val () = ref_exch_elt<landing_waiting>(_landing, cell)
in _landing_tell(cell) end

(* The jump with this token ends, landing (landed: its chapter is the page's) or not: what the reader asked for (the page, -1 when
   none; the pages on or back). The one place a jump ends (keyword: jump-handed-back, quire#1570): a jump that lands ends every
   earlier one with it; one that does not (it failed, or a later jump took its place) hands the jump under way back to the earlier
   jumps still waiting, which the reader's moves since are for, and the last of them to end takes them and ends it *)
fn _jump_land (token: int, landed: bool): @(Int, Int) =
  if token <= !_jump_floor then @(~1, 0)
  else let
    val pending = !_jump_pending - 1
    val current = (token = !_jump_token): bool
    val ends = (if landed && current then true else pending <= 0): bool
    val () = !_jump_pending := (if ends then 0 else pending)
  in
    if ends then let
      val wish = !_jump_wish
      val delta = !_jump_delta
      val () = (if landed then (!_jump_floor := (if current then token else !_jump_token)) else ())
      val () = !_jump_open := false
      val () = !_jump_goal := _goal_nowhere()
      val () = !_jump_wish := ~1
      val () = !_jump_delta := 0
      val () = _landing_tell(_landing_take())
    in (if landed then @(wish, delta) else @(~1, 0)) end
    else let
      val () = (if landed then () else if current then !_jump_goal := !_jump_goal_before else ())
    in @(~1, 0) end
  end

(* A move of the reader's while a jump is under way is for the jump's landing: Home and End (page >= 0) name the page,
   on and back (page = -1) are by pages from it *)
fn _jump_note (page: Int, delta: Int): void =
  if !_jump_open then let
    val () = (if page >= 0 then let val () = !_jump_wish := page in !_jump_delta := 0 end else ())
  in !_jump_delta := !_jump_delta + delta end
  else ()

(* The page a jump lands on, and the node it shows: the page of a Home or an End the reader asked for in the meantime
   (and no node), else the jump's own target (page, anchor) *)
fn _land_page (wish: Int, page: Int): Int = if wish >= 0 then wish else page
fn _land_anchor (wish: Int, anchor: Int): Int = if wish >= 0 then ~1 else anchor

(* The node the jump then keeps its place by: none once the reader moved (the page shown is the new place) *)
fn _settle_anchor (wish: Int, delta: Int, anchor: Int): Int = if wish >= 0 || delta <> 0 then ~1 else anchor

(* The pages on or back the reader asked for, from the page the landing showed (clamped to the chapter's) *)
fn _land_delta (delta: Int): void =
  if delta = 0 then ()
  else case+ reading_get() of
  | @(page, page_count, chapter, chapter_count) => let
      val want = (page + delta): Int
    in
      if want < 0 then _show_page(0, page_count, chapter, chapter_count)
      else if want >= page_count then _show_page(page_count - 1, page_count, chapter, chapter_count)
      else _show_page(want, page_count, chapter, chapter_count)
    end

(* Shows the place a jump goes to in the chapter it loaded: the one rule for where a chapter loaded or made again lands (keyword: landing,
   quire#1604). wish, delta: what the reader asked for while it loaded. The end (an End, a turn back into the chapter) and a thousandth of a
   chapter whose slices are still to come are landed on when it is whole (_part_wanted): until then the end is the last page so far, a thousandth
   the first page; a move back or on in the meantime is from there, and cancels it, as one made after it is shown does (a move on from
   the end is past it) *)
fn _land (page: Int, anchor: Int, thousandth: Int, fragment: bool, relaid: bool, wish: Int, delta: Int): void = let
  val anchor = (if fragment then !_fragment_node else anchor): Int
  (* the place of this jump is the one gone to, in a chapter an earlier one still had a hit to mark or a place to go to in *)
  val () = !_mark_node := ~1
  val () = !_part_wanted := ~1
  (* the node an opening place is kept by, read before the page is shown: showing it clears that node (keyword: relayout-sliced, quire#1486) *)
  val kept = _opening_anchor()
  (* settling from the first page shown, which records its position *)
  val () = !_settling := true
  val part = (if wish > 0 then PART_END else if wish = 0 then ~1 else if thousandth >= 0 then thousandth
    else if page < 0 && anchor < 0 then PART_END else ~1): Int
  val () = (if part >= 0 && !_count_pending then let
      val () = (if part >= PART_END then _end_so_far() else !_part_wanted := part)
    in
      if delta < 0 || (delta > 0 && part < PART_END) then let
        val () = !_part_wanted := ~1
      in _land_delta(delta) end
      else ()
    end
    else let
      (* the end is past the last page, which _show_target stops at *)
      val page = (if part >= 0 then (case+ reading_get() of @(_, page_count, _, _) => part * page_count / 1000) else _land_page(wish, page)): Int
      val anchor = (if part >= 0 then ~1 else _land_anchor(wish, anchor)): Int
      (* the page a pages-on move lands on is laid out too *)
      val () = _slice_to_target((if delta > 0 && page >= 0 then page + delta else page), anchor)
      val () = _show_target(page, anchor)
    in _land_delta(delta) end)
  (* a chapter laid out anew whose count is whole already: opening, the page the place was kept on, as the whole layout does
     (keyword: relayout-sliced); else the last slice's count does it (_recount_once) *)
  val opening = (if relaid && thousandth < 0 && wish < 0 && delta = 0 && ~(!_count_pending) then
    (case+ reading_get() of @(_, page_count, _, _) => _opening_pages(page_count)) else false): bool
  val () = (if opening then _show_kept(!_dated_page, kept) else ())
in _settle_start(if opening then kept else _settle_anchor(wish, delta, anchor)) end

(* Goes to goal: loads its chapter and lands there (_land); the promise resolves with how the load went. The one way a chapter is
   loaded for the page (keyword: landing). wish, delta: what the reader asked for already. relaid: the chapter is made again by a layout *)
fn _jump_go (own: own_place, goal: jump_goal, relaid: bool, wish: Int, delta: Int): $P.promise(load_outcome, $P.Chained) = let
  val chapter = goal.chapter
  val chapter = (if chapter >= 0 then chapter else 0): [chapter:nat] int chapter
  val page = goal.page
  val anchor = goal.anchor
  val thousandth = goal.part
  val fragment = goal.fragment
  val token = _jump_begin(goal, wish, delta)
  val loading = _load_chapter(own, chapter)
  val generation = !_load_generation
in
  $P.and_then<load_outcome><load_outcome>(loading, llam(result) => let
    val lands = _load_lands(generation, result)
    (* a later jump's fragment is its own *)
    val () = (if token = !_jump_token then _fragment_put(FragmentNone()) else ())
    val @(wish, delta) = _jump_land(token, lands)
    val () = (if lands then _land(page, anchor, thousandth, fragment, relaid, wish, delta)
      (* the chapter stays: what was held back of it for the layout anew is shown (keyword: pieces-held) *)
      else if relaid then _slice_kick()
      else ())
  in $P.ret<load_outcome>(result) end)
end

(* Loads a chapter (from 0) and shows its page, or the page of content node anchor (see _show_target) *)
fn _goto (own: own_place, chapter: Int, page: Int, anchor: Int): $P.promise(load_outcome, $P.Chained) =
  _jump_go(own, @{ chapter = (if chapter >= 0 then chapter else 0), page = page, anchor = anchor, part = ~1, fragment = false }, false, ~1, 0)

(* The chapter made again by a setting, which is no move of the reader's: it goes where the reader was going. A jump under way is made again, to
   its goal and with what was asked for since; a chapter still being made that is to be landed on at its end or a thousandth of it is, once it is
   whole; else the reader stays at the page, or the node, given (keyword: landing, quire#1604) *)
fn _goto_again (own: own_place, page: Int, anchor: Int, relaid: bool): $P.promise(load_outcome, $P.Chained) = let
  val goal = _goal_going()
in
  if goal.chapter >= 0 then let
    (* the fragment of a jump handed back to is not looked for any more: its chapter is in the page, and its node known *)
    val goal = (if goal.fragment then (if _fragment_asked() then goal
        else @{ chapter = goal.chapter, page = 0, anchor = !_fragment_node, part = ~1, fragment = false })
      else goal): jump_goal
  in _jump_go(own, goal, relaid, !_jump_wish, !_jump_delta) end
  else case+ reading_get() of
  | @(_, _, chapter, _) =>
    if !_count_pending && !_part_wanted >= 0 then
      _jump_go(own, @{ chapter = chapter - 1, page = 0, anchor = ~1, part = !_part_wanted, fragment = false }, relaid, ~1, 0)
    else _jump_go(own, @{ chapter = chapter - 1, page = page, anchor = anchor, part = ~1, fragment = false }, relaid, ~1, 0)
end

(* Loads a chapter and shows the page of its element whose id is
   fragment[0, fragment_len) (the first page when there is none); frees fragment *)
fn _goto_fragment {l:agz}{n:pos}{fragment_len:nat | fragment_len < n} (own: own_place, chapter: Int, fragment: $A.arr(byte, l, n), fragment_len: int fragment_len): $P.promise(load_outcome, $P.Chained) =
  if fragment_len <= 0 then let
    val () = $A.free<byte>(fragment)
  in _goto(own, chapter, 0, ~1) end
  else let
    val () = _fragment_put(FragmentSome(fragment, fragment_len))
  in _jump_go(own, @{ chapter = (if chapter >= 0 then chapter else 0), page = 0, anchor = ~1, part = ~1, fragment = true }, false, ~1, 0) end

(* The chapter asked for could not be shown: the reader stays on the page
   it was on, shown again (a drag may have moved it), never a blank one,
   and the banner says why *)
fn _jump_failed (): void = let
  val () = (case+ reading_get() of
    | @(page, page_count, chapter, chapter_count) =>
      if chapter > 0 then _show_page(page, page_count, chapter, chapter_count) else ())
in notice_say_part(!_chapter_asked) end

(* What a jump's outcome says to the reader: nothing of one that a later
   jump took the place of, which ends as that one does (keyword:
   load-superseded, quire#1538) *)
fn _jump_said (outcome: load_outcome): void =
  case+ outcome of
  | ChapterShown() => ()
  | ChapterSuperseded() => ()
  | SpineNotRead() => _jump_failed()
  | NoSuchChapter() => _jump_failed()
  | NoRoomForChapter() => _jump_failed()
  | ChapterNotRead() => _jump_failed()

(* Ends a jump (or a turn into another chapter) *)
fn _jump_checked (jumping: $P.promise(load_outcome, $P.Chained)): void = let
  (* a jump is no turn: one under way ends where it was going *)
  val () = _turn_settle()
in
  $P.finish<load_outcome>(jumping, llam(result) => _jump_said(result))
end

(* A turn (number) into another chapter, as _jump_checked ends a jump:
   once the chapter's page is shown, the page being left slides off it;
   when it is not shown, the sheet goes *)
fn _turn_jump (number: int, jumping: $P.promise(load_outcome, $P.Chained)): void =
  $P.finish<load_outcome>(jumping, llam(result) =>
    if load_shown(result) then _turn_go(number)
    else let
      val () = _turn_lift(number)
    in _jump_said(result) end)

(* The positions jumped away from (a contents entry, a link, a search
   result), the latest first: the back button returns to them *)
datavtype pstack(int) =
  | ps_nil(0) of ()
  | {count:nat} ps_cons(count + 1) of (Int, Int, Int, pstack(count))

fun ps_free {count:nat} .<count>. (positions: pstack(count)): void =
  case+ positions of
  | ~ps_nil() => ()
  | ~ps_cons(_, _, _, rest) => ps_free(rest)

(* The first kept of positions *)
fun ps_keep {count:nat}{kept:nat} .<count>. (positions: pstack(count), kept: int kept): [kept_count:nat] pstack(kept_count) =
  case+ positions of
  | ~ps_nil() => ps_nil()
  | ~ps_cons(chapter, page, anchor, rest) =>
    if kept <= 0 then let val () = ps_free(rest) in ps_nil() end
    else ps_cons(chapter, page, anchor, ps_keep(rest, kept - 1))

(* How long the back button stays after a jump, in milliseconds *)
#define BACK_SHOWN 10000

(* TIMED(timeout): the timeout of that number is armed, which will run the
   action _timed_arm was given, with the number. Its constructor is local
   to _timed_arm, so nothing else can make one *)
local
dataprop TIMED_(int) = {timeout:int} TimedArmed(timeout) of ()
in
stadef TIMED = TIMED_

fn _timed_arm {timeout:int} (timeout: int timeout, done: (Int) -<lincloptr1> void): (TIMED(timeout) | void) = let
  val () = $P.finish<Int>($P.and_then<Int><Int>($P.vow($TM.timer_set(BACK_SHOWN)), llam(_) => $P.ret<Int>(timeout)), done)
in (TimedArmed() | ()) end
end

(* The back button, in the type of what holds it: hidden, and then no
   position is kept; or shown, with at least one position and the proof
   that the timeout of the number it holds is armed. So the button is
   never shown without a pending timeout that takes it away *)
datavtype ps_cell =
  | PsHidden of ()
  (* the button gone (its 10 s are over, a page was turned, the bars came
     up), the positions kept: Contents offers the way back (#384). Never
     made of no position, and the timeout moves PsShown here, not to
     PsHidden *)
  | {count:pos} PsKept of (pstack(count))
  | {count:pos}{timeout:int} PsShown of (TIMED(timeout) | int timeout, pstack(count))

val _ps = ref<ps_cell>(PsHidden())

(* The number of the last timeout armed *)
val _ps_timed = ref<Int>(0)

fn _ps_free (cell: ps_cell): void =
  case+ cell of
  | ~PsHidden() => ()
  | ~PsKept(positions) => ps_free(positions)
  | ~PsShown(_ | _, positions) => ps_free(positions)

fn _ps_take (): ps_cell = let
  var cell: ps_cell = PsHidden()
  val () = ref_exch_elt<ps_cell>(_ps, cell)
in cell end

(* Keeps the cell, and shows the button or hides it as the cell says: the only place
   that shows or hides it *)
fn _ps_put (cell: ps_cell): void = let
  val shown = (case+ cell of PsHidden() => false | PsKept(_) => false | PsShown(_ | _, _) => true): bool
  var old: ps_cell = cell
  val () = ref_exch_elt<ps_cell>(_ps, old)
  val () = _ps_free(old)
in ui_show("jump-back", shown) end

(* A timeout has run: the button goes, when it is still the one timeout
   that was armed for, and the positions it offered are kept for Contents *)
fn _back_timeout (timeout: Int): void = let
  val cell = _ps_take()
in
  case+ cell of
  | ~PsHidden() => _ps_put(PsHidden())
  | ~PsKept(positions) => _ps_put(PsKept(positions))
  | ~PsShown(armed_proof | armed, positions) =>
    if armed = timeout then _ps_put(PsKept(positions))
    else _ps_put(PsShown(armed_proof | armed, positions))
end

(* Arms a new timeout for the button, which takes it away *)
fn _back_arm (): [timeout:int] (TIMED(timeout) | int timeout) = let
  val timeout = !_ps_timed + 1
  val () = !_ps_timed := timeout
  val (armed | ()) = _timed_arm(timeout, llam(fired) => _back_timeout(fired))
in (armed | timeout) end

(* Shows the button offering the positions, with a new timeout *)
fn _back_offer {count:pos} (positions: pstack(count)): void = let
  val (armed | timeout) = _back_arm()
in _ps_put(PsShown(armed | timeout, positions)) end

(* fixture: remembers-where-the-reader-is-before *)
(* Remembers where the reader is, before a jump; not the place of the book before the one in hand, which no way back leads to *)
fn _push_position (): void = if ~_page_of_book() then () else let
  val anchor = _anchor_now()
  val cell = _ps_take()
  val positions = (case+ cell of
    | ~PsHidden() => ps_nil()
    | ~PsKept(positions) => positions
    | ~PsShown(_ | _, positions) => positions): [count:nat] pstack(count)
  val positions = (case+ reading_get() of
    | @(page, _, chapter, _) => ps_cons((if chapter > 0 then chapter - 1 else 0), page, anchor, ps_keep(positions, 29))): [count:pos] pstack(count)
in _back_offer(positions) end

(* Whether a jump goes: to a place of the book in hand, which is then counted, and where the reader is remembered *)
fn _jump_asked (from: place_from): place_answer = let
  val answer = _place_ask(from)
  val () = (case+ answer of
    | OwnPlace(_) => let
        (* a jump is the reader's move *)
        val () = !_dating := true
      in _push_position() end
    | OtherBook() => ())
in answer end

(* Returns to the position last of positions; the button comes back, with
   a new timeout, while there are more *)
fn _pop_from {count:pos} (positions: pstack(count)): void = let
  val answer = _place_ask(FromBook())
  val+ ~ps_cons(chapter, page, anchor, rest) = positions
  val () = (case+ rest of
    | ~ps_nil() => _ps_put(PsHidden())
    | ps_cons(_, _, _, _) => _back_offer(rest))
in
  case+ answer of
  | ~OwnPlace(own) => _jump_checked(_goto(own, chapter, page, anchor))
  | ~OtherBook() => ()
end

(* Jumps to a chapter's element fragment[0, fragment_len), remembering where the reader was; frees fragment *)
fn _jump_to_fragment {l:agz}{n:pos}{fragment_len:nat | fragment_len < n} (from: place_from, chapter: Int, fragment: $A.arr(byte, l, n), fragment_len: int fragment_len): void =
  case+ _jump_asked(from) of
  | ~OwnPlace(own) => _jump_checked(_goto_fragment(own, chapter, fragment, fragment_len))
  | ~OtherBook() => $A.free<byte>(fragment)

(* Returns to the position last jumped away from *)
fn _pop_position (): void = let
  val cell = _ps_take()
in
  case+ cell of
  | ~PsHidden() => _ps_put(PsHidden())
  | ~PsKept(positions) => _pop_from(positions)
  | ~PsShown(_ | _, positions) => _pop_from(positions)
end

(* Loads a chapter and shows its page at a thousandth of it *)
fn _goto_part (own: own_place, chapter: Int, thousandth: Int): $P.promise(load_outcome, $P.Chained) =
  _jump_go(own, @{ chapter = (if chapter >= 0 then chapter else 0), page = 0, anchor = ~1, part = thousandth, fragment = false }, false, ~1, 0)

(* How a turn on past the part of a chapter whose rest was given up ended: into the rest, its chapter loaded again, or on the part's last page
   still, the chapter not read *)
datatype rest_turn = IntoRest | RestNotRead

implement $P.dispose<rest_turn>(_) = ()

(* The turn on from the last page of that part: the page being left waits over the page for the load the move began or was told to (_reader_moved),
   which lands on the page turned to; the next chapter does not follow a part (keyword: render-slice, quire#1604) *)
fn _turn_into_rest (): $P.promise(rest_turn, $P.Chained) = let
  val turn = _turn_begin(TurnOn())
in
  $P.and_then<Int><rest_turn>(reader_jump_landed(), llam(_) =>
    if !_rest_given_up then let
      val () = _turn_lift(turn)
    in $P.ret<rest_turn>(RestNotRead()) end
    else let
      val () = _turn_go(turn)
    in $P.ret<rest_turn>(IntoRest()) end)
end

(* The next page: in this chapter, else the next chapter's first *)
fn _page_next (own: own_place): void = let
  val () = !_anchor_kept := ~1
in
  case+ reading_get() of
  | @(page, page_count, chapter, chapter_count) =>
    if page + 1 < page_count then let
      val () = _speed_turn()
      val turn = _turn_begin(TurnOn())
      val () = _show_page(page + 1, page_count, chapter, chapter_count)
    in _turn_go(turn) end
    else if !_rest_given_up then let
      val () = _speed_turn()
    in $P.finish<rest_turn>(_turn_into_rest(), llam(_) => ()) end
    else let
      (* past a spread's facing page, when it is the next *)
      val next = (case+ !_shape of
        | WithNext() => chapter + 1
        | WithPrevious() => chapter
        | Single() => chapter
        | AloneLeft() => chapter
        | AloneRight() => chapter): Int
    in
      if next < chapter_count then let
        val () = _speed_turn()
        val turn = _turn_begin(TurnOn())
      in _turn_jump(turn, _goto(own, next, 0, ~1)) end
      (* the book's last page: a drag holding it goes back *)
      else let val () = _turn_return() val () = _edge_show(TurnOn()) in _show_page(page, page_count, chapter, chapter_count) end
    end
end

(* The previous page: in this chapter, else the previous chapter's last *)
fn _page_previous (own: own_place): void = let
  val () = !_anchor_kept := ~1
in
  case+ reading_get() of
  | @(page, page_count, chapter, chapter_count) =>
    if page > 0 then let
      val turn = _turn_begin(TurnBack())
      val () = _show_page(page - 1, page_count, chapter, chapter_count)
    in _turn_go(turn) end
    else let
      (* before a spread's facing page, when it is the previous *)
      val previous = (case+ !_shape of
        | WithPrevious() => chapter - 3
        | WithNext() => chapter - 2
        | Single() => chapter - 2
        | AloneLeft() => chapter - 2
        | AloneRight() => chapter - 2): Int
    in
      if previous >= 0 then let
        val turn = _turn_begin(TurnBack())
      in _turn_jump(turn, _goto(own, previous, ~1, ~1)) end
      (* the book's first page: a drag holding it goes back *)
      else let val () = _turn_return() val () = _edge_show(TurnBack()) in _show_page(0, page_count, chapter, chapter_count) end
    end
end

(* The chapter in the page, laid out anew as it is: the place shown, then what is held back of it and the count, as after a render
   (keyword: relayout-sliced, pieces-held); whole: nothing of it is held back or still to be rendered *)
fn _relaid_in_place (page: Int, anchor: Int, whole: bool): void = let
  (* the node an opening place is kept by, read before the page is shown: showing it clears that node *)
  val kept = _opening_anchor()
  val () = !_settling := true
  val () = _tcy_refit()
  (* the end of a chapter all in the page: nothing is made for it, so it is counted now (keyword: render-slice, quire#1604) *)
  val () = (if whole && page < 0 && anchor < 0 then let
      val () = _rest_show()
    in _measure_pagination() end
    else _slice_to_target(page, anchor))
  val () = _layout_measured(true)
  val counted = (if whole then true else ~(!_count_pending)): bool
  val opening = (if counted then (case+ reading_get() of @(_, page_count, _, _) => _opening_pages(page_count)) else false): bool
  val () = (if opening then _show_kept(!_dated_page, kept) else _show_target(page, anchor))
in _settle_start(if opening then kept else anchor) end

(* The fixed page shown, put in the spread now wanted or taken out of it: its own box is as it was, and the page beside it, another chapter,
   is loaded as it comes in (keyword: spread-in-place, quire#1534) *)
fn _spread_in_place (): void = case+ reading_get() of
  | @(_, _, chapter, _) =>
    if chapter <= 0 then ()
    else let
      val serial = book_serial()
      val () = _facing_drop()
      val () = !_spreads_shown := _spreads_wanted()
      val () = !_shape := _shape_of(serial, chapter - 1)
      val () = _boxes_show()
      val () = _measure_pagination()
      val () = _layout_measured(true)
      val () = (if _paired() then _held_drop() else ())
      val () = _show_target(0, ~1)
      val () = !_facing_owed := _paired()
    in
      (* a load of another chapter under way replaces this page and loads its own page beside: one loaded now would be of that load, and
         its files put on the new page's elements (keyword: spread-in-place) *)
      if (if !_jump_open then !_chapter_asked <> chapter else false) then () else _facing_owed_load()
    end

(* Lays the chapter out again, keeping the page at its top; anew: a change the held layout's inputs do not name (keyword: layout-held) *)
fn _relayout (anew: bool): void = let
  (* a turn under way ends where it was going, the page laid out anew *)
  val () = _turn_settle()
  (* a long or cut chapter is shown at the place kept first, not completed or counted in this task (keyword: relayout-sliced); one whose slices are
     still to come is laid out as far as it is in the page, and counted when it is whole (keyword: render-slice, quire#1604) *)
  val sliced = (anew && ~_is_fixed() && (!_anchor_kept >= 0 || !_anchor_last >= 0) && (!_content_count > SLICE_FIRST_NODES || !_chapter_cut)): bool
in
  case+ _place_of_page() of
  (* the first chapter of a book opened measures itself as it is shown, the page still of the book before it: that page laid out anew would load
     its place in the opened book (keyword: load-superseded, quire#1541) *)
  | ~OtherBook() => ()
  | ~OwnPlace(own) =>
  (* no chapter shown yet (a reload, a first open): nothing is laid out, and the chapter measures itself as it is shown;
     a layout now painted an empty place in the indicator (keyword: indicator-titled, quire#1227) *)
  if (case+ reading_get() of @(_, _, chapter, _) => chapter = 0) then ()
  (* a fixed page whose spreads are now wanted, or no longer: the page as it is, in its spread or alone *)
  else if (if _is_fixed() then (if _spreads_wanted() then ~(!_spreads_shown) else !_spreads_shown) else false) then
    _spread_in_place()
  else if sliced then let
    val @(page, anchor) = (case+ reading_get() of @(current, page_count, _, _) => _place_kept(current, page_count, ~(_part_only()))): @(Int, Int)
  in
    (* a jump under way lays the chapter out as it lands; else the place is shown first, and counted when the rest is in (keyword: render-slice) *)
    if !_jump_open then ()
    else let
      val made = ~(!_count_pending): bool
      val () = (if made then _rest_hold(anchor) else ())
      val () = !_count_pending := true
      val whole = made && content_held_from() < 0
    in
      case+ reading_get() of
      | @(_, _, chapter, _) =>
        (* what changed is only in the page's style: the chapter in the page is laid out anew, not loaded again (keyword: relayout-sliced) *)
        if _held_render(chapter) then _relaid_in_place(page, anchor, whole)
        else let
          (* a render's input changed: made again and counted anew (keyword: layout-held, relayout-sliced) *)
          val () = _held_forget()
        in _jump_checked(_goto_again(own, page, anchor, true)) end
    end
  end
  else let
    val @(page, anchor) = (case+ reading_get() of @(current, page_count, _, _) => _place_kept(current, page_count, ~(_part_only()))): @(Int, Int)
    (* the place is read before anything is laid out anew *)
    (* the area as the layout held was made in (it changed and changed back): that layout is kept, its page shown
       again (keyword: layout-held, quire#1326) *)
    val held = (if anew then false else (case+ reading_get() of @(_, _, chapter, _) => _held_now(chapter))): bool
    val () = (if held then () else let
        val () = _tcy_refit()
        val () = _measure_pagination()
      in _layout_measured(anew) end)
    val count_now = (case+ reading_get() of @(_, page_count, _, _) => (page_count: Int)): Int
  in
    (* opening, laid out as when the place was kept: that very page, its node kept again (settle) *)
    if _opening_pages(count_now) then _show_kept(!_dated_page, _opening_anchor())
    else _show_kept(page, anchor)
  end
end

(* Laid out anew because the app's bars were shown or hidden (the area's insets changed, quire#356): not a page turned, so
   bars the system brought back are not hidden again by it *)
fn _relayout_for_bars (): void = let
  val () = !_bars_left_alone := true
  val () = _relayout(false)
in !_bars_left_alone := false end

(* The relayout an area's change waits out (a resize, the app's bars shown or hidden: 200 ms, the latest asks and the
   earlier are dropped): 0 when none waits, 1 for the area, 2 for the bars (keyword: reader-moved, quire#1314, #1318) *)
val _relayout_wait = ref<int>(0)
val _relayout_generation = ref<int>(0)

(* The relayout that waits, done now, its wait over for good *)
fn _relayout_now (): void = let
  val kind = !_relayout_wait
  val () = !_relayout_generation := !_relayout_generation + 1
  val () = !_relayout_wait := 0
in if kind = 1 then _relayout(false) else if kind = 2 then _relayout_for_bars() else () end

(* The area changed and the app has not heard of it (no relayout waits, the page is not laid out as shown): the layout the
   area has is made now, as the wait's end would, so a turn or a jump acts on its pages and not on the counts of the layout
   before (keyword: reader-moved, quire#1546). Not for a hand scroll (reader_scrolled keeps its node for the relayout the
   resize brings, quire#1355) *)
fn _relayout_unheard (): void =
  if !_relayout_wait = 0 && (~_is_fixed()) && (~_laid_as_shown()) then _relayout(false) else ()


(* The chapter in the page is a part whose rest was given up (its book closed, then opened again): it is loaded again where the reader is, since
   the reader's move takes the place of the opening's own load; a jump under way loads its chapter already (keyword: render-slice, quire#1604) *)
fn _rest_again (own: own_place, anchor: Int): void =
  if ~(!_rest_given_up) then ()
  else if (_goal_going()).chapter >= 0 then ()
  else case+ reading_get() of
  | @(page, _, chapter, _) => $P.finish<load_outcome>(_goto(own, chapter - 1, page, anchor), llam(result) => _jump_said(result))

(* The reader moves the page, by a key, a tap, a swipe, a hand scroll, any turn: the one place a move of the page begins
   (keyword: reader-moved, quire#1318). The relayout that waits is done first, so the move acts on the layout the area has
   now, not on the counts of the layout before (quire#1314), and by the place the layout kept (a node a jump or a search
   hit put mid-page); then a restored place no longer holds, and the move is told to the jump under way, which lands on it
   (a relayout may begin a jump of its own, whose landing the move is for, so the move is told last). page >= 0 is the page
   of a Home or an End, -1 a move on or back by delta pages. Answers the place it moves from: the page of the book before the one in
   hand does not move (_place_ask), and is put back where a drag held it *)
fn _reader_moved (page: Int, delta: Int): place_answer = let
  val answer = _place_ask(FromPage())
  val () = (case+ answer of
    | OtherBook() => _turn_return()
    | OwnPlace(own) => let
        val () = !_part_wanted := ~1
        val () = _relayout_now()
        val () = (if page >= 0 || delta <> 0 then _relayout_unheard() else ())
        val () = !_anchor_kept := ~1
        (* a scroll that turns no page is kept by the node at the top, any other move is told from the page *)
        val () = _rest_again(own, (if page < 0 && delta = 0 then _anchor_now() else ~1))
        (* every turn on, by the reader or read aloud, has the page it goes to (keyword: render-slice, quire#1604) *)
        val () = (if delta > 0 then (case+ reading_get() of @(shown, _, _, _) => _pages_reach(shown + delta)) else ())
      in _jump_note(page, delta) end)
in answer end

(* ============================================================
   Search: every chapter's text, for the query
   ============================================================ *)

(* A search walks each chapter as _render_nodes shows it, numbering its
   content nodes the same way (the two must stay in step), and finds the
   query in each text node's text as the page shows it (its references
   decoded), letters in any case. A hit is its chapter, the content node and
   offset where it starts, the content node and offset where it ends, and
   the text around it.

   A phrase may cross inline elements (un<span/>believable, a drop cap
   <span>T</span>he, <em>emph</em>asis, '<span>But</span> of course): the
   text of the inline nodes of a block is searched as one text (#437). It
   is done with a tail, the last query_len - 1 bytes of the block's text so
   far, each byte with the content node and offset it came from; the next
   text node is searched for the hits that start in the tail and end in
   it, then for those inside it. An element the page shows as a block (and
   a br, hr or image) ends the block and empties the tail; a ruby's
   annotations are neither searched nor a break, so a base reads on
   through them. Research (#437): foliate-js joins the strings its text
   walker gives (`strs.join('')`, search.js) and maps a match back to a
   start and an end in different entries, so a phrase crosses inline
   markup, as a range with two ends does here; the Calibre viewer's
   documentation says nothing about tags (a 2016 MobileRead thread asks
   its editor for it), and Readium's and Thorium's search were not
   checked: what was searched is said here, not assumed. A block still
   ends a phrase: a match across paragraphs is not one a reader sees. *)

#define HIT_MAX 500

datavtype hits(int) =
  | hits_nil(0) of ()
  | {count:nat}{l:agz}{snippet_len:nat | snippet_len <= 206}{hit_at,hit_len:nat | hit_at + hit_len <= snippet_len}
    hits_cons(count + 1) of (Int, Int, Int, Int, Int, $A.arr(byte, l, snippet_len + 1), int snippet_len, int hit_at, int hit_len, locator_kind, Int, hits(count))

fun hits_free {count:nat} .<count>. (entries: hits(count)): void =
  case+ entries of
  | ~hits_nil() => ()
  | ~hits_cons(_, _, _, _, _, snippet, _, _, _, _, _, rest) => let val () = $A.free<byte>(snippet) in hits_free(rest) end

fun hits_reverse {count,reversed_count:nat} .<count>. (remaining: hits(count), reversed: hits(reversed_count)): hits(count + reversed_count) =
  case+ remaining of
  | ~hits_nil() => reversed
  | ~hits_cons(chapter, node, offset, end_node, end_offset, snippet, snippet_len, hit_at, hit_len, place, number, rest) =>
    hits_reverse(rest, hits_cons(chapter, node, offset, end_node, end_offset, snippet, snippet_len, hit_at, hit_len, place, number, reversed))

(* The hits so far (the latest first while a search runs), their count,
   the query query[0, query_len) (lower case) and the search's number *)
datavtype search_cell =
  | {hit_count:nat | hit_count <= HIT_MAX}{l:agz}{query_len:pos | query_len <= 200} SearchCell of (hits(hit_count), int hit_count, $A.arr(byte, l, query_len), int query_len)
  | SearchNone of ()

val _search = ref<search_cell>(SearchNone())
(* The hit shown, and whether a hit was jumped to since the search opened *)
val _hit_current = ref<Int>(~1)
val _hit_jumped = ref<bool>(false)

fn _search_free (cell: search_cell): void =
  case+ cell of
  | ~SearchCell(found, _, query, _) => let val () = hits_free(found) in $A.free<byte>(query) end
  | ~SearchNone() => ()

fn _search_take (): search_cell = let
  var cell: search_cell = SearchNone()
  val () = ref_exch_elt<search_cell>(_search, cell)
in cell end

fn _search_put (new_cell: search_cell): void = let
  var cell: search_cell = new_cell
  val () = ref_exch_elt<search_cell>(_search, cell)
in _search_free(cell) end

(* A character's code, in lower case when it is an ASCII capital *)
fn _lower (char_code: int): int = if char_code >= 65 then (if char_code <= 90 then char_code + 32 else char_code) else char_code

(* Whether text[at, at + query_len) is query[0, query_len), letters in any case *)
fun _match_at {text_location,query_location:agz}{text_size,query_size:pos}{at:nat}{query_len:nat | query_len <= query_size; at + query_len <= text_size}{i:nat | i <= query_len} .<query_len - i>.
  (text: !$A.arr(byte, text_location, text_size), at: int at, query: !$A.arr(byte, query_location, query_size), query_len: int query_len, i: int i): bool =
  if i >= query_len then true
  else if _lower(byte2int0($A.get<byte>(text, at + i))) <> byte2int0($A.get<byte>(query, i)) then false
  else _match_at(text, at, query, query_len, i + 1)

(* The start of the UTF-8 character at or after at in text[0, n), no further
   than limit *)
fun _char_forward {l:agz}{n:pos}{at,limit:nat | at <= limit; limit <= n} .<limit - at>.
  (text: !$A.arr(byte, l, n), at: int at, limit: int limit): [start:nat | at <= start; start <= limit] int start =
  if at >= limit then limit
  else if $AR.band_int_int(byte2int0($A.get<byte>(text, at)), 192) <> 128 then at
  else _char_forward(text, at + 1, limit)

(* end_at, or less (no less than low), so that text[.., end_at) ends before a
   character's start *)
fun _char_back_loop {l:agz}{n:pos}{low,end_at:nat | low <= end_at; end_at <= n} .<end_at - low>.
  (text: !$A.arr(byte, l, n), n: int n, end_at: int end_at, low: int low): [cut:nat | low <= cut; cut <= end_at] int cut =
  if end_at <= low then low
  else if end_at >= n then end_at
  else if $AR.band_int_int(byte2int0($A.get<byte>(text, end_at)), 192) <> 128 then end_at
  else _char_back_loop(text, n, end_at - 1, low)

(* text[start, start + span_len) into snippet from at, its control characters as spaces *)
fun _snippet_copy {text_location,snippet_location:agz}{text_size,snippet_size:pos}{start,span_len:nat | start + span_len <= text_size}{at:nat | at + span_len < snippet_size}{i:nat | i <= span_len} .<span_len - i>.
  (text: !$A.arr(byte, text_location, text_size), start: int start, snippet: !$A.arr(byte, snippet_location, snippet_size), at: int at, span_len: int span_len, i: int i): void =
  if i >= span_len then ()
  else let
    val char_code = byte2int0($A.get<byte>(text, start + i))
    val () = $A.set<byte>(snippet, at + i, (if char_code < 32 then $A.int2byte(32) else $A.get<byte>(text, start + i)))
  in _snippet_copy(text, start, snippet, at, span_len, i + 1) end

(* An ellipsis (U+2026, 3 bytes) at buf[at, at + 3) *)
fn _ellipsis {l:agz}{n:pos}{at:nat | at + 3 <= n} (buf: !$A.arr(byte, l, n), at: int at): void = let
  val () = $A.set<byte>(buf, at, $A.int2byte(226))
  val () = $A.set<byte>(buf, at + 1, $A.int2byte(128))
in $A.set<byte>(buf, at + 2, $A.int2byte(166)) end

(* An ellipsis at buf[at, at + width) when width is 3; nothing when it is 0 *)
fn _ellipsis_if {l:agz}{n:pos}{at:nat}{width:int | width == 0 || width == 3; at + width <= n}
  (buf: !$A.arr(byte, l, n), at: int at, width: int width): void =
  if width > 0 then _ellipsis(buf, at) else ()

(* end_at - start, at most 200 *)
fn _span200 {start,end_at:nat | start <= end_at} (start: int start, end_at: int end_at): [span:nat | span <= 200; start + span <= end_at] int span =
  if end_at - start <= 200 then end_at - start else 200

(* Where the query's match is inside a snippet's span of span bytes, when
   it starts before bytes into it: from there, as much of the query's
   length as lies inside the span (all of it unless the span ends first) *)
fn _hit_in {span,before,query:nat} (span: int span, before: int before, query: int query): [hit_at,hit_len:nat | hit_at + hit_len <= span] @(int hit_at, int hit_len) =
  if before > span then @(span, 0)
  else if query <= span - before then @(before, query)
  else @(before, span - before)

(* The text around text[at, at + query_len) in text[0, text_len): some 40
   bytes before it and 80 after, whole characters, its line breaks as spaces, with an
   ellipsis on a side where the text goes on; and where the match is in it,
   snippet[hit_at, hit_at + hit_len), inside the snippet by its type (cut
   short when the snippet's 200 bytes end inside it) *)
fn _snippet {l:agz}{text_size:pos}{text_len:nat | text_len <= text_size}{at,query_len:nat | at + query_len <= text_len}
  (text: !$A.arr(byte, l, text_size), text_size: int text_size, text_len: int text_len, at: int at, query_len: int query_len)
  : [snippet_location:agz][snippet_len,hit_at,hit_len:nat | snippet_len <= 206; hit_at + hit_len <= snippet_len] @($A.arr(byte, snippet_location, snippet_len + 1), int snippet_len, int hit_at, int hit_len) = let
  val start_guess = (if at > 40 then at - 40 else 0): [start:nat | start <= at] int start
  val start = _char_forward(text, start_guess, at)
  val end_guess = (if at + query_len + 80 < text_len then at + query_len + 80 else text_len): [end_at:nat | at + query_len <= end_at; end_at <= text_len] int end_at
  val end_at = _char_back_loop(text, text_size, end_guess, at + query_len)
  val snippet_len = _span200(start, end_at)
  val ellipsis_before = (if start > 0 then 3 else 0): [width:nat | width == 0 || width == 3] int width
  val ellipsis_after = (if start + snippet_len < text_len then 3 else 0): [width:nat | width == 0 || width == 3] int width
  val snippet = $A.alloc<byte>(ellipsis_before + snippet_len + ellipsis_after + 1)
  val () = _ellipsis_if(snippet, 0, ellipsis_before)
  val () = _snippet_copy(text, start, snippet, ellipsis_before, snippet_len, 0)
  val () = _ellipsis_if(snippet, ellipsis_before + snippet_len, ellipsis_after)
  val before_hit = at - start
  val @(hit_in, hit_len) = _hit_in(snippet_len, before_hit, query_len)
in @(snippet, ellipsis_before + snippet_len + ellipsis_after, ellipsis_before + hit_in, hit_len) end

(* The UTF-16 units of text[from, until), as the page counts a text node's
   offsets: one for each character, two for one past U+FFFF (a 4-byte
   character) *)
fun _arr_units {l:agz}{size:pos}{from,until:nat | from <= until; until <= size} .<until - from>.
  (text: !$A.arr(byte, l, size), from: int from, until: int until, units: Nat): Nat =
  if from >= until then units
  else let
    val code = byte2int0($A.get<byte>(text, from))
    val more = (if code >= 240 then 2 else if $AR.band_int_int(code, 192) = 128 then 0 else 1): Nat
  in _arr_units(text, from + 1, until, units + more) end

(* The hits of the query in text[at, text_len), a content node of a chapter,
   onto found, while there are fewer than HIT_MAX; each hit's offset is in
   UTF-16 units, as the page counts them, not in bytes *)
fun _find_all {text_location,query_location:agz}{text_size,query_size:pos}{text_len:nat | text_len <= text_size}{query_len:pos | query_len <= query_size}{at:nat}{hit_count:nat | hit_count <= HIT_MAX} .<max(text_len - at, 0)>.
  (text: !$A.arr(byte, text_location, text_size), text_size: int text_size, text_len: int text_len, at: int at, query: !$A.arr(byte, query_location, query_size), query_len: int query_len,
   chapter: Int, node: Int, found: hits(hit_count), hit_count: int hit_count): [new_count:nat | new_count <= HIT_MAX] @(hits(new_count), int new_count) =
  if hit_count >= HIT_MAX then @(found, hit_count)
  else if at + query_len > text_len then @(found, hit_count)
  else if _match_at(text, at, query, query_len, 0) then let
    val @(snippet, snippet_len, hit_at, hit_len) = _snippet(text, text_size, text_len, at, query_len)
    val start_units = _arr_units(text, 0, at, 0)
    val end_units = start_units + _arr_units(text, at, at + query_len, 0)
  in _find_all(text, text_size, text_len, at + query_len, query, query_len, chapter, node, hits_cons(chapter, node, start_units, node, end_units, snippet, snippet_len, hit_at, hit_len, ByPercent(), 0, found), hit_count + 1) end
  else _find_all(text, text_size, text_len, at + 1, query, query_len, chapter, node, found, hit_count)

(* The tail of a block's text: the last bytes of the text so far, up to one
   fewer than the query's, each with the content node it is in and the
   UTF-16 offset of its character there. The arrays hold TAIL_CAPACITY. *)
#define TAIL_CAPACITY 200

datavtype tail_state =
  | TailNone of ()
  | {bytes_location,nodes_location,units_location:agz}
    Tail of ($A.arr(byte, bytes_location, TAIL_CAPACITY), $A.arr(int, nodes_location, TAIL_CAPACITY), $A.arr(int, units_location, TAIL_CAPACITY), [tail_len:nat | tail_len <= TAIL_CAPACITY] int tail_len)

val _tail = ref<tail_state>(TailNone())

fn _tail_free (state: tail_state): void =
  case+ state of
  | ~TailNone() => ()
  | ~Tail(bytes, nodes, units, _) => let
      val () = $A.free<byte>(bytes)
      val () = $A.free<int>(nodes)
    in $A.free<int>(units) end

fn _tail_take (): tail_state = let
  var state: tail_state = TailNone()
  val () = ref_exch_elt<tail_state>(_tail, state)
in state end

fn _tail_put (new_state: tail_state): void = let
  var state: tail_state = new_state
  val () = ref_exch_elt<tail_state>(_tail, state)
in _tail_free(state) end

(* A block ends: the tail is empty *)
fn _tail_reset (): void =
  case+ _tail_take() of
  | ~TailNone() => ()
  | ~Tail(bytes, nodes, units, _) => _tail_put(Tail(bytes, nodes, units, 0))

(* A chapter's search begins: an empty tail *)
fn _tail_begin (): void =
  _tail_put(Tail($A.alloc<byte>(TAIL_CAPACITY), $A.alloc<int>(TAIL_CAPACITY), $A.alloc<int>(TAIL_CAPACITY), 0))

(* A chapter's search is done *)
fn _tail_end (): void = _tail_put(TailNone())

(* The byte at p of tail[0, tail_len) followed by text[0, text_len) *)
fn _joined_byte {bytes_location,text_location:agz}{text_size:pos}{tail_len:nat | tail_len <= TAIL_CAPACITY}{text_len:nat | text_len <= text_size}{p:nat | p < tail_len + text_len}
  (tail: !$A.arr(byte, bytes_location, TAIL_CAPACITY), tail_len: int tail_len, text: !$A.arr(byte, text_location, text_size), text_len: int text_len, p: int p): int =
  if p < tail_len then byte2int0($A.get<byte>(tail, p)) else byte2int0($A.get<byte>(text, p - tail_len))

(* Whether the tail followed by the text has the query at start *)
fun _match_joined {bytes_location,text_location,query_location:agz}{text_size,query_size:pos}{tail_len:nat | tail_len <= TAIL_CAPACITY}{text_len:nat | text_len <= text_size}{query_len:nat | query_len <= query_size}{start:nat | start + query_len <= tail_len + text_len}{i:nat | i <= query_len} .<query_len - i>.
  (tail: !$A.arr(byte, bytes_location, TAIL_CAPACITY), tail_len: int tail_len, text: !$A.arr(byte, text_location, text_size), text_len: int text_len,
   query: !$A.arr(byte, query_location, query_size), query_len: int query_len, start: int start, i: int i): bool =
  if i >= query_len then true
  else if _lower(_joined_byte(tail, tail_len, text, text_len, start + i)) <> byte2int0($A.get<byte>(query, i)) then false
  else _match_joined(tail, tail_len, text, text_len, query, query_len, start, i + 1)

(* source[0, len) into target from at, from i on *)
fun _bytes_copy {source_location,target_location:agz}{source_size,target_size:pos}{len:nat | len <= source_size}{at:nat | at + len <= target_size}{i:nat | i <= len} .<len - i>.
  (source: !$A.arr(byte, source_location, source_size), target: !$A.arr(byte, target_location, target_size), at: int at, len: int len, i: int i): void =
  if i >= len then ()
  else let val () = $A.set<byte>(target, at + i, $A.get<byte>(source, i)) in _bytes_copy(source, target, at, len, i + 1) end

(* tail[0, tail_len) then text[0, text_len), as one text *)
fn _joined_make {bytes_location,text_location:agz}{text_size:pos | text_size < 65536}{tail_len:pos | tail_len <= TAIL_CAPACITY}{text_len:nat | text_len <= text_size}
  (tail: !$A.arr(byte, bytes_location, TAIL_CAPACITY), tail_len: int tail_len, text: !$A.arr(byte, text_location, text_size), text_len: int text_len)
  : [joined_location:agz] $A.arr(byte, joined_location, tail_len + text_len) = let
  val joined = $A.alloc<byte>(tail_len + text_len)
  val () = _bytes_copy(tail, joined, 0, tail_len, 0)
  val () = _bytes_copy(text, joined, tail_len, text_len, 0)
in joined end

(* Where the hits that start in a tail of tail_len bytes begin: the first
   start from which a query of query_len bytes reaches past the tail *)
fn _cross_start {tail_len:nat}{query_len:pos} (tail_len: int tail_len, query_len: int query_len): [start:nat | start <= tail_len; start + query_len > tail_len] int start =
  if tail_len >= query_len then tail_len - query_len + 1 else 0

(* The hit of the query that starts in tail[start, tail_len) (the first one
   that does) and ends in text[0, text_len), the content node given; the
   hits so far with it, and where in the text the search of the text goes on
   (the end of that hit, else 0). A query that starts at start or later
   ends in the text. *)
fun _cross_find {bytes_location,nodes_location,units_location,text_location,query_location:agz}{text_size,query_size:pos | text_size < 65536}{tail_len:nat | tail_len <= TAIL_CAPACITY}{text_len:nat | text_len <= text_size}{query_len:pos | query_len <= query_size}{start:nat | start <= tail_len; start + query_len > tail_len}{hit_count:nat | hit_count <= HIT_MAX} .<tail_len - start>.
  (tail: !$A.arr(byte, bytes_location, TAIL_CAPACITY), nodes: !$A.arr(int, nodes_location, TAIL_CAPACITY), units: !$A.arr(int, units_location, TAIL_CAPACITY), tail_len: int tail_len,
   text: !$A.arr(byte, text_location, text_size), text_len: int text_len, query: !$A.arr(byte, query_location, query_size), query_len: int query_len,
   chapter: Int, node: Int, start: int start, found: hits(hit_count), hit_count: int hit_count)
  : [new_count:nat | new_count <= HIT_MAX][resume:nat | resume <= text_len] @(hits(new_count), int new_count, int resume) =
  if hit_count >= HIT_MAX then @(found, hit_count, 0)
  else if start >= tail_len then @(found, hit_count, 0)
  else if start + query_len > tail_len + text_len then @(found, hit_count, 0)
  else if _match_joined(tail, tail_len, text, text_len, query, query_len, start, 0) then let
    val joined = _joined_make(tail, tail_len, text, text_len)
    val @(snippet, snippet_len, hit_at, hit_len) = _snippet(joined, tail_len + text_len, tail_len + text_len, start, query_len)
    val () = $A.free<byte>(joined)
    val end_in_text = start + query_len - tail_len
  in @(hits_cons(chapter, g1ofg0($A.get<int>(nodes, start)), g1ofg0($A.get<int>(units, start)), node, _arr_units(text, 0, end_in_text, 0), snippet, snippet_len, hit_at, hit_len, ByPercent(), 0, found), hit_count + 1, end_in_text) end
  else _cross_find(tail, nodes, units, tail_len, text, text_len, query, query_len, chapter, node, start + 1, found, hit_count)

(* text[from, text_len) added to the tail from at on, in the content node
   given; offset is the UTF-16 offset of the character at text[from] *)
fun _tail_append {bytes_location,nodes_location,units_location,text_location:agz}{text_size:pos}{text_len:nat | text_len <= text_size}{from:nat | from <= text_len}{at:nat | at + (text_len - from) <= TAIL_CAPACITY} .<text_len - from>.
  (bytes: !$A.arr(byte, bytes_location, TAIL_CAPACITY), nodes: !$A.arr(int, nodes_location, TAIL_CAPACITY), units: !$A.arr(int, units_location, TAIL_CAPACITY),
   text: !$A.arr(byte, text_location, text_size), text_len: int text_len, from: int from, at: int at, node: int, offset: int): void =
  if from >= text_len then ()
  else let
    val code = byte2int0($A.get<byte>(text, from))
    val () = $A.set<byte>(bytes, at, $A.get<byte>(text, from))
    val () = $A.set<int>(nodes, at, node)
    val () = $A.set<int>(units, at, offset)
    val more = (if code >= 240 then 2 else if $AR.band_int_int(code, 192) = 128 then 0 else 1): Nat
  in _tail_append(bytes, nodes, units, text, text_len, from + 1, at + 1, node, offset + more) end

(* The last keep entries of tail[0, tail_len), moved to its start *)
fun _tail_shift {bytes_location,nodes_location,units_location:agz}{tail_len:nat | tail_len <= TAIL_CAPACITY}{keep:nat | keep <= tail_len}{i:nat | i <= keep} .<keep - i>.
  (bytes: !$A.arr(byte, bytes_location, TAIL_CAPACITY), nodes: !$A.arr(int, nodes_location, TAIL_CAPACITY), units: !$A.arr(int, units_location, TAIL_CAPACITY),
   tail_len: int tail_len, keep: int keep, i: int i): void =
  if i >= keep then ()
  else let
    val source = tail_len - keep + i
    val () = $A.set<byte>(bytes, i, $A.get<byte>(bytes, source))
    val () = $A.set<int>(nodes, i, $A.get<int>(nodes, source))
    val () = $A.set<int>(units, i, $A.get<int>(units, source))
  in _tail_shift(bytes, nodes, units, tail_len, keep, i + 1) end

(* How many bytes the tail keeps: one fewer than the query's, 199 at most *)
fn _tail_cap {query_len:pos} (query_len: int query_len): [cap:nat | cap <= 199] int cap =
  if query_len > 200 then 199 else query_len - 1

(* Where in a text of text_len bytes the part the tail keeps starts *)
fn _tail_from {text_len,cap:nat} (text_len: int text_len, cap: int cap): [from:nat | from <= text_len; text_len - from <= cap] int from =
  if text_len > cap then text_len - cap else 0

(* The tail after text[0, text_len), the last cap bytes of the old tail and
   text[from, text_len) *)
fn _tail_push_from {bytes_location,nodes_location,units_location,text_location:agz}{text_size:pos}{tail_len:nat | tail_len <= TAIL_CAPACITY}{text_len:nat | text_len <= text_size}{cap:nat | cap <= 199}{from:nat | from <= text_len; text_len - from <= cap}
  (bytes: !$A.arr(byte, bytes_location, TAIL_CAPACITY), nodes: !$A.arr(int, nodes_location, TAIL_CAPACITY), units: !$A.arr(int, units_location, TAIL_CAPACITY), tail_len: int tail_len,
   text: !$A.arr(byte, text_location, text_size), text_len: int text_len, cap: int cap, from: int from, node: int): [new_len:nat | new_len <= TAIL_CAPACITY] int new_len = let
  val keep = (if tail_len + (text_len - from) > cap then cap - (text_len - from) else tail_len): [keep:nat | keep <= tail_len; keep + (text_len - from) <= cap] int keep
  val () = _tail_shift(bytes, nodes, units, tail_len, keep, 0)
  val () = _tail_append(bytes, nodes, units, text, text_len, from, keep, node, _arr_units(text, 0, from, 0))
in keep + (text_len - from) end

(* The tail after text[0, text_len) of a content node: the last bytes (one
   fewer than the query's, 199 at most) of the tail followed by the text.
   Its length *)
fn _tail_push {bytes_location,nodes_location,units_location,text_location:agz}{text_size:pos}{tail_len:nat | tail_len <= TAIL_CAPACITY}{text_len:nat | text_len <= text_size}{query_len:pos}
  (bytes: !$A.arr(byte, bytes_location, TAIL_CAPACITY), nodes: !$A.arr(int, nodes_location, TAIL_CAPACITY), units: !$A.arr(int, units_location, TAIL_CAPACITY), tail_len: int tail_len,
   text: !$A.arr(byte, text_location, text_size), text_len: int text_len, query_len: int query_len, node: int): [new_len:nat | new_len <= TAIL_CAPACITY] int new_len = let
  val cap = _tail_cap(query_len)
  val from = _tail_from(text_len, cap)
in _tail_push_from(bytes, nodes, units, tail_len, text, text_len, cap, from, node) end

(* The hits in text[0, text_len), a content node's: those that start in the
   block's text before it, then those inside it; the block's tail goes on
   with it *)
fn _find_in_block {text_location,query_location:agz}{text_size:pos | text_size < 65536}{text_len:nat | text_len <= text_size}{query_size:pos}{query_len:pos | query_len <= query_size}{hit_count:nat | hit_count <= HIT_MAX}
  (text: !$A.arr(byte, text_location, text_size), text_size: int text_size, text_len: int text_len, query: !$A.arr(byte, query_location, query_size), query_len: int query_len,
   chapter: Int, node: Int, found: hits(hit_count), hit_count: int hit_count): [new_count:nat | new_count <= HIT_MAX] @(hits(new_count), int new_count) =
  case+ _tail_take() of
  | ~TailNone() => let
      val () = _tail_put(TailNone())
    in _find_all(text, text_size, text_len, 0, query, query_len, chapter, node, found, hit_count) end
  | ~Tail(bytes, nodes, units, tail_len) => let
      val start = _cross_start(tail_len, query_len)
      val @(found_cross, count_cross, resume) = _cross_find(bytes, nodes, units, tail_len, text, text_len, query, query_len, chapter, node, start, found, hit_count)
      val @(found_after, new_count) = _find_all(text, text_size, text_len, resume, query, query_len, chapter, node, found_cross, count_cross)
      val new_len = _tail_push(bytes, nodes, units, tail_len, text, text_len, query_len, node)
      val () = _tail_put(Tail(bytes, nodes, units, new_len))
    in @(found_after, new_count) end

(* The hits in text data[offset, offset + piece_len), a content node's, decoded *)
fn _scan_piece {data_location,query_location:agz}{data_size:pos}{offset,piece_len:nat | offset + piece_len <= data_size; piece_len < 65536}{query_size:pos}{query_len:pos | query_len <= query_size}{hit_count:nat | hit_count <= HIT_MAX}
  (data: !$A.borrow(byte, data_location, data_size), offset: int offset, piece_len: int piece_len, query: !$A.arr(byte, query_location, query_size), query_len: int query_len,
   chapter: Int, node: Int, found: hits(hit_count), hit_count: int hit_count): [new_count:nat | new_count <= HIT_MAX] @(hits(new_count), int new_count) =
  if piece_len <= 0 then @(found, hit_count)
  else let
    val text = $A.alloc<byte>(piece_len)
    val text_len = decode_text(data, offset, piece_len, text)
    val result = _find_in_block(text, piece_len, text_len, query, query_len, chapter, node, found, hit_count)
    val () = $A.free<byte>(text)
  in result end

(* The pieces of text data[offset, offset + text_len), as _text_spans makes them,
   from a content node: their hits, and the next node's number *)
fun _scan_text {data_location,query_location:agz}{data_size:pos}{cs:$A.cells}{offset,text_len:nat | offset + text_len <= data_size}{query_size:pos}{query_len:pos | query_len <= query_size}{hit_count:nat | hit_count <= HIT_MAX} .<text_len>.
  (taken: TEXT_TAKEN(cs, data_size) | data: !$A.borrow(byte, data_location, data_size), bytes: !$A.cborrow(data_location, data_size, cs), offset: int offset, text_len: int text_len, query: !$A.arr(byte, query_location, query_size), query_len: int query_len,
   chapter: Int, node: Nat, found: hits(hit_count), hit_count: int hit_count)
  : [count:pos][new_count:nat | new_count <= HIT_MAX] (PIECES(cs, offset, text_len, count) | @(Nat, hits(new_count), int new_count)) =
  if text_len < 65536 then let
    val @(found_after, new_count) = _scan_piece(data, offset, text_len, query, query_len, chapter, node, found, hit_count)
  in (PIECES_last() | @(node + 1, found_after, new_count)) end
  else let
    val (cut_proof | cut) = cut_find(bytes, offset, text_len)
    val @(found_after, new_count) = _scan_piece(data, offset, cut, query, query_len, chapter, node, found, hit_count)
    val (rest | next) = _scan_text(taken | data, bytes, offset + cut, text_len - cut, query, query_len, chapter, node + 1, found_after, new_count)
  in (PIECES_more(cut_proof, rest) | next) end

(* The numbers _scan_text takes for text data[offset, offset + text_len),
   as _text_spans makes its pieces, with nothing searched *)
fn _text_count {data_location:agz}{data_size:pos}{cs:$A.cells}{offset,text_len:nat | offset + text_len <= data_size}
  (taken: TEXT_TAKEN(cs, data_size) | bytes: !$A.cborrow(data_location, data_size, cs), offset: int offset, text_len: int text_len, node: Nat): Nat = let
  val (_ | count) = pieces_find(bytes, offset, text_len)
in node + count end

(* Whether an element is shown inside a line, as _tag_of makes it: the
   text on both sides of it is one text to search. A ruby's annotations
   count as inline too: they are neither searched nor a break. Any other
   element (a div, a paragraph, a list item) is a block. *)
fn _inline_element {l:agz}{n:pos}{name_offset,name_len:nat | name_offset + name_len <= n}
  (data: !$A.borrow(byte, l, n), name_offset: int name_offset, name_len: int name_len): bool = let
  fn is {pattern_len:pos} (data: !$A.borrow(byte, l, n), pattern: &(@[char][pattern_len]), pattern_len: int pattern_len): bool =
    xml_name_eq(data, name_offset, name_len, pattern, pattern_len)
  var span = @[char][4]('s', 'p', 'a', 'n')
  var em = @[char][2]('e', 'm')
  var strong = @[char][6]('s', 't', 'r', 'o', 'n', 'g')
  var code = @[char][4]('c', 'o', 'd', 'e')
  var small = @[char][5]('s', 'm', 'a', 'l', 'l')
  var mark = @[char][4]('m', 'a', 'r', 'k')
  var del = @[char][3]('d', 'e', 'l')
  var ins = @[char][3]('i', 'n', 's')
  var sub = @[char][3]('s', 'u', 'b')
  var sup = @[char][3]('s', 'u', 'p')
  var a_ = @[char][1]('a')
  var b_ = @[char][1]('b')
  var i_ = @[char][1]('i')
  var u_ = @[char][1]('u')
  var s_ = @[char][1]('s')
  var q_ = @[char][1]('q')
  var cite = @[char][4]('c', 'i', 't', 'e')
  var abbr = @[char][4]('a', 'b', 'b', 'r')
  var kbd = @[char][3]('k', 'b', 'd')
  var samp = @[char][4]('s', 'a', 'm', 'p')
  var var_ = @[char][3]('v', 'a', 'r')
  var big = @[char][3]('b', 'i', 'g')
  var ruby = @[char][4]('r', 'u', 'b', 'y')
  var ruby_base = @[char][2]('r', 'b')
  var ruby_text = @[char][2]('r', 't')
  var ruby_text_container = @[char][3]('r', 't', 'c')
  var ruby_parenthesis = @[char][2]('r', 'p')
in
  if is(data, span, 4) then true else if is(data, em, 2) then true
  else if is(data, strong, 6) then true else if is(data, code, 4) then true
  else if is(data, small, 5) then true else if is(data, mark, 4) then true
  else if is(data, del, 3) then true else if is(data, ins, 3) then true
  else if is(data, sub, 3) then true else if is(data, sup, 3) then true
  else if is(data, a_, 1) then true else if is(data, b_, 1) then true
  else if is(data, i_, 1) then true else if is(data, u_, 1) then true
  else if is(data, s_, 1) then true else if is(data, q_, 1) then true
  else if is(data, cite, 4) then true else if is(data, abbr, 4) then true
  else if is(data, kbd, 3) then true else if is(data, samp, 4) then true
  else if is(data, var_, 3) then true else if is(data, big, 3) then true
  else if is(data, ruby, 4) then true else if is(data, ruby_base, 2) then true
  else if is(data, ruby_text, 2) then true else if is(data, ruby_text_container, 3) then true
  else is(data, ruby_parenthesis, 2)
end

fun _scan_nodes {data_location,query_location:agz}{data_size:pos}{cs:$A.cells}{tree_size:nat}{query_size:pos}{query_len:pos | query_len <= query_size}{hit_count:nat | hit_count <= HIT_MAX} .<tree_size, 1>.
  (taken: TEXT_TAKEN(cs, data_size) | data: !$A.borrow(byte, data_location, data_size), bytes: !$A.cborrow(data_location, data_size, cs), nodes: !$X.xml_node_list(data_size, tree_size), top: bool, searched: bool,
   query: !$A.arr(byte, query_location, query_size), query_len: int query_len, chapter: Int, content_node: Nat, found: hits(hit_count), hit_count: int hit_count)
  : [new_count:nat | new_count <= HIT_MAX] @(Nat, hits(new_count), int new_count) =
  case+ nodes of
  | $X.xml_nodes_cons(node, rest) => let
      val @(next_node, found_after, new_count) = _scan_node(taken | data, bytes, node, top, searched, query, query_len, chapter, content_node, found, hit_count)
    in _scan_nodes(taken | data, bytes, rest, top, searched, query, query_len, chapter, next_node, found_after, new_count) end
  | $X.xml_nodes_nil() => @(content_node, found, hit_count)

and _scan_node {data_location,query_location:agz}{data_size:pos}{cs:$A.cells}{tree_size:pos}{query_size:pos}{query_len:pos | query_len <= query_size}{hit_count:nat | hit_count <= HIT_MAX} .<tree_size, 0>.
  (taken: TEXT_TAKEN(cs, data_size) | data: !$A.borrow(byte, data_location, data_size), bytes: !$A.cborrow(data_location, data_size, cs), node: !$X.xml_node(data_size, tree_size), top: bool, searched: bool,
   query: !$A.arr(byte, query_location, query_size), query_len: int query_len, chapter: Int, content_node: Nat, found: hits(hit_count), hit_count: int hit_count)
  : [new_count:nat | new_count <= HIT_MAX] @(Nat, hits(new_count), int new_count) =
  case+ node of
  | $X.xml_text(offset, text_len) =>
    if (if top then _blank(data, offset, text_len, 0) else false) then @(_text_count(taken | bytes, offset, text_len, content_node), found, hit_count)
    else if searched then let
      val (_ | result) = _scan_text(taken | data, bytes, offset, text_len, query, query_len, chapter, content_node, found, hit_count)
    in result end
    else @(_text_count(taken | bytes, offset, text_len, content_node), found, hit_count)
  | $X.xml_element(name_offset, name_len, _, children) => let
    var _tag_ruby_text = @[char][2]('r', 't')
    var _tag_ruby_text_container = @[char][3]('r', 't', 'c')
    var _tag_ruby_parenthesis = @[char][2]('r', 'p')
    (* a ruby's annotations and parentheses are not searched (a search
       finds the base, not its reading), but their nodes are counted as
       render makes them *)
    val annotation = (if xml_name_eq(data, name_offset, name_len, _tag_ruby_text, 2) then true
      else if xml_name_eq(data, name_offset, name_len, _tag_ruby_text_container, 3) then true
      else xml_name_eq(data, name_offset, name_len, _tag_ruby_parenthesis, 2)): bool
  in
    (* which elements take a number is content_element_of's, as render's (#902) *)
    case+ content_element_of(data, name_offset, name_len) of
    | ContentHead() => @(content_node, found, hit_count)
    | ContentSkipped() => @(content_node, found, hit_count)
    | ContentStyle() => @(content_node, found, hit_count)
    | ContentHtml() =>
      _scan_nodes(taken | data, bytes, children, top, searched, query, query_len, chapter, content_node, found, hit_count)
    | ContentBody() =>
      _scan_nodes(taken | data, bytes, children, top, searched, query, query_len, chapter, content_node, found, hit_count)
    | ContentBreak() => let val () = _tail_reset() in @(content_node + 1, found, hit_count) end
    | ContentRule() => let val () = _tail_reset() in @(content_node + 1, found, hit_count) end
    | ContentImage() => let val () = _tail_reset() in @(content_node + 1, found, hit_count) end
    | ContentSvgImage() => let val () = _tail_reset() in @(content_node + 1, found, hit_count) end
    | ContentOther() => let
      (* a block ends the text before it and the text after it *)
      val inline = _inline_element(data, name_offset, name_len)
      val () = (if inline then () else _tail_reset())
      val @(next_node, found_after, new_count) = _scan_nodes(taken | data, bytes, children, false, (if annotation then false else searched), query, query_len, chapter, content_node + 1, found, hit_count)
      val () = (if inline then () else _tail_reset())
    in @(next_node, found_after, new_count) end
  end

(* The results list, or its state *)
fn _search_status {text_len:pos | text_len < 256} (text: string text_len): void = ui_text("search-status", text)

(* The hits in a row from the head of the list that are in chapter *)
fun _chapter_run {count:nat} .<count>. (found: !hits(count), chapter: Int): Nat =
  case+ found of
  | hits_nil() => 0
  | @hits_cons(this_chapter, _, _, _, _, _, _, _, _, _, _, rest) => let
      val run = (if this_chapter = chapter then 1 + _chapter_run(rest, chapter) else 0): Nat
      prval () = fold@(found)
    in run end

(* The heading of a chapter's results: its title, and how many of the hits
   are in it ("3 results") *)
fn _hit_heading {chapter:nat} (chapter: int chapter, hits_in_chapter: Nat): void = let
  val @(group_id, group_id_len) = nid_make("search-group", chapter)
  val () = ui_add_n("search-results", group_id, group_id_len, TDiv)
  val @(group_id, group_id_len) = nid_make("search-group", chapter)
  val () = ui_attr_n(group_id, group_id_len, AClass, "grp")
  val @(group_id, group_id_len) = nid_make("search-group", chapter)
  val @(title_id, title_id_len) = nid_make("search-heading", chapter)
  val () = ui_add_nn(group_id, group_id_len, title_id, title_id_len, TSpan)
  val @(label, label_len) = toc_label_of(chapter)
  val @(title_id, title_id_len) = nid_make("search-heading", chapter)
  val () = ui_text_n_buf(title_id, title_id_len, label, label_len)
  val @(group_id, group_id_len) = nid_make("search-group", chapter)
  val @(tally_id, tally_id_len) = nid_make("search-tally", chapter)
  val () = ui_add_nn(group_id, group_id_len, tally_id, tally_id_len, TSpan)
  val @(tally_id, tally_id_len) = nid_make("search-tally", chapter)
  val () = ui_attr_n(tally_id, tally_id_len, AClass, "cnt")
  val tally = $A.alloc<byte>(32)
  val offset = _put(tally, 0, " \xC2\xB7 ")
  val offset = $S.int_to_str(tally, offset, 32, hits_in_chapter)
  val @(tally_id, tally_id_len) = nid_make("search-tally", chapter)
in
  if hits_in_chapter = 1 then let
    val ended = _put(tally, offset, " result")
  in ui_text_n_buf(tally_id, tally_id_len, tally, ended) end
  else let
    val ended = _put(tally, offset, " results")
  in ui_text_n_buf(tally_id, tally_id_len, tally, ended) end
end

(* snippet[from, from + length) as a new array of length + 1 bytes *)
fn _snippet_slice {l:agz}{n:pos}{from,length:nat | from + length <= n; length <= 206}
  (snippet: !$A.arr(byte, l, n), from: int from, length: int length): [slice_location:agz] $A.arr(byte, slice_location, length + 1) = let
  fun copy {source_location,target_location:agz}{source_size,target_size:pos}{start,count:nat | start + count <= source_size; count < target_size}{j:nat | j <= count} .<count - j>.
    (source: !$A.arr(byte, source_location, source_size), start: int start, target: !$A.arr(byte, target_location, target_size), count: int count, j: int j): void =
    if j >= count then ()
    else let val () = $A.set<byte>(target, j, $A.get<byte>(source, start + j)) in copy(source, start, target, count, j + 1) end
  val slice = $A.alloc<byte>(length + 1)
  val () = copy(snippet, from, slice, length, 0)
in slice end

(* One row of the results: a hit, with its text, the match in bold, and its
   place in the book under it (its chapter is the heading above it) *)
fn _hit_row {hit:nat}{l:agz}{n:pos}{snippet_len:nat | snippet_len < n; snippet_len <= 206}{hit_at,hit_len:nat | hit_at + hit_len <= snippet_len}
  (hit: int hit, snippet: !$A.arr(byte, l, n), snippet_len: int snippet_len, hit_at: int hit_at, hit_len: int hit_len, place: locator_kind, number: Int): void = let
  val @(row_id, row_id_len) = nid_make("search-hit", hit)
  val () = ui_btn_n("search-results", row_id, row_id_len, "pi hgo")
  val @(row_id, row_id_len) = nid_make("search-hit", hit)
  val @(text_id, text_id_len) = nid_make("search-hit-text", hit)
  val () = ui_add_nn(row_id, row_id_len, text_id, text_id_len, TSpan)
  val @(text_id, text_id_len) = nid_make("search-hit-text", hit)
  val () = ui_attr_n(text_id, text_id_len, AClass, "snip")
  (* the words before the match, the match, and the words after it *)
  val @(text_id, text_id_len) = nid_make("search-hit-text", hit)
  val @(lead_id, lead_id_len) = nid_make("search-hit-lead", hit)
  val () = ui_add_nn(text_id, text_id_len, lead_id, lead_id_len, TSpan)
  val @(lead_id, lead_id_len) = nid_make("search-hit-lead", hit)
  val () = ui_text_n_buf(lead_id, lead_id_len, _snippet_slice(snippet, 0, hit_at), hit_at)
  val @(text_id, text_id_len) = nid_make("search-hit-text", hit)
  val @(match_id, match_id_len) = nid_make("search-hit-mark", hit)
  val () = ui_add_nn(text_id, text_id_len, match_id, match_id_len, TSpan)
  val @(match_id, match_id_len) = nid_make("search-hit-mark", hit)
  val () = ui_attr_n(match_id, match_id_len, AClass, "mk")
  val @(match_id, match_id_len) = nid_make("search-hit-mark", hit)
  val () = ui_text_n_buf(match_id, match_id_len, _snippet_slice(snippet, hit_at, hit_len), hit_len)
  val @(text_id, text_id_len) = nid_make("search-hit-text", hit)
  val @(trail_id, trail_id_len) = nid_make("search-hit-trail", hit)
  val () = ui_add_nn(text_id, text_id_len, trail_id, trail_id_len, TSpan)
  val @(trail_id, trail_id_len) = nid_make("search-hit-trail", hit)
  val () = ui_text_n_buf(trail_id, trail_id_len, _snippet_slice(snippet, hit_at + hit_len, snippet_len - hit_at - hit_len), snippet_len - hit_at - hit_len)
  (* where in the book it is *)
  val @(row_id, row_id_len) = nid_make("search-hit", hit)
  val @(place_id, place_id_len) = nid_make("search-hit-place", hit)
  val () = ui_add_nn(row_id, row_id_len, place_id, place_id_len, TSpan)
  val @(place_id, place_id_len) = nid_make("search-hit-place", hit)
  val () = ui_attr_n(place_id, place_id_len, AClass, "hstyle")
  val place_text = $A.alloc<byte>(32)
  val place_end = locator_put(place_text, 0, place, number)
  val @(place_id, place_id_len) = nid_make("search-hit-place", hit)
in ui_text_n_buf(place_id, place_id_len, place_text, place_end) end

(* The rows of the hits found, from a hit on, under a heading wherever the chapter
   changes from last *)
fun _hit_rows {count:nat}{hit:nat} .<count>. (found: !hits(count), hit: int hit, last: Int): void =
  case+ found of
  | hits_nil() => ()
  | @hits_cons(chapter, _, _, _, _, snippet, snippet_len, hit_at, hit_len, place, number, rest) => let
      val () = (if chapter >= 0 then let
          val () = (if chapter <> last then _hit_heading(chapter, 1 + _chapter_run(rest, chapter)) else ())
        in _hit_row(hit, snippet, snippet_len, hit_at, hit_len, place, number) end else ())
      val this_chapter = chapter
      val () = _hit_rows(rest, hit + 1, this_chapter)
      prval () = fold@(found)
    in end

(* The search is done: the hits in order, listed *)
fn _search_done (generation: int): void =
  if generation <> !_search_generation then ()
  else (case+ _search_take() of
    | ~SearchNone() => ()
    | ~SearchCell(found, hit_count, query, query_len) => let
        val found = hits_reverse(found, hits_nil())
        val () = ui_clear("search-results")
        val () = _hit_rows(found, 0, ~1)
        val () = (if hit_count = 0 then _search_status("No results")
          else if hit_count = 1 then _search_status("1 result")
          else if hit_count >= HIT_MAX then _search_status("500 results or more")
          else let
            val buf = $A.alloc<byte>(24)
            val offset = $S.int_to_str(buf, 0, 24, hit_count)
            val offset = _put(buf, offset, " results")
          in ui_text_buf("search-status", buf, offset) end)
      in _search_put(SearchCell(found, hit_count, query, query_len)) end)

(* Where a hit is in the book: the page it is on in a fixed-layout book,
   where a spine item is a page, else how far into the book, by the chapters'
   sizes and how far into the chapter's content nodes (total of them) the
   hit's node is *)
fn _hit_locator (chapter: Int, node: Int, total: Int, layout: rendition_layout): @(locator_kind, Int) =
  case+ layout of
  | PrePaginated() => @(ByPage(), chapter + 1)
  | Reflowable() => let
      val @(size_before, chapter_size, book_size) = book_weights(book_serial(), chapter)
      val within = (if total > 0 then _clamp1000(node * 1000 / total) else 0): [within:nat | within <= 1000] int within
    in @(ByPercent(), _thousandth(size_before + _of_thousandth(within, chapter_size), book_size)) end

(* The first fresh hits of the list (the latest found) take their place in the book *)
fun _hits_locate {count:nat} .<count>. (found: !hits(count), fresh: Int, chapter: Int, total: Int, layout: rendition_layout): void =
  if fresh <= 0 then ()
  else (case+ found of
    | hits_nil() => ()
    | @hits_cons(_, node, _, _, _, _, _, _, _, place, number, rest) => let
        val @(found_kind, found_number) = _hit_locator(chapter, node, total, layout)
        val () = place := found_kind
        val () = number := found_number
        val () = _hits_locate(rest, fresh - 1, chapter, total, layout)
        prval () = fold@(found)
      in end)

(* The hits of the chapter data[0, n) (the chapter given), added *)
fn _search_add {l:agz}{n:pos}{cs:$A.cells}{tree_size:nat}
  (taken: TEXT_TAKEN(cs, n) | data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), nodes: !$X.xml_node_list(n, tree_size), chapter: Int, layout: rendition_layout): void =
  case+ _search_take() of
  | ~SearchNone() => ()
  | ~SearchCell(found, hit_count, query, query_len) => let
      val () = _tail_begin()
      val @(total_nodes, found_after, count_after) = _scan_nodes(taken | data, bytes, nodes, true, true, query, query_len, chapter, 0, found, hit_count)
      val () = _tail_end()
      val () = _hits_locate(found_after, count_after - hit_count, chapter, total_nodes, layout)
    in _search_put(SearchCell(found_after, count_after, query, query_len)) end

fn _search_add_if {l:agz}{n:pos}{cs:$A.cells}{tree_size:nat}
  (taken: TEXT_TAKEN(cs, n) | generation: int, data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), nodes: !$X.xml_node_list(n, tree_size), chapter: Int, layout: rendition_layout): void =
  if generation = !_search_generation then _search_add(taken | data, bytes, nodes, chapter, layout) else ()

fn _search_full (): bool =
  case+ _search_take() of
  | ~SearchNone() => true
  | ~SearchCell(found, hit_count, query, query_len) => let
      val full = hit_count >= HIT_MAX
      val () = _search_put(SearchCell(found, hit_count, query, query_len))
    in full end

(* Searches chapters chapter to chapter_count - 1 of book serial, one after another, while
   search generation is the latest *)
fun _search_chapters {chapter,chapter_count:nat} .<max(chapter_count - chapter, 0)>. (serial: int, chapter: int chapter, chapter_count: int chapter_count, generation: int): void =
  if generation <> !_search_generation then ()
  else if chapter >= chapter_count then _search_done(generation)
  else if _search_full() then _search_done(generation)
  else (case+ book_chapter_get(serial, chapter) of
    | ~ChaptersUnknown() => _search_done(generation)
    | ~ChapterNone(_) => _search_chapters(serial, chapter + 1, chapter_count, generation)
    | ~ChapterGot(file_size, chapter_start, compressed_size, method, _, _, _, layout, _) =>
      (case+ piece_new(compressed_size) of
       | ~NoPiece() => _search_chapters(serial, chapter + 1, chapter_count, generation)
       | ~Piece(compressed_owner, compressed) => let
           val _ = book_read(serial, file_size, chapter_start, compressed, compressed_size)
         in
          (* one task for each chapter, as the platform's decompress gave one (#849, async-yield), then the inflate in steps of a few blocks
             with the timer between them (#1301); the walk is in the continuation, so the proof never crosses a task. A search that a newer one
             superseded frees the state and the entry and walks nothing *)
          $P.finish<text_either>($P.and_then<Int><text_either>($P.vow($TM.timer_set(0)), llam(_) => let
              val (compressed_length, compressed_lent | compressed_barr) = $A.barr_of_arrx(compressed)
            in _text_stepped(compressed_length, compressed_lent | WatchSearch(), generation, compressed_owner, compressed_barr, compressed_size, method) end),
            llam(either) => let
           (* the entry's bytes are taken with the proofs the walks take (#849); an entry of over 1048576 bytes is taken whole too (arena-text) *)
           val () = (case+ either of
             | ~TextEither(taken, _, _ | text_array_owner, xhtml, xhtml_size, _) => let
                 val @(xhtml_frozen, xhtml_cells) = $A.barr_freeze(xhtml)
                 val xhtml_bytes = $A.cborrow_view(xhtml_frozen, xhtml_cells)
                 val nodes = xhtml_parse(xhtml_bytes, xhtml_size)
                 val () = _search_add_if(taken | generation, xhtml_bytes, xhtml_cells, nodes, chapter, layout)
                 val () = $X.free_nodes(nodes)
                 val () = $A.cborrow_view_drop(xhtml_frozen, xhtml_bytes)
                 val () = $A.cborrow_drop(xhtml_frozen, xhtml_cells)
               in text_give_back(text_array_owner, $A.barr_thaw(xhtml_frozen)) end
             | ~TextEitherNone() => ()
             | ~TextEitherNoRoom() => ())
         in _search_chapters(serial, chapter + 1, chapter_count, generation) end)
         end))

(* The pass that counts the content nodes of the chapters that hold annotations (#525) is stopped by a newer pass (_places_generation, above) *)

(* Counts the content nodes of the chapter data[0, n), as render and a search number them *)
fn _count_nodes {data_location:agz}{n:pos}{cs:$A.cells}{tree_size:nat}
  (taken: TEXT_TAKEN(cs, n) | data: !$A.borrow(byte, data_location, n), bytes: !$A.cborrow(data_location, n, cs), nodes: !$X.xml_node_list(n, tree_size)): Nat = let
  val query = $A.alloc<byte>(1)
  val () = _tail_begin()
  val @(total, found, _) = _scan_nodes(taken | data, bytes, nodes, true, false, query, 1, 0, 0, hits_nil(), 0)
  val () = _tail_end()
  val () = hits_free(found)
  val () = $A.free<byte>(query)
in total end

(* Counts the chapters that hold an annotation after chapter after (from 0; -1 to start), one after another *)
fun _places_chapters {after:int | after >= ~1}{bound:nat} .<max(bound - after, 0)>.
  (serial: int, after: int after, bound: int bound, generation: int): void =
  if generation <> !_places_generation then ()
  else let
    val chapter = annot_chapter_after(after)
  in
    (* a chapter at or past the count (an annotation of a lost one) ends the pass *)
    if chapter < 0 then ()
    else if chapter <= after then ()
    else if chapter >= bound then ()
    else (case+ book_chapter_get(serial, chapter) of
      | ~ChaptersUnknown() => ()
      | ~ChapterNone(_) => _places_chapters(serial, chapter, bound, generation)
      | ~ChapterGot(file_size, chapter_start, compressed_size, method, _, _, _, _, _) =>
        (case+ piece_new(compressed_size) of
         | ~NoPiece() => _places_chapters(serial, chapter, bound, generation)
         | ~Piece(compressed_owner, compressed) => let
             val _ = book_read(serial, file_size, chapter_start, compressed, compressed_size)
           in
            (* one task for each chapter, as the search's is (#849, async-yield), the inflate in steps as the search's (#1301) *)
            $P.finish<text_either>($P.and_then<Int><text_either>($P.vow($TM.timer_set(0)), llam(_) => let
                val (compressed_length, compressed_lent | compressed_barr) = $A.barr_of_arrx(compressed)
              in _text_stepped(compressed_length, compressed_lent | WatchPlaces(), generation, compressed_owner, compressed_barr, compressed_size, method) end),
              llam(either) => let
             val () = (case+ either of
               | ~TextEither(taken, _, _ | text_array_owner, xhtml, xhtml_size, _) => let
                   val @(xhtml_frozen, xhtml_cells) = $A.barr_freeze(xhtml)
                   val xhtml_bytes = $A.cborrow_view(xhtml_frozen, xhtml_cells)
                   val nodes = xhtml_parse(xhtml_bytes, xhtml_size)
                   val total = _count_nodes(taken | xhtml_bytes, xhtml_cells, nodes)
                   val () = (if generation = !_places_generation then annot_total_set(serial, chapter, total) else ())
                   val () = $X.free_nodes(nodes)
                   val () = $A.cborrow_view_drop(xhtml_frozen, xhtml_bytes)
                   val () = $A.cborrow_drop(xhtml_frozen, xhtml_cells)
                 in text_give_back(text_array_owner, $A.barr_thaw(xhtml_frozen)) end
               | ~TextEitherNone() => ()
               | ~TextEitherNoRoom() => ())
           in _places_chapters(serial, chapter, bound, generation) end)
           end))
  end

(* The annotations list was drawn: each annotation's place in the book is
   found by counting the nodes of its chapter. A fixed-layout book needs
   none (a spine item is a page, which the chapter's heading says) *)
#pub fn reader_annotation_places (): void

implement reader_annotation_places () = let
  val serial = book_serial()
in
  if book_fixed(serial) then ()
  else let
    val () = !_places_generation := !_places_generation + 1
  in _places_chapters(serial, ~1, _chapters_in_hand(), !_places_generation) end
end

(* query[0, query_len) in lower case, in a new array *)
fun _lower_into {query_location,lower_location:agz}{query_size,lower_size:pos}{query_len:nat | query_len <= query_size; query_len <= lower_size}{i:nat | i <= query_len} .<query_len - i>.
  (query: !$A.arr(byte, query_location, query_size), lower: !$A.arr(byte, lower_location, lower_size), query_len: int query_len, i: int i): void =
  if i >= query_len then ()
  else let
    val () = $A.set<byte>(lower, i, $A.int2byte($AR.low_byte(_lower(byte2int0($A.get<byte>(query, i))))))
  in _lower_into(query, lower, query_len, i + 1) end

(* ============================================================
   Public API
   ============================================================ *)

#pub fun apply_diff_list(diffs: $W.diff_list): void
implement apply_diff_list(diffs) = _apply_diff_list(diffs)

#pub fun apply_diff(diff: $W.diff): void
implement apply_diff(diff) = _apply_diff(diff)


#pub fun measure_pagination(): void
implement measure_pagination() = _measure_pagination()

(* A drag held across: one the way a turn on goes has the page it would turn to in the page first, as the turn has (_reader_moved), so that on the
   last page so far the chapter's next is beneath it (keyword: render-slice, quire#1604) *)
fn _drag_hold (shift: int): void = let
  val slide = (if shift < 0 then SlideLeft() else SlideRight()): slide
  val on = (if shift = 0 then false else _slide_same(slide, _slide_of(TurnOn()))): bool
  val () = (if on then (case+ reading_get() of @(page, _, _, _) => _pages_reach(page + 1)) else ())
in _turn_hold(shift) end

(* A drag across the page, shift px to the right of where it started:
   the page being left follows the finger, over the page it would turn
   to (a committed drag turns the page, page_next or page_prev, going
   on from there; reader_pan_back puts it back) *)
#pub fun reader_pan(shift: int): void

implement reader_pan(shift) =
  (* down the page (scrolled, or set vertically), a drag across moves
     nothing: a committed drag turns the page *)
  case+ _page_axis() of
  | Down() => ()
  | AcrossBack() => _drag_hold(shift)
  | Across() => _drag_hold(shift)

(* A drag let go without a turn (cancelled, or not across): the page
   being left goes back over the page *)
#pub fun reader_pan_back(): void
implement reader_pan_back() = _turn_return()

(* Any turn ends at once, the page showing its place (the book closed) *)
(* The book closed: any turn ends, and the copy kept for turns goes *)
#pub fun reader_turn_settle(): void
implement reader_turn_settle() = let
  val () = _turn_settle()
in _copy_drop() end

(* The scroll is a move (keyword: reader-moved): it has moved the place already, in the layout drawn, so a relayout that
   waits keeps the node now at the top of the screen (what _place_kept hands it as the place kept by a node), not the page and
   node of the screen left. Only where the scroll is a move: a scroll the page made itself, or one a resize caused, is no move,
   and the node kept stays (reader_scrolled finds it at _scroll_set and goes no further). _anchor_now measures the page
   itself *)
fn _scrolled_to_node (): void = if !_relayout_wait <> 0 then !_anchor_kept := _anchor_now() else ()

(* The page was scrolled (by a finger, the wheel, or a key the browser
   takes): scrolled, the place follows the screenful now shown *)
#pub fn reader_scrolled (): void

implement reader_scrolled () = let
  val by_hand = !_scroll_by_hand
  val () = !_scroll_by_hand := false
in
  if ~_scrolled() then ()
  else case+ reading_get() of
  | @(page, page_count, chapter, chapter_count) => let
      val top = _scroll_top(page)
    in
      (* a scroll the page itself made is where it put it, no move: a page shown, or the browser keeping the screen's
         first line in its node as the area changed (scroll anchoring; reader_relayout_later reads where it put the page,
         keyword: reader-moved, quire#1347) *)
      if top - !_scroll_set <= 2 && !_scroll_set - top <= 2 then ()
      (* the area changed and its resize has not come yet (no relayout waits, the page is not laid out as shown; no other
         state gives both while the reader is shown): a rest that runs before the frame that brings the resize finds the
         page laid out at the new size, and its screen counted by the layout before is paragraphs away from where it is
         (keyword: reader-moved, quire#1355). A scroll the browser made (its anchoring) is the page's own *)
      else if !_relayout_wait = 0 && ~_laid_as_shown() then
        (if ~by_hand then !_scroll_set := top
        (* and a scroll of the reader's is a move, kept by the node now at the top of the screen for the relayout the
           resize brings, as _scrolled_to_node keeps it while one waits *)
        else let
          val () = !_scroll_set := top
        in
          case+ _reader_moved(~1, 0) of
          | ~OtherBook() => ()
          | ~OwnPlace(_) => let
              val () = !_dating := true
            in !_anchor_kept := _anchor_now() end
        end)
      else let
        val () = _measure_literal("page")
        val bottom = $DR.get_measure_scroll_h() - $DR.get_measure_h()
        val screen = _screen_at(top, bottom, page_count)
      in
        if screen = page then let
          (* a hand scroll within the screenful: the place is the node now at
             the top of what is seen, not the screenful's first (#485) *)
          val () = !_scroll_set := top
          val () = _scrolled_to_node()
        in
          case+ _reader_moved(~1, 0) of
          | ~OtherBook() => ()
          | ~OwnPlace(_) => let
              val () = _record_position()
            in ruler_page_shown(_ruler_view()) end
        end
        (* the reader moved (keyword: reader-moved): the place is the screen scrolled to, and a relayout that waits is done
           by _reader_moved, which keeps it by the node at the top of that screen; its measures here are of the layout
           before, so when one was done the screen is not shown by them *)
        else let
          val waiting = (!_relayout_wait <> 0): bool
          val () = _scrolled_to_node()
          val moved = _reader_moved(~1, screen - page)
          val () = !_dating := true
        in
          case+ moved of
          | ~OtherBook() => ()
          | ~OwnPlace(_) =>
            if waiting then ()
            else let
              val () = !_scroll_set := top
            in _place_shown(screen, page_count, chapter, chapter_count) end
        end
      end
    end
end

(* A scroll of the page has come (its rest is 150 ms on): scrolled, one that finds the page elsewhere than _scroll_set is
   the reader's, which a change of the area before its rest must not take for the page's own (keyword: reader-moved,
   quire#1347); the browser's scroll at a change (its anchoring) finds the page where reader_relayout_later read it. A
   scroll of the reader's made in the very frame of the change has had no event yet, so the change reads the page with it
   and that one frame's scroll is taken for the page's own; a scroll that goes on comes again a frame later, elsewhere *)
#pub fn reader_scroll_seen (): void

implement reader_scroll_seen () =
  if ~_scrolled() then ()
  else case+ reading_get() of
  | @(page, _, _, _) => let
      val top = _scroll_top(page)
    in if top - !_scroll_set <= 2 && !_scroll_set - top <= 2 then () else !_scroll_by_hand := true end

(* The reader turns the page on or back. Reading on from where a jump
   landed keeps that place: the positions jumped from are forgotten, and
   the back button goes *)
#pub fun page_next(): void
implement page_next() = let
  val () = hint_hide(ActPageTurn())
  val () = reader_back_rest()
in case+ _reader_moved(~1, 1) of ~OwnPlace(own) => _page_next(own) | ~OtherBook() => () end

#pub fun page_prev(): void
implement page_prev() = let
  val () = hint_hide(ActPageTurn())
  val () = reader_back_rest()
in case+ _reader_moved(~1, ~1) of ~OwnPlace(own) => _page_previous(own) | ~OtherBook() => () end

(* The chapter before (direction -1) or after (1) the one shown, from its
   first page; nothing when there is none *)
#pub fun reader_chapter_step (direction: Int): void
implement reader_chapter_step (direction) = let
  val () = hint_hide(ActPageTurn())
  val () = reader_back_rest()
in
  case+ reading_get() of
  | @(_, _, chapter, chapter_count) => let
      val target = chapter - 1 + direction
    in
      if target >= 0 then (if target < chapter_count then let
          val () = !_dating := true
        in case+ _place_ask(FromPage()) of ~OwnPlace(own) => _jump_checked(_goto(own, target, 0, ~1)) | ~OtherBook() => () end else ())
      else ()
    end
end









(* Loads a chapter and shows a page of it (the last for -1), or the
   page of content node anchor when anchor >= 0 *)
#pub fun reader_goto (chapter: Int, page: Int, anchor: Int): $P.promise(load_outcome, $P.Chained)
implement reader_goto (chapter, page, anchor) = let
  (* the reader's move (the narration going on into the next chapter) *)
  val () = !_dating := true
in
  case+ _place_ask(FromPage()) of
  | ~OwnPlace(own) => _goto(own, chapter, page, anchor)
  | ~OtherBook() => $P.ret<load_outcome>(ChapterSuperseded())
end

(* The book's chapters, contents and fonts made ready without showing a
   chapter, as a first load does; the promise resolves with 1 when they
   are, else 0 *)
fn _book_prepare (): $P.promise(int, $P.Chained) = let
  val serial = book_serial()
in
  case+ book_chapter_get(serial, 0) of
  | ~ChaptersUnknown() =>
    $P.and_then<spine_built><int>(_book_parts(serial), llam(built) => $P.ret<int>(case+ built of SpineNotBuilt() => 0 | SpineBuilt() => 1))
  | ~ChapterNone(_) => $P.ret<int>(1)
  | ~ChapterGot(_, _, _, _, _, _, _, _, _) => $P.ret<int>(1)
end

(* The book in the page is left: its loads are superseded from now on, not only once the next book's first chapter is asked for, so what they
   end as is not said, or gone to, and what they read is not the page's (keyword: load-superseded, late-file, quire#1538, quire#1552) *)
fn _page_left (): void = let
  val () = !_place_asked := !_place_asked + 1
  (* nothing is owed to the page left (keyword: spread-in-place) *)
  val () = !_facing_owed := false
  (* nor is a jump made in it under way in the next (keyword: landing) *)
  val () = !_jump_goal := _goal_nowhere()
  val () = !_jump_goal_before := _goal_nowhere()
  val () = _chapter_leave()
in !_shown_generation := _load_begin() end

(* Whether the page is the book opened's: a book that was in the page and is opened again keeps its page (a page turned in it is shown), another
   book's page is the one before until a load shows the first chapter (keyword: load-superseded, quire#1573) *)
#pub fun reader_book_shown (): bool
implement reader_book_shown () = _page_of_book()

(* The book in the page is left, for another or for the library: so are the openings before it, whose next number is answered (quire#1541) *)
fn _book_left (): int = let
  val number = opening_next()
  val () = _page_left()
in number end

(* A book is being opened: the opening's number (opening_stands) *)
#pub fn reader_opening (): int
implement reader_opening () = _book_left()

(* The book is closed: its media stop and their URLs are revoked, and nothing still being read makes another *)
#pub fn reader_closing (): void
implement reader_closing () = let
  (* ignored: no opening has this number, so none stands *)
  val _ = _book_left()
  val () = reader_media_pause()
in _media_forget() end

(* The annotations just read, shown in the page the reader went to while they were: it was made without them. One still being put in the page
   shows them itself when it is whole (_chapter_whole), and so does one still being loaded, a part whose
   rest was given up among them (keyword: load-superseded, quire#1541) *)
fn _annotations_late (): void =
  if ~_page_of_book() then ()
  else if _part_only() then annot_star()
  else let
    val () = annot_chapter_shown(!_content_count)
    val () = annot_marks()
  in annot_star() end

(* A book opened at the place it was left (as reader_goto shows it):
   showing it there is no move of the reader's, so it is not dated. A
   book never read (unread: no move, no minute) opens where it says
   reading starts (its landmarks' bodymatter, or its guide's text), else
   at its first chapter. asked is reader_book_in_hand's count as the book came into the book cell: a place asked for since is the one gone to
   (keyword: load-superseded, quire#1541) *)
#pub fun reader_open_at (asked: int, chapter: Int, page: Int, pages: Int, anchor: Int, unread: bool): $P.promise(load_outcome, $P.Chained)
implement reader_open_at (asked, chapter, page, pages, anchor, unread) = let
  val () = _lists_again()
in
  if asked <> !_place_asked then let val () = _annotations_late() in $P.ret<load_outcome>(ChapterSuperseded()) end
  else let
  val () = !_dating := false
  val () = !_dated_chapter := chapter
  val () = !_dated_page := page
  val () = !_dated_pages := pages
  (* a book opened is laid out anew: its annotations were just loaded, which the inputs held do not name (keyword: layout-held) *)
  val () = _held_drop()
  val serial = book_serial()
in
  if unread then
    $P.and_then<int><load_outcome>(_book_prepare(), llam(_) =>
      if asked <> !_place_asked then $P.ret<load_outcome>(ChapterSuperseded())
      else case+ _place_of_kept() of
      | ~OtherBook() => $P.ret<load_outcome>(ChapterSuperseded())
      | ~OwnPlace(own) => (case+ toc_start_dest(serial) of
        | ~TocNoDest() => _goto(own, chapter, page, anchor)
        | ~TocDest(start_chapter, fragment, fragment_len) => _goto_fragment(own, start_chapter, fragment, fragment_len)))
  else case+ _place_of_kept() of
    | ~OtherBook() => $P.ret<load_outcome>(ChapterSuperseded())
    | ~OwnPlace(own) => _goto(own, chapter, page, anchor)
end
end

(* Jumps to a row of the contents list, remembering where the reader
   was; whether the row leads anywhere (an entry with no href, or one
   outside the book, does not: nothing moves) *)
#pub fun reader_goto_entry (row: Int): bool
implement reader_goto_entry (row) =
  case+ toc_dest_of(row) of
  | ~TocNoDest() => false
  | ~TocDest(chapter, fragment, fragment_len) => let
      val () = _jump_to_fragment(FromBook(), chapter, fragment, fragment_len)
    in true end

(* Goes to a print page, remembering where the reader was; whether it
   leads anywhere *)
#pub fun reader_goto_page (print_page: Int): bool
implement reader_goto_page (print_page) =
  case+ toc_page_dest_of(print_page) of
  | ~TocNoDest() => false
  | ~TocDest(chapter, fragment, fragment_len) => let
      val () = _jump_to_fragment(FromBook(), chapter, fragment, fragment_len)
    in true end

(* Jumps to a page of a chapter (the page of content node anchor, when
   it is not -1) of the book in hand, remembering where the reader was *)
#pub fun reader_jump_to (chapter: Int, page: Int, anchor: Int): void
implement reader_jump_to (chapter, page, anchor) =
  case+ _jump_asked(FromBook()) of ~OwnPlace(own) => _jump_checked(_goto(own, chapter, page, anchor)) | ~OtherBook() => ()

(* The back button: to the position last jumped away from *)
#pub fun reader_back (): void
implement reader_back () = _pop_position()

(* Forgets the positions jumped from, and the back button goes: a book
   is opened or closed *)
#pub fun reader_stack_clear (): void
implement reader_stack_clear () = let
  (* the reader acted: its moves are dated *)
  val () = !_dating := true
in _ps_put(PsHidden()) end

(* The back button goes (a page was turned, the bars came up), the
   positions jumped from are kept: Contents offers the way back (#384) *)
#pub fun reader_back_rest (): void
implement reader_back_rest () = let
  val () = !_dating := true
  val cell = _ps_take()
in
  case+ cell of
  | ~PsHidden() => _ps_put(PsHidden())
  | ~PsKept(positions) => _ps_put(PsKept(positions))
  | ~PsShown(_ | _, positions) => _ps_put(PsKept(positions))
end

(* The Contents row for the position last jumped from, "Back to <chapter>
   · page N"; hidden when there is none *)
fun _back_row_set {count:nat} .<count>. (positions: !pstack(count)): void =
  case+ positions of
  | ps_nil() => ui_show("contents-back", false)
  | @ps_cons(chapter, page, _, _) =>
    if chapter < 0 then let
      prval () = fold@(positions)
    in ui_show("contents-back", false) end
    else let
      val @(label, label_len) = toc_label_of(chapter)
      val buf = $A.alloc<byte>(256)
      val offset = _put(buf, 0, "Back to ")
      val offset = bytes_put(label, label_len, buf, offset)
      val offset = _put(buf, offset, " \xC2\xB7 page ")
      val offset = $S.int_to_str(buf, offset, 256, (if page >= 0 then page + 1 else 1): Nat)
      val () = $A.free<byte>(label)
      val () = ui_text_buf("contents-back", buf, offset)
      prval () = fold@(positions)
    in ui_show("contents-back", true) end

(* Contents opened: the way back from the jumps, while there is a position
   to go back to, past the button's seconds *)
#pub fun reader_back_row (): void
implement reader_back_row () = let
  val cell = _ps_take()
in
  case+ cell of
  | ~PsHidden() => let
      val () = ui_show("contents-back", false)
    in _ps_put(PsHidden()) end
  | ~PsKept(positions) => let
      val () = _back_row_set(positions)
    in _ps_put(PsKept(positions)) end
  | ~PsShown(armed | timeout, positions) => let
      val () = _back_row_set(positions)
    in _ps_put(PsShown(armed | timeout, positions)) end
end

(* A book opened: its first page is read from now, so the first turn
   counts the minutes since. Back in the library, nothing is being read
   until the next book opens. *)
#pub fn reader_timer_start (): void
implement reader_timer_start () = !_speed_last_minute := $TM.epoch_minutes()

#pub fn reader_timer_stop (): void
implement reader_timer_stop () = let
  (* the book is closed: its layout settles no more, and the position it
     was left with stays (#448) *)
  val () = !_settle_generation := !_settle_generation + 1
  val () = !_settling := false
in !_speed_last_minute := ~1 end

(* The scrubber dragged to x: the thumb there, and the title of the
   chapter there in its tip *)
#pub fun reader_scrub_preview (x: Int): void
implement reader_scrub_preview (x) = let
  val thousandth = _track_at(x)
  val () = _scrub_at(thousandth, thousandth > 0)
  val () = ui_place("scrubber-tip", PLeft, _drawn_at(thousandth))
  val () = (case+ reading_get() of
    | @(_, _, _, chapter_count) => let
        val @(chapter, _) = _chapter_at(thousandth, 0, chapter_count)
      in toc_title_in("scrubber-tip", chapter) end)
in ui_show("scrubber-tip", true) end

(* The scrubber let go at x: to that place in the book, remembering
   where the reader was *)
#pub fun reader_scrub_go (x: Int): void
implement reader_scrub_go (x) = let
  val thousandth = _track_at(x)
  val () = ui_show("scrubber-tip", false)
in
  case+ reading_get() of
  | @(_, _, _, chapter_count) => let
      val @(chapter, chapter_thousandth) = _chapter_at(thousandth, 0, chapter_count)
    in case+ _jump_asked(FromPage()) of ~OwnPlace(own) => _jump_checked(_goto_part(own, chapter, chapter_thousandth)) | ~OtherBook() => () end
end

(* Stores where the reader is *)
(* Whether the page just shown is still settling after a book opened (its place
   is not final: leaving now records the first page, keyword: handed-intent) *)
#pub fun reader_settling (): bool
implement reader_settling () = !_settling

(* The promise of the landing of the jump under way (the latest): it resolves once its page is shown, or the jump failed and
   the page left is shown again; at once when none is under way. What goes on by itself into the next chapter (the narration, read
   aloud) and is superseded goes on from that page (keyword: load-superseded) *)
#pub fun reader_jump_landed (): $P.promise(Int, $P.Chained)
implement reader_jump_landed () = let
  val @(landed, waiting) = $P.create<int>()
  val () = (if !_jump_open then _landing_put(LandingWaiter(waiting, _landing_take())) else $P.resolve<int>(waiting, 0))
in
  (* the page is shown in the task the jump lands in: a timer's status carries nothing *)
  $P.and_then<int><Int>($P.vow(landed), llam(_) => $P.vow($TM.timer_set(0)))
end

#pub fun reader_save (): void
implement reader_save () = _record_position()

(* The content node at the top of the page shown, or -1 *)
#pub fun reader_anchor (): Int
implement reader_anchor () = _anchor_now()

(* The link covering a content node: none; one within the book (its
   chapter, whether it is a note's reference, and its fragment); or one
   out of the book, which the browser opens *)
datavtype link_found =
  | NoLink of ()
  | {l:agz}{fragment_len:nat} InBook of (Int, bool, $A.arr(byte, l, fragment_len + 1), int fragment_len)
  | {l:agz}{url_len:nat | url_len <= 2048} OutOfBook of ($A.arr(byte, l, url_len + 1), int url_len)

fun _link_find {count:nat} .<count>. (entries: !links(count), node: int): link_found =
  case+ entries of
  | links_nil() => NoLink()
  | @links_cons(first_node, end_node, chapter, fragment, fragment_len, note, rest) =>
    if (if first_node <= node then node < end_node else false) then let
      val found_chapter = chapter
      val found_note = note
      val copy = $A.alloc<byte>(fragment_len + 1)
      val () = _fragment_duplicate(fragment, copy, fragment_len + 1, 0)
      val copy_len = fragment_len
      prval () = fold@(entries)
    in
      if found_chapter < 0 then OutOfBook(copy, copy_len)
      else InBook(found_chapter, found_note, copy, copy_len)
    end
    else let
      val found = _link_find(rest, node)
      prval () = fold@(entries)
    in found end

(* The little-endian int at buf[at, at + 4) *)
fn _int32_at {l:agz}{n:pos}{at:nat | at + 4 <= n} (buf: !$A.arr(byte, l, n), at: int at): Int = let
  val byte0 = $AR.low_byte(byte2int0($A.get<byte>(buf, at)))
  val byte1 = $AR.low_byte(byte2int0($A.get<byte>(buf, at + 1)))
  val byte2 = $AR.low_byte(byte2int0($A.get<byte>(buf, at + 2)))
  val byte3 = $AR.low_byte(byte2int0($A.get<byte>(buf, at + 3)))
  val high = (if byte3 < 128 then byte3 else byte3 - 256): [high:int | ~128 <= high; high < 128] int high
in byte0 + byte1 * 256 + byte2 * 65536 + high * 16777216 end

(* Reads the reading speed kept under "spd" *)
#pub fun reader_speed_load (): $P.promise(int, $P.Chained)
implement reader_speed_load () = let
  val @(key_frozen, key_bytes) = $A.freeze<byte>(_speed_key())
  val stored = $KV.kv_get(key_bytes, 3)
  val () = release_bytes(key_frozen, key_bytes)
in
  $P.and_then<$KV.kv_lookup><int>(stored, llam(found) =>
    case+ kv_lookup_bytes(found) of
    | ~NothingStored() => $P.ret<int>(0)
    (* the default speed this session, and the one learned is kept *)
    | ~StoredUnreadable() => let val () = storage_unreadable(ReadingSpeedRecord()) in $P.ret<int>(0) end
    | ~StoredBytes(data, data_len) =>
      if data_len < 8 then let val () = $A.free<byte>(data) in $P.ret<int>(0) end
      else let
        val minutes = _int32_at(data, 0)
        val pages = _int32_at(data, 4)
        val () = $A.free<byte>(data)
        (* only a plausible count: both at least 0, the pages at most 2000 *)
        val () = (if minutes >= 0 then (if pages >= 0 then (if pages <= 2000 then let
            val () = !_speed_minutes := minutes
          in !_speed_pages := pages end else ()) else ()) else ())
      in $P.ret<int>(0) end)
end

(* ============================================================
   Notes: a note's reference opens the note over the page
   ============================================================ *)

(* The note shown over the page: its chapter and fragment, for "Go to
   note" *)
datavtype note_target =
  | {l:agz}{fragment_len:nat | fragment_len <= 200} NoteTarget of (Int, $A.arr(byte, l, fragment_len + 1), int fragment_len)
  | NoNoteTarget of ()

val _note_target = ref<note_target>(NoNoteTarget())

fn _note_target_put (target: note_target): void = let
  var cell: note_target = target
  val () = ref_exch_elt<note_target>(_note_target, cell)
in case+ cell of ~NoteTarget(_, fragment, _) => $A.free<byte>(fragment) | ~NoNoteTarget() => () end

fn _note_target_take (): note_target = let
  var cell: note_target = NoNoteTarget()
  val () = ref_exch_elt<note_target>(_note_target, cell)
in cell end

stadef NOTE_CAPACITY = 4096
macdef _NOTE_CAPACITY = 4096

(* buf[at, end_at) := data[offset + i, offset + text_len) with runs of white space made one
   space, and none first; at most NOTE_CAPACITY - 1 bytes in all *)
fun _note_put {data_location,note_location:agz}{data_size:pos}{offset,text_len:nat | offset + text_len <= data_size}{i:nat | i <= text_len}{at:nat | at <= NOTE_CAPACITY} .<text_len - i>.
  (data: !$A.borrow(byte, data_location, data_size), offset: int offset, text_len: int text_len, i: int i,
   buf: !$A.arr(byte, note_location, NOTE_CAPACITY), at: int at): [end_at:nat | end_at <= NOTE_CAPACITY] int end_at =
  if i >= text_len then at
  else if at >= _NOTE_CAPACITY - 1 then at
  else let
    val char_code = byte2int0($A.read<byte>(data, offset + i))
  in
    if char_code = 32 || char_code = 9 || char_code = 10 || char_code = 13 then
      (if at = 0 then _note_put(data, offset, text_len, i + 1, buf, at)
       else if byte2int0($A.get<byte>(buf, at - 1)) = 32 then _note_put(data, offset, text_len, i + 1, buf, at)
       else let val () = $A.set<byte>(buf, at, $A.int2byte(32)) in _note_put(data, offset, text_len, i + 1, buf, at + 1) end)
    else let
      val () = $A.set<byte>(buf, at, $A.read<byte>(data, offset + i))
    in _note_put(data, offset, text_len, i + 1, buf, at + 1) end
  end

(* A space at buf[at], unless the text so far ends in one: where a block
   of the note ends *)
fn _note_break {l:agz}{at:nat | at <= NOTE_CAPACITY} (buf: !$A.arr(byte, l, NOTE_CAPACITY), at: int at): [end_at:nat | end_at <= NOTE_CAPACITY] int end_at =
  if at = 0 then at
  else if at >= _NOTE_CAPACITY - 1 then at
  else if byte2int0($A.get<byte>(buf, at - 1)) = 32 then at
  else let val () = $A.set<byte>(buf, at, $A.int2byte(32)) in at + 1 end

(* Whether an element is a block (or a line break), where a note's text
   goes on after a space: an inline element's end is no break, so "cites"
   and a reference "3" and the "." after it are not pulled apart *)
fn _note_block {l:agz}{n:pos}{name_offset,name_len:nat | name_offset + name_len <= n}
  (data: !$A.borrow(byte, l, n), name_offset: int name_offset, name_len: int name_len): bool = let
  var _t_p = @[char][1]('p')
  var _t_div = @[char][3]('d', 'i', 'v')
  var _t_li = @[char][2]('l', 'i')
  var _t_ul = @[char][2]('u', 'l')
  var _t_ol = @[char][2]('o', 'l')
  var _t_dl = @[char][2]('d', 'l')
  var _t_dt = @[char][2]('d', 't')
  var _t_dd = @[char][2]('d', 'd')
  var _t_aside = @[char][5]('a', 's', 'i', 'd', 'e')
  var _t_section = @[char][7]('s', 'e', 'c', 't', 'i', 'o', 'n')
  var _t_blockquote = @[char][10]('b', 'l', 'o', 'c', 'k', 'q', 'u', 'o', 't', 'e')
  var _t_pre = @[char][3]('p', 'r', 'e')
  var _t_br = @[char][2]('b', 'r')
  var _t_hr = @[char][2]('h', 'r')
  var _t_tr = @[char][2]('t', 'r')
  var _t_td = @[char][2]('t', 'd')
  var _t_th = @[char][2]('t', 'h')
  var _t_table = @[char][5]('t', 'a', 'b', 'l', 'e')
  var _t_figure = @[char][6]('f', 'i', 'g', 'u', 'r', 'e')
  var _t_figcaption = @[char][10]('f', 'i', 'g', 'c', 'a', 'p', 't', 'i', 'o', 'n')
  var _t_article = @[char][7]('a', 'r', 't', 'i', 'c', 'l', 'e')
  var _t_h1 = @[char][2]('h', '1')
  var _t_h2 = @[char][2]('h', '2')
  var _t_h3 = @[char][2]('h', '3')
  var _t_h4 = @[char][2]('h', '4')
  var _t_h5 = @[char][2]('h', '5')
  var _t_h6 = @[char][2]('h', '6')
in
  if xml_name_eq(data, name_offset, name_len, _t_p, 1) then true
  else if xml_name_eq(data, name_offset, name_len, _t_div, 3) then true
  else if xml_name_eq(data, name_offset, name_len, _t_li, 2) then true
  else if xml_name_eq(data, name_offset, name_len, _t_ul, 2) then true
  else if xml_name_eq(data, name_offset, name_len, _t_ol, 2) then true
  else if xml_name_eq(data, name_offset, name_len, _t_dl, 2) then true
  else if xml_name_eq(data, name_offset, name_len, _t_dt, 2) then true
  else if xml_name_eq(data, name_offset, name_len, _t_dd, 2) then true
  else if xml_name_eq(data, name_offset, name_len, _t_aside, 5) then true
  else if xml_name_eq(data, name_offset, name_len, _t_section, 7) then true
  else if xml_name_eq(data, name_offset, name_len, _t_blockquote, 10) then true
  else if xml_name_eq(data, name_offset, name_len, _t_pre, 3) then true
  else if xml_name_eq(data, name_offset, name_len, _t_br, 2) then true
  else if xml_name_eq(data, name_offset, name_len, _t_hr, 2) then true
  else if xml_name_eq(data, name_offset, name_len, _t_tr, 2) then true
  else if xml_name_eq(data, name_offset, name_len, _t_td, 2) then true
  else if xml_name_eq(data, name_offset, name_len, _t_th, 2) then true
  else if xml_name_eq(data, name_offset, name_len, _t_table, 5) then true
  else if xml_name_eq(data, name_offset, name_len, _t_figure, 6) then true
  else if xml_name_eq(data, name_offset, name_len, _t_figcaption, 10) then true
  else if xml_name_eq(data, name_offset, name_len, _t_article, 7) then true
  else if xml_name_eq(data, name_offset, name_len, _t_h1, 2) then true
  else if xml_name_eq(data, name_offset, name_len, _t_h2, 2) then true
  else if xml_name_eq(data, name_offset, name_len, _t_h3, 2) then true
  else if xml_name_eq(data, name_offset, name_len, _t_h4, 2) then true
  else if xml_name_eq(data, name_offset, name_len, _t_h5, 2) then true
  else xml_name_eq(data, name_offset, name_len, _t_h6, 2)
end

(* The text of the element of nodes whose id is fragment[0, fragment_len), gathered into
   buf from at (inside: whether nodes are within it) *)
fun _note_nodes {data_location,fragment_location,note_location:agz}{data_size:pos}{tree_size:nat}{fragment_len:pos}{at:nat | at <= NOTE_CAPACITY} .<tree_size, 1>.
  (data: !$A.borrow(byte, data_location, data_size), nodes: !$X.xml_node_list(data_size, tree_size),
   fragment: !$A.arr(byte, fragment_location, fragment_len + 1), fragment_len: int fragment_len, inside: bool,
   buf: !$A.arr(byte, note_location, NOTE_CAPACITY), at: int at): [end_at:nat | end_at <= NOTE_CAPACITY] int end_at =
  case+ nodes of
  | $X.xml_nodes_cons(node, rest) => let
      val at = _note_node(data, node, fragment, fragment_len, inside, buf, at)
    in _note_nodes(data, rest, fragment, fragment_len, inside, buf, at) end
  | $X.xml_nodes_nil() => at

and _note_node {data_location,fragment_location,note_location:agz}{data_size:pos}{tree_size:pos}{fragment_len:pos}{at:nat | at <= NOTE_CAPACITY} .<tree_size, 0>.
  (data: !$A.borrow(byte, data_location, data_size), node: !$X.xml_node(data_size, tree_size),
   fragment: !$A.arr(byte, fragment_location, fragment_len + 1), fragment_len: int fragment_len, inside: bool,
   buf: !$A.arr(byte, note_location, NOTE_CAPACITY), at: int at): [end_at:nat | end_at <= NOTE_CAPACITY] int end_at =
  case+ node of
  | $X.xml_text(offset, text_len) => if inside then _note_put(data, offset, text_len, 0, buf, at) else at
  | $X.xml_element(name_offset, name_len, attrs, children) => let
      var _attr_id = @[char][2]('i', 'd')
      var _t_head = @[char][4]('h', 'e', 'a', 'd')
      val here = (case+ find_attr(data, attrs, _attr_id, 2) of
        | ~xspan_none() => false
        | ~xspan_at(start, span_len) => if span_len = fragment_len then _same(data, start, fragment, span_len, 0) else false): bool
    in
      (* the head is not the page: a title with the id is no note (the suite's pss-support_ignore-title) *)
      if (if inside then false else xml_name_eq(data, name_offset, name_len, _t_head, 4)) then at
      else let
        val end_at = _note_nodes(data, children, fragment, fragment_len, (if inside then true else here), buf, at)
      in if inside then (if _note_block(data, name_offset, name_len) then _note_break(buf, end_at) else end_at) else end_at end
    end

(* buf[at] and the bytes before it back to the first that starts a
   character (not a continuation byte, 10xxxxxx) *)
fun _note_boundary {l:agz}{at:nat | at < NOTE_CAPACITY} .<at>.
  (buf: !$A.arr(byte, l, NOTE_CAPACITY), at: int at): [start:nat | start <= at] int start =
  if at <= 0 then 0
  else if $AR.band_int_int(byte2int0($A.get<byte>(buf, at)), 192) = 128 then _note_boundary(buf, at - 1)
  else at

(* The start of a character reference the note is cut inside of, looking
   back at most 8 bytes from at (a '&' with no ';' after it); else at *)
fun _note_reference {l:agz}{at:nat | at <= NOTE_CAPACITY}{k:nat | k <= 8} .<8 - k>.
  (buf: !$A.arr(byte, l, NOTE_CAPACITY), at: int at, k: int k): [start:nat | start <= at] int start =
  if k >= 8 then at
  else if at - k - 1 < 0 then at
  else let
    val code = byte2int0($A.get<byte>(buf, at - k - 1))
  in
    if code = 59 then at
    else if code = 38 then at - k - 1
    else _note_reference(buf, at, k + 1)
  end

(* A note that filled buf (at is NOTE_CAPACITY - 1) was cut: its text ends
   at a whole character, outside a character reference, with an ellipsis;
   else at *)
fn _note_ellipsis {l:agz}{at:nat | at <= NOTE_CAPACITY} (buf: !$A.arr(byte, l, NOTE_CAPACITY), at: int at): [end_at:nat | end_at <= NOTE_CAPACITY] int end_at =
  if at < _NOTE_CAPACITY - 1 then at
  else let
    val whole = _note_boundary(buf, at - 3)
    val cut = _note_reference(buf, whole, 0)
    val () = $A.set<byte>(buf, cut, $A.int2byte(226))
    val () = $A.set<byte>(buf, cut + 1, $A.int2byte(128))
    val () = $A.set<byte>(buf, cut + 2, $A.int2byte(166))
  in cut + 3 end

(* The note's text, decoded, shown in the note overlay, which opens *)
fn _note_show {l:agz}{text_len:nat | text_len <= NOTE_CAPACITY} (buf: $A.arr(byte, l, NOTE_CAPACITY), text_len: int text_len): void = let
  val text_len = (if text_len > 0 then (if byte2int0($A.get<byte>(buf, text_len - 1)) = 32 then text_len - 1 else text_len) else text_len): [text_len:nat | text_len <= NOTE_CAPACITY] int text_len
  (* a note cut where the buffer ended says so *)
  val text_len = _note_ellipsis(buf, text_len)
  val decoded = $A.alloc<byte>(_NOTE_CAPACITY)
  val @(note_frozen, note_bytes) = $A.freeze<byte>(buf)
  val decoded_len = decode_text(note_bytes, 0, text_len, decoded)
  val () = release_bytes(note_frozen, note_bytes)
  val () = ui_text_buf("footnote-text", decoded, decoded_len)
  val () = ui_show("footnote-go", true)
  val () = ui_show("footnote-open", false)
  (* clear of the reference it explains *)
  val () = ui_sheet_place(NoteSheet())
  val () = layer_open(LNote())
in ui_focus("footnote-close") end

(* A link out of the book, url[0, url_len), asked about in the note's
   overlay: where it goes, and a link that opens it in another tab (a tap
   on a link is never blocked, as a script's window.open is) *)
fn _external_ask {l:agz}{url_len:pos | url_len <= 2048} (url: $A.arr(byte, l, url_len + 1), url_len: int url_len): void = let
  val text = $A.alloc<byte>(url_len + 40)
  val () = $A.write_text(text, 0, $A.text_lit("This link leaves the book. It goes to "), 38)
  val () = _fragment_keep_arr(url, url_len, text, 38, 0)
  val () = $A.write_text(text, 38 + url_len, $A.text_lit("."), 1)
  val () = ui_text_buf("footnote-text", text, url_len + 39)
  val () = ui_url_href("footnote-open", url, url_len)
  val () = ui_show("footnote-go", false)
  val () = ui_show("footnote-open", true)
  val () = ui_sheet_place(NoteSheet())
  val () = layer_open(LNote())
in ui_focus("footnote-open") end

(* The note kept in _note_target, found in its chapter's XHTML data[0, n):
   shown over the page, and kept for "Go to note"; when it has no text
   there, the link is followed instead *)
fn _note_found {l:agz}{n:pos} (data: !$A.borrow(byte, l, n), n: int n): void =
  case+ _note_target_take() of
  | ~NoNoteTarget() => ()
  | ~NoteTarget(chapter, fragment, fragment_len) =>
    if fragment_len <= 0 then _jump_to_fragment(FromPage(), chapter, fragment, fragment_len)
    else let
      val buf = $A.alloc<byte>(_NOTE_CAPACITY)
      val nodes = xhtml_parse(data, n)
      val text_len = _note_nodes(data, nodes, fragment, fragment_len, false, buf, 0)
      val () = $X.free_nodes(nodes)
    in
      if text_len > 0 then let
        val () = _note_show(buf, text_len)
      in _note_target_put(NoteTarget(chapter, fragment, fragment_len)) end
      else let
        val () = $A.free<byte>(buf)
      in _jump_to_fragment(FromPage(), chapter, fragment, fragment_len) end
    end

(* The note kept in _note_target followed as a link: its chapter could not
   be read *)
fn _note_follow (): void =
  case+ _note_target_take() of
  | ~NoNoteTarget() => ()
  | ~NoteTarget(chapter, fragment, fragment_len) => _jump_to_fragment(FromPage(), chapter, fragment, fragment_len)

(* Opens the note fragment[0, fragment_len) of a chapter over the page (found once its
   chapter is read); when it cannot be found, the link is followed. A note of the page of the book before the one in hand opens nothing
   (keyword: load-superseded, quire#1541) *)
fn _note_open {l:agz}{fragment_len:pos | fragment_len <= 200} (chapter: Int, fragment: $A.arr(byte, l, fragment_len + 1), fragment_len: int fragment_len): void =
  if ~_page_of_book() then $A.free<byte>(fragment)
  else let
  val () = _note_target_put(NoteTarget(chapter, fragment, fragment_len))
  val serial = book_serial()
  val chapter_index = (if chapter >= 0 then chapter else 0): [chapter_index:nat] int chapter_index
in
  case+ book_chapter_get(serial, chapter_index) of
  | ~ChaptersUnknown() => _note_follow()
  | ~ChapterNone(_) => _note_follow()
  | ~ChapterGot(file_size, chapter_start, compressed_size, method, _, _, _, _, _) =>
    (case+ piece_new(compressed_size) of
     | ~NoPiece() => _note_follow()
     | ~Piece(compressed_owner, compressed) => let
         val _ = book_read(serial, file_size, chapter_start, compressed, compressed_size)
         (* the entry's bytes are lent as a barr and taken with its proofs (#1172, a piece of #850); an entry of
            over 1048576 bytes is taken whole too (arena-text) *)
         val taken_text = (let
             val (compressed_length, compressed_lent | compressed_barr) = $A.barr_of_arrx(compressed)
             val @(compressed_back, text) = take_text_proved(compressed_length | entry_method_of(method), compressed_barr, compressed_size)
             val () = piece_free(compressed_owner, $A.barr_to_arrx(compressed_lent | compressed_back))
           in text end): [kind:$Z.inflate_kind][cs:$A.cells] text_taken(kind, cs)
       in
         case+ taken_text of
         | ~TextTaken(_, _, _, _ | xhtml_owner, xhtml, xhtml_size) => let
             val @(xhtml_frozen, xhtml_cells) = $A.barr_freeze(xhtml)
             val xhtml_bytes = $A.cborrow_view(xhtml_frozen, xhtml_cells)
             val () = _note_found(xhtml_bytes, xhtml_size)
             val () = $A.cborrow_view_drop(xhtml_frozen, xhtml_bytes)
             val () = $A.cborrow_drop(xhtml_frozen, xhtml_cells)
           in text_give_back(xhtml_owner, $A.barr_thaw(xhtml_frozen)) end
         (* a note that cannot be read is followed as a link *)
         | other => let val () = text_taken_free(other) in _note_follow() end
       end)
end

(* The path of a content node's image, copied; none when it has none *)
datavtype picture_path =
  | {l:agz}{path_len:pos | path_len < 65536} PicturePath of ($A.arr(byte, l, path_len), int path_len)
  | NoPicturePath of ()

fun _picture_find {count:nat} .<count>. (entries: !pictures(count), node: int): picture_path =
  case+ entries of
  | pictures_nil() => NoPicturePath()
  | @pictures_cons(entry_node, path, path_len, rest) =>
    if entry_node = node then let
      val copy = $A.alloc<byte>(path_len)
      val () = _fragment_duplicate(path, copy, path_len, 0)
      val copy_len = path_len
      prval () = fold@(entries)
    in PicturePath(copy, copy_len) end
    else let
      val found = _picture_find(rest, node)
      prval () = fold@(entries)
    in found end

(* Shows a content node's image in the image viewer, which opens; false
   when the node is not an image of the chapter *)
#pub fun reader_image_at (node: int): bool
implement reader_image_at (node) = let
  val cell = _pictures_take()
  val+ @PicturesCell(entries) = cell
  val found = _picture_find(entries, node)
  prval () = fold@(cell)
  val () = _pictures_put(cell)
in
  case+ found of
  | ~NoPicturePath() => false
  | ~PicturePath(path, path_len) =>
    (case+ book_meta_get() of
     | ~$R.none() => let val () = $A.free<byte>(path) in false end
     | ~$R.some(@(file_size, _, _, _, _, _)) => let
         val @(path_frozen, path_bytes) = $A.freeze<byte>(path)
         val () = _show_image(book_serial(), file_size, 0, true, !_shown_generation, path_bytes, path_len)
         val () = release_bytes(path_frozen, path_bytes)
         val () = layer_open(LImage())
         val () = viewer_open()
         val () = ui_focus("image-close")
       in true end)
end

(* The book's language's primary subtag ("fr" of "fr-CA"), lower case,
   in code[0, code_len) of 3 bytes: when it is 2 or 3 letters; else "en" *)
#pub fun reader_lang_code (): [l:agz][code_len:pos | code_len <= 3] @($A.arr(byte, l, 3), int code_len)

fun _subtag_len {l:agz}{n:pos}{lang_len:nat | lang_len <= n}{i:nat | i <= lang_len} .<lang_len - i>.
  (lang: !$A.arr(byte, l, n), lang_len: int lang_len, i: int i): [subtag_len:nat | subtag_len <= lang_len] int subtag_len =
  if i >= lang_len then i
  else if byte2int0($A.get<byte>(lang, i)) = 45 then i
  else _subtag_len(lang, lang_len, i + 1)

(* Byte i of lang[0, j), in lower case, when it is a letter; else -1 *)
fn _lower_letter {l:agz}{n:pos}{i:nat | i < n} (lang: !$A.arr(byte, l, n), i: int i): int = let
  val char_code = byte2int0($A.get<byte>(lang, i))
  val lower = (if char_code >= 65 then (if char_code <= 90 then char_code + 32 else char_code) else char_code): int
in if lower < 97 then ~1 else if lower > 122 then ~1 else lower end

implement reader_lang_code () = let
  val @(cell, from_chapter) = _lang_take()
  (* the primary subtag's letters, lower case, and how many; 0 when it is
     not 2 or 3 letters *)
  val @(code_len, letter0, letter1, letter2) = (case+ cell of
    | @BookLang(lang, lang_len) => let
        val subtag_len = _subtag_len(lang, lang_len, 0)
        val letters = (if subtag_len < 2 then @(0, 0, 0, 0) else if subtag_len > 3 then @(0, 0, 0, 0)
          else let
            val lower0 = _lower_letter(lang, 0)
            val lower1 = _lower_letter(lang, 1)
            val lower2 = (if subtag_len = 3 then (if lang_len >= 3 then _lower_letter(lang, 2) else ~1) else 0): int
          in
            if lower0 < 0 then @(0, 0, 0, 0) else if lower1 < 0 then @(0, 0, 0, 0)
            else if lower2 < 0 then @(0, 0, 0, 0) else @(subtag_len, lower0, lower1, lower2)
          end): @(int, int, int, int)
        prval () = fold@(cell)
      in letters end
    | NoBookLang() => @(0, 0, 0, 0)): @(int, int, int, int)
  val () = _lang_put(cell, from_chapter)
  val code = $A.alloc<byte>(3)
  val () = $A.set<byte>(code, 0, $A.int2byte($AR.low_byte(if code_len >= 2 then letter0 else 101)))
  val () = $A.set<byte>(code, 1, $A.int2byte($AR.low_byte(if code_len >= 2 then letter1 else 110)))
  val () = $A.set<byte>(code, 2, $A.int2byte($AR.low_byte(if code_len = 3 then letter2 else 0)))
in if code_len = 3 then @(code, 3) else @(code, 2) end

#pub fun reader_link_at (node: int): bool
implement reader_link_at (node) = let
  val cell = _links_take()
  val+ @LinksCell(entries) = cell
  val found = _link_find(entries, node)
  prval () = fold@(cell)
  val () = _links_put(cell)
in
  case+ found of
  | ~NoLink() => false
  (* followed by the browser *)
  | ~OutOfBook(url, url_len) =>
    (if url_len > 0 then let val () = _external_ask(url, url_len) in true end
     else let val () = $A.free<byte>(url) in true end)
  | ~InBook(chapter, note, fragment, fragment_len) =>
    (* a note's reference to a note it names opens the note over the
       page; any other link is followed *)
    (if note then (if fragment_len > 0 then (if fragment_len <= 200 then let
        val () = _note_open(chapter, fragment, fragment_len)
      in true end
      else let val () = _jump_to_fragment(FromPage(), chapter, fragment, fragment_len) in true end)
      else let val () = _jump_to_fragment(FromPage(), chapter, fragment, fragment_len) in true end)
     else let val () = _jump_to_fragment(FromPage(), chapter, fragment, fragment_len) in true end)
end

(* Goes to the note shown over the page, remembering where the reader
   was *)
#pub fun reader_note_go (): void
implement reader_note_go () =
  case+ _note_target_take() of
  | ~NoNoteTarget() => ()
  | ~NoteTarget(chapter, fragment, fragment_len) => _jump_to_fragment(FromPage(), chapter, fragment, fragment_len)

(* Whether the open book reads right to left *)
#pub fun reader_direction (): reading_direction
implement reader_direction () = !_direction

(* A length, at most 200 *)
fn _query_len_of {length:pos} (length: int length): [query_len:pos | query_len <= 200; query_len <= length] int query_len = if length <= 200 then length else 200

(* Searches the open book for query[0, length): its hits are listed as they are
   found, chapter by chapter *)
#pub fun reader_search {l:agz}{n:pos}{length:nat | length <= n} (query: $A.arr(byte, l, n), length: int length): void
implement reader_search (query, length) = let
  val () = !_search_generation := !_search_generation + 1
  val generation = !_search_generation
  val () = $BDOM.clear_marks(2)
  val () = ui_clear("search-results")
  val () = ui_show("search-nav", false)
  val () = !_hit_current := ~1
in
  if length <= 0 then let
    val () = $A.free<byte>(query)
    val () = _search_put(SearchNone())
  in _search_status(" ") end
  else let
    val query_len = _query_len_of(length)
    val lowered = $A.alloc<byte>(query_len)
    val () = _lower_into(query, lowered, query_len, 0)
    val () = $A.free<byte>(query)
    val () = _search_put(SearchCell(hits_nil(), 0, lowered, query_len))
    val () = _search_status("Searching\xE2\x80\xA6")
  in
    _search_chapters(book_serial(), 0, _chapters_in_hand(), generation)
  end
end

fun _hit_at {count:nat} .<count>. (found: !hits(count), i: int): @(Int, Int, Int, Int, Int) =
  case+ found of
  | hits_nil() => @(~1, 0, 0, 0, 0)
  | @hits_cons(chapter, node, offset, end_node, end_offset, _, _, _, _, _, _, rest) =>
    if i = 0 then let
      val hit = @(chapter, node, offset, end_node, end_offset)
      prval () = fold@(found)
    in hit end
    else let
      val hit = _hit_at(rest, i - 1)
      prval () = fold@(found)
    in hit end

(* A hit (where it starts and where it ends, each a content node and an
   offset in the units the page counts) and the hit count; a chapter of -1
   when there is none *)
fn _hit (hit: Int): @(Int, Int, Int, Int, Int, Int) =
  case+ _search_take() of
  | ~SearchNone() => @(~1, 0, 0, 0, 0, 0)
  | ~SearchCell(found, hit_count, query, query_len) => let
      val @(chapter, node, offset, end_node, end_offset) = _hit_at(found, hit)
      val () = _search_put(SearchCell(found, hit_count, query, query_len))
    in @(chapter, node, offset, end_node, end_offset, hit_count) end

(* "3 of 12": the hit's number of the hit count, under the results *)
fn _hit_count (hit: Int, hit_count: Int): void = let
  val buf = $A.alloc<byte>(40)
  val offset = $S.int_to_str(buf, 0, 40, (if hit >= 0 then hit + 1 else 0): Nat)
  val offset = _put(buf, offset, " of ")
  val offset = $S.int_to_str(buf, offset, 40, (if hit_count >= 0 then hit_count else 0): Nat)
in ui_text_buf("search-count", buf, offset) end

(* Opens a hit: its page, the match marked; the first one remembers where
   the reader was *)
#pub fun reader_search_go (hit: Int): void
implement reader_search_go (hit) = let
  val @(chapter, node, offset, end_node, end_offset, hit_count) = _hit(hit)
in
  if chapter < 0 then ()
  else case+ (if !_hit_jumped then _place_ask(FromBook()) else _jump_asked(FromBook())): place_answer of
  | ~OtherBook() => ()
  | ~OwnPlace(own) => let
    val () = !_hit_jumped := true
    val () = !_hit_current := hit
    val () = _hit_count(hit, hit_count)
    val () = ui_show("search-nav", true)
    val going = _goto(own, chapter, 0, node)
    val generation = !_load_generation
  in
    (* the hit is marked once its chapter is the page's: shown, or still in the page when a later jump took its place (keyword:
       jump-handed-back, quire#1570); a failure is told by _jump_checked *)
    _jump_checked($P.and_then<load_outcome><load_outcome>(going, llam(result) => let
      val () = (if _load_lands(generation, result) then (if node >= 0 then (if !_count_pending then let
          (* the chapter is not all in the page: its text is rewritten when it is, so the hit is marked then *)
          val () = !_mark_node := node
          val () = !_mark_offset := offset
          val () = !_mark_end_node := end_node
        in !_mark_end_offset := end_offset end
        else _mark_hit(node, offset, end_node, end_offset)) else ()) else ())
    in $P.ret<load_outcome>(result) end))
  end
end

(* The next (direction = 1) or previous (direction = -1) hit *)
#pub fun reader_search_step (direction: Int): void
implement reader_search_step (direction) = let
  val @(_, _, _, _, _, hit_count) = _hit(0)
in
  if hit_count <= 0 then ()
  else let
    val next = !_hit_current + direction
  in reader_search_go(if next < 0 then hit_count - 1 else if next >= hit_count then 0 else next) end
end

(* Stops the search, its hits and marks gone, where the reader is *)
#pub fun reader_search_stop (): void
implement reader_search_stop () = let
  val () = !_search_generation := !_search_generation + 1
  val () = $BDOM.clear_marks(2)
  val () = ui_show("search-nav", false)
  val () = ui_clear("search-results")
  val () = _search_status(" ")
  val () = _search_put(SearchNone())
  val () = !_hit_current := ~1
in !_hit_jumped := false end

fn _let_go (overlay: layer): void = if layer_is_open(overlay) then layer_close(overlay) else ()

(* The book opened is in hand, its file read: what was asked of the book before it while the file was is over, its jumps under way, the
   places jumped from, the search's hits, its contents, and what is open over the page that leads into it: a note, the lists of the
   contents and the annotations. The count of the places asked for, for reader_open_at (keyword: load-superseded, quire#1541) *)
#pub fn reader_book_in_hand (): int
implement reader_book_in_hand () = let
  val () = _page_left()
  val () = reader_stack_clear()
  val () = reader_search_stop()
  val () = _note_target_put(NoNoteTarget())
  val () = !_kept_serial := book_serial()
  val () = toc_of_book(!_kept_serial)
  val () = _let_go(LNote())
  val () = _let_go(LContents())
  val () = _let_go(LAnnotations())
in !_place_asked end

(* Closes the search: its marks go, and the reader returns to where it
   was when it jumped to a hit *)
#pub fun reader_search_close (): void
implement reader_search_close () = let
  val jumped = !_hit_jumped
  val () = reader_search_stop()
in if jumped then _pop_position() else () end

(* The digits set upright laid out anew: asked a moment after a face
   arrived, since the browser lays its text out with the face only after
   the event that says it came *)
#pub fun reader_tcy_refit (): void
implement reader_tcy_refit () = _tcy_refit()

(* The chapter shown again where the reader is, so that its sizes are given
   to the page as the setting now says (quire#431): the place is kept by
   its anchor, and the move is none of the reader's. The page of the book before the one in hand is no chapter of it, and the opened book's
   first chapter is given them as it is loaded (keyword: load-superseded, quire#1541) *)
#pub fun reader_sizes_reload (): void

implement reader_sizes_reload () =
  case+ _place_of_page() of
  | ~OtherBook() => ()
  | ~OwnPlace(own) => let
      val anchor = _anchor_now()
    in
      case+ reading_get() of
      | @(page, _, _, _) => _jump_checked(_goto_again(own, page, anchor, false))
    end

#pub fun reader_relayout (): void
implement reader_relayout () = _relayout(true)

(* A relayout asked for after the area changed (bars: by the app's bars): its number, which the wait's end gives back
   (reader_relayout_due); a move of the reader's before the end does it at once (keyword: reader-moved) *)
#pub fun reader_relayout_later (bars: bool): int
implement reader_relayout_later (bars) = let
  val () = !_relayout_generation := !_relayout_generation + 1
  val () = !_relayout_wait := (if bars then 2 else 1)
  (* scrolled, where the page is now: the browser has kept the screen's first line in its node as the area changed (its
     scroll anchoring), a scroll of the page's own that reader_scrolled then takes for none of the reader's (keyword:
     reader-moved, quire#1347). Not while a scroll of the reader's waits for its rest (_scroll_by_hand): the page is then
     where the reader's scroll and the browser's together put it, and that rest takes it as the reader's move. A scroll
     the browser made at an earlier change is the page's own, so a second change before its rest records the page again *)
  val () = (if !_scroll_by_hand then () else if _scrolled() then (case+ reading_get() of @(page, _, _, _) => !_scroll_set := _scroll_top(page)) else ())
in !_relayout_generation end

(* The wait of relayout number generation is over: it is done (run: the reader is shown) unless a later ask or a move
   of the reader's has taken its place *)
#pub fun reader_relayout_due (generation: int, run: bool): void
implement reader_relayout_due (generation, run) =
  if generation = !_relayout_generation then
    (if run then _relayout_now() else !_relayout_wait := 0)
  else ()

(* Shows a page of the chapter shown (clamped to its pages) *)
#pub fun reader_page (page: Int): void
implement reader_page (page) = let
  val () = !_dating := true
in
  (* the reader moved (Home is a page below 0, End one past the last) *)
  case+ _reader_moved((if page < 0 then 0 else page), 0) of
  | ~OtherBook() => ()
  | ~OwnPlace(_) => let
    (* a jump within the chapter, not a turn: one under way ends *)
    val () = _turn_settle()
  in case+ reading_get() of
    | @(_, page_count, chapter, chapter_count) => if page < 0 then _show_page(0, page_count, chapter, chapter_count) else if page >= page_count then (if !_count_pending then _end_so_far() else _show_page(page_count - 1, page_count, chapter, chapter_count)) else _show_page(page, page_count, chapter, chapter_count)
  end
end

#pub fun update_page_indicator(): void
implement update_page_indicator() = _update_page_indicator()


#pub fun num_id {prefix_len:pos | prefix_len <= 3}{number:nat}{width:int | width == 2 || width == 3}
  (id_prefix: string prefix_len, number: int number, width: int width): [l:agz][id_len:pos | id_len <= 16] @($A.arr(byte, l, id_len), int id_len)
implement num_id(id_prefix, number, width) = _number_id(id_prefix, number, width)


(* ============================================================
   Reading aloud: the page turned on, and a chapter's sentences
   (read_aloud.bats reads them)
   ============================================================ *)

(* What a turn on did: the next page of the chapter shown, the next
   chapter's first page shown, nothing (the book's last page, or a
   chapter that could not be shown), or a later jump took its place *)
#pub datatype turned = TurnedPage | TurnedChapter | NotTurned | TurnSuperseded
implement $P.dispose<turned>(_) = ()

(* The page turned on, as the next page button turns it (into the next
   chapter too); the promise resolves once the page is shown *)
#pub fun reader_turn_on (): $P.promise(turned, $P.Chained)

implement reader_turn_on () = let
  val () = hint_hide(ActPageTurn())
  val () = reader_back_rest()
in
  case+ _reader_moved(~1, 1) of
  | ~OtherBook() => $P.ret<turned>(NotTurned())
  | ~OwnPlace(own) =>
  case+ reading_get() of
  | @(page, page_count, chapter, chapter_count) =>
    if page + 1 < page_count then let
      val () = _speed_turn()
      val turn = _turn_begin(TurnOn())
      val () = _show_page(page + 1, page_count, chapter, chapter_count)
      val () = _turn_go(turn)
    in $P.ret<turned>(TurnedPage()) end
    else if !_rest_given_up then let
      val () = _speed_turn()
    in
      $P.and_then<rest_turn><turned>(_turn_into_rest(), llam(ended) =>
        $P.ret<turned>(case+ ended of
          | IntoRest() => TurnedPage()
          | RestNotRead() => NotTurned()))
    end
    else if chapter < chapter_count then let
      val () = _speed_turn()
      val turn = _turn_begin(TurnOn())
    in
      $P.and_then<load_outcome><turned>(_goto(own, chapter, 0, ~1), llam(result) =>
        if load_shown(result) then let val () = _turn_go(turn) in $P.ret<turned>(TurnedChapter()) end
        else let
          val () = _turn_lift(turn)
          val () = _jump_said(result)
        in $P.ret<turned>(case+ result of
          | ChapterSuperseded() => TurnSuperseded()
          | ChapterShown() => TurnedChapter()
          | SpineNotRead() => NotTurned()
          | NoSuchChapter() => NotTurned()
          | NoRoomForChapter() => NotTurned()
          | ChapterNotRead() => NotTurned()) end)
    end
    else let val () = _edge_show(TurnOn()) in $P.ret<turned>(NotTurned()) end
end

(* Whether the chapter is scrolled down rather than paged across *)
#pub fun reader_scrolls (): bool
implement reader_scrolls () = _scrolled()

(* The book's language tag (its OPF's dc:language) in tag[0, tag_len);
   tag_len is 0 when it has none *)
#pub fun reader_lang_tag (): [l:agz][tag_len:nat | tag_len <= 35] @($A.arr(byte, l, 36), int tag_len)

implement reader_lang_tag () = let
  val tag = $A.alloc<byte>(36)
  val @(taken, from_chapter) = _lang_take()
in
  case+ taken of
  | ~NoBookLang() => let
      val () = _lang_put(NoBookLang(), from_chapter)
    in @(tag, 0) end
  | ~BookLang(lang, lang_len) => let
      fun copy {lang_loc,tag_loc:agz}{lang_len:nat | lang_len <= 35}{i:nat | i <= lang_len} .<lang_len - i>.
        (lang: !$A.arr(byte, lang_loc, 35), tag: !$A.arr(byte, tag_loc, 36), lang_len: int lang_len, i: int i): void =
        if i >= lang_len then ()
        else let
          val () = $A.set<byte>(tag, i, $A.get<byte>(lang, i))
        in copy(lang, tag, lang_len, i + 1) end
      val () = copy(lang, tag, lang_len, 0)
      val () = _lang_put(BookLang(lang, lang_len), from_chapter)
    in @(tag, lang_len) end
end

(* The elements read aloud a block at a time: a paragraph, a heading, a
   list item, a quotation, a definition's term and description, a
   figure's caption, a table's cell and preformatted text *)
fn _block_tag {l:agz}{n:pos}{name_offset,name_len:nat | name_offset + name_len <= n}
  (data: !$A.borrow(byte, l, n), name_offset: int name_offset, name_len: int name_len): bool = let
  fn is {pattern_len:pos} (data: !$A.borrow(byte, l, n), pattern: &(@[char][pattern_len]), pattern_len: int pattern_len): bool =
    xml_name_eq(data, name_offset, name_len, pattern, pattern_len)
  var paragraph = @[char][1]('p')
  var heading1 = @[char][2]('h', '1')
  var heading2 = @[char][2]('h', '2')
  var heading3 = @[char][2]('h', '3')
  var heading4 = @[char][2]('h', '4')
  var heading5 = @[char][2]('h', '5')
  var heading6 = @[char][2]('h', '6')
  var list_item = @[char][2]('l', 'i')
  var blockquote = @[char][10]('b', 'l', 'o', 'c', 'k', 'q', 'u', 'o', 't', 'e')
  var term = @[char][2]('d', 't')
  var description = @[char][2]('d', 'd')
  var figcaption = @[char][10]('f', 'i', 'g', 'c', 'a', 'p', 't', 'i', 'o', 'n')
  var cell = @[char][2]('t', 'd')
  var header_cell = @[char][2]('t', 'h')
  var preformatted = @[char][3]('p', 'r', 'e')
in
  if is(data, paragraph, 1) then true
  else if is(data, heading1, 2) then true else if is(data, heading2, 2) then true
  else if is(data, heading3, 2) then true else if is(data, heading4, 2) then true
  else if is(data, heading5, 2) then true else if is(data, heading6, 2) then true
  else if is(data, list_item, 2) then true else if is(data, blockquote, 10) then true
  else if is(data, term, 2) then true else if is(data, description, 2) then true
  else if is(data, figcaption, 10) then true else if is(data, cell, 2) then true
  else if is(data, header_cell, 2) then true
  else is(data, preformatted, 3)
end

(* Whether nodes hold a block element *)
fun _blocks_within {l:agz}{n:pos}{tree_size:nat} .<tree_size, 1>.
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, tree_size)): bool =
  case+ nodes of
  | $X.xml_nodes_cons(node, rest) => if _block_within(data, node) then true else _blocks_within(data, rest)
  | $X.xml_nodes_nil() => false

and _block_within {l:agz}{n:pos}{tree_size:pos} .<tree_size, 0>.
  (data: !$A.borrow(byte, l, n), node: !$X.xml_node(n, tree_size)): bool =
  case+ node of
  | $X.xml_text(_, _) => false
  | $X.xml_element(name_offset, name_len, _, children) =>
    if _block_tag(data, name_offset, name_len) then true else _blocks_within(data, children)

(* The language an element says, xml:lang else lang, as a BCP 47 tag *)
fn _element_lang {l:agz}{n:pos}{attr_count:nat}
  (data: !$A.borrow(byte, l, n), attrs: !$X.xml_attr_list(n, attr_count)): book_lang = let
  var _attr_xml_lang = @[char][8]('x', 'm', 'l', ':', 'l', 'a', 'n', 'g')
  var _attr_lang = @[char][4]('l', 'a', 'n', 'g')
  val span = (case+ find_attr(data, attrs, _attr_xml_lang, 8) of
    | ~xspan_none() => find_attr(data, attrs, _attr_lang, 4)
    | span => span): xspan(n)
in
  case+ span of
  | ~xspan_none() => NoBookLang()
  | ~xspan_at(start, span_len) => let
      val lang = $A.alloc<byte>(35)
      val written = language_normalize(data, start, span_len, lang)
    in
      if written >= 1 then BookLang(lang, written)
      else let val () = $A.free<byte>(lang) in NoBookLang() end
    end
end

fun _tag_same {a_loc,b_loc:agz}{len:nat | len <= 35}{i:nat | i <= len} .<len - i>.
  (a: !$A.arr(byte, a_loc, 35), b: !$A.arr(byte, b_loc, 35), len: int len, i: int i): bool =
  if i >= len then true
  else if byte2int0($A.get<byte>(a, i)) <> byte2int0($A.get<byte>(b, i)) then false
  else _tag_same(a, b, len, i + 1)

(* Whether two languages are the same tag *)
fn _tags_same (first: !book_lang, second: !book_lang): bool =
  case+ first of
  | @BookLang(first_tag, first_len) =>
    (case+ second of
     | @BookLang(second_tag, second_len) => let
         val same = (if first_len = second_len then _tag_same(first_tag, second_tag, first_len, 0) else false)
         prval () = fold@(second)
         prval () = fold@(first)
       in same end
     | NoBookLang() => let prval () = fold@(first) in false end)
  | NoBookLang() =>
    (case+ second of
     | @BookLang(_, _) => let prval () = fold@(second) in false end
     | NoBookLang() => true)

(* Whether language own is not the language in force: that of the element round it that says one, else the chapter's, else the book's *)
fn _lang_differs (own: !book_lang): bool = let
  val current = _run_lang_swap(NoBookLang())
in
  if _has_lang(current) then let
      val same = _tags_same(own, current)
      val back = _run_lang_swap(current)
      val () = _lang_drop(back)
    in ~same end
  else let
      val () = _lang_drop(current)
      val @(base, from_chapter) = _lang_take()
      val same = _tags_same(own, base)
      val () = _lang_put(base, from_chapter)
    in ~same end
end

(* The text read aloud, as the chapter's XHTML of n bytes has it: each
   text content node's text data[offset, offset + length) (not yet
   decoded), with its block's number and its content node's *)
datavtype text_runs(n:int, int) =
  | TextRunsEnd(n, 0) of ()
  | {count:nat}{offset,length:nat | offset + length <= n; length < 65536}
    TextRun(n, count + 1) of (Nat, Nat, int offset, int length, text_runs(n, count))

fun _text_runs_free {n:int}{count:nat} .<count>. (runs: text_runs(n, count)): void =
  case+ runs of
  | ~TextRunsEnd() => ()
  | ~TextRun(_, _, _, _, rest) => _text_runs_free(rest)

fun _text_runs_reverse {n:int}{count,reversed_count:nat} .<count>.
  (runs: text_runs(n, count), reversed: text_runs(n, reversed_count)): text_runs(n, count + reversed_count) =
  case+ runs of
  | ~TextRunsEnd() => reversed
  | ~TextRun(block, node, offset, length, rest) => _text_runs_reverse(rest, TextRun(block, node, offset, length, reversed))

(* The pieces of text data[offset, offset + text_len), as _text_spans
   makes them, from a content node on: as runs of block, and the next
   node's number *)
fun _runs_text {l:agz}{n:pos}{cs:$A.cells}{offset,text_len:nat | offset + text_len <= n}{count:nat} .<text_len>.
  (taken: TEXT_TAKEN(cs, n) | bytes: !$A.cborrow(l, n, cs), offset: int offset, text_len: int text_len, block: Nat, node: Nat, found: text_runs(n, count))
  : [pieces:pos][new_count:nat] (PIECES(cs, offset, text_len, pieces) | @(Nat, text_runs(n, new_count))) =
  if text_len < 65536 then (PIECES_last() | @(node + 1, TextRun(block, node, offset, text_len, found)))
  else let
    val (cut_proof | cut) = cut_find(bytes, offset, text_len)
    val (rest | next) = _runs_text(taken | bytes, offset + cut, text_len - cut, block, node + 1, TextRun(block, node, offset, cut, found))
  in (PIECES_more(cut_proof, rest) | next) end

(* A chapter's text read aloud: its nodes walked as _render_nodes shows
   them, numbering the content nodes the same way (as search does: the
   three must stay in step). A block element holding no other block
   starts a block (its number is blocks); text outside such a block is
   not read, nor a ruby's readings and parentheses (rt, rtc, rp), whose
   nodes are counted all the same. The next content node's number, the
   blocks' count, and the runs found (the latest first) *)
fun _runs_nodes {l:agz}{n:pos}{cs:$A.cells}{tree_size:nat}{count:nat} .<tree_size, 1>.
  (taken: TEXT_TAKEN(cs, n) | data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), nodes: !$X.xml_node_list(n, tree_size), top: bool, readable: bool,
   block: Int, blocks: Nat, content_node: Nat, found: text_runs(n, count))
  : [new_count:nat] @(Nat, Nat, text_runs(n, new_count)) =
  case+ nodes of
  | $X.xml_nodes_cons(node, rest) => let
      val @(next_node, next_blocks, found_after) = _runs_node(taken | data, bytes, node, top, readable, block, blocks, content_node, found)
    in _runs_nodes(taken | data, bytes, rest, top, readable, block, next_blocks, next_node, found_after) end
  | $X.xml_nodes_nil() => @(content_node, blocks, found)

and _runs_node {l:agz}{n:pos}{cs:$A.cells}{tree_size:pos}{count:nat} .<tree_size, 0>.
  (taken: TEXT_TAKEN(cs, n) | data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), node: !$X.xml_node(n, tree_size), top: bool, readable: bool,
   block: Int, blocks: Nat, content_node: Nat, found: text_runs(n, count))
  : [new_count:nat] @(Nat, Nat, text_runs(n, new_count)) =
  case+ node of
  | $X.xml_text(offset, text_len) =>
    if (if top then _blank(data, offset, text_len, 0) else false) then @(_text_count(taken | bytes, offset, text_len, content_node), blocks, found)
    else if (if readable then block >= 0 else false) then let
      val (_ | @(next_node, found_after)) = _runs_text(taken | bytes, offset, text_len, (if block >= 0 then block else 0): Nat, content_node, found)
    in @(next_node, blocks, found_after) end
    else @(_text_count(taken | bytes, offset, text_len, content_node), blocks, found)
  | $X.xml_element(name_offset, name_len, attrs, children) => let
    var _tag_ruby_text = @[char][2]('r', 't')
    var _tag_ruby_text_container = @[char][3]('r', 't', 'c')
    var _tag_ruby_parenthesis = @[char][2]('r', 'p')
    (* a ruby's readings and parentheses are not read (only its base
       is), but their nodes are counted as render makes them *)
    val annotation = (if xml_name_eq(data, name_offset, name_len, _tag_ruby_text, 2) then true
      else if xml_name_eq(data, name_offset, name_len, _tag_ruby_text_container, 3) then true
      else xml_name_eq(data, name_offset, name_len, _tag_ruby_parenthesis, 2)): bool
  in
    (* which elements take a number is content_element_of's, as render's (#902) *)
    case+ content_element_of(data, name_offset, name_len) of
    | ContentHead() => @(content_node, blocks, found)
    | ContentSkipped() => @(content_node, blocks, found)
    | ContentStyle() => @(content_node, blocks, found)
    | ContentHtml() =>
      _runs_nodes(taken | data, bytes, children, top, readable, block, blocks, content_node, found)
    | ContentBody() =>
      _runs_nodes(taken | data, bytes, children, top, readable, block, blocks, content_node, found)
    | ContentBreak() => @(content_node + 1, blocks, found)
    | ContentRule() => @(content_node + 1, blocks, found)
    | ContentImage() => @(content_node + 1, blocks, found)
    | ContentSvgImage() => @(content_node + 1, blocks, found)
    | ContentOther() => let
      (* its language, if it says one, is the language of what is in it; a phrase in another language
         inside a block is a block of its own, so a sentence of its own, said in its language *)
      val own = _element_lang(data, attrs)
      val has_own = _has_lang(own)
      val phrase = (if has_own then (if block >= 0 then _lang_differs(own) else false) else false): bool
      val previous = (if has_own then _run_lang_swap(own) else let val () = _lang_drop(own) in NoBookLang() end): book_lang
      (* a block holding no other block starts one of its own *)
      val starts = (if block >= 0 then false
        else if _block_tag(data, name_offset, name_len) then ~_blocks_within(data, children)
        else false): bool
      val separate = (if starts then true else phrase): bool
      val inner_block = (if separate then (blocks: Int) else block): Int
      val inner_blocks = (if separate then blocks + 1 else blocks): Nat
      val () = (if separate then _block_lang_add(blocks) else ())
      val result = _runs_nodes(taken | data, bytes, children, false, (if annotation then false else readable), inner_block, inner_blocks, content_node + 1, found)
      val () = (if has_own then _lang_drop(_run_lang_swap(previous)) else _lang_drop(previous))
    in result end
  end

(* The runs' text placed in the script's text of size bytes: each run's
   block, content node, and where its decoded text is,
   [start, start + length) *)
datavtype placed_runs(size:int, int) =
  | PlacedEnd(size, 0) of ()
  | {count:nat}{start,length:nat | start + length <= size; length > 0}
    PlacedRun(size, count + 1) of (Nat, Nat, int start, int length, placed_runs(size, count))

fun _placed_free {size:int}{count:nat} .<count>. (runs: placed_runs(size, count)): void =
  case+ runs of
  | ~PlacedEnd() => ()
  | ~PlacedRun(_, _, _, _, rest) => _placed_free(rest)

fun _placed_reverse {size:int}{count,reversed_count:nat} .<count>.
  (runs: placed_runs(size, count), reversed: placed_runs(size, reversed_count)): placed_runs(size, count + reversed_count) =
  case+ runs of
  | ~PlacedEnd() => reversed
  | ~PlacedRun(block, node, start, length, rest) => _placed_reverse(rest, PlacedRun(block, node, start, length, reversed))

(* The bytes of the runs' text, before it is decoded (at least what it
   takes decoded) *)
fun _runs_total {n:int}{count:nat} .<count>. (runs: !text_runs(n, count), total: Nat): Nat =
  case+ runs of
  | TextRunsEnd() => total
  | TextRun(_, _, _, length, rest) => _runs_total(rest, total + length)

(* source[0, count) at target[at, at + count) *)
fun _bytes_into {source_loc,target_loc:agz}{owner:addr}{source_size,target_size:nat}{count:nat | count <= source_size}{at:nat | at + count <= target_size}{i:nat | i <= count} .<count - i>.
  (source: !$A.arr(byte, source_loc, source_size), count: int count, target: !$A.arrx(byte, target_loc, target_size, owner), at: int at, i: int i): void =
  if i >= count then ()
  else let
    val () = $A.set<byte>(target, at + i, $A.get<byte>(source, i))
  in _bytes_into(source, count, target, at, i + 1) end

(* Each run's text decoded into text[at, size), in order: where each
   went (the latest first) *)
fun _runs_write {l,text_loc:agz}{owner:addr}{n,size:pos}{count,placed_count:nat}{at:nat | at <= size} .<count>.
  (data: !$A.borrow(byte, l, n), runs: text_runs(n, count), text: !$A.arrx(byte, text_loc, size, owner), size: int size, at: int at, placed: placed_runs(size, placed_count))
  : [new_count:nat] placed_runs(size, new_count) =
  case+ runs of
  | ~TextRunsEnd() => placed
  | ~TextRun(block, node, offset, length, rest) =>
    if length <= 0 then _runs_write(data, rest, text, size, at, placed)
    else let
      val decoded = $A.alloc<byte>(length)
      val decoded_len = decode_text(data, offset, length, decoded)
    in
      if decoded_len <= 0 then let
        val () = $A.free<byte>(decoded)
      in _runs_write(data, rest, text, size, at, placed) end
      else if at + decoded_len > size then let
        val () = $A.free<byte>(decoded)
        val () = _text_runs_free(rest)
      in placed end
      else let
        val () = _bytes_into(decoded, decoded_len, text, at, 0)
        val () = $A.free<byte>(decoded)
      in _runs_write(data, rest, text, size, at + decoded_len, PlacedRun(block, node, at, decoded_len, placed)) end
    end

(* The runs of block at the head of runs (in order), and those after *)
fun _block_split {size:int}{count:nat} .<count>. (runs: placed_runs(size, count), block: Nat)
  : [taken,left:nat | taken + left == count] @(placed_runs(size, taken), placed_runs(size, left)) =
  case+ runs of
  | ~PlacedEnd() => @(PlacedEnd(), PlacedEnd())
  | ~PlacedRun(run_block, node, start, length, rest) =>
    if run_block <> block then @(PlacedEnd(), PlacedRun(run_block, node, start, length, rest))
    else let
      val @(taken, left) = _block_split(rest, block)
    in @(PlacedRun(run_block, node, start, length, taken), left) end

(* Where the last of the runs ends, at least at *)
fun _runs_end {size:int}{count:nat}{at:nat | at <= size} .<count>. (runs: !placed_runs(size, count), at: int at): [end_at:nat | at <= end_at; end_at <= size] int end_at =
  case+ runs of
  | PlacedEnd() => at
  | PlacedRun(_, _, start, length, rest) =>
    if start + length >= at then _runs_end(rest, start + length) else _runs_end(rest, at)

(* The UTF-16 units of text[from, until), as the page counts a text
   node's offsets: one for each character, two for one past U+FFFF (a
   4-byte character) *)
fun _utf16_units {l:agz}{owner:addr}{size:nat}{from,until:nat | from <= until; until <= size} .<until - from>.
  (text: !$A.arrx(byte, l, size, owner), from: int from, until: int until, units: Nat): Nat =
  if from >= until then units
  else let
    val code = byte2int0($A.get<byte>(text, from))
    val more = (if code >= 240 then 2 else if $AR.band_int_int(code, 192) = 128 then 0 else 1): Nat
  in _utf16_units(text, from + 1, until, units + more) end

(* The content node and offset where text[at] is: in the run that holds
   it; -1 when none does *)
fun _point_from {l:agz}{owner:addr}{size:int}{count:nat} .<count>.
  (runs: !placed_runs(size, count), text: !$A.arrx(byte, l, size, owner), at: Int): @(Int, Int) =
  case+ runs of
  | PlacedEnd() => @(~1, 0)
  | PlacedRun(_, node, start, length, rest) =>
    if at < start then _point_from(rest, text, at)
    else if at >= start + length then _point_from(rest, text, at)
    else @(node, _utf16_units(text, start, at, 0))

(* The content node and offset where text[.., at) ends: in the run whose
   text it ends in; -1 when none *)
fun _point_until {l:agz}{owner:addr}{size:int}{count:nat} .<count>.
  (runs: !placed_runs(size, count), text: !$A.arrx(byte, l, size, owner), at: Int): @(Int, Int) =
  case+ runs of
  | PlacedEnd() => @(~1, 0)
  | PlacedRun(_, node, start, length, rest) =>
    if at <= start then _point_until(rest, text, at)
    else if at > start + length then _point_until(rest, text, at)
    else @(node, _utf16_units(text, start, at, 0))

(* A chapter's sentences, each its text in the script's text of size
   bytes, [start, start + length), and where it is on the page: from
   offset start_offset (UTF-16 units) of content node start_node to
   end_offset of end_node *)
#pub datavtype sentences_of(size:int, int) =
  | SentencesNone(size, 0) of ()
  | {count:nat}{start,length:nat | start + length <= size; length > 0}
    SentenceOf(size, count + 1) of (int start, int length, Int, Int, Int, Int, book_lang, sentences_of(size, count))

fun _sentences_of_free {size:int}{count:nat} .<count>. (sentences: sentences_of(size, count)): void =
  case+ sentences of
  | ~SentencesNone() => ()
  | ~SentenceOf(_, _, _, _, _, _, lang, rest) => let val () = _lang_drop(lang) in _sentences_of_free(rest) end

fun _sentences_of_reverse {size:int}{count,reversed_count:nat} .<count>.
  (sentences: sentences_of(size, count), reversed: sentences_of(size, reversed_count)): sentences_of(size, count + reversed_count) =
  case+ sentences of
  | ~SentencesNone() => reversed
  | ~SentenceOf(start, length, start_node, start_offset, end_node, end_offset, lang, rest) =>
    _sentences_of_reverse(rest, SentenceOf(start, length, start_node, start_offset, end_node, end_offset, lang, reversed))

(* Whether a byte is white space *)
fn _white (code: int): bool = if code = 32 then true else if code = 9 then true else if code = 10 then true else code = 13

fun _skip_white {l:agz}{owner:addr}{size:nat}{at,until:nat | at <= until; until <= size} .<until - at>.
  (text: !$A.arrx(byte, l, size, owner), at: int at, until: int until): [first:nat | at <= first; first <= until] int first =
  if at >= until then until
  else if _white(byte2int0($A.get<byte>(text, at))) then _skip_white(text, at + 1, until)
  else at

fun _trim_white {l:agz}{owner:addr}{size:nat}{low,until:nat | low <= until; until <= size} .<until - low>.
  (text: !$A.arrx(byte, l, size, owner), low: int low, until: int until): [last:nat | low <= last; last <= until] int last =
  if until <= low then low
  else if _white(byte2int0($A.get<byte>(text, until - 1))) then _trim_white(text, low, until - 1)
  else until

(* The sentence text[from, until) of a block whose runs are runs, its
   white space at either end left out, added to found (when it says
   anything) *)
fn _sentence_add {l:agz}{owner:addr}{size:nat}{runs_count,count:nat}
  (runs: !placed_runs(size, runs_count), text: !$A.arrx(byte, l, size, owner), size: int size, from: Int, until: Int,
   found: sentences_of(size, count), count: int count)
  : [new_count:nat] @(sentences_of(size, new_count), int new_count) =
  if from < 0 then @(found, count)
  else if until > size then @(found, count)
  else if from >= until then @(found, count)
  else let
    val first = _skip_white(text, from, until)
    val last = _trim_white(text, first, until)
  in
    if first >= last then @(found, count)
    else let
      val @(start_node, start_offset) = _point_from(runs, text, first)
      val @(end_node, end_offset) = _point_until(runs, text, last)
    in
      if start_node < 0 then @(found, count)
      else if end_node < 0 then @(found, count)
      else let
        (* the language its block has of its own, if it has one *)
        val block = (case+ runs of PlacedRun(block, _, _, _, _) => block | PlacedEnd() => 0): Nat
        val ~LangsBox(langs) = _block_langs_swap(_block_langs_empty())
        val lang = _block_lang_find(langs, block)
        val blank = _block_langs_swap(LangsBox(langs))
        val () = _block_langs_free(blank)
      in @(SentenceOf(first, last - first, start_node, start_offset, end_node, end_offset, lang, found), count + 1) end
    end
  end

(* The sentences segment_sentences found in a block's text, which is
   text[block_start, block_start + block_len), added to found *)
fun _starts_add {l:agz}{owner:addr}{size:nat}{runs_count,count:nat}{block_len:pos}{first:nat | first <= block_len}{block_start:nat} .<block_len - first>.
  (starts: $SP.sentences(block_len, first), block_len: int block_len, block_start: int block_start,
   runs: !placed_runs(size, runs_count), text: !$A.arrx(byte, l, size, owner), size: int size,
   found: sentences_of(size, count), count: int count)
  : [new_count:nat] @(sentences_of(size, new_count), int new_count) =
  case+ starts of
  | ~$SP.SentencesEnd() => @(found, count)
  | ~$SP.Sentence(start, rest) => let
      val next = (case+ rest of
        | $SP.SentencesEnd() => block_len
        | $SP.Sentence(next_start, _) => next_start): Int
      val @(found_after, count_after) = _sentence_add(runs, text, size, block_start + start, block_start + next, found, count)
    in _starts_add(rest, block_len, block_start, runs, text, size, found_after, count_after) end

(* text[from, from + count) into copy *)
fun _bytes_out {l,copy_loc:agz}{owner,copy_owner:addr}{size,copy_size:nat}{from,count:nat | from + count <= size; count <= copy_size}{i:nat | i <= count} .<count - i>.
  (text: !$A.arrx(byte, l, size, owner), from: int from, count: int count, copy: !$A.arrx(byte, copy_loc, copy_size, copy_owner), i: int i): void =
  if i >= count then ()
  else let
    val () = $A.set<byte>(copy, i, $A.get<byte>(text, from + i))
  in _bytes_out(text, from, count, copy, i + 1) end

(* A block's sentences (its runs are runs, in order), in the book's
   language lang[0, lang_len), added to found: as segment_sentences
   finds them, or the block whole when it cannot *)
fn _block_sentences {l,lang_loc:agz}{owner:addr}{size:nat}{runs_count:pos}{count:nat}{lang_len:nat | lang_len <= 36}
  (runs: !placed_runs(size, runs_count), text: !$A.arrx(byte, l, size, owner), size: int size,
   lang: !$A.borrow(byte, lang_loc, 36), lang_len: int lang_len,
   found: sentences_of(size, count), count: int count)
  : [new_count:nat] @(sentences_of(size, new_count), int new_count) = let
  val block_start = (case+ runs of PlacedRun(_, _, start, _, _) => start | PlacedEnd() => 0): [start:nat | start <= size] int start
  val block_end = _runs_end(runs, block_start)
  val block_len = block_end - block_start
in
  if block_len <= 0 then @(found, count)
  else if block_len > 268435456 then @(found, count)
  else case+ piece_new(block_len) of
  | ~NoPiece() => @(found, count)
  | ~Piece(copy_owner, copy) => let
      val () = _bytes_out(text, block_start, block_len, copy, 0)
      val @(copy_frozen, copy_bytes) = $A.freeze<byte>(copy)
      val segmented = $SP.segment_sentences(copy_bytes, block_len, lang, lang_len)
      val () = $A.drop<byte>(copy_frozen, copy_bytes)
      val () = piece_free(copy_owner, $A.thaw<byte>(copy_frozen))
    in
      case+ segmented of
      | ~$R.some(starts) => _starts_add(starts, block_len, block_start, runs, text, size, found, count)
      | ~$R.none() => _sentence_add(runs, text, size, block_start, block_end, found, count)
    end
end

(* Every block's sentences, the blocks' runs being runs (in order),
   added to found *)
fun _blocks_sentences {l,lang_loc:agz}{owner:addr}{size:nat}{runs_count,count:nat}{lang_len:nat | lang_len <= 36} .<runs_count>.
  (runs: placed_runs(size, runs_count), text: !$A.arrx(byte, l, size, owner), size: int size,
   lang: !$A.borrow(byte, lang_loc, 36), lang_len: int lang_len,
   found: sentences_of(size, count), count: int count)
  : [new_count:nat] @(sentences_of(size, new_count), int new_count) =
  case+ runs of
  | ~PlacedEnd() => @(found, count)
  | ~PlacedRun(block, node, start, length, rest) => let
      val @(same, others) = _block_split(rest, block)
      val this_block = PlacedRun(block, node, start, length, same)
      val @(found_after, count_after) = _block_sentences(this_block, text, size, lang, lang_len, found, count)
      val () = _placed_free(this_block)
    in _blocks_sentences(others, text, size, lang, lang_len, found_after, count_after) end

(* A chapter's sentences, read aloud one after another: its text read
   aloud (the text of its blocks, decoded, a piece of book content held
   while it is read), its sentences, how many, and the chapter's index
   (from 0); none when it has nothing to read *)
#pub datavtype script =
  | {arena_loc:addr}{piece_loc:agz}{size:pos}{count:pos}
    Script of (piece_owner(size, arena_loc), $A.arrx(byte, piece_loc, size, arena_loc), sentences_of(size, count), int count, Nat)
  | NoScript of ()

#pub fun script_free (script: script): void
implement script_free (script) =
  case+ script of
  | ~NoScript() => ()
  | ~Script(owner, text, sentences, _, _) => let
      val () = _sentences_of_free(sentences)
    in piece_free(owner, text) end
implement $P.dispose<script>(script) = script_free(script)

(* The script of the chapter data[0, n), whose nodes are nodes, of
   index chapter *)
fn _script_make {l:agz}{n:pos}{cs:$A.cells}{tree_size:nat}
  (taken: TEXT_TAKEN(cs, n) | data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), nodes: !$X.xml_node_list(n, tree_size), chapter: Nat): script = let
  val () = _lang_drop(_run_lang_swap(NoBookLang()))
  val () = _block_langs_free(_block_langs_swap(_block_langs_empty()))
  val @(_, _, found) = _runs_nodes(taken | data, bytes, nodes, true, true, ~1, 0, 0, TextRunsEnd())
  val () = _lang_drop(_run_lang_swap(NoBookLang()))
  val runs = _text_runs_reverse(found, TextRunsEnd())
  val total = _runs_total(runs, 0)
in
  if total <= 0 then let val () = _text_runs_free(runs) val () = _block_langs_free(_block_langs_swap(_block_langs_empty())) in NoScript() end
  else if total > 268435456 then let val () = _text_runs_free(runs) val () = _block_langs_free(_block_langs_swap(_block_langs_empty())) in NoScript() end
  else case+ piece_new(total) of
  | ~NoPiece() => let val () = _text_runs_free(runs) val () = _block_langs_free(_block_langs_swap(_block_langs_empty())) in NoScript() end
  | ~Piece(owner, text) => let
      val placed = _placed_reverse(_runs_write(data, runs, text, total, 0, PlacedEnd()), PlacedEnd())
      val @(lang, lang_len) = reader_lang_tag()
      val @(lang_frozen, lang_bytes) = $A.freeze<byte>(lang)
      val @(found_sentences, count) = _blocks_sentences(placed, text, total, lang_bytes, lang_len, SentencesNone(), 0)
      val () = release_bytes(lang_frozen, lang_bytes)
      val sentences = _sentences_of_reverse(found_sentences, SentencesNone())
      val () = _block_langs_free(_block_langs_swap(_block_langs_empty()))
    in
      if count <= 0 then let
        val () = _sentences_of_free(sentences)
        val () = piece_free(owner, text)
      in NoScript() end
      else Script(owner, text, sentences, count, chapter)
    end
end

(* Reads chapter chapter (from 0) of the open book, and makes its
   script: the promise resolves with it (NoScript when the chapter
   cannot be read) *)
#pub fun reader_script_load {chapter:nat} (chapter: int chapter): $P.promise(script, $P.Chained)

implement reader_script_load (chapter) = let
  val serial = book_serial()
  val () = !_script_generation := !_script_generation + 1
  val generation = !_script_generation
in
  case+ book_chapter_get(serial, chapter) of
  | ~ChaptersUnknown() => $P.ret<script>(NoScript())
  | ~ChapterNone(_) => $P.ret<script>(NoScript())
  | ~ChapterGot(file_size, chapter_start, compressed_size, method, _, _, _, _, _) =>
    (case+ piece_new(compressed_size) of
     | ~NoPiece() => $P.ret<script>(NoScript())
     | ~Piece(compressed_owner, compressed) => let
         val _ = book_read(serial, file_size, chapter_start, compressed, compressed_size)
       in
        (* a task of its own, as the search's chapters are (#849, async-yield), then the inflate in steps with the timer between
           them (#1302); a load that a newer one superseded frees the state and the entry and resolves with no script *)
        $P.and_then<text_either><script>($P.and_then<Int><text_either>($P.vow($TM.timer_set(0)), llam(_) => let
            val (compressed_length, compressed_lent | compressed_barr) = $A.barr_of_arrx(compressed)
          in _text_stepped(compressed_length, compressed_lent | WatchScript(), generation, compressed_owner, compressed_barr, compressed_size, method) end),
          llam(either) =>
         (case+ either of
           | ~TextEither(taken, _, _ | text_array_owner, xhtml, xhtml_size, _) => let
               val @(xhtml_frozen, xhtml_cells) = $A.barr_freeze(xhtml)
               val xhtml_bytes = $A.cborrow_view(xhtml_frozen, xhtml_cells)
               val nodes = xhtml_parse(xhtml_bytes, xhtml_size)
               val script = _script_make(taken | xhtml_bytes, xhtml_cells, nodes, chapter)
               val () = $X.free_nodes(nodes)
               val () = $A.cborrow_view_drop(xhtml_frozen, xhtml_bytes)
               val () = $A.cborrow_drop(xhtml_frozen, xhtml_cells)
               val () = text_give_back(text_array_owner, $A.barr_thaw(xhtml_frozen))
             in $P.ret<script>(script) end
           | ~TextEitherNone() => $P.ret<script>(NoScript())
           | ~TextEitherNoRoom() => $P.ret<script>(NoScript())))
       end)
end

(* Sentence index of a script: where it is on the page, @(start node,
   start offset, end node, end offset); a start node of -1 when there is
   no such sentence *)
fun _sentence_place {size:int}{count:nat} .<count>. (sentences: !sentences_of(size, count), index: int): @(Int, Int, Int, Int) =
  case+ sentences of
  | SentencesNone() => @(~1, 0, ~1, 0)
  | SentenceOf(_, _, start_node, start_offset, end_node, end_offset, _, rest) =>
    if index <= 0 then @(start_node, start_offset, end_node, end_offset)
    else _sentence_place(rest, index - 1)

#pub fun script_place (script: !script, index: int): @(Int, Int, Int, Int)
implement script_place (script, index) =
  case+ script of
  | NoScript() => @(~1, 0, ~1, 0)
  | Script(_, _, sentences, _, _) => _sentence_place(sentences, index)

(* How many sentences a script has, and its chapter's index; -1 for none *)
#pub fun script_count (script: !script): Nat
implement script_count (script) =
  case+ script of
  | NoScript() => 0
  | Script(_, _, _, count, _) => count

#pub fun script_chapter (script: !script): Int
implement script_chapter (script) =
  case+ script of
  | NoScript() => ~1
  | Script(_, _, _, _, chapter) => chapter

(* Where sentence index's text is in the script's text, and how long *)
fun _sentence_span {size:nat}{count:nat} .<count>. (sentences: !sentences_of(size, count), index: int)
  : [start,length:nat | start + length <= size] @(int start, int length) =
  case+ sentences of
  | SentencesNone() => @(0, 0)
  | SentenceOf(start, length, _, _, _, _, _, rest) =>
    if index <= 0 then @(start, length) else _sentence_span(rest, index - 1)

(* The language of sentence index: its own, when the element it is in says one other than the chapter's or the
   book's, else the chapter's or the book's. In tag[0, tag_len) of 36 bytes; 0 when there is none *)
fun _sentence_lang {size:int}{count:nat} .<count>. (sentences: !sentences_of(size, count), index: int): book_lang =
  case+ sentences of
  | SentencesNone() => NoBookLang()
  | SentenceOf(_, _, _, _, _, _, lang, rest) =>
    if index <= 0 then _lang_copy_of(lang) else _sentence_lang(rest, index - 1)

#pub fun script_lang (script: !script, index: int): [l:agz][tag_len:nat | tag_len <= 35] @($A.arr(byte, l, 36), int tag_len)
implement script_lang (script, index) = let
  val own = (case+ script of
    | NoScript() => NoBookLang()
    | Script(_, _, sentences, _, _) => _sentence_lang(sentences, index)): book_lang
in
  case+ own of
  | ~BookLang(tag, tag_len) => let
      val copy = $A.alloc<byte>(36)
      fun copy_into {from_loc,to_loc:agz}{len:nat | len <= 35}{i:nat | i <= len} .<len - i>.
        (from: !$A.arr(byte, from_loc, 35), to: !$A.arr(byte, to_loc, 36), len: int len, i: int i): void =
        if i >= len then ()
        else let val () = $A.set<byte>(to, i, $A.get<byte>(from, i)) in copy_into(from, to, len, i + 1) end
      val () = copy_into(tag, copy, tag_len, 0)
      val () = $A.free<byte>(tag)
    in @(copy, tag_len) end
  | ~NoBookLang() => reader_lang_tag()
end

(* Sentence index's text, in a piece of its own (book content), and its
   length; none when there is no such sentence or no memory for it *)
#pub datavtype sentence_text =
  | {arena_loc:addr}{piece_loc:agz}{length:pos}
    SentenceText of (piece_owner(length, arena_loc), $A.arrx(byte, piece_loc, length, arena_loc), int length)
  | NoSentenceText of ()

#pub fun script_text (script: !script, index: int): sentence_text
implement script_text (script, index) =
  case+ script of
  | NoScript() => NoSentenceText()
  | Script(_, text, sentences, _, _) => let
      val @(start, length) = _sentence_span(sentences, index)
    in
      if length <= 0 then NoSentenceText()
      else if length > 268435456 then NoSentenceText()
      else case+ piece_new(length) of
      | ~NoPiece() => NoSentenceText()
      | ~Piece(copy_owner, copy) => let
          val () = _bytes_out(text, start, length, copy, 0)
        in SentenceText(copy_owner, copy, length) end
    end

(* ============================================================
   For the narration (narration.bats)
   ============================================================ *)

(* The clips of the chapter rendered last, when they were not taken
   yet *)
#pub fun reader_clips_take (): chapter_clips
implement reader_clips_take () = _clips_ready_take()

(* The clips not taken are freed: the book is closed *)
#pub fun reader_clips_forget (): void
implement reader_clips_forget () = let
  val () = _overlay_pending_put(NoOverlayPending())
in _clips_ready_put(ClipsUnchanged()) end

(* Whether the open book has Media Overlays *)
#pub fun reader_narrated (): bool
implement reader_narrated () = !_book_narrated

(* Where a content node is, against the page shown *)
#pub datatype node_place = BeforePage | OnPage | AfterPage | NotInChapter

#pub fun reader_node_place (node: int): node_place
implement reader_node_place (node) = let
  val node = g1ofg0(node)
in
  if node < 0 then NotInChapter()
  else case+ reading_get() of
    | @(page, page_count, _, _) => (case+ _page_of_node(node, page_count, page) of
      | ~NodeOnNone() => NotInChapter()
      | ~NodeOnPage(node_page) => if node_page < page then BeforePage() else if node_page > page then AfterPage() else OnPage())
end

(* Shows the page content node node is on, when it is not the one shown *)
#pub fun reader_show_node (node: int): void
implement reader_show_node (node) = let
  val node = g1ofg0(node)
in
  if node < 0 then ()
  else case+ reading_get() of
    | @(page, page_count, _, _) => (case+ _page_of_node(node, page_count, page) of
      | ~NodeOnNone() => ()
      | ~NodeOnPage(node_page) => if node_page = page then () else _show_target(page, node))
end

(* The promise of the next page shown: it resolves once one is. A
   waiter it replaces is told at once, so it is not left waiting *)
#pub fun reader_page_shown (): $P.promise(int, $P.Chained)
implement reader_page_shown () = let
  val @(shown, waiting) = $P.create<int>()
  val () = (case+ _page_waiter_swap(PageWaiter(waiting)) of
    | ~PageWaiter(earlier) => $P.resolve<int>(earlier, 0)
    | ~NoPageWaiter() => ())
in $P.vow(shown) end

end (* #target wasm *)
