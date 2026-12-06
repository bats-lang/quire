(* blend: the reading ruler's veil fixtures (accept/blend-boundaries.dats, reject/blend-*.dats), solver_fixtures blend of quire#594.

   quire's BLEND (src/palette.bats, the rounding of (c * (100 - strength) + v * strength) / 100, a colour under a veil
   of the page's ground v) at the exact value (accepted) and one more or less (rejected). The LIN table is the one of
   accept/contrast-boundaries.dats (the contrast generator). *)

#include "share/atspre_staload.hats"

staload "text.sats"
staload "random.sats"
staload "emit.sats"
staload "colour.sats"

fn blend_dataprop (): Int =
  nl(s_lit("dataprop BLEND(int, int, int, int) ="),
  nl(s_lit("  | {r,g,b,vr,vg,vb,blended_r,blended_g,blended_b:nat | r < 256; g < 256; b < 256; vr < 256; vg < 256; vb < 256}{strength:nat | strength <= 100}"),
  nl(s_lit("    {rl,rh,gl,gh,bl,bh,vrl,vrh,vgl,vgh,vbl,vbh,srl,srh,sgl,sgh,sbl,sbh:int |"),
  nl(s_lit("     100 * blended_r <= r * (100 - strength) + vr * strength + 50; r * (100 - strength) + vr * strength + 50 < 100 * blended_r + 100;"),
  nl(s_lit("     100 * blended_g <= g * (100 - strength) + vg * strength + 50; g * (100 - strength) + vg * strength + 50 < 100 * blended_g + 100;"),
  nl(s_lit("     100 * blended_b <= b * (100 - strength) + vb * strength + 50; b * (100 - strength) + vb * strength + 50 < 100 * blended_b + 100}"),
  nl(s_lit("    BLENDc(r * 65536 + g * 256 + b, vr * 65536 + vg * 256 + vb, strength, blended_r * 65536 + blended_g * 256 + blended_b) of"),
  nl(s_lit("      (LIN(r, rl, rh), LIN(g, gl, gh), LIN(b, bl, bh),"),
  nl(s_lit("       LIN(vr, vrl, vrh), LIN(vg, vgl, vgh), LIN(vb, vbl, vbh),"),
  nl(s_lit("       LIN(blended_r, srl, srh), LIN(blended_g, sgl, sgh), LIN(blended_b, sbl, sbh))"),
  s_lit("")))))))))))

fn blend_stmt (c: Int, v: Int, s: Int, sc: Int): Int =
  s_cat6(s_lit("prval _ : BLEND("), s_int(c), s_lit(", "), s_int(v), s_lit(", "),
    s_cat6(s_int(s), s_lit(", "), s_int(sc), s_lit(") = BLENDc("),
      s_cat5(lins3(c), s_lit(", "), lins3(v), s_lit(", "), lins3(sc)), s_lit(")")))

fn blended (x: Int, y: Int, s: Int): Int = (x * (100 - s) + y * s + 50) / 100

fun blend_go {f:nat} .<f>. (fuel: int f, head: Int, accept: Int, rejected: Int): void =
  if fuel <= 0 then
    emit(0, s_lit("blend-boundaries"), s_cat3(head, s_join(s_lit("\n"), l_rev(accept)), s_lit("\n")), s_lit("the contrast table"))
  else let
    val c = rand_below(16777216)
    val v = rand_below(16777216)
    val s = strength_pick(rand_below(8))
    val sr = blended(red_of(c), red_of(v), s)
    val sg = blended(green_of(c), green_of(v), s)
    val sb = blended(blue_of(c), blue_of(v), s)
    val accept2 = l_cons(blend_stmt(c, v, s, pack(sr, sg, sb)), accept)
  in
    if rejected < 16 then let
      val i = rand_below(3)
      val br = (if i = 0 then bumped(sr) else sr): Int
      val bg = (if i = 1 then bumped(sg) else sg): Int
      val bb = (if i = 2 then bumped(sb) else sb): Int
      val name = s_cat6(s_lit("blend-"), s_hex(c, 6), s_lit("-under-"), s_hex(v, 6), s_lit("-at-"),
        s_cat4(s_int(s), s_lit("-channel"), s_int(i), s_lit("-off-by-one")))
      val () = emit(1, name, s_cat3(head, blend_stmt(c, v, s, pack(br, bg, bb)), s_lit("\n")), s_lit("the contrast table"))
    in blend_go(fuel - 1, head, accept2, rejected + 1) end
    else blend_go(fuel - 1, head, accept2, rejected)
  end

#pub fn gen_blend (): void

implement gen_blend () = let
  val lin = lin_table()
in
  if failed() then ()
  else let
    val head = s_cat4(s_lit("#include \"share/atspre_staload.hats\"\n(* quire BLEND, copied: see solver_fixtures blend *)\n"),
      lin, blend_dataprop(), s_lit("\n"))
    val () = rand_seed(566)
  in blend_go(60, head, 0 - 1, 0) end
end
