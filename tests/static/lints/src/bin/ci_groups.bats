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

(* The groups CI runs the tests in (tests/groups.json), checked, written in bats (quire#919, from quire#915;
   keyword: static groups). The first piece of scripts/ci-groups.py moved here: the check that every spec and every
   static member is in exactly one group of its kind and that every name a group lists exists, the check that the
   `android` project of playwright.config.js runs every spec (#295), and the commands that read the groups:

     ci_groups <root> matrix                 e2e=[...] and static=[...] (the group names, sorted, as JSON) to
                                             $GITHUB_OUTPUT, or to standard output
     ci_groups <root> mutation-groups        groups=[...] (the static groups named mutation-*, #1203)
     ci_groups <root> members <kind> <group> the group's members, one a line (e2e specs as e2e/<spec>)
     ci_groups <root> base-event <event>     base=HEAD^1 for pull_request and merge_group, else base=none (#1196)

   Each prints what scripts/ci-groups.py prints, byte for byte. plan, plan-event, affected, local and e2e are still
   scripts/ci-groups.py's (with scripts/affected.py's table) until their piece of quire#919 moves them.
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

(* scripts/ci-groups.py's problems() for one kind *)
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

(* project_blocks of scripts/ci-groups.py: the span of the last project named android, or none *)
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


fn append_output {l:agz}{m:pos | m <= 524288}{n:nat | n <= m} (c: !$A.arr(byte, l, m), k: int n): void =
  case+ env_of("GITHUB_OUTPUT") of
  | ~env_unset() => ()
  | ~env_set(ea, en) => let
      val @(pa, pn) = txt_sub(ea, en, 0, en)
      val () = $A.free<byte>(ea)
    in append_to(pa, pn, c, k) end

fn print_txt {l:agz}{m:pos}{n:nat | n <= m} (a: !$A.arr(byte, l, m), n: int n): void = print_span(a, n, 0, n)

(* ============================================================
   The commands
   ============================================================ *)

(* The commands: 0 none (the usage), 1 matrix, 2 mutation-groups, 3 members e2e, 4 members static,
   5 base-event of a pull request or the merge group, 6 base-event of any other event *)
#define USAGE 0
#define MATRIX 1
#define MUTATION_GROUPS 2
#define MEMBERS_E2E 3
#define MEMBERS_STATIC 4
#define BASE_PULL 5
#define BASE_NONE 6

(* The base of an event: HEAD^1 for a pull request and the merge group, else none *)
fn print_output (b: $B.builder_v): void = let
  val @(ba, bn) = txt_of(b)
  val () = append_output(ba, bn)
  val () = print_txt(ba, bn)
in $A.free<byte>(ba) end

fn base_event (pull: bool): bool =
  if ~pull then let
    var b : $B.builder_v = $B.create()
    val () = put_s(b, "base=none")
    val () = put_c(b, BYTE_NL)
    val () = print_output(b)
  in true end
  else let
    var c : $B.builder_v = $B.create()
    val () = arg_s(c, "git")
    val () = arg_s(c, "rev-parse")
    val () = arg_s(c, "HEAD^1")
  in
    case+ out_of("git", c) of
    | ~ran_not_started(_) => let
        val () = prerr! ("error: git could not be started")
        val () = prerr_newline()
      in false end
    | ~ran_end(status, oa, on) =>
      if status <> 0 then let
        val () = $A.free<byte>(oa)
        val () = prerr! ("error: git rev-parse HEAD^1 failed with status ", status)
        val () = prerr_newline()
      in false end
      else let
        val s = skip_space(oa, on, 0)
        val t = trim_end(oa, on, on)
        var b : $B.builder_v = $B.create()
        val () = put_s(b, "base=")
        val () = put_trim(b, oa, on, s, t)
        val () = put_c(b, BYTE_NL)
        val () = $A.free<byte>(oa)
        val () = print_output(b)
      in true end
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

(* Runs the command over the checked groups; the exit status *)
fn run_command {la:agz}{an:nat | an <= ARGS_ARRAY}{gs:nat | gs <= an}{ge:int | gs <= ge; ge <= an}
  {l1:agz}{m1:pos}{n1:nat | n1 <= m1}{l2:agz}{m2:pos}{n2:nat | n2 <= m2}
  {l3:agz}{m3:pos}{n3:nat | n3 <= m3}{l4:agz}{m4:pos}{n4:nat | n4 <= m4}
  (cmd: int, args: !$A.arr(byte, la, ARGS_ARRAY), an: int an, gs: int gs, ge: int ge,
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
  else ~1

fn add_listing {ln:nat} (out: !$B.builder_v >> $B.builder_v, listing: listing, lead: string ln): void =
  case+ listing of
  | ~not_listed() => ()
  | ~listed(da, dn) => let
      val () = put_sorted(out, da, dn, false, 0, 0, lead, dn + 1)
    in $A.free<byte>(da) end

fn add_mutation (out: !$B.builder_v >> $B.builder_v, text: read_text): void =
  case+ text of
  | ~read_failed() => ()
  | ~read_ok(ma, mn) => let
      val () = mutation_lines(out, ma, mn, 0)
    in $A.free<byte>(ma) end

(* The checks of the groups, then the command; the exit status *)
fn checked {la:agz}{an:nat | an <= ARGS_ARRAY}{gs:nat | gs <= an}{ge:int | gs <= ge; ge <= an}
  (cmd: int, args: !$A.arr(byte, la, ARGS_ARRAY), an: int an, gs: int gs, ge: int ge): int =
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
        else run_command(cmd, args, an, gs, ge, ega, egn, era, ern, sga, sgn, sra, srn, specs, statics)): int
      val () = $A.free<byte>(ea)
      val () = $A.free<byte>(ega)
      val () = $A.free<byte>(era)
      val () = $A.free<byte>(sga)
      val () = $A.free<byte>(sra)
    in status end

fn usage (): void = let
  val () = prerr! ("usage: ci_groups <root> matrix | mutation-groups | members <kind> <group> | base-event <event>")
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
        val status = checked(cmd, args, an, b0, b1)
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
