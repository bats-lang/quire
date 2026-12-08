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
#pub fn modi (number: Int, modulus: Int): Int

implement modi (number, modulus) = if modulus <= 0 then 0 else number - (number / modulus) * modulus

fn bit (on: bool, weight: Int): Int = if on then weight else 0

fn g1b (byte: int): Int = let
  val b7 = bit((byte / 128) % 2 = 1, 128)
  val b6 = bit((byte / 64) % 2 = 1, 64)
  val b5 = bit((byte / 32) % 2 = 1, 32)
  val b4 = bit((byte / 16) % 2 = 1, 16)
  val b3 = bit((byte / 8) % 2 = 1, 8)
  val b2 = bit((byte / 4) % 2 = 1, 4)
  val b1 = bit((byte / 2) % 2 = 1, 2)
  val b0 = bit(byte % 2 = 1, 1)
in b7 + b6 + b5 + b4 + b3 + b2 + b1 + b0 end

(* A number under 2^26 (an ATS int of the C world) as an Int, its bits one test each *)
#pub fn int_of_g0 (number: int): Int

implement int_of_g0 (number) = let
  val b0 = bit((number / 1) % 2 = 1, 1)
  val b1 = bit((number / 2) % 2 = 1, 2)
  val b2 = bit((number / 4) % 2 = 1, 4)
  val b3 = bit((number / 8) % 2 = 1, 8)
  val b4 = bit((number / 16) % 2 = 1, 16)
  val b5 = bit((number / 32) % 2 = 1, 32)
  val b6 = bit((number / 64) % 2 = 1, 64)
  val b7 = bit((number / 128) % 2 = 1, 128)
  val b8 = bit((number / 256) % 2 = 1, 256)
  val b9 = bit((number / 512) % 2 = 1, 512)
  val b10 = bit((number / 1024) % 2 = 1, 1024)
  val b11 = bit((number / 2048) % 2 = 1, 2048)
  val b12 = bit((number / 4096) % 2 = 1, 4096)
  val b13 = bit((number / 8192) % 2 = 1, 8192)
  val b14 = bit((number / 16384) % 2 = 1, 16384)
  val b15 = bit((number / 32768) % 2 = 1, 32768)
  val b16 = bit((number / 65536) % 2 = 1, 65536)
  val b17 = bit((number / 131072) % 2 = 1, 131072)
  val b18 = bit((number / 262144) % 2 = 1, 262144)
  val b19 = bit((number / 524288) % 2 = 1, 524288)
  val b20 = bit((number / 1048576) % 2 = 1, 1048576)
  val b21 = bit((number / 2097152) % 2 = 1, 2097152)
  val b22 = bit((number / 4194304) % 2 = 1, 4194304)
  val b23 = bit((number / 8388608) % 2 = 1, 8388608)
  val b24 = bit((number / 16777216) % 2 = 1, 16777216)
  val b25 = bit((number / 33554432) % 2 = 1, 33554432)
in b0 + b1 + b2 + b3 + b4 + b5 + b6 + b7 + b8 + b9 + b10 + b11 + b12 + b13 + b14 + b15 + b16 + b17 + b18 + b19 + b20 + b21 + b22 + b23 + b24 + b25 end

#pub fn pget (i: Int): Int

implement pget (i) =
  if i < 0 then 0
  else if i >= 16777216 then 0
  else g_pool[i]

#pub fn pset (i: Int, byte: int): void

implement pset (i, byte) =
  if i < 0 then ()
  else if i >= 16777216 then fatal("the text pool is full")
  else g_pool[i] := g1b(byte)

#pub fn pool_top (): Int

implement pool_top () = !g_top

#pub fn pool_trim (top: Int): void

implement pool_trim (top) = !g_top := top

(* A window of the pool *)
#pub fn s_new (start: Int, len: Int): Int

implement s_new (start, len) = let
  val slot = !g_ndesc
in
  if slot < 0 then 0
  else if slot >= 262144 then let val () = fatal("the table of texts is full") in 0 end
  else let
    val () = g_start[slot] := start
    val () = g_len[slot] := len
    val () = (!g_ndesc := slot + 1)
  in slot end
end

#pub fn s_start (text: Int): Int

implement s_start (text) =
  if text < 0 then 0
  else if text >= 262144 then 0
  else g_start[text]

#pub fn s_len (text: Int): [n:nat] int n

implement s_len (text) =
  if text < 0 then 0
  else if text >= 262144 then 0
  else let val len = g_len[text] in if len < 0 then 0 else len end

(* The byte i of text, 0 outside it *)
#pub fn at (text: Int, i: Int): Int

implement at (text, i) =
  if i < 0 then 0
  else if i >= s_len(text) then 0
  else pget(s_start(text) + i)

(* The marks of the stack of the pool: a mark is what to give back *)
#pub fn mark_push (): void

implement mark_push () = let
  val depth = !g_nmark
in
  if depth < 0 then ()
  else if depth >= 256 then fatal("more than 256 marks")
  else let
    val () = g_marks[3 * depth] := !g_top
    val () = g_marks[3 * depth + 1] := !g_ndesc
    val () = g_marks[3 * depth + 2] := !g_ncell
  in !g_nmark := depth + 1 end
end

#pub fn mark_pop (): void

implement mark_pop () = let
  val depth = !g_nmark
in
  if depth <= 0 then fatal("no mark to release")
  else if depth > 256 then ()
  else let
    val () = (!g_top := g_marks[3 * (depth - 1)])
    val () = (!g_ndesc := g_marks[3 * (depth - 1) + 1])
    val () = (!g_ncell := g_marks[3 * (depth - 1) + 2])
  in !g_nmark := depth - 1 end
end

(* ------------------------------------------------------------------ *)
(* Making texts *)

(* The bytes of text written at dst, the position after them *)
fun put_go {n:nat}{i:nat | i <= n} .<n - i>. (dst: Int, source: Int, len: int n, i: int i): void =
  if i >= len then ()
  else let
    val () = pset(dst + i, pget(source + i))
  in put_go(dst, source, len, i + 1) end

fn put_text (dst: Int, text: Int): Int = let
  val len = s_len(text)
  val () = put_go(dst, s_start(text), len, 0)
in dst + len end

fun put_lit {n:nat}{i:nat | i <= n} .<n - i>.
  (lit: string n, len: int n, i: int i, dst: Int): void =
  if i >= len then ()
  else let
    val () = pset(dst + i, char2int0(string_get_at(lit, i)))
  in put_lit(lit, len, i + 1, dst) end

fn lit_len {n:nat} (lit: string n): int n = g1u2i(string1_length(lit))

#pub fn lit_size {n:nat} (lit: string n): int n

implement lit_size (lit) = lit_len(lit)

(* A text of the bytes of the literal *)
#pub fn s_lit {n:nat} (lit: string n): Int

implement s_lit (lit) = let
  val len = lit_len(lit)
  val start = !g_top
  val () = put_lit(lit, len, 0, start)
  val () = (!g_top := start + len)
in s_new(start, len) end

(* The text text[from, to) as Python slices it: from and to are held to [0, len] *)
#pub fn s_sub (text: Int, from: Int, to: Int): Int

implement s_sub (text, from, to) = let
  val len = s_len(text)
  val a1 = (if from < 0 then 0 else if from > len then len else from): Int
  val b1 = (if to < a1 then a1 else if to > len then len else to): Int
in s_new(s_start(text) + a1, b1 - a1) end

#pub fn s_cat2 (part1: Int, part2: Int): Int

implement s_cat2 (part1, part2) = let
  val start = !g_top
  val cursor = put_text(put_text(start, part1), part2)
  val () = (!g_top := cursor)
in s_new(start, cursor - start) end

#pub fn s_cat3 (part1: Int, part2: Int, part3: Int): Int

implement s_cat3 (part1, part2, part3) = let
  val start = !g_top
  val cursor = put_text(put_text(put_text(start, part1), part2), part3)
  val () = (!g_top := cursor)
in s_new(start, cursor - start) end

#pub fn s_cat4 (part1: Int, part2: Int, part3: Int, part4: Int): Int

implement s_cat4 (part1, part2, part3, part4) = let
  val start = !g_top
  val cursor = put_text(put_text(put_text(put_text(start, part1), part2), part3), part4)
  val () = (!g_top := cursor)
in s_new(start, cursor - start) end

#pub fn s_cat5 (part1: Int, part2: Int, part3: Int, part4: Int, part5: Int): Int

implement s_cat5 (part1, part2, part3, part4, part5) = let
  val start = !g_top
  val cursor = put_text(put_text(put_text(put_text(put_text(start, part1), part2), part3), part4), part5)
  val () = (!g_top := cursor)
in s_new(start, cursor - start) end

#pub fn s_cat6 (part1: Int, part2: Int, part3: Int, part4: Int, part5: Int, part6: Int): Int

implement s_cat6 (part1, part2, part3, part4, part5, part6) = let
  val start = !g_top
  val cursor = put_text(put_text(put_text(put_text(put_text(put_text(start, part1), part2), part3), part4), part5), part6)
  val () = (!g_top := cursor)
in s_new(start, cursor - start) end

fun count_digits {f:nat} .<f>. (fuel: int f, number: Int, acc: Int): Int =
  if fuel <= 0 then acc
  else if number <= 0 then acc
  else count_digits(fuel - 1, number / 10, acc + 1)

fun write_digits {f:nat} .<f>. (fuel: int f, number: Int, i: Int, low: Int, start: Int): void =
  if fuel <= 0 then ()
  else if i < low then ()
  else let
    val () = pset(start + i, 48 + number % 10)
  in write_digits(fuel - 1, number / 10, i - 1, low, start) end

(* The decimal digits of number, with a minus sign when it is negative *)
#pub fn s_int (number: Int): Int

implement s_int (number) = let
  val start = !g_top
  val neg = (number < 0): bool
  val magnitude = (if neg then 0 - number else number): Int
  val d0 = count_digits(24, magnitude, 0)
  val digits = (if d0 = 0 then 1 else d0): Int
  val width = (if neg then digits + 1 else digits): Int
  val () = (if neg then pset(start, 45) else ())
  val low = (if neg then 1 else 0): Int
  val () = write_digits(24, magnitude, width - 1, low, start)
  val () = (!g_top := start + width)
in s_new(start, width) end

fun hex_go {f:nat} .<f>. (fuel: int f, number: Int, i: Int, start: Int): void =
  if fuel <= 0 then ()
  else if i < 0 then ()
  else let
    val digit = number - (number / 16) * 16
    val byte = (if digit < 10 then 48 + digit else 87 + digit): Int
    val () = pset(start + i, byte)
  in hex_go(fuel - 1, number / 16, i - 1, start) end

(* The lowercase hexadecimal digits of number >= 0, at least width of them, zeros in front *)
#pub fn s_hex (number: Int, width: Int): Int

implement s_hex (number, width) = let
  val start = !g_top
  val digits = (if width < 1 then 1 else if width > 16 then 16 else width): Int
  val () = hex_go(16, number, digits - 1, start)
  val () = (!g_top := start + digits)
in s_new(start, digits) end

(* ------------------------------------------------------------------ *)
(* Lists of texts and ints *)

#pub fn l_nil (): Int

implement l_nil () = 0 - 1

#pub fn l_cons (item: Int, rest: Int): Int

implement l_cons (item, rest) = let
  val slot = !g_ncell
in
  if slot < 0 then 0 - 1
  else if slot >= 262144 then let val () = fatal("the table of cells is full") in 0 - 1 end
  else let
    val () = g_car[slot] := item
    val () = g_cdr[slot] := rest
    val () = (!g_ncell := slot + 1)
  in slot end
end

#pub fn l_of1 (item1: Int): Int

implement l_of1 (item1) = l_cons(item1, 0 - 1)

#pub fn l_of2 (item1: Int, item2: Int): Int

implement l_of2 (item1, item2) = l_cons(item1, l_of1(item2))

#pub fn l_of3 (item1: Int, item2: Int, item3: Int): Int

implement l_of3 (item1, item2, item3) = l_cons(item1, l_of2(item2, item3))

#pub fn l_of4 (item1: Int, item2: Int, item3: Int, item4: Int): Int

implement l_of4 (item1, item2, item3, item4) = l_cons(item1, l_of3(item2, item3, item4))

#pub fn l_of5 (item1: Int, item2: Int, item3: Int, item4: Int, item5: Int): Int

implement l_of5 (item1, item2, item3, item4, item5) = l_cons(item1, l_of4(item2, item3, item4, item5))

#pub fn l_head (items: Int): Int

implement l_head (items) =
  if items < 0 then 0
  else if items >= 262144 then 0
  else g_car[items]

#pub fn l_tail (items: Int): Int

implement l_tail (items) =
  if items < 0 then 0 - 1
  else if items >= 262144 then 0 - 1
  else g_cdr[items]

fun rev_go {f:nat} .<f>. (fuel: int f, rest: Int, out: Int): Int =
  if fuel <= 0 then out
  else if rest < 0 then out
  else rev_go(fuel - 1, l_tail(rest), l_cons(l_head(rest), out))

(* The list the other way round *)
#pub fn l_rev (items: Int): Int

implement l_rev (items) = rev_go(262144, items, 0 - 1)

fun len_go {f:nat} .<f>. (fuel: int f, rest: Int, count: Int): Int =
  if fuel <= 0 then count
  else if rest < 0 then count
  else len_go(fuel - 1, l_tail(rest), count + 1)

#pub fn l_len (items: Int): Int

implement l_len (items) = len_go(262144, items, 0)

fun nth_go {f:nat} .<f>. (fuel: int f, rest: Int, steps: Int): Int =
  if fuel <= 0 then 0
  else if rest < 0 then 0
  else if steps <= 0 then l_head(rest)
  else nth_go(fuel - 1, l_tail(rest), steps - 1)

(* The element i of items, 0 when there is none *)
#pub fn l_nth (items: Int, i: Int): Int

implement l_nth (items, i) = nth_go(262144, items, i)

(* The list first followed by the list second, the cells of first copied *)
#pub fn l_append (first: Int, second: Int): Int

implement l_append (first, second) = rev_go(262144, l_rev(first), second)

(* ------------------------------------------------------------------ *)
(* Comparing and finding *)

fun same_go {n:nat}{i:nat | i <= n} .<n - i>. (left: Int, right: Int, pa: Int, len: int n, i: int i): bool =
  if i >= len then true
  else if pget(s_start(left) + i) = pget(s_start(right) + i) then same_go(left, right, pa, len, i + 1)
  else false

#pub fn s_eq (left: Int, right: Int): bool

implement s_eq (left, right) = let
  val len = s_len(left)
in
  if len <> s_len(right) then false
  else same_go(left, right, 0, len, 0)
end

fun starts_go {n:nat}{i:nat | i <= n} .<n - i>. (text: Int, pos: Int, pat: Int, len: int n, i: int i): bool =
  if i >= len then true
  else if pget(s_start(text) + pos + i) = pget(s_start(pat) + i) then starts_go(text, pos, pat, len, i + 1)
  else false

(* Whether text from the position p starts with the text pat *)
#pub fn s_starts (text: Int, pos: Int, pat: Int): bool

implement s_starts (text, pos, pat) = let
  val len = s_len(pat)
in
  if pos < 0 then false
  else if pos + len > s_len(text) then false
  else starts_go(text, pos, pat, len, 0)
end

fun lit_match {n:nat}{i:nat | i <= n} .<n - i>.
  (text: Int, pos: Int, lit: string n, len: int n, i: int i): bool =
  if i >= len then true
  else if at(text, pos + i) = char2int0(string_get_at(lit, i)) then lit_match(text, pos, lit, len, i + 1)
  else false

(* Whether text from the position p starts with the literal *)
#pub fn s_starts_lit {n:nat} (text: Int, pos: Int, lit: string n): bool

implement s_starts_lit (text, pos, lit) =
  if pos < 0 then false
  else if pos + lit_len(lit) > s_len(text) then false
  else lit_match(text, pos, lit, lit_len(lit), 0)

#pub fn s_eq_lit {n:nat} (text: Int, lit: string n): bool

implement s_eq_lit (text, lit) =
  if s_len(text) <> lit_len(lit) then false else lit_match(text, 0, lit, lit_len(lit), 0)

fun find_go {f:nat} .<f>. (fuel: int f, text: Int, pat: Int, pos: Int, last: Int): Int =
  if fuel <= 0 then 0 - 1
  else if pos > last then 0 - 1
  else if s_starts(text, pos, pat) then pos
  else find_go(fuel - 1, text, pat, pos + 1, last)

(* The first position at or after from where text has pat, or -1 *)
#pub fn s_find (text: Int, pat: Int, from: Int): Int

implement s_find (text, pat, from) = let
  val len = s_len(text)
  val p0 = (if from < 0 then 0 else from): Int
in find_go(len + 1, text, pat, p0, len - s_len(pat)) end

fun find_lit_go {f:nat}{m:nat} .<f>. (fuel: int f, text: Int, lit: string m, pos: Int, last: Int): Int =
  if fuel <= 0 then 0 - 1
  else if pos > last then 0 - 1
  else if s_starts_lit(text, pos, lit) then pos
  else find_lit_go(fuel - 1, text, lit, pos + 1, last)

#pub fn s_find_lit {n:nat} (text: Int, lit: string n, from: Int): Int

implement s_find_lit (text, lit, from) = let
  val len = s_len(text)
  val p0 = (if from < 0 then 0 else from): Int
in find_lit_go(len + 1, text, lit, p0, len - lit_len(lit)) end

fun count_go {f:nat} .<f>. (fuel: int f, text: Int, pat: Int, len: Int, pos: Int, found: Int): Int =
  if fuel <= 0 then found
  else if pos < 0 then found
  else count_go(fuel - 1, text, pat, len, s_find(text, pat, pos + len), found + 1)

(* How many times pat occurs in text, not overlapping *)
#pub fn s_count (text: Int, pat: Int): Int

implement s_count (text, pat) = let
  val len = s_len(pat)
in if len <= 0 then 0 else count_go(s_len(text) + 1, text, pat, len, s_find(text, pat, 0), 0) end

fun replace_go {f:nat} .<f>. (fuel: int f, text: Int, old: Int, new: Int, len: Int, from: Int, pos: Int, cursor: Int): Int =
  if fuel <= 0 then cursor
  else if pos < 0 then put_text(cursor, s_sub(text, from, s_len(text)))
  else let
    val q1 = put_text(put_text(cursor, s_sub(text, from, pos)), new)
  in replace_go(fuel - 1, text, old, new, len, pos + len, s_find(text, old, pos + len), q1) end

(* text with each occurrence of old, from the left and not overlapping, replaced by new *)
#pub fn s_replace (text: Int, old: Int, new: Int): Int

implement s_replace (text, old, new) = let
  val len = s_len(old)
  val start = !g_top
  val p0 = (if len > 0 then s_find(text, old, 0) else 0 - 1): Int
  val cursor = replace_go(s_len(text) + 1, text, old, new, len, 0, p0, start)
  val () = (!g_top := cursor)
in s_new(start, cursor - start) end

(* ------------------------------------------------------------------ *)
(* Characters *)

#pub fn is_word (byte: Int): bool

implement is_word (byte) =
  (byte >= 48 && byte <= 57) || (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122) || byte = 95 || byte >= 128

(* Python's whitespace of a line *)
#pub fn is_space (byte: Int): bool

implement is_space (byte) = byte = 32 || (byte >= 9 && byte <= 13)

#pub fn is_start (byte: Int): bool

implement is_start (byte) = (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122) || byte = 95

#pub fn is_digit (byte: Int): bool

implement is_digit (byte) = byte >= 48 && byte <= 57

fun blank_go {n:nat}{i:nat | i <= n} .<n - i>. (text: Int, len: int n, i: int i): bool =
  if i >= len then true
  else if is_space(at(text, i)) then blank_go(text, len, i + 1)
  else false

(* Whether text has nothing but whitespace *)
#pub fn s_blank (text: Int): bool

implement s_blank (text) = blank_go(text, s_len(text), 0)

fun skip_front {n:nat}{i:nat | i <= n} .<n - i>. (text: Int, len: int n, i: int i): [r:nat | i <= r; r <= n] int r =
  if i >= len then i
  else if is_space(at(text, i)) then skip_front(text, len, i + 1)
  else i

fun skip_back {a:nat}{b:nat | a <= b} .<b - a>. (text: Int, low: int a, high: int b): Int =
  if high <= low then high
  else if is_space(at(text, high - 1)) then skip_back(text, low, high - 1)
  else high

(* text without the whitespace at its ends *)
#pub fn s_trim (text: Int): Int

implement s_trim (text) = let
  val len = s_len(text)
  val front = skip_front(text, len, 0)
in s_sub(text, front, skip_back(text, front, len)) end

fun join_go {f:nat} .<f>. (fuel: int f, sep: Int, rest: Int, first: bool, cursor: Int): Int =
  if fuel <= 0 then cursor
  else if rest < 0 then cursor
  else let
    val q1 = (if first then cursor else put_text(cursor, sep)): Int
    val q2 = put_text(q1, l_head(rest))
  in join_go(fuel - 1, sep, l_tail(rest), false, q2) end

(* The texts of a list, with sep between them, as one *)
#pub fn s_join (sep: Int, items: Int): Int

implement s_join (sep, items) = let
  val start = !g_top
  val cursor = join_go(262144, sep, items, true, start)
  val () = (!g_top := cursor)
in s_new(start, cursor - start) end

(* The texts of a list as one *)
#pub fn s_concat (items: Int): Int

implement s_concat (items) = s_join(s_new(0, 0), items)

fun has_go {f:nat} .<f>. (fuel: int f, rest: Int, text: Int): bool =
  if fuel <= 0 then false
  else if rest < 0 then false
  else if s_eq(l_head(rest), text) then true
  else has_go(fuel - 1, l_tail(rest), text)

(* Whether a text equal to text is in the list *)
#pub fn l_has (items: Int, text: Int): bool

implement l_has (items, text) = has_go(262144, items, text)

fun print_go {n:nat}{i:nat | i <= n} .<n - i>. (text: Int, len: int n, i: int i): void =
  if i >= len then ()
  else let
    val () = print_char(int2char0(at(text, i)))
  in print_go(text, len, i + 1) end

(* Printing *)
#pub fn s_print (text: Int): void

implement s_print (text) = print_go(text, s_len(text), 0)

(* ------------------------------------------------------------------ *)
(* The names a generator has written, kept across the marks: one text, a name and a newline each *)

val g_reg = arrayref_make_elt<Int>(i2sz(1048576), 0)
val g_reglen = ref<Int>(0)

fn rget (i: Int): Int = if i < 0 then 0 else if i >= 1048576 then 0 else g_reg[i]

fn rset (i: Int, value: Int): void = if i < 0 then () else if i >= 1048576 then () else g_reg[i] := value

#pub fn reg_clear (): void

implement reg_clear () = !g_reglen := 0

fun reg_put {n:nat}{i:nat | i <= n} .<n - i>. (text: Int, len: int n, i: int i, at0: Int): void =
  if i >= len then ()
  else let
    val () = rset(at0 + i, at(text, i))
  in reg_put(text, len, i + 1, at0) end

#pub fn reg_add (text: Int): void

implement reg_add (text) = let
  val len = s_len(text)
  val at0 = !g_reglen
in
  if at0 < 0 then ()
  else if at0 + len + 1 > 1048576 then fatal("the names are too many")
  else let
    val () = reg_put(text, len, 0, at0)
    val () = rset(at0 + len, 10)
  in !g_reglen := at0 + len + 1 end
end

fun reg_same {n:nat}{i:nat | i <= n} .<n - i>. (text: Int, len: int n, i: int i, pos: Int): bool =
  if i >= len then true
  else if rget(pos + i) = at(text, i) then reg_same(text, len, i + 1, pos)
  else false

fun reg_end {f:nat} .<f>. (fuel: int f, line_end: Int, total: Int): Int =
  if fuel <= 0 then line_end
  else if line_end >= total then line_end
  else if rget(line_end) = 10 then line_end
  else reg_end(fuel - 1, line_end + 1, total)

fun reg_scan {f:nat} .<f>. (fuel: int f, text: Int, len: Int, pos: Int, total: Int): bool =
  if fuel <= 0 then false
  else if pos >= total then false
  else let
    val line_end = reg_end(1048576, pos, total)
  in
    if line_end - pos = len then
      (if reg_same(text, s_len(text), 0, pos) then true else reg_scan(fuel - 1, text, len, line_end + 1, total))
    else reg_scan(fuel - 1, text, len, line_end + 1, total)
  end

#pub fn reg_has (text: Int): bool

implement reg_has (text) = reg_scan(1048576, text, s_len(text), 0, !g_reglen)

fun lower_go {f:nat} .<f>. (fuel: int f, text: Int, i: Int, len: Int, cursor: Int): void =
  if fuel <= 0 then ()
  else if i >= len then ()
  else let
    val byte = at(text, i)
    val () = pset(cursor + i, (if byte >= 65 && byte <= 90 then byte + 32 else byte): Int)
  in lower_go(fuel - 1, text, i + 1, len, cursor) end

(* text with its ASCII capitals in lower case *)
#pub fn s_lower (text: Int): Int

implement s_lower (text) = let
  val start = !g_top
  val len = s_len(text)
  val () = lower_go(16777216, text, 0, len, start)
  val () = (!g_top := start + len)
in s_new(start, len) end
