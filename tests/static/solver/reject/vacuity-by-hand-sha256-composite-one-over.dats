#include "share/atspre_staload.hats"
(* sha256 src/lib.bats:2068 COMPOSITE, by hand (a dataprop has no lemma to copy; the guard of COMPOSITE_mk is this call: 9 is 3 * 3). Its arguments are literals, so the solver computes the products exactly. Change: n one over, 10 for 3 * 3, which the guard must refuse *)
extern prfun guard {d,q:int | 2 <= d; 2 <= q}{n:int | n == d*q} (): void
prfn claim (): void = guard{3,3}{10}()
