(* Inter and the book's own font with their numbers exchanged: what is stored as the one would be read as the other *)
fn _static_number {number:int} (choice: font_at(number)): int number =
  case+ choice of
  | Literata() => 0 | Inter() => 2 | BookFont() => 1 | Atkinson() => 3
