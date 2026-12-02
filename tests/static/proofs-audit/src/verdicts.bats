#target native

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use file as F
#use result as R

staload "source_text.sats"
staload "store.sats"
staload "paths.sats"

(* The verdicts of the HIGH rows (quire#1208, keyword: proofs audit; quire#840 and #841; the read_verdicts of
   the python audit this replaced (quire#1208)). A line is `scope | file | proof | kind | fixtures | reason`; its fields are kept in
   the pool and tab (store.bats). The fixtures a verdict names must be files of the reject directory
   (`g_reject_at`, `g_reject_len`: a range of the pool), as `<name>.dats` and `<name>.expect`, or an `issue:` of
   bats-lang. A line that does not hold is a bad verdict (kinds below) and is told after the rows. *)

val g_reject_at = ref<Int>(0)
val g_reject_len = ref<Int>(0)
val g_verdicts = ref<Int>(0)
val g_bad = ref<Int>(0)

#pub fn set_reject_dir (at: Int, len: Int): void

implement set_reject_dir (at, len) = let
  val () = !g_reject_at := at
  val () = !g_reject_len := len
in () end

#pub fn verdict_count (): Int

implement verdict_count () = !g_verdicts

#pub fn bad_count (): Int

implement bad_count () = !g_bad

#pub fn verdicts_reset (): void

implement verdicts_reset () = let
  val () = !g_verdicts := 0
  val () = !g_bad := 0
in () end

(* A bad verdict: kind 1 a line that is not six fields, 2 a second verdict for a key, 3 an issue that is not of
   bats-lang, 4 and 5 a fixture without its .dats or its .expect; the line, and the text it is about *)
fn add_bad {l:agz}(tab: !$A.arr(Int, l, 16384), kind: Int, line: Int, at: Int, len: Int): void = let
  val e = !g_bad
in
  if e < 0 then ()
  else if e >= 128 then ()
  else let
    val () = b_set(tab, e, 0, kind)
    val () = b_set(tab, e, 1, line)
    val () = b_set(tab, e, 2, at)
    val () = b_set(tab, e, 3, len)
  in !g_bad := e + 1 end
end

(* ------------------------------------------------------------
   A path of the reject directory, built in an array of 8192 bytes (paths.bats)
   ------------------------------------------------------------ *)

fn clamp_pos (x: Int): [k:nat | k <= 1048576] int k = if x < 0 then 0 else if x > 1048576 then 1048576 else x

(* The file `<reject dir>/<name><suffix>` exists *)
fn fixture_exists {l:agz}{sl:nat} (pool: !$A.arr(byte, l, 1048576), at: Int, len: Int, suffix: string sl): bool =
  if len < 0 then false
  else if at < 0 then false
  else let
    val path = new_path()
    val o1 = path_put_pool(path, 0, pool, !g_reject_at, !g_reject_len)
    val o2 = path_put_text(path, o1, "/")
    val o3 = path_put_pool(path, o2, pool, at, len)
    val o4 = path_put_text(path, o3, suffix)
    val @(fz, bv) = $A.freeze<byte>(path)
    val there = (if o4 >= 8191 then false else $F.file_exists(bv, 8192))
    val () = $A.drop<byte>(fz, bv)
    val () = $A.free<byte>($A.thaw<byte>(fz))
  in there end

(* ------------------------------------------------------------
   The fields of a line
   ------------------------------------------------------------ *)

(* The position of the k-th `|` (the first is 1) of pool[p, e), or -1 *)
fun nth_pipe {l:agz}{p:nat | p <= 1048576}{k:nat} .<k>.
  (pool: !$A.arr(byte, l, 1048576), n: Int, p: int p, e: Int, k: int k): Int =
  if k <= 0 then ~1
  else let
    val q = find_byte(pool, 1048576, p, e, 124)
  in
    if q < 0 then ~1
    else if k = 1 then q
    else if q + 1 > 1048576 then ~1
    else nth_pipe(pool, n, q + 1, e, k - 1)
  end

fun count_pipes {l:agz}{p:nat | p <= 1048576} .<1048576 - p>.
  (pool: !$A.arr(byte, l, 1048576), p: int p, e: Int, acc: Int): Int =
  if p >= 1048576 then acc
  else if p >= e then acc
  else count_pipes(pool, p + 1, e, (if byte_in(pool, 1048576, p) = 124 then acc + 1 else acc))

(* The field between a and b of the line, stripped: its start and its end *)
fn field_start {l:agz} (pool: !$A.arr(byte, l, 1048576), a: Int, b: Int): Int = first_non_space(pool, 1048576, a, b)

fn field_end {l:agz} (pool: !$A.arr(byte, l, 1048576), a: Int, b: Int): Int = last_non_space(pool, 1048576, a, b)

(* ------------------------------------------------------------
   The evidence: items separated by commas
   ------------------------------------------------------------ *)

fn judge_item {l,lt:agz} (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), line: Int, at: Int, len: Int): void =
  if len <= 0 then ()
  else if text_at(pool, 1048576, at, "issue:") then
    (if text_at(pool, 1048576, at, "issue:https://github.com/bats-lang/") then () else add_bad(tab, 3, line, at, len))
  else let
    val () = (if fixture_exists(pool, at, len, ".dats") then () else add_bad(tab, 4, line, at, len))
  in if fixture_exists(pool, at, len, ".expect") then () else add_bad(tab, 5, line, at, len) end

fun items_loop {l,lt:agz}{p:nat | p <= 1048576} .<1048576 - p>.
  (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), line: Int, p: int p, e: Int): void =
  if p >= 1048576 then ()
  else if p > e then ()
  else let
    val c = find_byte(pool, 1048576, p, e, 44)
    val stop = (if c < 0 then e else c): Int
    val s = first_non_space(pool, 1048576, p, stop)
    val t = last_non_space(pool, 1048576, p, stop)
    val () = judge_item(pool, tab, line, s, t - s)
  in
    if c < 0 then ()
    else if c + 1 > 1048576 then ()
    else items_loop(pool, tab, line, c + 1, e)
  end

(* ------------------------------------------------------------
   One line
   ------------------------------------------------------------ *)

(* The verdict whose four fields are those of the key, or -1 *)
fun lookup_loop {l,lt:agz}{e:nat | e <= 256} .<256 - e>.
  (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), e: int e,
   a: Int, al: Int, b: Int, bl: Int, c: Int, cl: Int, d: Int, dl: Int): Int =
  if e >= 256 then ~1
  else if e >= !g_verdicts then ~1
  else if same_range(pool, 1048576, v_get(tab, e, 0), v_get(tab, e, 1), a, al)
       && same_range(pool, 1048576, v_get(tab, e, 2), v_get(tab, e, 3), b, bl)
       && same_range(pool, 1048576, v_get(tab, e, 4), v_get(tab, e, 5), c, cl)
       && same_range(pool, 1048576, v_get(tab, e, 6), v_get(tab, e, 7), d, dl) then e
  else lookup_loop(pool, tab, e + 1, a, al, b, bl, c, cl, d, dl)

#pub fn find_verdict {l,lt:agz}
  (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), a: Int, al: Int, b: Int, bl: Int, c: Int, cl: Int, d: Int, dl: Int): Int

implement find_verdict (pool, tab, a, al, b, bl, c, cl, d, dl) =
  lookup_loop(pool, tab, 0, a, al, b, bl, c, cl, d, dl)

fn judge_line {l,lt:agz}
  (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), line: Int, p: Int, e: Int): void = let
  val first = first_non_space(pool, 1048576, p, e)
in
  if first >= e then ()
  else if byte_in(pool, 1048576, first) = 35 then ()
  else let
    val pipes = count_pipes(pool, clamp_pos(p), e, 0)
    val b1 = nth_pipe(pool, 1048576, clamp_pos(p), e, 1)
    val b2 = nth_pipe(pool, 1048576, clamp_pos(p), e, 2)
    val b3 = nth_pipe(pool, 1048576, clamp_pos(p), e, 3)
    val b4 = nth_pipe(pool, 1048576, clamp_pos(p), e, 4)
    val b5 = nth_pipe(pool, 1048576, clamp_pos(p), e, 5)
    val f0s = first_non_space(pool, 1048576, p, b1)
    val f0e = last_non_space(pool, 1048576, p, b1)
    val f1s = first_non_space(pool, 1048576, b1 + 1, b2)
    val f1e = last_non_space(pool, 1048576, b1 + 1, b2)
    val f2s = first_non_space(pool, 1048576, b2 + 1, b3)
    val f2e = last_non_space(pool, 1048576, b2 + 1, b3)
    val f3s = first_non_space(pool, 1048576, b3 + 1, b4)
    val f3e = last_non_space(pool, 1048576, b3 + 1, b4)
    val f4s = first_non_space(pool, 1048576, b4 + 1, b5)
    val f4e = last_non_space(pool, 1048576, b4 + 1, b5)
    val f5s = first_non_space(pool, 1048576, b5 + 1, e)
    val f5e = last_non_space(pool, 1048576, b5 + 1, e)
    val well_formed = (pipes = 5 && f0e > f0s && f1e > f1s && f2e > f2s && f3e > f3s && f4e > f4s && f5e > f5s): bool
  in
    if ~well_formed then add_bad(tab, 1, line, p, e - p)
    else let
      val dup = lookup_loop(pool, tab, 0, f0s, f0e - f0s, f1s, f1e - f1s, f2s, f2e - f2s, f3s, f3e - f3s)
    in
      if dup >= 0 then add_bad(tab, 2, line, dup, 0)
      else let
        val v = !g_verdicts
      in
        if v < 0 then add_bad(tab, 1, line, p, e - p)
        else if v >= 256 then add_bad(tab, 1, line, p, e - p)
        else let
          val () = v_set(tab, v, 0, f0s)
          val () = v_set(tab, v, 1, f0e - f0s)
          val () = v_set(tab, v, 2, f1s)
          val () = v_set(tab, v, 3, f1e - f1s)
          val () = v_set(tab, v, 4, f2s)
          val () = v_set(tab, v, 5, f2e - f2s)
          val () = v_set(tab, v, 6, f3s)
          val () = v_set(tab, v, 7, f3e - f3s)
          val () = v_set(tab, v, 8, f4s)
          val () = v_set(tab, v, 9, f4e - f4s)
          val () = v_set(tab, v, 10, 0)
          val () = !g_verdicts := v + 1
        in (if f4s >= 0 then (if f4s <= 1048576 then items_loop(pool, tab, line, f4s, f4e) else ()) else ()) end
      end
    end
  end
end

fun lines_loop {l,lt:agz}{p:nat | p <= 1048576} .<1048576 - p>.
  (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), vn: Int, p: int p, line: Int): void =
  if p >= vn then ()
  else if p >= 1048576 then ()
  else let
    val e = line_end(pool, 1048576, p)
    val () = judge_line(pool, tab, line, p, (if e > vn then vn else e))
  in
    if e >= 1048576 then () else lines_loop(pool, tab, vn, e + 1, line + 1)
  end

(* The verdicts of pool[0, vn): the entries and the bad verdicts, with the reject directory set *)
#pub fn read_verdicts {l,lt:agz} (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), vn: Int): void

implement read_verdicts (pool, tab, vn) =
  lines_loop(pool, tab, vn, 0, 1)
