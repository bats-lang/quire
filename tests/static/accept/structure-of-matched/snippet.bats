(* The structure of each look, and each structure's symbol of the way back, matched whole (keyword: look structure) *)
fn _static_structure_matched (worn: look): icon =
  case+ worn of
  | Material() => _back_icon(structure_of(worn))
  | Hig() => _back_icon(HigStructure())
  | Adwaita() => _back_icon(MaterialStructure())
  | Fluent() => _back_icon(MaterialStructure())
