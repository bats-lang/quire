#target native

#include "share/atspre_staload.hats"

#use array as A

staload "lint_text.sats"

(* The text of the proofs audit (keyword: proofs audit, quire#1208): its sizes, its bytes by name, the scans of a
   line, the comparison of the strings it keeps, and the text without comments and strings that the audit reads.
   Every text is an array of TEXT_BYTES bytes whose first n are the text: a file larger than that is refused as
   its own case, never read cut (TEXT_BYTES is the array package's largest allocation). A position is typed
   inside the text it is read from; a scan that looks one byte after a match uses byte_or_none, whose NO_BYTE is
   the end of the text, as the python audit's lookaheads saw it. *)

#pub stadef TEXT_BYTES = 1048576
#pub macdef TEXT_BYTES = 1048576

(* The bytes the audit compares with, by name, beside the ones of lint_text *)
#pub macdef BYTE_HASH = 35
#pub macdef BYTE_DOLLAR = 36
#pub macdef BYTE_COMMA = 44
#pub macdef BYTE_COLON = 58
#pub macdef BYTE_LESS = 60
#pub macdef BYTE_EQUALS = 61
#pub macdef BYTE_GREATER = 62
#pub macdef BYTE_CAPITAL_A = 65
#pub macdef BYTE_CAPITAL_F = 70
#pub macdef BYTE_CAPITAL_Z = 90
#pub macdef BYTE_OPEN_BRACKET = 91
#pub macdef BYTE_CLOSE_BRACKET = 93
#pub macdef BYTE_UNDERSCORE = 95
#pub macdef BYTE_SMALL_F = 102
#pub macdef BYTE_SMALL_M = 109
#pub macdef BYTE_SMALL_X = 120
#pub macdef BYTE_OPEN_BRACE = 123
#pub macdef BYTE_PIPE = 124
#pub macdef BYTE_CLOSE_BRACE = 125
(* UTF-8: a byte from 128 below 192 continues a character, one from 192 begins one of two bytes or more *)
#pub macdef BYTE_CONTINUATION_FIRST = 128
#pub macdef BYTE_LEAD_FIRST = 192

(* What byte_or_none answers past the text: no byte is any value of 0 to 255 *)
#pub macdef NO_BYTE = ~1

(* A range [at, upto) of a text array: of the strings the run keeps (proofs_store), or of a source's text *)
#pub typedef span = [at,upto:nat | at <= upto; upto <= TEXT_BYTES] @(int at, int upto)

(* The order of two strings *)
#pub datatype order =
  | order_before of ()
  | order_same of ()
  | order_after of ()

(* ============================================================
   Bytes
   ============================================================ *)

(* The byte of a[0, n) at i, or NO_BYTE when i is at or after its end *)
#pub fn byte_or_none {l:agz}{n:nat | n <= TEXT_BYTES}{i:nat}
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, i: int i): int

implement byte_or_none (a, n, i) =
  if i >= n then NO_BYTE
  else byte_in(a, n, i)

#pub fn is_digit (byte: int): bool

implement is_digit (byte) = byte >= BYTE_DIGIT_ZERO && byte <= BYTE_DIGIT_NINE

#pub fn is_hex_digit (byte: int): bool

implement is_hex_digit (byte) =
  is_digit(byte) || (byte >= BYTE_CAPITAL_A && byte <= BYTE_CAPITAL_F) || (byte >= BYTE_SMALL_A && byte <= BYTE_SMALL_F)

#pub fn is_capital (byte: int): bool

implement is_capital (byte) = byte >= BYTE_CAPITAL_A && byte <= BYTE_CAPITAL_Z

(* A letter or digit or `_`, as regex \w; a byte of BYTE_CONTINUATION_FIRST or more is a part of a letter that is
   not ASCII *)
#pub fn is_word_byte (byte: int): bool

implement is_word_byte (byte) =
  is_digit(byte) || is_capital(byte) || (byte >= BYTE_SMALL_A && byte <= BYTE_SMALL_Z) || byte = BYTE_UNDERSCORE
  || byte >= BYTE_CONTINUATION_FIRST

(* [\w']: what the audit takes for the name of an operand *)
#pub fn is_name_byte (byte: int): bool

implement is_name_byte (byte) = is_word_byte(byte) || byte = BYTE_SINGLE_QUOTE

(* A byte that continues a UTF-8 character: a blanked character is one space, not one for each byte *)
#pub fn is_continuation (byte: int): bool

implement is_continuation (byte) = byte >= BYTE_CONTINUATION_FIRST && byte < BYTE_LEAD_FIRST

(* ============================================================
   Scans of a[p, upto), each answering a position of that range
   ============================================================ *)

(* The first position of a[p, upto) that is not a space, or upto *)
fun skip_spaces_loop {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat | p <= upto} .<upto - p>.
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto): [q:nat | p <= q; q <= upto] int q =
  if p >= upto then p
  else if is_space(byte_in(a, n, p)) then skip_spaces_loop(a, n, p + 1, upto)
  else p

#pub fn skip_spaces {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat | p <= upto}
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto): [q:nat | p <= q; q <= upto] int q

implement skip_spaces (a, n, p, upto) = skip_spaces_loop(a, n, p, upto)

(* One past the last position of a[p, upto) that is not a space, or p *)
fun trim_spaces_loop {l:agz}{n:nat | n <= TEXT_BYTES}{p:nat}{upto:nat | p <= upto; upto <= n} .<upto - p>.
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto): [q:nat | p <= q; q <= upto] int q =
  if upto <= p then upto
  else if is_space(byte_in(a, n, upto - 1)) then trim_spaces_loop(a, n, p, upto - 1)
  else upto

#pub fn trim_spaces {l:agz}{n:nat | n <= TEXT_BYTES}{p:nat}{upto:nat | p <= upto; upto <= n}
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto): [q:nat | p <= q; q <= upto] int q

implement trim_spaces (a, n, p, upto) = trim_spaces_loop(a, n, p, upto)

(* The first position of a[p, upto) that holds the byte, or upto *)
fun find_byte_loop {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat | p <= upto} .<upto - p>.
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto, byte: int): [q:nat | p <= q; q <= upto] int q =
  if p >= upto then p
  else if byte_in(a, n, p) = byte then p
  else find_byte_loop(a, n, p + 1, upto, byte)

#pub fn find_byte {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat | p <= upto}
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto, byte: int): [q:nat | p <= q; q <= upto] int q

implement find_byte (a, n, p, upto, byte) = find_byte_loop(a, n, p, upto, byte)

(* The last position of a[p, upto) that holds the byte, or upto when none does *)
fun find_last_loop {l:agz}{n:nat | n <= TEXT_BYTES}{p:nat}{upto:nat | p <= upto; upto <= n}{i:nat | p <= i; i <= upto} .<i - p>.
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto, i: int i, byte: int): [q:nat | p <= q; q <= upto] int q =
  if i <= p then upto
  else if byte_in(a, n, i - 1) = byte then i - 1
  else find_last_loop(a, n, p, upto, i - 1, byte)

#pub fn find_last_byte {l:agz}{n:nat | n <= TEXT_BYTES}{p:nat}{upto:nat | p <= upto; upto <= n}
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto, byte: int): [q:nat | p <= q; q <= upto] int q

implement find_last_byte (a, n, p, upto, byte) = find_last_loop(a, n, p, upto, upto, byte)

(* The position after the last byte of a[p, upto) that holds the byte, or p when none does *)
#pub fn after_last_byte {l:agz}{n:nat | n <= TEXT_BYTES}{p:nat}{upto:nat | p <= upto; upto <= n}
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto, byte: int): [q:nat | p <= q; q <= upto] int q

implement after_last_byte (a, n, p, upto, byte) = let
  val last = find_last_byte(a, n, p, upto, byte)
in if last < upto then last + 1 else p end

(* The text's bytes are those of a[p, upto) from p *)
fun text_at_loop {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat}{length:nat}{i:nat | i <= length} .<length - i>.
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto, text: string length, length: int length, i: int i): bool =
  if i >= length then true
  else if p + i >= upto then false
  else if byte_in(a, n, p + i) = char2int0(string_get_at(text, i)) then text_at_loop(a, n, p, upto, text, length, i + 1)
  else false

#pub fn text_at {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat}{length:nat}
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto, text: string length): bool

implement text_at (a, n, p, upto, text) = text_at_loop(a, n, p, upto, text, g1u2i(string1_length(text)), 0)

(* a[p, upto) is exactly the text *)
#pub fn text_is {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat | p <= upto}{length:nat}
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto, text: string length): bool

implement text_is (a, n, p, upto, text) =
  if upto - p != g1u2i(string1_length(text)) then false else text_at(a, n, p, upto, text)

(* ============================================================
   Spans of one array: the strings the run keeps
   ============================================================ *)

fun same_loop {l:agz}{first_at,second_at:nat}{length:nat | first_at + length <= TEXT_BYTES; second_at + length <= TEXT_BYTES}{i:nat | i <= length} .<length - i>.
  (a: !$A.arr(byte, l, TEXT_BYTES), first_at: int first_at, second_at: int second_at, length: int length, i: int i): bool =
  if i >= length then true
  else if byte_in(a, TEXT_BYTES, first_at + i) = byte_in(a, TEXT_BYTES, second_at + i) then same_loop(a, first_at, second_at, length, i + 1)
  else false

(* The two spans hold the same bytes *)
#pub fn same_spans {l:agz} (a: !$A.arr(byte, l, TEXT_BYTES), first: span, second: span): bool

implement same_spans (a, first, second) = let
  val @(first_at, first_upto) = first
  val @(second_at, second_upto) = second
in
  if first_upto - first_at != second_upto - second_at then false else same_loop(a, first_at, second_at, first_upto - first_at, 0)
end

fun order_loop {l:agz}{first_at,first_upto,second_at,second_upto:nat | first_at <= first_upto; first_upto <= TEXT_BYTES; second_at <= second_upto; second_upto <= TEXT_BYTES}
  {i:nat | first_at + i <= first_upto} .<first_upto - first_at - i>.
  (a: !$A.arr(byte, l, TEXT_BYTES), first_at: int first_at, first_upto: int first_upto, second_at: int second_at, second_upto: int second_upto, i: int i): order =
  if first_at + i >= first_upto then (if second_at + i >= second_upto then order_same() else order_before())
  else if second_at + i >= second_upto then order_after()
  else let
    val first = byte_in(a, TEXT_BYTES, first_at + i)
    val second = byte_in(a, TEXT_BYTES, second_at + i)
  in
    if first < second then order_before()
    else if first > second then order_after()
    else order_loop(a, first_at, first_upto, second_at, second_upto, i + 1)
  end

(* The order of the two spans, bytewise (UTF-8 bytes order as the characters do, as the python's sort did) *)
#pub fn order_spans {l:agz} (a: !$A.arr(byte, l, TEXT_BYTES), first: span, second: span): order

implement order_spans (a, first, second) = let
  val @(first_at, first_upto) = first
  val @(second_at, second_upto) = second
in order_loop(a, first_at, first_upto, second_at, second_upto, 0) end

(* The span begins with the text *)
#pub fn span_begins {l:agz}{length:nat} (a: !$A.arr(byte, l, TEXT_BYTES), span: span, text: string length): bool

implement span_begins (a, span, text) = let
  val @(at, upto) = span
in text_at(a, TEXT_BYTES, at, upto, text) end

#pub fn print_text_span {l:agz} (a: !$A.arr(byte, l, TEXT_BYTES), span: span): void

implement print_text_span (a, span) = let
  val @(at, upto) = span
in print_span(a, TEXT_BYTES, at, upto) end

(* a[p, upto) printed as it is, its first `most` characters (a UTF-8 character is one), as the python's
   line[:most] *)
fun print_chars_loop {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat | p <= upto} .<upto - p>.
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto, most: int): void =
  if p >= upto then ()
  else if most <= 0 then ()
  else let
    val () = print_char(int2char0(byte_in(a, n, p)))
    (* a character ends where the next byte does not continue it *)
    val left = (if is_continuation(byte_or_none(a, n, p + 1)) then most else most - 1): int
  in print_chars_loop(a, n, p + 1, upto, left) end

#pub fn print_chars {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat | p <= upto}
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto, most: int): void

implement print_chars (a, n, p, upto, most) = print_chars_loop(a, n, p, upto, most)

(* ============================================================
   The text without comments and strings (the python audit's strip)
   ============================================================ *)

(* The position of the double quote that ends the string whose body starts at j, a backslash skipping the byte after
   it; n when the string is not ended *)
fun string_end {l:agz}{n:nat | n <= TEXT_BYTES}{j:nat | j <= n} .<n - j>.
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, j: int j): [q:nat | j <= q; q <= n] int q =
  if j >= n then j
  else let
    val byte = byte_in(a, n, j)
  in
    if byte = BYTE_DOUBLE_QUOTE then j
    else if byte = BYTE_BACKSLASH then (if j + 2 >= n then n else string_end(a, n, j + 2))
    else string_end(a, n, j + 1)
  end

(* a[i, upto) written to out at `written` as blanks, a newline kept and a character as one blank; the new `written` *)
fun blank_loop {l,lo:agz}{n:nat | n <= TEXT_BYTES}{i:nat}{upto:nat | i <= upto; upto <= n}{written:nat | written <= i} .<upto - i>.
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, out: !$A.arr(byte, lo, TEXT_BYTES), i: int i, written: int written, upto: int upto)
  : [after:nat | after <= upto] int after =
  if i >= upto then written
  else let
    val byte = byte_in(a, n, i)
  in
    if byte = BYTE_NEWLINE then let
      val () = $A.write_byte(out, written, BYTE_NEWLINE)
    in blank_loop(a, n, out, i + 1, written + 1, upto) end
    else if is_continuation(byte) then blank_loop(a, n, out, i + 1, written, upto)
    else let
      val () = $A.write_byte(out, written, BYTE_SPACE)
    in blank_loop(a, n, out, i + 1, written + 1, upto) end
  end

(* depth: the comments open at i *)
fnx strip_loop {l,lo:agz}{n:nat | n <= TEXT_BYTES}{i,written:nat | written <= i; i <= n} .<n - i, 1>.
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, out: !$A.arr(byte, lo, TEXT_BYTES), i: int i, written: int written, depth: int)
  : [after:nat | after <= n] int after =
  if i >= n then written
  else let
    val byte = byte_in(a, n, i)
  in
    if i + 1 < n then let
      val next = byte_in(a, n, i + 1)
    in
      if byte = BYTE_OPEN_PAREN && next = BYTE_STAR && byte_or_none(a, n, i + 2) != BYTE_CLOSE_PAREN then
        strip_loop(a, n, out, i + 2, written, depth + 1)
      else if depth > 0 && byte = BYTE_STAR && next = BYTE_CLOSE_PAREN then
        strip_loop(a, n, out, i + 2, written, depth - 1)
      else strip_byte(a, n, out, i, written, depth)
    end
    else strip_byte(a, n, out, i, written, depth)
  end

(* The byte at i, which neither opens nor closes a comment *)
and strip_byte {l,lo:agz}{n:nat | n <= TEXT_BYTES}{i,written:nat | written <= i; i < n} .<n - i, 0>.
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, out: !$A.arr(byte, lo, TEXT_BYTES), i: int i, written: int written, depth: int)
  : [after:nat | after <= n] int after =
  if depth > 0 then let
    val after = blank_loop(a, n, out, i, written, i + 1)
  in strip_loop(a, n, out, i + 1, after, depth) end
  else if byte_in(a, n, i) = BYTE_DOUBLE_QUOTE then let
    val close = string_end(a, n, i + 1)
    val upto = (if close < n then close + 1 else n): [upto:nat | i < upto; upto <= n] int upto
    val after = blank_loop(a, n, out, i, written, upto)
  in strip_loop(a, n, out, upto, after, depth) end
  else let
    val () = $A.set<byte>(out, written, $A.get<byte>(a, i))
  in strip_loop(a, n, out, i + 1, written + 1, depth) end

(* a[0, n) without its comments (nested; an opener followed by a close paren opens none) and its strings, written to
   out: the delimiters of a comment go, what is in a comment or a string is blanks, a newline is kept (so the lines
   stay); the length written *)
#pub fn strip_text {l,lo:agz}{n:nat | n <= TEXT_BYTES}
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, out: !$A.arr(byte, lo, TEXT_BYTES)): [after:nat | after <= n] int after

implement strip_text (a, n, out) = strip_loop(a, n, out, 0, 0, 0)
