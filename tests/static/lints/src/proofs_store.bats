#target native

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR

staload "lint_text.sats"
staload "proofs_text.sats"

(* The strings of the proofs audit and its failures (keyword: proofs audit, quire#1208). The strings are one array
   of TEXT_BYTES bytes, the store: [0, VERDICTS_FILE_MOST) holds the verdicts file, the rest the strings the run
   keeps (the paths, labels, scopes and files of the sources, the names of the rows without a verdict), one after
   the other from STRINGS_FIRST; the first is `quire`, the scope of every source that is not of a package. A
   string that does not fit is said (`# the strings of the run`) and counted as a failure, and the caller keeps
   nothing of it. A failure is anything that makes the run's answer incomplete: it is said where it happens and
   counted, and a run with one fails. *)

#pub stadef VERDICTS_FILE_MOST = 262144
#pub macdef VERDICTS_FILE_MOST = 262144
#pub stadef STRINGS_FIRST = VERDICTS_FILE_MOST
#pub macdef STRINGS_FIRST = VERDICTS_FILE_MOST
stadef QUIRE_LENGTH = 5
macdef QUIRE_LENGTH = 5

(* The next free byte of the store *)
val g_store_top = ref<[top:int | STRINGS_FIRST + QUIRE_LENGTH <= top; top <= TEXT_BYTES] int top>(STRINGS_FIRST + QUIRE_LENGTH)

val g_failures = ref<[count:nat] int count>(0)

#pub fn note_failure (): void

implement note_failure () = !g_failures := !g_failures + 1

#pub fn failure_count (): [count:nat] int count

implement failure_count () = !g_failures

(* `quire`, the scope of a source that is not of a package *)
#pub fn quire_scope (): span

implement quire_scope () = @(STRINGS_FIRST, STRINGS_FIRST + QUIRE_LENGTH)

(* ============================================================
   Keeping a string
   ============================================================ *)

#pub datavtype kept =
  | kept_span of (span)
  | kept_none of ()

#pub typedef store_mark = [top:int | STRINGS_FIRST + QUIRE_LENGTH <= top; top <= TEXT_BYTES] int top

(* Where the store ends now, to put it back there with store_rewind when what follows is kept only to be looked up *)
#pub fn store_mark (): store_mark

implement store_mark () = !g_store_top

#pub fn store_rewind (mark: store_mark): void

implement store_rewind (mark) = !g_store_top := mark

fn store_full (length: int): kept = let
  val () = print! ("# the strings of the run are more than ", TEXT_BYTES - STRINGS_FIRST, " bytes: one of ", length)
  val () = println! (" bytes is not kept, and the run fails")
  val () = note_failure()
in kept_none() end

fun put_text_loop {l:agz}{top:nat}{length:nat | top + length <= TEXT_BYTES}{i:nat | i <= length} .<length - i>.
  (store: !$A.arr(byte, l, TEXT_BYTES), top: int top, text: string length, length: int length, i: int i): void =
  if i >= length then ()
  else let
    val () = $A.set<byte>(store, top + i, $A.int2byte($AR.low_byte(char2int0(string_get_at(text, i)))))
  in put_text_loop(store, top, text, length, i + 1) end

(* The store, with `quire` in it *)
#pub fn store_new (): [l:agz] $A.arr(byte, l, TEXT_BYTES)

implement store_new () = let
  val store = $A.alloc<byte>(TEXT_BYTES)
  val () = put_text_loop(store, STRINGS_FIRST, "quire", QUIRE_LENGTH, 0)
in store end

(* The text kept at the end of the store *)
#pub fn keep_text {l:agz}{length:nat} (store: !$A.arr(byte, l, TEXT_BYTES), text: string length): kept

implement keep_text (store, text) = let
  val length = g1u2i(string1_length(text))
  val top = !g_store_top
in
  if top + length > TEXT_BYTES then store_full(length)
  else let
    val () = put_text_loop(store, top, text, length, 0)
    val () = !g_store_top := top + length
  in kept_span(@(top, top + length)) end
end

fun put_range_loop {l,ls:agz}{m:pos}{top:nat}{from:nat}{length:nat | top + length <= TEXT_BYTES; from + length <= m}
  {i:nat | i <= length} .<length - i>.
  (store: !$A.arr(byte, l, TEXT_BYTES), top: int top, source: !$A.arr(byte, ls, m), from: int from, length: int length, i: int i): void =
  if i >= length then ()
  else let
    val () = $A.set<byte>(store, top + i, $A.get<byte>(source, from + i))
  in put_range_loop(store, top, source, from, length, i + 1) end

(* The bytes source[from, upto) of source[0, n) kept at the end of the store *)
#pub fn keep_range {l,ls:agz}{m:pos}{n:nat | n <= m}{from:nat | from <= n}{upto:nat | from <= upto; upto <= n}
  (store: !$A.arr(byte, l, TEXT_BYTES), source: !$A.arr(byte, ls, m), n: int n, from: int from, upto: int upto): kept

implement keep_range (store, source, n, from, upto) = let
  val top = !g_store_top
in
  if top + (upto - from) > TEXT_BYTES then store_full(upto - from)
  else let
    val () = put_range_loop(store, top, source, from, upto - from, 0)
    val () = !g_store_top := top + (upto - from)
  in kept_span(@(top, top + (upto - from))) end
end

(* The path's first `upto` bytes kept at the end of the store *)
#pub fn keep_path {l,lp:agz}{upto:nat | upto <= PATH_ROOM}
  (store: !$A.arr(byte, l, TEXT_BYTES), path: !$A.arr(byte, lp, PATH_ARRAY), upto: int upto): kept

implement keep_path (store, path, upto) = keep_range(store, path, PATH_ARRAY, 0, upto)

(* ============================================================
   A path of the store's strings, for the file package
   ============================================================ *)

(* The span put at the end of a path being built *)
#pub fn path_add_span {l,ls:agz} (path: !$A.arr(byte, l, PATH_ARRAY), at: path_end, store: !$A.arr(byte, ls, TEXT_BYTES), span: span): path_end

implement path_add_span (path, at, store, span) = let
  val @(from, upto) = span
in path_add_range(path, at, store, TEXT_BYTES, from, upto) end
