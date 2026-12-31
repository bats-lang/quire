(* A key longer than its array left out of a match would be dropped unsaid (keyword: json-key) *)
fn _static_key_read (read: key_read(16)): int =
  case+ read of
  | ~KeyWhole(key_len) => key_len
  | ~KeyNone() => ~1
