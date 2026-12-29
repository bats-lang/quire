(* outside_chain -- a book's bytes from outside the program to the renderer, with OUTSIDE_READ (keyword: outside-chain).
   The fetch of a catalogue body, and a decompressed entry, are read as cells of outside bytes and given
   to text_proved's take_text_outside_sum. Additive: the old chain stays beside it until its dependents move. *)

#target wasm begin

#include "share/atspre_staload.hats"

#use array as A
#use promise as P
#use zip as Z
#use xml-tree as X
#use result as R
#use str as S

staload "book.sats"
staload "ui.sats"
staload "book_tags.sats"
staload "text_proved.sats"
staload "crc.sats"
staload BD = "wasm.bats-packages.dev/bridge/src/decompress.sats"
staload IDB = "wasm.bats-packages.dev/bridge/src/idb.sats"
staload DB = "wasm.bats-packages.dev/dom/src/book.sats"
staload BO = "wasm.bats-packages.dev/bridge/src/outside.sats"
staload SF = "wasm.bats-packages.dev/bridge/src/store_file.sats"
staload SO = "wasm.bats-packages.dev/bridge/src/store_outside.sats"
staload BAPP = "wasm.bats-packages.dev/bridge/src/app.sats"
staload CB = "css/src/book.sats"
#use css as C

(* An entry's text from the browser's decompression: its cells are outside bytes, with their proofs (keyword: outside-chain) *)
#pub datavtype outside_text =
  | {cs:$A.cells} OutsideText of (outside_taken(cs))
  | OutsideTextNone of ()

(* The entry's decompressed bytes read as outside cells, checked against the sum the archive states, and taken as text; none
   when the decompression failed, the entry is empty or over 1 MiB, or the sum is not the entry's *)
#pub fn take_outside_text_sum (inflated: $BO.decompressed_outside, sum: entry_sum): outside_text

implement take_outside_text_sum (inflated, sum) =
  case+ inflated of
  | ~$BO.DecompressFailedOutside() => let
      val () = (case+ sum of ~SumKnown(_, _) => () | ~SumUnknown() => ())
    in OutsideTextNone() end
  | ~$BO.DecompressedOutside(blob) => let
      val n = $BO.blob_len_outside(blob)
    in
      if n <= 0 then let
        val () = $BO.blob_free_outside(blob)
        val () = (case+ sum of ~SumKnown(_, _) => () | ~SumUnknown() => ())
      in OutsideTextNone() end
      else if n > 1048576 then let
        val () = $BO.blob_free_outside(blob)
        val () = (case+ sum of ~SumKnown(_, _) => () | ~SumUnknown() => ())
      in OutsideTextNone() end
      else let
        val out = $A.alloc<byte>(n)
        val (read, length, lent | cells) = $BO.blob_read_outside(blob, out, n)
        val () = $BO.blob_free_outside(blob)
      in
        case+ sum of
        | ~SumUnknown() => let
            val () = $A.free<byte>($A.barr_to_arrx(lent | cells))
          in OutsideTextNone() end
        | ~SumKnown(want_high, want_low) => let
            val @(back, taken) = take_text_outside_sum(read, length | cells, n, want_high, want_low)
            val () = $A.free<byte>($A.barr_to_arrx(lent | back))
          in OutsideText(taken) end
      end
    end

(* An outside text not wanted *)
#pub fn outside_text_free (text: outside_text): void

implement outside_text_free (text) =
  case+ text of
  | ~OutsideText(taken) => outside_taken_free(taken)
  | ~OutsideTextNone() => ()

(* A promise of an outside text nobody took frees it (the orphan rule: outside_text is this package's own type) *)
implement $P.dispose<outside_text>(text) = outside_text_free(text)

(* A fetched body (a catalogue's book) held by JS as a file of outside bytes: the blob read as cells, which file_store_outside
   takes with their proof; none when it is empty or over 1 MiB *)
#pub datavtype outside_file =
  | {n:nat} OutsideFile of ($BO.infile_outside(n))
  | OutsideFileNone of ()

#pub fn outside_file_of_fetched (got: $BO.fetched_outside): outside_file

implement outside_file_of_fetched (got) =
  case+ got of
  | ~$BO.NotFetchedOutside() => OutsideFileNone()
  | ~$BO.FetchedOutside(blob) => let
      val n = $BO.blob_len_outside(blob)
    in
      if n <= 0 then let val () = $BO.blob_free_outside(blob) in OutsideFileNone() end
      else if n > 1048576 then let val () = $BO.blob_free_outside(blob) in OutsideFileNone() end
      else let
        val out = $A.alloc<byte>(n)
        val (read, length, lent | cells) = $BO.blob_read_outside(blob, out, n)
        val () = $BO.blob_free_outside(blob)
        val @(frozen, view) = $A.barr_freeze(cells)
        val file = $BO.file_store_outside(read | view, n)
        val () = $A.cborrow_drop(frozen, view)
        val () = $A.free<byte>($A.barr_to_arrx(lent | $A.barr_thaw(frozen)))
      in OutsideFile(file) end
    end

(* The file given back *)
#pub fn outside_file_free (file: outside_file): void

implement outside_file_free (file) =
  case+ file of
  | ~OutsideFile(held) => $BO.file_close_outside(held)
  | ~OutsideFileNone() => ()

implement $P.dispose<outside_file>(file) = outside_file_free(file)


(* ===== the open book's outside copy (keyword: outside-chain) ===== *)

(* The picked, dropped or stored file of the book in hand, as outside bytes: held by JS in its own table (not the book cell's file) *)
datavtype outside_slot =
  | {n:nat} OutsideHeld of ($BO.infile_outside(n), int n)
  | OutsideEmpty of ()

val _slot = ref<outside_slot>(OutsideEmpty())

fn _slot_take (): outside_slot = let
  var held: outside_slot = OutsideEmpty()
  val () = ref_exch_elt<outside_slot>(_slot, held)
in held end

(* Puts held in the slot; what was there is closed *)
fn _slot_replace (held: outside_slot): void = let
  var previous: outside_slot = held
  val () = ref_exch_elt<outside_slot>(_slot, previous)
in
  case+ previous of
  | ~OutsideHeld(old, _) => $BO.file_close_outside(old)
  | ~OutsideEmpty() => ()
end

fn _slot_set {n:nat} (file: $BO.infile_outside(n)): void = let
  val size = $BO.file_size_outside(file)
in _slot_replace(OutsideHeld(file, size)) end

(* No book's file in the slot: a book that has no outside copy must not be read from another's (keyword: outside-chain) *)
#pub fn outside_slot_clear (): void

implement outside_slot_clear () = _slot_replace(OutsideEmpty())

(* The outside copy of the book being opened put in the slot; none leaves no book's there *)
#pub fn outside_slot_put (file: outside_file): void

implement outside_slot_put (file) =
  case+ file of
  | ~OutsideFile(held) => _slot_set(held)
  | ~OutsideFileNone() => outside_slot_clear()

fn _after_open (opened: $BO.opened_outside): bool =
  case+ opened of
  | ~$BO.OpenedOutside(file) => let val () = _slot_set(file) in true end
  | ~$BO.NotOpenedOutside() => let val () = _slot_replace(OutsideEmpty()) in false end
  | ~$BO.OpenFailedOutside() => let val () = _slot_replace(OutsideEmpty()) in false end

(* The file the reader picked (kind 0: the import input, 1: the empty library's input) or dropped (kind 2 and over), file_index of
   them, opened as outside bytes into the slot: whether it was *)
#pub fn outside_book_pick (kind: int, file_index: int): $P.promise(bool, $P.Chained)

implement outside_book_pick (kind, file_index) =
  if kind >= 2 then
    $P.and_then<$BO.opened_outside><bool>($BO.dropped_open_at_outside(file_index), llam(opened) => $P.ret<bool>(_after_open(opened)))
  else if kind = 1 then let
    val input_id = $A.alloc<byte>(17)
    val () = $A.write_text(input_id, 0, $A.text_lit("empty-import-file"), 17)
    val @(id_frozen, id_bytes) = $A.freeze<byte>(input_id)
    val opening = $BO.file_open_at_outside(id_bytes, 17, file_index)
    val () = $A.drop<byte>(id_frozen, id_bytes)
    val () = $A.free<byte>($A.thaw<byte>(id_frozen))
  in $P.and_then<$BO.opened_outside><bool>(opening, llam(opened) => $P.ret<bool>(_after_open(opened))) end
  else let
    val input_id = $A.alloc<byte>(11)
    val () = $A.write_text(input_id, 0, $A.text_lit("import-file"), 11)
    val @(id_frozen, id_bytes) = $A.freeze<byte>(input_id)
    val opening = $BO.file_open_at_outside(id_bytes, 11, file_index)
    val () = $A.drop<byte>(id_frozen, id_bytes)
    val () = $A.free<byte>($A.thaw<byte>(id_frozen))
  in $P.and_then<$BO.opened_outside><bool>(opening, llam(opened) => $P.ret<bool>(_after_open(opened))) end

(* Whether the slot's file was stored: in the app the outside file of the app's own files, in a browser the second
   IndexedDB database (a type of this package's own, so a promise of it is disposed here, not by an implement for
   bridge's answers) *)
#pub datatype outside_put =
  | OutsidePutStored of ()
  | OutsidePutNot of ()

implement $P.dispose<outside_put>(_) = ()

(* What the plugin said with an answer of the outside store, freed: bridge's own disposer is not seen from here, so
   each constructor is named (keyword: outside-copy, quire#1474) *)
fn _outside_said_free (said: $R.option([n:nat] $BD.dblob(n))): void =
  case+ said of
  | ~$R.some(blob) => $BD.blob_free(blob)
  | ~$R.none() => ()

(* A write of the outside store as an outside_put: written whole and renamed, or not kept (what was said is freed: a
   copy that is not kept leaves the book without book styles, which is not the book's failure) *)
fn _put_of_write (answer: $SF.store_write_answer): outside_put =
  case+ answer of
  | ~$SF.StoreWriteDone() => OutsidePutStored()
  | ~$SF.StoreWriteNotHere() => OutsidePutNot()
  | ~$SF.StoreWriteRejected(said) => let val () = _outside_said_free(said) in OutsidePutNot() end
  | ~$SF.StoreRenameRejected(said) => let val () = _outside_said_free(said) in OutsidePutNot() end
  | ~$SF.StoreWriteThrown(said) => let val () = _outside_said_free(said) in OutsidePutNot() end
  | ~$SF.StoreWriteUnexpected(_) => OutsidePutNot()

fn _delete_answer_free (answer: $SF.store_delete_answer): void =
  case+ answer of
  | ~$SF.StoreDeleteDone() => ()
  | ~$SF.StoreDeleteNone() => ()
  | ~$SF.StoreDeleteNotHere() => ()
  | ~$SF.StoreDeleteRejected(said) => _outside_said_free(said)
  | ~$SF.StoreDeleteThrown(said) => _outside_said_free(said)
  | ~$SF.StoreDeleteUnexpected(_) => ()

(* The file stored under key: in the app the outside file of the app's own files, which the WebView's eviction of
   IndexedDB does not reach (keyword: outside-copy, quire#1474); in a browser the second IndexedDB database, as before *)
fn _file_put {key_loc:agz}{key_size:pos}{n:nat}
  (key: !$A.borrow(byte, key_loc, key_size), key_size: int key_size, file: !$BO.infile_outside(n)): $P.promise(outside_put, $P.Chained) =
  if $BAPP.is_native_platform() then
    $P.and_then<$SF.store_write_answer><outside_put>($SO.store_file_write_outside(key, key_size, file), llam(answer) =>
      $P.ret<outside_put>(_put_of_write(answer)))
  else
    $P.and_then<$IDB.stored><outside_put>($BO.file_idb_put_outside(key, key_size, file), llam(status) =>
      case+ status of
      | $IDB.Stored() => $P.ret<outside_put>(OutsidePutStored())
      | $IDB.NotStored() => $P.ret<outside_put>(OutsidePutNot()))

(* The slot's file stored under key, where the outside copy is kept (keyword: outside-copy) *)
#pub fn outside_book_put {key_loc:agz}{key_size:pos}
  (key: !$A.borrow(byte, key_loc, key_size), key_size: int key_size): $P.promise(outside_put, $P.Chained)

implement outside_book_put (key, key_size) = let
  val held = _slot_take()
in
  case+ held of
  | @OutsideHeld(file, _) => let
      val stored = _file_put(key, key_size, file)
      prval () = fold@(held)
      val () = _slot_replace(held)
    in stored end
  | ~OutsideEmpty() => $P.ret<outside_put>(OutsidePutNot())
end

(* The file found under key in the second IndexedDB database, or none *)
fn _idb_get {key_loc:agz}{key_size:pos}
  (key: !$A.borrow(byte, key_loc, key_size), key_size: int key_size): $P.promise(outside_file, $P.Chained) =
  $P.and_then<$BO.file_lookup_outside><outside_file>($BO.file_idb_get_outside(key, key_size), llam(found) =>
    case+ found of
    | ~$BO.FoundOutside(file) => $P.ret<outside_file>(OutsideFile(file))
    | ~$BO.NotFoundOutside() => $P.ret<outside_file>(OutsideFileNone())
    | ~$BO.LookupFailedOutside() => $P.ret<outside_file>(OutsideFileNone()))

(* The outside copy an app of before kept in the second IndexedDB database under the key, or none: found there,
   it is copied to the app's outside file of the key (keyword: outside-copy, quire#1474). A copy that is not kept leaves
   the copy where it was, and is made again at the next read *)
fn _idb_get_copied {lk:agz}{nk:pos} (key: $A.arr(byte, lk, nk), nk: int nk): $P.promise(outside_file, $P.Chained) = let
  val @(key_frozen, key_bytes) = $A.freeze<byte>(key)
  val reading = $BO.file_idb_get_outside(key_bytes, nk)
  val () = $A.drop<byte>(key_frozen, key_bytes)
  val key = $A.thaw<byte>(key_frozen)
in
  $P.and_then<$BO.file_lookup_outside><outside_file>(reading, llam(found) =>
    case+ found of
    | ~$BO.FoundOutside(file) => let
        val @(key_frozen, key_bytes) = $A.freeze<byte>(key)
        (* the bytes are read when the call is made (the store's queue), so the file is answered at once *)
        val copying = $SO.store_file_write_outside(key_bytes, nk, file)
        val () = $A.drop<byte>(key_frozen, key_bytes)
        val () = $A.free<byte>($A.thaw<byte>(key_frozen))
        (* ignored: the copy is read from IndexedDB either way, and a read copies it again *)
        val () = $P.finish<$SF.store_write_answer>(copying, llam(answer) => let val _ = _put_of_write(answer) in () end)
      in $P.ret<outside_file>(OutsideFile(file)) end
    | ~$BO.NotFoundOutside() => let
        val () = $A.free<byte>(key)
      in $P.ret<outside_file>(OutsideFileNone()) end
    | ~$BO.LookupFailedOutside() => let
        val () = $A.free<byte>(key)
      in $P.ret<outside_file>(OutsideFileNone()) end)
end

(* The outside copy in the app: the app's outside file, else the copy an app of before kept in IndexedDB. A read that
   fails leaves the book without book styles, as a book of the old library has none, so it is said by no failure *)
fn _app_get {lk:agz}{nk:pos | nk <= 1048576} (key: !$A.borrow(byte, lk, nk), nk: int nk): $P.promise(outside_file, $P.Chained) = let
  val reading = $SO.store_file_read_outside(key, nk)
  val kept_key = $A.alloc<byte>(nk)
  val () = $S.copy_from_borrow(key, 0, nk, kept_key, 0, nk, nk)
in
  $P.and_then<$SO.store_read_outside_answer><outside_file>(reading, llam(answer) =>
    case+ answer of
    | ~$SO.StoreReadFoundOutside(file) => let
        val () = $A.free<byte>(kept_key)
      in $P.ret<outside_file>(OutsideFile(file)) end
    | ~$SO.StoreReadNoneOutside() => _idb_get_copied(kept_key, nk)
    | ~$SO.StoreReadNotHereOutside() => let
        val () = $A.free<byte>(kept_key)
      in $P.ret<outside_file>(OutsideFileNone()) end
    | ~$SO.StoreReadRejectedOutside(said) => let
        val () = _outside_said_free(said)
        val () = $A.free<byte>(kept_key)
      in $P.ret<outside_file>(OutsideFileNone()) end
    | ~$SO.StoreReadThrownOutside(said) => let
        val () = _outside_said_free(said)
        val () = $A.free<byte>(kept_key)
      in $P.ret<outside_file>(OutsideFileNone()) end
    | ~$SO.StoreReadUnexpectedOutside(_) => let
        val () = $A.free<byte>(kept_key)
      in $P.ret<outside_file>(OutsideFileNone()) end)
end

(* The file stored under key, or none: the slot is not set by the end of the read, which another book's may have been set since
   (outside_slot_put; keyword: outside-copy, load-superseded) *)
#pub fn outside_book_get {key_loc:agz}{key_size:pos | key_size <= 1048576}
  (key: !$A.borrow(byte, key_loc, key_size), key_size: int key_size): $P.promise(outside_file, $P.Chained)

implement outside_book_get (key, key_size) =
  if $BAPP.is_native_platform() then _app_get(key, key_size)
  else _idb_get(key, key_size)

(* Deletes the outside copy under key where it is kept, and in the app the copy an app of before kept in IndexedDB
   under it, so that copy is not read in its place (keyword: outside-copy) *)
#pub fn outside_book_delete {key_loc:agz}{key_size:pos}
  (key: !$A.borrow(byte, key_loc, key_size), key_size: int key_size): void

implement outside_book_delete (key, key_size) = let
  (* ignored: a delete that fails leaves bytes nothing reads *)
  val () = $P.finish<$IDB.stored>($BO.file_idb_delete_outside(key, key_size), llam(_) => ())
in
  if $BAPP.is_native_platform() then
    $P.finish<$SF.store_delete_answer>($SO.store_file_delete_outside(key, key_size), llam(answer) => _delete_answer_free(answer))
  else ()
end

(* An entry of the file in the slot, [offset, offset + size) of it, read as outside cells, decompressed by the browser when method says
   and taken as text against the sum (want_high, want_low); none when there is no slot file of file_size bytes, or the entry is over 1 MiB *)
fn _chapter_read {n:nat}{f:nat}{k:pos | f + k <= n; k <= 1048576}
  (file: !$BO.infile_outside(n), offset: int f, size: int k, stored: bool, want_high: int, want_low: int)
  : $P.promise(outside_text, $P.Chained) = let
  val out = $A.alloc<byte>(size)
  val (read, length, lent | cells) = $BO.file_read_outside(file, offset, out, size)
in
  if stored then let
    val @(back, taken) = take_text_outside_sum(read, length | cells, size, want_high, want_low)
    val () = $A.free<byte>($A.barr_to_arrx(lent | back))
  in $P.ret<outside_text>(OutsideText(taken)) end
  else let
    val @(frozen, view) = $A.barr_freeze(cells)
    val deciding = $BO.decompress_outside(read | view, size, $BD.DeflateRaw())
    val () = $A.cborrow_drop(frozen, view)
    val () = $A.free<byte>($A.barr_to_arrx(lent | $A.barr_thaw(frozen)))
  in
    $P.and_then<$BO.decompressed_outside><outside_text>(deciding, llam(inflated) =>
      $P.ret<outside_text>(take_outside_text_sum(inflated, SumKnown(want_high, want_low))))
  end
end

#pub fn outside_chapter_text {f,k:int}
  (file_size: int, offset: int f, size: int k, method: $Z.compression, want_high: int, want_low: int): $P.promise(outside_text, $P.Chained)

implement outside_chapter_text {f,k} (file_size, offset, size, method, want_high, want_low) = let
  val held = _slot_take()
in
  case+ held of
  | @OutsideHeld(file, held_size) =>
    if held_size = file_size then
      (if offset >= 0 then
        (if size > 0 then
          (if size <= 1048576 then
            (if offset + size <= held_size then let
               val stored = (case+ method of $Z.Stored() => true | $Z.Deflated() => false)
               val got = _chapter_read(file, offset, size, stored, want_high, want_low)
               prval () = fold@(held)
               val () = _slot_replace(held)
             in got end
             else let prval () = fold@(held); val () = _slot_replace(held) in $P.ret<outside_text>(OutsideTextNone()) end)
           else let prval () = fold@(held); val () = _slot_replace(held) in $P.ret<outside_text>(OutsideTextNone()) end)
         else let prval () = fold@(held); val () = _slot_replace(held) in $P.ret<outside_text>(OutsideTextNone()) end)
       else let prval () = fold@(held); val () = _slot_replace(held) in $P.ret<outside_text>(OutsideTextNone()) end)
    else let prval () = fold@(held); val () = _slot_replace(held) in $P.ret<outside_text>(OutsideTextNone()) end
  | ~OutsideEmpty() => $P.ret<outside_text>(OutsideTextNone())
end


(* ===== the book's container (keyword: book container) ===== *)

(* Where the root tag of the document in the cells is, scanning from i *)
datavtype root_found(cs: $A.cells) =
  | {o:nat} RootFound(cs) of ($DB.ROOT_TAG(cs, o) | int o)
  | RootNone(cs) of ()

fun _find_root {l:agz}{n:pos}{cs:$A.cells}{i:nat | i <= n} .<n - i>.
  (src: !$A.cborrow(l, n, cs), n: int n, i: int i): root_found(cs) =
  if i >= n then RootNone()
  else let
    val (found_tag | found) = $DB.book_root_scan(src, n, i)
  in
    if found then let
      prval $DB.ROOT_TAG_yes(tag) = found_tag
    in RootFound(tag | i) end
    else _find_root(src, n, i + 1)
  end

(* The chapter's container and its document, held while the walk of the chapter makes its elements, with its layout:
   1 reflowed, 2 a fixed page (keyword: book container, book fixed) *)
datavtype book_sink =
  | BookSinkNone of ()
  | {g:int | g == 1 || g == 2} BookSinkOpen of ($DB.book_document(g), $DB.book_container(g), int g)

(* The layout of a chapter whose page is fixed or reflowed *)
fn _layout_of (fixed: bool): [g:int | g == 1 || g == 2] int g = if fixed then 2 else 1

(* The id of the element the container is made in: the page, or a fixed page's box *)
fn _parent_id (fixed: bool): [l:agz][id_len:pos | id_len <= 16] @($A.arr(byte, l, id_len), int id_len) =
  if fixed then let
    val box_id = $A.alloc<byte>(8)
    val () = $A.write_text(box_id, 0, $A.text_lit("page-box"), 8)
  in @(box_id, 8) end
  else let
    val page_id = $A.alloc<byte>(4)
    val () = $A.write_text(page_id, 0, $A.text_lit("page"), 4)
  in @(page_id, 4) end

val _sink = ref<book_sink>(BookSinkNone())

fn _sink_take (): book_sink = let
  var held: book_sink = BookSinkNone()
  val () = ref_exch_elt<book_sink>(_sink, held)
in held end

(* Puts held in the sink; what was there is closed *)
fn _sink_put (held: book_sink): void = let
  var previous: book_sink = held
  val () = ref_exch_elt<book_sink>(_sink, previous)
in
  case+ previous of
  | ~BookSinkOpen(doc, container, _) => let
      val () = $DB.close_book_container(container)
    in $DB.close_book_document(doc) end
  | ~BookSinkNone() => ()
end

(* The container of the chapter, as a child of the page (a fixed page's box when fixed), made from the outside cells; false when the
   document has no root tag or the bridge refuses the id (the chapter is then rendered as an app's, with no container) *)
#pub fn outside_sink_open {l:agz}{n:pos}{cs:$A.cells}
  (from: $BO.OUTSIDE_READ(cs) | src: !$A.cborrow(l, n, cs), n: int n, fixed: bool): bool

implement outside_sink_open {l}{n}{cs} (from | src, n, fixed) =
  case+ _find_root(src, n, 0) of
  | ~RootNone() => false
  | ~RootFound(tag | at) => let
      val layout = _layout_of(fixed)
      val doc = $DB.open_book_document(layout)
      val @(parent, parent_len) = _parent_id(fixed)
      val @(parent_frozen, parent_bytes) = $A.freeze<byte>(parent)
      val name = $A.alloc<byte>(14)
      val () = $A.write_text(name, 0, $A.text_lit("book-container"), 14)
      val @(name_frozen, name_bytes) = $A.freeze<byte>(name)
      val made = $DB.add_book_container(from, tag | doc, src, at, parent_bytes, parent_len, name_bytes, 14)
      val () = $A.drop<byte>(parent_frozen, parent_bytes)
      val () = $A.free<byte>($A.thaw<byte>(parent_frozen))
      val () = $A.drop<byte>(name_frozen, name_bytes)
      val () = $A.free<byte>($A.thaw<byte>(name_frozen))
    in
      case+ made of
      | ~$DB.BookContainerMade(container) => let
          val () = $DB.close_book_document(doc)
          val doc = $DB.open_book_document(layout)
          val () = _sink_put(BookSinkOpen(doc, container, layout))
        in true end
      | ~$DB.BookContainerRefused() => let
          val () = $DB.close_book_document(doc)
        in false end
    end

(* A book element of the tag, made at once in the open container (keyword: book stream order); false when there is no container *)
fn _sink_add {l:agz}{n:pos}{cs:$A.cells}{li:agz}{ni:pos | ni <= 1024}{lp:agz}{np:pos | np <= 1024}{o,k:nat | o + k <= n; k <= 255}
  (from: $BO.OUTSIDE_READ(cs) | src: !$A.cborrow(l, n, cs),
   id: !$A.borrow(byte, li, ni), id_len: int ni, parent: !$A.borrow(byte, lp, np), parent_len: int np,
   tag: $DB.book_tag, name_offset: int o, name_len: int k): bool =
  case+ _sink_take() of
  | ~BookSinkNone() => false
  | ~BookSinkOpen(doc, container, layout) => let
      val () = $DB.add_book_element(from | doc, container, id, id_len, parent, parent_len, tag, src, name_offset, name_len)
      (* the stream is applied now, so the ordinary operations that follow (text, attributes, urls, spans) find the element:
         the two streams are flushed on their own and the ordinary one would otherwise run first (keyword: book stream order) *)
      val () = $DB.close_book_document(doc)
      val doc = $DB.open_book_document(layout)
      val () = _sink_put(BookSinkOpen(doc, container, layout))
    in true end

(* A book element of the open container, named by the book's own name (data-book-element); an image whatever its name when as_image
   (an inline svg is drawn as one); false when there is no container *)
#pub fn outside_sink_element {l:agz}{n:pos}{cs:$A.cells}{li:agz}{ni:pos | ni <= 1024}{lp:agz}{np:pos | np <= 1024}{o,k:nat | o + k <= n; k <= 255}
  (from: $BO.OUTSIDE_READ(cs) | src: !$A.cborrow(l, n, cs),
   id: !$A.borrow(byte, li, ni), id_len: int ni, parent: !$A.borrow(byte, lp, np), parent_len: int np,
   as_image: bool, name_offset: int o, name_len: int k): bool

implement outside_sink_element {l}{n}{cs}{li}{ni}{lp}{np}{o,k} (from | src, id, id_len, parent, parent_len, as_image, name_offset, name_len) = let
  val tag = (if as_image then $DB.BookTagImg()
    else (case+ book_tag_of(src, name_offset, name_len) of
      | ~TagFound(found) => found
      | ~TagNone() => $DB.BookTagSpan())): $DB.book_tag
in _sink_add(from | src, id, id_len, parent, parent_len, tag, name_offset, name_len) end

(* The body of the document, a block (div) element of the open container named by the document's own name (keyword: book body);
   false when there is no container *)
#pub fn outside_sink_body {l:agz}{n:pos}{cs:$A.cells}{li:agz}{ni:pos | ni <= 1024}{lp:agz}{np:pos | np <= 1024}{o,k:nat | o + k <= n; k <= 255}
  (from: $BO.OUTSIDE_READ(cs) | src: !$A.cborrow(l, n, cs),
   id: !$A.borrow(byte, li, ni), id_len: int ni, parent: !$A.borrow(byte, lp, np), parent_len: int np,
   name_offset: int o, name_len: int k): bool

implement outside_sink_body {l}{n}{cs}{li}{ni}{lp}{np}{o,k} (from | src, id, id_len, parent, parent_len, name_offset, name_len) =
  _sink_add(from | src, id, id_len, parent, parent_len, $DB.BookTagDiv(), name_offset, name_len)

(* The class names (kind 1), id (2) or epub:type (3) of a book element of the open container, from the text of the chapter (keyword: book names);
   false when there is no container *)
#pub fn outside_sink_names {l:agz}{n:pos}{cs:$A.cells}{li:agz}{ni:pos | ni <= 1024}{kind:int | 1 <= kind; kind <= 3}{o,k:nat | o + k <= n; k <= 65535}
  (from: $BO.OUTSIDE_READ(cs) | src: !$A.cborrow(l, n, cs), id: !$A.borrow(byte, li, ni), id_len: int ni,
   kind: int kind, off: int o, len: int k): bool

implement outside_sink_names {l}{n}{cs}{li}{ni}{kind}{o,k} (from | src, id, id_len, kind, off, len) =
  case+ _sink_take() of
  | ~BookSinkNone() => false
  | ~BookSinkOpen(doc, container, layout) => let
      val () = $DB.set_book_names(from | doc, container, id, id_len, kind, src, off, len)
      val () = $DB.close_book_document(doc)
      val doc = $DB.open_book_document(layout)
      val () = _sink_put(BookSinkOpen(doc, container, layout))
    in true end

(* The inline style of a book element of the open container, the declarations of src[off, off + len) read by css in the grammar of
   the container's layout (opcode 15, keyword: book style); false when there is no container. The element's fonts are the
   generic families: the sheets' faces are read after the chapter's walk *)
#pub fn outside_sink_style {l:agz}{n:pos}{cs:$A.cells}{li:agz}{ni:pos | ni <= 1024}{o,k:nat | o + k <= n}
  (from: $BO.OUTSIDE_READ(cs) | src: !$A.cborrow(l, n, cs), id: !$A.borrow(byte, li, ni), id_len: int ni, off: int o, len: int k): bool

implement outside_sink_style {l}{n}{cs}{li}{ni}{o,k} (from | src, id, id_len, off, len) =
  case+ _sink_take() of
  | ~BookSinkNone() => false
  | ~BookSinkOpen(doc, container, layout) => let
      val read = $CB.book_sheet_read_at(src, 0, 0, layout, @(250, 248, 245), @(240, 230, 210))
      val decls = $CB.book_style_read_at(src, off, len, layout, @(250, 248, 245), @(240, 230, 210))
      val () = $DB.set_book_style(from | doc, container, id, id_len, src, read, decls)
      val () = $CB.book_decls_free(decls)
      val () = $CB.book_read_free(read)
      val () = $DB.close_book_document(doc)
      val doc = $DB.open_book_document(layout)
      val () = _sink_put(BookSinkOpen(doc, container, layout))
    in true end

(* An app's element (a span, br, hr or img by kind 0, 1, 2, 3) of the open container, the last child of parent, applied at once as a book
   element is (keyword: book stream order); false when there is no container *)
#pub fn outside_sink_app_element {li:agz}{ni:pos | ni <= 1024}{lp:agz}{np:pos | np <= 1024}
  (id: !$A.borrow(byte, li, ni), id_len: int ni, parent: !$A.borrow(byte, lp, np), parent_len: int np, kind: int): bool

implement outside_sink_app_element {li}{ni}{lp}{np} (id, id_len, parent, parent_len, kind) =
  case+ _sink_take() of
  | ~BookSinkNone() => false
  | ~BookSinkOpen(doc, container, layout) => let
      val tag = (if kind = 1 then $DB.BookTagBr()
        else if kind = 2 then $DB.BookTagHr()
        else if kind >= 3 then $DB.BookTagImg()
        else $DB.BookTagSpan()): $DB.book_tag
      val () = $DB.add_book_app_element(doc, id, id_len, parent, parent_len, tag)
      val () = $DB.close_book_document(doc)
      val doc = $DB.open_book_document(layout)
      val () = _sink_put(BookSinkOpen(doc, container, layout))
    in true end

(* Whether a container is open *)
#pub fn outside_sink_is_open (): bool

implement outside_sink_is_open () =
  case+ _sink_take() of
  | ~BookSinkNone() => false
  | ~BookSinkOpen(doc, container, layout) => let val () = _sink_put(BookSinkOpen(doc, container, layout)) in true end

(* The container of the chapter last shown, kept after its walk for the sheets and faces that are read later (keyword: book sheets) *)
datavtype held_container =
  | HeldNone of ()
  | {g:int | g == 1 || g == 2} HeldOpen of ($DB.book_container(g), int g)

val _held = ref<held_container>(HeldNone())

fn _held_take (): held_container = let
  var held: held_container = HeldNone()
  val () = ref_exch_elt<held_container>(_held, held)
in held end

(* Puts held away; what was there is closed *)
fn _held_put (held: held_container): void = let
  var previous: held_container = held
  val () = ref_exch_elt<held_container>(_held, previous)
in
  case+ previous of
  | ~HeldOpen(container, _) => $DB.close_book_container(container)
  | ~HeldNone() => ()
end

(* The document closed: the book's operations are flushed. Its container is kept for the sheets, or none is when the chapter had none *)
#pub fn outside_sink_close (): void

implement outside_sink_close () =
  case+ _sink_take() of
  | ~BookSinkNone() => _held_put(HeldNone())
  | ~BookSinkOpen(doc, container, layout) => let
      val () = $DB.close_book_document(doc)
    in _held_put(HeldOpen(container, layout)) end

(* The container kept after a slice of the chapter is the sink again, for the next slice's elements to be made in it (keyword: render-slice,
   quire#1422); false when the chapter has none *)
#pub fn outside_sink_reopen (): bool

implement outside_sink_reopen () =
  case+ _held_take() of
  | ~HeldNone() => false
  | ~HeldOpen(container, layout) => let
      val doc = $DB.open_book_document(layout)
      val () = _sink_put(BookSinkOpen(doc, container, layout))
    in true end

(* The chapter last shown has its container still *)
#pub fn outside_sheet_ready (): bool

implement outside_sheet_ready () =
  case+ _held_take() of
  | ~HeldNone() => false
  | ~HeldOpen(container, layout) => let val () = _held_put(HeldOpen(container, layout)) in true end

(* The layout of the container of the chapter last shown: 1 reflowed, 2 a fixed page, 0 when it has none (keyword: book fixed) *)
#pub fn outside_sheet_layout (): [g:int | 0 <= g; g <= 2] int g

implement outside_sheet_layout () =
  case+ _held_take() of
  | ~HeldNone() => 0
  | ~HeldOpen(container, layout) => let val () = _held_put(HeldOpen(container, layout)) in layout end

(* A sheet of the book, read by css from outside cells in the grammar of the layout g, added to the container of the chapter last
   shown; false when it has none or its layout is not g *)
#pub fn outside_sheet_add {g:int | g == 1 || g == 2}{l:agz}{n:pos}{cs:$A.cells}
  (from: $BO.OUTSIDE_READ(cs) | layout: int g, src: !$A.cborrow(l, n, cs), read: !$CB.book_read(cs, n, g)): bool

implement outside_sheet_add {g}{l}{n}{cs} (from | layout, src, read) =
  case+ _held_take() of
  | ~HeldNone() => false
  | ~HeldOpen(container, held) =>
    if layout = held then let
      val doc = $DB.open_book_document(held)
      val () = $DB.add_book_sheet(from | doc, container, src, read)
      val () = $DB.close_book_document(doc)
      val () = _held_put(HeldOpen(container, held))
    in true end
    else let val () = _held_put(HeldOpen(container, held)) in false end

(* A face of the book, its bytes outside cells, added to the container of the chapter last shown *)
#pub fn outside_face_add {l:agz}{n:nat}{cs:$A.cells}{o:nat}{k:pos | o + k <= n}{face:nat | face < 32}{weight:int | 1 <= weight; weight <= 1000}{style:int | 0 <= style; style <= 2}
  (from: $BO.OUTSIDE_READ(cs) | src: !$A.cborrow(l, n, cs), off: int o, len: int k, face: int face, weight: int weight, style: int style): bool

implement outside_face_add {l}{n}{cs}{o}{k}{face}{weight}{style} (from | src, off, len, face, weight, style) =
  case+ _held_take() of
  | ~HeldNone() => false
  | ~HeldOpen(container, layout) => let
      val doc = $DB.open_book_document(layout)
      val () = $DB.add_book_font(from | doc, container, src, off, len, face, weight, style)
      val () = $DB.close_book_document(doc)
      val () = _held_put(HeldOpen(container, layout))
    in true end

(* ===== a book's font, read as bytes (keyword: book fonts) ===== *)

(* A font is bytes, not text: it is not read through the text plan (which refuses what is no text), only checked against the sum the archive
   states. Its cells are held here from the read until the face is added or dropped, as the book's outside copy is *)
datavtype font_cells =
  | {l:agz}{n:pos}{cs:$A.cells}
    FontCells of ($BO.OUTSIDE_READ(cs), $A.CLEN(cs, n), $A.arrx_lent(l, n, null) | $A.barr(l, n, cs), int n)
  | FontNoCells of ()

val _font_cells = ref<font_cells>(FontNoCells())

fn _font_cells_take (): font_cells = let
  var held: font_cells = FontNoCells()
  val () = ref_exch_elt<font_cells>(_font_cells, held)
in held end

fn _font_cells_free (held: font_cells): void =
  case+ held of
  | ~FontCells(_, _, lent | cells, _) => $A.free<byte>($A.barr_to_arrx(lent | cells))
  | ~FontNoCells() => ()

(* Held in place of what was held, which is freed *)
fn _font_cells_replace (held: font_cells): void = let
  var previous: font_cells = held
  val () = ref_exch_elt<font_cells>(_font_cells, previous)
in _font_cells_free(previous) end

(* The cells held when their CRC-32 is the sum the archive states, else freed: whether they are held *)
fn _font_cells_put {l:agz}{n:pos}{cs:$A.cells}
  (read: $BO.OUTSIDE_READ(cs), length: $A.CLEN(cs, n), lent: $A.arrx_lent(l, n, null) | cells: $A.barr(l, n, cs), n: int n,
   want_high: int, want_low: int): bool = let
  val @(frozen, view) = $A.barr_freeze(cells)
  val (_, _ | @(sum_high, sum_low)) = crc_of_cborrow(length | view, n)
  val () = $A.cborrow_drop(frozen, view)
  val back = $A.barr_thaw(frozen)
in
  if sum_high = want_high && sum_low = want_low then let
    val () = _font_cells_replace(FontCells(read, length, lent | back, n))
  in true end
  else let val () = $A.free<byte>($A.barr_to_arrx(lent | back)) in false end
end

(* An entry of the file in the slot, read as outside cells and decompressed by the browser when method says *)
fn _font_read_entry {n:nat}{f:nat}{k:pos | f + k <= n; k <= 1048576}
  (file: !$BO.infile_outside(n), offset: int f, size: int k, stored: bool, want_high: int, want_low: int)
  : $P.promise(bool, $P.Chained) = let
  val out = $A.alloc<byte>(size)
  val (read, length, lent | cells) = $BO.file_read_outside(file, offset, out, size)
in
  if stored then $P.ret<bool>(_font_cells_put(read, length, lent | cells, size, want_high, want_low))
  else let
    val @(frozen, view) = $A.barr_freeze(cells)
    val deciding = $BO.decompress_outside(read | view, size, $BD.DeflateRaw())
    val () = $A.cborrow_drop(frozen, view)
    val () = $A.free<byte>($A.barr_to_arrx(lent | $A.barr_thaw(frozen)))
  in
    $P.and_then<$BO.decompressed_outside><bool>(deciding, llam(inflated) =>
      case+ inflated of
      | ~$BO.DecompressFailedOutside() => $P.ret<bool>(false)
      | ~$BO.DecompressedOutside(blob) => let
          val m = $BO.blob_len_outside(blob)
        in
          if m <= 0 then let val () = $BO.blob_free_outside(blob) in $P.ret<bool>(false) end
          else if m > 1048576 then let val () = $BO.blob_free_outside(blob) in $P.ret<bool>(false) end
          else let
            val out2 = $A.alloc<byte>(m)
            val (read2, length2, lent2 | cells2) = $BO.blob_read_outside(blob, out2, m)
            val () = $BO.blob_free_outside(blob)
          in $P.ret<bool>(_font_cells_put(read2, length2, lent2 | cells2, m, want_high, want_low)) end
        end)
  end
end

(* A font entry of the file in the slot, [offset, offset + size) of it, read as bytes and held when its CRC-32 is the sum (want_high, want_low):
   whether it is held. The caller adds it as a face (outside_font_added) or drops it (outside_font_drop) before the next read *)
#pub fn outside_font_read {f,k:int}
  (file_size: int, offset: int f, size: int k, method: $Z.compression, want_high: int, want_low: int): $P.promise(bool, $P.Chained)

implement outside_font_read {f,k} (file_size, offset, size, method, want_high, want_low) = let
  val held = _slot_take()
in
  case+ held of
  | @OutsideHeld(file, held_size) =>
    if held_size = file_size then
      (if offset >= 0 then
        (if size > 0 then
          (if size <= 1048576 then
            (if offset + size <= held_size then let
               val stored = (case+ method of $Z.Stored() => true | $Z.Deflated() => false)
               val got = _font_read_entry(file, offset, size, stored, want_high, want_low)
               prval () = fold@(held)
               val () = _slot_replace(held)
             in got end
             else let prval () = fold@(held); val () = _slot_replace(held) in $P.ret<bool>(false) end)
           else let prval () = fold@(held); val () = _slot_replace(held) in $P.ret<bool>(false) end)
         else let prval () = fold@(held); val () = _slot_replace(held) in $P.ret<bool>(false) end)
       else let prval () = fold@(held); val () = _slot_replace(held) in $P.ret<bool>(false) end)
    else let prval () = fold@(held); val () = _slot_replace(held) in $P.ret<bool>(false) end
  | ~OutsideEmpty() => $P.ret<bool>(false)
end

(* The font held by outside_font_read, added as a face of the container of the chapter last shown: whether it was *)
#pub fn outside_font_added {face:nat | face < 32}{weight:int | 1 <= weight; weight <= 1000}{style:int | 0 <= style; style <= 2}
  (face: int face, weight: int weight, style: int style): bool

implement outside_font_added {face}{weight}{style} (face, weight, style) =
  case+ _font_cells_take() of
  | ~FontNoCells() => false
  | ~FontCells(read, _, lent | cells, n) => let
      val @(frozen, view) = $A.barr_freeze(cells)
      val added = outside_face_add(read | view, 0, n, face, weight, style)
      val () = $A.cborrow_drop(frozen, view)
      val () = $A.free<byte>($A.barr_to_arrx(lent | $A.barr_thaw(frozen)))
    in added end

(* The font held by outside_font_read, not wanted *)
#pub fn outside_font_drop (): void

implement outside_font_drop () = _font_cells_free(_font_cells_take())

end (* #target wasm *)
