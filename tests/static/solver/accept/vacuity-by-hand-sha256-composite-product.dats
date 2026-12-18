#include "share/atspre_staload.hats"
(* sha256 src/lib.bats:2068 COMPOSITE, by hand (a dataprop has no lemma to copy; the guard of COMPOSITE_mk is this call: 9 is 3 * 3). Its arguments are literals, so the solver computes the products exactly. Control: the true literals, accepted *)
extern prfun guard {d,q:int | 2 <= d; 2 <= q}{n:int | n == d*q} (): void
prfn claim (): void = guard{3,3}{9}()
