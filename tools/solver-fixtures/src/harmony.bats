(* harmony: the harmony fixtures (accept/harmony-boundaries.dats, reject/harmony-*.dats), solver_fixtures harmony of quire#594.

   From css's harmony.bats (the locked package, in the modules directory): HUE, CHROMA, CALM and SATNEAR claims at the
   exact boundary computed here (accepted) and one step past it (rejected), for random colours. *)

#include "share/atspre_staload.hats"

#use result as R

staload "text.sats"
staload "io.sats"
staload "random.sats"
staload "emit.sats"
staload "colour.sats"

val g_hue_rejected = ref<Int>(0)
val g_chroma_rejected = ref<Int>(0)
val g_calm_rejected = ref<Int>(0)
val g_satnear_rejected = ref<Int>(0)
val g_head = ref<Int>(0)

(* floor of numerator / denominator for denominator > 0 *)
fn floor_div (numerator: Int, denominator: Int): Int =
  if denominator <= 0 then 0 else if numerator >= 0 then numerator / denominator else 0 - ((0 - numerator + denominator - 1) / denominator)

(* A number as the claims write it: a negative one as (0 - n) *)
fn signed_text (number: Int): Int = if number >= 0 then text_of_int(number) else text_concat3(text_literal("(0 - "), text_of_int(0 - number), text_literal(")"))

fn rgb_term (red: Int, green: Int, blue: Int): Int =
  text_concat6(text_literal("RGBc\{"), text_of_int(red), text_literal(","), text_of_int(green), text_literal(","), text_concat2(text_of_int(blue), text_literal("\}()")))

(* The channels by descending value, ties in the order r, g, b *)
fn order_of (red: Int, green: Int, blue: Int): Int =
  if red >= green then (if green >= blue then text_literal("rgb") else if red >= blue then text_literal("rbg") else text_literal("brg"))
  else (if red >= blue then text_literal("grb") else if green >= blue then text_literal("gbr") else text_literal("bgr"))

fn mxmn_term (colour: Int): Int = let
  val red = red_of(colour)
  val green = green_of(colour)
  val blue = blue_of(colour)
in text_concat5(text_literal("MXMN_"), order_of(red, green, blue), text_literal("("), rgb_term(red, green, blue), text_literal(")")) end

fn maximum (first: Int, second: Int): Int = if first >= second then first else second

fn minimum (first: Int, second: Int): Int = if first <= second then first else second

(* The hue of a colour: which channels are the largest, middle and smallest, and the hue's numerator and denominator in degrees *)
datavtype hue =
  | HueRedGreenBlue of (Int, Int)
  | HueGreenRedBlue of (Int, Int)
  | HueGreenBlueRed of (Int, Int)
  | HueBlueGreenRed of (Int, Int)
  | HueBlueRedGreen of (Int, Int)
  | HueRedBlueGreen of (Int, Int)

fn hue_of (red: Int, green: Int, blue: Int): $R.option(hue) =
  if red >= green && green >= blue && red > blue then $R.some(HueRedGreenBlue(60 * (green - blue), red - blue))
  else if green >= red && red >= blue && green > blue then $R.some(HueGreenRedBlue(120 * (green - blue) - 60 * (red - blue), green - blue))
  else if green >= blue && blue >= red && green > red then $R.some(HueGreenBlueRed(120 * (green - red) + 60 * (blue - red), green - red))
  else if blue >= green && green >= red && blue > red then $R.some(HueBlueGreenRed(240 * (blue - red) - 60 * (green - red), blue - red))
  else if blue >= red && red >= green && blue > green then $R.some(HueBlueRedGreen(240 * (blue - green) + 60 * (red - green), blue - green))
  else if red >= blue && blue >= green && red > green then $R.some(HueRedBlueGreen(360 * (red - green) - 60 * (blue - green), red - green))
  else $R.none()

(* The name of the constructor of css's HUE that a hue is *)
fn hue_name (hue: !hue): Int =
  (case+ hue of
  | HueRedGreenBlue(_, _) => text_literal("HUE_r_g_b")
  | HueGreenRedBlue(_, _) => text_literal("HUE_g_r_b")
  | HueGreenBlueRed(_, _) => text_literal("HUE_g_b_r")
  | HueBlueGreenRed(_, _) => text_literal("HUE_b_g_r")
  | HueBlueRedGreen(_, _) => text_literal("HUE_b_r_g")
  | HueRedBlueGreen(_, _) => text_literal("HUE_r_b_g"))

(* The numerator and the denominator of a hue, and the hue is spent *)
fn hue_fraction (hue: hue): @(Int, Int) =
  (case+ hue of
  | ~HueRedGreenBlue(numerator, denominator) => @(numerator, denominator)
  | ~HueGreenRedBlue(numerator, denominator) => @(numerator, denominator)
  | ~HueGreenBlueRed(numerator, denominator) => @(numerator, denominator)
  | ~HueBlueGreenRed(numerator, denominator) => @(numerator, denominator)
  | ~HueBlueRedGreen(numerator, denominator) => @(numerator, denominator)
  | ~HueRedBlueGreen(numerator, denominator) => @(numerator, denominator))

fn hue_stmt (colour: Int, low: Int, high: Int, name: Int, rgb: Int): Int =
  text_concat6(text_literal("prval _ : HUE("), text_of_int(colour), text_literal(", "), signed_text(low), text_literal(", "),
    text_concat5(signed_text(high), text_literal(") = "), name, text_literal("("), text_concat2(rgb, text_literal(")"))))

fn chroma_stmt (colour: Int, chroma: Int, mxmn: Int): Int =
  text_concat6(text_literal("prval _ : CHROMA("), text_of_int(colour), text_literal(", "), text_of_int(chroma), text_literal(") = CHROMAc("), text_concat2(mxmn, text_literal(")")))

fn calm_stmt (colour: Int, mxmn: Int): Int =
  text_concat5(text_literal("prval _ : CALM("), text_of_int(colour), text_literal(") = CALMc("), mxmn, text_literal(")"))

fn satnear_stmt (first_colour: Int, second_colour: Int, nearness: Int): Int =
  text_concat6(text_literal("prval _ : SATNEAR("), text_of_int(first_colour), text_literal(", "), text_of_int(second_colour), text_literal(", "),
    text_concat5(text_of_int(nearness), text_literal(") = SATNEARc("), mxmn_term(first_colour), text_literal(", "), text_concat2(mxmn_term(second_colour), text_literal(")"))))

fn claim (name: Int, statement: Int): void =
  emit(Reject(), name, text_concat3(!g_head, statement, text_literal("\n")), text_literal("css's harmony.bats"))

(* The hue claim of a colour, and (the first 14) the claim of an interval past it *)
fn hue_claims (colour: Int, red: Int, green: Int, blue: Int, claims: ints): ints =
  (case+ hue_of(red, green, blue) of
  | ~$R.none() => claims
  | ~$R.some(hue) => let
      val name = hue_name(hue)
      val @(numerator, denominator) = hue_fraction(hue)
      val low = floor_div(numerator, denominator)
      val high = 0 - floor_div(0 - numerator, denominator)
      val rgb = rgb_term(red, green, blue)
      val accepted = list_vt_cons(hue_stmt(colour, low, high, name, rgb), claims)
    in
      if !g_hue_rejected < 14 then let
        val upward = random_low_half()
        val past_low = (if upward then high + 1 else low - 20): Int
        val past_high = (if upward then high + 20 else low - 1): Int
        val reject_name = text_replace(text_concat6(text_literal("harmony-hue-"), text_hex(colour, 6), text_literal("-claims-"), text_of_int(past_low), text_literal("-"), text_of_int(past_high)),
          text_literal("--"), text_literal("-minus-"))
        val () = claim(reject_name, hue_stmt(colour, past_low, past_high, name, rgb))
        val () = (!g_hue_rejected := !g_hue_rejected + 1)
      in accepted end
      else accepted
    end)

fn colour_claims (colour: Int, claims: ints): ints = let
  val red = red_of(colour)
  val green = green_of(colour)
  val blue = blue_of(colour)
  val largest = maximum(maximum(red, green), blue)
  val smallest = minimum(minimum(red, green), blue)
  val with_hue = hue_claims(colour, red, green, blue, claims)
  val chroma = largest - smallest
  val mxmn = mxmn_term(colour)
  val with_chroma = list_vt_cons(chroma_stmt(colour, chroma, mxmn), with_hue)
  val () =
    (if chroma > 0 && !g_chroma_rejected < 10 then let
      val () = claim(text_concat4(text_literal("harmony-chroma-"), text_hex(colour, 6), text_literal("-claims-"), text_of_int(chroma - 1)), chroma_stmt(colour, chroma - 1, mxmn))
    in !g_chroma_rejected := !g_chroma_rejected + 1 end
    else ())
in
  if largest > 0 && 2 * (largest - smallest) <= largest then list_vt_cons(calm_stmt(colour, mxmn), with_chroma)
  else if !g_calm_rejected < 8 then let
    val () = claim(text_concat3(text_literal("harmony-calm-"), text_hex(colour, 6), text_literal("-saturated")), calm_stmt(colour, mxmn))
    val () = (!g_calm_rejected := !g_calm_rejected + 1)
  in with_chroma end
  else with_chroma
end

fun colours_go {fuel:nat} .<fuel>. (fuel: int fuel, claims: ints): ints =
  if fuel <= 0 then claims
  else colours_go(fuel - 1, colour_claims(random_below(16777216), claims))

fn absolute (number: Int): Int = if number < 0 then 0 - number else number

fn satnear_pair (first_colour: Int, second_colour: Int, claims: ints): ints = let
  val first_largest = maximum(maximum(red_of(first_colour), green_of(first_colour)), blue_of(first_colour))
  val first_smallest = minimum(minimum(red_of(first_colour), green_of(first_colour)), blue_of(first_colour))
  val second_largest = maximum(maximum(red_of(second_colour), green_of(second_colour)), blue_of(second_colour))
  val second_smallest = minimum(minimum(red_of(second_colour), green_of(second_colour)), blue_of(second_colour))
in
  if first_largest = 0 || second_largest = 0 then claims
  else let
    val gap = absolute((first_largest - first_smallest) * second_largest - (second_largest - second_smallest) * first_largest)
    val nearness = 0 - floor_div(0 - 100 * gap, first_largest * second_largest)
    val accepted = list_vt_cons(satnear_stmt(first_colour, second_colour, nearness), claims)
  in
    if nearness >= 1 && !g_satnear_rejected < 10 then let
      val name = text_concat6(text_literal("harmony-satnear-"), text_hex(first_colour, 6), text_literal("-"), text_hex(second_colour, 6), text_literal("-claims-"), text_of_int(nearness - 1))
      val () = claim(name, satnear_stmt(first_colour, second_colour, nearness - 1))
      val () = (!g_satnear_rejected := !g_satnear_rejected + 1)
    in accepted end
    else accepted
  end
end

fun pairs_go {fuel:nat} .<fuel>. (fuel: int fuel, claims: ints): ints =
  if fuel <= 0 then claims
  else let
    val first_colour = random_below(16777216)
    val second_colour = random_below(16777216)
  in pairs_go(fuel - 1, satnear_pair(first_colour, second_colour, claims)) end

(* text without every piece that starts with pattern upward to the first blank line after pattern (re.sub of `pattern.*?\n\n`) *)
fun cut_go {fuel:nat} .<fuel>. (fuel: int fuel, text: Int, pattern: Int, from: Int, pieces: ints): Int =
  if fuel <= 0 then text_concat_all(list_vt_reverse<Int>(pieces))
  else
    (case+ text_find(text, pattern, from) of
    | ~$R.none() => text_concat_all(list_vt_reverse<Int>(list_vt_cons(text_sub(text, from, text_length(text)), pieces)))
    | ~$R.some(position) =>
      (case+ text_find_literal(text, "\n\n", position + text_length(pattern)) of
      | ~$R.none() => text_concat_all(list_vt_reverse<Int>(list_vt_cons(text_sub(text, from, text_length(text)), pieces)))
      | ~$R.some(stop) => cut_go(fuel - 1, text, pattern, stop + 2, list_vt_cons(text_sub(text, from, position), pieces))))

#pub fn generate_harmony (): void

implement generate_harmony () =
  (case+ io_read(text_concat2(modules_directory(), text_literal("/css/src/harmony.bats"))) of
  | ~$R.err(why) => io_say(text_literal("css's harmony.bats cannot be read"), text_literal("css/src/harmony.bats"), why)
  | ~$R.ok(module_text) =>
    (case+ text_find_literal(module_text, "#pub dataprop RGB", 0) of
    | ~$R.none() => fatal("css's harmony.bats has no dataprop RGB before FAMILIES")
    | ~$R.some(body_start) =>
      (case+ text_find_literal(module_text, "(* FAMILIES(", 0) of
      | ~$R.none() => fatal("css's harmony.bats has no dataprop RGB before FAMILIES")
      | ~$R.some(body_stop) =>
        if body_stop < body_start then fatal("css's harmony.bats has no dataprop RGB before FAMILIES")
        else let
          val body0 = text_replace(text_sub(module_text, body_start, body_stop), text_literal("#pub "), text_literal(""))
          val body1 = cut_go(64, body0, text_literal("(* LIGHTER"), 0, list_vt_nil())
          val body2 = cut_go(64, body1, text_literal("dataprop LIGHTER"), 0, list_vt_nil())
          val () = (!g_head := text_concat4(text_literal("#include \"share/atspre_staload.hats\"\n(* css harmony (RGB .. HUE), copied: see solver_fixtures harmony *)\n"),
            body2, text_literal("\n"), text_literal("")))
          val () = random_seed(594)
          val claims = pairs_go(40, colours_go(60, list_vt_nil()))
        in emit(Accept(), text_literal("harmony-boundaries"), text_concat3(!g_head, text_join(text_literal("\n"), list_vt_reverse<Int>(claims)), text_literal("\n")), text_literal("css's harmony.bats")) end)))
