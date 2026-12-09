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
   find_ref the entry of the member's name, find_data its compressed data from its local header, each a range the
   package proves inside the archive, so every position read here is one of those ranges. The data is copied (stored) or
   inflated by the package's proved inflate into an array of its own. A member over LARGE_TEXT_MOST bytes is
   `member_too_large`, never cut. *)

#pub datavtype member_text =
  | {l:agz}{m:pos}{n:nat | n < m} member_ok of ($A.arr(byte, l, m), int n)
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

(* The member's bytes from the span find_data proved inside the archive *)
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

(* The member of the entry: its 30-byte local header read from where the entry says, then its data *)
fn entry_text {l:agz}{m:pos}{n:nat | n <= m} (archive: !$A.arr(byte, l, m), n: int n, entry: $Z.zip_ref(n)): member_text = let
  val at = $Z.ref_header(entry)
  val header = $A.alloc<byte>(30)
  val () = copy_range_loop(archive, n, header, at, 30, 0)
  val data = $Z.find_data(header, entry, n)
  val () = $A.free<byte>(header)
  val () = (case+ entry of ~$Z.zip_ref_mk(_, _, _, _, _, _) => ())
in
  case+ data of
  | ~$R.none() => member_malformed()
  | ~$R.some(span) => span_text(archive, n, span)
end

fun put_name_loop {l:agz}{length:nat}{i:nat | i <= length} .<length - i>.
  (bytes: !$A.arr(byte, l, length), name: string length, length: int length, i: int i): void =
  if i >= length then ()
  else let
    val () = $A.set<byte>(bytes, i, $A.int2byte($AR.low_byte(char2int0(string_get_at(name, i)))))
  in put_name_loop(bytes, name, length, i + 1) end

(* The entry named `name` in the central directory, read from the directory's offset *)
fn directory_text {l:agz}{m:pos}{n:nat | n <= m}{size:pos}{length:pos | length <= 1048576}
  (archive: !$A.arr(byte, l, m), n: int n, directory: $Z.zip_cd(n, size), name: string length, length: int length): member_text = let
  val at = $Z.cd_offset(directory)
  val size = $Z.cd_size(directory)
in
  if size > 1048576 then let
    val () = (case+ directory of ~$Z.zip_cd_mk(_, _, _) => ())
  in member_too_large() end
  else let
    val entries = $A.alloc<byte>(size)
    val () = copy_range_loop(archive, n, entries, at, size, 0)
    val bytes = $A.alloc<byte>(length)
    val () = put_name_loop(bytes, name, length, 0)
    val @(frozen, view) = $A.freeze<byte>(bytes)
    val found = $Z.find_ref(entries, directory, n, view, length)
    val () = $A.drop<byte>(frozen, view)
    val () = $A.free<byte>($A.thaw<byte>(frozen))
    val () = $A.free<byte>(entries)
    val () = (case+ directory of ~$Z.zip_cd_mk(_, _, _) => ())
  in
    case+ found of
    | ~$R.none() => member_missing()
    | ~$R.some(entry) => entry_text(archive, n, entry)
  end
end

fn tail_bytes {n:pos} (n: int n): [t:pos | t <= n; t <= $Z.ZIP_TAIL_MAX] int t =
  if n > 65633 then 65633 else n

(* The member `name` of the archive archive[0, n) *)
#pub fn archive_member {l:agz}{m:pos}{n:nat | n <= m}{length:nat}
  (archive: !$A.arr(byte, l, m), n: int n, name: string length): member_text

implement archive_member (archive, n, name) = let
  val length = g1u2i(string1_length(name))
in
  if n <= 0 then member_malformed()
  else if length <= 0 then member_missing()
  else if length > 65535 then member_missing()
  else let
    val t = tail_bytes(n)
    val tail = $A.alloc<byte>(t)
    val () = copy_range_loop(archive, n, tail, n - t, t, 0)
    val directory = $Z.find_cd(tail, t, n)
    val () = $A.free<byte>(tail)
  in
    case+ directory of
    | ~$R.none() => member_malformed()
    | ~$R.some(found) => directory_text(archive, n, found, name, length)
  end
end
