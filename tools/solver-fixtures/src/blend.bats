(* blend: the reading ruler's veil fixtures (accept/blend-boundaries.dats, reject/blend-*.dats), solver_fixtures blend of quire#594.

   quire's BLEND (src/palette.bats, the rounding of (c * (100 - strength) + v * strength) / 100, a colour under a veil
   of the page's ground v) at the exact value (accepted) and one more or less (rejected). The LIN table is the one of
   accept/contrast-boundaries.dats (the contrast generator). *)

#include "share/atspre_staload.hats"

#use result as R

staload "text.sats"
staload "random.sats"
staload "emit.sats"
staload "colour.sats"

fn blend_dataprop (): Int =
  text_join(text_literal("\n"),
  list_vt_cons(text_literal("dataprop BLEND(int, int, int, int) ="),
  list_vt_cons(text_literal("  | {r,g,b,vr,vg,vb,blended_r,blended_g,blended_b:nat | r < 256; g < 256; b < 256; vr < 256; vg < 256; vb < 256}{strength:nat | strength <= 100}"),
  list_vt_cons(text_literal("    {rl,rh,gl,gh,bl,bh,vrl,vrh,vgl,vgh,vbl,vbh,srl,srh,sgl,sgh,sbl,sbh:int |"),
  list_vt_cons(text_literal("     100 * blended_r <= r * (100 - strength) + vr * strength + 50; r * (100 - strength) + vr * strength + 50 < 100 * blended_r + 100;"),
  list_vt_cons(text_literal("     100 * blended_g <= g * (100 - strength) + vg * strength + 50; g * (100 - strength) + vg * strength + 50 < 100 * blended_g + 100;"),
  list_vt_cons(text_literal("     100 * blended_b <= b * (100 - strength) + vb * strength + 50; b * (100 - strength) + vb * strength + 50 < 100 * blended_b + 100}"),
  list_vt_cons(text_literal("    BLENDc(r * 65536 + g * 256 + b, vr * 65536 + vg * 256 + vb, strength, blended_r * 65536 + blended_g * 256 + blended_b) of"),
  list_vt_cons(text_literal("      (LIN(r, rl, rh), LIN(g, gl, gh), LIN(b, bl, bh),"),
  list_vt_cons(text_literal("       LIN(vr, vrl, vrh), LIN(vg, vgl, vgh), LIN(vb, vbl, vbh),"),
  list_vt_cons(text_literal("       LIN(blended_r, srl, srh), LIN(blended_g, sgl, sgh), LIN(blended_b, sbl, sbh))"),
  list_vt_cons(text_literal(""), list_vt_nil()))))))))))))

fn blend_stmt (colour: Int, veil: Int, strength: Int, blended_colour: Int): Int =
  text_concat6(text_literal("prval _ : BLEND("), text_of_int(colour), text_literal(", "), text_of_int(veil), text_literal(", "),
    text_concat6(text_of_int(strength), text_literal(", "), text_of_int(blended_colour), text_literal(") = BLENDc("),
      text_concat5(lin_terms(colour), text_literal(", "), lin_terms(veil), text_literal(", "), lin_terms(blended_colour)), text_literal(")")))

fn blended (channel: Int, veil_channel: Int, strength: Int): Int = (channel * (100 - strength) + veil_channel * strength + 50) / 100

fun blend_go {fuel:nat} .<fuel>. (fuel: int fuel, head: Int, accept: ints, rejected: Int): void =
  if fuel <= 0 then
    emit(Accept(), text_literal("blend-boundaries"), text_concat3(head, text_join(text_literal("\n"), list_vt_reverse<Int>(accept)), text_literal("\n")), text_literal("the contrast table"))
  else let
    val colour = random_below(16777216)
    val veil = random_below(16777216)
    val strength = strength_pick(random_below(8))
    val blended_red = blended(red_of(colour), red_of(veil), strength)
    val blended_green = blended(green_of(colour), green_of(veil), strength)
    val blended_blue = blended(blue_of(colour), blue_of(veil), strength)
    val accepted = list_vt_cons(blend_stmt(colour, veil, strength, pack(blended_red, blended_green, blended_blue)), accept)
  in
    if rejected < 16 then let
      val channel_index = random_below(3)
      val bumped_red = (if channel_index = 0 then bumped(blended_red) else blended_red): Int
      val bumped_green = (if channel_index = 1 then bumped(blended_green) else blended_green): Int
      val bumped_blue = (if channel_index = 2 then bumped(blended_blue) else blended_blue): Int
      val name = text_concat6(text_literal("blend-"), text_hex(colour, 6), text_literal("-under-"), text_hex(veil, 6), text_literal("-at-"),
        text_concat4(text_of_int(strength), text_literal("-channel"), text_of_int(channel_index), text_literal("-off-by-one")))
      val () = emit(Reject(), name, text_concat3(head, blend_stmt(colour, veil, strength, pack(bumped_red, bumped_green, bumped_blue)), text_literal("\n")), text_literal("the contrast table"))
    in blend_go(fuel - 1, head, accepted, rejected + 1) end
    else blend_go(fuel - 1, head, accepted, rejected)
  end

#pub fn generate_blend (): void

implement generate_blend () =
  (case+ lin_table() of
  | ~$R.none() => ()
  | ~$R.some(lin) => let
      val head = text_concat4(text_literal("#include \"share/atspre_staload.hats\"\n(* quire BLEND, copied: see solver_fixtures blend *)\n"),
        lin, blend_dataprop(), text_literal("\n"))
      val () = random_seed(566)
    in blend_go(60, head, list_vt_nil(), 0) end)
