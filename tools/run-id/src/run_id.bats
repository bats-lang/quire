(* run_id: the run number at the end of a workflow run's URL (keyword: run id, quire#1200) *)

#include "share/atspre_staload.hats"

#use array as A

(* The byte at p of the first m bytes, 0 outside them *)
fn peek {l:agz}{n:pos}{m:nat | m <= n}{p:int}
  (src: !$A.borrow(byte, l, n), p: int p, m: int m): int =
  if p < 0 then 0
  else if p >= m then 0
  else byte2int0($A.read<byte>(src, p))

(* The start of the last path segment of bv[a, z): after the last slash, or a when there is none *)
fun segment_start {l:agz}{n:pos}{z:nat | z <= n}{i:nat | i <= z}{s:nat | s <= z} .<z - i>.
  (bv: !$A.borrow(byte, l, n), z: int z, i: int i, start: int s): [r:nat | r <= z] int r =
  if i >= z then start
  else if peek(bv, i, z) = 47 then segment_start(bv, z, i + 1, i + 1)
  else segment_start(bv, z, i + 1, start)

(* Whether every byte of bv[i, z) is a digit *)
fun all_digits {l:agz}{n:pos}{z:nat | z <= n}{i:nat | i <= z} .<z - i>.
  (bv: !$A.borrow(byte, l, n), i: int i, z: int z): bool =
  if i >= z then true
  else if peek(bv, i, z) >= 48 && peek(bv, i, z) <= 57 then all_digits(bv, i + 1, z)
  else false

(* The span of the run number, the last path segment of the URL bv[a, z) as `${URL##*/}` cuts it, when it
   is one or more digits; ~1 and ~1 otherwise (an empty segment, a URL that ends in a slash, a letter) *)
#pub fn run_id_span {l:agz}{n:pos}{z:nat | z <= n}{a:nat | a <= z}
  (bv: !$A.borrow(byte, l, n), a: int a, z: int z): [s,e:int | (s == ~1 && e == ~1) || (0 <= s && s < e && e <= z)] @(int s, int e)

implement run_id_span (bv, a, z) = let
  val s = segment_start(bv, z, a, a)
in
  if s >= z then @(~1, ~1)
  else if all_digits(bv, s, z) then @(s, z)
  else @(~1, ~1)
end

(* The first NUL of bytes[p, k), or k when there is none *)
fun nul_at {l:agz}{n:pos}{k:nat | k <= n}{p:nat | p <= k} .<k - p>.
  (bytes: !$A.borrow(byte, l, n), k: int k, p: int p): [r:nat | p <= r; r <= k] int r =
  if p >= k then p
  else if byte2int0($A.read<byte>(bytes, p)) = 0 then p
  else nul_at(bytes, k, p + 1)

(* What the arguments read into the n bytes of a buffer say, as the program takes them: one URL *)
#pub datavtype run_argument(int) =
  | {n:int}{a,z:nat | a < z; z <= n} ArgumentOne(n) of (int a, int z) (* exactly one, bytes[a, z) *)
  | {n:int} ArgumentNone(n) of ()    (* no argument after the program's name *)
  | {n:int} ArgumentEmpty(n) of ()   (* one argument of no byte *)
  | {n:int} ArgumentMany(n) of ()    (* more than one argument *)
  | {n:int} ArgumentTooLong(n) of () (* the read filled the buffer, so what follows may be cut *)

(* bytes[0, k) are the arguments as env's args_read writes them into a buffer of n bytes: the program's
   name first, each ended by a NUL (the last one's NUL may be cut) *)
#pub fn argument_of {l:agz}{n:pos}{k:nat | k <= n}
  (bytes: !$A.borrow(byte, l, n), n: int n, k: int k): run_argument(n)

implement argument_of (bytes, n, k) =
  if k >= n then ArgumentTooLong()
  else let
    val name_end = nul_at(bytes, k, 0)
  in
    if name_end >= k then ArgumentNone()
    else let
      val start = name_end + 1
      val stop = nul_at(bytes, k, start)
    in
      if stop = start then (if stop >= k then ArgumentNone() else ArgumentEmpty())
      else if stop + 1 < k then ArgumentMany()
      else ArgumentOne(start, stop)
    end
  end
