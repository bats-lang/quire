(* record_gen_tests: the modules in src/ are what the tables make, byte for byte (keyword: record generator) *)

#include "share/atspre_staload.hats"

staload "generate.sats"

$UNITTEST.run begin

(* bats test runs in tools/record-gen, so the root of quire is two directories up *)
fn test_modules_are_what_the_tables_make (): bool = generate("../../", false)

end
