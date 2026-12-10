(* random: Python's random.Random(seed) for a seed of one 32-bit word, bit for bit (keyword: solver fixtures).

   The generators of the reading ruler's fixtures drew their colours from random.Random(594) and
   random.Random(566); the fixtures are committed, so the draws are the same here: MT19937 seeded
   as Python seeds an int (init_by_array of the number's 32-bit words), getrandbits(k) as the top k
   bits of a word, randrange(n) as _randbelow (k = bit_length(n) bits, drawn again while not under n). *)

#include "share/atspre_staload.hats"

staload "text.sats"

val g_twister = arrayref_make_elt<uint>(i2sz(624), 0u)
val g_twister_index = ref<Int>(624)

fn twister_get (i: Int): uint =
  if i < 0 then 0u
  else if i >= 624 then 0u
  else g_twister[i]

fn twister_set (i: Int, word: uint): void =
  if i < 0 then ()
  else if i >= 624 then ()
  else g_twister[i] := word

fn word_xor (left: uint, right: uint): uint = left lxor right
fn word_and (left: uint, right: uint): uint = left land right
fn word_or (left: uint, right: uint): uint = left lor right
fn word_shift_right (word: uint, shift: Int): uint = if shift < 0 then word else g0uint_lsr(word, shift)
fn word_shift_left (word: uint, shift: Int): uint = if shift < 0 then word else g0uint_lsl(word, shift)

fn mix (word: uint): uint = word_xor(word, word_shift_right(word, 30))

fn wrap (i: Int): Int = if i >= 624 then i - 624 else i

fn word_of_int (i: Int): uint = g0int2uint_int_uint(i)

fun initialise_go {fuel:nat} .<fuel>. (fuel: int fuel, i: Int): void =
  if fuel <= 0 then ()
  else let
    val () = twister_set(i, 1812433253u * mix(twister_get(i - 1)) + word_of_int(i))
  in initialise_go(fuel - 1, i + 1) end

(* Python's init_by_array, the key being one word: the first pass over 624 steps, the second over 623 *)
fun array_go {fuel:nat} .<fuel>. (fuel: int fuel, i: Int, j: Int, key: uint): Int =
  if fuel <= 0 then i
  else let
    val () = twister_set(i, word_xor(twister_get(i), mix(twister_get(i - 1)) * 1664525u) + key + word_of_int(j))
    val next_slot = i + 1
    val wrapped_slot = (if next_slot >= 624 then (let val () = twister_set(0, twister_get(623)) in 1 end) else next_slot): Int
    val next_key = (if j + 1 >= 1 then 0 else j + 1): Int
  in array_go(fuel - 1, wrapped_slot, next_key, key) end

fun array_back {fuel:nat} .<fuel>. (fuel: int fuel, i: Int): void =
  if fuel <= 0 then ()
  else let
    val () = twister_set(i, word_xor(twister_get(i), mix(twister_get(i - 1)) * 1566083941u) - word_of_int(i))
    val next_slot = i + 1
    val wrapped_slot = (if next_slot >= 624 then (let val () = twister_set(0, twister_get(623)) in 1 end) else next_slot): Int
  in array_back(fuel - 1, wrapped_slot) end

(* random.Random(seed) *)
#pub fn random_seed (seed: int): void

implement random_seed (seed) = let
  val () = twister_set(0, 19650218u)
  val () = initialise_go(623, 1)
  val i = array_go(624, 1, 0, g0int2uint_int_uint(seed))
  val () = array_back(623, i)
  val () = twister_set(0, 2147483648u)
in !g_twister_index := 624 end

fun twist_go {fuel:nat} .<fuel>. (fuel: int fuel, slot: Int): void =
  if fuel <= 0 then ()
  else let
    val mixed = word_or(word_and(twister_get(slot), 2147483648u), word_and(twister_get(wrap(slot + 1)), 2147483647u))
    val half = word_shift_right(mixed, 1)
    val twist_mask = (if word_and(mixed, 1u) = 0u then 0u else 2567483615u): uint
    val () = twister_set(slot, word_xor(word_xor(twister_get(wrap(slot + 397)), half), twist_mask))
  in twist_go(fuel - 1, slot + 1) end

fn next_word (): uint = let
  val () = (if !g_twister_index >= 624 then (let val () = twist_go(624, 0) in !g_twister_index := 0 end) else ())
  val word0 = twister_get(!g_twister_index)
  val () = (!g_twister_index := !g_twister_index + 1)
  val word1 = word_xor(word0, word_shift_right(word0, 11))
  val word2 = word_xor(word1, word_and(word_shift_left(word1, 7), 2636928640u))
  val word3 = word_xor(word2, word_and(word_shift_left(word2, 15), 4022730752u))
in word_xor(word3, word_shift_right(word3, 18)) end

(* getrandbits(bits) for bits up to 31 *)
fn random_bits (bits: Int): int = g0uint2int_uint_int(word_shift_right(next_word(), 32 - bits))

fun bits_go {fuel:nat} .<fuel>. (fuel: int fuel, number: int, bits: Int): Int =
  if fuel <= 0 then bits
  else if number <= 0 then bits
  else bits_go(fuel - 1, number / 2, bits + 1)

fun below_go {fuel:nat} .<fuel>. (fuel: int fuel, bits: Int, limit: int): int = let
  val draw = random_bits(bits)
in
  if draw < limit then draw
  else if fuel <= 0 then draw
  else below_go(fuel - 1, bits, limit)
end

(* randrange(limit) for limit > 0, and choice over a sequence of limit: bits = bit_length(limit) bits, drawn again while not under limit *)
#pub fn random_below (limit: Int): Int

implement random_below (limit) = int_of_ats_int(below_go(100000, bits_go(40, limit, 0), limit))

(* random() < 0.5: it draws two words, and the number is under a half when the first word's top bit is 0 *)
#pub fn random_low_half (): bool

implement random_low_half () = let
  val first_word = next_word()
  val _ = next_word()
in first_word < 2147483648u end
