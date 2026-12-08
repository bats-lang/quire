(* io: files, directories and arguments, as texts (keyword: solver fixtures) *)

#include "share/atspre_staload.hats"

#use array as A
#use env as E
#use file as F
#use result as R

staload "text.sats"

fun path_fill {l:agz}{n:pos}{len:nat | len < n}{i:nat | i <= len} .<len - i>.
  (arr: !$A.arr(byte, l, n), path: Int, len: int len, i: int i): void =
  if i >= len then $A.set<byte>(arr, len, int2byte0(0))
  else let
    val () = $A.set<byte>(arr, i, int2byte0(at(path, i)))
  in path_fill(arr, path, len, i + 1) end

fun copy_bytes {l:agz}{n:pos}{from:nat}{count:nat | from + count <= n}{i:nat | i <= count} .<count - i>.
  (buf: !$A.arr(byte, l, n), from: int from, count: int count, i: int i, dst: Int): void =
  if i >= count then ()
  else let
    val () = pool_set(dst + i, byte2int0($A.get<byte>(buf, from + i)))
  in copy_bytes(buf, from, count, i + 1, dst) end

fun read_go {fuel:nat}{l:agz} .<fuel>. (fuel: int fuel, descriptor: !$F.fd, chunk: !$A.arr(byte, l, 65536), cursor: Int): $R.result(Int, $F.io_error) =
  if fuel <= 0 then $R.ok(cursor)
  else
    (case+ $F.file_read(descriptor, chunk, 65536) of
    | ~$R.err(why) => $R.err(why)
    | ~$R.ok(count) =>
      if count <= 0 then $R.ok(cursor)
      else let
        val () = copy_bytes(chunk, 0, count, 0, cursor)
      in read_go(fuel - 1, descriptor, chunk, cursor + count) end)

(* The text of the file at the path; a path of 4000 bytes or more is the filesystem's InvalidFilename *)
#pub fn io_read (path: Int): $R.result(Int, $F.io_error)

implement io_read (path) = let
  val len = text_length(path)
in
  if len >= 4000 then $R.err($F.InvalidFilename())
  else let
    val arr = $A.alloc<byte>(len + 1)
    val () = path_fill(arr, path, len, 0)
    val @(frozen, borrowed) = $A.freeze<byte>(arr)
    val opened = $F.file_open(borrowed, len + 1, $F.ReadOnly(), $F.OpenExisting(), 0)
    val () = $A.drop<byte>(frozen, borrowed)
    val () = $A.free<byte>($A.thaw<byte>(frozen))
  in
    case+ opened of
    | ~$R.err(why) => $R.err(why)
    | ~$R.ok(descriptor) => let
        val chunk = $A.alloc<byte>(65536)
        val start = pool_top()
        val read = read_go(4096, descriptor, chunk, start)
        val () = $A.free<byte>(chunk)
        val () = $R.discard<int><$F.io_error>($F.file_close(descriptor))
      in
        (case+ read of
        | ~$R.err(why) => let val () = pool_trim(start) in $R.err(why) end
        | ~$R.ok(cursor) => let val () = pool_trim(cursor) in $R.ok(text_new(start, cursor - start)) end)
      end
  end
end

fun fill_chunk {size:pos}{l:agz}{i:nat | i <= size} .<size - i>.
  (chunk: !$A.arr(byte, l, size), size: int size, text: Int, base: Int, i: int i): void =
  if i >= size then ()
  else let
    val () = $A.set<byte>(chunk, i, int2byte0(at(text, base + i)))
  in fill_chunk(chunk, size, text, base, i + 1) end

fn write_piece {size:pos | size <= 65536} (descriptor: !$F.fd, text: Int, base: Int, size: int size): bool = let
  val chunk = $A.alloc<byte>(size)
  val () = fill_chunk(chunk, size, text, base, 0)
  val @(frozen, borrowed) = $A.freeze<byte>(chunk)
  val wrote = $F.file_write(descriptor, borrowed, size)
  val () = $A.drop<byte>(frozen, borrowed)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in
  case+ wrote of
  | ~$R.ok(_) => true
  | ~$R.err(_) => false
end

fun write_from {total:nat}{pos:nat | pos <= total} .<total - pos>.
  (descriptor: !$F.fd, text: Int, total: int total, pos: int pos): bool =
  if pos >= total then true
  else if total - pos > 65536 then
    (if write_piece(descriptor, text, pos, 65536) then write_from(descriptor, text, total, pos + 65536) else false)
  else write_piece(descriptor, text, pos, total - pos)

(* Writes the text to the file at the path, made or emptied; whether it was written whole *)
#pub fn io_write (path: Int, text: Int): bool

implement io_write (path, text) = let
  val len = text_length(path)
  val total = text_length(text)
in
  if len >= 4000 then let val () = fatal("a path is over 3999 bytes") in false end
  else let
    val arr = $A.alloc<byte>(len + 1)
    val () = path_fill(arr, path, len, 0)
    val @(frozen, borrowed) = $A.freeze<byte>(arr)
    val opened = $F.file_open(borrowed, len + 1, $F.WriteOnly(), $F.CreateOrTruncate(), 420)
    val () = $A.drop<byte>(frozen, borrowed)
    val () = $A.free<byte>($A.thaw<byte>(frozen))
  in
    case+ opened of
    | ~$R.err(_) => false
    | ~$R.ok(descriptor) => let
        val ok = write_from(descriptor, text, total, 0)
        val () = $R.discard<int><$F.io_error>($F.file_close(descriptor))
      in ok end
  end
end

fun names_from {count:nat}{i:nat | i <= count} .<count - i>.
  (entries: !$F.entries(count), count: int count, i: int i, found: ints): ints =
  if i >= count then found
  else let
    val buf = $A.alloc<byte>(1024)
    val len = $F.entries_name(entries, i, buf, 1024)
    val start = pool_top()
    val () = copy_bytes(buf, 0, len, 0, start)
    val () = $A.free<byte>(buf)
    val () = pool_trim(start + len)
    val name = text_new(start, len)
  in names_from(entries, count, i + 1, list_vt_cons(name, found)) end

fun keep_names {fuel:nat} .<fuel>. (fuel: int fuel, rest: ints, kept: ints): ints =
  if fuel <= 0 then let val () = list_vt_free<Int>(rest) in kept end
  else
    (case+ rest of
    | ~list_vt_nil() => kept
    | ~list_vt_cons(name, more) =>
      if text_eq_literal(name, ".") then keep_names(fuel - 1, more, kept)
      else if text_eq_literal(name, "..") then keep_names(fuel - 1, more, kept)
      else keep_names(fuel - 1, more, list_vt_cons(name, kept)))

(* The names in the directory at the path, but . and .., sorted by name *)
#pub fn io_list (path: Int): $R.result(ints, $F.io_error)

implement io_list (path) = let
  val len = text_length(path)
in
  if len >= 4000 then $R.err($F.InvalidFilename())
  else let
    val arr = $A.alloc<byte>(len + 1)
    val () = path_fill(arr, path, len, 0)
    val @(frozen, borrowed) = $A.freeze<byte>(arr)
    val read = $F.dir_read(borrowed, len + 1)
    val () = $A.drop<byte>(frozen, borrowed)
    val () = $A.free<byte>($A.thaw<byte>(frozen))
  in
    case+ read of
    | ~$R.err(why) => $R.err(why)
    | ~$R.ok(entries) => let
        val count = $F.entries_count(entries)
        val all = names_from(entries, count, 0, list_vt_nil())
        val () = $F.entries_free(entries)
      in $R.ok(keep_names(262144, all, list_vt_nil())) end
  end
end

fun nul_at {l:agz}{pos:nat | pos <= 4096} .<4096 - pos>.
  (buf: !$A.arr(byte, l, 4096), pos: int pos, limit: int): [stop:nat | pos <= stop; stop <= 4096] int stop =
  if pos >= 4096 then pos
  else if pos >= limit then pos
  else if byte2int0($A.get<byte>(buf, pos)) = 0 then pos
  else nul_at(buf, pos + 1, limit)

fun args_from {l:agz}{pos:nat | pos <= 4096} .<4096 - pos>.
  (buf: !$A.arr(byte, l, 4096), limit: int, pos: int pos, found: ints): ints =
  if pos >= 4096 then found
  else if pos >= limit then found
  else let
    val stop = nul_at(buf, pos, limit)
    val start = pool_top()
    val () = copy_bytes(buf, pos, stop - pos, 0, start)
    val () = pool_trim(start + (stop - pos))
    val grown = list_vt_cons(text_new(start, stop - pos), found)
  in
    if stop >= 4096 then grown else args_from(buf, limit, stop + 1, grown)
  end

fn args_of {l:agz} (buf: !$A.arr(byte, l, 4096)): ints =
  (case+ $E.args_read(buf, 4096) of
  | ~$R.none() => let val () = fatal("the arguments of the program cannot be read") in list_vt_nil() end
  | ~$R.some(limit) => let
      val first = nul_at(buf, 0, limit)
    in
      if first >= 4095 then list_vt_nil() else list_vt_reverse<Int>(args_from(buf, limit, first + 1, list_vt_nil()))
    end)

(* The arguments after the program's name, as a sequence of texts *)
#pub fn io_args (): ints

implement io_args () = let
  val buf = $A.alloc<byte>(4096)
  val out = args_of(buf)
  val () = $A.free<byte>(buf)
in out end
