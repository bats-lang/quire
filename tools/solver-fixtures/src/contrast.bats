(* contrast: the contrast fixtures (accept/contrast-boundaries.dats, reject/contrast-*.dats), solver_fixtures contrast of quire#594.

   From css's table (src/contrast.bats of the locked css package, in the modules directory): for each colour pair the
   largest ratio (in tenths) the constructors of CONTRAST admit, computed here with the same interval arithmetic, is
   claimed (accept), and one tenth more (reject). The header is the one the committed files have (the Python generator
   wrote a shorter one, and the files had been edited by hand). *)

#include "share/atspre_staload.hats"

staload "text.sats"
staload "io.sats"
staload "random.sats"
staload "emit.sats"
staload "colour.sats"

fn lum_low (c: Int): Int =
  2126 * lin_low( red_of(c)) + 7152 * lin_low( green_of(c)) + 722 * lin_low( blue_of(c))

fn lum_high (c: Int): Int =
  2126 * lin_high( red_of(c)) + 7152 * lin_high( green_of(c)) + 722 * lin_high( blue_of(c))

(* 10 * n // d, in 64 bits: n is a luminance bound plus 50000000, which times 10 is over 32 bits *)
fn tenths (n: Int, d: Int): Int = let
  val a = g0int2int_int_lint(n) * 10L
  val b = g0int2int_int_lint(d)
in
  if d <= 0 then 0 else int_of_g0(g0int2int_lint_int(a / b))
end

(* 0 when the first colour is the lighter in the best claim, 1 when the second; the ratio in tenths in g_ratio *)
val g_ratio = ref<Int>(0)

fn kmax (a: Int, b: Int): Int = let
  val k1 = tenths(lum_low(a) + 50000000, lum_high(b) + 50000000)
  val k2 = tenths(lum_low(b) + 50000000, lum_high(a) + 50000000)
in
  if k1 >= k2 then let val () = (!g_ratio := k1) in 0 end
  else let val () = (!g_ratio := k2) in 1 end
end

fn term (c: Int): Int = s_cat3(s_lit("LUMc("), lins3(c), s_lit(")"))

fn contrast_stmt (a: Int, b: Int, k: Int, which: Int): Int =
  s_cat6(s_lit("prval _ : CONTRAST("), s_int(a), s_lit(", "), s_int(b), s_lit(", "),
    s_cat6(s_int(k), s_lit(") = CONTRAST_lighter_"), (if which = 0 then s_lit("first") else s_lit("second")),
      s_lit("("), term(a), s_cat3(s_lit(", "), term(b), s_lit(")"))))

fn lum_dataprops (): Int = let
  val t12 = s_lit("    CONTRAST_lighter_second(a, b, k) of (LUM(a, alo, ahi), LUM(b, blo, bhi))\n")
  val t11 = nl(s_lit("  | {a,b,k:int}{alo,ahi,blo,bhi:int | 10 * (blo + 50000000) >= k * (ahi + 50000000)}"), t12)
  val t10 = nl(s_lit("    CONTRAST_lighter_first(a, b, k) of (LUM(a, alo, ahi), LUM(b, blo, bhi))"), t11)
  val t9 = nl(s_lit("  | {a,b,k:int}{alo,ahi,blo,bhi:int | 10 * (alo + 50000000) >= k * (bhi + 50000000)}"), t10)
  val t8 = nl(s_lit("dataprop CONTRAST(int, int, int) ="), t9)
  val t7 = nl(s_lit(""), t8)
  val t6 = nl(s_lit("      (LIN(r, rl, rh), LIN(g, gl, gh), LIN(b, bl, bh))"), t7)
  val t5 = nl(s_lit("         2126 * rl + 7152 * gl + 722 * bl, 2126 * rh + 7152 * gh + 722 * bh) of"), t6)
  val t4 = nl(s_lit("    LUMc(r * 65536 + g * 256 + b,"), t5)
  val t3 = nl(s_lit("  | {r,g,b:nat | r < 256; g < 256; b < 256}{rl,rh,gl,gh,bl,bh:int}"), t4)
  val t2 = nl(s_lit("dataprop LUM(int, int, int) ="), t3)
  val t1 = nl(s_lit(""), t2)
  val t0 = nl(s_lit(""), t1)
in t0 end

(* One pair: the claim at the best ratio is accepted, the claim one tenth more is rejected (the first 24) *)
fn pair_step (head: Int, a: Int, b: Int, accept: Int, rejected: Int): Int = let
  val which = kmax(a, b)
  val k = !g_ratio
in
  if k < 0 || k > 400 then l_cons(rejected, accept)
  else let
    val kept = l_cons(contrast_stmt(a, b, k, which), 0 - 1)
  in
    if rejected < 24 then let
      val name = s_cat6(s_lit("contrast-"), s_hex(a, 6), s_lit("-on-"), s_hex(b, 6), s_lit("-claims-"), s_int(k + 1))
      val () = emit(1, name, s_cat3(head, contrast_stmt(a, b, k + 1, which), s_lit("\n")), s_lit("css's table"))
    in l_cons(rejected + 1, l_append(kept, accept)) end
    else l_cons(rejected, l_append(kept, accept))
  end
end

(* The fixed pairs, in the order the old generator listed them *)
fn fixed_a (i: Int): Int =
  if i = 0 then 16777215 else if i = 1 then 2763306 else if i = 2 then 14869218 else if i = 3 then 7829367
  else if i = 4 then 7763574 else if i = 5 then 11740702 else if i = 6 then 7039851 else 8421504

fn fixed_b (i: Int): Int =
  if i = 0 then 0 else if i = 1 then 16447733 else if i = 2 then 1973790 else if i = 3 then 16777215
  else if i = 4 then 16777215 else if i = 5 then 16777215 else if i = 6 then 16447733 else 8355711

(* The state is a list of two: the claims so far (newest first) and the number rejected; a pair is one step *)
fun pairs_go {f:nat} .<f>. (fuel: int f, head: Int, i: Int, state: Int): Int =
  if fuel <= 0 then state
  else if i >= 40 then state
  else let
    val a = (if i < 8 then fixed_a(i) else rand_below(16777216)): Int
    val b = (if i < 8 then fixed_b(i) else rand_below(16777216)): Int
    val rejected = l_head(state)
    val accept = l_tail(state)
    val next = pair_step(head, a, b, accept, rejected)
  in pairs_go(fuel - 1, head, i + 1, next) end

#pub fn gen_contrast (): void

implement gen_contrast () = let
  val src = io_read(s_cat2(modules_dir(), s_lit("/css/src/contrast.bats")))
in
  if src < 0 then fatal("css's contrast.bats is not in the modules directory")
  else let
    val lines = l_rev(lin_read(src))
  in
    if lin_count() <> 256 then fatal("css gives no 256 LIN entries")
    else let
      val hats = s_cat3(s_lit("dataprop LIN(int, int, int) =\n"), s_join(s_lit("\n"), lines), lum_dataprops())
      val head = s_cat4(s_lit("#include \"share/atspre_staload.hats\"\n(* the sRGB table, luminance and contrast of css (css/src/contrast.bats, 2026.9.28.58088), copied so a fixture\n   needs the prelude only; solver_fixtures contrast writes the fixtures that use it *)\n"),
        hats, s_lit("\n"), s_lit(""))
      val () = rand_seed(594)
      val state = pairs_go(64, head, 0, l_cons(0, 0 - 1))
    in emit(0, s_lit("contrast-boundaries"), s_cat3(head, s_join(s_lit("\n"), l_rev(l_tail(state))), s_lit("\n")), s_lit("css's table")) end
  end
end
