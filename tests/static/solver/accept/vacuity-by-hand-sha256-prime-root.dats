#include "share/atspre_staload.hats"
(* sha256 src/lib.bats:2066 PRIME, by hand (a dataprop has no lemma to copy; the guard of PRIME_mk is this call: 2 is the integer root of 7 (4 <= 7 < 9)). Its arguments are literals, so the solver computes the products exactly. Control: the true literals, accepted *)
extern prfun guard {r:nat}{p:int | 2 <= p; r*r <= p; p < (r+1)*(r+1)} (): void
prfn claim (): void = guard{2}{7}()
