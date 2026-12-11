#target native

#include "share/atspre_staload.hats"

#use array as A
#use env as E
#use result as R

staload "job_clock.sats"

(* job-clock EVENT SCRATCH: prints `job took N s`, N the seconds from the modification time of the directory of the
   file EVENT to now, which it reads as the modification time of the file SCRATCH, made (or emptied) by this call.
   The step of check.yml that calls it passes the runner's event file (GITHUB_EVENT_PATH: the runner writes it
   again as each step starts, and its directory keeps the time of the job's first step, keyword: job clock start,
   quire#1437) and a file of the job's temp directory (keyword: job clock, quire#1195). Exits 1 and prints nothing
   on the standard output when there are not two arguments, one is longer than the 4095 bytes the arguments are
   read in or empty, EVENT names no directory, or a file cannot be read or made. *)

val g_failed = ref<bool>(false)

fun nul_at {l:agz}{p:nat | p <= 4096} .<4096 - p>.
  (buf: !$A.borrow(byte, l, 4096), p: int p, k: int): [r:nat | p <= r; r <= 4096] int r =
  if p >= 4096 then p
  else if p >= k then p
  else if byte2int0($A.read<byte>(buf, p)) = 0 then p
  else nul_at(buf, p + 1, k)

(* src[a + i, b) copied to dst[i..] *)
fun copy_path {ls:agz}{ns:pos}{b:nat | b <= ns}{a:nat | a <= b}{ld:agz}{nd:pos | b - a <= nd}{i:nat | i <= b - a} .<b - a - i>.
  (src: !$A.borrow(byte, ls, ns), a: int a, b: int b, dst: !$A.arr(byte, ld, nd), i: int i): void =
  if a + i >= b then ()
  else let
    val () = $A.set<byte>(dst, i, $A.read<byte>(src, a + i))
  in copy_path(src, a, b, dst, i + 1) end

fn usage (): void = let
  val () = prerrln! ("usage: job-clock EVENT SCRATCH")
in (!g_failed := true) end

fn failed (what: string): void = let
  val () = prerrln! ("job-clock: ", what)
in (!g_failed := true) end

(* EVENT is bv[a, b) and SCRATCH is bv[c, d) *)
fn say {l:agz}{b:nat | b <= 4096}{a:nat | a < b}{d:nat | d <= 4096}{c:nat | c < d}
  (bv: !$A.borrow(byte, l, 4096), a: int a, b: int b, c: int c, d: int d): void = let
  val ea = $A.alloc<byte>(b - a)
  val () = copy_path(bv, a, b, ea, 0)
  val @(efz, ebv) = $A.freeze<byte>(ea)
  val ca = $A.alloc<byte>(d - c)
  val () = copy_path(bv, c, d, ca, 0)
  val @(cfz, cbv) = $A.freeze<byte>(ca)
  val () = (case+ job_took(ebv, b - a, cbv, d - c) of
    | ~JobTook(seconds) => println! ("job took ", seconds, " s")
    | ~EventPathNoDirectory() => failed("the event file's path names no directory")
    | ~ScratchNotMade() => failed("cannot make the scratch file")
    | ~StartUnread() => failed("cannot read the modification time of the event file's directory")
    | ~NowUnread() => failed("cannot read the modification time of the scratch file"))
  val () = $A.drop<byte>(efz, ebv)
  val () = $A.drop<byte>(cfz, cbv)
  val () = $A.free<byte>($A.thaw<byte>(efz))
  val () = $A.free<byte>($A.thaw<byte>(cfz))
in () end

implement main0 () = let
  val buf = $A.alloc<byte>(4096)
  val got = $E.args_read(buf, 4096)
  val @(fz, bv) = $A.freeze<byte>(buf)
  val () = (case+ got of
    | ~$R.some(k) => let
        val first = nul_at(bv, 0, k)
      in
        if first >= 4094 then usage()
        else let
          val a = first + 1
          val z = nul_at(bv, a, k)
        in
          if a >= z then usage()
          else if z >= 4095 then usage()
          else if z >= k then usage()
          else let
            val c = z + 1
            val e = nul_at(bv, c, k)
          in
            if c >= e then usage()
            else if e >= k then usage()
            else if e + 1 < k then usage()
            else say(bv, a, z, c, e)
          end
        end
      end
    | ~$R.none() => usage())
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  if !g_failed then exit(1) else ()
end
