(* io: files, directories and arguments, as texts (keyword: solver fixtures) *)

#include "share/atspre_staload.hats"

#use array as A
#use env as E
#use file as F
#use result as R

staload "text.sats"

fun path_fill {l:agz}{n:pos}{k:nat | k < n}{i:nat | i <= k} .<k - i>.
  (arr: !$A.arr(byte, l, n), s: Int, k: int k, i: int i): void =
  if i >= k then $A.set<byte>(arr, k, int2byte0(0))
  else let
    val () = $A.set<byte>(arr, i, int2byte0(at(s, i)))
  in path_fill(arr, s, k, i + 1) end

fun copy_bytes {l:agz}{n:pos}{from:nat}{m:nat | from + m <= n}{i:nat | i <= m} .<m - i>.
  (buf: !$A.arr(byte, l, n), from: int from, m: int m, i: int i, dst: Int): void =
  if i >= m then ()
  else let
    val () = pset(dst + i, byte2int0($A.get<byte>(buf, from + i)))
  in copy_bytes(buf, from, m, i + 1, dst) end

fun read_go {f:nat}{l:agz} .<f>. (fuel: int f, fd: !$F.fd, chunk: !$A.arr(byte, l, 65536), q: Int): Int =
  if fuel <= 0 then q
  else
    (case+ $F.file_read(fd, chunk, 65536) of
    | ~$R.err(_) => q
    | ~$R.ok(k) =>
      if k <= 0 then q
      else let
        val () = copy_bytes(chunk, 0, k, 0, q)
      in read_go(fuel - 1, fd, chunk, q + k) end)

(* The text of the file at the path, or -1 *)
#pub fn io_read (path: Int): Int

implement io_read (path) = let
  val n = s_len(path)
in
  if n >= 4000 then let val () = fatal("a path is over 3999 bytes") in 0 - 1 end
  else let
    val arr = $A.alloc<byte>(n + 1)
    val () = path_fill(arr, path, n, 0)
    val @(fz, bv) = $A.freeze<byte>(arr)
    val opened = $F.file_open(bv, n + 1, $F.ReadOnly(), $F.OpenExisting(), 0)
    val () = $A.drop<byte>(fz, bv)
    val () = $A.free<byte>($A.thaw<byte>(fz))
  in
    case+ opened of
    | ~$R.err(_) => 0 - 1
    | ~$R.ok(fd) => let
        val chunk = $A.alloc<byte>(65536)
        val start = pool_top()
        val q = read_go(4096, fd, chunk, start)
        val () = $A.free<byte>(chunk)
        val () = $R.discard<int><$F.io_error>($F.file_close(fd))
        val () = pool_trim(q)
      in s_new(start, q - start) end
  end
end

fun fill_chunk {k:pos}{l:agz}{i:nat | i <= k} .<k - i>.
  (chunk: !$A.arr(byte, l, k), k: int k, text: Int, base: Int, i: int i): void =
  if i >= k then ()
  else let
    val () = $A.set<byte>(chunk, i, int2byte0(at(text, base + i)))
  in fill_chunk(chunk, k, text, base, i + 1) end

fn write_piece {k:pos | k <= 65536} (fd: !$F.fd, text: Int, base: Int, k: int k): bool = let
  val chunk = $A.alloc<byte>(k)
  val () = fill_chunk(chunk, k, text, base, 0)
  val @(fz, bv) = $A.freeze<byte>(chunk)
  val wrote = $F.file_write(fd, bv, k)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  case+ wrote of
  | ~$R.ok(_) => true
  | ~$R.err(_) => false
end

fun write_from {t:nat}{p:nat | p <= t} .<t - p>.
  (fd: !$F.fd, text: Int, t: int t, p: int p): bool =
  if p >= t then true
  else if t - p > 65536 then
    (if write_piece(fd, text, p, 65536) then write_from(fd, text, t, p + 65536) else false)
  else write_piece(fd, text, p, t - p)

(* Writes the text to the file at the path, made or emptied; whether it was written whole *)
#pub fn io_write (path: Int, text: Int): bool

implement io_write (path, text) = let
  val n = s_len(path)
  val total = s_len(text)
in
  if n >= 4000 then let val () = fatal("a path is over 3999 bytes") in false end
  else let
    val arr = $A.alloc<byte>(n + 1)
    val () = path_fill(arr, path, n, 0)
    val @(fz, bv) = $A.freeze<byte>(arr)
    val opened = $F.file_open(bv, n + 1, $F.WriteOnly(), $F.CreateOrTruncate(), 420)
    val () = $A.drop<byte>(fz, bv)
    val () = $A.free<byte>($A.thaw<byte>(fz))
  in
    case+ opened of
    | ~$R.err(_) => false
    | ~$R.ok(fd) => let
        val ok = write_from(fd, text, total, 0)
        val () = $R.discard<int><$F.io_error>($F.file_close(fd))
      in ok end
  end
end

fun names_from {n:nat}{i:nat | i <= n} .<n - i>.
  (es: !$F.entries(n), n: int n, i: int i, acc: Int): Int =
  if i >= n then acc
  else let
    val buf = $A.alloc<byte>(1024)
    val k = $F.entries_name(es, i, buf, 1024)
    val start = pool_top()
    val () = copy_bytes(buf, 0, k, 0, start)
    val () = $A.free<byte>(buf)
    val () = pool_trim(start + k)
    val name = s_new(start, k)
  in names_from(es, n, i + 1, l_cons(name, acc)) end

fun keep_names {f:nat} .<f>. (fuel: int f, rest: Int, out: Int): Int =
  if fuel <= 0 then out
  else if rest < 0 then out
  else if s_eq_lit(l_head(rest), ".") then keep_names(fuel - 1, l_tail(rest), out)
  else if s_eq_lit(l_head(rest), "..") then keep_names(fuel - 1, l_tail(rest), out)
  else keep_names(fuel - 1, l_tail(rest), l_cons(l_head(rest), out))

(* The names in the directory at the path, but . and .., sorted by name; empty when it cannot be read *)
#pub fn io_list (path: Int): Int

implement io_list (path) = let
  val n = s_len(path)
in
  if n >= 4000 then 0 - 1
  else let
    val arr = $A.alloc<byte>(n + 1)
    val () = path_fill(arr, path, n, 0)
    val @(fz, bv) = $A.freeze<byte>(arr)
    val read = $F.dir_read(bv, n + 1)
    val () = $A.drop<byte>(fz, bv)
    val () = $A.free<byte>($A.thaw<byte>(fz))
  in
    case+ read of
    | ~$R.err(_) => 0 - 1
    | ~$R.ok(es) => let
        val c = $F.entries_count(es)
        val all = names_from(es, c, 0, 0 - 1)
        val () = $F.entries_free(es)
        val kept = keep_names(262144, all, 0 - 1)
      in kept end
  end
end

fun nul_at {l:agz}{p:nat | p <= 4096} .<4096 - p>.
  (buf: !$A.arr(byte, l, 4096), p: int p, k: int): [r:nat | p <= r; r <= 4096] int r =
  if p >= 4096 then p
  else if p >= k then p
  else if byte2int0($A.get<byte>(buf, p)) = 0 then p
  else nul_at(buf, p + 1, k)

fun args_from {l:agz}{p:nat | p <= 4096} .<4096 - p>.
  (buf: !$A.arr(byte, l, 4096), k: int, p: int p, acc: Int): Int =
  if p >= 4096 then acc
  else if p >= k then acc
  else let
    val e = nul_at(buf, p, k)
    val start = pool_top()
    val () = copy_bytes(buf, p, e - p, 0, start)
    val () = pool_trim(start + (e - p))
    val acc2 = l_cons(s_new(start, e - p), acc)
  in
    if e >= 4096 then acc2 else args_from(buf, k, e + 1, acc2)
  end

fn args_of {l:agz} (buf: !$A.arr(byte, l, 4096)): Int =
  (case+ $E.args_read(buf, 4096) of
  | ~$R.none() => 0 - 1
  | ~$R.some(k) => let
      val first = nul_at(buf, 0, k)
    in
      if first >= 4095 then 0 - 1 else l_rev(args_from(buf, k, first + 1, 0 - 1))
    end)

(* The arguments after the program's name, as a list of texts *)
#pub fn io_args (): Int

implement io_args () = let
  val buf = $A.alloc<byte>(4096)
  val out = args_of(buf)
  val () = $A.free<byte>(buf)
in out end
