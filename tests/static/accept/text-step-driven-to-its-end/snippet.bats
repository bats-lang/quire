(* A stepped take, given a number of steps, is the step it was or TextStepDone: the answer is a take of the same entry's cells by the same method *)
fun _static_drive {kind:$Z.inflate_kind}{l:agz}{n:pos}{cs:$A.cells}{fuel:nat} .<fuel>.
  (step: text_step(kind, cs, l, n), fuel: int fuel): text_step(kind, cs, l, n) =
  case+ step of
  | ~TextStepDone(back, taken) => TextStepDone(back, taken)
  | other => if fuel <= 0 then other else _static_drive(text_step_next(other, 4), fuel - 1)

fn _static_stepped {kind:$Z.inflate_kind}{l:agz}{n:pos}{cs:$A.cells}
  (length: $A.CLEN(cs, n) | method: entry_method(kind), compressed: $A.barr(l, n, cs), n: int n): @($A.barr(l, n, cs), text_taken(kind, cs)) =
  case+ _static_drive(text_step_start(length | method, compressed, n, false, 0, 0), 1000) of
  | ~TextStepDone(back, taken) => @(back, taken)
  | other => @(text_step_abandon(other), TextMalformed())

(* A step given up gives back the array of the compressed data it was started on *)
fn _static_abandoned {kind:$Z.inflate_kind}{l:agz}{n:pos}{cs:$A.cells}
  (length: $A.CLEN(cs, n) | method: entry_method(kind), compressed: $A.barr(l, n, cs), n: int n): $A.barr(l, n, cs) =
  text_step_abandon(text_step_start(length | method, compressed, n, false, 0, 0))
