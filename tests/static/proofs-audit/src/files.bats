#target native

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use file as F
#use result as R

staload "source_text.sats"
staload "store.sats"
staload "paths.sats"
staload "scan.sats"
staload "audit.sats"

(* The files of the audit (quire#1208, keyword: proofs audit; `sources` and `locked` of the python audit this replaced (quire#1208)): a
   source is read whole into an array of 1048576 bytes (a larger file is refused as its own case, never read cut), a
   directory is walked for its `.bats` files, and every source is a row of the sources table: label, path, scope and
   file as ranges of the pool. At most 512 sources are kept, and a path has at most 8191 bytes. *)

val g_sources = ref<Int>(0)
val g_quire_at = ref<Int>(0)
val g_quire_len = ref<Int>(0)

#pub fn source_count (): Int

implement source_count () = !g_sources

#pub fn sources_reset (): void

implement sources_reset () = !g_sources := 0

#pub fn quire_scope {l:agz} (pool: !$A.arr(byte, l, 1048576)): void

implement quire_scope (pool) = let
  val at = pool_text(pool, "quire")
  val () = !g_quire_at := at
in !g_quire_len := 5 end

fn ix512 (x: Int): [e:nat | e < 512] int e = if x < 0 then 0 else if x > 511 then 511 else x

(* ------------------------------------------------------------
   Reading a file whole
   ------------------------------------------------------------ *)

fun copy_chunk_loop {l,lc:agz}{total:nat}{k:nat | total + k <= 1048576; k <= 65536}{i:nat | i <= k} .<k - i>.
  (text: !$A.arr(byte, l, 1048576), chunk: !$A.arr(byte, lc, 65536), total: int total, k: int k, i: int i): void =
  if i >= k then ()
  else let
    val () = $A.set<byte>(text, total + i, $A.get<byte>(chunk, i))
  in copy_chunk_loop(text, chunk, total, k, i + 1) end

(* Each read continues after the last and a read of 0 bytes is the end; fuel is the reads the size allows, so a file
   that grows while it is read is an error, not a loop. -1 a failed read, -2 more than 1048576 bytes *)
fun read_loop {l,lc:agz}{total:nat | total <= 1048576}{fuel:nat} .<fuel>.
  (fd: !$F.fd, chunk: !$A.arr(byte, lc, 65536), text: !$A.arr(byte, l, 1048576), total: int total, fuel: int fuel): Int =
  if fuel <= 0 then ~1
  else case+ $F.file_read(fd, chunk, 65536) of
  | ~$R.err(_) => ~1
  | ~$R.ok(k) =>
    if k = 0 then total
    else if total + k > 1048576 then ~2
    else let
      val () = copy_chunk_loop(text, chunk, total, k, 0)
    in read_loop(fd, chunk, text, total + k, fuel - 1) end

fn read_sized {l,lc:agz} (fd: !$F.fd, chunk: !$A.arr(byte, lc, 65536), text: !$A.arr(byte, l, 1048576)): Int =
  case+ $F.fd_size(fd) of
  | ~$R.err(_) => ~1
  | ~$R.ok(z) => if z > 1048576 then ~2 else read_loop(fd, chunk, text, 0, z / 65536 + 2)

(* The file at the path (consumed) read into text: its length, -1 when it cannot be read, -2 when it is larger than
   the array, -3 when it is not there *)
fn read_path {l,lc,lp:agz} (path: $A.arr(byte, lp, 8192), chunk: !$A.arr(byte, lc, 65536), text: !$A.arr(byte, l, 1048576)): Int = let
  val @(fz, bv) = $A.freeze<byte>(path)
  val opened = $F.file_open(bv, 8192, $F.ReadOnly(), $F.OpenExisting(), 0)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  case+ opened of
  | ~$R.err(e) => (case+ e of
      | $F.NotFound() => ~3
      | _ => ~1)
  | ~$R.ok(fd) => let
      val r = read_sized(fd, chunk, text)
      val () = $R.discard<int><$F.io_error>($F.file_close(fd))
    in r end
end

(* The file whose path is pool[at, at + len) read into text: as read_path, and -1 for a path that does not fit *)
#pub fn read_range {l,lc,lt:agz} (pool: !$A.arr(byte, l, 1048576), at: Int, len: Int, chunk: !$A.arr(byte, lc, 65536), text: !$A.arr(byte, lt, 1048576)): Int

implement read_range (pool, at, len, chunk, text) = let
  val path = new_path()
  val o = path_put_pool(path, 0, pool, at, len)
in
  if o >= 8191 then let
    val () = $A.free<byte>(path)
  in ~1 end
  else read_path(path, chunk, text)
end

(* There is a file at the path pool[at, at + len) *)
#pub fn exists_range {l:agz} (pool: !$A.arr(byte, l, 1048576), at: Int, len: Int): bool

implement exists_range (pool, at, len) = let
  val path = new_path()
  val o = path_put_pool(path, 0, pool, at, len)
in
  if o >= 8191 then let
    val () = $A.free<byte>(path)
  in false end
  else let
    val @(fz, bv) = $A.freeze<byte>(path)
    val there = $F.file_exists(bv, 8192)
    val () = $A.drop<byte>(fz, bv)
    val () = $A.free<byte>($A.thaw<byte>(fz))
  in there end
end

(* ------------------------------------------------------------
   A plain source: its label is its path, its scope is quire and its file the path from its last `src/`
   ------------------------------------------------------------ *)

fun rfind_src {l:agz}{i:nat} .<i>. (pool: !$A.arr(byte, l, 1048576), at: Int, i: int i): Int =
  if i < at then ~1
  else if i <= 0 then (if text_at(pool, 1048576, 0, "src/") then 0 else ~1)
  else if text_at(pool, 1048576, i, "src/") then i
  else rfind_src(pool, at, i - 1)

#pub fn push_source {lt:agz} (tab: !$A.arr(Int, lt, 16384), label_at: Int, label_len: Int, path_at: Int, path_len: Int,
  scope_at: Int, scope_len: Int, file_at: Int, file_len: Int, data: Int, size: Int, method: Int, member: Int): void

implement push_source (tab, label_at, label_len, path_at, path_len, scope_at, scope_len, file_at, file_len, data, size, method, member) = let
  val idx = !g_sources
in
  if idx < 0 then ()
  else if idx >= 512 then note_trouble()
  else let
    val i = ix512(idx)
    val () = s_set(tab, i, 0, label_at)
    val () = s_set(tab, i, 1, label_len)
    val () = s_set(tab, i, 2, path_at)
    val () = s_set(tab, i, 3, path_len)
    val () = s_set(tab, i, 4, scope_at)
    val () = s_set(tab, i, 5, scope_len)
    val () = s_set(tab, i, 6, file_at)
    val () = s_set(tab, i, 7, file_len)
    val () = x_set(tab, i, 0, data)
    val () = x_set(tab, i, 1, size)
    val () = x_set(tab, i, 2, method)
    val () = x_set(tab, i, 3, member)
  in !g_sources := idx + 1 end
end

#pub fn add_plain_source {l,lt:agz} (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), at: Int, len: Int): void

implement add_plain_source (pool, tab, at, len) = let
  val pos = (if len < 4 then ~1 else rfind_src(pool, at, clamp_to(1048576, at + len - 4))): Int
  val file_at = (if pos >= 0 then pos else at): Int
in push_source(tab, at, len, at, len, !g_quire_at, !g_quire_len, file_at, at + len - file_at, 0, 0, 0, 0) end

(* ------------------------------------------------------------
   A directory: its `.bats` files at any depth, but nothing below a directory named build or .git
   ------------------------------------------------------------ *)

fun name_is_loop {ln:agz}{m:pos}{k:nat | k <= m}{sl:nat}{i:nat | i <= k} .<k - i>.
  (nb: !$A.arr(byte, ln, m), k: int k, s: string sl, i: int i): bool =
  if i >= k then true
  else if i >= g1u2i(string1_length(s)) then false
  else if byte2int0($A.get<byte>(nb, i)) = char2int0(string_get_at(s, i)) then name_is_loop(nb, k, s, i + 1)
  else false

fn name_is {ln:agz}{m:pos}{k:nat | k <= m}{sl:nat} (nb: !$A.arr(byte, ln, m), k: int k, s: string sl): bool =
  if k != g1u2i(string1_length(s)) then false else name_is_loop(nb, k, s, 0)

fn name_ends_bats {ln:agz}{m:pos | m >= 5}{k:nat | k <= m} (nb: !$A.arr(byte, ln, m), k: int k): bool =
  if k < 5 then false
  else byte2int0($A.get<byte>(nb, k - 5)) = 46 && byte2int0($A.get<byte>(nb, k - 4)) = 98
    && byte2int0($A.get<byte>(nb, k - 3)) = 97 && byte2int0($A.get<byte>(nb, k - 2)) = 116 && byte2int0($A.get<byte>(nb, k - 1)) = 115

fn skipped_name {ln:agz}{m:pos}{k:nat | k <= m} (nb: !$A.arr(byte, ln, m), k: int k): bool =
  name_is(nb, k, ".") || name_is(nb, k, "..") || name_is(nb, k, "build") || name_is(nb, k, ".git")

(* The directory at pool[at, at + len): true when it is one, and then its sources are added; d is the depth left *)
fun walk_dir {l,lt:agz}{d:nat} .<d, 1000002>.
  (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), at: Int, len: Int, d: int d): bool = let
  val path = new_path()
  val o = path_put_pool(path, 0, pool, at, len)
in
  if o >= 8191 then let
    val () = $A.free<byte>(path)
  in false end
  else let
    val @(fz, bv) = $A.freeze<byte>(path)
    val listed = $F.dir_read(bv, 8192)
    val () = $A.drop<byte>(fz, bv)
    val () = $A.free<byte>($A.thaw<byte>(fz))
  in
    case+ listed of
    | ~$R.err(_) => false
    | ~$R.ok(es) => let
        val () = entries_all(pool, tab, es, at, len, d)
      in true end
  end
end

and entries_all {l,lt:agz}{k:nat}{d:nat} .<d, 1000001>.
  (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), es: $F.entries(k), at: Int, len: Int, d: int d): void = let
  val n = $F.entries_count(es)
in
  if n <= 1000000 then let
    val nb = $A.alloc<byte>(1024)
    val () = entries_loop(pool, tab, es, n, 0, nb, at, len, d)
    val () = $A.free<byte>(nb)
  in $F.entries_free(es) end
  else let
    val () = note_trouble()
  in $F.entries_free(es) end
end

and child_entry {l,lt,ln:agz}{m:pos | m >= 5}{k:nat | k <= m}{d:nat} .<d, 0>.
  (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), nb: !$A.arr(byte, ln, m), k: int k, at: Int, len: Int, d: int d): void = let
  val top = pool_top()
  val child = new_path()
  val o1 = path_put_pool(child, 0, pool, at, len)
  val o2 = path_put_text(child, o1, "/")
  val o3 = path_put_name(child, o2, nb, k)
in
  if o3 >= 8191 then let
    val () = $A.free<byte>(child)
  in note_trouble() end
  else let
    val cat = pool_path(pool, child, o3)
    val () = $A.free<byte>(child)
  in
    if cat < 0 then note_trouble()
    else let
      val isdir = (if d >= 1 then walk_dir(pool, tab, cat, o3, d - 1) else false): bool
    in
      if isdir then ()
      else if name_ends_bats(nb, k) then add_plain_source(pool, tab, cat, o3)
      else pool_rewind(top)
    end
  end
end

and entries_loop {l,lt,ln:agz}{n:nat | n <= 1000000}{i:nat | i <= n}{d:nat} .<d, n - i>.
  (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), es: !$F.entries(n), n: int n, i: int i,
   nb: !$A.arr(byte, ln, 1024), at: Int, len: Int, d: int d): void =
  if i >= n then ()
  else let
    val k = $F.entries_name(es, i, nb, 1024)
    val () = (if skipped_name(nb, k) then () else child_entry(pool, tab, nb, k, at, len, d))
  in entries_loop(pool, tab, es, n, i + 1, nb, at, len, d) end

(* The directory at pool[at, at + len), if it is one, walked to 32 levels deep (one below that is not entered) *)
#pub fn walk_directory {l,lt:agz} (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), at: Int, len: Int): bool

implement walk_directory (pool, tab, at, len) = walk_dir(pool, tab, at, len, 32)
