#target native

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use zip as Z

staload "lint_text.sats"

(* One member of a published package's zip archive (quire#1215, keyword: page-state; the member `src/lib.bats` of the pwa
   archive that bats.lock names, which the python this lint replaced read with zipfile). The archive is an array of at most 1048575
   bytes read whole by the caller; its central directory is searched for the member's name, and the member is copied (stored)
   or inflated by the zip package's proved inflate into an array of its own. Only an archive of one disk with no ZIP64
   fields is read: a size or an offset that needs the top bit is refused as malformed. A member over 1048575 bytes is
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

(* The byte at p, or 0 outside the archive's n bytes (a field past the end is then refused by its own check) *)
fn u8 {l:agz}{m:pos}{n:nat | n <= m} (a: !$A.arr(byte, l, m), n: int n, p: Int): [v:nat | v < 256] int v =
  if p < 0 then 0
  else if p >= n then 0
  else $AR.low_byte(byte_in(a, n, p))

fn u16 {l:agz}{m:pos}{n:nat | n <= m} (a: !$A.arr(byte, l, m), n: int n, p: Int): [v:nat | v < 65536] int v = u8(a, n, p) + 256 * u8(a, n, p + 1)

(* The 32-bit field, or -1 when it needs the top bit *)
fn u32 {l:agz}{m:pos}{n:nat | n <= m} (a: !$A.arr(byte, l, m), n: int n, p: Int): Int =
  if u8(a, n, p + 3) >= 128 then ~1
  else u8(a, n, p) + 256 * u8(a, n, p + 1) + 65536 * u8(a, n, p + 2) + 16777216 * u8(a, n, p + 3)

(* The end-of-central-directory record: the last PK 5 6 at or before p, looking back at most fuel bytes, or -1 *)
fun eocd_loop {l:agz}{m:pos}{n:nat | n <= m}{fuel:nat} .<fuel>.
  (a: !$A.arr(byte, l, m), n: int n, p: Int, fuel: int fuel): Int =
  if fuel <= 0 then ~1
  else if p < 0 then ~1
  else if u8(a, n, p) = 80 && u8(a, n, p + 1) = 75 && u8(a, n, p + 2) = 5 && u8(a, n, p + 3) = 6 then p
  else eocd_loop(a, n, p - 1, fuel - 1)

(* The central directory entry named `name`, from p, the entries left; its position or -1 *)
fun find_loop {l:agz}{m:pos}{n:nat | n <= m}{left:nat}{sl:nat} .<left>.
  (a: !$A.arr(byte, l, m), n: int n, p: Int, left: int left, name: string sl, slen: int sl): Int =
  if left <= 0 then ~1
  else if p < 0 then ~1
  else if p + 46 > n then ~1
  else if u8(a, n, p) != 80 || u8(a, n, p + 1) != 75 || u8(a, n, p + 2) != 1 || u8(a, n, p + 3) != 2 then ~1
  else let
    val name_len = u16(a, n, p + 28)
    val next = p + 46 + name_len + u16(a, n, p + 30) + u16(a, n, p + 32)
  in
    if name_len = slen && text_is_here(has_text_at(a, n, p + 46, name)) then p
    else find_loop(a, n, next, left - 1, name, slen)
  end

fun copy_in_loop {l:agz}{m:pos}{n:nat | n <= m}{ld:agz}{cap:pos}{k:nat | k < cap}{i:nat | i <= k} .<k - i>.
  (a: !$A.arr(byte, l, m), n: int n, dst: !$A.arr(byte, ld, cap), from: Int, k: int k, i: int i): void =
  if i >= k then ()
  else let
    val () = $A.set<byte>(dst, i, $A.int2byte(u8(a, n, from + i)))
  in copy_in_loop(a, n, dst, from, k, i + 1) end

fun copy_comp_loop {l:agz}{m:pos}{n:nat | n <= m}{lc:agz}{k:pos}{i:nat | i <= k} .<k - i>.
  (a: !$A.arr(byte, l, m), n: int n, comp: !$A.arr(byte, lc, k), from: Int, k: int k, i: int i): void =
  if i >= k then ()
  else let
    val () = $A.set<byte>(comp, i, $A.int2byte(u8(a, n, from + i)))
  in copy_comp_loop(a, n, comp, from, k, i + 1) end

fun copy_out_loop {lo,ld:agz}{size:pos | size <= 1048576}{cs:$A.cells}{cap:pos | size < cap}{i:nat | i <= size} .<size - i>.
  (out: !$A.barr(lo, size, cs), dst: !$A.arr(byte, ld, cap), size: int size, i: int i): void =
  if i >= size then ()
  else let
    val (_ | v) = $A.barr_get(out, i)
    val () = $A.set<byte>(dst, i, $A.int2byte(v))
  in copy_out_loop(out, dst, size, i + 1) end

(* The compressed bytes a[from, from + size) inflated *)
fn inflate_member {l:agz}{m:pos}{n:nat | n <= m}{cs:pos | cs <= 1048576}
  (a: !$A.arr(byte, l, m), n: int n, from: Int, size: int cs): member_text = let
  val comp = $A.alloc<byte>(size)
  val () = copy_comp_loop(a, n, comp, from, size, 0)
  val (len_proof | barr) = $A.barr_of_arr(comp)
  val @(fz, view) = $A.barr_freeze(barr)
  val r = $Z.inflate_cells_proved(len_proof | view, size)
  val () = $A.cborrow_drop(fz, view)
  val () = $A.free<byte>($A.barr_to_arr($A.barr_thaw(fz)))
in
  case+ r of
  | ~$Z.inflated_cells_done(_, _ | out, produced) =>
    if produced > 1048575 then let
      val () = $A.barr_free(out)
    in member_too_large() end
    else let
      val dst = $A.alloc<byte>(produced + 1)
      val () = copy_out_loop(out, dst, produced, 0)
      val () = $A.barr_free(out)
    in member_ok(dst, produced) end
  | ~$Z.inflated_cells_empty(_ | ) => let
      val dst = $A.alloc<byte>(1)
    in member_ok(dst, 0) end
  | ~$Z.inflated_cells_malformed() => member_malformed()
  | ~$Z.inflated_cells_too_large() => member_too_large()
end

(* The member whose central directory entry is at e: its local header and data are in the archive, its method is stored or deflated *)
fn read_entry {l:agz}{m:pos}{n:nat | n <= m} (a: !$A.arr(byte, l, m), n: int n, e: Int): member_text = let
  val method = u16(a, n, e + 10)
  val size = u32(a, n, e + 20)
  val header = u32(a, n, e + 42)
in
  if header < 0 then member_malformed()
  else if size < 0 then member_malformed()
  else if header + 30 > n then member_malformed()
  else if u8(a, n, header) != 80 || u8(a, n, header + 1) != 75 || u8(a, n, header + 2) != 3 || u8(a, n, header + 3) != 4 then member_malformed()
  else let
    val data = header + 30 + u16(a, n, header + 26) + u16(a, n, header + 28)
  in
    if data + size > n then member_malformed()
    else if size > 1048575 then member_too_large()
    else if method = 0 then let
      val dst = $A.alloc<byte>(size + 1)
      val () = copy_in_loop(a, n, dst, data, size, 0)
    in member_ok(dst, size) end
    else if method = 8 then
      (if size > 0 then inflate_member(a, n, data, size) else member_malformed())
    else member_malformed()
  end
end

(* The member `name` of the archive a[0, n) *)
#pub fn archive_member {l:agz}{m:pos}{n:nat | n <= m}{sl:nat}
  (a: !$A.arr(byte, l, m), n: int n, name: string sl): member_text

implement archive_member (a, n, name) = let
  val eocd = eocd_loop(a, n, n - 22, 65558)
in
  if eocd < 0 then member_malformed()
  else let
    val offset = u32(a, n, eocd + 16)
    val entries = u16(a, n, eocd + 10)
  in
    if offset < 0 then member_malformed()
    else let
      val e = find_loop(a, n, offset, entries, name, g1u2i(string1_length(name)))
    in
      if e < 0 then member_missing()
      else read_entry(a, n, e)
    end
  end
end
