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
#pub fun make_epub (v: !value_v): epub_made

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
