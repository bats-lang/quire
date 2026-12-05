#target native

#include "share/atspre_staload.hats"

#use array as A
#use env as E
#use result as R

staload "source_text.sats"
staload "store.sats"
staload "scan.sats"
staload "audit.sats"
staload "verdicts.sats"
staload "files.sats"
staload "targets.sats"

(* tests/static/proofs-audit: the proofs audit of quire (quire#1208, keyword: proofs audit; it replaces
   the python audit this replaced (quire#1208), and its tests are the trees of cases/, run by tests/static/run.sh). It lists the arithmetic in proofs that can make
   the 32-bit solver's context contradictory (quire#594), and checks that each HIGH row has a verdict in
   tests/static/proofs_audit_verdicts.txt whose fixtures are there.

   Differences from the python it replaced: a bats program sets no exit status, so a pass ends with the line
   `N verdicts used, M rows without one, B bad verdicts` and a failure with `FAILED: N failing`, which run.sh reads;
   --verdicts and --fixtures are required (a binary has no script directory to find them in); --summary, --keys and
   --work are gone (nobody called them; archive members are inflated in memory); an unknown option is an error.

   usage: proofs-audit [--fail-on high|medium|low] --verdicts FILE --fixtures DIR [--lock bats.lock --repository DIR] <dir-or-file-or-archive>...

   Bounds: the arguments are at most 1048575 bytes, a source (and the verdicts file, and a lock, and an archive) at most
   1048576 bytes, 512 sources, 256 verdicts, 128 rows without a verdict, 128 bad verdicts, 64 scopes; a run that
   exceeds one says so (`# cannot audit` or a count in the last line) and fails, it never keeps a cut table. The
   last line of a passing run is the summary `N verdicts used, M rows without one, B bad verdicts`; a failing run
   ends with a line that starts `FAILED`. *)

val g_fail_on = ref<Int>(0)
val g_verdicts_at = ref<Int>(0)
val g_verdicts_len = ref<Int>(0)
val g_fixtures_at = ref<Int>(0)
val g_fixtures_len = ref<Int>(0)
val g_lock_at = ref<Int>(0)
val g_lock_len = ref<Int>(0)
val g_repo_at = ref<Int>(0)
val g_repo_len = ref<Int>(0)
val g_has_verdicts = ref<bool>(false)
val g_has_fixtures = ref<bool>(false)
val g_has_lock = ref<bool>(false)
val g_has_repo = ref<bool>(false)

fn usage (): void = let
  val () = println! ("usage: proofs-audit [--fail-on high|medium|low] --verdicts FILE --fixtures DIR [--lock bats.lock --repository DIR] <dir-or-file-or-archive>...")
in note_trouble() end

fn arg_is {l:agz}{n:nat | n <= 1048576}{sl:nat} (args: !$A.arr(byte, l, 1048576), n: int n, p: Int, e: Int, s: string sl): bool =
  if e - p != g1u2i(string1_length(s)) then false else text_at(args, n, p, s)

(* The option the argument p..e names: 1 --fail-on, 2 --lock, 3 --repository, 4 --verdicts, 5 --fixtures, 6 an option that is not known, 0 none *)
fn option_of {l:agz}{n:nat | n <= 1048576} (args: !$A.arr(byte, l, 1048576), n: int n, p: Int, e: Int): Int =
  if arg_is(args, n, p, e, "--fail-on") then 1
  else if arg_is(args, n, p, e, "--lock") then 2
  else if arg_is(args, n, p, e, "--repository") then 3
  else if arg_is(args, n, p, e, "--verdicts") then 4
  else if arg_is(args, n, p, e, "--fixtures") then 5
  else if e - p >= 2 && text_at(args, n, p, "--") then 6
  else 0

(* The value of an option, kept in the pool *)
fn take_value {l,lp,lt:agz}{n:nat | n <= 1048576}
  (args: !$A.arr(byte, l, 1048576), n: int n, pool: !$A.arr(byte, lp, 1048576), tab: !$A.arr(Int, lt, 16384), option: Int, p: Int, e: Int): void =
  if option = 1 then
    (if arg_is(args, n, p, e, "high") || arg_is(args, n, p, e, "HIGH") then !g_fail_on := 3
     else if arg_is(args, n, p, e, "medium") || arg_is(args, n, p, e, "MEDIUM") then !g_fail_on := 2
     else if arg_is(args, n, p, e, "low") || arg_is(args, n, p, e, "LOW") then !g_fail_on := 1
     else let
       val () = print! ("--fail-on takes high, medium or low: ")
       val () = print_span(args, n, p, e)
       val () = println! ()
     in note_trouble() end)
  else let
    val at = pool_bytes(pool, args, n, p, e - p)
  in
    if at < 0 then note_trouble()
    else if option = 2 then (!g_lock_at := at; !g_lock_len := e - p; !g_has_lock := true)
    else if option = 3 then (!g_repo_at := at; !g_repo_len := e - p; !g_has_repo := true)
    else if option = 4 then (!g_verdicts_at := at; !g_verdicts_len := e - p; !g_has_verdicts := true)
    else (!g_fixtures_at := at; !g_fixtures_len := e - p; !g_has_fixtures := true)
  end

fun args_loop {l,lp,lt,lc,la:agz}{n:nat | n <= 1048576}{p:nat | p <= n} .<n - p>.
  (args: !$A.arr(byte, l, 1048576), n: int n, p: int p, expect: Int,
   pool: !$A.arr(byte, lp, 1048576), tab: !$A.arr(Int, lt, 16384), chunk: !$A.arr(byte, lc, 65536), arc: !$A.arr(byte, la, 1048576)): void =
  if p >= n then (if expect != 0 then usage() else ())
  else let
    val e = find_byte(args, n, p, n, 0)
    val stop = (if e < 0 then n else e): Int
    val option = (if expect != 0 then 0 else option_of(args, n, p, stop)): Int
    val next_expect = (if expect != 0 then 0 else if option >= 1 && option <= 5 then option else 0): Int
    val () = (if expect != 0 then take_value(args, n, pool, tab, expect, p, stop)
              else if option = 6 then let
                val () = print! ("unknown option: ")
                val () = print_span(args, n, p, stop)
                val () = println! ()
              in note_trouble() end
              else if option = 0 then let
                val at = pool_bytes(pool, args, n, p, stop - p)
              in (if at < 0 then note_trouble() else add_target(pool, tab, chunk, arc, at, stop - p)) end
              else ())
  in
    if e < 0 then (if next_expect != 0 then usage() else ())
    else if e + 1 > n then ()
    else args_loop(args, n, e + 1, next_expect, pool, tab, chunk, arc)
  end

(* The verdicts file read into the pool's first region *)
fun copy_verdicts_loop {l,lt:agz}{n:nat | n <= 258048}{i:nat | i <= n} .<n - i>.
  (pool: !$A.arr(byte, l, 1048576), text: !$A.arr(byte, lt, 1048576), n: int n, i: int i): void =
  if i >= n then ()
  else let
    val () = $A.set<byte>(pool, i, $A.get<byte>(text, i))
  in copy_verdicts_loop(pool, text, n, i + 1) end

fn load_verdicts {l,lt,lc,lx:agz} (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), chunk: !$A.arr(byte, lc, 65536), text: !$A.arr(byte, lx, 1048576)): void = let
  val n = read_range(pool, !g_verdicts_at, !g_verdicts_len, chunk, text)
in
  if n < 0 then let
    val () = print! ("# cannot read the verdicts file ")
    val () = print_span(pool, 1048576, !g_verdicts_at, !g_verdicts_at + !g_verdicts_len)
    val () = println! ()
  in note_trouble() end
  else if n > 258048 then let
    val () = println! ("# the verdicts file is larger than 258048 bytes")
  in note_trouble() end
  else let
    val () = copy_verdicts_loop(pool, text, n, 0)
    val () = set_reject_dir(!g_fixtures_at, !g_fixtures_len)
  in read_verdicts(pool, tab, n) end
end

(* The sources, severity by severity, in the order of their labels *)
fun sources_loop {l,lt,lc,la,lx,lk,lf:agz}{i:nat | i <= 512} .<512 - i>.
  (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), chunk: !$A.arr(byte, lc, 65536), arc: !$A.arr(byte, la, 1048576),
   text: !$A.arr(byte, lx, 1048576), clean: !$A.arr(byte, lk, 1048576), fnd: !$A.arr(Int, lf, 3072), pass: Int, i: int i): void =
  if i >= 512 then ()
  else if i >= source_count() then ()
  else let
    val idx = source_at(tab, i)
    val () = set_context(tab, idx)
    val n = load_source(pool, tab, idx, chunk, arc, text)
    val () = (if n < 0 then
                (if pass = 3 then let
                   val () = print! ("# cannot audit ")
                   val () = print_span(pool, 1048576, label_at(tab, idx), label_at(tab, idx) + label_len(tab, idx))
                   val () = println! (": it cannot be read")
                 in note_trouble() end
                 else ())
              else if n > 1048576 then ()
              else audit_text(pool, tab, text, n, clean, fnd))
  in sources_loop(pool, tab, chunk, arc, text, clean, fnd, pass, i + 1) end

fn parse_all {la,lp,lt,lc,lr:agz}{n:nat | n <= 1048576}
  (args: !$A.arr(byte, la, 1048576), n: int n, pool: !$A.arr(byte, lp, 1048576), tab: !$A.arr(Int, lt, 16384),
   chunk: !$A.arr(byte, lc, 65536), arc: !$A.arr(byte, lr, 1048576)): void = let
  val e0 = find_byte(args, n, 0, n, 0)
in
  if e0 < 0 then ()
  else if e0 + 1 > n then ()
  else args_loop(args, n, e0 + 1, 0, pool, tab, chunk, arc)
end

fn read_verdict_file {lp,lt,lc,lx:agz} (pool: !$A.arr(byte, lp, 1048576), tab: !$A.arr(Int, lt, 16384),
  chunk: !$A.arr(byte, lc, 65536), text: !$A.arr(byte, lx, 1048576)): void =
  if !g_has_verdicts && !g_has_fixtures then load_verdicts(pool, tab, chunk, text) else usage()

fn read_lock {lp,lt,lc,lr,lx:agz} (pool: !$A.arr(byte, lp, 1048576), tab: !$A.arr(Int, lt, 16384), chunk: !$A.arr(byte, lc, 65536),
  arc: !$A.arr(byte, lr, 1048576), text: !$A.arr(byte, lx, 1048576)): void =
  if ~(!g_has_lock) then ()
  else if !g_has_repo then add_lock(pool, tab, chunk, arc, text, !g_lock_at, !g_lock_len, !g_repo_at, !g_repo_len)
  else usage()

fn run {la:agz}{n:nat | n <= 1048576} (args: !$A.arr(byte, la, 1048576), n: int n): void = let
  val pool = pool_new()
  val tab = tab_new()
  val chunk = $A.alloc<byte>(65536)
  val arc = $A.alloc<byte>(1048576)
  val text = $A.alloc<byte>(1048576)
  val clean = $A.alloc<byte>(1048576)
  val fnd = $A.alloc<Int>(3072)
  val () = init_kinds(pool, tab)
  val () = quire_scope(pool)
  val () = parse_all(args, n, pool, tab, chunk, arc)
  val () = read_verdict_file(pool, tab, chunk, text)
  val () = read_lock(pool, tab, chunk, arc, text)
  val () = order_sources(pool, tab)
  val () = sources_loop(pool, tab, chunk, arc, text, clean, fnd, 3, 0)
  val () = set_pass(2)
  val () = sources_loop(pool, tab, chunk, arc, text, clean, fnd, 2, 0)
  val () = set_pass(1)
  val () = sources_loop(pool, tab, chunk, arc, text, clean, fnd, 1, 0)
  val () = report(pool, tab, !g_verdicts_at, !g_verdicts_len, !g_fail_on)
  val () = $A.free<byte>(chunk)
  val () = $A.free<byte>(arc)
  val () = $A.free<byte>(text)
  val () = $A.free<byte>(clean)
  val () = $A.free<Int>(fnd)
  val () = $A.free<byte>(pool)
  val () = $A.free<Int>(tab)
in () end

fn run_checked {la:agz}{n:nat | n <= 1048576} (args: !$A.arr(byte, la, 1048576), n: int n): void =
  if n >= 1048576 then (println! ("the arguments are longer than 1048575 bytes"); println! ("FAILED: 1 failing"))
  else run(args, n)

implement main0 () = let
  val args = $A.alloc<byte>(1048576)
in
  case+ $E.args_read(args, 1048576) of
  | ~$R.none() => let
      val () = println! ("the arguments cannot be read")
      val () = $A.free<byte>(args)
    in println! ("FAILED: 1 failing") end
  | ~$R.some(n) => let
      val () = run_checked(args, n)
    in $A.free<byte>(args) end
end
