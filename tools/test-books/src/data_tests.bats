(* data_tests: a text of as many bytes as a text holds is read whole, and a name of more is said to be too long (keyword: test books) *)

#include "share/atspre_staload.hats"

#use array as A
#use builder as B

staload "text.sats"
staload "blob.sats"
staload "value.sats"
staload "data.sats"
staload "paths.sats"
staload "zip_cases.sats"

$UNITTEST.run begin

fun fill {l:agz}{n:pos}{i:nat | i <= n} .<n - i>. (a: !$A.arr(byte, l, n), n: int n, i: int i): void =
  if i >= n then () else let val () = $A.set<byte>(a, i, $A.int2byte(97)) in fill(a, n, i + 1) end

fn letters {n:pos | n <= 1048576} (n: int n): text = let
  val a = $A.alloc<byte>(n)
  val () = fill(a, n, 0)
in Text(a, n) end

(* 1048576 bytes, the most a text holds *)
fn test_longest_text_is_read (): bool = let
  var why: refusal = NotRefused()
  val v = VText(letters(1048576))
  val t = value_text(why, v, "title", "")
  val n = text_len(t)
  val () = text_free(t)
  val () = value_free(v)
in
  case+ why of
  | ~NotRefused() => n = 1048576
  | ~Refused(reason) => let val () = text_free(reason) in false end
end

(* How long a text was made, or that it would be over a text's most *)
datavtype text_made =
  | MadeOf of int
  | MadeTooLong of ()

fn is_of (made: text_made, n: int): bool =
  case+ made of
  | ~MadeOf(m) => m = n
  | ~MadeTooLong() => false

fn is_too_long (made: text_made): bool =
  case+ made of
  | ~MadeOf(_) => false
  | ~MadeTooLong() => true

(* The name of an href of hn bytes in a directory of dn *)
fn name_made {dn,hn:pos | dn <= 1048576; hn <= 1048576} (dn: int dn, hn: int hn): text_made = let
  val dir = letters(dn)
  val href = letters(hn)
  val made = inbook(dir, href)
  val () = text_free(dir)
  val () = text_free(href)
in
  case+ made of
  | ~InBook(name) => let val n = text_len(name) val () = text_free(name) in MadeOf(n) end
  | ~InBookTooLong() => MadeTooLong()
end

fn test_name_over_a_million_bytes (): bool = is_of(name_made(5, 1000000), 1000006)

fn test_name_longer_than_a_text (): bool = is_too_long(name_made(600000, 600000))

fn blob_of_letters {n:pos | n <= 1048576} (n: int n, times: int): blob = let
  val t = letters(n)
  val r = $B.sized_rope_create()
  val () = put_text(r, t)
  val () = (if times > 1 then put_text(r, t) else ()): void
  val () = text_free(t)
in blob_of_rope(r) end

fn text_of (b: blob): text_made = let
  val made = blob_text(b)
  val () = blob_free(b)
in
  case+ made of
  | ~Texted(t) => let val n = text_len(t) val () = text_free(t) in MadeOf(n) end
  | ~TextTooLong() => MadeTooLong()
end

fn test_longest_blob_is_a_text (): bool = is_of(text_of(blob_of_letters(1048576, 1)), 1048576)

fn test_longer_blob_is_too_long (): bool = is_too_long(text_of(blob_of_letters(524289, 2)))

(* The reason a bytes node is refused for is its piece's own *)
fn refused_bytes {sn,wn:nat | sn <= 524288; wn <= 1000} (json: string sn, words: string wn): bool =
  case+ value_of_text(text_from(json)) of
  | ~ValueNotRead() => false
  | ~ValueRead(v) => let
      val made = data_of(v)
      val () = value_free(v)
    in
      case+ made of
      | ~DataMade(b) => let val () = blob_free(b) in false end
      | ~DataNotMade(why) => let val same = text_is(why, words) val () = text_free(why) in same end
    end

fn test_piece_says_why (): bool =
  refused_bytes("{\"concat\":[\"a\",{\"wav\":{\"samples\":99999999}}]}", "a wav's samples are 0 to 16777216")

fn test_refuses_a_hex_that_is_no_text (): bool =
  refused_bytes("{\"hex\":5}", "hex: a text is wanted") && refused_bytes("{\"hex\":[\"00\"],\"png\":{\"width\":1,\"height\":1}}", "hex: a text is wanted")
  && refused_bytes("{\"file\":true}", "file: a text is wanted") && refused_bytes("{\"file\":7,\"concat\":[]}", "file: a text is wanted")
  && refused_bytes("{\"hex\":null}", "bytes are a text or an object of hex, png, wav, random, file, concat, zip or encryption")

fn test_refuses_a_seed_that_is_none (): bool =
  refused_bytes("{\"random\":{\"count\":4,\"seed\":2654435769}}", "seed: a whole number below 2147483648 is wanted")
  && refused_bytes("{\"random\":{\"count\":4,\"seed\":-1}}", "seed: a number from 1 to 2147483647 is wanted")
  && refused_bytes("{\"random\":{\"count\":4,\"seed\":0}}", "seed: a number from 1 to 2147483647 is wanted")

fn test_refuses_a_png_kind_that_is_no_text (): bool =
  refused_bytes("{\"png\":{\"kind\":7,\"width\":1,\"height\":1}}", "kind: a text inside the description is wanted, not another value or bytes beside it")

end
