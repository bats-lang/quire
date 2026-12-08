(* random: Python's random.Random(seed) for a seed of one 32-bit word, bit for bit (keyword: solver fixtures).

   The generators of the reading ruler's fixtures drew their colours from random.Random(594) and
   random.Random(566); the fixtures are committed, so the draws are the same here: MT19937 seeded
   as Python seeds an int (init_by_array of the number's 32-bit words), getrandbits(k) as the top k
   bits of a word, randrange(n) as _randbelow (k = bit_length(n) bits, drawn again while not under n). *)

#include "share/atspre_staload.hats"

staload "text.sats"

val g_mt = arrayref_make_elt<uint>(i2sz(624), 0u)
val g_mti = ref<Int>(624)

fn mt_get (i: Int): uint =
  if i < 0 then 0u
  else if i >= 624 then 0u
  else g_mt[i]

fn mt_set (i: Int, word: uint): void =
  if i < 0 then ()
  else if i >= 624 then ()
  else g_mt[i] := word

fn w_xor (left: uint, right: uint): uint = left lxor right
fn w_and (left: uint, right: uint): uint = left land right
fn w_or (left: uint, right: uint): uint = left lor right
fn w_shr (word: uint, shift: Int): uint = if shift < 0 then word else g0uint_lsr(word, shift)
fn w_shl (word: uint, shift: Int): uint = if shift < 0 then word else g0uint_lsl(word, shift)

fn mix (word: uint): uint = w_xor(word, w_shr(word, 30))

fn wrap (i: Int): Int = if i >= 624 then i - 624 else i

fn to_u (i: Int): uint = g0int2uint_int_uint(i)

fun init_go {f:nat} .<f>. (fuel: int f, i: Int): void =
  if fuel <= 0 then ()
  else let
    val () = mt_set(i, 1812433253u * mix(mt_get(i - 1)) + to_u(i))
  in init_go(fuel - 1, i + 1) end

(* Python's init_by_array, the key being one word: the first pass over 624 steps, the second over 623 *)
fun array_go {f:nat} .<f>. (fuel: int f, i: Int, j: Int, key: uint): Int =
  if fuel <= 0 then i
  else let
    val () = mt_set(i, w_xor(mt_get(i), mix(mt_get(i - 1)) * 1664525u) + key + to_u(j))
    val i1 = i + 1
    val i2 = (if i1 >= 624 then (let val () = mt_set(0, mt_get(623)) in 1 end) else i1): Int
    val j1 = (if j + 1 >= 1 then 0 else j + 1): Int
  in array_go(fuel - 1, i2, j1, key) end

fun array_back {f:nat} .<f>. (fuel: int f, i: Int): void =
  if fuel <= 0 then ()
  else let
    val () = mt_set(i, w_xor(mt_get(i), mix(mt_get(i - 1)) * 1566083941u) - to_u(i))
    val i1 = i + 1
    val i2 = (if i1 >= 624 then (let val () = mt_set(0, mt_get(623)) in 1 end) else i1): Int
  in array_back(fuel - 1, i2) end

(* random.Random(seed) *)
#pub fn rand_seed (seed: int): void

implement rand_seed (seed) = let
  val () = mt_set(0, 19650218u)
  val () = init_go(623, 1)
  val i = array_go(624, 1, 0, g0int2uint_int_uint(seed))
  val () = array_back(623, i)
  val () = mt_set(0, 2147483648u)
in !g_mti := 624 end

fun twist_go {f:nat} .<f>. (fuel: int f, slot: Int): void =
  if fuel <= 0 then ()
  else let
    val mixed = w_or(w_and(mt_get(slot), 2147483648u), w_and(mt_get(wrap(slot + 1)), 2147483647u))
    val half = w_shr(mixed, 1)
    val mag = (if w_and(mixed, 1u) = 0u then 0u else 2567483615u): uint
    val () = mt_set(slot, w_xor(w_xor(mt_get(wrap(slot + 397)), half), mag))
  in twist_go(fuel - 1, slot + 1) end

fn genrand (): uint = let
  val () = (if !g_mti >= 624 then (let val () = twist_go(624, 0) in !g_mti := 0 end) else ())
  val y0 = mt_get(!g_mti)
  val () = (!g_mti := !g_mti + 1)
  val y1 = w_xor(y0, w_shr(y0, 11))
  val y2 = w_xor(y1, w_and(w_shl(y1, 7), 2636928640u))
  val y3 = w_xor(y2, w_and(w_shl(y2, 15), 4022730752u))
in w_xor(y3, w_shr(y3, 18)) end

(* getrandbits(bits) for bits up to 31 *)
fn rand_bits (bits: Int): int = g0uint2int_uint_int(w_shr(genrand(), 32 - bits))

fun bits_go {f:nat} .<f>. (fuel: int f, number: int, bits: Int): Int =
  if fuel <= 0 then bits
  else if number <= 0 then bits
  else bits_go(fuel - 1, number / 2, bits + 1)

fun below_go {f:nat} .<f>. (fuel: int f, bits: Int, limit: int): int = let
  val draw = rand_bits(bits)
in
  if draw < limit then draw
  else if fuel <= 0 then draw
  else below_go(fuel - 1, bits, limit)
end

(* randrange(limit) for limit > 0, and choice over a sequence of limit: bits = bit_length(limit) bits, drawn again while not under limit *)
#pub fn rand_below (limit: Int): Int

implement rand_below (limit) = int_of_g0(below_go(100000, bits_go(40, limit, 0), limit))

(* random() < 0.5: it draws two words, and the number is under a half when the first word's top bit is 0 *)
#pub fn rand_low_half (): bool

implement rand_low_half () = let
  val first_word = genrand()
  val _ = genrand()
in first_word < 2147483648u end
