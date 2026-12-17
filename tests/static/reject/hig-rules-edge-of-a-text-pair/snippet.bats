(* Apple's switch edge given the proof of a text pair: only EDGEP stands for an edge, in Apple's look as in Material's (keyword: platform look) *)
fn _static_hig_rules_edge_of_a_text_pair {left:nat | left >= 40} (sheet: sheet(left, false, true)): [after:nat | after >= left - 40] sheet(after, false, true) =
  accent(S_accentfg_accent | sheet, RoleAccent(), RoleCard())
