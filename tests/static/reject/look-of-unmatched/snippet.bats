(* A Mac's look with Firefox left out: Gecko on a Mac would have no look
   (keyword: platform look) *)
fn _static_unmatched (engine: look_engine): look =
  case+ engine of
  | LookEngineBlink() => Material()
  | LookEngineWebKit() => Hig()
  | LookEngineUnexpected() => Material()
