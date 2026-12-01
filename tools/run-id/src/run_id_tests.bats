(* run_id_tests: the tests of run-id's span (keyword: run id, quire#1200) *)

#include "share/atspre_staload.hats"

#use array as A
#use builder as B

staload "run_id.sats"

(* The run number run_id_span finds in a text of under 4096 bytes, as its digit count * 1000 + its first digit, or ~1 *)
fn found_in {s:nat | s < 4096} (text: string s): int = let
  var b = $B.create()
  val () = $B.bput(b, text)
  val @(arr, len) = $B.to_arr(b)
  val @(fz, bv) = $A.freeze<byte>(arr)
  val @(s, e) = run_id_span(bv, 0, len)
  val n = (if s < 0 then ~1 else e - s): int
  val first = (if s < 0 then 0 else byte2int0($A.read<byte>(bv, s))): int
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  if n < 0 then ~1 else n * 1000 + first - 48
end

$UNITTEST.run begin

fn test_run_url_gives_its_number (): bool =
  found_in("https://github.com/bats-lang/quire/actions/runs/123456789") = 9 * 1000 + 1

fn test_one_digit (): bool = found_in("https://github.com/o/r/actions/runs/7") = 1007

fn test_no_slash_is_the_whole_text (): bool = found_in("42") = 2004

fn test_trailing_slash_is_none (): bool = found_in("https://github.com/o/r/actions/runs/123/") = ~1

fn test_empty_is_none (): bool = found_in("") = ~1

fn test_letters_are_none (): bool = found_in("https://github.com/o/r/actions/runs/12a") = ~1

fn test_attempt_suffix_is_none (): bool = found_in("https://github.com/o/r/actions/runs/123/attempts/2x") = ~1

fn test_the_last_segment_only (): bool = found_in("a/1/b/55") = 2005

end
