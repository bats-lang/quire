(* test_books_tests: the bytes of the files made from dictionaries.json; each expected text is what e2e/create-stardict.js wrote for the
   same dictionary before it was removed, but a .dict.dz's, whose chunks were checked with zlib (keyword: test books) *)

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use builder as B

staload "text.sats"
staload "descriptions.sats"
staload "stardict.sats"
staload "make_books.sats"

$UNITTEST.run begin

(* The value of a hexadecimal digit (test books) *)
fn digit (c: char): int = let
  val v = $AR.byte_of_char(c)
in if v >= 97 then v - 87 else v - 48 end

(* Whether the first n bytes of a are the hexadecimal text's from at, and where the next bytes start, ~1 when not (test books) *)
fun bytes_are {l:agz}{c:pos}{n:nat | n <= c}{hn:nat}{h:nat}{i:nat | i <= n} .<n - i>.
  (a: !$A.arr(byte, l, c), n: int n, hex: string hn, hn: int hn, at: int h, i: int i): [r:int] int r =
  if i >= n then at
  else if at + 1 >= hn then ~1
  else let
    val high = digit(string_get_at_gint(hex, at))
    val low = digit(string_get_at_gint(hex, at + 1))
  in
    if byte2int0($A.get<byte>(a, i)) <> high * 16 + low then ~1
    else bytes_are(a, n, hex, hn, at + 2, i + 1)
  end

fun chunks_are {k:nat}{hn:nat}{h:int} .<k>. (cs: $B.rope_sized_list(k), hex: string hn, hn: int hn, at: int h): bool =
  case+ cs of
  | ~$B.rope_sized_nil() => at = hn
  | ~$B.rope_sized_cons(a, n, rest) => let
      val next = (if at >= 0 then bytes_are(a, n, hex, hn, at, 0) else ~1): [r:int] int r
      val () = $A.free<byte>(a)
    in chunks_are(rest, hex, hn, next) end

fn part_is {hn:nat} (d: !dictionary, p: part, hex: string hn): bool = let
  val r = $B.sized_rope_create()
  val () = put_part(r, d, p)
  val cs = $B.sized_rope_chunks(r)
  val hn = g1u2i(string1_length(hex))
in chunks_are(cs, hex, hn, 0) end

(* Whether the file of the dictionary of that directory is the hexadecimal text (test books) *)
fun found_is {k:nat}{dn,hn:nat} .<k>. (ds: !dictionaries(k), directory: string dn, p: part, hex: string hn): bool =
  case+ ds of
  | DictionariesNil() => false
  | DictionariesCons(d, rest) => let
      val named = (case+ d of
        | Dictionary(at, _, _, _, _, _, _, _) => text_is(at, directory)): bool
    in if named then part_is(d, p, hex) else found_is(rest, directory, p, hex) end

(* bats test runs in tools/test-books, so the root of quire is two directories up (test books) *)
fn described_is {dn,hn:nat} (directory: string dn, p: part, hex: string hn): bool =
  case+ read_dictionaries("../../") of
  | ~DictionariesNotRead() => false
  | ~DictionariesRead(ds) => let
      val same = found_is(ds, directory, p, hex)
      val () = dictionaries_free(ds)
    in same end

fn text_of {sn:nat | sn <= 524288} (s: string sn): text = let
  val b = $B.create()
  val () = $B.bput(b, s)
  val @(a, n) = $B.into_arr(b)
in Text(a, n) end

(* A dictionary of one entry and one synonym (test books) *)
fn small {an,tn:nat | an <= 524288; tn <= 524288} (article: string an, zipped: bool, target: string tn): dictionary =
  Dictionary(text_of("small"), text_of("Small"), text_of("m"), zipped, text_empty(), text_empty(),
    Pcons(text_of("apple"), text_of(article), Pnil()), Pcons(text_of("apples"), text_of(target), Pnil()))

(* the headwords, "Ephemeral" before "ephemeral", with where each article is (test books) *)
fn test_index_sorted (): bool =
  described_is("pocket-english", IdxPart(),
    "6170706c65000000000000000007636f6c6f72000000000700000038457068656d6572616c000000003f00000028657068656d6572616c000000006700000019736572656e6469706974790000000080000000207a6562726100000000a000000010")

(* the articles, in the order of their headwords (test books) *)
fn test_articles_in_order (): bool =
  described_is("pocket-english", DictPart(),
    "612066727569747468652070726f7065727479206f66207265666c656374696e67206c69676874206f662061206365727461696e20776176656c656e677468746865206361706974616c697365642068656164776f72643a2061206272616e64206f66207465616c617374696e67206120766572792073686f72742074696d6561206861707079206163636964656e740a666f756e64206279206368616e636561207374726970656420616e696d616c")

(* a synonym, with the place of its headword (test books) *)
fn test_synonym_place (): bool =
  described_is("pocket-english", SynPart(),
    "636f6c6f75720000000001")

(* the .ifo, the .idx's true size in it (test books) *)
fn test_head (): bool =
  described_is("pocket-english", IfoPart(),
    "5374617244696374277320646963742069666f2066696c650a76657273696f6e3d322e342e320a626f6f6b6e616d653d506f636b657420456e676c6973680a776f7264636f756e743d360a73796e776f7264636f756e743d310a69647866696c6573697a653d39380a73616d657479706573657175656e63653d6d0a6465736372697074696f6e3d4d61646520666f7220746865206532652074657374730a")

(* the .ifo that says another size of the .idx (test books) *)
fn test_head_wrong_index_size (): bool =
  described_is("pocket-english-wrong-index-size", IfoPart(),
    "5374617244696374277320646963742069666f2066696c650a76657273696f6e3d322e342e320a626f6f6b6e616d653d506f636b657420456e676c6973680a776f7264636f756e743d360a73796e776f7264636f756e743d310a69647866696c6573697a653d31323334350a73616d657479706573657175656e63653d6d0a6465736372697074696f6e3d4d61646520666f7220746865206532652074657374730a")

(* the .ifo that says idxoffsetbits (test books) *)
fn test_head_wide_offsets (): bool =
  described_is("pocket-english-wide-offsets", IfoPart(),
    "5374617244696374277320646963742069666f2066696c650a76657273696f6e3d322e342e320a626f6f6b6e616d653d506f636b657420456e676c6973680a776f7264636f756e743d360a73796e776f7264636f756e743d310a69647866696c6573697a653d39380a6964786f6666736574626974733d36340a73616d657479706573657175656e63653d6d0a6465736372697074696f6e3d4d61646520666f7220746865206532652074657374730a")

(* articles of 253 bytes, not all ASCII, in four chunks (test books) *)
fn test_dictzip_chunks (): bool =
  described_is("petit-larousse", DictPart(),
    "1f8b080c000000000203120052410e000100400004004600470047003f00746573742e6469637400b249b24bce482cb1d14fb2b3492ab22bcd5348cccbcc4dccb129b0b349b2cb4dcc2ccecfb3d14fb253b0c9b4cbd34bd3b3d1cfb4b3d12fb0b329b00bcd4b554801000000ffff4acd4d2d2d4a55504bcc2db05628cd5348cbaf4c2dd251c83fbc5321473d3f4f21233129b3245521fff04e851cf5fc3c858cc4a4cc925485fcc33b1572d4f3f31400000000ffffca484cca2c4955c83fbc5321473d3f4f21233129b3245521fff04e851cf5fc3c858cc4a4cc925485fcc33b1572d4f3f314321293324b5215f20fef54c851cfcf5300000000ffffcb484cca2c4955c83fbc5321473d3f4f21233129b32455c146bfc0ce2625b3cc2e2c3fb34821b1b4b838532d2fa9b8c0da4a21273f3db3d8463f25b3cc0e0000000000fd000000")

(* a last chunk that is full: one chunk, and it ends the stream (test books) *)
fn test_dictzip_full_last_chunk (): bool = let
  val d = small("0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef", true, "apple")
  val same = part_is(d, DictPart(),
    "1f8b080c0000000002030c00524108000100400001004200746573742e64696374003330343236313533b7b04c4c4a4e494d3330343236313533b7b04c4c4a4e494d3330343236313533b7b04c4c4a4e494d3330343236313533b7b04c4c4a4e494d03000000000040000000")
  val () = dictionary_free(d)
in same end

(* no bytes at all are still one chunk (test books) *)
fn test_dictzip_empty (): bool = let
  val d = small("", true, "apple")
  val same = part_is(d, DictPart(),
    "1f8b080c0000000002030c00524108000100400001000200746573742e646963740003000000000000000000")
  val () = dictionary_free(d)
in same end

fn test_synonym_of_no_headword_is_seen (): bool = let
  val led = small("a fruit", false, "apple")
  val lost = small("a fruit", false, "pear")
  val told = synonyms_lead(led) && ~synonyms_lead(lost)
  val () = dictionary_free(led)
  val () = dictionary_free(lost)
in told end

end
