#target native

#include "share/atspre_staload.hats"

#use array as A
#use env as E
#use result as R

staload "run_id.sats"

(* run-id URL: prints `id=<N>` for the URL of a workflow run that ends in the run's number, N, so that
   `run-id "$RUN_URL" >> "$GITHUB_OUTPUT"` is the step's output (keyword: run id, quire#1200). Exits 1 and
   prints nothing on the standard output when there is not one argument (`argument_of` decides), or its last
   path segment is not digits. *)

(* bv[i, z) written to the standard output *)
fun put_range {l:agz}{z:nat | z <= 4096}{i:nat | i <= z} .<z - i>.
  (bv: !$A.borrow(byte, l, 4096), i: int i, z: int z): void =
  if i >= z then ()
  else let
    val () = print_char(int2char0(byte2int0($A.read<byte>(bv, i))))
  in put_range(bv, i + 1, z) end

val g_failed = ref<bool>(false)

fn usage (): void = let
  val () = prerrln! ("usage: run-id <url of a workflow run, ending in its number>")
in (!g_failed := true) end

fn say {l:agz}{a:nat}{z:nat | a <= z; z <= 4096}
  (bv: !$A.borrow(byte, l, 4096), a: int a, z: int z): void = let
  val @(s, e) = run_id_span(bv, a, z)
in
  if s < 0 then let
    val () = prerrln! ("run-id: the URL does not end in a run number")
  in (!g_failed := true) end
  else let
    val () = print! ("id=")
    val () = put_range(bv, s, e)
  in println! () end
end

implement main0 () = let
  val buf = $A.alloc<byte>(4096)
  val got = $E.args_read(buf, 4096)
  val @(fz, bv) = $A.freeze<byte>(buf)
  val () = (case+ got of
    | ~$R.some(k) => (case+ argument_of(bv, 4096, k) of
      | ~ArgumentOne(a, z) => say(bv, a, z)
      | ~ArgumentNone() => usage()
      | ~ArgumentEmpty() => usage()
      | ~ArgumentMany() => usage()
      | ~ArgumentTooLong() => usage())
    | ~$R.none() => usage())
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  if !g_failed then exit(1) else ()
end
