(* w3c_commit: the commit a clone of w3c/epub-tests is at, read from the files of its .git as git writes them,
   for `w3c-epub-tests report` (src/bin/w3c-epub-tests.bats, quire#924; keyword: w3c report commit). The report
   names only the commit its clone is at: the commit argument must be the one .git/HEAD names, directly (a
   detached HEAD) or through a branch, whose commit is in .git/<branch> or in a line of .git/packed-refs.
   No #target: it reads bytes only, so the app's wasm check compiles it and its tests (a test in a blanked
   #target native block is still called there, bats#699), and the wasm app, which calls none of it, links none *)

#include "share/atspre_staload.hats"

#use array as A
#use builder as B

(* The length of a commit's name: 40 hexadecimal digits (SHA-1) *)
#define COMMIT_DIGITS 40

fn _byte_at {l:agz}{n:pos}{i:nat | i < n} (bytes: !$A.borrow(byte, l, n), i: int i): int =
  byte2int0($A.read<byte>(bytes, i))

fn _is_lower_hex (c: int): bool =
  (c >= char2int0('0') && c <= char2int0('9')) || (c >= char2int0('a') && c <= char2int0('f'))

fun _hex_from {l:agz}{n:pos}{i,stop:nat | i <= stop; stop <= n} .<stop - i>.
  (bytes: !$A.borrow(byte, l, n), i: int i, stop: int stop): bool =
  if i >= stop then true
  else if _is_lower_hex(_byte_at(bytes, i)) then _hex_from(bytes, i + 1, stop)
  else false

(* Whether bytes[i, i + 40) is a commit as git writes it: 40 lower-case hexadecimal digits *)
#pub fn is_commit_text {l:agz}{n:pos}{i:nat | i + 40 <= n}
  (bytes: !$A.borrow(byte, l, n), i: int i): bool

implement is_commit_text (bytes, i) = _hex_from(bytes, i, i + COMMIT_DIGITS)

fun _same_from {la,lb:agz}{na,nb:pos}{i,stop:nat | i <= stop; stop <= na}{j:nat | j + (stop - i) <= nb} .<stop - i>.
  (a: !$A.borrow(byte, la, na), i: int i, stop: int stop, b: !$A.borrow(byte, lb, nb), j: int j): bool =
  if i >= stop then true
  else if _byte_at(a, i) = _byte_at(b, j) then _same_from(a, i + 1, stop, b, j + 1)
  else false

(* What a commit argument is, against the commit the clone is at *)
#pub datatype commit_agreement =
  | CommitAgrees                      (* the argument is the clone's commit *)
  | CommitDiffers                     (* a commit, but not the one the clone is at *)
  | CommitNotText                     (* not 40 lower-case hexadecimal digits *)

(* The argument argument[i, i + 40) against the clone's commit head[j, j + 40) *)
#pub fn commit_agreement {la,lb:agz}{na,nb:pos}{i:nat | i + 40 <= na}{j:nat | j + 40 <= nb}
  (argument: !$A.borrow(byte, la, na), i: int i, head: !$A.borrow(byte, lb, nb), j: int j): commit_agreement

implement commit_agreement (argument, i, head, j) =
  if ~is_commit_text(argument, i) then CommitNotText()
  else if _same_from(argument, i, i + COMMIT_DIGITS, head, j) then CommitAgrees()
  else CommitDiffers()

(* What the k bytes of a .git/HEAD say *)
#pub datavtype head_says(k:int) =
  | {i:nat | i + 40 <= k} HeadIsCommit(k) of (int i)               (* a detached HEAD: the commit at i *)
  | {i,stop:nat | i < stop; stop <= k} HeadNamesRef(k) of (int i, int stop) (* "ref: " and the ref's name at [i, stop) *)
  | HeadUnknown(k)                                                (* neither *)

(* A place found in some bytes, between lo and hi, or none *)
#pub datavtype place(lo:int, hi:int) =
  | {r:int | lo <= r; r <= hi} PlaceAt(lo, hi) of (int r)
  | PlaceNone(lo, hi)

fn _is_line_end (c: int): bool = c = char2int0('\n') || c = char2int0('\r')

(* The end of the line that starts at i *)
fun _line_end {l:agz}{n:pos}{k:nat | k <= n}{i:nat | i <= k} .<k - i>.
  (bytes: !$A.borrow(byte, l, n), k: int k, i: int i): [e:nat | i <= e; e <= k] int e =
  if i >= k then i
  else if _is_line_end(_byte_at(bytes, i)) then i
  else _line_end(bytes, k, i + 1)

fun _starts_from {l:agz}{n:pos}{k:nat | k <= n}{i:nat | i <= k}{literal_length:nat}{m:nat | m <= literal_length} .<literal_length - m>.
  (bytes: !$A.borrow(byte, l, n), k: int k, i: int i, literal: string literal_length, literal_length: int literal_length, m: int m): bool =
  if m >= literal_length then true
  else if i >= k then false
  else if _byte_at(bytes, i) = char2int0(string_get_at(literal, m)) then _starts_from(bytes, k, i + 1, literal, literal_length, m + 1)
  else false

#pub fn head_of {l:agz}{n:pos}{k:nat | k <= n} (bytes: !$A.borrow(byte, l, n), k: int k): head_says(k)

implement head_of (bytes, k) = let
  val stop = _line_end(bytes, k, 0)
in
  if _starts_from(bytes, stop, 0, "ref: ", 5, 0) then
    (if stop > 5 then HeadNamesRef(5, stop) else HeadUnknown())
  else if stop = COMMIT_DIGITS then
    (if is_commit_text(bytes, 0) then HeadIsCommit(0) else HeadUnknown())
  else HeadUnknown()
end

(* The place of the commit of the line "<commit> <name>" of a .git/packed-refs of k bytes, the name being
   name[i, stop), or none when no line is (a line that starts with # or ^ is no ref's) *)
fun _packed_from {l,ln:agz}{n,nn:pos}{k:nat | k <= n}{at:nat | at <= k}{i,stop:nat | i <= stop; stop <= nn} .<k - at, 1>.
  (packed: !$A.borrow(byte, l, n), k: int k, at: int at, name: !$A.borrow(byte, ln, nn), i: int i, stop: int stop)
  : place(0, k - 40) = let
  val line_stop = _line_end(packed, k, at)
in
  if at + COMMIT_DIGITS < line_stop then
    (if at + COMMIT_DIGITS + 1 + (stop - i) = line_stop then
       (if _byte_at(packed, at + COMMIT_DIGITS) = char2int0(' ') then
          (if _same_from(name, i, stop, packed, at + COMMIT_DIGITS + 1) then
             (if is_commit_text(packed, at) then PlaceAt(at) else _packed_after(packed, k, at, line_stop, name, i, stop))
           else _packed_after(packed, k, at, line_stop, name, i, stop))
        else _packed_after(packed, k, at, line_stop, name, i, stop))
     else _packed_after(packed, k, at, line_stop, name, i, stop))
  else _packed_after(packed, k, at, line_stop, name, i, stop)
end

(* The search goes on at the next line, when there is one *)
and _packed_after {l,ln:agz}{n,nn:pos}{k:nat | k <= n}{at:nat | at <= k}{line_stop:nat | at <= line_stop; line_stop <= k}
  {i,stop:nat | i <= stop; stop <= nn} .<k - at, 0>.
  (packed: !$A.borrow(byte, l, n), k: int k, at: int at, line_stop: int line_stop, name: !$A.borrow(byte, ln, nn), i: int i, stop: int stop)
  : place(0, k - 40) =
  if line_stop >= k then PlaceNone() else _packed_from(packed, k, line_stop + 1, name, i, stop)

#pub fn packed_ref {l,ln:agz}{n,nn:pos}{k:nat | k <= n}{i,stop:nat | i <= stop; stop <= nn}
  (packed: !$A.borrow(byte, l, n), k: int k, name: !$A.borrow(byte, ln, nn), i: int i, stop: int stop)
  : place(0, k - 40)

implement packed_ref (packed, k, name, i, stop) = _packed_from(packed, k, 0, name, i, stop)

$UNITTEST.run begin

(* What head_of says of the text *)
fn _head_of_text {s:nat | s < 4096} (text: string s): [k:nat] head_says(k) = let
  var b = $B.create()
  val () = $B.bput(b, text)
  val @(bytes, length) = $B.to_arr(b)
  val @(frozen, view) = $A.freeze<byte>(bytes)
  val says = head_of(view, length)
  val () = $A.drop<byte>(frozen, view)
  val () = $A.free<byte>($A.thaw<byte>(frozen))
in says end

(* The agreement of a commit argument with the commit of a detached HEAD's text; CommitNotText when either is
   shorter than a commit or the HEAD names no commit *)
fn _agreement {sa,sh:nat | sa < 4096; sh < 4096} (argument: string sa, head: string sh): commit_agreement = let
  var argument_builder = $B.create()
  val () = $B.bput(argument_builder, argument)
  val @(argument_bytes, argument_length) = $B.to_arr(argument_builder)
  val @(argument_frozen, argument_view) = $A.freeze<byte>(argument_bytes)
  var head_builder = $B.create()
  val () = $B.bput(head_builder, head)
  val @(head_bytes, head_length) = $B.to_arr(head_builder)
  val @(head_frozen, head_view) = $A.freeze<byte>(head_bytes)
  val answer =
    (if argument_length = 40 then
       (case+ head_of(head_view, head_length) of
        | ~HeadIsCommit(i) => commit_agreement(argument_view, 0, head_view, i)
        | ~HeadNamesRef(_, _) => CommitNotText()
        | ~HeadUnknown() => CommitNotText())
     else CommitNotText()): commit_agreement
  val () = $A.drop<byte>(head_frozen, head_view)
  val () = $A.free<byte>($A.thaw<byte>(head_frozen))
  val () = $A.drop<byte>(argument_frozen, argument_view)
  val () = $A.free<byte>($A.thaw<byte>(argument_frozen))
in answer end

(* Where packed_ref finds the commit of the ref named name in the text, or none *)
fn _packed_answer {sp,sn:nat | sp < 4096; sn < 4096} (packed: string sp, name: string sn): [hi:int] place(0, hi) = let
  var packed_builder = $B.create()
  val () = $B.bput(packed_builder, packed)
  val @(packed_bytes, packed_length) = $B.to_arr(packed_builder)
  val @(packed_frozen, packed_view) = $A.freeze<byte>(packed_bytes)
  var name_builder = $B.create()
  val () = $B.bput(name_builder, name)
  val @(name_bytes, name_length) = $B.to_arr(name_builder)
  val @(name_frozen, name_view) = $A.freeze<byte>(name_bytes)
  val answer = packed_ref(packed_view, packed_length, name_view, 0, name_length)
  val () = $A.drop<byte>(name_frozen, name_view)
  val () = $A.free<byte>($A.thaw<byte>(name_frozen))
  val () = $A.drop<byte>(packed_frozen, packed_view)
  val () = $A.free<byte>($A.thaw<byte>(packed_frozen))
in answer end

fn test_forty_zeros_are_not_the_clones_commit (): bool =
  case+ _agreement("0000000000000000000000000000000000000000", "54092b4233253e9aac80e93ec4782b380b4b3403\n") of
  | CommitDiffers() => true
  | CommitAgrees() => false
  | CommitNotText() => false

fn test_the_clones_commit_agrees (): bool =
  case+ _agreement("54092b4233253e9aac80e93ec4782b380b4b3403", "54092b4233253e9aac80e93ec4782b380b4b3403\n") of
  | CommitAgrees() => true
  | CommitDiffers() => false
  | CommitNotText() => false

fn test_upper_case_is_not_a_commit (): bool =
  case+ _agreement("54092B4233253E9AAC80E93EC4782B380B4B3403", "54092b4233253e9aac80e93ec4782b380b4b3403\n") of
  | CommitNotText() => true
  | CommitAgrees() => false
  | CommitDiffers() => false

fn test_a_head_on_a_branch_names_it (): bool =
  case+ _head_of_text("ref: refs/heads/main\n") of
  | ~HeadNamesRef(start, stop) => start = 5 && stop = 20
  | ~HeadIsCommit(_) => false
  | ~HeadUnknown() => false

fn test_a_detached_head_is_its_commit (): bool =
  case+ _head_of_text("54092b4233253e9aac80e93ec4782b380b4b3403\n") of
  | ~HeadIsCommit(at) => at = 0
  | ~HeadNamesRef(_, _) => false
  | ~HeadUnknown() => false

fn test_a_head_of_neither_is_unknown (): bool =
  case+ _head_of_text("54092b42\n") of
  | ~HeadUnknown() => true
  | ~HeadIsCommit(_) => false
  | ~HeadNamesRef(_, _) => false

fn test_an_empty_ref_is_unknown (): bool =
  case+ _head_of_text("ref: \n") of
  | ~HeadUnknown() => true
  | ~HeadIsCommit(_) => false
  | ~HeadNamesRef(_, _) => false

fn test_packed_refs_give_the_branchs_commit (): bool =
  case+ _packed_answer("# pack-refs with: peeled fully-peeled sorted\n54092b4233253e9aac80e93ec4782b380b4b3403 refs/heads/main\n",
    "refs/heads/main") of
  | ~PlaceAt(at) => at = 45
  | ~PlaceNone() => false

fn test_packed_refs_without_the_branch_give_none (): bool =
  case+ _packed_answer("54092b4233253e9aac80e93ec4782b380b4b3403 refs/heads/mainline\n", "refs/heads/main") of
  | ~PlaceNone() => true
  | ~PlaceAt(_) => false

end
