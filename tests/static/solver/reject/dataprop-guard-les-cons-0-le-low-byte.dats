#include "share/atspre_staload.hats"
(* quire src/fields.bats LES, copied: see solver_fixtures guards.
   False variant: the guard atom `0 <= low_byte` of LES_cons shifted by 1: `0 <= (low_byte) + 1` *)
datasort bytes =
  | bnil of ()
  | bcons of (int, bytes)

dataprop LES(int, int, bytes) =
  | {low_byte:int | 0 <= low_byte; low_byte < 128} LES_last(1, low_byte, bcons(low_byte, bnil()))
  | {low_byte:int | 128 <= low_byte; low_byte < 256} LES_last_neg(1, low_byte - 256, bcons(low_byte, bnil()))
  | {byte_count:pos}{rest_number:int}{low_byte:int | 0 <= low_byte; low_byte < 256}{octets:bytes}
    LES_cons(byte_count+1, low_byte + 256*rest_number, bcons(low_byte, octets)) of LES(byte_count, rest_number, octets)

prfn probe_0_le_low_byte {byte_count:pos}{rest_number:int}{low_byte:int | 0 <= (low_byte) + 1; low_byte < 256}{octets:bytes} (premise1: LES(byte_count, rest_number, octets)): LES(byte_count+1, low_byte + 256*rest_number, bcons(low_byte, octets)) = LES_cons{byte_count}{rest_number}{low_byte}{octets}(premise1)
