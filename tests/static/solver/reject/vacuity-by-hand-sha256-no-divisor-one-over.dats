#include "share/atspre_staload.hats"
(* sha256 src/lib.bats:2063 NO_DIVISOR, by hand (a dataprop has no lemma to copy; the guard of NO_DIVISOR_step is this call: 10 is 3 * 3 + 1, with 3 <= the root 3). Its arguments are literals, so the solver computes the products exactly. Change: n one over, 11 for 3 * 3 + 1, which the guard must refuse *)
extern prfun guard {q,m:nat}{n,d,r:int | d <= r; 0 < m; m < d; n == d*q + m} (): void
prfn claim (): void = guard{3,1}{11,3,3}()
