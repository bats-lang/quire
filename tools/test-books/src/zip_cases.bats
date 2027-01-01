(* zip_cases -- the archives the zip tests write (keyword: test books) *)

#include "share/atspre_staload.hats"

#use builder as B

staload "text.sats"
staload "blob.sats"
staload "zip.sats"

#pub fun text_from {sn:nat | sn <= 524288} (s: string sn): text

#pub fun blob_from {sn:nat | sn <= 524288} (s: string sn): blob

(* Three entries: a stored one, a deflated one and a damaged one, as an EPUB's first entries are written, and a claimed one (test books) *)
#pub fun four_entries (): blob

implement text_from (s) = let
  val b = $B.create()
  val () = $B.bput(b, s)
  val @(a, n) = $B.into_arr(b)
in Text(a, n) end

implement blob_from (s) = let
  val r = $B.sized_rope_create()
  val () = put(r, s)
in blob_of_rope(r) end

implement four_entries () = let
  val r = $B.sized_rope_create()
  val es = ZipCons(text_from("mimetype"), ZipStored(), 0, blob_from("application/epub+zip"),
    ZipCons(text_from("OEBPS/a.xhtml"), ZipDeflated(), 0, blob_from("<p>one</p><p>two</p>"),
    ZipCons(text_from("OEBPS/b.xhtml"), ZipDamaged(), 0, blob_from("<p>three</p>"),
    ZipCons(text_from("OEBPS/c.bin"), ZipClaimed(), 12, blob_from("not bzip2"), ZipNil()))))
  val () = put_zip(r, es)
in blob_of_rope(r) end
