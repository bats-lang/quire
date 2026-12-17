(* Apple's switch on the card: its edge and its fill in the accent, under the proof Material's switch states (keyword: platform look) *)
fn _static_hig_rules_use {left:nat | left >= 40} (sheet: sheet(left, false, true)): [after:nat | after >= left - 40] sheet(after, false, true) =
  accent(E_accent_card | sheet, RoleAccent(), RoleCard())
