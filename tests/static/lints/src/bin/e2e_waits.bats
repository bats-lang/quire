#target native

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use env as E
#use file as F
#use result as R

staload "lint_text.sats"

(* The fixed waits of e2e/ and the quarantine marks that name no ticket (quire#976, quire#1205; keyword: e2e waits,
   the lint that tests/static/e2e_waits.py was).

   * A fixed wait is `waitForTimeout(` or a sleep: `setTimeout(` (not `test.setTimeout(`, a test's budget) whose
     first argument is a bare function name (`setTimeout(r, 500)`, `setTimeout(resolve, 500)`) or an arrow that only
     resolves (`() => resolve()`, `() => { resolve(); }`, with the resolver named r, res, resolve, done, ok or
     fulfill), and whose delay is not 0 (a 0 is a yield to the event loop). A timer with a body of its own is a
     limit, not a sleep. A timer whose handle is kept (`limit = setTimeout(`) is a limit when `clearTimeout(limit)` is
     within 15 lines either side of it; a kept handle never cleared is a sleep. A wait is for an event, with the
     test's budget as the limit.
   * The one span helper, `const lasting = ...`, may be defined once in e2e/ (an instrument's own duration or cadence,
     not a wait for a step); its definition is not a wait, its calls are printed as spans, and a second definition is
     a finding.
   * A test failure that gets a p0 ticket is marked `test.fixme('#N ...', ...)` (or `test.fixme(true, '#N ...')`) in the
     commit that files it: a `.fixme(` whose first argument is neither is a finding.
   * Lines whose first non-space text is a comment mark (two slashes, a star, a slash and a star) are not code.
   * No allowance list: quire#985 migrated every wait, so the list (tests/static/e2e_waits_allowed.tsv) held none and
     is gone with the Python; a wait is refused wherever it is.

   usage: e2e_waits [<root holding e2e/>]   (default: the current directory)
   The last line is `<n> fixed waits in <k> files of e2e/, <m> refused`; the verdict is m = 0 (a bats program has no
   exit status to set, so run.sh reads the line, as for among and anchors). A file over 1048575 bytes or one that
   cannot be read is refused as its own case, never read cut; a directory nested deeper than 16 levels is refused.
   What differs from the Python, each a refusal or a reading where the Python raised or read differently: a line is
   split at a newline only (the Python's text mode also took a carriage return as a line end); a space and a word
   character are ASCII ones (a byte over 127 is neither); a directory is entered by reading it (a symbolic link to a
   directory is followed, os.walk lists it and does not enter it); the text of a finding is cut at 80 UTF-8 characters. *)

val g_total = ref<int>(0)
val g_files_with = ref<int>(0)
val g_file_waits = ref<int>(0)
val g_defined = ref<int>(0)
val g_refused = ref<int>(0)
val g_printed = ref<int>(0)
val g_kept_from = ref<[i:int] int i>(0)
val g_kept_to = ref<[i:int] int i>(0)

fn is_word (c: int): bool = (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c = 95

(* A character of an identifier: a word character or a dollar *)
fn is_name (c: int): bool = is_word(c) || c = 36

fn is_digit (c: int): bool = c >= 48 && c <= 57

fn is_quote (c: int): bool = c = 39 || c = 34 || c = 96

(* ============================================================
   Scanning a line a[p, e) (the line is within a[0, n))
   ============================================================ *)

fun skip_ws_loop {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:nat | i <= e} .<e - i>.
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i): [q:nat | q <= e] int q =
  if i >= e then e
  else if is_space(byte_in(a, n, i)) then skip_ws_loop(a, n, e, i + 1)
  else i

(* The first position at or after i, and before e, that is not a space, or e *)
fn skip_ws {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:int}
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i): [q:nat | q <= e] int q =
  if i >= e then e
  else if i < 0 then skip_ws_loop(a, n, e, 0)
  else skip_ws_loop(a, n, e, i)

(* The text s is the bytes of the line at i *)
fn text_in {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:int}{sl:nat}
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i, s: string sl): bool = let
  val slen = g1u2i(string1_length(s))
in
  if i < 0 then false
  else if i + slen <= e then has_text_at(a, n, i, s, slen, 0)
  else false
end

(* The end of the run of word characters (or, with dollar, identifier characters) from i *)
fun run_end_loop {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:nat | i <= e} .<e - i>.
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i, dollar: bool): [q:nat | i <= q; q <= e] int q =
  if i >= e then e
  else if (if dollar then is_name(byte_in(a, n, i)) else is_word(byte_in(a, n, i))) then run_end_loop(a, n, e, i + 1, dollar)
  else i

(* The line starts, after its spaces, with a comment mark: it is not code *)
fn is_comment_line {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{p:int}
  (a: !$A.arr(byte, l, m), n: int n, e: int e, p: int p): bool = let
  val q = skip_ws(a, n, e, p)
in
  text_in(a, n, e, q, "//") || text_in(a, n, e, q, "*") || text_in(a, n, e, q, "/*")
end

(* ============================================================
   waitForTimeout(
   ============================================================ *)

fun has_wait_for_timeout {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:nat | i <= e} .<e - i>.
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i): bool =
  if i >= e then false
  else if byte_in(a, n, i) = 119 && ~is_word(byte_in(a, n, i - 1)) && text_in(a, n, e, i, "waitForTimeout") then let
    val j = skip_ws(a, n, e, i + 14)
  in
    if j < e && byte_in(a, n, j) = 40 then true else has_wait_for_timeout(a, n, e, i + 1)
  end
  else has_wait_for_timeout(a, n, e, i + 1)

(* ============================================================
   setTimeout( with a bare function or a resolving arrow, and a delay that is not 0
   ============================================================ *)

(* After the comma at the position j - 1: the delay is not a 0 followed by a comma or a closing parenthesis *)
fn not_zero_delay {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:int}
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i): bool = let
  val j = skip_ws(a, n, e, i)
in
  if j < e && byte_in(a, n, j) = 48 then let
    val k = skip_ws(a, n, e, j + 1)
  in
    ~(k < e && (byte_in(a, n, k) = 44 || byte_in(a, n, k) = 41))
  end
  else true
end

(* Spaces, a comma, and then a delay that is not 0 *)
fn comma_then_delay {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:int}
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i): bool = let
  val j = skip_ws(a, n, e, i)
in
  if j < e && byte_in(a, n, j) = 44 then not_zero_delay(a, n, e, j + 1) else false
end

(* The bytes [from, upto) are one of the names a promise's resolver has *)
fn resolver_name {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{from:int}{upto:int}
  (a: !$A.arr(byte, l, m), n: int n, e: int e, from: int from, upto: int upto): bool = let
  val len = upto - from
in
  (len = 1 && text_in(a, n, e, from, "r")) || (len = 3 && text_in(a, n, e, from, "res"))
    || (len = 7 && text_in(a, n, e, from, "resolve")) || (len = 4 && text_in(a, n, e, from, "done"))
    || (len = 2 && text_in(a, n, e, from, "ok")) || (len = 7 && text_in(a, n, e, from, "fulfill"))
end

(* Spaces, an opening parenthesis, spaces and a closing one from i: the position after it, or -1 *)
fn empty_call {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:int}
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i): [q:int] int q = let
  val j = skip_ws(a, n, e, i)
in
  if j < e && byte_in(a, n, j) = 40 then let
    val k = skip_ws(a, n, e, j + 1)
  in
    if k < e && byte_in(a, n, k) = 41 then k + 1 else ~1
  end
  else ~1
end

(* What follows the arrow of `() =>`: a resolver called, or a braced body that only calls it, then the comma and the delay *)
fn arrow_body {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{k:nat | k <= e}
  (a: !$A.arr(byte, l, m), n: int n, e: int e, k: int k): bool =
  if k >= e then false
  else if byte_in(a, n, k) = 123 then let
    val s = skip_ws(a, n, e, k + 1)
    val r = run_end_loop(a, n, e, s, false)
  in
    if ~resolver_name(a, n, e, s, r) then false
    else let
      val c = empty_call(a, n, e, r)
    in
      if c < 0 then false
      else let
        val s1 = skip_ws(a, n, e, c)
        val s2 = (if s1 < e && byte_in(a, n, s1) = 59 then s1 + 1 else s1): [q:int] int q
        val s3 = skip_ws(a, n, e, s2)
      in
        if s3 < e && byte_in(a, n, s3) = 125 then comma_then_delay(a, n, e, s3 + 1) else false
      end
    end
  end
  else let
    val r = run_end_loop(a, n, e, k, false)
  in
    if ~resolver_name(a, n, e, k, r) then false
    else let
      val c = empty_call(a, n, e, r)
    in
      if c < 0 then false else comma_then_delay(a, n, e, c)
    end
  end

(* The text setTimeout is at i, with its spaces and an opening parenthesis: its first argument makes it a sleep *)
fn sleep_here {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:int}
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i): bool = let
  val j = skip_ws(a, n, e, i + 10)
in
  if j >= e then false
  else if byte_in(a, n, j) <> 40 then false
  else let
    val k = skip_ws(a, n, e, j + 1)
    val c = byte_in(a, n, k)
  in
    if k >= e then false
    else if c = 95 || c = 36 || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) then let
      val r = run_end_loop(a, n, e, k, true)
    in comma_then_delay(a, n, e, r) end
    else if c = 40 then let
      val k2 = skip_ws(a, n, e, k + 1)
    in
      if k2 < e && byte_in(a, n, k2) = 41 then let
        val k3 = skip_ws(a, n, e, k2 + 1)
      in
        if text_in(a, n, e, k3, "=>") then arrow_body(a, n, e, skip_ws(a, n, e, k3 + 2)) else false
      end
      else false
    end
    else false
  end
end

fun has_sleep {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:nat | i <= e} .<e - i>.
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i): bool =
  if i >= e then false
  else if byte_in(a, n, i) = 115 && ~is_word(byte_in(a, n, i - 1)) && byte_in(a, n, i - 1) <> 46
    && text_in(a, n, e, i, "setTimeout") && sleep_here(a, n, e, i) then true
  else has_sleep(a, n, e, i + 1)

(* ============================================================
   The span helper: `const lasting =` and `lasting(...)`
   ============================================================ *)

fn def_at {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:int}
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i): bool =
  if ~(byte_in(a, n, i) = 99 && ~is_word(byte_in(a, n, i - 1)) && text_in(a, n, e, i, "const")) then false
  else if ~(i + 5 < e && is_space(byte_in(a, n, i + 5))) then false
  else let
    val k = skip_ws(a, n, e, i + 5)
  in
    if text_in(a, n, e, k, "lasting") then let
      val q = skip_ws(a, n, e, k + 7)
    in q < e && byte_in(a, n, q) = 61 end
    else false
  end

fun has_def {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:nat | i <= e} .<e - i>.
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i): bool =
  if i >= e then false
  else if def_at(a, n, e, i) then true
  else has_def(a, n, e, i + 1)

(* The position of the first closing parenthesis at or after i, or -1 *)
fun find_close_loop {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:nat | i <= e} .<e - i>.
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i): [q:int | ~1 <= q; q < e] int q =
  if i >= e then ~1
  else if byte_in(a, n, i) = 41 then i
  else find_close_loop(a, n, e, i + 1)

(* ============================================================
   A kept handle: `name = setTimeout(` and a clearTimeout of the name within 15 lines
   ============================================================ *)

fn kept_match {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{j:int}
  (a: !$A.arr(byte, l, m), n: int n, e: int e, j: int j): bool = let
  val k = skip_ws(a, n, e, j)
in
  if k < e && byte_in(a, n, k) = 61 then let
    val k2 = skip_ws(a, n, e, k + 1)
  in
    if text_in(a, n, e, k2, "setTimeout") then let
      val k3 = skip_ws(a, n, e, k2 + 10)
    in k3 < e && byte_in(a, n, k3) = 40 end
    else false
  end
  else false
end

fn next_from {e:nat}{i:nat | i < e}{j:nat | i <= j; j <= e} (i: int i, j: int j): [q:nat | i < q; q <= e] int q =
  if j > i then j else i + 1

(* The first identifier of the line that is followed by `= setTimeout(`: its bytes are kept in g_kept_from and g_kept_to *)
fun kept_find {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:nat | i <= e} .<e - i>.
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i): bool =
  if i >= e then false
  else if is_name(byte_in(a, n, i)) then let
    val j = run_end_loop(a, n, e, i, true)
  in
    if kept_match(a, n, e, j) then let
      val () = !g_kept_from := i
      val () = !g_kept_to := j
    in true end
    else kept_find(a, n, e, next_from{e}(i, j))
  end
  else kept_find(a, n, e, i + 1)

fun range_eq {l:agz}{m:pos}{n:nat | n <= m}{x:int}{y:int}{len:nat}{j:nat | j <= len} .<len - j>.
  (a: !$A.arr(byte, l, m), n: int n, x: int x, y: int y, len: int len, j: int j): bool =
  if j >= len then true
  else if byte_in(a, n, x + j) = byte_in(a, n, y + j) then range_eq(a, n, x, y, len, j + 1)
  else false

(* clearTimeout, spaces, an opening parenthesis, spaces, the name, spaces, a closing parenthesis, at i *)
fn clear_at {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:int}{from:int}{upto:int}
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i, from: int from, upto: int upto): bool =
  if ~(byte_in(a, n, i) = 99 && ~is_word(byte_in(a, n, i - 1)) && text_in(a, n, e, i, "clearTimeout")) then false
  else let
    val j = skip_ws(a, n, e, i + 12)
  in
    if j < e && byte_in(a, n, j) = 40 then let
      val k = skip_ws(a, n, e, j + 1)
      val len = upto - from
    in
      if len < 0 then false
      else if k + len <= e && range_eq(a, n, k, from, len, 0) then let
        val q = skip_ws(a, n, e, k + len)
      in q < e && byte_in(a, n, q) = 41 end
      else false
    end
    else false
  end

fun line_clears {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:nat | i <= e}{from:int}{upto:int} .<e - i>.
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i, from: int from, upto: int upto): bool =
  if i >= e then false
  else if clear_at(a, n, e, i, from, upto) then true
  else line_clears(a, n, e, i + 1, from, upto)

(* The start of the line that holds position i *)
fun line_start {l:agz}{m:pos}{n:nat | n <= m}{i:nat} .<i>.
  (a: !$A.arr(byte, l, m), n: int n, i: int i): [q:nat | q <= i] int q =
  if i <= 0 then 0
  else if byte_in(a, n, i - 1) = 10 then i
  else line_start(a, n, i - 1)

(* The start of the line k lines before the line that starts at p, or the first line *)
fun back_lines {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}{k:nat} .<p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p, k: int k): [q:nat | q <= p] int q =
  if k <= 0 then p
  else if p <= 0 then 0
  else back_lines(a, n, line_start(a, n, p - 1), k - 1)

(* The start of the line k lines after the line that starts at p, or n *)
fun forward_lines {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}{k:nat} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p, k: int k): [q:nat | q <= n] int q =
  if k <= 0 then p
  else if p >= n then n
  else let
    val e = line_end(a, n, p)
  in
    if e >= n then n else forward_lines(a, n, e + 1, k - 1)
  end

(* Some code line that starts before limit, from p on, clears the name a[from, upto) *)
fun window_clears {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}{limit:int}{from:int}{upto:int} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p, limit: int limit, from: int from, upto: int upto): bool =
  if p >= limit then false
  else if p >= n then false
  else let
    val e = line_end(a, n, p)
  in
    if ~is_comment_line(a, n, e, p) && line_clears(a, n, e, p, from, upto) then true
    else if e >= n then false
    else window_clears(a, n, e + 1, limit, from, upto)
  end

(* ============================================================
   The verdicts on one line
   ============================================================ *)

(* A fixed wait: waitForTimeout, or a sleep that is not the span helper's and not a limit whose handle is cleared *)
fn is_wait_line {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{p:nat | p <= e}
  (a: !$A.arr(byte, l, m), n: int n, e: int e, p: int p): bool =
  if is_comment_line(a, n, e, p) then false
  else if has_wait_for_timeout(a, n, e, p) then true
  else if ~has_sleep(a, n, e, p) then false
  else if has_def(a, n, e, p) then false
  else if kept_find(a, n, e, p) then
    ~window_clears(a, n, back_lines(a, n, p, 15), forward_lines(a, n, p, 16), !g_kept_from, !g_kept_to)
  else true

(* The first argument of `.fixme(` at i (just after the parenthesis) is a string that holds a ticket, with or without a leading `true,` *)
fun hash_digit_loop {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:nat | i <= e} .<e - i>.
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i): bool =
  if i >= e then false
  else if byte_in(a, n, i) = 35 && is_digit(byte_in(a, n, i + 1)) && i + 1 < e then true
  else hash_digit_loop(a, n, e, i + 1)

fn fixme_good {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:int}
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i): bool = let
  val j = skip_ws(a, n, e, i)
  val q = (if text_in(a, n, e, j, "true") then let
      val k = skip_ws(a, n, e, j + 4)
    in
      if k < e && byte_in(a, n, k) = 44 then skip_ws(a, n, e, k + 1) else ~1
    end
    else j): [q:int] int q
in
  if q < 0 then false
  else if q >= e then false
  else if ~is_quote(byte_in(a, n, q)) then false
  else hash_digit_loop(a, n, e, q + 1)
end

(* 0 no `.fixme(` on the line, 1 some and none of them good, 2 a good one *)
fun fixme_state {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:nat | i <= e} .<e - i>.
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i, st: int): int =
  if i >= e then st
  else if byte_in(a, n, i) = 46 && text_in(a, n, e, i, ".fixme") then let
    val j = skip_ws(a, n, e, i + 6)
  in
    if j < e && byte_in(a, n, j) = 40 then
      (if fixme_good(a, n, e, j + 1) then 2
       else fixme_state(a, n, e, i + 1, (if st = 0 then 1 else st)))
    else fixme_state(a, n, e, i + 1, st)
  end
  else fixme_state(a, n, e, i + 1, st)

(* ============================================================
   Printing
   ============================================================ *)

fn say_at {lr:agz}{rn:nat | rn <= 8191} (rel: !$A.arr(byte, lr, 8192), rn: int rn, number: int): void = let
  val () = print_span(rel, 8192, 0, rn)
in print! (":", number, ": ") end

(* a[from, e) cut after 80 UTF-8 characters *)
fun print_cut {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:nat | i <= e} .<e - i>.
  (a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i, seen: int): void =
  if i >= e then ()
  else let
    val c = byte_in(a, n, i)
    val continuation = c >= 128 && c < 192
  in
    if ~continuation && seen >= 80 then ()
    else let
      val () = print_char(int2char0(c))
    in print_cut(a, n, e, i + 1, (if continuation then seen else seen + 1)) end
  end

(* The larger of two positions that are within e *)
fn larger {e:nat}{s:nat | s <= e}{t:nat | t <= e} (s: int s, t: int t): [q:nat | s <= q; q <= e] int q =
  if t < s then s else t

fn say_wait {lr:agz}{rn:nat | rn <= 8191}{l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{p:nat | p <= e}
  (rel: !$A.arr(byte, lr, 8192), rn: int rn, a: !$A.arr(byte, l, m), n: int n, e: int e, p: int p, number: int): void = let
  val () = say_at(rel, rn, number)
  val () = print! ("a fixed wait (")
  val s = skip_ws(a, n, e, p)
  val t = trim_end(a, n, e)
  val () = print_cut(a, n, larger{e}(s, t), s, 0)
  val () = println! ("): wait for an event with the test's budget as the limit (quire#976)")
  val () = !g_file_waits := !g_file_waits + 1
  val () = !g_refused := !g_refused + 1
in () end

fn say_fixme {lr:agz}{rn:nat | rn <= 8191} (rel: !$A.arr(byte, lr, 8192), rn: int rn, number: int): void = let
  val () = say_at(rel, rn, number)
  val () = println! ("a quarantine mark is `test.fixme('#N what fails', ...)` (or `test.fixme(true, '#N ...')` in the body): it names its ticket and holds no condition but true, so it holds on every project (quire#976)")
  val () = !g_refused := !g_refused + 1
in () end

(* `span: <file>:<line>: lasting(<argument>)`: the argument is the bytes up to the first closing parenthesis, without its spaces *)
fn say_span {lr:agz}{rn:nat | rn <= 8191}{l:agz}{m:pos}{n:nat | n <= m}{c:nat | c <= n}{s:nat | s <= c}
  (rel: !$A.arr(byte, lr, 8192), rn: int rn, a: !$A.arr(byte, l, m), n: int n, c: int c, s: int s, number: int): void = let
  val () = print! ("span: ")
  val () = say_at(rel, rn, number)
  val () = print! ("lasting(")
  val first = skip_ws(a, n, c, s)
  val last = trim_end(a, n, c)
  val () = print_span(a, n, first, (if last < first then first else last))
in println! (") (an instrument's own duration or cadence, not a wait for a step)") end

(* ============================================================
   One file, in the passes of the run: 0 the findings, 2 the files that define the span helper, 3 the spans
   ============================================================ *)

fun waits_pass {lr:agz}{rn:nat | rn <= 8191}{l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (rel: !$A.arr(byte, lr, 8192), rn: int rn, a: !$A.arr(byte, l, m), n: int n, p: int p, number: int): void = let
  val e = line_end(a, n, p)
  val () = (if is_wait_line(a, n, e, p) then say_wait(rel, rn, a, n, e, p, number) else ())
in
  if e >= n then () else waits_pass(rel, rn, a, n, e + 1, number + 1)
end

fun fixme_pass {lr:agz}{rn:nat | rn <= 8191}{l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (rel: !$A.arr(byte, lr, 8192), rn: int rn, a: !$A.arr(byte, l, m), n: int n, p: int p, number: int): void = let
  val e = line_end(a, n, p)
  val () = (if is_comment_line(a, n, e, p) then ()
    else if fixme_state(a, n, e, p, 0) = 1 then say_fixme(rel, rn, number)
    else ())
in
  if e >= n then () else fixme_pass(rel, rn, a, n, e + 1, number + 1)
end

(* The lines that define the span helper: counted, or (printing) their file named once for each *)
fun defs_pass {lr:agz}{rn:nat | rn <= 8191}{l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (rel: !$A.arr(byte, lr, 8192), rn: int rn, a: !$A.arr(byte, l, m), n: int n, p: int p, naming: bool): void = let
  val e = line_end(a, n, p)
  val () = (if ~is_comment_line(a, n, e, p) && has_def(a, n, e, p) then
      (if naming then let
         val () = (if !g_printed > 0 then print! (", ") else ())
         val () = print_span(rel, 8192, 0, rn)
       in !g_printed := !g_printed + 1 end
       else !g_defined := !g_defined + 1)
    else ())
in
  if e >= n then () else defs_pass(rel, rn, a, n, e + 1, naming)
end

fun spans_scan {lr:agz}{rn:nat | rn <= 8191}{l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:nat | i <= e} .<e - i>.
  (rel: !$A.arr(byte, lr, 8192), rn: int rn, a: !$A.arr(byte, l, m), n: int n, e: int e, i: int i, number: int): void =
  if i >= e then ()
  else if byte_in(a, n, i) = 108 && ~is_word(byte_in(a, n, i - 1)) && byte_in(a, n, i - 1) <> 46
    && text_in(a, n, e, i, "lasting") then let
    val j = skip_ws(a, n, e, i + 7)
  in
    if j >= e then spans_scan(rel, rn, a, n, e, i + 1, number)
    else if byte_in(a, n, j) = 40 then let
      val c = find_close_loop(a, n, e, j + 1)
    in
      if c > j then (if c > i then let
          val () = say_span(rel, rn, a, n, c, j + 1, number)
        in spans_scan(rel, rn, a, n, e, c + 1, number) end
        else spans_scan(rel, rn, a, n, e, i + 1, number))
      else spans_scan(rel, rn, a, n, e, i + 1, number)
    end
    else spans_scan(rel, rn, a, n, e, i + 1, number)
  end
  else spans_scan(rel, rn, a, n, e, i + 1, number)

fun spans_pass {lr:agz}{rn:nat | rn <= 8191}{l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (rel: !$A.arr(byte, lr, 8192), rn: int rn, a: !$A.arr(byte, l, m), n: int n, p: int p, number: int): void = let
  val e = line_end(a, n, p)
  val () = (if is_comment_line(a, n, e, p) then ()
    else if has_def(a, n, e, p) then ()
    else spans_scan(rel, rn, a, n, e, p, number))
in
  if e >= n then () else spans_pass(rel, rn, a, n, e + 1, number + 1)
end

fn analyze_text {lr:agz}{rn:nat | rn <= 8191}{l:agz}{m:pos}{n:nat | n <= m}
  (mode: int, rel: !$A.arr(byte, lr, 8192), rn: int rn, a: !$A.arr(byte, l, m), n: int n): void =
  if mode = 0 then let
    val () = !g_file_waits := 0
    val () = waits_pass(rel, rn, a, n, 0, 1)
    val () = (if !g_file_waits > 0 then !g_files_with := !g_files_with + 1 else ())
    val () = !g_total := !g_total + !g_file_waits
    val () = fixme_pass(rel, rn, a, n, 0, 1)
  in defs_pass(rel, rn, a, n, 0, false) end
  else if mode = 2 then defs_pass(rel, rn, a, n, 0, true)
  else spans_pass(rel, rn, a, n, 0, 1)

(* ============================================================
   The paths and the walk: files of a directory by name, then its directories by name (os.walk's order)
   ============================================================ *)

fn say_refusal {lr:agz}{rn:nat | rn <= 8191} (mode: int, rel: !$A.arr(byte, lr, 8192), rn: int rn, why: string): void =
  if mode = 0 then let
    val () = print_span(rel, 8192, 0, rn)
    val () = println! (": ", why)
  in !g_refused := !g_refused + 1 end
  else ()

(* The path of the directory the run starts in, then `/`, then rel *)
fn full_of {lroot:agz}{rootn:nat | rootn <= 4096}{lr:agz}{rn:nat | rn <= 8191}
  (root: !$A.arr(byte, lroot, 4096), rootn: int rootn, rel: !$A.arr(byte, lr, 8192), rn: int rn)
  : [l:agz][q:nat | q <= 8192] @($A.arr(byte, l, 8192), int q) = let
  val path = new_path()
  val p1 = path_add_bytes(path, 0, root, rootn)
  val p2 = path_add_text(path, p1, "/")
  val p3 = path_add_range(path, p2, rel, rn, 0, rn)
in @(path, p3) end

(* rel, a slash and the name *)
fn child_rel {lr:agz}{rn:nat | rn <= 8191}{lb:agz}{k:nat | k < 1024}
  (rel: !$A.arr(byte, lr, 8192), rn: int rn, name: !$A.arr(byte, lb, 1024), k: int k)
  : [l:agz][q:nat | q <= 8192] @($A.arr(byte, l, 8192), int q) = let
  val path = new_path()
  val p1 = path_add_range(path, 0, rel, rn, 0, rn)
  val p2 = path_add_text(path, p1, "/")
  val p3 = path_add_bytes(path, p2, name, k)
in @(path, p3) end

fn analyze_path {lroot:agz}{rootn:nat | rootn <= 4096}{lr:agz}{rn:nat | rn <= 8191}
  (mode: int, root: !$A.arr(byte, lroot, 4096), rootn: int rootn, rel: !$A.arr(byte, lr, 8192), rn: int rn): void = let
  val @(path, p) = full_of(root, rootn, rel, rn)
in
  if p >= 8192 then let
    val () = $A.free<byte>(path)
  in say_refusal(mode, rel, rn, "the path does not fit in 8191 bytes") end
  else
    case+ read_large(path) of
    | ~small_absent() => ()
    | ~small_too_large() => say_refusal(mode, rel, rn, "the file is larger than 1048575 bytes: it is not read")
    | ~small_unreadable(e) =>
      if mode = 0 then let
        val () = print_span(rel, 8192, 0, rn)
        val () = println! (": the file cannot be read: ", $F.io_error_text(e))
      in !g_refused := !g_refused + 1 end
      else ()
    | ~small_ok(a, n) => let
        val () = analyze_text(mode, rel, rn, a, n)
      in $A.free<byte>(a) end
end

fn is_directory {lroot:agz}{rootn:nat | rootn <= 4096}{lr:agz}{rn:nat | rn <= 8191}
  (root: !$A.arr(byte, lroot, 4096), rootn: int rootn, rel: !$A.arr(byte, lr, 8192), rn: int rn): bool = let
  val @(path, p) = full_of(root, rootn, rel, rn)
in
  if p >= 8192 then let
    val () = $A.free<byte>(path)
  in false end
  else
    case+ read_directory(path) of
    | ~$R.err(_) => false
    | ~$R.ok(es) => let
        val () = $F.entries_free(es)
      in true end
end

fn ends_with {l:agz}{k:nat | k < 1024}{sl:nat} (name: !$A.arr(byte, l, 1024), k: int k, s: string sl): bool = let
  val slen = g1u2i(string1_length(s))
in
  if k >= slen then has_text_at(name, 1024, k - slen, s, slen, 0) else false
end

fn is_source_name {l:agz}{k:nat | k < 1024} (name: !$A.arr(byte, l, 1024), k: int k): bool =
  ends_with(name, k, ".js") || ends_with(name, k, ".mjs") || ends_with(name, k, ".cjs")

fn is_node_modules {l:agz}{k:nat | k < 1024} (name: !$A.arr(byte, l, 1024), k: int k): bool =
  if k = 12 then has_text_at(name, 1024, 0, "node_modules", 12, 0) else false

(* The sources among the entries of the directory rel *)
fun files_loop {lroot:agz}{rootn:nat | rootn <= 4096}{lr:agz}{rn:nat | rn <= 8191}{n:nat}{i:nat | i <= n} .<n - i>.
  (mode: int, root: !$A.arr(byte, lroot, 4096), rootn: int rootn, rel: !$A.arr(byte, lr, 8192), rn: int rn,
   es: !$F.entries(n), n: int n, i: int i): void =
  if i >= n then ()
  else let
    val @(name, k) = entry_name(es, i)
    val () = (if is_dot_name(name, k) then ()
      else if ~is_source_name(name, k) then ()
      else let
        val @(rel2, q) = child_rel(rel, rn, name, k)
        val () = (if q >= 8192 then say_refusal(mode, rel, rn, "a name below it does not fit in a path of 8191 bytes")
          else analyze_path(mode, root, rootn, rel2, q))
      in $A.free<byte>(rel2) end)
    val () = $A.free<byte>(name)
  in files_loop(mode, root, rootn, rel, rn, es, n, i + 1) end

(* The directory rel: its sources, then each directory below it but node_modules *)
fun walk_dir {lroot:agz}{rootn:nat | rootn <= 4096}{lr:agz}{rn:nat | rn <= 8191}{d:nat} .<d, 1, 0>.
  (mode: int, root: !$A.arr(byte, lroot, 4096), rootn: int rootn, rel: !$A.arr(byte, lr, 8192), rn: int rn, depth: int d): void = let
  val @(path, p) = full_of(root, rootn, rel, rn)
in
  if p >= 8192 then let
    val () = $A.free<byte>(path)
  in say_refusal(mode, rel, rn, "the path does not fit in 8191 bytes") end
  else
    case+ read_directory(path) of
    | ~$R.err(e) => (case+ e of
        | $F.NotFound() => ()
        | $F.NotADirectory() => ()
        | _ =>
          if mode = 0 then let
            val () = print_span(rel, 8192, 0, rn)
            val () = println! (": cannot list the directory: ", $F.io_error_text(e))
          in !g_refused := !g_refused + 1 end
          else ())
    | ~$R.ok(es) => let
        val n = $F.entries_count(es)
        val () = files_loop(mode, root, rootn, rel, rn, es, n, 0)
        val () = dirs_loop(mode, root, rootn, rel, rn, depth, es, n, 0)
      in $F.entries_free(es) end
end

and dirs_loop {lroot:agz}{rootn:nat | rootn <= 4096}{lr:agz}{rn:nat | rn <= 8191}{d:nat}{n:nat}{i:nat | i <= n} .<d, 0, n - i>.
  (mode: int, root: !$A.arr(byte, lroot, 4096), rootn: int rootn, rel: !$A.arr(byte, lr, 8192), rn: int rn,
   depth: int d, es: !$F.entries(n), n: int n, i: int i): void =
  if i >= n then ()
  else let
    val @(name, k) = entry_name(es, i)
    val () = (if is_dot_name(name, k) then ()
      else if is_node_modules(name, k) then ()
      else let
        val @(rel2, q) = child_rel(rel, rn, name, k)
        val () = (if q >= 8192 then say_refusal(mode, rel, rn, "a name below it does not fit in a path of 8191 bytes")
          else if depth <= 0 then
            (if is_directory(root, rootn, rel2, q) then say_refusal(mode, rel2, q, "nested deeper than 16 directories: it is not read") else ())
          else walk_dir(mode, root, rootn, rel2, q, depth - 1))
      in $A.free<byte>(rel2) end)
    val () = $A.free<byte>(name)
  in dirs_loop(mode, root, rootn, rel, rn, depth, es, n, i + 1) end

(* ============================================================
   The run
   ============================================================ *)

(* A second definition of the span helper is a finding, with the files that define it *)
fn say_definitions {lroot:agz}{rootn:nat | rootn <= 4096}{lr:agz}{rn:nat | rn <= 8191}
  (root: !$A.arr(byte, lroot, 4096), rootn: int rootn, rel: !$A.arr(byte, lr, 8192), rn: int rn): void = let
  val defined = !g_defined
in
  if defined > 1 then let
    val () = print! ("the span helper `lasting` is defined ", defined, " times (")
    val () = walk_dir(2, root, rootn, rel, rn, 16)
    val () = println! ("): one definition, imported (quire#976)")
  in !g_refused := !g_refused + 1 end
  else ()
end

fn run_root {lroot:agz}{rootn:nat | rootn <= 4096} (root: !$A.arr(byte, lroot, 4096), rootn: int rootn): void = let
  val rel = new_path()
  val rn = path_add_text(rel, 0, "e2e")
in
  if rn >= 8192 then $A.free<byte>(rel)
  else let
    val () = walk_dir(0, root, rootn, rel, rn, 16)
    val () = say_definitions(root, rootn, rel, rn)
    val () = walk_dir(3, root, rootn, rel, rn, 16)
    val () = println! (!g_total, " fixed waits in ", !g_files_with, " files of e2e/, ", !g_refused, " refused")
  in $A.free<byte>(rel) end
end

(* The first argument as the root, or "." *)
fn root_of {l:agz}{n:nat | n <= 4096} (args: !$A.arr(byte, l, 4096), n: int n)
  : [lr:agz][k:nat | k <= 4096] @($A.arr(byte, lr, 4096), int k) = let
  val s = arg_start(args, n, 0, 1)
in
  if s >= n then let
    val dir = $A.alloc<byte>(4096)
    val () = $A.set<byte>(dir, 0, $A.int2byte($AR.low_byte(46)))
  in @(dir, 1) end
  else arg_copy(args, n, s, arg_end(args, n, s))
end

fn run_args {l:agz}{n:nat | n <= 4096} (args: !$A.arr(byte, l, 4096), n: int n): void =
  if n >= 4096 then println! ("the arguments are longer than 4095 bytes")
  else let
    val @(root, rootn) = root_of(args, n)
    val () = run_root(root, rootn)
  in $A.free<byte>(root) end

fn run_main {l:agz} (args: $A.arr(byte, l, 4096)): void = let
  val () = (case+ $E.args_read(args, 4096) of
    | ~$R.none() => println! ("usage: e2e_waits [<root holding e2e/>]")
    | ~$R.some(n) => run_args(args, n))
in $A.free<byte>(args) end

implement main0 () = run_main($A.alloc<byte>(4096))
