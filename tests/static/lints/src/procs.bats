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
#use sha256 as H

staload "lint_text.sats"

(* Texts, commands and files of the pre-push checks and their test (quire#1213; keyword: pre-push).
   A text is an owned array of m bytes and the n <= m of them that are the content (a builder's own array),
   so every read is inside what the array holds. A text is at most 524288 bytes (the builder's cap): a byte
   that does not fit is dropped, and the sizes below say where that is. A command is a text of arguments,
   each followed by a zero byte. *)

#pub vtypedef txt = [l:agz][m:pos | m <= 524288][n:nat | n <= m] @($A.arr(byte, l, m), int n)

(* ============================================================
   Putting bytes in a builder
   ============================================================ *)

(* A byte appended to a builder that has room for it; one that does not fit is dropped *)
#pub fn put_c (out: !$B.builder_v >> $B.builder_v, v: int): void

implement put_c (out, v) =
  if $B.length(out) < 524288 then $B.put_char(out, $AR.low_byte(v)) else ()

fun put_s_loop {sl:nat}{i:nat | i <= sl} .<sl - i>.
  (out: !$B.builder_v >> $B.builder_v, s: string sl, slen: int sl, i: int i): void =
  if i >= slen then ()
  else let
    val () = put_c(out, char2int0(string_get_at(s, i)))
  in put_s_loop(out, s, slen, i + 1) end

(* The length of a text *)
#pub fn s_len {sn:nat} (s: string sn): int sn

implement s_len (s) = g1u2i(string1_length(s))

#pub fn put_s {sn:nat} (out: !$B.builder_v >> $B.builder_v, s: string sn): void

implement put_s (out, s) = put_s_loop(out, s, g1u2i(string1_length(s)), 0)

fun put_r_loop {l:agz}{m:pos}{n:nat | n <= m}{u:nat | u <= n}{i:nat | i <= u} .<u - i>.
  (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, m), n: int n, i: int i, upto: int u): void =
  if i >= upto then ()
  else let
    val () = put_c(out, byte_in(a, n, i))
  in put_r_loop(out, a, n, i + 1, upto) end

(* The bytes a[from, upto) of a[0, n), cut to the text, appended: the bounds are in the type, so nothing is clamped *)
#pub fn put_r {l:agz}{m:pos}{n:nat | n <= m}{f:nat}{u:int | f <= u; u <= n}
  (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, m), n: int n, from: int f, upto: int u): void

implement put_r (out, a, n, from, upto) = put_r_loop(out, a, n, from, upto)

(* The end of a span a[s, e) cut to its first k bytes, for a text that shows a head of a word *)
#pub fn span_head {s:nat}{e:int | s <= e}{k:nat} (s: int s, e: int e, k: int k): [u:int | s <= u; u <= e] int u

implement span_head (s, e, k) = if e - s > k then s + k else e

#pub fn put_a {l:agz}{m:pos}{n:nat | n <= m}
  (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, m), n: int n): void

implement put_a (out, a, n) = put_r(out, a, n, 0, n)

(* v in decimal appended, when there is room for its 11 bytes *)
#pub fn put_i (out: !$B.builder_v >> $B.builder_v, v: int): void

implement put_i (out, v) =
  if $B.length(out) + 11 <= 524288 then $B.put_int(out, v) else ()

(* An argument of a command: the text and its zero byte *)
#pub fn arg_s {sn:nat} (out: !$B.builder_v >> $B.builder_v, s: string sn): void

implement arg_s (out, s) = let
  val () = put_s(out, s)
in put_c(out, 0) end

#pub fn arg_a {l:agz}{m:pos}{n:nat | n <= m}
  (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, m), n: int n): void

implement arg_a (out, a, n) = let
  val () = put_a(out, a, n)
in put_c(out, 0) end

(* The text of a builder, which is consumed *)
#pub fn txt_of (b: $B.builder_v): txt

implement txt_of (b) = let
  val @(a, n) = $B.into_arr(b)
in @(a, n) end

#pub fn txt_free (t: txt): void

implement txt_free (t) = let
  val @(a, _) = t
in $A.free<byte>(a) end

#pub fn txt_of_s {sn:nat} (s: string sn): txt

implement txt_of_s (s) = let
  var b : $B.builder_v = $B.create()
  val () = put_s(b, s)
in txt_of(b) end

(* The text a[0, n) and the text s, joined *)
#pub fn txt_cat_s {l:agz}{m:pos}{n:nat | n <= m}{sn:nat}
  (a: !$A.arr(byte, l, m), n: int n, s: string sn): txt

implement txt_cat_s (a, n, s) = let
  var b : $B.builder_v = $B.create()
  val () = put_a(b, a, n)
  val () = put_s(b, s)
in txt_of(b) end

(* A copy of a[from, upto) *)
#pub fn txt_sub {l:agz}{m:pos}{n:nat | n <= m}{f:nat}{u:int | f <= u; u <= n}
  (a: !$A.arr(byte, l, m), n: int n, from: int f, upto: int u): txt

implement txt_sub (a, n, from, upto) = let
  var b : $B.builder_v = $B.create()
  val () = put_r(b, a, n, from, upto)
in txt_of(b) end

(* Whether a[from, upto) is exactly the text s *)
#pub fn span_is {l:agz}{m:pos}{n:nat | n <= m}{sn:nat}{f:nat}
  (a: !$A.arr(byte, l, m), n: int n, from: int f, upto: int, s: string sn): bool

implement span_is (a, n, from, upto, s) = let
  val slen = g1u2i(string1_length(s))
in
  if upto - from <> slen then false
  else text_is_here(has_text_at(a, n, from, s))
end

(* Whether a[0, n) is exactly the text s *)
#pub fn txt_is {l:agz}{m:pos}{n:nat | n <= m}{sn:nat}
  (a: !$A.arr(byte, l, m), n: int n, s: string sn): bool

implement txt_is (a, n, s) = span_is(a, n, 0, n, s)

(* Whether the bytes a[0, n) and b[0, k) are the same *)
fun same_loop {l:agz}{m:pos}{n:nat | n <= m}{lb:agz}{mb:pos}{k:nat | k <= mb; k == n}{i:nat | i <= n} .<n - i>.
  (a: !$A.arr(byte, l, m), n: int n, b: !$A.arr(byte, lb, mb), k: int k, i: int i): bool =
  if i >= n then true
  else if byte_in(a, n, i) = byte_in(b, k, i) then same_loop(a, n, b, k, i + 1)
  else false

#pub fn txt_same {l:agz}{m:pos}{n:nat | n <= m}{lb:agz}{mb:pos}{k:nat | k <= mb}
  (a: !$A.arr(byte, l, m), n: int n, b: !$A.arr(byte, lb, mb), k: int k): bool

implement txt_same (a, n, b, k) = if n = k then same_loop(a, n, b, k, 0) else false

(* ============================================================
   Words: the fields str.split() gives, which is the whitespace of lint_text's is_space
   ============================================================ *)

(* The end of the word that starts at p: its first space, or n *)
fun word_end_loop {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p): [e:nat | p <= e; e <= n] int e =
  if p >= n then p
  else if is_space(byte_in(a, n, p)) then p
  else word_end_loop(a, n, p + 1)

#pub fn word_end {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}
  (a: !$A.arr(byte, l, m), n: int n, p: int p): [e:nat | p <= e; e <= n] int e

implement word_end (a, n, p) = word_end_loop(a, n, p)

(* How many words a[from, n) holds, counted up to 5 (more than a line of git's has) *)
fun count_words_loop {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p, seen: int): int = let
  val s = skip_space(a, n, p)
in
  if s >= n then seen
  else if seen >= 5 then seen
  else count_words_loop(a, n, word_end(a, n, s + 1), seen + 1)
end

#pub fn count_words {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}
  (a: !$A.arr(byte, l, m), n: int n, p: int p): int

implement count_words (a, n, p) = count_words_loop(a, n, p, 0)

(* The start of word number k (0 is the first) of a[p, n), or n when there are fewer *)
fun word_start_loop {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p, k: int): [s:nat | s <= n] int s = let
  val s = skip_space(a, n, p)
in
  if s >= n then n
  else if k <= 0 then s
  else word_start_loop(a, n, word_end(a, n, s + 1), k - 1)
end

#pub fn word_start {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}
  (a: !$A.arr(byte, l, m), n: int n, p: int p, k: int): [s:nat | s <= n] int s

implement word_start (a, n, p, k) = word_start_loop(a, n, p, k)

(* The text with its spaces taken off both ends *)
#pub fn txt_strip {l:agz}{m:pos}{n:nat | n <= m} (a: !$A.arr(byte, l, m), n: int n): txt

implement txt_strip (a, n) = let
  val s = skip_space(a, n, 0)
  val e = trim_end(a, n, n)
in
  if s >= e then txt_of_s("") else txt_sub(a, n, s, e)
end

(* ============================================================
   Paths: lint_text's array of 8192 bytes, zero after the path
   ============================================================ *)

(* The text as a path: the position after it, or 8192 when it does not fit *)
#pub fn path_of_txt {l:agz}{m:pos}{n:nat | n <= m}
  (a: !$A.arr(byte, l, m), n: int n): [lp:agz][p:nat | p <= 8192] @($A.arr(byte, lp, 8192), int p)

implement path_of_txt (a, n) = let
  val path = new_path()
  val at = path_add_bytes(path, path_fits(0), a, n)
in
  case+ at of
  | ~path_fits(p) => @(path, p)
  | ~path_does_not_fit() => @(path, 8192)
end

(* ============================================================
   Files
   ============================================================ *)

fun exact_loop {l:agz}{m:pos}{n:nat | n <= m}{ld:agz}{i:nat | i <= n} .<n - i>.
  (a: !$A.arr(byte, l, m), n: int n, d: !$A.arr(byte, ld, n), i: int i): void =
  if i >= n then ()
  else let
    val () = $A.set<byte>(d, i, $A.get<byte>(a, i))
  in exact_loop(a, n, d, i + 1) end

(* The bytes a[0, n) in an array of exactly n bytes, which the file package takes as a path *)
#pub fn exact_of {l:agz}{m:pos | m <= 524288}{n:pos | n <= m}
  (a: !$A.arr(byte, l, m), n: int n): [ld:agz] $A.arr(byte, ld, n)

implement exact_of (a, n) = let
  val d = $A.alloc<byte>(n)
  val () = exact_loop(a, n, d, 0)
in d end

(* The text of the file at a[0, n) whole, at most 65536 bytes: lint_text's read_small *)
#pub fn read_file {l:agz}{m:pos | m <= 524288}{n:nat | n <= m}
  (a: !$A.arr(byte, l, m), n: int n): small_text

implement read_file (a, n) = let
  val @(path, p) = path_of_txt(a, n)
in
  if p >= 8192 then let
    val () = $A.free<byte>(path)
  in small_unreadable($F.InvalidFilename()) end
  else read_small(path)
end

(* Whether a file or directory is at the path a[0, n) *)
#pub fn exists_at {l:agz}{m:pos | m <= 524288}{n:pos | n <= m}
  (a: !$A.arr(byte, l, m), n: int n): bool

implement exists_at (a, n) = let
  val ca = exact_of(a, n)
  val @(fz, bv) = $A.freeze<byte>(ca)
  val e = $F.file_exists(bv, n)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in e end

(* The current directory of this process made the directory at the path a[0, n); true when it is *)
#pub fn chdir_at {l:agz}{m:pos | m <= 524288}{n:pos | n <= m}
  (a: !$A.arr(byte, l, m), n: int n): bool

implement chdir_at (a, n) = let
  val ca = exact_of(a, n)
  val @(fz, bv) = $A.freeze<byte>(ca)
  val r = $F.file_chdir(bv, n)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  case+ r of
  | ~$R.ok(_) => true
  | ~$R.err(_) => false
end

(* The permission bits of the file at the path a[0, n), or -1 *)
#pub fn mode_at {l:agz}{m:pos | m <= 524288}{n:pos | n <= m}
  (a: !$A.arr(byte, l, m), n: int n): int

implement mode_at (a, n) = let
  val ca = exact_of(a, n)
  val @(fz, bv) = $A.freeze<byte>(ca)
  val r = $F.file_mode(bv, n)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  case+ r of
  | ~$R.ok(m) => m
  | ~$R.err(_) => ~1
end

(* The file at the path a[0, n) made, or emptied, and written with the bytes c[0, k); mode is its permission bits.
   True when it is written. *)
#pub fn write_file {l:agz}{m:pos | m <= 524288}{n:pos | n <= m}{lc:agz}{mc:pos | mc <= 524288}{k:nat | k <= mc}
  (a: !$A.arr(byte, l, m), n: int n, c: !$A.arr(byte, lc, mc), k: int k, mode: int): bool

implement write_file (a, n, c, k, mode) = let
  val ca = exact_of(a, n)
  val @(fz, bv) = $A.freeze<byte>(ca)
  val opened = $F.file_open(bv, n, $F.WriteOnly(), $F.CreateOrTruncate(), mode)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  case+ opened of
  | ~$R.err(_) => false
  | ~$R.ok(fd) => let
      val ok = (if k <= 0 then true
        else let
          val cc = exact_of(c, k)
          val @(fc, bc) = $A.freeze<byte>(cc)
          val w = (case+ $F.file_write(fd, bc, k) of | ~$R.ok(_) => true | ~$R.err(_) => false): bool
          val () = $A.drop<byte>(fc, bc)
          val () = $A.free<byte>($A.thaw<byte>(fc))
        in w end): bool
      val closed = $F.file_close(fd)
    in (case+ closed of | ~$R.ok(_) => ok | ~$R.err(_) => false) end
end

(* ============================================================
   The environment
   ============================================================ *)

(* The value of the variable `name`, as much of it as 1048576 bytes hold, or none when it is unset *)
#pub datavtype env_value =
  | {l:agz}{m:pos}{n:nat | n <= m} env_set of ($A.arr(byte, l, m), int n)
  | env_unset of ()

#pub fn env_free (v: env_value): void

implement env_free (v) =
  case+ v of
  | ~env_set(a, _) => $A.free<byte>(a)
  | ~env_unset() => ()

#pub fn env_of {sn:pos | sn < 1048576} (name: string sn): env_value

fun fill_name_loop {l:agz}{sn:pos}{i:nat | i <= sn} .<sn - i>.
  (a: !$A.arr(byte, l, sn), s: string sn, slen: int sn, i: int i): void =
  if i >= slen then ()
  else let
    val () = $A.set<byte>(a, i, $A.int2byte($AR.low_byte(char2int0(string_get_at(s, i)))))
  in fill_name_loop(a, s, slen, i + 1) end

implement env_of (name) = let
  val nn = g1u2i(string1_length(name))
  val na = $A.alloc<byte>(nn)
  val () = fill_name_loop(na, name, nn, 0)
in let
    val buf = $A.alloc<byte>(1048576)
    val @(fz, bv) = $A.freeze<byte>(na)
    val got = $E.get(bv, nn, buf, 1048576)
    val () = $A.drop<byte>(fz, bv)
    val () = $A.free<byte>($A.thaw<byte>(fz))
  in
    case+ got of
    | ~$R.none() => let
        val () = $A.free<byte>(buf)
      in env_unset() end
    | ~$R.some(k) => let
        var out : $B.builder_v = $B.create()
        val () = put_r(out, buf, 1048576, 0, k)
        val () = $A.free<byte>(buf)
        val @(oa, on) = $B.into_arr(out)
      in env_set(oa, on) end
  end
end

(* ============================================================
   Commands: a text of arguments, each followed by a zero byte, run as a child
   ============================================================ *)

fn arg_entry_of {l:agz}{m:pos}{n:nat | n <= m}{f:nat}{u:int | f <= u; u <= n}
  (a: !$A.arr(byte, l, m), n: int n, from: int f, upto: int u): $P.arg_entry = let
  var b : $B.builder_v = $B.create()
  val () = put_r(b, a, n, from, upto)
  val @(ea, en) = $B.into_arr(b)
in @(ea, en) end

fun args_of {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p): $L.listv($P.arg_entry) =
  if p >= n then $L.list_vt_nil()
  else let
    val e = arg_end(a, n, p)
    val entry = arg_entry_of(a, n, p, e)
  in
    if e >= n then $L.list_vt_cons(entry, $L.list_vt_nil())
    else $L.list_vt_cons(entry, args_of(a, n, e + 1))
  end

(* How a child ended as one number: its exit status, 256 and the signal for a signal, 1000 for a wait that failed *)
fn status_of (o: $P.child_outcome): int =
  case+ o of
  | ~$P.child_exited(n) => n
  | ~$P.child_signaled(s) => 256 + s
  | ~$P.child_wait_failed(_) => 1000
  | ~$P.child_wait_unexpected(_) => 1001

(* The bytes of a pipe to its end, the first 524288 of them kept (a child that writes more than that has the rest
   read and dropped, so it never blocks on a full pipe: a text of 524288 bytes is a cut one, which a caller says); the pipe is closed *)
fun slurp_loop {l:agz}{f:nat} .<f>.
  (fd: !$F.fd, chunk: !$A.arr(byte, l, 4096), out: !$B.builder_v >> $B.builder_v, fuel: int f): void =
  if fuel <= 0 then ()
  else
    case+ $F.file_read(fd, chunk, 4096) of
    | ~$R.err(_) => ()
    | ~$R.ok(k) =>
      if k <= 0 then ()
      else let
        val () = put_r(out, chunk, 4096, 0, k)
      in slurp_loop(fd, chunk, out, fuel - 1) end

fn slurp (fd: $F.fd): txt = let
  val chunk = $A.alloc<byte>(4096)
  var out : $B.builder_v = $B.create()
  val () = slurp_loop(fd, chunk, out, 1048576)
  val () = $A.free<byte>(chunk)
  val () = $R.discard<int><$F.io_error>($F.file_close(fd))
in txt_of(out) end

#pub datavtype ran =
  | ran_not_started of (int)
  | {l:agz}{m:pos}{n:nat | n <= m} ran_end of (int, $A.arr(byte, l, m), int n)

#pub fn ran_free (r: ran): void

implement ran_free (r) =
  case+ r of
  | ~ran_not_started(_) => ()
  | ~ran_end(_, a, _) => $A.free<byte>(a)

(* Runs `cmd` (a command name looked up on PATH) with the arguments of c[0, n), the first of which is argv[0]; the
   standard input is /dev/null, the standard output is read to its end (the first 524288 bytes are kept) and the
   standard error is the parent's. *)
#pub fn run_out {sn:nat | sn < 524288}{l:agz}{m:pos}{n:nat | n <= m}
  (cmd: string sn, c: !$A.arr(byte, l, m), n: int n): ran

implement run_out (cmd, c, n) = let
  val (nul | pa) = $P.path_of_string_proved(cmd)
  val @(fp, bp) = $A.barr_freeze(pa)
  val r = $P.spawn_inherit_env_proved(nul | bp, args_of(c, n, 0), $P.dev_null(), $P.pipe_new(), $P.inherit())
  val () = $A.cborrow_drop(fp, bp)
  val () = $A.barr_free($A.barr_thaw(fp))
in
  case+ r of
  | ~$R.err(e) => ran_not_started(e)
  | ~$R.ok(sp) => let
      val+ ~$P.spawn_pipes_mk(child, i, o, e) = sp
      val+ ~$P.pipe_none() = i
      val+ ~$P.pipe_none() = e
      val+ ~$P.pipe_fd(fo) = o
      val @(oa, on) = slurp(fo)
      val status = status_of($P.child_wait_outcome(child))
    in ran_end(status, oa, on) end
end

(* As run_out, with the standard error /dev/null too: for a command whose failure is an answer (git show of a path the repository lacks) *)
#pub fn run_out_silent {sn:nat | sn < 524288}{l:agz}{m:pos}{n:nat | n <= m}
  (cmd: string sn, c: !$A.arr(byte, l, m), n: int n): ran

implement run_out_silent (cmd, c, n) = let
  val (nul | pa) = $P.path_of_string_proved(cmd)
  val @(fp, bp) = $A.barr_freeze(pa)
  val r = $P.spawn_inherit_env_proved(nul | bp, args_of(c, n, 0), $P.dev_null(), $P.pipe_new(), $P.dev_null())
  val () = $A.cborrow_drop(fp, bp)
  val () = $A.barr_free($A.barr_thaw(fp))
in
  case+ r of
  | ~$R.err(e) => ran_not_started(e)
  | ~$R.ok(sp) => let
      val+ ~$P.spawn_pipes_mk(child, i, o, e) = sp
      val+ ~$P.pipe_none() = i
      val+ ~$P.pipe_none() = e
      val+ ~$P.pipe_fd(fo) = o
      val @(oa, on) = slurp(fo)
      val status = status_of($P.child_wait_outcome(child))
    in ran_end(status, oa, on) end
end

(* As run_out, with the standard error read (the first 524288 bytes) and the standard output /dev/null *)
#pub fn run_err {sn:nat | sn < 524288}{l:agz}{m:pos}{n:nat | n <= m}
  (cmd: string sn, c: !$A.arr(byte, l, m), n: int n): ran

implement run_err (cmd, c, n) = let
  val (nul | pa) = $P.path_of_string_proved(cmd)
  val @(fp, bp) = $A.barr_freeze(pa)
  val r = $P.spawn_inherit_env_proved(nul | bp, args_of(c, n, 0), $P.dev_null(), $P.dev_null(), $P.pipe_new())
  val () = $A.cborrow_drop(fp, bp)
  val () = $A.barr_free($A.barr_thaw(fp))
in
  case+ r of
  | ~$R.err(e) => ran_not_started(e)
  | ~$R.ok(sp) => let
      val+ ~$P.spawn_pipes_mk(child, i, o, e) = sp
      val+ ~$P.pipe_none() = i
      val+ ~$P.pipe_none() = o
      val+ ~$P.pipe_fd(fe) = e
      val @(ea, en) = slurp(fe)
      val status = status_of($P.child_wait_outcome(child))
    in ran_end(status, ea, en) end
end

(* As run_out, with the standard error read too, after the standard output's end (a child that writes more than a pipe
   holds to its standard error before it closes its output waits on it: for a command whose error is short) *)
#pub datavtype ran_both =
  | ran_both_not_started of (int)
  | {l:agz}{m:pos}{n:nat | n <= m}{le:agz}{me:pos}{ne:nat | ne <= me}
    ran_both_end of (int, $A.arr(byte, l, m), int n, $A.arr(byte, le, me), int ne)

#pub fn run_both {sn:nat | sn < 524288}{l:agz}{m:pos}{n:nat | n <= m}
  (cmd: string sn, c: !$A.arr(byte, l, m), n: int n): ran_both

implement run_both (cmd, c, n) = let
  val (nul | pa) = $P.path_of_string_proved(cmd)
  val @(fp, bp) = $A.barr_freeze(pa)
  val r = $P.spawn_inherit_env_proved(nul | bp, args_of(c, n, 0), $P.dev_null(), $P.pipe_new(), $P.pipe_new())
  val () = $A.cborrow_drop(fp, bp)
  val () = $A.barr_free($A.barr_thaw(fp))
in
  case+ r of
  | ~$R.err(e) => ran_both_not_started(e)
  | ~$R.ok(sp) => let
      val+ ~$P.spawn_pipes_mk(child, i, o, e) = sp
      val+ ~$P.pipe_none() = i
      val+ ~$P.pipe_fd(fo) = o
      val+ ~$P.pipe_fd(fe) = e
      val @(oa, on) = slurp(fo)
      val @(ea, en) = slurp(fe)
      val status = status_of($P.child_wait_outcome(child))
    in ran_both_end(status, oa, on, ea, en) end
end

(* As run_out, with nothing read: the standard output is /dev/null and the standard error the parent's *)
#pub fn run_quiet {sn:nat | sn < 524288}{l:agz}{m:pos}{n:nat | n <= m}
  (cmd: string sn, c: !$A.arr(byte, l, m), n: int n): ran

implement run_quiet (cmd, c, n) = let
  val (nul | pa) = $P.path_of_string_proved(cmd)
  val @(fp, bp) = $A.barr_freeze(pa)
  val r = $P.spawn_inherit_env_proved(nul | bp, args_of(c, n, 0), $P.dev_null(), $P.dev_null(), $P.inherit())
  val () = $A.cborrow_drop(fp, bp)
  val () = $A.barr_free($A.barr_thaw(fp))
in
  case+ r of
  | ~$R.err(e) => ran_not_started(e)
  | ~$R.ok(sp) => let
      val+ ~$P.spawn_pipes_mk(child, i, o, e) = sp
      val+ ~$P.pipe_none() = i
      val+ ~$P.pipe_none() = o
      val+ ~$P.pipe_none() = e
      val status = status_of($P.child_wait_outcome(child))
      val oa = $A.alloc<byte>(1)
    in ran_end(status, oa, 0) end
end

(* As run_out, with every stream the parent's: the child's status, or -1 when it could not be started *)
#pub fn run_inherit {sn:nat | sn < 524288}{l:agz}{m:pos}{n:nat | n <= m}
  (cmd: string sn, c: !$A.arr(byte, l, m), n: int n): int

implement run_inherit (cmd, c, n) = let
  val (nul | pa) = $P.path_of_string_proved(cmd)
  val @(fp, bp) = $A.barr_freeze(pa)
  val r = $P.spawn_inherit_env_proved(nul | bp, args_of(c, n, 0), $P.inherit(), $P.inherit(), $P.inherit())
  val () = $A.cborrow_drop(fp, bp)
  val () = $A.barr_free($A.barr_thaw(fp))
in
  case+ r of
  | ~$R.err(_) => ~1
  | ~$R.ok(sp) => let
      val+ ~$P.spawn_pipes_mk(child, i, o, e) = sp
      val+ ~$P.pipe_none() = i
      val+ ~$P.pipe_none() = o
      val+ ~$P.pipe_none() = e
    in status_of($P.child_wait_outcome(child)) end
end

(* ============================================================
   The sha256 of a file, as 64 lowercase hex digits
   ============================================================ *)

fun hash_loop {l:agz}{f:nat} .<f>.
  (fd: !$F.fd, chunk: !$A.arr(byte, l, 65536), c: !$H.ctx, fuel: int f): bool =
  if fuel <= 0 then false
  else
    case+ $F.file_read(fd, chunk, 65536) of
    | ~$R.err(_) => false
    | ~$R.ok(k) =>
      if k <= 0 then true
      else let
        val () = $H.update(c, chunk, k)
      in hash_loop(fd, chunk, c, fuel - 1) end

(* The digest of the file at the path a[0, n), or none when it cannot be read *)
#pub datavtype digest =
  | {l:agz} digest_of of ($A.arr(byte, l, 64))
  | digest_none of ()

#pub fn digest_free (d: digest): void

implement digest_free (d) =
  case+ d of
  | ~digest_of(a) => $A.free<byte>(a)
  | ~digest_none() => ()

#pub fn digest_file {l:agz}{m:pos | m <= 524288}{n:nat | n <= m}
  (a: !$A.arr(byte, l, m), n: int n): digest

implement digest_file (a, n) =
  if n <= 0 then digest_none()
  else let
    val ca = exact_of(a, n)
    val @(fz, bv) = $A.freeze<byte>(ca)
    val opened = $F.file_open(bv, n, $F.ReadOnly(), $F.OpenExisting(), 0)
    val () = $A.drop<byte>(fz, bv)
    val () = $A.free<byte>($A.thaw<byte>(fz))
  in
    case+ opened of
    | ~$R.err(_) => digest_none()
    | ~$R.ok(fd) => let
        val chunk = $A.alloc<byte>(65536)
        val c = $H.init()
        val ok = hash_loop(fd, chunk, c, 1048576)
        val () = $A.free<byte>(chunk)
        val () = $R.discard<int><$F.io_error>($F.file_close(fd))
        val out = $A.alloc<byte>(64)
      in
        if ok then let
            val () = $H.finish(c, out)
          in digest_of(out) end
        else let
            val () = $H.finish(c, out)
            val () = $A.free<byte>(out)
          in digest_none() end
      end
  end

(* Whether the command exited 0, everything it wrote dropped *)
fn run_silent {sn:nat | sn < 524288}{l:agz}{m:pos}{n:nat | n <= m}
  (cmd: string sn, c: !$A.arr(byte, l, m), n: int n): bool = let
  val r = run_err(cmd, c, n)
in
  case+ r of
  | ~ran_not_started(_) => false
  | ~ran_end(status, oa, _) => let
      val () = $A.free<byte>(oa)
    in status = 0 end
end

(* The standard input read to its end, the first 524288 bytes kept (a text of 524288 bytes is a cut one) *)
#pub fn slurp_stdin (): txt

implement slurp_stdin () = slurp($F.fd_mk(0))

(* The commands over a builder of arguments (consumed) *)
#pub fn out_of {sn:nat | sn < 524288} (cmd: string sn, c: $B.builder_v): ran

implement out_of (cmd, c) = let
  val @(a, n) = txt_of(c)
  val r = run_out(cmd, a, n)
  val () = $A.free<byte>(a)
in r end

#pub fn silent_out_of {sn:nat | sn < 524288} (cmd: string sn, c: $B.builder_v): ran

implement silent_out_of (cmd, c) = let
  val @(a, n) = txt_of(c)
  val r = run_out_silent(cmd, a, n)
  val () = $A.free<byte>(a)
in r end

#pub fn err_of {sn:nat | sn < 524288} (cmd: string sn, c: $B.builder_v): ran

implement err_of (cmd, c) = let
  val @(a, n) = txt_of(c)
  val r = run_err(cmd, a, n)
  val () = $A.free<byte>(a)
in r end

(* Whether the command ran and exited 0, its standard output dropped and its standard error the parent's *)
#pub fn quiet_ok {sn:nat | sn < 524288} (cmd: string sn, c: $B.builder_v): bool

implement quiet_ok (cmd, c) = let
  val @(a, n) = txt_of(c)
  val r = run_quiet(cmd, a, n)
  val () = $A.free<byte>(a)
in
  case+ r of
  | ~ran_not_started(_) => false
  | ~ran_end(status, oa, _) => let
      val () = $A.free<byte>(oa)
    in status = 0 end
end

(* Whether the command ran and exited 0, everything it wrote dropped *)
#pub fn silent_ok {sn:nat | sn < 524288} (cmd: string sn, c: $B.builder_v): bool

implement silent_ok (cmd, c) =
  case+ err_of(cmd, c) of
  | ~ran_not_started(_) => false
  | ~ran_end(status, oa, _) => let
      val () = $A.free<byte>(oa)
    in status = 0 end

(* The text a[0, n) printed to standard error *)
fun prerr_loop {l:agz}{m:pos}{n:nat | n <= m}{i:nat | i <= n} .<n - i>.
  (a: !$A.arr(byte, l, m), n: int n, i: int i): void =
  if i >= n then ()
  else let
    val () = prerr_char(int2char0(byte_in(a, n, i)))
  in prerr_loop(a, n, i + 1) end

#pub fn prerr_txt {l:agz}{m:pos}{n:nat | n <= m} (a: !$A.arr(byte, l, m), n: int n): void

implement prerr_txt (a, n) = prerr_loop(a, n, 0)

(* ============================================================
   Commands written as one text of words: the arguments are the words of the builder, split at spaces (for a command whose
   arguments hold no space: paths of a scratch directory, options, names)
   ============================================================ *)

fun spaced_loop {l:agz}{m:pos}{n:nat | n <= m}{i:nat | i <= n} .<n - i>.
  (a: !$A.arr(byte, l, m), n: int n, i: int i): void =
  if i >= n then ()
  else let
    val () = (if byte_in(a, n, i) = 32 then $A.set<byte>(a, i, $A.int2byte(0)) else ())
  in spaced_loop(a, n, i + 1) end

#pub fn spaced (b: $B.builder_v): txt

implement spaced (b) = let
  val () = put_c(b, 0)
  val @(a, n) = $B.into_arr(b)
  val () = spaced_loop(a, n, 0)
in @(a, n) end

(* Whether the command exited 0, its output dropped *)
#pub fn sp_ok {sn:nat | sn < 524288} (cmd: string sn, b: $B.builder_v): bool

implement sp_ok (cmd, b) = let
  val @(a, n) = spaced(b)
  val r = run_silent(cmd, a, n)
  val () = $A.free<byte>(a)
in r end

(* The command's standard error (the first 524288 bytes) and status *)
#pub fn sp_err {sn:nat | sn < 524288} (cmd: string sn, b: $B.builder_v): ran

implement sp_err (cmd, b) = let
  val @(a, n) = spaced(b)
  val r = run_err(cmd, a, n)
  val () = $A.free<byte>(a)
in r end

(* The command's standard output (the first 524288 bytes) and status; its standard error is dropped *)
#pub fn sp_out {sn:nat | sn < 524288} (cmd: string sn, b: $B.builder_v): ran

implement sp_out (cmd, b) = let
  val @(a, n) = spaced(b)
  val r = run_out_silent(cmd, a, n)
  val () = $A.free<byte>(a)
in r end
