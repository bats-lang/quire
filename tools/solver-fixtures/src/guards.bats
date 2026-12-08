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

#use result as R

staload "text.sats"
staload "emit.sats"
staload "sources.sats"

fn is_open (byte: Int): bool = byte = 40 || byte = 123 || byte = 91

fn is_close (byte: Int): bool = byte = 41 || byte = 125 || byte = 93

(* The index after the group that opens at start, or none when it is not closed *)
fun balanced_go {fuel:nat} .<fuel>. (fuel: int fuel, text: Int, len: Int, i: Int, depth: Int): $R.option(Int) =
  if fuel <= 0 then $R.none()
  else if i >= len then $R.none()
  else let
    val byte = at(text, i)
  in
    if is_open(byte) then balanced_go(fuel - 1, text, len, i + 1, depth + 1)
    else if is_close(byte) then
      (if depth - 1 = 0 then $R.some(i + 1) else balanced_go(fuel - 1, text, len, i + 1, depth - 1))
    else balanced_go(fuel - 1, text, len, i + 1, depth)
  end

fn balanced (text: Int, start: Int): Int =
  (case+ balanced_go(1048576, text, text_length(text), start, 0) of
  | ~$R.none() => let val () = fatal("a group is not closed") in text_length(text) end
  | ~$R.some(stop) => stop)

(* The pieces of text at the separator outside any bracket (a doubled separator is not one), in reverse *)
fun split_go {fuel:nat} .<fuel>. (fuel: int fuel, text: Int, len: Int, i: Int, depth: Int, from: Int, separator: Int, pieces: ints): ints =
  if fuel <= 0 then pieces
  else if i >= len then list_vt_cons(text_sub(text, from, len), pieces)
  else let
    val byte = at(text, i)
    val depth_after = (if is_open(byte) then depth + 1 else if is_close(byte) then depth - 1 else depth): Int
    val doubled = (byte = separator && (at(text, i + 1) = separator || (i > 0 && at(text, i - 1) = separator))): bool
  in
    if byte = separator && depth_after = 0 && ~doubled then split_go(fuel - 1, text, len, i + 1, depth_after, i + 1, separator, list_vt_cons(text_sub(text, from, i), pieces))
    else split_go(fuel - 1, text, len, i + 1, depth_after, from, separator, pieces)
  end

fn split_top (text: Int, separator: Int): ints = list_vt_reverse<Int>(split_go(1048576, text, text_length(text), 0, 0, 0, separator, list_vt_nil()))

(* The trimmed pieces that are not empty, in reverse *)
fun nonempty_go {fuel:nat} .<fuel>. (fuel: int fuel, parts: ints, kept: ints): ints =
  if fuel <= 0 then let val () = list_vt_free<Int>(parts) in kept end
  else
    (case+ parts of
    | ~list_vt_nil() => kept
    | ~list_vt_cons(part, rest) => let
        val piece = text_trim(part)
      in nonempty_go(fuel - 1, rest, (if text_length(piece) > 0 then list_vt_cons(piece, kept) else kept): ints) end)

fn pieces (text: Int, separator: Int): ints = list_vt_reverse<Int>(nonempty_go(262144, split_top(text, separator), list_vt_nil()))

(* The parts without the first *)
fn after_first (parts: ints): ints =
  (case+ parts of
  | ~list_vt_nil() => list_vt_nil()
  | ~list_vt_cons(_, rest) => rest)

(* ------------------------------------------------------------------ *)
(* The constructors of a family block *)

fun skip_space {fuel:nat} .<fuel>. (fuel: int fuel, text: Int, i: Int): Int =
  if fuel <= 0 then i
  else if i >= text_length(text) then i
  else if is_space(at(text, i)) then skip_space(fuel - 1, text, i + 1)
  else i

fun word_run {fuel:nat} .<fuel>. (fuel: int fuel, text: Int, i: Int): Int =
  if fuel <= 0 then i
  else if is_word(at(text, i)) then word_run(fuel - 1, text, i + 1)
  else i

fun identifier_run {fuel:nat} .<fuel>. (fuel: int fuel, text: Int, i: Int): Int =
  if fuel <= 0 then i
  else if is_word(at(text, i)) || at(text, i) = 39 then identifier_run(fuel - 1, text, i + 1)
  else i

(* The keyword at i followed by at least one space: the position after the spaces *)
fn word_then_space {n:nat} (text: Int, i: Int, literal: string n): $R.option(Int) =
  if ~(text_starts_literal(text, i, literal)) then $R.none()
  else let
    val after = i + literal_size(literal)
  in if is_space(at(text, after)) then $R.some(skip_space(1048576, text, after)) else $R.none() end

(* The position after `and\s+` when a line of a family continues with `and NAME(` there *)
fn and_at (text: Int, position: Int): $R.option(Int) =
  if ~(position = 0 || at(text, position - 1) = 10) then $R.none()
  else
    (case+ word_then_space(text, position, "and") of
    | ~$R.none() => $R.none()
    | ~$R.some(after_and) => let
        val word_stop = word_run(1048576, text, after_and)
      in
        if word_stop = after_and then $R.none()
        else if at(text, skip_space(1048576, text, word_stop)) = 40 then $R.some(after_and)
        else $R.none()
      end)

(* The sections of a family block, in reverse: the text split before each `and NAME(` line, the `and ` itself dropped *)
fun sections_go {fuel:nat} .<fuel>. (fuel: int fuel, text: Int, len: Int, position: Int, from: Int, sections: ints): ints =
  if fuel <= 0 then sections
  else if position >= len then list_vt_cons(text_sub(text, from, len), sections)
  else
    (case+ and_at(text, position) of
    | ~$R.none() => sections_go(fuel - 1, text, len, position + 1, from, sections)
    | ~$R.some(after_and) => sections_go(fuel - 1, text, len, after_and, after_and, list_vt_cons(text_sub(text, from, position), sections)))

(* A position and whether the keyword was found there; the position is otherwise the one given *)
fn position_or (found: $R.option(Int), otherwise: Int): @(Int, bool) =
  (case+ found of
  | ~$R.none() => @(otherwise, false)
  | ~$R.some(position) => @(position, true))

(* The head of a section, `[#pub ][family ]NAME[(arguments)] =`: the end of it after the `=`, and the name *)
fn section_head (text: Int, first: bool): $R.option(@(Int, Int)) = let
  val first_char = skip_space(1048576, text, 0)
  val @(after_pub, _) = position_or(word_then_space(text, first_char, "#pub"), first_char)
  val @(name_start, has_keyword) = position_or(word_then_space(text, after_pub, "dataprop"), after_pub)
in
  if first && ~has_keyword then $R.none()
  else let
    val word_stop = word_run(1048576, text, name_start)
  in
    if word_stop = name_start then $R.none()
    else let
      val after_name = skip_space(1048576, text, word_stop)
      val args_end =
        (if at(text, after_name) = 40 then
          (case+ text_find_literal(text, ")", after_name) of
          | ~$R.none() => $R.none()
          | ~$R.some(close) => $R.some(close + 1))
        else $R.some(after_name)): $R.option(Int)
    in
      (case+ args_end of
      | ~$R.none() => $R.none()
      | ~$R.some(after_args) => let
          val equals = skip_space(1048576, text, after_args)
        in
          if at(text, equals) = 61 then $R.some(@(equals + 1, text_sub(text, name_start, word_stop))) else $R.none()
        end)
    end
  end
end

(* A group `{variables | atoms}` of a constructor is the text of it, brackets included *)
fun groups_go {fuel:nat} .<fuel>. (fuel: int fuel, text: Int, i: Int, groups: ints): @(Int, ints) =
  if fuel <= 0 then @(i, groups)
  else if at(text, i) = 123 || at(text, i) = 91 then let
    val stop = balanced(text, i)
  in groups_go(fuel - 1, text, skip_space(1048576, text, stop), list_vt_cons(text_sub(text, i, stop), groups)) end
  else @(i, groups)

fn group_inner (group: Int): Int = text_sub(group, 1, text_length(group) - 1)

fn group_closing (group: Int): Int = at(group, text_length(group) - 1)

(* The variables of a group with the opening character, and its atoms (none when there is no `|`) *)
fn group_parts (group: Int): @(Int, ints) =
  (case+ split_top(group_inner(group), 124) of
  | ~list_vt_nil() => @(text_sub(group, 0, 1), list_vt_nil())
  | ~list_vt_cons(variables, rest) =>
    (case+ rest of
    | ~list_vt_nil() => @(text_concat2(text_sub(group, 0, 1), text_trim(variables)), list_vt_nil())
    | ~list_vt_cons(atoms, extra) => let
        val () = list_vt_free<Int>(extra)
      in @(text_concat2(text_sub(group, 0, 1), text_trim(variables)), pieces(atoms, 59)) end))

fn group_variables (group: Int): Int = let
  val @(variables, atoms) = group_parts(group)
  val () = list_vt_free<Int>(atoms)
in variables end

fn group_atoms (group: Int): ints = let
  val @(_, atoms) = group_parts(group)
in atoms end

(* One constructor, from its text after the `|`: the family, the name, the text, the indices and what follows them *)
typedef constructor = @(Int, Int, Int, Int, Int)

vtypedef constructor_list = [n:nat] list_vt(constructor, n)

(* The premises of a constructor, from what follows its indices *)
fn premises_of (rest: Int): ints =
  if text_starts_literal(rest, 0, "of") then let
    val listed = text_trim(text_sub(rest, 2, text_length(rest)))
  in
    if at(listed, 0) = 40 && balanced(listed, 0) = text_length(listed) then pieces(text_sub(listed, 1, text_length(listed) - 1), 44)
    else list_vt_cons(listed, list_vt_nil())
  end
  else list_vt_nil()

fn make_constructor (family: Int, piece: Int): $R.option(constructor) = let
  val text = text_trim(piece)
  val @(name_start, groups) = groups_go(64, text, 0, list_vt_nil())
  val () = list_vt_free<Int>(groups)
in
  if ~(is_start(at(text, name_start))) then let val () = fatal("a constructor has no name") in $R.none() end
  else let
    val name_end = identifier_run(1048576, text, name_start)
    val has_indices = (at(text, name_end) = 40): bool
    val indices_end = (if has_indices then balanced(text, name_end) else name_end + 2): Int
    val indices = (if has_indices then text_sub(text, name_end, indices_end) else text_literal("()")): Int
    val len = text_length(text)
    val after = (if indices_end >= len then text_literal("") else text_sub(text, indices_end, len)): Int
  in $R.some(@(family, text_sub(text, name_start, name_end), text, indices, text_trim(after))) end
end

fun cons_go {fuel:nat} .<fuel>. (fuel: int fuel, family: Int, parts: ints, made: constructor_list): constructor_list =
  if fuel <= 0 then let val () = list_vt_free<Int>(parts) in made end
  else
    (case+ parts of
    | ~list_vt_nil() => made
    | ~list_vt_cons(piece, rest) =>
      (case+ make_constructor(family, piece) of
      | ~$R.none() => cons_go(fuel - 1, family, rest, made)
      | ~$R.some(one) => cons_go(fuel - 1, family, rest, list_vt_cons(one, made))))

fun section_go {fuel:nat} .<fuel>. (fuel: int fuel, sections: ints, first: bool, made: constructor_list): constructor_list =
  if fuel <= 0 then let val () = list_vt_free<Int>(sections) in made end
  else
    (case+ sections of
    | ~list_vt_nil() => made
    | ~list_vt_cons(section, rest) =>
      (case+ section_head(section, first) of
      | ~$R.none() => let
          val () = list_vt_free<Int>(rest)
          val () = fatal("a dataprop section has no head")
        in made end
      | ~$R.some(head) => let
          val @(head_stop, family) = head
          val body = text_sub(section, head_stop, text_length(section))
          val here = list_vt_reverse<constructor>(cons_go(262144, family, after_first(split_top(body, 124)), list_vt_nil()))
        in section_go(fuel - 1, rest, false, list_vt_append<constructor>(made, here)) end))

(* The constructors of the block's text, in order *)
fn constructors_of (text: Int): constructor_list =
  section_go(64, list_vt_reverse<Int>(sections_go(1048576, text, text_length(text), 0, 0, list_vt_nil())), true, list_vt_nil())

fn constructor_family (made: constructor): Int = let
  val @(family, _, _, _, _) = made
in family end

fn constructor_name (made: constructor): Int = let
  val @(_, name, _, _, _) = made
in name end

fn constructor_indices (made: constructor): Int = let
  val @(_, _, _, indices, _) = made
in indices end

(* The groups of a constructor, in order *)
fn constructor_groups (made: constructor): ints = let
  val @(_, _, text, _, _) = made
  val @(_, groups) = groups_go(64, text, 0, list_vt_nil())
in list_vt_reverse<Int>(groups) end

fn constructor_premises (made: constructor): ints = let
  val @(_, _, _, _, rest) = made
in premises_of(rest) end

(* ------------------------------------------------------------------ *)
(* Shifting an atom by one: weaken, and the names of the fixtures: slug *)

(* The index of the operator in the atom outside any bracket (a `<` or `>` is not the start of `<=` or `>=`) *)
fun operator_go {n:nat} {fuel:nat} .<fuel>. (fuel: int fuel, atom: Int, literal: string n, len: int n, i: Int, depth: Int): $R.option(Int) =
  if fuel <= 0 then $R.none()
  else if i >= text_length(atom) then $R.none()
  else let
    val byte = at(atom, i)
  in
    if is_open(byte) then operator_go(fuel - 1, atom, literal, len, i + 1, depth + 1)
    else if is_close(byte) then operator_go(fuel - 1, atom, literal, len, i + 1, depth - 1)
    else if depth = 0 && text_starts_literal(atom, i, literal) then
      (if len = 1 && at(atom, i + 1) = 61 then operator_go(fuel - 1, atom, literal, len, i + 1, depth) else $R.some(i))
    else operator_go(fuel - 1, atom, literal, len, i + 1, depth)
  end

(* The atom shifted: `left <= (right) + amount` for the upper bounds and an equality, `(left) + amount > right` for the lower;
   none when the atom has no such operator *)
fn try_operator {n:nat} (atom: Int, literal: string n, amount: Int): $R.option(Int) =
  (case+ operator_go(1048576, atom, literal, literal_size(literal), 0, 0) of
  | ~$R.none() => $R.none()
  | ~$R.some(at_op) => let
      val left = text_trim(text_sub(atom, 0, at_op))
      val right = text_trim(text_sub(atom, at_op + literal_size(literal), text_length(atom)))
      val upper = (text_eq_literal(text_literal(literal), "<") || text_eq_literal(text_literal(literal), "<=") || text_eq_literal(text_literal(literal), "=="))
    in
      if upper then let
        val comparison = (if text_eq_literal(text_literal(literal), "==") then text_literal("<=") else text_literal(literal)): Int
      in $R.some(text_concat6(left, text_literal(" "), comparison, text_literal(" ("), right, text_concat2(text_literal(") + "), text_of_int(amount)))) end
      else $R.some(text_concat6(text_literal("("), left, text_literal(") + "), text_of_int(amount), text_literal(" "), text_concat3(text_literal(literal), text_literal(" "), right)))
    end)

fn has_literal {n:nat} (atom: Int, literal: string n): bool =
  (case+ text_find_literal(atom, literal, 0) of
  | ~$R.none() => false
  | ~$R.some(_) => true)

(* The atom shifted by the amount; none when it has no bound to shift (the operator is a `!=`, the atom has `||` or `&&`) *)
fn weaken (atom: Int, amount: Int): $R.option(Int) =
  if has_literal(atom, "||") || has_literal(atom, "&&") || has_literal(atom, "!=") then $R.none()
  else
    (case+ try_operator(atom, "<=", amount) of
    | ~$R.some(form) => $R.some(form)
    | ~$R.none() =>
      (case+ try_operator(atom, ">=", amount) of
      | ~$R.some(form) => $R.some(form)
      | ~$R.none() =>
        (case+ try_operator(atom, "==", amount) of
        | ~$R.some(form) => $R.some(form)
        | ~$R.none() =>
          (case+ try_operator(atom, "<", amount) of
          | ~$R.some(form) => $R.some(form)
          | ~$R.none() =>
            (case+ try_operator(atom, ">", amount) of
            | ~$R.some(form) => $R.some(form)
            | ~$R.none() => let val () = fatal("an atom has no comparison") in $R.none() end)))))

(* The atoms the shifted atom is, none when it is dropped, and its text *)
fn weaken_parts (atom: Int, amount: Int): @(ints, Int) =
  (case+ weaken(atom, amount) of
  | ~$R.none() => @(list_vt_nil(), text_literal("dropped"))
  | ~$R.some(form) => @(list_vt_cons(form, list_vt_nil()), form))

fn is_alphanumeric (byte: Int): bool = (byte >= 48 && byte <= 57) || (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122)

(* The alphanumeric runs of the text in lower case, joined by one `-`, none at the ends *)
fun slug_go {fuel:nat} .<fuel>. (fuel: int fuel, text: Int, i: Int, len: Int, cursor: Int, pending: bool, started: bool): Int =
  if fuel <= 0 then cursor
  else if i >= len then cursor
  else let
    val byte = at(text, i)
  in
    if is_alphanumeric(byte) then let
      val after_dash = (if pending && started then let val () = pool_set(cursor, 45) in cursor + 1 end else cursor): Int
      val () = pool_set(after_dash, (if byte >= 65 && byte <= 90 then byte + 32 else byte): Int)
    in slug_go(fuel - 1, text, i + 1, len, after_dash + 1, false, true) end
    else slug_go(fuel - 1, text, i + 1, len, cursor, true, started)
  end

fn slug (atom: Int): Int = let
  val with_le = text_replace(atom, text_literal("<="), text_literal(" le "))
  val with_ge = text_replace(with_le, text_literal(">="), text_literal(" ge "))
  val with_eq = text_replace(with_ge, text_literal("=="), text_literal(" eq "))
  val with_ne = text_replace(with_eq, text_literal("!="), text_literal(" ne "))
  val with_lt = text_replace(with_ne, text_literal("<"), text_literal(" lt "))
  val with_gt = text_replace(with_lt, text_literal(">"), text_literal(" gt "))
  val with_words = text_replace(text_replace(text_replace(text_replace(with_gt, text_literal("||"), text_literal(" or ")), text_literal("+"), text_literal(" plus ")), text_literal("*"), text_literal(" times ")),
    text_literal("-"), text_literal(" minus "))
  val start = pool_top()
  val cursor = slug_go(1048576, with_words, 0, text_length(with_words), start, false, false)
  val () = pool_trim(cursor)
in text_new(start, cursor - start) end

(* ------------------------------------------------------------------ *)
(* The fixtures *)

fn char_text (byte: Int): Int = let
  val start = pool_top()
  val () = pool_set(start, byte)
  val () = pool_trim(start + 1)
in text_new(start, 1) end

(* A group written with the given atoms: no `|` when there are none *)
fn group_with (variables: Int, atoms: ints, closing: Int): Int =
  if list_vt_length<Int>(atoms) = 0 then let
    val () = list_vt_free<Int>(atoms)
  in text_concat2(variables, char_text(closing)) end
  else text_concat3(variables, text_concat2(text_literal(" | "), text_join(text_literal("; "), atoms)), char_text(closing))

(* The atoms with the atom number atom_index replaced by the replacement: none or one atom *)
fun replaced_go {fuel:nat} .<fuel>. (fuel: int fuel, atoms: ints, i: Int, atom_index: Int, replacement: ints, kept: ints): ints =
  if fuel <= 0 then let
    val () = list_vt_free<Int>(atoms)
    val () = list_vt_free<Int>(replacement)
  in list_vt_reverse<Int>(kept) end
  else
    (case+ atoms of
    | ~list_vt_nil() => let val () = list_vt_free<Int>(replacement) in list_vt_reverse<Int>(kept) end
    | ~list_vt_cons(atom, rest) =>
      if i = atom_index then
        replaced_go(fuel - 1, rest, i + 1, atom_index, list_vt_nil(), list_vt_append<Int>(list_vt_reverse<Int>(replacement), kept))
      else replaced_go(fuel - 1, rest, i + 1, atom_index, replacement, list_vt_cons(atom, kept)))

(* The groups written, the atom of the group group_index replaced *)
fun shifted_go {fuel:nat} .<fuel>. (fuel: int fuel, groups: ints, current_group: Int, group_index: Int, atom_index: Int, replacement: ints, written: ints): Int =
  if fuel <= 0 then let
    val () = list_vt_free<Int>(groups)
    val () = list_vt_free<Int>(replacement)
  in text_concat_all(list_vt_reverse<Int>(written)) end
  else
    (case+ groups of
    | ~list_vt_nil() => let val () = list_vt_free<Int>(replacement) in text_concat_all(list_vt_reverse<Int>(written)) end
    | ~list_vt_cons(group, rest) =>
      if current_group = group_index then
        shifted_go(fuel - 1, rest, current_group + 1, group_index, atom_index, list_vt_nil(),
          list_vt_cons(group_with(group_variables(group), replaced_go(4096, group_atoms(group), 0, atom_index, replacement, list_vt_nil()), group_closing(group)), written))
      else
        shifted_go(fuel - 1, rest, current_group + 1, group_index, atom_index, replacement,
          list_vt_cons(group_with(group_variables(group), group_atoms(group), group_closing(group)), written)))

fun plain_go {fuel:nat} .<fuel>. (fuel: int fuel, groups: ints, written: ints): Int =
  if fuel <= 0 then let val () = list_vt_free<Int>(groups) in text_concat_all(list_vt_reverse<Int>(written)) end
  else
    (case+ groups of
    | ~list_vt_nil() => text_concat_all(list_vt_reverse<Int>(written))
    | ~list_vt_cons(group, rest) =>
      plain_go(fuel - 1, rest, list_vt_cons(group_with(group_variables(group), group_atoms(group), group_closing(group)), written)))

(* The braces of the group's variables: `{r,g,b}` of `{r,g,b:nat` *)
fun explicit_go {fuel:nat} .<fuel>. (fuel: int fuel, groups: ints, written: ints): Int =
  if fuel <= 0 then let val () = list_vt_free<Int>(groups) in text_concat_all(list_vt_reverse<Int>(written)) end
  else
    (case+ groups of
    | ~list_vt_nil() => text_concat_all(list_vt_reverse<Int>(written))
    | ~list_vt_cons(group, rest) => let
        val variables = group_variables(group)
        val after = text_sub(variables, 1, text_length(variables))
        val names = text_trim((case+ text_find_literal(after, ":", 0) of
          | ~$R.none() => after
          | ~$R.some(colon) => text_sub(after, 0, colon)))
      in explicit_go(fuel - 1, rest, list_vt_cons(text_concat3(text_literal("\{"), names, text_literal("\}")), written)) end)

fun arguments_go {fuel:nat} .<fuel>. (fuel: int fuel, premises: ints, i: Int, written: ints): Int =
  if fuel <= 0 then let val () = list_vt_free<Int>(premises) in text_join(text_literal(", "), list_vt_reverse<Int>(written)) end
  else
    (case+ premises of
    | ~list_vt_nil() => text_join(text_literal(", "), list_vt_reverse<Int>(written))
    | ~list_vt_cons(premise, rest) =>
      arguments_go(fuel - 1, rest, i + 1, list_vt_cons(text_concat4(text_literal("premise"), text_of_int(i), text_literal(": "), premise), written)))

fun names_go {fuel:nat} .<fuel>. (fuel: int fuel, count: Int, i: Int, written: ints): Int =
  if fuel <= 0 then text_join(text_literal(", "), list_vt_reverse<Int>(written))
  else if i > count then text_join(text_literal(", "), list_vt_reverse<Int>(written))
  else names_go(fuel - 1, count, i + 1, list_vt_cons(text_concat2(text_literal("premise"), text_of_int(i)), written))

fn premise_count (made: constructor): Int = let
  val premises = constructor_premises(made)
  val count = list_vt_length<Int>(premises)
  val () = list_vt_free<Int>(premises)
in count end

fn applied (made: constructor): Int =
  text_concat6(constructor_name(made), explicit_go(4096, constructor_groups(made), list_vt_nil()), text_literal("("), names_go(4096, premise_count(made), 1, list_vt_nil()), text_literal(")"), text_literal(""))

fn result_type (made: constructor): Int = text_concat2(constructor_family(made), constructor_indices(made))

fn is_covered (name: Int): bool = text_eq_literal(name, "FALSEP_mk")

fn shift_by (name: Int, atom: Int): Int =
  if text_eq_literal(name, "STEP1_odd") && text_eq_literal(atom, "2*low_half + 1 < 65536") then 2 else 1

(* Why an atom of a constructor is redundant (the others imply it), when it is *)
fn redundant (name: Int, atom: Int): $R.option(Int) =
  if text_eq_literal(name, "ENC_three") && text_eq_literal(atom, "0 <= high") then
    $R.some(text_literal("2048 <= point and point == 4096 * high + 64 * middle + low with middle, low <= 63 leave no high below 0"))
  else if text_eq_literal(name, "ENC_four") && text_eq_literal(atom, "0 <= top") then
    $R.some(text_literal("65536 <= point and point == 262144 * top + 4096 * high + 64 * middle + low with high, middle, low <= 63 leave no top below 0"))
  else $R.none()

fun count_seen {fuel:nat} .<fuel>. (fuel: int fuel, seen: ints, base: Int, count: Int): Int =
  if fuel <= 0 then let val () = list_vt_free<Int>(seen) in count end
  else
    (case+ seen of
    | ~list_vt_nil() => count
    | ~list_vt_cons(item, rest) => count_seen(fuel - 1, rest, base, (if text_eq(item, base) then count + 1 else count)))

fn dashed (text: Int): Int = text_replace(text, text_literal("_"), text_literal("-"))

(* One atom of one group: the probe, written to reject (to accept when the atom is redundant); the bases of the fixtures
   of the constructor so far are given and the one of this is added *)
fn probe (label: Int, body: Int, made: constructor, group_index: Int, atom_index: Int, atom: Int, seen: ints): ints = let
  val name = constructor_name(made)
  val slug_text = slug(atom)
  val base = text_concat4(text_literal("dataprop-guard-"), dashed(text_lower(name)), text_literal("-"), slug_text)
  val times = count_seen(4096, list_vt_copy<Int>(seen), base, 0)
  val fixture = (if times = 0 then base else text_concat3(base, text_literal("-"), text_of_int(times + 1))): Int
  val () = mark_push()
  val amount = shift_by(name, atom)
  val @(replacement, shifted_atom) = weaken_parts(atom, amount)
  val shifted = shifted_go(4096, constructor_groups(made), 0, group_index, atom_index, replacement, list_vt_nil())
  val probe_name = text_concat2(text_literal("probe_"), text_replace(slug_text, text_literal("-"), text_literal("_")))
  val arguments = arguments_go(4096, constructor_premises(made), 1, list_vt_nil())
  val text = text_concat6(text_literal("prfn "), probe_name, text_literal(" "), shifted, text_literal(" ("), text_concat6(arguments, text_literal("): "), result_type(made), text_literal(" = "), applied(made), text_literal("")))
  val head = text_concat6(text_literal("(* quire "), label, text_literal(" "), constructor_family(made), text_literal(", copied: see solver_fixtures guards.\n   "), text_literal(""))
  val @(directory, note) =
    (case+ redundant(name, atom) of
    | ~$R.some(why) =>
      @(Accept(), text_concat6(text_literal("Redundant guard atom `"), atom, text_literal("` of "), name, text_literal(": the others imply it ("),
        text_concat4(why, text_literal("), so the constructor is still made with it shifted to `"), shifted_atom, text_literal("` *)\n"))))
    | ~$R.none() =>
      @(Reject(), text_concat6(text_literal("False variant: the guard atom `"), atom, text_literal("` of "), name, text_literal(" shifted by "),
        text_concat5(text_of_int(amount), text_literal(": `"), shifted_atom, text_literal("` *)\n"), text_literal(""))))): @(fixture_dir, Int)
  val file = text_concat6(fixture_wrap(text_concat2(head, note), body), text_literal("\n"), dollar_strip(text), text_literal("\n"), text_literal(""), text_literal(""))
  val () = emit(directory, fixture, file, text_literal("the modules"))
  val () = mark_pop()
in list_vt_cons(base, seen) end

fun atom_loop {fuel:nat} .<fuel>. (fuel: int fuel, label: Int, body: Int, made: constructor, group_index: Int, atoms: ints, atom_index: Int, seen: ints): ints =
  if fuel <= 0 then let val () = list_vt_free<Int>(atoms) in seen end
  else
    (case+ atoms of
    | ~list_vt_nil() => seen
    | ~list_vt_cons(atom, rest) =>
      atom_loop(fuel - 1, label, body, made, group_index, rest, atom_index + 1, probe(label, body, made, group_index, atom_index, atom, seen)))

fun group_loop {fuel:nat} .<fuel>. (fuel: int fuel, label: Int, body: Int, made: constructor, groups: ints, group_index: Int, seen: ints): ints =
  if fuel <= 0 then let val () = list_vt_free<Int>(groups) in seen end
  else
    (case+ groups of
    | ~list_vt_nil() => seen
    | ~list_vt_cons(group, rest) =>
      group_loop(fuel - 1, label, body, made, rest, group_index + 1, atom_loop(4096, label, body, made, group_index, group_atoms(group), 0, seen)))

fun any_atoms {fuel:nat} .<fuel>. (fuel: int fuel, groups: ints): bool =
  if fuel <= 0 then let val () = list_vt_free<Int>(groups) in false end
  else
    (case+ groups of
    | ~list_vt_nil() => false
    | ~list_vt_cons(group, rest) => let
        val atoms = group_atoms(group)
        val has_atoms = list_vt_length<Int>(atoms) > 0
        val () = list_vt_free<Int>(atoms)
      in
        if has_atoms then let val () = list_vt_free<Int>(rest) in true end
        else any_atoms(fuel - 1, rest)
      end)

(* A constructor with a guard that another fixture does not cover *)
fn counts (made: constructor): bool = ~(is_covered(constructor_name(made))) && any_atoms(4096, constructor_groups(made))

fn control_text (made: constructor): Int = let
  val name = constructor_name(made)
  val arguments = arguments_go(4096, constructor_premises(made), 1, list_vt_nil())
in
  text_concat6(text_literal("prfn control_"), text_lower(name), text_literal(" "), plain_go(4096, constructor_groups(made), list_vt_nil()), text_literal(" ("),
    text_concat6(arguments, text_literal("): "), result_type(made), text_literal(" = "), applied(made), text_literal("")))
end

(* The probes of each constructor that counts, and the controls of them, in reverse *)
fun constructor_loop {fuel:nat} .<fuel>. (fuel: int fuel, label: Int, body: Int, made: constructor_list, controls: ints): ints =
  if fuel <= 0 then let val () = list_vt_free<constructor>(made) in controls end
  else
    (case+ made of
    | ~list_vt_nil() => controls
    | ~list_vt_cons(one, rest) =>
      if counts(one) then let
        val seen = group_loop(4096, label, body, one, constructor_groups(one), 0, list_vt_nil())
        val () = list_vt_free<Int>(seen)
      in constructor_loop(fuel - 1, label, body, rest, list_vt_cons(control_text(one), controls)) end
      else constructor_loop(fuel - 1, label, body, rest, controls))

(* A dataprop block of a quire module: a fixture for each atom of each constructor, and the control of all of them *)
fn guard_block (block: Int): void = let
  val () = mark_push()
  val label = module_label(block_module(block))
  val body = fixture_body(list_vt_cons(block, list_vt_nil()))
  val controls = constructor_loop(4096, label, body, constructors_of(block_text(block)), list_vt_nil())
  val name = block_name(block)
  val () =
    (case+ controls of
    | ~list_vt_nil() => ()
    | ~list_vt_cons(last, rest) => let
        val header = text_concat6(text_literal("(* quire "), label, text_literal(" "), name, text_literal(", copied: see solver_fixtures guards.\n   "),
          text_literal("Control: the constructors with a guard, stated with the guards as they are (reject/dataprop-guard-* shift one atom each) *)\n"))
        val stripped = text_join(text_literal("\n"), list_vt_reverse<Int>(list_vt_cons(last, rest)))
        val file = text_concat4(fixture_wrap(header, body), text_literal("\n"), dollar_strip(stripped), text_literal("\n"))
      in emit(Accept(), text_concat3(text_literal("dataprop-guard-"), text_lower(name), text_literal("-constructors")), file, text_literal("the modules")) end)
in mark_pop() end

fn satisfiable_one (made: constructor, label: Int, body: Int): void =
  if ~(counts(made)) then ()
  else let
    val () = mark_push()
    val name = constructor_name(made)
    val text = text_concat6(text_literal("prfn satisfiable_"), text_lower(name), text_literal(" "), plain_go(4096, constructor_groups(made), list_vt_nil()), text_literal(" (): [1 == 2] void = ()"), text_literal(""))
    val header = text_concat6(text_literal("(* "), label, text_literal(" "), constructor_family(made), text_literal(", copied: see solver_fixtures guards.\n   Probe: every guard of "),
      text_concat3(name, text_literal(" holds of some values, so `[1 == 2] void` under them is false and rejected *)\n"), text_literal("")))
    val file = text_concat4(fixture_wrap(header, body), text_literal("\n"), dollar_strip(text), text_literal("\n"))
    val () = emit(Reject(), text_concat2(text_literal("dataprop-satisfiable-"), dashed(text_lower(name))), file, text_literal("the modules"))
  in mark_pop() end

fun satisfiable_loop {fuel:nat} .<fuel>. (fuel: int fuel, made: constructor_list, label: Int, body: Int): void =
  if fuel <= 0 then list_vt_free<constructor>(made)
  else
    (case+ made of
    | ~list_vt_nil() => ()
    | ~list_vt_cons(one, rest) => let
        val () = satisfiable_one(one, label, body)
      in satisfiable_loop(fuel - 1, rest, label, body) end)

fn satisfiable_block (block: Int): void = let
  val () = mark_push()
  val label = module_label(block_module(block))
  val body = fixture_body(list_vt_cons(block, list_vt_nil()))
  val () = satisfiable_loop(4096, constructors_of(block_text(block)), label, body)
in mark_pop() end

(* The dataprop blocks of the modules whose label starts with the prefix, in order, each given to the function *)
fun blocks_go {fuel:nat} .<fuel>. (fuel: int fuel, block: Int, lead: Int, satisfiable: bool): void =
  if fuel <= 0 then ()
  else if block >= block_count() then ()
  else let
    val () =
      (if block_is_dataprop(block) && text_starts(module_label(block_module(block)), 0, lead)
       then (if satisfiable then satisfiable_block(block) else guard_block(block)) else ())
  in blocks_go(fuel - 1, block + 1, lead, satisfiable) end

#pub fn generate_guards (): void

implement generate_guards () = let
  val () = world_load(emit_root(), modules_directory())
in
  if failed() then ()
  else let
    val () = blocks_go(8192, 0, text_literal("src/"), false)
    val () = blocks_go(8192, 0, text_literal("css:"), true)
    val () = blocks_go(8192, 0, text_literal("src/"), true)
  in emit_leftovers(text_literal("dataprop-"), text_literal(""), text_literal("is the fixture of no guard atom")) end
end
