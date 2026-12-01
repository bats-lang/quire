#target native

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use file as F
#use result as R

(* The text and the paths of the fixture lints (among, anchors; keyword: fixture lints, quire#1212).
   Every size is a bound the type holds: a path is at most 8191 bytes (a longer one is the position
   8192, "does not fit", which the caller says), a file read whole at most 65536 bytes (a larger one
   is its own outcome, never a cut copy), a name at most 1023 bytes (the file package's entries). *)

(* ============================================================
   Bytes
   ============================================================ *)

(* The byte of a[0, n) at i, or 0 outside it *)
#pub fn byte_in {l:agz}{m:pos}{n:nat | n <= m}{i:int}
  (a: !$A.arr(byte, l, m), n: int n, i: int i): int

implement byte_in (a, n, i) =
  if i < 0 then 0
  else if i >= n then 0
  else byte2int0($A.get<byte>(a, i))

(* Python's str.isspace on ASCII: the space, \t \n \v \f \r and the separators 28 to 31 *)
#pub fn is_space (c: int): bool

implement is_space (c) = c = 32 || (c >= 9 && c <= 13) || (c >= 28 && c <= 31)

(* The first position of a[p, n) that is not a space, or n *)
fun skip_space_loop {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p): [q:nat | p <= q; q <= n] int q =
  if p >= n then p
  else if is_space(byte_in(a, n, p)) then skip_space_loop(a, n, p + 1)
  else p

#pub fn skip_space {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}
  (a: !$A.arr(byte, l, m), n: int n, p: int p): [q:nat | p <= q; q <= n] int q

implement skip_space (a, n, p) = skip_space_loop(a, n, p)

(* One past the last position of a[0, e) whose byte is not a space, or 0 *)
fun trim_end_loop {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n} .<e>.
  (a: !$A.arr(byte, l, m), n: int n, e: int e): [q:nat | q <= e] int q =
  if e <= 0 then 0
  else if is_space(byte_in(a, n, e - 1)) then trim_end_loop(a, n, e - 1)
  else e

#pub fn trim_end {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}
  (a: !$A.arr(byte, l, m), n: int n, e: int e): [q:nat | q <= e] int q

implement trim_end (a, n, e) = trim_end_loop(a, n, e)

(* The text s is the bytes of a[0, n) at p (and is within them) *)
fun has_text_at_loop {l:agz}{m:pos}{n:nat | n <= m}{p:int}{sl:nat}{i:nat | i <= sl} .<sl - i>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p, s: string sl, slen: int sl, i: int i): bool =
  if i >= slen then true
  else if p + i < 0 then false
  else if p + i >= n then false
  else if byte_in(a, n, p + i) = char2int0(string_get_at(s, i))
  then has_text_at_loop(a, n, p, s, slen, i + 1)
  else false

#pub fn has_text_at {l:agz}{m:pos}{n:nat | n <= m}{p:int}{sl:nat}{i:nat | i <= sl}
  (a: !$A.arr(byte, l, m), n: int n, p: int p, s: string sl, slen: int sl, i: int i): bool

implement has_text_at (a, n, p, s, slen, i) = has_text_at_loop(a, n, p, s, slen, i)

(* Whether a[0, n) holds s anywhere at or after p *)
fun has_text_from_loop {l:agz}{m:pos}{n:nat | n <= m}{sl:nat}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p, s: string sl): bool =
  if p >= n then false
  else if has_text_at(a, n, p, s, g1u2i(string1_length(s)), 0) then true
  else has_text_from_loop(a, n, p + 1, s)

#pub fn has_text_from {l:agz}{m:pos}{n:nat | n <= m}{sl:nat}{p:nat | p <= n}
  (a: !$A.arr(byte, l, m), n: int n, p: int p, s: string sl): bool

implement has_text_from (a, n, p, s) = has_text_from_loop(a, n, p, s)

(* The end of the line that starts at p: the first newline of a[p, n), or n *)
fun line_end_loop {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p): [e:nat | p <= e; e <= n] int e =
  if p >= n then p
  else if byte_in(a, n, p) = 10 then p
  else line_end_loop(a, n, p + 1)

#pub fn line_end {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}
  (a: !$A.arr(byte, l, m), n: int n, p: int p): [e:nat | p <= e; e <= n] int e

implement line_end (a, n, p) = line_end_loop(a, n, p)

(* a[0, n) without the newlines at its end (Python's rstrip('\n')) *)
fun trim_newlines_loop {l:agz}{m:pos}{n:nat | n <= m} .<n>.
  (a: !$A.arr(byte, l, m), n: int n): [q:nat | q <= n] int q =
  if n <= 0 then 0
  else if byte_in(a, n, n - 1) = 10 then trim_newlines_loop(a, n - 1)
  else n

#pub fn trim_newlines {l:agz}{m:pos}{n:nat | n <= m}
  (a: !$A.arr(byte, l, m), n: int n): [q:nat | q <= n] int q

implement trim_newlines (a, n) = trim_newlines_loop(a, n)

(* a[from, to) printed as it is *)
fun print_span_loop {l:agz}{m:pos}{n:nat | n <= m}{i:nat | i <= n} .<n - i>.
  (a: !$A.arr(byte, l, m), n: int n, i: int i, upto: int): void =
  if i >= n then ()
  else if i >= upto then ()
  else let
    val () = print_char(int2char0(byte_in(a, n, i)))
  in print_span_loop(a, n, i + 1, upto) end

#pub fn print_span {l:agz}{m:pos}{n:nat | n <= m}{i:nat | i <= n}
  (a: !$A.arr(byte, l, m), n: int n, i: int i, upto: int): void

implement print_span (a, n, i, upto) = print_span_loop(a, n, i, upto)

(* ============================================================
   Paths: an array of 8192 bytes, the position 8192 meaning that something did not fit
   ============================================================ *)

#pub fn new_path (): [l:agz] $A.arr(byte, l, 8192)

implement new_path () = $A.alloc<byte>(8192)

fun add_text_loop {l:agz}{sl:nat}{p:nat}{i:nat | i <= sl; p + sl <= 8191} .<sl - i>.
  (path: !$A.arr(byte, l, 8192), s: string sl, slen: int sl, p: int p, i: int i): void =
  if i >= slen then ()
  else let
    val () = $A.set<byte>(path, p + i, $A.int2byte($AR.low_byte(char2int0(string_get_at(s, i)))))
  in add_text_loop(path, s, slen, p, i + 1) end

(* The text s put at p: the position after it, or 8192 when it does not fit (and then it stays 8192) *)
#pub fn path_add_text {l:agz}{p:nat | p <= 8192}{sl:nat}
  (path: !$A.arr(byte, l, 8192), p: int p, s: string sl): [q:nat | q <= 8192] int q

implement path_add_text (path, p, s) = let
  val slen = g1u2i(string1_length(s))
in
  if p + slen > 8191 then 8192
  else let
    val () = add_text_loop(path, s, slen, p, 0)
  in p + slen end
end

fun add_bytes_loop {l:agz}{ls:agz}{ms:pos}{n:nat | n <= ms}{p:nat}{i:nat | i <= n; p + n <= 8191} .<n - i>.
  (path: !$A.arr(byte, l, 8192), src: !$A.arr(byte, ls, ms), n: int n, p: int p, i: int i): void =
  if i >= n then ()
  else let
    val () = $A.set<byte>(path, p + i, $A.get<byte>(src, i))
  in add_bytes_loop(path, src, n, p, i + 1) end

(* The bytes src[from, upto) put at p, as path_add_text puts a text *)
#pub fn path_add_bytes {l:agz}{ls:agz}{ms:pos}{n:nat | n <= ms}{p:nat | p <= 8192}
  (path: !$A.arr(byte, l, 8192), p: int p, src: !$A.arr(byte, ls, ms), n: int n): [q:nat | q <= 8192] int q

implement path_add_bytes (path, p, src, n) =
  if p + n > 8191 then 8192
  else let
    val () = add_bytes_loop(path, src, n, p, 0)
  in p + n end

(* os.path.join(a, b) for the bytes a[0, n) and the bytes of b, as `lead`, the slash and `tail` put at p:
   a slash only when a is not empty and does not end with one, and b alone when it is absolute *)
#pub fn path_join_bytes {l:agz}{ls:agz}{ms:pos}{n:nat | n <= ms}{p:nat | p <= 8192}{tl:nat}
  (path: !$A.arr(byte, l, 8192), p: int p, a: !$A.arr(byte, ls, ms), n: int n, tail: string tl): [q:nat | q <= 8192] int q

implement path_join_bytes (path, p, a, n, tail) = let
  val q = path_add_bytes(path, p, a, n)
in
  if n <= 0 then q
  else if byte_in(a, n, n - 1) = 47 then path_add_text(path, q, tail)
  else path_add_text(path, path_add_text(path, q, "/"), tail)
end

(* The path's bytes [0, p) printed *)
#pub fn print_path {l:agz}{p:nat | p <= 8192} (path: !$A.arr(byte, l, 8192), p: int p): void

implement print_path (path, p) = print_span(path, p, 0, p)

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
  | ~$R.ok(z) =>
    if z > 65536 then let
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
#pub fn read_directory {l:agz} (path: $A.arr(byte, l, 8192)): $R.result([k:nat] $F.entries(k), $F.io_error)

implement read_directory (path) = let
  val @(fz, bv) = $A.freeze<byte>(path)
  val r = $F.dir_read(bv, 8192)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in r end

(* Entry i's name in an array of 1024 bytes and its length *)
#pub fn entry_name {n:nat}{i:nat | i < n} (es: !$F.entries(n), i: int i): [l:agz][k:nat | k < 1024] @($A.arr(byte, l, 1024), int k)

implement entry_name (es, i) = let
  val name = $A.alloc<byte>(1024)
  val k = $F.entries_name(es, i, name, 1024)
in @(name, k) end

(* The name is "." or ".." *)
#pub fn is_dot_name {l:agz}{k:nat | k < 1024} (name: !$A.arr(byte, l, 1024), k: int k): bool

implement is_dot_name (name, k) =
  if k = 1 then byte_in(name, 1024, 0) = 46
  else if k = 2 then byte_in(name, 1024, 0) = 46 && byte_in(name, 1024, 1) = 46
  else false

(* ============================================================
   The arguments
   ============================================================ *)

(* The position of argument number i (argv[0] is 0) in the NUL-separated bytes a[0, n), or n when there are fewer *)
fun arg_start_loop {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p, i: int): [q:nat | p <= q; q <= n] int q =
  if i <= 0 then p
  else if p >= n then n
  else if byte_in(a, n, p) = 0 then arg_start_loop(a, n, p + 1, i - 1)
  else arg_start_loop(a, n, p + 1, i)

#pub fn arg_start {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}
  (a: !$A.arr(byte, l, m), n: int n, p: int p, i: int): [q:nat | p <= q; q <= n] int q

implement arg_start (a, n, p, i) = arg_start_loop(a, n, p, i)

(* The end of the argument that starts at p: its NUL, or n *)
fun arg_end_loop {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p): [e:nat | p <= e; e <= n] int e =
  if p >= n then p
  else if byte_in(a, n, p) = 0 then p
  else arg_end_loop(a, n, p + 1)

#pub fn arg_end {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}
  (a: !$A.arr(byte, l, m), n: int n, p: int p): [e:nat | p <= e; e <= n] int e

implement arg_end (a, n, p) = arg_end_loop(a, n, p)

(* The argument bytes a[from, upto) as an array of 4096 of their own, and their count *)
fun arg_copy_loop {l:agz}{ld:agz}{from:nat}{k:nat | from + k <= 4096}{i:nat | i <= k} .<k - i>.
  (a: !$A.arr(byte, l, 4096), dst: !$A.arr(byte, ld, 4096), from: int from, k: int k, i: int i): void =
  if i >= k then ()
  else let
    val () = $A.set<byte>(dst, i, $A.get<byte>(a, from + i))
  in arg_copy_loop(a, dst, from, k, i + 1) end

#pub fn arg_copy {l:agz}{n:nat | n <= 4096}{from:nat | from <= n}{upto:nat | from <= upto; upto <= n}
  (a: !$A.arr(byte, l, 4096), n: int n, from: int from, upto: int upto): [ld:agz][k:nat | k <= 4096] @($A.arr(byte, ld, 4096), int k)

implement arg_copy (a, n, from, upto) = let
  val dst = $A.alloc<byte>(4096)
  val () = arg_copy_loop(a, dst, from, upto - from, 0)
in @(dst, upto - from) end

fun add_range_loop {l:agz}{ls:agz}{ms:pos}{p:nat}{from:nat}{k:nat | from + k <= ms; p + k <= 8191}{i:nat | i <= k} .<k - i>.
  (path: !$A.arr(byte, l, 8192), src: !$A.arr(byte, ls, ms), from: int from, k: int k, p: int p, i: int i): void =
  if i >= k then ()
  else let
    val () = $A.set<byte>(path, p + i, $A.get<byte>(src, from + i))
  in add_range_loop(path, src, from, k, p, i + 1) end

(* The bytes src[from, upto) of src[0, n) put at p, as path_add_text puts a text *)
#pub fn path_add_range {l:agz}{ls:agz}{ms:pos}{n:nat | n <= ms}{p:nat | p <= 8192}{from:nat | from <= n}{upto:nat | from <= upto; upto <= n}
  (path: !$A.arr(byte, l, 8192), p: int p, src: !$A.arr(byte, ls, ms), n: int n, from: int from, upto: int upto): [q:nat | q <= 8192] int q

implement path_add_range (path, p, src, n, from, upto) =
  if p + (upto - from) > 8191 then 8192
  else let
    val () = add_range_loop(path, src, from, upto - from, p, 0)
  in p + (upto - from) end
