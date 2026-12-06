#target native

#include "share/atspre_staload.hats"

#use array as A
#use env as E
#use result as R

staload "lint_text.sats"
staload "proofs_text.sats"
staload "proofs_store.sats"
staload "proofs_analyse.sats"
staload "proofs_verdicts.sats"
staload "proofs_sources.sats"
staload "proofs_rows.sats"

(* The proofs audit of quire (keyword: proofs audit, quire#1208, which ported it from python to bats; its cases
   are the trees of tests/static/proofs-audit, run by tests/static/run.sh). It lists the arithmetic in proofs that
   can make the 32-bit solver's context contradictory (quire#594), and checks that each HIGH row has a verdict in
   tests/static/proofs_audit_verdicts.txt whose fixtures are there.

   usage: proofs_audit [--fail-on high|medium|low] --verdicts FILE --fixtures DIR [--lock bats.lock --repository DIR]
          <dir-or-file-or-archive>...

   It ends with status 1 (the prelude's exit_void, as the other lints) when the run fails: a row at or over the
   severity --fail-on names that is not a HIGH row with a verdict, a bad verdict, or a failure (a source it cannot
   audit, a full store, a wrong argument), each said where it happens; the last line of a failing run is then
   `FAILED: <n> failing`, and that of a passing one `<n> verdicts used, <m> rows without one, <b> bad verdicts`.
   What differs from the python: --verdicts and --fixtures are required (a binary has no directory of its own to
   find them in); --summary, --keys and --work are gone (nobody called them; archive members are inflated in
   memory); an option that is not known is an error, not a target; a target is printed as it is given (the python
   printed it through Path, which drops a doubled slash); the FAILED line is new, and `# not in the repository` goes
   to standard output, as the rest.

   Bounds: the arguments are at most TEXT_BYTES - 1 bytes; a source, a lock and an archive at most TEXT_BYTES bytes,
   the verdicts file at most VERDICTS_FILE_MOST, and the strings the run keeps at most TEXT_BYTES - STRINGS_FIRST
   bytes; each table is a list as long as its input. *)

(* The word of an argument, and what the argument after an option is *)
datatype option_word =
  | word_fail_on of ()
  | word_lock of ()
  | word_repository of ()
  | word_verdicts of ()
  | word_fixtures of ()
  | word_unknown of ()
  | word_target of ()

(* A path an option gives, a string of the store *)
typedef given = @{given= bool, path= span}

val g_fail_on = ref<failing_level>(fail_on_nothing())
val g_lock = ref<given>(@{given= false, path= @(0, 0)})
val g_repository = ref<given>(@{given= false, path= @(0, 0)})
val g_verdicts = ref<given>(@{given= false, path= @(0, 0)})
val g_fixtures = ref<given>(@{given= false, path= @(0, 0)})

macdef USAGE = "usage: proofs_audit [--fail-on high|medium|low] --verdicts FILE --fixtures DIR [--lock bats.lock --repository DIR] <dir-or-file-or-archive>..."

fn usage (): void = let
  val () = println! (USAGE)
in note_failure() end

fn word_of {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat | p <= upto}
  (args: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto): option_word =
  if text_is(args, n, p, upto, "--fail-on") then word_fail_on()
  else if text_is(args, n, p, upto, "--lock") then word_lock()
  else if text_is(args, n, p, upto, "--repository") then word_repository()
  else if text_is(args, n, p, upto, "--verdicts") then word_verdicts()
  else if text_is(args, n, p, upto, "--fixtures") then word_fixtures()
  else if text_at(args, n, p, upto, "--") then word_unknown()
  else word_target()

fn set_fail_on {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat | p <= upto}
  (args: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto): void =
  if text_is(args, n, p, upto, "high") || text_is(args, n, p, upto, "HIGH") then !g_fail_on := fail_on_high()
  else if text_is(args, n, p, upto, "medium") || text_is(args, n, p, upto, "MEDIUM") then !g_fail_on := fail_on_medium()
  else if text_is(args, n, p, upto, "low") || text_is(args, n, p, upto, "LOW") then !g_fail_on := fail_on_low()
  else let
    val () = print! ("--fail-on takes high, medium or low: ")
    val () = print_span(args, n, p, upto)
    val () = println! ()
  in note_failure() end

(* The argument args[p, upto) as what `awaiting` says it is: a target, or the value of an option *)
fn take_argument {l,ls,lc,la:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat | p <= upto}
  (args: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto, awaiting: option_word,
   store: !$A.arr(byte, ls, TEXT_BYTES), xs: &sources >> sources, chunk: !$A.arr(byte, lc, CHUNK_BYTES),
   archive: !$A.arr(byte, la, TEXT_BYTES)): void =
  case+ awaiting of
  | word_fail_on() => set_fail_on(args, n, p, upto)
  | word_unknown() => ()
  | _ =>
    (case+ keep_range(store, args, n, p, upto) of
     | ~kept_none() => ()
     | ~kept_span(path) =>
       (case+ awaiting of
        | word_lock() => !g_lock := @{given= true, path= path}
        | word_repository() => !g_repository := @{given= true, path= path}
        | word_verdicts() => !g_verdicts := @{given= true, path= path}
        | word_fixtures() => !g_fixtures := @{given= true, path= path}
        | _ => add_target(store, xs, path, chunk, archive)))

(* The argument args[p, upto), when nothing awaits a value: an option (which then awaits its value) or a target *)
fn read_word {l,ls,lc,la:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat | p <= upto}
  (args: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto,
   store: !$A.arr(byte, ls, TEXT_BYTES), xs: &sources >> sources, chunk: !$A.arr(byte, lc, CHUNK_BYTES),
   archive: !$A.arr(byte, la, TEXT_BYTES)): option_word =
  case+ word_of(args, n, p, upto) of
  | word_target() => let
      val () = take_argument(args, n, p, upto, word_target(), store, xs, chunk, archive)
    in word_target() end
  | word_unknown() => let
      val () = print! ("an option that is not known: ")
      val () = print_span(args, n, p, upto)
      val () = println! ()
      val () = note_failure()
    in word_target() end
  | option => option

(* The argument args[p, upto) as what `awaiting` says: an option's value, or (word_target) an option or a target; what
   the argument after it is *)
fn take_next {l,ls,lc,la:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat | p <= upto}
  (args: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto, awaiting: option_word,
   store: !$A.arr(byte, ls, TEXT_BYTES), xs: &sources >> sources, chunk: !$A.arr(byte, lc, CHUNK_BYTES),
   archive: !$A.arr(byte, la, TEXT_BYTES)): option_word =
  case+ awaiting of
  | word_target() => read_word(args, n, p, upto, store, xs, chunk, archive)
  | _ => let
      val () = take_argument(args, n, p, upto, awaiting, store, xs, chunk, archive)
    in word_target() end

(* The arguments from p; `awaiting` is the option whose value the one at p is, or word_target *)
fun arguments_loop {l,ls,lc,la:agz}{n:nat | n <= TEXT_BYTES}{p:nat | p <= n} .<n - p>.
  (args: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, awaiting: option_word,
   store: !$A.arr(byte, ls, TEXT_BYTES), xs: &sources >> sources, chunk: !$A.arr(byte, lc, CHUNK_BYTES),
   archive: !$A.arr(byte, la, TEXT_BYTES)): void =
  if p >= n then (case+ awaiting of word_target() => () | _ => usage())
  else let
    val upto = arg_end(args, n, p)
    val next = take_next(args, n, p, upto, awaiting, store, xs, chunk, archive)
  in
    if upto >= n then (case+ next of word_target() => () | _ => usage())
    else arguments_loop(args, n, upto + 1, next, store, xs, chunk, archive)
  end

fun copy_loop {l,lt:agz}{n:nat | n <= VERDICTS_FILE_MOST}{i:nat | i <= n} .<n - i>.
  (store: !$A.arr(byte, l, TEXT_BYTES), text: !$A.arr(byte, lt, TEXT_BYTES), n: int n, i: int i): void =
  if i >= n then ()
  else let
    val () = $A.set<byte>(store, i, $A.get<byte>(text, i))
  in copy_loop(store, text, n, i + 1) end

(* The verdicts file, read into the store's first region, and its verdicts; the bad verdicts *)
fn load_verdicts {l,lc,lt:agz} (store: !$A.arr(byte, l, TEXT_BYTES), verdicts: &verdicts >> verdicts,
  chunk: !$A.arr(byte, lc, CHUNK_BYTES), text: !$A.arr(byte, lt, TEXT_BYTES)): bad_verdicts = let
  val file = !g_verdicts
  val fixtures = !g_fixtures
in
  if ~file.given || ~fixtures.given then let
    val () = usage()
  in bad_none() end
  else case+ read_text(store, file.path, chunk, text) of
  | ~read_done(n) =>
    if n > VERDICTS_FILE_MOST then let
      val () = refuse(store, file.path, "the verdicts file is larger than 262144 bytes")
    in bad_none() end
    else let
      val () = copy_loop(store, text, n, 0)
    in read_verdicts(store, n, fixtures.path, verdicts) end
  | ~read_absent() => let
      val () = refuse(store, file.path, "the verdicts file is not there")
    in bad_none() end
  | ~read_too_large() => let
      val () = refuse(store, file.path, "the verdicts file is larger than 262144 bytes")
    in bad_none() end
  | ~read_unreadable() => let
      val () = refuse(store, file.path, "the verdicts file cannot be read")
    in bad_none() end
end

fn load_lock {l,lc,la,lt:agz} (store: !$A.arr(byte, l, TEXT_BYTES), xs: &sources >> sources, chunk: !$A.arr(byte, lc, CHUNK_BYTES),
  archive: !$A.arr(byte, la, TEXT_BYTES), text: !$A.arr(byte, lt, TEXT_BYTES)): void = let
  val lock = !g_lock
  val repository = !g_repository
in
  if ~lock.given then ()
  else if ~repository.given then usage()
  else add_lock(store, xs, lock.path, repository.path, text, chunk, archive)
end

(* A source that cannot be read is said in the first pass, and counted once *)
fn cannot_read {l:agz} (store: !$A.arr(byte, l, TEXT_BYTES), label: span, pass: severity, why: string): void =
  if is_high(pass) then let
    val () = print! ("# cannot audit ")
    val () = print_text_span(store, label)
    val () = println! (": ", why)
  in note_failure() end
  else ()

fn audit_read {l,lt,lc:agz} (store: !$A.arr(byte, l, TEXT_BYTES), verdicts: &verdicts >> verdicts, missing: &keys >> keys,
  scopes: &scopes >> scopes, names: source_names, read: text_read, text: !$A.arr(byte, lt, TEXT_BYTES),
  clean: !$A.arr(byte, lc, TEXT_BYTES), pass: severity): void =
  case+ read of
  | ~read_done(n) => let
      val source = @{label= names.label, scope= names.scope, file= names.file}: source_label
    in audit_text(store, verdicts, missing, scopes, source, text, n, clean, pass) end
  | ~read_absent() => cannot_read(store, names.label, pass, "it is not there")
  | ~read_too_large() => cannot_read(store, names.label, pass, "it is larger than 1048576 bytes")
  | ~read_unreadable() => cannot_read(store, names.label, pass, "it cannot be read")

(* The rows of the pass's severity of every source, in the order of their labels *)
fun sources_loop {l,lc,la,lt,lk:agz}{n:nat} .<n>.
  (store: !$A.arr(byte, l, TEXT_BYTES), xs: !sources(n), verdicts: &verdicts >> verdicts, missing: &keys >> keys,
   scopes: &scopes >> scopes, chunk: !$A.arr(byte, lc, CHUNK_BYTES), archive: !$A.arr(byte, la, TEXT_BYTES),
   text: !$A.arr(byte, lt, TEXT_BYTES), clean: !$A.arr(byte, lk, TEXT_BYTES), pass: severity): void =
  case+ xs of
  | sources_none() => ()
  | source_file(names, path, rest) => let
      val () = audit_read(store, verdicts, missing, scopes, names, read_text(store, path, chunk, text), text, clean, pass)
    in sources_loop(store, rest, verdicts, missing, scopes, chunk, archive, text, clean, pass) end
  | source_member(names, path, place, rest) => let
      val () = audit_read(store, verdicts, missing, scopes, names, read_member(store, path, place, chunk, archive, text), text, clean, pass)
    in sources_loop(store, rest, verdicts, missing, scopes, chunk, archive, text, clean, pass) end

(* The run over the arguments args[0, n): true when it passes *)
fn run {l:agz}{n:nat | n <= TEXT_BYTES} (args: !$A.arr(byte, l, TEXT_BYTES), n: int n): bool = let
  val store = store_new()
  val chunk = $A.alloc<byte>(CHUNK_BYTES)
  val archive = $A.alloc<byte>(TEXT_BYTES)
  val text = $A.alloc<byte>(TEXT_BYTES)
  val clean = $A.alloc<byte>(TEXT_BYTES)
  var xs: sources = sources_none()
  var verdicts: verdicts = verdicts_none()
  var missing: keys = keys_none()
  var scopes: scopes = scopes_none()
  val () = arguments_loop(args, n, arg_start(args, n, 0, NEXT_ARGUMENT), word_target(), store, xs, chunk, archive)
  val bad = load_verdicts(store, verdicts, chunk, text)
  val () = load_lock(store, xs, chunk, archive, text)
  val () = sources_loop(store, xs, verdicts, missing, scopes, chunk, archive, text, clean, severity_high())
  val () = sources_loop(store, xs, verdicts, missing, scopes, chunk, archive, text, clean, severity_medium())
  val () = sources_loop(store, xs, verdicts, missing, scopes, chunk, archive, text, clean, severity_low())
  val file = !g_verdicts
  val passed = report(store, verdicts, missing, scopes, bad, file.path, !g_fail_on)
  val () = bad_free(bad)
  val () = sources_free(xs)
  val () = verdicts_free(verdicts)
  val () = keys_free(missing)
  val () = scopes_free(scopes)
  val () = $A.free<byte>(chunk)
  val () = $A.free<byte>(archive)
  val () = $A.free<byte>(text)
  val () = $A.free<byte>(clean)
  val () = $A.free<byte>(store)
in passed end

fn run_main (): bool = let
  val args = $A.alloc<byte>(TEXT_BYTES)
in
  case+ $E.args_read(args, TEXT_BYTES) of
  | ~$R.none() => let
      val () = println! ("the arguments cannot be read")
      val () = $A.free<byte>(args)
    in false end
  | ~$R.some(n) =>
    if n >= TEXT_BYTES then let
      val () = println! ("the arguments are more than ", TEXT_BYTES - 1, " bytes")
      val () = $A.free<byte>(args)
    in false end
    else let
      val passed = run(args, n)
      val () = $A.free<byte>(args)
    in passed end
end

implement main0 () = if run_main() then () else exit_void(1)
