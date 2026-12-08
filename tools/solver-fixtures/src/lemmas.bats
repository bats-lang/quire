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

#use result as R

staload "text.sats"
staload "emit.sats"
staload "sources.sats"

fun roots_go {fuel:nat} .<fuel>. (fuel: int fuel, label: Int, names: ints, roots: ints): ints =
  if fuel <= 0 then let val () = list_vt_free<Int>(names) in roots end
  else
    (case+ names of
    | ~list_vt_nil() => roots
    | ~list_vt_cons(name, rest) => roots_go(fuel - 1, label, rest, list_vt_append<Int>(roots, named(name, label))))

(* The text of the fixture: the lemmas of the module with their closure, and the change when it is a false variant *)
fn build (name: Int, module: Int, lemmas: !ints, old: Int, new: Int, count: Int, why: Int, false_variant: bool): Int = let
  val label = text_concat3(text_literal("src/"), module, text_literal(".bats"))
  val roots = roots_go(64, label, list_vt_copy<Int>(lemmas), list_vt_nil())
in
  if list_vt_length<Int>(roots) = 0 then let
    val () = list_vt_free<Int>(roots)
    val () = fatal("a lemma is not in its module")
  in 0 end
  else let
    val kind = (if false_variant then text_literal("False variant")
      else text_concat3(text_literal("Control, the same text as reject/lemma-"), name, text_literal(".dats unchanged"))): Int
    val header = text_concat6(text_literal("(* quire "), label, text_literal(" "), text_join(text_literal(", "), list_vt_copy<Int>(lemmas)), text_literal(", copied: see solver_fixtures lemmas.\n   "),
      text_concat4(kind, (if false_variant then text_concat2(text_literal(": "), why) else text_literal("")), text_literal(" *)\n"), text_literal("")))
    val original = fixture_body(roots)
    val body = (if false_variant then replace_exactly(original, old, new, count) else original): Int
  in fixture_wrap(header, body) end
end

fn specification (name: Int, module: Int, lemmas: ints, old: Int, new: Int, count: Int, why: Int): void = let
  val () = mark_push()
  val fixture = text_concat2(text_literal("lemma-"), name)
  val () = emit(Accept(), fixture, build(name, module, lemmas, old, new, count, why, false), text_literal("the modules"))
  val () = emit(Reject(), fixture, build(name, module, lemmas, old, new, count, why, true), text_literal("the modules"))
  val () = list_vt_free<Int>(lemmas)
in mark_pop() end

fn one (name: Int): ints = list_vt_cons(name, list_vt_nil())

fn two (first: Int, second: Int): ints = list_vt_cons(first, list_vt_cons(second, list_vt_nil()))

#pub fn generate_lemmas (): void

implement generate_lemmas () = let
  val () = world_load(emit_root(), modules_directory())
in
  if failed() then ()
  else let
    val () = specification(text_literal("contradiction"), text_literal("bytes"), one(text_literal("contradiction")),
      text_literal("impossible < 0; impossible > 0} (): FALSEP()"), text_literal("impossible < 0} (): FALSEP()"), 1,
      text_literal("a FALSEP made at a value only below zero: the guard that makes it unbuildable is dropped"))
    val () = specification(text_literal("take-not-short"), text_literal("bytes"), two(text_literal("take_not_short"), text_literal("_take_not_short")),
      text_literal("SHORT(count, octets)): FALSEP()"), text_literal("SHORT(count + 1, octets)): FALSEP()"), 2,
      text_literal("octets short of count + 1 bytes can have count bytes to take"))
    val () = specification(text_literal("take-append"), text_literal("bytes"), two(text_literal("take_append"), text_literal("_take_append")),
      text_literal("LEN(taken, count))"), text_literal("LEN(taken, count + 1))"), 2,
      text_literal("what is taken is count long, not one more"))
    val () = specification(text_literal("append-assoc"), text_literal("bytes"), two(text_literal("append_assoc"), text_literal("_append_assoc")),
      text_literal("APPEND(first, second_third, all))"), text_literal("APPEND(second_third, first, all))"), 2,
      text_literal("first is not after second_third in all"))
    val () = specification(text_literal("append-assoc-rev"), text_literal("bytes"), two(text_literal("append_assoc_rev"), text_literal("_append_assoc_rev")),
      text_literal("APPEND(first, second, first_second), APPEND(first_second, third, all))"),
        text_literal("APPEND(second, first, first_second), APPEND(first_second, third, all))"), 2,
      text_literal("second is not after first in first_second"))
    val () = specification(text_literal("lenok-not-big"), text_literal("chunk"), one(text_literal("lenok_not_big")),
      text_literal("length_high >= 16}"), text_literal("length_high >= 15}"), 1,
      text_literal("a length with a third byte of 15 and no fourth is both small and big"))
    val () = specification(text_literal("known-not-notknown"), text_literal("schema"), two(text_literal("known_not_notknown"), text_literal("_known_not_notknown")),
      text_literal("left_fourth != right_fourth}"), text_literal("left_fourth != right_fourth || 0 == 0}"), 1,
      text_literal("two tags that TAGDIFF calls different can be equal"))
    val () = specification(text_literal("anc-not-crit"), text_literal("schema"), one(text_literal("anc_not_crit")),
      text_literal("97 <= first_letter"), text_literal("96 <= first_letter"), 1,
      text_literal("a tag with the first letter 96 is both ancillary and critical"))
    val () = specification(text_literal("loses-not-added"), text_literal("schema"), one(text_literal("_loses_not_added")),
      text_literal("needed: LOSES(m_added())"), text_literal("needed: LOSES(m_opt())"), 1,
      text_literal("an optional group can be lost"))
    val () = specification(text_literal("allgood-bad-false"), text_literal("seq"), one(text_literal("allgood_bad_false")),
      text_literal("ALLGOOD(chunk_count, pbad(tag, chunks))"), text_literal("ALLGOOD(chunk_count, pgood(tag, tag, chunks))"), 1,
      text_literal("a list that begins with a good chunk is all good"))
    val () = specification(text_literal("falsep-eqfd"), text_literal("fields"), one(text_literal("falsep_eqfd")),
      text_literal("impossible < 0; impossible > 0}"), text_literal("impossible < 2; impossible > 0}"), 1,
      text_literal("a FALSEP that can be built (guard shifted past zero) does not give any two results equal"))
    val () = specification(text_literal("fdec-functional"), text_literal("fields"), two(text_literal("fdec_functional"), text_literal("_fdec_functional")),
      text_literal("FDEC(kinds, octets, right_result)): EQFD(left_result, right_result)"),
        text_literal("FDEC(kinds, octets, right_result)): EQFD(left_result, fd_bad())"), 2,
      text_literal("a reading that comes to fd_ok does not come to fd_bad"))
  in emit_leftovers(text_literal("lemma-"), text_literal(""), text_literal("is no fixture of a spec")) end
end
