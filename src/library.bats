(* library -- the books quire keeps: their records, stored and shown *)

#target wasm begin

#include "share/atspre_staload.hats"
#use array as A
#use arith as AR
#use promise as P
#use result as R
#use str as S

staload "ui.sats"
staload "choices.sats"
staload "record_choices.sats"
staload "app.sats"
staload "notice.sats"
staload "book.sats"
staload "modal.sats"
staload "undo.sats"
staload "titles.sats"
staload "epub_xml.sats"
staload "entity.sats"
staload "mem.sats"
staload "clock.sats"
staload "stored_file.sats"
staload KV = "wasm.bats-packages.dev/bridge/src/kv.sats"
staload "outside_chain.sats"
staload "storage.sats"
staload "bookrec.sats"
staload "indexrec.sats"
staload "bookimage.sats"
staload "indeximage.sats"
staload "libstore.sats"
staload "unreadable.sats"
staload "paths.sats"
staload "stored_key.sats"
staload "named_record.sats"
staload "dictionary.sats"
staload BDOM = "wasm.bats-packages.dev/bridge/src/dom.sats"
staload BAPP = "wasm.bats-packages.dev/bridge/src/app.sats"

implement $P.dispose<reply>(_) = ()

(* ============================================================
   Records
   ============================================================ *)

(* Whether two shelves are the same *)
#pub fn same_shelf (a: shelf, b: shelf): bool

implement same_shelf (a, b) =
  case+ (a, b) of
  | (OnShelf(), OnShelf()) => true | (Hidden(), Hidden()) => true
  | (Archived(), Archived()) => true | (Trash(), Trash()) => true
  | (_, _) => false

(* A book's numbers. Its id is the first 14 hex digits of its file's
   SHA-256, as two 28-bit halves (id_high the first 7 digits, id_low
   the last 7); its key numbers it in this run (it is not stored).
   Times are minutes since the epoch. *)
#pub typedef bnums = @{
  key = Int,
  id_high = Int, id_low = Int,
  shelf = shelf,
  added = Int,
  opened = Int,         (* 0 when never read *)
  chapter = Int,        (* the chapter read last, from 0 *)
  chapters = Int,       (* the book's chapters, 0 when not known yet *)
  page = Int,           (* the page read last, of pages in that chapter *)
  pages = Int,
  anchor = Int,         (* the content node at that page's start, -1 none *)
  file_size = Int,      (* the file's bytes *)
  cover = image_type,   (* the cover image's type, NotAnImage when none *)
  done = Int,           (* 1 when the last page was reached *)
  series_position = Int,  (* its position in its series: 0 when none is given, else its hundredths plus 10000001 (epub_xml's series_position_of) *)
  collections = Int,    (* the collections it is in: collection j is bit j *)
  minutes_read = Int,   (* the minutes it has been read (a page turned on
                           within 3 minutes of the one before counts its
                           minutes) *)
  pages_read = Int,     (* the pages turned on those minutes counted *)
  finished_at = Int,    (* when its last page was first reached, 0 when
                           not known *)
  (* when the shelf, the collections it is in and its being finished
     (done and finished_at) last changed: stamps (clock.bats), 0 never,
     which sync compares (the latest change wins) *)
  shelf_modified = Int,
  collections_modified = Int,
  finished_modified = Int,
  (* the minutes it has been read and the pages turned on them on the
     other devices sync knows of, as it last saw them *)
  minutes_elsewhere = Int,
  pages_elsewhere = Int,
  (* when its place last changed: the stamp of this device's last move
     in it, or of the change another device made that was taken; 0
     never (a place kept before places were dated) *)
  place_modified = Int,
  (* the stamp of the latest place another device read that the reader
     declined here (its offer dismissed), 0 none: neither offered nor
     taken again *)
  place_declined = Int,
  (* how far through the book the place is, weighted by the chapters' sizes
     as the reader's footer weighs them, in thousandths plus one when the
     reader has worked it out, 0 when not (a book read before it was kept):
     decoded once, into a progress_basis, by _progress *)
  progress_weighted = Int,
  (* the direction of the title and of the author as the package gives them,
     title * 1 + author * 4, each 0 unset, 1 ltr, 2 rtl, 3 auto: the number of its
     text_direction (keyword: stored choice) *)
  text_directions = Int,
  (* the want-to-read mark, 1 marked, 0 not, and when it last changed (a
     stamp, 0 never), which sync compares (the latest change wins) *)
  want_to_read = Int,
  want_modified = Int
}

(* The number of the title's direction in a book's directions *)
fn _title_direction (directions: Int): Int = directions - 4 * (directions / 4)

(* The books whose record holds a choice this version does not know (keyword: stored choice): the shelf's stamp as it is
   stored, and which of the choices that a book's defaults could be taken for *)
datavtype choices_unread(int) =
  | ChoicesAllRead(0) of ()
  | {count:nat} ChoicesUnread(count + 1) of (@{ id_high = Int, id_low = Int, shelf_known = bool, shelf_modified = Int, directions_known = bool }, choices_unread(count))

vtypedef choices_unread_held = [count:nat] choices_unread(count)

val _choices_unread = ref<choices_unread_held>(ChoicesAllRead())

fn _choices_unread_swap (next: choices_unread_held): choices_unread_held = let
  var previous: choices_unread_held = next
  val () = ref_exch_elt<choices_unread_held>(_choices_unread, previous)
in previous end

fun _choices_unread_free {count:nat} .<count>. (list: choices_unread(count)): void =
  case+ list of
  | ~ChoicesAllRead() => ()
  | ~ChoicesUnread(_, rest) => _choices_unread_free(rest)

(* list as the books whose choices were not all read *)
fn _choices_unread_put (list: choices_unread_held): void = _choices_unread_free(_choices_unread_swap(list))

(* What was read of a book's choices, kept when one is not known *)
fn _choices_found (id_high: Int, id_low: Int, shelf_modified: Int, read: book_choices): void =
  if read.not_known <= 0 then ()
  else _choices_unread_put(ChoicesUnread(@{ id_high = id_high, id_low = id_low, shelf_known = read.shelf_known,
    shelf_modified = shelf_modified, directions_known = read.directions_known }, _choices_unread_swap(ChoicesAllRead())))

(* Whether the shelf, or else the directions, of these numbers stand in for a record's not known *)
fun _stands_in {count:nat} .<count>. (list: !choices_unread(count), nums: bnums, shelf: bool): bool =
  case+ list of
  | ChoicesAllRead() => false
  | ChoicesUnread(one, rest) =>
    if (if one.id_high = nums.id_high then one.id_low = nums.id_low else false) then
      (if shelf then (if one.shelf_known then false else one.shelf_modified = nums.shelf_modified) else ~one.directions_known)
    else _stands_in(rest, nums, shelf)

fn _is_stand_in (nums: bnums, shelf: bool): bool = let
  val list = _choices_unread_swap(ChoicesAllRead())
  val found = _stands_in(list, nums, shelf)
  val () = _choices_unread_put(list)
in found end

(* Whether the shelf these numbers have is one the reader or a record chose: it is not when the record's is one this
   version does not know and nothing has moved the book since *)
#pub fn lib_shelf_known (nums: bnums): bool

implement lib_shelf_known (nums) = ~_is_stand_in(nums, true)

fn _directions_known (nums: bnums): bool = ~_is_stand_in(nums, false)

(* Whether a book of the records read had a choice whose name was lost with its group (keyword: stored choice) *)
val _choice_names_lost = ref<bool>(false)

(* A choice of a book lost or not known is said: the book is shown without it *)
fn _choices_told (): void = let
  val list = _choices_unread_swap(ChoicesAllRead())
  val any = (case+ list of ChoicesAllRead() => false | ChoicesUnread(_, _) => true): bool
  val () = _choices_unread_put(list)
in if !_choice_names_lost then notice_say(DetailsDamaged()) else if any then notice_say(BookChoiceNotKnown()) else () end

(* A book: its title and author (1 to 255 bytes), its series' name (0
   to 255 bytes, in an array one longer) and its numbers *)
#pub datavtype book =
  | {title_loc,author_loc,series_loc:agz}{title_len,author_len:pos | title_len < 256; author_len < 256}
    {series_len:nat | series_len < 256}
    Book of ($A.arr(byte, title_loc, title_len), int title_len, $A.arr(byte, author_loc, author_len), int author_len,
             $A.arr(byte, series_loc, series_len + 1), int series_len, bnums)

#pub stadef LIB_MAX = 100000

#pub datavtype books(int) =
  | books_nil(0) of ()
  | {count:nat} books_cons(count + 1) of (book, books(count))

fn book_free (book: book): void = let
  val+ ~Book(title, _, author, _, series, _, _) = book
  val () = $A.free<byte>(title)
  val () = $A.free<byte>(series)
in $A.free<byte>(author) end

fun books_free {count:nat} .<count>. (books: books(count)): void =
  case+ books of
  | ~books_nil() => ()
  | ~books_cons(book, rest) => let val () = book_free(book) in books_free(rest) end

(* ============================================================
   The library, and what the library view shows of it
   ============================================================ *)

datavtype lib_cell =
  | {count:nat | count <= LIB_MAX} LibCell of (books(count), int count)

val _lib = ref<lib_cell>(LibCell(books_nil(), 0))
val _next_key = ref<Int>(1)

(* The order a number of the view stands for (library_view_state); last opened for any
   other *)
#pub fn sort_of_code (code: int): sort_order

implement sort_of_code (code) = let
  val code = g1ofg0(code)
in if code < 0 then LastOpened() else if code < 5 then sort_order_of_number(code) else LastOpened() end

val _sort_order = ref<sort_order>(LastOpened())
val _shelf = ref<shelf>(OnShelf())
(* The library view's render: an image that arrives after another
   render is not shown *)
val _render_gen = ref<int>(0)

(* The search query, lowercased *)
datavtype query =
  | {l:agz}{n:pos | n < 256} QuerySome of ($A.arr(byte, l, n), int n)
  | QueryNone of ()

val _query = ref<query>(QueryNone())

fn lib_take (): lib_cell = let
  var cell: lib_cell = LibCell(books_nil(), 0)
  val () = ref_exch_elt<lib_cell>(_lib, cell)
in cell end

fn lib_put (cell: lib_cell): void = let
  var current: lib_cell = cell
  val () = ref_exch_elt<lib_cell>(_lib, current)
  val+ ~LibCell(books, _) = current
in books_free(books) end

fn query_take (): query = let
  var taken: query = QueryNone()
  val () = ref_exch_elt<query>(_query, taken)
in taken end

fn query_put (query: query): void = let
  var current: query = query
  val () = ref_exch_elt<query>(_query, current)
in
  case+ current of
  | ~QuerySome(query_bytes, _) => $A.free<byte>(query_bytes)
  | ~QueryNone() => ()
end

#pub fn lib_count (): [count:nat | count <= LIB_MAX] int count

implement lib_count () = let
  val cell = lib_take()
  val+ LibCell(_, count) = cell
  val () = lib_put(cell)
in count end

#pub fn lib_sort_get (): sort_order
implement lib_sort_get () = !_sort_order

#pub fn lib_shelf_get (): shelf
implement lib_shelf_get () = !_shelf

(* ============================================================
   Ids and keys
   ============================================================ *)

(* The value of hex digit byte_value (0 for any other byte) *)
fn _hex_value {byte_value:nat | byte_value < 256} (byte_value: int byte_value): [value:nat | value < 16] int value =
  if byte_value >= 48 then (if byte_value <= 57 then byte_value - 48
    else if byte_value >= 97 then (if byte_value <= 102 then byte_value - 87 else 0) else 0)
  else 0

fn _hex_at {l:agz}{i:nat | i < 64} (digest: !$A.arr(byte, l, 64), i: int i): [value:nat | value < 16] int value =
  _hex_value($AR.low_byte(byte2int0($A.get<byte>(digest, i))))

(* The 7 hex digits digest[start, start + 7) *)
fn _seven_hex {l:agz}{start:nat | start + 7 <= 64} (digest: !$A.arr(byte, l, 64), start: int start): Int =
  ((((((_hex_at(digest, start) * 16 + _hex_at(digest, start + 1)) * 16 + _hex_at(digest, start + 2)) * 16
    + _hex_at(digest, start + 3)) * 16 + _hex_at(digest, start + 4)) * 16 + _hex_at(digest, start + 5)) * 16
    + _hex_at(digest, start + 6))

(* A book's id from its SHA-256 in hex *)
#pub fn lib_id_of_hex {l:agz} (digest: !$A.arr(byte, l, 64)): @(Int, Int)

implement lib_id_of_hex (digest) = @(_seven_hex(digest, 0), _seven_hex(digest, 7))

(* ============================================================
   Finding books
   ============================================================ *)

fun _find {count:nat}{i:nat} .<count>. (books: !books(count), id_high: int, id_low: int, i: int i): [found:int | found >= ~1] int found =
  case+ books of
  | books_nil() => ~1
  | books_cons(book, rest) => let
      val+ Book(_, _, _, _, _, _, nums) = book
    in if nums.id_high = id_high then (if nums.id_low = id_low then i else _find(rest, id_high, id_low, i + 1))
       else _find(rest, id_high, id_low, i + 1) end

(* The index of the book with this id, or -1 *)
#pub fn lib_find (id_high: int, id_low: int): [found:int | found >= ~1] int found

implement lib_find (id_high, id_low) = let
  val cell = lib_take()
  val+ @LibCell(books, _) = cell
  val found = _find(books, id_high, id_low, 0)
  prval () = fold@(cell)
  val () = lib_put(cell)
in found end

fun _find_key {count:nat}{i:nat} .<count>. (books: !books(count), key: int, i: int i): [found:int | found >= ~1] int found =
  case+ books of
  | books_nil() => ~1
  | books_cons(book, rest) => let
      val+ Book(_, _, _, _, _, _, nums) = book
    in if nums.key = key then i else _find_key(rest, key, i + 1) end

fun _find_id {count:nat}{i:nat} .<count>. (books: !books(count), id_high: Int, id_low: Int, i: int i): [found:int | found >= ~1] int found =
  case+ books of
  | books_nil() => ~1
  | books_cons(book, rest) => let
      val+ Book(_, _, _, _, _, _, nums) = book
    in if nums.id_high = id_high then (if nums.id_low = id_low then i else _find_id(rest, id_high, id_low, i + 1))
       else _find_id(rest, id_high, id_low, i + 1) end

(* The index of the book with this id, or -1: a book's id is what it is
   stored by, where its key is only the number it was given this session *)
#pub fn lib_index_of_id (id_high: Int, id_low: Int): [found:int | found >= ~1] int found

implement lib_index_of_id (id_high, id_low) = let
  val cell = lib_take()
  val+ @LibCell(books, _) = cell
  val found = _find_id(books, id_high, id_low, 0)
  prval () = fold@(cell)
  val () = lib_put(cell)
in found end

#pub fn lib_index_of_key (key: int): [found:int | found >= ~1] int found

implement lib_index_of_key (key) = let
  val cell = lib_take()
  val+ @LibCell(books, _) = cell
  val found = _find_key(books, key, 0)
  prval () = fold@(cell)
  val () = lib_put(cell)
in found end

(* The numbers of the book at index (when there is one) *)
fun _nums_at {count:nat}{index:nat} .<count>. (books: !books(count), index: int index): $R.option(bnums) =
  case+ books of
  | books_nil() => $R.none()
  | books_cons(book, rest) =>
    if index = 0 then let val+ Book(_, _, _, _, _, _, nums) = book in $R.some(nums) end
    else _nums_at(rest, index - 1)

#pub fn lib_nums {index:int} (index: int index): $R.option(bnums)

implement lib_nums (index) =
  if index < 0 then $R.none()
  else let
    val cell = lib_take()
    val+ @LibCell(books, _) = cell
    val nums = _nums_at(books, index)
    prval () = fold@(cell)
    val () = lib_put(cell)
  in nums end

(* Sets the numbers of the book at index to changed *)
fun _set_at {count:nat}{index:nat} .<count>. (books: !books(count), index: int index, changed: bnums): void =
  case+ books of
  | books_nil() => ()
  | @books_cons(book, rest) =>
    if index = 0 then let
      val+ @Book(_, _, _, _, _, _, nums) = book
      val () = nums := changed
      prval () = fold@(book)
      prval () = fold@(books)
    in end
    else let
      val () = _set_at(rest, index - 1, changed)
      prval () = fold@(books)
    in end

(* The numbers of the book at index set to changed (a change made from
   what lib_nums read) *)
#pub fn lib_nums_set {index:int} (index: int index, changed: bnums): void

implement lib_nums_set (index, changed) =
  if index < 0 then ()
  else let
    val cell = lib_take()
    val+ @LibCell(books, _) = cell
    val () = _set_at(books, index, changed)
    prval () = fold@(cell)
  in lib_put(cell) end

(* The book with key key: the offer of another device's place, dated
   stamp, declined here; that place is neither offered nor taken again *)
#pub fn lib_place_decline (key: Int, stamp: Int): void

implement lib_place_decline (key, stamp) = let
  val book_index = lib_index_of_key(key)
in
  if book_index < 0 then ()
  else (case+ lib_nums(book_index) of
    | ~$R.none() => ()
    | ~$R.some(nums) => let
        val () = lib_nums_set(book_index, @{
          key = nums.key, id_high = nums.id_high, id_low = nums.id_low, shelf = nums.shelf, added = nums.added, opened = nums.opened,
          chapter = nums.chapter, chapters = nums.chapters, page = nums.page, pages = nums.pages, anchor = nums.anchor,
          file_size = nums.file_size, cover = nums.cover, done = nums.done, series_position = nums.series_position, collections = nums.collections,
          minutes_read = nums.minutes_read, pages_read = nums.pages_read, finished_at = nums.finished_at,
          shelf_modified = nums.shelf_modified, collections_modified = nums.collections_modified,
          finished_modified = nums.finished_modified, minutes_elsewhere = nums.minutes_elsewhere, pages_elsewhere = nums.pages_elsewhere,
          place_modified = nums.place_modified, place_declined = stamp, progress_weighted = nums.progress_weighted, text_directions = nums.text_directions, want_to_read = nums.want_to_read, want_modified = nums.want_modified })
      in lib_save() end)
end

(* The reading on other devices (sync's) of every book, forgotten: what
   sync reads next is summed anew *)
fun _elsewhere_clear {count:nat} .<count>. (books: !books(count)): void =
  case+ books of
  | books_nil() => ()
  | @books_cons(book, rest) => let
      val+ @Book(_, _, _, _, _, _, nums) = book
      val () = nums := @{
        key = nums.key, id_high = nums.id_high, id_low = nums.id_low, shelf = nums.shelf, added = nums.added, opened = nums.opened,
        chapter = nums.chapter, chapters = nums.chapters, page = nums.page, pages = nums.pages, anchor = nums.anchor,
        file_size = nums.file_size, cover = nums.cover, done = nums.done, series_position = nums.series_position, collections = nums.collections, minutes_read = nums.minutes_read, pages_read = nums.pages_read, finished_at = nums.finished_at,
        shelf_modified = nums.shelf_modified, collections_modified = nums.collections_modified,
        finished_modified = nums.finished_modified, minutes_elsewhere = 0, pages_elsewhere = 0,
        place_modified = nums.place_modified, place_declined = nums.place_declined, progress_weighted = nums.progress_weighted, text_directions = nums.text_directions, want_to_read = nums.want_to_read, want_modified = nums.want_modified }
      prval () = fold@(book)
      val () = _elsewhere_clear(rest)
      prval () = fold@(books)
    in end

#pub fn lib_elsewhere_clear (): void
implement lib_elsewhere_clear () = let
  val cell = lib_take()
  val+ @LibCell(books, _) = cell
  val () = _elsewhere_clear(books)
  prval () = fold@(cell)
in lib_put(cell) end

(* minutes more read, and pages turned on them, on another device of
   the book at index *)
#pub fn lib_elsewhere_add {index:int} (index: int index, minutes: Int, pages: Int): void
implement lib_elsewhere_add (index, minutes, pages) =
  if minutes <= 0 then ()
  else (case+ lib_nums(index) of ~$R.none() => () | ~$R.some(nums) => lib_nums_set(index, @{
    key = nums.key, id_high = nums.id_high, id_low = nums.id_low, shelf = nums.shelf, added = nums.added, opened = nums.opened,
    chapter = nums.chapter, chapters = nums.chapters, page = nums.page, pages = nums.pages, anchor = nums.anchor,
    file_size = nums.file_size, cover = nums.cover, done = nums.done, series_position = nums.series_position, collections = nums.collections, minutes_read = nums.minutes_read, pages_read = nums.pages_read, finished_at = nums.finished_at,
    shelf_modified = nums.shelf_modified, collections_modified = nums.collections_modified,
    finished_modified = nums.finished_modified, minutes_elsewhere = nums.minutes_elsewhere + minutes,
    pages_elsewhere = nums.pages_elsewhere + ((if pages > 0 then pages else 0): Int),
    place_modified = nums.place_modified, place_declined = nums.place_declined, progress_weighted = nums.progress_weighted, text_directions = nums.text_directions, want_to_read = nums.want_to_read, want_modified = nums.want_modified }))

(* source[j, source_len) into dest[start + j, start + source_len) *)
fun _copy {source_loc,dest_loc:agz}{source_len,source_size,dest_size:nat | source_len <= source_size}
  {start:nat | start + source_len <= dest_size}{j:nat | j <= source_len} .<source_len - j>.
  (source: !$A.arr(byte, source_loc, source_size), source_len: int source_len,
   dest: !$A.arr(byte, dest_loc, dest_size), start: int start, j: int j): void =
  if j >= source_len then ()
  else let
    val () = $A.set<byte>(dest, start + j, $A.get<byte>(source, j))
  in _copy(source, source_len, dest, start, j + 1) end

(* Which text of a book: its title or its author *)
#pub datatype book_text = TitleText | AuthorText

(* The title or author (which) of the book at index, in a fresh array *)
fun _text_at {count:nat}{index:nat} .<count>. (books: !books(count), index: int index, which: book_text)
  : [l:agz][n:nat | n < 256] @($A.arr(byte, l, n + 1), int n) =
  case+ books of
  | books_nil() => let val empty = $A.alloc<byte>(1) in @(empty, 0) end
  | books_cons(book, rest) =>
    if index = 0 then let
      val+ Book(title, title_len, author, author_len, _, _, _) = book
    in
      case+ which of
      | TitleText() => let
          val text = $A.alloc<byte>(title_len + 1)
          val () = _copy(title, title_len, text, 0, 0)
        in @(text, title_len) end
      | AuthorText() => let
          val text = $A.alloc<byte>(author_len + 1)
          val () = _copy(author, author_len, text, 0, 0)
        in @(text, author_len) end
    end
    else _text_at(rest, index - 1, which)

(* The title or author (which) of the book at index: the bytes and their
   count (0 when there is no such book) in an array one longer *)
#pub fn lib_text {index:int} (index: int index, which: book_text): [l:agz][n:nat | n < 256] @($A.arr(byte, l, n + 1), int n)

implement lib_text (index, which) =
  if index < 0 then let val empty = $A.alloc<byte>(1) in @(empty, 0) end
  else let
    val cell = lib_take()
    val+ @LibCell(books, _) = cell
    val text = _text_at(books, index, which)
    prval () = fold@(cell)
    val () = lib_put(cell)
  in text end

(* ============================================================
   Adding and removing
   ============================================================ *)

(* A book from span [title_start, title_start + title_span) and
   [author_start, author_start + author_span) of data for its title and
   author: the fallbacks when a span is empty or too long *)
fun _series_copy {data_loc,series_loc:agz}{data_len,series_size:pos}{start:nat}
  {series_len:nat | series_len < series_size; start + series_len <= data_len}{j:nat | j <= series_len} .<series_len - j>.
  (data: !$A.borrow(byte, data_loc, data_len), start: int start,
   series: !$A.arr(byte, series_loc, series_size), series_len: int series_len, j: int j): void =
  if j >= series_len then ()
  else let
    val () = $A.set<byte>(series, j, $A.read<byte>(data, start + j))
  in _series_copy(data, start, series, series_len, j + 1) end

(* A series' name from data[start, start + span_len), at most 255 bytes,
   in an array one longer; empty when there is none *)
(* " · N" after the name at text[0, name_len): the position as it was
   written, without a trailing zero ("2", "2.5", "1.25", "0", "-1"); the
   name alone when there is none *)
fn _series_num {l:agz}{name_len:nat} (text: !$A.arr(byte, l, name_len + 20), name_len: int name_len, position: Int)
  : [text_len:nat | text_len <= name_len + 20] int text_len =
  if position <= 0 then name_len
  else let
    val hundredths: int = $AR.sub_int_int(position, 10000001)
    val negative = $AR.lt_int_int(hundredths, 0)
    val magnitude: int = (if negative then $AR.sub_int_int(0, hundredths) else hundredths)
    val whole: int = $AR.div_int_int(magnitude, 100)
    val fraction: int = $AR.sub_int_int(magnitude, $AR.mul_int_int(whole, 100))
    val () = $A.set<byte>(text, name_len, $A.int2byte(32))
    val () = $A.set<byte>(text, name_len + 1, $A.int2byte(194))
    val () = $A.set<byte>(text, name_len + 2, $A.int2byte(183))
    val () = $A.set<byte>(text, name_len + 3, $A.int2byte(32))
    val () = (if negative then $A.set<byte>(text, name_len + 4, $A.int2byte(45)) else ())
    val start = (if negative then name_len + 5 else name_len + 4): [p:int | name_len + 4 <= p; p <= name_len + 5] int p
    val after = $S.int_to_str(text, start, name_len + 20, g1ofg0(whole))
  in
    if fraction <= 0 then after
    else let
      val () = $A.set<byte>(text, after, $A.int2byte(46))
      val tens: int = $AR.div_int_int(fraction, 10)
      val units: int = $AR.sub_int_int(fraction, $AR.mul_int_int(tens, 10))
      val () = $A.set<byte>(text, after + 1, $A.int2byte($AR.low_byte($AR.add_int_int(48, tens))))
    in
      if units <= 0 then after + 2
      else let val () = $A.set<byte>(text, after + 2, $A.int2byte($AR.low_byte($AR.add_int_int(48, units)))) in after + 3 end
    end
  end

fn _series_arr {data_loc:agz}{data_len:pos}{start,span_len:nat | start + span_len <= data_len}
  (data: !$A.borrow(byte, data_loc, data_len), data_len: int data_len, start: int start, span_len: int span_len)
  : [l:agz][name_len:nat | name_len < 256] @($A.arr(byte, l, name_len + 1), int name_len) = let
  val name_len = (if span_len > 255 then 255 else span_len): [name_len:nat | name_len <= span_len; name_len < 256] int name_len
  val name = $A.alloc<byte>(name_len + 1)
  val () = _series_copy(data, start, name, name_len, 0)
in @(name, name_len) end

(* The series line of the book at index, "Name · 2.5": its bytes and their
   count (0 when it has no series or there is no such book) *)
fun _series_line_at {count:nat}{index:nat} .<count>. (books: !books(count), index: int index)
  : [l:agz][size:pos | size <= 300][n:nat | n <= size] @($A.arr(byte, l, size), int n) =
  case+ books of
  | books_nil() => let val empty = $A.alloc<byte>(20) in @(empty, 0) end
  | books_cons(book, rest) =>
    if index = 0 then let
      val+ Book(_, _, _, _, series, series_len, nums) = book
      val text = $A.alloc<byte>(series_len + 20)
      val () = _copy(series, series_len, text, 0, 0)
    in
      if series_len > 0 then let val text_len = _series_num(text, series_len, nums.series_position) in @(text, text_len) end
      else @(text, 0)
    end
    else _series_line_at(rest, index - 1)

#pub fn lib_series_line {index:int} (index: int index): [l:agz][size:pos | size <= 300][n:nat | n <= size] @($A.arr(byte, l, size), int n)

implement lib_series_line (index) =
  if index < 0 then let val empty = $A.alloc<byte>(20) in @(empty, 0) end
  else let
    val cell = lib_take()
    val+ @LibCell(books, _) = cell
    val line = _series_line_at(books, index)
    prval () = fold@(cell)
    val () = lib_put(cell)
  in line end


fn _span_arr {data_loc:agz}{data_len:pos}{start,span_len:nat | start + span_len <= data_len}{fallback_len:pos | fallback_len < 256}
  (data: !$A.borrow(byte, data_loc, data_len), data_len: int data_len, start: int start, span_len: int span_len,
   fallback: string fallback_len)
  : [l:agz][text_len:pos | text_len < 256] @($A.arr(byte, l, text_len), int text_len) =
  if span_len <= 0 then let
    val fallback_len = g1u2i(string1_length(fallback))
    val text = $A.alloc<byte>(fallback_len)
    val () = $A.write_text(text, 0, $A.text_lit(fallback), fallback_len)
  in @(text, fallback_len) end
  else let
    (* the characters its references stand for (Zo&#235; is Zoë), cut at 255 bytes *)
    val take = (if span_len >= 256 then 255 else span_len): [take:pos | take <= span_len; take < 256] int take
    val decoded = $A.alloc<byte>(take)
    val decoded_len = decode_text(data, start, take, decoded)
  in
    if decoded_len <= 0 then let
      val () = $A.free<byte>(decoded)
      val fallback_len = g1u2i(string1_length(fallback))
      val text = $A.alloc<byte>(fallback_len)
      val () = $A.write_text(text, 0, $A.text_lit(fallback), fallback_len)
    in @(text, fallback_len) end
    else let
      val text = $A.alloc<byte>(decoded_len)
      val () = _copy(decoded, decoded_len, text, 0, 0)
      val () = $A.free<byte>(decoded)
    in @(text, decoded_len) end
  end

(* Adds a book: its id, title and author (spans of data), file size and
   cover type; its key. None when the library is full. *)
#pub fn lib_add {data_loc:agz}{data_len:pos}
  {title_start,title_span,author_start,author_span,series_start,series_span:nat |
   title_start + title_span <= data_len; author_start + author_span <= data_len; series_start + series_span <= data_len}
  (id_high: Int, id_low: Int, data: !$A.borrow(byte, data_loc, data_len), data_len: int data_len,
   title_start: int title_start, title_span: int title_span, author_start: int author_start, author_span: int author_span,
   series_start: int series_start, series_span: int series_span, series_index: Int,
   file_size: Int, cover: image_type, now: Int, text_directions: Int): Int

implement lib_add (id_high, id_low, data, data_len, title_start, title_span, author_start, author_span,
                   series_start, series_span, series_index, file_size, cover, now, text_directions) = let
  val cell = lib_take()
  val+ ~LibCell(books, count) = cell
in
  if count >= 100000 then let
    val () = lib_put(LibCell(books, count))
  in ~1 end
  else let
    val key = !_next_key
    val () = !_next_key := key + 1
    val @(title, title_len) = _span_arr(data, data_len, title_start, title_span, "Imported Book")
    val @(author, author_len) = _span_arr(data, data_len, author_start, author_span, "Unknown Author")
    val @(series, series_len) = _series_arr(data, data_len, series_start, series_span)
    val nums = @{
      key = key, id_high = id_high, id_low = id_low, shelf = OnShelf(), added = now, opened = 0,
      chapter = 0, chapters = 0, page = 0, pages = 0, anchor = ~1, file_size = file_size, cover = cover, done = 0,
      series_position = series_index, collections = 0, minutes_read = 0, pages_read = 0, finished_at = 0,
      shelf_modified = 0, collections_modified = 0, finished_modified = 0, minutes_elsewhere = 0, pages_elsewhere = 0,
      place_modified = 0, place_declined = 0, progress_weighted = 0, text_directions = text_directions, want_to_read = 0, want_modified = 0
    }: bnums
    val () = lib_put(LibCell(books_cons(Book(title, title_len, author, author_len, series, series_len, nums), books), count + 1))
  in key end
end

fun _remove_at {count:pos}{index:nat | index < count} .<count>. (books: books(count), index: int index): books(count - 1) = let
  val+ ~books_cons(book, rest) = books
in
  if index = 0 then let val () = book_free(book) in rest end
  else books_cons(book, _remove_at(rest, index - 1))
end

fun _pull {count:pos}{index:nat | index < count} .<count>. (books: books(count), index: int index): @(book, books(count - 1)) = let
  val+ ~books_cons(book, rest) = books
in
  if index = 0 then @(book, rest)
  else let
    val @(pulled, others) = _pull(rest, index - 1)
  in @(pulled, books_cons(book, others)) end
end

(* The series' name of the book at index, from data[start, start +
   span_len) (its file was imported again) *)
fun _series_set_at {count:nat}{data_loc:agz}{data_len:pos}{start,span_len:nat | start + span_len <= data_len} .<count>.
  (books: books(count), index: int, data: !$A.borrow(byte, data_loc, data_len), data_len: int data_len,
   start: int start, span_len: int span_len): books(count) =
  case+ books of
  | ~books_nil() => books_nil()
  | ~books_cons(book, rest) =>
    if index = 0 then let
      val+ ~Book(title, title_len, author, author_len, series, _, nums) = book
      val () = $A.free<byte>(series)
      val @(new_series, new_series_len) = _series_arr(data, data_len, start, span_len)
    in books_cons(Book(title, title_len, author, author_len, new_series, new_series_len, nums), rest) end
    else books_cons(book, _series_set_at(rest, index - 1, data, data_len, start, span_len))

#pub fn lib_series_set {data_loc:agz}{data_len:pos}{start,span_len:nat | start + span_len <= data_len}
  (index: int, data: !$A.borrow(byte, data_loc, data_len), data_len: int data_len, start: int start, span_len: int span_len): void

implement lib_series_set (index, data, data_len, start, span_len) = let
  val cell = lib_take()
  val+ ~LibCell(books, count) = cell
in lib_put(LibCell(_series_set_at(books, index, data, data_len, start, span_len), count)) end

(* Whether the text is exactly "Untitled", the substitute of a lost title *)
fn _is_untitled {l:agz}{n:pos} (text: !$A.arr(byte, l, n), n: int n): bool =
  if n = 8 then
    (if byte2int0($A.get<byte>(text, 0)) = 85 then
       (if byte2int0($A.get<byte>(text, 1)) = 110 then
          (if byte2int0($A.get<byte>(text, 2)) = 116 then
             (if byte2int0($A.get<byte>(text, 3)) = 105 then
                (if byte2int0($A.get<byte>(text, 4)) = 116 then
                   (if byte2int0($A.get<byte>(text, 5)) = 108 then
                      (if byte2int0($A.get<byte>(text, 6)) = 101 then byte2int0($A.get<byte>(text, 7)) = 100 else false)
                    else false)
                 else false)
              else false)
           else false)
        else false)
     else false)
  else false

(* Whether the text is exactly "Unknown", the substitute of a lost author *)
fn _is_unknown {l:agz}{n:pos} (text: !$A.arr(byte, l, n), n: int n): bool =
  if n = 7 then
    (if byte2int0($A.get<byte>(text, 0)) = 85 then
       (if byte2int0($A.get<byte>(text, 1)) = 110 then
          (if byte2int0($A.get<byte>(text, 2)) = 107 then
             (if byte2int0($A.get<byte>(text, 3)) = 110 then
                (if byte2int0($A.get<byte>(text, 4)) = 111 then
                   (if byte2int0($A.get<byte>(text, 5)) = 119 then byte2int0($A.get<byte>(text, 6)) = 110 else false)
                 else false)
              else false)
           else false)
        else false)
     else false)
  else false

(* The book at index, rebuilt from its package where a field holds what stands in for a lost one (quire#510): a title
   that is "Untitled", an author that is "Unknown", a series with no name or no position, no direction of the text, no
   file size are taken from the package the book was read from when the package has them. A field holding a value
   is never changed: the book's own file is the source of what a record lost, not of what it holds *)
fun _rebuild_at {count:nat}{data_loc:agz}{data_len:pos}{title_start,title_span,author_start,author_span,series_start,series_span:nat |
  title_start + title_span <= data_len; author_start + author_span <= data_len; series_start + series_span <= data_len} .<count>.
  (books: books(count), index: int, data: !$A.borrow(byte, data_loc, data_len), data_len: int data_len,
   title_start: int title_start, title_span: int title_span, author_start: int author_start, author_span: int author_span,
   series_start: int series_start, series_span: int series_span, series_position: Int, file_size: Int, text_directions: Int)
  : @(books(count), bool) =
  case+ books of
  | ~books_nil() => @(books_nil(), false)
  | ~books_cons(book, rest) =>
    if index = 0 then let
      val+ ~Book(title, title_len, author, author_len, series, series_len, nums) = book
      val title_lost = (if title_span > 0 then _is_untitled(title, title_len) else false)
      val author_lost = (if author_span > 0 then _is_unknown(author, author_len) else false)
      val series_lost = (if series_len = 0 then series_span > 0 else false)
      val position_lost = (if nums.series_position = 0 then series_position <> 0 else false)
      val directions_lost = (if nums.text_directions = 0 then (if text_directions <> 0 then _directions_known(nums) else false) else false)
      val size_lost = (if nums.file_size <= 0 then file_size > 0 else false)
      val @(new_title, new_title_len) = (if title_lost then let
          val @(text, text_len) = _span_arr(data, data_len, title_start, title_span, "Imported Book")
          val () = $A.free<byte>(title)
        in @(text, text_len) end else @(title, title_len)): [l:agz][k:pos | k < 256] @($A.arr(byte, l, k), int k)
      val @(new_author, new_author_len) = (if author_lost then let
          val @(text, text_len) = _span_arr(data, data_len, author_start, author_span, "Unknown Author")
          val () = $A.free<byte>(author)
        in @(text, text_len) end else @(author, author_len)): [l:agz][k:pos | k < 256] @($A.arr(byte, l, k), int k)
      val @(new_series, new_series_len) = (if series_lost then let
          val @(text, text_len) = _series_arr(data, data_len, series_start, series_span)
          val () = $A.free<byte>(series)
        in @(text, text_len) end else @(series, series_len)): [l:agz][k:nat | k < 256] @($A.arr(byte, l, k + 1), int k)
      var rebuilt: bnums = nums
      val () = (if series_lost || position_lost then rebuilt.series_position := series_position else ())
      val () = (if directions_lost then rebuilt.text_directions := text_directions else ())
      val () = (if size_lost then rebuilt.file_size := file_size else ())
      val changed = (title_lost || author_lost || series_lost || position_lost || directions_lost || size_lost)
    in @(books_cons(Book(new_title, new_title_len, new_author, new_author_len, new_series, new_series_len, rebuilt), rest), changed) end
    else let
      val @(others, changed) = _rebuild_at(rest, index - 1, data, data_len, title_start, title_span, author_start, author_span, series_start, series_span, series_position, file_size, text_directions)
    in @(books_cons(book, others), changed) end

#pub fn lib_rebuild {data_loc:agz}{data_len:pos}{title_start,title_span,author_start,author_span,series_start,series_span:nat |
  title_start + title_span <= data_len; author_start + author_span <= data_len; series_start + series_span <= data_len}
  (index: int, data: !$A.borrow(byte, data_loc, data_len), data_len: int data_len,
   title_start: int title_start, title_span: int title_span, author_start: int author_start, author_span: int author_span,
   series_start: int series_start, series_span: int series_span, series_position: Int, file_size: Int, text_directions: Int): bool

implement lib_rebuild (index, data, data_len, title_start, title_span, author_start, author_span, series_start, series_span, series_position, file_size, text_directions) = let
  val cell = lib_take()
  val+ ~LibCell(books, count) = cell
  val @(rebuilt, changed) = _rebuild_at(books, index, data, data_len, title_start, title_span, author_start, author_span, series_start, series_span, series_position, file_size, text_directions)
  val () = lib_put(LibCell(rebuilt, count))
in changed end

(* Moves the book at index to the front of the library: the sort is
   stable, so of the books opened in the same minute, the one opened
   last comes first *)
#pub fn lib_touch {index:int} (index: int index): void

implement lib_touch (index) = let
  val cell = lib_take()
  val+ ~LibCell(books, count) = cell
in
  if index <= 0 then lib_put(LibCell(books, count))
  else if index >= count then lib_put(LibCell(books, count))
  else let
    val @(pulled, rest) = _pull(books, index)
  in lib_put(LibCell(books_cons(pulled, rest), count)) end
end

(* Removes the book at index from the library. Private: a book is
   removed only when the Trash is emptied, once the dialog lib_ask_harm
   opens is answered Accepted *)
fn _remove {index:int} (index: int index): void = let
  val cell = lib_take()
  val+ ~LibCell(books, count) = cell
in
  if index < 0 then lib_put(LibCell(books, count))
  else if count <= 0 then lib_put(LibCell(books, count))
  else if index >= count then lib_put(LibCell(books, count))
  else lib_put(LibCell(_remove_at(books, index), count - 1))
end

(* Deletes the stored data under the key with this letter of book (id_high, id_low), and in the app the
   IndexedDB copy of the app's earlier runs (stored_delete's; keyword: kv-store), so it does not come back *)
fn _stored_delete {letter:nat | letter < 256} (letter: int letter, id_high: int, id_low: int): void = let
  val key = lib_key(letter, id_high, id_low)
  val @(key_frozen, key_bytes) = $A.freeze<byte>(key)
  val () = stored_delete(key_bytes, 15)
in release_bytes(key_frozen, key_bytes) end

(* Deletes the outside copy under the key with this letter of book (id_high, id_low) where it is kept (the app's
   outside files, and in the app the IndexedDB copy of its earlier runs; in a browser bats-outside), as _stored_delete
   does the store's (keyword: outside-copy) *)
fn _delete_outside {letter:nat | letter < 256} (letter: int letter, id_high: int, id_low: int): void = let
  val key = lib_key(letter, id_high, id_low)
  val @(key_frozen, key_bytes) = $A.freeze<byte>(key)
  val () = outside_book_delete(key_bytes, 15)
in release_bytes(key_frozen, key_bytes) end

(* Sets the shelf of the book at index, and keeps and shows the
   library *)
#pub fn lib_set_shelf {index:int} (index: int index, shelf: shelf): void

implement lib_set_shelf (index, shelf) = let
  val () = (case+ lib_nums(index) of ~$R.none() => () | ~$R.some(nums) => lib_nums_set(index, @{
    key = nums.key, id_high = nums.id_high, id_low = nums.id_low, shelf = shelf, added = nums.added, opened = nums.opened,
    chapter = nums.chapter, chapters = nums.chapters, page = nums.page, pages = nums.pages, anchor = nums.anchor,
    file_size = nums.file_size, cover = nums.cover, done = nums.done, series_position = nums.series_position, collections = nums.collections, minutes_read = nums.minutes_read, pages_read = nums.pages_read, finished_at = nums.finished_at,
    shelf_modified = stamp_now(), collections_modified = nums.collections_modified, finished_modified = nums.finished_modified,
    minutes_elsewhere = nums.minutes_elsewhere, pages_elsewhere = nums.pages_elsewhere,
    place_modified = nums.place_modified, place_declined = nums.place_declined, progress_weighted = nums.progress_weighted, text_directions = nums.text_directions, want_to_read = nums.want_to_read, want_modified = nums.want_modified }))
  val () = lib_save()
in lib_render() end

(* Moves the book at index to the Trash at once: nothing of it is lost,
   and Undo (or Restore, from the Trash) puts it back on the shelf it
   was on *)
#pub fn lib_trash {index:int} (index: int index): void

implement lib_trash (index) =
  case+ lib_nums(index) of
  | ~$R.none() => ()
  | ~$R.some(nums) => let
      val key = nums.key
      val old_shelf = nums.shelf
      (* the toast names the book *)
      val @(title, title_len) = lib_text(index, TitleText())
      val () = lib_set_shelf(index, Trash())
    in
      $P.finish<settled>(undo_offer(MovedToTrash(title, title_len)), llam(how) =>
        case+ how of
        | Undone() => let
            val index_now = lib_index_of_key(key)
          in if index_now >= 0 then lib_set_shelf(index_now, old_shelf) else () end
        | Final() => ())
    end

(* What is stored for book id_high, id_low beside its record, deleted *)
fn _delete_content (id_high: Int, id_low: Int): void = let
  val () = _stored_delete(98, id_high, id_low)
  val () = _stored_delete(99, id_high, id_low)
  (* the annotations, and their CFIs (keyword: annotation-cfi), which stay with them where a newer Quire's record of them is
     kept (keyword: newer form). A delete of the CFIs that fails is ignored, as _stored_delete's: it leaves bytes nothing
     reads; one of the annotations is sent again (keyword: unkept change) *)
  val () = $P.finish<record_change>(stored_record_delete(AnnotationsStored(id_high, id_low)), llam(change) =>
    case+ change of
    | RecordChanged() => _stored_delete(102, id_high, id_low)
    | RecordLeftToNewer() => ()
    | RecordNotChanged() => _stored_delete(102, id_high, id_low))
  (* the accessibility record, and the one of before its words (quire#1653), which is no longer read *)
  val () = _stored_delete(122, id_high, id_low)
  val () = _stored_delete(121, id_high, id_low)
  val () = _stored_delete(104, id_high, id_low)
  val () = _stored_delete(118, id_high, id_low)
  (* the book's file is in both stores (keyword: outside-copy) *)
in _delete_outside(98, id_high, id_low) end

(* The book at index and everything stored for it, deleted: its record first, and the rest once the record is gone. One whose
   record stays (a newer Quire's, or one that could not be read or deleted, which the save of the library then says) keeps
   its file, its cover and its annotations too, for the Quire that reads it (keyword: newer form) *)
fn _delete_book {index:int} (index: int index): void =
  case+ lib_nums(index) of
  | ~$R.none() => ()
  | ~$R.some(nums) => let
      val id_high = nums.id_high
      val id_low = nums.id_low
      val () = $P.finish<book_deleted>(libstore_delete_book(id_high, id_low), llam(deleted) =>
        case+ deleted of
        | BookDeleted() => _delete_content(id_high, id_low)
        | BookKeptForNewer() => newer_form_said(NewerBook())
        | BookNotDeleted() => ())
    in _remove(index) end

(* The index of the first book in the Trash from i on, or -1 *)
fun _first_trashed {i,count:nat | i <= count} .<count - i>. (i: int i, count: int count): [found:int | found >= ~1] int found =
  if i >= count then ~1
  else (case+ lib_nums(i) of
    | ~$R.none() => _first_trashed(i + 1, count)
    | ~$R.some(nums) => if same_shelf(nums.shelf, Trash()) then i else _first_trashed(i + 1, count))

(* Deletes the books in the Trash, at most left of them *)
fun _empty_trash {left:nat} .<left>. (left: int left): void =
  if left <= 0 then ()
  else let
    val index = _first_trashed(0, lib_count())
  in
    if index < 0 then () else let val () = _delete_book(index) in _empty_trash(left - 1) end
  end

(* What of the Trash's books is counted: how many, or their bytes *)
datatype trash_sum = TrashBooks | TrashBytes

(* The sum over the books of the Trash from i on, added to so_far *)
fun _trashed_sum {i,count:nat | i <= count} .<count - i>. (i: int i, count: int count, what: trash_sum, so_far: Int): Int =
  if i >= count then so_far
  else (case+ lib_nums(i) of
    | ~$R.none() => _trashed_sum(i + 1, count, what, so_far)
    | ~$R.some(nums) =>
      if same_shelf(nums.shelf, Trash()) then let
        val step: Int = (case+ what of TrashBooks() => 1 | TrashBytes() => nums.file_size)
      in _trashed_sum(i + 1, count, what, g1ofg0($AR.add_int_int(so_far, step))) end
      else _trashed_sum(i + 1, count, what, so_far))

(* The index of the Trash's book after skip others, or -1 *)
fun _nth_trashed {i,count:nat | i <= count} .<count - i>. (i: int i, count: int count, skip: int): [found:int | found >= ~1] int found =
  if i >= count then ~1
  else (case+ lib_nums(i) of
    | ~$R.none() => _nth_trashed(i + 1, count, skip)
    | ~$R.some(nums) =>
      if same_shelf(nums.shelf, Trash()) then (if skip <= 0 then i else _nth_trashed(i + 1, count, skip - 1))
      else _nth_trashed(i + 1, count, skip))

(* How many things the Trash holds: its books and dictionaries *)
#pub fn lib_trash_things (dictionaries: int): [things:nat] int things

implement lib_trash_things (dictionaries) = let
  val books = _trashed_sum(0, lib_count(), TrashBooks(), 0)
  val held = g1ofg0(dictionaries)
  val others = (if held > 0 then held else 0)
  val things = g1ofg0($AR.add_int_int(books, others))
in if things >= 0 then things else 0 end

(* A place in a sentence's buffer: the sentences are well under 300
   bytes, so a place past that is the last, and every write below has room *)
fn _place (at: int): [place:nat | place <= 300] int place = let
  val here = g1ofg0(at)
in if here < 0 then 0 else if here > 300 then 300 else here end

(* text at buffer[at, at + len) *)
fn _put {l:agz}{size:nat}{at:nat}{len:pos | at + len <= size; len < 256}
  (buffer: !$A.arr(byte, l, size), at: int at, text: string len, len: int len): int(at + len) = let
  val () = $A.write_text(buffer, at, $A.text_lit(text), len)
in at + len end

(* "N one" or "N many" at buffer[at, ...) *)
fn _counted {l:agz}{size:pos | size >= 400}{at:nat | at <= 300}{one_len,many_len:pos | one_len < 20; many_len < 20}
  (buffer: !$A.arr(byte, l, size), size_value: int size, at: int at, count: Int, one: string one_len, one_len: int one_len, many: string many_len, many_len: int many_len): int = let
  val after = $S.int_to_str(buffer, at, size_value, count)
  val after = _place(after)
  val spaced = _put(buffer, after, " ", 1)
in if count = 1 then _put(buffer, spaced, one, one_len) else _put(buffer, spaced, many, many_len) end

(* "N books", "N dictionaries" or both, as the Trash holds them *)
fn _things_phrase {l:agz}{size:pos | size >= 400}{at:nat | at <= 300}
  (buffer: !$A.arr(byte, l, size), size_value: int size, at: int at, books: Int, dictionaries: Int): int =
  if books > 0 then let
    val after = _place(_counted(buffer, size_value, at, books, "book", 4, "books", 5))
  in
    if dictionaries > 0 then let
      val joined = _place(_put(buffer, after, " and ", 5))
    in _counted(buffer, size_value, joined, dictionaries, "dictionary", 10, "dictionaries", 12) end
    else after
  end
  else _counted(buffer, size_value, at, dictionaries, "dictionary", 10, "dictionaries", 12)

(* "Delete 2 books forever?" *)
fn _empty_title {l:agz} (buffer: !$A.arr(byte, l, 400), books: Int, dictionaries: Int): [ended:nat | ended <= 400] int ended = let
  val after = _place(_put(buffer, 0, "Delete ", 7))
  val after = _place(_things_phrase(buffer, 400, after, books, dictionaries))
in _put(buffer, after, " forever?", 9) end

(* The first shown of the Trash's books by their titles, quoted, joined
   by commas and a last "and" (and "and N more" when others are not
   named), from the book after k others *)
fun _titles_list {l:agz}{shown,k:nat | k <= shown} .<shown - k>.
  (buffer: !$A.arr(byte, l, 700), at: int, k: int k, shown: int shown, more: int): int =
  if k >= shown then at
  else let
    val index = _nth_trashed(0, lib_count(), k)
    val joined: int = (if k <= 0 then at
      else if k + 1 = shown then (if more > 0 then _put(buffer, _place(at), ", ", 2) else _put(buffer, _place(at), " and ", 5))
      else _put(buffer, _place(at), ", ", 2))
    val @(title, title_len) = lib_text(index, TitleText())
    val ended = title_put(title, title_len, buffer, _place(joined))
    val () = $A.free<byte>(title)
  in _titles_list(buffer, ended, k + 1, shown, more) end

(* "'A', 'B' and 'C' will be deleted for good, ..." *)
fn _empty_text {l:agz} (buffer: !$A.arr(byte, l, 700), books: Int, dictionaries: Int): [ended:nat | ended <= 700] int ended = let
  val counted = books
  val shown = (if counted > 3 then 3 else if counted > 0 then counted else 0): [shown:nat] int shown
  val named = _titles_list(buffer, 0, 0, shown, counted - shown)
  val named: int = (if counted > shown then let
      val after = _place(_put(buffer, _place(named), " and ", 5))
      val after = _place($S.int_to_str(buffer, after, 700, counted - shown))
    in _put(buffer, after, " more", 5) end
    else named)
  val named: int = (if books > 0 then (if dictionaries > 0 then let
        val after = _place(_put(buffer, _place(named), " and ", 5))
      in _counted(buffer, 700, after, dictionaries, "dictionary", 10, "dictionaries", 12) end
      else named)
    else _counted(buffer, 700, 0, dictionaries, "dictionary", 10, "dictionaries", 12))
in _put(buffer, _place(named), " will be deleted for good, with their reading positions, annotations and files. This cannot be undone.", 102) end

(* The files of the Trash's dictionaries deleted, key by key. No #pub: only
   the Accepted branch of lib_ask_harm, below, can call it, so no other
   module deletes a dictionary's files, as none deletes a book's
   (tests/static/reject/dictionary-files-deleted-elsewhere) *)
fun _dictionary_files_delete {count:nat} .<count>. (keys: dict_file_keys(count)): void =
  case+ keys of
  | ~DictFileKeysNil() => ()
  | ~DictFileKeysCons(key, rest) => let
      val @(key_frozen, key_bytes) = $A.freeze<byte>(key)
      val () = stored_delete(key_bytes, 15)
      val () = release_bytes(key_frozen, key_bytes)
    in _dictionary_files_delete(rest) end

(* The same files, when the list without the dictionaries was not kept: the list stored still names them, so they are deleted
   once one without them is, which is sent again at the next save (keyword: unkept change) *)
fun _dictionary_files_release {count:nat} .<count>. (keys: dict_file_keys(count)): void =
  case+ keys of
  | ~DictFileKeysNil() => ()
  | ~DictFileKeysCons(key, rest) => let
      val () = stored_key_release(DictionariesStored(), key)
    in _dictionary_files_release(rest) end

(* fixture: asks-about-harm-with-the-action *)
(* Asks about harm, with the action that does it; if the answer is yes
   (Accepted), it is done. The promise resolves with the answer once
   that is done. HEmptyTrash: every book in the Trash and everything
   stored for it go (and any Undo offer, which could only put back what
   is gone). The question names what goes: how many books, their titles
   (at most 3) and the dictionaries (quire#385) *)
#pub fn lib_ask_harm (harm: harm_asked): $P.promise(reply, $P.Chained)

implement lib_ask_harm (harm) =
  case+ harm of
  | HEmptyTrash() => let
      val books = _trashed_sum(0, lib_count(), TrashBooks(), 0)
      val others = g1ofg0(dict_trash_count())
      val title = $A.alloc<byte>(400)
      val title_len = _empty_title(title, books, others)
      val text = $A.alloc<byte>(700)
      val text_len = _empty_text(text, books, others)
    in $P.and_then<reply><reply>(modal_confirm(harm, title, title_len, text, text_len), llam(answer) =>
      case+ answer of
      | Accepted() => let
          val () = undo_close()
          val () = _empty_trash(lib_count())
          (* the records of the books gone are deleted *)
          val () = lib_save()
          val @(keys, saving) = dict_trash_take()
        in
          $P.and_then<record_change><reply>(saving, llam(change) => let
            (* and the files of the dictionaries in it: this is the one place
               that deletes them (quire#628), once no list stored has them
               (keyword: newer form) *)
            val () = (case+ change of
              | RecordChanged() => _dictionary_files_delete(keys)
              | RecordLeftToNewer() => dict_file_keys_free(keys)
              | RecordNotChanged() => let
                  val () = _dictionary_files_release(keys)
                in save_failed() end)
          in $P.ret<reply>(Accepted()) end) end
      | Declined() => $P.ret<reply>(Declined())) end

(* Each book's key and the shelf it was on *)
#pub datavtype shelved_list(int) =
  | ShelvedNil(0) of ()
  | {count:nat} ShelvedCons(count + 1) of (int, shelf, shelved_list(count))

#pub vtypedef shelved = [count:nat] shelved_list(count)

fun _shelves {i,count:nat | i <= count}{so_far:nat} .<count - i>. (i: int i, count: int count, shelved: shelved_list(so_far))
  : [total:nat] shelved_list(total) =
  if i >= count then shelved
  else (case+ lib_nums(i) of
    | ~$R.none() => _shelves(i + 1, count, shelved)
    | ~$R.some(nums) => _shelves(i + 1, count, ShelvedCons(nums.key, nums.shelf, shelved)))

(* Every book moved to the Trash (nothing of any is lost) *)
fun _trash_all {i,count:nat | i <= count} .<count - i>. (i: int i, count: int count): void =
  if i >= count then ()
  else let
    val () = (case+ lib_nums(i) of ~$R.none() => () | ~$R.some(nums) => lib_nums_set(i, @{
      key = nums.key, id_high = nums.id_high, id_low = nums.id_low, shelf = Trash(), added = nums.added, opened = nums.opened,
      chapter = nums.chapter, chapters = nums.chapters, page = nums.page, pages = nums.pages, anchor = nums.anchor,
      file_size = nums.file_size, cover = nums.cover, done = nums.done, series_position = nums.series_position, collections = nums.collections, minutes_read = nums.minutes_read, pages_read = nums.pages_read, finished_at = nums.finished_at,
      shelf_modified = stamp_now(), collections_modified = nums.collections_modified, finished_modified = nums.finished_modified,
      minutes_elsewhere = nums.minutes_elsewhere, pages_elsewhere = nums.pages_elsewhere,
    place_modified = nums.place_modified, place_declined = nums.place_declined, progress_weighted = nums.progress_weighted, text_directions = nums.text_directions, want_to_read = nums.want_to_read, want_modified = nums.want_modified }))
  in _trash_all(i + 1, count) end

(* Each book of shelved put back on its shelf *)
fun _unshelve {count:nat} .<count>. (shelved: shelved_list(count)): void =
  case+ shelved of
  | ~ShelvedNil() => ()
  | ~ShelvedCons(key, shelf, rest) => let
      val index = lib_index_of_key(key)
      val () = (if index >= 0 then (case+ lib_nums(index) of ~$R.none() => () | ~$R.some(nums) => lib_nums_set(index, @{
          key = nums.key, id_high = nums.id_high, id_low = nums.id_low, shelf = shelf, added = nums.added, opened = nums.opened,
          chapter = nums.chapter, chapters = nums.chapters, page = nums.page, pages = nums.pages, anchor = nums.anchor,
          file_size = nums.file_size, cover = nums.cover, done = nums.done, series_position = nums.series_position, collections = nums.collections, minutes_read = nums.minutes_read, pages_read = nums.pages_read, finished_at = nums.finished_at,
          shelf_modified = stamp_now(), collections_modified = nums.collections_modified, finished_modified = nums.finished_modified,
          minutes_elsewhere = nums.minutes_elsewhere, pages_elsewhere = nums.pages_elsewhere,
    place_modified = nums.place_modified, place_declined = nums.place_declined, progress_weighted = nums.progress_weighted, text_directions = nums.text_directions, want_to_read = nums.want_to_read, want_modified = nums.want_modified })) else ())
    in _unshelve(rest) end

(* The key and shelf of each book in the Trash from i on, added to shelved *)
fun _trashed_shelves {i,count:nat | i <= count}{so_far:nat} .<count - i>. (i: int i, count: int count, shelved: shelved_list(so_far))
  : [total:nat] shelved_list(total) =
  if i >= count then shelved
  else (case+ lib_nums(i) of
    | ~$R.none() => _trashed_shelves(i + 1, count, shelved)
    | ~$R.some(nums) =>
      if same_shelf(nums.shelf, Trash()) then _trashed_shelves(i + 1, count, ShelvedCons(nums.key, nums.shelf, shelved))
      else _trashed_shelves(i + 1, count, shelved))

(* Every book in the Trash put on the shelf, as a single Restore does *)
fun _restore_trashed {i,count:nat | i <= count} .<count - i>. (i: int i, count: int count): void =
  if i >= count then ()
  else let
    val () = (case+ lib_nums(i) of
      | ~$R.none() => ()
      | ~$R.some(nums) =>
        if same_shelf(nums.shelf, Trash()) then lib_nums_set(i, @{
          key = nums.key, id_high = nums.id_high, id_low = nums.id_low, shelf = OnShelf(), added = nums.added, opened = nums.opened,
          chapter = nums.chapter, chapters = nums.chapters, page = nums.page, pages = nums.pages, anchor = nums.anchor,
          file_size = nums.file_size, cover = nums.cover, done = nums.done, series_position = nums.series_position, collections = nums.collections, minutes_read = nums.minutes_read, pages_read = nums.pages_read, finished_at = nums.finished_at,
          shelf_modified = stamp_now(), collections_modified = nums.collections_modified, finished_modified = nums.finished_modified,
          minutes_elsewhere = nums.minutes_elsewhere, pages_elsewhere = nums.pages_elsewhere,
          place_modified = nums.place_modified, place_declined = nums.place_declined, progress_weighted = nums.progress_weighted, text_directions = nums.text_directions, want_to_read = nums.want_to_read, want_modified = nums.want_modified })
        else ())
  in _restore_trashed(i + 1, count) end

(* The Trash's Restore all books (quire#494): every book in the Trash back
   on the shelf at once, nothing lost. What it returns is the books it
   moved and the shelf each was on (the Trash), which lib_untrash_all
   puts back if the reader undoes it, or lib_shelved_free lets go *)
#pub fn lib_restore_all (): shelved

implement lib_restore_all () = let
  val count = lib_count()
  val moved = _trashed_shelves(0, count, ShelvedNil())
  val () = _restore_trashed(0, count)
  val () = lib_save()
  val () = lib_render()
in moved end

(* A factory reset's part in the library: every book moved to the Trash,
   where it can still be restored. What it returns is each book's shelf
   before, which lib_untrash_all puts back, or lib_shelved_free lets go *)
#pub fn lib_trash_all (): shelved

implement lib_trash_all () = let
  val count = lib_count()
  val shelved = _shelves(0, count, ShelvedNil())
  val () = _trash_all(0, count)
  val () = lib_save()
  val () = lib_render()
in shelved end

(* Each book of shelved put back on its shelf *)
#pub fn lib_untrash_all (shelved: shelved): void
implement lib_untrash_all (shelved) = let
  val () = _unshelve(shelved)
  val () = lib_save()
in lib_render() end

fun _shelved_free {count:nat} .<count>. (shelved: shelved_list(count)): void =
  case+ shelved of
  | ~ShelvedNil() => ()
  | ~ShelvedCons(_, _, rest) => _shelved_free(rest)

(* shelved, let go: the reset was not undone *)
#pub fn lib_shelved_free (shelved: shelved): void
implement lib_shelved_free (shelved) = _shelved_free(shelved)

(* ============================================================
   Sorting
   ============================================================ *)

fn _lower (byte_value: int): int =
  if byte_value >= 65 then (if byte_value <= 90 then byte_value + 32 else byte_value) else byte_value

(* How one text compares with another *)
datatype comparison = Before | Same | After

(* The base letter of each character from U+00C0 to U+017F (Latin-1 Supplement and Latin Extended-A), in
   lower case, so that Ł sorts under L and ë under E; '?' where the character is not a letter with a
   base (× ÷ and the like), which then sorts by its code point. Made by scripts/ from Unicode's
   decompositions, with the letters that do not decompose (Æ Ð Ø Þ ß Đ Ħ ı Ł Œ and the like) given the
   letter an alphabetical list puts them under. *)
fn _latin_base {k:nat | k < 192} (k: int k): int =
  char2int0(string_get_at("aaaaaaaceeeeiiiidnooooo?ouuuuytsaaaaaaaceeeeiiiidnooooo?ouuuuytyaaaaaaccccccccddddeeeeeeeeeegggggggghhhhiiiiiiiiiiiijjkkkllllllllllnnnnnnnnnoooooooorrrrrrssssssssttttttuuuuuuuuuuuuwwyyyzzzzzzs", k))

(* The code point folded for comparison: lower case, and a Latin letter with an accent as its base letter *)
fn _fold (code_point: int): int =
  if code_point < 128 then _lower(code_point)
  else if code_point < 192 then code_point
  else if code_point > 383 then code_point
  else let
    val k = g1ofg0(code_point - 192)
    val base = (if k >= 0 then (if k < 192 then _latin_base(k) else 63) else 63): int
  in if base = 63 then code_point else base end

(* The folded character at text[i] (UTF-8) and the index after it *)
fn _key {l:agz}{size,len:nat | len <= size}{i:nat | i < len}
  (text: !$A.arr(byte, l, size), len: int len, i: int i): [j:int | i < j; j <= len] @(int, int j) = let
  val lead = byte2int0($A.get<byte>(text, i))
in
  if lead < 192 then @(_fold(lead), i + 1)
  else if lead < 224 then
    (if i + 1 < len then @(_fold((lead - 192) * 64 + (byte2int0($A.get<byte>(text, i + 1)) - 128)), i + 2) else @(lead, i + 1))
  else if lead < 240 then
    (if i + 2 < len then @((lead - 224) * 4096 + (byte2int0($A.get<byte>(text, i + 1)) - 128) * 64 + (byte2int0($A.get<byte>(text, i + 2)) - 128), i + 3) else @(lead, i + 1))
  else if i + 3 < len then
    @((lead - 240) * 262144 + (byte2int0($A.get<byte>(text, i + 1)) - 128) * 4096 + (byte2int0($A.get<byte>(text, i + 2)) - 128) * 64 + (byte2int0($A.get<byte>(text, i + 3)) - 128), i + 4)
  else @(lead, i + 1)
end

(* first[0, first_len) before second[0, second_len), letters in any case and without their accents
   (the collation of a library sorted by title: Łukasz is under L), from first[i] and second[j] *)
fun _less_from {first_loc,second_loc:agz}{first_len,second_len:nat}
  {first_size,second_size:nat | first_len <= first_size; second_len <= second_size}{i,j:nat | i <= first_len; j <= second_len} .<first_len - i>.
  (first: !$A.arr(byte, first_loc, first_size), first_len: int first_len, i: int i,
   second: !$A.arr(byte, second_loc, second_size), second_len: int second_len, j: int j): comparison =
  if i >= first_len then (if j >= second_len then Same() else Before())
  else if j >= second_len then After()
  else let
    val @(first_key, next_first) = _key(first, first_len, i)
    val @(second_key, next_second) = _key(second, second_len, j)
  in if first_key < second_key then Before() else if first_key > second_key then After()
     else _less_from(first, first_len, next_first, second, second_len, next_second) end

fn _less {first_loc,second_loc:agz}{first_len,second_len:nat}
  {first_size,second_size:nat | first_len <= first_size; second_len <= second_size}{i:nat | i <= first_len; i <= second_len}
  (first: !$A.arr(byte, first_loc, first_size), first_len: int first_len,
   second: !$A.arr(byte, second_loc, second_size), second_len: int second_len, i: int i): comparison =
  _less_from(first, first_len, i, second, second_len, i)

fn _is_before (c: comparison): bool = case+ c of Before() => true | _ => false

(* ============================================================
   A book that looks like another (quire#425)
   ============================================================ *)

fn _is_space (byte_value: int): bool =
  if byte_value = 32 then true else if byte_value = 9 then true else if byte_value = 10 then true else byte_value = 13

(* The first of text[0, n) from i on that is not white space; n when none is *)
fun _spaces_before {l:agz}{n:pos}{i:nat | i <= n} .<n - i>.
  (text: !$A.arr(byte, l, n), n: int n, i: int i): [start:nat | start <= n] int start =
  if i >= n then n
  else if _is_space(byte2int0($A.get<byte>(text, i))) then _spaces_before(text, n, i + 1)
  else i

(* The end of text[0, stop) without the white space that ends it *)
fun _spaces_after {l:agz}{n:pos}{stop:nat | stop <= n} .<stop>.
  (text: !$A.arr(byte, l, n), n: int n, stop: int stop): [kept:nat | kept <= stop] int kept =
  if stop <= 0 then 0
  else if _is_space(byte2int0($A.get<byte>(text, stop - 1))) then _spaces_after(text, n, stop - 1)
  else stop

(* first[first_start, first_start + len) and second[second_start, second_start + len)
   are the same letters in any case *)
fun _same_letters {first_loc,second_loc:agz}{first_size,second_size:pos}{first_start,second_start,len:nat | first_start + len <= first_size; second_start + len <= second_size}{j:nat | j <= len} .<len - j>.
  (first: !$A.arr(byte, first_loc, first_size), first_start: int first_start,
   second: !$A.arr(byte, second_loc, second_size), second_start: int second_start, len: int len, j: int j): bool =
  if j >= len then true
  else if _lower(byte2int0($A.get<byte>(first, first_start + j))) <> _lower(byte2int0($A.get<byte>(second, second_start + j))) then false
  else _same_letters(first, first_start, second, second_start, len, j + 1)

(* Whether two texts are the same title (or author) as the library shows
   them: the same letters, case and the white space around them ignored *)
fn _same_text {first_loc,second_loc:agz}{first_size,second_size:pos}
  (first: !$A.arr(byte, first_loc, first_size), first_size: int first_size,
   second: !$A.arr(byte, second_loc, second_size), second_size: int second_size): bool = let
  val first_start = _spaces_before(first, first_size, 0)
  val first_stop = _spaces_after(first, first_size, first_size)
  val second_start = _spaces_before(second, second_size, 0)
  val second_stop = _spaces_after(second, second_size, second_size)
in
  if first_stop < first_start then second_stop <= second_start
  else if second_stop < second_start then false
  else if first_stop - first_start <> second_stop - second_start then false
  else _same_letters(first, first_start, second, second_start, first_stop - first_start, 0)
end

fun _similar_at {count:nat}{title_loc,author_loc:agz}{title_size,author_size:pos}{i:nat} .<count>.
  (books: !books(count), title: !$A.arr(byte, title_loc, title_size), title_size: int title_size,
   author: !$A.arr(byte, author_loc, author_size), author_size: int author_size, i: int i): [found:int | found >= ~1] int found =
  case+ books of
  | books_nil() => ~1
  | books_cons(book, rest) => let
      val+ Book(book_title, book_title_len, book_author, book_author_len, _, _, nums) = book
      val same = (if same_shelf(nums.shelf, Trash()) then false
        else if _same_text(book_title, book_title_len, title, title_size) then _same_text(book_author, book_author_len, author, author_size)
        else false): bool
    in if same then i else _similar_at(rest, title, title_size, author, author_size, i + 1) end

(* The index of a book in the library that looks like the one whose title
   is data[title_start, title_start + title_span) and author
   data[author_start, author_start + author_span): the same title and
   author, as the library shows them (case and the white space around
   them ignored), a book not in the Trash. None (-1) when the title is
   empty (every book that names none would be taken for another), and
   the author is compared as the library shows it ("Unknown Author" when
   there is none) *)
#pub fn lib_find_similar {data_loc:agz}{data_len:pos}{title_start,title_span,author_start,author_span:nat | title_start + title_span <= data_len; author_start + author_span <= data_len}
  (data: !$A.borrow(byte, data_loc, data_len), data_len: int data_len, title_start: int title_start, title_span: int title_span,
   author_start: int author_start, author_span: int author_span): [found:int | found >= ~1] int found

implement lib_find_similar (data, data_len, title_start, title_span, author_start, author_span) =
  if title_span <= 0 then ~1
  else let
    val @(title, title_len) = _span_arr(data, data_len, title_start, title_span, "Imported Book")
    val @(author, author_len) = _span_arr(data, data_len, author_start, author_span, "Unknown Author")
    val cell = lib_take()
    val+ @LibCell(books, _) = cell
    val found = _similar_at(books, title, title_len, author, author_len, 0)
    prval () = fold@(cell)
    val () = lib_put(cell)
    val () = $A.free<byte>(title)
    val () = $A.free<byte>(author)
  in found end

(* Whether a book comes before another whose dates are the same (books
   imported in one minute): by title (as by_title compares them), then
   by id, so the order is one, whatever order the books were read in *)
fn _tie_before (by_title: comparison, first_nums: bnums, second_nums: bnums): bool =
  case+ by_title of
  | Before() => true
  | After() => false
  | Same() =>
    if first_nums.id_high <> second_nums.id_high then first_nums.id_high < second_nums.id_high
    else first_nums.id_low < second_nums.id_low

(* Whether first comes before second in order *)
fn _before (first: !book, second: !book, order: sort_order): bool = let
  val+ Book(first_title, first_title_len, first_author, first_author_len, first_series, first_series_len, first_nums) = first
  val+ Book(second_title, second_title_len, second_author, second_author_len, second_series, second_series_len, second_nums) = second
in
  (* by series: each series together, in its numbers' order, then the
     books of none, by title *)
  case+ order of
  | BySeries() => (if first_series_len > 0 then (if second_series_len > 0 then
      (case+ _less(first_series, first_series_len, second_series, second_series_len, 0) of
       | Before() => true
       | After() => false
       | Same() =>
         (* a book of no position after those that have one *)
         if first_nums.series_position <> second_nums.series_position then
           (if first_nums.series_position = 0 then false
            else if second_nums.series_position = 0 then true
            else first_nums.series_position < second_nums.series_position)
         else _is_before(_less(first_title, first_title_len, second_title, second_title_len, 0)))
      else true)
    else (if second_series_len > 0 then false else _is_before(_less(first_title, first_title_len, second_title, second_title_len, 0))))
  | ByTitle() => _is_before(_less(first_title, first_title_len, second_title, second_title_len, 0))
  | ByAuthor() =>
    (case+ _less(first_author, first_author_len, second_author, second_author_len, 0) of
     | Before() => true
     | After() => false
     | Same() => _is_before(_less(first_title, first_title_len, second_title, second_title_len, 0)))
  | DateAdded() => (if first_nums.added <> second_nums.added then first_nums.added > second_nums.added
        else _tie_before(_less(first_title, first_title_len, second_title, second_title_len, 0), first_nums, second_nums))
  | LastOpened() => (if first_nums.opened <> second_nums.opened then first_nums.opened > second_nums.opened
        else if first_nums.added <> second_nums.added then first_nums.added > second_nums.added
        else _tie_before(_less(first_title, first_title_len, second_title, second_title_len, 0), first_nums, second_nums))
end

fun _insert {count:nat} .<count>. (book: book, books: books(count), order: sort_order): books(count + 1) =
  case+ books of
  | ~books_nil() => books_cons(book, books_nil())
  | ~books_cons(other, rest) =>
    if _before(book, other, order) then books_cons(book, books_cons(other, rest))
    else books_cons(other, _insert(book, rest, order))

fun _sort {count,sorted_count:nat} .<count>. (books: books(count), sorted: books(sorted_count), order: sort_order)
  : books(count + sorted_count) =
  case+ books of
  | ~books_nil() => sorted
  | ~books_cons(book, rest) => _sort(rest, _insert(book, sorted, order), order)

(* Sorts the library in order (and keeps order for later sorts) *)
#pub fn lib_sort (order: sort_order): void

implement lib_sort (order) = let
  val () = !_sort_order := order
  val cell = lib_take()
  val+ ~LibCell(books, count) = cell
in lib_put(LibCell(_sort(books, books_nil(), order), count)) end

(* ============================================================
   Collections: a reader's own groups of books
   ============================================================ *)

(* At most COLL_MAX collections, each named by 1 to COLL_NAME bytes (in
   an array one longer). A book is in collection j when bit j of its
   cols is set, and can be in any number of them *)
#pub stadef COLL_MAX = 8
#pub stadef COLL_NAME = 40

datavtype colls(int) =
  | colls_nil(0) of ()
  | {count:nat}{name_loc:agz}{name_len:pos | name_len <= COLL_NAME}
    colls_cons(count + 1) of ($A.arr(byte, name_loc, name_len + 1), int name_len, colls(count))

datavtype coll_cell =
  | {count:nat | count <= COLL_MAX} CollCell of (colls(count), int count)

val _colls = ref<coll_cell>(CollCell(colls_nil(), 0))

(* The collection the library view shows, -1 for none: every book *)
val _coll_shown = ref<int>(~1)

fun colls_free {count:nat} .<count>. (collections: colls(count)): void =
  case+ collections of
  | ~colls_nil() => ()
  | ~colls_cons(name, _, rest) => let val () = $A.free<byte>(name) in colls_free(rest) end

fn colls_take (): coll_cell = let
  var cell: coll_cell = CollCell(colls_nil(), 0)
  val () = ref_exch_elt<coll_cell>(_colls, cell)
in cell end

fn colls_put (cell: coll_cell): void = let
  var current: coll_cell = cell
  val () = ref_exch_elt<coll_cell>(_colls, current)
  val+ ~CollCell(collections, _) = current
in colls_free(collections) end

#pub fn lib_coll_count (): [count:nat | count <= COLL_MAX] int count
implement lib_coll_count () = let
  val cell = colls_take()
  val+ CollCell(_, count) = cell
  val () = colls_put(cell)
in count end

(* Where a name typed into typed[0, typed_len) starts: past the spaces
   before it *)
fun _name_start {l:agz}{size:pos}{typed_len:nat | typed_len <= size}{i:nat | i <= typed_len} .<typed_len - i>.
  (typed: !$A.arr(byte, l, size), typed_len: int typed_len, i: int i): [start:nat | i <= start; start <= typed_len] int start =
  if i >= typed_len then i
  else if byte2int0($A.get<byte>(typed, i)) <= 32 then _name_start(typed, typed_len, i + 1)
  else i

(* Where it ends: before the spaces after it *)
fun _name_end {l:agz}{size:pos}{start,stop:nat | start <= stop; stop <= size} .<stop - start>.
  (typed: !$A.arr(byte, l, size), start: int start, stop: int stop): [found:nat | start <= found; found <= stop] int found =
  if stop <= start then stop
  else if byte2int0($A.get<byte>(typed, stop - 1)) <= 32 then _name_end(typed, start, stop - 1)
  else stop

(* kept, or fewer, so that the kept bytes from start (of total there) do
   not end inside a letter: the byte after them does not continue one *)
fun _name_cut {l:agz}{size:pos}{start,kept,total:nat | kept <= total; start + total <= size} .<kept>.
  (typed: !$A.arr(byte, l, size), start: int start, kept: int kept, total: int total): [cut:nat | cut <= kept] int cut =
  if kept >= total then kept
  else if kept <= 0 then 0
  else let
    val next_byte = byte2int0($A.get<byte>(typed, start + kept))
  in if next_byte >= 128 && next_byte < 192 then _name_cut(typed, start, kept - 1, total) else kept end

(* source[start + j, start + count) into dest[j, count) *)
fun _copy_from {source_loc,dest_loc:agz}{source_size,dest_size:nat}
  {start,count:nat | start + count <= source_size; count <= dest_size}{j:nat | j <= count} .<count - j>.
  (source: !$A.arr(byte, source_loc, source_size), start: int start, count: int count,
   dest: !$A.arr(byte, dest_loc, dest_size), j: int j): void =
  if j >= count then ()
  else let
    val () = $A.set<byte>(dest, j, $A.get<byte>(source, start + j))
  in _copy_from(source, start, count, dest, j + 1) end

(* total bytes, or a name's most *)
fn _most {total:nat} (total: int total): [kept:nat | kept <= total; kept <= COLL_NAME] int kept =
  if total > 40 then 40 else total

(* The name typed into typed[0, typed_len), made a collection's: without
   the spaces around it, and cut to COLL_NAME bytes between letters; 0
   bytes when nothing is left *)
fn _coll_name {l:agz}{size:pos}{typed_len:nat | typed_len <= size} (typed: !$A.arr(byte, l, size), typed_len: int typed_len)
  : [name_loc:agz][name_len:nat | name_len <= COLL_NAME] @($A.arr(byte, name_loc, name_len + 1), int name_len) = let
  val start = _name_start(typed, typed_len, 0)
  val stop = _name_end(typed, start, typed_len)
  val total = stop - start
  val name_len = _name_cut(typed, start, _most(total), total)
  val name = $A.alloc<byte>(name_len + 1)
  val () = _copy_from(typed, start, name_len, name, 0)
in @(name, name_len) end

fun _colls_insert {count:nat}{name_loc:agz}{name_len:pos | name_len <= COLL_NAME} .<count>.
  (collections: colls(count), position: int, name: $A.arr(byte, name_loc, name_len + 1), name_len: int name_len)
  : colls(count + 1) =
  if position <= 0 then colls_cons(name, name_len, collections)
  else case+ collections of
  | ~colls_nil() => colls_cons(name, name_len, colls_nil())
  | ~colls_cons(other, other_len, rest) => colls_cons(other, other_len, _colls_insert(rest, position - 1, name, name_len))

(* collections without its collection at position, and that
   collection's name *)
fun _colls_remove {count:pos}{position:nat | position < count} .<count>. (collections: colls(count), position: int position)
  : [name_loc:agz][name_len:pos | name_len <= COLL_NAME] @(colls(count - 1), $A.arr(byte, name_loc, name_len + 1), int name_len) = let
  val+ ~colls_cons(first, first_len, rest) = collections
in
  if position = 0 then @(rest, first, first_len)
  else let
    val @(others, name, name_len) = _colls_remove(rest, position - 1)
  in @(colls_cons(first, first_len, others), name, name_len) end
end

(* collections with the collection at position named name[0, name_len)
   instead *)
fun _colls_rename {count:nat}{name_loc:agz}{name_len:pos | name_len <= COLL_NAME} .<count>.
  (collections: colls(count), position: int, name: $A.arr(byte, name_loc, name_len + 1), name_len: int name_len): colls(count) =
  case+ collections of
  | ~colls_nil() => let val () = $A.free<byte>(name) in colls_nil() end
  | ~colls_cons(other, other_len, rest) =>
    if position = 0 then let val () = $A.free<byte>(other) in colls_cons(name, name_len, rest) end
    else colls_cons(other, other_len, _colls_rename(rest, position - 1, name, name_len))

(* The books in collection: their collections changed now (the
   collection was renamed: by name, which sync goes by, they are in
   another one) *)
fun _stamp_members {count:nat} .<count>. (books: !books(count), collection: int): void =
  case+ books of
  | books_nil() => ()
  | @books_cons(book, rest) => let
      val+ @Book(_, _, _, _, _, _, nums) = book
      val () = (if $AR.band_int_int(nums.collections, $AR.bsl_int_int(1, collection)) <> 0 then nums := @{
        key = nums.key, id_high = nums.id_high, id_low = nums.id_low, shelf = nums.shelf, added = nums.added, opened = nums.opened,
        chapter = nums.chapter, chapters = nums.chapters, page = nums.page, pages = nums.pages, anchor = nums.anchor,
        file_size = nums.file_size, cover = nums.cover, done = nums.done, series_position = nums.series_position, collections = nums.collections, minutes_read = nums.minutes_read, pages_read = nums.pages_read, finished_at = nums.finished_at,
        shelf_modified = nums.shelf_modified, collections_modified = stamp_now(),
        finished_modified = nums.finished_modified, minutes_elsewhere = nums.minutes_elsewhere, pages_elsewhere = nums.pages_elsewhere,
    place_modified = nums.place_modified, place_declined = nums.place_declined, progress_weighted = nums.progress_weighted, text_directions = nums.text_directions, want_to_read = nums.want_to_read, want_modified = nums.want_modified } else ())
      prval () = fold@(book)
      val () = _stamp_members(rest, collection)
      prval () = fold@(books)
    in end

(* The bit of collection *)
fn _collection_bit (collection: int): Int = g1ofg0($AR.bsl_int_int(1, collection))

(* The bits of membership below collection's *)
fn _below (membership: int, collection: int): int =
  $AR.band_int_int(membership, $AR.sub_int_int($AR.bsl_int_int(1, collection), 1))

(* membership without collection's bit, the bits above it moved down one *)
fn _drop_bit (membership: Int, collection: int): Int = let
  val bits = g0ofg1(membership)
  val above = $AR.bsl_int_int($AR.bsr_int_int(bits, collection + 1), collection)
in g1ofg0($AR.add_int_int(_below(bits, collection), above)) end

(* membership with a bit for collection put in (set when on), the bits
   from it moved up one *)
fn _put_bit (membership: Int, collection: int, on: bool): Int = let
  val bits = g0ofg1(membership)
  val above = $AR.bsl_int_int($AR.bsr_int_int(bits, collection), collection + 1)
  val bit = (if on then $AR.bsl_int_int(1, collection) else 0): int
in g1ofg0($AR.add_int_int($AR.add_int_int(_below(bits, collection), above), bit)) end

(* The keys of the books in a collection, onto keys *)
datavtype keys(int) =
  | KeysNil(0) of ()
  | {count:nat} KeysCons(count + 1) of (Int, keys(count))

fun _keys_in {count:nat}{so_far:nat} .<count>. (books: !books(count), collection: int, keys: keys(so_far)): [total:nat] keys(total) =
  case+ books of
  | books_nil() => keys
  | books_cons(book, rest) => let
      val+ Book(_, _, _, _, _, _, nums) = book
    in
      if $AR.band_int_int(nums.collections, _collection_bit(collection)) <> 0 then _keys_in(rest, collection, KeysCons(nums.key, keys))
      else _keys_in(rest, collection, keys)
    end

fun _keys_free {count:nat} .<count>. (keys: keys(count)): void =
  case+ keys of
  | ~KeysNil() => ()
  | ~KeysCons(_, rest) => _keys_free(rest)

fun _keys_has {count:nat} .<count>. (keys: !keys(count), key: Int): bool =
  case+ keys of
  | KeysNil() => false
  | KeysCons(listed, rest) => if listed = key then true else _keys_has(rest, key)

(* How a collection's deletion changes each book's collections: its
   bit dropped (the bits above moved down), or, when it is put back,
   its bit put in again, set for the books whose keys it kept *)
datavtype regroup =
  | DropCollection of (int)
  | {count:nat} PutCollection of (int, keys(count))

fn _regroup_free (change: regroup): void =
  case+ change of
  | ~DropCollection(_) => ()
  | ~PutCollection(_, keys) => _keys_free(keys)

(* The collections of the book whose key is key, which were membership,
   changed by change *)
fn _regrouped (change: !regroup, key: Int, membership: Int): Int =
  case+ change of
  | DropCollection(collection) => _drop_bit(membership, collection)
  | PutCollection(collection, keys) => _put_bit(membership, collection, _keys_has(keys, key))

(* Every book's collections, as change makes them from its key and its
   collections now *)
fun _map_collections {count:nat} .<count>. (books: !books(count), change: !regroup): void =
  case+ books of
  | books_nil() => ()
  | @books_cons(book, rest) => let
      val+ @Book(_, _, _, _, _, _, nums) = book
      val membership = _regrouped(change, nums.key, nums.collections)
      val () = nums := @{
        key = nums.key, id_high = nums.id_high, id_low = nums.id_low, shelf = nums.shelf, added = nums.added, opened = nums.opened,
        chapter = nums.chapter, chapters = nums.chapters, page = nums.page, pages = nums.pages, anchor = nums.anchor,
        file_size = nums.file_size, cover = nums.cover, done = nums.done, series_position = nums.series_position, collections = membership, minutes_read = nums.minutes_read, pages_read = nums.pages_read, finished_at = nums.finished_at,
        shelf_modified = nums.shelf_modified,
        collections_modified = (if membership <> nums.collections then stamp_now() else nums.collections_modified),
        finished_modified = nums.finished_modified, minutes_elsewhere = nums.minutes_elsewhere, pages_elsewhere = nums.pages_elsewhere,
    place_modified = nums.place_modified, place_declined = nums.place_declined, progress_weighted = nums.progress_weighted, text_directions = nums.text_directions, want_to_read = nums.want_to_read, want_modified = nums.want_modified }
      prval () = fold@(book)
      val () = _map_collections(rest, change)
      prval () = fold@(books)
    in end

fn _map_all_collections (change: !regroup): void = let
  val cell = lib_take()
  val+ @LibCell(books, _) = cell
  val () = _map_collections(books, change)
  prval () = fold@(cell)
in lib_put(cell) end

(* The collection the library view shows, or -1 *)
#pub fn lib_coll_shown (): int
implement lib_coll_shown () = !_coll_shown

(* Whether book numbers nums are in the collection shown (in any, when
   none is) *)
fn _in_shown (nums: bnums): bool = let
  val shown = !_coll_shown
in if shown < 0 then true else $AR.band_int_int(nums.collections, _collection_bit(shown)) <> 0 end

(* The name of a collection just deleted, while its Undo is offered *)
datavtype coll_gone =
  | {name_loc:agz}{name_len:pos | name_len <= COLL_NAME} CollGone of ($A.arr(byte, name_loc, name_len + 1), int name_len)
  | CollNotGone of ()

val _coll_gone = ref<coll_gone>(CollNotGone())
(* Whether _coll_gone holds a name *)
val _coll_gone_held = ref<bool>(false)

fn _gone_take (): coll_gone = let
  val () = !_coll_gone_held := false
  var gone: coll_gone = CollNotGone()
  val () = ref_exch_elt<coll_gone>(_coll_gone, gone)
in gone end

fn _gone_free (gone: coll_gone): void =
  case+ gone of
  | ~CollGone(name, _) => $A.free<byte>(name)
  | ~CollNotGone() => ()

fn _gone_put (gone: coll_gone): void = let
  val () = !_coll_gone_held := (case+ gone of CollGone(_, _) => true | CollNotGone() => false)
  var current: coll_gone = gone
  val () = ref_exch_elt<coll_gone>(_coll_gone, current)
in _gone_free(current) end

(* Makes a collection named by what was typed, typed[0, typed_len) (see
   _coll_name): its number, or -1 when there are COLL_MAX already or no
   name is left *)
#pub fn lib_coll_add {l:agz}{size:pos}{typed_len:nat | typed_len <= size} (typed: $A.arr(byte, l, size), typed_len: int typed_len): int

implement lib_coll_add (typed, typed_len) = let
  val @(name, name_len) = _coll_name(typed, typed_len)
  val () = $A.free<byte>(typed)
  (* a deleted collection's Undo would put it back among numbers that
     have moved on: it is made final first *)
  val () = (if !_coll_gone_held then undo_close() else ())
  val cell = colls_take()
  val+ ~CollCell(collections, count) = cell
in
  if name_len <= 0 then let
    val () = $A.free<byte>(name)
    val () = colls_put(CollCell(collections, count))
  in ~1 end
  else if count >= 8 then let
    val () = $A.free<byte>(name)
    val () = colls_put(CollCell(collections, count))
  in ~1 end
  else let
    val () = colls_put(CollCell(_colls_insert(collections, count, name, name_len), count + 1))
    val () = lib_save()
  in count end
end

(* Names collection by what was typed, typed[0, typed_len) (kept when no
   name is left) *)
#pub fn lib_coll_rename {l:agz}{size:pos}{typed_len:nat | typed_len <= size}
  (collection: int, typed: $A.arr(byte, l, size), typed_len: int typed_len): void

implement lib_coll_rename (collection, typed, typed_len) = let
  val @(name, name_len) = _coll_name(typed, typed_len)
  val () = $A.free<byte>(typed)
in
  if name_len <= 0 then $A.free<byte>(name)
  else let
    val cell = colls_take()
    val+ ~CollCell(collections, count) = cell
    val () = colls_put(CollCell(_colls_rename(collections, collection, name, name_len), count))
    val library = lib_take()
    val+ @LibCell(books, _) = library
    val () = (if collection >= 0 then (if collection < 8 then _stamp_members(books, collection) else ()) else ())
    prval () = fold@(library)
    val () = lib_put(library)
    val () = lib_save()
  in lib_render() end
end

(* Whether first[0, len) and second[0, len) are the same bytes *)
fun _same {first_loc,second_loc:agz}{first_size,second_size:nat}{len:nat | len <= first_size; len <= second_size}
  {j:nat | j <= len} .<len - j>.
  (first: !$A.arr(byte, first_loc, first_size), second: !$A.arr(byte, second_loc, second_size), len: int len, j: int j): bool =
  if j >= len then true
  else if byte2int0($A.get<byte>(first, j)) <> byte2int0($A.get<byte>(second, j)) then false
  else _same(first, second, len, j + 1)

(* The number of the collection named name[0, name_len) in collections
   (from number on), or -1 *)
fun _colls_find {count:nat}{l:agz}{name_len:nat} .<count>.
  (collections: !colls(count), name: !$A.arr(byte, l, name_len + 1), name_len: int name_len, number: int): int =
  case+ collections of
  | colls_nil() => ~1
  | @colls_cons(other, other_len, rest) => let
      val hit = (if other_len = name_len then _same(other, name, name_len, 0) else false): bool
      val found = (if hit then number else _colls_find(rest, name, name_len, number + 1)): int
      prval () = fold@(collections)
    in found end

(* The collection named by typed[0, typed_len) (as a name typed is, see
   _coll_name): its number, made when there is none so named and there
   is room; -1 when there is no room or no name. For a backup's
   collections *)
#pub fn lib_coll_find_or_add {l:agz}{size:pos}{typed_len:nat | typed_len <= size} (typed: $A.arr(byte, l, size), typed_len: int typed_len): int

implement lib_coll_find_or_add (typed, typed_len) = let
  val @(name, name_len) = _coll_name(typed, typed_len)
  val cell = colls_take()
  val+ @CollCell(collections, _) = cell
  val found = (if name_len > 0 then _colls_find(collections, name, name_len, 0) else ~1): int
  prval () = fold@(cell)
  val () = colls_put(cell)
  val () = $A.free<byte>(name)
in if found >= 0 then let val () = $A.free<byte>(typed) in found end else lib_coll_add(typed, typed_len) end

(* The name of the collection at position: its bytes (one more) and how
   many; 0 when there is no such collection *)
fun _name_copy {count:nat} .<count>. (collections: !colls(count), position: int)
  : [l:agz][n:nat | n <= COLL_NAME] @($A.arr(byte, l, n + 1), int n) =
  case+ collections of
  | colls_nil() => let val empty = $A.alloc<byte>(1) in @(empty, 0) end
  | @colls_cons(name, name_len, rest) =>
    if position = 0 then let
      val name_copy = $A.alloc<byte>(name_len + 1)
      val () = _copy(name, name_len, name_copy, 0, 0)
      val copy_len = name_len
      prval () = fold@(collections)
    in @(name_copy, copy_len) end
    else let
      val found = _name_copy(rest, position - 1)
      prval () = fold@(collections)
    in found end

#pub fn lib_coll_name_copy (collection: int): [l:agz][n:nat | n <= COLL_NAME] @($A.arr(byte, l, n + 1), int n)

implement lib_coll_name_copy (collection) = let
  val cell = colls_take()
  val+ @CollCell(collections, _) = cell
  val name_copy = _name_copy(collections, collection)
  prval () = fold@(cell)
  val () = colls_put(cell)
in name_copy end

(* Whether the book at index is in collection *)
#pub fn lib_coll_has {index:int} (index: int index, collection: int): bool

implement lib_coll_has (index, collection) =
  if collection < 0 then false
  else case+ lib_nums(index) of
  | ~$R.none() => false
  | ~$R.some(nums) => $AR.band_int_int(nums.collections, _collection_bit(collection)) <> 0

(* Puts the book at index in collection, or takes it out when it is in
   it *)
#pub fn lib_coll_toggle {index:int} (index: int index, collection: int): void

implement lib_coll_toggle (index, collection) =
  if collection < 0 then ()
  else if collection >= lib_coll_count() then ()
  else let
    val on = lib_coll_has(index, collection)
    val () = (case+ lib_nums(index) of ~$R.none() => () | ~$R.some(nums) => lib_nums_set(index, @{
      key = nums.key, id_high = nums.id_high, id_low = nums.id_low, shelf = nums.shelf, added = nums.added, opened = nums.opened,
      chapter = nums.chapter, chapters = nums.chapters, page = nums.page, pages = nums.pages, anchor = nums.anchor,
      file_size = nums.file_size, cover = nums.cover, done = nums.done, series_position = nums.series_position,
      collections = (if on then nums.collections - _collection_bit(collection) else nums.collections + _collection_bit(collection)), minutes_read = nums.minutes_read, pages_read = nums.pages_read, finished_at = nums.finished_at,
      shelf_modified = nums.shelf_modified, collections_modified = stamp_now(), finished_modified = nums.finished_modified,
      minutes_elsewhere = nums.minutes_elsewhere, pages_elsewhere = nums.pages_elsewhere,
    place_modified = nums.place_modified, place_declined = nums.place_declined, progress_weighted = nums.progress_weighted, text_directions = nums.text_directions, want_to_read = nums.want_to_read, want_modified = nums.want_modified }))
  in lib_save() end

(* Collection deleted, with an Undo offer that puts it back: its books
   stay where they are, only the group goes *)
#pub fn lib_coll_delete (collection: int): void

(* Puts collection back (named as it was), with the books whose keys
   are keys in it *)
fn _coll_restore (collection: int, keys: [count:nat] keys(count)): void =
  case+ _gone_take() of
  | ~CollNotGone() => _keys_free(keys)
  | ~CollGone(name, name_len) => let
      val cell = colls_take()
      val+ ~CollCell(collections, count) = cell
    in
      if count >= 8 then let
        val () = $A.free<byte>(name)
        val () = _keys_free(keys)
      in colls_put(CollCell(collections, count)) end
      else let
        val () = colls_put(CollCell(_colls_insert(collections, collection, name, name_len), count + 1))
        val change = PutCollection(collection, keys)
        val () = _map_all_collections(change)
        val () = _regroup_free(change)
        val () = lib_save()
      in lib_render() end
    end

implement lib_coll_delete (collection) = let
  val collection = g1ofg0(collection)
  val cell = colls_take()
  val+ ~CollCell(collections, count) = cell
in
  if collection < 0 then colls_put(CollCell(collections, count))
  else if collection >= count then colls_put(CollCell(collections, count))
  else let
    val @(rest, name, name_len) = _colls_remove(collections, collection)
    val () = colls_put(CollCell(rest, count - 1))
    val library = lib_take()
    val+ @LibCell(books, _) = library
    val keys = _keys_in(books, collection, KeysNil())
    prval () = fold@(library)
    val () = lib_put(library)
    val change = DropCollection(collection)
    val () = _map_all_collections(change)
    val () = _regroup_free(change)
    val shown = !_coll_shown
    val () = !_coll_shown := (if shown = collection then ~1 else if shown > collection then shown - 1 else shown)
    val () = _gone_put(CollGone(name, name_len))
    val () = lib_save()
    val () = lib_render()
  in $P.finish<settled>(undo_offer(CollectionDeleted()), llam(how) =>
    case+ how of
    | Undone() => _coll_restore(collection, keys)
    | Final() => let val () = _keys_free(keys) in _gone_put(CollNotGone()) end) end
end

(* Shows the books of collection only, or every book for -1 *)
#pub fn lib_coll_show (collection: int): void

implement lib_coll_show (collection) = let
  val () = !_coll_shown := (if collection >= 0 then (if collection < lib_coll_count() then collection else ~1) else ~1)
in lib_render() end

(* The collection menu's choices: each collection, checked when it is
   the one shown (library-screen: two kinds of control) *)
fun _chips {count:nat}{j:nat} .<count>. (collections: !colls(count), j: int j, shown: int): void =
  case+ collections of
  | colls_nil() => ()
  | @colls_cons(name, name_len, rest) => let
      val number = j
      val @(chip_id, chip_id_len) = nid_make("collection", number)
      val () = ui_menu_choice_n("collection-menu-list", chip_id, chip_id_len)
      val text = $A.alloc<byte>(name_len + 1)
      val () = _copy(name, name_len, text, 0, 0)
      val @(chip_id, chip_id_len) = nid_make("collection", number)
      val () = ui_text_n_buf(chip_id, chip_id_len, text, name_len)
      val @(chip_id, chip_id_len) = nid_make("collection", number)
      val () = (if j = shown then ui_attr_n(chip_id, chip_id_len, AChecked, "true") else ui_attr_n(chip_id, chip_id_len, AChecked, "false"))
      val () = _chips(rest, j + 1, shown)
      prval () = fold@(collections)
    in end

(* The collection button, shown when there is a collection, naming the
   one shown; the menu it opens holds every book's choice and each
   collection's, and Rename and Delete for the one shown *)
fn _coll_row (): void = let
  val () = ui_clear("collection-menu-list")
  val cell = colls_take()
  val+ @CollCell(collections, collection_count) = cell
  val shown = !_coll_shown
  val () = ui_menu_choice("collection-menu-list", "collection-all", "All books")
  val () = (if shown < 0 then ui_attr("collection-all", AChecked, "true") else ui_attr("collection-all", AChecked, "false"))
  val () = _chips(collections, 0, shown)
  val count = collection_count
  prval () = fold@(cell)
  val () = colls_put(cell)
  val () = (if shown < 0 then ui_text("collection-current", "All books") else let
      val @(name, name_len) = lib_coll_name_copy(shown)
    in ui_text_buf("collection-current", name, name_len) end)
  val () = ui_show("collection-button", (if count > 0 then same_shelf(!_shelf, OnShelf()) else false))
  val () = ui_show("collection-menu-actions", shown >= 0)
  val () = ui_show("collection-rename", shown >= 0)
in ui_show("collection-delete", shown >= 0) end

(* The collections panel's toggles for a book in the collections
   membership says *)
fun _toggles {count:nat}{j:nat} .<count>. (collections: !colls(count), j: int j, membership: Int): void =
  case+ collections of
  | colls_nil() => ()
  | @colls_cons(name, name_len, rest) => let
      val number = j
      val @(toggle_id, toggle_id_len) = nid_make("collection-put", number)
      val () = ui_btn_n("collections-list", toggle_id, toggle_id_len, "sbtn")
      val text = $A.alloc<byte>(name_len + 1)
      val () = _copy(name, name_len, text, 0, 0)
      val @(toggle_id, toggle_id_len) = nid_make("collection-put", number)
      val () = ui_text_n_buf(toggle_id, toggle_id_len, text, name_len)
      val @(toggle_id, toggle_id_len) = nid_make("collection-put", number)
      val () = (if $AR.band_int_int(membership, _collection_bit(j)) <> 0 then ui_attr_n(toggle_id, toggle_id_len, APressed, "true")
                else ui_attr_n(toggle_id, toggle_id_len, APressed, "false"))
      val () = _toggles(rest, j + 1, membership)
      prval () = fold@(collections)
    in end

(* The collections panel for the book at index: a toggle for each
   collection, pressed when the book is in it *)
#pub fn lib_coll_panel {index:int} (index: int index): void

implement lib_coll_panel (index) = let
  val () = ui_clear("collections-list")
  val membership = (case+ lib_nums(index) of ~$R.none() => 0 | ~$R.some(nums) => nums.collections): Int
  val cell = colls_take()
  val+ @CollCell(collections, collection_count) = cell
  val () = _toggles(collections, 0, membership)
  val count = collection_count
  prval () = fold@(cell)
  val () = colls_put(cell)
  val () = ui_show("collections-new", count < 8)
in ui_show("collections-none", count = 0) end

(* The name of the collection at position, in the dialog's name field *)
fun _name_at {count:nat} .<count>. (collections: !colls(count), position: int): void =
  case+ collections of
  | colls_nil() => ()
  | @colls_cons(name, name_len, rest) =>
    if position = 0 then let
      val text = $A.alloc<byte>(name_len + 1)
      val () = _copy(name, name_len, text, 0, 0)
      val () = modal_name_set(text, name_len)
      prval () = fold@(collections)
    in end
    else let
      val () = _name_at(rest, position - 1)
      prval () = fold@(collections)
    in end

#pub fn lib_coll_name_show (collection: int): void

implement lib_coll_name_show (collection) = let
  val cell = colls_take()
  val+ @CollCell(collections, _) = cell
  val () = _name_at(collections, collection)
  prval () = fold@(cell)
in colls_put(cell) end

(* ============================================================
   Storage: key "lib"
   ============================================================ *)

(* "QLB6", the collections (u8 count, then each name: u8 length,
   bytes), then each book: id (2 x i32), title (u8 length, bytes),
   author (u8 length, bytes), then 10 x i32: shelf, added, opened, ch,
   tch, pg, pgs, anchor, fsz, cover | done << 8; its series (u8 length,
   bytes) and its number in it (i32); the collections it is in (i32);
   the minutes it has been read, the pages turned on them, and when it
   was finished (3 x i32); when its shelf, collections and being
   finished last changed (3 stamps, i32), and the minutes it has been
   read on other devices and the pages turned on them (2 x i32); when
   its place last changed and the place declined here (2 stamps, i32).
   At most 864 bytes a book. QLB5 has none of the last two, QLB4 none
   of the last seven, QLB3 none of the last ten. QLB2 has no collections, before or in the
   books; QLB1 has no series either. *)



(* ============================================================
   Storage: a record for each book and one for the collections (#354)
   ============================================================ *)

(* source[0, len) in a new array one longer *)
fn _copy_plus {l:agz}{size,n:nat | n < 256; n <= size} (source: !$A.arr(byte, l, size), len: int n)
  : [m:agz] $A.arr(byte, m, n + 1) = let
  val copy = $A.alloc<byte>(len + 1)
  val () = _copy_from(source, 0, len, copy, 0)
in copy end

(* The CFI of the place each book was left at (quire#903, keyword: place-cfi): the record's
   string group `cfip`, kept beside the books by their ids, as a string cannot sit in the
   numbers of a book. A book with no entry has none (the empty string). *)
datavtype place_cfis(int) =
  | place_cfis_nil(0) of ()
  | {count:nat}{l:agz}{n:nat | n < 256} place_cfis_cons(count + 1) of (Int, Int, $A.arr(byte, l, n + 1), int n, place_cfis(count))

datavtype place_cfi_cell =
  | {count:nat} PlaceCfiCell of (place_cfis(count))

val _place_cfis = ref<place_cfi_cell>(PlaceCfiCell(place_cfis_nil()))

fun place_cfis_free {count:nat} .<count>. (list: place_cfis(count)): void =
  case+ list of
  | ~place_cfis_nil() => ()
  | ~place_cfis_cons(_, _, text, _, rest) => let val () = $A.free<byte>(text) in place_cfis_free(rest) end

fn _place_cfi_take (): place_cfi_cell = let
  var cell: place_cfi_cell = PlaceCfiCell(place_cfis_nil())
  val () = ref_exch_elt<place_cfi_cell>(_place_cfis, cell)
in cell end

fn _place_cfi_put (cell: place_cfi_cell): void = let
  var current: place_cfi_cell = cell
  val () = ref_exch_elt<place_cfi_cell>(_place_cfis, current)
  val+ ~PlaceCfiCell(list) = current
in place_cfis_free(list) end

(* The entry of this book dropped *)
fun _place_cfis_drop {count:nat} .<count>. (list: place_cfis(count), id_high: Int, id_low: Int): [more:nat] place_cfis(more) =
  case+ list of
  | ~place_cfis_nil() => place_cfis_nil()
  | ~place_cfis_cons(other_high, other_low, text, len, rest) =>
    if other_high = id_high then (if other_low = id_low then let
        val () = $A.free<byte>(text)
      in _place_cfis_drop(rest, id_high, id_low) end
      else place_cfis_cons(other_high, other_low, text, len, _place_cfis_drop(rest, id_high, id_low)))
    else place_cfis_cons(other_high, other_low, text, len, _place_cfis_drop(rest, id_high, id_low))

(* The CFI of this book as a copy of len bytes (0 when it has none) *)
fun _place_cfis_copy {count:nat} .<count>. (list: !place_cfis(count), id_high: Int, id_low: Int)
  : [m:agz][k:nat | k < 256] @($A.arr(byte, m, k + 1), int k) =
  case+ list of
  | place_cfis_nil() => let val empty = $A.alloc<byte>(1) in @(empty, 0) end
  | place_cfis_cons(other_high, other_low, text, len, rest) =>
    if other_high = id_high then (if other_low = id_low then let val copy = _copy_plus(text, len) in @(copy, len) end
      else _place_cfis_copy(rest, id_high, id_low))
    else _place_cfis_copy(rest, id_high, id_low)

(* The CFI kept for the book, or the empty string, as a copy *)
fn _place_cfi_of (id_high: Int, id_low: Int): [m:agz][k:nat | k < 256] @($A.arr(byte, m, k + 1), int k) = let
  val cell = _place_cfi_take()
  val+ PlaceCfiCell(list) = cell
  val copy = _place_cfis_copy(list, id_high, id_low)
  val () = _place_cfi_put(cell)
in copy end

(* The CFI of the book's place set (an empty one removes it) *)
fn _place_cfi_set {l:agz}{size,n:nat | n < 256; n <= size} (id_high: Int, id_low: Int, text: !$A.arr(byte, l, size), len: int n): void = let
  val+ ~PlaceCfiCell(list) = _place_cfi_take()
  val dropped = _place_cfis_drop(list, id_high, id_low)
in
  if len <= 0 then _place_cfi_put(PlaceCfiCell(dropped))
  else _place_cfi_put(PlaceCfiCell(place_cfis_cons(id_high, id_low, _copy_plus(text, len), len, dropped)))
end

(* The book's CFI removed with the book *)
fn _place_cfi_forget (id_high: Int, id_low: Int): void = let
  val+ ~PlaceCfiCell(list) = _place_cfi_take()
in _place_cfi_put(PlaceCfiCell(_place_cfis_drop(list, id_high, id_low))) end

(* The CFI of the place the book at index was left at, as a copy (0 bytes when it has none; keyword: place-cfi) *)
#pub fn lib_place_cfi {index:int} (index: int index): [m:agz][k:nat | k < 256] @($A.arr(byte, m, k + 1), int k)

implement lib_place_cfi (index) =
  case+ lib_nums(index) of
  | ~$R.none() => let val empty = $A.alloc<byte>(1) in @(empty, 0) end
  | ~$R.some(nums) => _place_cfi_of(nums.id_high, nums.id_low)

(* The CFI of the place the book at index was left at set (the caller saves; keyword: place-cfi) *)
#pub fn lib_place_cfi_set {index:int}{l:agz}{size,n:nat | n < 256; n <= size} (index: int index, text: !$A.arr(byte, l, size), len: int n): void

implement lib_place_cfi_set (index, text, len) =
  case+ lib_nums(index) of
  | ~$R.none() => ()
  | ~$R.some(nums) => _place_cfi_set(nums.id_high, nums.id_low, text, len)

(* The whole number of a series position that an older Quire reads in the
   SERI group (series_position_of's number: 0 when none, below one or
   over 99999) *)
fn _series_whole (position: Int): Int =
  if position <= 10000001 then 0
  else (position - 10000001) / 100

(* What a record keeps in the snum group for a position: 0 when the whole
   number in SERI says it already (2, not 2.5, 0 or -1), so a record
   written for an older Quire is not changed by being read and saved *)
fn _series_stored (position: Int): Int = let
  val whole = _series_whole(position)
in if whole > 0 then (if series_position_of(whole * 100) = position then 0 else position) else position end

(* The position a record holds: its snum group, else the whole number of
   its SERI group (an older Quire's, or a book numbered 2) *)
fn _series_read (whole: Int, stored: Int): Int =
  if stored <> 0 then stored
  else if whole > 0 then (if whole > 99999 then 0 else series_position_of(whole * 100))
  else 0

(* What each book's record held when it was last read or saved, so that a
   save sends only the groups that changed since. Never what to write on
   its own: a save reads the stored record first (libstore). *)
datavtype shadows(int) =
  | shadows_nil(0) of ()
  | {count:nat}{x:bookx} shadows_cons(count + 1) of (Int, Int, book_image(x), shadows(count))

(* What the place of a choice's number holds in a record that has its name: no number, the one value that every reader of a
   record of version 2 takes the name beside (choice_beside_number, keyword: stored choice) *)
#define NO_NUMBER ~1

fn _number_beside (number: Int, written: !name_written): Int =
  case+ written of NameStays() => number | NameIs(_) => NO_NUMBER

(* A book's choices for its record (keyword: stored choice): all as the record holds them, numbers of before names too,
   while none of them changed, nor their groups of the record, so that no record is written for its form alone; else every
   one this version knows by its name, so a record of version 2 has no choice by a number beside others by name. One this
   version does not know stays while nothing changed it, its name and its number. An unknown shelf is unchanged while the
   shelf's stamp is. One whose name was lost is named *)
fn _choices_beside {x:bookx} (stored: !book_image(x), nums: bnums)
  : [m:agz][k:nat | k < 256] @(Int, Int, Int, $A.arr(byte, m, k + 1), int k) = let
  val numbers = book_image_numbers(stored)
  val @(names, names_len) = book_image_choice_names(stored)
  val read = book_choices_read(names, names_len + 1, numbers.shelf, numbers.cover, numbers.text_directions)
  val shelf_same = (if same_shelf(read.shelf, nums.shelf) then (if read.shelf_known then true else numbers.shelf_modified = nums.shelf_modified) else false): bool
  val cover_same = (image_type_number(read.cover) = image_type_number(nums.cover))
  val title_same = (_title_direction(read.directions) = _title_direction(nums.text_directions))
  val author_same = (read.directions / 4 = nums.text_directions / 4)
  val any_lost = (if read.shelf_lost then true else if read.cover_lost then true else read.directions_lost): bool
  val groups_same = (numbers.added = nums.added && numbers.opened = nums.opened && numbers.shelf_modified = nums.shelf_modified
    && numbers.file_size = nums.file_size && numbers.done = nums.done): bool
  val all_stay = (if any_lost then false else if ~groups_same then false else if ~shelf_same then false else if ~cover_same then false
    else if title_same then author_same else false): bool
  (* one not known has no name here: it stays, unless it was changed *)
  val shelf_stays = (if all_stay then true else if shelf_same then ~read.shelf_known else false): bool
  val cover_stays = (if all_stay then true else if cover_same then ~read.cover_known else false): bool
  val title_stays = (if all_stay then true else if title_same then ~read.title_known else false): bool
  val author_stays = (if all_stay then true else if author_same then ~read.author_known else false): bool
  (* the two directions are one number of the record, which stays while the one not known is known by it alone *)
  val directions_stay = (if all_stay then true else numbers.text_directions >= 16): bool
  val shelf_written = (if shelf_stays then NameStays() else NameIs(shelf_name(nums.shelf))): name_written
  val cover_written = (if cover_stays then NameStays() else NameIs(image_type_name(nums.cover))): name_written
  val title_written = (if directions_stay then NameStays() else if title_stays then NameStays() else direction_named(_title_direction(nums.text_directions))): name_written
  val author_written = (if directions_stay then NameStays() else if author_stays then NameStays() else direction_named(nums.text_directions / 4)): name_written
  val shelf_beside = _number_beside(numbers.shelf, shelf_written)
  val cover_beside = _number_beside(numbers.cover, cover_written)
  val @(put, put_len) = book_names_put(names, names_len, @{ shelf = shelf_written, cover = cover_written, title = title_written, author = author_written })
in
  @(shelf_beside, cover_beside, (if directions_stay then numbers.text_directions else NO_NUMBER): Int, put, put_len)
end

(* The same for the book of these numbers, by its shadow in list: every choice by its name when it has none *)
fun _choices_stored {count:nat} .<count>. (list: !shadows(count), nums: bnums)
  : [m:agz][k:nat | k < 256] @(Int, Int, Int, $A.arr(byte, m, k + 1), int k) =
  case+ list of
  | shadows_nil() => let
      val @(put, put_len) = book_names_put($A.alloc<byte>(1), 0, @{ shelf = NameIs(shelf_name(nums.shelf)), cover = NameIs(image_type_name(nums.cover)),
        title = direction_named(_title_direction(nums.text_directions)), author = direction_named(nums.text_directions / 4) })
    in @(NO_NUMBER, NO_NUMBER, NO_NUMBER, put, put_len) end
  | shadows_cons(other_high, other_low, stored, rest) =>
    if other_high = nums.id_high then (if other_low = nums.id_low then _choices_beside(stored, nums) else _choices_stored(rest, nums))
    else _choices_stored(rest, nums)

(* A book as the values its record holds; position is its place in the
   library's order, kept so that the order is the same when it is read again *)
fn _image_of_book {count:nat} (book: !book, position: Int, list: !shadows(count)): [x:bookx] book_imaged(x) = let
  val+ Book(title, title_len, author, author_len, series, series_len, nums) = book
  val @(stored_shelf, stored_cover, stored_directions, choice_names, choice_names_len) = _choices_stored(list, nums)
  val numbers = @{
    id_high = nums.id_high, id_low = nums.id_low, collections = nums.collections, collections_modified = nums.collections_modified,
    minutes_elsewhere = nums.minutes_elsewhere, pages_elsewhere = nums.pages_elsewhere, finished_at = nums.finished_at,
    finished_modified = nums.finished_modified, position = position, chapter = nums.chapter, chapters = nums.chapters, page = nums.page, pages = nums.pages,
    anchor = nums.anchor, place_modified = nums.place_modified, place_declined = nums.place_declined, progress_weighted = nums.progress_weighted, text_directions = stored_directions, want_to_read = nums.want_to_read, want_modified = nums.want_modified, series_number = _series_whole(nums.series_position), series_position = _series_stored(nums.series_position),
    shelf = stored_shelf, added = nums.added, opened = nums.opened, shelf_modified = nums.shelf_modified,
    file_size = nums.file_size, cover = stored_cover, done = nums.done, minutes_read = nums.minutes_read,
    pages_read = nums.pages_read
  }: book_numbers
  val @(place_cfi, place_cfi_len) = _place_cfi_of(nums.id_high, nums.id_low)
in book_image_make(numbers, _copy_plus(author, author_len), author_len, _copy_plus(series, series_len), series_len,
     _copy_plus(title, title_len), title_len, place_cfi, place_cfi_len, choice_names, choice_names_len) end

(* The title of a stored book, 1 to 255 bytes: a book stored with none (its
   group lost) is shown as "Untitled" *)
fn _title_of {x:bookx} (image: !book_image(x)): [m:agz][k:pos | k < 256] @($A.arr(byte, m, k), int k) = let
  val @(source, len) = book_image_title(image)
in
  if len <= 0 then let
    val () = $A.free<byte>(source)
    val title = $A.alloc<byte>(8)
    val () = $A.write_text(title, 0, $A.text_lit("Untitled"), 8)
  in @(title, 8) end
  else let
    val title = $A.alloc<byte>(len)
    val () = _copy_from(source, 0, len, title, 0)
    val () = $A.free<byte>(source)
  in @(title, len) end
end

fn _author_of {x:bookx} (image: !book_image(x)): [m:agz][k:pos | k < 256] @($A.arr(byte, m, k), int k) = let
  val @(source, len) = book_image_author(image)
in
  if len <= 0 then let
    val () = $A.free<byte>(source)
    val author = $A.alloc<byte>(7)
    val () = $A.write_text(author, 0, $A.text_lit("Unknown"), 7)
  in @(author, 7) end
  else let
    val author = $A.alloc<byte>(len)
    val () = _copy_from(source, 0, len, author, 0)
    val () = $A.free<byte>(source)
  in @(author, len) end
end

(* The book a stored record holds, numbered in this run *)
fn _book_of_image {x:bookx} (image: !book_image(x)): book = let
  val stored = book_image_numbers(image)
  val @(title, title_len) = _title_of(image)
  val @(author, author_len) = _author_of(image)
  val @(series, series_len) = book_image_series(image)
  val @(cfi, cfi_len) = book_image_place_cfi(image)
  val () = _place_cfi_set(stored.id_high, stored.id_low, cfi, cfi_len)
  val () = $A.free<byte>(cfi)
  val @(choice_names, choice_names_len) = book_image_choice_names(image)
  val choices = book_choices_read(choice_names, choice_names_len + 1, stored.shelf, stored.cover, stored.text_directions)
  val () = $A.free<byte>(choice_names)
  val () = _choices_found(stored.id_high, stored.id_low, stored.shelf_modified, choices)
  val () = (if choices.shelf_lost || choices.cover_lost || choices.directions_lost then !_choice_names_lost := true else ())
  val key = !_next_key
  val () = !_next_key := key + 1
  val nums = @{
    key = key, id_high = stored.id_high, id_low = stored.id_low, shelf = choices.shelf, added = stored.added,
    opened = stored.opened, chapter = stored.chapter, chapters = stored.chapters, page = stored.page, pages = stored.pages,
    anchor = stored.anchor, file_size = stored.file_size, cover = choices.cover, done = stored.done,
    series_position = _series_read(stored.series_number, stored.series_position), collections = stored.collections, minutes_read = stored.minutes_read,
    pages_read = stored.pages_read, finished_at = stored.finished_at,
    (* a shelf lost has no stamp, as one lost with its own group: sync has the later one *)
    shelf_modified = (if choices.shelf_lost then 0 else stored.shelf_modified): Int,
    collections_modified = stored.collections_modified, finished_modified = stored.finished_modified,
    minutes_elsewhere = stored.minutes_elsewhere, pages_elsewhere = stored.pages_elsewhere,
    place_modified = stored.place_modified, place_declined = stored.place_declined, progress_weighted = stored.progress_weighted, text_directions = choices.directions, want_to_read = stored.want_to_read, want_modified = stored.want_modified
  }: bnums
in Book(title, title_len, author, author_len, series, series_len, nums) end

datavtype shadow_cell =
  | {count:nat} ShadowCell of (shadows(count))

val _shadows = ref<shadow_cell>(ShadowCell(shadows_nil()))

fun shadows_free {count:nat} .<count>. (list: shadows(count)): void =
  case+ list of
  | ~shadows_nil() => ()
  | ~shadows_cons(_, _, image, rest) => let val () = book_image_free(image) in shadows_free(rest) end

fn shadow_take (): shadow_cell = let
  var cell: shadow_cell = ShadowCell(shadows_nil())
  val () = ref_exch_elt<shadow_cell>(_shadows, cell)
in cell end

fn shadow_put (cell: shadow_cell): void = let
  var current: shadow_cell = cell
  val () = ref_exch_elt<shadow_cell>(_shadows, current)
  val+ ~ShadowCell(list) = current
in shadows_free(list) end

(* The groups in which image differs from the shadow of that book: all of
   them when it has none *)
fun _shadow_mask {count:nat}{x:bookx} .<count>. (list: !shadows(count), id_high: Int, id_low: Int, image: !book_image(x)): int =
  case+ list of
  | shadows_nil() => book_group_all()
  | shadows_cons(other_high, other_low, other, rest) =>
    if other_high = id_high then (if other_low = id_low then book_image_diff(image, other) else _shadow_mask(rest, id_high, id_low, image))
    else _shadow_mask(rest, id_high, id_low, image)

(* The shadow of the book with this id set to image: the one there was is
   dropped *)
fun _shadow_replace {count:nat}{x:bookx} .<count>. (list: shadows(count), id_high: Int, id_low: Int, image: book_image(x))
  : [more:nat] shadows(more) =
  case+ list of
  | ~shadows_nil() => shadows_cons(id_high, id_low, image, shadows_nil())
  | ~shadows_cons(other_high, other_low, other, rest) =>
    if other_high = id_high then (if other_low = id_low then let
        val () = book_image_free(other)
      in shadows_cons(id_high, id_low, image, rest) end
      else shadows_cons(other_high, other_low, other, _shadow_replace(rest, id_high, id_low, image)))
    else shadows_cons(other_high, other_low, other, _shadow_replace(rest, id_high, id_low, image))

fn _shadow_set {x:bookx} (id_high: Int, id_low: Int, image: book_image(x)): void = let
  val+ ~ShadowCell(list) = shadow_take()
in shadow_put(ShadowCell(_shadow_replace(list, id_high, id_low, image))) end

(* The shadow of the book with this id dropped *)
fun _shadow_drop {count:nat} .<count>. (list: shadows(count), id_high: Int, id_low: Int): [more:nat] shadows(more) =
  case+ list of
  | ~shadows_nil() => shadows_nil()
  | ~shadows_cons(other_high, other_low, other, rest) =>
    if other_high = id_high then (if other_low = id_low then let
        val () = book_image_free(other)
      in _shadow_drop(rest, id_high, id_low) end
      else shadows_cons(other_high, other_low, other, _shadow_drop(rest, id_high, id_low)))
    else shadows_cons(other_high, other_low, other, _shadow_drop(rest, id_high, id_low))

fn _shadow_forget (id_high: Int, id_low: Int): void = let
  val+ ~ShadowCell(list) = shadow_take()
in shadow_put(ShadowCell(_shadow_drop(list, id_high, id_low))) end

(* The shadow of a book read or converted, added (it had none) *)
fn _shadow_add {x:bookx} (id_high: Int, id_low: Int, image: book_image(x)): void = let
  val+ ~ShadowCell(list) = shadow_take()
in shadow_put(ShadowCell(shadows_cons(id_high, id_low, image, list))) end

(* A shadow taken out, if there was one *)
datavtype taken =
  | NoShadow of ()
  | {x:bookx} HadShadow of (book_image(x))

fun _shadow_swap_in {count:nat}{x:bookx} .<count>. (list: shadows(count), id_high: Int, id_low: Int, image: book_image(x))
  : [more:nat] @(taken, shadows(more)) =
  case+ list of
  | ~shadows_nil() => @(NoShadow(), shadows_cons(id_high, id_low, image, shadows_nil()))
  | ~shadows_cons(other_high, other_low, other, rest) =>
    if other_high = id_high then (if other_low = id_low then @(HadShadow(other), shadows_cons(id_high, id_low, image, rest))
      else let
        val @(was, more) = _shadow_swap_in(rest, id_high, id_low, image)
      in @(was, shadows_cons(other_high, other_low, other, more)) end)
    else let
      val @(was, more) = _shadow_swap_in(rest, id_high, id_low, image)
    in @(was, shadows_cons(other_high, other_low, other, more)) end

(* The shadow of the book with this id set to image, and the one it was.
   A book's shadow is set as its groups are sent, not when they are kept: a
   change sent and changed back before the first is kept is a change
   still. *)
fn _shadow_swap {x:bookx} (id_high: Int, id_low: Int, image: book_image(x)): taken = let
  val+ ~ShadowCell(list) = shadow_take()
  val @(was, more) = _shadow_swap_in(list, id_high, id_low, image)
  val () = shadow_put(ShadowCell(more))
in was end

(* What was sent was not kept: if the shadow is still what was sent, it is
   what it was before, so that the groups are sent again *)
fn _shadow_unsend {x:bookx} (id_high: Int, id_low: Int, sent: book_image(x), previous: taken): void = let
  val cell = shadow_take()
  val+ ShadowCell(list) = cell
  val unchanged = (_shadow_mask(list, id_high, id_low, sent) = 0)
  val () = shadow_put(cell)
  val () = book_image_free(sent)
in
  case+ previous of
  | ~NoShadow() => if unchanged then _shadow_forget(id_high, id_low) else ()
  | ~HadShadow(image) => if unchanged then _shadow_set(id_high, id_low, image) else book_image_free(image)
end

(* What the collections' record held when it was last read or saved *)
datavtype index_shadow =
  | NoIndexShadow of ()
  | {x:indexx} IndexShadow of (index_image(x))

val _index_shadow = ref<index_shadow>(NoIndexShadow())

(* The old "lib"'s size and byte sum when it was converted, kept in the
   collections' record *)
val _legacy_size = ref<Int>(0)
val _legacy_sum = ref<Int>(0)

fn index_shadow_take (): index_shadow = let
  var cell: index_shadow = NoIndexShadow()
  val () = ref_exch_elt<index_shadow>(_index_shadow, cell)
in cell end

fn index_shadow_free (shadow: index_shadow): void =
  case+ shadow of
  | ~NoIndexShadow() => ()
  | ~IndexShadow(image) => index_image_free(image)

fn index_shadow_put (shadow: index_shadow): void = let
  var current: index_shadow = shadow
  val () = ref_exch_elt<index_shadow>(_index_shadow, current)
in index_shadow_free(current) end

(* The name of the collection at position as a copy, or an empty one *)
fun _index_name_at {count:nat} .<count>. (collections: !colls(count), position: int)
  : [l:agz][len:nat | len < 256] @($A.arr(byte, l, len + 1), int len) =
  case+ collections of
  | colls_nil() => let val empty = $A.alloc<byte>(1) in @(empty, 0) end
  | colls_cons(name, name_len, rest) =>
    if position <= 0 then let val copy = _copy_plus(name, name_len) in @(copy, name_len) end
    else _index_name_at(rest, position - 1)

(* The collections as the values their record holds *)
fn _image_of_collections (): [x:indexx] index_imaged(x) = let
  val cell = colls_take()
  val+ CollCell(collections, count) = cell
  val @(name0, len0) = _index_name_at(collections, 0)
  val @(name1, len1) = _index_name_at(collections, 1)
  val @(name2, len2) = _index_name_at(collections, 2)
  val @(name3, len3) = _index_name_at(collections, 3)
  val @(name4, len4) = _index_name_at(collections, 4)
  val @(name5, len5) = _index_name_at(collections, 5)
  val @(name6, len6) = _index_name_at(collections, 6)
  val @(name7, len7) = _index_name_at(collections, 7)
  val numbers = @{legacy_size = !_legacy_size, legacy_sum = !_legacy_sum, name_count = count}: index_numbers
  val () = colls_put(cell)
in index_image_make(numbers, name0, len0, name1, len1, name2, len2, name3, len3, name4, len4, name5, len5, name6, len6, name7, len7) end

(* The shadow of the collections' record set to the collections as they are *)
fn _index_shadow_current (): void =
  case+ _image_of_collections() of
  | ~IndexNotImaged() => ()
  | ~IndexImaged(image) => index_shadow_put(IndexShadow(image))

(* The name at position of a stored index, a copy *)
fn _index_name_of {x:indexx} (image: !index_image(x), position: int): [l:agz][len:nat | len < 256] @($A.arr(byte, l, len + 1), int len) =
  if position = 0 then index_image_name0(image)
  else if position = 1 then index_image_name1(image)
  else if position = 2 then index_image_name2(image)
  else if position = 3 then index_image_name3(image)
  else if position = 4 then index_image_name4(image)
  else if position = 5 then index_image_name5(image)
  else if position = 6 then index_image_name6(image)
  else index_image_name7(image)

(* The collections a stored index names, from position on: those of 1 to
   COLL_NAME bytes *)
fun _colls_of_index {x:indexx}{count:nat | count <= COLL_MAX}{position:nat | position <= 8} .<8 - position>.
  (image: !index_image(x), position: int position, collections: colls(count), count: int count)
  : [total:nat | total <= COLL_MAX] @(colls(total), int total) = let
  val numbers = index_image_numbers(image)
in
  if position >= 8 then @(collections, count)
  else if position >= numbers.name_count then @(collections, count)
  else if count >= 8 then @(collections, count)
  else let
    val @(name, name_len) = _index_name_of(image, position)
  in
    if name_len <= 0 then let val () = $A.free<byte>(name) in _colls_of_index(image, position + 1, collections, count) end
    else if name_len > 40 then let val () = $A.free<byte>(name) in _colls_of_index(image, position + 1, collections, count) end
    else _colls_of_index(image, position + 1, _colls_insert(collections, count, name, name_len), count + 1)
  end
end

(* The ids of the books whose records are to be deleted *)
datavtype ids(int) =
  | ids_nil(0) of ()
  | {count:nat} ids_cons(count + 1) of (Int, Int, ids(count))

(* Whether a book of this id is in books *)
fun _has_id {count:nat} .<count>. (books: !books(count), id_high: Int, id_low: Int): bool =
  case+ books of
  | books_nil() => false
  | books_cons(book, rest) => let
      val+ Book(_, _, _, _, _, _, nums) = book
    in if nums.id_high = id_high then (if nums.id_low = id_low then true else _has_id(rest, id_high, id_low)) else _has_id(rest, id_high, id_low) end

(* The ids of the shadows that no book in books has, onto found *)
fun _stale {count,shadow_count,found:nat} .<shadow_count>.
  (list: !shadows(shadow_count), books: !books(count), found: ids(found)): [more:nat] ids(more) =
  case+ list of
  | shadows_nil() => found
  | shadows_cons(id_high, id_low, _, rest) =>
    if _has_id(books, id_high, id_low) then _stale(rest, books, found)
    else _stale(rest, books, ids_cons(id_high, id_low, found))

(* What a book's save is to change: its record's groups and the book *)
datavtype pending(int) =
  | pending_nil(0) of ()
  | {count:nat}{x:bookx} pending_cons(count + 1) of (Int, Int, int, book_image(x), pending(count))

(* The books that differ from their shadows, onto planned *)
fun _plan {count,shadow_count,planned:nat} .<count>.
  (books: !books(count), list: !shadows(shadow_count), position: Int, planned: pending(planned)): [more:nat] pending(more) =
  case+ books of
  | books_nil() => planned
  | books_cons(book, rest) =>
      (case+ _image_of_book(book, position, list) of
      | ~BookNotImaged() => _plan(rest, list, position + 1, planned)
      | ~BookImaged(image) => let
          val stored = book_image_numbers(image)
          val mask = _shadow_mask(list, stored.id_high, stored.id_low, image)
        in
          if mask = 0 then let val () = book_image_free(image) in _plan(rest, list, position + 1, planned) end
          else _plan(rest, list, position + 1, pending_cons(stored.id_high, stored.id_low, mask, image, planned))
        end)

val _save_told = ref<bool>(false)

(* A save that could not be kept is said as every failed save is, once a
   session and never over a message still up (the changes stay in memory and
   are sent again at the next save) *)
fn _save_failed (): void = save_failed()

fn _record_refused (why: unusable): void =
  if !_save_told then ()
  else let
    val () = !_save_told := true
  in
    case+ why of
    | UnusableNewer() => notice_say(RecordFromNewerQuire())
    | UnusableDamaged() => notice_say(RecordDamaged())
    | UnusableNotQuire() => notice_say(RecordNotQuires())
  end

(* A book's save came back *)
fn _book_saved {x:bookx} (id_high: Int, id_low: Int, sent: book_image(x), previous: taken, saved: book_saved): void =
  case+ saved of
  | ~BookSaved() => let
      val () = book_image_free(sent)
    in (case+ previous of ~NoShadow() => () | ~HadShadow(image) => book_image_free(image)) end
  | ~BookRefused(why) => let
      val () = _shadow_unsend(id_high, id_low, sent, previous)
    in _record_refused(why) end
  | ~BookLeftToNewer() => let
      val () = _shadow_unsend(id_high, id_low, sent, previous)
    in newer_form_said(NewerBook()) end
  | ~BookNotSaved() => let
      val () = _shadow_unsend(id_high, id_low, sent, previous)
    in _save_failed() end

fun _send_all {count:nat} .<count>. (planned: pending(count)): void =
  case+ planned of
  | ~pending_nil() => ()
  | ~pending_cons(id_high, id_low, mask, image, rest) => let
      val previous = _shadow_swap(id_high, id_low, book_image_copy(image))
      val saving = libstore_save_book(id_high, id_low, mask, image)
      val () = $P.finish<book_saved>(saving, llam(saved) => _book_saved(id_high, id_low, image, previous, saved))
    in _send_all(rest) end

fun _delete_all {count:nat} .<count>. (gone: ids(count)): void =
  case+ gone of
  | ~ids_nil() => ()
  | ~ids_cons(id_high, id_low, rest) => let
      val deleting = libstore_delete_book(id_high, id_low)
      val () = $P.finish<book_deleted>(deleting, llam(deleted) =>
        case+ deleted of
        | BookDeleted() => let val () = _place_cfi_forget(id_high, id_low) in _shadow_forget(id_high, id_low) end
        | BookKeptForNewer() => newer_form_said(NewerBook())
        | BookNotDeleted() => _save_failed())
    in _delete_all(rest) end

(* What was sent was not kept: if the shadow is still what was sent, it is
   what it was before, so that the groups are sent again *)
fn _index_unsend {x:indexx} (sent: index_image(x), previous: index_shadow): void = let
  val current = index_shadow_take()
  val unchanged = (case+ current of
    | NoIndexShadow() => false
    | IndexShadow(kept) => index_image_diff(sent, kept) = 0): bool
  val () = index_image_free(sent)
in
  if unchanged then let
    val () = index_shadow_put(previous)
  in index_shadow_free(current) end
  else let
    val () = index_shadow_put(current)
  in index_shadow_free(previous) end
end

fn _send_index_of {x:indexx} (image: index_image(x)): void = let
  val previous = index_shadow_take()
  val mask = (case+ previous of
    | NoIndexShadow() => index_group_all()
    | IndexShadow(other) => index_image_diff(image, other)): int
in
  if mask = 0 then let
    val () = index_shadow_put(previous)
  in index_image_free(image) end
  else let
    val () = index_shadow_put(IndexShadow(index_image_copy(image)))
    val saving = libstore_save_index(mask, image)
  in $P.finish<index_saved>(saving, llam(saved) =>
    case+ saved of
    | ~IndexSaved() => let
        val () = index_image_free(image)
      in index_shadow_free(previous) end
    | ~IndexRefused(why) => let
        val () = _index_unsend(image, previous)
      in _record_refused(why) end
    | ~IndexNotSaved() => let
        val () = _index_unsend(image, previous)
      in _save_failed() end) end
end

fn _send_index (): void =
  case+ _image_of_collections() of
  | ~IndexNotImaged() => ()
  | ~IndexImaged(image) => _send_index_of(image)

(* Saves the library: each book that changed since it was read or last
   saved, in its own record, only the groups that changed, in an update that
   reads the stored record first (libstore); the records of the books gone;
   the collections' record if it changed. Nothing is written over a library
   that could not be read (#174). The changes of the other records that were
   not kept are sent again with it (keyword: unkept change) *)
#pub fn lib_save (): void

implement lib_save () = let
  val () = unkept_changes_send()
in
  if ~storage_savable(LibraryRecord()) then ()
  else let
    val library = lib_take()
    val+ LibCell(books, _) = library
    val shadow_cell = shadow_take()
    val+ ShadowCell(list) = shadow_cell
    val planned = _plan(books, list, 0, pending_nil())
    val gone = _stale(list, books, ids_nil())
    val () = shadow_put(shadow_cell)
    val () = lib_put(library)
    val () = _send_all(planned)
    val () = _delete_all(gone)
  in _send_index() end
end

(* The little-endian int at buf[start, start + 4) *)
fn _int32_at {l:agz}{owner:addr}{n:nat}{start:nat | start + 4 <= n}
  (buf: !$A.arrx(byte, l, n, owner), start: int start): Int = let
  val byte0 = $AR.low_byte(byte2int0($A.get<byte>(buf, start)))
  val byte1 = $AR.low_byte(byte2int0($A.get<byte>(buf, start + 1)))
  val byte2 = $AR.low_byte(byte2int0($A.get<byte>(buf, start + 2)))
  val byte3 = $AR.low_byte(byte2int0($A.get<byte>(buf, start + 3)))
  val high = (if byte3 < 128 then byte3 else byte3 - 256): [high:int | ~128 <= high; high < 128] int high
in byte0 + byte1 * 256 + byte2 * 65536 + high * 16777216 end

(* buf[start, start + count) into out[0, count), out being longer *)
fun _bytes_of_into {l:agz}{owner:addr}{n:nat}{start,count:nat | start + count <= n}{out_loc:agz}{out_size:pos | count < out_size}
  {j:nat | j <= count} .<count - j>.
  (buf: !$A.arrx(byte, l, n, owner), start: int start, count: int count, out: !$A.arr(byte, out_loc, out_size), j: int j): void =
  if j >= count then ()
  else let
    val () = $A.set<byte>(out, j, $A.get<byte>(buf, start + j))
  in _bytes_of_into(buf, start, count, out, j + 1) end

fun _bytes_of {l:agz}{owner:addr}{n:nat}{start,count:nat | start + count <= n}{out_loc:agz}{j:nat | j <= count} .<count - j>.
  (buf: !$A.arrx(byte, l, n, owner), start: int start, count: int count, out: !$A.arr(byte, out_loc, count), j: int j): void =
  if j >= count then ()
  else let
    val () = $A.set<byte>(out, j, $A.get<byte>(buf, start + j))
  in _bytes_of(buf, start, count, out, j + 1) end

(* The books stored in buf[start, n), read from an earlier run's bytes
   and checked here, once; onto books, parsed so far (at most
   LIB_MAX) *)
fun _parse_books {l:agz}{owner:addr}{n:nat}{start:nat | start <= n}{parsed:nat | parsed <= LIB_MAX} .<n - start>.
  (buf: !$A.arrx(byte, l, n, owner), n: int n, start: int start, books: books(parsed), parsed: int parsed, version: int)
  : [count:nat | count <= LIB_MAX] @(books(count), int count) =
  if parsed >= 100000 then @(books, parsed)
  else if start + 9 > n then @(books, parsed)
  else let
    val id_high = _int32_at(buf, start)
    val id_low = _int32_at(buf, start + 4)
    val title_len = $AR.low_byte(byte2int0($A.get<byte>(buf, start + 8)))
  in
    if title_len <= 0 then @(books, parsed)
    else if start + 9 + title_len + 1 > n then @(books, parsed)
    else let
      val author_at = start + 9 + title_len
      val author_len = $AR.low_byte(byte2int0($A.get<byte>(buf, author_at)))
    in
      if author_len <= 0 then @(books, parsed)
      else if author_at + 1 + author_len + 40 > n then @(books, parsed)
      else let
        val title = $A.alloc<byte>(title_len)
        val () = _bytes_of(buf, start + 9, title_len, title, 0)
        val author = $A.alloc<byte>(author_len)
        val () = _bytes_of(buf, author_at + 1, author_len, author, 0)
        val numbers_at = author_at + 1 + author_len
        val key = !_next_key
        val () = !_next_key := key + 1
        val cover_done = _int32_at(buf, numbers_at + 36)
        val choices = book_choices_of_numbers(_int32_at(buf, numbers_at), $AR.low_byte(cover_done), 0)
        val () = _choices_found(id_high, id_low, 0, choices)
        val nums = @{
          key = key, id_high = id_high, id_low = id_low,
          shelf = choices.shelf, added = _int32_at(buf, numbers_at + 4), opened = _int32_at(buf, numbers_at + 8),
          chapter = _int32_at(buf, numbers_at + 12), chapters = _int32_at(buf, numbers_at + 16), page = _int32_at(buf, numbers_at + 20),
          pages = _int32_at(buf, numbers_at + 24), anchor = _int32_at(buf, numbers_at + 28), file_size = _int32_at(buf, numbers_at + 32),
          cover = choices.cover, done = $AR.band_g1($AR.low_byte($AR.bsr_int_int(cover_done, 8)), 1),
          series_position = 0, collections = 0, minutes_read = 0, pages_read = 0, finished_at = 0,
          shelf_modified = 0, collections_modified = 0, finished_modified = 0, minutes_elsewhere = 0, pages_elsewhere = 0,
          place_modified = 0, place_declined = 0, progress_weighted = 0, text_directions = 0, want_to_read = 0, want_modified = 0
        }: bnums
        (* QLB2 has the series after; QLB3, then the collections; QLB1,
           neither *)
        val series_at = numbers_at + 40
        val series_len = (if version >= 2 then (if series_at < n then $AR.low_byte(byte2int0($A.get<byte>(buf, series_at))) else 0) else 0)
          : [series_len:nat | series_len < 256] int series_len
        val tail = (if version >= 6 then 49 else if version >= 5 then 41 else if version >= 4 then 21 else if version >= 3 then 9 else 5): [tail:int | tail == 5 || tail == 9 || tail == 21 || tail == 41 || tail == 49] int tail
      in
        if version < 2 then _parse_books(buf, n, series_at, books_cons(Book(title, title_len, author, author_len, $A.alloc<byte>(1), 0, nums), books), parsed + 1, version)
        else if series_at + tail + series_len > n then let
          val () = $A.free<byte>(title)
          val () = $A.free<byte>(author)
        in @(books, parsed) end
        else let
          val series = $A.alloc<byte>(series_len + 1)
          val () = _bytes_of_into(buf, series_at + 1, series_len, series, 0)
          val nums = @{
            key = nums.key, id_high = nums.id_high, id_low = nums.id_low, shelf = nums.shelf, added = nums.added,
            opened = nums.opened, chapter = nums.chapter, chapters = nums.chapters, page = nums.page, pages = nums.pages,
            anchor = nums.anchor, file_size = nums.file_size, cover = nums.cover, done = nums.done,
            series_position = _series_read(_int32_at(buf, series_at + 1 + series_len), 0),
            collections = (if version >= 3 then (if series_at + 9 + series_len <= n then g1ofg0($AR.band_int_int(_int32_at(buf, series_at + 5 + series_len), 255)) else 0) else 0): Int,
            (* QLB4: how long it has been read, and when it was finished *)
            minutes_read = (if version >= 4 then (if series_at + 21 + series_len <= n then _int32_at(buf, series_at + 9 + series_len) else 0) else 0): Int,
            pages_read = (if version >= 4 then (if series_at + 21 + series_len <= n then _int32_at(buf, series_at + 13 + series_len) else 0) else 0): Int,
            finished_at = (if version >= 4 then (if series_at + 21 + series_len <= n then _int32_at(buf, series_at + 17 + series_len) else 0) else 0): Int,
            (* QLB5: when its shelf, collections and being finished
               changed, and its reading on other devices *)
            shelf_modified = (if version >= 5 then (if series_at + 41 + series_len <= n then _int32_at(buf, series_at + 21 + series_len) else 0) else 0): Int,
            collections_modified = (if version >= 5 then (if series_at + 41 + series_len <= n then _int32_at(buf, series_at + 25 + series_len) else 0) else 0): Int,
            finished_modified = (if version >= 5 then (if series_at + 41 + series_len <= n then _int32_at(buf, series_at + 29 + series_len) else 0) else 0): Int,
            minutes_elsewhere = (if version >= 5 then (if series_at + 41 + series_len <= n then _int32_at(buf, series_at + 33 + series_len) else 0) else 0): Int,
            pages_elsewhere = (if version >= 5 then (if series_at + 41 + series_len <= n then _int32_at(buf, series_at + 37 + series_len) else 0) else 0): Int,
            (* QLB6: when its place last changed, and the latest place
               another device read that was declined here *)
            place_modified = (if version >= 6 then (if series_at + 49 + series_len <= n then _int32_at(buf, series_at + 41 + series_len) else 0) else 0): Int,
            place_declined = (if version >= 6 then (if series_at + 49 + series_len <= n then _int32_at(buf, series_at + 45 + series_len) else 0) else 0): Int,
            progress_weighted = 0, text_directions = 0, want_to_read = 0, want_modified = 0
          }: bnums
        in _parse_books(buf, n, series_at + tail + series_len,
             books_cons(Book(title, title_len, author, author_len, series, series_len, nums), books), parsed + 1, version) end
      end
    end
  end

(* The collections stored in buf[start, n), left of them still to read,
   after the count in collections: where the books start, and the
   collections *)
fun _parse_names {l:agz}{owner:addr}{n:nat}{start:nat | start <= n}{count:nat | count <= COLL_MAX} .<COLL_MAX - count>.
  (buf: !$A.arrx(byte, l, n, owner), n: int n, start: int start, left: int, collections: colls(count), count: int count)
  : [books_at:nat | books_at <= n][total:nat | total <= COLL_MAX] @(int books_at, colls(total), int total) =
  if left <= 0 then @(start, collections, count)
  else if count >= 8 then @(start, collections, count)
  else if start + 1 > n then @(start, collections, count)
  else let
    val name_len = $AR.low_byte(byte2int0($A.get<byte>(buf, start)))
  in
    if name_len <= 0 then @(start, collections, count)
    else if name_len > 40 then @(start, collections, count)
    else if start + 1 + name_len > n then @(start, collections, count)
    else let
      val name = $A.alloc<byte>(name_len + 1)
      val () = _bytes_of_into(buf, start + 1, name_len, name, 0)
    in _parse_names(buf, n, start + 1 + name_len, left - 1, _colls_insert(collections, count, name, name_len), count + 1) end
  end

(* The collections of a library stored as version in buf[0, n), and
   where its books start *)
fn _names_of {l:agz}{owner:addr}{n:nat | n >= 4}
  (buf: !$A.arrx(byte, l, n, owner), n: int n, version: int)
  : [books_at:nat | books_at <= n][total:nat | total <= COLL_MAX] @(int books_at, colls(total), int total) =
  if version < 3 then @(4, colls_nil(), 0)
  else if n <= 4 then @(n, colls_nil(), 0)
  else _parse_names(buf, n, 5, byte2int0($A.get<byte>(buf, 4)), colls_nil(), 0)

(* The byte sum of buf[i, n) modulo 2 to the 24, onto sum *)
fun _byte_sum {l:agz}{owner:addr}{n:nat}{i:nat | i <= n}{s:nat | s < 16777216} .<n - i>.
  (buf: !$A.arrx(byte, l, n, owner), n: int n, i: int i, sum: int s): [r:nat | r < 16777216] int r =
  if i >= n then sum
  else _byte_sum(buf, n, i + 1, $AR.band_g1(sum + $AR.low_byte(byte2int0($A.get<byte>(buf, i))), 16777215))

(* The puts of the books planned, onto batch *)
fun _batch_of {count,added:nat} .<count>. (planned: !pending(count), batch: batch(added)): [more:nat] batch(more) =
  case+ planned of
  | pending_nil() => batch
  | pending_cons(id_high, id_low, _, image, rest) => _batch_of(rest, batch_add_book(batch, id_high, id_low, image))

(* The books planned, now what their records hold: their shadows *)
fun _shadows_of {count:nat} .<count>. (planned: pending(count)): void =
  case+ planned of
  | ~pending_nil() => ()
  | ~pending_cons(id_high, id_low, _, image, rest) => let
      val () = _shadow_add(id_high, id_low, image)
    in _shadows_of(rest) end

fun _pending_free {count:nat} .<count>. (planned: pending(count)): void =
  case+ planned of
  | ~pending_nil() => ()
  | ~pending_cons(_, _, _, image, rest) => let val () = book_image_free(image) in _pending_free(rest) end

(* ============================================================
   A library that could not be read (#374)
   ============================================================ *)

(* Why the last read of the library failed, if it did: the screen shows
   it, and what is offered depends on it *)
val _read_outcome = ref<read_attempt>(AttemptRead())
val _read_kind = ref<failure_kind>(KindNoReasonGiven())

(* Whether the one retry has been used (or is under way): the first read
   at start-up is not counted. After it a failure has no remedy for the
   rest of the session, so Try again is one honest retry and no loop *)
val _retry_spent = ref<bool>(false)

(* An unexpected failure: the banner says an unexpected error occurred,
   with the name and message as the browser gave them in the details *)
fn _banner_unexpected {call_len:pos | call_len < 64}
  (text: unexpected_text, call: string call_len): void =
  case+ text of
  | ~NoUnexpectedText() =>
    notice_unexpected("reading your library", call, CaseNamed("ReadUnexpected"), NoAnswer())
  | ~UnexpectedText(bytes, count, whole) =>
    if count < whole then
      notice_unexpected("reading your library", call, CaseNamed("ReadUnexpected"), AnswerCut("name and message", bytes, count, whole))
    else
      notice_unexpected("reading your library", call, CaseNamed("ReadUnexpected"), AnswerShown("name and message", bytes, count))

(* What a failure is told with. A kind the screen already says
   completely (what happened, what Quire did, what to do, and the
   browser's name for it, which is what a report needs) has no banner
   over the library: a banner is a fixed overlay, and on a short window
   it covered Try again, the one thing the screen offers (#374, CI on
   mobile-portrait). Only an unexpected failure has one: it carries what
   the screen cannot (the name and message, Copy details, Report), and
   its screen offers no button for it to cover. *)
fn _failure_told {call_len:pos | call_len < 64}
  (kind: failure_kind, text: unexpected_text, call: string call_len): void =
  case+ kind of
  | KindUnexpected() => _banner_unexpected(text, call)
  | KindTransient() => unexpected_text_free(text)
  | KindStorageBlocked() => unexpected_text_free(text)
  | KindNewerVersion() => unexpected_text_free(text)
  | KindAborted() => unexpected_text_free(text)
  | KindNoReasonGiven() => unexpected_text_free(text)
  | KindBytesUnreadable() => unexpected_text_free(text)

(* The library could not be read, for this reason: it is not saved over
   this session, the screen says why, and the banner has the details *)
fn _read_failed {call_len:pos | call_len < 64} (found: failure_found, call: string call_len): void =
  case+ found of
  | ~FailureFound(kind, text) => let
      val () = !_read_kind := kind
      val () = !_read_outcome := AttemptFailed()
      val () = storage_unreadable(LibraryRecord())
    in _failure_told(kind, text, call) end

fn _failed_bytes (): void =
  _read_failed(FailureFound(KindBytesUnreadable(), NoUnexpectedText()), "idb_get")

(* A failure with no name of its own (the conversion could not keep what
   it read), said as unexpected *)
fn _failed_unexpected {text_len:pos | text_len < 256} (text: string text_len): void =
  _read_failed(FailureFound(KindUnexpected(), unexpected_literal(text)), "idb_write_all")

(* The library kept before there were records (#354), under "lib": read,
   shown, and written as records in one transaction, all or none, the
   collections' record with the size and sum of what was read. "lib" itself
   is never changed. The promise resolves with the number of books. *)
fn _convert_legacy (): $P.promise(int, $P.Chained) = let
  val key = $A.alloc<byte>(3)
  val () = $A.write_text(key, 0, $A.text_lit("lib"), 3)
  val @(key_frozen, key_bytes) = $A.freeze<byte>(key)
  val stored = $KV.kv_get(key_bytes, 3)
  val () = release_bytes(key_frozen, key_bytes)
in
  $P.and_then<$KV.kv_lookup><int>(stored, llam(found) =>
    case+ kv_library_content(found) of
    | ~LibraryNone() => $P.ret<int>(0)
    (* said, with why, and never saved over (#174) *)
    | ~LibraryFailed(why) => let val () = _read_failed(why, "idb_get") in $P.ret<int>(0) end
    | ~LibraryContent(owner, buf, n) =>
      if n < 4 then let
        val () = piece_free(owner, buf)
        val () = _failed_bytes()
      in $P.ret<int>(0) end
      else if byte2int0($A.get<byte>(buf, 0)) <> 81 then let
        val () = piece_free(owner, buf)
        val () = _failed_bytes()
      in $P.ret<int>(0) end
      else if byte2int0($A.get<byte>(buf, 3)) < 49 then let
        val () = piece_free(owner, buf)
        val () = _failed_bytes()
      in $P.ret<int>(0) end
      else if byte2int0($A.get<byte>(buf, 3)) > 54 then let
        val () = piece_free(owner, buf)
        val () = _failed_bytes()
      in $P.ret<int>(0) end
      else let
        val version = byte2int0($A.get<byte>(buf, 3)) - 48
        val @(books_at, collections, collection_count) = _names_of(buf, n, version)
        val () = colls_put(CollCell(collections, collection_count))
        val () = _choices_unread_put(ChoicesAllRead())
        val () = !_choice_names_lost := false
        val @(parsed, count) = _parse_books(buf, n, books_at, books_nil(), 0, version)
        val sum = _byte_sum(buf, n, 0, 0)
        val () = piece_free(owner, buf)
        val () = !_legacy_size := n
        val () = !_legacy_sum := sum
        val sorted = _sort(parsed, books_nil(), !_sort_order)
        val no_shadows = shadows_nil()
        val planned = _plan(sorted, no_shadows, 0, pending_nil())
        val () = shadows_free(no_shadows)
        val () = lib_put(LibCell(sorted, count))
      in
        case+ _image_of_collections() of
        | ~IndexNotImaged() => let
            val () = _pending_free(planned)
            val () = _failed_unexpected("converting the old library: a number in it does not fit 32 bits")
          in $P.ret<int>(count) end
        | ~IndexImaged(index) => let
            val batch = batch_add_index(_batch_of(planned, BatchNone()), index)
            val committing = batch_commit(batch)
          in
            $P.and_then<kv_written><int>(committing, llam(written) =>
              case+ written of
              | ~KvKept() => let
                  val () = _shadows_of(planned)
                  val () = index_shadow_put(IndexShadow(index))
                  val () = _choices_told()
                in $P.ret<int>(count) end
              (* the records are not there: nothing is written piecemeal over a
                 library that has not been converted; why, as kv said it, is the failure's text *)
              | ~KvNotKept(found) => let
                  val () = _pending_free(planned)
                  val () = index_image_free(index)
                  val () = _read_failed(found, "kv_write_all")
                in $P.ret<int>(count) end)
          end
      end)
end

(* The books read, each with the place its record gives it in the library's
   order, in that order *)
datavtype ranked(int) =
  | ranked_nil(0) of ()
  | {count:nat} ranked_cons(count + 1) of (Int, book, ranked(count))

fun _rank_insert {count:nat} .<count>. (position: Int, book: book, list: ranked(count)): ranked(count + 1) =
  case+ list of
  | ~ranked_nil() => ranked_cons(position, book, ranked_nil())
  | ~ranked_cons(other_position, other, rest) =>
    if position < other_position then ranked_cons(position, book, ranked_cons(other_position, other, rest))
    else ranked_cons(other_position, other, _rank_insert(position, book, rest))

fun _ranked_books {count,more:nat} .<count>. (list: ranked(count), books: books(more)): books(count + more) =
  case+ list of
  | ~ranked_nil() => books
  | ~ranked_cons(_, book, rest) => books_cons(book, _ranked_books(rest, books))

(* A stored book taken into the library: it is the book, and its shadow is
   the image its record gave, so only a change to it is saved *)
fn _adopt_image {x:bookx}{parsed:nat | parsed <= LIB_MAX} (image: book_image(x), books: ranked(parsed), parsed: int parsed)
  : [count:nat | count <= LIB_MAX] @(ranked(count), int count) =
  if parsed >= 100000 then let val () = book_image_free(image) in @(books, parsed) end
  else let
    val book = _book_of_image(image)
    val stored = book_image_numbers(image)
    val () = _shadow_add(stored.id_high, stored.id_low, image)
  in @(_rank_insert(stored.position, book, books), parsed + 1) end

(* How many records of the library cannot be read and can be set aside
   (damaged, or not Quire's; one a newer Quire wrote never is), as the
   last read found them, and how many have been set aside since *)
val _aside_count = ref<int>(0)
val _aside_done = ref<int>(0)

fn _aside_counted (why: unusable): void =
  case+ why of
  | UnusableNewer() => ()
  | UnusableDamaged() => !_aside_count := !_aside_count + 1
  | UnusableNotQuire() => !_aside_count := !_aside_count + 1

(* The books read from their records, onto books: those that could not be
   used, and those that lost a group, are counted *)
fun _adopt_books {stored,parsed:nat | parsed <= LIB_MAX} .<stored>.
  (stored: stored_books(stored), books: ranked(parsed), parsed: int parsed, unusable: int, lossy: int)
  : [count:nat | count <= LIB_MAX] @(ranked(count), int count, int, int) =
  case+ stored of
  | ~StoredNone() => @(books, parsed, unusable, lossy)
  | ~StoredSome(one, rest) =>
    (case+ one of
    | ~WholeBook(_, _, image) => let
        val @(more, total) = _adopt_image(image, books, parsed)
      in _adopt_books(rest, more, total, unusable, lossy) end
    | ~LossyBook(_, _, image) => let
        val @(more, total) = _adopt_image(image, books, parsed)
      in _adopt_books(rest, more, total, unusable, lossy + 1) end
    | ~EmptiedBook(_, _, image) => let
        val @(more, total) = _adopt_image(image, books, parsed)
      in _adopt_books(rest, more, total, unusable, lossy + 1) end
    | ~UnusableBook(_, _, why) => let
        val () = _aside_counted(why)
      in _adopt_books(rest, books, parsed, unusable + 1, lossy) end)

(* How the collections' record was read: as it was, with a loss (they are shown, the lost group's defaults standing in), or not
   at all (no collections, until one is made) *)
datatype index_adopted =
  | IndexAdoptedWhole
  | IndexAdoptedLossy
  | IndexAdoptedUnreadable

fn _adopt_index (index: stored_index): index_adopted =
  case+ index of
  | ~IndexNone() => let
      val () = _index_shadow_current()
    in IndexAdoptedWhole() end
  | ~WholeIndex(image) => let
      val numbers = index_image_numbers(image)
      val () = !_legacy_size := numbers.legacy_size
      val () = !_legacy_sum := numbers.legacy_sum
      val @(collections, count) = _colls_of_index(image, 0, colls_nil(), 0)
      val () = colls_put(CollCell(collections, count))
      val () = index_image_free(image)
      val () = _index_shadow_current()
    in IndexAdoptedWhole() end
  | ~LossyIndex(image) => let
      val numbers = index_image_numbers(image)
      val () = !_legacy_size := numbers.legacy_size
      val () = !_legacy_sum := numbers.legacy_sum
      val @(collections, count) = _colls_of_index(image, 0, colls_nil(), 0)
      val () = colls_put(CollCell(collections, count))
      val () = index_image_free(image)
      val () = _index_shadow_current()
    in IndexAdoptedLossy() end
  | ~UnusableIndex(why) => let
      val () = _aside_counted(why)
      val () = _index_shadow_current()
    in IndexAdoptedUnreadable() end

(* What reading the records lost is said once, apart from what is kept *)
fn _adopt_told (unusable: int, lossy: int, index: index_adopted): void =
  if unusable > 0 then notice_say(if !_aside_count > 0 then BooksNotReadCanSetAside() else BooksNotRead())
  else if lossy > 0 then notice_say(DetailsDamaged())
  else
    (case+ index of
     | IndexAdoptedWhole() => _choices_told()
     | IndexAdoptedLossy() => notice_say(DetailsDamaged())
     | IndexAdoptedUnreadable() => notice_say(if !_aside_count > 0 then CollectionsNotReadCanSetAside() else CollectionsNotRead()))

(* Reads the library: its records, or the old "lib" converted to them. The
   promise resolves with the number of books. *)
#pub fn lib_load (): $P.promise(int, $P.Chained)

fn _load_records (): $P.promise(int, $P.Chained) =
  $P.and_then<library_read><int>(libstore_read(), llam(read) =>
    case+ read of
    | ~ReadFailed(why) => let val () = _read_failed(why, "idb_get_prefix") in $P.ret<int>(0) end
    | ~ReadNothing() => _convert_legacy()
    | ~ReadLibrary(index, stored, stored_count) => let
        val no_index = (case+ index of IndexNone() => true | _ => false): bool
      in
        (* records of books and no collections' record is a library that
           was never converted only when it holds no book either *)
        if no_index && stored_count <= 0 then let
          val () = stored_index_free(index)
          val () = stored_books_free(stored)
        in _convert_legacy() end
        else let
          val () = !_aside_count := 0
          val () = _choices_unread_put(ChoicesAllRead())
          val () = !_choice_names_lost := false
          val @(ranked_books, count, unusable, lossy) = _adopt_books(stored, ranked_nil(), 0, 0, 0)
          val books = _ranked_books(ranked_books, books_nil())
          val adopted = _adopt_index(index)
          val () = lib_put(LibCell(_sort(books, books_nil(), !_sort_order), count))
          val () = _adopt_told(unusable, lossy, adopted)
        in $P.ret<int>(count) end
      end)

(* How the library's reading ended: read, so a book added now is added to the books stored, or
   not readable (its failure is said, and no book is added over what is stored, #174) *)
#pub datatype library_settled =
  | SettledRead
  | SettledUnread

implement $P.dispose<library_settled>(_) = ()

(* Who waits for the library's reading, the last to ask first *)
datavtype settled_waits(int) =
  | WaitsNone(0) of ()
  | {count:nat} WaitsOne(count + 1) of ($P.resolver(library_settled), settled_waits(count))

(* The library's reading, going on or ended. Who waits for it is in _settled_waits *)
datatype library_settling = StillReading | EndedRead | EndedUnread

val _settling = ref<library_settling>(StillReading())
val _settled_waits = ref<[count:nat] settled_waits(count)>(WaitsNone())

(* Who waits is told how the reading ended, in the order they asked *)
fun _settled_tell {count:nat} .<count>. (waits: settled_waits(count), how: library_settled): void =
  case+ waits of
  | ~WaitsNone() => ()
  | ~WaitsOne(resolver, rest) => let
      val () = _settled_tell(rest, how)
    in $P.resolve<library_settled>(resolver, how) end

(* The library's reading ended: said before who waits is told, since an import goes on at once *)
fn _settle (how: library_settled): void = let
  val () = !_settling := (case+ how of SettledRead() => EndedRead() | SettledUnread() => EndedUnread())
  var waits: [count:nat] settled_waits(count) = WaitsNone()
  val () = ref_exch_elt<[count:nat] settled_waits(count)>(_settled_waits, waits)
in _settled_tell(waits, how) end

(* How the library's reading ended, once it has. Until then lib_load has yet to put the stored books in place of those in
   memory: a book added before it would be gone from memory with them, and its record deleted by the next lib_save as a
   book the reader removed (quire#1525) *)
#pub fn lib_settled (): $P.promise(library_settled, $P.Chained)

implement lib_settled () =
  case+ !_settling of
  | EndedRead() => $P.ret<library_settled>(SettledRead())
  | EndedUnread() => $P.ret<library_settled>(SettledUnread())
  | StillReading() => let
      val @(answer, resolver) = $P.create<library_settled>()
      var waits: [count:nat] settled_waits(count) = WaitsNone()
      val () = ref_exch_elt<[count:nat] settled_waits(count)>(_settled_waits, waits)
      var whole: [count:nat] settled_waits(count) = WaitsOne(resolver, waits)
      val () = ref_exch_elt<[count:nat] settled_waits(count)>(_settled_waits, whole)
      (* what the cell held between the two exchanges: nobody, since nothing runs between them *)
      val () = _settled_tell(whole, SettledUnread())
    in $P.vow(answer) end

implement lib_load () = let
  (* a read made again (Try again) is waited for as the first is *)
  val () = !_settling := StillReading()
  (* a read made again starts from nothing failed; only a read that
     works leaves it so *)
  val () = !_read_outcome := AttemptRead()
in
  $P.and_then<int><int>(_load_records(), llam(count) => let
    val attempt = !_read_outcome
    (* the flag that stops every save is cleared by storage_read_again
       and only when the read worked *)
    val () = (case+ storage_read_again(LibraryRecord(), attempt) of
      | Readable() => _settle(SettledRead())
      | StillUnread() => _settle(SettledUnread()))
  in $P.ret<int>(count) end)
end

(* Whether Try again is offered: the library failed to read for a reason
   a second read could change, and the one retry is not used *)
#pub datatype retry_offer =
  | RetryOffered
  | RetryNotOffered

#pub fn lib_retry_offer (): retry_offer

implement lib_retry_offer () =
  if !_retry_spent then RetryNotOffered()
  else (case+ !_read_outcome of
    | AttemptRead() => RetryNotOffered()
    | AttemptFailed() => (case+ remedy_of(!_read_kind) of
      | ~TryAgain(pf | _) => let prval HopeTransient() = pf in RetryOffered() end
      | ~NoRemedy() => RetryNotOffered()))

(* Try again was pressed: the retry is spent, whatever comes of it, and
   RetryOffered says the read may be made again (the caller reads it
   through its start-up steps) *)
#pub fn lib_retry_begin (): retry_offer

implement lib_retry_begin () =
  case+ lib_retry_offer() of
  | RetryOffered() => let val () = !_retry_spent := true in RetryOffered() end
  | RetryNotOffered() => RetryNotOffered()

(* The records could not be moved to the app's files (keyword: kv-store, quire#1459): the library is not read,
   its failure is said as a read's, and no Try again is offered, since a read now would read a copy that did not
   end; the next start copies again *)
#pub fn lib_not_moved (found: failure_found): void

implement lib_not_moved (found) = let
  val () = !_retry_spent := true
  val () = _read_failed(found, "store_move")
in _settle(SettledUnread()) end

(* ============================================================
   Setting unreadable records aside
   ============================================================ *)

(* The records that cannot be read and can be set aside, as the last read
   found them *)
#pub fn lib_aside_count (): int

implement lib_aside_count () = !_aside_count

(* What a press of Set aside came to: the library could not be read, or how
   many records were set aside and how many no longer needed it (one that
   reads by now or is gone: in the app, a set aside the journal's replay
   finished, keyword kv-journal) *)
datavtype aside_tally =
  | AsideUnread
  | AsideTally of (int, int)

implement $P.dispose<aside_tally>(tally) =
  case+ tally of
  | ~AsideUnread() => ()
  | ~AsideTally(_, _) => ()

(* One if the record was set aside *)
fn _aside_added (result: aside_result): int =
  case+ result of
  | AsideDone() => 1
  | AsideNotNeeded() => 0
  | AsideNewer() => 0
  | AsideFailed() => 0

(* One if the record no longer needs to be set aside *)
fn _aside_cleared (result: aside_result): int =
  case+ result of
  | AsideDone() => 0
  | AsideNotNeeded() => 1
  | AsideNewer() => 0
  | AsideFailed() => 0

(* Each book of stored whose record cannot be used set aside, one
   transaction each; the promise resolves with how many were, and how many
   no longer needed it *)
fun _aside_books {count:nat} .<count>. (stored: stored_books(count), done: int, cleared: int): $P.promise(aside_tally, $P.Chained) =
  case+ stored of
  | ~StoredNone() => $P.ret<aside_tally>(AsideTally(done, cleared))
  | ~StoredSome(one, rest) =>
    (case+ one of
     | ~WholeBook(_, _, image) => let
         val () = book_image_free(image)
       in _aside_books(rest, done, cleared) end
     | ~LossyBook(_, _, image) => let
         val () = book_image_free(image)
       in _aside_books(rest, done, cleared) end
     | ~EmptiedBook(_, _, image) => let
         val () = book_image_free(image)
       in _aside_books(rest, done, cleared) end
     | ~UnusableBook(id_high, id_low, why) => let
         val settable = (case+ why of
           | UnusableNewer() => false
           | UnusableDamaged() => true
           | UnusableNotQuire() => true): bool
       in
         if settable then
           $P.and_then<aside_result><aside_tally>(libstore_set_aside_book(id_high, id_low), llam(result) =>
             _aside_books(rest, done + _aside_added(result), cleared + _aside_cleared(result)))
         else _aside_books(rest, done, cleared)
       end)

(* The collections' record, then each book's, set aside when it cannot be
   used. Every record is read again in the transaction that sets it aside,
   so a record that reads by now, or a newer Quire's, is left. Resolves
   with the tally, AsideUnread when the library could not be read to find
   them *)
fn lib_set_aside (): $P.promise(aside_tally, $P.Chained) =
  $P.and_then<library_read><aside_tally>(libstore_read(), llam(read) =>
    case+ read of
    | ~ReadFailed(found) => let val () = failure_found_free(found) in $P.ret<aside_tally>(AsideUnread()) end
    | ~ReadNothing() => $P.ret<aside_tally>(AsideTally(0, 0))
    | ~ReadLibrary(index, stored, _) =>
      (case+ index of
       | ~UnusableIndex(why) => let
           val settable = (case+ why of
             | UnusableNewer() => false
             | UnusableDamaged() => true
             | UnusableNotQuire() => true): bool
         in
           if settable then
             $P.and_then<aside_result><aside_tally>(libstore_set_aside_index(), llam(result) =>
               _aside_books(stored, _aside_added(result), _aside_cleared(result)))
           else _aside_books(stored, 0, 0)
         end
       | other => let
           val () = stored_index_free(other)
         in _aside_books(stored, 0, 0) end))

(* Settings' row on what cannot be read: shown while there is something to
   set aside, or to say what was set aside *)
#pub fn lib_aside_show (): void

implement lib_aside_show () =
  if !_aside_count > 0 then let
    val () = ui_text_long("settings-aside-text", "Some of what Quire stored for your library cannot be read. Quire can keep a copy of each and start those records over, so the books can be imported again. Restore backup then brings back their places, shelves and notes.")
    val () = ui_show("settings-aside", true)
  in ui_show("settings-set-aside", true) end
  else if !_aside_done > 0 then let
    val () = ui_text_long("settings-aside-text", "Quire kept a copy of the records it could not read and started them over. Import those books again, then restore a backup to bring back their places, shelves and notes.")
    val () = ui_show("settings-aside", true)
  in ui_show("settings-set-aside", false) end
  else ui_show("settings-aside", false)

(* Set aside was pressed: what was set aside, and what no longer needs it, is
   counted off, and said *)
#pub fn lib_aside_run (): void

implement lib_aside_run () =
  $P.finish<aside_tally>(lib_set_aside(), llam(tally) =>
    case+ tally of
    | ~AsideUnread() => let
        val () = notice_say(AsideNotRead())
      in lib_aside_show() end
    | ~AsideTally(done, cleared) => let
        val () = (if done + cleared < !_aside_count then notice_say(AsideIncomplete()) else ())
        val () = !_aside_done := !_aside_done + done
        val left = !_aside_count - done - cleared
        val () = !_aside_count := (if left > 0 then left else 0)
      in lib_aside_show() end)

(* ============================================================
   The search query
   ============================================================ *)

(* What the library view has to show: books, nothing to show, or a library that
   could not be read (#354) *)
datavtype library_view =
  | ViewBooks
  | ViewEmpty
  | ViewUnreadable of failure_kind

(* The library is unreadable when a read of it failed (the last one: a
   read made again starts from nothing failed). Why is held in
   _read_state, set where the read fails, so the view never has to guess *)
fn _view_of (shown: int): library_view =
  case+ !_read_outcome of
  | AttemptFailed() => ViewUnreadable(!_read_kind)
  | AttemptRead() => if shown > 0 then ViewBooks() else ViewEmpty()

(* What the screen says for a library that could not be read. Always
   what Quire did: nothing is changed, and nothing is saved until it can
   read the library. Nothing here offers to import (that is for an empty
   library) *)
fn _unreadable_text (kind: failure_kind, spent: bool): void =
  case+ kind of
  | KindTransient() =>
    if spent then ui_text_long("library-empty", "Quire still could not read your library after trying again. Reopen Quire to try once more. Quire has not changed anything and will not save until it can read your library. Details: UnknownError.")
    else ui_text_long("library-empty", "Quire could not read your library this time. Quire has not changed anything and will not save until it can read your library. Details: UnknownError.")
  | KindStorageBlocked() =>
    ui_text_long("library-empty", "Your browser is not letting Quire use its storage (a private window, or site data blocked). Allow site data for this address, or leave the private window, then reopen Quire. Quire has not changed anything and will not save until it can read your library. Details: SecurityError.")
  | KindNewerVersion() =>
    ui_text_long("library-empty", "This device holds data from a newer version of Quire. Update Quire. Quire has not changed anything and will not save until it can read your library. Details: VersionError.")
  | KindAborted() =>
    ui_text_long("library-empty", "The browser stopped Quire's read of your library. Reopen Quire to read it again. Quire has not changed anything and will not save until it can read your library. Details: AbortError.")
  | KindNoReasonGiven() =>
    ui_text_long("library-empty", "The browser did not say why Quire could not read your library. Reopen Quire to read it again. Quire has not changed anything and will not save until it can read your library. Details: NoErrorGiven.")
  | KindBytesUnreadable() =>
    ui_text_long("library-empty", "Quire could not read what is stored for your library. Reopen Quire to read it again. Quire has not changed anything and will not save until it can read your library. Details: BytesUnreadable.")
  | KindUnexpected() =>
    ui_text_long("library-empty", "An unexpected error stopped Quire from reading your library. The details are in the message above. Quire has not changed anything and will not save until it can read your library.")

(* A library that can be read: Import works and there is nothing to retry *)
fn _readable_shown (): void = let
  val () = ui_try_again_hide()
in ui_inert("import-file", false) end

(* The remedy offered: none once the one retry is spent *)
fn _remedy_for (spent: bool, kind: failure_kind): remedy =
  if spent then NoRemedy() else remedy_of(kind)

(* A library that could not be read, shown: why, Try again only when the
   kind has hope and the one retry is not spent, and Import off *)
fn _unreadable_shown (kind: failure_kind): void = let
  val spent = !_retry_spent
  val () = _unreadable_text(kind, spent)
  val remedy = _remedy_for(spent, kind)
  val () = (case+ remedy of
    | ~TryAgain(pf | _) => ui_try_again_show(pf | )
    | ~NoRemedy() => ui_try_again_hide())
in ui_inert("import-file", true) end

(* fixture: the-library-view-shows-only-the *)
(* The library view shows only the books whose title or author has
   query[0, query_len) in it (letters in any case); an empty query shows
   all *)
#pub fn lib_query_set {l:agz}{size:pos}{query_len:nat | query_len <= size} (query: $A.arr(byte, l, size), query_len: int query_len): void

fun _lower_copy {source_loc,dest_loc:agz}{size,len:nat | len <= size}{i:nat | i <= len} .<len - i>.
  (source: !$A.arr(byte, source_loc, size), dest: !$A.arr(byte, dest_loc, len), len: int len, i: int i): void =
  if i >= len then ()
  else let
    val byte_value = $AR.low_byte(byte2int0($A.get<byte>(source, i)))
    val lowered = (if byte_value >= 65 then (if byte_value <= 90 then byte_value + 32 else byte_value) else byte_value)
      : [lowered:nat | lowered < 256] int lowered
    val () = $A.set<byte>(dest, i, $A.int2byte(lowered))
  in _lower_copy(source, dest, len, i + 1) end

implement lib_query_set (query, query_len) =
  if query_len <= 0 then let val () = $A.free<byte>(query) in query_put(QueryNone()) end
  else if query_len >= 256 then let val () = $A.free<byte>(query) in query_put(QueryNone()) end
  else let
    val lowered = $A.alloc<byte>(query_len)
    val () = _lower_copy(query, lowered, query_len, 0)
    val () = $A.free<byte>(query)
  in query_put(QuerySome(lowered, query_len)) end

(* Whether query[0, query_len) is in text[0, text_len) at or after i,
   letters in any case *)
fun _matches_at {text_loc,query_loc:agz}{text_len,query_len:pos}{i:nat | i + query_len <= text_len}{j:nat | j <= query_len} .<query_len - j>.
  (text: !$A.arr(byte, text_loc, text_len), text_len: int text_len,
   query: !$A.arr(byte, query_loc, query_len), query_len: int query_len, i: int i, j: int j): bool =
  if j >= query_len then true
  else if _lower(byte2int0($A.get<byte>(text, i + j))) <> byte2int0($A.get<byte>(query, j)) then false
  else _matches_at(text, text_len, query, query_len, i, j + 1)

fun _contains {text_loc,query_loc:agz}{text_len,query_len:pos}{i:nat} .<max(text_len - i + 1, 0)>.
  (text: !$A.arr(byte, text_loc, text_len), text_len: int text_len,
   query: !$A.arr(byte, query_loc, query_len), query_len: int query_len, i: int i): bool =
  if i + query_len > text_len then false
  else if _matches_at(text, text_len, query, query_len, i, 0) then true
  else _contains(text, text_len, query, query_len, i + 1)

fn _matches (book: !book, query: !query): bool =
  case+ query of
  | QueryNone() => true
  | QuerySome(query_bytes, query_len) => let
      val+ Book(title, title_len, author, author_len, _, _, _) = book
    in if _contains(title, title_len, query_bytes, query_len, 0) then true
       else _contains(author, author_len, query_bytes, query_len, 0) end

(* ============================================================
   The library view
   ============================================================ *)

(* "N%" for percent (0 to 100) in buf, from 0; its length *)
fn _percent {l:agz} (buf: !$A.arr(byte, l, 16), percent: [percent:nat | percent <= 100] int percent)
  : [text_len:pos | text_len <= 16] int text_len = let
  val digits_end = $S.int_to_str(buf, 0, 16, percent)
  val () = $A.set<byte>(buf, digits_end, $A.int2byte(37))
in digits_end + 1 end

(* What a book's progress is told from: the reader's own weighing of the
   place by the chapters' sizes (thousandths of the book), or, for a book
   not read since that was kept, the place counted in chapters, each
   weighing the same (#426) *)
datatype progress_basis =
  | ByChapters of ()
  | Weighed of int

(* The stored number decoded once: 0 is none, else the thousandth plus
   one; a number no reader wrote is none too *)
fn _progress_basis_of (stored: Int): progress_basis =
  if stored >= 1 then (if stored <= 1001 then Weighed(stored - 1) else ByChapters())
  else ByChapters()

(* How far through the book with numbers nums is, in percent *)
fn _progress (nums: bnums): [percent:nat | percent <= 100] int percent = let
  val chapters = nums.chapters
  val stored_chapter = nums.chapter
  val stored_pages = nums.pages
  val stored_page = nums.page
in
  if nums.done > 0 then 100
  else (case+ _progress_basis_of(nums.progress_weighted) of
  | Weighed(thousandth) => let
      val percent = g1ofg0(thousandth / 10)
    in (if percent >= 0 then (if percent <= 100 then percent else 100) else 0): [percent:nat | percent <= 100] int percent end
  | ByChapters() =>
  if chapters <= 0 then 0
  (* a count stored by an earlier run: past these, no book has them *)
  else if chapters > 1000000 then 0
  else if stored_pages > 1000000 then 0
  else let
    val chapter = (if stored_chapter >= 0 then (if stored_chapter < chapters then stored_chapter else chapters - 1) else 0)
      : [chapter:nat | chapter < 1000000] int chapter
    val pages = (if stored_pages > 0 then stored_pages else 1): [pages:pos | pages <= 1000000] int pages
    val page = (if stored_page >= 0 then (if stored_page < pages then stored_page else pages - 1) else 0)
      : [page:nat | page < 1000000] int page
    val percent = (chapter * 100 + (page * 100) / pages) / chapters
    val percent = (if percent >= 0 then (if percent <= 100 then percent else 100) else 0): [percent:nat | percent <= 100] int percent
  in percent end)
end

#pub fn lib_progress (nums: bnums): [percent:nat | percent <= 100] int percent
implement lib_progress (nums) = _progress(nums)

(* Shows the cover of the book with this id (stored under 'c') in
   element base<index>-cover, unless the view was rendered again since
   generation *)
fn _show_cover {base_len:pos | base_len <= 16}{index:nat}
  (base: string base_len, index: int index, id_high: int, id_low: int, cover: image_type, generation: int): void = let
  val key = lib_key(99, id_high, id_low)
  val @(key_frozen, key_bytes) = $A.freeze<byte>(key)
  val stored = $KV.kv_get(key_bytes, 15)
  val () = release_bytes(key_frozen, key_bytes)
in
  $P.finish<$KV.kv_lookup>(stored, llam(found) =>
    case+ kv_lookup_content(found) of
    | ~NoStoredContent() => ()
    (* the placeholder, as for a book without a cover *)
    | ~ContentUnreadable() => ()
    | ~StoredContent(owner, buf, n) =>
      if !_render_gen <> generation then piece_free(owner, buf)
      else let
        val mime = image_mime(cover)
        val mime_len = g1u2i(string1_length(mime))
        val mime_text = $A.alloc<byte>(mime_len)
        val () = $A.write_text(mime_text, 0, $A.text_lit(mime), mime_len)
        val @(mime_frozen, mime_bytes) = $A.freeze<byte>(mime_text)
        val @(cover_id, cover_id_len) = nid_make2(base, index, "-cover")
        val @(id_frozen, id_bytes) = $A.freeze<byte>(cover_id)
        val @(data_frozen, data_bytes) = $A.freeze<byte>(buf)
        val () = $BDOM.set_image_src(id_bytes, cover_id_len, data_bytes, n, mime_bytes, mime_len)
        val () = $A.drop<byte>(data_frozen, data_bytes)
        val () = piece_free(owner, $A.thaw<byte>(data_frozen))
        val () = release_bytes(id_frozen, id_bytes)
      in release_bytes(mime_frozen, mime_bytes) end)
end

(* ============================================================
   Book info's accessibility section: the book's metadata (stored under
   'z' by import.bats) in the W3C Publishing Community Group's display
   guidelines' words and order
   ============================================================ *)

(* Whether a level is the one given *)
fn _is_level (level: wcag_level, wanted: wcag_level): bool = let
  fn rank (level: wcag_level): int = case+ level of NoLevel() => 0 | LevelA() => 1 | LevelAA() => 2 | LevelAAA() => 3
in rank(level) = rank(wanted) end

(* Line number line of the section, with text; the next line's number *)
fn _a11y_line {line:nat}{text_len:pos | text_len < 256} (line: int line, text: string text_len): [next:nat] int next = let
  val @(line_id, line_id_len) = nid_make("a11y-line", line)
  val () = ui_add_n("book-info-a11y-list", line_id, line_id_len, TDiv)
  val @(line_id, line_id_len) = nid_make("a11y-line", line)
  val () = ui_text_n(line_id, line_id_len, text)
in line + 1 end

(* A group's heading, as line number line *)
fn _a11y_group {line:nat}{text_len:pos | text_len < 256} (line: int line, text: string text_len): [next:nat] int next = let
  val next = _a11y_line(line, text)
  val @(line_id, line_id_len) = nid_make("a11y-line", line)
  val () = ui_attr_n(line_id, line_id_len, AClass, "a11yg")
in next end

fn _line_if {line:nat}{text_len:pos | text_len < 256} (on: bool, line: int line, text: string text_len): [next:nat] int next =
  if on then _a11y_line(line, text) else line

fn _group_if {line:nat}{text_len:pos | text_len < 256} (on: bool, line: int line, text: string text_len): [next:nat] int next =
  if on then _a11y_group(line, text) else line

(* The line for the first of first, second that holds, none when neither *)
fn _line_of2 {line:nat}{first_len,second_len:pos | first_len < 256; second_len < 256}
  (first: bool, second: bool, line: int line, first_text: string first_len, second_text: string second_len): [next:nat] int next =
  if first then _a11y_line(line, first_text) else _line_if(second, line, second_text)

fn _line_of3 {line:nat}{first_len,second_len,third_len:pos | first_len < 256; second_len < 256; third_len < 256}
  (first: bool, second: bool, third: bool, line: int line,
   first_text: string first_len, second_text: string second_len, third_text: string third_len): [next:nat] int next =
  if first then _a11y_line(line, first_text) else _line_of2(second, third, line, second_text, third_text)

(* The statements for flags, from line number line *)
fn _a11y_lines {line:nat} (flags: int, line: int line): [next:nat] int next = let
  (* a group with no statement is left out, and so is a "No information" line (a11y-display, quire#459) *)
  val readable = a11y_has(flags, SufficientText()) || (a11y_has(flags, TextualMode()) && ~a11y_has(flags, VisualMode()))
  val ways = a11y_has(flags, Transformable()) || readable || a11y_has(flags, VisualMode()) || a11y_has(flags, AlternativeText())
  val line = _group_if(ways, line, "Ways of reading")
  val line = _line_if(a11y_has(flags, Transformable()), line, "Appearance can be modified")
  val line = _line_of2(readable, a11y_has(flags, VisualMode()), line, "Readable in read aloud or dynamic braille",
    "Not fully readable in read aloud or dynamic braille")
  val line = _line_if(a11y_has(flags, AlternativeText()), line, "Has alternative text")
  val level = a11y_level(flags)
  val line = _group_if(~_is_level(level, NoLevel()), line, "Conformance")
  val line = _line_of3(_is_level(level, LevelAAA()), _is_level(level, LevelAA()), _is_level(level, LevelA()), line,
    "This publication exceeds accepted accessibility standards",
    "This publication meets accepted accessibility standards",
    "This publication meets minimum accessibility standards")
  val navigation = a11y_has(flags, TableOfContents()) || a11y_has(flags, TermIndex())
    || a11y_has(flags, StructuralNavigation()) || a11y_has(flags, PageNavigation())
  val line = _group_if(navigation, line, "Navigation")
  val line = _line_if(a11y_has(flags, TableOfContents()), line, "Table of contents")
  val line = _line_if(a11y_has(flags, TermIndex()), line, "Index")
  val line = _line_if(a11y_has(flags, StructuralNavigation()), line, "Headings")
  val line = _line_if(a11y_has(flags, PageNavigation()), line, "Go to page")
  val rich = a11y_has(flags, MathMarkup()) || a11y_has(flags, LongDescription())
    || a11y_has(flags, Transcript()) || a11y_has(flags, Captions())
  val line = _group_if(rich, line, "Rich content")
  val line = _line_if(a11y_has(flags, MathMarkup()), line, "Math as MathML")
  val line = _line_if(a11y_has(flags, LongDescription()), line, "Information-rich images are described by extended descriptions")
  val line = _line_if(a11y_has(flags, Transcript()), line, "Transcript(s) provided")
  val line = _line_if(a11y_has(flags, Captions()), line, "Videos have closed captions")
  val hazards = a11y_has(flags, NoHazards()) || a11y_has(flags, Flashing()) || a11y_has(flags, MotionSimulation())
    || a11y_has(flags, Sound()) || a11y_has(flags, NoFlashingHazard()) || a11y_has(flags, NoMotionHazard())
    || a11y_has(flags, NoSoundHazard()) || a11y_has(flags, HazardsUnknown())
  val line = _group_if(hazards, line, "Hazards")
  val line = _line_if(a11y_has(flags, NoHazards()), line, "No hazards")
  val line = _line_if(a11y_has(flags, Flashing()), line, "Flashing content")
  val line = _line_if(a11y_has(flags, MotionSimulation()), line, "Motion simulation")
  val line = _line_if(a11y_has(flags, Sound()), line, "Sounds")
  val line = _line_if(a11y_has(flags, NoFlashingHazard()), line, "No flashing hazards")
  val line = _line_if(a11y_has(flags, NoMotionHazard()), line, "No motion simulation hazards")
  val line = _line_if(a11y_has(flags, NoSoundHazard()), line, "No sound hazards")
in _line_if(a11y_has(flags, HazardsUnknown()), line, "The presence of hazards is unknown") end

(* source[at + j, at + count) into dest[j, count) *)
fun _summary_copy {source_loc,dest_loc:agz}{owner:addr}{source_size:nat}{at,count:nat | at + count <= source_size}
  {dest_size:pos | count <= dest_size}{j:nat | j <= count} .<count - j>.
  (source: !$A.arrx(byte, source_loc, source_size, owner), dest: !$A.arr(byte, dest_loc, dest_size), at: int at, count: int count, j: int j): void =
  if j >= count then ()
  else let
    val () = $A.set<byte>(dest, j, $A.get<byte>(source, at + j))
  in _summary_copy(source, dest, at, count, j + 1) end

(* The statements for a book with flags and a summary of summary_len bytes: a
   book that says nothing of its accessibility is told so once, not by a
   "No information" line under each heading (quire#386) *)
fn _a11y_body (flags: int, summary_len: int): [next:nat] int next =
  if flags = 0 then (if summary_len <= 0 then _a11y_line(0, "This book gives no accessibility information.") else 0)
  else _a11y_lines(flags, 0)

(* Fills Book info's accessibility section for book (id_high, id_low) *)
#pub fn lib_a11y_show (id_high: int, id_low: int): void

implement lib_a11y_show (id_high, id_low) = let
  val () = ui_clear("book-info-a11y-list")
  val key = lib_key(122, id_high, id_low)
  val @(key_frozen, key_bytes) = $A.freeze<byte>(key)
  val stored = $KV.kv_get(key_bytes, 15)
  val () = release_bytes(key_frozen, key_bytes)
in
  $P.finish<$KV.kv_lookup>(stored, llam(found) =>
    case+ kv_lookup_content(found) of
    | ~NoStoredContent() => let
        (* imported before this was read, or before its words (quire#1653) *)
        val _ = _a11y_line(0, "Import this book's file again to see its accessibility information.")
      in () end
    (* no summary: importing again is not what would mend it *)
    | ~ContentUnreadable() => ()
    | ~StoredContent(owner, buf, n) =>
      if n < 1 then piece_free(owner, buf)
      else let
        val @(frozen, record) = $A.freeze<byte>(buf)
        val @(flags, summary_at) = a11y_words_read(record, n)
        val () = $A.drop<byte>(frozen, record)
        val buf = $A.thaw<byte>(frozen)
        val summary_len = n - summary_at
        (* a book that says nothing of its accessibility is told so once,
           not by a "No information" line under each heading (quire#386) *)
        val line = _a11y_body(flags, summary_len)
        val () = (if summary_len > 0 then (if summary_len < 65536 then let
            val line = _a11y_group(line, "Accessibility summary")
            val summary = $A.alloc<byte>(summary_len)
            val () = _summary_copy(buf, summary, summary_at, summary_len, 0)
            val @(line_id, line_id_len) = nid_make("a11y-line", line)
            val () = ui_add_n("book-info-a11y-list", line_id, line_id_len, TDiv)
            val @(line_id, line_id_len) = nid_make("a11y-line", line)
          in ui_text_n_buf(line_id, line_id_len, summary, summary_len) end else ()) else ())
      in piece_free(owner, buf) end)
end

#pub fn lib_show_cover_in {id_len:pos | id_len < 256} (id: string id_len, id_high: int, id_low: int, cover: image_type): void

implement lib_show_cover_in (id, id_high, id_low, cover) = let
  val key = lib_key(99, id_high, id_low)
  val @(key_frozen, key_bytes) = $A.freeze<byte>(key)
  val stored = $KV.kv_get(key_bytes, 15)
  val () = release_bytes(key_frozen, key_bytes)
in
  $P.finish<$KV.kv_lookup>(stored, llam(found) =>
    case+ kv_lookup_content(found) of
    | ~NoStoredContent() => ()
    | ~ContentUnreadable() => ()
    | ~StoredContent(owner, buf, n) => let
        val mime = image_mime(cover)
        val mime_len = g1u2i(string1_length(mime))
        val mime_text = $A.alloc<byte>(mime_len)
        val () = $A.write_text(mime_text, 0, $A.text_lit(mime), mime_len)
        val @(mime_frozen, mime_bytes) = $A.freeze<byte>(mime_text)
        val id_len = g1u2i(string1_length(id))
        val id_text = $A.alloc<byte>(id_len)
        val () = $A.write_text(id_text, 0, $A.text_lit(id), id_len)
        val @(id_frozen, id_bytes) = $A.freeze<byte>(id_text)
        val @(data_frozen, data_bytes) = $A.freeze<byte>(buf)
        val () = $BDOM.set_image_src(id_bytes, id_len, data_bytes, n, mime_bytes, mime_len)
        val () = $A.drop<byte>(data_frozen, data_bytes)
        val () = piece_free(owner, $A.thaw<byte>(data_frozen))
        val () = release_bytes(id_frozen, id_bytes)
      in release_bytes(mime_frozen, mime_bytes) end)
end

(* The series line of card index: the series' name, and " · N" *)
fn _card_series {base_len:pos | base_len <= 16}{index:nat}{l:agz}{size:pos}{series_len:pos | series_len < size; series_len < 256}
  (base: string base_len, index: int index, series: !$A.arr(byte, l, size), series_len: int series_len, series_index: Int): void = let
  val @(info_id, info_id_len) = nid_make2(base, index, "-info")
  val @(series_id, series_id_len) = nid_make2(base, index, "-series")
  val () = ui_add_nn(info_id, info_id_len, series_id, series_id_len, TDiv)
  val @(series_id, series_id_len) = nid_make2(base, index, "-series")
  val () = ui_attr_n(series_id, series_id_len, AClass, "bser")
  val text = $A.alloc<byte>(series_len + 20)
  val () = _copy(series, series_len, text, 0, 0)
  val text_len = _series_num(text, series_len, series_index)
  val @(series_id, series_id_len) = nid_make2(base, index, "-series")
in ui_text_n_buf(series_id, series_id_len, text, text_len) end

(* Where a book stands in being read, one rule for the card's word and
   the filter's chip (quire#376: the card said New and Done where the
   chips said Unread and Finished): never opened, opened and not
   finished, or finished *)
#pub datatype reading_state = StateUnread | StateReading | StateFinished

#pub fn lib_reading_state (nums: bnums): reading_state

implement lib_reading_state (nums) =
  if nums.done > 0 then StateFinished()
  else if nums.opened <= 0 then StateUnread()
  else StateReading()

fn _reading_state_of (nums: bnums): reading_state = lib_reading_state(nums)

(* Element id (id_len bytes) shows its text in the direction of this number *)
fn _direction_set {id_loc:agz}{id_len:pos | id_len < 256} (id: $A.arr(byte, id_loc, id_len), id_len: int id_len, number: int): void =
  case+ text_direction_read(WrittenNumber(number)) of
  | ~NotKnown(_) => $A.free<byte>(id)
  | ~Chosen(number) =>
    (case+ text_direction_of_number(number) of
     | DirUnset() => $A.free<byte>(id)
     | DirLtr() => ui_attr_n(id, id_len, ADir, "ltr")
     | DirRtl() => ui_attr_n(id, id_len, ADir, "rtl")
     | DirAuto() => ui_attr_n(id, id_len, ADir, "auto"))

(* Card index for book: cover, title, author, progress; its elements'
   ids are base<index> (the card), base<index>-cover and so on, in row
   row_prefix<index> under parent, with its More button
   (more_prefix<index>) when more *)
fn _card {index:nat}{base_len,row_len,more_len,parent_len:pos | base_len <= 16; row_len <= 16; more_len <= 16; parent_len < 256}
  (book: !book, index: int index, generation: int, base: string base_len, row_prefix: string row_len, more_prefix: string more_len,
   parent: string parent_len, more: bool): void = let
  val+ Book(title, title_len, author, author_len, series, series_len, nums) = book
  (* the row: the card, which opens the book, then its More button,
     which opens the book menu; the row is named by the book's title *)
  val @(row_id, row_id_len) = nid_make(row_prefix, index)
  val () = ui_add_n(parent, row_id, row_id_len, TDiv)
  val @(row_id, row_id_len) = nid_make(row_prefix, index)
  val () = ui_attr_n(row_id, row_id_len, AClass, "cardrow")
  val @(parent_id, parent_id_len) = nid_make(row_prefix, index)
  val @(card_id, card_id_len) = nid_make(base, index)
  val () = ui_btn_nn(parent_id, parent_id_len, card_id, card_id_len, "card")
  val () = (if more then let
      val @(parent_id, parent_id_len) = nid_make(row_prefix, index)
      val @(more_id, more_id_len) = nid_make(more_prefix, index)
    in ui_icon_btn_nn(parent_id, parent_id_len, more_id, more_id_len, "cmore", IcMore, "Book menu") end else ())
  val @(row_id, row_id_len) = nid_make(row_prefix, index)
  val @(title_id, title_id_len) = nid_make2(base, index, "-title")
  val () = ui_labelled_nn(row_id, row_id_len, NGroup, title_id, title_id_len)
  (* cover: decorative, the title is beside it *)
  val @(parent_id, parent_id_len) = nid_make(base, index)
  val @(cover_id, cover_id_len) = nid_make2(base, index, "-cover")
  val () = ui_img_nn(parent_id, parent_id_len, cover_id, cover_id_len, (if is_image(nums.cover) then "cov" else "cov cov0"): [class_len:pos | class_len < 256] string class_len)
  val () = (if is_image(nums.cover) then _show_cover(base, index, nums.id_high, nums.id_low, nums.cover, generation) else ())
  (* title, author *)
  val @(parent_id, parent_id_len) = nid_make(base, index)
  val @(info_id, info_id_len) = nid_make2(base, index, "-info")
  val () = ui_add_nn(parent_id, parent_id_len, info_id, info_id_len, TDiv)
  val @(info_id, info_id_len) = nid_make2(base, index, "-info")
  val () = ui_attr_n(info_id, info_id_len, AClass, "cinfo")
  val @(parent_id, parent_id_len) = nid_make2(base, index, "-info")
  val @(title_id, title_id_len) = nid_make2(base, index, "-title")
  val () = ui_add_nn(parent_id, parent_id_len, title_id, title_id_len, TDiv)
  val @(title_id, title_id_len) = nid_make2(base, index, "-title")
  val () = ui_attr_n(title_id, title_id_len, AClass, "bt")
  val @(title_id, title_id_len) = nid_make2(base, index, "-title")
  val () = _direction_set(title_id, title_id_len, _title_direction(nums.text_directions))
  val title_text = $A.alloc<byte>(title_len)
  val () = _copy(title, title_len, title_text, 0, 0)
  val @(title_id, title_id_len) = nid_make2(base, index, "-title")
  val () = ui_text_n_buf(title_id, title_id_len, title_text, title_len)
  val @(parent_id, parent_id_len) = nid_make2(base, index, "-info")
  val @(author_id, author_id_len) = nid_make2(base, index, "-author")
  val () = ui_add_nn(parent_id, parent_id_len, author_id, author_id_len, TDiv)
  val @(author_id, author_id_len) = nid_make2(base, index, "-author")
  val () = ui_attr_n(author_id, author_id_len, AClass, "ba")
  val @(author_id, author_id_len) = nid_make2(base, index, "-author")
  val () = _direction_set(author_id, author_id_len, nums.text_directions / 4)
  val author_text = $A.alloc<byte>(author_len)
  val () = _copy(author, author_len, author_text, 0, 0)
  val @(author_id, author_id_len) = nid_make2(base, index, "-author")
  val () = ui_text_n_buf(author_id, author_id_len, author_text, author_len)
  (* its series, and its number in it: "Foundation · 2" *)
  val () = (if series_len > 0 then _card_series(base, index, series, series_len, nums.series_position) else ())
  (* progress *)
  val @(parent_id, parent_id_len) = nid_make2(base, index, "-info")
  val @(progress_id, progress_id_len) = nid_make2(base, index, "-progress")
  val () = ui_add_nn(parent_id, parent_id_len, progress_id, progress_id_len, TDiv)
  val @(progress_id, progress_id_len) = nid_make2(base, index, "-progress")
  val () = ui_attr_n(progress_id, progress_id_len, AClass, "prog")
  val percent = _progress(nums)
in
  case+ _reading_state_of(nums) of
  | StateFinished() => let
    val @(progress_id, progress_id_len) = nid_make2(base, index, "-progress")
  in ui_text_n(progress_id, progress_id_len, "Finished") end
  | StateUnread() => let
    val @(progress_id, progress_id_len) = nid_make2(base, index, "-progress")
  in ui_text_n(progress_id, progress_id_len, "Unread") end
  | StateReading() => let
    val @(parent_id, parent_id_len) = nid_make2(base, index, "-progress")
    val @(bar_id, bar_id_len) = nid_make2(base, index, "-bar")
    val () = ui_add_nn(parent_id, parent_id_len, bar_id, bar_id_len, TDiv)
    val @(bar_id, bar_id_len) = nid_make2(base, index, "-bar")
    val () = ui_attr_n(bar_id, bar_id_len, AClass, "pbar")
    val @(parent_id, parent_id_len) = nid_make2(base, index, "-bar")
    val @(fill_id, fill_id_len) = nid_make2(base, index, "-fill")
    val () = ui_add_nn(parent_id, parent_id_len, fill_id, fill_id_len, TDiv)
    val @(fill_id, fill_id_len) = nid_make2(base, index, "-fill")
    val () = ui_attr_n(fill_id, fill_id_len, AClass, "pfill")
    val @(fill_id, fill_id_len) = nid_make2(base, index, "-fill")
    val () = ui_place_n(fill_id, fill_id_len, PWidth, percent * 10)
    val @(parent_id, parent_id_len) = nid_make2(base, index, "-progress")
    val @(percent_id, percent_id_len) = nid_make2(base, index, "-percent")
    val () = ui_add_nn(parent_id, parent_id_len, percent_id, percent_id_len, TSpan)
    val percent_text = $A.alloc<byte>(16)
    val percent_len = _percent(percent_text, percent)
    val @(percent_id, percent_id_len) = nid_make2(base, index, "-percent")
  in ui_text_n_buf(percent_id, percent_id_len, percent_text, percent_len) end
end

val _grid = ref<layout>(ListLayout())
val _filter = ref<book_filter>(AllBooks())

(* Whether a book with numbers nums passes the filter *)
fn _passes (shelf: shelf, nums: bnums): bool =
  if same_shelf(shelf, OnShelf()) then
    (case+ !_filter of
    | Unread() => (case+ _reading_state_of(nums) of StateUnread() => true | StateReading() => false | StateFinished() => false)
    | BeingRead() => (case+ _reading_state_of(nums) of StateUnread() => false | StateReading() => true | StateFinished() => false)
    | Finished() => (case+ _reading_state_of(nums) of StateUnread() => false | StateReading() => false | StateFinished() => true)
    | AllBooks() => true)
  else true

(* The cards of the books shown, but for the book to continue (index
   continued, or -1), which its own card shows above *)
fun _cards {count:nat}{i:nat} .<count>. (books: !books(count), i: int i, continued: int, shelf: shelf, query: !query, generation: int, shown: int): int =
  case+ books of
  | books_nil() => shown
  | books_cons(book, rest) => let
      val+ Book(_, _, _, _, _, _, nums) = book
      val visible = (if i = continued then false else if same_shelf(nums.shelf, shelf) then (if _passes(shelf, nums) then (if _in_shown(nums) then _matches(book, query) else false) else false) else false): bool
      val () = (if visible then _card(book, i, generation, "book", "book-row", "book-more", "book-list", true) else ())
    in _cards(rest, i + 1, continued, shelf, query, generation, (if visible then shown + 1 else shown)) end

(* The book to continue: the one on the shelf opened last and not
   finished: its index, or -1 (best is the one so far, opened at
   latest_opened) *)
fun _latest {count:nat}{i:nat} .<count>. (books: !books(count), i: int i, best: int, latest_opened: Int): int =
  case+ books of
  | books_nil() => best
  | books_cons(book, rest) => let
      val+ Book(_, _, _, _, _, _, nums) = book
      val better = (if same_shelf(nums.shelf, OnShelf()) then (if nums.done <= 0 then (if nums.opened > 0 then nums.opened > latest_opened else false) else false) else false): bool
    in if better then _latest(rest, i + 1, i, nums.opened) else _latest(rest, i + 1, best, latest_opened) end

(* Card want of books, into the Continue reading section, with the
   same More button as the list's cards (the list leaves it out) *)
fun _continue_card {count:nat}{i:nat} .<count>. (books: !books(count), i: int i, want: int, generation: int): void =
  case+ books of
  | books_nil() => ()
  | books_cons(book, rest) =>
    if i = want then _card(book, i, generation, "continue", "continue-row", "continue-more", "continue-list", true)
    else _continue_card(rest, i + 1, want, generation)

(* The view's controls, pressed as the view is *)
fn _pressed {id_len:pos | id_len < 256} (id: string id_len, pressed: bool): void =
  if pressed then ui_attr(id, APressed, "true") else ui_attr(id, APressed, "false")

(* A menu choice, checked as it is the current one *)
fn _checked {id_len:pos | id_len < 256} (id: string id_len, checked: bool): void =
  if checked then ui_attr(id, AChecked, "true") else ui_attr(id, AChecked, "false")

fn _view_show (): void = let
  val is_grid = (case+ !_grid of GridLayout() => true | ListLayout() => false): bool
  val filter = !_filter
  val () = (if is_grid then ui_attr("book-list", AClass, "list grid") else ui_attr("book-list", AClass, "list"))
  val () = _checked("view-grid", is_grid)
  val () = _checked("view-list", ~is_grid)
  val order = !_sort_order
  val () = _checked("sort-last-opened", (case+ order of LastOpened() => true | _ => false))
  val () = _checked("sort-title", (case+ order of ByTitle() => true | _ => false))
  val () = _checked("sort-author", (case+ order of ByAuthor() => true | _ => false))
  val () = _checked("sort-date-added", (case+ order of DateAdded() => true | _ => false))
  val () = _checked("sort-series", (case+ order of BySeries() => true | _ => false))
  val () = _pressed("filter-books-all", (case+ filter of AllBooks() => true | _ => false))
  val () = _pressed("filter-unread", (case+ filter of Unread() => true | _ => false))
  val () = _pressed("filter-reading", (case+ filter of BeingRead() => true | _ => false))
in _pressed("filter-finished", (case+ filter of Finished() => true | _ => false)) end

(* The layout a number of the view stands for (library_view_state) *)
#pub fn layout_of_code (code: int): layout
implement layout_of_code (code) = if code = 1 then GridLayout() else ListLayout()

(* The filter a number of the view stands for (library_view_state) *)
#pub fn filter_of_code (code: int): book_filter
implement filter_of_code (code) = let
  val code = g1ofg0(code)
in if code < 0 then AllBooks() else if code < 4 then book_filter_of_number(code) else AllBooks() end

(* The library's view as a number (library_view_state), given to the
   settings, which keep it by its names *)
#pub fn lib_state_get (): int
implement lib_state_get () = library_view_state(!_sort_order, !_grid, !_filter)

(* The sort order a kept state holds *)
#pub fn lib_state_sort (state: int): sort_order
implement lib_state_sort (state) =
  if state >= 0 then (if state < 64 then sort_of_code($AR.band_int_int(state, 7)) else LastOpened()) else LastOpened()

(* Sets the view from a kept state (sorts, but does not render) *)
#pub fn lib_state_set (state: int): void
implement lib_state_set (state) = let
  val state = (if state >= 0 then (if state < 64 then state else 0) else 0): int
  val () = !_grid := layout_of_code($AR.band_int_int(state / 8, 1))
  val () = !_filter := filter_of_code($AR.band_int_int(state / 16, 3))
  val () = _view_show()
in lib_sort(sort_of_code($AR.band_int_int(state, 7))) end

(* Sets the layout and the filter (does not render) *)
#pub fn lib_view_set (grid: layout, filter: book_filter): void
implement lib_view_set (grid, filter) = let
  val () = !_grid := grid
  val () = !_filter := filter
in _view_show() end

#pub fn lib_grid_set (grid: layout): void
implement lib_grid_set (grid) = let
  val () = !_grid := grid
  val () = _view_show()
in lib_render() end

#pub fn lib_filter_set (filter: book_filter): void
implement lib_filter_set (filter) = let
  val () = !_filter := filter
  val () = _view_show()
in lib_render() end

#pub fn lib_grid_get (): layout
implement lib_grid_get () = !_grid
#pub fn lib_filter_get (): book_filter
implement lib_filter_get () = !_filter

(* ============================================================
   The hint to add Quire to the Home Screen
   ============================================================ *)

(* On iOS Safari there is no install prompt, and what a page keeps is
   cleared after 7 days without a visit, but not for an app on the Home
   Screen. The hint is offered there (bridge's is_ios_browser: iOS
   Safari, not the Home Screen) once the library has a book, until it is
   dismissed; dismissed until the last run's answer is read, so it never
   shows twice *)
val _install_hint_dismissed = ref<bool>(true)

fn _install_hint_key (): [l:agz] $A.arr(byte, l, 12) = let
  val key = $A.alloc<byte>(12)
  val () = $A.write_text(key, 0, $A.text_lit("install-hint"), 12)
in key end

fn _install_hint_show (): void =
  if !_install_hint_dismissed then ui_attr("install-hint", AClass, "ihint")
  else if ~($BAPP.is_ios_browser()) then ui_attr("install-hint", AClass, "ihint")
  else if lib_count() > 0 then ui_attr("install-hint", AClass, "ihint on")
  else ui_attr("install-hint", AClass, "ihint")

(* Reads whether the hint was dismissed in an earlier run *)
#pub fn lib_install_hint_load (): void
implement lib_install_hint_load () = let
  val @(key_frozen, key_bytes) = $A.freeze<byte>(_install_hint_key())
  val stored = $KV.kv_get(key_bytes, 12)
  val () = release_bytes(key_frozen, key_bytes)
in
  $P.finish<$KV.kv_lookup>(stored, llam(found) => let
    val () = (case+ kv_lookup_bytes(found) of
      | ~NothingStored() => !_install_hint_dismissed := false
      (* taken as dismissed: a hint each session would nag *)
      | ~StoredUnreadable() => !_install_hint_dismissed := true
      | ~StoredBytes(blob, _) => $A.free<byte>(blob))
  in _install_hint_show() end)
end

(* The hint dismissed, for good *)
#pub fn lib_install_hint_dismiss (): void
implement lib_install_hint_dismiss () = let
  val () = !_install_hint_dismissed := true
  val value = $A.alloc<byte>(1)
  val () = $A.write_byte(value, 0, 1)
  val @(value_frozen, value_bytes) = $A.freeze<byte>(value)
  val @(key_frozen, key_bytes) = $A.freeze<byte>(_install_hint_key())
  (* ignored: a dismissal not stored only shows the hint once more *)
  val () = $P.finish<$KV.kv_stored>($KV.kv_put(key_bytes, 12, value_bytes, 1), llam(stored) => kv_stored_free(stored))
  val () = release_bytes(key_frozen, key_bytes)
  val () = release_bytes(value_frozen, value_bytes)
in _install_hint_show() end

(* Why a view shows no book (#375): only a library that has never had a
   book offers to import one or get some; every other reason is said and
   offers nothing, since an import would not change it *)
#pub datatype emptiness =
  | NoBooksYet | NoMatch | NoCollection | NoUnread | NoneReading | NoneFinished
  | NothingHidden | NothingArchived | TrashEmpty

(* The reason a view of shelf is empty, given whether a search is on, a
   collection chosen and the filter; a shelf other than the library has
   no search, collection or filter *)
fn _emptiness_of (has_query: bool, in_collection: bool, filter: book_filter, shelf: shelf): emptiness =
  case+ shelf of
  | Hidden() => NothingHidden()
  | Archived() => NothingArchived()
  | Trash() => TrashEmpty()
  | OnShelf() =>
    if has_query then NoMatch()
    else if in_collection then NoCollection()
    else (case+ filter of
      | Unread() => NoUnread()
      | BeingRead() => NoneReading()
      | Finished() => NoneFinished()
      | AllBooks() => NoBooksYet())

(* What the screen says for an empty view *)
fn _emptiness_text (reason: emptiness): void =
  case+ reason of
  | NoBooksYet() => ui_text("library-empty", "No books yet. Import an EPUB file to start reading, or get free books from a catalogue.")
  | NoMatch() => ui_text("library-empty", "No books match")
  | NoCollection() => ui_text("library-empty", "No books in this collection")
  | NoUnread() => ui_text("library-empty", "No unread books")
  | NoneReading() => ui_text("library-empty", "No books being read")
  | NoneFinished() => ui_text("library-empty", "No finished books")
  | NothingHidden() => ui_text("library-empty", "No hidden books")
  | NothingArchived() => ui_text("library-empty", "No archived books")
  | TrashEmpty() => ui_text("library-empty", "The Trash is empty")

(* Whether the reason offers the call to action: the empty library alone *)
fn _emptiness_offers (reason: emptiness): bool =
  case+ reason of
  | NoBooksYet() => true
  | NoMatch() => false
  | NoCollection() => false
  | NoUnread() => false
  | NoneReading() => false
  | NoneFinished() => false
  | NothingHidden() => false
  | NothingArchived() => false
  | TrashEmpty() => false

(* " · 4.0 MB" at buffer[at, ...): the middle dot between spaces, then
   the size of bytes *)
fn _trash_size {l:agz}{at:nat | at <= 300} (buffer: !$A.arr(byte, l, 400), at: int at, bytes: Int): [place:nat | place <= 300] int place = let
  val dotted = _place(_put(buffer, at, " ", 1))
  val () = $A.set<byte>(buffer, dotted, $A.int2byte(194))
  val () = $A.set<byte>(buffer, dotted + 1, $A.int2byte(183))
  val spaced = _place(_put(buffer, dotted + 2, " ", 1))
  val size = $A.alloc<byte>(32)
  val size_len = size_text(size, bytes)
  val ended = bytes_put(size, size_len, buffer, spaced)
  val () = $A.free<byte>(size)
in _place(ended) end

(* "2 books · 4.0 MB. Kept until you empty the Trash." *)
fn _trash_summary {l:agz} (buffer: !$A.arr(byte, l, 400), books: Int, dictionaries: Int, bytes: Int): [ended:nat | ended <= 400] int ended = let
  val after = _place(_things_phrase(buffer, 400, 0, books, dictionaries))
  val after = (if books > 0 then _trash_size(buffer, after, bytes) else after): [place:nat | place <= 300] int place
in _put(buffer, after, ". Kept until you empty the Trash.", 33) end

(* The Trash's heading (quire#385): what it holds, how much room it
   takes, that it is kept until emptied, and Empty beside it, shown on
   the Trash's screen while it holds anything. Empty is made here, from
   a harm that cannot be built for an empty Trash *)
fn _trash_head (): void =
  if same_shelf(!_shelf, Trash()) then let
    val books = _trashed_sum(0, lib_count(), TrashBooks(), 0)
    val listed = g1ofg0(dict_trash_count())
    val dictionaries = (if listed > 0 then listed else 0)
    val [things:int] held = g1ofg0($AR.add_int_int(books, dictionaries))
  in
    if held > 0 then let
      val buffer = $A.alloc<byte>(400)
      val ended = _trash_summary(buffer, books, dictionaries, _trashed_sum(0, lib_count(), TrashBytes(), 0))
      val () = ui_text_buf("trash-summary", buffer, ended)
      val () = ui_clear("trash-head-actions")
      (* Restore all books first, as Restore is first in a Trashed book's
         menu, and plain: nothing is lost (quire#494) *)
      val () = (if books > 0 then ui_text_btn("trash-head-actions", "trash-restore-all", "btn", "Restore all books") else ())
      val () = ui_harm_button("trash-head-actions", (HEmptyTrash(): harm(things)))
    in ui_show("trash-head", true) end
    else ui_show("trash-head", false)
  end
  else ui_show("trash-head", false)

(* The Trash's heading shown again: what changes the dictionaries in the
   Trash (dictionary.bats cannot say so itself: library.bats stands above
   it) is followed by this, and the heading counts them as dict_trash_count
   says *)
#pub fn lib_trash_head_show (): void

implement lib_trash_head_show () = _trash_head()

(* The bar's tools (search, sort and view, the filters) and the import
   control that fits: with no book to search, sort or filter, the bar
   keeps only its name and menu, and Import is in the message below
   (quire#375). Not shown on a shelf's screen, whose bar is its own *)
fn _tools_show (tools: bool, offers: bool): void = let
  val () = ui_show("library-search-box", tools)
  val () = ui_show("sort-menu-button", tools)
  val () = ui_show("filter-books", tools)
  val () = ui_show("import-button", ~offers)
in ui_show("library-empty-actions", offers) end

(* Renders the library view: the cards of the shelf shown whose title
   or author matches the query, in the sort order *)
#pub fn lib_render (): void

implement lib_render () = let
  val () = !_render_gen := !_render_gen + 1
  val generation = !_render_gen
  val () = ui_clear("book-list")
  val () = ui_clear("continue-list")
  val () = _view_show()
  val shelf = !_shelf
  val query = query_take()
  val has_query = (case+ query of QuerySome(_, _) => true | QueryNone() => false): bool
  val library = lib_take()
  val+ @LibCell(books, _) = library
  (* the book to continue, above the rest: on the shelf, unsearched, in
     no one collection, and unless only unread or finished books are
     shown. It is shown once: its card there, not again in the list
     (quire#273), whatever the sort *)
  val shows_reading = (case+ !_filter of AllBooks() => true | BeingRead() => true | _ => false): bool
  val want = (if same_shelf(shelf, OnShelf()) then (if ~has_query then (if !_coll_shown < 0 then (if shows_reading then _latest(books, 0, ~1, 0) else ~1) else ~1) else ~1) else ~1): int
  val () = (if want >= 0 then _continue_card(books, 0, want, generation) else ())
  val listed = _cards(books, 0, want, shelf, query, generation, 0)
  val shown = (if want >= 0 then listed + 1 else listed): int
  prval () = fold@(library)
  val () = lib_put(library)
  val () = ui_show("continue-reading", want >= 0)
  val () = query_put(query)
  val view = _view_of(shown)
  (* a Trash with only dictionaries in it is not said to be empty: they are listed *)
  val only_dictionaries = same_shelf(shelf, Trash()) && dict_trash_count() > 0
  val () = ui_show("library-empty", (case+ view of
    | ViewBooks() => false
    | ViewUnreadable(_) => true
    | ViewEmpty() => ~only_dictionaries))
  val () = _trash_head()
  val () = _coll_row()
  val () = _install_hint_show()
  val on_shelf = same_shelf(shelf, OnShelf())
in
  case+ view of
  | ~ViewBooks() => let
    val () = _tools_show(on_shelf, false)
  in _readable_shown() end
  | ~ViewUnreadable(kind) => let
    val () = _tools_show(on_shelf, false)
  in _unreadable_shown(kind) end
  | ~ViewEmpty() => let
  val () = _readable_shown()
  val reason = _emptiness_of(has_query, !_coll_shown >= 0, !_filter, shelf)
  val offers = _emptiness_offers(reason)
  val () = _tools_show((if offers then false else on_shelf), offers)
in _emptiness_text(reason) end
end

(* fixture: shows-shelf-the-library-or-the *)
(* Shows shelf: the library, or the screen of the shelf (Hidden,
   Archived, Trash; quire#404), whose bar is its back button and its
   name in place of the library's. A shelf's screen has no collection
   chosen (does not render) *)
#pub fn lib_shelf_set (shelf: shelf): void

implement lib_shelf_set (shelf) = let
  val () = !_shelf := shelf
  val on_shelf = same_shelf(shelf, OnShelf())
  val () = ui_show("library-bar", on_shelf)
  val () = (if on_shelf then () else !_coll_shown := ~1)
in
  case+ shelf of
  | Hidden() => ui_text("shelf-title", "Hidden")
  | Archived() => ui_text("shelf-title", "Archived")
  | Trash() => ui_text("shelf-title", "Trash")
  | OnShelf() => ()
end

(* ============================================================
   Dates and sizes, as text
   ============================================================ *)

(* value as two digits at buf[start, start + 2) (value from 0 to 99) *)
fn _two_digits {l:agz}{n:pos}{start:nat | start + 2 <= n}{value:nat | value < 100} (buf: !$A.arr(byte, l, n), start: int start, value: int value): void = let
  val () = $A.set<byte>(buf, start, $A.int2byte(48 + value / 10))
in $A.set<byte>(buf, start + 1, $A.int2byte(48 + value - (value / 10) * 10)) end

(* The day minutes (minutes since the epoch, UTC) falls on, as
   YYYY-MM-DD in buf (its length); a civil date by Howard Hinnant's
   days_from_civil inverse (its z, doe, yoe, doy and mp are shifted_days,
   day_of_era, year_of_era, day_of_year and month_from_march here) *)
#pub fn date_text {l:agz} (buf: !$A.arr(byte, l, 32), minutes: Int): [text_len:nat | text_len <= 32] int text_len

(* The civil date of a count of minutes, in a function of its own: the solver
   that does infinite-precision arithmetic (GMP) grew past 6 GB on these divisions
   when they shared a body with the text writing (quire#594) *)
fn _civil_date (minutes: Int): [month:nat | month < 100][day:nat | day < 100] @(Int, int month, int day) = let
  val days = (if minutes > 0 then minutes / 1440 else 0): [days:nat] int days
  (* days up to year 9999, past which no clock this app runs on goes *)
  val days = (if days > 2932896 then 2932896 else days): [days:nat | days <= 2932896] int days
  val shifted_days = days + 719468
  val era = shifted_days / 146097
  val day_of_era = shifted_days - era * 146097
  val year_of_era = (day_of_era - day_of_era / 1460 + day_of_era / 36524 - day_of_era / 146096) / 365
  val year = year_of_era + era * 400
  val day_of_year = day_of_era - (365 * year_of_era + year_of_era / 4 - year_of_era / 100)
  val month_from_march = (5 * day_of_year + 2) / 153
  val day = day_of_year - (153 * month_from_march + 2) / 5 + 1
  val month = (if month_from_march < 10 then month_from_march + 3 else month_from_march - 9): Int
  val year = (if month <= 2 then year + 1 else year): Int
  val month = (if month >= 1 then (if month <= 12 then month else 12) else 1): [month:nat | month < 100] int month
  val day = (if day >= 1 then (if day <= 31 then day else 31) else 1): [day:nat | day < 100] int day
in @(year, month, day) end

implement date_text (buf, minutes) = let
  val @(year, month, day) = _civil_date(minutes)
  val year_end = $S.int_to_str(buf, 0, 32, year)
  val () = $A.set<byte>(buf, year_end, $A.int2byte(45))
  val () = _two_digits(buf, year_end + 1, month)
  val () = $A.set<byte>(buf, year_end + 3, $A.int2byte(45))
  val () = _two_digits(buf, year_end + 4, day)
in year_end + 6 end

(* The year day (days since 1970-01-01) falls in, by the same inverse
   of days_from_civil *)
#pub fn year_of_day (day: Int): Int

implement year_of_day (day) = let
  val days = (if day > 0 then (if day > 2932896 then 2932896 else day) else 0): [days:nat | days <= 2932896] int days
  val shifted_days = days + 719468
  val era = shifted_days / 146097
  val day_of_era = shifted_days - era * 146097
  val year_of_era = (day_of_era - day_of_era / 1460 + day_of_era / 36524 - day_of_era / 146096) / 365
  val day_of_year = day_of_era - (365 * year_of_era + year_of_era / 4 - year_of_era / 100)
  val month_from_march = (5 * day_of_year + 2) / 153
in if month_from_march >= 10 then year_of_era + era * 400 + 1 else year_of_era + era * 400 end

(* How many books were finished in year, their days local by offset
   minutes east of UTC *)
fun _finished_in {count:nat} .<count>. (books: !books(count), year: Int, offset: Int, finished: int): int =
  case+ books of
  | books_nil() => finished
  | books_cons(book, rest) => let
      val+ Book(_, _, _, _, _, _, nums) = book
      val in_year = (if nums.finished_at > 0 then year_of_day((nums.finished_at + offset) / 1440) = year else false): bool
    in _finished_in(rest, year, offset, (if in_year then finished + 1 else finished)) end

#pub fn lib_finished_in (year: Int, offset: Int): int

implement lib_finished_in (year, offset) = let
  val library = lib_take()
  val+ @LibCell(books, _) = library
  val finished = _finished_in(books, year, offset, 0)
  prval () = fold@(library)
  val () = lib_put(library)
in finished end

(* bytes as "N KB" or "N.N MB" in buf (its length) *)
#pub fn size_text {l:agz} (buf: !$A.arr(byte, l, 32), bytes: Int): [text_len:nat | text_len <= 32] int text_len

implement size_text (buf, bytes) =
  if bytes < 1048576 then let
    val kilobytes = (if bytes > 0 then (bytes + 1023) / 1024 else 0): Int
    val digits_end = $S.int_to_str(buf, 0, 32, kilobytes)
    val () = $A.set<byte>(buf, digits_end, $A.int2byte(32))
    val () = $A.set<byte>(buf, digits_end + 1, $A.int2byte(75))
    val () = $A.set<byte>(buf, digits_end + 2, $A.int2byte(66))
  in digits_end + 3 end
  else let
    val tenths = bytes / 104858
    val digits_end = $S.int_to_str(buf, 0, 32, tenths / 10)
    val () = $A.set<byte>(buf, digits_end, $A.int2byte(46))
    val tenth = tenths - (tenths / 10) * 10
    val tenth = (if tenth >= 0 then (if tenth <= 9 then tenth else 9) else 0): [tenth:nat | tenth <= 9] int tenth
    val () = $A.set<byte>(buf, digits_end + 1, $A.int2byte(48 + tenth))
    val () = $A.set<byte>(buf, digits_end + 2, $A.int2byte(32))
    val () = $A.set<byte>(buf, digits_end + 3, $A.int2byte(77))
    val () = $A.set<byte>(buf, digits_end + 4, $A.int2byte(66))
  in digits_end + 5 end

(* ============================================================
   The bookshelf (keyword: bookshelf): the want-to-read mark, and the
   spines of the books read and wanted
   ============================================================ *)

(* Whether the book at index is marked want to read *)
#pub fn lib_want_has {index:int} (index: int index): bool

implement lib_want_has (index) =
  case+ lib_nums(index) of
  | ~$R.none() => false
  | ~$R.some(nums) => nums.want_to_read > 0

(* Marks the book at index want to read, or takes the mark off when it has it, dated so that sync's latest change wins *)
#pub fn lib_want_toggle {index:int} (index: int index): void

implement lib_want_toggle (index) = let
  val () = (case+ lib_nums(index) of ~$R.none() => () | ~$R.some(nums) => lib_nums_set(index, @{
    key = nums.key, id_high = nums.id_high, id_low = nums.id_low, shelf = nums.shelf, added = nums.added, opened = nums.opened,
    chapter = nums.chapter, chapters = nums.chapters, page = nums.page, pages = nums.pages, anchor = nums.anchor,
    file_size = nums.file_size, cover = nums.cover, done = nums.done, series_position = nums.series_position,
    collections = nums.collections, minutes_read = nums.minutes_read, pages_read = nums.pages_read, finished_at = nums.finished_at,
    shelf_modified = nums.shelf_modified, collections_modified = nums.collections_modified, finished_modified = nums.finished_modified,
    minutes_elsewhere = nums.minutes_elsewhere, pages_elsewhere = nums.pages_elsewhere,
    place_modified = nums.place_modified, place_declined = nums.place_declined, progress_weighted = nums.progress_weighted,
    text_directions = nums.text_directions, want_to_read = (if nums.want_to_read > 0 then 0 else 1), want_modified = stamp_now() }))
in lib_save() end

(* Which shelf of the bookshelf a book stands on: read (finished), wanted (marked and not finished), or neither; a book in
   the Trash or archived is on none *)
datatype shelved = ShelvedRead | ShelvedWanted | NotShelved

fn _shelved_of (nums: bnums): shelved =
  case+ nums.shelf of
  | Trash() => NotShelved()
  | Archived() => NotShelved()
  | _ => (case+ lib_reading_state(nums) of
    | StateFinished() => ShelvedRead()
    | _ => if nums.want_to_read > 0 then ShelvedWanted() else NotShelved())

(* The spine of book, numbered index, in the list of its shelf (read when read): its colour one of four by its id, its
   title and author written up its back *)
fn _spine_put {index:nat}{title_loc,author_loc:agz}{title_len,author_len:pos | title_len < 256; author_len < 256}
  (title: !$A.arr(byte, title_loc, title_len), title_len: int title_len, author: !$A.arr(byte, author_loc, author_len),
   author_len: int author_len, nums: bnums, index: int index, read: bool): void = let
  val @(spine_id, spine_id_len) = nid_make("shelf-spine", index)
  val colour = $AR.band_int_int(nums.id_low, 3)
  val () = (if read then
      (if colour = 0 then ui_item_n("bookshelf-read", spine_id, spine_id_len, "spine spine0")
       else if colour = 1 then ui_item_n("bookshelf-read", spine_id, spine_id_len, "spine spine1")
       else if colour = 2 then ui_item_n("bookshelf-read", spine_id, spine_id_len, "spine spine2")
       else ui_item_n("bookshelf-read", spine_id, spine_id_len, "spine spine3"))
    else
      (if colour = 0 then ui_item_n("bookshelf-want", spine_id, spine_id_len, "spine spine0")
       else if colour = 1 then ui_item_n("bookshelf-want", spine_id, spine_id_len, "spine spine1")
       else if colour = 2 then ui_item_n("bookshelf-want", spine_id, spine_id_len, "spine spine2")
       else ui_item_n("bookshelf-want", spine_id, spine_id_len, "spine spine3")))
  val @(parent_id, parent_id_len) = nid_make("shelf-spine", index)
  val @(title_id, title_id_len) = nid_make2("shelf-spine", index, "-title")
  val () = ui_add_nn(parent_id, parent_id_len, title_id, title_id_len, TDiv)
  val @(title_id, title_id_len) = nid_make2("shelf-spine", index, "-title")
  val () = ui_attr_n(title_id, title_id_len, AClass, "stitle")
  val title_text = $A.alloc<byte>(title_len)
  val () = _copy(title, title_len, title_text, 0, 0)
  val @(title_id, title_id_len) = nid_make2("shelf-spine", index, "-title")
  val () = ui_text_n_buf(title_id, title_id_len, title_text, title_len)
  val @(parent_id, parent_id_len) = nid_make("shelf-spine", index)
  val @(author_id, author_id_len) = nid_make2("shelf-spine", index, "-author")
  val () = ui_add_nn(parent_id, parent_id_len, author_id, author_id_len, TDiv)
  val @(author_id, author_id_len) = nid_make2("shelf-spine", index, "-author")
  val () = ui_attr_n(author_id, author_id_len, AClass, "sauthor")
  val author_text = $A.alloc<byte>(author_len)
  val () = _copy(author, author_len, author_text, 0, 0)
  val @(author_id, author_id_len) = nid_make2("shelf-spine", index, "-author")
in ui_text_n_buf(author_id, author_id_len, author_text, author_len) end

(* The spine of book, numbered index, on the shelf it stands on, if any *)
fn _spine {index:nat} (book: !book, index: int index): void = let
  val+ Book(title, title_len, author, author_len, _, _, nums) = book
in
  case+ _shelved_of(nums) of
  | ShelvedRead() => _spine_put(title, title_len, author, author_len, nums, index, true)
  | ShelvedWanted() => _spine_put(title, title_len, author, author_len, nums, index, false)
  | NotShelved() => ()
end

fun _spines {count:nat}{index:nat} .<count>. (books: !books(count), index: int index): void =
  case+ books of
  | books_nil() => ()
  | books_cons(book, rest) => let
      val () = _spine(book, index)
    in _spines(rest, index + 1) end

(* The bookshelf's two shelves made again: a spine for each book read and each book wanted *)
#pub fn lib_bookshelf_render (): void

implement lib_bookshelf_render () = let
  val () = ui_clear("bookshelf-read")
  val () = ui_clear("bookshelf-want")
  val library = lib_take()
  val+ @LibCell(books, _) = library
  val () = _spines(books, 0)
  prval () = fold@(library)
in lib_put(library) end

end (* #target wasm *)
