(* media -- the PNG, WAV and pseudo-random bytes the test books hold (keyword: test books) *)

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use builder as B

staload "text.sats"
staload "blob.sats"
staload "deflate.sats"

(* A PNG of w by h pixels of one colour, each channel 0 to 255: a fixed layout's page image (test books) *)
#pub fun png_solid {w,h:pos | w <= 8191; h <= 65535}{red,green,blue:nat | red < 256; green < 256; blue < 256}
  (w: int w, h: int h, red: int red, green: int green, blue: int blue): blob

(* A PNG of w by h pixels that does not compress: every channel of every pixel pseudo-random, the same each time, as large as the
   photographs of a real book (test books) *)
#pub fun png_noise {w,h:pos | w <= 8191; h <= 65535} (w: int w, h: int h): blob

(* A PNG of w by h pixels with an alpha channel, as a typeset equation's image is: black ink and no ground. A black bar lies along
   the foot of the left half (the last three rows) and another down the middle of the right half (three columns from the middle) (test books) *)
#pub fun png_ink {w,h:pos | w <= 8191; h <= 65535} (w: int w, h: int h): blob

(* A WAV file of samples of silence: 8 kHz, 16 bits, mono (test books) *)
#pub fun wav_silent {n:nat | n <= 16777216} (samples: int n): blob

(* Where pseudo-random bytes start: the program's own seed or a given one, never 0 as every byte after it would be (test books) *)
#pub datavtype random_seed =
  | OwnSeed of ()
  | {s:pos} GivenSeed of int s

#pub fun seed_free (seed: random_seed): void

(* n bytes that look random and are the same each time: xorshift32 from the seed (test books) *)
#pub fun random_bytes {n:nat | n <= 16777216} (n: int n, seed: random_seed): blob

(* What a PNG's pixels are: colours of 3 bytes, or the ink of 4, its last an alpha channel, whose last three rows differ (test books) *)
datatype pixels = ColourPixels | InkPixels

(* RFC 2083's number of the colour type: 2 is red, green and blue, 6 the same with alpha (test books) *)
fn _color_type (kind: pixels): int =
  case+ kind of
  | ColourPixels() => 2
  | InkPixels() => 6

(* The PNG file: its signature, its header, its data and its end (RFC 2083 section 3) (test books) *)
fn _chunk {tn:nat} (r: !$B.sized_rope, kind: string tn, body: !blob): void = let
  val tmp = $B.sized_rope_create()
  val () = put(tmp, kind)
  val () = put_blob(tmp, body)
  val both = blob_of_rope(tmp)
  val () = put_u32_big(r, blob_size(body))
  val () = put_blob(r, both)
  val () = put_uint_big(r, blob_crc32(both))
in blob_free(both) end

fn _png_file {w,h:pos} (w: int w, h: int h, kind: pixels, data: !blob): blob = let
  val r = $B.sized_rope_create()
  val () = put_low(r, 137)
  val () = put(r, "PNG")
  val () = put_low(r, 13)
  val () = put_low(r, 10)
  val () = put_low(r, 26)
  val () = put_low(r, 10)
  val head = $B.sized_rope_create()
  val () = put_u32_big(head, w)
  val () = put_u32_big(head, h)
  (* 8 bits a channel, the colour type, deflate, filtering by rows, no interlace *)
  val () = put_low(head, 8)
  val () = put_low(head, _color_type(kind))
  val () = put_low(head, 0)
  val () = put_low(head, 0)
  val () = put_low(head, 0)
  val head = blob_of_rope(head)
  val () = _chunk(r, "IHDR", head)
  val () = blob_free(head)
  val () = _chunk(r, "IDAT", data)
  val nothing = blob_of_rope($B.sized_rope_create())
  val () = _chunk(r, "IEND", nothing)
  val () = blob_free(nothing)
in blob_of_rope(r) end

fn _bytes_a_pixel (kind: pixels): [b:int | 3 <= b; b <= 4] int b =
  case+ kind of
  | ColourPixels() => 3
  | InkPixels() => 4

(* Whether row y is of the foot's kind: only the ink has one, its last three rows (test books) *)
fn _foot (kind: pixels, y: int, h: int): bool =
  case+ kind of
  | ColourPixels() => false
  | InkPixels() => y + 3 >= h

(* A pixel of the ink: black, opaque where a bar is, else transparent. A bar along the foot of the left half, and one of three
   columns from the middle of the right half; a half is of 2x against w, as JavaScript's x < w / 2 (test books) *)
fn _ink_at (foot: bool, x: int, w: int): [v:nat | v < 256] int v =
  if foot then (if 2 * x < w + 6 then 255 else 0)
  else (if 2 * x >= w then (if 2 * x < w + 6 then 255 else 0) else 0)

fun _fill {l:agz}{c:pos}{w:pos | 1 + 4 * w <= c}{x:nat | x <= w} .<w - x>.
  {red,green,blue:nat | red < 256; green < 256; blue < 256}
  (row: !$A.arr(byte, l, c), kind: pixels, red: int red, green: int green, blue: int blue, foot: bool, w: int w, x: int x): void =
  if x >= w then ()
  else let
    val () = (case+ kind of
      | InkPixels() => let
        val () = $A.set<byte>(row, 1 + 4 * x, $A.int2byte(0))
        val () = $A.set<byte>(row, 2 + 4 * x, $A.int2byte(0))
        val () = $A.set<byte>(row, 3 + 4 * x, $A.int2byte(0))
      in $A.set<byte>(row, 4 + 4 * x, $A.int2byte(_ink_at(foot, x, w))) end
      | ColourPixels() => let
        val () = $A.set<byte>(row, 1 + 3 * x, $A.int2byte(red))
        val () = $A.set<byte>(row, 2 + 3 * x, $A.int2byte(green))
      in $A.set<byte>(row, 3 + 3 * x, $A.int2byte(blue)) end): void
  in _fill(row, kind, red, green, blue, foot, w, x + 1) end

(* The sum of the bytes of the row and the sum of its running sums, each modulo 65521: what the Adler-32 takes of a row,
   whatever came before it (test books) *)
fun _sums {l:agz}{c:pos}{n:nat | n <= c}{i:nat | i <= n} .<n - i>.
  (row: !$A.arr(byte, l, c), n: int n, i: int i, x: int, y: int): @(int, int) =
  if i >= n then @(x, y)
  else let
    val x1 = (x + byte2int0($A.get<byte>(row, i))) mod 65521
    val y1 = (y + x1) mod 65521
  in _sums(row, n, i + 1, x1, y1) end

(* The end of the run from p of bytes equal to the byte bpp before, at most up to q (test books) *)
fun _run_to {l:agz}{c:pos}{b:pos | b <= 4}{p,q:nat | b <= p; p <= q; q <= c} .<q - p>.
  (row: !$A.arr(byte, l, c), bpp: int b, p: int p, q: int q): [e:nat | p <= e; e <= q] int e =
  if p >= q then p
  else let
    val here = byte2int0($A.get<byte>(row, p))
    val before = byte2int0($A.get<byte>(row, p - bpp))
  in if here <> before then p else _run_to(row, bpp, p + 1, q) end

(* A row: a literal for each byte, and a copy from a pixel before for each run of three or more bytes the pixel before holds (test books) *)
fun _emit_row {l:agz}{c:pos}{n:nat | n <= c}{b:pos | b <= 4}{i:nat | i <= n} .<n - i>.
  (r: !$B.sized_rope, s: bit_state, row: !$A.arr(byte, l, c), n: int n, bpp: int b, i: int i): bit_state =
  if i >= n then s
  else if i >= bpp then let
    val q = (if n - i > 258 then i + 258 else n): [q:nat | i <= q; q <= n; q <= i + 258] int q
    val e = _run_to(row, bpp, i, q)
  in
    if e - i >= 3 then _emit_row(r, bits_copy(r, s, e - i, bpp), row, n, bpp, e)
    else _emit_row(r, bits_literal(r, s, byte2int0($A.get<byte>(row, i))), row, n, bpp, i + 1)
  end
  else _emit_row(r, bits_literal(r, s, byte2int0($A.get<byte>(row, i))), row, n, bpp, i + 1)

(* A whole row again, n bytes back, in copies of 258 at most and of 3 at least (test books) *)
fun _emit_again {n:pos | n <= 32768}{left:nat | left >= 3} .<left>. (r: !$B.sized_rope, s: bit_state, n: int n, left: int left): bit_state =
  if left <= 258 then bits_copy(r, s, left, n)
  else if left - 258 < 3 then bits_copy(r, bits_copy(r, s, left - 3, n), 3, n)
  else _emit_again(r, bits_copy(r, s, 258, n), n, left - 258)

(* The rows of the image, h of them from y: the first row of a kind in literals and copies, a row that is as the one before a copy of
   all of it, and the Adler-32 of the rows (ax, ay) as they go by, each row's sums being sx and sy (test books) *)
fun _rows {l:agz}{c:pos}{w:pos | w <= 8191; 1 + 4 * w <= c}{k:nat}{red,green,blue:nat | red < 256; green < 256; blue < 256} .<k>.
  (r: !$B.sized_rope, s: bit_state, row: !$A.arr(byte, l, c), kind: pixels, red: int red, green: int green, blue: int blue,
   w: int w, h: int, y: int, k: int k, last_foot: bool, sx: int, sy: int, ax: int, ay: int): @(bit_state, int, int) =
  if k <= 0 then @(s, ax, ay)
  else let
    val bpp = _bytes_a_pixel(kind)
    val n = (case+ kind of InkPixels() => 1 + 4 * w | ColourPixels() => 1 + 3 * w): [n:int | 3 <= n; n <= c; n <= 32768] int n
    val foot = _foot(kind, y, h)
    val again = (y > 0) && (foot = last_foot)
  in
    if again then let
      val ay1 = (ay + n * ax + sy) mod 65521
      val ax1 = (ax + sx) mod 65521
      val s1 = _emit_again(r, s, n, n)
    in _rows(r, s1, row, kind, red, green, blue, w, h, y + 1, k - 1, foot, sx, sy, ax1, ay1) end
    else let
      val () = $A.set<byte>(row, 0, $A.int2byte(0))
      val () = _fill(row, kind, red, green, blue, foot, w, 0)
      val @(sx1, sy1) = _sums(row, n, 0, 0, 0)
      val s1 = _emit_row(r, s, row, n, bpp, 0)
      val ay1 = (ay + n * ax + sy1) mod 65521
      val ax1 = (ax + sx1) mod 65521
    in _rows(r, s1, row, kind, red, green, blue, w, h, y + 1, k - 1, foot, sx1, sy1, ax1, ay1) end
  end

fn _uint (v: int): uint = g0int2uint_int_uint(v)

(* The image's rows as a zlib stream: a fixed-code block of copies (test books) *)
fn _compressed {w,h:pos | w <= 8191; h <= 65535}{red,green,blue:nat | red < 256; green < 256; blue < 256}
  (kind: pixels, red: int red, green: int green, blue: int blue, w: int w, h: int h): blob = let
  val row = $A.alloc<byte>(1 + 4 * w)
  val r = $B.sized_rope_create()
  val s = bits_begin_fixed(r)
  val @(s, ax, ay) = _rows(r, s, row, kind, red, green, blue, w, h, 0, h, false, 0, 0, 1, 0)
  val s = bits_end_of_block(r, s)
  val () = bits_finish(r, s)
  val () = $A.free<byte>(row)
  val body = blob_of_rope(r)
  val zipped = zlib_wrap(body, (_uint(ay) << 16) lor _uint(ax))
  val () = blob_free(body)
in zipped end

implement png_solid (w, h, red, green, blue) = let
  val data = _compressed(ColourPixels(), red, green, blue, w, h)
  val png = _png_file(w, h, ColourPixels(), data)
  val () = blob_free(data)
in png end

implement png_ink (w, h) = let
  val data = _compressed(InkPixels(), 0, 0, 0, w, h)
  val png = _png_file(w, h, InkPixels(), data)
  val () = blob_free(data)
in png end

(* Each byte after a row's filter byte from a linear congruential generator, its top byte: as JavaScript's generator of the
   old maker, which lost bits to doubles, so these bytes are its kind and not its values (test books) *)
fun _noise_row {k:nat} .<k>. (r: !$B.sized_rope, seed: uint, k: int k): uint =
  if k <= 0 then seed
  else let
    val next = seed * 1103515245u + 12345u
    val () = put_low(r, g0uint2int_uint_int(next >> 24))
  in _noise_row(r, next, k - 1) end

fun _noise_rows {k:nat}{n:nat} .<k>. (r: !$B.sized_rope, seed: uint, row_bytes: int n, k: int k): uint =
  if k <= 0 then seed
  else let
    val () = put_low(r, 0)
  in _noise_rows(r, _noise_row(r, seed, row_bytes), row_bytes, k - 1) end

implement png_noise (w, h) = let
  val raw = $B.sized_rope_create()
  val _ = _noise_rows(raw, 12345u, 3 * w, h)
  val raw = blob_of_rope(raw)
  val stored = deflate_stored(raw)
  val data = zlib_wrap(stored, blob_adler32(raw))
  val () = blob_free(stored)
  val () = blob_free(raw)
  val png = _png_file(w, h, ColourPixels(), data)
  val () = blob_free(data)
in png end

(* RIFF, WAVE, a PCM fmt chunk and a data chunk of zeros (test books) *)
fun _zeros {k:nat} .<k>. (r: !$B.sized_rope, k: int k): void =
  if k <= 0 then () else let val () = put_low(r, 0) in _zeros(r, k - 1) end

implement wav_silent (samples) = let
  val r = $B.sized_rope_create()
  val data_size = 2 * samples
  val () = put(r, "RIFF")
  val () = put_u32_little(r, 36 + data_size)
  val () = put(r, "WAVE")
  val () = put(r, "fmt ")
  val () = put_u32_little(r, 16)
  val () = put_u16_little(r, 1)
  val () = put_u16_little(r, 1)
  val () = put_u32_little(r, 8000)
  val () = put_u32_little(r, 16000)
  val () = put_u16_little(r, 2)
  val () = put_u16_little(r, 16)
  val () = put(r, "data")
  val () = put_u32_little(r, data_size)
  val () = _zeros(r, data_size)
in blob_of_rope(r) end

(* xorshift32: x ^= x << 13; x ^= x >> 17; x ^= x << 5, the low byte of x written each time (test books) *)
fun _xorshift {k:nat} .<k>. (r: !$B.sized_rope, x: uint, k: int k): void =
  if k <= 0 then ()
  else let
    val a = x lxor (x << 13)
    val b = a lxor (a >> 17)
    val c = b lxor (b << 5)
    val () = put_low(r, g0uint2int_uint_int(c land 255u))
  in _xorshift(r, c, k - 1) end

implement seed_free (seed) =
  case+ seed of
  | ~OwnSeed() => ()
  | ~GivenSeed(_) => ()

implement random_bytes (n, seed) = let
  val r = $B.sized_rope_create()
  val first = (case+ seed of
    | ~OwnSeed() => 0x9E3779B9u
    | ~GivenSeed(s) => g0int2uint_int_uint(s)): uint
  val () = _xorshift(r, first, n)
in blob_of_rope(r) end
