(* Adwaita's switch edge off given the accent's proof: adwaita_rules draws that edge in the edge's role, which only E_edge_card proves (quire#1434, keyword: platform look) *)
fn _static_adwaita_rules_edge_of_the_accent {left:nat | left >= 1190} (sheet: sheet(left, false, false)): [after:nat | after >= left - 1190] sheet(after, false, false) =
  adwaita_rules(E_accent_card, E_accent_card | sheet)
