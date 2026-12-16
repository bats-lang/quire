#target native

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use sha256 as SH

staload "lint_text.sats"

(* Where a package a lock names has its archive (quire#1379; keyword: page-state, proofs audit): the one lookup of
   the lints, called by the page-state lint (the pwa archive, its sha256 checked) and the proofs audit (each package
   of the lock). A line of the lock is `<name> <version> <sha256>`; the archive is under the repository in one of four
   layouts, of which the published repository's is `layout_last` (`<last>/<last>_<version>.bats`). *)

(* An entry of the lock lock[0, n): its name [name_at, name_upto) (its first part up to its first `/`, its last part
   after its last `/`), its version and its digest (empty when the line has none) *)
#pub typedef lock_entry(n:int) = [name_at,first_upto,last_at,name_upto,version_at,version_upto,digest_at,digest_upto:nat |
  name_at <= first_upto; first_upto <= name_upto; name_at <= last_at; last_at <= name_upto; name_upto <= n;
  version_at <= version_upto; version_upto <= n; digest_at <= digest_upto; digest_upto <= n]
  @{name_at= int name_at, first_upto= int first_upto, last_at= int last_at, name_upto= int name_upto,
    version_at= int version_at, version_upto= int version_upto, digest_at= int digest_at, digest_upto= int digest_upto}

#pub datavtype lock_line(n:int) =
  | lock_line_entry(n) of lock_entry(n)
  | lock_line_none(n) of ()  (* a line with no name or no version *)

fun spaces_end {l:agz}{m:pos}{n:nat | n <= m}{upto:nat | upto <= n}{p:nat | p <= upto} .<upto - p>.
  (lock: !$A.arr(byte, l, m), n: int n, p: int p, upto: int upto): [q:nat | p <= q; q <= upto] int q =
  if p >= upto then p
  else if is_space(byte_in(lock, n, p)) then spaces_end(lock, n, p + 1, upto)
  else p

fun field_end {l:agz}{m:pos}{n:nat | n <= m}{upto:nat | upto <= n}{p:nat | p <= upto} .<upto - p>.
  (lock: !$A.arr(byte, l, m), n: int n, p: int p, upto: int upto): [q:nat | p <= q; q <= upto] int q =
  if p >= upto then p
  else if is_space(byte_in(lock, n, p)) then p
  else field_end(lock, n, p + 1, upto)

(* The first slash of lock[p, upto), or upto *)
fun first_slash {l:agz}{m:pos}{n:nat | n <= m}{upto:nat | upto <= n}{p:nat | p <= upto} .<upto - p>.
  (lock: !$A.arr(byte, l, m), n: int n, p: int p, upto: int upto): [q:nat | p <= q; q <= upto] int q =
  if p >= upto then p
  else if byte_in(lock, n, p) = BYTE_SLASH then p
  else first_slash(lock, n, p + 1, upto)

(* After the last slash of lock[at, i), or at *)
fun after_last_slash {l:agz}{m:pos}{n:nat | n <= m}{at:nat}{i:nat | at <= i; i <= n} .<i - at>.
  (lock: !$A.arr(byte, l, m), n: int n, at: int at, i: int i): [q:nat | at <= q; q <= i] int q =
  if i <= at then at
  else if byte_in(lock, n, i - 1) = BYTE_SLASH then i
  else after_last_slash(lock, n, at, i - 1)

(* The entry of the line lock[p, upto) *)
#pub fn lock_line_at {l:agz}{m:pos}{n:nat | n <= m}{p:nat}{upto:nat | p <= upto; upto <= n}
  (lock: !$A.arr(byte, l, m), n: int n, p: int p, upto: int upto): lock_line(n)

fn line_entry {l:agz}{m:pos}{n:nat | n <= m}{p:nat}{upto:nat | p <= upto; upto <= n}
  (lock: !$A.arr(byte, l, m), n: int n, p: int p, upto: int upto): lock_line(n) = let
  val name_at = spaces_end(lock, n, p, upto)
  val name_upto = field_end(lock, n, name_at, upto)
  val version_at = spaces_end(lock, n, name_upto, upto)
  val version_upto = field_end(lock, n, version_at, upto)
  val digest_at = spaces_end(lock, n, version_upto, upto)
  val digest_upto = field_end(lock, n, digest_at, upto)
in
  if name_upto > name_at && version_upto > version_at then let
    val first_upto = first_slash(lock, n, name_at, name_upto)
    val last_at = after_last_slash(lock, n, name_at, name_upto)
    val entry = @{name_at= name_at, first_upto= first_upto, last_at= last_at, name_upto= name_upto, version_at= version_at,
      version_upto= version_upto, digest_at= digest_at, digest_upto= digest_upto}: lock_entry(n)
  in lock_line_entry(entry) end
  else lock_line_none()
end

implement lock_line_at (lock, n, p, upto) = line_entry(lock, n, p, upto)

(* The layouts of a repository, `<repository>/` then: *)
#pub datatype archive_layout =
  | layout_flat of ()       (* <flat>_<version>.bats *)
  | layout_last of ()       (* <last>/<last>_<version>.bats, the published repository's *)
  | layout_namespace of ()  (* <first>/<last>/<flat>_<version>.bats *)
  | layout_last_flat of ()  (* <last>/<flat>_<version>.bats *)

fun add_flat_loop {l,lb:agz}{m:pos}{n:nat | n <= m}{from:nat}{count:nat | from + count <= n}{p:nat | p + count <= PATH_ROOM}
  {i:nat | i <= count} .<count - i>.
  (path: !$A.arr(byte, l, PATH_ARRAY), lock: !$A.arr(byte, lb, m), n: int n, from: int from, count: int count, p: int p, i: int i): void =
  if i >= count then ()
  else let
    val byte = byte_in(lock, n, from + i)
    val () = $A.write_byte(path, p + i, $AR.low_byte(if byte = BYTE_SLASH then 95 else byte))
  in add_flat_loop(path, lock, n, from, count, p, i + 1) end

(* lock[from, upto) put at the end of the path with each `/` as `_` (a namespaced package's name as its file's) *)
fn path_add_flat {l,lb:agz}{m:pos}{n:nat | n <= m}{from:nat | from <= n}{upto:nat | from <= upto; upto <= n}
  (path: !$A.arr(byte, l, PATH_ARRAY), at: path_end, lock: !$A.arr(byte, lb, m), n: int n, from: int from, upto: int upto): path_end =
  case+ at of
  | ~path_does_not_fit() => path_does_not_fit()
  | ~path_fits(p) =>
    if p + (upto - from) > PATH_ROOM then path_does_not_fit()
    else let
      val () = add_flat_loop(path, lock, n, from, upto - from, p, 0)
    in path_fits(p + (upto - from)) end

(* The path of the entry's archive in the layout, put after `start` (the repository and a slash) *)
#pub fn lock_archive_path {l,ll:agz}{m:pos}{n:nat | n <= m}
  (path: !$A.arr(byte, l, PATH_ARRAY), start: path_end, lock: !$A.arr(byte, ll, m), n: int n, entry: lock_entry(n),
   layout: archive_layout): path_end

implement lock_archive_path (path, start, lock, n, entry, layout) = let
  val middle = (case+ layout of
    | layout_flat() => path_add_flat(path, start, lock, n, entry.name_at, entry.name_upto)
    | layout_last() => let
        val directory = path_add_text(path, path_add_range(path, start, lock, n, entry.last_at, entry.name_upto), "/")
      in path_add_range(path, directory, lock, n, entry.last_at, entry.name_upto) end
    | layout_namespace() => let
        val first = path_add_text(path, path_add_range(path, start, lock, n, entry.name_at, entry.first_upto), "/")
        val last = path_add_text(path, path_add_range(path, first, lock, n, entry.last_at, entry.name_upto), "/")
      in path_add_flat(path, last, lock, n, entry.name_at, entry.name_upto) end
    | layout_last_flat() => let
        val directory = path_add_text(path, path_add_range(path, start, lock, n, entry.last_at, entry.name_upto), "/")
      in path_add_flat(path, directory, lock, n, entry.name_at, entry.name_upto) end): path_end
  val version = path_add_range(path, path_add_text(path, middle, "_"), lock, n, entry.version_at, entry.version_upto)
in path_add_text(path, version, ".bats") end

fun same_digest_loop {l:agz}{m:pos}{n:nat | n <= m}{at:nat | at + 64 <= n}{lh:agz}{i:nat | i <= 64} .<64 - i>.
  (lock: !$A.arr(byte, l, m), n: int n, at: int at, hex: !$A.arr(byte, lh, 64), i: int i): bool =
  if i >= 64 then true
  else if byte_in(lock, n, at + i) = byte_in(hex, 64, i) then same_digest_loop(lock, n, at, hex, i + 1)
  else false

(* The archive archive[0, an) is the one whose sha256 is the entry's digest, when the caller asks for the digest *)
#pub fn lock_digest_matches {la:agz}{ma:pos}{an:nat | an <= ma}{l:agz}{m:pos}{n:nat | n <= m}
  (archive: !$A.arr(byte, la, ma), an: int an, lock: !$A.arr(byte, l, m), n: int n, entry: lock_entry(n)): bool

implement lock_digest_matches (archive, an, lock, n, entry) =
  if entry.digest_upto - entry.digest_at != 64 then false
  else let
    val c = $SH.init()
    val () = $SH.update(c, archive, an)
    val hex = $A.alloc<byte>(64)
    val () = $SH.finish(c, hex)
    val same = same_digest_loop(lock, n, entry.digest_at, hex, 0)
    val () = $A.free<byte>(hex)
  in same end
