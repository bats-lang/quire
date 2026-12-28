(* A place said to be of the book in hand, without the question that makes one (quire#1541) *)
fn _static_not_asked (chapter: Int): $P.promise(load_outcome, $P.Chained) = _goto(PlaceInHand(), chapter, 0, ~1)
