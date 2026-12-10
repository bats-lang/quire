#target native

#include "share/atspre_staload.hats"

#use array as A
#use env as E
#use file as F
#use result as R

staload "job_clock.sats"

(* job-clock STARTED SCRATCH: prints `job took N s`, N the seconds from the modification time of the file STARTED to
   now, which it reads as the modification time of the file SCRATCH, made (or emptied) by this call. The step of
   check.yml that calls it passes the runner's event file (GITHUB_EVENT_PATH, written when the job starts) and a
   file of the job's temp directory (keyword: job clock, quire#1195). Exits 1 and prints nothing on the standard
   output when there are not two arguments, one is longer than the 4095 bytes the arguments are read in or empty,
   or a file cannot be read or made. *)

val g_failed = ref<bool>(false)

fun nul_at {l:agz}{p:nat | p <= 4096} .<4096 - p>.
  (buf: !$A.borrow(byte, l, 4096), p: int p, k: int): [r:nat | p <= r; r <= 4096] int r =
  if p >= 4096 then p
  else if p >= k then p
  else if byte2int0($A.read<byte>(buf, p)) = 0 then p
  else nul_at(buf, p + 1, k)

(* src[a + i, b) copied to dst[i..], the byte after it left as the zero the array was made with *)
fun copy_path {ls:agz}{ns:pos}{b:nat | b <= ns}{a:nat | a <= b}{ld:agz}{nd:pos | b - a < nd}{i:nat | i <= b - a} .<b - a - i>.
  (src: !$A.borrow(byte, ls, ns), a: int a, b: int b, dst: !$A.arr(byte, ld, nd), i: int i): void =
  if a + i >= b then ()
  else let
    val () = $A.set<byte>(dst, i, $A.read<byte>(src, a + i))
  in copy_path(src, a, b, dst, i + 1) end

fn usage (): void = let
  val () = prerrln! ("usage: job-clock STARTED SCRATCH")
in (!g_failed := true) end

fn failed (what: string): void = let
  val () = prerrln! ("job-clock: ", what)
in (!g_failed := true) end

(* The scratch file at the path in p, made empty; its modification time is now *)
fn touch {l:agz}{n:pos | n < 1048576}
  (p: !$A.borrow(byte, l, n), n: int n): bool =
  (case+ $F.file_open(p, n, $F.WriteOnly(), $F.CreateOrTruncate(), 384) of
  | ~$R.err(_) => false
  | ~$R.ok(fd) =>
    (case+ $F.file_close(fd) of
    | ~$R.ok(_) => true
    | ~$R.err(_) => false))

fn mtime_of {l:agz}{n:pos | n < 1048576}
  (p: !$A.borrow(byte, l, n), n: int n): int =
  (case+ $F.file_mtime(p, n) of
  | ~$R.ok(t) => t
  | ~$R.err(_) => let val () = failed("cannot read the modification time of a file") in 0 end)

(* STARTED is bv[a, b) and SCRATCH is bv[c, d) *)
fn say {l:agz}{b:nat | b <= 4096}{a:nat | a < b}{d:nat | d <= 4096}{c:nat | c < d}
  (bv: !$A.borrow(byte, l, 4096), a: int a, b: int b, c: int c, d: int d): void = let
  val sa = $A.alloc<byte>(b - a + 1)
  val () = copy_path(bv, a, b, sa, 0)
  val @(sfz, sbv) = $A.freeze<byte>(sa)
  val ca = $A.alloc<byte>(d - c + 1)
  val () = copy_path(bv, c, d, ca, 0)
  val @(cfz, cbv) = $A.freeze<byte>(ca)
  val made = touch(cbv, d - c + 1)
  val () =
    if made then let
      val started = mtime_of(sbv, b - a + 1)
      val now = mtime_of(cbv, d - c + 1)
    in
      if !g_failed then () else println! ("job took ", job_seconds(started, now), " s")
    end
    else failed("cannot make the scratch file")
  val () = $A.drop<byte>(sfz, sbv)
  val () = $A.drop<byte>(cfz, cbv)
  val () = $A.free<byte>($A.thaw<byte>(sfz))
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
