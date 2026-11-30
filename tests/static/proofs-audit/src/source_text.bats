#target native

#include "share/atspre_staload.hats"

#use array as A

(* The text of the proofs audit (quire#1208, keyword: proofs audit; the audit the python audit this replaced (quire#1208) was).
   Every text is an array of 1048576 bytes whose first n are the text: a source larger than that is
   refused as its own case, never read cut (the bound is the array package's largest allocation).
   A read outside [0, n) answers 0, so a scan needs no test of its own at the ends. *)

#pub fn byte_in {l:agz}{n:nat | n <= 1048576}{i:int}
  (a: !$A.arr(byte, l, 1048576), n: int n, i: int i): int

implement byte_in (a, n, i) =
  if i < 0 then 0
  else if i >= n then 0
  else byte2int0($A.get<byte>(a, i))

(* Python's str.isspace on ASCII: the space, \t \n \v \f \r and the separators 28 to 31 *)
#pub fn is_space (c: int): bool

implement is_space (c) = c = 32 || (c >= 9 && c <= 13) || (c >= 28 && c <= 31)

#pub fn is_digit (c: int): bool

implement is_digit (c) = c >= 48 && c <= 57

#pub fn is_hex (c: int): bool

implement is_hex (c) = (c >= 48 && c <= 57) || (c >= 65 && c <= 70) || (c >= 97 && c <= 102)

#pub fn is_upper (c: int): bool

implement is_upper (c) = c >= 65 && c <= 90

(* A letter or digit or `_`, as regex \w; a byte of 128 or more is a letter of a non-ASCII character *)
#pub fn is_word (c: int): bool

implement is_word (c) =
  (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c = 95 || c >= 128

(* [\w']: what the audit takes for the name of an operand *)
#pub fn is_name (c: int): bool

implement is_name (c) = is_word(c) || c = 39

(* A byte that continues a UTF-8 character: a blanked character is one space, not one for each byte *)
#pub fn is_continuation (c: int): bool

implement is_continuation (c) = c >= 128 && c < 192

(* ============================================================
   Comparing
   ============================================================ *)

(* a[p, ...) holds the bytes of s *)
fun text_at_loop {l:agz}{n:nat | n <= 1048576}{p:int}{sl:nat}{i:nat | i <= sl} .<sl - i>.
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, s: string sl, slen: int sl, i: int i): bool =
  if i >= slen then true
  else if p + i < 0 then false
  else if p + i >= n then false
  else if byte_in(a, n, p + i) = char2int0(string_get_at(s, i)) then text_at_loop(a, n, p, s, slen, i + 1)
  else false

#pub fn text_at {l:agz}{n:nat | n <= 1048576}{p:int}{sl:nat}
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, s: string sl): bool

implement text_at (a, n, p, s) = text_at_loop(a, n, p, s, g1u2i(string1_length(s)), 0)

(* a[p, p + k) and b[q, q + k) are the same bytes *)
fun same_loop {la,lb:agz}{na,nb:nat | na <= 1048576; nb <= 1048576}{p,q:int}{k:nat}{i:nat | i <= k} .<k - i>.
  (a: !$A.arr(byte, la, 1048576), na: int na, p: int p, b: !$A.arr(byte, lb, 1048576), nb: int nb, q: int q, k: int k, i: int i): bool =
  if i >= k then true
  else if byte_in(a, na, p + i) = byte_in(b, nb, q + i) then same_loop(a, na, p, b, nb, q, k, i + 1)
  else false

#pub fn same_bytes {la,lb:agz}{na,nb:nat | na <= 1048576; nb <= 1048576}{p,q,k:int}
  (a: !$A.arr(byte, la, 1048576), na: int na, p: int p, b: !$A.arr(byte, lb, 1048576), nb: int nb, q: int q, k: int k): bool

implement same_bytes (a, na, p, b, nb, q, k) =
  if k < 0 then false
  else if p < 0 then false
  else if q < 0 then false
  else if p + k > na then false
  else if q + k > nb then false
  else same_loop(a, na, p, b, nb, q, k, 0)

(* The order of a[p, p + k) and b[q, q + j) bytewise (UTF-8 bytes order as the characters do): -1, 0 or 1 *)
fun order_loop {la,lb:agz}{na,nb:nat | na <= 1048576; nb <= 1048576}{p,q:int}{k,j:nat}{i:nat | i <= k} .<k - i>.
  (a: !$A.arr(byte, la, 1048576), na: int na, p: int p, k: int k, b: !$A.arr(byte, lb, 1048576), nb: int nb, q: int q, j: int j, i: int i): Int =
  if i >= k then (if i >= j then 0 else ~1)
  else if i >= j then 1
  else let
    val x = byte_in(a, na, p + i)
    val y = byte_in(b, nb, q + i)
  in
    if x < y then ~1
    else if x > y then 1
    else order_loop(a, na, p, k, b, nb, q, j, i + 1)
  end

#pub fn order_bytes {la,lb:agz}{na,nb:nat | na <= 1048576; nb <= 1048576}{p,q,k,j:int}
  (a: !$A.arr(byte, la, 1048576), na: int na, p: int p, k: int k, b: !$A.arr(byte, lb, 1048576), nb: int nb, q: int q, j: int j): int

implement order_bytes (a, na, p, k, b, nb, q, j) =
  if k < 0 then 0
  else if j < 0 then 0
  else order_loop(a, na, p, k, b, nb, q, j, 0)

(* ============================================================
   Printing
   ============================================================ *)

(* a[p, e) printed as it is, the first `most` characters of it (a UTF-8 character is one) *)
fun print_chars_loop {l:agz}{n:nat | n <= 1048576}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, e: int, most: int): void =
  if p >= n then ()
  else if p >= e then ()
  else if most <= 0 then ()
  else let
    val c = byte_in(a, n, p)
    val () = print_char(int2char0(c))
    (* a character ends where the next byte does not continue it *)
    val left = (if is_continuation(byte_in(a, n, p + 1)) then most else most - 1): int
  in print_chars_loop(a, n, p + 1, e, left) end

#pub fn print_chars {l:agz}{n:nat | n <= 1048576}{p:int}
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, e: int, most: int): void

implement print_chars (a, n, p, e, most) =
  if p < 0 then ()
  else if p > n then ()
  else print_chars_loop(a, n, p, e, most)

(* a[p, e) printed *)
#pub fn print_span {l:agz}{n:nat | n <= 1048576}{p:int}
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, e: int): void

implement print_span (a, n, p, e) = print_chars(a, n, p, e, 1048576)

(* ============================================================
   Ranges
   ============================================================ *)

(* The first position of a[p, e) that is not a space, or e *)
fun first_loop {l:agz}{n:nat | n <= 1048576}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, e: int): [q:nat | p <= q; q <= n] int q =
  if p >= n then p
  else if p >= e then p
  else if is_space(byte_in(a, n, p)) then first_loop(a, n, p + 1, e)
  else p

#pub fn first_non_space {l:agz}{n:nat | n <= 1048576}{p:int}
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, e: int): [q:int] int q

implement first_non_space (a, n, p, e) =
  if p < 0 then p
  else if p > n then p
  else first_loop(a, n, p, e)

(* One past the last position of a[p, e) that is not a space, or p *)
fun last_loop {l:agz}{n:nat | n <= 1048576}{p:nat | p <= n}{e:nat | e <= n} .<e>.
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, e: int e): [q:nat | q <= e] int q =
  if e <= p then e
  else if is_space(byte_in(a, n, e - 1)) then last_loop(a, n, p, e - 1)
  else e

#pub fn last_non_space {l:agz}{n:nat | n <= 1048576}{p,e:int}
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, e: int e): [q:int] int q

implement last_non_space (a, n, p, e) =
  if p < 0 then e
  else if p > n then e
  else if e < 0 then e
  else if e > n then e
  else last_loop(a, n, p, e)

(* The end of the line that starts at p: the first newline of a[p, n), or n *)
fun line_end_loop {l:agz}{n:nat | n <= 1048576}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p): [e:nat | p <= e; e <= n] int e =
  if p >= n then p
  else if byte_in(a, n, p) = 10 then p
  else line_end_loop(a, n, p + 1)

#pub fn line_end {l:agz}{n:nat | n <= 1048576}{p:nat | p <= n}
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p): [e:nat | p <= e; e <= n] int e

implement line_end (a, n, p) = line_end_loop(a, n, p)

(* ============================================================
   The text without comments and strings (strip of the audit)
   ============================================================ *)

(* The position of the double quote that ends the string whose body starts at j, a backslash skipping the byte after
   it; n when the string is not ended *)
fun string_end {l:agz}{n:nat | n <= 1048576}{j:nat | j <= n} .<n - j>.
  (a: !$A.arr(byte, l, 1048576), n: int n, j: int j): [q:nat | j <= q; q <= n] int q =
  if j >= n then j
  else let
    val c = byte_in(a, n, j)
  in
    if c = 34 then j
    else if c = 92 then (if j + 2 >= n then n else string_end(a, n, j + 2))
    else string_end(a, n, j + 1)
  end

(* a[i, e) written to out at o as blanks, a newline kept and a character as one blank; the new o *)
fun blank_loop {l,ls:agz}{n:nat | n <= 1048576}{i:nat}{e:nat | i <= e; e <= n}{o:nat | o <= i} .<e - i>.
  (a: !$A.arr(byte, l, 1048576), n: int n, out: !$A.arr(byte, ls, 1048576), i: int i, o: int o, e: int e): [o2:nat | o2 <= e] int o2 =
  if i >= e then o
  else let
    val c = byte_in(a, n, i)
  in
    if c = 10 then let
      val () = $A.write_byte(out, o, 10)
    in blank_loop(a, n, out, i + 1, o + 1, e) end
    else if is_continuation(c) then blank_loop(a, n, out, i + 1, o, e)
    else let
      val () = $A.write_byte(out, o, 32)
    in blank_loop(a, n, out, i + 1, o + 1, e) end
  end

fun strip_loop {l,ls:agz}{n:nat | n <= 1048576}{i,o:nat | o <= i; i <= n}{d:int} .<n - i>.
  (a: !$A.arr(byte, l, 1048576), n: int n, out: !$A.arr(byte, ls, 1048576), i: int i, o: int o, d: int d): [k:nat | k <= n] int k =
  if i >= n then o
  else let
    val c = byte_in(a, n, i)
  in
    if i + 1 < n && c = 40 && byte_in(a, n, i + 1) = 42 && ~(byte_in(a, n, i + 2) = 41) then
      (if i + 2 <= n then strip_loop(a, n, out, i + 2, o, d + 1) else o)
    else if i + 1 < n && d > 0 && c = 42 && byte_in(a, n, i + 1) = 41 then
      (if i + 2 <= n then strip_loop(a, n, out, i + 2, o, d - 1) else o)
    else if d > 0 then let
      val o2 = blank_loop(a, n, out, i, o, i + 1)
    in strip_loop(a, n, out, i + 1, o2, d) end
    else if c = 34 then let
      val q = string_end(a, n, i + 1)
      val e = (if q < n then q + 1 else n): [e:nat | i < e; e <= n] int e
      val o2 = blank_loop(a, n, out, i, o, e)
    in strip_loop(a, n, out, e, o2, d) end
    else let
      val () = $A.set<byte>(out, o, $A.get<byte>(a, i))
    in strip_loop(a, n, out, i + 1, o + 1, d) end
  end

(* a[0, n) without its comments (nested; an opener followed by a close paren opens none) and its strings, written to out: the
   delimiters of a comment go, what is in a comment or a string is blanks, a newline is kept (so the lines stay) *)
#pub fn strip_text {l,ls:agz}{n:nat | n <= 1048576}
  (a: !$A.arr(byte, l, 1048576), n: int n, out: !$A.arr(byte, ls, 1048576)): [k:nat | k <= n] int k

implement strip_text (a, n, out) = strip_loop(a, n, out, 0, 0, 0)

(* ============================================================
   Within one array
   ============================================================ *)

fun within_loop {l:agz}{n:nat | n <= 1048576}{p,q:int}{k:nat}{i:nat | i <= k} .<k - i>.
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, q: int q, k: int k, i: int i): bool =
  if i >= k then true
  else if byte_in(a, n, p + i) = byte_in(a, n, q + i) then within_loop(a, n, p, q, k, i + 1)
  else false

(* a[p, p + k) and a[q, q + k) are the same bytes *)
#pub fn same_within {l:agz}{n:nat | n <= 1048576}{p,q,k:int}
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, q: int q, k: int k): bool

implement same_within (a, n, p, q, k) =
  if k < 0 then false else within_loop(a, n, p, q, k, 0)

(* The ranges a[p, p + k) and a[q, q + j) are the same text *)
#pub fn same_range {l:agz}{n:nat | n <= 1048576}{p,q,k,j:int}
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, k: int k, q: int q, j: int j): bool

implement same_range (a, n, p, k, q, j) =
  if k = j then same_within(a, n, p, q, k) else false

fun order_within_loop {l:agz}{n:nat | n <= 1048576}{p,q:int}{k,j:nat}{i:nat | i <= k} .<k - i>.
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, k: int k, q: int q, j: int j, i: int i): Int =
  if i >= k then (if i >= j then 0 else ~1)
  else if i >= j then 1
  else let
    val x = byte_in(a, n, p + i)
    val y = byte_in(a, n, q + i)
  in
    if x < y then ~1
    else if x > y then 1
    else order_within_loop(a, n, p, k, q, j, i + 1)
  end

(* The order of the ranges a[p, p + k) and a[q, q + j), bytewise: -1, 0 or 1 *)
#pub fn order_range {l:agz}{n:nat | n <= 1048576}{p,q,k,j:int}
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, k: int k, q: int q, j: int j): Int

implement order_range (a, n, p, k, q, j) =
  if k < 0 then 0
  else if j < 0 then 0
  else order_within_loop(a, n, p, k, q, j, 0)

(* The first position of a[p, e) that holds the byte c, or -1 *)
fun find_loop {l:agz}{n:nat | n <= 1048576}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, e: int, c: int): [r:int | ~1 <= r; r <= n; r == ~1 || p <= r] int r =
  if p >= n then ~1
  else if p >= e then ~1
  else if byte_in(a, n, p) = c then p
  else find_loop(a, n, p + 1, e, c)

#pub fn find_byte {l:agz}{n:nat | n <= 1048576}{p:int}
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, e: int, c: int): [r:int | ~1 <= r; r <= n; r == ~1 || p <= r] int r

implement find_byte (a, n, p, e, c) =
  if p < 0 then ~1
  else if p > n then ~1
  else find_loop(a, n, p, e, c)
