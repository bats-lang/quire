(* vacuity: the fixtures that show a flagged context is not contradictory, solver_fixtures vacuity of quire#840 and #841.

   lints/proofs_audit flags the places where the solver's context can get contradictory, and every flagged place has a
   verdict (tests/static/proofs_audit_verdicts.txt) naming the fixtures written here. A fixture is the proof that contains
   the flagged place, with what it uses, copied from the text of the module or of the locked package, and one change that
   makes a claim false inside the flagged context. A context that is contradictory proves any claim, so the solver would
   accept the change; it must reject it, and reject/<fixture>.expect says where. The same text without the change is
   accept/<fixture>.dats, the control.

   Two kinds of change (patsopt reports the first unsolved constraint of a file, so a change has to be the first claim
   that is false):
     probe      `prval _ : [t == t + 1] void = ()` put in the flagged branch, t a term of the flagged line that holds a
                division: the facts of the division and the branch's hypotheses are in the context of that claim
     statement  the proof's own result, one index plus one, for a proof whose body is only the flagged lines: the first
                claim that is then false is the last one, which has every division of the body in it
     context    the flagged lines of a function that has no copy (an `implement`), as a `prfn` with the function's own
                variables and guards and the type of its result, plus one in an index *)

#include "share/atspre_staload.hats"

staload "text.sats"
staload "emit.sats"
staload "sources.sats"

fn arith (): Int = s_lit("arith:src/lib.bats")

fn probe (term: Int): Int = s_cat5(s_lit("prval _ : ["), term, s_lit(" == "), term, s_lit(" + 1] void = ()"))

fn wrap (term: Int, expression: Int): Int =
  s_cat4(s_lit("(let "), probe(term), s_lit(" in "), s_cat2(expression, s_lit(" end)")))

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

fn build (module: Int, roots: Int, changes: Int, why: Int, false_variant: bool): Int = let
  val blocks = roots_go(64, module, roots, 0 - 1)
in
  if blocks < 0 then let val () = fatal("a root is not in its module") in 0 end
  else let
    val kind = (if false_variant then s_lit("Change") else s_lit("Control, the same text unchanged")): Int
    val header = s_cat6(s_lit("(* "), module, s_lit(" "), s_join(s_lit(", "), roots), s_lit(", copied: see solver_fixtures vacuity.\n   "),
      s_cat4(kind, s_lit(": "), why, s_lit(" *)\n")))
    val body0 = fixture_body(blocks)
    val body = (if false_variant then change_go(64, body0, changes) else body0): Int
  in fixture_wrap(header, body) end
end

fn spec (fixture: Int, module: Int, roots: Int, changes: Int, why: Int): void = let
  val () = mark_push()
  val () = emit(0, fixture, build(module, roots, changes, why, false), s_lit("the sources"))
  val () = emit(1, fixture, build(module, roots, changes, why, true), s_lit("the sources"))
in mark_pop() end

(* A change that wraps an expression in a probe of a term, once *)
fn in_expression (term: Int, expression: Int): Int = l_of3(expression, wrap(term, expression), s_lit("1"))

fn crc (suffix: Int, root: Int, changes: Int, why: Int): void =
  spec(s_cat2(s_lit("vacuity-crc-"), suffix), s_lit("src/crc.bats"), l_of1(root), changes, why)

fn crc_specs (): void = let
  val xe = s_lit("xor_exists")
  val () = crc(s_lit("xor-exists-even-even"), xe, in_expression(s_lit("left/2 + right/2"), s_lit("xor_double(xor_exists\{left/2,right/2\}())")),
    s_lit("both numbers even, in xor_exists (src/crc.bats:333)"))
  val () = crc(s_lit("xor-exists-even-odd"), xe, in_expression(s_lit("left/2 + right/2"), s_lit("XOR_01(xor_exists\{left/2,right/2\}())")),
    s_lit("left even and right odd, in xor_exists (src/crc.bats:334)"))
  val () = crc(s_lit("xor-exists-odd-even"), xe, in_expression(s_lit("left/2 + right/2"), s_lit("XOR_10(xor_exists\{left/2,right/2\}())")),
    s_lit("left odd and right even, in xor_exists (src/crc.bats:336)"))
  val () = crc(s_lit("xor-exists-odd-odd"), xe, in_expression(s_lit("left/2 + right/2"), s_lit("XOR_11(xor_exists\{left/2,right/2\}())")),
    s_lit("both numbers odd, in xor_exists (src/crc.bats:337)"))
  val s1 = s_lit("step1_exists")
  val () = crc(s_lit("step1-exists-low-even"), s1,
    in_expression(s_lit("high/2 + low/2"), s_lit("STEP1_even\{high/2, high - 2*(high/2), low/2\}()")),
    s_lit("an even low half, in step1_exists (src/crc.bats:347)"))
  val () = crc(s_lit("step1-exists-low-odd-xor"), s1,
    l_of3(s_lit("prval [low_xored:int] low_proof"), s_cat2(probe(s_lit("low/2")), s_lit("\n    prval [low_xored:int] low_proof")), s_lit("1")),
    s_lit("an odd low half, before the xor of the low half, in step1_exists (src/crc.bats:351)"))
  val () = crc(s_lit("step1-exists-low-odd-result"), s1,
    in_expression(s_lit("high/2 + low/2"), s_lit("STEP1_odd\{high/2, high - 2*(high/2), low/2, high_xored, low_xored\}(high_proof, low_proof)")),
    s_lit("an odd low half, at the result, in step1_exists (src/crc.bats:353)"))
  val s2 = s_lit("shift2")
  val () = crc(s_lit("shift2-first"), s2, in_expression(s_lit("r/2"), s_lit("STEP1_even\{2*h + r/2, r - 2*(r/2), 2*l\}()")),
    s_lit("the first step of shift2 (src/crc.bats:380)"))
  val () = crc(s_lit("shift2-second"), s2, in_expression(s_lit("r/2"), s_lit("STEP1_even\{h, r/2, l + 16384*(r - 2*(r/2))\}()")),
    s_lit("the second step of shift2 (src/crc.bats:381)"))
  val s4 = s_lit("shift4")
  val () = crc(s_lit("shift4-first"), s4, in_expression(s_lit("r/4"), s_lit("shift2\{4*h + r/4, r - 4*(r/4), 4*l\}()")),
    s_lit("the first half of shift4 (src/crc.bats:386)"))
  val () = crc(s_lit("shift4-second"), s4, in_expression(s_lit("r/4"), s_lit("shift2\{h, r/4, l + 4096*(r - 4*(r/4))\}()")),
    s_lit("the second half of shift4 (src/crc.bats:386)"))
  val s8 = s_lit("shift8")
  val () = crc(s_lit("shift8-first"), s8, in_expression(s_lit("r/16"), s_lit("shift4\{16*h + r/16, r - 16*(r/16), 16*l\}()")),
    s_lit("the first half of shift8 (src/crc.bats:391)"))
in crc(s_lit("shift8-second"), s8, in_expression(s_lit("r/16"), s_lit("shift4\{h, r/16, l + 256*(r - 16*(r/16))\}()")),
  s_lit("the second half of shift8 (src/crc.bats:391)")) end

fn dashed (name: Int): Int = s_replace(name, s_lit("_"), s_lit("-"))

(* the even case of go, in each of three lemmas of arith *)
fn xor_zero_spec (lemma: Int): void =
  spec(s_cat2(s_lit("vacuity-arith-"), dashed(lemma)), arith(), l_of1(lemma),
    in_expression(s_lit("a/2"), s_lit("xor_double(go\{a/2\}())")),
    s_cat3(s_lit("the even case of go, in "), lemma, s_lit(" (arith src/lib.bats)")))

fn xor_half_spec (branch: Int, lower: Int): void = let
  val old = s_cat3(s_lit("| "), branch, s_lit("(p1) => p1"))
  val new = s_cat3(s_lit("| "), branch, s_cat2(s_lit("(p1) => "), wrap(s_lit("a/2 + b/2 + c/2"), s_lit("p1"))))
in
  spec(s_cat2(s_lit("vacuity-arith-xor-half-"), lower), arith(), l_of1(s_lit("xor_half")), l_of3(old, new, s_lit("1")),
    s_cat3(s_lit("the "), branch, s_lit(" case of xor_half (arith src/lib.bats:220)")))
end

fn statement_spec (lemma: Int, old: Int, new: Int): void =
  spec(s_cat2(s_lit("vacuity-arith-"), dashed(lemma)), arith(), l_of1(lemma), l_of3(old, new, s_lit("1")),
    s_cat3(s_lit("the result of "), lemma, s_lit(" one more: its first and second steps are built with every division of the body (arith src/lib.bats)")))

fn arith_specs (): void = let
  val () = xor_zero_spec(s_lit("xor_zero_right"))
  val () = xor_zero_spec(s_lit("xor_zero_left"))
  val () = xor_zero_spec(s_lit("xor_self"))
  val () = xor_half_spec(s_lit("XOR_00"), s_lit("xor-00"))
  val () = xor_half_spec(s_lit("XOR_01"), s_lit("xor-01"))
  val () = xor_half_spec(s_lit("XOR_10"), s_lit("xor-10"))
  val () = xor_half_spec(s_lit("XOR_11"), s_lit("xor-11"))
  val () = statement_spec(s_lit("rotr_digits_2"), s_lit("ROTR(2, 4*a + r, 4*b + t, a + 16384*t, b + 16384*r)"), s_lit("ROTR(2, 4*a + r, 4*b + t, a + 16384*t + 1, b + 16384*r)"))
  val () = statement_spec(s_lit("rotr_digits_4"), s_lit("ROTR(4, 16*a + r, 16*b + t, a + 4096*t, b + 4096*r)"), s_lit("ROTR(4, 16*a + r, 16*b + t, a + 4096*t + 1, b + 4096*r)"))
  val () = statement_spec(s_lit("rotr_digits_8"), s_lit("ROTR(8, 256*a + r, 256*b + t, a + 256*t, b + 256*r)"), s_lit("ROTR(8, 256*a + r, 256*b + t, a + 256*t + 1, b + 256*r)"))
  val () = statement_spec(s_lit("rotr_by_16"), s_lit("ROTR(16, h, l, l, h)"), s_lit("ROTR(16, h, l, l, h + 1)"))
  val () = statement_spec(s_lit("shr_digits_2"), s_lit("SHR(2, 4*a + r, 4*b + t, a, b + 16384*r)"), s_lit("SHR(2, 4*a + r, 4*b + t, a, b + 16384*r + 1)"))
  val () = statement_spec(s_lit("shr_digits_4"), s_lit("SHR(4, 16*a + r, 16*b + t, a, b + 4096*r)"), s_lit("SHR(4, 16*a + r, 16*b + t, a, b + 4096*r + 1)"))
  val () = statement_spec(s_lit("shr_digits_8"), s_lit("SHR(8, 256*a + r, 256*b + t, a, b + 256*r)"), s_lit("SHR(8, 256*a + r, 256*b + t, a, b + 256*r + 1)"))
in statement_spec(s_lit("shr_by_16"), s_lit("SHR(16, h, l, 0, h)"), s_lit("SHR(16, h, l, 0, h + 1)")) end

(* The static content of rotr_step_<bits> or shr_step_<bits>: the lemma with the divisions by 2^bits, cast to the
   halves of the function, as a prfn (arith src/lib.bats) *)
fn step_context (kind: Int, upper: Int, bits: Int, span: Int, rest_span: Int, false_variant: bool): Int = let
  val sp = s_int(span)
  val rs = s_int(rest_span)
  val high_rotr = s_cat6(s_lit("h/"), sp, s_lit(" + "), rs, s_lit("*(l - "), s_cat4(sp, s_lit("*(l/"), sp, s_lit("))")))
  val high = (if s_eq_lit(kind, "rotr") then high_rotr else s_cat2(s_lit("h/"), sp)): Int
  val low0 = s_cat6(s_lit("l/"), sp, s_lit(" + "), rs, s_lit("*(h - "), s_cat4(sp, s_lit("*(h/"), sp, s_lit("))")))
  val low = (if false_variant then s_cat2(low0, s_lit(" + 1")) else low0): Int
  val bits_text = s_int(bits)
  val l1 = s_cat5(s_lit("prfn "), kind, s_lit("_step_"), bits_text, s_lit("_context \{h,l:nat | h < 65536; l < 65536\} ()\n  : "))
  val l2 = s_cat6(upper, s_lit("("), bits_text, s_lit(", h, l, "), high, s_lit(", "))
  val l3 = s_cat5(low, s_lit(") =\n  "), kind, s_lit("_cast("), kind)
  val l4 = s_cat6(s_lit("_digits_"), bits_text, s_lit("\{h/"), sp, s_lit(", l/"), sp)
  val l5 = s_cat6(s_lit(", h - "), sp, s_lit("*(h/"), sp, s_lit("), l - "), sp)
in s_cat6(l1, l2, l3, l4, l5, s_cat3(s_lit("*(l/"), sp, s_lit(")\}())\n"))) end

fn context_spec (kind: Int, upper: Int, bits: Int, span: Int, rest_span: Int): void = let
  val () = mark_push()
  val name = s_cat4(s_lit("vacuity-arith-"), kind, s_lit("-step-"), s_int(bits))
  val roots = l_of2(s_cat3(kind, s_lit("_digits_"), s_int(bits)), s_cat2(kind, s_lit("_cast")))
  val blocks = roots_go(64, arith(), roots, 0 - 1)
  val body = fixture_body(blocks)
  val ids = s_cat6(arith(), s_lit(" "), kind, s_lit("_digits_"), s_int(bits), s_cat3(s_lit(", "), kind, s_lit("_cast, copied: see solver_fixtures vacuity.\n   ")))
  val tail = s_cat6(s_lit(": the static content of "), kind, s_lit("_step_"), s_int(bits), s_lit(", which has no copy (arith src/lib.bats) *)\n"), s_lit(""))
  val accept_header = s_cat4(s_lit("(* "), ids, s_lit("Control, the same text unchanged"), tail)
  val reject_header = s_cat4(s_lit("(* "), ids, s_lit("Change: the second half of the result one more"), tail)
  val () = emit(0, name, s_cat3(fixture_wrap(accept_header, body), s_lit("\n"), step_context(kind, upper, bits, span, rest_span, false)), s_lit("the sources"))
  val () = emit(1, name, s_cat3(fixture_wrap(reject_header, body), s_lit("\n"), step_context(kind, upper, bits, span, rest_span, true)), s_lit("the sources"))
in mark_pop() end

fn contexts (): void = let
  val () = context_spec(s_lit("rotr"), s_lit("ROTR"), 1, 2, 32768)
  val () = context_spec(s_lit("rotr"), s_lit("ROTR"), 2, 4, 16384)
  val () = context_spec(s_lit("rotr"), s_lit("ROTR"), 4, 16, 4096)
  val () = context_spec(s_lit("rotr"), s_lit("ROTR"), 8, 256, 256)
  val () = context_spec(s_lit("shr"), s_lit("SHR"), 1, 2, 32768)
  val () = context_spec(s_lit("shr"), s_lit("SHR"), 2, 4, 16384)
  val () = context_spec(s_lit("shr"), s_lit("SHR"), 4, 16, 4096)
in context_spec(s_lit("shr"), s_lit("SHR"), 8, 256, 256) end

#pub fn gen_vacuity (): void

implement gen_vacuity () = let
  val () = world_load(emit_root(), modules_dir())
in
  if failed() then ()
  else let
    val () = crc_specs()
    val () = arith_specs()
    val () = contexts()
  in emit_leftovers(s_lit("vacuity-"), s_lit("vacuity-by-hand-"), s_lit("is no fixture of a spec")) end
end
