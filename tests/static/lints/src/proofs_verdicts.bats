#target native

#include "share/atspre_staload.hats"

#use array as A
#use file as F

staload "lint_text.sats"
staload "proofs_text.sats"
staload "proofs_store.sats"

(* The verdicts of the HIGH rows (keyword: proofs audit, quire#1208, quire#840 and #841; the python audit's
   read_verdicts). A line is `scope | file | proof | kind | fixtures | reason`; the verdicts file is in the store's
   first region, so its fields are spans of the store. The fixtures a verdict names must be files of the reject
   directory, as `<name>.dats` and `<name>.expect`, or an `issue:` of bats-lang. A line that does not hold is a bad
   verdict, told after the rows. The verdicts are kept in the order of their keys, which is the order the report
   tells them in; the bad verdicts in the order of the lines. *)

(* The key of a row and of a verdict: the scope (`quire`, or a package's name), the file, the proof (the declaration
   the row is in) and the kind *)
#pub typedef key = @{scope= span, file= span, proof= span, kind= span}

#pub fn order_keys {l:agz} (store: !$A.arr(byte, l, TEXT_BYTES), first: key, second: key): order

implement order_keys (store, first, second) =
  case+ order_spans(store, first.scope, second.scope) of
  | order_same() => (case+ order_spans(store, first.file, second.file) of
    | order_same() => (case+ order_spans(store, first.proof, second.proof) of
      | order_same() => order_spans(store, first.kind, second.kind)
      | order_before() => order_before()
      | order_after() => order_after())
    | order_before() => order_before()
    | order_after() => order_after())
  | order_before() => order_before()
  | order_after() => order_after()

#pub fn print_key {l:agz} (store: !$A.arr(byte, l, TEXT_BYTES), key: key): void

implement print_key (store, key) = let
  val () = print_text_span(store, key.scope)
  val () = print! (" | ")
  val () = print_text_span(store, key.file)
  val () = print! (" | ")
  val () = print_text_span(store, key.proof)
  val () = print! (" | ")
in print_text_span(store, key.kind) end

(* The verdicts, each with its evidence (the fixtures field) and whether a row has used it *)
#pub datavtype verdicts(int) =
  | verdicts_none(0) of ()
  | {n:nat} verdicts_more(n + 1) of (key, span, bool, verdicts(n))

#pub vtypedef verdicts = [n:nat] verdicts(n)

fun verdicts_free_loop {n:nat} .<n>. (verdicts: verdicts(n)): void =
  case+ verdicts of
  | ~verdicts_none() => ()
  | ~verdicts_more(_, _, _, rest) => verdicts_free_loop(rest)

#pub fn verdicts_free (verdicts: verdicts): void

implement verdicts_free (verdicts) = verdicts_free_loop(verdicts)

(* The bad verdicts, each with its line *)
#pub datavtype bad_verdicts(int) =
  | bad_none(0) of ()
  | {n:nat} bad_form(n + 1) of (int, span, bad_verdicts(n))          (* not six fields, or one of them empty: the line *)
  | {n:nat} bad_second(n + 1) of (int, key, bad_verdicts(n))         (* a second verdict for the key *)
  | {n:nat} bad_issue(n + 1) of (int, span, bad_verdicts(n))         (* an issue that is not of bats-lang *)
  | {n:nat} bad_fixture(n + 1) of (int, span, string, bad_verdicts(n)) (* a fixture's file (the name and the suffix) not there *)

#pub vtypedef bad_verdicts = [n:nat] bad_verdicts(n)

fun bad_free_loop {n:nat} .<n>. (bad: bad_verdicts(n)): void =
  case+ bad of
  | ~bad_none() => ()
  | ~bad_form(_, _, rest) => bad_free_loop(rest)
  | ~bad_second(_, _, rest) => bad_free_loop(rest)
  | ~bad_issue(_, _, rest) => bad_free_loop(rest)
  | ~bad_fixture(_, _, _, rest) => bad_free_loop(rest)

#pub fn bad_free (bad: bad_verdicts): void

implement bad_free (bad) = bad_free_loop(bad)

fun bad_count_loop {n:nat} .<n>. (bad: !bad_verdicts(n)): int n =
  case+ bad of
  | bad_none() => 0
  | bad_form(_, _, rest) => 1 + bad_count_loop(rest)
  | bad_second(_, _, rest) => 1 + bad_count_loop(rest)
  | bad_issue(_, _, rest) => 1 + bad_count_loop(rest)
  | bad_fixture(_, _, _, rest) => 1 + bad_count_loop(rest)

#pub fn bad_count {n:nat} (bad: !bad_verdicts(n)): int n

implement bad_count (bad) = bad_count_loop(bad)

fun bad_turn_loop {m,k:nat} .<m>. (bad: bad_verdicts(m), turned: bad_verdicts(k)): bad_verdicts(m + k) =
  case+ bad of
  | ~bad_none() => turned
  | ~bad_form(line, text, rest) => bad_turn_loop(rest, bad_form(line, text, turned))
  | ~bad_second(line, key, rest) => bad_turn_loop(rest, bad_second(line, key, turned))
  | ~bad_issue(line, item, rest) => bad_turn_loop(rest, bad_issue(line, item, turned))
  | ~bad_fixture(line, item, suffix, rest) => bad_turn_loop(rest, bad_fixture(line, item, suffix, turned))

(* ============================================================
   The verdicts in the order of their keys
   ============================================================ *)

(* The verdict put in its place by key, or the list as it was when the key has one already *)
fun insert_loop {l:agz}{n:nat} .<n>. (store: !$A.arr(byte, l, TEXT_BYTES), verdicts: verdicts(n), key: key, evidence: span)
  : [m:nat] @(bool, verdicts(m)) =
  case+ verdicts of
  | ~verdicts_none() => @(true, verdicts_more(key, evidence, false, verdicts_none()))
  | ~verdicts_more(other, other_evidence, used, rest) =>
    (case+ order_keys(store, key, other) of
     | order_before() => @(true, verdicts_more(key, evidence, false, verdicts_more(other, other_evidence, used, rest)))
     | order_same() => @(false, verdicts_more(other, other_evidence, used, rest))
     | order_after() => let
         val @(inserted, more) = insert_loop(store, rest, key, evidence)
       in @(inserted, verdicts_more(other, other_evidence, used, more)) end)

#pub datavtype verdict_found =
  | verdict_with of (span)  (* the verdict's evidence *)
  | verdict_without of ()

fun use_loop {l:agz}{n:nat} .<n>. (store: !$A.arr(byte, l, TEXT_BYTES), verdicts: verdicts(n), key: key): @(verdict_found, verdicts(n)) =
  case+ verdicts of
  | ~verdicts_none() => @(verdict_without(), verdicts_none())
  | ~verdicts_more(other, evidence, used, rest) =>
    (case+ order_keys(store, key, other) of
     | order_same() => @(verdict_with(evidence), verdicts_more(other, evidence, true, rest))
     | order_before() => let
         val @(found, more) = use_loop(store, rest, key)
       in @(found, verdicts_more(other, evidence, used, more)) end
     | order_after() => let
         val @(found, more) = use_loop(store, rest, key)
       in @(found, verdicts_more(other, evidence, used, more)) end)

(* The verdict of the key, marked as used *)
#pub fn use_verdict {l:agz} (store: !$A.arr(byte, l, TEXT_BYTES), verdicts: &verdicts >> verdicts, key: key): verdict_found

implement use_verdict (store, verdicts, key) = let
  val @(found, more) = use_loop(store, verdicts, key)
in verdicts := more; found end

(* ============================================================
   The evidence: items separated by commas
   ============================================================ *)

(* The file `<fixtures>/<item><suffix>` is there; a path longer than PATH_ROOM is not one (it is longer than any
   path the system opens: the system's path limit) *)
fn fixture_exists {l:agz}{length:nat} (store: !$A.arr(byte, l, TEXT_BYTES), fixtures: span, item: span, suffix: string length): bool = let
  val path = new_path()
  val after_dir = path_add_span(path, path_fits(0), store, fixtures)
  val after_slash = path_add_text(path, after_dir, "/")
  val after_item = path_add_span(path, after_slash, store, item)
  val after_suffix = path_add_text(path, after_item, suffix)
in
  case+ after_suffix of
  | ~path_does_not_fit() => let
      val () = $A.free<byte>(path)
    in false end
  | ~path_fits(_) => let
      val @(frozen, borrowed) = $A.freeze<byte>(path)
      val there = $F.file_exists(borrowed, PATH_ARRAY)
      val () = $A.drop<byte>(frozen, borrowed)
      val () = $A.free<byte>($A.thaw<byte>(frozen))
    in there end
end

fn judge_item {l:agz} (store: !$A.arr(byte, l, TEXT_BYTES), fixtures: span, line: int, item: span, bad: bad_verdicts): bad_verdicts =
  if span_begins(store, item, "issue:") then
    (if span_begins(store, item, "issue:https://github.com/bats-lang/") then bad else bad_issue(line, item, bad))
  else let
    val after_dats = (if fixture_exists(store, fixtures, item, ".dats") then bad else bad_fixture(line, item, ".dats", bad)): bad_verdicts
  in
    if fixture_exists(store, fixtures, item, ".expect") then after_dats else bad_fixture(line, item, ".expect", after_dats)
  end

fun items_loop {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat | p <= upto} .<upto - p>.
  (store: !$A.arr(byte, l, TEXT_BYTES), n: int n, fixtures: span, line: int, p: int p, upto: int upto, bad: bad_verdicts): bad_verdicts = let
  val comma = find_byte(store, n, p, upto, BYTE_COMMA)
  val at = skip_spaces(store, n, p, comma)
  val stop = trim_spaces(store, n, at, comma)
  val judged = (if stop > at then judge_item(store, fixtures, line, @(at, stop), bad) else bad): bad_verdicts
in
  if comma >= upto then judged else items_loop(store, n, fixtures, line, comma + 1, upto, judged)
end

(* ============================================================
   One line
   ============================================================ *)

(* The field of the line from p to the next `|` (or the line's end): its span, stripped, and where it stops *)
fn field_at {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat | p <= upto}
  (store: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto)
  : [at,stop,pipe:nat | p <= at; at <= stop; stop <= pipe; pipe <= upto] @(int at, int stop, int pipe) = let
  val pipe = find_byte(store, n, p, upto, BYTE_PIPE)
  val at = skip_spaces(store, n, p, pipe)
  val stop = trim_spaces(store, n, at, pipe)
in @(at, stop, pipe) end

datavtype line_fields =
  | six_fields of (key, span)  (* the key, and the evidence *)
  | not_six_fields of ()

(* The six fields of the line [p, upto), each not empty *)
fn fields_of {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat | p <= upto}
  (store: !$A.arr(byte, l, TEXT_BYTES), n: int n, p: int p, upto: int upto): line_fields = let
  val @(scope_at, scope_stop, first) = field_at(store, n, p, upto)
in
  if first >= upto then not_six_fields() else let
  val @(file_at, file_stop, second) = field_at(store, n, first + 1, upto)
in
  if second >= upto then not_six_fields() else let
  val @(proof_at, proof_stop, third) = field_at(store, n, second + 1, upto)
in
  if third >= upto then not_six_fields() else let
  val @(kind_at, kind_stop, fourth) = field_at(store, n, third + 1, upto)
in
  if fourth >= upto then not_six_fields() else let
  val @(evidence_at, evidence_stop, fifth) = field_at(store, n, fourth + 1, upto)
in
  if fifth >= upto then not_six_fields() else let
  val @(reason_at, reason_stop, sixth) = field_at(store, n, fifth + 1, upto)
in
  if sixth < upto then not_six_fields()
  else if scope_stop <= scope_at || file_stop <= file_at || proof_stop <= proof_at || kind_stop <= kind_at
          || evidence_stop <= evidence_at || reason_stop <= reason_at then not_six_fields()
  else six_fields(@{scope= @(scope_at, scope_stop), file= @(file_at, file_stop), proof= @(proof_at, proof_stop),
                    kind= @(kind_at, kind_stop)}, @(evidence_at, evidence_stop))
end end end end end end

fn judge_line {l:agz}{n:nat | n <= TEXT_BYTES}{upto:nat | upto <= n}{p:nat | p <= upto}
  (store: !$A.arr(byte, l, TEXT_BYTES), n: int n, fixtures: span, line: int, p: int p, upto: int upto,
   verdicts: &verdicts >> verdicts, bad: bad_verdicts): bad_verdicts = let
  val first = skip_spaces(store, n, p, upto)
in
  if first >= upto then bad
  else if byte_in(store, n, first) = BYTE_HASH then bad
  else case+ fields_of(store, n, p, upto) of
  | ~not_six_fields() => bad_form(line, @(p, upto), bad)
  | ~six_fields(key, evidence) => let
      val @(inserted, more) = insert_loop(store, verdicts, key, evidence)
      val () = verdicts := more
    in
      if inserted then let
        val @(evidence_at, evidence_upto) = evidence
      in items_loop(store, TEXT_BYTES, fixtures, line, evidence_at, evidence_upto, bad) end
      else bad_second(line, key, bad)
    end
end

fun lines_loop {l:agz}{n:nat | n <= TEXT_BYTES}{p:nat | p <= n} .<n - p>.
  (store: !$A.arr(byte, l, TEXT_BYTES), n: int n, fixtures: span, p: int p, line: int,
   verdicts: &verdicts >> verdicts, bad: bad_verdicts): bad_verdicts = let
  val upto = line_end(store, n, p)
  val judged = judge_line(store, n, fixtures, line, p, upto, verdicts, bad)
in
  if upto >= n then judged else lines_loop(store, n, fixtures, upto + 1, line + 1, verdicts, judged)
end

(* The verdicts of store[0, n), the verdicts file, whose fixtures are files of the directory `fixtures`: the
   verdicts are put in `verdicts`, and the bad verdicts are the answer, in the order of their lines *)
#pub fn read_verdicts {l:agz}{n:nat | n <= VERDICTS_FILE_MOST}
  (store: !$A.arr(byte, l, TEXT_BYTES), n: int n, fixtures: span, verdicts: &verdicts >> verdicts): bad_verdicts

implement read_verdicts (store, n, fixtures, verdicts) =
  bad_turn_loop(lines_loop(store, n, fixtures, 0, 1, verdicts, bad_none()), bad_none())
