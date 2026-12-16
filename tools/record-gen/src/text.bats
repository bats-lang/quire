(* text -- a name of the record tables, and the text the generator writes (keyword: record generator) *)

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use builder as B

(* A name read from the tables: its bytes are the first n of the array (record generator) *)
#pub datavtype text =
  | {l:agz}{c:pos}{n:nat | n <= c; n <= 1048576} Text of ($A.arr(byte, l, c), int n)

#pub fun text_free (t: text): void

(* A text of no bytes (record generator) *)
#pub fun text_empty (): text

#pub fun text_copy (t: !text): text

(* Whether two texts hold the same bytes (record generator) *)
#pub fun text_eq (first: !text, second: !text): bool

(* Whether the text holds the bytes of the literal s (record generator) *)
#pub fun text_is {sn:nat} (t: !text, s: string sn): bool

#pub fun text_len (t: !text): [n:nat] int n

(* Prints the text's bytes (record generator) *)
#pub fun text_print (t: !text): void

(* first when the test holds, else second (record generator) *)
#pub fn choose {a,b:nat} (test: bool, first: string a, second: string b): [n:nat] string n

(* Appends s (record generator) *)
#pub fun put {sn:nat} (r: !$B.sized_rope, s: string sn): void

(* Appends the decimal digits of a number of at least 0 (record generator) *)
#pub fun put_nat {v:nat} (r: !$B.sized_rope, v: int v): void

(* Appends the text as it is, in upper case, in lower case, or with its first letter in upper case (record generator) *)
#pub fun put_text (r: !$B.sized_rope, t: !text): void

#pub fun put_upper (r: !$B.sized_rope, t: !text): void

#pub fun put_lower (r: !$B.sized_rope, t: !text): void

#pub fun put_capital (r: !$B.sized_rope, t: !text): void

implement text_free (t) =
  case+ t of
  | ~Text(a, _) => $A.free<byte>(a)

implement text_empty () = Text($A.alloc<byte>(1), 0)

fun _copy_bytes {l,m:agz}{c,d:pos}{n:nat | n <= c; n <= d}{i:nat | i <= n} .<n - i>.
  (src: !$A.arr(byte, l, c), dst: !$A.arr(byte, m, d), n: int n, i: int i): void =
  if i >= n then ()
  else let
    val () = $A.set<byte>(dst, i, $A.get<byte>(src, i))
  in _copy_bytes(src, dst, n, i + 1) end

implement text_copy (t) =
  case+ t of
  | Text(a, n) =>
    if n > 0 then let
      val copy = $A.alloc<byte>(n)
      val () = _copy_bytes(a, copy, n, 0)
    in Text(copy, n) end
    else text_empty()

fun _same_bytes {l,m:agz}{c,d:pos}{n:nat | n <= c; n <= d}{i:nat | i <= n} .<n - i>.
  (first: !$A.arr(byte, l, c), second: !$A.arr(byte, m, d), n: int n, i: int i): bool =
  if i >= n then true
  else if byte2int0($A.get<byte>(first, i)) <> byte2int0($A.get<byte>(second, i)) then false
  else _same_bytes(first, second, n, i + 1)

implement text_eq (first, second) =
  case+ first of
  | Text(a, n) =>
    (case+ second of
     | Text(b, m) => if n = m then _same_bytes(a, b, n, 0) else false)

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

implement text_len (t) =
  case+ t of
  | Text(_, n) => n

implement choose (test, first, second) = if test then first else second

implement put (r, s) = $B.sized_rope_bput(r, s)

fun _put_nat {v:nat} .<v>. (r: !$B.sized_rope, v: int v): void =
  if v >= 10 then let
    val () = _put_nat(r, v / 10)
  in $B.sized_rope_put(r, 48 + nmod(v, 10)) end
  else $B.sized_rope_put(r, 48 + v)

implement put_nat (r, v) = _put_nat(r, v)

(* How a byte is written: 0 as it is, 1 in upper case, 2 in lower case (record generator) *)
fn _cased {v:nat | v < 256} (v: int v, casing: int): [w:nat | w < 256] int w =
  if casing = 1 then (if v >= 97 then (if v <= 122 then v - 32 else v) else v)
  else if casing = 2 then (if v >= 65 then (if v <= 90 then v + 32 else v) else v)
  else v

(* The bytes from i, the first in first_casing and the others in casing (record generator) *)
fun _put_bytes {l:agz}{c:pos}{n:nat | n <= c}{i:nat | i <= n} .<n - i>.
  (r: !$B.sized_rope, a: !$A.arr(byte, l, c), n: int n, i: int i, first_casing: int, casing: int): void =
  if i >= n then ()
  else let
    val v = $AR.low_byte(byte2int0($A.get<byte>(a, i)))
    val () = $B.sized_rope_put(r, _cased(v, if i = 0 then first_casing else casing))
  in _put_bytes(r, a, n, i + 1, first_casing, casing) end

fn _put_cased (r: !$B.sized_rope, t: !text, first_casing: int, casing: int): void =
  case+ t of
  | Text(a, n) => _put_bytes(r, a, n, 0, first_casing, casing)

implement put_text (r, t) = _put_cased(r, t, 0, 0)

implement put_upper (r, t) = _put_cased(r, t, 1, 1)

implement put_lower (r, t) = _put_cased(r, t, 2, 2)

implement put_capital (r, t) = _put_cased(r, t, 1, 0)

(* The bytes of the text as a list: cons(b, cons(b, nil)) (record generator) *)
#pub fun put_byte_list {cn,nn:nat} (r: !$B.sized_rope, t: !text, opener: string cn, ending: string nn): void

fun _put_byte_list {l:agz}{c:pos}{n:nat | n <= c}{i:nat | i <= n}{cn,nn:nat} .<n - i>.
  (r: !$B.sized_rope, a: !$A.arr(byte, l, c), n: int n, i: int i, opener: string cn, ending: string nn): void =
  if i >= n then put(r, ending)
  else let
    val () = put(r, opener)
    val () = put(r, "(")
    val () = put_nat(r, $AR.low_byte(byte2int0($A.get<byte>(a, i))))
    val () = put(r, ", ")
    val () = _put_byte_list(r, a, n, i + 1, opener, ending)
  in put(r, ")") end

implement put_byte_list (r, t, opener, ending) =
  case+ t of
  | Text(a, n) => _put_byte_list(r, a, n, 0, opener, ending)

fun _print_bytes {l:agz}{c:pos}{n:nat | n <= c}{i:nat | i <= n} .<n - i>.
  (a: !$A.arr(byte, l, c), n: int n, i: int i): void =
  if i >= n then ()
  else let
    val () = print_char(int2char0(byte2int0($A.get<byte>(a, i))))
  in _print_bytes(a, n, i + 1) end

implement text_print (t) =
  case+ t of
  | Text(a, n) => _print_bytes(a, n, 0)
