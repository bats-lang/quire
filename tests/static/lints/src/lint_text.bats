#target native

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use file as F
#use result as R

#define BYTE_NUL 0
#define BYTE_TAB 9
#define BYTE_NEWLINE 10
#define BYTE_RETURN 13
#define BYTE_FILE_SEPARATOR 28
#define BYTE_UNIT_SEPARATOR 31
#define BYTE_SPACE 32
#define BYTE_DOT 46
#define BYTE_SLASH 47

(* The text and the paths of the fixture lints (among, anchors; keyword: fixture lints, quire#1212).
   Every size is a bound the type holds: a path is at most 8191 bytes (a longer one is
   `path_does_not_fit`, which the caller says), a file read whole at most 65536 bytes (a larger one
   is its own outcome, never a cut copy), a name at most 1023 bytes (the file package's entries). *)

(* ============================================================
   Bytes
   ============================================================ *)

(* The byte of a[0, n) at i, which the type keeps inside it *)
#pub fn byte_in {l:agz}{m:pos}{n:nat | n <= m}{i:nat | i < n}
  (a: !$A.arr(byte, l, m), n: int n, i: int i): int

implement byte_in (a, n, i) = byte2int0($A.get<byte>(a, i))

(* Python's str.isspace on ASCII: the space, tab to carriage return (\t \n \v \f \r) and the separators file to unit *)
#pub fn is_space (c: int): bool

implement is_space (c) =
  c = BYTE_SPACE || (c >= BYTE_TAB && c <= BYTE_RETURN) || (c >= BYTE_FILE_SEPARATOR && c <= BYTE_UNIT_SEPARATOR)

(* The first position of a[p, n) that is not a space, or n *)
fun skip_space_loop {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p): [after:nat | p <= after; after <= n] int after =
  if p >= n then p
  else if is_space(byte_in(a, n, p)) then skip_space_loop(a, n, p + 1)
  else p

#pub fn skip_space {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}
  (a: !$A.arr(byte, l, m), n: int n, p: int p): [after:nat | p <= after; after <= n] int after

implement skip_space (a, n, p) = skip_space_loop(a, n, p)

(* One past the last position of a[0, stop) whose byte is not a space, or 0 *)
fun trim_end_loop {l:agz}{m:pos}{n:nat | n <= m}{stop:nat | stop <= n} .<stop>.
  (a: !$A.arr(byte, l, m), n: int n, stop: int stop): [after:nat | after <= stop] int after =
  if stop <= 0 then 0
  else if is_space(byte_in(a, n, stop - 1)) then trim_end_loop(a, n, stop - 1)
  else stop

#pub fn trim_end {l:agz}{m:pos}{n:nat | n <= m}{stop:nat | stop <= n}
  (a: !$A.arr(byte, l, m), n: int n, stop: int stop): [after:nat | after <= stop] int after

implement trim_end (a, n, stop) = trim_end_loop(a, n, stop)

(* The text's bytes from i on are the bytes of a[0, n) from p + i on (and are within them) *)
fun has_text_at_loop {l:agz}{m:pos}{n:nat | n <= m}{p:nat}{text_length:nat}{i:nat | i <= text_length} .<text_length - i>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p, text: string text_length, text_length: int text_length, i: int i): bool =
  if i >= text_length then true
  else if p + i >= n then false
  else if byte_in(a, n, p + i) = char2int0(string_get_at(text, i))
  then has_text_at_loop(a, n, p, text, text_length, i + 1)
  else false

(* The text is the bytes of a[0, n) at p (and is within them) *)
#pub fn has_text_at {l:agz}{m:pos}{n:nat | n <= m}{p:nat}{text_length:nat}
  (a: !$A.arr(byte, l, m), n: int n, p: int p, text: string text_length): bool

implement has_text_at (a, n, p, text) = has_text_at_loop(a, n, p, text, g1u2i(string1_length(text)), 0)

(* Whether a[0, n) holds the text anywhere at or after p *)
fun has_text_from_loop {l:agz}{m:pos}{n:nat | n <= m}{text_length:nat}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p, text: string text_length): bool =
  if p >= n then false
  else if has_text_at(a, n, p, text) then true
  else has_text_from_loop(a, n, p + 1, text)

#pub fn has_text_from {l:agz}{m:pos}{n:nat | n <= m}{text_length:nat}{p:nat | p <= n}
  (a: !$A.arr(byte, l, m), n: int n, p: int p, text: string text_length): bool

implement has_text_from (a, n, p, text) = has_text_from_loop(a, n, p, text)

(* The end of the line that starts at p: the first newline of a[p, n), or n *)
fun line_end_loop {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p): [after:nat | p <= after; after <= n] int after =
  if p >= n then p
  else if byte_in(a, n, p) = BYTE_NEWLINE then p
  else line_end_loop(a, n, p + 1)

#pub fn line_end {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}
  (a: !$A.arr(byte, l, m), n: int n, p: int p): [after:nat | p <= after; after <= n] int after

implement line_end (a, n, p) = line_end_loop(a, n, p)

(* a[0, n) without the newlines at its end (Python's rstrip('\n')) *)
fun trim_newlines_loop {l:agz}{m:pos}{n:nat | n <= m} .<n>.
  (a: !$A.arr(byte, l, m), n: int n): [after:nat | after <= n] int after =
  if n <= 0 then 0
  else if byte_in(a, n, n - 1) = BYTE_NEWLINE then trim_newlines_loop(a, n - 1)
  else n

#pub fn trim_newlines {l:agz}{m:pos}{n:nat | n <= m}
  (a: !$A.arr(byte, l, m), n: int n): [after:nat | after <= n] int after

implement trim_newlines (a, n) = trim_newlines_loop(a, n)

(* a[i, upto) of a[0, n) printed as it is *)
fun print_span_loop {l:agz}{m:pos}{n:nat | n <= m}{upto:nat | upto <= n}{i:nat | i <= upto} .<upto - i>.
  (a: !$A.arr(byte, l, m), n: int n, i: int i, upto: int upto): void =
  if i >= upto then ()
  else let
    val () = print_char(int2char0(byte_in(a, n, i)))
  in print_span_loop(a, n, i + 1, upto) end

#pub fn print_span {l:agz}{m:pos}{n:nat | n <= m}{upto:nat | upto <= n}{i:nat | i <= upto}
  (a: !$A.arr(byte, l, m), n: int n, i: int i, upto: int upto): void

implement print_span (a, n, i, upto) = print_span_loop(a, n, i, upto)

(* ============================================================
   Paths: an array of 8192 bytes, of which at most 8191 are the path (the last is its NUL)
   ============================================================ *)

(* Where a path being built ends: at a position that fits, or past the room; each step consumes the one before *)
#pub datavtype path_end =
  | {at:nat | at <= 8191} path_fits of int at
  | path_does_not_fit of ()

#pub fn new_path (): [l:agz] $A.arr(byte, l, 8192)

implement new_path () = $A.alloc<byte>(8192)

fun add_text_loop {l:agz}{text_length:nat}{p:nat}{i:nat | i <= text_length; p + text_length <= 8191} .<text_length - i>.
  (path: !$A.arr(byte, l, 8192), text: string text_length, text_length: int text_length, p: int p, i: int i): void =
  if i >= text_length then ()
  else let
    val () = $A.set<byte>(path, p + i, $A.int2byte($AR.low_byte(char2int0(string_get_at(text, i)))))
  in add_text_loop(path, text, text_length, p, i + 1) end

(* The text put at the end: the end after it, or path_does_not_fit when it does not fit (and then it stays so) *)
#pub fn path_add_text {l:agz}{text_length:nat}
  (path: !$A.arr(byte, l, 8192), at: path_end, text: string text_length): path_end

implement path_add_text (path, at, text) =
  case+ at of
  | ~path_does_not_fit() => path_does_not_fit()
  | ~path_fits(p) => let
      val text_length = g1u2i(string1_length(text))
    in
      if p + text_length > 8191 then path_does_not_fit()
      else let
        val () = add_text_loop(path, text, text_length, p, 0)
      in path_fits(p + text_length) end
    end

fun add_range_loop {l:agz}{ls:agz}{ms:pos}{p:nat}{from:nat}{count:nat | from + count <= ms; p + count <= 8191}{i:nat | i <= count} .<count - i>.
  (path: !$A.arr(byte, l, 8192), src: !$A.arr(byte, ls, ms), from: int from, count: int count, p: int p, i: int i): void =
  if i >= count then ()
  else let
    val () = $A.set<byte>(path, p + i, $A.get<byte>(src, from + i))
  in add_range_loop(path, src, from, count, p, i + 1) end

(* The bytes src[from, upto) of src[0, n) put at the end, as path_add_text puts a text *)
#pub fn path_add_range {l:agz}{ls:agz}{ms:pos}{n:nat | n <= ms}{from:nat | from <= n}{upto:nat | from <= upto; upto <= n}
  (path: !$A.arr(byte, l, 8192), at: path_end, src: !$A.arr(byte, ls, ms), n: int n, from: int from, upto: int upto): path_end

implement path_add_range (path, at, src, n, from, upto) =
  case+ at of
  | ~path_does_not_fit() => path_does_not_fit()
  | ~path_fits(p) =>
    if p + (upto - from) > 8191 then path_does_not_fit()
    else let
      val () = add_range_loop(path, src, from, upto - from, p, 0)
    in path_fits(p + (upto - from)) end

(* The bytes src[0, n) put at the end, as path_add_text puts a text *)
#pub fn path_add_bytes {l:agz}{ls:agz}{ms:pos}{n:nat | n <= ms}
  (path: !$A.arr(byte, l, 8192), at: path_end, src: !$A.arr(byte, ls, ms), n: int n): path_end

implement path_add_bytes (path, at, src, n) = path_add_range(path, at, src, n, 0, n)

(* os.path.join(a, b) for the bytes a[0, n) and the bytes of b, as `lead`, the slash and `tail` put at the end:
   a slash only when a is not empty and does not end with one, and b alone when it is absolute *)
#pub fn path_join_bytes {l:agz}{ls:agz}{ms:pos}{n:nat | n <= ms}{tail_length:nat}
  (path: !$A.arr(byte, l, 8192), at: path_end, a: !$A.arr(byte, ls, ms), n: int n, tail: string tail_length): path_end

implement path_join_bytes (path, at, a, n, tail) = let
  val after_lead = path_add_bytes(path, at, a, n)
in
  if n <= 0 then after_lead
  else if byte_in(a, n, n - 1) = BYTE_SLASH then path_add_text(path, after_lead, tail)
  else path_add_text(path, path_add_text(path, after_lead, "/"), tail)
end

(* The path's bytes printed, or what it was when it did not fit; the end is consumed *)
#pub fn print_path {l:agz} (path: !$A.arr(byte, l, 8192), at: path_end): void

implement print_path (path, at) =
  case+ at of
  | ~path_fits(p) => print_span(path, 8192, 0, p)
  | ~path_does_not_fit() => print! ("a path longer than 8191 bytes")

(* The end, not needed *)
#pub fn path_end_free (at: path_end): void

implement path_end_free (at) =
  case+ at of
  | ~path_fits(_) => ()
  | ~path_does_not_fit() => ()

(* ============================================================
   A file read whole, at most 65536 bytes
   ============================================================ *)

#pub datavtype small_text =
  | {l:agz}{m:pos}{n:nat | n < m} small_ok of ($A.arr(byte, l, m), int n)
  | small_absent of ()
  | small_unreadable of ($F.io_error)
  | small_too_large of ()

#pub fn small_text_free (t: small_text): void

implement small_text_free (t) =
  case+ t of
  | ~small_ok(a, _) => $A.free<byte>(a)
  | ~small_absent() => ()
  | ~small_unreadable(_) => ()
  | ~small_too_large() => ()

(* A path that names nothing (or a directory, or goes through a file) is absent, as os.path.isfile says; any other failure is its own *)
#pub fn small_of_error (e: $F.io_error): small_text

implement small_of_error (e) =
  case+ e of
  | $F.NotFound() => small_absent()
  | $F.NotADirectory() => small_absent()
  | $F.IsADirectory() => small_absent()
  | _ => small_unreadable(e)

fn small_in_fd (fd: $F.fd): small_text =
  case+ $F.fd_size(fd) of
  | ~$R.err(e) => let
      val () = $R.discard<int><$F.io_error>($F.file_close(fd))
    in small_of_error(e) end
  | ~$R.ok(file_size) =>
    if file_size > 65536 then let
      val () = $R.discard<int><$F.io_error>($F.file_close(fd))
    in small_too_large() end
    else let
      val buf = $A.alloc<byte>(file_size + 1)
      val got = $F.file_read(fd, buf, file_size + 1)
      val () = $R.discard<int><$F.io_error>($F.file_close(fd))
    in
      case+ got of
      | ~$R.err(e) => let
          val () = $A.free<byte>(buf)
        in small_of_error(e) end
      | ~$R.ok(got_bytes) =>
        if got_bytes = file_size then small_ok(buf, file_size)
        else let
          val () = $A.free<byte>(buf)
        in small_unreadable($F.DeviceError()) end
    end

(* The file at the path (consumed), read whole: the size first, then one read of exactly that size *)
#pub fn read_small {l:agz} (path: $A.arr(byte, l, 8192)): small_text

implement read_small (path) = let
  val @(fz, bv) = $A.freeze<byte>(path)
  val opened = $F.file_open(bv, 8192, $F.ReadOnly(), $F.OpenExisting(), 0)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  case+ opened of
  | ~$R.err(e) => small_of_error(e)
  | ~$R.ok(fd) => small_in_fd(fd)
end

(* ============================================================
   A directory's names
   ============================================================ *)

(* The entries of the directory at the path (consumed), sorted by name, "." and ".." among them *)
#pub fn read_directory {l:agz} (path: $A.arr(byte, l, 8192)): $R.result([count:nat] $F.entries(count), $F.io_error)

implement read_directory (path) = let
  val @(fz, bv) = $A.freeze<byte>(path)
  val answer = $F.dir_read(bv, 8192)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in answer end

(* Entry i's name in an array of 1024 bytes and its length *)
#pub fn entry_name {n:nat}{i:nat | i < n} (entries: !$F.entries(n), i: int i): [l:agz][name_length:nat | name_length < 1024] @($A.arr(byte, l, 1024), int name_length)

implement entry_name (entries, i) = let
  val name = $A.alloc<byte>(1024)
  val name_length = $F.entries_name(entries, i, name, 1024)
in @(name, name_length) end

(* The name is "." or ".." *)
#pub fn is_dot_name {l:agz}{name_length:nat | name_length < 1024} (name: !$A.arr(byte, l, 1024), name_length: int name_length): bool

implement is_dot_name (name, name_length) =
  if name_length = 1 then byte_in(name, 1024, 0) = BYTE_DOT
  else if name_length = 2 then byte_in(name, 1024, 0) = BYTE_DOT && byte_in(name, 1024, 1) = BYTE_DOT
  else false

(* ============================================================
   The arguments
   ============================================================ *)

(* The position of argument number i (argv[0] is 0) in the NUL-separated bytes a[0, n), or n when there are fewer *)
fun arg_start_loop {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p, i: int): [after:nat | p <= after; after <= n] int after =
  if i <= 0 then p
  else if p >= n then n
  else if byte_in(a, n, p) = BYTE_NUL then arg_start_loop(a, n, p + 1, i - 1)
  else arg_start_loop(a, n, p + 1, i)

#pub fn arg_start {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}
  (a: !$A.arr(byte, l, m), n: int n, p: int p, i: int): [after:nat | p <= after; after <= n] int after

implement arg_start (a, n, p, i) = arg_start_loop(a, n, p, i)

(* The end of the argument that starts at p: its NUL, or n *)
fun arg_end_loop {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p): [after:nat | p <= after; after <= n] int after =
  if p >= n then p
  else if byte_in(a, n, p) = BYTE_NUL then p
  else arg_end_loop(a, n, p + 1)

#pub fn arg_end {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}
  (a: !$A.arr(byte, l, m), n: int n, p: int p): [after:nat | p <= after; after <= n] int after

implement arg_end (a, n, p) = arg_end_loop(a, n, p)

(* The argument bytes a[from, upto) as an array of 4096 of their own, and their count *)
fun arg_copy_loop {l:agz}{ld:agz}{from:nat}{count:nat | from + count <= 4096}{i:nat | i <= count} .<count - i>.
  (a: !$A.arr(byte, l, 4096), dst: !$A.arr(byte, ld, 4096), from: int from, count: int count, i: int i): void =
  if i >= count then ()
  else let
    val () = $A.set<byte>(dst, i, $A.get<byte>(a, from + i))
  in arg_copy_loop(a, dst, from, count, i + 1) end

#pub fn arg_copy {l:agz}{n:nat | n <= 4096}{from:nat | from <= n}{upto:nat | from <= upto; upto <= n}
  (a: !$A.arr(byte, l, 4096), n: int n, from: int from, upto: int upto): [ld:agz][count:nat | count <= 4096] @($A.arr(byte, ld, 4096), int count)

implement arg_copy (a, n, from, upto) = let
  val dst = $A.alloc<byte>(4096)
  val () = arg_copy_loop(a, dst, from, upto - from, 0)
in @(dst, upto - from) end
