(* contrast: the contrast fixtures (accept/contrast-boundaries.dats, reject/contrast-*.dats), solver_fixtures contrast of quire#594.

   From css's table (src/contrast.bats of the locked css package, in the modules directory): for each colour pair the
   largest ratio (in tenths) the constructors of CONTRAST admit, computed here with the same interval arithmetic, is
   claimed (accept), and one tenth more (reject). The header is the one the committed files have (the Python generator
   wrote a shorter one, and the files had been edited by hand). *)

#include "share/atspre_staload.hats"

#use result as R

staload "text.sats"
staload "io.sats"
staload "random.sats"
staload "emit.sats"
staload "colour.sats"

fn luminance_low (colour: Int): Int =
  2126 * lin_low(red_of(colour)) + 7152 * lin_low(green_of(colour)) + 722 * lin_low(blue_of(colour))

fn luminance_high (colour: Int): Int =
  2126 * lin_high(red_of(colour)) + 7152 * lin_high(green_of(colour)) + 722 * lin_high(blue_of(colour))

(* 10 * numerator // denominator, in 64 bits: numerator is a luminance bound plus 50000000, which times 10 is over 32 bits *)
fn tenths (numerator: Int, denominator: Int): Int = let
  val scaled = g0int2int_int_lint(numerator) * 10L
  val divisor = g0int2int_int_lint(denominator)
in
  if denominator <= 0 then 0 else int_of_ats_int(g0int2int_lint_int(scaled / divisor))
end

(* Which of two colours is the lighter in the best claim *)
datatype lighter = FirstLighter | SecondLighter

(* The lighter colour in the best claim, and the ratio in tenths *)
fn lighter_ratio (first: Int, second: Int): @(lighter, Int) = let
  val first_over_second = tenths(luminance_low(first) + 50000000, luminance_high(second) + 50000000)
  val second_over_first = tenths(luminance_low(second) + 50000000, luminance_high(first) + 50000000)
in
  if first_over_second >= second_over_first then @(FirstLighter(), first_over_second)
  else @(SecondLighter(), second_over_first)
end

fn term (colour: Int): Int = text_concat3(text_literal("LUMc("), lin_terms(colour), text_literal(")"))

fn contrast_stmt (first: Int, second: Int, ratio: Int, which: lighter): Int =
  text_concat6(text_literal("prval _ : CONTRAST("), text_of_int(first), text_literal(", "), text_of_int(second), text_literal(", "),
    text_concat6(text_of_int(ratio), text_literal(") = CONTRAST_lighter_"),
      (case+ which of FirstLighter() => text_literal("first") | SecondLighter() => text_literal("second")),
      text_literal("("), term(first), text_concat3(text_literal(", "), term(second), text_literal(")"))))

fn luminance_dataprops (): Int =
  text_join(text_literal("\n"),
  list_vt_cons(text_literal(""),
  list_vt_cons(text_literal(""),
  list_vt_cons(text_literal("dataprop LUM(int, int, int) ="),
  list_vt_cons(text_literal("  | {r,g,b:nat | r < 256; g < 256; b < 256}{rl,rh,gl,gh,bl,bh:int}"),
  list_vt_cons(text_literal("    LUMc(r * 65536 + g * 256 + b,"),
  list_vt_cons(text_literal("         2126 * rl + 7152 * gl + 722 * bl, 2126 * rh + 7152 * gh + 722 * bh) of"),
  list_vt_cons(text_literal("      (LIN(r, rl, rh), LIN(g, gl, gh), LIN(b, bl, bh))"),
  list_vt_cons(text_literal(""),
  list_vt_cons(text_literal("dataprop CONTRAST(int, int, int) ="),
  list_vt_cons(text_literal("  | {a,b,k:int}{alo,ahi,blo,bhi:int | 10 * (alo + 50000000) >= k * (bhi + 50000000)}"),
  list_vt_cons(text_literal("    CONTRAST_lighter_first(a, b, k) of (LUM(a, alo, ahi), LUM(b, blo, bhi))"),
  list_vt_cons(text_literal("  | {a,b,k:int}{alo,ahi,blo,bhi:int | 10 * (blo + 50000000) >= k * (ahi + 50000000)}"),
  list_vt_cons(text_literal("    CONTRAST_lighter_second(a, b, k) of (LUM(a, alo, ahi), LUM(b, blo, bhi))\n"), list_vt_nil()))))))))))))))

(* The claims so far (newest first) and the number rejected *)
datavtype pair_state = PairState of (Int, ints)

(* One pair: the claim at the best ratio is accepted, the claim one tenth more is rejected (the first 24) *)
fn pair_step (head: Int, first: Int, second: Int, accept: ints, rejected: Int): pair_state = let
  val @(which, ratio) = lighter_ratio(first, second)
in
  if ratio < 0 || ratio > 400 then PairState(rejected, accept)
  else let
    val kept = list_vt_cons(contrast_stmt(first, second, ratio, which), accept)
  in
    if rejected < 24 then let
      val name = text_concat6(text_literal("contrast-"), text_hex(first, 6), text_literal("-on-"), text_hex(second, 6), text_literal("-claims-"), text_of_int(ratio + 1))
      val () = emit(Reject(), name, text_concat3(head, contrast_stmt(first, second, ratio + 1, which), text_literal("\n")), text_literal("css's table"))
    in PairState(rejected + 1, kept) end
    else PairState(rejected, kept)
  end
end

(* The fixed pairs, in the order the old generator listed them *)
fn fixed_first (i: Int): Int =
  if i = 0 then 16777215 else if i = 1 then 2763306 else if i = 2 then 14869218 else if i = 3 then 7829367
  else if i = 4 then 7763574 else if i = 5 then 11740702 else if i = 6 then 7039851 else 8421504

fn fixed_second (i: Int): Int =
  if i = 0 then 0 else if i = 1 then 16447733 else if i = 2 then 1973790 else if i = 3 then 16777215
  else if i = 4 then 16777215 else if i = 5 then 16777215 else if i = 6 then 16447733 else 8355711

(* A pair is one step *)
fun pairs_go {fuel:nat} .<fuel>. (fuel: int fuel, head: Int, i: Int, state: pair_state): pair_state =
  if fuel <= 0 then state
  else if i >= 40 then state
  else let
    val first = (if i < 8 then fixed_first(i) else random_below(16777216)): Int
    val second = (if i < 8 then fixed_second(i) else random_below(16777216)): Int
    val ~PairState(rejected, accept) = state
  in pairs_go(fuel - 1, head, i + 1, pair_step(head, first, second, accept, rejected)) end

#pub fn generate_contrast (): void

implement generate_contrast () =
  (case+ io_read(text_concat2(modules_directory(), text_literal("/css/src/contrast.bats"))) of
  | ~$R.err(why) => io_say(text_literal("css's contrast.bats cannot be read"), text_literal("css/src/contrast.bats"), why)
  | ~$R.ok(module_text) => let
      val lines = list_vt_reverse<Int>(lin_read(module_text))
    in
      if list_vt_length<Int>(lines) <> 256 then let
        val () = list_vt_free<Int>(lines)
      in fatal("css gives no 256 LIN entries") end
      else let
        val hats = text_concat3(text_literal("dataprop LIN(int, int, int) =\n"), text_join(text_literal("\n"), lines), luminance_dataprops())
        val head = text_concat4(text_literal("#include \"share/atspre_staload.hats\"\n(* the sRGB table, luminance and contrast of css (css/src/contrast.bats, 2026.9.28.58088), copied so a fixture\n   needs the prelude only; solver_fixtures contrast writes the fixtures that use it *)\n"),
          hats, text_literal("\n"), text_literal(""))
        val () = random_seed(594)
        val ~PairState(_, claims) = pairs_go(64, head, 0, PairState(0, list_vt_nil()))
      in emit(Accept(), text_literal("contrast-boundaries"), text_concat3(head, text_join(text_literal("\n"), list_vt_reverse<Int>(claims)), text_literal("\n")), text_literal("css's table")) end
    end)
