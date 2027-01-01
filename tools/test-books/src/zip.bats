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

(* The entries, in the order the archive holds them: the name, how the bytes are kept, the method a claimed entry names (it is
   read for ZipClaimed only), and the bytes; the bytes are the entry's own (test books) *)
#pub datavtype zip_entries(int) =
  | ZipNil(0) of ()
  | {k:nat} ZipCons(k + 1) of (text, zip_kind, int, blob, zip_entries(k))

#pub vtypedef zip_entries_v = [k:nat] zip_entries(k)

(* Whether the name is at most the 65535 bytes that the two bytes of a header's name length say (test books) *)
#pub fun name_fits (name: !text): bool

(* The archive of the entries, appended to r; the entries are freed (test books) *)
#pub fun put_zip {k:nat} (r: !$B.sized_rope, es: zip_entries(k)): void

(* An entry as it is written: its name, the method its headers say, the CRC-32 and size of the bytes it holds when read, the
   bytes as kept, and where its local header is (test books) *)
datavtype packed(int) =
  | PackedNil(0) of ()
  | {k:nat} PackedCons(k + 1) of (text, int, uint, int, blob, int, packed(k))

(* The bytes as kept, and the method that says so (test books) *)
fn _kept (kind: zip_kind, claimed: int, data: !blob): @(blob, int) =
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

fun _packed {k:nat} .<k>. (es: zip_entries(k)): [j:nat] packed(j) =
  case+ es of
  | ~ZipNil() => PackedNil()
  | ~ZipCons(name, kind, claimed, data, rest) => let
      val crc = blob_crc32(data)
      val size = blob_size(data)
      val @(kept, method) = _kept(kind, claimed, data)
      val () = blob_free(data)
    in PackedCons(name, method, crc, size, kept, 0, _packed(rest)) end

implement name_fits (name) = text_len(name) <= 65535

fn _name_size (name: !text): int = text_len(name)

(* The local headers and data; the offset of each header is kept in its entry (test books) *)
fun _locals {k:nat} .<k>. (r: !$B.sized_rope, ps: packed(k), at: int): [j:nat] packed(j) =
  case+ ps of
  | ~PackedNil() => PackedNil()
  | ~PackedCons(name, method, crc, size, kept, _, rest) => let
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
    in PackedCons(name, method, crc, size, kept, at, _locals(r, rest, next)) end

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

fun _count {k:nat} .<k>. (ps: !packed(k)): int k =
  case+ ps of
  | PackedNil() => 0
  | PackedCons(_, _, _, _, _, _, rest) => 1 + _count(rest)

fun _end_at {k:nat} .<k>. (ps: !packed(k), at: int): int =
  case+ ps of
  | PackedNil() => at
  | PackedCons(name, _, _, _, kept, _, rest) => _end_at(rest, at + 30 + _name_size(name) + blob_size(kept))

fun _free_packed {k:nat} .<k>. (ps: packed(k)): void =
  case+ ps of
  | ~PackedNil() => ()
  | ~PackedCons(name, _, _, _, kept, _, rest) => let
      val () = text_free(name)
      val () = blob_free(kept)
    in _free_packed(rest) end

implement put_zip (r, es) = let
  val ps = _locals(r, _packed(es), 0)
  val central_at = _end_at(ps, 0)
  val central_size = _centrals(r, ps, 0)
  val count = _count(ps)
  val () = put_uint_little(r, 0x06054B50u)
  val () = put_u16_little(r, 0)
  val () = put_u16_little(r, 0)
  val () = put_u16_little(r, count)
  val () = put_u16_little(r, count)
  val () = put_u32_little(r, central_size)
  val () = put_u32_little(r, central_at)
  val () = put_u16_little(r, 0)
in _free_packed(ps) end
