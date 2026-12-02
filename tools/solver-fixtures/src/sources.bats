(* sources: the proofs of the modules and locked packages as standalone ATS (keyword: solver fixtures; proof_sources.py of quire#837).

   The fixtures of tests/static/solver are generated from the text of the proofs, not retyped: a
   fixture holds the declarations a proof uses (its closure), as the module states them, so a change
   to a lemma or a dataprop changes what the fixture says and the check fails until the fixture is
   written again. A module's text is read into top-level declaration blocks (the heads proofs_audit.py
   knows), the names a block mentions are followed, and the blocks are written as a .dats that needs
   only the prelude.

   A name written `$A.cells` (a package alias) is looked up in the package the alias names, so a
   fixture holds array's `cells` and `NTH` and css's `LIN` as the locked packages state them. The
   packages' text is the one the tool's own bats_modules holds, which is the lock of this tool; the
   main checks that this lock is quire's for each package it reads. *)

#include "share/atspre_staload.hats"

staload "text.sats"
staload "io.sats"

val g_nblocks = ref<Int>(0)
val g_nmods = ref<Int>(0)
val g_b_mod = arrayref_make_elt<Int>(i2sz(4096), 0)
val g_b_kind = arrayref_make_elt<Int>(i2sz(4096), 0)
val g_b_pub = arrayref_make_elt<Int>(i2sz(4096), 0)
val g_b_ns = arrayref_make_elt<Int>(i2sz(4096), 0)
val g_b_nl = arrayref_make_elt<Int>(i2sz(4096), 0)
val g_b_line = arrayref_make_elt<Int>(i2sz(4096), 0)
val g_b_ts = arrayref_make_elt<Int>(i2sz(4096), 0)
val g_b_tl = arrayref_make_elt<Int>(i2sz(4096), 0)
val g_b_alias = arrayref_make_elt<Int>(i2sz(4096), 0)
val g_b_next = arrayref_make_elt<Int>(i2sz(4096), 0 - 1)
val g_b_uoff = arrayref_make_elt<Int>(i2sz(4096), 0 - 1)
val g_b_ucnt = arrayref_make_elt<Int>(i2sz(4096), 0)
val g_b_state = arrayref_make_elt<Int>(i2sz(4096), 0)
val g_h_head = arrayref_make_elt<Int>(i2sz(8192), 0 - 1)
val g_h_tail = arrayref_make_elt<Int>(i2sz(8192), 0 - 1)
val g_m_label = arrayref_make_elt<Int>(i2sz(256), 0)
val g_m_alias = arrayref_make_elt<Int>(i2sz(256), 0)
val g_ulist = arrayref_make_elt<Int>(i2sz(262144), 0)
val g_nulist = ref<Int>(0)
val g_lstart = arrayref_make_elt<Int>(i2sz(262144), 0)
val g_order = ref<Int>(0 - 1)

fn g4 (a: arrayref(Int, 4096), i: Int): Int =
  if i < 0 then 0 else if i >= 4096 then 0 else a[i]

fn s4 (a: arrayref(Int, 4096), i: Int, v: Int): void =
  if i < 0 then () else if i >= 4096 then () else a[i] := v

fn g8 (a: arrayref(Int, 8192), i: Int): Int =
  if i < 0 then 0 - 1 else if i >= 8192 then 0 - 1 else a[i]

fn s8 (a: arrayref(Int, 8192), i: Int, v: Int): void =
  if i < 0 then () else if i >= 8192 then () else a[i] := v

fn gl (i: Int): Int =
  if i < 0 then 0 else if i >= 262144 then 0 else g_lstart[i]

fn sl (i: Int, v: Int): void =
  if i < 0 then () else if i >= 262144 then () else g_lstart[i] := v

fn gu (i: Int): Int =
  if i < 0 then 0 else if i >= 262144 then 0 else g_ulist[i]

fn su (i: Int, v: Int): void =
  if i < 0 then () else if i >= 262144 then fatal("the list of uses is full") else g_ulist[i] := v

#pub fn nblocks (): Int

implement nblocks () = !g_nblocks

(* The kind code of a block: 0 datasort, 1 sortdef, 2 dataprop, 3 dataview, 4 prfun, 5 prfn,
   6 primplement, 7 praxi, 8 stadef, 9 propdef, 10 absprop *)
#pub fn b_kind (b: Int): Int

implement b_kind (b) = g4(g_b_kind, b)

#pub fn b_pub (b: Int): bool

implement b_pub (b) = g4(g_b_pub, b) = 1

#pub fn b_module (b: Int): Int

implement b_module (b) = g4(g_b_mod, b)

#pub fn b_line (b: Int): Int

implement b_line (b) = g4(g_b_line, b)

(* The name and the text of a block, as texts *)
#pub fn b_name (b: Int): Int

implement b_name (b) = s_new(g4(g_b_ns, b), g4(g_b_nl, b))

#pub fn b_text (b: Int): Int

implement b_text (b) = s_new(g4(g_b_ts, b), g4(g_b_tl, b))

#pub fn m_label (m: Int): Int

implement m_label (m) =
  if m < 0 then 0 else if m >= 256 then 0 else g_m_label[m]

#pub fn nmods (): Int

implement nmods () = !g_nmods

(* A declaration is a #pub prfun or prfn: its body is the primplement of the same name *)
#pub fn b_is_declaration (b: Int): bool

implement b_is_declaration (b) = b_pub(b) && (b_kind(b) = 4 || b_kind(b) = 5)

(* ------------------------------------------------------------------ *)
(* strip: the text without comments (nested) and strings, line count kept (proofs_audit.py) *)

(* What a blanked byte leaves: a newline stays, the continuation bytes of a character leave nothing,
   anything else is a space; the position after it *)
fn blank_one (start: Int, w: Int, c: int): Int =
  if c = 10 then let val () = pset(start + w, 10) in w + 1 end
  else if c >= 128 && c < 192 then w
  else let val () = pset(start + w, 32) in w + 1 end

fun str_end {f:nat} .<f>. (fuel: int f, start: Int, len: Int, j: Int): Int =
  if fuel <= 0 then j
  else if j >= len then j
  else if pget(start + j) = 34 then j
  else str_end(fuel - 1, start, len, j + ((if pget(start + j) = 92 then 2 else 1): Int))

fun blank_run {f:nat} .<f>. (fuel: int f, start: Int, q: Int, stop: Int, w: Int): Int =
  if fuel <= 0 then w
  else if q >= stop then w
  else blank_run(fuel - 1, start, q + 1, stop, blank_one(start, w, pget(start + q)))

fun strip_go {f:nat} .<f>. (fuel: int f, start: Int, len: Int, i: Int, w: Int, depth: Int): Int =
  if fuel <= 0 then w
  else if i >= len then w
  else let
    val c = pget(start + i)
    val d = pget(start + i + 1)
  in
    if c = 40 && d = 42 && ~(pget(start + i + 2) = 41 && i + 2 < len) then
      strip_go(fuel - 1, start, len, i + 2, w, depth + 1)
    else if c = 42 && d = 41 && depth > 0 then
      strip_go(fuel - 1, start, len, i + 2, w, depth - 1)
    else if depth > 0 then
      strip_go(fuel - 1, start, len, i + 1, blank_one(start, w, c), depth)
    else if c = 34 then let
      val j = str_end(16777216, start, len, i + 1)
      val stop = (if j + 1 > len then len else j + 1): Int
      val w2 = blank_run(16777216, start, i, stop, w)
    in strip_go(fuel - 1, start, len, j + 1, w2, depth) end
    else let
      val () = pset(start + w, c)
    in strip_go(fuel - 1, start, len, i + 1, w + 1, depth) end
  end

(* ------------------------------------------------------------------ *)
(* The heads of the blocks (proofs_audit.py knows the same ones) *)

fun pool_lit {n:nat}{i:nat | i <= n} .<n - i>.
  (p: Int, lit: string n, n: int n, i: int i): bool =
  if i >= n then true
  else if pget(p + i) = char2int0(string_get_at(lit, i)) then pool_lit(p, lit, n, i + 1)
  else false

fn lit_size {n:nat} (lit: string n): int n = g1u2i(string1_length(lit))

fn pool_starts {n:nat} (p: Int, le: Int, lit: string n): bool =
  if p + lit_size(lit) > le then false else pool_lit(p, lit, lit_size(lit), 0)

val g_kind_len = ref<Int>(0)

(* The code of the kind word at p, followed by a whitespace byte before le, or -1 *)
fn kind_try {n:nat} (p: Int, le: Int, code: Int, lit: string n): Int =
  if pool_starts(p, le, lit) then
    (if p + lit_size(lit) < le then
      (if is_space(pget(p + lit_size(lit))) then let val () = (!g_kind_len := lit_size(lit)) in code end
       else 0 - 1)
     else 0 - 1)
  else 0 - 1

fn kind_at (p: Int, le: Int): Int = let
  val k0 = kind_try(p, le, 0, "datasort")
  val k1 = (if k0 >= 0 then k0 else kind_try(p, le, 1, "sortdef")): Int
  val k2 = (if k1 >= 0 then k1 else kind_try(p, le, 2, "dataprop")): Int
  val k3 = (if k2 >= 0 then k2 else kind_try(p, le, 3, "dataview")): Int
  val k4 = (if k3 >= 0 then k3 else kind_try(p, le, 4, "prfun")): Int
  val k5 = (if k4 >= 0 then k4 else kind_try(p, le, 5, "prfn")): Int
  val k6 = (if k5 >= 0 then k5 else kind_try(p, le, 6, "primplement")): Int
  val k7 = (if k6 >= 0 then k6 else kind_try(p, le, 7, "praxi")): Int
  val k8 = (if k7 >= 0 then k7 else kind_try(p, le, 8, "stadef")): Int
  val k9 = (if k8 >= 0 then k8 else kind_try(p, le, 9, "propdef")): Int
in if k9 >= 0 then k9 else kind_try(p, le, 10, "absprop") end

fun skip_ws {f:nat} .<f>. (fuel: int f, p: Int, le: Int): Int =
  if fuel <= 0 then p
  else if p >= le then p
  else if is_space(pget(p)) then skip_ws(fuel - 1, p + 1, le)
  else p

fun brace_close {f:nat} .<f>. (fuel: int f, q: Int, le: Int): Int =
  if fuel <= 0 then 0 - 1
  else if q >= le then 0 - 1
  else if pget(q) = 125 then q
  else if pget(q) = 123 then 0 - 1
  else brace_close(fuel - 1, q + 1, le)

(* The position after the groups {...} and the whitespace after each *)
fun skip_groups {f:nat} .<f>. (fuel: int f, p: Int, le: Int): Int =
  if fuel <= 0 then p
  else if p >= le then p
  else if pget(p) <> 123 then p
  else let
    val q = brace_close(1048576, p + 1, le)
  in
    if q < 0 then p else skip_groups(fuel - 1, skip_ws(1048576, q + 1, le), le)
  end

fun word_end {f:nat} .<f>. (fuel: int f, p: Int, le: Int): Int =
  if fuel <= 0 then p
  else if p >= le then p
  else if is_word(pget(p)) || pget(p) = 39 then word_end(fuel - 1, p + 1, le)
  else p

val g_hpub = ref<Int>(0)
val g_hns = ref<Int>(0)
val g_hnl = ref<Int>(0)

(* The kind code of the head on the line [ls, le) (comments and strings blanked), -1 when it is no head:
   a #pub word, then the kind word, then brace groups, then the name *)
fn head_match (ls: Int, le: Int): Int = let
  val has_pub = pool_starts(ls, le, "#pub")
  val pub_ok = (has_pub && ls + 4 < le && is_space(pget(ls + 4))): bool
in
  if has_pub && ~pub_ok then 0 - 1
  else let
    val p0 = (if pub_ok then skip_ws(1048576, ls + 4, le) else ls): Int
    val code = kind_at(p0, le)
  in
    if code < 0 then 0 - 1
    else let
      val p1 = skip_ws(1048576, p0 + !g_kind_len, le)
      val p2 = skip_groups(1048576, p1, le)
    in
      if p2 < le && is_start(pget(p2)) then let
        val pe = word_end(1048576, p2, le)
        val () = (!g_hpub := (if pub_ok then 1 else 0))
        val () = (!g_hns := p2)
        val () = (!g_hnl := pe - p2)
      in code end
      else 0 - 1
    end
  end
end

fun blank_go {f:nat} .<f>. (fuel: int f, p: Int, le: Int): bool =
  if fuel <= 0 then false
  else if p >= le then true
  else if is_space(pget(p)) then blank_go(fuel - 1, p + 1, le)
  else false

fn blank_range (ls: Int, le: Int): bool = blank_go(1048576, ls, le)

fn cont_try {n:nat} (ls: Int, le: Int, lit: string n): bool =
  if pool_starts(ls, le, lit) then
    (if ls + lit_size(lit) >= le then true else ~(is_word(pget(ls + lit_size(lit)))))
  else false

(* Whether the line starts with in, end, and, then, else or with, as a word *)
fn continuation (ls: Int, le: Int): bool =
  cont_try(ls, le, "in") || cont_try(ls, le, "end") || cont_try(ls, le, "and")
  || cont_try(ls, le, "then") || cont_try(ls, le, "else") || cont_try(ls, le, "with")

fun hash_go {f:nat} .<f>. (fuel: int f, ns: Int, nl: Int, i: Int, h: Int): Int =
  if fuel <= 0 then h
  else if i >= nl then h
  else hash_go(fuel - 1, ns, nl, i + 1, modi(h * 31 + pget(ns + i), 1000003))

fn add_block (m: Int, kind: Int, pub: Int, ns: Int, nl: Int, line: Int, ts: Int, tl: Int, alias: Int): void = let
  val b = !g_nblocks
in
  if b < 0 then ()
  else if b >= 4096 then fatal("more than 4096 blocks")
  else let
    val () = g_b_mod[b] := m
    val () = g_b_kind[b] := kind
    val () = g_b_pub[b] := pub
    val () = g_b_ns[b] := ns
    val () = g_b_nl[b] := nl
    val () = g_b_line[b] := line
    val () = g_b_ts[b] := ts
    val () = g_b_tl[b] := tl
    val () = g_b_alias[b] := alias
    val () = g_b_next[b] := 0 - 1
    val h = modi(hash_go(1048576, ns, nl, 0, 7), 8192)
    val tail = g8(g_h_tail, h)
    val () = (if tail < 0 then s8(g_h_head, h, b) else s4(g_b_next, tail, b))
    val () = s8(g_h_tail, h, b)
  in !g_nblocks := b + 1 end
end

fun lines_go {f:nat} .<f>. (fuel: int f, start: Int, len: Int, p: Int, nl: Int): Int =
  if fuel <= 0 then nl
  else if p >= len then nl
  else if pget(start + p) = 10 then
    (if nl >= 262143 then let val () = fatal("a module has more than 262143 lines") in nl end
     else let val () = sl(nl, start + p + 1) in lines_go(fuel - 1, start, len, p + 1, nl + 1) end)
  else lines_go(fuel - 1, start, len, p + 1, nl)

(* Whether the line e goes on the block above: blank, or begins with a space, a tab, a bar or a continuation word *)
fn goes_on (e: Int): bool = let
  val ls = gl(e)
  val le = gl(e + 1) - 1
in
  blank_range(ls, le) || pget(ls) = 32 || pget(ls) = 9 || pget(ls) = 124 || continuation(ls, le)
end

fun scan_end {f:nat} .<f>. (fuel: int f, nl: Int, e: Int): Int =
  if fuel <= 0 then e
  else if e >= nl then e
  else if goes_on(e) then scan_end(fuel - 1, nl, e + 1)
  else e

fun scan_last {f:nat} .<f>. (fuel: int f, floor: Int, last: Int): Int =
  if fuel <= 0 then last
  else if last <= floor then last
  else if blank_range(gl(last - 1), gl(last) - 1) then scan_last(fuel - 1, floor, last - 1)
  else last

fun blocks_go {f:nat} .<f>. (fuel: int f, m: Int, nl: Int, index: Int, alias: Int): void =
  if fuel <= 0 then ()
  else if index >= nl then ()
  else let
    val ls = gl(index)
    val le = gl(index + 1) - 1
    val code = head_match(ls, le)
  in
    if code < 0 then blocks_go(fuel - 1, m, nl, index + 1, alias)
    else let
      val pub = !g_hpub
      val ns = !g_hns
      val hl = !g_hnl
      val e = scan_end(262144, nl, index + 1)
      val last = scan_last(262144, index + 1, e)
      val tend = gl(last) - 1
      val () = add_block(m, code, pub, ns, hl, index + 1, ls, tend - ls, alias)
    in blocks_go(fuel - 1, m, nl, e, alias) end
  end

(* The text, just read at the top of the pool, as a module of the label: its blocks are added.
   alias is 0 for a module of quire, else the code of the package's alias (A 1, AR 2, CT 3, H 4) *)
#pub fn world_add (label: Int, text: Int, alias: Int): void

implement world_add (label, text, alias) = let
  val m = !g_nmods
in
  if m < 0 then ()
  else if m >= 256 then fatal("more than 256 modules")
  else let
    val start = s_start(text)
    val len = strip_go(16777216, start, s_len(text), 0, 0, 0)
    val () = sl(0, start)
    val nl0 = lines_go(16777216, start, len, 0, 1)
    val () = sl(nl0, start + len + 1)
    val () = g_m_label[m] := label
    val () = g_m_alias[m] := alias
    val () = (!g_nmods := m + 1)
    val () = blocks_go(262145, m, nl0, 0, alias)
  in pool_trim(start + len) end
end

(* ------------------------------------------------------------------ *)
(* Looking a name up, and what a block uses *)

fun name_same {f:nat} .<f>. (fuel: int f, a: Int, b: Int, n: Int, i: Int): bool =
  if fuel <= 0 then false
  else if i >= n then true
  else if pget(a + i) = pget(b + i) then name_same(fuel - 1, a, b, n, i + 1)
  else false

fn name_is (j: Int, ns: Int, nl: Int): bool =
  if g4(g_b_nl, j) <> nl then false else name_same(1048576, g4(g_b_ns, j), ns, nl, 0)

fn bucket (ns: Int, nl: Int): Int = modi(hash_go(1048576, ns, nl, 0, 7), 8192)

(* Blocks of a name that the filter takes, appended to the uses of the block b; the second is the number found *)
val g_found = ref<Int>(0)
val g_cur = ref<Int>(0 - 1)

fn already (b: Int, j: Int): bool = let
  val off = g4(g_b_uoff, b)
  val cnt = g4(g_b_ucnt, b)
  fun go {f:nat} .<f>. (fuel: int f, k: Int): bool =
    if fuel <= 0 then false
    else if k >= cnt then false
    else if gu(off + k) = j then true
    else go(fuel - 1, k + 1)
in go(262144, 0) end

fn push_use (b: Int, j: Int): void =
  if j = b then ()
  else if g4(g_b_kind, j) = 6 then ()
  else if already(b, j) then ()
  else let
    val off = g4(g_b_uoff, b)
    val cnt = g4(g_b_ucnt, b)
    val () = su(off + cnt, j)
    val () = s4(g_b_ucnt, b, cnt + 1)
  in !g_nulist := off + cnt + 1 end

(* The label of module m starts with the text home *)
fn module_home (m: Int, home: Int): bool = s_starts(m_label(m), 0, home)

fun chain_alias {f:nat} .<f>. (fuel: int f, j: Int, b: Int, ns: Int, nl: Int, alias: Int): void =
  if fuel <= 0 then ()
  else if j < 0 then ()
  else let
    val () = (if name_is(j, ns, nl) && g4(g_b_alias, j) = alias then push_use(b, j) else ())
  in chain_alias(fuel - 1, g4(g_b_next, j), b, ns, nl, alias) end

(* Blocks of this module with the name, pushed in order; whether there was one *)
fun chain_own {f:nat} .<f>. (fuel: int f, j: Int, b: Int, ns: Int, nl: Int, src: Int, any: bool): bool =
  if fuel <= 0 then any
  else if j < 0 then any
  else if name_is(j, ns, nl) && g4(g_b_mod, j) = src then let
    val () = push_use(b, j)
  in chain_own(fuel - 1, g4(g_b_next, j), b, ns, nl, src, true) end
  else chain_own(fuel - 1, g4(g_b_next, j), b, ns, nl, src, any)

(* The modules, other than m0 (-1: none yet), of the blocks of this name in a module with the home; -2 for more than one *)
fun chain_home {f:nat} .<f>. (fuel: int f, j: Int, ns: Int, nl: Int, home: Int, seen: Int): Int =
  if fuel <= 0 then seen
  else if j < 0 then seen
  else if name_is(j, ns, nl) && module_home(g4(g_b_mod, j), home) then
    (if seen = 0 - 1 then chain_home(fuel - 1, g4(g_b_next, j), ns, nl, home, g4(g_b_mod, j))
     else if seen = g4(g_b_mod, j) then chain_home(fuel - 1, g4(g_b_next, j), ns, nl, home, seen)
     else 0 - 2)
  else chain_home(fuel - 1, g4(g_b_next, j), ns, nl, home, seen)

fun chain_push_home {f:nat} .<f>. (fuel: int f, j: Int, b: Int, ns: Int, nl: Int, home: Int): void =
  if fuel <= 0 then ()
  else if j < 0 then ()
  else let
    val () = (if name_is(j, ns, nl) && module_home(g4(g_b_mod, j), home) then push_use(b, j) else ())
  in chain_push_home(fuel - 1, g4(g_b_next, j), b, ns, nl, home) end

(* The blocks the name ns[nl] means in block b: with an alias, those of that package; without, those of
   b's own module, else those of its home (quire's modules, or the package's files), which must be one module *)
fn lookup (b: Int, ns: Int, nl: Int, alias: Int, home: Int): void = let
  val h = g8(g_h_head, bucket(ns, nl))
in
  if alias > 0 then chain_alias(4096, h, b, ns, nl, alias)
  else if chain_own(4096, h, b, ns, nl, g4(g_b_mod, b), false) then ()
  else let
    val seen = chain_home(4096, h, ns, nl, home, 0 - 1)
  in
    if seen = 0 - 2 then fatal("a name is declared in more than one module")
    else chain_push_home(4096, h, b, ns, nl, home)
  end
end

fun ident_end {f:nat} .<f>. (fuel: int f, p: Int, e: Int): Int =
  if fuel <= 0 then p
  else if p >= e then p
  else if is_word(pget(p)) || pget(p) = 39 then ident_end(fuel - 1, p + 1, e)
  else p

fn alias_code (as0: Int, al: Int): Int =
  if al = 1 && pget(as0) = 65 then 1
  else if al = 2 && pget(as0) = 65 && pget(as0 + 1) = 82 then 2
  else if al = 2 && pget(as0) = 67 && pget(as0 + 1) = 84 then 3
  else if al = 1 && pget(as0) = 72 then 4
  else 99

(* The tokens of the text [p, e) of block b, as the TOKEN pattern finds them: an optional $, a name,
   and an optional .name; not after a word byte, ' or $ *)
fun tokens_go {f:nat} .<f>. (fuel: int f, b: Int, p: Int, ts: Int, e: Int, home: Int): void =
  if fuel <= 0 then ()
  else if p >= e then ()
  else let
    val prev = (if p > ts then pget(p - 1) else 0): Int
    val blocked = (p > ts && (is_word(prev) || prev = 39 || prev = 36)): bool
    val dollar = (pget(p) = 36): bool
    val q = (if dollar then p + 1 else p): Int
  in
    if blocked then tokens_go(fuel - 1, b, p + 1, ts, e, home)
    else if q >= e then ()
    else if ~(is_start(pget(q))) then tokens_go(fuel - 1, b, p + 1, ts, e, home)
    else let
      val ie = ident_end(1048576, q, e)
      val dotted = (ie + 1 < e && pget(ie) = 46 && is_start(pget(ie + 1))): bool
      val ie2 = (if dotted then ident_end(1048576, ie + 1, e) else ie): Int
      val () =
        (if dollar then
          (if dotted then lookup(b, ie + 1, ie2 - (ie + 1), alias_code(q, ie - q), home) else ())
         else if dotted then ()
         else lookup(b, q, ie - q, 0, home))
    in tokens_go(fuel - 1, b, ie2, ts, e, home) end
  end

fn home_of (b: Int): Int = let
  val label = m_label(g4(g_b_mod, b))
  val colon = s_find_lit(label, ":", 0)
in if colon >= 0 then s_sub(label, 0, colon) else s_lit("src/") end

(* A primplement's declaration is among its uses: the #pub declaration of the same name, in the same module *)
fun decl_go {f:nat} .<f>. (fuel: int f, j: Int, b: Int): void =
  if fuel <= 0 then ()
  else if j < 0 then ()
  else let
    val () = (if name_is(j, g4(g_b_ns, b), g4(g_b_nl, b)) && b_is_declaration(j) && g4(g_b_mod, j) = g4(g_b_mod, b)
      then push_use(b, j) else ())
  in decl_go(fuel - 1, g4(g_b_next, j), b) end

fn compute_uses (b: Int): void = let
  val () = mark_push()
  val off = !g_nulist
  val () = s4(g_b_uoff, b, off)
  val () = s4(g_b_ucnt, b, 0)
  val ts = g4(g_b_ts, b)
  val () = tokens_go(1048576, b, ts, ts, ts + g4(g_b_tl, b), home_of(b))
  val () = (if g4(g_b_kind, b) = 6 then
    decl_go(4096, g8(g_h_head, bucket(g4(g_b_ns, b), g4(g_b_nl, b))), b) else ())
in mark_pop() end

fn ensure_uses (b: Int): void = if g4(g_b_uoff, b) < 0 then compute_uses(b) else ()

(* ------------------------------------------------------------------ *)
(* The closure of some blocks: what they use, each after what it uses, a declaration's primplement a need *)

fun visit_impls {f:nat} .<f, 1>. (fuel: int f, j: Int, b: Int): void =
  if fuel <= 0 then ()
  else if j < 0 then ()
  else let
    val () = (if g4(g_b_kind, j) = 6 && g4(g_b_mod, j) = g4(g_b_mod, b) && name_is(j, g4(g_b_ns, b), g4(g_b_nl, b))
      then visit(fuel - 1, j) else ())
  in visit_impls(fuel - 1, g4(g_b_next, j), b) end

and visit_uses {f:nat} .<f, 2>. (fuel: int f, b: Int, k: Int): void =
  if fuel <= 0 then ()
  else if k >= g4(g_b_ucnt, b) then ()
  else let
    val () = visit(fuel - 1, gu(g4(g_b_uoff, b) + k))
  in visit_uses(fuel - 1, b, k + 1) end

and visit {f:nat} .<f, 0>. (fuel: int f, b: Int): void =
  if fuel <= 0 then fatal("a closure is deeper than the fuel")
  else if g4(g_b_state, b) <> 0 then ()
  else let
    val () = s4(g_b_state, b, 1)
    val () = ensure_uses(b)
    val () = visit_uses(fuel - 1, b, 0)
    val () = (!g_order := l_cons(b, !g_order))
    val () = s4(g_b_state, b, 2)
  in
    if b_is_declaration(b) then visit_impls(fuel - 1, g8(g_h_head, bucket(g4(g_b_ns, b), g4(g_b_nl, b))), b)
    else ()
  end

fun reset_state {f:nat} .<f>. (fuel: int f, i: Int): void =
  if fuel <= 0 then ()
  else if i >= 4096 then ()
  else let val () = s4(g_b_state, i, 0) in reset_state(fuel - 1, i + 1) end

fun visit_roots {f:nat} .<f>. (fuel: int f, roots: Int): void =
  if fuel <= 0 then ()
  else if roots < 0 then ()
  else let
    val () = visit(100000, l_head(roots))
  in visit_roots(fuel - 1, l_tail(roots)) end

(* The blocks the roots (a list of blocks) need, each after what it uses, as a list *)
#pub fn closure (roots: Int): Int

implement closure (roots) = let
  val () = reset_state(5000, 0)
  val () = (!g_order := 0 - 1)
  val () = visit_roots(262144, roots)
in l_rev(!g_order) end

fun named_go {f:nat} .<f>. (fuel: int f, j: Int, m: Int, name: Int, acc: Int): Int =
  if fuel <= 0 then acc
  else if j >= !g_nblocks then acc
  else if g4(g_b_mod, j) = m && s_eq(b_name(j), name) then named_go(fuel - 1, j + 1, m, name, l_cons(j, acc))
  else named_go(fuel - 1, j + 1, m, name, acc)

fun module_go {f:nat} .<f>. (fuel: int f, m: Int, label: Int): Int =
  if fuel <= 0 then 0 - 1
  else if m >= !g_nmods then 0 - 1
  else if s_eq(m_label(m), label) then m
  else module_go(fuel - 1, m + 1, label)

(* The module of the label, or -1 *)
#pub fn find_module (label: Int): Int

implement find_module (label) = module_go(300, 0, label)

(* The blocks of the module with the label that have the name, in order *)
#pub fn named (name: Int, label: Int): Int

implement named (name, label) = let
  val m = find_module(label)
in
  if m < 0 then let val () = fatal("a module is not read") in 0 - 1 end
  else l_rev(named_go(5000, 0, m, name, 0 - 1))
end

(* ------------------------------------------------------------------ *)
(* The text of the fixtures *)

(* The block as a line of a .dats: `#pub prfun f` is `extern prfun f`, a `$A.` alias is dropped *)
fun upper_end {f:nat} .<f>. (fuel: int f, t: Int, j: Int): Int =
  if fuel <= 0 then j
  else if at(t, j) >= 65 && at(t, j) <= 90 then upper_end(fuel - 1, t, j + 1)
  else j

fun dats_go {f:nat} .<f>. (fuel: int f, t: Int, i: Int, n: Int, q: Int): Int =
  if fuel <= 0 then q
  else if i >= n then q
  else let
    val c = at(t, i)
  in
    if c = 36 then let
      val j = upper_end(64, t, i + 1)
    in
      if j > i + 1 && at(t, j) = 46 then dats_go(fuel - 1, t, j + 1, n, q)
      else let val () = pset(q, c) in dats_go(fuel - 1, t, i + 1, n, q + 1) end
    end
    else let val () = pset(q, c) in dats_go(fuel - 1, t, i + 1, n, q + 1) end
  end

fun lit_go {n:nat}{i:nat | i <= n} .<n - i>. (lit: string n, n: int n, i: int i, q: Int): void =
  if i >= n then ()
  else let val () = pset(q + i, char2int0(string_get_at(lit, i))) in lit_go(lit, n, i + 1, q) end

(* The text of a block as a .dats holds it *)
fn dats_text (b: Int): Int = let
  val t = b_text(b)
  val n = s_len(t)
  val start = pool_top()
  val pub = b_pub(b)
  val skip = (if pub then skip_ws(1048576, s_start(t) + 4, s_start(t) + n) - s_start(t) else 0): Int
  val q0 = (if pub && b_is_declaration(b) then let val () = lit_go("extern ", 7, 0, start) in start + 7 end else start): Int
  val q = dats_go(16777216, t, skip, n, q0)
  val () = pool_trim(q)
in s_new(start, q - start) end

(* skip_ws reads the pool; the block's own text is a window, so the skip is made on its bytes *)

(* The blocks of a closure as the body of a fixture: the texts of the blocks, a blank line between, a newline at the end *)
#pub fn fixture_body (roots: Int): Int

implement fixture_body (roots) = let
  val order = closure(roots)
  fun texts {f:nat} .<f>. (fuel: int f, l: Int, acc: Int): Int =
    if fuel <= 0 then acc
    else if l < 0 then acc
    else texts(fuel - 1, l_tail(l), l_cons(dats_text(l_head(l)), acc))
  val ts = l_rev(texts(262144, order, 0 - 1))
in s_cat2(s_join(s_lit("\n\n"), ts), s_lit("\n")) end

(* body with old replaced by new, which must occur exactly count times *)
#pub fn rep (body: Int, old: Int, new: Int, count: Int): Int

implement rep (body, old, new, count) =
  if s_count(body, old) <> count then let
    val () = fatal("a replacement does not occur as many times as it says")
  in body end
  else s_replace(body, old, new)

(* The whole fixture: the prelude include, the header comment, the body *)
#pub fn fixture_wrap (header: Int, body: Int): Int

implement fixture_wrap (header, body) =
  s_cat3(s_lit("#include \"share/atspre_staload.hats\"\n"), header, body)

(* ------------------------------------------------------------------ *)
(* The world: quire's modules and the files of the packages the providers name *)

fun load_src {f:nat} .<f>. (fuel: int f, root: Int, names: Int): void =
  if fuel <= 0 then ()
  else if names < 0 then ()
  else let
    val name = l_head(names)
    val n = s_len(name)
    val () =
      (if n >= 5 && s_eq_lit(s_sub(name, n - 5, n), ".bats") then let
        val label = s_cat2(s_lit("src/"), name)
        val text = io_read(s_cat3(root, s_lit("/src/"), name))
      in
        if text < 0 then fatal("a module of src cannot be read")
        else world_add(label, text, 0)
      end
      else ())
  in load_src(fuel - 1, root, l_tail(names)) end

fn load_package (modules: Int, package: Int, member: Int, alias: Int): void = let
  val label = s_cat3(package, s_lit(":"), member)
  val text = io_read(s_cat5(modules, s_lit("/"), package, s_lit("/"), member))
in
  if text < 0 then fatal("a locked package file is not in the modules directory")
  else world_add(label, text, alias)
end

(* Reads root/src/*.bats, sorted, then the four files the aliases A, AR, CT and H name (array, arith, css) *)
#pub fn world_load (root: Int, modules: Int): void

implement world_load (root, modules) = let
  val names = io_list(s_cat2(root, s_lit("/src")))
  val () = load_src(4096, root, names)
  val () = load_package(modules, s_lit("array"), s_lit("src/lib.bats"), 1)
  val () = load_package(modules, s_lit("arith"), s_lit("src/lib.bats"), 2)
  val () = load_package(modules, s_lit("css"), s_lit("src/contrast.bats"), 3)
in load_package(modules, s_lit("css"), s_lit("src/harmony.bats"), 4) end

(* The text without each `$X.` of capitals (an alias of a package) *)
#pub fn dollar_strip (t: Int): Int

implement dollar_strip (t) = let
  val start = pool_top()
  val q = dats_go(16777216, t, 0, s_len(t), start)
  val () = pool_trim(q)
in s_new(start, q - start) end
