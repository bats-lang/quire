#target native

#include "share/atspre_staload.hats"

#use array as A
#use file as F
#use result as R
#use zip as Z

staload "lint_text.sats"
staload "proofs_text.sats"
staload "proofs_store.sats"
staload "archive_member.sats"
staload "lock_archive.sats"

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

#pub datavtype sources(int) =
  | sources_none(0) of ()
  | {n:nat} source_file(n + 1) of (source_names, span, sources(n))            (* and its path *)
  | {n:nat} source_member(n + 1) of (source_names, span, sources(n))  (* and its archive's path; its file is the member's name *)

#pub vtypedef sources = [n:nat] sources(n)

fun sources_free_loop {n:nat} .<n>. (sources: sources(n)): void =
  case+ sources of
  | ~sources_none() => ()
  | ~source_file(_, _, rest) => sources_free_loop(rest)
  | ~source_member(_, _, rest) => sources_free_loop(rest)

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
  | node_member of (source_names, span)

fn names_of (node: !source_node): source_names =
  case+ node of
  | node_file(names, _) => names
  | node_member(names, _) => names

fn node_onto {n:nat} (node: source_node, sources: sources(n)): sources(n + 1) =
  case+ node of
  | ~node_file(names, path) => source_file(names, path, sources)
  | ~node_member(names, archive) => source_member(names, archive, sources)

(* After every source whose label is not after the new one's, `label` *)
fun insert_loop {l:agz}{n:nat} .<n>. (store: !$A.arr(byte, l, TEXT_BYTES), sources: sources(n), node: source_node, label: span): sources(n + 1) =
  case+ sources of
  | ~sources_none() => node_onto(node, sources_none())
  | ~source_file(names, path, rest) =>
    (case+ order_spans(store, label, names.label) of
     | order_before() => node_onto(node, source_file(names, path, rest))
     | order_same() => source_file(names, path, insert_loop(store, rest, node, label))
     | order_after() => source_file(names, path, insert_loop(store, rest, node, label)))
  | ~source_member(names, archive, rest) =>
    (case+ order_spans(store, label, names.label) of
     | order_before() => node_onto(node, source_member(names, archive, rest))
     | order_same() => source_member(names, archive, insert_loop(store, rest, node, label))
     | order_after() => source_member(names, archive, insert_loop(store, rest, node, label)))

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
   An archive: its central directory, read by the zip package (archive_member's archive_listing, the python's zipfile)
   ============================================================ *)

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

(* The member named archive[name_at, name_upto) added to the sources with its label `<archive's name>:<member>` *)
fn add_member {l,la:agz}{n:nat | n <= TEXT_BYTES}{name_at:nat}{name_upto:nat | name_at <= name_upto; name_upto <= n}
  (store: !$A.arr(byte, l, TEXT_BYTES), sources: &sources >> sources, path: span, archive: !$A.arr(byte, la, TEXT_BYTES), n: int n,
   name_at: int name_at, name_upto: int name_upto): void =
  case+ keep_range(store, archive, n, name_at, name_upto) of
  | ~kept_none() => ()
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
        in refuse_over(store, path, "the label of a member is longer than ", PATH_ROOM, " bytes") end
      | ~path_fits(label_upto) => let
          val kept = keep_path(store, made, label_upto)
          val () = $A.free<byte>(made)
        in
          case+ kept of
          | ~kept_none() => ()
          | ~kept_span(label) => let
              val scope_upto = version_from(store, base_at, base_at, path_upto)
              val names = @{label= label, scope= @(base_at, scope_upto), file= file}: source_names
            in add_source(store, sources, node_member(names, path)) end
        end
    end

(* The entries of the directory (at c in the archive) whose names are `src/*.bats` added to the sources *)
fun entries_loop {l,la:agz}{n:nat | n <= TEXT_BYTES}{c:nat}{s:pos | c + s <= n}{k:nat} .<k>.
  (store: !$A.arr(byte, l, TEXT_BYTES), sources: &sources >> sources, path: span, archive: !$A.arr(byte, la, TEXT_BYTES), n: int n,
   c: int c, refs: $Z.zip_refs(n, s, k)): void =
  case+ refs of
  | ~$Z.zip_refs_nil() => ()
  | ~$Z.zip_refs_cons(_, _, _, _, no, nl, rest) => let
      val name_at = c + no
      val name_upto = name_at + nl
      val () = (if nl < MEMBER_NAME_LEAST then ()
                else if text_at(archive, n, name_at, name_upto, "src/")
                        && text_is(archive, n, name_upto - BATS_SUFFIX_BYTES, name_upto, ".bats")
                then add_member(store, sources, path, archive, n, name_at, name_upto)
                else ())
    in entries_loop(store, sources, path, archive, n, c, rest) end

datatype archive_answer =
  | archive_read of ()
  | archive_malformed of ()
  | archive_not of ()  (* no end record that names a directory: it is not an archive *)

fn read_archive {l,la:agz}{n:nat | n <= TEXT_BYTES}
  (store: !$A.arr(byte, l, TEXT_BYTES), sources: &sources >> sources, path: span, archive: !$A.arr(byte, la, TEXT_BYTES), n: int n): archive_answer =
  case+ archive_listing(archive, n) of
  | ~listing_entries(entries, c, _, refs) => let
      val () = $A.free<byte>(entries)
      val () = entries_loop(store, sources, path, archive, n, c, refs)
    in archive_read() end
  | ~listing_no_directory() => archive_not()
  | ~listing_malformed() => archive_malformed()
  | ~listing_too_large() => archive_malformed()

(* ============================================================
   Reading a source
   ============================================================ *)

fun copy_member_loop {l,lt:agz}{m:pos}{size:nat | size < m; size <= TEXT_BYTES}{i:nat | i <= size} .<size - i>.
  (member: !$A.arr(byte, l, m), text: !$A.arr(byte, lt, TEXT_BYTES), size: int size, i: int i): void =
  if i >= size then ()
  else let
    val () = $A.set<byte>(text, i, $A.get<byte>(member, i))
  in copy_member_loop(member, text, size, i + 1) end

fun copy_name_loop {l,lb:agz}{at:nat}{length:nat | at + length <= TEXT_BYTES}{i:nat | i <= length} .<length - i>.
  (store: !$A.arr(byte, l, TEXT_BYTES), at: int at, bytes: !$A.arr(byte, lb, length), length: int length, i: int i): void =
  if i >= length then ()
  else let
    val () = $A.set<byte>(bytes, i, $A.get<byte>(store, at + i))
  in copy_name_loop(store, at, bytes, length, i + 1) end

(* The member store[name] of the archive archive[0, n), found by archive_member_named, written to text *)
fn member_of_name {l,la,lt:agz}{n:nat | n <= TEXT_BYTES} (store: !$A.arr(byte, l, TEXT_BYTES), name: span,
  archive: !$A.arr(byte, la, TEXT_BYTES), n: int n, text: !$A.arr(byte, lt, TEXT_BYTES)): text_read = let
  val @(at, upto) = name
  val length = upto - at
in
  if length <= 0 then read_unreadable()
  else let
    val bytes = $A.alloc<byte>(length)
    val () = copy_name_loop(store, at, bytes, length, 0)
    val @(frozen, view) = $A.freeze<byte>(bytes)
    val member = archive_member_named(archive, n, view, length)
    val () = $A.drop<byte>(frozen, view)
    val () = $A.free<byte>($A.thaw<byte>(frozen))
  in
    case+ member of
    | ~member_ok(bytes, size) => let
        val () = copy_member_loop(bytes, text, size, 0)
        val () = $A.free<byte>(bytes)
      in read_done(size) end
    | ~member_missing() => read_unreadable()
    | ~member_malformed() => read_unreadable()
    | ~member_too_large() => read_too_large()
  end
end

(* The member's bytes, from its archive (at the store's path) read again into `archive`, written to text; the member
   is the one whose name is the source's file *)
#pub fn read_member {l,lc,la,lt:agz} (store: !$A.arr(byte, l, TEXT_BYTES), path: span, names: source_names, chunk: !$A.arr(byte, lc, CHUNK_BYTES),
  archive: !$A.arr(byte, la, TEXT_BYTES), text: !$A.arr(byte, lt, TEXT_BYTES)): text_read

implement read_member (store, path, names, chunk, archive, text) =
  case+ read_text(store, path, chunk, archive) of
  | ~read_done(n) => member_of_name(store, names.file, archive, n, text)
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
        | archive_malformed() => refuse(store, path, "it is not an archive the audit reads (a directory the zip package's cd_refs refuses, or larger than 1048576 bytes)")
        | archive_not() => add_plain_source(store, sources, path)))

(* ============================================================
   The lock: its packages, found in the repository
   ============================================================ *)

datatype candidate_answer =
  | candidate_audited of ()
  | candidate_absent of ()
  | candidate_failed of ()  (* the store is full, which it has said *)

(* The candidate, audited as a target when there is something at its path; a path longer than PATH_ROOM is absent
   (longer than any path the system opens: the system's path limit) *)
fn try_candidate {l,ll,lc,la:agz}{n:nat | n <= TEXT_BYTES} (store: !$A.arr(byte, l, TEXT_BYTES), sources: &sources >> sources, repository: span,
  lock: !$A.arr(byte, ll, TEXT_BYTES), n: int n, entry: lock_entry(n), which: archive_layout, chunk: !$A.arr(byte, lc, CHUNK_BYTES),
  archive: !$A.arr(byte, la, TEXT_BYTES)): candidate_answer = let
  val path = new_path()
  val start = path_add_text(path, path_add_span(path, path_fits(0), store, repository), "/")
  val end_of_path = lock_archive_path(path, start, lock, n, entry, which)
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

fn locate {l,ll,lc,la:agz}{n:nat | n <= TEXT_BYTES} (store: !$A.arr(byte, l, TEXT_BYTES), sources: &sources >> sources, repository: span,
  lock: !$A.arr(byte, ll, TEXT_BYTES), n: int n, entry: lock_entry(n), chunk: !$A.arr(byte, lc, CHUNK_BYTES), archive: !$A.arr(byte, la, TEXT_BYTES)): void =
  case+ try_candidate(store, sources, repository, lock, n, entry, layout_flat(), chunk, archive) of
  | candidate_absent() =>
    (case+ try_candidate(store, sources, repository, lock, n, entry, layout_last(), chunk, archive) of
     | candidate_absent() =>
       (case+ try_candidate(store, sources, repository, lock, n, entry, layout_namespace(), chunk, archive) of
        | candidate_absent() =>
          (case+ try_candidate(store, sources, repository, lock, n, entry, layout_last_flat(), chunk, archive) of
           | candidate_absent() => let
               val () = print! ("# not in the repository: ")
               val () = print_span(lock, n, entry.name_at, entry.name_upto)
               val () = print! (" ")
               val () = print_span(lock, n, entry.version_at, entry.version_upto)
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
  val () = (case+ lock_line_at(lock, n, p, upto) of
    | ~lock_line_entry(entry) => locate(store, sources, repository, lock, n, entry, chunk, archive)
    | ~lock_line_none() => ())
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
