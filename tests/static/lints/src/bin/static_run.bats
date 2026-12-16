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
#use sha256 as H

staload "lint_text.sats"
staload "procs.sats"

(* static_run: the steps of tests/static/run.sh that run the lints programs (quire#1352, keyword: static run), each
   with its accept and reject fixture trees: anchors, pre_push_test, e2e_waits, page_state_no_value, among and
   proofs_audit. A step runs one program with its standard output and standard error in one file of the work
   directory (as a shell's `> log 2>&1`), reads the file back and says `ok   <label>` or `FAIL <label>` as run.sh did,
   and the exit status is 1 when any step failed.

   usage: static_run <the root of the checkout> <the work directory> <the directory of the lints programs>
                     <the package repository>
   The four arguments are at most 4095 bytes together and hold no space (a command is run as a text of words split at
   spaces, procs's `spaced`). A log is read whole when it is at most 1048575 bytes and a longer one fails its step
   with a line that says so; the expect text of a fixture is at most 65535 bytes. A fixture's name is at most 1023
   bytes (a longer one is not listed), a name that starts with a dot is not a fixture, and every other name in a
   fixture tree is a directory (one that is a file fails its step, where the shell's glob skipped it). *)

val g_refused = ref<int>(0)

fn refuse (): void = !g_refused := !g_refused + 1

(* ============================================================
   The arguments and the commands made of them
   ============================================================ *)

(* Argument number i (the program's own is 0) appended *)
fn put_arg {l:agz}{n:nat | n <= 4096}
  (out: !$B.builder_v >> $B.builder_v, args: !$A.arr(byte, l, 4096), n: int n, i: int): void = let
  val s = arg_start(args, n, 0, i)
  val e = arg_end(args, n, s)
in put_r(out, args, n, s, e) end

(* <root>suffix, <work>suffix and <bin>/<name> *)
fn put_root {l:agz}{n:nat | n <= 4096}{sn:nat}
  (out: !$B.builder_v >> $B.builder_v, args: !$A.arr(byte, l, 4096), n: int n, suffix: string sn): void = let
  val () = put_arg(out, args, n, 1)
in put_s(out, suffix) end

fn put_work {l:agz}{n:nat | n <= 4096}{sn:nat}
  (out: !$B.builder_v >> $B.builder_v, args: !$A.arr(byte, l, 4096), n: int n, suffix: string sn): void = let
  val () = put_arg(out, args, n, 2)
in put_s(out, suffix) end

fn put_prog {l:agz}{n:nat | n <= 4096}{sn:nat}
  (out: !$B.builder_v >> $B.builder_v, args: !$A.arr(byte, l, 4096), n: int n, name: string sn): void = let
  val () = put_arg(out, args, n, 3)
  val () = put_c(out, 47)
in put_s(out, name) end

fn builder_of {sn:nat} (s: string sn): $B.builder_v = let
  var b : $B.builder_v = $B.create()
  val () = put_s(b, s)
in b end

(* ============================================================
   Looking in a log
   ============================================================ *)

(* Whether the k bytes of d are the bytes of h from p on *)
fun match_at {l:agz}{m:pos}{n:nat | n <= m}{ld:agz}{md:pos}{k:nat | k <= md}{p:nat | p + k <= n}{i:nat | i <= k} .<k - i>.
  (h: !$A.arr(byte, l, m), n: int n, d: !$A.arr(byte, ld, md), k: int k, p: int p, i: int i): bool =
  if i >= k then true
  else if byte_in(h, n, p + i) = byte_in(d, k, i) then match_at(h, n, d, k, p, i + 1)
  else false

fun find_from {l:agz}{m:pos}{n:nat | n <= m}{ld:agz}{md:pos}{k:pos | k <= md}{p:nat | p <= n} .<n - p>.
  (h: !$A.arr(byte, l, m), n: int n, d: !$A.arr(byte, ld, md), k: int k, p: int p): bool =
  if p + k > n then false
  else if match_at(h, n, d, k, p, 0) then true
  else find_from(h, n, d, k, p + 1)

(* grep -F: the k bytes of d are somewhere in h (an empty text is) *)
fn contains {l:agz}{m:pos}{n:nat | n <= m}{ld:agz}{md:pos}{k:nat | k <= md}
  (h: !$A.arr(byte, l, m), n: int n, d: !$A.arr(byte, ld, md), k: int k): bool =
  if k <= 0 then true else find_from(h, n, d, k, 0)

(* grep -x: the k bytes of d are a whole line of h *)
fun has_line {l:agz}{m:pos}{n:nat | n <= m}{ld:agz}{md:pos}{k:nat | k <= md}{p:nat | p <= n} .<n - p>.
  (h: !$A.arr(byte, l, m), n: int n, d: !$A.arr(byte, ld, md), k: int k, p: int p): bool = let
  val e = line_end(h, n, p)
in
  if e = p + k && match_at(h, n, d, k, p, 0) then true
  else if e >= n then false
  else has_line(h, n, d, k, e + 1)
end

(* The end of the last line (what `tail -n 1` prints): the end of the bytes without their last newline *)
fn tail_end {l:agz}{m:pos}{n:nat | n <= m} (a: !$A.arr(byte, l, m), n: int n): [e:nat | e <= n] int e =
  if n > 0 then (if byte_in(a, n, n - 1) = 10 then n - 1 else n) else n

fun last_start {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p): [s:nat | s <= p] int s =
  if p <= 0 then 0
  else if byte_in(a, n, p - 1) = 10 then p
  else last_start(a, n, p - 1)

fn show_tail {l:agz}{m:pos}{n:nat | n <= m} (a: !$A.arr(byte, l, m), n: int n): void = let
  val e = tail_end(a, n)
  val s = last_start(a, n, e)
in print_span(a, n, s, e) end

(* Whether the last line ends with the k bytes of d *)
fn tail_ends {l:agz}{m:pos}{n:nat | n <= m}{ld:agz}{md:pos}{k:nat | k <= md}
  (a: !$A.arr(byte, l, m), n: int n, d: !$A.arr(byte, ld, md), k: int k): bool = let
  val e = tail_end(a, n)
in
  if e >= k then match_at(a, n, d, k, e - k, 0) else false
end

(* The lines that start as proofs_audit's failures do (grep -E '^(NO VERDICT|BAD VERDICT|#|FAILED)') *)
fun show_failures {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p): void =
  if p >= n then ()
  else let
    val e = line_end(a, n, p)
    val keep = text_is_here(has_text_at(a, n, p, "NO VERDICT")) || text_is_here(has_text_at(a, n, p, "BAD VERDICT"))
      || text_is_here(has_text_at(a, n, p, "#")) || text_is_here(has_text_at(a, n, p, "FAILED"))
    val () = (if keep then let
        val () = print_span(a, n, p, e)
      in println! () end else ())
  in
    if e >= n then () else show_failures(a, n, e + 1)
  end

(* ============================================================
   What a step says
   ============================================================ *)

fn say_ok {ll:agz}{ml:pos}{nl:nat | nl <= ml} (label: !$A.arr(byte, ll, ml), nl: int nl): void = let
  val () = print! ("ok   ")
  val () = print_span(label, nl, 0, nl)
in println! () end

fn say_ok_tail {ll:agz}{ml:pos}{nl:nat | nl <= ml}{lg:agz}{mg:pos}{ng:nat | ng <= mg}
  (label: !$A.arr(byte, ll, ml), nl: int nl, log: !$A.arr(byte, lg, mg), ng: int ng): void = let
  val () = print! ("ok   ")
  val () = print_span(label, nl, 0, nl)
  val () = print! (": ")
  val () = show_tail(log, ng)
in println! () end

(* FAIL <label><why>, then (when with_expect) the expect text and a newline, then (when with_log) the log as it is *)
fn say_fail {ll:agz}{ml:pos}{nl:nat | nl <= ml}{sn:nat}{lg:agz}{mg:pos}{ng:nat | ng <= mg}{le:agz}{me:pos}{ne:nat | ne <= me}
  (label: !$A.arr(byte, ll, ml), nl: int nl, why: string sn, with_expect: bool, ex: !$A.arr(byte, le, me), ne: int ne,
   with_log: bool, log: !$A.arr(byte, lg, mg), ng: int ng): void = let
  val () = refuse()
  val () = print! ("FAIL ")
  val () = print_span(label, nl, 0, nl)
  val () = print! (why)
  val () = (if with_expect then let
      val () = print_span(ex, ne, 0, ne)
    in println! () end else println! ())
in if with_log then print_span(log, ng, 0, ng) else () end

(* How a step is judged (the rule), by what run.sh did:
   0 passes, and says the last line of the log; a failure says the log
   1 an accept fixture: passes
   2 an accept fixture that passes, and holds its expect text when it has one (`has`)
   3 a reject fixture: fails, with `count` findings when count > 0 (the last line ends `, <count> refused`) and holds its expect text
   5 as 0, and a failure says only the failure lines of proofs_audit
   6 an accept fixture that passes and has its expect text as a line
   7 a reject fixture (proofs_audit): fails, and holds its expect text *)
fn settle {ll:agz}{ml:pos}{nl:nat | nl <= ml}{lg:agz}{mg:pos}{ng:nat | ng <= mg}{le:agz}{me:pos}{ne:nat | ne <= me}
  (rule: int, status: int, label: !$A.arr(byte, ll, ml), nl: int nl, log: !$A.arr(byte, lg, mg), ng: int ng,
   ex: !$A.arr(byte, le, me), ne: int ne, has: bool, count: int): void = let
  val passed = (status = 0)
in
  if rule = 0 then
    (if passed then say_ok_tail(label, nl, log, ng)
    else say_fail(label, nl, ":", false, ex, ne, true, log, ng))
  else if rule = 1 then
    (if passed then say_ok(label, nl)
    else say_fail(label, nl, ": should pass", false, ex, ne, true, log, ng))
  else if rule = 2 then
    (if passed && ((not has) || contains(log, ng, ex, ne)) then say_ok(label, nl)
    else say_fail(label, nl, ": should pass", false, ex, ne, true, log, ng))
  else if rule = 3 then
    (if passed then say_fail(label, nl, ": should be rejected", false, ex, ne, false, log, ng)
    else let
      var b : $B.builder_v = $B.create()
      val () = put_s(b, ", ")
      val () = put_i(b, count)
      val () = put_s(b, " refused")
      val @(da, dn) = txt_of(b)
      val count_ok = (if count > 0 then tail_ends(log, ng, da, dn) else true): bool
      val () = $A.free<byte>(da)
    in
      if not count_ok then let
        val () = refuse()
        val () = print! ("FAIL ")
        val () = print_span(label, nl, 0, nl)
        val () = println! (": not ", count, " refused")
      in print_span(log, ng, 0, ng) end
      else if contains(log, ng, ex, ne) then say_ok(label, nl)
      else say_fail(label, nl, ": rejected, but not with: ", true, ex, ne, true, log, ng)
    end)
  else if rule = 5 then
    (if passed then say_ok_tail(label, nl, log, ng)
    else let
      val () = refuse()
      val () = print! ("FAIL ")
      val () = print_span(label, nl, 0, nl)
      val () = println! (":")
    in show_failures(log, ng, 0) end)
  else if rule = 6 then
    (if passed && has_line(log, ng, ex, ne, 0) then say_ok(label, nl)
    else say_fail(label, nl, ": should pass with the line: ", true, ex, ne, true, log, ng))
  else
    (if passed then say_fail(label, nl, ": should fail", false, ex, ne, false, log, ng)
    else if contains(log, ng, ex, ne) then say_ok(label, nl)
    else say_fail(label, nl, ": failed, but not with: ", true, ex, ne, true, log, ng))
end

(* ============================================================
   Running a step
   ============================================================ *)

(* The log at the path pa[0, pn) as text: a log that cannot be read says so in its place *)
fn log_of {l:agz}{m:pos | m <= 524288}{n:nat | n <= m} (pa: !$A.arr(byte, l, m), pn: int n): txt = let
  val @(path, p) = path_of_txt(pa, pn)
in
  if p >= 8192 then let
    val () = $A.free<byte>(path)
  in txt_of_s("the path of the log does not fit") end
  else
    case+ read_large(path) of
    | ~small_ok(a, k) => let
        var b : $B.builder_v = $B.create()
        val () = put_a(b, a, k)
        val () = $A.free<byte>(a)
      in txt_of(b) end
    | ~small_absent() => txt_of_s("the log is absent")
    | ~small_unreadable(_) => txt_of_s("the log cannot be read")
    | ~small_too_large() => txt_of_s("the log is longer than 1048575 bytes")
    | ~small_changed() => txt_of_s("the log changed while it was read")
end

(* The file at the path made by the builder, without the newlines at its end (as $(cat file) reads it), and whether it is there *)
fn file_text (pb: $B.builder_v): @(txt, bool) = let
  val @(pa, pn) = txt_of(pb)
  val r = read_file(pa, pn)
  val () = $A.free<byte>(pa)
in
  case+ r of
  | ~small_ok(a, k) => let
      val k2 = trim_newlines(a, k)
      var b : $B.builder_v = $B.create()
      val () = put_r(b, a, k, 0, k2)
      val () = $A.free<byte>(a)
    in @(txt_of(b), true) end
  | ~small_absent() => @(txt_of_s(""), false)
  | ~small_unreadable(_) => @(txt_of_s(""), false)
  | ~small_too_large() => @(txt_of_s(""), false)
  | ~small_changed() => @(txt_of_s(""), false)
end

fun count_loop {l:agz}{m:pos}{n:nat | n <= m}{i:nat | i <= n} .<n - i>.
  (a: !$A.arr(byte, l, m), n: int n, i: int i, acc: int): int =
  if i >= n then acc
  else let
    val b = byte_in(a, n, i)
  in
    if b >= 48 && b <= 57 && acc < 100000 then count_loop(a, n, i + 1, acc * 10 + (b - 48)) else acc
  end

(* A step: its command (the arguments of `env`, which finds the program) run with its output in the log of the work
   directory, and judged by the rule *)
fn go_case {l:agz}{n:nat | n <= 4096}
  (args: !$A.arr(byte, l, 4096), n: int n, rule: int, label: $B.builder_v, cmd: $B.builder_v, ex: txt, has: bool, count: int): void = let
  val @(la, ln) = txt_of(label)
  var lb : $B.builder_v = $B.create()
  val () = put_work(lb, args, n, "/static-run.log")
  val @(pa, pn) = txt_of(lb)
  val @(wa, wn) = txt_of(cmd)
  var fb : $B.builder_v = $B.create()
  val () = put_s(fb, "env ")
  val () = put_a(fb, wa, wn)
  val () = $A.free<byte>(wa)
  val @(ca, cn) = spaced(fb)
  val status = (if pn > 0 then run_log("env", ca, cn, pa, pn) else 2000): int
  val @(ga, gn) = log_of(pa, pn)
  val @(ea, en) = ex
  val () = settle(rule, status, la, ln, ga, gn, ea, en, has, count)
  val () = $A.free<byte>(la)
  val () = $A.free<byte>(pa)
  val () = $A.free<byte>(ca)
  val () = $A.free<byte>(ga)
  val () = $A.free<byte>(ea)
in () end

fn no_expect (): txt = txt_of_s("")

(* <program> <args> with no expect text: the program's own check of the tree *)
fn go_plain {l:agz}{n:nat | n <= 4096}{sn:nat}{sl:nat}
  (args: !$A.arr(byte, l, 4096), n: int n, rule: int, label: string sl, name: string sn, cmd: $B.builder_v): void =
  go_case(args, n, rule, builder_of(label), cmd, no_expect(), false, 0)

(* ============================================================
   The fixture trees
   ============================================================ *)

(* One fixture: kind 1 anchors, 2 among, 3 e2e_waits, 4 proofs_audit; the tree is the directory of its fixtures and the
   shown is what the label starts with *)
fn run_fixture {l:agz}{n:nat | n <= 4096}{st:nat}{sp:nat}{sv:nat}{ln:agz}{nl:nat | nl < NAME_ARRAY}
  (args: !$A.arr(byte, l, 4096), n: int n, kind: int, tree: string st, shown: string sp, verdict: string sv, accept: bool,
   name: !$A.arr(byte, ln, NAME_ARRAY), nl: int nl): void = let
  var db : $B.builder_v = $B.create()
  val () = put_root(db, args, n, "/tests/static/")
  val () = put_s(db, tree)
  val () = put_c(db, 47)
  val () = put_s(db, verdict)
  val () = put_c(db, 47)
  val () = put_a(db, name, nl)
  val () = put_c(db, 47)
  val @(da, dn) = txt_of(db)
  var lb : $B.builder_v = $B.create()
  val () = put_s(lb, shown)
  val () = put_c(lb, 47)
  val () = put_s(lb, verdict)
  val () = put_c(lb, 47)
  val () = put_a(lb, name, nl)
  var xb : $B.builder_v = $B.create()
  val () = put_a(xb, da, dn)
  val () = put_s(xb, "expect")
  val @(ex, has) = file_text(xb)
  var cb : $B.builder_v = $B.create()
  val () = (if kind = 1 then let
      val () = put_prog(cb, args, n, "anchors")
      val () = put_c(cb, 32)
      val () = put_a(cb, da, dn)
      val () = put_c(cb, 32)
    in put_a(cb, da, dn) end
    else if kind = 2 then let
      val () = put_prog(cb, args, n, "among")
      val () = put_c(cb, 32)
    in put_a(cb, da, dn) end
    else if kind = 3 then let
      val () = put_prog(cb, args, n, "e2e_waits")
      val () = put_c(cb, 32)
    in put_a(cb, da, dn) end
    else let
      val () = put_prog(cb, args, n, "proofs_audit")
      val () = put_s(cb, " --fail-on high --verdicts ")
      val () = put_a(cb, da, dn)
      val () = put_s(cb, "verdicts.txt --fixtures ")
      val () = put_root(cb, args, n, "/tests/static/solver/reject ")
      val () = put_a(cb, da, dn)
      val () = put_s(cb, "src")
    in () end)
  var kb : $B.builder_v = $B.create()
  val () = put_a(kb, da, dn)
  val () = put_s(kb, "count")
  val @(ka, has_count) = file_text(kb)
  val @(ka2, kn) = ka
  val count = (if kind = 3 && not accept then (if has_count then count_loop(ka2, kn, 0, 0) else 1) else 0): int
  val () = $A.free<byte>(ka2)
  val rule = (if kind = 3 then (if accept then 2 else 3)
    else if kind = 4 then (if accept then 6 else 7)
    else (if accept then 1 else 3)): int
  val () = go_case(args, n, rule, lb, cb, ex, has, count)
  val () = $A.free<byte>(da)
in () end

fun run_names {l:agz}{n:nat | n <= 4096}{st:nat}{sp:nat}{sv:nat}{cnt:nat}{i:nat | i <= cnt} .<cnt - i>.
  (args: !$A.arr(byte, l, 4096), n: int n, kind: int, tree: string st, shown: string sp, verdict: string sv, accept: bool,
   entries: !$F.entries(cnt), cnt: int cnt, i: int i): void =
  if i >= cnt then ()
  else let
    val @(name, nl) = entry_name(entries, i)
    val hidden = (nl > 0 && byte_in(name, NAME_ARRAY, 0) = 46): bool
    val () = (if hidden then () else run_fixture(args, n, kind, tree, shown, verdict, accept, name, nl))
    val () = $A.free<byte>(name)
  in run_names(args, n, kind, tree, shown, verdict, accept, entries, cnt, i + 1) end

(* The fixtures of tests/static/<tree>/<verdict>/; a tree with no such directory has none *)
fn run_tree {l:agz}{n:nat | n <= 4096}{st:nat}{sp:nat}{sv:nat}
  (args: !$A.arr(byte, l, 4096), n: int n, kind: int, tree: string st, shown: string sp, verdict: string sv, accept: bool): void = let
  var db : $B.builder_v = $B.create()
  val () = put_root(db, args, n, "/tests/static/")
  val () = put_s(db, tree)
  val () = put_c(db, 47)
  val () = put_s(db, verdict)
  val @(da, dn) = txt_of(db)
  val @(path, p) = path_of_txt(da, dn)
  val () = $A.free<byte>(da)
in
  if p >= 8192 then let
    val () = $A.free<byte>(path)
    val () = refuse()
  in println! ("FAIL ", shown, "/", verdict, ": the path does not fit in ", PATH_ROOM, " bytes") end
  else
    case+ read_directory(path) of
    | ~$R.err(_) => ()
    | ~$R.ok(entries) => let
        val cnt = $F.entries_count(entries)
        val () = run_names(args, n, kind, tree, shown, verdict, accept, entries, cnt, 0)
      in $F.entries_free(entries) end
end

fn run_trees {l:agz}{n:nat | n <= 4096}{st:nat}{sp:nat}
  (args: !$A.arr(byte, l, 4096), n: int n, kind: int, tree: string st, shown: string sp): void = let
  val () = run_tree(args, n, kind, tree, shown, "accept", true)
in run_tree(args, n, kind, tree, shown, "reject", false) end

(* ============================================================
   The steps, in the order run.sh had them
   ============================================================ *)

(* A command of the work directory made by the builder, which must exit 0 *)
fn setup_ok {sn:nat | sn < 524288} (cmd: string sn, b: $B.builder_v): void =
  if sp_ok(cmd, b) then ()
  else let
    val () = refuse()
  in println! ("FAIL ", cmd, " of the work directory did not run") end

fn run_steps {l:agz}{n:nat | n <= 4096} (args: !$A.arr(byte, l, 4096), n: int n): void = let
  (* anchors: a fixture anchors on a marker line (quire#983, quire#1212) *)
  var a0 : $B.builder_v = $B.create()
  val () = put_prog(a0, args, n, "anchors")
  val () = put_c(a0, 32)
  val () = put_root(a0, args, n, "/tests/static ")
  val () = put_root(a0, args, n, "")
  val () = go_plain(args, n, 0, "anchors", "anchors", a0)
  val () = run_trees(args, n, 1, "anchors", "anchors")

  (* the pre-push hook's four checks (quire#973, quire#1213): its scratch directory is in the work directory and is
     removed after the step; the program under test is given no GIT_DIR *)
  var s0 : $B.builder_v = $B.create()
  val () = put_s(s0, "mkdir -p ")
  val () = put_work(s0, args, n, "/scratch")
  val () = setup_ok("mkdir", s0)
  var p0 : $B.builder_v = $B.create()
  val () = put_s(p0, "-u GIT_DIR TMPDIR=")
  val () = put_work(p0, args, n, "/scratch ")
  val () = put_prog(p0, args, n, "pre_push_test")
  val () = put_c(p0, 32)
  val () = put_prog(p0, args, n, "pre_push")
  val () = put_c(p0, 32)
  val () = put_root(p0, args, n, "")
  val () = go_plain(args, n, 0, "pre_push_test", "env", p0)
  var s1 : $B.builder_v = $B.create()
  val () = put_s(s1, "rm -rf ")
  val () = put_work(s1, args, n, "/scratch")
  val () = setup_ok("rm", s1)

  (* the fixed waits of the e2e specs and the quarantine marks (quire#976, quire#1205) *)
  var e0 : $B.builder_v = $B.create()
  val () = put_prog(e0, args, n, "e2e_waits")
  val () = put_c(e0, 32)
  val () = put_root(e0, args, n, "")
  val () = go_plain(args, n, 0, "e2e_waits", "e2e_waits", e0)
  val () = run_trees(args, n, 3, "e2e_waits", "e2e_waits")

  (* the page-state script of the locked pwa package (quire#1141, quire#1215) *)
  var g0 : $B.builder_v = $B.create()
  val () = put_prog(g0, args, n, "page_state_no_value")
  val () = put_c(g0, 32)
  val () = put_root(g0, args, n, "/tests/static/page_state_no_value --lock ")
  val () = put_root(g0, args, n, "/bats.lock ")
  val () = put_arg(g0, args, n, 4)
  val () = go_plain(args, n, 0, "page_state_no_value", "page_state_no_value", g0)

  (* a reject fixture's expect names the one constructor it is about (quire#984, quire#1212) *)
  var m0 : $B.builder_v = $B.create()
  val () = put_prog(m0, args, n, "among")
  val () = put_c(m0, 32)
  val () = put_root(m0, args, n, "/tests/static")
  val () = go_plain(args, n, 0, "among", "among", m0)
  val () = run_trees(args, n, 2, "among", "among")

  (* the HIGH rows of the proofs audit each have a verdict (quire#1208): over src/ and over the locked packages *)
  var u0 : $B.builder_v = $B.create()
  val () = put_prog(u0, args, n, "proofs_audit")
  val () = put_s(u0, " --fail-on high --verdicts ")
  val () = put_root(u0, args, n, "/tests/static/proofs_audit_verdicts.txt --fixtures ")
  val () = put_root(u0, args, n, "/tests/static/solver/reject ")
  val () = put_root(u0, args, n, "/src")
  val () = go_plain(args, n, 5, "proofs_audit src", "proofs_audit", u0)
  var u1 : $B.builder_v = $B.create()
  val () = put_prog(u1, args, n, "proofs_audit")
  val () = put_s(u1, " --fail-on high --lock ")
  val () = put_root(u1, args, n, "/bats.lock --repository ")
  val () = put_arg(u1, args, n, 4)
  val () = put_s(u1, " --verdicts ")
  val () = put_root(u1, args, n, "/tests/static/proofs_audit_verdicts.txt --fixtures ")
  val () = put_root(u1, args, n, "/tests/static/solver/reject")
  val () = go_plain(args, n, 5, "proofs_audit lock", "proofs_audit", u1)
in run_trees(args, n, 4, "proofs-audit", "proofs_audit") end

fn run_args {l:agz}{n:nat | n <= 4096} (args: !$A.arr(byte, l, 4096), n: int n): bool =
  if n >= 4096 then let
    val () = println! ("the arguments are longer than 4095 bytes")
  in false end
  else if arg_start(args, n, 0, 4) >= n then let
    val () = println! ("usage: static_run <the root of the checkout> <the work directory> <the directory of the lints programs> <the package repository>")
  in false end
  else let
    val () = run_steps(args, n)
  in !g_refused = 0 end

fn run_main {l:agz} (args: $A.arr(byte, l, 4096)): bool = let
  val ok = (case+ $E.args_read(args, 4096) of
    | ~$R.none() => let
        val () = println! ("usage: static_run <the root of the checkout> <the work directory> <the directory of the lints programs> <the package repository>")
      in false end
    | ~$R.some(n) => run_args(args, n)): bool
  val () = $A.free<byte>(args)
in ok end

implement main0 () = if run_main($A.alloc<byte>(4096)) then () else exit_void(1)
