#target native

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR

staload "source_text.sats"

(* The two tables of the proofs audit (quire#1208, keyword: proofs audit): `pool`, a byte array that holds every
   string the run keeps (the verdicts' text, the labels and paths of the sources, the rows without a verdict), and
   `tab`, an int array that holds the records that point into it. Both are of a size the types hold; a run that
   needs more says so (`g_full`) and fails, it never keeps a cut table.

   pool: [0, 258048) the verdicts file, [258048, 262144) the proof name of the row being judged, [262144, 1048576)
   the strings, put one after the other (`g_top` is the next free byte).

   tab (ints): verdicts from 0 (256 of 12: scope, file, proof, kind as start and length in the pool, the
   evidence's start and length, used), rows without a verdict from 3072 (128 of 8: the four fields), scopes with a
   row from 4096 (64 of 2), bad verdicts from 4352 (128 of 4: kind, line, start, length), sources from 5000
   (512 of 8: label, path, scope, file as start and length), their order from 9200 (512), the pool offset of
   each kind's name from 9800 (10) and its length from 9810, and what an archive member needs from 10000
   (512 of 4: data offset, compressed size, method, 1 for a member) *)

#define POOL_BYTES 1048576
#define POOL_FIRST 262144
#define VERDICTS_MAX 258048
#define SCRATCH_AT 258048

val g_top = ref<Int>(262144)
val g_full = ref<bool>(false)

#pub fn pool_top (): Int

implement pool_top () = !g_top

#pub fn pool_full (): bool

implement pool_full () = !g_full

#pub fn pool_reset (): void

implement pool_reset () = let
  val () = !g_top := 262144
  val () = !g_full := false
in () end

#pub fn tab_new (): [l:agz] $A.arr(Int, l, 16384)

implement tab_new () = $A.alloc<Int>(16384)

#pub fn pool_new (): [l:agz] $A.arr(byte, l, 1048576)

implement pool_new () = $A.alloc<byte>(1048576)

(* ------------------------------------------------------------
   The records
   ------------------------------------------------------------ *)

#pub fn v_get {l:agz}{e:nat | e < 256}{f:nat | f < 12} (tab: !$A.arr(Int, l, 16384), e: int e, f: int f): Int

implement v_get (tab, e, f) = $A.get<Int>(tab, 12 * e + f)

#pub fn v_set {l:agz}{e:nat | e < 256}{f:nat | f < 12} (tab: !$A.arr(Int, l, 16384), e: int e, f: int f, v: Int): void

implement v_set (tab, e, f, v) = $A.set<Int>(tab, 12 * e + f, v)

#pub fn m_get {l:agz}{e:nat | e < 128}{f:nat | f < 8} (tab: !$A.arr(Int, l, 16384), e: int e, f: int f): Int

implement m_get (tab, e, f) = $A.get<Int>(tab, 3072 + 8 * e + f)

#pub fn m_set {l:agz}{e:nat | e < 128}{f:nat | f < 8} (tab: !$A.arr(Int, l, 16384), e: int e, f: int f, v: Int): void

implement m_set (tab, e, f, v) = $A.set<Int>(tab, 3072 + 8 * e + f, v)

#pub fn c_get {l:agz}{e:nat | e < 64}{f:nat | f < 2} (tab: !$A.arr(Int, l, 16384), e: int e, f: int f): Int

implement c_get (tab, e, f) = $A.get<Int>(tab, 4096 + 2 * e + f)

#pub fn c_set {l:agz}{e:nat | e < 64}{f:nat | f < 2} (tab: !$A.arr(Int, l, 16384), e: int e, f: int f, v: Int): void

implement c_set (tab, e, f, v) = $A.set<Int>(tab, 4096 + 2 * e + f, v)

#pub fn b_get {l:agz}{e:nat | e < 128}{f:nat | f < 4} (tab: !$A.arr(Int, l, 16384), e: int e, f: int f): Int

implement b_get (tab, e, f) = $A.get<Int>(tab, 4352 + 4 * e + f)

#pub fn b_set {l:agz}{e:nat | e < 128}{f:nat | f < 4} (tab: !$A.arr(Int, l, 16384), e: int e, f: int f, v: Int): void

implement b_set (tab, e, f, v) = $A.set<Int>(tab, 4352 + 4 * e + f, v)

#pub fn s_get {l:agz}{e:nat | e < 512}{f:nat | f < 8} (tab: !$A.arr(Int, l, 16384), e: int e, f: int f): Int

implement s_get (tab, e, f) = $A.get<Int>(tab, 5000 + 8 * e + f)

#pub fn s_set {l:agz}{e:nat | e < 512}{f:nat | f < 8} (tab: !$A.arr(Int, l, 16384), e: int e, f: int f, v: Int): void

implement s_set (tab, e, f, v) = $A.set<Int>(tab, 5000 + 8 * e + f, v)

#pub fn o_get {l:agz}{e:nat | e < 512} (tab: !$A.arr(Int, l, 16384), e: int e): Int

implement o_get (tab, e) = $A.get<Int>(tab, 9200 + e)

#pub fn o_set {l:agz}{e:nat | e < 512} (tab: !$A.arr(Int, l, 16384), e: int e, v: Int): void

implement o_set (tab, e, v) = $A.set<Int>(tab, 9200 + e, v)

#pub fn k_get {l:agz}{e:nat | e < 10} (tab: !$A.arr(Int, l, 16384), e: int e): Int

implement k_get (tab, e) = $A.get<Int>(tab, 9800 + e)

#pub fn k_set {l:agz}{e:nat | e < 10} (tab: !$A.arr(Int, l, 16384), e: int e, v: Int): void

implement k_set (tab, e, v) = $A.set<Int>(tab, 9800 + e, v)

#pub fn x_get {l:agz}{e:nat | e < 512}{f:nat | f < 4} (tab: !$A.arr(Int, l, 16384), e: int e, f: int f): Int

implement x_get (tab, e, f) = $A.get<Int>(tab, 10000 + 4 * e + f)

#pub fn x_set {l:agz}{e:nat | e < 512}{f:nat | f < 4} (tab: !$A.arr(Int, l, 16384), e: int e, f: int f, v: Int): void

implement x_set (tab, e, f, v) = $A.set<Int>(tab, 10000 + 4 * e + f, v)

#pub fn kl_get {l:agz}{e:nat | e < 10} (tab: !$A.arr(Int, l, 16384), e: int e): Int

implement kl_get (tab, e) = $A.get<Int>(tab, 9810 + e)

#pub fn kl_set {l:agz}{e:nat | e < 10} (tab: !$A.arr(Int, l, 16384), e: int e, v: Int): void

implement kl_set (tab, e, v) = $A.set<Int>(tab, 9810 + e, v)

(* The pool's top put back to an earlier value, for a string kept only to be looked up *)
#pub fn pool_rewind (top: Int): void

implement pool_rewind (top) =
  if top < 262144 then ()
  else if top > !g_top then ()
  else !g_top := top

(* ------------------------------------------------------------
   Strings put in the pool
   ------------------------------------------------------------ *)

fun put_text_loop {l:agz}{top:nat | top < 1048576}{sl:nat}{i:nat | i <= sl; top + sl <= 1048576} .<sl - i>.
  (pool: !$A.arr(byte, l, 1048576), top: int top, s: string sl, slen: int sl, i: int i): void =
  if i >= slen then ()
  else if top + i >= 1048576 then ()
  else let
    val () = $A.set<byte>(pool, top + i, $A.int2byte($AR.low_byte(char2int0(string_get_at(s, i)))))
  in put_text_loop(pool, top, s, slen, i + 1) end

(* The text s put at the top of the pool: its start, or -1 (and `pool_full`) when it does not fit *)
#pub fn pool_text {l:agz}{sl:nat} (pool: !$A.arr(byte, l, 1048576), s: string sl): [r:int] int r

implement pool_text (pool, s) = let
  val slen = g1u2i(string1_length(s))
  val top = !g_top
in
  if top < 0 then ~1
  else if top >= 1048576 then let
    val () = !g_full := true
  in ~1 end
  else if top + slen > 1048576 then let
    val () = !g_full := true
  in ~1 end
  else let
    val () = put_text_loop(pool, top, s, slen, 0)
    val () = !g_top := top + slen
  in top end
end

fun put_bytes_loop {l,ls:agz}{n:nat | n <= 1048576}{top:nat | top < 1048576}{k:nat}{i:nat | i <= k; top + k <= 1048576} .<k - i>.
  (pool: !$A.arr(byte, l, 1048576), src: !$A.arr(byte, ls, 1048576), n: int n, p: Int, top: int top, k: int k, i: int i): void =
  if i >= k then ()
  else if top + i >= 1048576 then ()
  else let
    val c = byte_in(src, n, p + i)
    val () = $A.set<byte>(pool, top + i, $A.int2byte($AR.low_byte(c)))
  in put_bytes_loop(pool, src, n, p, top, k, i + 1) end

(* The bytes src[p, p + k) put at the top of the pool: their start, or -1 when they do not fit *)
#pub fn pool_bytes {l,ls:agz}{n:nat | n <= 1048576}
  (pool: !$A.arr(byte, l, 1048576), src: !$A.arr(byte, ls, 1048576), n: int n, p: Int, k: Int): [r:int] int r

implement pool_bytes (pool, src, n, p, k) = let
  val top = !g_top
in
  if k < 0 then ~1
  else if top < 0 then ~1
  else if top >= 1048576 then let
    val () = !g_full := true
  in ~1 end
  else if top + k > 1048576 then let
    val () = !g_full := true
  in ~1 end
  else let
    val () = put_bytes_loop(pool, src, n, p, top, k, 0)
    val () = !g_top := top + k
  in top end
end

fun put_path_loop {l,lp:agz}{top:nat | top < 1048576}{k:nat}{i:nat | i <= k; top + k <= 1048576; k <= 8192} .<k - i>.
  (pool: !$A.arr(byte, l, 1048576), path: !$A.arr(byte, lp, 8192), top: int top, k: int k, i: int i): void =
  if i >= k then ()
  else if top + i >= 1048576 then ()
  else if i >= 8192 then ()
  else let
    val () = $A.set<byte>(pool, top + i, $A.get<byte>(path, i))
  in put_path_loop(pool, path, top, k, i + 1) end

(* The first k bytes of a path array put at the top of the pool: their start, or -1 when they do not fit *)
#pub fn pool_path {l,lp:agz} (pool: !$A.arr(byte, l, 1048576), path: !$A.arr(byte, lp, 8192), k: Int): [r:int] int r

implement pool_path (pool, path, k) = let
  val top = !g_top
in
  if k < 0 then ~1
  else if k > 8192 then ~1
  else if top < 0 then ~1
  else if top >= 1048576 then let
    val () = !g_full := true
  in ~1 end
  else if top + k > 1048576 then let
    val () = !g_full := true
  in ~1 end
  else let
    val () = put_path_loop(pool, path, top, k, 0)
    val () = !g_top := top + k
  in top end
end
