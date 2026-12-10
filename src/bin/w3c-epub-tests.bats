#target native
(* w3c-epub-tests: writes reports/quire.json and reports/quire-w3c-epub-tests.md
   (quire#419; the Python script of quire#924 replaced).

   w3c-epub-tests report <clone of w3c/epub-tests> <the commit it is at, 40 hex digits>
   w3c-epub-tests compare <survey directory of one project> <survey directory of the other> (quire#827)

   Run at the root of quire. The verdicts and the decisions (what the surveys of
   scripts/w3c-epub-tests-survey.mjs, -probe.mjs and -narration.mjs and the tests of
   e2e/w3c-epub-tests.spec.js show) are the data file reports/w3c-epub-tests-verdicts.tsv, one line each:
   `verdict<TAB>id<TAB>T, F or N<TAB>why` and `decision<TAB>id<TAB>text`. The clone gives each test's level
   (its package's belongs-to-collection) and the other reading systems' answers (epub33/reports and reports).
   The commit given must be the one the clone's .git names (src/w3c_commit.bats); any other is refused, so a
   report names only the commit its suite was run at. A failure is written to the standard error with what to
   do next, and the program exits 1 (2 for a command line it does not take).

   Keyword: w3c report bounds. Each bound is in the types; a run that passes one stops and says which:
   * the arguments: 4096 bytes together;
   * a file read whole: 524288 bytes (a longer one is never cut);
   * a clone: 1024 tests, their names 524288 bytes together; a name put into a path (a test's, a branch's):
     1100 bytes; a package document's path, as a container.xml names it: 1000 bytes;
   * a survey: 64 chapters, and 524288 bytes of what is kept of it to compare.
   These follow from the ones above and never stop a run: a directory entry's name is under 1024 bytes
   (ENTRY_NAME_MAX of the file package, the largest name of the hosts), and a directory's path, made from the
   arguments, is under 50000 bytes, and a path made in it under 100000. *)

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use builder as B
#use env as E
#use file as F
#use json as J
#use result as R
#use xml-tree as X

staload "w3c_commit.sats"

(* ============================================================
   Bytes
   ============================================================ *)

fn _byte {l:agz}{n:pos}{i:nat | i < n} (b: !$A.borrow(byte, l, n), i: int i): int =
  byte2int0($A.read<byte>(b, i))

fun _find_byte {l:agz}{n:pos}{k:nat | k <= n}{i:nat | i <= k} .<k - i>.
  (b: !$A.borrow(byte, l, n), k: int k, i: int i, stop: int): [j:nat | i <= j; j <= k] int j =
  if i >= k then i
  else if _byte(b, i) = stop then i
  else _find_byte(b, k, i + 1, stop)

fun _literal_from {l:agz}{n:pos}{k:nat | k <= n}{i:nat | i <= k}{literal_len:nat}{m:nat | m <= literal_len} .<literal_len - m>.
  (b: !$A.borrow(byte, l, n), k: int k, i: int i, literal: string literal_len, literal_len: int literal_len, m: int m): bool =
  if m >= literal_len then true
  else if i >= k then false
  else if _byte(b, i) = char2int0(string_get_at(literal, m)) then _literal_from(b, k, i + 1, literal, literal_len, m + 1)
  else false

(* Whether b[i, k) begins with the literal *)
fn _literal_at {l:agz}{n:pos}{k:nat | k <= n}{i:nat | i <= k}{literal_len:nat}
  (b: !$A.borrow(byte, l, n), k: int k, i: int i, literal: string literal_len): bool =
  _literal_from(b, k, i, literal, g1u2i(string1_length(literal)), 0)

(* Whether b[i, k) is exactly the literal *)
fn _range_is {l:agz}{n:pos}{k:nat | k <= n}{i:nat | i <= k}{literal_len:nat}
  (b: !$A.borrow(byte, l, n), i: int i, k: int k, literal: string literal_len): bool =
  if k - i = g1u2i(string1_length(literal)) then _literal_from(b, k, i, literal, g1u2i(string1_length(literal)), 0) else false

(* Whether b[i, k) holds the literal anywhere *)
fun _range_has {l:agz}{n:pos}{k:nat | k <= n}{i:nat | i <= k}{literal_len:nat} .<k - i>.
  (b: !$A.borrow(byte, l, n), k: int k, i: int i, literal: string literal_len): bool =
  if i >= k then false
  else if _literal_from(b, k, i, literal, g1u2i(string1_length(literal)), 0) then true
  else _range_has(b, k, i + 1, literal)

fun _range_eq {l,other_loc:agz}{n,other_size:pos}{i,k:nat | i <= k; k <= n}{j:nat | j + (k - i) <= other_size} .<k - i>.
  (left: !$A.borrow(byte, l, n), i: int i, k: int k,
   right: !$A.borrow(byte, other_loc, other_size), j: int j): bool =
  if i >= k then true
  else if _byte(left, i) = _byte(right, j) then _range_eq(left, i + 1, k, right, j + 1)
  else false

fn _lower (c: int): int =
  if c >= char2int0('A') && c <= char2int0('Z') then c - char2int0('A') + char2int0('a') else c

(* b[i, k) is the literal, whatever the case of b *)
fun _lower_from {l:agz}{n:pos}{k:nat | k <= n}{i:nat | i <= k}{literal_len:nat}{m:nat | m <= literal_len} .<literal_len - m>.
  (b: !$A.borrow(byte, l, n), k: int k, i: int i, literal: string literal_len, literal_len: int literal_len, m: int m): bool =
  if m >= literal_len then i = k
  else if i >= k then false
  else if _lower(_byte(b, i)) = char2int0(string_get_at(literal, m)) then _lower_from(b, k, i + 1, literal, literal_len, m + 1)
  else false

fn _is_space (c: int): bool =
  c = char2int0(' ') || c = char2int0('\t') || c = char2int0('\n') || c = char2int0('\r')

fun _trim_front {l:agz}{n:pos}{k:nat | k <= n}{i:nat | i <= k} .<k - i>.
  (b: !$A.borrow(byte, l, n), k: int k, i: int i): [j:nat | i <= j; j <= k] int j =
  if i >= k then i else if _is_space(_byte(b, i)) then _trim_front(b, k, i + 1) else i

fun _trim_back {l:agz}{n:pos}{k:nat | k <= n}{i:nat | i <= k} .<k - i>.
  (b: !$A.borrow(byte, l, n), k: int k, i: int i): [j:nat | i <= j; j <= k] int j =
  if k <= i then k else if _is_space(_byte(b, k - 1)) then _trim_back(b, k - 1, i) else k

fn _print_range {l:agz}{n:pos}{i,k:nat | i <= k; k <= n} (b: !$A.borrow(byte, l, n), i: int i, k: int k): void = let
  fun loop {l:agz}{n:pos}{i,k:nat | i <= k; k <= n} .<k - i>. (b: !$A.borrow(byte, l, n), i: int i, k: int k): void =
    if i >= k then ()
    else let val () = print_char(int2char0(_byte(b, i))) in loop(b, i + 1, k) end
in loop(b, i, k) end

fn _prerr_range {l:agz}{n:pos}{i,k:nat | i <= k; k <= n} (b: !$A.borrow(byte, l, n), i: int i, k: int k): void = let
  fun loop {l:agz}{n:pos}{i,k:nat | i <= k; k <= n} .<k - i>. (b: !$A.borrow(byte, l, n), i: int i, k: int k): void =
    if i >= k then ()
    else let val () = prerr_char(int2char0(_byte(b, i))) in loop(b, i + 1, k) end
in loop(b, i, k) end

(* ============================================================
   Failures (keyword: w3c report failures): each is said on the standard error, in its own words and with
   what to do next, and the run stops with exit 1
   ============================================================ *)

(* A failure that is not about one file *)
datatype failure =
  | ArgumentsUnreadable               (* the system did not give the arguments *)
  | ArgumentsTooLong                  (* more than 4096 bytes *)
  | CommitArgumentNotText                     (* the commit argument is not 40 lower-case hexadecimal digits *)
  | CommitNotTheClones                     (* the clone is at another commit *)
  | CloneHeadUnknown                       (* .git/HEAD names neither a commit nor a branch *)
  | BranchNameTooLong                 (* the branch HEAD names is more than 1100 bytes *)
  | BranchNotFound                    (* neither .git/<branch> nor .git/packed-refs holds the branch *)
  | BranchHoldsNoCommit               (* .git/<branch> is not a commit and a line end *)
  | TestSymlink                       (* an entry of the tests directory is a symlink *)
  | TooManyTests                      (* more than 1024 *)
  | NamesTooLong                      (* the names of the tests are more than 524288 bytes together *)
  | TestNameTooLong                   (* a test's name is more than 1100 bytes *)
  | NoRootfile                        (* a container.xml names no package document *)
  | PackagePathTooLong                (* a container.xml names a package document of more than 1000 bytes *)
  | UnknownLevel                      (* a level none of must, should, may and deprecated *)
  | TestWithoutVerdict                         (* a test of the clone has no verdict line *)
  | VerdictForNoTest                  (* a verdict line names no test of the clone *)
  | VerdictCodeUnknown                (* a verdict's code is not T, F or N *)
  | VerdictLineShort                  (* a verdict line ends after the id *)
  | SurveyNotJson                     (* a survey file is not JSON *)
  | SurveyNotObject                   (* a survey file is JSON but not an object *)
  | SurveyTooManyChapters             (* more than 64 *)
  | SurveyViewTooLarge                (* what is kept of a survey is more than 524288 bytes *)

fn _failure_words (failure: failure): string =
  case+ failure of
  | ArgumentsUnreadable() => "the system did not give the program its arguments"
  | ArgumentsTooLong() => "the arguments are more than 4096 bytes together"
  | CommitArgumentNotText() => "the commit is not 40 lower-case hexadecimal digits"
  | CommitNotTheClones() => "the clone is not at the commit given"
  | CloneHeadUnknown() => "the clone's .git/HEAD names neither a commit nor a branch"
  | BranchNameTooLong() => "the branch the clone's .git/HEAD names is more than 1100 bytes"
  | BranchNotFound() => "the branch the clone's .git/HEAD names is in neither .git/<branch> nor .git/packed-refs"
  | BranchHoldsNoCommit() => "the clone's branch file holds no commit"
  | TestSymlink() => "an entry of the clone's tests directory is a symlink, which this program does not follow"
  | TooManyTests() => "the clone has more than 1024 tests"
  | NamesTooLong() => "the names of the clone's tests are more than 524288 bytes together"
  | TestNameTooLong() => "a test's name is more than 1100 bytes"
  | NoRootfile() => "the container.xml of a test names no package document"
  | PackagePathTooLong() => "the container.xml of a test names a package document path of more than 1000 bytes"
  | UnknownLevel() => "the level of a test is none of must, should, may and deprecated"
  | TestWithoutVerdict() => "a test of the clone has no verdict in reports/w3c-epub-tests-verdicts.tsv"
  | VerdictForNoTest() => "a verdict of reports/w3c-epub-tests-verdicts.tsv names no test of the clone"
  | VerdictCodeUnknown() => "a verdict's code is neither T, F nor N"
  | VerdictLineShort() => "a verdict line has no code and why after its id"
  | SurveyNotJson() => "a survey file is not JSON"
  | SurveyNotObject() => "a survey file is JSON but not an object"
  | SurveyTooManyChapters() => "a survey has more than 64 chapters"
  | SurveyViewTooLarge() => "what is kept of a survey to compare is more than 524288 bytes"

fn _failure_next (failure: failure): string =
  case+ failure of
  | ArgumentsUnreadable() => "run it again from a shell; on Linux /proc/self/cmdline must be readable"
  | ArgumentsTooLong() => "give shorter paths, such as paths relative to the root of quire"
  | CommitArgumentNotText() => "give the full commit, as `git -C <clone> rev-parse HEAD` prints it"
  | CommitNotTheClones() => "check the clone out at that commit (`git -C <clone> checkout <commit>`) or give the one it is at (`git -C <clone> rev-parse HEAD`)"
  | CloneHeadUnknown() => "give a clone made by `git clone` (its .git a directory, its HEAD a branch or a commit)"
  | BranchNameTooLong() => "check out the commit itself (`git -C <clone> checkout --detach <commit>`)"
  | BranchNotFound() => "check out the commit itself (`git -C <clone> checkout --detach <commit>`), which git writes into .git/HEAD"
  | BranchHoldsNoCommit() => "check out the commit itself (`git -C <clone> checkout --detach <commit>`), which git writes into .git/HEAD"
  | TestSymlink() => "the suite's tests are directories: clone w3c/epub-tests again"
  | TooManyTests() => "raise the bound of 1024 tests in src/bin/w3c-epub-tests.bats (keyword: w3c report bounds)"
  | NamesTooLong() => "raise the bound of 524288 bytes of names in src/bin/w3c-epub-tests.bats (keyword: w3c report bounds)"
  | TestNameTooLong() => "raise the bound of 1100 bytes a name in src/bin/w3c-epub-tests.bats (keyword: w3c report bounds)"
  | NoRootfile() => "the clone is not whole or not of w3c/epub-tests: clone it again"
  | PackagePathTooLong() => "raise the bound of 1000 bytes a package path in src/bin/w3c-epub-tests.bats (keyword: w3c report bounds)"
  | UnknownLevel() => "add the level to the datatype level of src/bin/w3c-epub-tests.bats and to its table of counts"
  | TestWithoutVerdict() => "add a line `verdict<TAB>id<TAB>T, F or N<TAB>why` for it to reports/w3c-epub-tests-verdicts.tsv"
  | VerdictForNoTest() => "remove its line, or check that the clone is at the commit the verdicts were made for"
  | VerdictCodeUnknown() => "write T, F or N after the id and a tab"
  | VerdictLineShort() => "write a tab, T, F or N, a tab and why after the id"
  | SurveyNotJson() => "run the survey again (scripts/w3c-epub-tests-survey.mjs): the file was cut or written by something else"
  | SurveyNotObject() => "run the survey again (scripts/w3c-epub-tests-survey.mjs): it writes one object for each book"
  | SurveyTooManyChapters() => "raise the bound of 64 chapters in src/bin/w3c-epub-tests.bats (keyword: w3c report bounds)"
  | SurveyViewTooLarge() => "raise the bound of 524288 bytes a survey in src/bin/w3c-epub-tests.bats (keyword: w3c report bounds)"

fn _say_next_and_exit (next: string): void = let
  val () = prerr! ("  next: ", next, "\n")
in exit_void(1) end

(* The failure said and the run stopped *)
fn _stop (failure: failure): void = let
  val () = prerr! ("w3c-epub-tests: ", _failure_words(failure), "\n")
in _say_next_and_exit(_failure_next(failure)) end

(* The failure said with the name b[i, k) it is about, and the run stopped *)
fn _stop_naming {l:agz}{n:pos}{i,k:nat | i <= k; k <= n}
  (failure: failure, b: !$A.borrow(byte, l, n), i: int i, k: int k): void = let
  val () = prerr! ("w3c-epub-tests: ", _failure_words(failure), ": ")
  val () = _prerr_range(b, i, k)
  val () = prerr! ("\n")
in _say_next_and_exit(_failure_next(failure)) end

(* A file the run reads or writes *)
datatype file_role =
  | CloneHead | CloneBranch | ClonePackedRefs | TestsDirectory | TestEntry | Container | PackageDocument
  | OtherReport | ReportsDirectory | VerdictsFile | SpecFile | JsonReport | MarkdownReport
  | SurveyDirectory | SurveyFile

fn _role_words (role: file_role): string =
  case+ role of
  | CloneHead() => "the clone's HEAD"
  | CloneBranch() => "the clone's branch file"
  | ClonePackedRefs() => "the clone's packed refs"
  | TestsDirectory() => "the clone's tests directory"
  | TestEntry() => "the entry of the clone's tests directory"
  | Container() => "the container.xml"
  | PackageDocument() => "the package document"
  | OtherReport() => "the report of another reading system"
  | ReportsDirectory() => "the directory of reports of other reading systems"
  | VerdictsFile() => "the verdicts"
  | SpecFile() => "the e2e spec"
  | JsonReport() => "the JSON report"
  | MarkdownReport() => "the report"
  | SurveyDirectory() => "the first survey directory"
  | SurveyFile() => "the survey file"

(* What to do when the file is not there, or is empty *)
fn _role_next (role: file_role): string =
  case+ role of
  | CloneHead() => "give the path of a clone of w3c/epub-tests made by `git clone` (its .git a directory)"
  | CloneBranch() => "check out the commit itself (`git -C <clone> checkout --detach <commit>`), which git writes into .git/HEAD"
  | ClonePackedRefs() => "check out the commit itself (`git -C <clone> checkout --detach <commit>`), which git writes into .git/HEAD"
  | TestsDirectory() => "give the path of a clone of w3c/epub-tests (it has a tests directory)"
  | TestEntry() => "clone w3c/epub-tests again"
  | Container() => "the clone is not whole or not of w3c/epub-tests: clone it again"
  | PackageDocument() => "the clone is not whole or not of w3c/epub-tests: clone it again"
  | OtherReport() => "clone w3c/epub-tests again"
  | ReportsDirectory() => "clone w3c/epub-tests again"
  | VerdictsFile() => "run the program at the root of quire, which holds reports/w3c-epub-tests-verdicts.tsv"
  | SpecFile() => "run the program at the root of quire, which holds e2e/w3c-epub-tests.spec.js"
  | JsonReport() => "run the program at the root of quire, in a checkout it can write"
  | MarkdownReport() => "run the program at the root of quire, in a checkout it can write"
  | SurveyDirectory() => "give the directory scripts/w3c-epub-tests-survey.mjs wrote"
  | SurveyFile() => "run the survey again (scripts/w3c-epub-tests-survey.mjs) so that each file of the first directory has one of the same name in the second"

(* What went wrong with a file *)
datavtype file_trouble =
  | FileMissing of ()                 (* open said NotFound *)
  | FileUnopened of ($F.io_error)
  | FileUnexamined of ($F.io_error)   (* lstat failed *)
  | FileUnread of ($F.io_error)
  | FileOversize of ()                (* more than 524288 bytes *)
  | FileEmpty of ()
  | FileUnwritten of ($F.io_error)
  | FilePartlyWritten of (int, int)   (* how many bytes were written, of how many *)
  | FileWroteNothing of ()            (* a write of some bytes wrote none and gave no error *)
  | FileUnclosed of ($F.io_error)

(* The trouble said after the file's name, its next step, and the run stopped *)
fn _say_trouble (role: file_role, trouble: file_trouble): void =
  case+ trouble of
  | ~FileMissing() => let
      val () = prerr! (" is not there\n")
    in _say_next_and_exit(_role_next(role)) end
  | ~FileUnopened(e) => let
      val () = prerr! (" could not be opened: ", $F.io_error_text(e), "\n")
    in _say_next_and_exit("make it readable (or its directory searchable) and run again") end
  | ~FileUnexamined(e) => let
      val () = prerr! (" could not be examined: ", $F.io_error_text(e), "\n")
    in _say_next_and_exit("make its directory searchable and run again") end
  | ~FileUnread(e) => let
      val () = prerr! (" could not be read: ", $F.io_error_text(e), "\n")
    in _say_next_and_exit("check the disk and the file, and run again") end
  | ~FileOversize() => let
      val () = prerr! (" is more than 524288 bytes\n")
    in _say_next_and_exit("raise the bound of 524288 bytes a file in src/bin/w3c-epub-tests.bats (keyword: w3c report bounds)") end
  | ~FileEmpty() => let
      val () = prerr! (" is empty\n")
    in _say_next_and_exit(_role_next(role)) end
  | ~FileUnwritten(e) => let
      val () = prerr! (" could not be written: ", $F.io_error_text(e), "\n")
    in _say_next_and_exit(_role_next(role)) end
  | ~FilePartlyWritten(written, wanted) => let
      val () = prerr! (" was written only in part: ", written, " bytes of ", wanted, "\n")
    in _say_next_and_exit("free space on the disk and run again") end
  | ~FileWroteNothing() => let
      val () = prerr! (" was not written: a write wrote no byte\n")
    in _say_next_and_exit("free space on the disk and run again") end
  | ~FileUnclosed(e) => let
      val () = prerr! (" could not be closed: ", $F.io_error_text(e), "\n")
    in _say_next_and_exit("check the disk and run again") end

(* The trouble with the file at path[0, k), said, and the run stopped *)
fn _stop_file {l:agz}{n:pos}{k:nat | k <= n}
  (role: file_role, path: !$A.borrow(byte, l, n), k: int k, trouble: file_trouble): void = let
  val () = prerr! ("w3c-epub-tests: ", _role_words(role), " ")
  val () = _prerr_range(path, 0, k)
in _say_trouble(role, trouble) end

fn _stop_file_named (role: file_role, path: string, trouble: file_trouble): void = let
  val () = prerr! ("w3c-epub-tests: ", _role_words(role), " ", path)
in _say_trouble(role, trouble) end

(* A file the run goes on without, said on the standard error *)
fn _note_file {l:agz}{n:pos}{k:nat | k <= n}
  (role: file_role, path: !$A.borrow(byte, l, n), k: int k, what: string): void = let
  val () = prerr! ("w3c-epub-tests: note: ", _role_words(role), " ")
  val () = _prerr_range(path, 0, k)
in prerr! (" ", what, "\n") end

(* The trouble of an open that failed: NotFound is the file's absence, anything else is its own *)
fn _open_trouble (e: $F.io_error): file_trouble =
  case+ e of
  | $F.NotFound() => FileMissing()
  | _ => FileUnopened(e)

(* ============================================================
   Files
   ============================================================ *)

(* The bytes b[i, k) copied into the array a at the places 0 ... k - i *)
fun _copy_into {l,other_loc:agz}{n:pos}{m:nat | m <= n}{capacity:pos | m <= capacity}{i:nat | i <= m} .<m - i>.
  (p: !$A.borrow(byte, l, n), m: int m, destination: !$A.arr(byte, other_loc, capacity), i: int i): void =
  if i >= m then ()
  else let
    val () = $A.set<byte>(destination, i, $A.read<byte>(p, i))
  in _copy_into(p, m, destination, i + 1) end

(* The text p[0, m) as an array of its own length and a zero, which file_open and the directory calls take *)
fn _path_array {l:agz}{m:nat | m < 524288} (p: !$A.borrow(byte, l, 524288), m: int m): [l2:agz] $A.arr(byte, l2, m + 1) = let
  val exact = $A.alloc<byte>(m + 1)
  val () = _copy_into(p, m, exact, 0)
in exact end

(* b[i, k) appended to the builder *)
fun _put_arr_range {l:agz}{n:pos}{i,k:nat | i <= k; k <= n}{m:nat | m + (k - i) <= 524288} .<k - i>.
  (b: !$A.borrow(byte, l, n), i: int i, k: int k, out: !$B.builder(m) >> $B.builder(m + (k - i))): void =
  if i >= k then ()
  else let
    val () = $B.put_char(out, $AR.low_byte(_byte(b, i)))
  in _put_arr_range(b, i + 1, k, out) end

(* How the rest of an open file went into a builder *)
datavtype drained =
  | Drained of ()                     (* to its end *)
  | DrainOversize of ()               (* it has more than 524288 bytes *)
  | DrainFailed of ($F.io_error)      (* a read failed *)

(* The rest of an open file read into out; nothing is cut: a file that does not fit is DrainOversize *)
fun _drain {m:nat | m <= 524288} .<524288 - m>.
  (fd: !$F.fd, out: !$B.builder(m) >> $B.builder_v): drained = let
  val chunk = $A.alloc<byte>(4096)
in
  case+ $F.file_read(fd, chunk, 4096) of
  | ~$R.err(e) => let val () = $A.free<byte>(chunk) in DrainFailed(e) end
  | ~$R.ok(k) =>
    if k <= 0 then let val () = $A.free<byte>(chunk) in Drained() end
    else if $B.length(out) + k > 524288 then let val () = $A.free<byte>(chunk) in DrainOversize() end
    else let
      val @(frozen, view) = $A.freeze<byte>(chunk)
      val () = _put_arr_range(view, 0, k, out)
      val () = $A.drop<byte>(frozen, view)
      val () = $A.free<byte>($A.thaw<byte>(frozen))
    in _drain(fd, out) end
end

fn _open_read {l:agz}{m:nat | m < 524288}
  (p: !$A.borrow(byte, l, 524288), m: int m): $R.result($F.fd, $F.io_error) = let
  val exact = _path_array(p, m)
  val @(frozen, view) = $A.freeze<byte>(exact)
  val opened = $F.file_open(view, m + 1, $F.ReadOnly(), $F.OpenExisting(), 0)
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in opened end

(* A file read whole: its bytes in an array of 524288 and their count, or what went wrong *)
datavtype file_read =
  | {l:agz}{k:nat | k <= 524288} FileWhole of ($A.arr(byte, l, 524288), int k)
  | FileNotRead of (file_trouble)

(* A close that failed after a read or a write that failed, said before the file's own failure *)
fn _note_unclosed (closed: $R.result(int, $F.io_error)): void =
  case+ closed of
  | ~$R.ok(_) => ()
  | ~$R.err(e) => prerr! ("w3c-epub-tests: note: the file below could not be closed either: ", $F.io_error_text(e), "\n")

(* The builder's bytes when the drain and the close went well; the builder freed otherwise *)
fn _finish_read (out: $B.builder_v, drained: drained, closed: $R.result(int, $F.io_error)): file_read =
  case+ drained of
  | ~DrainFailed(e) => let
      val () = $B.builder_free(out)
      val () = _note_unclosed(closed)
    in FileNotRead(FileUnread(e)) end
  | ~DrainOversize() => let
      val () = $B.builder_free(out)
      val () = _note_unclosed(closed)
    in FileNotRead(FileOversize()) end
  | ~Drained() =>
    (case+ closed of
     | ~$R.err(e) => let val () = $B.builder_free(out) in FileNotRead(FileUnclosed(e)) end
     | ~$R.ok(_) => let val @(bytes, length) = $B.to_arr(out) in FileWhole(bytes, length) end)

fn _read_path {l:agz}{m:nat | m < 524288} (p: !$A.borrow(byte, l, 524288), m: int m): file_read =
  case+ _open_read(p, m) of
  | ~$R.err(e) => FileNotRead(_open_trouble(e))
  | ~$R.ok(fd) => let
      var out : $B.builder(0) = $B.create()
      val drained = _drain(fd, out)
      val closed = $F.file_close(fd)
    in _finish_read(out, drained, closed) end

fn _read_literal {pn:nat | pn < 4096} (path: string pn): file_read = let
  var b : $B.builder(0) = $B.create()
  val () = $B.bput(b, path)
  val @(a, m) = $B.to_arr(b)
  val @(frozen, view) = $A.freeze<byte>(a)
  val read = _read_path(view, m)
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in read end

(* A file's bytes and their count; a file that could not be read whole stops the run, which says why *)
fn _need_path {l:agz}{m:nat | m < 524288}
  (role: file_role, p: !$A.borrow(byte, l, 524288), m: int m): [la:agz][k:nat | k <= 524288] @($A.arr(byte, la, 524288), int k) =
  case+ _read_path(p, m) of
  | ~FileWhole(bytes, length) => @(bytes, length)
  | ~FileNotRead(trouble) => let
      val () = _stop_file(role, p, m, trouble)
      val empty = $A.alloc<byte>(524288)
    in @(empty, 0) end

fn _need_literal {pn:nat | pn < 4096}
  (role: file_role, path: string pn): [la:agz][k:nat | k <= 524288] @($A.arr(byte, la, 524288), int k) =
  case+ _read_literal(path) of
  | ~FileWhole(bytes, length) => @(bytes, length)
  | ~FileNotRead(trouble) => let
      val () = _stop_file_named(role, path, trouble)
      val empty = $A.alloc<byte>(524288)
    in @(empty, 0) end

(* The first k bytes of an array of 524288 as an array of k *)
fn _exact {l:agz}{k:pos | k <= 524288} (a: !$A.borrow(byte, l, 524288), k: int k): [l2:agz] $A.arr(byte, l2, k) = let
  val exact = $A.alloc<byte>(k)
  val () = _copy_into(a, k, exact, 0)
in exact end

(* ---- writing ---- *)

(* The chunks written to the file in order: none when each went whole, else the trouble of the first that did
   not (the rest freed, not written) *)
fun _write_chunks {n:nat} .<n>.
  (fd: !$F.fd, chunks: $B.rope_sized_list(n)): $R.option(file_trouble) =
  case+ chunks of
  | ~$B.rope_sized_nil() => $R.none()
  | ~$B.rope_sized_cons(chunk, used, rest) => let
      val @(frozen, view) = $A.freeze<byte>(chunk)
      val written =
        (if used <= 0 then $R.none() else let
          val exact = $A.alloc<byte>(used)
          val () = _copy_into(view, used, exact, 0)
          val @(exact_frozen, exact_view) = $A.freeze<byte>(exact)
          val outcome = $F.file_write_outcome(fd, exact_view, used)
          val () = $A.drop<byte>(exact_frozen, exact_view)
          val () = $A.free<byte>($A.thaw<byte>(exact_frozen))
        in
          case+ outcome of
          | ~$F.FullWrite(_) => $R.none()
          | ~$F.PartialWrite(written, wanted) => $R.some(FilePartlyWritten(written, wanted))
          | ~$F.EmptyWrite() => $R.some(FileWroteNothing())
          | ~$F.FailedWrite(e) => $R.some(FileUnwritten(e))
        end): $R.option(file_trouble)
      val () = $A.drop<byte>(frozen, view)
      val () = $A.free<byte>($A.thaw<byte>(frozen))
    in
      case+ written of
      | ~$R.none() => _write_chunks(fd, rest)
      | ~$R.some(trouble) => let val () = $B.rope_sized_list_free(rest) in $R.some(trouble) end
    end

(* The rope written to the file at path, made or emptied first; a file not written whole stops the run *)
fn _write_rope {pn:nat | pn < 4096} (role: file_role, path: string pn, text: $B.sized_rope): void = let
  var b : $B.builder(0) = $B.create()
  val () = $B.bput(b, path)
  val @(a, m) = $B.to_arr(b)
  val @(frozen, view) = $A.freeze<byte>(a)
  val exact = _path_array(view, m)
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
  val @(exact_frozen, exact_view) = $A.freeze<byte>(exact)
  val opened = $F.file_open(exact_view, m + 1, $F.WriteOnly(), $F.CreateOrTruncate(), 420)
  val () = $A.drop<byte>(exact_frozen, exact_view)
  val () = $A.free<byte>($A.thaw<byte>(exact_frozen))
in
  case+ opened of
  | ~$R.err(e) => let
      val () = $B.rope_sized_list_free($B.sized_rope_chunks(text))
    in _stop_file_named(role, path, FileUnopened(e)) end
  | ~$R.ok(fd) => let
      val written = _write_chunks(fd, $B.sized_rope_chunks(text))
      val closed = $F.file_close(fd)
    in
      case+ written of
      | ~$R.some(trouble) => let
          val () = _note_unclosed(closed)
        in _stop_file_named(role, path, trouble) end
      | ~$R.none() =>
        (case+ closed of
         | ~$R.ok(_) => ()
         | ~$R.err(e) => _stop_file_named(role, path, FileUnclosed(e)))
    end
end

(* ============================================================
   The tests: names, and a table of nine cells each (keyword: w3c report table)
   ============================================================ *)

(* A test's level: the belongs-to-collection of its package document *)
datatype level = Must | Should | May | Deprecated | OtherLevel

(* A test's verdict, the data file's T, F or N, or none yet *)
datatype verdict = Pass | Fail | NotApplicable | NoVerdict

(* Whether the e2e spec names the test *)
datatype coverage = Covered | NotCovered

(* The table stores each of these as an Int cell; these are the one writer and the one reader of each cell.
   A new table's cells are 0: no answers, and not covered. *)
fn _level_cell (level: level): Int =
  case+ level of
  | Must() => 0
  | Should() => 1
  | May() => 2
  | Deprecated() => 3
  | OtherLevel() => 4

fn _level_of_cell (cell: Int): level =
  if cell = 0 then Must() else if cell = 1 then Should() else if cell = 2 then May()
  else if cell = 3 then Deprecated() else OtherLevel()

fn _verdict_cell (verdict: verdict): Int =
  case+ verdict of
  | Pass() => 0
  | Fail() => 1
  | NotApplicable() => 2
  | NoVerdict() => 3

fn _verdict_of_cell (cell: Int): verdict =
  if cell = 0 then Pass() else if cell = 1 then Fail() else if cell = 2 then NotApplicable() else NoVerdict()

fn _coverage_cell (coverage: coverage): Int =
  case+ coverage of
  | NotCovered() => 0
  | Covered() => 1

fn _coverage_of_cell (cell: Int): coverage = if cell = 0 then NotCovered() else Covered()

(* Two levels are one when their cells are *)
fn _same_level (a: level, b: level): bool = _level_cell(a) = _level_cell(b)

fn _same_verdict (a: verdict, b: verdict): bool = _verdict_cell(a) = _verdict_cell(b)

(* A test's row of the table: where its name is in the names text, its level, its verdict, where its why is in
   the verdicts text, how many reading systems pass it and answer, and whether the e2e spec covers it. The table
   holds Int, whose value the type does not know: a value used as an index is read back by _range, which says
   what its type needs. *)
macdef FIELD_NAME_START = 0
macdef FIELD_NAME_STOP = 1
macdef FIELD_LEVEL = 2
macdef FIELD_VERDICT = 3
macdef FIELD_WHY_START = 4
macdef FIELD_WHY_STOP = 5
macdef FIELD_PASSED = 6
macdef FIELD_ANSWERED = 7
macdef FIELD_COVERED = 8

fn _field {lt:agz}{i:nat | i < 1024}{f:nat | f < 9}
  (table: !$A.arr(Int, lt, 9216), i: int i, f: int f): Int = $A.get<Int>(table, i * 9 + f)

fn _set_field {lt:agz}{i:nat | i < 1024}{f:nat | f < 9}
  (table: !$A.arr(Int, lt, 9216), i: int i, f: int f, v: Int): void = $A.set<Int>(table, i * 9 + f, v)

fn _level_of_row {lt:agz}{i:nat | i < 1024} (table: !$A.arr(Int, lt, 9216), i: int i): level =
  _level_of_cell(_field(table, i, FIELD_LEVEL))

fn _verdict_of_row {lt:agz}{i:nat | i < 1024} (table: !$A.arr(Int, lt, 9216), i: int i): verdict =
  _verdict_of_cell(_field(table, i, FIELD_VERDICT))

(* The two numbers of fields f and f + 1 as a range of a 524288-byte text: what the writer stored is always one, the
   answer for anything else is the empty range *)
fn _range {lt:agz}{i:nat | i < 1024}{f:nat | f < 8}
  (table: !$A.arr(Int, lt, 9216), i: int i, f: int f): [a,b:nat | a <= b; b <= 524288] @(int a, int b) = let
  val a = _field(table, i, f)
  val b = _field(table, i, f + 1)
in
  if a >= 0 then (if a <= b then (if b <= 524288 then @(a, b) else @(0, 0)) else @(0, 0)) else @(0, 0)
end

(* The index of the test named b[i, k), or none *)
fun _find_test {lt,ln,lb:agz}{nb:pos}{c:nat | c <= 1024}{j:nat | j <= c}{i,k:nat | i <= k; k <= nb} .<c - j>.
  (table: !$A.arr(Int, lt, 9216), names: !$A.borrow(byte, ln, 524288), count: int c, j: int j,
   b: !$A.borrow(byte, lb, nb), i: int i, k: int k): place(0, c - 1) =
  if j >= count then PlaceNone()
  else let
    val @(name_start, name_stop) = _range(table, j, FIELD_NAME_START)
  in
    if name_stop - name_start = k - i then
      (if _range_eq(names, name_start, name_stop, b, i) then PlaceAt(j) else _find_test(table, names, count, j + 1, b, i, k))
    else _find_test(table, names, count, j + 1, b, i, k)
  end

(* ---- the tests of the clone ---- *)

(* A path of at most 100000 bytes, in the array of 524288 that a builder gives *)
vtypedef path_text = [l:agz][k:nat | k < 100000] @($A.arr(byte, l, 524288), int k)

(* directory, a slash, the bytes name[name_start, name_stop) and the tail *)
fn _child_path {ld,ln:agz}{directory_size,name_size:pos}{directory_length:nat | directory_length < 50000; directory_length <= directory_size}
  {name_start,name_stop:nat | name_start <= name_stop; name_stop <= name_size; name_stop - name_start <= 1100}{tail_length:nat | tail_length <= 100}
  (directory: !$A.borrow(byte, ld, directory_size), directory_length: int directory_length,
   name: !$A.borrow(byte, ln, name_size), name_start: int name_start, name_stop: int name_stop, tail: string tail_length): path_text = let
  var b : $B.builder(0) = $B.create()
  val () = _put_arr_range(directory, 0, directory_length, b)
  val () = $B.bput(b, "/")
  val () = _put_arr_range(name, name_start, name_stop, b)
  val () = $B.bput(b, tail)
  val @(a, k) = $B.to_arr(b)
in @(a, k) end

fn _directory_of {l:agz}{m:nat | m < 524288}
  (p: !$A.borrow(byte, l, 524288), m: int m): $R.result([k:nat] $F.entries(k), $F.io_error) = let
  val exact = _path_array(p, m)
  val @(frozen, view) = $A.freeze<byte>(exact)
  val entries = $F.dir_read(view, m + 1)
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in entries end

(* What the path is, as file_info (lstat) says *)
fn _kind_of {l:agz}{m:nat | m < 524288} (p: !$A.borrow(byte, l, 524288), m: int m): $F.file_info_outcome = let
  val exact = _path_array(p, m)
  val @(frozen, view) = $A.freeze<byte>(exact)
  val info = $F.file_info(view, m + 1)
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in info end

(* Whether the entry at the path is a test: a directory is, a file is not (Python's os.path.isdir); a symlink or
   an entry that cannot be examined stops the run *)
fn _is_test_directory {l:agz}{m:nat | m < 524288} (p: !$A.borrow(byte, l, 524288), m: int m): bool =
  case+ _kind_of(p, m) of
  | ~$F.FileInfo(kind, _, _, _) =>
    (case+ kind of
     | $F.Directory() => true
     | $F.RegularFile() => false
     | $F.OtherFile() => false
     | $F.Symlink() => let val () = _stop_naming(TestSymlink(), p, 0, m) in false end)
  | ~$F.FileInfoFailed(e) => let val () = _stop_file(TestEntry(), p, m, FileUnexamined(e)) in false end

(* The name b[0, k) of an entry that is a test of the suite, as Python's listing of it: no . or .., nothing that starts with xx- *)
fn _is_test_name {l:agz}{n:pos}{k:nat | k <= n} (b: !$A.borrow(byte, l, n), k: int k): bool =
  if _range_is(b, 0, k, ".") then false
  else if _range_is(b, 0, k, "..") then false
  else if _literal_at(b, k, 0, "xx-") then false
  else true

(* The directories of tests_directory that are tests, in the order of the listing (by name), their names added to
   names and their name ranges to the table: how many *)
fun _discover {n:nat}{i:nat | i <= n}{c:nat | c <= 1024}{ld,lt:agz}{directory_length:nat | directory_length < 50000}{m:nat | m <= 524288} .<n - i>.
  (entries: !$F.entries(n), n: int n, i: int i, tests_directory: !$A.borrow(byte, ld, 524288), directory_length: int directory_length,
   table: !$A.arr(Int, lt, 9216), names: !$B.builder(m) >> $B.builder_v, count: int c): [c2:nat | c2 <= 1024] int c2 =
  if i >= n then count
  else let
    val name_buffer = $A.alloc<byte>(1024)
    val k = $F.entries_name(entries, i, name_buffer, 1024)
    val @(name_frozen, name_view) = $A.freeze<byte>(name_buffer)
    val is_test = (if _is_test_name(name_view, k) then let
        val @(path, path_length) = _child_path(tests_directory, directory_length, name_view, 0, k, "")
        val @(path_frozen, path_view) = $A.freeze<byte>(path)
        val directory = _is_test_directory(path_view, path_length)
        val () = $A.drop<byte>(path_frozen, path_view)
        val () = $A.free<byte>($A.thaw<byte>(path_frozen))
      in directory end else false): bool
    val start = $B.length(names)
  in
    if is_test then
      (if count >= 1024 then let
          val () = $A.drop<byte>(name_frozen, name_view)
          val () = $A.free<byte>($A.thaw<byte>(name_frozen))
          val () = _stop(TooManyTests())
        in count end
       else if start + k > 524288 then let
          val () = $A.drop<byte>(name_frozen, name_view)
          val () = $A.free<byte>($A.thaw<byte>(name_frozen))
          val () = _stop(NamesTooLong())
        in count end
       else let
          val () = _put_arr_range(name_view, 0, k, names)
          val () = _set_field(table, count, FIELD_NAME_START, start)
          val () = _set_field(table, count, FIELD_NAME_STOP, start + k)
          val () = _set_field(table, count, FIELD_VERDICT, _verdict_cell(NoVerdict()))
          val () = $A.drop<byte>(name_frozen, name_view)
          val () = $A.free<byte>($A.thaw<byte>(name_frozen))
        in _discover(entries, n, i + 1, tests_directory, directory_length, table, names, count + 1) end)
    else let
      val () = $A.drop<byte>(name_frozen, name_view)
      val () = $A.free<byte>($A.thaw<byte>(name_frozen))
    in _discover(entries, n, i + 1, tests_directory, directory_length, table, names, count) end
  end


(* ============================================================
   The package of a test: its container.xml, its package document and its level
   ============================================================ *)

(* The value of the attribute named literal in attrs, as its span: found, where and how long (as the text of the file, with
   its entities as they are written) *)
fun _attribute_value {l:agz}{n:pos}{size:nat}{literal_len:nat} .<size>.
  (data: !$A.borrow(byte, l, n), attrs: !$X.xml_attr_list(n, size), literal: string literal_len)
  : [o,k:nat | o + k <= n] @(bool, int o, int k) =
  case+ attrs of
  | $X.xml_attrs_nil() => @(false, 0, 0)
  | $X.xml_attrs_cons(name_offset, name_len, value_offset, value_len, rest) =>
    if _range_is(data, name_offset, name_offset + name_len, literal) then @(true, value_offset, value_len)
    else _attribute_value(data, rest, literal)

(* The full-path of the first rootfile element, wherever it is (Python's first of the tree in document order) *)
fun _rootfile_in {l:agz}{n:pos}{size:nat} .<size>.
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size)): [o,k:nat | o + k <= n] @(bool, int o, int k) =
  case+ nodes of
  | $X.xml_nodes_nil() => @(false, 0, 0)
  | $X.xml_nodes_cons(node, rest) => let
      val found = (case+ node of
        | $X.xml_text(_, _) => @(false, 0, 0)
        | $X.xml_element(name_offset, name_len, attrs, children) => let
            val own = (if _range_is(data, name_offset, name_offset + name_len, "rootfile")
              then _attribute_value(data, attrs, "full-path") else @(false, 0, 0)): [o,k:nat | o + k <= n] @(bool, int o, int k)
            val @(own_found, _, _) = own
          in if own_found then own else _rootfile_in(data, children) end): [o,k:nat | o + k <= n] @(bool, int o, int k)
      val @(was_found, _, _) = found
    in if was_found then found else _rootfile_in(data, rest) end

(* The level a meta element's text names (stripped, lower case) *)
fn _level_of_text {l:agz}{n:pos}{k:nat | k <= n}{i:nat | i <= k} (data: !$A.borrow(byte, l, n), i: int i, k: int k): level = let
  val text_start = _trim_front(data, k, i)
  val text_stop = _trim_back(data, k, text_start)
in
  if _lower_from(data, text_stop, text_start, "must", 4, 0) then Must()
  else if _lower_from(data, text_stop, text_start, "should", 6, 0) then Should()
  else if _lower_from(data, text_stop, text_start, "may", 3, 0) then May()
  else if _lower_from(data, text_stop, text_start, "deprecated", 10, 0) then Deprecated()
  else OtherLevel()
end

(* The text a meta element begins with, as a level (its text is what comes before its first child element) *)
fn _meta_level {l:agz}{n:pos}{size:nat} (data: !$A.borrow(byte, l, n), children: !$X.xml_node_list(n, size)): level =
  case+ children of
  | $X.xml_nodes_nil() => OtherLevel()
  | $X.xml_nodes_cons(first, _) =>
    (case+ first of
     | $X.xml_text(offset, length) => _level_of_text(data, offset, offset + length)
     | $X.xml_element(_, _, _, _) => OtherLevel())

(* The level the last belongs-to-collection meta of the package document names, must when it has none *)
fun _level_in {l:agz}{n:pos}{size:nat} .<size>.
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), level: level): level =
  case+ nodes of
  | $X.xml_nodes_nil() => level
  | $X.xml_nodes_cons(node, rest) => let
      val after_node = (case+ node of
        | $X.xml_text(_, _) => level
        | $X.xml_element(name_offset, name_len, attrs, children) => let
            val own = (if _range_is(data, name_offset, name_offset + name_len, "meta") then let
                val @(has_property, value_offset, value_len) = _attribute_value(data, attrs, "property")
              in if has_property then
                  (if _range_is(data, value_offset, value_offset + value_len, "belongs-to-collection")
                   then _meta_level(data, children) else level)
                 else level end
              else level): level
          in _level_in(data, children, own) end): level
    in _level_in(data, rest, after_node) end

(* directory, a slash, the bytes names[name_start, name_stop), a slash and the full-path container[path_start, path_start + path_length) *)
fn _package_path {ld,ln,lc:agz}{directory_size,names_size,container_size:pos}{directory_length:nat | directory_length < 50000; directory_length <= directory_size}
  {name_start,name_stop:nat | name_start <= name_stop; name_stop <= names_size; name_stop - name_start <= 1100}
  {path_start,path_length:nat | path_start + path_length <= container_size; path_length <= 1000}
  (tests_directory: !$A.borrow(byte, ld, directory_size), directory_length: int directory_length,
   names: !$A.borrow(byte, ln, names_size), name_start: int name_start, name_stop: int name_stop,
   container: !$A.borrow(byte, lc, container_size), path_start: int path_start, path_length: int path_length): path_text = let
  var b : $B.builder(0) = $B.create()
  val () = _put_arr_range(tests_directory, 0, directory_length, b)
  val () = $B.bput(b, "/")
  val () = _put_arr_range(names, name_start, name_stop, b)
  val () = $B.bput(b, "/")
  val () = _put_arr_range(container, path_start, path_start + path_length, b)
  val @(a, kept) = $B.to_arr(b)
in @(a, kept) end

(* The level of the package document at p[0, path_length): it is read, parsed, and read for its meta elements *)
fn _level_of_package {l:agz}{path_length:nat | path_length < 524288} (p: !$A.borrow(byte, l, 524288), path_length: int path_length): level = let
  val @(bytes, length) = _need_path(PackageDocument(), p, path_length)
  val @(frozen, view) = $A.freeze<byte>(bytes)
  val level =
    (if length > 0 then let
        val exact = _exact(view, length)
        val @(exact_frozen, exact_view) = $A.freeze<byte>(exact)
        val nodes = $X.parse_document(exact_view, length)
        val level = _level_in(exact_view, nodes, Must())
        val () = $X.free_nodes(nodes)
        val () = $A.drop<byte>(exact_frozen, exact_view)
        val () = $A.free<byte>($A.thaw<byte>(exact_frozen))
      in level end
     else let val () = _stop_file(PackageDocument(), p, path_length, FileEmpty()) in Must() end): level
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in level end

(* The level of the test named names[name_start, name_stop): the package document its container.xml names first *)
fn _level_of_test {lt,ln:agz}{directory_length:nat | directory_length < 50000}
  {name_start,name_stop:nat | name_start <= name_stop; name_stop <= 524288; name_stop - name_start <= 1100}
  (tests_directory: !$A.borrow(byte, lt, 524288), directory_length: int directory_length,
   names: !$A.borrow(byte, ln, 524288), name_start: int name_start, name_stop: int name_stop): level = let
  val @(container_path, container_path_length) = _child_path(tests_directory, directory_length, names, name_start, name_stop, "/META-INF/container.xml")
  val @(path_frozen, path_view) = $A.freeze<byte>(container_path)
  val @(bytes, length) = _need_path(Container(), path_view, container_path_length)
  val @(frozen, view) = $A.freeze<byte>(bytes)
  val level =
    (if length > 0 then let
        val exact = _exact(view, length)
        val @(exact_frozen, exact_view) = $A.freeze<byte>(exact)
        val nodes = $X.parse_document(exact_view, length)
        val @(found, path_start, path_length) = _rootfile_in(exact_view, nodes)
        val level =
          (if found then (if path_length <= 1000 then let
              val @(package_path, package_path_length) = _package_path(tests_directory, directory_length, names, name_start, name_stop, exact_view, path_start, path_length)
              val @(package_frozen, package_view) = $A.freeze<byte>(package_path)
              val level = _level_of_package(package_view, package_path_length)
              val () = $A.drop<byte>(package_frozen, package_view)
              val () = $A.free<byte>($A.thaw<byte>(package_frozen))
            in level end
             else let val () = _stop_naming(PackagePathTooLong(), names, name_start, name_stop) in Must() end)
           else let val () = _stop_naming(NoRootfile(), names, name_start, name_stop) in Must() end): level
        val () = $X.free_nodes(nodes)
        val () = $A.drop<byte>(exact_frozen, exact_view)
        val () = $A.free<byte>($A.thaw<byte>(exact_frozen))
      in level end
     else let val () = _stop_file(Container(), path_view, container_path_length, FileEmpty()) in Must() end): level
  val () = $A.drop<byte>(path_frozen, path_view)
  val () = $A.free<byte>($A.thaw<byte>(path_frozen))
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in level end

(* The level of each of the tests, in the table; a level none of the four stops the run *)
fun _levels {lt,ld,ln:agz}{c:nat | c <= 1024}{i:nat | i <= c}{directory_length:nat | directory_length < 50000} .<c - i>.
  (table: !$A.arr(Int, lt, 9216), tests_directory: !$A.borrow(byte, ld, 524288), directory_length: int directory_length,
   names: !$A.borrow(byte, ln, 524288), count: int c, i: int i): void =
  if i >= count then ()
  else let
    val @(name_start, name_stop) = _range(table, i, FIELD_NAME_START)
  in
    if name_stop - name_start <= 1100 then let
      val level = _level_of_test(tests_directory, directory_length, names, name_start, name_stop)
      val () = (case+ level of
        | Must() => () | Should() => () | May() => () | Deprecated() => ()
        | OtherLevel() => _stop_naming(UnknownLevel(), names, name_start, name_stop))
      val () = _set_field(table, i, FIELD_LEVEL, _level_cell(level))
    in _levels(table, tests_directory, directory_length, names, count, i + 1) end
    else _stop_naming(TestNameTooLong(), names, name_start, name_stop)
  end


(* ============================================================
   The verdicts and the decisions (the data file)
   ============================================================ *)

(* The place after the literal when b[i, k) begins with it, or none *)
fn _literal_step {l:agz}{n:pos}{k:nat | k <= n}{i:nat | i <= k}{literal_len:nat}
  (b: !$A.borrow(byte, l, n), k: int k, i: int i, literal: string literal_len)
  : place(i + literal_len, k) = let
  val literal_len = g1u2i(string1_length(literal))
in
  if i + literal_len <= k then (if _literal_from(b, k, i, literal, literal_len, 0) then PlaceAt(i + literal_len) else PlaceNone())
  else PlaceNone()
end

(* The first line of data that begins with the leading text and then the name names[name_start, name_stop) and a
   tab: the place after that tab and where the line ends; the place is none when no line does *)
fun _entry_find {ld,ln:agz}{data_length:nat | data_length <= 524288}{name_start,name_stop:nat | name_start <= name_stop; name_stop <= 524288}
  {leading_len:nat}{at:nat | at <= data_length} .<data_length - at, 1>.
  (data: !$A.borrow(byte, ld, 524288), data_length: int data_length, names: !$A.borrow(byte, ln, 524288),
   name_start: int name_start, name_stop: int name_stop, leading: string leading_len, at: int at)
  : [e:nat | e <= data_length] @(place(0, e), int e) = let
  val line_end = _find_byte(data, data_length, at, char2int0('\n'))
  val name_length = name_stop - name_start
in
  case+ _literal_step(data, line_end, at, leading) of
  | ~PlaceAt(after) =>
    (if after + name_length < line_end then
      (if _range_eq(names, name_start, name_stop, data, after) then
        (if _byte(data, after + name_length) = char2int0('\t') then @(PlaceAt(after + name_length + 1), line_end)
         else _entry_after(data, data_length, names, name_start, name_stop, leading, at, line_end))
       else _entry_after(data, data_length, names, name_start, name_stop, leading, at, line_end))
     else _entry_after(data, data_length, names, name_start, name_stop, leading, at, line_end))
  | ~PlaceNone() => _entry_after(data, data_length, names, name_start, name_stop, leading, at, line_end)
end

(* The search goes on at the next line, when there is one *)
and _entry_after {ld,ln:agz}{data_length:nat | data_length <= 524288}{name_start,name_stop:nat | name_start <= name_stop; name_stop <= 524288}
  {leading_len:nat}{at:nat | at <= data_length}{line_end:nat | at <= line_end; line_end <= data_length} .<data_length - at, 0>.
  (data: !$A.borrow(byte, ld, 524288), data_length: int data_length, names: !$A.borrow(byte, ln, 524288),
   name_start: int name_start, name_stop: int name_stop, leading: string leading_len, at: int at, line_end: int line_end)
  : [e:nat | e <= data_length] @(place(0, e), int e) =
  if line_end >= data_length then @(PlaceNone(), 0)
  else _entry_find(data, data_length, names, name_start, name_stop, leading, line_end + 1)

(* The verdict a code names *)
fn _verdict_of_code (code: int): verdict =
  if code = char2int0('T') then Pass()
  else if code = char2int0('F') then Fail()
  else if code = char2int0('N') then NotApplicable()
  else NoVerdict()

(* Each test's verdict and why into the table; a test with none stops the run *)
fun _verdicts {lt,ld,ln:agz}{c:nat | c <= 1024}{j:nat | j <= c}{data_length:nat | data_length <= 524288} .<c - j>.
  (table: !$A.arr(Int, lt, 9216), data: !$A.borrow(byte, ld, 524288), data_length: int data_length,
   names: !$A.borrow(byte, ln, 524288), count: int c, j: int j): void =
  if j >= count then ()
  else let
    val @(name_start, name_stop) = _range(table, j, FIELD_NAME_START)
    val @(verdict_place, line_end) = _entry_find(data, data_length, names, name_start, name_stop, "verdict\t", 0)
  in
    case+ verdict_place of
    | ~PlaceAt(rest) =>
      (if rest + 2 <= line_end then let
          val verdict = _verdict_of_code(_byte(data, rest))
          val () = (case+ verdict of
            | Pass() => () | Fail() => () | NotApplicable() => ()
            | NoVerdict() => _stop_naming(VerdictCodeUnknown(), names, name_start, name_stop))
          val () = _set_field(table, j, FIELD_VERDICT, _verdict_cell(verdict))
          val () = _set_field(table, j, FIELD_WHY_START, rest + 2)
          val () = _set_field(table, j, FIELD_WHY_STOP, line_end)
        in _verdicts(table, data, data_length, names, count, j + 1) end
       else _stop_naming(VerdictLineShort(), names, name_start, name_stop))
    | ~PlaceNone() => _stop_naming(TestWithoutVerdict(), names, name_start, name_stop)
  end

(* Each verdict line of data names a test of the clone, else the run stops *)
fun _verdicts_for_tests {lt,ld,ln:agz}{c:nat | c <= 1024}{data_length:nat | data_length <= 524288}{at:nat | at <= data_length} .<data_length - at>.
  (table: !$A.arr(Int, lt, 9216), data: !$A.borrow(byte, ld, 524288), data_length: int data_length,
   names: !$A.borrow(byte, ln, 524288), count: int c, at: int at): void = let
  val line_end = _find_byte(data, data_length, at, char2int0('\n'))
  val () = (case+ _literal_step(data, line_end, at, "verdict\t") of
    | ~PlaceAt(after) => let
        val tab = _find_byte(data, line_end, after, char2int0('\t'))
      in
        case+ _find_test(table, names, count, 0, data, after, tab) of
        | ~PlaceAt(_) => ()
        | ~PlaceNone() => _stop_naming(VerdictForNoTest(), data, after, tab)
      end
    | ~PlaceNone() => ())
in
  if line_end >= data_length then () else _verdicts_for_tests(table, data, data_length, names, count, line_end + 1)
end

(* ============================================================
   The other reading systems' answers
   ============================================================ *)

fn _bump {lt:agz}{i:nat | i < 1024} (table: !$A.arr(Int, lt, 9216), i: int i, passed: bool): void = let
  val answered = _field(table, i, FIELD_ANSWERED)
  val () = _set_field(table, i, FIELD_ANSWERED, answered + 1)
in
  if passed then let
    val passes = _field(table, i, FIELD_PASSED)
  in _set_field(table, i, FIELD_PASSED, passes + 1) end
  else ()
end

fn _drop_option (kept: $R.option(int)): void =
  case+ kept of
  | ~$R.some(_) => ()
  | ~$R.none() => ()

(* A value of a report's tests: a boolean is one answer, anything else is none *)
fn _count_value {lt:agz}{i:nat | i < 1024}{size:nat} (table: !$A.arr(Int, lt, 9216), i: int i, value: $J.json(size)): void =
  case+ value of
  | ~$J.json_bool(passed) => _bump(table, i, passed)
  | ~$J.json_null() => ()
  | ~$J.json_num(digits, _, kept) => let val () = $A.free<byte>(digits) in _drop_option(kept) end
  | ~$J.json_str(text, _) => $A.free<byte>(text)
  | ~$J.json_arr(items) => $J.json_list_free(items)
  | ~$J.json_obj(members) => $J.json_entries_free(members)

(* The members of the tests object of a report: each named test of the clone counts its answer *)
fun _count_members {lt,ln:agz}{c:nat | c <= 1024}{size:nat} .<size>.
  (table: !$A.arr(Int, lt, 9216), names: !$A.borrow(byte, ln, 524288), count: int c, members: $J.json_entries(size)): void =
  case+ members of
  | ~$J.json_entries_nil() => ()
  | ~$J.json_entries_cons(key, key_len, value, rest) => let
      val @(key_frozen, key_view) = $A.freeze<byte>(key)
      val found = _find_test(table, names, count, 0, key_view, 0, key_len)
      val () = $A.drop<byte>(key_frozen, key_view)
      val () = $A.free<byte>($A.thaw<byte>(key_frozen))
      val () = (case+ found of
        | ~PlaceAt(index) => _count_value(table, index, value)
        | ~PlaceNone() => $J.json_free(value))
    in _count_members(table, names, count, rest) end

(* The members of a report: the one named tests, when it is an object *)
fun _walk_report {lt,ln:agz}{c:nat | c <= 1024}{size:nat} .<size>.
  (table: !$A.arr(Int, lt, 9216), names: !$A.borrow(byte, ln, 524288), count: int c, members: $J.json_entries(size)): void =
  case+ members of
  | ~$J.json_entries_nil() => ()
  | ~$J.json_entries_cons(key, key_len, value, rest) => let
      val @(key_frozen, key_view) = $A.freeze<byte>(key)
      val is_tests = _range_is(key_view, 0, key_len, "tests")
      val () = $A.drop<byte>(key_frozen, key_view)
      val () = $A.free<byte>($A.thaw<byte>(key_frozen))
      val () = (if is_tests then
          (case+ value of
           | ~$J.json_obj(inner) => _count_members(table, names, count, inner)
           | ~$J.json_null() => ()
           | ~$J.json_bool(_) => ()
           | ~$J.json_num(digits, _, kept) => let val () = $A.free<byte>(digits) in _drop_option(kept) end
           | ~$J.json_str(text, _) => $A.free<byte>(text)
           | ~$J.json_arr(items) => $J.json_list_free(items))
        else $J.json_free(value))
    in _walk_report(table, names, count, rest) end

(* One report, a file of at most 524288 bytes. A JSON object is counted; any other text counts nothing (as
   Python's json.load, whose ValueError the script skipped), which is said *)
fn _count_report {lt,lp,ln:agz}{c:nat | c <= 1024}{path_length:nat | path_length < 524288}
  (table: !$A.arr(Int, lt, 9216), path: !$A.borrow(byte, lp, 524288), path_length: int path_length,
   names: !$A.borrow(byte, ln, 524288), count: int c): void = let
  val @(bytes, length) = _need_path(OtherReport(), path, path_length)
  val @(frozen, view) = $A.freeze<byte>(bytes)
  val () =
    (if length > 0 then let
        val exact = _exact(view, length)
        val @(exact_frozen, exact_view) = $A.freeze<byte>(exact)
        val parsed = $J.parse_text(exact_view, length)
        val () =
          (case+ parsed of
           | ~$R.ok(document) =>
             (case+ document of
              | ~$J.json_obj(members) => _walk_report(table, names, count, members)
              | ~$J.json_null() => ()
              | ~$J.json_bool(_) => ()
              | ~$J.json_num(digits, _, kept) => let val () = $A.free<byte>(digits) in _drop_option(kept) end
              | ~$J.json_str(text, _) => $A.free<byte>(text)
              | ~$J.json_arr(items) => $J.json_list_free(items))
           | ~$R.err(failure) => let
               val _ = $J.parse_error_pos(failure)
             in _note_file(OtherReport(), path, path_length, "is not JSON: no answer of it is counted") end)
        val () = $A.drop<byte>(exact_frozen, exact_view)
        val () = $A.free<byte>($A.thaw<byte>(exact_frozen))
      in () end
     else _note_file(OtherReport(), path, path_length, "is empty: no answer of it is counted"))
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in () end

(* Whether the entry name b[0, k) is a JSON file glob's *.json takes: it ends in .json and does not begin with a dot *)
fn _is_json_name {l:agz}{n:pos}{k:nat | k <= n} (b: !$A.borrow(byte, l, n), k: int k): bool =
  if k >= 6 then
    (if _literal_at(b, k, k - 5, ".json") then (if _byte(b, 0) = char2int0('.') then false else true) else false)
  else false

(* Each file *.json of the directory *)
fun _count_reports {n:nat}{i:nat | i <= n}{lt,ld,ln:agz}{directory_length:nat | directory_length < 50000}{c:nat | c <= 1024} .<n - i>.
  (entries: !$F.entries(n), n: int n, i: int i, table: !$A.arr(Int, lt, 9216),
   directory: !$A.borrow(byte, ld, 524288), directory_length: int directory_length,
   names: !$A.borrow(byte, ln, 524288), count: int c): void =
  if i >= n then ()
  else let
    val name_buffer = $A.alloc<byte>(1024)
    val k = $F.entries_name(entries, i, name_buffer, 1024)
    val @(name_frozen, name_view) = $A.freeze<byte>(name_buffer)
    val () =
      (if _is_json_name(name_view, k) then let
          val @(path, path_length) = _child_path(directory, directory_length, name_view, 0, k, "")
          val @(path_frozen, path_view) = $A.freeze<byte>(path)
          val () = _count_report(table, path_view, path_length, names, count)
          val () = $A.drop<byte>(path_frozen, path_view)
          val () = $A.free<byte>($A.thaw<byte>(path_frozen))
        in () end
       else ())
    val () = $A.drop<byte>(name_frozen, name_view)
    val () = $A.free<byte>($A.thaw<byte>(name_frozen))
  in _count_reports(entries, n, i + 1, table, directory, directory_length, names, count) end

(* The reports of the directory: one that is not there gives none (as Python's glob), which is said; one that
   cannot be read stops the run *)
fn _count_directory {lt,ld,ln:agz}{directory_length:nat | directory_length < 50000}{c:nat | c <= 1024}
  (table: !$A.arr(Int, lt, 9216), directory: !$A.borrow(byte, ld, 524288), directory_length: int directory_length,
   names: !$A.borrow(byte, ln, 524288), count: int c): void =
  case+ _directory_of(directory, directory_length) of
  | ~$R.ok(entries) => let
      val () = _count_reports(entries, $F.entries_count(entries), 0, table, directory, directory_length, names, count)
      val () = $F.entries_free(entries)
    in () end
  | ~$R.err(e) =>
    (case+ _open_trouble(e) of
     | ~FileMissing() => _note_file(ReportsDirectory(), directory, directory_length, "is not there: no answer is counted from it")
     | trouble => _stop_file(ReportsDirectory(), directory, directory_length, trouble))

(* ============================================================
   The e2e spec: the tests it names (e2e/w3c-epub-tests.spec.js)
   ============================================================ *)

(* The first place from i of spec[0, p) where ", " begins, or p *)
fun _id_end {l:agz}{p:nat | p <= 524288}{i:nat | i <= p} .<p - i>.
  (spec: !$A.borrow(byte, l, 524288), p: int p, i: int i): [j:nat | i <= j; j <= p] int j =
  if i >= p then i
  else
    (case+ _literal_step(spec, p, i, ", ") of
     | ~PlaceAt(_) => i
     | ~PlaceNone() => _id_end(spec, p, i + 1))

(* The ids spec[at, p) lists, each a test of the clone that the spec covers *)
fun _mark_ids {lt,ls,ln:agz}{c:nat | c <= 1024}{p:nat | p <= 524288}{at:nat | at <= p} .<p - at>.
  (table: !$A.arr(Int, lt, 9216), names: !$A.borrow(byte, ln, 524288), count: int c,
   spec: !$A.borrow(byte, ls, 524288), p: int p, at: int at): void = let
  val stop = _id_end(spec, p, at)
  val () = (case+ _find_test(table, names, count, 0, spec, at, stop) of
    | ~PlaceAt(index) => _set_field(table, index, FIELD_COVERED, _coverage_cell(Covered()))
    | ~PlaceNone() => ())
in
  case+ _literal_step(spec, p, stop, ", ") of
  | ~PlaceAt(after) => _mark_ids(table, names, count, spec, p, after)
  | ~PlaceNone() => ()
end

(* Where the title spec[title_start, q) says " (must): ", " (should): " or " (may): " on its first line, or none *)
fun _level_marker {l:agz}{q:nat | q <= 524288}{title_start:nat | title_start <= q}{p:nat | title_start <= p; p <= q} .<q - p>.
  (spec: !$A.borrow(byte, l, 524288), q: int q, title_start: int title_start, p: int p)
  : place(title_start, q) =
  if p >= q then PlaceNone()
  else if _byte(spec, p) = char2int0('\n') then PlaceNone()
  else
    (case+ _literal_step(spec, q, p, " (must): ") of
     | ~PlaceAt(_) => PlaceAt(p)
     | ~PlaceNone() =>
       (case+ _literal_step(spec, q, p, " (should): ") of
        | ~PlaceAt(_) => PlaceAt(p)
        | ~PlaceNone() =>
          (case+ _literal_step(spec, q, p, " (may): ") of
           | ~PlaceAt(_) => PlaceAt(p)
           | ~PlaceNone() => _level_marker(spec, q, title_start, p + 1))))

(* Each line of the spec that begins test(' and a title up to the next quote: the ids before the level of the title *)
fun _spec_scan {lt,ls,ln:agz}{c:nat | c <= 1024}{spec_length:nat | spec_length <= 524288}{at:nat | at <= spec_length} .<spec_length - at>.
  (table: !$A.arr(Int, lt, 9216), names: !$A.borrow(byte, ln, 524288), count: int c,
   spec: !$A.borrow(byte, ls, 524288), spec_length: int spec_length, at: int at): void = let
  val line_end = _find_byte(spec, spec_length, at, char2int0('\n'))
  val () = (case+ _literal_step(spec, line_end, at, "test('") of
    | ~PlaceAt(title_start) => let
        val quote = _find_byte(spec, spec_length, title_start, char2int0('\''))
      in
        if quote < spec_length then
          (if quote > title_start then
             (case+ _level_marker(spec, quote, title_start, title_start) of
              | ~PlaceAt(marker) => _mark_ids(table, names, count, spec, marker, title_start)
              | ~PlaceNone() => ())
           else ())
        else ()
      end
    | ~PlaceNone() => ())
in
  if line_end >= spec_length then () else _spec_scan(table, names, count, spec, spec_length, line_end + 1)
end

(* ============================================================
   The reports
   ============================================================ *)

fn _say {sn:nat} (out: !$B.sized_rope, s: string sn): void = $B.sized_rope_bput(out, s)

fn _say_int (out: !$B.sized_rope, n: int): void = let
  var b : $B.builder(0) = $B.create()
  val () = $B.put_int(b, n)
in $B.sized_rope_append(out, b) end

fn _say_range {l:agz}{n:pos}{i,k:nat | i <= k; k <= n} (out: !$B.sized_rope, b: !$A.borrow(byte, l, n), i: int i, k: int k): void =
  $B.sized_rope_copy(out, b, i, k)

fn _level_name (level: level): [n:nat] string n =
  case+ level of
  | Must() => "must"
  | Should() => "should"
  | May() => "may"
  | Deprecated() => "deprecated"
  | OtherLevel() => "other"

(* How many of the tests of the level have the verdict *)
fun _tally {lt:agz}{c:nat | c <= 1024}{i:nat | i <= c} .<c - i>.
  (table: !$A.arr(Int, lt, 9216), count: int c, i: int i, level: level, verdict: verdict, sum: int): int =
  if i >= count then sum
  else if _same_level(_level_of_row(table, i), level) then
    (if _same_verdict(_verdict_of_row(table, i), verdict) then _tally(table, count, i + 1, level, verdict, sum + 1)
     else _tally(table, count, i + 1, level, verdict, sum))
  else _tally(table, count, i + 1, level, verdict, sum)

(* How many tests of all levels have the verdict: those of the four, since a run stops at any other level *)
fn _tally_all {lt:agz}{c:nat | c <= 1024} (table: !$A.arr(Int, lt, 9216), count: int c, verdict: verdict): int =
  _tally(table, count, 0, Must(), verdict, 0) + _tally(table, count, 0, Should(), verdict, 0)
  + _tally(table, count, 0, May(), verdict, 0) + _tally(table, count, 0, Deprecated(), verdict, 0)

fun _in_level {lt:agz}{c:nat | c <= 1024}{i:nat | i <= c} .<c - i>.
  (table: !$A.arr(Int, lt, 9216), count: int c, i: int i, level: level, sum: int): int =
  if i >= count then sum
  else if _same_level(_level_of_row(table, i), level) then _in_level(table, count, i + 1, level, sum + 1)
  else _in_level(table, count, i + 1, level, sum)

(* ---- reports/quire.json ---- *)

fun _json_tests {lt,ln:agz}{c:nat | c <= 1024}{i:nat | i <= c} .<c - i>.
  (out: !$B.sized_rope, table: !$A.arr(Int, lt, 9216), names: !$A.borrow(byte, ln, 524288), count: int c, i: int i): void =
  if i >= count then ()
  else let
    val @(name_start, name_stop) = _range(table, i, FIELD_NAME_START)
    val () = _say(out, "    \"")
    val () = _say_range(out, names, name_start, name_stop)
    val () = _say(out, "\": ")
    val () = (case+ _verdict_of_row(table, i) of
      | Pass() => _say(out, "true")
      | Fail() => _say(out, "false")
      | NotApplicable() => _say(out, "\"n/a\"")
      | NoVerdict() => _say(out, "\"n/a\""))
    val () = (if i + 1 < count then _say(out, ",\n") else _say(out, "\n"))
  in _json_tests(out, table, names, count, i + 1) end

fn _json_report {lt,ln,lc:agz}{c:nat | c <= 1024}{commit_start,commit_stop:nat | commit_start + 10 <= commit_stop; commit_stop <= 524288}
  (table: !$A.arr(Int, lt, 9216), names: !$A.borrow(byte, ln, 524288), count: int c,
   commit: !$A.borrow(byte, lc, 524288), commit_start: int commit_start, commit_stop: int commit_stop): $B.sized_rope = let
  var out : $B.sized_rope = $B.sized_rope_create()
  val () = _say(out, "{\n  \"name\": \"Quire\",\n")
  val () = _say(out, "  \"variant\": \"web build in Chromium 149 (desktop and android projects of quire's Playwright configuration; run of w3c/epub-tests at ")
  val () = _say_range(out, commit, commit_start, commit_start + 10)
  val () = _say(out, ")\",\n  \"ref\": \"https://github.com/bats-lang/quire\",\n  \"tests\": {\n")
  val () = _json_tests(out, table, names, count, 0)
  val () = _say(out, "  }\n}\n")
in out end

(* ---- reports/quire-w3c-epub-tests.md ---- *)

fn _count_row {lt:agz}{c:nat | c <= 1024} (out: !$B.sized_rope, table: !$A.arr(Int, lt, 9216), count: int c, level: level): void = let
  val total = _in_level(table, count, 0, level, 0)
in
  if total > 0 then let
    val () = _say(out, "| ")
    val () = _say(out, _level_name(level))
    val () = _say(out, " | ")
    val () = _say_int(out, _tally(table, count, 0, level, Pass(), 0))
    val () = _say(out, " | ")
    val () = _say_int(out, _tally(table, count, 0, level, Fail(), 0))
    val () = _say(out, " | ")
    val () = _say_int(out, _tally(table, count, 0, level, NotApplicable(), 0))
    val () = _say(out, " | ")
    val () = _say_int(out, total)
    val () = _say(out, " |\n")
  in () end
  else ()
end

(* What the e2e column says of a failure: yes when the spec covers it, else decision, policy, platform or next *)
fn _e2e_column {lt,ld:agz}{i:nat | i < 1024}{why_start,why_stop:nat | why_start <= why_stop; why_stop <= 524288}
  (table: !$A.arr(Int, lt, 9216), i: int i, data: !$A.borrow(byte, ld, 524288), why_start: int why_start, why_stop: int why_stop,
   decided: bool): [n:nat] string n =
  case+ _coverage_of_cell(_field(table, i, FIELD_COVERED)) of
  | Covered() => "yes"
  | NotCovered() =>
    if decided then "decision"
    else if _range_has(data, why_stop, why_start, "dropped by design") then "policy"
    else if _range_has(data, why_stop, why_start, "not implemented") then "policy"
    else if _range_has(data, why_stop, why_start, "by decision") then "policy"
    else if _range_has(data, why_stop, why_start, "decoder") then "platform"
    else "next"

fn _failure_row {lt,ln,ld:agz}{i:nat | i < 1024}{data_length:nat | data_length <= 524288}
  (out: !$B.sized_rope, table: !$A.arr(Int, lt, 9216), names: !$A.borrow(byte, ln, 524288),
   data: !$A.borrow(byte, ld, 524288), data_length: int data_length, i: int i, level: level): void = let
  val @(name_start, name_stop) = _range(table, i, FIELD_NAME_START)
  val @(why_start, why_stop) = _range(table, i, FIELD_WHY_START)
  val @(decision_place, decision_end) = _entry_find(data, data_length, names, name_start, name_stop, "decision\t", 0)
  val () = _say(out, "| `")
  val () = _say_range(out, names, name_start, name_stop)
  val () = _say(out, "` | ")
  val () = _say(out, _level_name(level))
  val () = _say(out, " | ")
  val () = _say_range(out, data, why_start, why_stop)
  val decided = (case+ decision_place of
    | ~PlaceAt(decision) => let
        val () = _say(out, ". Decided not to be followed (quire#829): ")
        val () = _say_range(out, data, decision, decision_end)
      in true end
    | ~PlaceNone() => false): bool
  val () = _say(out, " | ")
  val () = _say_int(out, _field(table, i, FIELD_PASSED))
  val () = _say(out, "/")
  val () = _say_int(out, _field(table, i, FIELD_ANSWERED))
  val () = _say(out, " | ")
  val () = _say(out, _e2e_column(table, i, data, why_start, why_stop, decided))
in _say(out, " |\n") end

fun _failure_rows {lt,ln,ld:agz}{c:nat | c <= 1024}{i:nat | i <= c}{data_length:nat | data_length <= 524288} .<c - i>.
  (out: !$B.sized_rope, table: !$A.arr(Int, lt, 9216), names: !$A.borrow(byte, ln, 524288),
   data: !$A.borrow(byte, ld, 524288), data_length: int data_length, count: int c, i: int i, level: level): void =
  if i >= count then ()
  else let
    val () = (if _same_level(_level_of_row(table, i), level) then
        (case+ _verdict_of_row(table, i) of
         | Fail() => _failure_row(out, table, names, data, data_length, i, level)
         | Pass() => ()
         | NotApplicable() => ()
         | NoVerdict() => ())
      else ())
  in _failure_rows(out, table, names, data, data_length, count, i + 1, level) end

fun _not_applicable_rows {lt,ln,ld:agz}{c:nat | c <= 1024}{i:nat | i <= c} .<c - i>.
  (out: !$B.sized_rope, table: !$A.arr(Int, lt, 9216), names: !$A.borrow(byte, ln, 524288),
   data: !$A.borrow(byte, ld, 524288), count: int c, i: int i): void =
  if i >= count then ()
  else let
    val () = (case+ _verdict_of_row(table, i) of
      | NotApplicable() => let
          val @(name_start, name_stop) = _range(table, i, FIELD_NAME_START)
          val @(why_start, why_stop) = _range(table, i, FIELD_WHY_START)
          val () = _say(out, "| `")
          val () = _say_range(out, names, name_start, name_stop)
          val () = _say(out, "` | ")
          val () = _say(out, _level_name(_level_of_row(table, i)))
          val () = _say(out, " | ")
          val () = _say_range(out, data, why_start, why_stop)
        in _say(out, " |\n") end
      | Pass() => ()
      | Fail() => ()
      | NoVerdict() => ())
  in _not_applicable_rows(out, table, names, data, count, i + 1) end

fun _caveats {lt,ln,ld:agz}{c:nat | c <= 1024}{i:nat | i <= c} .<c - i>.
  (out: !$B.sized_rope, table: !$A.arr(Int, lt, 9216), names: !$A.borrow(byte, ln, 524288),
   data: !$A.borrow(byte, ld, 524288), count: int c, i: int i): void =
  if i >= count then ()
  else let
    val @(why_start, why_stop) = _range(table, i, FIELD_WHY_START)
    val () = (case+ _verdict_of_row(table, i) of
      | Pass() =>
        (if why_start < why_stop then let
            val @(name_start, name_stop) = _range(table, i, FIELD_NAME_START)
            val () = _say(out, "* `")
            val () = _say_range(out, names, name_start, name_stop)
            val () = _say(out, "`: ")
            val () = _say_range(out, data, why_start, why_stop)
          in _say(out, "\n") end else ())
      | Fail() => ()
      | NotApplicable() => ()
      | NoVerdict() => ())
  in _caveats(out, table, names, data, count, i + 1) end

(* Whether the test passes with nothing to say *)
fn _plain_pass {lt:agz}{i:nat | i < 1024} (table: !$A.arr(Int, lt, 9216), i: int i): bool = let
  val @(why_start, why_stop) = _range(table, i, FIELD_WHY_START)
in
  case+ _verdict_of_row(table, i) of
  | Pass() => why_start >= why_stop
  | Fail() => false
  | NotApplicable() => false
  | NoVerdict() => false
end

(* The ids that pass with nothing to say, separated by commas *)
fun _plain_passes {lt,ln:agz}{c:nat | c <= 1024}{i:nat | i <= c} .<c - i>.
  (out: !$B.sized_rope, table: !$A.arr(Int, lt, 9216), names: !$A.borrow(byte, ln, 524288), count: int c, i: int i, first: bool): void =
  if i >= count then ()
  else let
    val listed = _plain_pass(table, i)
    val () = (if listed then let
        val @(name_start, name_stop) = _range(table, i, FIELD_NAME_START)
        val () = (if first then () else _say(out, ", "))
        val () = _say(out, "`")
        val () = _say_range(out, names, name_start, name_stop)
      in _say(out, "`") end else ())
  in _plain_passes(out, table, names, count, i + 1, (if listed then false else first)) end

fn _markdown_report {lt,ln,ld,lc:agz}{c:nat | c <= 1024}{data_length:nat | data_length <= 524288}
  {commit_start,commit_stop:nat | commit_start <= commit_stop; commit_stop <= 524288}
  (table: !$A.arr(Int, lt, 9216), names: !$A.borrow(byte, ln, 524288), count: int c,
   data: !$A.borrow(byte, ld, 524288), data_length: int data_length,
   commit: !$A.borrow(byte, lc, 524288), commit_start: int commit_start, commit_stop: int commit_stop): $B.sized_rope = let
  var out : $B.sized_rope = $B.sized_rope_create()
  val () = _say(out, "# Quire against the W3C EPUB 3 test suite (quire#419)\n")
  val () = _say(out, "\n")
  val () = _say(out, "The suite is w3c/epub-tests at commit ")
  val () = _say(out, "`")
  val () = _say_range(out, commit, commit_start, commit_stop)
  val () = _say(out, "`")
  val () = _say(out, ". Every test EPUB was built as `tests/generateEpubs.sh` builds it\n")
  val () = _say(out, "(`zip`, with the `mimetype` first), imported into Quire's web build in Playwright's Chromium, in the `desktop` project (1024 by 768)\n")
  val () = _say(out, "and in the `android` project (412 by 915, touch, the WebView's user agent, the safe-area insets and the app's Capacitor, as `e2e/fixtures.js` plays them), and opened, by `scripts/w3c-epub-tests-survey.mjs` (what the reader shows), `scripts/w3c-epub-tests-probe.mjs`\n")
  val () = _say(out, "(the contents panel, a link followed, two books in one library, the reading direction, bookmarks) and\n")
  val () = _say(out, "`scripts/w3c-epub-tests-narration.mjs` (Read aloud on each Media Overlays book). The verdicts are in\n")
  val () = _say(out, "`w3c-epub-tests report` (`src/bin/w3c-epub-tests.bats`), which reads `reports/w3c-epub-tests-verdicts.tsv` and writes this file and `reports/quire.json`. A test is `true` when it passes in both\n")
  val () = _say(out, "projects, or in the one where its question can be asked (a synthetic spread is drawn only where the window is wide: on the 412 px\n")
  val () = _say(out, "android window `auto` and `landscape` spreads show one page at a time, which those values allow, and `both` draws the spread). The\n")
  val () = _say(out, "Android app itself (the APK on a device) was not run; the android project plays its Capacitor in the page.\n")
  val () = _say(out, "`w3c-epub-tests compare` (`src/bin/w3c-epub-tests.bats`) lists where the two projects' surveys differ: 33 tests, all of them a spread shown as one place on desktop and as two on android (and one page count).\n")
  val () = _say(out, "\n")
  val () = _say(out, "Built other than `generateEpubs.sh` builds them: the nine Media Overlays books whose audio is MP4 (Playwright's Chromium has no\n")
  val () = _say(out, "AAC decoder) carry the same recording as MP3 under the same name, and `ocf-zip-comp` (bzip2 entries) and `ocf-zip-mult`\n")
  val () = _say(out, "(`zip -s 300k`, as the suite's `ocf-zip-mult.z01` was made) are built as their descriptions ask, since the recipe makes a plain\n")
  val () = _say(out, "Deflate archive that cannot show the case.\n")
  val () = _say(out, "\n")
  val () = _say(out, "## Counts\n")
  val () = _say(out, "\n")
  val () = _say(out, "| level | pass | fail | n/a | total |\n")
  val () = _say(out, "| --- | ---: | ---: | ---: | ---: |\n")
  val () = _count_row(out, table, count, Must())
  val () = _count_row(out, table, count, Should())
  val () = _count_row(out, table, count, May())
  val () = _count_row(out, table, count, Deprecated())
  val () = _say(out, "| all | ")
  val () = _say_int(out, _tally_all(table, count, Pass()))
  val () = _say(out, " | ")
  val () = _say_int(out, _tally_all(table, count, Fail()))
  val () = _say(out, " | ")
  val () = _say_int(out, _tally_all(table, count, NotApplicable()))
  val () = _say(out, " | ")
  val () = _say_int(out, count)
  val () = _say(out, " |\n")
  val () = _say(out, "\n")
  val () = _say(out, "The suite lists `deprecated` tests (the `fxl-*` and `lay-fxl-*` ones, which the `lay-pp-*` ones replace); they are in\n")
  val () = _say(out, "the table too, and in `reports/quire.json`, as the suite's own template has them.\n")
  val () = _say(out, "\n")
  val () = _say(out, "## Failures\n")
  val () = _say(out, "\n")
  val () = _say(out, "\"Others\" is how many of the reading systems whose reports the suite holds pass the test, of those that answered.\n")
  val () = _say(out, "\"e2e\" is `yes` when `e2e/w3c-epub-tests.spec.js` holds a test that fails for it (none: a fix lands with its test); \"policy\" is a failure that follows from a\n")
  val () = _say(out, "decision of Quire's (the book's CSS is dropped; no scripts), not a bug: whether to keep the decision is the maintainer's.\n")
  val () = _say(out, "\n")
  val () = _say(out, "| test | level | why | others | e2e |\n")
  val () = _say(out, "| --- | --- | --- | ---: | --- |\n")
  val () = _failure_rows(out, table, names, data, data_length, count, 0, Must())
  val () = _failure_rows(out, table, names, data, data_length, count, 0, Should())
  val () = _failure_rows(out, table, names, data, data_length, count, 0, May())
  val () = _failure_rows(out, table, names, data, data_length, count, 0, Deprecated())
  val () = _say(out, "\n")
  val () = _say(out, "A failure marked `next` is a bug whose e2e test is written with its fix, in the area of fixes it belongs to (so a branch\n")
  val () = _say(out, "carries only tests that pass). A `decision` is a failure settled by research and kept (#419, #829; keyword: the book's CSS is not applied): each of the 14 failing `should` tests,\n")
  val () = _say(out, "with the reason and the answers of the other reading systems in its row.\n")
  val () = _say(out, "\n")
  val () = _say(out, "## Not applicable\n")
  val () = _say(out, "\n")
  val () = _say(out, "| test | level | why |\n")
  val () = _say(out, "| --- | --- | --- |\n")
  val () = _not_applicable_rows(out, table, names, data, count, 0)
  val () = _say(out, "\n")
  val () = _say(out, "## Passing\n")
  val () = _say(out, "\n")
  val () = _say(out, "Caveats of a pass, where there is one:\n")
  val () = _say(out, "\n")
  val () = _caveats(out, table, names, data, count, 0)
  val () = _say(out, "\n")
  val () = _say(out, "Pass with nothing to add: ")
  val () = _plain_passes(out, table, names, count, 0, true)
  val () = _say(out, ".\n")
in out end

(* ============================================================
   The run
   ============================================================ *)

(* The tests of the directory at path, found as _discover does; a directory that cannot be read stops the run *)
fn _collect {l:agz}{path_length:nat | path_length < 50000} {lt:agz}
  (path: !$A.borrow(byte, l, 524288), path_length: int path_length, table: !$A.arr(Int, lt, 9216), names: !$B.builder(0) >> $B.builder_v)
  : [c:nat | c <= 1024] int c =
  case+ _directory_of(path, path_length) of
  | ~$R.ok(entries) => let
      val count = _discover(entries, $F.entries_count(entries), 0, path, path_length, table, names, 0)
      val () = $F.entries_free(entries)
    in count end
  | ~$R.err(e) => let val () = _stop_file(TestsDirectory(), path, path_length, _open_trouble(e)) in 0 end

fn _print_triple {lt:agz}{c:nat | c <= 1024} (table: !$A.arr(Int, lt, 9216), count: int c, level: level): void =
  print! ("[", _tally(table, count, 0, level, Pass(), 0), ", ", _tally(table, count, 0, level, Fail(), 0), ", ",
    _tally(table, count, 0, level, NotApplicable(), 0), "]")

(* A directory's path of at most 50000 bytes, made from the arguments *)
vtypedef directory_path = [l:agz][k:nat | k < 50000] @($A.arr(byte, l, 524288), int k)

fn _argument_path {l:agz}{n:pos | n <= 4097}{argument_start,argument_stop:nat | argument_start <= argument_stop; argument_stop <= n}
  {tail_length:nat | tail_length <= 100}
  (args: !$A.borrow(byte, l, n), argument_start: int argument_start, argument_stop: int argument_stop, tail: string tail_length): directory_path = let
  var b : $B.builder(0) = $B.create()
  val () = _put_arr_range(args, argument_start, argument_stop, b)
  val () = $B.bput(b, tail)
  val @(a, k) = $B.to_arr(b)
in @(a, k) end

(* directory and the tail *)
fn _path_in {ld:agz}{directory_length:nat | directory_length < 50000}{tail_length:nat | tail_length <= 100}
  (directory: !$A.borrow(byte, ld, 524288), directory_length: int directory_length, tail: string tail_length): path_text = let
  var b : $B.builder(0) = $B.create()
  val () = _put_arr_range(directory, 0, directory_length, b)
  val () = $B.bput(b, tail)
  val @(a, k) = $B.to_arr(b)
in @(a, k) end

(* The agreement of the commit argument args[commit_start, commit_start + 40) with the commit a file of the
   clone's .git holds at place, said and the run stopped when it is not the same *)
fn _check_commit {la,lh:agz}{n:pos | n <= 4097}{commit_start:nat | commit_start + 40 <= n}{place:nat | place + 40 <= 524288}
  (args: !$A.borrow(byte, la, n), commit_start: int commit_start, held: !$A.borrow(byte, lh, 524288), place: int place): void =
  case+ commit_agreement(args, commit_start, held, place) of
  | CommitAgrees() => ()
  | CommitDiffers() => _stop_naming(CommitNotTheClones(), args, commit_start, commit_start + 40)
  | CommitNotText() => _stop_naming(CommitArgumentNotText(), args, commit_start, commit_start + 40)

(* The commit argument checked against the commit the branch names: .git/<branch> when git wrote it, else the
   branch's line of .git/packed-refs *)
fn _check_branch {la,lg,lh:agz}{n:pos | n <= 4097}{commit_start:nat | commit_start + 40 <= n}{git_length:nat | git_length < 50000}
  {branch_start,branch_stop:nat | branch_start <= branch_stop; branch_stop <= 524288; branch_stop - branch_start <= 1100}
  (args: !$A.borrow(byte, la, n), commit_start: int commit_start, git: !$A.borrow(byte, lg, 524288), git_length: int git_length,
   head: !$A.borrow(byte, lh, 524288), branch_start: int branch_start, branch_stop: int branch_stop): void = let
  val @(branch_path, branch_path_length) = _child_path(git, git_length, head, branch_start, branch_stop, "")
  val @(branch_frozen, branch_view) = $A.freeze<byte>(branch_path)
  val () =
    (case+ _read_path(branch_view, branch_path_length) of
     | ~FileWhole(bytes, length) => let
         val @(frozen, view) = $A.freeze<byte>(bytes)
         val () = (case+ head_of(view, length) of
           | ~HeadIsCommit(place) => _check_commit(args, commit_start, view, place)
           | ~HeadNamesRef(_, _) => _stop_naming(BranchHoldsNoCommit(), branch_view, 0, branch_path_length)
           | ~HeadUnknown() => _stop_naming(BranchHoldsNoCommit(), branch_view, 0, branch_path_length))
         val () = $A.drop<byte>(frozen, view)
         val () = $A.free<byte>($A.thaw<byte>(frozen))
       in () end
     | ~FileNotRead(trouble) =>
       (case+ trouble of
        | ~FileMissing() => let
            val @(packed_path, packed_path_length) = _path_in(git, git_length, "/packed-refs")
            val @(packed_path_frozen, packed_path_view) = $A.freeze<byte>(packed_path)
            val @(packed, packed_length) = _need_path(ClonePackedRefs(), packed_path_view, packed_path_length)
            val @(packed_frozen, packed_view) = $A.freeze<byte>(packed)
            val () = (case+ packed_ref(packed_view, packed_length, head, branch_start, branch_stop) of
              | ~PlaceAt(place) => _check_commit(args, commit_start, packed_view, place)
              | ~PlaceNone() => _stop_naming(BranchNotFound(), head, branch_start, branch_stop))
            val () = $A.drop<byte>(packed_frozen, packed_view)
            val () = $A.free<byte>($A.thaw<byte>(packed_frozen))
            val () = $A.drop<byte>(packed_path_frozen, packed_path_view)
            val () = $A.free<byte>($A.thaw<byte>(packed_path_frozen))
          in () end
        | trouble => _stop_file(CloneBranch(), branch_view, branch_path_length, trouble)))
  val () = $A.drop<byte>(branch_frozen, branch_view)
  val () = $A.free<byte>($A.thaw<byte>(branch_frozen))
in () end

(* The clone's commit, read from its .git/HEAD, against the commit argument: the run goes on only when they are
   the same *)
fn _check_clone {l:agz}{n:pos | n <= 4097}{clone_start,clone_stop:nat | clone_start <= clone_stop; clone_stop <= n}
  {commit_start:nat | commit_start + 40 <= n}
  (args: !$A.borrow(byte, l, n), clone_start: int clone_start, clone_stop: int clone_stop, commit_start: int commit_start): void = let
  val @(git, git_length) = _argument_path(args, clone_start, clone_stop, "/.git")
  val @(git_frozen, git_view) = $A.freeze<byte>(git)
  val @(head_path, head_path_length) = _argument_path(args, clone_start, clone_stop, "/.git/HEAD")
  val @(head_path_frozen, head_path_view) = $A.freeze<byte>(head_path)
  val @(head, head_length) = _need_path(CloneHead(), head_path_view, head_path_length)
  val @(head_frozen, head_view) = $A.freeze<byte>(head)
  val () = (case+ head_of(head_view, head_length) of
    | ~HeadIsCommit(place) => _check_commit(args, commit_start, head_view, place)
    | ~HeadNamesRef(branch_start, branch_stop) =>
      if branch_stop - branch_start <= 1100 then _check_branch(args, commit_start, git_view, git_length, head_view, branch_start, branch_stop)
      else _stop_naming(BranchNameTooLong(), head_view, branch_start, branch_stop)
    | ~HeadUnknown() => _stop(CloneHeadUnknown()))
  val () = $A.drop<byte>(head_frozen, head_view)
  val () = $A.free<byte>($A.thaw<byte>(head_frozen))
  val () = $A.drop<byte>(head_path_frozen, head_path_view)
  val () = $A.free<byte>($A.thaw<byte>(head_path_frozen))
  val () = $A.drop<byte>(git_frozen, git_view)
  val () = $A.free<byte>($A.thaw<byte>(git_frozen))
in () end

fn _run {l:agz}{n:pos | n <= 4097}{clone_start,clone_stop,commit_start:nat | clone_start <= clone_stop; clone_stop <= n; commit_start + 40 <= n}
  (args: !$A.borrow(byte, l, n), clone_start: int clone_start, clone_stop: int clone_stop, commit_start: int commit_start): void = let
  val () = _check_clone(args, clone_start, clone_stop, commit_start)
  var commit_builder : $B.builder(0) = $B.create()
  val () = _put_arr_range(args, commit_start, commit_start + 40, commit_builder)
  val @(commit, commit_length) = $B.to_arr(commit_builder)
  val @(commit_frozen, commit_view) = $A.freeze<byte>(commit)
  val @(tests_directory, tests_length) = _argument_path(args, clone_start, clone_stop, "/tests")
  val @(tests_frozen, tests_view) = $A.freeze<byte>(tests_directory)
  val table = $A.alloc<Int>(9216)
  var names_builder : $B.builder(0) = $B.create()
  val count = _collect(tests_view, tests_length, table, names_builder)
  val @(names, names_length) = $B.to_arr(names_builder)
  val @(names_frozen, names_view) = $A.freeze<byte>(names)
  val () = _levels(table, tests_view, tests_length, names_view, count, 0)
  val @(verdicts, verdicts_length) = _need_literal(VerdictsFile(), "reports/w3c-epub-tests-verdicts.tsv")
  val @(verdicts_frozen, verdicts_view) = $A.freeze<byte>(verdicts)
  val () = _verdicts(table, verdicts_view, verdicts_length, names_view, count, 0)
  val () = _verdicts_for_tests(table, verdicts_view, verdicts_length, names_view, count, 0)
  val @(epub33_directory, epub33_length) = _argument_path(args, clone_start, clone_stop, "/epub33/reports")
  val @(epub33_frozen, epub33_view) = $A.freeze<byte>(epub33_directory)
  val () = _count_directory(table, epub33_view, epub33_length, names_view, count)
  val @(reports_directory, reports_length) = _argument_path(args, clone_start, clone_stop, "/reports")
  val @(reports_frozen, reports_view) = $A.freeze<byte>(reports_directory)
  val () = _count_directory(table, reports_view, reports_length, names_view, count)
  val @(spec, spec_length) = _need_literal(SpecFile(), "e2e/w3c-epub-tests.spec.js")
  val @(spec_frozen, spec_view) = $A.freeze<byte>(spec)
  val () = _spec_scan(table, names_view, count, spec_view, spec_length, 0)
  val json = _json_report(table, names_view, count, commit_view, 0, 40)
  val markdown = _markdown_report(table, names_view, count, verdicts_view, verdicts_length, commit_view, 0, 40)
  val () = _write_rope(JsonReport(), "reports/quire.json", json)
  val () = _write_rope(MarkdownReport(), "reports/quire-w3c-epub-tests.md", markdown)
  val () = print! ("{\"must\": ")
  val () = _print_triple(table, count, Must())
  val () = print! (", \"should\": ")
  val () = _print_triple(table, count, Should())
  val () = print! (", \"may\": ")
  val () = _print_triple(table, count, May())
  val () = print! (", \"deprecated\": ")
  val () = _print_triple(table, count, Deprecated())
  val () = println! ("} ", count)
  val () = $A.drop<byte>(spec_frozen, spec_view)
  val () = $A.free<byte>($A.thaw<byte>(spec_frozen))
  val () = $A.drop<byte>(reports_frozen, reports_view)
  val () = $A.free<byte>($A.thaw<byte>(reports_frozen))
  val () = $A.drop<byte>(epub33_frozen, epub33_view)
  val () = $A.free<byte>($A.thaw<byte>(epub33_frozen))
  val () = $A.drop<byte>(verdicts_frozen, verdicts_view)
  val () = $A.free<byte>($A.thaw<byte>(verdicts_frozen))
  val () = $A.drop<byte>(names_frozen, names_view)
  val () = $A.free<byte>($A.thaw<byte>(names_frozen))
  val () = $A.drop<byte>(tests_frozen, tests_view)
  val () = $A.free<byte>($A.thaw<byte>(tests_frozen))
  val () = $A.drop<byte>(commit_frozen, commit_view)
  val () = $A.free<byte>($A.thaw<byte>(commit_frozen))
  val () = $A.free<Int>(table)
in () end

(* ============================================================
   compare: where two survey runs disagree (keyword: w3c compare)
   ============================================================ *)

(* A value as bytes that two equal values share and two different ones do not (n, t, f, #lexeme;, "length:bytes", [..], {key=value..}); the
   json package of the lock writes a value only to its old rope, so this is the writer the comparison needs. A key order that differs is a
   difference (Python's dict equality ignores it): the surveys come from one script, which writes the keys in one order. *)
fun _write_value {size:nat} .<size>. (value: $J.json(size), out: !$B.sized_rope): void =
  case+ value of
  | ~$J.json_null() => _say(out, "n")
  | ~$J.json_bool(truth) => (if truth then _say(out, "t") else _say(out, "f"))
  | ~$J.json_num(digits, digits_len, kept) => let
      val () = _say(out, "#")
      val @(frozen, view) = $A.freeze<byte>(digits)
      val () = _say_range(out, view, 0, digits_len)
      val () = $A.drop<byte>(frozen, view)
      val () = $A.free<byte>($A.thaw<byte>(frozen))
      val () = _drop_option(kept)
    in _say(out, ";") end
  | ~$J.json_str(text, text_len) => let
      val () = _say(out, "\"")
      val () = _say_int(out, text_len)
      val () = _say(out, ":")
      val @(frozen, view) = $A.freeze<byte>(text)
      val () = _say_range(out, view, 0, text_len)
      val () = $A.drop<byte>(frozen, view)
      val () = $A.free<byte>($A.thaw<byte>(frozen))
    in () end
  | ~$J.json_arr(items) => let
      val () = _say(out, "[")
      val () = _write_list(items, out)
    in _say(out, "]") end
  | ~$J.json_obj(members) => let
      val () = _say(out, "\{")
      val () = _write_members(members, out)
    in _say(out, "}") end

and _write_list {size:nat} .<size>. (items: $J.json_list(size), out: !$B.sized_rope): void =
  case+ items of
  | ~$J.json_list_nil() => ()
  | ~$J.json_list_cons(item, rest) => let
      val () = _write_value(item, out)
      val () = _say(out, ",")
    in _write_list(rest, out) end

and _write_members {size:nat} .<size>. (members: $J.json_entries(size), out: !$B.sized_rope): void =
  case+ members of
  | ~$J.json_entries_nil() => ()
  | ~$J.json_entries_cons(key, key_len, value, rest) => let
      val @(frozen, view) = $A.freeze<byte>(key)
      val () = _say_int(out, key_len)
      val () = _say(out, ":")
      val () = _say_range(out, view, 0, key_len)
      val () = $A.drop<byte>(frozen, view)
      val () = $A.free<byte>($A.thaw<byte>(frozen))
      val () = _say(out, "=")
      val () = _write_value(value, out)
      val () = _say(out, ",")
    in _write_members(rest, out) end

(* The bytes of a rope appended to the builder; a rope that does not fit stops the run (nothing is cut) *)
fun _append_rope {size:nat}{m:nat | m <= 524288}{ln:agz}{survey_path_length:nat | survey_path_length < 524288} .<size>.
  (store: !$B.builder(m) >> $B.builder_v, chunks: $B.rope_sized_list(size), survey_path: !$A.borrow(byte, ln, 524288), survey_path_length: int survey_path_length): void =
  case+ chunks of
  | ~$B.rope_sized_nil() => ()
  | ~$B.rope_sized_cons(chunk, used, rest) => let
      val @(frozen, view) = $A.freeze<byte>(chunk)
      val () = (if $B.length(store) + used <= 524288 then _put_arr_range(view, 0, used, store)
        else _stop_naming(SurveyViewTooLarge(), survey_path, 0, survey_path_length))
      val () = $A.drop<byte>(frozen, view)
      val () = $A.free<byte>($A.thaw<byte>(frozen))
    in _append_rope(store, rest, survey_path, survey_path_length) end

(* The table of a view: cells 0 and 1 the range of "opened", 2 and 3 of "contents", 4 and 5 of the errors that name the survey,
   6 how many chapters, and from 8 ten cells for each chapter (the ranges of its text, images, links, mathml and svg) *)
macdef CELL_OPENED = 0
macdef CELL_CONTENTS = 2
macdef CELL_ERRORS = 4
macdef CELL_CHAPTERS = 6
macdef CELL_FIRST_CHAPTER = 8

(* A field of a chapter that two runs compare *)
datatype chapter_field = TextField | ImagesField | LinksField | MathmlField | SvgField

(* The first of the two cells of the field's range, from a chapter's first cell *)
fn _field_offset (field: chapter_field): [o:nat | o <= 8] int o =
  case+ field of
  | TextField() => 0
  | ImagesField() => 2
  | LinksField() => 4
  | MathmlField() => 6
  | SvgField() => 8

fn _chapter_cell {chapter:nat | chapter < 64} (chapter: int chapter, field: chapter_field): [c:nat | c + 1 < 1024] int c =
  CELL_FIRST_CHAPTER + 10 * chapter + _field_offset(field)

fn _cell {lt:agz}{i:nat | i < 1024} (table: !$A.arr(Int, lt, 1024), i: int i): Int = $A.get<Int>(table, i)

fn _set_cell {lt:agz}{i:nat | i < 1024} (table: !$A.arr(Int, lt, 1024), i: int i, v: Int): void = $A.set<Int>(table, i, v)

fn _cell_range {lt:agz}{i:nat | i + 1 < 1024} (table: !$A.arr(Int, lt, 1024), i: int i): [a,b:nat | a <= b; b <= 524288] @(int a, int b) = let
  val a = _cell(table, i)
  val b = _cell(table, i + 1)
in
  if a >= 0 then (if a <= b then (if b <= 524288 then @(a, b) else @(0, 0)) else @(0, 0)) else @(0, 0)
end

(* The rope appended to the store, its range kept in the cells i and i + 1 *)
fn _keep {lt,ln:agz}{m:nat | m <= 524288}{i:nat | i + 1 < 1024}{survey_path_length:nat | survey_path_length < 524288}
  (store: !$B.builder(m) >> $B.builder_v, table: !$A.arr(Int, lt, 1024), i: int i, text: $B.sized_rope,
   survey_path: !$A.borrow(byte, ln, 524288), survey_path_length: int survey_path_length): void = let
  val start = $B.length(store)
  val () = _append_rope(store, $B.sized_rope_chunks(text), survey_path, survey_path_length)
  val () = _set_cell(table, i, start)
in _set_cell(table, i + 1, $B.length(store)) end

fn _keep_value {lt,ln:agz}{m:nat | m <= 524288}{i:nat | i + 1 < 1024}{size:nat}{survey_path_length:nat | survey_path_length < 524288}
  (store: !$B.builder(m) >> $B.builder_v, table: !$A.arr(Int, lt, 1024), i: int i, value: $J.json(size),
   survey_path: !$A.borrow(byte, ln, 524288), survey_path_length: int survey_path_length): void = let
  var text : $B.sized_rope = $B.sized_rope_create()
  val () = _write_value(value, text)
in _keep(store, table, i, text, survey_path, survey_path_length) end

(* The errors that name the survey (the survey's own, "survey: ..."), as the writer writes them; an error that is not
   a string is no error of the survey *)
fun _write_errors {size:nat} .<size>. (items: $J.json_list(size), out: !$B.sized_rope): void =
  case+ items of
  | ~$J.json_list_nil() => ()
  | ~$J.json_list_cons(item, rest) => let
      val () =
        (case+ item of
         | ~$J.json_str(text, text_len) => let
             val @(frozen, view) = $A.freeze<byte>(text)
             val named = _range_has(view, text_len, 0, "survey")
             val () = $A.drop<byte>(frozen, view)
             val text_back = $A.thaw<byte>(frozen)
           in if named then _write_value($J.json_str(text_back, text_len), out) else $A.free<byte>(text_back) end
         | ~$J.json_null() => ()
         | ~$J.json_bool(_) => ()
         | ~$J.json_num(digits, _, kept) => let val () = $A.free<byte>(digits) in _drop_option(kept) end
         | ~$J.json_arr(inner) => $J.json_list_free(inner)
         | ~$J.json_obj(inner) => $J.json_entries_free(inner))
    in _write_errors(rest, out) end

(* The members of an object named first or second written to the rope a or b *)
fun _pick_members {size:nat}{first_length,second_length:nat} .<size>.
  (members: $J.json_entries(size), a: !$B.sized_rope, b: !$B.sized_rope, first: string first_length, second: string second_length): void =
  case+ members of
  | ~$J.json_entries_nil() => ()
  | ~$J.json_entries_cons(key, key_len, value, rest) => let
      val @(frozen, view) = $A.freeze<byte>(key)
      val is_first = _range_is(view, 0, key_len, first)
      val is_second = _range_is(view, 0, key_len, second)
      val () = $A.drop<byte>(frozen, view)
      val () = $A.free<byte>($A.thaw<byte>(frozen))
      val () = (if is_first then _write_value(value, a) else if is_second then _write_value(value, b) else $J.json_free(value))
    in _pick_members(rest, a, b, first, second) end

(* The elements of a list of objects, each member named first or second written to the rope a or b *)
fun _pick_list {size:nat}{first_length,second_length:nat} .<size>.
  (items: $J.json_list(size), a: !$B.sized_rope, b: !$B.sized_rope, first: string first_length, second: string second_length): void =
  case+ items of
  | ~$J.json_list_nil() => ()
  | ~$J.json_list_cons(item, rest) => let
      val () =
        (case+ item of
         | ~$J.json_obj(members) => _pick_members(members, a, b, first, second)
         | ~$J.json_null() => ()
         | ~$J.json_bool(_) => ()
         | ~$J.json_num(digits, _, kept) => let val () = $A.free<byte>(digits) in _drop_option(kept) end
         | ~$J.json_str(text, _) => $A.free<byte>(text)
         | ~$J.json_arr(inner) => $J.json_list_free(inner))
    in _pick_list(rest, a, b, first, second) end

(* A chapter's images (the width and the height of each) or links (the href of each) as the writer writes them, kept at cell i *)
fn _keep_picked {lt,ln:agz}{m:nat | m <= 524288}{i:nat | i + 1 < 1024}{size:nat}{first_length,second_length:nat}{survey_path_length:nat | survey_path_length < 524288}
  (store: !$B.builder(m) >> $B.builder_v, table: !$A.arr(Int, lt, 1024), i: int i, value: $J.json(size),
   first: string first_length, second: string second_length, survey_path: !$A.borrow(byte, ln, 524288), survey_path_length: int survey_path_length): void = let
  var a : $B.sized_rope = $B.sized_rope_create()
  var b : $B.sized_rope = $B.sized_rope_create()
  val () =
    (case+ value of
     | ~$J.json_arr(items) => _pick_list(items, a, b, first, second)
     | ~$J.json_null() => ()
     | ~$J.json_bool(_) => ()
     | ~$J.json_num(digits, _, kept) => let val () = $A.free<byte>(digits) in _drop_option(kept) end
     | ~$J.json_str(text, _) => $A.free<byte>(text)
     | ~$J.json_obj(members) => $J.json_entries_free(members))
  val () = _say(a, "|")
  val a_chunks = $B.sized_rope_chunks(a)
  val start = $B.length(store)
  val () = _append_rope(store, a_chunks, survey_path, survey_path_length)
  val () = _append_rope(store, $B.sized_rope_chunks(b), survey_path, survey_path_length)
  val () = _set_cell(table, i, start)
in _set_cell(table, i + 1, $B.length(store)) end

(* The members of a chapter: five ranges *)
fun _keep_chapter {lt,ln:agz}{m:nat | m <= 524288}{chapter:nat | chapter < 64}{size:nat}{survey_path_length:nat | survey_path_length < 524288} .<size>.
  (store: !$B.builder(m) >> $B.builder_v, table: !$A.arr(Int, lt, 1024), chapter: int chapter, members: $J.json_entries(size),
   survey_path: !$A.borrow(byte, ln, 524288), survey_path_length: int survey_path_length): void =
  case+ members of
  | ~$J.json_entries_nil() => ()
  | ~$J.json_entries_cons(key, key_len, value, rest) => let
      val @(frozen, view) = $A.freeze<byte>(key)
      val is_text = _range_is(view, 0, key_len, "text")
      val is_images = _range_is(view, 0, key_len, "imgs")
      val is_links = _range_is(view, 0, key_len, "links")
      val is_mathml = _range_is(view, 0, key_len, "mathml")
      val is_svg = _range_is(view, 0, key_len, "svg")
      val () = $A.drop<byte>(frozen, view)
      val () = $A.free<byte>($A.thaw<byte>(frozen))
      val () =
        (if is_text then _keep_value(store, table, _chapter_cell(chapter, TextField()), value, survey_path, survey_path_length)
         else if is_images then _keep_picked(store, table, _chapter_cell(chapter, ImagesField()), value, "w", "h", survey_path, survey_path_length)
         else if is_links then _keep_picked(store, table, _chapter_cell(chapter, LinksField()), value, "href", "|", survey_path, survey_path_length)
         else if is_mathml then _keep_value(store, table, _chapter_cell(chapter, MathmlField()), value, survey_path, survey_path_length)
         else if is_svg then _keep_value(store, table, _chapter_cell(chapter, SvgField()), value, survey_path, survey_path_length)
         else $J.json_free(value))
    in _keep_chapter(store, table, chapter, rest, survey_path, survey_path_length) end

(* The chapters of the run: how many (at most 64) *)
fun _keep_chapters {lt,ln:agz}{m:nat | m <= 524288}{p:nat | p <= 64}{size:nat}{survey_path_length:nat | survey_path_length < 524288} .<size>.
  (store: !$B.builder(m) >> $B.builder_v, table: !$A.arr(Int, lt, 1024), items: $J.json_list(size), count: int p,
   survey_path: !$A.borrow(byte, ln, 524288), survey_path_length: int survey_path_length): [q:nat | q <= 64] int q =
  case+ items of
  | ~$J.json_list_nil() => count
  | ~$J.json_list_cons(item, rest) =>
    if count >= 64 then let
      val () = $J.json_free(item)
      val () = $J.json_list_free(rest)
      val () = _stop_naming(SurveyTooManyChapters(), survey_path, 0, survey_path_length)
    in count end
    else let
      val () =
        (case+ item of
         | ~$J.json_obj(members) => _keep_chapter(store, table, count, members, survey_path, survey_path_length)
         | ~$J.json_null() => ()
         | ~$J.json_bool(_) => ()
         | ~$J.json_num(digits, _, kept) => let val () = $A.free<byte>(digits) in _drop_option(kept) end
         | ~$J.json_str(text, _) => $A.free<byte>(text)
         | ~$J.json_arr(inner) => $J.json_list_free(inner))
    in _keep_chapters(store, table, rest, count + 1, survey_path, survey_path_length) end

(* The members of a run: opened, contents, the errors and the chapters *)
fun _keep_run {lt,ln:agz}{m:nat | m <= 524288}{size:nat}{survey_path_length:nat | survey_path_length < 524288} .<size>.
  (store: !$B.builder(m) >> $B.builder_v, table: !$A.arr(Int, lt, 1024), members: $J.json_entries(size),
   survey_path: !$A.borrow(byte, ln, 524288), survey_path_length: int survey_path_length): void =
  case+ members of
  | ~$J.json_entries_nil() => ()
  | ~$J.json_entries_cons(key, key_len, value, rest) => let
      val @(frozen, view) = $A.freeze<byte>(key)
      val is_opened = _range_is(view, 0, key_len, "opened")
      val is_contents = _range_is(view, 0, key_len, "contents")
      val is_errors = _range_is(view, 0, key_len, "errors")
      val is_chapters = _range_is(view, 0, key_len, "chapters")
      val () = $A.drop<byte>(frozen, view)
      val () = $A.free<byte>($A.thaw<byte>(frozen))
      val () =
        (if is_opened then _keep_value(store, table, CELL_OPENED, value, survey_path, survey_path_length)
         else if is_contents then _keep_value(store, table, CELL_CONTENTS, value, survey_path, survey_path_length)
         else if is_errors then
           (case+ value of
            | ~$J.json_arr(items) => let
                var text : $B.sized_rope = $B.sized_rope_create()
                val () = _write_errors(items, text)
              in _keep(store, table, CELL_ERRORS, text, survey_path, survey_path_length) end
            | ~$J.json_null() => ()
            | ~$J.json_bool(_) => ()
            | ~$J.json_num(digits, _, kept) => let val () = $A.free<byte>(digits) in _drop_option(kept) end
            | ~$J.json_str(text, _) => $A.free<byte>(text)
            | ~$J.json_obj(inner) => $J.json_entries_free(inner))
         else if is_chapters then
           (case+ value of
            | ~$J.json_arr(items) => let
                val count = _keep_chapters(store, table, items, 0, survey_path, survey_path_length)
              in _set_cell(table, CELL_CHAPTERS, count) end
            | ~$J.json_null() => ()
            | ~$J.json_bool(_) => ()
            | ~$J.json_num(digits, _, kept) => let val () = $A.free<byte>(digits) in _drop_option(kept) end
            | ~$J.json_str(text, _) => $A.free<byte>(text)
            | ~$J.json_obj(inner) => $J.json_entries_free(inner))
         else $J.json_free(value))
    in _keep_run(store, table, rest, survey_path, survey_path_length) end

(* A run's view: what the survey file shows, in a store of bytes and a table of the ranges of it *)
vtypedef run_view = [ls,lt:agz][k:nat | k <= 524288] @($A.arr(byte, ls, 524288), int k, $A.arr(Int, lt, 1024))

(* The members of a document that is an object; any other document stops the run (its parts freed) *)
fn _members_of {size:nat}{ln:agz}{survey_path_length:nat | survey_path_length < 524288}
  (document: $J.json(size), survey_path: !$A.borrow(byte, ln, 524288), survey_path_length: int survey_path_length): [s:nat] $J.json_entries(s) =
  case+ document of
  | ~$J.json_obj(members) => members
  | ~$J.json_null() => let val () = _stop_naming(SurveyNotObject(), survey_path, 0, survey_path_length) in $J.json_entries_nil() end
  | ~$J.json_bool(_) => let val () = _stop_naming(SurveyNotObject(), survey_path, 0, survey_path_length) in $J.json_entries_nil() end
  | ~$J.json_num(digits, _, kept) => let
      val () = $A.free<byte>(digits)
      val () = _drop_option(kept)
      val () = _stop_naming(SurveyNotObject(), survey_path, 0, survey_path_length)
    in $J.json_entries_nil() end
  | ~$J.json_str(text, _) => let
      val () = $A.free<byte>(text)
      val () = _stop_naming(SurveyNotObject(), survey_path, 0, survey_path_length)
    in $J.json_entries_nil() end
  | ~$J.json_arr(items) => let
      val () = $J.json_list_free(items)
      val () = _stop_naming(SurveyNotObject(), survey_path, 0, survey_path_length)
    in $J.json_entries_nil() end

fn _text_members {lv,lp:agz}{n:nat | n <= 524288}{path_length:nat | path_length < 524288}
  (view: !$A.borrow(byte, lv, 524288), length: int n, path: !$A.borrow(byte, lp, 524288), path_length: int path_length): [s:nat] $J.json_entries(s) =
  if length > 0 then let
    val exact = _exact(view, length)
    val @(exact_frozen, exact_view) = $A.freeze<byte>(exact)
    val parsed = $J.parse_text(exact_view, length)
    val members =
      (case+ parsed of
       | ~$R.ok(document) => _members_of(document, path, path_length)
       | ~$R.err(failure) => let
           val _ = $J.parse_error_pos(failure)
           val () = _stop_naming(SurveyNotJson(), path, 0, path_length)
         in $J.json_entries_nil() end): [s:nat] $J.json_entries(s)
    val () = $A.drop<byte>(exact_frozen, exact_view)
    val () = $A.free<byte>($A.thaw<byte>(exact_frozen))
  in members end
  else let val () = _stop_file(SurveyFile(), path, path_length, FileEmpty()) in $J.json_entries_nil() end

fn _load_run {l:agz}{path_length:nat | path_length < 524288}
  (path: !$A.borrow(byte, l, 524288), path_length: int path_length): run_view = let
  val @(bytes, length) = _need_path(SurveyFile(), path, path_length)
  val @(frozen, view) = $A.freeze<byte>(bytes)
  val table = $A.alloc<Int>(1024)
  var store : $B.builder(0) = $B.create()
  val () = $B.bput(store, "n")
  val () = _set_cell(table, CELL_OPENED, 0)
  val () = _set_cell(table, CELL_OPENED + 1, 1)
  val () = _set_cell(table, CELL_CONTENTS, 0)
  val () = _set_cell(table, CELL_CONTENTS + 1, 1)
  val members = _text_members(view, length, path, path_length)
  val () = _keep_run(store, table, members, path, path_length)
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
  val @(store_array, store_length) = $B.to_arr(store)
in @(store_array, store_length, table) end

(* ---- the comparison ---- *)

(* The chapters of a run (at most 64) *)
fn _chapters {lt:agz} (table: !$A.arr(Int, lt, 1024)): [n:nat | n <= 64] int n = let
  val n = _cell(table, CELL_CHAPTERS)
in if n >= 0 then (if n <= 64 then n else 0) else 0 end

(* Whether the range [i, k) of the store a is the range [j, l) of the store b *)
fn _same_range {la,lb:agz}{i,k:nat | i <= k; k <= 524288}{j,l:nat | j <= l; l <= 524288}
  (a: !$A.borrow(byte, la, 524288), i: int i, k: int k, b: !$A.borrow(byte, lb, 524288), j: int j, l: int l): bool =
  if k - i = l - j then _range_eq(a, i, k, b, j) else false

(* Whether the field of chapter p in the run of a is that of chapter q in the run of b *)
fn _same_field {la,lb,lta,ltb:agz}{p,q:nat | p < 64; q < 64}
  (a: !$A.borrow(byte, la, 524288), table_a: !$A.arr(Int, lta, 1024), p: int p,
   b: !$A.borrow(byte, lb, 524288), table_b: !$A.arr(Int, ltb, 1024), q: int q, field: chapter_field): bool = let
  val @(a_start, a_stop) = _cell_range(table_a, _chapter_cell(p, field))
  val @(b_start, b_stop) = _cell_range(table_b, _chapter_cell(q, field))
in _same_range(a, a_start, a_stop, b, b_start, b_stop) end

(* The same, of two chapters of one run (a borrow cannot be passed twice) *)
fun _range_eq_in {l:agz}{n:pos}{i,k:nat | i <= k; k <= n}{j:nat | j + (k - i) <= n} .<k - i>.
  (b: !$A.borrow(byte, l, n), i: int i, k: int k, j: int j): bool =
  if i >= k then true
  else if _byte(b, i) = _byte(b, j) then _range_eq_in(b, i + 1, k, j + 1)
  else false

fn _same_field_in {l,lt:agz}{p,q:nat | p < 64; q < 64}
  (a: !$A.borrow(byte, l, 524288), table: !$A.arr(Int, lt, 1024), p: int p, q: int q, field: chapter_field): bool = let
  val @(p_start, p_stop) = _cell_range(table, _chapter_cell(p, field))
  val @(q_start, q_stop) = _cell_range(table, _chapter_cell(q, field))
in if p_stop - p_start = q_stop - q_start then _range_eq_in(a, p_start, p_stop, q_start) else false end

fn _same_chapter_in {l,lt:agz}{p,q:nat | p < 64; q < 64}
  (a: !$A.borrow(byte, l, 524288), table: !$A.arr(Int, lt, 1024), p: int p, q: int q): bool =
  if _same_field_in(a, table, p, q, TextField()) then
    (if _same_field_in(a, table, p, q, ImagesField()) then
      (if _same_field_in(a, table, p, q, LinksField()) then
        (if _same_field_in(a, table, p, q, MathmlField()) then _same_field_in(a, table, p, q, SvgField())
         else false) else false) else false) else false

(* The next chapter after kept (a chapter of the run, before q) that is not the kept one: consecutive identical chapters are one place
   (the end of a book is visited again); n when there is none *)
fun _next_place {la,lta:agz}{n:nat | n <= 64}{kept:nat | kept < n}{q:nat | q <= n} .<n - q>.
  (a: !$A.borrow(byte, la, 524288), table: !$A.arr(Int, lta, 1024), n: int n, kept: int kept, q: int q): [r:nat | q <= r; r <= n] int r =
  if q >= n then n
  else if _same_chapter_in(a, table, kept, q) then _next_place(a, table, n, kept, q + 1)
  else q

fun _places {la,lta:agz}{n:nat | n <= 64}{kept:nat | kept <= n}{sum:nat} .<n - kept>.
  (a: !$A.borrow(byte, la, 524288), table: !$A.arr(Int, lta, 1024), n: int n, kept: int kept, sum: int sum): int =
  if kept >= n then sum
  else _places(a, table, n, _next_place(a, table, n, kept, kept + 1), sum + 1)

(* What two runs differ in, in the order Python's list has them: the four of the run, then each field of the
   chapters the first time it differs *)
datatype difference =
  | OpenedDiffers | ContentsDiffer | ErrorsDiffer | PlacesDiffer
  | TextDiffers | ImagesDiffer | LinksDiffer | MathmlDiffers | SvgDiffers

fn _difference_name (difference: difference): string =
  case+ difference of
  | OpenedDiffers() => "opened"
  | ContentsDiffer() => "contents"
  | ErrorsDiffer() => "errors"
  | PlacesDiffer() => "places"
  | TextDiffers() => "text"
  | ImagesDiffer() => "images"
  | LinksDiffer() => "links"
  | MathmlDiffers() => "mathml"
  | SvgDiffers() => "svg"

fn _field_difference (field: chapter_field): difference =
  case+ field of
  | TextField() => TextDiffers()
  | ImagesField() => ImagesDiffer()
  | LinksField() => LinksDiffer()
  | MathmlField() => MathmlDiffers()
  | SvgField() => SvgDiffers()

(* The differences found, the last found first *)
datavtype differences(int) =
  | NoDifferences(0) of ()
  | {n:nat} MoreDifferences(n + 1) of (difference, differences(n))

vtypedef some_differences = [n:nat] differences(n)

(* Whether the difference is in the list: two differences are one when their names are *)
fun _has_difference {n:nat} .<n>. (found: !differences(n), difference: difference): bool =
  case+ found of
  | NoDifferences() => false
  | MoreDifferences(seen, rest) =>
    if _difference_name(seen) = _difference_name(difference) then true else _has_difference(rest, difference)

fn _add_difference {n:nat} (found: differences(n), differs: bool, difference: difference): some_differences =
  if differs then MoreDifferences(difference, found) else found

(* A field of the chapters at p and q, added the first time it differs *)
fn _zip_field {la,lb,lta,ltb:agz}{p,q:nat | p < 64; q < 64}
  (a: !$A.borrow(byte, la, 524288), table_a: !$A.arr(Int, lta, 1024), p: int p,
   b: !$A.borrow(byte, lb, 524288), table_b: !$A.arr(Int, ltb, 1024), q: int q,
   found: some_differences, field: chapter_field): some_differences =
  if _has_difference(found, _field_difference(field)) then found
  else _add_difference(found, not(_same_field(a, table_a, p, b, table_b, q, field)), _field_difference(field))

fun _zip {la,lb,lta,ltb:agz}{count_a,count_b:nat | count_a <= 64; count_b <= 64}{p:nat | p <= count_a}{q:nat | q <= count_b} .<count_a - p>.
  (a: !$A.borrow(byte, la, 524288), table_a: !$A.arr(Int, lta, 1024), count_a: int count_a, p: int p,
   b: !$A.borrow(byte, lb, 524288), table_b: !$A.arr(Int, ltb, 1024), count_b: int count_b, q: int q,
   found: some_differences): some_differences =
  if p >= count_a then found
  else if q >= count_b then found
  else let
    val found = _zip_field(a, table_a, p, b, table_b, q, found, TextField())
    val found = _zip_field(a, table_a, p, b, table_b, q, found, ImagesField())
    val found = _zip_field(a, table_a, p, b, table_b, q, found, LinksField())
    val found = _zip_field(a, table_a, p, b, table_b, q, found, MathmlField())
    val found = _zip_field(a, table_a, p, b, table_b, q, found, SvgField())
  in
    _zip(a, table_a, count_a, _next_place(a, table_a, count_a, p, p + 1),
      b, table_b, count_b, _next_place(b, table_b, count_b, q, q + 1), found)
  end

fn _cells_differ {la,lb,lta,ltb:agz}{cell_a,cell_b:nat | cell_a + 1 < 1024; cell_b + 1 < 1024}
  (a: !$A.borrow(byte, la, 524288), table_a: !$A.arr(Int, lta, 1024), cell_a: int cell_a,
   b: !$A.borrow(byte, lb, 524288), table_b: !$A.arr(Int, ltb, 1024), cell_b: int cell_b): bool = let
  val @(a_start, a_stop) = _cell_range(table_a, cell_a)
  val @(b_start, b_stop) = _cell_range(table_b, cell_b)
in not(_same_range(a, a_start, a_stop, b, b_start, b_stop)) end

(* What two runs differ in *)
fn _differences {la,lb,lta,ltb:agz}
  (a: !$A.borrow(byte, la, 524288), table_a: !$A.arr(Int, lta, 1024),
   b: !$A.borrow(byte, lb, 524288), table_b: !$A.arr(Int, ltb, 1024)): some_differences = let
  val found = _add_difference(NoDifferences(), _cells_differ(a, table_a, CELL_OPENED, b, table_b, CELL_OPENED), OpenedDiffers())
  val found = _add_difference(found, _cells_differ(a, table_a, CELL_CONTENTS, b, table_b, CELL_CONTENTS), ContentsDiffer())
  val found = _add_difference(found, _cells_differ(a, table_a, CELL_ERRORS, b, table_b, CELL_ERRORS), ErrorsDiffer())
  val count_a = _chapters(table_a)
  val count_b = _chapters(table_b)
  val found = _add_difference(found, _places(a, table_a, count_a, 0, 0) != _places(b, table_b, count_b, 0, 0), PlacesDiffer())
in _zip(a, table_a, count_a, 0, b, table_b, count_b, 0, found) end

(* The names of the differences in the order found (Python's list, without its brackets), the list freed:
   whether any was printed *)
fun _print_differences {n:nat} .<n>. (found: differences(n)): bool =
  case+ found of
  | ~NoDifferences() => false
  | ~MoreDifferences(difference, rest) => let
      val printed = _print_differences(rest)
      val () = (if printed then print! (", '", _difference_name(difference), "'") else print! ("'", _difference_name(difference), "'"))
    in true end

(* One file of the first directory against the file of the same name in the second: whether the runs differ (printed) *)
fn _compare_file {first_loc,second_loc,ln:agz}{name_length:nat | 5 <= name_length; name_length <= 1023}
  {first_length,second_length:nat | first_length < 50000; second_length < 50000}
  (first: !$A.borrow(byte, first_loc, 524288), first_length: int first_length,
   second: !$A.borrow(byte, second_loc, 524288), second_length: int second_length,
   name: !$A.borrow(byte, ln, 1024), name_length: int name_length): bool = let
  val @(path_one, path_one_length) = _child_path(first, first_length, name, 0, name_length, "")
  val @(path_one_frozen, path_one_view) = $A.freeze<byte>(path_one)
  val @(store_one, store_one_length, table_one) = _load_run(path_one_view, path_one_length)
  val () = $A.drop<byte>(path_one_frozen, path_one_view)
  val () = $A.free<byte>($A.thaw<byte>(path_one_frozen))
  val @(path_two, path_two_length) = _child_path(second, second_length, name, 0, name_length, "")
  val @(path_two_frozen, path_two_view) = $A.freeze<byte>(path_two)
  val @(store_two, store_two_length, table_two) = _load_run(path_two_view, path_two_length)
  val () = $A.drop<byte>(path_two_frozen, path_two_view)
  val () = $A.free<byte>($A.thaw<byte>(path_two_frozen))
  val @(frozen_one, view_one) = $A.freeze<byte>(store_one)
  val @(frozen_two, view_two) = $A.freeze<byte>(store_two)
  val found = _differences(view_one, table_one, view_two, table_two)
  val differs =
    (case+ found of
     | ~NoDifferences() => false
     | found => let
         val () = _print_range(name, 0, name_length - 5)
         val () = print! (" [")
         val _ = _print_differences(found)
         val () = println! ("]")
       in true end): bool
  val () = $A.drop<byte>(frozen_two, view_two)
  val () = $A.free<byte>($A.thaw<byte>(frozen_two))
  val () = $A.drop<byte>(frozen_one, view_one)
  val () = $A.free<byte>($A.thaw<byte>(frozen_one))
  val () = $A.free<Int>(table_one)
  val () = $A.free<Int>(table_two)
in differs end

(* Each file *.json of the first directory: how many differ, and how many there are *)
fun _compare_files {n:nat}{i:nat | i <= n}{first_loc,second_loc:agz}{first_length,second_length:nat | first_length < 50000; second_length < 50000} .<n - i>.
  (entries: !$F.entries(n), n: int n, i: int i, first: !$A.borrow(byte, first_loc, 524288), first_length: int first_length,
   second: !$A.borrow(byte, second_loc, 524288), second_length: int second_length, differing: int, total: int): @(int, int) =
  if i >= n then @(differing, total)
  else let
    val name_buffer = $A.alloc<byte>(1024)
    val k = $F.entries_name(entries, i, name_buffer, 1024)
    val @(name_frozen, name_view) = $A.freeze<byte>(name_buffer)
    val is_survey = _is_json_name(name_view, k)
    val differs = (if is_survey then
        (if k >= 5 then _compare_file(first, first_length, second, second_length, name_view, k) else false)
      else false): bool
    val () = $A.drop<byte>(name_frozen, name_view)
    val () = $A.free<byte>($A.thaw<byte>(name_frozen))
  in
    _compare_files(entries, n, i + 1, first, first_length, second, second_length,
      (if differs then differing + 1 else differing), (if is_survey then total + 1 else total))
  end

fn _compare {l:agz}{n:pos | n <= 4097}{first_start,first_stop,second_start,second_stop:nat | first_start <= first_stop; first_stop <= n;
  second_start <= second_stop; second_stop <= n}
  (args: !$A.borrow(byte, l, n), first_start: int first_start, first_stop: int first_stop,
   second_start: int second_start, second_stop: int second_stop): void = let
  val @(first, first_length) = _argument_path(args, first_start, first_stop, "")
  val @(first_frozen, first_view) = $A.freeze<byte>(first)
  val @(second, second_length) = _argument_path(args, second_start, second_stop, "")
  val @(second_frozen, second_view) = $A.freeze<byte>(second)
  val () =
    (case+ _directory_of(first_view, first_length) of
     | ~$R.ok(entries) => let
         val @(differing, total) = _compare_files(entries, $F.entries_count(entries), 0, first_view, first_length, second_view, second_length, 0, 0)
         val () = $F.entries_free(entries)
       in println! (differing, " differ of ", total) end
     | ~$R.err(e) => _stop_file(SurveyDirectory(), first_view, first_length, _open_trouble(e)))
  val () = $A.drop<byte>(second_frozen, second_view)
  val () = $A.free<byte>($A.thaw<byte>(second_frozen))
  val () = $A.drop<byte>(first_frozen, first_view)
  val () = $A.free<byte>($A.thaw<byte>(first_frozen))
in () end

(* ============================================================
   The command line
   ============================================================ *)

fn _after_nul {l:agz}{n:pos}{len:nat | len <= n}{stop:nat | stop <= len} (args: !$A.borrow(byte, l, n), len: int len, stop: int stop): [j:nat | j <= len] int j =
  if stop >= len then len else stop + 1

fn _usage (): void = let
  val () = prerr! ("usage: w3c-epub-tests report <clone of w3c/epub-tests> <the commit it is at, 40 hex digits>\n")
  val () = prerr! ("       w3c-epub-tests compare <survey directory of one project> <survey directory of the other>\n")
in exit_void(2) end

(* The byte that ends each argument *)
macdef NUL = char2int0('\000')

(* The arguments are read into one byte more than they may have, so that more than 4096 bytes is seen as such *)
implement main0 () = let
  val args_buffer = $A.alloc<byte>(4097)
  val args_length =
    (case+ $E.args_read(args_buffer, 4097) of
     | ~$R.some(count) => (if count <= 4096 then count else let val () = _stop(ArgumentsTooLong()) in 0 end)
     | ~$R.none() => let val () = _stop(ArgumentsUnreadable()) in 0 end): [count:nat | count <= 4097] int count
  val @(args_frozen, args) = $A.freeze<byte>(args_buffer)
  val command_start = _after_nul(args, args_length, _find_byte(args, args_length, 0, NUL))
  val command_stop = _find_byte(args, args_length, command_start, NUL)
  val first_start = _after_nul(args, args_length, command_stop)
  val first_stop = _find_byte(args, args_length, first_start, NUL)
  val second_start = _after_nul(args, args_length, first_stop)
  val second_stop = _find_byte(args, args_length, second_start, NUL)
  val after_second = _after_nul(args, args_length, second_stop)
  val () =
    (if first_stop > first_start then
      (if second_stop > second_start then
        (if after_second >= args_length then
          (if _range_is(args, command_start, command_stop, "report") then
            (if second_stop - second_start = 40 then _run(args, first_start, first_stop, second_start)
             else _stop_naming(CommitArgumentNotText(), args, second_start, second_stop))
           else if _range_is(args, command_start, command_stop, "compare") then _compare(args, first_start, first_stop, second_start, second_stop)
           else _usage())
         else _usage())
       else _usage())
     else _usage())
  val () = $A.drop<byte>(args_frozen, args)
  val () = $A.free<byte>($A.thaw<byte>(args_frozen))
in () end
