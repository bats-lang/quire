(* Fluent left out of a match on the look: the look every browser on Windows wears would have no name (quire#1433, keyword: platform look) *)
fn _static_look_without_fluent (the_look: look): string =
  case+ the_look of
  | Material() => "material"
  | Hig() => "hig"
  | Adwaita() => "adwaita"
