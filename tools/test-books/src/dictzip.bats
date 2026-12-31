(* dictzip -- a .dict.dz: a gzip file whose head lists its chunks, each of 64 bytes deflated so that it inflates alone (keyword: test books) *)

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use builder as B

staload "text.sats"

(* The bytes of a chunk: few, so an article of the e2e specs spans several (test books) *)
#pub stadef CHUNK = 64

(* The chunks deflated so far, the newest first, each with its size (test books) *)
#pub datavtype pieces(int) =
  | PiecesNil(0) of ()
  | {k,c:nat} PiecesCons(k + 1) of ($B.rope_sized_list(c), int, pieces(k))

#pub vtypedef pieces_v = [k:nat] pieces(k)

(* A dictzip being made: the chunk being filled, how many of its bytes are, the bytes in all, and the chunks before it.
   A full chunk waits for the next byte, since the last chunk ends another way (test books) *)
#pub datavtype dictzip =
  | {l:agz}{f:nat | f <= CHUNK} Dictzip of ($A.arr(byte, l, CHUNK), int f, int, pieces_v)

#pub fun dictzip_create (): dictzip

(* The dictzip with the text's bytes after its own (test books) *)
#pub fun dictzip_text (z: dictzip, t: !text): dictzip

(* Appends the whole file (test books) *)
#pub fun put_dictzip (r: !$B.sized_rope, z: dictzip): void

(* The bits not yet written, as a number, and the weight of the next one, 1 to 128: deflate fills a byte from its low bit (test books) *)
typedef bits = @(int, int)

fn _bit (r: !$B.sized_rope, s: bits, one: bool): bits = let
  val @(waiting, weight) = s
  val filled = (if one then waiting + weight else waiting): int
in
  if weight >= 128 then let val () = put_low(r, filled) in @(0, 1) end
  else @(filled, weight * 2)
end

(* The low count bits of code, the highest first, as a Huffman code is written; weight is the highest one's (test books) *)
fun _code {k:nat} .<k>. (r: !$B.sized_rope, s: bits, code: int, weight: int, count: int k): bits =
  if count <= 0 then s
  else let
    val one = (code >= weight): bool
    val s = _bit(r, s, one)
  in _code(r, s, (if one then code - weight else code), weight / 2, count - 1) end

(* A byte in deflate's fixed code (RFC 1951 3.2.6): 8 bits from 48 for 0 to 143, 9 bits from 400 for 144 to 255 (test books) *)
fn _literal (r: !$B.sized_rope, s: bits, v: int): bits =
  if v < 144 then _code(r, s, 48 + v, 128, 8) else _code(r, s, 256 + v, 256, 9)

fun _literals {l:agz}{f:nat | f <= CHUNK}{i:nat | i <= f} .<f - i>.
  (r: !$B.sized_rope, s: bits, chunk: !$A.arr(byte, l, CHUNK), f: int f, i: int i): bits =
  if i >= f then s
  else let
    val s = _literal(r, s, byte2int0($A.get<byte>(chunk, i)))
  in _literals(r, s, chunk, f, i + 1) end

(* The byte begun, if any, with zeros in the rest of it (test books) *)
fn _aligned (r: !$B.sized_rope, s: bits): void = let
  val @(waiting, weight) = s
in if weight > 1 then put_low(r, waiting) else () end

fun _bytes_of {k:nat} .<k>. (cs: !$B.rope_sized_list(k), total: int): int =
  case+ cs of
  | $B.rope_sized_nil() => total
  | $B.rope_sized_cons(_, n, rest) => _bytes_of(rest, total + n)

(* The chunk's first f bytes deflated, before the pieces: one block of the fixed code, the last chunk's marked final, any
   other followed by an empty stored block, which is zlib's full flush (test books) *)
fn _deflated {l:agz}{f:nat | f <= CHUNK} (chunk: !$A.arr(byte, l, CHUNK), f: int f, last: bool, ps: pieces_v): pieces_v = let
  val r = $B.sized_rope_create()
  val s = _bit(r, @(0, 1), last)
  val s = _bit(r, s, true)
  val s = _bit(r, s, false)
  val s = _literals(r, s, chunk, f, 0)
  (* the end of the block: seven zero bits (test books) *)
  val s = _code(r, s, 0, 64, 7)
  val () = (if last then _aligned(r, s)
    else let
      val s = _code(r, s, 0, 4, 3)
      val () = _aligned(r, s)
      val () = put_u16_little(r, 0)
    in put_u16_little(r, 65535) end): void
  val cs = $B.sized_rope_chunks(r)
  val size = _bytes_of(cs, 0)
in PiecesCons(cs, size, ps) end

fun _fed {l,m:agz}{c:pos}{n:nat | n <= c}{i:nat | i <= n}{f:nat | f <= CHUNK} .<n - i>.
  (chunk: !$A.arr(byte, l, CHUNK), f: int f, ps: pieces_v, a: !$A.arr(byte, m, c), n: int n, i: int i): @([g:nat | g <= CHUNK] int g, pieces_v) =
  if i >= n then @(f, ps)
  else let
    val b = $A.get<byte>(a, i)
  in
    if f >= 64 then let
      val ps = _deflated(chunk, f, false, ps)
      val () = $A.set<byte>(chunk, 0, b)
    in _fed(chunk, 1, ps, a, n, i + 1) end
    else let
      val () = $A.set<byte>(chunk, f, b)
    in _fed(chunk, f + 1, ps, a, n, i + 1) end
  end

implement dictzip_create () = Dictzip($A.alloc<byte>(64), 0, 0, PiecesNil())

implement dictzip_text (z, t) =
  case+ z of
  | ~Dictzip(chunk, f, total, ps) =>
    (case+ t of
     | Text(a, n) => let
         val @(g, ps) = _fed(chunk, f, ps, a, n, 0)
       in Dictzip(chunk, g, total + n, ps) end)

fun _reversed {j,k:nat} .<j>. (ps: pieces(j), onto: pieces(k)): pieces(j + k) =
  case+ ps of
  | ~PiecesNil() => onto
  | ~PiecesCons(cs, size, rest) => _reversed(rest, PiecesCons(cs, size, onto))

fun _count {k:nat} .<k>. (ps: !pieces(k), count: int): int =
  case+ ps of
  | PiecesNil() => count
  | PiecesCons(_, _, rest) => _count(rest, count + 1)

fun _put_sizes {k:nat} .<k>. (r: !$B.sized_rope, ps: !pieces(k)): void =
  case+ ps of
  | PiecesNil() => ()
  | PiecesCons(_, size, rest) => let
      val () = put_u16_little(r, size)
    in _put_sizes(r, rest) end

fun _put_chunks {k:nat} .<k>. (r: !$B.sized_rope, cs: $B.rope_sized_list(k)): void =
  case+ cs of
  | ~$B.rope_sized_nil() => ()
  | ~$B.rope_sized_cons(a, n, rest) => let
      val t = Text(a, n)
      val () = put_text(r, t)
      val () = text_free(t)
    in _put_chunks(r, rest) end

fun _put_pieces {k:nat} .<k>. (r: !$B.sized_rope, ps: pieces(k)): void =
  case+ ps of
  | ~PiecesNil() => ()
  | ~PiecesCons(cs, _, rest) => let
      val () = _put_chunks(r, cs)
    in _put_pieces(r, rest) end

implement put_dictzip (r, z) =
  case+ z of
  | ~Dictzip(chunk, f, total, ps) => let
      val newest_first = _deflated(chunk, f, true, ps)
      val ps = _reversed(newest_first, PiecesNil())
      val () = $A.free<byte>(chunk)
      val count = _count(ps, 0)
      (* gzip's head: deflate, FEXTRA and FNAME, no time, level 2, Unix (test books) *)
      val () = put_u16_little(r, 35615)
      val () = put_low(r, 8)
      val () = put_low(r, 12)
      val () = put_u32_little(r, 0)
      val () = put_low(r, 2)
      val () = put_low(r, 3)
      (* the extra field, all of it the subfield RA: version 1, the bytes of a chunk, how many chunks, the size of each (test books) *)
      val () = put_u16_little(r, 10 + 2 * count)
      val () = put(r, "RA")
      val () = put_u16_little(r, 6 + 2 * count)
      val () = put_u16_little(r, 1)
      val () = put_u16_little(r, 64)
      val () = put_u16_little(r, count)
      val () = _put_sizes(r, ps)
      val () = put(r, "test.dict")
      val () = put_low(r, 0)
      val () = _put_pieces(r, ps)
      (* the CRC-32, left 0: the app reads chunks, not the whole file, and does not check it (test books) *)
      val () = put_u32_little(r, 0)
    in put_u32_little(r, total) end
