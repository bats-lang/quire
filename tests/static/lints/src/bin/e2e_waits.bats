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
     within WINDOW_LINES lines either side of it; a kept handle never cleared is a sleep. A wait is for an event, with
     the test's budget as the limit.
   * The one span helper, `const lasting = ...`, may be defined once in e2e/ (an instrument's own duration or cadence,
     not a wait for a step); its definition is not a wait, its calls are printed as spans, and a second definition is
     a finding.
   * A test failure that gets a p0 ticket is marked `test.fixme('#N ...', ...)` (or `test.fixme(true, '#N ...')`) in the
     commit that files it: a `.fixme(` whose first argument is neither is a finding.
   * Lines whose first non-space text is a comment mark (two slashes, a star, a slash and a star) are not code.
   * No allowance list: quire#985 migrated every wait, so the list (tests/static/e2e_waits_allowed.tsv) held none and
     is gone with the Python; a wait is refused wherever it is.

   usage: e2e_waits [<root holding e2e/>]   (default: the current directory)
   The last line is `<n> fixed waits in <k> files of e2e/, <m> refused`, and the exit status is 1 when m > 0 (as
   among's and anchors'). A file over LARGE_TEXT_MOST bytes, one that cannot be read and one that changed while it
   was read are refused as their own case, never read cut; a directory nested deeper than DEPTH_MOST levels is refused.
   What differs from the Python, each a refusal or a reading where the Python raised or read differently: a line is
   split at a newline only (the Python's text mode also took a carriage return as a line end); a space and a word
   character are ASCII ones (a byte over 127 is neither); a directory is entered by reading it (a symbolic link to a
   directory is followed, os.walk lists it and does not enter it); the text of a finding is cut at CUT_CHARACTERS
   UTF-8 characters. *)

(* The bytes this lint compares with that lint_text does not name *)
#define BYTE_HASH 35
#define BYTE_DOLLAR 36
#define BYTE_COMMA 44
#define BYTE_SEMICOLON 59
#define BYTE_EQUALS 61
#define BYTE_CAPITAL_A 65
#define BYTE_CAPITAL_Z 90
#define BYTE_UNDERSCORE 95
#define BYTE_BACKTICK 96
#define BYTE_OPEN_BRACE 123
#define BYTE_CLOSE_BRACE 125
(* A UTF-8 continuation byte is in [CONTINUATION_FIRST, CONTINUATION_PAST) *)
#define CONTINUATION_FIRST 128
#define CONTINUATION_PAST 192

(* The lines either side of a kept handle in which its clearTimeout makes it a limit *)
#define WINDOW_LINES 15
(* The directories below e2e/ that are entered *)
#define DEPTH_MOST 16
(* The characters of a line a finding prints *)
#define CUT_CHARACTERS 80

val g_total = ref<int>(0)
val g_files_with = ref<int>(0)
val g_file_waits = ref<int>(0)
val g_defined = ref<int>(0)
val g_refused = ref<int>(0)
val g_printed = ref<int>(0)

fn is_word (byte: int): bool =
  (byte >= BYTE_DIGIT_ZERO && byte <= BYTE_DIGIT_NINE) || (byte >= BYTE_CAPITAL_A && byte <= BYTE_CAPITAL_Z)
    || (byte >= BYTE_SMALL_A && byte <= BYTE_SMALL_Z) || byte = BYTE_UNDERSCORE

(* A character of an identifier: a word character or a dollar *)
fn is_name (byte: int): bool = is_word(byte) || byte = BYTE_DOLLAR

(* The first character of an identifier: a letter, an underscore or a dollar *)
fn is_name_start (byte: int): bool =
  is_name(byte) && ~(byte >= BYTE_DIGIT_ZERO && byte <= BYTE_DIGIT_NINE)

fn is_digit (byte: int): bool = byte >= BYTE_DIGIT_ZERO && byte <= BYTE_DIGIT_NINE

fn is_quote (byte: int): bool = byte = BYTE_SINGLE_QUOTE || byte = BYTE_DOUBLE_QUOTE || byte = BYTE_BACKTICK

(* ============================================================
   Scanning a line: the bytes line[0, e) of the file's array, from a position p of it
   ============================================================ *)

(* A position of the line [0, e) that a scan reached, or none *)
datavtype place(int) =
  | {e:int}{q:nat | q <= e} place_at(e) of int q
  | {e:int} place_none(e) of ()

(* The byte before i is a word character (at 0 there is none) *)
fn word_before {l:agz}{m:pos}{i:nat | i <= m} (line: !$A.arr(byte, l, m), i: int i): bool =
  if i <= 0 then false else is_word(byte_in(line, i, i - 1))

(* The byte before i is the byte given (at 0 there is none) *)
fn byte_before {l:agz}{m:pos}{i:nat | i <= m} (line: !$A.arr(byte, l, m), i: int i, byte: int): bool =
  if i <= 0 then false else byte_in(line, i, i - 1) = byte

(* The byte at i is the byte given (at e there is none) *)
fn byte_at {l:agz}{m:pos}{e:nat | e <= m}{i:nat | i <= e} (line: !$A.arr(byte, l, m), e: int e, i: int i, byte: int): bool =
  if i >= e then false else byte_in(line, e, i) = byte

(* The text at i: the place after it *)
fn text_then {l:agz}{m:pos}{e:nat | e <= m}{i:nat | i <= e}{text_length:nat}
  (line: !$A.arr(byte, l, m), e: int e, i: int i, text: string text_length): place(e) =
  case+ has_text_at(line, e, i, text) of
  | text_here() => place_at(i + g1u2i(string1_length(text)))
  | text_absent() => place_none()

(* Spaces from i, then the byte given: the place after it *)
fn byte_then {l:agz}{m:pos}{e:nat | e <= m}{i:nat | i <= e} (line: !$A.arr(byte, l, m), e: int e, i: int i, byte: int): place(e) = let
  val j = skip_space(line, e, i)
in
  if j >= e then place_none()
  else if byte_in(line, e, j) = byte then place_at(j + 1)
  else place_none()
end

fn text_in {l:agz}{m:pos}{e:nat | e <= m}{i:nat | i <= e}{text_length:nat}
  (line: !$A.arr(byte, l, m), e: int e, i: int i, text: string text_length): bool = text_is_here(has_text_at(line, e, i, text))

(* The end of the run of word characters (or, with dollar, identifier characters) from i *)
fun run_end {l:agz}{m:pos}{e:nat | e <= m}{i:nat | i <= e} .<e - i>.
  (line: !$A.arr(byte, l, m), e: int e, i: int i, dollar: bool): [after:nat | i <= after; after <= e] int after =
  if i >= e then e
  else if (if dollar then is_name(byte_in(line, e, i)) else is_word(byte_in(line, e, i))) then run_end(line, e, i + 1, dollar)
  else i

(* The line starts, after its spaces, with a comment mark: it is not code *)
fn is_comment_line {l:agz}{m:pos}{e:nat | e <= m}{p:nat | p <= e}
  (line: !$A.arr(byte, l, m), e: int e, p: int p): bool = let
  val q = skip_space(line, e, p)
in
  text_in(line, e, q, "//") || text_in(line, e, q, "*") || text_in(line, e, q, "/*")
end

(* ============================================================
   waitForTimeout(
   ============================================================ *)

fun has_wait_for_timeout {l:agz}{m:pos}{e:nat | e <= m}{i:nat | i <= e} .<e - i>.
  (line: !$A.arr(byte, l, m), e: int e, i: int i): bool =
  if i >= e then false
  else if word_before(line, i) then has_wait_for_timeout(line, e, i + 1)
  else case+ text_then(line, e, i, "waitForTimeout") of
    | ~place_none() => has_wait_for_timeout(line, e, i + 1)
    | ~place_at(j) => (case+ byte_then(line, e, j, BYTE_OPEN_PAREN) of
      | ~place_at(_) => true
      | ~place_none() => has_wait_for_timeout(line, e, i + 1))

(* ============================================================
   setTimeout( with a bare function or a resolving arrow, and a delay that is not 0
   ============================================================ *)

(* From i: the delay is not a 0 followed by a comma or a closing parenthesis *)
fn not_zero_delay {l:agz}{m:pos}{e:nat | e <= m}{i:nat | i <= e}
  (line: !$A.arr(byte, l, m), e: int e, i: int i): bool =
  case+ byte_then(line, e, i, BYTE_DIGIT_ZERO) of
  | ~place_at(after_zero) => let
      val k = skip_space(line, e, after_zero)
    in
      ~(byte_at(line, e, k, BYTE_COMMA) || byte_at(line, e, k, BYTE_CLOSE_PAREN))
    end
  | ~place_none() => true

(* Spaces, a comma, and then a delay that is not 0 *)
fn comma_then_delay {l:agz}{m:pos}{e:nat | e <= m}{i:nat | i <= e}
  (line: !$A.arr(byte, l, m), e: int e, i: int i): bool =
  case+ byte_then(line, e, i, BYTE_COMMA) of
  | ~place_at(j) => not_zero_delay(line, e, j)
  | ~place_none() => false

(* The bytes [from, upto) are one of the names a promise's resolver has *)
fn resolver_name {l:agz}{m:pos}{e:nat | e <= m}{from:nat}{upto:nat | from <= upto; upto <= e}
  (line: !$A.arr(byte, l, m), e: int e, from: int from, upto: int upto): bool = let
  val length = upto - from
in
  (length = 1 && text_in(line, e, from, "r")) || (length = 3 && text_in(line, e, from, "res"))
    || (length = 7 && text_in(line, e, from, "resolve")) || (length = 4 && text_in(line, e, from, "done"))
    || (length = 2 && text_in(line, e, from, "ok")) || (length = 7 && text_in(line, e, from, "fulfill"))
end

(* Spaces, an opening parenthesis, spaces and a closing one from i: the place after it *)
fn empty_call {l:agz}{m:pos}{e:nat | e <= m}{i:nat | i <= e}
  (line: !$A.arr(byte, l, m), e: int e, i: int i): place(e) =
  case+ byte_then(line, e, i, BYTE_OPEN_PAREN) of
  | ~place_at(j) => byte_then(line, e, j, BYTE_CLOSE_PAREN)
  | ~place_none() => place_none()

(* A braced body from k that only calls a resolver: `{ resolve(); }`, then the comma and the delay *)
fn braced_body {l:agz}{m:pos}{e:nat | e <= m}{k:nat | k <= e}
  (line: !$A.arr(byte, l, m), e: int e, k: int k): bool = let
  val start = skip_space(line, e, k)
  val name_end = run_end(line, e, start, false)
in
  if ~resolver_name(line, e, start, name_end) then false
  else case+ empty_call(line, e, name_end) of
    | ~place_none() => false
    | ~place_at(after_call) => let
        val after_space = skip_space(line, e, after_call)
        val after_semicolon = byte_then(line, e, after_space, BYTE_SEMICOLON)
        val before_brace = (case+ after_semicolon of
          | ~place_at(after) => after
          | ~place_none() => after_space): [q:nat | q <= e] int q
      in
        case+ byte_then(line, e, before_brace, BYTE_CLOSE_BRACE) of
        | ~place_at(after_brace) => comma_then_delay(line, e, after_brace)
        | ~place_none() => false
      end
end

(* What follows the arrow of `() =>` at k: a resolver called, or a braced body that only calls it, then the comma and the delay *)
fn arrow_body {l:agz}{m:pos}{e:nat | e <= m}{k:nat | k <= e}
  (line: !$A.arr(byte, l, m), e: int e, k: int k): bool =
  if k >= e then false
  else if byte_in(line, e, k) = BYTE_OPEN_BRACE then braced_body(line, e, k + 1)
  else let
    val name_end = run_end(line, e, k, false)
  in
    if ~resolver_name(line, e, k, name_end) then false
    else case+ empty_call(line, e, name_end) of
      | ~place_at(after_call) => comma_then_delay(line, e, after_call)
      | ~place_none() => false
  end

(* The text setTimeout ends at i: spaces, an opening parenthesis, and a first argument that makes it a sleep *)
fn sleep_here {l:agz}{m:pos}{e:nat | e <= m}{i:nat | i <= e}
  (line: !$A.arr(byte, l, m), e: int e, i: int i): bool =
  case+ byte_then(line, e, i, BYTE_OPEN_PAREN) of
  | ~place_none() => false
  | ~place_at(after_paren) => let
      val k = skip_space(line, e, after_paren)
    in
      if k >= e then false
      else if is_name_start(byte_in(line, e, k)) then comma_then_delay(line, e, run_end(line, e, k, true))
      else if byte_in(line, e, k) <> BYTE_OPEN_PAREN then false
      else case+ byte_then(line, e, k + 1, BYTE_CLOSE_PAREN) of
        | ~place_none() => false
        | ~place_at(after_arguments) => (case+ text_then(line, e, skip_space(line, e, after_arguments), "=>") of
          | ~place_at(after_arrow) => arrow_body(line, e, skip_space(line, e, after_arrow))
          | ~place_none() => false)
    end

fun has_sleep {l:agz}{m:pos}{e:nat | e <= m}{i:nat | i <= e} .<e - i>.
  (line: !$A.arr(byte, l, m), e: int e, i: int i): bool =
  if i >= e then false
  else if word_before(line, i) || byte_before(line, i, BYTE_DOT) then has_sleep(line, e, i + 1)
  else case+ text_then(line, e, i, "setTimeout") of
    | ~place_at(j) => if sleep_here(line, e, j) then true else has_sleep(line, e, i + 1)
    | ~place_none() => has_sleep(line, e, i + 1)

(* ============================================================
   The span helper: `const lasting =` and `lasting(...)`
   ============================================================ *)

fn definition_at {l:agz}{m:pos}{e:nat | e <= m}{i:nat | i <= e}
  (line: !$A.arr(byte, l, m), e: int e, i: int i): bool =
  if word_before(line, i) then false
  else case+ text_then(line, e, i, "const") of
    | ~place_none() => false
    | ~place_at(after_const) =>
      if after_const >= e then false
      else if ~is_space(byte_in(line, e, after_const)) then false
      else (case+ text_then(line, e, skip_space(line, e, after_const), "lasting") of
        | ~place_at(after_name) => (case+ byte_then(line, e, after_name, BYTE_EQUALS) of
          | ~place_at(_) => true
          | ~place_none() => false)
        | ~place_none() => false)

fun has_definition {l:agz}{m:pos}{e:nat | e <= m}{i:nat | i <= e} .<e - i>.
  (line: !$A.arr(byte, l, m), e: int e, i: int i): bool =
  if i >= e then false
  else if definition_at(line, e, i) then true
  else has_definition(line, e, i + 1)

(* The position of the first closing parenthesis at or after i, or e *)
fun find_close {l:agz}{m:pos}{e:nat | e <= m}{i:nat | i <= e} .<e - i>.
  (line: !$A.arr(byte, l, m), e: int e, i: int i): [at:nat | i <= at; at <= e] int at =
  if i >= e then e
  else if byte_in(line, e, i) = BYTE_CLOSE_PAREN then i
  else find_close(line, e, i + 1)

(* ============================================================
   A kept handle: `name = setTimeout(` and a clearTimeout of the name within WINDOW_LINES lines
   ============================================================ *)

(* The name kept, as the bytes [from, upto) of the line [0, e), or none *)
datavtype kept(int) =
  | {e:int}{from,upto:nat | from <= upto; upto <= e} kept_name(e) of (int from, int upto)
  | {e:int} kept_none(e) of ()

(* From j: spaces, an equals sign, spaces, setTimeout, spaces and an opening parenthesis *)
fn kept_match {l:agz}{m:pos}{e:nat | e <= m}{j:nat | j <= e}
  (line: !$A.arr(byte, l, m), e: int e, j: int j): bool =
  case+ byte_then(line, e, j, BYTE_EQUALS) of
  | ~place_none() => false
  | ~place_at(after_equals) => (case+ text_then(line, e, skip_space(line, e, after_equals), "setTimeout") of
    | ~place_at(after_name) => (case+ byte_then(line, e, after_name, BYTE_OPEN_PAREN) of
      | ~place_at(_) => true
      | ~place_none() => false)
    | ~place_none() => false)

(* A position past i: j when it is, else the one after i *)
fn next_from {e:nat}{i:nat | i < e}{j:nat | j <= e} (i: int i, j: int j): [q:nat | i < q; q <= e] int q =
  if j > i then j else i + 1

(* The first identifier of the line that is followed by `= setTimeout(` *)
fun kept_find {l:agz}{m:pos}{e:nat | e <= m}{i:nat | i <= e} .<e - i>.
  (line: !$A.arr(byte, l, m), e: int e, i: int i): kept(e) =
  if i >= e then kept_none()
  else if is_name(byte_in(line, e, i)) then let
    val j = run_end(line, e, i, true)
  in
    if kept_match(line, e, j) then kept_name(i, j)
    else kept_find(line, e, next_from{e}(i, j))
  end
  else kept_find(line, e, i + 1)

(* The bytes [x, x + length) and [y, y + length) of bytes[0, n) are the same *)
fun range_equal {l:agz}{m:pos}{n:nat | n <= m}{x,y:nat}{length:nat | x + length <= n; y + length <= n}{j:nat | j <= length} .<length - j>.
  (bytes: !$A.arr(byte, l, m), n: int n, x: int x, y: int y, length: int length, j: int j): bool =
  if j >= length then true
  else if byte_in(bytes, n, x + j) = byte_in(bytes, n, y + j) then range_equal(bytes, n, x, y, length, j + 1)
  else false

(* clearTimeout, spaces, an opening parenthesis, spaces, the name bytes[from, upto), spaces, a closing parenthesis, at i
   of the line [0, e) *)
fn clear_at {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:nat | i <= e}{from,upto:nat | from <= upto; upto <= n}
  (bytes: !$A.arr(byte, l, m), n: int n, e: int e, i: int i, from: int from, upto: int upto): bool =
  if word_before(bytes, i) then false
  else case+ text_then(bytes, e, i, "clearTimeout") of
    | ~place_none() => false
    | ~place_at(after_name) => (case+ byte_then(bytes, e, after_name, BYTE_OPEN_PAREN) of
      | ~place_none() => false
      | ~place_at(after_paren) => let
          val k = skip_space(bytes, e, after_paren)
          val length = upto - from
        in
          if k + length > e then false
          else if ~range_equal(bytes, n, k, from, length, 0) then false
          else (case+ byte_then(bytes, e, k + length, BYTE_CLOSE_PAREN) of
            | ~place_at(_) => true
            | ~place_none() => false)
        end)

fun line_clears {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{i:nat | i <= e}{from,upto:nat | from <= upto; upto <= n} .<e - i>.
  (bytes: !$A.arr(byte, l, m), n: int n, e: int e, i: int i, from: int from, upto: int upto): bool =
  if i >= e then false
  else if clear_at(bytes, n, e, i, from, upto) then true
  else line_clears(bytes, n, e, i + 1, from, upto)

(* The start of the line that holds position i *)
fun line_start {l:agz}{m:pos}{n:nat | n <= m}{i:nat | i <= n} .<i>.
  (bytes: !$A.arr(byte, l, m), n: int n, i: int i): [start:nat | start <= i] int start =
  if i <= 0 then 0
  else if byte_in(bytes, n, i - 1) = BYTE_NEWLINE then i
  else line_start(bytes, n, i - 1)

(* The start of the line count lines before the line that starts at p, or the first line *)
fun back_lines {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<p>.
  (bytes: !$A.arr(byte, l, m), n: int n, p: int p, count: int): [start:nat | start <= p] int start =
  if count <= 0 then p
  else if p <= 0 then 0
  else back_lines(bytes, n, line_start(bytes, n, p - 1), count - 1)

(* The start of the line count lines after the line that starts at p, or n *)
fun forward_lines {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (bytes: !$A.arr(byte, l, m), n: int n, p: int p, count: int): [start:nat | start <= n] int start =
  if count <= 0 then p
  else let
    val e = line_end(bytes, n, p)
  in
    if e >= n then n else forward_lines(bytes, n, e + 1, count - 1)
  end

(* Some code line that starts before limit, from p on, clears the name bytes[from, upto) *)
fun window_clears {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}{from,upto:nat | from <= upto; upto <= n} .<n - p>.
  (bytes: !$A.arr(byte, l, m), n: int n, p: int p, limit: int, from: int from, upto: int upto): bool =
  if p >= limit then false
  else let
    val e = line_end(bytes, n, p)
  in
    if ~is_comment_line(bytes, e, p) && line_clears(bytes, n, e, p, from, upto) then true
    else if e >= n then false
    else window_clears(bytes, n, e + 1, limit, from, upto)
  end

(* ============================================================
   The verdicts on one line, bytes[p, e) of bytes[0, n)
   ============================================================ *)

(* A fixed wait: waitForTimeout, or a sleep that is not the span helper's and not a limit whose handle is cleared *)
fn is_wait_line {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{p:nat | p <= e}
  (bytes: !$A.arr(byte, l, m), n: int n, e: int e, p: int p): bool =
  if is_comment_line(bytes, e, p) then false
  else if has_wait_for_timeout(bytes, e, p) then true
  else if ~has_sleep(bytes, e, p) then false
  else if has_definition(bytes, e, p) then false
  else case+ kept_find(bytes, e, p) of
    | ~kept_name(from, upto) =>
      ~window_clears(bytes, n, back_lines(bytes, n, p, WINDOW_LINES), forward_lines(bytes, n, p, WINDOW_LINES + 1), from, upto)
    | ~kept_none() => true

(* A `#` and a digit from i on *)
fun hash_digit {l:agz}{m:pos}{e:nat | e <= m}{i:nat | i <= e} .<e - i>.
  (line: !$A.arr(byte, l, m), e: int e, i: int i): bool =
  if i + 1 >= e then false
  else if byte_in(line, e, i) = BYTE_HASH && is_digit(byte_in(line, e, i + 1)) then true
  else hash_digit(line, e, i + 1)

(* The first argument of `.fixme(` at i (just after the parenthesis) is a string that holds a ticket, with or without a leading `true,` *)
fn fixme_names_ticket {l:agz}{m:pos}{e:nat | e <= m}{i:nat | i <= e}
  (line: !$A.arr(byte, l, m), e: int e, i: int i): bool = let
  val j = skip_space(line, e, i)
  val argument = (case+ text_then(line, e, j, "true") of
    | ~place_at(after_true) => (case+ byte_then(line, e, after_true, BYTE_COMMA) of
      | ~place_at(after_comma) => place_at(skip_space(line, e, after_comma))
      | ~place_none() => place_none())
    | ~place_none() => place_at(j)): place(e)
in
  case+ argument of
  | ~place_none() => false
  | ~place_at(q) =>
    if q >= e then false
    else if ~is_quote(byte_in(line, e, q)) then false
    else hash_digit(line, e, q + 1)
end

(* What the `.fixme(` marks of a line are *)
datatype fixme_seen =
  | fixme_none of () (* no `.fixme(` on the line *)
  | fixme_unnamed of () (* some, and none of them names its ticket *)
  | fixme_named of () (* one that names its ticket *)

fun fixme_state {l:agz}{m:pos}{e:nat | e <= m}{i:nat | i <= e} .<e - i>.
  (line: !$A.arr(byte, l, m), e: int e, i: int i, seen: fixme_seen): fixme_seen =
  if i >= e then seen
  else case+ text_then(line, e, i, ".fixme") of
    | ~place_none() => fixme_state(line, e, i + 1, seen)
    | ~place_at(after_name) => (case+ byte_then(line, e, after_name, BYTE_OPEN_PAREN) of
      | ~place_at(after_paren) =>
        if fixme_names_ticket(line, e, after_paren) then fixme_named()
        else fixme_state(line, e, i + 1, fixme_unnamed())
      | ~place_none() => fixme_state(line, e, i + 1, seen))

fn is_unnamed (seen: fixme_seen): bool =
  case+ seen of
  | fixme_unnamed() => true
  | fixme_none() => false
  | fixme_named() => false

(* ============================================================
   Printing; a path below the root is relative[0, relative_length)
   ============================================================ *)

fn say_at {lr:agz}{rn:nat | rn <= PATH_ROOM} (relative: !$A.arr(byte, lr, PATH_ARRAY), relative_length: int rn, number: int): void = let
  val () = print_span(relative, PATH_ARRAY, 0, relative_length)
in print! (":", number, ": ") end

(* line[i, e) cut after CUT_CHARACTERS UTF-8 characters *)
fun print_cut {l:agz}{m:pos}{e:nat | e <= m}{i:nat | i <= e} .<e - i>.
  (line: !$A.arr(byte, l, m), e: int e, i: int i, seen: int): void =
  if i >= e then ()
  else let
    val byte = byte_in(line, e, i)
    val continuation = byte >= CONTINUATION_FIRST && byte < CONTINUATION_PAST
  in
    if ~continuation && seen >= CUT_CHARACTERS then ()
    else let
      val () = print_char(int2char0(byte))
    in print_cut(line, e, i + 1, (if continuation then seen else seen + 1)) end
  end

(* The larger of two positions that are within e *)
fn larger {e:nat}{s:nat | s <= e}{t:nat | t <= e} (s: int s, t: int t): [q:nat | s <= q; q <= e] int q =
  if t < s then s else t

fn say_wait {lr:agz}{rn:nat | rn <= PATH_ROOM}{l:agz}{m:pos}{e:nat | e <= m}{p:nat | p <= e}
  (relative: !$A.arr(byte, lr, PATH_ARRAY), relative_length: int rn, line: !$A.arr(byte, l, m), e: int e, p: int p, number: int): void = let
  val () = say_at(relative, relative_length, number)
  val () = print! ("a fixed wait (")
  val start = skip_space(line, e, p)
  val stop = trim_end(line, e, e)
  val () = print_cut(line, larger{e}(start, stop), start, 0)
  val () = println! ("): wait for an event with the test's budget as the limit (quire#976)")
  val () = !g_file_waits := !g_file_waits + 1
  val () = !g_refused := !g_refused + 1
in () end

fn say_fixme {lr:agz}{rn:nat | rn <= PATH_ROOM} (relative: !$A.arr(byte, lr, PATH_ARRAY), relative_length: int rn, number: int): void = let
  val () = say_at(relative, relative_length, number)
  val () = println! ("a quarantine mark is `test.fixme('#N what fails', ...)` (or `test.fixme(true, '#N ...')` in the body): it names its ticket and holds no condition but true, so it holds on every project (quire#976)")
  val () = !g_refused := !g_refused + 1
in () end

(* `span: <file>:<line>: lasting(<argument>)`: the argument is line[s, close) without its spaces *)
fn say_span {lr:agz}{rn:nat | rn <= PATH_ROOM}{l:agz}{m:pos}{close:nat | close <= m}{s:nat | s <= close}
  (relative: !$A.arr(byte, lr, PATH_ARRAY), relative_length: int rn, line: !$A.arr(byte, l, m), close: int close, s: int s, number: int): void = let
  val () = print! ("span: ")
  val () = say_at(relative, relative_length, number)
  val () = print! ("lasting(")
  val first = skip_space(line, close, s)
  val last = trim_end(line, close, close)
  val () = print_span(line, close, first, larger{close}(first, last))
in println! (") (an instrument's own duration or cadence, not a wait for a step)") end

(* ============================================================
   One file, in a pass of the run
   ============================================================ *)

(* The passes over e2e/: the findings (and the count of definitions of the span helper), the files that define the
   span helper named (when it is defined more than once), and the spans printed *)
datatype pass =
  | pass_findings of ()
  | pass_definitions_named of ()
  | pass_spans of ()

fun waits_pass {lr:agz}{rn:nat | rn <= PATH_ROOM}{l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (relative: !$A.arr(byte, lr, PATH_ARRAY), relative_length: int rn, bytes: !$A.arr(byte, l, m), n: int n, p: int p, number: int): void = let
  val e = line_end(bytes, n, p)
  val () = (if is_wait_line(bytes, n, e, p) then say_wait(relative, relative_length, bytes, e, p, number) else ())
in
  if e >= n then () else waits_pass(relative, relative_length, bytes, n, e + 1, number + 1)
end

fun fixme_pass {lr:agz}{rn:nat | rn <= PATH_ROOM}{l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (relative: !$A.arr(byte, lr, PATH_ARRAY), relative_length: int rn, bytes: !$A.arr(byte, l, m), n: int n, p: int p, number: int): void = let
  val e = line_end(bytes, n, p)
  val () = (if is_comment_line(bytes, e, p) then ()
    else if is_unnamed(fixme_state(bytes, e, p, fixme_none())) then say_fixme(relative, relative_length, number)
    else ())
in
  if e >= n then () else fixme_pass(relative, relative_length, bytes, n, e + 1, number + 1)
end

(* The lines that define the span helper: counted, or (naming) their file named once for each *)
fun definitions_pass {lr:agz}{rn:nat | rn <= PATH_ROOM}{l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (relative: !$A.arr(byte, lr, PATH_ARRAY), relative_length: int rn, bytes: !$A.arr(byte, l, m), n: int n, p: int p, naming: bool): void = let
  val e = line_end(bytes, n, p)
  val () = (if ~is_comment_line(bytes, e, p) && has_definition(bytes, e, p) then
      (if naming then let
         val () = (if !g_printed > 0 then print! (", ") else ())
         val () = print_span(relative, PATH_ARRAY, 0, relative_length)
       in !g_printed := !g_printed + 1 end
       else !g_defined := !g_defined + 1)
    else ())
in
  if e >= n then () else definitions_pass(relative, relative_length, bytes, n, e + 1, naming)
end

fun spans_scan {lr:agz}{rn:nat | rn <= PATH_ROOM}{l:agz}{m:pos}{e:nat | e <= m}{i:nat | i <= e} .<e - i>.
  (relative: !$A.arr(byte, lr, PATH_ARRAY), relative_length: int rn, line: !$A.arr(byte, l, m), e: int e, i: int i, number: int): void =
  if i >= e then ()
  else if word_before(line, i) || byte_before(line, i, BYTE_DOT) then spans_scan(relative, relative_length, line, e, i + 1, number)
  else case+ text_then(line, e, i, "lasting") of
    | ~place_none() => spans_scan(relative, relative_length, line, e, i + 1, number)
    | ~place_at(after_name) => let
        val j = skip_space(line, e, after_name)
      in
        if j >= e then spans_scan(relative, relative_length, line, e, i + 1, number)
        else if byte_in(line, e, j) <> BYTE_OPEN_PAREN then spans_scan(relative, relative_length, line, e, i + 1, number)
        else let
          val close = find_close(line, e, j + 1)
        in
          if close >= e then spans_scan(relative, relative_length, line, e, i + 1, number)
          else let
            val () = say_span(relative, relative_length, line, close, j + 1, number)
          in spans_scan(relative, relative_length, line, e, next_from{e}(i, close + 1), number) end
        end
      end

fun spans_pass {lr:agz}{rn:nat | rn <= PATH_ROOM}{l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (relative: !$A.arr(byte, lr, PATH_ARRAY), relative_length: int rn, bytes: !$A.arr(byte, l, m), n: int n, p: int p, number: int): void = let
  val e = line_end(bytes, n, p)
  val () = (if is_comment_line(bytes, e, p) then ()
    else if has_definition(bytes, e, p) then ()
    else spans_scan(relative, relative_length, bytes, e, p, number))
in
  if e >= n then () else spans_pass(relative, relative_length, bytes, n, e + 1, number + 1)
end

fn analyze_text {lr:agz}{rn:nat | rn <= PATH_ROOM}{l:agz}{m:pos}{n:nat | n <= m}
  (pass: pass, relative: !$A.arr(byte, lr, PATH_ARRAY), relative_length: int rn, bytes: !$A.arr(byte, l, m), n: int n): void =
  case+ pass of
  | pass_findings() => let
      val () = !g_file_waits := 0
      val () = waits_pass(relative, relative_length, bytes, n, 0, 1)
      val () = (if !g_file_waits > 0 then !g_files_with := !g_files_with + 1 else ())
      val () = !g_total := !g_total + !g_file_waits
      val () = fixme_pass(relative, relative_length, bytes, n, 0, 1)
    in definitions_pass(relative, relative_length, bytes, n, 0, false) end
  | pass_definitions_named() => definitions_pass(relative, relative_length, bytes, n, 0, true)
  | pass_spans() => spans_pass(relative, relative_length, bytes, n, 0, 1)

(* ============================================================
   The paths and the walk: files of a directory by name, then its directories by name (os.walk's order)
   ============================================================ *)

fn is_findings (pass: pass): bool =
  case+ pass of
  | pass_findings() => true
  | pass_definitions_named() => false
  | pass_spans() => false

(* A refusal of the path, said in the findings pass only *)
fn say_refusal {lr:agz}{rn:nat | rn <= PATH_ROOM} (pass: pass, relative: !$A.arr(byte, lr, PATH_ARRAY), relative_length: int rn, why: string): void =
  if is_findings(pass) then let
    val () = print_span(relative, PATH_ARRAY, 0, relative_length)
    val () = println! (": ", why)
  in !g_refused := !g_refused + 1 end
  else ()

fn say_too_long {lr:agz}{rn:nat | rn <= PATH_ROOM} (pass: pass, relative: !$A.arr(byte, lr, PATH_ARRAY), relative_length: int rn, what: string): void =
  if is_findings(pass) then let
    val () = print_span(relative, PATH_ARRAY, 0, relative_length)
    val () = println! (": ", what, " does not fit in a path of ", PATH_ROOM, " bytes")
  in !g_refused := !g_refused + 1 end
  else ()

(* The path of the directory the run starts in, then `/`, then the relative path *)
fn full_of {root_at:agz}{root_length:nat | root_length <= ARGS_ARRAY}{lr:agz}{rn:nat | rn <= PATH_ROOM}
  (root: !$A.arr(byte, root_at, ARGS_ARRAY), root_length: int root_length, relative: !$A.arr(byte, lr, PATH_ARRAY), relative_length: int rn)
  : [l:agz] @($A.arr(byte, l, PATH_ARRAY), path_end) = let
  val path = new_path()
  val after_root = path_add_bytes(path, path_fits(0), root, root_length)
  val after_slash = path_add_text(path, after_root, "/")
  val after_relative = path_add_range(path, after_slash, relative, PATH_ARRAY, 0, relative_length)
in @(path, after_relative) end

(* The relative path, a slash and the name *)
fn child_relative {lr:agz}{rn:nat | rn <= PATH_ROOM}{name_at:agz}{name_length:nat | name_length < NAME_ARRAY}
  (relative: !$A.arr(byte, lr, PATH_ARRAY), relative_length: int rn, name: !$A.arr(byte, name_at, NAME_ARRAY), name_length: int name_length)
  : [l:agz] @($A.arr(byte, l, PATH_ARRAY), path_end) = let
  val path = new_path()
  val after_relative = path_add_range(path, path_fits(0), relative, PATH_ARRAY, 0, relative_length)
  val after_slash = path_add_text(path, after_relative, "/")
  val after_name = path_add_bytes(path, after_slash, name, name_length)
in @(path, after_name) end

fn analyze_path {root_at:agz}{root_length:nat | root_length <= ARGS_ARRAY}{lr:agz}{rn:nat | rn <= PATH_ROOM}
  (pass: pass, root: !$A.arr(byte, root_at, ARGS_ARRAY), root_length: int root_length, relative: !$A.arr(byte, lr, PATH_ARRAY), relative_length: int rn): void = let
  val @(path, at) = full_of(root, root_length, relative, relative_length)
in
  case+ at of
  | ~path_does_not_fit() => let
      val () = $A.free<byte>(path)
    in say_too_long(pass, relative, relative_length, "the root and the file") end
  | ~path_fits(_) =>
    case+ read_large(path) of
    | ~small_absent() => ()
    | ~small_too_large() =>
      if is_findings(pass) then let
        val () = print_span(relative, PATH_ARRAY, 0, relative_length)
        val () = println! (": the file is larger than ", LARGE_TEXT_MOST, " bytes: it is not read")
      in !g_refused := !g_refused + 1 end
      else ()
    | ~small_changed() => say_refusal(pass, relative, relative_length, "the file changed while it was read: it is not judged")
    | ~small_unreadable(error) =>
      if is_findings(pass) then let
        val () = print_span(relative, PATH_ARRAY, 0, relative_length)
        val () = println! (": the file cannot be read: ", $F.io_error_text(error))
      in !g_refused := !g_refused + 1 end
      else ()
    | ~small_ok(bytes, n) => let
        val () = analyze_text(pass, relative, relative_length, bytes, n)
      in $A.free<byte>(bytes) end
end

fn is_directory {root_at:agz}{root_length:nat | root_length <= ARGS_ARRAY}{lr:agz}{rn:nat | rn <= PATH_ROOM}
  (root: !$A.arr(byte, root_at, ARGS_ARRAY), root_length: int root_length, relative: !$A.arr(byte, lr, PATH_ARRAY), relative_length: int rn): bool = let
  val @(path, at) = full_of(root, root_length, relative, relative_length)
in
  case+ at of
  | ~path_does_not_fit() => let
      val () = $A.free<byte>(path)
    in false end
  | ~path_fits(_) =>
    case+ read_directory(path) of
    | ~$R.err(_) => false
    | ~$R.ok(entries) => let
        val () = $F.entries_free(entries)
      in true end
end

fn ends_with {l:agz}{name_length:nat | name_length < NAME_ARRAY}{text_length:nat}
  (name: !$A.arr(byte, l, NAME_ARRAY), name_length: int name_length, text: string text_length): bool = let
  val length = g1u2i(string1_length(text))
in
  if name_length >= length then text_is_here(has_text_at(name, name_length, name_length - length, text)) else false
end

fn is_source_name {l:agz}{name_length:nat | name_length < NAME_ARRAY} (name: !$A.arr(byte, l, NAME_ARRAY), name_length: int name_length): bool =
  ends_with(name, name_length, ".js") || ends_with(name, name_length, ".mjs") || ends_with(name, name_length, ".cjs")

fn is_node_modules {l:agz}{name_length:nat | name_length < NAME_ARRAY} (name: !$A.arr(byte, l, NAME_ARRAY), name_length: int name_length): bool =
  name_length = 12 && text_is_here(has_text_at(name, name_length, 0, "node_modules"))

(* The sources among the entries of the directory *)
fun files_loop {root_at:agz}{root_length:nat | root_length <= ARGS_ARRAY}{lr:agz}{rn:nat | rn <= PATH_ROOM}{n:nat}{i:nat | i <= n} .<n - i>.
  (pass: pass, root: !$A.arr(byte, root_at, ARGS_ARRAY), root_length: int root_length, relative: !$A.arr(byte, lr, PATH_ARRAY), relative_length: int rn,
   entries: !$F.entries(n), n: int n, i: int i): void =
  if i >= n then ()
  else let
    val @(name, name_length) = entry_name(entries, i)
    val () = (if is_dot_name(name, name_length) then ()
      else if ~is_source_name(name, name_length) then ()
      else let
        val @(child, at) = child_relative(relative, relative_length, name, name_length)
        val () = (case+ at of
          | ~path_does_not_fit() => say_too_long(pass, relative, relative_length, "a name below it")
          | ~path_fits(child_length) => analyze_path(pass, root, root_length, child, child_length))
      in $A.free<byte>(child) end)
    val () = $A.free<byte>(name)
  in files_loop(pass, root, root_length, relative, relative_length, entries, n, i + 1) end

(* The directory: its sources, then each directory below it but node_modules *)
fun walk_dir {root_at:agz}{root_length:nat | root_length <= ARGS_ARRAY}{lr:agz}{rn:nat | rn <= PATH_ROOM}{d:nat} .<d, 1, 0>.
  (pass: pass, root: !$A.arr(byte, root_at, ARGS_ARRAY), root_length: int root_length, relative: !$A.arr(byte, lr, PATH_ARRAY), relative_length: int rn, depth: int d): void = let
  val @(path, at) = full_of(root, root_length, relative, relative_length)
in
  case+ at of
  | ~path_does_not_fit() => let
      val () = $A.free<byte>(path)
    in say_too_long(pass, relative, relative_length, "the root and the directory") end
  | ~path_fits(_) =>
    case+ read_directory(path) of
    | ~$R.err(error) => (case+ error of
        | $F.NotFound() => ()
        | $F.NotADirectory() => ()
        | _ =>
          if is_findings(pass) then let
            val () = print_span(relative, PATH_ARRAY, 0, relative_length)
            val () = println! (": cannot list the directory: ", $F.io_error_text(error))
          in !g_refused := !g_refused + 1 end
          else ())
    | ~$R.ok(entries) => let
        val n = $F.entries_count(entries)
        val () = files_loop(pass, root, root_length, relative, relative_length, entries, n, 0)
        val () = dirs_loop(pass, root, root_length, relative, relative_length, depth, entries, n, 0)
      in $F.entries_free(entries) end
end

and dirs_loop {root_at:agz}{root_length:nat | root_length <= ARGS_ARRAY}{lr:agz}{rn:nat | rn <= PATH_ROOM}{d:nat}{n:nat}{i:nat | i <= n} .<d, 0, n - i>.
  (pass: pass, root: !$A.arr(byte, root_at, ARGS_ARRAY), root_length: int root_length, relative: !$A.arr(byte, lr, PATH_ARRAY), relative_length: int rn,
   depth: int d, entries: !$F.entries(n), n: int n, i: int i): void =
  if i >= n then ()
  else let
    val @(name, name_length) = entry_name(entries, i)
    val () = (if is_dot_name(name, name_length) then ()
      else if is_node_modules(name, name_length) then ()
      else let
        val @(child, at) = child_relative(relative, relative_length, name, name_length)
        val () = (case+ at of
          | ~path_does_not_fit() => say_too_long(pass, relative, relative_length, "a name below it")
          | ~path_fits(child_length) =>
            if depth <= 0 then
              (if is_directory(root, root_length, child, child_length) && is_findings(pass) then let
                 val () = print_span(child, PATH_ARRAY, 0, child_length)
                 val () = println! (": nested deeper than ", DEPTH_MOST, " directories: it is not read")
               in !g_refused := !g_refused + 1 end
               else ())
            else walk_dir(pass, root, root_length, child, child_length, depth - 1))
      in $A.free<byte>(child) end)
    val () = $A.free<byte>(name)
  in dirs_loop(pass, root, root_length, relative, relative_length, depth, entries, n, i + 1) end

(* ============================================================
   The run
   ============================================================ *)

(* A second definition of the span helper is a finding, with the files that define it *)
fn say_definitions {root_at:agz}{root_length:nat | root_length <= ARGS_ARRAY}{lr:agz}{rn:nat | rn <= PATH_ROOM}
  (root: !$A.arr(byte, root_at, ARGS_ARRAY), root_length: int root_length, relative: !$A.arr(byte, lr, PATH_ARRAY), relative_length: int rn): void = let
  val defined = !g_defined
in
  if defined > 1 then let
    val () = print! ("the span helper `lasting` is defined ", defined, " times (")
    val () = walk_dir(pass_definitions_named(), root, root_length, relative, relative_length, DEPTH_MOST)
    val () = println! ("): one definition, imported (quire#976)")
  in !g_refused := !g_refused + 1 end
  else ()
end

(* The run below the root: true when it refused nothing *)
fn run_root {root_at:agz}{root_length:nat | root_length <= ARGS_ARRAY} (root: !$A.arr(byte, root_at, ARGS_ARRAY), root_length: int root_length): bool = let
  val relative = new_path()
in
  case+ path_add_text(relative, path_fits(0), "e2e") of
  | ~path_does_not_fit() => let
      val () = $A.free<byte>(relative)
      val () = println! ("e2e: does not fit in a path of ", PATH_ROOM, " bytes")
    in false end
  | ~path_fits(relative_length) => let
      val () = walk_dir(pass_findings(), root, root_length, relative, relative_length, DEPTH_MOST)
      val () = say_definitions(root, root_length, relative, relative_length)
      val () = walk_dir(pass_spans(), root, root_length, relative, relative_length, DEPTH_MOST)
      val () = println! (!g_total, " fixed waits in ", !g_files_with, " files of e2e/, ", !g_refused, " refused")
      val () = $A.free<byte>(relative)
    in !g_refused = 0 end
end

(* The first argument as the root, or "." *)
fn root_of {l:agz}{n:nat | n <= ARGS_ARRAY} (args: !$A.arr(byte, l, ARGS_ARRAY), n: int n)
  : [root_at:agz][root_length:nat | root_length <= ARGS_ARRAY] @($A.arr(byte, root_at, ARGS_ARRAY), int root_length) = let
  val start = arg_start(args, n, 0, NEXT_ARGUMENT)
in
  if start >= n then let
    val directory = $A.alloc<byte>(ARGS_ARRAY)
    val () = $A.set<byte>(directory, 0, $A.int2byte($AR.low_byte(BYTE_DOT)))
  in @(directory, 1) end
  else arg_copy(args, n, start, arg_end(args, n, start))
end

(* The run on the arguments: true when it ran and refused nothing *)
fn run_args {l:agz}{n:nat | n <= ARGS_ARRAY} (args: !$A.arr(byte, l, ARGS_ARRAY), n: int n): bool =
  if n >= ARGS_ARRAY then let
    val () = println! ("the arguments are longer than ", ARGS_ARRAY - 1, " bytes")
  in false end
  else let
    val @(root, root_length) = root_of(args, n)
    val passed = run_root(root, root_length)
    val () = $A.free<byte>(root)
  in passed end

fn run_main {l:agz} (args: $A.arr(byte, l, ARGS_ARRAY)): bool = let
  val passed = (case+ $E.args_read(args, ARGS_ARRAY) of
    | ~$R.none() => let
        val () = println! ("usage: e2e_waits [<root holding e2e/>]")
      in false end
    | ~$R.some(n) => run_args(args, n)): bool
  val () = $A.free<byte>(args)
in passed end

(* The exit status is 1 when anything was refused or the arguments were wrong, as among's and anchors' *)
implement main0 () = if run_main($A.alloc<byte>(ARGS_ARRAY)) then () else exit_void(1)
