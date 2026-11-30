#target native

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use env as E
#use file as F
#use result as R

staload "lint_text.sats"

(* A static fixture finds its edit by a marker, not by prose (quire#983, quire#1212; keyword: fixture
   anchors, the lint that tests/static/anchors.py was). `before` is the line the snippet is put in front
   of: a comment there must be a marker line `(* fixture: <name> *)`, kept for that purpose, so a reworded
   comment does not break the fixture; any other line (a function's name) is fine. With a checkout, the
   line must also be a line of the fixture's `file`, and no occurrence of it there may be a line inside a
   block comment (a continuation line is as fragile as the first line).

   usage: anchors <dir with accept/ and reject/> [<checkout>]
   The last line is `<n> fixtures, <m> refused`; the verdict is m = 0 (a bats program has no exit status
   to set, so run.sh reads the line). A `before`, a `file` or an `expect` larger than 65536 bytes, or one
   that cannot be read, is refused as its own case. The module is read in chunks of 4096 bytes whatever its
   size: only the line being read is held, as the position in `before` it has matched.
   Spaces are the ASCII ones (Python's str.strip also strips the Unicode ones). *)

(* ============================================================
   `before`: a marker, or a comment
   ============================================================ *)

(* Whether a[p, n) is the word of a marker's name, [a-z0-9]+ *)
fn is_name_byte (c: int): bool = (c >= 97 && c <= 122) || (c >= 48 && c <= 57)

fun name_end {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p): [q:nat | p <= q; q <= n] int q =
  if p >= n then p
  else if is_name_byte(byte_in(a, n, p)) then name_end(a, n, p + 1)
  else p

(* The end of `name(-name)*` from p, or -1 when there is no name at p *)
fun names_end {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p): [q:int] int q = let
  val q = name_end(a, n, p)
in
  if q = p then ~1
  else if q >= n then q
  else if byte_in(a, n, q) = 45 then let
    val r = names_end(a, n, q + 1)
  in if r < 0 then q else r end
  else q
end

(* Python's MARKER on a[0, n): spaces, the mark, ' fixture: ', a name of words joined by single dashes, a space and the closing mark, nothing after *)
fn is_marker {l:agz}{m:pos}{n:nat | n <= m} (a: !$A.arr(byte, l, m), n: int n): bool = let
  val p = skip_space(a, n, 0)
in
  if ~has_text_at(a, n, p, "(* fixture: ", 12, 0) then false
  else if p + 12 > n then false
  else let
    val q = names_end(a, n, p + 12)
  in
    if q < 0 then false
    else if ~has_text_at(a, n, q, " *)", 3, 0) then false
    else q + 3 = n
  end
end

(* a[0, n) starts, after its spaces, with an opening comment mark *)
fn starts_comment {l:agz}{m:pos}{n:nat | n <= m} (a: !$A.arr(byte, l, m), n: int n): bool =
  has_text_at(a, n, skip_space(a, n, 0), "(*", 2, 0)

(* ============================================================
   The module, read in chunks: does a line equal `before`, and is it in a comment
   ============================================================ *)

val g_depth = ref<int>(0)
val g_depth_at_start = ref<bool>(false)
val g_col = ref<[i:int] int i>(0)
val g_equal = ref<bool>(true)
(* The line's first two non-space bytes: 0 none yet, 1 an open parenthesis, 2 an opening comment mark, 3 anything else *)
val g_lead = ref<int>(0)
(* An open parenthesis or a star read and not yet paired, as the pairs of one line go (Python's comment_lines) *)
val g_prev = ref<int>(0)
val g_found_equal = ref<bool>(false)
val g_found_comment = ref<bool>(false)

fn scan_reset (): void = let
  val () = !g_depth := 0
  val () = !g_depth_at_start := false
  val () = !g_col := 0
  val () = !g_equal := true
  val () = !g_lead := 0
  val () = !g_prev := 0
  val () = !g_found_equal := false
  val () = !g_found_comment := false
in () end

(* The line ends: it is counted when it is exactly `before` (bn bytes) *)
fn line_done (bn: int): void = let
  val () = (if !g_equal && !g_col = bn then let
      val () = !g_found_equal := true
    in (if !g_depth_at_start || !g_lead = 2 then !g_found_comment := true else ()) end
    else ())
  val () = !g_col := 0
  val () = !g_equal := true
  val () = !g_lead := 0
  val () = !g_prev := 0
  val () = !g_depth_at_start := (!g_depth > 0)
in () end

fn scan_byte {l:agz}{m:pos}{n:nat | n <= m} (before: !$A.arr(byte, l, m), bn: int n, c: int): void =
  if c = 10 then line_done(bn)
  else let
    val col = !g_col
    val () = (if !g_equal then (if col < bn && byte_in(before, bn, col) = c then () else !g_equal := false) else ())
    val lead = !g_lead
    val () = (if lead = 0 then (if is_space(c) then () else if c = 40 then !g_lead := 1 else !g_lead := 3)
      else if lead = 1 then (if c = 42 then !g_lead := 2 else !g_lead := 3)
      else ())
    val prev = !g_prev
    val () = (if prev = 40 && c = 42 then let
        val () = !g_depth := !g_depth + 1
      in !g_prev := 0 end
      else if prev = 42 && c = 41 && !g_depth > 0 then let
        val () = !g_depth := !g_depth - 1
      in !g_prev := 0 end
      else !g_prev := c)
    val () = !g_col := col + 1
  in () end

fun scan_chunk {l:agz}{m:pos}{lb:agz}{mb:pos}{nb:nat | nb <= mb}{k:nat | k <= m}{i:nat | i <= k} .<k - i>.
  (chunk: !$A.arr(byte, l, m), k: int k, i: int i, before: !$A.arr(byte, lb, mb), bn: int nb): void =
  if i >= k then ()
  else let
    val () = scan_byte(before, bn, byte2int0($A.get<byte>(chunk, i)))
  in scan_chunk(chunk, k, i + 1, before, bn) end

(* Reads the open file to its end, each read continuing after the last (a read of 0 bytes is the end); fuel is
   the reads the size allows, so a file that grows while it is read is an error, not a loop *)
fun scan_fd {l:agz}{lb:agz}{mb:pos}{nb:nat | nb <= mb}{fuel:nat} .<fuel>.
  (fd: !$F.fd, chunk: !$A.arr(byte, l, 4096), before: !$A.arr(byte, lb, mb), bn: int nb, fuel: int fuel): $R.result(int, $F.io_error) =
  if fuel <= 0 then $R.err($F.DeviceError())
  else case+ $F.file_read(fd, chunk, 4096) of
  | ~$R.err(e) => $R.err(e)
  | ~$R.ok(k) =>
    if k = 0 then let
      val () = line_done(bn)
    in $R.ok(0) end
    else let
      val () = scan_chunk(chunk, k, 0, before, bn)
    in scan_fd(fd, chunk, before, bn, fuel - 1) end

(* The reads the file's size allows, then the scan *)
fn scan_sized {l:agz}{lb:agz}{mb:pos}{nb:nat | nb <= mb}
  (fd: !$F.fd, chunk: !$A.arr(byte, l, 4096), before: !$A.arr(byte, lb, mb), bn: int nb): $R.result(int, $F.io_error) =
  case+ $F.fd_size(fd) of
  | ~$R.err(e) => $R.err(e)
  | ~$R.ok(z) => scan_fd(fd, chunk, before, bn, z / 4096 + 2)

(* The module at the path (consumed): ok when it was read, with g_found_equal and g_found_comment set *)
fn scan_module {l:agz}{lb:agz}{mb:pos}{nb:nat | nb <= mb}
  (path: $A.arr(byte, l, 8192), before: !$A.arr(byte, lb, mb), bn: int nb): $R.result(int, $F.io_error) = let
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
      val r = scan_sized(fd, chunk, before, bn)
      val () = $A.free<byte>(chunk)
      val () = $R.discard<int><$F.io_error>($F.file_close(fd))
    in r end
end

(* ============================================================
   Python's repr of `before`, for the message
   ============================================================ *)

fn print_hex_digit (v: int): void =
  if v < 10 then print_char(int2char0(48 + v)) else print_char(int2char0(87 + v))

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
    val () = (if c = 92 then print! ("\\\\")
      else if c = quote then (print_char('\\'); print_char(int2char0(c)))
      else if c = 10 then print! ("\\n")
      else if c = 13 then print! ("\\r")
      else if c = 9 then print! ("\\t")
      else if c < 32 || c = 127 then (print! ("\\x"); print_hex_digit(c / 16); print_hex_digit(c mod 16))
      else print_char(int2char0(c)))
  in print_repr_bytes(a, n, i + 1, quote) end

fn print_repr {l:agz}{m:pos}{n:nat | n <= m} (a: !$A.arr(byte, l, m), n: int n): void = let
  val quote = (if has_byte(a, n, 0, 39) && ~has_byte(a, n, 0, 34) then 34 else 39): int
  val () = print_char(int2char0(quote))
  val () = print_repr_bytes(a, n, 0, quote)
in print_char(int2char0(quote)) end

(* ============================================================
   One fixture
   ============================================================ *)

val g_count = ref<int>(0)
val g_refused = ref<int>(0)

(* `<verdict>/<name>: ` of a finding *)
fn refusal {vl:nat}{l:agz}{k:nat | k < 1024} (verdict: string vl, name: !$A.arr(byte, l, 1024), k: int k): void = let
  val () = print! (verdict, "/")
  val () = print_span(name, 1024, 0, k)
  val () = print! (": ")
  val () = !g_refused := !g_refused + 1
in () end

(* <dir>/<verdict>/<name>/<leaf> as a path, or a position of 8192 when it does not fit *)
fn fixture_path {vl:nat}{tl:nat}{ld:agz}{dn:nat | dn <= 4096}{ln:agz}{k:nat | k < 1024}{lp:agz}
  (path: !$A.arr(byte, lp, 8192), dir: !$A.arr(byte, ld, 4096), dn: int dn, verdict: string vl, name: !$A.arr(byte, ln, 1024), k: int k, leaf: string tl): [q:nat | q <= 8192] int q = let
  val p1 = path_join_bytes(path, 0, dir, dn, verdict)
  val p2 = path_add_text(path, p1, "/")
  val p3 = path_add_bytes(path, p2, name, k)
in path_add_text(path, p3, leaf) end

(* The file named in `file` (a[0, n), stripped), under the checkout dir[0, dn): os.path.join, an absolute one standing alone *)
fn module_path {la:agz}{ma:pos}{n:nat | n <= ma}{lc:agz}{cn:nat | cn <= 4096}{lp:agz}
  (path: !$A.arr(byte, lp, 8192), checkout: !$A.arr(byte, lc, 4096), cn: int cn, a: !$A.arr(byte, la, ma), n: int n): [q:nat | q <= 8192] int q = let
  val s = skip_space(a, n, 0)
  val e = trim_end(a, n, n)
in
  if s >= e then path_join_bytes(path, 0, checkout, cn, "")
  else if byte_in(a, n, s) = 47 then path_add_range(path, 0, a, n, s, e)
  else path_add_range(path, path_join_bytes(path, 0, checkout, cn, ""), a, n, s, e)
end

(* The module is scanned and the finding, if any, said; scan_path is consumed *)
fn judge_scan {vl:nat}{lb:agz}{mb:pos}{bl:nat | bl <= mb}{ln:agz}{k:nat | k < 1024}{lp:agz}{lh:agz}{hp:nat | hp <= 8192}
  (verdict: string vl, before: !$A.arr(byte, lb, mb), bl: int bl, marker_bad: bool, name: !$A.arr(byte, ln, 1024), k: int k,
   scan_path: $A.arr(byte, lp, 8192), sp: int, shown_path: !$A.arr(byte, lh, 8192), hp: int hp): void =
  if sp >= 8192 then let
            val () = $A.free<byte>(scan_path)
            val () = refusal(verdict, name, k)
          in println! ("the path of the module does not fit in 8191 bytes") end
          else (case+ scan_module(scan_path, before, bl) of
            | ~$R.err(e) => let
                val () = refusal(verdict, name, k)
                val () = print! ("cannot read ")
                val () = print_path(shown_path, hp)
              in println! (": ", $F.io_error_text(e)) end
            | ~$R.ok(_) =>
              if ~(!g_found_equal) then let
                val () = refusal(verdict, name, k)
                val () = print! ("no line of ")
                val () = print_path(shown_path, hp)
                val () = print! (" equals `before`: ")
                val () = print_repr(before, bl)
              in println! () end
              else if ~marker_bad && !g_found_comment && ~is_marker(before, bl) then let
                val () = refusal(verdict, name, k)
                val () = print! ("`before` is a line of a comment with no marker: ")
                val () = print_repr(before, bl)
              in println! (" (put `(* fixture: <name> *)` above the comment and anchor on that)") end
              else ())

(* The checks of one fixture whose `before` is a[0, bl); the comment it is in is the finding; the checks of one fixture whose `before` is a[0, bl) *)
fn judge_module {vl:nat}{lb:agz}{mb:pos}{bl:nat | bl <= mb}{ld:agz}{dn:nat | dn <= 4096}{ln:agz}{k:nat | k < 1024}{lc:agz}{cn:nat | cn <= 4096}
  (verdict: string vl, before: !$A.arr(byte, lb, mb), bl: int bl, marker_bad: bool, dir: !$A.arr(byte, ld, 4096), dn: int dn,
   name: !$A.arr(byte, ln, 1024), k: int k, checkout: !$A.arr(byte, lc, 4096), cn: int cn): void = let
  val fpath = new_path()
  val fp = fixture_path(fpath, dir, dn, verdict, name, k, "/file")
in
  if fp >= 8192 then let
    val () = $A.free<byte>(fpath)
    val () = refusal(verdict, name, k)
  in println! ("the path of `file` does not fit in 8191 bytes") end
  else
    case+ read_small(fpath) of
    | ~small_absent() => let
        val () = refusal(verdict, name, k)
      in println! ("no `file` to read") end
    | ~small_too_large() => let
        val () = refusal(verdict, name, k)
      in println! ("`file` is larger than 65536 bytes: it is not read") end
    | ~small_unreadable(e) => let
        val () = refusal(verdict, name, k)
      in println! ("`file` cannot be read: ", $F.io_error_text(e)) end
    | ~small_ok(fa, fn_len) => let
        val scan_path = new_path()
        val shown_path = new_path()
        val sp = module_path(scan_path, checkout, cn, fa, fn_len)
        val hp = module_path(shown_path, checkout, cn, fa, fn_len)
        val () = $A.free<byte>(fa)
        val () = judge_scan(verdict, before, bl, marker_bad, name, k, scan_path, sp, shown_path, hp)
      in $A.free<byte>(shown_path) end
end

fn judge_one {vl:nat}{ld:agz}{dn:nat | dn <= 4096}{ln:agz}{k:nat | k < 1024}{lc:agz}{cn:nat | cn <= 4096}
  (verdict: string vl, dir: !$A.arr(byte, ld, 4096), dn: int dn, name: !$A.arr(byte, ln, 1024), k: int k,
   checkout: !$A.arr(byte, lc, 4096), cn: int cn, has_checkout: bool): void = let
  val path = new_path()
  val p = fixture_path(path, dir, dn, verdict, name, k, "/before")
in
  if p >= 8192 then let
    val () = $A.free<byte>(path)
    val () = !g_count := !g_count + 1
    val () = refusal(verdict, name, k)
  in println! ("the path of `before` does not fit in 8191 bytes") end
  else
    case+ read_small(path) of
    | ~small_absent() => ()
    | ~small_too_large() => let
        val () = !g_count := !g_count + 1
        val () = refusal(verdict, name, k)
      in println! ("`before` is larger than 65536 bytes: it is not read") end
    | ~small_unreadable(e) => let
        val () = !g_count := !g_count + 1
        val () = refusal(verdict, name, k)
      in println! ("`before` cannot be read: ", $F.io_error_text(e)) end
    | ~small_ok(before, n) => let
        val () = !g_count := !g_count + 1
        val bl = trim_newlines(before, n)
        val marker_bad = (starts_comment(before, bl) && ~is_marker(before, bl)): bool
        val () = (if marker_bad then let
            val () = refusal(verdict, name, k)
            val () = print! ("`before` is a comment with no marker: ")
            val () = print_repr(before, bl)
          in println! (" (put `(* fixture: <name> *)` above it and anchor on that)") end else ())
        val () = (if has_checkout then judge_module(verdict, before, bl, marker_bad, dir, dn, name, k, checkout, cn) else ())
      in $A.free<byte>(before) end
end

fun judge_all {vl:nat}{ld:agz}{dn:nat | dn <= 4096}{lc:agz}{cn:nat | cn <= 4096}{n:nat}{i:nat | i <= n} .<n - i>.
  (verdict: string vl, dir: !$A.arr(byte, ld, 4096), dn: int dn, checkout: !$A.arr(byte, lc, 4096), cn: int cn, has_checkout: bool,
   es: !$F.entries(n), n: int n, i: int i): void =
  if i >= n then ()
  else let
    val @(name, k) = entry_name(es, i)
    val () = (if is_dot_name(name, k) then () else judge_one(verdict, dir, dn, name, k, checkout, cn, has_checkout))
    val () = $A.free<byte>(name)
  in judge_all(verdict, dir, dn, checkout, cn, has_checkout, es, n, i + 1) end

fn run_verdict {vl:nat}{ld:agz}{dn:nat | dn <= 4096}{lc:agz}{cn:nat | cn <= 4096}
  (verdict: string vl, dir: !$A.arr(byte, ld, 4096), dn: int dn, checkout: !$A.arr(byte, lc, 4096), cn: int cn, has_checkout: bool): void = let
  val path = new_path()
  val p = path_join_bytes(path, 0, dir, dn, verdict)
in
  if p >= 8192 then let
    val () = $A.free<byte>(path)
    val () = println! (verdict, ": the path does not fit in 8191 bytes")
  in !g_refused := !g_refused + 1 end
  else
    case+ read_directory(path) of
    | ~$R.err(e) => (case+ e of
        | $F.NotFound() => ()
        | $F.NotADirectory() => ()
        | _ => let
            val () = println! (verdict, ": cannot list the directory: ", $F.io_error_text(e))
          in !g_refused := !g_refused + 1 end)
    | ~$R.ok(es) => let
        val n = $F.entries_count(es)
        val () = judge_all(verdict, dir, dn, checkout, cn, has_checkout, es, n, 0)
      in $F.entries_free(es) end
end

fn run_args {l:agz}{n:nat | n <= 4096} (args: !$A.arr(byte, l, 4096), n: int n): void =
  if n >= 4096 then println! ("the arguments are longer than 4095 bytes")
  else let
    val s1 = arg_start(args, n, 0, 1)
  in
    if s1 >= n then println! ("usage: anchors <dir with accept/ and reject/> [<checkout>]")
    else let
      val e1 = arg_end(args, n, s1)
      val @(dir, dn) = arg_copy(args, n, s1, e1)
      val s2 = arg_start(args, n, e1, 1)
      val e2 = arg_end(args, n, s2)
      val @(checkout, cn) = arg_copy(args, n, s2, e2)
      val has_checkout = (e2 > s2): bool
      val () = run_verdict("accept", dir, dn, checkout, cn, has_checkout)
      val () = run_verdict("reject", dir, dn, checkout, cn, has_checkout)
      val () = $A.free<byte>(dir)
      val () = $A.free<byte>(checkout)
    in println! (!g_count, " fixtures, ", !g_refused, " refused") end
  end

fn run_main {l:agz} (args: $A.arr(byte, l, 4096)): void = let
  val () = (case+ $E.args_read(args, 4096) of
    | ~$R.none() => println! ("usage: anchors <dir with accept/ and reject/> [<checkout>]")
    | ~$R.some(n) => run_args(args, n))
in $A.free<byte>(args) end

implement main0 () = run_main($A.alloc<byte>(4096))
