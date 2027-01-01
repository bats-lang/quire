(* A name one byte longer than any that is read: it would be written, and not be known when it is read *)
fn _static_name_put {l:agz} (out: !$A.arr(byte, l, 40)): [stop:nat] int stop =
  choice_name_put(out, 0, "a-shelf-name-one-byte-over-the-ma")
