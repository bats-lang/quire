#target native

#use arith as AR
#use css as CSS

(* solver-fixtures: writes, or checks (--check), the solver fixtures of tests/static/solver from the text of the
   modules and the locked packages (quire#1210; the generators were Python until then).

   usage: solver_fixtures GENERATOR [--check] [--root DIR] [--modules DIR] [--lock FILE]
   GENERATOR is shade, blend, contrast, harmony, luminance, lemmas, vacuity or guards. DIR of --root is quire's
   checkout (default .), of --modules the bats_modules of this tool (default bats_modules). *)

#include "share/atspre_staload.hats"

staload "text.sats"
staload "io.sats"
staload "emit.sats"
staload "shade.sats"
staload "blend.sats"
staload "contrast.sats"
staload "harmony.sats"
staload "luminance.sats"
staload "lemmas.sats"
staload "vacuity.sats"
staload "guards.sats"

fun flag_go {f:nat} .<f>. (fuel: int f, args: Int, name: Int): Int =
  if fuel <= 0 then 0 - 1
  else if args < 0 then 0 - 1
  else if s_eq(l_head(args), name) then args
  else flag_go(fuel - 1, l_tail(args), name)

(* The argument after the flag, or the default *)
fn value_of (args: Int, flag: Int, default: Int): Int = let
  val at_flag = flag_go(64, args, flag)
in
  if at_flag < 0 then default
  else if l_tail(at_flag) < 0 then let val () = fatal("a flag has no value") in default end
  else l_head(l_tail(at_flag))
end

(* The line of a package in a lock text: from its name to the end of the line, or -1 *)
fn lock_line (text: Int, pkg: Int): Int = let
  val whole = s_cat2(s_lit("\n"), text)
  val at = s_find(whole, s_cat3(s_lit("\n"), pkg, s_lit(" ")), 0)
in
  if at < 0 then 0 - 1
  else let
    val stop = s_find_lit(whole, "\n", at + 1)
  in s_sub(whole, at + 1, (if stop < 0 then s_len(whole) else stop)) end
end

(* The packages this tool reads are the ones quire locks: the same line in both locks, or the fixtures are of other text *)
fn lock_matches (quire: Int, tool: Int, pkg: Int): void = let
  val quire_line = lock_line(quire, pkg)
  val tool_line = lock_line(tool, pkg)
in
  if quire_line < 0 || tool_line < 0 || ~(s_eq(quire_line, tool_line)) then
    fatal("the lock of this tool and the lock of quire differ for a package whose text the fixtures are written from: relock tools/solver-fixtures")
  else ()
end

fn lock_check (root: Int, lock: Int): void = let
  val quire = io_read(s_cat2(root, s_lit("/bats.lock")))
  val tool = io_read(lock)
in
  if quire < 0 || tool < 0 then fatal("cannot read a bats.lock")
  else let
    val () = lock_matches(quire, tool, s_lit("array"))
    val () = lock_matches(quire, tool, s_lit("arith"))
  in lock_matches(quire, tool, s_lit("css")) end
end

fn run (name: Int): void =
  if s_eq_lit(name, "shade") then gen_shade()
  else if s_eq_lit(name, "blend") then gen_blend()
  else if s_eq_lit(name, "contrast") then gen_contrast()
  else if s_eq_lit(name, "harmony") then gen_harmony()
  else if s_eq_lit(name, "luminance") then gen_luminance()
  else if s_eq_lit(name, "lemmas") then gen_lemmas()
  else if s_eq_lit(name, "vacuity") then gen_vacuity()
  else if s_eq_lit(name, "guards") then gen_guards()
  else fatal("no such generator")

fn summary (name: Int, check: bool): void = let
  val text = s_cat6(name, s_lit(": "), s_int(emit_files()), s_lit(if check then " fixtures checked, " else " fixtures written, "),
    s_int(emit_bad()), s_lit(" differ\n"))
in s_print(text) end

implement main0 () = let
  val args = io_args()
in
  if args < 0 then fatal("usage: solver_fixtures GENERATOR [--check] [--root DIR] [--modules DIR] [--lock FILE]")
  else let
    val name = l_head(args)
    val check = (flag_go(64, args, s_lit("--check")) >= 0): bool
    val root = value_of(args, s_lit("--root"), s_lit("."))
    val modules = value_of(args, s_lit("--modules"), s_lit("bats_modules"))
    val lock = value_of(args, s_lit("--lock"), s_lit("bats.lock"))
    val () = lock_check(root, lock)
    val () = emit_init(check, root, modules)
    val () = (if failed() then () else run(name))
    val () = (if failed() then () else summary(name, check))
  in
    if failed() || emit_bad() > 0 then exit(1) else ()
  end
end
