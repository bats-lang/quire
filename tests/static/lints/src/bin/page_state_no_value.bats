#target native

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use builder as B
#use env as E
#use file as F
#use list as L
#use process as P
#use result as R
#use sha256 as SH

staload "lint_text.sats"
staload "archive_member.sats"

(* The page-state script of the locked pwa package names a DevTools answer with no value (quire#1141, pwa#335,
   quire#1215; keyword: page-state, android-smoke; the lint that was a script of python).

   pwa writes the Android smoke test's page-state script into smoke-test.sh as a heredoc of python3 (`devtools_eval`). Its
   reply handling is the strings of two functions of pwa's src/lib.bats: `_smoke_head_a2_old_answer` (the form before
   pwa#335, which raises KeyError on a reply with no value) and `_smoke_head_a2_named_answer` (the form that writes each
   answer as text). This program takes those strings from the source (the member `src/lib.bats` of the archive bats.lock
   names, whose sha256 it checks, or a file), sets them as the body of `def document_answer(answer)` of a program of
   python3 (`-I -B -c`), and runs it once for each case of the cases directory with the reply as its argument:

     <cases>/named/<case>/{reply,expect}   the named form must exit 0 and print a text that holds `expect`
     <cases>/old/<case>/{reply,expect}     the old form must die: a non-zero exit and an error that holds `expect`
                                           (the control: it shows the cases see the fault)

   usage: page_state_no_value <cases> --source <file>
          page_state_no_value <cases> --lock <bats.lock> <package repository>
   The last line is `<n> cases, <m> refused`, and the exit status is 1 when m > 0 or the arguments are wrong (the
   prelude's exit_void, as among's and anchors'). Sizes are in the types: a source file or archive at most 1048575 bytes, a
   reply, an expect and a script at most 65536, what python3 prints at most 65536 of each stream (the rest is read and
   dropped, so the child never blocks on a full pipe).

   What differs from the Python: the stand-in DevTools (an HTTP listing and a WebSocket server) is gone, because no bats
   package has sockets, so the script is not run whole: only the lines that read the answer are (the frame and
   handshake code of the heredoc is not exercised here). The server is the avenue exhausted: the whole script, frames
   and handshake, is run against a stand-in DevTools by pwa, which owns it (case 11 of pwa's
   tests/android-smoke-dom/check.sh, pwa#335), and pwa#212 moves that harness to bats. *)

val g_cases = ref<int>(0)
val g_refused = ref<int>(0)

(* The byte at i of the n bytes, or 0 outside them (lint_text's byte_in takes only an index below n) *)
fn byte_or_zero {l:agz}{m:pos}{n:nat | n <= m}{i:int} (bytes: !$A.arr(byte, l, m), n: int n, i: int i): int =
  if i < 0 then 0
  else if i >= n then 0
  else byte_in(bytes, n, i)

fn is_word (c: int): bool = (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c = 95

(* ============================================================
   The script: the strings of a pwa function
   ============================================================ *)

fn put_char {l:agz}{o:nat | o <= 65536} (a: !$A.arr(byte, l, 65536), o: int o, c: int): [q:nat | q <= 65536] int q =
  if o >= 65536 then 65536
  else let
    val () = $A.set<byte>(a, o, $A.int2byte($AR.low_byte(c)))
  in o + 1 end

fun put_text_loop {l:agz}{o:nat | o <= 65536}{sl:nat}{i:nat | i <= sl} .<sl - i>.
  (a: !$A.arr(byte, l, 65536), o: int o, s: string sl, slen: int sl, i: int i): [q:nat | q <= 65536] int q =
  if i >= slen then o
  else put_text_loop(a, put_char(a, o, char2int0(string_get_at(s, i))), s, slen, i + 1)

fn put_text {l:agz}{o:nat | o <= 65536}{sl:nat} (a: !$A.arr(byte, l, 65536), o: int o, s: string sl): [q:nat | q <= 65536] int q =
  put_text_loop(a, o, s, g1u2i(string1_length(s)), 0)

fun put_bytes_loop {l:agz}{ls:agz}{m:pos}{n:nat | n <= m}{o:nat | o <= 65536}{i:nat | i <= n} .<n - i>.
  (a: !$A.arr(byte, l, 65536), o: int o, src: !$A.arr(byte, ls, m), n: int n, i: int i): [q:nat | q <= 65536] int q =
  if i >= n then o
  else put_bytes_loop(a, put_char(a, o, byte_or_zero(src, n, i)), src, n, i + 1)

fn at_text {l:agz}{m:pos}{n:nat | n <= m}{p:int}{sl:nat} (a: !$A.arr(byte, l, m), n: int n, p: int p, s: string sl): bool =
  if p < 0 then false else text_is_here(has_text_at(a, n, p, s))

(* The position of the line `fn <name>` (the name ends there) from p, or -1 *)
fun find_fn_loop {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}{sl:nat} .<n - p>.
  (src: !$A.arr(byte, l, m), n: int n, p: int p, name: string sl): [q:int | ~1 <= q; q <= n] int q =
  if p >= n then ~1
  else if at_text(src, n, p, "fn ") && at_text(src, n, p + 3, name)
          && ~is_word(byte_or_zero(src, n, p + 3 + g1u2i(string1_length(name)))) then p
  else let
    val e = line_end(src, n, p)
  in
    if e >= n then ~1 else find_fn_loop(src, n, e + 1, name)
  end

(* The start of the first line after the one at p that begins a function or a comment, or n *)
fun body_end_loop {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (src: !$A.arr(byte, l, m), n: int n, p: int p): [q:nat | q <= n] int q = let
  val e = line_end(src, n, p)
in
  if e >= n then n
  else if at_text(src, n, e + 1, "fn ") || at_text(src, n, e + 1, "(*") then e + 1
  else body_end_loop(src, n, e + 1)
end

(* The closing quote of the string that starts at p, when a `)` follows it: its position, or -1 *)
fun string_end_loop {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (src: !$A.arr(byte, l, m), n: int n, p: int p): [q:int | q >= ~1; q < 0 || q >= p] int q =
  if p >= n then ~1
  else if byte_or_zero(src, n, p) = 92 then (if p + 2 <= n then string_end_loop(src, n, p + 2) else ~1)
  else if byte_or_zero(src, n, p) = 34 then (if byte_or_zero(src, n, p + 1) = 41 then p else ~1)
  else string_end_loop(src, n, p + 1)

(* src[p, e) with the escapes \n \t \" \\ resolved and any other kept as it is *)
fun unescape_loop {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}{lo:agz}{o:nat | o <= 65536} .<n - p>.
  (src: !$A.arr(byte, l, m), n: int n, p: int p, e: int, out: !$A.arr(byte, lo, 65536), o: int o): [q:nat | q <= 65536] int q =
  if p >= n then o
  else if p >= e then o
  else let
    val c = byte_or_zero(src, n, p)
  in
    if c != 92 then unescape_loop(src, n, p + 1, e, out, put_char(out, o, c))
    else if p + 1 >= e then unescape_loop(src, n, p + 1, e, out, put_char(out, o, c))
    else if p + 1 >= n then o
    else let
      val d = byte_or_zero(src, n, p + 1)
    in
      if d = 110 then unescape_loop(src, n, p + 2, e, out, put_char(out, o, 10))
      else if d = 116 then unescape_loop(src, n, p + 2, e, out, put_char(out, o, 9))
      else if d = 34 || d = 92 then unescape_loop(src, n, p + 2, e, out, put_char(out, o, d))
      else unescape_loop(src, n, p + 2, e, out, put_char(out, put_char(out, o, 92), d))
    end
  end

(* Every `$B.bput(b, "...")` of src[p, bend), its string unescaped, put after o *)
fun strings_loop {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}{lo:agz}{o:nat | o <= 65536} .<n - p>.
  (src: !$A.arr(byte, l, m), n: int n, p: int p, bend: int, out: !$A.arr(byte, lo, 65536), o: int o): [q:nat | q <= 65536] int q =
  if p >= n then o
  else if p >= bend then o
  else if p + 12 > n then o
  else if at_text(src, n, p, "$B.bput(b, \"") then let
    val e = string_end_loop(src, n, p + 12)
  in
    if e < 0 then strings_loop(src, n, p + 1, bend, out, o)
    else if e + 2 > n then o
    else strings_loop(src, n, e + 2, bend, out, unescape_loop(src, n, p + 12, e, out, o))
  end
  else strings_loop(src, n, p + 1, bend, out, o)

(* The script for the function `name` of the source: -1 when the source has no such function or it puts no string, else the
   length of the script in out *)
fn script_of {l:agz}{m:pos}{n:nat | n <= m}{sl:nat}{lo:agz}
  (src: !$A.arr(byte, l, m), n: int n, name: string sl, out: !$A.arr(byte, lo, 65536)): [q:int | q <= 65536] int q = let
  val start = find_fn_loop(src, n, 0, name)
in
  if start < 0 then ~1
  else let
    val bend = body_end_loop(src, n, start)
    val o0 = put_text(out, 0, "import json, sys\ndef document_answer(answer):\n")
    val o1 = strings_loop(src, n, start, bend, out, o0)
  in
    if o1 = o0 then ~1
    else put_text(out, o1, "print(document_answer(json.loads(sys.argv[1])))\n")
  end
end

(* ============================================================
   Running python3
   ============================================================ *)

fn arg_of {sn:nat | sn <= 1024} (s: string sn): $P.arg_entry = let
  var b = $B.create()
  val () = $B.bput(b, s)
  val @(arr, len) = $B.into_arr(b)
in @(arr, len) end

fn arg_of_array {l:agz}{n:nat | n <= 65536} (a: $A.arr(byte, l, 65536), n: int n): $P.arg_entry = @(a, n)

fun copy_chunk_loop {lc:agz}{lo:agz}{k:nat | k <= 4096}{o:nat | o <= 65536}{i:nat | i <= k} .<k - i>.
  (chunk: !$A.arr(byte, lc, 4096), k: int k, out: !$A.arr(byte, lo, 65536), o: int o, i: int i): [q:nat | q <= 65536] int q =
  if i >= k then o
  else copy_chunk_loop(chunk, k, out, put_char(out, o, byte2int0($A.get<byte>(chunk, i))), i + 1)

(* Reads the descriptor to its end: the first 65536 bytes are kept, the rest read and dropped *)
fun drain_loop {lc:agz}{lo:agz}{o:nat | o <= 65536}{fuel:nat} .<fuel>.
  (f: !$F.fd, chunk: !$A.arr(byte, lc, 4096), out: !$A.arr(byte, lo, 65536), o: int o, fuel: int fuel): [q:nat | q <= 65536] int q =
  if fuel <= 0 then o
  else
    case+ $F.file_read(f, chunk, 4096) of
    | ~$R.err(_) => o
    | ~$R.ok(k) =>
      if k <= 0 then o
      else drain_loop(f, chunk, out, copy_chunk_loop(chunk, k, out, o, 0), fuel - 1)

fn drain {lo:agz} (p: $P.pipe_end(true), out: !$A.arr(byte, lo, 65536)): [q:nat | q <= 65536] int q =
  case+ p of
  | ~$P.pipe_fd(f) => let
      val chunk = $A.alloc<byte>(4096)
      val n = drain_loop(f, chunk, out, 0, 1048576)
      val () = $A.free<byte>(chunk)
      val () = $R.discard<int><$F.io_error>($F.file_close(f))
    in n end

(* The exit status n as n, a signal n as 1000 + n, a wait that failed as -2 and an unexpected status as -3 *)
fn outcome_code (o: $P.child_outcome): int =
  case+ o of
  | ~$P.child_exited(n) => n
  | ~$P.child_signaled(n) => 1000 + n
  | ~$P.child_wait_failed(_) => ~2
  | ~$P.child_wait_unexpected(_) => ~3

(* python3 -B -I -c <script> <reply>: its exit code (-1 when it could not start), and what it wrote to stdout and stderr *)
fn run_python {lo,le:agz}
  (script: $P.arg_entry, reply: $P.arg_entry, out: !$A.arr(byte, lo, 65536), err: !$A.arr(byte, le, 65536))
  : @(int, [a:nat | a <= 65536] int a, [b:nat | b <= 65536] int b) = let
  val (nul | pa) = $P.path_of_string_proved("python3")
  val @(fp, bp) = $A.barr_freeze(pa)
  val argv = $L.list_vt_cons(arg_of("python3"), $L.list_vt_cons(arg_of("-B"), $L.list_vt_cons(arg_of("-I"),
    $L.list_vt_cons(arg_of("-c"), $L.list_vt_cons(script, $L.list_vt_cons(reply, $L.list_vt_nil()))))))
  val r = $P.spawn_inherit_env_proved(nul | bp, argv, $P.dev_null(), $P.pipe_new(), $P.pipe_new())
  val () = $A.cborrow_drop(fp, bp)
  val () = $A.barr_free($A.barr_thaw(fp))
in
  case+ r of
  | ~$R.ok(sp) => let
      val+ ~$P.spawn_pipes_mk(c, i, o, e) = sp
      val () = $P.pipe_end_close(i)
      val outn = drain(o, out)
      val errn = drain(e, err)
      val code = outcome_code($P.child_wait_outcome(c))
    in @(code, outn, errn) end
  | ~$R.err(_) => @(~1, 0, 0)
end

(* ============================================================
   The cases
   ============================================================ *)

fun same_loop {l:agz}{m:pos}{n:nat | n <= m}{p:int}{le:agz}{me:pos}{w:nat | w <= me}{i:nat | i <= w} .<w - i>.
  (hay: !$A.arr(byte, l, m), n: int n, p: int p, needle: !$A.arr(byte, le, me), w: int w, i: int i): bool =
  if i >= w then true
  else if p + i >= n then false
  else if byte_or_zero(hay, n, p + i) = byte_or_zero(needle, w, i) then same_loop(hay, n, p, needle, w, i + 1)
  else false

(* hay[0, n) holds the bytes needle[0, w) *)
fun contains_loop {l:agz}{m:pos}{n:nat | n <= m}{le:agz}{me:pos}{w:nat | w <= me}{p:nat | p <= n} .<n - p>.
  (hay: !$A.arr(byte, l, m), n: int n, p: int p, needle: !$A.arr(byte, le, me), w: int w): bool =
  if p + w > n then false
  else if same_loop(hay, n, p, needle, w, 0) then true
  else if p >= n then false
  else contains_loop(hay, n, p + 1, needle, w)

(* <cases>/<group>/<name>/<leaf> read whole *)
fn case_file {lc:agz}{cn:nat | cn <= 4096}{ln:agz}{k:nat | k < 1024}{gl:nat}{fl:nat}
  (cases: !$A.arr(byte, lc, 4096), cn: int cn, group: string gl, name: !$A.arr(byte, ln, 1024), k: int k, leaf: string fl): small_text = let
  val path = new_path()
  val after_group = path_join_bytes(path, path_fits(0), cases, cn, group)
  val after_slash = path_add_text(path, after_group, "/")
  val after_name = path_add_bytes(path, after_slash, name, k)
in
  case+ path_add_text(path, after_name, leaf) of
  | ~path_does_not_fit() => let
      val () = $A.free<byte>(path)
    in small_unreadable($F.InvalidFilename()) end
  | ~path_fits(_) => read_small(path)
end

fn say_case {ln:agz}{k:nat | k < 1024} (group: string, name: !$A.arr(byte, ln, 1024), k: int k): void = let
  val () = print! (group, "/")
  val () = print_span(name, k, 0, k)
in print! (": ") end

fn fail_case {ln:agz}{k:nat | k < 1024} (group: string, name: !$A.arr(byte, ln, 1024), k: int k, why: string): void = let
  val () = !g_cases := !g_cases + 1
  val () = !g_refused := !g_refused + 1
  val () = print! ("FAIL ")
  val () = say_case(group, name, k)
in println! (why) end

fn fail_text (why: string): void = let
  val () = !g_cases := !g_cases + 1
  val () = !g_refused := !g_refused + 1
in println! ("FAIL ", why) end

fn head_end {a:nat} (a: int a): [u:nat | u <= a] int u = if a > 300 then 300 else a

fn tail_start {b:nat} (b: int b): [i:nat | i <= b] int i = if b > 300 then b - 300 else 0

fn say_streams {lo,le:agz}{a:nat | a <= 65536}{b:nat | b <= 65536}
  (code: int, out: !$A.arr(byte, lo, 65536), a: int a, err: !$A.arr(byte, le, 65536), b: int b): void = let
  val () = println! ("  exit ", code)
  val () = print! ("  stdout: ")
  val () = print_span(out, a, 0, head_end(a))
  val () = println! ()
  val () = print! ("  stderr: ")
  val () = print_span(err, b, tail_start(b), b)
in println! () end

fn say_ok {ln:agz}{k:nat | k < 1024} (group: string, name: !$A.arr(byte, ln, 1024), k: int k, code: int): void = let
  val () = print! ("ok   ")
  val () = say_case(group, name, k)
in println! ("exit ", code) end

fn bad_case {ln:agz}{k:nat | k < 1024}{le:agz}{me:pos}{want:nat | want < me}{lo:agz}{lr:agz}{a:nat | a <= 65536}{b:nat | b <= 65536}
  (named: bool, group: string, name: !$A.arr(byte, ln, 1024), k: int k, expect: !$A.arr(byte, le, me), want: int want,
   code: int, out: !$A.arr(byte, lo, 65536), a: int a, err: !$A.arr(byte, lr, 65536), b: int b): void = let
  val () = !g_refused := !g_refused + 1
  val () = print! ("FAIL ")
  val () = say_case(group, name, k)
  val () = (if named then println! ("the named form did not exit 0 with the expected text") else println! ("the old form did not die with the expected error"))
  val () = print! ("  expected: ")
  val () = print_span(expect, want, 0, want)
  val () = println! ()
in say_streams(code, out, a, err, b) end

(* The named form must exit 0 and print the expected text; the old form must die with it on standard error *)
fn verdict {lo:agz}{lr:agz}{le:agz}{me:pos}{want:nat | want <= me}{a:nat | a <= 65536}{b:nat | b <= 65536}
  (named: bool, code: int, out: !$A.arr(byte, lo, 65536), a: int a, err: !$A.arr(byte, lr, 65536), b: int b,
   expect: !$A.arr(byte, le, me), want: int want): bool =
  if named then (if code = 0 then contains_loop(out, a, 0, expect, want) else false)
  else (if code != 0 then contains_loop(err, b, 0, expect, want) else false)

(* The verdict of a case said, and the two streams freed *)
fn finish_case {ln:agz}{k:nat | k < 1024}{le:agz}{me:pos}{want:nat | want < me}{lo:agz}{lr:agz}{a:nat | a <= 65536}{b:nat | b <= 65536}
  (ok: bool, named: bool, group: string, name: !$A.arr(byte, ln, 1024), k: int k, expect: !$A.arr(byte, le, me), want: int want,
   code: int, out: $A.arr(byte, lo, 65536), a: int a, err: $A.arr(byte, lr, 65536), b: int b): void = let
  val () = (if ok then say_ok(group, name, k, code)
    else bad_case(named, group, name, k, expect, want, code, out, a, err, b))
  val () = $A.free<byte>(out)
in $A.free<byte>(err) end

(* One case: the script run with the reply; `named` says the form must succeed *)
fn judge_case {ls:agz}{sn:nat | sn <= 65536}{ln:agz}{k:nat | k < 1024}{lr:agz}{rn:nat}{mr:pos | rn < mr}{le:agz}{en:nat}{me:pos | en < me}
  (named: bool, group: string, script: !$A.arr(byte, ls, 65536), sn: int sn, name: !$A.arr(byte, ln, 1024), k: int k,
   reply: !$A.arr(byte, lr, mr), rn: int rn, expect: !$A.arr(byte, le, me), en: int en): void = let
  val () = !g_cases := !g_cases + 1
  val sent = $A.alloc<byte>(65536)
  val so = put_bytes_loop(sent, 0, script, sn, 0)
  val rep = $A.alloc<byte>(65536)
  val ro = put_bytes_loop(rep, 0, reply, rn, 0)
  val out = $A.alloc<byte>(65536)
  val err = $A.alloc<byte>(65536)
  val @(code, a, b) = run_python(arg_of_array(sent, so), arg_of_array(rep, ro), out, err)
  val want = trim_newlines(expect, en)
  val ok = verdict(named, code, out, a, err, b, expect, want)
in finish_case(ok, named, group, name, k, expect, want, code, out, a, err, b) end

fn judge_pair {ls:agz}{sn:nat | sn <= 65536}{ln:agz}{k:nat | k < 1024}
  (named: bool, group: string, script: !$A.arr(byte, ls, 65536), sn: int sn, name: !$A.arr(byte, ln, 1024), k: int k,
   r: small_text, x: small_text): void =
  case+ r of
  | ~small_ok(ra, rn) => (case+ x of
      | ~small_ok(xa, xn) => let
          val () = judge_case(named, group, script, sn, name, k, ra, rn, xa, xn)
          val () = $A.free<byte>(xa)
        in $A.free<byte>(ra) end
      | ~small_absent() => let
          val () = $A.free<byte>(ra)
        in fail_case(group, name, k, "no expect file") end
      | ~small_too_large() => let
          val () = $A.free<byte>(ra)
        in fail_case(group, name, k, "the expect is larger than 65536 bytes: it is not read") end
      | ~small_unreadable(_) => let
          val () = $A.free<byte>(ra)
        in fail_case(group, name, k, "the expect cannot be read") end
      | ~small_changed() => let
          val () = $A.free<byte>(ra)
        in fail_case(group, name, k, "the expect changed while it was read") end)
  | ~small_absent() => let
      val () = small_text_free(x)
    in fail_case(group, name, k, "no reply file") end
  | ~small_too_large() => let
      val () = small_text_free(x)
    in fail_case(group, name, k, "the reply is larger than 65536 bytes: it is not read") end
  | ~small_unreadable(_) => let
      val () = small_text_free(x)
    in fail_case(group, name, k, "the reply cannot be read") end
  | ~small_changed() => let
      val () = small_text_free(x)
    in fail_case(group, name, k, "the reply changed while it was read") end

fn judge_entry {gl:nat}{lc:agz}{cn:nat | cn <= 4096}{ls:agz}{sn:nat | sn <= 65536}{ln:agz}{k:nat | k < 1024}
  (named: bool, group: string gl, cases: !$A.arr(byte, lc, 4096), cn: int cn, script: !$A.arr(byte, ls, 65536), sn: int sn,
   name: !$A.arr(byte, ln, 1024), k: int k): void =
  if is_dot_name(name, k) then ()
  else judge_pair(named, group, script, sn, name, k,
    case_file(cases, cn, group, name, k, "/reply"), case_file(cases, cn, group, name, k, "/expect"))

fun judge_all {gl:nat}{lc:agz}{cn:nat | cn <= 4096}{ls:agz}{sn:nat | sn <= 65536}{n:nat}{i:nat | i <= n} .<n - i>.
  (named: bool, group: string gl, cases: !$A.arr(byte, lc, 4096), cn: int cn, script: !$A.arr(byte, ls, 65536), sn: int sn,
   es: !$F.entries(n), n: int n, i: int i): void =
  if i >= n then ()
  else let
    val @(name, k) = entry_name(es, i)
    val () = judge_entry(named, group, cases, cn, script, sn, name, k)
    val () = $A.free<byte>(name)
  in judge_all(named, group, cases, cn, script, sn, es, n, i + 1) end

fn judge_group {gl:nat}{lc:agz}{cn:nat | cn <= 4096}{ls:agz}{sn:nat | sn <= 65536}
  (named: bool, group: string gl, cases: !$A.arr(byte, lc, 4096), cn: int cn, script: !$A.arr(byte, ls, 65536), sn: int sn): void = let
  val path = new_path()
in
  case+ path_join_bytes(path, path_fits(0), cases, cn, group) of
  | ~path_does_not_fit() => let
      val () = $A.free<byte>(path)
    in fail_text("the path of the cases does not fit in 8191 bytes") end
  | ~path_fits(_) =>
    case+ read_directory(path) of
    | ~$R.err(e) => fail_text("cannot list the cases of one form")
    | ~$R.ok(es) => let
        val n = $F.entries_count(es)
        val () = judge_all(named, group, cases, cn, script, sn, es, n, 0)
      in $F.entries_free(es) end
end

(* One form of the source src[0, n) against its cases: its script is made in a buffer of its own *)
fn run_form {lc:agz}{cn:nat | cn <= 4096}{l:agz}{m:pos}{n:nat | n <= m}{gl:nat}{fl:nat}
  (named: bool, group: string gl, fname: string fl, cases: !$A.arr(byte, lc, 4096), cn: int cn, src: !$A.arr(byte, l, m), n: int n): void = let
  val buf = $A.alloc<byte>(65536)
  val sn = script_of(src, n, fname, buf)
in
  if sn < 0 then let
    val () = $A.free<byte>(buf)
  in fail_text("the source has no function of the form that puts a string") end
  else let
    val () = judge_group(named, group, cases, cn, buf, sn)
  in $A.free<byte>(buf) end
end

(* Both forms of the source src[0, n) against the cases *)
fn run_source {lc:agz}{cn:nat | cn <= 4096}{l:agz}{m:pos}{n:nat | n <= m}
  (cases: !$A.arr(byte, lc, 4096), cn: int cn, src: !$A.arr(byte, l, m), n: int n): void = let
  val () = run_form(true, "named", "_smoke_head_a2_named_answer", cases, cn, src, n)
in run_form(false, "old", "_smoke_head_a2_old_answer", cases, cn, src, n) end

(* ============================================================
   The source
   ============================================================ *)

(* The end of the field of src[0, n) that starts at p: its space or newline, or n *)
fun field_end_loop {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (src: !$A.arr(byte, l, m), n: int n, p: int p): [q:nat | p <= q; q <= n] int q =
  if p >= n then p
  else if is_space(byte_or_zero(src, n, p)) then p
  else field_end_loop(src, n, p + 1)

fn clamp_to {x:int}{n:nat} (x: int x, n: int n): [q:nat | q <= n] int q = if x < 0 then 0 else if x > n then n else x

fun find_line_loop {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (src: !$A.arr(byte, l, m), n: int n, p: int p): [q:int | ~1 <= q; q <= n] int q =
  if p >= n then ~1
  else if at_text(src, n, p, "pwa ") then p
  else let
    val e = line_end(src, n, p)
  in
    if e >= n then ~1 else find_line_loop(src, n, e + 1)
  end

fun same_digest_loop {l:agz}{m:pos}{n:nat | n <= m}{at:int}{lh:agz}{i:nat | i <= 64} .<64 - i>.
  (lock: !$A.arr(byte, l, m), n: int n, at: int at, hex: !$A.arr(byte, lh, 64), i: int i): bool =
  if i >= 64 then true
  else if byte_or_zero(lock, n, at + i) = byte_or_zero(hex, 64, i) then same_digest_loop(lock, n, at, hex, i + 1)
  else false

(* The archive arc[0, an) is the one whose sha256 is the lock's digest lock[ds, de) *)
fn digest_matches {la:agz}{ma:pos}{an:nat | an <= ma}{l:agz}{m:pos}{n:nat | n <= m}{ds:int}
  (arc: !$A.arr(byte, la, ma), an: int an, lock: !$A.arr(byte, l, m), n: int n, ds: int ds, de: int): bool =
  if de - ds != 64 then false
  else let
    val c = $SH.init()
    val () = $SH.update(c, arc, an)
    val hex = $A.alloc<byte>(64)
    val () = $SH.finish(c, hex)
    val same = same_digest_loop(lock, n, ds, hex, 0)
    val () = $A.free<byte>(hex)
  in same end

fn run_archive {lc:agz}{cn:nat | cn <= 4096}{la:agz}{ma:pos}{an:nat | an <= ma}
  (cases: !$A.arr(byte, lc, 4096), cn: int cn, arc: !$A.arr(byte, la, ma), an: int an): void =
  case+ archive_member(arc, an, "src/lib.bats") of
  | ~member_ok(src, n) => let
      val () = run_source(cases, cn, src, n)
    in $A.free<byte>(src) end
  | ~member_missing() => fail_text("the archive has no member src/lib.bats that is stored or deflated with its header inside the archive")
  | ~member_malformed() => fail_text("the archive has no central directory, src/lib.bats has no local header or data inside it, or its deflate is malformed")
  | ~member_too_large() => fail_text("src/lib.bats is larger than 1048575 bytes: it is not read")

(* The pwa archive the lock text names, in the repository repo[0, rn) *)
fn run_lock {lc:agz}{cn:nat | cn <= 4096}{l:agz}{m:pos}{n:nat | n <= m}{lr:agz}{rn:nat | rn <= 4096}
  (cases: !$A.arr(byte, lc, 4096), cn: int cn, lock: !$A.arr(byte, l, m), n: int n, repo: !$A.arr(byte, lr, 4096), rn: int rn): void = let
  val at = find_line_loop(lock, n, 0)
in
  if at < 0 then fail_text("bats.lock names no pwa")
  else let
    val vs = clamp_to(at + 4, n)
    val ve = field_end_loop(lock, n, vs)
    val ds = clamp_to(ve + 1, n)
    val de = field_end_loop(lock, n, ds)
    val path = new_path()
    val after_directory = path_join_bytes(path, path_fits(0), repo, rn, "pwa")
    val after_prefix = path_add_text(path, after_directory, "/pwa_")
    val after_version = path_add_range(path, after_prefix, lock, n, vs, ve)
  in
    case+ path_add_text(path, after_version, ".bats") of
    | ~path_does_not_fit() => let
      val () = $A.free<byte>(path)
    in fail_text("the path of the archive does not fit in 8191 bytes") end
    | ~path_fits(_) => let
      val () = print! ("pwa ")
      val () = print_span(lock, n, vs, ve)
      val () = println! ()
    in
      case+ read_large(path) of
      | ~small_ok(arc, an) =>
        if digest_matches(arc, an, lock, n, ds, de) then let
          val () = run_archive(cases, cn, arc, an)
        in $A.free<byte>(arc) end
        else let
          val () = $A.free<byte>(arc)
        in fail_text("the archive does not hash to the sha256 bats.lock names") end
      | ~small_absent() => fail_text("the archive the lock names is not in the repository")
      | ~small_too_large() => fail_text("the archive is larger than 1048575 bytes: it is not read")
      | ~small_unreadable(_) => fail_text("the archive cannot be read")
      | ~small_changed() => fail_text("the archive changed while it was read")
    end
  end
end

(* ============================================================
   The arguments
   ============================================================ *)

fn path_of_arg {l:agz}{n:nat | n <= 4096} (args: !$A.arr(byte, l, 4096), n: int n, i: int)
  : [lp:agz][k:nat | k <= 4096] @($A.arr(byte, lp, 4096), int k) = let
  val s = arg_start(args, n, 0, i)
in
  if s >= n then let
    val a = $A.alloc<byte>(4096)
  in @(a, 0) end
  else arg_copy(args, n, s, arg_end(args, n, s))
end

fn arg_is {l:agz}{n:nat | n <= 4096}{sl:nat} (args: !$A.arr(byte, l, 4096), n: int n, i: int, s: string sl): bool = let
  val st = arg_start(args, n, 0, i)
in
  if st >= n then false
  else at_text(args, n, st, s) && arg_end(args, n, st) - st = g1u2i(string1_length(s))
end

fn usage (): void = println! ("usage: page_state_no_value <cases> --source <file> | <cases> --lock <bats.lock> <package repository>")

(* The run on the arguments: true when it ran and refused nothing *)
fn run_args {l:agz}{n:nat | n <= 4096} (args: !$A.arr(byte, l, 4096), n: int n): bool =
  if n >= 4096 then let
    val () = println! ("the arguments are longer than 4095 bytes")
  in false end
  else if arg_is(args, n, 2, "--source") then let
    val @(cases, cn) = path_of_arg(args, n, 1)
    val @(file, fn1) = path_of_arg(args, n, 3)
    val path = new_path()
    val () = (case+ path_add_bytes(path, path_fits(0), file, fn1) of
      | ~path_does_not_fit() => let
        val () = $A.free<byte>(path)
      in fail_text("the path of the source does not fit in 8191 bytes") end
      | ~path_fits(_) => (case+ read_large(path) of
        | ~small_ok(src, sn) => let
            val () = run_source(cases, cn, src, sn)
          in $A.free<byte>(src) end
        | ~small_absent() => fail_text("the source file is not there")
        | ~small_too_large() => fail_text("the source is larger than 1048575 bytes: it is not read")
        | ~small_unreadable(_) => fail_text("the source cannot be read")
        | ~small_changed() => fail_text("the source changed while it was read")))
    val () = $A.free<byte>(file)
    val () = $A.free<byte>(cases)
    val () = println! (!g_cases, " cases, ", !g_refused, " refused")
  in !g_refused = 0 end
  else if arg_is(args, n, 2, "--lock") then let
    val @(cases, cn) = path_of_arg(args, n, 1)
    val @(lockp, ln) = path_of_arg(args, n, 3)
    val @(repo, rn) = path_of_arg(args, n, 4)
    val path = new_path()
    val () = (case+ path_add_bytes(path, path_fits(0), lockp, ln) of
      | ~path_does_not_fit() => let
        val () = $A.free<byte>(path)
      in fail_text("the path of bats.lock does not fit in 8191 bytes") end
      | ~path_fits(_) => (case+ read_small(path) of
        | ~small_ok(lock, lkn) => let
            val () = run_lock(cases, cn, lock, lkn, repo, rn)
          in $A.free<byte>(lock) end
        | ~small_absent() => fail_text("bats.lock is not there")
        | ~small_too_large() => fail_text("bats.lock is larger than 65536 bytes: it is not read")
        | ~small_unreadable(_) => fail_text("bats.lock cannot be read")
        | ~small_changed() => fail_text("bats.lock changed while it was read")))
    val () = $A.free<byte>(repo)
    val () = $A.free<byte>(lockp)
    val () = $A.free<byte>(cases)
    val () = println! (!g_cases, " cases, ", !g_refused, " refused")
  in !g_refused = 0 end
  else let
    val () = usage()
  in false end

fn run_main {l:agz} (args: $A.arr(byte, l, 4096)): bool = let
  val passed = (case+ $E.args_read(args, 4096) of
    | ~$R.none() => let
        val () = usage()
      in false end
    | ~$R.some(n) => run_args(args, n)): bool
  val () = $A.free<byte>(args)
in passed end

(* The exit status is 1 when a case was refused or the arguments were wrong *)
implement main0 () = if run_main($A.alloc<byte>(4096)) then () else exit_void(1)
