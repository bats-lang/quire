(* colour: a colour as a number of three channels, and the terms of the fixtures that name them *)

#include "share/atspre_staload.hats"

staload "text.sats"
staload "io.sats"
staload "emit.sats"

#pub fn red_of (c: Int): Int

implement red_of (c) = c / 65536

#pub fn green_of (c: Int): Int

implement green_of (c) = modi(c / 256, 256)

#pub fn blue_of (c: Int): Int

implement blue_of (c) = modi(c, 256)

(* LIN_xx() of a channel *)
#pub fn lin_term (v: Int): Int

implement lin_term (v) = s_cat3(s_lit("LIN_"), s_hex(v, 2), s_lit("()"))

(* One of 0, 10, 25, 33, 50, 70, 90, 100, by its position *)
#pub fn strength_pick (i: Int): Int

implement strength_pick (i) =
  if i = 0 then 0 else if i = 1 then 10 else if i = 2 then 25 else if i = 3 then 33
  else if i = 4 then 50 else if i = 5 then 70 else if i = 6 then 90 else 100

(* red * 65536 + green * 256 + blue *)
#pub fn pack (r: Int, g: Int, b: Int): Int

implement pack (r, g, b) = r * 65536 + g * 256 + b

(* The channel one off (one more, but one less at 255), as the reject fixtures claim it *)
#pub fn bumped (x: Int): Int

implement bumped (x) = if x < 255 then x + 1 else x - 1

(* Three terms, a colour's channels: LIN_rr(), LIN_gg(), LIN_bb() *)
#pub fn lins3 (c: Int): Int

implement lins3 (c) =
  s_cat5(lin_term(red_of(c)), s_lit(", "), lin_term(green_of(c)), s_lit(", "), lin_term(blue_of(c)))

(* Two texts on two lines *)
#pub fn nl (a: Int, b: Int): Int

implement nl (a, b) = s_cat3(a, s_lit("\n"), b)

(* The LIN table of accept/contrast-boundaries.dats (what contrast writes), from `dataprop LIN` to `dataprop LUM`;
   0 when the file is not there *)
#pub fn lin_table (): Int

implement lin_table () = let
  val contrast = io_read(s_cat2(emit_root(), s_lit("/tests/static/solver/accept/contrast-boundaries.dats")))
in
  if contrast < 0 then let val () = fatal("accept/contrast-boundaries.dats is not there") in 0 end
  else let
    val a = s_find_lit(contrast, "dataprop LIN", 0)
    val b = s_find_lit(contrast, "dataprop LUM", 0)
  in
    if a < 0 || b < 0 then let val () = fatal("accept/contrast-boundaries.dats has no LIN table") in 0 end
    else s_sub(contrast, a, b)
  end
end

(* The LIN entries of a text (css's contrast.bats, or a fixture): `| LIN_xx(v, lo, hi)` *)
val g_lo = arrayref_make_elt<Int>(i2sz(256), 0)
val g_hi = arrayref_make_elt<Int>(i2sz(256), 0)
val g_count = ref<Int>(0)

fn tget (a: arrayref(Int, 256), i: Int): Int = if i < 0 then 0 else if i >= 256 then 0 else a[i]

fn tset (a: arrayref(Int, 256), i: Int, v: Int): void = if i < 0 then () else if i >= 256 then () else a[i] := v

fn is_hex (c: Int): bool = (c >= 48 && c <= 57) || (c >= 97 && c <= 102)

(* The end of the digits that start at p (p itself when there are none), and their value in g_value *)
val g_value = ref<Int>(0)

fun digits_go {f:nat} .<f>. (fuel: int f, s: Int, p: Int, v: Int): Int =
  if fuel <= 0 then p
  else if is_digit(at(s, p)) then let
    val () = (!g_value := v * 10 + (at(s, p) - 48))
  in digits_go(fuel - 1, s, p + 1, v * 10 + (at(s, p) - 48)) end
  else p

fn number_at (s: Int, p: Int): Int = let
  val () = (!g_value := 0)
in digits_go(10, s, p, 0) end

(* The end of `| LIN_xx(v, lo, hi)` at p, which the pattern `\| LIN_([0-9a-f]{2})\((\d+), (\d+), (\d+)\)` would match, else -1 *)
fn lin_entry (s: Int, p: Int): Int =
  if ~(s_starts_lit(s, p, "| LIN_")) then 0 - 1
  else if ~(is_hex(at(s, p + 6)) && is_hex(at(s, p + 7)) && at(s, p + 8) = 40) then 0 - 1
  else let
    val e1 = number_at(s, p + 9)
  in
    if e1 = p + 9 || ~(s_starts_lit(s, e1, ", ")) then 0 - 1
    else let
      val v = !g_value
      val e2 = number_at(s, e1 + 2)
    in
      if e2 = e1 + 2 || ~(s_starts_lit(s, e2, ", ")) then 0 - 1
      else let
        val lo = !g_value
        val e3 = number_at(s, e2 + 2)
      in
        if e3 = e2 + 2 || at(s, e3) <> 41 then 0 - 1
        else let
          val hi = !g_value
          val () = tset(g_lo, v, lo)
          val () = tset(g_hi, v, hi)
        in e3 + 1 end
      end
    end
  end

(* The lines `  | LIN_xx(v, lo, hi)` of the entries in the text, in order (reversed), and their number in g_count *)
fun lin_scan {f:nat} .<f>. (fuel: int f, s: Int, from: Int, lines: Int): Int =
  if fuel <= 0 then lines
  else let
    val at0 = s_find_lit(s, "| LIN_", from)
  in
    if at0 < 0 then lines
    else let
      val e = lin_entry(s, at0)
    in
      if e < 0 then lin_scan(fuel - 1, s, at0 + 1, lines)
      else let
        val () = (!g_count := !g_count + 1)
      in lin_scan(fuel - 1, s, e, l_cons(s_cat2(s_lit("  "), s_sub(s, at0, e)), lines)) end
    end
  end


#pub fn lin_low (v: Int): Int

implement lin_low (v) = tget(g_lo, v)

#pub fn lin_high (v: Int): Int

implement lin_high (v) = tget(g_hi, v)

(* Reads the entries of the text into the table; the lines `  | LIN_xx(v, lo, hi)` of them in order (reversed) *)
#pub fn lin_read (src: Int): Int

implement lin_read (src) = let
  val () = (!g_count := 0)
in lin_scan(4096, src, 0, 0 - 1) end

#pub fn lin_count (): Int

implement lin_count () = !g_count
