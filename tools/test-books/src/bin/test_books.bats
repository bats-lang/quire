#target native
(* test-books -- writes the books the e2e specs open, from the descriptions in tools/test-books, to dist/made-books; run at the root of quire (keyword: test books) *)

#include "share/atspre_staload.hats"

staload "make_books.sats"

implement main0 () =
  if make_books("") then () else exit(1)
