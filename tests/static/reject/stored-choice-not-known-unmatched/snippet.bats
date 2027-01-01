(* A font read with a name not known forgotten: nothing would say what the setting becomes *)
fn _static_read (written: written_choice): font =
  case+ font_read(written) of
  | ~Chosen(number) => font_of_number(number)
