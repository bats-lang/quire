#target native
(* w3c-epub-tests: writes reports/quire.json and reports/quire-w3c-epub-tests.md
   (quire#419; the Python script of quire#924 replaced).

   w3c-epub-tests report <clone of w3c/epub-tests> <its commit, 40 hex digits>
   w3c-epub-tests compare <survey directory of one project> <survey directory of the other> (quire#827)

   Run at the root of quire. The verdicts and the decisions (what the surveys of
   scripts/w3c-epub-tests-survey.mjs, -probe.mjs and -narration.mjs and the tests of
   e2e/w3c-epub-tests.spec.js show) are the data file reports/w3c-epub-tests-verdicts.tsv, one line each:
   `verdict<TAB>id<TAB>T, F or N<TAB>why` and `decision<TAB>id<TAB>text`. The clone gives each test's level
   (its package's belongs-to-collection) and the other reading systems' answers (epub33/reports and reports).
   Keyword: w3c report bounds. A file read whole is at most 524288 bytes (a longer one is an error, never a
   cut one), a clone has at most 1024 tests, and the names of the tests at most 524288 bytes together. *)

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use builder as B
#use env as E
#use file as F
#use json as J
#use result as R
#use xml-tree as X

(* ============================================================
   Bytes
   ============================================================ *)

fn _byte {l:agz}{n:pos}{i:nat | i < n} (b: !$A.borrow(byte, l, n), i: int i): int =
  byte2int0($A.read<byte>(b, i))

fn _stop (message: string): void = let
  val () = println! (message)
in exit_void(1) end

fun _find_byte {l:agz}{n:pos}{k:nat | k <= n}{i:nat | i <= k} .<k - i>.
  (b: !$A.borrow(byte, l, n), k: int k, i: int i, stop: int): [j:nat | i <= j; j <= k] int j =
  if i >= k then i
  else if _byte(b, i) = stop then i
  else _find_byte(b, k, i + 1, stop)

fun _lit_from {l:agz}{n:pos}{k:nat | k <= n}{i:nat | i <= k}{literal_len:nat}{m:nat | m <= literal_len} .<literal_len - m>.
  (b: !$A.borrow(byte, l, n), k: int k, i: int i, literal: string literal_len, literal_len: int literal_len, m: int m): bool =
  if m >= literal_len then true
  else if i >= k then false
  else if _byte(b, i) = char2int0(string_get_at(literal, m)) then _lit_from(b, k, i + 1, literal, literal_len, m + 1)
  else false

(* Whether b[i, k) begins with the literal *)
fn _lit_at {l:agz}{n:pos}{k:nat | k <= n}{i:nat | i <= k}{literal_len:nat}
  (b: !$A.borrow(byte, l, n), k: int k, i: int i, literal: string literal_len): bool =
  _lit_from(b, k, i, literal, g1u2i(string1_length(literal)), 0)

(* Whether b[i, k) is exactly the literal *)
fn _range_is {l:agz}{n:pos}{k:nat | k <= n}{i:nat | i <= k}{literal_len:nat}
  (b: !$A.borrow(byte, l, n), i: int i, k: int k, literal: string literal_len): bool =
  if k - i = g1u2i(string1_length(literal)) then _lit_from(b, k, i, literal, g1u2i(string1_length(literal)), 0) else false

(* Whether b[i, k) holds the literal anywhere *)
fun _range_has {l:agz}{n:pos}{k:nat | k <= n}{i:nat | i <= k}{literal_len:nat} .<k - i>.
  (b: !$A.borrow(byte, l, n), k: int k, i: int i, literal: string literal_len): bool =
  if i >= k then false
  else if _lit_from(b, k, i, literal, g1u2i(string1_length(literal)), 0) then true
  else _range_has(b, k, i + 1, literal)

fun _range_eq {l,other_loc:agz}{n,other_size:pos}{i,k:nat | i <= k; k <= n}{j:nat | j + (k - i) <= other_size} .<k - i>.
  (left: !$A.borrow(byte, l, n), i: int i, k: int k,
   right: !$A.borrow(byte, other_loc, other_size), j: int j): bool =
  if i >= k then true
  else if _byte(left, i) = _byte(right, j) then _range_eq(left, i + 1, k, right, j + 1)
  else false

fn _lower (c: int): int = if c >= 65 && c <= 90 then c + 32 else c

(* b[i, k) is the literal, whatever the case of b *)
fun _lower_from {l:agz}{n:pos}{k:nat | k <= n}{i:nat | i <= k}{literal_len:nat}{m:nat | m <= literal_len} .<literal_len - m>.
  (b: !$A.borrow(byte, l, n), k: int k, i: int i, literal: string literal_len, literal_len: int literal_len, m: int m): bool =
  if m >= literal_len then i = k
  else if i >= k then false
  else if _lower(_byte(b, i)) = char2int0(string_get_at(literal, m)) then _lower_from(b, k, i + 1, literal, literal_len, m + 1)
  else false

fn _is_space (c: int): bool = c = 32 || c = 9 || c = 10 || c = 13

fun _trim_front {l:agz}{n:pos}{k:nat | k <= n}{i:nat | i <= k} .<k - i>.
  (b: !$A.borrow(byte, l, n), k: int k, i: int i): [j:nat | i <= j; j <= k] int j =
  if i >= k then i else if _is_space(_byte(b, i)) then _trim_front(b, k, i + 1) else i

fun _trim_back {l:agz}{n:pos}{k:nat | k <= n}{i:nat | i <= k} .<k - i>.
  (b: !$A.borrow(byte, l, n), k: int k, i: int i): [j:nat | i <= j; j <= k] int j =
  if k <= i then k else if _is_space(_byte(b, k - 1)) then _trim_back(b, k - 1, i) else k

(* ============================================================
   Files
   ============================================================ *)

(* The bytes b[i, k) copied into the array a at the places 0 ... k - i *)
fun _copy_into {l,other_loc:agz}{n:pos}{m:nat | m <= n}{capacity:pos | m <= capacity}{i:nat | i <= m} .<m - i>.
  (p: !$A.borrow(byte, l, n), m: int m, destination: !$A.arr(byte, other_loc, capacity), i: int i): void =
  if i >= m then ()
  else let
    val () = $A.set<byte>(destination, i, $A.read<byte>(p, i))
  in _copy_into(p, m, destination, i + 1) end

(* The text p[0, m) as an array of its own length and a zero, which file_open and the directory calls take *)
fn _path_array {l:agz}{m:nat | m < 524288} (p: !$A.borrow(byte, l, 524288), m: int m): [l2:agz] $A.arr(byte, l2, m + 1) = let
  val exact = $A.alloc<byte>(m + 1)
  val () = _copy_into(p, m, exact, 0)
in exact end


(* b[i, k) appended to the builder *)
fun _put_arr_range {l:agz}{n:pos}{i,k:nat | i <= k; k <= n}{m:nat | m + (k - i) <= 524288} .<k - i>.
  (b: !$A.borrow(byte, l, n), i: int i, k: int k, out: !$B.builder(m) >> $B.builder(m + (k - i))): void =
  if i >= k then ()
  else let
    val () = $B.put_char(out, $AR.low_byte(_byte(b, i)))
  in _put_arr_range(b, i + 1, k, out) end

(* The rest of an open file read into out; false when it did not fit or a read failed (nothing is cut) *)
fun _drain {m:nat | m <= 524288} .<524288 - m>.
  (fd: !$F.fd, out: !$B.builder(m) >> $B.builder_v): bool = let
  val chunk = $A.alloc<byte>(4096)
in
  case+ $F.file_read(fd, chunk, 4096) of
  | ~$R.err(_) => let val () = $A.free<byte>(chunk) in false end
  | ~$R.ok(k) =>
    if k <= 0 then let val () = $A.free<byte>(chunk) in true end
    else if $B.length(out) + k > 524288 then let val () = $A.free<byte>(chunk) in false end
    else let
      val @(frozen, view) = $A.freeze<byte>(chunk)
      val () = _put_arr_range(view, 0, k, out)
      val () = $A.drop<byte>(frozen, view)
      val () = $A.free<byte>($A.thaw<byte>(frozen))
    in _drain(fd, out) end
end

fn _open_read {l:agz}{m:nat | m < 524288}
  (p: !$A.borrow(byte, l, 524288), m: int m): $R.result($F.fd, $F.io_error) = let
  val exact = _path_array(p, m)
  val @(frozen, view) = $A.freeze<byte>(exact)
  val opened = $F.file_open(view, m + 1, $F.ReadOnly(), $F.OpenExisting(), 0)
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in opened end

fn _read_into {l:agz}{m:nat | m < 524288}
  (p: !$A.borrow(byte, l, 524288), m: int m, out: !$B.builder(0) >> $B.builder_v): bool =
  case+ _open_read(p, m) of
  | ~$R.err(_) => false
  | ~$R.ok(fd) => let
      val whole = _drain(fd, out)
      val () = $R.discard<int><$F.io_error>($F.file_close(fd))
    in whole end

(* A file's bytes: whether it was read whole, the array of 524288 bytes that holds them and their count *)
vtypedef read_result = [l:agz][k:nat | k <= 524288] @(bool, $A.arr(byte, l, 524288), int k)

fn _read_path {l:agz}{m:nat | m < 524288} (p: !$A.borrow(byte, l, 524288), m: int m): read_result = let
  var out : $B.builder(0) = $B.create()
  val whole = _read_into(p, m, out)
  val @(a, k) = $B.to_arr(out)
in @(whole, a, k) end

fn _read_literal {pn:nat | pn < 4096} (path: string pn): read_result = let
  var b : $B.builder(0) = $B.create()
  val () = $B.bput(b, path)
  val @(a, m) = $B.to_arr(b)
  val @(frozen, view) = $A.freeze<byte>(a)
  val read = _read_path(view, m)
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in read end

(* The first k bytes of an array of 524288 as an array of k *)
fn _exact {l:agz}{k:pos | k <= 524288} (a: !$A.borrow(byte, l, 524288), k: int k): [l2:agz] $A.arr(byte, l2, k) = let
  val exact = $A.alloc<byte>(k)
  val () = _copy_into(a, k, exact, 0)
in exact end

(* ---- writing ---- *)

fun _write_chunks {n:nat} .<n>.
  (fd: !$F.fd, chunks: $B.rope_sized_list(n)): bool =
  case+ chunks of
  | ~$B.rope_sized_nil() => true
  | ~$B.rope_sized_cons(chunk, used, rest) => let
      val @(frozen, view) = $A.freeze<byte>(chunk)
      val written = (if used <= 0 then true else let
          val exact = $A.alloc<byte>(used)
          val () = _copy_into(view, used, exact, 0)
          val @(exact_frozen, exact_view) = $A.freeze<byte>(exact)
          val result = $F.file_write(fd, exact_view, used)
          val () = $A.drop<byte>(exact_frozen, exact_view)
          val () = $A.free<byte>($A.thaw<byte>(exact_frozen))
        in (case+ result of | ~$R.ok(_) => true | ~$R.err(_) => false) end): bool
      val () = $A.drop<byte>(frozen, view)
      val () = $A.free<byte>($A.thaw<byte>(frozen))
      val rest_written = _write_chunks(fd, rest)
    in written && rest_written end

(* The rope written to the file at path, made or emptied first: whether it was written whole *)
fn _write_rope {pn:nat | pn < 4096} (path: string pn, text: $B.sized_rope): bool = let
  var b : $B.builder(0) = $B.create()
  val () = $B.bput(b, path)
  val @(a, m) = $B.to_arr(b)
  val @(frozen, view) = $A.freeze<byte>(a)
  val exact = _path_array(view, m)
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
  val @(exact_frozen, exact_view) = $A.freeze<byte>(exact)
  val opened = $F.file_open(exact_view, m + 1, $F.WriteOnly(), $F.CreateOrTruncate(), 420)
  val () = $A.drop<byte>(exact_frozen, exact_view)
  val () = $A.free<byte>($A.thaw<byte>(exact_frozen))
in
  case+ opened of
  | ~$R.err(_) => let val () = $B.rope_sized_list_free($B.sized_rope_chunks(text)) in false end
  | ~$R.ok(fd) => let
      val written = _write_chunks(fd, $B.sized_rope_chunks(text))
      val closed = $F.file_close(fd)
    in (case+ closed of | ~$R.ok(_) => written | ~$R.err(_) => false) end
end


(* ============================================================
   The tests: names, and a table of nine numbers each (keyword: w3c report table)
   ============================================================ *)

(* A test's row of the table: where its name is in the names text, its level (0 must, 1 should, 2 may, 3 deprecated,
   4 any other), its verdict (0 false, 1 true, 2 n/a, ~1 none), where its why is in the verdicts text, how many
   reading systems pass it and answer, and whether the e2e spec covers it. The table holds Int, whose value the
   type does not know: a value used as an index is read back by _range, which says what its type needs. *)
macdef FIELD_NAME_START = 0
macdef FIELD_NAME_STOP = 1
macdef FIELD_LEVEL = 2
macdef FIELD_VERDICT = 3
macdef FIELD_WHY_START = 4
macdef FIELD_WHY_STOP = 5
macdef FIELD_PASSED = 6
macdef FIELD_ANSWERED = 7
macdef FIELD_COVERED = 8

fn _field {lt:agz}{i:nat | i < 1024}{f:nat | f < 9}
  (table: !$A.arr(Int, lt, 9216), i: int i, f: int f): Int = $A.get<Int>(table, i * 9 + f)

fn _set_field {lt:agz}{i:nat | i < 1024}{f:nat | f < 9}
  (table: !$A.arr(Int, lt, 9216), i: int i, f: int f, v: Int): void = $A.set<Int>(table, i * 9 + f, v)

(* The two numbers of fields f and f + 1 as a range of a 524288-byte text: what the writer stored is always one, the
   answer for anything else is the empty range *)
fn _range {lt:agz}{i:nat | i < 1024}{f:nat | f < 8}
  (table: !$A.arr(Int, lt, 9216), i: int i, f: int f): [a,b:nat | a <= b; b <= 524288] @(int a, int b) = let
  val a = _field(table, i, f)
  val b = _field(table, i, f + 1)
in
  if a >= 0 then (if a <= b then (if b <= 524288 then @(a, b) else @(0, 0)) else @(0, 0)) else @(0, 0)
end

(* The index of the test named b[i, k), or ~1 *)
fun _find_test {lt,ln,lb:agz}{nb:pos}{c:nat | c <= 1024}{j:nat | j <= c}{i,k:nat | i <= k; k <= nb} .<c - j>.
  (table: !$A.arr(Int, lt, 9216), names: !$A.borrow(byte, ln, 524288), count: int c, j: int j,
   b: !$A.borrow(byte, lb, nb), i: int i, k: int k): [r:int | r < c] int r =
  if j >= count then ~1
  else let
    val @(ns, ne) = _range(table, j, 0)
  in
    if ne - ns = k - i then
      (if _range_eq(names, ns, ne, b, i) then j else _find_test(table, names, count, j + 1, b, i, k))
    else _find_test(table, names, count, j + 1, b, i, k)
  end

(* ---- the tests of the clone ---- *)

(* A path of at most 100000 bytes, in the array of 524288 that a builder gives *)
vtypedef path_text = [l:agz][k:nat | k < 100000] @($A.arr(byte, l, 524288), int k)

(* dir, a slash, the bytes name[ns, ne) and the tail *)
fn _child_path {ld,ln:agz}{nd,nn:pos}{dl:nat | dl < 50000; dl <= nd}{ns,ne:nat | ns <= ne; ne <= nn; ne - ns <= 1100}{tl:nat | tl <= 100}
  (dir: !$A.borrow(byte, ld, nd), dl: int dl, name: !$A.borrow(byte, ln, nn), ns: int ns, ne: int ne, tail: string tl): path_text = let
  var b : $B.builder(0) = $B.create()
  val () = _put_arr_range(dir, 0, dl, b)
  val () = $B.put_char(b, 47)
  val () = _put_arr_range(name, ns, ne, b)
  val () = $B.bput(b, tail)
  val @(a, k) = $B.to_arr(b)
in @(a, k) end

fn _directory_of {l:agz}{m:nat | m < 524288}
  (p: !$A.borrow(byte, l, 524288), m: int m): $R.result([k:nat] $F.entries(k), $F.io_error) = let
  val exact = _path_array(p, m)
  val @(frozen, view) = $A.freeze<byte>(exact)
  val entries = $F.dir_read(view, m + 1)
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in entries end

(* Whether the path is a directory: the published file package has no file_info, and a directory is what dir_read opens *)
fn _is_directory {l:agz}{m:nat | m < 524288} (p: !$A.borrow(byte, l, 524288), m: int m): bool =
  case+ _directory_of(p, m) of
  | ~$R.ok(entries) => let val () = $F.entries_free(entries) in true end
  | ~$R.err(_) => false

(* The name b[0, k) of an entry that is a test of the suite, as Python's listing of it: no . or .., nothing that starts with xx- *)
fn _is_test_name {l:agz}{n:pos}{k:nat | k <= n} (b: !$A.borrow(byte, l, n), k: int k): bool =
  if _range_is(b, 0, k, ".") then false
  else if _range_is(b, 0, k, "..") then false
  else if _lit_at(b, k, 0, "xx-") then false
  else true

(* The directories of tests_dir that are tests, in the order of the listing (by name), their names added to names
   and their name ranges to the table: how many *)
fun _discover {n:nat}{i:nat | i <= n}{c:nat | c <= 1024}{ld,lt:agz}{dl:nat | dl < 50000}{m:nat | m <= 524288} .<n - i>.
  (entries: !$F.entries(n), n: int n, i: int i, tests_dir: !$A.borrow(byte, ld, 524288), dl: int dl,
   table: !$A.arr(Int, lt, 9216), names: !$B.builder(m) >> $B.builder_v, count: int c): [c2:nat | c2 <= 1024] int c2 =
  if i >= n then count
  else let
    val name_buffer = $A.alloc<byte>(1024)
    val k = $F.entries_name(entries, i, name_buffer, 1024)
    val @(name_frozen, name_view) = $A.freeze<byte>(name_buffer)
    val is_test = (if _is_test_name(name_view, k) then let
        val @(path, path_len) = _child_path(tests_dir, dl, name_view, 0, k, "")
        val @(path_frozen, path_view) = $A.freeze<byte>(path)
        val directory = _is_directory(path_view, path_len)
        val () = $A.drop<byte>(path_frozen, path_view)
        val () = $A.free<byte>($A.thaw<byte>(path_frozen))
      in directory end else false): bool
    val start = $B.length(names)
  in
    if is_test then
      (if count >= 1024 then let
          val () = $A.drop<byte>(name_frozen, name_view)
          val () = $A.free<byte>($A.thaw<byte>(name_frozen))
          val () = _stop("w3c-epub-tests: the clone has more than 1024 tests")
        in count end
       else if start + k > 524288 then let
          val () = $A.drop<byte>(name_frozen, name_view)
          val () = $A.free<byte>($A.thaw<byte>(name_frozen))
          val () = _stop("w3c-epub-tests: the names of the tests are more than 524288 bytes")
        in count end
       else let
          val () = _put_arr_range(name_view, 0, k, names)
          val () = _set_field(table, count, FIELD_NAME_START, start)
          val () = _set_field(table, count, FIELD_NAME_STOP, start + k)
          val () = _set_field(table, count, FIELD_VERDICT, ~1)
          val () = $A.drop<byte>(name_frozen, name_view)
          val () = $A.free<byte>($A.thaw<byte>(name_frozen))
        in _discover(entries, n, i + 1, tests_dir, dl, table, names, count + 1) end)
    else let
      val () = $A.drop<byte>(name_frozen, name_view)
      val () = $A.free<byte>($A.thaw<byte>(name_frozen))
    in _discover(entries, n, i + 1, tests_dir, dl, table, names, count) end
  end


(* ============================================================
   The package of a test: its container.xml, its package document and its level
   ============================================================ *)

(* The value of the attribute named literal in attrs, as its span: found, where and how long (as the text of the file, with
   its entities as they are written) *)
fun _attribute_value {l:agz}{n:pos}{size:nat}{literal_len:nat} .<size>.
  (data: !$A.borrow(byte, l, n), attrs: !$X.xml_attr_list(n, size), literal: string literal_len)
  : [o,k:nat | o + k <= n] @(bool, int o, int k) =
  case+ attrs of
  | $X.xml_attrs_nil() => @(false, 0, 0)
  | $X.xml_attrs_cons(name_offset, name_len, value_offset, value_len, rest) =>
    if _range_is(data, name_offset, name_offset + name_len, literal) then @(true, value_offset, value_len)
    else _attribute_value(data, rest, literal)

(* The full-path of the first rootfile element, wherever it is (Python's first of the tree in document order) *)
fun _rootfile_in {l:agz}{n:pos}{size:nat} .<size>.
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size)): [o,k:nat | o + k <= n] @(bool, int o, int k) =
  case+ nodes of
  | $X.xml_nodes_nil() => @(false, 0, 0)
  | $X.xml_nodes_cons(node, rest) => let
      val found = (case+ node of
        | $X.xml_text(_, _) => @(false, 0, 0)
        | $X.xml_element(name_offset, name_len, attrs, children) => let
            val own = (if _range_is(data, name_offset, name_offset + name_len, "rootfile")
              then _attribute_value(data, attrs, "full-path") else @(false, 0, 0)): [o,k:nat | o + k <= n] @(bool, int o, int k)
            val @(own_found, _, _) = own
          in if own_found then own else _rootfile_in(data, children) end): [o,k:nat | o + k <= n] @(bool, int o, int k)
      val @(was_found, _, _) = found
    in if was_found then found else _rootfile_in(data, rest) end

(* The level a meta element's text names: 0 must, 1 should, 2 may, 3 deprecated, 4 anything else (stripped, lower case) *)
fn _level_of_text {l:agz}{n:pos}{k:nat | k <= n}{i:nat | i <= k} (data: !$A.borrow(byte, l, n), i: int i, k: int k): Int = let
  val a = _trim_front(data, k, i)
  val b = _trim_back(data, k, a)
in
  if _lower_from(data, b, a, "must", 4, 0) then 0
  else if _lower_from(data, b, a, "should", 6, 0) then 1
  else if _lower_from(data, b, a, "may", 3, 0) then 2
  else if _lower_from(data, b, a, "deprecated", 10, 0) then 3
  else 4
end

(* The text a meta element begins with, as a level (its text is what comes before its first child element) *)
fn _meta_level {l:agz}{n:pos}{size:nat} (data: !$A.borrow(byte, l, n), children: !$X.xml_node_list(n, size)): Int =
  case+ children of
  | $X.xml_nodes_nil() => 4
  | $X.xml_nodes_cons(first, _) =>
    (case+ first of
     | $X.xml_text(offset, length) => _level_of_text(data, offset, offset + length)
     | $X.xml_element(_, _, _, _) => 4)

(* The level the last belongs-to-collection meta of the package document names, 0 (must) when it has none *)
fun _level_in {l:agz}{n:pos}{size:nat} .<size>.
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), level: Int): Int =
  case+ nodes of
  | $X.xml_nodes_nil() => level
  | $X.xml_nodes_cons(node, rest) => let
      val after_node = (case+ node of
        | $X.xml_text(_, _) => level
        | $X.xml_element(name_offset, name_len, attrs, children) => let
            val own = (if _range_is(data, name_offset, name_offset + name_len, "meta") then let
                val @(has_property, value_offset, value_len) = _attribute_value(data, attrs, "property")
              in if has_property then
                  (if _range_is(data, value_offset, value_offset + value_len, "belongs-to-collection")
                   then _meta_level(data, children) else level)
                 else level end
              else level): Int
          in _level_in(data, children, own) end): Int
    in _level_in(data, rest, after_node) end

(* dir, a slash, the bytes names[ns, ne), a slash and the full-path container[o, o + k) *)
fn _opf_path {ld,ln,lc:agz}{nd,nn,nc:pos}{dl:nat | dl < 50000; dl <= nd}{ns,ne:nat | ns <= ne; ne <= nn; ne - ns <= 1100}{o,k:nat | o + k <= nc; k <= 1000}
  (tests_dir: !$A.borrow(byte, ld, nd), dl: int dl, names: !$A.borrow(byte, ln, nn), ns: int ns, ne: int ne,
   container: !$A.borrow(byte, lc, nc), o: int o, k: int k): path_text = let
  var b : $B.builder(0) = $B.create()
  val () = _put_arr_range(tests_dir, 0, dl, b)
  val () = $B.put_char(b, 47)
  val () = _put_arr_range(names, ns, ne, b)
  val () = $B.put_char(b, 47)
  val () = _put_arr_range(container, o, o + k, b)
  val @(a, kept) = $B.to_arr(b)
in @(a, kept) end

(* The level of the package document at p[0, pl): it is read, parsed, and read for its meta elements *)
fn _level_of_package {l:agz}{pl:nat | pl < 524288} (p: !$A.borrow(byte, l, 524288), pl: int pl): Int = let
  val @(whole, bytes, length) = _read_path(p, pl)
  val @(frozen, view) = $A.freeze<byte>(bytes)
  val () = (if whole then () else _stop("w3c-epub-tests: a package document could not be read whole"))
  val level =
    (if length > 0 then let
        val exact = _exact(view, length)
        val @(exact_frozen, exact_view) = $A.freeze<byte>(exact)
        val nodes = $X.parse_document(exact_view, length)
        val level = _level_in(exact_view, nodes, 0)
        val () = $X.free_nodes(nodes)
        val () = $A.drop<byte>(exact_frozen, exact_view)
        val () = $A.free<byte>($A.thaw<byte>(exact_frozen))
      in level end
     else let val () = _stop("w3c-epub-tests: a package document is empty") in 0 end): Int
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in level end

(* The level of the test named names[ns, ne): the package document its container.xml names first *)
fn _level_of_test {lt,ln:agz}{dl:nat | dl < 50000}{ns,ne:nat | ns <= ne; ne <= 524288; ne - ns <= 1100}
  (tests_dir: !$A.borrow(byte, lt, 524288), dl: int dl, names: !$A.borrow(byte, ln, 524288), ns: int ns, ne: int ne): Int = let
  val @(container_path, container_len) = _child_path(tests_dir, dl, names, ns, ne, "/META-INF/container.xml")
  val @(path_frozen, path_view) = $A.freeze<byte>(container_path)
  val @(whole, bytes, length) = _read_path(path_view, container_len)
  val () = $A.drop<byte>(path_frozen, path_view)
  val () = $A.free<byte>($A.thaw<byte>(path_frozen))
  val @(frozen, view) = $A.freeze<byte>(bytes)
  val () = (if whole then () else _stop("w3c-epub-tests: a container.xml could not be read whole"))
  val level =
    (if length > 0 then let
        val exact = _exact(view, length)
        val @(exact_frozen, exact_view) = $A.freeze<byte>(exact)
        val nodes = $X.parse_document(exact_view, length)
        val @(found, o, k) = _rootfile_in(exact_view, nodes)
        val level =
          (if found then (if k <= 1000 then let
              val @(opf, opf_len) = _opf_path(tests_dir, dl, names, ns, ne, exact_view, o, k)
              val @(opf_frozen, opf_view) = $A.freeze<byte>(opf)
              val level = _level_of_package(opf_view, opf_len)
              val () = $A.drop<byte>(opf_frozen, opf_view)
              val () = $A.free<byte>($A.thaw<byte>(opf_frozen))
            in level end
             else let val () = _stop("w3c-epub-tests: a container.xml names a package document of more than 1000 bytes") in 0 end)
           else let val () = _stop("w3c-epub-tests: a container.xml names no package document") in 0 end): Int
        val () = $X.free_nodes(nodes)
        val () = $A.drop<byte>(exact_frozen, exact_view)
        val () = $A.free<byte>($A.thaw<byte>(exact_frozen))
      in level end
     else let val () = _stop("w3c-epub-tests: a container.xml is empty") in 0 end): Int
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in level end

(* The level of each of the tests, in the table *)
fun _levels {lt,ld,ln:agz}{c:nat | c <= 1024}{i:nat | i <= c}{dl:nat | dl < 50000} .<c - i>.
  (table: !$A.arr(Int, lt, 9216), tests_dir: !$A.borrow(byte, ld, 524288), dl: int dl,
   names: !$A.borrow(byte, ln, 524288), count: int c, i: int i): void =
  if i >= count then ()
  else let
    val @(ns, ne) = _range(table, i, FIELD_NAME_START)
  in
    if ne - ns <= 1100 then let
      val level = _level_of_test(tests_dir, dl, names, ns, ne)
      val () = _set_field(table, i, FIELD_LEVEL, level)
    in _levels(table, tests_dir, dl, names, count, i + 1) end
    else let val () = _stop("w3c-epub-tests: a test's name is longer than 1100 bytes") in () end
  end


(* ============================================================
   The verdicts and the decisions (the data file)
   ============================================================ *)

(* The place after the literal when b[i, k) begins with it, else ~1 *)
fn _lit_step {l:agz}{n:pos}{k:nat | k <= n}{i:nat | i <= k}{literal_len:nat}
  (b: !$A.borrow(byte, l, n), k: int k, i: int i, literal: string literal_len)
  : [after:int | after < 0 || (after == i + literal_len && after <= k)] int after = let
  val literal_len = g1u2i(string1_length(literal))
in
  if i + literal_len <= k then (if _lit_from(b, k, i, literal, literal_len, 0) then i + literal_len else ~1) else ~1
end

(* The first line of data that begins with the leading text and then the name names[ns, ne) and a tab: the place after
   that tab and where the line ends; the place is ~1 when no line does *)
fun _entry_find {ld,ln:agz}{dl:nat | dl <= 524288}{ns,ne:nat | ns <= ne; ne <= 524288}{leading_len:nat}{at:nat | at <= dl} .<dl - at, 1>.
  (data: !$A.borrow(byte, ld, 524288), dl: int dl, names: !$A.borrow(byte, ln, 524288), ns: int ns, ne: int ne,
   leading: string leading_len, at: int at): [r:int][e:nat | r <= e; e <= dl] @(int r, int e) = let
  val line_end = _find_byte(data, dl, at, 10)
  val after = _lit_step(data, line_end, at, leading)
in
  if after >= 0 then
    (if after + (ne - ns) < line_end then
      (if _range_eq(names, ns, ne, data, after) then
        (if _byte(data, after + (ne - ns)) = 9 then @(after + (ne - ns) + 1, line_end)
         else _entry_after(data, dl, names, ns, ne, leading, at, line_end))
       else _entry_after(data, dl, names, ns, ne, leading, at, line_end))
     else _entry_after(data, dl, names, ns, ne, leading, at, line_end))
  else _entry_after(data, dl, names, ns, ne, leading, at, line_end)
end

(* The search goes on at the next line, when there is one *)
and _entry_after {ld,ln:agz}{dl:nat | dl <= 524288}{ns,ne:nat | ns <= ne; ne <= 524288}{leading_len:nat}{at:nat | at <= dl}{line_end:nat | at <= line_end; line_end <= dl} .<dl - at, 0>.
  (data: !$A.borrow(byte, ld, 524288), dl: int dl, names: !$A.borrow(byte, ln, 524288), ns: int ns, ne: int ne,
   leading: string leading_len, at: int at, line_end: int line_end): [r:int][e:nat | r <= e; e <= dl] @(int r, int e) =
  if line_end >= dl then @(~1, 0)
  else _entry_find(data, dl, names, ns, ne, leading, line_end + 1)

fn _print_range {l:agz}{n:pos}{i,k:nat | i <= k; k <= n} (b: !$A.borrow(byte, l, n), i: int i, k: int k): void = let
  fun loop {l:agz}{n:pos}{i,k:nat | i <= k; k <= n} .<k - i>. (b: !$A.borrow(byte, l, n), i: int i, k: int k): void =
    if i >= k then ()
    else let val () = print_char(int2char0(_byte(b, i))) in loop(b, i + 1, k) end
in loop(b, i, k) end

(* Each test's verdict and why into the table; a test with none stops the run *)
fun _verdicts {lt,ld,ln:agz}{c:nat | c <= 1024}{j:nat | j <= c}{dl:nat | dl <= 524288} .<c - j>.
  (table: !$A.arr(Int, lt, 9216), data: !$A.borrow(byte, ld, 524288), dl: int dl,
   names: !$A.borrow(byte, ln, 524288), count: int c, j: int j): void =
  if j >= count then ()
  else let
    val @(ns, ne) = _range(table, j, FIELD_NAME_START)
    val @(rest, line_end) = _entry_find(data, dl, names, ns, ne, "verdict\t", 0)
  in
    if rest >= 0 then
      (if rest + 2 <= line_end then let
          val code = _byte(data, rest)
          val verdict = (if code = 84 then 1 else if code = 70 then 0 else if code = 78 then 2 else let
              val () = _stop("w3c-epub-tests: a verdict is neither T, F nor N")
            in ~1 end): Int
          val () = _set_field(table, j, FIELD_VERDICT, verdict)
          val () = _set_field(table, j, FIELD_WHY_START, rest + 2)
          val () = _set_field(table, j, FIELD_WHY_STOP, line_end)
        in _verdicts(table, data, dl, names, count, j + 1) end
       else let val () = _stop("w3c-epub-tests: a verdict line has no code and why") in () end)
    else let
      val () = print! ("w3c-epub-tests: tests with no verdict: ")
      val () = _print_range(names, ns, ne)
      val () = println! ()
    in exit_void(1) end
  end

(* Each verdict line of data names a test of the clone, else the run stops *)
fun _verdicts_for_tests {lt,ld,ln:agz}{c:nat | c <= 1024}{dl:nat | dl <= 524288}{at:nat | at <= dl} .<dl - at>.
  (table: !$A.arr(Int, lt, 9216), data: !$A.borrow(byte, ld, 524288), dl: int dl,
   names: !$A.borrow(byte, ln, 524288), count: int c, at: int at): void = let
  val line_end = _find_byte(data, dl, at, 10)
  val after = _lit_step(data, line_end, at, "verdict\t")
  val () = (if after >= 0 then let
      val tab = _find_byte(data, line_end, after, 9)
      val index = _find_test(table, names, count, 0, data, after, tab)
    in
      if index >= 0 then () else let
        val () = print! ("w3c-epub-tests: verdicts for no test: ")
        val () = _print_range(data, after, tab)
        val () = println! ()
      in exit_void(1) end
    end else ())
in
  if line_end >= dl then () else _verdicts_for_tests(table, data, dl, names, count, line_end + 1)
end

(* ============================================================
   The other reading systems' answers
   ============================================================ *)

fn _bump {lt:agz}{i:nat | i < 1024} (table: !$A.arr(Int, lt, 9216), i: int i, passed: bool): void = let
  val answered = _field(table, i, FIELD_ANSWERED)
  val () = _set_field(table, i, FIELD_ANSWERED, answered + 1)
in
  if passed then let
    val passes = _field(table, i, FIELD_PASSED)
  in _set_field(table, i, FIELD_PASSED, passes + 1) end
  else ()
end

fn _drop_option (kept: $R.option(int)): void =
  case+ kept of
  | ~$R.some(_) => ()
  | ~$R.none() => ()

(* A value of a report's tests: a boolean is one answer, anything else is none *)
fn _count_value {lt:agz}{i:nat | i < 1024}{size:nat} (table: !$A.arr(Int, lt, 9216), i: int i, value: $J.json(size)): void =
  case+ value of
  | ~$J.json_bool(passed) => _bump(table, i, passed)
  | ~$J.json_null() => ()
  | ~$J.json_num(digits, _, kept) => let val () = $A.free<byte>(digits) in _drop_option(kept) end
  | ~$J.json_str(text, _) => $A.free<byte>(text)
  | ~$J.json_arr(items) => $J.json_list_free(items)
  | ~$J.json_obj(members) => $J.json_entries_free(members)

(* The members of the tests object of a report: each named test of the clone counts its answer *)
fun _count_members {lt,ln:agz}{c:nat | c <= 1024}{size:nat} .<size>.
  (table: !$A.arr(Int, lt, 9216), names: !$A.borrow(byte, ln, 524288), count: int c, members: $J.json_entries(size)): void =
  case+ members of
  | ~$J.json_entries_nil() => ()
  | ~$J.json_entries_cons(key, key_len, value, rest) => let
      val @(key_frozen, key_view) = $A.freeze<byte>(key)
      val index = _find_test(table, names, count, 0, key_view, 0, key_len)
      val () = $A.drop<byte>(key_frozen, key_view)
      val () = $A.free<byte>($A.thaw<byte>(key_frozen))
      val () = (if index >= 0 then _count_value(table, index, value) else $J.json_free(value))
    in _count_members(table, names, count, rest) end

(* The members of a report: the one named tests, when it is an object *)
fun _walk_report {lt,ln:agz}{c:nat | c <= 1024}{size:nat} .<size>.
  (table: !$A.arr(Int, lt, 9216), names: !$A.borrow(byte, ln, 524288), count: int c, members: $J.json_entries(size)): void =
  case+ members of
  | ~$J.json_entries_nil() => ()
  | ~$J.json_entries_cons(key, key_len, value, rest) => let
      val @(key_frozen, key_view) = $A.freeze<byte>(key)
      val is_tests = _range_is(key_view, 0, key_len, "tests")
      val () = $A.drop<byte>(key_frozen, key_view)
      val () = $A.free<byte>($A.thaw<byte>(key_frozen))
      val () = (if is_tests then
          (case+ value of
           | ~$J.json_obj(inner) => _count_members(table, names, count, inner)
           | ~$J.json_null() => ()
           | ~$J.json_bool(_) => ()
           | ~$J.json_num(digits, _, kept) => let val () = $A.free<byte>(digits) in _drop_option(kept) end
           | ~$J.json_str(text, _) => $A.free<byte>(text)
           | ~$J.json_arr(items) => $J.json_list_free(items))
        else $J.json_free(value))
    in _walk_report(table, names, count, rest) end

(* One report, a file of at most 524288 bytes that is a JSON object (anything else, as Python's json.load, counts nothing) *)
fn _count_report {lt,lp,ln:agz}{c:nat | c <= 1024}{pl:nat | pl < 524288}
  (table: !$A.arr(Int, lt, 9216), path: !$A.borrow(byte, lp, 524288), pl: int pl, names: !$A.borrow(byte, ln, 524288), count: int c): void = let
  val @(whole, bytes, length) = _read_path(path, pl)
  val @(frozen, view) = $A.freeze<byte>(bytes)
  val () = (if whole then () else _stop("w3c-epub-tests: a report of the other reading systems could not be read whole"))
  val () =
    (if length > 0 then let
        val exact = _exact(view, length)
        val @(exact_frozen, exact_view) = $A.freeze<byte>(exact)
        val parsed = $J.parse_text(exact_view, length)
        val () =
          (case+ parsed of
           | ~$R.ok(document) =>
             (case+ document of
              | ~$J.json_obj(members) => _walk_report(table, names, count, members)
              | ~$J.json_null() => ()
              | ~$J.json_bool(_) => ()
              | ~$J.json_num(digits, _, kept) => let val () = $A.free<byte>(digits) in _drop_option(kept) end
              | ~$J.json_str(text, _) => $A.free<byte>(text)
              | ~$J.json_arr(items) => $J.json_list_free(items))
           | ~$R.err(failure) => let val _ = $J.parse_error_pos(failure) in () end)
        val () = $A.drop<byte>(exact_frozen, exact_view)
        val () = $A.free<byte>($A.thaw<byte>(exact_frozen))
      in () end
     else ())
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in () end

(* Each file *.json of the directory dir *)
fun _count_reports {n:nat}{i:nat | i <= n}{lt,ld,ln:agz}{dl:nat | dl < 50000}{c:nat | c <= 1024} .<n - i>.
  (entries: !$F.entries(n), n: int n, i: int i, table: !$A.arr(Int, lt, 9216),
   dir: !$A.borrow(byte, ld, 524288), dl: int dl, names: !$A.borrow(byte, ln, 524288), count: int c): void =
  if i >= n then ()
  else let
    val name_buffer = $A.alloc<byte>(1024)
    val k = $F.entries_name(entries, i, name_buffer, 1024)
    val @(name_frozen, name_view) = $A.freeze<byte>(name_buffer)
    val () =
      (if k >= 6 then
        (if _lit_at(name_view, k, k - 5, ".json") then
          (if _byte(name_view, 0) = 46 then () else let
              val @(path, path_len) = _child_path(dir, dl, name_view, 0, k, "")
              val @(path_frozen, path_view) = $A.freeze<byte>(path)
              val () = _count_report(table, path_view, path_len, names, count)
              val () = $A.drop<byte>(path_frozen, path_view)
              val () = $A.free<byte>($A.thaw<byte>(path_frozen))
            in () end)
         else ())
       else ())
    val () = $A.drop<byte>(name_frozen, name_view)
    val () = $A.free<byte>($A.thaw<byte>(name_frozen))
  in _count_reports(entries, n, i + 1, table, dir, dl, names, count) end

(* The reports of the directory at dir, if it can be opened *)
fn _count_directory {lt,ld,ln:agz}{dl:nat | dl < 50000}{c:nat | c <= 1024}
  (table: !$A.arr(Int, lt, 9216), dir: !$A.borrow(byte, ld, 524288), dl: int dl, names: !$A.borrow(byte, ln, 524288), count: int c): void =
  case+ _directory_of(dir, dl) of
  | ~$R.ok(entries) => let
      val () = _count_reports(entries, $F.entries_count(entries), 0, table, dir, dl, names, count)
      val () = $F.entries_free(entries)
    in () end
  | ~$R.err(_) => ()


(* ============================================================
   The e2e spec: the tests it names (e2e/w3c-epub-tests.spec.js)
   ============================================================ *)

(* The first place from i of spec[0, p) where ", " begins, or p *)
fun _id_end {l:agz}{p:nat | p <= 524288}{i:nat | i <= p} .<p - i>.
  (spec: !$A.borrow(byte, l, 524288), p: int p, i: int i): [j:nat | i <= j; j <= p] int j =
  if i >= p then i
  else if _lit_step(spec, p, i, ", ") >= 0 then i
  else _id_end(spec, p, i + 1)

(* The ids spec[at, p) lists, each a test of the clone that the spec covers *)
fun _mark_ids {lt,ls,ln:agz}{c:nat | c <= 1024}{p:nat | p <= 524288}{at:nat | at <= p} .<p - at>.
  (table: !$A.arr(Int, lt, 9216), names: !$A.borrow(byte, ln, 524288), count: int c,
   spec: !$A.borrow(byte, ls, 524288), p: int p, at: int at): void = let
  val stop = _id_end(spec, p, at)
  val index = _find_test(table, names, count, 0, spec, at, stop)
  val () = (if index >= 0 then _set_field(table, index, FIELD_COVERED, 1) else ())
  val after = _lit_step(spec, p, stop, ", ")
in
  if after >= 0 then _mark_ids(table, names, count, spec, p, after) else ()
end

(* Where the title spec[ts, q) says " (must): ", " (should): " or " (may): " on its first line, or ~1 *)
fun _level_marker {l:agz}{q:nat | q <= 524288}{ts:nat | ts <= q}{p:nat | ts <= p; p <= q} .<q - p>.
  (spec: !$A.borrow(byte, l, 524288), q: int q, ts: int ts, p: int p): [r:int | r < 0 || (ts <= r && r <= q)] int r =
  if p >= q then ~1
  else if _byte(spec, p) = 10 then ~1
  else if _lit_step(spec, q, p, " (must): ") >= 0 then p
  else if _lit_step(spec, q, p, " (should): ") >= 0 then p
  else if _lit_step(spec, q, p, " (may): ") >= 0 then p
  else _level_marker(spec, q, ts, p + 1)

(* Each line of the spec that begins test(' and a title up to the next quote: the ids before the level of the title *)
fun _spec_scan {lt,ls,ln:agz}{c:nat | c <= 1024}{dl:nat | dl <= 524288}{at:nat | at <= dl} .<dl - at>.
  (table: !$A.arr(Int, lt, 9216), names: !$A.borrow(byte, ln, 524288), count: int c,
   spec: !$A.borrow(byte, ls, 524288), dl: int dl, at: int at): void = let
  val line_end = _find_byte(spec, dl, at, 10)
  val title_start = _lit_step(spec, line_end, at, "test('")
  val () = (if title_start >= 0 then let
      val quote = _find_byte(spec, dl, title_start, 39)
    in
      if quote < dl then
        (if quote > title_start then let
            val marker = _level_marker(spec, quote, title_start, title_start)
          in if marker >= 0 then _mark_ids(table, names, count, spec, marker, title_start) else () end
         else ())
      else ()
    end else ())
in
  if line_end >= dl then () else _spec_scan(table, names, count, spec, dl, line_end + 1)
end

(* ============================================================
   The reports
   ============================================================ *)

fn _say {sn:nat} (out: !$B.sized_rope, s: string sn): void = $B.sized_rope_bput(out, s)

fn _say_int (out: !$B.sized_rope, n: int): void = let
  var b : $B.builder(0) = $B.create()
  val () = $B.put_int(b, n)
in $B.sized_rope_append(out, b) end

fn _say_range {l:agz}{n:pos}{i,k:nat | i <= k; k <= n} (out: !$B.sized_rope, b: !$A.borrow(byte, l, n), i: int i, k: int k): void =
  $B.sized_rope_copy(out, b, i, k)

fn _say_level (out: !$B.sized_rope, level: Int): void =
  if level = 0 then _say(out, "must")
  else if level = 1 then _say(out, "should")
  else if level = 2 then _say(out, "may")
  else _say(out, "deprecated")

(* How many of the tests of the level (~1: any) have the verdict *)
fun _tally {lt:agz}{c:nat | c <= 1024}{i:nat | i <= c} .<c - i>.
  (table: !$A.arr(Int, lt, 9216), count: int c, i: int i, level: int, verdict: int, sum: int): int =
  if i >= count then sum
  else let
    val row_level = _field(table, i, FIELD_LEVEL)
    val row_verdict = _field(table, i, FIELD_VERDICT)
  in
    if row_verdict = verdict then
      (if level < 0 then _tally(table, count, i + 1, level, verdict, sum + 1)
       else if row_level = level then _tally(table, count, i + 1, level, verdict, sum + 1)
       else _tally(table, count, i + 1, level, verdict, sum))
    else _tally(table, count, i + 1, level, verdict, sum)
  end

fun _in_level {lt:agz}{c:nat | c <= 1024}{i:nat | i <= c} .<c - i>.
  (table: !$A.arr(Int, lt, 9216), count: int c, i: int i, level: int, sum: int): int =
  if i >= count then sum
  else if _field(table, i, FIELD_LEVEL) = level then _in_level(table, count, i + 1, level, sum + 1)
  else _in_level(table, count, i + 1, level, sum)

(* ---- reports/quire.json ---- *)

fun _json_tests {lt,ln:agz}{c:nat | c <= 1024}{i:nat | i <= c} .<c - i>.
  (out: !$B.sized_rope, table: !$A.arr(Int, lt, 9216), names: !$A.borrow(byte, ln, 524288), count: int c, i: int i): void =
  if i >= count then ()
  else let
    val @(ns, ne) = _range(table, i, FIELD_NAME_START)
    val verdict = _field(table, i, FIELD_VERDICT)
    val () = _say(out, "    \"")
    val () = _say_range(out, names, ns, ne)
    val () = _say(out, "\": ")
    val () = (if verdict = 1 then _say(out, "true") else if verdict = 0 then _say(out, "false") else _say(out, "\"n/a\""))
    val () = (if i + 1 < count then _say(out, ",\n") else _say(out, "\n"))
  in _json_tests(out, table, names, count, i + 1) end

fn _json_report {lt,ln,lc:agz}{c:nat | c <= 1024}{cs,ce:nat | cs + 10 <= ce; ce <= 524288}
  (table: !$A.arr(Int, lt, 9216), names: !$A.borrow(byte, ln, 524288), count: int c,
   commit: !$A.borrow(byte, lc, 524288), cs: int cs, ce: int ce): $B.sized_rope = let
  var out : $B.sized_rope = $B.sized_rope_create()
  val () = _say(out, "{\n  \"name\": \"Quire\",\n")
  val () = _say(out, "  \"variant\": \"web build in Chromium 149 (desktop and android projects of quire's Playwright configuration; run of w3c/epub-tests at ")
  val () = _say_range(out, commit, cs, cs + 10)
  val () = _say(out, ")\",\n  \"ref\": \"https://github.com/bats-lang/quire\",\n  \"tests\": {\n")
  val () = _json_tests(out, table, names, count, 0)
  val () = _say(out, "  }\n}\n")
in out end

(* ---- reports/quire-w3c-epub-tests.md ---- *)

fn _count_row {lt:agz}{c:nat | c <= 1024} (out: !$B.sized_rope, table: !$A.arr(Int, lt, 9216), count: int c, level: Int): void = let
  val total = _in_level(table, count, 0, level, 0)
in
  if total > 0 then let
    val () = _say(out, "| ")
    val () = _say_level(out, level)
    val () = _say(out, " | ")
    val () = _say_int(out, _tally(table, count, 0, level, 1, 0))
    val () = _say(out, " | ")
    val () = _say_int(out, _tally(table, count, 0, level, 0, 0))
    val () = _say(out, " | ")
    val () = _say_int(out, _tally(table, count, 0, level, 2, 0))
    val () = _say(out, " | ")
    val () = _say_int(out, total)
    val () = _say(out, " |\n")
  in () end
  else ()
end

fn _failure_row {lt,ln,ld:agz}{i:nat | i < 1024}{dl:nat | dl <= 524288}
  (out: !$B.sized_rope, table: !$A.arr(Int, lt, 9216), names: !$A.borrow(byte, ln, 524288),
   data: !$A.borrow(byte, ld, 524288), dl: int dl, i: int i, level: Int): void = let
  val @(ns, ne) = _range(table, i, FIELD_NAME_START)
  val @(ws, we) = _range(table, i, FIELD_WHY_START)
  val @(decision, decision_end) = _entry_find(data, dl, names, ns, ne, "decision\t", 0)
  val () = _say(out, "| `")
  val () = _say_range(out, names, ns, ne)
  val () = _say(out, "` | ")
  val () = _say_level(out, level)
  val () = _say(out, " | ")
  val () = _say_range(out, data, ws, we)
  val () = (if decision >= 0 then let
      val () = _say(out, ". Decided not to be followed (quire#829): ")
    in _say_range(out, data, decision, decision_end) end else ())
  val () = _say(out, " | ")
  val () = _say_int(out, _field(table, i, FIELD_PASSED))
  val () = _say(out, "/")
  val () = _say_int(out, _field(table, i, FIELD_ANSWERED))
  val () = _say(out, " | ")
  val policy = (if _range_has(data, we, ws, "dropped by design") then true
    else if _range_has(data, we, ws, "not implemented") then true
    else _range_has(data, we, ws, "by decision")): bool
  val platform = _range_has(data, we, ws, "decoder")
  val () = (if _field(table, i, FIELD_COVERED) = 1 then _say(out, "yes")
    else if decision >= 0 then _say(out, "decision")
    else if policy then _say(out, "policy")
    else if platform then _say(out, "platform")
    else _say(out, "next"))
in _say(out, " |\n") end

fun _failure_rows {lt,ln,ld:agz}{c:nat | c <= 1024}{i:nat | i <= c}{dl:nat | dl <= 524288} .<c - i>.
  (out: !$B.sized_rope, table: !$A.arr(Int, lt, 9216), names: !$A.borrow(byte, ln, 524288),
   data: !$A.borrow(byte, ld, 524288), dl: int dl, count: int c, i: int i, level: Int): void =
  if i >= count then ()
  else let
    val () = (if _field(table, i, FIELD_LEVEL) = level then
        (if _field(table, i, FIELD_VERDICT) = 0 then _failure_row(out, table, names, data, dl, i, level) else ())
      else ())
  in _failure_rows(out, table, names, data, dl, count, i + 1, level) end

fun _not_applicable_rows {lt,ln,ld:agz}{c:nat | c <= 1024}{i:nat | i <= c} .<c - i>.
  (out: !$B.sized_rope, table: !$A.arr(Int, lt, 9216), names: !$A.borrow(byte, ln, 524288),
   data: !$A.borrow(byte, ld, 524288), count: int c, i: int i): void =
  if i >= count then ()
  else let
    val () = (if _field(table, i, FIELD_VERDICT) = 2 then let
        val @(ns, ne) = _range(table, i, FIELD_NAME_START)
        val @(ws, we) = _range(table, i, FIELD_WHY_START)
        val () = _say(out, "| `")
        val () = _say_range(out, names, ns, ne)
        val () = _say(out, "` | ")
        val () = _say_level(out, _field(table, i, FIELD_LEVEL))
        val () = _say(out, " | ")
        val () = _say_range(out, data, ws, we)
      in _say(out, " |\n") end else ())
  in _not_applicable_rows(out, table, names, data, count, i + 1) end

fun _caveats {lt,ln,ld:agz}{c:nat | c <= 1024}{i:nat | i <= c} .<c - i>.
  (out: !$B.sized_rope, table: !$A.arr(Int, lt, 9216), names: !$A.borrow(byte, ln, 524288),
   data: !$A.borrow(byte, ld, 524288), count: int c, i: int i): void =
  if i >= count then ()
  else let
    val @(ws, we) = _range(table, i, FIELD_WHY_START)
    val () = (if _field(table, i, FIELD_VERDICT) = 1 then
        (if ws < we then let
            val @(ns, ne) = _range(table, i, FIELD_NAME_START)
            val () = _say(out, "* `")
            val () = _say_range(out, names, ns, ne)
            val () = _say(out, "`: ")
            val () = _say_range(out, data, ws, we)
          in _say(out, "\n") end else ())
      else ())
  in _caveats(out, table, names, data, count, i + 1) end

(* The ids that pass with nothing to say, separated by commas *)
fun _plain_passes {lt,ln:agz}{c:nat | c <= 1024}{i:nat | i <= c} .<c - i>.
  (out: !$B.sized_rope, table: !$A.arr(Int, lt, 9216), names: !$A.borrow(byte, ln, 524288), count: int c, i: int i, first: bool): void =
  if i >= count then ()
  else let
    val @(ws, we) = _range(table, i, FIELD_WHY_START)
    val listed = (if _field(table, i, FIELD_VERDICT) = 1 then ws >= we else false): bool
    val () = (if listed then let
        val @(ns, ne) = _range(table, i, FIELD_NAME_START)
        val () = (if first then () else _say(out, ", "))
        val () = _say(out, "`")
        val () = _say_range(out, names, ns, ne)
      in _say(out, "`") end else ())
  in _plain_passes(out, table, names, count, i + 1, (if listed then false else first)) end

fn _markdown_report {lt,ln,ld,lc:agz}{c:nat | c <= 1024}{dl:nat | dl <= 524288}{cs,ce:nat | cs <= ce; ce <= 524288}
  (table: !$A.arr(Int, lt, 9216), names: !$A.borrow(byte, ln, 524288), count: int c,
   data: !$A.borrow(byte, ld, 524288), dl: int dl,
   commit: !$A.borrow(byte, lc, 524288), commit_start: int cs, commit_stop: int ce): $B.sized_rope = let
  var out : $B.sized_rope = $B.sized_rope_create()
  val () = _say(out, "# Quire against the W3C EPUB 3 test suite (quire#419)\n")
  val () = _say(out, "\n")
  val () = _say(out, "The suite is w3c/epub-tests at commit ")
  val () = _say(out, "`")
  val () = _say_range(out, commit, commit_start, commit_stop)
  val () = _say(out, "`")
  val () = _say(out, ". Every test EPUB was built as `tests/generateEpubs.sh` builds it\n")
  val () = _say(out, "(`zip`, with the `mimetype` first), imported into Quire's web build in Playwright's Chromium, in the `desktop` project (1024 by 768)\n")
  val () = _say(out, "and in the `android` project (412 by 915, touch, the WebView's user agent, the safe-area insets and the app's Capacitor, as `e2e/fixtures.js` plays them), and opened, by `scripts/w3c-epub-tests-survey.mjs` (what the reader shows), `scripts/w3c-epub-tests-probe.mjs`\n")
  val () = _say(out, "(the contents panel, a link followed, two books in one library, the reading direction, bookmarks) and\n")
  val () = _say(out, "`scripts/w3c-epub-tests-narration.mjs` (Read aloud on each Media Overlays book). The verdicts are in\n")
  val () = _say(out, "`w3c-epub-tests report` (`src/bin/w3c-epub-tests.bats`), which reads `reports/w3c-epub-tests-verdicts.tsv` and writes this file and `reports/quire.json`. A test is `true` when it passes in both\n")
  val () = _say(out, "projects, or in the one where its question can be asked (a synthetic spread is drawn only where the window is wide: on the 412 px\n")
  val () = _say(out, "android window `auto` and `landscape` spreads show one page at a time, which those values allow, and `both` draws the spread). The\n")
  val () = _say(out, "Android app itself (the APK on a device) was not run; the android project plays its Capacitor in the page.\n")
  val () = _say(out, "`w3c-epub-tests compare` (`src/bin/w3c-epub-tests.bats`) lists where the two projects' surveys differ: 33 tests, all of them a spread shown as one place on desktop and as two on android (and one page count).\n")
  val () = _say(out, "\n")
  val () = _say(out, "Built other than `generateEpubs.sh` builds them: the nine Media Overlays books whose audio is MP4 (Playwright's Chromium has no\n")
  val () = _say(out, "AAC decoder) carry the same recording as MP3 under the same name, and `ocf-zip-comp` (bzip2 entries) and `ocf-zip-mult`\n")
  val () = _say(out, "(`zip -s 300k`, as the suite's `ocf-zip-mult.z01` was made) are built as their descriptions ask, since the recipe makes a plain\n")
  val () = _say(out, "Deflate archive that cannot show the case.\n")
  val () = _say(out, "\n")
  val () = _say(out, "## Counts\n")
  val () = _say(out, "\n")
  val () = _say(out, "| level | pass | fail | n/a | total |\n")
  val () = _say(out, "| --- | ---: | ---: | ---: | ---: |\n")
  val () = _count_row(out, table, count, 0)
  val () = _count_row(out, table, count, 1)
  val () = _count_row(out, table, count, 2)
  val () = _count_row(out, table, count, 3)
  val () = _say(out, "| all | ")
  val () = _say_int(out, _tally(table, count, 0, ~1, 1, 0))
  val () = _say(out, " | ")
  val () = _say_int(out, _tally(table, count, 0, ~1, 0, 0))
  val () = _say(out, " | ")
  val () = _say_int(out, _tally(table, count, 0, ~1, 2, 0))
  val () = _say(out, " | ")
  val () = _say_int(out, count)
  val () = _say(out, " |\n")
  val () = _say(out, "\n")
  val () = _say(out, "The suite lists `deprecated` tests (the `fxl-*` and `lay-fxl-*` ones, which the `lay-pp-*` ones replace); they are in\n")
  val () = _say(out, "the table too, and in `reports/quire.json`, as the suite's own template has them.\n")
  val () = _say(out, "\n")
  val () = _say(out, "## Failures\n")
  val () = _say(out, "\n")
  val () = _say(out, "\"Others\" is how many of the reading systems whose reports the suite holds pass the test, of those that answered.\n")
  val () = _say(out, "\"e2e\" is `yes` when `e2e/w3c-epub-tests.spec.js` holds a test that fails for it (none: a fix lands with its test); \"policy\" is a failure that follows from a\n")
  val () = _say(out, "decision of Quire's (the book's CSS is dropped; no scripts), not a bug: whether to keep the decision is the maintainer's.\n")
  val () = _say(out, "\n")
  val () = _say(out, "| test | level | why | others | e2e |\n")
  val () = _say(out, "| --- | --- | --- | ---: | --- |\n")
  val () = _failure_rows(out, table, names, data, dl, count, 0, 0)
  val () = _failure_rows(out, table, names, data, dl, count, 0, 1)
  val () = _failure_rows(out, table, names, data, dl, count, 0, 2)
  val () = _failure_rows(out, table, names, data, dl, count, 0, 3)
  val () = _say(out, "\n")
  val () = _say(out, "A failure marked `next` is a bug whose e2e test is written with its fix, in the area of fixes it belongs to (so a branch\n")
  val () = _say(out, "carries only tests that pass). A `decision` is a failure settled by research and kept (#419, #829; keyword: the book's CSS is not applied): each of the 14 failing `should` tests,\n")
  val () = _say(out, "with the reason and the answers of the other reading systems in its row.\n")
  val () = _say(out, "\n")
  val () = _say(out, "## Not applicable\n")
  val () = _say(out, "\n")
  val () = _say(out, "| test | level | why |\n")
  val () = _say(out, "| --- | --- | --- |\n")
  val () = _not_applicable_rows(out, table, names, data, count, 0)
  val () = _say(out, "\n")
  val () = _say(out, "## Passing\n")
  val () = _say(out, "\n")
  val () = _say(out, "Caveats of a pass, where there is one:\n")
  val () = _say(out, "\n")
  val () = _caveats(out, table, names, data, count, 0)
  val () = _say(out, "\n")
  val () = _say(out, "Pass with nothing to add: ")
  val () = _plain_passes(out, table, names, count, 0, true)
  val () = _say(out, ".\n")
in out end

(* ============================================================
   The run
   ============================================================ *)

(* The tests of the directory at path, found as _discover does *)
fn _collect {l:agz}{pl:nat | pl < 50000} {lt:agz}
  (path: !$A.borrow(byte, l, 524288), path_len: int pl, table: !$A.arr(Int, lt, 9216), names: !$B.builder(0) >> $B.builder_v)
  : [c:nat | c <= 1024] int c =
  case+ _directory_of(path, path_len) of
  | ~$R.ok(entries) => let
      val count = _discover(entries, $F.entries_count(entries), 0, path, path_len, table, names, 0)
      val () = $F.entries_free(entries)
    in count end
  | ~$R.err(_) => let val () = _stop("w3c-epub-tests: the clone has no tests directory") in 0 end

(* A level that is none of the four has no table: the run stops *)
fun _check_levels {lt,ln:agz}{c:nat | c <= 1024}{i:nat | i <= c} .<c - i>.
  (table: !$A.arr(Int, lt, 9216), names: !$A.borrow(byte, ln, 524288), count: int c, i: int i): void =
  if i >= count then ()
  else if _field(table, i, FIELD_LEVEL) >= 4 then let
    val @(ns, ne) = _range(table, i, FIELD_NAME_START)
    val () = print! ("w3c-epub-tests: the level of ")
    val () = _print_range(names, ns, ne)
    val () = println! (" is none of must, should, may and deprecated")
  in exit_void(1) end
  else _check_levels(table, names, count, i + 1)

fn _print_triple {lt:agz}{c:nat | c <= 1024} (table: !$A.arr(Int, lt, 9216), count: int c, level: int): void =
  print! ("[", _tally(table, count, 0, level, 1, 0), ", ", _tally(table, count, 0, level, 0, 0), ", ", _tally(table, count, 0, level, 2, 0), "]")

(* A file of the data that must be there, whole *)
fn _need {pn:nat | pn < 4096} (path: string pn): read_result = let
  val @(whole, bytes, length) = _read_literal(path)
in
  if whole then @(whole, bytes, length)
  else let
    val () = print! ("w3c-epub-tests: ")
    val () = print! (path)
    val () = println! (" could not be read whole")
  in @(whole, bytes, length) end
end

vtypedef clone_path = [l:agz][k:nat | k < 50000] @($A.arr(byte, l, 524288), int k)

fn _clone_path {l:agz}{n:pos | n <= 4096}{cs,ce:nat | cs <= ce; ce <= n}{tl:nat | tl <= 100}
  (args: !$A.borrow(byte, l, n), cs: int cs, ce: int ce, tail: string tl): clone_path = let
  var b : $B.builder(0) = $B.create()
  val () = _put_arr_range(args, cs, ce, b)
  val () = $B.bput(b, tail)
  val @(a, k) = $B.to_arr(b)
in @(a, k) end

fn _run {l:agz}{n:pos | n <= 4096}{cs,ce,ms,me:nat | cs <= ce; ce <= n; ms <= me; me <= n; me - ms == 40}
  (args: !$A.borrow(byte, l, n), cs: int cs, ce: int ce, ms: int ms, me: int me): void = let
  var commit_builder : $B.builder(0) = $B.create()
  val () = _put_arr_range(args, ms, me, commit_builder)
  val @(commit, commit_len) = $B.to_arr(commit_builder)
  val @(commit_frozen, commit_view) = $A.freeze<byte>(commit)
  val @(tests_dir, tests_len) = _clone_path(args, cs, ce, "/tests")
  val @(tests_frozen, tests_view) = $A.freeze<byte>(tests_dir)
  val table = $A.alloc<Int>(9216)
  var names_builder : $B.builder(0) = $B.create()
  val count = _collect(tests_view, tests_len, table, names_builder)
  val @(names, names_len) = $B.to_arr(names_builder)
  val @(names_frozen, names_view) = $A.freeze<byte>(names)
  val () = _levels(table, tests_view, tests_len, names_view, count, 0)
  val () = _check_levels(table, names_view, count, 0)
  val @(verdicts_whole, verdicts, verdicts_len) = _need("reports/w3c-epub-tests-verdicts.tsv")
  val @(verdicts_frozen, verdicts_view) = $A.freeze<byte>(verdicts)
  val () = (if verdicts_whole then () else exit_void(1))
  val () = _verdicts(table, verdicts_view, verdicts_len, names_view, count, 0)
  val () = _verdicts_for_tests(table, verdicts_view, verdicts_len, names_view, count, 0)
  val @(epub33_dir, epub33_len) = _clone_path(args, cs, ce, "/epub33/reports")
  val @(epub33_frozen, epub33_view) = $A.freeze<byte>(epub33_dir)
  val () = _count_directory(table, epub33_view, epub33_len, names_view, count)
  val @(reports_dir, reports_len) = _clone_path(args, cs, ce, "/reports")
  val @(reports_frozen, reports_view) = $A.freeze<byte>(reports_dir)
  val () = _count_directory(table, reports_view, reports_len, names_view, count)
  val @(spec_whole, spec, spec_len) = _need("e2e/w3c-epub-tests.spec.js")
  val @(spec_frozen, spec_view) = $A.freeze<byte>(spec)
  val () = (if spec_whole then () else exit_void(1))
  val () = _spec_scan(table, names_view, count, spec_view, spec_len, 0)
  val json = _json_report(table, names_view, count, commit_view, 0, 40)
  val markdown = _markdown_report(table, names_view, count, verdicts_view, verdicts_len, commit_view, 0, 40)
  val json_written = _write_rope("reports/quire.json", json)
  val markdown_written = _write_rope("reports/quire-w3c-epub-tests.md", markdown)
  val () = (if json_written then () else _stop("w3c-epub-tests: reports/quire.json was not written"))
  val () = (if markdown_written then () else _stop("w3c-epub-tests: reports/quire-w3c-epub-tests.md was not written"))
  val () = print! ("{\"must\": ")
  val () = _print_triple(table, count, 0)
  val () = print! (", \"should\": ")
  val () = _print_triple(table, count, 1)
  val () = print! (", \"may\": ")
  val () = _print_triple(table, count, 2)
  val () = print! (", \"deprecated\": ")
  val () = _print_triple(table, count, 3)
  val () = println! ("} ", count)
  val () = $A.drop<byte>(spec_frozen, spec_view)
  val () = $A.free<byte>($A.thaw<byte>(spec_frozen))
  val () = $A.drop<byte>(reports_frozen, reports_view)
  val () = $A.free<byte>($A.thaw<byte>(reports_frozen))
  val () = $A.drop<byte>(epub33_frozen, epub33_view)
  val () = $A.free<byte>($A.thaw<byte>(epub33_frozen))
  val () = $A.drop<byte>(verdicts_frozen, verdicts_view)
  val () = $A.free<byte>($A.thaw<byte>(verdicts_frozen))
  val () = $A.drop<byte>(names_frozen, names_view)
  val () = $A.free<byte>($A.thaw<byte>(names_frozen))
  val () = $A.drop<byte>(tests_frozen, tests_view)
  val () = $A.free<byte>($A.thaw<byte>(tests_frozen))
  val () = $A.drop<byte>(commit_frozen, commit_view)
  val () = $A.free<byte>($A.thaw<byte>(commit_frozen))
  val () = $A.free<Int>(table)
in () end


(* ============================================================
   compare: where two survey runs disagree (keyword: w3c compare)
   ============================================================ *)

(* A value as bytes that two equal values share and two different ones do not (n, t, f, #lexeme;, "length:bytes", [..], {key=value..}); the
   json package of the lock writes a value only to its old rope, so this is the writer the comparison needs. A key order that differs is a
   difference (Python's dict equality ignores it): the surveys come from one script, which writes the keys in one order. *)
fun _write_value {size:nat} .<size>. (value: $J.json(size), out: !$B.sized_rope): void =
  case+ value of
  | ~$J.json_null() => _say(out, "n")
  | ~$J.json_bool(truth) => (if truth then _say(out, "t") else _say(out, "f"))
  | ~$J.json_num(digits, digits_len, kept) => let
      val () = _say(out, "#")
      val @(frozen, view) = $A.freeze<byte>(digits)
      val () = _say_range(out, view, 0, digits_len)
      val () = $A.drop<byte>(frozen, view)
      val () = $A.free<byte>($A.thaw<byte>(frozen))
      val () = _drop_option(kept)
    in _say(out, ";") end
  | ~$J.json_str(text, text_len) => let
      val () = _say(out, "\"")
      val () = _say_int(out, text_len)
      val () = _say(out, ":")
      val @(frozen, view) = $A.freeze<byte>(text)
      val () = _say_range(out, view, 0, text_len)
      val () = $A.drop<byte>(frozen, view)
      val () = $A.free<byte>($A.thaw<byte>(frozen))
    in () end
  | ~$J.json_arr(items) => let
      val () = _say(out, "[")
      val () = _write_list(items, out)
    in _say(out, "]") end
  | ~$J.json_obj(members) => let
      val () = _say(out, "\{")
      val () = _write_members(members, out)
    in _say(out, "}") end

and _write_list {size:nat} .<size>. (items: $J.json_list(size), out: !$B.sized_rope): void =
  case+ items of
  | ~$J.json_list_nil() => ()
  | ~$J.json_list_cons(item, rest) => let
      val () = _write_value(item, out)
      val () = _say(out, ",")
    in _write_list(rest, out) end

and _write_members {size:nat} .<size>. (members: $J.json_entries(size), out: !$B.sized_rope): void =
  case+ members of
  | ~$J.json_entries_nil() => ()
  | ~$J.json_entries_cons(key, key_len, value, rest) => let
      val @(frozen, view) = $A.freeze<byte>(key)
      val () = _say_int(out, key_len)
      val () = _say(out, ":")
      val () = _say_range(out, view, 0, key_len)
      val () = $A.drop<byte>(frozen, view)
      val () = $A.free<byte>($A.thaw<byte>(frozen))
      val () = _say(out, "=")
      val () = _write_value(value, out)
      val () = _say(out, ",")
    in _write_members(rest, out) end

(* The bytes of a rope appended to the builder; a rope that does not fit stops the run (nothing is cut) *)
fun _append_rope {size:nat}{m:nat | m <= 524288} .<size>.
  (store: !$B.builder(m) >> $B.builder_v, chunks: $B.rope_sized_list(size)): void =
  case+ chunks of
  | ~$B.rope_sized_nil() => ()
  | ~$B.rope_sized_cons(chunk, used, rest) => let
      val @(frozen, view) = $A.freeze<byte>(chunk)
      val () = (if $B.length(store) + used <= 524288 then _put_arr_range(view, 0, used, store)
        else _stop("w3c-epub-tests: a survey's view is more than 524288 bytes"))
      val () = $A.drop<byte>(frozen, view)
      val () = $A.free<byte>($A.thaw<byte>(frozen))
    in _append_rope(store, rest) end

(* The table of a view: cells 0 and 1 the range of "opened", 2 and 3 of "contents", 4 and 5 of the errors that name the survey,
   6 how many chapters, and from 8 ten cells for each chapter (the ranges of its text, images, links, mathml and svg) *)
macdef CELL_OPENED = 0
macdef CELL_CONTENTS = 2
macdef CELL_ERRORS = 4
macdef CELL_CHAPTERS = 6
macdef CELL_FIRST_CHAPTER = 8

fn _cell {lt:agz}{i:nat | i < 1024} (table: !$A.arr(Int, lt, 1024), i: int i): Int = $A.get<Int>(table, i)

fn _set_cell {lt:agz}{i:nat | i < 1024} (table: !$A.arr(Int, lt, 1024), i: int i, v: Int): void = $A.set<Int>(table, i, v)

fn _cell_range {lt:agz}{i:nat | i + 1 < 1024} (table: !$A.arr(Int, lt, 1024), i: int i): [a,b:nat | a <= b; b <= 524288] @(int a, int b) = let
  val a = _cell(table, i)
  val b = _cell(table, i + 1)
in
  if a >= 0 then (if a <= b then (if b <= 524288 then @(a, b) else @(0, 0)) else @(0, 0)) else @(0, 0)
end

(* The rope appended to the store, its range kept in the cells i and i + 1 *)
fn _keep {lt:agz}{m:nat | m <= 524288}{i:nat | i + 1 < 1024}
  (store: !$B.builder(m) >> $B.builder_v, table: !$A.arr(Int, lt, 1024), i: int i, text: $B.sized_rope): void = let
  val start = $B.length(store)
  val () = _append_rope(store, $B.sized_rope_chunks(text))
  val () = _set_cell(table, i, start)
in _set_cell(table, i + 1, $B.length(store)) end

fn _keep_value {lt:agz}{m:nat | m <= 524288}{i:nat | i + 1 < 1024}{size:nat}
  (store: !$B.builder(m) >> $B.builder_v, table: !$A.arr(Int, lt, 1024), i: int i, value: $J.json(size)): void = let
  var text : $B.sized_rope = $B.sized_rope_create()
  val () = _write_value(value, text)
in _keep(store, table, i, text) end

(* A value that is not a string is no error of the survey *)
fn _free_value {size:nat} (value: $J.json(size)): void = $J.json_free(value)

(* The errors that name the survey (the survey's own, "survey: ..."), as the writer writes them *)
fun _write_errors {size:nat} .<size>. (items: $J.json_list(size), out: !$B.sized_rope): void =
  case+ items of
  | ~$J.json_list_nil() => ()
  | ~$J.json_list_cons(item, rest) => let
      val () =
        (case+ item of
         | ~$J.json_str(text, text_len) => let
             val @(frozen, view) = $A.freeze<byte>(text)
             val named = _range_has(view, text_len, 0, "survey")
             val () = $A.drop<byte>(frozen, view)
             val text_back = $A.thaw<byte>(frozen)
           in if named then _write_value($J.json_str(text_back, text_len), out) else $A.free<byte>(text_back) end
         | ~$J.json_null() => ()
         | ~$J.json_bool(_) => ()
         | ~$J.json_num(digits, _, kept) => let val () = $A.free<byte>(digits) in _drop_option(kept) end
         | ~$J.json_arr(inner) => $J.json_list_free(inner)
         | ~$J.json_obj(inner) => $J.json_entries_free(inner))
    in _write_errors(rest, out) end

(* The members of an object named first or second written to the rope a or b *)
fun _pick_members {size:nat}{n1,n2:nat} .<size>.
  (members: $J.json_entries(size), a: !$B.sized_rope, b: !$B.sized_rope, first: string n1, second: string n2): void =
  case+ members of
  | ~$J.json_entries_nil() => ()
  | ~$J.json_entries_cons(key, key_len, value, rest) => let
      val @(frozen, view) = $A.freeze<byte>(key)
      val is_first = _range_is(view, 0, key_len, first)
      val is_second = _range_is(view, 0, key_len, second)
      val () = $A.drop<byte>(frozen, view)
      val () = $A.free<byte>($A.thaw<byte>(frozen))
      val () = (if is_first then _write_value(value, a) else if is_second then _write_value(value, b) else $J.json_free(value))
    in _pick_members(rest, a, b, first, second) end

(* The elements of a list of objects, each member named first or second written to the rope a or b *)
fun _pick_list {size:nat}{n1,n2:nat} .<size>.
  (items: $J.json_list(size), a: !$B.sized_rope, b: !$B.sized_rope, first: string n1, second: string n2): void =
  case+ items of
  | ~$J.json_list_nil() => ()
  | ~$J.json_list_cons(item, rest) => let
      val () =
        (case+ item of
         | ~$J.json_obj(members) => _pick_members(members, a, b, first, second)
         | ~$J.json_null() => ()
         | ~$J.json_bool(_) => ()
         | ~$J.json_num(digits, _, kept) => let val () = $A.free<byte>(digits) in _drop_option(kept) end
         | ~$J.json_str(text, _) => $A.free<byte>(text)
         | ~$J.json_arr(inner) => $J.json_list_free(inner))
    in _pick_list(rest, a, b, first, second) end

(* A chapter's images (the width and the height of each) or links (the href of each) as the writer writes them, kept at cell i *)
fn _keep_picked {lt:agz}{m:nat | m <= 524288}{i:nat | i + 1 < 1024}{size:nat}{n1,n2:nat}
  (store: !$B.builder(m) >> $B.builder_v, table: !$A.arr(Int, lt, 1024), i: int i, value: $J.json(size), first: string n1, second: string n2): void = let
  var a : $B.sized_rope = $B.sized_rope_create()
  var b : $B.sized_rope = $B.sized_rope_create()
  val () =
    (case+ value of
     | ~$J.json_arr(items) => _pick_list(items, a, b, first, second)
     | ~$J.json_null() => ()
     | ~$J.json_bool(_) => ()
     | ~$J.json_num(digits, _, kept) => let val () = $A.free<byte>(digits) in _drop_option(kept) end
     | ~$J.json_str(text, _) => $A.free<byte>(text)
     | ~$J.json_obj(members) => $J.json_entries_free(members))
  val () = _say(a, "|")
  val a_chunks = $B.sized_rope_chunks(a)
  val start = $B.length(store)
  val () = _append_rope(store, a_chunks)
  val () = _append_rope(store, $B.sized_rope_chunks(b))
  val () = _set_cell(table, i, start)
in _set_cell(table, i + 1, $B.length(store)) end

(* The members of a chapter: five ranges at cell base *)
fun _keep_chapter {lt:agz}{m:nat | m <= 524288}{base:nat | base + 9 < 1024}{size:nat} .<size>.
  (store: !$B.builder(m) >> $B.builder_v, table: !$A.arr(Int, lt, 1024), base: int base, members: $J.json_entries(size)): void =
  case+ members of
  | ~$J.json_entries_nil() => ()
  | ~$J.json_entries_cons(key, key_len, value, rest) => let
      val @(frozen, view) = $A.freeze<byte>(key)
      val is_text = _range_is(view, 0, key_len, "text")
      val is_images = _range_is(view, 0, key_len, "imgs")
      val is_links = _range_is(view, 0, key_len, "links")
      val is_mathml = _range_is(view, 0, key_len, "mathml")
      val is_svg = _range_is(view, 0, key_len, "svg")
      val () = $A.drop<byte>(frozen, view)
      val () = $A.free<byte>($A.thaw<byte>(frozen))
      val () =
        (if is_text then _keep_value(store, table, base, value)
         else if is_images then _keep_picked(store, table, base + 2, value, "w", "h")
         else if is_links then _keep_picked(store, table, base + 4, value, "href", "|")
         else if is_mathml then _keep_value(store, table, base + 6, value)
         else if is_svg then _keep_value(store, table, base + 8, value)
         else $J.json_free(value))
    in _keep_chapter(store, table, base, rest) end

(* The chapters of the run: how many (at most 64) *)
fun _keep_chapters {lt:agz}{m:nat | m <= 524288}{p:nat | p <= 64}{size:nat} .<size>.
  (store: !$B.builder(m) >> $B.builder_v, table: !$A.arr(Int, lt, 1024), items: $J.json_list(size), count: int p): [q:nat | q <= 64] int q =
  case+ items of
  | ~$J.json_list_nil() => count
  | ~$J.json_list_cons(item, rest) =>
    if count >= 64 then let
      val () = $J.json_free(item)
      val () = $J.json_list_free(rest)
      val () = _stop("w3c-epub-tests: a survey has more than 64 chapters")
    in count end
    else let
      val () =
        (case+ item of
         | ~$J.json_obj(members) => _keep_chapter(store, table, 8 + 10 * count, members)
         | ~$J.json_null() => ()
         | ~$J.json_bool(_) => ()
         | ~$J.json_num(digits, _, kept) => let val () = $A.free<byte>(digits) in _drop_option(kept) end
         | ~$J.json_str(text, _) => $A.free<byte>(text)
         | ~$J.json_arr(inner) => $J.json_list_free(inner))
    in _keep_chapters(store, table, rest, count + 1) end

(* The members of a run: opened, contents, the errors and the chapters *)
fun _keep_run {lt:agz}{m:nat | m <= 524288}{size:nat} .<size>.
  (store: !$B.builder(m) >> $B.builder_v, table: !$A.arr(Int, lt, 1024), members: $J.json_entries(size)): void =
  case+ members of
  | ~$J.json_entries_nil() => ()
  | ~$J.json_entries_cons(key, key_len, value, rest) => let
      val @(frozen, view) = $A.freeze<byte>(key)
      val is_opened = _range_is(view, 0, key_len, "opened")
      val is_contents = _range_is(view, 0, key_len, "contents")
      val is_errors = _range_is(view, 0, key_len, "errors")
      val is_chapters = _range_is(view, 0, key_len, "chapters")
      val () = $A.drop<byte>(frozen, view)
      val () = $A.free<byte>($A.thaw<byte>(frozen))
      val () =
        (if is_opened then _keep_value(store, table, CELL_OPENED, value)
         else if is_contents then _keep_value(store, table, CELL_CONTENTS, value)
         else if is_errors then
           (case+ value of
            | ~$J.json_arr(items) => let
                var text : $B.sized_rope = $B.sized_rope_create()
                val () = _write_errors(items, text)
              in _keep(store, table, CELL_ERRORS, text) end
            | ~$J.json_null() => ()
            | ~$J.json_bool(_) => ()
            | ~$J.json_num(digits, _, kept) => let val () = $A.free<byte>(digits) in _drop_option(kept) end
            | ~$J.json_str(text, _) => $A.free<byte>(text)
            | ~$J.json_obj(inner) => $J.json_entries_free(inner))
         else if is_chapters then
           (case+ value of
            | ~$J.json_arr(items) => let
                val count = _keep_chapters(store, table, items, 0)
              in _set_cell(table, CELL_CHAPTERS, count) end
            | ~$J.json_null() => ()
            | ~$J.json_bool(_) => ()
            | ~$J.json_num(digits, _, kept) => let val () = $A.free<byte>(digits) in _drop_option(kept) end
            | ~$J.json_str(text, _) => $A.free<byte>(text)
            | ~$J.json_obj(inner) => $J.json_entries_free(inner))
         else $J.json_free(value))
    in _keep_run(store, table, rest) end

(* A run's view: what the survey file shows, in a store of bytes and a table of the ranges of it *)
vtypedef run_view = [ls,lt:agz][k:nat | k <= 524288] @($A.arr(byte, ls, 524288), int k, $A.arr(Int, lt, 1024))

(* The members of a document that is an object; nothing for any other document (its parts freed) *)
fn _members_of {size:nat} (document: $J.json(size)): [s:nat] $J.json_entries(s) =
  case+ document of
  | ~$J.json_obj(members) => members
  | ~$J.json_null() => $J.json_entries_nil()
  | ~$J.json_bool(_) => $J.json_entries_nil()
  | ~$J.json_num(digits, _, kept) => let
      val () = $A.free<byte>(digits)
      val () = _drop_option(kept)
    in $J.json_entries_nil() end
  | ~$J.json_str(text, _) => let val () = $A.free<byte>(text) in $J.json_entries_nil() end
  | ~$J.json_arr(items) => let val () = $J.json_list_free(items) in $J.json_entries_nil() end

fn _text_members {lv:agz}{n:nat | n <= 524288} (view: !$A.borrow(byte, lv, 524288), length: int n): [s:nat] $J.json_entries(s) =
  if length > 0 then let
    val exact = _exact(view, length)
    val @(exact_frozen, exact_view) = $A.freeze<byte>(exact)
    val parsed = $J.parse_text(exact_view, length)
    val members =
      (case+ parsed of
       | ~$R.ok(document) => _members_of(document)
       | ~$R.err(failure) => let
           val _ = $J.parse_error_pos(failure)
           val () = _stop("w3c-epub-tests: a survey file is not JSON")
         in $J.json_entries_nil() end): [s:nat] $J.json_entries(s)
    val () = $A.drop<byte>(exact_frozen, exact_view)
    val () = $A.free<byte>($A.thaw<byte>(exact_frozen))
  in members end
  else let val () = _stop("w3c-epub-tests: a survey file is empty") in $J.json_entries_nil() end

fn _load_run {l:agz}{pl:nat | pl < 524288} (path: !$A.borrow(byte, l, 524288), pl: int pl): run_view = let
  val @(whole, bytes, length) = _read_path(path, pl)
  val @(frozen, view) = $A.freeze<byte>(bytes)
  val () = (if whole then () else _stop("w3c-epub-tests: a survey file could not be read whole"))
  val table = $A.alloc<Int>(1024)
  var store : $B.builder(0) = $B.create()
  val () = $B.put_char(store, 110)
  val () = _set_cell(table, CELL_OPENED, 0)
  val () = _set_cell(table, CELL_OPENED + 1, 1)
  val () = _set_cell(table, CELL_CONTENTS, 0)
  val () = _set_cell(table, CELL_CONTENTS + 1, 1)
  val members = _text_members(view, length)
  val () = _keep_run(store, table, members)
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
  val @(store_array, store_len) = $B.to_arr(store)
in @(store_array, store_len, table) end

(* ---- the comparison ---- *)

(* The chapters of a run (at most 64) *)
fn _chapters {lt:agz} (table: !$A.arr(Int, lt, 1024)): [n:nat | n <= 64] int n = let
  val n = _cell(table, CELL_CHAPTERS)
in if n >= 0 then (if n <= 64 then n else 0) else 0 end

(* Whether the range [i, k) of the store a is the range [j, l) of the store b *)
fn _same_range {la,lb:agz}{i,k:nat | i <= k; k <= 524288}{j,l:nat | j <= l; l <= 524288}
  (a: !$A.borrow(byte, la, 524288), i: int i, k: int k, b: !$A.borrow(byte, lb, 524288), j: int j, l: int l): bool =
  if k - i = l - j then _range_eq(a, i, k, b, j) else false

(* Whether the field f (0 to 4) of chapter p in the run of a is that of chapter q in the run of b *)
fn _same_field {la,lb,lta,ltb:agz}{p,q:nat | p < 64; q < 64}{f:nat | f < 5}
  (a: !$A.borrow(byte, la, 524288), ta: !$A.arr(Int, lta, 1024), p: int p,
   b: !$A.borrow(byte, lb, 524288), tb: !$A.arr(Int, ltb, 1024), q: int q, f: int f): bool = let
  val @(i, k) = _cell_range(ta, 8 + 10 * p + 2 * f)
  val @(j, l) = _cell_range(tb, 8 + 10 * q + 2 * f)
in _same_range(a, i, k, b, j, l) end

fn _same_chapter {la,lb,lta,ltb:agz}{p,q:nat | p < 64; q < 64}
  (a: !$A.borrow(byte, la, 524288), ta: !$A.arr(Int, lta, 1024), p: int p,
   b: !$A.borrow(byte, lb, 524288), tb: !$A.arr(Int, ltb, 1024), q: int q): bool =
  if _same_field(a, ta, p, b, tb, q, 0) then
    (if _same_field(a, ta, p, b, tb, q, 1) then
      (if _same_field(a, ta, p, b, tb, q, 2) then
        (if _same_field(a, ta, p, b, tb, q, 3) then _same_field(a, ta, p, b, tb, q, 4) else false) else false) else false) else false

(* The same three of one run, for two chapters of it (a borrow cannot be passed twice) *)
fun _range_eq_in {l:agz}{n:pos}{i,k:nat | i <= k; k <= n}{j:nat | j + (k - i) <= n} .<k - i>.
  (b: !$A.borrow(byte, l, n), i: int i, k: int k, j: int j): bool =
  if i >= k then true
  else if _byte(b, i) = _byte(b, j) then _range_eq_in(b, i + 1, k, j + 1)
  else false

fn _same_field_in {l,lt:agz}{p,q:nat | p < 64; q < 64}{f:nat | f < 5}
  (a: !$A.borrow(byte, l, 524288), ta: !$A.arr(Int, lt, 1024), p: int p, q: int q, f: int f): bool = let
  val @(i, k) = _cell_range(ta, 8 + 10 * p + 2 * f)
  val @(j, m) = _cell_range(ta, 8 + 10 * q + 2 * f)
in if k - i = m - j then _range_eq_in(a, i, k, j) else false end

fn _same_chapter_in {l,lt:agz}{p,q:nat | p < 64; q < 64}
  (a: !$A.borrow(byte, l, 524288), ta: !$A.arr(Int, lt, 1024), p: int p, q: int q): bool =
  if _same_field_in(a, ta, p, q, 0) then
    (if _same_field_in(a, ta, p, q, 1) then
      (if _same_field_in(a, ta, p, q, 2) then
        (if _same_field_in(a, ta, p, q, 3) then _same_field_in(a, ta, p, q, 4) else false) else false) else false) else false

(* The next chapter after kept (a chapter of the run, before q) that is not the kept one: consecutive identical chapters are one place
   (the end of a book is visited again); n when there is none *)
fun _next_place {la,lta:agz}{n:nat | n <= 64}{kept:nat | kept < n}{q:nat | q <= n} .<n - q>.
  (a: !$A.borrow(byte, la, 524288), ta: !$A.arr(Int, lta, 1024), n: int n, kept: int kept, q: int q): [r:nat | q <= r; r <= n] int r =
  if q >= n then n
  else if _same_chapter_in(a, ta, kept, q) then _next_place(a, ta, n, kept, q + 1)
  else q

fun _places {la,lta:agz}{n:nat | n <= 64}{kept:nat | kept <= n}{sum:nat} .<n - kept>.
  (a: !$A.borrow(byte, la, 524288), ta: !$A.arr(Int, lta, 1024), n: int n, kept: int kept, sum: int sum): int =
  if kept >= n then sum
  else _places(a, ta, n, _next_place(a, ta, n, kept, kept + 1), sum + 1)


(* A field's name, in quotes and after a comma, said when it differs (when the run is the printing one) and always counted *)
fn _note {ls:agz}(state: !$A.arr(Int, ls, 8), printing: bool, differs: bool, name: string): void =
  if differs then let
    val count = $A.get<Int>(state, 7)
    val () = (if printing then (if count > 0 then print! (", '", name, "'") else print! ("'", name, "'")) else ())
  in $A.set<Int>(state, 7, count + 1) end
  else ()

fn _cells_differ {la,lb,lta,ltb:agz}{ca,cb:nat | ca + 1 < 1024; cb + 1 < 1024}
  (a: !$A.borrow(byte, la, 524288), ta: !$A.arr(Int, lta, 1024), ca: int ca,
   b: !$A.borrow(byte, lb, 524288), tb: !$A.arr(Int, ltb, 1024), cb: int cb): bool = let
  val @(i, k) = _cell_range(ta, ca)
  val @(j, l) = _cell_range(tb, cb)
in not(_same_range(a, i, k, b, j, l)) end

(* A field of the chapters kept at p and q, named once (the first time it differs); state 0 to 4 are the fields seen *)
fn _zip_field {la,lb,lta,ltb,ls:agz}{p,q:nat | p < 64; q < 64}{f:nat | f < 5}
  (a: !$A.borrow(byte, la, 524288), ta: !$A.arr(Int, lta, 1024), p: int p,
   b: !$A.borrow(byte, lb, 524288), tb: !$A.arr(Int, ltb, 1024), q: int q,
   state: !$A.arr(Int, ls, 8), printing: bool, f: int f, name: string): void =
  if $A.get<Int>(state, f) = 0 then
    (if _same_field(a, ta, p, b, tb, q, f) then () else let
        val () = $A.set<Int>(state, f, 1)
      in _note(state, printing, true, name) end)
  else ()

fun _zip {la,lb,lta,ltb,ls:agz}{n1,n2:nat | n1 <= 64; n2 <= 64}{p1:nat | p1 <= n1}{p2:nat | p2 <= n2} .<n1 - p1>.
  (a: !$A.borrow(byte, la, 524288), ta: !$A.arr(Int, lta, 1024), n1: int n1, p1: int p1,
   b: !$A.borrow(byte, lb, 524288), tb: !$A.arr(Int, ltb, 1024), n2: int n2, p2: int p2,
   state: !$A.arr(Int, ls, 8), printing: bool): void =
  if p1 >= n1 then ()
  else if p2 >= n2 then ()
  else let
    val () = _zip_field(a, ta, p1, b, tb, p2, state, printing, 0, "text")
    val () = _zip_field(a, ta, p1, b, tb, p2, state, printing, 1, "images")
    val () = _zip_field(a, ta, p1, b, tb, p2, state, printing, 2, "links")
    val () = _zip_field(a, ta, p1, b, tb, p2, state, printing, 3, "mathml")
    val () = _zip_field(a, ta, p1, b, tb, p2, state, printing, 4, "svg")
  in _zip(a, ta, n1, _next_place(a, ta, n1, p1, p1 + 1), b, tb, n2, _next_place(b, tb, n2, p2, p2 + 1), state, printing) end

(* The names of the fields in which two runs differ (Python's list, without its brackets), said when printing; their number *)
fn _differences {la,lb,lta,ltb:agz}
  (a: !$A.borrow(byte, la, 524288), ta: !$A.arr(Int, lta, 1024),
   b: !$A.borrow(byte, lb, 524288), tb: !$A.arr(Int, ltb, 1024), printing: bool): int = let
  val state = $A.alloc<Int>(8)
  val () = _note(state, printing, _cells_differ(a, ta, CELL_OPENED, b, tb, CELL_OPENED), "opened")
  val () = _note(state, printing, _cells_differ(a, ta, CELL_CONTENTS, b, tb, CELL_CONTENTS), "contents")
  val () = _note(state, printing, _cells_differ(a, ta, CELL_ERRORS, b, tb, CELL_ERRORS), "errors")
  val n1 = _chapters(ta)
  val n2 = _chapters(tb)
  val () = _note(state, printing, _places(a, ta, n1, 0, 0) != _places(b, tb, n2, 0, 0), "places")
  val () = _zip(a, ta, n1, 0, b, tb, n2, 0, state, printing)
  val count = $A.get<Int>(state, 7)
  val () = $A.free<Int>(state)
in count end

(* One file of the first directory against the file of the same name in the second: whether the runs differ (printed) *)
fn _compare_file {l1,l2,ln:agz}{k:nat | 5 <= k; k <= 1023}{d1,d2:nat | d1 < 50000; d2 < 50000}
  (first: !$A.borrow(byte, l1, 524288), first_len: int d1, second: !$A.borrow(byte, l2, 524288), second_len: int d2,
   name: !$A.borrow(byte, ln, 1024), k: int k): bool = let
  val @(path_one, path_one_len) = _child_path(first, first_len, name, 0, k, "")
  val @(path_one_frozen, path_one_view) = $A.freeze<byte>(path_one)
  val @(store_one, store_one_len, table_one) = _load_run(path_one_view, path_one_len)
  val () = $A.drop<byte>(path_one_frozen, path_one_view)
  val () = $A.free<byte>($A.thaw<byte>(path_one_frozen))
  val @(path_two, path_two_len) = _child_path(second, second_len, name, 0, k, "")
  val @(path_two_frozen, path_two_view) = $A.freeze<byte>(path_two)
  val @(store_two, store_two_len, table_two) = _load_run(path_two_view, path_two_len)
  val () = $A.drop<byte>(path_two_frozen, path_two_view)
  val () = $A.free<byte>($A.thaw<byte>(path_two_frozen))
  val @(frozen_one, view_one) = $A.freeze<byte>(store_one)
  val @(frozen_two, view_two) = $A.freeze<byte>(store_two)
  val count = _differences(view_one, table_one, view_two, table_two, false)
  val differs = (if count > 0 then let
      val () = _print_range(name, 0, k - 5)
      val () = print! (" [")
      val _ = _differences(view_one, table_one, view_two, table_two, true)
      val () = println! ("]")
    in true end else false): bool
  val () = $A.drop<byte>(frozen_two, view_two)
  val () = $A.free<byte>($A.thaw<byte>(frozen_two))
  val () = $A.drop<byte>(frozen_one, view_one)
  val () = $A.free<byte>($A.thaw<byte>(frozen_one))
  val () = $A.free<Int>(table_one)
  val () = $A.free<Int>(table_two)
in differs end

(* Each file *.json of the first directory: how many differ, and how many there are *)
fun _compare_files {n:nat}{i:nat | i <= n}{l1,l2:agz}{d1,d2:nat | d1 < 50000; d2 < 50000} .<n - i>.
  (entries: !$F.entries(n), n: int n, i: int i, first: !$A.borrow(byte, l1, 524288), first_len: int d1,
   second: !$A.borrow(byte, l2, 524288), second_len: int d2, differing: int, total: int): @(int, int) =
  if i >= n then @(differing, total)
  else let
    val name_buffer = $A.alloc<byte>(1024)
    val k = $F.entries_name(entries, i, name_buffer, 1024)
    val @(name_frozen, name_view) = $A.freeze<byte>(name_buffer)
    val is_survey = (if k >= 6 then
        (if _lit_at(name_view, k, k - 5, ".json") then (if _byte(name_view, 0) = 46 then false else true) else false)
      else false): bool
    val differs = (if is_survey then
        (if k >= 5 then _compare_file(first, first_len, second, second_len, name_view, k) else false)
      else false): bool
    val () = $A.drop<byte>(name_frozen, name_view)
    val () = $A.free<byte>($A.thaw<byte>(name_frozen))
  in
    _compare_files(entries, n, i + 1, first, first_len, second, second_len,
      (if differs then differing + 1 else differing), (if is_survey then total + 1 else total))
  end

fn _compare {l:agz}{n:pos | n <= 4096}{xs,xe,ys,ye:nat | xs <= xe; xe <= n; ys <= ye; ye <= n}
  (args: !$A.borrow(byte, l, n), xs: int xs, xe: int xe, ys: int ys, ye: int ye): void = let
  val @(first, first_len) = _clone_path(args, xs, xe, "")
  val @(first_frozen, first_view) = $A.freeze<byte>(first)
  val @(second, second_len) = _clone_path(args, ys, ye, "")
  val @(second_frozen, second_view) = $A.freeze<byte>(second)
  val () =
    (case+ _directory_of(first_view, first_len) of
     | ~$R.ok(entries) => let
         val @(differing, total) = _compare_files(entries, $F.entries_count(entries), 0, first_view, first_len, second_view, second_len, 0, 0)
         val () = $F.entries_free(entries)
       in println! (differing, " differ of ", total) end
     | ~$R.err(_) => _stop("w3c-epub-tests: the first survey directory could not be read"))
  val () = $A.drop<byte>(second_frozen, second_view)
  val () = $A.free<byte>($A.thaw<byte>(second_frozen))
  val () = $A.drop<byte>(first_frozen, first_view)
  val () = $A.free<byte>($A.thaw<byte>(first_frozen))
in () end

fn _after_nul {l:agz}{n:pos}{len:nat | len <= n}{stop:nat | stop <= len} (args: !$A.borrow(byte, l, n), len: int len, stop: int stop): [j:nat | j <= len] int j =
  if stop >= len then len else stop + 1

fn _usage (): void = let
  val () = println! ("usage: w3c-epub-tests report <clone of w3c/epub-tests> <its commit, 40 hex digits>")
  val () = println! ("       w3c-epub-tests compare <survey directory of one project> <survey directory of the other>")
in exit_void(2) end

implement main0 () = let
  val args_buffer = $A.alloc<byte>(4096)
  val args_len = (case+ $E.args_read(args_buffer, 4096) of | ~$R.some(count) => count | ~$R.none() => 0): [count:nat | count <= 4096] int count
  val @(args_frozen, args) = $A.freeze<byte>(args_buffer)
  val command_start = _after_nul(args, args_len, _find_byte(args, args_len, 0, 0))
  val command_stop = _find_byte(args, args_len, command_start, 0)
  val first_start = _after_nul(args, args_len, command_stop)
  val first_stop = _find_byte(args, args_len, first_start, 0)
  val second_start = _after_nul(args, args_len, first_stop)
  val second_stop = _find_byte(args, args_len, second_start, 0)
  val after_second = _after_nul(args, args_len, second_stop)
  val () =
    (if first_stop > first_start then
      (if second_stop > second_start then
        (if after_second >= args_len then
          (if _range_is(args, command_start, command_stop, "report") then
            (if second_stop - second_start = 40 then _run(args, first_start, first_stop, second_start, second_stop) else _usage())
           else if _range_is(args, command_start, command_stop, "compare") then _compare(args, first_start, first_stop, second_start, second_stop)
           else _usage())
         else _usage())
       else _usage())
     else _usage())
  val () = $A.drop<byte>(args_frozen, args)
  val () = $A.free<byte>($A.thaw<byte>(args_frozen))
in () end
