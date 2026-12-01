#target native

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use builder as B
#use env as E
#use file as F
#use json as J
#use result as R

(* evidence-check: the last step of an e2e job, a red whose evidence is missing (keyword: evidence check,
   quire#1193, quire#575, quire#918; the notes are .claude/rules/e2e.md, "Evidence check").

   It is e2e/evidence-check.js written in bats: the same arguments, the same lines on standard output, the same
   exit status. Reads the Playwright JSON reports (arguments: report files or directories) and the files the run left:
     --results <dir>    the test results (default test-results), and with them flight-watchdog/ for a FATAL note
     --require-report   no report at all fails (the step was killed, a worker died, the harness never started)
     --sanitizer <dir>  any report a sanitizer wrote there fails, with the report
     --require-capture  a test that FAILED must have left Playwright's trace and screenshot and the fixture's page-dom and
                        page-history and the stall watch's press-record (quire#1008, quire#1079; keyword: failure capture)
     --summary <artifacts>  write to $GITHUB_STEP_SUMMARY (else standard output) each failed test and the files of its capture,
                        named with the artifacts (comma separated) that hold them; --group <name> titles it
   For each test that did not end as expected: its report names a kernel ring (attachment `flight-kernel`, a file with content)
   or the runner's reporter (evidence-reporter.js) wrote one for it; the test's own `EVIDENCE MISSING` or `PREFLIGHT FAILED` is
   repeated by name; a `FATAL.txt` of the run's monitor is shown. Prints `::error title=EVIDENCE MISSING::EVIDENCE MISSING: <field>`
   for each and exits 1; exits 0 only when there is something to read and nothing is missing. No file time is read.

   What it reads and the bounds, each stated where it is used: the arguments are at most 4095 bytes in all; a path is at most
   4094 bytes (a longer one names no file); a report or any file is read whole, whatever its size (an arena of its own, at most
   268435454 bytes); a string of a report is at most 1 MiB (the json package's cap); the summary of failed tests is cut at
   524288 bytes, a line of it too; a directory is walked 64 levels down. What differs from the JS, each a reading where the JS read otherwise: a status that is
   no one of Playwright's five (passed, failed, timedOut, skipped, interrupted) is compared with another such as the same;
   the 200 characters of an error's first line and the 1500 of a sanitizer report are counted in UTF-16 units over the UTF-8
   text (an astral character counts two); a path is made relative to the current directory by its components, as
   path.relative does for a normalized path; trim takes the ASCII white space. *)

(* ------------------------------------------------------------------ *)
(* The run's state *)

val g_mode = ref<int>(0)             (* 0: the missing fields, 1: the summary of the failed tests *)
val g_require_capture = ref<bool>(false)
val g_missing = ref<int>(0)
val g_reports = ref<int>(0)
val g_lines = ref<int>(0)            (* the failed results the summary names *)

(* ------------------------------------------------------------------ *)
(* Bytes *)

fn peek {l:agz}{n:pos}{m:nat | m <= n}{p:int}
  (src: !$A.borrow(byte, l, n), p: int p, m: int m): int =
  if p < 0 then 0
  else if p >= m then 0
  else byte2int0($A.read<byte>(src, p))

(* JS's white space, the ASCII of it *)
fn is_space (b: int): bool = b = 32 || (b >= 9 && b <= 13)

fn is_digit (b: int): bool = b >= 48 && b <= 57

fn is_word (b: int): bool = is_digit(b) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || b = 95

(* How many UTF-16 units the character that b begins takes: 0 for a continuation byte *)
fn units_of (b: int): int =
  if b >= 128 && b < 192 then 0
  else if b >= 240 then 2
  else 1

(* ------------------------------------------------------------------ *)
(* Builder writers: a byte that does not fit is dropped, which leaves the builder full (524288 bytes) *)

fn put_char_v (out: !$B.builder_v >> $B.builder_v, v: int): void =
  if $B.length(out) < 524288 then $B.put_char(out, $AR.low_byte(v)) else ()

fn put_string_v {sn:nat} (out: !$B.builder_v >> $B.builder_v, s: string sn): void = let
  fun loop {sl:nat}{i:nat | i <= sl} .<sl - i>.
    (out: !$B.builder_v >> $B.builder_v, s: string sl, slen: int sl, i: int i): void =
    if i >= slen then ()
    else let
      val () = put_char_v(out, char2int0(string_get_at(s, i)))
    in loop(out, s, slen, i + 1) end
in loop(out, s, g1u2i(string1_length(s)), 0) end

(* src[start, stop) appended to dst, stopping at the end of src (max bytes) *)
fn put_range_v {l:agz}{n:pos}{m:nat | m <= n}{s:int}
  (src: !$A.borrow(byte, l, n), start: int s, stop: int, max: int m,
   dst: !$B.builder_v >> $B.builder_v): void = let
  fun loop {j:nat | j <= m} .<m - j>.
    (src: !$A.borrow(byte, l, n), j: int j, stop: int, max: int m,
     dst: !$B.builder_v >> $B.builder_v): void =
    if j >= max then ()
    else if j >= stop then ()
    else let
      val () = put_char_v(dst, byte2int0($A.read<byte>(src, j)))
    in loop(src, j + 1, stop, max, dst) end
in
  if start < 0 then ()
  else if start > max then ()
  else loop(src, start, stop, max, dst)
end

(* ------------------------------------------------------------------ *)
(* Text: bytes of a string, owned *)

datavtype text =
  | {l:agz}{c:pos}{n:nat | n <= c} text_mk of ($A.arr(byte, l, c), int n)

fn text_free (t: text): void = let
  val+ ~text_mk(a, _) = t
in $A.free<byte>(a) end

fn text_len (t: !text): [n:nat] int n =
  case+ t of
  | text_mk(_, n) => n

(* The byte at i, or 0 outside the text *)
fn text_at {i:int} (t: !text, i: int i): int =
  case+ t of
  | text_mk(a, n) =>
    if i < 0 then 0
    else if i >= n then 0
    else byte2int0($A.get<byte>(a, i))

fn text_of_builder (b: $B.builder_v): text = let
  val @(a, n) = $B.into_arr(b)
in text_mk(a, n) end

fn text_of_string {sn:nat} (s: string sn): text = let
  var b : $B.builder_v = $B.create()
  val () = put_string_v(b, s)
in text_of_builder(b) end

(* a[0, n) copied *)
fn text_of_arr {l:agz}{c:pos}{n:nat | n <= c; n <= 1048576} (a: !$A.arr(byte, l, c), n: int n): text =
  if n = 0 then text_mk($A.alloc<byte>(1), 0)
  else let
    val d = $A.alloc<byte>(n)
    fun loop {ld:agz}{i:nat | i <= n} .<n - i>. (d: !$A.arr(byte, ld, n), a: !$A.arr(byte, l, c), i: int i): void =
      if i >= n then ()
      else let
        val () = $A.set<byte>(d, i, $A.get<byte>(a, i))
      in loop(d, a, i + 1) end
    val () = loop(d, a, 0)
  in text_mk(d, n) end

(* t's bytes, then s, as text *)
fn text_is {sn:nat} (t: !text, s: string sn): bool = let
  fun loop {k:nat | k <= sn}{i:nat | i <= k} .<k - i>.
    (t: !text, s: string sn, k: int k, i: int i): bool =
    if i >= k then true
    else if text_at(t, i) = char2int0(string_get_at(s, i)) then loop(t, s, k, i + 1)
    else false
  val sl = g1u2i(string1_length(s))
in
  if text_len(t) = sl then loop(t, s, sl, 0) else false
end

(* s is at position i of t *)
fn text_has_at {i:int}{sn:nat} (t: !text, i: int i, s: string sn): bool = let
  fun loop {b:int}{k:nat | k <= sn}{j:nat | j <= k} .<k - j>.
    (t: !text, i: int b, s: string sn, k: int k, j: int j): bool =
    if j >= k then true
    else if text_at(t, i + j) = char2int0(string_get_at(s, j)) then loop(t, i, s, k, j + 1)
    else false
in loop(t, i, s, g1u2i(string1_length(s)), 0) end

(* t ends with u *)
fn text_ends (t: !text, u: !text): bool = let
  fun loop {o:int}{k:nat}{j:nat | j <= k} .<k - j>. (t: !text, u: !text, off: int o, k: int k, j: int j): bool =
    if j >= k then true
    else if text_at(t, off + j) = text_at(u, j) then loop(t, u, off, k, j + 1)
    else false
  val lt = text_len(t)
  val lu = text_len(u)
in
  if lu > lt then false else loop(t, u, lt - lu, lu, 0)
end

fn text_ends_with {sn:nat} (t: !text, s: string sn): bool = let
  val sl = g1u2i(string1_length(s))
  val lt = text_len(t)
in
  if sl > lt then false else text_has_at(t, lt - sl, s)
end

(* t, written to the builder *)
fn put_text (out: !$B.builder_v >> $B.builder_v, t: !text): void = let
  fun loop {n:nat}{i:nat | i <= n} .<n - i>.
    (out: !$B.builder_v >> $B.builder_v, t: !text, n: int n, i: int i): void =
    if i >= n then ()
    else let
      val () = put_char_v(out, text_at(t, i))
    in loop(out, t, n, i + 1) end
in loop(out, t, text_len(t), 0) end

(* ------------------------------------------------------------------ *)
(* Printing *)

fun print_arr {l:agz}{c:pos}{n:nat | n <= c}{i:nat | i <= n} .<n - i>.
  (a: !$A.arr(byte, l, c), n: int n, i: int i): void =
  if i >= n then ()
  else let
    val () = print_char(int2char0(byte2int0($A.get<byte>(a, i))))
  in print_arr(a, n, i + 1) end

fn print_text (t: !text): void =
  case+ t of
  | text_mk(a, n) => print_arr(a, n, 0)

(* The builder's bytes, printed, and the builder freed *)
fn print_builder (b: $B.builder_v): void = let
  val @(a, n) = $B.into_arr(b)
  val () = print_arr(a, n, 0)
in $A.free<byte>(a) end

(* bv[a, z) printed *)
fun print_range {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p, z: int): void =
  if p >= m then ()
  else if p >= z then ()
  else let val () = print_char(int2char0(peek(bv, p, m))) in print_range(bv, m, p + 1, z) end

(* A missing field, as the job's annotation says it *)
fn say_field (b: $B.builder_v): void = let
  val () = print! ("::error title=EVIDENCE MISSING::EVIDENCE MISSING: ")
  val () = print_builder(b)
  val () = println! ()
in !g_missing := !g_missing + 1 end

(* ------------------------------------------------------------------ *)
(* Files: a path is a text of at most 4094 bytes, copied to an array one longer (the NUL is the last byte) *)

datavtype cpath =
  | {l:agz}{n:pos | n <= 4095} cpath_ok of ($A.arr(byte, l, n), int n)
  | cpath_none of ()

fn cpath_of (t: !text): cpath = let
  fun fill {ld:agz}{n:nat}{k:pos | n < k}{i:nat | i <= n} .<n - i>.
    (d: !$A.arr(byte, ld, k), t: !text, n: int n, i: int i): void =
    if i >= n then ()
    else let
      val () = $A.set<byte>(d, i, int2byte0(text_at(t, i)))
    in fill(d, t, n, i + 1) end
  val n = text_len(t)
in
  if n >= 4095 then cpath_none()
  else let
    val d = $A.alloc<byte>(n + 1)
    val () = fill(d, t, n, 0)
  in cpath_ok(d, n + 1) end
end

datavtype whole_file =
  | {la,l:agz}{m:pos}{n:nat | n < m}
    whole_ok of ($A.arena(byte, la, m, m, 1), $A.arrx(byte, l, m, la), int m, int n)
  | whole_err of $F.io_error

(* The file just opened, read whole in an arena of its own; a file of any size below 268435455 bytes *)
fn whole_of_open (opened: $R.result($F.fd, $F.io_error)): whole_file =
  case+ opened of
  | ~$R.err(e) => whole_err(e)
  | ~$R.ok(fd) =>
    (case+ $F.fd_size(fd) of
    | ~$R.err(e) => let
        val () = $R.discard<int><$F.io_error>($F.file_close(fd))
      in whole_err(e) end
    | ~$R.ok(z) =>
      if z >= 268435455 then let
        val () = $R.discard<int><$F.io_error>($F.file_close(fd))
      in whole_err($F.FileTooLarge()) end
      else (case+ $A.arena_create<byte>(z + 1) of
      | ~$A.arena_none() => let
          val () = $R.discard<int><$F.io_error>($F.file_close(fd))
        in whole_err($F.OutOfMemory()) end
      | ~$A.arena_some(ar) => let
          val p = $A.arena_alloc<byte>(ar, z + 1)
          val read_result = $F.file_read(fd, p, z + 1)
          val () = $R.discard<int><$F.io_error>($F.file_close(fd))
        in
          case+ read_result of
          | ~$R.ok(k) =>
            if k = z then whole_ok(ar, p, z + 1, z)
            else let
              val () = $A.arena_return<byte>(ar, p)
              val () = $A.arena_destroy<byte>(ar)
            in whole_err($F.DeviceError()) end
          | ~$R.err(e) => let
              val () = $A.arena_return<byte>(ar, p)
              val () = $A.arena_destroy<byte>(ar)
            in whole_err(e) end
        end))

fn whole_free {la,l:agz}{m:pos}
  (ar: $A.arena(byte, la, m, m, 1), p: $A.arrx(byte, l, m, la)): void = let
  val () = $A.arena_return<byte>(ar, p)
in $A.arena_destroy<byte>(ar) end

(* The file at the path, read whole *)
fn whole_of_text (t: !text): whole_file =
  case+ cpath_of(t) of
  | ~cpath_none() => whole_err($F.InvalidFilename())
  | ~cpath_ok(pa, pn) => let
      val @(fz, pbv) = $A.freeze<byte>(pa)
      val w = whole_of_open($F.file_open(pbv, pn, $F.ReadOnly(), $F.OpenExisting(), 0))
      val () = $A.drop<byte>(fz, pbv)
      val () = $A.free<byte>($A.thaw<byte>(fz))
    in w end

(* Whether the file at the path has content (a size over 0) *)
fn holds (t: !text): bool =
  case+ cpath_of(t) of
  | ~cpath_none() => false
  | ~cpath_ok(pa, pn) => let
      val @(fz, pbv) = $A.freeze<byte>(pa)
      val r = $F.file_size(pbv, pn)
      val () = $A.drop<byte>(fz, pbv)
      val () = $A.free<byte>($A.thaw<byte>(fz))
    in
      case+ r of
      | ~$R.ok(s) => s > 0
      | ~$R.err(_) => false
    end

fn file_there (t: !text): bool =
  case+ cpath_of(t) of
  | ~cpath_none() => false
  | ~cpath_ok(pa, pn) => let
      val @(fz, pbv) = $A.freeze<byte>(pa)
      val r = $F.file_exists(pbv, pn)
      val () = $A.drop<byte>(fz, pbv)
      val () = $A.free<byte>($A.thaw<byte>(fz))
    in r end

(* The entries of the directory at the path (sorted by name), or why not *)
fn list_dir (t: !text): $R.result([k:nat] $F.entries(k), $F.io_error) =
  case+ cpath_of(t) of
  | ~cpath_none() => $R.err($F.InvalidFilename())
  | ~cpath_ok(pa, pn) => let
      val @(fz, pbv) = $A.freeze<byte>(pa)
      val r = $F.dir_read(pbv, pn)
      val () = $A.drop<byte>(fz, pbv)
      val () = $A.free<byte>($A.thaw<byte>(fz))
    in r end

(* The text appended to the file at the path (made if it is not there); whether it all went *)
fn append_builder (t: !text, b: $B.builder_v): bool =
  case+ cpath_of(t) of
  | ~cpath_none() => let val () = $B.builder_free(b) in false end
  | ~cpath_ok(pa, pn) => let
      val @(fz, pbv) = $A.freeze<byte>(pa)
      val opened = $F.file_open(pbv, pn, $F.WriteOnly(), $F.CreateOrAppend(), 420)
      val () = $A.drop<byte>(fz, pbv)
      val () = $A.free<byte>($A.thaw<byte>(fz))
    in
      case+ opened of
      | ~$R.err(_) => let val () = $B.builder_free(b) in false end
      | ~$R.ok(fd) => let
          val @(arr, len) = $B.into_arr(b)
          val @(fzb, bv) = $A.freeze<byte>(arr)
          val @(piece, rest) = $A.borrow_split<byte>(fzb, bv, len)
          val sent = (if len > 0 then (case+ $F.file_write(fd, piece, len) of
            | ~$R.ok(_) => true
            | ~$R.err(_) => false) else true): bool
          val () = $A.drop<byte>(fzb, $A.borrow_join<byte>(fzb, piece, rest))
          val () = $A.free<byte>($A.thaw<byte>(fzb))
          val closed = (case+ $F.file_close(fd) of
            | ~$R.ok(_) => true
            | ~$R.err(_) => false): bool
        in sent && closed end
    end

(* A directory entry's name *)
fn entry_text {n:int}{i:nat | i < n} (es: !$F.entries(n), i: int i): text = let
  val nbuf = $A.alloc<byte>(1024)
  val k = $F.entries_name(es, i, nbuf, 1024)
  val t = text_of_arr(nbuf, k)
  val () = $A.free<byte>(nbuf)
in t end

(* dir, a slash (not doubled) and name *)
fn path_join (dir: !text, name: !text): text = let
  var b : $B.builder_v = $B.create()
  val () = put_text(b, dir)
  val n = text_len(dir)
  val () = (if n > 0 then (if text_at(dir, n - 1) = 47 then () else put_char_v(b, 47)) else ())
  val () = put_text(b, name)
in text_of_builder(b) end

fn is_dot_name (t: !text): bool = text_is(t, ".") || text_is(t, "..")

(* ------------------------------------------------------------------ *)
(* JSON, read without being taken apart: a kind of a value, and what an object's key holds *)

fn arr_is {l:agz}{c:pos}{k:nat | k <= c}{sn:nat} (a: !$A.arr(byte, l, c), k: int k, s: string sn): bool = let
  fun loop {j:nat | j <= sn; j <= c}{i:nat | i <= j} .<j - i>.
    (a: !$A.arr(byte, l, c), s: string sn, j: int j, i: int i): bool =
    if i >= j then true
    else if byte2int0($A.get<byte>(a, i)) = char2int0(string_get_at(s, i)) then loop(a, s, j, i + 1)
    else false
  val sl = g1u2i(string1_length(s))
in
  if k = sl then loop(a, s, k, 0) else false
end

(* 0 absent, 1 null, 2 false, 3 true, 4 a number, 5 a string, 6 an array, 7 an object *)
fn kind_of {sz:nat} (v: !$J.json(sz)): int =
  case+ v of
  | $J.json_null() => 1
  | $J.json_bool(b) => if b then 3 else 2
  | $J.json_num(_, _, _) => 4
  | $J.json_str(_, _) => 5
  | $J.json_arr(_) => 6
  | $J.json_obj(_) => 7

(* JS's truthiness of a value: null, false, 0 (any lexeme of a zero) and "" are not *)
fn truthy {sz:nat} (v: !$J.json(sz)): bool =
  case+ v of
  | $J.json_null() => false
  | $J.json_bool(b) => b
  | $J.json_num(a, len, _) => let
      fun loop {la:agz}{c:pos}{n:nat | n <= c}{i:nat | i <= n} .<n - i>.
        (a: !$A.arr(byte, la, c), n: int n, i: int i): bool =
        if i >= n then false
        else let
          val b = byte2int0($A.get<byte>(a, i))
        in
          if b = 101 || b = 69 then false
          else if b >= 49 && b <= 57 then true
          else loop(a, n, i + 1)
        end
    in loop(a, len, 0) end
  | $J.json_str(_, n) => n > 0
  | $J.json_arr(_) => true
  | $J.json_obj(_) => true

(* The value as text: a string as it is, a number as its lexeme, true, false and null by name, else the default *)
fn text_of_json {sz:nat}{dn:nat} (v: !$J.json(sz), default: string dn): text =
  case+ v of
  | $J.json_str(a, n) => text_of_arr(a, n)
  | $J.json_num(a, n, _) => text_of_arr(a, n)
  | $J.json_bool(b) => if b then text_of_string("true") else text_of_string("false")
  | $J.json_null() => text_of_string("null")
  | _ => text_of_string(default)

fun ents_kind {sz:nat}{sn:nat} .<sz>. (ents: !$J.json_entries(sz), key: string sn): int =
  case+ ents of
  | $J.json_entries_nil() => 0
  | $J.json_entries_cons(k, klen, v, rest) =>
    if arr_is(k, klen, key) then kind_of(v) else ents_kind(rest, key)

fun ents_truthy {sz:nat}{sn:nat} .<sz>. (ents: !$J.json_entries(sz), key: string sn): bool =
  case+ ents of
  | $J.json_entries_nil() => false
  | $J.json_entries_cons(k, klen, v, rest) =>
    if arr_is(k, klen, key) then truthy(v) else ents_truthy(rest, key)

(* What the key holds as text (see text_of_json); the default when the key is not there *)
fun ents_text {sz:nat}{sn:nat}{dn:nat} .<sz>.
  (ents: !$J.json_entries(sz), key: string sn, default: string dn): text =
  case+ ents of
  | $J.json_entries_nil() => text_of_string(default)
  | $J.json_entries_cons(k, klen, v, rest) =>
    if arr_is(k, klen, key) then text_of_json(v, default) else ents_text(rest, key, default)

(* Whether the key holds the string s *)
fun ents_is {sz:nat}{sn:nat}{tn:nat} .<sz>. (ents: !$J.json_entries(sz), key: string sn, s: string tn): bool =
  case+ ents of
  | $J.json_entries_nil() => false
  | $J.json_entries_cons(k, klen, v, rest) =>
    if arr_is(k, klen, key) then
      (case+ v of
      | $J.json_str(a, n) => arr_is(a, n, s)
      | _ => false)
    else ents_is(rest, key, s)

(* The status the key holds, as a code: 0 none, 1 passed, 2 failed, 3 timedOut, 4 skipped, 5 interrupted, 9 another
   string, 8 not a string *)
fun ents_status {sz:nat}{sn:nat} .<sz>. (ents: !$J.json_entries(sz), key: string sn): int =
  case+ ents of
  | $J.json_entries_nil() => 0
  | $J.json_entries_cons(k, klen, v, rest) =>
    if arr_is(k, klen, key) then
      (case+ v of
      | $J.json_str(a, n) =>
        if arr_is(a, n, "passed") then 1
        else if arr_is(a, n, "failed") then 2
        else if arr_is(a, n, "timedOut") then 3
        else if arr_is(a, n, "skipped") then 4
        else if arr_is(a, n, "interrupted") then 5
        else 9
      | _ => 8)
    else ents_status(rest, key)

(* A file read and parsed, or nothing *)
datavtype parsed =
  | parsed_ok of $J.json_v
  | parsed_none of ()

fn read_json (path: !text): parsed =
  case+ whole_of_text(path) of
  | ~whole_err(_) => parsed_none()
  | ~whole_ok(ar, p, m, n) => let
      val @(fz, bv) = $A.freeze<byte>(p)
      val @(piece, rest) = $A.borrow_split<byte>(fz, bv, n)
      val r = (if n > 0 then $J.parse_text(piece, n) else $R.err($J.UnexpectedEnd(0))): $R.result($J.json_v, $J.parse_error)
      val () = $A.drop<byte>(fz, $A.borrow_join<byte>(fz, piece, rest))
      val () = whole_free(ar, $A.thaw<byte>(fz))
    in
      case+ r of
      | ~$R.ok(v) => parsed_ok(v)
      | ~$R.err(e) => let val _ = $J.parse_error_pos(e) in parsed_none() end
    end

(* ------------------------------------------------------------------ *)
(* The line of an error that names a missing piece of evidence: `EVIDENCE MISSING: x` or `PREFLIGHT FAILED: x` *)

(* The first place in t, from i, where one of the two begins: @(the start of x, 1 or 2), or @(~1, 0) *)
fun marker_from {n:nat}{i:nat | i <= n} .<n - i>. (t: !text, i: int i, n: int n): [r:int] @(int r, int) =
  if i >= n then @(~1, 0)
  else if text_has_at(t, i, "EVIDENCE MISSING: ") then @(i + 18, 1)
  else if text_has_at(t, i, "PREFLIGHT FAILED: ") then @(i + 18, 2)
  else marker_from(t, i + 1, n)

(* t[from, the first newline or the end), trimmed, written to the builder *)
fn put_group {f:int} (out: !$B.builder_v >> $B.builder_v, t: !text, from: int f): void = let
  fun line_end {n:nat}{p:nat | p <= n} .<n - p>. (t: !text, p: int p, n: int n): [r:nat | p <= r; r <= n] int r =
    if p >= n then p
    else if text_at(t, p) = 10 then p
    else line_end(t, p + 1, n)
  fun skip_front {z:nat}{p:nat | p <= z} .<z - p>. (t: !text, p: int p, z: int z): [r:nat | p <= r; r <= z] int r =
    if p >= z then p
    else if is_space(text_at(t, p)) then skip_front(t, p + 1, z)
    else p
  fun skip_back {a:nat}{q:nat | a <= q} .<q - a>. (t: !text, a: int a, q: int q): [r:nat | a <= r; r <= q] int r =
    if q <= a then a
    else if is_space(text_at(t, q - 1)) then skip_back(t, a, q - 1)
    else q
  fun copy {z:nat}{p:nat | p <= z} .<z - p>.
    (out: !$B.builder_v >> $B.builder_v, t: !text, p: int p, z: int z): void =
    if p >= z then ()
    else let val () = put_char_v(out, text_at(t, p)) in copy(out, t, p + 1, z) end
  val n = text_len(t)
in
  if from < 0 then ()
  else if from > n then ()
  else let
    val z = line_end(t, from, n)
    val a = skip_front(t, from, z)
    val q = skip_back(t, a, z)
  in copy(out, t, a, q) end
end

(* ------------------------------------------------------------------ *)
(* The runner's reporter's records (runner-evidence-<n>.json), kept as parsed *)

datavtype sidecar(int) =
  | side_nil(0) of ()
  | {n:nat} side_cons(n + 1) of ($J.json_v, sidecar(n))

vtypedef side_v = [n:nat] sidecar(n)

fun side_free {n:nat} .<n>. (s: sidecar(n)): void =
  case+ s of
  | ~side_nil() => ()
  | ~side_cons(v, rest) => let
      val () = $J.json_free(v)
    in side_free(rest) end


fun side_reverse {n,m:nat} .<n>. (s: sidecar(n), acc: sidecar(m)): [k:nat] sidecar(k) =
  case+ s of
  | ~side_nil() => acc
  | ~side_cons(v, rest) => side_reverse(rest, side_cons(v, acc))

(* ------------------------------------------------------------------ *)
(* The reach of a kept ring: { reaches, why } says whether its last event is at the red *)

fn say_no_reach (title: !text): void = let
  var b : $B.builder_v = $B.create()
  val () = put_string_v(b, "kernel ring (test \"")
  val () = put_text(b, title)
  val () = put_string_v(b, "\": has no reach record (when its last event was, against the red))")
in say_field(b) end

(* A reach record that is a value: no problem when it reaches the red, else its why *)
fn reach_emit {sz:nat} (v: !$J.json(sz), title: !text): void =
  if ~truthy(v) then say_no_reach(title)
  else let
    val reaches = (case+ v of
      | $J.json_obj(ents) => ents_truthy(ents, "reaches")
      | _ => false): bool
  in
    if reaches then ()
    else let
      var b : $B.builder_v = $B.create()
      val () = put_string_v(b, "kernel ring (test \"")
      val () = put_text(b, title)
      val () = put_string_v(b, "\": does not reach the red: ")
      val why = (case+ v of
        | $J.json_obj(ents) => (if ents_truthy(ents, "why") then ents_text(ents, "why", "") else text_of_string("its last event is before it"))
        | _ => text_of_string("its last event is before it")): text
      val () = put_text(b, why)
      val () = text_free(why)
      val () = put_char_v(b, 41)
    in say_field(b) end
  end

(* The reach record in the file at the path *)
fn reach_of_file (path: !text, title: !text): void =
  case+ read_json(path) of
  | ~parsed_none() => say_no_reach(title)
  | ~parsed_ok(v) => let
      val () = reach_emit(v, title)
    in $J.json_free(v) end

(* The `reach` of a record of the runner's reporter; whether it had one *)
fun record_reach {sz:nat} .<sz>. (ents: !$J.json_entries(sz), title: !text): bool =
  case+ ents of
  | $J.json_entries_nil() => false
  | $J.json_entries_cons(k, klen, v, rest) =>
    if arr_is(k, klen, "reach") then let val () = reach_emit(v, title) in true end
    else record_reach(rest, title)

(* The record of the runner for this test, if there is one; then its reach is said (a record of the runner holds a file with
   content and a test name ending with the title) *)
fn record_rescue {sz:nat} (ents: !$J.json_entries(sz), title: !text): bool =
  if ~ents_is(ents, "source", "the runner") then false
  else if ~(ents_kind(ents, "file") = 5) then false
  else let
    val file = ents_text(ents, "file", "")
    val file_ok = (if text_len(file) > 0 then holds(file) else false): bool
    val () = text_free(file)
  in
    if ~file_ok then false
    else let
      val name = ents_text(ents, "test", "undefined")
      val ends = text_ends(name, title)
      val () = text_free(name)
    in
      if ~ends then false
      else let
        val had = record_reach(ents, title)
        val () = (if had then () else say_no_reach(title))
      in true end
    end
  end

fun list_rescue {sz:nat} .<sz>. (lst: !$J.json_list(sz), title: !text): bool =
  case+ lst of
  | $J.json_list_nil() => false
  | $J.json_list_cons(v, rest) => let
      val found = (case+ v of
        | $J.json_obj(ents) => record_rescue(ents, title)
        | _ => false): bool
    in if found then true else list_rescue(rest, title) end

(* The first record, over the files in order, that is the runner's for this title; whether there was one *)
fun side_rescue {n:nat} .<n>. (side: !sidecar(n), title: !text): bool =
  case+ side of
  | side_nil() => false
  | side_cons(v, rest) => let
      val found = (case+ v of
        | $J.json_arr(lst) => list_rescue(lst, title)
        | $J.json_obj(ents) => record_rescue(ents, title)
        | _ => false): bool
    in if found then true else side_rescue(rest, title) end

(* ------------------------------------------------------------------ *)
(* A result's attachments *)

(* What an attachment search found: whether there was one, its path ("" when it has none), whether it carries a body *)
datavtype att_found =
  | att_none of ()
  | att_some of (text, bool)

fun att_first {sz:nat}{sn:nat} .<sz>. (lst: !$J.json_list(sz), name: string sn, need_path: bool): att_found =
  case+ lst of
  | $J.json_list_nil() => att_none()
  | $J.json_list_cons(v, rest) => let
      val here = (case+ v of
        | $J.json_obj(ents) =>
          (if ents_is(ents, "name", name) then
            (if need_path then ents_kind(ents, "path") = 5 && let val p = ents_text(ents, "path", "") val ok = text_len(p) > 0 val () = text_free(p) in ok end
             else true)
          else false)
        | _ => false): bool
    in
      if here then
        (case+ v of
        | $J.json_obj(ents) => let
            val path = (if ents_kind(ents, "path") = 5 then ents_text(ents, "path", "") else text_of_string("")): text
            val body = (if ents_kind(ents, "body") = 5 then let
                val b = ents_text(ents, "body", "")
                val ok = text_len(b) > 0
                val () = text_free(b)
              in ok end else false): bool
          in att_some(path, body) end
        | _ => att_none())
      else att_first(rest, name, need_path)
    end

(* The attachments of a result's object, searched *)
fun ents_att {sz:nat}{sn:nat} .<sz>. (ents: !$J.json_entries(sz), name: string sn, need_path: bool): att_found =
  case+ ents of
  | $J.json_entries_nil() => att_none()
  | $J.json_entries_cons(k, klen, v, rest) =>
    if arr_is(k, klen, "attachments") then
      (case+ v of
      | $J.json_arr(lst) => att_first(lst, name, need_path)
      | _ => ents_att(rest, name, need_path))
    else ents_att(rest, name, need_path)

(* Whether the attachment found is there: its file has content, or the report carries its body *)
fn att_captured (a: !att_found): bool =
  case+ a of
  | att_none() => false
  | att_some(path, body) => (if text_len(path) > 0 then (if holds(path) then true else body) else body)

(* Some attachment of this name whose file has content (the kernel ring), over the whole list *)
fun att_some_held {sz:nat}{sn:nat} .<sz>. (lst: !$J.json_list(sz), name: string sn): bool =
  case+ lst of
  | $J.json_list_nil() => false
  | $J.json_list_cons(v, rest) => let
      val here = (case+ v of
        | $J.json_obj(ents) =>
          (if ents_is(ents, "name", name) then
            (if ents_kind(ents, "path") = 5 then let
                val p = ents_text(ents, "path", "")
                val ok = (if text_len(p) > 0 then holds(p) else false): bool
                val () = text_free(p)
              in ok end else false)
          else false)
        | _ => false): bool
    in if here then true else att_some_held(rest, name) end

fun ents_held {sz:nat}{sn:nat} .<sz>. (ents: !$J.json_entries(sz), name: string sn): bool =
  case+ ents of
  | $J.json_entries_nil() => false
  | $J.json_entries_cons(k, klen, v, rest) =>
    if arr_is(k, klen, "attachments") then
      (case+ v of
      | $J.json_arr(lst) => (if att_some_held(lst, name) then true else ents_held(rest, name))
      | _ => ents_held(rest, name))
    else ents_held(rest, name)

(* ------------------------------------------------------------------ *)
(* What a failed test's capture is made of: Playwright's own (trace, screenshot), the page fixture's and the stall watch's *)

fn part_name (i: int): [sn:nat] string sn =
  if i = 0 then "trace"
  else if i = 1 then "screenshot"
  else if i = 2 then "page-dom"
  else if i = 3 then "page-history"
  else "press-record"

(* Whether part i of the capture is in the result *)
fn part_captured {sz:nat} (ents: !$J.json_entries(sz), i: int): bool = let
  val found = (if i = 0 then ents_att(ents, "trace", false)
    else if i = 1 then ents_att(ents, "screenshot", false)
    else if i = 2 then ents_att(ents, "page-dom", false)
    else if i = 3 then ents_att(ents, "page-history", false)
    else ents_att(ents, "press-record", false)): att_found
  val ok = att_captured(found)
  val () = (case+ found of
    | ~att_none() => ()
    | ~att_some(p, _) => text_free(p))
in ok end

(* The path made relative to the current directory by its components (as path.relative does a normalized path) *)
fn relative_to (cwd: !text, path: !text): text = let
  (* the last position, up to i, where both texts are at a component boundary and equal before it *)
  fun boundary {i:nat}{lc,lp:nat | i <= lc + 1}{b:int} .<lc + 1 - i>.
    (cwd: !text, path: !text, i: int i, lc: int lc, lp: int lp, best: int b): [r:int] int r =
    if i > lc then best
    else if i > lp then best
    else let
      val equal_so_far = (if i = 0 then true else text_at(cwd, i - 1) = text_at(path, i - 1)): bool
    in
      if ~equal_so_far then best
      else let
        val at_c = (if i = lc then true else text_at(cwd, i) = 47): bool
        val at_p = (if i = lp then true else text_at(path, i) = 47): bool
        val best2 = (if at_c && at_p then i else best): [r:int] int r
      in boundary(cwd, path, i + 1, lc, lp, best2) end
    end
  fun slashes {z:nat}{p:nat | p <= z}{c:nat} .<z - p>. (t: !text, p: int p, z: int z, count: int c): [r:nat] int r =
    if p >= z then count
    else slashes(t, p + 1, z, (if text_at(t, p) = 47 then count + 1 else count): [c2:nat] int c2)
  fun copy {z:nat}{p:nat | p <= z} .<z - p>.
    (out: !$B.builder_v >> $B.builder_v, t: !text, p: int p, z: int z): void =
    if p >= z then ()
    else let val () = put_char_v(out, text_at(t, p)) in copy(out, t, p + 1, z) end
  fun ups {k:nat} .<k>. (out: !$B.builder_v >> $B.builder_v, k: int k): void =
    if k <= 0 then ()
    else let
      val () = put_string_v(out, "../")
    in ups(out, k - 1) end
  fn path_copy (path: !text): text = let
    var b : $B.builder_v = $B.create()
    val () = put_text(b, path)
  in text_of_builder(b) end
  val lc = text_len(cwd)
  val lp = text_len(path)
in
  if ~(text_at(path, 0) = 47) then path_copy(path)
  else let
    val k = boundary(cwd, path, 0, lc, lp, ~1)
  in
    if k < 0 then path_copy(path)
    else if k > lc then path_copy(path)
    else if k > lp then path_copy(path)
    else let
      var b : $B.builder_v = $B.create()
      val below_cwd = slashes(cwd, k, lc, 0)
      val () = ups(b, below_cwd)
      val s = (if k < lp then (if text_at(path, k) = 47 then k + 1 else k) else k): [r:int] int r
      val () = (if s >= 0 then (if s < lp then copy(b, path, s, lp) else ()) else ())
    in text_of_builder(b) end
  end
end

(* ------------------------------------------------------------------ *)
(* A failed result in the summary: the first line of its error (no colour codes, at most 200 characters) *)

fn put_first_line {sz:nat} (out: !$B.builder_v >> $B.builder_v, v: !$J.json(sz)): void = let
  val msg = (case+ v of
    | $J.json_obj(ents) => ents_text(ents, "message", "")
    | _ => text_of_string("")): text
  fun loop {n:nat}{i:nat | i <= n} .<n - i>.
    (out: !$B.builder_v >> $B.builder_v, t: !text, n: int n, i: int i, units: int): void =
    if i >= n then ()
    else let
      val b = text_at(t, i)
    in
      if b = 10 then ()
      else if b = 27 && text_at(t, i + 1) = 91 then let
          (* ESC [ digits and semicolons m: a colour code, dropped; anything else is kept *)
          fun code_end {m:nat}{j:int | j >= 0; j <= m} .<m - j>. (t: !text, j: int j, m: int m): [r:int | r >= ~1; r < m; r == ~1 || r >= j] int r =
            if j >= m then ~1
            else let
              val c = text_at(t, j)
            in
              if c = 109 then j
              else if is_digit(c) || c = 59 then code_end(t, j + 1, m)
              else ~1
            end
          val z = (if i + 2 <= n then code_end(t, i + 2, n) else ~1): [r:int | r >= ~1; r < n; r == ~1 || r >= i + 2] int r
        in
          if z >= 0 then loop(out, t, n, z + 1, units)
          else let
            val () = put_char_v(out, b)
          in loop(out, t, n, i + 1, units + 1) end
        end
      else let
        val u = units_of(b)
      in
        if units + u > 200 then ()
        else let
          val () = put_char_v(out, b)
        in loop(out, t, n, i + 1, units + u) end
      end
    end
  val () = loop(out, msg, text_len(msg), 0, 0)
in text_free(msg) end

fun ents_first_error {sz:nat} .<sz>. (out: !$B.builder_v >> $B.builder_v, ents: !$J.json_entries(sz)): void =
  case+ ents of
  | $J.json_entries_nil() => ()
  | $J.json_entries_cons(k, klen, v, rest) =>
    if arr_is(k, klen, "errors") then
      (case+ v of
      | $J.json_arr(lst) =>
        (case+ lst of
        | $J.json_list_cons(first, _) => put_first_line(out, first)
        | $J.json_list_nil() => ())
      | _ => ())
    else ents_first_error(out, rest)


(* ------------------------------------------------------------------ *)
(* The walk of a report: suites, their specs, the tests, the results *)

(* The lines of a failed result's capture, one for each part *)
fn summary_part {sz:nat}
  (out: !$B.builder_v >> $B.builder_v, ents: !$J.json_entries(sz), cwd: !text, i: int): void = let
    val name = part_name(i)
    val () = put_string_v(out, "  * ")
    val () = put_string_v(out, name)
    val () = put_string_v(out, ": ")
    val found = (if i = 0 then ents_att(ents, "trace", false)
      else if i = 1 then ents_att(ents, "screenshot", false)
      else if i = 2 then ents_att(ents, "page-dom", false)
      else if i = 3 then ents_att(ents, "page-history", false)
      else ents_att(ents, "press-record", false)): att_found
    val ok = att_captured(found)
    val () = (if ok then
        (case+ found of
        | att_some(path, _) =>
          (if text_len(path) > 0 then let
              val shown = relative_to(cwd, path)
              val () = (if text_len(shown) > 0 then let
                  val () = put_char_v(out, 96)
                  val () = put_text(out, shown)
                in put_char_v(out, 96) end
                else put_string_v(out, "in the report"))
            in text_free(shown) end
          else put_string_v(out, "in the report"))
        | att_none() => ())
      else put_string_v(out, "**missing**"))
    val () = (case+ found of
      | ~att_none() => ()
      | ~att_some(p, _) => text_free(p))
    val () = put_char_v(out, 10)
in () end

(* The line of a failed result in the summary, and the files of its capture *)
fn summary_result {sz:nat}
  (ents: !$J.json_entries(sz), file: !text, line: !text, title: !text, project: !text, cwd: !text,
   out: !$B.builder_v >> $B.builder_v): void = let
  val () = put_string_v(out, "* `")
  val () = put_text(out, file)
  val () = put_char_v(out, 58)
  val () = put_text(out, line)
  val () = put_string_v(out, "` ")
  val () = put_text(out, title)
  val () = put_string_v(out, " (project `")
  val () = put_text(out, project)
  val () = put_string_v(out, "`, ")
  val status = ents_text(ents, "status", "undefined")
  val () = put_text(out, status)
  val () = text_free(status)
  val () = put_string_v(out, "): ")
  val () = ents_first_error(out, ents)
  val () = put_char_v(out, 10)
  val () = summary_part(out, ents, cwd, 0)
  val () = summary_part(out, ents, cwd, 1)
  val () = summary_part(out, ents, cwd, 2)
  val () = summary_part(out, ents, cwd, 3)
  val () = summary_part(out, ents, cwd, 4)
in !g_lines := !g_lines + 1 end



fn say_no_record {sz:nat} (ents: !$J.json_entries(sz), title: !text): void = let
  var b : $B.builder_v = $B.create()
  val st = ents_text(ents, "status", "undefined")
  val () = put_string_v(b, "kernel ring (test \"")
  val () = put_text(b, title)
  val () = put_string_v(b, "\" ended ")
  val () = put_text(b, st)
  val () = put_string_v(b, " and left no record: the worker wrote none and the runner's reporter wrote none)")
  val () = text_free(st)
in say_field(b) end

(* The missing evidence of a result that did not end as expected *)
fn missing_of_result {nside:nat} {sz:nat}
  (ents: !$J.json_entries(sz), title: !text, status: int, side: !sidecar(nside)): void = let
  (* a plain failure has its whole capture, or the job says which part is missing (quire#1008) *)
  val () = (if !g_require_capture && status = 2 then let
      fn part_note (absent: !$B.builder_v >> $B.builder_v, ents: !$J.json_entries(sz), i: int): void =
        if part_captured(ents, i) then ()
        else let
          val () = (if $B.length(absent) > 0 then put_string_v(absent, ", no ") else ())
        in put_string_v(absent, part_name(i)) end
      var absent : $B.builder_v = $B.create()
      val () = part_note(absent, ents, 0)
      val () = part_note(absent, ents, 1)
      val () = part_note(absent, ents, 2)
      val () = part_note(absent, ents, 3)
      val () = part_note(absent, ents, 4)
      val names = text_of_builder(absent)
    in
      if text_len(names) > 0 then let
        var b : $B.builder_v = $B.create()
        val () = put_string_v(b, "failure capture (test \"")
        val () = put_text(b, title)
        val () = put_string_v(b, "\" failed and left no ")
        val () = put_text(b, names)
        val () = put_char_v(b, 41)
        val () = text_free(names)
      in say_field(b) end
      else text_free(names)
    end else ())
  val named = ents_held(ents, "flight-kernel")
  val handled = (if named then true else side_rescue(side, title)): bool
in
  if ~handled then say_no_record(ents, title)
  else if named then
    (* the ring has to reach the red: a ring that ends before it has content and no evidence *)
    (case+ ents_att(ents, "flight-kernel-reach", true) of
    | ~att_none() => say_no_reach(title)
    | ~att_some(path, _) => let
        val () = reach_of_file(path, title)
      in text_free(path) end)
  else ()
end

(* "EVIDENCE MISSING: x" or "PREFLIGHT FAILED: x" in the error's message: `x (<tail>)` *)
fun errors_of {sz:nat} .<sz>. (lst: !$J.json_list(sz), title: !text, before_any_test: bool): void =
  case+ lst of
  | $J.json_list_nil() => ()
  | $J.json_list_cons(v, rest) => let
      val () = (case+ v of
        | $J.json_obj(ents) => let
            val msg = (if ents_truthy(ents, "message") then ents_text(ents, "message", "") else text_of_string("")): text
            val @(from, which) = marker_from(msg, 0, text_len(msg))
            val () = (if which > 0 then let
                var b : $B.builder_v = $B.create()
                val () = put_group(b, msg, from)
                val () = (if before_any_test then
                    (if which = 1 then put_string_v(b, " (evidence missing, before any test)")
                     else put_string_v(b, " (preflight failed, before any test)"))
                  else let
                    val () = put_string_v(b, " (test: ")
                    val () = put_text(b, title)
                  in put_char_v(b, 41) end)
              in say_field(b) end else ())
          in text_free(msg) end
        | _ => ())
    in errors_of(rest, title, before_any_test) end

fun ents_errors {sz:nat} .<sz>. (ents: !$J.json_entries(sz), title: !text, before_any_test: bool): void =
  case+ ents of
  | $J.json_entries_nil() => ()
  | $J.json_entries_cons(k, klen, v, rest) => let
      val () = (if arr_is(k, klen, "errors") then
          (case+ v of
          | $J.json_arr(lst) => errors_of(lst, title, before_any_test)
          | _ => ())
        else ())
    in ents_errors(rest, title, before_any_test) end

fn result_one {nside:nat} {sz:nat}
  (ents: !$J.json_entries(sz), file: !text, line: !text, title: !text, project: !text, cwd: !text,
   expected: int, out: !$B.builder_v >> $B.builder_v, side: !sidecar(nside)): void = let
  val status = ents_status(ents, "status")
  val unexpected = (if status = 1 || status = 4 then false else status <> expected): bool
in
  if !g_mode = 1 then
    (if unexpected then summary_result(ents, file, line, title, project, cwd, out) else ())
  else let
    val () = ents_errors(ents, title, false)
  in if unexpected then missing_of_result(ents, title, status, side) else () end
end

fun results_each {nside:nat} {sz:nat} .<sz>.
  (lst: !$J.json_list(sz), file: !text, line: !text, title: !text, project: !text, cwd: !text,
   expected: int, out: !$B.builder_v >> $B.builder_v, side: !sidecar(nside)): void =
  case+ lst of
  | $J.json_list_nil() => ()
  | $J.json_list_cons(v, rest) => let
      val () = (case+ v of
        | $J.json_obj(ents) => result_one(ents, file, line, title, project, cwd, expected, out, side)
        | _ => ())
    in results_each(rest, file, line, title, project, cwd, expected, out, side) end

fun test_results {nside:nat} {sz:nat} .<sz>.
  (ents: !$J.json_entries(sz), file: !text, line: !text, title: !text, project: !text, cwd: !text,
   expected: int, out: !$B.builder_v >> $B.builder_v, side: !sidecar(nside)): void =
  case+ ents of
  | $J.json_entries_nil() => ()
  | $J.json_entries_cons(k, klen, v, rest) => let
      val () = (if arr_is(k, klen, "results") then
          (case+ v of
          | $J.json_arr(lst) => results_each(lst, file, line, title, project, cwd, expected, out, side)
          | _ => ())
        else ())
    in test_results(rest, file, line, title, project, cwd, expected, out, side) end

fn test_one {nside:nat} {sz:nat}
  (ents: !$J.json_entries(sz), file: !text, line: !text, title: !text, cwd: !text,
   out: !$B.builder_v >> $B.builder_v, side: !sidecar(nside)): void = let
  val expected = ents_status(ents, "expectedStatus")
  val project = ents_text(ents, "projectName", "undefined")
  val () = test_results(ents, file, line, title, project, cwd, expected, out, side)
in text_free(project) end

fun tests_each {nside:nat} {sz:nat} .<sz>.
  (lst: !$J.json_list(sz), file: !text, line: !text, title: !text, cwd: !text,
   out: !$B.builder_v >> $B.builder_v, side: !sidecar(nside)): void =
  case+ lst of
  | $J.json_list_nil() => ()
  | $J.json_list_cons(v, rest) => let
      val () = (case+ v of
        | $J.json_obj(ents) => test_one(ents, file, line, title, cwd, out, side)
        | _ => ())
    in tests_each(rest, file, line, title, cwd, out, side) end

fun spec_tests {nside:nat} {sz:nat} .<sz>.
  (ents: !$J.json_entries(sz), file: !text, line: !text, title: !text, cwd: !text,
   out: !$B.builder_v >> $B.builder_v, side: !sidecar(nside)): void =
  case+ ents of
  | $J.json_entries_nil() => ()
  | $J.json_entries_cons(k, klen, v, rest) => let
      val () = (if arr_is(k, klen, "tests") then
          (case+ v of
          | $J.json_arr(lst) => tests_each(lst, file, line, title, cwd, out, side)
          | _ => ())
        else ())
    in spec_tests(rest, file, line, title, cwd, out, side) end

fn spec_one {nside:nat} {sz:nat}
  (ents: !$J.json_entries(sz), cwd: !text, out: !$B.builder_v >> $B.builder_v, side: !sidecar(nside)): void = let
  val title = ents_text(ents, "title", "undefined")
  val file = ents_text(ents, "file", "undefined")
  val line = ents_text(ents, "line", "undefined")
  val () = spec_tests(ents, file, line, title, cwd, out, side)
  val () = text_free(title)
  val () = text_free(file)
in text_free(line) end

fun specs_each {nside:nat} {sz:nat} .<sz>.
  (lst: !$J.json_list(sz), cwd: !text, out: !$B.builder_v >> $B.builder_v, side: !sidecar(nside)): void =
  case+ lst of
  | $J.json_list_nil() => ()
  | $J.json_list_cons(v, rest) => let
      val () = (case+ v of
        | $J.json_obj(ents) => spec_one(ents, cwd, out, side)
        | _ => ())
    in specs_each(rest, cwd, out, side) end

fun suite_specs {nside:nat} {sz:nat} .<sz>.
  (ents: !$J.json_entries(sz), cwd: !text, out: !$B.builder_v >> $B.builder_v, side: !sidecar(nside)): void =
  case+ ents of
  | $J.json_entries_nil() => ()
  | $J.json_entries_cons(k, klen, v, rest) => let
      val () = (if arr_is(k, klen, "specs") then
          (case+ v of
          | $J.json_arr(lst) => specs_each(lst, cwd, out, side)
          | _ => ())
        else ())
    in suite_specs(rest, cwd, out, side) end

(* A suite: its specs, then its child suites *)
fun suite_one {nside:nat} {sz:nat} .<sz, 2>.
  (ents: !$J.json_entries(sz), cwd: !text, out: !$B.builder_v >> $B.builder_v, side: !sidecar(nside)): void = let
  val () = suite_specs(ents, cwd, out, side)
in suite_children(ents, cwd, out, side) end

and suite_children {nside:nat} {sz:nat} .<sz, 1>.
  (ents: !$J.json_entries(sz), cwd: !text, out: !$B.builder_v >> $B.builder_v, side: !sidecar(nside)): void =
  case+ ents of
  | $J.json_entries_nil() => ()
  | $J.json_entries_cons(k, klen, v, rest) => let
      val () = (if arr_is(k, klen, "suites") then
          (case+ v of
          | $J.json_arr(lst) => suites_each(lst, cwd, out, side)
          | _ => ())
        else ())
    in suite_children(rest, cwd, out, side) end

and suites_each {nside:nat} {sz:nat} .<sz, 0>.
  (lst: !$J.json_list(sz), cwd: !text, out: !$B.builder_v >> $B.builder_v, side: !sidecar(nside)): void =
  case+ lst of
  | $J.json_list_nil() => ()
  | $J.json_list_cons(v, rest) => let
      val () = (case+ v of
        | $J.json_obj(ents) => suite_one(ents, cwd, out, side)
        | _ => ())
    in suites_each(rest, cwd, out, side) end

fn report_ents {nside:nat} {sz:nat}
  (ents: !$J.json_entries(sz), cwd: !text, out: !$B.builder_v >> $B.builder_v, side: !sidecar(nside)): void = let
  val () = (if !g_mode = 0 then let
      val none = text_of_string("")
    in let val () = ents_errors(ents, none, true) in text_free(none) end end else ())
in suite_children(ents, cwd, out, side) end

(* ------------------------------------------------------------------ *)
(* Files: the reports and the records of the runner *)

fn handle_report {nside:nat} (path: !text, cwd: !text, out: !$B.builder_v >> $B.builder_v, side: !sidecar(nside)): void =
  case+ read_json(path) of
  | ~parsed_none() => ()
  | ~parsed_ok(v) => let
      val () = (case+ v of
        | $J.json_obj(ents) =>
          (if ents_truthy(ents, "suites") then let
              val () = (if !g_mode = 0 then !g_reports := !g_reports + 1 else ())
            in report_ents(ents, cwd, out, side) end
          else ())
        | _ => ())
    in $J.json_free(v) end

fn handle_record (path: !text, side: &side_v >> side_v): void =
  case+ read_json(path) of
  | ~parsed_none() => ()
  | ~parsed_ok(v) => (side := side_cons(v, side))

(* runner-evidence-<digits>.json *)
fn is_record_name (t: !text): bool = let
  val n = text_len(t)
  fun digits {p:nat} .<p>. (t: !text, p: int p): [r:nat] int r =
    if p <= 0 then 0
    else if is_digit(text_at(t, p - 1)) then digits(t, p - 1) + 1
    else 0
in
  if ~text_ends_with(t, ".json") then false
  else let
    val stop = n - 5
    val k = (if stop > 0 then digits(t, stop) else 0): [r:nat] int r
  in
    if k <= 0 then false
    else if stop - k < 16 then false
    else text_has_at(t, stop - k - 16, "runner-evidence-")
  end
end

(* The reports (.json files) below the directory, in the order of readdir (sorted by name, a directory where it stands) *)
fun walk_dir {nside:nat} {d:nat} .<d, 1, 0>. (depth: int d, dir: !text, cwd: !text, out: !$B.builder_v >> $B.builder_v, side: !sidecar(nside)): void =
  case+ list_dir(dir) of
  | ~$R.err(_) => ()
  | ~$R.ok(es) => let
      val n = $F.entries_count(es)
      val () = walk_loop(depth, dir, cwd, out, side, es, n, 0)
    in $F.entries_free(es) end

and walk_loop {nside:nat} {d:nat}{n:nat}{i:nat | i <= n} .<d, 0, n - i>.
  (depth: int d, dir: !text, cwd: !text, out: !$B.builder_v >> $B.builder_v, side: !sidecar(nside),
   es: !$F.entries(n), n: int n, i: int i): void =
  if i >= n then ()
  else let
    val name = entry_text(es, i)
    val () = (if is_dot_name(name) then ()
      else let
        val child = path_join(dir, name)
        val () = (case+ list_dir(child) of
          | ~$R.ok(sub) => let
              val () = $F.entries_free(sub)
            in (if depth > 0 then walk_dir(depth - 1, child, cwd, out, side) else ()) end
          | ~$R.err(_) => (if text_ends_with(child, ".json") then handle_report(child, cwd, out, side) else ()))
      in text_free(child) end)
    val () = text_free(name)
  in walk_loop(depth, dir, cwd, out, side, es, n, i + 1) end

(* The records of the runner (runner-evidence-<n>.json) below the directory, kept in side *)
fun walk_records {d:nat} .<d, 1, 0>. (depth: int d, dir: !text, side: &side_v >> side_v): void =
  case+ list_dir(dir) of
  | ~$R.err(_) => ()
  | ~$R.ok(es) => let
      val n = $F.entries_count(es)
      val () = records_loop(depth, dir, side, es, n, 0)
    in $F.entries_free(es) end

and records_loop {d:nat}{n:nat}{i:nat | i <= n} .<d, 0, n - i>.
  (depth: int d, dir: !text, side: &side_v >> side_v, es: !$F.entries(n), n: int n, i: int i): void =
  if i >= n then ()
  else let
    val name = entry_text(es, i)
    val () = (if is_dot_name(name) then ()
      else let
        val child = path_join(dir, name)
        val () = (case+ list_dir(child) of
          | ~$R.ok(sub) => let
              val () = $F.entries_free(sub)
            in (if depth > 0 then walk_records(depth - 1, child, side) else ()) end
          | ~$R.err(_) => (if is_record_name(child) then handle_record(child, side) else ()))
      in text_free(child) end)
    val () = text_free(name)
  in records_loop(depth, dir, side, es, n, i + 1) end

(* ------------------------------------------------------------------ *)
(* The arguments: argv[0], then NUL-terminated strings back to back in 4096 bytes *)

val g_sanitizer_a = ref<[n:int] int n>(~1)
val g_sanitizer_z = ref<[n:int] int n>(~1)
val g_results_a = ref<[n:int] int n>(~1)
val g_results_z = ref<[n:int] int n>(~1)
val g_summary_a = ref<[n:int] int n>(~1)
val g_summary_z = ref<[n:int] int n>(~1)
val g_group_a = ref<[n:int] int n>(~1)
val g_group_z = ref<[n:int] int n>(~1)
val g_have_summary = ref<bool>(false)
val g_require_report = ref<bool>(false)

fun nul_at {l:agz}{p:nat | p <= 4096} .<4096 - p>.
  (buf: !$A.borrow(byte, l, 4096), p: int p, k: int): [r:nat | p <= r; r <= 4096] int r =
  if p >= 4096 then p
  else if p >= k then p
  else if peek(buf, p, 4096) = 0 then p
  else nul_at(buf, p + 1, k)

fn arg_is {l:agz}{a,z:int}{sn:nat} (bv: !$A.borrow(byte, l, 4096), a: int a, z: int z, s: string sn): bool = let
  fun loop {k:nat | k <= sn}{j:nat | j <= k} .<k - j>.
    (bv: !$A.borrow(byte, l, 4096), a: int a, s: string sn, k: int k, j: int j): bool =
    if j >= k then true
    else if peek(bv, a + j, 4096) = char2int0(string_get_at(s, j)) then loop(bv, a, s, k, j + 1)
    else false
  val sl = g1u2i(string1_length(s))
in
  if z - a = sl then loop(bv, a, s, sl, 0) else false
end

(* The text of the argument bv[a, z) *)
fn text_of_args {l:agz}{a:int} (bv: !$A.borrow(byte, l, 4096), a: int a, z: int): text = let
  var b : $B.builder_v = $B.create()
  val () = put_range_v(bv, a, z, 4096, b)
in text_of_builder(b) end

(* The arguments after argv[0], from p: the options set the slots, and each other argument is a path, handed to visit when
   visiting (mode 1) *)
fun parse_args {nside:nat} {l:agz}{am:nat | am <= 4096}{p:nat | p <= 4096} .<4096 - p>.
  (bv: !$A.borrow(byte, l, 4096), am: int am, p: int p, want: int, visiting: bool,
   cwd: !text, out: !$B.builder_v >> $B.builder_v, side: !sidecar(nside)): void =
  if p >= am then ()
  else let
    val z = nul_at(bv, p, am)
    val nx = (if z + 1 > 4096 then 4096 else z + 1): [r:nat | r <= 4096; r > p] int r
  in
    if want = 1 then let
      val () = (!g_sanitizer_a := p)
      val () = (!g_sanitizer_z := z)
    in parse_args(bv, am, nx, 0, visiting, cwd, out, side) end
    else if want = 2 then let
      val () = (!g_results_a := p)
      val () = (!g_results_z := z)
    in parse_args(bv, am, nx, 0, visiting, cwd, out, side) end
    else if want = 3 then let
      val () = (!g_summary_a := p)
      val () = (!g_summary_z := z)
      val () = (!g_have_summary := true)
    in parse_args(bv, am, nx, 0, visiting, cwd, out, side) end
    else if want = 4 then let
      val () = (!g_group_a := p)
      val () = (!g_group_z := z)
    in parse_args(bv, am, nx, 0, visiting, cwd, out, side) end
    else if arg_is(bv, p, z, "--sanitizer") then parse_args(bv, am, nx, 1, visiting, cwd, out, side)
    else if arg_is(bv, p, z, "--results") then parse_args(bv, am, nx, 2, visiting, cwd, out, side)
    else if arg_is(bv, p, z, "--summary") then parse_args(bv, am, nx, 3, visiting, cwd, out, side)
    else if arg_is(bv, p, z, "--group") then parse_args(bv, am, nx, 4, visiting, cwd, out, side)
    else if arg_is(bv, p, z, "--require-capture") then let
      val () = (!g_require_capture := true)
    in parse_args(bv, am, nx, 0, visiting, cwd, out, side) end
    else if arg_is(bv, p, z, "--require-report") then let
      val () = (!g_require_report := true)
    in parse_args(bv, am, nx, 0, visiting, cwd, out, side) end
    else let
      val () = (if visiting then let
          val path = text_of_args(bv, p, z)
          val () = (case+ list_dir(path) of
            | ~$R.ok(es) => let
                val () = $F.entries_free(es)
              in walk_dir(64, path, cwd, out, side) end
            | ~$R.err(_) => handle_report(path, cwd, out, side))
        in text_free(path) end else ())
    in parse_args(bv, am, nx, 0, visiting, cwd, out, side) end
  end


(* ------------------------------------------------------------------ *)
(* Small files read as text, and the sanitizer's reports *)

datavtype maybe_text =
  | mt_some of text
  | mt_none of ()

(* The file's text, trimmed (JS's trim); with strip, a leading `EVIDENCE MISSING: ` taken off. At most 524288 bytes are kept. *)
fn read_trimmed (path: !text, strip: bool): maybe_text =
  case+ whole_of_text(path) of
  | ~whole_err(_) => mt_none()
  | ~whole_ok{la,l}{mm}{nn}(ar, p, m, n) => let
      val @(fz, bv) = $A.freeze<byte>(p)
      fun front {l:agz}{mm:pos}{q:nat | q <= mm} .<mm - q>.
        (bv: !$A.borrow(byte, l, mm), mm: int mm, q: int q, n: int): [r:nat | q <= r; r <= mm] int r =
        if q >= mm then q
        else if q >= n then q
        else if is_space(peek(bv, q, mm)) then front(bv, mm, q + 1, n)
        else q
      fun back {l:agz}{mm:pos}{a:nat}{q:nat | a <= q; q <= mm} .<q - a>.
        (bv: !$A.borrow(byte, l, mm), mm: int mm, a: int a, q: int q): [r:nat | a <= r; r <= q] int r =
        if q <= a then a
        else if is_space(peek(bv, q - 1, mm)) then back(bv, mm, a, q - 1)
        else q
      val [a:int] a = front(bv, m, 0, n)
      val qq = (if a <= n then n else a): [r:nat | a <= r; r <= mm] int r
      val z = back(bv, m, a, qq)
      val skip = (if strip then
          (if peek(bv, a, m) = 69 && peek(bv, a + 1, m) = 86 && peek(bv, a + 2, m) = 73 && peek(bv, a + 3, m) = 68
            && peek(bv, a + 4, m) = 69 && peek(bv, a + 5, m) = 78 && peek(bv, a + 6, m) = 67 && peek(bv, a + 7, m) = 69
            && peek(bv, a + 8, m) = 32 && peek(bv, a + 9, m) = 77 && peek(bv, a + 10, m) = 73 && peek(bv, a + 11, m) = 83
            && peek(bv, a + 12, m) = 83 && peek(bv, a + 13, m) = 73 && peek(bv, a + 14, m) = 78 && peek(bv, a + 15, m) = 71
            && peek(bv, a + 16, m) = 58 && peek(bv, a + 17, m) = 32 && a + 18 <= z then a + 18 else a)
        else a): [r:int] int r
      var b : $B.builder_v = $B.create()
      val () = put_range_v(bv, skip, z, m, b)
      val () = $A.drop<byte>(fz, bv)
      val () = whole_free(ar, $A.thaw<byte>(fz))
    in mt_some(text_of_builder(b)) end

(* A file that is there is the monitor's note of a fatal failure *)
fn fatal_note (): void = let
  val path = text_of_string("flight-watchdog/FATAL.txt")
in
  (if file_there(path) then
    (case+ read_trimmed(path, true) of
    | ~mt_none() => ()
    | ~mt_some(t) => let
        var b : $B.builder_v = $B.create()
        val () = put_text(b, t)
        val () = text_free(t)
      in say_field(b) end)
  else ())
  ; text_free(path)
end

(* The records of captures that went on without the ring lock (flight-tracefs.js, ring lock) *)
fn lock_notes (): void = let
  val dir = text_of_string("flight-watchdog")
  fun loop {n:nat}{i:nat | i <= n} .<n - i>.
    (dir: !text, es: !$F.entries(n), n: int n, i: int i): void =
    if i >= n then ()
    else let
      val name = entry_text(es, i)
      val () = (if text_has_at(name, 0, "ring-lock-failed-") then let
          val path = path_join(dir, name)
          val () = (case+ read_trimmed(path, false) of
            | ~mt_none() => let
                var b : $B.builder_v = $B.create()
                val () = put_string_v(b, "ring lock (; files ring-lock-failed-*)")
              in say_field(b) end
            | ~mt_some(t) => let
                var b : $B.builder_v = $B.create()
                val () = put_string_v(b, "ring lock (")
                val () = put_text(b, t)
                val () = put_string_v(b, "; files ring-lock-failed-*)")
                val () = text_free(t)
              in say_field(b) end)
        in text_free(path) end else ())
      val () = text_free(name)
    in loop(dir, es, n, i + 1) end
in
  (case+ list_dir(dir) of
  | ~$R.err(_) => ()
  | ~$R.ok(es) => let
      val () = loop(dir, es, $F.entries_count(es), 0)
    in $F.entries_free(es) end)
  ; text_free(dir)
end

(* "ERROR: " or "WARNING: " at q, then a run of word characters that holds "Sanitizer": where the run begins, or ~1 *)
fn sanitizer_line_at {l:agz}{m:pos}{q:int} (bv: !$A.borrow(byte, l, m), m: int m, q: int q): int = let
  fun has_word {f:int}{k:nat}{j:nat | j <= k} .<k - j>.
    (bv: !$A.borrow(byte, l, m), m: int m, from: int f, k: int k, j: int j): bool =
    if j >= k then false
    else if peek(bv, from + j, m) = 83 && peek(bv, from + j + 1, m) = 97 && peek(bv, from + j + 2, m) = 110
      && peek(bv, from + j + 3, m) = 105 && peek(bv, from + j + 4, m) = 116 && peek(bv, from + j + 5, m) = 105
      && peek(bv, from + j + 6, m) = 122 && peek(bv, from + j + 7, m) = 101 && peek(bv, from + j + 8, m) = 114 then true
    else has_word(bv, m, from, k, j + 1)
  fun run {p:nat | p <= m} .<m - p>. (bv: !$A.borrow(byte, l, m), m: int m, p: int p): [r:nat | p <= r; r <= m] int r =
    if p >= m then p
    else if is_word(peek(bv, p, m)) then run(bv, m, p + 1)
    else p
  val error_at = (peek(bv, q, m) = 69 && peek(bv, q + 1, m) = 82 && peek(bv, q + 2, m) = 82 && peek(bv, q + 3, m) = 79
    && peek(bv, q + 4, m) = 82 && peek(bv, q + 5, m) = 58 && peek(bv, q + 6, m) = 32): bool
  val warning_at = (peek(bv, q, m) = 87 && peek(bv, q + 1, m) = 65 && peek(bv, q + 2, m) = 82 && peek(bv, q + 3, m) = 78
    && peek(bv, q + 4, m) = 73 && peek(bv, q + 5, m) = 78 && peek(bv, q + 6, m) = 71 && peek(bv, q + 7, m) = 58
    && peek(bv, q + 8, m) = 32): bool
  val from = (if error_at then q + 7 else if warning_at then q + 9 else ~1): [r:int] int r
in
  if from < 0 then ~1
  else if from > m then ~1
  else let
    val stop = run(bv, m, from)
  in if has_word(bv, m, from, stop - from, 0) then from else ~1 end
end

fun find_line {l:agz}{m:pos}{n:nat | n <= m}{q:nat | q <= n} .<n - q>.
  (bv: !$A.borrow(byte, l, m), m: int m, n: int n, q: int q): [r:int] int r =
  if q >= n then ~1
  else if sanitizer_line_at(bv, m, q) >= 0 then q
  else find_line(bv, m, n, q + 1)

fun line_stop {l:agz}{m:pos}{n:nat | n <= m}{q:nat | q <= n} .<n - q>.
  (bv: !$A.borrow(byte, l, m), m: int m, n: int n, q: int q): [r:nat | q <= r; r <= n] int r =
  if q >= n then q
  else if peek(bv, q, m) = 10 then q
  else line_stop(bv, m, n, q + 1)

(* The first 1500 characters (UTF-16 units) of bv[p, n) *)
fun print_head {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (bv: !$A.borrow(byte, l, m), m: int m, n: int n, p: int p, units: int): void =
  if p >= n then ()
  else let
    val b = peek(bv, p, m)
    val u = units_of(b)
  in
    if units + u > 1500 then ()
    else let
      val () = print_char(int2char0(b))
    in print_head(bv, m, n, p + 1, units + u) end
  end

(* One sanitizer report: its ERROR or WARNING line, else its path, and its head *)
fn sanitizer_report (path: !text): void = let
  val () = print! ("::error title=SANITIZER REPORT::SANITIZER REPORT: ")
in
  case+ whole_of_text(path) of
  | ~whole_err(_) => let
      val () = print_text(path)
    in println!(); println!() end
  | ~whole_ok{la,l}{mm}{nn}(ar, p, m, n) => let
      val @(fz, bv) = $A.freeze<byte>(p)
      val q = find_line(bv, m, n, 0)
      val () = (if q >= 0 then (if q <= n then let
            val z = line_stop(bv, m, n, q)
          in print_range(bv, m, q, z) end else ())
        else print_text(path))
      val () = println! ()
      val () = print_head(bv, m, n, 0, 0)
      val () = println! ()
      val () = $A.drop<byte>(fz, bv)
    in whole_free(ar, $A.thaw<byte>(fz)) end
end

fn sanitizer_name (t: !text): bool =
  text_has_at(t, 0, "asan.") || text_has_at(t, 0, "tsan.") || text_has_at(t, 0, "ubsan.") || text_has_at(t, 0, "msan.")

(* The reports a sanitizer wrote in the directory: whether there is one *)
fn sanitizer_mode (dir: !text): bool = let
  fun loop {n:nat}{i:nat | i <= n} .<n - i>.
    (dir: !text, es: !$F.entries(n), n: int n, i: int i, found: bool): bool =
    if i >= n then found
    else let
      val name = entry_text(es, i)
      val here = sanitizer_name(name)
      val () = (if here then let
          val path = path_join(dir, name)
          val () = sanitizer_report(path)
        in text_free(path) end else ())
      val () = text_free(name)
    in loop(dir, es, n, i + 1, found || here) end
in
  case+ list_dir(dir) of
  | ~$R.err(_) => false
  | ~$R.ok(es) => let
      val r = loop(dir, es, $F.entries_count(es), 0, false)
    in let val () = $F.entries_free(es) in r end end
end

(* ------------------------------------------------------------------ *)
(* The summary of the failed tests: to $GITHUB_STEP_SUMMARY, else to standard output *)

(* The value of $GITHUB_STEP_SUMMARY as text (empty when it is not set); at most 4094 bytes *)
fn env_read {l:agz}{nn:pos | nn < 1048576} (nbv: !$A.borrow(byte, l, nn), nn: int nn): text = let
  val buf = $A.alloc<byte>(4096)
  val got = $E.get(nbv, nn, buf, 4096)
  val k = (case+ got of
    | ~$R.some(k) => k
    | ~$R.none() => 0): [k:nat | k <= 4096] int k
  val t = text_of_arr(buf, k)
  val () = $A.free<byte>(buf)
in t end

fn env_of_path (path: cpath): text =
  case+ path of
  | ~cpath_none() => text_of_string("")
  | ~cpath_ok(na, nn) => let
      val @(fz, nbv) = $A.freeze<byte>(na)
      val r = env_read(nbv, nn)
      val () = $A.drop<byte>(fz, nbv)
      val () = $A.free<byte>($A.thaw<byte>(fz))
    in r end

fn summary_file (): text = let
  val name = text_of_string("GITHUB_STEP_SUMMARY")
  val t = env_of_path(cpath_of(name))
  val () = text_free(name)
in t end

(* t[p, z) written to the builder *)
fun put_span {p:int}{z:int | p <= z} .<z - p>.
  (out: !$B.builder_v >> $B.builder_v, t: !text, p: int p, z: int z): void =
  if p >= z then ()
  else let val () = put_char_v(out, text_at(t, p)) in put_span(out, t, p + 1, z) end

(* One artifact name, t[start, stop), when it is not empty: in backticks, after a comma when it is not the first *)
fn put_piece {s,e:int} (out: !$B.builder_v >> $B.builder_v, t: !text, start: int s, stop: int e, count: int): int =
  if start < stop then let
    val () = (if count > 0 then put_string_v(out, ", ") else ())
    val () = put_char_v(out, 96)
    val () = put_span(out, t, start, stop)
    val () = put_char_v(out, 96)
  in count + 1 end
  else count

(* The summary's lead: the title, and the artifacts that hold the files (comma separated, the empty names left out) *)
fn summary_head (group: !text, artifacts: !text): $B.builder_v = let
  fun names {n:nat}{i:nat | i <= n}{s:int} .<n - i>.
    (out: !$B.builder_v >> $B.builder_v, t: !text, n: int n, i: int i, start: int s, count: int): int =
    if i >= n then put_piece(out, t, start, i, count)
    else if text_at(t, i) = 44 then names(out, t, n, i + 1, i + 1, put_piece(out, t, start, i, count))
    else names(out, t, n, i + 1, start, count)
  var b : $B.builder_v = $B.create()
  val () = put_string_v(b, "### e2e")
  val () = (if text_len(group) > 0 then let
      val () = put_string_v(b, " (")
      val () = put_text(b, group)
    in put_char_v(b, 41) end else ())
  val () = put_string_v(b, ": failed tests and what was kept of each\n\nArtifacts of this run: ")
  var list : $B.builder_v = $B.create()
  val count = names(list, artifacts, text_len(artifacts), 0, 0, 0)
  val listed = text_of_builder(list)
  val () = (if count > 0 then put_text(b, listed) else put_string_v(b, "none named"))
  val () = text_free(listed)
  val () = put_string_v(b, ". `npx playwright show-trace <trace.zip>` opens a trace (its DOM snapshots, console and network).\n\n")
in b end

(* The summary, to its sink *)
fn emit_summary (head: $B.builder_v, body: !text): void = let
  val path = summary_file()
in
  if text_len(path) > 0 then let
      val _ = append_builder(path, head)
      var again : $B.builder_v = $B.create()
      val () = put_text(again, body)
      val _ = append_builder(path, again)
      var tail : $B.builder_v = $B.create()
      val () = put_char_v(tail, 10)
      val _ = append_builder(path, tail)
    in text_free(path) end
  else let
      val () = print_builder(head)
      val () = print_text(body)
      val () = println! ()
    in text_free(path) end
end

(* ------------------------------------------------------------------ *)
(* The run *)

(* The records of the runner in <results>/runner-evidence, in the order of the walk *)
fn load_records (results: !text): side_v = let
  val leaf = text_of_string("runner-evidence")
  val dir = path_join(results, leaf)
  var side : side_v = side_nil()
  val () = walk_records(64, dir, side)
  val () = text_free(leaf)
  val () = text_free(dir)
in side_reverse(side, side_nil()) end

fn results_dir {l:agz} (bv: !$A.borrow(byte, l, 4096)): text = let
  val a = !g_results_a
  val z = !g_results_z
in
  if a < 0 then text_of_string("test-results")
  else if z <= a then text_of_string("test-results")
  else text_of_args(bv, a, z)
end

(* The summary of the failed tests, when it is asked for (quire#1008) *)
fn summary_pass {l:agz}{am:nat | am <= 4096}{nside:nat}
  (bv: !$A.borrow(byte, l, 4096), am: int am, cwd: !text, side: !sidecar(nside)): void =
  if ~(!g_have_summary) then ()
  else let
    val () = (!g_mode := 1)
    var out : $B.builder_v = $B.create()
    val () = parse_args(bv, am, 0, 0, true, cwd, out, side)
    val body = text_of_builder(out)
    val artifacts = (if !g_summary_z > !g_summary_a then text_of_args(bv, !g_summary_a, !g_summary_z) else text_of_string("")): text
    val group = (if !g_group_z > !g_group_a then text_of_args(bv, !g_group_a, !g_group_z) else text_of_string("")): text
    val () = (if !g_lines > 0 then let
        val head = summary_head(group, artifacts)
      in emit_summary(head, body) end else ())
    val () = text_free(body)
    val () = text_free(artifacts)
  in text_free(group) end

(* The missing evidence: the monitor's note, the locks, then each report *)
fn missing_pass {l:agz}{am:nat | am <= 4096}{nside:nat}
  (bv: !$A.borrow(byte, l, 4096), am: int am, cwd: !text, side: !sidecar(nside)): void = let
  val () = (!g_mode := 0)
  val () = fatal_note()
  val () = lock_notes()
  var out : $B.builder_v = $B.create()
  val () = parse_args(bv, am, 0, 0, true, cwd, out, side)
  val () = $B.builder_free(out)
in
  if !g_reports = 0 && !g_require_report then let
      var b : $B.builder_v = $B.create()
      val () = put_string_v(b, "report (no Playwright JSON report: the run did not finish, or never started)")
    in say_field(b) end
  else ()
end

fn run_checks {l:agz}{am:nat | am <= 4096} (bv: !$A.borrow(byte, l, 4096), am: int am): void = let
  val results = results_dir(bv)
  val buf = $A.alloc<byte>(4096)
  val k = (case+ $E.cwd_read(buf, 4096) of
    | ~$R.some(k) => k
    | ~$R.none() => 0): [k:nat | k <= 4096] int k
  val cwd = text_of_arr(buf, k)
  val () = $A.free<byte>(buf)
  val side = load_records(results)
  val () = summary_pass(bv, am, cwd, side)
  val () = missing_pass(bv, am, cwd, side)
  val () = text_free(results)
  val () = text_free(cwd)
  val () = side_free(side)
in
  if !g_missing > 0 then exit(1)
  else println! ("evidence: nothing missing in ", !g_reports, " report(s)")
end

fn run_args {l:agz}{am:nat | am <= 4096} (bv: !$A.borrow(byte, l, 4096), am: int am): void = let
  val cwd = text_of_string("")
  var out : $B.builder_v = $B.create()
  val none = side_nil()
  val () = parse_args(bv, am, 0, 0, false, cwd, out, none)
  val () = $B.builder_free(out)
  val () = side_free(none)
  val () = text_free(cwd)
in
  if !g_sanitizer_a >= 0 && !g_sanitizer_z > !g_sanitizer_a then let
      val dir = text_of_args(bv, !g_sanitizer_a, !g_sanitizer_z)
      val found = sanitizer_mode(dir)
      val () = text_free(dir)
    in
      if found then exit(1) else println! ("sanitizer: no report")
    end
  else run_checks(bv, am)
end

implement main0 () = let
  val buf = $A.alloc<byte>(4096)
  val got = $E.args_read(buf, 4096)
  val @(fz, bv) = $A.freeze<byte>(buf)
  val () = (case+ got of
    | ~$R.some(k) => run_args(bv, k)
    | ~$R.none() => println! ("usage: evidence-check [--results DIR] [--require-report] [--require-capture] [--sanitizer DIR] [--group NAME] [--summary ARTIFACTS] <reports>"))
  val () = $A.drop<byte>(fz, bv)
in $A.free<byte>($A.thaw<byte>(fz)) end
