(* Apple's switch edge off given the accent's proof: hig_rules draws that edge in the edge's role, which only E_edge_card proves (keyword: platform look) *)
fn _static_hig_rules_edge_of_the_accent {left:nat | left >= 820} (sheet: sheet(left, false, false)): [after:nat | after >= left - 820] sheet(after, false, false) =
  hig_rules(E_accent_card, E_accent_card | sheet)
