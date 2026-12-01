(* text: the strings and lists of the solver fixture generators (keyword: solver fixtures).

   A text is an Int, the handle of a window (start, length) into one pool of bytes; a list is the
   Int of its first cell, -1 for the empty list. A generator takes a mark, makes what it needs
   above it, and releases the mark, so the pool, the windows and the cells are a stack and nothing
   is freed one by one. Every read and write of the pool, the windows and the cells is through a
   function here that answers 0 or does nothing outside them, and says so when it was asked
   (the pool is full: `fatal`). A position, a length, a handle is an Int (the index of an array is
   an int the solver knows); a byte is an int. *)

#include "share/atspre_staload.hats"

(* The sizes are the literals of the arrayrefs' types: 16 MiB of bytes in the pool, 262144 windows and cells *)
val g_pool = arrayref_make_elt<Int>(i2sz(16777216), 0)
val g_top = ref<Int>(0)
val g_start = arrayref_make_elt<Int>(i2sz(262144), 0)
val g_len = arrayref_make_elt<Int>(i2sz(262144), 0)
val g_ndesc = ref<Int>(0)
val g_car = arrayref_make_elt<Int>(i2sz(262144), 0)
val g_cdr = arrayref_make_elt<Int>(i2sz(262144), 0)
val g_ncell = ref<Int>(0)
val g_marks = arrayref_make_elt<Int>(i2sz(768), 0)
val g_nmark = ref<Int>(0)
val g_failed = ref<bool>(false)

(* ------------------------------------------------------------------ *)
(* The pool, the windows, the cells *)

#pub fn failed (): bool

implement failed () = !g_failed

#pub fn fatal {n:nat} (what: string n): void

implement fatal (what) = let
  val () = (if !g_failed then () else println! ("error: ", what))
in !g_failed := true end

(* A byte (an int of the C world) as an Int: its eight bits, one test each *)
#pub fn modi (a: Int, m: Int): Int

implement modi (a, m) = if m <= 0 then 0 else a - (a / m) * m

fn bit (t: bool, w: Int): Int = if t then w else 0

fn g1b (c: int): Int = let
  val b7 = bit((c / 128) % 2 = 1, 128)
  val b6 = bit((c / 64) % 2 = 1, 64)
  val b5 = bit((c / 32) % 2 = 1, 32)
  val b4 = bit((c / 16) % 2 = 1, 16)
  val b3 = bit((c / 8) % 2 = 1, 8)
  val b2 = bit((c / 4) % 2 = 1, 4)
  val b1 = bit((c / 2) % 2 = 1, 2)
  val b0 = bit(c % 2 = 1, 1)
in b7 + b6 + b5 + b4 + b3 + b2 + b1 + b0 end

(* A number under 2^26 (an ATS int of the C world) as an Int, its bits one test each *)
#pub fn int_of_g0 (c: int): Int

implement int_of_g0 (c) = let
  val b0 = bit((c / 1) % 2 = 1, 1)
  val b1 = bit((c / 2) % 2 = 1, 2)
  val b2 = bit((c / 4) % 2 = 1, 4)
  val b3 = bit((c / 8) % 2 = 1, 8)
  val b4 = bit((c / 16) % 2 = 1, 16)
  val b5 = bit((c / 32) % 2 = 1, 32)
  val b6 = bit((c / 64) % 2 = 1, 64)
  val b7 = bit((c / 128) % 2 = 1, 128)
  val b8 = bit((c / 256) % 2 = 1, 256)
  val b9 = bit((c / 512) % 2 = 1, 512)
  val b10 = bit((c / 1024) % 2 = 1, 1024)
  val b11 = bit((c / 2048) % 2 = 1, 2048)
  val b12 = bit((c / 4096) % 2 = 1, 4096)
  val b13 = bit((c / 8192) % 2 = 1, 8192)
  val b14 = bit((c / 16384) % 2 = 1, 16384)
  val b15 = bit((c / 32768) % 2 = 1, 32768)
  val b16 = bit((c / 65536) % 2 = 1, 65536)
  val b17 = bit((c / 131072) % 2 = 1, 131072)
  val b18 = bit((c / 262144) % 2 = 1, 262144)
  val b19 = bit((c / 524288) % 2 = 1, 524288)
  val b20 = bit((c / 1048576) % 2 = 1, 1048576)
  val b21 = bit((c / 2097152) % 2 = 1, 2097152)
  val b22 = bit((c / 4194304) % 2 = 1, 4194304)
  val b23 = bit((c / 8388608) % 2 = 1, 8388608)
  val b24 = bit((c / 16777216) % 2 = 1, 16777216)
  val b25 = bit((c / 33554432) % 2 = 1, 33554432)
in b0 + b1 + b2 + b3 + b4 + b5 + b6 + b7 + b8 + b9 + b10 + b11 + b12 + b13 + b14 + b15 + b16 + b17 + b18 + b19 + b20 + b21 + b22 + b23 + b24 + b25 end

#pub fn pget (i: Int): Int

implement pget (i) =
  if i < 0 then 0
  else if i >= 16777216 then 0
  else g_pool[i]

#pub fn pset (i: Int, v: int): void

implement pset (i, v) =
  if i < 0 then ()
  else if i >= 16777216 then fatal("the text pool is full")
  else g_pool[i] := g1b(v)

#pub fn pool_top (): Int

implement pool_top () = !g_top

#pub fn pool_trim (top: Int): void

implement pool_trim (top) = !g_top := top

(* A window of the pool *)
#pub fn s_new (start: Int, len: Int): Int

implement s_new (start, len) = let
  val k = !g_ndesc
in
  if k < 0 then 0
  else if k >= 262144 then let val () = fatal("the table of texts is full") in 0 end
  else let
    val () = g_start[k] := start
    val () = g_len[k] := len
    val () = (!g_ndesc := k + 1)
  in k end
end

#pub fn s_start (s: Int): Int

implement s_start (s) =
  if s < 0 then 0
  else if s >= 262144 then 0
  else g_start[s]

#pub fn s_len (s: Int): [n:nat] int n

implement s_len (s) =
  if s < 0 then 0
  else if s >= 262144 then 0
  else let val n = g_len[s] in if n < 0 then 0 else n end

(* The byte i of s, 0 outside it *)
#pub fn at (s: Int, i: Int): Int

implement at (s, i) =
  if i < 0 then 0
  else if i >= s_len(s) then 0
  else pget(s_start(s) + i)

(* The marks of the stack of the pool: a mark is what to give back *)
#pub fn mark_push (): void

implement mark_push () = let
  val k = !g_nmark
in
  if k < 0 then ()
  else if k >= 256 then fatal("more than 256 marks")
  else let
    val () = g_marks[3 * k] := !g_top
    val () = g_marks[3 * k + 1] := !g_ndesc
    val () = g_marks[3 * k + 2] := !g_ncell
  in !g_nmark := k + 1 end
end

#pub fn mark_pop (): void

implement mark_pop () = let
  val k = !g_nmark
in
  if k <= 0 then fatal("no mark to release")
  else if k > 256 then ()
  else let
    val () = (!g_top := g_marks[3 * (k - 1)])
    val () = (!g_ndesc := g_marks[3 * (k - 1) + 1])
    val () = (!g_ncell := g_marks[3 * (k - 1) + 2])
  in !g_nmark := k - 1 end
end

(* ------------------------------------------------------------------ *)
(* Making texts *)

(* The bytes of s written at dst, the position after them *)
fun put_go {n:nat}{i:nat | i <= n} .<n - i>. (dst: Int, a: Int, n: int n, i: int i): void =
  if i >= n then ()
  else let
    val () = pset(dst + i, pget(a + i))
  in put_go(dst, a, n, i + 1) end

fn put_text (dst: Int, s: Int): Int = let
  val n = s_len(s)
  val () = put_go(dst, s_start(s), n, 0)
in dst + n end

fun put_lit {n:nat}{i:nat | i <= n} .<n - i>.
  (lit: string n, n: int n, i: int i, dst: Int): void =
  if i >= n then ()
  else let
    val () = pset(dst + i, char2int0(string_get_at(lit, i)))
  in put_lit(lit, n, i + 1, dst) end

fn lit_len {n:nat} (lit: string n): int n = g1u2i(string1_length(lit))

#pub fn lit_size {n:nat} (lit: string n): int n

implement lit_size (lit) = lit_len(lit)

(* A text of the bytes of the literal *)
#pub fn s_lit {n:nat} (lit: string n): Int

implement s_lit (lit) = let
  val n = lit_len(lit)
  val start = !g_top
  val () = put_lit(lit, n, 0, start)
  val () = (!g_top := start + n)
in s_new(start, n) end

(* The text s[a, b) as Python slices it: a and b are held to [0, len] *)
#pub fn s_sub (s: Int, a: Int, b: Int): Int

implement s_sub (s, a, b) = let
  val n = s_len(s)
  val a1 = (if a < 0 then 0 else if a > n then n else a): Int
  val b1 = (if b < a1 then a1 else if b > n then n else b): Int
in s_new(s_start(s) + a1, b1 - a1) end

#pub fn s_cat2 (a: Int, b: Int): Int

implement s_cat2 (a, b) = let
  val start = !g_top
  val p = put_text(put_text(start, a), b)
  val () = (!g_top := p)
in s_new(start, p - start) end

#pub fn s_cat3 (a: Int, b: Int, c: Int): Int

implement s_cat3 (a, b, c) = let
  val start = !g_top
  val p = put_text(put_text(put_text(start, a), b), c)
  val () = (!g_top := p)
in s_new(start, p - start) end

#pub fn s_cat4 (a: Int, b: Int, c: Int, d: Int): Int

implement s_cat4 (a, b, c, d) = let
  val start = !g_top
  val p = put_text(put_text(put_text(put_text(start, a), b), c), d)
  val () = (!g_top := p)
in s_new(start, p - start) end

#pub fn s_cat5 (a: Int, b: Int, c: Int, d: Int, e: Int): Int

implement s_cat5 (a, b, c, d, e) = let
  val start = !g_top
  val p = put_text(put_text(put_text(put_text(put_text(start, a), b), c), d), e)
  val () = (!g_top := p)
in s_new(start, p - start) end

#pub fn s_cat6 (a: Int, b: Int, c: Int, d: Int, e: Int, f: Int): Int

implement s_cat6 (a, b, c, d, e, f) = let
  val start = !g_top
  val p = put_text(put_text(put_text(put_text(put_text(put_text(start, a), b), c), d), e), f)
  val () = (!g_top := p)
in s_new(start, p - start) end

fun count_digits {f:nat} .<f>. (fuel: int f, t: Int, acc: Int): Int =
  if fuel <= 0 then acc
  else if t <= 0 then acc
  else count_digits(fuel - 1, t / 10, acc + 1)

fun write_digits {f:nat} .<f>. (fuel: int f, m: Int, i: Int, low: Int, start: Int): void =
  if fuel <= 0 then ()
  else if i < low then ()
  else let
    val () = pset(start + i, 48 + m % 10)
  in write_digits(fuel - 1, m / 10, i - 1, low, start) end

(* The decimal digits of n, with a minus sign when it is negative *)
#pub fn s_int (n: Int): Int

implement s_int (n) = let
  val start = !g_top
  val neg = (n < 0): bool
  val m = (if neg then 0 - n else n): Int
  val d0 = count_digits(24, m, 0)
  val digits = (if d0 = 0 then 1 else d0): Int
  val width = (if neg then digits + 1 else digits): Int
  val () = (if neg then pset(start, 45) else ())
  val low = (if neg then 1 else 0): Int
  val () = write_digits(24, m, width - 1, low, start)
  val () = (!g_top := start + width)
in s_new(start, width) end

fun hex_go {f:nat} .<f>. (fuel: int f, m: Int, i: Int, start: Int): void =
  if fuel <= 0 then ()
  else if i < 0 then ()
  else let
    val d = m - (m / 16) * 16
    val c = (if d < 10 then 48 + d else 87 + d): Int
    val () = pset(start + i, c)
  in hex_go(fuel - 1, m / 16, i - 1, start) end

(* The lowercase hexadecimal digits of n >= 0, at least width of them, zeros in front *)
#pub fn s_hex (n: Int, width: Int): Int

implement s_hex (n, width) = let
  val start = !g_top
  val w = (if width < 1 then 1 else if width > 16 then 16 else width): Int
  val () = hex_go(16, n, w - 1, start)
  val () = (!g_top := start + w)
in s_new(start, w) end

(* ------------------------------------------------------------------ *)
(* Lists of texts and ints *)

#pub fn l_nil (): Int

implement l_nil () = 0 - 1

#pub fn l_cons (x: Int, rest: Int): Int

implement l_cons (x, rest) = let
  val k = !g_ncell
in
  if k < 0 then 0 - 1
  else if k >= 262144 then let val () = fatal("the table of cells is full") in 0 - 1 end
  else let
    val () = g_car[k] := x
    val () = g_cdr[k] := rest
    val () = (!g_ncell := k + 1)
  in k end
end

#pub fn l_of1 (a: Int): Int

implement l_of1 (a) = l_cons(a, 0 - 1)

#pub fn l_of2 (a: Int, b: Int): Int

implement l_of2 (a, b) = l_cons(a, l_of1(b))

#pub fn l_of3 (a: Int, b: Int, c: Int): Int

implement l_of3 (a, b, c) = l_cons(a, l_of2(b, c))

#pub fn l_of4 (a: Int, b: Int, c: Int, d: Int): Int

implement l_of4 (a, b, c, d) = l_cons(a, l_of3(b, c, d))

#pub fn l_of5 (a: Int, b: Int, c: Int, d: Int, e: Int): Int

implement l_of5 (a, b, c, d, e) = l_cons(a, l_of4(b, c, d, e))

#pub fn l_head (l: Int): Int

implement l_head (l) =
  if l < 0 then 0
  else if l >= 262144 then 0
  else g_car[l]

#pub fn l_tail (l: Int): Int

implement l_tail (l) =
  if l < 0 then 0 - 1
  else if l >= 262144 then 0 - 1
  else g_cdr[l]

fun rev_go {f:nat} .<f>. (fuel: int f, rest: Int, out: Int): Int =
  if fuel <= 0 then out
  else if rest < 0 then out
  else rev_go(fuel - 1, l_tail(rest), l_cons(l_head(rest), out))

(* The list the other way round *)
#pub fn l_rev (l: Int): Int

implement l_rev (l) = rev_go(262144, l, 0 - 1)

fun len_go {f:nat} .<f>. (fuel: int f, rest: Int, n: Int): Int =
  if fuel <= 0 then n
  else if rest < 0 then n
  else len_go(fuel - 1, l_tail(rest), n + 1)

#pub fn l_len (l: Int): Int

implement l_len (l) = len_go(262144, l, 0)

fun nth_go {f:nat} .<f>. (fuel: int f, rest: Int, k: Int): Int =
  if fuel <= 0 then 0
  else if rest < 0 then 0
  else if k <= 0 then l_head(rest)
  else nth_go(fuel - 1, l_tail(rest), k - 1)

(* The element i of l, 0 when there is none *)
#pub fn l_nth (l: Int, i: Int): Int

implement l_nth (l, i) = nth_go(262144, l, i)

(* The list a followed by the list b, the cells of a copied *)
#pub fn l_append (a: Int, b: Int): Int

implement l_append (a, b) = rev_go(262144, l_rev(a), b)

(* ------------------------------------------------------------------ *)
(* Comparing and finding *)

fun same_go {n:nat}{i:nat | i <= n} .<n - i>. (a: Int, b: Int, pa: Int, n: int n, i: int i): bool =
  if i >= n then true
  else if pget(s_start(a) + i) = pget(s_start(b) + i) then same_go(a, b, pa, n, i + 1)
  else false

#pub fn s_eq (a: Int, b: Int): bool

implement s_eq (a, b) = let
  val n = s_len(a)
in
  if n <> s_len(b) then false
  else same_go(a, b, 0, n, 0)
end

fun starts_go {n:nat}{i:nat | i <= n} .<n - i>. (s: Int, p: Int, pat: Int, n: int n, i: int i): bool =
  if i >= n then true
  else if pget(s_start(s) + p + i) = pget(s_start(pat) + i) then starts_go(s, p, pat, n, i + 1)
  else false

(* Whether s from the position p starts with the text pat *)
#pub fn s_starts (s: Int, p: Int, pat: Int): bool

implement s_starts (s, p, pat) = let
  val n = s_len(pat)
in
  if p < 0 then false
  else if p + n > s_len(s) then false
  else starts_go(s, p, pat, n, 0)
end

fun lit_match {n:nat}{i:nat | i <= n} .<n - i>.
  (s: Int, p: Int, lit: string n, n: int n, i: int i): bool =
  if i >= n then true
  else if at(s, p + i) = char2int0(string_get_at(lit, i)) then lit_match(s, p, lit, n, i + 1)
  else false

(* Whether s from the position p starts with the literal *)
#pub fn s_starts_lit {n:nat} (s: Int, p: Int, lit: string n): bool

implement s_starts_lit (s, p, lit) =
  if p < 0 then false
  else if p + lit_len(lit) > s_len(s) then false
  else lit_match(s, p, lit, lit_len(lit), 0)

#pub fn s_eq_lit {n:nat} (s: Int, lit: string n): bool

implement s_eq_lit (s, lit) =
  if s_len(s) <> lit_len(lit) then false else lit_match(s, 0, lit, lit_len(lit), 0)

fun find_go {f:nat} .<f>. (fuel: int f, s: Int, pat: Int, p: Int, last: Int): Int =
  if fuel <= 0 then 0 - 1
  else if p > last then 0 - 1
  else if s_starts(s, p, pat) then p
  else find_go(fuel - 1, s, pat, p + 1, last)

(* The first position at or after from where s has pat, or -1 *)
#pub fn s_find (s: Int, pat: Int, from: Int): Int

implement s_find (s, pat, from) = let
  val n = s_len(s)
  val p0 = (if from < 0 then 0 else from): Int
in find_go(n + 1, s, pat, p0, n - s_len(pat)) end

fun find_lit_go {f:nat}{m:nat} .<f>. (fuel: int f, s: Int, lit: string m, p: Int, last: Int): Int =
  if fuel <= 0 then 0 - 1
  else if p > last then 0 - 1
  else if s_starts_lit(s, p, lit) then p
  else find_lit_go(fuel - 1, s, lit, p + 1, last)

#pub fn s_find_lit {n:nat} (s: Int, lit: string n, from: Int): Int

implement s_find_lit (s, lit, from) = let
  val n = s_len(s)
  val p0 = (if from < 0 then 0 else from): Int
in find_lit_go(n + 1, s, lit, p0, n - lit_len(lit)) end

fun count_go {f:nat} .<f>. (fuel: int f, s: Int, pat: Int, n: Int, p: Int, k: Int): Int =
  if fuel <= 0 then k
  else if p < 0 then k
  else count_go(fuel - 1, s, pat, n, s_find(s, pat, p + n), k + 1)

(* How many times pat occurs in s, not overlapping *)
#pub fn s_count (s: Int, pat: Int): Int

implement s_count (s, pat) = let
  val n = s_len(pat)
in if n <= 0 then 0 else count_go(s_len(s) + 1, s, pat, n, s_find(s, pat, 0), 0) end

fun replace_go {f:nat} .<f>. (fuel: int f, s: Int, old: Int, new: Int, n: Int, from: Int, p: Int, q: Int): Int =
  if fuel <= 0 then q
  else if p < 0 then put_text(q, s_sub(s, from, s_len(s)))
  else let
    val q1 = put_text(put_text(q, s_sub(s, from, p)), new)
  in replace_go(fuel - 1, s, old, new, n, p + n, s_find(s, old, p + n), q1) end

(* s with each occurrence of old, from the left and not overlapping, replaced by new *)
#pub fn s_replace (s: Int, old: Int, new: Int): Int

implement s_replace (s, old, new) = let
  val n = s_len(old)
  val start = !g_top
  val p0 = (if n > 0 then s_find(s, old, 0) else 0 - 1): Int
  val q = replace_go(s_len(s) + 1, s, old, new, n, 0, p0, start)
  val () = (!g_top := q)
in s_new(start, q - start) end

(* ------------------------------------------------------------------ *)
(* Characters *)

#pub fn is_word (c: Int): bool

implement is_word (c) =
  (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c = 95 || c >= 128

(* Python's whitespace of a line *)
#pub fn is_space (c: Int): bool

implement is_space (c) = c = 32 || (c >= 9 && c <= 13)

#pub fn is_start (c: Int): bool

implement is_start (c) = (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c = 95

#pub fn is_digit (c: Int): bool

implement is_digit (c) = c >= 48 && c <= 57

fun blank_go {n:nat}{i:nat | i <= n} .<n - i>. (s: Int, n: int n, i: int i): bool =
  if i >= n then true
  else if is_space(at(s, i)) then blank_go(s, n, i + 1)
  else false

(* Whether s has nothing but whitespace *)
#pub fn s_blank (s: Int): bool

implement s_blank (s) = blank_go(s, s_len(s), 0)

fun skip_front {n:nat}{i:nat | i <= n} .<n - i>. (s: Int, n: int n, i: int i): [r:nat | i <= r; r <= n] int r =
  if i >= n then i
  else if is_space(at(s, i)) then skip_front(s, n, i + 1)
  else i

fun skip_back {a:nat}{b:nat | a <= b} .<b - a>. (s: Int, a: int a, b: int b): Int =
  if b <= a then b
  else if is_space(at(s, b - 1)) then skip_back(s, a, b - 1)
  else b

(* s without the whitespace at its ends *)
#pub fn s_trim (s: Int): Int

implement s_trim (s) = let
  val n = s_len(s)
  val a = skip_front(s, n, 0)
in s_sub(s, a, skip_back(s, a, n)) end

fun join_go {f:nat} .<f>. (fuel: int f, sep: Int, rest: Int, first: bool, q: Int): Int =
  if fuel <= 0 then q
  else if rest < 0 then q
  else let
    val q1 = (if first then q else put_text(q, sep)): Int
    val q2 = put_text(q1, l_head(rest))
  in join_go(fuel - 1, sep, l_tail(rest), false, q2) end

(* The texts of a list, with sep between them, as one *)
#pub fn s_join (sep: Int, l: Int): Int

implement s_join (sep, l) = let
  val start = !g_top
  val q = join_go(262144, sep, l, true, start)
  val () = (!g_top := q)
in s_new(start, q - start) end

(* The texts of a list as one *)
#pub fn s_concat (l: Int): Int

implement s_concat (l) = s_join(s_new(0, 0), l)

fun has_go {f:nat} .<f>. (fuel: int f, rest: Int, s: Int): bool =
  if fuel <= 0 then false
  else if rest < 0 then false
  else if s_eq(l_head(rest), s) then true
  else has_go(fuel - 1, l_tail(rest), s)

(* Whether a text equal to s is in the list *)
#pub fn l_has (l: Int, s: Int): bool

implement l_has (l, s) = has_go(262144, l, s)

fun print_go {n:nat}{i:nat | i <= n} .<n - i>. (s: Int, n: int n, i: int i): void =
  if i >= n then ()
  else let
    val () = print_char(int2char0(at(s, i)))
  in print_go(s, n, i + 1) end

(* Printing *)
#pub fn s_print (s: Int): void

implement s_print (s) = print_go(s, s_len(s), 0)

(* ------------------------------------------------------------------ *)
(* The names a generator has written, kept across the marks: one text, a name and a newline each *)

val g_reg = arrayref_make_elt<Int>(i2sz(1048576), 0)
val g_reglen = ref<Int>(0)

fn rget (i: Int): Int = if i < 0 then 0 else if i >= 1048576 then 0 else g_reg[i]

fn rset (i: Int, v: Int): void = if i < 0 then () else if i >= 1048576 then () else g_reg[i] := v

#pub fn reg_clear (): void

implement reg_clear () = !g_reglen := 0

fun reg_put {n:nat}{i:nat | i <= n} .<n - i>. (s: Int, n: int n, i: int i, at0: Int): void =
  if i >= n then ()
  else let
    val () = rset(at0 + i, at(s, i))
  in reg_put(s, n, i + 1, at0) end

#pub fn reg_add (s: Int): void

implement reg_add (s) = let
  val n = s_len(s)
  val at0 = !g_reglen
in
  if at0 < 0 then ()
  else if at0 + n + 1 > 1048576 then fatal("the names are too many")
  else let
    val () = reg_put(s, n, 0, at0)
    val () = rset(at0 + n, 10)
  in !g_reglen := at0 + n + 1 end
end

fun reg_same {n:nat}{i:nat | i <= n} .<n - i>. (s: Int, n: int n, i: int i, p: Int): bool =
  if i >= n then true
  else if rget(p + i) = at(s, i) then reg_same(s, n, i + 1, p)
  else false

fun reg_end {f:nat} .<f>. (fuel: int f, e: Int, total: Int): Int =
  if fuel <= 0 then e
  else if e >= total then e
  else if rget(e) = 10 then e
  else reg_end(fuel - 1, e + 1, total)

fun reg_scan {f:nat} .<f>. (fuel: int f, s: Int, n: Int, p: Int, total: Int): bool =
  if fuel <= 0 then false
  else if p >= total then false
  else let
    val e = reg_end(1048576, p, total)
  in
    if e - p = n then
      (if reg_same(s, s_len(s), 0, p) then true else reg_scan(fuel - 1, s, n, e + 1, total))
    else reg_scan(fuel - 1, s, n, e + 1, total)
  end

#pub fn reg_has (s: Int): bool

implement reg_has (s) = reg_scan(1048576, s, s_len(s), 0, !g_reglen)

fun lower_go {f:nat} .<f>. (fuel: int f, s: Int, i: Int, n: Int, q: Int): void =
  if fuel <= 0 then ()
  else if i >= n then ()
  else let
    val c = at(s, i)
    val () = pset(q + i, (if c >= 65 && c <= 90 then c + 32 else c): Int)
  in lower_go(fuel - 1, s, i + 1, n, q) end

(* s with its ASCII capitals in lower case *)
#pub fn s_lower (s: Int): Int

implement s_lower (s) = let
  val start = !g_top
  val n = s_len(s)
  val () = lower_go(16777216, s, 0, n, start)
  val () = (!g_top := start + n)
in s_new(start, n) end
