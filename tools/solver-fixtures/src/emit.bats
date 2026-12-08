(* emit: a generator's fixtures are written, or checked against the committed ones (keyword: solver fixtures).

   The fixtures are tests/static/solver/accept and reject under the root. With checking, nothing is written: a
   fixture that is missing or differs is a FAIL line and counted, and a fixture the generator no longer makes
   (a file of its lead that was not emitted) is one too. The names emitted are kept in the registry of
   text.bats, so the pool can be released between fixtures. *)

#include "share/atspre_staload.hats"

staload "text.sats"
staload "io.sats"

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
in reg_clear() end

#pub fn modules_dir (): Int

implement modules_dir () = !g_modules

#pub fn emit_root (): Int

implement emit_root () = !g_root

#pub fn emit_checking (): bool

implement emit_checking () = !g_check

#pub fn emit_bad (): Int

implement emit_bad () = !g_bad

#pub fn emit_files (): Int

implement emit_files () = !g_files

fn kind_dir (kind: Int): Int = if kind = 0 then s_lit("accept") else s_lit("reject")

(* tests/static/solver/<kind>/<name>.dats, which the FAIL lines name *)
fn relative (kind: Int, name: Int): Int =
  s_cat5(s_lit("tests/static/solver/"), kind_dir(kind), s_lit("/"), name, s_lit(".dats"))

fn fail_line (what: Int): void = let
  val () = print!("FAIL ")
  val () = s_print(what)
  val () = println! ()
in !g_bad := !g_bad + 1 end

(* The fixture kind (0 accept, 1 reject) / name (no extension) with the text: written, or checked.
   `source` says what the fixture is made from, for the FAIL line (the modules, the constants, ...) *)
#pub fn emit (kind: Int, name: Int, text: Int, source: Int): void

implement emit (kind, name, text, source) = let
  val rel = relative(kind, name)
  val () = reg_add(rel)
  val () = (!g_files := !g_files + 1)
  val path = s_cat3(!g_root, s_lit("/"), rel)
in
  if !g_check then let
    val have = io_read(path)
  in
    if have < 0 then fail_line(s_cat3(rel, s_lit(" is missing, it is made from "), source))
    else if s_eq(have, text) then ()
    else fail_line(s_cat4(rel, s_lit(" differs from what the generator writes from "), source, s_lit(": write the fixtures again (without --check)")))
  end
  else if io_write(path, text) then ()
  else fatal("a fixture could not be written")
end

fn ends_dats (name: Int): bool = let
  val len = s_len(name)
in len >= 5 && s_eq_lit(s_sub(name, len - 5, len), ".dats") end

fun left_go {f:nat} .<f>. (fuel: int f, kind: Int, names: Int, lead: Int, skip: Int, message: Int): void =
  if fuel <= 0 then ()
  else if names < 0 then ()
  else let
    val name = l_head(names)
    val key = s_cat4(s_lit("tests/static/solver/"), kind_dir(kind), s_lit("/"), name)
    val () =
      (if s_starts(name, 0, lead) && ends_dats(name) && ~(s_len(skip) > 0 && s_starts(name, 0, skip)) && ~reg_has(key)
       then fail_line(s_cat3(key, s_lit(" "), message)) else ())
  in left_go(fuel - 1, kind, l_tail(names), lead, skip, message) end

(* With checking: the files of the lead (not those that start with skip, when it is not empty) in
   reject and accept that were not emitted *)
#pub fn emit_leftovers (lead: Int, skip: Int, message: Int): void

implement emit_leftovers (lead, skip, message) =
  if ~(!g_check) then ()
  else let
    val reject = io_list(s_cat2(!g_root, s_lit("/tests/static/solver/reject")))
    val () = left_go(262144, 1, reject, lead, skip, message)
    val accept = io_list(s_cat2(!g_root, s_lit("/tests/static/solver/accept")))
  in left_go(262144, 0, accept, lead, skip, message) end
