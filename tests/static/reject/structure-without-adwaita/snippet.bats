(* Adwaita left out of the structure's match on the look: a look would have no place for its way out of a sheet (keyword: look structure) *)
fn _static_structure_without_adwaita (worn: look): structure =
  case+ worn of
  | Material() => MaterialStructure()
  | Hig() => HigStructure()
  | Fluent() => MaterialStructure()
