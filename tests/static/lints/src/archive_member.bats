#target native

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use result as R
#use zip as Z

staload "lint_text.sats"

(* One member of a published package's zip archive (quire#1215, keyword: page-state; the member `src/lib.bats` of the pwa
   archive that bats.lock names, which the python this lint replaced read with zipfile). The archive is an array read whole
   by the caller. It is read by the zip package's own reader: find_cd finds the central directory in the archive's tail,
   cd_refs its entries, cd_name_eq the entry of the member's name, find_data_at its compressed data from its local
   header, each a range the package proves inside the archive, so every position read here is one of those ranges. The data is copied (stored) or
   inflated by the package's proved inflate into an array of its own. A member over LARGE_TEXT_MOST bytes is
   `member_too_large`, never cut. *)

#pub datavtype member_text =
  | {l:agz}{m:pos}{n:nat | n < m; n <= LARGE_TEXT_MOST} member_ok of ($A.arr(byte, l, m), int n)
  | member_missing of ()
  | member_malformed of ()
  | member_too_large of ()

#pub fn member_text_free (t: member_text): void

implement member_text_free (t) =
  case+ t of
  | ~member_ok(a, _) => $A.free<byte>(a)
  | ~member_missing() => ()
  | ~member_malformed() => ()
  | ~member_too_large() => ()

(* The bytes archive[from, from + count) put at destination[0, count) *)
fun copy_range_loop {l:agz}{m:pos}{n:nat | n <= m}{ld:agz}{cap:pos}{from:nat}{count:nat | from + count <= n; count <= cap}
  {i:nat | i <= count} .<count - i>.
  (archive: !$A.arr(byte, l, m), n: int n, destination: !$A.arr(byte, ld, cap), from: int from, count: int count, i: int i): void =
  if i >= count then ()
  else let
    val () = $A.set<byte>(destination, i, $A.get<byte>(archive, from + i))
  in copy_range_loop(archive, n, destination, from, count, i + 1) end

fun copy_out_loop {lo,ld:agz}{size:pos | size <= 1048576}{cs:$A.cells}{cap:pos | size < cap}{i:nat | i <= size} .<size - i>.
  (out: !$A.barr(lo, size, cs), dst: !$A.arr(byte, ld, cap), size: int size, i: int i): void =
  if i >= size then ()
  else let
    val (_ | v) = $A.barr_get(out, i)
    val () = $A.set<byte>(dst, i, $A.int2byte(v))
  in copy_out_loop(out, dst, size, i + 1) end

(* The deflated bytes archive[from, from + size) inflated *)
fn inflate_span {l:agz}{m:pos}{n:nat | n <= m}{from:nat}{size:pos | from + size <= n; size <= LARGE_TEXT_MOST}
  (archive: !$A.arr(byte, l, m), n: int n, from: int from, size: int size): member_text = let
  val compressed = $A.alloc<byte>(size)
  val () = copy_range_loop(archive, n, compressed, from, size, 0)
  val (length | cells) = $A.barr_of_arr(compressed)
  val @(frozen, view) = $A.barr_freeze(cells)
  val inflated = $Z.inflate_cells_proved(length | view, size)
  val () = $A.cborrow_drop(frozen, view)
  val () = $A.free<byte>($A.barr_to_arr($A.barr_thaw(frozen)))
in
  case+ inflated of
  | ~$Z.inflated_cells_done(_, _ | out, produced) =>
    if produced > LARGE_TEXT_MOST then let
      val () = $A.barr_free(out)
    in member_too_large() end
    else let
      val text = $A.alloc<byte>(produced + 1)
      val () = copy_out_loop(out, text, produced, 0)
      val () = $A.barr_free(out)
    in member_ok(text, produced) end
  | ~$Z.inflated_cells_empty(_ | ) => member_ok($A.alloc<byte>(1), 0)
  | ~$Z.inflated_cells_malformed() => member_malformed()
  | ~$Z.inflated_cells_too_large() => member_too_large()
end

(* The member's bytes from the span find_data_at proved inside the archive *)
fn span_text {l:agz}{m:pos}{n:nat | n <= m} (archive: !$A.arr(byte, l, m), n: int n, span: $Z.zip_span(n)): member_text =
  case+ span of
  | ~$Z.zip_span_mk(from, size, packing, _) =>
    if size > LARGE_TEXT_MOST then member_too_large()
    else (case+ packing of
      | $Z.Stored() => let
          val text = $A.alloc<byte>(size + 1)
          val () = copy_range_loop(archive, n, text, from, size, 0)
        in member_ok(text, size) end
      | $Z.Deflated() =>
        if size <= 0 then member_malformed()
        else inflate_span(archive, n, from, size))

(* The bytes of a member's local header, fixed by the format *)
stadef LOCAL_HEADER_BYTES = 30
macdef LOCAL_HEADER_BYTES = 30
(* The most bytes array's alloc gives (its bound), so a directory larger is `listing_too_large` *)
#pub stadef DIRECTORY_MOST = 1048576
#pub macdef DIRECTORY_MOST = 1048576

(* The member of the entry cd_refs gave (its local header at h, inside the archive): its 30-byte local header read,
   find_data_at's span inside the archive, its bytes copied or inflated *)
#pub fn entry_member {l:agz}{m:pos}{n:nat | n <= m}{h:nat | h + 30 <= n}{cs,u:nat}
  (archive: !$A.arr(byte, l, m), n: int n, h: int h, cs: int cs, method: $Z.compression, u: int u): member_text

implement entry_member (archive, n, h, cs, method, u) = let
  val header = $A.alloc<byte>(LOCAL_HEADER_BYTES)
  val () = copy_range_loop(archive, n, header, h, LOCAL_HEADER_BYTES, 0)
  val data = $Z.find_data_at(header, h, cs, method, u, n)
  val () = $A.free<byte>(header)
in
  case+ data of
  | ~$R.none() => member_malformed()
  | ~$R.some(span) => span_text(archive, n, span)
end

(* The central directory of the archive archive[0, n), read by the zip package: the directory's bytes (copied from
   its offset c, s of them, c + s <= n) and every entry cd_refs gives, with its name [no, no + nl) in those bytes *)
#pub datavtype archive_listing(n:int) =
  | {ld:agz}{c:nat}{s:pos | c + s <= n; s <= DIRECTORY_MOST}{k:nat}
    listing_entries(n) of ($A.arr(byte, ld, s), int c, int s, $Z.zip_refs(n, s, k))
  | listing_no_directory(n) of ()  (* find_cd finds no end record that names a directory inside the archive *)
  | listing_malformed(n) of ()     (* cd_refs: a record of the directory is not an entry, or runs past it *)
  | listing_too_large(n) of ()     (* a directory of more than DIRECTORY_MOST bytes *)

fn tail_bytes {n:pos} (n: int n): [t:pos | t <= n; t <= $Z.ZIP_TAIL_MAX] int t =
  if n > 65633 then 65633 else n

(* The listing of archive[0, n): find_cd on its last ZIP_TAIL_MAX bytes, then cd_refs on its directory *)
#pub fn archive_listing {l:agz}{m:pos}{n:nat | n <= m} (archive: !$A.arr(byte, l, m), n: int n): archive_listing(n)

implement archive_listing (archive, n) =
  if n <= 0 then listing_no_directory()
  else let
    val t = tail_bytes(n)
    val tail = $A.alloc<byte>(t)
    val () = copy_range_loop(archive, n, tail, n - t, t, 0)
    val directory = $Z.find_cd(tail, t, n)
    val () = $A.free<byte>(tail)
  in
    case+ directory of
    | ~$R.none() => listing_no_directory()
    | ~$R.some(found) => let
        val at = $Z.cd_offset(found)
        val size = $Z.cd_size(found)
      in
        if size > DIRECTORY_MOST then let
          val () = (case+ found of ~$Z.zip_cd_mk(_, _, _) => ())
        in listing_too_large() end
        else let
          val entries = $A.alloc<byte>(size)
          val () = copy_range_loop(archive, n, entries, at, size, 0)
          val refs = $Z.cd_refs(entries, found, n)
          val () = (case+ found of ~$Z.zip_cd_mk(_, _, _) => ())
        in
          case+ refs of
          | ~$R.none() => let
              val () = $A.free<byte>(entries)
            in listing_malformed() end
          | ~$R.some(all) => listing_entries(entries, at, size, all)
        end
      end
  end

#pub fn archive_listing_free {n:int} (listing: archive_listing(n)): void

implement archive_listing_free (listing) =
  case+ listing of
  | ~listing_entries(entries, _, _, refs) => let
      val () = $A.free<byte>(entries)
    in $Z.zip_refs_free(refs) end
  | ~listing_no_directory() => ()
  | ~listing_malformed() => ()
  | ~listing_too_large() => ()

(* The first entry whose name is the given one, by cd_name_eq *)
datavtype named_entry(z:int) =
  | {h:nat | h + 30 <= z}{cs,u:nat} named_at(z) of (int h, int cs, $Z.compression, int u)
  | named_none(z) of ()

fun named_loop {ld:agz}{z:int}{s:pos}{k:nat}{lb:agz}{nb:pos} .<k>.
  (entries: !$A.arr(byte, ld, s), refs: $Z.zip_refs(z, s, k), name: !$A.borrow(byte, lb, nb), nb: int nb): named_entry(z) =
  case+ refs of
  | ~$Z.zip_refs_nil() => named_none()
  | ~$Z.zip_refs_cons(h, cs, method, u, no, nl, rest) =>
    if $Z.cd_name_eq(entries, no, nl, name, nb) then let
      val () = $Z.zip_refs_free(rest)
    in named_at(h, cs, method, u) end
    else named_loop(entries, rest, name, nb)

(* The member whose name is name[0, nb) of archive[0, n): the one member reader of the lints (the page-state lint's
   `src/lib.bats`, each source of the proofs audit) *)
#pub fn archive_member_named {l:agz}{m:pos}{n:nat | n <= m}{lb:agz}{nb:pos}
  (archive: !$A.arr(byte, l, m), n: int n, name: !$A.borrow(byte, lb, nb), nb: int nb): member_text

implement archive_member_named (archive, n, name, nb) =
  case+ archive_listing(archive, n) of
  | ~listing_entries(entries, _, _, refs) => let
      val found = named_loop(entries, refs, name, nb)
      val () = $A.free<byte>(entries)
    in
      case+ found of
      | ~named_at(h, cs, method, u) => entry_member(archive, n, h, cs, method, u)
      | ~named_none() => member_missing()
    end
  | ~listing_no_directory() => member_malformed()
  | ~listing_malformed() => member_malformed()
  | ~listing_too_large() => member_too_large()

fun put_name_loop {l:agz}{length:nat}{i:nat | i <= length} .<length - i>.
  (bytes: !$A.arr(byte, l, length), name: string length, length: int length, i: int i): void =
  if i >= length then ()
  else let
    val () = $A.set<byte>(bytes, i, $A.int2byte($AR.low_byte(char2int0(string_get_at(name, i)))))
  in put_name_loop(bytes, name, length, i + 1) end

(* The member `name` of the archive archive[0, n) *)
#pub fn archive_member {l:agz}{m:pos}{n:nat | n <= m}{length:nat}
  (archive: !$A.arr(byte, l, m), n: int n, name: string length): member_text

implement archive_member (archive, n, name) = let
  val length = g1u2i(string1_length(name))
in
  if length <= 0 then member_missing()
  else if length > 65535 then member_missing()
  else let
    val bytes = $A.alloc<byte>(length)
    val () = put_name_loop(bytes, name, length, 0)
    val @(frozen, view) = $A.freeze<byte>(bytes)
    val answer = archive_member_named(archive, n, view, length)
    val () = $A.drop<byte>(frozen, view)
    val () = $A.free<byte>($A.thaw<byte>(frozen))
  in answer end
end
