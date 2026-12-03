#target native

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use file as F
#use result as R

(* The text and the paths of the fixture lints (among, anchors; keyword: fixture lints, quire#1212).
   Every size is a bound the type holds: a path is at most PATH_ROOM bytes (a longer one is
   `path_does_not_fit`, which the caller says), a file read whole at most SMALL_TEXT_MOST bytes (a larger
   one is its own outcome, never a cut copy), a name at most NAME_ARRAY - 1 bytes (the file package's
   entries), the arguments at most ARGS_ARRAY - 1 bytes. *)

(* The sizes: each a stadef for the types and a macdef of the same value for the code *)
#pub stadef PATH_ARRAY = 8192
#pub macdef PATH_ARRAY = 8192
#pub stadef PATH_ROOM = PATH_ARRAY - 1
#pub macdef PATH_ROOM = (PATH_ARRAY - 1)
#pub stadef ARGS_ARRAY = 4096
#pub macdef ARGS_ARRAY = 4096
#pub stadef NAME_ARRAY = 1024
#pub macdef NAME_ARRAY = 1024
#pub macdef SMALL_TEXT_MOST = 65536

(* The bytes the lints compare with, by their ASCII names *)
#pub macdef BYTE_NUL = 0
#pub macdef BYTE_TAB = 9
#pub macdef BYTE_NEWLINE = 10
#pub macdef BYTE_RETURN = 13
#pub macdef BYTE_FILE_SEPARATOR = 28
#pub macdef BYTE_UNIT_SEPARATOR = 31
#pub macdef BYTE_SPACE = 32
#pub macdef BYTE_DOUBLE_QUOTE = 34
#pub macdef BYTE_SINGLE_QUOTE = 39
#pub macdef BYTE_OPEN_PAREN = 40
#pub macdef BYTE_CLOSE_PAREN = 41
#pub macdef BYTE_STAR = 42
#pub macdef BYTE_DASH = 45
#pub macdef BYTE_DOT = 46
#pub macdef BYTE_SLASH = 47
#pub macdef BYTE_DIGIT_ZERO = 48
#pub macdef BYTE_DIGIT_NINE = 57
#pub macdef BYTE_BACKSLASH = 92
#pub macdef BYTE_SMALL_A = 97
#pub macdef BYTE_SMALL_Z = 122
#pub macdef BYTE_DELETE = 127

(* ============================================================
   Bytes
   ============================================================ *)

(* The byte of bytes[0, n) at i, which the type keeps inside it *)
#pub fn byte_in {l:agz}{m:pos}{n:nat | n <= m}{i:nat | i < n}
  (bytes: !$A.arr(byte, l, m), n: int n, i: int i): int

implement byte_in (bytes, n, i) = byte2int0($A.get<byte>(bytes, i))

(* Python's str.isspace on ASCII: the space, tab to carriage return (\t \n \v \f \r) and the separators file to unit *)
#pub fn is_space (byte: int): bool

implement is_space (byte) =
  byte = BYTE_SPACE || (byte >= BYTE_TAB && byte <= BYTE_RETURN) || (byte >= BYTE_FILE_SEPARATOR && byte <= BYTE_UNIT_SEPARATOR)

(* The first position of bytes[p, n) that is not a space, or n *)
fun skip_space_loop {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (bytes: !$A.arr(byte, l, m), n: int n, p: int p): [after:nat | p <= after; after <= n] int after =
  if p >= n then p
  else if is_space(byte_in(bytes, n, p)) then skip_space_loop(bytes, n, p + 1)
  else p

#pub fn skip_space {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}
  (bytes: !$A.arr(byte, l, m), n: int n, p: int p): [after:nat | p <= after; after <= n] int after

implement skip_space (bytes, n, p) = skip_space_loop(bytes, n, p)

(* One past the last position of bytes[0, stop) whose byte is not a space, or 0 *)
fun trim_end_loop {l:agz}{m:pos}{n:nat | n <= m}{stop:nat | stop <= n} .<stop>.
  (bytes: !$A.arr(byte, l, m), n: int n, stop: int stop): [after:nat | after <= stop] int after =
  if stop <= 0 then 0
  else if is_space(byte_in(bytes, n, stop - 1)) then trim_end_loop(bytes, n, stop - 1)
  else stop

#pub fn trim_end {l:agz}{m:pos}{n:nat | n <= m}{stop:nat | stop <= n}
  (bytes: !$A.arr(byte, l, m), n: int n, stop: int stop): [after:nat | after <= stop] int after

implement trim_end (bytes, n, stop) = trim_end_loop(bytes, n, stop)

(* Whether a text ending at `after` is there, within the first `stop` bytes: when it is, the type says
   after <= stop, so a caller needs no second comparison *)
#pub datatype text_found(int, int) =
  | {after,stop:int | after <= stop} text_here(after, stop) of ()
  | {after,stop:int} text_absent(after, stop) of ()

#pub fn text_is_here {after,stop:int} (found: text_found(after, stop)): bool

implement text_is_here (found) =
  case+ found of
  | text_here() => true
  | text_absent() => false

(* The text's bytes from i on are the bytes of bytes[0, n) from p + i on *)
fun has_text_at_loop {l:agz}{m:pos}{n:nat | n <= m}{p:nat}{text_length:nat}{i:nat | i <= text_length; p + i <= n} .<text_length - i>.
  (bytes: !$A.arr(byte, l, m), n: int n, p: int p, text: string text_length, text_length: int text_length, i: int i)
  : text_found(p + text_length, n) =
  if i >= text_length then text_here()
  else if p + i >= n then text_absent()
  else if byte_in(bytes, n, p + i) = char2int0(string_get_at(text, i))
  then has_text_at_loop(bytes, n, p, text, text_length, i + 1)
  else text_absent()

(* The text is the bytes of bytes[0, n) at p *)
#pub fn has_text_at {l:agz}{m:pos}{n:nat | n <= m}{p:nat}{text_length:nat}
  (bytes: !$A.arr(byte, l, m), n: int n, p: int p, text: string text_length): text_found(p + text_length, n)

implement has_text_at (bytes, n, p, text) =
  if p > n then text_absent()
  else has_text_at_loop(bytes, n, p, text, g1u2i(string1_length(text)), 0)

(* Whether bytes[0, n) holds the text anywhere at or after p *)
fun has_text_from_loop {l:agz}{m:pos}{n:nat | n <= m}{text_length:nat}{p:nat | p <= n} .<n - p>.
  (bytes: !$A.arr(byte, l, m), n: int n, p: int p, text: string text_length): bool =
  if p >= n then false
  else if text_is_here(has_text_at(bytes, n, p, text)) then true
  else has_text_from_loop(bytes, n, p + 1, text)

#pub fn has_text_from {l:agz}{m:pos}{n:nat | n <= m}{text_length:nat}{p:nat | p <= n}
  (bytes: !$A.arr(byte, l, m), n: int n, p: int p, text: string text_length): bool

implement has_text_from (bytes, n, p, text) = has_text_from_loop(bytes, n, p, text)

(* The end of the line that starts at p: the first newline of bytes[p, n), or n *)
fun line_end_loop {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (bytes: !$A.arr(byte, l, m), n: int n, p: int p): [after:nat | p <= after; after <= n] int after =
  if p >= n then p
  else if byte_in(bytes, n, p) = BYTE_NEWLINE then p
  else line_end_loop(bytes, n, p + 1)

#pub fn line_end {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}
  (bytes: !$A.arr(byte, l, m), n: int n, p: int p): [after:nat | p <= after; after <= n] int after

implement line_end (bytes, n, p) = line_end_loop(bytes, n, p)

(* bytes[0, n) without the newlines at its end (Python's rstrip('\n')) *)
fun trim_newlines_loop {l:agz}{m:pos}{n:nat | n <= m} .<n>.
  (bytes: !$A.arr(byte, l, m), n: int n): [after:nat | after <= n] int after =
  if n <= 0 then 0
  else if byte_in(bytes, n, n - 1) = BYTE_NEWLINE then trim_newlines_loop(bytes, n - 1)
  else n

#pub fn trim_newlines {l:agz}{m:pos}{n:nat | n <= m}
  (bytes: !$A.arr(byte, l, m), n: int n): [after:nat | after <= n] int after

implement trim_newlines (bytes, n) = trim_newlines_loop(bytes, n)

(* bytes[i, upto) of bytes[0, n) printed as they are *)
fun print_span_loop {l:agz}{m:pos}{n:nat | n <= m}{upto:nat | upto <= n}{i:nat | i <= upto} .<upto - i>.
  (bytes: !$A.arr(byte, l, m), n: int n, i: int i, upto: int upto): void =
  if i >= upto then ()
  else let
    val () = print_char(int2char0(byte_in(bytes, n, i)))
  in print_span_loop(bytes, n, i + 1, upto) end

#pub fn print_span {l:agz}{m:pos}{n:nat | n <= m}{upto:nat | upto <= n}{i:nat | i <= upto}
  (bytes: !$A.arr(byte, l, m), n: int n, i: int i, upto: int upto): void

implement print_span (bytes, n, i, upto) = print_span_loop(bytes, n, i, upto)

(* ============================================================
   Paths: an array of PATH_ARRAY bytes, of which at most PATH_ROOM are the path (the last is its NUL)
   ============================================================ *)

(* Where a path being built ends: at a position that fits, or past the room; each step consumes the one before *)
#pub datavtype path_end =
  | {at:nat | at <= PATH_ROOM} path_fits of int at
  | path_does_not_fit of ()

#pub fn new_path (): [l:agz] $A.arr(byte, l, PATH_ARRAY)

implement new_path () = $A.alloc<byte>(PATH_ARRAY)

fun add_text_loop {l:agz}{text_length:nat}{p:nat}{i:nat | i <= text_length; p + text_length <= PATH_ROOM} .<text_length - i>.
  (path: !$A.arr(byte, l, PATH_ARRAY), text: string text_length, text_length: int text_length, p: int p, i: int i): void =
  if i >= text_length then ()
  else let
    val () = $A.set<byte>(path, p + i, $A.int2byte($AR.low_byte(char2int0(string_get_at(text, i)))))
  in add_text_loop(path, text, text_length, p, i + 1) end

(* The text put at the end: the end after it, or path_does_not_fit when it does not fit (and then it stays so) *)
#pub fn path_add_text {l:agz}{text_length:nat}
  (path: !$A.arr(byte, l, PATH_ARRAY), at: path_end, text: string text_length): path_end

implement path_add_text (path, at, text) =
  case+ at of
  | ~path_does_not_fit() => path_does_not_fit()
  | ~path_fits(p) => let
      val text_length = g1u2i(string1_length(text))
    in
      if p + text_length > PATH_ROOM then path_does_not_fit()
      else let
        val () = add_text_loop(path, text, text_length, p, 0)
      in path_fits(p + text_length) end
    end

fun add_range_loop {l:agz}{source_at:agz}{source_size:pos}{p:nat}{from:nat}
  {count:nat | from + count <= source_size; p + count <= PATH_ROOM}{i:nat | i <= count} .<count - i>.
  (path: !$A.arr(byte, l, PATH_ARRAY), source: !$A.arr(byte, source_at, source_size), from: int from, count: int count, p: int p, i: int i): void =
  if i >= count then ()
  else let
    val () = $A.set<byte>(path, p + i, $A.get<byte>(source, from + i))
  in add_range_loop(path, source, from, count, p, i + 1) end

(* The bytes source[from, upto) of source[0, n) put at the end, as path_add_text puts a text *)
#pub fn path_add_range {l:agz}{source_at:agz}{source_size:pos}{n:nat | n <= source_size}{from:nat | from <= n}{upto:nat | from <= upto; upto <= n}
  (path: !$A.arr(byte, l, PATH_ARRAY), at: path_end, source: !$A.arr(byte, source_at, source_size), n: int n, from: int from, upto: int upto): path_end

implement path_add_range (path, at, source, n, from, upto) =
  case+ at of
  | ~path_does_not_fit() => path_does_not_fit()
  | ~path_fits(p) =>
    if p + (upto - from) > PATH_ROOM then path_does_not_fit()
    else let
      val () = add_range_loop(path, source, from, upto - from, p, 0)
    in path_fits(p + (upto - from)) end

(* The bytes source[0, n) put at the end, as path_add_text puts a text *)
#pub fn path_add_bytes {l:agz}{source_at:agz}{source_size:pos}{n:nat | n <= source_size}
  (path: !$A.arr(byte, l, PATH_ARRAY), at: path_end, source: !$A.arr(byte, source_at, source_size), n: int n): path_end

implement path_add_bytes (path, at, source, n) = path_add_range(path, at, source, n, 0, n)

(* os.path.join(lead, tail) for the bytes lead[0, n) and the text tail, put at the end: a slash only when
   lead is not empty and does not end with one *)
#pub fn path_join_bytes {l:agz}{lead_at:agz}{lead_size:pos}{n:nat | n <= lead_size}{tail_length:nat}
  (path: !$A.arr(byte, l, PATH_ARRAY), at: path_end, lead: !$A.arr(byte, lead_at, lead_size), n: int n, tail: string tail_length): path_end

implement path_join_bytes (path, at, lead, n, tail) = let
  val after_lead = path_add_bytes(path, at, lead, n)
in
  if n <= 0 then after_lead
  else if byte_in(lead, n, n - 1) = BYTE_SLASH then path_add_text(path, after_lead, tail)
  else path_add_text(path, path_add_text(path, after_lead, "/"), tail)
end

(* The path's bytes printed, or what it was when it did not fit; the end is consumed *)
#pub fn print_path {l:agz} (path: !$A.arr(byte, l, PATH_ARRAY), at: path_end): void

implement print_path (path, at) =
  case+ at of
  | ~path_fits(p) => print_span(path, PATH_ARRAY, 0, p)
  | ~path_does_not_fit() => print! ("a path longer than ", PATH_ROOM, " bytes")

(* The end, not needed *)
#pub fn path_end_free (at: path_end): void

implement path_end_free (at) =
  case+ at of
  | ~path_fits(_) => ()
  | ~path_does_not_fit() => ()

(* ============================================================
   A file read whole, at most SMALL_TEXT_MOST bytes
   ============================================================ *)

#pub datavtype small_text =
  | {l:agz}{m:pos}{n:nat | n < m} small_ok of ($A.arr(byte, l, m), int n)
  | small_absent of ()
  | small_unreadable of ($F.io_error)
  | small_too_large of ()
  | small_changed of () (* the read gave another count of bytes than the size said: the file grew or shrank *)

(* A path that names nothing (or a directory, or goes through a file) is absent, as os.path.isfile says; any other failure is its own *)
#pub fn small_of_error (error: $F.io_error): small_text

implement small_of_error (error) =
  case+ error of
  | $F.NotFound() => small_absent()
  | $F.NotADirectory() => small_absent()
  | $F.IsADirectory() => small_absent()
  | _ => small_unreadable(error)

fn small_in_fd (fd: $F.fd): small_text =
  case+ $F.fd_size(fd) of
  | ~$R.err(error) => let
      val () = $R.discard<int><$F.io_error>($F.file_close(fd))
    in small_of_error(error) end
  | ~$R.ok(file_size) =>
    if file_size > SMALL_TEXT_MOST then let
      val () = $R.discard<int><$F.io_error>($F.file_close(fd))
    in small_too_large() end
    else let
      (* One byte more than the size, so a file that grew since its size was read gives more and is seen *)
      val buffer = $A.alloc<byte>(file_size + 1)
      val got = $F.file_read(fd, buffer, file_size + 1)
      val () = $R.discard<int><$F.io_error>($F.file_close(fd))
    in
      case+ got of
      | ~$R.err(error) => let
          val () = $A.free<byte>(buffer)
        in small_of_error(error) end
      | ~$R.ok(got_bytes) =>
        if got_bytes = file_size then small_ok(buffer, file_size)
        else let
          val () = $A.free<byte>(buffer)
        in small_changed() end
    end

(* The file at the path (consumed), read whole: the size first, then one read of one byte more than it *)
#pub fn read_small {l:agz} (path: $A.arr(byte, l, PATH_ARRAY)): small_text

implement read_small (path) = let
  val @(fz, bv) = $A.freeze<byte>(path)
  val opened = $F.file_open(bv, PATH_ARRAY, $F.ReadOnly(), $F.OpenExisting(), 0)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  case+ opened of
  | ~$R.err(error) => small_of_error(error)
  | ~$R.ok(fd) => small_in_fd(fd)
end

fn large_in_fd (fd: $F.fd): small_text =
  case+ $F.fd_size(fd) of
  | ~$R.err(e) => let
      val () = $R.discard<int><$F.io_error>($F.file_close(fd))
    in small_of_error(e) end
  | ~$R.ok(z) =>
    if z > 1048575 then let
      val () = $R.discard<int><$F.io_error>($F.file_close(fd))
    in small_too_large() end
    else let
      val buf = $A.alloc<byte>(z + 1)
      val got = $F.file_read(fd, buf, z + 1)
      val () = $R.discard<int><$F.io_error>($F.file_close(fd))
    in
      case+ got of
      | ~$R.err(e) => let
          val () = $A.free<byte>(buf)
        in small_of_error(e) end
      | ~$R.ok(k) =>
        if k = z then small_ok(buf, z)
        else let
          val () = $A.free<byte>(buf)
        in small_unreadable($F.DeviceError()) end
    end

(* The file at the path (consumed), read whole, at most 1048575 bytes (a published archive) *)
#pub fn read_large {l:agz} (path: $A.arr(byte, l, 8192)): small_text

implement read_large (path) = let
  val @(fz, bv) = $A.freeze<byte>(path)
  val opened = $F.file_open(bv, 8192, $F.ReadOnly(), $F.OpenExisting(), 0)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  case+ opened of
  | ~$R.err(e) => small_of_error(e)
  | ~$R.ok(fd) => large_in_fd(fd)
end

(* ============================================================
   A directory's names
   ============================================================ *)

(* The entries of the directory at the path (consumed), sorted by name, "." and ".." among them *)
#pub fn read_directory {l:agz} (path: $A.arr(byte, l, PATH_ARRAY)): $R.result([count:nat] $F.entries(count), $F.io_error)

implement read_directory (path) = let
  val @(fz, bv) = $A.freeze<byte>(path)
  val answer = $F.dir_read(bv, PATH_ARRAY)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in answer end

(* Entry i's name in an array of NAME_ARRAY bytes and its length *)
#pub fn entry_name {n:nat}{i:nat | i < n} (entries: !$F.entries(n), i: int i)
  : [l:agz][name_length:nat | name_length < NAME_ARRAY] @($A.arr(byte, l, NAME_ARRAY), int name_length)

implement entry_name (entries, i) = let
  val name = $A.alloc<byte>(NAME_ARRAY)
  val name_length = $F.entries_name(entries, i, name, NAME_ARRAY)
in @(name, name_length) end

(* The name is "." or ".." *)
#pub fn is_dot_name {l:agz}{name_length:nat | name_length < NAME_ARRAY}
  (name: !$A.arr(byte, l, NAME_ARRAY), name_length: int name_length): bool

implement is_dot_name (name, name_length) =
  if name_length = 1 then byte_in(name, NAME_ARRAY, 0) = BYTE_DOT
  else if name_length = 2 then byte_in(name, NAME_ARRAY, 0) = BYTE_DOT && byte_in(name, NAME_ARRAY, 1) = BYTE_DOT
  else false

(* ============================================================
   The arguments
   ============================================================ *)

(* The position of argument number i (argv[0] is 0) in the NUL-separated bytes[0, n), or n when there are fewer *)
fun arg_start_loop {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (bytes: !$A.arr(byte, l, m), n: int n, p: int p, i: int): [after:nat | p <= after; after <= n] int after =
  if i <= 0 then p
  else if p >= n then n
  else if byte_in(bytes, n, p) = BYTE_NUL then arg_start_loop(bytes, n, p + 1, i - 1)
  else arg_start_loop(bytes, n, p + 1, i)

(* The i of arg_start for the argument after the one at p (one NUL further), or the first after argv[0] from 0 *)
#pub macdef NEXT_ARGUMENT = 1

#pub fn arg_start {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}
  (bytes: !$A.arr(byte, l, m), n: int n, p: int p, i: int): [after:nat | p <= after; after <= n] int after

implement arg_start (bytes, n, p, i) = arg_start_loop(bytes, n, p, i)

(* The end of the argument that starts at p: its NUL, or n *)
fun arg_end_loop {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (bytes: !$A.arr(byte, l, m), n: int n, p: int p): [after:nat | p <= after; after <= n] int after =
  if p >= n then p
  else if byte_in(bytes, n, p) = BYTE_NUL then p
  else arg_end_loop(bytes, n, p + 1)

#pub fn arg_end {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}
  (bytes: !$A.arr(byte, l, m), n: int n, p: int p): [after:nat | p <= after; after <= n] int after

implement arg_end (bytes, n, p) = arg_end_loop(bytes, n, p)

(* The argument bytes[from, upto) as an array of ARGS_ARRAY of their own, and their count *)
fun arg_copy_loop {l:agz}{copy_at:agz}{from:nat}{count:nat | from + count <= ARGS_ARRAY}{i:nat | i <= count} .<count - i>.
  (bytes: !$A.arr(byte, l, ARGS_ARRAY), copy: !$A.arr(byte, copy_at, ARGS_ARRAY), from: int from, count: int count, i: int i): void =
  if i >= count then ()
  else let
    val () = $A.set<byte>(copy, i, $A.get<byte>(bytes, from + i))
  in arg_copy_loop(bytes, copy, from, count, i + 1) end

#pub fn arg_copy {l:agz}{n:nat | n <= ARGS_ARRAY}{from:nat | from <= n}{upto:nat | from <= upto; upto <= n}
  (bytes: !$A.arr(byte, l, ARGS_ARRAY), n: int n, from: int from, upto: int upto)
  : [copy_at:agz][count:nat | count <= ARGS_ARRAY] @($A.arr(byte, copy_at, ARGS_ARRAY), int count)

implement arg_copy (bytes, n, from, upto) = let
  val copy = $A.alloc<byte>(ARGS_ARRAY)
  val () = arg_copy_loop(bytes, copy, from, upto - from, 0)
in @(copy, upto - from) end
