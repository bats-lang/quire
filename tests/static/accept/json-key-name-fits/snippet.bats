(* A name as long as the key's array is one it can hold (keyword: json-key) *)
fn _static_key_name {key_loc:agz}{key_len:nat | key_len <= 16} (key: !$A.arr(byte, key_loc, 16), key_len: int key_len): bool =
  jr_key_is(key, key_len, "paragraphSpacing")
