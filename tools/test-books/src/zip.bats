(* zip -- an archive written from its entries: a local header and the data of each, the central directory, and the end record
   (APPNOTE 4.3), as the old maker wrote it: no flags, no time, no extra field, and version 20 (keyword: test books) *)

#include "share/atspre_staload.hats"

#use array as A
#use builder as B

staload "text.sats"
staload "blob.sats"
staload "deflate.sats"

(* How an entry's bytes are kept: as they are (method 0), in a fixed-code deflate stream (method 8), as a block of the reserved
   type under method 8 (a damaged file's data, which cannot be inflated), or as they are under a method the entry names, which
   is not the bytes' (12 is bzip2) (test books) *)
#pub datatype zip_kind = ZipStored | ZipDeflated | ZipDamaged | ZipClaimed

(* A method as the two bytes of a header say it (test books) *)
#pub typedef zip_method = [m:nat | m <= 65535] int m

(* The entries, in the order the archive holds them: the name, how the bytes are kept, the method a claimed entry names (it is
   read for ZipClaimed only), and the bytes; the bytes are the entry's own (test books) *)
#pub datavtype zip_entries(int) =
  | ZipNil(0) of ()
  | {k:nat} ZipCons(k + 1) of (text, zip_kind, zip_method, blob, zip_entries(k))

#pub vtypedef zip_entries_v = [k:nat] zip_entries(k)

(* Whether the name is at most the 65535 bytes that the two bytes of a header's name length say (test books) *)
#pub fun name_fits (name: !text): bool

(* Whether the archive was written: its end record has two bytes for the number of entries (test books) *)
#pub datatype zip_put = ZipPut | ZipTooManyEntries

(* The archive of the entries, appended to r, or nothing when they are over 65535; the entries are freed (test books) *)
#pub fun put_zip {k:nat} (r: !$B.sized_rope, es: zip_entries(k)): zip_put

(* An entry as it is written: its name, the method its headers say, the CRC-32 and size of the bytes it holds when read, the
   bytes as kept, and where its local header is (test books) *)
datavtype packed(int) =
  | PackedNil(0) of ()
  | {k:nat} PackedCons(k + 1) of (text, zip_method, uint, int, blob, int, packed(k))

(* The bytes as kept, and the method that says so (test books) *)
fn _kept (kind: zip_kind, claimed: zip_method, data: !blob): @(blob, zip_method) =
  case+ kind of
  | ZipStored() => let
      val r = $B.sized_rope_create()
      val () = put_blob(r, data)
    in @(blob_of_rope(r), 0) end
  | ZipDeflated() => @(deflate_fixed(data), 8)
  | ZipDamaged() => let
      (* a block of the reserved type 3: the bits 1, 1, 1, and then whatever follows *)
      val r = $B.sized_rope_create()
      val () = put_low(r, 255)
      val () = put_low(r, 255)
      val () = put_low(r, 255)
      val () = put_low(r, 255)
    in @(blob_of_rope(r), 8) end
  | ZipClaimed() => let
      val r = $B.sized_rope_create()
      val () = put_blob(r, data)
    in @(blob_of_rope(r), claimed) end

implement name_fits (name) = text_len(name) <= 65535

fn _name_size (name: !text): int = text_len(name)

(* The local headers and data of the entries from the offset at; the entries as written, the last first, and the offset after them (test books) *)
fun _locals {j,k:nat} .<k>. (r: !$B.sized_rope, es: zip_entries(k), at: int, written: packed(j)): @(packed(j + k), int) =
  case+ es of
  | ~ZipNil() => @(written, at)
  | ~ZipCons(name, kind, claimed, data, rest) => let
      val crc = blob_crc32(data)
      val size = blob_size(data)
      val @(kept, method) = _kept(kind, claimed, data)
      val () = blob_free(data)
      val kept_size = blob_size(kept)
      val name_size = _name_size(name)
      val () = put_uint_little(r, 0x04034B50u)
      val () = put_u16_little(r, 20)
      val () = put_u16_little(r, 0)
      val () = put_u16_little(r, method)
      val () = put_u16_little(r, 0)
      val () = put_u16_little(r, 0)
      val () = put_uint_little(r, crc)
      val () = put_u32_little(r, kept_size)
      val () = put_u32_little(r, size)
      val () = put_u16_little(r, name_size)
      val () = put_u16_little(r, 0)
      val () = put_text(r, name)
      val () = put_blob(r, kept)
      val next = at + 30 + name_size + kept_size
    in _locals(r, rest, next, PackedCons(name, method, crc, size, kept, at, written)) end

(* The entries the other way round, before those of onto (test books) *)
fun _reversed {j,k:nat} .<k>. (ps: packed(k), onto: packed(j)): packed(j + k) =
  case+ ps of
  | ~PackedNil() => onto
  | ~PackedCons(name, method, crc, size, kept, at, rest) => _reversed(rest, PackedCons(name, method, crc, size, kept, at, onto))

(* The central directory's entries; what it takes in all (test books) *)
fun _centrals {k:nat} .<k>. (r: !$B.sized_rope, ps: !packed(k), taken: int): int =
  case+ ps of
  | PackedNil() => taken
  | PackedCons(name, method, crc, size, kept, at, rest) => let
      val name_size = _name_size(name)
      val () = put_uint_little(r, 0x02014B50u)
      val () = put_u16_little(r, 20)
      val () = put_u16_little(r, 20)
      val () = put_u16_little(r, 0)
      val () = put_u16_little(r, method)
      val () = put_u16_little(r, 0)
      val () = put_u16_little(r, 0)
      val () = put_uint_little(r, crc)
      val () = put_u32_little(r, blob_size(kept))
      val () = put_u32_little(r, size)
      val () = put_u16_little(r, name_size)
      val () = put_u16_little(r, 0)
      val () = put_u16_little(r, 0)
      val () = put_u16_little(r, 0)
      val () = put_u16_little(r, 0)
      val () = put_u32_little(r, 0)
      val () = put_u32_little(r, at)
      val () = put_text(r, name)
    in _centrals(r, rest, taken + 46 + name_size) end

fun _count {j,k:nat} .<k>. (es: !zip_entries(k), before: int j): int (j + k) =
  case+ es of
  | ZipNil() => before
  | ZipCons(_, _, _, _, rest) => _count(rest, before + 1)

fun _free_entries {k:nat} .<k>. (es: zip_entries(k)): void =
  case+ es of
  | ~ZipNil() => ()
  | ~ZipCons(name, _, _, data, rest) => let
      val () = text_free(name)
      val () = blob_free(data)
    in _free_entries(rest) end

fun _free_packed {k:nat} .<k>. (ps: packed(k)): void =
  case+ ps of
  | ~PackedNil() => ()
  | ~PackedCons(name, _, _, _, kept, _, rest) => let
      val () = text_free(name)
      val () = blob_free(kept)
    in _free_packed(rest) end

fn _put_archive {k:nat | k <= 65535} (r: !$B.sized_rope, es: zip_entries(k), count: int k): void = let
  val @(written, central_at) = _locals(r, es, 0, PackedNil())
  val ps = _reversed(written, PackedNil())
  val central_size = _centrals(r, ps, 0)
  val () = put_uint_little(r, 0x06054B50u)
  val () = put_u16_little(r, 0)
  val () = put_u16_little(r, 0)
  val () = put_u16_little(r, count)
  val () = put_u16_little(r, count)
  val () = put_u32_little(r, central_size)
  val () = put_u32_little(r, central_at)
  val () = put_u16_little(r, 0)
in _free_packed(ps) end

implement put_zip (r, es) = let
  val count = _count(es, 0)
in
  if count <= 65535 then let val () = _put_archive(r, es, count) in ZipPut() end
  else let val () = _free_entries(es) in ZipTooManyEntries() end
end
