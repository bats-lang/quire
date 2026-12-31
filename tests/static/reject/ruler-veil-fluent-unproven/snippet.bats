(* A veil proven for quire's own light palette and the one Adwaita's look draws, not for the one Fluent's look draws Light in (quire#1433, keyword: platform look) *)
fn _static_ruler_veil_fluent_unproven {left:nat | left >= 120} (sheet: sheet(left, false, false)): [after:nat | after >= left - 120] sheet(after, false, false) =
  dim_rule(DIMMEDc(WEARS_light(), LD_light_25, WORN_DIMMED_more(LD_adwaita_light_25, WORN_DIMMED_more(LD_light_25, WORN_DIMMED_end()))) | sheet, Light(), 25)
