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
