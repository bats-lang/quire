(* blob -- bytes made once and read more than once, with their checksums (keyword: test books) *)

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use builder as B

staload "text.sats"

(* The chunks of a rope and how many bytes they hold in all (test books) *)
#pub datavtype blob =
  | {k:nat}{n:nat} Blob of ($B.rope_sized_list(k), int n)

(* The blob of the bytes a rope holds (test books) *)
#pub fun blob_of_rope (r: $B.sized_rope): blob

#pub fun blob_size (b: !blob): [n:nat] int n

#pub fun blob_free (b: blob): void

(* Appends the bytes of the blob; the blob is still whole (test books) *)
#pub fun put_blob (r: !$B.sized_rope, b: !blob): void

(* The CRC-32 of the blob, the polynomial of ZIP and PNG (test books) *)
#pub fun blob_crc32 (b: !blob): uint

(* The Adler-32 of the blob, the checksum of a zlib stream (test books) *)
#pub fun blob_adler32 (b: !blob): uint

(* Appends x as four bytes, the low one first (test books) *)
#pub fun put_uint_little (r: !$B.sized_rope, x: uint): void

(* Appends x as four bytes, the high one first (test books) *)
#pub fun put_uint_big (r: !$B.sized_rope, x: uint): void

(* The bytes of the blob as lower case hexadecimal digits: for the tests, which read what a short blob holds (test books) *)
#pub fun blob_print_hex (b: !blob): void

fun _bytes_of {k,t:nat} .<k>. (cs: !$B.rope_sized_list(k), total: int t): [n:nat] int n =
  case+ cs of
  | $B.rope_sized_nil() => total
  | $B.rope_sized_cons(_, n, rest) => _bytes_of(rest, total + n)

implement blob_of_rope (r) = let
  val cs = $B.sized_rope_chunks(r)
  val size = _bytes_of(cs, 0)
in Blob(cs, size) end

implement blob_size (b) =
  case+ b of
  | Blob(_, n) => n

fun _free_chunks {k:nat} .<k>. (cs: $B.rope_sized_list(k)): void = $B.rope_sized_list_free(cs)

implement blob_free (b) =
  case+ b of
  | ~Blob(cs, _) => _free_chunks(cs)

fun _put_bytes {l:agz}{c:pos}{n:nat | n <= c}{i:nat | i <= n} .<n - i>.
  (r: !$B.sized_rope, a: !$A.arr(byte, l, c), n: int n, i: int i): void =
  if i >= n then ()
  else let
    val () = put_low(r, byte2int0($A.get<byte>(a, i)))
  in _put_bytes(r, a, n, i + 1) end

fun _put_chunks {k:nat} .<k>. (r: !$B.sized_rope, cs: !$B.rope_sized_list(k)): void =
  case+ cs of
  | $B.rope_sized_nil() => ()
  | $B.rope_sized_cons(a, n, rest) => let
      val () = _put_bytes(r, a, n, 0)
    in _put_chunks(r, rest) end

implement put_blob (r, b) =
  case+ b of
  | Blob(cs, _) => _put_chunks(r, cs)

(* One step of the CRC-32 for a byte: eight shifts, each xoring the polynomial in when a 1 left (test books) *)
fun _crc_bits {k:nat} .<k>. (c: uint, k: int k): uint =
  if k <= 0 then c
  else if (c land 1u) = 1u then _crc_bits((c >> 1) lxor 0xEDB88320u, k - 1)
  else _crc_bits(c >> 1, k - 1)

fn _crc_step (c: uint, v: int): uint = _crc_bits(c lxor g0int2uint_int_uint(v), 8)

fun _crc_bytes {l:agz}{c:pos}{n:nat | n <= c}{i:nat | i <= n} .<n - i>.
  (a: !$A.arr(byte, l, c), n: int n, i: int i, crc: uint): uint =
  if i >= n then crc
  else _crc_bytes(a, n, i + 1, _crc_step(crc, byte2int0($A.get<byte>(a, i))))

fun _crc_chunks {k:nat} .<k>. (cs: !$B.rope_sized_list(k), crc: uint): uint =
  case+ cs of
  | $B.rope_sized_nil() => crc
  | $B.rope_sized_cons(a, n, rest) => _crc_chunks(rest, _crc_bytes(a, n, 0, crc))

implement blob_crc32 (b) =
  case+ b of
  | Blob(cs, _) => _crc_chunks(cs, 0xFFFFFFFFu) lxor 0xFFFFFFFFu

(* Adler-32: a is 1 plus the bytes, b the sum of the a's, each modulo 65521; both stay below 2^17 between the reductions (test books) *)
fun _adler_bytes {l:agz}{c:pos}{n:nat | n <= c}{i:nat | i <= n} .<n - i>.
  (a: !$A.arr(byte, l, c), n: int n, i: int i, x: int, y: int): @(int, int) =
  if i >= n then @(x, y)
  else let
    val x1 = (x + byte2int0($A.get<byte>(a, i))) mod 65521
    val y1 = (y + x1) mod 65521
  in _adler_bytes(a, n, i + 1, x1, y1) end

fun _adler_chunks {k:nat} .<k>. (cs: !$B.rope_sized_list(k), x: int, y: int): @(int, int) =
  case+ cs of
  | $B.rope_sized_nil() => @(x, y)
  | $B.rope_sized_cons(a, n, rest) => let
      val @(x1, y1) = _adler_bytes(a, n, 0, x, y)
    in _adler_chunks(rest, x1, y1) end

implement blob_adler32 (b) =
  case+ b of
  | Blob(cs, _) => let
      val @(x, y) = _adler_chunks(cs, 1, 0)
    in (g0int2uint_int_uint(y) << 16) lor g0int2uint_int_uint(x) end

fn _low (x: uint): [v:nat | v < 256] int v = $AR.low_byte(g0uint2int_uint_int(x land 0xffu))

implement put_uint_little (r, x) = let
  val () = put_low(r, _low(x))
  val () = put_low(r, _low(x >> 8))
  val () = put_low(r, _low(x >> 16))
in put_low(r, _low(x >> 24)) end

implement put_uint_big (r, x) = let
  val () = put_low(r, _low(x >> 24))
  val () = put_low(r, _low(x >> 16))
  val () = put_low(r, _low(x >> 8))
in put_low(r, _low(x)) end

fn _hex (v: int): char = if v < 10 then int2char0(48 + v) else int2char0(87 + v)

fun _hex_bytes {l:agz}{c:pos}{n:nat | n <= c}{i:nat | i <= n} .<n - i>.
  (a: !$A.arr(byte, l, c), n: int n, i: int i): void =
  if i >= n then ()
  else let
    val v = byte2int0($A.get<byte>(a, i))
    val () = print_char(_hex(v / 16))
    val () = print_char(_hex(v mod 16))
  in _hex_bytes(a, n, i + 1) end

fun _hex_chunks {k:nat} .<k>. (cs: !$B.rope_sized_list(k)): void =
  case+ cs of
  | $B.rope_sized_nil() => ()
  | $B.rope_sized_cons(a, n, rest) => let
      val () = _hex_bytes(a, n, 0)
    in _hex_chunks(rest) end

implement blob_print_hex (b) =
  case+ b of
  | Blob(cs, _) => _hex_chunks(cs)

(* The bytes of the blob as a text, or an empty one when they are 1048576 or more (test books) *)
#pub fun blob_text (b: !blob): text

fun _copy_into {l,m:agz}{c,d:pos}{n:nat | n <= c}{o:nat | o + n <= d}{i:nat | i <= n} .<n - i>.
  (dst: !$A.arr(byte, l, d), src: !$A.arr(byte, m, c), n: int n, o: int o, i: int i): void =
  if i >= n then ()
  else let val () = $A.set<byte>(dst, o + i, $A.get<byte>(src, i)) in _copy_into(dst, src, n, o, i + 1) end

fun _text_chunks {k:nat}{l:agz}{d:pos}{o:nat | o <= d} .<k>. (dst: !$A.arr(byte, l, d), cs: !$B.rope_sized_list(k), o: int o, dn: int d): void =
  case+ cs of
  | $B.rope_sized_nil() => ()
  | $B.rope_sized_cons(a, n, rest) =>
    if o + n <= dn then let
      val () = _copy_into(dst, a, n, o, 0)
    in _text_chunks(dst, rest, o + n, dn) end
    else ()

implement blob_text (b) =
  case+ b of
  | Blob(cs, n) =>
    if n >= 1048576 then text_empty()
    else let
      val dst = $A.alloc<byte>(n + 1)
      val () = _text_chunks(dst, cs, 0, n + 1)
    in Text(dst, n) end
