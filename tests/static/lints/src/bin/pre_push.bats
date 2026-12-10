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

(* The pre-push hook's checks (quire#973, quire#1213; keyword: pre-push): what CI rejects in its first minutes,
   and needs no judgment, run before the commits leave the machine. Git runs .githooks/pre-push with the
   remote's name and URL and, on standard input, a line `<local ref> <local sha> <remote ref> <remote sha>` for
   each ref being pushed. For each commit that is not a deletion, in this order, stopping at the first failure:

    1. groups    every spec and every static fixture of the pushed commit is in exactly one group of
                 tests/groups.json (`ci_groups <tree> matrix`, CI's `plan` job: the bin beside this one, which
                 `bats run` built and runs in this directory)
    2. locks     every bats.lock of the pushed commit names only (package, version, sha256) the package
                 repository holds at the commit of .github/repository-version (the clone at $BATS_REPOSITORY is read
                 at that commit, whatever it has checked out)
    3. compiler  the `bats` on PATH is the one built from the commit of .github/bats-version: its sha256 is the one
                 recorded beside it in `bats.pin` (`<commit> <sha256>`)
    4. memory    BATS_PATSOPT_MEM_MB is CI's value, in this shell

   A failure prints `pre-push: check <n> (<name>) failed:` and `fix: <the remedy>` and the exit status is 1
   (the prelude's exit_void). `git push --no-verify` skips the hook; the sweep reports a transcript that has it.

   STOPGAP for bats-lang/bats#575 (keyword: pre-push, quire#646): checks 2 to 4 are what `bats check-push` does, and
   this program is deleted when quire's compiler pin is one that has it and a compiler that knows its commit (it
   needs a build with BATS_COMMIT, which the machines do not have yet); check 3 needs a `bats.pin` beside the binary
   until then. Sizes: a command's output and the standard input are read up to 524288 bytes (a text of that many
   is a cut one and is said so), a file read whole is at most 65536 bytes, a path at most 8191 bytes. *)

#define CI_PATSOPT_MEM_MB "4096"

datavtype verdict =
  | passed of ()
  | failed of (int, string, txt, txt)
  | not_run of (txt)

fn failed_of (number: int, name: string, what: $B.builder_v, remedy: $B.builder_v): verdict =
  failed(number, name, txt_of(what), txt_of(remedy))

fn not_run_of (what: $B.builder_v): verdict = not_run(txt_of(what))

(* ============================================================
   The pins and the tree
   ============================================================ *)

fun hex_run {l:agz}{m:pos}{n:nat | n <= m}{i:nat | i <= n} .<n - i>.
  (a: !$A.arr(byte, l, m), n: int n, i: int i): bool =
  if i >= n then true
  else let
    val c = byte_in(a, n, i)
  in
    if (c >= 48 && c <= 57) || (c >= 97 && c <= 102) then hex_run(a, n, i + 1) else false
  end

(* The pin at <tree>/.github/<name>: 40 lowercase hex digits (a newline after them is stripped); the pin text or a verdict *)
datavtype pin_read =
  | {l:agz}{m:pos | 40 <= m; m <= 524288} pin_ok of ($A.arr(byte, l, m), int 40)
  | pin_bad of (verdict)

fn read_pin {l:agz}{m:pos}{n:nat | n <= m}{sn:nat}
  (tree: !$A.arr(byte, l, m), tn: int n, name: string sn): pin_read = let
  var pb : $B.builder_v = $B.create()
  val () = put_a(pb, tree, tn)
  val () = put_s(pb, "/.github/")
  val () = put_s(pb, name)
  val @(pa, pn) = txt_of(pb)
  val r = read_file(pa, pn)
  val () = $A.free<byte>(pa)
in
  case+ r of
  | ~small_ok(a, n) => let
      val s = txt_strip(a, n)
      val () = $A.free<byte>(a)
      val @(sa, sn2) = s
    in
      if sn2 = 40 then
        (if hex_run(sa, sn2, 0) then pin_ok(sa, sn2)
        else let
            var b : $B.builder_v = $B.create()
            val () = put_s(b, ".github/")
            val () = put_s(b, name)
            val () = put_s(b, " is not a full lowercase commit: ")
            val () = put_a(b, sa, sn2)
            val () = $A.free<byte>(sa)
          in pin_bad(not_run_of(b)) end)
      else let
          var b : $B.builder_v = $B.create()
          val () = put_s(b, ".github/")
          val () = put_s(b, name)
          val () = put_s(b, " is not a full lowercase commit: ")
          val () = put_a(b, sa, sn2)
          val () = $A.free<byte>(sa)
        in pin_bad(not_run_of(b)) end
    end
  | ~small_absent() => let
      var b : $B.builder_v = $B.create()
      val () = put_s(b, ".github/")
      val () = put_s(b, name)
      val () = put_s(b, " is missing")
    in pin_bad(not_run_of(b)) end
  | ~small_too_large() => let
      var b : $B.builder_v = $B.create()
      val () = put_s(b, ".github/")
      val () = put_s(b, name)
      val () = put_s(b, " is larger than 65536 bytes")
    in pin_bad(not_run_of(b)) end
  | ~small_unreadable(_) => let
      var b : $B.builder_v = $B.create()
      val () = put_s(b, ".github/")
      val () = put_s(b, name)
      val () = put_s(b, " cannot be read")
    in pin_bad(not_run_of(b)) end
  | ~small_changed() => let
      var b : $B.builder_v = $B.create()
      val () = put_s(b, ".github/")
      val () = put_s(b, name)
      val () = put_s(b, " changed while it was read")
    in pin_bad(not_run_of(b)) end
end

(* ============================================================
   Check 1: groups
   ============================================================ *)

fn check_groups {l:agz}{m:pos}{n:nat | n <= m}{lg:agz}{mg:pos}{gn:nat | gn <= mg} (tree: !$A.arr(byte, l, m), tn: int n, tool: !$A.arr(byte, lg, mg), tooln: int gn): verdict = let
  var c : $B.builder_v = $B.create()
  val () = arg_s(c, "env")
  val () = arg_s(c, "GITHUB_OUTPUT=")
  val () = arg_a(c, tool, tooln)
  val () = arg_a(c, tree, tn)
  val () = arg_s(c, "matrix")
in
  case+ out_of("env", c) of
  | ~ran_not_started(_) => let
      var b : $B.builder_v = $B.create()
      val () = put_s(b, "env could not be started")
    in not_run_of(b) end
  | ~ran_end(status, oa, on) =>
    if status = 0 then let
      val () = $A.free<byte>(oa)
    in passed() end
    else let
      var what : $B.builder_v = $B.create()
      val () = put_a(what, oa, on)
      val () = $A.free<byte>(oa)
      var remedy : $B.builder_v = $B.create()
      val () = put_s(remedy, "put the fixture or spec in one group of tests/groups.json (or remove the name of one that is gone)")
    in failed_of(1, "groups", what, remedy) end
end


(* ============================================================
   Check 2: locks
   ============================================================ *)

(* git for the package repository at the path r[0, rn): in another repository than this one's, so what git sets for a hook run in a
   linked worktree (GIT_DIR and the like) is taken off (found in the Execution of quire#1038) *)
fn put_foreign_git {l:agz}{m:pos}{n:nat | n <= m} (c: !$B.builder_v >> $B.builder_v, r: !$A.arr(byte, l, m), rn: int n): void = let
  val () = arg_s(c, "env")
  val () = arg_s(c, "-u")
  val () = arg_s(c, "GIT_DIR")
  val () = arg_s(c, "-u")
  val () = arg_s(c, "GIT_WORK_TREE")
  val () = arg_s(c, "-u")
  val () = arg_s(c, "GIT_INDEX_FILE")
  val () = arg_s(c, "-u")
  val () = arg_s(c, "GIT_COMMON_DIR")
  val () = arg_s(c, "-u")
  val () = arg_s(c, "GIT_PREFIX")
  val () = arg_s(c, "-u")
  val () = arg_s(c, "GIT_OBJECT_DIRECTORY")
  val () = arg_s(c, "-u")
  val () = arg_s(c, "GIT_ALTERNATE_OBJECT_DIRECTORIES")
  val () = arg_s(c, "git")
  val () = arg_s(c, "-C")
  val () = arg_a(c, r, rn)
in end

(* The package with its slashes as underscores *)
fun put_flat {l:agz}{m:pos}{n:nat | n <= m}{i:nat | i <= n} .<n - i>.
  (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, m), n: int n, i: int i): void =
  if i >= n then ()
  else let
    val c = byte_in(a, n, i)
    val () = put_c(out, (if c = 47 then 95 else c))
  in put_flat(out, a, n, i + 1) end

fun span_eq_loop {l:agz}{m:pos}{n:nat | n <= m}{s:nat}{lb:agz}{mb:pos}{k:nat | k <= mb}{s2:nat}{len:nat | s + len <= n; s2 + len <= k}{i:nat | i <= len} .<len - i>.
  (a: !$A.arr(byte, l, m), n: int n, s: int s, b: !$A.arr(byte, lb, mb), k: int k, s2: int s2, len: int len, i: int i): bool =
  if i >= len then true
  else if byte_in(a, n, s + i) = byte_in(b, k, s2 + i) then span_eq_loop(a, n, s, b, k, s2, len, i + 1)
  else false

(* Whether a[s, e) and b[s2, e2) are the same bytes *)
fn span_eq {l:agz}{m:pos}{n:nat | n <= m}{s:nat}{e:int | s <= e; e <= n}{lb:agz}{mb:pos}{k:nat | k <= mb}{s2:nat}{e2:int | s2 <= e2; e2 <= k}
  (a: !$A.arr(byte, l, m), n: int n, s: int s, e: int e, b: !$A.arr(byte, lb, mb), k: int k, s2: int s2, e2: int e2): bool =
  if e - s <> e2 - s2 then false
  else span_eq_loop(a, n, s, b, k, s2, e - s, 0)

fn put_where {l:agz}{m:pos}{n:nat | n <= m}
  (wrong: !$B.builder_v >> $B.builder_v, sa: !$A.arr(byte, l, m), sn: int n, number: int): void = let
  val () = put_a(wrong, sa, sn)
  val () = put_c(wrong, 58)
  val () = put_i(wrong, number)
  val () = put_s(wrong, ": ")
in end

(* The repository's word as Python shows a list of at most one word: ['abc'], or [] *)
fn put_first_word {lo:agz}{mo:pos}{on:nat | on <= mo}{os:nat}{oe:int | os <= oe; oe <= on}
  (wrong: !$B.builder_v >> $B.builder_v, oa: !$A.arr(byte, lo, mo), on: int on, os: int os, oe: int oe): void =
  if oe > os then let
    val () = put_s(wrong, "['")
    val () = put_r(wrong, oa, on, os, oe)
  in put_s(wrong, "']") end
  else put_s(wrong, "[]")

(* A lock line whose digest is not the one of the repository: the line la[0, ln) with words [s0, e0), [s1, e1), [s2, e2), the
   repository's answer oa[0, on) with its first word [os, oe) *)
fn put_mismatch {l:agz}{m:pos}{n:nat | n <= m}{ls:agz}{ms:pos}{sn:nat | sn <= ms}{lp:agz}{mp:pos}{pn:int | 12 <= pn; pn <= mp}
  {lo:agz}{mo:pos}{on:nat | on <= mo}{s0,s1,s2:nat}{e0,e1,e2:int | s0 <= e0; e0 <= n; s1 <= e1; e1 <= n; s2 <= e2; e2 <= n}{os:nat}{oe:int | os <= oe; oe <= on}
  (wrong: !$B.builder_v >> $B.builder_v, shown: !$A.arr(byte, ls, ms), sn: int sn, number: int,
   la: !$A.arr(byte, l, m), ln: int n, s0: int s0, e0: int e0, s1: int s1, e1: int e1, s2: int s2, e2: int e2,
   pin: !$A.arr(byte, lp, mp), pn: int pn, oa: !$A.arr(byte, lo, mo), on: int on, os: int os, oe: int oe): void =
  if span_eq(oa, on, os, oe, la, ln, s2, e2) then () else let
  val () = put_where(wrong, shown, sn, number)
  val () = put_r(wrong, la, ln, s0, e0)
  val () = put_c(wrong, 32)
  val () = put_r(wrong, la, ln, s1, e1)
  val () = put_s(wrong, " has sha256 ")
  val () = put_r(wrong, la, ln, s2, span_head(s2, e2, 16))
  val () = put_s(wrong, "..")
  val () = put_s(wrong, ", the repository at ")
  val () = put_r(wrong, pin, pn, 0, 12)
  val () = put_s(wrong, " has ")
  val () = put_first_word(wrong, oa, on, os, oe)
  val () = put_c(wrong, 10)
in end

(* One line of the lock `shown`, a[ls, le) of a[0, n): what is wrong with it, appended to `wrong` *)
fn judge_lock_line {l:agz}{m:pos}{n:nat | n <= m}{from:nat}{u:int | from <= u; u <= n}{ls:agz}{ms:pos}{sn:nat | sn <= ms}
  {lr:agz}{mr:pos}{rn:nat | rn <= mr}{lp:agz}{mp:pos}{pn:int | 12 <= pn; pn <= mp}
  (wrong: !$B.builder_v >> $B.builder_v, shown: !$A.arr(byte, ls, ms), sn: int sn, number: int,
   a: !$A.arr(byte, l, m), n: int n, from: int from, upto: int u,
   repo: !$A.arr(byte, lr, mr), rn: int rn, pin: !$A.arr(byte, lp, mp), pn: int pn): void = let
  val line = txt_sub(a, n, from, upto)
  val @(la, ln) = line
  val first = skip_space(la, ln, 0)
in
  if first >= ln then $A.free<byte>(la)
  else if byte_in(la, ln, first) = 35 then $A.free<byte>(la)
  else if count_words(la, ln, 0) <> 3 then let
    val () = put_where(wrong, shown, sn, number)
    val () = put_s(wrong, "not \"<package> <version> <sha256>\": ")
    val @(sa, sn2) = txt_strip(la, ln)
    val () = put_a(wrong, sa, sn2)
    val () = put_c(wrong, 10)
    val () = $A.free<byte>(sa)
  in $A.free<byte>(la) end
  else let
    val s0 = word_start(la, ln, 0, 0)
    val e0 = word_end(la, ln, s0)
    val s1 = word_start(la, ln, e0, 0)
    val e1 = word_end(la, ln, s1)
    val s2 = word_start(la, ln, e1, 0)
    val e2 = word_end(la, ln, s2)
    val @(pkg, pkn) = txt_sub(la, ln, s0, e0)
    var c : $B.builder_v = $B.create()
    val () = put_foreign_git(c, repo, rn)
    val () = arg_s(c, "show")
    val () = put_a(c, pin, pn)
    val () = put_c(c, 58)
    val () = put_a(c, pkg, pkn)
    val () = put_c(c, 47)
    val () = put_flat(c, pkg, pkn, 0)
    val () = put_c(c, 95)
    val () = put_r(c, la, ln, s1, e1)
    val () = arg_s(c, ".bats.sha256")
    val () = $A.free<byte>(pkg)
    val r = silent_out_of("env", c)
  in
    case+ r of
    | ~ran_not_started(_) => let
        val () = put_where(wrong, shown, sn, number)
        val () = put_s(wrong, "env could not be started\n")
      in $A.free<byte>(la) end
    | ~ran_end(status, oa, on) =>
      if status <> 0 then let
        val () = put_where(wrong, shown, sn, number)
        val () = put_r(wrong, la, ln, s0, e0)
        val () = put_c(wrong, 32)
        val () = put_r(wrong, la, ln, s1, e1)
        val () = put_s(wrong, " is not in the package repository at ")
        val () = put_r(wrong, pin, pn, 0, 12)
        val () = put_c(wrong, 10)
        val () = $A.free<byte>(oa)
      in $A.free<byte>(la) end
      else let
        val os = skip_space(oa, on, 0)
        val oe = word_end(oa, on, os)
        val () = put_mismatch(wrong, shown, sn, number, la, ln, s0, e0, s1, e1, s2, e2, pin, pn, oa, on, os, oe)
        val () = $A.free<byte>(oa)
      in $A.free<byte>(la) end
  end
end

fun judge_lock_lines {l:agz}{m:pos}{n:nat | n <= m}{ls:agz}{ms:pos}{sn:nat | sn <= ms}
  {lr:agz}{mr:pos}{rn:nat | rn <= mr}{lp:agz}{mp:pos}{pn:int | 12 <= pn; pn <= mp}{p:nat | p <= n} .<n - p>.
  (wrong: !$B.builder_v >> $B.builder_v, shown: !$A.arr(byte, ls, ms), sn: int sn, number: int,
   a: !$A.arr(byte, l, m), n: int n, p: int p,
   repo: !$A.arr(byte, lr, mr), rn: int rn, pin: !$A.arr(byte, lp, mp), pn: int pn): void = let
  val e = line_end(a, n, p)
  val () = judge_lock_line(wrong, shown, sn, number, a, n, p, e, repo, rn, pin, pn)
in
  if e >= n then () else judge_lock_lines(wrong, shown, sn, number + 1, a, n, e + 1, repo, rn, pin, pn)
end

(* The lock at <tree>/<shown> *)
fn judge_lock_file {l:agz}{m:pos}{n:nat | n <= m}{ls:agz}{ms:pos}{sn:nat | sn <= ms}
  {lr:agz}{mr:pos}{rn:nat | rn <= mr}{lp:agz}{mp:pos}{pn:int | 12 <= pn; pn <= mp}
  (wrong: !$B.builder_v >> $B.builder_v, tree: !$A.arr(byte, l, m), tn: int n, shown: !$A.arr(byte, ls, ms), sn: int sn,
   repo: !$A.arr(byte, lr, mr), rn: int rn, pin: !$A.arr(byte, lp, mp), pn: int pn): void = let
  var pb : $B.builder_v = $B.create()
  val () = put_a(pb, tree, tn)
  val () = put_c(pb, 47)
  val () = put_a(pb, shown, sn)
  val @(pa, pnn) = txt_of(pb)
  val r = read_file(pa, pnn)
  val () = $A.free<byte>(pa)
in
  case+ r of
  | ~small_ok(a, n) => let
      val () = judge_lock_lines(wrong, shown, sn, 1, a, n, 0, repo, rn, pin, pn)
    in $A.free<byte>(a) end
  | ~small_absent() => let
      val () = put_where(wrong, shown, sn, 0)
      val () = put_s(wrong, "the lock is not in the exported tree\n")
    in end
  | ~small_too_large() => let
      val () = put_where(wrong, shown, sn, 0)
      val () = put_s(wrong, "the lock is larger than 65536 bytes\n")
    in end
  | ~small_unreadable(_) => let
      val () = put_where(wrong, shown, sn, 0)
      val () = put_s(wrong, "the lock cannot be read")
      val () = put_c(wrong, 10)
    in end
  | ~small_changed() => let
      val () = put_where(wrong, shown, sn, 0)
      val () = put_s(wrong, "the lock changed while it was read")
      val () = put_c(wrong, 10)
    in end
end

fun judge_lock_files {l:agz}{m:pos}{n:nat | n <= m}{lo:agz}{mo:pos}{on:nat | on <= mo}
  {lr:agz}{mr:pos}{rn:nat | rn <= mr}{lp:agz}{mp:pos}{pn:int | 12 <= pn; pn <= mp}{p:nat | p <= on} .<on - p>.
  (wrong: !$B.builder_v >> $B.builder_v, tree: !$A.arr(byte, l, m), tn: int n, listing: !$A.arr(byte, lo, mo), on: int on, p: int p,
   repo: !$A.arr(byte, lr, mr), rn: int rn, pin: !$A.arr(byte, lp, mp), pn: int pn): void = let
  val e = line_end(listing, on, p)
  val is_lock = (if e - p < 9 then false
    else if ~text_is_here(has_text_at(listing, on, e - 9, "bats.lock")) then false
    else if e - 9 = p then true
    else byte_in(listing, on, e - 10) = 47): bool
  val () = (if is_lock then let
      val @(sa, sn) = txt_sub(listing, on, p, e)
      val () = judge_lock_file(wrong, tree, tn, sa, sn, repo, rn, pin, pn)
    in $A.free<byte>(sa) end else ())
in
  if e >= on then () else judge_lock_files(wrong, tree, tn, listing, on, e + 1, repo, rn, pin, pn)
end

fn lock_fix {lp:agz}{mp:pos}{pn:int | 12 <= pn; pn <= mp} (pin: !$A.arr(byte, lp, mp), pn: int pn): $B.builder_v = let
  var b : $B.builder_v = $B.create()
  val () = put_s(b, "relock against the pin: bats lock --repository <clone at ")
  val () = put_a(b, pin, pn)
  val () = put_s(b, "> in the directory of each lock named above")
in b end

(* The locks of the commit, listed by git and read from the exported tree, against the package repository at the pin *)
fn locks_of {l:agz}{m:pos}{n:nat | n <= m}{lc:agz}{mc:pos}{cn:nat | cn <= mc}{lp:agz}{mp:pos}{pn:int | 12 <= pn; pn <= mp}
  {lr:agz}{mr:pos}{rn:nat | rn <= mr}
  (tree: !$A.arr(byte, l, m), tn: int n, commit: !$A.arr(byte, lc, mc), cn: int cn,
   pin: !$A.arr(byte, lp, mp), pn: int pn, repo: !$A.arr(byte, lr, mr), rn: int rn): verdict = let
  var have : $B.builder_v = $B.create()
  val () = put_foreign_git(have, repo, rn)
  val () = arg_s(have, "cat-file")
  val () = arg_s(have, "-e")
  val () = put_a(have, pin, pn)
  val () = arg_s(have, "^{commit}")
in
  if ~silent_ok("env", have) then let
    var what : $B.builder_v = $B.create()
    val () = put_a(what, repo, rn)
    val () = put_s(what, " does not have the commit ")
    val () = put_a(what, pin, pn)
    val () = put_s(what, " of .github/repository-version")
    var remedy : $B.builder_v = $B.create()
    val () = put_s(remedy, "git -C ")
    val () = put_a(remedy, repo, rn)
    val () = put_s(remedy, " fetch origin ")
    val () = put_a(remedy, pin, pn)
    val () = put_s(remedy, " (BATS_REPOSITORY comes from ~/quire.env: qsweep push reads it, or use `uvx --from \"python-dotenv[cli]==1.2.3\" dotenv -f ~/quire.env run -- git push`)")
  in failed_of(2, "locks", what, remedy) end
  else let
    var c : $B.builder_v = $B.create()
    val () = arg_s(c, "git")
    val () = arg_s(c, "ls-tree")
    val () = arg_s(c, "-r")
    val () = arg_s(c, "--name-only")
    val () = arg_a(c, commit, cn)
  in
    case+ out_of("git", c) of
    | ~ran_not_started(_) => let
        var b : $B.builder_v = $B.create()
        val () = put_s(b, "git could not be started")
      in not_run_of(b) end
    | ~ran_end(status, oa, on) =>
      if status <> 0 then let
        val () = $A.free<byte>(oa)
        var b : $B.builder_v = $B.create()
        val () = put_s(b, "git ls-tree failed")
      in not_run_of(b) end
      else if on >= 524288 then let
        val () = $A.free<byte>(oa)
        var b : $B.builder_v = $B.create()
        val () = put_s(b, "the list of locks is longer than 524288 bytes")
      in not_run_of(b) end
      else let
        var wrong : $B.builder_v = $B.create()
        val () = judge_lock_files(wrong, tree, tn, oa, on, 0, repo, rn, pin, pn)
        val () = $A.free<byte>(oa)
        val @(wa, wn) = txt_of(wrong)
      in
        if wn <= 0 then let
          val () = $A.free<byte>(wa)
        in passed() end
        else failed(2, "locks", @(wa, wn), txt_of(lock_fix(pin, pn)))
      end
  end
end

fn check_locks {l:agz}{m:pos}{n:nat | n <= m}{lc:agz}{mc:pos}{cn:nat | cn <= mc}{lp:agz}{mp:pos}{pn:int | 12 <= pn; pn <= mp}
  (tree: !$A.arr(byte, l, m), tn: int n, commit: !$A.arr(byte, lc, mc), cn: int cn,
   pin: !$A.arr(byte, lp, mp), pn: int pn): verdict =
  case+ env_of("BATS_REPOSITORY") of
  | ~env_unset() => let
      var what : $B.builder_v = $B.create()
      val () = put_s(what, "BATS_REPOSITORY is not set, so the package repository at the pin cannot be read")
      var remedy : $B.builder_v = $B.create()
      val () = put_s(remedy, "clone bats-lang/repository-prototype and set BATS_REPOSITORY to it in the env file (~/quire.env, which qsweep push reads, or `uvx --from \"python-dotenv[cli]==1.2.3\" dotenv -f ~/quire.env run -- git push`); CI is at ")
      val () = put_a(remedy, pin, pn)
    in failed_of(2, "locks", what, remedy) end
  | ~env_set(ra, rn) =>
    if rn <= 0 then let
      val () = $A.free<byte>(ra)
      var what : $B.builder_v = $B.create()
      val () = put_s(what, "BATS_REPOSITORY is not set, so the package repository at the pin cannot be read")
      var remedy : $B.builder_v = $B.create()
      val () = put_s(remedy, "clone bats-lang/repository-prototype and set BATS_REPOSITORY to it in the env file (~/quire.env, which qsweep push reads, or `uvx --from \"python-dotenv[cli]==1.2.3\" dotenv -f ~/quire.env run -- git push`); CI is at ")
      val () = put_a(remedy, pin, pn)
    in failed_of(2, "locks", what, remedy) end
    else let
      val v = locks_of(tree, tn, commit, cn, pin, pn, ra, rn)
      val () = $A.free<byte>(ra)
    in v end

(* ============================================================
   Check 3: compiler
   ============================================================ *)

fn recipe (): $B.builder_v = let
  var b : $B.builder_v = $B.create()
  val () = put_s(b, "in a checkout of bats at the pin: make -C bootstrap/c release/bats, then write `printf \"%s %s\\n\" \"$(git rev-parse HEAD)\" \"$(sha256sum release/bats | cut -d\" \" -f1)\" > release/bats.pin` beside the binary, and put that directory first on PATH (once for each compiler a worker already has)")
in b end

datavtype found =
  | found_at of (txt)
  | found_none of ()

(* The first directory of the PATH a[p, n) that holds an executable `bats`, as the path of the file *)
fun find_bats {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p): found = let
  fun colon {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
    (a: !$A.arr(byte, l, m), n: int n, p: int p): [e:nat | p <= e; e <= n] int e =
    if p >= n then p
    else if byte_in(a, n, p) = 58 then p
    else colon(a, n, p + 1)
  val e = colon(a, n, p)
  var b : $B.builder_v = $B.create()
  val () = (if e <= p then put_s(b, ".") else put_r(b, a, n, p, e))
  val () = put_s(b, "/bats")
  val @(ca, cn) = txt_of(b)
  val mode = (if cn > 0 then mode_at(ca, cn) else ~1): int
  val executable = (if mode >= 0 then $AR.band_int_int(mode, 73) <> 0 else false): bool
in
  if executable then found_at(@(ca, cn))
  else let
    val () = $A.free<byte>(ca)
  in
    if e >= n then found_none() else find_bats(a, n, e + 1)
  end
end

fun last_slash {l:agz}{m:pos}{n:nat | n <= m}{i:nat | i <= n}{b:int | ~1 <= b; b < n} .<n - i>.
  (a: !$A.arr(byte, l, m), n: int n, i: int i, best: int b): [s:int | ~1 <= s; s < n] int s =
  if i >= n then best
  else if byte_in(a, n, i) = 47 then last_slash(a, n, i + 1, i)
  else last_slash(a, n, i + 1, best)

(* The `bats` found at path[0, fn), real path as realpath gives it: its record, its digest and the pin *)
fn judge_compiler {l:agz}{m:pos | m <= 524288}{n:nat | n <= m}{lp:agz}{mp:pos}{pn:int | 12 <= pn; pn <= mp}
  (found: !$A.arr(byte, l, m), fnn: int n, pin: !$A.arr(byte, lp, mp), pn: int pn): verdict = let
  val slash = last_slash(found, fnn, 0, ~1)
  var rb : $B.builder_v = $B.create()
  val () = put_r(rb, found, fnn, 0, slash + 1)
  val () = put_s(rb, "bats.pin")
  val @(ra, rn) = txt_of(rb)
  val r = read_file(ra, rn)
in
  case+ r of
  | ~small_absent() => let
      val () = $A.free<byte>(ra)
      var what : $B.builder_v = $B.create()
      val () = put_a(what, found, fnn)
      val () = put_s(what, " has no bats.pin beside it, so its commit is unknown")
    in failed_of(3, "compiler", what, recipe()) end
  | ~small_too_large() => let
      val () = $A.free<byte>(ra)
      var b : $B.builder_v = $B.create()
      val () = put_s(b, "bats.pin is larger than 65536 bytes")
    in not_run_of(b) end
  | ~small_unreadable(_) => let
      val () = $A.free<byte>(ra)
      var b : $B.builder_v = $B.create()
      val () = put_s(b, "bats.pin cannot be read")
    in not_run_of(b) end
  | ~small_changed() => let
      val () = $A.free<byte>(ra)
      var b : $B.builder_v = $B.create()
      val () = put_s(b, "bats.pin changed while it was read")
    in not_run_of(b) end
  | ~small_ok(a, n) =>
    if count_words(a, n, 0) <> 2 then let
      var what : $B.builder_v = $B.create()
      val () = put_a(what, ra, rn)
      val () = put_s(what, " is not \"<commit> <sha256>\"")
      val () = $A.free<byte>(ra)
      val () = $A.free<byte>(a)
    in failed_of(3, "compiler", what, recipe()) end
    else let
      val s0 = word_start(a, n, 0, 0)
      val e0 = word_end(a, n, s0)
      val s1 = word_start(a, n, e0, 0)
      val e1 = word_end(a, n, s1)
    in
      case+ digest_file(found, fnn) of
      | ~digest_none() => let
          val () = $A.free<byte>(ra)
          val () = $A.free<byte>(a)
          var b : $B.builder_v = $B.create()
          val () = put_a(b, found, fnn)
          val () = put_s(b, " cannot be read")
        in not_run_of(b) end
      | ~digest_of(d) =>
        if ~span_eq(d, 64, 0, 64, a, n, s1, e1) then let
          var what : $B.builder_v = $B.create()
          val () = put_a(what, found, fnn)
          val () = put_s(what, " has sha256 ")
          val () = put_r(what, d, 64, 0, 16)
          val () = put_s(what, "..")
          val () = put_s(what, ", ")
          val () = put_a(what, ra, rn)
          val () = put_s(what, " records ")
          val () = put_r(what, a, n, s1, span_head(s1, e1, 16))
          val () = put_s(what, "..: another binary")
          val () = $A.free<byte>(d)
          val () = $A.free<byte>(ra)
          val () = $A.free<byte>(a)
        in failed_of(3, "compiler", what, recipe()) end
        else if ~span_eq(a, n, s0, e0, pin, pn, 0, pn) then let
          var what : $B.builder_v = $B.create()
          val () = put_a(what, found, fnn)
          val () = put_s(what, " is built from ")
          val () = put_r(what, a, n, s0, span_head(s0, e0, 12))
          val () = put_s(what, ", .github/bats-version is ")
          val () = put_r(what, pin, pn, 0, 12)
          val () = $A.free<byte>(d)
          val () = $A.free<byte>(ra)
          val () = $A.free<byte>(a)
        in failed_of(3, "compiler", what, recipe()) end
        else let
          val () = $A.free<byte>(d)
          val () = $A.free<byte>(ra)
          val () = $A.free<byte>(a)
        in passed() end
    end
end

fn check_compiler {lp:agz}{mp:pos}{pn:int | 12 <= pn; pn <= mp} (pin: !$A.arr(byte, lp, mp), pn: int pn): verdict =
  case+ env_of("PATH") of
  | ~env_unset() => let
      var what : $B.builder_v = $B.create()
      val () = put_s(what, "there is no bats on PATH")
    in failed_of(3, "compiler", what, recipe()) end
  | ~env_set(pa, pnn) =>
    case+ find_bats(pa, pnn, 0) of
    | ~found_none() => let
        val () = $A.free<byte>(pa)
        var what : $B.builder_v = $B.create()
        val () = put_s(what, "there is no bats on PATH")
      in failed_of(3, "compiler", what, recipe()) end
    | ~found_at(cand) => let
        val @(ca, cn) = cand
        val () = $A.free<byte>(pa)
        var c : $B.builder_v = $B.create()
        val () = arg_s(c, "realpath")
        val () = arg_a(c, ca, cn)
        val () = $A.free<byte>(ca)
      in
        case+ out_of("realpath", c) of
        | ~ran_not_started(_) => let
            var b : $B.builder_v = $B.create()
            val () = put_s(b, "realpath could not be started")
          in not_run_of(b) end
        | ~ran_end(status, oa, on) =>
          if status <> 0 then let
            val () = $A.free<byte>(oa)
            var b : $B.builder_v = $B.create()
            val () = put_s(b, "realpath failed")
          in not_run_of(b) end
          else let
            val @(fa, fnn) = txt_strip(oa, on)
            val () = $A.free<byte>(oa)
            val v = judge_compiler(fa, fnn, pin, pn)
            val () = $A.free<byte>(fa)
          in v end
      end

(* ============================================================
   Check 4: memory
   ============================================================ *)

fn memory_fix (): $B.builder_v = let
  var b : $B.builder_v = $B.create()
  val () = put_s(b, "add BATS_PATSOPT_MEM_MB=4096 to ~/quire.env (qsweep push reads it, or push with `uvx --from \"python-dotenv[cli]==1.2.3\" dotenv -f ~/quire.env run -- git push`); a patsopt that needs more fails there, as in CI")
in b end

fn check_memory (): verdict =
  case+ env_of("BATS_PATSOPT_MEM_MB") of
  | ~env_unset() => let
      var what : $B.builder_v = $B.create()
      val () = put_s(what, "BATS_PATSOPT_MEM_MB is unset, CI runs with 4096")
    in failed_of(4, "memory", what, memory_fix()) end
  | ~env_set(a, n) =>
    if txt_is(a, n, "4096") then let
      val () = $A.free<byte>(a)
    in passed() end
    else let
      var what : $B.builder_v = $B.create()
      val () = put_s(what, "BATS_PATSOPT_MEM_MB is '")
      val () = put_a(what, a, n)
      val () = put_s(what, "', CI runs with 4096")
      val () = $A.free<byte>(a)
    in failed_of(4, "memory", what, memory_fix()) end

(* ============================================================
   One commit: its tree exported, the four checks in order
   ============================================================ *)

fn after_pins {l:agz}{m:pos}{n:nat | n <= m}{lc:agz}{mc:pos}{cn:nat | cn <= mc}{lp:agz}{mp:pos}{pn:int | 12 <= pn; pn <= mp}
  (tree: !$A.arr(byte, l, m), tn: int n, commit: !$A.arr(byte, lc, mc), cn: int cn, pin: !$A.arr(byte, lp, mp), pn: int pn): verdict =
  case+ check_locks(tree, tn, commit, cn, pin, pn) of
  | ~passed() => (case+ read_pin(tree, tn, "bats-version") of
      | ~pin_bad(v) => v
      | ~pin_ok(ca, cnn) => let
          val v = check_compiler(ca, cnn)
          val () = $A.free<byte>(ca)
        in
          case+ v of
          | ~passed() => check_memory()
          | v2 => v2
        end)
  | v => v

fn checks {l:agz}{m:pos}{n:nat | n <= m}{lc:agz}{mc:pos}{cn:nat | cn <= mc}{lg:agz}{mg:pos}{gn:nat | gn <= mg}
  (tree: !$A.arr(byte, l, m), tn: int n, commit: !$A.arr(byte, lc, mc), cn: int cn, tool: !$A.arr(byte, lg, mg), tooln: int gn): verdict =
  case+ check_groups(tree, tn, tool, tooln) of
  | ~passed() => (case+ read_pin(tree, tn, "repository-version") of
      | ~pin_bad(v) => v
      | ~pin_ok(pa, pnn) => let
          val v = after_pins(tree, tn, commit, cn, pa, pnn)
          val () = $A.free<byte>(pa)
        in v end)
  | v => v

fn export_failed {sn:nat}{lc:agz}{mc:pos}{cn:nat | cn <= mc} (what: string sn, commit: !$A.arr(byte, lc, mc), cn: int cn): verdict = let
  var b : $B.builder_v = $B.create()
  val () = put_s(b, what)
  val () = put_a(b, commit, cn)
in not_run_of(b) end

fn in_tree {lt:agz}{mt:pos}{tn:nat | tn <= mt}{lc:agz}{mc:pos}{cn:nat | cn <= mc}{lg:agz}{mg:pos}{gn:nat | gn <= mg}
  (tmp: !$A.arr(byte, lt, mt), tmpn: int tn, commit: !$A.arr(byte, lc, mc), cn: int cn, tool: !$A.arr(byte, lg, mg), tooln: int gn): verdict = let
  val @(ta, tnn) = txt_cat_s(tmp, tmpn, "/tree")
  var mk : $B.builder_v = $B.create()
  val () = arg_s(mk, "mkdir")
  val () = arg_a(mk, ta, tnn)
  val made = quiet_ok("mkdir", mk)
in
  if ~made then let
    val () = $A.free<byte>(ta)
  in export_failed("mkdir of the tree of ", commit, cn) end
  else let
    val @(tar, tarn) = txt_cat_s(tmp, tmpn, "/tree.tar")
    var ar : $B.builder_v = $B.create()
    val () = arg_s(ar, "git")
    val () = arg_s(ar, "archive")
    val () = arg_s(ar, "--format=tar")
    val () = arg_s(ar, "-o")
    val () = arg_a(ar, tar, tarn)
    val () = arg_a(ar, commit, cn)
  in
    if ~quiet_ok("git", ar) then let
      val () = $A.free<byte>(ta)
      val () = $A.free<byte>(tar)
    in export_failed("git archive of ", commit, cn) end
    else let
      var un : $B.builder_v = $B.create()
      val () = arg_s(un, "tar")
      val () = arg_s(un, "-x")
      val () = arg_s(un, "-f")
      val () = arg_a(un, tar, tarn)
      val () = arg_s(un, "-C")
      val () = arg_a(un, ta, tnn)
      val () = $A.free<byte>(tar)
    in
      if ~quiet_ok("tar", un) then let
        val () = $A.free<byte>(ta)
      in export_failed("tar of the archive of ", commit, cn) end
      else let
        val v = checks(ta, tnn, commit, cn, tool, tooln)
        val () = $A.free<byte>(ta)
      in v end
    end
  end
end

fn run_commit {lc:agz}{mc:pos}{cn:nat | cn <= mc}{lg:agz}{mg:pos}{gn:nat | gn <= mg} (commit: !$A.arr(byte, lc, mc), cn: int cn, tool: !$A.arr(byte, lg, mg), tooln: int gn): verdict = let
  var mt : $B.builder_v = $B.create()
  val () = arg_s(mt, "mktemp")
  val () = arg_s(mt, "-d")
in
  case+ out_of("mktemp", mt) of
  | ~ran_not_started(_) => let
      var b : $B.builder_v = $B.create()
      val () = put_s(b, "mktemp could not be started")
    in not_run_of(b) end
  | ~ran_end(status, oa, on) =>
    if status <> 0 then let
      val () = $A.free<byte>(oa)
      var b : $B.builder_v = $B.create()
      val () = put_s(b, "mktemp -d failed")
    in not_run_of(b) end
    else let
      val @(ta, tn) = txt_strip(oa, on)
      val () = $A.free<byte>(oa)
      val v = in_tree(ta, tn, commit, cn, tool, tooln)
      var rm : $B.builder_v = $B.create()
      val () = arg_s(rm, "rm")
      val () = arg_s(rm, "-rf")
      val () = arg_a(rm, ta, tn)
      val _ = quiet_ok("rm", rm)
      val () = $A.free<byte>(ta)
    in v end
end

(* ============================================================
   The pushed commits and the verdict
   ============================================================ *)

fn say (v: verdict): void =
  case+ v of
  | ~passed() => ()
  | ~failed(number, name, what, remedy) => let
      val @(wa, wn) = what
      val @(fa, fnn) = remedy
      val () = prerr! ("pre-push: check ", number, " (", name, ") failed:")
      val () = prerr_newline()
      val () = prerr_txt(wa, wn)
      val () = prerr_newline()
      val () = prerr! ("fix: ")
      val () = prerr_txt(fa, fnn)
      val () = prerr_newline()
      val () = $A.free<byte>(wa)
    in $A.free<byte>(fa) end
  | ~not_run(what) => let
      val @(wa, wn) = what
      val () = prerr! ("pre-push: the checks could not run: ")
      val () = prerr_txt(wa, wn)
      val () = prerr_newline()
    in $A.free<byte>(wa) end

(* The program ends with status 1, the prelude's exit_void (as bats's fixture_shards) *)
fn end_with_one (): void = exit_void(1)

(* Whether the line acc[ls, le) of acc[0, n) is the commit c[0, k) *)
fun has_commit {l:agz}{m:pos}{n:nat | n <= m}{lc:agz}{mc:pos}{k:nat | k <= mc}{p:nat | p <= n} .<n - p>.
  (acc: !$A.arr(byte, l, m), n: int n, p: int p, c: !$A.arr(byte, lc, mc), k: int k): bool = let
  val e = line_end(acc, n, p)
in
  if span_eq(acc, n, p, e, c, k, 0, k) then true
  else if e >= n then false
  else has_commit(acc, n, e + 1, c, k)
end

(* The commits of the lines of the input in[p, n) that are no deletion, each once, one to a line, added to the text `acc` *)
fun collect {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (acc: txt, input: !$A.arr(byte, l, m), n: int n, p: int p): txt = let
  val e = line_end(input, n, p)
  val @(la, ln) = txt_sub(input, n, p, e)
  val @(aa, an) = acc
  val next = (if count_words(la, ln, 0) = 4 then let
      val s1 = word_start(la, ln, 0, 1)
      val e1 = word_end(la, ln, s1)
      val @(ca, cn) = txt_sub(la, ln, s1, e1)
      val zero = txt_is(ca, cn, "0000000000000000000000000000000000000000")
      val seen = (if cn <= 0 then true else if an <= 0 then false else has_commit(aa, an, 0, ca, cn)): bool
    in
      if zero then let
          val () = $A.free<byte>(ca)
        in @(aa, an) end
      else if seen then let
          val () = $A.free<byte>(ca)
        in @(aa, an) end
      else let
          var b : $B.builder_v = $B.create()
          val () = put_a(b, aa, an)
          val () = put_a(b, ca, cn)
          val () = put_c(b, 10)
          val () = $A.free<byte>(ca)
          val () = $A.free<byte>(aa)
        in txt_of(b) end
    end else @(aa, an)): txt
  val () = $A.free<byte>(la)
in
  if e >= n then next else collect(next, input, n, e + 1)
end

(* Each commit of the lines of c[p, n), the first failure said; the number of commits checked *)
fun run_each {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}{lg:agz}{mg:pos}{gn:nat | gn <= mg} .<n - p>.
  (c: !$A.arr(byte, l, m), n: int n, p: int p, tool: !$A.arr(byte, lg, mg), tooln: int gn): bool = let
  val e = line_end(c, n, p)
in
  if e <= p then (if e >= n then true else run_each(c, n, e + 1, tool, tooln))
  else let
    val @(ca, cn) = txt_sub(c, n, p, e)
    val v = run_commit(ca, cn, tool, tooln)
    val () = $A.free<byte>(ca)
  in
    case+ v of
    | ~passed() => (if e >= n then true else run_each(c, n, e + 1, tool, tooln))
    | v2 => let
        val () = say(v2)
      in false end
  end
end

fun count_lines {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p, seen: int): int =
  if p >= n then seen
  else let
    val e = line_end(a, n, p)
  in
    if e >= n then seen + 1 else count_lines(a, n, e + 1, seen + 1)
  end

(* The first argument is the top of the work tree (`bats run` runs the program in the directory of its project, so the hook names the
   tree): the program works there, as every command of the checks reads the repository from the current directory *)
fn enter_tree {l:agz}{n:nat | n <= 4096} (args: !$A.arr(byte, l, 4096), n: int n): void =
  if n >= 4096 then ()
  else let
    val s = arg_start(args, n, 0, 1)
  in
    if s >= n then ()
    else let
      val e = arg_end(args, n, s)
      val @(root, rn) = arg_copy(args, n, s, e)
      val _ = (if rn > 0 then chdir_at(root, rn) else false): bool
    in $A.free<byte>(root) end
  end

(* The last slash of a[0, p), or -1 *)
fun last_slash {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<p>. (a: !$A.arr(byte, l, m), n: int n, p: int p): [s:int | ~1 <= s; s < p] int s =
  if p <= 0 then ~1 else if byte_in(a, n, p - 1) = 47 then p - 1 else last_slash(a, n, p - 1)

(* The groups command (check 1) is the bin beside this program in its package (quire#919): the directory of argv[0] as realpath
   gives it, read before the program enters the tree; `ci_groups` on PATH when realpath cannot say *)
fn tool_of {l:agz}{n:nat | n <= 4096} (args: !$A.arr(byte, l, 4096), n: int n): txt = let
  val e = arg_end(args, n, 0)
  var c : $B.builder_v = $B.create()
  val () = arg_s(c, "realpath")
  val () = put_r(c, args, n, 0, e)
  val () = put_c(c, 0)
in
  case+ out_of("realpath", c) of
  | ~ran_not_started(_) => txt_of_s("ci_groups")
  | ~ran_end(status, oa, on) =>
    if status <> 0 then let val () = $A.free<byte>(oa) in txt_of_s("ci_groups") end
    else let
      val @(ra, rn) = txt_strip(oa, on)
      val () = $A.free<byte>(oa)
      val k = last_slash(ra, rn, rn)
    in
      if k < 0 then let val () = $A.free<byte>(ra) in txt_of_s("ci_groups") end
      else let
        var b : $B.builder_v = $B.create()
        val () = put_r(b, ra, rn, 0, k + 1)
        val () = put_s(b, "ci_groups")
        val () = $A.free<byte>(ra)
      in txt_of(b) end
    end
end

fn enter_main {l:agz} (args: $A.arr(byte, l, 4096)): txt = let
  val tool = (case+ $E.args_read(args, 4096) of
    | ~$R.none() => txt_of_s("ci_groups")
    | ~$R.some(n) => let
        val t = tool_of(args, n)
        val () = enter_tree(args, n)
      in t end): txt
  val () = $A.free<byte>(args)
in tool end

implement main0 () = let
  val @(tool, tooln) = enter_main($A.alloc<byte>(4096))
  val @(ia, inn) = slurp_stdin()
in
  if inn >= 524288 then let
    val () = $A.free<byte>(ia)
    val () = $A.free<byte>(tool)
    var b : $B.builder_v = $B.create()
    val () = put_s(b, "standard input is longer than 524288 bytes")
    val () = say(not_run_of(b))
  in end_with_one() end
  else let
    val @(ca, cn) = collect(txt_of_s(""), ia, inn, 0)
    val () = $A.free<byte>(ia)
    val ok = run_each(ca, cn, 0, tool, tooln)
    val commits = count_lines(ca, cn, 0, 0)
    val () = $A.free<byte>(ca)
    val () = $A.free<byte>(tool)
  in
    if ok then (if commits > 0 then let
      val () = prerr! ("pre-push: groups, locks, compiler and memory ok for ", commits, " commit(s)")
    in prerr_newline() end else ())
    else end_with_one()
  end
end
