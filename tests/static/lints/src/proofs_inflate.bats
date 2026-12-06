#target native

#include "share/atspre_staload.hats"

#use array as A
#use zip as Z

staload "proofs_text.sats"

(* A deflated member of a published package, inflated by the zip package's proved inflate (keyword: proofs audit,
   quire#1208): the python audit read the package with zipfile. The member is the compressed bytes
   archive[from, from + size); its bytes are written to the text array, never kept cut: one that
   inflates to more than the array is its own answer. *)

#pub datavtype inflated =
  | {length:nat | length <= TEXT_BYTES} inflated_bytes of (int length)
  | inflated_malformed of ()
  | inflated_too_large of ()

fun copy_compressed_loop {l,lc:agz}{from:nat}{size:pos | from + size <= TEXT_BYTES}{i:nat | i <= size} .<size - i>.
  (archive: !$A.arr(byte, l, TEXT_BYTES), compressed: !$A.arr(byte, lc, size), from: int from, size: int size, i: int i): void =
  if i >= size then ()
  else let
    val () = $A.set<byte>(compressed, i, $A.get<byte>(archive, from + i))
  in copy_compressed_loop(archive, compressed, from, size, i + 1) end

fun copy_out_loop {lo,lt:agz}{size:pos | size <= TEXT_BYTES}{cs:$A.cells}{i:nat | i <= size} .<size - i>.
  (out: !$A.barr(lo, size, cs), text: !$A.arr(byte, lt, TEXT_BYTES), size: int size, i: int i): void =
  if i >= size then ()
  else let
    val (_ | byte) = $A.barr_get(out, i)
    val () = $A.set<byte>(text, i, $A.int2byte(byte))
  in copy_out_loop(out, text, size, i + 1) end

#pub fn inflate_member {l,lt:agz}{from:nat}{size:pos | from + size <= TEXT_BYTES}
  (archive: !$A.arr(byte, l, TEXT_BYTES), from: int from, size: int size, text: !$A.arr(byte, lt, TEXT_BYTES)): inflated

implement inflate_member (archive, from, size, text) = let
  val compressed = $A.alloc<byte>(size)
  val () = copy_compressed_loop(archive, compressed, from, size, 0)
  val (length_proof | cells) = $A.barr_of_arr(compressed)
  val @(frozen, view) = $A.barr_freeze(cells)
  val answer = $Z.inflate_cells_proved(length_proof | view, size)
  val () = $A.cborrow_drop(frozen, view)
  val () = $A.free<byte>($A.barr_to_arr($A.barr_thaw(frozen)))
in
  case+ answer of
  | ~$Z.inflated_cells_done(_, _ | out, produced) => let
      val () = copy_out_loop(out, text, produced, 0)
      val () = $A.barr_free(out)
    in inflated_bytes(produced) end
  | ~$Z.inflated_cells_empty(_ | ) => inflated_bytes(0)
  | ~$Z.inflated_cells_malformed() => inflated_malformed()
  | ~$Z.inflated_cells_too_large() => inflated_too_large()
end
