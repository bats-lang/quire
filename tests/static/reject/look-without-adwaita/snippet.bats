(* Adwaita left out of a match on the look: the look only the setting gives would have no name (quire#1434, keyword: platform look) *)
fn _static_look_without_adwaita (the_look: look): string =
  case+ the_look of
  | Material() => "material"
  | Hig() => "hig"
  | Fluent() => "fluent"
