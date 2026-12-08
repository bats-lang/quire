(* luminance: a reject fixture for each luminance constant of src/palette_proofs.bats, solver_fixtures luminance of quire#837.

   `prval L_<rrggbb> = $CT.LUMc(...)` states nothing in its own text: its type, LUM(colour, low, high), is what css's
   constructor LUMc gives for the three channels' LIN witnesses, and `mutation_check.py` reads lemmas, not these constants.
   The false variants of a constant state the bound it has plus one, the low and the high one, over the same LUMc term,
   copied with css's LIN and LUM from the locked css package; the solver must reject both
   (reject/luminance-<rrggbb>-low-bound-plus-one.dats and -high-, with their .expect: patsopt reports the first unsolved
   constraint of a file only, so one false statement is a fixture). The true statements of all the constants are
   accept/luminance-palette-constants.dats, the control: the bounds here are computed from css's table independently of the
   solver, so a rejection is the +1's. With --check it fails when a constant has no fixture, a fixture has no constant,
   or a file differs. *)

#include "share/atspre_staload.hats"

staload "text.sats"
staload "io.sats"
staload "emit.sats"
staload "colour.sats"
staload "sources.sats"

fn is_hex (byte: Int): bool = (byte >= 48 && byte <= 57) || (byte >= 97 && byte <= 102)

fn hex_value (byte: Int): Int = if byte >= 97 then byte - 87 else byte - 48

fn hex_pair (text: Int, pos: Int): Int = hex_value(at(text, pos)) * 16 + hex_value(at(text, pos + 1))

(* The line is `prval L_rrggbb = $CT.LUMc($CT.LIN_rr(), $CT.LIN_gg(), $CT.LIN_bb())` (the pattern of the old generator) *)
fn is_constant (line: Int): bool =
  if s_len(line) <> 67 then false
  else if ~(is_hex(at(line, 8)) && is_hex(at(line, 9)) && is_hex(at(line, 10)) && is_hex(at(line, 11)) && is_hex(at(line, 12)) && is_hex(at(line, 13))) then false
  else if ~(is_hex(at(line, 34)) && is_hex(at(line, 35)) && is_hex(at(line, 48)) && is_hex(at(line, 49)) && is_hex(at(line, 62)) && is_hex(at(line, 63))) then false
  else let
    val expected = s_cat6(s_lit("prval L_"), s_sub(line, 8, 14), s_lit(" = $CT.LUMc($CT.LIN_"), s_sub(line, 34, 36),
      s_cat3(s_lit("(), $CT.LIN_"), s_sub(line, 48, 50), s_lit("(), $CT.LIN_")), s_cat3(s_sub(line, 62, 64), s_lit("())"), s_lit("")))
  in s_eq(expected, line) end

(* The constant lines of the text, in order: each a window of it *)
fun lines_go {f:nat} .<f>. (fuel: int f, src: Int, pos: Int, out: Int): Int =
  if fuel <= 0 then out
  else if pos > s_len(src) then out
  else let
    val e0 = s_find_lit(src, "\n", pos)
    val stop = (if e0 < 0 then s_len(src) else e0): Int
    val line = s_sub(src, pos, stop)
    val out2 = (if is_constant(line) then l_cons(line, out) else out): Int
  in
    if e0 < 0 then out2 else lines_go(fuel - 1, src, stop + 1, out2)
  end

(* The colour a line names must be the channels it builds *)
fn check_name (line: Int): void =
  if s_eq(s_sub(line, 8, 14), s_cat3(s_sub(line, 34, 36), s_sub(line, 48, 50), s_sub(line, 62, 64))) then ()
  else fatal("a luminance constant is built from channels other than its name")

fn low_of (line: Int): Int =
  2126 * lin_low(hex_pair(line, 34)) + 7152 * lin_low(hex_pair(line, 48)) + 722 * lin_low(hex_pair(line, 62))

fn high_of (line: Int): Int =
  2126 * lin_high(hex_pair(line, 34)) + 7152 * lin_high(hex_pair(line, 48)) + 722 * lin_high(hex_pair(line, 62))

fn term_of (line: Int): Int =
  s_cat6(s_lit("LUMc(LIN_"), s_sub(line, 34, 36), s_lit("(), LIN_"), s_sub(line, 48, 50), s_lit("(), LIN_"),
    s_cat2(s_sub(line, 62, 64), s_lit("())")))

fn lum_claim (value: Int, low: Int, high: Int): Int =
  s_cat6(s_lit("LUM("), s_int(value), s_lit(", "), s_int(low), s_lit(", "), s_cat2(s_int(high), s_lit(")")))

fn colour_value (line: Int): Int = hex_pair(line, 8) * 65536 + hex_pair(line, 10) * 256 + hex_pair(line, 12)

fn false_variant (line: Int, body: Int, which: Int): void = let
  val colour = s_sub(line, 8, 14)
  val value = colour_value(line)
  val low = low_of(line)
  val high = high_of(line)
  val statement = (if which = 0 then lum_claim(value, low + 1, high) else lum_claim(value, low, high + 1)): Int
  val word = (if which = 0 then s_lit("low") else s_lit("high")): Int
  val header = s_cat4(s_lit("(* css LIN and LUM, copied: see solver_fixtures luminance. False variant of L_"), colour,
    s_lit(" (src/palette_proofs.bats):\n   the "), s_cat3(word, s_lit(" bound plus one *)\n"), s_lit("")))
  val text = s_cat6(fixture_wrap(header, body), s_lit("\nprval _ : "), statement, s_lit(" = "), term_of(line), s_lit("\n"))
  val name = s_cat5(s_lit("luminance-"), colour, s_lit("-"), word, s_lit("-bound-plus-one"))
in emit(1, name, text, s_lit("the constants and css's table")) end

fun variants_go {f:nat} .<f>. (fuel: int f, rest: Int, body: Int): void =
  if fuel <= 0 then ()
  else if rest < 0 then ()
  else let
    val () = mark_push()
    val line = l_head(rest)
    val () = false_variant(line, body, 0)
    val () = false_variant(line, body, 1)
    val () = mark_pop()
  in variants_go(fuel - 1, l_tail(rest), body) end

fun check_go {f:nat} .<f>. (fuel: int f, rest: Int): void =
  if fuel <= 0 then ()
  else if rest < 0 then ()
  else let val () = check_name(l_head(rest)) in check_go(fuel - 1, l_tail(rest)) end

fun true_go {f:nat} .<f>. (fuel: int f, rest: Int, out: Int): Int =
  if fuel <= 0 then out
  else if rest < 0 then out
  else let
    val line = l_head(rest)
    val stmt = s_cat4(s_lit("prval _ : "), lum_claim(colour_value(line), low_of(line), high_of(line)), s_lit(" = "), term_of(line))
  in true_go(fuel - 1, l_tail(rest), l_cons(stmt, out)) end

#pub fn gen_luminance (): void

implement gen_luminance () = let
  val () = world_load(emit_root(), modules_dir())
  val css = s_lit("css:src/contrast.bats")
  val roots = l_append(named(s_lit("LIN"), css), named(s_lit("LUM"), css))
  val body = fixture_body(roots)
  val entries = lin_read(body)
  val src = io_read(s_cat2(emit_root(), s_lit("/src/palette_proofs.bats")))
in
  if failed() then ()
  else if lin_count() <> 256 then fatal("css does not give 256 LIN witnesses")
  else if src < 0 then fatal("src/palette_proofs.bats is not there")
  else let
    val lines = l_rev(lines_go(262144, src, 0, 0 - 1))
    val () = check_go(262144, lines)
    val () = variants_go(262144, lines, body)
    val true_lines = l_rev(true_go(262144, lines, 0 - 1))
    val header = s_lit("(* css LIN and LUM, copied: see solver_fixtures luminance. The true bounds of every L_ constant of src/palette_proofs.bats *)\n")
    val text = s_cat4(fixture_wrap(header, body), s_lit("\n"), s_join(s_lit("\n"), true_lines), s_lit("\n"))
    val () = emit(0, s_lit("luminance-palette-constants"), text, s_lit("the constants and css's table"))
  in emit_leftovers(s_lit("luminance-"), s_lit(""), s_lit("is the fixture of no constant")) end
end
