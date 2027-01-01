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

fn test_plain_book (): bool = crc_of("{\"identifier\":\"urn:uuid:11111111-2222-4333-8444-555555555555\"}") = 478034184u

fn test_raw_book (): bool = crc_of("{\"identifier\":\"urn:uuid:11111111-2222-4333-8444-555555555555\",\"rawChapters\":[{\"body\":\"<p>one</p>\",\"lang\":\"fr\",\"dir\":\"rtl\",\"head\":\"<meta name=\\\"viewport\\\" content=\\\"a\\\"/>\",\"itemref\":\"rendition:layout-pre-paginated\",\"bodyAttributes\":\"class=\\\"x\\\"\",\"properties\":\"svg\"},{\"body\":\"<p>two</p>\",\"file\":\"b%20c.xhtml\",\"overlay\":\"<smil/>\"},{\"body\":\"x\",\"absent\":true,\"entry\":\"E/x.xhtml\"}],\"damagedChapters\":[2],\"storeChapters\":true,\"toc\":[{\"label\":\"A\",\"href\":\"chapter1.xhtml\",\"children\":[{\"label\":\"B\",\"href\":\"b.xhtml\"}]}],\"pageList\":[{\"label\":\"1\",\"href\":\"c.xhtml#p1\"}],\"landmarks\":[{\"type\":\"toc\",\"label\":\"T\",\"href\":\"nav.xhtml\"},{\"type\":\"x\",\"label\":\"N\"}],\"guide\":[{\"type\":\"cover\",\"title\":\"C\",\"href\":\"c.xhtml\"}]}") = 1109027937u

fn test_epub2_book (): bool = crc_of("{\"identifier\":\"urn:uuid:11111111-2222-4333-8444-555555555555\",\"epub2\":true,\"coverImage\":true,\"rtl\":true,\"alsoNav\":true,\"storeNav\":true,\"opfDir\":\"OPS/book\",\"opfName\":\"p.opf\",\"navHref\":\"n.xhtml\",\"creatorXml\":\"<dc:creator opf:role=\\\"aut\\\">Z</dc:creator>\",\"metadata\":\"<meta name=\\\"a\\\" content=\\\"b\\\"/>\\n\",\"extraImages\":[{\"name\":\"images/a.png\",\"data\":\"QQ==\"},{\"name\":\"x.bin\",\"data\":\"R\"}],\"extraSpine\":[{\"id\":\"sp\",\"href\":\"d.xml\",\"mediaType\":\"application/x-dtbook+xml\",\"data\":\"<d/>\",\"fallback\":\"ch1\"}],\"extraFiles\":[{\"name\":\"s.css\",\"data\":\"p{}\",\"mediaType\":\"text/css\"},{\"name\":\"t.css\",\"data\":\"q{}\",\"mediaType\":\"text/css\",\"store\":true}],\"manifestOnly\":[{\"name\":\"gone.css\",\"mediaType\":\"text/css\"}],\"ncxNavMap\":\"<navPoint id=\\\"z\\\"/>\"}") = 1198621766u

fn test_svg_book (): bool = crc_of("{\"identifier\":\"urn:uuid:11111111-2222-4333-8444-555555555555\",\"svgCover\":true,\"encryptedChapters\":true,\"damagedPackage\":true,\"bomEntries\":[\"OEBPS/chapter1.xhtml\"],\"emptyPageNav\":true,\"extraEntries\":[{\"name\":\"big.bin\",\"data\":\"zz\"}]}") = 1452433173u

end
