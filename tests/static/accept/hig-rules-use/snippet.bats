(* Apple's rules given the proofs of the pairs their edges are drawn in, the edge's and the accent's on the card (keyword: platform look) *)
fn _static_hig_rules_use {left:nat | left >= 1000} (sheet: sheet(left, false, false)): [after:nat | after >= left - 1000] sheet(after, false, false) =
  hig_rules(E_edge_card, E_accent_card | sheet)
