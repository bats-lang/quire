#target native

#include "share/atspre_staload.hats"

#use array as A

staload "lint_text.sats"
staload "proofs_text.sats"

(* The line scanners of the proofs audit (keyword: proofs audit, quire#1208): the python audit's regular
   expressions PROOF_LINE, CONTINUATION, TOP_DECLARATION and the static quantifiers, as scans of one line
   [line_start, line_end) of a stripped text. A scan that finds nothing answers the end of what it scanned: a
   name or a quantifier found is never empty, so the end is never one. *)

(* The end of the run of a[p, upto) whose bytes pass the test *)
fun word_end {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat | p <= upto} .<upto - p>.
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto): [q:nat | p <= q; q <= upto] int q =
  if p >= upto then p
  else if is_word_byte(byte_in(a, n, p)) then word_end(a, n, p + 1, upto)
  else p

fun name_end {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat | p <= upto} .<upto - p>.
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto): [q:nat | p <= q; q <= upto] int q =
  if p >= upto then p
  else if is_name_byte(byte_in(a, n, p)) then name_end(a, n, p + 1, upto)
  else p

fn is_name_start (byte: int): bool = is_capital(byte) || (byte >= BYTE_SMALL_A && byte <= BYTE_SMALL_Z) || byte = BYTE_UNDERSCORE

(* prfun prfn primplement praxi prval dataprop dataview stadef absprop *)
fn is_declaration_word {l:agz}{n:nat | n <= TEXT_BYTES}{q:nat | q <= n}{p:nat | p <= q}
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, q: int q): bool =
  text_is(a, n, p, q, "prfun") || text_is(a, n, p, q, "prfn") || text_is(a, n, p, q, "primplement")
  || text_is(a, n, p, q, "praxi") || text_is(a, n, p, q, "prval") || text_is(a, n, p, q, "dataprop")
  || text_is(a, n, p, q, "dataview") || text_is(a, n, p, q, "stadef") || text_is(a, n, p, q, "absprop")

(* the declaration words and propdef sortdef datasort *)
fn is_proof_word {l:agz}{n:nat | n <= TEXT_BYTES}{q:nat | q <= n}{p:nat | p <= q}
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, q: int q): bool =
  is_declaration_word(a, n, p, q) || text_is(a, n, p, q, "propdef") || text_is(a, n, p, q, "sortdef")
  || text_is(a, n, p, q, "datasort")

(* the declaration words and implement fun fn fnx val and *)
fn is_top_word {l:agz}{n:nat | n <= TEXT_BYTES}{q:nat | q <= n}{p:nat | p <= q}
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, q: int q): bool =
  is_declaration_word(a, n, p, q) || text_is(a, n, p, q, "implement") || text_is(a, n, p, q, "fun")
  || text_is(a, n, p, q, "fn") || text_is(a, n, p, q, "fnx") || text_is(a, n, p, q, "val") || text_is(a, n, p, q, "and")

(* After the braces `{..}` at p and the blanks that follow each: where the next byte is, or the `{` that is not closed *)
fun brace_groups {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat | p <= upto} .<upto - p>.
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto): [q:nat | p <= q; q <= upto] int q =
  if p >= upto then p
  else if byte_in(a, n, p) != BYTE_OPEN_BRACE then p
  else let
    val close = find_byte(a, n, p + 1, upto, BYTE_CLOSE_BRACE)
  in
    if close >= upto then p
    else brace_groups(a, n, skip_spaces(a, n, close + 1, upto), upto)
  end

(* After a keyword that ends at q: blanks, any `{..}` groups, then a name; the start of the name, or upto *)
fn name_after {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{q:nat | q <= upto}
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, q: int q, upto: int upto): [r:nat | q <= r; r <= upto] int r =
  if q >= upto then upto
  else if ~is_space(byte_in(a, n, q)) then upto
  else let
    val p = brace_groups(a, n, skip_spaces(a, n, q, upto), upto)
  in
    if p >= upto then upto
    else if is_name_start(byte_in(a, n, p)) then p
    else upto
  end

(* After `#pub` and its blanks at p, when they are there; else p *)
fn after_pub {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat | p <= upto}
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto): [q:nat | p <= q; q <= upto] int q =
  if ~text_at(a, n, p, upto, "#pub") then p
  else if p + 4 >= upto then p
  else if ~is_space(byte_in(a, n, p + 4)) then p
  else skip_spaces(a, n, p + 4, upto)

(* TOP_DECLARATION.match at the left margin of the line: the start of the declared name, or line_end *)
#pub fn top_name {l:agz}{n:nat | n <= TEXT_BYTES}{line_end:nat | line_end <= n}{line_start:nat | line_start <= line_end}
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, line_start: int line_start, line_end: int line_end)
  : [r:nat | line_start <= r; r <= line_end] int r

implement top_name (a, n, line_start, line_end) = let
  val p = after_pub(a, n, line_start, line_end)
  val q = word_end(a, n, p, line_end)
in
  if is_top_word(a, n, p, q) then name_after(a, n, q, line_end) else line_end
end

(* The end of the name that starts at p *)
#pub fn name_stop {l:agz}{n:nat | n <= TEXT_BYTES}{line_end:nat | line_end <= n}{p:nat | p <= line_end}
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, line_end: int line_end): [q:nat | p <= q; q <= line_end] int q

implement name_stop (a, n, p, line_end) = name_end(a, n, p, line_end)

(* PROOF_LINE.match: the line begins a proof construct *)
#pub fn begins_proof {l:agz}{n:nat | n <= TEXT_BYTES}{line_end:nat | line_end <= n}{line_start:nat | line_start <= line_end}
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, line_start: int line_start, line_end: int line_end): bool

implement begins_proof (a, n, line_start, line_end) = let
  val p = after_pub(a, n, skip_spaces(a, n, line_start, line_end), line_end)
in is_proof_word(a, n, p, word_end(a, n, p, line_end)) end

(* CONTINUATION.match at the first byte of the line *)
#pub fn continues {l:agz}{n:nat | n <= TEXT_BYTES}{line_end:nat | line_end <= n}{line_start:nat | line_start <= line_end}
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, line_start: int line_start, line_end: int line_end): bool

implement continues (a, n, line_start, line_end) = let
  val q = word_end(a, n, line_start, line_end)
in
  text_is(a, n, line_start, q, "in") || text_is(a, n, line_start, q, "end") || text_is(a, n, line_start, q, "and")
  || text_is(a, n, line_start, q, "then") || text_is(a, n, line_start, q, "else") || text_is(a, n, line_start, q, "with")
end

(* The width of the blanks that begin the line *)
#pub fn indent_of {l:agz}{n:nat | n <= TEXT_BYTES}{line_end:nat | line_end <= n}{line_start:nat | line_start <= line_end}
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, line_start: int line_start, line_end: int line_end): [width:nat] int width

implement indent_of (a, n, line_start, line_end) = skip_spaces(a, n, line_start, line_end) - line_start

(* ============================================================
   The static quantifiers of a line: `{..}` with a `:` or a `|` and no brace inside, `[..]` with a `|` and no
   bracket inside
   ============================================================ *)

(* a[p, upto) holds one of the two bytes *)
fun has_either {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat | p <= upto} .<upto - p>.
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto, first: int, second: int): bool =
  if p >= upto then false
  else if byte_in(a, n, p) = first then true
  else if byte_in(a, n, p) = second then true
  else has_either(a, n, p + 1, upto, first, second)

(* The first position of a[p, upto) that holds one of the two bytes, or upto *)
fun until_either {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat | p <= upto} .<upto - p>.
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto, first: int, second: int): [q:nat | p <= q; q <= upto] int q =
  if p >= upto then p
  else if byte_in(a, n, p) = first then p
  else if byte_in(a, n, p) = second then p
  else until_either(a, n, p + 1, upto, first, second)

(* The bracket that opens at p, closed by `close` before any other `open`, with one of the two bytes inside: the end
   of it, or p when it is not one *)
fn bracketed {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat | p < upto}
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto, open: int, close: int, first: int, second: int)
  : [q:nat | p <= q; q <= upto] int q = let
  val stop = until_either(a, n, p + 1, upto, open, close)
in
  if stop >= upto then p
  else if byte_in(a, n, stop) != close then p
  else if has_either(a, n, p + 1, stop, first, second) then stop + 1
  else p
end

(* The quantifier that starts at p exactly: its end, or p when there is none *)
#pub fn quantifier_end {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat | p <= upto}
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto): [q:nat | p <= q; q <= upto] int q

implement quantifier_end (a, n, p, upto) =
  if p >= upto then p
  else if byte_in(a, n, p) = BYTE_OPEN_BRACE then
    bracketed(a, n, p, upto, BYTE_OPEN_BRACE, BYTE_CLOSE_BRACE, BYTE_COLON, BYTE_PIPE)
  else if byte_in(a, n, p) = BYTE_OPEN_BRACKET then
    bracketed(a, n, p, upto, BYTE_OPEN_BRACKET, BYTE_CLOSE_BRACKET, BYTE_PIPE, BYTE_PIPE)
  else p

(* The first quantifier at or after p *)
#pub datavtype quantifier_found(p:int, upto:int) =
  | {start,stop:nat | p <= start; start < stop; stop <= upto} quantifier_at(p, upto) of (int start, int stop)
  | quantifier_none(p, upto) of ()

fun quantifier_from_loop {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{first:nat}{p:nat | first <= p; p <= upto} .<upto - p>.
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, first: int first, p: int p, upto: int upto): quantifier_found(first, upto) =
  if p >= upto then quantifier_none()
  else let
    val stop = quantifier_end(a, n, p, upto)
  in
    if stop > p then quantifier_at(p, stop) else quantifier_from_loop(a, n, first, p + 1, upto)
  end

#pub fn quantifier_from {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat | p <= upto}
  (a: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto): quantifier_found(p, upto)

implement quantifier_from (a, n, p, upto) = quantifier_from_loop(a, n, p, p, upto)
