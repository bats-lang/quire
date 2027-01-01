(* What a record is given for a choice with the one that stays forgotten: a name not known would be written over *)
fn _static_name (written: name_written): choice_name =
  case+ written of
  | ~NameIs(name) => name
