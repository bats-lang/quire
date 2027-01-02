(* deflate -- the bits of a DEFLATE stream (RFC 1951) and the zlib stream around it, written by the fixed code (3.2.6) or as stored
   blocks (3.2.4); no package has a compressor, and what the specs need is a stream that inflates, is cut into blocks as zlib's is (the app inflates in steps of blocks), and is small when its bytes repeat (keyword: test books) *)

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use builder as B

staload "text.sats"
staload "blob.sats"

(* The bits not yet written, as a number, and how many there are (fewer than 8, by the type): deflate fills a byte from its low bit (test books) *)
#pub typedef bit_state = [c:nat | c < 8] @(int, int c)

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

(* The blob deflated as a real compressor shapes it: repeats as copies, and a block ended at 16383 symbols, zlib's default, so a
   large entry inflates in many blocks (the app inflates in steps of blocks) and a repetitive one is small; the fixed code (test books) *)
#pub fun deflate_fixed (src: !blob): blob

(* Every byte of the blob in stored blocks of at most 65535 bytes (test books) *)
#pub fun deflate_stored (src: !blob): blob

(* A zlib stream: its header, the deflate stream, and the Adler-32 of what it inflates to (test books) *)
#pub fun zlib_wrap (deflated: !blob, adler: uint): blob

implement bits_start () = @(0, 0)

fun _power_of {k:nat | k <= 15} .<k>. (c: int k): int =
  if c <= 0 then 1 else 2 * _power_of(c - 1)

fun _drain {c:nat} .<c>. (r: !$B.sized_rope, w: int, c: int c): bit_state =
  if c >= 8 then let
    val () = put_low(r, w)
  in _drain(r, w / 256, c - 8) end
  else @(w, c)

implement bits_put (r, s, v, count) = let
  val @(w, c) = s
in _drain(r, w + v * _power_of(c), c + count) end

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

(* How many low bits of m are under its two highest (test books) *)
fn _bits_under_two {m:int | 4 <= m; m < 32768} (m: int m): [e:int | 1 <= e; e <= 13] int e =
  if m < 8 then 1 else if m < 16 then 2 else if m < 32 then 3 else if m < 64 then 4 else if m < 128 then 5
  else if m < 256 then 6 else if m < 512 then 7 else if m < 1024 then 8 else if m < 2048 then 9
  else if m < 4096 then 10 else if m < 8192 then 11 else if m < 16384 then 12 else 13

(* A length symbol is 257 + the length - 3 below 11 and, above it, four to each number of extra bits, from 1 (RFC 1951 3.2.5) (test books) *)
fn _length_code {len:int | 3 <= len; len <= 258} (r: !$B.sized_rope, s: bit_state, len: int len): bit_state =
  if len <= 10 then _symbol(r, s, 254 + len)
  else if len >= 258 then _symbol(r, s, 285)
  else let
    val m = len - 3
    val e = _bits_under_two(m) - 1
    val sym = 261 + 4 * e + (m / _power_of(e)) mod 4
    val s1 = _symbol(r, s, sym)
  in bits_put(r, s1, m mod _power_of(e), e) end

(* A distance symbol is the distance - 1 below 4 and, above it, two to each number of extra bits, from 1; its code is 5 bits (test books) *)
fn _distance_code {dist:int | 1 <= dist; dist <= 32768} (r: !$B.sized_rope, s: bit_state, dist: int dist): bit_state =
  if dist <= 4 then bits_code(r, s, dist - 1, 5)
  else let
    val m = dist - 1
    val e = _bits_under_two(m)
    val sym = 2 * e + 2 + (m / _power_of(e)) mod 2
    val s1 = bits_code(r, s, sym, 5)
  in bits_put(r, s1, m mod _power_of(e), e) end

implement bits_copy (r, s, len, dist) = let
  val s1 = _length_code(r, s, len)
in _distance_code(r, s1, dist) end

#define BLOCK_SYMBOLS 16383
#define HASH_SIZE 65536
#define COPY_MAX 258
#define DISTANCE_MAX 32768

(* The block being written: whether its header said final, and how many symbols it still takes (test books) *)
typedef block_state = @(bit_state, bool, int)

(* A block begun when remaining bytes are left: final when they fit in it, one symbol a byte at most (test books) *)
fn _block_begin (r: !$B.sized_rope, s: bit_state, remaining: int): block_state = let
  val final = remaining <= BLOCK_SYMBOLS
  val s1 = bits_put(r, s, (if final then 1 else 0): int, 1)
in @(bits_put(r, s1, 1, 2), final, BLOCK_SYMBOLS) end

(* The block a symbol goes in: the one begun, or the next one when it is full (test books) *)
fn _block_room (r: !$B.sized_rope, b: block_state, remaining: int): block_state =
  if b.2 > 0 then b else _block_begin(r, bits_end_of_block(r, b.0), remaining)

fn _literal (r: !$B.sized_rope, b: block_state, v: int): block_state = @(bits_literal(r, b.0, v), b.1, b.2 - 1)

(* Where the last place of these three bytes is kept (test books) *)
fn _hash_at {l:agz}{c:pos}{n:nat | n <= c}{i:nat | i + 3 <= n} (a: !$A.arr(byte, l, c), n: int n, i: int i): [h:nat | h < HASH_SIZE] int h = let
  val x = byte2int0($A.get<byte>(a, i))
  val y = byte2int0($A.get<byte>(a, i + 1))
  val z = byte2int0($A.get<byte>(a, i + 2))
in $AR.low_byte(x * 33 + y * 7 + z) * 256 + $AR.low_byte(x + y * 5 + z * 37) end

(* The place last kept for a hash, if any (test books) *)
datavtype place_kept =
  | {p:nat} PlaceKept of int p
  | NoPlaceKept of ()

(* The place kept at h: the table holds one more than it, and 0 where it has none, as it is made (test books) *)
fn _place_kept {t:agz}{h:nat | h < HASH_SIZE} (places: !$A.arr(Int, t, HASH_SIZE), h: int h): place_kept = let
  val after = $A.get<Int>(places, h)
in if after > 0 then PlaceKept(after - 1) else NoPlaceKept() end

(* How many bytes from i are those from p, an earlier place, counting on from m (test books) *)
fun _same_bytes {l:agz}{c:pos}{n:nat | n <= c}{p,i:nat | p < i}{m:nat | m <= COPY_MAX; i + m <= n} .<COPY_MAX - m>.
  (a: !$A.arr(byte, l, c), n: int n, p: int p, i: int i, m: int m): [t:nat | t <= COPY_MAX; i + t <= n] int t =
  if m >= COPY_MAX then m
  else if i + m >= n then m
  else if byte2int0($A.get<byte>(a, p + m)) = byte2int0($A.get<byte>(a, i + m)) then _same_bytes(a, n, p, i, m + 1)
  else m

(* The bytes of a chunk from i, a copy where the last place of its next three bytes, kept one more than it is (0 is none), holds the same
   bytes; a place kept for an earlier chunk is only a guess, which the comparison judges (test books) *)
fun _deflate_bytes {l,t:agz}{c:pos}{n:nat | n <= c}{i:nat | i <= n} .<n - i>.
  (r: !$B.sized_rope, b: block_state, a: !$A.arr(byte, l, c), n: int n, places: !$A.arr(Int, t, HASH_SIZE), i: int i, remaining: int): block_state =
  if i >= n then b
  else let
    val b = _block_room(r, b, remaining)
  in
    if i + 3 > n then let
      val b = _literal(r, b, byte2int0($A.get<byte>(a, i)))
    in _deflate_bytes(r, b, a, n, places, i + 1, remaining - 1) end
    else let
      val h = _hash_at(a, n, i)
      val kept = _place_kept(places, h)
      val () = $A.set<Int>(places, h, i + 1)
      val @(same, back) = (case+ kept of
        | ~NoPlaceKept() => @(0, 1)
        | ~PlaceKept(p) => if p >= i then @(0, 1) else if i - p > DISTANCE_MAX then @(0, 1)
          else let val m = _same_bytes(a, n, p, i, 0) in @(m, i - p) end):
        [m:nat | m <= COPY_MAX; i + m <= n] [d:pos | d <= DISTANCE_MAX] @(int m, int d)
    in
      if same < 3 then let
        val b = _literal(r, b, byte2int0($A.get<byte>(a, i)))
      in _deflate_bytes(r, b, a, n, places, i + 1, remaining - 1) end
      else let
        val b = @(bits_copy(r, b.0, same, back), b.1, b.2 - 1): block_state
      in _deflate_bytes(r, b, a, n, places, i + same, remaining - same) end
    end
  end

fun _deflate_chunks {t:agz}{k:nat} .<k>.
  (r: !$B.sized_rope, b: block_state, cs: !$B.rope_sized_list(k), places: !$A.arr(Int, t, HASH_SIZE), remaining: int): block_state =
  case+ cs of
  | $B.rope_sized_nil() => b
  | $B.rope_sized_cons(a, n, rest) => _deflate_chunks(r, _deflate_bytes(r, b, a, n, places, 0, remaining), rest, places, remaining - n)

implement deflate_fixed (src) = let
  val r = $B.sized_rope_create()
  val places = $A.alloc<Int>(HASH_SIZE)
  val size = blob_size(src)
  val b = _block_begin(r, bits_start(), size)
  val b = (case+ src of
    | Blob(cs, _) => _deflate_chunks(r, b, cs, places, size)): block_state
  val () = $A.free<Int>(places)
  val s = bits_end_of_block(r, b.0)
  (* copies can end the bytes in a block that did not say it is the last: an empty one does *)
  val s = (if b.1 then s else let val last = _block_begin(r, s, 0) in bits_end_of_block(r, last.0) end): bit_state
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
