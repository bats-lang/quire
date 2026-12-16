(* A read of storage whose failure is left out: it would be taken for
   nothing stored, and what is saved next would go over it (#174) *)
fn _static_unhandled (found: $KV.kv_lookup): void =
  case+ kv_lookup_content(found) of
  | ~NoStoredContent() => ()
