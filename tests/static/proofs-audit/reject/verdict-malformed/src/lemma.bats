prfun xor_pair {left,right:nat} .<left+right>. (): [joined:nat] XOR(left, right, joined) =
  sif left == 0 then XOR_nil()
  else (sif left == 2*(left/2) then xor_double(xor_pair{left/2,right/2}()) else XOR_11(xor_pair{left/2,right/2}()))
