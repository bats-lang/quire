(* job_clock_tests: the tests of the seconds job-clock prints (keyword: job clock, quire#1195) *)

#include "share/atspre_staload.hats"

staload "job_clock.sats"

$UNITTEST.run begin

fn test_seconds_between_two_times (): bool = job_seconds(1000, 1042) = 42

fn test_same_second_is_zero (): bool = job_seconds(1000, 1000) = 0

fn test_clock_gone_back_is_zero (): bool = job_seconds(1000, 990) = 0

fn test_times_far_from_zero (): bool = job_seconds(1790000000, 1790001800) = 1800

end
