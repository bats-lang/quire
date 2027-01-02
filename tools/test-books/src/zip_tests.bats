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
staload "hex_cases.sats"

$UNITTEST.run begin

fun empty_entries {j,k:nat} .<k>. (k: int k, es: zip_entries(j)): zip_entries(j + k) =
  if k <= 0 then es else empty_entries(k - 1, plain_entry(text_empty(), ZipStored(), blob_from(""), es))

(* Whether k entries are an archive *)
fn is_archive {k:nat} (k: int k): bool = let
  val r = $B.sized_rope_create()
  val outcome = put_zip(r, empty_entries(k, ZipNil()), plain_ending())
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
