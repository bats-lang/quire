(* ocf_tests: a font masked by both algorithms and encryption.xml, each as the CRC-32 of the bytes that Python's hashlib and zlib make
   from the same definitions (keyword: test books) *)

#include "share/atspre_staload.hats"

#use builder as B

staload "text.sats"
staload "blob.sats"
staload "ocf.sats"
staload "zip_cases.sats"

$UNITTEST.run begin

(* 1100 bytes: i mod 251 *)
fun fill {k:nat} .<k>. (r: !$B.sized_rope, i: int, k: int k): void =
  if k <= 0 then () else let val () = put_low(r, i mod 251) in fill(r, i + 1, k - 1) end

fn font_of (size: int 1100): blob = let
  val r = $B.sized_rope_create()
  val () = fill(r, 0, 1100)
in blob_of_rope(r) end

fn crc_of_masked (m: masked): uint =
  case+ m of
  | ~Masked(b) => let val c = blob_crc32(b) val () = blob_free(b) in c end
  | ~NoKey() => 0u

fn test_idpf_mask (): bool = let
  val f = font_of(1100)
  val id = text_from("urn:uuid:12345678-1234-1234-1234-123456789abc")
  val c = crc_of_masked(mask_idpf(f, id))
  val () = text_free(id)
  val () = blob_free(f)
in c = 2795683125u end

(* white space of the identifier is not part of the key *)
fn test_idpf_mask_white_space (): bool = let
  val f = font_of(1100)
  val id = text_from(" urn:uuid:12345678-1234-1234-1234-\n123456789abc\t")
  val c = crc_of_masked(mask_idpf(f, id))
  val () = text_free(id)
  val () = blob_free(f)
in c = 2795683125u end

fn test_adobe_mask (): bool = let
  val f = font_of(1100)
  val id = text_from("urn:uuid:12345678-1234-1234-1234-123456789abc")
  val c = crc_of_masked(mask_adobe(f, id))
  val () = text_free(id)
  val () = blob_free(f)
in c = 1508492567u end

fn test_adobe_not_a_uuid (): bool = let
  val f = font_of(1100)
  val id = text_from("urn:isbn:1234")
  val none = (case+ mask_adobe(f, id) of
    | ~Masked(b) => let val () = blob_free(b) in false end
    | ~NoKey() => true): bool
  val () = text_free(id)
  val () = blob_free(f)
in none end

fn test_encryption_xml (): bool = let
  val r = $B.sized_rope_create()
  val items = EncryptedCons(text_from("OEBPS/a.otf"), text_from("http://www.idpf.org/2008/embedding"),
    EncryptedCons(text_from("OEBPS/b.otf"), text_from("alg"), EncryptedNil()))
  val key_info = text_from("<k/>")
  val namespaces = text_from(" xmlns:x=\"u\"")
  val () = put_encryption_xml(r, items, key_info, namespaces)
  val made = blob_of_rope(r)
  val c = blob_crc32(made)
  val () = blob_free(made)
  val () = text_free(key_info)
  val () = text_free(namespaces)
  val () = encrypted_free(items)
in c = 2186851891u end

end
