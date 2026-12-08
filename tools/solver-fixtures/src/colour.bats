(* colour: a colour as a number of three channels, and the terms of the fixtures that name them *)

#include "share/atspre_staload.hats"

staload "text.sats"
staload "io.sats"
staload "emit.sats"

#pub fn red_of (colour: Int): Int

implement red_of (colour) = colour / 65536

#pub fn green_of (colour: Int): Int

implement green_of (colour) = modi(colour / 256, 256)

#pub fn blue_of (colour: Int): Int

implement blue_of (colour) = modi(colour, 256)

(* LIN_xx() of a channel *)
#pub fn lin_term (level: Int): Int

implement lin_term (level) = s_cat3(s_lit("LIN_"), s_hex(level, 2), s_lit("()"))

(* One of 0, 10, 25, 33, 50, 70, 90, 100, by its position *)
#pub fn strength_pick (i: Int): Int

implement strength_pick (i) =
  if i = 0 then 0 else if i = 1 then 10 else if i = 2 then 25 else if i = 3 then 33
  else if i = 4 then 50 else if i = 5 then 70 else if i = 6 then 90 else 100

(* red * 65536 + green * 256 + blue *)
#pub fn pack (red: Int, green: Int, blue: Int): Int

implement pack (red, green, blue) = red * 65536 + green * 256 + blue

(* The channel one off (one more, but one less at 255), as the reject fixtures claim it *)
#pub fn bumped (channel: Int): Int

implement bumped (channel) = if channel < 255 then channel + 1 else channel - 1

(* Three terms, a colour's channels: LIN_rr(), LIN_gg(), LIN_bb() *)
#pub fn lins3 (colour: Int): Int

implement lins3 (colour) =
  s_cat5(lin_term(red_of(colour)), s_lit(", "), lin_term(green_of(colour)), s_lit(", "), lin_term(blue_of(colour)))

(* Two texts on two lines *)
#pub fn nl (first: Int, second: Int): Int

implement nl (first, second) = s_cat3(first, s_lit("\n"), second)

(* The LIN table of accept/contrast-boundaries.dats (what contrast writes), from `dataprop LIN` to `dataprop LUM`;
   0 when the file is not there *)
#pub fn lin_table (): Int

implement lin_table () = let
  val contrast = io_read(s_cat2(emit_root(), s_lit("/tests/static/solver/accept/contrast-boundaries.dats")))
in
  if contrast < 0 then let val () = fatal("accept/contrast-boundaries.dats is not there") in 0 end
  else let
    val table_start = s_find_lit(contrast, "dataprop LIN", 0)
    val table_end = s_find_lit(contrast, "dataprop LUM", 0)
  in
    if table_start < 0 || table_end < 0 then let val () = fatal("accept/contrast-boundaries.dats has no LIN table") in 0 end
    else s_sub(contrast, table_start, table_end)
  end
end

(* The LIN entries of a text (css's contrast.bats, or a fixture): `| LIN_xx(v, lo, hi)` *)
val g_lo = arrayref_make_elt<Int>(i2sz(256), 0)
val g_hi = arrayref_make_elt<Int>(i2sz(256), 0)
val g_count = ref<Int>(0)

fn tget (table: arrayref(Int, 256), i: Int): Int = if i < 0 then 0 else if i >= 256 then 0 else table[i]

fn tset (table: arrayref(Int, 256), i: Int, value: Int): void = if i < 0 then () else if i >= 256 then () else table[i] := value

fn is_hex (byte: Int): bool = (byte >= 48 && byte <= 57) || (byte >= 97 && byte <= 102)

(* The end of the digits that start at pos (pos itself when there are none), and their value in g_value *)
val g_value = ref<Int>(0)

fun digits_go {f:nat} .<f>. (fuel: int f, text: Int, pos: Int, number: Int): Int =
  if fuel <= 0 then pos
  else if is_digit(at(text, pos)) then let
    val () = (!g_value := number * 10 + (at(text, pos) - 48))
  in digits_go(fuel - 1, text, pos + 1, number * 10 + (at(text, pos) - 48)) end
  else pos

fn number_at (text: Int, pos: Int): Int = let
  val () = (!g_value := 0)
in digits_go(10, text, pos, 0) end

(* The end of `| LIN_xx(v, lo, hi)` at pos, which the pattern `\| LIN_([0-9a-f]{2})\((\d+), (\d+), (\d+)\)` would match, else -1 *)
fn lin_entry (text: Int, pos: Int): Int =
  if ~(s_starts_lit(text, pos, "| LIN_")) then 0 - 1
  else if ~(is_hex(at(text, pos + 6)) && is_hex(at(text, pos + 7)) && at(text, pos + 8) = 40) then 0 - 1
  else let
    val e1 = number_at(text, pos + 9)
  in
    if e1 = pos + 9 || ~(s_starts_lit(text, e1, ", ")) then 0 - 1
    else let
      val level = !g_value
      val e2 = number_at(text, e1 + 2)
    in
      if e2 = e1 + 2 || ~(s_starts_lit(text, e2, ", ")) then 0 - 1
      else let
        val lo = !g_value
        val e3 = number_at(text, e2 + 2)
      in
        if e3 = e2 + 2 || at(text, e3) <> 41 then 0 - 1
        else let
          val hi = !g_value
          val () = tset(g_lo, level, lo)
          val () = tset(g_hi, level, hi)
        in e3 + 1 end
      end
    end
  end

(* The lines `  | LIN_xx(v, lo, hi)` of the entries in the text, in order (reversed), and their number in g_count *)
fun lin_scan {f:nat} .<f>. (fuel: int f, text: Int, from: Int, lines: Int): Int =
  if fuel <= 0 then lines
  else let
    val at0 = s_find_lit(text, "| LIN_", from)
  in
    if at0 < 0 then lines
    else let
      val stop = lin_entry(text, at0)
    in
      if stop < 0 then lin_scan(fuel - 1, text, at0 + 1, lines)
      else let
        val () = (!g_count := !g_count + 1)
      in lin_scan(fuel - 1, text, stop, l_cons(s_cat2(s_lit("  "), s_sub(text, at0, stop)), lines)) end
    end
  end


#pub fn lin_low (level: Int): Int

implement lin_low (level) = tget(g_lo, level)

#pub fn lin_high (level: Int): Int

implement lin_high (level) = tget(g_hi, level)

(* Reads the entries of the text into the table; the lines `  | LIN_xx(v, lo, hi)` of them in order (reversed) *)
#pub fn lin_read (src: Int): Int

implement lin_read (src) = let
  val () = (!g_count := 0)
in lin_scan(4096, src, 0, 0 - 1) end

#pub fn lin_count (): Int

implement lin_count () = !g_count
