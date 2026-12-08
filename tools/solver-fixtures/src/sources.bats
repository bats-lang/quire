(* sources: the proofs of the modules and locked packages as standalone ATS (keyword: solver fixtures; quire#837).

   The fixtures of tests/static/solver are generated from the text of the proofs, not retyped: a
   fixture holds the declarations a proof uses (its closure), as the module states them, so a change
   to a lemma or a dataprop changes what the fixture says and the check fails until the fixture is
   written again. A module's text is read into top-level declaration blocks (the heads lints/proofs_audit
   knows), the names a block mentions are followed, and the blocks are written as a .dats that needs
   only the prelude.

   A name written `$A.cells` (a package alias) is looked up in the package the alias names, so a
   fixture holds array's `cells` and `NTH` and css's `LIN` as the locked packages state them. The
   packages' text is the one the tool's own bats_modules holds, which is the lock of this tool; the
   main checks that this lock is quire's for each package it reads. *)

#include "share/atspre_staload.hats"

staload "text.sats"
staload "io.sats"

#use result as R

staload "text.sats"
staload "io.sats"

(* What the head of a block says it is: the eleven words that start one *)
#pub datatype block_kind =
  | Datasort
  | Sortdef
  | Dataprop
  | Dataview
  | Prfun
  | Prfn
  | Primplement
  | Praxi
  | Stadef
  | Propdef
  | Absprop

(* Which package a `$X.` names, or none: A is array, AR arith, CT and H css; any other word names no block *)
#pub datatype package_alias =
  | OwnModule
  | ArrayAlias
  | ArithAlias
  | ContrastAlias
  | HarmonyAlias
  | UnknownAlias

(* Where the closure has been to in a block *)
datatype visit_state = Unvisited | Visiting | Visited

(* The modules, other than the first, that hold blocks of a name: none yet, one, or more than one *)
datavtype home_modules =
  | HomeNone
  | HomeOne of (Int)
  | HomeMany

(* The head of a block: its kind, whether it is #pub, where its name starts and how long it is *)
typedef head = @(block_kind, bool, Int, Int)

(* The tables of the blocks. Stored formats: a cell of g_block_kind and of g_block_state holds the code of a
   kind or a state (written by kind_store and state_store, read by block_kind and state_get), a cell of
   g_block_next, g_block_uses_offset, g_bucket_head and g_bucket_tail holds -1 for none (written by
   next_set, uses_offset_set and bucket_set, read by next_get, uses_offset_get and bucket_get),
   and a cell of g_block_alias holds the code of an alias (written by alias_store, read by alias_get) *)
val g_block_count = ref<Int>(0)
val g_module_count = ref<Int>(0)
val g_block_module = arrayref_make_elt<Int>(i2sz(4096), 0)
val g_block_kind = arrayref_make_elt<Int>(i2sz(4096), 0 - 1)
val g_block_public = arrayref_make_elt<bool>(i2sz(4096), false)
val g_block_name_start = arrayref_make_elt<Int>(i2sz(4096), 0)
val g_block_name_length = arrayref_make_elt<Int>(i2sz(4096), 0)
val g_block_text_start = arrayref_make_elt<Int>(i2sz(4096), 0)
val g_block_text_length = arrayref_make_elt<Int>(i2sz(4096), 0)
val g_block_alias = arrayref_make_elt<Int>(i2sz(4096), 0 - 1)
val g_block_next = arrayref_make_elt<Int>(i2sz(4096), 0 - 1)
val g_block_uses_offset = arrayref_make_elt<Int>(i2sz(4096), 0 - 1)
val g_block_uses_count = arrayref_make_elt<Int>(i2sz(4096), 0)
val g_block_state = arrayref_make_elt<Int>(i2sz(4096), 0)
val g_bucket_head = arrayref_make_elt<Int>(i2sz(8192), 0 - 1)
val g_bucket_tail = arrayref_make_elt<Int>(i2sz(8192), 0 - 1)
val g_module_label = arrayref_make_elt<Int>(i2sz(256), 0)
val g_uses = arrayref_make_elt<Int>(i2sz(262144), 0)
val g_uses_length = ref<Int>(0)
val g_line_starts = arrayref_make_elt<Int>(i2sz(262144), 0)

fn small_get (table: arrayref(Int, 4096), i: Int): Int =
  if i < 0 then 0 else if i >= 4096 then 0 else table[i]

fn small_set (table: arrayref(Int, 4096), i: Int, value: Int): void =
  if i < 0 then () else if i >= 4096 then () else table[i] := value

(* A stored cell that holds -1 for none *)
fn cell_option (code: Int): $R.option(Int) = if code < 0 then $R.none() else $R.some(code)

fn small_option (table: arrayref(Int, 4096), i: Int): $R.option(Int) =
  if i < 0 then $R.none() else if i >= 4096 then $R.none() else cell_option(table[i])

fn small_option_set (table: arrayref(Int, 4096), i: Int, value: $R.option(Int)): void =
  case+ value of
  | ~$R.none() => small_set(table, i, 0 - 1)
  | ~$R.some(found) => small_set(table, i, found)

fn bucket_get (table: arrayref(Int, 8192), bucket: Int): $R.option(Int) =
  if bucket < 0 then $R.none() else if bucket >= 8192 then $R.none() else cell_option(table[bucket])

fn bucket_set (table: arrayref(Int, 8192), bucket: Int, block: Int): void =
  if bucket < 0 then () else if bucket >= 8192 then () else table[bucket] := block

fn line_start_get (line: Int): Int =
  if line < 0 then 0 else if line >= 262144 then 0 else g_line_starts[line]

fn line_start_set (line: Int, start: Int): void =
  if line < 0 then () else if line >= 262144 then () else g_line_starts[line] := start

fn use_get (i: Int): Int =
  if i < 0 then 0 else if i >= 262144 then 0 else g_uses[i]

fn use_set (i: Int, block: Int): void =
  if i < 0 then () else if i >= 262144 then fatal("the list of uses is full") else g_uses[i] := block

fn next_get (block: Int): $R.option(Int) = small_option(g_block_next, block)

fn next_set (block: Int, next: $R.option(Int)): void = small_option_set(g_block_next, block, next)

fn uses_offset_get (block: Int): $R.option(Int) = small_option(g_block_uses_offset, block)

fn uses_offset_set (block: Int, offset: $R.option(Int)): void = small_option_set(g_block_uses_offset, block, offset)

fn kind_store (block: Int, kind: block_kind): void =
  small_set(g_block_kind, block, (case+ kind of
    | Datasort() => 0 | Sortdef() => 1 | Dataprop() => 2 | Dataview() => 3 | Prfun() => 4 | Prfn() => 5
    | Primplement() => 6 | Praxi() => 7 | Stadef() => 8 | Propdef() => 9 | Absprop() => 10): Int)

fn kind_decode (code: Int): $R.option(block_kind) =
  if code = 0 then $R.some(Datasort())
  else if code = 1 then $R.some(Sortdef())
  else if code = 2 then $R.some(Dataprop())
  else if code = 3 then $R.some(Dataview())
  else if code = 4 then $R.some(Prfun())
  else if code = 5 then $R.some(Prfn())
  else if code = 6 then $R.some(Primplement())
  else if code = 7 then $R.some(Praxi())
  else if code = 8 then $R.some(Stadef())
  else if code = 9 then $R.some(Propdef())
  else if code = 10 then $R.some(Absprop())
  else $R.none()

(* The kind of a block, if the block is in the table *)
fn block_kind (block: Int): $R.option(block_kind) =
  if block < 0 then $R.none() else if block >= 4096 then $R.none() else kind_decode(g_block_kind[block])

fn alias_store (block: Int, alias: package_alias): void =
  small_set(g_block_alias, block, (case+ alias of
    | OwnModule() => 0 | ArrayAlias() => 1 | ArithAlias() => 2 | ContrastAlias() => 3 | HarmonyAlias() => 4 | UnknownAlias() => 5): Int)

fn alias_get (block: Int): $R.option(package_alias) =
  (case+ small_get(g_block_alias, block) of
  | 0 => $R.some(OwnModule())
  | 1 => $R.some(ArrayAlias())
  | 2 => $R.some(ArithAlias())
  | 3 => $R.some(ContrastAlias())
  | 4 => $R.some(HarmonyAlias())
  | 5 => $R.some(UnknownAlias())
  | _ => $R.none())

fn alias_same (left: package_alias, right: package_alias): bool =
  (case+ left of
  | OwnModule() => (case+ right of OwnModule() => true | ArrayAlias() => false | ArithAlias() => false | ContrastAlias() => false | HarmonyAlias() => false | UnknownAlias() => false)
  | ArrayAlias() => (case+ right of OwnModule() => false | ArrayAlias() => true | ArithAlias() => false | ContrastAlias() => false | HarmonyAlias() => false | UnknownAlias() => false)
  | ArithAlias() => (case+ right of OwnModule() => false | ArrayAlias() => false | ArithAlias() => true | ContrastAlias() => false | HarmonyAlias() => false | UnknownAlias() => false)
  | ContrastAlias() => (case+ right of OwnModule() => false | ArrayAlias() => false | ArithAlias() => false | ContrastAlias() => true | HarmonyAlias() => false | UnknownAlias() => false)
  | HarmonyAlias() => (case+ right of OwnModule() => false | ArrayAlias() => false | ArithAlias() => false | ContrastAlias() => false | HarmonyAlias() => true | UnknownAlias() => false)
  | UnknownAlias() => (case+ right of OwnModule() => false | ArrayAlias() => false | ArithAlias() => false | ContrastAlias() => false | HarmonyAlias() => false | UnknownAlias() => true))

fn state_store (block: Int, state: visit_state): void =
  small_set(g_block_state, block, (case+ state of Unvisited() => 0 | Visiting() => 1 | Visited() => 2): Int)

fn state_get (block: Int): $R.option(visit_state) =
  (case+ small_get(g_block_state, block) of
  | 0 => $R.some(Unvisited())
  | 1 => $R.some(Visiting())
  | 2 => $R.some(Visited())
  | _ => $R.none())

#pub fn block_count (): Int

implement block_count () = !g_block_count

#pub fn block_module (block: Int): Int

implement block_module (block) = small_get(g_block_module, block)

fn block_public (block: Int): bool =
  if block < 0 then false else if block >= 4096 then false else g_block_public[block]

(* The name and the text of a block, as texts *)
#pub fn block_name (block: Int): Int

implement block_name (block) = text_new(small_get(g_block_name_start, block), small_get(g_block_name_length, block))

#pub fn block_text (block: Int): Int

implement block_text (block) = text_new(small_get(g_block_text_start, block), small_get(g_block_text_length, block))

#pub fn module_label (module: Int): Int

implement module_label (module) =
  if module < 0 then 0 else if module >= 256 then 0 else g_module_label[module]

(* A declaration is a #pub prfun or prfn: its body is the primplement of the same name *)
fn block_is_declaration (block: Int): bool =
  block_public(block) &&
  (case+ block_kind(block) of
  | ~$R.none() => false
  | ~$R.some(kind) => (case+ kind of
    | Datasort() => false | Sortdef() => false | Dataprop() => false | Dataview() => false
    | Prfun() => true | Prfn() => true
    | Primplement() => false | Praxi() => false | Stadef() => false | Propdef() => false | Absprop() => false))

fn block_is_primplement (block: Int): bool =
  (case+ block_kind(block) of
  | ~$R.none() => false
  | ~$R.some(kind) => (case+ kind of
    | Datasort() => false | Sortdef() => false | Dataprop() => false | Dataview() => false
    | Prfun() => false | Prfn() => false
    | Primplement() => true | Praxi() => false | Stadef() => false | Propdef() => false | Absprop() => false))

(* Whether the block is a dataprop *)
#pub fn block_is_dataprop (block: Int): bool

implement block_is_dataprop (block) =
  (case+ block_kind(block) of
  | ~$R.none() => false
  | ~$R.some(kind) => (case+ kind of
    | Datasort() => false | Sortdef() => false | Dataprop() => true | Dataview() => false
    | Prfun() => false | Prfn() => false
    | Primplement() => false | Praxi() => false | Stadef() => false | Propdef() => false | Absprop() => false))

(* ------------------------------------------------------------------ *)
(* strip: the text without comments (nested) and strings, line count kept (lints/proofs_audit) *)

(* What a blanked byte leaves: a newline stays, the continuation bytes of a character leave nothing,
   anything else is a space; the position after it *)
fn blank_one (start: Int, written: Int, byte: int): Int =
  if byte = 10 then let val () = pool_set(start + written, 10) in written + 1 end
  else if byte >= 128 && byte < 192 then written
  else let val () = pool_set(start + written, 32) in written + 1 end

fun string_end {fuel:nat} .<fuel>. (fuel: int fuel, start: Int, len: Int, j: Int): Int =
  if fuel <= 0 then j
  else if j >= len then j
  else if pool_get(start + j) = 34 then j
  else string_end(fuel - 1, start, len, j + ((if pool_get(start + j) = 92 then 2 else 1): Int))

fun blank_run {fuel:nat} .<fuel>. (fuel: int fuel, start: Int, position: Int, stop: Int, written: Int): Int =
  if fuel <= 0 then written
  else if position >= stop then written
  else blank_run(fuel - 1, start, position + 1, stop, blank_one(start, written, pool_get(start + position)))

fun strip_go {fuel:nat} .<fuel>. (fuel: int fuel, start: Int, len: Int, i: Int, written: Int, depth: Int): Int =
  if fuel <= 0 then written
  else if i >= len then written
  else let
    val byte = pool_get(start + i)
    val next_byte = pool_get(start + i + 1)
  in
    if byte = 40 && next_byte = 42 && ~(pool_get(start + i + 2) = 41 && i + 2 < len) then
      strip_go(fuel - 1, start, len, i + 2, written, depth + 1)
    else if byte = 42 && next_byte = 41 && depth > 0 then
      strip_go(fuel - 1, start, len, i + 2, written, depth - 1)
    else if depth > 0 then
      strip_go(fuel - 1, start, len, i + 1, blank_one(start, written, byte), depth)
    else if byte = 34 then let
      val quote_index = string_end(16777216, start, len, i + 1)
      val stop = (if quote_index + 1 > len then len else quote_index + 1): Int
      val blanked = blank_run(16777216, start, i, stop, written)
    in strip_go(fuel - 1, start, len, quote_index + 1, blanked, depth) end
    else let
      val () = pool_set(start + written, byte)
    in strip_go(fuel - 1, start, len, i + 1, written + 1, depth) end
  end

(* ------------------------------------------------------------------ *)
(* The heads of the blocks (lints/proofs_audit knows the same ones) *)

fun pool_literal {n:nat}{i:nat | i <= n} .<n - i>.
  (position: Int, literal: string n, len: int n, i: int i): bool =
  if i >= len then true
  else if pool_get(position + i) = char2int0(string_get_at(literal, i)) then pool_literal(position, literal, len, i + 1)
  else false

fn pool_starts {n:nat} (position: Int, line_end: Int, literal: string n): bool =
  if position + literal_size(literal) > line_end then false else pool_literal(position, literal, literal_size(literal), 0)

(* The kind word at position, followed by a whitespace byte before line_end, with its length *)
fn kind_try {n:nat} (position: Int, line_end: Int, kind: block_kind, literal: string n): $R.option(@(block_kind, Int)) =
  if pool_starts(position, line_end, literal) then
    (if position + literal_size(literal) < line_end then
      (if is_space(pool_get(position + literal_size(literal))) then $R.some(@(kind, literal_size(literal)))
       else $R.none())
     else $R.none())
  else $R.none()

fn kind_after {n:nat} (before: $R.option(@(block_kind, Int)), position: Int, line_end: Int, kind: block_kind, literal: string n): $R.option(@(block_kind, Int)) =
  (case+ before of
  | ~$R.some(found) => $R.some(found)
  | ~$R.none() => kind_try(position, line_end, kind, literal))

fn kind_at (position: Int, line_end: Int): $R.option(@(block_kind, Int)) = let
  val tried_datasort = kind_try(position, line_end, Datasort(), "datasort")
  val tried_sortdef = kind_after(tried_datasort, position, line_end, Sortdef(), "sortdef")
  val tried_dataprop = kind_after(tried_sortdef, position, line_end, Dataprop(), "dataprop")
  val tried_dataview = kind_after(tried_dataprop, position, line_end, Dataview(), "dataview")
  val tried_prfun = kind_after(tried_dataview, position, line_end, Prfun(), "prfun")
  val tried_prfn = kind_after(tried_prfun, position, line_end, Prfn(), "prfn")
  val tried_primplement = kind_after(tried_prfn, position, line_end, Primplement(), "primplement")
  val tried_praxi = kind_after(tried_primplement, position, line_end, Praxi(), "praxi")
  val tried_stadef = kind_after(tried_praxi, position, line_end, Stadef(), "stadef")
  val tried_propdef = kind_after(tried_stadef, position, line_end, Propdef(), "propdef")
in kind_after(tried_propdef, position, line_end, Absprop(), "absprop") end

fun skip_whitespace {fuel:nat} .<fuel>. (fuel: int fuel, position: Int, line_end: Int): Int =
  if fuel <= 0 then position
  else if position >= line_end then position
  else if is_space(pool_get(position)) then skip_whitespace(fuel - 1, position + 1, line_end)
  else position

fun brace_close {fuel:nat} .<fuel>. (fuel: int fuel, position: Int, line_end: Int): $R.option(Int) =
  if fuel <= 0 then $R.none()
  else if position >= line_end then $R.none()
  else if pool_get(position) = 125 then $R.some(position)
  else if pool_get(position) = 123 then $R.none()
  else brace_close(fuel - 1, position + 1, line_end)

(* The position after the groups {...} and the whitespace after each *)
fun skip_groups {fuel:nat} .<fuel>. (fuel: int fuel, position: Int, line_end: Int): Int =
  if fuel <= 0 then position
  else if position >= line_end then position
  else if pool_get(position) <> 123 then position
  else
    (case+ brace_close(1048576, position + 1, line_end) of
    | ~$R.none() => position
    | ~$R.some(close) => skip_groups(fuel - 1, skip_whitespace(1048576, close + 1, line_end), line_end))

fun word_end {fuel:nat} .<fuel>. (fuel: int fuel, position: Int, line_end: Int): Int =
  if fuel <= 0 then position
  else if position >= line_end then position
  else if is_word(pool_get(position)) || pool_get(position) = 39 then word_end(fuel - 1, position + 1, line_end)
  else position

(* The head on the line [line_start, line_end) (comments and strings blanked), if it is one:
   a #pub word, then the kind word, then brace groups, then the name *)
fn head_match (line_start: Int, line_end: Int): $R.option(head) = let
  val has_public = pool_starts(line_start, line_end, "#pub")
  val public_ok = (has_public && line_start + 4 < line_end && is_space(pool_get(line_start + 4))): bool
in
  if has_public && ~public_ok then $R.none()
  else let
    val first = (if public_ok then skip_whitespace(1048576, line_start + 4, line_end) else line_start): Int
  in
    case+ kind_at(first, line_end) of
    | ~$R.none() => $R.none()
    | ~$R.some(@(kind, kind_length)) => let
        val after_kind = skip_whitespace(1048576, first + kind_length, line_end)
        val name_start = skip_groups(1048576, after_kind, line_end)
      in
        if name_start < line_end && is_start(pool_get(name_start)) then
          $R.some(@(kind, public_ok, name_start, word_end(1048576, name_start, line_end) - name_start))
        else $R.none()
      end
  end
end

fun blank_go {fuel:nat} .<fuel>. (fuel: int fuel, position: Int, line_end: Int): bool =
  if fuel <= 0 then false
  else if position >= line_end then true
  else if is_space(pool_get(position)) then blank_go(fuel - 1, position + 1, line_end)
  else false

fn blank_range (line_start: Int, line_end: Int): bool = blank_go(1048576, line_start, line_end)

fn continuation_try {n:nat} (line_start: Int, line_end: Int, literal: string n): bool =
  if pool_starts(line_start, line_end, literal) then
    (if line_start + literal_size(literal) >= line_end then true else ~(is_word(pool_get(line_start + literal_size(literal)))))
  else false

(* Whether the line starts with in, end, and, then, else or with, as a word *)
fn continuation (line_start: Int, line_end: Int): bool =
  continuation_try(line_start, line_end, "in") || continuation_try(line_start, line_end, "end") || continuation_try(line_start, line_end, "and")
  || continuation_try(line_start, line_end, "then") || continuation_try(line_start, line_end, "else") || continuation_try(line_start, line_end, "with")

fun hash_go {fuel:nat} .<fuel>. (fuel: int fuel, name_start: Int, name_length: Int, i: Int, hash: Int): Int =
  if fuel <= 0 then hash
  else if i >= name_length then hash
  else hash_go(fuel - 1, name_start, name_length, i + 1, modulo(hash * 31 + pool_get(name_start + i), 1000003))

fn bucket (name_start: Int, name_length: Int): Int = modulo(hash_go(1048576, name_start, name_length, 0, 7), 8192)

fn add_block (module: Int, kind: block_kind, public: bool, name_start: Int, name_length: Int, text_start: Int, text_length: Int, alias: package_alias): void = let
  val block = !g_block_count
in
  if block < 0 then ()
  else if block >= 4096 then fatal("more than 4096 blocks")
  else let
    val () = g_block_module[block] := module
    val () = kind_store(block, kind)
    val () = g_block_public[block] := public
    val () = g_block_name_start[block] := name_start
    val () = g_block_name_length[block] := name_length
    val () = g_block_text_start[block] := text_start
    val () = g_block_text_length[block] := text_length
    val () = alias_store(block, alias)
    val () = next_set(block, $R.none())
    val bucket_index = bucket(name_start, name_length)
    val () =
      (case+ bucket_get(g_bucket_tail, bucket_index) of
      | ~$R.none() => bucket_set(g_bucket_head, bucket_index, block)
      | ~$R.some(tail) => next_set(tail, $R.some(block)))
    val () = bucket_set(g_bucket_tail, bucket_index, block)
  in !g_block_count := block + 1 end
end

fun lines_go {fuel:nat} .<fuel>. (fuel: int fuel, start: Int, len: Int, position: Int, line_count: Int): Int =
  if fuel <= 0 then line_count
  else if position >= len then line_count
  else if pool_get(start + position) = 10 then
    (if line_count >= 262143 then let val () = fatal("a module has more than 262143 lines") in line_count end
     else let val () = line_start_set(line_count, start + position + 1) in lines_go(fuel - 1, start, len, position + 1, line_count + 1) end)
  else lines_go(fuel - 1, start, len, position + 1, line_count)

(* Whether the line line_index goes on the block above: blank, or begins with a space, a tab, a bar or a continuation word *)
fn goes_on (line_index: Int): bool = let
  val line_start = line_start_get(line_index)
  val line_end = line_start_get(line_index + 1) - 1
in
  blank_range(line_start, line_end) || pool_get(line_start) = 32 || pool_get(line_start) = 9 || pool_get(line_start) = 124 || continuation(line_start, line_end)
end

fun scan_end {fuel:nat} .<fuel>. (fuel: int fuel, line_count: Int, line_index: Int): Int =
  if fuel <= 0 then line_index
  else if line_index >= line_count then line_index
  else if goes_on(line_index) then scan_end(fuel - 1, line_count, line_index + 1)
  else line_index

fun scan_last {fuel:nat} .<fuel>. (fuel: int fuel, floor: Int, last: Int): Int =
  if fuel <= 0 then last
  else if last <= floor then last
  else if blank_range(line_start_get(last - 1), line_start_get(last) - 1) then scan_last(fuel - 1, floor, last - 1)
  else last

fun blocks_go {fuel:nat} .<fuel>. (fuel: int fuel, module: Int, line_count: Int, index: Int, alias: package_alias): void =
  if fuel <= 0 then ()
  else if index >= line_count then ()
  else let
    val line_start = line_start_get(index)
    val line_end = line_start_get(index + 1) - 1
  in
    case+ head_match(line_start, line_end) of
    | ~$R.none() => blocks_go(fuel - 1, module, line_count, index + 1, alias)
    | ~$R.some(@(kind, public, name_start, head_length)) => let
        val stop_line = scan_end(262144, line_count, index + 1)
        val last = scan_last(262144, index + 1, stop_line)
        val text_end = line_start_get(last) - 1
        val () = add_block(module, kind, public, name_start, head_length, line_start, text_end - line_start, alias)
      in blocks_go(fuel - 1, module, line_count, stop_line, alias) end
  end

(* The text, just read at the top of the pool, as a module of the label: its blocks are added.
   alias is OwnModule for a module of quire, else the package the module belongs to *)
fn world_add (label: Int, text: Int, alias: package_alias): void = let
  val module = !g_module_count
in
  if module < 0 then ()
  else if module >= 256 then fatal("more than 256 modules")
  else let
    val start = text_start(text)
    val len = strip_go(16777216, start, text_length(text), 0, 0, 0)
    val () = line_start_set(0, start)
    val first_count = lines_go(16777216, start, len, 0, 1)
    val () = line_start_set(first_count, start + len + 1)
    val () = g_module_label[module] := label
    val () = (!g_module_count := module + 1)
    val () = blocks_go(262145, module, first_count, 0, alias)
  in pool_trim(start + len) end
end

(* ------------------------------------------------------------------ *)
(* Looking a name up, and what a block uses *)

fun name_same {fuel:nat} .<fuel>. (fuel: int fuel, left: Int, right: Int, len: Int, i: Int): bool =
  if fuel <= 0 then false
  else if i >= len then true
  else if pool_get(left + i) = pool_get(right + i) then name_same(fuel - 1, left, right, len, i + 1)
  else false

fn name_is (candidate: Int, name_start: Int, name_length: Int): bool =
  if small_get(g_block_name_length, candidate) <> name_length then false
  else name_same(1048576, small_get(g_block_name_start, candidate), name_start, name_length, 0)

fn already (block: Int, candidate: Int): bool = let
  val offset = small_get(g_block_uses_offset, block)
  val count = small_get(g_block_uses_count, block)
  fun use_go {fuel:nat} .<fuel>. (fuel: int fuel, use_index: Int): bool =
    if fuel <= 0 then false
    else if use_index >= count then false
    else if use_get(offset + use_index) = candidate then true
    else use_go(fuel - 1, use_index + 1)
in use_go(262144, 0) end

fn push_use (block: Int, candidate: Int): void =
  if candidate = block then ()
  else if block_is_primplement(candidate) then ()
  else if already(block, candidate) then ()
  else let
    val offset = small_get(g_block_uses_offset, block)
    val count = small_get(g_block_uses_count, block)
    val () = use_set(offset + count, candidate)
    val () = small_set(g_block_uses_count, block, count + 1)
  in !g_uses_length := offset + count + 1 end

(* The label of the module starts with the text home *)
fn module_home (module: Int, home: Int): bool = text_starts(module_label(module), 0, home)

fun chain_alias {fuel:nat} .<fuel>. (fuel: int fuel, current: $R.option(Int), block: Int, name_start: Int, name_length: Int, alias: package_alias): void =
  if fuel <= 0 then $R.option_discard<Int>(current)
  else
    (case+ current of
    | ~$R.none() => ()
    | ~$R.some(candidate) => let
        val () = (if name_is(candidate, name_start, name_length) then
          (case+ alias_get(candidate) of
          | ~$R.none() => fatal("a block has no alias code")
          | ~$R.some(found) => if alias_same(found, alias) then push_use(block, candidate) else ())
        else ())
      in chain_alias(fuel - 1, next_get(candidate), block, name_start, name_length, alias) end)

(* Blocks of this module with the name, pushed in order; whether there was one *)
fun chain_own {fuel:nat} .<fuel>. (fuel: int fuel, current: $R.option(Int), block: Int, name_start: Int, name_length: Int, source: Int, any: bool): bool =
  if fuel <= 0 then let val () = $R.option_discard<Int>(current) in any end
  else
    (case+ current of
    | ~$R.none() => any
    | ~$R.some(candidate) =>
      if name_is(candidate, name_start, name_length) && small_get(g_block_module, candidate) = source then let
        val () = push_use(block, candidate)
      in chain_own(fuel - 1, next_get(candidate), block, name_start, name_length, source, true) end
      else chain_own(fuel - 1, next_get(candidate), block, name_start, name_length, source, any))

(* The modules of the blocks of this name in a module with the home: none, one or more than one *)
fun chain_home {fuel:nat} .<fuel>. (fuel: int fuel, current: $R.option(Int), name_start: Int, name_length: Int, home: Int, seen: home_modules): home_modules =
  if fuel <= 0 then let val () = $R.option_discard<Int>(current) in seen end
  else
    (case+ current of
    | ~$R.none() => seen
    | ~$R.some(candidate) =>
      if name_is(candidate, name_start, name_length) && module_home(small_get(g_block_module, candidate), home) then let
        val module = small_get(g_block_module, candidate)
      in
        case+ seen of
        | ~HomeNone() => chain_home(fuel - 1, next_get(candidate), name_start, name_length, home, HomeOne(module))
        | ~HomeOne(first) =>
          if first = module then chain_home(fuel - 1, next_get(candidate), name_start, name_length, home, HomeOne(first))
          else let val () = $R.option_discard<Int>(next_get(candidate)) in HomeMany() end
        | ~HomeMany() => let val () = $R.option_discard<Int>(next_get(candidate)) in HomeMany() end
      end
      else chain_home(fuel - 1, next_get(candidate), name_start, name_length, home, seen))

fun chain_push_home {fuel:nat} .<fuel>. (fuel: int fuel, current: $R.option(Int), block: Int, name_start: Int, name_length: Int, home: Int): void =
  if fuel <= 0 then $R.option_discard<Int>(current)
  else
    (case+ current of
    | ~$R.none() => ()
    | ~$R.some(candidate) => let
        val () = (if name_is(candidate, name_start, name_length) && module_home(small_get(g_block_module, candidate), home) then push_use(block, candidate) else ())
      in chain_push_home(fuel - 1, next_get(candidate), block, name_start, name_length, home) end)

(* The blocks the name means in the block: with an alias, those of that package; without, those of
   the block's own module, else those of its home (quire's modules, or the package's files), which must be one module *)
fn lookup (block: Int, name_start: Int, name_length: Int, alias: package_alias, home: Int): void =
  (case+ alias of
  | OwnModule() =>
    if chain_own(4096, bucket_get(g_bucket_head, bucket(name_start, name_length)), block, name_start, name_length, small_get(g_block_module, block), false) then ()
    else
      (case+ chain_home(4096, bucket_get(g_bucket_head, bucket(name_start, name_length)), name_start, name_length, home, HomeNone()) of
      | ~HomeMany() => fatal("a name is declared in more than one module")
      | ~HomeNone() => chain_push_home(4096, bucket_get(g_bucket_head, bucket(name_start, name_length)), block, name_start, name_length, home)
      | ~HomeOne(_) => chain_push_home(4096, bucket_get(g_bucket_head, bucket(name_start, name_length)), block, name_start, name_length, home))
  | ArrayAlias() => chain_alias(4096, bucket_get(g_bucket_head, bucket(name_start, name_length)), block, name_start, name_length, alias)
  | ArithAlias() => chain_alias(4096, bucket_get(g_bucket_head, bucket(name_start, name_length)), block, name_start, name_length, alias)
  | ContrastAlias() => chain_alias(4096, bucket_get(g_bucket_head, bucket(name_start, name_length)), block, name_start, name_length, alias)
  | HarmonyAlias() => chain_alias(4096, bucket_get(g_bucket_head, bucket(name_start, name_length)), block, name_start, name_length, alias)
  | UnknownAlias() => chain_alias(4096, bucket_get(g_bucket_head, bucket(name_start, name_length)), block, name_start, name_length, alias))

fun identifier_end {fuel:nat} .<fuel>. (fuel: int fuel, position: Int, stop: Int): Int =
  if fuel <= 0 then position
  else if position >= stop then position
  else if is_word(pool_get(position)) || pool_get(position) = 39 then identifier_end(fuel - 1, position + 1, stop)
  else position

(* The package a `$X.` of the given length names: A is array, AR arith, CT and H css *)
fn alias_of (first: Int, len: Int): package_alias =
  if len = 1 && pool_get(first) = 65 then ArrayAlias()
  else if len = 2 && pool_get(first) = 65 && pool_get(first + 1) = 82 then ArithAlias()
  else if len = 2 && pool_get(first) = 67 && pool_get(first + 1) = 84 then ContrastAlias()
  else if len = 1 && pool_get(first) = 72 then HarmonyAlias()
  else UnknownAlias()

(* The tokens of the text [position, stop) of the block, as the TOKEN pattern finds them: an optional $, a name,
   and an optional .name; not after a word byte, ' or $ *)
fun tokens_go {fuel:nat} .<fuel>. (fuel: int fuel, block: Int, position: Int, text_start: Int, stop: Int, home: Int): void =
  if fuel <= 0 then ()
  else if position >= stop then ()
  else let
    val previous = (if position > text_start then pool_get(position - 1) else 0): Int
    val blocked = (position > text_start && (is_word(previous) || previous = 39 || previous = 36)): bool
    val dollar = (pool_get(position) = 36): bool
    val name_position = (if dollar then position + 1 else position): Int
  in
    if blocked then tokens_go(fuel - 1, block, position + 1, text_start, stop, home)
    else if name_position >= stop then ()
    else if ~(is_start(pool_get(name_position))) then tokens_go(fuel - 1, block, position + 1, text_start, stop, home)
    else let
      val first_end = identifier_end(1048576, name_position, stop)
      val dotted = (first_end + 1 < stop && pool_get(first_end) = 46 && is_start(pool_get(first_end + 1))): bool
      val second_end = (if dotted then identifier_end(1048576, first_end + 1, stop) else first_end): Int
      val () =
        (if dollar then
          (if dotted then lookup(block, first_end + 1, second_end - (first_end + 1), alias_of(name_position, first_end - name_position), home) else ())
         else if dotted then ()
         else lookup(block, name_position, first_end - name_position, OwnModule(), home))
    in tokens_go(fuel - 1, block, second_end, text_start, stop, home) end
  end

fn home_of (block: Int): Int = let
  val label = module_label(small_get(g_block_module, block))
in
  case+ text_find_literal(label, ":", 0) of
  | ~$R.some(colon) => text_sub(label, 0, colon)
  | ~$R.none() => text_literal("src/")
end

(* A primplement's declaration is among its uses: the #pub declaration of the same name, in the same module *)
fun declaration_go {fuel:nat} .<fuel>. (fuel: int fuel, current: $R.option(Int), block: Int): void =
  if fuel <= 0 then $R.option_discard<Int>(current)
  else
    (case+ current of
    | ~$R.none() => ()
    | ~$R.some(candidate) => let
        val () = (if name_is(candidate, small_get(g_block_name_start, block), small_get(g_block_name_length, block)) && block_is_declaration(candidate) && small_get(g_block_module, candidate) = small_get(g_block_module, block)
          then push_use(block, candidate) else ())
      in declaration_go(fuel - 1, next_get(candidate), block) end)

fn compute_uses (block: Int): void = let
  val () = mark_push()
  val offset = !g_uses_length
  val () = uses_offset_set(block, $R.some(offset))
  val () = small_set(g_block_uses_count, block, 0)
  val first = small_get(g_block_text_start, block)
  val () = tokens_go(1048576, block, first, first, first + small_get(g_block_text_length, block), home_of(block))
  val () = (if block_is_primplement(block) then
    declaration_go(4096, bucket_get(g_bucket_head, bucket(small_get(g_block_name_start, block), small_get(g_block_name_length, block))), block) else ())
in mark_pop() end

fn ensure_uses (block: Int): void =
  (case+ uses_offset_get(block) of
  | ~$R.none() => compute_uses(block)
  | ~$R.some(_) => ())

(* ------------------------------------------------------------------ *)
(* The closure of some blocks: what they use, each after what it uses, a declaration's primplement a need *)

fun visit_implementations {fuel:nat} .<fuel, 1>. (fuel: int fuel, current: $R.option(Int), block: Int, order: ints): ints =
  if fuel <= 0 then let val () = $R.option_discard<Int>(current) in order end
  else
    (case+ current of
    | ~$R.none() => order
    | ~$R.some(candidate) => let
        val visited = (if block_is_primplement(candidate) && small_get(g_block_module, candidate) = small_get(g_block_module, block) && name_is(candidate, small_get(g_block_name_start, block), small_get(g_block_name_length, block))
          then visit(fuel - 1, candidate, order) else order): ints
      in visit_implementations(fuel - 1, next_get(candidate), block, visited) end)

and visit_uses {fuel:nat} .<fuel, 2>. (fuel: int fuel, block: Int, use_index: Int, order: ints): ints =
  if fuel <= 0 then order
  else if use_index >= small_get(g_block_uses_count, block) then order
  else visit_uses(fuel - 1, block, use_index + 1, visit(fuel - 1, use_get(small_get(g_block_uses_offset, block) + use_index), order))

and visit {fuel:nat} .<fuel, 0>. (fuel: int fuel, block: Int, order: ints): ints =
  if fuel <= 0 then let val () = fatal("a closure is deeper than the fuel") in order end
  else
    (case+ state_get(block) of
    | ~$R.none() => let val () = fatal("a block has no visit state code") in order end
    | ~$R.some(Visiting()) => order
    | ~$R.some(Visited()) => order
    | ~$R.some(Unvisited()) => let
        val () = state_store(block, Visiting())
        val () = ensure_uses(block)
        val after_uses = visit_uses(fuel - 1, block, 0, order)
        val ordered = list_vt_cons(block, after_uses)
        val () = state_store(block, Visited())
      in
        if block_is_declaration(block) then visit_implementations(fuel - 1, bucket_get(g_bucket_head, bucket(small_get(g_block_name_start, block), small_get(g_block_name_length, block))), block, ordered)
        else ordered
      end)

fun reset_state {fuel:nat} .<fuel>. (fuel: int fuel, i: Int): void =
  if fuel <= 0 then ()
  else if i >= 4096 then ()
  else let val () = state_store(i, Unvisited()) in reset_state(fuel - 1, i + 1) end

fun visit_roots {fuel:nat} .<fuel>. (fuel: int fuel, roots: ints, order: ints): ints =
  if fuel <= 0 then let val () = list_vt_free<Int>(roots) in order end
  else
    (case+ roots of
    | ~list_vt_nil() => order
    | ~list_vt_cons(root, more) => visit_roots(fuel - 1, more, visit(100000, root, order)))

(* The blocks the roots (a sequence of blocks) need, each after what it uses, as a sequence *)
fn closure (roots: ints): ints = let
  val () = reset_state(5000, 0)
in list_vt_reverse<Int>(visit_roots(262144, roots, list_vt_nil())) end

fun module_go {fuel:nat} .<fuel>. (fuel: int fuel, module: Int, label: Int): $R.option(Int) =
  if fuel <= 0 then $R.none()
  else if module >= !g_module_count then $R.none()
  else if text_eq(module_label(module), label) then $R.some(module)
  else module_go(fuel - 1, module + 1, label)

(* The module of the label, if it is read *)
fn find_module (label: Int): $R.option(Int) = module_go(300, 0, label)

fun named_go {fuel:nat} .<fuel>. (fuel: int fuel, candidate: Int, module: Int, name: Int, found: ints): ints =
  if fuel <= 0 then found
  else if candidate >= !g_block_count then found
  else if small_get(g_block_module, candidate) = module && text_eq(block_name(candidate), name) then named_go(fuel - 1, candidate + 1, module, name, list_vt_cons(candidate, found))
  else named_go(fuel - 1, candidate + 1, module, name, found)

(* The blocks of the module with the label that have the name, in order *)
#pub fn named (name: Int, label: Int): ints

implement named (name, label) =
  (case+ find_module(label) of
  | ~$R.none() => let val () = fatal("a module is not read") in list_vt_nil() end
  | ~$R.some(module) => list_vt_reverse<Int>(named_go(5000, 0, module, name, list_vt_nil())))

(* ------------------------------------------------------------------ *)
(* The text of the fixtures *)

(* The block as a line of a .dats: `#pub prfun f` is `extern prfun f`, a `$A.` alias is dropped *)
fun upper_end {fuel:nat} .<fuel>. (fuel: int fuel, text: Int, j: Int): Int =
  if fuel <= 0 then j
  else if at(text, j) >= 65 && at(text, j) <= 90 then upper_end(fuel - 1, text, j + 1)
  else j

fun dats_go {fuel:nat} .<fuel>. (fuel: int fuel, text: Int, i: Int, len: Int, cursor: Int): Int =
  if fuel <= 0 then cursor
  else if i >= len then cursor
  else let
    val byte = at(text, i)
  in
    if byte = 36 then let
      val upper_stop = upper_end(64, text, i + 1)
    in
      if upper_stop > i + 1 && at(text, upper_stop) = 46 then dats_go(fuel - 1, text, upper_stop + 1, len, cursor)
      else let val () = pool_set(cursor, byte) in dats_go(fuel - 1, text, i + 1, len, cursor + 1) end
    end
    else let val () = pool_set(cursor, byte) in dats_go(fuel - 1, text, i + 1, len, cursor + 1) end
  end

fun literal_go {n:nat}{i:nat | i <= n} .<n - i>. (literal: string n, len: int n, i: int i, cursor: Int): void =
  if i >= len then ()
  else let val () = pool_set(cursor + i, char2int0(string_get_at(literal, i))) in literal_go(literal, len, i + 1, cursor) end

(* The text of a block as a .dats holds it *)
fn dats_text (block: Int): Int = let
  val text = block_text(block)
  val len = text_length(text)
  val start = pool_top()
  val public = block_public(block)
  val skip = (if public then skip_whitespace(1048576, text_start(text) + 4, text_start(text) + len) - text_start(text) else 0): Int
  val after_extern = (if public && block_is_declaration(block) then let val () = literal_go("extern ", 7, 0, start) in start + 7 end else start): Int
  val cursor = dats_go(16777216, text, skip, len, after_extern)
  val () = pool_trim(cursor)
in text_new(start, cursor - start) end


fun texts_go {fuel:nat} .<fuel>. (fuel: int fuel, rest: ints, found: ints): ints =
  if fuel <= 0 then let val () = list_vt_free<Int>(rest) in found end
  else
    (case+ rest of
    | ~list_vt_nil() => found
    | ~list_vt_cons(block, more) => texts_go(fuel - 1, more, list_vt_cons(dats_text(block), found)))

(* The blocks of a closure as the body of a fixture: the texts of the blocks, a blank line between, a newline at the end;
   the roots are consumed *)
#pub fn fixture_body (roots: ints): Int

implement fixture_body (roots) = let
  val order = closure(roots)
  val texts = list_vt_reverse<Int>(texts_go(262144, order, list_vt_nil()))
in text_concat2(text_join(text_literal("\n\n"), texts), text_literal("\n")) end

(* body with old replaced by new, which must occur exactly count times *)
#pub fn replace_exactly (body: Int, old: Int, new: Int, count: Int): Int

implement replace_exactly (body, old, new, count) =
  if text_count(body, old) <> count then let
    val () = fatal("a replacement does not occur as many times as it says")
  in body end
  else text_replace(body, old, new)

(* The whole fixture: the prelude include, the header comment, the body *)
#pub fn fixture_wrap (header: Int, body: Int): Int

implement fixture_wrap (header, body) =
  text_concat3(text_literal("#include \"share/atspre_staload.hats\"\n"), header, body)

(* ------------------------------------------------------------------ *)
(* The world: quire's modules and the files of the packages the providers name *)

fun load_src {fuel:nat} .<fuel>. (fuel: int fuel, root: Int, names: ints): void =
  if fuel <= 0 then list_vt_free<Int>(names)
  else
    (case+ names of
    | ~list_vt_nil() => ()
    | ~list_vt_cons(name, more) => let
        val len = text_length(name)
        val () =
          (if len >= 5 && text_eq_literal(text_sub(name, len - 5, len), ".bats") then let
            val label = text_concat2(text_literal("src/"), name)
          in
            case+ io_read(text_concat3(root, text_literal("/src/"), name)) of
            | ~$R.err(why) => io_say(text_literal("a module of src cannot be read"), label, why)
            | ~$R.ok(text) => world_add(label, text, OwnModule())
          end
          else ())
      in load_src(fuel - 1, root, more) end)

fn load_package (modules: Int, package: Int, member: Int, alias: package_alias): void = let
  val label = text_concat3(package, text_literal(":"), member)
in
  case+ io_read(text_concat5(modules, text_literal("/"), package, text_literal("/"), member)) of
  | ~$R.err(why) => io_say(text_literal("a locked package file cannot be read from the modules directory"), label, why)
  | ~$R.ok(text) => world_add(label, text, alias)
end

(* Reads root/src/*.bats, sorted, then the four files the aliases A, AR, CT and H name (array, arith, css) *)
#pub fn world_load (root: Int, modules: Int): void

implement world_load (root, modules) =
  (case+ io_list(text_concat2(root, text_literal("/src"))) of
  | ~$R.err(why) => io_say(text_literal("the src directory cannot be listed"), text_concat2(root, text_literal("/src")), why)
  | ~$R.ok(names) => let
      val () = load_src(4096, root, names)
      val () = load_package(modules, text_literal("array"), text_literal("src/lib.bats"), ArrayAlias())
      val () = load_package(modules, text_literal("arith"), text_literal("src/lib.bats"), ArithAlias())
      val () = load_package(modules, text_literal("css"), text_literal("src/contrast.bats"), ContrastAlias())
    in load_package(modules, text_literal("css"), text_literal("src/harmony.bats"), HarmonyAlias()) end)

(* The text without each `$X.` of capitals (an alias of a package) *)
#pub fn dollar_strip (text: Int): Int

implement dollar_strip (text) = let
  val start = pool_top()
  val cursor = dats_go(16777216, text, 0, text_length(text), start)
  val () = pool_trim(cursor)
in text_new(start, cursor - start) end
