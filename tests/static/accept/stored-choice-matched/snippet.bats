(* A font read, with what is not known answered: a choice of its own, never another font *)
fn _static_read (written: written_choice): bool =
  case+ font_read(written) of
  | ~Chosen(number) => (case+ font_of_number(number) of Literata() => true | Inter() => true | BookFont() => true | Atkinson() => true)
  | ~NotKnown(_) => false
