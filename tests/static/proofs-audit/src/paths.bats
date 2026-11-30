#target native

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR

staload "source_text.sats"
staload "scan.sats"

(* A path is a zeroed array of 8192 bytes holding the name and the NUL after it (the file package reads it as a
   borrow of 8192 bytes), so a name has at most 8191 bytes; a put that does not fit answers 8191 and writes nothing
   (quire#1208, keyword: proofs audit). *)

#pub fn new_path (): [l:agz] $A.arr(byte, l, 8192)

implement new_path () = $A.alloc<byte>(8192)

fun put_pool_loop {lp,l:agz}{o:nat | o < 8192}{k:nat}{i:nat | i <= k} .<k - i>.
  (path: !$A.arr(byte, lp, 8192), pool: !$A.arr(byte, l, 1048576), o: int o, at: Int, k: int k, i: int i): [q:nat | q <= 8191] int q =
  if i >= k then o
  else if o + 1 >= 8191 then 8191
  else let
    val () = $A.set<byte>(path, o, $A.int2byte($AR.low_byte(byte_in(pool, 1048576, at + i))))
  in put_pool_loop(path, pool, o + 1, at, k, i + 1) end

(* The bytes pool[at, at + len) after the first o bytes of the path: the new length *)
#pub fn path_put_pool {lp,l:agz}{o:nat | o < 8192} (path: !$A.arr(byte, lp, 8192), o: int o, pool: !$A.arr(byte, l, 1048576), at: Int, len: Int): [q:nat | q <= 8191] int q

implement path_put_pool (path, o, pool, at, len) =
  if len <= 0 then o else put_pool_loop(path, pool, o, at, clamp_to(1048576, len), 0)

fun put_text_loop {lp:agz}{o:nat | o < 8192}{sl:nat}{i:nat | i <= sl} .<sl - i>.
  (path: !$A.arr(byte, lp, 8192), o: int o, s: string sl, slen: int sl, i: int i): [q:nat | q <= 8191] int q =
  if i >= slen then o
  else if o + 1 >= 8191 then 8191
  else let
    val () = $A.set<byte>(path, o, $A.int2byte($AR.low_byte(char2int0(string_get_at(s, i)))))
  in put_text_loop(path, o + 1, s, slen, i + 1) end

#pub fn path_put_text {lp:agz}{o:nat | o < 8192}{sl:nat} (path: !$A.arr(byte, lp, 8192), o: int o, s: string sl): [q:nat | q <= 8191] int q

implement path_put_text (path, o, s) = put_text_loop(path, o, s, g1u2i(string1_length(s)), 0)

fun put_name_loop {lp,ln:agz}{o:nat | o < 8192}{m:pos}{k:nat | k <= m}{i:nat | i <= k} .<k - i>.
  (path: !$A.arr(byte, lp, 8192), o: int o, name: !$A.arr(byte, ln, m), k: int k, i: int i): [q:nat | q <= 8191] int q =
  if i >= k then o
  else if o + 1 >= 8191 then 8191
  else let
    val () = $A.set<byte>(path, o, $A.get<byte>(name, i))
  in put_name_loop(path, o + 1, name, k, i + 1) end

(* The first k bytes of a name array *)
#pub fn path_put_name {lp,ln:agz}{o:nat | o < 8192}{m:pos}{k:nat | k <= m} (path: !$A.arr(byte, lp, 8192), o: int o, name: !$A.arr(byte, ln, m), k: int k): [q:nat | q <= 8191] int q

implement path_put_name (path, o, name, k) = put_name_loop(path, o, name, k, 0)

(* The position of the last `/` among the first i bytes of the path, or -1 *)
fun last_slash_loop {lp:agz}{i:nat | i <= 8192} .<i>.
  (path: !$A.arr(byte, lp, 8192), i: int i): Int =
  if i <= 0 then ~1
  else if byte2int0($A.get<byte>(path, i - 1)) = 47 then i - 1
  else last_slash_loop(path, i - 1)

#pub fn path_last_slash {lp:agz}{o:nat | o <= 8192} (path: !$A.arr(byte, lp, 8192), o: int o): Int

implement path_last_slash (path, o) = last_slash_loop(path, o)

fun put_flat_loop {lp,l:agz}{o:nat | o < 8192}{k:nat}{i:nat | i <= k} .<k - i>.
  (path: !$A.arr(byte, lp, 8192), buf: !$A.arr(byte, l, 1048576), o: int o, at: Int, k: int k, i: int i): [q:nat | q <= 8191] int q =
  if i >= k then o
  else if o + 1 >= 8191 then 8191
  else let
    val c = byte_in(buf, 1048576, at + i)
    val () = $A.set<byte>(path, o, $A.int2byte($AR.low_byte(if c = 47 then 95 else c)))
  in put_flat_loop(path, buf, o + 1, at, k, i + 1) end

(* As path_put_pool, with each `/` written as `_` (a package name as the repository's file name) *)
#pub fn path_put_flat {lp,l:agz}{o:nat | o < 8192} (path: !$A.arr(byte, lp, 8192), o: int o, buf: !$A.arr(byte, l, 1048576), at: Int, len: Int): [q:nat | q <= 8191] int q

implement path_put_flat (path, o, buf, at, len) =
  if len <= 0 then o else put_flat_loop(path, buf, o, at, clamp_to(1048576, len), 0)
