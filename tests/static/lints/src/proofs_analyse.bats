#target native

#include "share/atspre_staload.hats"

#use array as A

staload "lint_text.sats"
staload "proofs_text.sats"

(* The arithmetic of a statement that can make the 32-bit solver's context contradictory (keyword: proofs audit,
   quire#1208, quire#594; the python audit's `analyse`). A statement is the bytes [start, upto) of a stripped
   text; its findings are a list, in the order the python found them, without a second of one it has. *)

(* A literal saturates at 2^30, which is over every limit the audit compares with *)
macdef SATURATED = 1073741824
(* 2^28: a literal over it is wide-literal, one equal to it edge-2^28 *)
macdef LITERAL_EDGE = 268435456
(* 2^16: a literal of it or more is wide-coeff *)
macdef LITERAL_WIDE = 65536
(* A divisor over 16 is wide (the rule is 16 at a time) *)
macdef DIVISOR_NARROW_MOST = 16
(* The bytes before and after a literal where a `*` makes it a factor of a chain, not a wide-coeff of its own *)
macdef FACTOR_WINDOW = 3

#pub datatype severity =
  | severity_high of ()
  | severity_medium of ()
  | severity_low of ()

#pub datatype finding_kind =
  | kind_nested of ()        (* HIGH: two or more `/` or `mod` in one line *)
  | kind_var_divisor of ()   (* HIGH: `/` or `mod` by something that is not a literal *)
  | kind_wide_divisor of ()  (* MEDIUM: `/` or `mod` by a literal over 16 *)
  | kind_divides of ()       (* LOW: one `/` or `mod` by a literal of at most 16 *)
  | kind_const_coeff of ()   (* MEDIUM: a product by a NAMED_CONSTANT *)
  | kind_nonlinear of ()     (* HIGH: a product of two terms neither of which is a literal *)
  | kind_wide_literal of ()  (* HIGH: a literal or product of literals over 2^28 *)
  | kind_wide_coeff of ()    (* MEDIUM: a literal or product of literals of 2^16 to 2^28 *)
  | kind_edge of ()          (* MEDIUM: the literal 2^28 *)

#pub fn severity_of (kind: finding_kind): severity

implement severity_of (kind) =
  case+ kind of
  | kind_nested() => severity_high()
  | kind_var_divisor() => severity_high()
  | kind_wide_divisor() => severity_medium()
  | kind_divides() => severity_low()
  | kind_const_coeff() => severity_medium()
  | kind_nonlinear() => severity_high()
  | kind_wide_literal() => severity_high()
  | kind_wide_coeff() => severity_medium()
  | kind_edge() => severity_medium()

(* The kind's name, as the rows and the verdicts write it *)
#pub fn kind_name (kind: finding_kind): [length:nat] string length

implement kind_name (kind) =
  case+ kind of
  | kind_nested() => "nested"
  | kind_var_divisor() => "var-divisor"
  | kind_wide_divisor() => "wide-divisor"
  | kind_divides() => "divides"
  | kind_const_coeff() => "const-coeff"
  | kind_nonlinear() => "nonlinear"
  | kind_wide_literal() => "wide-literal"
  | kind_wide_coeff() => "wide-coeff"
  | kind_edge() => "edge-2^28"

(* The kind's name in the column of the rows, 13 wide (the python's f'{kind:13}') *)
#pub fn kind_column (kind: finding_kind): string

implement kind_column (kind) =
  case+ kind of
  | kind_nested() => "nested       "
  | kind_var_divisor() => "var-divisor  "
  | kind_wide_divisor() => "wide-divisor "
  | kind_divides() => "divides      "
  | kind_const_coeff() => "const-coeff  "
  | kind_nonlinear() => "nonlinear    "
  | kind_wide_literal() => "wide-literal "
  | kind_wide_coeff() => "wide-coeff   "
  | kind_edge() => "edge-2^28    "

(* The severity in the column of the rows, 6 wide *)
#pub fn severity_column (severity: severity): string

implement severity_column (severity) =
  case+ severity of
  | severity_high() => "HIGH  "
  | severity_medium() => "MEDIUM"
  | severity_low() => "LOW   "

#pub fn is_high (severity: severity): bool

implement is_high (severity) =
  case+ severity of
  | severity_high() => true
  | severity_medium() => false
  | severity_low() => false

#pub fn same_severity (first: severity, second: severity): bool

implement same_severity (first, second) =
  case+ first of
  | severity_high() => (case+ second of severity_high() => true | severity_medium() => false | severity_low() => false)
  | severity_medium() => (case+ second of severity_high() => false | severity_medium() => true | severity_low() => false)
  | severity_low() => (case+ second of severity_high() => false | severity_medium() => false | severity_low() => true)

fn same_kind (first: finding_kind, second: finding_kind): bool = kind_name(first) = kind_name(second)

(* The findings of a statement, each with its detail: the count of the divisions (nested), one span of the text (a
   literal, a chain of literal factors), or two (an operator and its divisor, the two factors of a product) *)
#pub datavtype findings(int) =
  | findings_none(0) of ()
  | {n:nat} finding_count(n + 1) of (finding_kind, int, findings(n))
  | {n:nat} finding_one(n + 1) of (finding_kind, span, findings(n))
  | {n:nat} finding_two(n + 1) of (finding_kind, span, span, findings(n))

#pub vtypedef findings = [n:nat] findings(n)

fun findings_free_loop {n:nat} .<n>. (found: findings(n)): void =
  case+ found of
  | ~findings_none() => ()
  | ~finding_count(_, _, rest) => findings_free_loop(rest)
  | ~finding_one(_, _, rest) => findings_free_loop(rest)
  | ~finding_two(_, _, _, rest) => findings_free_loop(rest)

#pub fn findings_free (found: findings): void

implement findings_free (found) = findings_free_loop(found)

(* ============================================================
   Numbers
   ============================================================ *)

fn digit_value (byte: int): int =
  if is_digit(byte) then byte - BYTE_DIGIT_ZERO
  else if byte >= BYTE_SMALL_A then byte - BYTE_SMALL_A + 10
  else byte - BYTE_CAPITAL_A + 10

fn grow (value: int, base: int, byte: int): int = let
  val digit = digit_value(byte)
in
  if value > (SATURATED - digit) / base then SATURATED else value * base + digit
end

fn times (first: int, second: int): int =
  if first = 0 then 0
  else if second = 0 then 0
  else if second > SATURATED / first then SATURATED
  else first * second

(* The end of the run of a[p, upto) of hex or decimal digits *)
fun digits_end {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat | p <= upto} .<upto - p>.
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto, hex: bool): [q:nat | p <= q; q <= upto] int q =
  if p >= upto then p
  else if (if hex then is_hex_digit(byte_in(a, n, p)) else is_digit(byte_in(a, n, p))) then digits_end(a, n, p + 1, upto, hex)
  else p

fun digits_value {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat | p <= upto} .<upto - p>.
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto, base: int, value: int): int =
  if p >= upto then value
  else digits_value(a, n, p + 1, upto, base, grow(value, base, byte_in(a, n, p)))

(* a[p, p + 3) is `0x` and a hex digit *)
fn hex_prefix {l:agz}{n:nat | n <= TEXT_BYTES}{p:nat | p + 2 < n} (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p): bool =
  if byte_in(a, n, p) != BYTE_DIGIT_ZERO then false
  else if byte_in(a, n, p + 1) != BYTE_SMALL_X then false
  else is_hex_digit(byte_in(a, n, p + 2))

(* The end of the number token at p, whose byte is a digit: past at least that digit *)
fn number_end_at {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat | p < upto}
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto): [q:nat | p < q; q <= upto] int q =
  if p + 2 < upto then (if hex_prefix(a, n, p) then digits_end(a, n, p + 3, upto, true) else digits_end(a, n, p + 1, upto, false))
  else digits_end(a, n, p + 1, upto, false)

(* The number token at p of a[0, upto): `0x` and a hex digit, or a decimal digit. Its end, or p when none *)
fn token_end {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat | p <= upto}
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto): [q:nat | p <= q; q <= upto] int q =
  if p >= upto then p
  else if is_digit(byte_in(a, n, p)) then number_end_at(a, n, p, upto)
  else p

(* The value of the token a[p, q) *)
fn token_value {l:agz}{n:nat | n <= TEXT_BYTES}{q:nat | q <= n}{p:nat | p <= q}
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, q: int q): int =
  if p + 2 < q then (if hex_prefix(a, n, p) then digits_value(a, n, p + 2, q, 16, 0) else digits_value(a, n, p, q, 10, 0))
  else digits_value(a, n, p, q, 10, 0)

(* a[operand_at, operand_upto) is a literal: an optional `(`, spaces, a number, spaces, an optional `)` (the python's is_literal) *)
fn is_literal {l:agz}{n:nat | n <= TEXT_BYTES}{operand_upto:nat | operand_upto <= n}{operand_at:nat | operand_at <= operand_upto}
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, operand_at: int operand_at, operand_upto: int operand_upto): bool =
  if operand_at >= operand_upto then false
  else let
    val opened = (if byte_in(a, n, operand_at) = BYTE_OPEN_PAREN then operand_at + 1 else operand_at): [p:nat | operand_at <= p; p <= operand_upto] int p
    val number = skip_spaces(a, n, opened, operand_upto)
    val number_end = token_end(a, n, number, operand_upto)
  in
    if number_end <= number then false
    else let
      val after = skip_spaces(a, n, number_end, operand_upto)
    in
      if after >= operand_upto then true
      else after + 1 = operand_upto && byte_in(a, n, after) = BYTE_CLOSE_PAREN
    end
  end

(* The value of the first number of a[p, operand_upto) *)
fun first_value {l:agz}{n:nat | n <= TEXT_BYTES}{operand_upto:nat | operand_upto <= n}{p:nat | p <= operand_upto} .<operand_upto - p>.
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, operand_upto: int operand_upto): int =
  if p >= operand_upto then 0
  else let
    val number_end = token_end(a, n, p, operand_upto)
  in
    if number_end > p then token_value(a, n, p, number_end) else first_value(a, n, p + 1, operand_upto)
  end

(* ============================================================
   The list of findings
   ============================================================ *)

fun has_count {m:nat} .<m>. (found: !findings(m), kind: finding_kind, count: int): bool =
  case+ found of
  | findings_none() => false
  | finding_count(other, other_count, rest) =>
    if same_kind(other, kind) && other_count = count then true else has_count(rest, kind, count)
  | finding_one(_, _, rest) => has_count(rest, kind, count)
  | finding_two(_, _, _, rest) => has_count(rest, kind, count)

fun has_one {l:agz}{m:nat} .<m>. (a: !$A.arr(byte, l, TEXT_BYTES), found: !findings(m), kind: finding_kind, first: span): bool =
  case+ found of
  | findings_none() => false
  | finding_count(_, _, rest) => has_one(a, rest, kind, first)
  | finding_one(other, other_first, rest) =>
    if same_kind(other, kind) && same_spans(a, other_first, first) then true else has_one(a, rest, kind, first)
  | finding_two(_, _, _, rest) => has_one(a, rest, kind, first)

fun has_two {l:agz}{m:nat} .<m>.
  (a: !$A.arr(byte, l, TEXT_BYTES), found: !findings(m), kind: finding_kind, first: span, second: span): bool =
  case+ found of
  | findings_none() => false
  | finding_count(_, _, rest) => has_two(a, rest, kind, first, second)
  | finding_one(_, _, rest) => has_two(a, rest, kind, first, second)
  | finding_two(other, other_first, other_second, rest) =>
    if same_kind(other, kind) && same_spans(a, other_first, first) && same_spans(a, other_second, second) then true
    else has_two(a, rest, kind, first, second)

(* The findings are kept newest first while a statement is read, and turned at its end *)
fn add_count (found: findings, kind: finding_kind, count: int): findings =
  if has_count(found, kind, count) then found else finding_count(kind, count, found)

fn add_one {l:agz} (a: !$A.arr(byte, l, TEXT_BYTES), found: findings, kind: finding_kind, first: span): findings =
  if has_one(a, found, kind, first) then found else finding_one(kind, first, found)

fn add_two {l:agz} (a: !$A.arr(byte, l, TEXT_BYTES), found: findings, kind: finding_kind, first: span, second: span): findings =
  if has_two(a, found, kind, first, second) then found else finding_two(kind, first, second, found)

fun turn_loop {m,k:nat} .<m>. (found: findings(m), turned: findings(k)): findings(m + k) =
  case+ found of
  | ~findings_none() => turned
  | ~finding_count(kind, count, rest) => turn_loop(rest, finding_count(kind, count, turned))
  | ~finding_one(kind, first, rest) => turn_loop(rest, finding_one(kind, first, turned))
  | ~finding_two(kind, first, second, rest) => turn_loop(rest, finding_two(kind, first, second, turned))

(* The byte before p in the statement that starts at start, or NO_BYTE at its start (a lookbehind of the python) *)
fn byte_before {l:agz}{n:nat | n <= TEXT_BYTES}{start:nat}{p:nat | start <= p; p <= n}
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, start: int start, p: int p): int =
  if p <= start then NO_BYTE else byte_in(a, n, p - 1)

(* The byte at p of the statement that ends at upto, or NO_BYTE at its end (a lookahead of the python) *)
fn byte_ahead {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat}
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto): int =
  if p >= upto then NO_BYTE else byte_in(a, n, p)

(* ============================================================
   Operands
   ============================================================ *)

(* The position of the `(` that matches the `)` before j, scanning back no further than start (the python's
   operand_before); start when there is none *)
fun back_paren {l:agz}{n:nat | n <= TEXT_BYTES}{start:nat}{j:nat | start <= j; j <= n} .<j - start>.
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, start: int start, j: int j, depth: int): [r:nat | start <= r; r <= j] int r =
  if j <= start then j
  else let
    val byte = byte_in(a, n, j - 1)
    val now = (if byte = BYTE_CLOSE_PAREN then depth + 1 else if byte = BYTE_OPEN_PAREN then depth - 1 else depth): int
  in
    if now = 0 then j - 1 else back_paren(a, n, start, j - 1, now)
  end

fun name_back {l:agz}{n:nat | n <= TEXT_BYTES}{start:nat}{j:nat | start <= j; j <= n} .<j - start>.
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, start: int start, j: int j): [r:nat | start <= r; r <= j] int r =
  if j <= start then j
  else if is_name_byte(byte_in(a, n, j - 1)) then name_back(a, n, start, j - 1)
  else j

fun space_back {l:agz}{n:nat | n <= TEXT_BYTES}{start:nat}{j:nat | start <= j; j <= n} .<j - start>.
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, start: int start, j: int j): [r:nat | start <= r; r <= j] int r =
  if j <= start then j
  else if byte_in(a, n, j - 1) = BYTE_SPACE then space_back(a, n, start, j - 1)
  else j

(* The operand before at in the statement that starts at start: its span, stripped (empty when there is none) *)
fn operand_before {l:agz}{n:nat | n <= TEXT_BYTES}{start:nat}{at:nat | start <= at; at <= n}
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, start: int start, at: int at): [operand_at,operand_upto:nat | operand_at <= operand_upto; operand_upto <= at] @(int operand_at, int operand_upto) = let
  val j = space_back(a, n, start, at)
in
  if byte_before(a, n, start, j) = BYTE_CLOSE_PAREN then let
    val open = back_paren(a, n, start, j, 0)
    val operand_at = skip_spaces(a, n, open, at)
    val operand_upto = trim_spaces(a, n, operand_at, at)
  in @(operand_at, operand_upto) end
  else let
    val operand_at = name_back(a, n, start, j)
  in @(operand_at, j) end
end

fun space_ahead {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat | p <= upto} .<upto - p>.
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto): [q:nat | p <= q; q <= upto] int q =
  if p >= upto then p
  else if byte_in(a, n, p) = BYTE_SPACE then space_ahead(a, n, p + 1, upto)
  else p

fun name_ahead {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat | p <= upto} .<upto - p>.
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto): [q:nat | p <= q; q <= upto] int q =
  if p >= upto then p
  else if is_name_byte(byte_in(a, n, p)) then name_ahead(a, n, p + 1, upto)
  else p

(* The position after the `)` that matches the `(` at p, or upto when none *)
fun paren_ahead {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat | p <= upto} .<upto - p>.
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto, depth: int): [q:nat | p <= q; q <= upto] int q =
  if p >= upto then p
  else let
    val byte = byte_in(a, n, p)
    val now = (if byte = BYTE_OPEN_PAREN then depth + 1 else if byte = BYTE_CLOSE_PAREN then depth - 1 else depth): int
  in
    if now = 0 then p + 1 else paren_ahead(a, n, p + 1, upto, now)
  end

(* The operand after at in the statement that ends at upto: its span, stripped (empty when there is none) *)
fn operand_after {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{at:nat | at <= upto}
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, at: int at, upto: int upto): [operand_at,operand_upto:nat | at <= operand_at; operand_at <= operand_upto; operand_upto <= upto] @(int operand_at, int operand_upto) = let
  val j = space_ahead(a, n, at, upto)
in
  if byte_ahead(a, n, j, upto) = BYTE_OPEN_PAREN then let
    val operand_upto = trim_spaces(a, n, j, paren_ahead(a, n, j, upto, 0))
  in @(j, operand_upto) end
  else let
    val operand_upto = name_ahead(a, n, j, upto)
  in @(j, operand_upto) end
end

(* a[operand_at, operand_upto) is a name of capitals, digits and `_` that starts with a capital (a #define'd constant) *)
fun capitals_run {l:agz}{n:nat | n <= TEXT_BYTES}{operand_upto:nat | operand_upto <= n}{p:nat | p <= operand_upto} .<operand_upto - p>.
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, operand_upto: int operand_upto): bool =
  if p >= operand_upto then true
  else let
    val byte = byte_in(a, n, p)
  in
    if is_capital(byte) || is_digit(byte) || byte = BYTE_UNDERSCORE then capitals_run(a, n, p + 1, operand_upto) else false
  end

fn is_constant {l:agz}{n:nat | n <= TEXT_BYTES}{operand_upto:nat | operand_upto <= n}{operand_at:nat | operand_at <= operand_upto}
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, operand_at: int operand_at, operand_upto: int operand_upto): bool =
  if operand_at >= operand_upto then false
  else if ~is_capital(byte_in(a, n, operand_at)) then false
  else capitals_run(a, n, operand_at + 1, operand_upto)

(* ============================================================
   The divisions: `mod` and `/`
   ============================================================ *)

(* The length of the division at p of the statement [start, upto): 3 for `mod`, 1 for `/`, 0 when there is none *)
fn division_at {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{start:nat}{p:nat | start <= p; p < upto}
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, start: int start, p: int p, upto: int upto): [k:nat | k <= 3; p + k <= upto] int k = let
  val byte = byte_in(a, n, p)
in
  if byte = BYTE_SMALL_M then
    (if p + 3 > upto then 0
     else if text_at(a, n, p, upto, "mod") && ~is_word_byte(byte_before(a, n, start, p))
             && ~is_word_byte(byte_ahead(a, n, p + 3, upto)) then 3
     else 0)
  else if byte = BYTE_SLASH then let
    val before = byte_before(a, n, start, p)
    val after = byte_ahead(a, n, p + 1, upto)
    val before_ok = ~(before = BYTE_SLASH || before = BYTE_STAR || before = BYTE_OPEN_PAREN || before = BYTE_EQUALS || before = BYTE_LESS): bool
    val after_ok = ~(after = BYTE_SLASH || after = BYTE_STAR || after = BYTE_CLOSE_PAREN || after = BYTE_EQUALS || after = BYTE_GREATER): bool
  in if before_ok && after_ok then 1 else 0 end
  else 0
end

fun count_divisions {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{start:nat}{p:nat | start <= p; p <= upto} .<upto - p>.
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, start: int start, p: int p, upto: int upto, count: int): int =
  if p >= upto then count
  else let
    val length = division_at(a, n, start, p, upto)
  in
    if length >= 1 then count_divisions(a, n, start, p + length, upto, count + 1)
    else count_divisions(a, n, start, p + 1, upto, count)
  end

(* Each divisor that is not a literal is HIGH, a literal over 16 MEDIUM, and the one divisor of at most 16 of a
   statement with one division LOW *)
fun divisions_loop {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{start:nat}{p:nat | start <= p; p <= upto} .<upto - p>.
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, start: int start, p: int p, upto: int upto, total: int, found: findings): findings =
  if p >= upto then found
  else let
    val length = division_at(a, n, start, p, upto)
  in
    if length >= 1 then let
      val @(operand_at, operand_upto) = operand_after(a, n, p + length, upto)
      val operator = @(p, p + length): span
      val divisor = @(operand_at, operand_upto): span
      val more = (if operand_upto <= operand_at then found
        else if ~is_literal(a, n, operand_at, operand_upto) then add_two(a, found, kind_var_divisor(), operator, divisor)
        else if first_value(a, n, operand_at, operand_upto) > DIVISOR_NARROW_MOST then add_two(a, found, kind_wide_divisor(), operator, divisor)
        else if total = 1 then add_two(a, found, kind_divides(), operator, divisor)
        else found): findings
    in divisions_loop(a, n, start, p + length, upto, total, more) end
    else divisions_loop(a, n, start, p + 1, upto, total, found)
  end

(* ============================================================
   Products
   ============================================================ *)

fun products_loop {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{start:nat}{p:nat | start <= p; p <= upto} .<upto - p>.
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, start: int start, p: int p, upto: int upto, found: findings): findings =
  if p >= upto then found
  else let
    val before = byte_before(a, n, start, p)
    val after = byte_ahead(a, n, p + 1, upto)
  in
    if byte_in(a, n, p) = BYTE_STAR && ~(before = BYTE_OPEN_PAREN || before = BYTE_STAR)
       && ~(after = BYTE_STAR || after = BYTE_CLOSE_PAREN) then let
      val @(left_at, left_upto) = operand_before(a, n, start, p)
      val @(right_at, right_upto) = operand_after(a, n, p + 1, upto)
      val left = @(left_at, left_upto): span
      val right = @(right_at, right_upto): span
      val more = (if left_upto <= left_at then found
        else if right_upto <= right_at then found
        else if is_literal(a, n, left_at, left_upto) then found
        else if is_literal(a, n, right_at, right_upto) then found
        else if is_constant(a, n, left_at, left_upto) || is_constant(a, n, right_at, right_upto) then
          add_two(a, found, kind_const_coeff(), left, right)
        else add_two(a, found, kind_nonlinear(), left, right)): findings
    in products_loop(a, n, start, p + 1, upto, more) end
    else products_loop(a, n, start, p + 1, upto, found)
  end

(* ============================================================
   A chain of literal factors, and every literal
   ============================================================ *)

(* After the number that ends at q: `spaces * spaces number` as often as it goes; the end of the last number, the
   product, and the factors added *)
fun chain_more {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{q:nat | q <= upto} .<upto - q>.
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, q: int q, upto: int upto, product: int, factors: int)
  : [r:nat | q <= r; r <= upto] @(int r, int, int) = let
  val star = skip_spaces(a, n, q, upto)
in
  if star >= upto then @(q, product, factors)
  else if byte_in(a, n, star) = BYTE_STAR then let
    val number = skip_spaces(a, n, star + 1, upto)
    val number_end = token_end(a, n, number, upto)
  in
    if number_end > number then chain_more(a, n, number_end, upto, times(product, token_value(a, n, number, number_end)), factors + 1)
    else @(q, product, factors)
  end
  else @(q, product, factors)
end

fun chains_loop {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat | p <= upto} .<upto - p>.
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto, found: findings): findings =
  if p >= upto then found
  else let
    val number_end = token_end(a, n, p, upto)
  in
    if number_end <= p then chains_loop(a, n, p + 1, upto, found)
    else let
      val @(chain_end, product, factors) = chain_more(a, n, number_end, upto, token_value(a, n, p, number_end), 0)
    in
      if factors < 1 then chains_loop(a, n, p + 1, upto, found)
      else let
        val chain = @(p, chain_end): span
        val more = (if product > LITERAL_EDGE then add_one(a, found, kind_wide_literal(), chain)
          else if product >= LITERAL_WIDE then add_one(a, found, kind_wide_coeff(), chain)
          else found): findings
      in chains_loop(a, n, chain_end, upto, more) end
    end
  end

(* A star in a[p, upto) *)
fun star_in {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat | p <= upto} .<upto - p>.
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto): bool =
  if p >= upto then false
  else if byte_in(a, n, p) = BYTE_STAR then true
  else star_in(a, n, p + 1, upto)

fun numbers_loop {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{start:nat}{p:nat | start <= p; p <= upto} .<upto - p>.
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, start: int start, p: int p, upto: int upto, found: findings): findings =
  if p >= upto then found
  else let
    val prior = byte_before(a, n, start, p)
  in
    if ~is_digit(byte_in(a, n, p)) || is_word_byte(prior) || prior = BYTE_DOLLAR || prior = BYTE_DOT then
      numbers_loop(a, n, start, p + 1, upto, found)
    else let
      val number_end = number_end_at(a, n, p, upto)
      val next = byte_ahead(a, n, number_end, upto)
    in
      if is_word_byte(next) || next = BYTE_DOT then numbers_loop(a, n, start, p + 1, upto, found)
      else let
        val value = token_value(a, n, p, number_end)
        val low = (if p - FACTOR_WINDOW < start then start else p - FACTOR_WINDOW): [low:nat | start <= low; low <= p] int low
        val high = (if number_end + FACTOR_WINDOW > upto then upto else number_end + FACTOR_WINDOW): [high:nat | p < high; high <= upto] int high
        val literal = @(p, number_end): span
        val more = (if value > LITERAL_EDGE then add_one(a, found, kind_wide_literal(), literal)
          else if value = LITERAL_EDGE then add_one(a, found, kind_edge(), literal)
          else if value >= LITERAL_WIDE && ~star_in(a, n, low, high) then add_one(a, found, kind_wide_coeff(), literal)
          else found): findings
      in numbers_loop(a, n, start, number_end, upto, more) end
    end
  end

(* The findings of the statement a[start, upto), in the order the python found them *)
#pub fn analyse {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{start:nat | start <= upto}
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, start: int start, upto: int upto): findings

implement analyse (a, n, start, upto) = let
  val total = count_divisions(a, n, start, start, upto, 0)
  val nested = (if total >= 2 then add_count(findings_none(), kind_nested(), total) else findings_none()): findings
  val divided = divisions_loop(a, n, start, start, upto, total, nested)
  val multiplied = products_loop(a, n, start, start, upto, divided)
  val chained = chains_loop(a, n, start, upto, multiplied)
  val numbered = numbers_loop(a, n, start, start, upto, chained)
in turn_loop(numbered, findings_none()) end
