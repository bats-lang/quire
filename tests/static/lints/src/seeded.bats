#target native

#include "share/atspre_staload.hats"

#use array as A
#use file as F
#use result as R

staload "lint_text.sats"
staload "procs.sats"

(* Python's random.Random(seed).sample, for the seeded draws of ci_groups' local run (quire#919; keyword: affected):
   the same seed draws the same members as Python's random module draws. Python's generator is MT19937 seeded by
   init_by_array with the seed's 32-bit digits (one digit here: a seed is a natural int); getrandbits(k) is the top k bits
   of the next tempered word, _randbelow(n) draws getrandbits(bit_length(n)) until it is below n, and sample(population, k)
   takes the pool form (a list it swaps out of) when the population is at most its set size, else the set form (a draw
   again while it hits one already taken). A sample's members are given as marks over the population's indices, since
   both callers keep the drawn members in the population's own (sorted) order. *)

datavtype mt =
  | {l:agz}{i:nat | i <= 624} mt_of of ($A.arr(uint, l, 624), int i)

fn u_of (i: int): uint = g0int2uint_int_uint(i)

fn mix30 (x: uint): uint = g0uint_lxor_uint(x, g0uint_lsr_uint(x, 30))

(* init_genrand: mt[i] = 1812433253 * (mt[i-1] ^ (mt[i-1] >> 30)) + i *)
fun genrand_fill {l:agz}{i:pos | i <= 624} .<624 - i>. (a: !$A.arr(uint, l, 624), i: int i): void =
  if i >= 624 then ()
  else let
    val prev = $A.get<uint>(a, i - 1)
    val () = $A.set<uint>(a, i, g0uint_add_uint(g0uint_mul_uint(1812433253u, mix30(prev)), u_of(i)))
  in genrand_fill(a, i + 1) end

(* init_by_array's first loop, 624 steps, the key one word: mt[i] = (mt[i] ^ (mix30(mt[i-1]) * 1664525)) + key *)
fun seed_mix {l:agz}{i:pos | i < 624}{k:nat} .<k>.
  (a: !$A.arr(uint, l, 624), i: int i, k: int k, key: uint): [j:pos | j < 624] int j =
  if k <= 0 then i
  else let
    val prev = $A.get<uint>(a, i - 1)
    val cur = $A.get<uint>(a, i)
    val () = $A.set<uint>(a, i, g0uint_add_uint(g0uint_lxor_uint(cur, g0uint_mul_uint(mix30(prev), 1664525u)), key))
  in
    if i + 1 >= 624 then let
      val () = $A.set<uint>(a, 0, $A.get<uint>(a, 623))
    in seed_mix(a, 1, k - 1, key) end
    else seed_mix(a, i + 1, k - 1, key)
  end

(* init_by_array's second loop, 623 steps: mt[i] = (mt[i] ^ (mix30(mt[i-1]) * 1566083941)) - i *)
fun seed_spread {l:agz}{i:pos | i < 624}{k:nat} .<k>.
  (a: !$A.arr(uint, l, 624), i: int i, k: int k): void =
  if k <= 0 then ()
  else let
    val prev = $A.get<uint>(a, i - 1)
    val cur = $A.get<uint>(a, i)
    val () = $A.set<uint>(a, i, g0uint_sub_uint(g0uint_lxor_uint(cur, g0uint_mul_uint(mix30(prev), 1566083941u)), u_of(i)))
  in
    if i + 1 >= 624 then let
      val () = $A.set<uint>(a, 0, $A.get<uint>(a, 623))
    in seed_spread(a, 1, k - 1) end
    else seed_spread(a, i + 1, k - 1)
  end

(* random.Random(seed) for a natural seed: init_by_array([seed]) *)
fn mt_seeded (seed: int): mt = let
  val a = $A.alloc<uint>(624)
  val () = $A.set<uint>(a, 0, 19650218u)
  val () = genrand_fill(a, 1)
  val i = seed_mix(a, 1, 624, u_of(seed))
  val () = seed_spread(a, i, 623)
  val () = $A.set<uint>(a, 0, 2147483648u)
in mt_of(a, 624) end

fn mt_free (s: mt): void = let
  val+ ~mt_of(a, _) = s
in $A.free<uint>(a) end

fn mag (y: uint): uint = if g0uint2int_uint_int(g0uint_land_uint(y, 1u)) = 0 then 0u else 2567483615u

(* y of the words at kk and next: the top bit of the first and the low 31 of the second *)
fn joined (x: uint, y: uint): uint = g0uint_lor_uint(g0uint_land_uint(x, 2147483648u), g0uint_land_uint(y, 2147483647u))

(* The 624 words made again (genrand_uint32's refill) *)
fun twist {l:agz}{kk:nat | kk <= 623} .<623 - kk>. (a: !$A.arr(uint, l, 624), kk: int kk): void =
  if kk >= 623 then let
    val y = joined($A.get<uint>(a, 623), $A.get<uint>(a, 0))
  in $A.set<uint>(a, 623, g0uint_lxor_uint(g0uint_lxor_uint($A.get<uint>(a, 396), g0uint_lsr_uint(y, 1)), mag(y))) end
  else let
    val y = joined($A.get<uint>(a, kk), $A.get<uint>(a, kk + 1))
    val far = (if kk < 227 then $A.get<uint>(a, kk + 397) else $A.get<uint>(a, kk - 227)): uint
    val () = $A.set<uint>(a, kk, g0uint_lxor_uint(g0uint_lxor_uint(far, g0uint_lsr_uint(y, 1)), mag(y)))
  in twist(a, kk + 1) end

fn temper (y0: uint): uint = let
  val y1 = g0uint_lxor_uint(y0, g0uint_lsr_uint(y0, 11))
  val y2 = g0uint_lxor_uint(y1, g0uint_land_uint(g0uint_lsl_uint(y1, 7), 2636928640u))
  val y3 = g0uint_lxor_uint(y2, g0uint_land_uint(g0uint_lsl_uint(y2, 15), 4022730752u))
in g0uint_lxor_uint(y3, g0uint_lsr_uint(y3, 18)) end

(* genrand_uint32: the next tempered word *)
fn next32 (s: mt): @(mt, uint) = let
  val+ ~mt_of(a, i) = s
in
  if i >= 624 then let
    val () = twist(a, 0)
    val y = $A.get<uint>(a, 0)
  in @(mt_of(a, 1), temper(y)) end
  else let
    val y = $A.get<uint>(a, i)
  in @(mt_of(a, i + 1), temper(y)) end
end

(* The top k bits of y (getrandbits(k) is the top k of the next word), as a natural number built a bit at a time *)
fun top_bits {j:nat | j <= 32}{r:nat} .<32 - j>. (y: uint, k: int, j: int j, r: int r): [s:nat] int s =
  if j >= 32 then r
  else if j >= k then r
  else if g0uint2int_uint_int(g0uint_land_uint(g0uint_lsr_uint(y, 31 - j), 1u)) = 0 then top_bits(y, k, j + 1, 2 * r)
  else top_bits(y, k, j + 1, 2 * r + 1)

(* int.bit_length of a natural n: the least j with n >> j = 0 *)
fun bit_length_loop {j:nat | j <= 32} .<32 - j>. (u: uint, j: int j): int =
  if j >= 32 then 32
  else if g0uint2int_uint_int(g0uint_lsr_uint(u, j)) = 0 then j
  else bit_length_loop(u, j + 1)

(* _randbelow_with_getrandbits(n): getrandbits(k) again until it is below n, k = n.bit_length(). A draw is over n
   with a chance under one half, so 1000 draws all over it have a chance under 2 ** -1000: below_spent, said as such *)
datavtype below(int) =
  | {n:pos}{r:nat | r < n} below_at(n) of (mt, int r)
  | {n:pos} below_spent(n) of (mt)

fun randbelow_loop {n:pos}{f:nat} .<f>. (s: mt, n: int n, k: int, fuel: int f): below(n) =
  if fuel <= 0 then below_spent(s)
  else let
    val @(s, y) = next32(s)
    val r = top_bits(y, k, 0, 0)
  in
    if r < n then below_at(s, r) else randbelow_loop(s, n, k, fuel - 1)
  end

fn randbelow {n:pos} (s: mt, n: int n): below(n) =
  randbelow_loop(s, n, bit_length_loop(u_of(n), 0), 1000)

(* sample's set size: 21, and 4 ** ceil(log(3k, 4)) more when k > 5 (the least power of 4 at or over 3k) *)
fun power4_over {f:nat} .<f>. (p: int, goal: int, fuel: int f): int =
  if fuel <= 0 then p else if p >= goal then p else power4_over(4 * p, goal, fuel - 1)

fn set_size (k: int): int = if k > 5 then 21 + power4_over(1, 3 * k, 16) else 21

(* The set form: j = randbelow(n) until it is not taken, k times. The set form is taken when n is over the set size,
   which is at least 3k, so a draw hits a taken index with a chance under one third: 1000 of them in a row is the
   chance spent, said as false *)
fun set_draws {l:agz}{n:pos}{i:nat}{f:nat} .<i, f>.
  (s: mt, marks: !$A.arr(bool, l, n), n: int n, i: int i, fuel: int f): @(mt, bool) =
  if i <= 0 then @(s, true)
  else if fuel <= 0 then @(s, false)
  else
    case+ randbelow(s, n) of
    | ~below_spent(s) => @(s, false)
    | ~below_at(s, j) =>
      if $A.get<bool>(marks, j) then set_draws(s, marks, n, i, fuel - 1)
      else let
        val () = $A.set<bool>(marks, j, true)
      in set_draws(s, marks, n, i - 1, 1000) end

(* The pool: n indices, each below n *)
datavtype pool(int) =
  | {l:agz}{n:pos | n <= 1048576}{cs:$A.cells} pool_of(n) of ($A.ALLIN(cs, 0, n - 1) | $A.iarr(l, n, cs))

fun pool_fill {n:pos | n <= 1048576}{i:nat | i <= n} .<n - i>. (p: pool(n), n: int n, i: int i): pool(n) =
  if i >= n then p
  else let
    val+ ~pool_of(pf | a) = p
    val (pf2 | a2) = $A.iarr_set_in(pf | a, i, i)
  in pool_fill(pool_of(pf2 | a2), n, i + 1) end

(* The pool form: j = randbelow(n - i), the index at j taken and the last of the pool moved into its place, k times *)
fun pool_draws {l:agz}{n:pos | n <= 1048576}{i:nat | i <= n}{k:nat | i + k <= n} .<k>.
  (s: mt, p: pool(n), marks: !$A.arr(bool, l, n), n: int n, i: int i, k: int k): @(mt, pool(n), bool) =
  if k <= 0 then @(s, p, true)
  else
    case+ randbelow(s, n - i) of
    | ~below_spent(s) => @(s, p, false)
    | ~below_at(s, j) => let
        val+ ~pool_of(pf | a) = p
        val v = $A.iarr_get_in(pf | a, j)
        val last = $A.iarr_get_in(pf | a, n - i - 1)
        val () = $A.set<bool>(marks, v, true)
        val (pf2 | a2) = $A.iarr_set_in(pf | a, j, last)
      in pool_draws(s, pool_of(pf2 | a2), marks, n, i + 1, k - 1) end

(* A sample's marks, or the draws spent (a chance under 2 ** -1000) *)
#pub datavtype marks(int) =
  | {l:agz}{n:pos} marks_drawn(n) of ($A.arr(bool, l, n))
  | {n:pos} marks_spent(n) of ()

#pub fn sample_marks {n:pos | n <= 1048576}{k:nat | k <= n} (seed: int, n: int n, k: int k): marks(n)

implement sample_marks (seed, n, k) = let
  val marks = $A.alloc<bool>(n)
  val s = mt_seeded(seed)
in
  if n <= set_size(k) then let
    val (_, zeros | a) = $A.iarr_alloc(n)
    val p = pool_fill(pool_of($A.allin_zeros(zeros) | a), n, 0)
    val @(s, p, ok) = pool_draws(s, p, marks, n, 0, k)
    val+ ~pool_of(_ | a) = p
    val () = $A.iarr_free(a)
    val () = mt_free(s)
  in
    if ok then marks_drawn(marks) else let val () = $A.free<bool>(marks) in marks_spent() end
  end
  else let
    val @(s, ok) = set_draws(s, marks, n, k, 1000)
    val () = mt_free(s)
  in
    if ok then marks_drawn(marks) else let val () = $A.free<bool>(marks) in marks_spent() end
  end
end

(* A seed drawn from /dev/urandom when none is given (random.SystemRandom().randrange(10**9) in the Python): 30 bits
   of 4 bytes, less 10**9 when over it *)
#pub datavtype drawn_seed =
  | seed_drawn of (int)
  | seed_unavailable of ()

#pub fn draw_seed (): drawn_seed

implement draw_seed () = let
  val @(pa, pn) = txt_of_s("/dev/urandom")
in
  if pn <= 0 then let val () = $A.free<byte>(pa) in seed_unavailable() end
  else let
    val ca = exact_of(pa, pn)
    val () = $A.free<byte>(pa)
    val @(fz, bv) = $A.freeze<byte>(ca)
    val opened = $F.file_open(bv, pn, $F.ReadOnly(), $F.OpenExisting(), 0)
    val () = $A.drop<byte>(fz, bv)
    val () = $A.free<byte>($A.thaw<byte>(fz))
  in
    case+ opened of
    | ~$R.err(_) => seed_unavailable()
    | ~$R.ok(fd) => let
        val buf = $A.alloc<byte>(4)
        val got = $F.file_read(fd, buf, 4)
        val () = $R.discard<int><$F.io_error>($F.file_close(fd))
        val v = (byte2int0($A.get<byte>(buf, 0)) mod 64) * 16777216 + byte2int0($A.get<byte>(buf, 1)) * 65536
                + byte2int0($A.get<byte>(buf, 2)) * 256 + byte2int0($A.get<byte>(buf, 3))
        val () = $A.free<byte>(buf)
      in
        case+ got of
        | ~$R.err(_) => seed_unavailable()
        | ~$R.ok(k) => if k < 4 then seed_unavailable() else seed_drawn(if v >= 1000000000 then v - 1000000000 else v)
      end
  end
end
