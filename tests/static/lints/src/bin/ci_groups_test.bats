#target native

#include "share/atspre_staload.hats"

#use array as A
#use builder as B
#use env as E
#use result as R

staload "lint_text.sats"
staload "procs.sats"

(* The tests of the rule that says which groups a change can affect (quire#619, quire#919; keyword: affected; the program
   is ci_groups.bats, its command `select`, which takes the changes as arguments and reads no git and no groups):

    1. tests/static/affected/cases.txt, on the checkout's own specs and fixtures: docs only, a spec only, a books module,
       a fixture only, the app's source, each file of the CI, the pins, an unknown path, an empty diff
    2. tests/static/affected/graph/cases.txt, on the tree of tests/static/affected/graph: a spec reaches what it imports,
       however far, by `import`, `import()` and `require`; a commented import is none, whatever the comment; a string
       that holds a comment marker or a glob hides no import (#656); a module no spec reaches, an asset nobody names, a
       new module and a deletion select every spec
    3. every spec of e2e/ is selected by a change to itself, and every fixture of tests/static/accept and reject by a
       change to its snippet

   A case is a line `<name>\t<e2e>\t<static>\t<status>\t<path>...`, the selections as the command prints them (all,
   none, or the names sorted and joined by ", ").

   usage: ci_groups_test <the ci_groups program> <the root of the checkout>
   The last line is `<n> cases, <m> refused`, and the exit status is 1 when m > 0 or the arguments are wrong. *)

val g_cases = ref<int>(0)
val g_refused = ref<int>(0)

fn expect_span {l:agz}{m:pos}{n:nat | n <= m}{f:nat}{u:int | f <= u; u <= n}
  (a: !$A.arr(byte, l, m), n: int n, f: int f, u: int u, ok: bool): void = let
  val () = !g_cases := !g_cases + 1
in
  if ok then (print! ("ok   "); print_span(a, n, f, u); print_newline())
  else let
    val () = !g_refused := !g_refused + 1
  in print! ("FAIL "); print_span(a, n, f, u); print_newline() end
end

(* The first tab of a[p, e), or e *)
fun tab_at {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{p:nat | p <= e} .<e - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p, e: int e): [t:nat | p <= t; t <= e] int t =
  if p >= e then e
  else if byte_in(a, n, p) = 9 then p
  else tab_at(a, n, p + 1, e)

(* The byte after a tab at t, or e *)
fn after_tab {t:nat}{e:nat | t <= e} (t: int t, e: int e): [q:nat | t <= q; q <= e] int q =
  if t < e then t + 1 else e

(* The fields of a[p, e), split at tabs, each an argument *)
fun put_fields {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{p:nat | p <= e} .<e - p>.
  (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, m), n: int n, p: int p, e: int e): void = let
  val t = tab_at(a, n, p, e)
  val () = put_r(out, a, n, p, t)
  val () = put_c(out, 0)
in
  if t >= e then () else put_fields(out, a, n, t + 1, e)
end

(* `env <program> <root> select` and the changes c[p, e) *)
fn select_of {lp:agz}{mp:pos}{np:nat | np <= mp}{lr:agz}{mr:pos}{nr:nat | nr <= mr}
  {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{p:nat | p <= e}
  (program: !$A.arr(byte, lp, mp), pn: int np, root: !$A.arr(byte, lr, mr), rn: int nr,
   c: !$A.arr(byte, l, m), cn: int n, p: int p, e: int e, has: bool): ran = let
  var b : $B.builder_v = $B.create()
  val () = arg_s(b, "env")
  val () = arg_a(b, program, pn)
  val () = arg_a(b, root, rn)
  val () = arg_s(b, "select")
  val () = (if has then put_fields(b, c, cn, p, e) else ())
in out_of("env", b) end

(* The case of the line a[p, e) *)
fn one_case {lp:agz}{mp:pos}{np:nat | np <= mp}{lr:agz}{mr:pos}{nr:nat | nr <= mr}
  {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{p:nat | p <= e}
  (program: !$A.arr(byte, lp, mp), pn: int np, root: !$A.arr(byte, lr, mr), rn: int nr,
   a: !$A.arr(byte, l, m), n: int n, p: int p, e: int e): void = let
  val t1 = tab_at(a, n, p, e)
  val q1 = after_tab(t1, e)
  val t2 = tab_at(a, n, q1, e)
  val q2 = after_tab(t2, e)
  val t3 = tab_at(a, n, q2, e)
in
  if t2 >= e then expect_span(a, n, p, e, false)
  else let
    var w : $B.builder_v = $B.create()
    val () = put_s(w, "e2e ")
    val () = put_r(w, a, n, q1, t2)
    val () = put_s(w, "\nstatic ")
    val () = put_r(w, a, n, q2, t3)
    val () = put_c(w, 10)
    val @(wa, wn) = txt_of(w)
    val got = select_of(program, pn, root, rn, a, n, after_tab(t3, e), e, t3 < e)
    val ok = (case+ got of
      | ~ran_not_started(_) => false
      | ~ran_end(status, oa, on) => let
          val same = status = 0 && txt_same(oa, on, wa, wn)
          val () = (if same then () else (print! ("got: "); print_span(oa, on, 0, on); print! ("want: "); print_span(wa, wn, 0, wn)))
          val () = $A.free<byte>(oa)
        in same end): bool
    val () = $A.free<byte>(wa)
  in expect_span(a, n, p, t1, ok) end
end

fun cases_loop {lp:agz}{mp:pos}{np:nat | np <= mp}{lr:agz}{mr:pos}{nr:nat | nr <= mr}
  {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (program: !$A.arr(byte, lp, mp), pn: int np, root: !$A.arr(byte, lr, mr), rn: int nr,
   a: !$A.arr(byte, l, m), n: int n, p: int p): void =
  if p >= n then ()
  else let
    val e = line_end(a, n, p)
    val () = (if e > p then one_case(program, pn, root, rn, a, n, p, e) else ())
  in
    if e >= n then () else cases_loop(program, pn, root, rn, a, n, e + 1)
  end

(* The cases of the file <root>/<cases>, run with the root <root>/<tree> *)
fn cases_of {lp:agz}{mp:pos}{np:nat | np <= mp}{lr:agz}{mr:pos | mr <= 524288}{nr:nat | nr <= mr}{sn:nat}{tn:nat}
  (program: !$A.arr(byte, lp, mp), pn: int np, root: !$A.arr(byte, lr, mr), rn: int nr, tree: string tn, cases: string sn): void = let
  var tb : $B.builder_v = $B.create()
  val () = put_a(tb, root, rn)
  val () = put_s(tb, tree)
  val @(ta, tn) = txt_of(tb)
  var cb : $B.builder_v = $B.create()
  val () = put_a(cb, root, rn)
  val () = put_s(cb, cases)
  val @(ca, cn) = txt_of(cb)
in
  case+ read_file(ca, cn) of
  | ~small_ok(fa, fn1) => let
      val () = cases_loop(program, pn, ta, tn, fa, fn1, 0)
      val () = $A.free<byte>(fa)
      val () = $A.free<byte>(ca)
    in $A.free<byte>(ta) end
  | other => let
      val () = small_text_free(other)
      val () = expect_span(ca, cn, 0, cn, false)
      val () = $A.free<byte>(ca)
    in $A.free<byte>(ta) end
end

(* ---- every spec and every fixture is selected by a change to itself ---- *)

(* Whether s[p, p + k) is t[f, f + k) *)
fun same_at {l:agz}{m:pos}{n:nat | n <= m}{lt:agz}{mt:pos}{nt:nat | nt <= mt}{p:nat}{f:nat}{k:nat | p + k <= n; f + k <= nt} .<k>.
  (s: !$A.arr(byte, l, m), n: int n, p: int p, t: !$A.arr(byte, lt, mt), nt: int nt, f: int f, k: int k): bool =
  if k <= 0 then true
  else if byte_in(s, n, p) = byte_in(t, nt, f) then same_at(s, n, p + 1, t, nt, f + 1, k - 1)
  else false

(* Whether t[f, u) is among the names of s[0, n): after a space, before a comma or a newline *)
fun named_at {l:agz}{m:pos}{n:nat | n <= m}{lt:agz}{mt:pos}{nt:nat | nt <= mt}{f:nat}{u:int | f <= u; u <= nt}{p:pos | p <= n} .<n - p>.
  (s: !$A.arr(byte, l, m), n: int n, t: !$A.arr(byte, lt, mt), nt: int nt, f: int f, u: int u, p: int p): bool =
  if p + (u - f) >= n then false
  else let
    val here = (if byte_in(s, n, p - 1) <> 32 then false
                else let val c = byte_in(s, n, p + (u - f)) in
                  if c = 44 || c = 10 then same_at(s, n, p, t, nt, f, u - f) else false end): bool
  in
    if here then true else named_at(s, n, t, nt, f, u, p + 1)
  end

(* `select M <dir>/<name><tail>` names <head><name> in its output; one case *)
fn selects_itself {lp:agz}{mp:pos}{np:nat | np <= mp}{lr:agz}{mr:pos}{nr:nat | nr <= mr}
  {l:agz}{m:pos}{n:nat | n <= m}{f:nat}{u:int | f <= u; u <= n}{dn,tn,hn:nat}
  (program: !$A.arr(byte, lp, mp), pn: int np, root: !$A.arr(byte, lr, mr), rn: int nr,
   a: !$A.arr(byte, l, m), n: int n, f: int f, u: int u, dir: string dn, tail: string tn, head: string hn): void = let
  var nb : $B.builder_v = $B.create()
  val () = put_s(nb, head)
  val () = put_r(nb, a, n, f, u)
  val @(na, nn) = txt_of(nb)
  var cmd : $B.builder_v = $B.create()
  val () = arg_s(cmd, "env")
  val () = arg_a(cmd, program, pn)
  val () = arg_a(cmd, root, rn)
  val () = arg_s(cmd, "select")
  val () = arg_s(cmd, "M")
  val () = put_s(cmd, dir)
  val () = put_r(cmd, a, n, f, u)
  val () = arg_s(cmd, tail)
  val ok = (case+ out_of("env", cmd) of
    | ~ran_not_started(_) => false
    | ~ran_end(status, oa, on) => let
        val r = (if status <> 0 then false else if on < 2 then false else if 1 > on then false else named_at(oa, on, na, nn, 0, nn, 1)): bool
        val () = $A.free<byte>(oa)
      in r end): bool
  val () = expect_span(na, nn, 0, nn, ok)
in $A.free<byte>(na) end

(* The names of the listing s[p, n) that end in <suffix> (any name with an empty one) *)
fun listed_loop {lp:agz}{mp:pos}{np:nat | np <= mp}{lr:agz}{mr:pos}{nr:nat | nr <= mr}
  {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}{dn,tn,hn,sn:nat} .<n - p>.
  (program: !$A.arr(byte, lp, mp), pn: int np, root: !$A.arr(byte, lr, mr), rn: int nr,
   a: !$A.arr(byte, l, m), n: int n, p: int p, dir: string dn, tail: string tn, head: string hn, suffix: string sn): void =
  if p >= n then ()
  else let
    val e = line_end(a, n, p)
    val k = s_len(suffix)
    val fits = (if e - p <= k then false else if k = 0 then true else span_is(a, n, e - k, e, suffix)): bool
    val () = (if fits then selects_itself(program, pn, root, rn, a, n, p, e, dir, tail, head) else ())
  in
    if e >= n then () else listed_loop(program, pn, root, rn, a, n, e + 1, dir, tail, head, suffix)
  end

(* Every name of <root>/<dir> ending in <suffix>: a change to <dir><name><tail> names <head><name> *)
fn each_listed {lp:agz}{mp:pos}{np:nat | np <= mp}{lr:agz}{mr:pos}{nr:nat | nr <= mr}{dn,tn,hn,sn:nat}
  (program: !$A.arr(byte, lp, mp), pn: int np, root: !$A.arr(byte, lr, mr), rn: int nr,
   dir: string dn, tail: string tn, head: string hn, suffix: string sn): void = let
  var b : $B.builder_v = $B.create()
  val () = arg_s(b, "ls")
  val () = arg_s(b, "-1")
  val () = put_a(b, root, rn)
  val () = put_c(b, 47)
  val () = arg_s(b, dir)
in
  case+ out_of("ls", b) of
  | ~ran_not_started(_) => (!g_cases := !g_cases + 1; !g_refused := !g_refused + 1; println! ("FAIL ls ", dir))
  | ~ran_end(status, oa, on) => let
      val () = (if status <> 0 then (!g_cases := !g_cases + 1; !g_refused := !g_refused + 1; println! ("FAIL ls ", dir))
                else if on > 0 then listed_loop(program, pn, root, rn, oa, on, 0, dir, tail, head, suffix) else ())
    in $A.free<byte>(oa) end
end

fn run_args {l:agz}{n:nat | n <= 4096} (args: !$A.arr(byte, l, 4096), n: int n): bool = let
  val s1 = arg_start(args, n, 0, 1)
  val s2 = arg_start(args, n, arg_end(args, n, s1), 1)
in
  if s2 >= n then let
    val () = println! ("usage: ci_groups_test <the ci_groups program> <the root of the checkout>")
  in false end
  else let
    val e1 = arg_end(args, n, s1)
    val e2 = arg_end(args, n, s2)
    val @(program, pn) = arg_copy(args, n, s1, e1)
    val @(root, rn) = arg_copy(args, n, s2, e2)
    val () = cases_of(program, pn, root, rn, "", "/tests/static/affected/cases.txt")
    val () = cases_of(program, pn, root, rn, "/tests/static/affected/graph", "/tests/static/affected/graph/cases.txt")
    val () = each_listed(program, pn, root, rn, "e2e/", "", "", ".spec.js")
    val () = each_listed(program, pn, root, rn, "tests/static/accept/", "/snippet.bats", "accept/", "")
    val () = each_listed(program, pn, root, rn, "tests/static/reject/", "/snippet.bats", "reject/", "")
    val () = $A.free<byte>(root)
    val () = $A.free<byte>(program)
    val () = println! (!g_cases, " cases, ", !g_refused, " refused")
  in !g_refused = 0 end
end

fn run_main {l:agz} (args: $A.arr(byte, l, 4096)): bool = let
  val ok = (case+ $E.args_read(args, 4096) of
    | ~$R.none() => let
        val () = println! ("usage: ci_groups_test <the ci_groups program> <the root of the checkout>")
      in false end
    | ~$R.some(n) => run_args(args, n)): bool
  val () = $A.free<byte>(args)
in ok end

implement main0 () = if run_main($A.alloc<byte>(4096)) then () else exit_void(1)
