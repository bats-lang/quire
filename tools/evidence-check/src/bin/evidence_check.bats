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

   A STOPGAP: with the rest of the evidence tooling it is what a second Playwright app would copy, so it moves to pwa (the
   evidence check of pwa's e2e-setup and gen-pwa test, bats-lang/pwa#132 and bats-lang/pwa#260) and is deleted here then.

   It is e2e/evidence-check.js written in bats: the same arguments, the same lines on standard output, the same
   exit status. Reads the Playwright JSON reports (arguments: report files or directories) and the files the run left:
     --results <dir>    the test results (default test-results), and with them flight-watchdog/ for a FATAL note
     --require-report   no report at all fails (the step was killed, a worker died, the harness never started)
     --sanitizer <dir>  any report a sanitizer wrote there fails, with the report
     --require-capture  a test that FAILED must have left Playwright's trace and screenshot and the fixture's page-dom and
                        page-history and the stall watch's press-record (quire#1008, quire#1079; keyword: failure capture)
     --summary <artifacts>  write to $GITHUB_STEP_SUMMARY (else standard output) each failed test and the files of its capture,
                        named with the artifacts (comma separated) that hold them; --group <name> titles it
   argv[0] is the program and is not an argument (JS: process.argv.slice(2)).
   For each test that did not end as expected: its report names a kernel ring (attachment `flight-kernel`, a file with content)
   or the runner's reporter (evidence-reporter.js) wrote one for it; the test's own `EVIDENCE MISSING` or `PREFLIGHT FAILED` is
   repeated by name; a `FATAL.txt` of the run's monitor is shown. Prints `::error title=EVIDENCE MISSING::EVIDENCE MISSING: <field>`
   for each and exits 1; exits 0 only when there is something to read and nothing is missing. No file time is read.

   The bounds (keyword: evidence check bounds), each a named outcome or stated: the arguments are at most 4096 bytes in all,
   argv[0] and the NUL after each counted (read into 4097 bytes, so that a longer list is seen, never cut); a path is at most
   4094 bytes (a longer one names no file); a report or any other file is read whole into one arena of array's classes
   (arena_class_of, array's CLAUDE.md "An arena's size is a class"), so at most 16777215 bytes; a string of a report is at most
   1 MiB (the json package's cap); a directory entry's name is at most 1024 bytes; the current directory is at most 4096 bytes;
   a directory is walked 64 levels down. Every byte read is at an index the types prove below its bound: the length left is
   compared once, as a decision on the data, and nothing is clamped. Stated, not a named outcome: every builder of a text
   (bats-lang/builder) holds at most 524288 bytes and a byte past it is dropped, so the summary of the failed tests, a line of
   it, a report's string written out and the FATAL note are cut there.

   Named outcomes of the program itself (keyword: evidence check outcome), each a line `::error title=EVIDENCE CHECK::EVIDENCE
   CHECK: <what>` and exit status 1, where the JS crashed or read past the bound: arguments over 4096 bytes; the system giving no
   arguments (usage is printed too); a file of 16777216 bytes or more; a GITHUB_STEP_SUMMARY of 4095 bytes or more (an env value
   over 4096 bytes is one of these); a GITHUB_STEP_SUMMARY that cannot be opened or written (appendFileSync threw); a
   flight-watchdog/FATAL.txt that is there and cannot be read (readFileSync threw; one over the file bound is said once, as
   that bound); a current directory that cannot be read when the summary is asked for (process.cwd() threw). After one, nothing more is said: the walks of
   the reports, the records and the ring-lock notes stop, no file of a later report is read, the summary is not written and
   no missing field is said (say_field is silent), as the JS's crash said none.

   What differs from the JS, each a reading where the JS read otherwise: a status that is no one of Playwright's five (passed,
   failed, timedOut, skipped, interrupted) is compared with another such as the same; the 200 characters of an error's first
   line and the 1500 of a sanitizer report are counted in UTF-16 units over the UTF-8 text (an astral character counts two, and
   one that would cross the limit is left out where JS keeps its first half); a path is made relative to the current
   directory by its components, as path.relative does for a normalized path (a path given with `.`, `..` or a doubled slash is
   not normalized, nor is a directory joined with an entry's name, where JS's join normalizes); trim takes the ASCII white
   space; a value that is an object where a text is read (a record's `test`, a reach's `why`) is read as the default, where JS
   writes `[object Object]`. *)

(* ------------------------------------------------------------------ *)
(* The run's state *)

val g_mode = ref<int>(0)             (* 0: the missing fields, 1: the summary of the failed tests *)
val g_require_capture = ref<bool>(false)
val g_missing = ref<int>(0)
val g_reports = ref<int>(0)
val g_lines = ref<int>(0)            (* the failed results the summary names *)
val g_failed = ref<bool>(false)      (* a named outcome of the program itself (evidence check outcome) *)

(* ------------------------------------------------------------------ *)
(* Bytes *)

(* Where s ends when it is at position i of bv[0, lim): i + |s|, else ~1. The length left is compared once, as a decision
   on the data, so every byte read is below lim by type (keyword: evidence check bounds). *)
fn bv_match_end {l:agz}{n:pos}{lim:nat | lim <= n}{i:nat}{sn:nat}
  (bv: !$A.borrow(byte, l, n), lim: int lim, i: int i, s: string sn): [r:int | r == ~1 || (i <= r && r <= lim)] int r = let
  fun loop {k:nat | k <= sn; i + k <= lim}{j:nat | j <= k} .<k - j>.
    (bv: !$A.borrow(byte, l, n), i: int i, s: string sn, k: int k, j: int j): bool =
    if j >= k then true
    else if byte2int0($A.read<byte>(bv, i + j)) = char2int0(string_get_at(s, j)) then loop(bv, i, s, k, j + 1)
    else false
  val sl = g1u2i(string1_length(s))
in
  if i + sl > lim then ~1
  else if loop(bv, i, s, sl, 0) then i + sl
  else ~1
end

(* The same for an array of which n bytes are the content *)
fn arr_match_end {l:agz}{c:pos}{n:nat | n <= c}{i:nat}{sn:nat}
  (a: !$A.arr(byte, l, c), n: int n, i: int i, s: string sn): [r:int | r == ~1 || (i <= r && r <= n)] int r = let
  fun loop {k:nat | k <= sn; i + k <= n}{j:nat | j <= k} .<k - j>.
    (a: !$A.arr(byte, l, c), i: int i, s: string sn, k: int k, j: int j): bool =
    if j >= k then true
    else if byte2int0($A.get<byte>(a, i + j)) = char2int0(string_get_at(s, j)) then loop(a, i, s, k, j + 1)
    else false
  val sl = g1u2i(string1_length(s))
in
  if i + sl > n then ~1
  else if loop(a, i, s, sl, 0) then i + sl
  else ~1
end

fn arr_byte {l:agz}{c:pos}{i:nat | i < c} (a: !$A.arr(byte, l, c), i: int i): int = byte2int0($A.get<byte>(a, i))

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

(* src[start, stop) appended to dst *)
fun put_range_v {l:agz}{n:pos}{e:nat | e <= n}{j:nat | j <= e} .<e - j>.
  (src: !$A.borrow(byte, l, n), j: int j, stop: int e, dst: !$B.builder_v >> $B.builder_v): void =
  if j >= stop then ()
  else let
    val () = put_char_v(dst, byte2int0($A.read<byte>(src, j)))
  in put_range_v(src, j + 1, stop, dst) end

(* a[start, stop) appended to dst *)
fun put_arr_range {l:agz}{c:pos}{e:nat | e <= c}{j:nat | j <= e} .<e - j>.
  (dst: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, c), j: int j, stop: int e): void =
  if j >= stop then ()
  else let
    val () = put_char_v(dst, arr_byte(a, j))
  in put_arr_range(dst, a, j + 1, stop) end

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

(* t's bytes are s *)
fn text_is {sn:nat} (t: !text, s: string sn): bool =
  case+ t of
  | text_mk(a, n) => arr_match_end(a, n, 0, s) = n

(* s is at position i of t *)
fn text_has_at {i:nat}{sn:nat} (t: !text, i: int i, s: string sn): bool =
  case+ t of
  | text_mk(a, n) => arr_match_end(a, n, i, s) >= 0

(* a[0, n) ends with b[0, m) *)
fn arr_ends {la:agz}{ca:pos}{n:nat | n <= ca}{lb:agz}{cb:pos}{m:nat | m <= cb; m <= n}
  (a: !$A.arr(byte, la, ca), n: int n, b: !$A.arr(byte, lb, cb), m: int m): bool = let
  fun loop {j:nat | j <= m} .<m - j>. (a: !$A.arr(byte, la, ca), b: !$A.arr(byte, lb, cb), j: int j): bool =
    if j >= m then true
    else if arr_byte(a, n - m + j) = arr_byte(b, j) then loop(a, b, j + 1)
    else false
in loop(a, b, 0) end

(* t ends with u *)
fn text_ends (t: !text, u: !text): bool =
  case+ t of
  | text_mk(a, n) =>
    (case+ u of
    | text_mk(b, m) => if m > n then false else arr_ends(a, n, b, m))

fn text_ends_with {sn:nat} (t: !text, s: string sn): bool =
  case+ t of
  | text_mk(a, n) => let
      val sl = g1u2i(string1_length(s))
    in
      if sl > n then false else arr_match_end(a, n, n - sl, s) = n
    end

(* t, written to the builder *)
fn put_text (out: !$B.builder_v >> $B.builder_v, t: !text): void =
  case+ t of
  | text_mk(a, n) => put_arr_range(out, a, 0, n)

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

(* bv[p, z) printed *)
fun print_range {l:agz}{n:pos}{z:nat | z <= n}{p:nat | p <= z} .<z - p>.
  (bv: !$A.borrow(byte, l, n), p: int p, z: int z): void =
  if p >= z then ()
  else let val () = print_char(int2char0(byte2int0($A.read<byte>(bv, p)))) in print_range(bv, p + 1, z) end

(* A missing field, as the job's annotation says it *)
(* Nothing is said after a named outcome of the program (evidence check outcome) *)
fn say_field (b: $B.builder_v): void =
  if !g_failed then $B.builder_free(b)
  else let
    val () = print! ("::error title=EVIDENCE MISSING::EVIDENCE MISSING: ")
    val () = print_builder(b)
    val () = println! ()
  in !g_missing := !g_missing + 1 end

(* A named outcome of the program itself (keyword: evidence check outcome): a bound it does not reach past, or a write or a
   read the JS would have crashed on. The run ends with exit status 1. *)
fn say_failure (b: $B.builder_v): void = let
  val () = print! ("::error title=EVIDENCE CHECK::EVIDENCE CHECK: ")
  val () = print_builder(b)
  val () = println! ()
in !g_failed := true end

fn say_failure_s {sn:nat} (s: string sn): void = let
  var b : $B.builder_v = $B.create()
  val () = put_string_v(b, s)
in say_failure(b) end

(* ------------------------------------------------------------------ *)
(* Files: a path is a text of at most 4094 bytes, copied to an array one longer (the NUL is the last byte) *)

datavtype cpath =
  | {l:agz}{n:pos | n <= 4095} cpath_ok of ($A.arr(byte, l, n), int n)
  | cpath_none of ()

(* a[0, n) copied to d, which is longer by its NUL *)
fun arr_copy_into {ld:agz}{k:pos}{l:agz}{c:pos}{n:nat | n <= c; n < k}{i:nat | i <= n} .<n - i>.
  (d: !$A.arr(byte, ld, k), a: !$A.arr(byte, l, c), n: int n, i: int i): void =
  if i >= n then ()
  else let
    val () = $A.set<byte>(d, i, $A.get<byte>(a, i))
  in arr_copy_into(d, a, n, i + 1) end

fn cpath_of (t: !text): cpath =
  case+ t of
  | text_mk(a, n) =>
    if n >= 4095 then cpath_none()
    else let
      val d = $A.alloc<byte>(n + 1)
      val () = arr_copy_into(d, a, n, 0)
    in cpath_ok(d, n + 1) end

datavtype whole_file =
  | {la,l:agz}{max:int}{m:pos | m <= max}{n:nat | n < m}
    whole_ok of ($A.arena(byte, la, max, m, 1), $A.arrx(byte, l, m, la), int m, int n)
  | whole_err of $F.io_error
  | whole_too_large of ()

(* The file just opened, read whole in an arena of its own: an arena of array's classes (arena_class_of), so at most
   16777215 bytes (the largest class, 16 MiB, holds the bytes and a zero after them); a larger file is whole_too_large
   (keyword: evidence check bounds) *)
fn whole_of_open (opened: $R.result($F.fd, $F.io_error)): whole_file =
  case+ opened of
  | ~$R.err(e) => whole_err(e)
  | ~$R.ok(fd) =>
    (case+ $F.fd_size(fd) of
    | ~$R.err(e) => let
        val () = $R.discard<int><$F.io_error>($F.file_close(fd))
      in whole_err(e) end
    | ~$R.ok(z) =>
      if z >= 16777216 then let
        val () = $R.discard<int><$F.io_error>($F.file_close(fd))
      in whole_too_large() end
      else (case+ $A.arena_class_of(z + 1) of
      | ~$A.arena_too_large() => let
          val () = $R.discard<int><$F.io_error>($F.file_close(fd))
        in whole_too_large() end
      | ~$A.arena_fits(class | max) =>
        (case+ $A.arena_create_class<byte>(class | max) of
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
          end)))

fn whole_free {la,l:agz}{max:nat}{m:pos}
  (ar: $A.arena(byte, la, max, m, 1), p: $A.arrx(byte, l, m, la)): void = let
  val () = $A.arena_return<byte>(ar, p)
in $A.arena_destroy<byte>(ar) end

(* The file at the path, read whole; one over the bound is refused by name (evidence check outcome), and is then no file *)
fn whole_of_text (t: !text): whole_file =
  case+ cpath_of(t) of
  | ~cpath_none() => whole_err($F.InvalidFilename())
  | ~cpath_ok(pa, pn) => let
      val @(fz, pbv) = $A.freeze<byte>(pa)
      val w = whole_of_open($F.file_open(pbv, pn, $F.ReadOnly(), $F.OpenExisting(), 0))
      val () = $A.drop<byte>(fz, pbv)
      val () = $A.free<byte>($A.thaw<byte>(fz))
    in
      case+ w of
      | ~whole_too_large() => let
          var b : $B.builder_v = $B.create()
          val () = put_text(b, t)
          val () = put_string_v(b, " is 16777216 bytes or more, over the largest file this program reads (16777215 bytes, an arena of array's largest class)")
          val () = say_failure(b)
        in whole_err($F.FileTooLarge()) end
      | whole_ok(_, _, _, _) => w
      | whole_err(_) => w
    end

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
  val slash_last = (case+ dir of
    | text_mk(a, n) => (if n > 0 then arr_byte(a, n - 1) = 47 else true)): bool
  val () = (if slash_last then () else put_char_v(b, 47))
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
  | ~whole_too_large() => parsed_none()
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

(* The first place in a[0, n), from i, where one of the two ends: @(the start of x, 1 or 2), or @(~1, 0) *)
fun marker_from {l:agz}{c:pos}{n:nat | n <= c}{i:nat | i <= n} .<n - i>.
  (a: !$A.arr(byte, l, c), n: int n, i: int i): [r:int | r == ~1 || (0 <= r && r <= n)] @(int r, int) =
  if i >= n then @(~1, 0)
  else let
    val e = arr_match_end(a, n, i, "EVIDENCE MISSING: ")
  in
    if e >= 0 then @(e, 1)
    else let
      val p = arr_match_end(a, n, i, "PREFLIGHT FAILED: ")
    in if p >= 0 then @(p, 2) else marker_from(a, n, i + 1) end
  end

(* a[from, the first newline or n), trimmed, written to the builder *)
fn put_group {l:agz}{c:pos}{n:nat | n <= c}{f:nat | f <= n}
  (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, c), n: int n, from: int f): void = let
  fun line_end {p:nat | p <= n} .<n - p>. (a: !$A.arr(byte, l, c), p: int p): [r:nat | p <= r; r <= n] int r =
    if p >= n then p
    else if arr_byte(a, p) = 10 then p
    else line_end(a, p + 1)
  fun skip_front {z:nat | z <= n}{p:nat | p <= z} .<z - p>. (a: !$A.arr(byte, l, c), p: int p, z: int z): [r:nat | p <= r; r <= z] int r =
    if p >= z then p
    else if is_space(arr_byte(a, p)) then skip_front(a, p + 1, z)
    else p
  fun skip_back {s:nat}{q:nat | s <= q; q <= n} .<q - s>. (a: !$A.arr(byte, l, c), s: int s, q: int q): [r:nat | s <= r; r <= q] int r =
    if q <= s then s
    else if is_space(arr_byte(a, q - 1)) then skip_back(a, s, q - 1)
    else q
  val z = line_end(a, from)
  val s = skip_front(a, from, z)
  val q = skip_back(a, s, z)
in put_arr_range(out, a, s, q) end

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

(* The last position, up to i, where cwd and path are both at a component boundary and equal before it *)
fun rel_boundary {la:agz}{ca:pos}{lc:nat | lc <= ca}{lb:agz}{cb:pos}{lp:nat | lp <= cb}
  {i:nat | i <= lc; i <= lp}{b:int | b >= ~1; b <= lc; b <= lp} .<lc - i>.
  (cwd: !$A.arr(byte, la, ca), lc: int lc, path: !$A.arr(byte, lb, cb), lp: int lp, i: int i, best: int b)
  : [r:int | r >= ~1; r <= lc; r <= lp] int r = let
  val equal_so_far = (if i = 0 then true else arr_byte(cwd, i - 1) = arr_byte(path, i - 1)): bool
in
  if ~equal_so_far then best
  else let
    val at_c = (if i < lc then arr_byte(cwd, i) = 47 else true): bool
    val at_p = (if i < lp then arr_byte(path, i) = 47 else true): bool
    val best2 = (if at_c && at_p then i else best): [r:int | r >= ~1; r <= lc; r <= lp] int r
  in
    if i < lc then (if i < lp then rel_boundary(cwd, lc, path, lp, i + 1, best2) else best2)
    else best2
  end
end

(* The directories of cwd[p, z) below the boundary: a slash followed by a name (the root's own slash is none) *)
fun rel_levels {la:agz}{ca:pos}{z:nat | z <= ca}{p:nat | p <= z}{c:nat} .<z - p>.
  (cwd: !$A.arr(byte, la, ca), p: int p, z: int z, count: int c): [r:nat] int r =
  if p >= z then count
  else let
    val named = (if arr_byte(cwd, p) = 47 then (if p + 1 < z then ~(arr_byte(cwd, p + 1) = 47) else false) else false): bool
  in rel_levels(cwd, p + 1, z, (if named then count + 1 else count): [c2:nat] int c2) end

fun ups {k:nat} .<k>. (out: !$B.builder_v >> $B.builder_v, k: int k): void =
  if k <= 0 then ()
  else let
    val () = put_string_v(out, "../")
  in ups(out, k - 1) end

fn relative_arrs {la:agz}{ca:pos}{lc:nat | lc <= ca}{lb:agz}{cb:pos}{lp:nat | lp <= cb}
  (cwd: !$A.arr(byte, la, ca), lc: int lc, path: !$A.arr(byte, lb, cb), lp: int lp): text = let
  var b : $B.builder_v = $B.create()
  val absolute = (if lp > 0 then arr_byte(path, 0) = 47 else false): bool
  val k = (if absolute then rel_boundary(cwd, lc, path, lp, 0, ~1) else ~1): [r:int | r >= ~1; r <= lc; r <= lp] int r
  val () = (if k < 0 then put_arr_range(b, path, 0, lp)
    else let
      val () = ups(b, rel_levels(cwd, k, lc, 0))
      val s = (if k < lp then (if arr_byte(path, k) = 47 then k + 1 else k) else k): [r:nat | r <= lp] int r
    in put_arr_range(b, path, s, lp) end)
in text_of_builder(b) end

(* The path made relative to the current directory by its components (as path.relative does a normalized path) *)
fn relative_to (cwd: !text, path: !text): text =
  case+ cwd of
  | text_mk(a, lc) =>
    (case+ path of
    | text_mk(p, lp) => relative_arrs(a, lc, p, lp))

(* ------------------------------------------------------------------ *)
(* A failed result in the summary: the first line of its error (no colour codes, at most 200 characters) *)

(* ESC [ digits and semicolons m from j: where its m is, or ~1 *)
fun code_end {l:agz}{c:pos}{n:nat | n <= c}{j:nat | j <= n} .<n - j>.
  (a: !$A.arr(byte, l, c), n: int n, j: int j): [r:int | r == ~1 || (j <= r && r < n)] int r =
  if j >= n then ~1
  else let
    val x = arr_byte(a, j)
  in
    if x = 109 then j
    else if is_digit(x) || x = 59 then code_end(a, n, j + 1)
    else ~1
  end

(* a[i, the first newline or n), its colour codes dropped, the first 200 UTF-16 units of what is left *)
fun first_line_loop {l:agz}{c:pos}{n:nat | n <= c}{i:nat | i <= n} .<n - i>.
  (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, c), n: int n, i: int i, units: int): void =
  if i >= n then ()
  else let
    val b = arr_byte(a, i)
    val z = (if b = 27 then (if i + 1 < n then (if arr_byte(a, i + 1) = 91 then code_end(a, n, i + 2) else ~1) else ~1) else ~1)
      : [r:int | r == ~1 || (i + 2 <= r && r < n)] int r
  in
    if b = 10 then ()
    else if z >= 0 then first_line_loop(out, a, n, z + 1, units)
    else let
      val u = units_of(b)
    in
      if units + u > 200 then ()
      else let
        val () = put_char_v(out, b)
      in first_line_loop(out, a, n, i + 1, units + u) end
    end
  end

fn put_first_text (out: !$B.builder_v >> $B.builder_v, t: !text): void =
  case+ t of
  | text_mk(a, n) => first_line_loop(out, a, n, 0, 0)

fn put_first_line {sz:nat} (out: !$B.builder_v >> $B.builder_v, v: !$J.json(sz)): void = let
  (* JS's `message || ''`: a message that is not truthy is empty *)
  val msg = (case+ v of
    | $J.json_obj(ents) => (if ents_truthy(ents, "message") then ents_text(ents, "message", "") else text_of_string(""))
    | _ => text_of_string("")): text
  val () = put_first_text(out, msg)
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

(* The field an error's message names, when it names one *)
fn say_marker (msg: !text, title: !text, before_any_test: bool): void =
  case+ msg of
  | text_mk(a, n) => let
      val @(from, which) = marker_from(a, n, 0)
    in
      if from >= 0 then let
        var b : $B.builder_v = $B.create()
        val () = put_group(b, a, n, from)
        val () = (if before_any_test then
            (if which = 1 then put_string_v(b, " (evidence missing, before any test)")
             else put_string_v(b, " (preflight failed, before any test)"))
          else let
            val () = put_string_v(b, " (test: ")
            val () = put_text(b, title)
          in put_char_v(b, 41) end)
      in say_field(b) end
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
            val () = say_marker(msg, title, before_any_test)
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

(* The digits that end a[0, p) *)
fun arr_digits {l:agz}{c:pos}{p:nat | p <= c} .<p>. (a: !$A.arr(byte, l, c), p: int p): [r:nat | r <= p] int r =
  if p <= 0 then 0
  else if is_digit(arr_byte(a, p - 1)) then arr_digits(a, p - 1) + 1
  else 0

(* runner-evidence-<digits>.json at the end *)
fn is_record_name (t: !text): bool =
  case+ t of
  | text_mk(a, n) =>
    if n < 5 then false
    else if arr_match_end(a, n, n - 5, ".json") < 0 then false
    else let
      val stop = n - 5
      val k = arr_digits(a, stop)
    in
      if k <= 0 then false
      else if stop - k < 16 then false
      else arr_match_end(a, n, stop - k - 16, "runner-evidence-") >= 0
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
  else if !g_failed then ()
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
  else if !g_failed then ()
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
(* The arguments: argv[0], then NUL-terminated strings back to back, at most 4096 bytes in all (argv[0] and each NUL
   counted), read into 4097 bytes so that one more byte says they are longer (evidence check outcome) *)

(* Where an argument is in the arguments' bytes *)
datatype span =
  | span_none of ()
  | {a,z:nat | a <= z; z <= 4096} span_of of (int a, int z)

val g_sanitizer = ref<span>(span_none())
val g_results = ref<span>(span_none())
val g_summary = ref<span>(span_none())
val g_group = ref<span>(span_none())
val g_have_summary = ref<bool>(false)
val g_require_report = ref<bool>(false)

(* The first NUL at or after p, or am when there is none before it *)
fun nul_at {l:agz}{am:nat | am <= 4096}{p:nat | p <= am} .<am - p>.
  (buf: !$A.borrow(byte, l, 4097), p: int p, am: int am): [r:nat | p <= r; r <= am] int r =
  if p >= am then p
  else if byte2int0($A.read<byte>(buf, p)) = 0 then p
  else nul_at(buf, p + 1, am)

(* The argument bv[a, z) is s *)
fn arg_is {l:agz}{a,z:nat | a <= z; z <= 4096}{sn:nat} (bv: !$A.borrow(byte, l, 4097), a: int a, z: int z, s: string sn): bool =
  bv_match_end(bv, z, a, s) = z

(* The text of the argument bv[a, z) *)
fn text_of_args {l:agz}{a,z:nat | a <= z; z <= 4096} (bv: !$A.borrow(byte, l, 4097), a: int a, z: int z): text = let
  var b : $B.builder_v = $B.create()
  val () = put_range_v(bv, a, z, b)
in text_of_builder(b) end

(* The text of an argument that was given and is not empty, else the default *)
fn text_of_span {l:agz}{dn:nat} (bv: !$A.borrow(byte, l, 4097), sp: span, default: string dn): text =
  case+ sp of
  | span_of(a, z) => (if a < z then text_of_args(bv, a, z) else text_of_string(default))
  | span_none() => text_of_string(default)

(* Where the arguments after argv[0] start (JS's process.argv.slice(2): the node binary and the script are its first two) *)
fn args_start {l:agz}{am:nat | am <= 4096} (bv: !$A.borrow(byte, l, 4097), am: int am): [s:nat | s <= am] int s = let
  val z = nul_at(bv, 0, am)
in if z < am then z + 1 else am end

(* The arguments after argv[0], from p: the options set the slots, and each other argument is a path, handed to visit when
   visiting (mode 1). The last argument ends at its NUL, or at am when it has none. *)
fun parse_args {nside:nat} {l:agz}{am:nat | am <= 4096}{p:nat | p <= am} .<am - p>.
  (bv: !$A.borrow(byte, l, 4097), am: int am, p: int p, want: int, visiting: bool,
   cwd: !text, out: !$B.builder_v >> $B.builder_v, side: !sidecar(nside)): void =
  if p >= am then ()
  else if !g_failed then ()
  else let
    val z = nul_at(bv, p, am)
    val nx = (if z < am then z + 1 else am): [r:nat | r <= am; r > p] int r
  in
    if want = 1 then let
      val () = (!g_sanitizer := span_of(p, z))
    in parse_args(bv, am, nx, 0, visiting, cwd, out, side) end
    else if want = 2 then let
      val () = (!g_results := span_of(p, z))
    in parse_args(bv, am, nx, 0, visiting, cwd, out, side) end
    else if want = 3 then let
      val () = (!g_summary := span_of(p, z))
      val () = (!g_have_summary := true)
    in parse_args(bv, am, nx, 0, visiting, cwd, out, side) end
    else if want = 4 then let
      val () = (!g_group := span_of(p, z))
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
fun trim_front {l:agz}{m:pos}{n:nat | n < m}{q:nat | q <= n} .<n - q>.
  (bv: !$A.borrow(byte, l, m), n: int n, q: int q): [r:nat | q <= r; r <= n] int r =
  if q >= n then q
  else if is_space(byte2int0($A.read<byte>(bv, q))) then trim_front(bv, n, q + 1)
  else q

fun trim_back {l:agz}{m:pos}{n:nat | n < m}{a:nat}{q:nat | a <= q; q <= n} .<q - a>.
  (bv: !$A.borrow(byte, l, m), n: int n, a: int a, q: int q): [r:nat | a <= r; r <= q] int r =
  if q <= a then a
  else if is_space(byte2int0($A.read<byte>(bv, q - 1))) then trim_back(bv, n, a, q - 1)
  else q

fn read_trimmed (path: !text, strip: bool): maybe_text =
  case+ whole_of_text(path) of
  | ~whole_err(_) => mt_none()
  | ~whole_too_large() => mt_none()
  | ~whole_ok(ar, p, m, n) => let
      val @(fz, bv) = $A.freeze<byte>(p)
      val [a:int] a = trim_front(bv, n, 0)
      val [z:int] z = trim_back(bv, n, a, n)
      val e = (if strip then bv_match_end(bv, z, a, "EVIDENCE MISSING: ") else ~1): [r:int | r == ~1 || (a <= r && r <= z)] int r
      val skip = (if e >= 0 then e else a): [r:nat | r <= z] int r
      var b : $B.builder_v = $B.create()
      val () = put_range_v(bv, skip, z, b)
      val () = $A.drop<byte>(fz, bv)
      val () = whole_free(ar, $A.thaw<byte>(fz))
    in mt_some(text_of_builder(b)) end

(* A file that is there is the monitor's note of a fatal failure; one that is there and cannot be read is a named outcome
   (evidence check outcome: the JS crashed on it) *)
fn fatal_note (): void = let
  val path = text_of_string("flight-watchdog/FATAL.txt")
in
  (if file_there(path) then
    (case+ read_trimmed(path, true) of
    | ~mt_none() => (if !g_failed then () else say_failure_s("flight-watchdog/FATAL.txt is there and cannot be read"))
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
    else if !g_failed then ()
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

(* "ERROR: " or "WARNING: " at q of bv[0, n), then a run of word characters that holds "Sanitizer" *)
fn sanitizer_line_at {l:agz}{m:pos}{n:nat | n < m}{q:nat | q <= n} (bv: !$A.borrow(byte, l, m), n: int n, q: int q): bool = let
  (* "Sanitizer" from a position of [j, stop): it is all word characters, so it is in the run or not at all *)
  fun has_word {stop:nat | stop <= n}{j:nat | j <= stop} .<stop - j>.
    (bv: !$A.borrow(byte, l, m), stop: int stop, j: int j): bool =
    if j >= stop then false
    else if bv_match_end(bv, stop, j, "Sanitizer") >= 0 then true
    else has_word(bv, stop, j + 1)
  fun run {p:nat | p <= n} .<n - p>. (bv: !$A.borrow(byte, l, m), p: int p): [r:nat | p <= r; r <= n] int r =
    if p >= n then p
    else if is_word(byte2int0($A.read<byte>(bv, p))) then run(bv, p + 1)
    else p
  val error_end = bv_match_end(bv, n, q, "ERROR: ")
  val from = (if error_end >= 0 then error_end else bv_match_end(bv, n, q, "WARNING: ")): [r:int | r == ~1 || (q <= r && r <= n)] int r
in
  if from < 0 then false
  else has_word(bv, run(bv, from), from)
end

fun find_line {l:agz}{m:pos}{n:nat | n < m}{q:nat | q <= n} .<n - q>.
  (bv: !$A.borrow(byte, l, m), n: int n, q: int q): [r:int | r == ~1 || (0 <= r && r <= n)] int r =
  if q >= n then ~1
  else if sanitizer_line_at(bv, n, q) then q
  else find_line(bv, n, q + 1)

fun line_stop {l:agz}{m:pos}{n:nat | n < m}{q:nat | q <= n} .<n - q>.
  (bv: !$A.borrow(byte, l, m), n: int n, q: int q): [r:nat | q <= r; r <= n] int r =
  if q >= n then q
  else if byte2int0($A.read<byte>(bv, q)) = 10 then q
  else line_stop(bv, n, q + 1)

(* The first 1500 characters (UTF-16 units) of bv[p, n) *)
fun print_head {l:agz}{m:pos}{n:nat | n < m}{p:nat | p <= n} .<n - p>.
  (bv: !$A.borrow(byte, l, m), n: int n, p: int p, units: int): void =
  if p >= n then ()
  else let
    val b = byte2int0($A.read<byte>(bv, p))
    val u = units_of(b)
  in
    if units + u > 1500 then ()
    else let
      val () = print_char(int2char0(b))
    in print_head(bv, n, p + 1, units + u) end
  end

(* One sanitizer report: its ERROR or WARNING line, else its path, and its head *)
fn say_sanitizer_path (path: !text): void =
  if !g_failed then ()
  else let
    val () = print! ("::error title=SANITIZER REPORT::SANITIZER REPORT: ")
    val () = print_text(path)
  in println!(); println!() end

(* The file is read before anything is printed, so a named outcome of its reading stands alone *)
fn sanitizer_report (path: !text): void =
  case+ whole_of_text(path) of
  | ~whole_err(_) => say_sanitizer_path(path)
  | ~whole_too_large() => say_sanitizer_path(path)
  | ~whole_ok(ar, p, m, n) => let
      val () = print! ("::error title=SANITIZER REPORT::SANITIZER REPORT: ")
      val @(fz, bv) = $A.freeze<byte>(p)
      val q = find_line(bv, n, 0)
      val () = (if q >= 0 then print_range(bv, q, line_stop(bv, n, q)) else print_text(path))
      val () = println! ()
      val () = print_head(bv, n, 0, 0)
      val () = println! ()
      val () = $A.drop<byte>(fz, bv)
    in whole_free(ar, $A.thaw<byte>(fz)) end

fn sanitizer_name (t: !text): bool =
  text_has_at(t, 0, "asan.") || text_has_at(t, 0, "tsan.") || text_has_at(t, 0, "ubsan.") || text_has_at(t, 0, "msan.")

(* The reports a sanitizer wrote in the directory: whether there is one *)
fn sanitizer_mode (dir: !text): bool = let
  fun loop {n:nat}{i:nat | i <= n} .<n - i>.
    (dir: !text, es: !$F.entries(n), n: int n, i: int i, found: bool): bool =
    if i >= n then found
    else if !g_failed then found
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

(* Where the summary goes: $GITHUB_STEP_SUMMARY when it is set and not empty, else standard output; a value of 4095
   bytes or more is longer than the longest path this program opens (4094 bytes), a named outcome (evidence check outcome) *)
datavtype summary_sink =
  | sink_output of ()
  | sink_file of text
  | sink_too_long of ()

fn sink_of_env {l:agz}{nn:pos | nn < 1048576} (nbv: !$A.borrow(byte, l, nn), nn: int nn): summary_sink = let
  val buf = $A.alloc<byte>(4096)
  val got = $E.get(nbv, nn, buf, 4096)
  val k = (case+ got of
    | ~$R.some(k) => k
    | ~$R.none() => 0): [k:nat | k <= 4096] int k
  val t = text_of_arr(buf, k)
  val () = $A.free<byte>(buf)
in
  if k >= 4095 then let val () = text_free(t) in sink_too_long() end
  else if k = 0 then let val () = text_free(t) in sink_output() end
  else sink_file(t)
end

fn summary_sink_of (): summary_sink = let
  val name = text_of_string("GITHUB_STEP_SUMMARY")
  val r = (case+ cpath_of(name) of
    | ~cpath_none() => sink_output()
    | ~cpath_ok(na, nn) => let
        val @(fz, nbv) = $A.freeze<byte>(na)
        val r = sink_of_env(nbv, nn)
        val () = $A.drop<byte>(fz, nbv)
        val () = $A.free<byte>($A.thaw<byte>(fz))
      in r end): summary_sink
  val () = text_free(name)
in r end

(* One artifact name, a[start, stop), when it is not empty: in backticks, after a comma when it is not the first *)
fn put_piece {l:agz}{c:pos}{e:nat | e <= c}{s:nat | s <= e}
  (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, c), start: int s, stop: int e, count: int): int =
  if start < stop then let
    val () = (if count > 0 then put_string_v(out, ", ") else ())
    val () = put_char_v(out, 96)
    val () = put_arr_range(out, a, start, stop)
    val () = put_char_v(out, 96)
  in count + 1 end
  else count

(* The artifact names of a[0, n), comma separated, the empty ones left out *)
fun artifact_names {l:agz}{c:pos}{n:nat | n <= c}{i:nat | i <= n}{s:nat | s <= i} .<n - i>.
  (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, c), n: int n, i: int i, start: int s, count: int): int =
  if i >= n then put_piece(out, a, start, i, count)
  else if arr_byte(a, i) = 44 then artifact_names(out, a, n, i + 1, i + 1, put_piece(out, a, start, i, count))
  else artifact_names(out, a, n, i + 1, start, count)

fn put_artifacts (out: !$B.builder_v >> $B.builder_v, t: !text): int =
  case+ t of
  | text_mk(a, n) => artifact_names(out, a, n, 0, 0, 0)

(* The summary's lead: the title, and the artifacts that hold the files *)
fn summary_head (group: !text, artifacts: !text): $B.builder_v = let
  var b : $B.builder_v = $B.create()
  val () = put_string_v(b, "### e2e")
  val () = (if text_len(group) > 0 then let
      val () = put_string_v(b, " (")
      val () = put_text(b, group)
    in put_char_v(b, 41) end else ())
  val () = put_string_v(b, ": failed tests and what was kept of each\n\nArtifacts of this run: ")
  var list : $B.builder_v = $B.create()
  val count = put_artifacts(list, artifacts)
  val listed = text_of_builder(list)
  val () = (if count > 0 then put_text(b, listed) else put_string_v(b, "none named"))
  val () = text_free(listed)
  val () = put_string_v(b, ". `npx playwright show-trace <trace.zip>` opens a trace (its DOM snapshots, console and network).\n\n")
in b end

(* The summary, to its sink; a sink that cannot take it is a named outcome (evidence check outcome: the JS's appendFileSync
   threw) *)
fn emit_summary (head: $B.builder_v, body: !text): void =
  case+ summary_sink_of() of
  | ~sink_output() => let
      val () = print_builder(head)
      val () = print_text(body)
    in println! () end
  | ~sink_too_long() => let
      val () = $B.builder_free(head)
    in say_failure_s("GITHUB_STEP_SUMMARY is 4095 bytes or more, longer than the longest path this program opens (4094 bytes)") end
  | ~sink_file(path) => let
      val sent_head = append_builder(path, head)
      val sent_body = (if sent_head then let
          var again : $B.builder_v = $B.create()
          val () = put_text(again, body)
        in append_builder(path, again) end else false): bool
      val sent_all = (if sent_body then let
          var tail : $B.builder_v = $B.create()
          val () = put_char_v(tail, 10)
        in append_builder(path, tail) end else false): bool
      val () = (if sent_all then () else let
          var b : $B.builder_v = $B.create()
          val () = put_string_v(b, "the summary could not be appended to GITHUB_STEP_SUMMARY (")
          val () = put_text(b, path)
          val () = put_char_v(b, 41)
        in say_failure(b) end)
    in text_free(path) end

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

(* The summary of the failed tests, when it is asked for (quire#1008) *)
fn summary_pass {l:agz}{am:nat | am <= 4096}{nside:nat}
  (bv: !$A.borrow(byte, l, 4097), am: int am, cwd: !text, side: !sidecar(nside)): void =
  if ~(!g_have_summary) then ()
  else if !g_failed then ()
  else let
    val () = (!g_mode := 1)
    var out : $B.builder_v = $B.create()
    val () = parse_args(bv, am, args_start(bv, am), 0, true, cwd, out, side)
    val body = text_of_builder(out)
    val artifacts = text_of_span(bv, !g_summary, "")
    val group = text_of_span(bv, !g_group, "")
    val () = (if !g_lines > 0 then (if !g_failed then () else let
        val head = summary_head(group, artifacts)
      in emit_summary(head, body) end) else ())
    val () = text_free(body)
    val () = text_free(artifacts)
  in text_free(group) end

(* The missing evidence: the monitor's note, the locks, then each report *)
fn missing_pass {l:agz}{am:nat | am <= 4096}{nside:nat}
  (bv: !$A.borrow(byte, l, 4097), am: int am, cwd: !text, side: !sidecar(nside)): void =
  if !g_failed then () else let
  val () = (!g_mode := 0)
  val () = fatal_note()
in
  if !g_failed then ()
  else let
    val () = lock_notes()
    var out : $B.builder_v = $B.create()
    val () = parse_args(bv, am, args_start(bv, am), 0, true, cwd, out, side)
    val () = $B.builder_free(out)
  in
    if !g_reports = 0 && !g_require_report then let
        var b : $B.builder_v = $B.create()
        val () = put_string_v(b, "report (no Playwright JSON report: the run did not finish, or never started)")
      in say_field(b) end
    else ()
  end
end

(* The current directory, for the summary's paths; one that cannot be read is a named outcome (evidence check outcome: the
   JS's process.cwd(), called for the summary only, throws) *)
fn cwd_text (): text = let
  val buf = $A.alloc<byte>(4096)
  val k = (case+ $E.cwd_read(buf, 4096) of
    | ~$R.some(k) => k
    | ~$R.none() => let
        val () = say_failure_s("the current directory cannot be read (getcwd failed), so the summary's paths cannot be made relative to it")
      in 0 end): [k:nat | k <= 4096] int k
  val t = text_of_arr(buf, k)
  val () = $A.free<byte>(buf)
in t end

(* A named outcome of the program (evidence check outcome) ends the run where the JS would have crashed: the summary is
   not written after one, and the missing fields are not said *)
fn run_checks {l:agz}{am:nat | am <= 4096} (bv: !$A.borrow(byte, l, 4097), am: int am): void = let
  val results = text_of_span(bv, !g_results, "test-results")
  val cwd = (if !g_have_summary then cwd_text() else text_of_string("")): text
  val side = load_records(results)
  val () = summary_pass(bv, am, cwd, side)
  val () = missing_pass(bv, am, cwd, side)
  val () = text_free(results)
  val () = text_free(cwd)
  val () = side_free(side)
in
  if !g_failed then ()
  else if !g_missing > 0 then (!g_failed := true)
  else println! ("evidence: nothing missing in ", !g_reports, " report(s)")
end

fn run_args {l:agz}{am:nat | am <= 4096} (bv: !$A.borrow(byte, l, 4097), am: int am): void = let
  val cwd = text_of_string("")
  var out : $B.builder_v = $B.create()
  val none = side_nil()
  val () = parse_args(bv, am, args_start(bv, am), 0, false, cwd, out, none)
  val () = $B.builder_free(out)
  val () = side_free(none)
  val () = text_free(cwd)
  val dir = text_of_span(bv, !g_sanitizer, "")
in
  if text_len(dir) > 0 then let
      val found = sanitizer_mode(dir)
      val () = text_free(dir)
    in
      if found then (!g_failed := true) else println! ("sanitizer: no report")
    end
  else let
    val () = text_free(dir)
  in run_checks(bv, am) end
end

implement main0 () = let
  val buf = $A.alloc<byte>(4097)
  val got = $E.args_read(buf, 4097)
  val @(fz, bv) = $A.freeze<byte>(buf)
  val () = (case+ got of
    | ~$R.some(k) =>
      if k <= 4096 then run_args(bv, k)
      else say_failure_s("the arguments are longer than 4096 bytes (argv[0] and the NUL after each counted), more than this program reads")
    | ~$R.none() => let
        val () = say_failure_s("the system did not give the arguments")
      in println! ("usage: evidence-check [--results DIR] [--require-report] [--require-capture] [--sanitizer DIR] [--group NAME] [--summary ARTIFACTS] <reports>") end)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  if !g_failed then exit(1) else ()
end
