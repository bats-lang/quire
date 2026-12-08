(* text: the strings and sequences of the solver fixture generators (keyword: solver fixtures).

   A text is an Int, the handle of a window (start, length) into one pool of bytes. A generator takes
   a mark, makes what it needs above it, and releases the mark, so the pool and the windows are a stack
   and nothing is freed one by one. Every read and write of the pool and the windows is through a
   function here that answers 0 or does nothing outside them, and says so when it was asked
   (the pool is full: `fatal`). A position, a length, a handle is an Int (the index of an array is
   an int the solver knows); a byte is an int.

   A sequence is the prelude's linear list_vt, its end a constructor, consumed by the function that takes it
   (a copy is made where one is read twice); what a search may not find is the result package's option,
   `none` when it finds none. *)

#include "share/atspre_staload.hats"

#use result as R

(* The sizes are the literals of the arrayrefs' types: 16 MiB of bytes in the pool, 262144 windows *)
val g_pool = arrayref_make_elt<Int>(i2sz(16777216), 0)
val g_top = ref<Int>(0)
val g_start = arrayref_make_elt<Int>(i2sz(262144), 0)
val g_length = arrayref_make_elt<Int>(i2sz(262144), 0)
val g_text_count = ref<Int>(0)
val g_marks = arrayref_make_elt<Int>(i2sz(512), 0)
val g_mark_count = ref<Int>(0)
val g_failed = ref<bool>(false)

(* A sequence of texts, of blocks, of numbers: Ints *)
#pub vtypedef ints = [n:nat] list_vt(Int, n)

(* ------------------------------------------------------------------ *)
(* The pool, the windows *)

#pub fn failed (): bool

implement failed () = !g_failed

#pub fn fatal {n:nat} (what: string n): void

implement fatal (what) = let
  val () = (if !g_failed then () else println! ("error: ", what))
in !g_failed := true end

(* A byte (an int of the C world) as an Int: its eight bits, one test each *)
#pub fn modulo (number: Int, modulus: Int): Int

implement modulo (number, modulus) = if modulus <= 0 then 0 else number - (number / modulus) * modulus

fn bit (on: bool, weight: Int): Int = if on then weight else 0

fn byte_as_int (byte: int): Int = let
  val bit7 = bit((byte / 128) % 2 = 1, 128)
  val bit6 = bit((byte / 64) % 2 = 1, 64)
  val bit5 = bit((byte / 32) % 2 = 1, 32)
  val bit4 = bit((byte / 16) % 2 = 1, 16)
  val bit3 = bit((byte / 8) % 2 = 1, 8)
  val bit2 = bit((byte / 4) % 2 = 1, 4)
  val bit1 = bit((byte / 2) % 2 = 1, 2)
  val bit0 = bit(byte % 2 = 1, 1)
in bit7 + bit6 + bit5 + bit4 + bit3 + bit2 + bit1 + bit0 end

(* A number under 2^26 (an ATS int of the C world) as an Int, its bits one test each *)
#pub fn int_of_ats_int (number: int): Int

implement int_of_ats_int (number) = let
  val bit0 = bit((number / 1) % 2 = 1, 1)
  val bit1 = bit((number / 2) % 2 = 1, 2)
  val bit2 = bit((number / 4) % 2 = 1, 4)
  val bit3 = bit((number / 8) % 2 = 1, 8)
  val bit4 = bit((number / 16) % 2 = 1, 16)
  val bit5 = bit((number / 32) % 2 = 1, 32)
  val bit6 = bit((number / 64) % 2 = 1, 64)
  val bit7 = bit((number / 128) % 2 = 1, 128)
  val bit8 = bit((number / 256) % 2 = 1, 256)
  val bit9 = bit((number / 512) % 2 = 1, 512)
  val bit10 = bit((number / 1024) % 2 = 1, 1024)
  val bit11 = bit((number / 2048) % 2 = 1, 2048)
  val bit12 = bit((number / 4096) % 2 = 1, 4096)
  val bit13 = bit((number / 8192) % 2 = 1, 8192)
  val bit14 = bit((number / 16384) % 2 = 1, 16384)
  val bit15 = bit((number / 32768) % 2 = 1, 32768)
  val bit16 = bit((number / 65536) % 2 = 1, 65536)
  val bit17 = bit((number / 131072) % 2 = 1, 131072)
  val bit18 = bit((number / 262144) % 2 = 1, 262144)
  val bit19 = bit((number / 524288) % 2 = 1, 524288)
  val bit20 = bit((number / 1048576) % 2 = 1, 1048576)
  val bit21 = bit((number / 2097152) % 2 = 1, 2097152)
  val bit22 = bit((number / 4194304) % 2 = 1, 4194304)
  val bit23 = bit((number / 8388608) % 2 = 1, 8388608)
  val bit24 = bit((number / 16777216) % 2 = 1, 16777216)
  val bit25 = bit((number / 33554432) % 2 = 1, 33554432)
in bit0 + bit1 + bit2 + bit3 + bit4 + bit5 + bit6 + bit7 + bit8 + bit9 + bit10 + bit11 + bit12 + bit13 + bit14 + bit15 + bit16 + bit17 + bit18 + bit19 + bit20 + bit21 + bit22 + bit23 + bit24 + bit25 end


#pub fn pool_get (i: Int): Int

implement pool_get (i) =
  if i < 0 then 0
  else if i >= 16777216 then 0
  else g_pool[i]

#pub fn pool_set (i: Int, byte: int): void

implement pool_set (i, byte) =
  if i < 0 then ()
  else if i >= 16777216 then fatal("the text pool is full")
  else g_pool[i] := byte_as_int(byte)

#pub fn pool_top (): Int

implement pool_top () = !g_top

#pub fn pool_trim (top: Int): void

implement pool_trim (top) = !g_top := top

(* A window of the pool *)
#pub fn text_new (start: Int, len: Int): Int

implement text_new (start, len) = let
  val slot = !g_text_count
in
  if slot < 0 then 0
  else if slot >= 262144 then let val () = fatal("the table of texts is full") in 0 end
  else let
    val () = g_start[slot] := start
    val () = g_length[slot] := len
    val () = (!g_text_count := slot + 1)
  in slot end
end

#pub fn text_start (text: Int): Int

implement text_start (text) =
  if text < 0 then 0
  else if text >= 262144 then 0
  else g_start[text]

#pub fn text_length (text: Int): [n:nat] int n

implement text_length (text) =
  if text < 0 then 0
  else if text >= 262144 then 0
  else let val len = g_length[text] in if len < 0 then 0 else len end

(* The byte i of text, 0 outside it *)
#pub fn at (text: Int, i: Int): Int

implement at (text, i) =
  if i < 0 then 0
  else if i >= text_length(text) then 0
  else pool_get(text_start(text) + i)

(* The marks of the stack of the pool: a mark is what to give back *)
#pub fn mark_push (): void

implement mark_push () = let
  val depth = !g_mark_count
in
  if depth < 0 then ()
  else if depth >= 256 then fatal("more than 256 marks")
  else let
    val () = g_marks[2 * depth] := !g_top
    val () = g_marks[2 * depth + 1] := !g_text_count
  in !g_mark_count := depth + 1 end
end

#pub fn mark_pop (): void

implement mark_pop () = let
  val depth = !g_mark_count
in
  if depth <= 0 then fatal("no mark to release")
  else if depth > 256 then ()
  else let
    val () = (!g_top := g_marks[2 * (depth - 1)])
    val () = (!g_text_count := g_marks[2 * (depth - 1) + 1])
  in !g_mark_count := depth - 1 end
end

(* ------------------------------------------------------------------ *)
(* Making texts *)

(* The bytes of source written at destination, the position after them *)
fun put_go {n:nat}{i:nat | i <= n} .<n - i>. (destination: Int, source: Int, len: int n, i: int i): void =
  if i >= len then ()
  else let
    val () = pool_set(destination + i, pool_get(source + i))
  in put_go(destination, source, len, i + 1) end

fn put_text (destination: Int, text: Int): Int = let
  val len = text_length(text)
  val () = put_go(destination, text_start(text), len, 0)
in destination + len end

fun put_literal {n:nat}{i:nat | i <= n} .<n - i>.
  (literal: string n, len: int n, i: int i, destination: Int): void =
  if i >= len then ()
  else let
    val () = pool_set(destination + i, char2int0(string_get_at(literal, i)))
  in put_literal(literal, len, i + 1, destination) end

fn literal_length {n:nat} (literal: string n): int n = g1u2i(string1_length(literal))

#pub fn literal_size {n:nat} (literal: string n): int n

implement literal_size (literal) = literal_length(literal)

(* A text of the bytes of the literal *)
#pub fn text_literal {n:nat} (literal: string n): Int

implement text_literal (literal) = let
  val len = literal_length(literal)
  val start = !g_top
  val () = put_literal(literal, len, 0, start)
  val () = (!g_top := start + len)
in text_new(start, len) end

(* The text text[from, to) as Python slices it: from and to are held to [0, len] *)
#pub fn text_sub (text: Int, from: Int, to: Int): Int

implement text_sub (text, from, to) = let
  val len = text_length(text)
  val first = (if from < 0 then 0 else if from > len then len else from): Int
  val last = (if to < first then first else if to > len then len else to): Int
in text_new(text_start(text) + first, last - first) end

#pub fn text_concat2 (part1: Int, part2: Int): Int

implement text_concat2 (part1, part2) = let
  val start = !g_top
  val cursor = put_text(put_text(start, part1), part2)
  val () = (!g_top := cursor)
in text_new(start, cursor - start) end

#pub fn text_concat3 (part1: Int, part2: Int, part3: Int): Int

implement text_concat3 (part1, part2, part3) = let
  val start = !g_top
  val cursor = put_text(put_text(put_text(start, part1), part2), part3)
  val () = (!g_top := cursor)
in text_new(start, cursor - start) end

#pub fn text_concat4 (part1: Int, part2: Int, part3: Int, part4: Int): Int

implement text_concat4 (part1, part2, part3, part4) = let
  val start = !g_top
  val cursor = put_text(put_text(put_text(put_text(start, part1), part2), part3), part4)
  val () = (!g_top := cursor)
in text_new(start, cursor - start) end

#pub fn text_concat5 (part1: Int, part2: Int, part3: Int, part4: Int, part5: Int): Int

implement text_concat5 (part1, part2, part3, part4, part5) = let
  val start = !g_top
  val cursor = put_text(put_text(put_text(put_text(put_text(start, part1), part2), part3), part4), part5)
  val () = (!g_top := cursor)
in text_new(start, cursor - start) end

#pub fn text_concat6 (part1: Int, part2: Int, part3: Int, part4: Int, part5: Int, part6: Int): Int

implement text_concat6 (part1, part2, part3, part4, part5, part6) = let
  val start = !g_top
  val cursor = put_text(put_text(put_text(put_text(put_text(put_text(start, part1), part2), part3), part4), part5), part6)
  val () = (!g_top := cursor)
in text_new(start, cursor - start) end

fun count_digits {fuel:nat} .<fuel>. (fuel: int fuel, number: Int, count: Int): Int =
  if fuel <= 0 then count
  else if number <= 0 then count
  else count_digits(fuel - 1, number / 10, count + 1)

fun write_digits {fuel:nat} .<fuel>. (fuel: int fuel, number: Int, i: Int, low: Int, start: Int): void =
  if fuel <= 0 then ()
  else if i < low then ()
  else let
    val () = pool_set(start + i, 48 + number % 10)
  in write_digits(fuel - 1, number / 10, i - 1, low, start) end

(* The decimal digits of number, with a minus sign when it is negative *)
#pub fn text_of_int (number: Int): Int

implement text_of_int (number) = let
  val start = !g_top
  val negative = (number < 0): bool
  val magnitude = (if negative then 0 - number else number): Int
  val counted = count_digits(24, magnitude, 0)
  val digits = (if counted = 0 then 1 else counted): Int
  val width = (if negative then digits + 1 else digits): Int
  val () = (if negative then pool_set(start, 45) else ())
  val low = (if negative then 1 else 0): Int
  val () = write_digits(24, magnitude, width - 1, low, start)
  val () = (!g_top := start + width)
in text_new(start, width) end

fun hex_go {fuel:nat} .<fuel>. (fuel: int fuel, number: Int, i: Int, start: Int): void =
  if fuel <= 0 then ()
  else if i < 0 then ()
  else let
    val digit = number - (number / 16) * 16
    val byte = (if digit < 10 then 48 + digit else 87 + digit): Int
    val () = pool_set(start + i, byte)
  in hex_go(fuel - 1, number / 16, i - 1, start) end

(* The lowercase hexadecimal digits of number >= 0, at least width of them, zeros in front *)
#pub fn text_hex (number: Int, width: Int): Int

implement text_hex (number, width) = let
  val start = !g_top
  val digits = (if width < 1 then 1 else if width > 16 then 16 else width): Int
  val () = hex_go(16, number, digits - 1, start)
  val () = (!g_top := start + digits)
in text_new(start, digits) end

(* ------------------------------------------------------------------ *)
(* Comparing and finding *)

fun same_go {n:nat}{i:nat | i <= n} .<n - i>. (left: Int, right: Int, len: int n, i: int i): bool =
  if i >= len then true
  else if pool_get(text_start(left) + i) = pool_get(text_start(right) + i) then same_go(left, right, len, i + 1)
  else false

#pub fn text_eq (left: Int, right: Int): bool

implement text_eq (left, right) = let
  val len = text_length(left)
in
  if len <> text_length(right) then false
  else same_go(left, right, len, 0)
end

fun starts_go {n:nat}{i:nat | i <= n} .<n - i>. (text: Int, position: Int, pattern: Int, len: int n, i: int i): bool =
  if i >= len then true
  else if pool_get(text_start(text) + position + i) = pool_get(text_start(pattern) + i) then starts_go(text, position, pattern, len, i + 1)
  else false

(* Whether text from the position position starts with the text pattern *)
#pub fn text_starts (text: Int, position: Int, pattern: Int): bool

implement text_starts (text, position, pattern) = let
  val len = text_length(pattern)
in
  if position < 0 then false
  else if position + len > text_length(text) then false
  else starts_go(text, position, pattern, len, 0)
end

fun literal_match {n:nat}{i:nat | i <= n} .<n - i>.
  (text: Int, position: Int, literal: string n, len: int n, i: int i): bool =
  if i >= len then true
  else if at(text, position + i) = char2int0(string_get_at(literal, i)) then literal_match(text, position, literal, len, i + 1)
  else false

(* Whether text from the position position starts with the literal *)
#pub fn text_starts_literal {n:nat} (text: Int, position: Int, literal: string n): bool

implement text_starts_literal (text, position, literal) =
  if position < 0 then false
  else if position + literal_length(literal) > text_length(text) then false
  else literal_match(text, position, literal, literal_length(literal), 0)

#pub fn text_eq_literal {n:nat} (text: Int, literal: string n): bool

implement text_eq_literal (text, literal) =
  if text_length(text) <> literal_length(literal) then false else literal_match(text, 0, literal, literal_length(literal), 0)

fun find_go {fuel:nat} .<fuel>. (fuel: int fuel, text: Int, pattern: Int, position: Int, last: Int): $R.option(Int) =
  if fuel <= 0 then $R.none()
  else if position > last then $R.none()
  else if text_starts(text, position, pattern) then $R.some(position)
  else find_go(fuel - 1, text, pattern, position + 1, last)

(* The first position at or after from where text has pattern, if there is one *)
#pub fn text_find (text: Int, pattern: Int, from: Int): $R.option(Int)

implement text_find (text, pattern, from) = let
  val len = text_length(text)
  val first = (if from < 0 then 0 else from): Int
in find_go(len + 1, text, pattern, first, len - text_length(pattern)) end

fun find_literal_go {fuel:nat}{n:nat} .<fuel>. (fuel: int fuel, text: Int, literal: string n, position: Int, last: Int): $R.option(Int) =
  if fuel <= 0 then $R.none()
  else if position > last then $R.none()
  else if text_starts_literal(text, position, literal) then $R.some(position)
  else find_literal_go(fuel - 1, text, literal, position + 1, last)

#pub fn text_find_literal {n:nat} (text: Int, literal: string n, from: Int): $R.option(Int)

implement text_find_literal (text, literal, from) = let
  val len = text_length(text)
  val first = (if from < 0 then 0 else from): Int
in find_literal_go(len + 1, text, literal, first, len - literal_length(literal)) end

fun count_go {fuel:nat} .<fuel>. (fuel: int fuel, text: Int, pattern: Int, len: Int, found: $R.option(Int), count: Int): Int =
  if fuel <= 0 then let val () = $R.option_discard<Int>(found) in count end
  else
    (case+ found of
    | ~$R.none() => count
    | ~$R.some(position) => count_go(fuel - 1, text, pattern, len, text_find(text, pattern, position + len), count + 1))

(* How many times pattern occurs in text, not overlapping *)
#pub fn text_count (text: Int, pattern: Int): Int

implement text_count (text, pattern) = let
  val len = text_length(pattern)
in if len <= 0 then 0 else count_go(text_length(text) + 1, text, pattern, len, text_find(text, pattern, 0), 0) end

fun replace_go {fuel:nat} .<fuel>. (fuel: int fuel, text: Int, old: Int, new: Int, len: Int, from: Int, found: $R.option(Int), cursor: Int): Int =
  if fuel <= 0 then let val () = $R.option_discard<Int>(found) in cursor end
  else
    (case+ found of
    | ~$R.none() => put_text(cursor, text_sub(text, from, text_length(text)))
    | ~$R.some(position) => let
        val next = put_text(put_text(cursor, text_sub(text, from, position)), new)
      in replace_go(fuel - 1, text, old, new, len, position + len, text_find(text, old, position + len), next) end)

(* text with each occurrence of old, from the left and not overlapping, replaced by new *)
#pub fn text_replace (text: Int, old: Int, new: Int): Int

implement text_replace (text, old, new) = let
  val len = text_length(old)
  val start = !g_top
  val first = (if len > 0 then text_find(text, old, 0) else $R.none()): $R.option(Int)
  val cursor = replace_go(text_length(text) + 1, text, old, new, len, 0, first, start)
  val () = (!g_top := cursor)
in text_new(start, cursor - start) end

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
#pub fn text_blank (text: Int): bool

implement text_blank (text) = blank_go(text, text_length(text), 0)

fun skip_front {n:nat}{i:nat | i <= n} .<n - i>. (text: Int, len: int n, i: int i): [stop:nat | i <= stop; stop <= n] int stop =
  if i >= len then i
  else if is_space(at(text, i)) then skip_front(text, len, i + 1)
  else i

fun skip_back {low:nat}{high:nat | low <= high} .<high - low>. (text: Int, low: int low, high: int high): Int =
  if high <= low then high
  else if is_space(at(text, high - 1)) then skip_back(text, low, high - 1)
  else high

(* text without the whitespace at its ends *)
#pub fn text_trim (text: Int): Int

implement text_trim (text) = let
  val len = text_length(text)
  val front = skip_front(text, len, 0)
in text_sub(text, front, skip_back(text, front, len)) end

fun join_go {fuel:nat} .<fuel>. (fuel: int fuel, separator: Int, rest: ints, first: bool, cursor: Int): Int =
  if fuel <= 0 then let val () = list_vt_free<Int>(rest) in cursor end
  else
    (case+ rest of
    | ~list_vt_nil() => cursor
    | ~list_vt_cons(part, more) => let
        val after_separator = (if first then cursor else put_text(cursor, separator)): Int
        val after_part = put_text(after_separator, part)
      in join_go(fuel - 1, separator, more, false, after_part) end)

(* The texts of a sequence, with separator between them, as one; the sequence is consumed *)
#pub fn text_join (separator: Int, parts: ints): Int

implement text_join (separator, parts) = let
  val start = !g_top
  val cursor = join_go(262144, separator, parts, true, start)
  val () = (!g_top := cursor)
in text_new(start, cursor - start) end

(* The texts of a sequence as one; the sequence is consumed *)
#pub fn text_concat_all (parts: ints): Int

implement text_concat_all (parts) = text_join(text_new(0, 0), parts)

fun print_go {n:nat}{i:nat | i <= n} .<n - i>. (text: Int, len: int n, i: int i): void =
  if i >= len then ()
  else let
    val () = print_char(int2char0(at(text, i)))
  in print_go(text, len, i + 1) end

#pub fn text_print (text: Int): void

implement text_print (text) = print_go(text, text_length(text), 0)

(* Says the message once, as fatal does a string, and fails *)
#pub fn fatal_text (message: Int): void

implement fatal_text (message) = let
  val () = (if !g_failed then () else let val () = print!("error: ") val () = text_print(message) in println! () end)
in !g_failed := true end

(* ------------------------------------------------------------------ *)
(* The names a generator has written, kept across the marks: one text, a name and a newline each *)

val g_registry = arrayref_make_elt<Int>(i2sz(1048576), 0)
val g_registry_length = ref<Int>(0)

fn registry_get (i: Int): Int = if i < 0 then 0 else if i >= 1048576 then 0 else g_registry[i]

fn registry_set (i: Int, value: Int): void = if i < 0 then () else if i >= 1048576 then () else g_registry[i] := value

#pub fn registry_clear (): void

implement registry_clear () = !g_registry_length := 0

fun registry_put {n:nat}{i:nat | i <= n} .<n - i>. (text: Int, len: int n, i: int i, first: Int): void =
  if i >= len then ()
  else let
    val () = registry_set(first + i, at(text, i))
  in registry_put(text, len, i + 1, first) end

#pub fn registry_add (text: Int): void

implement registry_add (text) = let
  val len = text_length(text)
  val first = !g_registry_length
in
  if first < 0 then ()
  else if first + len + 1 > 1048576 then fatal("the names are too many")
  else let
    val () = registry_put(text, len, 0, first)
    val () = registry_set(first + len, 10)
  in !g_registry_length := first + len + 1 end
end

fun registry_same {n:nat}{i:nat | i <= n} .<n - i>. (text: Int, len: int n, i: int i, position: Int): bool =
  if i >= len then true
  else if registry_get(position + i) = at(text, i) then registry_same(text, len, i + 1, position)
  else false

fun registry_line_end {fuel:nat} .<fuel>. (fuel: int fuel, line_end: Int, total: Int): Int =
  if fuel <= 0 then line_end
  else if line_end >= total then line_end
  else if registry_get(line_end) = 10 then line_end
  else registry_line_end(fuel - 1, line_end + 1, total)

fun registry_scan {fuel:nat} .<fuel>. (fuel: int fuel, text: Int, len: Int, position: Int, total: Int): bool =
  if fuel <= 0 then false
  else if position >= total then false
  else let
    val line_end = registry_line_end(1048576, position, total)
  in
    if line_end - position = len then
      (if registry_same(text, text_length(text), 0, position) then true else registry_scan(fuel - 1, text, len, line_end + 1, total))
    else registry_scan(fuel - 1, text, len, line_end + 1, total)
  end

#pub fn registry_has (text: Int): bool

implement registry_has (text) = registry_scan(1048576, text, text_length(text), 0, !g_registry_length)

fun lower_go {fuel:nat} .<fuel>. (fuel: int fuel, text: Int, i: Int, len: Int, cursor: Int): void =
  if fuel <= 0 then ()
  else if i >= len then ()
  else let
    val byte = at(text, i)
    val () = pool_set(cursor + i, (if byte >= 65 && byte <= 90 then byte + 32 else byte): Int)
  in lower_go(fuel - 1, text, i + 1, len, cursor) end

(* text with its ASCII capitals in lower case *)
#pub fn text_lower (text: Int): Int

implement text_lower (text) = let
  val start = !g_top
  val len = text_length(text)
  val () = lower_go(16777216, text, 0, len, start)
  val () = (!g_top := start + len)
in text_new(start, len) end
