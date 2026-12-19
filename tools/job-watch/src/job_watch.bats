(* job_watch: what the steps of a watched job decide from numbers (keyword: job watch, quire#1361) *)

#include "share/atspre_staload.hats"

(* The exit status a finished check gives the step that waits for it: its own status when it exited, 128 + the
   signal when a signal ended it (as a shell says it), 1 when the wait failed or answered neither *)
#pub datavtype check_end =
  | CheckExited of (int)
  | CheckSignaled of (int)
  | CheckNotStarted of (int)
  | CheckWaitFailed of (int)
  | CheckWaitUnexpected of (int)

#pub fn end_status (e: !check_end): int

#pub fn check_end_free (e: check_end): void

(* How many waits of `step` seconds a watch of `seconds` makes: at least one, so a watch is never empty *)
#pub fn watch_rounds (seconds: int, step: int): int

implement end_status (e) =
  case+ e of
  | CheckExited(n) => if n < 0 then 1 else if n > 255 then 1 else n
  | CheckSignaled(n) => if n < 1 then 1 else if n > 127 then 1 else 128 + n
  | CheckNotStarted(_) => 127
  | CheckWaitFailed(_) => 1
  | CheckWaitUnexpected(_) => 1

implement check_end_free (e) =
  case+ e of
  | ~CheckExited(_) => ()
  | ~CheckSignaled(_) => ()
  | ~CheckNotStarted(_) => ()
  | ~CheckWaitFailed(_) => ()
  | ~CheckWaitUnexpected(_) => ()

implement watch_rounds (seconds, step) =
  if step < 1 then 1
  else if seconds < step then 1
  else seconds / step
