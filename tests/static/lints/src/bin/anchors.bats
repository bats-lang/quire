#target native

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use env as E
#use file as F
#use result as R

staload "lint_text.sats"

#define BYTE_NEWLINE 10
#define BYTE_TAB 9
#define BYTE_SPACE 32
#define BYTE_RETURN 13
#define BYTE_DOUBLE_QUOTE 34
#define BYTE_SINGLE_QUOTE 39
#define BYTE_OPEN_PAREN 40
#define BYTE_CLOSE_PAREN 41
#define BYTE_STAR 42
#define BYTE_DASH 45
#define BYTE_SLASH 47
#define BYTE_DIGIT_ZERO 48
#define BYTE_DIGIT_NINE 57
#define BYTE_SMALL_A 97
#define BYTE_SMALL_Z 122
#define BYTE_BACKSLASH 92
#define BYTE_DELETE 127

(* A static fixture finds its edit by a marker, not by prose (quire#983, quire#1212; keyword: fixture
   anchors, the lint that tests/static/anchors.py was). `before` is the line the snippet is put in front
   of: a comment there must be a marker line `(* fixture: <name> *)`, kept for that purpose, so a reworded
   comment does not break the fixture; any other line (a function's name) is fine. With a checkout, the
   line must also be a line of the fixture's `file`, and no occurrence of it there may be a line inside a
   block comment (a continuation line is as fragile as the first line).

   usage: anchors <dir with accept/ and reject/> [<checkout>]
   The last line is `<n> fixtures, <m> refused`, and the exit status is 1 when m > 0 (as anchors.py's).
   A `before`, a `file` or an `expect` larger than 65536 bytes, or one
   that cannot be read, is refused as its own case. The module is read in chunks of 4096 bytes whatever its
   size: only the line being read is held, as the position in `before` it has matched.
   Spaces are the ASCII ones (Python's str.strip also strips the Unicode ones). *)

(* ============================================================
   `before`: a marker, or a comment
   ============================================================ *)

(* Whether a[p, n) is the word of a marker's name, [a-z0-9]+ *)
fn is_name_byte (c: int): bool = (c >= BYTE_SMALL_A && c <= BYTE_SMALL_Z) || (c >= BYTE_DIGIT_ZERO && c <= BYTE_DIGIT_NINE)

fun name_end {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p): [after:nat | p <= after; after <= n] int after =
  if p >= n then p
  else if is_name_byte(byte_in(a, n, p)) then name_end(a, n, p + 1)
  else p

(* Where `name(-name)*` from a position ends, or that there is no name there *)
datavtype names_found =
  | {after:nat} names_end_at of int after
  | no_name of ()

(* The end of `name(-name)*` from p *)
fun names_end {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p): names_found = let
  val after_name = name_end(a, n, p)
in
  if after_name = p then no_name()
  else if after_name >= n then names_end_at(after_name)
  else if byte_in(a, n, after_name) = BYTE_DASH then
    (case+ names_end(a, n, after_name + 1) of
     | ~no_name() => names_end_at(after_name)
     | ~names_end_at(after_names) => names_end_at(after_names))
  else names_end_at(after_name)
end

(* Python's MARKER on a[0, n): spaces, the opening, a name of words joined by single dashes and the closing, nothing after *)
fn is_marker {l:agz}{m:pos}{n:nat | n <= m} (a: !$A.arr(byte, l, m), n: int n): bool = let
  val opening = "(* fixture: "
  val closing = " *)"
  val opening_length = g1u2i(string1_length(opening))
  val closing_length = g1u2i(string1_length(closing))
  val mark_start = skip_space(a, n, 0)
in
  if ~has_text_at(a, n, mark_start, opening) then false
  else if mark_start + opening_length > n then false
  else
    case+ names_end(a, n, mark_start + opening_length) of
    | ~no_name() => false
    | ~names_end_at(after_names) =>
      if ~has_text_at(a, n, after_names, closing) then false
      else after_names + closing_length = n
end

(* a[0, n) starts, after its spaces, with an opening comment mark *)
fn starts_comment {l:agz}{m:pos}{n:nat | n <= m} (a: !$A.arr(byte, l, m), n: int n): bool =
  has_text_at(a, n, skip_space(a, n, 0), "(*")

(* ============================================================
   The module, read in chunks: does a line equal `before`, and is it in a comment
   ============================================================ *)

val g_depth = ref<int>(0)
val g_depth_at_start = ref<bool>(false)
val g_col = ref<[i:nat] int i>(0)
val g_equal = ref<bool>(true)

(* What the line's first two non-space bytes are *)
datatype line_lead =
  | LeadNone of ()
  | LeadParen of ()
  | LeadComment of ()
  | LeadOther of ()

val g_lead = ref<line_lead>(LeadNone())
(* An open parenthesis or a star read and not yet paired, as the pairs of one line go (Python's comment_lines) *)
val g_prev = ref<int>(0)
val g_found_equal = ref<bool>(false)
val g_found_comment = ref<bool>(false)

fn scan_reset (): void = let
  val () = !g_depth := 0
  val () = !g_depth_at_start := false
  val () = !g_col := 0
  val () = !g_equal := true
  val () = !g_lead := LeadNone()
  val () = !g_prev := 0
  val () = !g_found_equal := false
  val () = !g_found_comment := false
in () end

fn lead_is_comment (lead: line_lead): bool =
  case+ lead of
  | LeadNone() => false
  | LeadParen() => false
  | LeadComment() => true
  | LeadOther() => false

(* The lead of the line after a byte c that is not a newline *)
fn lead_after (lead: line_lead, c: int): line_lead =
  case+ lead of
  | LeadNone() => if is_space(c) then LeadNone() else if c = BYTE_OPEN_PAREN then LeadParen() else LeadOther()
  | LeadParen() => if c = BYTE_STAR then LeadComment() else LeadOther()
  | LeadComment() => LeadComment()
  | LeadOther() => LeadOther()

(* The line ends: it is counted when it is exactly `before` (before_length bytes) *)
fn line_done (before_length: int): void = let
  val () = (if !g_equal && !g_col = before_length then let
      val () = !g_found_equal := true
    in (if !g_depth_at_start || lead_is_comment(!g_lead) then !g_found_comment := true else ()) end
    else ())
  val () = !g_col := 0
  val () = !g_equal := true
  val () = !g_lead := LeadNone()
  val () = !g_prev := 0
  val () = !g_depth_at_start := (!g_depth > 0)
in () end

fn scan_byte {l:agz}{m:pos}{n:nat | n <= m} (before: !$A.arr(byte, l, m), before_length: int n, c: int): void =
  if c = BYTE_NEWLINE then line_done(before_length)
  else let
    val col = !g_col
    val () = (if !g_equal then (if col < before_length then (if byte_in(before, before_length, col) = c then () else !g_equal := false)
      else !g_equal := false) else ())
    val () = !g_lead := lead_after(!g_lead, c)
    val prev = !g_prev
    val () = (if prev = BYTE_OPEN_PAREN && c = BYTE_STAR then let
        val () = !g_depth := !g_depth + 1
      in !g_prev := 0 end
      else if prev = BYTE_STAR && c = BYTE_CLOSE_PAREN && !g_depth > 0 then let
        val () = !g_depth := !g_depth - 1
      in !g_prev := 0 end
      else !g_prev := c)
    val () = !g_col := col + 1
  in () end

fun scan_chunk {l:agz}{m:pos}{lb:agz}{mb:pos}{before_length:nat | before_length <= mb}{count:nat | count <= m}{i:nat | i <= count} .<count - i>.
  (chunk: !$A.arr(byte, l, m), count: int count, i: int i, before: !$A.arr(byte, lb, mb), before_length: int before_length): void =
  if i >= count then ()
  else let
    val () = scan_byte(before, before_length, byte2int0($A.get<byte>(chunk, i)))
  in scan_chunk(chunk, count, i + 1, before, before_length) end

(* Reads the open file to its end, each read continuing after the last (a read of 0 bytes is the end); fuel is
   the reads the size allows, so a file that grows while it is read is an error, not a loop *)
fun scan_fd {l:agz}{lb:agz}{mb:pos}{before_length:nat | before_length <= mb}{fuel:nat} .<fuel>.
  (fd: !$F.fd, chunk: !$A.arr(byte, l, 4096), before: !$A.arr(byte, lb, mb), before_length: int before_length, fuel: int fuel): $R.result(int, $F.io_error) =
  if fuel <= 0 then $R.err($F.DeviceError())
  else case+ $F.file_read(fd, chunk, 4096) of
  | ~$R.err(e) => $R.err(e)
  | ~$R.ok(got_bytes) =>
    if got_bytes = 0 then let
      val () = line_done(before_length)
    in $R.ok(0) end
    else let
      val () = scan_chunk(chunk, got_bytes, 0, before, before_length)
    in scan_fd(fd, chunk, before, before_length, fuel - 1) end

(* The reads the file's size allows, then the scan *)
fn scan_sized {l:agz}{lb:agz}{mb:pos}{before_length:nat | before_length <= mb}
  (fd: !$F.fd, chunk: !$A.arr(byte, l, 4096), before: !$A.arr(byte, lb, mb), before_length: int before_length): $R.result(int, $F.io_error) =
  case+ $F.fd_size(fd) of
  | ~$R.err(e) => $R.err(e)
  | ~$R.ok(file_size) => scan_fd(fd, chunk, before, before_length, file_size / 4096 + 2)

(* The module at the path (consumed): ok when it was read, with g_found_equal and g_found_comment set *)
fn scan_module {l:agz}{lb:agz}{mb:pos}{before_length:nat | before_length <= mb}
  (path: $A.arr(byte, l, 8192), before: !$A.arr(byte, lb, mb), before_length: int before_length): $R.result(int, $F.io_error) = let
  val @(fz, bv) = $A.freeze<byte>(path)
  val opened = $F.file_open(bv, 8192, $F.ReadOnly(), $F.OpenExisting(), 0)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  case+ opened of
  | ~$R.err(e) => $R.err(e)
  | ~$R.ok(fd) => let
      val () = scan_reset()
      val chunk = $A.alloc<byte>(4096)
      val r = scan_sized(fd, chunk, before, before_length)
      val () = $A.free<byte>(chunk)
      val () = $R.discard<int><$F.io_error>($F.file_close(fd))
    in r end
end

(* ============================================================
   Python's repr of `before`, for the message
   ============================================================ *)

fn print_hex_digit (v: int): void =
  if v < 10 then print_char(int2char0(BYTE_DIGIT_ZERO + v)) else print_char(int2char0(BYTE_SMALL_A + v - 10))

fun has_byte {l:agz}{m:pos}{n:nat | n <= m}{i:nat | i <= n} .<n - i>.
  (a: !$A.arr(byte, l, m), n: int n, i: int i, c: int): bool =
  if i >= n then false
  else if byte_in(a, n, i) = c then true
  else has_byte(a, n, i + 1, c)

fun print_repr_bytes {l:agz}{m:pos}{n:nat | n <= m}{i:nat | i <= n} .<n - i>.
  (a: !$A.arr(byte, l, m), n: int n, i: int i, quote: int): void =
  if i >= n then ()
  else let
    val c = byte_in(a, n, i)
    val () = (if c = BYTE_BACKSLASH then print! ("\\\\")
      else if c = quote then (print_char('\\'); print_char(int2char0(c)))
      else if c = BYTE_NEWLINE then print! ("\\n")
      else if c = BYTE_RETURN then print! ("\\r")
      else if c = BYTE_TAB then print! ("\\t")
      else if c < BYTE_SPACE || c = BYTE_DELETE then (print! ("\\x"); print_hex_digit(c / 16); print_hex_digit(c mod 16))
      else print_char(int2char0(c)))
  in print_repr_bytes(a, n, i + 1, quote) end

fn print_repr {l:agz}{m:pos}{n:nat | n <= m} (a: !$A.arr(byte, l, m), n: int n): void = let
  val quote = (if has_byte(a, n, 0, BYTE_SINGLE_QUOTE) && ~has_byte(a, n, 0, BYTE_DOUBLE_QUOTE) then BYTE_DOUBLE_QUOTE else BYTE_SINGLE_QUOTE): int
  val () = print_char(int2char0(quote))
  val () = print_repr_bytes(a, n, 0, quote)
in print_char(int2char0(quote)) end

(* ============================================================
   One fixture
   ============================================================ *)

val g_count = ref<int>(0)
val g_refused = ref<int>(0)

(* `<verdict>/<name>: ` of a finding *)
fn refusal {verdict_length:nat}{l:agz}{name_length:nat | name_length < 1024}
  (verdict: string verdict_length, name: !$A.arr(byte, l, 1024), name_length: int name_length): void = let
  val () = print! (verdict, "/")
  val () = print_span(name, 1024, 0, name_length)
  val () = print! (": ")
  val () = !g_refused := !g_refused + 1
in () end

(* <dir>/<verdict>/<name>/<leaf> as a path, or path_does_not_fit *)
fn fixture_path {verdict_length:nat}{leaf_length:nat}{ld:agz}{dir_length:nat | dir_length <= 4096}{ln:agz}{name_length:nat | name_length < 1024}{lp:agz}
  (path: !$A.arr(byte, lp, 8192), dir: !$A.arr(byte, ld, 4096), dir_length: int dir_length, verdict: string verdict_length,
   name: !$A.arr(byte, ln, 1024), name_length: int name_length, leaf: string leaf_length): path_end = let
  val after_verdict = path_join_bytes(path, path_fits(0), dir, dir_length, verdict)
  val after_slash = path_add_text(path, after_verdict, "/")
  val after_name = path_add_bytes(path, after_slash, name, name_length)
in path_add_text(path, after_name, leaf) end

(* The file named in `file` (a[0, n), stripped), under the checkout: os.path.join, an absolute one standing alone *)
fn module_path {la:agz}{ma:pos}{n:nat | n <= ma}{lc:agz}{checkout_length:nat | checkout_length <= 4096}{lp:agz}
  (path: !$A.arr(byte, lp, 8192), checkout: !$A.arr(byte, lc, 4096), checkout_length: int checkout_length,
   a: !$A.arr(byte, la, ma), n: int n): path_end = let
  val text_start = skip_space(a, n, 0)
  val text_end = trim_end(a, n, n)
in
  if text_start >= text_end then path_join_bytes(path, path_fits(0), checkout, checkout_length, "")
  else if byte_in(a, n, text_start) = BYTE_SLASH then path_add_range(path, path_fits(0), a, n, text_start, text_end)
  else path_add_range(path, path_join_bytes(path, path_fits(0), checkout, checkout_length, ""), a, n, text_start, text_end)
end

(* The module is scanned and the finding, if any, said; scan_path is consumed *)
fn judge_scan {verdict_length:nat}{lb:agz}{mb:pos}{before_length:nat | before_length <= mb}{ln:agz}{name_length:nat | name_length < 1024}
  {lp:agz}{lh:agz}
  (verdict: string verdict_length, before: !$A.arr(byte, lb, mb), before_length: int before_length, marker_bad: bool,
   name: !$A.arr(byte, ln, 1024), name_length: int name_length,
   scan_path: $A.arr(byte, lp, 8192), scan_end: path_end, shown_path: !$A.arr(byte, lh, 8192), shown_end: path_end): void =
  case+ scan_end of
  | ~path_does_not_fit() => let
    val () = $A.free<byte>(scan_path)
    val () = path_end_free(shown_end)
    val () = refusal(verdict, name, name_length)
  in println! ("the path of the module does not fit in 8191 bytes") end
  | ~path_fits(_) => (case+ scan_module(scan_path, before, before_length) of
    | ~$R.err(e) => let
        val () = refusal(verdict, name, name_length)
        val () = print! ("cannot read ")
        val () = print_path(shown_path, shown_end)
      in println! (": ", $F.io_error_text(e)) end
    | ~$R.ok(_) =>
      if ~(!g_found_equal) then let
        val () = refusal(verdict, name, name_length)
        val () = print! ("no line of ")
        val () = print_path(shown_path, shown_end)
        val () = print! (" equals `before`: ")
        val () = print_repr(before, before_length)
      in println! () end
      else if ~marker_bad && !g_found_comment && ~is_marker(before, before_length) then let
        val () = refusal(verdict, name, name_length)
        val () = print! ("`before` is a line of a comment with no marker: ")
        val () = print_repr(before, before_length)
        val () = path_end_free(shown_end)
      in println! (" (put `(* fixture: <name> *)` above the comment and anchor on that)") end
      else path_end_free(shown_end))

(* The checks against the module of one fixture whose `before` is before[0, before_length): its `file` is read
   and the module it names is scanned for a line that equals `before`, and for such a line inside a comment *)
fn judge_module {verdict_length:nat}{lb:agz}{mb:pos}{before_length:nat | before_length <= mb}{ld:agz}{dir_length:nat | dir_length <= 4096}
  {ln:agz}{name_length:nat | name_length < 1024}{lc:agz}{checkout_length:nat | checkout_length <= 4096}
  (verdict: string verdict_length, before: !$A.arr(byte, lb, mb), before_length: int before_length, marker_bad: bool,
   dir: !$A.arr(byte, ld, 4096), dir_length: int dir_length, name: !$A.arr(byte, ln, 1024), name_length: int name_length,
   checkout: !$A.arr(byte, lc, 4096), checkout_length: int checkout_length): void = let
  val file_path = new_path()
in
  case+ fixture_path(file_path, dir, dir_length, verdict, name, name_length, "/file") of
  | ~path_does_not_fit() => let
    val () = $A.free<byte>(file_path)
    val () = refusal(verdict, name, name_length)
  in println! ("the path of `file` does not fit in 8191 bytes") end
  | ~path_fits(_) =>
    case+ read_small(file_path) of
    | ~small_absent() => let
        val () = refusal(verdict, name, name_length)
      in println! ("no `file` to read") end
    | ~small_too_large() => let
        val () = refusal(verdict, name, name_length)
      in println! ("`file` is larger than 65536 bytes: it is not read") end
    | ~small_unreadable(e) => let
        val () = refusal(verdict, name, name_length)
      in println! ("`file` cannot be read: ", $F.io_error_text(e)) end
    | ~small_ok(file_text, file_length) => let
        val scan_path = new_path()
        val shown_path = new_path()
        val scan_end = module_path(scan_path, checkout, checkout_length, file_text, file_length)
        val shown_end = module_path(shown_path, checkout, checkout_length, file_text, file_length)
        val () = $A.free<byte>(file_text)
        val () = judge_scan(verdict, before, before_length, marker_bad, name, name_length, scan_path, scan_end, shown_path, shown_end)
      in $A.free<byte>(shown_path) end
end

fn judge_one {verdict_length:nat}{ld:agz}{dir_length:nat | dir_length <= 4096}{ln:agz}{name_length:nat | name_length < 1024}
  {lc:agz}{checkout_length:nat | checkout_length <= 4096}
  (verdict: string verdict_length, dir: !$A.arr(byte, ld, 4096), dir_length: int dir_length, name: !$A.arr(byte, ln, 1024),
   name_length: int name_length, checkout: !$A.arr(byte, lc, 4096), checkout_length: int checkout_length, has_checkout: bool): void = let
  val path = new_path()
in
  case+ fixture_path(path, dir, dir_length, verdict, name, name_length, "/before") of
  | ~path_does_not_fit() => let
    val () = $A.free<byte>(path)
    val () = !g_count := !g_count + 1
    val () = refusal(verdict, name, name_length)
  in println! ("the path of `before` does not fit in 8191 bytes") end
  | ~path_fits(_) =>
    case+ read_small(path) of
    | ~small_absent() => ()
    | ~small_too_large() => let
        val () = !g_count := !g_count + 1
        val () = refusal(verdict, name, name_length)
      in println! ("`before` is larger than 65536 bytes: it is not read") end
    | ~small_unreadable(e) => let
        val () = !g_count := !g_count + 1
        val () = refusal(verdict, name, name_length)
      in println! ("`before` cannot be read: ", $F.io_error_text(e)) end
    | ~small_ok(before, n) => let
        val () = !g_count := !g_count + 1
        val before_length = trim_newlines(before, n)
        val marker_bad = (starts_comment(before, before_length) && ~is_marker(before, before_length)): bool
        val () = (if marker_bad then let
            val () = refusal(verdict, name, name_length)
            val () = print! ("`before` is a comment with no marker: ")
            val () = print_repr(before, before_length)
          in println! (" (put `(* fixture: <name> *)` above it and anchor on that)") end else ())
        val () = (if has_checkout then
            judge_module(verdict, before, before_length, marker_bad, dir, dir_length, name, name_length, checkout, checkout_length)
          else ())
      in $A.free<byte>(before) end
end

fun judge_all {verdict_length:nat}{ld:agz}{dir_length:nat | dir_length <= 4096}{lc:agz}{checkout_length:nat | checkout_length <= 4096}
  {n:nat}{i:nat | i <= n} .<n - i>.
  (verdict: string verdict_length, dir: !$A.arr(byte, ld, 4096), dir_length: int dir_length, checkout: !$A.arr(byte, lc, 4096),
   checkout_length: int checkout_length, has_checkout: bool, entries: !$F.entries(n), n: int n, i: int i): void =
  if i >= n then ()
  else let
    val @(name, name_length) = entry_name(entries, i)
    val () = (if is_dot_name(name, name_length) then ()
      else judge_one(verdict, dir, dir_length, name, name_length, checkout, checkout_length, has_checkout))
    val () = $A.free<byte>(name)
  in judge_all(verdict, dir, dir_length, checkout, checkout_length, has_checkout, entries, n, i + 1) end

fn run_verdict {verdict_length:nat}{ld:agz}{dir_length:nat | dir_length <= 4096}{lc:agz}{checkout_length:nat | checkout_length <= 4096}
  (verdict: string verdict_length, dir: !$A.arr(byte, ld, 4096), dir_length: int dir_length, checkout: !$A.arr(byte, lc, 4096),
   checkout_length: int checkout_length, has_checkout: bool): void = let
  val path = new_path()
in
  case+ path_join_bytes(path, path_fits(0), dir, dir_length, verdict) of
  | ~path_does_not_fit() => let
    val () = $A.free<byte>(path)
    val () = println! (verdict, ": the path does not fit in 8191 bytes")
  in !g_refused := !g_refused + 1 end
  | ~path_fits(_) =>
    case+ read_directory(path) of
    | ~$R.err(e) => (case+ e of
        | $F.NotFound() => ()
        | $F.NotADirectory() => ()
        | _ => let
            val () = println! (verdict, ": cannot list the directory: ", $F.io_error_text(e))
          in !g_refused := !g_refused + 1 end)
    | ~$R.ok(entries) => let
        val n = $F.entries_count(entries)
        val () = judge_all(verdict, dir, dir_length, checkout, checkout_length, has_checkout, entries, n, 0)
      in $F.entries_free(entries) end
end

(* The run on the arguments: true when it ran and refused nothing *)
fn run_args {l:agz}{n:nat | n <= 4096} (args: !$A.arr(byte, l, 4096), n: int n): bool =
  if n >= 4096 then let
    val () = println! ("the arguments are longer than 4095 bytes")
  in false end
  else let
    val dir_start = arg_start(args, n, 0, 1)
  in
    if dir_start >= n then let
      val () = println! ("usage: anchors <dir with accept/ and reject/> [<checkout>]")
    in false end
    else let
      val dir_end = arg_end(args, n, dir_start)
      val @(dir, dir_length) = arg_copy(args, n, dir_start, dir_end)
      val checkout_start = arg_start(args, n, dir_end, 1)
      val checkout_end = arg_end(args, n, checkout_start)
      val @(checkout, checkout_length) = arg_copy(args, n, checkout_start, checkout_end)
      val has_checkout = (checkout_end > checkout_start): bool
      val () = run_verdict("accept", dir, dir_length, checkout, checkout_length, has_checkout)
      val () = run_verdict("reject", dir, dir_length, checkout, checkout_length, has_checkout)
      val () = $A.free<byte>(dir)
      val () = $A.free<byte>(checkout)
      val () = println! (!g_count, " fixtures, ", !g_refused, " refused")
    in !g_refused = 0 end
  end

fn run_main {l:agz} (args: $A.arr(byte, l, 4096)): bool = let
  val passed = (case+ $E.args_read(args, 4096) of
    | ~$R.none() => let
        val () = println! ("usage: anchors <dir with accept/ and reject/> [<checkout>]")
      in false end
    | ~$R.some(n) => run_args(args, n)): bool
  val () = $A.free<byte>(args)
in passed end

(* The exit status is 1 when anything was refused or the arguments were wrong, as anchors.py's *)
implement main0 () = if run_main($A.alloc<byte>(4096)) then () else exit_void(1)
