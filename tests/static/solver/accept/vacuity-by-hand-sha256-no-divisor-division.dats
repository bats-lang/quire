#include "share/atspre_staload.hats"
(* sha256 src/lib.bats:2063 NO_DIVISOR, by hand (a dataprop has no lemma to copy; the guard of NO_DIVISOR_step is this call: 10 is 3 * 3 + 1, with 3 <= the root 3). Its arguments are literals, so the solver computes the products exactly. Control: the true literals, accepted *)
extern prfun guard {q,m:nat}{n,d,r:int | d <= r; 0 < m; m < d; n == d*q + m} (): void
prfn claim (): void = guard{3,1}{10,3,3}()
