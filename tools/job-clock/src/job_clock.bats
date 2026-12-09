(* job_clock: how long a job took, from the modification times of two files (keyword: job clock, quire#1195) *)

#include "share/atspre_staload.hats"

(* The seconds from started to now; 0 when the clock of the machine went back between the two (no negative time is printed) *)
#pub fn job_seconds (started: int, now: int): int

implement job_seconds (started, now) =
  if now <= started then 0 else now - started
