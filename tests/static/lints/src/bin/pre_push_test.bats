#target native

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use builder as B
#use env as E
#use file as F
#use list as L
#use process as P
#use result as R
#use sha256 as H

staload "lint_text.sats"
staload "procs.sats"

(* The tests of the pre-push hook (quire#973, quire#1213; keyword: pre-push; the program is pre_push.bats). Each of the four
   checks has cases that fail when its class occurs, made by injecting the failure into a copy of the repository's own tree:

    1. a fixture in no group, one in two, and a group that lists a fixture that is gone
    2. a lock whose sha256 differs from the package repository's at the pin, a version the pinned repository does not have, a
       clone whose checked-out files are newer than the pin (the clone's files are not what is read), a clone without the pin,
       no clone; and the locks of this very tree, which pass at the real pin
    3. a compiler of another commit, a binary changed after its record, a binary with no record, no bats on PATH
    4. BATS_PATSOPT_MEM_MB unset or of another value, and that no workflow of quire overrides CI's value

   and the hook run by `git push` from a repository with core.hooksPath .githooks (the hook is a line that runs the program
   under test): the push goes through when all four hold, from a linked worktree too, a deletion runs no check, the checks stop
   at the first failure, `qsweep push` gives the hook the env file, and the sweep's own check of the hook's install. No bats
   build and no patsopt here: the compiler is a stand-in with the record of the real pin.

   usage: pre_push_test <the pre_push program> <the root of the checkout> (the commit that is tested is the root's HEAD)
   The last line is `<n> cases, <m> refused`, and the exit status is 1 when m > 0 or the arguments are wrong (as anchors'). *)

val g_cases = ref<int>(0)
val g_refused = ref<int>(0)

fn expect (label: string, ok: bool): void = let
  val () = !g_cases := !g_cases + 1
in
  if ok then println! ("ok   ", label)
  else let
    val () = !g_refused := !g_refused + 1
  in println! ("FAIL ", label) end
end

(* ============================================================
   Paths and commands
   ============================================================ *)

(* a/s *)
fn sub {l:agz}{m:pos | m <= 524288}{n:nat | n <= m}{sn:nat}
  (a: !$A.arr(byte, l, m), n: int n, s: string sn): txt = let
  var b : $B.builder_v = $B.create()
  val () = put_a(b, a, n)
  val () = put_c(b, 47)
  val () = put_s(b, s)
in txt_of(b) end

(* A setup command that must succeed: when it does not, the step and what the command said are written to the standard error
   before the case's FAIL line, so a full disk reads as "No space left on device" and not as a bare FAIL (quire#1285) *)
fn sp_cause {sn:nat | sn < 524288}{wn:nat} (step: string wn, cmd: string sn, b: $B.builder_v): bool =
  case+ sp_err(cmd, b) of
  | ~ran_not_started(e) => let
      val () = prerr! ("setup step ", step, ": ", cmd, " did not start (error ", e, ")\n")
    in false end
  | ~ran_end(status, ea, en) => let
      val ok = (status = 0)
      val () = (if ok then () else let
          val () = prerr! ("setup step ", step, ": ", cmd, " exited with status ", status, ": ")
        in prerr_txt(ea, en) end)
      val () = $A.free<byte>(ea)
    in ok end

(* The setup step `step` of the file or directory work, which failed when ok is false *)
fn setup_done {wn:nat} (step: string wn, ok: bool): bool =
  if ok then true else let val () = prerr! ("setup step ", step, " failed\n") in false end

(* git -C dir <rest>, with an identity for a commit, its output dropped *)
fn g {l:agz}{m:pos | m <= 524288}{n:nat | n <= m}{sn:nat}
  (dir: !$A.arr(byte, l, m), n: int n, rest: string sn): bool = let
  var b : $B.builder_v = $B.create()
  val () = put_s(b, "git -c user.name=t -c user.email=t@example.com -C ")
  val () = put_a(b, dir, n)
  val () = put_c(b, 32)
  val () = put_s(b, rest)
in sp_cause(rest, "git", b) end

(* git -C dir <rest> <path>, with an identity for a commit, its output dropped *)
fn g_with {l:agz}{m:pos | m <= 524288}{n:nat | n <= m}{sn:nat}{lp:agz}{mp:pos | mp <= 524288}{pn:nat | pn <= mp}
  (dir: !$A.arr(byte, l, m), n: int n, rest: string sn, p: !$A.arr(byte, lp, mp), pn: int pn): bool = let
  var b : $B.builder_v = $B.create()
  val () = put_s(b, "git -c user.name=t -c user.email=t@example.com -C ")
  val () = put_a(b, dir, n)
  val () = put_c(b, 32)
  val () = put_s(b, rest)
  val () = put_c(b, 32)
  val () = put_a(b, p, pn)
in sp_cause(rest, "git", b) end

(* <cmd> <word> <path> <word>, its output dropped: for mkdir, tar, rm and the like *)
fn run3 {l:agz}{m:pos | m <= 524288}{n:nat | n <= m}{sn:nat | sn < 524288}{s1:nat}{s2:nat}
  (cmd: string sn, before: string s1, p: !$A.arr(byte, l, m), n: int n, after: string s2): bool = let
  var b : $B.builder_v = $B.create()
  val () = put_s(b, cmd)
  val () = put_c(b, 32)
  val () = put_s(b, before)
  val () = put_a(b, p, n)
  val () = put_s(b, after)
in sp_ok(cmd, b) end

fn mkdir_of {l:agz}{m:pos | m <= 524288}{n:nat | n <= m} (p: !$A.arr(byte, l, m), n: int n): bool = let
  var b : $B.builder_v = $B.create()
  val () = put_s(b, "mkdir -p ")
  val () = put_a(b, p, n)
in sp_cause("mkdir", "mkdir", b) end

fn write_text {l:agz}{m:pos | m <= 524288}{n:nat | n <= m}{sn:nat}
  (p: !$A.arr(byte, l, m), n: int n, s: string sn, mode: int): bool = let
  val @(ta, tn) = txt_of_s(s)
  val ok = (if n > 0 then write_file(p, n, ta, tn, mode) else false)
  val () = $A.free<byte>(ta)
in ok end

(* The first position at or after p where the text s starts in a[0, n), or n *)
fun find_loop {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}{sn:nat} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p, s: string sn): [q:nat | p <= q; q <= n] int q =
  if p >= n then n
  else if text_is_here(has_text_at(a, n, p, s)) then p
  else find_loop(a, n, p + 1, s)

(* a[0, n) with a[from, upto) replaced by the text s *)
fn splice {l:agz}{m:pos}{n:nat | n <= m}{sn:nat}{f:nat}{u:int | f <= u; u <= n}
  (a: !$A.arr(byte, l, m), n: int n, from: int f, upto: int u, s: string sn): txt = let
  var b : $B.builder_v = $B.create()
  val () = put_r(b, a, n, 0, from)
  val () = put_s(b, s)
  val () = put_r(b, a, n, upto, n)
in txt_of(b) end

(* The file at p[0, pn) with its first `needle` replaced by `s`; false when the file does not hold it *)
fn edit_file {l:agz}{m:pos | m <= 524288}{n:nat | n <= m}{sn:nat}{rn:nat}
  (p: !$A.arr(byte, l, m), pn: int n, needle: string sn, s: string rn): bool =
  case+ read_file(p, pn) of
  | ~small_ok(a, n) => let
      val at = find_loop(a, n, 0, needle)
    in
      case+ has_text_at(a, n, at, needle) of
      | text_absent() => let
          val () = $A.free<byte>(a)
        in false end
      | text_here() => let
          val @(ta, tn) = splice(a, n, at, at + s_len(needle), s)
          val ok = (if pn > 0 then write_file(p, pn, ta, tn, 420) else false)
          val () = $A.free<byte>(ta)
          val () = $A.free<byte>(a)
        in ok end
    end
  | ~small_absent() => false
  | ~small_too_large() => false
  | ~small_unreadable(_) => false
  | ~small_changed() => false

(* Whether the text of p[0, pn) holds the text s *)
fn file_has {l:agz}{m:pos | m <= 524288}{n:nat | n <= m}{sn:nat}
  (p: !$A.arr(byte, l, m), pn: int n, s: string sn): bool =
  case+ read_file(p, pn) of
  | ~small_ok(a, n) => let
      val h = has_text_from(a, n, 0, s)
      val () = $A.free<byte>(a)
    in h end
  | ~small_absent() => false
  | ~small_too_large() => false
  | ~small_unreadable(_) => false
  | ~small_changed() => false

(* The first word of the third column of the first line of the lock p[0, pn), replaced by 64 zeros *)
fn zero_first_digest {l:agz}{m:pos | m <= 524288}{n:nat | n <= m} (p: !$A.arr(byte, l, m), pn: int n): bool =
  case+ read_file(p, pn) of
  | ~small_ok(a, n) => let
      val s2 = word_start(a, n, 0, 2)
      val e2 = word_end(a, n, s2)
      val @(ta, tn) = splice(a, n, s2, e2, "0000000000000000000000000000000000000000000000000000000000000000")
      val ok = (if pn > 0 then write_file(p, pn, ta, tn, 420) else false)
      val () = $A.free<byte>(ta)
      val () = $A.free<byte>(a)
    in ok end
  | ~small_absent() => false
  | ~small_too_large() => false
  | ~small_unreadable(_) => false
  | ~small_changed() => false

(* The lock p[0, pn) with the line s added *)
fn add_line {l:agz}{m:pos | m <= 524288}{n:nat | n <= m}{sn:nat}
  (p: !$A.arr(byte, l, m), pn: int n, s: string sn): bool =
  case+ read_file(p, pn) of
  | ~small_ok(a, n) => let
      var b : $B.builder_v = $B.create()
      val () = put_a(b, a, n)
      val () = put_s(b, s)
      val @(ta, tn) = txt_of(b)
      val ok = (if pn > 0 then write_file(p, pn, ta, tn, 420) else false)
      val () = $A.free<byte>(ta)
      val () = $A.free<byte>(a)
    in ok end
  | ~small_absent() => false
  | ~small_too_large() => false
  | ~small_unreadable(_) => false
  | ~small_changed() => false

(* ============================================================
   The scratch directory, the stand-in compilers, the package repositories
   ============================================================ *)

(* The bytes of the file at d[0, dn), stripped *)
fn stripped_file {l:agz}{m:pos | m <= 524288}{n:nat | n <= m}
  (d: !$A.arr(byte, l, m), dn: int n): txt =
  case+ read_file(d, dn) of
  | ~small_ok(a, n) => let
      val t = txt_strip(a, n)
      val () = $A.free<byte>(a)
    in t end
  | ~small_absent() => txt_of_s("")
  | ~small_too_large() => txt_of_s("")
  | ~small_unreadable(_) => txt_of_s("")
  | ~small_changed() => txt_of_s("")

(* The directory `name` of the scratch directory with a `bats` (a script that exits 0, or `content`) and the record of `commit`;
   its digest is the program's own function: the cases that follow break each part of the record *)
fn make_compiler {ls:agz}{ms:pos | ms <= 524288}{sn:nat | sn <= ms}{nn:nat}{lc:agz}{mc:pos | mc <= 524288}{cn:nat | cn <= mc}{ct:nat}
  (scratch: !$A.arr(byte, ls, ms), s: int sn, name: string nn, commit: !$A.arr(byte, lc, mc), cn: int cn, content: string ct): bool = let
  val dir = sub(scratch, s, name)
  val @(da, dn) = dir
  val made = mkdir_of(da, dn)
  val bats = sub(da, dn, "bats")
  val @(ba, bn) = bats
  val wrote = write_text(ba, bn, content, 493)
  val pin = sub(da, dn, "bats.pin")
  val @(pa, pn) = pin
  val ok = (case+ digest_file(ba, bn) of
    | ~digest_none() => false
    | ~digest_of(d) => let
        var entry : $B.builder_v = $B.create()
        val () = put_a(entry, commit, cn)
        val () = put_c(entry, 32)
        val () = put_a(entry, d, 64)
        val () = put_c(entry, 10)
        val @(ra, rn) = txt_of(entry)
        val w = (if pn > 0 then write_file(pa, pn, ra, rn, 420) else false)
        val () = $A.free<byte>(ra)
        val () = $A.free<byte>(d)
      in w end): bool
  val () = $A.free<byte>(pa)
  val () = $A.free<byte>(ba)
  val () = $A.free<byte>(da)
in made && wrote && ok end

(* ============================================================
   One case: a copy of the root's HEAD as a repository with the hook, and a bare remote
   ============================================================ *)

fn hook_text {ln:agz}{mn:pos | mn <= 524288}{n:nat | n <= mn} (program: !$A.arr(byte, ln, mn), pn: int n): txt = let
  var b : $B.builder_v = $B.create()
  val () = put_s(b, "#!/bin/sh\nexec ")
  val () = put_a(b, program, pn)
  val () = put_s(b, " \"$(git rev-parse --show-toplevel)\"\n")
in txt_of(b) end

(* git -C root archive HEAD to the tar x[0, xn) *)
fn archive_of {lr:agz}{mr:pos | mr <= 524288}{rn:nat | rn <= mr}{lx:agz}{mx:pos | mx <= 524288}{xn:nat | xn <= mx}
  (root: !$A.arr(byte, lr, mr), rn: int rn, x: !$A.arr(byte, lx, mx), xn: int xn): bool = let
  var b : $B.builder_v = $B.create()
  val () = put_s(b, "git -C ")
  val () = put_a(b, root, rn)
  val () = put_s(b, " archive --format=tar -o ")
  val () = put_a(b, x, xn)
  val () = put_s(b, " HEAD")
in sp_cause("archive", "git", b) end

(* tar -x the tar x[0, xn) into the directory d[0, dn) *)
fn untar {lx:agz}{mx:pos | mx <= 524288}{xn:nat | xn <= mx}{ld:agz}{md:pos | md <= 524288}{dn:nat | dn <= md}
  (x: !$A.arr(byte, lx, mx), xn: int xn, d: !$A.arr(byte, ld, md), dn: int dn): bool = let
  var b : $B.builder_v = $B.create()
  val () = put_s(b, "tar -x -f ")
  val () = put_a(b, x, xn)
  val () = put_s(b, " -C ")
  val () = put_a(b, d, dn)
in sp_cause("untar", "tar", b) end

(* The tree of the case `name`: the HEAD of the root exported, the hook that runs the program, committed on `work`, and the bare remote *)
fn new_case {ls:agz}{ms:pos | ms <= 524288}{sn:nat | sn <= ms}{nn:nat}{lr:agz}{mr:pos | mr <= 524288}{rn:nat | rn <= mr}{lp:agz}{mp:pos | mp <= 524288}{pn:nat | pn <= mp}
  (scratch: !$A.arr(byte, ls, ms), s: int sn, name: string nn, root: !$A.arr(byte, lr, mr), rn: int rn,
   program: !$A.arr(byte, lp, mp), pn: int pn): bool = let
  val tree = sub(scratch, s, name)
  val @(ta, tn) = tree
  val @(xa, xn) = txt_cat_s(ta, tn, ".tar")
  val hookdir = sub(ta, tn, ".githooks")
  val @(ha, hn) = hookdir
  val hookfile = sub(ha, hn, "pre-push")
  val @(fa, fn2) = hookfile
  val hook = hook_text(program, pn)
  val @(ka, kn) = hook
  val remote = txt_cat_s(ta, tn, ".git")
  val @(ra, rn2) = remote
  val ok = mkdir_of(ta, tn) && archive_of(root, rn, xa, xn) && untar(xa, xn, ta, tn)
    && setup_done("write the hook", if fn2 > 0 then write_file(fa, fn2, ka, kn, 493) else false)
    && g(ta, tn, "init -q -b work") && g(ta, tn, "config core.hooksPath .githooks")
    && g(ta, tn, "add -A -f .") && g(ta, tn, "commit -q -m base --no-verify")
    && mkdir_of(ra, rn2) && g(ra, rn2, "init -q --bare .")
  val () = $A.free<byte>(ka)
  val () = $A.free<byte>(fa)
  val () = $A.free<byte>(ha)
  val () = $A.free<byte>(xa)
  val () = $A.free<byte>(ra)
  val () = $A.free<byte>(ta)
in ok end

(* Whether the bare repository r[0, rn) holds the branch *)
fn has_branch {lr:agz}{mr:pos | mr <= 524288}{rn:nat | rn <= mr}{bn:nat}
  (remote: !$A.arr(byte, lr, mr), rn: int rn, branch: string bn): bool = let
  var b : $B.builder_v = $B.create()
  val () = put_s(b, "git -C ")
  val () = put_a(b, remote, rn)
  val () = put_s(b, " rev-parse --verify -q ")
  val () = put_s(b, branch)
in sp_ok("git", b) end

(* A push of `branch` from the repository w[0, wn) to the bare repository r[0, rn), with the environment of the hook: PATH starts with
   the directory `bin` of the scratch directory, then its `tools` (links to the commands the program runs, so no bats of the machine is on PATH); BATS_REPOSITORY is the clone c[0, cn) (not set when cn is 0) and
   BATS_PATSOPT_MEM_MB is `mem` (not set when it is empty). What the push wrote to standard error, and its status. *)
fn push {ls:agz}{ms:pos | ms <= 524288}{sn:nat | sn <= ms}{lw:agz}{mw:pos | mw <= 524288}{wn:nat | wn <= mw}
  {lr:agz}{mr:pos | mr <= 524288}{rn:nat | rn <= mr}{lc:agz}{mc:pos | mc <= 524288}{cn:nat | cn <= mc}{bn:nat}{mn:nat}{ln:nat}
  (scratch: !$A.arr(byte, ls, ms), s: int sn, bin: string bn,
   work: !$A.arr(byte, lw, mw), wn: int wn, remote: !$A.arr(byte, lr, mr), rn: int rn,
   repo: !$A.arr(byte, lc, mc), cn: int cn, mem: string mn, branch: string ln): ran = let
  var b : $B.builder_v = $B.create()
  val () = put_s(b, "env -u BATS_REPOSITORY -u BATS_PATSOPT_MEM_MB PATH=")
  val () = put_a(b, scratch, s)
  val () = put_c(b, 47)
  val () = put_s(b, bin)
  val () = put_c(b, 58)
  val () = put_a(b, scratch, s)
  val () = put_s(b, "/tools")
  val () = (if cn > 0 then let
      val () = put_s(b, " BATS_REPOSITORY=")
    in put_a(b, repo, cn) end else ())
  val () = (if s_len(mem) > 0 then let
      val () = put_s(b, " BATS_PATSOPT_MEM_MB=")
    in put_s(b, mem) end else ())
  val () = put_s(b, " git -C ")
  val () = put_a(b, work, wn)
  val () = put_s(b, " push ")
  val () = put_a(b, remote, rn)
  val () = put_c(b, 32)
  val () = put_s(b, branch)
in sp_err("env", b) end

(* The push of the case, with the package repository `which` of the three (0 the machine's, 1 the newer clone, 2 the one without the pin, 3 none) *)
fn push_with {ls:agz}{ms:pos | ms <= 524288}{sn:nat | sn <= ms}{lw:agz}{mw:pos | mw <= 524288}{wn:nat | wn <= mw}
  {lr:agz}{mr:pos | mr <= 524288}{rn:nat | rn <= mr}
  {l0:agz}{m0:pos | m0 <= 524288}{n0:nat | n0 <= m0}{l1:agz}{m1:pos | m1 <= 524288}{n1:nat | n1 <= m1}{l2:agz}{m2:pos | m2 <= 524288}{n2:nat | n2 <= m2}{bn:nat}{mn:nat}
  (scratch: !$A.arr(byte, ls, ms), s: int sn, bin: string bn,
   work: !$A.arr(byte, lw, mw), wn: int wn, remote: !$A.arr(byte, lr, mr), rn: int rn,
   real: !$A.arr(byte, l0, m0), n0: int n0, newer: !$A.arr(byte, l1, m1), n1: int n1, empty: !$A.arr(byte, l2, m2), n2: int n2,
   which: int, mem: string mn): ran =
  if which = 0 then push(scratch, s, bin, work, wn, remote, rn, real, n0, mem, "work")
  else if which = 1 then push(scratch, s, bin, work, wn, remote, rn, newer, n1, mem, "work")
  else if which = 2 then push(scratch, s, bin, work, wn, remote, rn, empty, n2, mem, "work")
  else push(scratch, s, bin, work, wn, remote, rn, real, 0, mem, "work")

(* The push refused: a status other than 0, the three texts in the standard error (and `absent`, when it is not empty, not), and
   nothing arrived at the remote *)
fn refused {lr:agz}{mr:pos | mr <= 524288}{rn:nat | rn <= mr}{n1:nat}{n2:nat}{n3:nat}{n4:nat}
  (label: string, r: ran, remote: !$A.arr(byte, lr, mr), rn: int rn, needle1: string n1, needle2: string n2, needle3: string n3, absent: string n4): void =
  case+ r of
  | ~ran_not_started(_) => expect(label, false)
  | ~ran_end(status, ea, en) => let
      val gone = (if s_len(absent) > 0 then ~has_text_from(ea, en, 0, absent) else true): bool
      val ok = status <> 0 && has_text_from(ea, en, 0, needle1) && has_text_from(ea, en, 0, needle2)
        && has_text_from(ea, en, 0, needle3) && has_text_from(ea, en, 0, "fix:") && gone && ~has_branch(remote, rn, "work")
      val () = $A.free<byte>(ea)
    in expect(label, ok) end

(* The push let through, and the line the hook says *)
fn accepted {lr:agz}{mr:pos | mr <= 524288}{rn:nat | rn <= mr}{bn:nat}
  (label: string, r: ran, remote: !$A.arr(byte, lr, mr), rn: int rn, branch: string bn): void =
  case+ r of
  | ~ran_not_started(_) => expect(label, false)
  | ~ran_end(status, ea, en) => let
      val ok = status = 0 && has_text_from(ea, en, 0, "pre-push: groups, locks, compiler and memory ok for 1 commit(s)")
        && has_branch(remote, rn, branch)
      val () = (if ok then () else prerr_txt(ea, en))
      val () = $A.free<byte>(ea)
    in expect(label, ok) end

(* The commit that gives the tree its change, in the tree t[0, tn) *)
fn commit_change {lt:agz}{mt:pos | mt <= 524288}{tn:nat | tn <= mt} (tree: !$A.arr(byte, lt, mt), tn: int tn): bool =
  g(tree, tn, "add -A -f .") && g(tree, tn, "commit -q -m case --no-verify")

(* The injection of case `mode` into the tree t[0, tn): 2 a fixture in no group, 3 one in two groups, 4 a group that lists a fixture that is gone, 5 a lock
   of another sha256, 6 a lock of a version the repository lacks, 7 a lock of a version only a newer clone has *)
fn inject {lt:agz}{mt:pos | mt <= 524288}{tn:nat | tn <= mt}
  (tree: !$A.arr(byte, lt, mt), tn: int tn, mode: int): bool =
  if mode = 2 then let
    val d = sub(tree, tn, "tests/static/reject/zz-new")
    val @(da, dn) = d
    val f = sub(da, dn, "src.bats")
    val @(fa, fnn) = f
    val ok = mkdir_of(da, dn) && write_text(fa, fnn, "x\n", 420) && commit_change(tree, tn)
    val () = $A.free<byte>(fa)
    val () = $A.free<byte>(da)
  in ok end
  else if mode = 3 then let
    val f = sub(tree, tn, "tests/groups.json")
    val @(fa, fnn) = f
    val ok = edit_file(fa, fnn, "\"app-2\": [", "\"app-2\": [\"check\",") && commit_change(tree, tn)
    val () = $A.free<byte>(fa)
  in ok end
  else if mode = 4 then let
    val f = sub(tree, tn, "tests/groups.json")
    val @(fa, fnn) = f
    val ok = edit_file(fa, fnn, "\"rest\": [", "\"rest\": [\"reject/zz-gone\",") && commit_change(tree, tn)
    val () = $A.free<byte>(fa)
  in ok end
  else if mode = 5 then let
    val f = sub(tree, tn, "tests/cfi/bats.lock")
    val @(fa, fnn) = f
    val ok = zero_first_digest(fa, fnn) && commit_change(tree, tn)
    val () = $A.free<byte>(fa)
  in ok end
  else if mode = 6 then let
    val f = sub(tree, tn, "tests/cfi/bats.lock")
    val @(fa, fnn) = f
    val ok = add_line(fa, fnn, "array 2099.1.1.1 1111111111111111111111111111111111111111111111111111111111111111\n") && commit_change(tree, tn)
    val () = $A.free<byte>(fa)
  in ok end
  else if mode = 7 then let
    val f = sub(tree, tn, "bats.lock")
    val @(fa, fnn) = f
    val ok = add_line(fa, fnn, "zip 2099.1.1.1 2222222222222222222222222222222222222222222222222222222222222222\n") && commit_change(tree, tn)
    val () = $A.free<byte>(fa)
  in ok end
  else true


(* What each case of `case_run` is judged by: the check that fails and the words it says, by mode *)
fn judge {lr:agz}{mr:pos | mr <= 524288}{rn:nat | rn <= mr}
  (label: string, mode: int, r: ran, remote: !$A.arr(byte, lr, mr), rn: int rn): void =
  if mode = 0 then accepted(label, r, remote, rn, "work")
  else if mode = 2 then refused(label, r, remote, rn, "pre-push: check 1 (groups)", "is in no group", "tests/groups.json", "")
  else if mode = 3 then refused(label, r, remote, rn, "pre-push: check 1 (groups)", "is in more than one group", "tests/groups.json", "")
  else if mode = 4 then refused(label, r, remote, rn, "pre-push: check 1 (groups)", "does not exist", "tests/groups.json", "")
  else if mode = 5 then refused(label, r, remote, rn, "pre-push: check 2 (locks)", "tests/cfi/bats.lock:1", "bats lock --repository", "")
  else if mode = 6 then refused(label, r, remote, rn, "pre-push: check 2 (locks)", "array 2099.1.1.1 is not in the package repository", "bats lock --repository", "")
  else if mode = 7 then refused(label, r, remote, rn, "pre-push: check 2 (locks)", "zip 2099.1.1.1 is not in the package repository", "bats lock --repository", "")
  else if mode = 8 then refused(label, r, remote, rn, "pre-push: check 2 (locks)", "does not have the commit", "fetch origin", "")
  else if mode = 9 then refused(label, r, remote, rn, "pre-push: check 2 (locks)", "BATS_REPOSITORY is not set", "clone bats-lang/repository-prototype", "")
  else if mode = 10 then refused(label, r, remote, rn, "pre-push: check 3 (compiler)", "is built from dddddddddddd", "build-named", "")
  else if mode = 11 then refused(label, r, remote, rn, "pre-push: check 3 (compiler)", "another binary", "build-named", "")
  else if mode = 12 then refused(label, r, remote, rn, "pre-push: check 3 (compiler)", "has no bats.pin", "build-named", "")
  else if mode = 13 then refused(label, r, remote, rn, "pre-push: check 3 (compiler)", "there is no bats on PATH", "build-named", "")
  else if mode = 14 then refused(label, r, remote, rn, "pre-push: check 4 (memory)", "BATS_PATSOPT_MEM_MB is unset", "BATS_PATSOPT_MEM_MB=4096 to ~/quire.env", "")
  else if mode = 15 then refused(label, r, remote, rn, "pre-push: check 4 (memory)", "BATS_PATSOPT_MEM_MB is '8192'", "BATS_PATSOPT_MEM_MB=4096 to ~/quire.env", "")
  else refused(label, r, remote, rn, "pre-push: check 3 (compiler)", "is built from dddddddddddd", "build-named", "check 4")

(* One case, as the hook runs it: a copy of the root's HEAD as the repository `name` with the injection of `mode`, pushed with the compiler
   directory `bin` and the memory `mem` (and the package repository `which`) *)
fn case_run {ls:agz}{ms:pos | ms <= 524288}{sn:nat | sn <= ms}{lr:agz}{mr:pos | mr <= 524288}{rn:nat | rn <= mr}
  {lp:agz}{mp:pos | mp <= 524288}{pn:nat | pn <= mp}
  {l0:agz}{m0:pos | m0 <= 524288}{n0:nat | n0 <= m0}{l1:agz}{m1:pos | m1 <= 524288}{n1:nat | n1 <= m1}{l2:agz}{m2:pos | m2 <= 524288}{n2:nat | n2 <= m2}
  {nn:nat}{bn:nat}{mn:nat}
  (scratch: !$A.arr(byte, ls, ms), s: int sn, root: !$A.arr(byte, lr, mr), rn: int rn, program: !$A.arr(byte, lp, mp), pn: int pn,
   real: !$A.arr(byte, l0, m0), n0: int n0, newer: !$A.arr(byte, l1, m1), n1: int n1, empty: !$A.arr(byte, l2, m2), n2: int n2,
   label: string nn, bin: string bn, which: int, mem: string mn, mode: int): void = let
  val made = new_case(scratch, s, label, root, rn, program, pn)
  val tree = sub(scratch, s, label)
  val @(ta, tn) = tree
  val remote = txt_cat_s(ta, tn, ".git")
  val @(ra, rn2) = remote
  val injected = inject(ta, tn, mode)
  val () = (if made && injected then judge(label, mode,
      push_with(scratch, s, bin, ta, tn, ra, rn2, real, n0, newer, n1, empty, n2, which, mem), ra, rn2)
    else expect(label, false))
  val () = $A.free<byte>(ra)
  val () = $A.free<byte>(ta)
in () end

(* The base tree pushed from a linked worktree: git sets GIT_DIR for the hook there *)
fn worktree_case {ls:agz}{ms:pos | ms <= 524288}{sn:nat | sn <= ms}{lr:agz}{mr:pos | mr <= 524288}{rn:nat | rn <= mr}
  {lp:agz}{mp:pos | mp <= 524288}{pn:nat | pn <= mp}{l0:agz}{m0:pos | m0 <= 524288}{n0:nat | n0 <= m0}
  (scratch: !$A.arr(byte, ls, ms), s: int sn, root: !$A.arr(byte, lr, mr), rn: int rn, program: !$A.arr(byte, lp, mp), pn: int pn,
   real: !$A.arr(byte, l0, m0), n0: int n0): void = let
  val made = new_case(scratch, s, "case-worktree", root, rn, program, pn)
  val tree = sub(scratch, s, "case-worktree")
  val @(ta, tn) = tree
  val remote = txt_cat_s(ta, tn, ".git")
  val @(ra, rn2) = remote
  val linked = txt_cat_s(ta, tn, "-linked")
  val @(wa, wn) = linked
  val added = g_with(ta, tn, "worktree add -q -b linked", wa, wn)
  val () = (if made && added then accepted("a push from a linked worktree reads the package repository", 
      push(scratch, s, "bin", wa, wn, ra, rn2, real, n0, "4096", "linked"), ra, rn2, "linked")
    else expect("a push from a linked worktree reads the package repository", false))
  val () = $A.free<byte>(wa)
  val () = $A.free<byte>(ra)
  val () = $A.free<byte>(ta)
in () end

(* The branch work pushed without the hook *)
fn push_unchecked {lw:agz}{mw:pos | mw <= 524288}{wn:nat | wn <= mw}{lr:agz}{mr:pos | mr <= 524288}{rn:nat | rn <= mr}
  (work: !$A.arr(byte, lw, mw), wn: int wn, remote: !$A.arr(byte, lr, mr), rn: int rn): bool = let
  var b : $B.builder_v = $B.create()
  val () = put_s(b, "git -C ")
  val () = put_a(b, work, wn)
  val () = put_s(b, " push -q --no-verify ")
  val () = put_a(b, remote, rn)
  val () = put_s(b, " work")
in sp_ok("git", b) end

(* A deletion of a branch runs no check: the memory variable is unset and the push goes through *)
fn deletion_case {ls:agz}{ms:pos | ms <= 524288}{sn:nat | sn <= ms}{lr:agz}{mr:pos | mr <= 524288}{rn:nat | rn <= mr}
  {lp:agz}{mp:pos | mp <= 524288}{pn:nat | pn <= mp}{l0:agz}{m0:pos | m0 <= 524288}{n0:nat | n0 <= m0}
  (scratch: !$A.arr(byte, ls, ms), s: int sn, root: !$A.arr(byte, lr, mr), rn: int rn, program: !$A.arr(byte, lp, mp), pn: int pn,
   real: !$A.arr(byte, l0, m0), n0: int n0): void = let
  val made = new_case(scratch, s, "case-deletion", root, rn, program, pn)
  val tree = sub(scratch, s, "case-deletion")
  val @(ta, tn) = tree
  val remote = txt_cat_s(ta, tn, ".git")
  val @(ra, rn2) = remote
  val sent = push_unchecked(ta, tn, ra, rn2) && has_branch(ra, rn2, "work")
  val ok = (case+ push(scratch, s, "bin", ta, tn, ra, rn2, real, n0, "", ":work") of
    | ~ran_not_started(_) => false
    | ~ran_end(status, ea, en) => let
        val () = $A.free<byte>(ea)
      in status = 0 && ~has_branch(ra, rn2, "work") end): bool
  val () = expect("a deletion runs no check", made && sent && ok)
  val () = $A.free<byte>(ra)
  val () = $A.free<byte>(ta)
in () end

(* A push with the stand-in pitboss first on PATH and QUIRE_ENV the env file e[0, en): `git push` itself, or, when qn is not 0, qsweep's (the file q[0, qn)) *)
fn qs_push {ld:agz}{md:pos | md <= 524288}{dn:nat | dn <= md}{le:agz}{me:pos | me <= 524288}{en:nat | en <= me}{lr:agz}{mr:pos | mr <= 524288}{rn:nat | rn <= mr}
  {lq:agz}{mq:pos | mq <= 524288}{qn:nat | qn <= mq}
  (standin: !$A.arr(byte, ld, md), dn: int dn, envfile: !$A.arr(byte, le, me), en: int en, remote: !$A.arr(byte, lr, mr), rn: int rn,
   qsweep: !$A.arr(byte, lq, mq), qn: int qn): ran = let
  var cmd : $B.builder_v = $B.create()
  val () = put_s(cmd, "env -u BATS_REPOSITORY -u BATS_PATSOPT_MEM_MB PATH=")
  val () = put_a(cmd, standin, dn)
  val () = put_s(cmd, ":/usr/local/bin:/usr/bin:/bin QUIRE_ENV=")
  val () = put_a(cmd, envfile, en)
  val () = (if qn > 0 then let
      val () = put_s(cmd, " bash ")
      val () = put_a(cmd, qsweep, qn)
    in put_s(cmd, " push ") end
    else put_s(cmd, " git push "))
  val () = put_a(cmd, remote, rn)
  val () = put_s(cmd, " work")
in sp_err("env", cmd) end

(* `qsweep push` gives the hook the env file: a plain push has none of its variables and is refused, qsweep's has them *)
fn qsweep_case {ls:agz}{ms:pos | ms <= 524288}{sn:nat | sn <= ms}{lr:agz}{mr:pos | mr <= 524288}{rn:nat | rn <= mr}
  {lp:agz}{mp:pos | mp <= 524288}{pn:nat | pn <= mp}{l0:agz}{m0:pos | m0 <= 524288}{n0:nat | n0 <= m0}
  (scratch: !$A.arr(byte, ls, ms), s: int sn, root: !$A.arr(byte, lr, mr), rn: int rn, program: !$A.arr(byte, lp, mp), pn: int pn,
   real: !$A.arr(byte, l0, m0), n0: int n0): void = let
  val made = new_case(scratch, s, "case-qsweep", root, rn, program, pn)
  val tree = sub(scratch, s, "case-qsweep")
  val @(ta, tn) = tree
  val remote = txt_cat_s(ta, tn, ".git")
  val @(ra, rn2) = remote
  val standin = sub(scratch, s, "standin")
  val @(da, dn) = standin
  (* qsweep push reads pitboss's runner pressure (quire#1353): the stand-in says pitboss's Clear line for each repository after the word `pressure` *)
  val pitboss = sub(da, dn, "pitboss")
  val @(pitboss_path, pitboss_length) = pitboss
  val envfile = sub(scratch, s, "quire.env")
  val @(ea, en) = envfile
  val qsweep = sub(root, rn, ".claude/skills/sweep/qsweep")
  val @(qa, qn) = qsweep
  var content : $B.builder_v = $B.create()
  val () = put_s(content, "PATH=")
  val () = put_a(content, scratch, s)
  val () = put_s(content, "/bin:$PATH\nBATS_REPOSITORY=")
  val () = put_a(content, real, n0)
  val () = put_s(content, "\nBATS_PATSOPT_MEM_MB=4096\n")
  val @(ca, cn) = txt_of(content)
  val prepared = mkdir_of(da, dn) && write_text(pitboss_path, pitboss_length, "#!/bin/sh\nshift\nfor repository; do echo \"$repository: runner pressure: Clear: nothing waits for a runner\"; done\n", 493) && (if en > 0 then write_file(ea, en, ca, cn, 420) else false) && (if tn > 0 then chdir_at(ta, tn) else false)
  val () = (if made && prepared then let
      val () = refused("a push with none of the env file is refused", qs_push(da, dn, ea, en, ra, rn2, pitboss_path, 0), ra, rn2,
        "pre-push: check 2 (locks)", "BATS_REPOSITORY is not set", "clone bats-lang/repository-prototype", "")
    in accepted("qsweep push passes the env file",
      qs_push(da, dn, ea, en, ra, rn2, qa, qn), ra, rn2, "work") end
    else expect("qsweep push passes the env file", false))
  val () = $A.free<byte>(qa)
  val () = $A.free<byte>(ca)
  val () = $A.free<byte>(ea)
  val () = $A.free<byte>(pitboss_path)
  val () = $A.free<byte>(da)
  val () = $A.free<byte>(ra)
  val () = $A.free<byte>(ta)
in () end

(* The committed hook, run with no bats on PATH, says check 3's verdict as the old hook did, and fails *)
fn hook_case {lr:agz}{mr:pos | mr <= 524288}{rn:nat | rn <= mr} (root: !$A.arr(byte, lr, mr), rn: int rn): void = let
  val hook = sub(root, rn, ".githooks/pre-push")
  val @(ha, hn) = hook
  var b : $B.builder_v = $B.create()
  val () = put_s(b, "-i PATH=/nonexistent /bin/sh ")
  val () = put_a(b, ha, hn)
  val () = $A.free<byte>(ha)
in
  case+ sp_err("env", b) of
  | ~ran_not_started(_) => expect("the hook with no bats on PATH says check 3", false)
  | ~ran_end(status, ea, en) => let
      val ok = status <> 0 && has_text_from(ea, en, 0, "pre-push: check 3 (compiler) failed") && has_text_from(ea, en, 0, "there is no bats on PATH")
        && has_text_from(ea, en, 0, "fix:") && has_text_from(ea, en, 0, "build-named")
      val () = $A.free<byte>(ea)
    in expect("the hook with no bats on PATH says check 3", ok) end
end

(* No workflow of quire gives patsopt-mem-mb a value: CI runs the setup action's default, which check 4 compares with *)
fn workflow_case {lr:agz}{mr:pos | mr <= 524288}{rn:nat | rn <= mr} (root: !$A.arr(byte, lr, mr), rn: int rn): void = let
  val dir = sub(root, rn, ".github/workflows")
  val @(da, dn) = dir
  val found = run3("grep", "-rq patsopt-mem-mb ", da, dn, "")
  val () = $A.free<byte>(da)
in expect("no workflow of quire overrides the memory CI runs with", ~found) end

(* The output of a ran has the texts: both, and not `absent` (when it is not empty) *)
fn said {n1:nat}{n2:nat}{n3:nat}(label: string, r: ran, one: string n1, two: string n2, absent: string n3): void =
  case+ r of
  | ~ran_not_started(_) => expect(label, false)
  | ~ran_end(_, a, n) => let
      val ok = has_text_from(a, n, 0, one) && has_text_from(a, n, 0, two)
        && (if s_len(absent) > 0 then ~has_text_from(a, n, 0, absent) else true)
      val () = $A.free<byte>(a)
    in expect(label, ok) end

(* The effective core.hooksPath of the repository d[0, dn) is `expected` (unset when it is empty) *)
fn hooks_path_is {l:agz}{m:pos | m <= 524288}{n:nat | n <= m}{sn:nat}
  (d: !$A.arr(byte, l, m), dn: int n, expected: string sn): bool = let
  var b : $B.builder_v = $B.create()
  val () = put_s(b, "git -C ")
  val () = put_a(b, d, dn)
  val () = put_s(b, " config --get core.hooksPath")
in
  case+ sp_out("git", b) of
  | ~ran_not_started(_) => false
  | ~ran_end(status, a, n) => let
      val @(sa, sn2) = txt_strip(a, n)
      val ok = (if s_len(expected) = 0 then status <> 0 && sn2 = 0 else status = 0 && txt_is(sa, sn2, expected)): bool
      val () = $A.free<byte>(sa)
      val () = $A.free<byte>(a)
    in ok end
end

(* The section of qsweep from `# the pre-push hook` to the end of the stragglers, run on the checkout w[0, wn) and the transcripts t[0, tn) *)
fn section_run {ls:agz}{ms:pos | ms <= 524288}{sn:nat | sn <= ms}{lw:agz}{mw:pos | mw <= 524288}{wn:nat | wn <= mw}{lt:agz}{mt:pos | mt <= 524288}{tn:nat | tn <= mt}
  (script: !$A.arr(byte, ls, ms), s: int sn, work: !$A.arr(byte, lw, mw), wn: int wn, transcripts: !$A.arr(byte, lt, mt), tn: int tn): ran = let
  var b : $B.builder_v = $B.create()
  val () = put_s(b, "env QSWEEP_CHECKOUTS=")
  val () = put_a(b, work, wn)
  val () = put_s(b, " QSWEEP_TRANSCRIPTS=")
  val () = put_a(b, transcripts, tn)
  val () = put_s(b, " bash ")
  val () = put_a(b, script, s)
in sp_out("env", b) end

(* The section of the qsweep file q[0, qn) written to the file s[0, sn) *)
fn write_section {lq:agz}{mq:pos | mq <= 524288}{qn:nat | qn <= mq}{ls:agz}{ms:pos | ms <= 524288}{sn:nat | sn <= ms}
  (q: !$A.arr(byte, lq, mq), qn: int qn, script: !$A.arr(byte, ls, ms), sn: int sn): bool =
  case+ read_file(q, qn) of
  | ~small_ok(a, n) => let
      val from = find_loop(a, n, 0, "# the pre-push hook")
      val upto = find_loop(a, n, from, "echo \"stragglers: sweep done\"")
      val ok = (if upto >= n then false else let
          val @(ta, tn) = txt_sub(a, n, from, upto)
          val w = (if sn > 0 then write_file(script, sn, ta, tn, 420) else false)
          val () = $A.free<byte>(ta)
        in w end): bool
      val () = $A.free<byte>(a)
    in ok end
  | ~small_absent() => false
  | ~small_too_large() => false
  | ~small_unreadable(_) => false
  | ~small_changed() => false

(* qsweep sets core.hooksPath .githooks in the repository's own config, which a worktree made by `git worktree add` inherits, and
   reports a checkout whose effective value differs and a transcript with a push --no-verify (quire#973) *)
fn sweep_case {ls:agz}{ms:pos | ms <= 524288}{sn:nat | sn <= ms}{lr:agz}{mr:pos | mr <= 524288}{rn:nat | rn <= mr}
  (scratch: !$A.arr(byte, ls, ms), s: int sn, root: !$A.arr(byte, lr, mr), rn: int rn): void = let
  val label = "qsweep sets the hook path, and reports an override and a --no-verify"
  val main = sub(scratch, s, "sweep-main")
  val @(ma, mn) = main
  val work = sub(scratch, s, "sweep-work")
  val @(wa, wn) = work
  val transcripts = sub(scratch, s, "sweep-transcripts")
  val @(ta, tn) = transcripts
  val script = sub(scratch, s, "sweep-section.sh")
  val @(xa, xn) = script
  val qsweep = sub(root, rn, ".claude/skills/sweep/qsweep")
  val @(qa, qn) = qsweep
  val hooks = sub(ma, mn, ".githooks")
  val @(ha, hn) = hooks
  val hook = sub(ha, hn, "pre-push")
  val @(ka, kn) = hook
  val quiet = sub(ta, tn, "quiet.jsonl")
  val @(ua, un) = quiet
  val bad = sub(ta, tn, "bad.jsonl")
  val @(ba, bn) = bad
  val made = mkdir_of(ma, mn) && g(ma, mn, "init -q -b main") && mkdir_of(ha, hn) && write_text(ka, kn, "#!/bin/sh\n", 493)
    && g(ma, mn, "add -A") && g(ma, mn, "commit -q -m hook") && g_with(ma, mn, "worktree add -q -b work", wa, wn)
    && mkdir_of(ta, tn) && write_text(ua, un, "\{\"command\": \"git push origin work\"\}\n", 420) && write_section(qa, qn, xa, xn)
  val unset_before = hooks_path_is(wa, wn, "")
  val () = (if made then let
      val () = expect("a worktree has no hook path before the sweep", unset_before)
      val first = section_run(xa, xn, wa, wn, ta, tn)
      val () = (case+ first of
        | ~ran_not_started(_) => expect("the sweep of an installed hook says nothing", false)
        | ~ran_end(_, a, n) => let
            val () = $A.free<byte>(a)
          in expect("the sweep of an installed hook says nothing", n = 0) end)
      val () = expect("the setting is inherited by a worktree", hooks_path_is(ma, mn, ".githooks") && hooks_path_is(wa, wn, ".githooks"))
      val wrote = write_text(ba, bn, "\{\"command\": \"git push --no-verify origin work\"\}\n", 420)
      val () = said("a push --no-verify in a transcript is reported", section_run(xa, xn, wa, wn, ta, tn), "bad.jsonl: 1 command(s)", "NO-VERIFY ", "quiet.jsonl")
      val set = g(ma, mn, "config --local extensions.worktreeConfig true") && g(wa, wn, "config --worktree core.hooksPath /nowhere")
      val () = said("an override of the hook path is reported", section_run(xa, xn, wa, wn, ta, tn), "HOOKS-NOT-INSTALLED ", "sweep-work core.hooksPath=/nowhere", "")
    in expect(label, wrote && set) end
    else expect(label, false))
  val () = $A.free<byte>(ba)
  val () = $A.free<byte>(ua)
  val () = $A.free<byte>(ka)
  val () = $A.free<byte>(ha)
  val () = $A.free<byte>(qa)
  val () = $A.free<byte>(xa)
  val () = $A.free<byte>(ta)
  val () = $A.free<byte>(wa)
  val () = $A.free<byte>(ma)
in () end

(* A clone of the package repository c[0, cn) at x[0, xn) *)
fn clone_of {lc:agz}{mc:pos | mc <= 524288}{cn:nat | cn <= mc}{lx:agz}{mx:pos | mx <= 524288}{xn:nat | xn <= mx}
  (c: !$A.arr(byte, lc, mc), cn: int cn, x: !$A.arr(byte, lx, mx), xn: int xn): bool = let
  var b : $B.builder_v = $B.create()
  val () = put_s(b, "git clone -q ")
  val () = put_a(b, c, cn)
  val () = put_c(b, 32)
  val () = put_a(b, x, xn)
in sp_ok("git", b) end

(* The command `name` of the system's directories (the one the hook's PATH ended with before) linked into the directory d[0, dn) *)
fn link_tool {l:agz}{m:pos | m <= 524288}{n:nat | n <= m}{sn:nat}
  (d: !$A.arr(byte, l, m), dn: int n, name: string sn): bool = let
  var w : $B.builder_v = $B.create()
  val () = put_s(w, "PATH=/usr/local/bin:/usr/bin:/bin which ")
  val () = put_s(w, name)
in
  case+ sp_out("env", w) of
  | ~ran_not_started(_) => false
  | ~ran_end(status, oa, on) => let
      val @(sa, sn2) = txt_strip(oa, on)
      var b : $B.builder_v = $B.create()
      val () = put_s(b, "ln -s ")
      val () = put_a(b, sa, sn2)
      val () = put_c(b, 32)
      val () = put_a(b, d, dn)
      val () = put_c(b, 47)
      val () = put_s(b, name)
      val linked = sp_ok("ln", b)
      val ok = (status = 0 && sn2 > 0 && linked): bool
      val () = $A.free<byte>(sa)
      val () = $A.free<byte>(oa)
    in ok end
end

fn make_all {ls:agz}{ms:pos | ms <= 524288}{sn:nat | sn <= ms}{lr:agz}{mr:pos | mr <= 524288}{rn:nat | rn <= mr}
  {lp:agz}{mp:pos | mp <= 524288}{pn:nat | pn <= mp}{l0:agz}{m0:pos | m0 <= 524288}{n0:nat | n0 <= m0}
  (scratch: !$A.arr(byte, ls, ms), s: int sn, root: !$A.arr(byte, lr, mr), rn: int rn, program: !$A.arr(byte, lp, mp), pn: int pn,
   real: !$A.arr(byte, l0, m0), n0: int n0): void = let
  val batsfile = sub(root, rn, ".github/bats-version")
  val @(fa, fnn) = batsfile
  val @(ca, cn) = stripped_file(fa, fnn)
  val other = txt_of_s("dddddddddddddddddddddddddddddddddddddddd")
  val @(oa, on) = other
  val newer_path = sub(scratch, s, "newer")
  val @(newer, n1) = newer_path
  val empty_path = sub(scratch, s, "empty")
  val @(empty, n2) = empty_path
  val ok_script = "#!/bin/sh\nexit 0\n"
  val tools_path = sub(scratch, s, "tools")
  val @(tla, tln) = tools_path
  val tools = mkdir_of(tla, tln) && link_tool(tla, tln, "env") && link_tool(tla, tln, "git") && link_tool(tla, tln, "mktemp")
    && link_tool(tla, tln, "realpath") && link_tool(tla, tln, "mkdir") && link_tool(tla, tln, "rm") && link_tool(tla, tln, "tar")
    && link_tool(tla, tln, "false") && link_tool(tla, tln, "python3")
  val () = $A.free<byte>(tla)
  val compilers = make_compiler(scratch, s, "bin", ca, cn, ok_script) && make_compiler(scratch, s, "bin-other", oa, on, ok_script)
    && make_compiler(scratch, s, "bin-changed", ca, cn, ok_script) && make_compiler(scratch, s, "bin-norecord", ca, cn, ok_script)
  val changed_path = sub(scratch, s, "bin-changed/bats")
  val @(pa, pn2) = changed_path
  val norecord_path = sub(scratch, s, "bin-norecord/bats.pin")
  val @(ra, rn2) = norecord_path
  val tweaked = write_text(pa, pn2, "#!/bin/sh\nexit 1\n", 493) && run3("rm", "-f ", ra, rn2, "")
  val sidecar_dir = sub(newer, n1, "zip")
  val @(da, dn) = sidecar_dir
  val sidecar = sub(da, dn, "zip_2099.1.1.1.bats.sha256")
  val @(sa, sn2) = sidecar
  val cloned = (if n0 > 0 then clone_of(real, n0, newer, n1) else false)
  val fixtures = cloned && mkdir_of(da, dn)
    && write_text(sa, sn2, "2222222222222222222222222222222222222222222222222222222222222222  x\n", 420)
    && g(newer, n1, "add -A") && g(newer, n1, "commit -q -m newer") && mkdir_of(empty, n2) && g(empty, n2, "init -q .")
  val () = expect("the stand-in compilers and package repositories are made", tools && compilers && tweaked && fixtures)
  val () = case_run(scratch, s, root, rn, program, pn, real, n0, newer, n1, empty, n2, "case-base-ok", "bin", 0, "4096", 0)
  val () = case_run(scratch, s, root, rn, program, pn, real, n0, newer, n1, empty, n2, "case-groups-none", "bin", 0, "4096", 2)
  val () = case_run(scratch, s, root, rn, program, pn, real, n0, newer, n1, empty, n2, "case-groups-two", "bin", 0, "4096", 3)
  val () = case_run(scratch, s, root, rn, program, pn, real, n0, newer, n1, empty, n2, "case-groups-gone", "bin", 0, "4096", 4)
  val () = case_run(scratch, s, root, rn, program, pn, real, n0, newer, n1, empty, n2, "case-lock-sha", "bin", 0, "4096", 5)
  val () = case_run(scratch, s, root, rn, program, pn, real, n0, newer, n1, empty, n2, "case-lock-version", "bin", 0, "4096", 6)
  val () = case_run(scratch, s, root, rn, program, pn, real, n0, newer, n1, empty, n2, "case-lock-newer", "bin", 1, "4096", 7)
  val () = case_run(scratch, s, root, rn, program, pn, real, n0, newer, n1, empty, n2, "case-lock-nopin", "bin", 2, "4096", 8)
  val () = case_run(scratch, s, root, rn, program, pn, real, n0, newer, n1, empty, n2, "case-lock-norepo", "bin", 3, "4096", 9)
  val () = case_run(scratch, s, root, rn, program, pn, real, n0, newer, n1, empty, n2, "case-compiler-other", "bin-other", 0, "4096", 10)
  val () = case_run(scratch, s, root, rn, program, pn, real, n0, newer, n1, empty, n2, "case-compiler-changed", "bin-changed", 0, "4096", 11)
  val () = case_run(scratch, s, root, rn, program, pn, real, n0, newer, n1, empty, n2, "case-compiler-norecord", "bin-norecord", 0, "4096", 12)
  val () = case_run(scratch, s, root, rn, program, pn, real, n0, newer, n1, empty, n2, "case-compiler-none", "bin-none", 0, "4096", 13)
  val () = case_run(scratch, s, root, rn, program, pn, real, n0, newer, n1, empty, n2, "case-memory-unset", "bin", 0, "", 14)
  val () = case_run(scratch, s, root, rn, program, pn, real, n0, newer, n1, empty, n2, "case-memory-other", "bin", 0, "8192", 15)
  val () = case_run(scratch, s, root, rn, program, pn, real, n0, newer, n1, empty, n2, "case-order", "bin-other", 0, "", 16)
  val () = hook_case(root, rn)
  val () = worktree_case(scratch, s, root, rn, program, pn, real, n0)
  val () = deletion_case(scratch, s, root, rn, program, pn, real, n0)
  val () = qsweep_case(scratch, s, root, rn, program, pn, real, n0)
  val () = workflow_case(root, rn)
  val () = sweep_case(scratch, s, root, rn)
  val () = $A.free<byte>(sa)
  val () = $A.free<byte>(da)
  val () = $A.free<byte>(ra)
  val () = $A.free<byte>(pa)
  val () = $A.free<byte>(empty)
  val () = $A.free<byte>(newer)
  val () = $A.free<byte>(oa)
  val () = $A.free<byte>(ca)
  val () = $A.free<byte>(fa)
in () end

fn with_scratch {lr:agz}{mr:pos | mr <= 524288}{rn:nat | rn <= mr}{lp:agz}{mp:pos | mp <= 524288}{pn:nat | pn <= mp}
  (root: !$A.arr(byte, lr, mr), rn: int rn, program: !$A.arr(byte, lp, mp), pn: int pn): void = let
  var b : $B.builder_v = $B.create()
  val () = put_s(b, "mktemp -d")
in
  case+ sp_out("mktemp", b) of
  | ~ran_not_started(_) => println! ("mktemp could not be started")
  | ~ran_end(status, a, n) => let
      val @(sa, sn) = txt_strip(a, n)
      val real = (case+ env_of("BATS_REPOSITORY") of
        | ~env_unset() => txt_of_s("")
        | ~env_set(pa, pn2) => let
            val t = txt_sub(pa, pn2, 0, pn2)
            val () = $A.free<byte>(pa)
          in t end): txt
      val @(ra, rn2) = real
      val () = (if status = 0 && sn > 0 then let
          val () = make_all(sa, sn, root, rn, program, pn, ra, rn2)
        in
          if run3("rm", "-rf ", sa, sn, "") then () else println! ("the scratch directory was not removed")
        end
        else println! ("mktemp -d failed"))
      val () = $A.free<byte>(ra)
      val () = $A.free<byte>(sa)
      val () = $A.free<byte>(a)
    in () end
end

fn run_args {l:agz}{n:nat | n <= 4096} (args: !$A.arr(byte, l, 4096), n: int n): bool =
  if n >= 4096 then let
    val () = println! ("the arguments are longer than 4095 bytes")
  in false end
  else let
    val s1 = arg_start(args, n, 0, 1)
    val s2 = arg_start(args, n, 0, 2)
  in
    if s2 >= n then let
      val () = println! ("usage: pre_push_test <the pre_push program> <the root of the checkout>")
    in false end
    else let
      val e1 = arg_end(args, n, s1)
      val e2 = arg_end(args, n, s2)
      val @(program, pn) = arg_copy(args, n, s1, e1)
      val @(root, rn) = arg_copy(args, n, s2, e2)
      val () = with_scratch(root, rn, program, pn)
      val () = $A.free<byte>(root)
      val () = $A.free<byte>(program)
      val () = println! (!g_cases, " cases, ", !g_refused, " refused")
    in !g_refused = 0 end
  end

fn run_main {l:agz} (args: $A.arr(byte, l, 4096)): bool = let
  val ok = (case+ $E.args_read(args, 4096) of
    | ~$R.none() => let
        val () = println! ("usage: pre_push_test <the pre_push program> <the root of the checkout>")
      in false end
    | ~$R.some(n) => run_args(args, n)): bool
  val () = $A.free<byte>(args)
in ok end

implement main0 () = if run_main($A.alloc<byte>(4096)) then () else exit_void(1)
