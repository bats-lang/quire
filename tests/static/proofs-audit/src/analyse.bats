#target native

#include "share/atspre_staload.hats"

#use array as A

staload "source_text.sats"

(* The arithmetic of a statement that can make the 32-bit solver's context contradictory (quire#1208, quire#594;
   keyword: proofs audit, the analyse of the python audit this replaced (quire#1208)). A statement is the bytes [s, e) of a
   stripped text. A finding is six ints of the findings array: severity (3 HIGH, 2 MEDIUM, 1 LOW), kind, and two
   ranges of the text, the detail's parts (for `nested` the first is the count and its end is -1). At most
   512 findings are kept for a statement: a statement with more is refused as its own case (`g_overflow`). *)

#define FOUND_MAX 512

val g_overflow = ref<bool>(false)

#pub fn overflowed (): bool

implement overflowed () = !g_overflow

#pub fn clear_overflow (): void

implement clear_overflow () = !g_overflow := false

(* kind: 1 nested, 2 var-divisor, 3 wide-divisor, 4 divides, 5 const-coeff, 6 nonlinear, 7 wide-literal, 8 wide-coeff,
   9 edge-2^28 *)

(* ============================================================
   Numbers: a literal saturates at 2^30, which is over every limit the audit compares with
   ============================================================ *)

#define SATURATED 1073741824

fn digit_value (c: int): int =
  if c >= 48 && c <= 57 then c - 48
  else if c >= 97 then c - 87
  else c - 55

fn grow (v: int, base: int, c: int): int = let
  val d = digit_value(c)
in
  if v > (SATURATED - d) / base then SATURATED else v * base + d
end

fn times (x: int, y: int): int =
  if x = 0 then 0
  else if y = 0 then 0
  else if y > SATURATED / x then SATURATED
  else x * y

(* The end of the run of bytes a[p, e) that satisfy the test (hex or decimal digits), and the value of it *)
fun run_end {l:agz}{n:nat | n <= 1048576}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, e: int, hex: bool): [q:nat | p <= q; q <= n] int q =
  if p >= n then p
  else if p >= e then p
  else if (if hex then is_hex(byte_in(a, n, p)) else is_digit(byte_in(a, n, p))) then run_end(a, n, p + 1, e, hex)
  else p

fun run_value {l:agz}{n:nat | n <= 1048576}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, upto: int, base: int, v: int): int =
  if p >= n then v
  else if p >= upto then v
  else run_value(a, n, p + 1, upto, base, grow(v, base, byte_in(a, n, p)))

(* A number token starts at p of a[0, e): `0x` and a hex digit, or a decimal digit. Its end, or p when none *)
fn token_end {l:agz}{n:nat | n <= 1048576}{p:nat | p <= n}
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, e: int): [q:nat | p <= q; q <= n] int q =
  if p + 2 < e && byte_in(a, n, p) = 48 && byte_in(a, n, p + 1) = 120 && is_hex(byte_in(a, n, p + 2)) then
    (if p + 2 <= n then run_end(a, n, p + 2, e, true) else p)
  else if is_digit(byte_in(a, n, p)) then run_end(a, n, p, e, false)
  else p

(* The value of the token a[p, q) *)
fn token_value {l:agz}{n:nat | n <= 1048576}{p:nat | p <= n}
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, q: int): int =
  if p + 1 < q && byte_in(a, n, p) = 48 && byte_in(a, n, p + 1) = 120 then
    (if p + 2 <= n then run_value(a, n, p + 2, q, 16, 0) else 0)
  else run_value(a, n, p, q, 10, 0)

(* The position after the spaces of a[p, e) *)
fun skip_all {l:agz}{n:nat | n <= 1048576}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, e: int): [q:nat | p <= q; q <= n] int q =
  if p >= n then p
  else if p >= e then p
  else if is_space(byte_in(a, n, p)) then skip_all(a, n, p + 1, e)
  else p

(* The text a[x, y) is a literal: an optional `(`, spaces, a number, spaces, an optional `)` (regex is_literal) *)
fn is_literal {l:agz}{n:nat | n <= 1048576}{x,y:int}
  (a: !$A.arr(byte, l, 1048576), n: int n, x: int x, y: int y): bool =
  if x < 0 then false
  else if x > n then false
  else if y > n then false
  else if y <= x then false
  else let
    val p0 = (if byte_in(a, n, x) = 40 then x + 1 else x): Int
  in
    if p0 < 0 then false
    else if p0 > n then false
    else let
      val p1 = skip_all(a, n, p0, y)
      val t = token_end(a, n, p1, y)
    in
      if t <= p1 then false
      else let
        val p2 = skip_all(a, n, t, y)
        val p3 = (if byte_in(a, n, p2) = 41 then (if p2 < y then p2 + 1 else p2) else p2): Int
      in p3 = y end
    end
  end

(* The value of the first number of a[x, y) *)
fun first_value {l:agz}{n:nat | n <= 1048576}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, y: int): int =
  if p >= n then 0
  else if p >= y then 0
  else let
    val t = token_end(a, n, p, y)
  in
    if t > p then token_value(a, n, p, t) else first_value(a, n, p + 1, y)
  end

fn value_of {l:agz}{n:nat | n <= 1048576}{x:int}
  (a: !$A.arr(byte, l, 1048576), n: int n, x: int x, y: int): int =
  if x < 0 then 0
  else if x > n then 0
  else first_value(a, n, x, y)

(* ============================================================
   Findings
   ============================================================ *)

fn put {lf:agz}{k:nat | k < FOUND_MAX}
  (fnd: !$A.arr(Int, lf, 3072), k: int k, sev: Int, kind: Int, xs: Int, xe: Int, ys: Int, ye: Int): void = let
  val () = $A.set<Int>(fnd, 6 * k, sev)
  val () = $A.set<Int>(fnd, 6 * k + 1, kind)
  val () = $A.set<Int>(fnd, 6 * k + 2, xs)
  val () = $A.set<Int>(fnd, 6 * k + 3, xe)
  val () = $A.set<Int>(fnd, 6 * k + 4, ys)
  val () = $A.set<Int>(fnd, 6 * k + 5, ye)
in () end

(* The parts of a finding's detail are the same text *)
fn same_part {l:agz}{n:nat | n <= 1048576}{xs,xe,ys,ye:int}
  (a: !$A.arr(byte, l, 1048576), n: int n, xs: int xs, xe: int xe, ys: int ys, ye: int ye): bool =
  if xe - xs = ye - ys then same_within(a, n, xs, ys, xe - xs) else false

fun duplicate {l,lf:agz}{n:nat | n <= 1048576}{k:nat | k <= FOUND_MAX}{j:nat | j <= k} .<k - j>.
  (a: !$A.arr(byte, l, 1048576), n: int n, fnd: !$A.arr(Int, lf, 3072), k: int k, j: int j,
   sev: Int, kind: Int, xs: Int, xe: Int, ys: Int, ye: Int): bool =
  if j >= k then false
  else if j >= FOUND_MAX then false
  else let
    val s0 = $A.get<Int>(fnd, 6 * j)
    val k0 = $A.get<Int>(fnd, 6 * j + 1)
    val same_kind = (s0 = sev && k0 = kind): bool
    val xs0 = $A.get<Int>(fnd, 6 * j + 2)
    val xe0 = $A.get<Int>(fnd, 6 * j + 3)
    val ys0 = $A.get<Int>(fnd, 6 * j + 4)
    val ye0 = $A.get<Int>(fnd, 6 * j + 5)
    val same_detail = (if ~same_kind then false
      else if kind = 1 then xs0 = xs
      else if kind >= 2 && kind <= 6 then (same_part(a, n, xs0, xe0, xs, xe) && same_part(a, n, ys0, ye0, ys, ye))
      else same_part(a, n, xs0, xe0, xs, xe)): bool
  in
    if same_detail then true else duplicate(a, n, fnd, k, j + 1, sev, kind, xs, xe, ys, ye)
  end

(* A finding, unless the statement already has it (the audit keeps the first of equal ones); the new count *)
fn add {l,lf:agz}{n:nat | n <= 1048576}{k:nat | k <= FOUND_MAX}
  (a: !$A.arr(byte, l, 1048576), n: int n, fnd: !$A.arr(Int, lf, 3072), k: int k,
   sev: Int, kind: Int, xs: Int, xe: Int, ys: Int, ye: Int): [k2:nat | k2 <= FOUND_MAX] int k2 =
  if duplicate(a, n, fnd, k, 0, sev, kind, xs, xe, ys, ye) then k
  else if k >= FOUND_MAX then let
    val () = !g_overflow := true
  in k end
  else let
    val () = put(fnd, k, sev, kind, xs, xe, ys, ye)
  in k + 1 end

(* ============================================================
   Operands
   ============================================================ *)

(* +1 for the byte `up`, -1 for the byte `down`, else 0 *)
fn bump (c: int, up: int, down: int): Int =
  if c = up then 1
  else if c = down then ~1
  else 0

(* The position before the `(` that matches the `)` before j (the scan stops at s), as the audit's operand_before *)
fun back_paren {l:agz}{n:nat | n <= 1048576}{s:nat}{j:nat | s <= j; j <= n} .<j - s>.
  (a: !$A.arr(byte, l, 1048576), n: int n, s: int s, j: int j, depth: Int): [r:nat | s <= r; r <= j] int r =
  if j <= s then j
  else let
    val c = byte_in(a, n, j - 1)
    val d = depth + bump(c, 41, 40)
  in
    if d = 0 then j - 1 else back_paren(a, n, s, j - 1, d)
  end

fun name_back {l:agz}{n:nat | n <= 1048576}{s:nat}{j:nat | s <= j; j <= n} .<j - s>.
  (a: !$A.arr(byte, l, 1048576), n: int n, s: int s, j: int j): [r:nat | s <= r; r <= j] int r =
  if j <= s then j
  else if is_name(byte_in(a, n, j - 1)) then name_back(a, n, s, j - 1)
  else j

fun space_back {l:agz}{n:nat | n <= 1048576}{s:nat}{j:nat | s <= j; j <= n} .<j - s>.
  (a: !$A.arr(byte, l, 1048576), n: int n, s: int s, j: int j): [r:nat | s <= r; r <= j] int r =
  if j <= s then j
  else if byte_in(a, n, j - 1) = 32 then space_back(a, n, s, j - 1)
  else j

(* The operand before pos in the statement [s, e): its range, stripped (empty when there is none) *)
fn operand_before {l:agz}{n:nat | n <= 1048576}{s:nat}{pos:nat | s <= pos; pos <= n}
  (a: !$A.arr(byte, l, 1048576), n: int n, s: int s, pos: int pos): @(Int, Int) = let
  val j = space_back(a, n, s, pos)
in
  if j > s && byte_in(a, n, j - 1) = 41 then let
    val r = back_paren(a, n, s, j, 0)
  in @(first_non_space(a, n, r, pos), last_non_space(a, n, r, pos)) end
  else let
    val m = name_back(a, n, s, j)
  in @(m, j) end
end

fun space_ahead {l:agz}{n:nat | n <= 1048576}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, e: int): [q:nat | p <= q; q <= n] int q =
  if p >= n then p
  else if p >= e then p
  else if byte_in(a, n, p) = 32 then space_ahead(a, n, p + 1, e)
  else p

fun name_ahead {l:agz}{n:nat | n <= 1048576}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, e: int): [q:nat | p <= q; q <= n] int q =
  if p >= n then p
  else if p >= e then p
  else if is_name(byte_in(a, n, p)) then name_ahead(a, n, p + 1, e)
  else p

(* The position after the `)` that matches the `(` at j, or e when none *)
fun paren_ahead {l:agz}{n:nat | n <= 1048576}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, e: int, depth: Int): [q:nat | p <= q; q <= n] int q =
  if p >= n then p
  else if p >= e then p
  else let
    val c = byte_in(a, n, p)
    val d = depth + bump(c, 40, 41)
  in
    if d = 0 then p + 1 else paren_ahead(a, n, p + 1, e, d)
  end

(* The operand after pos in the statement [s, e): its range, stripped (empty when there is none) *)
fn operand_after {l:agz}{n:nat | n <= 1048576}{pos:nat | pos <= n}
  (a: !$A.arr(byte, l, 1048576), n: int n, pos: int pos, e: int): @(Int, Int) = let
  val j = space_ahead(a, n, pos, e)
in
  if j < e && byte_in(a, n, j) = 40 then let
    val k = paren_ahead(a, n, j, e, 0)
  in @(j, last_non_space(a, n, j, k)) end
  else let
    val m = name_ahead(a, n, j, e)
  in @(j, m) end
end

(* The text a[x, y) is a name of capitals, digits and `_` that starts with a capital (a #define'd constant) *)
fun upper_run {l:agz}{n:nat | n <= 1048576}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, y: int): bool =
  if p >= n then true
  else if p >= y then true
  else let
    val c = byte_in(a, n, p)
  in
    if is_upper(c) || is_digit(c) || c = 95 then upper_run(a, n, p + 1, y) else false
  end

fn is_constant {l:agz}{n:nat | n <= 1048576}{x,y:int}
  (a: !$A.arr(byte, l, 1048576), n: int n, x: int x, y: int y): bool =
  if x < 0 then false
  else if x >= n then false
  else if y <= x then false
  else if ~is_upper(byte_in(a, n, x)) then false
  else if x + 1 > n then false
  else upper_run(a, n, x + 1, y)

(* ============================================================
   The operators / and mod
   ============================================================ *)

(* The length of the division operator at p of the statement [s, e): 3 for `mod`, 1 for `/`, 0 for none *)
fn op_at {l:agz}{n:nat | n <= 1048576}{s,p:int}
  (a: !$A.arr(byte, l, 1048576), n: int n, s: int s, e: int, p: int p): [k:nat | k <= 3] int k = let
  val c = byte_in(a, n, p)
in
  if c = 109 then
    (if p + 3 <= e && text_at(a, n, p, "mod") && (p <= s || ~is_word(byte_in(a, n, p - 1)))
        && (p + 3 >= e || ~is_word(byte_in(a, n, p + 3))) then 3 else 0)
  else if c = 47 then let
    val before = byte_in(a, n, p - 1)
    val after = byte_in(a, n, p + 1)
    val before_ok = (p <= s || ~(before = 47 || before = 42 || before = 40 || before = 61 || before = 60)): bool
    val after_ok = (p + 1 >= e || ~(after = 47 || after = 42 || after = 41 || after = 61 || after = 62)): bool
  in if before_ok && after_ok then 1 else 0 end
  else 0
end

fun count_ops {l:agz}{n:nat | n <= 1048576}{s:int}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, 1048576), n: int n, s: int s, e: int, p: int p, acc: Int): Int =
  if p >= n then acc
  else if p >= e then acc
  else let
    val k = op_at(a, n, s, e, p)
  in
    if k >= 1 then (if p + k <= n then count_ops(a, n, s, e, p + k, acc + 1) else acc + 1)
    else count_ops(a, n, s, e, p + 1, acc)
  end

(* The divisions: each divisor that is not a literal is HIGH, a literal over 16 MEDIUM, and a lone one of at most 16 LOW *)
fun ops_loop {l,lf:agz}{n:nat | n <= 1048576}{s:int}{p:nat | p <= n}{k:nat | k <= FOUND_MAX} .<n - p>.
  (a: !$A.arr(byte, l, 1048576), n: int n, s: int s, e: int, fnd: !$A.arr(Int, lf, 3072), p: int p, total: Int, k: int k)
  : [k2:nat | k2 <= FOUND_MAX] int k2 =
  if p >= n then k
  else if p >= e then k
  else let
    val len = op_at(a, n, s, e, p)
  in
    if len >= 1 then
      (if p + len <= n then let
         val @(x, y) = operand_after(a, n, p + len, e)
         val k2 = (if y <= x then k
           else if ~is_literal(a, n, x, y) then add(a, n, fnd, k, 3, 2, p, p + len, x, y)
           else if value_of(a, n, x, y) > 16 then add(a, n, fnd, k, 2, 3, p, p + len, x, y)
           else if total = 1 then add(a, n, fnd, k, 1, 4, p, p + len, x, y)
           else k): [k2:nat | k2 <= FOUND_MAX] int k2
       in ops_loop(a, n, s, e, fnd, p + len, total, k2) end
       else k)
    else ops_loop(a, n, s, e, fnd, p + 1, total, k)
  end

(* ============================================================
   Products
   ============================================================ *)

fun stars_loop {l,lf:agz}{n:nat | n <= 1048576}{s:nat}{p:nat | s <= p; p <= n}{k:nat | k <= FOUND_MAX} .<n - p>.
  (a: !$A.arr(byte, l, 1048576), n: int n, s: int s, e: int, fnd: !$A.arr(Int, lf, 3072), p: int p, k: int k)
  : [k2:nat | k2 <= FOUND_MAX] int k2 =
  if p >= n then k
  else if p >= e then k
  else if byte_in(a, n, p) = 42 && (p <= s || ~(byte_in(a, n, p - 1) = 40 || byte_in(a, n, p - 1) = 42))
          && (p + 1 >= e || ~(byte_in(a, n, p + 1) = 42 || byte_in(a, n, p + 1) = 41)) then let
    val @(lx, ly) = operand_before(a, n, s, p)
    val @(rx, ry) = operand_after(a, n, p + 1, e)
    val k2 = (if ly <= lx then k
      else if ry <= rx then k
      else if is_literal(a, n, lx, ly) then k
      else if is_literal(a, n, rx, ry) then k
      else if is_constant(a, n, lx, ly) || is_constant(a, n, rx, ry) then add(a, n, fnd, k, 2, 5, lx, ly, rx, ry)
      else add(a, n, fnd, k, 3, 6, lx, ly, rx, ry)): [k2:nat | k2 <= FOUND_MAX] int k2
  in stars_loop(a, n, s, e, fnd, p + 1, k2) end
  else stars_loop(a, n, s, e, fnd, p + 1, k)

(* ============================================================
   A chain of literal factors, and every literal
   ============================================================ *)

(* After the number that ends at q: `spaces * spaces number` as often as it goes; the end of the last number and the product *)
fun chain_more {l:agz}{n:nat | n <= 1048576}{q:nat | q <= n} .<n - q>.
  (a: !$A.arr(byte, l, 1048576), n: int n, e: int, q: int q, product: int, pairs: int): @(Int, int, int) = let
  val q1 = skip_all(a, n, q, e)
in
  if q1 < e && byte_in(a, n, q1) = 42 then
    (if q1 + 1 <= n then let
       val q2 = skip_all(a, n, q1 + 1, e)
       val t = token_end(a, n, q2, e)
     in
       if t > q2 then chain_more(a, n, e, t, times(product, token_value(a, n, q2, t)), pairs + 1)
       else @(q, product, pairs)
     end
     else @(q, product, pairs))
  else @(q, product, pairs)
end

fun chain_loop {l,lf:agz}{n:nat | n <= 1048576}{p:nat | p <= n}{k:nat | k <= FOUND_MAX} .<n - p>.
  (a: !$A.arr(byte, l, 1048576), n: int n, e: int, fnd: !$A.arr(Int, lf, 3072), p: int p, k: int k)
  : [k2:nat | k2 <= FOUND_MAX] int k2 =
  if p >= n then k
  else if p >= e then k
  else let
    val t = token_end(a, n, p, e)
  in
    if t > p then let
      val @(r, product, pairs) = chain_more(a, n, e, t, token_value(a, n, p, t), 0)
    in
      if pairs >= 1 then
        (if r > p then let
          val k2 = (if product > 268435456 then add(a, n, fnd, k, 3, 7, p, r, 0, 0)
            else if product >= 65536 then add(a, n, fnd, k, 2, 8, p, r, 0, 0)
            else k): [k2:nat | k2 <= FOUND_MAX] int k2
        in (if r <= n then chain_loop(a, n, e, fnd, r, k2) else k2) end
        else chain_loop(a, n, e, fnd, p + 1, k))
      else chain_loop(a, n, e, fnd, p + 1, k)
    end
    else chain_loop(a, n, e, fnd, p + 1, k)
  end

(* A star in the window of the statement [lo, hi) *)
fun star_in {l:agz}{n:nat | n <= 1048576}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, hi: int): bool =
  if p >= n then false
  else if p >= hi then false
  else if byte_in(a, n, p) = 42 then true
  else star_in(a, n, p + 1, hi)

fn star_between {l:agz}{n:nat | n <= 1048576}{lo:int}
  (a: !$A.arr(byte, l, 1048576), n: int n, lo: int lo, hi: int): bool =
  if lo < 0 then star_in(a, n, 0, hi)
  else if lo > n then false
  else star_in(a, n, lo, hi)

fun numbers_loop {l,lf:agz}{n:nat | n <= 1048576}{s:nat}{p:nat | p <= n}{k:nat | k <= FOUND_MAX} .<n - p>.
  (a: !$A.arr(byte, l, 1048576), n: int n, s: int s, e: int, fnd: !$A.arr(Int, lf, 3072), p: int p, k: int k)
  : [k2:nat | k2 <= FOUND_MAX] int k2 =
  if p >= n then k
  else if p >= e then k
  else let
    val c = byte_in(a, n, p)
    val prior = byte_in(a, n, p - 1)
    val boundary = (p <= s || ~(is_word(prior) || prior = 36 || prior = 46)): bool
  in
    if is_digit(c) && boundary then let
      val t = token_end(a, n, p, e)
      val next = byte_in(a, n, t)
      val closed = (t >= e || ~(is_word(next) || next = 46)): bool
    in
      if t > p then (if closed then let
        val v = token_value(a, n, p, t)
        val lo = (if p - 3 < s then s else p - 3): Int
        val hi = (if t + 3 > e then e else t + 3): int
        val k2 = (if v > 268435456 then add(a, n, fnd, k, 3, 7, p, t, 0, 0)
          else if v = 268435456 then add(a, n, fnd, k, 2, 9, p, t, 0, 0)
          else if v >= 65536 && ~(star_between(a, n, lo, hi)) then add(a, n, fnd, k, 2, 8, p, t, 0, 0)
          else k): [k2:nat | k2 <= FOUND_MAX] int k2
      in numbers_loop(a, n, s, e, fnd, t, k2) end
      else numbers_loop(a, n, s, e, fnd, p + 1, k))
      else numbers_loop(a, n, s, e, fnd, p + 1, k)
    end
    else numbers_loop(a, n, s, e, fnd, p + 1, k)
  end

(* The findings of the statement a[s, e), after the k0 already in fnd: the new count *)
#pub fn analyse {l,lf:agz}{n:nat | n <= 1048576}{s:nat | s <= n}{k:nat | k <= 512}
  (a: !$A.arr(byte, l, 1048576), n: int n, s: int s, e: int, fnd: !$A.arr(Int, lf, 3072), k0: int k): [k2:nat | k2 <= 512] int k2

implement analyse (a, n, s, e, fnd, k0) = let
  val total = count_ops(a, n, s, e, s, 0)
  val k1 = (if total >= 2 then add(a, n, fnd, k0, 3, 1, total, ~1, 0, 0) else k0): [k1:nat | k1 <= FOUND_MAX] int k1
  val k2 = ops_loop(a, n, s, e, fnd, s, total, k1)
  val k3 = stars_loop(a, n, s, e, fnd, s, k2)
  val k4 = chain_loop(a, n, e, fnd, s, k3)
in numbers_loop(a, n, s, e, fnd, s, k4) end
