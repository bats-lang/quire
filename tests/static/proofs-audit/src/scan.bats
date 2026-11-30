#target native

#include "share/atspre_staload.hats"

#use array as A

staload "source_text.sats"

(* The line scanners of the proofs audit (quire#1208, keyword: proofs audit): the regular expressions of
   the python audit this replaced (quire#1208) (PROOF_LINE, CONTINUATION, TOP_DECLARATION, DECL and the static quantifiers) as
   scans of a stripped text, one line [ls, le) at a time. Every function is total over its Int arguments: a
   position outside the text answers "no match". *)

fun word_end {l:agz}{n:nat | n <= 1048576}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, e: Int): [q:nat | p <= q; q <= n] int q =
  if p >= n then p
  else if p >= e then p
  else if is_word(byte_in(a, n, p)) then word_end(a, n, p + 1, e)
  else p

fun name_end {l:agz}{n:nat | n <= 1048576}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, e: Int): [q:nat | p <= q; q <= n] int q =
  if p >= n then p
  else if p >= e then p
  else if is_name(byte_in(a, n, p)) then name_end(a, n, p + 1, e)
  else p

fun skip_space {l:agz}{n:nat | n <= 1048576}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, e: Int): [q:nat | p <= q; q <= n] int q =
  if p >= n then p
  else if p >= e then p
  else if is_space(byte_in(a, n, p)) then skip_space(a, n, p + 1, e)
  else p

#pub fn clamp_to {n:nat} (n: int n, x: Int): [p:nat | p <= n] int p

implement clamp_to (n, x) = if x < 0 then 0 else if x > n then n else x

(* The word a[p, q) is exactly the string s *)
fn word_is {l:agz}{n:nat | n <= 1048576}{sl:nat} (a: !$A.arr(byte, l, 1048576), n: int n, p: Int, q: Int, s: string sl): bool =
  if q - p != g1u2i(string1_length(s)) then false else text_at(a, n, p, s)

fn is_ident_start (c: int): bool = (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c = 95

(* prfun prfn primplement praxi prval dataprop dataview stadef absprop *)
fn is_declaration_word {l:agz}{n:nat | n <= 1048576} (a: !$A.arr(byte, l, 1048576), n: int n, p: Int, q: Int): bool =
  word_is(a, n, p, q, "prfun") || word_is(a, n, p, q, "prfn") || word_is(a, n, p, q, "primplement")
  || word_is(a, n, p, q, "praxi") || word_is(a, n, p, q, "prval") || word_is(a, n, p, q, "dataprop")
  || word_is(a, n, p, q, "dataview") || word_is(a, n, p, q, "stadef") || word_is(a, n, p, q, "absprop")

(* the declaration words and propdef sortdef datasort *)
fn is_proof_word {l:agz}{n:nat | n <= 1048576} (a: !$A.arr(byte, l, 1048576), n: int n, p: Int, q: Int): bool =
  is_declaration_word(a, n, p, q) || word_is(a, n, p, q, "propdef") || word_is(a, n, p, q, "sortdef")
  || word_is(a, n, p, q, "datasort")

(* the declaration words and implement fun fn fnx val and *)
fn is_top_word {l:agz}{n:nat | n <= 1048576} (a: !$A.arr(byte, l, 1048576), n: int n, p: Int, q: Int): bool =
  is_declaration_word(a, n, p, q) || word_is(a, n, p, q, "implement") || word_is(a, n, p, q, "fun")
  || word_is(a, n, p, q, "fn") || word_is(a, n, p, q, "fnx") || word_is(a, n, p, q, "val") || word_is(a, n, p, q, "and")

(* After the braces `{..}` and the blanks that follow each *)
fun brace_groups {l:agz}{n:nat | n <= 1048576}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, e: Int): Int =
  if p >= n then ~1
  else if p >= e then ~1
  else if byte_in(a, n, p) = 123 then let
    val c = find_byte(a, n, p, e, 125)
  in
    if c < 0 then ~1
    else if c + 1 > n then ~1
    else brace_groups(a, n, skip_space(a, n, c + 1, e), e)
  end
  else p

(* After a keyword that ends at q: blanks, any `{..}` groups, then a name; the start of the name, or -1 *)
fn name_after {l:agz}{n:nat | n <= 1048576} (a: !$A.arr(byte, l, 1048576), n: int n, q: Int, e: Int): Int =
  if q < 0 then ~1
  else if q >= n then ~1
  else if q >= e then ~1
  else if ~is_space(byte_in(a, n, q)) then ~1
  else let
    val p = brace_groups(a, n, skip_space(a, n, q, e), e)
  in
    if p < 0 then ~1
    else if is_ident_start(byte_in(a, n, p)) then p
    else ~1
  end

(* DECL.search over the line [p, e): the start of the name of the first declaration word that has one, or -1 *)
fun decl_scan {l:agz}{n:nat | n <= 1048576}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, e: Int): Int =
  if p >= n then ~1
  else if p >= e then ~1
  else if is_word(byte_in(a, n, p)) then let
    val q = word_end(a, n, p + 1, e)
    val id = (if is_declaration_word(a, n, p, q) then name_after(a, n, q, e) else ~1): Int
  in
    if id >= 0 then id
    else decl_scan(a, n, q, e)
  end
  else decl_scan(a, n, p + 1, e)

#pub fn declared_name {l:agz}{n:nat | n <= 1048576} (a: !$A.arr(byte, l, 1048576), n: int n, ls: Int, le: Int): Int

implement declared_name (a, n, ls, le) = decl_scan(a, n, clamp_to(n, ls), le)

(* TOP_DECLARATION.match at the left margin of the line [ls, le): the start of the name, or -1 *)
#pub fn top_name {l:agz}{n:nat | n <= 1048576} (a: !$A.arr(byte, l, 1048576), n: int n, ls: Int, le: Int): Int

implement top_name (a, n, ls, le) = let
  val p0 = clamp_to(n, ls)
  val p = (if text_at(a, n, p0, "#pub") then p0 + 4 else p0): Int
in
  if p > p0 then
    (if p >= n then ~1
     else if p >= le then ~1
     else if is_space(byte_in(a, n, p)) then let
       val p1 = skip_space(a, n, clamp_to(n, p), le)
       val q = word_end(a, n, p1, le)
     in if is_top_word(a, n, p1, q) then name_after(a, n, q, le) else ~1 end
     else ~1)
  else let
    val q = word_end(a, n, p0, le)
  in if is_top_word(a, n, p0, q) then name_after(a, n, q, le) else ~1 end
end

(* The end of the name that starts at p *)
#pub fn name_stop {l:agz}{n:nat | n <= 1048576} (a: !$A.arr(byte, l, 1048576), n: int n, p: Int, le: Int): Int

implement name_stop (a, n, p, le) = name_end(a, n, clamp_to(n, p), le)

(* PROOF_LINE.match: the line begins a proof construct *)
#pub fn begins_proof {l:agz}{n:nat | n <= 1048576} (a: !$A.arr(byte, l, 1048576), n: int n, ls: Int, le: Int): bool

implement begins_proof (a, n, ls, le) = let
  val p0 = skip_space(a, n, clamp_to(n, ls), le)
in
  if text_at(a, n, p0, "#pub") then let
    val q0 = p0 + 4
  in
    if q0 >= n then false
    else if q0 >= le then false
    else if is_space(byte_in(a, n, q0)) then let
      val p1 = skip_space(a, n, clamp_to(n, q0), le)
      val q = word_end(a, n, p1, le)
    in is_proof_word(a, n, p1, q) end
    else false
  end
  else let
    val q = word_end(a, n, p0, le)
  in is_proof_word(a, n, p0, q) end
end

(* CONTINUATION.match at the first byte of the line *)
#pub fn continues {l:agz}{n:nat | n <= 1048576} (a: !$A.arr(byte, l, 1048576), n: int n, ls: Int, le: Int): bool

implement continues (a, n, ls, le) = let
  val p = clamp_to(n, ls)
  val q = word_end(a, n, p, le)
in
  word_is(a, n, p, q, "in") || word_is(a, n, p, q, "end") || word_is(a, n, p, q, "and")
  || word_is(a, n, p, q, "then") || word_is(a, n, p, q, "else") || word_is(a, n, p, q, "with")
end

(* The width of the blanks that begin the line *)
#pub fn indent_of {l:agz}{n:nat | n <= 1048576} (a: !$A.arr(byte, l, 1048576), n: int n, ls: Int, le: Int): Int

implement indent_of (a, n, ls, le) = let
  val p = clamp_to(n, ls)
in skip_space(a, n, p, le) - p end

(* ------------------------------------------------------------
   The static quantifiers of a line: `{..}` with a `:` or a `|` and no brace inside, `[..]` with a `|`
   and no bracket inside. The match that starts at or after p: its start and its end (exclusive), as
   the pair in two calls *)
(* ------------------------------------------------------------ *)

fun has_byte_in {l:agz}{n:nat | n <= 1048576}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, e: Int, c1: int, c2: int): bool =
  if p >= n then false
  else if p >= e then false
  else if byte_in(a, n, p) = c1 then true
  else if byte_in(a, n, p) = c2 then true
  else has_byte_in(a, n, p + 1, e, c1, c2)

(* The end of the run of bytes that are neither of two bytes *)
fun until_either {l:agz}{n:nat | n <= 1048576}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, e: Int, c1: int, c2: int): [q:nat | p <= q; q <= n] int q =
  if p >= n then p
  else if p >= e then p
  else if byte_in(a, n, p) = c1 then p
  else if byte_in(a, n, p) = c2 then p
  else until_either(a, n, p + 1, e, c1, c2)

(* The quantifier that starts at p exactly: its end (exclusive), or -1 *)
fn quantifier_at {l:agz}{n:nat | n <= 1048576}{p:nat | p <= n}
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, e: Int): Int =
  if p >= n then ~1
  else if p >= e then ~1
  else if byte_in(a, n, p) = 123 then let
    val q = until_either(a, n, p + 1, e, 123, 125)
  in
    if q >= n then ~1
    else if q >= e then ~1
    else if byte_in(a, n, q) != 125 then ~1
    else if has_byte_in(a, n, p + 1, q, 58, 124) then q + 1
    else ~1
  end
  else if byte_in(a, n, p) = 91 then let
    val q = until_either(a, n, p + 1, e, 91, 93)
  in
    if q >= n then ~1
    else if q >= e then ~1
    else if byte_in(a, n, q) != 93 then ~1
    else if has_byte_in(a, n, p + 1, q, 124, 124) then q + 1
    else ~1
  end
  else ~1

(* The first quantifier at or after p of the line that ends at e: its end, and its start is `quantifier_start` *)
fun quantifier_scan {l:agz}{n:nat | n <= 1048576}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, 1048576), n: int n, p: int p, e: Int): Int =
  if p >= n then ~1
  else if p >= e then ~1
  else let
    val q = quantifier_at(a, n, p, e)
  in
    if q >= 0 then p
    else quantifier_scan(a, n, p + 1, e)
  end

(* The start of the first quantifier at or after p, or -1 *)
#pub fn quantifier_from {l:agz}{n:nat | n <= 1048576} (a: !$A.arr(byte, l, 1048576), n: int n, p: Int, e: Int): Int

implement quantifier_from (a, n, p, e) = quantifier_scan(a, n, clamp_to(n, p), e)

(* The end of the quantifier that starts at p *)
#pub fn quantifier_stop {l:agz}{n:nat | n <= 1048576} (a: !$A.arr(byte, l, 1048576), n: int n, p: Int, e: Int): Int

implement quantifier_stop (a, n, p, e) = quantifier_at(a, n, clamp_to(n, p), e)
