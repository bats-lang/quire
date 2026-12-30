(* Fluent's switch edge off given the accent's proof: fluent_rules draws that edge in the edge's role, which only E_edge_card proves (quire#1433, keyword: platform look) *)
fn _static_fluent_rules_edge_of_the_accent {left:nat | left >= 830} (sheet: sheet(left, false, false)): [after:nat | after >= left - 830] sheet(after, false, false) =
  fluent_rules(E_accent_card, E_accent_card | sheet)
