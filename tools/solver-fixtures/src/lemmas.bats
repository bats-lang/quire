(* lemmas: a reject fixture for each lemma whose result no mutation operator reaches, solver_fixtures lemmas of quire#838.

   `mutation_check.py` makes a false variant of a lemma by changing the arguments of its result type. A lemma that
   concludes FALSEP(), an EQFD, a tuple or a bare existential has no argument to change, so it makes no mutant, and a
   lemma whose premises had become contradictory (or whose FALSEP could be built) would type-check and prove nothing.
   Each fixture here is the lemma with its own body, and everything the body uses, copied from the text of the module,
   under a statement that is false: the premises of a FALSEP lemma are made satisfiable by shifting a guard by one, the
   conclusion of the others is changed. The solver must reject it (reject/lemma-<name>.dats, with its .expect). The same
   text without the change is written to accept/lemma-<name>.dats as the control, so the rejection is the change's
   and not a typo of the copy. *)

#include "share/atspre_staload.hats"

staload "text.sats"
staload "emit.sats"
staload "sources.sats"

(* The changes are a flat list of triples: the old text, the new text, how many times the old text occurs (one digit) *)
fun change_go {f:nat} .<f>. (fuel: int f, body: Int, rest: Int): Int =
  if fuel <= 0 then body
  else if rest < 0 then body
  else let
    val old = l_head(rest)
    val new = l_head(l_tail(rest))
    val count = l_head(l_tail(l_tail(rest)))
    val body2 = rep(body, old, new, at(count, 0) - 48)
  in change_go(fuel - 1, body2, l_tail(l_tail(l_tail(rest)))) end

fun roots_go {f:nat} .<f>. (fuel: int f, label: Int, names: Int, acc: Int): Int =
  if fuel <= 0 then acc
  else if names < 0 then acc
  else roots_go(fuel - 1, label, l_tail(names), l_append(acc, named(l_head(names), label)))

fn build (name: Int, module: Int, lemmas: Int, changes: Int, why: Int, false_variant: bool): Int = let
  val label = s_cat3(s_lit("src/"), module, s_lit(".bats"))
  val roots = roots_go(64, label, lemmas, 0 - 1)
in
  if roots < 0 then let val () = fatal("a lemma is not in its module") in 0 end
  else let
    val kind = (if false_variant then s_lit("False variant")
      else s_cat3(s_lit("Control, the same text as reject/lemma-"), name, s_lit(".dats unchanged"))): Int
    val header = s_cat6(s_lit("(* quire "), label, s_lit(" "), s_join(s_lit(", "), lemmas), s_lit(", copied: see solver_fixtures lemmas.\n   "),
      s_cat4(kind, (if false_variant then s_cat2(s_lit(": "), why) else s_lit("")), s_lit(" *)\n"), s_lit("")))
    val body0 = fixture_body(roots)
    val body = (if false_variant then change_go(64, body0, changes) else body0): Int
  in fixture_wrap(header, body) end
end

fn spec (name: Int, module: Int, lemmas: Int, changes: Int, why: Int): void = let
  val () = mark_push()
  val fixture = s_cat2(s_lit("lemma-"), name)
  val () = emit(0, fixture, build(name, module, lemmas, changes, why, false), s_lit("the modules"))
  val () = emit(1, fixture, build(name, module, lemmas, changes, why, true), s_lit("the modules"))
in mark_pop() end

fn tr (old: Int, new: Int, count: Int): Int = l_of3(old, new, count)

#pub fn gen_lemmas (): void

implement gen_lemmas () = let
  val () = world_load(emit_root(), modules_dir())
  val falsep = tr(s_lit("impossible < 0; impossible > 0}"), s_lit("impossible < 2; impossible > 0}"), s_lit("1"))
in
  if failed() then ()
  else let
    val () = spec(s_lit("contradiction"), s_lit("bytes"), l_of1(s_lit("contradiction")),
      tr(s_lit("impossible < 0; impossible > 0} (): FALSEP()"), s_lit("impossible < 0} (): FALSEP()"), s_lit("1")),
      s_lit("a FALSEP made at a value only below zero: the guard that makes it unbuildable is dropped"))
    val () = spec(s_lit("take-not-short"), s_lit("bytes"), l_of2(s_lit("take_not_short"), s_lit("_take_not_short")),
      tr(s_lit("SHORT(count, octets)): FALSEP()"), s_lit("SHORT(count + 1, octets)): FALSEP()"), s_lit("2")),
      s_lit("octets short of count + 1 bytes can have count bytes to take"))
    val () = spec(s_lit("take-append"), s_lit("bytes"), l_of2(s_lit("take_append"), s_lit("_take_append")),
      tr(s_lit("LEN(taken, count))"), s_lit("LEN(taken, count + 1))"), s_lit("2")),
      s_lit("what is taken is count long, not one more"))
    val () = spec(s_lit("append-assoc"), s_lit("bytes"), l_of2(s_lit("append_assoc"), s_lit("_append_assoc")),
      tr(s_lit("APPEND(first, second_third, all))"), s_lit("APPEND(second_third, first, all))"), s_lit("2")),
      s_lit("first is not after second_third in all"))
    val () = spec(s_lit("append-assoc-rev"), s_lit("bytes"), l_of2(s_lit("append_assoc_rev"), s_lit("_append_assoc_rev")),
      tr(s_lit("APPEND(first, second, first_second), APPEND(first_second, third, all))"),
        s_lit("APPEND(second, first, first_second), APPEND(first_second, third, all))"), s_lit("2")),
      s_lit("second is not after first in first_second"))
    val () = spec(s_lit("lenok-not-big"), s_lit("chunk"), l_of1(s_lit("lenok_not_big")),
      tr(s_lit("length_high >= 16}"), s_lit("length_high >= 15}"), s_lit("1")),
      s_lit("a length with a third byte of 15 and no fourth is both small and big"))
    val () = spec(s_lit("known-not-notknown"), s_lit("schema"), l_of2(s_lit("known_not_notknown"), s_lit("_known_not_notknown")),
      tr(s_lit("left_fourth != right_fourth}"), s_lit("left_fourth != right_fourth || 0 == 0}"), s_lit("1")),
      s_lit("two tags that TAGDIFF calls different can be equal"))
    val () = spec(s_lit("anc-not-crit"), s_lit("schema"), l_of1(s_lit("anc_not_crit")),
      tr(s_lit("97 <= first_letter"), s_lit("96 <= first_letter"), s_lit("1")),
      s_lit("a tag with the first letter 96 is both ancillary and critical"))
    val () = spec(s_lit("loses-not-added"), s_lit("schema"), l_of1(s_lit("_loses_not_added")),
      tr(s_lit("needed: LOSES(m_added())"), s_lit("needed: LOSES(m_opt())"), s_lit("1")),
      s_lit("an optional group can be lost"))
    val () = spec(s_lit("allgood-bad-false"), s_lit("seq"), l_of1(s_lit("allgood_bad_false")),
      tr(s_lit("ALLGOOD(chunk_count, pbad(tag, chunks))"), s_lit("ALLGOOD(chunk_count, pgood(tag, tag, chunks))"), s_lit("1")),
      s_lit("a list that begins with a good chunk is all good"))
    val () = spec(s_lit("falsep-eqfd"), s_lit("fields"), l_of1(s_lit("falsep_eqfd")), falsep,
      s_lit("a FALSEP that can be built (guard shifted past zero) does not give any two results equal"))
    val () = spec(s_lit("fdec-functional"), s_lit("fields"), l_of2(s_lit("fdec_functional"), s_lit("_fdec_functional")),
      tr(s_lit("FDEC(kinds, octets, right_result)): EQFD(left_result, right_result)"),
        s_lit("FDEC(kinds, octets, right_result)): EQFD(left_result, fd_bad())"), s_lit("2")),
      s_lit("a reading that comes to fd_ok does not come to fd_bad"))
  in emit_leftovers(s_lit("lemma-"), s_lit(""), s_lit("is no fixture of a spec")) end
end
