(* job_clock: how long a job took, from the modification times of two paths (keyword: job clock, quire#1195) *)

#include "share/atspre_staload.hats"

#use array as A
#use file as F
#use result as R

(* The seconds from started to now; 0 when the clock of the machine went back between the two (no negative time is printed) *)
#pub fn job_seconds (started: int, now: int): int

implement job_seconds (started, now) =
  if now <= started then 0 else now - started

(* What job_took found: the seconds, or the step that failed, each its own case *)
#pub datavtype job_took_answer =
  | JobTook of (int)          (* the seconds from the job's first step to now *)
  | EventPathNoDirectory      (* the event file's path has no slash, so no directory is named *)
  | ScratchNotMade            (* the scratch file could not be made or closed *)
  | StartUnread               (* the modification time of the event file's directory could not be read *)
  | NowUnread                 (* the modification time of the scratch file could not be read *)

(* The seconds from the job's first step to now (keyword: job clock start, quire#1437). The runner writes the event
   file event[0, en) again, in place, as each step starts, so the file's own time is the clock step's; its directory
   was made with it by the job's first step, in a temp directory the runner empties as the job starts, and keeps
   that time. Now is the modification time of the scratch file scratch[0, sn), made or emptied here, which must be
   outside that directory. *)
#pub fn job_took {le:agz}{ne:pos | ne < 1048576}{ls:agz}{ns:pos | ns < 1048576}
  (event: !$A.borrow(byte, le, ne), en: int ne, scratch: !$A.borrow(byte, ls, ns), sn: int ns): job_took_answer

(* The index of the last slash of bv[0, n), or ~1 when there is none *)
fun last_slash {l:agz}{n:pos}{i:nat | i <= n}{f:int | ~1 <= f; f < n} .<n - i>.
  (bv: !$A.borrow(byte, l, n), n: int n, i: int i, found: int f): [r:int | ~1 <= r; r < n] int r =
  if i >= n then found
  else if byte2int0($A.read<byte>(bv, i)) = 47 then last_slash(bv, n, i + 1, i)
  else last_slash(bv, n, i + 1, found)

(* src[0, k) copied to dst[0, k) *)
fun copy_prefix {ls:agz}{ns:pos}{ld:agz}{k:pos | k <= ns}{i:nat | i <= k} .<k - i>.
  (src: !$A.borrow(byte, ls, ns), dst: !$A.arr(byte, ld, k), k: int k, i: int i): void =
  if i >= k then ()
  else let
    val () = $A.set<byte>(dst, i, $A.read<byte>(src, i))
  in copy_prefix(src, dst, k, i + 1) end

(* The file at path p, made empty; its modification time is now *)
fn touch {l:agz}{n:pos | n < 1048576}
  (p: !$A.borrow(byte, l, n), n: int n): bool =
  (case+ $F.file_open(p, n, $F.WriteOnly(), $F.CreateOrTruncate(), 384) of
  | ~$R.err(_) => false
  | ~$R.ok(fd) =>
    (case+ $F.file_close(fd) of
    | ~$R.ok(_) => true
    | ~$R.err(_) => false))

implement job_took {le}{ne}{ls}{ns} (event, en, scratch, sn) = let
  val s = last_slash(event, en, 0, ~1)
in
  if s < 0 then EventPathNoDirectory()
  else let
    (* the directory: event[0, s), or "/" for an event file at the root *)
    val k = (if s > 0 then s else 1): [k:pos | k <= ne] int k
    val da = $A.alloc<byte>(k)
    val () = copy_prefix(event, da, k, 0)
    val @(dfz, dbv) = $A.freeze<byte>(da)
    val answer =
      (if touch(scratch, sn) then
        (case+ $F.file_mtime(dbv, k) of
        | ~$R.ok(started) =>
          (case+ $F.file_mtime(scratch, sn) of
          | ~$R.ok(now) => JobTook(job_seconds(started, now))
          | ~$R.err(_) => NowUnread())
        | ~$R.err(_) => StartUnread())
      else ScratchNotMade()): job_took_answer
    val () = $A.drop<byte>(dfz, dbv)
    val () = $A.free<byte>($A.thaw<byte>(dfz))
  in answer end
end
