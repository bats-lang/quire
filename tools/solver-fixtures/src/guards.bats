(* guards: a reject fixture for each guard of each dataprop constructor of src/, solver_fixtures guards of quire#839.

   A dataprop is a statement the compiler trusts as it is written: the guard of a constructor
   (`{octet:int | 0 <= octet; octet < 256}`) is what the solver must prove wherever the constructor is used.
   `mutation_check.py` mutates lemmas, so a guard that someone loosened, or dropped, would change what every proof built
   on it says and nothing would fail. For each atom of each guard (`octet < 256`) the fixture is the dataprop, with what
   it uses, copied from the module, and a probe

       prfn probe_<atom> {the constructor's variables, that atom shifted by one} (its premises): <its result> = <constructor>(premises)

   which states the constructor under a guard that is weaker by one (`octet < 257`; `a <= b` becomes `a <= b + 1`,
   `a > b` becomes `a + 1 > b`, an `==` becomes `<=` one more, an atom with `!=` or `||` is dropped; `2*low_half + 1 < 65536`
   moves by two, as its left side steps by two and one more would leave the same integers). The constructor still needs
   the real atom, so the solver must reject the probe. One atom is shifted in each fixture and the others stay, so a
   guard that is loosened or an atom that is dropped from the dataprop makes the probe of that atom type-check, and the
   fixture fails. patsopt reports the first unsolved constraint of a file only, so each probe is a file of its own
   (reject/dataprop-guard-<constructor>-<atom>.dats, with its .expect). FALSEP's constructor, whose two atoms exclude
   each other, is covered by reject/falsep-made-at-*.dats, which make it at the values next to the guard. *)

#include "share/atspre_staload.hats"

staload "text.sats"
staload "emit.sats"
staload "sources.sats"

fn is_open (c: Int): bool = c = 40 || c = 123 || c = 91

fn is_close (c: Int): bool = c = 41 || c = 125 || c = 93

(* The index after the group that opens at start, or -1 when it is not closed *)
fun balanced_go {f:nat} .<f>. (fuel: int f, t: Int, n: Int, i: Int, depth: Int): Int =
  if fuel <= 0 then 0 - 1
  else if i >= n then 0 - 1
  else let
    val c = at(t, i)
  in
    if is_open(c) then balanced_go(fuel - 1, t, n, i + 1, depth + 1)
    else if is_close(c) then
      (if depth - 1 = 0 then i + 1 else balanced_go(fuel - 1, t, n, i + 1, depth - 1))
    else balanced_go(fuel - 1, t, n, i + 1, depth)
  end

fn balanced (t: Int, start: Int): Int = let
  val e = balanced_go(1048576, t, s_len(t), start, 0)
in
  if e < 0 then let val () = fatal("a group is not closed") in s_len(t) end else e
end

(* The pieces of t at the separator outside any bracket (a doubled separator is not one), in order *)
fun split_go {f:nat} .<f>. (fuel: int f, t: Int, n: Int, i: Int, depth: Int, from: Int, sep: Int, acc: Int): Int =
  if fuel <= 0 then acc
  else if i >= n then l_cons(s_sub(t, from, n), acc)
  else let
    val c = at(t, i)
    val d = (if is_open(c) then depth + 1 else if is_close(c) then depth - 1 else depth): Int
    val doubled = (c = sep && (at(t, i + 1) = sep || (i > 0 && at(t, i - 1) = sep))): bool
  in
    if c = sep && d = 0 && ~doubled then split_go(fuel - 1, t, n, i + 1, d, i + 1, sep, l_cons(s_sub(t, from, i), acc))
    else split_go(fuel - 1, t, n, i + 1, d, from, sep, acc)
  end

fn split_top (t: Int, sep: Int): Int = l_rev(split_go(1048576, t, s_len(t), 0, 0, 0, sep, 0 - 1))

(* The trimmed pieces that are not empty *)
fun nonempty_go {f:nat} .<f>. (fuel: int f, rest: Int, acc: Int): Int =
  if fuel <= 0 then acc
  else if rest < 0 then acc
  else let
    val piece = s_trim(l_head(rest))
  in nonempty_go(fuel - 1, l_tail(rest), (if s_len(piece) > 0 then l_cons(piece, acc) else acc)) end

fn pieces (t: Int, sep: Int): Int = l_rev(nonempty_go(262144, split_top(t, sep), 0 - 1))

(* ------------------------------------------------------------------ *)
(* The constructors of a family block: [(family, name, groups, indices, premises)] *)

fn word_char (c: Int): bool = is_word(c)

fun skip_space {f:nat} .<f>. (fuel: int f, t: Int, i: Int): Int =
  if fuel <= 0 then i
  else if i >= s_len(t) then i
  else if is_space(at(t, i)) then skip_space(fuel - 1, t, i + 1)
  else i

fun word_run {f:nat} .<f>. (fuel: int f, t: Int, i: Int): Int =
  if fuel <= 0 then i
  else if word_char(at(t, i)) then word_run(fuel - 1, t, i + 1)
  else i

fun ident_run {f:nat} .<f>. (fuel: int f, t: Int, i: Int): Int =
  if fuel <= 0 then i
  else if is_word(at(t, i)) || at(t, i) = 39 then ident_run(fuel - 1, t, i + 1)
  else i

(* The keyword at i followed by at least one space: the position after the spaces, else -1 *)
fn word_then_space {n:nat} (t: Int, i: Int, lit: string n): Int =
  if ~(s_starts_lit(t, i, lit)) then 0 - 1
  else let
    val after = i + lit_size(lit)
  in if is_space(at(t, after)) then skip_space(1048576, t, after) else 0 - 1 end

(* The position after `and\s+` when a line of a family continues with `and NAME(` there, else -1 *)
fn and_at (t: Int, p: Int): Int =
  if ~(p = 0 || at(t, p - 1) = 10) then 0 - 1
  else let
    val a = word_then_space(t, p, "and")
  in
    if a < 0 then 0 - 1
    else let
      val w = word_run(1048576, t, a)
    in
      if w = a then 0 - 1
      else if at(t, skip_space(1048576, t, w)) = 40 then a
      else 0 - 1
    end
  end

(* The sections of a family block: the text split before each `and NAME(` line, the `and ` itself dropped *)
fun sections_go {f:nat} .<f>. (fuel: int f, t: Int, n: Int, p: Int, from: Int, acc: Int): Int =
  if fuel <= 0 then acc
  else if p >= n then l_cons(s_sub(t, from, n), acc)
  else let
    val a = and_at(t, p)
  in
    if a < 0 then sections_go(fuel - 1, t, n, p + 1, from, acc)
    else sections_go(fuel - 1, t, n, a, a, l_cons(s_sub(t, from, p), acc))
  end

(* The head of a section, `[#pub ][family ]NAME[(args)] =`: the end of it after the `=`, and the name in g_name *)
val g_name = ref<Int>(0)

fn section_head (t: Int, first: bool): Int = let
  val i0 = skip_space(1048576, t, 0)
  val pub = word_then_space(t, i0, "#pub")
  val i1 = (if pub >= 0 then pub else i0): Int
  val kw = word_then_space(t, i1, "dataprop")
  val i2 = (if kw >= 0 then kw else i1): Int
in
  if first && kw < 0 then 0 - 1
  else let
    val w = word_run(1048576, t, i2)
  in
    if w = i2 then 0 - 1
    else let
      val j0 = skip_space(1048576, t, w)
      val j1 = (if at(t, j0) = 40 then let
          val close = s_find_lit(t, ")", j0)
        in if close < 0 then 0 - 1 else close + 1 end
        else j0): Int
    in
      if j1 < 0 then 0 - 1
      else let
        val j2 = skip_space(1048576, t, j1)
      in
        if at(t, j2) = 61 then let val () = (!g_name := s_sub(t, i2, w)) in j2 + 1 end else 0 - 1
      end
    end
  end
end

(* A group `{variables | atoms}` of a constructor: (variables with the opening character, atoms, opening, closing) *)
fn make_group (t: Int, i: Int, e: Int): Int = let
  val inner = s_sub(t, i + 1, e - 1)
  val parts = split_top(inner, 124)
  val vs = s_cat2(s_sub(t, i, i + 1), s_trim(l_head(parts)))
  val atoms = (if l_tail(parts) < 0 then 0 - 1 else pieces(l_head(l_tail(parts)), 59)): Int
in l_of4(vs, atoms, at(t, i), at(t, e - 1)) end

fun groups_go {f:nat} .<f>. (fuel: int f, t: Int, i: Int, acc: Int): Int =
  if fuel <= 0 then acc
  else if at(t, i) = 123 || at(t, i) = 91 then let
    val e = balanced(t, i)
    val g = make_group(t, i, e)
  in groups_go(fuel - 1, t, skip_space(1048576, t, e), l_cons(g, acc)) end
  else l_cons(i, acc)

(* One constructor, from its text after the `|`: (family, name, groups, indices, premises) *)
fn make_constructor (family: Int, piece: Int): Int = let
  val t = s_trim(piece)
  val gl = groups_go(64, t, 0, 0 - 1)
  val i = l_head(gl)
  val groups = l_rev(l_tail(gl))
in
  if ~(is_start(at(t, i))) then let val () = fatal("a constructor has no name") in 0 - 1 end
  else let
    val ne = ident_run(1048576, t, i)
    val name = s_sub(t, i, ne)
    val has_indices = (at(t, ne) = 40): bool
    val ie = (if has_indices then balanced(t, ne) else ne + 2): Int
    val indices = (if has_indices then s_sub(t, ne, ie) else s_lit("()")): Int
    val n = s_len(t)
    val after = (if ie >= n then s_lit("") else s_sub(t, ie, n)): Int
    val rest = s_trim(after)
    val premises =
      (if s_starts_lit(rest, 0, "of") then let
        val r = s_trim(s_sub(rest, 2, s_len(rest)))
      in
        if at(r, 0) = 40 && balanced(r, 0) = s_len(r) then pieces(s_sub(r, 1, s_len(r) - 1), 44)
        else l_of1(r)
      end
      else 0 - 1): Int
  in l_of5(family, name, groups, indices, premises) end
end

fun cons_go {f:nat} .<f>. (fuel: int f, family: Int, rest: Int, acc: Int): Int =
  if fuel <= 0 then acc
  else if rest < 0 then acc
  else cons_go(fuel - 1, family, l_tail(rest), l_cons(make_constructor(family, l_head(rest)), acc))

fun section_go {f:nat} .<f>. (fuel: int f, secs: Int, first: bool, acc: Int): Int =
  if fuel <= 0 then acc
  else if secs < 0 then acc
  else let
    val sec = l_head(secs)
    val e = section_head(sec, first)
  in
    if e < 0 then let val () = fatal("a dataprop section has no head") in acc end
    else let
      val family = !g_name
      val body = s_sub(sec, e, s_len(sec))
      val pieces_ = l_tail(split_top(body, 124))
      val here = l_rev(cons_go(262144, family, pieces_, 0 - 1))
    in section_go(fuel - 1, l_tail(secs), false, l_append(acc, here)) end
  end

(* The constructors of the block's text, in order *)
fn constructors (text: Int): Int =
  section_go(64, l_rev(sections_go(1048576, text, s_len(text), 0, 0, 0 - 1)), true, 0 - 1)

(* ------------------------------------------------------------------ *)
(* Shifting an atom by one: weaken, and the names of the fixtures: slug *)

(* The index of the operator in the atom outside any bracket (a `<` or `>` is not the start of `<=` or `>=`), else -1 *)
fun op_go {n:nat} {f:nat} .<f>. (fuel: int f, atom: Int, lit: string n, len: int n, i: Int, depth: Int): Int =
  if fuel <= 0 then 0 - 1
  else if i >= s_len(atom) then 0 - 1
  else let
    val c = at(atom, i)
  in
    if is_open(c) then op_go(fuel - 1, atom, lit, len, i + 1, depth + 1)
    else if is_close(c) then op_go(fuel - 1, atom, lit, len, i + 1, depth - 1)
    else if depth = 0 && s_starts_lit(atom, i, lit) then
      (if len = 1 && at(atom, i + 1) = 61 then op_go(fuel - 1, atom, lit, len, i + 1, depth) else i)
    else op_go(fuel - 1, atom, lit, len, i + 1, depth)
  end

(* The atom shifted: `left <= (right) + amount` for the upper bounds and an equality, `(left) + amount > right` for the lower;
   -1 when it has no bound to shift (the operator is a `!=`, the atom has `||` or `&&`) *)
val g_symbol = ref<Int>(0)

fn try_op {n:nat} (atom: Int, lit: string n, amount: Int): Int = let
  val at_op = op_go(1048576, atom, lit, lit_size(lit), 0, 0)
in
  if at_op < 0 then 0 - 1
  else let
    val left = s_trim(s_sub(atom, 0, at_op))
    val right = s_trim(s_sub(atom, at_op + lit_size(lit), s_len(atom)))
    val upper = (s_eq_lit(s_lit(lit), "<") || s_eq_lit(s_lit(lit), "<=") || s_eq_lit(s_lit(lit), "=="))
  in
    if upper then let
      val cmp = (if s_eq_lit(s_lit(lit), "==") then s_lit("<=") else s_lit(lit)): Int
    in s_cat6(left, s_lit(" "), cmp, s_lit(" ("), right, s_cat2(s_lit(") + "), s_int(amount))) end
    else s_cat6(s_lit("("), left, s_lit(") + "), s_int(amount), s_lit(" "), s_cat3(s_lit(lit), s_lit(" "), right))
  end
end

fn weaken (atom: Int, amount: Int): Int =
  if s_find_lit(atom, "||", 0) >= 0 || s_find_lit(atom, "&&", 0) >= 0 || s_find_lit(atom, "!=", 0) >= 0 then 0 - 1
  else let
    val a = try_op(atom, "<=", amount)
    val b = (if a >= 0 then a else try_op(atom, ">=", amount)): Int
    val c = (if b >= 0 then b else try_op(atom, "==", amount)): Int
    val d = (if c >= 0 then c else try_op(atom, "<", amount)): Int
    val e = (if d >= 0 then d else try_op(atom, ">", amount)): Int
  in
    if e < 0 then let val () = fatal("an atom has no comparison") in 0 - 1 end else e
  end

fn alnum (c: Int): bool = (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122)

(* The alphanumeric runs of the text in lower case, joined by one `-`, none at the ends *)
fun slug_go {f:nat} .<f>. (fuel: int f, t: Int, i: Int, n: Int, q: Int, pending: bool, started: bool): Int =
  if fuel <= 0 then q
  else if i >= n then q
  else let
    val c = at(t, i)
  in
    if alnum(c) then let
      val q1 = (if pending && started then let val () = pset(q, 45) in q + 1 end else q): Int
      val () = pset(q1, (if c >= 65 && c <= 90 then c + 32 else c): Int)
    in slug_go(fuel - 1, t, i + 1, n, q1 + 1, false, true) end
    else slug_go(fuel - 1, t, i + 1, n, q, true, started)
  end

fn slug (atom: Int): Int = let
  val w1 = s_replace(atom, s_lit("<="), s_lit(" le "))
  val w2 = s_replace(w1, s_lit(">="), s_lit(" ge "))
  val w3 = s_replace(w2, s_lit("=="), s_lit(" eq "))
  val w4 = s_replace(w3, s_lit("!="), s_lit(" ne "))
  val w5 = s_replace(w4, s_lit("<"), s_lit(" lt "))
  val w6 = s_replace(w5, s_lit(">"), s_lit(" gt "))
  val w7 = s_replace(s_replace(s_replace(s_replace(w6, s_lit("||"), s_lit(" or ")), s_lit("+"), s_lit(" plus ")), s_lit("*"), s_lit(" times ")),
    s_lit("-"), s_lit(" minus "))
  val start = pool_top()
  val q = slug_go(1048576, w7, 0, s_len(w7), start, false, false)
  val () = pool_trim(q)
in s_new(start, q - start) end

(* ------------------------------------------------------------------ *)
(* The fixtures *)

fn char_text (c: Int): Int = let
  val start = pool_top()
  val () = pset(start, c)
  val () = pool_trim(start + 1)
in s_new(start, 1) end

(* A group written with the given atoms *)
fn group_with (vs: Int, atoms: Int, cl: Int): Int =
  s_cat3(vs, (if atoms < 0 then s_lit("") else s_cat2(s_lit(" | "), s_join(s_lit("; "), atoms))), char_text(cl))

(* The atoms with atom number a replaced by weak (left out when weak is -1) *)
fun replaced_go {f:nat} .<f>. (fuel: int f, rest: Int, i: Int, a: Int, weak: Int, acc: Int): Int =
  if fuel <= 0 then l_rev(acc)
  else if rest < 0 then l_rev(acc)
  else let
    val item = (if i = a then weak else l_head(rest)): Int
  in replaced_go(fuel - 1, l_tail(rest), i + 1, a, weak, (if item < 0 then acc else l_cons(item, acc))) end

fun shifted_go {f:nat} .<f>. (fuel: int f, rest: Int, h: Int, g: Int, a: Int, weak: Int, acc: Int): Int =
  if fuel <= 0 then s_concat(l_rev(acc))
  else if rest < 0 then s_concat(l_rev(acc))
  else let
    val grp = l_head(rest)
    val atoms = (if h = g then replaced_go(4096, l_nth(grp, 1), 0, a, weak, 0 - 1) else l_nth(grp, 1)): Int
    val text = group_with(l_nth(grp, 0), atoms, l_nth(grp, 3))
  in shifted_go(fuel - 1, l_tail(rest), h + 1, g, a, weak, l_cons(text, acc)) end

fun plain_go {f:nat} .<f>. (fuel: int f, rest: Int, acc: Int): Int =
  if fuel <= 0 then s_concat(l_rev(acc))
  else if rest < 0 then s_concat(l_rev(acc))
  else let
    val grp = l_head(rest)
  in plain_go(fuel - 1, l_tail(rest), l_cons(group_with(l_nth(grp, 0), l_nth(grp, 1), l_nth(grp, 3)), acc)) end

(* The braces of the group's variables: `{r,g,b}` of `{r,g,b:nat` *)
fun explicit_go {f:nat} .<f>. (fuel: int f, rest: Int, acc: Int): Int =
  if fuel <= 0 then s_concat(l_rev(acc))
  else if rest < 0 then s_concat(l_rev(acc))
  else let
    val vs = l_nth(l_head(rest), 0)
    val after = s_sub(vs, 1, s_len(vs))
    val colon = s_find_lit(after, ":", 0)
    val names = s_trim(if colon < 0 then after else s_sub(after, 0, colon))
  in explicit_go(fuel - 1, l_tail(rest), l_cons(s_cat3(s_lit("\{"), names, s_lit("\}")), acc)) end

fun arguments_go {f:nat} .<f>. (fuel: int f, rest: Int, i: Int, acc: Int): Int =
  if fuel <= 0 then s_join(s_lit(", "), l_rev(acc))
  else if rest < 0 then s_join(s_lit(", "), l_rev(acc))
  else arguments_go(fuel - 1, l_tail(rest), i + 1,
    l_cons(s_cat4(s_lit("premise"), s_int(i), s_lit(": "), l_head(rest)), acc))

fun names_go {f:nat} .<f>. (fuel: int f, n: Int, i: Int, acc: Int): Int =
  if fuel <= 0 then s_join(s_lit(", "), l_rev(acc))
  else if i > n then s_join(s_lit(", "), l_rev(acc))
  else names_go(fuel - 1, n, i + 1, l_cons(s_cat2(s_lit("premise"), s_int(i)), acc))

(* The constructor being written: its block's text, and the family, name, groups, indices and premises *)
val g_label = ref<Int>(0)
val g_block_name = ref<Int>(0)
val g_body = ref<Int>(0)
val g_family = ref<Int>(0)
val g_cname = ref<Int>(0)
val g_groups = ref<Int>(0)
val g_indices = ref<Int>(0)
val g_premises = ref<Int>(0)
val g_seen = ref<Int>(0 - 1)
val g_controls = ref<Int>(0 - 1)

fn applied (): Int =
  s_cat6(!g_cname, explicit_go(4096, !g_groups, 0 - 1), s_lit("("), names_go(4096, l_len(!g_premises), 1, 0 - 1), s_lit(")"), s_lit(""))

fn result_type (): Int = s_cat2(!g_family, !g_indices)

fn is_covered (name: Int): bool = s_eq_lit(name, "FALSEP_mk")

fn shift_by (name: Int, atom: Int): Int =
  if s_eq_lit(name, "STEP1_odd") && s_eq_lit(atom, "2*low_half + 1 < 65536") then 2 else 1

(* Why an atom of a constructor is redundant (the others imply it), or -1 *)
fn redundant (name: Int, atom: Int): Int =
  if s_eq_lit(name, "ENC_three") && s_eq_lit(atom, "0 <= high") then
    s_lit("2048 <= point and point == 4096 * high + 64 * middle + low with middle, low <= 63 leave no high below 0")
  else if s_eq_lit(name, "ENC_four") && s_eq_lit(atom, "0 <= top") then
    s_lit("65536 <= point and point == 262144 * top + 4096 * high + 64 * middle + low with high, middle, low <= 63 leave no top below 0")
  else 0 - 1

fun count_seen {f:nat} .<f>. (fuel: int f, rest: Int, base: Int, n: Int): Int =
  if fuel <= 0 then n
  else if rest < 0 then n
  else count_seen(fuel - 1, l_tail(rest), base, (if s_eq(l_head(rest), base) then n + 1 else n))

fn dashed (s: Int): Int = s_replace(s, s_lit("_"), s_lit("-"))

(* One atom of one group: the probe, written to reject (to accept when the atom is redundant) *)
fn probe (g: Int, a: Int, atom: Int): void = let
  val name = !g_cname
  val sl = slug(atom)
  val base = s_cat4(s_lit("dataprop-guard-"), dashed(s_lower(name)), s_lit("-"), sl)
  val seen = count_seen(4096, !g_seen, base, 0)
  val () = (!g_seen := l_cons(base, !g_seen))
  val fixture = (if seen = 0 then base else s_cat3(base, s_lit("-"), s_int(seen + 1))): Int
  val () = mark_push()
  val amount = shift_by(name, atom)
  val weak = weaken(atom, amount)
  val shifted = shifted_go(4096, !g_groups, 0, g, a, weak, 0 - 1)
  val probe_name = s_cat2(s_lit("probe_"), s_replace(sl, s_lit("-"), s_lit("_")))
  val arguments = arguments_go(4096, !g_premises, 1, 0 - 1)
  val text = s_cat6(s_lit("prfn "), probe_name, s_lit(" "), shifted, s_lit(" ("), s_cat6(arguments, s_lit("): "), result_type(), s_lit(" = "), applied(), s_lit("")))
  val why = redundant(name, atom)
  val head = s_cat6(s_lit("(* quire "), !g_label, s_lit(" "), !g_family, s_lit(", copied: see solver_fixtures guards.\n   "), s_lit(""))
  val note =
    (if why >= 0 then
      s_cat6(s_lit("Redundant guard atom `"), atom, s_lit("` of "), name, s_lit(": the others imply it ("),
        s_cat4(why, s_lit("), so the constructor is still made with it shifted to `"), weaken(atom, 1), s_lit("` *)\n")))
    else
      s_cat6(s_lit("False variant: the guard atom `"), atom, s_lit("` of "), name, s_lit(" shifted by "),
        s_cat5(s_int(amount), s_lit(": `"), (if weak >= 0 then weak else s_lit("dropped")), s_lit("` *)\n"), s_lit(""))))
  val file = s_cat6(fixture_wrap(s_cat2(head, note), !g_body), s_lit("\n"), dollar_strip(text), s_lit("\n"), s_lit(""), s_lit(""))
  val () = emit((if why >= 0 then 0 else 1), fixture, file, s_lit("the modules"))
in mark_pop() end

fun atom_loop {f:nat} .<f>. (fuel: int f, rest: Int, g: Int, a: Int): void =
  if fuel <= 0 then ()
  else if rest < 0 then ()
  else let
    val () = probe(g, a, l_head(rest))
  in atom_loop(fuel - 1, l_tail(rest), g, a + 1) end

fun group_loop {f:nat} .<f>. (fuel: int f, rest: Int, g: Int): void =
  if fuel <= 0 then ()
  else if rest < 0 then ()
  else let
    val () = atom_loop(4096, l_nth(l_head(rest), 1), g, 0)
  in group_loop(fuel - 1, l_tail(rest), g + 1) end

fun any_atoms {f:nat} .<f>. (fuel: int f, rest: Int): bool =
  if fuel <= 0 then false
  else if rest < 0 then false
  else if l_nth(l_head(rest), 1) >= 0 then true
  else any_atoms(fuel - 1, l_tail(rest))

fn set_constructor (c: Int): void = let
  val () = (!g_family := l_nth(c, 0))
  val () = (!g_cname := l_nth(c, 1))
  val () = (!g_groups := l_nth(c, 2))
  val () = (!g_indices := l_nth(c, 3))
in !g_premises := l_nth(c, 4) end

(* A constructor with a guard that another fixture does not cover *)
fn counts (c: Int): bool = ~(s_eq_lit(l_nth(c, 1), "FALSEP_mk")) && any_atoms(4096, l_nth(c, 2))

fn control_text (): Int = let
  val name = !g_cname
  val arguments = arguments_go(4096, !g_premises, 1, 0 - 1)
in
  s_cat6(s_lit("prfn control_"), s_lower(name), s_lit(" "), plain_go(4096, !g_groups, 0 - 1), s_lit(" ("),
    s_cat6(arguments, s_lit("): "), result_type(), s_lit(" = "), applied(), s_lit("")))
end

fun constructor_loop {f:nat} .<f>. (fuel: int f, rest: Int): void =
  if fuel <= 0 then ()
  else if rest < 0 then ()
  else let
    val c = l_head(rest)
    val () =
      (if counts(c) then let
        val () = set_constructor(c)
        val () = (!g_seen := 0 - 1)
        val () = group_loop(4096, !g_groups, 0)
      in !g_controls := l_cons(control_text(), !g_controls) end
      else ())
  in constructor_loop(fuel - 1, l_tail(rest)) end

(* A dataprop block of a quire module: a fixture for each atom of each constructor, and the control of all of them *)
fn guard_block (b: Int): void = let
  val () = mark_push()
  val label = m_label(b_module(b))
  val () = (!g_label := label)
  val () = (!g_body := fixture_body(l_of1(b)))
  val () = (!g_controls := 0 - 1)
  val () = constructor_loop(4096, constructors(b_text(b)))
  val name = b_name(b)
  val () =
    (if !g_controls >= 0 then let
      val header = s_cat6(s_lit("(* quire "), label, s_lit(" "), name, s_lit(", copied: see solver_fixtures guards.\n   "),
        s_lit("Control: the constructors with a guard, stated with the guards as they are (reject/dataprop-guard-* shift one atom each) *)\n"))
      val texts = l_rev(!g_controls)
      val stripped = s_join(s_lit("\n"), texts)
      val file = s_cat4(fixture_wrap(header, !g_body), s_lit("\n"), dollar_strip(stripped), s_lit("\n"))
    in emit(0, s_cat3(s_lit("dataprop-guard-"), s_lower(name), s_lit("-constructors")), file, s_lit("the modules")) end
    else ())
in mark_pop() end

fn satisfiable_one (c: Int, label: Int, body: Int): void =
  if ~(counts(c)) then ()
  else let
    val () = mark_push()
    val () = set_constructor(c)
    val name = !g_cname
    val text = s_cat6(s_lit("prfn satisfiable_"), s_lower(name), s_lit(" "), plain_go(4096, !g_groups, 0 - 1), s_lit(" (): [1 == 2] void = ()"), s_lit(""))
    val header = s_cat6(s_lit("(* "), label, s_lit(" "), !g_family, s_lit(", copied: see solver_fixtures guards.\n   Probe: every guard of "),
      s_cat3(name, s_lit(" holds of some values, so `[1 == 2] void` under them is false and rejected *)\n"), s_lit("")))
    val file = s_cat4(fixture_wrap(header, body), s_lit("\n"), dollar_strip(text), s_lit("\n"))
    val () = emit(1, s_cat2(s_lit("dataprop-satisfiable-"), dashed(s_lower(name))), file, s_lit("the modules"))
  in mark_pop() end

fun satisfiable_loop {f:nat} .<f>. (fuel: int f, rest: Int, label: Int, body: Int): void =
  if fuel <= 0 then ()
  else if rest < 0 then ()
  else let val () = satisfiable_one(l_head(rest), label, body) in satisfiable_loop(fuel - 1, l_tail(rest), label, body) end

fn satisfiable_block (b: Int): void = let
  val () = mark_push()
  val label = m_label(b_module(b))
  val body = fixture_body(l_of1(b))
  val () = satisfiable_loop(4096, constructors(b_text(b)), label, body)
in mark_pop() end

(* The dataprop blocks of the modules whose label starts with the prefix, in order, each given to the function *)
fun blocks_go {f:nat} .<f>. (fuel: int f, b: Int, lead: Int, satisfiable: bool): void =
  if fuel <= 0 then ()
  else if b >= nblocks() then ()
  else let
    val () =
      (if b_kind(b) = 2 && s_starts(m_label(b_module(b)), 0, lead)
       then (if satisfiable then satisfiable_block(b) else guard_block(b)) else ())
  in blocks_go(fuel - 1, b + 1, lead, satisfiable) end

#pub fn gen_guards (): void

implement gen_guards () = let
  val () = world_load(emit_root(), modules_dir())
in
  if failed() then ()
  else let
    val () = blocks_go(8192, 0, s_lit("src/"), false)
    val () = blocks_go(8192, 0, s_lit("css:"), true)
    val () = blocks_go(8192, 0, s_lit("src/"), true)
  in emit_leftovers(s_lit("dataprop-"), s_lit(""), s_lit("is the fixture of no guard atom")) end
end
