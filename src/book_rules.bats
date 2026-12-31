(* book_rules: the reader's settings over a book's CSS (keyword: book css) *)

#target wasm begin

#include "share/atspre_staload.hats"
#use array as A
#use builder as B

staload "sheet.sats"
staload "mem.sats"

(* the overrides, a rule for each row of the design (keyword: book css) *)
fn _overrides {left:nat | left >= 4400} (sheet: sheet(left, false, false)): [after:nat | after >= left - 4400] sheet(after, false, false) = let
  (* the order of the layers, reader-base then book (keyword: book css) *)
  val () = raw(sheet, "@layer reader-base,book;")
  (* size: the reader's size times the book's dominant-size measure (#431) *)
  val () = raw(sheet, "[data-book-layout=\"1\"] [data-book-element=\"body\"]{font-size:calc(var(--reading-size)*var(--book-size-factor,1))!important}")
  (* font, line spacing, letter and word spacing: the container's own, which the settings write *)
  val () = raw(sheet, "[data-book-layout=\"1\"] [data-book-element]:not(code,pre,kbd,samp,tt){font-family:inherit!important}")
  val () = raw(sheet, "[data-book-layout=\"1\"] :is([data-book-element=\"body\"],[data-book-element=\"p\"],[data-book-element=\"li\"],[data-book-element=\"dd\"],[data-book-element=\"blockquote\"]){line-height:inherit!important}")
  val () = raw(sheet, "[data-book-layout=\"1\"] [data-book-element]{letter-spacing:inherit!important;word-spacing:inherit!important}")
  (* justify, hyphenation: body text only (keyword: book css, #868) *)
  val () = raw(sheet, "[data-book-layout=\"1\"] :is([data-book-element=\"body\"],[data-book-element=\"li\"],[data-book-element=\"dd\"],[data-book-element=\"p\"]:not(:is([data-book-element=\"blockquote\"],[data-book-element=\"header\"])>*)){text-align:var(--reader-align,start)!important;text-align-last:auto!important;hyphens:var(--reader-hyphens,manual)!important}")
  (* margins: the reader's setting is the only horizontal margin (keyword: book css) *)
  val () = raw(sheet, "[data-book-layout=\"1\"] [data-book-element=\"body\"]{margin-inline:0!important;padding-inline:0!important}")
  (* theme colours: the theme's own, pseudo-elements too; ::first-letter and ::first-line are written by reader.bats only for a book that names them (keyword: book first-letter): a ::first-line rule for every element makes the style of each node of the page turn's copy cost twice as much when the copy is shown (3.5 ms in 1800 paragraphs, quire#1128) *)
  val () = raw(sheet, ":is(.th-dark,.th-night,.th-grey) [data-book-layout=\"1\"] [data-book-element],")
  val () = raw(sheet, ":is(.th-dark,.th-night,.th-grey) [data-book-layout=\"1\"] [data-book-element]::before,")
  val () = raw(sheet, ":is(.th-dark,.th-night,.th-grey) [data-book-layout=\"1\"] [data-book-element]::after,")
  val () = raw(sheet, ":is(.th-dark,.th-night,.th-grey) [data-book-layout=\"1\"] [data-book-element]::marker{color:inherit!important}")
  (* images, tables and pre: as wide as the column and no taller than the page (#413) *)
  val () = raw(sheet, "[data-book-layout=\"1\"] :is([data-book-element=\"img\"],[data-book-element=\"svg\"],[data-book-element=\"video\"]){max-width:100%!important;max-height:calc(100vh - var(--page-top,0px) - var(--page-bottom,0px))!important;object-fit:contain!important}")
  val () = raw(sheet, "[data-book-layout=\"1\"] [data-book-element=\"table\"]{overflow:auto!important;max-width:100%!important}")
  val () = raw(sheet, "[data-book-layout=\"1\"] [data-book-element=\"pre\"]{white-space:pre-wrap!important}")
  (* what the book hid stays hidden (#411), in a fixed page too *)
  val () = raw(sheet, "[data-book-layout] .hidden-by-book{display:none!important}")
  (* a top-level list is indented by the page's margins only, as the page's children were: the list is a child of the body element (keyword: book body) *)
  val () = raw(sheet, "@layer reader-base{.caf>[data-book-container]>[data-book-element=\"body\"]>:is(ul,ol){padding-left:0;padding-right:0}}")
  (* a fixed page's container is its box, whole (keyword: book fixed): its paint containment clips the book at the viewport's box (confreq-fxl-rs-xhtml-icb) *)
  val () = raw(sheet, "[data-book-container][data-book-layout=\"2\"]{display:block;position:relative;box-sizing:border-box;width:100%;height:100%;margin:0;padding:0;max-width:none;overflow:hidden}")
  (* a fixed page's colours in the dark themes: the theme's own, for every property of the fixed grammar's Colour row, the pseudo-elements too (keyword: book fixed) *)
  val () = raw(sheet, ":is(.th-dark,.th-night,.th-grey) [data-book-layout=\"2\"] [data-book-element],")
  val () = raw(sheet, ":is(.th-dark,.th-night,.th-grey) [data-book-layout=\"2\"] [data-book-element]::before,")
  val () = raw(sheet, ":is(.th-dark,.th-night,.th-grey) [data-book-layout=\"2\"] [data-book-element]::after,")
  val () = raw(sheet, ":is(.th-dark,.th-night,.th-grey) [data-book-layout=\"2\"] [data-book-element]::first-letter,")
  val () = raw(sheet, ":is(.th-dark,.th-night,.th-grey) [data-book-layout=\"2\"] [data-book-element]::first-line,")
  val () = raw(sheet, ":is(.th-dark,.th-night,.th-grey) [data-book-layout=\"2\"] [data-book-element]::marker{")
  val () = raw(sheet, "color:inherit!important;text-decoration-color:currentColor!important;text-emphasis-color:currentColor!important;fill:currentColor!important;stroke:currentColor!important;")
  val () = raw(sheet, "background-color:transparent!important;background-image:none!important;")
  val () = raw(sheet, "border-color:currentColor!important;border-top-color:currentColor!important;border-right-color:currentColor!important;border-bottom-color:currentColor!important;border-left-color:currentColor!important;")
  val () = raw(sheet, "outline-color:currentColor!important;column-rule-color:currentColor!important;box-shadow:none!important;text-shadow:none!important}")
  (* the math font: a page's equations need an OpenType MATH table (Android's system fonts have none, so Chromium cannot size operators, stretch delimiters or place accents), so Latin Modern Math is bundled and named for math at zero specificity in reader-base, under the book's layer, so a book's own rule for math wins (keyword: math font, #867) *)
  val () = raw(sheet, "@font-face{font-family:'Quire Math Default';src:url(latinmodern-math.otf) format('opentype');font-display:block}")
  val () = raw(sheet, "@layer reader-base{:where(math){font-family:'Quire Math Default',math}}")
in sheet end

(* The style sheet of the overrides *)
#pub fn book_style (): [l:agz][k:nat | k < 65536] @($A.arr(byte, l, $B.BUILDER_CAP), int k)

implement book_style () = let
  val builder = $B.create()
  val sheet: sheet(BUDGET, false, false) = Sheet(builder)
  val sheet = _overrides(sheet)
  val+ ~Sheet(builder) = sheet
  val @(bytes, length) = $B.to_arr(builder)
in @(bytes, length) end

(* ============================================================
   The families a style names (keyword: late-font)
   ============================================================ *)

(* Whether family[from + i, from + len) is style[at + i, at + len) *)
fun _same_name {style_at,family_at:agz}{n:pos}{at,from,len:nat | at + len <= n; from + len <= 64}{i:nat | i <= len} .<len - i>.
  (style: !$A.borrow(byte, style_at, n), at: int at, family: !$A.borrow(byte, family_at, 64), from: int from, len: int len, i: int i): bool =
  if i >= len then true
  else if byte2int0($A.read<byte>(style, at + i)) <> byte2int0($A.read<byte>(family, from + i)) then false
  else _same_name(style, at, family, from, len, i + 1)

(* Whether a byte of a style is what a family's name begins after or ends before: a quote, a comma, a colon, a semicolon or a brace *)
fn _name_edge (character: int): bool =
  character = 39 || character = 44 || character = 58 || character = 59 || character = 125

(* style_names from at on *)
fun _named_from {style_at,family_at:agz}{n:pos}{k:nat | k <= n}{at:pos | at <= n}{from:nat}{len:pos | from + len <= 64} .<n - at>.
  (style: !$A.borrow(byte, style_at, n), k: int k, at: int at, family: !$A.borrow(byte, family_at, 64), from: int from, len: int len): bool =
  if at + len >= k then false
  else if ~(_name_edge(byte2int0($A.read<byte>(style, at - 1)))) then _named_from(style, k, at + 1, family, from, len)
  else if ~(_name_edge(byte2int0($A.read<byte>(style, at + len)))) then _named_from(style, k, at + 1, family, from, len)
  else if _same_name(style, at, family, from, len, 0) then true
  else _named_from(style, k, at + 1, family, from, len)

(* Whether the style's first k bytes name the family family[from, from + len), whole (keyword: late-font) *)
#pub fn style_names {style_at,family_at:agz}{n:pos}{k:nat | k <= n}{from:nat}{len:pos | from + len <= 64}
  (style: !$A.borrow(byte, style_at, n), k: int k, family: !$A.borrow(byte, family_at, 64), from: int from, len: int len): bool

implement style_names (style, k, family, from, len) = _named_from(style, k, 1, family, from, len)

(* Whether the style sheet of the overrides names the family: it is read, so a face written into it is found with no list to add it to (keyword: late-font) *)
#pub fn book_style_names {l:agz}{from:nat}{len:pos | from + len <= 64}
  (family: !$A.borrow(byte, l, 64), from: int from, len: int len): bool

implement book_style_names (family, from, len) = let
  val @(bytes, length) = book_style()
  val @(frozen, style) = $A.freeze<byte>(bytes)
  val named = style_names(style, length, family, from, len)
  val () = release_bytes(frozen, style)
in named end

end
