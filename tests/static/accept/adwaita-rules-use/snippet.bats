(* Adwaita's rules given the proofs of the pairs its switch's edges are drawn in, the edge's and the accent's on the card (quire#1434, keyword: platform look) *)
fn _static_adwaita_rules_use {left:nat | left >= 1190} (sheet: sheet(left, false, false)): [after:nat | after >= left - 1190] sheet(after, false, false) =
  adwaita_rules(E_edge_card, E_accent_card | sheet)
