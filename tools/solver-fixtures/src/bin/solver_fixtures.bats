#target native

#use arith as AR
#use css as CSS

(* solver-fixtures: writes, or checks (--check), the solver fixtures of tests/static/solver from the text of the
   modules and the locked packages (quire#1210; the generators were Python until then).

   usage: solver_fixtures GENERATOR [--check] [--root DIR] [--modules DIR] [--lock FILE]
   GENERATOR is shade, blend, contrast, harmony, luminance, lemmas, vacuity or guards. DIR of --root is quire's
   checkout (default .), of --modules the bats_modules of this tool (default bats_modules). *)

#include "share/atspre_staload.hats"

#use result as R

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

(* Whether the flag is among the arguments *)
fun flag_present {fuel:nat} .<fuel>. (fuel: int fuel, arguments: ints, flag: Int): bool =
  if fuel <= 0 then let val () = list_vt_free<Int>(arguments) in false end
  else
    (case+ arguments of
    | ~list_vt_nil() => false
    | ~list_vt_cons(argument, rest) =>
      if text_eq(argument, flag) then let val () = list_vt_free<Int>(rest) in true end
      else flag_present(fuel - 1, rest, flag))

(* The argument after the flag, or the default *)
fun value_go {fuel:nat} .<fuel>. (fuel: int fuel, arguments: ints, flag: Int, default: Int): Int =
  if fuel <= 0 then let val () = list_vt_free<Int>(arguments) in default end
  else
    (case+ arguments of
    | ~list_vt_nil() => default
    | ~list_vt_cons(argument, rest) =>
      if text_eq(argument, flag) then
        (case+ rest of
        | ~list_vt_nil() => let val () = fatal("a flag has no value") in default end
        | ~list_vt_cons(value, extra) => let val () = list_vt_free<Int>(extra) in value end)
      else value_go(fuel - 1, rest, flag, default))

(* The line of a package in a lock text: from its name to the end of the line *)
fn lock_line (text: Int, package: Int): $R.option(Int) = let
  val whole = text_concat2(text_literal("\n"), text)
in
  (case+ text_find(whole, text_concat3(text_literal("\n"), package, text_literal(" ")), 0) of
  | ~$R.none() => $R.none()
  | ~$R.some(found) =>
    (case+ text_find_literal(whole, "\n", found + 1) of
    | ~$R.none() => $R.some(text_sub(whole, found + 1, text_length(whole)))
    | ~$R.some(stop) => $R.some(text_sub(whole, found + 1, stop))))
end

fn lock_differs (): void =
  fatal("the lock of this tool and the lock of quire differ for a package whose text the fixtures are written from: relock tools/solver-fixtures")

(* The packages this tool reads are the ones quire locks: the same line in both locks, or the fixtures are of other text *)
fn lock_matches (quire: Int, tool: Int, package: Int): void =
  (case+ lock_line(quire, package) of
  | ~$R.none() => lock_differs()
  | ~$R.some(quire_line) =>
    (case+ lock_line(tool, package) of
    | ~$R.none() => lock_differs()
    | ~$R.some(tool_line) => if text_eq(quire_line, tool_line) then () else lock_differs()))

fn lock_check (root: Int, lock: Int): void =
  (case+ io_read(text_concat2(root, text_literal("/bats.lock"))) of
  | ~$R.err(why) => io_say(text_literal("cannot read the lock of quire"), text_concat2(root, text_literal("/bats.lock")), why)
  | ~$R.ok(quire) =>
    (case+ io_read(lock) of
    | ~$R.err(why) => io_say(text_literal("cannot read the lock of this tool"), lock, why)
    | ~$R.ok(tool) => let
        val () = lock_matches(quire, tool, text_literal("array"))
        val () = lock_matches(quire, tool, text_literal("arith"))
      in lock_matches(quire, tool, text_literal("css")) end))

fn run (name: Int): void =
  if text_eq_literal(name, "shade") then generate_shade()
  else if text_eq_literal(name, "blend") then generate_blend()
  else if text_eq_literal(name, "contrast") then generate_contrast()
  else if text_eq_literal(name, "harmony") then generate_harmony()
  else if text_eq_literal(name, "luminance") then generate_luminance()
  else if text_eq_literal(name, "lemmas") then generate_lemmas()
  else if text_eq_literal(name, "vacuity") then generate_vacuity()
  else if text_eq_literal(name, "guards") then generate_guards()
  else fatal("no such generator")

fn summary (name: Int, check: bool): void = let
  val text = text_concat6(name, text_literal(": "), text_of_int(emit_files()), text_literal(if check then " fixtures checked, " else " fixtures written, "),
    text_of_int(emit_bad()), text_literal(" differ\n"))
in text_print(text) end

fn generate (name: Int, rest: ints): void = let
  val check = flag_present(64, list_vt_copy<Int>(rest), text_literal("--check"))
  val root = value_go(64, list_vt_copy<Int>(rest), text_literal("--root"), text_literal("."))
  val modules = value_go(64, list_vt_copy<Int>(rest), text_literal("--modules"), text_literal("bats_modules"))
  val lock = value_go(64, rest, text_literal("--lock"), text_literal("bats.lock"))
  val () = lock_check(root, lock)
  val () = emit_init(check, root, modules)
  val () = (if failed() then () else run(name))
  val () = (if failed() then () else summary(name, check))
in
  if failed() || emit_bad() > 0 then exit(1) else ()
end

implement main0 () =
  (case+ io_arguments() of
  | ~list_vt_nil() => fatal("usage: solver_fixtures GENERATOR [--check] [--root DIR] [--modules DIR] [--lock FILE]")
  | ~list_vt_cons(name, rest) => generate(name, rest))
