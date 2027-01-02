(* files -- the files the books are made from and written to (keyword: test books) *)

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use builder as B
#use file as F
#use result as R

staload "text.sats"

(* A path: its bytes and a NUL, made of a root, a directory, a name and a suffix, or none when longer than 4096 bytes (test books) *)
#pub datavtype path_made =
  | {l:agz}{n:pos | n < 4096} PathMade of ($A.arr(byte, l, n), int n)
  | PathTooLong of ()

#pub fun path_of {rn,dn,sn:nat} (root: string rn, dir: string dn, name: !text, suffix: string sn): path_made

#pub fun path_free (p: path_made): void

(* A file read whole: its bytes are the first len of the array (test books) *)
#pub datavtype whole =
  | {l:agz}{c:pos}{len:nat | len < c; len <= 1048575} WholeRead of ($A.arr(byte, l, c), int len)
  | WholeNotRead of $F.io_error

#pub fun read_whole (path: !path_made): whole

(* What became of a file: it was made, it held these bytes already and was not touched, or it could not be made (test books) *)
#pub datavtype write_outcome =
  | WroteFile of ()
  | SameFile of ()
  | FileNotWritten of $F.io_error

(* The bytes of the rope written to the file at path unless it holds them: a run of the specs inside another (keyword: nested run)
   makes the books again while the outer one reads them, and must find them whole (test books) *)
#pub fun write_when_other (path: !path_made, r: $B.sized_rope): write_outcome

(* The directory at path made, and those before it; why not, when it could not be (test books) *)
#pub datavtype directory_outcome =
  | DirectoryThere of ()
  | DirectoryNotMade of $F.io_error

#pub fun make_directory (path: !path_made): directory_outcome

fun _copy_string {l:agz}{c:pos}{sn:nat}{o:nat | o + sn <= c}{i:nat | i <= sn} .<sn - i>.
  (dst: !$A.arr(byte, l, c), s: string sn, sn: int sn, o: int o, i: int i): void =
  if i >= sn then ()
  else let
    val () = $A.set<byte>(dst, o + i, int2byte0($AR.byte_of_char(string_get_at_gint(s, i))))
  in _copy_string(dst, s, sn, o, i + 1) end

fun _copy_array {l,m:agz}{c,d:pos}{n:nat | n <= d}{o:nat | o + n <= c}{i:nat | i <= n} .<n - i>.
  (dst: !$A.arr(byte, l, c), src: !$A.arr(byte, m, d), n: int n, o: int o, i: int i): void =
  if i >= n then ()
  else let
    val () = $A.set<byte>(dst, o + i, $A.get<byte>(src, i))
  in _copy_array(dst, src, n, o, i + 1) end

implement path_of (root, dir, name, suffix) =
  case+ name of
  | Text(a, n) => let
      val rn = g1u2i(string1_length(root))
      val dn = g1u2i(string1_length(dir))
      val sn = g1u2i(string1_length(suffix))
      val total = rn + dn + n + sn + 1
    in
      if total < 4096 then let
        val buf = $A.alloc<byte>(total)
        val () = _copy_string(buf, root, rn, 0, 0)
        val () = _copy_string(buf, dir, dn, rn, 0)
        val () = _copy_array(buf, a, n, rn + dn, 0)
        val () = _copy_string(buf, suffix, sn, rn + dn + n, 0)
      in PathMade(buf, total) end
      else PathTooLong()
    end

implement path_free (p) =
  case+ p of
  | ~PathMade(a, _) => $A.free<byte>(a)
  | ~PathTooLong() => ()

fn _open (path: !path_made, access: $F.access, opening: $F.opening): $R.result($F.fd, $F.io_error) =
  case+ path of
  | @PathMade(a, n) => let
      val @(frozen, borrowed) = $A.freeze<byte>(a)
      val opened = $F.file_open(borrowed, n, access, opening, 420)
      val () = $A.drop<byte>(frozen, borrowed)
      val () = a := $A.thaw<byte>(frozen)
      prval () = fold@(path)
    in opened end
  | PathTooLong() => $R.err($F.InvalidFilename())

fn _close (fd: $F.fd): void = $R.discard<int><$F.io_error>($F.file_close(fd))

implement read_whole (path) =
  case+ _open(path, $F.ReadOnly(), $F.OpenExisting()) of
  | ~$R.err(e) => WholeNotRead(e)
  | ~$R.ok(fd) =>
    (case+ $F.fd_size(fd) of
     | ~$R.err(e) => let val () = _close(fd) in WholeNotRead(e) end
     | ~$R.ok(size) =>
       if size > 1048575 then let val () = _close(fd) in WholeNotRead($F.FileTooLarge()) end
       else let
         (* one byte more than the size, so a file that grew is seen (test books) *)
         val buf = $A.alloc<byte>(size + 1)
         val got = $F.file_read(fd, buf, size + 1)
         val () = _close(fd)
       in
         case+ got of
         | ~$R.ok(k) =>
           if k = size then WholeRead(buf, size)
           else let val () = $A.free<byte>(buf) in WholeNotRead($F.DeviceError()) end
         | ~$R.err(e) => let val () = $A.free<byte>(buf) in WholeNotRead(e) end
       end)

fun _write_chunks {k:nat} .<k>. (fd: !$F.fd, cs: $B.rope_sized_list(k)): $R.result(int, $F.io_error) =
  case+ cs of
  | ~$B.rope_sized_nil() => $R.ok(0)
  | ~$B.rope_sized_cons(a, n, rest) =>
    if n > 0 then let
      val @(frozen, borrowed) = $A.freeze<byte>(a)
      val @(written, after) = $A.borrow_split<byte>(frozen, borrowed, n)
      val wrote = $F.file_write(fd, written, n)
      val () = $A.drop<byte>(frozen, $A.borrow_join<byte>(frozen, written, after))
      val () = $A.free<byte>($A.thaw<byte>(frozen))
    in
      case+ wrote of
      | ~$R.ok(_) => _write_chunks(fd, rest)
      | ~$R.err(e) => let val () = $B.rope_sized_list_free(rest) in $R.err(e) end
    end
    else let
      val () = $A.free<byte>(a)
    in _write_chunks(fd, rest) end

(* Whether bytes are the file's: they are, up to where the next ones start, or they differ (test books) *)
datavtype bytes_same =
  | {e:nat} SameUpTo of int e
  | OtherBytes of ()

(* The chunk's first n bytes against the file's from at (test books) *)
fun _same_bytes {l,m:agz}{c,d:pos}{n:nat | n <= c}{len:nat | len < d}{a:nat}{i:nat | i <= n} .<n - i>.
  (chunk: !$A.arr(byte, l, c), n: int n, file: !$A.arr(byte, m, d), len: int len, at: int a, i: int i): bytes_same =
  if i >= n then SameUpTo(at + n)
  else let
    val j = at + i
  in
    if j >= len then OtherBytes()
    else if byte2int0($A.get<byte>(chunk, i)) <> byte2int0($A.get<byte>(file, j)) then OtherBytes()
    else _same_bytes(chunk, n, file, len, at, i + 1)
  end

fun _same_chunks {k:nat}{m:agz}{d:pos}{len:nat | len < d}{a:nat} .<k>.
  (cs: !$B.rope_sized_list(k), file: !$A.arr(byte, m, d), len: int len, at: int a): bytes_same =
  case+ cs of
  | $B.rope_sized_nil() => SameUpTo(at)
  | $B.rope_sized_cons(a, n, rest) =>
    (case+ _same_bytes(a, n, file, len, at, 0) of
     | ~SameUpTo(next) => _same_chunks(rest, file, len, next)
     | ~OtherBytes() => OtherBytes())

fn _holds {k:nat} (path: !path_made, cs: !$B.rope_sized_list(k)): bool =
  case+ read_whole(path) of
  | ~WholeNotRead(_) => false
  | ~WholeRead(buf, len) => let
      val same = _same_chunks(cs, buf, len, 0)
      val () = $A.free<byte>(buf)
    in
      case+ same of
      | ~SameUpTo(next) => next = len
      | ~OtherBytes() => false
    end

fn _write {k:nat} (path: !path_made, cs: $B.rope_sized_list(k)): $R.result(int, $F.io_error) =
  case+ _open(path, $F.WriteOnly(), $F.CreateOrTruncate()) of
  | ~$R.err(e) => let val () = $B.rope_sized_list_free(cs) in $R.err(e) end
  | ~$R.ok(fd) => let
      val wrote = _write_chunks(fd, cs)
    in
      case+ wrote of
      | ~$R.ok(_) => $F.file_close(fd)
      | ~$R.err(e) => let val () = _close(fd) in $R.err(e) end
    end

implement write_when_other (path, r) = let
  val cs = $B.sized_rope_chunks(r)
in
  if _holds(path, cs) then let val () = $B.rope_sized_list_free(cs) in SameFile() end
  else (case+ _write(path, cs) of
    | ~$R.ok(_) => WroteFile()
    | ~$R.err(e) => FileNotWritten(e))
end

implement make_directory (path) =
  case+ path of
  | @PathMade(a, n) => let
      val @(frozen, borrowed) = $A.freeze<byte>(a)
      val made = $F.file_make_directories(borrowed, n, 493)
      val () = $A.drop<byte>(frozen, borrowed)
      val () = a := $A.thaw<byte>(frozen)
      prval () = fold@(path)
    in
      case+ made of
      | ~$F.DirectoriesCreated(_) => DirectoryThere()
      | ~$F.DirectoryExisted() => DirectoryThere()
      | ~$F.MakeDirectoriesFailed(e) => DirectoryNotMade(e)
    end
  | PathTooLong() => DirectoryNotMade($F.InvalidFilename())
