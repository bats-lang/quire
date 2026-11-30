#target native

#include "share/atspre_staload.hats"

#use array as A

staload "source_text.sats"
staload "store.sats"
staload "analyse.sats"
staload "verdicts.sats"
staload "scan.sats"

(* The audit of one source and the report (quire#1208, keyword: proofs audit; `statements`, `audit` and `main` of
   the python audit this replaced (quire#1208)). A source is a stripped text; its statements are the lines of its proof constructs and the
   static quantifiers of its other lines. The rows are written severity by severity (HIGH, then MEDIUM, then LOW), each in
   the order of the sources by label and then of the lines, which is the python's `results.sort` on (rank, label, line)
   made without a sort. A source's label, scope and file are the ranges of the pool that the sources table holds. *)

val g_label_at = ref<Int>(0)
val g_label_len = ref<Int>(0)
val g_scope_at = ref<Int>(0)
val g_scope_len = ref<Int>(0)
val g_file_at = ref<Int>(0)
val g_file_len = ref<Int>(0)
val g_pass = ref<Int>(3)

val g_high = ref<Int>(0)
val g_medium = ref<Int>(0)
val g_low = ref<Int>(0)
val g_unjudged = ref<Int>(0)
val g_missing = ref<Int>(0)
val g_scopes = ref<Int>(0)
val g_trouble = ref<Int>(0)
val g_key_at = ref<Int>(0)
val g_key_len = ref<Int>(0)
val g_first = ref<bool>(true)

#pub fn audit_reset (): void

implement audit_reset () = let
  val () = !g_pass := 3
  val () = !g_high := 0
  val () = !g_medium := 0
  val () = !g_low := 0
  val () = !g_unjudged := 0
  val () = !g_missing := 0
  val () = !g_scopes := 0
  val () = !g_trouble := 0
in () end

#pub fn set_pass (pass: Int): void

implement set_pass (pass) = !g_pass := pass

#pub fn high_rows (): Int

implement high_rows () = !g_high

#pub fn medium_rows (): Int

implement medium_rows () = !g_medium

#pub fn low_rows (): Int

implement low_rows () = !g_low

#pub fn unjudged_rows (): Int

implement unjudged_rows () = !g_unjudged

#pub fn missing_count (): Int

implement missing_count () = !g_missing

#pub fn scope_count (): Int

implement scope_count () = !g_scopes

#pub fn trouble_count (): Int

implement trouble_count () = !g_trouble

#pub fn note_trouble (): void

implement note_trouble () = !g_trouble := !g_trouble + 1

(* Indexes the tables hold, made total *)
fn ix64 (x: Int): [e:nat | e < 64] int e = if x < 0 then 0 else if x > 63 then 63 else x

fn ix128 (x: Int): [e:nat | e < 128] int e = if x < 0 then 0 else if x > 127 then 127 else x

fn ix256 (x: Int): [e:nat | e < 256] int e = if x < 0 then 0 else if x > 255 then 255 else x

fn ix512 (x: Int): [e:nat | e < 512] int e = if x < 0 then 0 else if x > 511 then 511 else x

fn ix10 (x: Int): [e:nat | e < 10] int e = if x < 0 then 0 else if x > 9 then 9 else x

fn f_get {lf:agz}{i:nat | i < 512}{f:nat | f < 6} (fnd: !$A.arr(Int, lf, 3072), i: int i, f: int f): Int =
  $A.get<Int>(fnd, 6 * i + f)

fn ix12 (x: Int): [e:nat | e < 12] int e = if x < 0 then 0 else if x > 11 then 11 else x

fn ix8 (x: Int): [e:nat | e < 8] int e = if x < 0 then 0 else if x > 7 then 7 else x

(* ------------------------------------------------------------
   The names of the kinds, kept in the pool once
   ------------------------------------------------------------ *)

fn put_kind {l,lt:agz}{sl:nat} (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), i: Int, name: string sl): void = let
  val at = pool_text(pool, name)
  val () = k_set(tab, ix10(i), at)
in kl_set(tab, ix10(i), g1u2i(string1_length(name))) end

#pub fn init_kinds {l,lt:agz} (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384)): void

implement init_kinds (pool, tab) = let
  val () = put_kind(pool, tab, 1, "nested")
  val () = put_kind(pool, tab, 2, "var-divisor")
  val () = put_kind(pool, tab, 3, "wide-divisor")
  val () = put_kind(pool, tab, 4, "divides")
  val () = put_kind(pool, tab, 5, "const-coeff")
  val () = put_kind(pool, tab, 6, "nonlinear")
  val () = put_kind(pool, tab, 7, "wide-literal")
  val () = put_kind(pool, tab, 8, "wide-coeff")
in put_kind(pool, tab, 9, "edge-2^28") end

(* ------------------------------------------------------------
   The context of the source being audited
   ------------------------------------------------------------ *)

#pub fn set_context {lt:agz} (tab: !$A.arr(Int, lt, 16384), idx: Int): void

implement set_context (tab, idx) = let
  val i = ix512(idx)
  val () = !g_label_at := s_get(tab, i, 0)
  val () = !g_label_len := s_get(tab, i, 1)
  val () = !g_scope_at := s_get(tab, i, 4)
  val () = !g_scope_len := s_get(tab, i, 5)
  val () = !g_file_at := s_get(tab, i, 6)
in !g_file_len := s_get(tab, i, 7) end

(* ------------------------------------------------------------
   The report's text
   ------------------------------------------------------------ *)

fn print_key {l:agz} (pool: !$A.arr(byte, l, 1048576), ps: Int, pl: Int, ks: Int, kl: Int): void = let
  val () = print_span(pool, 1048576, !g_scope_at, !g_scope_at + !g_scope_len)
  val () = print! (" | ")
  val () = print_span(pool, 1048576, !g_file_at, !g_file_at + !g_file_len)
  val () = print! (" | ")
  val () = print_span(pool, 1048576, ps, ps + pl)
  val () = print! (" | ")
in print_span(pool, 1048576, ks, ks + kl) end

fun pad_loop {k:nat} .<k>. (k: int k): void =
  if k <= 0 then () else (print! (" "); pad_loop(k - 1))

fn pad_to (len: Int, width: Int): void = if width > len then pad_loop(clamp_to(64, width - len)) else ()

(* The evidence of a verdict: its items, stripped and joined with `, ` *)
fun evidence_loop {l:agz}{p:nat | p <= 1048576} .<1048576 - p>.
  (pool: !$A.arr(byte, l, 1048576), p: int p, e: Int): void =
  if p >= 1048576 then ()
  else if p > e then ()
  else let
    val c = find_byte(pool, 1048576, p, e, 44)
    val stop = (if c < 0 then e else c): Int
    val s = first_non_space(pool, 1048576, p, stop)
    val t = last_non_space(pool, 1048576, p, stop)
    val () = (if t > s then ((if !g_first then () else print! (", ")); print_span(pool, 1048576, s, t); !g_first := false) else ())
  in
    if c < 0 then ()
    else if c + 1 > 1048576 then ()
    else evidence_loop(pool, c + 1, e)
  end

fn print_evidence {l:agz} (pool: !$A.arr(byte, l, 1048576), at: Int, len: Int): void = let
  val () = !g_first := true
in evidence_loop(pool, clamp_to(1048576, at), at + len) end

(* ------------------------------------------------------------
   The key of a HIGH row: its verdict, or a row without one
   ------------------------------------------------------------ *)

fun missing_loop {l,lt:agz}{i:nat | i <= 128} .<128 - i>.
  (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), i: int i, ps: Int, pl: Int, ks: Int, kl: Int): bool =
  if i >= 128 then false
  else if i >= !g_missing then false
  else if same_range(pool, 1048576, m_get(tab, ix128(i), 0), m_get(tab, ix128(i), 1), !g_scope_at, !g_scope_len)
       && same_range(pool, 1048576, m_get(tab, ix128(i), 2), m_get(tab, ix128(i), 3), !g_file_at, !g_file_len)
       && same_range(pool, 1048576, m_get(tab, ix128(i), 4), m_get(tab, ix128(i), 5), ps, pl)
       && same_range(pool, 1048576, m_get(tab, ix128(i), 6), m_get(tab, ix128(i), 7), ks, kl) then true
  else missing_loop(pool, tab, i + 1, ps, pl, ks, kl)

fn keep_missing {l,lt:agz} (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), ps: Int, pl: Int, ks: Int, kl: Int, top: Int): void =
  if missing_loop(pool, tab, 0, ps, pl, ks, kl) then pool_rewind(top)
  else let
    val e = !g_missing
  in
    if e >= 128 then let
      val () = pool_rewind(top)
    in !g_trouble := !g_trouble + 1 end
    else let
      val i = ix128(e)
      val () = m_set(tab, i, 0, !g_scope_at)
      val () = m_set(tab, i, 1, !g_scope_len)
      val () = m_set(tab, i, 2, !g_file_at)
      val () = m_set(tab, i, 3, !g_file_len)
      val () = m_set(tab, i, 4, ps)
      val () = m_set(tab, i, 5, pl)
      val () = m_set(tab, i, 6, ks)
      val () = m_set(tab, i, 7, kl)
    in !g_missing := e + 1 end
  end

(* The verdict of the row's key, or -1; a key not held is kept for the report *)
fn judge_key {l,lt:agz}{lc:agz}{k:nat | k <= 1048576}
  (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), clean: !$A.arr(byte, lc, 1048576), k: int k, kind: Int, es: Int, ee: Int): Int = let
  val top = pool_top()
  val pl = (if es < 0 then 1 else if ee > es then ee - es else 0): Int
  val ps = (if es < 0 then pool_text(pool, "-") else pool_bytes(pool, clean, k, es, pl)): Int
  val ks = k_get(tab, ix10(kind))
  val kl = kl_get(tab, ix10(kind))
in
  if ps < 0 then let
    val () = !g_trouble := !g_trouble + 1
    val () = !g_key_at := 0
    val () = !g_key_len := 0
  in ~1 end
  else let
    val () = !g_key_at := ps
    val () = !g_key_len := pl
    val v = find_verdict(pool, tab, !g_scope_at, !g_scope_len, !g_file_at, !g_file_len, ps, pl, ks, kl)
  in
    if v >= 0 then let
      val () = v_set(tab, ix256(v), 10, 1)
      val () = pool_rewind(top)
    in v end
    else let
      val () = keep_missing(pool, tab, ps, pl, ks, kl, top)
      val () = !g_unjudged := !g_unjudged + 1
    in ~1 end
  end
end

fun scope_loop {l,lt:agz}{i:nat | i <= 64} .<64 - i>.
  (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), i: int i): bool =
  if i >= 64 then false
  else if i >= !g_scopes then false
  else if same_range(pool, 1048576, c_get(tab, ix64(i), 0), c_get(tab, ix64(i), 1), !g_scope_at, !g_scope_len) then true
  else scope_loop(pool, tab, i + 1)

fn note_scope {l,lt:agz} (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384)): void =
  if scope_loop(pool, tab, 0) then ()
  else let
    val e = !g_scopes
  in
    if e >= 64 then !g_trouble := !g_trouble + 1
    else let
      val () = c_set(tab, ix64(e), 0, !g_scope_at)
      val () = c_set(tab, ix64(e), 1, !g_scope_len)
    in !g_scopes := e + 1 end
  end

(* ------------------------------------------------------------
   A row
   ------------------------------------------------------------ *)

fn print_detail {lc:agz}{k:nat | k <= 1048576} (clean: !$A.arr(byte, lc, 1048576), k: int k, kind: Int, xs: Int, xe: Int, ys: Int, ye: Int): void =
  if kind = 1 then (print! (xs); print! (" divisions in one line"))
  else if kind >= 2 && kind <= 4 then (print_span(clean, k, xs, xe); print! (" "); print_span(clean, k, ys, ye))
  else if kind = 5 || kind = 6 then (print_span(clean, k, xs, xe); print! (" * "); print_span(clean, k, ys, ye))
  else print_span(clean, k, xs, xe)

fn print_severity (sev: Int): void =
  if sev = 3 then print! ("HIGH  ") else if sev = 2 then print! ("MEDIUM") else print! ("LOW   ")

fn print_row {l,lt:agz}{lc:agz}{lf:agz}{k:nat | k <= 1048576}{i:nat | i < 512}
  (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), clean: !$A.arr(byte, lc, 1048576), k: int k, fnd: !$A.arr(Int, lf, 3072),
   i: int i, number: Int, es: Int, ee: Int, ls: Int, le: Int): void = let
  val sev = f_get(fnd, i, 0)
  val kind = f_get(fnd, i, 1)
  val xs = f_get(fnd, i, 2)
  val xe = f_get(fnd, i, 3)
  val ys = f_get(fnd, i, 4)
  val ye = f_get(fnd, i, 5)
  val () = note_scope(pool, tab)
  val ks = k_get(tab, ix10(kind))
  val kl = kl_get(tab, ix10(kind))
  val () = print_severity(sev)
  val () = print! (" ")
  val () = print_span(pool, 1048576, ks, ks + kl)
  val () = pad_to(kl, 13)
  val () = print! (" ")
  val () = print_span(pool, 1048576, !g_label_at, !g_label_at + !g_label_len)
  val () = print! (":")
  val () = print! (number)
  val () = print! (" ")
  val () = (if es < 0 then print! ("-") else print_span(clean, k, es, ee))
  val () = print! (": ")
  val () = print_detail(clean, k, kind, xs, xe, ys, ye)
  val () = print! ("   | ")
  val () = print_chars(clean, k, ls, le, 100)
in
  (if sev = 3 then let
    val () = !g_high := !g_high + 1
    val v = judge_key(pool, tab, clean, k, kind, es, ee)
  in
    if v >= 0 then let
      val iv = ix256(v)
      val () = print! ("   => verdict: ")
    in print_evidence(pool, v_get(tab, iv, 8), v_get(tab, iv, 9)) end
    else let
      val () = print! ("   => NO VERDICT for ")
    in print_key(pool, !g_key_at, !g_key_len, ks, kl) end
  end
  else let
    val () = (if sev = 2 then !g_medium := !g_medium + 1 else !g_low := !g_low + 1)
  in () end);
  println! ()
end

(* The findings of a statement that are of the pass's severity, as rows, in order *)
fun rows_loop {l,lt:agz}{lc:agz}{lf:agz}{k:nat | k <= 1048576}{c:nat | c <= 512}{i:nat | i <= c} .<c - i>.
  (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), clean: !$A.arr(byte, lc, 1048576), k: int k, fnd: !$A.arr(Int, lf, 3072),
   count: int c, i: int i, number: Int, es: Int, ee: Int, ls: Int, le: Int): void =
  if i >= count then ()
  else let
    val () = (if f_get(fnd, i, 0) = !g_pass then print_row(pool, tab, clean, k, fnd, i, number, es, ee, ls, le) else ())
  in rows_loop(pool, tab, clean, k, fnd, count, i + 1, number, es, ee, ls, le) end

fn statement {l,lt:agz}{lc:agz}{lf:agz}{k:nat | k <= 1048576}
  (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), clean: !$A.arr(byte, lc, 1048576), k: int k, fnd: !$A.arr(Int, lf, 3072),
   s: Int, e: Int, number: Int, es: Int, ee: Int, ls: Int, le: Int): void = let
  val count = analyse(clean, k, clamp_to(k, s), e, fnd, 0)
in
  if overflowed() then let
    val () = clear_overflow()
    val () = !g_trouble := !g_trouble + 1
    val () = print! ("# too many findings in one statement: ")
    val () = print_span(pool, 1048576, !g_label_at, !g_label_at + !g_label_len)
    val () = print! (":")
  in println! (number) end
  else rows_loop(pool, tab, clean, k, fnd, count, 0, number, es, ee, ls, le)
end

(* The quantifiers of a line that is not in a proof construct *)
fun quantifiers_loop {l,lt:agz}{lc:agz}{lf:agz}{k:nat | k <= 1048576}{p:nat | p <= 1048576} .<1048576 - p>.
  (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), clean: !$A.arr(byte, lc, 1048576), k: int k, fnd: !$A.arr(Int, lf, 3072),
   p: int p, le: Int, number: Int, es: Int, ee: Int): void =
  if p >= 1048576 then ()
  else let
    val qs = quantifier_from(clean, k, p, le)
  in
    if qs < 0 then ()
    else let
      val qe = quantifier_stop(clean, k, qs, le)
      val () = statement(pool, tab, clean, k, fnd, qs, qe, number, es, ee, qs, qe)
    in
      if qe <= p then ()
      else if qe > 1048576 then ()
      else quantifiers_loop(pool, tab, clean, k, fnd, qe, le, number, es, ee)
    end
  end

(* The lines of a source, with the state of the proof constructs and of the declaration the line is in *)
fun lines_loop {l,lt:agz}{lc:agz}{lf:agz}{k:nat | k <= 1048576}{ls:nat | ls <= k} .<k - ls>.
  (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), clean: !$A.arr(byte, lc, 1048576), k: int k, fnd: !$A.arr(Int, lf, 3072),
   ls: int ls, number: Int, start: Int, es: Int, ee: Int): void =
  if ls >= k then ()
  else let
    val le = line_end(clean, k, ls)
    val fs = first_non_space(clean, k, ls, le)
    val blank = (fs >= le): bool
    val indent = indent_of(clean, k, ls, le)
    val keep = (if blank then false else if start < 0 then false else if indent > start then true else if start = 0 then continues(clean, k, ls, le) else false): bool
    val st = (if blank then start else if keep then start else if begins_proof(clean, k, ls, le) then indent else ~1): Int
    val marked = (if blank then start >= 0 else st >= 0): bool
    val tn = top_name(clean, k, ls, le)
    val es2 = (if tn >= 0 then tn else es): Int
    val ee2 = (if tn >= 0 then name_stop(clean, k, tn, le) else ee): Int
    val () = (if marked then (if blank then () else statement(pool, tab, clean, k, fnd, ls, le, number, es2, ee2, fs, last_non_space(clean, k, ls, le)))
             else quantifiers_loop(pool, tab, clean, k, fnd, clamp_to(1048576, ls), le, number, es2, ee2))
  in
    if le >= k then ()
    else lines_loop(pool, tab, clean, k, fnd, le + 1, number + 1, st, es2, ee2)
  end

(* The rows of the pass's severity of the text a[0, n), stripped into clean *)
#pub fn audit_text {l,lt:agz}{lt2,lc,lf:agz}{n:nat | n <= 1048576}
  (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), text: !$A.arr(byte, lt2, 1048576), n: int n,
   clean: !$A.arr(byte, lc, 1048576), fnd: !$A.arr(Int, lf, 3072)): void

implement audit_text (pool, tab, text, n, clean, fnd) = let
  val k = strip_text(text, n, clean)
in lines_loop(pool, tab, clean, k, fnd, 0, 1, ~1, ~1, ~1) end

(* ------------------------------------------------------------
   The report after the rows
   ------------------------------------------------------------ *)

fn key_field {lt:agz} (tab: !$A.arr(Int, lt, 16384), isv: bool, e: Int, f: Int): Int =
  if isv then v_get(tab, ix256(e), ix12(f)) else m_get(tab, ix128(e), ix8(f))

(* The order of the keys of two entries, field by field *)
fn compare_keys {l,lt:agz} (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), isv: bool, i: Int, j: Int): Int = let
  val c0 = order_range(pool, 1048576, key_field(tab, isv, i, 0), key_field(tab, isv, i, 1), key_field(tab, isv, j, 0), key_field(tab, isv, j, 1))
in
  if c0 != 0 then c0
  else let
    val c1 = order_range(pool, 1048576, key_field(tab, isv, i, 2), key_field(tab, isv, i, 3), key_field(tab, isv, j, 2), key_field(tab, isv, j, 3))
  in
    if c1 != 0 then c1
    else let
      val c2 = order_range(pool, 1048576, key_field(tab, isv, i, 4), key_field(tab, isv, i, 5), key_field(tab, isv, j, 4), key_field(tab, isv, j, 5))
    in
      if c2 != 0 then c2
      else order_range(pool, 1048576, key_field(tab, isv, i, 6), key_field(tab, isv, i, 7), key_field(tab, isv, j, 6), key_field(tab, isv, j, 7))
    end
  end
end

(* Insertion sort of the entries 0 to count - 1 into the order table *)
fun shift_loop {l,lt:agz}{j:int | j >= ~1} .<j + 1>.
  (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), isv: bool, x: Int, j: int j): void =
  if j < 0 then o_set(tab, 0, x)
  else if j >= 511 then ()
  else if compare_keys(pool, tab, isv, o_get(tab, ix512(j)), x) > 0 then let
    val () = o_set(tab, ix512(j + 1), o_get(tab, ix512(j)))
  in shift_loop(pool, tab, isv, x, j - 1) end
  else o_set(tab, ix512(j + 1), x)

fun insert_loop {l,lt:agz}{i:nat | i <= 512} .<512 - i>.
  (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), isv: bool, count: Int, i: int i): void =
  if i >= 512 then ()
  else if i >= count then ()
  else let
    val x = o_get(tab, ix512(i))
    val () = shift_loop(pool, tab, isv, x, i - 1)
  in insert_loop(pool, tab, isv, count, i + 1) end

fun fill_loop {lt:agz}{i:nat | i <= 512} .<512 - i>. (tab: !$A.arr(Int, lt, 16384), count: Int, i: int i): void =
  if i >= 512 then ()
  else if i >= count then ()
  else let
    val () = o_set(tab, ix512(i), i)
  in fill_loop(tab, count, i + 1) end

#pub fn sort_entries {l,lt:agz} (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), isv: bool, count: Int): void

implement sort_entries (pool, tab, isv, count) = let
  val () = fill_loop(tab, count, 0)
in insert_loop(pool, tab, isv, count, 1) end

fn print_entry_key {l,lt:agz} (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), isv: bool, e: Int): void = let
  val () = print_span(pool, 1048576, key_field(tab, isv, e, 0), key_field(tab, isv, e, 0) + key_field(tab, isv, e, 1))
  val () = print! (" | ")
  val () = print_span(pool, 1048576, key_field(tab, isv, e, 2), key_field(tab, isv, e, 2) + key_field(tab, isv, e, 3))
  val () = print! (" | ")
  val () = print_span(pool, 1048576, key_field(tab, isv, e, 4), key_field(tab, isv, e, 4) + key_field(tab, isv, e, 5))
  val () = print! (" | ")
in print_span(pool, 1048576, key_field(tab, isv, e, 6), key_field(tab, isv, e, 6) + key_field(tab, isv, e, 7)) end

fun missing_report {l,lt:agz}{i:nat | i <= 128} .<128 - i>.
  (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), count: Int, i: int i): void =
  if i >= 128 then ()
  else if i >= count then ()
  else let
    val () = print! ("NO VERDICT: ")
    val () = print_entry_key(pool, tab, false, o_get(tab, ix512(i)))
    val () = println! ()
  in missing_report(pool, tab, count, i + 1) end

(* The scope of a verdict is one that had a row *)
fun scoped_loop {l,lt:agz}{i:nat | i <= 64} .<64 - i>.
  (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), at: Int, len: Int, i: int i): bool =
  if i >= 64 then false
  else if i >= !g_scopes then false
  else if same_range(pool, 1048576, c_get(tab, ix64(i), 0), c_get(tab, ix64(i), 1), at, len) then true
  else scoped_loop(pool, tab, at, len, i + 1)

fun unused_report {l,lt:agz}{i:nat | i <= 256} .<256 - i>.
  (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), count: Int, i: int i): void =
  if i >= 256 then ()
  else if i >= count then ()
  else let
    val e = o_get(tab, ix512(i))
    val used = v_get(tab, ix256(e), 10)
    val () = (if used != 0 then ()
              else if scoped_loop(pool, tab, v_get(tab, ix256(e), 0), v_get(tab, ix256(e), 1), 0) then
                (print! ("# a verdict of no row now: "); print_entry_key(pool, tab, true, e); println! ())
              else ())
  in unused_report(pool, tab, count, i + 1) end

fun used_count {lt:agz}{i:nat | i <= 256} .<256 - i>. (tab: !$A.arr(Int, lt, 16384), i: int i, acc: Int): Int =
  if i >= 256 then acc
  else if i >= verdict_count() then acc
  else used_count(tab, i + 1, (if v_get(tab, ix256(i), 10) != 0 then acc + 1 else acc))

fun bad_line {l,lt:agz}{i:nat | i <= 128} .<128 - i>.
  (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), path_at: Int, path_len: Int, i: int i): void =
  if i >= 128 then ()
  else if i >= bad_count() then ()
  else let
    val e = ix128(i)
    val kind = b_get(tab, e, 0)
    val line = b_get(tab, e, 1)
    val at = b_get(tab, e, 2)
    val len = b_get(tab, e, 3)
    val () = print! ("BAD VERDICT: ")
    val () = print_span(pool, 1048576, path_at, path_at + path_len)
    val () = print! (":")
    val () = print! (line)
    val () = print! (": ")
    val () = (if kind = 1 then (print! ("not `scope | file | proof | kind | fixtures | reason`: "); print_chars(pool, 1048576, at, at + len, 80))
              else if kind = 2 then (print! ("a second verdict for "); print_entry_key(pool, tab, true, at))
              else if kind = 3 then (print_span(pool, 1048576, at, at + len); print! (" is not an issue of bats-lang"))
              else if kind = 4 then (print_span(pool, 1048576, at, at + len); print! (".dats is not in tests/static/solver/reject/"))
              else (print_span(pool, 1048576, at, at + len); print! (".expect is not in tests/static/solver/reject/")))
    val () = println! ()
  in bad_line(pool, tab, path_at, path_len, i + 1) end

(* The failing rows: those of a severity at or over the one asked for, a HIGH one without a verdict, and a bad verdict.
   the rank asked for (3 HIGH, 2 MEDIUM, 1 LOW), 0 when no limit is asked *)
fn failing_rows (fail_on: Int): Int =
  if fail_on <= 0 then !g_trouble
  else let
    val a = !g_unjudged
    val b = (if fail_on <= 2 then !g_medium else 0): Int
    val c = (if fail_on <= 1 then !g_low else 0): Int
    val d = bad_count()
    val e = !g_trouble
  in a + b + c + d + e end

#pub fn report {l,lt:agz} (pool: !$A.arr(byte, l, 1048576), tab: !$A.arr(Int, lt, 16384), path_at: Int, path_len: Int, fail_on: Int): void

implement report (pool, tab, path_at, path_len, fail_on) = let
  val () = print! (!g_high)
  val () = print! (" high, ")
  val () = print! (!g_medium)
  val () = print! (" medium, ")
  val () = print! (!g_low)
  val () = println! (" low")
  val () = sort_entries(pool, tab, false, !g_missing)
  val () = missing_report(pool, tab, !g_missing, 0)
  val () = bad_line(pool, tab, path_at, path_len, 0)
  val () = sort_entries(pool, tab, true, verdict_count())
  val () = unused_report(pool, tab, verdict_count(), 0)
  val () = print! (used_count(tab, 0, 0))
  val () = print! (" verdicts used, ")
  val () = print! (!g_missing)
  val () = print! (" rows without one, ")
  val () = print! (bad_count())
  val () = println! (" bad verdicts")
  val failing = failing_rows(fail_on)
in
  if failing > 0 then println! ("FAILED: ", failing, " failing") else ()
end
