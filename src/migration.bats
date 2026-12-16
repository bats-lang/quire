(* migration -- the reader's records moved from IndexedDB to the app's files, once (quire#1459, step 4 of
   quire#1449; keyword: kv-store). In the Android app bridge's kv keeps the library, the settings and the
   annotations in files under store/ (quire#1458); an app of before kept them in IndexedDB, which the WebView
   can evict. At start, before any of them is read: when store/migrated is there, the files are the store;
   when it is not, each key kv keeps is read from IndexedDB, written to its file, read back and compared, one
   key after another, and store/migrated is written last. A start that ends before the marker (the app
   killed, a failure) leaves no marker, so the next start copies every key again: the same key and the same
   bytes, since nothing else writes those files before the marker (a copy that failed is said as the
   library's failure, and the library and the settings are not saved that session). IndexedDB is not
   changed: it stays the second copy. In a browser IndexedDB is the store, and nothing is moved. *)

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

(* How the start found the store, each way its own *)
#pub datavtype store_moved =
  | StoreInBrowser of ()             (* a browser: IndexedDB is the store, and nothing is moved *)
  | StoreMarked of ()                (* store/migrated was there: the files are the store *)
  | StoreStarted of ()               (* IndexedDB held no key kv keeps (a new install): the marker is written *)
  | StoreMoved of (int)              (* this many keys were copied and read back equal, then the marker written *)
  | StoreNotMoved of (failure_found) (* the copy stopped, for this reason; there is no marker, so the next start copies again *)

implement $P.dispose<store_moved>(moved) =
  case+ moved of
  | ~StoreInBrowser() => ()
  | ~StoreMarked() => ()
  | ~StoreStarted() => ()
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

fn _byte {l:agz}{n,i:nat | i < n} (key: !$A.arr(byte, l, n), i: int i): int = byte2int0($A.get<byte>(key, i))

fun _same_from {lk,lt:agz}{n,m:nat | m <= n}{i:nat | i <= m} .<m - i>.
  (key: !$A.arr(byte, lk, n), text: !$A.arr(byte, lt, m), m: int m, i: int i): bool =
  if i >= m then true
  else if byte2int0($A.get<byte>(key, i)) <> byte2int0($A.get<byte>(text, i)) then false
  else _same_from(key, text, m, i + 1)

(* Whether the key's first m bytes are the text's *)
fn _starts_with {lk:agz}{n:pos}{m:pos | m <= n; m <= 1048576} (key: !$A.arr(byte, lk, n), text: $A.text(m), m: int m): bool = let
  val bytes = $A.alloc<byte>(m)
  val () = $A.write_text(bytes, 0, text, m)
  val same = _same_from(key, bytes, m, 0)
  val () = $A.free<byte>(bytes)
in same end

fun _hex_from {l:agz}{n:nat}{i:nat | i <= n} .<n - i>. (key: !$A.arr(byte, l, n), n: int n, i: int i): bool =
  if i >= n then true
  else let
    val c = _byte(key, i)
  in
    if c >= 48 then (if c <= 57 then _hex_from(key, n, i + 1) else if c >= 97 then (if c <= 102 then _hex_from(key, n, i + 1) else false) else false)
    else false
  end

(* A book's annotations: "a" and the book's 14 hex digits (stored_key.bats's lib_key) *)
fn _annotations_key {l:agz}{n:pos} (key: !$A.arr(byte, l, n), n: int n): bool =
  if n <> 15 then false
  else if _byte(key, 0) <> 97 then false
  else _hex_from(key, n, 1)

(* Whether kv keeps the key (keyword: kv-store, quire#1458): the library's records (library/...), the
   settings ("set") and a book's annotations; IndexedDB stays the store of every other key, so it is not copied *)
fn _kept_by_kv {l:agz}{n:pos} (key: !$A.arr(byte, l, n), n: int n): bool =
  if n >= 8 then (if _starts_with(key, $A.text_lit("library/"), 8) then true else _annotations_key(key, n))
  else if n = 3 then _starts_with(key, $A.text_lit("set"), 3)
  else false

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

(* The marker written, last: from now on the files are the store *)
fn _mark (copied: int): $P.promise(store_moved, $P.Chained) = let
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
    | ~KvKept() => if copied > 0 then $P.ret<store_moved>(StoreMoved(copied)) else $P.ret<store_moved>(StoreStarted()))
end

(* The listing's keys could not be taken apart: a length past its end *)
fn _listing_unreadable (): failure_found = FailureFound(KindBytesUnreadable(), NoUnexpectedText())

(* Each key of the listing keys[at, total) (idb_list_keys's layout: a u16 little-endian length, the key)
   that kv keeps copied, one after another; then the marker *)
fun _walk {n:nat}{at:nat | at <= n} .<n - at>.
  (keys: $BD.dblob(n), total: int n, at: int at, copied: int): $P.promise(store_moved, $P.Chained) =
  if at >= total then let val () = $BD.blob_free(keys) in _mark(copied) end
  else if at + 2 > total then let val () = $BD.blob_free(keys) in $P.ret<store_moved>(StoreNotMoved(_listing_unreadable())) end
  else let
    val two = $A.alloc<byte>(2)
    val () = $BD.blob_read(keys, at, two, 2)
    val low = $AR.low_byte(byte2int0($A.get<byte>(two, 0)))
    val high = $AR.low_byte(byte2int0($A.get<byte>(two, 1)))
    val () = $A.free<byte>(two)
    val length = low + 256 * high
  in
    if length <= 0 then let val () = $BD.blob_free(keys) in $P.ret<store_moved>(StoreNotMoved(_listing_unreadable())) end
    else if at + 2 + length > total then let val () = $BD.blob_free(keys) in $P.ret<store_moved>(StoreNotMoved(_listing_unreadable())) end
    else let
      val key = $A.alloc<byte>(length)
      val () = $BD.blob_read(keys, at + 2, key, length)
      val next = at + 2 + length
    in
      if _kept_by_kv(key, length) then
        $P.and_then<key_copy><store_moved>(_copy(key, length), llam(copy) =>
          case+ copy of
          | ~KeyCopied() => _walk(keys, total, next, copied + 1)
          | ~KeyGone() => _walk(keys, total, next, copied)
          | ~KeyEmpty() => _walk(keys, total, next, copied)
          | ~KeyFailed(found) => let val () = $BD.blob_free(keys) in $P.ret<store_moved>(StoreNotMoved(found)) end)
      else let val () = $A.free<byte>(key) in _walk(keys, total, next, copied) end
    end
  end

(* Every key IndexedDB holds, listed (the keys alone), and those kv keeps copied *)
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
    | ~$IDB.Absent() => _mark(0)
    | ~$IDB.Unreadable(cause) => $P.ret<store_moved>(StoreNotMoved(failure_of_cause(cause)))
    | ~$IDB.Found(keys) => let
        val total = $BD.blob_len(keys)
      in _walk(keys, total, 0, 0) end)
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
