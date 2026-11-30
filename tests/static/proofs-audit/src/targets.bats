#target native

#include "share/atspre_staload.hats"

#use array as A

staload "source_text.sats"
staload "store.sats"
staload "paths.sats"
staload "scan.sats"
staload "audit.sats"
staload "files.sats"
staload "archive.sats"

(* What is audited and in what order (quire#1208, keyword: proofs audit; `sources`, `locked` and the final sort of
   the python audit this replaced (quire#1208)): a target is a directory (its `.bats` files), an archive (its `src/*.bats`) or a
   file; a lock names the packages, each found in the repository by the four paths the python tried; the sources are
   put in the order of their labels. *)

val g_name_at = ref<Int>(0)
val g_name_len = ref<Int>(0)
val g_version_at = ref<Int>(0)
val g_version_len = ref<Int>(0)
val g_repo_at = ref<Int>(0)
val g_repo_len = ref<Int>(0)
val g_first_len = ref<Int>(0)
val g_last_at = ref<Int>(0)
val g_last_len = ref<Int>(0)

fn ix512 (x: Int): [e:nat | e < 512] int e = if x < 0 then 0 else if x > 511 then 511 else x

(* A source that is not audited, said, and counted as a failure *)
fn refuse {l:agz}{sl:nat} (pool: !$A.arr(byte, l, 1048576), at: Int, len: Int, why: string sl): void = let
  val () = print! ("# cannot audit ")
  val () = print_span(pool, 1048576, at, at + len)
  val () = println! (": ", why)
in note_trouble() end

#pub fn add_target {l,lt,lc,la:agz} (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), chunk: !$A.arr(byte, lc, 65536),
  arc: !$A.arr(byte, la, 1048576), at: Int, len: Int): void

implement add_target (pool, tab, chunk, arc, at, len) =
  if walk_directory(pool, tab, at, len) then ()
  else let
    val n = read_range(pool, at, len, chunk, arc)
  in
    if n = ~3 then ()
    else if n = ~2 then refuse(pool, at, len, "larger than 1048576 bytes, it is not read")
    else if n < 0 then refuse(pool, at, len, "it cannot be read")
    else if n > 1048576 then refuse(pool, at, len, "it cannot be read")
    else let
      val added = add_archive(pool, tab, arc, n, at, len)
    in if added < 0 then add_plain_source(pool, tab, at, len) else () end
  end

(* ------------------------------------------------------------
   The lock
   ------------------------------------------------------------ *)

fun nonspace_end {l:agz}{p:nat | p <= 1048576} .<1048576 - p>.
  (buf: !$A.arr(byte, l, 1048576), p: int p, e: Int): Int =
  if p >= 1048576 then p
  else if p >= e then p
  else if is_space(byte_in(buf, 1048576, p)) then p
  else nonspace_end(buf, p + 1, e)

(* The candidates of a lock entry (the globals), each in a new path array: the repository, then the parts the python tried *)
fn candidate_start {l:agz} (pool: !$A.arr(byte, l, 1048576)): [lp:agz][o:nat | o <= 8191] @($A.arr(byte, lp, 8192), int o) = let
  val path = new_path()
  val o1 = path_put_pool(path, 0, pool, !g_repo_at, !g_repo_len)
  val o2 = path_put_text(path, o1, "/")
in @(path, o2) end

fn candidate_end {lp,lb:agz}{o:nat | o < 8192} (path: !$A.arr(byte, lp, 8192), o: int o, buf: !$A.arr(byte, lb, 1048576)): [q:nat | q <= 8191] int q = let
  val o1 = path_put_text(path, o, "_")
  val o2 = path_put_pool(path, o1, buf, !g_version_at, !g_version_len)
in path_put_text(path, o2, ".bats") end

(* <repository>/<flat>_<version>.bats *)
fn candidate_1 {l,lb:agz} (pool: !$A.arr(byte, l, 1048576), buf: !$A.arr(byte, lb, 1048576)): [lp:agz][o:nat | o <= 8191] @($A.arr(byte, lp, 8192), int o) = let
  val @(path, o) = candidate_start(pool)
  val o1 = path_put_flat(path, o, buf, !g_name_at, !g_name_len)
  val o2 = candidate_end(path, o1, buf)
in @(path, o2) end

(* <repository>/<last>/<last>_<version>.bats *)
fn candidate_2 {l,lb:agz} (pool: !$A.arr(byte, l, 1048576), buf: !$A.arr(byte, lb, 1048576)): [lp:agz][o:nat | o <= 8191] @($A.arr(byte, lp, 8192), int o) = let
  val @(path, o) = candidate_start(pool)
  val o1 = path_put_pool(path, o, buf, !g_last_at, !g_last_len)
  val o2 = path_put_text(path, o1, "/")
  val o3 = path_put_pool(path, o2, buf, !g_last_at, !g_last_len)
  val o4 = candidate_end(path, o3, buf)
in @(path, o4) end

(* <repository>/<first>/<last>/<flat>_<version>.bats *)
fn candidate_3 {l,lb:agz} (pool: !$A.arr(byte, l, 1048576), buf: !$A.arr(byte, lb, 1048576)): [lp:agz][o:nat | o <= 8191] @($A.arr(byte, lp, 8192), int o) = let
  val @(path, o) = candidate_start(pool)
  val o1 = path_put_pool(path, o, buf, !g_name_at, !g_first_len)
  val o2 = path_put_text(path, o1, "/")
  val o3 = path_put_pool(path, o2, buf, !g_last_at, !g_last_len)
  val o4 = path_put_text(path, o3, "/")
  val o5 = path_put_flat(path, o4, buf, !g_name_at, !g_name_len)
  val o6 = candidate_end(path, o5, buf)
in @(path, o6) end

(* <repository>/<last>/<flat>_<version>.bats *)
fn candidate_4 {l,lb:agz} (pool: !$A.arr(byte, l, 1048576), buf: !$A.arr(byte, lb, 1048576)): [lp:agz][o:nat | o <= 8191] @($A.arr(byte, lp, 8192), int o) = let
  val @(path, o) = candidate_start(pool)
  val o1 = path_put_pool(path, o, buf, !g_last_at, !g_last_len)
  val o2 = path_put_text(path, o1, "/")
  val o3 = path_put_flat(path, o2, buf, !g_name_at, !g_name_len)
  val o4 = candidate_end(path, o3, buf)
in @(path, o4) end

fn candidate {l,lb:agz} (pool: !$A.arr(byte, l, 1048576), buf: !$A.arr(byte, lb, 1048576), which: Int): [lp:agz][o:nat | o <= 8191] @($A.arr(byte, lp, 8192), int o) =
  if which = 1 then candidate_1(pool, buf)
  else if which = 2 then candidate_2(pool, buf)
  else if which = 3 then candidate_3(pool, buf)
  else candidate_4(pool, buf)

(* The first candidate that is a file is audited as a target: true when there was one *)
fn try_candidate {l,lt,lc,la,lb:agz} (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), chunk: !$A.arr(byte, lc, 65536),
  arc: !$A.arr(byte, la, 1048576), buf: !$A.arr(byte, lb, 1048576), which: Int): bool = let
  val @(path, o) = candidate(pool, buf, which)
in
  if o >= 8191 then let
    val () = $A.free<byte>(path)
  in false end
  else let
    val top = pool_top()
    val at = pool_path(pool, path, o)
    val () = $A.free<byte>(path)
  in
    if at < 0 then false
    else if exists_range(pool, at, o) then let
      val () = add_target(pool, tab, chunk, arc, at, o)
    in true end
    else let
      val () = pool_rewind(top)
    in false end
  end
end

fn locate {l,lt,lc,la,lb:agz} (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), chunk: !$A.arr(byte, lc, 65536),
  arc: !$A.arr(byte, la, 1048576), buf: !$A.arr(byte, lb, 1048576)): void =
  if try_candidate(pool, tab, chunk, arc, buf, 1) then ()
  else if try_candidate(pool, tab, chunk, arc, buf, 2) then ()
  else if try_candidate(pool, tab, chunk, arc, buf, 3) then ()
  else if try_candidate(pool, tab, chunk, arc, buf, 4) then ()
  else let
    val () = print! ("# not in the repository: ")
    val () = print_span(buf, 1048576, !g_name_at, !g_name_at + !g_name_len)
    val () = print! (" ")
    val () = print_span(buf, 1048576, !g_version_at, !g_version_at + !g_version_len)
  in println! () end

fun lock_lines {l,lt,lc,la,lb:agz}{n:nat | n <= 1048576}{p:nat | p <= n} .<n - p>.
  (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), chunk: !$A.arr(byte, lc, 65536), arc: !$A.arr(byte, la, 1048576),
   buf: !$A.arr(byte, lb, 1048576), n: int n, p: int p): void =
  if p >= n then ()
  else let
    val e = line_end(buf, n, p)
    val s1 = first_non_space(buf, n, p, e)
    val e1 = nonspace_end(buf, clamp_to(n, s1), e)
    val s2 = first_non_space(buf, n, clamp_to(n, e1), e)
    val e2 = nonspace_end(buf, clamp_to(n, s2), e)
    val () = (if e1 > s1 && e2 > s2 then let
        val () = !g_name_at := s1
        val () = !g_name_len := e1 - s1
        val () = !g_version_at := s2
        val () = !g_version_len := e2 - s2
        val fs = find_byte(buf, n, clamp_to(n, s1), e1, 47)
        val ls = last_slash_in(buf, s1, e1 - s1)
        val () = !g_first_len := (if fs >= 0 then fs - s1 else e1 - s1)
        val () = !g_last_at := (if ls >= 0 then ls + 1 else s1)
        val () = !g_last_len := e1 - !g_last_at
      in locate(pool, tab, chunk, arc, buf) end
      else ())
  in
    if e >= n then () else lock_lines(pool, tab, chunk, arc, buf, n, e + 1)
  end

fun strip_slashes {l:agz}{i:nat} .<i>. (pool: !$A.arr(byte, l, 1048576), at: Int, len: Int, i: int i): Int =
  if i <= 0 then 0
  else if len <= 1 then len
  else if byte_in(pool, 1048576, at + len - 1) = 47 then strip_slashes(pool, at, len - 1, i - 1)
  else len

(* The packages the lock at pool[lock_at, lock_at + lock_len) names, found in the repository pool[repo_at, repo_at + repo_len), audited
   as targets; buf holds the lock *)
#pub fn add_lock {l,lt,lc,la,lb:agz} (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), chunk: !$A.arr(byte, lc, 65536),
  arc: !$A.arr(byte, la, 1048576), buf: !$A.arr(byte, lb, 1048576), lock_at: Int, lock_len: Int, repo_at: Int, repo_len: Int): void

implement add_lock (pool, tab, chunk, arc, buf, lock_at, lock_len, repo_at, repo_len) = let
  val n = read_range(pool, lock_at, lock_len, chunk, buf)
in
  if n = ~2 then refuse(pool, lock_at, lock_len, "larger than 1048576 bytes, it is not read")
  else if n < 0 then refuse(pool, lock_at, lock_len, "it cannot be read")
  else if n > 1048576 then refuse(pool, lock_at, lock_len, "it cannot be read")
  else let
    val () = !g_repo_at := repo_at
    val () = !g_repo_len := strip_slashes(pool, repo_at, repo_len, 8192)
  in lock_lines(pool, tab, chunk, arc, buf, n, 0) end
end

(* ------------------------------------------------------------
   Reading a source, and the order of the sources
   ------------------------------------------------------------ *)

#pub fn load_source {l,lt,lc,la,lx:agz} (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), idx: Int, chunk: !$A.arr(byte, lc, 65536),
  arc: !$A.arr(byte, la, 1048576), text: !$A.arr(byte, lx, 1048576)): Int

implement load_source (pool, tab, idx, chunk, arc, text) = let
  val i = ix512(idx)
in
  if x_get(tab, i, 3) = 0 then read_range(pool, s_get(tab, i, 2), s_get(tab, i, 3), chunk, text)
  else let
    val n = read_range(pool, s_get(tab, i, 2), s_get(tab, i, 3), chunk, arc)
  in
    if n < 0 then n
    else if n > 1048576 then ~1
    else read_member(arc, n, text, x_get(tab, i, 0), x_get(tab, i, 1), x_get(tab, i, 2))
  end
end

fn compare_labels {l,lt:agz} (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), i: Int, j: Int): Int =
  order_range(pool, 1048576, s_get(tab, ix512(i), 0), s_get(tab, ix512(i), 1), s_get(tab, ix512(j), 0), s_get(tab, ix512(j), 1))

fun shift_sources {l,lt:agz}{j:int | j >= ~1} .<j + 1>.
  (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), x: Int, j: int j): void =
  if j < 0 then o_set(tab, 0, x)
  else if j >= 511 then ()
  else if compare_labels(pool, tab, o_get(tab, ix512(j)), x) > 0 then let
    val () = o_set(tab, ix512(j + 1), o_get(tab, ix512(j)))
  in shift_sources(pool, tab, x, j - 1) end
  else o_set(tab, ix512(j + 1), x)

fun insert_sources {l,lt:agz}{i:nat | i <= 512} .<512 - i>.
  (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), count: Int, i: int i): void =
  if i >= 512 then ()
  else if i >= count then ()
  else let
    val () = shift_sources(pool, tab, o_get(tab, ix512(i)), i - 1)
  in insert_sources(pool, tab, count, i + 1) end

fun fill_sources {lt:agz}{i:nat | i <= 512} .<512 - i>. (tab: !$A.arr(Int, lt, 16384), count: Int, i: int i): void =
  if i >= 512 then ()
  else if i >= count then ()
  else let
    val () = o_set(tab, ix512(i), i)
  in fill_sources(tab, count, i + 1) end

(* The order table holds the indexes of the sources, by label (the python's sort of the rows by label) *)
#pub fn order_sources {l,lt:agz} (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384)): void

implement order_sources (pool, tab) = let
  val () = fill_sources(tab, source_count(), 0)
in insert_sources(pool, tab, source_count(), 1) end

#pub fn source_at {lt:agz} (tab: !$A.arr(Int, lt, 16384), position: Int): Int

implement source_at (tab, position) = o_get(tab, ix512(position))

#pub fn label_at {lt:agz} (tab: !$A.arr(Int, lt, 16384), idx: Int): Int

implement label_at (tab, idx) = s_get(tab, ix512(idx), 0)

#pub fn label_len {lt:agz} (tab: !$A.arr(Int, lt, 16384), idx: Int): Int

implement label_len (tab, idx) = s_get(tab, ix512(idx), 1)
