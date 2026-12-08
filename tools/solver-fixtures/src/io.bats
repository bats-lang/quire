(* io: files, directories and arguments, as texts (keyword: solver fixtures) *)

#include "share/atspre_staload.hats"

#use array as A
#use env as E
#use file as F
#use result as R

staload "text.sats"

fun path_fill {l:agz}{n:pos}{len:nat | len < n}{i:nat | i <= len} .<len - i>.
  (byte_array: !$A.arr(byte, l, n), path: Int, len: int len, i: int i): void =
  if i >= len then $A.set<byte>(byte_array, len, int2byte0(0))
  else let
    val () = $A.set<byte>(byte_array, i, int2byte0(at(path, i)))
  in path_fill(byte_array, path, len, i + 1) end

fun copy_bytes {l:agz}{n:pos}{from:nat}{count:nat | from + count <= n}{i:nat | i <= count} .<count - i>.
  (buffer: !$A.arr(byte, l, n), from: int from, count: int count, i: int i, destination: Int): void =
  if i >= count then ()
  else let
    val () = pool_set(destination + i, byte2int0($A.get<byte>(buffer, from + i)))
  in copy_bytes(buffer, from, count, i + 1, destination) end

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
    val byte_array = $A.alloc<byte>(len + 1)
    val () = path_fill(byte_array, path, len, 0)
    val @(frozen, borrowed) = $A.freeze<byte>(byte_array)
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

fn write_piece {size:pos | size <= 65536} (descriptor: !$F.fd, text: Int, base: Int, size: int size): $R.result(Int, $F.io_error) = let
  val chunk = $A.alloc<byte>(size)
  val () = fill_chunk(chunk, size, text, base, 0)
  val @(frozen, borrowed) = $A.freeze<byte>(chunk)
  val wrote = $F.file_write(descriptor, borrowed, size)
  val () = $A.drop<byte>(frozen, borrowed)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in
  case+ wrote of
  | ~$R.ok(_) => $R.ok(size)
  | ~$R.err(why) => $R.err(why)
end

fun write_from {total:nat}{position:nat | position <= total} .<total - position>.
  (descriptor: !$F.fd, text: Int, total: int total, position: int position): $R.result(Int, $F.io_error) =
  if position >= total then $R.ok(total)
  else if total - position > 65536 then
    (case+ write_piece(descriptor, text, position, 65536) of
    | ~$R.err(why) => $R.err(why)
    | ~$R.ok(_) => write_from(descriptor, text, total, position + 65536))
  else
    (case+ write_piece(descriptor, text, position, total - position) of
    | ~$R.err(why) => $R.err(why)
    | ~$R.ok(_) => $R.ok(total))

(* Writes the text to the file at the path, made or emptied; the bytes written, or why the open, a write or the close failed *)
#pub fn io_write (path: Int, text: Int): $R.result(Int, $F.io_error)

implement io_write (path, text) = let
  val len = text_length(path)
  val total = text_length(text)
in
  if len >= 4000 then $R.err($F.InvalidFilename())
  else let
    val byte_array = $A.alloc<byte>(len + 1)
    val () = path_fill(byte_array, path, len, 0)
    val @(frozen, borrowed) = $A.freeze<byte>(byte_array)
    val opened = $F.file_open(borrowed, len + 1, $F.WriteOnly(), $F.CreateOrTruncate(), 420)
    val () = $A.drop<byte>(frozen, borrowed)
    val () = $A.free<byte>($A.thaw<byte>(frozen))
  in
    case+ opened of
    | ~$R.err(why) => $R.err(why)
    | ~$R.ok(descriptor) => let
        val written = write_from(descriptor, text, total, 0)
        val closed = $F.file_close(descriptor)
      in
        (case+ written of
        | ~$R.err(why) => let val () = $R.discard<int><$F.io_error>(closed) in $R.err(why) end
        | ~$R.ok(count) =>
          (case+ closed of
          | ~$R.err(why) => $R.err(why)
          | ~$R.ok(_) => $R.ok(count)))
      end
  end
end

(* Why an operation failed, in words *)
#pub fn io_reason (why: $F.io_error): Int

implement io_reason (why) = text_literal(g1ofg0($F.io_error_text(why)))

(* Whether the file was not there (and not unreadable) *)
#pub fn io_is_missing (why: $F.io_error): bool

implement io_is_missing (why) =
  (case+ why of
  | $F.NotFound() => true
  | $F.PermissionDenied() => false
  | $F.AlreadyExists() => false
  | $F.NotADirectory() => false
  | $F.IsADirectory() => false
  | $F.DirectoryNotEmpty() => false
  | $F.ReadOnlyFilesystem() => false
  | $F.FilesystemLoop() => false
  | $F.InvalidFilename() => false
  | $F.InvalidInput() => false
  | $F.FileTooLarge() => false
  | $F.StorageFull() => false
  | $F.TooManyOpenFiles() => false
  | $F.OutOfMemory() => false
  | $F.ResourceBusy() => false
  | $F.BrokenPipe() => false
  | $F.WouldBlock() => false
  | $F.BadDescriptor() => false
  | $F.DeviceError() => false
  | $F.Unsupported() => false
  | $F.CrossesDevices() => false
  | $F.Unrecognized() => false)

(* Says what failed, on which path and why, and fails *)
#pub fn io_say (what: Int, path: Int, why: $F.io_error): void

implement io_say (what, path, why) =
  fatal_text(text_concat6(what, text_literal(" ("), path, text_literal("): "), io_reason(why), text_literal("")))

fun names_from {count:nat}{i:nat | i <= count} .<count - i>.
  (entries: !$F.entries(count), count: int count, i: int i, found: ints): ints =
  if i >= count then found
  else let
    val buffer = $A.alloc<byte>(1024)
    val len = $F.entries_name(entries, i, buffer, 1024)
    val start = pool_top()
    val () = copy_bytes(buffer, 0, len, 0, start)
    val () = $A.free<byte>(buffer)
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
    val byte_array = $A.alloc<byte>(len + 1)
    val () = path_fill(byte_array, path, len, 0)
    val @(frozen, borrowed) = $A.freeze<byte>(byte_array)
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

fun nul_at {l:agz}{position:nat | position <= 4096} .<4096 - position>.
  (buffer: !$A.arr(byte, l, 4096), position: int position, limit: int): [stop:nat | position <= stop; stop <= 4096] int stop =
  if position >= 4096 then position
  else if position >= limit then position
  else if byte2int0($A.get<byte>(buffer, position)) = 0 then position
  else nul_at(buffer, position + 1, limit)

fun arguments_from {l:agz}{position:nat | position <= 4096} .<4096 - position>.
  (buffer: !$A.arr(byte, l, 4096), limit: int, position: int position, found: ints): ints =
  if position >= 4096 then found
  else if position >= limit then found
  else let
    val stop = nul_at(buffer, position, limit)
    val start = pool_top()
    val () = copy_bytes(buffer, position, stop - position, 0, start)
    val () = pool_trim(start + (stop - position))
    val grown = list_vt_cons(text_new(start, stop - position), found)
  in
    if stop >= 4096 then grown else arguments_from(buffer, limit, stop + 1, grown)
  end

fn arguments_of {l:agz} (buffer: !$A.arr(byte, l, 4096)): ints =
  (case+ $E.args_read(buffer, 4096) of
  | ~$R.none() => let val () = fatal("the arguments of the program cannot be read") in list_vt_nil() end
  | ~$R.some(limit) => let
      val first = nul_at(buffer, 0, limit)
    in
      if first >= 4095 then list_vt_nil() else list_vt_reverse<Int>(arguments_from(buffer, limit, first + 1, list_vt_nil()))
    end)

(* The arguments after the program's name, as a sequence of texts *)
#pub fn io_arguments (): ints

implement io_arguments () = let
  val buffer = $A.alloc<byte>(4096)
  val out = arguments_of(buffer)
  val () = $A.free<byte>(buffer)
in out end
