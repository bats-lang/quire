(* stored_file -- a file's bytes kept under a key of the store: a book's file (b), a dictionary's files
   (keyword: kv-store, quire#1474). In the Android app the bytes go through bridge's kv, so they are a file of
   the app's own files, which the WebView's eviction of IndexedDB does not reach; in a browser they go to
   IndexedDB from the JS side, as before. A file an app of before kept in IndexedDB is read there when the app's
   file is not there yet (start-up's migration, quire#1459, copies it first), and copied to the app's file then *)

#target wasm begin

#include "share/atspre_staload.hats"
#use array as A
#use promise as P
#use str as S

staload "book.sats"
staload "mem.sats"
staload "unreadable.sats"
staload "notice.sats"
staload IDB = "wasm.bats-packages.dev/bridge/src/idb.sats"
staload KV = "wasm.bats-packages.dev/bridge/src/kv.sats"
staload BF = "wasm.bats-packages.dev/bridge/src/file.sats"
staload BAPP = "wasm.bats-packages.dev/bridge/src/app.sats"

(* How the store of a file ended, each way it was not kept its own *)
#pub datavtype file_kept =
  | FileKept of ()
  | FileNotKeptIdb of ()                 (* IndexedDB did not keep it (a browser) *)
  | FileNotKeptKv of (failure_found)     (* the app's file was not written, for this reason *)
  | FileNotKeptEmpty of ()               (* the file holds no bytes *)
  | FileNotKeptTooLarge of ()            (* over a piece's 256 MiB, or no memory for its bytes *)
  | FileNotKeptNoBook of ()              (* no book was open to store *)

#pub fn file_kept_free (kept: file_kept): void

(* What stored_file_get found: bridge's file_lookup, owned here so a chain can carry it (dispose is quire's) *)
#pub datavtype stored_lookup =
  | StoredFileFound of ([n:nat] $BF.infile(n))
  | StoredFileAbsent of ()
  | StoredFileEmpty of ()                (* the app's file holds no bytes (a browser's empty record is a found file of none) *)
  | StoredFileUnreadable of ()

(* Bytes read whole written as the app's file of the key *)
#pub fn whole_put {lk:agz}{nk:pos} (key: !$A.borrow(byte, lk, nk), nk: int nk, whole: whole_bytes): $P.promise(file_kept, $P.Chained)

(* A store of a file in IndexedDB, from the JS side (a browser), as a file_kept *)
#pub fn idb_file_kept (storing: $P.promise($IDB.stored, $P.Chained)): $P.promise(file_kept, $P.Chained)

(* f's bytes stored under the key: the app's file in the app, IndexedDB in a browser *)
#pub fn stored_file_put {lk:agz}{nk:pos}{n:nat} (key: !$A.borrow(byte, lk, nk), nk: int nk, f: !$BF.infile(n)): $P.promise(file_kept, $P.Chained)

(* The file stored under the key (by stored_file_put, or by the book's own store), as a file JS holds *)
#pub fn stored_file_get {lk:agz}{nk:pos | nk <= 1048576} (key: !$A.borrow(byte, lk, nk), nk: int nk): $P.promise(stored_lookup, $P.Chained)

(* Deletes the key where the store keeps it, and in the app the copy an app of before kept in IndexedDB under it,
   so that copy is not read in its place (stored_file_get) *)
#pub fn stored_delete {lk:agz}{nk:pos} (key: !$A.borrow(byte, lk, nk), nk: int nk): void

implement file_kept_free (kept) =
  case+ kept of
  | ~FileKept() => ()
  | ~FileNotKeptIdb() => ()
  | ~FileNotKeptKv(found) => failure_found_free(found)
  | ~FileNotKeptEmpty() => ()
  | ~FileNotKeptTooLarge() => ()
  | ~FileNotKeptNoBook() => ()

implement $P.dispose<file_kept>(kept) = file_kept_free(kept)

#pub fn stored_lookup_free (found: stored_lookup): void

implement stored_lookup_free (found) =
  case+ found of
  | ~StoredFileFound(file) => $BF.file_close(file)
  | ~StoredFileAbsent() => ()
  | ~StoredFileEmpty() => ()
  | ~StoredFileUnreadable() => ()

implement $P.dispose<stored_lookup>(found) = stored_lookup_free(found)

implement whole_put (key, nk, whole) =
  case+ whole of
  | ~WholeBytes(owner, piece, size) => let
      val @(piece_frozen, piece_bytes) = $A.freeze<byte>(piece)
      (* the bytes are read when the call is made (store_file's queue), so the piece goes back at once *)
      val putting = $KV.kv_put(key, nk, piece_bytes, size)
      val () = $A.drop<byte>(piece_frozen, piece_bytes)
      val () = piece_free(owner, $A.thaw<byte>(piece_frozen))
    in
      $P.and_then<$KV.kv_stored><file_kept>(putting, llam(stored) =>
        case+ kv_written_of(stored) of
        | ~KvKept() => $P.ret<file_kept>(FileKept())
        | ~KvNotKept(found) => $P.ret<file_kept>(FileNotKeptKv(found)))
    end
  | ~WholeEmpty() => $P.ret<file_kept>(FileNotKeptEmpty())
  | ~WholeTooLarge() => $P.ret<file_kept>(FileNotKeptTooLarge())
  | ~WholeNoBook() => $P.ret<file_kept>(FileNotKeptNoBook())

implement idb_file_kept (storing) =
  $P.and_then<$IDB.stored><file_kept>(storing, llam(status) =>
    case+ status of
    | $IDB.Stored() => $P.ret<file_kept>(FileKept())
    | $IDB.NotStored() => $P.ret<file_kept>(FileNotKeptIdb()))

implement stored_file_put (key, nk, f) =
  if $BAPP.is_native_platform() then whole_put(key, nk, file_whole(f))
  else idb_file_kept($BF.file_idb_put(key, nk, f))

(* A file read from the store as content: a file JS holds, made from its bytes *)
fn _file_of_content (content: stored_content): stored_lookup =
  case+ content of
  | ~StoredContent(owner, piece, size) => let
      val @(piece_frozen, piece_bytes) = $A.freeze<byte>(piece)
      val file = $BF.file_store(piece_bytes, size)
      val () = $A.drop<byte>(piece_frozen, piece_bytes)
      val () = piece_free(owner, $A.thaw<byte>(piece_frozen))
    in StoredFileFound(file) end
  | ~NoStoredContent() => StoredFileAbsent()
  | ~ContentUnreadable() => StoredFileUnreadable()

(* The file an app of before kept in IndexedDB under the key: found there, it is copied to the app's file of the
   key as it is read. A copy that is not kept leaves the file where it was, and is made again at the next read *)
fn _file_of_idb {lk:agz}{nk:pos} (key: $A.arr(byte, lk, nk), nk: int nk): $P.promise(stored_lookup, $P.Chained) = let
  val @(key_frozen, key_bytes) = $A.freeze<byte>(key)
  val reading = $BF.file_idb_get(key_bytes, nk)
  val () = $A.drop<byte>(key_frozen, key_bytes)
  val key = $A.thaw<byte>(key_frozen)
in
  $P.and_then<$BF.file_lookup><stored_lookup>(reading, llam(found) =>
    case+ found of
    | ~$BF.FileFound(file) => let
        val whole = file_whole(file)
        val @(key_frozen, key_bytes) = $A.freeze<byte>(key)
        val copying = whole_put(key_bytes, nk, whole)
        val () = release_bytes(key_frozen, key_bytes)
        (* ignored: the file is read from IndexedDB either way, and a read copies it again *)
        val () = $P.finish<file_kept>(copying, llam(kept) => file_kept_free(kept))
      in $P.ret<stored_lookup>(StoredFileFound(file)) end
    | ~$BF.FileAbsent() => let val () = $A.free<byte>(key) in $P.ret<stored_lookup>(StoredFileAbsent()) end
    | ~$BF.FileUnreadable() => let val () = $A.free<byte>(key) in $P.ret<stored_lookup>(StoredFileUnreadable()) end)
end

(* A read of the app's file that failed, for its cause: a file that holds nothing is its own outcome, never folded into one
   that could not be read (keyword: kv-store) *)
fn _lookup_of_cause (cause: $KV.kv_cause): stored_lookup =
  case+ cause of
  | ~$KV.FileEmpty() => StoredFileEmpty()
  | ~$KV.ViaIdb(why) => let val () = $KV.kv_cause_free($KV.ViaIdb(why)) in StoredFileUnreadable() end
  | ~$KV.FileNotHere() => StoredFileUnreadable()
  | ~$KV.FileRejected(said) => let val () = $KV.kv_cause_free($KV.FileRejected(said)) in StoredFileUnreadable() end
  | ~$KV.FileThrown(said) => let val () = $KV.kv_cause_free($KV.FileThrown(said)) in StoredFileUnreadable() end
  | ~$KV.FileUnexpected(_) => StoredFileUnreadable()

(* The file in the app: the app's file, else the copy an app of before kept in IndexedDB *)
fn _file_kv_get {lk:agz}{nk:pos | nk <= 1048576} (key: !$A.borrow(byte, lk, nk), nk: int nk): $P.promise(stored_lookup, $P.Chained) = let
  val reading = $KV.kv_get(key, nk)
  val kept_key = $A.alloc<byte>(nk)
  val () = $S.copy_from_borrow(key, 0, nk, kept_key, 0, nk, nk)
in
  $P.and_then<$KV.kv_lookup><stored_lookup>(reading, llam(found) =>
    case+ found of
    | ~$KV.KvFound(blob) => let
        val () = $A.free<byte>(kept_key)
      in $P.ret<stored_lookup>(_file_of_content(kv_lookup_content($KV.KvFound(blob)))) end
    | ~$KV.KvAbsent() => _file_of_idb(kept_key, nk)
    | ~$KV.KvUnreadable(cause) => let
        val () = $A.free<byte>(kept_key)
      in $P.ret<stored_lookup>(_lookup_of_cause(cause)) end)
end

implement stored_delete (key, nk) = let
  (* ignored: a delete that fails leaves bytes nothing reads *)
  val () = $P.finish<$KV.kv_stored>($KV.kv_delete(key, nk), llam(stored) => kv_stored_free(stored))
in
  if $BAPP.is_native_platform() then $P.finish<$IDB.stored>($IDB.idb_delete(key, nk), llam(_) => ())
  else ()
end

implement stored_file_get (key, nk) =
  if $BAPP.is_native_platform() then _file_kv_get(key, nk)
  else $P.and_then<$BF.file_lookup><stored_lookup>($BF.file_idb_get(key, nk), llam(found) =>
    case+ found of
    | ~$BF.FileFound(file) => $P.ret<stored_lookup>(StoredFileFound(file))
    | ~$BF.FileAbsent() => $P.ret<stored_lookup>(StoredFileAbsent())
    | ~$BF.FileUnreadable() => $P.ret<stored_lookup>(StoredFileUnreadable()))

end (* #target wasm *)
