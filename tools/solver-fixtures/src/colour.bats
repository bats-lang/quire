(* colour: a colour as a number of three channels, and the terms of the fixtures that name them *)

#include "share/atspre_staload.hats"

#use result as R

staload "text.sats"
staload "io.sats"
staload "emit.sats"

#pub fn red_of (colour: Int): Int

implement red_of (colour) = colour / 65536

#pub fn green_of (colour: Int): Int

implement green_of (colour) = modulo(colour / 256, 256)

#pub fn blue_of (colour: Int): Int

implement blue_of (colour) = modulo(colour, 256)

(* LIN_xx() of a channel *)
#pub fn lin_term (level: Int): Int

implement lin_term (level) = text_concat3(text_literal("LIN_"), text_hex(level, 2), text_literal("()"))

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
#pub fn lin_terms (colour: Int): Int

implement lin_terms (colour) =
  text_concat5(lin_term(red_of(colour)), text_literal(", "), lin_term(green_of(colour)), text_literal(", "), lin_term(blue_of(colour)))

(* The LIN table of accept/contrast-boundaries.dats (what contrast writes), from `dataprop LIN` to `dataprop LUM` *)
#pub fn lin_table (): $R.option(Int)

implement lin_table () =
  (case+ io_read(text_concat2(emit_root(), text_literal("/tests/static/solver/accept/contrast-boundaries.dats"))) of
  | ~$R.err(why) => let val () = io_say(text_literal("the contrast table cannot be read"), text_literal("accept/contrast-boundaries.dats"), why) in $R.none() end
  | ~$R.ok(contrast) =>
    (case+ text_find_literal(contrast, "dataprop LIN", 0) of
    | ~$R.none() => let val () = fatal("accept/contrast-boundaries.dats has no LIN table") in $R.none() end
    | ~$R.some(table_start) =>
      (case+ text_find_literal(contrast, "dataprop LUM", 0) of
      | ~$R.none() => let val () = fatal("accept/contrast-boundaries.dats has no LIN table") in $R.none() end
      | ~$R.some(table_end) => $R.some(text_sub(contrast, table_start, table_end)))))

val g_low = arrayref_make_elt<Int>(i2sz(256), 0)
val g_high = arrayref_make_elt<Int>(i2sz(256), 0)

fn table_get (table: arrayref(Int, 256), i: Int): Int = if i < 0 then 0 else if i >= 256 then 0 else table[i]

fn table_set (table: arrayref(Int, 256), i: Int, value: Int): void = if i < 0 then () else if i >= 256 then () else table[i] := value

fn is_hex (byte: Int): bool = (byte >= 48 && byte <= 57) || (byte >= 97 && byte <= 102)

(* The end of the digits that start at position (position itself when there are none), and their value *)
fun digits_go {fuel:nat} .<fuel>. (fuel: int fuel, text: Int, position: Int, number: Int): @(Int, Int) =
  if fuel <= 0 then @(position, number)
  else if is_digit(at(text, position)) then digits_go(fuel - 1, text, position + 1, number * 10 + (at(text, position) - 48))
  else @(position, number)

fn number_at (text: Int, position: Int): @(Int, Int) = digits_go(10, text, position, 0)

(* The end of `| LIN_xx(level, low, high)` at position, which the pattern `\| LIN_([0-9a-f]{2})\((\d+), (\d+), (\d+)\)` would match, if there is one *)
fn lin_entry (text: Int, position: Int): $R.option(Int) =
  if ~(text_starts_literal(text, position, "| LIN_")) then $R.none()
  else if ~(is_hex(at(text, position + 6)) && is_hex(at(text, position + 7)) && at(text, position + 8) = 40) then $R.none()
  else let
    val @(level_end, level) = number_at(text, position + 9)
  in
    if level_end = position + 9 || ~(text_starts_literal(text, level_end, ", ")) then $R.none()
    else let
      val @(low_end, low) = number_at(text, level_end + 2)
    in
      if low_end = level_end + 2 || ~(text_starts_literal(text, low_end, ", ")) then $R.none()
      else let
        val @(high_end, high) = number_at(text, low_end + 2)
      in
        if high_end = low_end + 2 || at(text, high_end) <> 41 then $R.none()
        else let
          val () = table_set(g_low, level, low)
          val () = table_set(g_high, level, high)
        in $R.some(high_end + 1) end
      end
    end
  end

(* The lines `  | LIN_xx(level, low, high)` of the entries in the text, in order (reversed) *)
fun lin_scan {fuel:nat} .<fuel>. (fuel: int fuel, text: Int, from: Int, lines: ints): ints =
  if fuel <= 0 then lines
  else
    (case+ text_find_literal(text, "| LIN_", from) of
    | ~$R.none() => lines
    | ~$R.some(found) =>
      (case+ lin_entry(text, found) of
      | ~$R.none() => lin_scan(fuel - 1, text, found + 1, lines)
      | ~$R.some(stop) => lin_scan(fuel - 1, text, stop, list_vt_cons(text_concat2(text_literal("  "), text_sub(text, found, stop)), lines))))

#pub fn lin_low (level: Int): Int

implement lin_low (level) = table_get(g_low, level)

#pub fn lin_high (level: Int): Int

implement lin_high (level) = table_get(g_high, level)

(* Reads the entries of the text into the table; the lines `  | LIN_xx(level, low, high)` of them in order (reversed) *)
#pub fn lin_read (module_text: Int): ints

implement lin_read (module_text) = lin_scan(4096, module_text, 0, list_vt_nil())
