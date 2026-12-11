(* job_watch_tests: the tests of the numbers job-watch decides (keyword: job watch, quire#1361) *)

#include "share/atspre_staload.hats"

staload "job_watch.sats"

$UNITTEST.run begin

fn test_an_exit_is_its_status (): bool = let
  val e = CheckExited(3)
  val s = end_status(e)
  val () = check_end_free(e)
in s = 3 end

fn test_a_success_is_zero (): bool = let
  val e = CheckExited(0)
  val s = end_status(e)
  val () = check_end_free(e)
in s = 0 end

fn test_a_signal_is_128_and_its_number (): bool = let
  val e = CheckSignaled(9)
  val s = end_status(e)
  val () = check_end_free(e)
in s = 137 end

fn test_a_check_not_started_is_127 (): bool = let
  val e = CheckNotStarted(2)
  val s = end_status(e)
  val () = check_end_free(e)
in s = 127 end

fn test_a_failed_wait_is_one (): bool = let
  val e = CheckWaitFailed(10)
  val s = end_status(e)
  val () = check_end_free(e)
in s = 1 end

fn test_an_unexpected_wait_is_one (): bool = let
  val e = CheckWaitUnexpected(4991)
  val s = end_status(e)
  val () = check_end_free(e)
in s = 1 end

fn test_ten_minutes_of_five_seconds (): bool = watch_rounds(600, 5) = 120

fn test_a_short_watch_is_one_round (): bool = watch_rounds(2, 5) = 1

end
