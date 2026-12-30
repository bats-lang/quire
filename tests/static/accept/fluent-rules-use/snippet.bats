(* Fluent's rules given the proofs of the pairs its switch's edges are drawn in, the edge's and the accent's on the card (quire#1433, keyword: platform look) *)
fn _static_fluent_rules_use {left:nat | left >= 830} (sheet: sheet(left, false, false)): [after:nat | after >= left - 830] sheet(after, false, false) =
  fluent_rules(E_edge_card, E_accent_card | sheet)
