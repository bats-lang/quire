(* look_rules -- Apple's look (HIG), GNOME's (Adwaita) and Windows' (Fluent): the
   tokens that differ from Material's, written against the root's data-look
   (quire#688, quire#1335, quire#1434, quire#1433, keyword: platform look) *)

#target wasm begin

#include "share/atspre_staload.hats"
#use array as A
#use builder as B

staload "palette.sats"
staload "palette_proofs.sats"
staload "sheet.sats"
staload "declarations.sats"

(* What a page in Apple's look draws otherwise, each value as Apple's
   documentation or WebKit's own controls on iOS give it (read for
   quire#1335 and written in quire#688, 2026-12-11):

   * the system's font (HIG Typography: SF Pro is the system font of iOS,
     iPadOS and macOS; WebKit's html.css sets its fields in system-ui);
   * a field's corners 5 px (RenderThemeCocoa.mm,
     defaultCornerRadiusForTextBasedControls);
   * a switch 51 by 31, a capsule, its knob 25 px and 2 px in
     (logicalSwitchWidth and logicalSwitchHeight; the knob's margin), its
     edge 1 px (html.css: a field's border is 1px solid) where Material's
     is 2. The edge, the track's fill and the knob keep Material's roles:
     the HIG lets a switch take the app's accent, and systemGreen is about
     2.2:1 on white, under EDGEP. Each edge is drawn by edge_line, which
     takes its EDGEP, and hig_rules takes those proofs from its caller
     (E_edge_card off, E_accent_card on), so an edge drawn in a pair with
     no proof does not type-check;
   * the knob moves on WebKit's spring (SpringSolver(1, 438.649, 31.416,
     0): 0.3 s, a damping ratio of 0.75), sampled as linear() over
     switchAnimationVisuallyOnDuration, 0.488 s; under reduced motion it
     does not move, it is there at once;
   * a segment is a capsule (iOS 26's segmented control). A theme's
     swatch and a choice of taps are not segments of text but samples
     and drawings, and keep their corners.

   The rules take at most 818 bytes (the sum of the costs each call
   declares; the compile holds them to the 820 of the signature), in the
   adaptive sheet (style.bats), so the main sheet's room (quire#1328) is
   not touched. The knob's motion is hig_motion_rules, in a sheet of its
   own: see motion_style.

   The targets stay 48 px and the spacing scale is the one scale: the
   HIG's 44 pt is met by 48. Only shapes, weights, motion and the font
   differ; no colour is declared but through Material's own roles *)
#pub fn hig_rules {left:nat | left >= 820} (edge_on_card: EDGEP(EDGE, CARD), accent_on_card: EDGEP(ACCENT, CARD) | sheet: sheet(left, false, false)): [after:nat | after >= left - 820] sheet(after, false, false)

implement hig_rules (edge_on_card, accent_on_card | sheet) = let
  val sheet = rule(sheet, ".app[data-look=hig]")
  val sheet = lay(sheet, FontFamily(), "system-ui,-apple-system,sans-serif")
  val sheet = close(sheet)
  val sheet = rule(sheet, "[data-look=hig] input:not([type=range]):not([type=file]),[data-look=hig] textarea,[data-look=hig] select")
  val sheet = lay(sheet, BorderRadius(), "5px")
  val sheet = close(sheet)
  val sheet = rule(sheet, "[data-look=hig] .switch .track")
  val sheet = lay(sheet, Width(), "51px")
  val sheet = lay(sheet, Height(), "31px")
  val sheet = lay(sheet, BorderRadius(), "9999px")
  val sheet = edge_line(edge_on_card | sheet, AllSides(), 1, RoleEdge(), RoleCard())
  val sheet = close(sheet)
  val sheet = rule(sheet, "[data-look=hig] .switch[aria-pressed=true] .track")
  val sheet = edge_line(accent_on_card | sheet, AllSides(), 1, RoleAccent(), RoleCard())
  val sheet = close(sheet)
  val sheet = rule(sheet, "[data-look=hig] .switch .knob")
  val sheet = lay(sheet, Top(), "2px")
  val sheet = lay(sheet, Left(), "2px")
  val sheet = lay(sheet, Width(), "25px")
  val sheet = lay(sheet, Height(), "25px")
  val sheet = close(sheet)
  (* on: the knob at the end, 2 px in from the 49 px inside the edge *)
  val sheet = rule(sheet, "[data-look=hig] .switch[aria-pressed=true] .knob")
  val sheet = lay(sheet, Left(), "22px")
  val sheet = close(sheet)
  val sheet = rule(sheet, "[data-look=hig] .seg button:not(.themesw):not(.tapbtn)")
  val sheet = lay(sheet, BorderRadius(), "9999px")
  val sheet = close(sheet)
  (* Inter's sample is set in Inter, as the other fonts' samples are in theirs (theme_swatch_rules): in Material the
     interface's own face gave it, here the system's does not *)
  val sheet = rule(sheet, "[data-look=hig] .seg button.own-font-inter")
  val sheet = lay(sheet, FontFamily(), "Inter,sans-serif")
  val sheet = close(sheet)
in sheet end

(* The knob's motion (above: WebKit's spring), only where the system asks
   for no less motion. At most 180 bytes *)
#pub fn hig_motion_rules {left:nat | left >= 180} (sheet: sheet(left, false, false)): [after:nat | after >= left - 180] sheet(after, false, false)

implement hig_motion_rules (sheet) = let
  val sheet = media(sheet, "(prefers-reduced-motion:no-preference)")
  val sheet = rule(sheet, "[data-look=hig] .switch .knob")
  val sheet = lay(sheet, Transition(), "left .488s linear(0,0.234,0.595,0.852,0.981,1.024,1.027,1.017,1.008,1.002,1,0.999,1)")
  val sheet = close(sheet)
in media_end(sheet) end

(* Apple's structure (quire#1336, keyword: look structure; look_structure.bats
   puts the controls, and says which page of the HIG asks for what). In
   every look a slot and a sheet's head make no box, so what is in them is
   laid out by the dialog, the sheet or the foot they are in, and keeps its
   height there as that box's own children do.

   Apple's: a pushed screen's bar, a sheet's head and the reading settings'
   head are a grid of three, the title in the middle one and the sides
   alike, so the title is in the middle of the bar as long as it fits;
   Done is a capsule at the end of the third; a sheet's head stays at its
   top as the rest scrolls, as Material's foot does not. A menu's Cancel
   stands apart from its actions by a band, held at the menu's foot as the
   actions scroll. In a compact window (Material's name for one under
   600 px) the menu rises from the window's foot, its actions in the middle
   of their lines (choices keep their check marks' column); a wider one
   keeps it in the middle, as the HIG asks of an iPad's sheets.

   No colour but in a proven pair: the head and Cancel are the card's. At
   most 2000 bytes *)
#pub fn structure_rules {left:nat | left >= 2000} (sheet: sheet(left, false, false)): [after:nat | after >= left - 2000] sheet(after, false, false)

implement structure_rules (sheet) = let
  val sheet = rule(sheet, ".slot,.mhd")
  val sheet = lay(sheet, Display(), "contents")
  val sheet = close(sheet)
  val sheet = rule(sheet, ".slot>*,.mhd>*")
  val sheet = lay(sheet, Flex(), "none")
  val sheet = close(sheet)
  val sheet = rule(sheet, "[data-look=hig] :is(.mhd,.shead,.tbar)")
  val sheet = lay(sheet, Display(), "grid")
  val sheet = lay(sheet, GridTemplate(), "auto/minmax(min-content,1fr) minmax(0,auto) minmax(min-content,1fr)")
  val sheet = lay(sheet, AlignItems(), "center")
  val sheet = spaced(sheet, Gap(), SpaceSmall())
  val sheet = close(sheet)
  val sheet = rule(sheet, "[data-look=hig] .mhd")
  val sheet = lay(sheet, Position(), "sticky")
  (* over its box's top padding, or rows show in it (keyword: sheet-head-room): a dialog's is SpaceLarge, a sheet's SpaceMedium,
     or the safe area where that is more. The head is pulled up by the most of them and pads itself by as much, so its
     title stays where the padding puts it, and what is past the box's edge is clipped *)
  val () = raw(sheet, "--head-room:max(")
  val () = raw(sheet, space_length(SpaceLarge()))
  val () = raw(sheet, ",var(--safe-top));top:calc(-1*var(--head-room));margin-top:calc(-1*var(--head-room));padding-top:var(--head-room);")
  val sheet = lay(sheet, ZIndex(), "1")
  val sheet = surf(S_fg_card | sheet, RoleText(), RoleCard())
  val sheet = close(sheet)
  val sheet = rule(sheet, "[data-look=hig] :is(.mhd>.mtitle,.shead>.grow,.tbar-title)")
  val sheet = lay(sheet, GridArea(), "1/2")
  val sheet = lay(sheet, TextAlign(), "center")
  val sheet = close(sheet)
  val sheet = rule(sheet, "[data-look=hig] .shead .tabs")
  val sheet = lay(sheet, GridArea(), "2/1/auto/4")
  val sheet = close(sheet)
  val sheet = rule(sheet, "[data-look=hig] .tbar>.ibtn")
  val sheet = auto_margin(sheet, MarginRight())
  val sheet = close(sheet)
  val sheet = rule(sheet, "[data-look=hig] #book-info-back::before")
  val () = raw(sheet, "content:\"\\2039\" / \"\";margin-right:8px;")
  val sheet = close(sheet)
  val sheet = rule(sheet, "[data-look=hig] .done")
  val sheet = lay(sheet, GridArea(), "1/3")
  val sheet = auto_margin(sheet, MarginLeft())
  val sheet = lay(sheet, BorderRadius(), "9999px")
  val sheet = close(sheet)
  val sheet = rule(sheet, "[data-look=hig] :is(#shelf-title,#catalogue-title)")
  val sheet = lay(sheet, TextAlign(), "center")
  val sheet = close(sheet)
  (* as tall as the room its .ovl leaves inside the safe area, its padding counted: at 100dvh and its padding, Done was over
     the window's edge (keyword: menu-room) *)
  val sheet = rule(sheet, "[data-look=hig] .menu")
  val sheet = lay(sheet, BoxSizing(), "border-box")
  val () = raw(sheet, "max-height:100%;")
  val sheet = close(sheet)
  val sheet = rule(sheet, "[data-look=hig] .menu>.slot>.mi")
  val sheet = lay(sheet, Position(), "sticky")
  (* over the menu's foot padding, or items show in it, as at a sheet's head (keyword: sheet-head-room) *)
  val () = raw(sheet, "bottom:-")
  val () = raw(sheet, space_length(SpaceSmall()))
  val () = raw(sheet, ";")
  val sheet = spaced(sheet, MarginTop(), SpaceSmall())
  val sheet = pulled(sheet, MarginRight(), SpaceSmall())
  val sheet = pulled(sheet, MarginBottom(), SpaceSmall())
  val sheet = pulled(sheet, MarginLeft(), SpaceSmall())
  val sheet = line(sheet, TopSide(), 8, RoleLine())
  val sheet = lay(sheet, BorderRadius(), "0")
  val sheet = lay(sheet, FontWeight(), "600")
  val sheet = lay(sheet, TextAlign(), "center")
  val sheet = close(sheet)
  val sheet = media(sheet, "(max-width:600px)")
  val sheet = rule(sheet, "[data-look=hig] .menu[role=menu]")
  val sheet = lay(sheet, AlignSelf(), "flex-end")
  val sheet = lay(sheet, Flex(), "1")
  val sheet = lay(sheet, MaxWidth(), "none")
  val sheet = spaced_pair(sheet, Margin(), SpaceNone(), SpaceSmall())
  val sheet = lay(sheet, BorderRadius(), "12px 12px 0 0")
  val sheet = close(sheet)
  val sheet = rule(sheet, "[data-look=hig] .menu .mi:not([role=menuitemradio])")
  val sheet = lay(sheet, JustifyContent(), "center")
  val sheet = lay(sheet, TextAlign(), "center")
  val sheet = close(sheet)
in media_end(sheet) end

(* What a page in Adwaita's look draws otherwise, each value as libadwaita's
   stylesheet gives it (src/stylesheet at d1067cc2, read for quire#1434):

   * the font (GNOME HIG, Typography: Adwaita Sans, a variant of Inter,
     which is the face where it is not installed; Cantarell before it);
   * a segment's and a field's corners 9 px ($button_radius), a dialog's 15
     ($dialog_radius);
   * a switch 46 by 26 with a 14 px corner, 3 px round a 20 px knob
     (_switch.scss). Its trough there is flat, 15% of the text on the
     card, 1.32:1, which no EDGEP allows; here it is filled in the edge's
     role (3:1), and the 3 px are 1 of the edge and 2 of room. The knob is
     the card's colour off and the accent's text on, pairs EDGEP and SURF
     prove: theirs off is white at 80% over the view (d2d2d2 in dark), and
     on is white, 1.7:1 on the dark accent;
   * the knob moves in 0.1 s, ease-out-cubic (GTK, gtkswitch.c,
     ANIMATION_DURATION), and is there at once under reduced motion.

   The palettes are theme_rule's, at their places (style.bats). The targets
   stay 48 px and the spacing is the one scale, as in Apple's look. A
   dialog's corners are its own; a sheet's and a menu's stay. At most 1190
   bytes, in the adaptive sheet as hig_rules' are *)
#pub fn adwaita_rules {left:nat | left >= 1190} (edge_on_card: EDGEP(EDGE, CARD), accent_on_card: EDGEP(ACCENT, CARD) | sheet: sheet(left, false, false)): [after:nat | after >= left - 1190] sheet(after, false, false)

implement adwaita_rules (edge_on_card, accent_on_card | sheet) = let
  val sheet = rule(sheet, ".app[data-look=adwaita]")
  val sheet = lay(sheet, FontFamily(), "'Adwaita Sans',Cantarell,Inter,system-ui,sans-serif")
  val sheet = close(sheet)
  val sheet = rule(sheet, "[data-look=adwaita] :is(input:not([type=range]):not([type=file]),textarea,select,.seg button:not(.themesw):not(.tapbtn))")
  val sheet = lay(sheet, BorderRadius(), "9px")
  val sheet = close(sheet)
  val sheet = rule(sheet, "[data-look=adwaita] :is(.mbox,.menu[role=dialog])")
  val sheet = lay(sheet, BorderRadius(), "15px")
  val sheet = close(sheet)
  val sheet = rule(sheet, "[data-look=adwaita] .switch .track")
  val sheet = lay(sheet, Width(), "46px")
  val sheet = lay(sheet, Height(), "26px")
  val sheet = lay(sheet, BorderRadius(), "14px")
  val sheet = fill(sheet, RoleEdge())
  val sheet = edge_line(edge_on_card | sheet, AllSides(), 1, RoleEdge(), RoleCard())
  val sheet = close(sheet)
  val sheet = rule(sheet, "[data-look=adwaita] .switch[aria-pressed=true] .track")
  val sheet = fill(sheet, RoleAccent())
  val sheet = edge_line(accent_on_card | sheet, AllSides(), 1, RoleAccent(), RoleCard())
  val sheet = close(sheet)
  val sheet = rule(sheet, "[data-look=adwaita] .switch .knob")
  val sheet = lay(sheet, Top(), "2px")
  val sheet = lay(sheet, Left(), "2px")
  val sheet = lay(sheet, Width(), "20px")
  val sheet = lay(sheet, Height(), "20px")
  val sheet = fill(sheet, RoleCard())
  val sheet = close(sheet)
  (* on: the knob at the end, 2 px in from the 44 px inside the edge *)
  val sheet = rule(sheet, "[data-look=adwaita] .switch[aria-pressed=true] .knob")
  val sheet = lay(sheet, Left(), "22px")
  val sheet = fill(sheet, RoleAccentText())
  val sheet = close(sheet)
  (* Inter's sample in Inter, as in Apple's look *)
  val sheet = rule(sheet, "[data-look=adwaita] .seg button.own-font-inter")
  val sheet = lay(sheet, FontFamily(), "Inter,sans-serif")
  val sheet = close(sheet)
in sheet end

(* The knob's motion (above: GTK's), as Apple's is written. At most 170 bytes *)
#pub fn adwaita_motion_rules {left:nat | left >= 170} (sheet: sheet(left, false, false)): [after:nat | after >= left - 170] sheet(after, false, false)

implement adwaita_motion_rules (sheet) = let
  val sheet = media(sheet, "(prefers-reduced-motion:no-preference)")
  val sheet = rule(sheet, "[data-look=adwaita] .switch .knob")
  val sheet = lay(sheet, Transition(), "left .1s cubic-bezier(.215,.61,.355,1)")
  val sheet = close(sheet)
in media_end(sheet) end

(* What a page in Fluent's look draws otherwise, each value as Fluent 2
   gives it (fluent2.microsoft.design, and the web tokens and the switch of
   microsoft/fluentui at 6f679158, read for quire#1433):

   * the font (Typography: Segoe UI Variable on Windows; Segoe UI where
     that is not installed);
   * the corners of a button, a field, a tab, a menu's item and a segment 4 px,
     the default (Shapes: Medium, buttons and dropdowns), and of a progress
     bar 2, a shape under 32 px (Small). Large, 8, is a dialog's
     (DialogSurface) and a card's, and X-Large, 12, a sheet's: quire's own
     already are;
   * a switch 40 by 20, a capsule with a 1 px edge (useSwitchStyles). Its
     thumb is a circle's icon of 18 px that fills 16 of 20 of its box, 14.4;
     here the knob is 14 px, 3 px from each end. The roles are Fluent's: the
     edge and the knob the accessible stroke off, the accent with the
     inverted text's colour on, pairs EDGEP and SURF prove;
   * the knob moves in 0.2 s on the easy ease curve (durationNormal,
     curveEasyEase), and is there at once under reduced motion.

   Every ground is a solid colour: no Mica and no Acrylic, for a page cannot
   draw what is behind its window, and SURF holds of no translucent ground. The
   palettes are theme_rule's, at their places (style.bats). The targets
   stay 48 px and the spacing is the one scale, as in the other looks. At most
   830 bytes, in the adaptive sheet as hig_rules' are *)
#pub fn fluent_rules {left:nat | left >= 830} (edge_on_card: EDGEP(EDGE, CARD), accent_on_card: EDGEP(ACCENT, CARD) | sheet: sheet(left, false, false)): [after:nat | after >= left - 830] sheet(after, false, false)

implement fluent_rules (edge_on_card, accent_on_card | sheet) = let
  val sheet = rule(sheet, ".app[data-look=fluent]")
  val sheet = lay(sheet, FontFamily(), "'Segoe UI Variable','Segoe UI',system-ui,sans-serif")
  val sheet = close(sheet)
  val sheet = rule(sheet, "[data-look=fluent] :is(input:not([type=range]):not([type=file]),textarea,select,.btn,.ibtn,.tab,.mi,.seg button:not(.themesw):not(.tapbtn))")
  val sheet = lay(sheet, BorderRadius(), "4px")
  val sheet = close(sheet)
  val sheet = rule(sheet, "[data-look=fluent] :is(.imp-bar,.pbar)")
  val sheet = lay(sheet, BorderRadius(), "2px")
  val sheet = close(sheet)
  val sheet = rule(sheet, "[data-look=fluent] .switch .track")
  val sheet = lay(sheet, Width(), "40px")
  val sheet = lay(sheet, Height(), "20px")
  val sheet = lay(sheet, BorderRadius(), "9999px")
  val sheet = edge_line(edge_on_card | sheet, AllSides(), 1, RoleEdge(), RoleCard())
  val sheet = close(sheet)
  val sheet = rule(sheet, "[data-look=fluent] .switch[aria-pressed=true] .track")
  val sheet = edge_line(accent_on_card | sheet, AllSides(), 1, RoleAccent(), RoleCard())
  val sheet = close(sheet)
  val sheet = rule(sheet, "[data-look=fluent] .switch .knob")
  val sheet = lay(sheet, Top(), "2px")
  val sheet = lay(sheet, Left(), "2px")
  val sheet = close(sheet)
  (* on: the knob at the end, 2 px in from the 38 px inside the edge *)
  val sheet = rule(sheet, "[data-look=fluent] .switch[aria-pressed=true] .knob")
  val sheet = lay(sheet, Left(), "22px")
  val sheet = close(sheet)
  (* Inter's sample in Inter, as in Apple's look *)
  val sheet = rule(sheet, "[data-look=fluent] .seg button.own-font-inter")
  val sheet = lay(sheet, FontFamily(), "Inter,sans-serif")
  val sheet = close(sheet)
in sheet end

(* The knob's motion (above: Fluent's), as Apple's is written. At most 170 bytes *)
#pub fn fluent_motion_rules {left:nat | left >= 170} (sheet: sheet(left, false, false)): [after:nat | after >= left - 170] sheet(after, false, false)

implement fluent_motion_rules (sheet) = let
  val sheet = media(sheet, "(prefers-reduced-motion:no-preference)")
  val sheet = rule(sheet, "[data-look=fluent] .switch .knob")
  val sheet = lay(sheet, Transition(), "left .2s cubic-bezier(.33,0,.67,1)")
  val sheet = close(sheet)
in media_end(sheet) end

(* The motion's own sheet (style-motion, app.bats), with no @layer and no
   @font-face in it: when a query's match changes, Chrome builds that
   sheet's rules again, and a sheet that holds a layer (the main sheet) or
   a font face (the adaptive one) has the page's font faces made again
   (style_engine.cc, ApplyRuleSetChanges: layer rules in a change that is
   not an append count as every kind of rule changed, font faces among
   them), so the fonts' loadingdone comes and the app counts the open
   chapter's pages anew (keyword: fonts-with-media, quire#1328; quire#1481's
   e2e (perf), the turns reading a chapter whose count was gone) *)
#pub fn motion_style (): [l:agz][k:nat | k < 65536] @($A.arr(byte, l, $B.BUILDER_CAP), int k)

implement motion_style () = let
  val builder = $B.create()
  val sheet: sheet(BUDGET, false, false) = Sheet(builder)
  val sheet = hig_motion_rules(sheet)
  val sheet = adwaita_motion_rules(sheet)
  val sheet = fluent_motion_rules(sheet)
  val+ ~Sheet(builder) = sheet
  val @(bytes, length) = $B.to_arr(builder)
in @(bytes, length) end

(* fixture: hig-rules *)

end
