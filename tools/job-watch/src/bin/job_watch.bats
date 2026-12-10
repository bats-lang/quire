#target native

#include "share/atspre_staload.hats"

#use array as A
#use builder as B
#use env as E
#use file as F
#use list as L
#use process as P
#use result as R

staload "job_watch.sats"

(* job-watch DIR: runs a long check in the background of a job and keeps, in the directory DIR, what is needed to
   root-cause the job's death when its runner is lost (keyword: job watch, quire#1361): the check's output
   (check.log), a sample of the machine every 30 s (record: the time, the load and pressure, free memory, the disk,
   the compiler's processes with their RSS, the kernel's messages of the last 40 s, which name an OOM kill), and
   how the check ended (status). A lost runner uploads no log of the step it was running, so the workflow uploads
   DIR as an artifact between steps; each step here is short or bounded.

     job-watch start DIR COMMAND ARG...   makes DIR, starts `job-watch supervise` in the background (stdin
                                          /dev/null, stdout and stderr check.log) and returns at once
     job-watch supervise DIR COMMAND ...  runs COMMAND (looked up as env(1) does), samples, writes status
     job-watch watch DIR SECONDS OUTPUT   waits until the check ends or SECONDS pass, prints the newest samples,
                                          and appends ended=yes or ended=no to the file OUTPUT ($GITHUB_OUTPUT)
     job-watch finish DIR                 waits until the check ends, prints check.log, the newest samples and
                                          the status, and exits with the check's status (end_status)

   Exits 2 with a usage line when the arguments are not one of these (the arguments are read in 65536 bytes). *)

#define ARGS 65536

fun nul_at {l:agz}{p:nat | p <= ARGS} .<ARGS - p>.
  (buf: !$A.borrow(byte, l, ARGS), p: int p, k: int): [r:nat | p <= r; r <= ARGS] int r =
  if p >= ARGS then p
  else if p >= k then p
  else if byte2int0($A.read<byte>(buf, p)) = 0 then p
  else nul_at(buf, p + 1, k)

(* src[a + i, b) copied to dst[off + i ..] *)
fun copy_into {ls:agz}{ns:nat}{b:nat | b <= ns}{a:nat | a <= b}{ld:agz}{nd:nat}{off:nat | off + b - a <= nd}
  {i:nat | i <= b - a} .<b - a - i>.
  (src: !$A.borrow(byte, ls, ns), a: int a, b: int b, dst: !$A.arr(byte, ld, nd), off: int off, i: int i): void =
  if a + i >= b then ()
  else let
    val () = $A.set<byte>(dst, off + i, $A.read<byte>(src, a + i))
  in copy_into(src, a, b, dst, off, i + 1) end

(* The bytes bv[a, b) then the bytes of name, and a zero: a path for the file package *)
fn path_of {l:agz}{b:nat | b <= ARGS}{a:nat | a < b}{sn:nat | sn < 64}
  (bv: !$A.borrow(byte, l, ARGS), a: int a, b: int b, name: string sn)
  : [lp:agz] $A.arr(byte, lp, b - a + sn + 1) = let
  var nb = $B.create()
  val () = $B.bput(nb, name)
  val @(narr, nlen) = $B.into_arr(nb)
  val arr = $A.alloc<byte>(b - a + nlen + 1)
  val () = copy_into(bv, a, b, arr, 0, 0)
  val @(nfz, nbv) = $A.freeze<byte>(narr)
  val () = copy_into(nbv, 0, nlen, arr, b - a, 0)
  val () = $A.drop<byte>(nfz, nbv)
  val () = $A.free<byte>($A.thaw<byte>(nfz))
in arr end

(* The path of path_of as an argument entry: its bytes without the zero *)
fn path_entry {l:agz}{b:nat | b <= ARGS}{a:nat | a < b}{sn:nat | sn < 64}
  (bv: !$A.borrow(byte, l, ARGS), a: int a, b: int b, name: string sn): $P.arg_entry = let
  var nb = $B.create()
  val () = $B.bput(nb, name)
  val @(narr, nlen) = $B.into_arr(nb)
  val arr = $A.alloc<byte>(b - a + nlen + 1)
  val () = copy_into(bv, a, b, arr, 0, 0)
  val @(nfz, nbv) = $A.freeze<byte>(narr)
  val () = copy_into(nbv, 0, nlen, arr, b - a, 0)
  val () = $A.drop<byte>(nfz, nbv)
  val () = $A.free<byte>($A.thaw<byte>(nfz))
in @(arr, b - a + nlen) end

(* bv[a, b) and the bytes of word are the same *)
fn is_word {l:agz}{b:nat | b <= ARGS}{a:nat | a <= b}{sn:nat | sn < 64}
  (bv: !$A.borrow(byte, l, ARGS), a: int a, b: int b, word: string sn): bool = let
  var wb = $B.create()
  val () = $B.bput(wb, word)
  val @(warr, wlen) = $B.into_arr(wb)
  val @(wfz, wbv) = $A.freeze<byte>(warr)
  fun same {lw:agz}{cw:nat}{i:nat | i <= b - a; b - a <= cw} .<b - a - i>.
    (bv: !$A.borrow(byte, l, ARGS), wbv: !$A.borrow(byte, lw, cw), i: int i): bool =
    if a + i >= b then true
    else if byte2int0($A.read<byte>(bv, a + i)) = byte2int0($A.read<byte>(wbv, i)) then same(bv, wbv, i + 1)
    else false
  val result = if b - a = wlen then same(bv, wbv, 0) else false
  val () = $A.drop<byte>(wfz, wbv)
  val () = $A.free<byte>($A.thaw<byte>(wfz))
in result end

(* The decimal number bv[a, b), or ~1 when it is empty, not digits, or more than six of them *)
fn number_of {l:agz}{b:nat | b <= ARGS}{a:nat | a <= b}
  (bv: !$A.borrow(byte, l, ARGS), a: int a, b: int b): int = let
  fun digits {i:nat | i <= b - a} .<b - a - i>. (bv: !$A.borrow(byte, l, ARGS), i: int i, acc: int): int =
    if a + i >= b then acc
    else let
      val c = byte2int0($A.read<byte>(bv, a + i))
    in
      if c < char2int0('0') then ~1
      else if c > char2int0('9') then ~1
      else digits(bv, i + 1, acc * 10 + (c - char2int0('0')))
    end
in
  if a >= b then ~1 else if b - a > 6 then ~1 else digits(bv, 0, 0)
end

fn arg {sn:nat | sn <= 1024} (s: string sn): $P.arg_entry = let
  var b = $B.create()
  val () = $B.bput(b, s)
  val @(arr, len) = $B.into_arr(b)
in @(arr, len) end

fn entry_of {l:agz}{b:nat | b <= ARGS}{a:nat | a <= b}
  (bv: !$A.borrow(byte, l, ARGS), a: int a, b: int b): $P.arg_entry = let
  val arr = $A.alloc<byte>(b - a + 1)
  val () = copy_into(bv, a, b, arr, 0, 0)
in @(arr, b - a) end

(* The fields of bv[p, k), each up to its zero, as argument entries *)
fun entries {l:agz}{p:nat | p <= ARGS} .<ARGS - p>.
  (bv: !$A.borrow(byte, l, ARGS), p: int p, k: int): $L.listv($P.arg_entry) =
  if p >= k then $L.list_vt_nil()
  else let
    val e = nul_at(bv, p, k)
  in
    if e >= ARGS then $L.list_vt_cons(entry_of(bv, p, e), $L.list_vt_nil())
    else if e >= k then $L.list_vt_cons(entry_of(bv, p, e), $L.list_vt_nil())
    else $L.list_vt_cons(entry_of(bv, p, e), entries(bv, e + 1, k))
  end

(* The file at path p (n bytes with its zero), opened to append, made when missing *)
fn open_append {l:agz}{n:pos | n < 1048576}
  (p: !$A.borrow(byte, l, n), n: int n): $R.result($F.fd, $F.io_error) =
  $F.file_open(p, n, $F.WriteOnly(), $F.CreateOrAppend(), 420)

fn close_fd (f: $F.fd): void =
  case+ $F.file_close(f) of
  | ~$R.ok(_) => ()
  | ~$R.err(_) => ()

(* The text of b written to f; false when the write did not take it all *)
fn write_text {n:nat | n <= $B.BUILDER_CAP} (f: !$F.fd, b: $B.builder(n)): bool = let
  val @(arr, len) = $B.into_arr(b)
  val @(fz, bv) = $A.freeze<byte>(arr)
  val @(left, right) = $A.borrow_split<byte>(fz, bv, len)
  val ok = (case+ $F.file_write_outcome(f, left, len) of
    | ~$F.FullWrite(_) => true
    | ~$F.EmptyWrite() => true
    | ~$F.PartialWrite(_, _) => false
    | ~$F.FailedWrite(_) => false): bool
  val bv = $A.borrow_join<byte>(fz, left, right)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in ok end

(* What one wait answered, with the child's handle when it ended *)
fn ended_of (o: $P.child_outcome): check_end =
  case+ o of
  | ~$P.child_exited(n) => CheckExited(n)
  | ~$P.child_signaled(n) => CheckSignaled(n)
  | ~$P.child_wait_failed(n) => CheckWaitFailed(n)
  | ~$P.child_wait_unexpected(n) => CheckWaitUnexpected(n)


(* Frees argument entries that were not given to a spawn *)
fun free_entries {n:nat} .<n>. (xs: $L.list_vt($P.arg_entry, n)): void =
  case+ xs of
  | ~$L.list_vt_nil() => ()
  | ~$L.list_vt_cons(x, rest) => let
      val @(arr, _) = x
      val () = $A.free<byte>(arr)
    in free_entries(rest) end

fn wait_seconds {s:nat} (s: int s): void =
  case+ $P.clock_wait(s, 0) of
  | ~$P.clock_waited() => ()
  | ~$P.clock_wait_failed(_) => ()

(* Runs program with argv (argv[0] first), stdin /dev/null, stdout and stderr the two descriptors given (or this
   process's own when none), and waits for it; what the wait answered, or CheckNotStarted with the spawn's errno *)
fn run_with {sn:nat | sn < $B.BUILDER_CAP}{so,se:bool}
  (program: string sn, argv: $L.listv($P.arg_entry), out: $P.stream_config(so), err: $P.stream_config(se)): check_end = let
  val (nul | pa) = $P.path_of_string_proved(program)
  val @(fp, bp) = $A.barr_freeze(pa)
  val r = $P.spawn_inherit_env_unreaped(nul | bp, argv, $P.dev_null(), out, err)
  val () = $A.cborrow_drop(fp, bp)
  val () = $A.barr_free($A.barr_thaw(fp))
in
  case+ r of
  | ~$R.ok(sp) => let
      val+ ~$P.spawned_mk(c, i, o, e) = sp
      val () = $P.pipe_end_close(i)
      val () = $P.pipe_end_close(o)
      val () = $P.pipe_end_close(e)
    in ended_of($P.unreaped_wait(c)) end
  | ~$R.err(n) => CheckNotStarted(n)
end

(* Runs program with argv, its stdout and stderr appended to the file at p; nothing when the file cannot be opened *)
fn run_into {sn:nat | sn < $B.BUILDER_CAP}{l:agz}{n:pos | n < 1048576}
  (p: !$A.borrow(byte, l, n), n: int n, program: string sn, argv: $L.listv($P.arg_entry)): void =
  case+ open_append(p, n) of
  | ~$R.err(_) => free_entries(argv)
  | ~$R.ok(f1) =>
    (case+ open_append(p, n) of
    | ~$R.err(_) => let val () = close_fd(f1) in free_entries(argv) end
    | ~$R.ok(f2) => let
      in check_end_free(run_with(program, argv, $P.inherit_fd(f1), $P.inherit_fd(f2))) end)

fn l1 (a: $P.arg_entry): $L.listv($P.arg_entry) = $L.list_vt_cons(a, $L.list_vt_nil())
fn l2 (a: $P.arg_entry, b: $P.arg_entry): $L.listv($P.arg_entry) = $L.list_vt_cons(a, l1(b))
fn l3 (a: $P.arg_entry, b: $P.arg_entry, c: $P.arg_entry): $L.listv($P.arg_entry) = $L.list_vt_cons(a, l2(b, c))
fn l4 (a: $P.arg_entry, b: $P.arg_entry, c: $P.arg_entry, d: $P.arg_entry): $L.listv($P.arg_entry) =
  $L.list_vt_cons(a, l3(b, c, d))

(* xs and then x *)
fun snoc {n:nat} .<n>. (xs: $L.list_vt($P.arg_entry, n), x: $P.arg_entry): $L.list_vt($P.arg_entry, n + 1) =
  case+ xs of
  | ~$L.list_vt_nil() => $L.list_vt_cons(x, $L.list_vt_nil())
  | ~$L.list_vt_cons(y, rest) => $L.list_vt_cons(y, snoc(rest, x))

(* One line of text appended to the file at p *)
fn append_line {l:agz}{n:pos | n < 1048576}{sn:nat | sn < 64}
  (p: !$A.borrow(byte, l, n), n: int n, text: string sn, number: int): void =
  case+ open_append(p, n) of
  | ~$R.err(_) => ()
  | ~$R.ok(f) => let
      var b = $B.create()
      val () = $B.bput(b, text)
      val () = $B.put_int(b, number)
      val () = $B.put_newline(b)
      val _ = write_text(f, b)
    in close_fd(f) end

(* Text appended to the file at p *)
fn append_text {l:agz}{n:pos | n < 1048576}{sn:nat | sn < 64}
  (p: !$A.borrow(byte, l, n), n: int n, text: string sn): void =
  case+ open_append(p, n) of
  | ~$R.err(_) => ()
  | ~$R.ok(f) => let
      var b = $B.create()
      val () = $B.bput(b, text)
      val _ = write_text(f, b)
    in close_fd(f) end

(* A sample of the machine appended to DIR/record (keyword: job watch): what a lost runner's death needs *)
fn sample {l:agz}{e:nat | e <= ARGS}{d:nat | d < e}
  (bv: !$A.borrow(byte, l, ARGS), d: int d, e: int e, number: int): void = let
  val arr = path_of(bv, d, e, "/record")
  val @(fz, rp) = $A.freeze<byte>(arr)
  val n = e - d + 8
  val () = append_line(rp, n, "== sample ", number)
  val () = run_into(rp, n, "date", l3(arg("date"), arg("-u"), arg("+%Y-%m-%dT%H:%M:%SZ")))
  val () = run_into(rp, n, "cat", $L.list_vt_cons(arg("cat"), l4(arg("/proc/loadavg"), arg("/proc/pressure/cpu"),
    arg("/proc/pressure/memory"), arg("/proc/pressure/io"))))
  val () = run_into(rp, n, "free", l2(arg("free"), arg("-m")))
  val () = run_into(rp, n, "df", l3(arg("df"), arg("-m"), arg("/")))
  val () = run_into(rp, n, "ps", snoc($L.list_vt_cons(arg("ps"), l4(arg("-o"), arg("pid,ppid,etimes,rss,vsz,pcpu,stat,args"),
    arg("--sort=-rss"), arg("-C"))), arg("patsopt,bats,python3,cc,cc1,clang,ld,lld,tar")))
  val () = run_into(rp, n, "sudo", snoc(snoc($L.list_vt_cons(arg("sudo"), l4(arg("-n"), arg("journalctl"), arg("-k"),
    arg("-q"))), arg("--no-pager")), arg("--since=-40s")))
  val () = $A.drop<byte>(fz, rp)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in () end

(* DIR/status written whole (a reader sees none or all of it): the step status, then how the check ended *)
fn write_status {l:agz}{e:nat | e <= ARGS}{d:nat | d < e}
  (bv: !$A.borrow(byte, l, ARGS), d: int d, e: int e, x: check_end): void = let
  val part = path_of(bv, d, e, "/status.part")
  val @(pfz, pp) = $A.freeze<byte>(part)
  val whole = path_of(bv, d, e, "/status")
  val @(wfz, wp) = $A.freeze<byte>(whole)
  val np = e - d + 13
  val () = append_line(pp, np, "", end_status(x))
  val () = (case+ x of
    | ~CheckExited(v) => append_line(pp, np, "exited with status ", v)
    | ~CheckSignaled(v) => append_line(pp, np, "ended by the signal ", v)
    | ~CheckNotStarted(v) => append_line(pp, np, "not started, errno ", v)
    | ~CheckWaitFailed(v) => append_line(pp, np, "its wait failed, errno ", v)
    | ~CheckWaitUnexpected(v) => append_line(pp, np, "its wait answered the raw status ", v))
  val () = (case+ $F.file_rename(pp, np, wp, e - d + 8) of
    | ~$F.Renamed() => ()
    | ~$F.RenameFailed(_) => prerrln! ("job-watch: cannot write the status"))
  val () = $A.drop<byte>(pfz, pp)
  val () = $A.free<byte>($A.thaw<byte>(pfz))
  val () = $A.drop<byte>(wfz, wp)
  val () = $A.free<byte>($A.thaw<byte>(wfz))
in () end

fn has_ended {l:agz}{e:nat | e <= ARGS}{d:nat | d < e}
  (bv: !$A.borrow(byte, l, ARGS), d: int d, e: int e): bool = let
  val whole = path_of(bv, d, e, "/status")
  val @(wfz, wp) = $A.freeze<byte>(whole)
  val ended = $F.file_exists(wp, e - d + 8)
  val () = $A.drop<byte>(wfz, wp)
  val () = $A.free<byte>($A.thaw<byte>(wfz))
in ended end

(* Runs program with the arguments first and then the path DIR/name, with this process's stdout and stderr *)
fn show {l:agz}{e:nat | e <= ARGS}{d:nat | d < e}{sn:nat | sn < 64}{pn:nat | pn < 64}
  (bv: !$A.borrow(byte, l, ARGS), d: int d, e: int e, program: string pn, first: $L.listv($P.arg_entry),
   name: string sn): void = let
in check_end_free(run_with(program, snoc(first, path_entry(bv, d, e, name)), $P.inherit(), $P.inherit())) end

fn usage (): int = let
  val () = prerrln! ("usage: job-watch start DIR COMMAND ARG... | supervise DIR COMMAND ARG... | watch DIR SECONDS OUTPUT | finish DIR")
in 2 end

(* start: DIR made, the supervisor started in the background with check.log as its stdout and stderr *)
fn start {l:agz}{e:nat | e <= ARGS}{d:nat | d < e}
  (bv: !$A.borrow(byte, l, ARGS), d: int d, e: int e, k: int): int = let
  val dir = path_of(bv, d, e, "")
  val @(dfz, dp) = $A.freeze<byte>(dir)
  val made = (case+ $F.file_make_directories(dp, e - d + 1, 493) of
    | ~$F.DirectoriesCreated(_) => true
    | ~$F.DirectoryExisted() => true
    | ~$F.MakeDirectoriesFailed(_) => false): bool
  val () = $A.drop<byte>(dfz, dp)
  val () = $A.free<byte>($A.thaw<byte>(dfz))
  val log = path_of(bv, d, e, "/check.log")
  val @(lfz, lp) = $A.freeze<byte>(log)
  val n = e - d + 11
  val code = (if made then
    (case+ open_append(lp, n) of
    | ~$R.err(_) => let val () = prerrln! ("job-watch: cannot open check.log") in 1 end
    | ~$R.ok(f1) =>
      (case+ open_append(lp, n) of
      | ~$R.err(_) => let
          val () = close_fd(f1)
          val () = prerrln! ("job-watch: cannot open check.log")
        in 1 end
      | ~$R.ok(f2) => let
          val (nul | pa) = $P.path_of_string_proved("/proc/self/exe")
          val @(fp, bp) = $A.barr_freeze(pa)
          val argv = $L.list_vt_cons(arg("job-watch"), $L.list_vt_cons(arg("supervise"), entries(bv, d, k)))
          val r = $P.spawn_inherit_env_unreaped(nul | bp, argv, $P.dev_null(), $P.inherit_fd(f1), $P.inherit_fd(f2))
          val () = $A.cborrow_drop(fp, bp)
          val () = $A.barr_free($A.barr_thaw(fp))
        in
          case+ r of
          | ~$R.ok(sp) => let
              (* not waited for: the supervisor outlives this step, and the job's end reaps it *)
              val+ ~$P.spawned_mk(c, i, o, x) = sp
              val+ ~$P.unreaped_child_mk(_) = c
              val () = $P.pipe_end_close(i)
              val () = $P.pipe_end_close(o)
              val () = $P.pipe_end_close(x)
              val () = println! ("job-watch: the check runs detached from this step; its output, samples and status are in the directory given")
            in 0 end
          | ~$R.err(_) => let val () = prerrln! ("job-watch: cannot start the supervisor") in 1 end
        end))
    else let val () = prerrln! ("job-watch: cannot make the directory") in 1 end): int
  val () = $A.drop<byte>(lfz, lp)
  val () = $A.free<byte>($A.thaw<byte>(lfz))
in code end

(* At most budget polls (ROUNDS_MOST: 61 days of 5 s); past it the child is waited for without samples *)
#define ROUNDS_MOST 1048576

fun supervise_loop {l:agz}{e:nat | e <= ARGS}{d:nat | d < e}{r:nat} .<r>.
  (bv: !$A.borrow(byte, l, ARGS), d: int d, e: int e, c: $P.unreaped_child, budget: int r, round: int): check_end =
  if budget <= 0 then ended_of($P.unreaped_wait(c))
  else case+ $P.unreaped_try_wait(c) of
  | ~$P.unreaped_ended(o) => ended_of(o)
  | ~$P.unreaped_running(c) => let
      (* a sample every 30 s, the end seen within 5 s *)
      val () = if round mod 6 = 0 then sample(bv, d, e, round / 6)
      val () = wait_seconds(5)
    in supervise_loop(bv, d, e, c, budget - 1, round + 1) end

(* supervise: the command run (by env, so a name is looked up on PATH) with this process's streams *)
fn supervise {l:agz}{e:nat | e < ARGS}{d:nat | d < e}
  (bv: !$A.borrow(byte, l, ARGS), d: int d, e: int e, k: int): int = let
  val (nul | pa) = $P.path_of_string_proved("env")
  val @(fp, bp) = $A.barr_freeze(pa)
  val argv = $L.list_vt_cons(arg("env"), entries(bv, e + 1, k))
  val r = $P.spawn_inherit_env_unreaped(nul | bp, argv, $P.dev_null(), $P.inherit(), $P.inherit())
  val () = $A.cborrow_drop(fp, bp)
  val () = $A.barr_free($A.barr_thaw(fp))
  val ended = (case+ r of
    | ~$R.ok(sp) => let
        val+ ~$P.spawned_mk(c, i, o, x) = sp
        val () = $P.pipe_end_close(i)
        val () = $P.pipe_end_close(o)
        val () = $P.pipe_end_close(x)
      in supervise_loop(bv, d, e, c, ROUNDS_MOST, 0) end
    | ~$R.err(n) => CheckNotStarted(n)): check_end
  val () = sample(bv, d, e, ~1)
  val () = write_status(bv, d, e, ended)
in 0 end

(* Whether the check ended within rounds polls of 5 s (and at most budget of them) *)
fun wait_end {l:agz}{e:nat | e <= ARGS}{d:nat | d < e}{r:nat} .<r>.
  (bv: !$A.borrow(byte, l, ARGS), d: int d, e: int e, budget: int r, rounds: int): bool =
  if has_ended(bv, d, e) then true
  else if rounds <= 0 then false
  else if budget <= 0 then false
  else let val () = wait_seconds(5) in wait_end(bv, d, e, budget - 1, rounds - 1) end

fn newest {l:agz}{e:nat | e <= ARGS}{d:nat | d < e} (bv: !$A.borrow(byte, l, ARGS), d: int d, e: int e): void =
  show(bv, d, e, "tail", l3(arg("tail"), arg("-n"), arg("80")), "/record")

(* watch: waits for the end or SECONDS, says which, and appends ended=yes or ended=no to OUTPUT *)
fn watch {l:agz}{e:nat | e < ARGS}{d:nat | d < e}
  (bv: !$A.borrow(byte, l, ARGS), d: int d, e: int e, k: int): int = let
  val s0 = e + 1
  val s1 = nul_at(bv, s0, k)
in
  if s1 >= k then usage()
  else if s1 >= ARGS then usage()
  else let
    val seconds = number_of(bv, s0, s1)
    val o0 = s1 + 1
    val o1 = nul_at(bv, o0, k)
  in
    if seconds < 0 then usage()
    else if o0 >= o1 then usage()
    else if o1 + 1 < k then usage()
    else let
      val ended = wait_end(bv, d, e, ROUNDS_MOST, watch_rounds(seconds, 5))
      val () = if ended then println! ("job-watch: the check has ended") else println! ("job-watch: the check still runs after ", seconds, " s")
      val () = newest(bv, d, e)
      val out = path_of(bv, o0, o1, "")
      val @(outfz, outp) = $A.freeze<byte>(out)
      val () = if ended then append_text(outp, o1 - o0 + 1, "ended=yes\n") else append_text(outp, o1 - o0 + 1, "ended=no\n")
      val () = $A.drop<byte>(outfz, outp)
      val () = $A.free<byte>($A.thaw<byte>(outfz))
    in 0 end
  end
end

(* The step status a line of DIR/status begins with: its digits up to the newline, or 1 when they are not that *)
fun digits_of {lb:agz}{i:nat | i <= 64} .<64 - i>. (buf: !$A.borrow(byte, lb, 64), i: int i, k: int, acc: int): int =
  if i >= 64 then 1
  else if i >= k then 1
  else let
    val c = byte2int0($A.read<byte>(buf, i))
  in
    if c = char2int0('\n') then (if i = 0 then 1 else acc)
    else if c < char2int0('0') then 1
    else if c > char2int0('9') then 1
    else if acc > 1000 then 1
    else digits_of(buf, i + 1, k, acc * 10 + (c - char2int0('0')))
  end

fn first_number (f: !$F.fd): int = let
  val buf = $A.alloc<byte>(64)
  val got = $F.file_read(f, buf, 64)
  val @(fz, bv) = $A.freeze<byte>(buf)
  val v = (case+ got of
    | ~$R.ok(k) => digits_of(bv, 0, k, 0)
    | ~$R.err(_) => 1): int
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in v end

(* The number on the first line of DIR/status (write_status), or 1 when it cannot be read *)
fn status_code {l:agz}{e:nat | e <= ARGS}{d:nat | d < e}
  (bv: !$A.borrow(byte, l, ARGS), d: int d, e: int e): int = let
  val whole = path_of(bv, d, e, "/status")
  val @(wfz, wp) = $A.freeze<byte>(whole)
  val code = (case+ $F.file_open(wp, e - d + 8, $F.ReadOnly(), $F.OpenExisting(), 0) of
    | ~$R.err(_) => 1
    | ~$R.ok(f) => let
        val v = first_number(f)
        val () = close_fd(f)
      in v end): int
  val () = $A.drop<byte>(wfz, wp)
  val () = $A.free<byte>($A.thaw<byte>(wfz))
in if code > 255 then 1 else code end

(* finish: waits for the end, shows the check's output, the newest samples and the status, and exits as the check *)
fn finish {l:agz}{e:nat | e <= ARGS}{d:nat | d < e}
  (bv: !$A.borrow(byte, l, ARGS), d: int d, e: int e): int = let
  val _ = wait_end(bv, d, e, ROUNDS_MOST, ROUNDS_MOST)
  val () = show(bv, d, e, "cat", l1(arg("cat")), "/check.log")
  val () = newest(bv, d, e)
  val () = show(bv, d, e, "cat", l1(arg("cat")), "/status")
in status_code(bv, d, e) end

fn dispatch {l:agz} (bv: !$A.borrow(byte, l, ARGS), k: int): int = let
  val e0 = nul_at(bv, 0, k)
in
  if e0 >= ARGS - 1 then usage()
  else if e0 + 1 >= k then usage()
  else let
    val s = e0 + 1
    val e1 = nul_at(bv, s, k)
  in
    if e1 >= ARGS - 1 then usage()
    else if e1 + 1 >= k then usage()
    else let
      val d = e1 + 1
      val e = nul_at(bv, d, k)
    in
      if d >= e then usage()
      else if e + 1 >= k then (if is_word(bv, s, e1, "finish") then finish(bv, d, e) else usage())
      else if is_word(bv, s, e1, "finish") then usage()
      else if e >= ARGS then usage()
      else if is_word(bv, s, e1, "start") then start(bv, d, e, k)
      else if is_word(bv, s, e1, "supervise") then supervise(bv, d, e, k)
      else if is_word(bv, s, e1, "watch") then watch(bv, d, e, k)
      else usage()
    end
  end
end

implement main0 () = let
  val buf = $A.alloc<byte>(ARGS)
  val got = $E.args_read(buf, ARGS)
  val @(fz, bv) = $A.freeze<byte>(buf)
  val code = (case+ got of
    | ~$R.some(k) => if k >= ARGS then usage() else dispatch(bv, k)
    | ~$R.none() => usage()): int
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  if code = 0 then () else exit(code)
end
