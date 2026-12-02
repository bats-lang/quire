#target native

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use zip as Z

staload "source_text.sats"
staload "store.sats"
staload "paths.sats"
staload "scan.sats"
staload "audit.sats"
staload "files.sats"

(* A published package is a zip archive (quire#1208, keyword: proofs audit; `sources` of the python audit this replaced (quire#1208) reads
   a zip for its `src/*.bats`). The archive is read whole into an array of 1048576 bytes (a larger one is refused as its
   own case); its central directory names the members; a member is inflated when its source is read, never kept. The
   label of a member is `<archive file name>:<member>`, its scope the archive's name without its version, its file
   the member's name. Only the central directory of an archive of one disk with no ZIP64 fields is read: a member whose
   size or offset does not fit 31 bits is left out. *)

fn u8 {l:agz}{n:nat | n <= 1048576} (a: !$A.arr(byte, l, 1048576), n: int n, p: Int): [v:nat | v < 256] int v =
  $AR.low_byte(byte_in(a, n, p))

fn u16 {l:agz}{n:nat | n <= 1048576} (a: !$A.arr(byte, l, 1048576), n: int n, p: Int): Int = u8(a, n, p) + 256 * u8(a, n, p + 1)

(* The 32-bit field, or -1 when it needs the top bit *)
fn u32 {l:agz}{n:nat | n <= 1048576} (a: !$A.arr(byte, l, 1048576), n: int n, p: Int): Int =
  if u8(a, n, p + 3) >= 128 then ~1
  else u8(a, n, p) + 256 * u8(a, n, p + 1) + 65536 * u8(a, n, p + 2) + 16777216 * u8(a, n, p + 3)

fun eocd_loop {l:agz}{n:nat | n <= 1048576}{fuel:nat} .<fuel>.
  (a: !$A.arr(byte, l, 1048576), n: int n, p: Int, fuel: int fuel): Int =
  if fuel <= 0 then ~1
  else if p < 0 then ~1
  else if u8(a, n, p) = 80 && u8(a, n, p + 1) = 75 && u8(a, n, p + 2) = 5 && u8(a, n, p + 3) = 6 then p
  else eocd_loop(a, n, p - 1, fuel - 1)

(* ------------------------------------------------------------
   The scope of a member: the archive's name before `_<version>.bats`, the version being `\d[\d.]*(dev\d+)?`
   ------------------------------------------------------------ *)

fun digits_dots_end {l:agz}{p:nat | p <= 1048576}{fuel:nat} .<fuel>.
  (pool: !$A.arr(byte, l, 1048576), p: int p, e: Int, fuel: int fuel): Int =
  if fuel <= 0 then p
  else if p >= 1048576 then p
  else if p >= e then p
  else if is_digit(byte_in(pool, 1048576, p)) || byte_in(pool, 1048576, p) = 46 then digits_dots_end(pool, p + 1, e, fuel - 1)
  else p

fun all_digits {l:agz}{p:nat | p <= 1048576}{fuel:nat} .<fuel>.
  (pool: !$A.arr(byte, l, 1048576), p: int p, e: Int, fuel: int fuel): bool =
  if p >= e then true
  else if fuel <= 0 then false
  else if p >= 1048576 then false
  else if is_digit(byte_in(pool, 1048576, p)) then all_digits(pool, p + 1, e, fuel - 1)
  else false

(* pool[p, e) is `[\d.]*(dev\d+)?` *)
fn version_middle {l:agz} (pool: !$A.arr(byte, l, 1048576), p: Int, e: Int): bool = let
  val q = digits_dots_end(pool, clamp_to(1048576, p), e, 1048576)
in
  if q >= e then true
  else if text_at(pool, 1048576, q, "dev") then (if q + 3 < e then all_digits(pool, clamp_to(1048576, q + 3), e, 1048576) else false)
  else false
end

(* The start of the leftmost `_<version>.bats` ending the name pool[at, at + len), or -1 *)
fun version_from {l:agz}{i:nat} .<i>.
  (pool: !$A.arr(byte, l, 1048576), at: Int, len: Int, first: Int, i: int i): Int =
  if i <= 0 then ~1
  else let
    val p = at + first
  in
    if p + 7 > at + len then ~1
    else if byte_in(pool, 1048576, p) = 95 && is_digit(byte_in(pool, 1048576, p + 1))
         && text_at(pool, 1048576, at + len - 5, ".bats") && version_middle(pool, p + 2, at + len - 5) then first
    else version_from(pool, at, len, first + 1, i - 1)
  end

fn scope_length {l:agz} (pool: !$A.arr(byte, l, 1048576), at: Int, len: Int): Int = let
  val cut = (if len < 7 then ~1 else version_from(pool, at, len, 0, clamp_to(8192, len))): Int
in if cut >= 0 then cut else len end

(* The last `/` of pool[at, at + len), or -1 *)
fun last_byte {l:agz}{i:nat} .<i>. (pool: !$A.arr(byte, l, 1048576), at: Int, c: int, i: int i): Int =
  if i <= 0 then ~1
  else if at + i - 1 >= 1048576 then ~1
  else if byte_in(pool, 1048576, at + i - 1) = c then at + i - 1
  else last_byte(pool, at, c, i - 1)

#pub fn last_slash_in {l:agz} (pool: !$A.arr(byte, l, 1048576), at: Int, len: Int): Int

implement last_slash_in (pool, at, len) = last_byte(pool, at, 47, clamp_to(1048576, len))

(* ------------------------------------------------------------
   The members
   ------------------------------------------------------------ *)

(* The member of the archive pool[at, at + len) named arc[name_at, name_at + name_len), when its local header and data are in
   the archive and its method is stored or deflated: 1 when added, 0 when left out *)
fn add_member {l,lt,la:agz}{n:nat | n <= 1048576}
  (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), arc: !$A.arr(byte, la, 1048576), n: int n,
   at: Int, len: Int, name_at: Int, name_len: Int, method: Int, size: Int, header: Int): Int =
  if header < 0 then 0
  else if size < 0 then 0
  else if method != 0 && method != 8 then 0
  else if header + 30 > n then 0
  else if u8(arc, n, header) != 80 || u8(arc, n, header + 1) != 75 || u8(arc, n, header + 2) != 3 || u8(arc, n, header + 3) != 4 then 0
  else let
    val data = header + 30 + u16(arc, n, header + 26) + u16(arc, n, header + 28)
  in
    if data + size > n then 0
    else let
      val slash = last_slash_in(pool, at, len)
      val base_at = (if slash >= 0 then slash + 1 else at): Int
      val base_len = at + len - base_at
      val label = new_path()
      val o1 = path_put_pool(label, 0, pool, base_at, base_len)
      val o2 = path_put_text(label, o1, ":")
      val o3 = path_put_pool(label, o2, arc, name_at, name_len)
    in
      if o3 >= 8191 then let
        val () = $A.free<byte>(label)
        val () = note_trouble()
      in 0 end
      else let
        val label_at = pool_path(pool, label, o3)
        val () = $A.free<byte>(label)
        val file_at = pool_bytes(pool, arc, n, name_at, name_len)
      in
        if label_at < 0 then let
          val () = note_trouble()
        in 0 end
        else if file_at < 0 then let
          val () = note_trouble()
        in 0 end
        else let
          val () = push_source(tab, label_at, o3, at, len, base_at, scope_length(pool, base_at, base_len), file_at, name_len, data, size, method, 1)
        in 1 end
      end
    end
  end

(* The members of the central directory from p, the entries left; the count of members added *)
fun directory_loop {l,lt,la:agz}{n:nat | n <= 1048576}{left:nat} .<left>.
  (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), arc: !$A.arr(byte, la, 1048576), n: int n,
   at: Int, len: Int, p: Int, left: int left, acc: Int): Int =
  if left <= 0 then acc
  else if p < 0 then acc
  else if p + 46 > n then acc
  else if u8(arc, n, p) != 80 || u8(arc, n, p + 1) != 75 || u8(arc, n, p + 2) != 1 || u8(arc, n, p + 3) != 2 then acc
  else let
    val name_len = u16(arc, n, p + 28)
    val extra_len = u16(arc, n, p + 30)
    val comment_len = u16(arc, n, p + 32)
    val next = p + 46 + name_len + extra_len + comment_len
  in
    if p + 46 + name_len > n then acc
    else let
      val member = (name_len >= 9 && text_at(arc, n, p + 46, "src/") && text_at(arc, n, p + 46 + name_len - 5, ".bats")): bool
      val added = (if member then add_member(pool, tab, arc, n, at, len, p + 46, name_len, u16(arc, n, p + 10), u32(arc, n, p + 20), u32(arc, n, p + 42)) else 0): Int
    in directory_loop(pool, tab, arc, n, at, len, next, left - 1, acc + added) end
  end

(* The archive pool[at, at + len), read into arc[0, n): its members are added; -1 when it is not an archive *)
#pub fn add_archive {l,lt,la:agz}{n:nat | n <= 1048576}
  (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), arc: !$A.arr(byte, la, 1048576), n: int n, at: Int, len: Int): Int

implement add_archive (pool, tab, arc, n, at, len) = let
  val e = eocd_loop(arc, n, n - 22, 65558)
in
  if e < 0 then ~1
  else let
    val entries = u16(arc, n, e + 10)
    val offset = u32(arc, n, e + 16)
  in
    if offset < 0 then ~1
    else directory_loop(pool, tab, arc, n, at, len, offset, clamp_to(65535, entries), 0)
  end
end

(* ------------------------------------------------------------
   Reading a member: stored bytes are copied, deflated ones inflated by the zip package's proved inflate
   ------------------------------------------------------------ *)

fun copy_stored_loop {l,lt:agz}{n:nat | n <= 1048576}{k:nat}{i:nat | i <= k} .<k - i>.
  (arc: !$A.arr(byte, l, 1048576), n: int n, text: !$A.arr(byte, lt, 1048576), from: Int, k: int k, i: int i): void =
  if i >= k then ()
  else if i >= 1048576 then ()
  else let
    val () = $A.set<byte>(text, i, $A.int2byte(u8(arc, n, from + i)))
  in copy_stored_loop(arc, n, text, from, k, i + 1) end

fun copy_comp_loop {l,lc:agz}{n:nat | n <= 1048576}{k:pos}{i:nat | i <= k} .<k - i>.
  (arc: !$A.arr(byte, l, 1048576), n: int n, comp: !$A.arr(byte, lc, k), from: Int, k: int k, i: int i): void =
  if i >= k then ()
  else let
    val () = $A.set<byte>(comp, i, $A.int2byte(u8(arc, n, from + i)))
  in copy_comp_loop(arc, n, comp, from, k, i + 1) end

fun copy_out_loop {lo,lt:agz}{size:pos | size <= 1048576}{cs:$A.cells}{i:nat | i <= size} .<size - i>.
  (out: !$A.barr(lo, size, cs), text: !$A.arr(byte, lt, 1048576), size: int size, i: int i): void =
  if i >= size then ()
  else let
    val (_ | v) = $A.barr_get(out, i)
    val () = $A.set<byte>(text, i, $A.int2byte(v))
  in copy_out_loop(out, text, size, i + 1) end

fn inflate_member {l,lt:agz}{n:nat | n <= 1048576}{cs:pos | cs <= 1048576}
  (arc: !$A.arr(byte, l, 1048576), n: int n, text: !$A.arr(byte, lt, 1048576), from: Int, size: int cs): Int = let
  val comp = $A.alloc<byte>(size)
  val () = copy_comp_loop(arc, n, comp, from, size, 0)
  val (len_proof | barr) = $A.barr_of_arr(comp)
  val @(fz, view) = $A.barr_freeze(barr)
  val r = $Z.inflate_cells_proved(len_proof | view, size)
  val () = $A.cborrow_drop(fz, view)
  val () = $A.free<byte>($A.barr_to_arr($A.barr_thaw(fz)))
in
  case+ r of
  | ~$Z.inflated_cells_done(_, _ | out, produced) => let
      val () = copy_out_loop(out, text, produced, 0)
      val () = $A.barr_free(out)
    in produced end
  | ~$Z.inflated_cells_empty(_ | ) => 0
  | ~$Z.inflated_cells_malformed() => ~1
  | ~$Z.inflated_cells_too_large() => ~2
end

(* The member's bytes arc[from, from + size) read as the method says into text: its length, -1 when malformed, -2
   when it is larger than the array *)
fn member_text {l,lt:agz}{n:nat | n <= 1048576}
  (arc: !$A.arr(byte, l, 1048576), n: int n, text: !$A.arr(byte, lt, 1048576), from: Int, size: Int, method: Int): Int =
  if size < 0 then ~1
  else if from < 0 then ~1
  else if from + size > n then ~1
  else if method = 0 then let
    val () = copy_stored_loop(arc, n, text, from, clamp_to(1048576, size), 0)
  in size end
  else if size = 0 then ~1
  else if size > 1048576 then ~2
  else inflate_member(arc, n, text, from, size)

#pub fn read_member {l,lt:agz}{n:nat | n <= 1048576}
  (arc: !$A.arr(byte, l, 1048576), n: int n, text: !$A.arr(byte, lt, 1048576), from: Int, size: Int, method: Int): Int

implement read_member (arc, n, text, from, size, method) = member_text(arc, n, text, from, size, method)
