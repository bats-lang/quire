(* A name put where the choice has one of its own, and nothing where what is stored stays *)
fn _static_name_put {l:agz} (out: !$A.arr(byte, l, 40), written: name_written): [stop:nat] int stop =
  case+ written of
  | ~NameIs(name) => choice_name_put(out, 0, name)
  | ~NameStays() => 0
