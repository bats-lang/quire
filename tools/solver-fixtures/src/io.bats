(* io: files, directories and arguments, as texts (keyword: solver fixtures) *)

#include "share/atspre_staload.hats"

#use array as A
#use env as E
#use file as F
#use result as R

staload "text.sats"

fun path_fill {l:agz}{n:pos}{k:nat | k < n}{i:nat | i <= k} .<k - i>.
  (arr: !$A.arr(byte, l, n), path: Int, len: int k, i: int i): void =
  if i >= len then $A.set<byte>(arr, len, int2byte0(0))
  else let
    val () = $A.set<byte>(arr, i, int2byte0(at(path, i)))
  in path_fill(arr, path, len, i + 1) end

fun copy_bytes {l:agz}{n:pos}{from:nat}{m:nat | from + m <= n}{i:nat | i <= m} .<m - i>.
  (buf: !$A.arr(byte, l, n), from: int from, count: int m, i: int i, dst: Int): void =
  if i >= count then ()
  else let
    val () = pset(dst + i, byte2int0($A.get<byte>(buf, from + i)))
  in copy_bytes(buf, from, count, i + 1, dst) end

fun read_go {f:nat}{l:agz} .<f>. (fuel: int f, fd: !$F.fd, chunk: !$A.arr(byte, l, 65536), cursor: Int): Int =
  if fuel <= 0 then cursor
  else
    (case+ $F.file_read(fd, chunk, 65536) of
    | ~$R.err(_) => cursor
    | ~$R.ok(count) =>
      if count <= 0 then cursor
      else let
        val () = copy_bytes(chunk, 0, count, 0, cursor)
      in read_go(fuel - 1, fd, chunk, cursor + count) end)

(* The text of the file at the path, or -1 *)
#pub fn io_read (path: Int): Int

implement io_read (path) = let
  val len = s_len(path)
in
  if len >= 4000 then let val () = fatal("a path is over 3999 bytes") in 0 - 1 end
  else let
    val arr = $A.alloc<byte>(len + 1)
    val () = path_fill(arr, path, len, 0)
    val @(fz, bv) = $A.freeze<byte>(arr)
    val opened = $F.file_open(bv, len + 1, $F.ReadOnly(), $F.OpenExisting(), 0)
    val () = $A.drop<byte>(fz, bv)
    val () = $A.free<byte>($A.thaw<byte>(fz))
  in
    case+ opened of
    | ~$R.err(_) => 0 - 1
    | ~$R.ok(fd) => let
        val chunk = $A.alloc<byte>(65536)
        val start = pool_top()
        val cursor = read_go(4096, fd, chunk, start)
        val () = $A.free<byte>(chunk)
        val () = $R.discard<int><$F.io_error>($F.file_close(fd))
        val () = pool_trim(cursor)
      in s_new(start, cursor - start) end
  end
end

fun fill_chunk {k:pos}{l:agz}{i:nat | i <= k} .<k - i>.
  (chunk: !$A.arr(byte, l, k), size: int k, text: Int, base: Int, i: int i): void =
  if i >= size then ()
  else let
    val () = $A.set<byte>(chunk, i, int2byte0(at(text, base + i)))
  in fill_chunk(chunk, size, text, base, i + 1) end

fn write_piece {k:pos | k <= 65536} (fd: !$F.fd, text: Int, base: Int, size: int k): bool = let
  val chunk = $A.alloc<byte>(size)
  val () = fill_chunk(chunk, size, text, base, 0)
  val @(fz, bv) = $A.freeze<byte>(chunk)
  val wrote = $F.file_write(fd, bv, size)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  case+ wrote of
  | ~$R.ok(_) => true
  | ~$R.err(_) => false
end

fun write_from {t:nat}{p:nat | p <= t} .<t - p>.
  (fd: !$F.fd, text: Int, total: int t, pos: int p): bool =
  if pos >= total then true
  else if total - pos > 65536 then
    (if write_piece(fd, text, pos, 65536) then write_from(fd, text, total, pos + 65536) else false)
  else write_piece(fd, text, pos, total - pos)

(* Writes the text to the file at the path, made or emptied; whether it was written whole *)
#pub fn io_write (path: Int, text: Int): bool

implement io_write (path, text) = let
  val len = s_len(path)
  val total = s_len(text)
in
  if len >= 4000 then let val () = fatal("a path is over 3999 bytes") in false end
  else let
    val arr = $A.alloc<byte>(len + 1)
    val () = path_fill(arr, path, len, 0)
    val @(fz, bv) = $A.freeze<byte>(arr)
    val opened = $F.file_open(bv, len + 1, $F.WriteOnly(), $F.CreateOrTruncate(), 420)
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
  (es: !$F.entries(n), count: int n, i: int i, acc: Int): Int =
  if i >= count then acc
  else let
    val buf = $A.alloc<byte>(1024)
    val len = $F.entries_name(es, i, buf, 1024)
    val start = pool_top()
    val () = copy_bytes(buf, 0, len, 0, start)
    val () = $A.free<byte>(buf)
    val () = pool_trim(start + len)
    val name = s_new(start, len)
  in names_from(es, count, i + 1, l_cons(name, acc)) end

fun keep_names {f:nat} .<f>. (fuel: int f, rest: Int, out: Int): Int =
  if fuel <= 0 then out
  else if rest < 0 then out
  else if s_eq_lit(l_head(rest), ".") then keep_names(fuel - 1, l_tail(rest), out)
  else if s_eq_lit(l_head(rest), "..") then keep_names(fuel - 1, l_tail(rest), out)
  else keep_names(fuel - 1, l_tail(rest), l_cons(l_head(rest), out))

(* The names in the directory at the path, but . and .., sorted by name; empty when it cannot be read *)
#pub fn io_list (path: Int): Int

implement io_list (path) = let
  val len = s_len(path)
in
  if len >= 4000 then 0 - 1
  else let
    val arr = $A.alloc<byte>(len + 1)
    val () = path_fill(arr, path, len, 0)
    val @(fz, bv) = $A.freeze<byte>(arr)
    val read = $F.dir_read(bv, len + 1)
    val () = $A.drop<byte>(fz, bv)
    val () = $A.free<byte>($A.thaw<byte>(fz))
  in
    case+ read of
    | ~$R.err(_) => 0 - 1
    | ~$R.ok(es) => let
        val count = $F.entries_count(es)
        val all = names_from(es, count, 0, 0 - 1)
        val () = $F.entries_free(es)
        val kept = keep_names(262144, all, 0 - 1)
      in kept end
  end
end

fun nul_at {l:agz}{p:nat | p <= 4096} .<4096 - p>.
  (buf: !$A.arr(byte, l, 4096), pos: int p, limit: int): [r:nat | p <= r; r <= 4096] int r =
  if pos >= 4096 then pos
  else if pos >= limit then pos
  else if byte2int0($A.get<byte>(buf, pos)) = 0 then pos
  else nul_at(buf, pos + 1, limit)

fun args_from {l:agz}{p:nat | p <= 4096} .<4096 - p>.
  (buf: !$A.arr(byte, l, 4096), limit: int, pos: int p, acc: Int): Int =
  if pos >= 4096 then acc
  else if pos >= limit then acc
  else let
    val stop = nul_at(buf, pos, limit)
    val start = pool_top()
    val () = copy_bytes(buf, pos, stop - pos, 0, start)
    val () = pool_trim(start + (stop - pos))
    val acc2 = l_cons(s_new(start, stop - pos), acc)
  in
    if stop >= 4096 then acc2 else args_from(buf, limit, stop + 1, acc2)
  end

fn args_of {l:agz} (buf: !$A.arr(byte, l, 4096)): Int =
  (case+ $E.args_read(buf, 4096) of
  | ~$R.none() => 0 - 1
  | ~$R.some(limit) => let
      val first = nul_at(buf, 0, limit)
    in
      if first >= 4095 then 0 - 1 else l_rev(args_from(buf, limit, first + 1, 0 - 1))
    end)

(* The arguments after the program's name, as a list of texts *)
#pub fn io_args (): Int

implement io_args () = let
  val buf = $A.alloc<byte>(4096)
  val out = args_of(buf)
  val () = $A.free<byte>(buf)
in out end
