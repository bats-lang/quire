(* shade: the page-turn shade fixtures (accept/shade-boundaries.dats, reject/shade-*.dats), solver_fixtures shade of quire#594.

   quire's SHADE (src/palette.bats, the rounding of r * (100 - strength) / 100) at the exact value (accepted) and
   one more or less (rejected). The LIN table is the one of accept/contrast-boundaries.dats (the contrast generator). *)

#include "share/atspre_staload.hats"

#use result as R

staload "text.sats"
staload "io.sats"
staload "random.sats"
staload "emit.sats"
staload "colour.sats"

fn shade_dataprop (): Int =
  text_join(text_literal("\n"), list_vt_cons(text_literal("dataprop SHADE(int, int, int) ="),
    list_vt_cons(text_literal("  | {r,g,b,shaded_r,shaded_g,shaded_b:nat | r < 256; g < 256; b < 256}{strength:nat | strength <= 100}"),
    list_vt_cons(text_literal("    {rl,rh,gl,gh,bl,bh,srl,srh,sgl,sgh,sbl,sbh:int |"),
    list_vt_cons(text_literal("     100 * shaded_r <= r * (100 - strength) + 50; r * (100 - strength) + 50 < 100 * shaded_r + 100;"),
    list_vt_cons(text_literal("     100 * shaded_g <= g * (100 - strength) + 50; g * (100 - strength) + 50 < 100 * shaded_g + 100;"),
    list_vt_cons(text_literal("     100 * shaded_b <= b * (100 - strength) + 50; b * (100 - strength) + 50 < 100 * shaded_b + 100}"),
    list_vt_cons(text_literal("    SHADEc(r * 65536 + g * 256 + b, strength, shaded_r * 65536 + shaded_g * 256 + shaded_b) of"),
    list_vt_cons(text_literal("      (LIN(r, rl, rh), LIN(g, gl, gh), LIN(b, bl, bh),"),
    list_vt_cons(text_literal("       LIN(shaded_r, srl, srh), LIN(shaded_g, sgl, sgh), LIN(shaded_b, sbl, sbh))"),
    list_vt_cons(text_literal(""), list_vt_nil())))))))))))

fn shade_stmt (colour: Int, strength: Int, shaded_colour: Int): Int =
  text_concat6(text_literal("prval _ : SHADE("), text_of_int(colour), text_literal(", "), text_of_int(strength), text_literal(", "),
    text_concat5(text_of_int(shaded_colour), text_literal(") = SHADEc("), text_concat3(lin_terms(colour), text_literal(", "), lin_terms(shaded_colour)), text_literal(")"), text_literal("")))

fn shaded (channel: Int, strength: Int): Int = (channel * (100 - strength) + 50) / 100

(* One round: a colour and a strength, the accepted statement, and (the first 16) the rejected one *)
fun shade_go {fuel:nat} .<fuel>. (fuel: int fuel, head: Int, accept: ints, rejected: Int): void =
  if fuel <= 0 then let
    val lines = text_join(text_literal("\n"), list_vt_reverse<Int>(accept))
  in emit(Accept(), text_literal("shade-boundaries"), text_concat3(head, lines, text_literal("\n")), text_literal("the contrast table")) end
  else let
    val colour = random_below(16777216)
    val strength = strength_pick(random_below(8))
    val red = red_of(colour)
    val green = green_of(colour)
    val blue = blue_of(colour)
    val shaded_red = shaded(red, strength)
    val shaded_green = shaded(green, strength)
    val shaded_blue = shaded(blue, strength)
    val shaded_colour = pack(shaded_red, shaded_green, shaded_blue)
    val accepted = list_vt_cons(shade_stmt(colour, strength, shaded_colour), accept)
  in
    if rejected < 16 then let
      val channel_index = random_below(3)
      val bumped_red = (if channel_index = 0 then bumped(shaded_red) else shaded_red): Int
      val bumped_green = (if channel_index = 1 then bumped(shaded_green) else shaded_green): Int
      val bumped_blue = (if channel_index = 2 then bumped(shaded_blue) else shaded_blue): Int
      val name = text_concat6(text_literal("shade-"), text_hex(colour, 6), text_literal("-at-"), text_of_int(strength), text_literal("-channel"),
        text_concat2(text_of_int(channel_index), text_literal("-off-by-one")))
      val () = emit(Reject(), name, text_concat3(head, shade_stmt(colour, strength, pack(bumped_red, bumped_green, bumped_blue)), text_literal("\n")), text_literal("the contrast table"))
    in shade_go(fuel - 1, head, accepted, rejected + 1) end
    else shade_go(fuel - 1, head, accepted, rejected)
  end

#pub fn generate_shade (): void

implement generate_shade () =
  (case+ lin_table() of
  | ~$R.none() => ()
  | ~$R.some(lin) => let
      val head = text_concat4(text_literal("#include \"share/atspre_staload.hats\"\n(* quire SHADE, copied: see solver_fixtures shade *)\n"),
        lin, shade_dataprop(), text_literal("\n"))
      val () = random_seed(594)
    in shade_go(60, head, list_vt_nil(), 0) end)
