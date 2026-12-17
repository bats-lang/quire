(* migration -- the reader's records moved from IndexedDB to the app's files, once (quire#1459, step 4 of
   quire#1449; keyword: kv-store). In the Android app bridge's kv keeps every key of the store in files under
   store/ (the library, the settings and the annotations since quire#1458, every other key since quire#1474,
   a book's file b included); an app of before kept them in IndexedDB, which the WebView can evict. At start,
   before any of them is read: when store/migrated is there, the files are the store; when it is not, each
   key IndexedDB holds is read there, written to its file, read back and compared, one key after another, and
   then each key of the second database, bats-outside (a book's outside copy, its styles), is read there, written
   to its outside file under outside/ (bridge's store_file_write_outside), read back and compared the same way
   (quire#1474, listed by bridge's file_idb_list_keys_outside), and store/migrated is written last. When none was
   copied and the files hold keys, they are a store a start before began, not a new one (keyword: store-restore). A start that ends before the marker (the app killed, a failure) leaves no
   marker, so the next start copies every key again: the same key and the same bytes, since nothing else
   writes those files before the marker (a copy that failed is said as the library's failure, and no record
   a save rewrites whole is saved that session). IndexedDB is not changed: it stays the second copy. In a
   browser IndexedDB is the store, and nothing is moved. *)

#target wasm begin

#include "share/atspre_staload.hats"
#use array as A
#use arith as AR
#use promise as P

staload "book.sats"
staload "mem.sats"
staload "unreadable.sats"
staload BD = "wasm.bats-packages.dev/bridge/src/decompress.sats"
staload IDB = "wasm.bats-packages.dev/bridge/src/idb.sats"
staload KV = "wasm.bats-packages.dev/bridge/src/kv.sats"
staload BAPP = "wasm.bats-packages.dev/bridge/src/app.sats"
staload BO = "wasm.bats-packages.dev/bridge/src/outside.sats"
staload SF = "wasm.bats-packages.dev/bridge/src/store_file.sats"
staload SO = "wasm.bats-packages.dev/bridge/src/store_outside.sats"
staload OK = "wasm.bats-packages.dev/bridge/src/outside_keys.sats"

(* How the start found the store, each way its own *)
#pub datavtype store_moved =
  | StoreInBrowser of ()             (* a browser: IndexedDB is the store, and nothing is moved *)
  | StoreMarked of ()                (* store/migrated was there: the files are the store *)
  | StoreStarted of ()               (* IndexedDB and the files held no key (a new install, or the files lost): the marker is written *)
  | StoreKept of ()                  (* no marker, IndexedDB held no key, the files held keys: a store a start before began, the marker written again *)
  | StoreMoved of (int)              (* this many keys of both databases were copied and read back equal, then the marker written *)
  | StoreNotMoved of (failure_found) (* the copy stopped, for this reason; there is no marker, so the next start copies again *)

implement $P.dispose<store_moved>(moved) =
  case+ moved of
  | ~StoreInBrowser() => ()
  | ~StoreMarked() => ()
  | ~StoreStarted() => ()
  | ~StoreKept() => ()
  | ~StoreMoved(_) => ()
  | ~StoreNotMoved(found) => failure_found_free(found)

(* At start: the records moved to the app's files when they are not yet (the promise resolves once the
   files are the store, or the copy stopped) *)
#pub fn store_move (): $P.promise(store_moved, $P.Chained)

(* How the copy of one key ended *)
datavtype key_copy =
  | KeyCopied of ()                  (* written to its file, read back, and the bytes are IndexedDB's *)
  | KeyGone of ()                    (* IndexedDB no longer holds it: there is nothing to copy *)
  | KeyEmpty of ()                   (* IndexedDB holds no bytes under it: a read takes that for nothing stored, and a file cannot hold none *)
  | KeyFailed of (failure_found)     (* the read, the write or the read back failed, or the bytes read back differ *)

implement $P.dispose<key_copy>(copy) =
  case+ copy of
  | ~KeyCopied() => ()
  | ~KeyGone() => ()
  | ~KeyEmpty() => ()
  | ~KeyFailed(found) => failure_found_free(found)

(* The key of the marker: its file is store/migrated *)
fn _marker_key (): [l:agz] $A.arr(byte, l, 8) = let
  val key = $A.alloc<byte>(8)
  val () = $A.write_text(key, 0, $A.text_lit("migrated"), 8)
in key end

fn _least {a:pos} (a: int a): [c:pos | c <= a; c <= 4096] int c =
  if a < 4096 then a else 4096

fun _bytes_same {lb,lp:agz}{ap:addr}{size:pos}{c:pos | c <= 4096}{at:nat | at + c <= size}{i:nat | i <= c} .<c - i>.
  (buffer: !$A.arr(byte, lb, 4096), piece: !$A.arrx(byte, lp, size, ap), at: int at, c: int c, i: int i): bool =
  if i >= c then true
  else if byte2int0($A.get<byte>(buffer, i)) <> byte2int0($A.get<byte>(piece, at + i)) then false
  else _bytes_same(buffer, piece, at, c, i + 1)

(* The blob's bytes from at on are the piece's, read a chunk at a time *)
fun _chunks_same {lb,lp:agz}{ap:addr}{size:pos}{at:nat | at <= size} .<size - at>.
  (blob: !$BD.dblob(size), buffer: !$A.arr(byte, lb, 4096), piece: !$A.arrx(byte, lp, size, ap), size: int size, at: int at): bool =
  if at >= size then true
  else let
    val c = _least(size - at)
    val () = $BD.blob_read(blob, at, buffer, c)
  in
    if _bytes_same(buffer, piece, at, c, 0) then _chunks_same(blob, buffer, piece, size, at + c) else false
  end

(* Whether the file read back holds the very bytes copied; the blob is freed *)
fn _blob_same {n:nat}{lp:agz}{ap:addr}{size:pos}
  (blob: $BD.dblob(n), piece: !$A.arrx(byte, lp, size, ap), size: int size): bool = let
  val length = $BD.blob_len(blob)
in
  if length <> size then let val () = $BD.blob_free(blob) in false end
  else let
    val buffer = $A.alloc<byte>(4096)
    val same = _chunks_same(blob, buffer, piece, size, 0)
    val () = $A.free<byte>(buffer)
    val () = $BD.blob_free(blob)
  in same end
end

(* The key's file read back and compared with what was copied *)
fn _read_back {lk:agz}{k:pos}{arena_loc:addr}{piece_loc:agz}{size:pos}
  (key: $A.arr(byte, lk, k), k: int k, owner: piece_owner(size, arena_loc),
   piece: $A.arrx(byte, piece_loc, size, arena_loc), size: int size): $P.promise(key_copy, $P.Chained) = let
  val @(key_frozen, key_bytes) = $A.freeze<byte>(key)
  val reading = $KV.kv_get(key_bytes, k)
  val () = release_bytes(key_frozen, key_bytes)
in
  $P.and_then<$KV.kv_lookup><key_copy>(reading, llam(found) =>
    case+ found of
    | ~$KV.KvUnreadable(cause) => let
        val () = piece_free(owner, piece)
      in $P.ret<key_copy>(KeyFailed(failure_of_kv_cause(cause))) end
    | ~$KV.KvAbsent() => let
        val () = piece_free(owner, piece)
      in $P.ret<key_copy>(KeyFailed(FailureFound(KindUnexpected(), unexpected_literal("the file written was not there to read back")))) end
    | ~$KV.KvFound(blob) => let
        val same = _blob_same(blob, piece, size)
        val () = piece_free(owner, piece)
      in
        if same then $P.ret<key_copy>(KeyCopied())
        else $P.ret<key_copy>(KeyFailed(FailureFound(KindUnexpected(), unexpected_literal("the file read back differs from what IndexedDB holds"))))
      end)
end

(* The bytes IndexedDB holds under the key written to its file *)
fn _write {lk:agz}{k:pos}{arena_loc:addr}{piece_loc:agz}{size:pos}
  (key: $A.arr(byte, lk, k), k: int k, owner: piece_owner(size, arena_loc),
   piece: $A.arrx(byte, piece_loc, size, arena_loc), size: int size): $P.promise(key_copy, $P.Chained) = let
  val @(key_frozen, key_bytes) = $A.freeze<byte>(key)
  val @(piece_frozen, piece_bytes) = $A.freeze<byte>(piece)
  val writing = $KV.kv_put(key_bytes, k, piece_bytes, size)
  val () = $A.drop<byte>(piece_frozen, piece_bytes)
  val piece = $A.thaw<byte>(piece_frozen)
  val () = $A.drop<byte>(key_frozen, key_bytes)
  val key = $A.thaw<byte>(key_frozen)
in
  $P.and_then<$KV.kv_stored><key_copy>(writing, llam(stored) =>
    case+ kv_written_of(stored) of
    | ~KvNotKept(found) => let
        val () = $A.free<byte>(key)
        val () = piece_free(owner, piece)
      in $P.ret<key_copy>(KeyFailed(found)) end
    | ~KvKept() => _read_back(key, k, owner, piece, size))
end

(* One key copied: read from IndexedDB, written to its file, read back *)
fn _copy {lk:agz}{k:pos} (key: $A.arr(byte, lk, k), k: int k): $P.promise(key_copy, $P.Chained) = let
  val @(key_frozen, key_bytes) = $A.freeze<byte>(key)
  val reading = $IDB.idb_get(key_bytes, k)
  val () = $A.drop<byte>(key_frozen, key_bytes)
  val key = $A.thaw<byte>(key_frozen)
in
  $P.and_then<$IDB.lookup><key_copy>(reading, llam(found) =>
    case+ found of
    | ~$IDB.Absent() => let val () = $A.free<byte>(key) in $P.ret<key_copy>(KeyGone()) end
    | ~$IDB.Unreadable(cause) => let
        val () = $A.free<byte>(key)
      in $P.ret<key_copy>(KeyFailed(failure_of_cause(cause))) end
    | ~$IDB.Found(blob) =>
      (case+ lookup_content($IDB.Found(blob)) of
       | ~StoredContent(owner, piece, size) => _write(key, k, owner, piece, size)
       | ~NoStoredContent() => let val () = $A.free<byte>(key) in $P.ret<key_copy>(KeyEmpty()) end
       | ~ContentUnreadable() => let
           val () = $A.free<byte>(key)
         in $P.ret<key_copy>(KeyFailed(FailureFound(KindBytesUnreadable(), NoUnexpectedText()))) end))
end

(* The bytes of two outside files [at, size) the same, read a chunk at a time into each buffer *)
fun _outside_chunks_same {lb,lc:agz}{size:pos}{at:nat | at <= size} .<size - at>.
  (first: !$BO.infile_outside(size), second: !$BO.infile_outside(size),
   first_buffer: !$A.arr(byte, lb, 4096), second_buffer: !$A.arr(byte, lc, 4096), size: int size, at: int at): bool =
  if at >= size then true
  else let
    val c = _least(size - at)
    val () = $BO.file_read_plain_outside(first, at, first_buffer, c)
    val () = $BO.file_read_plain_outside(second, at, second_buffer, c)
  in
    if _bytes_same(first_buffer, second_buffer, 0, c, 0) then _outside_chunks_same(first, second, first_buffer, second_buffer, size, at + c)
    else false
  end

(* Whether the outside file read back holds the very bytes of the copy IndexedDB holds *)
fn _outside_same {size:pos}{m:nat}
  (copied: !$BO.infile_outside(size), back: !$BO.infile_outside(m), size: int size): bool = let
  val length = $BO.file_size_outside(back)
in
  if length <> size then false
  else let
    val first_buffer = $A.alloc<byte>(4096)
    val second_buffer = $A.alloc<byte>(4096)
    val same = _outside_chunks_same(copied, back, first_buffer, second_buffer, size, 0)
    val () = $A.free<byte>(first_buffer)
    val () = $A.free<byte>(second_buffer)
  in same end
end

(* The key's outside file read back and compared with the copy IndexedDB holds; both files are closed *)
fn _outside_read_back {lk:agz}{k:pos}{size:pos}
  (key: $A.arr(byte, lk, k), k: int k, copied: $BO.infile_outside(size), size: int size): $P.promise(key_copy, $P.Chained) = let
  val @(key_frozen, key_bytes) = $A.freeze<byte>(key)
  val reading = $SO.store_file_read_outside(key_bytes, k)
  val () = release_bytes(key_frozen, key_bytes)
in
  $P.and_then<$SO.store_read_outside_answer><key_copy>(reading, llam(answer) =>
    case+ answer of
    | ~$SO.StoreReadFoundOutside(back) => let
        val same = _outside_same(copied, back, size)
        val () = $BO.file_close_outside(back)
        val () = $BO.file_close_outside(copied)
      in
        if same then $P.ret<key_copy>(KeyCopied())
        else $P.ret<key_copy>(KeyFailed(FailureFound(KindUnexpected(), unexpected_literal("the outside file read back differs from what IndexedDB holds"))))
      end
    | ~$SO.StoreReadNoneOutside() => let
        val () = $BO.file_close_outside(copied)
      in $P.ret<key_copy>(KeyFailed(FailureFound(KindUnexpected(), unexpected_literal("the outside file written was not there to read back")))) end
    | ~$SO.StoreReadNotHereOutside() => let
        val () = $BO.file_close_outside(copied)
      in $P.ret<key_copy>(KeyFailed(FailureFound(KindUnexpected(), unexpected_literal("StoreReadNotHereOutside")))) end
    | ~$SO.StoreReadRejectedOutside(said) => let
        val () = $BO.file_close_outside(copied)
      in $P.ret<key_copy>(KeyFailed(failure_of_said(said, "StoreReadRejectedOutside"))) end
    | ~$SO.StoreReadThrownOutside(said) => let
        val () = $BO.file_close_outside(copied)
      in $P.ret<key_copy>(KeyFailed(failure_of_said(said, "StoreReadThrownOutside"))) end
    | ~$SO.StoreReadUnexpectedOutside(code) => let
        val () = $BO.file_close_outside(copied)
      in $P.ret<key_copy>(KeyFailed(failure_of_named_code("StoreReadUnexpectedOutside ", code))) end)
end

(* The copy IndexedDB holds written to the key's outside file *)
fn _outside_write {lk:agz}{k:pos}{size:pos}
  (key: $A.arr(byte, lk, k), k: int k, copied: $BO.infile_outside(size), size: int size): $P.promise(key_copy, $P.Chained) = let
  val @(key_frozen, key_bytes) = $A.freeze<byte>(key)
  val writing = $SO.store_file_write_outside(key_bytes, k, copied)
  val () = $A.drop<byte>(key_frozen, key_bytes)
  val key = $A.thaw<byte>(key_frozen)
in
  $P.and_then<$SF.store_write_answer><key_copy>(writing, llam(answer) =>
    case+ store_written_of(answer) of
    | ~KvNotKept(found) => let
        val () = $A.free<byte>(key)
        val () = $BO.file_close_outside(copied)
      in $P.ret<key_copy>(KeyFailed(found)) end
    | ~KvKept() => _outside_read_back(key, k, copied, size))
end

(* One key of the second database, bats-outside, copied: read there, written to its outside file, read back *)
fn _copy_outside {lk:agz}{k:pos} (key: $A.arr(byte, lk, k), k: int k): $P.promise(key_copy, $P.Chained) = let
  val @(key_frozen, key_bytes) = $A.freeze<byte>(key)
  val reading = $BO.file_idb_get_outside(key_bytes, k)
  val () = $A.drop<byte>(key_frozen, key_bytes)
  val key = $A.thaw<byte>(key_frozen)
in
  $P.and_then<$BO.file_lookup_outside><key_copy>(reading, llam(found) =>
    case+ found of
    | ~$BO.NotFoundOutside() => let val () = $A.free<byte>(key) in $P.ret<key_copy>(KeyGone()) end
    | ~$BO.LookupFailedOutside() => let
        val () = $A.free<byte>(key)
      in $P.ret<key_copy>(KeyFailed(FailureFound(KindUnexpected(), unexpected_literal("LookupFailedOutside")))) end
    | ~$BO.FoundOutside(copied) => let
        val size = $BO.file_size_outside(copied)
      in
        if size > 0 then _outside_write(key, k, copied, size)
        else let
          val () = $A.free<byte>(key)
          val () = $BO.file_close_outside(copied)
        in $P.ret<key_copy>(KeyEmpty()) end
      end)
end

(* The marker written, last: from now on the files are the store; held: the files held keys before it *)
fn _mark (copied: int, held: bool): $P.promise(store_moved, $P.Chained) = let
  val key = _marker_key()
  val value = $A.alloc<byte>(1)
  val () = $A.write_byte(value, 0, 49)
  val @(key_frozen, key_bytes) = $A.freeze<byte>(key)
  val @(value_frozen, value_bytes) = $A.freeze<byte>(value)
  val writing = $KV.kv_put(key_bytes, 8, value_bytes, 1)
  val () = release_bytes(value_frozen, value_bytes)
  val () = release_bytes(key_frozen, key_bytes)
in
  $P.and_then<$KV.kv_stored><store_moved>(writing, llam(stored) =>
    case+ kv_written_of(stored) of
    | ~KvNotKept(found) => $P.ret<store_moved>(StoreNotMoved(found))
    | ~KvKept() =>
      if copied > 0 then $P.ret<store_moved>(StoreMoved(copied))
      else if held then $P.ret<store_moved>(StoreKept())
      else $P.ret<store_moved>(StoreStarted()))
end

(* Nothing copied: the marker, once the files are listed. A key there is one a start before wrote after its marker (nothing
   writes them before it but a copy, which leaves its keys in IndexedDB), so the store is not new and no restore is offered
   over it (keyword: store-restore, quire#1474) *)
fn _mark_after (copied: int): $P.promise(store_moved, $P.Chained) =
  if copied > 0 then _mark(copied, false)
  else let
    val key_prefix = $A.alloc<byte>(1)
    val @(prefix_frozen, prefix_bytes) = $A.freeze<byte>(key_prefix)
    val @(empty, rest) = $A.borrow_split<byte>(prefix_frozen, prefix_bytes, 0)
    val listing = $KV.kv_list_keys(empty, 0)
    val prefix_bytes = $A.borrow_join<byte>(prefix_frozen, empty, rest)
    val () = release_bytes(prefix_frozen, prefix_bytes)
  in
    $P.and_then<$KV.kv_lookup><store_moved>(listing, llam(found) =>
      case+ found of
      | ~$KV.KvFound(keys) => let val () = $BD.blob_free(keys) in _mark(0, true) end
      | ~$KV.KvAbsent() => _mark(0, false)
      | ~$KV.KvUnreadable(cause) => $P.ret<store_moved>(StoreNotMoved(failure_of_kv_cause(cause))))
  end

(* Which database a listing's keys are of *)
datatype key_source =
  | SourceStore of ()                (* bats: the store, copied to the files of kv *)
  | SourceOutside of ()              (* bats-outside: the outside copies, copied to the outside files *)

(* One key of the source copied *)
fn _copy_key {lk:agz}{k:pos} (source: key_source, key: $A.arr(byte, lk, k), k: int k): $P.promise(key_copy, $P.Chained) =
  case+ source of
  | SourceStore() => _copy(key, k)
  | SourceOutside() => _copy_outside(key, k)

(* How a walk of one listing ended *)
datavtype walked =
  | WalkedAll of (int)               (* every key listed was copied, gone or empty: the count copied so far, both listings *)
  | WalkStopped of (failure_found)   (* the copy stopped, for this reason *)

implement $P.dispose<walked>(ended) =
  case+ ended of
  | ~WalkedAll(_) => ()
  | ~WalkStopped(found) => failure_found_free(found)

(* The listing's keys could not be taken apart: a length past its end *)
fn _listing_unreadable (): failure_found = FailureFound(KindBytesUnreadable(), NoUnexpectedText())

(* Each key of the listing keys[at, total) (idb_list_keys's layout, and file_idb_list_keys_outside's: a u16
   little-endian length, the key) copied from the source, one after another *)
fun _walk {n:nat}{at:nat | at <= n} .<n - at>.
  (source: key_source, keys: $BD.dblob(n), total: int n, at: int at, copied: int): $P.promise(walked, $P.Chained) =
  if at >= total then let val () = $BD.blob_free(keys) in $P.ret<walked>(WalkedAll(copied)) end
  else if at + 2 > total then let val () = $BD.blob_free(keys) in $P.ret<walked>(WalkStopped(_listing_unreadable())) end
  else let
    val two = $A.alloc<byte>(2)
    val () = $BD.blob_read(keys, at, two, 2)
    val low = $AR.low_byte(byte2int0($A.get<byte>(two, 0)))
    val high = $AR.low_byte(byte2int0($A.get<byte>(two, 1)))
    val () = $A.free<byte>(two)
    val length = low + 256 * high
  in
    if length <= 0 then let val () = $BD.blob_free(keys) in $P.ret<walked>(WalkStopped(_listing_unreadable())) end
    else if at + 2 + length > total then let val () = $BD.blob_free(keys) in $P.ret<walked>(WalkStopped(_listing_unreadable())) end
    else let
      val key = $A.alloc<byte>(length)
      val () = $BD.blob_read(keys, at + 2, key, length)
      val next = at + 2 + length
    in
      $P.and_then<key_copy><walked>(_copy_key(source, key, length), llam(copy) =>
        case+ copy of
        | ~KeyCopied() => _walk(source, keys, total, next, copied + 1)
        | ~KeyGone() => _walk(source, keys, total, next, copied)
        | ~KeyEmpty() => _walk(source, keys, total, next, copied)
        | ~KeyFailed(found) => let val () = $BD.blob_free(keys) in $P.ret<walked>(WalkStopped(found)) end)
    end
  end

(* The walk's end: the marker once every key is copied, else the reason it stopped *)
fn _mark_walked (ended: walked): $P.promise(store_moved, $P.Chained) =
  case+ ended of
  | ~WalkedAll(copied) => _mark_after(copied)
  | ~WalkStopped(found) => $P.ret<store_moved>(StoreNotMoved(found))

(* Every key of the second database, bats-outside, listed and each copied (quire#1474); then the marker. A listing
   that found no database made it, and it holds no key, as one that found it empty *)
fn _copy_all_outside (copied: int): $P.promise(store_moved, $P.Chained) =
  $P.and_then<$OK.outside_keys_answer><store_moved>($OK.file_idb_list_keys_outside(), llam(answer) =>
    case+ answer of
    | ~$OK.OutsideKeysFound(keys) => let
        val total = $BD.blob_len(keys)
      in $P.and_then<walked><store_moved>(_walk(SourceOutside(), keys, total, 0, copied), llam(ended) => _mark_walked(ended)) end
    | ~$OK.OutsideKeysAbsent() => _mark_after(copied)
    | ~$OK.OutsideKeysEmpty() => _mark_after(copied)
    | ~$OK.OutsideKeysNoDatabase(reason) => $P.ret<store_moved>(StoreNotMoved(failure_of_cause($IDB.NoDatabase(reason))))
    | ~$OK.OutsideKeysReadFailed(reason) => $P.ret<store_moved>(StoreNotMoved(failure_of_cause($IDB.ReadFailed(reason))))
    | ~$OK.OutsideKeysUnfit(text) => $P.ret<store_moved>(StoreNotMoved(failure_of_said(text, "OutsideKeysUnfit")))
    | ~$OK.OutsideKeysUnexpected(which, code) =>
        $P.ret<store_moved>(StoreNotMoved(failure_of_cause($IDB.UnreadableUnexpected(which, code)))))

(* The store's walk's end: the keys of bats-outside next, once every key of the store is copied *)
fn _outside_after (ended: walked): $P.promise(store_moved, $P.Chained) =
  case+ ended of
  | ~WalkedAll(copied) => _copy_all_outside(copied)
  | ~WalkStopped(found) => $P.ret<store_moved>(StoreNotMoved(found))

(* Every key IndexedDB holds, listed (the keys alone), and each copied; then those of bats-outside *)
fn _copy_all (): $P.promise(store_moved, $P.Chained) = let
  val key_prefix = $A.alloc<byte>(1)
  val @(prefix_frozen, prefix_bytes) = $A.freeze<byte>(key_prefix)
  val @(empty, rest) = $A.borrow_split<byte>(prefix_frozen, prefix_bytes, 0)
  val listing = $IDB.idb_list_keys(empty, 0)
  val prefix_bytes = $A.borrow_join<byte>(prefix_frozen, empty, rest)
  val () = release_bytes(prefix_frozen, prefix_bytes)
in
  $P.and_then<$IDB.lookup><store_moved>(listing, llam(found) =>
    case+ found of
    | ~$IDB.Absent() => _copy_all_outside(0)
    | ~$IDB.Unreadable(cause) => $P.ret<store_moved>(StoreNotMoved(failure_of_cause(cause)))
    | ~$IDB.Found(keys) => let
        val total = $BD.blob_len(keys)
      in $P.and_then<walked><store_moved>(_walk(SourceStore(), keys, total, 0, 0), llam(ended) => _outside_after(ended)) end)
end

implement store_move () =
  if ~($BAPP.is_native_platform()) then $P.ret<store_moved>(StoreInBrowser())
  else let
    val key = _marker_key()
    val @(key_frozen, key_bytes) = $A.freeze<byte>(key)
    val reading = $KV.kv_get(key_bytes, 8)
    val () = release_bytes(key_frozen, key_bytes)
  in
    $P.and_then<$KV.kv_lookup><store_moved>(reading, llam(found) =>
      case+ found of
      | ~$KV.KvFound(blob) => let val () = $BD.blob_free(blob) in $P.ret<store_moved>(StoreMarked()) end
      | ~$KV.KvAbsent() => _copy_all()
      | ~$KV.KvUnreadable(cause) => $P.ret<store_moved>(StoreNotMoved(failure_of_kv_cause(cause))))
  end

end (* #target wasm *)
