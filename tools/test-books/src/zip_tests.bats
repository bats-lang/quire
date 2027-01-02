(* zip_tests: an archive of four entries (stored, deflated, damaged and claimed) as Python's zipfile read it: the names, methods,
   sizes and offsets of its central directory, the data of the first two, and the error of inflating the third (keyword: test books) *)

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use builder as B

staload "text.sats"
staload "blob.sats"
staload "zip.sats"
staload "zip_cases.sats"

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

fun empty_entries {j,k:nat} .<k>. (k: int k, es: zip_entries(j)): zip_entries(j + k) =
  if k <= 0 then es else empty_entries(k - 1, ZipCons(text_empty(), ZipStored(), 0, blob_from(""), es))

(* Whether k entries are an archive *)
fn is_archive {k:nat} (k: int k): bool = let
  val r = $B.sized_rope_create()
  val outcome = put_zip(r, empty_entries(k, ZipNil()))
  val b = blob_of_rope(r)
  val size = blob_size(b)
  val () = blob_free(b)
in
  case+ outcome of
  | ZipPut() => size > 0
  | ZipTooManyEntries() => false
end

(* the archive of four, and that 65535 entries are the most *)
fn test_four_entries (): bool = is_archive(65535) && not(is_archive(65536)) && blob_is(four_entries(), "504b0304140000000000000000006f61ab2c1400000014000000080000006d696d65747970656170706c69636174696f6e2f657075622b7a6970504b0304140000000800000000009faf42c212000000140000000d0000004f454250532f612e7868746d6cb329b0cbcf4bb5d12fb003b24acaf3412c00504b0304140000000800000000000af10159040000000c0000000d0000004f454250532f622e7868746d6cffffffff504b0304140000000c00000000008db1762309000000090000000b0000004f454250532f632e62696e6e6f7420627a697032504b01021400140000000000000000006f61ab2c14000000140000000800000000000000000000000000000000006d696d6574797065504b01021400140000000800000000009faf42c212000000140000000d000000000000000000000000003a0000004f454250532f612e7868746d6c504b01021400140000000800000000000af10159040000000c0000000d00000000000000000000000000770000004f454250532f622e7868746d6c504b01021400140000000c00000000008db1762309000000090000000b00000000000000000000000000a60000004f454250532f632e62696e504b05060000000004000400e5000000d80000000000")

end
