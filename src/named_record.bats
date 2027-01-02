(* named_record -- the records that are stored under two keys: one of their own when their choices are written by name, and
   the one they had before names (record_choices.bats says which, and why; quire#1632, quire#1633, keyword: named key).
   A read takes the record of names, and the other one only when there is none. A save writes the record of names alone; a
   deletion takes both away.

   What a newer Quire wrote is not written over (keyword: newer form). This version writes the forms with names, so a later
   one is one that does not begin as they do: where it is, a save or a delete leaves both records as they are, and the reader
   is told once. A record's key of names is looked up in the transaction that would write, so one a newer Quire in another tab
   wrote a moment ago counts too. Every change of a record of two keys is made here, by _change_unless_newer; a book's record
   is told by newer_form_of_book *)

#target wasm begin

#include "share/atspre_staload.hats"
#use array as A
#use arith as AR
#use promise as P

staload "book.sats"
staload "mem.sats"
staload "notice.sats"
staload "record_choices.sats"
staload "stored_file.sats"
staload "stored_key.sats"
staload KV = "wasm.bats-packages.dev/bridge/src/kv.sats"
staload KU = "wasm.bats-packages.dev/bridge/src/kv_update.sats"
staload BD = "wasm.bats-packages.dev/bridge/src/decompress.sats"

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

(* Whether what is stored is in a later form than this Quire writes *)
#pub datatype newer_form =
  | NewerFormPresent
  | NewerFormAbsent

(* The form of a book's record, by its header: "QREC", the kind, the format's version and the least version that reads it,
   which is 1, or 2 with names (record_choices.bats) *)
#pub fn newer_form_of_book {l:agz}{n:nat} (record: !$A.arr(byte, l, n), n: int n): newer_form

implement newer_form_of_book (record, n) =
  if n < 7 then NewerFormAbsent()
  else if byte2int0($A.get<byte>(record, 0)) <> 81 then NewerFormAbsent()
  else if byte2int0($A.get<byte>(record, 1)) <> 82 then NewerFormAbsent()
  else if byte2int0($A.get<byte>(record, 2)) <> 69 then NewerFormAbsent()
  else if byte2int0($A.get<byte>(record, 3)) <> 67 then NewerFormAbsent()
  else if byte2int0($A.get<byte>(record, 6)) > 2 then NewerFormPresent()
  else NewerFormAbsent()

(* What is of a later form, each said once a session: a save at each page turn is not a banner at each *)
#pub datatype newer_kind =
  | NewerSettings | NewerDictionaries | NewerSyncStore | NewerLastSync | NewerAnnotations | NewerUnimported
  | NewerBook

val _settings_said = ref<bool>(false)
val _dictionaries_said = ref<bool>(false)
val _sync_store_said = ref<bool>(false)
val _last_sync_said = ref<bool>(false)
val _annotations_said = ref<bool>(false)
val _unimported_said = ref<bool>(false)
val _book_said = ref<bool>(false)

fn _said_cell (kind: newer_kind): ref(bool) =
  case+ kind of
  | NewerSettings() => _settings_said
  | NewerDictionaries() => _dictionaries_said
  | NewerSyncStore() => _sync_store_said
  | NewerLastSync() => _last_sync_said
  | NewerAnnotations() => _annotations_said
  | NewerUnimported() => _unimported_said
  | NewerBook() => _book_said

(* A change of what is of kind was not made, for a later form is there *)
#pub fn newer_form_said (kind: newer_kind): void

implement newer_form_said (kind) = let
  val cell = _said_cell(kind)
in
  if !cell then ()
  else let
    val () = !cell := true
  in notice_say(KeptForNewerQuire()) end
end

fn _kind_of (record: !stored_record): newer_kind =
  case+ record of
  | SettingsStored() => NewerSettings()
  | DictionariesStored() => NewerDictionaries()
  | SyncStoreStored() => NewerSyncStore()
  | LastSyncStored() => NewerLastSync()
  | AnnotationsStored(_, _) => NewerAnnotations()
  | UnimportedStored(_, _) => NewerUnimported()

(* What a save or a delete of a record came to *)
#pub datatype record_change =
  | RecordChanged      (* it is made *)
  | RecordLeftToNewer  (* a later form is there: nothing was written or deleted, and the reader is told *)
  | RecordNotChanged   (* it could not be read or written: nothing was, and it is sent again at the next save of the library *)

#pub implement $P.dispose<record_change>(_) = ()

(* How the form with names that this Quire writes of a record begins (record_choices.bats) *)
fn _head_of (record: !stored_record): [head_len:pos | head_len <= 4] string head_len =
  case+ record of
  | SettingsStored() => "{"
  | DictionariesStored() => "QDC2"
  | SyncStoreStored() => "QS3\n"
  | LastSyncStored() => "QS2\n"
  | AnnotationsStored(_, _) => "QA4\n"
  | UnimportedStored(_, _) => "QO2\n"

fun _begins_as {l:agz}{head_len:nat | head_len <= 4}{i:nat | i <= head_len} .<head_len - i>.
  (bytes: !$A.arr(byte, l, 4), head: string head_len, head_len: int head_len, i: int i): bool =
  if i >= head_len then true
  else if byte2int0($A.get<byte>(bytes, i)) <> char2int0(string_get_at(head, i)) then false
  else _begins_as(bytes, head, head_len, i + 1)

(* The form of what a key of names holds, by how it begins *)
fn _form_of_named {n:nat}{head_len:pos | head_len <= 4} (blob: !$BD.dblob(n), head: string head_len): newer_form = let
  val head_len = g1u2i(string1_length(head))
in
  if $BD.blob_len(blob) < head_len then NewerFormPresent()
  else let
    val bytes = $A.alloc<byte>(4)
    val () = $BD.blob_read(blob, 0, bytes, head_len)
    val own = _begins_as(bytes, head, head_len, 0)
    val () = $A.free<byte>(bytes)
  in if own then NewerFormAbsent() else NewerFormPresent() end
end

(* What an update of a record writes, from what its key of names holds: the batch, or nothing over a later form *)
fn _decide_change {l:agz}{size:pos}{head_len:pos | head_len <= 4}
  (named: $KV.kv_lookup, head: string head_len, batch: $A.arr(byte, l, size), size: int size): $KU.kv_writeback =
  case+ named of
  | ~$KV.KvAbsent() => $KU.KvWriteBatch(batch, size)
  | ~$KV.KvFound(blob) => let
      val form = _form_of_named(blob, head)
      val () = $BD.blob_free(blob)
    in
      case+ form of
      | NewerFormAbsent() => $KU.KvWriteBatch(batch, size)
      | NewerFormPresent() => let val () = $A.free<byte>(batch) in $KU.KvKeep() end
    end
  | ~$KV.KvUnreadable(cause) => let
      val () = $KV.kv_cause_free(cause)
      val () = $A.free<byte>(batch)
    in $KU.KvKeep() end

(* A change that was not kept is sent again at the next save of the library, as a book's is (library.bats's shadows; quire#1670,
   keyword: unkept change). Each change sent is held here, its batch copied, until it is kept or left to a newer form; one
   of the same record sent after it takes its place, so an older one is never written over a newer *)
datatype change_reach =
  | RecordPut       (* the record put *)
  | RecordPutWhole  (* the record put, and each key beside it put or deleted (stored_record_put_whole) *)
  | BesideChanged   (* what is beside it put or deleted (stored_beside_put, stored_beside_change) *)
  | RecordDeleted   (* the record deleted, and what is beside it that it names (stored_record_delete_whole) *)

datatype change_answer =
  | AnswerAwaited
  | NotKept

(* The most bytes a batch is: a value's most, its key and its lengths *)
#define BATCH_MOST 1048037

(* Each with the serial it was sent with *)
datavtype held_changes(int) =
  | HeldNil(0) of ()
  | {count:nat}{l:agz}{size:pos | size <= BATCH_MOST}
    HeldCons(count + 1) of (stored_record, change_reach, int, change_answer, $A.arr(byte, l, size), int size, held_changes(count))

val _held_changes = ref<[count:nat] held_changes(count)>(HeldNil())
val _last_serial = ref<int>(0)

fun _held_free {count:nat} .<count>. (held: held_changes(count)): void =
  case+ held of
  | ~HeldNil() => ()
  | ~HeldCons(record, _, _, _, batch, _, rest) => let
      val () = stored_record_free(record)
      val () = $A.free<byte>(batch)
    in _held_free(rest) end

fn _held_take (): [count:nat] held_changes(count) = let
  var taken: [count:nat] held_changes(count) = HeldNil()
  val () = ref_exch_elt<[count:nat] held_changes(count)>(_held_changes, taken)
in taken end

fn _held_put {count:nat} (held: held_changes(count)): void = let
  var previous: [count:nat] held_changes(count) = held
  val () = ref_exch_elt<[count:nat] held_changes(count)>(_held_changes, previous)
in _held_free(previous) end

fn _record_copy (record: !stored_record): stored_record =
  case+ record of
  | SettingsStored() => SettingsStored()
  | DictionariesStored() => DictionariesStored()
  | SyncStoreStored() => SyncStoreStored()
  | LastSyncStored() => LastSyncStored()
  | AnnotationsStored(id_high, id_low) => AnnotationsStored(id_high, id_low)
  | UnimportedStored(id_high, id_low) => UnimportedStored(id_high, id_low)

fn _same_record (record: !stored_record, other: !stored_record): bool =
  case+ record of
  | SettingsStored() => (case+ other of SettingsStored() => true | _ => false)
  | DictionariesStored() => (case+ other of DictionariesStored() => true | _ => false)
  | SyncStoreStored() => (case+ other of SyncStoreStored() => true | _ => false)
  | LastSyncStored() => (case+ other of LastSyncStored() => true | _ => false)
  | AnnotationsStored(id_high, id_low) => (case+ other of
    | AnnotationsStored(other_high, other_low) => if id_high = other_high then id_low = other_low else false
    | _ => false)
  | UnimportedStored(id_high, id_low) => (case+ other of
    | UnimportedStored(other_high, other_low) => if id_high = other_high then id_low = other_low else false
    | _ => false)

(* Whether a change of a record takes the place of an earlier one of it: a put of what it puts, a whole put and a delete of
   every one *)
fn _takes_place_of (later: change_reach, earlier: change_reach): bool =
  case+ later of
  | RecordDeleted() => true
  | RecordPutWhole() => true
  | RecordPut() => (case+ earlier of BesideChanged() => false | RecordPutWhole() => false | RecordPut() => true | RecordDeleted() => true)
  | BesideChanged() => (case+ earlier of BesideChanged() => true | RecordPutWhole() => false | RecordPut() => false | RecordDeleted() => false)

(* held, without the changes of record whose place one of this reach takes *)
fun _held_without {count:nat} .<count>. (held: held_changes(count), record: !stored_record, reach: change_reach): [left:nat] held_changes(left) =
  case+ held of
  | ~HeldNil() => HeldNil()
  | ~HeldCons(other, other_reach, serial, answer, batch, size, rest) =>
    if (if _same_record(record, other) then _takes_place_of(reach, other_reach) else false) then let
      val () = stored_record_free(other)
      val () = $A.free<byte>(batch)
    in _held_without(rest, record, reach) end
    else HeldCons(other, other_reach, serial, answer, batch, size, _held_without(rest, record, reach))

(* A change about to be sent, held until it is answered: its serial *)
fn _change_hold {l:agz}{size:pos | size <= BATCH_MOST}
  (record: !stored_record, reach: change_reach, batch: $A.arr(byte, l, size), size: int size): @(int, [sent:agz] $A.arr(byte, sent, size)) = let
  val serial = !_last_serial + 1
  val () = !_last_serial := serial
  val copy = $A.alloc<byte>(size)
  val @(batch_frozen, batch_bytes) = $A.freeze<byte>(batch)
  val () = $A.write_borrow(copy, 0, batch_bytes, size)
  val () = $A.drop<byte>(batch_frozen, batch_bytes)
  val held = _held_without(_held_take(), record, reach)
  val () = _held_put(HeldCons(_record_copy(record), reach, serial, AnswerAwaited(), copy, size, held))
in @(serial, $A.thaw<byte>(batch_frozen)) end

(* Whether held has a change of record *)
fun _held_of {count:nat} .<count>. (held: !held_changes(count), record: !stored_record): bool =
  case+ held of
  | HeldNil() => false
  | HeldCons(other, _, _, _, _, _, rest) => if _same_record(record, other) then true else _held_of(rest, record)

(* The change sent with this serial is made, or left to a newer form: held no more, unless an older one of its record is, which
   would be written over it when sent again: then it is sent again after that one. One whose place was taken is not there *)
fun _held_settled {count:nat} .<count>. (held: held_changes(count), settled: int): [left:nat] held_changes(left) =
  case+ held of
  | ~HeldNil() => HeldNil()
  | ~HeldCons(record, reach, serial, answer, batch, size, rest) =>
    if serial = settled then
      if _held_of(rest, record) then HeldCons(record, reach, serial, NotKept(), batch, size, rest)
      else let
        val () = stored_record_free(record)
        val () = $A.free<byte>(batch)
      in rest end
    else HeldCons(record, reach, serial, answer, batch, size, _held_settled(rest, settled))

(* The change sent with this serial was not kept: to be sent again, if no later one took its place *)
fun _held_not_kept {count:nat} .<count>. (held: held_changes(count), not_kept: int): held_changes(count) =
  case+ held of
  | ~HeldNil() => HeldNil()
  | ~HeldCons(record, reach, serial, answer, batch, size, rest) =>
    if serial = not_kept then HeldCons(record, reach, serial, NotKept(), batch, size, rest)
    else HeldCons(record, reach, serial, answer, batch, size, _held_not_kept(rest, not_kept))

(* What only a record named, which a change that was not kept no longer names (keyword: unkept change): each key is held here
   until a change of its record is made, the one sent again or one sent since, and is deleted then. So the files stay while
   the record stored names them, and go with the last one that does. (Not sending such a change again would not do: the next
   one of its record, made from what the reader sees, leaves them out as well.) A change left to a later form keeps them, for
   that form may name them *)
datavtype released_keys(int) =
  | ReleasedNil(0) of ()
  | {count:nat}{l:agz} ReleasedCons(count + 1) of (stored_record, $A.arr(byte, l, 15), released_keys(count))

val _released_keys = ref<[count:nat] released_keys(count)>(ReleasedNil())

datatype released_end =
  | ReleasedDeleted
  | ReleasedKept

fun _released_free {count:nat} .<count>. (released: released_keys(count)): void =
  case+ released of
  | ~ReleasedNil() => ()
  | ~ReleasedCons(record, key, rest) => let
      val () = stored_record_free(record)
      val () = $A.free<byte>(key)
    in _released_free(rest) end

fn _released_take (): [count:nat] released_keys(count) = let
  var taken: [count:nat] released_keys(count) = ReleasedNil()
  val () = ref_exch_elt<[count:nat] released_keys(count)>(_released_keys, taken)
in taken end

fn _released_put {count:nat} (released: released_keys(count)): void = let
  var previous: [count:nat] released_keys(count) = released
  val () = ref_exch_elt<[count:nat] released_keys(count)>(_released_keys, previous)
in _released_free(previous) end

(* key, of what only record named, deleted once a change of record is made: for the caller of one that was not kept *)
#pub fn stored_key_release {key_l:agz} (record: stored_record, key: $A.arr(byte, key_l, 15)): void

implement stored_key_release (record, key) = _released_put(ReleasedCons(record, key, _released_take()))

(* released, without the keys of record, which are deleted or kept *)
fun _released_without {count:nat} .<count>. (released: released_keys(count), record: !stored_record, ending: released_end): [left:nat] released_keys(left) =
  case+ released of
  | ~ReleasedNil() => ReleasedNil()
  | ~ReleasedCons(other, key, rest) =>
    if _same_record(record, other) then let
      val () = stored_record_free(other)
      val @(key_frozen, key_bytes) = $A.freeze<byte>(key)
      val () = (case+ ending of
        | ReleasedDeleted() => stored_delete(key_bytes, 15)
        | ReleasedKept() => ())
      val () = release_bytes(key_frozen, key_bytes)
    in _released_without(rest, record, ending) end
    else ReleasedCons(other, key, _released_without(rest, record, ending))

(* A change of record of this reach is made or left to a later form: the end of the keys released from record. What is put beside
   a record does not change what the record names *)
fn _released_settle (record: stored_record, reach: change_reach, ending: released_end): void = let
  val () = (case+ reach of
    | BesideChanged() => ()
    | RecordPut() => _released_put(_released_without(_released_take(), record, ending))
    | RecordPutWhole() => _released_put(_released_without(_released_take(), record, ending))
    | RecordDeleted() => _released_put(_released_without(_released_take(), record, ending)))
in stored_record_free(record) end

(* The batch written in the transaction that finds no later form under record's key of names (keyword: kv-update). An update that
   read the key and wrote nothing found a later form there: _decide_change keeps nothing else *)
fn _change_unless_newer {l:agz}{size:pos | size <= BATCH_MOST}
  (record: stored_record, reach: change_reach, batch: $A.arr(byte, l, size), size: int size): $P.promise(record_change, $P.Chained) = let
  val @(serial, batch) = _change_hold(record, reach, batch, size)
  val changed = _record_copy(record)
  val kind = _kind_of(record)
  val head = _head_of(record)
  val @(key, key_len) = _key_of(named_key_text(record), record)
  val () = stored_record_free(record)
  val @(key_frozen, key_bytes) = $A.freeze<byte>(key)
  val updating = $KU.kv_update(key_bytes, key_len, llam(named) => _decide_change(named, head, batch, size))
  val () = release_bytes(key_frozen, key_bytes)
in
  $P.and_then<$KU.kv_updated><record_change>(updating, llam(updated) =>
    case+ updated of
    | ~$KU.KvUpdated() => let
        val () = _held_put(_held_settled(_held_take(), serial))
        val () = _released_settle(changed, reach, ReleasedDeleted())
      in $P.ret<record_change>(RecordChanged()) end
    | ~$KU.KvKeptAsRead() => let
        val () = _held_put(_held_settled(_held_take(), serial))
        val () = _released_settle(changed, reach, ReleasedKept())
        val () = newer_form_said(kind)
      in $P.ret<record_change>(RecordLeftToNewer()) end
    | ~$KU.KvUpdateUnreadable(cause) => let
        val () = _held_put(_held_not_kept(_held_take(), serial))
        val () = stored_record_free(changed)
        val () = $KV.kv_cause_free(cause)
      in $P.ret<record_change>(RecordNotChanged()) end
    | ~$KU.KvNotUpdated(stored) => let
        val () = _held_put(_held_not_kept(_held_take(), serial))
        val () = stored_record_free(changed)
        val () = kv_stored_free(stored)
      in $P.ret<record_change>(RecordNotChanged()) end)
end

(* The end of a change nothing waits for: one that was not kept is said, as kv_save_checked says it *)
#pub fn record_change_end (changing: $P.promise(record_change, $P.Chained)): void

implement record_change_end (changing) = $P.finish<record_change>(changing, llam(change) =>
  case+ change of
  | RecordChanged() => ()
  | RecordLeftToNewer() => ()
  | RecordNotChanged() => save_failed())

(* Sends again each of held that was not kept; one still awaited stays held *)
fun _unkept_send {count:nat} .<count>. (held: held_changes(count)): void =
  case+ held of
  | ~HeldNil() => ()
  | ~HeldCons(record, reach, serial, answer, batch, size, rest) => let
      val () = _unkept_send(rest)
    in
      case+ answer of
      | NotKept() => record_change_end(_change_unless_newer(record, reach, batch, size))
      | AnswerAwaited() => _held_put(HeldCons(record, reach, serial, answer, batch, size, _held_take()))
    end

(* The changes of the records of two keys that were not kept, sent again (keyword: unkept change) *)
#pub fn unkept_changes_send (): void

implement unkept_changes_send () = _unkept_send(_held_take())

(* Keys beside a record, changed with it in one batch, so that all of them are kept or none, and are sent again together
   (keyword: unkept change); the index is the bytes their operations take in the batch. They are left as they are with a
   record of a later form (keyword: newer form), as an annotation's CFIs are: it may need them, and this version cannot tell *)
#pub datavtype beside_keys(int) =
  | BesideNil(0) of ()
  | {l:agz}{key_len:pos | key_len <= 30}{rest_size:nat}
    BesideKeyDeleted(3 + key_len + rest_size) of ($A.arr(byte, l, key_len), int key_len, beside_keys(rest_size))
  | {l,value_l:agz}{key_len:pos | key_len <= 30}{capacity:pos}{value_len:pos | value_len <= capacity}{rest_size:nat}
    BesideKeyPut(7 + key_len + value_len + rest_size) of
      ($A.arr(byte, l, key_len), int key_len, $A.arr(byte, value_l, capacity), int value_len, beside_keys(rest_size))

fun _beside_size {size:nat} .<size>. (keys: !beside_keys(size)): int size =
  case+ keys of
  | BesideNil() => 0
  | BesideKeyDeleted(_, key_len, rest) => 3 + key_len + _beside_size(rest)
  | BesideKeyPut(_, key_len, _, value_len, rest) => 7 + key_len + value_len + _beside_size(rest)

(* The operations of keys at batch[at, at + size) *)
fun _beside_put {l:agz}{n,at,size:nat | at + size <= n} .<size>. (batch: !$A.arr(byte, l, n), at: int at, keys: beside_keys(size)): void =
  case+ keys of
  | ~BesideNil() => ()
  | ~BesideKeyDeleted(key, key_len, rest) => let
      val () = _operation_put(batch, at, 2, key, key_len)
    in _beside_put(batch, at + 3 + key_len, rest) end
  | ~BesideKeyPut(key, key_len, value, value_len, rest) => let
      val () = _operation_put(batch, at, 1, key, key_len)
      val () = $A.write_i32(batch, at + 3 + key_len, value_len)
      val @(value_frozen, value_bytes) = $A.freeze<byte>(value)
      val @(used, unused) = $A.borrow_split<byte>(value_frozen, value_bytes, value_len)
      val () = $A.write_borrow(batch, at + 7 + key_len, used, value_len)
      val value_bytes = $A.borrow_join<byte>(value_frozen, used, unused)
      val () = release_bytes(value_frozen, value_bytes)
    in _beside_put(batch, at + 7 + key_len + value_len, rest) end

(* value put under key, as a batch of one operation, with room after it for size bytes of others *)
fn _put_batch {key_l,value_l:agz}{key_len:nat | key_len <= KEY_MOST}{value_len:pos}{size:nat | value_len + size <= 1048000}
  (key: $A.arr(byte, key_l, key_len), key_len: int key_len, value: !$A.borrow(byte, value_l, value_len), value_len: int value_len, size: int size)
  : [l:agz] $A.arr(byte, l, 7 + key_len + value_len + size) = let
  val batch = $A.alloc<byte>(7 + key_len + value_len + size)
  val () = _operation_put(batch, 0, 1, key, key_len)
  val () = $A.write_i32(batch, 3 + key_len, value_len)
  val () = $A.write_borrow(batch, 7 + key_len, value, value_len)
in batch end

(* value, the record in the form with names, stored under its key of names, unless a later form is there; the record of before
   names is left as it was, for an older Quire, in a tab still open or put back, to go on with (keyword: named key). A
   batch is one allocation, so a value is under 1 MiB: a record of annotations over it is not stored, and the reader is told
   (annot.bats, keyword: annotation-count) *)
#pub fn stored_record_save {value_l:agz}{value_len:pos | value_len <= 1048000}
  (record: stored_record, value: !$A.borrow(byte, value_l, value_len), value_len: int value_len): $P.promise(record_change, $P.Chained)

implement stored_record_save (record, value, value_len) = let
  val @(key, key_len) = _key_of(named_key_text(record), record)
  val batch = _put_batch(key, key_len, value, value_len, 0)
in _change_unless_newer(record, RecordPut(), batch, 7 + key_len + value_len) end

(* The same, for a save nothing waits for *)
#pub fn stored_record_put {value_l:agz}{value_len:pos | value_len <= 1048000}
  (record: stored_record, value: !$A.borrow(byte, value_l, value_len), value_len: int value_len): void

implement stored_record_put (record, value, value_len) = record_change_end(stored_record_save(record, value, value_len))

(* The same, with every key beside the record: what was stored beside it is then what keys say, whichever changes before this
   one were not kept *)
#pub fn stored_record_put_whole {value_l:agz}{value_len:pos}{size:nat | value_len + size <= 1048000}
  (record: stored_record, value: !$A.borrow(byte, value_l, value_len), value_len: int value_len, keys: beside_keys(size)): void

implement stored_record_put_whole (record, value, value_len, keys) = let
  val @(key, key_len) = _key_of(named_key_text(record), record)
  val size = _beside_size(keys)
  val batch = _put_batch(key, key_len, value, value_len, size)
  val () = _beside_put(batch, 7 + key_len + value_len, keys)
in record_change_end(_change_unless_newer(record, RecordPutWhole(), batch, 7 + key_len + value_len + size)) end

(* Keys beside a record changed, and not the record *)
#pub fn stored_beside_change {size:pos | size <= 1048000} (record: stored_record, keys: beside_keys(size)): void

implement stored_beside_change (record, keys) = let
  val size = _beside_size(keys)
  val batch = $A.alloc<byte>(size)
  val () = _beside_put(batch, 0, keys)
in record_change_end(_change_unless_newer(record, BesideChanged(), batch, size)) end

(* value under a key of its own (a letter and a book's 14 digits), of what record holds, put as record is: not while a
   later form is there, whose choices this version may not know, so that value would leave out what is of them *)
#pub fn stored_beside_put {key_l,value_l:agz}{value_len:pos | value_len <= 1048000}
  (record: stored_record, key: $A.arr(byte, key_l, 15), value: !$A.borrow(byte, value_l, value_len), value_len: int value_len): void

implement stored_beside_put (record, key, value, value_len) = let
  val batch = _put_batch(key, 15, value, value_len, 0)
in record_change_end(_change_unless_newer(record, BesideChanged(), batch, 22 + value_len)) end

(* The record deleted in both its forms, for one left would be read in place of the other, unless a later form is there,
   which is then left with the one of before names beside it *)
#pub fn stored_record_delete (record: stored_record): $P.promise(record_change, $P.Chained)

(* The same, with the keys beside it that only it names *)
#pub fn stored_record_delete_whole {size:nat | size <= 1040000} (record: stored_record, keys: beside_keys(size)): $P.promise(record_change, $P.Chained)

implement stored_record_delete (record) = stored_record_delete_whole(record, BesideNil())

implement stored_record_delete_whole (record, keys) = let
  val @(numbered_key, numbered_len) = _key_of(numbered_key_text(record), record)
  val @(named_key, named_len) = _key_of(named_key_text(record), record)
  val deletes_size = 6 + numbered_len + named_len
  val size = deletes_size + _beside_size(keys)
  val batch = $A.alloc<byte>(size)
  val () = _operation_put(batch, 0, 2, numbered_key, numbered_len)
  val () = _operation_put(batch, 3 + numbered_len, 2, named_key, named_len)
  val () = _beside_put(batch, deletes_size, keys)
in _change_unless_newer(record, RecordDeleted(), batch, size) end

end (* #target wasm *)
