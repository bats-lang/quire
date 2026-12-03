(* run_id_tests: the tests of run-id's span (keyword: run id, quire#1200) *)

#include "share/atspre_staload.hats"

#use array as A
#use builder as B

staload "run_id.sats"

(* The run number run_id_span finds in a text of under 4096 bytes, as its digit count * 1000 + its first digit, or ~1 *)
fn found_in {s:nat | s < 4096} (text: string s): int = let
  var b = $B.create()
  val () = $B.bput(b, text)
  val @(arr, len) = $B.to_arr(b)
  val @(fz, bv) = $A.freeze<byte>(arr)
  val @(s, e) = run_id_span(bv, 0, len)
  val n = (if s < 0 then ~1 else e - s): int
  val first = (if s < 0 then 0 else byte2int0($A.read<byte>(bv, s))): int
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  if n < 0 then ~1 else n * 1000 + first - 48
end

(* What argument_of says, as a number: the length of the one argument, or one of these *)
#define SAID_NONE ~1
#define SAID_EMPTY ~2
#define SAID_MANY ~3
#define SAID_TOO_LONG ~4

(* The buffer args_read fills, and the most it reads *)
#define ARGS_BYTES 4096

(* The arguments in the builder, read as args_read reads them: at most ARGS_BYTES of them, into a buffer of
   ARGS_BYTES *)
fn said {k:nat | k <= $B.BUILDER_CAP} (b: $B.builder(k)): int = let
  val @(arr, len) = $B.to_arr(b)
  val read = (if len < ARGS_BYTES then len else ARGS_BYTES): [r:nat | r <= ARGS_BYTES] int r
  val @(fz, bv) = $A.freeze<byte>(arr)
  val @(buffer, rest) = $A.borrow_split<byte>(fz, bv, ARGS_BYTES)
  val answer = (case+ argument_of(buffer, ARGS_BYTES, read) of
    | ~ArgumentOne(a, z) => z - a
    | ~ArgumentNone() => SAID_NONE
    | ~ArgumentEmpty() => SAID_EMPTY
    | ~ArgumentMany() => SAID_MANY
    | ~ArgumentTooLong() => SAID_TOO_LONG): int
  val () = $A.drop<byte>(fz, $A.borrow_join<byte>(fz, buffer, rest))
  val () = $A.free<byte>($A.thaw<byte>(fz))
in answer end

(* The program's name and its NUL *)
fn named (): $B.builder(7) = let
  var b = $B.create()
  val () = $B.bput(b, "run-id")
  val () = $B.put_byte(b, 0)
in b end

(* An argument of count bytes, each the digit 7 *)
fun put_sevens {n:nat}{count:nat | n + count <= $B.BUILDER_CAP} .<count>.
  (b: !$B.builder(n) >> $B.builder(n + count), count: int count): void =
  if count <= 0 then ()
  else let
    val () = $B.put_byte(b, 55)
  in put_sevens(b, count - 1) end

fn said_one {s:nat | s < 4096} (argument: string s): int = let
  var b = named()
  val () = $B.bput(b, argument)
  val () = $B.put_byte(b, 0)
in said(b) end

fn said_two {s,t:nat | s + t < 4096} (first: string s, second: string t): int = let
  var b = named()
  val () = $B.bput(b, first)
  val () = $B.put_byte(b, 0)
  val () = $B.bput(b, second)
  val () = $B.put_byte(b, 0)
in said(b) end

(* One argument of count sevens *)
fn said_sevens {count:nat | count <= 8000} (count: int count): int = let
  var b = named()
  val () = put_sevens(b, count)
  val () = $B.put_byte(b, 0)
in said(b) end

$UNITTEST.run begin

fn test_run_url_gives_its_number (): bool =
  found_in("https://github.com/bats-lang/quire/actions/runs/123456789") = 9 * 1000 + 1

fn test_one_digit (): bool = found_in("https://github.com/o/r/actions/runs/7") = 1007

fn test_no_slash_is_the_whole_text (): bool = found_in("42") = 2004

fn test_trailing_slash_is_none (): bool = found_in("https://github.com/o/r/actions/runs/123/") = ~1

fn test_empty_is_none (): bool = found_in("") = ~1

fn test_letters_are_none (): bool = found_in("https://github.com/o/r/actions/runs/12a") = ~1

fn test_attempt_suffix_is_none (): bool = found_in("https://github.com/o/r/actions/runs/123/attempts/2x") = ~1

fn test_the_last_segment_only (): bool = found_in("a/1/b/55") = 2005

fn test_one_argument (): bool = said_one("https://github.com/o/r/actions/runs/7") = 37

fn test_no_argument (): bool = said(named()) = SAID_NONE

fn test_empty_argument (): bool = said_one("") = SAID_EMPTY

fn test_two_arguments (): bool = said_two("https://github.com/o/r/actions/runs/7", "8") = SAID_MANY

fn test_second_argument_empty (): bool = said_two("https://github.com/o/r/actions/runs/7", "") = SAID_MANY

(* The name's 7 bytes, 4088 sevens and their NUL are 4096: the read fills the buffer *)
fn test_argument_filling_the_buffer (): bool = said_sevens(4088) = SAID_TOO_LONG

(* One byte fewer is whole *)
fn test_argument_one_byte_under (): bool = said_sevens(4087) = 4087

fn test_argument_of_4095_bytes (): bool = said_sevens(4095) = SAID_TOO_LONG

fn test_argument_longer (): bool = said_sevens(5000) = SAID_TOO_LONG

end
