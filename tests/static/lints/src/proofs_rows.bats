#target native

#include "share/atspre_staload.hats"

#use array as A

staload "lint_text.sats"
staload "proofs_text.sats"
staload "proofs_store.sats"
staload "proofs_scan.sats"
staload "proofs_analyse.sats"
staload "proofs_verdicts.sats"

(* The rows of the proofs audit and its report (keyword: proofs audit, quire#1208; the python audit's
   `statements`, `audit` and `main`). A source is a stripped text; its statements are the lines of its proof
   constructs and the static quantifiers of its other lines. The rows are written severity by severity (HIGH, then
   MEDIUM, then LOW), each in the order of the sources by label and then of the lines, which is the python's
   `results.sort` on (rank, label, line) made without a sort: the caller reads every source once for each
   severity. A HIGH row's key has a verdict, which it is said with, or is one of the rows without one. *)

(* The bytes of a line a row shows, and of a line a malformed verdict shows (the python's line[:100] and text[:80]) *)
macdef ROW_LINE_SHOWN = 100
macdef BAD_LINE_SHOWN = 80

val g_high_rows = ref<[count:nat] int count>(0)
val g_medium_rows = ref<[count:nat] int count>(0)
val g_low_rows = ref<[count:nat] int count>(0)
(* The HIGH rows without a verdict (the rows, not their keys) *)
val g_rows_unjudged = ref<[count:nat] int count>(0)

(* The keys of the HIGH rows without a verdict, each once, in their order *)
#pub datavtype keys(int) =
  | keys_none(0) of ()
  | {n:nat} keys_more(n + 1) of (key, keys(n))

#pub vtypedef keys = [n:nat] keys(n)

fun keys_free_loop {n:nat} .<n>. (keys: keys(n)): void =
  case+ keys of
  | ~keys_none() => ()
  | ~keys_more(_, rest) => keys_free_loop(rest)

#pub fn keys_free (keys: keys): void

implement keys_free (keys) = keys_free_loop(keys)

(* The scopes that had a row *)
#pub datavtype scopes(int) =
  | scopes_none(0) of ()
  | {n:nat} scopes_more(n + 1) of (span, scopes(n))

#pub vtypedef scopes = [n:nat] scopes(n)

fun scopes_free_loop {n:nat} .<n>. (scopes: scopes(n)): void =
  case+ scopes of
  | ~scopes_none() => ()
  | ~scopes_more(_, rest) => scopes_free_loop(rest)

#pub fn scopes_free (scopes: scopes): void

implement scopes_free (scopes) = scopes_free_loop(scopes)

(* The names of the source being audited: its label, scope and file, strings of the store *)
#pub typedef source_label = @{label= span, scope= span, file= span}

(* The declaration at the left margin that a line is in (its name, a span of the stripped text), when there is one *)
typedef enclosing = @{named= bool, name= span}

(* ============================================================
   The tables a row changes
   ============================================================ *)

fun has_scope {l:agz}{n:nat} .<n>. (store: !$A.arr(byte, l, TEXT_BYTES), scopes: !scopes(n), scope: span): bool =
  case+ scopes of
  | scopes_none() => false
  | scopes_more(other, rest) => if same_spans(store, other, scope) then true else has_scope(store, rest, scope)

fn note_scope {l:agz} (store: !$A.arr(byte, l, TEXT_BYTES), scopes: &scopes >> scopes, scope: span): void =
  if has_scope(store, scopes, scope) then ()
  else let
    val before = scopes
  in scopes := scopes_more(scope, before) end

(* The key put in its place, or the list as it was when it has the key *)
fun insert_key_loop {l:agz}{n:nat} .<n>. (store: !$A.arr(byte, l, TEXT_BYTES), keys: keys(n), key: key): [m:nat] @(bool, keys(m)) =
  case+ keys of
  | ~keys_none() => @(true, keys_more(key, keys_none()))
  | ~keys_more(other, rest) =>
    (case+ order_keys(store, key, other) of
     | order_before() => @(true, keys_more(key, keys_more(other, rest)))
     | order_same() => @(false, keys_more(other, rest))
     | order_after() => let
         val @(inserted, more) = insert_key_loop(store, rest, key)
       in @(inserted, keys_more(other, more)) end)

(* ============================================================
   A row
   ============================================================ *)

(* The evidence of a verdict: its items, stripped and joined with `, ` *)
fun evidence_loop {l:agz}{upto:nat | upto <= TEXT_BYTES}{p:nat | p <= upto} .<upto - p>.
  (store: !$A.arr(byte, l, TEXT_BYTES), p: int p, upto: int upto, first: bool): void = let
  val comma = find_byte(store, TEXT_BYTES, p, upto, BYTE_COMMA)
  val at = skip_spaces(store, TEXT_BYTES, p, comma)
  val stop = trim_spaces(store, TEXT_BYTES, at, comma)
  val printed = (if stop > at then let
      val () = (if first then () else print! (", "))
      val () = print_span(store, TEXT_BYTES, at, stop)
    in true end
    else false): bool
in
  if comma >= upto then () else evidence_loop(store, comma + 1, upto, first && ~printed)
end

(* The detail of a row, as its finding has it *)
datavtype detail =
  | detail_count of (int)
  | detail_one of (span)
  | detail_two of (span, span)

fn print_detail {lc:agz} (clean: !$A.arr(byte, lc, TEXT_BYTES), kind: finding_kind, part: detail): void =
  case+ part of
  | ~detail_count(count) => print! (count, " divisions in one line")
  | ~detail_one(first) => print_text_span(clean, first)
  | ~detail_two(first, second) => let
      val () = print_text_span(clean, first)
      val () = (case+ kind of
        | kind_const_coeff() => print! (" * ")
        | kind_nonlinear() => print! (" * ")
        | kind_nested() => print! (" ")
        | kind_var_divisor() => print! (" ")
        | kind_wide_divisor() => print! (" ")
        | kind_divides() => print! (" ")
        | kind_wide_literal() => print! (" ")
        | kind_wide_coeff() => print! (" ")
        | kind_edge() => print! (" "))
    in print_text_span(clean, second) end

(* The key of a HIGH row, its proof and kind kept in the store; said with its verdict, or kept as a row without one.
   The strings kept only to look the key up are given back *)
fn judge_row {l,lc:agz} (store: !$A.arr(byte, l, TEXT_BYTES), verdicts: &verdicts >> verdicts, missing: &keys >> keys,
  source: source_label, clean: !$A.arr(byte, lc, TEXT_BYTES), proof: enclosing, kind: finding_kind): void = let
  val mark = store_mark()
  val @(name_at, name_upto) = proof.name
  val proof_kept = (if proof.named then keep_range(store, clean, TEXT_BYTES, name_at, name_upto) else keep_text(store, "-")): kept
in
  case+ proof_kept of
  | ~kept_none() => ()
  | ~kept_span(proof_span) =>
    (case+ keep_text(store, kind_name(kind)) of
     | ~kept_none() => ()
     | ~kept_span(kind_span) => let
         val key = @{scope= source.scope, file= source.file, proof= proof_span, kind= kind_span}: key
       in
         case+ use_verdict(store, verdicts, key) of
         | ~verdict_with(evidence) => let
             val () = store_rewind(mark)
             val () = print! ("   => verdict: ")
             val @(evidence_at, evidence_upto) = evidence
           in evidence_loop(store, evidence_at, evidence_upto, true) end
         | ~verdict_without() => let
             val () = !g_rows_unjudged := !g_rows_unjudged + 1
             val () = print! ("   => NO VERDICT for ")
             val () = print_key(store, key)
             val @(inserted, more) = insert_key_loop(store, missing, key)
             val () = missing := more
           in if inserted then () else store_rewind(mark) end
       end)
end

fn count_row (severity: severity): void =
  case+ severity of
  | severity_high() => !g_high_rows := !g_high_rows + 1
  | severity_medium() => !g_medium_rows := !g_medium_rows + 1
  | severity_low() => !g_low_rows := !g_low_rows + 1

(* `{severity:6} {kind:13} {label}:{number} {proof}: {detail}   | {line[:100]}{note}` *)
fn print_row {l,lc:agz} (store: !$A.arr(byte, l, TEXT_BYTES), verdicts: &verdicts >> verdicts, missing: &keys >> keys,
  scopes: &scopes >> scopes, source: source_label, clean: !$A.arr(byte, lc, TEXT_BYTES), kind: finding_kind, part: detail,
  number: int, proof: enclosing, line: span): void = let
  val severity = severity_of(kind)
  val () = count_row(severity)
  val () = note_scope(store, scopes, source.scope)
  val () = print! (severity_column(severity), " ", kind_column(kind), " ")
  val () = print_text_span(store, source.label)
  val () = print! (":", number, " ")
  val () = (if proof.named then print_text_span(clean, proof.name) else print! ("-"))
  val () = print! (": ")
  val () = print_detail(clean, kind, part)
  val () = print! ("   | ")
  val @(line_at, line_upto) = line
  val () = print_chars(clean, TEXT_BYTES, line_at, line_upto, ROW_LINE_SHOWN)
  val () = (if is_high(severity) then judge_row(store, verdicts, missing, source, clean, proof, kind) else ())
in println! () end

(* The findings of the pass's severity, as rows, in order *)
fun rows_loop {l,lc:agz}{n:nat} .<n>. (store: !$A.arr(byte, l, TEXT_BYTES), verdicts: &verdicts >> verdicts, missing: &keys >> keys,
  scopes: &scopes >> scopes, source: source_label, clean: !$A.arr(byte, lc, TEXT_BYTES), pass: severity, found: !findings(n),
  number: int, proof: enclosing, line: span): void =
  case+ found of
  | findings_none() => ()
  | finding_count(kind, count, rest) => let
      val () = (if same_severity(severity_of(kind), pass) then
                  print_row(store, verdicts, missing, scopes, source, clean, kind, detail_count(count), number, proof, line) else ())
    in rows_loop(store, verdicts, missing, scopes, source, clean, pass, rest, number, proof, line) end
  | finding_one(kind, first, rest) => let
      val () = (if same_severity(severity_of(kind), pass) then
                  print_row(store, verdicts, missing, scopes, source, clean, kind, detail_one(first), number, proof, line) else ())
    in rows_loop(store, verdicts, missing, scopes, source, clean, pass, rest, number, proof, line) end
  | finding_two(kind, first, second, rest) => let
      val () = (if same_severity(severity_of(kind), pass) then
                  print_row(store, verdicts, missing, scopes, source, clean, kind, detail_two(first, second), number, proof, line) else ())
    in rows_loop(store, verdicts, missing, scopes, source, clean, pass, rest, number, proof, line) end

(* The statement clean[start, upto) of line `number`, whose text for the rows is `line` *)
fn statement {l,lc:agz}{k:nat | k <= TEXT_BYTES}{upto:nat | upto <= k}{start:nat | start <= upto}
  (store: !$A.arr(byte, l, TEXT_BYTES), verdicts: &verdicts >> verdicts, missing: &keys >> keys, scopes: &scopes >> scopes,
   source: source_label, clean: !$A.arr(byte, lc, TEXT_BYTES), k: int k, pass: severity, start: int start, upto: int upto,
   number: int, proof: enclosing, line: span): void = let
  val found = analyse(clean, k, start, upto)
  val () = rows_loop(store, verdicts, missing, scopes, source, clean, pass, found, number, proof, line)
in findings_free(found) end

(* The quantifiers of a line that is not in a proof construct, from p *)
fun quantifiers_loop {l,lc:agz}{k:nat | k <= TEXT_BYTES}{upto:nat | upto <= k}{p:nat | p <= upto} .<upto - p>.
  (store: !$A.arr(byte, l, TEXT_BYTES), verdicts: &verdicts >> verdicts, missing: &keys >> keys, scopes: &scopes >> scopes,
   source: source_label, clean: !$A.arr(byte, lc, TEXT_BYTES), k: int k, pass: severity, p: int p, upto: int upto,
   number: int, proof: enclosing): void =
  case+ quantifier_from(clean, k, p, upto) of
  | ~quantifier_none() => ()
  | ~quantifier_at(start, stop) => let
      val () = statement(store, verdicts, missing, scopes, source, clean, k, pass, start, stop, number, proof, @(start, stop))
    in quantifiers_loop(store, verdicts, missing, scopes, source, clean, k, pass, stop, upto, number, proof) end

(* The lines of a source from line_start, with the proof construct the line is in (open, and the indent of its
   first line) and the declaration it is in (the python's proof_lines and enclosing) *)
fun lines_loop {l,lc:agz}{k:nat | k <= TEXT_BYTES}{line_start:nat | line_start <= k} .<k - line_start>.
  (store: !$A.arr(byte, l, TEXT_BYTES), verdicts: &verdicts >> verdicts, missing: &keys >> keys, scopes: &scopes >> scopes,
   source: source_label, clean: !$A.arr(byte, lc, TEXT_BYTES), k: int k, pass: severity, line_start: int line_start,
   number: int, open: bool, start: int, proof: enclosing): void = let
  val line_upto = line_end(clean, k, line_start)
  val first = skip_spaces(clean, k, line_start, line_upto)
  val blank = (first >= line_upto): bool
  val indent = indent_of(clean, k, line_start, line_upto)
  val kept = (if blank then open
    else if ~open then false
    else if indent > start then true
    else if start = 0 then continues(clean, k, line_start, line_upto)
    else false): bool
  val opens = (if blank then open else if kept then true else begins_proof(clean, k, line_start, line_upto)): bool
  val now_start = (if blank then start else if kept then start else indent): int
  val marked = (if blank then open else opens): bool
  val top = top_name(clean, k, line_start, line_upto)
  val now_proof = (if top < line_upto then let
      val stop = name_stop(clean, k, top, line_upto)
    in @{named= true, name= @(top, stop)}: enclosing end
    else proof): enclosing
  val () = (if marked then
      (if blank then ()
       else let
         val trimmed = trim_spaces(clean, k, first, line_upto)
       in statement(store, verdicts, missing, scopes, source, clean, k, pass, line_start, line_upto, number, now_proof, @(first, trimmed)) end)
    else quantifiers_loop(store, verdicts, missing, scopes, source, clean, k, pass, line_start, line_upto, number, now_proof))
in
  if line_upto >= k then ()
  else lines_loop(store, verdicts, missing, scopes, source, clean, k, pass, line_upto + 1, number + 1, opens, now_start, now_proof)
end

(* The rows of the pass's severity of the source text[0, n), stripped into clean *)
#pub fn audit_text {l,lt,lc:agz}{n:nat | n <= TEXT_BYTES}
  (store: !$A.arr(byte, l, TEXT_BYTES), verdicts: &verdicts >> verdicts, missing: &keys >> keys, scopes: &scopes >> scopes,
   source: source_label, text: !$A.arr(byte, lt, TEXT_BYTES), n: int n, clean: !$A.arr(byte, lc, TEXT_BYTES), pass: severity): void

implement audit_text (store, verdicts, missing, scopes, source, text, n, clean, pass) = let
  val k = strip_text(text, n, clean)
in lines_loop(store, verdicts, missing, scopes, source, clean, k, pass, 0, 1, false, 0, @{named= false, name= @(0, 0)}) end

(* ============================================================
   The report after the rows
   ============================================================ *)

fun missing_report {l:agz}{n:nat} .<n>. (store: !$A.arr(byte, l, TEXT_BYTES), keys: !keys(n)): void =
  case+ keys of
  | keys_none() => ()
  | keys_more(key, rest) => let
      val () = print! ("NO VERDICT: ")
      val () = print_key(store, key)
      val () = println! ()
    in missing_report(store, rest) end

fun keys_count {n:nat} .<n>. (keys: !keys(n)): int n =
  case+ keys of
  | keys_none() => 0
  | keys_more(_, rest) => 1 + keys_count(rest)

fn bad_lead {l:agz} (store: !$A.arr(byte, l, TEXT_BYTES), path: span, line: int): void = let
  val () = print! ("BAD VERDICT: ")
  val () = print_text_span(store, path)
in print! (":", line, ": ") end

fun bad_report {l:agz}{n:nat} .<n>. (store: !$A.arr(byte, l, TEXT_BYTES), path: span, bad: !bad_verdicts(n)): void =
  case+ bad of
  | bad_none() => ()
  | bad_form(line, text, rest) => let
      val () = bad_lead(store, path, line)
      val () = print! ("not `scope | file | proof | kind | fixtures | reason`: ")
      val @(line_at, line_upto) = text
      val () = print_chars(store, TEXT_BYTES, line_at, line_upto, BAD_LINE_SHOWN)
      val () = println! ()
    in bad_report(store, path, rest) end
  | bad_second(line, key, rest) => let
      val () = bad_lead(store, path, line)
      val () = print! ("a second verdict for ")
      val () = print_key(store, key)
      val () = println! ()
    in bad_report(store, path, rest) end
  | bad_issue(line, item, rest) => let
      val () = bad_lead(store, path, line)
      val () = print_text_span(store, item)
      val () = println! (" is not an issue of bats-lang")
    in bad_report(store, path, rest) end
  | bad_fixture(line, item, suffix, rest) => let
      val () = bad_lead(store, path, line)
      val () = print_text_span(store, item)
      val () = println! (suffix, " is not in tests/static/solver/reject/")
    in bad_report(store, path, rest) end

(* The verdicts no row used, of a scope that had a row (a verdict of a package not audited is not one), said; the
   count of the verdicts used *)
fun unused_report {l:agz}{n,m:nat} .<n>. (store: !$A.arr(byte, l, TEXT_BYTES), verdicts: !verdicts(n), audited: !scopes(m)): int =
  case+ verdicts of
  | verdicts_none() => 0
  | verdicts_more(key, _, used, rest) => let
      val () = (if ~used && has_scope(store, audited, key.scope) then let
          val () = print! ("# a verdict of no row now: ")
          val () = print_key(store, key)
        in println! () end
        else ())
      val below = unused_report(store, rest, audited)
    in if used then below + 1 else below end

(* What fails the run: a row at or over the severity asked for (a HIGH row with a verdict does not), a bad verdict,
   and any failure; with no severity asked for, a failure only *)
#pub datatype failing_level =
  | fail_on_nothing of ()
  | fail_on_high of ()
  | fail_on_medium of ()
  | fail_on_low of ()

fn failing_rows (level: failing_level, bad: int): int =
  case+ level of
  | fail_on_nothing() => failure_count()
  | fail_on_high() => !g_rows_unjudged + bad + failure_count()
  | fail_on_medium() => !g_rows_unjudged + !g_medium_rows + bad + failure_count()
  | fail_on_low() => !g_rows_unjudged + !g_medium_rows + !g_low_rows + bad + failure_count()

(* The report: the counts, the rows without a verdict, the bad verdicts, the verdicts of no row, the summary line, and
   `FAILED: <n> failing` when the run fails; true when it passes *)
#pub fn report {l:agz} (store: !$A.arr(byte, l, TEXT_BYTES), verdicts: !verdicts, missing: !keys, scopes: !scopes,
  bad: !bad_verdicts, verdicts_path: span, level: failing_level): bool

implement report (store, verdicts, missing, scopes, bad, verdicts_path, level) = let
  val () = println! (!g_high_rows, " high, ", !g_medium_rows, " medium, ", !g_low_rows, " low")
  val () = missing_report(store, missing)
  val () = bad_report(store, verdicts_path, bad)
  val used = unused_report(store, verdicts, scopes)
  val bad_total = bad_count(bad)
  val () = println! (used, " verdicts used, ", keys_count(missing), " rows without one, ", bad_total, " bad verdicts")
  val failing = failing_rows(level, bad_total)
in
  if failing > 0 then let
    val () = println! ("FAILED: ", failing, " failing")
  in false end
  else true
end
