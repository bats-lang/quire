(* emit: a generator's fixtures are written, or checked against the committed ones (keyword: solver fixtures).

   The fixtures are tests/static/solver/accept and reject under the root. With checking, nothing is written: a
   fixture that is missing or differs is a FAIL line and counted, and a fixture the generator no longer makes
   (a file of its lead that was not emitted) is one too. The names emitted are kept in the registry of
   text.bats, so the pool can be released between fixtures. *)

#include "share/atspre_staload.hats"

#use result as R

staload "text.sats"
staload "io.sats"

(* The directory of a fixture: the ones that must be accepted, the ones that must be rejected *)
#pub datatype fixture_dir = Accept | Reject

val g_check = ref<bool>(false)
val g_root = ref<Int>(0)
val g_modules = ref<Int>(0)
val g_bad = ref<Int>(0)
val g_files = ref<Int>(0)

#pub fn emit_init (check: bool, root: Int, modules: Int): void

implement emit_init (check, root, modules) = let
  val () = (!g_modules := modules)
  val () = (!g_check := check)
  val () = (!g_root := root)
  val () = (!g_bad := 0)
  val () = (!g_files := 0)
in registry_clear() end

#pub fn modules_directory (): Int

implement modules_directory () = !g_modules

#pub fn emit_root (): Int

implement emit_root () = !g_root

#pub fn emit_checking (): bool

implement emit_checking () = !g_check

#pub fn emit_bad (): Int

implement emit_bad () = !g_bad

#pub fn emit_files (): Int

implement emit_files () = !g_files

fn directory_text (directory: fixture_dir): Int =
  (case+ directory of
  | Accept() => text_literal("accept")
  | Reject() => text_literal("reject"))

(* tests/static/solver/<directory>/<name>.dats, which the FAIL lines name *)
fn relative (directory: fixture_dir, name: Int): Int =
  text_concat5(text_literal("tests/static/solver/"), directory_text(directory), text_literal("/"), name, text_literal(".dats"))

fn fail_line (what: Int): void = let
  val () = print!("FAIL ")
  val () = text_print(what)
  val () = println! ()
in !g_bad := !g_bad + 1 end

(* The fixture's directory / name (no extension) with the text: written, or checked.
   `source` says what the fixture is made from, for the FAIL line (the modules, the constants, ...) *)
#pub fn emit (directory: fixture_dir, name: Int, text: Int, source: Int): void

implement emit (directory, name, text, source) = let
  val relative_path = relative(directory, name)
  val () = registry_add(relative_path)
  val () = (!g_files := !g_files + 1)
  val path = text_concat3(!g_root, text_literal("/"), relative_path)
in
  if !g_check then
    (case+ io_read(path) of
    | ~$R.err(why) =>
      if io_is_missing(why) then fail_line(text_concat3(relative_path, text_literal(" is missing, it is made from "), source))
      else fail_line(text_concat4(relative_path, text_literal(" cannot be read: "), io_reason(why), text_literal("")))
    | ~$R.ok(have) =>
      if text_eq(have, text) then ()
      else fail_line(text_concat4(relative_path, text_literal(" differs from what the generator writes from "), source, text_literal(": write the fixtures again (without --check)"))))
  else
    (case+ io_write(path, text) of
    | ~$R.ok(_) => ()
    | ~$R.err(why) => io_say(text_literal("a fixture cannot be written"), relative_path, why))
end

fn ends_dats (name: Int): bool = let
  val len = text_length(name)
in len >= 5 && text_eq_literal(text_sub(name, len - 5, len), ".dats") end

fun left_go {fuel:nat} .<fuel>. (fuel: int fuel, directory: fixture_dir, names: ints, lead: Int, skip: Int, message: Int): void =
  if fuel <= 0 then list_vt_free<Int>(names)
  else
    (case+ names of
    | ~list_vt_nil() => ()
    | ~list_vt_cons(name, more) => let
        val key = text_concat4(text_literal("tests/static/solver/"), directory_text(directory), text_literal("/"), name)
        val () =
          (if text_starts(name, 0, lead) && ends_dats(name) && ~(text_length(skip) > 0 && text_starts(name, 0, skip)) && ~registry_has(key)
           then fail_line(text_concat3(key, text_literal(" "), message)) else ())
      in left_go(fuel - 1, directory, more, lead, skip, message) end)

fn leftovers_in (directory: fixture_dir, lead: Int, skip: Int, message: Int): void =
  let
    val path = text_concat3(!g_root, text_literal("/tests/static/solver/"), directory_text(directory))
  in
    (case+ io_list(path) of
    | ~$R.err(why) => io_say(text_literal("a fixture directory cannot be listed"), path, why)
    | ~$R.ok(names) => left_go(262144, directory, names, lead, skip, message))
  end

(* With checking: the files of the lead (not those that start with skip, when it is not empty) in
   reject and accept that were not emitted *)
#pub fn emit_leftovers (lead: Int, skip: Int, message: Int): void

implement emit_leftovers (lead, skip, message) =
  if ~(!g_check) then ()
  else let
    val () = leftovers_in(Reject(), lead, skip, message)
  in leftovers_in(Accept(), lead, skip, message) end
