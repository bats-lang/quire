(* palette -- the stylesheet's roles and colours, and what is proven of them

   A role is a custom property set per theme; PAL says which colour a
   theme gives a role (the one place the palette's colours enter: the
   themes' custom properties are written from it), and the proofs about
   the pairs the sheet uses are statements over it: SURF (text on its
   ground, 4.5:1 and not vibrating), EDGEP (a control's edge, 3:1),
   HARMONY (a theme follows css's harmony rules), VEILED (the page
   turn's shade leaves the page legible). They are stated here and
   proven in palette_proofs.bats, which scripts/gen-harmony.py writes, so
   a change to the sheet's rules re-checks none of it, and a snippet put
   in this module (a static fixture about the roles) costs only this
   module. *)

#target wasm begin

#include "share/atspre_staload.hats"
#use css as C
staload CT = "css/src/contrast.sats"
staload H = "css/src/harmony.sats"

(* A role is a custom property, --<name>, set per theme *)
#pub datasort colour_role =
  | BG | FG | MUTED | CARD | LINE | EDGE | BAR | BARFG | ACCENT | ACCENTFG | HL | BARHI | BANNER | BANNERFG | MARK | MARKFG | DANGER | HL2 | RULER

(* A role as a value, indexed by the role it is *)
#pub datatype role_value(colour_role) =
  | RoleGround(BG) of ()
  | RoleText(FG) of ()
  | RoleMuted(MUTED) of ()
  | RoleCard(CARD) of ()
  | RoleLine(LINE) of ()
  | RoleEdge(EDGE) of ()
  | RoleBar(BAR) of ()
  | RoleBarText(BARFG) of ()
  | RoleAccent(ACCENT) of ()
  | RoleAccentText(ACCENTFG) of ()
  | RoleHighlight(HL) of ()
  | RoleBarHigh(BARHI) of ()
  | RoleBanner(BANNER) of ()
  | RoleBannerText(BANNERFG) of ()
  | RoleMark(MARK) of ()
  | RoleMarkText(MARKFG) of ()
  | RoleDanger(DANGER) of ()
  | RoleSecondHighlight(HL2) of ()
  | RoleRuler(RULER) of ()

(* Themes: light, sepia, dark, night (warm, low in blue, for reading in
   the dark) and grey, each indexed by its number in the palette (PAL's
   first index): the one place a theme becomes that number. The last
   palettes are no themes of the reader's: they are what Light and Dark wear
   in Adwaita's look and in Fluent's (LOOKS_WEAR, keyword: platform look) *)
#pub datasort palette = PaletteLight | PaletteSepia | PaletteDark | PaletteNight | PaletteGrey | PaletteAdwaitaLight | PaletteAdwaitaDark | PaletteFluentLight | PaletteFluentDark
#pub datatype palette_theme(palette) =
  | Light(PaletteLight) of () | Sepia(PaletteSepia) of () | Dark(PaletteDark) of () | Night(PaletteNight) of () | Grey(PaletteGrey) of ()
#pub typedef theme = [which:palette] palette_theme(which)

(* A theme's number, as settings store it (after auto) *)
#pub fn theme_palette {which:palette} (which: palette_theme(which)): [number:nat | number < 5] int number
implement theme_palette (which) =
  case+ which of Light() => 0 | Sepia() => 1 | Dark() => 2 | Night() => 3 | Grey() => 4

(* fixture: a-role-s-custom-property-name *)
(* A role's custom property, --<name> *)
#pub fn role_name {role:colour_role} (role: role_value(role)): [length:pos | length <= 9] string length

implement role_name (role) =
  case+ role of
  | RoleGround() => "bg"
  | RoleText() => "fg"
  | RoleMuted() => "muted"
  | RoleCard() => "card"
  | RoleLine() => "line"
  | RoleEdge() => "edge"
  | RoleBar() => "bar"
  | RoleBarText() => "barfg"
  | RoleAccent() => "accent"
  | RoleAccentText() => "accentfg"
  | RoleHighlight() => "hl"
  | RoleBarHigh() => "barhi"
  | RoleBanner() => "banner"
  | RoleBannerText() => "bannerfg"
  | RoleMark() => "mark"
  | RoleMarkText() => "markfg"
  | RoleDanger() => "danger"
  | RoleSecondHighlight() => "hl2"
  | RoleRuler() => "ruler"

(* LOOKS_WEAR(t, worn): the palettes other than its own that the looks draw the reader's theme t in, one list for all the
   looks: a look with palettes of its own is one more entry of the rows it draws, and what is proven of a theme under a
   veil (VEILED, DIMMED) is asked of every entry. Adwaita (quire#1434) and Fluent (quire#1433) have a light and a dark
   style, and no sepia, night or grey one, so those three keep their own (keyword: platform look) *)
#pub datasort worn_palettes = WornEnd | WornMore of (palette, worn_palettes)
#pub dataprop LOOKS_WEAR(palette, worn_palettes) =
  | WEARS_light(PaletteLight, WornMore(PaletteAdwaitaLight, WornMore(PaletteFluentLight, WornEnd)))
  | WEARS_sepia(PaletteSepia, WornEnd)
  | WEARS_dark(PaletteDark, WornMore(PaletteAdwaitaDark, WornMore(PaletteFluentDark, WornEnd)))
  | WEARS_night(PaletteNight, WornEnd)
  | WEARS_grey(PaletteGrey, WornEnd)

(* PAL(t, r, c): in theme t, role r is the colour 0xc.

   PAL5 and PAL6 are Adwaita's (quire#1434), from libadwaita's stylesheet (_colors.scss, _common.scss and the widgets'
   at d1067cc2; its translucent colours are written as what they give over their ground):
   * bg the window's (light fafafb, dark 222226), card the popover's (ffffff, 36363a; the dialog's is the window's fafafb in
     light and 36363a in dark), fg the window's (light 80% of 000006), line the border's 15% of the text, ruler the sidebar's (light ebebed) or the line (dark);
   * accent the standalone blue, the one GNOME writes text and links in (light 0461be, dark 81d0ff): its button blue
     3584e4 holds white at 3.77:1, under SURF; danger the standalone destructive colour (c30000, ff938c);
   * bar and barhi the on-screen display's, black at 70% over the window and 10% of white on it, for quire's bars carry
     its toasts, the selection's bar and the image viewer, which GNOME draws in those colours.
   Ours, because Adwaita's own is under a proof's bound or it has none: edge (a switch's trough is 15% of the text,
   1.32:1 on the card), muted (theirs is the text at 55%: 3.23:1 in light; in dark it passes, but it is another colour
   on each ground and a role is one, and the window's, 9c9c9d, is 4.39:1 on the card, so it is quire's a0a0a0), dark fg
   (white, which MODE_dark refuses), the highlights, the marks and the error banner (the reader's, as in quire's own
   light and dark). The book's own colours are fitted to grounds (outside_chain.bats) that Adwaita's light window is no
   darker than, in any channel.

   PAL7 and PAL8 are Fluent's (quire#1433), from Fluent 2's web tokens (@fluentui/tokens at 6f679158, lightColor.ts and
   darkColor.ts; the names are its tokens' without color). Every ground is solid, Fluent's Solid material: Acrylic is
   semi-transparent and Mica takes the desktop's colour, and no page can draw either:
   * bg NeutralBackground2 (light fafafa, dark 1f1f1f) and card NeutralBackground1 (ffffff, 292929); muted
     NeutralForeground3 (616161, adadad); edge NeutralStrokeAccessible (616161, adadad), which Fluent draws a switch in;
   * line NeutralStroke2 (e0e0e0) in light and NeutralStroke3 (3d3d3d) in dark, where the danger text is 4.16:1 on
     NeutralStroke2 (525252), under SURF;
   * bar and barhi NeutralBackgroundInverted and its Hover (292929, 3d3d3d) in light, NeutralBackground3 and its Hover
     (141414, 292929) in dark; ruler NeutralBackground4 (f0f0f0) in light and the line (3d3d3d) in dark;
   * accent in light BrandForeground2 (115ea3): the brand's own 0f6cbd is 4.31:1 on the page under the page turn's strongest
     shade, under VEILED. In dark the brand's step 130 (96c6fa, BrandForeground2Hover): BrandForeground1 (479ef5) is not
     calm, which MODE_dark asks. accentfg NeutralForegroundInverted (ffffff, 242424), a switch's thumb on it;
   * danger StatusDangerForeground1 (b10e1c) in light and StatusDangerForeground3 (eeacb2) in dark, where Foreground1
     (dc626d) is 4.16:1 on the card; the banner in light is StatusDangerBackground1 with Foreground1 (fdf3f4, b10e1c).
   Not a token of its role: fg in light is NeutralForeground1 (242424), and in dark that is white, which MODE_dark refuses, so
   fg and barfg are the lightest of Fluent's greys it takes, grey 90 (e6e6e6). Ours: the highlights and the marks, the
   reader's, and the dark banner, for Fluent's (dc626d on 3b0509) has neither colour calm (NOVIB). *)
#pub dataprop PAL(palette, colour_role, int) =
  | PAL0_bg(PaletteLight, BG, 0xfaf8f5) | PAL1_bg(PaletteSepia, BG, 0xf0e6d2) | PAL2_bg(PaletteDark, BG, 0x1e1e1e) | PAL3_bg(PaletteNight, BG, 0x1f1a14) | PAL4_bg(PaletteGrey, BG, 0x3a3a3a)
    | PAL5_bg(PaletteAdwaitaLight, BG, 0xfafafb) | PAL6_bg(PaletteAdwaitaDark, BG, 0x222226)
    | PAL7_bg(PaletteFluentLight, BG, 0xfafafa) | PAL8_bg(PaletteFluentDark, BG, 0x1f1f1f)
  | PAL0_fg(PaletteLight, FG, 0x2a2a2a) | PAL1_fg(PaletteSepia, FG, 0x3b2f22) | PAL2_fg(PaletteDark, FG, 0xe2e2e2) | PAL3_fg(PaletteNight, FG, 0xc2b296) | PAL4_fg(PaletteGrey, FG, 0xe2e2e2)
    | PAL5_fg(PaletteAdwaitaLight, FG, 0x333338) | PAL6_fg(PaletteAdwaitaDark, FG, 0xe2e2e2)
    | PAL7_fg(PaletteFluentLight, FG, 0x242424) | PAL8_fg(PaletteFluentDark, FG, 0xe6e6e6)
  | PAL0_muted(PaletteLight, MUTED, 0x6b6b6b) | PAL1_muted(PaletteSepia, MUTED, 0x6e5e4a) | PAL2_muted(PaletteDark, MUTED, 0xa0a0a0) | PAL3_muted(PaletteNight, MUTED, 0x9a8a70) | PAL4_muted(PaletteGrey, MUTED, 0xb8b8b8)
    | PAL5_muted(PaletteAdwaitaLight, MUTED, 0x6b6b6b) | PAL6_muted(PaletteAdwaitaDark, MUTED, 0xa0a0a0)
    | PAL7_muted(PaletteFluentLight, MUTED, 0x616161) | PAL8_muted(PaletteFluentDark, MUTED, 0xadadad)
  | PAL0_card(PaletteLight, CARD, 0xffffff) | PAL1_card(PaletteSepia, CARD, 0xf7efdf) | PAL2_card(PaletteDark, CARD, 0x2a2a2a) | PAL3_card(PaletteNight, CARD, 0x2a231b) | PAL4_card(PaletteGrey, CARD, 0x444444)
    | PAL5_card(PaletteAdwaitaLight, CARD, 0xffffff) | PAL6_card(PaletteAdwaitaDark, CARD, 0x36363a)
    | PAL7_card(PaletteFluentLight, CARD, 0xffffff) | PAL8_card(PaletteFluentDark, CARD, 0x292929)
  | PAL0_line(PaletteLight, LINE, 0xdddddd) | PAL1_line(PaletteSepia, LINE, 0xd6c7a8) | PAL2_line(PaletteDark, LINE, 0x3d3d3d) | PAL3_line(PaletteNight, LINE, 0x3d342a) | PAL4_line(PaletteGrey, LINE, 0x4f4f4f)
    | PAL5_line(PaletteAdwaitaLight, LINE, 0xe0e0e1) | PAL6_line(PaletteAdwaitaDark, LINE, 0x434347)
    | PAL7_line(PaletteFluentLight, LINE, 0xe0e0e0) | PAL8_line(PaletteFluentDark, LINE, 0x3d3d3d)
  | PAL0_edge(PaletteLight, EDGE, 0x8a8a8a) | PAL1_edge(PaletteSepia, EDGE, 0x8f7d62) | PAL2_edge(PaletteDark, EDGE, 0x7a7a7a) | PAL3_edge(PaletteNight, EDGE, 0x857560) | PAL4_edge(PaletteGrey, EDGE, 0x999999)
    | PAL5_edge(PaletteAdwaitaLight, EDGE, 0x8a8a8a) | PAL6_edge(PaletteAdwaitaDark, EDGE, 0x8a8a8a)
    | PAL7_edge(PaletteFluentLight, EDGE, 0x616161) | PAL8_edge(PaletteFluentDark, EDGE, 0xadadad)
  | PAL0_bar(PaletteLight, BAR, 0x333333) | PAL1_bar(PaletteSepia, BAR, 0x4a3b2a) | PAL2_bar(PaletteDark, BAR, 0x111111) | PAL3_bar(PaletteNight, BAR, 0x15110c) | PAL4_bar(PaletteGrey, BAR, 0x2a2a2a)
    | PAL5_bar(PaletteAdwaitaLight, BAR, 0x4b4b4b) | PAL6_bar(PaletteAdwaitaDark, BAR, 0x0a0a0b)
    | PAL7_bar(PaletteFluentLight, BAR, 0x292929) | PAL8_bar(PaletteFluentDark, BAR, 0x141414)
  | PAL0_barfg(PaletteLight, BARFG, 0xffffff) | PAL1_barfg(PaletteSepia, BARFG, 0xf7efdf) | PAL2_barfg(PaletteDark, BARFG, 0xe2e2e2) | PAL3_barfg(PaletteNight, BARFG, 0xc2b296) | PAL4_barfg(PaletteGrey, BARFG, 0xe2e2e2)
    | PAL5_barfg(PaletteAdwaitaLight, BARFG, 0xededed) | PAL6_barfg(PaletteAdwaitaDark, BARFG, 0xe7e7e7)
    | PAL7_barfg(PaletteFluentLight, BARFG, 0xffffff) | PAL8_barfg(PaletteFluentDark, BARFG, 0xe6e6e6)
  | PAL0_accent(PaletteLight, ACCENT, 0x2f6f4f) | PAL1_accent(PaletteSepia, ACCENT, 0x7a4f1d) | PAL2_accent(PaletteDark, ACCENT, 0x7fc49b) | PAL3_accent(PaletteNight, ACCENT, 0xc9a36b) | PAL4_accent(PaletteGrey, ACCENT, 0x8fd0a8)
    | PAL5_accent(PaletteAdwaitaLight, ACCENT, 0x0461be) | PAL6_accent(PaletteAdwaitaDark, ACCENT, 0x81d0ff)
    | PAL7_accent(PaletteFluentLight, ACCENT, 0x115ea3) | PAL8_accent(PaletteFluentDark, ACCENT, 0x96c6fa)
  | PAL0_accentfg(PaletteLight, ACCENTFG, 0xffffff) | PAL1_accentfg(PaletteSepia, ACCENTFG, 0xffffff) | PAL2_accentfg(PaletteDark, ACCENTFG, 0x10231a) | PAL3_accentfg(PaletteNight, ACCENTFG, 0x1f1a14) | PAL4_accentfg(PaletteGrey, ACCENTFG, 0x10231a)
    | PAL5_accentfg(PaletteAdwaitaLight, ACCENTFG, 0xffffff) | PAL6_accentfg(PaletteAdwaitaDark, ACCENTFG, 0x1d1d20)
    | PAL7_accentfg(PaletteFluentLight, ACCENTFG, 0xffffff) | PAL8_accentfg(PaletteFluentDark, ACCENTFG, 0x242424)
  (* a highlight, opaque: the old translucent yellows over each page *)
  | PAL0_hl(PaletteLight, HL, 0xfde59a) | PAL1_hl(PaletteSepia, HL, 0xe6cf8a) | PAL2_hl(PaletteDark, HL, 0x6d5e2f) | PAL3_hl(PaletteNight, HL, 0x4f4318) | PAL4_hl(PaletteGrey, HL, 0x6d5e2f)
    | PAL5_hl(PaletteAdwaitaLight, HL, 0xfde59a) | PAL6_hl(PaletteAdwaitaDark, HL, 0x6d5e2f)
    | PAL7_hl(PaletteFluentLight, HL, 0xfde59a) | PAL8_hl(PaletteFluentDark, HL, 0x6d5e2f)
  | PAL0_barhi(PaletteLight, BARHI, 0x4a4a4a) | PAL1_barhi(PaletteSepia, BARHI, 0x5e4c38) | PAL2_barhi(PaletteDark, BARHI, 0x2e2e2e) | PAL3_barhi(PaletteNight, BARHI, 0x342b21) | PAL4_barhi(PaletteGrey, BARHI, 0x3d3d3d)
    | PAL5_barhi(PaletteAdwaitaLight, BARHI, 0x5b5b5b) | PAL6_barhi(PaletteAdwaitaDark, BARHI, 0x202021)
    | PAL7_barhi(PaletteFluentLight, BARHI, 0x3d3d3d) | PAL8_barhi(PaletteFluentDark, BARHI, 0x292929)
  | PAL0_banner(PaletteLight, BANNER, 0xfbe3e1) | PAL1_banner(PaletteSepia, BANNER, 0xfbe3e1) | PAL2_banner(PaletteDark, BANNER, 0xfbe3e1) | PAL3_banner(PaletteNight, BANNER, 0xfbe3e1) | PAL4_banner(PaletteGrey, BANNER, 0xfbe3e1)
    | PAL5_banner(PaletteAdwaitaLight, BANNER, 0xfbe3e1) | PAL6_banner(PaletteAdwaitaDark, BANNER, 0xfbe3e1)
    | PAL7_banner(PaletteFluentLight, BANNER, 0xfdf3f4) | PAL8_banner(PaletteFluentDark, BANNER, 0xfbe3e1)
  | PAL0_bannerfg(PaletteLight, BANNERFG, 0x6b1d16) | PAL1_bannerfg(PaletteSepia, BANNERFG, 0x6b1d16) | PAL2_bannerfg(PaletteDark, BANNERFG, 0x6b1d16) | PAL3_bannerfg(PaletteNight, BANNERFG, 0x6b1d16) | PAL4_bannerfg(PaletteGrey, BANNERFG, 0x6b1d16)
    | PAL5_bannerfg(PaletteAdwaitaLight, BANNERFG, 0x6b1d16) | PAL6_bannerfg(PaletteAdwaitaDark, BANNERFG, 0x6b1d16)
    | PAL7_bannerfg(PaletteFluentLight, BANNERFG, 0xb10e1c) | PAL8_bannerfg(PaletteFluentDark, BANNERFG, 0x6b1d16)
  | PAL0_mark(PaletteLight, MARK, 0xffb300) | PAL1_mark(PaletteSepia, MARK, 0xffb300) | PAL2_mark(PaletteDark, MARK, 0xffb300) | PAL3_mark(PaletteNight, MARK, 0xffb300) | PAL4_mark(PaletteGrey, MARK, 0xffb300)
    | PAL5_mark(PaletteAdwaitaLight, MARK, 0xffb300) | PAL6_mark(PaletteAdwaitaDark, MARK, 0xffb300)
    | PAL7_mark(PaletteFluentLight, MARK, 0xffb300) | PAL8_mark(PaletteFluentDark, MARK, 0xffb300)
  | PAL0_markfg(PaletteLight, MARKFG, 0x000000) | PAL1_markfg(PaletteSepia, MARKFG, 0x000000) | PAL2_markfg(PaletteDark, MARKFG, 0x000000) | PAL3_markfg(PaletteNight, MARKFG, 0x000000) | PAL4_markfg(PaletteGrey, MARKFG, 0x000000)
    | PAL5_markfg(PaletteAdwaitaLight, MARKFG, 0x000000) | PAL6_markfg(PaletteAdwaitaDark, MARKFG, 0x000000)
    | PAL7_markfg(PaletteFluentLight, MARKFG, 0x000000) | PAL8_markfg(PaletteFluentDark, MARKFG, 0x000000)
  | PAL0_danger(PaletteLight, DANGER, 0xb3261e) | PAL1_danger(PaletteSepia, DANGER, 0x9c2a1c) | PAL2_danger(PaletteDark, DANGER, 0xffb4ab) | PAL3_danger(PaletteNight, DANGER, 0xe8a598) | PAL4_danger(PaletteGrey, DANGER, 0xffb4ab)
    | PAL5_danger(PaletteAdwaitaLight, DANGER, 0xc30000) | PAL6_danger(PaletteAdwaitaDark, DANGER, 0xff938c)
    | PAL7_danger(PaletteFluentLight, DANGER, 0xb10e1c) | PAL8_danger(PaletteFluentDark, DANGER, 0xeeacb2)
  (* a second highlight, orange: the yellows' family, apart in hue *)
  | PAL0_hl2(PaletteLight, HL2, 0xfbc58a) | PAL1_hl2(PaletteSepia, HL2, 0xe8b880) | PAL2_hl2(PaletteDark, HL2, 0x7b5831) | PAL3_hl2(PaletteNight, HL2, 0x5c3f1f) | PAL4_hl2(PaletteGrey, HL2, 0x7b5831)
    | PAL5_hl2(PaletteAdwaitaLight, HL2, 0xfbc58a) | PAL6_hl2(PaletteAdwaitaDark, HL2, 0x7b5831)
    | PAL7_hl2(PaletteFluentLight, HL2, 0xfbc58a) | PAL8_hl2(PaletteFluentDark, HL2, 0x7b5831)
  (* the grey bar of the reading ruler, under the text (keyword: reading ruler, #566) *)
  | PAL0_ruler(PaletteLight, RULER, 0xe6e1d9) | PAL1_ruler(PaletteSepia, RULER, 0xdccfb8) | PAL2_ruler(PaletteDark, RULER, 0x45403a) | PAL3_ruler(PaletteNight, RULER, 0x0b0805) | PAL4_ruler(PaletteGrey, RULER, 0x111111)
    | PAL5_ruler(PaletteAdwaitaLight, RULER, 0xebebed) | PAL6_ruler(PaletteAdwaitaDark, RULER, 0x434347)
    | PAL7_ruler(PaletteFluentLight, RULER, 0xf0f0f0) | PAL8_ruler(PaletteFluentDark, RULER, 0x3d3d3d)

(* SURF(text, ground): text in role text on role ground is at least
   4.5:1 in every palette, and does not vibrate on it (one of them is
   calm); EDGEP(edge, ground): a control's edge in role edge on ground
   is at least 3:1 *)
#pub dataprop SURF(colour_role, colour_role) =
  | {text,ground:colour_role}
    {text_light,ground_light,
     text_sepia,ground_sepia,
     text_dark,ground_dark,
     text_night,ground_night,
     text_grey,ground_grey,
     text_adwaita_light,ground_adwaita_light,
     text_adwaita_dark,ground_adwaita_dark,
     text_fluent_light,ground_fluent_light,
     text_fluent_dark,ground_fluent_dark:int}
    SURFc(text, ground) of (
       PAL(PaletteLight, text, text_light), PAL(PaletteLight, ground, ground_light),
       $CT.CONTRAST(text_light, ground_light, 45), $H.NOVIB(text_light, ground_light),
       PAL(PaletteSepia, text, text_sepia), PAL(PaletteSepia, ground, ground_sepia),
       $CT.CONTRAST(text_sepia, ground_sepia, 45), $H.NOVIB(text_sepia, ground_sepia),
       PAL(PaletteDark, text, text_dark), PAL(PaletteDark, ground, ground_dark),
       $CT.CONTRAST(text_dark, ground_dark, 45), $H.NOVIB(text_dark, ground_dark),
       PAL(PaletteNight, text, text_night), PAL(PaletteNight, ground, ground_night),
       $CT.CONTRAST(text_night, ground_night, 45), $H.NOVIB(text_night, ground_night),
       PAL(PaletteGrey, text, text_grey), PAL(PaletteGrey, ground, ground_grey),
       $CT.CONTRAST(text_grey, ground_grey, 45), $H.NOVIB(text_grey, ground_grey),
       PAL(PaletteAdwaitaLight, text, text_adwaita_light), PAL(PaletteAdwaitaLight, ground, ground_adwaita_light),
       $CT.CONTRAST(text_adwaita_light, ground_adwaita_light, 45), $H.NOVIB(text_adwaita_light, ground_adwaita_light),
       PAL(PaletteAdwaitaDark, text, text_adwaita_dark), PAL(PaletteAdwaitaDark, ground, ground_adwaita_dark),
       $CT.CONTRAST(text_adwaita_dark, ground_adwaita_dark, 45), $H.NOVIB(text_adwaita_dark, ground_adwaita_dark),
       PAL(PaletteFluentLight, text, text_fluent_light), PAL(PaletteFluentLight, ground, ground_fluent_light),
       $CT.CONTRAST(text_fluent_light, ground_fluent_light, 45), $H.NOVIB(text_fluent_light, ground_fluent_light),
       PAL(PaletteFluentDark, text, text_fluent_dark), PAL(PaletteFluentDark, ground, ground_fluent_dark),
       $CT.CONTRAST(text_fluent_dark, ground_fluent_dark, 45), $H.NOVIB(text_fluent_dark, ground_fluent_dark))

#pub dataprop EDGEP(colour_role, colour_role) =
  | {edge,ground:colour_role}
    {edge_light,ground_light,
     edge_sepia,ground_sepia,
     edge_dark,ground_dark,
     edge_night,ground_night,
     edge_grey,ground_grey,
     edge_adwaita_light,ground_adwaita_light,
     edge_adwaita_dark,ground_adwaita_dark,
     edge_fluent_light,ground_fluent_light,
     edge_fluent_dark,ground_fluent_dark:int}
    EDGEc(edge, ground) of (
       PAL(PaletteLight, edge, edge_light), PAL(PaletteLight, ground, ground_light),
       $CT.CONTRAST(edge_light, ground_light, 30),
       PAL(PaletteSepia, edge, edge_sepia), PAL(PaletteSepia, ground, ground_sepia),
       $CT.CONTRAST(edge_sepia, ground_sepia, 30),
       PAL(PaletteDark, edge, edge_dark), PAL(PaletteDark, ground, ground_dark),
       $CT.CONTRAST(edge_dark, ground_dark, 30),
       PAL(PaletteNight, edge, edge_night), PAL(PaletteNight, ground, ground_night),
       $CT.CONTRAST(edge_night, ground_night, 30),
       PAL(PaletteGrey, edge, edge_grey), PAL(PaletteGrey, ground, ground_grey),
       $CT.CONTRAST(edge_grey, ground_grey, 30),
       PAL(PaletteAdwaitaLight, edge, edge_adwaita_light), PAL(PaletteAdwaitaLight, ground, ground_adwaita_light),
       $CT.CONTRAST(edge_adwaita_light, ground_adwaita_light, 30),
       PAL(PaletteAdwaitaDark, edge, edge_adwaita_dark), PAL(PaletteAdwaitaDark, ground, ground_adwaita_dark),
       $CT.CONTRAST(edge_adwaita_dark, ground_adwaita_dark, 30),
       PAL(PaletteFluentLight, edge, edge_fluent_light), PAL(PaletteFluentLight, ground, ground_fluent_light),
       $CT.CONTRAST(edge_fluent_light, ground_fluent_light, 30),
       PAL(PaletteFluentDark, edge, edge_fluent_dark), PAL(PaletteFluentDark, ground, ground_fluent_dark),
       $CT.CONTRAST(edge_fluent_dark, ground_fluent_dark, 30))

(* Each theme's hue families (css's harmony.bats): at most three arcs,
   none wider than 30 degrees. The first is the tint of its neutrals.
   Light: warm paper, a green accent, red for danger. Sepia: warm, its
   accent brown in the same family, red. Dark and grey: grey neutrals,
   the warm highlight, a green accent, red. Night: as sepia, on a dark
   ground. Adwaita's: a cold tint, its blue accent in the same family, the
   warm highlights, red. Fluent's: greys, a blue accent, the warm
   highlights, red. *)
#pub dataprop FAM(palette, int, int, int, int, int, int) =
  | FAM_light(PaletteLight, 25, 50, 135, 165, ~15, 15) of $H.FAMILIES(25, 50, 135, 165, ~15, 15)
  | FAM_sepia(PaletteSepia, 25, 50, 25, 50, ~15, 15) of $H.FAMILIES(25, 50, 25, 50, ~15, 15)
  | FAM_dark(PaletteDark, 25, 50, 130, 160, ~15, 15) of $H.FAMILIES(25, 50, 130, 160, ~15, 15)
  | FAM_night(PaletteNight, 25, 50, 25, 50, ~15, 15) of $H.FAMILIES(25, 50, 25, 50, ~15, 15)
  | FAM_grey(PaletteGrey, 25, 50, 130, 160, ~15, 15) of $H.FAMILIES(25, 50, 130, 160, ~15, 15)
  | FAM_adwaita_light(PaletteAdwaitaLight, 210, 240, 25, 50, ~15, 15) of $H.FAMILIES(210, 240, 25, 50, ~15, 15)
  | FAM_adwaita_dark(PaletteAdwaitaDark, 200, 230, 25, 50, ~15, 15) of $H.FAMILIES(200, 230, 25, 50, ~15, 15)
  | FAM_fluent_light(PaletteFluentLight, 200, 220, 25, 50, ~15, 15) of $H.FAMILIES(200, 220, 25, 50, ~15, 15)
  | FAM_fluent_dark(PaletteFluentDark, 200, 220, 25, 50, ~15, 15) of $H.FAMILIES(200, 220, 25, 50, ~15, 15)

(* A theme with dark text on a light ground asks nothing more; one with
   light text on a dark ground (Material's dark theme) has a ground that
   is not black, text that is not pure white, and an accent, a danger
   colour and control edges that are desaturated (calm) *)
#pub dataprop MODE(int, int, int, int, int, int) =
  | {ground,text,bar_text,accent,danger,edge:int} MODE_light(ground, text, bar_text, accent, danger, edge) of $H.LIGHTER(ground, text)
  | {ground,text,bar_text,accent,danger,edge:int} MODE_dark(ground, text, bar_text, accent, danger, edge) of
      ($H.LIGHTER(text, ground), $H.PEAK(ground, 18, 255), $H.PEAK(text, 0, 232), $H.PEAK(bar_text, 0, 232),
       $H.CALM(accent), $H.CALM(danger), $H.CALM(edge))

(* HARMONY(t): theme t follows the harmony rules. A theme is written only
   with this proof (theme), over the colours it writes (PAL):
   * its hues are at most three families (FAM);
   * its surfaces, bars, edges and text are neutrals of its first
     family: grey, or tinted with its hue and chroma at most 48;
   * every other colour is grey or in one of its families;
   * danger, and the error banner, are red; the highlights (yellow and
     orange) and a search mark are yellow to orange (30 to 60 degrees);
   * the accent and the danger colour are as saturated, within 0.3;
   * a card is lighter than the page;
   * body text is at least 7:1 (WCAG AAA), as a reader's should be;
   * a dark theme follows MODE_dark. *)
#pub dataprop HARMONY(palette) =
  | {theme_number:palette}{first_low,first_high,second_low,second_high,third_low,third_high:int}
    {ground,text,muted,card,line,edge,bar,bar_text,accent,accent_text,
     highlight,bar_high,banner,banner_text,mark,mark_text,danger,second_highlight,ruler:int}
    HARMONYc(theme_number) of (
      PAL(theme_number, BG, ground), PAL(theme_number, FG, text), PAL(theme_number, MUTED, muted),
      PAL(theme_number, CARD, card), PAL(theme_number, LINE, line), PAL(theme_number, EDGE, edge),
      PAL(theme_number, BAR, bar), PAL(theme_number, BARFG, bar_text), PAL(theme_number, ACCENT, accent),
      PAL(theme_number, ACCENTFG, accent_text), PAL(theme_number, HL, highlight), PAL(theme_number, BARHI, bar_high),
      PAL(theme_number, BANNER, banner), PAL(theme_number, BANNERFG, banner_text), PAL(theme_number, MARK, mark),
      PAL(theme_number, MARKFG, mark_text), PAL(theme_number, DANGER, danger), PAL(theme_number, HL2, second_highlight), PAL(theme_number, RULER, ruler),
      FAM(theme_number, first_low, first_high, second_low, second_high, third_low, third_high),
      $H.NEUTRAL(ground, 48, first_low, first_high), $H.NEUTRAL(text, 48, first_low, first_high),
      $H.NEUTRAL(muted, 48, first_low, first_high), $H.NEUTRAL(card, 48, first_low, first_high),
      $H.NEUTRAL(line, 48, first_low, first_high), $H.NEUTRAL(edge, 48, first_low, first_high),
      $H.NEUTRAL(bar, 48, first_low, first_high), $H.NEUTRAL(bar_text, 48, first_low, first_high),
      $H.NEUTRAL(bar_high, 48, first_low, first_high), $H.NEUTRAL(ruler, 48, first_low, first_high),
      $H.IN3(accent, first_low, first_high, second_low, second_high, third_low, third_high),
      $H.IN3(accent_text, first_low, first_high, second_low, second_high, third_low, third_high),
      $H.IN3(highlight, first_low, first_high, second_low, second_high, third_low, third_high),
      $H.IN3(banner, first_low, first_high, second_low, second_high, third_low, third_high),
      $H.IN3(banner_text, first_low, first_high, second_low, second_high, third_low, third_high),
      $H.IN3(mark, first_low, first_high, second_low, second_high, third_low, third_high),
      $H.IN3(mark_text, first_low, first_high, second_low, second_high, third_low, third_high),
      $H.IN3(danger, first_low, first_high, second_low, second_high, third_low, third_high),
      $H.IN3(second_highlight, first_low, first_high, second_low, second_high, third_low, third_high),
      $H.HUE(danger, ~15, 15), $H.HUE(banner, ~15, 15), $H.HUE(banner_text, ~15, 15),
      $H.HUE(highlight, 30, 60), $H.HUE(mark, 30, 60), $H.HUE(second_highlight, 30, 60),
      $H.SATNEAR(accent, danger, 30),
      $H.LIGHTER(card, ground),
      $CT.CONTRAST(text, ground, 70),
      MODE(ground, text, bar_text, accent, danger, edge))

(* dark text on a light ground in the first two themes, light on dark
   in the others *)

(* The shade over the incoming page as a page turns (reader.bats) is
   black at some strength over the whole page, text and all. Browsers
   blend it in sRGB, channel by channel: SHADE(c, strength, s) says the
   colour c under black at strength percent is s, each channel rounded
   (the LIN witnesses pin the six channels). SHADED(t, text, ground,
   strength, k): in theme t, text on ground under that shade still
   reaches k / 10. VEILED(t, strength): every pair the page shows does,
   its text at 7:1 (HARMONY's at rest) and the rest at 4.5:1 (SURF's):
   links, the two highlights and the marks (search, reading aloud). So
   a shade is written only at a strength that leaves the page legible
   (shade_rule): VEILED(t, strength) asks it (LEGIBLE_VEILED) of the
   theme's own palette and of every one a look draws the theme in
   (LOOKS_WEAR) *)
#pub dataprop SHADE(int, int, int) =
  | {r,g,b,shaded_r,shaded_g,shaded_b:nat | r < 256; g < 256; b < 256}{strength:nat | strength <= 100}
    {rl,rh,gl,gh,bl,bh,srl,srh,sgl,sgh,sbl,sbh:int |
     100 * shaded_r <= r * (100 - strength) + 50; r * (100 - strength) + 50 < 100 * shaded_r + 100;
     100 * shaded_g <= g * (100 - strength) + 50; g * (100 - strength) + 50 < 100 * shaded_g + 100;
     100 * shaded_b <= b * (100 - strength) + 50; b * (100 - strength) + 50 < 100 * shaded_b + 100}
    SHADEc(r * 65536 + g * 256 + b, strength, shaded_r * 65536 + shaded_g * 256 + shaded_b) of
      ($CT.LIN(r, rl, rh), $CT.LIN(g, gl, gh), $CT.LIN(b, bl, bh),
       $CT.LIN(shaded_r, srl, srh), $CT.LIN(shaded_g, sgl, sgh), $CT.LIN(shaded_b, sbl, sbh))

#pub dataprop SHADED(palette, colour_role, colour_role, int, int) =
  | {t:palette}{text,ground:colour_role}{strength,k:int}{text_colour,ground_colour,text_shaded,ground_shaded:int}
    SHADEDc(t, text, ground, strength, k) of (
      PAL(t, text, text_colour), PAL(t, ground, ground_colour),
      SHADE(text_colour, strength, text_shaded), SHADE(ground_colour, strength, ground_shaded),
      $CT.CONTRAST(text_shaded, ground_shaded, k))

#pub dataprop LEGIBLE_VEILED(palette, int) =
  | {t:palette}{strength:int}
    LEGIBLE_VEILEDc(t, strength) of (
      SHADED(t, FG, BG, strength, 70), SHADED(t, ACCENT, BG, strength, 45),
      SHADED(t, FG, HL, strength, 45), SHADED(t, FG, HL2, strength, 45),
      SHADED(t, MARKFG, MARK, strength, 45))

#pub dataprop WORN_VEILED(worn_palettes, int) =
  | {strength:int} WORN_VEILED_end(WornEnd, strength)
  | {worn:palette}{rest:worn_palettes}{strength:int}
    WORN_VEILED_more(WornMore(worn, rest), strength) of (LEGIBLE_VEILED(worn, strength), WORN_VEILED(rest, strength))

#pub dataprop VEILED(palette, int) =
  | {t:palette}{worn:worn_palettes}{strength:int}
    VEILEDc(t, strength) of (LOOKS_WEAR(t, worn), LEGIBLE_VEILED(t, strength), WORN_VEILED(worn, strength))

(* RULED(ground): a ground under the book's text, the grey bar of the reading ruler, leaves the body's text at 7:1 (HARMONY's at rest) and a link at 4.5:1 (SURF's), not vibrating, in every theme (keyword: reading ruler) *)
#pub dataprop RULED(colour_role) =
  | {ground:colour_role}
    {text_light,link_light,ground_light,
     text_sepia,link_sepia,ground_sepia,
     text_dark,link_dark,ground_dark,
     text_night,link_night,ground_night,
     text_grey,link_grey,ground_grey,
     text_adwaita_light,link_adwaita_light,ground_adwaita_light,
     text_adwaita_dark,link_adwaita_dark,ground_adwaita_dark,
     text_fluent_light,link_fluent_light,ground_fluent_light,
     text_fluent_dark,link_fluent_dark,ground_fluent_dark:int}
    RULEDc(ground) of (
       PAL(PaletteLight, FG, text_light), PAL(PaletteLight, ACCENT, link_light), PAL(PaletteLight, ground, ground_light),
       $CT.CONTRAST(text_light, ground_light, 70), $H.NOVIB(text_light, ground_light), $CT.CONTRAST(link_light, ground_light, 45),
       PAL(PaletteSepia, FG, text_sepia), PAL(PaletteSepia, ACCENT, link_sepia), PAL(PaletteSepia, ground, ground_sepia),
       $CT.CONTRAST(text_sepia, ground_sepia, 70), $H.NOVIB(text_sepia, ground_sepia), $CT.CONTRAST(link_sepia, ground_sepia, 45),
       PAL(PaletteDark, FG, text_dark), PAL(PaletteDark, ACCENT, link_dark), PAL(PaletteDark, ground, ground_dark),
       $CT.CONTRAST(text_dark, ground_dark, 70), $H.NOVIB(text_dark, ground_dark), $CT.CONTRAST(link_dark, ground_dark, 45),
       PAL(PaletteNight, FG, text_night), PAL(PaletteNight, ACCENT, link_night), PAL(PaletteNight, ground, ground_night),
       $CT.CONTRAST(text_night, ground_night, 70), $H.NOVIB(text_night, ground_night), $CT.CONTRAST(link_night, ground_night, 45),
       PAL(PaletteGrey, FG, text_grey), PAL(PaletteGrey, ACCENT, link_grey), PAL(PaletteGrey, ground, ground_grey),
       $CT.CONTRAST(text_grey, ground_grey, 70), $H.NOVIB(text_grey, ground_grey), $CT.CONTRAST(link_grey, ground_grey, 45),
       PAL(PaletteAdwaitaLight, FG, text_adwaita_light), PAL(PaletteAdwaitaLight, ACCENT, link_adwaita_light), PAL(PaletteAdwaitaLight, ground, ground_adwaita_light),
       $CT.CONTRAST(text_adwaita_light, ground_adwaita_light, 70), $H.NOVIB(text_adwaita_light, ground_adwaita_light), $CT.CONTRAST(link_adwaita_light, ground_adwaita_light, 45),
       PAL(PaletteAdwaitaDark, FG, text_adwaita_dark), PAL(PaletteAdwaitaDark, ACCENT, link_adwaita_dark), PAL(PaletteAdwaitaDark, ground, ground_adwaita_dark),
       $CT.CONTRAST(text_adwaita_dark, ground_adwaita_dark, 70), $H.NOVIB(text_adwaita_dark, ground_adwaita_dark), $CT.CONTRAST(link_adwaita_dark, ground_adwaita_dark, 45),
       PAL(PaletteFluentLight, FG, text_fluent_light), PAL(PaletteFluentLight, ACCENT, link_fluent_light), PAL(PaletteFluentLight, ground, ground_fluent_light),
       $CT.CONTRAST(text_fluent_light, ground_fluent_light, 70), $H.NOVIB(text_fluent_light, ground_fluent_light), $CT.CONTRAST(link_fluent_light, ground_fluent_light, 45),
       PAL(PaletteFluentDark, FG, text_fluent_dark), PAL(PaletteFluentDark, ACCENT, link_fluent_dark), PAL(PaletteFluentDark, ground, ground_fluent_dark),
       $CT.CONTRAST(text_fluent_dark, ground_fluent_dark, 70), $H.NOVIB(text_fluent_dark, ground_fluent_dark), $CT.CONTRAST(link_fluent_dark, ground_fluent_dark, 45))

(* BLEND(c, v, strength, s): colour c under a veil of colour v at strength percent is s, each channel rounded (the page turn's SHADE is the veil black); DIMS(t, text, ground, strength, k): in theme t, text and ground both under a veil of the page's ground at that strength still reach k / 10 *)
#pub dataprop BLEND(int, int, int, int) =
  | {r,g,b,vr,vg,vb,blended_r,blended_g,blended_b:nat | r < 256; g < 256; b < 256; vr < 256; vg < 256; vb < 256}{strength:nat | strength <= 100}
    {rl,rh,gl,gh,bl,bh,vrl,vrh,vgl,vgh,vbl,vbh,srl,srh,sgl,sgh,sbl,sbh:int |
     100 * blended_r <= r * (100 - strength) + vr * strength + 50; r * (100 - strength) + vr * strength + 50 < 100 * blended_r + 100;
     100 * blended_g <= g * (100 - strength) + vg * strength + 50; g * (100 - strength) + vg * strength + 50 < 100 * blended_g + 100;
     100 * blended_b <= b * (100 - strength) + vb * strength + 50; b * (100 - strength) + vb * strength + 50 < 100 * blended_b + 100}
    BLENDc(r * 65536 + g * 256 + b, vr * 65536 + vg * 256 + vb, strength, blended_r * 65536 + blended_g * 256 + blended_b) of
      ($CT.LIN(r, rl, rh), $CT.LIN(g, gl, gh), $CT.LIN(b, bl, bh),
       $CT.LIN(vr, vrl, vrh), $CT.LIN(vg, vgl, vgh), $CT.LIN(vb, vbl, vbh),
       $CT.LIN(blended_r, srl, srh), $CT.LIN(blended_g, sgl, sgh), $CT.LIN(blended_b, sbl, sbh))

#pub dataprop DIMS(palette, colour_role, colour_role, int, int) =
  | {t:palette}{text,ground:colour_role}{strength,k:int}{text_colour,ground_colour,page_colour,text_dimmed,ground_dimmed:int}
    DIMSc(t, text, ground, strength, k) of (
      PAL(t, text, text_colour), PAL(t, ground, ground_colour), PAL(t, BG, page_colour),
      BLEND(text_colour, page_colour, strength, text_dimmed), BLEND(ground_colour, page_colour, strength, ground_dimmed),
      $CT.CONTRAST(text_dimmed, ground_dimmed, k))

(* DIMMED(t, strength): the lines the reading ruler's Shade and Lightbox dim, under a veil of the page's ground at strength percent, stay legible in theme t: the text at 4.5:1 on the page, a link at 3:1 and the text on a highlight at 3:1; a veil is written only at a strength so proven (keyword: reading ruler), for the theme's own palette and for every one a look draws it in (LEGIBLE_DIMMED of each) *)
#pub dataprop LEGIBLE_DIMMED(palette, int) =
  | {t:palette}{strength:int}
    LEGIBLE_DIMMEDc(t, strength) of (
      DIMS(t, FG, BG, strength, 45), DIMS(t, ACCENT, BG, strength, 30), DIMS(t, FG, HL, strength, 30))

#pub dataprop WORN_DIMMED(worn_palettes, int) =
  | {strength:int} WORN_DIMMED_end(WornEnd, strength)
  | {worn:palette}{rest:worn_palettes}{strength:int}
    WORN_DIMMED_more(WornMore(worn, rest), strength) of (LEGIBLE_DIMMED(worn, strength), WORN_DIMMED(rest, strength))

#pub dataprop DIMMED(palette, int) =
  | {t:palette}{worn:worn_palettes}{strength:int}
    DIMMEDc(t, strength) of (LOOKS_WEAR(t, worn), LEGIBLE_DIMMED(t, strength), WORN_DIMMED(worn, strength))

end
