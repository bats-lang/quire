#target native

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use file as F
#use result as R

staload "lint_text.sats"
staload "proofs_text.sats"
staload "proofs_store.sats"
staload "proofs_inflate.sats"

(* The sources of the proofs audit (keyword: proofs audit, quire#1208; the python audit's `sources` and `locked`).
   A target is a directory (its `.bats` files at any depth, nothing below a directory named build or .git), an
   archive (a published package: its `src/*.bats`) or a file; a lock names packages, each found in the repository
   by the four paths the python tried. Every source is kept with its label, scope and file (the key's first two
   fields) as strings of the store, in the order of the labels (the python's sort of the rows by label, stable for
   equal labels). A file or an archive is read whole into an array of TEXT_BYTES bytes, in chunks of CHUNK_BYTES;
   a larger one is refused (`# cannot audit`) and counted as a failure, never read cut. *)

#pub stadef CHUNK_BYTES = 65536
#pub macdef CHUNK_BYTES = 65536
(* The directories a walk goes down; a deeper one is refused, not left out *)
#pub macdef WALK_DEPTH = 32
(* The bytes of `.bats`, the end of a source's name *)
macdef BATS_SUFFIX_BYTES = 5
(* The shortest member name of a source: `src/` and `.bats` *)
macdef MEMBER_NAME_LEAST = 9
(* The shortest `_<version>.bats`: `_`, a digit and `.bats` *)
macdef VERSION_SUFFIX_LEAST = 7

(* The names of a source: its label (its path, or `<archive>:<member>`), its scope (`quire`, or the package's name)
   and its file (the path from its last `src/`, or the member) *)
#pub typedef source_names = @{label= span, scope= span, file= span}

#pub datatype packing =
  | packing_stored of ()
  | packing_deflated of ()

(* Where a member's bytes are in its archive *)
#pub typedef member = [data,size:nat] @{data= int data, size= int size, packing= packing}

#pub datavtype sources(int) =
  | sources_none(0) of ()
  | {n:nat} source_file(n + 1) of (source_names, span, sources(n))            (* and its path *)
  | {n:nat} source_member(n + 1) of (source_names, span, member, sources(n))  (* and its archive's path *)

#pub vtypedef sources = [n:nat] sources(n)

fun sources_free_loop {n:nat} .<n>. (sources: sources(n)): void =
  case+ sources of
  | ~sources_none() => ()
  | ~source_file(_, _, rest) => sources_free_loop(rest)
  | ~source_member(_, _, _, rest) => sources_free_loop(rest)

#pub fn sources_free (sources: sources): void

implement sources_free (sources) = sources_free_loop(sources)

(* A source that is not audited, said, and counted as a failure *)
#pub fn refuse {l:agz}{length:nat} (store: !$A.arr(byte, l, TEXT_BYTES), path: span, why: string length): void

implement refuse (store, path, why) = let
  val () = print! ("# cannot audit ")
  val () = print_text_span(store, path)
  val () = println! (": ", why)
in note_failure() end

(* refuse, with a bound in its reason: `<before><bound><after>` *)
#pub fn refuse_over {l:agz}{before,after:nat}
  (store: !$A.arr(byte, l, TEXT_BYTES), path: span, before: string before, bound: int, after: string after): void

implement refuse_over (store, path, before, bound, after) = let
  val () = print! ("# cannot audit ")
  val () = print_text_span(store, path)
  val () = println! (": ", before, bound, after)
in note_failure() end

(* ============================================================
   The sources in the order of their labels
   ============================================================ *)

datavtype source_node =
  | node_file of (source_names, span)
  | node_member of (source_names, span, member)

fn names_of (node: !source_node): source_names =
  case+ node of
  | node_file(names, _) => names
  | node_member(names, _, _) => names

fn node_onto {n:nat} (node: source_node, sources: sources(n)): sources(n + 1) =
  case+ node of
  | ~node_file(names, path) => source_file(names, path, sources)
  | ~node_member(names, archive, place) => source_member(names, archive, place, sources)

(* After every source whose label is not after the new one's, `label` *)
fun insert_loop {l:agz}{n:nat} .<n>. (store: !$A.arr(byte, l, TEXT_BYTES), sources: sources(n), node: source_node, label: span): sources(n + 1) =
  case+ sources of
  | ~sources_none() => node_onto(node, sources_none())
  | ~source_file(names, path, rest) =>
    (case+ order_spans(store, label, names.label) of
     | order_before() => node_onto(node, source_file(names, path, rest))
     | order_same() => source_file(names, path, insert_loop(store, rest, node, label))
     | order_after() => source_file(names, path, insert_loop(store, rest, node, label)))
  | ~source_member(names, archive, place, rest) =>
    (case+ order_spans(store, label, names.label) of
     | order_before() => node_onto(node, source_member(names, archive, place, rest))
     | order_same() => source_member(names, archive, place, insert_loop(store, rest, node, label))
     | order_after() => source_member(names, archive, place, insert_loop(store, rest, node, label)))

fn add_source {l:agz} (store: !$A.arr(byte, l, TEXT_BYTES), sources: &sources >> sources, node: source_node): void = let
  val names = names_of(node)
  val more = insert_loop(store, sources, node, names.label)
in sources := more end

(* ============================================================
   Reading a file whole
   ============================================================ *)

#pub datavtype text_read =
  | {length:nat | length <= TEXT_BYTES} read_done of (int length)
  | read_absent of ()      (* nothing is at the path *)
  | read_unreadable of ()  (* it cannot be opened or read, or it changed while it was read *)
  | read_too_large of ()   (* more than TEXT_BYTES bytes *)

fun copy_chunk_loop {l,lc:agz}{total:nat}{count:nat | total + count <= TEXT_BYTES; count <= CHUNK_BYTES}{i:nat | i <= count} .<count - i>.
  (text: !$A.arr(byte, l, TEXT_BYTES), chunk: !$A.arr(byte, lc, CHUNK_BYTES), total: int total, count: int count, i: int i): void =
  if i >= count then ()
  else let
    val () = $A.set<byte>(text, total + i, $A.get<byte>(chunk, i))
  in copy_chunk_loop(text, chunk, total, count, i + 1) end

(* Each read continues after the last and a read of 0 bytes is the end; fuel is the reads the size allows, so a file
   that grows while it is read is unreadable, not a loop *)
fun read_loop {l,lc:agz}{total:nat | total <= TEXT_BYTES}{fuel:nat} .<fuel>.
  (fd: !$F.fd, chunk: !$A.arr(byte, lc, CHUNK_BYTES), text: !$A.arr(byte, l, TEXT_BYTES), total: int total, fuel: int fuel): text_read =
  if fuel <= 0 then read_unreadable()
  else case+ $F.file_read(fd, chunk, CHUNK_BYTES) of
  | ~$R.err(_) => read_unreadable()
  | ~$R.ok(count) =>
    if count = 0 then read_done(total)
    else if total + count > TEXT_BYTES then read_too_large()
    else let
      val () = copy_chunk_loop(text, chunk, total, count, 0)
    in read_loop(fd, chunk, text, total + count, fuel - 1) end

fn read_fd {l,lc:agz} (fd: !$F.fd, chunk: !$A.arr(byte, lc, CHUNK_BYTES), text: !$A.arr(byte, l, TEXT_BYTES)): text_read =
  case+ $F.fd_size(fd) of
  | ~$R.err(_) => read_unreadable()
  | ~$R.ok(size) => if size > TEXT_BYTES then read_too_large() else read_loop(fd, chunk, text, 0, size / CHUNK_BYTES + 2)

(* The file at the store's path read into text *)
#pub fn read_text {l,lc,lt:agz} (store: !$A.arr(byte, l, TEXT_BYTES), path: span, chunk: !$A.arr(byte, lc, CHUNK_BYTES),
  text: !$A.arr(byte, lt, TEXT_BYTES)): text_read

implement read_text (store, path, chunk, text) = let
  val made = new_path()
  val end_of_path = path_add_span(made, path_fits(0), store, path)
in
  case+ end_of_path of
  | ~path_does_not_fit() => let
      val () = $A.free<byte>(made)
    in read_unreadable() end
  | ~path_fits(_) => let
      val @(frozen, borrowed) = $A.freeze<byte>(made)
      val opened = $F.file_open(borrowed, PATH_ARRAY, $F.ReadOnly(), $F.OpenExisting(), 0)
      val () = $A.drop<byte>(frozen, borrowed)
      val () = $A.free<byte>($A.thaw<byte>(frozen))
    in
      case+ opened of
      | ~$R.err(error) => (case+ error of
          | $F.NotFound() => read_absent()
          | $F.NotADirectory() => read_absent()
          | _ => read_unreadable())  (* any other io_error of the file package, one it adds included *)
      | ~$R.ok(fd) => let
          val answer = read_fd(fd, chunk, text)
          val () = $R.discard<int><$F.io_error>($F.file_close(fd))
        in answer end
    end
end

(* There is a file or a directory at the store's path; a path longer than PATH_ROOM is not one (it is longer than
   any path the system opens: the system's path limit) *)
fn exists_span {l:agz} (store: !$A.arr(byte, l, TEXT_BYTES), path: span): bool = let
  val made = new_path()
in
  case+ path_add_span(made, path_fits(0), store, path) of
  | ~path_does_not_fit() => let
      val () = $A.free<byte>(made)
    in false end
  | ~path_fits(_) => let
      val @(frozen, borrowed) = $A.freeze<byte>(made)
      val there = $F.file_exists(borrowed, PATH_ARRAY)
      val () = $A.drop<byte>(frozen, borrowed)
      val () = $A.free<byte>($A.thaw<byte>(frozen))
    in there end
end

(* ============================================================
   A plain source: its label is its path, its scope is quire and its file the path from its last `src/`
   ============================================================ *)

(* The start of the last `src/` of store[at, i + 4), or upto when there is none *)
fun last_src {l:agz}{at:nat}{upto:nat | at <= upto; upto <= TEXT_BYTES}{i:nat | at <= i; i <= upto} .<i - at>.
  (store: !$A.arr(byte, l, TEXT_BYTES), at: int at, upto: int upto, i: int i): [q:nat | at <= q; q <= upto] int q =
  if text_at(store, TEXT_BYTES, i, upto, "src/") then i
  else if i <= at then upto
  else last_src(store, at, upto, i - 1)

fn add_plain_source {l:agz} (store: !$A.arr(byte, l, TEXT_BYTES), sources: &sources >> sources, path: span): void = let
  val @(at, upto) = path
  val found = last_src(store, at, upto, upto)
  val file = (if found < upto then @(found, upto) else path): span
in add_source(store, sources, node_file(@{label= path, scope= quire_scope(), file= file}, path)) end

(* ============================================================
   An archive: the central directory of a zip archive of one disk (the python's zipfile)
   ============================================================ *)

(* The bytes of a zip archive's records that the audit reads, by name *)
macdef ZIP_SIGNATURE_FIRST = char2int0('P')
macdef ZIP_SIGNATURE_SECOND = char2int0('K')
macdef ZIP_END_THIRD = 5          (* PK\5\6: the end of the central directory *)
macdef ZIP_END_FOURTH = 6
macdef ZIP_ENTRY_THIRD = 1        (* PK\1\2: an entry of the central directory *)
macdef ZIP_ENTRY_FOURTH = 2
macdef ZIP_LOCAL_THIRD = 3        (* PK\3\4: a member's local header *)
macdef ZIP_LOCAL_FOURTH = 4
stadef ZIP_END_SIZE = 22
macdef ZIP_END_SIZE = 22
macdef ZIP_END_ENTRIES = 10       (* the entries of the directory, two bytes *)
macdef ZIP_END_DIRECTORY = 16     (* the offset of the directory, four bytes *)
macdef ZIP_COMMENT_MOST = 65535   (* the end record is at most this before the last 22 bytes *)
macdef ZIP_ENTRY_SIZE = 46
macdef ZIP_ENTRY_METHOD = 10
macdef ZIP_ENTRY_COMPRESSED = 20
macdef ZIP_ENTRY_NAME_LENGTH = 28
macdef ZIP_ENTRY_EXTRA_LENGTH = 30
macdef ZIP_ENTRY_COMMENT_LENGTH = 32
macdef ZIP_ENTRY_LOCAL = 42
macdef ZIP_LOCAL_SIZE = 30
macdef ZIP_LOCAL_NAME_LENGTH = 26
macdef ZIP_LOCAL_EXTRA_LENGTH = 28
macdef ZIP_METHOD_STORED = 0
macdef ZIP_METHOD_DEFLATED = 8

fn two_bytes {l:agz}{n:nat | n <= TEXT_BYTES}{p:nat | p + 2 <= n} (archive: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p): [v:nat] int v =
  $AR.low_byte(byte_in(archive, n, p)) + 256 * $AR.low_byte(byte_in(archive, n, p + 1))

(* A four-byte field: a number under 2^31 (every offset and size of an archive the array holds is), or one that is
   not, which makes the archive one the audit does not read *)
datavtype field =
  | {v:nat} field_value of (int v)
  | field_too_large of ()

fn four_bytes {l:agz}{n:nat | n <= TEXT_BYTES}{p:nat | p + 4 <= n} (archive: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p): field =
  if byte_in(archive, n, p + 3) >= 128 then field_too_large()
  else field_value(two_bytes(archive, n, p) + 65536 * two_bytes(archive, n, p + 2))

fn signature_at {l:agz}{n:nat | n <= TEXT_BYTES}{p:nat | p + 4 <= n}
  (archive: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, third: int, fourth: int): bool =
  byte_in(archive, n, p) = ZIP_SIGNATURE_FIRST && byte_in(archive, n, p + 1) = ZIP_SIGNATURE_SECOND
  && byte_in(archive, n, p + 2) = third && byte_in(archive, n, p + 3) = fourth

datavtype end_found(n:int) =
  | {p:nat | p + ZIP_END_SIZE <= n} end_at(n) of (int p)
  | end_none(n) of ()

(* The end record, searched back from p to lowest *)
fun end_search {l:agz}{n:nat | n <= TEXT_BYTES}{p:nat | p + ZIP_END_SIZE <= n}{lowest:nat | lowest <= p} .<p - lowest>.
  (archive: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, lowest: int lowest): end_found(n) =
  if signature_at(archive, n, p, ZIP_END_THIRD, ZIP_END_FOURTH) then end_at(p)
  else if p <= lowest then end_none()
  else end_search(archive, n, p - 1, lowest)

(* The scope of a member: the archive's name before `_<version>.bats`, the version being `\d[\d.]*(dev\d+)?` (the
   python's re.sub) *)
fun digits_dots_end {l:agz}{upto:nat | upto <= TEXT_BYTES}{p:nat | p <= upto} .<upto - p>.
  (store: !$A.arr(byte, l, TEXT_BYTES), p: int p, upto: int upto): [q:nat | p <= q; q <= upto] int q =
  if p >= upto then p
  else if is_digit(byte_in(store, TEXT_BYTES, p)) || byte_in(store, TEXT_BYTES, p) = BYTE_DOT then digits_dots_end(store, p + 1, upto)
  else p

fun all_digits {l:agz}{upto:nat | upto <= TEXT_BYTES}{p:nat | p <= upto} .<upto - p>.
  (store: !$A.arr(byte, l, TEXT_BYTES), p: int p, upto: int upto): bool =
  if p >= upto then true
  else if is_digit(byte_in(store, TEXT_BYTES, p)) then all_digits(store, p + 1, upto)
  else false

(* store[p, upto) is `[\d.]*(dev\d+)?` *)
fn version_rest {l:agz}{upto:nat | upto <= TEXT_BYTES}{p:nat | p <= upto} (store: !$A.arr(byte, l, TEXT_BYTES), p: int p, upto: int upto): bool = let
  val q = digits_dots_end(store, p, upto)
in
  if q >= upto then true
  else if q + 3 < upto then (if text_at(store, TEXT_BYTES, q, upto, "dev") then all_digits(store, q + 3, upto) else false)
  else false
end

(* The start of the leftmost `_<version>.bats` that ends the name store[at, upto), or upto *)
fun version_from {l:agz}{at:nat}{upto:nat | at <= upto; upto <= TEXT_BYTES}{p:nat | at <= p; p <= upto} .<upto - p>.
  (store: !$A.arr(byte, l, TEXT_BYTES), at: int at, p: int p, upto: int upto): [q:nat | at <= q; q <= upto] int q =
  if p + VERSION_SUFFIX_LEAST > upto then upto
  else if byte_in(store, TEXT_BYTES, p) = BYTE_UNDERSCORE && is_digit(byte_in(store, TEXT_BYTES, p + 1))
          && text_is(store, TEXT_BYTES, upto - BATS_SUFFIX_BYTES, upto, ".bats") && version_rest(store, p + 2, upto - BATS_SUFFIX_BYTES) then p
  else version_from(store, at, p + 1, upto)

(* The member named archive[name_at, name_upto), whose local header is at `header`, added to the sources with its
   label `<archive's name>:<member>`: false when it is not what a zip archive holds *)
fn add_member {l,la:agz}{n:nat | n <= TEXT_BYTES}{name_at:nat}{name_upto:nat | name_at <= name_upto; name_upto <= n}{size,header:nat}
  (store: !$A.arr(byte, l, TEXT_BYTES), sources: &sources >> sources, path: span, archive: !$A.arr(byte, la, TEXT_BYTES), n: int n,
   name_at: int name_at, name_upto: int name_upto, method: int, size: int size, header: int header): bool =
  if header + ZIP_LOCAL_SIZE > n then false
  else if ~signature_at(archive, n, header, ZIP_LOCAL_THIRD, ZIP_LOCAL_FOURTH) then false
  else if method != ZIP_METHOD_STORED && method != ZIP_METHOD_DEFLATED then false
  else let
    val data = header + ZIP_LOCAL_SIZE + two_bytes(archive, n, header + ZIP_LOCAL_NAME_LENGTH) + two_bytes(archive, n, header + ZIP_LOCAL_EXTRA_LENGTH)
  in
    if data + size > n then false
    else case+ keep_range(store, archive, n, name_at, name_upto) of
    | ~kept_none() => true
    | ~kept_span(file) => let
        val @(path_at, path_upto) = path
        val base_at = after_last_byte(store, TEXT_BYTES, path_at, path_upto, BYTE_SLASH)
        val made = new_path()
        val after_base = path_add_span(made, path_fits(0), store, @(base_at, path_upto))
        val after_colon = path_add_text(made, after_base, ":")
        val after_name = path_add_span(made, after_colon, store, file)
      in
        case+ after_name of
        | ~path_does_not_fit() => let
            val () = $A.free<byte>(made)
            val () = refuse_over(store, path, "the label of a member is longer than ", PATH_ROOM, " bytes")
          in true end
        | ~path_fits(label_upto) => let
            val kept = keep_path(store, made, label_upto)
            val () = $A.free<byte>(made)
          in
            case+ kept of
            | ~kept_none() => true
            | ~kept_span(label) => let
                val packing = (if method = ZIP_METHOD_STORED then packing_stored() else packing_deflated()): packing
                val scope_upto = version_from(store, base_at, base_at, path_upto)
                val names = @{label= label, scope= @(base_at, scope_upto), file= file}: source_names
                val place = @{data= data, size= size, packing= packing}: member
                val () = add_source(store, sources, node_member(names, path, place))
              in true end
          end
      end
  end

(* The entries of the central directory from p, `left` of them: false when one is not what a zip archive holds *)
fun directory_loop {l,la:agz}{n:nat | n <= TEXT_BYTES}{p:nat}{left:nat} .<left>.
  (store: !$A.arr(byte, l, TEXT_BYTES), sources: &sources >> sources, path: span, archive: !$A.arr(byte, la, TEXT_BYTES), n: int n,
   p: int p, left: int left): bool =
  if left <= 0 then true
  else if p + ZIP_ENTRY_SIZE > n then false
  else if ~signature_at(archive, n, p, ZIP_ENTRY_THIRD, ZIP_ENTRY_FOURTH) then false
  else let
    val name_at = p + ZIP_ENTRY_SIZE
    val name_upto = name_at + two_bytes(archive, n, p + ZIP_ENTRY_NAME_LENGTH)
    val next = name_upto + two_bytes(archive, n, p + ZIP_ENTRY_EXTRA_LENGTH) + two_bytes(archive, n, p + ZIP_ENTRY_COMMENT_LENGTH)
  in
    if name_upto > n then false
    else if ~(name_upto - name_at >= MEMBER_NAME_LEAST && text_at(archive, n, name_at, name_upto, "src/") && text_is(archive, n, name_upto - BATS_SUFFIX_BYTES, name_upto, ".bats"))
      then directory_loop(store, sources, path, archive, n, next, left - 1)
    else let
      val method = two_bytes(archive, n, p + ZIP_ENTRY_METHOD)
      val size = four_bytes(archive, n, p + ZIP_ENTRY_COMPRESSED)
      val header = four_bytes(archive, n, p + ZIP_ENTRY_LOCAL)
    in
      case+ size of
      | ~field_too_large() => let
          val () = (case+ header of ~field_value(_) => () | ~field_too_large() => ())
        in false end
      | ~field_value(size) =>
        (case+ header of
         | ~field_too_large() => false
         | ~field_value(header) =>
           if add_member(store, sources, path, archive, n, name_at, name_upto, method, size, header) then
             directory_loop(store, sources, path, archive, n, next, left - 1)
           else false)
    end
  end

datatype archive_answer =
  | archive_read of ()
  | archive_malformed of ()
  | archive_not of ()  (* no end record: it is not an archive *)

(* Where the search for the end record stops: ZIP_COMMENT_MOST before the last place it can be, or the start *)
fn search_floor {last:nat} (last: int last): [lowest:nat | lowest <= last] int lowest =
  if last > ZIP_COMMENT_MOST then last - ZIP_COMMENT_MOST else 0

fn read_archive {l,la:agz}{n:nat | n <= TEXT_BYTES}
  (store: !$A.arr(byte, l, TEXT_BYTES), sources: &sources >> sources, path: span, archive: !$A.arr(byte, la, TEXT_BYTES), n: int n): archive_answer =
  if n < ZIP_END_SIZE then archive_not()
  else let
    val last = n - ZIP_END_SIZE
    val lowest = search_floor(last)
  in
    case+ end_search(archive, n, last, lowest) of
    | ~end_none() => archive_not()
    | ~end_at(at) => let
        val entries = two_bytes(archive, n, at + ZIP_END_ENTRIES)
      in
        case+ four_bytes(archive, n, at + ZIP_END_DIRECTORY) of
        | ~field_too_large() => archive_malformed()
        | ~field_value(directory) =>
          if directory_loop(store, sources, path, archive, n, directory, entries) then archive_read() else archive_malformed()
      end
  end

(* ============================================================
   Reading a source
   ============================================================ *)

fun copy_stored_loop {l,lt:agz}{from:nat}{size:nat | from + size <= TEXT_BYTES}{i:nat | i <= size} .<size - i>.
  (archive: !$A.arr(byte, l, TEXT_BYTES), text: !$A.arr(byte, lt, TEXT_BYTES), from: int from, size: int size, i: int i): void =
  if i >= size then ()
  else let
    val () = $A.set<byte>(text, i, $A.get<byte>(archive, from + i))
  in copy_stored_loop(archive, text, from, size, i + 1) end

(* The member's bytes, from its archive (at the store's path) read again into `archive`, written to text *)
#pub fn read_member {l,lc,la,lt:agz} (store: !$A.arr(byte, l, TEXT_BYTES), path: span, place: member, chunk: !$A.arr(byte, lc, CHUNK_BYTES),
  archive: !$A.arr(byte, la, TEXT_BYTES), text: !$A.arr(byte, lt, TEXT_BYTES)): text_read

implement read_member (store, path, place, chunk, archive, text) =
  case+ read_text(store, path, chunk, archive) of
  | ~read_done(n) =>
    if place.data + place.size > n then read_unreadable()
    else (case+ place.packing of
      | packing_stored() => let
          val () = copy_stored_loop(archive, text, place.data, place.size, 0)
        in read_done(place.size) end
      | packing_deflated() =>
        if place.size <= 0 then read_unreadable()
        else (case+ inflate_member(archive, place.data, place.size, text) of
          | ~inflated_bytes(length) => read_done(length)
          | ~inflated_malformed() => read_unreadable()
          | ~inflated_too_large() => read_too_large()))
  | ~read_absent() => read_absent()
  | ~read_unreadable() => read_unreadable()
  | ~read_too_large() => read_too_large()

(* ============================================================
   A target: a directory, an archive or a file
   ============================================================ *)

fn ends_with_bats {l:agz}{k:nat | k < NAME_ARRAY} (name: !$A.arr(byte, l, NAME_ARRAY), k: int k): bool =
  if k < BATS_SUFFIX_BYTES then false
  else byte_in(name, k, k - BATS_SUFFIX_BYTES) = BYTE_DOT && byte_in(name, k, k - 4) = char2int0('b') && byte_in(name, k, k - 3) = char2int0('a')
    && byte_in(name, k, k - 2) = char2int0('t') && byte_in(name, k, k - 1) = char2int0('s')

fn name_is {l:agz}{k:nat | k < NAME_ARRAY}{length:nat} (name: !$A.arr(byte, l, NAME_ARRAY), k: int k, text: string length): bool =
  if k != g1u2i(string1_length(text)) then false
  else text_is_here(has_text_at(name, k, 0, text))

datatype walk_answer =
  | walked of ()
  | not_a_directory of ()

(* The directory at the store's path, walked for its `.bats` files with `depth` directories more to go down *)
fun walk {l:agz}{depth:nat} .<depth, 2, 0>.
  (store: !$A.arr(byte, l, TEXT_BYTES), sources: &sources >> sources, path: span, depth: int depth): walk_answer = let
  val made = new_path()
  val end_of_path = path_add_span(made, path_fits(0), store, path)
in
  case+ end_of_path of
  | ~path_does_not_fit() => let
      val () = $A.free<byte>(made)
    in not_a_directory() end
  | ~path_fits(_) =>
    (case+ read_directory(made) of
     | ~$R.err(_) => not_a_directory()
     | ~$R.ok(entries) =>
       if depth <= 0 then let
         val () = $F.entries_free(entries)
         val () = refuse_over(store, path, "a directory deeper than the walk goes (", WALK_DEPTH, " directories)")
       in walked() end
       else let
         val count = $F.entries_count(entries)
         val () = walk_entries(store, sources, path, entries, count, 0, depth)
         val () = $F.entries_free(entries)
       in walked() end)
end

and walk_entries {l:agz}{count:nat}{i:nat | i <= count}{depth:pos} .<depth, 1, count - i>.
  (store: !$A.arr(byte, l, TEXT_BYTES), sources: &sources >> sources, path: span, entries: !$F.entries(count), count: int count,
   i: int i, depth: int depth): void =
  if i >= count then ()
  else let
    val @(name, k) = entry_name(entries, i)
    val () = walk_child(store, sources, path, name, k, depth)
    val () = $A.free<byte>(name)
  in walk_entries(store, sources, path, entries, count, i + 1, depth) end

and walk_child {l,ln:agz}{k:nat | k < NAME_ARRAY}{depth:pos} .<depth, 0, 0>.
  (store: !$A.arr(byte, l, TEXT_BYTES), sources: &sources >> sources, path: span, name: !$A.arr(byte, ln, NAME_ARRAY), k: int k,
   depth: int depth): void =
  if is_dot_name(name, k) || name_is(name, k, "build") || name_is(name, k, ".git") then ()
  else let
  val mark = store_mark()
  val made = new_path()
  val after_dir = path_add_span(made, path_fits(0), store, path)
  val after_slash = path_add_text(made, after_dir, "/")
  val after_name = path_add_range(made, after_slash, name, k, 0, k)
in
  case+ after_name of
  | ~path_does_not_fit() => let
      val () = $A.free<byte>(made)
    in refuse_over(store, path, "it holds a path longer than ", PATH_ROOM, " bytes") end
  | ~path_fits(upto) =>
    (case+ keep_path(store, made, upto) of
     | ~kept_none() => $A.free<byte>(made)
     | ~kept_span(child) => let
         val () = $A.free<byte>(made)
       in
         case+ walk(store, sources, child, depth - 1) of
         | walked() => ()
         | not_a_directory() =>
           if ends_with_bats(name, k) then add_plain_source(store, sources, child) else store_rewind(mark)
       end)
end

(* The target at the store's path, its sources added: a directory, an archive or a file; a failure when there is
   nothing at the path *)
#pub fn add_target {l,lc,la:agz} (store: !$A.arr(byte, l, TEXT_BYTES), sources: &sources >> sources, path: span,
  chunk: !$A.arr(byte, lc, CHUNK_BYTES), archive: !$A.arr(byte, la, TEXT_BYTES)): void

implement add_target (store, sources, path, chunk, archive) =
  case+ walk(store, sources, path, WALK_DEPTH) of
  | walked() => ()
  | not_a_directory() =>
    (case+ read_text(store, path, chunk, archive) of
     | ~read_absent() => refuse(store, path, "it is not there")
     | ~read_too_large() => refuse_over(store, path, "it is larger than ", TEXT_BYTES, " bytes")
     | ~read_unreadable() => refuse(store, path, "it cannot be read")
     | ~read_done(n) =>
       (case+ read_archive(store, sources, path, archive, n) of
        | archive_read() => ()
        | archive_malformed() => refuse(store, path, "it is not an archive the audit reads (one disk, members stored or deflated, no ZIP64)")
        | archive_not() => add_plain_source(store, sources, path)))

(* ============================================================
   The lock: its packages, found in the repository
   ============================================================ *)

fun nonspace_end {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat | p <= upto} .<upto - p>.
  (lock: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto): [q:nat | p <= q; q <= upto] int q =
  if p >= upto then p
  else if is_space(byte_in(lock, n, p)) then p
  else nonspace_end(lock, n, p + 1, upto)

fun add_flat_loop {l,lb:agz}{n:nat | n <= TEXT_BYTES}{from:nat}{count:nat | from + count <= n}{p:nat | p + count <= PATH_ROOM}
  {i:nat | i <= count} .<count - i>.
  (path: !$A.arr(byte, l, PATH_ARRAY), lock: !$A.arr(byte, lb, TEXT_BYTES), n: int n, from: int from, count: int count, p: int p, i: int i): void =
  if i >= count then ()
  else let
    val byte = byte_in(lock, n, from + i)
    val () = $A.write_byte(path, p + i, $AR.low_byte(if byte = BYTE_SLASH then BYTE_UNDERSCORE else byte))
  in add_flat_loop(path, lock, n, from, count, p, i + 1) end

(* lock[from, upto) put at the end of the path with each `/` as `_` (a namespaced package's name as its file's) *)
fn path_add_flat {l,lb:agz}{n:nat | n <= TEXT_BYTES}{from:nat | from <= n}{upto:nat | from <= upto; upto <= n}
  (path: !$A.arr(byte, l, PATH_ARRAY), at: path_end, lock: !$A.arr(byte, lb, TEXT_BYTES), n: int n, from: int from, upto: int upto): path_end =
  case+ at of
  | ~path_does_not_fit() => path_does_not_fit()
  | ~path_fits(p) =>
    if p + (upto - from) > PATH_ROOM then path_does_not_fit()
    else let
      val () = add_flat_loop(path, lock, n, from, upto - from, p, 0)
    in path_fits(p + (upto - from)) end

(* An entry of the lock: the name lock[name_at, name_upto) (its first part up to its first `/`, its last part after
   its last `/`) and the version *)
typedef entry = [name_at,first_upto,last_at,name_upto,version_at,version_upto:nat |
  name_at <= first_upto; first_upto <= name_upto; name_at <= last_at; last_at <= name_upto; name_upto <= TEXT_BYTES;
  version_at <= version_upto; version_upto <= TEXT_BYTES]
  @{name_at= int name_at, first_upto= int first_upto, last_at= int last_at, name_upto= int name_upto,
    version_at= int version_at, version_upto= int version_upto}

datatype candidate =
  | candidate_flat of ()       (* <repository>/<flat>_<version>.bats *)
  | candidate_last of ()       (* <repository>/<last>/<last>_<version>.bats *)
  | candidate_namespace of ()  (* <repository>/<first>/<last>/<flat>_<version>.bats *)
  | candidate_last_flat of ()  (* <repository>/<last>/<flat>_<version>.bats *)

fn candidate_path {l,ll,lp:agz} (store: !$A.arr(byte, l, TEXT_BYTES), repository: span, lock: !$A.arr(byte, ll, TEXT_BYTES), entry: entry,
  which: candidate, path: !$A.arr(byte, lp, PATH_ARRAY)): path_end = let
  val start = path_add_text(path, path_add_span(path, path_fits(0), store, repository), "/")
  val middle = (case+ which of
    | candidate_flat() => path_add_flat(path, start, lock, TEXT_BYTES, entry.name_at, entry.name_upto)
    | candidate_last() => let
        val directory = path_add_text(path, path_add_range(path, start, lock, TEXT_BYTES, entry.last_at, entry.name_upto), "/")
      in path_add_range(path, directory, lock, TEXT_BYTES, entry.last_at, entry.name_upto) end
    | candidate_namespace() => let
        val first = path_add_text(path, path_add_range(path, start, lock, TEXT_BYTES, entry.name_at, entry.first_upto), "/")
        val last = path_add_text(path, path_add_range(path, first, lock, TEXT_BYTES, entry.last_at, entry.name_upto), "/")
      in path_add_flat(path, last, lock, TEXT_BYTES, entry.name_at, entry.name_upto) end
    | candidate_last_flat() => let
        val directory = path_add_text(path, path_add_range(path, start, lock, TEXT_BYTES, entry.last_at, entry.name_upto), "/")
      in path_add_flat(path, directory, lock, TEXT_BYTES, entry.name_at, entry.name_upto) end): path_end
  val version = path_add_range(path, path_add_text(path, middle, "_"), lock, TEXT_BYTES, entry.version_at, entry.version_upto)
in path_add_text(path, version, ".bats") end

datatype candidate_answer =
  | candidate_audited of ()
  | candidate_absent of ()
  | candidate_failed of ()  (* the store is full, which it has said *)

(* The candidate, audited as a target when there is something at its path; a path longer than PATH_ROOM is absent
   (longer than any path the system opens: the system's path limit) *)
fn try_candidate {l,ll,lc,la:agz} (store: !$A.arr(byte, l, TEXT_BYTES), sources: &sources >> sources, repository: span,
  lock: !$A.arr(byte, ll, TEXT_BYTES), entry: entry, which: candidate, chunk: !$A.arr(byte, lc, CHUNK_BYTES),
  archive: !$A.arr(byte, la, TEXT_BYTES)): candidate_answer = let
  val path = new_path()
  val end_of_path = candidate_path(store, repository, lock, entry, which, path)
in
  case+ end_of_path of
  | ~path_does_not_fit() => let
      val () = $A.free<byte>(path)
    in candidate_absent() end
  | ~path_fits(upto) => let
      val mark = store_mark()
      val kept = keep_path(store, path, upto)
      val () = $A.free<byte>(path)
    in
      case+ kept of
      | ~kept_none() => candidate_failed()
      | ~kept_span(candidate) =>
        if exists_span(store, candidate) then let
          val () = add_target(store, sources, candidate, chunk, archive)
        in candidate_audited() end
        else let
          val () = store_rewind(mark)
        in candidate_absent() end
    end
end

fn locate {l,ll,lc,la:agz} (store: !$A.arr(byte, l, TEXT_BYTES), sources: &sources >> sources, repository: span,
  lock: !$A.arr(byte, ll, TEXT_BYTES), entry: entry, chunk: !$A.arr(byte, lc, CHUNK_BYTES), archive: !$A.arr(byte, la, TEXT_BYTES)): void =
  case+ try_candidate(store, sources, repository, lock, entry, candidate_flat(), chunk, archive) of
  | candidate_absent() =>
    (case+ try_candidate(store, sources, repository, lock, entry, candidate_last(), chunk, archive) of
     | candidate_absent() =>
       (case+ try_candidate(store, sources, repository, lock, entry, candidate_namespace(), chunk, archive) of
        | candidate_absent() =>
          (case+ try_candidate(store, sources, repository, lock, entry, candidate_last_flat(), chunk, archive) of
           | candidate_absent() => let
               val () = print! ("# not in the repository: ")
               val () = print_span(lock, TEXT_BYTES, entry.name_at, entry.name_upto)
               val () = print! (" ")
               val () = print_span(lock, TEXT_BYTES, entry.version_at, entry.version_upto)
             in println! () end
           | candidate_audited() => ()
           | candidate_failed() => ())
        | candidate_audited() => ()
        | candidate_failed() => ())
     | candidate_audited() => ()
     | candidate_failed() => ())
  | candidate_audited() => ()
  | candidate_failed() => ()

fun lock_lines {l,ll,lc,la:agz}{n:nat | n <= TEXT_BYTES}{p:nat | p <= n} .<n - p>.
  (store: !$A.arr(byte, l, TEXT_BYTES), sources: &sources >> sources, repository: span, lock: !$A.arr(byte, ll, TEXT_BYTES), n: int n,
   p: int p, chunk: !$A.arr(byte, lc, CHUNK_BYTES), archive: !$A.arr(byte, la, TEXT_BYTES)): void = let
  val upto = line_end(lock, n, p)
  val name_at = skip_spaces(lock, n, p, upto)
  val name_upto = nonspace_end(lock, n, name_at, upto)
  val version_at = skip_spaces(lock, n, name_upto, upto)
  val version_upto = nonspace_end(lock, n, version_at, upto)
  val () = (if name_upto > name_at && version_upto > version_at then let
      val first_upto = find_byte(lock, n, name_at, name_upto, BYTE_SLASH)
      val last_at = after_last_byte(lock, n, name_at, name_upto, BYTE_SLASH)
      val entry = @{name_at= name_at, first_upto= first_upto, last_at= last_at, name_upto= name_upto,
                version_at= version_at, version_upto= version_upto}: entry
    in locate(store, sources, repository, lock, entry, chunk, archive) end
    else ())
in
  if upto >= n then () else lock_lines(store, sources, repository, lock, n, upto + 1, chunk, archive)
end

(* The repository's path without the slashes that end it (the python's Path) *)
fun repository_upto {l:agz}{at:nat}{upto:nat | at <= upto; upto <= TEXT_BYTES} .<upto - at>.
  (store: !$A.arr(byte, l, TEXT_BYTES), at: int at, upto: int upto): [q:nat | at <= q; q <= upto] int q =
  if upto - at <= 1 then upto
  else if byte_in(store, TEXT_BYTES, upto - 1) = BYTE_SLASH then repository_upto(store, at, upto - 1)
  else upto

(* The packages the lock at the store's path `lock_path` names, found in the repository at `repository`, audited as
   targets; `lock` holds the lock while they are *)
#pub fn add_lock {l,ll,lc,la:agz} (store: !$A.arr(byte, l, TEXT_BYTES), sources: &sources >> sources, lock_path: span, repository: span,
  lock: !$A.arr(byte, ll, TEXT_BYTES), chunk: !$A.arr(byte, lc, CHUNK_BYTES), archive: !$A.arr(byte, la, TEXT_BYTES)): void

implement add_lock (store, sources, lock_path, repository, lock, chunk, archive) =
  case+ read_text(store, lock_path, chunk, lock) of
  | ~read_done(n) => let
      val @(at, upto) = repository
      val trimmed = repository_upto(store, at, upto)
    in lock_lines(store, sources, @(at, trimmed), lock, n, 0, chunk, archive) end
  | ~read_too_large() => refuse_over(store, lock_path, "it is larger than ", TEXT_BYTES, " bytes")
  | ~read_absent() => refuse(store, lock_path, "it is not there")
  | ~read_unreadable() => refuse(store, lock_path, "it cannot be read")
