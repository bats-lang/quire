(* epub_tests: the EPUB of a description as the CRC-32 of the archive; each archive was read by Python's zipfile and its entries found the
   same as those of e2e/create-epub.js's for the same options, whose chapters, manifest and navigation text they are (keyword: test books) *)

#include "share/atspre_staload.hats"

#use builder as B

staload "text.sats"
staload "blob.sats"
staload "value.sats"
staload "epub.sats"
staload "zip_cases.sats"

$UNITTEST.run begin

fn crc_of {sn:nat | sn <= 524288} (json: string sn): uint =
  case+ value_of_text(text_from(json)) of
  | ~ValueNotRead() => 1u
  | ~ValueRead(v) => let
      val made = make_epub(v)
      val () = value_free(v)
    in
      case+ made of
      | ~EpubMade(b) => let val c = blob_crc32(b) val () = blob_free(b) in c end
      | ~EpubNotMade(why) => let val () = text_free(why) in 2u end
    end

fn test_plain_book (): bool = crc_of("{\"identifier\":\"urn:uuid:11111111-2222-4333-8444-555555555555\"}") = 2463848909u

fn test_raw_book (): bool = crc_of("{\"identifier\":\"urn:uuid:11111111-2222-4333-8444-555555555555\",\"rawChapters\":[{\"body\":\"<p>one</p>\",\"lang\":\"fr\",\"dir\":\"rtl\",\"head\":\"<meta name=\\\"viewport\\\" content=\\\"a\\\"/>\",\"itemref\":\"rendition:layout-pre-paginated\",\"bodyAttributes\":\"class=\\\"x\\\"\",\"properties\":\"svg\"},{\"body\":\"<p>two</p>\",\"file\":\"b%20c.xhtml\",\"overlay\":\"<smil/>\"},{\"body\":\"x\",\"absent\":true,\"entry\":\"E/x.xhtml\"}],\"damagedChapters\":[2],\"storeChapters\":true,\"toc\":[{\"label\":\"A\",\"href\":\"chapter1.xhtml\",\"children\":[{\"label\":\"B\",\"href\":\"b.xhtml\"}]}],\"pageList\":[{\"label\":\"1\",\"href\":\"c.xhtml#p1\"}],\"landmarks\":[{\"type\":\"toc\",\"label\":\"T\",\"href\":\"nav.xhtml\"},{\"type\":\"x\",\"label\":\"N\"}],\"guide\":[{\"type\":\"cover\",\"title\":\"C\",\"href\":\"c.xhtml\"}]}") = 990818005u

fn test_epub2_book (): bool = crc_of("{\"identifier\":\"urn:uuid:11111111-2222-4333-8444-555555555555\",\"epub2\":true,\"coverImage\":true,\"rtl\":true,\"alsoNav\":true,\"storeNav\":true,\"opfDir\":\"OPS/book\",\"opfName\":\"p.opf\",\"navHref\":\"n.xhtml\",\"creatorXml\":\"<dc:creator opf:role=\\\"aut\\\">Z</dc:creator>\",\"metadata\":\"<meta name=\\\"a\\\" content=\\\"b\\\"/>\\n\",\"extraImages\":[{\"name\":\"images/a.png\",\"data\":\"QQ==\"},{\"name\":\"x.bin\",\"data\":\"R\"}],\"extraSpine\":[{\"id\":\"sp\",\"href\":\"d.xml\",\"mediaType\":\"application/x-dtbook+xml\",\"data\":\"<d/>\",\"fallback\":\"ch1\"}],\"extraFiles\":[{\"name\":\"s.css\",\"data\":\"p{}\",\"mediaType\":\"text/css\"},{\"name\":\"t.css\",\"data\":\"q{}\",\"mediaType\":\"text/css\",\"store\":true}],\"manifestOnly\":[{\"name\":\"gone.css\",\"mediaType\":\"text/css\"}],\"ncxNavMap\":\"<navPoint id=\\\"z\\\"/>\"}") = 1388925093u

fn test_svg_book (): bool = crc_of("{\"identifier\":\"urn:uuid:11111111-2222-4333-8444-555555555555\",\"svgCover\":true,\"encryptedChapters\":true,\"damagedPackage\":true,\"bomEntries\":[\"OEBPS/chapter1.xhtml\"],\"emptyPageNav\":true,\"extraEntries\":[{\"name\":\"big.bin\",\"data\":\"zz\"}]}") = 850420018u

(* Whether a description is refused, for the reason in these words (test books) *)
fn refused_with {sn,wn:nat | sn <= 524288; wn <= 1000} (json: string sn, words: string wn): bool =
  case+ value_of_text(text_from(json)) of
  | ~ValueNotRead() => false
  | ~ValueRead(v) => let
      val made = make_epub(v)
      val () = value_free(v)
    in
      case+ made of
      | ~EpubMade(b) => let val () = blob_free(b) in false end
      | ~EpubNotMade(why) => let
          val same = text_is(why, words)
          val () = text_free(why)
        in same end
    end

fn same_book {sn,tn:nat | sn <= 524288; tn <= 524288} (json: string sn, other: string tn): bool = let
  val c = crc_of(json)
in if c > 2u then c = crc_of(other) else false end

fn test_refuses_an_unreadable_file (): bool =
  refused_with("{\"extraEntries\":[{\"name\":\"a\",\"data\":{\"concat\":[{\"file\":\"no/such/piece\"}]}}]}", "a file of a description cannot be read")

fn test_refuses_an_unreadable_body (): bool =
  refused_with("{\"rawChapters\":[{\"body\":{\"file\":\"no/such/body\"}}]}", "a file of a description cannot be read")

fn test_refuses_a_png_too_wide (): bool =
  refused_with("{\"extraImages\":[{\"name\":\"a.png\",\"data\":{\"png\":{\"width\":9000,\"height\":1}}}]}", "a png's width is 1 to 8191")

fn test_refuses_replaced_bytes_that_are_none (): bool =
  refused_with("{\"entryBytes\":{\"mimetype\":{\"hex\":\"zz\"}}}", "a hex text is pairs of digits 0-9 a-f")

(* a chapter with no body is made, its body empty *)
fn test_absent_body (): bool = same_book("{\"rawChapters\":[{\"lang\":\"fr\"}]}", "{\"rawChapters\":[{\"lang\":\"fr\",\"body\":\"\"}]}")

fn test_refuses_too_many_chapters (): bool = refused_with("{\"chapters\":5000}", "chapters: a number from 0 to 4096 is wanted")
  && refused_with("{\"extraEntries\":[{\"name\":\"a\",\"data\":\"x\",\"method\":65536}]}", "method: a number from 0 to 65535 is wanted")

fn test_refuses_a_count_over_an_int (): bool =
  refused_with("{\"chapters\":5000000000}", "chapters: a whole number below 2147483648 is wanted")

fn test_refuses_too_many_paragraphs (): bool =
  refused_with("{\"chapters\":1,\"paragraphsPerChapter\":4097}", "paragraphsPerChapter: a number from 0 to 4096 is wanted")

fn test_refuses_a_count_below_0 (): bool = refused_with("{\"chapters\":-1}", "chapters: a number from 0 to 4096 is wanted")
  && refused_with("{\"extraEntries\":[{\"name\":\"a\",\"data\":\"x\",\"method\":-1}]}", "method: a number from 0 to 65535 is wanted")

(* the defaults are of counts that are not there; a count of 0 is none *)
fn test_no_count (): bool = same_book("{}", "{\"chapters\":3,\"paragraphsPerChapter\":12}")
  && same_book("{\"chapters\":0}", "{\"chapters\":0,\"rawChapters\":[]}")
  && same_book("{\"chapters\":1,\"paragraphsPerChapter\":0}", "{\"chapters\":1,\"rawChapters\":[{\"body\":\"      <h1>Chapter 1</h1>\\n\"}]}")

fn test_refuses_a_chapter_that_is_a_text (): bool = refused_with("{\"rawChapters\":[\"<p>x</p>\"]}", "file: an object that holds it is wanted")

fn test_refuses_a_description_that_is_a_list (): bool = refused_with("[]", "title: an object that holds it is wanted")

fn test_refuses_a_head_of_bytes (): bool =
  refused_with("{\"rawChapters\":[{\"body\":\"x\",\"head\":{\"concat\":[\"<meta/>\"]}}]}", "head: a text inside the description is wanted, not another value or bytes beside it")

fn test_refuses_a_damaged_list_of_text (): bool = refused_with("{\"damagedChapters\":[\"2\"]}", "damagedChapters: a whole number below 2147483648 is wanted")

fn test_refuses_a_list_that_is_none (): bool = refused_with("{\"damagedChapters\":2}", "damagedChapters: a list is wanted")

(* an overlay long enough to be files beside the description is the overlay its bytes are *)
fn test_overlay_in_pieces (): bool =
  same_book("{\"rawChapters\":[{\"body\":\"x\",\"overlay\":{\"concat\":[\"<sm\",\"il/>\"]}}]}", "{\"rawChapters\":[{\"body\":\"x\",\"overlay\":\"<smil/>\"}]}")

fn test_refuses_contents_nested_too_deep (): bool =
  refused_with("{\"toc\":[{\"children\":[{\"children\":[{\"children\":[{\"children\":[{\"children\":[{\"children\":[{\"children\":[{\"children\":[{\"children\":[{\"label\":\"x\"}]}]}]}]}]}]}]}]}]}]}", "children: a table of contents nests them over 8 deep, or a page list has some")

fn test_refuses_an_idpf_font_without_a_key (): bool =
  refused_with("{\"identifier\":\" \",\"obfuscatedFonts\":[{\"name\":\"a.otf\",\"algorithm\":\"idpf\",\"data\":\"abc\"}]}", "an idpf font's key is the identifier, of 1 to 4096 bytes and not white space alone")

(* the font of an identifier that is no UUID is kept as it is, as the maker in JavaScript kept it *)
fn test_adobe_font_without_a_key (): bool = crc_of("{\"identifier\":\"isbn\",\"obfuscatedFonts\":[{\"name\":\"a.otf\",\"algorithm\":\"adobe\",\"data\":\"abc\"}]}") > 2u

fun letters {k:nat}{n:nat | n + k <= 524288} .<k>. (b: !$B.builder(n) >> $B.builder(n + k), k: int k): void =
  if k <= 0 then () else let val () = $B.put_byte(b, 97) in letters(b, k - 1) end

fn refused_name_of {k:nat | k <= 500000} (k: int k): bool = let
  val b = $B.create()
  val () = $B.bput(b, "{\"extraEntries\":[{\"data\":\"x\",\"name\":\"")
  val () = letters(b, k)
  val () = $B.bput(b, "\"}]}")
  val @(a, n) = $B.into_arr(b)
in
  case+ value_of_text(Text(a, n)) of
  | ~ValueNotRead() => false
  | ~ValueRead(v) => let
      val made = make_epub(v)
      val () = value_free(v)
    in
      case+ made of
      | ~EpubMade(b) => let val () = blob_free(b) in false end
      | ~EpubNotMade(why) => let val () = text_free(why) in true end
    end
end

fn test_refuses_a_name_over_65535_bytes (): bool = refused_name_of(65536)

fn test_a_name_of_65535_bytes (): bool = not(refused_name_of(65535))

(* a language that is null or empty is not written, as the maker in JavaScript did *)
fn test_no_language (): bool = same_book("{\"language\":\"\"}", "{\"language\":null}")

end
