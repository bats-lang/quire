(* theme_swatch_rules -- the reading settings' theme choice as a swatch a
   theme (quire#501): each button wears its theme's own class (th-light,
   th-sepia, ...), which sets the palette's variables on it, so its text
   on its card is that theme's pair, proven in every theme (S_fg_card),
   and a chosen swatch has the theme's accent as a line round it and an
   underline, proven on the card (E_accent_card). The word is the
   button's visible name under the sample and its aria-label (#863); the
   swatch shows "Aa" in the theme's text colour, a sample of the type on
   the page. The font choice's grid and each font's own face are here too *)

#target wasm begin

#include "share/atspre_staload.hats"
staload "palette.sats"
staload "palette_proofs.sats"
staload "sheet.sats"
staload "declarations.sats"

#pub fn theme_swatch_rules {left:nat | left >= 738} (sheet: sheet(left, false, false)): [after:nat | after >= left - 738] sheet(after, false, false)

implement theme_swatch_rules (sheet) = let
  prval _ = E_accent_card
  (* the theme and font rows are a grid of columns under their label
     (the row is .stack), so six themes are two lines of three and four
     fonts two of two, never one control alone on a line (#863). Each
     font's name is set in that font, the reader's own stacks (the
     interface's own is Inter, so Inter's button needs no rule; Book is
     the book's own, which the sheet cannot show). Written raw: the
     stylesheet's budget is nearly spent (#863) *)
  val () = raw(sheet, ".seg.themes{display:grid;grid-template:none/repeat(3,1fr)}.seg.fonts{display:grid;grid-template:none/repeat(2,1fr)}.seg button.ff-literata{font-family:Literata,Georgia,serif}.seg button.ff-atkinson{font-family:'Atkinson Hyperlegible',sans-serif}")
  (* a swatch is the sample of the theme over its name, the name in the
     button's own size (it follows the system's font scale); its text and
     ground are the .seg button's pair, in the theme's own variables *)
  val sheet = rule(sheet, ".seg button.themesw")
  val () = raw(sheet, "display:flex;flex-direction:column;align-items:center;justify-content:center;min-width:56px;min-height:56px;border-radius:8px;")
  val sheet = spaced(sheet, Padding(), SpaceTight())
  val sheet = underline(E_accent_card | sheet, RoleAccent(), RoleCard())
  val sheet = close(sheet)
  val sheet = rule(sheet, ".seg button.themesw::before")
  (* the sample is drawn at its size, not the system's font scale *)
  val () = raw(sheet, "content:\"Aa\";font-size:20px;font-weight:bold;text-size-adjust:none;")
  val sheet = close(sheet)
  (* the chosen theme: the swatch ringed in its accent *)
  val sheet = rule(sheet, ".seg button.themesw[aria-pressed=true]")
  val sheet = surf(S_fg_card | sheet, RoleText(), RoleCard())
  val sheet = line(sheet, AllSides(), 3, RoleAccent())
  val sheet = close(sheet)
in sheet end

end
