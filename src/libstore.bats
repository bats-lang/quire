(* libstore -- the library in storage: one checksummed record for each book
   ("library/book/<id>", 14 hex digits), one for the collections
   ("library/index"). A book is read from its record, damage to one
   record costs that book and not the library, and a record is changed
   only by an update that reads it in the same transaction (#354) *)

#target wasm begin

#include "share/atspre_staload.hats"
#use array as A
#use arith as AR
#use promise as P

staload BD = "wasm.bats-packages.dev/bridge/src/decompress.sats"
staload IDB = "wasm.bats-packages.dev/bridge/src/idb.sats"
staload KV = "wasm.bats-packages.dev/bridge/src/kv.sats"
staload KU = "wasm.bats-packages.dev/bridge/src/kv_update.sats"
staload TM = "wasm.bats-packages.dev/bridge/src/timer.sats"
staload "bytes.sats"
staload "crc.sats"
staload "fields.sats"
staload "schema.sats"
staload "record.sats"
staload "bytesarr.sats"
staload "bookrec.sats"
staload "bookimage.sats"
staload "indexrec.sats"
staload "indeximage.sats"
staload "book.sats"
staload "unreadable.sats"
staload "mem.sats"
staload "notice.sats"
staload "named_record.sats"

(* A record longer than this is not one of the library's *)
#define RECORD_MAX 65536

(* The books a library holds at most (library.bats's LIB_MAX) *)
#pub stadef STORED_MAX = 100000

(* ============================================================
   Keys
   ============================================================ *)

fn _hex_digit {value:nat | value < 16} (value: int value): [digit:nat | digit < 256] int digit =
  if value < 10 then 48 + value else 87 + value

(* The 7 hex digits of half (its low 28 bits) at target[offset, offset + 7) *)
fn _put_seven_hex {l:agz}{owner:addr}{n:nat}{offset:nat | offset + 7 <= n}
  (target: !$A.arrx(byte, l, n, owner), offset: int offset, half: int): void = let
  fn digit_at {i:nat | i < 7} (half: int, i: int i): [digit:nat | digit < 256] int digit =
    _hex_digit($AR.band_g1($AR.low_byte($AR.bsr_int_int(half, 4 * (6 - i))), 15))
  val () = $A.write_byte(target, offset, digit_at(half, 0))
  val () = $A.write_byte(target, offset + 1, digit_at(half, 1))
  val () = $A.write_byte(target, offset + 2, digit_at(half, 2))
  val () = $A.write_byte(target, offset + 3, digit_at(half, 3))
  val () = $A.write_byte(target, offset + 4, digit_at(half, 4))
  val () = $A.write_byte(target, offset + 5, digit_at(half, 5))
in $A.write_byte(target, offset + 6, digit_at(half, 6)) end

(* The 4 hex digits of half (its low 16 bits) at target[offset, offset + 4) *)
fn _put_four_hex {l:agz}{owner:addr}{n:nat}{offset:nat | offset + 4 <= n}
  (target: !$A.arrx(byte, l, n, owner), offset: int offset, half: int): void = let
  fn digit_at {i:nat | i < 4} (half: int, i: int i): [digit:nat | digit < 256] int digit =
    _hex_digit($AR.band_g1($AR.low_byte($AR.bsr_int_int(half, 4 * (3 - i))), 15))
  val () = $A.write_byte(target, offset, digit_at(half, 0))
  val () = $A.write_byte(target, offset + 1, digit_at(half, 1))
  val () = $A.write_byte(target, offset + 2, digit_at(half, 2))
in $A.write_byte(target, offset + 3, digit_at(half, 3)) end

(* The key of a book's record: "library/book/" and its 14 hex digits *)
#pub fn libstore_book_key (id_high: int, id_low: int): [l:agz] $A.arr(byte, l, 27)

implement libstore_book_key (id_high, id_low) = let
  val key = $A.alloc<byte>(27)
  val () = $A.write_text(key, 0, $A.text_lit("library/book/"), 13)
  val () = _put_seven_hex(key, 13, id_high)
  val () = _put_seven_hex(key, 20, id_low)
in key end

(* The key of the collections' record *)
#pub fn libstore_index_key (): [l:agz] $A.arr(byte, l, 13)

implement libstore_index_key () = let
  val key = $A.alloc<byte>(13)
  val () = $A.write_text(key, 0, $A.text_lit("library/index"), 13)
in key end

(* The key a damaged record is kept under before it is repaired:
   "library/damaged/", the book's 14 hex digits, "/" and the checksum of
   the bytes it held (8 hex digits), so that the same damage is kept
   once *)
fn _damaged_key (id_high: int, id_low: int, sum_high: int, sum_low: int): [l:agz] $A.arr(byte, l, 39) = let
  val key = $A.alloc<byte>(39)
  val () = $A.write_text(key, 0, $A.text_lit("library/damaged/"), 16)
  val () = _put_seven_hex(key, 16, id_high)
  val () = _put_seven_hex(key, 23, id_low)
  val () = $A.write_byte(key, 30, 47)
  val () = _put_four_hex(key, 31, sum_high)
  val () = _put_four_hex(key, 35, sum_low)
in key end

(* The key of a book's previous version: "library/previous/" and its 14 hex digits (#510): the record as it was before
   the save that replaced it, kept once in a minute at most, for the book to be read from when its record is lost *)
fn _previous_key (id_high: int, id_low: int): [l:agz] $A.arr(byte, l, 31) = let
  val key = $A.alloc<byte>(31)
  val () = $A.write_text(key, 0, $A.text_lit("library/previous/"), 17)
  val () = _put_seven_hex(key, 17, id_high)
  val () = _put_seven_hex(key, 24, id_low)
in key end

(* The key of the time a book's record was last written: "library/stamp/" and its 14 hex digits; its value is 4 bytes,
   the seconds since 2025 *)
fn _stamp_key (id_high: int, id_low: int): [l:agz] $A.arr(byte, l, 28) = let
  val key = $A.alloc<byte>(28)
  val () = $A.write_text(key, 0, $A.text_lit("library/stamp/"), 14)
  val () = _put_seven_hex(key, 14, id_high)
  val () = _put_seven_hex(key, 21, id_low)
in key end

(* The seconds since 2025 by the clock, from its milliseconds (bridge's epoch_millis, high * 2^30 + low: 2^30 ms is
   17895 minutes and 41824 ms) *)
fn _seconds_now (): [seconds:nat] int seconds = let
  val @(high, low) = $TM.epoch_millis()
  val remainder = high * 41824 + low
  val minutes = high * 17895 + remainder / 60000
  val inside = (remainder - (remainder / 60000) * 60000) / 1000
  val since = (minutes - 28928160) * 60 + inside
in if since >= 0 then since else 0 end

(* When each book's record was last written, as the library read it and as this run has written it (seconds since
   2025): a record is rotated into the book's previous version only when it was last written a minute ago or more, so
   that a bug that damages a record at every save cannot, within a minute, replace the version before it (the rule of
   KOReader's metadata.lua.old, which is not rotated until it is 60 seconds old) *)
datavtype stamps(int) =
  | stamps_nil(0) of ()
  | {count:nat} stamps_cons(count + 1) of (Int, Int, Int, stamps(count))

datavtype stamp_cell =
  | {count:nat} StampCell of (stamps(count))

val _stamps = ref<stamp_cell>(StampCell(stamps_nil()))

fun _stamps_free {count:nat} .<count>. (list: stamps(count)): void =
  case+ list of
  | ~stamps_nil() => ()
  | ~stamps_cons(_, _, _, rest) => _stamps_free(rest)

fn _stamps_take (): stamp_cell = let
  var cell: stamp_cell = StampCell(stamps_nil())
  val () = ref_exch_elt<stamp_cell>(_stamps, cell)
in cell end

fn _stamps_put (cell: stamp_cell): void = let
  var current: stamp_cell = cell
  val () = ref_exch_elt<stamp_cell>(_stamps, current)
  val+ ~StampCell(list) = current
in _stamps_free(list) end

fun _stamp_in {count:nat} .<count>. (list: !stamps(count), id_high: Int, id_low: Int): Int =
  case+ list of
  | stamps_nil() => 0
  | stamps_cons(other_high, other_low, seconds, rest) =>
    if other_high = id_high then (if other_low = id_low then seconds else _stamp_in(rest, id_high, id_low))
    else _stamp_in(rest, id_high, id_low)

fun _stamp_with {count:nat} .<count>. (list: stamps(count), id_high: Int, id_low: Int, seconds: Int): [more:nat] stamps(more) =
  case+ list of
  | ~stamps_nil() => stamps_cons(id_high, id_low, seconds, stamps_nil())
  | ~stamps_cons(other_high, other_low, other_seconds, rest) =>
    if other_high = id_high then
      (if other_low = id_low then stamps_cons(other_high, other_low, seconds, rest)
       else stamps_cons(other_high, other_low, other_seconds, _stamp_with(rest, id_high, id_low, seconds)))
    else stamps_cons(other_high, other_low, other_seconds, _stamp_with(rest, id_high, id_low, seconds))

(* When the record of a book was last written, 0 when not known *)
fn _stamp_get (id_high: Int, id_low: Int): Int = let
  val cell = _stamps_take()
  val+ StampCell(list) = cell
  val seconds = _stamp_in(list, id_high, id_low)
  val () = _stamps_put(cell)
in seconds end

(* The record of a book was written at seconds *)
fn _stamp_set (id_high: Int, id_low: Int, seconds: Int): void = let
  val cell = _stamps_take()
  val+ ~StampCell(list) = cell
  val () = _stamps_put(StampCell(_stamp_with(list, id_high, id_low, seconds)))
in () end

(* The stamp of a book that is no more *)
fun _stamp_without {count:nat} .<count>. (list: stamps(count), id_high: Int, id_low: Int): [more:nat] stamps(more) =
  case+ list of
  | ~stamps_nil() => stamps_nil()
  | ~stamps_cons(other_high, other_low, other_seconds, rest) =>
    if other_high = id_high then
      (if other_low = id_low then _stamp_without(rest, id_high, id_low)
       else stamps_cons(other_high, other_low, other_seconds, _stamp_without(rest, id_high, id_low)))
    else stamps_cons(other_high, other_low, other_seconds, _stamp_without(rest, id_high, id_low))

fn _stamp_forget (id_high: Int, id_low: Int): void = let
  val cell = _stamps_take()
  val+ ~StampCell(list) = cell
  val () = _stamps_put(StampCell(_stamp_without(list, id_high, id_low)))
in () end

(* ============================================================
   What the library holds, read
   ============================================================ *)

(* Why a record cannot be used. Its bytes are not touched. *)
#pub datatype unusable =
  | UnusableDamaged       (* it is not whole *)
  | UnusableNewer         (* a newer Quire wrote it, and this one cannot read it *)
  | UnusableNotQuire      (* it is not a record of Quire's *)

(* A book of the library as stored: its id and what it holds *)
#pub datavtype stored_book =
  | {contents:bookx} WholeBook of (Int, Int, book_image(contents))
  | {contents:bookx} LossyBook of (Int, Int, book_image(contents))    (* a group that may be lost was: the defaults stand in for it until the book is next saved *)
  | UnusableBook of (Int, Int, unusable)
  | {contents:bookx} EmptiedBook of (Int, Int, book_image(contents))   (* a record cut in its framing that kept none of the groups it needs (AUTH, BOOK, TITL): read from the version before it when there is one, else as a LossyBook (quire#614). It never leaves libstore_read *)

#pub datavtype stored_books(int) =
  | StoredNone(0) of ()
  | {count:nat} StoredSome(count + 1) of (stored_book, stored_books(count))

(* The collections' record as stored *)
#pub datavtype stored_index =
  | IndexNone of ()                         (* none yet: the library is new, or it is not converted *)
  | {collections:indexx} WholeIndex of (index_image(collections))
  | {collections:indexx} LossyIndex of (index_image(collections))
  | UnusableIndex of (unusable)

(* What reading the library came to *)
#pub datavtype library_read =
  | ReadNothing of ()                       (* nothing is stored under "library/" *)
  | ReadFailed of (failure_found)           (* it could not be read, and why: nothing may be written over it *)
  | {count:nat} ReadLibrary of (stored_index, stored_books(count), int count)

#pub fun stored_book_free (book: stored_book): void

implement stored_book_free (book) =
  case+ book of
  | ~WholeBook(_, _, image) => book_image_free(image)
  | ~LossyBook(_, _, image) => book_image_free(image)
  | ~EmptiedBook(_, _, image) => book_image_free(image)
  | ~UnusableBook(_, _, _) => ()

#pub fun stored_books_free {count:nat} (books: stored_books(count)): void

implement stored_books_free {count} (books) = let
  fun free_each {count:nat} .<count>. (books: stored_books(count)): void =
    case+ books of
    | ~StoredNone() => ()
    | ~StoredSome(book, rest) => let val () = stored_book_free(book) in free_each(rest) end
in free_each(books) end

#pub fun stored_index_free (index: stored_index): void

implement stored_index_free (index) =
  case+ index of
  | ~IndexNone() => ()
  | ~WholeIndex(image) => index_image_free(image)
  | ~LossyIndex(image) => index_image_free(image)
  | ~UnusableIndex(_) => ()

#pub fun library_read_free (read: library_read): void

implement library_read_free (read) =
  case+ read of
  | ~ReadNothing() => ()
  | ~ReadFailed(found) => failure_found_free(found)
  | ~ReadLibrary(index, books, _) => let
      val () = stored_index_free(index)
    in stored_books_free(books) end

implement $P.dispose<library_read>(read) = library_read_free(read)

(* A hex digit's value, or -1 *)
fn _hex_value {byte_value:nat | byte_value < 256} (byte_value: int byte_value): [value:int | ~1 <= value; value < 16] int value =
  if byte_value >= 48 then (if byte_value <= 57 then byte_value - 48
    else if byte_value >= 97 then (if byte_value <= 102 then byte_value - 87 else ~1) else ~1)
  else ~1

(* The 7 hex digits at source[at, at + 7) as a number, or -1 when one is not a digit *)
fn _seven_hex_at {l:agz}{owner:addr}{n:nat}{at:nat | at + 7 <= n}
  (source: !$A.arrx(byte, l, n, owner), at: int at): [value:int | ~1 <= value] int value = let
  fun accumulate {i:nat | i <= 7}{total:nat} .<7 - i>. (source: !$A.arrx(byte, l, n, owner), i: int i, total: int total): [value:int | ~1 <= value] int value =
    if i >= 7 then total
    else let
      val digit = _hex_value($AR.low_byte(byte2int0($A.get<byte>(source, at + i))))
    in
      if digit < 0 then ~1 else accumulate(source, i + 1, total * 16 + digit)
    end
in accumulate(source, 0, 0) end

(* The little-endian u16 at source[at, at + 2) *)
fn _u16_at {l:agz}{owner:addr}{n:nat}{at:nat | at + 2 <= n}
  (source: !$A.arrx(byte, l, n, owner), at: int at): [value:nat | value < 65536] int value =
  $AR.low_byte(byte2int0($A.get<byte>(source, at))) + 256 * $AR.low_byte(byte2int0($A.get<byte>(source, at + 1)))

(* The little-endian u32 at source[at, at + 4), or -1 when it is 2 to the 28 or more *)
fn _u32_at {l:agz}{owner:addr}{n:nat}{at:nat | at + 4 <= n}
  (source: !$A.arrx(byte, l, n, owner), at: int at): [value:int | ~1 <= value; value < 268435456] int value = let
  val first_byte = $AR.low_byte(byte2int0($A.get<byte>(source, at)))
  val second_byte = $AR.low_byte(byte2int0($A.get<byte>(source, at + 1)))
  val third_byte = $AR.low_byte(byte2int0($A.get<byte>(source, at + 2)))
  val fourth_byte = $AR.low_byte(byte2int0($A.get<byte>(source, at + 3)))
in
  if fourth_byte >= 16 then ~1 else first_byte + 256 * (second_byte + 256 * (third_byte + 256 * fourth_byte))
end

(* The little-endian u32 at source[at, at + 4) as seconds, or 0 when it is 2 to the 31 or more *)
fn _seconds_at {l:agz}{owner:addr}{n:nat}{at:nat | at + 4 <= n}
  (source: !$A.arrx(byte, l, n, owner), at: int at): Int = let
  val first_byte = $AR.low_byte(byte2int0($A.get<byte>(source, at)))
  val second_byte = $AR.low_byte(byte2int0($A.get<byte>(source, at + 1)))
  val third_byte = $AR.low_byte(byte2int0($A.get<byte>(source, at + 2)))
  val fourth_byte = $AR.low_byte(byte2int0($A.get<byte>(source, at + 3)))
in
  if fourth_byte >= 128 then 0 else first_byte + 256 * (second_byte + 256 * (third_byte + 256 * fourth_byte))
end

(* Whether byte source[at] is value *)
fn _byte_is {l:agz}{owner:addr}{n:nat}{at:nat | at < n}
  (source: !$A.arrx(byte, l, n, owner), at: int at, value: int): bool =
  byte2int0($A.get<byte>(source, at)) = value

(* What a key in storage is, by its bytes source[at, at + len) *)
datavtype key_kind =
  | KeyBook of (Int, Int)      (* a book's record: its id *)
  | KeyIndex of ()             (* the collections' record *)
  | KeyPrevious of (Int, Int)  (* a book's previous version: its id *)
  | KeyStamp of (Int, Int)     (* when a book's record was last written: its id *)
  | KeyOther of ()             (* anything else (a damaged record kept, ...) *)

fn _key_kind {l:agz}{owner:addr}{n:nat}{at,len:nat | at + len <= n}
  (source: !$A.arrx(byte, l, n, owner), at: int at, len: int len): key_kind =
  (* "library/" *)
  if len < 13 then KeyOther()
  else if ~_byte_is(source, at, 108) then KeyOther()
  else if ~_byte_is(source, at + 1, 105) then KeyOther()
  else if ~_byte_is(source, at + 2, 98) then KeyOther()
  else if ~_byte_is(source, at + 3, 114) then KeyOther()
  else if ~_byte_is(source, at + 4, 97) then KeyOther()
  else if ~_byte_is(source, at + 5, 114) then KeyOther()
  else if ~_byte_is(source, at + 6, 121) then KeyOther()
  else if ~_byte_is(source, at + 7, 47) then KeyOther()
  (* "index" *)
  else if _byte_is(source, at + 8, 105) then
    (if len = 13 then
       (if _byte_is(source, at + 9, 110) then
          (if _byte_is(source, at + 10, 100) then
             (if _byte_is(source, at + 11, 101) then
                (if _byte_is(source, at + 12, 120) then KeyIndex() else KeyOther())
              else KeyOther())
           else KeyOther())
        else KeyOther())
     else KeyOther())
  (* "book/" and 14 hex digits *)
  else if _byte_is(source, at + 8, 98) then
    (if len = 27 then
       (if _byte_is(source, at + 9, 111) then
          (if _byte_is(source, at + 10, 111) then
             (if _byte_is(source, at + 11, 107) then
                (if _byte_is(source, at + 12, 47) then let
                   val id_high = _seven_hex_at(source, at + 13)
                   val id_low = _seven_hex_at(source, at + 20)
                 in
                   if id_high < 0 then KeyOther()
                   else if id_low < 0 then KeyOther()
                   else KeyBook(id_high, id_low)
                 end
                 else KeyOther())
              else KeyOther())
           else KeyOther())
        else KeyOther())
     else KeyOther())
  (* "previous/" and 14 hex digits *)
  else if _byte_is(source, at + 8, 112) then
    (if len = 31 then
       (if _byte_is(source, at + 9, 114) then
          (if _byte_is(source, at + 10, 101) then
             (if _byte_is(source, at + 11, 118) then
                (if _byte_is(source, at + 12, 105) then
                   (if _byte_is(source, at + 13, 111) then
                      (if _byte_is(source, at + 14, 117) then
                         (if _byte_is(source, at + 15, 115) then
                            (if _byte_is(source, at + 16, 47) then let
                               val id_high = _seven_hex_at(source, at + 17)
                               val id_low = _seven_hex_at(source, at + 24)
                             in
                               if id_high < 0 then KeyOther()
                               else if id_low < 0 then KeyOther()
                               else KeyPrevious(id_high, id_low)
                             end
                             else KeyOther())
                          else KeyOther())
                       else KeyOther())
                    else KeyOther())
                 else KeyOther())
              else KeyOther())
           else KeyOther())
        else KeyOther())
     else KeyOther())
  (* "stamp/" and 14 hex digits *)
  else if _byte_is(source, at + 8, 115) then
    (if len = 28 then
       (if _byte_is(source, at + 9, 116) then
          (if _byte_is(source, at + 10, 97) then
             (if _byte_is(source, at + 11, 109) then
                (if _byte_is(source, at + 12, 112) then
                   (if _byte_is(source, at + 13, 47) then let
                      val id_high = _seven_hex_at(source, at + 14)
                      val id_low = _seven_hex_at(source, at + 21)
                    in
                      if id_high < 0 then KeyOther()
                      else if id_low < 0 then KeyOther()
                      else KeyStamp(id_high, id_low)
                    end
                    else KeyOther())
                 else KeyOther())
              else KeyOther())
           else KeyOther())
        else KeyOther())
     else KeyOther())
  else KeyOther()


(* An image with the ids of the record's key instead of the ones it holds, or none when it cannot be made. The key is
   the authority on which book a record is (quire#510): whatever a record holds in its BOOK group, or lost of it, it is
   used as the book of its key, and its next save writes the ids it is under. *)
datavtype keyed_image =
  | {contents:bookx} Keyed of book_image(contents)
  | NotKeyed of ()

fn _image_keyed {contents:bookx} (image: !book_image(contents), id_high: Int, id_low: Int): keyed_image = let
  var numbers: book_numbers = book_image_numbers(image)
  val () = numbers.id_high := id_high
  val () = numbers.id_low := id_low
  val @(author, author_len) = book_image_author(image)
  val @(series, series_len) = book_image_series(image)
  val @(place_cfi, place_cfi_len) = book_image_place_cfi(image)
  val @(title, title_len) = book_image_title(image)
  val @(choice_names, choice_names_len) = book_image_choice_names(image)
in
  case+ book_image_make(numbers, author, author_len, series, series_len, title, title_len, place_cfi, place_cfi_len, choice_names, choice_names_len) of
  | ~BookImaged(made) => Keyed(made)
  | ~BookNotImaged() => NotKeyed()
end

(* The book of a record found under a key that is not the ids it holds: the key's book, with the groups it holds *)
fn _keyed_book {contents:bookx} (image: book_image(contents), id_high: Int, id_low: Int): stored_book =
  case+ _image_keyed(image, id_high, id_low) of
  | ~Keyed(keyed) => let val () = book_image_free(image) in LossyBook(id_high, id_low, keyed) end
  | ~NotKeyed() => let val () = book_image_free(image) in UnusableBook(id_high, id_low, UnusableDamaged()) end

(* Whether the tag is the four bytes *)
fn _tag_is {tag:bytes} (tag: !blist(tag, 4), first: int, second: int, third: int, fourth: int): bool =
  case+ tag of
  | blist_cons(a, blist_cons(b, blist_cons(c, blist_cons(d, blist_nil())))) =>
    (if a = first then (if b = second then (if c = third then d = fourth else false) else false) else false)

(* What a loss names, for a book's record: a cut, and the groups AUTH, BOOK and TITL *)
fun _needed_lost {lost_tags:lost}{lost_count:nat} .<lost_count>.
  (lost: !lostv(lost_tags, lost_count), cut: bool, auth: bool, book: bool, titl: bool): bool =
  case+ lost of
  | LTV_nil() => (if cut then (if auth then (if book then titl else false) else false) else false)
  | LTV_cut(_, more) => _needed_lost(more, true, auth, book, titl)
  | LTV_cons(tag, more) =>
    _needed_lost(more, cut, auth || _tag_is(tag, 65, 85, 84, 72), book || _tag_is(tag, 66, 79, 79, 75), titl || _tag_is(tag, 84, 73, 84, 76))

(* A record cut in its framing that kept none of the groups it needs: the cut and AUTH, BOOK and TITL are all lost (quire#614).
   (A cut record whose kept group's tag was also there twice would count, which a version before it is then read for: harmless) *)
fn _cut_kept_nothing {lost_tags:lost}{lost_count:nat} (lost: !lostv(lost_tags, lost_count)): bool =
  _needed_lost(lost, false, false, false, false)

(* A book's record at piece[at, at + len) read *)
fn _read_book {l:agz}{owner:addr}{n:nat}{at,len:nat | at + len <= n}
  (piece: !$A.arrx(byte, l, n, owner), at: int at, len: int len, id_high: Int, id_low: Int): stored_book =
  if len <= 0 then UnusableBook(id_high, id_low, UnusableDamaged())
  else if len > RECORD_MAX then UnusableBook(id_high, id_low, UnusableDamaged())
  else let
    val list = blist_of_array(piece, at, len)
    val (_ | read) = book_record_read(list)
  in
    case+ read of
    | ~BR_ok(record) => let
        val image = book_record_image(record)
        val () = book_record_free(record)
        val numbers = book_image_numbers(image)
      in
        if numbers.id_high = id_high then
          (if numbers.id_low = id_low then WholeBook(id_high, id_low, image)
           else _keyed_book(image, id_high, id_low))
        else _keyed_book(image, id_high, id_low)
      end
    | ~BR_loss(record, lost) => let
        val image = book_record_image(record)
        val () = book_record_free(record)
        val emptied = _cut_kept_nothing(lost)
        val () = lostv_free(lost)
        val numbers = book_image_numbers(image)
        val whole = (if numbers.id_high = id_high then numbers.id_low = id_low else false): bool
      in
        if emptied then
          (case+ _image_keyed(image, id_high, id_low) of
           | ~Keyed(keyed) => let val () = book_image_free(image) in EmptiedBook(id_high, id_low, keyed) end
           | ~NotKeyed() => let val () = book_image_free(image) in UnusableBook(id_high, id_low, UnusableDamaged()) end)
        else if whole then LossyBook(id_high, id_low, image)
        else _keyed_book(image, id_high, id_low)
      end
    | ~BR_notquire() => UnusableBook(id_high, id_low, UnusableNotQuire())
    | ~BR_newer() => UnusableBook(id_high, id_low, UnusableNewer())
    | ~BR_damaged() => UnusableBook(id_high, id_low, UnusableDamaged())
  end

(* The collections' record at piece[at, at + len) read *)
fn _read_index {l:agz}{owner:addr}{n:nat}{at,len:nat | at + len <= n}
  (piece: !$A.arrx(byte, l, n, owner), at: int at, len: int len): stored_index =
  if len <= 0 then UnusableIndex(UnusableDamaged())
  else if len > RECORD_MAX then UnusableIndex(UnusableDamaged())
  else let
    val list = blist_of_array(piece, at, len)
    val (_ | read) = index_record_read(list)
  in
    case+ read of
    | ~IR_ok(record) => let
        val image = index_record_image(record)
        val () = index_record_free(record)
      in WholeIndex(image) end
    | ~IR_loss(record, lost) => let
        val image = index_record_image(record)
        val () = index_record_free(record)
        val () = lostv_free(lost)
      in LossyIndex(image) end
    | ~IR_notquire() => UnusableIndex(UnusableNotQuire())
    | ~IR_newer() => UnusableIndex(UnusableNewer())
    | ~IR_damaged() => UnusableIndex(UnusableDamaged())
  end

(* The previous version of a book, taken out of the versions kept (the unusable book, when it has none) *)
fun _take_previous {kept:nat} .<kept>. (previous: stored_books(kept), id_high: Int, id_low: Int): [left:nat] @(stored_book, stored_books(left)) =
  case+ previous of
  | ~StoredNone() => @(UnusableBook(id_high, id_low, UnusableDamaged()), StoredNone())
  | ~StoredSome(slot, rest) =>
    (case+ slot of
     | ~LossyBook(other_high, other_low, image) =>
       if other_high = id_high then
         (if other_low = id_low then @(LossyBook(other_high, other_low, image), rest)
          else let
            val @(found, others) = _take_previous(rest, id_high, id_low)
          in @(found, StoredSome(LossyBook(other_high, other_low, image), others)) end)
       else let
         val @(found, others) = _take_previous(rest, id_high, id_low)
       in @(found, StoredSome(LossyBook(other_high, other_low, image), others)) end
     | ~WholeBook(other_high, other_low, image) => let
         val @(found, others) = _take_previous(rest, id_high, id_low)
       in @(found, StoredSome(WholeBook(other_high, other_low, image), others)) end
     | ~EmptiedBook(other_high, other_low, image) => let
         val @(found, others) = _take_previous(rest, id_high, id_low)
       in @(found, StoredSome(EmptiedBook(other_high, other_low, image), others)) end
     | ~UnusableBook(other_high, other_low, why) => let
         val @(found, others) = _take_previous(rest, id_high, id_low)
       in @(found, StoredSome(UnusableBook(other_high, other_low, why), others)) end)

(* The books, those whose record is broken (it is not whole: UnusableDamaged) read from their previous version *)
fun _recover {count,kept:nat} .<count>. (books: stored_books(count), previous: stored_books(kept)): [left:nat] @(stored_books(count), stored_books(left)) =
  case+ books of
  | ~StoredNone() => @(StoredNone(), previous)
  | ~StoredSome(book, rest) =>
    (case+ book of
     | ~UnusableBook(id_high, id_low, UnusableDamaged()) => let
         val @(found, others) = _take_previous(previous, id_high, id_low)
         val @(recovered, left) = _recover(rest, others)
       in @(StoredSome(found, recovered), left) end
     | ~UnusableBook(id_high, id_low, UnusableNewer()) => let
         val @(recovered, left) = _recover(rest, previous)
       in @(StoredSome(UnusableBook(id_high, id_low, UnusableNewer()), recovered), left) end
     | ~UnusableBook(id_high, id_low, UnusableNotQuire()) => let
         val @(recovered, left) = _recover(rest, previous)
       in @(StoredSome(UnusableBook(id_high, id_low, UnusableNotQuire()), recovered), left) end
     | ~WholeBook(id_high, id_low, image) => let
         val @(recovered, left) = _recover(rest, previous)
       in @(StoredSome(WholeBook(id_high, id_low, image), recovered), left) end
     | ~LossyBook(id_high, id_low, image) => let
         val @(recovered, left) = _recover(rest, previous)
       in @(StoredSome(LossyBook(id_high, id_low, image), recovered), left) end
     | ~EmptiedBook(id_high, id_low, image) => let
         val @(found, others) = _take_previous(previous, id_high, id_low)
         val @(recovered, left) = _recover(rest, others)
       in
         (case+ found of
          | ~LossyBook(found_high, found_low, found_image) => let
              val () = book_image_free(image)
            in @(StoredSome(LossyBook(found_high, found_low, found_image), recovered), left) end
          | ~WholeBook(found_high, found_low, found_image) => let
              val () = book_image_free(image)
            in @(StoredSome(WholeBook(found_high, found_low, found_image), recovered), left) end
          | ~EmptiedBook(found_high, found_low, found_image) => let
              val () = book_image_free(found_image)
            in @(StoredSome(LossyBook(id_high, id_low, image), recovered), left) end
          | ~UnusableBook(_, _, _) => @(StoredSome(LossyBook(id_high, id_low, image), recovered), left))
       end)

(* The byte at piece[at + i] when i is inside the record's len bytes, else 0 *)
fn _head_byte {l:agz}{owner:addr}{n:nat}{at,len:nat | at + len <= n}{i:int}
  (piece: !$A.arrx(byte, l, n, owner), at: int at, len: int len, i: int i): int =
  if i < 0 then 0
  else if i >= len then 0
  else $AR.low_byte(byte2int0($A.get<byte>(piece, at + i)))

(* Three bytes of a record's head from first on, as one number *)
fn _head_word {l:agz}{owner:addr}{n:nat}{at,len:nat | at + len <= n}{first:int}
  (piece: !$A.arrx(byte, l, n, owner), at: int at, len: int len, first: int first): int =
  _head_byte(piece, at, len, first) + 256 * (_head_byte(piece, at, len, first + 1) + 256 * _head_byte(piece, at, len, first + 2))

fn _fault_of (why: unusable): record_fault =
  case+ why of
  | UnusableDamaged() => FaultDamaged()
  | UnusableNewer() => FaultNewer()
  | UnusableNotQuire() => FaultNotQuire()

(* A record that could not be used is noted for the details of the
   notice that says so (quire#507): its id, why, its size and its first
   12 bytes (the format's magic, kind and versions) *)
fn _note_record {l:agz}{owner:addr}{n:nat}{at,len:nat | at + len <= n}
  (piece: !$A.arrx(byte, l, n, owner), at: int at, len: int len, which: record_which, id_high: Int, id_low: Int, why: unusable): void =
  notice_record_note(RecordNote(which, id_high, id_low, _fault_of(why), len,
    _head_word(piece, at, len, 0), _head_word(piece, at, len, 3), _head_word(piece, at, len, 6), _head_word(piece, at, len, 9)))

fn _book_noted {l:agz}{owner:addr}{n:nat}{at,len:nat | at + len <= n}
  (piece: !$A.arrx(byte, l, n, owner), at: int at, len: int len, book: stored_book): stored_book =
  case+ book of
  | ~UnusableBook(id_high, id_low, why) => let
      val () = _note_record(piece, at, len, NoteBook(), id_high, id_low, why)
    in UnusableBook(id_high, id_low, why) end
  | ~WholeBook(id_high, id_low, image) => WholeBook(id_high, id_low, image)
  | ~LossyBook(id_high, id_low, image) => LossyBook(id_high, id_low, image)
  | ~EmptiedBook(id_high, id_low, image) => EmptiedBook(id_high, id_low, image)

fn _index_noted {l:agz}{owner:addr}{n:nat}{at,len:nat | at + len <= n}
  (piece: !$A.arrx(byte, l, n, owner), at: int at, len: int len, index: stored_index): stored_index =
  case+ index of
  | ~UnusableIndex(why) => let
      val () = _note_record(piece, at, len, NoteIndex(), 0, 0, why)
    in UnusableIndex(why) end
  | ~IndexNone() => IndexNone()
  | ~WholeIndex(image) => WholeIndex(image)
  | ~LossyIndex(image) => LossyIndex(image)

(* The entries of the blob get_prefix gave, from at on: the collections'
   record and the books', each key checked. The books are read onto
   books, count of them *)
fun _read_entries {l:agz}{owner:addr}{n:nat}{at:nat | at <= n}{count,kept:nat | count <= STORED_MAX} .<n - at>.
  (piece: !$A.arrx(byte, l, n, owner), size: int n, at: int at, index: stored_index, books: stored_books(count), count: int count, previous: stored_books(kept))
  : [total,left:nat | total <= STORED_MAX] @(stored_index, stored_books(total), int total, stored_books(left)) =
  if at + 2 > size then @(index, books, count, previous)
  else let
    val key_len = _u16_at(piece, at)
    val key_at = at + 2
  in
    if key_at + key_len + 4 > size then @(index, books, count, previous)
    else let
      val value_len = _u32_at(piece, key_at + key_len)
      val value_at = key_at + key_len + 4
    in
      if value_len < 0 then @(index, books, count, previous)
      else if value_at + value_len > size then @(index, books, count, previous)
      else let
        val next = value_at + value_len
        val kind = _key_kind(piece, key_at, key_len)
      in
        case+ kind of
        | ~KeyBook(id_high, id_low) =>
          if count >= 100000 then @(index, books, count, previous)
          else let
            val book = _book_noted(piece, value_at, value_len, _read_book(piece, value_at, value_len, id_high, id_low))
          in _read_entries(piece, size, next, index, StoredSome(book, books), count + 1, previous) end
        | ~KeyIndex() => let
            val read = _index_noted(piece, value_at, value_len, _read_index(piece, value_at, value_len))
            val () = stored_index_free(index)
          in _read_entries(piece, size, next, read, books, count, previous) end
        (* a book's previous version: read as a record is, kept to be read from when the record is lost *)
        | ~KeyPrevious(id_high, id_low) => let
            val kept = (case+ _read_book(piece, value_at, value_len, id_high, id_low) of
              | ~WholeBook(found_high, found_low, image) => StoredSome(LossyBook(found_high, found_low, image), previous)
              | ~LossyBook(found_high, found_low, image) => StoredSome(LossyBook(found_high, found_low, image), previous)
              | ~EmptiedBook(_, _, image) => let val () = book_image_free(image) in previous end
              | ~UnusableBook(_, _, _) => previous): [more:nat] stored_books(more)
          in _read_entries(piece, size, next, index, books, count, kept) end
        (* when a record was last written *)
        | ~KeyStamp(id_high, id_low) => let
            val () = (if value_len = 4 then _stamp_set(id_high, id_low, _seconds_at(piece, value_at)) else ())
          in _read_entries(piece, size, next, index, books, count, previous) end
        | ~KeyOther() => _read_entries(piece, size, next, index, books, count, previous)
      end
    end
  end


(* What a read of storage for the library found, as content (in a
   piece), nothing, or why it failed. Unlike lookup_content, which folds
   every cause into one, this keeps the browser's reason (#374): the
   screen offers what fits it. *)
#pub datavtype library_content =
  | {arena_loc:addr}{piece_loc:agz}{content_size:pos} LibraryContent of (piece_owner(content_size, arena_loc), $A.arrx(byte, piece_loc, content_size, arena_loc), int content_size)
  | LibraryNone of ()
  | LibraryFailed of (failure_found)

(* What bridge's kv read, as the library's content (keyword: kv-store, quire#1458) *)
#pub fun kv_library_content (found: $KV.kv_lookup): library_content

implement kv_library_content (found) =
  case+ found of
  | ~$KV.KvUnreadable(cause) => LibraryFailed(failure_of_kv_cause(cause))
  | ~$KV.KvAbsent() => LibraryNone()
  | ~$KV.KvFound(blob) =>
    (case+ kv_lookup_content($KV.KvFound(blob)) of
    | ~StoredContent(owner, piece, size) => LibraryContent(owner, piece, size)
    | ~NoStoredContent() => LibraryNone()
    | ~ContentUnreadable() => LibraryFailed(FailureFound(KindBytesUnreadable(), NoUnexpectedText())))

(* The library, read: every record under "library/" in one view *)
#pub fun libstore_read (): $P.promise(library_read, $P.Chained)

implement libstore_read () = let
  val key_prefix = $A.alloc<byte>(8)
  val () = $A.write_text(key_prefix, 0, $A.text_lit("library/"), 8)
  val @(key_prefix_frozen, key_prefix_bytes) = $A.freeze<byte>(key_prefix)
  val stored = $KV.kv_get_prefix(key_prefix_bytes, 8)
  val () = release_bytes(key_prefix_frozen, key_prefix_bytes)
in
  $P.and_then<$KV.kv_lookup><library_read>(stored, llam(found) =>
    case+ kv_library_content(found) of
    | ~LibraryNone() => $P.ret<library_read>(ReadNothing())
    | ~LibraryFailed(why) => $P.ret<library_read>(ReadFailed(why))
    | ~LibraryContent(owner, piece, size) => let
        val () = notice_notes_clear()
        val @(index, found, count, previous) = _read_entries(piece, size, 0, IndexNone(), StoredNone(), 0, StoredNone())
        val () = piece_free(owner, piece)
        (* a book whose record is broken beyond recovery is read from its previous version, when it has one (#510) *)
        val @(books, left) = _recover(found, previous)
        val () = stored_books_free(left)
      in $P.ret<library_read>(ReadLibrary(index, books, count)) end)
end

(* ============================================================
   Saving a book: an update that reads the record first
   ============================================================ *)

(* What saving a book came to *)
#pub datavtype book_saved =
  | BookSaved of ()                   (* the record is stored with the groups put in *)
  | BookRefused of (unusable)         (* the stored record is not one this Quire can change: nothing was written *)
  | BookLeftToNewer of ()             (* the stored record is of a later version than this Quire writes: nothing was written (keyword: newer form) *)
  | BookNotSaved of ()                (* it could not be read or written: nothing was kept *)

#pub fun book_saved_free (saved: book_saved): void

implement book_saved_free (saved) =
  case+ saved of
  | ~BookSaved() => ()
  | ~BookRefused(_) => ()
  | ~BookLeftToNewer() => ()
  | ~BookNotSaved() => ()

implement $P.dispose<book_saved>(saved) = book_saved_free(saved)

(* u16 little-endian *)
fn _put_u16 {l:agz}{owner:addr}{n:nat}{at:nat | at + 2 <= n}
  (out: !$A.arrx(byte, l, n, owner), at: int at, value: int): void = let
  val () = $A.write_byte(out, at, $AR.low_byte(value))
in $A.write_byte(out, at + 1, $AR.low_byte($AR.bsr_int_int(value, 8))) end

(* u32 little-endian *)
fn _put_u32 {l:agz}{owner:addr}{n:nat}{at:nat | at + 4 <= n}
  (out: !$A.arrx(byte, l, n, owner), at: int at, value: int): void = let
  val () = _put_u16(out, at, value)
in _put_u16(out, at + 2, $AR.bsr_int_int(value, 16)) end

(* The bytes of source[0, count) at out[at, at + count) *)
fn _put_bytes {source_l,out_l:agz}{out_owner:addr}{source_n,out_n:nat}{count,at:nat | count <= source_n; at + count <= out_n}
  (out: !$A.arrx(byte, out_l, out_n, out_owner), at: int at, source: !$A.arr(byte, source_l, source_n), count: int count): void = let
  fun copy_from {i:nat | i <= count} .<count - i>. (out: !$A.arrx(byte, out_l, out_n, out_owner), source: !$A.arr(byte, source_l, source_n), i: int i): void =
    if i >= count then ()
    else let
      val () = $A.set<byte>(out, at + i, $A.get<byte>(source, i))
    in copy_from(out, source, i + 1) end
in copy_from(out, source, 0) end

(* One put of a batch: op 1, the key, the value *)
fn _put_operation {out_l,key_l,value_l:agz}{out_owner:addr}{out_n,key_n,value_n:nat}{at:nat | at + 7 + key_n + value_n <= out_n}
  (out: !$A.arrx(byte, out_l, out_n, out_owner), at: int at, key: !$A.arr(byte, key_l, key_n), key_len: int key_n, value: !$A.arr(byte, value_l, value_n), value_len: int value_n): void = let
  val () = $A.write_byte(out, at, 1)
  val () = _put_u16(out, at + 1, key_len)
  val () = _put_bytes(out, at + 3, key, key_len)
  val () = _put_u32(out, at + 3 + key_len, value_len)
in _put_bytes(out, at + 7 + key_len, value, value_len) end

(* A book image as a record's bytes, in an array (with its length), with the
   proof that they are its record: none when the record would not fit *)
datavtype record_bytes =
  | {l:agz}{n:pos | n <= 65536} RecordBytes of ($A.arr(byte, l, n), int n)
  | NoRecordBytes of ()

(* A book's record as it is stored: one that holds a choice by its name is of version 2, which a Quire of before names
   refuses and leaves as it is (record_choices.bats, keyword: named key); one of numbers only keeps its versions *)
fn _record_gated {contents:bookx}{format_version,least_version:int}{chunks:extras} (record: bookrecord(contents, format_version, least_version, chunks))
  : [gated_format,gated_least:int] bookrecord(contents, gated_format, gated_least, chunks) = let
  val image = book_record_image(record)
  val @(names, names_len) = book_image_choice_names(image)
  val () = $A.free<byte>(names)
  val () = book_image_free(image)
in
  if names_len <= 0 then record
  else let
    val+ ~BookRecord(format_version, _, book, extras) = record
  in
    if format_version < 2 then BookRecord(2, 2, book, extras) else BookRecord(format_version, 2, book, extras)
  end
end

fn _bytes_of_record {contents:bookx}{version,least_version:int}{chunks:extras} (record: !bookrecord(contents, version, least_version, chunks)): record_bytes = let
  val (_ | list) = book_record_write(record)
  val (_ | count) = blist_len(list)
in
  if count <= 0 then let val () = blist_free(list) in NoRecordBytes() end
  else if count > 65536 then let val () = blist_free(list) in NoRecordBytes() end
  else let
    val bytes = blist_to_buffer(list, count)
    val () = blist_free(list)
  in RecordBytes(bytes, count) end
end

(* The CRC-32 of array[0, count), as its high and low halves *)
fn _crc_of {l:agz}{n,count:nat | count <= n} (array: !$A.arr(byte, l, n), count: int count): @(int, int) = let
  val list = blist_of_array(array, 0, count)
  val (_ | high, low) = crcfrom(65535, 65535, list)
  val () = blist_free(list)
in @(65535 - high, 65535 - low) end

(* The 4 bytes of a stamp: seconds, little-endian *)
fn _stamp_value (seconds: int): [l:agz] $A.arr(byte, l, 4) = let
  val value = $A.alloc<byte>(4)
  val () = _put_u32(value, 0, seconds)
in value end

(* A record written with the time it is written, in one batch (quire#510) *)
fn _written_batch {bytes_l:agz}{count:pos | count <= 65536}
  (id_high: Int, id_low: Int, bytes: $A.arr(byte, bytes_l, count), count: int count, now: int): $KU.kv_writeback = let
  val batch_size = 39 + 34 + count
  val batch = $A.alloc<byte>(batch_size)
  val stamp_key = _stamp_key(id_high, id_low)
  val stamp = _stamp_value(now)
  val key = libstore_book_key(id_high, id_low)
  val () = _put_operation(batch, 0, stamp_key, 28, stamp, 4)
  val () = _put_operation(batch, 39, key, 27, bytes, count)
  val () = $A.free<byte>(stamp_key)
  val () = $A.free<byte>(stamp)
  val () = $A.free<byte>(key)
  val () = $A.free<byte>(bytes)
in $KU.KvWriteBatch(batch, batch_size) end

(* The same, with the record it replaces kept as the book's previous version: the record was last written a minute ago
   or more, and read whole *)
fn _rotated_batch {bytes_l,previous_l:agz}{count,previous_size:pos | count <= 65536; previous_size <= 65536}
  (id_high: Int, id_low: Int, bytes: $A.arr(byte, bytes_l, count), count: int count,
   previous: $A.arr(byte, previous_l, previous_size), previous_size: int previous_size, now: int): $KU.kv_writeback = let
  val batch_size = 38 + previous_size + 39 + 34 + count
  val batch = $A.alloc<byte>(batch_size)
  val previous_key = _previous_key(id_high, id_low)
  val stamp_key = _stamp_key(id_high, id_low)
  val stamp = _stamp_value(now)
  val key = libstore_book_key(id_high, id_low)
  val () = _put_operation(batch, 0, previous_key, 31, previous, previous_size)
  val () = _put_operation(batch, 38 + previous_size, stamp_key, 28, stamp, 4)
  val () = _put_operation(batch, 38 + previous_size + 39, key, 27, bytes, count)
  val () = $A.free<byte>(previous_key)
  val () = $A.free<byte>(stamp_key)
  val () = $A.free<byte>(stamp)
  val () = $A.free<byte>(key)
  val () = $A.free<byte>(previous)
  val () = $A.free<byte>(bytes)
in $KU.KvWriteBatch(batch, batch_size) end

(* A record that is replaced and the bytes it held kept under another key, in one batch, with the time it is written *)
fn _damaged_batch {bytes_l,previous_l:agz}{count,size:pos | count <= 65536; size <= 65536}
  (id_high: Int, id_low: Int, bytes: $A.arr(byte, bytes_l, count), count: int count,
   previous: $A.arr(byte, previous_l, size), size: int size, now: int): $KU.kv_writeback = let
  val @(sum_high, sum_low) = _crc_of(previous, size)
  val damaged_key = _damaged_key(id_high, id_low, sum_high, sum_low)
  val key = libstore_book_key(id_high, id_low)
  val stamp_key = _stamp_key(id_high, id_low)
  val stamp = _stamp_value(now)
  val batch_size = 7 + 39 + size + 7 + 27 + count + 39
  val batch = $A.alloc<byte>(batch_size)
  val () = _put_operation(batch, 0, damaged_key, 39, previous, size)
  val () = _put_operation(batch, 7 + 39 + size, key, 27, bytes, count)
  val () = _put_operation(batch, 7 + 39 + size + 7 + 27 + count, stamp_key, 28, stamp, 4)
  val () = $A.free<byte>(damaged_key)
  val () = $A.free<byte>(key)
  val () = $A.free<byte>(stamp_key)
  val () = $A.free<byte>(stamp)
  val () = $A.free<byte>(previous)
  val () = $A.free<byte>(bytes)
in $KU.KvWriteBatch(batch, batch_size) end

(* A record that lost a group, or is under another book's ids, repaired: the library's own image is written whole (every
   group, the ids of the key among them: what the library holds is the book, and what the record lost is what stands in
   for it there), and the bytes it had are kept under another key, in the same transaction (quire#510) *)
fn _repaired {previous_l:agz}{size:pos | size <= 65536}{record_value,contents:bookx}{format_version,least_version:int}{kept_extras:extras}
  (record: bookrecord(record_value, format_version, least_version, kept_extras), previous: $A.arr(byte, previous_l, size), size: int size,
   id_high: Int, id_low: Int, image: book_image(contents), answer: $P.resolver(book_saved)): $KU.kv_writeback = let
  val patched = _record_gated(book_record_patch(record, image, book_group_all()))
  val () = book_image_free(image)
in
  case+ _bytes_of_record(patched) of
  | ~RecordBytes(bytes, count) => let
      val () = book_record_free(patched)
      val now = _seconds_now()
      val () = _stamp_set(id_high, id_low, now)
      val () = $P.resolve<book_saved>(answer, BookSaved())
    in _damaged_batch(id_high, id_low, bytes, count, previous, size, now) end
  | ~NoRecordBytes() => let
      val () = book_record_free(patched)
      val () = $A.free<byte>(previous)
      val () = $P.resolve<book_saved>(answer, BookNotSaved())
    in $KU.KvKeep() end
end

(* What an update of a book's record decides from its bytes, which are of a version this Quire writes *)
fn _decide_record {contents:bookx}{l:agz}{size:pos | size <= 65536}
  (previous: $A.arr(byte, l, size), size: int size, id_high: Int, id_low: Int, mask: int, image: book_image(contents), answer: $P.resolver(book_saved)): $KU.kv_writeback = let
  val list = blist_of_array(previous, 0, size)
  val (_ | read) = book_record_read(list)
in
  case+ read of
  | ~BR_ok(record) => let
      val own = book_record_image(record)
      val numbers = book_image_numbers(own)
      val () = book_image_free(own)
    in
      if numbers.id_high = id_high && numbers.id_low = id_low then let
        val patched = _record_gated(book_record_patch(record, image, mask))
        val () = book_image_free(image)
        val now = _seconds_now()
        (* the version before is kept once in a minute at most, and only a record that was whole *)
        val due = (now - _stamp_get(id_high, id_low) >= 60)
      in
        case+ _bytes_of_record(patched) of
        | ~RecordBytes(bytes, count) => let
            val () = book_record_free(patched)
            val () = _stamp_set(id_high, id_low, now)
            val () = $P.resolve<book_saved>(answer, BookSaved())
          in
            if due then _rotated_batch(id_high, id_low, bytes, count, previous, size, now)
            else let val () = $A.free<byte>(previous) in _written_batch(id_high, id_low, bytes, count, now) end
          end
        | ~NoRecordBytes() => let
            val () = book_record_free(patched)
            val () = $A.free<byte>(previous)
            val () = $P.resolve<book_saved>(answer, BookNotSaved())
          in $KU.KvKeep() end
      end
      (* under another book's ids: the key's book, repaired *)
      else _repaired(record, previous, size, id_high, id_low, image, answer)
    end
  | ~BR_loss(record, lost) => let
      val () = lostv_free(lost)
    in _repaired(record, previous, size, id_high, id_low, image, answer) end
  | ~BR_notquire() => let
      val () = book_image_free(image)
      val () = $A.free<byte>(previous)
      val () = $P.resolve<book_saved>(answer, BookRefused(UnusableNotQuire()))
    in $KU.KvKeep() end
  | ~BR_newer() => let
      val () = book_image_free(image)
      val () = $A.free<byte>(previous)
      val () = $P.resolve<book_saved>(answer, BookRefused(UnusableNewer()))
    in $KU.KvKeep() end
  | ~BR_damaged() => let
      (* not whole, and nothing in it to read: the library's own image replaces it (a book read from its previous
         version, or imported again), the bytes it had kept *)
      val record = _record_gated(book_record_new(image))
      val () = book_image_free(image)
    in
      case+ _bytes_of_record(record) of
      | ~RecordBytes(bytes, count) => let
          val () = book_record_free(record)
          val now = _seconds_now()
          val () = _stamp_set(id_high, id_low, now)
          val () = $P.resolve<book_saved>(answer, BookSaved())
        in _damaged_batch(id_high, id_low, bytes, count, previous, size, now) end
      | ~NoRecordBytes() => let
          val () = book_record_free(record)
          val () = $A.free<byte>(previous)
          val () = $P.resolve<book_saved>(answer, BookNotSaved())
        in $KU.KvKeep() end
    end
end

(* What an update of a book's record decides, from what it read.
   Closed over the image to put in, the groups of it to take, and the
   resolver of the answer *)
fn _decide_book {contents:bookx} (found: $KV.kv_lookup, id_high: Int, id_low: Int, mask: int, image: book_image(contents), answer: $P.resolver(book_saved)): $KU.kv_writeback =
  case+ found of
  | ~$KV.KvUnreadable(cause) => let
      val () = $KV.kv_cause_free(cause)
      val () = book_image_free(image)
      val () = $P.resolve<book_saved>(answer, BookNotSaved())
    in $KU.KvKeep() end
  | ~$KV.KvAbsent() => let
      val record = _record_gated(book_record_new(image))
      val () = book_image_free(image)
    in
      case+ _bytes_of_record(record) of
      | ~RecordBytes(bytes, count) => let
          val () = book_record_free(record)
          val now = _seconds_now()
          val () = _stamp_set(id_high, id_low, now)
          val () = $P.resolve<book_saved>(answer, BookSaved())
        in _written_batch(id_high, id_low, bytes, count, now) end
      | ~NoRecordBytes() => let
          val () = book_record_free(record)
          val () = $P.resolve<book_saved>(answer, BookNotSaved())
        in $KU.KvKeep() end
    end
  | ~$KV.KvFound(blob) => let
      val size = $BD.blob_len(blob)
    in
      if size <= 0 then let
        val () = $BD.blob_free(blob)
        val () = book_image_free(image)
        val () = $P.resolve<book_saved>(answer, BookRefused(UnusableDamaged()))
      in $KU.KvKeep() end
      else if size > 65536 then let
        val () = $BD.blob_free(blob)
        val () = book_image_free(image)
        val () = $P.resolve<book_saved>(answer, BookRefused(UnusableDamaged()))
      in $KU.KvKeep() end
      else let
        val previous = $A.alloc<byte>(size)
        val () = $BD.blob_read(blob, 0, previous, size)
        val () = $BD.blob_free(blob)
      in
        case+ newer_form_of_book(previous, size) of
        | NewerFormPresent() => let
            val () = book_image_free(image)
            val () = $A.free<byte>(previous)
            val () = $P.resolve<book_saved>(answer, BookLeftToNewer())
          in $KU.KvKeep() end
        | NewerFormAbsent() => _decide_record(previous, size, id_high, id_low, mask, image, answer)
      end
    end

(* An answer whose update did not commit is not the answer *)
fn _unsaved (answer: $P.promise(book_saved, $P.Pending)): $P.promise(book_saved, $P.Chained) =
  $P.and_then<book_saved><book_saved>(answer, llam(saved) => let
    val () = book_saved_free(saved)
  in $P.ret<book_saved>(BookNotSaved()) end)

(* The groups of image in mask (see book_group_all) saved into the book's record:
   the record is read in the same transaction, the groups put into it and the
   rest left as it is, with the chunks a newer Quire added. A book with no
   record is made. A record that cannot be read, or is not one Quire can
   change, is not written over *)
#pub fun libstore_save_book {contents:bookx} (id_high: Int, id_low: Int, mask: int, image: !book_image(contents)): $P.promise(book_saved, $P.Chained)

implement libstore_save_book {contents} (id_high, id_low, mask, image) = let
  val key = libstore_book_key(id_high, id_low)
  val copy = book_image_copy(image)
  val @(answer, resolver) = $P.create<book_saved>()
  val @(key_frozen, key_bytes) = $A.freeze<byte>(key)
  val updating = $KU.kv_update(key_bytes, 27, llam(found) => _decide_book(found, id_high, id_low, mask, copy, resolver))
  val () = release_bytes(key_frozen, key_bytes)
in
  $P.and_then<$KU.kv_updated><book_saved>(updating, llam(updated) =>
    case+ updated of
    | ~$KU.KvUpdated() => $P.vow(answer)
    | ~$KU.KvKeptAsRead() => $P.vow(answer)
    | ~$KU.KvUpdateUnreadable(cause) => let val () = $KV.kv_cause_free(cause) in _unsaved(answer) end
    | ~$KU.KvNotUpdated(cause) => let val () = kv_stored_free(cause) in _unsaved(answer) end)
end


(* ============================================================
   Deleting a book, saving the collections
   ============================================================ *)

(* What deleting a book's record came to *)
#pub datatype book_deleted =
  | BookDeleted        (* its record is gone, or there was none *)
  | BookKeptForNewer   (* its record is of a later version than this Quire writes: nothing was deleted (keyword: newer form) *)
  | BookNotDeleted     (* it could not be read or deleted: nothing was kept *)

implement $P.dispose<book_deleted>(_) = ()

(* The form of the record in blob, by its header alone *)
fn _form_of_blob {n:nat} (blob: !$BD.dblob(n)): newer_form =
  if $BD.blob_len(blob) < 7 then NewerFormAbsent()
  else let
    val header = $A.alloc<byte>(7)
    val () = $BD.blob_read(blob, 0, header, 7)
    val form = newer_form_of_book(header, 7)
    val () = $A.free<byte>(header)
  in form end

fn _delete_batch (id_high: Int, id_low: Int): $KU.kv_writeback = let
  val key = libstore_book_key(id_high, id_low)
  val previous_key = _previous_key(id_high, id_low)
  val stamp_key = _stamp_key(id_high, id_low)
  val batch = $A.alloc<byte>(95)
  val () = $A.write_byte(batch, 0, 2)
  val () = _put_u16(batch, 1, 27)
  val () = _put_bytes(batch, 3, key, 27)
  val () = $A.write_byte(batch, 30, 2)
  val () = _put_u16(batch, 31, 31)
  val () = _put_bytes(batch, 33, previous_key, 31)
  val () = $A.write_byte(batch, 64, 2)
  val () = _put_u16(batch, 65, 28)
  val () = _put_bytes(batch, 67, stamp_key, 28)
  val () = $A.free<byte>(key)
  val () = $A.free<byte>(previous_key)
  val () = $A.free<byte>(stamp_key)
  val () = _stamp_forget(id_high, id_low)
in $KU.KvWriteBatch(batch, 95) end

(* What an update of a book's record deletes, from what it read; and the answer once it is written *)
fn _decide_delete (found: $KV.kv_lookup, id_high: Int, id_low: Int, answer: $P.resolver(book_deleted)): $KU.kv_writeback =
  case+ found of
  | ~$KV.KvUnreadable(cause) => let
      val () = $KV.kv_cause_free(cause)
      val () = $P.resolve<book_deleted>(answer, BookNotDeleted())
    in $KU.KvKeep() end
  | ~$KV.KvAbsent() => let
      val () = $P.resolve<book_deleted>(answer, BookDeleted())
    in $KU.KvKeep() end
  | ~$KV.KvFound(blob) => let
      val form = _form_of_blob(blob)
      val () = $BD.blob_free(blob)
    in
      case+ form of
      | NewerFormPresent() => let
          val () = $P.resolve<book_deleted>(answer, BookKeptForNewer())
        in $KU.KvKeep() end
      | NewerFormAbsent() => let
          val () = $P.resolve<book_deleted>(answer, BookDeleted())
        in _delete_batch(id_high, id_low) end
    end

(* An answer whose update did not commit is not the answer *)
fn _undeleted (answer: $P.promise(book_deleted, $P.Pending)): $P.promise(book_deleted, $P.Chained) =
  let
    (* not waited for: an update whose journal could not be replayed never answers *)
    val () = $P.finish<book_deleted>(answer, llam(_) => ())
  in $P.ret<book_deleted>(BookNotDeleted()) end

(* A book's record deleted, after it is read in the same transaction *)
#pub fun libstore_delete_book (id_high: Int, id_low: Int): $P.promise(book_deleted, $P.Chained)

implement libstore_delete_book (id_high, id_low) = let
  val key = libstore_book_key(id_high, id_low)
  val @(answer, resolver) = $P.create<book_deleted>()
  val @(key_frozen, key_bytes) = $A.freeze<byte>(key)
  val updating = $KU.kv_update(key_bytes, 27, llam(found) => _decide_delete(found, id_high, id_low, resolver))
  val () = release_bytes(key_frozen, key_bytes)
in
  $P.and_then<$KU.kv_updated><book_deleted>(updating, llam(updated) =>
    case+ updated of
    | ~$KU.KvUpdated() => $P.vow(answer)
    | ~$KU.KvKeptAsRead() => $P.vow(answer)
    | ~$KU.KvUpdateUnreadable(cause) => let val () = $KV.kv_cause_free(cause) in _undeleted(answer) end
    | ~$KU.KvNotUpdated(cause) => let val () = kv_stored_free(cause) in _undeleted(answer) end)
end

(* What saving the collections came to *)
#pub datavtype index_saved =
  | IndexSaved of ()
  | IndexRefused of (unusable)
  | IndexNotSaved of ()

#pub fun index_saved_free (saved: index_saved): void

implement index_saved_free (saved) =
  case+ saved of
  | ~IndexSaved() => ()
  | ~IndexRefused(_) => ()
  | ~IndexNotSaved() => ()

implement $P.dispose<index_saved>(saved) = index_saved_free(saved)

fn _index_bytes_of {collections:indexx}{version,least_version:int}{chunks:extras} (record: !indexrecord(collections, version, least_version, chunks)): record_bytes = let
  val (_ | list) = index_record_write(record)
  val (_ | count) = blist_len(list)
in
  if count <= 0 then let val () = blist_free(list) in NoRecordBytes() end
  else if count > 65536 then let val () = blist_free(list) in NoRecordBytes() end
  else let
    val bytes = blist_to_buffer(list, count)
    val () = blist_free(list)
  in RecordBytes(bytes, count) end
end

fn _decide_index {collections:indexx} (found: $KV.kv_lookup, mask: int, image: index_image(collections), answer: $P.resolver(index_saved)): $KU.kv_writeback =
  case+ found of
  | ~$KV.KvUnreadable(cause) => let
      val () = $KV.kv_cause_free(cause)
      val () = index_image_free(image)
      val () = $P.resolve<index_saved>(answer, IndexNotSaved())
    in $KU.KvKeep() end
  | ~$KV.KvAbsent() => let
      val record = index_record_new(image)
      val () = index_image_free(image)
    in
      case+ _index_bytes_of(record) of
      | ~RecordBytes(bytes, count) => let
          val () = index_record_free(record)
          val () = $P.resolve<index_saved>(answer, IndexSaved())
        in $KU.KvWrite(bytes, count) end
      | ~NoRecordBytes() => let
          val () = index_record_free(record)
          val () = $P.resolve<index_saved>(answer, IndexNotSaved())
        in $KU.KvKeep() end
    end
  | ~$KV.KvFound(blob) => let
      val size = $BD.blob_len(blob)
    in
      if size <= 0 then let
        val () = $BD.blob_free(blob)
        val () = index_image_free(image)
        val () = $P.resolve<index_saved>(answer, IndexRefused(UnusableDamaged()))
      in $KU.KvKeep() end
      else if size > 65536 then let
        val () = $BD.blob_free(blob)
        val () = index_image_free(image)
        val () = $P.resolve<index_saved>(answer, IndexRefused(UnusableDamaged()))
      in $KU.KvKeep() end
      else let
        val previous = $A.alloc<byte>(size)
        val () = $BD.blob_read(blob, 0, previous, size)
        val () = $BD.blob_free(blob)
        val list = blist_of_array(previous, 0, size)
        val (_ | read) = index_record_read(list)
      in
        case+ read of
        | ~IR_ok(record) => let
            val patched = index_record_patch(record, image, mask)
            val () = index_image_free(image)
            val () = $A.free<byte>(previous)
          in
            case+ _index_bytes_of(patched) of
            | ~RecordBytes(bytes, count) => let
                val () = index_record_free(patched)
                val () = $P.resolve<index_saved>(answer, IndexSaved())
              in $KU.KvWrite(bytes, count) end
            | ~NoRecordBytes() => let
                val () = index_record_free(patched)
                val () = $P.resolve<index_saved>(answer, IndexNotSaved())
              in $KU.KvKeep() end
          end
        | ~IR_loss(record, lost) => let
            val () = lostv_free(lost)
            val patched = index_record_patch(record, image, mask)
            val () = index_image_free(image)
          in
            case+ _index_bytes_of(patched) of
            | ~RecordBytes(bytes, count) => let
                val () = index_record_free(patched)
                val @(sum_high, sum_low) = _crc_of(previous, size)
                val damaged_key = _damaged_key(0, 0, sum_high, sum_low)
                val key = libstore_index_key()
                val batch_size = 7 + 39 + size + 7 + 13 + count
                val batch = $A.alloc<byte>(batch_size)
                val () = _put_operation(batch, 0, damaged_key, 39, previous, size)
                val () = _put_operation(batch, 7 + 39 + size, key, 13, bytes, count)
                val () = $A.free<byte>(damaged_key)
                val () = $A.free<byte>(key)
                val () = $A.free<byte>(previous)
                val () = $A.free<byte>(bytes)
                val () = $P.resolve<index_saved>(answer, IndexSaved())
              in $KU.KvWriteBatch(batch, batch_size) end
            | ~NoRecordBytes() => let
                val () = index_record_free(patched)
                val () = $A.free<byte>(previous)
                val () = $P.resolve<index_saved>(answer, IndexNotSaved())
              in $KU.KvKeep() end
          end
        | ~IR_notquire() => let
            val () = index_image_free(image)
            val () = $A.free<byte>(previous)
            val () = $P.resolve<index_saved>(answer, IndexRefused(UnusableNotQuire()))
          in $KU.KvKeep() end
        | ~IR_newer() => let
            val () = index_image_free(image)
            val () = $A.free<byte>(previous)
            val () = $P.resolve<index_saved>(answer, IndexRefused(UnusableNewer()))
          in $KU.KvKeep() end
        | ~IR_damaged() => let
            val () = index_image_free(image)
            val () = $A.free<byte>(previous)
            val () = $P.resolve<index_saved>(answer, IndexRefused(UnusableDamaged()))
          in $KU.KvKeep() end
      end
    end

fn _index_unsaved (answer: $P.promise(index_saved, $P.Pending)): $P.promise(index_saved, $P.Chained) =
  $P.and_then<index_saved><index_saved>(answer, llam(saved) => let
    val () = index_saved_free(saved)
  in $P.ret<index_saved>(IndexNotSaved()) end)

(* The groups of image in mask (see index_group_all) saved into the collections'
   record, as a book's are *)
#pub fun libstore_save_index {collections:indexx} (mask: int, image: !index_image(collections)): $P.promise(index_saved, $P.Chained)

implement libstore_save_index {collections} (mask, image) = let
  val key = libstore_index_key()
  val copy = index_image_copy(image)
  val @(answer, resolver) = $P.create<index_saved>()
  val @(key_frozen, key_bytes) = $A.freeze<byte>(key)
  val updating = $KU.kv_update(key_bytes, 13, llam(found) => _decide_index(found, mask, copy, resolver))
  val () = release_bytes(key_frozen, key_bytes)
in
  $P.and_then<$KU.kv_updated><index_saved>(updating, llam(updated) =>
    case+ updated of
    | ~$KU.KvUpdated() => $P.vow(answer)
    | ~$KU.KvKeptAsRead() => $P.vow(answer)
    | ~$KU.KvUpdateUnreadable(cause) => let val () = $KV.kv_cause_free(cause) in _index_unsaved(answer) end
    | ~$KU.KvNotUpdated(cause) => let val () = kv_stored_free(cause) in _index_unsaved(answer) end)
end


(* ============================================================
   Setting a record aside
   ============================================================ *)

(* What setting a record aside came to *)
#pub datatype aside_result =
  | AsideDone          (* its bytes are kept under library/damaged and the record is gone *)
  | AsideNotNeeded     (* it reads (or is not there): nothing was changed *)
  | AsideNewer         (* a newer Quire wrote it: the one kind never set aside, since it is not damaged *)
  | AsideFailed        (* it could not be read, kept or deleted: nothing was changed *)

implement $P.dispose<aside_result>(_) = ()

(* A record's bytes copied to its damaged key and the record deleted, both in
   the one transaction that read it: all of it or none of it. The copy is
   made before the key is deleted, in the batch's order. *)
fn _aside_writeback {previous_l,key_l:agz}{size:pos | size <= 900000}{key_n:pos | key_n < 65536}
  (previous: $A.arr(byte, previous_l, size), size: int size, id_high: int, id_low: int,
   key: $A.arr(byte, key_l, key_n), key_len: int key_n): $KU.kv_writeback = let
  val @(sum_high, sum_low) = _crc_of(previous, size)
  val damaged_key = _damaged_key(id_high, id_low, sum_high, sum_low)
  val batch_size = 7 + 39 + size + 3 + key_len
  val batch = $A.alloc<byte>(batch_size)
  val () = _put_operation(batch, 0, damaged_key, 39, previous, size)
  val delete_at = 7 + 39 + size
  val () = $A.write_byte(batch, delete_at, 2)
  val () = _put_u16(batch, delete_at + 1, key_len)
  val () = _put_bytes(batch, delete_at + 3, key, key_len)
  val () = $A.free<byte>(damaged_key)
  val () = $A.free<byte>(previous)
  val () = $A.free<byte>(key)
in $KU.KvWriteBatch(batch, batch_size) end

(* A record with no bytes has nothing to keep: only the key is deleted *)
fn _aside_empty {key_l:agz}{key_n:pos | key_n < 65536}
  (key: $A.arr(byte, key_l, key_n), key_len: int key_n): $KU.kv_writeback = let
  val batch_size = 3 + key_len
  val batch = $A.alloc<byte>(batch_size)
  val () = $A.write_byte(batch, 0, 2)
  val () = _put_u16(batch, 1, key_len)
  val () = _put_bytes(batch, 3, key, key_len)
  val () = $A.free<byte>(key)
in $KU.KvWriteBatch(batch, batch_size) end

fn _decide_aside_book (found: $KV.kv_lookup, id_high: Int, id_low: Int, answer: $P.resolver(aside_result)): $KU.kv_writeback =
  case+ found of
  | ~$KV.KvUnreadable(cause) => let
      val () = $KV.kv_cause_free(cause)
      val () = $P.resolve<aside_result>(answer, AsideFailed())
    in $KU.KvKeep() end
  | ~$KV.KvAbsent() => let
      val () = $P.resolve<aside_result>(answer, AsideNotNeeded())
    in $KU.KvKeep() end
  | ~$KV.KvFound(blob) => let
      val size = $BD.blob_len(blob)
    in
      if size <= 0 then let
        val () = $BD.blob_free(blob)
        val () = $P.resolve<aside_result>(answer, AsideDone())
      in _aside_empty(libstore_book_key(id_high, id_low), 27) end
      else if size > 900000 then let
        val () = $BD.blob_free(blob)
        val () = $P.resolve<aside_result>(answer, AsideFailed())
      in $KU.KvKeep() end
      else let
        val previous = $A.alloc<byte>(size)
        val () = $BD.blob_read(blob, 0, previous, size)
        val () = $BD.blob_free(blob)
      in
        case+ _read_book(previous, 0, size, id_high, id_low) of
        | ~WholeBook(_, _, image) => let
            val () = book_image_free(image)
            val () = $A.free<byte>(previous)
            val () = $P.resolve<aside_result>(answer, AsideNotNeeded())
          in $KU.KvKeep() end
        | ~LossyBook(_, _, image) => let
            val () = book_image_free(image)
            val () = $A.free<byte>(previous)
            val () = $P.resolve<aside_result>(answer, AsideNotNeeded())
          in $KU.KvKeep() end
        | ~EmptiedBook(_, _, image) => let
            val () = book_image_free(image)
            val () = $A.free<byte>(previous)
            val () = $P.resolve<aside_result>(answer, AsideNotNeeded())
          in $KU.KvKeep() end
        | ~UnusableBook(_, _, why) =>
          (case+ why of
           | UnusableNewer() => let
               val () = $A.free<byte>(previous)
               val () = $P.resolve<aside_result>(answer, AsideNewer())
             in $KU.KvKeep() end
           | UnusableDamaged() => let
               val () = $P.resolve<aside_result>(answer, AsideDone())
             in _aside_writeback(previous, size, id_high, id_low, libstore_book_key(id_high, id_low), 27) end
           | UnusableNotQuire() => let
               val () = $P.resolve<aside_result>(answer, AsideDone())
             in _aside_writeback(previous, size, id_high, id_low, libstore_book_key(id_high, id_low), 27) end)
      end
    end

fn _decide_aside_index (found: $KV.kv_lookup, answer: $P.resolver(aside_result)): $KU.kv_writeback =
  case+ found of
  | ~$KV.KvUnreadable(cause) => let
      val () = $KV.kv_cause_free(cause)
      val () = $P.resolve<aside_result>(answer, AsideFailed())
    in $KU.KvKeep() end
  | ~$KV.KvAbsent() => let
      val () = $P.resolve<aside_result>(answer, AsideNotNeeded())
    in $KU.KvKeep() end
  | ~$KV.KvFound(blob) => let
      val size = $BD.blob_len(blob)
    in
      if size <= 0 then let
        val () = $BD.blob_free(blob)
        val () = $P.resolve<aside_result>(answer, AsideDone())
      in _aside_empty(libstore_index_key(), 13) end
      else if size > 900000 then let
        val () = $BD.blob_free(blob)
        val () = $P.resolve<aside_result>(answer, AsideFailed())
      in $KU.KvKeep() end
      else let
        val previous = $A.alloc<byte>(size)
        val () = $BD.blob_read(blob, 0, previous, size)
        val () = $BD.blob_free(blob)
      in
        case+ _read_index(previous, 0, size) of
        | ~WholeIndex(image) => let
            val () = index_image_free(image)
            val () = $A.free<byte>(previous)
            val () = $P.resolve<aside_result>(answer, AsideNotNeeded())
          in $KU.KvKeep() end
        | ~LossyIndex(image) => let
            val () = index_image_free(image)
            val () = $A.free<byte>(previous)
            val () = $P.resolve<aside_result>(answer, AsideNotNeeded())
          in $KU.KvKeep() end
        | ~IndexNone() => let
            val () = $A.free<byte>(previous)
            val () = $P.resolve<aside_result>(answer, AsideNotNeeded())
          in $KU.KvKeep() end
        | ~UnusableIndex(why) =>
          (case+ why of
           | UnusableNewer() => let
               val () = $A.free<byte>(previous)
               val () = $P.resolve<aside_result>(answer, AsideNewer())
             in $KU.KvKeep() end
           | UnusableDamaged() => let
               val () = $P.resolve<aside_result>(answer, AsideDone())
             in _aside_writeback(previous, size, 0, 0, libstore_index_key(), 13) end
           | UnusableNotQuire() => let
               val () = $P.resolve<aside_result>(answer, AsideDone())
             in _aside_writeback(previous, size, 0, 0, libstore_index_key(), 13) end)
      end
    end

fn _aside_failed (answer: $P.promise(aside_result, $P.Pending)): $P.promise(aside_result, $P.Chained) =
  $P.and_then<aside_result><aside_result>(answer, llam(_) => $P.ret<aside_result>(AsideFailed()))

fn _aside_finished (updating: $P.promise($KU.kv_updated, $P.Chained), answer: $P.promise(aside_result, $P.Pending)): $P.promise(aside_result, $P.Chained) =
  $P.and_then<$KU.kv_updated><aside_result>(updating, llam(updated) =>
    case+ updated of
    | ~$KU.KvUpdated() => $P.vow(answer)
    | ~$KU.KvKeptAsRead() => $P.vow(answer)
    | ~$KU.KvUpdateUnreadable(cause) => let val () = $KV.kv_cause_free(cause) in _aside_failed(answer) end
    | ~$KU.KvNotUpdated(cause) => let val () = kv_stored_free(cause) in _aside_failed(answer) end)

(* A book's record that cannot be used set aside: when it is damaged or not
   Quire's, its bytes are copied to library/damaged/<id>/<crc> and the
   record deleted, in the one transaction that read it, so the book can be
   imported again. One a newer Quire wrote, one that reads and one that is
   not there are left as they are (the record is read again inside the
   transaction: what was believed of it before does not decide) *)
#pub fun libstore_set_aside_book (id_high: Int, id_low: Int): $P.promise(aside_result, $P.Chained)

implement libstore_set_aside_book (id_high, id_low) = let
  val key = libstore_book_key(id_high, id_low)
  val @(answer, resolver) = $P.create<aside_result>()
  val @(key_frozen, key_bytes) = $A.freeze<byte>(key)
  val updating = $KU.kv_update(key_bytes, 27, llam(found) => _decide_aside_book(found, id_high, id_low, resolver))
  val () = release_bytes(key_frozen, key_bytes)
in _aside_finished(updating, answer) end

(* The same for the collections' record *)
#pub fun libstore_set_aside_index (): $P.promise(aside_result, $P.Chained)

implement libstore_set_aside_index () = let
  val key = libstore_index_key()
  val @(answer, resolver) = $P.create<aside_result>()
  val @(key_frozen, key_bytes) = $A.freeze<byte>(key)
  val updating = $KU.kv_update(key_bytes, 13, llam(found) => _decide_aside_index(found, resolver))
  val () = release_bytes(key_frozen, key_bytes)
in _aside_finished(updating, answer) end


(* ============================================================
   Writing the whole library at once (the conversion)
   ============================================================ *)

(* The puts of a batch, to be written all or none *)
#pub datavtype batch(int) =
  | BatchNone(0) of ()
  | {key_l,value_l:agz}{key_n:pos | key_n < 65536}{value_n:pos | value_n <= 65536}{count:nat}
    BatchSome(count + 1) of ($A.arr(byte, key_l, key_n), int key_n, $A.arr(byte, value_l, value_n), int value_n, batch(count))

(* A put of the book's record added to a batch; the batch as it was when the
   record would not fit *)
#pub fun batch_add_book {count:nat}{contents:bookx} (batch: batch(count), id_high: Int, id_low: Int, image: !book_image(contents))
  : [more:nat] batch(more)

implement batch_add_book {count}{contents} (batch, id_high, id_low, image) = let
  val record = _record_gated(book_record_new(image))
in
  case+ _bytes_of_record(record) of
  | ~RecordBytes(bytes, size) => let
      val () = book_record_free(record)
      val key = libstore_book_key(id_high, id_low)
    in BatchSome(key, 27, bytes, size, batch) end
  | ~NoRecordBytes() => let val () = book_record_free(record) in batch end
end

(* The same for the collections' record *)
#pub fun batch_add_index {count:nat}{collections:indexx} (batch: batch(count), image: !index_image(collections)): [more:nat] batch(more)

implement batch_add_index {count}{collections} (batch, image) = let
  val record = index_record_new(image)
in
  case+ _index_bytes_of(record) of
  | ~RecordBytes(bytes, size) => let
      val () = index_record_free(record)
      val key = libstore_index_key()
    in BatchSome(key, 13, bytes, size, batch) end
  | ~NoRecordBytes() => let val () = index_record_free(record) in batch end
end

(* The bytes of a batch's operations *)
fun _batch_size {count:nat} .<count>. (batch: !batch(count)): [size:nat] int size =
  case+ batch of
  | BatchNone() => 0
  | BatchSome(_, key_size, _, value_size, rest) => 7 + key_size + value_size + _batch_size(rest)

fun _batch_fill {l:agz}{owner:addr}{n:nat}{count:nat}{at:nat | at <= n} .<count>.
  (out: !$A.arrx(byte, l, n, owner), size: int n, at: int at, batch: !batch(count)): void =
  case+ batch of
  | BatchNone() => ()
  | BatchSome(key, key_size, value, value_size, rest) =>
    if at + 7 + key_size + value_size > size then ()
    else let
      val () = _put_operation(out, at, key, key_size, value, value_size)
    in _batch_fill(out, size, at + 7 + key_size + value_size, rest) end

#pub fun batch_free {count:nat} (batch: batch(count)): void

implement batch_free {count} (batch) = let
  fun free_each {count:nat} .<count>. (batch: batch(count)): void =
    case+ batch of
    | ~BatchNone() => ()
    | ~BatchSome(key, _, value, _, rest) => let
        val () = $A.free<byte>(key)
        val () = $A.free<byte>(value)
      in free_each(rest) end
in free_each(batch) end

(* A batch written, all of it or none (one transaction in a browser, the journal in the app: keyword kv-journal): kept,
   or why not (kv_written_of). No promise of bridge's kv_stored is made here (quire#1151: its disposer is not seen from quire) *)
#pub fun batch_commit {count:nat} (batch: batch(count)): $P.promise(kv_written, $P.Chained)

implement $P.dispose<kv_written>(written) = kv_written_free(written)

fn _not_kept {n:pos | n < 256} (why: string n): $P.promise(kv_written, $P.Chained) =
  $P.ret<kv_written>(KvNotKept(FailureFound(KindUnexpected(), unexpected_literal(why))))

implement batch_commit {count} (batch) = let
  val size = _batch_size(batch)
in
  if size <= 0 then let val () = batch_free(batch) in $P.ret<kv_written>(KvKept()) end
  else if size > 268435456 then let val () = batch_free(batch) in _not_kept("the batch is larger than 256 MiB") end
  else (case+ piece_new(size) of
    | ~NoPiece() => let val () = batch_free(batch) in _not_kept("no memory for the batch") end
    | ~Piece(owner, out) => let
        val () = _batch_fill(out, size, 0, batch)
        val () = batch_free(batch)
        val @(out_frozen, out_bytes) = $A.freeze<byte>(out)
        val stored = $KV.kv_write_all(out_bytes, size)
        val () = $A.drop<byte>(out_frozen, out_bytes)
        val () = piece_free(owner, $A.thaw<byte>(out_frozen))
      in $P.and_then<$KV.kv_stored><kv_written>(stored, llam(written) => $P.ret<kv_written>(kv_written_of(written))) end)
end

end
