(* hex_cases -- bytes against the hexadecimal text a test expects (keyword: test books) *)

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use builder as B

staload "text.sats"
staload "blob.sats"

(* Whether bytes are the text's: they are, up to where the next ones start, or they are others (test books) *)
#pub datavtype hex_same =
  | {e:nat} HexUpTo of int e
  | OtherHex of ()

(* The first n bytes of a against the text from at (test books) *)
#pub fun hex_same_bytes {l:agz}{c:pos}{n:nat | n <= c}{hn,h:nat} (a: !$A.arr(byte, l, c), n: int n, hex: string hn, at: int h): hex_same

(* Whether the blob holds exactly the bytes of the text; the blob is freed (test books) *)
#pub fun blob_is {hn:nat} (b: blob, hex: string hn): bool

fn _digit (c: char): int = let
  val v = $AR.byte_of_char(c)
in if v >= 97 then v - 87 else v - 48 end

fun _bytes {l:agz}{c:pos}{n:nat | n <= c}{hn,h:nat}{i:nat | i <= n} .<n - i>.
  (a: !$A.arr(byte, l, c), n: int n, hex: string hn, hn: int hn, at: int h, i: int i): hex_same =
  if i >= n then HexUpTo(at)
  else if at + 1 >= hn then OtherHex()
  else let
    val high = _digit(string_get_at_gint(hex, at))
    val low = _digit(string_get_at_gint(hex, at + 1))
  in
    if byte2int0($A.get<byte>(a, i)) <> high * 16 + low then OtherHex()
    else _bytes(a, n, hex, hn, at + 2, i + 1)
  end

implement hex_same_bytes (a, n, hex, at) = _bytes(a, n, hex, g1u2i(string1_length(hex)), at, 0)

fun _chunks {k:nat}{hn,h:nat} .<k>. (cs: !$B.rope_sized_list(k), hex: string hn, hn: int hn, at: int h): bool =
  case+ cs of
  | $B.rope_sized_nil() => at = hn
  | $B.rope_sized_cons(a, n, rest) =>
    (case+ _bytes(a, n, hex, hn, at, 0) of
     | ~HexUpTo(next) => _chunks(rest, hex, hn, next)
     | ~OtherHex() => false)

implement blob_is (b, hex) = let
  val hn = g1u2i(string1_length(hex))
  val same = (case+ b of
    | Blob(cs, _) => _chunks(cs, hex, hn, 0)): bool
  val () = blob_free(b)
in same end
