(* epub -- an EPUB written from its description, as e2e/create-epub.js's createEpub wrote it: the package document, the navigation
   documents, the chapters and whatever else the description lists, in an archive (keyword: test books) *)

#include "share/atspre_staload.hats"

#use builder as B

staload "text.sats"
staload "blob.sats"
staload "media.sats"
staload "value.sats"
staload "data.sats"
staload "zip.sats"
staload "paths.sats"
staload "ocf.sats"

#pub datavtype epub_made =
  | EpubMade of blob
  | EpubNotMade of text

(* The EPUB the description holds; when it cannot be made, why not (test books) *)
#pub fun make_epub {s:nat} (v: !value(s)): epub_made

fn _put_f {kn,dn:nat | dn <= 1000} (r: !$B.sized_rope, v: !value_v, key: string kn, default: string dn): void = let
  val t = field_text(v, key, default)
  val () = put_text(r, t)
in text_free(t) end

fn _put_v {dn:nat | dn <= 1000} (r: !$B.sized_rope, v: !value_v, default: string dn): void = let
  val t = value_text(v, default)
  val () = put_text(r, t)
in text_free(t) end

(* A text of a literal (test books) *)
fn _lit {sn:nat | sn <= 1000} (s: string sn): text = text_of_string(s)

fn _reason {sn:nat | sn <= 1000} (why: string sn): epub_made = EpubNotMade(_lit(why))

(* The paragraphs of generated chapters (test books) *)
fn _lorem (r: !$B.sized_rope, seed: int): void = let
  val k = seed mod 8
in
  if k = 0 then put(r, "The morning sun cast long shadows across the ancient courtyard, where ivy crept along weathered stone walls that had stood for centuries. Birds sang from the tall oaks that lined the garden path, their melodies weaving through the cool autumn air. A gentle breeze carried the scent of fallen leaves and distant rain.")
  else if k = 1 then put(r, "In the library, rows upon rows of leather-bound volumes stretched from floor to ceiling, their spines gilded with titles in languages both familiar and forgotten. The reading lamps cast pools of warm light across the polished oak tables where scholars bent over manuscripts, their pens scratching softly against parchment.")
  else if k = 2 then put(r, "The village market bustled with activity as merchants called out their wares from colorful stalls draped in embroidered cloth. Fresh bread, ripe fruit, and fragrant spices filled the air with an intoxicating blend of aromas. Children darted between the crowds, laughing and chasing after each other.")
  else if k = 3 then put(r, "Beyond the harbor, the sea stretched endlessly toward the horizon, its surface shifting between shades of deep blue and emerald green. Fishing boats bobbed gently at their moorings, their hulls painted in bright primary colors that reflected in the rippling water below.")
  else if k = 4 then put(r, "The mountain path wound upward through dense forest, where ancient trees formed a canopy so thick that only scattered beams of sunlight penetrated to the mossy ground below. Each step revealed new wonders: delicate wildflowers, chattering squirrels, and the distant sound of a waterfall.")
  else if k = 5 then put(r, "As twilight descended, the city transformed into a tapestry of light. Street lamps flickered to life along cobblestone lanes, and windows glowed with the warm amber of candlelight. The evening air carried the sound of distant music, laughter from open doorways, and the gentle hum of conversation.")
  else if k = 6 then put(r, "The old clockmaker worked with meticulous precision, his magnifying glass revealing the intricate dance of gears and springs within the antique timepiece. Each component had been crafted by hand generations ago, and he treated every one with the reverence it deserved.")
  else put(r, "Rain drummed steadily against the windowpanes as the storm rolled across the valley. Lightning illuminated the landscape in brief, brilliant flashes, revealing the swollen river that rushed between the banks. Thunder echoed off the surrounding hills like the voice of the mountain itself.")
end

(* The entries so far, newest first; the archive wants them the other way (test books) *)
fun _reversed {j,k:nat} .<j>. (es: zip_entries(j), onto: zip_entries(k)): zip_entries(j + k) =
  case+ es of
  | ~ZipNil() => onto
  | ~ZipCons(name, kind, claimed, data, rest) => _reversed(rest, ZipCons(name, kind, claimed, data, onto))

fn _blob_of (r: $B.sized_rope): blob = blob_of_rope(r)

(* The kind an entry of the description is kept as: a claimed method, else damaged, else stored when asked, else deflated (test books) *)
fn _kind_of (v: !value_v): @(zip_kind, int) = let
  val method = field_int(v, "method", 0)
in
  if method > 0 then @(ZipClaimed(), method)
  else if field_is_true(v, "damaged") then @(ZipDamaged(), 0)
  else if field_is_true(v, "store") then @(ZipStored(), 0)
  else @(ZipDeflated(), 0)
end

fn _bytes_of (v: !value_v): blob = let
  val made = data_of(v)
in
  case+ made of
  | ~DataMade(b) => b
  | ~DataNotMade(why) => let val () = text_free(why) in blob_of_rope($B.sized_rope_create()) end
end

fn _push {k:nat} (acc: zip_entries(k), name: text, kind: zip_kind, claimed: int, data: blob): zip_entries(k + 1) =
  ZipCons(name, kind, claimed, data, acc)

fn _push_text {k:nat}{sn:nat | sn <= 1000} (acc: zip_entries(k), name: string sn, kind: zip_kind, data: blob): zip_entries(k + 1) =
  ZipCons(_lit(name), kind, 0, data, acc)

(* The media type of an image by its name's ending, or none (test books) *)
fn _image_type (name: !text): int = let
  val n = text_len(name)
in
  if n < 4 then 0
  else if text_ends(name, ".png") then 1
  else if text_ends(name, ".jpg") then 2
  else if text_ends(name, ".jpeg") then 2
  else if text_ends(name, ".svg") then 3
  else 0
end

(* A list of entries of a table of contents as the nav document's items; fuel is how many levels of children it takes (test books) *)
fun _nav_items {k,n,i:nat | i <= n} .<k, n - i + 1>. (r: !$B.sized_rope, es: !value_v, i: int i, n: int n, fuel: int k): void =
  if i >= n then ()
  else let
    val e = list_item(es, i)
    val () = put(r, "<li><a href=\"")
    val () = _put_f(r, e, "href", "")
    val () = put(r, "\">")
    val () = _put_f(r, e, "label", "")
    val () = put(r, "</a>")
    val kids = field(e, "children")
    val cn = list_length(kids)
    val () = (if cn > 0 then (if fuel > 0 then let
        val () = put(r, "<ol>")
        val () = _nav_items(r, kids, 0, cn, fuel - 1)
      in put(r, "</ol>") end else ()) else ()): void
    val () = put(r, "</li>\n")
    val () = value_free(kids)
    val () = value_free(e)
  in _nav_items(r, es, i + 1, n, fuel) end

(* The same as the NCX's navPoints, numbered as they come (test books) *)
fun _ncx_items {k,n,i,o:nat | i <= n} .<k, n - i + 1>. (r: !$B.sized_rope, es: !value_v, i: int i, n: int n, fuel: int k, order: int o): [m:nat] int m =
  if i >= n then order
  else let
    val e = list_item(es, i)
    val order1 = order + 1
    val () = put(r, "<navPoint id=\"np")
    val () = put_nat(r, order1)
    val () = put(r, "\" playOrder=\"")
    val () = put_nat(r, order1)
    val () = put(r, "\"><navLabel><text>")
    val () = _put_f(r, e, "label", "")
    val () = put(r, "</text></navLabel><content src=\"")
    val () = _put_f(r, e, "href", "")
    val () = put(r, "\"/>")
    val kids = field(e, "children")
    val cn = list_length(kids)
    val order2 = (if cn > 0 then (if fuel > 0 then _ncx_items(r, kids, 0, cn, fuel - 1, order1) else order1) else order1): [m:nat] int m
    val () = put(r, "</navPoint>\n")
    val () = value_free(kids)
    val () = value_free(e)
  in _ncx_items(r, es, i + 1, n, fuel, order2) end

fun _page_targets {n,i:nat | i <= n} .<n - i>. (r: !$B.sized_rope, es: !value_v, i: int i, n: int n): void =
  if i >= n then ()
  else let
    val e = list_item(es, i)
    val () = (if i > 0 then put(r, "\n") else ()): void
    val () = put(r, "<pageTarget id=\"pt")
    val () = put_nat(r, i)
    val () = put(r, "\" type=\"normal\" value=\"")
    val () = put_nat(r, i + 1)
    val () = put(r, "\"><navLabel><text>")
    val () = _put_f(r, e, "label", "")
    val () = put(r, "</text></navLabel><content src=\"")
    val () = _put_f(r, e, "href", "")
    val () = put(r, "\"/></pageTarget>")
    val () = value_free(e)
  in _page_targets(r, es, i + 1, n) end

fn _put_href (r: !$B.sized_rope, e: !value_v): void = let
  val target = field_text(e, "href", "")
  val () = (if text_len(target) > 0 then let
      val () = put(r, " href=\"")
      val () = put_text(r, target)
    in put(r, "\"") end else ()): void
in text_free(target) end

fun _landmarks {n,i:nat | i <= n} .<n - i>. (r: !$B.sized_rope, es: !value_v, i: int i, n: int n): void =
  if i >= n then ()
  else let
    val e = list_item(es, i)
    val () = put(r, "<li><a epub:type=\"")
    val () = _put_f(r, e, "type", "")
    val () = put(r, "\"")
    val () = _put_href(r, e)
    val () = put(r, ">")
    val () = _put_f(r, e, "label", "")
    val () = put(r, "</a></li>\n")
    val () = value_free(e)
  in _landmarks(r, es, i + 1, n) end

fun _guide {n,i:nat | i <= n} .<n - i>. (r: !$B.sized_rope, es: !value_v, i: int i, n: int n): void =
  if i >= n then ()
  else let
    val e = list_item(es, i)
    val () = put(r, "    <reference type=\"")
    val () = _put_f(r, e, "type", "")
    val () = put(r, "\" title=\"")
    val () = _put_f(r, e, "title", "")
    val () = put(r, "\" href=\"")
    val () = _put_f(r, e, "href", "")
    val () = put(r, "\"/>\n")
    val () = value_free(e)
  in _guide(r, es, i + 1, n) end

(* The table of contents of the description: its own, or one entry for each chapter (test books) *)
fn _default_toc (r: !$B.sized_rope, count: int): void = let
  fun loop {n,i:nat | i <= n} .<n - i>. (r: !$B.sized_rope, i: int i, n: int n): void =
    if i >= n then ()
    else let
      val () = put(r, "<li><a href=\"chapter")
      val () = put_nat(r, i + 1)
      val () = put(r, ".xhtml\">Chapter ")
      val () = put_nat(r, i + 1)
      val () = put(r, "</a></li>\n")
    in loop(r, i + 1, n) end
  val n = bounded(count, 0, 4096)
in loop(r, 0, n) end

(* The text of a key that is absent, else what it holds (test books) *)
fn _field_or {kn,dn:nat | dn <= 1000} (v: !value_v, key: string kn, fallback: string dn): text =
  if field_present(v, key) then field_text(v, key, "") else text_of_string(fallback)

(* The text of a key that is absent or empty: the fallback (as JavaScript's || did) (test books) *)
fn _field_filled {kn,dn:nat | dn <= 1000} (v: !value_v, key: string kn, fallback: string dn): text = let
  val t = field_text(v, key, "")
in
  if text_len(t) > 0 then t else let val () = text_free(t) in text_of_string(fallback) end
end

(* The navigation points of the default table of contents, one for each chapter (test books) *)
fn _default_ncx (r: !$B.sized_rope, count: int): void = let
  fun loop {n,i:nat | i <= n} .<n - i>. (r: !$B.sized_rope, i: int i, n: int n): void =
    if i >= n then ()
    else let
      val () = put(r, "<navPoint id=\"np")
      val () = put_nat(r, i + 1)
      val () = put(r, "\" playOrder=\"")
      val () = put_nat(r, i + 1)
      val () = put(r, "\"><navLabel><text>Chapter ")
      val () = put_nat(r, i + 1)
      val () = put(r, "</text></navLabel><content src=\"chapter")
      val () = put_nat(r, i + 1)
      val () = put(r, ".xhtml\"/></navPoint>\n")
    in loop(r, i + 1, n) end
  val n = bounded(count, 0, 4096)
in loop(r, 0, n) end

(* Whether the list holds the number (test books) *)
fun _has_int {n,i:nat | i <= n} .<n - i>. (l: !value_v, x: int, i: int i, n: int n): bool =
  if i >= n then false
  else let
    val e = list_item(l, i)
    val same = (value_int(e, ~1) = x)
    val () = value_free(e)
  in if same then true else _has_int(l, x, i + 1, n) end

(* Whether the list holds the text (test books) *)
fun _has_text {n,i:nat | i <= n} .<n - i>. (l: !value_v, x: !text, i: int i, n: int n): bool =
  if i >= n then false
  else let
    val e = list_item(l, i)
    val t = value_text(e, "")
    val same = (text_order(t, x) = 0)
    val () = text_free(t)
    val () = value_free(e)
  in if same then true else _has_text(l, x, i + 1, n) end

fn _with_bom (b: blob): blob = let
  val r = $B.sized_rope_create()
  val () = put_low(r, 239)
  val () = put_low(r, 187)
  val () = put_low(r, 191)
  val () = put_blob(r, b)
  val () = blob_free(b)
in blob_of_rope(r) end

(* The chapter's paragraphs of filler, from the one after p (test books) *)
fun _paragraphs {n,i:nat | i <= n} .<n - i>. (r: !$B.sized_rope, chapter: int, i: int i, n: int n): void =
  if i >= n then ()
  else let
    val () = put(r, "      <p>")
    val () = _lorem(r, chapter * 100 + i)
    val () = put(r, "</p>\n")
  in _paragraphs(r, chapter, i + 1, n) end

(* A chapter's XHTML: the body the description gives, or a heading and filler paragraphs (test books) *)
fn _chapter_blob {c:nat} (v: !value_v, given: !value_v, chapter: int c): blob = let
  val r = $B.sized_rope_create()
  val epub2 = field_is_true(v, "epub2")
  val cover = field_is_true(v, "coverImage")
  val wanted = field_int(v, "paragraphsPerChapter", 0)
  val own = not(value_is_null(given))
  val lang = field_text(given, "lang", "")
  val dir = field_text(given, "dir", "")
  val head = field_text(given, "head", "")
  val attributes = field_text(given, "bodyAttributes", "")
  val body = field_text(given, "body", "")
  val () = put(r, "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n")
  val () = (if epub2 then put(r, "<!DOCTYPE html PUBLIC \"-//W3C//DTD XHTML 1.1//EN\" \"http://www.w3.org/TR/xhtml11/DTD/xhtml11.dtd\">") else put(r, "<!DOCTYPE html>")): void
  val () = put(r, "\n<html xmlns=\"http://www.w3.org/1999/xhtml\" xmlns:epub=\"http://www.idpf.org/2007/ops\"")
  val () = (if text_len(lang) > 0 then let
      val () = put(r, " xml:lang=\"")
      val () = put_text(r, lang)
      val () = put(r, "\" lang=\"")
      val () = put_text(r, lang)
    in put(r, "\"") end else ()): void
  val () = (if text_len(dir) > 0 then let
      val () = put(r, " dir=\"")
      val () = put_text(r, dir)
    in put(r, "\"") end else ()): void
  val () = put(r, ">\n<head><title>Chapter ")
  val () = put_nat(r, chapter)
  val () = put(r, "</title>")
  val () = put_text(r, head)
  val () = put(r, "</head>\n<body")
  val () = (if text_len(attributes) > 0 then let
      val () = put(r, " ")
    in put_text(r, attributes) end else ()): void
  val () = put(r, ">\n")
  val () = (if own then put_text(r, body) else let
      val () = put(r, "      ")
      val () = (if cover then (if chapter = 1 then put(r, "<img src=\"images/cover.png\" alt=\"Cover\" />\n") else ()) else ()): void
      val () = put(r, "<h1>Chapter ")
      val () = put_nat(r, chapter)
      val () = put(r, "</h1>\n")
    in _paragraphs(r, chapter, 0, bounded((if wanted > 0 then wanted else 12), 0, 4096)) end): void
  val () = put(r, "\n</body>\n</html>")
  val () = text_free(lang)
  val () = text_free(dir)
  val () = text_free(head)
  val () = text_free(attributes)
  val () = text_free(body)
in blob_of_rope(r) end

(* The manifest's and the spine's lines of the chapters, and of the media overlay that a chapter names (test books) *)
fun _chapter_items {n,i:nat | i <= n} .<n - i>. (mf: !$B.sized_rope, sp: !$B.sized_rope, raw: !value_v, i: int i, n: int n): void =
  if i >= n then ()
  else let
    val given = list_item(raw, i)
    val overlay = field_has_text(given, "overlay")
    val () = (if overlay then let
        val () = put(mf, "    <item id=\"mo")
        val () = put_nat(mf, i + 1)
        val () = put(mf, "\" href=\"chapter")
        val () = put_nat(mf, i + 1)
      in put(mf, ".smil\" media-type=\"application/smil+xml\"/>\n") end else ()): void
    val () = put(mf, "    <item id=\"ch")
    val () = put_nat(mf, i + 1)
    val () = put(mf, "\" href=\"")
    val file = field_text(given, "file", "")
    val () = (if text_len(file) > 0 then put_text(mf, file) else let
        val () = put(mf, "chapter")
        val () = put_nat(mf, i + 1)
      in put(mf, ".xhtml") end): void
    val () = text_free(file)
    val () = put(mf, "\" media-type=\"application/xhtml+xml\"")
    val properties = field_text(given, "properties", "")
    val () = (if text_len(properties) > 0 then let
        val () = put(mf, " properties=\"")
        val () = put_text(mf, properties)
      in put(mf, "\"") end else ()): void
    val () = text_free(properties)
    val () = (if overlay then let
        val () = put(mf, " media-overlay=\"mo")
        val () = put_nat(mf, i + 1)
      in put(mf, "\"") end else ()): void
    val () = put(mf, "/>\n")
    val () = put(sp, "    <itemref idref=\"ch")
    val () = put_nat(sp, i + 1)
    val () = put(sp, "\"")
    val itemref = field_text(given, "itemref", "")
    val () = (if text_len(itemref) > 0 then let
        val () = put(sp, " properties=\"")
        val () = put_text(sp, itemref)
      in put(sp, "\"") end else ()): void
    val () = text_free(itemref)
    val () = put(sp, "/>\n")
    val () = value_free(given)
  in _chapter_items(mf, sp, raw, i + 1, n) end

(* The manifest lines of images the description lists, those with a media type by their name's ending (test books) *)
fun _image_items {n,i:nat | i <= n} .<n - i>. (mf: !$B.sized_rope, images: !value_v, i: int i, n: int n): void =
  if i >= n then ()
  else let
    val e = list_item(images, i)
    val name = field_text(e, "name", "")
    val kind = _image_type(name)
    val () = (if kind > 0 then let
        val () = put(mf, "    <item id=\"extra-img")
        val () = put_nat(mf, i)
        val () = put(mf, "\" href=\"")
        val () = put_text(mf, name)
        val () = put(mf, "\" media-type=\"")
        val () = (if kind = 1 then put(mf, "image/png") else (if kind = 2 then put(mf, "image/jpeg") else put(mf, "image/svg+xml"))): void
      in put(mf, "\"/>\n") end else ()): void
    val () = text_free(name)
    val () = value_free(e)
  in _image_items(mf, images, i + 1, n) end

(* The manifest and spine lines of the spine items of other kinds (test books) *)
fun _spine_items {n,i:nat | i <= n} .<n - i>. (mf: !$B.sized_rope, sp: !$B.sized_rope, items: !value_v, i: int i, n: int n): void =
  if i >= n then ()
  else let
    val e = list_item(items, i)
    val () = put(mf, "    <item id=\"")
    val () = _put_f(mf, e, "id", "")
    val () = put(mf, "\" href=\"")
    val () = _put_f(mf, e, "href", "")
    val () = put(mf, "\" media-type=\"")
    val () = _put_f(mf, e, "mediaType", "")
    val () = put(mf, "\"")
    val fallback = field_text(e, "fallback", "")
    val () = (if text_len(fallback) > 0 then let
        val () = put(mf, " fallback=\"")
        val () = put_text(mf, fallback)
      in put(mf, "\"") end else ()): void
    val () = text_free(fallback)
    val () = put(mf, "/>\n")
    val () = put(sp, "    <itemref idref=\"")
    val () = _put_f(sp, e, "id", "")
    val () = put(sp, "\"/>\n")
    val () = value_free(e)
  in _spine_items(mf, sp, items, i + 1, n) end

(* The manifest lines of files: ids from the prefix and the number first, media type as given, or font/otf when it is not (test books) *)
fun _file_items {n,i,f:nat | i <= n} .<n - i>. (mf: !$B.sized_rope, files: !value_v, manifest_only: bool, first: int f, fallback_type: int, i: int i, n: int n): void =
  if i >= n then ()
  else let
    val e = list_item(files, i)
    val () = put(mf, "    <item id=\"")
    val () = (if manifest_only then put(mf, "y") else put(mf, "x")): void
    val () = put_nat(mf, first + i)
    val () = put(mf, "\" href=\"")
    val () = _put_f(mf, e, "name", "")
    val () = put(mf, "\" media-type=\"")
    val () = (if fallback_type > 0 then (if field_has_text(e, "mediaType") then _put_f(mf, e, "mediaType", "") else put(mf, "font/otf")) else _put_f(mf, e, "mediaType", "")): void
    val () = put(mf, "\"/>\n")
    val () = value_free(e)
  in _file_items(mf, files, manifest_only, first, fallback_type, i + 1, n) end

(* The nav document: the table of contents, and the page list and landmarks when the description has them (test books) *)
fn _nav_blob (v: !value_v, count: int): blob = let
  val r = $B.sized_rope_create()
  val toc = field(v, "toc")
  val pages = field(v, "pageList")
  val marks = field(v, "landmarks")
  val pn = list_length(pages)
  val mn = list_length(marks)
  val tn = list_length(toc)
  val own = not(value_is_null(toc))
  val empty_pages = field_is_true(v, "emptyPageNav")
  val () = put(r, "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<!DOCTYPE html>\n<html xmlns=\"http://www.w3.org/1999/xhtml\" xmlns:epub=\"http://www.idpf.org/2007/ops\">\n<head><title>Table of Contents</title></head>\n<body>\n  <nav epub:type=\"toc\">\n    <ol>\n")
  val () = (if own then _nav_items(r, toc, 0, tn, 8) else _default_toc(r, count)): void
  val () = put(r, "    </ol>\n  </nav>\n")
  val () = (if pn > 0 then let
      val () = put(r, "  <nav epub:type=\"page-list\" hidden=\"\">\n    <ol>\n")
      val () = _nav_items(r, pages, 0, pn, 0)
    in put(r, "    </ol>\n  </nav>\n") end else (if empty_pages then put(r, "  <nav epub:type=\"page-list\" hidden=\"\">\n    <ol>\n    </ol>\n  </nav>\n") else ())): void
  val () = (if mn > 0 then let
      val () = put(r, "  <nav epub:type=\"landmarks\" hidden=\"\">\n    <ol>\n")
      val () = _landmarks(r, marks, 0, mn)
    in put(r, "    </ol>\n  </nav>\n") end else ()): void
  val () = put(r, "</body>\n</html>")
  val () = value_free(toc)
  val () = value_free(pages)
  val () = value_free(marks)
in blob_of_rope(r) end

(* The NCX: the navigation points (the description's own map, else its table of contents, else one for each chapter) and the page list (test books) *)
fn _ncx_blob (v: !value_v, identifier: !text, title: !text, count: int): blob = let
  val r = $B.sized_rope_create()
  val toc = field(v, "toc")
  val pages = field(v, "pageList")
  val pn = list_length(pages)
  val tn = list_length(toc)
  val own = not(value_is_null(toc))
  val map_given = field_present(v, "ncxNavMap")
  val map_text = field_text(v, "ncxNavMap", "")
  val () = put(r, "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<ncx xmlns=\"http://www.daisy.org/z3986/2005/ncx/\" version=\"2005-1\">\n<head><meta name=\"dtb:uid\" content=\"")
  val () = put_text(r, identifier)
  val () = put(r, "\"/></head><docTitle><text>")
  val () = put_text(r, title)
  val () = put(r, "</text></docTitle>\n<navMap>\n")
  val () = (if map_given then put_text(r, map_text) else (if own then let val _ = _ncx_items(r, toc, 0, tn, 8, 0) in () end else _default_ncx(r, count))): void
  val () = put(r, "</navMap>\n")
  val () = (if pn > 0 then let
      val () = put(r, "<pageList>")
      val () = _page_targets(r, pages, 0, pn)
    in put(r, "</pageList>\n") end else ()): void
  val () = put(r, "</ncx>")
  val () = text_free(map_text)
  val () = value_free(toc)
  val () = value_free(pages)
in blob_of_rope(r) end

(* The package document (test books) *)
fn _opf_blob (v: !value_v, identifier: !text, title: !text, epub2: bool, use_ncx: bool, cover: bool, manifest: !blob, spine: !blob): blob = let
  val r = $B.sized_rope_create()
  val author = _field_filled(v, "author", "Test Author")
  val creator = field_text(v, "creatorXml", "")
  val language_given = field_present(v, "language")
  val language_field = field(v, "language")
  val language_nothing = value_is_null(language_field)
  val language_null = (if language_given then language_nothing else false): bool
  val language = (if language_given then value_text(language_field, "") else text_of_string("en")): text
  val metadata = field_text(v, "metadata", "")
  val guide = field(v, "guide")
  val gn = list_length(guide)
  val rtl = field_is_true(v, "rtl")
  val () = put(r, "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<package xmlns=\"http://www.idpf.org/2007/opf\" version=\"")
  val () = (if epub2 then put(r, "2.0") else put(r, "3.0")): void
  val () = put(r, "\" unique-identifier=\"uid\"")
  val () = (if epub2 then put(r, " xmlns:opf=\"http://www.idpf.org/2007/opf\"") else ()): void
  val () = put(r, ">\n  <metadata xmlns:dc=\"http://purl.org/dc/elements/1.1/\">\n    <dc:title>")
  val () = put_text(r, title)
  val () = put(r, "</dc:title>\n    ")
  val () = (if text_len(creator) > 0 then put_text(r, creator) else let
      val () = put(r, "<dc:creator>")
      val () = put_text(r, author)
    in put(r, "</dc:creator>") end): void
  val () = put(r, "\n")
  val () = (if language_null then () else let
      val () = put(r, "    <dc:language>")
      val () = put_text(r, language)
    in put(r, "</dc:language>\n") end): void
  val () = put(r, "    <dc:identifier id=\"uid\">")
  val () = put_text(r, identifier)
  val () = put(r, "</dc:identifier>\n")
  val () = (if epub2 then () else put(r, "    <meta property=\"dcterms:modified\">2026-01-01T00:00:00Z</meta>\n")): void
  val () = (if epub2 then (if cover then put(r, "    <meta name=\"cover\" content=\"cover-img\"/>\n") else ()) else ()): void
  val () = put_text(r, metadata)
  val () = put(r, "  </metadata>\n  <manifest>\n")
  val () = put_blob(r, manifest)
  val () = put(r, "  </manifest>\n  <spine")
  val () = (if use_ncx then put(r, " toc=\"ncx\"") else ()): void
  val () = (if rtl then put(r, " page-progression-direction=\"rtl\"") else ()): void
  val () = put(r, ">\n")
  val () = put_blob(r, spine)
  val () = put(r, "  </spine>\n")
  val () = (if gn > 0 then let
      val () = put(r, "  <guide>\n")
      val () = _guide(r, guide, 0, gn)
    in put(r, "  </guide>\n") end else ()): void
  val () = put(r, "</package>")
  val () = text_free(author)
  val () = text_free(creator)
  val () = text_free(language)
  val () = text_free(metadata)
  val () = value_free(language_field)
  val () = value_free(guide)
in blob_of_rope(r) end

fn _blob_of_text (t: !text): blob = let
  val r = $B.sized_rope_create()
  val () = put_text(r, t)
in blob_of_rope(r) end

(* The bytes a description's key names (test books) *)
fn _data_field {kn:nat} (v: !value_v, key: string kn): blob = let
  val d = field(v, key)
  val b = _bytes_of(d)
  val () = value_free(d)
in b end

(* The name of a chapter's file inside the package's directory: the description's, or chapter<i>.xhtml (test books) *)
fn _chapter_file {c:nat} (given: !value_v, chapter: int c): text = let
  val file = field_text(given, "file", "")
in
  if text_len(file) > 0 then file else let
    val () = text_free(file)
    val r = $B.sized_rope_create()
    val () = put(r, "chapter")
    val () = put_nat(r, chapter)
    val () = put(r, ".xhtml")
    val b = blob_of_rope(r)
    val t = blob_text(b)
    val () = blob_free(b)
  in t end
end

(* The overlays' SMIL entries, named chapter<i>.smil in the package's directory (test books) *)
fun _overlay_entries {n,i:nat | i <= n} .<n - i>. (dir: !text, raw: !value_v, i: int i, n: int n, acc: zip_entries_v): zip_entries_v =
  if i >= n then acc
  else let
    val given = list_item(raw, i)
    val has = field_has_text(given, "overlay")
    val acc2 = (if has then let
        val r = $B.sized_rope_create()
        val () = put(r, "chapter")
        val () = put_nat(r, i + 1)
        val () = put(r, ".smil")
        val nb = blob_of_rope(r)
        val short = blob_text(nb)
        val () = blob_free(nb)
        val name = inbook(dir, short)
        val () = text_free(short)
      in ZipCons(name, ZipDeflated(), 0, _data_field(given, "overlay"), acc) end else acc): zip_entries_v
    val () = value_free(given)
  in _overlay_entries(dir, raw, i + 1, n, acc2) end

(* The entries of the chapters, in the archive's order; k counts those made so far (it seeds an encrypted chapter's bytes) (test books) *)
fun _chapter_entries {n,i:nat | i <= n} .<n - i>. (v: !value_v, dir: !text, raw: !value_v, damaged: !value_v, i: int i, n: int n, k: int, acc: zip_entries_v): @(zip_entries_v, int) =
  if i >= n then @(acc, k)
  else let
    val given = list_item(raw, i)
    val absent = field_is_true(given, "absent")
    val own = not(value_is_null(given))
    val dn = list_length(damaged)
  in
    if (own andalso absent) then let val () = value_free(given) in _chapter_entries(v, dir, raw, damaged, i + 1, n, k, acc) end
    else let
      val entry = field_text(given, "entry", "")
      val file = _chapter_file(given, i + 1)
      val name = (if text_len(entry) > 0 then text_of_string("") else inbook(dir, file)): text
      val name2 = (if text_len(entry) > 0 then let val () = text_free(name) in entry end else let val () = text_free(entry) in name end): text
      val () = text_free(file)
      val data0 = _chapter_blob(v, given, i + 1)
      val is_damaged = _has_int(damaged, i + 1, 0, dn)
      val enc = field_is_true(v, "encryptedChapters")
      val data = (if enc then let
          val size = blob_size(data0)
          val () = blob_free(data0)
        in random_bytes(bounded(size, 0, 16777216), g0int2uint_int_uint(1000 + k)) end else data0): blob
      val stored = (if enc then true else field_is_true(v, "storeChapters")): bool
      val kind = (if is_damaged then ZipDamaged() else (if stored then ZipStored() else ZipDeflated())): zip_kind
      val () = value_free(given)
    in _chapter_entries(v, dir, raw, damaged, i + 1, n, k + 1, ZipCons(name2, kind, 0, data, acc)) end
  end

(* The entries of the spine items of other kinds, kept as the chapters are (test books) *)
fun _spine_entries {n,i:nat | i <= n} .<n - i>. (v: !value_v, dir: !text, items: !value_v, i: int i, n: int n, k: int, acc: zip_entries_v): zip_entries_v =
  if i >= n then acc
  else let
    val e = list_item(items, i)
    val href = field_text(e, "href", "")
    val name = inbook(dir, href)
    val () = text_free(href)
    val data0 = _data_field(e, "data")
    val enc = field_is_true(v, "encryptedChapters")
    val data = (if enc then let
        val size = blob_size(data0)
        val () = blob_free(data0)
      in random_bytes(bounded(size, 0, 16777216), g0int2uint_int_uint(1000 + k)) end else data0): blob
    val stored = (if enc then true else field_is_true(v, "storeChapters")): bool
    val () = value_free(e)
  in _spine_entries(v, dir, items, i + 1, n, k + 1, ZipCons(name, (if stored then ZipStored() else ZipDeflated()), 0, data, acc)) end

(* How an entry of a list is named: in the package's directory (0), as it is (1), or in META-INF (2) *)
fun _listed_entries {n,i:nat | i <= n} .<n - i>. (mode: int, dir: !text, files: !value_v, i: int i, n: int n, acc: zip_entries_v): zip_entries_v =
  if i >= n then acc
  else let
    val e = list_item(files, i)
    val given = field_text(e, "name", "")
    val name = (if mode = 0 then inbook(dir, given) else (if mode = 1 then text_of_string("") else text_of_string("META-INF/"))): text
    val name2 = (if mode = 0 then let val () = text_free(given) in name end else (if mode = 1 then let val () = text_free(name) in given end else let
        val r = $B.sized_rope_create()
        val () = put_text(r, name)
        val () = put_text(r, given)
        val nb = blob_of_rope(r)
        val joined = blob_text(nb)
        val () = blob_free(nb)
        val () = text_free(name)
        val () = text_free(given)
      in joined end)): text
    val data = _data_field(e, "data")
    val @(kind0, claimed) = _kind_of(e)
    val kind = (if mode = 2 then ZipStored() else kind0): zip_kind
    val () = value_free(e)
  in _listed_entries(mode, dir, files, i + 1, n, ZipCons(name2, kind, claimed, data, acc)) end

fn _masked_data (algorithm: !text, data: blob, identifier: !text): blob =
  if text_is(algorithm, "idpf") then (case+ mask_idpf(data, identifier) of
    | ~Masked(m) => let val () = blob_free(data) in m end
    | ~NoKey() => data)
  else if text_is(algorithm, "adobe") then (case+ mask_adobe(data, identifier) of
    | ~Masked(m) => let val () = blob_free(data) in m end
    | ~NoKey() => data)
  else data

(* The fonts the package masks, stored in the package's directory (test books) *)
fun _font_entries {n,i:nat | i <= n} .<n - i>. (dir: !text, identifier: !text, fonts: !value_v, i: int i, n: int n, acc: zip_entries_v): zip_entries_v =
  if i >= n then acc
  else let
    val e = list_item(fonts, i)
    val given = field_text(e, "name", "")
    val name = inbook(dir, given)
    val () = text_free(given)
    val algorithm = field_text(e, "algorithm", "")
    val data = _masked_data(algorithm, _data_field(e, "data"), identifier)
    val () = text_free(algorithm)
    val () = value_free(e)
  in _font_entries(dir, identifier, fonts, i + 1, n, ZipCons(name, ZipStored(), 0, data, acc)) end

(* The resources encryption.xml lists for the fonts: the URI of each and the algorithm's (test books) *)
fun _font_items {n,i:nat | i <= n} .<n - i>. (dir: !text, fonts: !value_v, i: int i, n: int n): encrypted(n - i) =
  if i >= n then EncryptedNil()
  else let
    val e = list_item(fonts, i)
    val given = field_text(e, "name", "")
    val uri = inbook(dir, given)
    val () = text_free(given)
    val algorithm = field_text(e, "algorithm", "")
    val named = (if text_is(algorithm, "idpf") then text_of_string("http://www.idpf.org/2008/embedding") else (if text_is(algorithm, "adobe") then text_of_string("http://ns.adobe.com/pdf/enc#RC") else text_of_string(""))): text
    val algorithm_uri = (if text_len(named) > 0 then let val () = text_free(algorithm) in named end else let val () = text_free(named) in algorithm end): text
    val () = value_free(e)
  in EncryptedCons(uri, algorithm_uri, _font_items(dir, fonts, i + 1, n)) end

(* The entries as the archive holds them, oldest first: an entry's bytes replaced or given a byte order mark when the description says so (test books) *)
fun _finish {j,k:nat} .<j>. (replaced: !value_v, marked: !value_v, es: zip_entries(j), onto: zip_entries(k)): zip_entries(j + k) =
  case+ es of
  | ~ZipNil() => onto
  | ~ZipCons(name, kind, claimed, data, rest) => let
      val other = field_by(replaced, name)
      val data1 = (if value_is_null(other) then data else let val () = blob_free(data) in _bytes_of(other) end): blob
      val () = value_free(other)
      val mn = list_length(marked)
      val data2 = (if _has_text(marked, name, 0, mn) then _with_bom(data1) else data1): blob
    in _finish(replaced, marked, rest, ZipCons(name, kind, claimed, data2, onto)) end

fn _literal {sn:nat} (s: string sn): blob = let
  val r = $B.sized_rope_create()
  val () = put(r, s)
in blob_of_rope(r) end

(* META-INF/encryption.xml for the masked fonts, when there are any (test books) *)
fn _encryption_entry {n:nat} (dir: !text, fonts: !value_v, n: int n, acc: zip_entries_v): zip_entries_v =
  if n > 0 then let
    val items = _font_items(dir, fonts, 0, n)
    val r = $B.sized_rope_create()
    val nothing = text_empty()
    val nothing2 = text_empty()
    val () = put_encryption_xml(r, items, nothing, nothing2)
    val () = text_free(nothing)
    val () = text_free(nothing2)
    val () = encrypted_free(items)
  in _push_text(acc, "META-INF/encryption.xml", ZipStored(), blob_of_rope(r)) end
  else acc

fn _count_of (raw: !value_v, numbered: int): [n:nat] int n =
  if value_is_null(raw) then bounded(numbered, 0, 4096) else list_length(raw)

fn _inbook_literal {sn:nat | sn <= 1000} (dir: !text, s: string sn): text = let
  val h = text_of_string(s)
  val t = inbook(dir, h)
  val () = text_free(h)
in t end

(* The entries of the images the description lists, stored (test books) *)
fun _image_entries {n,i:nat | i <= n} .<n - i>. (dir: !text, images: !value_v, i: int i, n: int n, acc: zip_entries_v): zip_entries_v =
  if i >= n then acc
  else let
    val e = list_item(images, i)
    val given = field_text(e, "name", "")
    val name = inbook(dir, given)
    val () = text_free(given)
    val data = _data_field(e, "data")
    val () = value_free(e)
  in _image_entries(dir, images, i + 1, n, ZipCons(name, ZipStored(), 0, data, acc)) end

implement make_epub (v) = let
  val epub2 = field_is_true(v, "epub2")
  val use_ncx = (if epub2 then true else field_is_true(v, "ncx")): bool
  val title = _field_filled(v, "title", "Test Book")
  val identifier = _field_or(v, "identifier", "urn:uuid:00000000-0000-4000-8000-000000000000")
  val dir = _field_or(v, "opfDir", "OEBPS")
  val opf_name = _field_filled(v, "opfName", "content.opf")
  val nav_href = _field_filled(v, "navHref", "nav.xhtml")
  val opf_path = inbook(dir, opf_name)
  val raw = field(v, "rawChapters")
  val wanted = field_int(v, "chapters", 0)
  val numbered = (if wanted > 0 then wanted else 3): int
  val count = _count_of(raw, numbered)
  val cover = field_is_true(v, "coverImage")
  val svg = field_is_true(v, "svgCover")
  val extra_images = field(v, "extraImages")
  val extra_spine = field(v, "extraSpine")
  val extra_files = field(v, "extraFiles")
  val fonts = field(v, "obfuscatedFonts")
  val only = field(v, "manifestOnly")
  val meta_inf = field(v, "metaInf")
  val extra_entries = field(v, "extraEntries")
  val damaged = field(v, "damagedChapters")
  val replaced = field(v, "entryBytes")
  val marked = field(v, "bomEntries")
  val images_n = list_length(extra_images)
  val spine_n = list_length(extra_spine)
  val files_n = list_length(extra_files)
  val fonts_n = list_length(fonts)
  val only_n = list_length(only)
  val meta_n = list_length(meta_inf)
  val extra_n = list_length(extra_entries)
  (* the manifest and the spine *)
  val mf = $B.sized_rope_create()
  val sp = $B.sized_rope_create()
  val () = (if svg then let
      val () = put(mf, "    <item id=\"coverpage-wrapper\" href=\"wrap0000.xhtml\" media-type=\"application/xhtml+xml\" properties=\"svg\"/>\n")
      val () = put(mf, "    <item id=\"cover-img\" href=\"images/cover.png\" media-type=\"image/png\" properties=\"cover-image\"/>\n")
    in put(sp, "    <itemref idref=\"coverpage-wrapper\"/>\n") end else ()): void
  val () = _chapter_items(mf, sp, raw, 0, count)
  val () = _image_items(mf, extra_images, 0, images_n)
  val () = _spine_items(mf, sp, extra_spine, 0, spine_n)
  val () = (if cover then (if epub2 then put(mf, "    <item id=\"cover-img\" href=\"images/cover.png\" media-type=\"image/png\"/>\n") else put(mf, "    <item id=\"cover-img\" href=\"images/cover.png\" media-type=\"image/png\" properties=\"cover-image\"/>\n")) else ()): void
  val () = _file_items(mf, extra_files, false, 0, 0, 0, files_n)
  val () = _file_items(mf, fonts, false, files_n, 1, 0, fonts_n)
  val () = _file_items(mf, only, true, 0, 0, 0, only_n)
  val () = (if use_ncx then let
      val () = put(mf, "    <item id=\"ncx\" href=\"toc.ncx\" media-type=\"application/x-dtbncx+xml\"/>\n")
    in (if field_is_true(v, "alsoNav") then let
        val () = put(mf, "    <item id=\"nav\" href=\"")
        val () = put_text(mf, nav_href)
      in put(mf, "\" media-type=\"application/xhtml+xml\" properties=\"nav\"/>\n") end else ()) end else let
      val () = put(mf, "    <item id=\"nav\" href=\"")
      val () = put_text(mf, nav_href)
    in put(mf, "\" media-type=\"application/xhtml+xml\" properties=\"nav\"/>\n") end): void
  val mfb = blob_of_rope(mf)
  val spb = blob_of_rope(sp)
  val opf = _opf_blob(v, identifier, title, epub2, use_ncx, cover, mfb, spb)
  val () = blob_free(mfb)
  val () = blob_free(spb)
  (* the entries, oldest first *)
  val acc = ZipNil(): zip_entries_v
  val acc = _push_text(acc, "mimetype", ZipStored(), _literal("application/epub+zip"))
  val container = $B.sized_rope_create()
  val () = put(container, "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<container version=\"1.0\" xmlns=\"urn:oasis:names:tc:opendocument:xmlns:container\">\n  <rootfiles>\n    <rootfile full-path=\"")
  val () = put_text(container, opf_path)
  val () = put(container, "\" media-type=\"application/oebps-package+xml\"/>\n  </rootfiles>\n</container>")
  val acc = _push_text(acc, "META-INF/container.xml", ZipStored(), blob_of_rope(container))
  val acc = ZipCons(inbook(dir, opf_name), (if field_is_true(v, "damagedPackage") then ZipDamaged() else ZipStored()), 0, opf, acc)
  val store_nav = field_is_true(v, "storeNav")
  val nav_kind = (if store_nav then ZipStored() else ZipDeflated()): zip_kind
  val acc = (if use_ncx then let
      val name = _inbook_literal(dir, "toc.ncx")
    in ZipCons(name, nav_kind, 0, _ncx_blob(v, identifier, title, numbered), acc) end else let
      val name = inbook(dir, nav_href)
    in ZipCons(name, nav_kind, 0, _nav_blob(v, numbered), acc) end): zip_entries_v
  val acc = _listed_entries(2, dir, meta_inf, 0, meta_n, acc)
  val acc = _encryption_entry(dir, fonts, fonts_n, acc)
  val acc = (if (use_ncx andalso field_is_true(v, "alsoNav")) then ZipCons(inbook(dir, nav_href), ZipDeflated(), 0, _nav_blob(v, numbered), acc) else acc): zip_entries_v
  val acc = _listed_entries(0, dir, extra_files, 0, files_n, acc)
  val acc = _font_entries(dir, identifier, fonts, 0, fonts_n, acc)
  val acc = _overlay_entries(dir, raw, 0, count, acc)
  val acc = (if svg then let
      val a1 = ZipCons(_inbook_literal(dir, "wrap0000.xhtml"), ZipDeflated(), 0, _literal("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<!DOCTYPE html>\n<html xmlns=\"http://www.w3.org/1999/xhtml\">\n<head><title>Cover</title></head>\n<body>\n  <div>\n    <svg xmlns=\"http://www.w3.org/2000/svg\" height=\"100%\" preserveAspectRatio=\"xMidYMid meet\" version=\"1.1\" viewBox=\"0 0 1 1\" width=\"100%\" xmlns:xlink=\"http://www.w3.org/1999/xlink\">\n      <image width=\"1\" height=\"1\" xlink:href=\"images/cover.png\"/>\n    </svg>\n  </div>\n</body>\n</html>"), acc)
    in ZipCons(_inbook_literal(dir, "images/cover.png"), ZipStored(), 0, png_solid(1, 1, 255, 0, 0), a1) end else acc): zip_entries_v
  val acc = _listed_entries(1, dir, extra_entries, 0, extra_n, acc)
  val @(acc, made) = _chapter_entries(v, dir, raw, damaged, 0, count, 0, acc)
  val acc = _spine_entries(v, dir, extra_spine, 0, spine_n, made, acc)
  val acc = (if cover then let
      val given = field(v, "coverBytes")
      val bytes = (if value_is_null(given) then png_solid(1, 1, 255, 0, 0) else _bytes_of(given)): blob
      val () = value_free(given)
    in ZipCons(_inbook_literal(dir, "images/cover.png"), ZipStored(), 0, bytes, acc) end else acc): zip_entries_v
  val acc = _image_entries(dir, extra_images, 0, images_n, acc)
  val out = $B.sized_rope_create()
  val () = put_zip(out, _finish(replaced, marked, acc, ZipNil()))
  val () = text_free(title)
  val () = text_free(identifier)
  val () = text_free(dir)
  val () = text_free(opf_name)
  val () = text_free(nav_href)
  val () = text_free(opf_path)
  val () = value_free(raw)
  val () = value_free(extra_images)
  val () = value_free(extra_spine)
  val () = value_free(extra_files)
  val () = value_free(fonts)
  val () = value_free(only)
  val () = value_free(meta_inf)
  val () = value_free(extra_entries)
  val () = value_free(damaged)
  val () = value_free(replaced)
  val () = value_free(marked)
in EpubMade(blob_of_rope(out)) end
