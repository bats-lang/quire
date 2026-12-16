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

#use result as R

staload "text.sats"
staload "io.sats"
staload "emit.sats"
staload "colour.sats"
staload "sources.sats"

fn is_hex (byte: Int): bool = (byte >= 48 && byte <= 57) || (byte >= 97 && byte <= 102)

fn hex_value (byte: Int): Int = if byte >= 97 then byte - 87 else byte - 48

fn hex_pair (text: Int, position: Int): Int = hex_value(at(text, position)) * 16 + hex_value(at(text, position + 1))

(* The line is `prval L_rrggbb = $CT.LUMc($CT.LIN_rr(), $CT.LIN_gg(), $CT.LIN_bb())` (the pattern of the old generator) *)
fn is_constant (line: Int): bool =
  if text_length(line) <> 67 then false
  else if ~(is_hex(at(line, 8)) && is_hex(at(line, 9)) && is_hex(at(line, 10)) && is_hex(at(line, 11)) && is_hex(at(line, 12)) && is_hex(at(line, 13))) then false
  else if ~(is_hex(at(line, 34)) && is_hex(at(line, 35)) && is_hex(at(line, 48)) && is_hex(at(line, 49)) && is_hex(at(line, 62)) && is_hex(at(line, 63))) then false
  else let
    val expected = text_concat6(text_literal("prval L_"), text_sub(line, 8, 14), text_literal(" = $CT.LUMc($CT.LIN_"), text_sub(line, 34, 36),
      text_concat3(text_literal("(), $CT.LIN_"), text_sub(line, 48, 50), text_literal("(), $CT.LIN_")), text_concat3(text_sub(line, 62, 64), text_literal("())"), text_literal("")))
  in text_eq(expected, line) end

(* A constant line, put first of the lines when it is one *)
fn collect (lines: ints, line: Int): ints = if is_constant(line) then list_vt_cons(line, lines) else lines

(* The constant lines of the text, reversed: each a window of it *)
fun lines_go {fuel:nat} .<fuel>. (fuel: int fuel, module_text: Int, position: Int, lines: ints): ints =
  if fuel <= 0 then lines
  else if position > text_length(module_text) then lines
  else
    (case+ text_find_literal(module_text, "\n", position) of
    | ~$R.none() => collect(lines, text_sub(module_text, position, text_length(module_text)))
    | ~$R.some(stop) => lines_go(fuel - 1, module_text, stop + 1, collect(lines, text_sub(module_text, position, stop))))

(* The colour a line names must be the channels it builds *)
fn check_name (line: Int): void =
  if text_eq(text_sub(line, 8, 14), text_concat3(text_sub(line, 34, 36), text_sub(line, 48, 50), text_sub(line, 62, 64))) then ()
  else fatal("a luminance constant is built from channels other than its name")

fn low_of (line: Int): Int =
  2126 * lin_low(hex_pair(line, 34)) + 7152 * lin_low(hex_pair(line, 48)) + 722 * lin_low(hex_pair(line, 62))

fn high_of (line: Int): Int =
  2126 * lin_high(hex_pair(line, 34)) + 7152 * lin_high(hex_pair(line, 48)) + 722 * lin_high(hex_pair(line, 62))

fn term_of (line: Int): Int =
  text_concat6(text_literal("LUMc(LIN_"), text_sub(line, 34, 36), text_literal("(), LIN_"), text_sub(line, 48, 50), text_literal("(), LIN_"),
    text_concat2(text_sub(line, 62, 64), text_literal("())")))

fn luminance_claim (value: Int, low: Int, high: Int): Int =
  text_concat6(text_literal("LUM("), text_of_int(value), text_literal(", "), text_of_int(low), text_literal(", "), text_concat2(text_of_int(high), text_literal(")")))

fn colour_value (line: Int): Int = hex_pair(line, 8) * 65536 + hex_pair(line, 10) * 256 + hex_pair(line, 12)

(* The bound that a false variant states plus one *)
datatype bound = LowBound | HighBound

fn false_variant (line: Int, body: Int, bound: bound): void = let
  val colour = text_sub(line, 8, 14)
  val value = colour_value(line)
  val low = low_of(line)
  val high = high_of(line)
  val statement =
    (case+ bound of
    | LowBound() => luminance_claim(value, low + 1, high)
    | HighBound() => luminance_claim(value, low, high + 1)): Int
  val word =
    (case+ bound of
    | LowBound() => text_literal("low")
    | HighBound() => text_literal("high")): Int
  val header = text_concat4(text_literal("(* css LIN and LUM, copied: see solver_fixtures luminance. False variant of L_"), colour,
    text_literal(" (src/palette_proofs.bats):\n   the "), text_concat3(word, text_literal(" bound plus one *)\n"), text_literal("")))
  val text = text_concat6(fixture_wrap(header, body), text_literal("\nprval _ : "), statement, text_literal(" = "), term_of(line), text_literal("\n"))
  val name = text_concat5(text_literal("luminance-"), colour, text_literal("-"), word, text_literal("-bound-plus-one"))
in emit(Reject(), name, text, text_literal("the constants and css's table")) end

(* Each constant: its name checked, both false variants written; the statements of its true bounds, reversed, are the answer *)
fun constants_go {fuel:nat} .<fuel>. (fuel: int fuel, lines: ints, body: Int, statements: ints): ints =
  if fuel <= 0 then let val () = list_vt_free<Int>(lines) in statements end
  else
    (case+ lines of
    | ~list_vt_nil() => statements
    | ~list_vt_cons(line, rest) => let
        val () = check_name(line)
        val () = mark_push()
        val () = false_variant(line, body, LowBound())
        val () = false_variant(line, body, HighBound())
        val () = mark_pop()
        val statement = text_concat4(text_literal("prval _ : "), luminance_claim(colour_value(line), low_of(line), high_of(line)), text_literal(" = "), term_of(line))
      in constants_go(fuel - 1, rest, body, list_vt_cons(statement, statements)) end)

#pub fn generate_luminance (): void

implement generate_luminance () = let
  val () = world_load(emit_root(), modules_directory())
  val css = text_literal("css:src/contrast.bats")
  val roots = list_vt_append<Int>(named(text_literal("LIN"), css), named(text_literal("LUM"), css))
  val body = fixture_body(roots)
  val entries = lin_read(body)
  val entry_count = list_vt_length<Int>(entries)
  val () = list_vt_free<Int>(entries)
in
  if failed() then ()
  else if entry_count <> 256 then fatal("css does not give 256 LIN witnesses")
  else
    (case+ io_read(text_concat2(emit_root(), text_literal("/src/palette_proofs.bats"))) of
    | ~$R.err(why) => io_say(text_literal("the constants cannot be read"), text_literal("src/palette_proofs.bats"), why)
    | ~$R.ok(module_text) => let
        val lines = list_vt_reverse<Int>(lines_go(262144, module_text, 0, list_vt_nil()))
        val true_lines = list_vt_reverse<Int>(constants_go(262144, lines, body, list_vt_nil()))
        val header = text_literal("(* css LIN and LUM, copied: see solver_fixtures luminance. The true bounds of every L_ constant of src/palette_proofs.bats *)\n")
        val text = text_concat4(fixture_wrap(header, body), text_literal("\n"), text_join(text_literal("\n"), true_lines), text_literal("\n"))
        val () = emit(Accept(), text_literal("luminance-palette-constants"), text, text_literal("the constants and css's table"))
      in emit_leftovers(text_literal("luminance-"), text_literal(""), text_literal("is the fixture of no constant")) end)
end
