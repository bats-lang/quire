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

staload "lint_text.sats"
staload "procs.sats"
staload "seeded.sats"

(* The groups CI runs the tests in (tests/groups.json), checked, written in bats (quire#919, from quire#915;
   keyword: static groups): the check that every spec and every
   static member is in exactly one group of its kind and that every name a group lists exists, the check that the
   `android` project of playwright.config.js runs every spec (#295), and the commands that read the groups:

     ci_groups <root> matrix                 e2e=[...] and static=[...] (the group names, sorted, as JSON) to
                                             $GITHUB_OUTPUT, or to standard output
     ci_groups <root> mutation-groups        groups=[...] (the static groups named mutation-*, #1203)
     ci_groups <root> members <kind> <group> the group's members, one a line (e2e specs as e2e/<spec>)
     ci_groups <root> base-event <event>     base=HEAD^1 for pull_request and merge_group, else base=none (#1196)
     ci_groups <root> plan <base> [full]     what every group runs for the change since <base> (none: everything;
                                             full: the merge group's, quire#1274): e2e_run, static_run, e2e_jobs and
                                             static_jobs to $GITHUB_OUTPUT, the reasons to $GITHUB_STEP_SUMMARY (#619)
     ci_groups <root> plan-event <event>     plan for the workflow's event (#1196)
     ci_groups <root> affected <group> <base> yes when the group has something to run for that change, else no
     ci_groups <root> e2e <group> <timings>  playwright's --list names exactly the group's specs (#1202), then
                                             dist/debug/gen-pwa test runs them, its JSON reports in <timings>
     ci_groups <root> local <base> [--sample N] [--seed S] [--specs N] [--run <repository>]
                                             a worker's local run of the change since base, tracked files of the
                                             working tree included (quire#957, #1006): the members, one a line, the
                                             reasons on standard error; the fixtures are what `bats fixtures
                                             tests/static --list-affected <paths>` lists (bats#570), beside the
                                             table's; --sample N more fixtures drawn with the seed S (seeded.bats,
                                             Python's random.Random(S).sample; a number has at most 9 digits);
                                             --run runs them with tests/static/run.sh, then at most --specs N
                                             (default 12) of the specs with dist/debug/gen-pwa test
     ci_groups <root> select (<status> <path>)...
                                             what those changes select, with no git and no groups: `e2e <sel>` and
                                             `static <sel>` (all, none, or the names), the reasons on standard error;
                                             what ci_groups_test runs the rule's cases with

   The rule of a path is the table of rule_of (keyword: affected); whether a mutation member runs is asked of tests/static/mutation_check.py, whose lemma parser
   has its bats form in bats#663.
   A list is a text of lines; a record of a group is a line `<group>\t<member>`. Sizes: a file read is at most
   65536 bytes (tests/groups.json, playwright.config.js, check.yml, mutation_modules.txt), a text at most 524288. *)

#define BYTE_TAB_CHAR 9
#define BYTE_NL 10

(* The byte of a[0, n) at i, or -1 outside it *)
fn byte_or {l:agz}{m:pos}{n:nat | n <= m}{i:int} (a: !$A.arr(byte, l, m), n: int n, i: int i): int =
  if i < 0 then ~1 else if i >= n then ~1 else byte_in(a, n, i)

(* ============================================================
   Spans and lines
   ============================================================ *)

(* a[af, au) against b[bf, bu), byte by byte as Python compares strings of ASCII: -1, 0 or 1 *)
fun cmp_loop {la:agz}{ma:pos}{na:nat | na <= ma}{lb:agz}{mb:pos}{nb:nat | nb <= mb}
  {af:nat}{au:int | af <= au; au <= na}{bf:nat}{bu:int | bf <= bu; bu <= nb} .<au - af>.
  (a: !$A.arr(byte, la, ma), na: int na, af: int af, au: int au,
   b: !$A.arr(byte, lb, mb), nb: int nb, bf: int bf, bu: int bu): int =
  if af >= au then (if bf >= bu then 0 else ~1)
  else if bf >= bu then 1
  else let
    val x = byte_in(a, na, af)
    val y = byte_in(b, nb, bf)
  in
    if x < y then ~1
    else if x > y then 1
    else cmp_loop(a, na, af + 1, au, b, nb, bf + 1, bu)
  end

(* Two spans of one text, compared as cmp_loop compares two *)
fun cmp_self {l:agz}{m:pos}{n:nat | n <= m}
  {af:nat}{au:int | af <= au; au <= n}{bf:nat}{bu:int | bf <= bu; bu <= n} .<au - af>.
  (a: !$A.arr(byte, l, m), n: int n, af: int af, au: int au, bf: int bf, bu: int bu): int =
  if af >= au then (if bf >= bu then 0 else ~1)
  else if bf >= bu then 1
  else let
    val x = byte_in(a, n, af)
    val y = byte_in(a, n, bf)
  in
    if x < y then ~1
    else if x > y then 1
    else cmp_self(a, n, af + 1, au, bf + 1, bu)
  end

(* The first tab of a[p, e), or e: places the group of a record ends *)
fun tab_in {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{p:nat | p <= e} .<e - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p, e: int e): [t:nat | p <= t; t <= e] int t =
  if p >= e then p
  else if byte_in(a, n, p) = BYTE_TAB_CHAR then p
  else tab_in(a, n, p + 1, e)

(* Whether a line of s[0, sn) is b[bf, bu) *)
fun lines_has {l:agz}{m:pos}{n:nat | n <= m}{lb:agz}{mb:pos}{nb:nat | nb <= mb}
  {bf:nat}{bu:int | bf <= bu; bu <= nb}{p:nat | p <= n} .<n - p>.
  (s: !$A.arr(byte, l, m), n: int n, p: int p, b: !$A.arr(byte, lb, mb), nb: int nb, bf: int bf, bu: int bu): bool =
  if p >= n then false
  else let
    val e = line_end(s, n, p)
  in
    if cmp_loop(s, n, p, e, b, nb, bf, bu) = 0 then true
    else if e >= n then false
    else lines_has(s, n, e + 1, b, nb, bf, bu)
  end

(* How many lines s[0, n) has, each ended by a newline *)
fun count_lines_of {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (s: !$A.arr(byte, l, m), n: int n, p: int p, count: int): int =
  if p >= n then count
  else let
    val e = line_end(s, n, p)
  in
    if e >= n then count + 1 else count_lines_of(s, n, e + 1, count + 1)
  end

(* A span of a text of n bytes, or none *)
datavtype found_span(int) =
  | {n:int}{f:nat}{u:int | f <= u; u <= n} span_at(n) of (int f, int u)
  | {n:int} span_none(n) of ()

fn span_free {n:int} (s: found_span(n)): void =
  case+ s of
  | ~span_at(_, _) => ()
  | ~span_none() => ()

(* Whether s[p, e) is below the best span so far, or there is none *)
fn span_beats {l:agz}{m:pos}{n:nat | n <= m}{p:nat}{e:int | p <= e; e <= n}
  (s: !$A.arr(byte, l, m), n: int n, p: int p, e: int e, best: !found_span(n)): bool =
  case+ best of
  | span_none() => true
  | span_at(bf, bu) => cmp_self(s, n, p, e, bf, bu) < 0

(* The smallest line of s[p, n) that is above s[pf, pu) (any line when there is no previous one), or best *)
fun min_above {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}{pf:nat}{pu:int | pf <= pu; pu <= n} .<n - p>.
  (s: !$A.arr(byte, l, m), n: int n, p: int p, has_prev: bool, pf: int pf, pu: int pu, best: found_span(n)): found_span(n) =
  if p >= n then best
  else let
    val e = line_end(s, n, p)
    val above = (if has_prev then cmp_self(s, n, p, e, pf, pu) > 0 else true): bool
    val better = (if ~above then false else span_beats(s, n, p, e, best)): bool
    val next = (if better then let val () = span_free(best) in span_at(p, e) end else best): found_span(n)
  in
    if e >= n then next else min_above(s, n, e + 1, has_prev, pf, pu, next)
  end

(* Conditional puts: each a function, so the builder's state is merged where its type is declared *)
fn put_sep (out: !$B.builder_v >> $B.builder_v, first: bool): void =
  if first then () else put_s(out, ", ")

fn put_trim {l:agz}{m:pos}{n:nat | n <= m}{s:nat | s <= n}{t:nat | t <= n}
  (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, m), n: int n, s: int s, t: int t): void =
  if s < t then put_r(out, a, n, s, t) else ()

fn put_line_if {l:agz}{m:pos}{n:nat | n <= m}{f:nat}{u:int | f <= u; u <= n}
  (out: !$B.builder_v >> $B.builder_v, keep: bool, a: !$A.arr(byte, l, m), n: int n, f: int f, u: int u): void =
  if keep then (put_r(out, a, n, f, u); put_c(out, BYTE_NL)) else ()

(* The lines of s[0, n), sorted and each once, appended with a lead before each and a newline after *)
fun put_sorted {l:agz}{m:pos}{n:nat | n <= m}{pf:nat}{pu:int | pf <= pu; pu <= n}{ps:nat}{f:nat} .<f>.
  (out: !$B.builder_v >> $B.builder_v, s: !$A.arr(byte, l, m), n: int n, has_prev: bool, pf: int pf, pu: int pu,
   lead: string ps, fuel: int f): void =
  if fuel <= 0 then ()
  else
    case+ min_above(s, n, 0, has_prev, pf, pu, span_none()) of
    | ~span_none() => ()
    | ~span_at(f, u) => let
        val () = put_s(out, lead)
        val () = put_r(out, s, n, f, u)
        val () = put_c(out, BYTE_NL)
      in put_sorted(out, s, n, true, f, u, lead, fuel - 1) end

(* json.dumps of the sorted lines of s[0, n) (each once): ["a", "b"]; with only_mutation, only those that start mutation- *)
fun put_json_loop {l:agz}{m:pos}{n:nat | n <= m}{pf:nat}{pu:int | pf <= pu; pu <= n}{f:nat} .<f>.
  (out: !$B.builder_v >> $B.builder_v, s: !$A.arr(byte, l, m), n: int n, has_prev: bool, pf: int pf, pu: int pu,
   first: bool, only_mutation: bool, fuel: int f): void =
  if fuel <= 0 then ()
  else
    case+ min_above(s, n, 0, has_prev, pf, pu, span_none()) of
    | ~span_none() => ()
    | ~span_at(f, u) =>
      if only_mutation && ~text_is_here(has_text_at(s, n, f, "mutation-"))
      then put_json_loop(out, s, n, true, f, u, first, only_mutation, fuel - 1)
      else let
        val () = put_sep(out, first)
        val () = put_c(out, BYTE_DOUBLE_QUOTE)
        val () = put_r(out, s, n, f, u)
        val () = put_c(out, BYTE_DOUBLE_QUOTE)
      in put_json_loop(out, s, n, true, f, u, false, only_mutation, fuel - 1) end

fn put_json {l:agz}{m:pos}{n:nat | n <= m}
  (out: !$B.builder_v >> $B.builder_v, s: !$A.arr(byte, l, m), n: int n, only_mutation: bool): void = let
  val () = put_c(out, 91)
  val () = put_json_loop(out, s, n, false, 0, 0, true, only_mutation, n + 1)
in put_c(out, 93) end

(* ============================================================
   tests/groups.json: {"e2e": {group: [spec, ...]}, "static": {group: [member, ...]}}
   ============================================================ *)

(* The end of the string whose first byte is at p: its closing quote, or n; a backslash keeps the byte after it *)
fun string_end {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p): [e:nat | p <= e; e <= n] int e =
  if p >= n then p
  else let
    val c = byte_in(a, n, p)
  in
    if c = BYTE_DOUBLE_QUOTE then p
    else if c = BYTE_BACKSLASH then (if p + 1 >= n then n else string_end(a, n, p + 2))
    else string_end(a, n, p + 1)
  end

(* The position after e: e + 1, or n at the end *)
fn next_pos {n:nat}{e:nat | e <= n} (e: int e, n: int n): [x:nat | e <= x; x <= n] int x =
  if e < n then e + 1 else n

fn put_record {l:agz}{m:pos}{n:nat | n <= m}{gf:nat}{gu:int | gf <= gu; gu <= n}{f:nat}{u:int | f <= u; u <= n}
  (out: !$B.builder_v >> $B.builder_v, keep: bool, a: !$A.arr(byte, l, m), n: int n, gf: int gf, gu: int gu, f: int f, u: int u): void =
  if keep then (put_r(out, a, n, gf, gu); put_c(out, BYTE_TAB_CHAR); put_line_if(out, true, a, n, f, u)) else ()

(* The groups and records of a kind (1 e2e, 2 static): a string at depth 1 names the kind, at depth 2 a group, at
   depth 3 a member of the group *)
fun parse_loop {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}{gf:nat}{gu:int | gf <= gu; gu <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p, depth: int, kind: int, gf: int gf, gu: int gu,
   e2e_groups: !$B.builder_v >> $B.builder_v, e2e_records: !$B.builder_v >> $B.builder_v,
   static_groups: !$B.builder_v >> $B.builder_v, static_records: !$B.builder_v >> $B.builder_v): void =
  if p >= n then ()
  else let
    val c = byte_in(a, n, p)
  in
    if c = 123 || c = 91 then
      parse_loop(a, n, p + 1, depth + 1, kind, gf, gu, e2e_groups, e2e_records, static_groups, static_records)
    else if c = 125 || c = 93 then
      parse_loop(a, n, p + 1, depth - 1, kind, gf, gu, e2e_groups, e2e_records, static_groups, static_records)
    else if c = BYTE_DOUBLE_QUOTE then let
      val e = string_end(a, n, p + 1)
      val after = next_pos(e, n)
    in
      if depth = 1 then let
        val k = (if span_is(a, n, p + 1, e, "e2e") then 1 else if span_is(a, n, p + 1, e, "static") then 2 else 0): int
      in parse_loop(a, n, after, depth, k, gf, gu, e2e_groups, e2e_records, static_groups, static_records) end
      else if depth = 2 then let
        val () = put_line_if(e2e_groups, kind = 1, a, n, p + 1, e)
        val () = put_line_if(static_groups, kind = 2, a, n, p + 1, e)
      in parse_loop(a, n, after, depth, kind, p + 1, e, e2e_groups, e2e_records, static_groups, static_records) end
      else if depth = 3 then let
        val () = put_record(e2e_records, kind = 1, a, n, gf, gu, p + 1, e)
        val () = put_record(static_records, kind = 2, a, n, gf, gu, p + 1, e)
      in parse_loop(a, n, after, depth, kind, gf, gu, e2e_groups, e2e_records, static_groups, static_records) end
      else parse_loop(a, n, after, depth, kind, gf, gu, e2e_groups, e2e_records, static_groups, static_records)
    end
    else parse_loop(a, n, p + 1, depth, kind, gf, gu, e2e_groups, e2e_records, static_groups, static_records)
  end

(* ============================================================
   What exists: the specs and the static members
   ============================================================ *)

(* Whether the name ends with the text *)
fn ends_with {l:agz}{m:pos}{n:nat | n <= m}{sn:nat}
  (a: !$A.arr(byte, l, m), n: int n, s: string sn): bool = let
  val sl = g1u2i(string1_length(s))
in
  if sl > n then false else text_is_here(has_text_at(a, n, n - sl, s))
end

(* Whether a directory is at the path a[0, n) *)
fn is_directory_at {l:agz}{m:pos | m <= 524288}{n:pos | n <= m}
  (a: !$A.arr(byte, l, m), n: int n): bool = let
  val ca = exact_of(a, n)
  val @(fz, bv) = $A.freeze<byte>(ca)
  val opened = $F.dir_open(bv, n)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in
  case+ opened of
  | ~$R.ok(d) => let
      val () = $R.discard<int><$F.io_error>($F.dir_close(d))
    in true end
  | ~$R.err(_) => false
end

(* The names of the directory `dir` (relative to the current one) that are specs (with_spec) or directories,
   one a line *)
fun names_loop {n:nat}{i:nat | i <= n}{sn:nat} .<n - i>.
  (out: !$B.builder_v >> $B.builder_v, entries: !$F.entries(n), n: int n, i: int i, dir: string sn, specs_only: bool): void =
  if i >= n then ()
  else let
    val @(name, name_length) = entry_name(entries, i)
    val keep = (if is_dot_name(name, name_length) then false
      else if specs_only then ends_with(name, name_length, ".spec.js")
      else if name_length <= 0 then false
      else let
        var b : $B.builder_v = $B.create()
        val () = put_s(b, dir)
        val () = put_c(b, BYTE_SLASH)
        val () = put_r(b, name, NAME_ARRAY, 0, name_length)
        val @(pa, pn) = txt_of(b)
        val d = (if pn > 0 then is_directory_at(pa, pn) else false): bool
        val () = $A.free<byte>(pa)
      in d end): bool
    val () = put_line_if(out, keep, name, NAME_ARRAY, 0, name_length)
    val () = $A.free<byte>(name)
  in names_loop(out, entries, n, i + 1, dir, specs_only) end

datavtype listing =
  | {l:agz}{m:pos | m <= 524288}{n:nat | n <= m} listed of ($A.arr(byte, l, m), int n)
  | not_listed of ()

fn list_directory {sn:nat} (dir: string sn, specs_only: bool): listing = let
  var b : $B.builder_v = $B.create()
  val () = put_s(b, dir)
  val @(da, dn) = txt_of(b)
  val @(path, p) = path_of_txt(da, dn)
  val () = $A.free<byte>(da)
in
  if p >= 8192 then let
    val () = $A.free<byte>(path)
  in not_listed() end
  else
    case+ read_directory(path) of
    | ~$R.err(_) => not_listed()
    | ~$R.ok(entries) => let
        val n = $F.entries_count(entries)
        var out : $B.builder_v = $B.create()
        val () = names_loop(out, entries, n, 0, dir, specs_only)
        val () = $F.entries_free(entries)
        val @(oa, on) = txt_of(out)
      in listed(oa, on) end
end

(* The end of the run of non-space bytes of a[p, e) *)
fun word_end_in {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{p:nat | p <= e} .<e - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p, e: int e): [q:nat | p <= q; q <= e] int q =
  if p >= e then p
  else if is_space(byte_in(a, n, p)) then p
  else word_end_in(a, n, p + 1, e)

fun space_end_in {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{p:nat | p <= e} .<e - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p, e: int e): [q:nat | p <= q; q <= e] int q =
  if p >= e then p
  else if is_space(byte_in(a, n, p)) then space_end_in(a, n, p + 1, e)
  else p

fun digits_of {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{p:nat | p <= e} .<e - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p, e: int e, value: int): int =
  if p >= e then value
  else let
    val c = byte_in(a, n, p)
  in
    if c >= BYTE_DIGIT_ZERO && c <= BYTE_DIGIT_NINE && value < 100000
    then digits_of(a, n, p + 1, e, value * 10 + (c - BYTE_DIGIT_ZERO))
    else value
  end

(* The last position of the byte in a[f, u) at or after f, or u when there is none *)
fun last_of {l:agz}{m:pos}{n:nat | n <= m}{f:nat}{u:int | f <= u; u <= n}{p:int | f <= p; p <= u} .<p - f>.
  (a: !$A.arr(byte, l, m), n: int n, f: int f, u: int u, p: int p, byte: int): [q:int | f <= q; q <= u] int q =
  if p <= f then u
  else if byte_in(a, n, p - 1) = byte then p - 1
  else last_of(a, n, f, u, p - 1, byte)

fn put_part (out: !$B.builder_v >> $B.builder_v, shards: int, i: int): void =
  if shards = 1 then () else (put_s(out, "-part"); put_i(out, i); put_s(out, "of"); put_i(out, shards))

(* The members of one module's line of mutation_modules.txt: mutation/<stem>, or mutation/<stem>-part<i>of<n> *)
fun shard_names {l:agz}{m:pos}{n:nat | n <= m}{sf:nat}{su:int | sf <= su; su <= n}{f:nat} .<f>.
  (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, m), n: int n, sf: int sf, su: int su,
   shards: int, i: int, fuel: int f): void =
  if fuel <= 0 then ()
  else if i > shards then ()
  else let
    val () = put_s(out, "mutation/")
    val () = put_r(out, a, n, sf, su)
    val () = put_part(out, shards, i)
    val () = put_c(out, BYTE_NL)
  in shard_names(out, a, n, sf, su, shards, i + 1, fuel - 1) end

fn start_after {f:int}{u:int | f <= u}{q:int | f <= q; q <= u} (q: int q, f: int f, u: int u): [b:int | f <= b; b <= u] int b =
  if q < u then q + 1 else f

fn stem_end_of {b:int}{u:int | b <= u}{d:int | b <= d; d <= u} (d: int d, b: int b, u: int u): [x:int | b <= x; x <= u] int x =
  if d > b && d < u - 1 then d else u

(* One line a[p, e) of mutation_modules.txt: `<module> [<parts>] [smoke]`, a comment, or nothing *)
fn module_line {l:agz}{m:pos}{n:nat | n <= m}{e:nat | e <= n}{p:nat | p <= e}
  (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, m), n: int n, p: int p, e: int e): void = let
  val s0 = space_end_in(a, n, p, e)
  val e0 = word_end_in(a, n, s0, e)
in
  if s0 >= e0 then ()
  else if byte_in(a, n, s0) = 35 then ()
  else let
    val s1 = space_end_in(a, n, e0, e)
    val e1 = word_end_in(a, n, s1, e)
    val shards = (if s1 < e1 then digits_of(a, n, s1, e1, 0) else 1): int
    (* Path.stem: the name after the last slash, without its suffix (a dot after the first byte and before the last) *)
    val slash = last_of(a, n, s0, e0, e0, BYTE_SLASH)
    val base = start_after(slash, s0, e0)
    val dot = last_of(a, n, base, e0, e0, BYTE_DOT)
    val stem_end = stem_end_of(dot, base, e0)
  in shard_names(out, a, n, base, stem_end, shards, 1, 100000) end
end

(* mutation_check.py's read_modules and member_name over tests/static/mutation_modules.txt *)
fun mutation_lines {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, m), n: int n, p: int p): void =
  if p >= n then ()
  else let
    val e = line_end(a, n, p)
    val () = module_line(out, a, n, p, e)
  in
    if e >= n then () else mutation_lines(out, a, n, e + 1)
  end

(* ============================================================
   The problems of the groups
   ============================================================ *)

fn err_head (errs: !$B.builder_v >> $B.builder_v): void = put_s(errs, "::error file=tests/groups.json::")

fn put_group_of {l:agz}{m:pos}{n:nat | n <= m}{f:nat}{u:int | f <= u; u <= n}
  (out: !$B.builder_v >> $B.builder_v, same: bool, count: int, r: !$A.arr(byte, l, m), n: int n, f: int f, u: int u): void =
  if same then (put_sep(out, count <= 0); put_r(out, r, n, f, u)) else ()

(* The groups whose records name the member x[xf, xu), in order, joined by ", "; how many *)
fun groups_of {l:agz}{m:pos}{n:nat | n <= m}{lx:agz}{mx:pos}{nx:nat | nx <= mx}
  {xf:nat}{xu:int | xf <= xu; xu <= nx}{p:nat | p <= n} .<n - p>.
  (out: !$B.builder_v >> $B.builder_v, r: !$A.arr(byte, l, m), n: int n, p: int p,
   x: !$A.arr(byte, lx, mx), nx: int nx, xf: int xf, xu: int xu, count: int): int =
  if p >= n then count
  else let
    val e = line_end(r, n, p)
    val t = tab_in(r, n, p, e)
    val same = (if t < e then cmp_loop(r, n, t + 1, e, x, nx, xf, xu) = 0 else false): bool
    val () = put_group_of(out, same, count, r, n, p, t)
    val next = (if same then count + 1 else count): int
  in
    if e >= n then next else groups_of(out, r, n, e + 1, x, nx, xf, xu, next)
  end

(* Whether a record's group is g[gf, gu) *)
fun group_has_records {l:agz}{m:pos}{n:nat | n <= m}{lg:agz}{mg:pos}{ng:nat | ng <= mg}
  {gf:nat}{gu:int | gf <= gu; gu <= ng}{p:nat | p <= n} .<n - p>.
  (r: !$A.arr(byte, l, m), n: int n, p: int p, g: !$A.arr(byte, lg, mg), ng: int ng, gf: int gf, gu: int gu): bool =
  if p >= n then false
  else let
    val e = line_end(r, n, p)
    val t = tab_in(r, n, p, e)
  in
    if cmp_loop(r, n, p, t, g, ng, gf, gu) = 0 then true
    else if e >= n then false
    else group_has_records(r, n, e + 1, g, ng, gf, gu)
  end

fn empty_message {l:agz}{m:pos}{n:nat | n <= m}{f:nat}{u:int | f <= u; u <= n}{kn:nat}
  (errs: !$B.builder_v >> $B.builder_v, has: bool, kind: string kn, g: !$A.arr(byte, l, m), n: int n, f: int f, u: int u): void =
  if has then ()
  else (err_head(errs); put_s(errs, kind); put_s(errs, " group "); put_r(errs, g, n, f, u);
        put_s(errs, " is empty"); put_c(errs, BYTE_NL))

(* `{kind} group {g} is empty` for each group, in order, that has no record *)
fun empty_groups {lg:agz}{mg:pos}{ng:nat | ng <= mg}{lr:agz}{mr:pos}{nr:nat | nr <= mr}{p:nat | p <= ng}{kn:nat} .<ng - p>.
  (errs: !$B.builder_v >> $B.builder_v, kind: string kn, g: !$A.arr(byte, lg, mg), ng: int ng, p: int p,
   r: !$A.arr(byte, lr, mr), nr: int nr): void =
  if p >= ng then ()
  else let
    val e = line_end(g, ng, p)
    val () = empty_message(errs, group_has_records(r, nr, 0, g, ng, p, e), kind, g, ng, p, e)
  in
    if e >= ng then () else empty_groups(errs, kind, g, ng, e + 1, r, nr)
  end

fn member_message {l:agz}{m:pos}{n:nat | n <= m}{f:nat}{u:int | f <= u; u <= n}{kn:nat}{lw:agz}{mw:pos}{nw:nat | nw <= mw}
  (errs: !$B.builder_v >> $B.builder_v, count: int, kind: string kn, x: !$A.arr(byte, l, m), n: int n, f: int f, u: int u,
   w: !$A.arr(byte, lw, mw), wn: int nw): void =
  if count = 0 then (err_head(errs); put_s(errs, kind); put_s(errs, ": "); put_r(errs, x, n, f, u);
                     put_s(errs, " is in no group (add it to one in tests/groups.json)"); put_c(errs, BYTE_NL))
  else if count > 1 then (err_head(errs); put_s(errs, kind); put_s(errs, ": "); put_r(errs, x, n, f, u);
                          put_s(errs, " is in more than one group: "); put_a(errs, w, wn); put_c(errs, BYTE_NL))
  else ()

(* For each expected member, in order: in no group, or in more than one *)
fun expected_members {lx:agz}{mx:pos}{nx:nat | nx <= mx}{lr:agz}{mr:pos}{nr:nat | nr <= mr}{p:nat | p <= nx}{kn:nat} .<nx - p>.
  (errs: !$B.builder_v >> $B.builder_v, kind: string kn, x: !$A.arr(byte, lx, mx), nx: int nx, p: int p,
   r: !$A.arr(byte, lr, mr), nr: int nr): void =
  if p >= nx then ()
  else let
    val e = line_end(x, nx, p)
    var places : $B.builder_v = $B.create()
    val count = groups_of(places, r, nr, 0, x, nx, p, e, 0)
    val @(wa, wn) = txt_of(places)
    val () = member_message(errs, count, kind, x, nx, p, e, wa, wn)
    val () = $A.free<byte>(wa)
  in
    if e >= nx then () else expected_members(errs, kind, x, nx, e + 1, r, nr)
  end

fn unexpected_line {lr:agz}{mr:pos}{nr:nat | nr <= mr}{t:nat}{e:int | t <= e; e <= nr}{lx:agz}{mx:pos}{nx:nat | nx <= mx}
  (out: !$B.builder_v >> $B.builder_v, r: !$A.arr(byte, lr, mr), nr: int nr, t: int t, e: int e, x: !$A.arr(byte, lx, mx), nx: int nx): void =
  if t < e then put_line_if(out, ~lines_has(x, nx, 0, r, nr, t + 1, e), r, nr, t + 1, e) else ()

(* The members of the records that are not expected, one a line *)
fun unexpected_of {lr:agz}{mr:pos}{nr:nat | nr <= mr}{lx:agz}{mx:pos}{nx:nat | nx <= mx}{p:nat | p <= nr} .<nr - p>.
  (out: !$B.builder_v >> $B.builder_v, r: !$A.arr(byte, lr, mr), nr: int nr, p: int p, x: !$A.arr(byte, lx, mx), nx: int nx): void =
  if p >= nr then ()
  else let
    val e = line_end(r, nr, p)
    val t = tab_in(r, nr, p, e)
    val () = unexpected_line(out, r, nr, t, e, x, nx)
  in
    if e >= nr then () else unexpected_of(out, r, nr, e + 1, x, nx)
  end

(* `{kind}: {member} (in {groups}) does not exist` for each unexpected member, sorted *)
fun does_not_exist {lu:agz}{mu:pos}{nu:nat | nu <= mu}{pf:nat}{pu:int | pf <= pu; pu <= nu}
  {lr:agz}{mr:pos}{nr:nat | nr <= mr}{kn:nat}{f:nat} .<f>.
  (errs: !$B.builder_v >> $B.builder_v, kind: string kn, u: !$A.arr(byte, lu, mu), nu: int nu,
   has_prev: bool, pf: int pf, pu: int pu, r: !$A.arr(byte, lr, mr), nr: int nr, fuel: int f): void =
  if fuel <= 0 then ()
  else
    case+ min_above(u, nu, 0, has_prev, pf, pu, span_none()) of
    | ~span_none() => ()
    | ~span_at(f, t) => let
        var places : $B.builder_v = $B.create()
        val _ = groups_of(places, r, nr, 0, u, nu, f, t, 0)
        val @(wa, wn) = txt_of(places)
        val () = err_head(errs)
        val () = put_s(errs, kind)
        val () = put_s(errs, ": ")
        val () = put_r(errs, u, nu, f, t)
        val () = put_s(errs, " (in ")
        val () = put_a(errs, wa, wn)
        val () = put_s(errs, ") does not exist")
        val () = put_c(errs, BYTE_NL)
        val () = $A.free<byte>(wa)
      in does_not_exist(errs, kind, u, nu, true, f, t, r, nr, fuel - 1) end

(* The problems of the groups of one kind *)
fn kind_problems {kn:nat}{lx:agz}{mx:pos}{nx:nat | nx <= mx}{lg:agz}{mg:pos}{ng:nat | ng <= mg}{lr:agz}{mr:pos}{nr:nat | nr <= mr}
  (errs: !$B.builder_v >> $B.builder_v, kind: string kn, x: !$A.arr(byte, lx, mx), nx: int nx,
   g: !$A.arr(byte, lg, mg), ng: int ng, r: !$A.arr(byte, lr, mr), nr: int nr): void = let
  val () = empty_groups(errs, kind, g, ng, 0, r, nr)
  val () = expected_members(errs, kind, x, nx, 0, r, nr)
  var left : $B.builder_v = $B.create()
  val () = unexpected_of(left, r, nr, 0, x, nx)
  val @(ua, un) = txt_of(left)
  val () = does_not_exist(errs, kind, ua, un, false, 0, 0, r, nr, un + 1)
in $A.free<byte>(ua) end

fn shared_message {l:agz}{m:pos}{n:nat | n <= m}{f:nat}{u:int | f <= u; u <= n}
  (errs: !$B.builder_v >> $B.builder_v, has: bool, a: !$A.arr(byte, l, m), n: int n, f: int f, u: int u): void =
  if has then (err_head(errs); put_r(errs, a, n, f, u);
               put_s(errs, " is the name of an e2e group and of a static one (tests/groups.json)"); put_c(errs, BYTE_NL))
  else ()

(* `{group} is the name of an e2e group and of a static one` for each e2e group name a static group has, sorted *)
fun shared_names {la:agz}{ma:pos}{na:nat | na <= ma}{pf:nat}{pu:int | pf <= pu; pu <= na}
  {lb:agz}{mb:pos}{nb:nat | nb <= mb}{f:nat} .<f>.
  (errs: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, la, ma), na: int na, has_prev: bool, pf: int pf, pu: int pu,
   b: !$A.arr(byte, lb, mb), nb: int nb, fuel: int f): void =
  if fuel <= 0 then ()
  else
    case+ min_above(a, na, 0, has_prev, pf, pu, span_none()) of
    | ~span_none() => ()
    | ~span_at(f, t) => let
        val () = shared_message(errs, lines_has(b, nb, 0, a, na, f, t), a, na, f, t)
      in shared_names(errs, a, na, true, f, t, b, nb, fuel - 1) end

(* ============================================================
   The android project runs every spec (#295)
   ============================================================ *)

(* The first position of the text in a[p, n), or n *)
fun find_text {l:agz}{m:pos}{n:nat | n <= m}{sn:nat}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p, s: string sn): [q:nat | p <= q; q <= n] int q =
  if p >= n then n
  else if text_is_here(has_text_at(a, n, p, s)) then p
  else find_text(a, n, p + 1, s)

fun find_byte {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p, byte: int): [q:nat | p <= q; q <= n] int q =
  if p >= n then n
  else if byte_in(a, n, p) = byte then p
  else find_byte(a, n, p + 1, byte)

(* The end of a quoted text that starts at p (the quote): past its closing quote, a backslash skipping a byte *)
fun quoted_end {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p, quote: int): [q:nat | p <= q; q <= n] int q =
  if p >= n then n
  else let
    val c = byte_in(a, n, p)
  in
    if c = quote then p + 1
    else if c = BYTE_BACKSLASH then (if p + 2 > n then n else quoted_end(a, n, p + 2, quote))
    else quoted_end(a, n, p + 1, quote)
  end

(* The name of a project: the first `name:` followed by spaces and a text in single quotes, in a[f, u) *)
fun name_in {l:agz}{m:pos}{n:nat | n <= m}{f:nat}{u:int | f <= u; u <= n}{p:nat | f <= p; p <= u} .<u - p>.
  (a: !$A.arr(byte, l, m), n: int n, f: int f, u: int u, p: int p): found_span(n) =
  if p >= u then span_none()
  else if p + 5 > u then name_in(a, n, f, u, p + 1)
  else if ~text_is_here(has_text_at(a, n, p, "name:")) then name_in(a, n, f, u, p + 1)
  else let
    val s = space_end_in(a, n, p + 5, u)
  in
    if s >= u then name_in(a, n, f, u, p + 1)
    else if byte_in(a, n, s) <> BYTE_SINGLE_QUOTE then name_in(a, n, f, u, p + 1)
    else let
      val close = find_byte(a, n, s + 1, BYTE_SINGLE_QUOTE)
    in
      if close < u then span_at(s + 1, close) else name_in(a, n, f, u, p + 1)
    end
  end

(* The span of the last project named android, or none *)
fun projects_loop {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}{o:nat | o <= p} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p, depth: int, opened: int o, android: found_span(n)): found_span(n) =
  if p >= n then android
  else let
    val c = byte_in(a, n, p)
  in
    if c = BYTE_SLASH && byte_or(a, n, p + 1) = BYTE_SLASH then let
      val e = (if p + 2 > n then n else find_byte(a, n, p + 2, BYTE_NL)): [x:nat | x <= n] int x
    in
      if e >= n then android else if e <= p then android else projects_loop(a, n, e, depth, opened, android)
    end
    else if c = BYTE_SINGLE_QUOTE || c = BYTE_DOUBLE_QUOTE || c = 96 then let
      val e = quoted_end(a, n, p + 1, c)
    in projects_loop(a, n, e, depth, opened, android) end
    else if c = 123 || c = 91 || c = BYTE_OPEN_PAREN then
      (if depth = 0 && c = 123 then projects_loop(a, n, p + 1, depth + 1, p, android)
       else projects_loop(a, n, p + 1, depth + 1, opened, android))
    else if c = 125 || c = 93 || c = BYTE_CLOSE_PAREN then
      (if depth = 0 then android
       else if depth = 1 && c = 125 then let
         val found = (case+ name_in(a, n, opened, p + 1, opened) of
           | ~span_none() => false
           | ~span_at(f, u) => span_is(a, n, f, u, "android")): bool
       in
         if found then let val () = span_free(android) in projects_loop(a, n, p + 1, depth - 1, opened, span_at(opened, p + 1)) end
         else projects_loop(a, n, p + 1, depth - 1, opened, android)
       end
       else projects_loop(a, n, p + 1, depth - 1, opened, android))
    else projects_loop(a, n, p + 1, depth, opened, android)
  end

(* a[f, u) without its line comments: a // at f or after a space, to the end of its line *)
fun strip_loop {l:agz}{m:pos}{n:nat | n <= m}{f:nat}{u:int | f <= u; u <= n}{p:int | f <= p; p <= u} .<u - p>.
  (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, m), n: int n, f: int f, u: int u, p: int p): void =
  if p >= u then ()
  else if p + 1 < u && byte_or(a, n, p) = BYTE_SLASH && byte_or(a, n, p + 1) = BYTE_SLASH
          && (p = f || (p > f && is_space(byte_or(a, n, p - 1)))) then let
    val e = (if p + 2 > n then n else find_byte(a, n, p + 2, BYTE_NL)): [x:nat | x <= n] int x
  in
    if e >= u then () else if e <= p then () else strip_loop(out, a, n, f, u, e)
  end
  else let
    val () = put_c(out, byte_in(a, n, p))
  in strip_loop(out, a, n, f, u, p + 1) end

fn is_word_byte (c: int): bool =
  (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= BYTE_SMALL_A && c <= BYTE_SMALL_Z) || c = 95 || c >= 128

(* Whether `\bkey\s*:` matches in a[p, n) *)
fun has_key {l:agz}{m:pos}{n:nat | n <= m}{kn:nat}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p, key: string kn): bool =
  if p >= n then false
  else if (p = 0 || ~is_word_byte(byte_or(a, n, p - 1))) && text_is_here(has_text_at(a, n, p, key)) then let
    val k = p + g1u2i(string1_length(key))
  in
    if k > n then has_key(a, n, p + 1, key)
    else let
      val s = skip_space(a, n, k)
    in
      if byte_or(a, n, s) = 58 then true else has_key(a, n, p + 1, key)
    end
  end
  else has_key(a, n, p + 1, key)

fn narrowing_keys {l:agz}{m:pos}{n:nat | n <= m}
  (errs: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, m), n: int n, android: bool): void = let
  fn one {kn:nat} (errs: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, m), n: int n, key: string kn, android: bool): void =
    if has_key(a, n, 0, key) then
      (if android then (err_head(errs); put_s(errs, "the `android` project is narrowed by "); put_s(errs, key);
                        put_s(errs, ": it runs every spec (#295)"); put_c(errs, BYTE_NL))
       else (err_head(errs); put_s(errs, "playwright.config.js narrows every project by "); put_s(errs, key);
             put_s(errs, ", android among them (#295)"); put_c(errs, BYTE_NL)))
    else ()
  val () = one(errs, a, n, "testMatch", android)
  val () = one(errs, a, n, "testIgnore", android)
  val () = one(errs, a, n, "grep", android)
in one(errs, a, n, "grepInvert", android) end

(* Whether `--project`, `--grep` or a `-g` between spaces (or at the line's start) is in a[f, u) *)
fun narrows_run {l:agz}{m:pos}{n:nat | n <= m}{f:nat}{u:int | f <= u; u <= n}{p:int | f <= p; p <= u} .<u - p>.
  (a: !$A.arr(byte, l, m), n: int n, f: int f, u: int u, p: int p): bool =
  if p >= u then false
  else if p + 9 <= u && text_is_here(has_text_at(a, n, p, "--project")) then true
  else if p + 6 <= u && text_is_here(has_text_at(a, n, p, "--grep")) then true
  else if p + 3 <= u && (p = f || (p > f && is_space(byte_or(a, n, p - 1))))
          && text_is_here(has_text_at(a, n, p, "-g")) && is_space(byte_or(a, n, p + 2)) then true
  else narrows_run(a, n, f, u, p + 1)

fn has_in_span {l:agz}{m:pos}{n:nat | n <= m}{f:nat}{u:int | f <= u; u <= n}{sn:nat}
  (a: !$A.arr(byte, l, m), n: int n, f: int f, u: int u, s: string sn): bool = let
  val q = find_text(a, n, f, s)
in q + g1u2i(string1_length(s)) <= u end

fn narrow_message {l:agz}{m:pos}{n:nat | n <= m}{p:nat}{u:int | p <= u; u <= n}
  (errs: !$B.builder_v >> $B.builder_v, narrows: bool, a: !$A.arr(byte, l, m), n: int n, p: int p, u: int u): void =
  if narrows then let
    val s = skip_space(a, n, p)
    val t = trim_end(a, n, u)
  in
    err_head(errs);
    put_s(errs, "check.yml narrows the e2e run, so a group may leave out the `android` project: ");
    put_trim(errs, a, n, s, t);
    put_c(errs, BYTE_NL)
  end else ()

(* The run lines of check.yml (those with `playwright test` or `gen-pwa test`): whether one runs gen-pwa test,
   and a problem for each that narrows the run *)
fun run_lines {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (errs: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, m), n: int n, p: int p, gen_pwa: bool): bool =
  if p >= n then gen_pwa
  else let
    val e = line_end(a, n, p)
    val u = next_pos(e, n)
    val gen = has_in_span(a, n, p, u, "gen-pwa test")
    val run = gen || has_in_span(a, n, p, u, "playwright test")
    val () = narrow_message(errs, run && narrows_run(a, n, p, u, p), a, n, p, u)
  in
    if e >= n then gen_pwa || gen else run_lines(errs, a, n, e + 1, gen_pwa || gen)
  end

(* ============================================================
   Files
   ============================================================ *)

datavtype read_text =
  | {l:agz}{m:pos}{n:nat | n < m} read_ok of ($A.arr(byte, l, m), int n)
  | read_failed of ()

fn read_named {sn:nat} (name: string sn): read_text = let
  val @(pa, pn) = txt_of_s(name)
  val r = read_file(pa, pn)
  val () = $A.free<byte>(pa)
in
  case+ r of
  | ~small_ok(a, n) => read_ok(a, n)
  | ~small_absent() => read_failed()
  | ~small_unreadable(_) => read_failed()
  | ~small_too_large() => read_failed()
  | ~small_changed() => read_failed()
end

fn gen_message (errs: !$B.builder_v >> $B.builder_v, gen: bool): void =
  if gen then () else (err_head(errs); put_s(errs, "check.yml runs no `gen-pwa test`"); put_c(errs, BYTE_NL))

fn outside_end {n:nat}{s:nat | s <= n} (s: int s, n: int n): [x:nat | x <= n] int x =
  if s < n then s else if n > 0 then n - 1 else 0

fn android_block {l:agz}{m:pos}{n:nat | n <= m}
  (errs: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, m), n: int n, android: found_span(n)): void =
  case+ android of
  | ~span_none() => (err_head(errs);
      put_s(errs, "playwright.config.js has no `android` project: every spec runs on Android (#295)"); put_c(errs, BYTE_NL))
  | ~span_at(f, u) => let
      var b : $B.builder_v = $B.create()
      val () = strip_loop(b, a, n, f, u, f)
      val @(ba, bn) = txt_of(b)
      val () = narrowing_keys(errs, ba, bn, true)
    in $A.free<byte>(ba) end

fn config_problems {l:agz}{m:pos}{n:nat | n <= m} (errs: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, m), n: int n): void = let
  val start = find_text(a, n, 0, "projects:")
  val bracket = find_byte(a, n, start, 91)
  val android = (if start >= n then span_none()
    else if bracket >= n then span_none()
    else projects_loop(a, n, bracket + 1, 0, 0, span_none())): found_span(n)
  val () = android_block(errs, a, n, android)
  (* config[:config.find('projects:')]: all but the last byte when there is none *)
  val outside = outside_end(start, n)
  var o : $B.builder_v = $B.create()
  val () = strip_loop(o, a, n, 0, outside, 0)
  val @(oa, on) = txt_of(o)
  val () = narrowing_keys(errs, oa, on, false)
in $A.free<byte>(oa) end

fn android_problems (errs: !$B.builder_v >> $B.builder_v): bool =
  case+ read_named("playwright.config.js") of
  | ~read_failed() => false
  | ~read_ok(a, n) => let
      val () = config_problems(errs, a, n)
      val () = $A.free<byte>(a)
    in
      case+ read_named(".github/workflows/check.yml") of
      | ~read_failed() => false
      | ~read_ok(w, wn) => let
          var runs : $B.builder_v = $B.create()
          val gen = run_lines(runs, w, wn, 0, false)
          val @(ra, rn) = txt_of(runs)
          val () = gen_message(errs, gen)
          val () = put_a(errs, ra, rn)
          val () = $A.free<byte>(ra)
          val () = $A.free<byte>(w)
        in true end
    end

(* The line appended to the file $GITHUB_OUTPUT names, when it names one *)
fn append_to {lp:agz}{mp:pos | mp <= 524288}{np:nat | np <= mp}{l:agz}{m:pos | m <= 524288}{n:nat | n <= m}
  (pa: $A.arr(byte, lp, mp), pn: int np, c: !$A.arr(byte, l, m), k: int n): void =
    if pn <= 0 then $A.free<byte>(pa)
    else if k <= 0 then $A.free<byte>(pa)
    else let
      val ca = exact_of(pa, pn)
      val () = $A.free<byte>(pa)
      val @(fz, bv) = $A.freeze<byte>(ca)
      val opened = (if pn < 1048576 then $F.file_open(bv, pn, $F.WriteOnly(), $F.CreateOrAppend(), 420)
                    else $R.err($F.InvalidFilename())): $R.result($F.fd, $F.io_error)
      val () = $A.drop<byte>(fz, bv)
      val () = $A.free<byte>($A.thaw<byte>(fz))
    in
      case+ opened of
      | ~$R.err(_) => ()
      | ~$R.ok(fd) => let
          val cc = exact_of(c, k)
          val @(fc, bc) = $A.freeze<byte>(cc)
          val () = (case+ $F.file_write(fd, bc, k) of | ~$R.ok(_) => () | ~$R.err(_) => ())
          val () = $A.drop<byte>(fc, bc)
          val () = $A.free<byte>($A.thaw<byte>(fc))
        in $R.discard<int><$F.io_error>($F.file_close(fd)) end
    end


fn append_env {sn:pos | sn < 1048576}{l:agz}{m:pos | m <= 524288}{n:nat | n <= m} (name: string sn, c: !$A.arr(byte, l, m), k: int n): void =
  case+ env_of(name) of
  | ~env_unset() => ()
  | ~env_set(ea, en) => let
      val @(pa, pn) = txt_sub(ea, en, 0, en)
      val () = $A.free<byte>(ea)
    in append_to(pa, pn, c, k) end

fn append_output {l:agz}{m:pos | m <= 524288}{n:nat | n <= m} (c: !$A.arr(byte, l, m), k: int n): void =
  append_env("GITHUB_OUTPUT", c, k)

fn print_txt {l:agz}{m:pos}{n:nat | n <= m} (a: !$A.arr(byte, l, m), n: int n): void = print_span(a, n, 0, n)

(* ============================================================
   Which e2e specs and static members a change can affect (quire#619; keyword: affected)
   ============================================================ *)

(* A selection: every name, or the names of a text, one a line *)
datavtype sel =
  | sel_all of ()
  | {l:agz}{m:pos | m <= 524288}{n:nat | n <= m} sel_set of ($A.arr(byte, l, m), int n)

fn sel_free (s: sel): void =
  case+ s of
  | ~sel_all() => ()
  | ~sel_set(a, _) => $A.free<byte>(a)

fn sel_of (b: $B.builder_v): sel = let
  val @(a, n) = txt_of(b)
in sel_set(a, n) end

fn sel_none (): sel = sel_of($B.create())

fn sel_one {sn:nat} (s: string sn): sel = let
  var b : $B.builder_v = $B.create()
  val () = put_s(b, s)
  val () = put_c(b, BYTE_NL)
in sel_of(b) end

(* Two selections joined: every name when either is *)
fn sel_join (a: sel, b: sel): sel =
  case+ a of
  | ~sel_all() => let val () = sel_free(b) in sel_all() end
  | ~sel_set(aa, an) =>
    (case+ b of
     | ~sel_all() => let val () = $A.free<byte>(aa) in sel_all() end
     | ~sel_set(ba, bn) => let
         var j : $B.builder_v = $B.create()
         val () = put_a(j, aa, an)
         val () = put_a(j, ba, bn)
         val () = $A.free<byte>(aa)
         val () = $A.free<byte>(ba)
       in sel_of(j) end)

(* A glob of the table: `**` any run, `*` a run without a slash, `?` a byte that is no slash,
   matched against the whole path s[si, ns) *)
fun glob_at {lp:agz}{mp:pos}{np:nat | np <= mp}{ls:agz}{ms:pos}{ns:nat | ns <= ms}
  {pi:nat | pi <= np}{si:nat | si <= ns} .<np - pi, ns - si>.
  (p: !$A.arr(byte, lp, mp), np: int np, pi: int pi, s: !$A.arr(byte, ls, ms), ns: int ns, si: int si): bool =
  if pi >= np then si >= ns
  else let
    val c = byte_in(p, np, pi)
  in
    if c = BYTE_STAR then
      (if pi + 1 < np then
         (if byte_in(p, np, pi + 1) = BYTE_STAR then
            (if glob_at(p, np, pi + 2, s, ns, si) then true
             else if si < ns then glob_at(p, np, pi, s, ns, si + 1)
             else false)
          else if glob_at(p, np, pi + 1, s, ns, si) then true
          else if si < ns then (if byte_in(s, ns, si) = BYTE_SLASH then false else glob_at(p, np, pi, s, ns, si + 1))
          else false)
       else if glob_at(p, np, pi + 1, s, ns, si) then true
       else if si < ns then (if byte_in(s, ns, si) = BYTE_SLASH then false else glob_at(p, np, pi, s, ns, si + 1))
       else false)
    else if c = 63 then
      (if si < ns then (if byte_in(s, ns, si) = BYTE_SLASH then false else glob_at(p, np, pi + 1, s, ns, si + 1))
       else false)
    else if si < ns then (if byte_in(s, ns, si) = c then glob_at(p, np, pi + 1, s, ns, si + 1) else false)
    else false
  end

fn glob {l:agz}{m:pos}{n:nat | n <= m}{sn:nat} (s: !$A.arr(byte, l, m), n: int n, pattern: string sn): bool = let
  val @(pa, pn) = txt_of_s(pattern)
  val r = glob_at(pa, pn, 0, s, n, 0)
  val () = $A.free<byte>(pa)
in r end

(* The rule of the table that covers the path, first match wins: its index, 15 for a path no rule names *)
fn rule_of {l:agz}{m:pos}{n:nat | n <= m} (s: !$A.arr(byte, l, m), n: int n): int =
  if glob(s, n, ".github/workflows/check.yml") || glob(s, n, ".github/actions/**") || glob(s, n, ".github/bats-version")
     || glob(s, n, ".github/repository-version") || glob(s, n, "tests/groups.json") || glob(s, n, "tests/static/run.sh")
     || glob(s, n, "tests/static/lints/src/bin/ci_groups.bats") || glob(s, n, "tests/static/lints/src/seeded.bats")
     || glob(s, n, "bats.toml") || glob(s, n, "bats.lock") || glob(s, n, "package.json") || glob(s, n, "package-lock.json")
     || glob(s, n, "playwright.config.js") then 0
  else if glob(s, n, "src/**") || glob(s, n, "assets/**") || glob(s, n, "scripts/sync-clients.env")
     || glob(s, n, "tools/sync-clients/**") then 1
  else if glob(s, n, "CLAUDE.md") || glob(s, n, ".claude/**") || glob(s, n, ".github/workflows/text-lint.yml")
     || glob(s, n, ".github/workflows/guidelines-lint.yml") || glob(s, n, ".github/workflows/plan-gate.yml") then 2
  else if glob(s, n, "README.md") || glob(s, n, "ANDROID.md") || glob(s, n, "implementation-plan.md") || glob(s, n, "plan.txt")
     || glob(s, n, "success.txt") || glob(s, n, "ux-review/**") || glob(s, n, "reports/**")
     || glob(s, n, ".github/workflows/deploy.yml") || glob(s, n, ".github/workflows/mutation.yml")
     || glob(s, n, ".github/workflows/relock.yml") || glob(s, n, ".github/workflows/sync-identity.yml")
     || glob(s, n, ".github/workflows/sync-providers.yml") || glob(s, n, ".github/workflows/supersede.yml") then 3
  else if glob(s, n, "test/*.js") || glob(s, n, "vitest.config.js") || glob(s, n, "tests/codec/**") || glob(s, n, "tests/css-size/**")
     || glob(s, n, "tests/layout-cap/**") || glob(s, n, "tests/version/**") || glob(s, n, "tools/review-churn/**")
     || glob(s, n, "tools/job-clock/**") || glob(s, n, "tools/run-id/**") then 4
  else if glob(s, n, "tools/record-gen/**") then 5
  else if glob(s, n, "test/fixtures/**") then 6
  else if glob(s, n, "homepage/**") then 7
  else if glob(s, n, "e2e/*.js") || glob(s, n, "e2e/**/*.js") then 8
  else if glob(s, n, "e2e/**") then 9
  else if glob(s, n, ".githooks/**") then 10
  else if glob(s, n, "tests/static/accept/*/**") || glob(s, n, "tests/static/reject/*/**") then 11
  else if glob(s, n, "tests/static/solver.py") || glob(s, n, "tests/static/solver/**") then 12
  else if glob(s, n, "tests/static/lints/src/proofs_*.bats") || glob(s, n, "tests/static/lints/src/bin/proofs_audit.bats")
     || glob(s, n, "tests/static/proofs-audit/**") || glob(s, n, "tests/static/proofs_audit_verdicts.txt")
     || glob(s, n, "tools/solver-fixtures/**") then 13
  else if glob(s, n, "tests/static/**") then 14
  else 15

fn put_rule_name (out: !$B.builder_v >> $B.builder_v, r: int): void =
  if r = 0 then put_s(out, "CI files")
  else if r = 1 then put_s(out, "the app")
  else if r = 2 then put_s(out, "the agents' guidelines")
  else if r = 3 then put_s(out, "docs and other workflows")
  else if r = 4 then put_s(out, "the build job's tests")
  else if r = 5 then put_s(out, "the record generator")
  else if r = 6 then put_s(out, "test books")
  else if r = 7 then put_s(out, "home page")
  else if r = 8 then put_s(out, "e2e modules")
  else if r = 9 then put_s(out, "e2e files")
  else if r = 10 then put_s(out, "the pre-push hook")
  else if r = 11 then put_s(out, "a static fixture")
  else if r = 12 then put_s(out, "the solver fixtures")
  else if r = 13 then put_s(out, "the proofs audit")
  else if r = 14 then put_s(out, "the static checkers")
  else put_s(out, "unknown path")

(* ---- the e2e modules: every .js, .mjs and .cjs under e2e/, and which imports which ---- *)

fn is_module_name {l:agz}{m:pos}{n:nat | n <= m} (a: !$A.arr(byte, l, m), n: int n): bool =
  ends_with(a, n, ".js") || ends_with(a, n, ".mjs") || ends_with(a, n, ".cjs")

fn walk_one {ld:agz}{md:pos}{nd:nat | nd <= md}{lname:agz}{k:nat | k < NAME_ARRAY}
  (files: !$B.builder_v >> $B.builder_v, dirs: !$B.builder_v >> $B.builder_v, d: !$A.arr(byte, ld, md), dn: int nd,
   name: !$A.arr(byte, lname, NAME_ARRAY), k: int k): void =
  if is_dot_name(name, k) then ()
  else if k <= 0 then ()
  else let
    var b : $B.builder_v = $B.create()
    val () = put_a(b, d, dn)
    val () = put_c(b, BYTE_SLASH)
    val () = put_r(b, name, NAME_ARRAY, 0, k)
    val @(pa, pn) = txt_of(b)
    val dir = (if pn > 0 then is_directory_at(pa, pn) else false): bool
    val modname = is_module_name(name, k)
    val () = put_line_if(dirs, dir, pa, pn, 0, pn)
    val () = put_line_if(files, modname && ~dir, pa, pn, 0, pn)
  in $A.free<byte>(pa) end

fun walk_entries {n:nat}{i:nat | i <= n}{ld:agz}{md:pos}{nd:nat | nd <= md} .<n - i>.
  (files: !$B.builder_v >> $B.builder_v, dirs: !$B.builder_v >> $B.builder_v, entries: !$F.entries(n), n: int n, i: int i,
   d: !$A.arr(byte, ld, md), dn: int nd): void =
  if i >= n then ()
  else let
    val @(name, name_length) = entry_name(entries, i)
    val () = walk_one(files, dirs, d, dn, name, name_length)
    val () = $A.free<byte>(name)
  in walk_entries(files, dirs, entries, n, i + 1, d, dn) end

fn list_into {l:agz}{m:pos}{n:nat | n <= m}{p:nat}{e:int | p <= e; e <= n}
  (files: !$B.builder_v >> $B.builder_v, dirs: !$B.builder_v >> $B.builder_v, q: !$A.arr(byte, l, m), n: int n, p: int p, e: int e): void = let
  val @(da, dn) = txt_sub(q, n, p, e)
  val @(path, pl) = path_of_txt(da, dn)
in
  if pl >= 8192 then let
    val () = $A.free<byte>(path)
  in $A.free<byte>(da) end
  else
    case+ read_directory(path) of
    | ~$R.err(_) => $A.free<byte>(da)
    | ~$R.ok(entries) => let
        val k = $F.entries_count(entries)
        val () = walk_entries(files, dirs, entries, k, 0, da, dn)
        val () = $F.entries_free(entries)
      in $A.free<byte>(da) end
end

fun walk_dirs {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (files: !$B.builder_v >> $B.builder_v, dirs: !$B.builder_v >> $B.builder_v, q: !$A.arr(byte, l, m), n: int n, p: int p): void =
  if p >= n then ()
  else let
    val e = line_end(q, n, p)
    val () = list_into(files, dirs, q, n, p, e)
  in
    if e >= n then () else walk_dirs(files, dirs, q, n, e + 1)
  end

(* The directories of q (consumed), a level at a time *)
fun walk_levels {l:agz}{m:pos}{n:nat | n <= m}{f:nat} .<f>.
  (files: !$B.builder_v >> $B.builder_v, q: $A.arr(byte, l, m), n: int n, fuel: int f): void =
  if fuel <= 0 then $A.free<byte>(q)
  else let
    var next : $B.builder_v = $B.create()
    val () = walk_dirs(files, next, q, n, 0)
    val () = $A.free<byte>(q)
    val @(na, nn) = txt_of(next)
  in
    if nn <= 0 then $A.free<byte>(na) else walk_levels(files, na, nn, fuel - 1)
  end

(* The end of a quoted text whose quote is q, from p: the closing quote, or n when it has none (a single or double quote
   ends at a line end; a backslash keeps the byte after it) *)
fun quote_close {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p, q: int, multiline: bool): [e:nat | p <= e; e <= n] int e =
  if p >= n then n
  else let
    val c = byte_in(a, n, p)
  in
    if c = q then p
    else if c = BYTE_BACKSLASH then (if p + 1 >= n then n else quote_close(a, n, p + 2, q, multiline))
    else if c = BYTE_NL then (if multiline then quote_close(a, n, p + 1, q, multiline) else n)
    else quote_close(a, n, p + 1, q, multiline)
  end

(* A text without its comments: block comments become a space, line comments nothing, strings and template
   literals kept *)
fun strip_js {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, m), n: int n, p: int p): void =
  if p >= n then ()
  else let
    val c = byte_in(a, n, p)
  in
    if c = BYTE_SINGLE_QUOTE || c = BYTE_DOUBLE_QUOTE || c = 96 then let
        val e = quote_close(a, n, p + 1, c, c = 96)
      in
        if e < n then (put_r(out, a, n, p, e + 1); strip_js(out, a, n, e + 1))
        else (put_c(out, c); strip_js(out, a, n, p + 1))
      end
    else if c = BYTE_SLASH then
      (if p + 1 < n then let
          val c2 = byte_in(a, n, p + 1)
        in
          if c2 = BYTE_STAR then let
              val q = find_text(a, n, p + 2, "*/")
            in
              if q + 2 <= n then (put_c(out, BYTE_SPACE); strip_js(out, a, n, q + 2))
              else (put_c(out, c); strip_js(out, a, n, p + 1))
            end
          else if c2 = BYTE_SLASH then strip_js(out, a, n, line_end(a, n, p + 1))
          else (put_c(out, c); strip_js(out, a, n, p + 1))
        end
       else (put_c(out, c); strip_js(out, a, n, p + 1)))
    else (put_c(out, c); strip_js(out, a, n, p + 1))
  end

datavtype stripped =
  | {l:agz}{m:pos | m <= 524288}{n:nat | n <= m} stripped_ok of ($A.arr(byte, l, m), int n)
  | stripped_none of ()

(* The module at the path a[0, n) read and stripped of its comments *)
fn stripped_of {l:agz}{m:pos}{n:nat | n <= m} (a: !$A.arr(byte, l, m), n: int n): stripped = let
  val @(path, p) = path_of_txt(a, n)
in
  if p >= 8192 then let val () = $A.free<byte>(path) in stripped_none() end
  else
    case+ read_large(path) of
    | ~small_ok(ta, tn) => let
        var b : $B.builder_v = $B.create()
        val () = strip_js(b, ta, tn, 0)
        val () = $A.free<byte>(ta)
        val @(sa, sn) = txt_of(b)
      in stripped_ok(sa, sn) end
    | ~small_absent() => stripped_none()
    | ~small_unreadable(_) => stripped_none()
    | ~small_too_large() => stripped_none()
    | ~small_changed() => stripped_none()
end

fn is_word (c: int): bool = (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c = 95
fn is_quote (c: int): bool = c = BYTE_SINGLE_QUOTE || c = BYTE_DOUBLE_QUOTE || c = 96

(* Where IMPORT's quote opens: the position after it, past p *)
datavtype opened(int, int) =
  | {n,p:int}{q:int | p < q; q <= n} opened_at(n, p) of (int q)
  | {n,p:int} not_opened(n, p) of ()

fn quote_after {l:agz}{m:pos}{n:nat | n <= m}{p:nat}{s:nat | p < s; s <= n} (a: !$A.arr(byte, l, m), n: int n, s: int s): opened(n, p) =
  if s >= n then not_opened()
  else if is_quote(byte_in(a, n, s)) then opened_at(s + 1)
  else not_opened()

fn paren_quote {l:agz}{m:pos}{n:nat | n <= m}{p:nat}{s:nat | p < s; s <= n} (a: !$A.arr(byte, l, m), n: int n, s: int s): opened(n, p) =
  if s >= n then not_opened()
  else if byte_in(a, n, s) = BYTE_OPEN_PAREN then quote_after(a, n, skip_space(a, n, s + 1))
  else not_opened()

(* `\bfrom\s*`, `\bimport\s*\(\s*`, `\brequire\s*\(\s*` or `\bimport\s+`, then a quote, at p *)
fn import_quote {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p < n} (a: !$A.arr(byte, l, m), n: int n, p: int p): opened(n, p) =
  if (if p > 0 then is_word(byte_in(a, n, p - 1)) else false) then not_opened()
  else
    case+ has_text_at(a, n, p, "from") of
    | text_here() => quote_after(a, n, skip_space(a, n, p + 4))
    | text_absent() =>
      (case+ has_text_at(a, n, p, "import") of
       | text_here() => let
           val s = skip_space(a, n, p + 6)
         in
           if s >= n then not_opened()
           else if byte_in(a, n, s) = BYTE_OPEN_PAREN then paren_quote(a, n, s)
           else if s > p + 6 then quote_after(a, n, s)
           else not_opened()
         end
       | text_absent() =>
         (case+ has_text_at(a, n, p, "require") of
          | text_here() => paren_quote(a, n, skip_space(a, n, p + 7))
          | text_absent() => not_opened()))

(* `\.{1,2}/[^'"`$]*` then a quote, from q: the closing quote *)
datavtype capture(int, int) =
  | {n,q:int}{c:int | q <= c; c < n} captured(n, q) of (int c)
  | {n,q:int} not_captured(n, q) of ()

fun spec_body {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p): [r:nat | p <= r; r <= n] int r =
  if p >= n then n
  else let
    val c = byte_in(a, n, p)
  in
    if is_quote(c) then p else if c = 36 then n else spec_body(a, n, p + 1)
  end

fn spec_rest {l:agz}{m:pos}{n:nat | n <= m}{q:nat}{b:int | q <= b; b <= n} (a: !$A.arr(byte, l, m), n: int n, b: int b): capture(n, q) = let
  val r = spec_body(a, n, b)
in
  if r < n then captured(r) else not_captured()
end

fn spec_at {l:agz}{m:pos}{n:nat | n <= m}{q:nat | q <= n} (a: !$A.arr(byte, l, m), n: int n, q: int q): capture(n, q) =
  if q + 1 >= n then not_captured()
  else if byte_in(a, n, q) <> BYTE_DOT then not_captured()
  else let
    val c1 = byte_in(a, n, q + 1)
  in
    if c1 = BYTE_SLASH then spec_rest(a, n, q + 2)
    else if c1 <> BYTE_DOT then not_captured()
    else if q + 2 >= n then not_captured()
    else if byte_in(a, n, q + 2) = BYTE_SLASH then spec_rest(a, n, q + 3)
    else not_captured()
  end

(* os.path.normpath of a relative path: the '..' a segment at p and those after it leave for the segments before it *)
fun pending_up {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p): [r:nat] int r = let
  val e = find_byte(a, n, p, BYTE_SLASH)
  val r = (if e >= n then 0 else pending_up(a, n, e + 1)): [r:nat] int r
in
  if e = p then r
  else if span_is(a, n, p, e, ".") then r
  else if span_is(a, n, p, e, "..") then r + 1
  else if r > 0 then r - 1
  else 0
end

fn put_segment {l:agz}{m:pos}{n:nat | n <= m}{f:nat}{u:int | f <= u; u <= n}
  (out: !$B.builder_v >> $B.builder_v, keep: bool, first: bool, a: !$A.arr(byte, l, m), n: int n, f: int f, u: int u): void =
  if keep then (if first then put_r(out, a, n, f, u) else (put_c(out, BYTE_SLASH); put_r(out, a, n, f, u))) else ()

fun put_segments {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, m), n: int n, p: int p, first: bool): bool = let
  val e = find_byte(a, n, p, BYTE_SLASH)
  val r = (if e >= n then 0 else pending_up(a, n, e + 1)): [r:nat] int r
  val normal = (if e = p then false else if span_is(a, n, p, e, ".") then false else ~span_is(a, n, p, e, "..")): bool
  val keep = normal && r = 0
  val () = put_segment(out, keep, first, a, n, p, e)
  val still = first && ~keep
in
  if e >= n then still else put_segments(out, a, n, e + 1, still)
end

fun put_ups {f:nat} .<f>. (out: !$B.builder_v >> $B.builder_v, k: int f, first: bool): void =
  if k <= 0 then ()
  else if first then (put_s(out, ".."); put_ups(out, k - 1, false))
  else (put_s(out, "/.."); put_ups(out, k - 1, false))

fn put_dot (out: !$B.builder_v >> $B.builder_v, empty: bool): void = if empty then put_c(out, BYTE_DOT) else ()

fn normpath {l:agz}{m:pos}{n:nat | n <= m} (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, m), n: int n): void = let
  val ups = pending_up(a, n, 0)
  val () = put_ups(out, ups, true)
  val empty = put_segments(out, a, n, 0, ups <= 0)
in put_dot(out, empty) end

fn exists_js {l:agz}{m:pos}{n:nat | n <= m} (a: !$A.arr(byte, l, m), n: int n): bool = let
  val @(ca, cn) = txt_cat_s(a, n, ".js")
  val r = (if cn > 0 then exists_at(ca, cn) else false): bool
  val () = $A.free<byte>(ca)
in r end

fn put_dir {l:agz}{m:pos}{n:nat | n <= m}{s:nat | s <= n} (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, m), n: int n, slash: int s): void =
  if slash < n then (put_r(out, a, n, 0, slash); put_c(out, BYTE_SLASH)) else ()

fn put_js (out: !$B.builder_v >> $B.builder_v, add: bool): void = if add then put_s(out, ".js") else ()

(* The record `<target>\t<importer>` of the import a[q, c) by the module ia[0, inn): the target joined to the
   importer's directory, normalised, and given `.js` when it is no module and a file of that name is there *)
fn put_import {l:agz}{m:pos}{n:nat | n <= m}{q:nat}{c:int | q <= c; c <= n}
  {li:agz}{mi:pos}{ni:nat | ni <= mi}{lm:agz}{mm:pos}{nm:nat | nm <= mm}
  (recs: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, m), n: int n, q: int q, c: int c,
   ia: !$A.arr(byte, li, mi), inn: int ni, mods: !$A.arr(byte, lm, mm), mn: int nm): void = let
  var j : $B.builder_v = $B.create()
  val slash = last_of(ia, inn, 0, inn, inn, BYTE_SLASH)
  val () = put_dir(j, ia, inn, slash)
  val () = put_r(j, a, n, q, c)
  val @(ja, jn) = txt_of(j)
  var t : $B.builder_v = $B.create()
  val () = normpath(t, ja, jn)
  val () = $A.free<byte>(ja)
  val @(ta, tn) = txt_of(t)
  val known = lines_has(mods, mn, 0, ta, tn, 0, tn)
  val add_js = (if known then false else exists_js(ta, tn)): bool
  val () = put_a(recs, ta, tn)
  val () = put_js(recs, add_js)
  val () = put_c(recs, BYTE_TAB_CHAR)
  val () = put_a(recs, ia, inn)
  val () = put_c(recs, BYTE_NL)
in $A.free<byte>(ta) end

(* IMPORT.findall over a stripped module a[p, n) *)
fun imports_loop {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}
  {li:agz}{mi:pos}{ni:nat | ni <= mi}{lm:agz}{mm:pos}{nm:nat | nm <= mm} .<n - p>.
  (recs: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, m), n: int n, p: int p,
   ia: !$A.arr(byte, li, mi), inn: int ni, mods: !$A.arr(byte, lm, mm), mn: int nm): void =
  if p >= n then ()
  else
    case+ import_quote(a, n, p) of
    | ~not_opened() => imports_loop(recs, a, n, p + 1, ia, inn, mods, mn)
    | ~opened_at(q) =>
      (case+ spec_at(a, n, q) of
       | ~not_captured() => imports_loop(recs, a, n, p + 1, ia, inn, mods, mn)
       | ~captured(c) => (put_import(recs, a, n, q, c, ia, inn, mods, mn); imports_loop(recs, a, n, c + 1, ia, inn, mods, mn)))

fn module_imports {lm:agz}{mm:pos}{nm:nat | nm <= mm}{p:nat}{e:int | p <= e; e <= nm}
  (recs: !$B.builder_v >> $B.builder_v, mods: !$A.arr(byte, lm, mm), mn: int nm, p: int p, e: int e): void = let
  val @(ia, inn) = txt_sub(mods, mn, p, e)
in
  case+ stripped_of(ia, inn) of
  | ~stripped_none() => $A.free<byte>(ia)
  | ~stripped_ok(sa, sn) => let
      val () = imports_loop(recs, sa, sn, 0, ia, inn, mods, mn)
      val () = $A.free<byte>(sa)
    in $A.free<byte>(ia) end
end

fun module_loop {lm:agz}{mm:pos}{nm:nat | nm <= mm}{p:nat | p <= nm} .<nm - p>.
  (recs: !$B.builder_v >> $B.builder_v, mods: !$A.arr(byte, lm, mm), mn: int nm, p: int p): void =
  if p >= mn then ()
  else let
    val e = line_end(mods, mn, p)
    val () = module_imports(recs, mods, mn, p, e)
  in
    if e >= mn then () else module_loop(recs, mods, mn, e + 1)
  end

(* Every module under e2e/, one a line *)
fn tree_modules (): txt = let
  var files : $B.builder_v = $B.create()
  val @(qa, qn) = txt_of_s("e2e")
  val () = walk_levels(files, qa, qn, 64)
in txt_of(files) end

(* `<target>\t<importer>` for each import of each module *)
fn tree_records {lm:agz}{mm:pos}{nm:nat | nm <= mm} (mods: !$A.arr(byte, lm, mm), mn: int nm): txt = let
  var r : $B.builder_v = $B.create()
  val () = module_loop(r, mods, mn, 0)
in txt_of(r) end

fn put_after_tab {l:agz}{m:pos}{n:nat | n <= m}{t:nat}{e:int | t <= e; e <= n}
  (out: !$B.builder_v >> $B.builder_v, keep: bool, a: !$A.arr(byte, l, m), n: int n, t: int t, e: int e): void =
  if keep then (if t < e then (put_r(out, a, n, t + 1, e); put_c(out, BYTE_NL)) else ()) else ()

(* One pass of reaching: the importers of the targets in seen that are not in it, appended; whether there was one *)
fun reach_pass {lr:agz}{mr:pos}{nr:nat | nr <= mr}{ls:agz}{ms:pos}{ns:nat | ns <= ms}{p:nat | p <= nr} .<nr - p>.
  (out: !$B.builder_v >> $B.builder_v, recs: !$A.arr(byte, lr, mr), rn: int nr, p: int p,
   seen: !$A.arr(byte, ls, ms), sn: int ns, added: bool): bool =
  if p >= rn then added
  else let
    val e = line_end(recs, rn, p)
    val t = tab_in(recs, rn, p, e)
    val add = (if t >= e then false
      else if ~lines_has(seen, sn, 0, recs, rn, p, t) then false
      else ~lines_has(seen, sn, 0, recs, rn, t + 1, e)): bool
    val () = put_after_tab(out, add, recs, rn, t, e)
  in
    if e >= rn then (added || add) else reach_pass(out, recs, rn, e + 1, seen, sn, added || add)
  end

fun reach_loop {lr:agz}{mr:pos}{nr:nat | nr <= mr}{ls:agz}{ms:pos | ms <= 524288}{ns:nat | ns <= ms}{f:nat} .<f>.
  (recs: !$A.arr(byte, lr, mr), rn: int nr, seen: $A.arr(byte, ls, ms), sn: int ns, fuel: int f): txt =
  if fuel <= 0 then @(seen, sn)
  else let
    var b : $B.builder_v = $B.create()
    val () = put_a(b, seen, sn)
    val added = reach_pass(b, recs, rn, 0, seen, sn, false)
    val () = $A.free<byte>(seen)
    val @(ba, bn) = txt_of(b)
  in
    if added then reach_loop(recs, rn, ba, bn, fuel - 1) else @(ba, bn)
  end

(* Whether a[f, u) ends with the text *)
fn span_ends {l:agz}{m:pos}{n:nat | n <= m}{f:nat}{u:int | f <= u; u <= n}{sn:nat}
  (a: !$A.arr(byte, l, m), n: int n, f: int f, u: int u, s: string sn): bool = let
  val sl = g1u2i(string1_length(s))
in
  if u - f < sl then false else text_is_here(has_text_at(a, n, u - sl, s))
end

fun spec_lines {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, m), n: int n, p: int p): void =
  if p >= n then ()
  else let
    val e = line_end(a, n, p)
    val () = put_line_if(out, span_ends(a, n, p, e, ".spec.js"), a, n, p, e)
  in
    if e >= n then () else spec_lines(out, a, n, e + 1)
  end

(* The specs that are one of the modules of seen (consumed) or import one, however far;
   none is every spec *)
fn reaching {ls:agz}{ms:pos | ms <= 524288}{ns:nat | ns <= ms}{lr:agz}{mr:pos}{nr:nat | nr <= mr}
  (seen: $A.arr(byte, ls, ms), sn: int ns, recs: !$A.arr(byte, lr, mr), rn: int nr): sel = let
  val @(fa, fk) = reach_loop(recs, rn, seen, sn, rn + 2)
  var specs : $B.builder_v = $B.create()
  val () = spec_lines(specs, fa, fk, 0)
  val () = $A.free<byte>(fa)
  val @(sa, sk) = txt_of(specs)
  var sorted : $B.builder_v = $B.create()
  val () = put_sorted(sorted, sa, sk, false, 0, 0, "", sk + 1)
  val () = $A.free<byte>(sa)
  val @(oa, on) = txt_of(sorted)
in
  if on <= 0 then let val () = $A.free<byte>(oa) in sel_all() end else sel_set(oa, on)
end

(* Whether b[f, u) is at a[p] *)
fun match_at {la:agz}{ma:pos}{na:nat | na <= ma}{lb:agz}{mb:pos}{nb:nat | nb <= mb}{p:nat | p <= na}{f:nat}{u:int | f <= u; u <= nb} .<u - f>.
  (a: !$A.arr(byte, la, ma), na: int na, p: int p, b: !$A.arr(byte, lb, mb), nb: int nb, f: int f, u: int u): bool =
  if f >= u then true
  else if p >= na then false
  else if byte_in(a, na, p) = byte_in(b, nb, f) then match_at(a, na, p + 1, b, nb, f + 1, u)
  else false

(* Python's `b[f:u] in a` *)
fun span_in {la:agz}{ma:pos}{na:nat | na <= ma}{lb:agz}{mb:pos}{nb:nat | nb <= mb}{p:nat | p <= na}{f:nat}{u:int | f <= u; u <= nb} .<na - p>.
  (a: !$A.arr(byte, la, ma), na: int na, p: int p, b: !$A.arr(byte, lb, mb), nb: int nb, f: int f, u: int u): bool =
  if f >= u then true
  else if p >= na then false
  else if match_at(a, na, p, b, nb, f, u) then true
  else span_in(a, na, p + 1, b, nb, f, u)

fn second_in {la:agz}{ma:pos}{na:nat | na <= ma}{lp:agz}{mp:pos}{np:nat | np <= mp}
  (a: !$A.arr(byte, la, ma), na: int na, path: !$A.arr(byte, lp, mp), pn: int np, two: !found_span(np)): bool =
  case+ two of
  | span_at(f, u) => span_in(a, na, 0, path, pn, f, u)
  | span_none() => false

fn module_named {lm:agz}{mm:pos}{nm:nat | nm <= mm}{p:nat}{e:int | p <= e; e <= nm}{lp:agz}{mp:pos}{np:nat | np <= mp}
  {f1:nat}{u1:int | f1 <= u1; u1 <= np}
  (out: !$B.builder_v >> $B.builder_v, mods: !$A.arr(byte, lm, mm), mn: int nm, p: int p, e: int e,
   path: !$A.arr(byte, lp, mp), pn: int np, f1: int f1, u1: int u1, two: !found_span(np)): void = let
  val @(ia, inn) = txt_sub(mods, mn, p, e)
in
  case+ stripped_of(ia, inn) of
  | ~stripped_none() => $A.free<byte>(ia)
  | ~stripped_ok(sa, sn) => let
      val hit = (if span_in(sa, sn, 0, path, pn, f1, u1) then true else second_in(sa, sn, path, pn, two)): bool
      val () = put_line_if(out, hit, ia, inn, 0, inn)
      val () = $A.free<byte>(sa)
    in $A.free<byte>(ia) end
end

fun named_loop {lm:agz}{mm:pos}{nm:nat | nm <= mm}{p:nat | p <= nm}{lp:agz}{mp:pos}{np:nat | np <= mp}
  {f1:nat}{u1:int | f1 <= u1; u1 <= np} .<nm - p>.
  (out: !$B.builder_v >> $B.builder_v, mods: !$A.arr(byte, lm, mm), mn: int nm, p: int p,
   path: !$A.arr(byte, lp, mp), pn: int np, f1: int f1, u1: int u1, two: !found_span(np)): void =
  if p >= mn then ()
  else let
    val e = line_end(mods, mn, p)
    val () = module_named(out, mods, mn, p, e, path, pn, f1, u1, two)
  in
    if e >= mn then () else named_loop(out, mods, mn, e + 1, path, pn, f1, u1, two)
  end

(* The specs reaching a module whose text names the path's file (with by_fixture, or
   the directory under test/fixtures/ it is in); none named is every spec *)
fn named_in_modules {lp:agz}{mp:pos}{np:nat | np <= mp}{lm:agz}{mm:pos}{nm:nat | nm <= mm}{lr:agz}{mr:pos}{nr:nat | nr <= mr}
  (path: !$A.arr(byte, lp, mp), pn: int np, by_fixture: bool,
   mods: !$A.arr(byte, lm, mm), mn: int nm, recs: !$A.arr(byte, lr, mr), rn: int nr): sel = let
  val slash = last_of(path, pn, 0, pn, pn, BYTE_SLASH)
  val base = start_after(slash, 0, pn)
  val deeper = (if ~by_fixture then false
    else if slash < 14 then false
    else text_is_here(has_text_at(path, pn, 0, "test/fixtures/"))): bool
  val two = (if ~deeper then span_none()
    else if pn >= 14 then span_at(14, find_byte(path, pn, 14, BYTE_SLASH))
    else span_none()): found_span(np)
  var named : $B.builder_v = $B.create()
  val () = named_loop(named, mods, mn, 0, path, pn, base, pn, two)
  val () = span_free(two)
  val @(na, nn) = txt_of(named)
in
  if nn <= 0 then let val () = $A.free<byte>(na) in sel_all() end
  else reaching(na, nn, recs, rn)
end

fn seen_of {l:agz}{m:pos}{n:nat | n <= m} (a: !$A.arr(byte, l, m), n: int n): txt = let
  var b : $B.builder_v = $B.create()
  val () = put_a(b, a, n)
  val () = put_c(b, BYTE_NL)
in txt_of(b) end

fn reaching_path {lp:agz}{mp:pos}{np:nat | np <= mp}{lr:agz}{mr:pos}{nr:nat | nr <= mr}
  (path: !$A.arr(byte, lp, mp), pn: int np, recs: !$A.arr(byte, lr, mr), rn: int nr): sel = let
  val @(sa, sn) = seen_of(path, pn)
in reaching(sa, sn, recs, rn) end

#define BYTE_D 68

(* What a path selects of the e2e specs: the rule's ALL, NONE, or its function (a deletion is every spec) *)
fn e2e_sel {lp:agz}{mp:pos}{np:nat | np <= mp}{lm:agz}{mm:pos}{nm:nat | nm <= mm}{lr:agz}{mr:pos}{nr:nat | nr <= mr}
  (rule: int, status: int, path: !$A.arr(byte, lp, mp), pn: int np,
   mods: !$A.arr(byte, lm, mm), mn: int nm, recs: !$A.arr(byte, lr, mr), rn: int nr): sel =
  if rule = 0 || rule = 1 || rule = 7 || rule = 15 then sel_all()
  else if rule = 6 || rule = 8 || rule = 9 then
    (if status = BYTE_D then sel_all()
     else if rule = 8 then reaching_path(path, pn, recs, rn)
     else named_in_modules(path, pn, rule = 6, mods, mn, recs, rn))
  else sel_none()

(* tests/static/accept/<name>/... or reject/<name>/...: that fixture, or every member when it is no directory *)
fn static_fixture {lp:agz}{mp:pos}{np:nat | np <= mp} (path: !$A.arr(byte, lp, mp), pn: int np): sel =
  if pn <= 13 then sel_all()
  else let
    val v = find_byte(path, pn, 13, BYTE_SLASH)
  in
    if v >= pn then sel_all()
    else let
      val e = find_byte(path, pn, v + 1, BYTE_SLASH)
      val @(da, dn) = txt_sub(path, pn, 0, e)
      val d = (if dn > 0 then is_directory_at(da, dn) else false): bool
      val () = $A.free<byte>(da)
    in
      if d then let
        var b : $B.builder_v = $B.create()
        val () = put_r(b, path, pn, 13, e)
        val () = put_c(b, BYTE_NL)
      in sel_of(b) end
      else sel_all()
    end
  end

fn static_sel {lp:agz}{mp:pos}{np:nat | np <= mp} (rule: int, path: !$A.arr(byte, lp, mp), pn: int np): sel =
  if rule = 0 || rule = 1 || rule = 15 then sel_all()
  else if rule = 2 || rule = 5 || rule = 8 || rule = 9 || rule = 10 || rule = 14 then sel_one("checkers")
  else if rule = 11 then static_fixture(path, pn)
  else if rule = 12 then sel_one("solver")
  else if rule = 13 then sel_one("checkers\nsolver")
  else sel_none()

fn name_start {l:agz}{m:pos}{n:nat | n <= m}{p:nat}{e:int | p <= e; e <= n}
  (a: !$A.arr(byte, l, m), n: int n, p: int p, e: int e): [x:int | p <= x; x <= e] int x =
  if span_ends(a, n, p, e, ".js") then start_after(last_of(a, n, p, e, e, BYTE_SLASH), p, e) else p

(* The names of s[0, n) appended, a name that ends with .js as its file name *)
fun map_names {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, m), n: int n, p: int p): void =
  if p >= n then ()
  else let
    val e = line_end(a, n, p)
    val from = name_start(a, n, p, e)
    val () = put_r(out, a, n, from, e)
    val () = put_c(out, BYTE_NL)
  in
    if e >= n then () else map_names(out, a, n, e + 1)
  end

fun count_eq {l:agz}{m:pos}{n:nat | n <= m}{f:nat}{u:int | f <= u; u <= n}{p:nat | p <= n}{c:nat} .<n - p>.
  (s: !$A.arr(byte, l, m), n: int n, p: int p, f: int f, u: int u, c: int c): [r:nat] int r =
  if p >= n then c
  else let
    val e = line_end(s, n, p)
    val same = cmp_self(s, n, p, e, f, u) = 0
  in
    if e >= n then (if same then c + 1 else c)
    else if same then count_eq(s, n, e + 1, f, u, c + 1)
    else count_eq(s, n, e + 1, f, u, c)
  end

fun put_times {l:agz}{m:pos}{n:nat | n <= m}{f:nat}{u:int | f <= u; u <= n}{k:nat} .<k>.
  (out: !$B.builder_v >> $B.builder_v, s: !$A.arr(byte, l, m), n: int n, f: int f, u: int u, k: int k, first: bool): void =
  if k <= 0 then ()
  else (put_sep(out, first); put_r(out, s, n, f, u); put_times(out, s, n, f, u, k - 1, false))

(* ', '.join(sorted(set(lines))): a name once, however often a joined selection holds it *)
fun join_sorted {l:agz}{m:pos}{n:nat | n <= m}{pf:nat}{pu:int | pf <= pu; pu <= n}{fu:nat} .<fu>.
  (out: !$B.builder_v >> $B.builder_v, s: !$A.arr(byte, l, m), n: int n, has_prev: bool, pf: int pf, pu: int pu,
   first: bool, fuel: int fu): void =
  if fuel <= 0 then ()
  else
    case+ min_above(s, n, 0, has_prev, pf, pu, span_none()) of
    | ~span_none() => ()
    | ~span_at(f, u) => let
        val k = count_eq(s, n, 0, f, u, 0)
        val () = put_times(out, s, n, f, u, (if k > 0 then 1 else 0): natLte(1), first)
      in join_sorted(out, s, n, true, f, u, false, fuel - 1) end

fn describe_set {l:agz}{m:pos}{n:nat | n <= m} (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, m), n: int n): void =
  if n <= 0 then put_s(out, "none")
  else let
    var mb : $B.builder_v = $B.create()
    val () = map_names(mb, a, n, 0)
    val @(ma, mn) = txt_of(mb)
    val () = join_sorted(out, ma, mn, false, 0, 0, true, mn + 1)
  in $A.free<byte>(ma) end

(* A selection said: all, none, or the names sorted *)
fn describe (out: !$B.builder_v >> $B.builder_v, s: sel): sel =
  case+ s of
  | ~sel_all() => let val () = put_s(out, "all") in sel_all() end
  | ~sel_set(a, n) => let val () = describe_set(out, a, n) in sel_set(a, n) end

(* The selection of the changes `<status>\t<path>` of c[p, cn), each with its reason appended to why *)
fun select_loop {lc:agz}{mc:pos}{nc:nat | nc <= mc}{p:nat | p <= nc}
  {lm:agz}{mm:pos}{nm:nat | nm <= mm}{lr:agz}{mr:pos}{nr:nat | nr <= mr} .<nc - p>.
  (why: !$B.builder_v >> $B.builder_v, te: sel, ts: sel, c: !$A.arr(byte, lc, mc), cn: int nc, p: int p,
   mods: !$A.arr(byte, lm, mm), mn: int nm, recs: !$A.arr(byte, lr, mr), rn: int nr): @(sel, sel) =
  if p >= cn then @(te, ts)
  else let
    val e = line_end(c, cn, p)
  in
    if p + 2 > e then (if e >= cn then @(te, ts) else select_loop(why, te, ts, c, cn, e + 1, mods, mn, recs, rn))
    else let
      val status = byte_in(c, cn, p)
      val @(pa, pn) = txt_sub(c, cn, p + 2, e)
      val rule = rule_of(pa, pn)
      val se = e2e_sel(rule, status, pa, pn, mods, mn, recs, rn)
      val ss = static_sel(rule, pa, pn)
      val () = put_c(why, status)
      val () = put_c(why, BYTE_SPACE)
      val () = put_a(why, pa, pn)
      val () = put_s(why, ": ")
      val () = put_rule_name(why, rule)
      val () = put_s(why, " -> e2e ")
      val se = describe(why, se)
      val () = put_s(why, ", static ")
      val ss = describe(why, ss)
      val () = put_c(why, BYTE_NL)
      val () = $A.free<byte>(pa)
      val te = sel_join(te, se)
      val ts = sel_join(ts, ss)
    in
      if e >= cn then @(te, ts) else select_loop(why, te, ts, c, cn, e + 1, mods, mn, recs, rn)
    end
  end

(* git diff -z's `<status>\0<path>\0` pairs as `<status>\t<path>` lines (the status's first byte) *)
fun nul_pairs {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, m), n: int n, p: int p): void =
  if p >= n then ()
  else let
    val e1 = find_byte(a, n, p, 0)
  in
    if e1 >= n then ()
    else let
      val e2 = find_byte(a, n, e1 + 1, 0)
      val () = put_r(out, a, n, p, span_head(p, e1, 1))
      val () = put_c(out, BYTE_TAB_CHAR)
      val () = put_r(out, a, n, e1 + 1, e2)
      val () = put_c(out, BYTE_NL)
    in
      if e2 >= n then () else nul_pairs(out, a, n, e2 + 1)
    end
  end

fn arg_if {sn:nat} (out: !$B.builder_v >> $B.builder_v, keep: bool, s: string sn): void = if keep then arg_s(out, s) else ()

datavtype changes =
  | {l:agz}{m:pos | m <= 524288}{n:nat | n <= m} changes_of of ($A.arr(byte, l, m), int n)
  | changes_failed of ()

(* The paths changed since base: git diff --no-renames --name-status -z <base> [HEAD]; with HEAD, the commit,
   without it the working tree's tracked files *)
fn git_changes {lb:agz}{mb:pos}{nb:nat | nb <= mb} (base: !$A.arr(byte, lb, mb), bn: int nb, head: bool): changes = let
  var c : $B.builder_v = $B.create()
  val () = arg_s(c, "git")
  val () = arg_s(c, "diff")
  val () = arg_s(c, "--no-renames")
  val () = arg_s(c, "--name-status")
  val () = arg_s(c, "-z")
  val () = arg_a(c, base, bn)
  val () = arg_if(c, head, "HEAD")
in
  case+ out_of("git", c) of
  | ~ran_not_started(_) => let
      val () = prerr! ("error: git could not be started")
      val () = prerr_newline()
    in changes_failed() end
  | ~ran_end(status, oa, on) =>
    if status <> 0 then let
      val () = $A.free<byte>(oa)
      val () = prerr! ("error: git diff failed with status ", status)
      val () = prerr_newline()
    in changes_failed() end
    else let
      var b : $B.builder_v = $B.create()
      val () = nul_pairs(b, oa, on, 0)
      val () = $A.free<byte>(oa)
      val @(ca, cn) = txt_of(b)
    in changes_of(ca, cn) end
end

datavtype planned =
  | planned_ok of (sel, sel)
  | planned_failed of ()

(* Whether a change `<status>\t<path>` of c[p, cn) is under e2e/ or test/fixtures/ *)
fun needs_tree {lc:agz}{mc:pos}{nc:nat | nc <= mc}{p:nat | p <= nc} .<nc - p>.
  (c: !$A.arr(byte, lc, mc), cn: int nc, p: int p): bool =
  if p >= cn then false
  else let
    val e = line_end(c, cn, p)
  in
    if text_is_here(has_text_at(c, cn, p + 2, "e2e/")) || text_is_here(has_text_at(c, cn, p + 2, "test/fixtures/")) then true
    else if e >= cn then false else needs_tree(c, cn, e + 1)
  end

(* What the change selects, or everything with no change to go by *)
fn select_changes {lc:agz}{mc:pos}{nc:nat | nc <= mc}
  (why: !$B.builder_v >> $B.builder_v, c: !$A.arr(byte, lc, mc), cn: int nc): @(sel, sel) =
  if cn <= 0 then let
    val () = put_s(why, "no change to go by: everything\n")
  in @(sel_all(), sel_all()) end
  else let
    (* the e2e tree is read only for a change the e2e rules read it for (the e2e modules and files, the test books) *)
    val @(ma, mn) = (if needs_tree(c, cn, 0) then tree_modules() else txt_of($B.create())): txt
    val @(ra, rn) = (if mn > 0 then tree_records(ma, mn) else txt_of($B.create())): txt
    val r = select_loop(why, sel_none(), sel_none(), c, cn, 0, ma, mn, ra, rn)
    val () = $A.free<byte>(ma)
    val () = $A.free<byte>(ra)
  in r end

fn plan_selection {lb:agz}{mb:pos}{nb:nat | nb <= mb}
  (why: !$B.builder_v >> $B.builder_v, base: !$A.arr(byte, lb, mb), bn: int nb, use_changes: bool): planned =
  if ~use_changes then let
    val () = put_s(why, "no base (a push, a merge group, a dispatch or the nightly run): everything\n")
  in planned_ok(sel_all(), sel_all()) end
  else
    case+ git_changes(base, bn, true) of
    | ~changes_failed() => planned_failed()
    | ~changes_of(ca, cn) => let
        val @(se, ss) = select_changes(why, ca, cn)
        val () = $A.free<byte>(ca)
      in planned_ok(se, ss) end

(* ---- what every group runs ---- *)

fn sel_parts (s: sel): [l:agz][m:pos | m <= 524288][n:nat | n <= m] @(bool, $A.arr(byte, l, m), int n) =
  case+ s of
  | ~sel_all() => let
      val @(a, n) = txt_of($B.create())
    in @(true, a, n) end
  | ~sel_set(a, n) => @(false, a, n)

(* Whether `e2e/<spec>` of a record of the group g[gf, gu) is a line of s *)
fun group_has_spec {lr:agz}{mr:pos}{nr:nat | nr <= mr}{q:nat | q <= nr}{lg:agz}{mg:pos}{ng:nat | ng <= mg}
  {gf:nat}{gu:int | gf <= gu; gu <= ng}{ls:agz}{ms:pos}{ns:nat | ns <= ms} .<nr - q>.
  (r: !$A.arr(byte, lr, mr), rn: int nr, q: int q, g: !$A.arr(byte, lg, mg), gn: int ng, gf: int gf, gu: int gu,
   s: !$A.arr(byte, ls, ms), sn: int ns): bool =
  if q >= rn then false
  else let
    val e = line_end(r, rn, q)
    val t = tab_in(r, rn, q, e)
    val hit = (if t >= e then false
      else if cmp_loop(r, rn, q, t, g, gn, gf, gu) <> 0 then false
      else let
        var b : $B.builder_v = $B.create()
        val () = put_s(b, "e2e/")
        val () = put_r(b, r, rn, t + 1, e)
        val @(xa, xn) = txt_of(b)
        val h = lines_has(s, sn, 0, xa, xn, 0, xn)
        val () = $A.free<byte>(xa)
      in h end): bool
  in
    if hit then true else if e >= rn then false else group_has_spec(r, rn, e + 1, g, gn, gf, gu, s, sn)
  end

fn put_comma (out: !$B.builder_v >> $B.builder_v, first: bool): void = if first then () else put_c(out, 44)

fn put_bool (out: !$B.builder_v >> $B.builder_v, v: bool): void = if v then put_s(out, "true") else put_s(out, "false")

(* e2e_run: {"<group>":true|false,...} in the order of tests/groups.json; the groups that run, one a line, to ran *)
fun e2e_plan_loop {lg:agz}{mg:pos}{ng:nat | ng <= mg}{p:nat | p <= ng}{lr:agz}{mr:pos}{nr:nat | nr <= mr}
  {ls:agz}{ms:pos}{ns:nat | ns <= ms} .<ng - p>.
  (json: !$B.builder_v >> $B.builder_v, ran: !$B.builder_v >> $B.builder_v, g: !$A.arr(byte, lg, mg), gn: int ng, p: int p,
   r: !$A.arr(byte, lr, mr), rn: int nr, all: bool, s: !$A.arr(byte, ls, ms), sn: int ns, first: bool): void =
  if p >= gn then ()
  else let
    val e = line_end(g, gn, p)
    val run = (if all then true else group_has_spec(r, rn, 0, g, gn, p, e, s, sn)): bool
    val () = put_comma(json, first)
    val () = put_c(json, BYTE_DOUBLE_QUOTE)
    val () = put_r(json, g, gn, p, e)
    val () = put_s(json, "\":")
    val () = put_bool(json, run)
    val () = put_line_if(ran, run, g, gn, p, e)
  in
    if e >= gn then () else e2e_plan_loop(json, ran, g, gn, e + 1, r, rn, all, s, sn, false)
  end

(* The records of the group g[gf, gu): how many, and whether every one is a mutation member *)
fun group_count {lr:agz}{mr:pos}{nr:nat | nr <= mr}{q:nat | q <= nr}{lg:agz}{mg:pos}{ng:nat | ng <= mg}
  {gf:nat}{gu:int | gf <= gu; gu <= ng} .<nr - q>.
  (r: !$A.arr(byte, lr, mr), rn: int nr, q: int q, g: !$A.arr(byte, lg, mg), gn: int ng, gf: int gf, gu: int gu,
   count: int, other: int): @(int, int) =
  if q >= rn then @(count, other)
  else let
    val e = line_end(r, rn, q)
    val t = tab_in(r, rn, q, e)
    val mine = (if t >= e then false else cmp_loop(r, rn, q, t, g, gn, gf, gu) = 0): bool
    val mutation = (if t >= e then false else text_is_here(has_text_at(r, rn, t + 1, "mutation/"))): bool
    val count2 = (if mine then count + 1 else count): int
    val other2 = (if mine && ~mutation then other + 1 else other): int
  in
    if e >= rn then @(count2, other2) else group_count(r, rn, e + 1, g, gn, gf, gu, count2, other2)
  end

fn put_member {l:agz}{m:pos}{n:nat | n <= m}{t:nat}{e:int | t <= e; e <= n}
  (out: !$B.builder_v >> $B.builder_v, keep: bool, first: bool, a: !$A.arr(byte, l, m), n: int n, t: int t, e: int e): void =
  if keep then (if t < e then (if first then put_r(out, a, n, t + 1, e) else (put_c(out, BYTE_SPACE); put_r(out, a, n, t + 1, e))) else ())
  else ()

(* The members of the group g[gf, gu) that are no mutation members (with skip_mutation) and are selected (all, or a line of s), joined by
   spaces; how many *)
fun chosen_loop {lr:agz}{mr:pos}{nr:nat | nr <= mr}{q:nat | q <= nr}{lg:agz}{mg:pos}{ng:nat | ng <= mg}
  {gf:nat}{gu:int | gf <= gu; gu <= ng}{ls:agz}{ms:pos}{ns:nat | ns <= ms} .<nr - q>.
  (out: !$B.builder_v >> $B.builder_v, r: !$A.arr(byte, lr, mr), rn: int nr, q: int q,
   g: !$A.arr(byte, lg, mg), gn: int ng, gf: int gf, gu: int gu, skip_mutation: bool, all: bool,
   s: !$A.arr(byte, ls, ms), sn: int ns, k: int): int =
  if q >= rn then k
  else let
    val e = line_end(r, rn, q)
    val t = tab_in(r, rn, q, e)
    val keep = (if t >= e then false
      else if cmp_loop(r, rn, q, t, g, gn, gf, gu) <> 0 then false
      else if (if skip_mutation then text_is_here(has_text_at(r, rn, t + 1, "mutation/")) else false) then false
      else if all then true
      else lines_has(s, sn, 0, r, rn, t + 1, e)): bool
    val () = put_member(out, keep, k = 0, r, rn, t, e)
    val k2 = (if keep then k + 1 else k): int
  in
    if e >= rn then k2 else chosen_loop(out, r, rn, e + 1, g, gn, gf, gu, skip_mutation, all, s, sn, k2)
  end

(* Whether mutation_check.py would mutate a lemma of the member r[f, u) for the change since base: 1, else 0, or -1
   when it could not say (keyword: affected; the lemma parser is mutation_check.py's, whose bats form is bats#663) *)
fn mutation_yes {lr:agz}{mr:pos}{nr:nat | nr <= mr}{f:nat}{u:int | f <= u; u <= nr}{lb:agz}{mb:pos}{nb:nat | nb <= mb}
  (r: !$A.arr(byte, lr, mr), rn: int nr, f: int f, u: int u, base: !$A.arr(byte, lb, mb), bn: int nb): int = let
  var c : $B.builder_v = $B.create()
  val () = arg_s(c, "python3")
  val () = arg_s(c, "-B")
  val () = arg_s(c, "-I")
  val () = arg_s(c, "tests/static/mutation_check.py")
  val () = arg_s(c, "--list")
  val () = arg_s(c, "--member")
  val () = put_r(c, r, rn, f, u)
  val () = put_c(c, 0)
  val () = arg_s(c, "--diff")
  val () = arg_a(c, base, bn)
in
  case+ out_of("python3", c) of
  | ~ran_not_started(_) => ~1
  | ~ran_end(status, oa, on) => let
      val unchanged = text_is_here(has_text_at(oa, on, 0, "UNCHANGED "))
      val () = $A.free<byte>(oa)
    in
      if status <> 0 then ~1 else if unchanged then 0 else 1
    end
end

(* Whether something runs, over the mutation members of the group g[gf, gu): the first that answers 1, or -1 *)
fun mutation_any {lr:agz}{mr:pos}{nr:nat | nr <= mr}{q:nat | q <= nr}{lg:agz}{mg:pos}{ng:nat | ng <= mg}
  {gf:nat}{gu:int | gf <= gu; gu <= ng}{lb:agz}{mb:pos}{nb:nat | nb <= mb} .<nr - q>.
  (r: !$A.arr(byte, lr, mr), rn: int nr, q: int q, g: !$A.arr(byte, lg, mg), gn: int ng, gf: int gf, gu: int gu,
   base: !$A.arr(byte, lb, mb), bn: int nb): int =
  if q >= rn then 0
  else let
    val e = line_end(r, rn, q)
    val t = tab_in(r, rn, q, e)
    val answer = (if t >= e then 0
      else if cmp_loop(r, rn, q, t, g, gn, gf, gu) <> 0 then 0
      else mutation_yes(r, rn, t + 1, e, base, bn)): int
  in
    if answer <> 0 then answer else if e >= rn then 0 else mutation_any(r, rn, e + 1, g, gn, gf, gu, base, bn)
  end

(* The members a static group runs, joined by spaces into out: its mutation members whole when the change can have made
   one of their lemmas vacuous (none with no base), else the selected ones; how many, or -1 *)
fn group_members {lr:agz}{mr:pos}{nr:nat | nr <= mr}{lg:agz}{mg:pos}{ng:nat | ng <= mg}
  {gf:nat}{gu:int | gf <= gu; gu <= ng}{ls:agz}{ms:pos}{ns:nat | ns <= ms}{lb:agz}{mb:pos}{nb:nat | nb <= mb}
  (out: !$B.builder_v >> $B.builder_v, r: !$A.arr(byte, lr, mr), rn: int nr, g: !$A.arr(byte, lg, mg), gn: int ng,
   gf: int gf, gu: int gu, only_mutation: bool, all: bool, s: !$A.arr(byte, ls, ms), sn: int ns,
   mutation_on: bool, base: !$A.arr(byte, lb, mb), bn: int nb): int =
  if ~only_mutation then chosen_loop(out, r, rn, 0, g, gn, gf, gu, true, all, s, sn, 0)
  else if ~mutation_on then 0
  else let
    val answer = mutation_any(r, rn, 0, g, gn, gf, gu, base, bn)
  in
    if answer < 0 then ~1
    else if answer = 0 then 0
    else chosen_loop(out, r, rn, 0, g, gn, gf, gu, false, true, s, sn, 0)
  end

fn put_report_count (out: !$B.builder_v >> $B.builder_v, k: int, total: int, members: bool): void =
  if k <= 0 then put_s(out, "nothing")
  else (put_i(out, k); put_s(out, " of "); put_i(out, total); put_s(out, " members"))

fn put_report_members {l:agz}{m:pos}{n:nat | n <= m} (out: !$B.builder_v >> $B.builder_v, k: int, a: !$A.arr(byte, l, m), n: int n): void =
  if k > 0 && k <= 6 then (put_s(out, " ("); put_a(out, a, n); put_c(out, 41)) else ()

(* static_run: {"<group>":{"members":"<a b>","bats":true|false},...} in the order of tests/groups.json; the groups
   with members, one a line, to nonempty; a report line for each; false when a mutation member could not be asked *)
fun static_plan_loop {lg:agz}{mg:pos}{ng:nat | ng <= mg}{p:nat | p <= ng}{lr:agz}{mr:pos}{nr:nat | nr <= mr}
  {ls:agz}{ms:pos}{ns:nat | ns <= ms}{lb:agz}{mb:pos}{nb:nat | nb <= mb} .<ng - p>.
  (json: !$B.builder_v >> $B.builder_v, nonempty: !$B.builder_v >> $B.builder_v, report: !$B.builder_v >> $B.builder_v,
   g: !$A.arr(byte, lg, mg), gn: int ng, p: int p, r: !$A.arr(byte, lr, mr), rn: int nr,
   all: bool, s: !$A.arr(byte, ls, ms), sn: int ns, mutation_on: bool, base: !$A.arr(byte, lb, mb), bn: int nb,
   first: bool, ok: bool): bool =
  if p >= gn then ok
  else let
    val e = line_end(g, gn, p)
    val @(total, other) = group_count(r, rn, 0, g, gn, p, e, 0, 0)
    var mb : $B.builder_v = $B.create()
    val k = group_members(mb, r, rn, g, gn, p, e, other = 0, all, s, sn, mutation_on, base, bn)
    val @(ma, mn) = txt_of(mb)
    val () = put_comma(json, first)
    val () = put_c(json, BYTE_DOUBLE_QUOTE)
    val () = put_r(json, g, gn, p, e)
    val () = put_s(json, "\":{\"members\":\"")
    val () = put_a(json, ma, mn)
    val () = put_s(json, "\",\"bats\":")
    val () = put_bool(json, k > 0)
    val () = put_c(json, 125)
    val () = put_line_if(nonempty, k > 0, g, gn, p, e)
    val () = put_s(report, "static ")
    val () = put_r(report, g, gn, p, e)
    val () = put_s(report, ": ")
    val () = put_report_count(report, k, total, true)
    val () = put_report_members(report, k, ma, mn)
    val () = put_c(report, BYTE_NL)
    val () = $A.free<byte>(ma)
    val ok2 = ok && k >= 0
  in
    if e >= gn then ok2
    else static_plan_loop(json, nonempty, report, g, gn, e + 1, r, rn, all, s, sn, mutation_on, base, bn, false, ok2)
  end

(* json.dumps(sorted(lines), separators=(',', ':')): ["a","b"]; with first_only, only the smallest *)
fun put_compact_loop {l:agz}{m:pos}{n:nat | n <= m}{pf:nat}{pu:int | pf <= pu; pu <= n}{f:nat} .<f>.
  (out: !$B.builder_v >> $B.builder_v, s: !$A.arr(byte, l, m), n: int n, has_prev: bool, pf: int pf, pu: int pu,
   first: bool, first_only: bool, fuel: int f): void =
  if fuel <= 0 then ()
  else
    case+ min_above(s, n, 0, has_prev, pf, pu, span_none()) of
    | ~span_none() => ()
    | ~span_at(f, u) => let
        val () = put_comma(out, first)
        val () = put_c(out, BYTE_DOUBLE_QUOTE)
        val () = put_r(out, s, n, f, u)
        val () = put_c(out, BYTE_DOUBLE_QUOTE)
      in
        if first_only then () else put_compact_loop(out, s, n, true, f, u, false, first_only, fuel - 1)
      end

fn put_compact {l:agz}{m:pos}{n:nat | n <= m}
  (out: !$B.builder_v >> $B.builder_v, s: !$A.arr(byte, l, m), n: int n, first_only: bool): void = let
  val () = put_c(out, 91)
  val () = put_compact_loop(out, s, n, false, 0, 0, true, first_only, n + 1)
in put_c(out, 93) end

(* The jobs of one kind: on a pull request or the merge group the groups with something to run, or the
   first group when none has; on any other event every group *)
fn put_jobs {la:agz}{ma:pos}{na:nat | na <= ma}{lr:agz}{mr:pos}{nr:nat | nr <= mr}
  (out: !$B.builder_v >> $B.builder_v, pull: bool, groups: !$A.arr(byte, la, ma), gn: int na, ran: !$A.arr(byte, lr, mr), rn: int nr): void =
  if ~pull then put_compact(out, groups, gn, false)
  else if rn > 0 then put_compact(out, ran, rn, false)
  else put_compact(out, groups, gn, true)

(* The lines of a joined by ", ", or none *)
fun join_lines {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, m), n: int n, p: int p, first: bool): void =
  if p >= n then ()
  else let
    val e = line_end(a, n, p)
    val () = put_sep(out, first)
    val () = put_r(out, a, n, p, e)
  in
    if e >= n then () else join_lines(out, a, n, e + 1, false)
  end

fn put_ran {l:agz}{m:pos}{n:nat | n <= m} (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, m), n: int n): void =
  if n <= 0 then put_s(out, "none") else join_lines(out, a, n, 0, true)

fun put_why {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, m), n: int n, p: int p): void =
  if p >= n then ()
  else let
    val e = line_end(a, n, p)
    val () = put_s(out, "* ")
    val () = put_r(out, a, n, p, e)
    val () = put_c(out, BYTE_NL)
  in
    if e >= n then () else if e + 1 >= n then () else put_why(out, a, n, e + 1)
  end

(* What every group runs for the change since base (none: everything, and no mutation group);
   full runs every e2e and static group whole and no mutation group (keyword: merge-group mutation, quire#1274).
   False when git or mutation_check.py could not answer. *)
fn plan_core {lb:agz}{mb:pos}{nb:nat | nb <= mb}
  {l1:agz}{m1:pos}{n1:nat | n1 <= m1}{l2:agz}{m2:pos}{n2:nat | n2 <= m2}
  {l3:agz}{m3:pos}{n3:nat | n3 <= m3}{l4:agz}{m4:pos}{n4:nat | n4 <= m4}
  (why: !$B.builder_v >> $B.builder_v, ej: !$B.builder_v >> $B.builder_v, ran: !$B.builder_v >> $B.builder_v,
   sj: !$B.builder_v >> $B.builder_v, nonempty: !$B.builder_v >> $B.builder_v, srep: !$B.builder_v >> $B.builder_v,
   base: !$A.arr(byte, lb, mb), bn: int nb, full: bool,
   eg: !$A.arr(byte, l1, m1), egn: int n1, er: !$A.arr(byte, l2, m2), ern: int n2,
   sg: !$A.arr(byte, l3, m3), sgn: int n3, sr: !$A.arr(byte, l4, m4), srn: int n4): bool = let
  val use = (if full then false else ~txt_is(base, bn, "none")): bool
in
  case+ plan_selection(why, base, bn, use) of
  | ~planned_failed() => false
  | ~planned_ok(se, ss) => let
      val @(eall, ea, en) = sel_parts(se)
      val @(sall, sa, sn) = sel_parts(ss)
      val () = put_c(ej, 123)
      val () = e2e_plan_loop(ej, ran, eg, egn, 0, er, ern, eall, ea, en, true)
      val () = put_c(ej, 125)
      val () = put_c(sj, 123)
      val ok = static_plan_loop(sj, nonempty, srep, sg, sgn, 0, sr, srn, sall, sa, sn, use, base, bn, true, true)
      val () = put_c(sj, 125)
      val () = $A.free<byte>(ea)
      val () = $A.free<byte>(sa)
      val () = (if ok then () else (prerr! ("error: tests/static/mutation_check.py could not say what a mutation group runs"); prerr_newline()))
    in ok end
end

(* ============================================================
   The commands
   ============================================================ *)

(* ============================================================
   e2e <group> <timings-dir>: playwright's filters name exactly the group's specs (#1202), then gen-pwa test runs
   them (pwa#82, #499), each run's JSON report in the timings directory
   ============================================================ *)

fn put_spec_arg {l:agz}{m:pos}{n:nat | n <= m}{t:nat}{e:int | t <= e; e <= n}
  (out: !$B.builder_v >> $B.builder_v, keep: bool, a: !$A.arr(byte, l, m), n: int n, t: int t, e: int e): void =
  if keep then (if t < e then (put_s(out, "e2e/"); put_r(out, a, n, t + 1, e); put_c(out, 0)) else ()) else ()

fn put_plural (out: !$B.builder_v >> $B.builder_v, count: int): void = if count = 1 then () else put_c(out, 115)

(* The arguments e2e/<spec> of the group's records r[q, rn); how many *)
fun spec_args {l:agz}{m:pos}{n:nat | n <= m}{q:nat | q <= n}{lg:agz}{mg:pos}{ng:nat | ng <= mg}
  {gf:nat}{gu:int | gf <= gu; gu <= ng} .<n - q>.
  (out: !$B.builder_v >> $B.builder_v, r: !$A.arr(byte, l, m), n: int n, q: int q,
   g: !$A.arr(byte, lg, mg), ng: int ng, gf: int gf, gu: int gu, count: int): int =
  if q >= n then count
  else let
    val e = line_end(r, n, q)
    val t = tab_in(r, n, q, e)
    val mine = (if t >= e then false else cmp_loop(r, n, q, t, g, ng, gf, gu) = 0): bool
    val () = put_spec_arg(out, mine, r, n, t, e)
    val count2 = (if mine then count + 1 else count): int
  in
    if e >= n then count2 else spec_args(out, r, n, e + 1, g, ng, gf, gu, count2)
  end

fn is_line_break (c: int): bool = c = BYTE_NL || c = BYTE_RETURN

(* a[0, n) without its last line break (\r\n, \n or \r) *)
fn without_break {l:agz}{m:pos}{n:nat | n <= m} (a: !$A.arr(byte, l, m), n: int n): [u:nat | u <= n] int u =
  if n <= 0 then 0
  else if byte_in(a, n, n - 1) = BYTE_NL then
    (if n >= 2 then (if byte_in(a, n, n - 2) = BYTE_RETURN then n - 2 else n - 1) else n - 1)
  else if byte_in(a, n, n - 1) = BYTE_RETURN then n - 1
  else n

fun line_start {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p): [f:nat | f <= p] int f =
  if p <= 0 then 0
  else if is_line_break(byte_in(a, n, p - 1)) then p
  else line_start(a, n, p - 1)

(* The last line of a[0, n), as str.splitlines()[-1] gives it, or nothing *)
fn last_line {l:agz}{m:pos}{n:nat | n <= m} (a: !$A.arr(byte, l, m), n: int n): [f:nat][u:int | f <= u; u <= n] @(int f, int u) = let
  val u = without_break(a, n)
  val f = line_start(a, n, u)
in @(f, u) end

fn mkdir_at {l:agz}{m:pos | m <= 524288}{n:nat | n <= m}{k:pos | k <= n} (a: !$A.arr(byte, l, m), n: int n, k: int k): void = let
  val @(pa, pn) = txt_sub(a, n, 0, k)
in
  if pn <= 0 then $A.free<byte>(pa)
  else let
    val ca = exact_of(pa, pn)
    val () = $A.free<byte>(pa)
    val @(fz, bv) = $A.freeze<byte>(ca)
    val () = $R.discard<int><$F.io_error>($F.file_mkdir(bv, pn, 493))
    val () = $A.drop<byte>(fz, bv)
  in $A.free<byte>($A.thaw<byte>(fz)) end
end

(* os.makedirs(path, exist_ok=True) of a[0, n): each directory of the path made, a failure left to what follows *)
fun make_dirs_loop {l:agz}{m:pos | m <= 524288}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p): void =
  if p >= n then ()
  else let
    val e = find_byte(a, n, p, BYTE_SLASH)
    val () = (if e > 0 then mkdir_at(a, n, e) else ())
  in
    if e >= n then () else make_dirs_loop(a, n, e + 1)
  end

fn run_e2e {l:agz}{m:pos}{n:nat | n <= m}{lg:agz}{mg:pos}{ng:nat | ng <= mg}{gf:nat}{gu:int | gf <= gu; gu <= ng}
  {lt:agz}{mt:pos | mt <= 524288}{nt:nat | nt <= mt}
  (r: !$A.arr(byte, l, m), rn: int n, g: !$A.arr(byte, lg, mg), gn: int ng, gf: int gf, gu: int gu,
   timings: !$A.arr(byte, lt, mt), tn: int nt): int = let
  var specs : $B.builder_v = $B.create()
  val count = spec_args(specs, r, rn, 0, g, gn, gf, gu, 0)
  val @(sa, sn) = txt_of(specs)
  var c : $B.builder_v = $B.create()
  val () = arg_s(c, "npx")
  val () = arg_s(c, "playwright")
  val () = arg_s(c, "test")
  val () = arg_s(c, "--list")
  val () = put_a(c, sa, sn)
  val listed = out_of("npx", c)
  val matched = (case+ listed of
    | ~ran_not_started(_) => let
        val () = print_newline()
      in false end
    | ~ran_end(_, oa, on) => let
        val @(f, u) = last_line(oa, on)
        val () = print_span(oa, on, f, u)
        val () = print_newline()
        var want : $B.builder_v = $B.create()
        val () = put_s(want, " in ")
        val () = put_i(want, count)
        val () = put_s(want, " file")
        val () = put_plural(want, count)
        val @(wa, wn) = txt_of(want)
        val ok = (if u - f >= wn then cmp_loop(oa, on, u - wn, u, wa, wn, 0, wn) = 0 else false): bool
        val () = $A.free<byte>(wa)
        val () = $A.free<byte>(oa)
      in ok end): bool
in
  if ~matched then let
    val () = $A.free<byte>(sa)
    val () = print! ("::error::the group's filters do not name exactly its ", count, " specs")
    val () = print_newline()
  in 1 end
  else let
    val () = make_dirs_loop(timings, tn, 0)
    val () = (if tn > 0 then mkdir_at(timings, tn, tn) else ())
    var g2 : $B.builder_v = $B.create()
    val () = arg_s(g2, "dist/debug/gen-pwa")
    val () = arg_s(g2, "test")
    val () = arg_s(g2, "--timings")
    val () = arg_a(g2, timings, tn)
    val () = arg_s(g2, "--")
    val () = arg_s(g2, "--reporter=list,html,json,./e2e/evidence-reporter.js")
    val () = put_a(g2, sa, sn)
    val () = $A.free<byte>(sa)
    val @(ga, gk) = txt_of(g2)
    val status = run_inherit("dist/debug/gen-pwa", ga, gk)
    val () = $A.free<byte>(ga)
  in
    if status < 0 then let
      val () = prerr! ("error: dist/debug/gen-pwa could not be started")
      val () = prerr_newline()
    in 1 end
    else status
  end
end

(* The commands: 0 none (the usage), 1 matrix, 2 mutation-groups, 3 members e2e, 4 members static,
   5 base-event of a pull request or the merge group, 6 base-event of any other event, 7 plan, 8 plan full,
   9 plan-event of a pull request, 10 plan-event of the merge group, 11 plan-event of any other event, 12 affected *)
#define USAGE 0
#define MATRIX 1
#define MUTATION_GROUPS 2
#define MEMBERS_E2E 3
#define MEMBERS_STATIC 4
#define BASE_PULL 5
#define BASE_NONE 6
#define PLAN 7
#define PLAN_FULL 8
#define PLAN_PULL 9
#define PLAN_MERGE 10
#define PLAN_OTHER 11
#define AFFECTED 12
#define E2E 13

fn print_output (b: $B.builder_v): void = let
  val @(ba, bn) = txt_of(b)
  val () = append_output(ba, bn)
  val () = print_txt(ba, bn)
in $A.free<byte>(ba) end

datavtype parent =
  | {l:agz}{m:pos | m <= 524288}{n:nat | n <= m} parent_of of ($A.arr(byte, l, m), int n)
  | parent_failed of ()

(* git rev-parse HEAD^1, stripped *)
fn head_parent (): parent = let
  var c : $B.builder_v = $B.create()
  val () = arg_s(c, "git")
  val () = arg_s(c, "rev-parse")
  val () = arg_s(c, "HEAD^1")
in
  case+ out_of("git", c) of
  | ~ran_not_started(_) => let
      val () = prerr! ("error: git could not be started")
      val () = prerr_newline()
    in parent_failed() end
  | ~ran_end(status, oa, on) =>
    if status <> 0 then let
      val () = $A.free<byte>(oa)
      val () = prerr! ("error: git rev-parse HEAD^1 failed with status ", status)
      val () = prerr_newline()
    in parent_failed() end
    else let
      val s = skip_space(oa, on, 0)
      val t = trim_end(oa, on, on)
      var b : $B.builder_v = $B.create()
      val () = put_trim(b, oa, on, s, t)
      val () = $A.free<byte>(oa)
      val @(pa, pn) = txt_of(b)
    in parent_of(pa, pn) end
end

(* The base of an event: HEAD^1 for a pull request and the merge group, else none *)
fn base_event (pull: bool): bool =
  if ~pull then let
    var b : $B.builder_v = $B.create()
    val () = put_s(b, "base=none")
    val () = put_c(b, BYTE_NL)
    val () = print_output(b)
  in true end
  else
    case+ head_parent() of
    | ~parent_failed() => false
    | ~parent_of(pa, pn) => let
        var b : $B.builder_v = $B.create()
        val () = put_s(b, "base=")
        val () = put_a(b, pa, pn)
        val () = put_c(b, BYTE_NL)
        val () = $A.free<byte>(pa)
        val () = print_output(b)
      in true end

(* The plan command: its outputs to $GITHUB_OUTPUT, its report to $GITHUB_STEP_SUMMARY, both to standard output;
   pull says the event is a pull request or the merge group (the groups with nothing to run get no job, quire#1274) *)
fn write_plan {lb:agz}{mb:pos}{nb:nat | nb <= mb}
  {l1:agz}{m1:pos}{n1:nat | n1 <= m1}{l2:agz}{m2:pos}{n2:nat | n2 <= m2}
  {l3:agz}{m3:pos}{n3:nat | n3 <= m3}{l4:agz}{m4:pos}{n4:nat | n4 <= m4}
  (base: !$A.arr(byte, lb, mb), bn: int nb, full: bool, pull: bool,
   eg: !$A.arr(byte, l1, m1), egn: int n1, er: !$A.arr(byte, l2, m2), ern: int n2,
   sg: !$A.arr(byte, l3, m3), sgn: int n3, sr: !$A.arr(byte, l4, m4), srn: int n4): int = let
  var why : $B.builder_v = $B.create()
  var ej : $B.builder_v = $B.create()
  var ran : $B.builder_v = $B.create()
  var sj : $B.builder_v = $B.create()
  var nonempty : $B.builder_v = $B.create()
  var srep : $B.builder_v = $B.create()
  val ok = plan_core(why, ej, ran, sj, nonempty, srep, base, bn, full, eg, egn, er, ern, sg, sgn, sr, srn)
  val @(wa, wn) = txt_of(why)
  val @(eja, ejn) = txt_of(ej)
  val @(ra, rn) = txt_of(ran)
  val @(sja, sjn) = txt_of(sj)
  val @(na, nn) = txt_of(nonempty)
  val @(spa, spn) = txt_of(srep)
  var lines : $B.builder_v = $B.create()
  val () = put_s(lines, "e2e_run=")
  val () = put_a(lines, eja, ejn)
  val () = put_s(lines, "\nstatic_run=")
  val () = put_a(lines, sja, sjn)
  val () = put_s(lines, "\ne2e_jobs=")
  val () = put_jobs(lines, pull, eg, egn, ra, rn)
  val () = put_s(lines, "\nstatic_jobs=")
  val () = put_jobs(lines, pull, sg, sgn, na, nn)
  val () = put_c(lines, BYTE_NL)
  var rep : $B.builder_v = $B.create()
  val () = put_s(rep, "## What this run has to run (base: ")
  val () = put_a(rep, base, bn)
  val () = put_s(rep, ")\n\n")
  val () = put_why(rep, wa, wn, 0)
  val () = put_s(rep, "\ne2e groups run: ")
  val () = put_ran(rep, ra, rn)
  val () = put_c(rep, BYTE_NL)
  val () = put_a(rep, spa, spn)
  val @(la, ln) = txt_of(lines)
  val @(pa, pn) = txt_of(rep)
  val () = (if ok then (append_output(la, ln); append_env("GITHUB_STEP_SUMMARY", pa, pn); print_txt(la, ln); print_txt(pa, pn)) else ())
  val () = $A.free<byte>(wa)
  val () = $A.free<byte>(eja)
  val () = $A.free<byte>(ra)
  val () = $A.free<byte>(sja)
  val () = $A.free<byte>(na)
  val () = $A.free<byte>(spa)
  val () = $A.free<byte>(la)
  val () = $A.free<byte>(pa)
in
  if ok then 0 else 1
end

(* affected <group> <base>: yes when the group has something to run for the change, else no *)
fn group_affected {lb:agz}{mb:pos}{nb:nat | nb <= mb}{lx:agz}{mx:pos}{nx:nat | nx <= mx}{xf:nat}{xu:int | xf <= xu; xu <= nx}
  {l1:agz}{m1:pos}{n1:nat | n1 <= m1}{l2:agz}{m2:pos}{n2:nat | n2 <= m2}
  {l3:agz}{m3:pos}{n3:nat | n3 <= m3}{l4:agz}{m4:pos}{n4:nat | n4 <= m4}
  (base: !$A.arr(byte, lb, mb), bn: int nb, x: !$A.arr(byte, lx, mx), xn: int nx, xf: int xf, xu: int xu,
   eg: !$A.arr(byte, l1, m1), egn: int n1, er: !$A.arr(byte, l2, m2), ern: int n2,
   sg: !$A.arr(byte, l3, m3), sgn: int n3, sr: !$A.arr(byte, l4, m4), srn: int n4): int = let
  var why : $B.builder_v = $B.create()
  var ej : $B.builder_v = $B.create()
  var ran : $B.builder_v = $B.create()
  var sj : $B.builder_v = $B.create()
  var nonempty : $B.builder_v = $B.create()
  var srep : $B.builder_v = $B.create()
  val ok = plan_core(why, ej, ran, sj, nonempty, srep, base, bn, false, eg, egn, er, ern, sg, sgn, sr, srn)
  val @(wa, _) = txt_of(why)
  val @(eja, _) = txt_of(ej)
  val @(ra, rn) = txt_of(ran)
  val @(sja, _) = txt_of(sj)
  val @(na, nn) = txt_of(nonempty)
  val @(spa, _) = txt_of(srep)
  val yes = (if lines_has(eg, egn, 0, x, xn, xf, xu) then lines_has(ra, rn, 0, x, xn, xf, xu)
             else lines_has(na, nn, 0, x, xn, xf, xu)): bool
  val () = (if ~ok then () else if yes then print_string("yes\n") else print_string("no\n"))
  val () = $A.free<byte>(wa)
  val () = $A.free<byte>(eja)
  val () = $A.free<byte>(ra)
  val () = $A.free<byte>(sja)
  val () = $A.free<byte>(na)
  val () = $A.free<byte>(spa)
in
  if ok then 0 else 1
end

(* The members of the group g[gf, gu) of the records, in order, with the lead *)
fun print_members {l:agz}{m:pos}{n:nat | n <= m}{lg:agz}{mg:pos}{ng:nat | ng <= mg}
  {gf:nat}{gu:int | gf <= gu; gu <= ng}{p:nat | p <= n}{sn:nat} .<n - p>.
  (r: !$A.arr(byte, l, m), n: int n, p: int p, g: !$A.arr(byte, lg, mg), ng: int ng, gf: int gf, gu: int gu,
   lead: string sn): void =
  if p >= n then ()
  else let
    val e = line_end(r, n, p)
    val t = tab_in(r, n, p, e)
    val () = (if t >= e then ()
      else if cmp_loop(r, n, p, t, g, ng, gf, gu) <> 0 then ()
      else (print_string(lead); print_span(r, n, t + 1, e); print_newline()))
  in
    if e >= n then () else print_members(r, n, e + 1, g, ng, gf, gu, lead)
  end

fn add_listing {ln:nat} (out: !$B.builder_v >> $B.builder_v, listing: listing, lead: string ln): void =
  case+ listing of
  | ~not_listed() => ()
  | ~listed(da, dn) => let
      val () = put_sorted(out, da, dn, false, 0, 0, lead, dn + 1)
    in $A.free<byte>(da) end

(* ============================================================
   The local run (quire#957, #1006; keywords: affected, list-affected)
   ============================================================ *)

#define LOCAL 14
#define SELECT 15
#define E2E_CAP 12

(* --seed: a seed given, or none (one is drawn when a draw needs it) *)
datavtype seed_given =
  | seed_is of (int)
  | seed_none of ()

fn seed_free (s: seed_given): void =
  case+ s of
  | ~seed_is(_) => ()
  | ~seed_none() => ()

(* --run: the package repository given, or none (the members are listed, not run) *)
datavtype run_given =
  | {l:agz}{m:pos | m <= 524288}{n:nat | n <= m} run_is of ($A.arr(byte, l, m), int n)
  | run_none of ()

fn run_given_free (r: run_given): void =
  case+ r of
  | ~run_is(a, _) => $A.free<byte>(a)
  | ~run_none() => ()

(* The options after the base: --sample N, --seed S, --specs N, --run <repository>, each as often as given (the last
   wins), or a word that is none of them *)
datavtype opts =
  | {s,c:nat} opts_of of (int s, seed_given, int c, run_given)
  | opts_bad of ()

(* A number of 1 to 9 digits (str.isdigit's ASCII form; a number of 10 or more digits is past what the int holds and
   is refused, as random.SystemRandom's seeds, below 10 ** 9, are not) *)
datavtype number =
  | {v:nat} number_is of (int v)
  | number_not of ()

(* A byte as its digit, or none *)
datavtype digit =
  | {d:nat | d < 10} digit_is of (int d)
  | digit_not of ()

fn digit_of (c: int): digit =
  if c = 48 then digit_is(0) else if c = 49 then digit_is(1) else if c = 50 then digit_is(2)
  else if c = 51 then digit_is(3) else if c = 52 then digit_is(4) else if c = 53 then digit_is(5)
  else if c = 54 then digit_is(6) else if c = 55 then digit_is(7) else if c = 56 then digit_is(8)
  else if c = 57 then digit_is(9) else digit_not()

fun number_loop {l:agz}{m:pos}{n:nat | n <= m}{u:nat | u <= n}{p:nat | p <= u}{v:nat} .<u - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p, u: int u, v: int v): number =
  if p >= u then number_is(v)
  else let
    val c = byte_in(a, n, p)
  in
    case+ digit_of(c) of
    | ~digit_is(d) => number_loop(a, n, p + 1, u, v * 10 + d)
    | ~digit_not() => number_not()
  end

fn number_of {l:agz}{m:pos}{n:nat | n <= m}{f:nat}{u:int | f <= u; u <= n}
  (a: !$A.arr(byte, l, m), n: int n, f: int f, u: int u): number =
  if u <= f then number_not() else if u - f > 9 then number_not() else number_loop(a, n, f, u, 0)

fun parse_opts {la:agz}{an:nat | an <= ARGS_ARRAY}{p:nat | p <= an}{s,c:nat} .<an - p>.
  (args: !$A.arr(byte, la, ARGS_ARRAY), an: int an, p: int p, sample: int s, seed: seed_given, specs: int c,
   run: run_given): opts =
  if p >= an then opts_of(sample, seed, specs, run)
  else let
    val e = arg_end(args, an, p)
  in
    if e + 1 >= an then let val () = run_given_free(run) val () = seed_free(seed) in opts_bad() end
    else let
      val q = e + 1
      val qe = arg_end(args, an, q)
      val r = (if qe >= an then an else qe + 1): [r:int | p < r; r <= an] int r
    in
      if span_is(args, an, p, e, "--run") then let
          val () = run_given_free(run)
          val @(ra, rn) = txt_sub(args, an, q, qe)
        in parse_opts(args, an, r, sample, seed, specs, run_is(ra, rn)) end
      else if span_is(args, an, p, e, "--sample") then
        (case+ number_of(args, an, q, qe) of
         | ~number_is(v) => parse_opts(args, an, r, v, seed, specs, run)
         | ~number_not() => let val () = run_given_free(run) val () = seed_free(seed) in opts_bad() end)
      else if span_is(args, an, p, e, "--seed") then
        (case+ number_of(args, an, q, qe) of
         | ~number_is(v) => let val () = seed_free(seed) in parse_opts(args, an, r, sample, seed_is(v), specs, run) end
         | ~number_not() => let val () = run_given_free(run) val () = seed_free(seed) in opts_bad() end)
      else if span_is(args, an, p, e, "--specs") then
        (case+ number_of(args, an, q, qe) of
         | ~number_is(v) => parse_opts(args, an, r, sample, seed, v, run)
         | ~number_not() => let val () = run_given_free(run) val () = seed_free(seed) in opts_bad() end)
      else let val () = run_given_free(run) val () = seed_free(seed) in opts_bad() end
    end
  end

(* Whether a change line before p (c[0, p)) has the path c[ps, pe) *)
fun path_before {l:agz}{m:pos}{n:nat | n <= m}{q:nat | q <= n}{p:nat | p <= n}{ps:nat}{pe:int | ps <= pe; pe <= n} .<n - q>.
  (c: !$A.arr(byte, l, m), n: int n, q: int q, p: int p, ps: int ps, pe: int pe): bool =
  if q >= p then false
  else let
    val e = line_end(c, n, q)
  in
    if q + 2 <= e then (if cmp_self(c, n, q + 2, e, ps, pe) = 0 then true
                        else if e >= n then false else path_before(c, n, e + 1, p, ps, pe))
    else if e >= n then false else path_before(c, n, e + 1, p, ps, pe)
  end

fn put_if_set (out: !$B.builder_v >> $B.builder_v, s: sel): bool =
  case+ s of
  | ~sel_all() => false
  | ~sel_set(a, n) => let
      val () = put_a(out, a, n)
      val () = $A.free<byte>(a)
    in true end

fn put_source (out: !$B.builder_v >> $B.builder_v, source: bool): void =
  if source then put_s(out, "check\ncheckers\n") else ()

fn put_semi (out: !$B.builder_v >> $B.builder_v, first: bool): void =
  if first then () else put_s(out, "; ")

fn put_whole {l:agz}{m:pos}{n:nat | n <= m}
  (out: !$B.builder_v >> $B.builder_v, add: bool, first: bool, a: !$A.arr(byte, l, m), n: int n, rule: int): void =
  if add then let
    val () = put_semi(out, first)
    val () = put_a(out, a, n)
    val () = put_s(out, ": ")
  in put_rule_name(out, rule) end
  else ()

fn arg_if_new {l:agz}{m:pos}{n:nat | n <= m}
  (out: !$B.builder_v >> $B.builder_v, before: bool, a: !$A.arr(byte, l, m), n: int n): void =
  if before then () else arg_a(out, a, n)

(* local_plan's static part over the changes c[p, cn): the members static_sel picks, check and checkers for a source
   module of the app, and each other path for which CI runs the whole static population (`<path>: <rule>`, joined by
   "; "); the paths, each once, as arguments; how many paths *)
fun local_loop {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (members: !$B.builder_v >> $B.builder_v, whole: !$B.builder_v >> $B.builder_v, paths: !$B.builder_v >> $B.builder_v,
   c: !$A.arr(byte, l, m), n: int n, p: int p, first: bool, count: int): int =
  if p >= n then count
  else let
    val e = line_end(c, n, p)
  in
    if p + 2 > e then (if e >= n then count else local_loop(members, whole, paths, c, n, e + 1, first, count))
    else let
      val @(pa, pn) = txt_sub(c, n, p + 2, e)
      val rule = rule_of(pa, pn)
      val picked = put_if_set(members, static_sel(rule, pa, pn))
      val source = (if picked then false else if rule = 1 then text_is_here(has_text_at(pa, pn, 0, "src/")) else false): bool
      val () = put_source(members, source)
      val add_whole = (if picked then false else ~source): bool
      val () = put_whole(whole, add_whole, first, pa, pn, rule)
      val before = path_before(c, n, 0, p, p + 2, e)
      val () = arg_if_new(paths, before, pa, pn)
      val () = $A.free<byte>(pa)
      val first2 = (if add_whole then false else first): bool
      val count2 = (if before then count else count + 1): int
    in
      if e >= n then count2 else local_loop(members, whole, paths, c, n, e + 1, first2, count2)
    end
  end

(* How many lines s[0, n) has, as an index no larger than n *)
fun lines_count {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}{k:nat | k <= p} .<n - p>.
  (s: !$A.arr(byte, l, m), n: int n, p: int p, k: int k): [r:nat | r <= n] int r =
  if p >= n then k
  else let
    val e = line_end(s, n, p)
  in
    if e >= n then k + 1 else lines_count(s, n, e + 1, k + 1)
  end

(* The lines of s[p, n) whose index (from i) the marks hold, in order, with a lead; the walk ends with the text or the marks *)
fn put_marked_line {l:agz}{m:pos}{n:nat | n <= m}{f:nat}{u:int | f <= u; u <= n}{ln:nat}
  (out: !$B.builder_v >> $B.builder_v, keep: bool, s: !$A.arr(byte, l, m), n: int n, f: int f, u: int u, lead: string ln): void =
  if keep then let
    val () = put_s(out, lead)
  in put_line_if(out, true, s, n, f, u) end
  else ()

fun put_marked {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}{lk:agz}{k:pos}{i:nat | i <= k}{ln:nat} .<k - i>.
  (out: !$B.builder_v >> $B.builder_v, s: !$A.arr(byte, l, m), n: int n, p: int p,
   marks: !$A.arr(bool, lk, k), k: int k, i: int i, lead: string ln): void =
  if i >= k then ()
  else if p >= n then ()
  else let
    val e = line_end(s, n, p)
    val () = put_marked_line(out, $A.get<bool>(marks, i), s, n, p, e, lead)
  in
    if e >= n then () else put_marked(out, s, n, e + 1, marks, k, i + 1, lead)
  end

(* The lines of s[p, n) that are no line of x *)
fun lines_not_in {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n}{lx:agz}{mx:pos}{nx:nat | nx <= mx} .<n - p>.
  (out: !$B.builder_v >> $B.builder_v, s: !$A.arr(byte, l, m), n: int n, p: int p, x: !$A.arr(byte, lx, mx), nx: int nx): void =
  if p >= n then ()
  else let
    val e = line_end(s, n, p)
    val () = put_line_if(out, ~lines_has(x, nx, 0, s, n, p, e), s, n, p, e)
  in
    if e >= n then () else lines_not_in(out, s, n, e + 1, x, nx)
  end

fn min_nat {a,b:nat} (a: int a, b: int b): [t:nat | t <= a; t <= b] int t = if a < b then a else b

(* sample(population, k) of the lines of s[0, n), the drawn lines in the text's own order, with a lead; false when the
   draws were spent *)
fn put_sample {l:agz}{m:pos | m <= 524288}{n:nat | n <= m}{ln:nat}{k:nat}
  (out: !$B.builder_v >> $B.builder_v, s: !$A.arr(byte, l, m), n: int n, seed: int, k: int k, lead: string ln): bool = let
  val total = lines_count(s, n, 0, 0)
in
  if total <= 0 then true
  else if k <= 0 then true
  else let
    val take = min_nat(k, total)
  in
    case+ sample_marks(seed, total, take) of
    | ~marks_spent() => false
    | ~marks_drawn(marks) => let
        val () = put_marked(out, s, n, 0, marks, total, 0, lead)
        val () = $A.free<bool>(marks)
      in true end
  end
end

(* A line `accept/<name>` or `reject/<name>`, the name of no slash or space (the Python's (accept|reject)/[^/\s]+) *)
fun name_bytes {l:agz}{m:pos}{n:nat | n <= m}{u:nat | u <= n}{p:nat | p <= u} .<u - p>.
  (a: !$A.arr(byte, l, m), n: int n, p: int p, u: int u): bool =
  if p >= u then true
  else let
    val c = byte_in(a, n, p)
  in
    if c = BYTE_SLASH then false else if is_space(c) then false else name_bytes(a, n, p + 1, u)
  end

fn is_fixture_line {l:agz}{m:pos}{n:nat | n <= m}{f:nat}{u:int | f <= u; u <= n}
  (a: !$A.arr(byte, l, m), n: int n, f: int f, u: int u): bool =
  if u - f < 8 then false
  else if text_is_here(has_text_at(a, n, f, "accept/")) || text_is_here(has_text_at(a, n, f, "reject/"))
  then name_bytes(a, n, f + 7, u)
  else false

(* The non-empty lines of bats's list, put in out, and how many; or the first line that is no fixture *)
datavtype fixture_list =
  | fixtures_counted of (int)
  | {l:agz}{m:pos | m <= 524288}{n:nat | n <= m} fixtures_refused of ($A.arr(byte, l, m), int n)

fun fixture_lines {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, m), n: int n, p: int p, count: int): fixture_list =
  if p >= n then fixtures_counted(count)
  else let
    val e = line_end(a, n, p)
  in
    if p >= e then (if e >= n then fixtures_counted(count) else fixture_lines(out, a, n, e + 1, count))
    else if ~is_fixture_line(a, n, p, e) then let
      val @(ba, bn) = txt_sub(a, n, p, e)
    in fixtures_refused(ba, bn) end
    else let
      val () = put_line_if(out, true, a, n, p, e)
    in
      if e >= n then fixtures_counted(count + 1) else fixture_lines(out, a, n, e + 1, count + 1)
    end
  end

(* A directory and a name joined as os.path.join joins them (no second slash after one that ends it) *)
fn put_slash_after {l:agz}{m:pos}{n:nat | n <= m} (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, m), n: int n): void =
  if n <= 0 then () else if byte_in(a, n, n - 1) = BYTE_SLASH then () else put_c(out, BYTE_SLASH)

fn put_joined {l:agz}{m:pos}{n:nat | n <= m}{sn:nat}
  (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, m), n: int n, name: string sn): void = let
  val () = put_a(out, a, n)
  val () = put_slash_after(out, a, n)
in put_s(out, name) end

fn put_space_unless (out: !$B.builder_v >> $B.builder_v, first: bool): void =
  if first then () else put_c(out, BYTE_SPACE)

fun join_spaced {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, m), n: int n, p: int p, first: bool): void =
  if p >= n then ()
  else let
    val e = line_end(a, n, p)
    val () = put_space_unless(out, first)
    val () = put_r(out, a, n, p, e)
  in
    if e >= n then () else join_spaced(out, a, n, e + 1, false)
  end

(* Each line of a[p, n) as an argument *)
fun arg_lines {l:agz}{m:pos}{n:nat | n <= m}{p:nat | p <= n} .<n - p>.
  (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, m), n: int n, p: int p): void =
  if p >= n then ()
  else let
    val e = line_end(a, n, p)
    val () = put_r(out, a, n, p, e)
    val () = put_c(out, 0)
  in
    if e >= n then () else arg_lines(out, a, n, e + 1)
  end

fn put_no_change (out: !$B.builder_v >> $B.builder_v, none: bool): void =
  if none then put_s(out, "no change to go by: everything") else ()

(* A variable's value when it is set and not empty, else unset (os.environ.get(...) or ...) *)
fn env_nonempty (v: env_value): env_value =
  case+ v of
  | ~env_unset() => env_unset()
  | ~env_set(a, n) => if n > 0 then env_set(a, n) else let val () = $A.free<byte>(a) in env_unset() end

(* The run's --run value with the package repository: the value when it is not empty, else BATS_REPOSITORY *)
fn repository_of (run: run_given): @(run_given, env_value) =
  case+ run of
  | ~run_none() => @(run_none(), env_nonempty(env_of("BATS_REPOSITORY")))
  | ~run_is(a, n) =>
    if n > 0 then let
      val @(c, cn) = txt_sub(a, n, 0, n)
    in @(run_is(a, n), env_set(c, cn)) end
    else @(run_is(a, n), env_nonempty(env_of("BATS_REPOSITORY")))

fn put_home (out: !$B.builder_v >> $B.builder_v): void =
  case+ env_of("HOME") of
  | ~env_set(a, n) => let
      val () = put_a(out, a, n)
    in $A.free<byte>(a) end
  | ~env_unset() => put_s(out, "~")

fn put_cache_work (out: !$B.builder_v >> $B.builder_v): void =
  case+ env_nonempty(env_of("XDG_CACHE_HOME")) of
  | ~env_set(a, n) => let
      val () = put_joined(out, a, n, "quire-static")
    in $A.free<byte>(a) end
  | ~env_unset() => let
      var h : $B.builder_v = $B.create()
      val () = put_home(h)
      val @(ha, hn) = txt_of(h)
      var d : $B.builder_v = $B.create()
      val () = put_joined(d, ha, hn, ".cache")
      val () = $A.free<byte>(ha)
      val @(da, dn) = txt_of(d)
      val () = put_joined(out, da, dn, "quire-static")
    in $A.free<byte>(da) end

(* The work directory run.sh keeps: QUIRE_STATIC_WORK, else quire-static under XDG_CACHE_HOME or ~/.cache *)
fn put_work (out: !$B.builder_v >> $B.builder_v): void =
  case+ env_nonempty(env_of("QUIRE_STATIC_WORK")) of
  | ~env_set(a, n) => let
      val () = put_a(out, a, n)
    in $A.free<byte>(a) end
  | ~env_unset() => put_cache_work(out)

(* listed_fixtures: bats fixtures tests/static --list-affected over the paths (arguments, count of them), its fixtures
   put in out; false (said) when there is no repository, bats is not there, fails, or prints a line that is no fixture *)
fn list_affected {lp:agz}{mp:pos}{np:nat | np <= mp}
  (out: !$B.builder_v >> $B.builder_v, paths: !$A.arr(byte, lp, mp), pn: int np, count: int, run: run_given): @(run_given, bool) = let
  val @(run, repo) = repository_of(run)
in
  case+ repo of
  | ~env_unset() => let
      val () = prerr_string("error: --run <repository> or BATS_REPOSITORY (the package repository) is needed for bats fixtures --list-affected\n")
    in @(run, false) end
  | ~env_set(ra, rn) =>
    if rn <= 0 then let
      val () = $A.free<byte>(ra)
      val () = prerr_string("error: --run <repository> or BATS_REPOSITORY (the package repository) is needed for bats fixtures --list-affected\n")
    in @(run, false) end
    else let
      var w : $B.builder_v = $B.create()
      val () = put_work(w)
      val @(wa, wn) = txt_of(w)
      var c : $B.builder_v = $B.create()
      val () = arg_s(c, "bats")
      val () = arg_s(c, "fixtures")
      val () = arg_s(c, "tests/static")
      val () = arg_s(c, "--work")
      val () = arg_a(c, wa, wn)
      val () = arg_s(c, "--memo")
      var memo : $B.builder_v = $B.create()
      val () = put_joined(memo, wa, wn, "memo")
      val @(mma, mmn) = txt_of(memo)
      val () = arg_a(c, mma, mmn)
      val () = $A.free<byte>(mma)
      val () = $A.free<byte>(wa)
      val () = arg_s(c, "--repository")
      val () = arg_a(c, ra, rn)
      val () = $A.free<byte>(ra)
      val () = arg_s(c, "--list-affected")
      val () = put_a(c, paths, pn)
      val @(ca, cn) = txt_of(c)
      val r = run_both("bats", ca, cn)
      val () = $A.free<byte>(ca)
    in
      case+ r of
      | ~ran_both_not_started(_) => let
          val () = prerr_string("error: bats is not on PATH (bats fixtures --list-affected lists the fixtures)\n")
        in @(run, false) end
      | ~ran_both_end(status, oa, on, ea, en) =>
        if status <> 0 then let
          val () = $A.free<byte>(oa)
          val @(sa, sn) = txt_strip(ea, en)
          val () = $A.free<byte>(ea)
          val () = prerr! ("error: bats fixtures --list-affected failed (status ", status, "): ")
          val () = prerr_txt(sa, sn)
          val () = prerr_newline()
          val () = $A.free<byte>(sa)
        in @(run, false) end
        else let
          val () = $A.free<byte>(ea)
          val listed = fixture_lines(out, oa, on, 0, 0)
          val () = $A.free<byte>(oa)
        in
          case+ listed of
          | ~fixtures_refused(ba, bn) => let
              val () = prerr_string("error: bats fixtures --list-affected printed a line that is no fixture: ")
              val () = prerr_txt(ba, bn)
              val () = prerr_newline()
              val () = $A.free<byte>(ba)
            in @(run, false) end
          | ~fixtures_counted(k) => let
              val () = prerr! (k, " fixtures from `bats fixtures tests/static --list-affected` over ", count, " changed paths")
              val () = prerr_newline()
            in @(run, true) end
        end
    end
end

fn put_drawn_seed (seed: seed_given, need: bool): drawn_seed =
  case+ seed of
  | ~seed_is(v) => seed_drawn(v)
  | ~seed_none() => if need then draw_seed() else seed_drawn(0)

fn is_run (run: !run_given): bool =
  case+ run of
  | run_is(_, _) => true
  | run_none() => false

fn print_whole {l:agz}{m:pos}{n:nat | n <= m} (a: !$A.arr(byte, l, m), n: int n): void =
  if n <= 0 then ()
  else let
    val () = prerr_string("CI runs the whole static population for: ")
    val () = prerr_txt(a, n)
  in prerr_newline() end

(* The specs the run selects: every spec (said) or the selection's, sorted, each once *)
fn put_specs (out: !$B.builder_v >> $B.builder_v, te: sel): void =
  case+ te of
  | ~sel_all() => let
      val () = prerr_string("e2e: every spec (the app or a shared module changed; a spec reads the built app)\n")
    in add_listing(out, list_directory("e2e", true), "e2e/") end
  | ~sel_set(a, n) => let
      val () = put_sorted(out, a, n, false, 0, 0, "", n + 1)
    in $A.free<byte>(a) end

(* The seeded sample of the fixtures that are not members, appended to the members' text; false when the draws were spent *)
fn add_sample {lm:agz}{mm:pos}{nm:nat | nm <= mm}{s:nat}
  (out: !$B.builder_v >> $B.builder_v, ma: !$A.arr(byte, lm, mm), mn: int nm, sample: int s, seed: int): bool = let
  var fx : $B.builder_v = $B.create()
  val () = add_listing(fx, list_directory("tests/static/accept", false), "accept/")
  val () = add_listing(fx, list_directory("tests/static/reject", false), "reject/")
  val @(fa, fn0) = txt_of(fx)
  var pool : $B.builder_v = $B.create()
  val () = lines_not_in(pool, fa, fn0, 0, ma, mn)
  val () = $A.free<byte>(fa)
  val @(pa, pn) = txt_of(pool)
  val total = lines_count(pa, pn, 0, 0)
  val take = (if sample < total then sample else total): int
  val ok = put_sample(out, pa, pn, seed, sample, "")
  val () = $A.free<byte>(pa)
  val () = (if ok then (prerr! ("seeded sample: ", take, " of ", total, " other fixtures, seed ", seed); prerr_newline())
            else prerr_string("error: the seeded draws were spent (each a chance under 2 ** -1000)\n"))
in ok end

fn specs_to_run {l:agz}{m:pos | m <= 524288}{n:nat | n <= m}{c:nat}
  (out: !$B.builder_v >> $B.builder_v, a: !$A.arr(byte, l, m), n: int n, total: int, seed: int, cap: int c): bool =
  if total > cap then put_sample(out, a, n, seed, cap, "")
  else let
    val () = put_a(out, a, n)
  in true end

fn sample_if {lm:agz}{mm:pos}{nm:nat | nm <= mm}{s:nat}
  (out: !$B.builder_v >> $B.builder_v, ma: !$A.arr(byte, lm, mm), mn: int nm, sample: int s, seed: int): bool =
  if sample > 0 then add_sample(out, ma, mn, sample, seed) else true

(* --run: the static members with tests/static/run.sh, then the specs (at most cap of them, drawn with the seed) with
   gen-pwa test *)
fn run_selected {lm:agz}{mm:pos}{nm:nat | nm <= mm}{ls:agz}{ms:pos | ms <= 524288}{ns:nat | ns <= ms}{lr:agz}{mr:pos}{nr:nat | nr <= mr}{c:nat}
  (ma: !$A.arr(byte, lm, mm), mn: int nm, sa: !$A.arr(byte, ls, ms), sn: int ns, ra: !$A.arr(byte, lr, mr), rn: int nr,
   seed: int, cap: int c): int = let
  val () = fileref_flush(stdout_ref)
  val status = (if mn <= 0 then 0
    else let
      var c : $B.builder_v = $B.create()
      val () = arg_s(c, "tests/static/run.sh")
      val () = arg_a(c, ra, rn)
      val () = arg_lines(c, ma, mn, 0)
      val @(ca, cn) = txt_of(c)
      val st = run_inherit("tests/static/run.sh", ca, cn)
      val () = $A.free<byte>(ca)
    in st end): int
  val total = lines_count(sa, sn, 0, 0)
  var run : $B.builder_v = $B.create()
  val ok = specs_to_run(run, sa, sn, total, seed, cap)
  val @(ta, tn) = txt_of(run)
  val () = (if ~ok then prerr_string("error: the seeded draws were spent (each a chance under 2 ** -1000)\n")
    else if total > cap then let
      var j : $B.builder_v = $B.create()
      val () = join_spaced(j, ta, tn, 0, true)
      val @(ja, jn) = txt_of(j)
      val () = prerr! ("e2e: ", lines_count(ta, tn, 0, 0), " of the ", total, " selected specs run (seed ", seed, ", --specs ", cap, "); CI runs the rest: ")
      val () = prerr_txt(ja, jn)
      val () = prerr_newline()
    in $A.free<byte>(ja) end
    else if total > 0 then let
      val () = prerr! ("e2e: the ", total, " selected specs fit the cap of ", cap, " and run whole")
    in prerr_newline() end
    else ())
in
  if ~ok then let val () = $A.free<byte>(ta) in 1 end
  else if tn <= 0 then let val () = $A.free<byte>(ta) in status end
  else let
    var g : $B.builder_v = $B.create()
    val () = arg_s(g, "dist/debug/gen-pwa")
    val () = arg_s(g, "test")
    val () = arg_s(g, "--")
    val () = arg_lines(g, ta, tn, 0)
    val () = $A.free<byte>(ta)
    val @(ga, gn) = txt_of(g)
    val rc = run_inherit("dist/debug/gen-pwa", ga, gn)
    val () = $A.free<byte>(ga)
  in
    if rc < 0 then let
      val () = prerr_string("dist/debug/gen-pwa is not built: the e2e steps of .claude/rules/ci.md, \"Checking locally\", come first\n")
    in 2 end
    else if rc <> 0 then rc else status
  end
end

fn print_list {la:agz}{ma:pos}{na:nat | na <= ma}{lb:agz}{mb:pos}{nb:nat | nb <= mb}
  (ok: bool, a: !$A.arr(byte, la, ma), an: int na, b: !$A.arr(byte, lb, mb), bn: int nb): void =
  if ~ok then () else if an + bn <= 0 then print_newline() else let
    val () = print_txt(a, an)
  in print_txt(b, bn) end

(* After the fixtures are listed: the members sorted, the sample, the specs, printed; then, with --run, run *)
fn local_after {lm:agz}{mm:pos}{nm:nat | nm <= mm}{lw:agz}{mw:pos}{nw:nat | nw <= mw}{s,c:nat}
  (te: sel, ma: !$A.arr(byte, lm, mm), mn: int nm, wa: !$A.arr(byte, lw, mw), wn: int nw,
   sample: int s, seed: seed_given, cap: int c, run: run_given): int = let
  var sorted : $B.builder_v = $B.create()
  val () = put_sorted(sorted, ma, mn, false, 0, 0, "", mn + 1)
  val @(sa0, sn0) = txt_of(sorted)
  val () = print_whole(wa, wn)
  val need = (if sample > 0 then true else is_run(run)): bool
in
  case+ put_drawn_seed(seed, need) of
  | ~seed_unavailable() => let
      val () = prerr_string("error: no seed could be drawn from /dev/urandom\n")
      val () = sel_free(te)
      val () = run_given_free(run)
      val () = $A.free<byte>(sa0)
    in 1 end
  | ~seed_drawn(sd) => let
      var members : $B.builder_v = $B.create()
      val () = put_a(members, sa0, sn0)
      val ok = sample_if(members, sa0, sn0, sample, sd)
      val () = $A.free<byte>(sa0)
      val @(xa, xn) = txt_of(members)
      var specs : $B.builder_v = $B.create()
      val () = put_specs(specs, te)
      val @(sa, sn) = txt_of(specs)
      val () = print_list(ok, xa, xn, sa, sn)
      val status = (if ~ok then let val () = run_given_free(run) in 1 end else
        case+ run of
        | ~run_none() => 0
        | ~run_is(ra, rn) => let
            val st = run_selected(xa, xn, sa, sn, ra, rn, sd, cap)
            val () = $A.free<byte>(ra)
          in st end): int
      val () = $A.free<byte>(xa)
      val () = $A.free<byte>(sa)
    in status end
end

fn listed_if {lp:agz}{mp:pos}{np:nat | np <= mp}
  (out: !$B.builder_v >> $B.builder_v, paths: !$A.arr(byte, lp, mp), pn: int np, count: int, run: run_given): @(run_given, bool) =
  if count > 0 then list_affected(out, paths, pn, count, run) else @(run, true)

(* local <base> [options]: the change since base in the working tree's tracked files *)
fn local_run {lb:agz}{mb:pos}{nb:nat | nb <= mb}{s,c:nat}
  (base: !$A.arr(byte, lb, mb), bn: int nb, sample: int s, seed: seed_given, cap: int c, run: run_given): int =
  case+ git_changes(base, bn, false) of
  | ~changes_failed() => let val () = run_given_free(run) val () = seed_free(seed) in 1 end
  | ~changes_of(ca, cn) => let
      var why : $B.builder_v = $B.create()
      val @(te, ts) = select_changes(why, ca, cn)
      val () = sel_free(ts)
      val @(ya, yn) = txt_of(why)
      val () = prerr_txt(ya, yn)
      val () = $A.free<byte>(ya)
      var members : $B.builder_v = $B.create()
      var whole : $B.builder_v = $B.create()
      var paths : $B.builder_v = $B.create()
      val count = local_loop(members, whole, paths, ca, cn, 0, true, 0)
      val () = put_no_change(whole, cn <= 0)
      val () = $A.free<byte>(ca)
      val @(pa, pn) = txt_of(paths)
      val @(wa, wn) = txt_of(whole)
      val @(run, ok) = listed_if(members, pa, pn, count, run)
      val () = $A.free<byte>(pa)
      val @(ma, mn) = txt_of(members)
    in
      if ~ok then let
        val () = sel_free(te)
        val () = run_given_free(run)
        val () = seed_free(seed)
        val () = $A.free<byte>(wa)
        val () = $A.free<byte>(ma)
      in 1 end
      else let
        val status = local_after(te, ma, mn, wa, wn, sample, seed, cap, run)
        val () = $A.free<byte>(wa)
        val () = $A.free<byte>(ma)
      in status end
    end

(* Runs the command over the checked groups; the exit status *)
fn run_command {la:agz}{an:nat | an <= ARGS_ARRAY}{af:nat | af <= an}{au:int | af <= au; au <= an}
  {gs:nat | gs <= an}{ge:int | gs <= ge; ge <= an}
  {l1:agz}{m1:pos}{n1:nat | n1 <= m1}{l2:agz}{m2:pos}{n2:nat | n2 <= m2}
  {l3:agz}{m3:pos}{n3:nat | n3 <= m3}{l4:agz}{m4:pos}{n4:nat | n4 <= m4}
  (cmd: int, args: !$A.arr(byte, la, ARGS_ARRAY), an: int an, af: int af, au: int au, gs: int gs, ge: int ge,
   eg: !$A.arr(byte, l1, m1), egn: int n1, er: !$A.arr(byte, l2, m2), ern: int n2,
   sg: !$A.arr(byte, l3, m3), sgn: int n3, sr: !$A.arr(byte, l4, m4), srn: int n4,
   specs: int, statics: int): int =
  if cmd = MATRIX then let
      var b : $B.builder_v = $B.create()
      val () = put_s(b, "e2e=")
      val () = put_json(b, eg, egn, false)
      val () = put_c(b, BYTE_NL)
      val () = put_s(b, "static=")
      val () = put_json(b, sg, sgn, false)
      val () = put_c(b, BYTE_NL)
      val @(ba, bn) = txt_of(b)
      val () = append_output(ba, bn)
      val () = print_txt(ba, bn)
      val () = $A.free<byte>(ba)
      val () = prerr! (specs, " specs and ", statics, " static members, each in exactly one group")
      val () = prerr_newline()
    in 0 end
  else if cmd = MUTATION_GROUPS then let
      var b : $B.builder_v = $B.create()
      val () = put_s(b, "groups=")
      val () = put_json(b, sg, sgn, true)
      val () = put_c(b, BYTE_NL)
      val @(ba, bn) = txt_of(b)
      val () = append_output(ba, bn)
      val () = print_txt(ba, bn)
      val () = $A.free<byte>(ba)
    in 0 end
  else if cmd = MEMBERS_E2E then
      (if lines_has(eg, egn, 0, args, an, gs, ge) then let
         val () = print_members(er, ern, 0, args, an, gs, ge, "e2e/")
       in 0 end else ~1)
  else if cmd = MEMBERS_STATIC then
      (if lines_has(sg, sgn, 0, args, an, gs, ge) then let
         val () = print_members(sr, srn, 0, args, an, gs, ge, "")
       in 0 end else ~1)
  else if cmd = BASE_PULL || cmd = BASE_NONE then (if base_event(cmd = BASE_PULL) then 0 else 1)
  else if cmd = PLAN || cmd = PLAN_FULL then let
      val @(ba, bn) = txt_sub(args, an, af, au)
      val status = write_plan(ba, bn, cmd = PLAN_FULL, false, eg, egn, er, ern, sg, sgn, sr, srn)
      val () = $A.free<byte>(ba)
    in status end
  else if cmd = PLAN_OTHER then let
      val @(ba, bn) = txt_of_s("none")
      val status = write_plan(ba, bn, false, false, eg, egn, er, ern, sg, sgn, sr, srn)
      val () = $A.free<byte>(ba)
    in status end
  else if cmd = PLAN_PULL || cmd = PLAN_MERGE then
    (case+ head_parent() of
     | ~parent_failed() => 1
     | ~parent_of(ba, bn) => let
         val status = write_plan(ba, bn, cmd = PLAN_MERGE, true, eg, egn, er, ern, sg, sgn, sr, srn)
         val () = $A.free<byte>(ba)
       in status end)
  else if cmd = E2E then
    (if lines_has(eg, egn, 0, args, an, af, au) then let
       val @(ta, tn) = txt_sub(args, an, gs, ge)
       val status = run_e2e(er, ern, args, an, af, au, ta, tn)
       val () = $A.free<byte>(ta)
     in status end else ~1)
  else if cmd = AFFECTED then
    (if lines_has(eg, egn, 0, args, an, af, au) || lines_has(sg, sgn, 0, args, an, af, au) then let
       val @(ba, bn) = txt_sub(args, an, gs, ge)
       val status = group_affected(ba, bn, args, an, af, au, eg, egn, er, ern, sg, sgn, sr, srn)
       val () = $A.free<byte>(ba)
     in status end else ~1)
  else if cmd = LOCAL then
    (case+ parse_opts(args, an, gs, 0, seed_none(), E2E_CAP, run_none()) of
     | ~opts_bad() => ~1
     | ~opts_of(sample, seed, cap, run) => let
         val @(ba, bn) = txt_sub(args, an, af, au)
         val status = local_run(ba, bn, sample, seed, cap, run)
         val () = $A.free<byte>(ba)
       in status end)
  else ~1

fn add_mutation (out: !$B.builder_v >> $B.builder_v, text: read_text): void =
  case+ text of
  | ~read_failed() => ()
  | ~read_ok(ma, mn) => let
      val () = mutation_lines(out, ma, mn, 0)
    in $A.free<byte>(ma) end

(* The checks of the groups, then the command; the exit status *)
fn checked {la:agz}{an:nat | an <= ARGS_ARRAY}{af:nat | af <= an}{au:int | af <= au; au <= an}
  {gs:nat | gs <= an}{ge:int | gs <= ge; ge <= an}
  (cmd: int, args: !$A.arr(byte, la, ARGS_ARRAY), an: int an, af: int af, au: int au, gs: int gs, ge: int ge): int =
  case+ read_named("tests/groups.json") of
  | ~read_failed() => let
      val () = prerr! ("error: tests/groups.json cannot be read (run in the checkout's root)")
      val () = prerr_newline()
    in 1 end
  | ~read_ok(ja, jn) => let
      var eg : $B.builder_v = $B.create()
      var er : $B.builder_v = $B.create()
      var sg : $B.builder_v = $B.create()
      var sr : $B.builder_v = $B.create()
      val () = parse_loop(ja, jn, 0, 0, 0, 0, 0, eg, er, sg, sr)
      val () = $A.free<byte>(ja)
      val @(ega, egn) = txt_of(eg)
      val @(era, ern) = txt_of(er)
      val @(sga, sgn) = txt_of(sg)
      val @(sra, srn) = txt_of(sr)
      (* what exists: the specs, sorted; check, checkers, solver, the mutation members and the fixtures *)
      var xe : $B.builder_v = $B.create()
      val () = add_listing(xe, list_directory("e2e", true), "")
      val @(xea, xen) = txt_of(xe)
      var xs : $B.builder_v = $B.create()
      val () = put_s(xs, "check\ncheckers\nsolver\n")
      val () = add_mutation(xs, read_named("tests/static/mutation_modules.txt"))
      val () = add_listing(xs, list_directory("tests/static/accept", false), "accept/")
      val () = add_listing(xs, list_directory("tests/static/reject", false), "reject/")
      val @(xsa, xsn) = txt_of(xs)
      var errs : $B.builder_v = $B.create()
      val () = kind_problems(errs, "e2e", xea, xen, ega, egn, era, ern)
      val () = kind_problems(errs, "static", xsa, xsn, sga, sgn, sra, srn)
      val () = shared_names(errs, ega, egn, false, 0, 0, sga, sgn, egn + 1)
      val android_read = android_problems(errs)
      val specs = count_lines_of(xea, xen, 0, 0)
      val statics = count_lines_of(xsa, xsn, 0, 0)
      val () = $A.free<byte>(xea)
      val () = $A.free<byte>(xsa)
      val @(ea, en) = txt_of(errs)
      val status = (if ~android_read then let
          val () = prerr! ("error: playwright.config.js or .github/workflows/check.yml cannot be read")
          val () = prerr_newline()
        in 1 end
        else if en > 0 then let
          val () = print_txt(ea, en)
        in 1 end
        else run_command(cmd, args, an, af, au, gs, ge, ega, egn, era, ern, sga, sgn, sra, srn, specs, statics)): int
      val () = $A.free<byte>(ea)
      val () = $A.free<byte>(ega)
      val () = $A.free<byte>(era)
      val () = $A.free<byte>(sga)
      val () = $A.free<byte>(sra)
    in status end

(* ---- select: the table and the import graph over changes given as arguments, with no git and no groups (the
   test of the rule, ci_groups_test, keyword: affected) ---- *)

(* The arguments from p, pairs `<status> <path>`, as `<status>\t<path>` lines (the status's first byte); false for a
   status with no path *)
fun select_args {la:agz}{an:nat | an <= ARGS_ARRAY}{p:nat | p <= an}{fuel:nat} .<fuel>.
  (out: !$B.builder_v >> $B.builder_v, args: !$A.arr(byte, la, ARGS_ARRAY), an: int an, p: int p, fuel: int fuel): bool =
  if p >= an then true
  else if fuel <= 0 then false
  else let
    val s1 = arg_end(args, an, p)
    val q = arg_start(args, an, s1, 1)
  in
    if q >= an then false
    else let
      val q1 = arg_end(args, an, q)
      val () = put_r(out, args, an, p, span_head(p, s1, 1))
      val () = put_c(out, BYTE_TAB_CHAR)
      val () = put_r(out, args, an, q, q1)
      val () = put_c(out, BYTE_NL)
    in select_args(out, args, an, arg_start(args, an, q1, 1), fuel - 1) end
  end

(* What the changes of the arguments from p select: `e2e <describe>` and `static <describe>` on standard output,
   each change's reason on standard error *)
fn select_command {la:agz}{an:nat | an <= ARGS_ARRAY}{p:nat | p <= an}
  (args: !$A.arr(byte, la, ARGS_ARRAY), an: int an, p: int p): int = let
  var c : $B.builder_v = $B.create()
  val whole = select_args(c, args, an, p, an)
  val @(ca, cn) = txt_of(c)
in
  if ~whole then let
    val () = $A.free<byte>(ca)
  in ~1 end
  else let
    var why : $B.builder_v = $B.create()
    val @(se, ss) = select_changes(why, ca, cn)
    val () = $A.free<byte>(ca)
    var out : $B.builder_v = $B.create()
    val () = put_s(out, "e2e ")
    val se = describe(out, se)
    val () = put_s(out, "\nstatic ")
    val ss = describe(out, ss)
    val () = put_c(out, BYTE_NL)
    val () = sel_free(se)
    val () = sel_free(ss)
    val @(oa, on) = txt_of(out)
    val () = print_txt(oa, on)
    val () = $A.free<byte>(oa)
    val @(wa, wn) = txt_of(why)
    val () = prerr_txt(wa, wn)
    val () = $A.free<byte>(wa)
  in 0 end
end

fn usage (): void = let
  val () = prerr! ("usage: ci_groups <root> matrix | mutation-groups | members <kind> <group> | base-event <event> | plan <base> [full] | plan-event <event> | affected <group> <base> | e2e <group> <timings-dir> | local <base> [--sample N] [--seed S] [--specs N] [--run <repository>] | select (<status> <path>)...")
in prerr_newline() end

(* The arguments: argv[1] the checkout's root, then the command *)
fn run_args {la:agz}{an:nat | an <= ARGS_ARRAY} (args: !$A.arr(byte, la, ARGS_ARRAY), an: int an): int = let
  val r0 = arg_start(args, an, 0, 1)
  val r1 = arg_end(args, an, r0)
  val c0 = arg_start(args, an, r1, 1)
  val c1 = arg_end(args, an, c0)
  val a0 = arg_start(args, an, c1, 1)
  val a1 = arg_end(args, an, a0)
  val b0 = arg_start(args, an, a1, 1)
  val b1 = arg_end(args, an, b0)
  val d0 = arg_start(args, an, b1, 1)
  val count = (if r0 >= an then 0 else if c0 >= an then 1 else if a0 >= an then 2 else if b0 >= an then 3
               else if d0 >= an then 4 else 5): int
  val cmd = (if count = 2 && span_is(args, an, c0, c1, "matrix") then MATRIX
    else if count = 2 && span_is(args, an, c0, c1, "mutation-groups") then MUTATION_GROUPS
    else if count = 3 && span_is(args, an, c0, c1, "base-event") then
      (if span_is(args, an, a0, a1, "pull_request") || span_is(args, an, a0, a1, "merge_group") then BASE_PULL else BASE_NONE)
    else if count = 4 && span_is(args, an, c0, c1, "members") && span_is(args, an, a0, a1, "e2e") then MEMBERS_E2E
    else if count = 4 && span_is(args, an, c0, c1, "members") && span_is(args, an, a0, a1, "static") then MEMBERS_STATIC
    else if count = 3 && span_is(args, an, c0, c1, "plan") then PLAN
    else if count = 4 && span_is(args, an, c0, c1, "plan") && span_is(args, an, b0, b1, "full") then PLAN_FULL
    else if count = 3 && span_is(args, an, c0, c1, "plan-event") then
      (if span_is(args, an, a0, a1, "pull_request") then PLAN_PULL
       else if span_is(args, an, a0, a1, "merge_group") then PLAN_MERGE else PLAN_OTHER)
    else if count = 4 && span_is(args, an, c0, c1, "affected") then AFFECTED
    else if count = 4 && span_is(args, an, c0, c1, "e2e") then E2E
    else if count >= 3 && span_is(args, an, c0, c1, "local") then LOCAL
    else if count >= 2 && span_is(args, an, c0, c1, "select") then SELECT
    else USAGE): int
in
  if cmd = USAGE then let val () = usage() in 2 end
  else
    if r1 <= r0 then let val () = usage() in 2 end
    else let
      val @(root, rn) = arg_copy(args, an, r0, r1)
      val entered = (if rn > 0 then chdir_at(root, rn) else false): bool
      val () = $A.free<byte>(root)
    in
      if ~entered then let
        val () = prerr! ("error: the root cannot be entered")
        val () = prerr_newline()
      in 2 end
      else let
        val status = (if cmd = SELECT then select_command(args, an, a0) else checked(cmd, args, an, a0, a1, b0, b1)): int
      in
        if status < 0 then let val () = usage() in 2 end else status
      end
    end
end

fn run_main {l:agz} (args: $A.arr(byte, l, ARGS_ARRAY)): int = let
  val status = (case+ $E.args_read(args, ARGS_ARRAY) of
    | ~$R.none() => let val () = usage() in 2 end
    | ~$R.some(n) => run_args(args, n)): int
  val () = $A.free<byte>(args)
in status end

implement main0 () = let
  val status = run_main($A.alloc<byte>(ARGS_ARRAY))
in
  if status = 0 then () else exit_void(status)
end
