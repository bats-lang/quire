(* A name longer than the key's array would never be found: it does not type-check (keyword: json-key) *)
fn _static_key_name {key_loc:agz}{key_len:nat | key_len <= 16} (key: !$A.arr(byte, key_loc, 16), key_len: int key_len): bool =
  jr_key_is(key, key_len, "readingRulerLines")
