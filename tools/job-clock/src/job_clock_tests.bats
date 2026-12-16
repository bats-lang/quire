(* job_clock_tests: the tests of the seconds job-clock prints (keyword: job clock, quire#1195) *)

#include "share/atspre_staload.hats"

#use array as A
#use builder as B
#use file as F
#use result as R

staload "job_clock.sats"

(* The bytes of a text of under 4096 bytes, in an array of its own length *)
fun copy_text {ls:agz}{ns:pos}{ld:agz}{k:pos | k <= ns}{i:nat | i <= k} .<k - i>.
  (src: !$A.borrow(byte, ls, ns), dst: !$A.arr(byte, ld, k), k: int k, i: int i): void =
  if i >= k then ()
  else let
    val () = $A.set<byte>(dst, i, $A.read<byte>(src, i))
  in copy_text(src, dst, k, i + 1) end

fn bytes_of {s:pos | s < 4096} (text: string s): @([l:agz] $A.arr(byte, l, s), int s) = let
  var b = $B.create()
  val () = $B.bput(b, text)
  val @(arr, len) = $B.to_arr(b)
  val @(fz, bv) = $A.freeze<byte>(arr)
  val out = $A.alloc<byte>(len)
  val () = copy_text(bv, out, len, 0)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in @(out, len) end

(* The tree at path gone, whatever it held *)
fn remove_tree {s:pos | s < 4096} (path: string s): bool = let
  val @(arr, n) = bytes_of(path)
  val @(fz, bv) = $A.freeze<byte>(arr)
  val gone = (case+ $F.file_remove_tree(bv, n) of
    | ~$F.TreeRemoved(_) => true
    | ~$F.TreeAbsent() => true
    | ~$F.TreeRefused(_) => false
    | ~$F.TreeFailed(_) => false
    | ~$F.TreeLeftMounts(_, _) => false
    | ~$F.TreeLeftSome(_, _, _, _) => false): bool
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in gone end

fn make_directory {s:pos | s < 4096} (path: string s): bool = let
  val @(arr, n) = bytes_of(path)
  val @(fz, bv) = $A.freeze<byte>(arr)
  val made = (case+ $F.file_make_directories(bv, n, 448) of
    | ~$F.DirectoriesCreated(_) => true
    | ~$F.DirectoryExisted() => false
    | ~$F.MakeDirectoriesFailed(_) => false): bool
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in made end

(* The file at path written again in place, as the runner writes its event file (open with O_TRUNC, no rename) *)
fn write_in_place {s:pos | s < 4096} (path: string s): bool = let
  val @(arr, n) = bytes_of(path)
  val @(fz, bv) = $A.freeze<byte>(arr)
  val written = (case+ $F.file_open(bv, n, $F.WriteOnly(), $F.CreateOrTruncate(), 384) of
    | ~$R.err(_) => false
    | ~$R.ok(fd) => let
        val w = (case+ $F.file_write(fd, bv, n) of
          | ~$R.ok(_) => true
          | ~$R.err(_) => false): bool
      in
        (case+ $F.file_close(fd) of
        | ~$R.ok(_) => w
        | ~$R.err(_) => false)
      end): bool
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in written end

(* The modification time of path, or ~1 *)
fn mtime {s:pos | s < 4096} (path: string s): int = let
  val @(arr, n) = bytes_of(path)
  val @(fz, bv) = $A.freeze<byte>(arr)
  val t = (case+ $F.file_mtime(bv, n) of
    | ~$R.ok(t) => t
    | ~$R.err(_) => ~1): int
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in t end

(* The event file written in place until its time is past its directory's, as by a later step of the job: waits
   for that event (the next second of the file system's clock), at most `fuel` writes *)
fun rewrite_until_later {f:nat} .<f>. (fuel: int f): bool =
  if fuel <= 0 then false
  else if ~(write_in_place("build/job-clock-test/_github_workflow/event.json")) then false
  else if mtime("build/job-clock-test/_github_workflow/event.json") > mtime("build/job-clock-test/_github_workflow")
  then true
  else rewrite_until_later(fuel - 1)

(* What job_took answers for the event file and the scratch file of the test's tree, as a number: the seconds, or ~1 *)
fn took (): int = let
  val @(event, en) = bytes_of("build/job-clock-test/_github_workflow/event.json")
  val @(efz, ebv) = $A.freeze<byte>(event)
  val @(scratch, sn) = bytes_of("build/job-clock-test/job-clock-now")
  val @(sfz, sbv) = $A.freeze<byte>(scratch)
  val n = (case+ job_took(ebv, en, sbv, sn) of
    | ~JobTook(seconds) => seconds
    | ~EventPathNoDirectory() => ~1
    | ~ScratchNotMade() => ~1
    | ~StartUnread() => ~1
    | ~NowUnread() => ~1): int
  val () = $A.drop<byte>(efz, ebv)
  val () = $A.drop<byte>(sfz, sbv)
  val () = $A.free<byte>($A.thaw<byte>(efz))
  val () = $A.free<byte>($A.thaw<byte>(sfz))
in n end

$UNITTEST.run begin

fn test_seconds_between_two_times (): bool = job_seconds(1000, 1042) = 42

fn test_same_second_is_zero (): bool = job_seconds(1000, 1000) = 0

fn test_clock_gone_back_is_zero (): bool = job_seconds(1000, 990) = 0

fn test_times_far_from_zero (): bool = job_seconds(1790000000, 1790001800) = 1800

(* quire#1437: the runner writes the event file as the job's first step starts, in a directory of its own, and
   again in place as each later step starts; the clock's step is one of them, so the file's own time is now and a
   clock that reads it printed `job took 0 s`. The tree here is made the same way, and job_took counts from the
   directory's time: at least the second the later write waited for *)
fn test_event_written_again_by_a_later_step (): bool = let
  val fresh = remove_tree("build/job-clock-test")
  val made = fresh && make_directory("build/job-clock-test/_github_workflow")
  val first = made && write_in_place("build/job-clock-test/_github_workflow/event.json")
  val later = first && rewrite_until_later(100000000)
  val n = (if later then took() else ~1): int
  val () = (if n < 1 then println! ("job took ", n, " s, from a directory made before the event file was written again"))
  val gone = remove_tree("build/job-clock-test")
in gone && later && n >= 1 end

(* A path with no slash names no directory to read the start from *)
fn test_event_path_without_a_directory (): bool = let
  val @(event, en) = bytes_of("event.json")
  val @(efz, ebv) = $A.freeze<byte>(event)
  val @(scratch, sn) = bytes_of("build/job-clock-test-scratch")
  val @(sfz, sbv) = $A.freeze<byte>(scratch)
  val ok = (case+ job_took(ebv, en, sbv, sn) of
    | ~EventPathNoDirectory() => true
    | ~JobTook(_) => false
    | ~ScratchNotMade() => false
    | ~StartUnread() => false
    | ~NowUnread() => false): bool
  val () = $A.drop<byte>(efz, ebv)
  val () = $A.drop<byte>(sfz, sbv)
  val () = $A.free<byte>($A.thaw<byte>(efz))
  val () = $A.free<byte>($A.thaw<byte>(sfz))
in ok end

end
