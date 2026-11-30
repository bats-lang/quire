(* cut -- the stand-in of src/cut.bats for tests/cfi (keyword: anchor-cfi, #902).
   The app's cut.bats is wasm only (it reads the text of a book through bridge), so the native test cannot
   build it. This one has the names and types of the two functions content_numbers.bats calls (cut_find
   and pieces_find) and the dataprops they return, and cuts a text of 64 KiB or more at 65535 bytes, a
   cut the real rule can make (CUTC_65535). It tests the mapping over pieces, not the rule of the cut, which
   is cut.bats's (#568) and is not copied anywhere else. *)

#include "share/atspre_staload.hats"

#use array as A

#pub dataprop CUTC($A.cells, int, int, int) =
  | {cs:$A.cells}{offset,text_len,cut:int} CUTC_stand_in(cs, offset, text_len, cut)

#pub dataprop PIECES($A.cells, int, int, int) =
  | {cs:$A.cells}{offset:nat}{text_len:int | text_len < 65536} PIECES_last(cs, offset, text_len, 1)
  | {cs:$A.cells}{offset:nat}{text_len,cut,count:int | 65536 <= text_len; 65000 <= cut; cut <= 65535}
    PIECES_more(cs, offset, text_len, count + 1)
      of (CUTC(cs, offset, text_len, cut), PIECES(cs, offset + cut, text_len - cut, count))

#pub fun cut_find {l:agz}{n:pos}{cs:$A.cells}{offset,text_len:nat | offset + text_len <= n; text_len >= 65536}
  (bytes: !$A.cborrow(l, n, cs), offset: int offset, text_len: int text_len)
  : [cut:int | 65000 <= cut; cut <= 65535] (CUTC(cs, offset, text_len, cut) | int cut)

implement cut_find {l}{n}{cs}{offset,text_len} (bytes, offset, text_len) = (CUTC_stand_in() | 65535)

fun _pieces_find {l:agz}{n:pos}{cs:$A.cells}{offset,text_len:nat | offset + text_len <= n} .<text_len>.
  (bytes: !$A.cborrow(l, n, cs), offset: int offset, text_len: int text_len)
  : [count:pos] (PIECES(cs, offset, text_len, count) | int count) =
  if text_len < 65536 then (PIECES_last{cs}{offset}{text_len}() | 1)
  else let
    val (cut_proof | cut) = cut_find(bytes, offset, text_len)
    val (rest | count) = _pieces_find(bytes, offset + cut, text_len - cut)
  in (PIECES_more(cut_proof, rest) | count + 1) end

#pub fun pieces_find {l:agz}{n:pos}{cs:$A.cells}{offset,text_len:nat | offset + text_len <= n}
  (bytes: !$A.cborrow(l, n, cs), offset: int offset, text_len: int text_len)
  : [count:pos] (PIECES(cs, offset, text_len, count) | int count)

implement pieces_find {l}{n}{cs}{offset,text_len} (bytes, offset, text_len) =
  _pieces_find(bytes, offset, text_len)
