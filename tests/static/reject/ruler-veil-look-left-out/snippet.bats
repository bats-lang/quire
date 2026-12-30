(* A veil whose list of palettes ends before the last look's: every look that draws the theme in a palette of its own is asked (quire#1433, keyword: platform look) *)
fn _static_ruler_veil_look_left_out {left:nat | left >= 120} (sheet: sheet(left, false, false)): [after:nat | after >= left - 120] sheet(after, false, false) =
  dim_rule(DIMMEDc(WEARS_light(), LD_light_25, WORN_DIMMED_more(LD_adwaita_light_25, WORN_DIMMED_end())) | sheet, Light(), 25)
