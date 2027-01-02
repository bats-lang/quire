(* media_tests: the bytes of the checksums, the deflate streams, the PNG, the WAV and the pseudo-random bytes; each expected text was
   inflated, checked against its chunks' CRC-32 and compared with what it must decode to by zlib and Python's struct, which are not
   ours (keyword: test books) *)

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use builder as B

staload "text.sats"
staload "blob.sats"
staload "deflate.sats"
staload "media.sats"

$UNITTEST.run begin

fn digit (c: char): int = let
  val v = $AR.byte_of_char(c)
in if v >= 97 then v - 87 else v - 48 end

fun bytes_are {l:agz}{c:pos}{n:nat | n <= c}{hn:nat}{h:nat}{i:nat | i <= n} .<n - i>.
  (a: !$A.arr(byte, l, c), n: int n, hex: string hn, hn: int hn, at: int h, i: int i): [r:int] int r =
  if i >= n then at
  else if at + 1 >= hn then ~1
  else let
    val high = digit(string_get_at_gint(hex, at))
    val low = digit(string_get_at_gint(hex, at + 1))
  in
    if byte2int0($A.get<byte>(a, i)) <> high * 16 + low then ~1
    else bytes_are(a, n, hex, hn, at + 2, i + 1)
  end

fun chunks_are {k:nat}{hn:nat}{h:int} .<k>. (cs: !$B.rope_sized_list(k), hex: string hn, hn: int hn, at: int h): bool =
  case+ cs of
  | $B.rope_sized_nil() => at = hn
  | $B.rope_sized_cons(a, n, rest) => let
      val next = (if at >= 0 then bytes_are(a, n, hex, hn, at, 0) else ~1): [r:int] int r
    in chunks_are(rest, hex, hn, next) end

(* Whether the blob holds exactly the bytes of the hexadecimal text; the blob is freed (test books) *)
fn blob_is {hn:nat} (b: blob, hex: string hn): bool = let
  val hn = g1u2i(string1_length(hex))
  val same = (case+ b of
    | Blob(cs, _) => chunks_are(cs, hex, hn, 0)): bool
  val () = blob_free(b)
in same end

fn of_text {sn:nat | sn <= 524288} (s: string sn): blob = let
  val r = $B.sized_rope_create()
  val () = put(r, s)
in blob_of_rope(r) end

fn fixed_of {sn:nat | sn <= 524288} (s: string sn): blob = let
  val src = of_text(s)
  val out = deflate_fixed(src)
  val () = blob_free(src)
in out end

fn stored_of {sn:nat | sn <= 524288} (s: string sn): blob = let
  val src = of_text(s)
  val out = deflate_stored(src)
  val () = blob_free(src)
in out end

(* the CRC-32 check value of the catalogue of CRCs, the Adler-32 one of RFC 1950's example *)
fn test_crc32_check_value (): bool = let
  val b = of_text("123456789")
  val same = blob_crc32(b) = 0xCBF43926u
  val () = blob_free(b)
in same end

fn test_adler32_check_value (): bool = let
  val b = of_text("123456789")
  val same = blob_adler32(b) = 0x091E01DEu
  val () = blob_free(b)
in same end

fn test_fixed_code_literals (): bool = blob_is(fixed_of("123456789"), "33343236313533b7b00400")

fn test_fixed_code_copy (): bool = blob_is(fixed_of("abcabcabcabcd"), "4b4c4a86a31400")

fn deflated_crc (src: blob): uint = let
  val out = deflate_fixed(src)
  val crc = blob_crc32(out)
  val () = blob_free(src)
  val () = blob_free(out)
in crc end

(* 40000 bytes that do not repeat: blocks of 16383 symbols, so three; zlib inflates the stream to them *)
fn test_deflate_many_blocks (): bool = deflated_crc(random_bytes(40000, ~1640531527)) = 2630856801u

fun put_times {k:nat} .<k>. (r: !$B.sized_rope, k: int k): void =
  if k <= 0 then ()
  else let val () = put(r, "lorem ipsum dolor sit amet ") in put_times(r, k - 1) end

(* 27000 bytes that repeat: copies end them in the first block, which did not say it is the last, so an empty one does; zlib inflates
   the 335 bytes to them *)
fn test_deflate_repeats (): bool = let
  val r = $B.sized_rope_create()
  val () = put_times(r, 1000)
in deflated_crc(blob_of_rope(r)) = 1098320291u end

fn test_stored_block (): bool = blob_is(stored_of("123456789"), "010900f6ff313233343536373839")

fn test_stored_empty (): bool = blob_is(stored_of(""), "010000ffff")

fn test_png_solid (): bool = blob_is(png_solid(3, 2, 10, 20, 30), "89504e470d0a1a0a0000000d49484452000000030000000208020000001216f14d0000000f49444154780163e012918320040b000dac01697e30f7380000000049454e44ae426082")

(* 1200 pixels a row: a row takes many copies, and three rows are one row and two copies of it *)
fn test_png_solid_wide (): bool = blob_is(png_solid(1200, 3, 40, 90, 160), "89504e470d0a1a0a0000000d49484452000004b00000000308020000000c5261500000007549444154780163d0885a308a46d1281a45a368148da251348a46d1281a45a36804a2d10ee1688770b44338da211ced108e7608473b84a31dc2d10ee1688770b44338da211ced108ed00ee1688770b44338da211ced108e7608473b84a31dc2d10ee1688770b44338da211ced108e760847688710001d77ef026017371c0000000049454e44ae426082")

fn test_png_ink (): bool = blob_is(png_ink(5, 4), "89504e470d0a1a0a0000000d49484452000000050000000408060000004633f5400000001b4944415478016360606040c6ff4198818181e13f3ac62a88551000442c10f042cf5d940000000049454e44ae426082")

fn test_png_noise (): bool = blob_is(png_noise(2, 2), "89504e470d0a1a0a0000000d4948445200000002000000020802000000fdd49a7300000019494441547801010e00f1ff00d3a7d60dc23e00cdaf20af6996313d06a838caa5b70000000049454e44ae426082")

fn test_wav_silent (): bool = blob_is(wav_silent(3), "524946462a00000057415645666d74201000000001000100401f0000803e0000020010006461746106000000000000000000")

(* xorshift32 from 0x9e3779b9 (~1640531527 as an int), the low byte of each step, as the old maker's randomBytes wrote *)
fn test_random_bytes (): bool = blob_is(random_bytes(8, ~1640531527), "193e3ab51f37d0bf")

end
