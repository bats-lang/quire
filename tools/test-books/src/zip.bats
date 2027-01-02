(* zip -- an archive written from its entries: a local header and the data of each, the central directory, and the end record
   (APPNOTE 4.3). A plain entry has no flags, no time, no extra field and version 20; an entry's quirks are what the archives of real
   tools have beside that (keyword: test books) *)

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

(* Where an entry's sizes and CRC-32 are: in the local header; after the data, the local header's fields 0 (bit 3, APPNOTE 4.3.9), with
   the signature most tools write before them or without it; or in the local header and, for the central directory, in a ZIP64
   extra field, its own size fields 0xFFFFFFFF (4.5.3) (test books) *)
#pub datatype zip_sizes = SizesBefore | SizesAfter | SizesAfterBare | SizesZip64

(* Whether the entry says that its name is UTF-8 (bit 11) (test books) *)
#pub datatype zip_name_flag = NameUnflagged | NameUtf8

(* A length as the two bytes of a header say it (test books) *)
#pub typedef zip_length = [n:nat | n <= 65535] int n

(* The CRC-32 an entry says: its bytes', or another (test books) *)
#pub datavtype zip_crc =
  | CrcOfData of ()
  | CrcClaimed of uint

#pub datatype zip_holds = HoldsFile | HoldsDirectory

(* The name in the local header: the central directory's, or another (test books) *)
#pub datavtype zip_local_name =
  | SameName of ()
  | LocalName of text

(* An extra field: the modification time of Info-ZIP's extended timestamp, its Unix uid and gid of 1000, the two sizes as ZIP64
   has them though the header's own are right, or any other, its id and how many zero bytes it has (test books) *)
#pub datavtype zip_extra =
  | ExtraTimestamp of ()
  | ExtraUnix of ()
  | ExtraSizes of ()
  | ExtraOther of (zip_method, zip_length)

#pub datavtype zip_extras(int) =
  | ExtrasNil(0) of ()
  | {k:nat} ExtrasCons(k + 1) of (zip_extra, zip_extras(k))

#pub vtypedef zip_extras_v = [k:nat] zip_extras(k)

(* What an entry has beside its name and bytes; the extra fields are the local header's, then the central directory's (test books) *)
#pub datavtype zip_quirks = ZipQuirks of (zip_sizes, zip_name_flag, zip_crc, zip_holds, zip_local_name, zip_extras_v, zip_extras_v)

(* The quirks of a plain entry (test books) *)
#pub fun no_quirks (): zip_quirks

(* The entries, in the order the archive holds them: the name, how the bytes are kept, the method a claimed entry names (it is
   read for ZipClaimed only), the quirks, and the bytes; the bytes are the entry's own (test books) *)
#pub datavtype zip_entries(int) =
  | ZipNil(0) of ()
  | {k:nat} ZipCons(k + 1) of (text, zip_kind, zip_method, zip_quirks, blob, zip_entries(k))

#pub vtypedef zip_entries_v = [k:nat] zip_entries(k)

(* A plain entry before the others (test books) *)
#pub fun plain_entry {k:nat} (name: text, kind: zip_kind, data: blob, rest: zip_entries(k)): zip_entries(k + 1)

(* How an archive ends: with the end record alone, or also with the ZIP64 end record and its locator, the end record's own count,
   size and offset at their most (4.3.14 to 4.3.16); and the archive's comment (test books) *)
#pub datatype zip_end_form = EndPlain | EndZip64

#pub datavtype zip_ending = ZipEnding of (zip_end_form, text)

#pub fun plain_ending (): zip_ending

(* Whether the text is at most the 65535 bytes that the two bytes of a header's length say (test books) *)
#pub fun length_fits (t: !text): bool

(* Whether the extra fields of a header, and the ZIP64 one before them, are at most the 65535 bytes that its two bytes say (test books) *)
#pub fun extras_fit {k:nat} (es: !zip_extras(k)): bool

(* Whether the archive was written: its end record has two bytes for the number of entries (test books) *)
#pub datatype zip_put = ZipPut | ZipTooManyEntries

(* The archive of the entries, appended to r, or nothing when they are over 65535; the entries are freed (test books) *)
#pub fun put_zip {k:nat} (r: !$B.sized_rope, es: zip_entries(k), ending: zip_ending): zip_put

(* An entry as it is written: its name, the method its headers say, the CRC-32 they say and the size of the bytes it holds when read,
   how many bytes are kept, where its local header is, and its quirks (test books) *)
datavtype packed(int) =
  | PackedNil(0) of ()
  | {k:nat} PackedCons(k + 1) of (text, zip_method, uint, int, int, int, zip_quirks, packed(k))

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

implement no_quirks () = ZipQuirks(SizesBefore(), NameUnflagged(), CrcOfData(), HoldsFile(), SameName(), ExtrasNil(), ExtrasNil())

implement plain_entry (name, kind, data, rest) = ZipCons(name, kind, 0, no_quirks(), data, rest)

implement plain_ending () = ZipEnding(EndPlain(), text_empty())

implement length_fits (t) = text_len(t) <= 65535

(* The bytes of an extra field, its id and size before them (test books) *)
fn _extra_size (e: !zip_extra): int =
  case+ e of
  | ExtraTimestamp() => 9
  | ExtraUnix() => 15
  | ExtraSizes() => 20
  | ExtraOther(_, zeros) => 4 + zeros

fun _extras_size {k:nat} .<k>. (es: !zip_extras(k), before: int): int =
  case+ es of
  | ExtrasNil() => before
  | ExtrasCons(e, rest) => _extras_size(rest, before + _extra_size(e))

fun _extras_fit {k:nat} .<k>. (es: !zip_extras(k), room: int): bool =
  case+ es of
  | ExtrasNil() => true
  | ExtrasCons(e, rest) => let
      val size = _extra_size(e)
    in if size <= room then _extras_fit(rest, room - size) else false end

implement extras_fit (es) = _extras_fit(es, 65535 - 20)

(* A number of at least 0 as eight bytes, the low one first (test books) *)
fn _put_u64_little (r: !$B.sized_rope, v: int): void = let
  val () = put_u32_little(r, v)
in put_u32_little(r, 0) end

(* The ZIP64 extra field (id 1): the size, then the size as kept (test books) *)
fn _put_sizes (r: !$B.sized_rope, size: int, kept_size: int): void = let
  val () = put_u16_little(r, 1)
  val () = put_u16_little(r, 16)
  val () = _put_u64_little(r, size)
in _put_u64_little(r, kept_size) end

fun _put_zeros {n:nat} .<n>. (r: !$B.sized_rope, n: int n): void =
  if n <= 0 then () else let val () = put_low(r, 0) in _put_zeros(r, n - 1) end

fn _put_extra (r: !$B.sized_rope, e: !zip_extra, size: int, kept_size: int): void =
  case+ e of
  | ExtraTimestamp() => let
      val () = put_u16_little(r, 0x5455)
      val () = put_u16_little(r, 5)
      val () = put_low(r, 1)
    in put_u32_little(r, 1767225600) end
  | ExtraUnix() => let
      val () = put_u16_little(r, 0x7875)
      val () = put_u16_little(r, 11)
      val () = put_low(r, 1)
      val () = put_low(r, 4)
      val () = put_u32_little(r, 1000)
      val () = put_low(r, 4)
    in put_u32_little(r, 1000) end
  | ExtraSizes() => _put_sizes(r, size, kept_size)
  | ExtraOther(id, zeros) => let
      val () = put_u16_little(r, id)
      val () = put_u16_little(r, zeros)
    in _put_zeros(r, zeros) end

fun _put_extras {k:nat} .<k>. (r: !$B.sized_rope, es: !zip_extras(k), size: int, kept_size: int): void =
  case+ es of
  | ExtrasNil() => ()
  | ExtrasCons(e, rest) => let val () = _put_extra(r, e, size, kept_size) in _put_extras(r, rest, size, kept_size) end

fun _extras_free {k:nat} .<k>. (es: zip_extras(k)): void =
  case+ es of
  | ~ExtrasNil() => ()
  | ~ExtrasCons(e, rest) => let
      val () = (case+ e of
        | ~ExtraTimestamp() => ()
        | ~ExtraUnix() => ()
        | ~ExtraSizes() => ()
        | ~ExtraOther(_, _) => ()): void
    in _extras_free(rest) end

#pub fun quirks_free (q: zip_quirks): void

implement quirks_free (q) = let
  val ~ZipQuirks(_, _, crc, _, local_name, local_extras, central_extras) = q
  val () = (case+ crc of
    | ~CrcOfData() => ()
    | ~CrcClaimed(_) => ()): void
  val () = (case+ local_name of
    | ~SameName() => ()
    | ~LocalName(t) => text_free(t)): void
  val () = _extras_free(local_extras)
in _extras_free(central_extras) end

(* The version a header says is needed: 4.5 is ZIP64's (4.4.3.2) (test books) *)
fn _version (sizes: zip_sizes): int =
  case+ sizes of
  | SizesZip64() => 45
  | SizesBefore() => 20
  | SizesAfter() => 20
  | SizesAfterBare() => 20

fn _flags (sizes: zip_sizes, flag: zip_name_flag): int = let
  val after = (case+ sizes of
    | SizesAfter() => 8
    | SizesAfterBare() => 8
    | SizesBefore() => 0
    | SizesZip64() => 0): int
in
  case+ flag of
  | NameUtf8() => after + 2048
  | NameUnflagged() => after
end

fn _put_crc_and_sizes (r: !$B.sized_rope, crc: uint, kept_size: int, size: int): void = let
  val () = put_uint_little(r, crc)
  val () = put_u32_little(r, kept_size)
in put_u32_little(r, size) end

(* The CRC-32 and sizes as the local header has them, when they come after the data 0 (test books) *)
fn _put_local_sizes (r: !$B.sized_rope, sizes: zip_sizes, crc: uint, kept_size: int, size: int): void =
  case+ sizes of
  | SizesBefore() => _put_crc_and_sizes(r, crc, kept_size, size)
  | SizesZip64() => _put_crc_and_sizes(r, crc, kept_size, size)
  | SizesAfter() => _put_crc_and_sizes(r, 0u, 0, 0)
  | SizesAfterBare() => _put_crc_and_sizes(r, 0u, 0, 0)

(* The data descriptor, for the entries that have one; its size (test books) *)
fn _put_descriptor (r: !$B.sized_rope, sizes: zip_sizes, crc: uint, kept_size: int, size: int): int =
  case+ sizes of
  | SizesBefore() => 0
  | SizesZip64() => 0
  | SizesAfter() => let
      val () = put_uint_little(r, 0x08074B50u)
      val () = _put_crc_and_sizes(r, crc, kept_size, size)
    in 16 end
  | SizesAfterBare() => let val () = _put_crc_and_sizes(r, crc, kept_size, size) in 12 end

(* The name of the local header and its extra fields, their lengths before them; what they take in all (test books) *)
fn _put_local_names (r: !$B.sized_rope, name: !text, q: !zip_quirks, size: int, kept_size: int): int =
  case+ q of
  | ZipQuirks(_, _, _, _, local_name, extras, _) => let
      val extras_size = _extras_size(extras, 0)
      val name_size = (case+ local_name of
        | SameName() => text_len(name)
        | LocalName(other) => text_len(other)): int
      val () = put_u16_little(r, name_size)
      val () = put_u16_little(r, extras_size)
      val () = (case+ local_name of
        | SameName() => put_text(r, name)
        | LocalName(other) => put_text(r, other)): void
      val () = _put_extras(r, extras, size, kept_size)
    in name_size + extras_size end

(* An entry's local header and data at the offset at; the entry as written, before the others written (test books) *)
fn _put_local {j:nat} (r: !$B.sized_rope, name: text, method: zip_method, q: zip_quirks, data_crc: uint, size: int, kept: !blob, at: int, written: packed(j)): @(packed(j + 1), int) = let
  val @(sizes, flag, crc) = (case+ q of
    | ZipQuirks(sizes, flag, claimed, _, _, _, _) =>
      (case+ claimed of
       | CrcOfData() => @(sizes, flag, data_crc)
       | CrcClaimed(c) => @(sizes, flag, c))): @(zip_sizes, zip_name_flag, uint)
  val kept_size = blob_size(kept)
  val () = put_uint_little(r, 0x04034B50u)
  val () = put_u16_little(r, _version(sizes))
  val () = put_u16_little(r, _flags(sizes, flag))
  val () = put_u16_little(r, method)
  val () = put_u16_little(r, 0)
  val () = put_u16_little(r, 0)
  val () = _put_local_sizes(r, sizes, crc, kept_size, size)
  val names_size = _put_local_names(r, name, q, size, kept_size)
  val () = put_blob(r, kept)
  val descriptor_size = _put_descriptor(r, sizes, crc, kept_size, size)
  val next = at + 30 + names_size + kept_size + descriptor_size
in @(PackedCons(name, method, crc, size, kept_size, at, q, written), next) end

(* The local headers and data of the entries from the offset at; the entries as written, the last first, and the offset after them (test books) *)
fun _locals {j,k:nat} .<k>. (r: !$B.sized_rope, es: zip_entries(k), at: int, written: packed(j)): @(packed(j + k), int) =
  case+ es of
  | ~ZipNil() => @(written, at)
  | ~ZipCons(name, kind, claimed, quirks, data, rest) => let
      val crc = blob_crc32(data)
      val size = blob_size(data)
      val @(kept, method) = _kept(kind, claimed, data)
      val () = blob_free(data)
      val @(written2, next) = _put_local(r, name, method, quirks, crc, size, kept, at, written)
      val () = blob_free(kept)
    in _locals(r, rest, next, written2) end

(* The entries the other way round, before those of onto (test books) *)
fun _reversed {j,k:nat} .<k>. (ps: packed(k), onto: packed(j)): packed(j + k) =
  case+ ps of
  | ~PackedNil() => onto
  | ~PackedCons(name, method, crc, size, kept_size, at, quirks, rest) =>
    _reversed(rest, PackedCons(name, method, crc, size, kept_size, at, quirks, onto))

(* Whether the central directory has the sizes in a ZIP64 extra field (test books) *)
fn _in_zip64 (sizes: zip_sizes): bool =
  case+ sizes of
  | SizesZip64() => true
  | SizesBefore() => false
  | SizesAfter() => false
  | SizesAfterBare() => false

(* An entry of the central directory; what it takes (test books) *)
fn _put_central (r: !$B.sized_rope, name: !text, method: zip_method, crc: uint, size: int, kept_size: int, at: int, q: !zip_quirks): int =
  case+ q of
  | ZipQuirks(sizes, flag, _, holds, _, _, extras) => let
      val name_size = text_len(name)
      val extras_size = _extras_size(extras, (if _in_zip64(sizes) then 20 else 0): int)
      val () = put_uint_little(r, 0x02014B50u)
      val () = put_u16_little(r, _version(sizes))
      val () = put_u16_little(r, _version(sizes))
      val () = put_u16_little(r, _flags(sizes, flag))
      val () = put_u16_little(r, method)
      val () = put_u16_little(r, 0)
      val () = put_u16_little(r, 0)
      val () = put_uint_little(r, crc)
      val () = (if _in_zip64(sizes) then let
          val () = put_uint_little(r, 0xFFFFFFFFu)
        in put_uint_little(r, 0xFFFFFFFFu) end else let
          val () = put_u32_little(r, kept_size)
        in put_u32_little(r, size) end): void
      val () = put_u16_little(r, name_size)
      val () = put_u16_little(r, extras_size)
      val () = put_u16_little(r, 0)
      val () = put_u16_little(r, 0)
      val () = put_u16_little(r, 0)
      (* the directory bit of MS-DOS's attributes (test books) *)
      val () = put_u32_little(r, (case+ holds of
        | HoldsDirectory() => 16
        | HoldsFile() => 0): int)
      val () = put_u32_little(r, at)
      val () = put_text(r, name)
      val () = (if _in_zip64(sizes) then _put_sizes(r, size, kept_size) else ()): void
      val () = _put_extras(r, extras, size, kept_size)
    in 46 + name_size + extras_size end

(* The central directory's entries, which are freed; what it takes in all (test books) *)
fun _centrals {k:nat} .<k>. (r: !$B.sized_rope, ps: packed(k), taken: int): int =
  case+ ps of
  | ~PackedNil() => taken
  | ~PackedCons(name, method, crc, size, kept_size, at, quirks, rest) => let
      val entry_size = _put_central(r, name, method, crc, size, kept_size, at, quirks)
      val () = text_free(name)
      val () = quirks_free(quirks)
    in _centrals(r, rest, taken + entry_size) end

fun _count {j,k:nat} .<k>. (es: !zip_entries(k), before: int j): int (j + k) =
  case+ es of
  | ZipNil() => before
  | ZipCons(_, _, _, _, _, rest) => _count(rest, before + 1)

fun _free_entries {k:nat} .<k>. (es: zip_entries(k)): void =
  case+ es of
  | ~ZipNil() => ()
  | ~ZipCons(name, _, _, quirks, data, rest) => let
      val () = text_free(name)
      val () = quirks_free(quirks)
      val () = blob_free(data)
    in _free_entries(rest) end

(* The ZIP64 end record of count entries in the central directory at central_at, and its locator (test books) *)
fn _put_end64 (r: !$B.sized_rope, count: int, central_size: int, central_at: int): void = let
  val () = put_uint_little(r, 0x06064B50u)
  val () = _put_u64_little(r, 44)
  val () = put_u16_little(r, 45)
  val () = put_u16_little(r, 45)
  val () = put_u32_little(r, 0)
  val () = put_u32_little(r, 0)
  val () = _put_u64_little(r, count)
  val () = _put_u64_little(r, count)
  val () = _put_u64_little(r, central_size)
  val () = _put_u64_little(r, central_at)
  val () = put_uint_little(r, 0x07064B50u)
  val () = put_u32_little(r, 0)
  val () = _put_u64_little(r, central_at + central_size)
in put_u32_little(r, 1) end

(* The end record (test books) *)
fn _put_end (r: !$B.sized_rope, form: zip_end_form, count: int, central_size: int, central_at: int): void = let
  val () = put_uint_little(r, 0x06054B50u)
  val () = put_u16_little(r, 0)
  val () = put_u16_little(r, 0)
in
  case+ form of
  | EndPlain() => let
      val () = put_u16_little(r, count)
      val () = put_u16_little(r, count)
      val () = put_u32_little(r, central_size)
    in put_u32_little(r, central_at) end
  | EndZip64() => let
      val () = put_u16_little(r, 65535)
      val () = put_u16_little(r, 65535)
      val () = put_uint_little(r, 0xFFFFFFFFu)
    in put_uint_little(r, 0xFFFFFFFFu) end
end

fn _put_archive {k:nat | k <= 65535} (r: !$B.sized_rope, es: zip_entries(k), count: int k, form: zip_end_form, comment: !text): void = let
  val @(written, central_at) = _locals(r, es, 0, PackedNil())
  val central_size = _centrals(r, _reversed(written, PackedNil()), 0)
  val () = (case+ form of
    | EndPlain() => ()
    | EndZip64() => _put_end64(r, count, central_size, central_at)): void
  val () = _put_end(r, form, count, central_size, central_at)
  val () = put_u16_little(r, text_len(comment))
in put_text(r, comment) end

implement put_zip (r, es, ending) = let
  val count = _count(es, 0)
  val ~ZipEnding(form, comment) = ending
  val put = (if count <= 65535 then let val () = _put_archive(r, es, count, form, comment) in ZipPut() end
    else let val () = _free_entries(es) in ZipTooManyEntries() end): zip_put
  val () = text_free(comment)
in put end
