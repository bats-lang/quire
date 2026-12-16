#target native
(* record-gen -- writes src/<name>rec.bats and src/<name>image.bats from tools/record-gen/tables.json; run at the root of quire (keyword: record generator) *)

#include "share/atspre_staload.hats"

staload "generate.sats"

implement main0 () =
  if generate("", true) then () else exit(1)
