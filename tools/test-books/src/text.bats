(* text -- a text read from the descriptions, and what the files are written with (keyword: test books) *)

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use builder as B

(* A text of the descriptions: its bytes are the first n of the array (test books) *)
#pub datavtype text =
  | {l:agz}{c:pos}{n:nat | n <= c; n <= 1048576} Text of ($A.arr(byte, l, c), int n)

#pub fun text_free (t: text): void

(* A text of no bytes (test books) *)
#pub fun text_empty (): text

#pub fun text_len (t: !text): [n:nat] int n

(* Whether the text holds the bytes of the literal s (test books) *)
#pub fun text_is {sn:nat} (t: !text, s: string sn): bool

(* The order of two texts as StarDict sorts them, stardict_strcmp: by ASCII letters whatever their case, then by bytes;
   below 0, 0 or above 0 (test books) *)
#pub fun text_order (first: !text, second: !text): int

(* The text of a literal of at most 1000 bytes (test books) *)
#pub fun text_of_string {sn:nat | sn <= 1000} (s: string sn): text

(* Whether the text ends with the literal, an ASCII capital as its small letter (test books) *)
#pub fun text_ends {sn:nat} (t: !text, s: string sn): bool

(* A byte as a hexadecimal digit: its value, or that it is none (test books) *)
#pub datavtype hex_digit =
  | {v:nat | v < 16} HexDigit of (int v)
  | NoHexDigit of ()

(* The digit the byte is, 0-9, a-f or A-F (test books) *)
#pub fun hex_digit_of (c: int): hex_digit

(* Two bytes as a byte's digits, the high one first: its value, or that one of them is no digit (test books) *)
#pub datavtype hex_pair =
  | {v:nat | v < 256} HexPair of (int v)
  | NoHexPair of ()

#pub fun hex_pair_of (high: int, low: int): hex_pair

(* Prints the text (test books) *)
#pub fun text_print (t: !text): void

(* Appends s (test books) *)
#pub fun put {sn:nat} (r: !$B.sized_rope, s: string sn): void

(* Appends the decimal digits of a number of at least 0 (test books) *)
#pub fun put_nat {v:nat} (r: !$B.sized_rope, v: int v): void

(* Appends the text (test books) *)
#pub fun put_text (r: !$B.sized_rope, t: !text): void

(* Appends the low 8 bits of v (test books) *)
#pub fun put_low (r: !$B.sized_rope, v: int): void

(* Appends v as two bytes, the low one first (test books) *)
#pub fun put_u16_little (r: !$B.sized_rope, v: int): void

(* Appends v, of at least 0, as four bytes, the low one first (test books) *)
#pub fun put_u32_little (r: !$B.sized_rope, v: int): void

(* Appends v, of at least 0, as four bytes, the high one first (test books) *)
#pub fun put_u32_big (r: !$B.sized_rope, v: int): void

implement text_free (t) =
  case+ t of
  | ~Text(a, _) => $A.free<byte>(a)

implement text_empty () = Text($A.alloc<byte>(1), 0)

implement hex_digit_of (c) = let
  val c = $AR.low_byte(c)
in
  if c < 48 then NoHexDigit()
  else if c <= 57 then HexDigit(c - 48)
  else if c < 65 then NoHexDigit()
  else if c <= 70 then HexDigit(c - 55)
  else if c < 97 then NoHexDigit()
  else if c <= 102 then HexDigit(c - 87)
  else NoHexDigit()
end

implement hex_pair_of (high, low) =
  case+ hex_digit_of(high) of
  | ~NoHexDigit() => NoHexPair()
  | ~HexDigit(h) =>
    (case+ hex_digit_of(low) of
     | ~NoHexDigit() => NoHexPair()
     | ~HexDigit(l) => HexPair(h * 16 + l))

implement text_len (t) =
  case+ t of
  | Text(_, n) => n

fun _is_literal {l:agz}{c:pos}{n:nat | n <= c}{i:nat | i <= n} .<n - i>.
  (a: !$A.arr(byte, l, c), s: string n, n: int n, i: int i): bool =
  if i >= n then true
  else if byte2int0($A.get<byte>(a, i)) <> $AR.byte_of_char(string_get_at_gint(s, i)) then false
  else _is_literal(a, s, n, i + 1)

implement text_is {sn} (t, s) =
  case+ t of
  | Text(a, n) => let
      val sn = g1u2i(string1_length(s))
    in
      if n = sn then _is_literal(a, s, n, 0) else false
    end

(* A byte, an ASCII capital as its small letter when folded (test books) *)
fn _folded (v: int, folded: bool): int =
  if folded then (if v >= 65 then (if v <= 90 then v + 32 else v) else v) else v

(* The order of the texts from byte i, 0 before it: the first bytes that differ, else the shorter first (test books) *)
fun _order {l,m:agz}{c,d:pos}{n:nat | n <= c}{k:nat | k <= d}{i:nat | i <= n; i <= k} .<n - i>.
  (a: !$A.arr(byte, l, c), n: int n, b: !$A.arr(byte, m, d), k: int k, i: int i, folded: bool): int =
  if i >= n then n - k
  else if i >= k then n - k
  else let
    val x = _folded(byte2int0($A.get<byte>(a, i)), folded)
    val y = _folded(byte2int0($A.get<byte>(b, i)), folded)
  in
    if x <> y then x - y else _order(a, n, b, k, i + 1, folded)
  end

implement text_order (first, second) =
  case+ first of
  | Text(a, n) =>
    (case+ second of
     | Text(b, k) => let
         val by_letters = _order(a, n, b, k, 0, true)
       in
         if by_letters <> 0 then by_letters else _order(a, n, b, k, 0, false)
       end)

implement put (r, s) = $B.sized_rope_bput(r, s)

fun _put_nat {v:nat} .<v>. (r: !$B.sized_rope, v: int v): void =
  if v >= 10 then let
    val () = _put_nat(r, v / 10)
  in $B.sized_rope_put(r, 48 + nmod(v, 10)) end
  else $B.sized_rope_put(r, 48 + v)

implement put_nat (r, v) = _put_nat(r, v)

fun _put_bytes {l:agz}{c:pos}{n:nat | n <= c}{i:nat | i <= n} .<n - i>.
  (r: !$B.sized_rope, a: !$A.arr(byte, l, c), n: int n, i: int i): void =
  if i >= n then ()
  else let
    val () = $B.sized_rope_put(r, $AR.low_byte(byte2int0($A.get<byte>(a, i))))
  in _put_bytes(r, a, n, i + 1) end

implement put_text (r, t) =
  case+ t of
  | Text(a, n) => _put_bytes(r, a, n, 0)

implement put_low (r, v) = $B.sized_rope_put(r, $AR.low_byte(v))

implement put_u16_little (r, v) = let
  val () = put_low(r, v)
in put_low(r, v / 256) end

implement put_u32_little (r, v) = let
  val () = put_u16_little(r, v)
in put_u16_little(r, v / 65536) end

implement put_u32_big (r, v) = let
  val () = put_low(r, v / 16777216)
  val () = put_low(r, v / 65536)
  val () = put_low(r, v / 256)
in put_low(r, v) end

fun _print_bytes {l:agz}{c:pos}{n:nat | n <= c}{i:nat | i <= n} .<n - i>.
  (a: !$A.arr(byte, l, c), n: int n, i: int i): void =
  if i >= n then ()
  else let
    val () = print_char(int2char0(byte2int0($A.get<byte>(a, i))))
  in _print_bytes(a, n, i + 1) end

implement text_print (t) =
  case+ t of
  | Text(a, n) => _print_bytes(a, n, 0)

implement text_of_string (s) = let
  val b = $B.create()
  val () = $B.bput(b, s)
  val @(a, n) = $B.into_arr(b)
in Text(a, n) end

fun _ends_from {l:agz}{c:pos}{n:nat | n <= c}{sn:nat}{i:nat | i <= sn} .<sn - i>.
  (a: !$A.arr(byte, l, c), n: int n, s: string sn, sn: int sn, i: int i): bool =
  if i >= sn then true
  else if n - sn + i < 0 then false
  else if _folded(byte2int0($A.get<byte>(a, n - sn + i)), true) <> _folded($AR.byte_of_char(string_get_at_gint(s, i)), true) then false
  else _ends_from(a, n, s, sn, i + 1)

implement text_ends (t, s) =
  case+ t of
  | Text(a, n) => let
      val sn = g1u2i(string1_length(s))
    in if sn > n then false else _ends_from(a, n, s, sn, 0) end
