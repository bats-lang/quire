#target native

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use env as E
#use file as F
#use result as R

staload "lint_text.sats"

(* A reject fixture's expect names the one constructor it is about (quire#984, quire#1212; keyword:
   fixture among, the lint that tests/static/among.py was). patsopt names each unmatched constructor of a
   nonexhaustive match in an error of its own, so an `expect` that lists them line for line breaks when
   a constructor is added to the datatype. `bats fixtures` takes the form

     function <name>
     line <n>
     pattern match is nonexhaustive:
     among <Constructor>

   (bats#573), which passes while the constructor is among the unmatched ones. This refuses an `expect`
   that says `pattern match is nonexhaustive` in any other way.

   usage: among <dir with reject/>   (each reject/<name>/expect is read)
   The last line is `<n> expects, <m> refused`, and the exit status is 1 when m > 0 (as among.py's). An
   expect larger than 65536 bytes or unreadable is refused as its own case, never read cut. *)

(* What the lines after `line <n>` of one expect hold, counted in one pass *)
val g_rest_lines = ref<int>(0)
val g_amongs = ref<int>(0)
val g_listed = ref<int>(0)
val g_first_among_named = ref<bool>(false)
val g_rest0_header = ref<bool>(false)
val g_rest1_among = ref<bool>(false)

fn reset_counts (): void = let
  val () = !g_rest_lines := 0
  val () = !g_amongs := 0
  val () = !g_listed := 0
  val () = !g_first_among_named := false
  val () = !g_rest0_header := false
  val () = !g_rest1_among := false
in () end

(* Whether a[i, upto) of a[0, n) holds a byte that is not a space *)
fun has_non_space {l:agz}{m:pos}{n:nat | n <= m}{upto:nat | upto <= n}{i:nat | i <= upto} .<upto - i>.
  (a: !$A.arr(byte, l, m), n: int n, i: int i, upto: int upto): bool =
  if i >= upto then false
  else if is_space(byte_in(a, n, i)) then has_non_space(a, n, i + 1, upto)
  else true

(* The line a[p, after_line) is the text exactly *)
fn line_is {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}{after_line:nat | p <= after_line; after_line <= n}{text_length:nat}
  (a: !$A.arr(byte, l, m), n: int n, p: int p, after_line: int after_line, text: string text_length): bool =
  if after_line - p = g1u2i(string1_length(text)) then has_text_at(a, n, p, text) else false

(* The line a[p, after_line) starts with the text *)
fn line_starts {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}{after_line:nat | p <= after_line; after_line <= n}{text_length:nat}
  (a: !$A.arr(byte, l, m), n: int n, p: int p, after_line: int after_line, text: string text_length): bool =
  if after_line - p >= g1u2i(string1_length(text)) then has_text_at(a, n, p, text) else false

(* Line number idx of the expect, a[p, after_line): the first two lines are the function and the line, the rest are counted *)
fn count_line {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}{after_line:nat | p <= after_line; after_line <= n}
  (a: !$A.arr(byte, l, m), n: int n, p: int p, after_line: int after_line, idx: int): void =
  if idx < 2 then ()
  else let
    val among_mark = "among "
    val among_mark_length = g1u2i(string1_length(among_mark))
    val rest_at = idx - 2
    val is_among = line_starts(a, n, p, after_line, among_mark)
    val is_header_line = line_starts(a, n, p, after_line, "pattern match is nonexhaustive")
    val () = (if rest_at = 0 then !g_rest0_header := line_is(a, n, p, after_line, "pattern match is nonexhaustive:") else ())
    val () = (if rest_at = 1 then !g_rest1_among := is_among else ())
    val () = !g_rest_lines := !g_rest_lines + 1
  in
    if is_among then let
      val () = (if !g_amongs = 0 then
          !g_first_among_named := (if p + among_mark_length <= after_line then has_non_space(a, n, p + among_mark_length, after_line) else false)
        else ())
    in !g_amongs := !g_amongs + 1 end
    else if is_header_line then ()
    else if after_line = p then ()
    else !g_listed := !g_listed + 1
  end

fun count_lines {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p, idx: int): void = let
  val after_line = line_end(a, n, p)
  val () = count_line(a, n, p, after_line, idx)
in
  if after_line >= n then () else count_lines(a, n, after_line + 1, idx + 1)
end

(* Prints the listed lines joined by ", " (seen counts those printed before) *)
fun print_listed {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p, idx: int, seen: int): void = let
  val after_line = line_end(a, n, p)
  val listed = (if idx < 2 then false
    else if line_starts(a, n, p, after_line, "among ") then false
    else if line_starts(a, n, p, after_line, "pattern match is nonexhaustive") then false
    else if after_line = p then false
    else true): bool
  val () = (if listed then (if seen > 0 then print! (", ") else ()) else ())
  val () = (if listed then print_span(a, n, p, after_line) else ())
  val seen_after = (if listed then seen + 1 else seen): int
in
  if after_line >= n then () else print_listed(a, n, after_line + 1, idx + 1, seen_after)
end

(* What an expect is, against the `among` form *)
datatype expect_problem =
  | ExpectFits of ()             (* the `among` form, or nothing about a nonexhaustive match *)
  | ExpectManyAmongs of ()       (* more than one `among` line *)
  | ExpectListsConstructors of () (* constructors listed line for line *)
  | ExpectNoAmong of ()          (* no `among` line *)
  | ExpectOtherLines of ()       (* the lines after `line <n>` are not exactly the header and one `among` *)
  | ExpectAmongNamesNone of ()   (* an `among` that names no constructor *)

fn expect_problem_of {l:agz}{m:pos}{n:nat | n <= m} (a: !$A.arr(byte, l, m), n: int n): expect_problem =
  if ~has_text_from(a, n, 0, "pattern match is nonexhaustive") then ExpectFits()
  else let
    val text_end = trim_newlines(a, n)
    val () = reset_counts()
    val () = count_lines(a, text_end, 0, 0)
  in
    if !g_amongs > 1 then ExpectManyAmongs()
    else if !g_listed > 0 then ExpectListsConstructors()
    else if !g_amongs = 0 then ExpectNoAmong()
    else if ~(!g_rest_lines = 2 && !g_rest0_header && !g_rest1_among) then ExpectOtherLines()
    else if ~(!g_first_among_named) then ExpectAmongNamesNone()
    else ExpectFits()
  end

fn say_problem {l:agz}{m:pos}{n:nat | n <= m} (a: !$A.arr(byte, l, m), n: int n, problem: expect_problem): void =
  case+ problem of
  | ExpectFits() => ()
  | ExpectManyAmongs() => println! (!g_amongs, " `among` lines: a fixture is about one constructor")
  | ExpectListsConstructors() => let
      val () = print! ("lists ", !g_listed, " constructor(s) of a nonexhaustive match line for line (")
      val () = print_listed(a, trim_newlines(a, n), 0, 0, 0)
    in println! ("): adding a constructor to the datatype breaks it; write `among <Constructor>` for the one it is about") end
  | ExpectNoAmong() => println! ("a nonexhaustive match without an `among <Constructor>` line")
  | ExpectOtherLines() => println! ("the lines after `line <n>` are not exactly `pattern match is nonexhaustive:` and `among <Constructor>`")
  | ExpectAmongNamesNone() => println! ("`among` names no constructor")

val g_count = ref<int>(0)
val g_refused = ref<int>(0)

fn refusal {l:agz}{name_length:nat | name_length < 1024} (name: !$A.arr(byte, l, 1024), name_length: int name_length): void = let
  val () = print! ("reject/")
  val () = print_span(name, 1024, 0, name_length)
  val () = print! (": ")
  val () = !g_refused := !g_refused + 1
in () end

(* The refusal of reject/<name> and why *)
fn refused_with {l:agz}{m:pos}{n:nat | n <= m}{ln:agz}{name_length:nat | name_length < 1024}
  (a: !$A.arr(byte, l, m), n: int n, name: !$A.arr(byte, ln, 1024), name_length: int name_length, problem: expect_problem): void = let
  val () = refusal(name, name_length)
in say_problem(a, n, problem) end

(* reject/<name>/expect of the fixtures directory dir[0, dir_length) *)
fn judge_one {ld:agz}{dir_length:nat | dir_length <= 4096}{ln:agz}{name_length:nat | name_length < 1024}
  (dir: !$A.arr(byte, ld, 4096), dir_length: int dir_length, name: !$A.arr(byte, ln, 1024), name_length: int name_length): void = let
  val path = new_path()
  val after_reject = path_join_bytes(path, path_fits(0), dir, dir_length, "reject")
  val after_slash = path_add_text(path, after_reject, "/")
  val after_name = path_add_bytes(path, after_slash, name, name_length)
in
  case+ path_add_text(path, after_name, "/expect") of
  | ~path_does_not_fit() => let
    val () = $A.free<byte>(path)
    val () = !g_count := !g_count + 1
    val () = refusal(name, name_length)
  in println! ("the path of its expect does not fit in 8191 bytes") end
  | ~path_fits(_) =>
    case+ read_small(path) of
    | ~small_absent() => ()
    | ~small_too_large() => let
        val () = !g_count := !g_count + 1
        val () = refusal(name, name_length)
      in println! ("the expect is larger than 65536 bytes: it is not read") end
    | ~small_unreadable(e) => let
        val () = !g_count := !g_count + 1
        val () = refusal(name, name_length)
      in println! ("the expect cannot be read: ", $F.io_error_text(e)) end
    | ~small_ok(a, n) => let
        val () = !g_count := !g_count + 1
        val problem = expect_problem_of(a, n)
        val () = (case+ problem of
          | ExpectFits() => ()
          | ExpectManyAmongs() => refused_with(a, n, name, name_length, problem)
          | ExpectListsConstructors() => refused_with(a, n, name, name_length, problem)
          | ExpectNoAmong() => refused_with(a, n, name, name_length, problem)
          | ExpectOtherLines() => refused_with(a, n, name, name_length, problem)
          | ExpectAmongNamesNone() => refused_with(a, n, name, name_length, problem))
      in $A.free<byte>(a) end
end

fun judge_all {ld:agz}{dir_length:nat | dir_length <= 4096}{n:nat}{i:nat | i <= n} .<n - i>.
  (dir: !$A.arr(byte, ld, 4096), dir_length: int dir_length, entries: !$F.entries(n), n: int n, i: int i): void =
  if i >= n then ()
  else let
    val @(name, name_length) = entry_name(entries, i)
    val () = (if is_dot_name(name, name_length) then () else judge_one(dir, dir_length, name, name_length))
    val () = $A.free<byte>(name)
  in judge_all(dir, dir_length, entries, n, i + 1) end

fn run_dir {ld:agz}{dir_length:nat | dir_length <= 4096} (dir: !$A.arr(byte, ld, 4096), dir_length: int dir_length): void = let
  val path = new_path()
in
  case+ path_join_bytes(path, path_fits(0), dir, dir_length, "reject") of
  | ~path_does_not_fit() => let
    val () = $A.free<byte>(path)
    val () = println! ("reject: the path does not fit in 8191 bytes")
  in !g_refused := !g_refused + 1 end
  | ~path_fits(_) =>
    case+ read_directory(path) of
    | ~$R.err(e) => (case+ e of
        | $F.NotFound() => ()
        | $F.NotADirectory() => ()
        | _ => let
            val () = println! ("reject: cannot list the directory: ", $F.io_error_text(e))
          in !g_refused := !g_refused + 1 end)
    | ~$R.ok(entries) => let
        val n = $F.entries_count(entries)
        val () = judge_all(dir, dir_length, entries, n, 0)
      in $F.entries_free(entries) end
end

(* The run on the arguments: true when it ran and refused nothing *)
fn run_args {l:agz}{n:nat | n <= 4096} (args: !$A.arr(byte, l, 4096), n: int n): bool =
  if n >= 4096 then let
    val () = println! ("the arguments are longer than 4095 bytes")
  in false end
  else let
    val dir_start = arg_start(args, n, 0, 1)
  in
    if dir_start >= n then let
      val () = println! ("usage: among <dir with reject/>")
    in false end
    else let
      val dir_end = arg_end(args, n, dir_start)
      val @(dir, dir_length) = arg_copy(args, n, dir_start, dir_end)
      val () = run_dir(dir, dir_length)
      val () = $A.free<byte>(dir)
      val () = println! (!g_count, " expects, ", !g_refused, " refused")
    in !g_refused = 0 end
  end

fn run_main {l:agz} (args: $A.arr(byte, l, 4096)): bool = let
  val passed = (case+ $E.args_read(args, 4096) of
    | ~$R.none() => let
        val () = println! ("usage: among <dir with reject/>")
      in false end
    | ~$R.some(n) => run_args(args, n)): bool
  val () = $A.free<byte>(args)
in passed end

(* The exit status is 1 when anything was refused or the arguments were wrong, as among.py's *)
implement main0 () = if run_main($A.alloc<byte>(4096)) then () else exit_void(1)
