(* shade: the page-turn shade fixtures (accept/shade-boundaries.dats, reject/shade-*.dats), solver_fixtures shade of quire#594.

   quire's SHADE (src/palette.bats, the rounding of r * (100 - strength) / 100) at the exact value (accepted) and
   one more or less (rejected). The LIN table is the one of accept/contrast-boundaries.dats (the contrast generator). *)

#include "share/atspre_staload.hats"

staload "text.sats"
staload "io.sats"
staload "random.sats"
staload "emit.sats"
staload "colour.sats"

fn shade_dataprop (): Int =
  s_join(s_lit("\n"), l_cons(s_lit("dataprop SHADE(int, int, int) ="),
    l_cons(s_lit("  | {r,g,b,shaded_r,shaded_g,shaded_b:nat | r < 256; g < 256; b < 256}{strength:nat | strength <= 100}"),
    l_cons(s_lit("    {rl,rh,gl,gh,bl,bh,srl,srh,sgl,sgh,sbl,sbh:int |"),
    l_cons(s_lit("     100 * shaded_r <= r * (100 - strength) + 50; r * (100 - strength) + 50 < 100 * shaded_r + 100;"),
    l_cons(s_lit("     100 * shaded_g <= g * (100 - strength) + 50; g * (100 - strength) + 50 < 100 * shaded_g + 100;"),
    l_cons(s_lit("     100 * shaded_b <= b * (100 - strength) + 50; b * (100 - strength) + 50 < 100 * shaded_b + 100}"),
    l_cons(s_lit("    SHADEc(r * 65536 + g * 256 + b, strength, shaded_r * 65536 + shaded_g * 256 + shaded_b) of"),
    l_cons(s_lit("      (LIN(r, rl, rh), LIN(g, gl, gh), LIN(b, bl, bh),"),
    l_cons(s_lit("       LIN(shaded_r, srl, srh), LIN(shaded_g, sgl, sgh), LIN(shaded_b, sbl, sbh))"),
    l_cons(s_lit(""), 0 - 1)))))))))))

fn shade_stmt (colour: Int, strength: Int, sc: Int): Int =
  s_cat6(s_lit("prval _ : SHADE("), s_int(colour), s_lit(", "), s_int(strength), s_lit(", "),
    s_cat5(s_int(sc), s_lit(") = SHADEc("), s_cat3(lins3(colour), s_lit(", "), lins3(sc)), s_lit(")"), s_lit("")))

fn shaded (channel: Int, strength: Int): Int = (channel * (100 - strength) + 50) / 100

(* One round: a colour and a strength, the accepted statement, and (the first 16) the rejected one *)
fun shade_go {f:nat} .<f>. (fuel: int f, head: Int, accept: Int, rejected: Int): void =
  if fuel <= 0 then let
    val lines = s_join(s_lit("\n"), l_rev(accept))
  in emit(0, s_lit("shade-boundaries"), s_cat3(head, lines, s_lit("\n")), s_lit("the contrast table")) end
  else let
    val colour = rand_below(16777216)
    val strength = strength_pick(rand_below(8))
    val red = red_of(colour)
    val green = green_of(colour)
    val blue = blue_of(colour)
    val sr = shaded(red, strength)
    val sg = shaded(green, strength)
    val sb = shaded(blue, strength)
    val sc = pack(sr, sg, sb)
    val accept2 = l_cons(shade_stmt(colour, strength, sc), accept)
  in
    if rejected < 16 then let
      val channel_index = rand_below(3)
      val br = (if channel_index = 0 then bumped(sr) else sr): Int
      val bg = (if channel_index = 1 then bumped(sg) else sg): Int
      val bb = (if channel_index = 2 then bumped(sb) else sb): Int
      val name = s_cat6(s_lit("shade-"), s_hex(colour, 6), s_lit("-at-"), s_int(strength), s_lit("-channel"),
        s_cat2(s_int(channel_index), s_lit("-off-by-one")))
      val () = emit(1, name, s_cat3(head, shade_stmt(colour, strength, pack(br, bg, bb)), s_lit("\n")), s_lit("the contrast table"))
    in shade_go(fuel - 1, head, accept2, rejected + 1) end
    else shade_go(fuel - 1, head, accept2, rejected)
  end

#pub fn gen_shade (): void

implement gen_shade () = let
  val lin = lin_table()
in
  if failed() then ()
  else let
    val head = s_cat4(s_lit("#include \"share/atspre_staload.hats\"\n(* quire SHADE, copied: see solver_fixtures shade *)\n"),
      lin, shade_dataprop(), s_lit("\n"))
    val () = rand_seed(594)
  in shade_go(60, head, 0 - 1, 0) end
end
