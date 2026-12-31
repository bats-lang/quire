(* named_record -- the records that are stored under two keys: one of their own when their choices are written by name, and
   the one they had before names (record_choices.bats says which, and why; quire#1632, quire#1633, keyword: named key).
   A read takes the record of names, and the other one only when there is none. A save writes the form of before names, and
   takes away the record of names in the same step, which would else be read in its place at the next start *)

#target wasm begin

#include "share/atspre_staload.hats"
#use array as A
#use arith as AR
#use promise as P

staload "book.sats"
staload "mem.sats"
staload "notice.sats"
staload "record_choices.sats"
staload "stored_key.sats"
staload KV = "wasm.bats-packages.dev/bridge/src/kv.sats"

(* The most bytes a key here has: its text's 16 and a book's 14 digits *)
#define KEY_MOST 30

fun _text_put {l:agz}{n:nat}{text_len:nat | text_len <= n}{i:nat | i <= text_len} .<text_len - i>.
  (key: !$A.arr(byte, l, n), text: string text_len, text_len: int text_len, i: int i): void =
  if i >= text_len then ()
  else let
    val () = $A.write_byte(key, i, $AR.byte_of_char(string_get_at(text, i)))
  in _text_put(key, text, text_len, i + 1) end

(* lettered's bytes from its i-th on (a key of before names: a letter and the book's 14 digits), at key[at + i - 1, ...) *)
fun _digits_put {l,lettered_l:agz}{n:nat}{at:nat | at + 14 <= n}{i:pos | i <= 15} .<15 - i>.
  (key: !$A.arr(byte, l, n), at: int at, lettered: !$A.arr(byte, lettered_l, 15), i: int i): void =
  if i >= 15 then ()
  else let
    val () = $A.set<byte>(key, at + i - 1, $A.get<byte>(lettered, i))
  in _digits_put(key, at, lettered, i + 1) end

fn _plain_key (text: key_text): [l:agz][n:pos | n <= KEY_MOST] @($A.arr(byte, l, n), int n) = let
  val text_len = g1u2i(string1_length(text))
  val key = $A.alloc<byte>(text_len)
  val () = _text_put(key, text, text_len, 0)
in @(key, text_len) end

fn _book_key (text: key_text, id_high: int, id_low: int): [l:agz][n:pos | n <= KEY_MOST] @($A.arr(byte, l, n), int n) = let
  val text_len = g1u2i(string1_length(text))
  val key = $A.alloc<byte>(text_len + 14)
  val () = _text_put(key, text, text_len, 0)
  val lettered = lib_key(97, id_high, id_low)
  val () = _digits_put(key, text_len, lettered, 1)
  val () = $A.free<byte>(lettered)
in @(key, text_len + 14) end

(* The key of record that begins with text (record_choices.bats) *)
fn _key_of (text: key_text, record: !stored_record): [l:agz][n:pos | n <= KEY_MOST] @($A.arr(byte, l, n), int n) =
  case+ record of
  | SettingsStored() => _plain_key(text)
  | DictionariesStored() => _plain_key(text)
  | SyncStoreStored() => _plain_key(text)
  | LastSyncStored() => _plain_key(text)
  | AnnotationsStored(id_high, id_low) => _book_key(text, id_high, id_low)
  | UnimportedStored(id_high, id_low) => _book_key(text, id_high, id_low)

fn _lookup (text: key_text, record: !stored_record): $P.promise($KV.kv_lookup, $P.Chained) = let
  val @(key, key_len) = _key_of(text, record)
  val @(key_frozen, key_bytes) = $A.freeze<byte>(key)
  val reading = $KV.kv_get(key_bytes, key_len)
  val () = release_bytes(key_frozen, key_bytes)
in reading end

#pub fn stored_bytes_free (found: stored_bytes): void

implement stored_bytes_free (found) =
  case+ found of
  | ~StoredBytes(bytes, _) => $A.free<byte>(bytes)
  | ~NothingStored() => ()
  | ~StoredUnreadable() => ()

implement $P.dispose<stored_bytes>(found) = stored_bytes_free(found)

#pub fn stored_content_free (found: stored_content): void

implement stored_content_free (found) =
  case+ found of
  | ~StoredContent(owner, piece, _) => piece_free(owner, piece)
  | ~NoStoredContent() => ()
  | ~ContentUnreadable() => ()

implement $P.dispose<stored_content>(found) = stored_content_free(found)

(* The record read, whole: the one of names, else the one of before names. A record of names that cannot be read is
   unreadable, and the other, which is older, is not taken for it *)
#pub fn stored_record_bytes (record: stored_record): $P.promise(stored_bytes, $P.Chained)

implement stored_record_bytes (record) = let
  val named = _lookup(named_key_text(record), record)
in
  $P.and_then<$KV.kv_lookup><stored_bytes>(named, llam(found) =>
    case+ found of
    | ~$KV.KvFound(blob) => let
        val () = stored_record_free(record)
      in $P.ret<stored_bytes>(kv_lookup_bytes($KV.KvFound(blob))) end
    | ~$KV.KvUnreadable(cause) => let
        val () = stored_record_free(record)
      in $P.ret<stored_bytes>(kv_lookup_bytes($KV.KvUnreadable(cause))) end
    | ~$KV.KvAbsent() => let
        val numbered = _lookup(numbered_key_text(record), record)
        val () = stored_record_free(record)
      in $P.and_then<$KV.kv_lookup><stored_bytes>(numbered, llam(older) => $P.ret<stored_bytes>(kv_lookup_bytes(older))) end)
end

(* The same, as content (in a piece), for a record that can be over 1 MiB *)
#pub fn stored_record_content (record: stored_record): $P.promise(stored_content, $P.Chained)

implement stored_record_content (record) = let
  val named = _lookup(named_key_text(record), record)
in
  $P.and_then<$KV.kv_lookup><stored_content>(named, llam(found) =>
    case+ found of
    | ~$KV.KvFound(blob) => let
        val () = stored_record_free(record)
      in $P.ret<stored_content>(kv_lookup_content($KV.KvFound(blob))) end
    | ~$KV.KvUnreadable(cause) => let
        val () = stored_record_free(record)
      in $P.ret<stored_content>(kv_lookup_content($KV.KvUnreadable(cause))) end
    | ~$KV.KvAbsent() => let
        val numbered = _lookup(numbered_key_text(record), record)
        val () = stored_record_free(record)
      in $P.and_then<$KV.kv_lookup><stored_content>(numbered, llam(older) => $P.ret<stored_content>(kv_lookup_content(older))) end)
end

(* A batch's operation at out[at, ...) as far as its key's end: the operation (1 a put, 2 a delete), the key's length, a u16
   little-endian, and the key *)
fn _operation_put {l,key_l:agz}{owner:addr}{n:nat}{key_len:nat | key_len <= KEY_MOST}{at:nat | at + 3 + key_len <= n}{operation:nat | operation < 256}
  (out: !$A.arrx(byte, l, n, owner), at: int at, operation: int operation, key: $A.arr(byte, key_l, key_len), key_len: int key_len): void = let
  val () = $A.write_byte(out, at, operation)
  val () = $A.write_byte(out, at + 1, key_len)
  val () = $A.write_byte(out, at + 2, 0)
  val @(key_frozen, key_bytes) = $A.freeze<byte>(key)
  val () = $A.write_borrow(out, at + 3, key_bytes, key_len)
in release_bytes(key_frozen, key_bytes) end

(* value, the record in the form of before names, stored under its key of then, and the record of names taken away, both or
   neither (keyword: kv-journal). A save that was not kept is said, as kv_save_checked says it *)
#pub fn stored_record_put {value_l:agz}{value_len:pos | value_len <= 16777216}
  (record: stored_record, value: !$A.borrow(byte, value_l, value_len), value_len: int value_len): void

implement stored_record_put (record, value, value_len) = let
  val @(numbered_key, numbered_len) = _key_of(numbered_key_text(record), record)
  val @(named_key, named_len) = _key_of(named_key_text(record), record)
  val () = stored_record_free(record)
  val size = 10 + numbered_len + value_len + named_len
in
  case+ piece_new(size) of
  | ~NoPiece() => let
      val () = $A.free<byte>(numbered_key)
      val () = $A.free<byte>(named_key)
    in save_failed() end
  | ~Piece(owner, out) => let
      val () = _operation_put(out, 0, 1, numbered_key, numbered_len)
      val () = $A.write_i32(out, 3 + numbered_len, value_len)
      val () = $A.write_borrow(out, 7 + numbered_len, value, value_len)
      val () = _operation_put(out, 7 + numbered_len + value_len, 2, named_key, named_len)
      val @(out_frozen, out_bytes) = $A.freeze<byte>(out)
      val () = kv_save_checked($KV.kv_write_all(out_bytes, size))
      val () = $A.drop<byte>(out_frozen, out_bytes)
    in piece_free(owner, $A.thaw<byte>(out_frozen)) end
end

(* The record taken away in both its forms, or in neither: one left would be read in place of the other *)
#pub fn stored_record_delete (record: stored_record): $P.promise($KV.kv_stored, $P.Chained)

implement stored_record_delete (record) = let
  val @(numbered_key, numbered_len) = _key_of(numbered_key_text(record), record)
  val @(named_key, named_len) = _key_of(named_key_text(record), record)
  val () = stored_record_free(record)
  val size = 6 + numbered_len + named_len
  val out = $A.alloc<byte>(size)
  val () = _operation_put(out, 0, 2, numbered_key, numbered_len)
  val () = _operation_put(out, 3 + numbered_len, 2, named_key, named_len)
  val @(out_frozen, out_bytes) = $A.freeze<byte>(out)
  val deleting = $KV.kv_write_all(out_bytes, size)
  val () = release_bytes(out_frozen, out_bytes)
in deleting end

end (* #target wasm *)
