(* harmony: the harmony fixtures (accept/harmony-boundaries.dats, reject/harmony-*.dats), solver_fixtures harmony of quire#594.

   From css's harmony.bats (the locked package, in the modules directory): HUE, CHROMA, CALM and SATNEAR claims at the
   exact boundary computed here (accepted) and one step past it (rejected), for random colours. *)

#include "share/atspre_staload.hats"

staload "text.sats"
staload "io.sats"
staload "random.sats"
staload "emit.sats"
staload "colour.sats"

val g_hue_rejected = ref<Int>(0)
val g_chroma_rejected = ref<Int>(0)
val g_calm_rejected = ref<Int>(0)
val g_satnear_rejected = ref<Int>(0)
val g_claims = ref<Int>(0 - 1)
val g_head = ref<Int>(0)

(* floor of n / d for d > 0 *)
fn floor_div (n: Int, d: Int): Int =
  if d <= 0 then 0 else if n >= 0 then n / d else 0 - ((0 - n + d - 1) / d)

(* A number as the claims write it: a negative one as (0 - n) *)
fn num (x: Int): Int = if x >= 0 then s_int(x) else s_cat3(s_lit("(0 - "), s_int(0 - x), s_lit(")"))

fn rgb_term (r: Int, g: Int, b: Int): Int =
  s_cat6(s_lit("RGBc\{"), s_int(r), s_lit(","), s_int(g), s_lit(","), s_cat2(s_int(b), s_lit("\}()")))

(* The channels by descending value, ties in the order r, g, b *)
fn order_of (r: Int, g: Int, b: Int): Int =
  if r >= g then (if g >= b then s_lit("rgb") else if r >= b then s_lit("rbg") else s_lit("brg"))
  else (if r >= b then s_lit("grb") else if g >= b then s_lit("gbr") else s_lit("bgr"))

fn mxmn_term (c: Int): Int = let
  val r = red_of(c)
  val g = green_of(c)
  val b = blue_of(c)
in s_cat5(s_lit("MXMN_"), order_of(r, g, b), s_lit("("), rgb_term(r, g, b), s_lit(")")) end

fn maximum (a: Int, b: Int): Int = if a >= b then a else b

fn minimum (a: Int, b: Int): Int = if a <= b then a else b

(* The hue's constructor (as a code 0 to 5, -1 for none) and its numerator and denominator in degrees *)
val g_num = ref<Int>(0)
val g_den = ref<Int>(1)

fn hue_of (r: Int, g: Int, b: Int): Int =
  if r >= g && g >= b && r > b then let val () = (!g_num := 60 * (g - b)) val () = (!g_den := r - b) in 0 end
  else if g >= r && r >= b && g > b then let val () = (!g_num := 120 * (g - b) - 60 * (r - b)) val () = (!g_den := g - b) in 1 end
  else if g >= b && b >= r && g > r then let val () = (!g_num := 120 * (g - r) + 60 * (b - r)) val () = (!g_den := g - r) in 2 end
  else if b >= g && g >= r && b > r then let val () = (!g_num := 240 * (b - r) - 60 * (g - r)) val () = (!g_den := b - r) in 3 end
  else if b >= r && r >= g && b > g then let val () = (!g_num := 240 * (b - g) + 60 * (r - g)) val () = (!g_den := b - g) in 4 end
  else if r >= b && b >= g && r > g then let val () = (!g_num := 360 * (r - g) - 60 * (b - g)) val () = (!g_den := r - g) in 5 end
  else 0 - 1

fn hue_name (code: Int): Int =
  if code = 0 then s_lit("HUE_r_g_b") else if code = 1 then s_lit("HUE_g_r_b") else if code = 2 then s_lit("HUE_g_b_r")
  else if code = 3 then s_lit("HUE_b_g_r") else if code = 4 then s_lit("HUE_b_r_g") else s_lit("HUE_r_b_g")

fn hue_stmt (c: Int, lo: Int, hi: Int, code: Int, rgb: Int): Int =
  s_cat6(s_lit("prval _ : HUE("), s_int(c), s_lit(", "), num(lo), s_lit(", "),
    s_cat5(num(hi), s_lit(") = "), hue_name(code), s_lit("("), s_cat2(rgb, s_lit(")"))))

fn chroma_stmt (c: Int, k: Int, mxmn: Int): Int =
  s_cat6(s_lit("prval _ : CHROMA("), s_int(c), s_lit(", "), s_int(k), s_lit(") = CHROMAc("), s_cat2(mxmn, s_lit(")")))

fn calm_stmt (c: Int, mxmn: Int): Int =
  s_cat5(s_lit("prval _ : CALM("), s_int(c), s_lit(") = CALMc("), mxmn, s_lit(")"))

fn satnear_stmt (ca: Int, cb: Int, d: Int): Int =
  s_cat6(s_lit("prval _ : SATNEAR("), s_int(ca), s_lit(", "), s_int(cb), s_lit(", "),
    s_cat5(s_int(d), s_lit(") = SATNEARc("), mxmn_term(ca), s_lit(", "), s_cat2(mxmn_term(cb), s_lit(")"))))

fn claim (name: Int, stmt: Int): void =
  emit(1, name, s_cat3(!g_head, stmt, s_lit("\n")), s_lit("css's harmony.bats"))

fn add_claim (stmt: Int): void = (!g_claims := l_cons(stmt, !g_claims))

(* The hue claim of a colour, and (the first 14) the claim of an interval past it *)
fn hue_claims (c: Int, r: Int, g: Int, b: Int): void = let
  val code = hue_of(r, g, b)
in
  if code < 0 then ()
  else let
    val numerator = !g_num
    val den = !g_den
    val lo = floor_div(numerator, den)
    val hi = 0 - floor_div(0 - numerator, den)
    val rgb = rgb_term(r, g, b)
    val () = add_claim(hue_stmt(c, lo, hi, code, rgb))
  in
    if !g_hue_rejected < 14 then let
      val up = rand_low_half()
      val b0 = (if up then hi + 1 else lo - 20): Int
      val b1 = (if up then hi + 20 else lo - 1): Int
      val name = s_replace(s_cat6(s_lit("harmony-hue-"), s_hex(c, 6), s_lit("-claims-"), s_int(b0), s_lit("-"), s_int(b1)),
        s_lit("--"), s_lit("-minus-"))
      val () = claim(name, hue_stmt(c, b0, b1, code, rgb))
    in !g_hue_rejected := !g_hue_rejected + 1 end
    else ()
  end
end

fn colour_claims (c: Int): void = let
  val r = red_of(c)
  val g = green_of(c)
  val b = blue_of(c)
  val mx = maximum(maximum(r, g), b)
  val mn = minimum(minimum(r, g), b)
  val () = hue_claims(c, r, g, b)
  val k = mx - mn
  val mxmn = mxmn_term(c)
  val () = add_claim(chroma_stmt(c, k, mxmn))
  val () =
    (if k > 0 && !g_chroma_rejected < 10 then let
      val () = claim(s_cat4(s_lit("harmony-chroma-"), s_hex(c, 6), s_lit("-claims-"), s_int(k - 1)), chroma_stmt(c, k - 1, mxmn))
    in !g_chroma_rejected := !g_chroma_rejected + 1 end
    else ())
in
  if mx > 0 && 2 * (mx - mn) <= mx then add_claim(calm_stmt(c, mxmn))
  else if !g_calm_rejected < 8 then let
    val () = claim(s_cat3(s_lit("harmony-calm-"), s_hex(c, 6), s_lit("-saturated")), calm_stmt(c, mxmn))
  in !g_calm_rejected := !g_calm_rejected + 1 end
  else ()
end

fun colours_go {f:nat} .<f>. (fuel: int f): void =
  if fuel <= 0 then ()
  else let
    val () = colour_claims(rand_below(16777216))
  in colours_go(fuel - 1) end

fn absolute (x: Int): Int = if x < 0 then 0 - x else x

fn satnear_pair (ca: Int, cb: Int): void = let
  val amx = maximum(maximum(red_of(ca), green_of(ca)), blue_of(ca))
  val amn = minimum(minimum(red_of(ca), green_of(ca)), blue_of(ca))
  val bmx = maximum(maximum(red_of(cb), green_of(cb)), blue_of(cb))
  val bmn = minimum(minimum(red_of(cb), green_of(cb)), blue_of(cb))
in
  if amx = 0 || bmx = 0 then ()
  else let
    val gap = absolute((amx - amn) * bmx - (bmx - bmn) * amx)
    val d = 0 - floor_div(0 - 100 * gap, amx * bmx)
    val () = add_claim(satnear_stmt(ca, cb, d))
  in
    if d >= 1 && !g_satnear_rejected < 10 then let
      val name = s_cat6(s_lit("harmony-satnear-"), s_hex(ca, 6), s_lit("-"), s_hex(cb, 6), s_lit("-claims-"), s_int(d - 1))
      val () = claim(name, satnear_stmt(ca, cb, d - 1))
    in !g_satnear_rejected := !g_satnear_rejected + 1 end
    else ()
  end
end

fun pairs_go {f:nat} .<f>. (fuel: int f): void =
  if fuel <= 0 then ()
  else let
    val ca = rand_below(16777216)
    val cb = rand_below(16777216)
    val () = satnear_pair(ca, cb)
  in pairs_go(fuel - 1) end

(* s without every piece that starts with pat up to the first blank line after pat (re.sub of `pat.*?\n\n`) *)
fun cut_go {f:nat} .<f>. (fuel: int f, s: Int, pat: Int, from: Int, pieces: Int): Int =
  if fuel <= 0 then s_concat(l_rev(pieces))
  else let
    val p = s_find(s, pat, from)
    val e = (if p < 0 then 0 - 1 else s_find_lit(s, "\n\n", p + s_len(pat))): Int
  in
    if p < 0 || e < 0 then s_concat(l_rev(l_cons(s_sub(s, from, s_len(s)), pieces)))
    else cut_go(fuel - 1, s, pat, e + 2, l_cons(s_sub(s, from, p), pieces))
  end

#pub fn gen_harmony (): void

implement gen_harmony () = let
  val src = io_read(s_cat2(modules_dir(), s_lit("/css/src/harmony.bats")))
in
  if src < 0 then fatal("css's harmony.bats is not in the modules directory")
  else let
    val a = s_find_lit(src, "#pub dataprop RGB", 0)
    val b = s_find_lit(src, "(* FAMILIES(", 0)
  in
    if a < 0 || b < a then fatal("css's harmony.bats has no dataprop RGB before FAMILIES")
    else let
      val body0 = s_replace(s_sub(src, a, b), s_lit("#pub "), s_lit(""))
      val body1 = cut_go(64, body0, s_lit("(* LIGHTER"), 0, 0 - 1)
      val body2 = cut_go(64, body1, s_lit("dataprop LIGHTER"), 0, 0 - 1)
      val () = (!g_head := s_cat4(s_lit("#include \"share/atspre_staload.hats\"\n(* css harmony (RGB .. HUE), copied: see solver_fixtures harmony *)\n"),
        body2, s_lit("\n"), s_lit("")))
      val () = rand_seed(594)
      val () = colours_go(60)
      val () = pairs_go(40)
    in emit(0, s_lit("harmony-boundaries"), s_cat3(!g_head, s_join(s_lit("\n"), l_rev(!g_claims)), s_lit("\n")), s_lit("css's harmony.bats")) end
  end
end
