(* paths -- where a manifest's href is in the archive: the package's directory and the href, joined, its percent-escapes decoded and its "."
   and ".." resolved, as a reader that follows the URL standard names it (keyword: test books) *)

#include "share/atspre_staload.hats"

#use array as A
#use builder as B

staload "text.sats"
staload "blob.sats"

(* The name of an archive entry, or that it is longer than a text holds (test books) *)
#pub datavtype inbook_made =
  | InBook of text
  | InBookTooLong of ()

(* The name of the archive entry of the href in the directory dir, which is empty or without a slash at its end (test books) *)
#pub fun inbook (dir: !text, href: !text): inbook_made

fn _hex_value (c: int): int =
  if c >= 48 then (if c <= 57 then c - 48 else (if c >= 97 then (if c <= 102 then c - 87 else (if c >= 65 then (if c <= 70 then c - 55 else ~1) else ~1)) else (if c >= 65 then (if c <= 70 then c - 55 else ~1) else ~1))) else ~1

(* The href's bytes with each %XX as its byte; a % with no two digits after it is a % (test books) *)
fun _decode {l:agz}{c:pos}{n:nat | n <= c}{i:nat | i <= n} .<n - i>.
  (r: !$B.sized_rope, a: !$A.arr(byte, l, c), n: int n, i: int i): void =
  if i >= n then ()
  else let
    val v = byte2int0($A.get<byte>(a, i))
  in
    if v = 37 then
      (if i + 2 < n then let
         val high = _hex_value(byte2int0($A.get<byte>(a, i + 1)))
         val low = _hex_value(byte2int0($A.get<byte>(a, i + 2)))
       in
         if high >= 0 then (if low >= 0 then let val () = put_low(r, high * 16 + low) in _decode(r, a, n, i + 3) end
           else let val () = put_low(r, v) in _decode(r, a, n, i + 1) end)
         else let val () = put_low(r, v) in _decode(r, a, n, i + 1) end
       end
       else let val () = put_low(r, v) in _decode(r, a, n, i + 1) end)
    else let val () = put_low(r, v) in _decode(r, a, n, i + 1) end
  end

(* The start of the last segment of out[0, o): after the last slash *)
fun _last_start {l:agz}{c:pos}{p:nat | p <= c} .<p>. (out: !$A.arr(byte, l, c), p: int p): [s:nat | s <= p] int s =
  if p <= 0 then 0
  else if byte2int0($A.get<byte>(out, p - 1)) = 47 then p
  else _last_start(out, p - 1)

fun _put_segment {l,m:agz}{c,d:pos}{s,i:nat | s <= i; i <= c; i < d}{b:nat | b <= s + 1}{j:nat | s <= j; j <= i} .<i - j>.
  (a: !$A.arr(byte, l, c), out: !$A.arr(byte, m, d), s: int s, i: int i, base: int b, j: int j): void =
  if j >= i then ()
  else let
    val () = $A.set<byte>(out, base + (j - s), $A.get<byte>(a, j))
  in _put_segment(a, out, s, i, base, j + 1) end

fn _plain {l,m:agz}{c,d:pos}{s,i,o:nat | s <= i; i <= c; i < d; o <= s}
  (a: !$A.arr(byte, l, c), out: !$A.arr(byte, m, d), s: int s, i: int i, o: int o): [t:nat | t <= i + 1] int t =
  if o <= 0 then let
    val () = _put_segment(a, out, s, i, 0, s)
  in i - s end
  else let
    val () = $A.set<byte>(out, o, $A.int2byte(47))
    val () = _put_segment(a, out, s, i, o + 1, s)
  in o + 1 + (i - s) end

(* Takes the segment a[s, i): out[0, o) is the segments before it, as a path; gives the length of the path after it. An empty segment
   and "." change nothing, ".." takes the last segment off (and, with none to take, nothing) *)
fn _take {l,m:agz}{c,d:pos}{s,i,o:nat | s <= i; i <= c; i < d; o <= s}
  (a: !$A.arr(byte, l, c), out: !$A.arr(byte, m, d), s: int s, i: int i, o: int o): [t:nat | t <= i + 1] int t =
  if i - s = 0 then o
  else if i - s = 1 then (if byte2int0($A.get<byte>(a, s)) = 46 then o else _plain(a, out, s, i, o))
  else if i - s = 2 then
    (if byte2int0($A.get<byte>(a, s)) = 46 then
       (if byte2int0($A.get<byte>(a, s + 1)) = 46 then
          (if o <= 0 then 0 else let val start = _last_start(out, o) in (if start <= 0 then 0 else start - 1) end)
        else _plain(a, out, s, i, o))
     else _plain(a, out, s, i, o))
  else _plain(a, out, s, i, o)

fun _scan {l,m:agz}{c,d:pos}{n:nat | n < d; n <= c}{i,s,o:nat | s <= i; i <= n; o <= s} .<n - i>.
  (a: !$A.arr(byte, l, c), out: !$A.arr(byte, m, d), n: int n, i: int i, s: int s, o: int o): [t:nat | t <= n + 1] int t =
  if i >= n then _take(a, out, s, n, o)
  else if byte2int0($A.get<byte>(a, i)) = 47 then _scan(a, out, n, i + 1, i + 1, _take(a, out, s, i, o))
  else _scan(a, out, n, i + 1, s, o)

implement inbook (dir, href) = let
  val r = $B.sized_rope_create()
  val () = put_text(r, dir)
  val () = put(r, "/")
  val () = (case+ href of Text(a, n) => _decode(r, a, n, 0)): void
  val joined = blob_of_rope(r)
  val made = blob_text(joined)
  val () = blob_free(joined)
in
  case+ made of
  | ~TextTooLong() => InBookTooLong()
  | ~Texted(~Text(a, n)) =>
    (* the path is written with room for a slash and one byte more (test books) *)
    if n > 1048574 then let val () = $A.free<byte>(a) in InBookTooLong() end
    else let
      val out = $A.alloc<byte>(n + 2)
      val len = _scan(a, out, n, 0, 0, 0)
      val () = $A.free<byte>(a)
    in InBook(Text(out, len)) end
end
