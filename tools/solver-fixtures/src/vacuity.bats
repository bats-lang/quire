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

#use result as R

staload "text.sats"
staload "emit.sats"
staload "sources.sats"

fn arith (): Int = text_literal("arith:src/lib.bats")

fn probe (term: Int): Int = text_concat5(text_literal("prval _ : ["), term, text_literal(" == "), term, text_literal(" + 1] void = ()"))

fn wrap (term: Int, expression: Int): Int =
  text_concat4(text_literal("(let "), probe(term), text_literal(" in "), text_concat2(expression, text_literal(" end)")))

fun roots_go {fuel:nat} .<fuel>. (fuel: int fuel, label: Int, names: ints, roots: ints): ints =
  if fuel <= 0 then let val () = list_vt_free<Int>(names) in roots end
  else
    (case+ names of
    | ~list_vt_nil() => roots
    | ~list_vt_cons(name, rest) => roots_go(fuel - 1, label, rest, list_vt_append<Int>(roots, named(name, label))))

fn one (name: Int): ints = list_vt_cons(name, list_vt_nil())

fn two (first: Int, second: Int): ints = list_vt_cons(first, list_vt_cons(second, list_vt_nil()))

(* The text of the fixture: the roots of the module with their closure, and the change, once, when it is a false variant *)
fn build (module: Int, roots: !ints, change: @(Int, Int), why: Int, false_variant: bool): Int = let
  val blocks = roots_go(64, module, list_vt_copy<Int>(roots), list_vt_nil())
in
  if list_vt_length<Int>(blocks) = 0 then let
    val () = list_vt_free<Int>(blocks)
    val () = fatal("a root is not in its module")
  in 0 end
  else let
    val kind = (if false_variant then text_literal("Change") else text_literal("Control, the same text unchanged")): Int
    val header = text_concat6(text_literal("(* "), module, text_literal(" "), text_join(text_literal(", "), list_vt_copy<Int>(roots)), text_literal(", copied: see solver_fixtures vacuity.\n   "),
      text_concat4(kind, text_literal(": "), why, text_literal(" *)\n")))
    val original = fixture_body(blocks)
    val @(old, new) = change
    val body = (if false_variant then replace_exactly(original, old, new, 1) else original): Int
  in fixture_wrap(header, body) end
end

fn specification (fixture: Int, module: Int, roots: ints, change: @(Int, Int), why: Int): void = let
  val () = mark_push()
  val () = emit(Accept(), fixture, build(module, roots, change, why, false), text_literal("the sources"))
  val () = emit(Reject(), fixture, build(module, roots, change, why, true), text_literal("the sources"))
  val () = list_vt_free<Int>(roots)
in mark_pop() end

(* A change that wraps an expression in a probe of a term, once *)
fn in_expression (term: Int, expression: Int): @(Int, Int) = @(expression, wrap(term, expression))

fn crc (suffix: Int, root: Int, change: @(Int, Int), why: Int): void =
  specification(text_concat2(text_literal("vacuity-crc-"), suffix), text_literal("src/crc.bats"), one(root), change, why)

fn crc_specifications (): void = let
  val xor_exists_root = text_literal("xor_exists")
  val () = crc(text_literal("xor-exists-even-even"), xor_exists_root, in_expression(text_literal("left/2 + right/2"), text_literal("xor_double(xor_exists\{left/2,right/2\}())")),
    text_literal("both numbers even, in xor_exists (src/crc.bats:333)"))
  val () = crc(text_literal("xor-exists-even-odd"), xor_exists_root, in_expression(text_literal("left/2 + right/2"), text_literal("XOR_01(xor_exists\{left/2,right/2\}())")),
    text_literal("left even and right odd, in xor_exists (src/crc.bats:334)"))
  val () = crc(text_literal("xor-exists-odd-even"), xor_exists_root, in_expression(text_literal("left/2 + right/2"), text_literal("XOR_10(xor_exists\{left/2,right/2\}())")),
    text_literal("left odd and right even, in xor_exists (src/crc.bats:336)"))
  val () = crc(text_literal("xor-exists-odd-odd"), xor_exists_root, in_expression(text_literal("left/2 + right/2"), text_literal("XOR_11(xor_exists\{left/2,right/2\}())")),
    text_literal("both numbers odd, in xor_exists (src/crc.bats:337)"))
  val step1_root = text_literal("step1_exists")
  val () = crc(text_literal("step1-exists-low-even"), step1_root,
    in_expression(text_literal("high/2 + low/2"), text_literal("STEP1_even\{high/2, high - 2*(high/2), low/2\}()")),
    text_literal("an even low half, in step1_exists (src/crc.bats:347)"))
  val () = crc(text_literal("step1-exists-low-odd-xor"), step1_root,
    @(text_literal("prval [low_xored:int] low_proof"), text_concat2(probe(text_literal("low/2")), text_literal("\n    prval [low_xored:int] low_proof"))),
    text_literal("an odd low half, before the xor of the low half, in step1_exists (src/crc.bats:351)"))
  val () = crc(text_literal("step1-exists-low-odd-result"), step1_root,
    in_expression(text_literal("high/2 + low/2"), text_literal("STEP1_odd\{high/2, high - 2*(high/2), low/2, high_xored, low_xored\}(high_proof, low_proof)")),
    text_literal("an odd low half, at the result, in step1_exists (src/crc.bats:353)"))
  val shift2_root = text_literal("shift2")
  val () = crc(text_literal("shift2-first"), shift2_root, in_expression(text_literal("r/2"), text_literal("STEP1_even\{2*h + r/2, r - 2*(r/2), 2*l\}()")),
    text_literal("the first step of shift2 (src/crc.bats:380)"))
  val () = crc(text_literal("shift2-second"), shift2_root, in_expression(text_literal("r/2"), text_literal("STEP1_even\{h, r/2, l + 16384*(r - 2*(r/2))\}()")),
    text_literal("the second step of shift2 (src/crc.bats:381)"))
  val shift4_root = text_literal("shift4")
  val () = crc(text_literal("shift4-first"), shift4_root, in_expression(text_literal("r/4"), text_literal("shift2\{4*h + r/4, r - 4*(r/4), 4*l\}()")),
    text_literal("the first half of shift4 (src/crc.bats:386)"))
  val () = crc(text_literal("shift4-second"), shift4_root, in_expression(text_literal("r/4"), text_literal("shift2\{h, r/4, l + 4096*(r - 4*(r/4))\}()")),
    text_literal("the second half of shift4 (src/crc.bats:386)"))
  val shift8_root = text_literal("shift8")
  val () = crc(text_literal("shift8-first"), shift8_root, in_expression(text_literal("r/16"), text_literal("shift4\{16*h + r/16, r - 16*(r/16), 16*l\}()")),
    text_literal("the first half of shift8 (src/crc.bats:391)"))
in crc(text_literal("shift8-second"), shift8_root, in_expression(text_literal("r/16"), text_literal("shift4\{h, r/16, l + 256*(r - 16*(r/16))\}()")),
  text_literal("the second half of shift8 (src/crc.bats:391)")) end

fn dashed (name: Int): Int = text_replace(name, text_literal("_"), text_literal("-"))

(* the even case of go, in each of three lemmas of arith *)
fn xor_zero_specification (lemma: Int): void =
  specification(text_concat2(text_literal("vacuity-arith-"), dashed(lemma)), arith(), one(lemma),
    in_expression(text_literal("a/2"), text_literal("xor_double(go\{a/2\}())")),
    text_concat3(text_literal("the even case of go, in "), lemma, text_literal(" (arith src/lib.bats)")))

fn xor_half_specification (branch: Int, lower: Int): void = let
  val old = text_concat3(text_literal("| "), branch, text_literal("(p1) => p1"))
  val new = text_concat3(text_literal("| "), branch, text_concat2(text_literal("(p1) => "), wrap(text_literal("a/2 + b/2 + c/2"), text_literal("p1"))))
in
  specification(text_concat2(text_literal("vacuity-arith-xor-half-"), lower), arith(), one(text_literal("xor_half")), @(old, new),
    text_concat3(text_literal("the "), branch, text_literal(" case of xor_half (arith src/lib.bats:220)")))
end

fn statement_specification (lemma: Int, old: Int, new: Int): void =
  specification(text_concat2(text_literal("vacuity-arith-"), dashed(lemma)), arith(), one(lemma), @(old, new),
    text_concat3(text_literal("the result of "), lemma, text_literal(" one more: its first and second steps are built with every division of the body (arith src/lib.bats)")))

fn arithmetic_specifications (): void = let
  val () = xor_zero_specification(text_literal("xor_zero_right"))
  val () = xor_zero_specification(text_literal("xor_zero_left"))
  val () = xor_zero_specification(text_literal("xor_self"))
  val () = xor_half_specification(text_literal("XOR_00"), text_literal("xor-00"))
  val () = xor_half_specification(text_literal("XOR_01"), text_literal("xor-01"))
  val () = xor_half_specification(text_literal("XOR_10"), text_literal("xor-10"))
  val () = xor_half_specification(text_literal("XOR_11"), text_literal("xor-11"))
  val () = statement_specification(text_literal("rotr_digits_2"), text_literal("ROTR(2, 4*a + r, 4*b + t, a + 16384*t, b + 16384*r)"), text_literal("ROTR(2, 4*a + r, 4*b + t, a + 16384*t + 1, b + 16384*r)"))
  val () = statement_specification(text_literal("rotr_digits_4"), text_literal("ROTR(4, 16*a + r, 16*b + t, a + 4096*t, b + 4096*r)"), text_literal("ROTR(4, 16*a + r, 16*b + t, a + 4096*t + 1, b + 4096*r)"))
  val () = statement_specification(text_literal("rotr_digits_8"), text_literal("ROTR(8, 256*a + r, 256*b + t, a + 256*t, b + 256*r)"), text_literal("ROTR(8, 256*a + r, 256*b + t, a + 256*t + 1, b + 256*r)"))
  val () = statement_specification(text_literal("rotr_by_16"), text_literal("ROTR(16, h, l, l, h)"), text_literal("ROTR(16, h, l, l, h + 1)"))
  val () = statement_specification(text_literal("shr_digits_2"), text_literal("SHR(2, 4*a + r, 4*b + t, a, b + 16384*r)"), text_literal("SHR(2, 4*a + r, 4*b + t, a, b + 16384*r + 1)"))
  val () = statement_specification(text_literal("shr_digits_4"), text_literal("SHR(4, 16*a + r, 16*b + t, a, b + 4096*r)"), text_literal("SHR(4, 16*a + r, 16*b + t, a, b + 4096*r + 1)"))
  val () = statement_specification(text_literal("shr_digits_8"), text_literal("SHR(8, 256*a + r, 256*b + t, a, b + 256*r)"), text_literal("SHR(8, 256*a + r, 256*b + t, a, b + 256*r + 1)"))
in statement_specification(text_literal("shr_by_16"), text_literal("SHR(16, h, l, 0, h)"), text_literal("SHR(16, h, l, 0, h + 1)")) end

(* The static content of rotr_step_<bits> or shr_step_<bits>: the lemma with the divisions by 2^bits, cast to the
   halves of the function, as a prfn (arith src/lib.bats) *)
fn step_context (kind: Int, upper: Int, bits: Int, span: Int, rest_span: Int, false_variant: bool): Int = let
  val span_text = text_of_int(span)
  val rest_text = text_of_int(rest_span)
  val high_rotr = text_concat6(text_literal("h/"), span_text, text_literal(" + "), rest_text, text_literal("*(l - "), text_concat4(span_text, text_literal("*(l/"), span_text, text_literal("))")))
  val high = (if text_eq_literal(kind, "rotr") then high_rotr else text_concat2(text_literal("h/"), span_text)): Int
  val low_plain = text_concat6(text_literal("l/"), span_text, text_literal(" + "), rest_text, text_literal("*(h - "), text_concat4(span_text, text_literal("*(h/"), span_text, text_literal("))")))
  val low = (if false_variant then text_concat2(low_plain, text_literal(" + 1")) else low_plain): Int
  val bits_text = text_of_int(bits)
  val line_head = text_concat5(text_literal("prfn "), kind, text_literal("_step_"), bits_text, text_literal("_context \{h,l:nat | h < 65536; l < 65536\} ()\n  : "))
  val line_high = text_concat6(upper, text_literal("("), bits_text, text_literal(", h, l, "), high, text_literal(", "))
  val line_low = text_concat5(low, text_literal(") =\n  "), kind, text_literal("_cast("), kind)
  val line_digits = text_concat6(text_literal("_digits_"), bits_text, text_literal("\{h/"), span_text, text_literal(", l/"), span_text)
  val line_rest = text_concat6(text_literal(", h - "), span_text, text_literal("*(h/"), span_text, text_literal("), l - "), span_text)
in text_concat6(line_head, line_high, line_low, line_digits, line_rest, text_concat3(text_literal("*(l/"), span_text, text_literal(")\}())\n"))) end

fn context_specification (kind: Int, upper: Int, bits: Int, span: Int, rest_span: Int): void = let
  val () = mark_push()
  val name = text_concat4(text_literal("vacuity-arith-"), kind, text_literal("-step-"), text_of_int(bits))
  val roots = two(text_concat3(kind, text_literal("_digits_"), text_of_int(bits)), text_concat2(kind, text_literal("_cast")))
  val blocks = roots_go(64, arith(), roots, list_vt_nil())
  val body = fixture_body(blocks)
  val identifiers = text_concat6(arith(), text_literal(" "), kind, text_literal("_digits_"), text_of_int(bits), text_concat3(text_literal(", "), kind, text_literal("_cast, copied: see solver_fixtures vacuity.\n   ")))
  val tail = text_concat6(text_literal(": the static content of "), kind, text_literal("_step_"), text_of_int(bits), text_literal(", which has no copy (arith src/lib.bats) *)\n"), text_literal(""))
  val accept_header = text_concat4(text_literal("(* "), identifiers, text_literal("Control, the same text unchanged"), tail)
  val reject_header = text_concat4(text_literal("(* "), identifiers, text_literal("Change: the second half of the result one more"), tail)
  val () = emit(Accept(), name, text_concat3(fixture_wrap(accept_header, body), text_literal("\n"), step_context(kind, upper, bits, span, rest_span, false)), text_literal("the sources"))
  val () = emit(Reject(), name, text_concat3(fixture_wrap(reject_header, body), text_literal("\n"), step_context(kind, upper, bits, span, rest_span, true)), text_literal("the sources"))
in mark_pop() end

fn contexts (): void = let
  val () = context_specification(text_literal("rotr"), text_literal("ROTR"), 1, 2, 32768)
  val () = context_specification(text_literal("rotr"), text_literal("ROTR"), 2, 4, 16384)
  val () = context_specification(text_literal("rotr"), text_literal("ROTR"), 4, 16, 4096)
  val () = context_specification(text_literal("rotr"), text_literal("ROTR"), 8, 256, 256)
  val () = context_specification(text_literal("shr"), text_literal("SHR"), 1, 2, 32768)
  val () = context_specification(text_literal("shr"), text_literal("SHR"), 2, 4, 16384)
  val () = context_specification(text_literal("shr"), text_literal("SHR"), 4, 16, 4096)
in context_specification(text_literal("shr"), text_literal("SHR"), 8, 256, 256) end

#pub fn generate_vacuity (): void

implement generate_vacuity () = let
  val () = world_load(emit_root(), modules_directory())
in
  if failed() then ()
  else let
    val () = crc_specifications()
    val () = arithmetic_specifications()
    val () = contexts()
  in emit_leftovers(text_literal("vacuity-"), text_literal("vacuity-by-hand-"), text_literal("is no fixture of a spec")) end
end
