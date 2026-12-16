(* bookshelf_rules -- the bookshelf's rules: the shelves, the spines on them in proven pairs (SURF), and the plank of each look (keyword: bookshelf) *)

#target wasm begin

#include "share/atspre_staload.hats"
#use array as A
#use builder as B

staload "palette.sats"
staload "palette_proofs.sats"
staload "sheet.sats"
staload "declarations.sats"

(* A spine's colours: one of four proven pairs of text and ground, the book's by its id (library.bats, spine0 to spine3) *)
fn spine_colours {left:nat | left >= 400} (sheet: sheet(left, false, false)): [after:nat | after >= left - 400] sheet(after, false, false) = let
  val sheet = rule(sheet, ".spine0")
  val sheet = surf(S_barfg_bar | sheet, RoleBarText(), RoleBar())
  val sheet = close(sheet)
  val sheet = rule(sheet, ".spine1")
  val sheet = surf(S_accentfg_accent | sheet, RoleAccentText(), RoleAccent())
  val sheet = close(sheet)
  val sheet = rule(sheet, ".spine2")
  val sheet = surf(S_fg_hl | sheet, RoleText(), RoleHighlight())
  val sheet = close(sheet)
  val sheet = rule(sheet, ".spine3")
  val sheet = surf(S_markfg_mark | sheet, RoleMarkText(), RoleMark())
  val sheet = close(sheet)
in sheet end

(* The plank under each shelf in the look chosen (a decorative line: the spines are the text, the plank has none) *)
fn plank_looks {left:nat | left >= 400} (sheet: sheet(left, false, false)): [after:nat | after >= left - 400] sheet(after, false, false) = let
  val sheet = rule(sheet, ".look-dark .shelfrow")
  val sheet = line(sheet, BottomSide(), 9, RoleBar())
  val sheet = close(sheet)
  val sheet = rule(sheet, ".look-pale .shelfrow")
  val sheet = line(sheet, BottomSide(), 9, RoleLine())
  val sheet = close(sheet)
  val sheet = rule(sheet, ".look-painted .shelfrow")
  val sheet = line(sheet, BottomSide(), 9, RoleAccent())
  val sheet = close(sheet)
in sheet end

(* A shelf is a row of spines standing on its plank, wrapping to the next row; a spine is a book's title and author
   written up its back, as on a real shelf, cut with an ellipsis when it is longer than the spine *)
fn bookshelf_rules {left:nat | left >= 2400} (sheet: sheet(left, false, false)): [after:nat | after >= left - 2400] sheet(after, false, false) = let
  val sheet = rule(sheet, ".shelfrow")
  val sheet = lay(sheet, Display(), "flex")
  val sheet = lay(sheet, FlexWrap(), "wrap")
  val sheet = lay(sheet, AlignItems(), "flex-end")
  val sheet = spaced(sheet, Gap(), SpaceTight())
  val sheet = spaced_pair(sheet, Padding(), SpaceSmall(), SpaceSmall())
  val sheet = lay(sheet, MinHeight(), "48px")
  val sheet = close(sheet)
  val sheet = rule(sheet, ".spine")
  val sheet = lay(sheet, Display(), "flex")
  val sheet = lay(sheet, FlexDirection(), "column")
  val sheet = lay(sheet, WritingMode(), "vertical-rl")
  val sheet = lay(sheet, Width(), "48px")
  val sheet = lay(sheet, Height(), "176px")
  val sheet = lay(sheet, BoxSizing(), "border-box")
  val sheet = spaced_pair(sheet, Padding(), SpaceSmall(), SpaceTight())
  val sheet = lay(sheet, BorderRadius(), "4px 4px 0 0")
  val sheet = clips(sheet)
  val sheet = close(sheet)
  val sheet = rule(sheet, ".spine .stitle,.spine .sauthor")
  val sheet = lay(sheet, WhiteSpace(), "nowrap")
  val sheet = lay(sheet, TextOverflow(), "ellipsis")
  val sheet = clips(sheet)
  val sheet = close(sheet)
  val sheet = rule(sheet, ".spine .stitle")
  val sheet = lay(sheet, FontWeight(), "600")
  val sheet = lay(sheet, Flex(), "1")
  val sheet = close(sheet)
  val sheet = rule(sheet, ".spine .sauthor")
  val sheet = lay(sheet, FontSize(), ".75rem")
  val sheet = close(sheet)
  val sheet = spine_colours(sheet)
  val sheet = plank_looks(sheet)
in sheet end

(* The bookshelf's rules are a style element of their own (style-bookshelf-rules), as the ruler's are, so the main sheet keeps its room *)
#pub fn bookshelf_style (): [l:agz][k:nat | k < 65536] @($A.arr(byte, l, $B.BUILDER_CAP), int k)

implement bookshelf_style () = let
  val builder = $B.create()
  val sheet: sheet(BUDGET, false, false) = Sheet(builder)
  val sheet = bookshelf_rules(sheet)
  val+ ~Sheet(builder) = sheet
  val @(bytes, length) = $B.to_arr(builder)
in @(bytes, length) end

end
