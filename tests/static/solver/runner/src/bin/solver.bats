#target native

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use builder as B
#use env as E
#use file as F
#use list as L
#use process as P
#use result as R

(* solver: runs the solver fixtures (tests/static/solver/{accept,reject}/*.dats) with a patsopt
   (keyword: solver fixtures, quire#594, quire#1209; the notes are .claude/rules/ci.md, "The solver
   fixtures written from the sources").

   Each fixture is one ATS file that needs only the prelude: an accept fixture is a TRUE statement and must
   type-check; a reject fixture is a FALSE one and must fail with an unsolved constraint (or a type
   mismatch), and exactly as its .expect says (quire#837): one block for each error patsopt prints, in
   order, `line <the line>`, `function <the declaration the line is in>`, then patsopt's error and the lines
   it adds to it, with its variable numbers as `_`.

   usage: solver --ats-home DIR --dir DIR --work DIR [--known FILE] [--record] [--only TEXT]... [--quiet]

   Bounds, each stated where it is used: the arguments are at most 4096 bytes; patsopt's output and the
   expect text made from it at most 524288 bytes (a longer one fails the fixture, it is never cut); a name
   in a directory at most 1023 bytes; a path at most 524288 bytes. *)

(* ------------------------------------------------------------------ *)
(* Bytes: peek reads 0 outside the first m bytes *)

fn peek {l:agz}{n:pos}{m:nat | m <= n}{p:int}
  (src: !$A.borrow(byte, l, n), p: int p, m: int m): int =
  if p < 0 then 0
  else if p >= m then 0
  else byte2int0($A.read<byte>(src, p))

fn is_digit (b: int): bool = b >= 48 && b <= 57

fn is_word (b: int): bool =
  is_digit(b) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || b = 95

fn is_letter (b: int): bool = (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || b = 95

(* Python's whitespace of a str: space, and tab to carriage return *)
fn is_space (b: int): bool = b = 32 || (b >= 9 && b <= 13)

(* The first newline of bv[p, m), or m *)
fun line_end {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), p: int p, m: int m): [r:nat | p <= r; r <= m] int r =
  if p >= m then p
  else if peek(bv, p, m) = 10 then p
  else line_end(bv, p + 1, m)

(* ------------------------------------------------------------------ *)
(* Cursors: each takes a position (or -1) and gives the one after what it read, or -1 *)

fn lit {l:agz}{n:pos}{m:nat | m <= n}{p:int}{sn:nat}
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p, s: string sn): [r:int | r >= ~1; r <= m] int r = let
  fun loop {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m}{sn:nat}{i:nat | i <= sn} .<sn - i>.
    (bv: !$A.borrow(byte, l, n), m: int m, p: int p, s: string sn, slen: int sn, i: int i)
    : [r:int | r >= ~1; r <= m] int r =
    if i >= slen then p
    else if p >= m then ~1
    else if peek(bv, p, m) = char2int0(string_get_at(s, i)) then loop(bv, m, p + 1, s, slen, i + 1)
    else ~1
in
  if p < 0 then ~1
  else if p > m then ~1
  else loop(bv, m, p, s, g1u2i(string1_length(s)), 0)
end

(* Whether byte b is in the class: 0 digits, 1 word characters, 2 not spaces, 3 word characters or a
   quote, 4 spaces *)
fn in_class (kind: int, b: int): bool =
  if kind = 0 then is_digit(b)
  else if kind = 1 then is_word(b)
  else if kind = 2 then not(is_space(b))
  else if kind = 3 then (is_word(b) || b = 39)
  else is_space(b)

(* The end of the run of bytes of a class from p *)
fun run_of {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p, kind: int): [r:nat | p <= r; r <= m] int r =
  if p >= m then p
  else if in_class(kind, peek(bv, p, m)) then run_of(bv, m, p + 1, kind)
  else p

(* One byte of the class or more, from p, or -1 when there is none *)
fn run1 {l:agz}{n:pos}{m:nat | m <= n}{p:int}
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p, kind: int): [r:int | r >= ~1; r <= m] int r =
  if p < 0 then ~1
  else if p > m then ~1
  else let
    val q = run_of(bv, m, p, kind)
  in if q > p then q else ~1 end

(* The number the digits from p make, at most 9 of them *)
fun number_loop {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m}{k:nat | k <= 9} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p, acc: int, k: int k): int =
  if p >= m then acc
  else let
    val b = peek(bv, p, m)
  in
    if is_digit(b) then (if k < 9 then number_loop(bv, m, p + 1, acc * 10 + (b - 48), k + 1) else acc)
    else acc
  end

fn number_at {l:agz}{n:pos}{m:nat | m <= n}{p:int}
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p): int =
  if p < 0 then ~1
  else if p > m then ~1
  else number_loop(bv, m, p, 0, 0)

(* Whether bv[p, m) is only spaces *)
fun blank_from {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p): bool =
  if p >= m then true
  else if is_space(peek(bv, p, m)) then blank_from(bv, m, p + 1)
  else false

(* Whether the len bytes of x from xa are those of y from ya (both ranges are inside xm and ym) *)
fun bytes_at {lx:agz}{nx:pos}{mx:nat | mx <= nx}{ly:agz}{ny:pos}{my:nat | my <= ny}{xa,ya:int}{i:nat} .<i>.
  (x: !$A.borrow(byte, lx, nx), mx: int mx, xa: int xa, y: !$A.borrow(byte, ly, ny), my: int my, ya: int ya, i: int i): bool =
  if i <= 0 then true
  else if peek(x, xa + i - 1, mx) = peek(y, ya + i - 1, my) then bytes_at(x, mx, xa, y, my, ya, i - 1)
  else false

(* Whether x[xa, xz) is y[0, my) *)
fn range_is {lx:agz}{nx:pos}{mx:nat | mx <= nx}{ly:agz}{ny:pos}{my:nat | my <= ny}{xa,xz:int}
  (x: !$A.borrow(byte, lx, nx), mx: int mx, xa: int xa, xz: int xz, y: !$A.borrow(byte, ly, ny), my: int my): bool =
  if xa < 0 then false
  else if xz > mx then false
  else if xz - xa <> my then false
  else bytes_at(x, mx, xa, y, my, 0, my)

(* Whether y[ya, ya + yl) (inside my) is somewhere in x[0, mx) *)
fun has_sub {lx:agz}{nx:pos}{mx:nat | mx <= nx}{ly:agz}{ny:pos}{my:nat | my <= ny}{ya:int}{yl:nat}{i:nat | i <= mx} .<mx - i>.
  (x: !$A.borrow(byte, lx, nx), mx: int mx, y: !$A.borrow(byte, ly, ny), my: int my, ya: int ya, yl: int yl, i: int i): bool =
  if i + yl > mx then false
  else if bytes_at(x, mx, i, y, my, ya, yl) then true
  else if i >= mx then false
  else has_sub(x, mx, y, my, ya, yl, i + 1)

(* Whether the text s is in bv[p, m) at or after p *)
fun has_text {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m}{sn:nat} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p, s: string sn): bool =
  if p >= m then false
  else if lit(bv, m, p, s) >= 0 then true
  else has_text(bv, m, p + 1, s)

(* The first line of bv[0, m) after its leading spaces, at most 160 bytes of it, printed *)
fun print_line {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m}{k:nat | k <= 160} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p, k: int k): void =
  if p >= m then ()
  else if k >= 160 then ()
  else let
    val b = peek(bv, p, m)
  in
    if b = 10 then ()
    else let val () = print_char(int2char0(b)) in print_line(bv, m, p + 1, k + 1) end
  end

(* bv[a, z) printed *)
fun print_range {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p, z: int): void =
  if p >= m then ()
  else if p >= z then ()
  else let val () = print_char(int2char0(peek(bv, p, m))) in print_range(bv, m, p + 1, z) end

fun skip_space_from {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p): [r:nat | p <= r; r <= m] int r = run_of(bv, m, p, 4)

(* ------------------------------------------------------------------ *)
(* Builder_v writers: a byte that does not fit is dropped, which leaves the builder full (524288 bytes) *)

fn put_char_v (out: !$B.builder_v >> $B.builder_v, v: int): void =
  if $B.length(out) < 524288 then $B.put_char(out, $AR.low_byte(v)) else ()

fn put_string_v {sn:nat} (out: !$B.builder_v >> $B.builder_v, s: string sn): void = let
  fun loop {sl:nat}{i:nat | i <= sl} .<sl - i>.
    (out: !$B.builder_v >> $B.builder_v, s: string sl, slen: int sl, i: int i): void =
    if i >= slen then ()
    else let
      val () = put_char_v(out, char2int0(string_get_at(s, i)))
    in loop(out, s, slen, i + 1) end
in loop(out, s, g1u2i(string1_length(s)), 0) end

fn put_int_v (out: !$B.builder_v >> $B.builder_v, v: int): void =
  if $B.length(out) + 11 <= 524288 then $B.put_int(out, v) else ()

(* src[start, stop) appended to dst, stopping at the end of src (max bytes) or of the builder *)
fn put_range_v {l:agz}{n:pos}{m:nat | m <= n}{s:int}
  (src: !$A.borrow(byte, l, n), start: int s, stop: int, max: int m,
   dst: !$B.builder_v >> $B.builder_v): void = let
  fun loop {l:agz}{n:pos}{m:nat | m <= n}{j:nat | j <= m}{bm:nat | bm <= $B.BUILDER_CAP} .<m - j>.
    (src: !$A.borrow(byte, l, n), j: int j, stop: int, max: int m,
     dst: !$B.builder(bm) >> $B.builder_v): void =
    if j >= max then ()
    else if j >= stop then ()
    else if $B.length(dst) >= 524288 then ()
    else let
      val () = $B.put_char(dst, $AR.low_byte(byte2int0($A.read<byte>(src, j))))
    in loop(src, j + 1, stop, max, dst) end
in
  if start < 0 then ()
  else if start > max then ()
  else loop(src, start, stop, max, dst)
end

(* ------------------------------------------------------------------ *)
(* The errors of a patsopt run, as the expect text says them *)

(* The first line of a patsopt error, parsed: @(the end of `<path>.dats: <d>(line=` or -1, the start
   of the message or -1, the line number)
   `<path>.dats: <d>(line=<L>, offs=<d>) -- <d>(line=<d>, offs=<d>): error(<word>): <message>`.
   The first also ends a line that is not an error. *)
fn parse_header {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m}
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p): [a,b:int] @(int a, int b, int) = let
  val q = run_of(bv, m, p, 2)
  val t = (if q - p >= 7 then lit(bv, m, q - 6, ".dats:") else ~1):[r:int | r >= ~1; r <= m] int r
  val s1 = (if t = q then lit(bv, m, q, " ") else ~1):[r:int | r >= ~1; r <= m] int r
  val d1 = run1(bv, m, s1, 0)
  val s2 = lit(bv, m, d1, "(line=")
  val d2 = run1(bv, m, s2, 0)
  val ln = number_at(bv, m, s2)
  val s3 = lit(bv, m, d2, ", offs=")
  val d3 = run1(bv, m, s3, 0)
  val s4 = lit(bv, m, d3, ") -- ")
  val d4 = run1(bv, m, s4, 0)
  val s5 = lit(bv, m, d4, "(line=")
  val d5 = run1(bv, m, s5, 0)
  val s6 = lit(bv, m, d5, ", offs=")
  val d6 = run1(bv, m, s6, 0)
  val s7 = lit(bv, m, d6, "): error(")
  val w = run1(bv, m, s7, 1)
  val s8 = lit(bv, m, w, "): ")
in @(s2, s8, ln) end

(* Whether the line bv[p, m) starts as the lines that end an error's message *)
fn ends_error {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m}
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p): bool =
  lit(bv, m, p, "typechecking has failed") >= 0
  || lit(bv, m, p, "exit(ATS)") >= 0
  || lit(bv, m, p, "patsopt(") >= 0

(* The end of `$12$3`: digits, more `$digits` *)
fun dollars {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p): [r:nat | p <= r; r <= m] int r =
  if p >= m then p
  else if peek(bv, p, m) = 36 then let
    val d = run1(bv, m, p + 1, 0)
  in if d > p then dollars(bv, m, d) else p end
  else p

(* The end of an optional `(-12)` at p *)
fn optional_number {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m}
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p): [r:nat | p <= r; r <= m] int r = let
  val o = lit(bv, m, p, "(")
  val s = (if o >= 0 then (if peek(bv, o, m) = 45 then o + 1 else o) else ~1): [r:int | r >= ~1; r <= m + 1] int r
  val d = run1(bv, m, s, 0)
  val c = lit(bv, m, d, ")")
in if c > p then c else p end

fun unnumbered_loop {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p, z: int, out: !$B.builder_v >> $B.builder_v): void =
  if p >= m then ()
  else if p >= z then ()
  else let
    val b = peek(bv, p, m)
    val s2 = lit(bv, m, p, "S2EVar(")
    val d = run1(bv, m, s2, 0)
    val arrow = lit(bv, m, d, "->")
    val paren = lit(bv, m, d, ")")
    val v4 = lit(bv, m, p, "S2Evar(")
    val id = (if v4 >= 0 then (if is_letter(peek(bv, v4, m)) then run_of(bv, m, v4, 3) else ~1) else ~1): [r:int | r >= ~1; r <= m] int r
    val q1 = lit(bv, m, id, "(")
    val q2 = run1(bv, m, q1, 0)
    val q3 = lit(bv, m, q2, "))")
  in
    if arrow > p then let
      val () = put_string_v(out, "S2EVar(_->")
    in unnumbered_loop(bv, m, arrow, z, out) end
    else if paren > p then let
      val () = put_string_v(out, "S2EVar(_)")
    in unnumbered_loop(bv, m, paren, z, out) end
    else if q3 > p then let
      val () = put_string_v(out, "S2Evar(")
      val () = put_range_v(bv, v4, id, m, out)
      val () = put_string_v(out, "(_))")
    in unnumbered_loop(bv, m, q3, z, out) end
    else if b = 36 then let
      val d1 = run1(bv, m, p + 1, 0)
    in
      if d1 > p then let
        val d2 = dollars(bv, m, d1)
        val d3 = optional_number(bv, m, d2)
        val () = put_string_v(out, "$_")
      in unnumbered_loop(bv, m, d3, z, out) end
      else let
        val () = put_char_v(out, b)
      in unnumbered_loop(bv, m, p + 1, z, out) end
    end
    else let
      val () = put_char_v(out, b)
    in unnumbered_loop(bv, m, p + 1, z, out) end
  end

(* patsopt numbers its variables as it goes, so a line above the error moves them: the numbers of
   bv[a, z) are written as `_`. One pass is the five substitutions of the Python runner in order: each
   starts at a byte of its own (S2EVar, $, S2Evar) and none makes another's match (the fifth, a name with a
   `$` number inside S2Evar, never matches after the third has taken every `$` number). *)
fn put_unnumbered {l:agz}{n:pos}{m:nat | m <= n}{a:int}
  (bv: !$A.borrow(byte, l, n), a: int a, z: int, m: int m, out: !$B.builder_v >> $B.builder_v): void =
  if a < 0 then ()
  else if a > m then ()
  else unnumbered_loop(bv, m, a, z, out)

(* The declaration a line starts: @(start, end) of its name, or -1.
   an optional `extern` and spaces, a keyword of prfun, prfn, primplement, prval, fun, fn, implement, val or
   dataprop and spaces, any `{...}` groups with their spaces, then a name of letters, digits, `_` and quotes. *)
fun find_close {l:agz}{n:pos}{m:nat | m <= n}{q:nat | q <= m} .<m - q>.
  (bv: !$A.borrow(byte, l, n), m: int m, q: int q): [r:int | r == ~1 || (q <= r && r < m)] int r =
  if q >= m then ~1
  else if peek(bv, q, m) = 125 then q
  else find_close(bv, m, q + 1)

fun skip_groups {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p): [r:nat | p <= r; r <= m] int r =
  if p >= m then p
  else if peek(bv, p, m) = 123 then let
    val c = find_close(bv, m, p + 1)
  in
    if c < 0 then p else skip_groups(bv, m, run_of(bv, m, c + 1, 4))
  end
  else p

fn decl_name {l:agz}{n:pos}{m:nat | m <= n}{s:nat | s <= m}
  (bv: !$A.borrow(byte, l, n), m: int m, s: int s): [a,z:int] @(int a, int z) = let
  val ex = lit(bv, m, s, "extern")
  val exw = run1(bv, m, ex, 4)
  val p0 = (if exw >= 0 then exw else s): [r:int | r >= ~1; r <= m] int r
  val k1 = lit(bv, m, p0, "prfun")
  val k2 = lit(bv, m, p0, "prfn")
  val k3 = lit(bv, m, p0, "primplement")
  val k4 = lit(bv, m, p0, "prval")
  val k5 = lit(bv, m, p0, "fun")
  val k6 = lit(bv, m, p0, "fn")
  val k7 = lit(bv, m, p0, "implement")
  val k8 = lit(bv, m, p0, "val")
  val k9 = lit(bv, m, p0, "dataprop")
  val kp = (if k1 >= 0 then k1 else if k2 >= 0 then k2 else if k3 >= 0 then k3 else if k4 >= 0 then k4
    else if k5 >= 0 then k5 else if k6 >= 0 then k6 else if k7 >= 0 then k7 else if k8 >= 0 then k8
    else k9): [r:int | r >= ~1; r <= m] int r
  val sp = run1(bv, m, kp, 4)
in
  if sp < 0 then @(~1, ~1)
  else let
    val id0 = skip_groups(bv, m, sp)
  in
    if is_letter(peek(bv, id0, m)) then let
      val ie = run_of(bv, m, id0, 3)
    in @(id0, ie) end
    else @(~1, ~1)
  end
end

(* The start of the line that ends at q (the newline before q, or 0) *)
fun back_to_line_start {l:agz}{n:pos}{m:nat | m <= n}{q:nat | q <= m} .<q>.
  (bv: !$A.borrow(byte, l, n), m: int m, q: int q): [r:nat | r <= q] int r =
  if q <= 0 then 0
  else if peek(bv, q - 1, m) = 10 then q
  else back_to_line_start(bv, m, q - 1)

(* The start of the line k lines after the one at p; the last line when there are fewer *)
fun forward_lines {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p, k: int): [r:nat | p <= r; r <= m] int r =
  if k <= 0 then p
  else if p >= m then p
  else let
    val e = line_end(bv, p, m)
  in
    if e >= m then p else forward_lines(bv, m, e + 1, k - 1)
  end

(* The name of the nearest declaration at or above the line at s *)
fun find_decl {l:agz}{n:pos}{m:nat | m <= n}{s:nat | s <= m} .<s>.
  (bv: !$A.borrow(byte, l, n), m: int m, s: int s): [a,z:int] @(int a, int z) = let
  val e = line_end(bv, s, m)
  val @(a, z) = decl_name(bv, e, s)
in
  if a >= 0 then @(a, z)
  else if s <= 0 then @(~1, ~1)
  else find_decl(bv, m, back_to_line_start(bv, m, s - 1))
end

(* The newlines of bv[0, m) *)
fun count_lines {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p, acc: int): int =
  if p >= m then acc
  else count_lines(bv, m, p + 1, (if peek(bv, p, m) = 10 then acc + 1 else acc))

(* The function the fixture's line ln is in: its name appended, or `-` *)
fn put_function {l:agz}{n:pos}{fm:nat | fm <= n}
  (fb: !$A.borrow(byte, l, n), fm: int fm, ln: int, out: !$B.builder_v >> $B.builder_v): void = let
  val lines = count_lines(fb, fm, 0, 0) + 1
  val index = (if ln < lines then ln - 1 else lines - 1): int
  val start = forward_lines(fb, fm, 0, index)
  val @(a, z) = (if ln < 1 then @(~1, ~1) else find_decl(fb, fm, start)): [a,z:int] @(int a, int z)
in
  if a >= 0 then put_range_v(fb, a, z, fm, out) else put_char_v(out, 45)
end

(* The expect text of the errors in ob[0, om) for the fixture fb[0, fm): a block for each error, apart by a
   blank line, the line, the function, the message with its continuation lines; a final newline *)
fun scan_errors {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m}{lf:agz}{nf:pos}{fm:nat | fm <= nf} .<m - p>.
  (ob: !$A.borrow(byte, l, n), om: int m, p: int p, fb: !$A.borrow(byte, lf, nf), fm: int fm,
   out: !$B.builder_v >> $B.builder_v, count: int, current: bool): void =
  if p >= om then put_char_v(out, 10)
  else let
    val e = line_end(ob, p, om)
    val nx = (if e >= om then om else e + 1): [r:nat | p < r; r <= m] int r
    val @(s2, ms, ln) = parse_header(ob, e, p)
  in
    if ms >= 0 then let
      val () = (if count > 0 then put_string_v(out, "\n\n") else ())
      val () = put_string_v(out, "line ")
      val () = put_int_v(out, ln)
      val () = put_string_v(out, "\nfunction ")
      val () = put_function(fb, fm, ln, out)
      val () = put_char_v(out, 10)
      val () = put_unnumbered(ob, ms, e, e, out)
    in scan_errors(ob, om, nx, fb, fm, out, count + 1, true) end
    else if s2 >= 0 then scan_errors(ob, om, nx, fb, fm, out, count, false)
    else if ends_error(ob, e, p) then scan_errors(ob, om, nx, fb, fm, out, count, false)
    else if current then
      (if blank_from(ob, e, p) then scan_errors(ob, om, nx, fb, fm, out, count, current)
      else let
        val () = put_char_v(out, 10)
        val () = put_unnumbered(ob, p, e, e, out)
      in scan_errors(ob, om, nx, fb, fm, out, count, current) end)
    else scan_errors(ob, om, nx, fb, fm, out, count, current)
  end

(* The kinds of every `error(<word>)` of bv[0, m): whether there is one, and one that is not `3` *)
fun error_kinds {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (bv: !$A.borrow(byte, l, n), m: int m, p: int p, any: bool, other: bool): @(bool, bool) =
  if p >= m then @(any, other)
  else let
    val a = lit(bv, m, p, "error(")
    val w = run1(bv, m, a, 1)
    val c = lit(bv, m, w, ")")
  in
    if c >= 0 then
      (if w - a = 1 && peek(bv, a, m) = 51 then error_kinds(bv, m, p + 1, true, other)
      else error_kinds(bv, m, p + 1, true, true))
    else error_kinds(bv, m, p + 1, any, other)
  end

(* ------------------------------------------------------------------ *)
(* Files: a path is a builder's text, copied into an array one longer (the NUL is the last byte) *)

datavtype whole_file =
  | {la,l:agz}{m:pos}{n:nat | n < m}
    whole_ok of ($A.arena(byte, la, m, m, 1), $A.arrx(byte, l, m, la), int m, int n)
  | whole_err of $F.io_error

(* The file just opened, read whole in an arena of its own; a file of any size (solver fixtures) *)
fn whole_of_open (opened: $R.result($F.fd, $F.io_error)): whole_file =
  case+ opened of
  | ~$R.err(e) => whole_err(e)
  | ~$R.ok(fd) =>
    (case+ $F.fd_size(fd) of
    | ~$R.err(e) => let
        val () = $R.discard<int><$F.io_error>($F.file_close(fd))
      in whole_err(e) end
    | ~$R.ok(z) =>
      if z >= 268435455 then let
        val () = $R.discard<int><$F.io_error>($F.file_close(fd))
      in whole_err($F.FileTooLarge()) end
      else (case+ $A.arena_create<byte>(z + 1) of
      | ~$A.arena_none() => let
          val () = $R.discard<int><$F.io_error>($F.file_close(fd))
        in whole_err($F.OutOfMemory()) end
      | ~$A.arena_some(ar) => let
          val p = $A.arena_alloc<byte>(ar, z + 1)
          val read_result = $F.file_read(fd, p, z + 1)
          val () = $R.discard<int><$F.io_error>($F.file_close(fd))
        in
          case+ read_result of
          | ~$R.ok(k) =>
            if k = z then whole_ok(ar, p, z + 1, z)
            else let
              val () = $A.arena_return<byte>(ar, p)
              val () = $A.arena_destroy<byte>(ar)
            in whole_err($F.DeviceError()) end
          | ~$R.err(e) => let
              val () = $A.arena_return<byte>(ar, p)
              val () = $A.arena_destroy<byte>(ar)
            in whole_err(e) end
        end))

fn whole_free {la,l:agz}{m:pos}
  (ar: $A.arena(byte, la, m, m, 1), p: $A.arrx(byte, l, m, la)): void = let
  val () = $A.arena_return<byte>(ar, p)
in $A.arena_destroy<byte>(ar) end

(* The builder's text in an array of exactly its length + 1 bytes, the last a zero *)
fn exact_path (b: $B.builder_v): [l:agz][n:pos | n <= 524289] @($A.arr(byte, l, n), int n) = let
  val @(small, len) = $B.into_arr(b)
  val grown = $A.alloc<byte>(len + 1)
  val @(fz, bv) = $A.freeze<byte>(small)
  val @(text, rest) = $A.borrow_split<byte>(fz, bv, len)
  val () = $A.write_borrow(grown, 0, text, len)
  val () = $A.drop<byte>(fz, $A.borrow_join<byte>(fz, text, rest))
  val () = $A.free<byte>($A.thaw<byte>(fz))
in @(grown, len + 1) end

(* The file at the builder's text, read whole *)
fn whole_of_builder (b: $B.builder_v): whole_file = let
  val @(pa, pn) = exact_path(b)
  val @(fz, pbv) = $A.freeze<byte>(pa)
  val w = whole_of_open($F.file_open(pbv, pn, $F.ReadOnly(), $F.OpenExisting(), 0))
  val () = $A.drop<byte>(fz, pbv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in w end

(* The file at the builder's text, opened *)
fn open_builder (b: $B.builder_v, access: $F.access, opening: $F.opening): $R.result($F.fd, $F.io_error) = let
  val @(pa, pn) = exact_path(b)
  val @(fz, pbv) = $A.freeze<byte>(pa)
  val r = $F.file_open(pbv, pn, access, opening, 420)
  val () = $A.drop<byte>(fz, pbv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in r end

(* The text of b written to the file at the path builder, which is made empty first; whether it all went *)
fn write_text (path: $B.builder_v, text: $B.builder_v): bool =
  case+ open_builder(path, $F.WriteOnly(), $F.CreateOrTruncate()) of
  | ~$R.err(_) => let val () = $B.builder_free(text) in false end
  | ~$R.ok(fd) => let
      val @(arr, len) = $B.into_arr(text)
      val @(fz, bv) = $A.freeze<byte>(arr)
      val @(piece, rest) = $A.borrow_split<byte>(fz, bv, len)
      val done = (if len > 0 then (case+ $F.file_write(fd, piece, len) of
        | ~$R.ok(_) => true
        | ~$R.err(_) => false) else true): bool
      val () = $A.drop<byte>(fz, $A.borrow_join<byte>(fz, piece, rest))
      val () = $A.free<byte>($A.thaw<byte>(fz))
      val closed = (case+ $F.file_close(fd) of
        | ~$R.ok(_) => true
        | ~$R.err(_) => false): bool
    in done && closed end

(* A path for spawn: the builder's text and a zero, the zero proved by the array package's cell proofs *)
fn nul_path (b: $B.builder_v)
  : [l:agz][n:pos | n <= $B.BUILDER_CAP + 1][cs:$A.cells][k:nat | k < n] ($P.NUL_AT(cs, n, k) | $A.barr(l, n, cs), int k) = let
  val @(small, len) = $B.into_arr(b)
  val grown = $A.alloc<byte>(len + 1)
  val @(fz, bv) = $A.freeze<byte>(small)
  val @(text, rest) = $A.borrow_split<byte>(fz, bv, len)
  val () = $A.write_borrow(grown, 0, text, len)
  val () = $A.drop<byte>(fz, $A.borrow_join<byte>(fz, text, rest))
  val () = $A.free<byte>($A.thaw<byte>(fz))
  val (cells | a) = $A.barr_of_arr(grown)
  val (set | a) = $A.barr_set(a, len, 0)
  prval len_ok = $A.setc_len(set, cells)
  prval nul_ok = $A.setc_nth_same(set)
  prval nul = $P.NUL_mk(len_ok, nul_ok)
in (nul | a, len) end

fn mk_arg (b: $B.builder_v): $P.arg_entry = let
  val @(arr, len) = $B.into_arr(b)
in @(arr, len) end

(* ------------------------------------------------------------------ *)
(* The run: the arguments, the counts *)

val g_failed = ref<int>(0)
val g_count = ref<int>(0)
val g_quiet = ref<bool>(false)
val g_record = ref<bool>(false)
val g_bad_usage = ref<bool>(false)
(* the ranges of the arguments that name the ATS home, the fixtures' directory and the known file, or -1 *)
val g_home_a = ref<[n:int] int n>(~1)
val g_home_z = ref<[n:int] int n>(~1)
val g_dir_a = ref<[n:int] int n>(~1)
val g_dir_z = ref<[n:int] int n>(~1)
val g_known_a = ref<[n:int] int n>(~1)
val g_known_z = ref<[n:int] int n>(~1)
val g_work_a = ref<[n:int] int n>(~1)
val g_work_z = ref<[n:int] int n>(~1)

fun nul_at {l:agz}{p:nat | p <= 4096} .<4096 - p>.
  (buf: !$A.borrow(byte, l, 4096), p: int p, k: int): [r:nat | p <= r; r <= 4096] int r =
  if p >= 4096 then p
  else if p >= k then p
  else if peek(buf, p, 4096) = 0 then p
  else nul_at(buf, p + 1, k)

(* The arguments from p (am bytes): the value of an option waits in `want` (1 home, 2 dir, 3 known, 4 skipped, 5 work) *)
fun parse_args {l:agz}{am:nat | am <= 4096}{p:nat | p <= 4096} .<4096 - p>.
  (buf: !$A.borrow(byte, l, 4096), am: int am, p: int p, want: int): void =
  if p >= am then (if want > 0 then (!g_bad_usage := true) else ())
  else let
    val z = nul_at(buf, p, am)
    val nx = (if z + 1 > 4096 then 4096 else z + 1): [r:nat | r <= 4096; r > p] int r
  in
    if want = 1 then let
      val () = (!g_home_a := p)
      val () = (!g_home_z := z)
    in parse_args(buf, am, nx, 0) end
    else if want = 2 then let
      val () = (!g_dir_a := p)
      val () = (!g_dir_z := z)
    in parse_args(buf, am, nx, 0) end
    else if want = 3 then let
      val () = (!g_known_a := p)
      val () = (!g_known_z := z)
    in parse_args(buf, am, nx, 0) end
    else if want = 5 then let
      val () = (!g_work_a := p)
      val () = (!g_work_z := z)
    in parse_args(buf, am, nx, 0) end
    else if want = 4 then parse_args(buf, am, nx, 0)
    else if lit(buf, z, p, "--ats-home") = z then parse_args(buf, am, nx, 1)
    else if lit(buf, z, p, "--dir") = z then parse_args(buf, am, nx, 2)
    else if lit(buf, z, p, "--known") = z then parse_args(buf, am, nx, 3)
    else if lit(buf, z, p, "--work") = z then parse_args(buf, am, nx, 5)
    else if lit(buf, z, p, "--only") = z then parse_args(buf, am, nx, 4)
    else if lit(buf, z, p, "--record") = z then let
      val () = (!g_record := true)
    in parse_args(buf, am, nx, 0) end
    else if lit(buf, z, p, "--quiet") = z then let
      val () = (!g_quiet := true)
    in parse_args(buf, am, nx, 0) end
    else let
      val () = (!g_bad_usage := true)
    in parse_args(buf, am, nx, 0) end
  end

(* Over the arguments: whether there is a --only, and whether the text after one is in the label lb[0, lm) *)
fun only_scan {l:agz}{am:nat | am <= 4096}{ll:agz}{ln:pos}{lm:nat | lm <= ln}{p:nat | p <= 4096} .<4096 - p>.
  (buf: !$A.borrow(byte, l, 4096), am: int am, p: int p, previous: bool, has: bool, hit: bool,
   lb: !$A.borrow(byte, ll, ln), lm: int lm): @(bool, bool) =
  if p >= am then @(has, hit)
  else let
    val z = nul_at(buf, p, am)
    val here = (if previous then has_sub(lb, lm, buf, 4096, p, z - p, 0) else false): bool
    val nx = (if z + 1 > 4096 then 4096 else z + 1): [r:nat | r <= 4096; r > p] int r
  in only_scan(buf, am, nx, lit(buf, z, p, "--only") = z, has || previous, hit || here, lb, lm) end

(* The label of a fixture and the lines about it *)
fn print_label {l:agz}{n:pos}{m:nat | m <= n} (lb: !$A.borrow(byte, l, n), lm: int m): void =
  print_range(lb, lm, 0, lm)

fn say_ok {l:agz}{n:pos}{m:nat | m <= n} (lb: !$A.borrow(byte, l, n), lm: int m): void =
  if !g_quiet then ()
  else let
    val () = print! ("ok   ")
    val () = print_label(lb, lm)
  in print_newline() end

(* FAIL <label>: and the count; the rest of the line is the caller's *)
fn say_fail_head {l:agz}{n:pos}{m:nat | m <= n} (lb: !$A.borrow(byte, l, n), lm: int m): void = let
  val () = (!g_failed := !g_failed + 1)
  val () = print! ("FAIL ")
  val () = print_label(lb, lm)
in print! (": ") end

(* Whether the label is a name of the known file *)
fun token_in {lk:agz}{nk:pos}{km:nat | km <= nk}{p:nat | p <= km}{ll:agz}{ln:pos}{lm:nat | lm <= ln} .<km - p>.
  (kb: !$A.borrow(byte, lk, nk), km: int km, p: int p, lb: !$A.borrow(byte, ll, ln), lm: int lm): bool = let
  val a = skip_space_from(kb, km, p)
in
  if a >= km then false
  else let
    val z = run_of(kb, km, a, 2)
  in
    if range_is(kb, km, a, z, lb, lm) then true
    else if z > p then token_in(kb, km, z, lb, lm)
    else false
  end
end

fn kind_name {sn:nat} (kind: int, b: !$B.builder_v >> $B.builder_v): void =
  if kind = 0 then put_string_v(b, "accept") else put_string_v(b, "reject")

(* The directory's own path of a kind of fixture, then `/<stem><ext>` of a fixture *)
fn fixture_path {la:agz}{ln:agz}{nn:pos}{nl:nat | nl <= nn}{sn:nat}
  (abv: !$A.borrow(byte, la, 4096), kind: int, nbv: !$A.borrow(byte, ln, nn), nl: int nl, ext: string sn): $B.builder_v = let
  var b : $B.builder_v = $B.create()
  val () = put_range_v(abv, !g_dir_a, !g_dir_z, 4096, b)
  val () = put_string_v(b, "/")
  val () = kind_name{0}(kind, b)
  val () = put_string_v(b, "/")
  val () = put_range_v(nbv, 0, nl, nl, b)
  val () = put_string_v(b, ext)
in b end

(* <the work directory>/solver-out, where patsopt's output goes *)
fn out_path {la:agz}(abv: !$A.borrow(byte, la, 4096)): $B.builder_v = let
  var b : $B.builder_v = $B.create()
  val () = put_range_v(abv, !g_work_a, !g_work_z, 4096, b)
  val () = put_string_v(b, "/solver-out")
in b end

(* patsopt -tc -d <fixture> with PATSHOME, its stdout and stderr in the file out of the temporary directory:
   0 it ran and ended, 1 the file could not be made, 2 it did not start, 3 its end could not be waited for *)
fn run_patsopt {la:agz}{ln:agz}{nn:pos}{nl:nat | nl <= nn}
  (abv: !$A.borrow(byte, la, 4096), kind: int, nbv: !$A.borrow(byte, ln, nn), nl: int nl): int =
  case+ open_builder(out_path(abv), $F.WriteOnly(), $F.CreateOrTruncate()) of
  | ~$R.err(_) => 1
  | ~$R.ok(fd0) => let
      val () = $R.discard<int><$F.io_error>($F.file_close(fd0))
    in
      case+ open_builder(out_path(abv), $F.WriteOnly(), $F.CreateOrAppend()) of
      | ~$R.err(_) => 1
      | ~$R.ok(fd_out) =>
        (case+ open_builder(out_path(abv), $F.WriteOnly(), $F.CreateOrAppend()) of
        | ~$R.err(_) => let
            val () = $R.discard<int><$F.io_error>($F.file_close(fd_out))
          in 1 end
        | ~$R.ok(fd_err) => let
            var home : $B.builder_v = $B.create()
            val () = put_range_v(abv, !g_home_a, !g_home_z, 4096, home)
            val () = put_string_v(home, "/bin/patsopt")
            val (nul | parr, plen) = nul_path(home)
            val @(fz_p, bv_p) = $A.barr_freeze(parr)
            var a0 : $B.builder_v = $B.create()
            val () = put_string_v(a0, "patsopt")
            var a1 : $B.builder_v = $B.create()
            val () = put_string_v(a1, "-tc")
            var a2 : $B.builder_v = $B.create()
            val () = put_string_v(a2, "-d")
            val a3 = fixture_path(abv, kind, nbv, nl, ".dats")
            val argv = $L.list_vt_cons(mk_arg(a0), $L.list_vt_cons(mk_arg(a1),
              $L.list_vt_cons(mk_arg(a2), $L.list_vt_cons(mk_arg(a3), $L.list_vt_nil()))))
            var e0 : $B.builder_v = $B.create()
            val () = put_string_v(e0, "PATSHOME=")
            val () = put_range_v(abv, !g_home_a, !g_home_z, 4096, e0)
            val extra = $L.list_vt_cons(mk_arg(e0), $L.list_vt_nil())
            val sr = $P.spawn_inherit_env_with_proved(nul | bv_p, argv, extra,
              $P.dev_null(), $P.inherit_fd(fd_out), $P.inherit_fd(fd_err))
            val () = $A.cborrow_drop(fz_p, bv_p)
            val () = $A.barr_free($A.barr_thaw(fz_p))
          in
            case+ sr of
            | ~$R.err(_) => 2
            | ~$R.ok(sp) => let
                val+ ~$P.spawn_pipes_mk(child, sin_p, sout_p, serr_p) = sp
                val () = $P.pipe_end_close(sin_p)
                val () = $P.pipe_end_close(sout_p)
                val () = $P.pipe_end_close(serr_p)
              in
                case+ $P.child_wait_outcome(child) of
                | ~$P.child_exited(_) => 0
                | ~$P.child_signaled(_) => 0
                | ~$P.child_wait_failed(_) => 3
                | ~$P.child_wait_unexpected(_) => 3
              end
          end)
    end

(* The expect text of the errors in ob[0, om) of the fixture fb[0, fm) *)
fn expect_of {lo:agz}{no:pos}{om:nat | om <= no}{lf:agz}{nf:pos}{fm:nat | fm <= nf}
  (ob: !$A.borrow(byte, lo, no), om: int om, fb: !$A.borrow(byte, lf, nf), fm: int fm): $B.builder_v = let
  var ex : $B.builder_v = $B.create()
  val () = scan_errors(ob, om, 0, fb, fm, ex, 0, false)
in ex end

(* A reject fixture whose patsopt output is ob[0, om): its errors must be exactly those its expect says *)
fn check_reject {la:agz}{ln:agz}{nn:pos}{nl:nat | nl <= nn}{lo:agz}{no:pos}{om:nat | om <= no}{ll:agz}{lq:pos}{lm:nat | lm <= lq}
  (abv: !$A.borrow(byte, la, 4096), nbv: !$A.borrow(byte, ln, nn), nl: int nl,
   ob: !$A.borrow(byte, lo, no), om: int om, lb: !$A.borrow(byte, ll, lq), lm: int lm): void =
  case+ whole_of_builder(fixture_path(abv, 1, nbv, nl, ".dats")) of
  | ~whole_err(_) => let
      val () = say_fail_head(lb, lm)
    in println! ("cannot read the fixture") end
  | ~whole_ok(far, fp, fsz, flen) => let
      val @(fzf, fbv) = $A.freeze<byte>(fp)
      val ex = expect_of(ob, om, fbv, flen)
      val full = ($B.length(ex) >= 524288)
      val () = (
        if full then let
          val () = $B.builder_free(ex)
          val () = say_fail_head(lb, lm)
        in println! ("the expect text is longer than 524288 bytes") end
        else if !g_record then let
          val wrote = write_text(fixture_path(abv, 1, nbv, nl, ".expect"), ex)
        in
          if wrote then say_ok(lb, lm)
          else let
            val () = say_fail_head(lb, lm)
          in println! ("cannot write the expect") end
        end
        else (case+ whole_of_builder(fixture_path(abv, 1, nbv, nl, ".expect")) of
          | ~whole_err(_) => let
              val () = $B.builder_free(ex)
              val () = say_fail_head(lb, lm)
              val () = print! ("rejected, but it has no ")
              val () = print_range(nbv, nl, 0, nl)
            in println! (".expect saying how") end
          | ~whole_ok(ear, ep, esz, elen) => let
              val @(fze, ebv) = $A.freeze<byte>(ep)
              val @(xarr, xlen) = $B.into_arr(ex)
              val @(fzx, xbv) = $A.freeze<byte>(xarr)
              val () = (
                if range_is(ebv, elen, 0, elen, xbv, xlen) then say_ok(lb, lm)
                else let
                  val () = say_fail_head(lb, lm)
                  val () = print! ("rejected, but not as ")
                  val () = print_range(nbv, nl, 0, nl)
                  val () = println! (".expect says; patsopt says:")
                  val () = print_range(xbv, xlen, 0, xlen)
                in print_newline() end)
              val () = $A.drop<byte>(fzx, xbv)
              val () = $A.free<byte>($A.thaw<byte>(fzx))
              val () = $A.drop<byte>(fze, ebv)
              val () = whole_free(ear, $A.thaw<byte>(fze))
            in () end))
      val () = $A.drop<byte>(fzf, fbv)
    in whole_free(far, $A.thaw<byte>(fzf)) end

(* The verdict of one fixture from patsopt's output ob[0, om) *)
fn judge {la:agz}{lk:agz}{nk:pos}{km:nat | km <= nk}{ln:agz}{nn:pos}{nl:nat | nl <= nn}{lo:agz}{no:pos}{om:nat | om <= no}{ll:agz}{lq:pos}{lm:nat | lm <= lq}
  (abv: !$A.borrow(byte, la, 4096), kb: !$A.borrow(byte, lk, nk), km: int km, kind: int,
   nbv: !$A.borrow(byte, ln, nn), nl: int nl, ob: !$A.borrow(byte, lo, no), om: int om,
   lb: !$A.borrow(byte, ll, lq), lm: int lm): void = let
  val @(any, other) = error_kinds(ob, om, 0, false, false)
  val failed = has_text(ob, om, 0, "typechecking has failed")
  val accepted = (not(failed)) && (not(any))
in
  if other then let
    val () = say_fail_head(lb, lm)
    val () = print! ("broken fixture (not a type or constraint error): ")
    val () = print_line(ob, om, skip_space_from(ob, om, 0), 0)
  in print_newline() end
  else if (accepted && kind = 0) || ((not(accepted)) && kind <> 0) then
    (if kind = 0 then say_ok(lb, lm) else check_reject(abv, nbv, nl, ob, om, lb, lm))
  else if token_in(kb, km, 0, lb, lm) then let
    val () = print! ("KNOWN ")
    val () = print_label(lb, lm)
  in println! (" (the solver of this build is unsound here)") end
  else let
    val () = say_fail_head(lb, lm)
  in
    if accepted then println! ("accepted a false statement")
    else let
      val () = print! ("rejected a true statement: ")
      val () = print_line(ob, om, skip_space_from(ob, om, 0), 0)
    in print_newline() end
  end
end

(* One fixture, when --only wants it *)
fn run_fixture {la:agz}{am:int}{lk:agz}{nk:pos}{km:nat | km <= nk}{ln:agz}{nn:pos}{nl:nat | nl <= nn}
  (abv: !$A.borrow(byte, la, 4096), am: int am, kb: !$A.borrow(byte, lk, nk), km: int km,
   kind: int, nbv: !$A.borrow(byte, ln, nn), nl: int nl): void = let
  var lab : $B.builder_v = $B.create()
  val () = kind_name{0}(kind, lab)
  val () = put_string_v(lab, "/")
  val () = put_range_v(nbv, 0, nl, nl, lab)
  val @(larr, lm) = $B.into_arr(lab)
  val @(fzl, lb) = $A.freeze<byte>(larr)
  val amc = (if am > 4096 then 4096 else if am < 0 then 0 else am): [a:nat | a <= 4096] int a
  val @(has, hit) = only_scan(abv, amc, 0, false, false, false, lb, lm)
  val () = (
    if has && not(hit) then ()
    else let
      val () = (!g_count := !g_count + 1)
      val ran = run_patsopt(abv, kind, nbv, nl)
    in
      if ran <> 0 then let
        val () = say_fail_head(lb, lm)
      in println! ("patsopt did not run (", ran, ")") end
      else (case+ whole_of_builder(out_path(abv)) of
        | ~whole_err(_) => let
            val () = say_fail_head(lb, lm)
          in println! ("cannot read patsopt's output") end
        | ~whole_ok(oar, opiece, osz, olen) => let
            val @(fzo, obv) = $A.freeze<byte>(opiece)
            val () = judge(abv, kb, km, kind, nbv, nl, obv, olen, lb, lm)
            val () = $A.drop<byte>(fzo, obv)
          in whole_free(oar, $A.thaw<byte>(fzo)) end)
    end)
  val () = $A.drop<byte>(fzl, lb)
in $A.free<byte>($A.thaw<byte>(fzl)) end

(* The entries i up to n of a directory, the fixtures among them run *)
fun run_entries {la:agz}{am:int}{lk:agz}{nk:pos}{km:nat | km <= nk}{n:nat}{i:nat | i <= n} .<n - i>.
  (abv: !$A.borrow(byte, la, 4096), am: int am, kb: !$A.borrow(byte, lk, nk), km: int km,
   kind: int, es: !$F.entries(n), n: int n, i: int i): void =
  if i >= n then ()
  else let
    val nbuf = $A.alloc<byte>(1024)
    val k = $F.entries_name(es, i, nbuf, 1024)
    val @(fz, nbv) = $A.freeze<byte>(nbuf)
    val () = (if k > 5 then (if lit(nbv, k, k - 5, ".dats") = k then run_fixture(abv, am, kb, km, kind, nbv, k - 5) else ()) else ())
    val () = $A.drop<byte>(fz, nbv)
    val () = $A.free<byte>($A.thaw<byte>(fz))
  in run_entries(abv, am, kb, km, kind, es, n, i + 1) end

(* The fixtures of one kind: the .dats files of <dir>/<kind>, in the order of their names *)
fn run_kind {la:agz}{am:int}{lk:agz}{nk:pos}{km:nat | km <= nk}
  (abv: !$A.borrow(byte, la, 4096), am: int am, kb: !$A.borrow(byte, lk, nk), km: int km,
   kind: int): void = let
  var db : $B.builder_v = $B.create()
  val () = put_range_v(abv, !g_dir_a, !g_dir_z, 4096, db)
  val () = put_string_v(db, "/")
  val () = kind_name{0}(kind, db)
  val @(pa, pn) = exact_path(db)
  val @(fz, pbv) = $A.freeze<byte>(pa)
  val listed = $F.dir_read(pbv, pn)
  val () = $A.drop<byte>(fz, pbv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  case+ listed of
  | ~$R.err(e) => let
      val () = (!g_failed := !g_failed + 1)
      val () = print! ("FAIL cannot list the ")
      val () = (if kind = 0 then print! ("accept") else print! ("reject"))
    in println! (" fixtures: ", $F.io_error_text(e)) end
  | ~$R.ok(es) => let
      val n = $F.entries_count(es)
      val () = run_entries(abv, am, kb, km, kind, es, n, 0)
    in $F.entries_free(es) end
end

(* The runs *)
fn go {la:agz}{am:int}{lk:agz}{nk:pos}{km:nat | km <= nk}
  (abv: !$A.borrow(byte, la, 4096), am: int am, kb: !$A.borrow(byte, lk, nk), km: int km): void = let
  val () = run_kind(abv, am, kb, km, 0)
in run_kind(abv, am, kb, km, 1) end

fn usage (): void = let
  val () = (!g_failed := !g_failed + 1)
  val () = println! ("usage: solver --ats-home DIR --dir DIR --work DIR [--known FILE] [--record] [--only TEXT]... [--quiet]")
  val () = println! ("   --ats-home DIR  its bin/patsopt is run with PATSHOME=DIR")
  val () = println! ("   --dir DIR       holds accept/ and reject/ with the .dats fixtures, and .expect beside each reject one")
  val () = println! ("   --only TEXT     only the fixtures whose `accept/<name>` or `reject/<name>` holds TEXT (any of the texts given)")
  val () = println! ("   --work DIR      an existing directory where patsopt's output is kept, in the file solver-out")
  val () = println! ("   --quiet         prints the failures and the count only")
  val () = println! ("   --known FILE    fixture names (accept/x, reject/y) a build is known to get wrong: reported, not failed")
in println! ("   --record        writes the .expect of each reject fixture from what patsopt says now (to read, then commit)") end

fn run_with_args {l:agz}{am:nat | am <= 4096} (abv: !$A.borrow(byte, l, 4096), am: int am): void = let
  val () = parse_args(abv, am, 0, 4)
in
  if !g_bad_usage then usage()
  else if !g_home_a < 0 then usage()
  else if !g_dir_a < 0 then usage()
  else if !g_work_a < 0 then usage()
  else let
    val () =
      (if !g_known_a >= 0 then let
        var kp : $B.builder_v = $B.create()
        val () = put_range_v(abv, !g_known_a, !g_known_z, 4096, kp)
      in
        case+ whole_of_builder(kp) of
        | ~whole_err(e) => let
            val () = (!g_failed := !g_failed + 1)
          in println! ("FAIL cannot read the known file: ", $F.io_error_text(e)) end
        | ~whole_ok(kar, kpiece, ksize, klen) => let
            val @(fzk, kbv) = $A.freeze<byte>(kpiece)
            val () = go(abv, am, kbv, klen)
            val () = $A.drop<byte>(fzk, kbv)
          in whole_free(kar, $A.thaw<byte>(fzk)) end
      end
      else let
        val dummy = $A.alloc<byte>(1)
        val @(fzd, dbv) = $A.freeze<byte>(dummy)
        val () = go(abv, am, dbv, 0)
        val () = $A.drop<byte>(fzd, dbv)
      in $A.free<byte>($A.thaw<byte>(fzd)) end)
  in println! (!g_count, " fixtures, ", !g_failed, " failed") end
end

implement main0 () = let
  val buf = $A.alloc<byte>(4096)
  val got = $E.args_read(buf, 4096)
  val @(fz, bv) = $A.freeze<byte>(buf)
  val () = (case+ got of
    | ~$R.some(k) => run_with_args(bv, k)
    | ~$R.none() => usage())
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  if !g_failed > 0 then exit(1) else ()
end
