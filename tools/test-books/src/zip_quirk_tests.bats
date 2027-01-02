(* zip_quirk_tests: what real tools' archives have beside a plain one, each described as the specs describe it; the expected bytes are those
   e2e/zip-writer.js wrote for the same archive before it was removed (keyword: test books) *)

#include "share/atspre_staload.hats"

#use array as A
#use builder as B

staload "text.sats"
staload "blob.sats"
staload "value.sats"
staload "data.sats"
staload "zip_cases.sats"
staload "hex_cases.sats"

$UNITTEST.run begin

(* The bytes of a description in JSON, or the reason they are refused *)
fn described {sn:nat | sn <= 524288} (json: string sn): data_made =
  case+ value_of_text(text_from(json)) of
  | ~ValueNotRead() => DataNotMade(text_of_string("not JSON"))
  | ~ValueRead(v) => let
      val made = data_of(v)
      val () = value_free(v)
    in made end

fn archive_is {sn,hn:nat | sn <= 524288} (json: string sn, hex: string hn): bool =
  case+ described(json) of
  | ~DataMade(b) => blob_is(b, hex)
  | ~DataNotMade(why) => let
      val () = text_print(why)
      val () = text_free(why)
    in false end

fn refuses {sn,wn:nat | sn <= 524288; wn <= 1000} (json: string sn, words: string wn): bool =
  case+ described(json) of
  | ~DataMade(b) => let val () = blob_free(b) in false end
  | ~DataNotMade(why) => let val same = text_is(why, words) val () = text_free(why) in same end

(* the sizes and CRC-32 after the data *)
fn test_descriptor_signed (): bool =
  archive_is("{\"zip\":[{\"name\":\"a\",\"data\":\"hello\",\"store\":true,\"descriptor\":\"signed\"}]}",
    "504b030414000800000000000000000000000000000000000000010000006168656c6c6f504b070886a610360500000005000000504b010214001400080000000000000086a61036050000000500000001000000000000000000000000000000000061504b050600000000010001002f000000340000000000")

(* the same without the signature *)
fn test_descriptor_bare (): bool =
  archive_is("{\"zip\":[{\"name\":\"a\",\"data\":\"hello\",\"store\":true,\"descriptor\":\"bare\"}]}",
    "504b030414000800000000000000000000000000000000000000010000006168656c6c6f86a610360500000005000000504b010214001400080000000000000086a61036050000000500000001000000000000000000000000000000000061504b050600000000010001002f000000300000000000")

(* a name flagged UTF-8 *)
fn test_name_utf8 (): bool =
  archive_is("{\"zip\":[{\"name\":\"a\",\"data\":\"hello\",\"store\":true,\"utf8\":true}]}",
    "504b03041400000800000000000086a610360500000005000000010000006168656c6c6f504b010214001400000800000000000086a61036050000000500000001000000000000000000000000000000000061504b050600000000010001002f000000240000000000")

(* each extra field, of both headers *)
fn test_extras (): bool =
  archive_is("{\"zip\":[{\"name\":\"a\",\"data\":\"hello\",\"store\":true,\"localExtras\":[\"timestamp\",\"unix\",{\"id\":51966,\"zeros\":4}],\"centralExtras\":[\"timestamp\",\"unix\",\"sizes\"]}]}",
    "504b03041400000000000000000086a6103605000000050000000100200061555405000100b9556975780b000104e803000004e8030000feca04000000000068656c6c6f504b010214001400000000000000000086a61036050000000500000001002c00000000000000000000000000000061555405000100b9556975780b000104e803000004e80300000100100005000000000000000500000000000000504b050600000000010001005b000000440000000000")

(* a local header that names another file *)
fn test_local_name (): bool =
  archive_is("{\"zip\":[{\"name\":\"a\",\"data\":\"hello\",\"store\":true,\"localName\":\"stale/a\"}]}",
    "504b03041400000000000000000086a610360500000005000000070000007374616c652f6168656c6c6f504b010214001400000000000000000086a61036050000000500000001000000000000000000000000000000000061504b050600000000010001002f0000002a0000000000")

(* a CRC-32 that is not the data's *)
fn test_crc_claimed (): bool =
  archive_is("{\"zip\":[{\"name\":\"a\",\"data\":\"hello\",\"store\":true,\"crc\":305419896}]}",
    "504b030414000000000000000000785634120500000005000000010000006168656c6c6f504b010214001400000000000000000078563412050000000500000001000000000000000000000000000000000061504b050600000000010001002f000000240000000000")

(* the ZIP64 form of an entry and of the end *)
fn test_zip64 (): bool =
  archive_is("{\"zip\":[{\"name\":\"a\",\"data\":\"hello\",\"store\":true,\"zip64\":true}],\"zip64End\":true}",
    "504b03042d00000000000000000086a610360500000005000000010000006168656c6c6f504b01022d002d00000000000000000086a61036ffffffffffffffff010014000000000000000000000000000000610100100005000000000000000500000000000000504b06062c000000000000002d002d0000000000000000000100000000000000010000000000000043000000000000002400000000000000504b060700000000670000000000000001000000504b050600000000ffffffffffffffffffffffff0000")

(* a directory, and the archive's comment *)
fn test_directory_and_comment (): bool =
  archive_is("{\"zip\":[{\"name\":\"M/\",\"directory\":true}],\"comment\":\"Made\"}",
    "504b030414000000000000000000000000000000000000000000020000004d2f504b01021400140000000000000000000000000000000000000000000200000000000000000010000000000000004d2f504b05060000000001000100300000002000000004004d616465")

fn test_refuses_a_descriptor_in_zip64 (): bool =
  refuses("{\"zip\":[{\"name\":\"a\",\"data\":\"\",\"zip64\":true,\"descriptor\":\"bare\"}]}", "an entry has a descriptor or is in ZIP64 form, not both")

fn test_refuses_another_descriptor (): bool =
  refuses("{\"zip\":[{\"name\":\"a\",\"data\":\"\",\"descriptor\":\"long\"}]}", "an entry's descriptor is signed or bare")
  && refuses("{\"zip\":[{\"name\":\"a\",\"data\":\"\",\"descriptor\":true}]}", "descriptor: a text inside the description is wanted, not another value or bytes beside it")

fn test_refuses_a_negative_crc (): bool =
  refuses("{\"zip\":[{\"name\":\"a\",\"data\":\"\",\"crc\":-1}]}", "a claimed crc is a number from 0")

fn test_refuses_another_extra (): bool =
  refuses("{\"zip\":[{\"name\":\"a\",\"data\":\"\",\"localExtras\":[\"mac\"]}]}", "an extra field's name is timestamp, unix or sizes")
  && refuses("{\"zip\":[{\"name\":\"a\",\"data\":\"\",\"centralExtras\":[7]}]}", "an extra field is a name or an object of id and zeros")

fn test_refuses_an_extra_with_no_id (): bool =
  refuses("{\"zip\":[{\"name\":\"a\",\"data\":\"\",\"localExtras\":[{\"zeros\":4}]}]}", "id: a number from 0 to 65535 is wanted")
  && refuses("{\"zip\":[{\"name\":\"a\",\"data\":\"\",\"localExtras\":[{\"id\":1,\"zeros\":65536}]}]}", "zeros: a number from 0 to 65535 is wanted")

(* 65515 bytes of extra fields are the most, with the 20 of ZIP64's *)
fn test_refuses_extras_over_their_length (): bool =
  refuses("{\"zip\":[{\"name\":\"a\",\"data\":\"\",\"localExtras\":[{\"id\":1,\"zeros\":65512}]}]}", "the extra fields of a header are over 65535 bytes")
  && not(refuses("{\"zip\":[{\"name\":\"a\",\"data\":\"\",\"localExtras\":[{\"id\":1,\"zeros\":65511}]}]}", "the extra fields of a header are over 65535 bytes"))

fn test_refuses_a_directory_with_data (): bool =
  refuses("{\"zip\":[{\"name\":\"a/\",\"data\":\"\",\"directory\":true}]}", "a directory entry has no data")

(* A JSON text of an archive whose key holds n letters *)
fn refuses_long {kn,rn,wn:nat | kn <= 1000; rn <= 1000; wn <= 1000} (before: string kn, n: int, after: string rn, words: string wn): bool = let
  fun letters {k:nat} .<k>. (r: !$B.sized_rope, k: int k): void =
    if k <= 0 then () else let val () = put(r, "a") in letters(r, k - 1) end
  val r = $B.sized_rope_create()
  val () = put(r, before)
  val () = letters(r, bounded(n, 0, 1000000))
  val () = put(r, after)
  val b = blob_of_rope(r)
  val json = blob_text(b)
  val () = blob_free(b)
in
  case+ json of
  | ~TextTooLong() => false
  | ~Texted(t) =>
    (case+ value_of_text(t) of
     | ~ValueNotRead() => false
     | ~ValueRead(v) => let
         val made = data_of(v)
         val () = value_free(v)
       in
         case+ made of
         | ~DataMade(b) => let val () = blob_free(b) in false end
         | ~DataNotMade(why) => let val same = text_is(why, words) val () = text_free(why) in same end
       end)
end

fn test_refuses_a_comment_over_its_length (): bool =
  refuses_long("{\"zip\":[],\"comment\":\"", 65536, "\"}", "an archive's comment is over 65535 bytes")
  && not(refuses_long("{\"zip\":[],\"comment\":\"", 65535, "\"}", "an archive's comment is over 65535 bytes"))

fn test_refuses_a_local_name_over_its_length (): bool =
  refuses_long("{\"zip\":[{\"name\":\"a\",\"data\":\"\",\"localName\":\"", 65536, "\"}]}", "a name in the archive is over 65535 bytes")

end
