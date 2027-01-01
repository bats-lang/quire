(* deflate -- the bits of a DEFLATE stream (RFC 1951) and the zlib stream around it, written by the fixed code (3.2.6) or as stored
   blocks (3.2.4); no package has a compressor, and what the specs need is a stream that inflates, not a small one (keyword: test books) *)

#include "share/atspre_staload.hats"

#use array as A
#use builder as B

staload "text.sats"
staload "blob.sats"

(* The bits not yet written, as a number, and how many there are (fewer than 8): deflate fills a byte from its low bit (test books) *)
#pub typedef bit_state = @(int, int)

#pub fun bits_start (): bit_state

(* The low count bits of v, the lowest first, as an extra value is written (test books) *)
#pub fun bits_put {c:nat | c <= 16} (r: !$B.sized_rope, s: bit_state, v: int, count: int c): bit_state

(* The low count bits of code, the highest first, as a Huffman code is written (test books) *)
#pub fun bits_code {c:nat | c <= 16} (r: !$B.sized_rope, s: bit_state, code: int, count: int c): bit_state

(* The byte begun, if any, with zeros in the rest of it (test books) *)
#pub fun bits_finish (r: !$B.sized_rope, s: bit_state): void

(* A literal byte in the fixed code (test books) *)
#pub fun bits_literal (r: !$B.sized_rope, s: bit_state, v: int): bit_state

(* The end of a block in the fixed code (test books) *)
#pub fun bits_end_of_block (r: !$B.sized_rope, s: bit_state): bit_state

(* A copy of length 3 to 258 from a distance of 1 to 32768 bytes back, in the fixed code (test books) *)
#pub fun bits_copy {len:int | 3 <= len; len <= 258}{dist:int | 1 <= dist; dist <= 32768}
  (r: !$B.sized_rope, s: bit_state, len: int len, dist: int dist): bit_state

(* The block header of a final block in the fixed code: what begins a stream made of one (test books) *)
#pub fun bits_begin_fixed (r: !$B.sized_rope): bit_state

(* Every byte of the blob as a literal of one final block of the fixed code (test books) *)
#pub fun deflate_fixed (src: !blob): blob

(* Every byte of the blob in stored blocks of at most 65535 bytes (test books) *)
#pub fun deflate_stored (src: !blob): blob

(* A zlib stream: its header, the deflate stream, and the Adler-32 of what it inflates to (test books) *)
#pub fun zlib_wrap (deflated: !blob, adler: uint): blob

implement bits_start () = @(0, 0)

fn _power (c: int): int =
  if c <= 0 then 1 else if c = 1 then 2 else if c = 2 then 4 else if c = 3 then 8 else if c = 4 then 16
  else if c = 5 then 32 else if c = 6 then 64 else 128

fun _drain {k:nat} .<k>. (r: !$B.sized_rope, w: int, c: int, k: int k): bit_state =
  if k <= 0 then @(w, c)
  else if c >= 8 then let
    val () = put_low(r, w)
  in _drain(r, w / 256, c - 8, k - 1) end
  else @(w, c)

implement bits_put (r, s, v, count) = let
  val @(w, c) = s
in _drain(r, w + v * _power(c), c + count, 3) end

fun _reversed {k:nat} .<k>. (code: int, count: int k, acc: int): int =
  if count <= 0 then acc else _reversed(code / 2, count - 1, acc * 2 + code mod 2)

implement bits_code (r, s, code, count) = bits_put(r, s, _reversed(code, count, 0), count)

implement bits_finish (r, s) = let
  val @(w, c) = s
in if c > 0 then put_low(r, w) else () end

(* The fixed code's symbol: 0 to 143 in 8 bits from 48, 144 to 255 in 9 from 400, 256 to 279 in 7 from 0, 280 to 287 in 8 from 192 (test books) *)
fn _symbol (r: !$B.sized_rope, s: bit_state, sym: int): bit_state =
  if sym < 144 then bits_code(r, s, 48 + sym, 8)
  else if sym < 256 then bits_code(r, s, 400 + sym - 144, 9)
  else if sym < 280 then bits_code(r, s, sym - 256, 7)
  else bits_code(r, s, 192 + sym - 280, 8)

implement bits_literal (r, s, v) = _symbol(r, s, v)

implement bits_end_of_block (r, s) = _symbol(r, s, 256)

implement bits_begin_fixed (r) = let
  val s = bits_put(r, bits_start(), 1, 1)
in bits_put(r, s, 1, 2) end

fun _power_of {k:nat | k <= 15} .<k>. (c: int k): int =
  if c <= 0 then 1 else 2 * _power_of(c - 1)

(* floor(log2 m) for m of at least 1, looking at most fuel halvings deep (test books) *)
fun _log2 {k:nat} .<k>. (m: int, fuel: int k): [e:nat | e <= k] int e =
  if fuel <= 0 then 0
  else if m < 2 then 0
  else 1 + _log2(m / 2, fuel - 1)

(* A length symbol is 257 + the length - 3 below 11 and, above it, four to each number of extra bits, from 1 (RFC 1951 3.2.5) (test books) *)
fn _length_code {len:int | 3 <= len; len <= 258} (r: !$B.sized_rope, s: bit_state, len: int len): bit_state =
  if len <= 10 then _symbol(r, s, 254 + len)
  else if len >= 258 then _symbol(r, s, 285)
  else let
    val m = len - 3
    val l = _log2(m, 8)
  in
    if l >= 2 then let
      val e = l - 2
      val sym = 261 + 4 * e + (m / _power_of(e)) mod 4
      val s1 = _symbol(r, s, sym)
    in bits_put(r, s1, m mod _power_of(e), e) end
    else _symbol(r, s, 254 + len)
  end

(* A distance symbol is the distance - 1 below 4 and, above it, two to each number of extra bits, from 1; its code is 5 bits (test books) *)
fn _distance_code {dist:int | 1 <= dist; dist <= 32768} (r: !$B.sized_rope, s: bit_state, dist: int dist): bit_state =
  if dist <= 4 then bits_code(r, s, dist - 1, 5)
  else let
    val m = dist - 1
    val l = _log2(m, 15)
  in
    if l >= 1 then let
      val e = l - 1
      val sym = 2 * e + 2 + (m / _power_of(e)) mod 2
      val s1 = bits_code(r, s, sym, 5)
    in bits_put(r, s1, m mod _power_of(e), e) end
    else bits_code(r, s, dist - 1, 5)
  end

implement bits_copy (r, s, len, dist) = let
  val s1 = _length_code(r, s, len)
in _distance_code(r, s1, dist) end

fun _literal_bytes {l:agz}{c:pos}{n:nat | n <= c}{i:nat | i <= n} .<n - i>.
  (r: !$B.sized_rope, s: bit_state, a: !$A.arr(byte, l, c), n: int n, i: int i): bit_state =
  if i >= n then s
  else _literal_bytes(r, bits_literal(r, s, byte2int0($A.get<byte>(a, i))), a, n, i + 1)

fun _literal_chunks {k:nat} .<k>. (r: !$B.sized_rope, s: bit_state, cs: !$B.rope_sized_list(k)): bit_state =
  case+ cs of
  | $B.rope_sized_nil() => s
  | $B.rope_sized_cons(a, n, rest) => _literal_chunks(r, _literal_bytes(r, s, a, n, 0), rest)

implement deflate_fixed (src) = let
  val r = $B.sized_rope_create()
  val s = bits_begin_fixed(r)
  val s = (case+ src of
    | Blob(cs, _) => _literal_chunks(r, s, cs)): bit_state
  val s = bits_end_of_block(r, s)
  val () = bits_finish(r, s)
in blob_of_rope(r) end

(* A stored block's head: the final flag in a byte of its own, then LEN and its complement, low byte first (test books) *)
fn _stored_head (r: !$B.sized_rope, final: bool, len: int): void = let
  val () = put_low(r, (if final then 1 else 0): int)
  val () = put_u16_little(r, len)
in put_u16_little(r, 65535 - len) end

(* The bytes of a chunk, a block started when the last one is full; left is what the open block still takes, remaining what the
   blob still holds, the open block's included (test books) *)
fun _stored_bytes {l:agz}{c:pos}{n:nat | n <= c}{i:nat | i <= n} .<n - i>.
  (r: !$B.sized_rope, a: !$A.arr(byte, l, c), n: int n, i: int i, left: int, remaining: int): @(int, int) =
  if i >= n then @(left, remaining)
  else if left <= 0 then let
    val take = (if remaining > 65535 then 65535 else remaining): int
    val () = _stored_head(r, remaining <= 65535, take)
    val () = put_low(r, byte2int0($A.get<byte>(a, i)))
  in _stored_bytes(r, a, n, i + 1, take - 1, remaining - 1) end
  else let
    val () = put_low(r, byte2int0($A.get<byte>(a, i)))
  in _stored_bytes(r, a, n, i + 1, left - 1, remaining - 1) end

fun _stored_chunks {k:nat} .<k>. (r: !$B.sized_rope, cs: !$B.rope_sized_list(k), left: int, remaining: int): void =
  case+ cs of
  | $B.rope_sized_nil() => ()
  | $B.rope_sized_cons(a, n, rest) => let
      val @(left1, remaining1) = _stored_bytes(r, a, n, 0, left, remaining)
    in _stored_chunks(r, rest, left1, remaining1) end

implement deflate_stored (src) = let
  val r = $B.sized_rope_create()
  val size = blob_size(src)
  val () = (if size <= 0 then _stored_head(r, true, 0)
    else (case+ src of
      | Blob(cs, _) => _stored_chunks(r, cs, 0, size))): void
in blob_of_rope(r) end

implement zlib_wrap (deflated, adler) = let
  val r = $B.sized_rope_create()
  (* 0x78: deflate with a 32 KiB window; 0x01: the fastest level, and a header that is a multiple of 31 *)
  val () = put_low(r, 120)
  val () = put_low(r, 1)
  val () = put_blob(r, deflated)
  val () = put_uint_big(r, adler)
in blob_of_rope(r) end
