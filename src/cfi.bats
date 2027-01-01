(* cfi -- EPUB Canonical Fragment Identifiers over a chapter's parsed tree
   (keyword cfi, #901; the rules and the research: .claude/rules/cfi.md).

   A position in a chapter is a byte position in its source: an element is
   its name_offset, a text is any byte boundary of a character inside a text
   node (or its end). cfi_of writes the in-document steps of that position
   (/4[body01]/10[para05]/3:10); cfi_resolve reads steps and gives the
   position back. The chapter's tree is xhtml_parse's, read and never
   changed or freed here. The spine step and the "!" are cfi_put_spine's and
   cfi_split's, since the package, not the chapter, says which item it is. *)

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use str as S
#use xml-tree as X

staload "entity.sats"
staload "xhtml_parse.sats"

(* ============================================================
   What the readers answer (keyword cfi, #901)
   ============================================================ *)

(* Where steps point in the chapter: an element (its name offset), a place
   in text (a byte position), a place in an element that has no text there
   (the element's name offset: an empty chunk at offset 0, or the step
   after the last element), or nowhere. Linear: a caller matches every
   constructor with case+. *)
#pub datavtype cfi_place =
  | CfiElement of (Int)
  | CfiText of (Int)
  | CfiEmptyText of (Int)
  | CfiNoPlace

(* Which side of a location a reader prefers ("[;s=b]", "[;s=a]") *)
#pub datatype cfi_side = CfiSideNone | CfiSideBefore | CfiSideAfter

(* Whether steps begin with the spine item step "/6/N[idref]!": the N, or
   not a spine step *)
#pub datavtype cfi_spine_step =
  | CfiSpineItem of (Int)
  | CfiNotSpine

(* What a writer answered, for a buffer of bn bytes: the steps are in the
   buffer and this is their length (CfiWritten), the position is no element's
   name and in no text (CfiNowhere), or the steps do not fit in the buffer
   (CfiNoRoom): two different answers a caller tells apart. Linear: a caller
   matches every constructor with case+. *)
#pub datavtype cfi_written(bn:int) =
  | {length:nat | length <= bn} CfiWritten(bn) of (int length)
  | CfiNowhere(bn)
  | CfiNoRoom(bn)

(* What cfi_put_spine answered: the length written, or no room for the step
   in the buffer (a spine step is the package's, so it is never nowhere) *)
#pub datavtype cfi_spine_written(bn:int) =
  | {length:nat | length <= bn} CfiSpineWritten(bn) of (int length)
  | CfiSpineNoRoom(bn)

(* How far a walk of the steps got, inside this module: the three places
   and nowhere as cfi_place has them, and an [id] to look for in the whole
   chapter (see _settle), which no reader answers *)
datatype walk_kind = WalkElement | WalkText | WalkEmptyText | WalkNothing | WalkLookForId

(* How far the writing of the steps got in a buffer of bn bytes: the count
   of bytes after them (it stops at bn + 1 once the buffer was full), or a
   position that is nowhere *)
datavtype of_walk(bn:int) =
  | {next:nat | next <= bn + 1} OfWalked(bn) of (int next)
  | OfNowhere(bn)

(* Where a text position falls in text data[from, limit]: at a byte, or the
   text ended before the units were reached *)
#pub datavtype units_position(limit:int) =
  | {at:nat | at <= limit} UnitsAt(limit) of (int at)
  | UnitsEnded(limit)

(* The first '[' of an assertion after an offset in cfi[start, stop), or none *)
datavtype terminal_found(start:int, stop:int) =
  | {found:nat | start <= found; found < stop} TerminalAt(start, stop) of (int found)
  | TerminalNone(start, stop)

(* The first unescaped ',' of cfi[.., stop), or none *)
datavtype comma_found(stop:int) =
  | {found:nat | found < stop} CommaAt(stop) of (int found)
  | CommaNone(stop)

(* The top-level commas of "P,S,E" in cfi[start, stop): two, one (not a
   range) or none (one place) *)
datavtype comma_pair(start:int, stop:int) =
  | {first,second:int | start <= first; first < second; second < stop} CommasTwo(start, stop) of (int first, int second)
  | CommasOne(start, stop)
  | CommasNone(start, stop)

(* ============================================================
   Characters and UTF-16 units
   ============================================================ *)

fn _byte {l:agz}{n:pos}{i:nat | i < n} (data: !$A.borrow(byte, l, n), i: int i): [v:nat | v < 256] int v =
  $AR.low_byte(byte2int0($A.read<byte>(data, i)))

(* The bytes of the UTF-8 character that starts with lead (a stray
   continuation byte is a character of its own) *)
fn _char_width (lead: int): [w:int | 1 <= w; w <= 4] int w =
  if lead < 192 then 1 else if lead < 224 then 2 else if lead < 240 then 3 else 4

(* Where the character reference whose '&' is at data[from] ends: past its
   ';' within 32 bytes, else past the '&' (entity.bats decodes the same) *)
fun _reference_end {l:agz}{n:pos}{limit:nat | limit <= n}{from:nat | from < limit}{reach:nat | reach <= 32} .<32 - reach>.
  (data: !$A.borrow(byte, l, n), limit: int limit, from: int from, reach: int reach)
  : [stop:int | from < stop; stop <= limit; stop <= from + 34] int stop =
  if from + 1 + reach >= limit then from + 1
  else if reach >= 32 then from + 1
  else if _byte(data, from + 1 + reach) = 59 then from + 2 + reach
  else _reference_end(data, limit, from, reach + 1)

(* The UTF-16 units of the UTF-8 bytes out[at, until) *)
fun _units_of_decoded {l:agz}{size:pos}{until:nat | until <= size}{at:nat | at <= until} .<until - at>.
  (out: !$A.arr(byte, l, size), until: int until, at: int at, units: Nat): Nat =
  if at >= until then units
  else let
    val lead = byte2int0($A.get<byte>(out, at))
    val more = (if lead >= 240 then 2 else if lead >= 128 && lead < 192 then 0 else 1): Nat
  in _units_of_decoded(out, until, at + 1, units + more) end

(* The units of the reference data[from, stop), as the page counts the
   text that entity.bats decodes it to (an unknown reference stays as it
   is, and counts its bytes) *)
fn _reference_units {l:agz}{n:pos}{from,stop:nat | from < stop; stop <= n; stop <= from + 34}
  (data: !$A.borrow(byte, l, n), from: int from, stop: int stop): Nat = let
  val out = $A.alloc<byte>(34)
  val decoded_len = decode_text(data, from, stop - from, out)
  val units = _units_of_decoded(out, decoded_len, 0, 0)
  val () = $A.free<byte>(out)
in units end

(* One step of text data[from, limit): the character (or reference) that
   starts at from, where it ends and the UTF-16 units it is: a character
   outside the BMP is two *)
fn _unit_step {l:agz}{n:pos}{limit:nat | limit <= n}{from:nat | from < limit}
  (data: !$A.borrow(byte, l, n), limit: int limit, from: int from)
  : [stop:int | from < stop; stop <= limit] @(int stop, Nat) = let
  val lead = _byte(data, from)
in
  if lead = 38 then let
    val stop = _reference_end(data, limit, from, 0)
    val units = _reference_units(data, from, stop)
  in @(stop, units) end
  else let
    val width = _char_width(lead)
    val stop = (if from + width <= limit then from + width else limit): [s:int | from < s; s <= limit] int s
  in @(stop, (if width >= 4 then 2 else 1): Nat) end
end

(* The UTF-16 units of text data[from, until) (a reference or a character
   that starts before until is counted whole) *)
fun _units {l:agz}{n:pos}{limit,until:nat | until <= limit; limit <= n}{from:nat | from <= limit} .<limit - from>.
  (data: !$A.borrow(byte, l, n), limit: int limit, until: int until, from: int from, units: Nat): Nat =
  if from >= until then units
  else let
    val @(stop, step_units) = _unit_step(data, limit, from)
  in _units(data, limit, until, stop, units + step_units) end

(* The byte position in data[from, limit] that is target units on from
   units so far, or UnitsEnded when the text ends first. A target in the
   middle of a pair is the pair's start. *)
fun _position_of_units {l:agz}{n:pos}{limit:nat | limit <= n}{from:nat | from <= limit} .<limit - from>.
  (data: !$A.borrow(byte, l, n), limit: int limit, from: int from, units: Nat, target: Int)
  : units_position(limit) =
  if units >= target then UnitsAt(from)
  else if from >= limit then UnitsEnded()
  else let
    val @(stop, step_units) = _unit_step(data, limit, from)
  in
    if units + step_units > target then UnitsAt(from)
    else _position_of_units(data, limit, stop, units + step_units, target)
  end

(* The UTF-16 units of the text data[start, stop) up to byte position until (as cfi_of counts them in a text) *)
#pub fn cfi_units_of_span {l:agz}{n:pos}{start,stop:nat | start <= stop; stop <= n}{until:nat | until <= stop}
  (data: !$A.borrow(byte, l, n), start: int start, stop: int stop, until: int until): Nat

implement cfi_units_of_span (data, start, stop, until) = _units(data, stop, until, start, 0)

(* The byte position that is units UTF-16 units into the text data[start, stop): UnitsAt, or UnitsEnded when the text
   has fewer; a number inside a pair of units is the pair's start *)
#pub fn cfi_position_of_units {l:agz}{n:pos}{start,stop:nat | start <= stop; stop <= n}
  (data: !$A.borrow(byte, l, n), start: int start, stop: int stop, units: Int): units_position(stop)

implement cfi_position_of_units (data, start, stop, units) = _position_of_units(data, stop, start, 0, units)

(* ============================================================
   The tree
   ============================================================ *)

(* Where a node starts: a text's offset, an element's name *)
fn _start_of {n:int}{size:pos} (node: !$X.xml_node(n, size)): int =
  case+ node of
  | $X.xml_text(offset, _) => offset
  | $X.xml_element(name_offset, _, _, _) => name_offset

(* Whether the first of nodes starts at or before position *)
fn _starts_by {n:int}{size:nat} (nodes: !$X.xml_node_list(n, size), position: int): bool =
  case+ nodes of
  | $X.xml_nodes_cons(node, _) => _start_of(node) <= position
  | $X.xml_nodes_nil() => false

(* The value of the attribute named id in attrs as its span (0, 0 when it
   has none or an empty one) *)
fun _id_of {l:agz}{n:pos}{size:nat} .<size>.
  (data: !$A.borrow(byte, l, n), attrs: !$X.xml_attr_list(n, size)): [offset,value_len:nat | offset + value_len <= n] @(int offset, int value_len) =
  case+ attrs of
  | $X.xml_attrs_nil() => @(0, 0)
  | $X.xml_attrs_cons(name_offset, name_len, value_offset, value_len, rest) =>
    if name_len = 2 then
      (if _byte(data, name_offset) = 105 then
        (if _byte(data, name_offset + 1) = 100 then @(value_offset, value_len) else _id_of(data, rest))
       else _id_of(data, rest))
    else _id_of(data, rest)

(* ============================================================
   Writing
   ============================================================ *)

(* A byte at buf[at]; at is bn + 1 once the buffer was full, and stays so *)
fn _put {bl:agz}{bn:pos}{at:nat | at <= bn + 1}
  (buf: !$A.arr(byte, bl, bn), cap: int bn, at: int at, value: [v:nat | v < 256] int v): [next:nat | next <= bn + 1] int next =
  if at < cap then let val () = $A.write_byte(buf, at, value) in at + 1 end
  else cap + 1

fn _put_number {bl:agz}{bn:pos}{at:nat | at <= bn + 1}
  (buf: !$A.arr(byte, bl, bn), cap: int bn, at: int at, value: Nat): [next:nat | next <= bn + 1] int next =
  if at + 11 <= cap then $S.int_to_str(buf, at, cap, value) else cap + 1

(* '^' before each of [ ] ( ) , ; = and ^ *)
fn _is_special (c: int): bool =
  c = 91 || c = 93 || c = 40 || c = 41 || c = 44 || c = 59 || c = 61 || c = 94

fun _put_value {l:agz}{n:pos}{bl:agz}{bn:pos}{offset,value_len:nat | offset + value_len <= n}{at:nat | at <= bn + 1}{i:nat | i <= value_len} .<value_len - i>.
  (buf: !$A.arr(byte, bl, bn), cap: int bn, at: int at, data: !$A.borrow(byte, l, n), offset: int offset, value_len: int value_len, i: int i)
  : [next:nat | next <= bn + 1] int next =
  if i >= value_len then at
  else let
    val c = _byte(data, offset + i)
    val at2 = (if _is_special(c) then _put(buf, cap, at, 94) else at): [a:nat | a <= bn + 1] int a
    val at3 = _put(buf, cap, at2, $AR.low_byte(c))
  in _put_value(buf, cap, at3, data, offset, value_len, i + 1) end

(* "[id]" for an element that has an id *)
fn _put_assertion {l:agz}{n:pos}{bl:agz}{bn:pos}{size:nat}{at:nat | at <= bn + 1}
  (buf: !$A.arr(byte, bl, bn), cap: int bn, at: int at, data: !$A.borrow(byte, l, n), attrs: !$X.xml_attr_list(n, size))
  : [next:nat | next <= bn + 1] int next = let
  val @(value_offset, value_len) = _id_of(data, attrs)
in
  if value_len <= 0 then at
  else let
    val at1 = _put(buf, cap, at, 91)
    val at2 = _put_value(buf, cap, at1, data, value_offset, value_len, 0)
  in _put(buf, cap, at2, 93) end
end

(* ============================================================
   cfi_of: the steps to a position
   ============================================================ *)

(* The steps to byte position in the children nodes of an element: the
   child that starts last at or before the position is the one it is in.
   elements are the elements passed, chunk_units the units of the text
   since the last of them (the text between two elements is one chunk,
   though a comment may have split it in the tree). Returns where the
   writing ended in buf, OfNowhere when the position is in no text and is
   no element's name. *)
fun _of_list {l:agz}{n:pos}{bl:agz}{bn:pos}{size:nat}{position,elements:nat}{at:nat | at <= bn + 1} .<size, 1>.
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), position: int position, elements: int elements, chunk_units: Nat,
   buf: !$A.arr(byte, bl, bn), cap: int bn, at: int at): of_walk(bn) =
  case+ nodes of
  | $X.xml_nodes_nil() => OfNowhere()
  | $X.xml_nodes_cons(node, rest) =>
    if _start_of(node) > position then OfNowhere()
    else if _starts_by(rest, position) then
      (case+ node of
       | $X.xml_text(offset, text_len) =>
         _of_list(data, rest, position, elements, chunk_units + _units(data, offset + text_len, offset + text_len, offset, 0), buf, cap, at)
       | $X.xml_element(_, _, _, _) => _of_list(data, rest, position, elements + 1, 0, buf, cap, at))
    else _of_node(data, node, position, elements, chunk_units, buf, cap, at)

and _of_node {l:agz}{n:pos}{bl:agz}{bn:pos}{size:pos}{position,elements:nat}{at:nat | at <= bn + 1} .<size, 0>.
  (data: !$A.borrow(byte, l, n), node: !$X.xml_node(n, size), position: int position, elements: int elements, chunk_units: Nat,
   buf: !$A.arr(byte, bl, bn), cap: int bn, at: int at): of_walk(bn) =
  case+ node of
  | $X.xml_text(offset, text_len) =>
    if position > offset + text_len then OfNowhere()
    else let
      val at1 = _put(buf, cap, at, 47)
      val at2 = _put_number(buf, cap, at1, 2 * elements + 1)
      val at3 = _put(buf, cap, at2, 58)
    in OfWalked(_put_number(buf, cap, at3, chunk_units + _units(data, offset + text_len, position, offset, 0))) end
  | $X.xml_element(name_offset, _, attrs, children) =>
    if position < name_offset then OfNowhere()
    else let
      val at1 = _put(buf, cap, at, 47)
      val at2 = _put_number(buf, cap, at1, 2 * (elements + 1))
      val at3 = _put_assertion(buf, cap, at2, data, attrs)
    in
      if position = name_offset then OfWalked(at3)
      else _of_list(data, children, position, 0, 0, buf, cap, at3)
    end

(* The document element is the first element of the top level *)
fun _of_root {l:agz}{n:pos}{bl:agz}{bn:pos}{size:nat}{position:nat}{at:nat | at <= bn + 1} .<size>.
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), position: int position,
   buf: !$A.arr(byte, bl, bn), cap: int bn, at: int at): of_walk(bn) =
  case+ nodes of
  | $X.xml_nodes_nil() => OfNowhere()
  | $X.xml_nodes_cons(node, rest) =>
    (case+ node of
     | $X.xml_text(_, _) => _of_root(data, rest, position, buf, cap, at)
     | $X.xml_element(name_offset, _, _, children) =>
       if position = name_offset then OfWalked(at)
       else if position > name_offset then _of_list(data, children, position, 0, 0, buf, cap, at)
       else OfNowhere())

(* The steps (from the document element, "/4[body01]/10[para05]/3:10") to
   byte position in the chapter, written at buf[at, length): CfiWritten and
   the length, CfiNowhere when the position is no element's name and in no
   text, CfiNoRoom when the steps do not fit in cap bytes (keep 11 bytes of
   room: a number is written whole or not) *)
#pub fn cfi_of_at {l:agz}{n:pos}{size:nat}{bl:agz}{bn:pos}{at:nat | at <= bn}
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), position: Nat,
   buf: !$A.arr(byte, bl, bn), cap: int bn, at: int at): cfi_written(bn)

implement cfi_of_at (data, nodes, position, buf, cap, at) =
  case+ _of_root(data, nodes, position, buf, cap, at) of
  | ~OfWalked(next) => if next > cap then CfiNoRoom() else CfiWritten(next)
  | ~OfNowhere() => CfiNowhere()

#pub fn cfi_of {l:agz}{n:pos}{size:nat}{bl:agz}{bn:pos}
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), position: Nat,
   buf: !$A.arr(byte, bl, bn), cap: int bn): cfi_written(bn)

implement cfi_of (data, nodes, position, buf, cap) = cfi_of_at(data, nodes, position, buf, cap, 0)

(* ============================================================
   Reading the steps
   ============================================================ *)

(* The number whose digits start at c[at, until) (saturating at 10^8) and
   where its digits end *)
fun _number {cl:agz}{cn:pos}{until:nat | until <= cn}{at:nat | at <= until} .<until - at>.
  (cfi: !$A.borrow(byte, cl, cn), until: int until, at: int at, value: Nat)
  : [stop:int | at <= stop; stop <= until] @(Nat, int stop) =
  if at >= until then @(value, at)
  else let val digit = _byte(cfi, at) in
    if digit < 48 then @(value, at)
    else if digit > 57 then @(value, at)
    else _number(cfi, until, at + 1, (if value < 100000000 then value * 10 + (digit - 48) else value))
  end

(* Just past the ']' that closes the assertion whose '[' is before at
   (a '^' escapes the byte after it), or until *)
fun _assertion_close {cl:agz}{cn:pos}{until:nat | until <= cn}{at:nat | at <= until} .<until - at>.
  (cfi: !$A.borrow(byte, cl, cn), until: int until, at: int at): [stop:int | at <= stop; stop <= until] int stop =
  if at >= until then at
  else let val c = _byte(cfi, at) in
    if c = 94 then (if at + 1 < until then _assertion_close(cfi, until, at + 2) else until)
    else if c = 93 then at + 1
    else _assertion_close(cfi, until, at + 1)
  end

(* The end of an assertion's value that starts at at: its first ';' or ']'
   that is not escaped, or until *)
fun _value_end {cl:agz}{cn:pos}{until:nat | until <= cn}{at:nat | at <= until} .<until - at>.
  (cfi: !$A.borrow(byte, cl, cn), until: int until, at: int at): [stop:int | at <= stop; stop <= until] int stop =
  if at >= until then at
  else let val c = _byte(cfi, at) in
    if c = 94 then (if at + 1 < until then _value_end(cfi, until, at + 2) else until)
    else if c = 59 || c = 93 then at
    else _value_end(cfi, until, at + 1)
  end

(* Whether the attribute value data[offset, offset + value_len) is the
   assertion's value cfi[at, until), '^' taken off *)
fun _same_value {l:agz}{n:pos}{cl:agz}{cn:pos}{offset,value_len:nat | offset + value_len <= n}{until:nat | until <= cn}{at:nat | at <= until}{k:nat | k <= value_len} .<until - at>.
  (data: !$A.borrow(byte, l, n), offset: int offset, value_len: int value_len, k: int k,
   cfi: !$A.borrow(byte, cl, cn), until: int until, at: int at): bool =
  if at >= until then k = value_len
  else if k >= value_len then false
  else let
    val c = _byte(cfi, at)
  in
    if c = 94 then
      (if at + 1 < until then
        (if _byte(cfi, at + 1) = _byte(data, offset + k) then _same_value(data, offset, value_len, k + 1, cfi, until, at + 2) else false)
       else false)
    else if c = _byte(data, offset + k) then _same_value(data, offset, value_len, k + 1, cfi, until, at + 1)
    else false
  end

(* How far a walk of one text's units got: the byte position it reached, or (the text ended first) the units the whole text is, which is
   fewer than the target (keyword: import-place, one pass: a text is read once, to its end or to the target) *)
datavtype text_walked(limit:int, target:int) =
  | {at:nat | at <= limit} TextWalkedAt(limit, target) of (int at)
  | {total:nat | total < target} TextWalkedEnded(limit, target) of (int total)

(* The byte position in data[from, limit] that is target units on from units so far, or the units the text is when it ends first. A target
   in the middle of a pair is the pair's start (as _position_of_units) *)
fun _walk_units {l:agz}{n:pos}{limit:nat | limit <= n}{from:nat | from <= limit}{units,target:nat} .<limit - from>.
  (data: !$A.borrow(byte, l, n), limit: int limit, from: int from, units: int units, target: int target)
  : text_walked(limit, target) =
  if units >= target then TextWalkedAt(from)
  else if from >= limit then TextWalkedEnded(units)
  else let
    val @(stop, step_units) = _unit_step(data, limit, from)
  in
    if units + step_units > target then TextWalkedAt(from)
    else _walk_units(data, limit, stop, units + step_units, target)
  end

(* Position of text: the position after offset units into chunk chunk of
   the children nodes. WalkText and the byte position; WalkEmptyText and the
   element's name offset when the chunk is empty and the offset 0; else
   WalkNothing. elements are those passed, remaining the units still to go. A text of the chunk is read once, up to the
   units asked for: the whole of it only when the place is past it (keyword: import-place). *)
fun _in_chunk {l:agz}{n:pos}{size:nat}{chunk,elements:nat}{remaining:nat} .<size>.
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), chunk: int chunk, elements: int elements,
   remaining: int remaining, self: Int): @(walk_kind, Int) =
  case+ nodes of
  | $X.xml_nodes_nil() => if elements = chunk then (if remaining = 0 then @(WalkEmptyText(), self) else @(WalkNothing(), 0)) else @(WalkNothing(), 0)
  | $X.xml_nodes_cons(node, rest) =>
    (case+ node of
     | $X.xml_text(offset, text_len) =>
       if elements = chunk then
         (case+ _walk_units(data, offset + text_len, offset, 0, remaining) of
          | ~TextWalkedAt(at) => @(WalkText(), at)
          | ~TextWalkedEnded(total) => _in_chunk(data, rest, chunk, elements, remaining - total, self))
       else _in_chunk(data, rest, chunk, elements, remaining, self)
     | $X.xml_element(_, _, _, _) =>
       if elements = chunk then (if remaining = 0 then @(WalkEmptyText(), self) else @(WalkNothing(), 0))
       else _in_chunk(data, rest, chunk, elements + 1, remaining, self))

(* The assertion that may start at cfi[at]: for a '[' at at, its value
   cfi[value_start, value_end) (up to a ';') and the place past its ']';
   else nothing, three times at *)
fn _assertion_at {cl:agz}{cn:pos}{until:nat | until <= cn}{at:nat | at <= until}
  (cfi: !$A.borrow(byte, cl, cn), until: int until, at: int at)
  : [value_start,value_end,stop:int | at <= value_start; value_start <= value_end; value_end <= stop; stop <= until] @(int value_start, int value_end, int stop) =
  if at >= until then @(at, at, at)
  else if _byte(cfi, at) = 91 then let
    val stop = _assertion_close(cfi, until, at + 1)
    val value_end = _value_end(cfi, until, at + 1)
  in if value_end <= stop then @(at + 1, value_end, stop) else @(at + 1, stop, stop) end
  else @(at, at, at)

(* Whether element attrs has the id the assertion cfi[value_start, value_end) names *)
fn _has_id {l:agz}{n:pos}{cl:agz}{cn:pos}{size:nat}{until:nat | until <= cn}{value_start,value_end:nat | value_start <= value_end; value_end <= until}
  (data: !$A.borrow(byte, l, n), attrs: !$X.xml_attr_list(n, size), cfi: !$A.borrow(byte, cl, cn), until: int until,
   value_start: int value_start, value_end: int value_end): bool = let
  val @(value_offset, value_len) = _id_of(data, attrs)
in _same_value(data, value_offset, value_len, 0, cfi, value_end, value_start) end

(* Past the '^' at at and the byte it escapes *)
fn _skip_pair {stop:nat}{at:nat | at < stop} (stop: int stop, at: int at): [next:int | at < next; next <= stop] int next =
  if at + 1 < stop then at + 2 else stop

(* The offset ":" and its digits at cfi[at], else 0 *)
fn _offset_at {cl:agz}{cn:pos}{until:nat | until <= cn}{at:nat | at <= until}
  (cfi: !$A.borrow(byte, cl, cn), until: int until, at: int at): Nat =
  if at >= until then 0
  else if _byte(cfi, at) = 58 then let val @(offset, _) = _number(cfi, until, at + 1, 0) in offset end
  else 0

(* The path cfi[at, until) from the element self, whose children are nodes.
   An [id] that is not the one of the element a step reaches is a result of
   WalkLookForId and the assertion's start, for cfi_resolve to look for. A step is "/" and a number, then "[id]" for an element or
   ":" and an offset, then "[before,after]" and "[;s=b]" for text, which
   are read and ignored. *)
fun _resolve_list {l:agz}{n:pos}{cl:agz}{cn:pos}{size:nat}{until:nat | until <= cn}{at:nat | at <= until} .<until - at, 3, size, 0>.
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), self: Int,
   cfi: !$A.borrow(byte, cl, cn), until: int until, at: int at): @(walk_kind, Int) =
  if at >= until then @(WalkElement(), self)
  else let val c = _byte(cfi, at) in
    if c = 47 then let
      val @(step, stop1) = _number(cfi, until, at + 1, 0)
      val @(value_start, value_end, stop2) = _assertion_at(cfi, until, stop1)
    in
      if nmod(step, 2) = 0 && step >= 2 then
        _resolve_element(data, nodes, self, ndiv(step, 2), value_start, value_end, stop2, cfi, until, at)
      else _in_chunk(data, nodes, (if step >= 1 then ndiv(step - 1, 2) else 0): Nat, 0, _offset_at(cfi, until, stop2), self)
    end
    else if c = 33 then @(WalkNothing(), 0)
    else if c = 58 then @(WalkNothing(), 0)
    else @(WalkElement(), self)
  end

(* The element number index (counting from 1) of nodes, and the rest of
   the steps from it; the number just past the last is the virtual place
   after it *)
and _resolve_element {l:agz}{n:pos}{cl:agz}{cn:pos}{size:nat}{until:nat | until <= cn}{at:nat | at < until}{after:int | at < after; after <= until}{index:nat}{value_start,value_end:nat | value_start <= value_end; value_end <= after} .<until - at, 2, size, 0>.
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), self: Int, index: int index,
   value_start: int value_start, value_end: int value_end, after: int after, cfi: !$A.borrow(byte, cl, cn), until: int until, at: int at): @(walk_kind, Int) =
  case+ nodes of
  | $X.xml_nodes_nil() => if index = 1 then (if after >= until then @(WalkEmptyText(), self) else @(WalkNothing(), 0)) else @(WalkNothing(), 0)
  | $X.xml_nodes_cons(node, rest) =>
    (case+ node of
     | $X.xml_text(_, _) => _resolve_element(data, rest, self, index, value_start, value_end, after, cfi, until, at)
     | $X.xml_element(name_offset, _, attrs, children) =>
       if index > 1 then _resolve_element(data, rest, self, index - 1, value_start, value_end, after, cfi, until, at)
       else if value_end <= value_start then _resolve_list(data, children, name_offset, cfi, until, after)
       else if _has_id(data, attrs, cfi, until, value_start, value_end) then _resolve_list(data, children, name_offset, cfi, until, after)
       else @(WalkLookForId(), value_start))

(* fixture: whether-a-walk-found-something-a *)
(* Whether a walk found something (a place or an id to look for) *)
fn _walk_found (kind: walk_kind): bool =
  case+ kind of
  | WalkElement() => true
  | WalkText() => true
  | WalkEmptyText() => true
  | WalkLookForId() => true
  | WalkNothing() => false

(* The first element of nodes, in document order and inside, whose id is
   the assertion cfi[value_start, value_end): the steps from it are
   cfi[after, until). A result of WalkLookForId is returned as it is: the steps
   after the element found have an id of their own to look for. *)
fun _find_id_list {l:agz}{n:pos}{cl:agz}{cn:pos}{size:nat}{until:nat | until <= cn}{after:nat | after <= until}{value_start,value_end:nat | value_start <= value_end; value_end <= after} .<size, 1>.
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size),
   cfi: !$A.borrow(byte, cl, cn), until: int until, after: int after, value_start: int value_start, value_end: int value_end): @(walk_kind, Int) =
  case+ nodes of
  | $X.xml_nodes_nil() => @(WalkNothing(), 0)
  | $X.xml_nodes_cons(node, rest) => let
      val found = _find_id_node(data, node, cfi, until, after, value_start, value_end)
    in
      if _walk_found(found.0) then found
      else _find_id_list(data, rest, cfi, until, after, value_start, value_end)
    end

and _find_id_node {l:agz}{n:pos}{cl:agz}{cn:pos}{size:pos}{until:nat | until <= cn}{after:nat | after <= until}{value_start,value_end:nat | value_start <= value_end; value_end <= after} .<size, 0>.
  (data: !$A.borrow(byte, l, n), node: !$X.xml_node(n, size),
   cfi: !$A.borrow(byte, cl, cn), until: int until, after: int after, value_start: int value_start, value_end: int value_end): @(walk_kind, Int) =
  case+ node of
  | $X.xml_text(_, _) => @(WalkNothing(), 0)
  | $X.xml_element(name_offset, _, attrs, children) =>
    if _has_id(data, attrs, cfi, until, value_start, value_end) then let
      val here = _resolve_list(data, children, name_offset, cfi, until, after)
    in
      if _walk_found(here.0) then here
      else _find_id_list(data, children, cfi, until, after, value_start, value_end)
    end
    else _find_id_list(data, children, cfi, until, after, value_start, value_end)

(* The first element of the top level is the document element: the steps
   start in it *)
fun _resolve_root {l:agz}{n:pos}{cl:agz}{cn:pos}{size:nat}{until:nat | until <= cn}{from:nat | from <= until} .<size>.
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size),
   cfi: !$A.borrow(byte, cl, cn), until: int until, from: int from): @(walk_kind, Int) =
  case+ nodes of
  | $X.xml_nodes_nil() => @(WalkNothing(), 0)
  | $X.xml_nodes_cons(node, rest) =>
    (case+ node of
     | $X.xml_text(_, _) => _resolve_root(data, rest, cfi, until, from)
     | $X.xml_element(name_offset, _, _, children) => _resolve_list(data, children, name_offset, cfi, until, from))

(* A result of WalkLookForId looks for the id and goes on from there, again for
   each id that does not match; each time the steps are further on, so
   fuel (the length of the steps) is enough *)
fun _settle {l:agz}{n:pos}{cl:agz}{cn:pos}{size:nat}{until:nat | until <= cn}{fuel:nat} .<fuel>.
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), cfi: !$A.borrow(byte, cl, cn), until: int until,
   kind: walk_kind, place: Int, fuel: int fuel): cfi_place =
  case+ kind of
  | WalkElement() => CfiElement(place)
  | WalkText() => CfiText(place)
  | WalkEmptyText() => CfiEmptyText(place)
  | WalkNothing() => CfiNoPlace()
  | WalkLookForId() =>
    if fuel <= 0 then CfiNoPlace()
    else if place < 1 then CfiNoPlace()
    else if place > until then CfiNoPlace()
    else let
      val @(value_start, value_end, after) = _assertion_at(cfi, until, place - 1)
      val @(again_kind, again_place) = _find_id_list(data, nodes, cfi, until, after, value_start, value_end)
    in _settle(data, nodes, cfi, until, again_kind, again_place, fuel - 1) end

(* The position of the steps cfi[from, until) in the chapter (a "!"
   before from is the caller's: cfi_split): CfiElement and an element's name
   offset, CfiText and a byte position in text, CfiEmptyText and the name offset
   of the element when the steps point at no text of it, CfiNoPlace when
   they point at nothing (no such step, an offset past the text, an
   indirection or an offset on an element). An [id] that is not the one of
   the element its step reaches is looked for in the chapter, and the
   steps after it go on from the element found. Text assertions, side
   bias and spatial or temporal offsets are not used to find the place. *)
#pub fn cfi_resolve {l:agz}{n:pos}{cl:agz}{cn:pos}{size:nat}{until:nat | until <= cn}{from:nat | from <= until}
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), cfi: !$A.borrow(byte, cl, cn), until: int until, from: int from): cfi_place

implement cfi_resolve (data, nodes, cfi, until, from) =
  let val @(kind, place) = _resolve_root(data, nodes, cfi, until, from) in _settle(data, nodes, cfi, until, kind, place, until) end

(* ============================================================
   The whole identifier: wrapper, spine step, ranges
   ============================================================ *)

(* Text t at buf[at..) *)
fun _put_text {bl:agz}{bn:pos}{m:nat}{at:nat | at <= bn + 1}{i:nat | i <= m} .<m - i>.
  (buf: !$A.arr(byte, bl, bn), cap: int bn, at: int at, text: string m, m: int m, i: int i): [next:nat | next <= bn + 1] int next =
  if i >= m then at
  else _put_text(buf, cap, _put(buf, cap, at, $AR.byte_of_char(string_get_at(text, i))), text, m, i + 1)

(* "/6/", the spine item's step 2 * (index + 1), its idref as an
   assertion when it has one (idref data[offset, offset + idref_len)), and
   "!": the part of a CFI that names the chapter. The package holds the
   idref and the index (the spine is its third child: metadata, manifest,
   spine, as EPUB's package document orders them). CfiSpineNoRoom when it does
   not fit. *)
(* "[idref]" unless it is empty *)
fn _put_idref {bl:agz}{bn:pos}{l:agz}{n:pos}{offset,idref_len:nat | offset + idref_len <= n}{at:nat | at <= bn + 1}
  (buf: !$A.arr(byte, bl, bn), cap: int bn, at: int at, idref: !$A.borrow(byte, l, n), offset: int offset, idref_len: int idref_len)
  : [next:nat | next <= bn + 1] int next =
  if idref_len <= 0 then at
  else let
    val at_open = _put(buf, cap, at, 91)
    val at_value = _put_value(buf, cap, at_open, idref, offset, idref_len, 0)
  in _put(buf, cap, at_value, 93) end

#pub fn cfi_put_spine {bl:agz}{bn:pos}{l:agz}{n:pos}{offset,idref_len:nat | offset + idref_len <= n}{at:nat | at <= bn}
  (buf: !$A.arr(byte, bl, bn), cap: int bn, at: int at, index: Nat, idref: !$A.borrow(byte, l, n), offset: int offset, idref_len: int idref_len)
  : cfi_spine_written(bn)

implement cfi_put_spine (buf, cap, at, index, idref, offset, idref_len) = let
  val at1 = _put_text(buf, cap, at, "/6/", 3, 0)
  val at2 = _put_number(buf, cap, at1, 2 * (index + 1))
  val at3 = _put_idref(buf, cap, at2, idref, offset, idref_len)
  val at4 = _put(buf, cap, at3, 33)
in if at4 > cap then CfiSpineNoRoom() else CfiSpineWritten(at4) end

(* "epubcfi(", the spine step, the steps to position and ")": the CFI of a
   place, written at buf[0, length): CfiNowhere when the position is
   nowhere, CfiNoRoom when the identifier does not fit *)
#pub fn cfi_make {l:agz}{n:pos}{size:nat}{bl:agz}{bn:pos}{il:agz}{idref_size:pos}{offset,idref_len:nat | offset + idref_len <= idref_size}
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), position: Nat, index: Nat,
   idref: !$A.borrow(byte, il, idref_size), offset: int offset, idref_len: int idref_len, buf: !$A.arr(byte, bl, bn), cap: int bn)
  : cfi_written(bn)

implement cfi_make (data, nodes, position, index, idref, offset, idref_len, buf, cap) = let
  val at1 = _put_text(buf, cap, 0, "epubcfi(", 8, 0)
in
  if at1 > cap then CfiNoRoom()
  else
    (case+ cfi_put_spine(buf, cap, at1, index, idref, offset, idref_len) of
     | ~CfiSpineNoRoom() => CfiNoRoom()
     | ~CfiSpineWritten(at2) =>
       (case+ cfi_of_at(data, nodes, position, buf, cap, at2) of
        | ~CfiNowhere() => CfiNowhere()
        | ~CfiNoRoom() => CfiNoRoom()
        | ~CfiWritten(at3) => let val at4 = _put(buf, cap, at3, 41) in if at4 > cap then CfiNoRoom() else CfiWritten(at4) end))
end

(* buf[at..) := source[from, until) *)
fun _put_array {bl:agz}{bn:pos}{sl:agz}{sn:pos}{until:nat | until <= sn}{at:nat | at <= bn + 1}{from:nat | from <= until} .<until - from>.
  (buf: !$A.arr(byte, bl, bn), cap: int bn, at: int at, source: !$A.arr(byte, sl, sn), until: int until, from: int from)
  : [next:nat | next <= bn + 1] int next =
  if from >= until then at
  else _put_array(buf, cap, _put(buf, cap, at, $AR.low_byte(byte2int0($A.get<byte>(source, from)))), source, until, from + 1)

(* How many bytes the two arrays share from the start, up to limit *)
fun _common {al:agz}{an:pos}{bl:agz}{bn:pos}{limit:nat | limit <= an; limit <= bn}{i:nat | i <= limit} .<limit - i>.
  (first: !$A.arr(byte, al, an), second: !$A.arr(byte, bl, bn), limit: int limit, i: int i): [stop:nat | i <= stop; stop <= limit] int stop =
  if i >= limit then i
  else if byte2int0($A.get<byte>(first, i)) = byte2int0($A.get<byte>(second, i)) then _common(first, second, limit, i + 1)
  else i

(* The last '/' of first[0, from) at or before from - 1, or 0 *)
fun _last_slash {al:agz}{an:pos}{from:nat | from <= an}{i:nat | i <= from} .<i>.
  (first: !$A.arr(byte, al, an), from: int from, i: int i): [stop:nat | stop <= from] int stop =
  if i <= 0 then 0
  else if byte2int0($A.get<byte>(first, i - 1)) = 47 then i - 1
  else _last_slash(first, from, i - 1)

(* "epubcfi(P,S,E)" for a selection from start to end in the chapter: P
   the spine step and the steps the two share, S the rest of the start's
   steps and E the rest of the end's (the specification's range, which
   is what Readium's annotations hold too, the wrapper and the spine step
   taken off). cap is at most 1048576 for the two paths made on the way;
   the answers are cfi_make's (CfiNowhere when either end is nowhere). *)
#pub fn cfi_make_range {l:agz}{n:pos}{size:nat}{bl:agz}{bn:pos | bn <= 1048576}{il:agz}{idref_size:pos}{offset,idref_len:nat | offset + idref_len <= idref_size}
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), start: Nat, finish: Nat, index: Nat,
   idref: !$A.borrow(byte, il, idref_size), offset: int offset, idref_len: int idref_len, buf: !$A.arr(byte, bl, bn), cap: int bn)
  : cfi_written(bn)

fn _range_into {bl:agz}{bn:pos}{il:agz}{idref_size:pos}{sl:agz}{fl:agz}{offset,idref_len:nat | offset + idref_len <= idref_size}
  {start_len,finish_len:nat | start_len <= bn; finish_len <= bn}
  (buf: !$A.arr(byte, bl, bn), cap: int bn, index: Nat, idref: !$A.borrow(byte, il, idref_size), offset: int offset, idref_len: int idref_len,
   start_steps: !$A.arr(byte, sl, bn), start_len: int start_len, finish_steps: !$A.arr(byte, fl, bn), finish_len: int finish_len)
  : cfi_written(bn) = let
  val limit = (if start_len <= finish_len then start_len else finish_len): [m:nat | m <= start_len; m <= finish_len] int m
  val shared = _common(start_steps, finish_steps, limit, 0)
  (* the shared bytes end at a step when each of the two ends or goes on with '/' *)
  val at_step = (if shared >= start_len then true else byte2int0($A.get<byte>(start_steps, shared)) = 47)
  val at_step_finish = (if shared >= finish_len then true else byte2int0($A.get<byte>(finish_steps, shared)) = 47)
  val split = (if at_step && at_step_finish then shared else _last_slash(start_steps, start_len, shared)): Nat
  val split_start = (if split <= start_len then split else start_len): [s:nat | s <= start_len] int s
  val split_finish = (if split <= finish_len then split else finish_len): [s:nat | s <= finish_len] int s
  val at1 = _put_text(buf, cap, 0, "epubcfi(", 8, 0)
in
  if at1 > cap then CfiNoRoom()
  else
    (case+ cfi_put_spine(buf, cap, at1, index, idref, offset, idref_len) of
     | ~CfiSpineNoRoom() => CfiNoRoom()
     | ~CfiSpineWritten(at2) => let
         val at3 = _put_array(buf, cap, at2, start_steps, split_start, 0)
         val at4 = _put(buf, cap, at3, 44)
         val at5 = _put_array(buf, cap, at4, start_steps, start_len, split_start)
         val at6 = _put(buf, cap, at5, 44)
         val at7 = _put_array(buf, cap, at6, finish_steps, finish_len, split_finish)
         val at8 = _put(buf, cap, at7, 41)
       in if at8 > cap then CfiNoRoom() else CfiWritten(at8) end)
end

(* The range from the two ends' answers: nowhere when either is, no room
   when either does not fit, else the range *)
fn _range_of {bl:agz}{bn:pos}{il:agz}{idref_size:pos}{sl:agz}{fl:agz}{offset,idref_len:nat | offset + idref_len <= idref_size}
  (buf: !$A.arr(byte, bl, bn), cap: int bn, index: Nat, idref: !$A.borrow(byte, il, idref_size), offset: int offset, idref_len: int idref_len,
   start_steps: !$A.arr(byte, sl, bn), start_written: cfi_written(bn), finish_steps: !$A.arr(byte, fl, bn), finish_written: cfi_written(bn))
  : cfi_written(bn) =
  case+ start_written of
  | ~CfiNowhere() =>
    (case+ finish_written of
     | ~CfiWritten(_) => CfiNowhere()
     | ~CfiNowhere() => CfiNowhere()
     | ~CfiNoRoom() => CfiNowhere())
  | ~CfiNoRoom() =>
    (case+ finish_written of
     | ~CfiWritten(_) => CfiNoRoom()
     | ~CfiNowhere() => CfiNowhere()
     | ~CfiNoRoom() => CfiNoRoom())
  | ~CfiWritten(start_len) =>
    (case+ finish_written of
     | ~CfiNowhere() => CfiNowhere()
     | ~CfiNoRoom() => CfiNoRoom()
     | ~CfiWritten(finish_len) =>
       _range_into(buf, cap, index, idref, offset, idref_len, start_steps, start_len, finish_steps, finish_len))

implement cfi_make_range (data, nodes, start, finish, index, idref, offset, idref_len, buf, cap) = let
  val start_steps = $A.alloc<byte>(cap)
  val finish_steps = $A.alloc<byte>(cap)
  val start_written = cfi_of(data, nodes, start, start_steps, cap)
  val finish_written = cfi_of(data, nodes, finish, finish_steps, cap)
  val written = _range_of(buf, cap, index, idref, offset, idref_len, start_steps, start_written, finish_steps, finish_written)
  val () = $A.free<byte>(start_steps)
  val () = $A.free<byte>(finish_steps)
in written end

(* ---------------- reading an identifier ---------------- *)

(* The steps inside "epubcfi(" and ")" (all of cfi[0, len) when it has no
   wrapper) as [start, stop) *)
#pub fn cfi_body {cl:agz}{cn:pos}{len:nat | len <= cn}
  (cfi: !$A.borrow(byte, cl, cn), len: int len): [start,stop:nat | start <= stop; stop <= len] @(int start, int stop)

implement cfi_body (cfi, len) =
  if len < 9 then @(0, len)
  else if _byte(cfi, 0) = 101 && _byte(cfi, 1) = 112 && _byte(cfi, 2) = 117 && _byte(cfi, 3) = 98
    && _byte(cfi, 4) = 99 && _byte(cfi, 5) = 102 && _byte(cfi, 6) = 105 && _byte(cfi, 7) = 40 then
    (if _byte(cfi, len - 1) = 41 then @(8, len - 1) else @(0, len))
  else @(0, len)

(* The spine item step of cfi[start, stop): "/6/N", an assertion and "!"
   give N (the item is N / 2 - 1 of the spine, counting from 0) and the
   place after the "!"; any other beginning gives CfiNotSpine and start *)
#pub fn cfi_spine {cl:agz}{cn:pos}{stop:nat | stop <= cn}{start:nat | start <= stop}
  (cfi: !$A.borrow(byte, cl, cn), start: int start, stop: int stop): [after:int | start <= after; after <= stop] @(cfi_spine_step, int after)

implement cfi_spine (cfi, start, stop) =
  if start + 3 > stop then @(CfiNotSpine(), start)
  else if _byte(cfi, start) <> 47 then @(CfiNotSpine(), start)
  else if _byte(cfi, start + 1) <> 54 then @(CfiNotSpine(), start)
  else if _byte(cfi, start + 2) <> 47 then @(CfiNotSpine(), start)
  else let
    val @(step, stop1) = _number(cfi, stop, start + 3, 0)
    val @(_, _, stop2) = _assertion_at(cfi, stop, stop1)
  in
    if stop2 < stop then (if _byte(cfi, stop2) = 33 then @(CfiSpineItem(step), stop2 + 1) else @(CfiNotSpine(), start)) else @(CfiNotSpine(), start)
  end

(* The second top-level comma of "P,S,E" after the first one at first (not
   in an assertion or escaped): both, or only the one *)
fun _second_comma {cl:agz}{cn:pos}{start,first:nat | start <= first; first < cn}{stop:nat | stop <= cn; first < stop}{at:nat | at <= stop} .<stop - at>.
  (cfi: !$A.borrow(byte, cl, cn), start: int start, first: int first, stop: int stop, at: int at): comma_pair(start, stop) =
  if at >= stop then CommasOne()
  else let val c = _byte(cfi, at) in
    if c = 94 then _second_comma(cfi, start, first, stop, _skip_pair(stop, at))
    else if c = 91 then _second_comma(cfi, start, first, stop, _assertion_close(cfi, stop, at + 1))
    else if c = 44 then (if first < at then CommasTwo(first, at) else _second_comma(cfi, start, first, stop, at + 1))
    else _second_comma(cfi, start, first, stop, at + 1)
  end

(* The top-level commas of "P,S,E" in cfi[at, stop), from the start start *)
fun _commas {cl:agz}{cn:pos}{start:nat}{stop:nat | stop <= cn}{at:nat | start <= at; at <= stop} .<stop - at>.
  (cfi: !$A.borrow(byte, cl, cn), start: int start, stop: int stop, at: int at): comma_pair(start, stop) =
  if at >= stop then CommasNone()
  else let val c = _byte(cfi, at) in
    if c = 94 then _commas(cfi, start, stop, _skip_pair(stop, at))
    else if c = 91 then _commas(cfi, start, stop, _assertion_close(cfi, stop, at + 1))
    else if c = 44 then _second_comma(cfi, start, at, stop, at + 1)
    else _commas(cfi, start, stop, at + 1)
  end

(* Whether cfi[0, len) (with its "epubcfi(...)" wrapper or without) is a range "P,S,E": an imported one is then a highlight, else a
   bookmark (quire#904, keyword: cfi-import) *)
#pub fn cfi_is_range {cl:agz}{cn:pos}{len:nat | len <= cn} (cfi: !$A.borrow(byte, cl, cn), len: int len): bool

implement cfi_is_range (cfi, len) = let
  val @(start, stop) = cfi_body(cfi, len)
in
  case+ _commas(cfi, start, stop, start) of
  | ~CommasNone() => false
  | ~CommasOne() => false
  | ~CommasTwo(_, _) => true
end

(* cfi[from, until) is copied to joined[at..) *)
fun _copy_into {jl:agz}{jn:pos}{cl:agz}{cn:pos}{until:nat | until <= cn}{at:nat | at <= jn}{from:nat | from <= until} .<until - from>.
  (joined: !$A.arr(byte, jl, jn), size: int jn, at: int at, cfi: !$A.borrow(byte, cl, cn), until: int until, from: int from): [next:nat | next <= jn] int next =
  if from >= until then at
  else if at >= size then at
  else let val () = $A.write_byte(joined, at, _byte(cfi, from)) in _copy_into(joined, size, at + 1, cfi, until, from + 1) end

(* The place of the steps of cfi[first_lo, first_hi) and then cfi[second_lo, second_hi) joined *)
fn _resolve_joined {l:agz}{n:pos}{size:nat}{cl:agz}{cn:pos}{len:pos | len <= cn; len <= 1048576}{first_lo,first_hi,second_lo,second_hi:nat | first_lo <= first_hi; first_hi <= len; second_lo <= second_hi; second_hi <= len}
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), cfi: !$A.borrow(byte, cl, cn), len: int len,
   first_lo: int first_lo, first_hi: int first_hi, second_lo: int second_lo, second_hi: int second_hi): cfi_place = let
  val joined = $A.alloc<byte>(len)
  val first_end = _copy_into(joined, len, 0, cfi, first_hi, first_lo)
  val joined_len = _copy_into(joined, len, first_end, cfi, second_hi, second_lo)
  val @(joined_frozen, joined_bytes) = $A.freeze<byte>(joined)
  val @(spine, after) = cfi_spine(joined_bytes, 0, joined_len)
  val () = (case+ spine of ~CfiSpineItem(_) => () | ~CfiNotSpine() => ())
  val found = cfi_resolve(data, nodes, joined_bytes, joined_len, after)
  val () = $A.drop<byte>(joined_frozen, joined_bytes)
  val () = $A.free<byte>($A.thaw<byte>(joined_frozen))
in found end

(* A place as both ends of a range *)
fn _twice (place: cfi_place): @(cfi_place, cfi_place) =
  case+ place of
  | ~CfiElement(offset) => @(CfiElement(offset), CfiElement(offset))
  | ~CfiText(offset) => @(CfiText(offset), CfiText(offset))
  | ~CfiEmptyText(offset) => @(CfiEmptyText(offset), CfiEmptyText(offset))
  | ~CfiNoPlace() => @(CfiNoPlace(), CfiNoPlace())

(* The places of a CFI in the chapter its spine step names (the caller
   found the chapter by cfi_spine): the start and the end of a range
   "P,S,E" as a cfi_place each (cfi_resolve's), or twice the place of
   a CFI that is not a range. A CFI over 1048576 bytes is not read. *)
#pub fn cfi_resolve_range {l:agz}{n:pos}{size:nat}{cl:agz}{cn:pos}{len:pos | len <= cn}
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), cfi: !$A.borrow(byte, cl, cn), len: int len): @(cfi_place, cfi_place)

implement cfi_resolve_range (data, nodes, cfi, len) =
  if len > 1048576 then @(CfiNoPlace(), CfiNoPlace())
  else let
    val @(start, stop) = cfi_body(cfi, len)
  in
    case+ _commas(cfi, start, stop, start) of
    | ~CommasNone() => let
        val only = _resolve_joined(data, nodes, cfi, len, start, stop, stop, stop)
      in _twice(only) end
    | ~CommasOne() => @(CfiNoPlace(), CfiNoPlace())
    | ~CommasTwo(first, second) => let
        val start_place = _resolve_joined(data, nodes, cfi, len, start, first, first + 1, second)
        val finish_place = _resolve_joined(data, nodes, cfi, len, start, first, second + 1, stop)
      in @(start_place, finish_place) end
  end

(* ============================================================
   KOReader's xpointers (keyword: cfi-import, quire#1487)
   ============================================================ *)

(* An xpointer is the path crengine writes to a place of its tree (crengine/src/lvtinydom.cpp, toStringV2 and
   createXPointerV2): "/body/DocFragment[N]" is the spine item N (from 1) and stands for its html, then "/name[i]" is the
   i-th child element of that name (from 1; no index is the first), "/text()[i]" the i-th text of the element, and a last
   ".offset" the characters (code points) into that text, or the number of a child (from 0) of an element. crengine makes a
   run of white space in a text one space (but in a pre), keeps no text of white space only where a block starts or ends, and
   cuts a text of 8192 characters or more into several (_piece_end); so do the counts here. A name only an older KOReader wrote (autoBoxing, floatBox: its own boxes) names no element of the
   chapter, so it is no place. *)

(* Whether data[offset, offset + m) is text *)
fun _bytes_are {l:agz}{n:pos}{m:nat}{offset:nat | offset + m <= n}{i:nat | i <= m} .<m - i>.
  (data: !$A.borrow(byte, l, n), offset: int offset, text: string m, m: int m, i: int i): bool =
  if i >= m then true
  else if _byte(data, offset + i) <> $AR.byte_of_char(string_get_at(text, i)) then false
  else _bytes_are(data, offset, text, m, i + 1)

(* Whether the name data[offset, offset + name_len) is text *)
fn _name_is {l:agz}{n:pos}{m:nat}{offset,name_len:nat | offset + name_len <= n}
  (data: !$A.borrow(byte, l, n), offset: int offset, name_len: int name_len, text: string m): bool = let
  val text_len = g1u2i(string1_length(text))
in if name_len = text_len then _bytes_are(data, offset, text, text_len, 0) else false end

(* Whether data[offset, offset + len) and pointer[at, at + len) are the same bytes *)
fun _same_name {l:agz}{n:pos}{cl:agz}{cn:pos}{offset,at,len:nat | offset + len <= n; at + len <= cn}{i:nat | i <= len} .<len - i>.
  (data: !$A.borrow(byte, l, n), offset: int offset, pointer: !$A.borrow(byte, cl, cn), at: int at, len: int len, i: int i): bool =
  if i >= len then true
  else if _byte(data, offset + i) <> _byte(pointer, at + i) then false
  else _same_name(data, offset, pointer, at, len, i + 1)

(* The letter c in lower case *)
fn _lower_case (c: int): int = if c < 65 then c else if c > 90 then c else c + 32

(* The same but for the case of their letters *)
fun _same_letters {l:agz}{n:pos}{cl:agz}{cn:pos}{offset,at,len:nat | offset + len <= n; at + len <= cn}{i:nat | i <= len} .<len - i>.
  (data: !$A.borrow(byte, l, n), offset: int offset, pointer: !$A.borrow(byte, cl, cn), at: int at, len: int len, i: int i): bool =
  if i >= len then true
  else if _lower_case(_byte(data, offset + i)) <> _lower_case(_byte(pointer, at + i)) then false
  else _same_letters(data, offset, pointer, at, len, i + 1)

fn _is_space (c: int): bool = c = 32 || c = 9 || c = 10 || c = 13

(* The names of the elements crengine makes blocks, and of those it makes inline blocks: every element of its table (include/fb2def.h,
   the defaults of include/dtddef.h) as the rules of cr3gui/data/html5.css and epub.css for a bare name change it, at koreader/crengine
   1243d3359bcacb99f8ed1d57e86b67a1d3ff98c3; not here: its own boxes, and the elements it hides (HIDDEN_ELEMENTS) or keeps inline *)
#define FLOW_BLOCKS "html body hr form pre blockquote div h1 h2 h3 h4 h5 h6 p output section ol ul li dl dt dd"
#define TABLE_BLOCKS "table caption colgroup col thead tbody tfoot tr th td"
#define PAGE_BLOCKS "address article aside canvas fieldset figcaption figure footer header hgroup legend main nav noscript video center dir menu multicol noframes search listing textarea plaintext xmp"
#define WIDGET_BLOCKS "details dialog summary frame frameset iframe select applet optgroup map track keygen audio source"
#define FB2_BLOCKS "FictionBook annotation author coverpage epigraph part poem stanza city date email history id isbn keywords lang nickname publisher sequence subtitle v version year"
#define FB2_DASHED_BLOCKS "document-info empty-line publish-info src-title-info title-info book-name book-title custom-info home-page program-used src-lang src-ocr src-url text-author"
#define INLINE_BLOCKS "button marquee input"
(* Those of the blocks whose white space crengine keeps, as a pre's *)
#define PRE_LIKE_BLOCKS "listing textarea plaintext xmp"

(* The names of the elements crengine hides (display: none), which are neither block nor inline: those of cr3gui/data/html5.css, then
   those of its table (include/fb2def.h) html5.css has no rule for, at the commit above *)
#define HIDDEN_ELEMENTS "area base basefont datalist head link meta noembed param script style template title bgsound binary description genre stylesheet"

(* The names of the elements crengine keeps plainly inline: with text and inline in its table (XS_TAG1I, include/fb2def.h), given no
   display and no float by html5.css and epub.css, and no case of their own in its code (keyword cfi-import, #1487), at the commit above.
   A name that is not here is not taken for one: beside it no later child or text is counted *)
#define PLAIN_INLINES "a b big code em font i nobr s small strike strong tt u abbr acronym bdi bdo blink br cite data del dfn emphasis ins kbd label mark q samp slot spacer span sub sup time var meter progress wbr"

(* The elements it gives no text (allow_text false there): a table, its columns, its bodies and its rows, each with the only children it
   does not box (initTableRendMethods, lvtinydom.cpp), and the others *)
#define TABLE_PARTS "caption colgroup col thead tbody tfoot tr"
#define ROW_GROUPS "thead tbody tfoot"
#define ROW_PARTS "th td"
#define TABLE_INSIDES "caption colgroup col thead tbody tfoot tr th td"
#define TEXTLESS_ELEMENTS "html head applet track input keygen audio source FictionBook annotation author coverpage epigraph part poem stanza document-info empty-line publish-info src-title-info title-info img image embed"

(* Past the first space of names[at, m), or m when it has none *)
fun _next_name {m:nat}{at:nat | at < m} .<m - at>. (names: string m, m: int m, at: int at): [next:int | at < next; next <= m] int next =
  if $AR.byte_of_char(string_get_at(names, at)) = 32 then at + 1
  else if at + 1 >= m then m
  else _next_name(names, m, at + 1)

(* Whether names[at + i, at + name_len) is data[offset + i, offset + name_len), and a space or the end of names follows it *)
fun _name_at {l:agz}{n:pos}{m:nat}{offset,name_len:nat | offset + name_len <= n}{at:nat | at + name_len <= m}{i:nat | i <= name_len} .<name_len - i>.
  (data: !$A.borrow(byte, l, n), offset: int offset, name_len: int name_len, names: string m, m: int m, at: int at, i: int i): bool =
  if i >= name_len then
    (if at + name_len >= m then true else $AR.byte_of_char(string_get_at(names, at + name_len)) = 32)
  else if _byte(data, offset + i) <> $AR.byte_of_char(string_get_at(names, at + i)) then false
  else _name_at(data, offset, name_len, names, m, at, i + 1)

fun _name_from {l:agz}{n:pos}{m:nat}{offset,name_len:nat | offset + name_len <= n}{at:nat | at <= m} .<m - at>.
  (data: !$A.borrow(byte, l, n), offset: int offset, name_len: int name_len, names: string m, m: int m, at: int at): bool =
  if at + name_len > m then false
  else if _name_at(data, offset, name_len, names, m, at, 0) then true
  else if at >= m then false
  else _name_from(data, offset, name_len, names, m, _next_name(names, m, at))

(* Whether the name data[offset, offset + name_len) is one of names, which a space parts *)
fn _name_among {l:agz}{n:pos}{m:nat}{offset,name_len:nat | offset + name_len <= n}
  (data: !$A.borrow(byte, l, n), offset: int offset, name_len: int name_len, names: string m): bool =
  _name_from(data, offset, name_len, names, g1u2i(string1_length(names)), 0)

(* Whether an element is a block, by its name: white space beside it is no text *)
fn _is_block {l:agz}{n:pos}{offset,name_len:nat | offset + name_len <= n}
  (data: !$A.borrow(byte, l, n), offset: int offset, name_len: int name_len): bool =
  if _name_among(data, offset, name_len, FLOW_BLOCKS) then true
  else if _name_among(data, offset, name_len, TABLE_BLOCKS) then true
  else if _name_among(data, offset, name_len, PAGE_BLOCKS) then true
  else if _name_among(data, offset, name_len, WIDGET_BLOCKS) then true
  else if _name_among(data, offset, name_len, FB2_BLOCKS) then true
  else _name_among(data, offset, name_len, FB2_DASHED_BLOCKS)

(* Whether white space at the start of an element is no text, by its name: a block or an inline block *)
fn _opens_block {l:agz}{n:pos}{offset,name_len:nat | offset + name_len <= n}
  (data: !$A.borrow(byte, l, n), offset: int offset, name_len: int name_len): bool =
  if _is_block(data, offset, name_len) then true else _name_among(data, offset, name_len, INLINE_BLOCKS)

(* Whether data[offset + i, offset + m) is text, whatever the case of its letters *)
fun _letters_are {l:agz}{n:pos}{m:nat}{offset:nat | offset + m <= n}{i:nat | i <= m} .<m - i>.
  (data: !$A.borrow(byte, l, n), offset: int offset, text: string m, m: int m, i: int i): bool =
  if i >= m then true
  else if _lower_case(_byte(data, offset + i)) <> $AR.byte_of_char(string_get_at(text, i)) then false
  else _letters_are(data, offset, text, m, i + 1)

(* Whether the name of an attribute, data[offset, offset + name_len), is text: crengine makes it lower case (m_citags, lvxml.cpp), but an
   element's name with an upper case letter is not known here *)
fn _attribute_is {l:agz}{n:pos}{m:nat}{offset,name_len:nat | offset + name_len <= n}
  (data: !$A.borrow(byte, l, n), offset: int offset, name_len: int name_len, text: string m): bool = let
  val text_len = g1u2i(string1_length(text))
in if name_len = text_len then _letters_are(data, offset, text, text_len, 0) else false end

(* The same with its prefix aside (epub:type) *)
fn _local_attribute_is {l:agz}{n:pos}{m:nat}{offset,name_len:nat | offset + name_len <= n}
  (data: !$A.borrow(byte, l, n), offset: int offset, name_len: int name_len, text: string m): bool = let
  val text_len = g1u2i(string1_length(text))
  val prefix_len = name_len - text_len
in
  if prefix_len < 0 then false
  else if prefix_len = 0 then _letters_are(data, offset, text, text_len, 0)
  else if _byte(data, offset + prefix_len - 1) <> 58 then false
  else _letters_are(data, offset + prefix_len, text, text_len, 0)
end

(* Whether one of attrs hides its element: hidden, or a type that is hidden_type ("" is none) *)
fun _hidden_by {l:agz}{n:pos}{size:nat}{m:nat} .<size>.
  (data: !$A.borrow(byte, l, n), attrs: !$X.xml_attr_list(n, size), hidden_type: string m, m: int m): bool =
  case+ attrs of
  | $X.xml_attrs_nil() => false
  | $X.xml_attrs_cons(name_offset, name_len, value_offset, value_len, rest) =>
    if _local_attribute_is(data, name_offset, name_len, "hidden") then true
    else if m <= 0 then _hidden_by(data, rest, hidden_type, m)
    else if value_len <> m then _hidden_by(data, rest, hidden_type, m)
    else if ~_local_attribute_is(data, name_offset, name_len, "type") then _hidden_by(data, rest, hidden_type, m)
    else if _letters_are(data, value_offset, hidden_type, m, 0) then true
    else _hidden_by(data, rest, hidden_type, m)

(* Whether crengine hides an element: by its name, by the attribute hidden, or as a span that is a page break or an input of type
   hidden (html5.css) *)
fn _is_hidden {l:agz}{n:pos}{offset,name_len:nat | offset + name_len <= n}{size:nat}
  (data: !$A.borrow(byte, l, n), offset: int offset, name_len: int name_len, attrs: !$X.xml_attr_list(n, size)): bool =
  if _name_among(data, offset, name_len, HIDDEN_ELEMENTS) then true
  else if _name_is(data, offset, name_len, "span") then _hidden_by(data, attrs, "pagebreak", 9)
  else if _name_is(data, offset, name_len, "input") then _hidden_by(data, attrs, "hidden", 6)
  else _hidden_by(data, attrs, "", 0)

fun _only_space {l:agz}{n:pos}{stop:nat | stop <= n}{from:nat | from <= stop} .<stop - from>.
  (data: !$A.borrow(byte, l, n), stop: int stop, from: int from): bool =
  if from >= stop then true
  else if _is_space(_byte(data, from)) then _only_space(data, stop, from + 1)
  else false

(* Whether the first of nodes is a block element *)
fn _block_first {l:agz}{n:pos}{size:nat} (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size)): bool =
  case+ nodes of
  | $X.xml_nodes_nil() => false
  | $X.xml_nodes_cons(node, _) =>
    (case+ node of
     | $X.xml_text(_, _) => false
     | $X.xml_element(name_offset, name_len, _, _) => _is_block(data, name_offset, name_len))

(* Whether crengine keeps the text data[offset, offset + text_len), followed by rest: all but white space alone where a block
   starts (at_edge: at the start of a block, or after one) or before a block; in a pre, every text *)
fn _text_kept {l:agz}{n:pos}{size:nat}{offset,text_len:nat | offset + text_len <= n}
  (data: !$A.borrow(byte, l, n), rest: !$X.xml_node_list(n, size), offset: int offset, text_len: int text_len, at_edge: bool, pre: bool): bool =
  if pre then true
  else if ~_only_space(data, offset + text_len, offset) then true
  else if at_edge then false
  else ~_block_first(data, rest)

(* The most characters of the source crengine reads into one text (TEXT_SPLIT_SIZE, crengine/src/lvxml.cpp; a reference counts the
   characters it is written in) *)
#define TEXT_SPLIT_SIZE 8192

(* The characters read for one text of data[from, limit): as many as one holds, up to stop, or the source's text ends before *)
datavtype text_window(from:int, limit:int) =
  | {stop:int | from < stop; stop <= limit} WindowFull(from, limit) of (int stop)
  | WindowEnds(from, limit)

fun _text_window {l:agz}{n:pos}{limit:nat | limit <= n}{from,at:nat | from <= at; at <= limit}{points:nat | points <= at - from} .<limit - at>.
  (data: !$A.borrow(byte, l, n), limit: int limit, from: int from, at: int at, points: int points): text_window(from, limit) =
  if points >= TEXT_SPLIT_SIZE then WindowFull(at)
  else if at >= limit then WindowEnds()
  else let
    val width = _char_width(_byte(data, at))
    val stop = (if at + width <= limit then at + width else limit): [s:int | at < s; s <= limit] int s
  in _text_window(data, limit, from, stop, points + 1) end

(* Past the last space or line end of data[from, at), or stop when it has none *)
fun _last_break {l:agz}{n:pos}{from:nat}{stop:int | from < stop; stop <= n}{at:int | from <= at; at <= stop} .<at - from>.
  (data: !$A.borrow(byte, l, n), from: int from, stop: int stop, at: int at): [after:int | from < after; after <= stop] int after =
  if at <= from then stop
  else let
    val c = _byte(data, at - 1)
  in if c = 32 || c = 10 || c = 13 then at else _last_break(data, from, stop, at - 1) end

(* Where the text crengine makes from data[from, limit), the rest of a text of the source, ends: at limit, or, once it has read
   the most characters one holds, after the last space or line end of them (LVXMLParser::ReadText) *)
fn _piece_end {l:agz}{n:pos}{limit:nat | limit <= n}{from:nat | from < limit}
  (data: !$A.borrow(byte, l, n), limit: int limit, from: int from): [stop:int | from < stop; stop <= limit] int stop =
  case+ _text_window(data, limit, from, from, 0) of
  | ~WindowFull(stop) => _last_break(data, from, stop, stop)
  | ~WindowEnds() => limit

(* The characters crengine drops at the start of the text data[from, limit), the first child of a pre when opening: its line end,
   written as it is or as a reference to a line feed (lvtinydom.cpp's _stripLeadingNewlineChar, as HTML has it) *)
fn _dropped_at_opening {l:agz}{n:pos}{limit:nat | limit <= n}{from:nat | from < limit}
  (data: !$A.borrow(byte, l, n), limit: int limit, from: int from, opening: bool): Nat =
  if ~opening then 0
  else let
    val c = _byte(data, from)
  in
    if c = 10 || c = 13 then 1
    else if c = 38 then let
      val stop = _reference_end(data, limit, from, 0)
      val out = $A.alloc<byte>(34)
      val decoded_len = decode_text(data, from, stop - from, out)
      val first = byte2int0($A.get<byte>(out, 0))
      val () = $A.free<byte>(out)
    in if decoded_len <> 1 then 0 else if first = 10 then 1 else 0 end
    else 0
  end

(* Which of crengine's texts of one text of the source was looked for: data[start, stop) and how many characters crengine drops
   at its start, or none of them, how many more to pass and whether what follows is at the start of a block *)
datavtype piece_found(n:int) =
  | {start,stop:nat | start <= stop; stop <= n} PieceAt(n) of (int start, int stop, Nat)
  | PiecesPassed(n) of (Nat, bool)

(* Text number index (from 0) of those crengine makes of data[from, limit), a text of the source followed by rest, and keeps.
   opening: it is the first child of a pre *)
fun _piece_of {l:agz}{n:pos}{size:nat}{limit:nat | limit <= n}{from:nat | from <= limit} .<limit - from>.
  (data: !$A.borrow(byte, l, n), rest: !$X.xml_node_list(n, size), limit: int limit, from: int from, index: Nat, at_edge: bool, pre: bool, opening: bool): piece_found(n) =
  if from >= limit then PiecesPassed(index, at_edge)
  else let
    val stop = _piece_end(data, limit, from)
    val kept = (if stop >= limit then _text_kept(data, rest, from, stop - from, at_edge, pre)
      else if pre then true
      else if at_edge then ~_only_space(data, stop, from)
      else true): bool
  in
    if ~kept then _piece_of(data, rest, limit, stop, index, at_edge, pre, false)
    else if index <= 0 then PieceAt(from, stop, _dropped_at_opening(data, stop, from, opening))
    else _piece_of(data, rest, limit, stop, index - 1, false, pre, false)
  end

(* The code points of the UTF-8 bytes out[at, until) *)
fun _points_of_decoded {l:agz}{size:pos}{until:nat | until <= size}{at:nat | at <= until} .<until - at>.
  (out: !$A.arr(byte, l, size), until: int until, at: int at, points: Nat): Nat =
  if at >= until then points
  else let
    val byte_value = byte2int0($A.get<byte>(out, at))
    val more = (if byte_value >= 128 && byte_value < 192 then 0 else 1): Nat
  in _points_of_decoded(out, until, at + 1, points + more) end

(* One step of text data[from, limit), as _unit_step, counted in code points *)
fn _point_step {l:agz}{n:pos}{limit:nat | limit <= n}{from:nat | from < limit}
  (data: !$A.borrow(byte, l, n), limit: int limit, from: int from)
  : [stop:int | from < stop; stop <= limit] @(int stop, Nat) = let
  val lead = _byte(data, from)
in
  if lead = 38 then let
    val stop = _reference_end(data, limit, from, 0)
    val out = $A.alloc<byte>(34)
    val decoded_len = decode_text(data, from, stop - from, out)
    val points = _points_of_decoded(out, decoded_len, 0, 0)
    val () = $A.free<byte>(out)
  in @(stop, points) end
  else let
    val width = _char_width(lead)
    val stop = (if from + width <= limit then from + width else limit): [s:int | from < s; s <= limit] int s
  in @(stop, 1) end
end

(* The byte position in data[from, limit] after target code points, points so far, a run of white space being one, or UnitsEnded
   when the text ends first. in_space: the byte before from was white space, so more of the run is passed *)
fun _position_of_points {l:agz}{n:pos}{limit:nat | limit <= n}{from:nat | from <= limit} .<limit - from>.
  (data: !$A.borrow(byte, l, n), limit: int limit, from: int from, points: Nat, target: Nat, in_space: bool): units_position(limit) =
  if from >= limit then (if points >= target then UnitsAt(from) else UnitsEnded())
  else let
    val space = _is_space(_byte(data, from))
  in
    if (if space then in_space else false) then _position_of_points(data, limit, from + 1, points, target, true)
    else if points >= target then UnitsAt(from)
    else let
      val @(stop, step_points) = _point_step(data, limit, from)
    in _position_of_points(data, limit, stop, points + step_points, target, space) end
  end

(* The column (modulo 8) count characters on from column *)
fun _columns_on {count:nat}{column:nat | column < 8} .<count>. (column: int column, count: int count): [after:nat | after < 8] int after =
  if count <= 0 then column
  else if column >= 7 then _columns_on(0, count - 1)
  else _columns_on(column + 1, count - 1)

(* One step of a pre's text data[from, limit), as _point_step, counted as crengine keeps it, and the column (modulo 8) after it:
   a tab is spaces to the next multiple of 8 columns, and the character after a line end is in column 1, not 0 (ExpandTabs,
   crengine/src/lvxml.cpp); of a carriage return and a line feed only the line feed is kept (PreProcessXmlString). after_line_end:
   the character before from was a line end written as it is *)
fn _pre_step {l:agz}{n:pos}{limit:nat | limit <= n}{from:nat | from < limit}{column:nat | column < 8}
  (data: !$A.borrow(byte, l, n), limit: int limit, from: int from, column: int column, after_line_end: bool)
  : [stop,after:int | from < stop; stop <= limit; 0 <= after; after < 8] @(int stop, Nat, int after) = let
  val lead = _byte(data, from)
in
  if lead = 9 then @(from + 1, 8 - column, 0)
  else if lead = 10 then @(from + 1, 1, 1)
  else if lead = 13 then
    (if after_line_end then @(from + 1, 0, column)
     else if from + 1 >= limit then @(from + 1, 1, 1)
     else if _byte(data, from + 1) = 10 then @(from + 1, 0, column)
     else @(from + 1, 1, 1))
  else if lead = 38 then let
    val stop = _reference_end(data, limit, from, 0)
    val out = $A.alloc<byte>(34)
    val decoded_len = decode_text(data, from, stop - from, out)
    val points = _points_of_decoded(out, decoded_len, 0, 0)
    val first_byte = byte2int0($A.get<byte>(out, 0))
    val () = $A.free<byte>(out)
    val first = (if decoded_len = 1 then first_byte else 0): int
    val after = _columns_on(column, points)
  in
    if first = 9 then @(stop, 8 - column, 0)
    else if first = 10 || first = 13 then @(stop, 1, 1)
    else @(stop, points, after)
  end
  else let
    val width = _char_width(lead)
    val stop = (if from + width <= limit then from + width else limit): [s:int | from < s; s <= limit] int s
    val after = _columns_on(column, 1)
  in @(stop, 1, after) end
end

(* _position_of_points in a pre, where each white space counts (a target inside a tab's spaces is the tab's end) *)
fun _position_in_pre {l:agz}{n:pos}{limit:nat | limit <= n}{from:nat | from <= limit}{column:nat | column < 8} .<limit - from>.
  (data: !$A.borrow(byte, l, n), limit: int limit, from: int from, points: Nat, target: Nat, column: int column, after_line_end: bool): units_position(limit) =
  if points >= target then UnitsAt(from)
  else if from >= limit then UnitsEnded()
  else let
    val lead = _byte(data, from)
    val @(stop, step_points, after) = _pre_step(data, limit, from, column, after_line_end)
  in _position_in_pre(data, limit, stop, points + step_points, target, after, lead = 10 || lead = 13) end

(* The end of the name at pointer[at, until): its first '[', '/' or '.' *)
fun _pointer_name_end {cl:agz}{cn:pos}{until:nat | until <= cn}{at:nat | at <= until} .<until - at>.
  (pointer: !$A.borrow(byte, cl, cn), until: int until, at: int at): [stop:int | at <= stop; stop <= until] int stop =
  if at >= until then at
  else let val c = _byte(pointer, at) in
    if c = 91 || c = 47 || c = 46 then at else _pointer_name_end(pointer, until, at + 1)
  end

(* The step whose '/' is at pointer[at]: its name pointer[at + 1, name_end), its index (1 when it has none; 0, which is no
   element's, when it is not a number in brackets) and where the step ends *)
fn _pointer_step {cl:agz}{cn:pos}{until:nat | until <= cn}{at:nat | at < until}
  (pointer: !$A.borrow(byte, cl, cn), until: int until, at: int at)
  : [name_end,after:int | at < name_end; name_end <= after; after <= until] @(int name_end, Nat, int after) = let
  val name_end = _pointer_name_end(pointer, until, at + 1)
in
  if name_end >= until then @(name_end, 1, name_end)
  else if _byte(pointer, name_end) = 91 then let
    val @(index, digits_end) = _number(pointer, until, name_end + 1, 0)
  in
    if digits_end >= until then @(name_end, 0, until)
    else if _byte(pointer, digits_end) = 93 then @(name_end, index, digits_end + 1)
    else @(name_end, 0, until)
  end
  else @(name_end, 1, name_end)
end

(* The place after points characters of the text data[offset, offset + text_len) as crengine keeps it, without the dropped ones at
   its start *)
fn _piece_place {l:agz}{n:pos}{offset,text_len:nat | offset + text_len <= n}
  (data: !$A.borrow(byte, l, n), offset: int offset, text_len: int text_len, dropped: Nat, points: Nat, pre: bool): cfi_place = let
  val found = (if pre then _position_in_pre(data, offset + text_len, offset, 0, points + dropped, 0, false)
    else _position_of_points(data, offset + text_len, offset, 0, points, false)): units_position(offset + text_len)
in
  case+ found of
  | ~UnitsAt(position) => CfiText(position)
  | ~UnitsEnded() => CfiNoPlace()
end

(* Child number index (from 0) of the element self, whose children are nodes, as crengine keeps them: a text's start or an
   element; the element itself when index is how many children it has, and no place past that (createXPointerV2, lvtinydom.cpp).
   opening: nodes are all the children of a pre *)
fun _pointer_child {l:agz}{n:pos}{size:nat} .<size>.
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), self: Int, index: Nat, at_edge: bool, pre: bool, opening: bool): cfi_place =
  case+ nodes of
  | $X.xml_nodes_nil() => if index <= 0 then CfiElement(self) else CfiNoPlace()
  | $X.xml_nodes_cons(node, rest) =>
    (case+ node of
     | $X.xml_text(offset, text_len) =>
       (case+ _piece_of(data, rest, offset + text_len, offset, index, at_edge, pre, opening) of
        | ~PieceAt(start, stop, dropped) => _piece_place(data, start, stop - start, dropped, 0, pre)
        | ~PiecesPassed(left, edge) => _pointer_child(data, rest, self, left, edge, pre, false))
     | $X.xml_element(name_offset, name_len, _, _) =>
       if index <= 0 then CfiElement(name_offset)
       else _pointer_child(data, rest, self, index - 1, _is_block(data, name_offset, name_len), pre, false))

(* Past the soft hyphen (U+00AD) data[at, limit) starts with, or at when it starts with none *)
fn _past_soft_hyphen {l:agz}{n:pos}{limit:nat | limit <= n}{at:nat | at < limit}
  (data: !$A.borrow(byte, l, n), limit: int limit, at: int at): [stop:int | at <= stop; stop <= limit] int stop =
  if at + 1 >= limit then at
  else if _byte(data, at) <> 194 then at
  else if _byte(data, at + 1) <> 173 then at
  else at + 2

(* Whether a reference's text out[0, len) is a soft hyphen *)
fn _soft_hyphen_decoded {l:agz}{size:pos}{len:nat | len <= size} (out: !$A.arr(byte, l, size), len: int len): bool =
  if len <> 2 then false
  else if byte2int0($A.get<byte>(out, 0)) <> 194 then false
  else byte2int0($A.get<byte>(out, 1)) = 173

(* Whether the reference's text out[i, len) is white space alone *)
fun _decoded_space {l:agz}{size:pos}{len:nat | len <= size}{i:nat | i <= len} .<len - i>. (out: !$A.arr(byte, l, size), len: int len, i: int i): bool =
  if i >= len then true
  else if _is_space(byte2int0($A.get<byte>(out, i))) then _decoded_space(out, len, i + 1)
  else false

(* Whether data[at, limit) holds nothing but what _quote_text passes: white space and soft hyphens, as they are or as references *)
fun _blank_text {l:agz}{n:pos}{limit:nat | limit <= n}{at:nat | at <= limit} .<limit - at>.
  (data: !$A.borrow(byte, l, n), limit: int limit, at: int at): bool =
  if at >= limit then true
  else let
    val c = _byte(data, at)
    val past_hyphen = _past_soft_hyphen(data, limit, at)
  in
    if _is_space(c) then _blank_text(data, limit, at + 1)
    else if past_hyphen > at then _blank_text(data, limit, past_hyphen)
    else if c = 38 then let
      val stop = _reference_end(data, limit, at, 0)
      val out = $A.alloc<byte>(34)
      val decoded_len = decode_text(data, at, stop - at, out)
      val soft_hyphen = _soft_hyphen_decoded(out, decoded_len)
      val space = _decoded_space(out, decoded_len, 0)
      val () = $A.free<byte>(out)
    in if soft_hyphen || space then _blank_text(data, limit, stop) else false end
    else false
  end

(* What a child is to crengine: ChildSpace is a text of white space alone, ChildSpaceReference one with a reference in it, ChildInline an
   image or an element plainly inline with all it holds, ChildAside an inline block, ChildOther what is not shown to be one of them *)
datatype child_kind = ChildText | ChildSpace | ChildSpaceReference | ChildInline | ChildAside | ChildBlock | ChildHidden | ChildOther

(* The children crengine does not box in an element that has no text or holds blocks only *)
datatype parts_kind = BlockParts | TableParts | ColumnParts | RowParts | CellParts | NoParts

(* What the element whose children are counted is to crengine: with text, a block or plainly inline; without text; one where no later child
   and no text is counted here, in a math or an svg, whose texts it changes (mathml.cpp, lvtinydom.cpp), or under a style attribute that
   names white-space; or what is not shown to be one of them *)
datatype content_kind = BlockContent | InlineContent | TextlessContent | UncountedContent | OtherContent

(* That, the children it does not box when it has no text, and whether white space where it starts is no text *)
typedef parent_kind = @(content_kind, parts_kind, bool)

(* Whether data[from, stop) has text, whatever the case of its letters *)
fun _has_letters {l:agz}{n:pos}{m:nat}{stop:nat | stop <= n}{from:nat | from <= stop} .<stop - from>.
  (data: !$A.borrow(byte, l, n), stop: int stop, from: int from, text: string m, m: int m): bool =
  if from + m > stop then false
  else if _letters_are(data, from, text, m, 0) then true
  else if from >= stop then false
  else _has_letters(data, stop, from + 1, text, m)

(* Whether one of attrs may float its element or change what it is to crengine: a style that names display or float, or, for an element
   html5.css floats by it (aligned), an align to a side *)
fun _moved_by {l:agz}{n:pos}{size:nat} .<size>. (data: !$A.borrow(byte, l, n), attrs: !$X.xml_attr_list(n, size), aligned: bool): bool =
  case+ attrs of
  | $X.xml_attrs_nil() => false
  | $X.xml_attrs_cons(name_offset, name_len, value_offset, value_len, rest) =>
    if _attribute_is(data, name_offset, name_len, "style") then
      (if _has_letters(data, value_offset + value_len, value_offset, "display", 7) then true
       else if _has_letters(data, value_offset + value_len, value_offset, "float", 5) then true
       else _moved_by(data, rest, aligned))
    else if ~aligned then _moved_by(data, rest, aligned)
    else if ~_attribute_is(data, name_offset, name_len, "align") then _moved_by(data, rest, aligned)
    else if _has_letters(data, value_offset + value_len, value_offset, "left", 4) then true
    else if _has_letters(data, value_offset + value_len, value_offset, "right", 5) then true
    else _moved_by(data, rest, aligned)

(* Whether a style among attrs names white-space, which says what crengine keeps of it in the element and in all it holds *)
fun _spaced_by {l:agz}{n:pos}{size:nat} .<size>. (data: !$A.borrow(byte, l, n), attrs: !$X.xml_attr_list(n, size)): bool =
  case+ attrs of
  | $X.xml_attrs_nil() => false
  | $X.xml_attrs_cons(name_offset, name_len, value_offset, value_len, rest) =>
    if ~_attribute_is(data, name_offset, name_len, "style") then _spaced_by(data, rest)
    else if _has_letters(data, value_offset + value_len, value_offset, "white-space", 11) then true
    else _spaced_by(data, rest)

(* What the child node is, and whether nodes are only texts and plainly inline elements, and, for a first text (first), hidden ones and
   those beside which white space stays *)
fun _child_kind {l:agz}{n:pos}{size:pos} .<size, 0>. (data: !$A.borrow(byte, l, n), node: !$X.xml_node(n, size)): child_kind =
  case+ node of
  | $X.xml_text(offset, text_len) =>
    if _only_space(data, offset + text_len, offset) then ChildSpace()
    else if _blank_text(data, offset + text_len, offset) then ChildSpaceReference()
    else ChildText()
  | $X.xml_element(name_offset, name_len, attrs, children) =>
    if _is_hidden(data, name_offset, name_len, attrs) then (if _is_block(data, name_offset, name_len) then ChildOther() else ChildHidden())
    else if _moved_by(data, attrs, _name_among(data, name_offset, name_len, "table iframe input img")) then ChildOther()
    else if _is_block(data, name_offset, name_len) then ChildBlock()
    else if _name_among(data, name_offset, name_len, INLINE_BLOCKS) then ChildAside()
    else if _name_is(data, name_offset, name_len, "img") then
      (case+ children of
       | $X.xml_nodes_nil() => ChildInline()
       | $X.xml_nodes_cons(_, _) => ChildOther())
    else if ~_name_among(data, name_offset, name_len, PLAIN_INLINES) then ChildOther()
    else if _only_inline(data, children, false) then ChildInline()
    else ChildOther()

and _only_inline {l:agz}{n:pos}{size:nat} .<size, 1>. (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), first: bool): bool =
  case+ nodes of
  | $X.xml_nodes_nil() => true
  | $X.xml_nodes_cons(node, rest) => let
      val plain = (case+ _child_kind(data, node) of
        | ChildText() => true
        | ChildSpace() => true
        | ChildSpaceReference() => true
        | ChildInline() => true
        | ChildAside() => first
        | ChildBlock() => false
        | ChildHidden() => first
        | ChildOther() => false): bool
    in if plain then _only_inline(data, rest, first) else false end

(* Whether nodes start with white space written as a reference: crengine drops it where a block starts *)
fun _opens_with_reference {l:agz}{n:pos}{size:nat} .<size>. (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size)): bool =
  case+ nodes of
  | $X.xml_nodes_nil() => false
  | $X.xml_nodes_cons(node, rest) =>
    (case+ _child_kind(data, node) of
     | ChildSpaceReference() => true
     | ChildSpace() => _opens_with_reference(data, rest)
     | ChildText() => false
     | ChildInline() => false
     | ChildAside() => false
     | ChildBlock() => false
     | ChildHidden() => false
     | ChildOther() => false)

(* Whether a block of this name is one of parts *)
fn _is_part {l:agz}{n:pos}{offset,name_len:nat | offset + name_len <= n}
  (data: !$A.borrow(byte, l, n), offset: int offset, name_len: int name_len, parts: parts_kind): bool =
  case+ parts of
  | BlockParts() => ~_name_among(data, offset, name_len, TABLE_INSIDES)
  | TableParts() => _name_among(data, offset, name_len, TABLE_PARTS)
  | ColumnParts() => _name_is(data, offset, name_len, "col")
  | RowParts() => _name_is(data, offset, name_len, "tr")
  | CellParts() => _name_among(data, offset, name_len, ROW_PARTS)
  | NoParts() => false

(* Whether nodes are only blocks that are parts and white space crengine drops between them: never a text in a pre *)
fun _only_parts {l:agz}{n:pos}{size:nat} .<size>. (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), parts: parts_kind, pre: bool): bool =
  case+ nodes of
  | $X.xml_nodes_nil() => true
  | $X.xml_nodes_cons(node, rest) => let
      val part = (case+ _child_kind(data, node) of
        | ChildSpace() => ~pre
        | ChildBlock() =>
          (case+ node of
           | $X.xml_text(_, _) => false
           | $X.xml_element(name_offset, name_len, _, _) => _is_part(data, name_offset, name_len, parts))
        | ChildText() => false
        | ChildSpaceReference() => false
        | ChildInline() => false
        | ChildAside() => false
        | ChildHidden() => false
        | ChildOther() => false): bool
    in if part then _only_parts(data, rest, parts, pre) else false end

(* What comes before a child, for the white space there *)
datatype before_kind = BeforeStart | BeforeBlock | BeforeInline | BeforeOther

(* What a child is to the white space after it, or before it *)
fn _before_of (kind: child_kind): before_kind =
  case+ kind of
  | ChildText() => BeforeInline()
  | ChildInline() => BeforeInline()
  | ChildAside() => BeforeInline()
  | ChildBlock() => BeforeBlock()
  | ChildSpace() => BeforeOther()
  | ChildSpaceReference() => BeforeOther()
  | ChildHidden() => BeforeOther()
  | ChildOther() => BeforeOther()

fn _is_inline_side (kind: before_kind): bool =
  case+ kind of
  | BeforeInline() => true
  | BeforeStart() => false
  | BeforeBlock() => false
  | BeforeOther() => false

(* Whether the first text of nodes that crengine keeps is known, some of nodes not being plainly inline: a text that is not white space alone
   is one, and white space before it is none where a block starts or beside one, and a text between two inline children
   (removeStandaloneWhitespaceTextChildrenInMixedContent, lvtinydom.cpp); elsewhere, and in a pre, it is not known here. in_block: their
   parent is a block *)
fun _first_text_known {l:agz}{n:pos}{size:nat} .<size>.
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), before: before_kind, in_block: bool, pre: bool): bool = let
  fn next_kind {size:nat} (data: !$A.borrow(byte, l, n), rest: !$X.xml_node_list(n, size)): before_kind =
    case+ rest of
    | $X.xml_nodes_nil() => BeforeOther()
    | $X.xml_nodes_cons(next, _) => _before_of(_child_kind(data, next))
in
  case+ nodes of
  | $X.xml_nodes_nil() => true
  | $X.xml_nodes_cons(node, rest) =>
    (case+ _child_kind(data, node) of
     | ChildText() => true
     | ChildSpaceReference() => false
     | ChildSpace() =>
       if pre then false
       else
         (case+ before of
          | BeforeStart() => if in_block then _first_text_known(data, rest, before, in_block, pre) else _is_inline_side(next_kind(data, rest))
          | BeforeBlock() => if in_block then _first_text_known(data, rest, BeforeOther(), in_block, pre) else false
          | BeforeInline() =>
            (case+ next_kind(data, rest) of
             | BeforeInline() => true
             | BeforeBlock() => if in_block then _first_text_known(data, rest, BeforeOther(), in_block, pre) else false
             | BeforeStart() => false
             | BeforeOther() => false)
          | BeforeOther() =>
            (case+ next_kind(data, rest) of
             | BeforeBlock() => if in_block then _first_text_known(data, rest, BeforeOther(), in_block, pre) else false
             | BeforeInline() => false
             | BeforeStart() => false
             | BeforeOther() => false))
     | ChildInline() => _first_text_known(data, rest, BeforeInline(), in_block, pre)
     | ChildAside() => _first_text_known(data, rest, BeforeInline(), in_block, pre)
     | ChildBlock() => _first_text_known(data, rest, BeforeBlock(), in_block, pre)
     | ChildHidden() => _first_text_known(data, rest, BeforeOther(), in_block, pre)
     | ChildOther() => _first_text_known(data, rest, BeforeOther(), in_block, pre))
end

(* Whether an element holds what crengine has a node for and nodes have not *)
fn _is_unread (unread: xhtml_unread): bool =
  case+ unread of
  | NothingUnread() => false
  | InstructionUnread() => true
  | SectionUnread() => true

(* Whether the first text of nodes is more than white space: the first to crengine too, whatever instruction is beside it *)
fun _first_text_solid {l:agz}{n:pos}{size:nat} .<size>. (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size)): bool =
  case+ nodes of
  | $X.xml_nodes_nil() => false
  | $X.xml_nodes_cons(node, rest) =>
    (case+ node of
     | $X.xml_text(offset, text_len) => ~_blank_text(data, offset + text_len, offset)
     | $X.xml_element(_, _, _, _) => _first_text_solid(data, rest))

(* Whether crengine's child number N of nodes, N over 0, is theirs here: only where all of them are texts and plainly inline elements,
   none of which it drops or boxes, or all are blocks it does not box, the white space between which it drops (keyword cfi-import, #1487;
   initNodeRendMethod, initTableRendMethods and OnText, lvtinydom.cpp). None is beside a processing instruction, which is a child to it, or a
   CDATA section, which is a text (Parse, lvxml.cpp) *)
fn _child_counted {l:agz}{n:pos}{size:nat}
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), content: content_kind, parts: parts_kind, pre: bool, unread: xhtml_unread): bool =
  if _is_unread(unread) then false
  else case+ content of
  | BlockContent() =>
    if ~_only_inline(data, nodes, false) then _only_parts(data, nodes, BlockParts(), pre)
    else if pre then true
    else ~_opens_with_reference(data, nodes)
  | InlineContent() => _only_inline(data, nodes, false)
  | TextlessContent() => _only_parts(data, nodes, parts, pre)
  | UncountedContent() => false
  | OtherContent() => false

(* Whether crengine's text number index (from 0) of nodes, nothing unread among them, is theirs here: a later one only where all of them are
   texts and plainly inline elements, the first also where what is before it is known *)
fn _read_text_counted {l:agz}{n:pos}{size:nat}
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), content: content_kind, pre: bool, index: Nat): bool =
  case+ content of
  | BlockContent() =>
    if _only_inline(data, nodes, index <= 0) then (if pre then true else ~_opens_with_reference(data, nodes))
    else if index > 0 then false
    else _first_text_known(data, nodes, BeforeStart(), true, pre)
  | InlineContent() =>
    if _only_inline(data, nodes, index <= 0) then true
    else if index > 0 then false
    else _first_text_known(data, nodes, BeforeStart(), false, pre)
  | TextlessContent() => false
  | UncountedContent() => false
  | OtherContent() => if index > 0 then false else _first_text_known(data, nodes, BeforeOther(), false, pre)

fn _has_text (content: content_kind): bool =
  case+ content of
  | BlockContent() => true
  | InlineContent() => true
  | TextlessContent() => false
  | UncountedContent() => false
  | OtherContent() => true

(* That, with what is unread among nodes: beside a processing instruction only a first text that is more than white space is theirs, and
   not in a pre, where the instruction may be what the first line end comes after; beside a CDATA section none is *)
fn _text_counted {l:agz}{n:pos}{size:nat}
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), content: content_kind, pre: bool, index: Nat, unread: xhtml_unread): bool =
  case+ unread of
  | NothingUnread() => _read_text_counted(data, nodes, content, pre, index)
  | InstructionUnread() =>
    if index > 0 then false
    else if pre then false
    else if _has_text(content) then _first_text_solid(data, nodes)
    else false
  | SectionUnread() => false

(* What an element is to crengine when its children are counted. uncounted: it is in one where no later child and no text is *)
fn _parent_kind {l:agz}{n:pos}{offset,name_len:nat | offset + name_len <= n}{size:nat}
  (data: !$A.borrow(byte, l, n), uncounted: bool, offset: int offset, name_len: int name_len, attrs: !$X.xml_attr_list(n, size)): parent_kind = let
  val moved = _moved_by(data, attrs, false)
  fn textless (moved: bool, parts: parts_kind): parent_kind = if moved then @(TextlessContent(), NoParts(), true) else @(TextlessContent(), parts, true)
in
  if uncounted then @(UncountedContent(), NoParts(), true)
  else if _name_among(data, offset, name_len, "math svg") then @(UncountedContent(), NoParts(), true)
  else if _spaced_by(data, attrs) then @(UncountedContent(), NoParts(), _opens_block(data, offset, name_len))
  else if _name_is(data, offset, name_len, "table") then textless(moved, TableParts())
  else if _name_is(data, offset, name_len, "colgroup") then textless(moved, ColumnParts())
  else if _name_among(data, offset, name_len, ROW_GROUPS) then textless(moved, RowParts())
  else if _name_is(data, offset, name_len, "tr") then textless(moved, CellParts())
  else if _name_is(data, offset, name_len, "col") then textless(moved, NoParts())
  else if _name_among(data, offset, name_len, TEXTLESS_ELEMENTS) then textless(moved, BlockParts())
  else if _name_is(data, offset, name_len, "object") then @(OtherContent(), NoParts(), true)
  else if _opens_block(data, offset, name_len) then @((if moved then OtherContent() else BlockContent()), NoParts(), true)
  else if moved then @(OtherContent(), NoParts(), false)
  else if _name_is(data, offset, name_len, "q") then @(OtherContent(), NoParts(), false)
  else if _name_among(data, offset, name_len, PLAIN_INLINES) then @(InlineContent(), NoParts(), false)
  else @(OtherContent(), NoParts(), false)
end

fn _is_uncounted (content: content_kind): bool =
  case+ content of
  | BlockContent() => false
  | InlineContent() => false
  | TextlessContent() => false
  | UncountedContent() => true
  | OtherContent() => false

(* Child number index of the element self, as _pointer_child: the first always, another only when it is shown to be crengine's *)
fn _pointer_child_sure {l:agz}{n:pos}{size:nat}{self:nat | self <= n}
  (data: !$A.borrow(byte, l, n), data_len: int n, nodes: !$X.xml_node_list(n, size), self: int self, index: Nat, parent: parent_kind, pre: bool, opening: bool): cfi_place = let
  val @(content, parts, at_edge) = parent
in
  if index <= 0 then _pointer_child(data, nodes, self, index, at_edge, pre, opening)
  else if _child_counted(data, nodes, content, parts, pre, xhtml_unread_in(data, data_len, self)) then _pointer_child(data, nodes, self, index, at_edge, pre, opening)
  else CfiNoPlace()
end

(* The place in the text data[offset, offset + text_len) that the end of the pointer, pointer[after, until), says: ".offset",
   or nothing, its start *)
fn _pointer_point {l:agz}{n:pos}{cl:agz}{cn:pos}{offset,text_len:nat | offset + text_len <= n}{until:nat | until <= cn}{after:nat | after <= until}
  (data: !$A.borrow(byte, l, n), offset: int offset, text_len: int text_len, dropped: Nat, pre: bool, pointer: !$A.borrow(byte, cl, cn), until: int until, after: int after): cfi_place =
  if after >= until then _piece_place(data, offset, text_len, dropped, 0, pre)
  else if _byte(pointer, after) <> 46 then CfiNoPlace()
  else let
    val @(points, stop) = _number(pointer, until, after + 1, 0)
  in
    if stop < until then CfiNoPlace()
    else _piece_place(data, offset, text_len, dropped, points, pre)
  end

(* Text number index (from 0) of nodes, as crengine keeps them, and the place in it. opening: nodes are all the children of a pre *)
fun _pointer_text {l:agz}{n:pos}{cl:agz}{cn:pos}{size:nat}{until:nat | until <= cn}{after:nat | after <= until} .<size>.
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), index: Nat, at_edge: bool, pre: bool, opening: bool,
   pointer: !$A.borrow(byte, cl, cn), until: int until, after: int after): cfi_place =
  case+ nodes of
  | $X.xml_nodes_nil() => CfiNoPlace()
  | $X.xml_nodes_cons(node, rest) =>
    (case+ node of
     | $X.xml_text(offset, text_len) =>
       (case+ _piece_of(data, rest, offset + text_len, offset, index, at_edge, pre, opening) of
        | ~PieceAt(start, stop, dropped) => _pointer_point(data, start, stop - start, dropped, pre, pointer, until, after)
        | ~PiecesPassed(left, edge) => _pointer_text(data, rest, left, edge, pre, false, pointer, until, after))
     | $X.xml_element(name_offset, name_len, _, _) =>
       _pointer_text(data, rest, index, _is_block(data, name_offset, name_len), pre, false, pointer, until, after))

(* Text number index of nodes, the children of the element self, as _pointer_text, and no place when it is not shown to be crengine's *)
fn _pointer_text_sure {l:agz}{n:pos}{cl:agz}{cn:pos}{size:nat}{self:nat | self <= n}{until:nat | until <= cn}{after:nat | after <= until}
  (data: !$A.borrow(byte, l, n), data_len: int n, nodes: !$X.xml_node_list(n, size), self: int self, index: Nat, parent: parent_kind, pre: bool, opening: bool,
   pointer: !$A.borrow(byte, cl, cn), until: int until, after: int after): cfi_place = let
  val @(content, _, at_edge) = parent
in
  if _text_counted(data, nodes, content, pre, index, xhtml_unread_in(data, data_len, self)) then _pointer_text(data, nodes, index, at_edge, pre, opening, pointer, until, after)
  else CfiNoPlace()
end

(* The steps pointer[at, until) from the element self, whose children are nodes. pre: it is in a pre, or one; opening: it is one *)
fun _pointer_in {l:agz}{n:pos}{cl:agz}{cn:pos}{size:nat}{self:nat | self <= n}{until:nat | until <= cn}{at:nat | at <= until} .<until - at, 1, size>.
  (data: !$A.borrow(byte, l, n), data_len: int n, nodes: !$X.xml_node_list(n, size), self: int self, parent: parent_kind, pre: bool, opening: bool,
   pointer: !$A.borrow(byte, cl, cn), until: int until, at: int at): cfi_place =
  if at >= until then CfiElement(self)
  else let val c = _byte(pointer, at) in
    if c = 46 then let
      val @(index, stop) = _number(pointer, until, at + 1, 0)
    in if stop < until then CfiNoPlace() else _pointer_child_sure(data, data_len, nodes, self, index, parent, pre, opening) end
    else if c = 47 then let
      val @(name_end, index, after) = _pointer_step(pointer, until, at)
    in
      if index <= 0 then CfiNoPlace()
      else if _name_is(pointer, at + 1, name_end - at - 1, "text()") then _pointer_text_sure(data, data_len, nodes, self, index - 1, parent, pre, opening, pointer, until, after)
      else _pointer_element(data, data_len, nodes, index, _is_uncounted(parent.0), pre, pointer, until, at, name_end, after)
    end
    else CfiNoPlace()
  end

(* The element number index (from 1) of the name pointer[at + 1, name_end) of nodes, and the rest of the steps from it. body
   itself is no place a reader can be at: a pointer that ends there is its first child. Nor is the inside of an element crengine keeps as
   a pre by another name: how it counts there is not known here. An element of that name in upper case is counted by crengine and not known
   here, so none after it is a place. uncounted: nodes are in an element of UncountedContent *)
and _pointer_element {l:agz}{n:pos}{cl:agz}{cn:pos}{size:nat}{until:nat | until <= cn}{at:nat | at < until}{name_end,after:int | at < name_end; name_end <= after; after <= until} .<until - at, 0, size>.
  (data: !$A.borrow(byte, l, n), data_len: int n, nodes: !$X.xml_node_list(n, size), index: Nat, uncounted: bool, pre: bool,
   pointer: !$A.borrow(byte, cl, cn), until: int until, at: int at, name_end: int name_end, after: int after): cfi_place =
  case+ nodes of
  | $X.xml_nodes_nil() => CfiNoPlace()
  | $X.xml_nodes_cons(node, rest) =>
    (case+ node of
     | $X.xml_text(_, _) => _pointer_element(data, data_len, rest, index, uncounted, pre, pointer, until, at, name_end, after)
     | $X.xml_element(name_offset, name_len, attrs, children) => let
         val named = (if name_len = name_end - at - 1 then _same_name(data, name_offset, pointer, at + 1, name_len, 0) else false): bool
         val alike = (if name_len = name_end - at - 1 then _same_letters(data, name_offset, pointer, at + 1, name_len, 0) else false): bool
       in
         if (if alike then ~named else false) then CfiNoPlace()
         else if ~named then _pointer_element(data, data_len, rest, index, uncounted, pre, pointer, until, at, name_end, after)
         else if index > 1 then _pointer_element(data, data_len, rest, index - 1, uncounted, pre, pointer, until, at, name_end, after)
         else let
           val parent = _parent_kind(data, uncounted, name_offset, name_len, attrs)
           val opening = _name_is(data, name_offset, name_len, "pre")
           val inside_pre = (if pre then true else opening): bool
         in
           if (if after < until then _name_among(data, name_offset, name_len, PRE_LIKE_BLOCKS) else false) then CfiNoPlace()
           else if after < until then _pointer_in(data, data_len, children, name_offset, parent, inside_pre, opening, pointer, until, after)
           else if _name_is(data, name_offset, name_len, "body") then _pointer_child(data, children, name_offset, 0, true, inside_pre, false)
           else CfiElement(name_offset)
         end
       end)

(* The first child of the body among nodes: the place of a pointer to a whole spine item *)
fun _pointer_body {l:agz}{n:pos}{size:nat} .<size>. (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size)): cfi_place =
  case+ nodes of
  | $X.xml_nodes_nil() => CfiNoPlace()
  | $X.xml_nodes_cons(node, rest) =>
    (case+ node of
     | $X.xml_text(_, _) => _pointer_body(data, rest)
     | $X.xml_element(name_offset, name_len, _, children) =>
       if _name_is(data, name_offset, name_len, "body") then _pointer_child(data, children, name_offset, 0, true, false, false)
       else _pointer_body(data, rest))

(* The steps pointer[after, until) past the DocFragment, from the document element, which it stands for *)
fun _pointer_root {l:agz}{n:pos}{cl:agz}{cn:pos}{size:nat}{until:nat | until <= cn}{after:nat | after <= until} .<size>.
  (data: !$A.borrow(byte, l, n), data_len: int n, nodes: !$X.xml_node_list(n, size), pointer: !$A.borrow(byte, cl, cn), until: int until, after: int after): cfi_place =
  case+ nodes of
  | $X.xml_nodes_nil() => CfiNoPlace()
  | $X.xml_nodes_cons(node, rest) =>
    (case+ node of
     | $X.xml_text(_, _) => _pointer_root(data, data_len, rest, pointer, until, after)
     | $X.xml_element(name_offset, _, attrs, children) =>
       if after >= until then _pointer_body(data, children)
       else if _byte(pointer, after) = 47 then _pointer_in(data, data_len, children, name_offset, @((if _spaced_by(data, attrs) then UncountedContent() else TextlessContent()), NoParts(), true), false, false, pointer, until, after)
       else _pointer_body(data, children))

(* The spine item the xpointer pointer[start, stop) names, as the step a CFI has for it ("/body/DocFragment[N]" is "/6/2N"), and
   the place after it; CfiNotSpine and start for any other beginning *)
#pub fn xpointer_spine {cl:agz}{cn:pos}{stop:nat | stop <= cn}{start:nat | start <= stop}
  (pointer: !$A.borrow(byte, cl, cn), start: int start, stop: int stop): [after:int | start <= after; after <= stop] @(cfi_spine_step, int after)

implement xpointer_spine (pointer, start, stop) =
  if start >= stop then @(CfiNotSpine(), start)
  else if _byte(pointer, start) <> 47 then @(CfiNotSpine(), start)
  else let
    val @(root_end, _, fragment_at) = _pointer_step(pointer, stop, start)
  in
    if ~_name_is(pointer, start + 1, root_end - start - 1, "body") then @(CfiNotSpine(), start)
    else if fragment_at >= stop then @(CfiNotSpine(), start)
    else if _byte(pointer, fragment_at) <> 47 then @(CfiNotSpine(), start)
    else let
      val @(name_end, index, after) = _pointer_step(pointer, stop, fragment_at)
    in
      if index <= 0 then @(CfiNotSpine(), start)
      else if _name_is(pointer, fragment_at + 1, name_end - fragment_at - 1, "DocFragment") then @(CfiSpineItem(2 * index), after)
      else @(CfiNotSpine(), start)
    end
  end

(* The place of the xpointer pointer[from, until) in the chapter its DocFragment names (the caller found it by xpointer_spine):
   data[0, data_len); cfi_resolve's answers, CfiNoPlace when it names no element or text of this chapter or an offset past its text, or when
   crengine's tree of the chapter is not known to be nodes *)
#pub fn xpointer_resolve {l:agz}{n:pos}{cl:agz}{cn:pos}{size:nat}{until:nat | until <= cn}{from:nat | from <= until}
  (data: !$A.borrow(byte, l, n), data_len: int n, nodes: !$X.xml_node_list(n, size), pointer: !$A.borrow(byte, cl, cn), until: int until, from: int from): cfi_place

implement xpointer_resolve (data, data_len, nodes, pointer, until, from) = let
  val @(spine, after) = xpointer_spine(pointer, from, until)
in
  case+ spine of
  | ~CfiNotSpine() => CfiNoPlace()
  | ~CfiSpineItem(_) => if ~xhtml_read_alike(data, data_len) then CfiNoPlace() else _pointer_root(data, data_len, nodes, pointer, until, after)
end

(* ---------------- where a quote ends ----------------
   KOReader's JSON export keeps a highlight's start and its text, and no end (plugins/exporter.koplugin/clip.lua: pn_xp and
   text). White space is KOReader's own in that text (one line for a block, trimmed), so it is not compared, and it has none of
   the chapter's soft hyphens (ldomXRange::getRangeText), which are passed *)

(* How far a quote of until bytes was found: its bytes from next are still to be found, its end was found at a position, or
   the chapter's text is not the quote's *)
datavtype quote_walk(until:int) =
  | {next:nat | next <= until} QuoteGoesOn(until) of (int next)
  | QuoteEndsAt(until) of (Int)
  | QuoteDiffers(until)

(* Past the white space at quote[at, until) *)
fun _past_space {cl:agz}{cn:pos}{until:nat | until <= cn}{at:nat | at <= until} .<until - at>.
  (quote: !$A.borrow(byte, cl, cn), until: int until, at: int at): [stop:int | at <= stop; stop <= until] int stop =
  if at >= until then at
  else if _is_space(_byte(quote, at)) then _past_space(quote, until, at + 1)
  else at

(* A reference's text out[i, len) found in the quote from next *)
fun _quote_decoded {l:agz}{size:pos}{cl:agz}{cn:pos}{len:nat | len <= size}{i:nat | i <= len}{until:nat | until <= cn}{next:nat | next <= until} .<len - i>.
  (out: !$A.arr(byte, l, size), len: int len, i: int i, quote: !$A.borrow(byte, cl, cn), until: int until, next: int next): quote_walk(until) =
  if i >= len then QuoteGoesOn(next)
  else if next >= until then QuoteGoesOn(next)
  else let
    val c = byte2int0($A.get<byte>(out, i))
  in
    if _is_space(c) then _quote_decoded(out, len, i + 1, quote, until, next)
    else if c = _byte(quote, next) then _quote_decoded(out, len, i + 1, quote, until, _past_space(quote, until, next + 1))
    else QuoteDiffers()
  end

(* How much of a decoded reference is passed whole: all of a soft hyphen, none of the rest *)
fn _decoded_passed {len:nat} (soft_hyphen: bool, len: int len): [i:nat | i <= len] int i =
  if soft_hyphen then len else 0

(* The quote from next found in the text data[at, limit) *)
fun _quote_text {l:agz}{n:pos}{cl:agz}{cn:pos}{limit:nat | limit <= n}{at:nat | at <= limit}{until:nat | until <= cn}{next:nat | next <= until} .<limit - at>.
  (data: !$A.borrow(byte, l, n), limit: int limit, at: int at, quote: !$A.borrow(byte, cl, cn), until: int until, next: int next): quote_walk(until) =
  if next >= until then QuoteEndsAt(at)
  else if at >= limit then QuoteGoesOn(next)
  else let
    val c = _byte(data, at)
    val past_hyphen = _past_soft_hyphen(data, limit, at)
  in
    if _is_space(c) then _quote_text(data, limit, at + 1, quote, until, next)
    else if past_hyphen > at then _quote_text(data, limit, past_hyphen, quote, until, next)
    else if c = 38 then let
      val stop = _reference_end(data, limit, at, 0)
      val out = $A.alloc<byte>(34)
      val decoded_len = decode_text(data, at, stop - at, out)
      (* a soft hyphen is passed whole: none of its bytes is looked for *)
      val soft_hyphen = _soft_hyphen_decoded(out, decoded_len)
      val passed = _decoded_passed(soft_hyphen, decoded_len)
      val decoded = _quote_decoded(out, decoded_len, passed, quote, until, next)
      val () = $A.free<byte>(out)
    in
      case+ decoded of
      | ~QuoteGoesOn(after) => _quote_text(data, limit, stop, quote, until, after)
      | ~QuoteEndsAt(position) => QuoteEndsAt(position)
      | ~QuoteDiffers() => QuoteDiffers()
    end
    else if c = _byte(quote, next) then _quote_text(data, limit, at + 1, quote, until, _past_space(quote, until, next + 1))
    else QuoteDiffers()
  end

(* The quote from next found in the texts of nodes at or after from, in document order *)
fun _quote_nodes {l:agz}{n:pos}{cl:agz}{cn:pos}{size:nat}{from:nat}{until:nat | until <= cn}{next:nat | next <= until} .<size, 1>.
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), from: int from, quote: !$A.borrow(byte, cl, cn), until: int until, next: int next): quote_walk(until) =
  case+ nodes of
  | $X.xml_nodes_nil() => QuoteGoesOn(next)
  | $X.xml_nodes_cons(node, rest) =>
    (case+ _quote_node(data, node, from, quote, until, next) of
     | ~QuoteGoesOn(after) => _quote_nodes(data, rest, from, quote, until, after)
     | ~QuoteEndsAt(position) => QuoteEndsAt(position)
     | ~QuoteDiffers() => QuoteDiffers())

and _quote_node {l:agz}{n:pos}{cl:agz}{cn:pos}{size:pos}{from:nat}{until:nat | until <= cn}{next:nat | next <= until} .<size, 0>.
  (data: !$A.borrow(byte, l, n), node: !$X.xml_node(n, size), from: int from, quote: !$A.borrow(byte, cl, cn), until: int until, next: int next): quote_walk(until) =
  case+ node of
  | $X.xml_text(offset, text_len) =>
    if from >= offset + text_len then QuoteGoesOn(next)
    else if from >= offset then _quote_text(data, offset + text_len, from, quote, until, next)
    else _quote_text(data, offset + text_len, offset, quote, until, next)
  | $X.xml_element(_, _, _, children) => _quote_nodes(data, children, from, quote, until, next)

(* Where the text quote[start, until), which begins at position from of the chapter, ends: CfiText, or CfiNoPlace when the text
   there is another, or there is no quote *)
#pub fn quote_end_from {l:agz}{n:pos}{cl:agz}{cn:pos}{size:nat}{from:nat}{until:nat | until <= cn}{start:nat | start <= until}
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), from: int from, quote: !$A.borrow(byte, cl, cn), until: int until, start: int start): cfi_place

implement quote_end_from (data, nodes, from, quote, until, start) = let
  val first = _past_space(quote, until, start)
in
  if first >= until then CfiNoPlace()
  else
    (case+ _quote_nodes(data, nodes, from, quote, until, first) of
     | ~QuoteEndsAt(position) => CfiText(position)
     | ~QuoteGoesOn(_) => CfiNoPlace()
     | ~QuoteDiffers() => CfiNoPlace())
end

(* Whether the texts of nodes hold nothing but white space and soft hyphens between the positions from and finish *)
fun _blank_nodes {l:agz}{n:pos}{size:nat}{from,finish:nat} .<size, 1>.
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), from: int from, finish: int finish): bool =
  case+ nodes of
  | $X.xml_nodes_nil() => true
  | $X.xml_nodes_cons(node, rest) => if _blank_node(data, node, from, finish) then _blank_nodes(data, rest, from, finish) else false

and _blank_node {l:agz}{n:pos}{size:pos}{from,finish:nat} .<size, 0>.
  (data: !$A.borrow(byte, l, n), node: !$X.xml_node(n, size), from: int from, finish: int finish): bool =
  case+ node of
  | $X.xml_text(offset, text_len) => let
      val stop = (if finish < offset + text_len then finish else offset + text_len): [s:nat | s <= n] int s
      val start = (if from > offset then from else offset): Nat
    in if start >= stop then true else _blank_text(data, stop, start) end
  | $X.xml_element(_, _, _, children) => _blank_nodes(data, children, from, finish)

(* The end of a highlight whose ends its file gives, the positions from and finish of the chapter, and whose text is
   quote[start, until): CfiText of the text's end when the text between them is the quote, white space and soft hyphens
   aside, or CfiNoPlace when it is another (the places were counted otherwise, or the text was edited), or there is no quote *)
#pub fn quote_range_end {l:agz}{n:pos}{cl:agz}{cn:pos}{size:nat}{from,finish:nat}{until:nat | until <= cn}{start:nat | start <= until}
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), from: int from, finish: int finish, quote: !$A.borrow(byte, cl, cn), until: int until, start: int start): cfi_place

implement quote_range_end (data, nodes, from, finish, quote, until, start) = let
  val ended = quote_end_from(data, nodes, from, quote, until, start)
in
  case+ ended of
  | ~CfiText(position) =>
    if position < 0 then CfiNoPlace()
    else if position > finish then CfiNoPlace()
    else if _blank_nodes(data, nodes, position, finish) then CfiText(position)
    else CfiNoPlace()
  | ~CfiElement(_) => CfiNoPlace()
  | ~CfiEmptyText(_) => CfiNoPlace()
  | ~CfiNoPlace() => CfiNoPlace()
end

(* ---------------- the text assertion and the side bias ---------------- *)

(* The '[' of the assertion that follows the offset ":N" in cfi[at, stop);
   after_offset says the last thing read was one *)
fun _terminal {cl:agz}{cn:pos}{start:nat}{stop:nat | stop <= cn}{at:nat | start <= at; at <= stop} .<stop - at>.
  (cfi: !$A.borrow(byte, cl, cn), start: int start, stop: int stop, at: int at, after_offset: bool): terminal_found(start, stop) =
  if at >= stop then TerminalNone()
  else let val c = _byte(cfi, at) in
    if c = 94 then _terminal(cfi, start, stop, _skip_pair(stop, at), false)
    else if c = 91 then
      (if after_offset then TerminalAt(at) else _terminal(cfi, start, stop, _assertion_close(cfi, stop, at + 1), false))
    else if c = 58 then let val @(_, digits_end) = _number(cfi, stop, at + 1, 0) in _terminal(cfi, start, stop, digits_end, true) end
    else _terminal(cfi, start, stop, at + 1, false)
  end

(* The first unescaped ',' of cfi[at, stop) *)
fun _comma_in {cl:agz}{cn:pos}{stop:nat | stop <= cn}{at:nat | at <= stop} .<stop - at>.
  (cfi: !$A.borrow(byte, cl, cn), stop: int stop, at: int at): comma_found(stop) =
  if at >= stop then CommaNone()
  else let val c = _byte(cfi, at) in
    if c = 94 then _comma_in(cfi, stop, _skip_pair(stop, at))
    else if c = 44 then CommaAt(at)
    else _comma_in(cfi, stop, at + 1)
  end

(* The text assertion and the side bias at the end of cfi[start, stop), such as
   "[xx,y]" and "[;s=b]" after ":3" (read and kept, never made): the side bias
   (CfiSideNone, CfiSideBefore for "s=b", CfiSideAfter for "s=a"), and the text before
   and after the location as [before_lo, before_hi) and [after_lo,
   after_hi) of cfi (escapes "^" still in); the spans of what is not
   there are empty, at the start *)
#pub fn cfi_terminal {cl:agz}{cn:pos}{stop:nat | stop <= cn}{start:nat | start <= stop}
  (cfi: !$A.borrow(byte, cl, cn), start: int start, stop: int stop)
  : [before_lo,before_hi,after_lo,after_hi:int | start <= before_lo; before_lo <= before_hi; before_hi <= stop; start <= after_lo; after_lo <= after_hi; after_hi <= stop]
    @(cfi_side, int before_lo, int before_hi, int after_lo, int after_hi)

implement cfi_terminal (cfi, start, stop) =
  case+ _terminal(cfi, start, stop, start, false) of
  | ~TerminalNone() => @(CfiSideNone(), start, start, start, start)
  | ~TerminalAt(open_at) => let
      val value_start = open_at + 1
      val close = _assertion_close(cfi, stop, value_start)
      val text_end = _value_end(cfi, stop, value_start)
      val params = text_end + 1
      val side = (if params + 2 < close then
          (if _byte(cfi, params) = 115 then
            (if _byte(cfi, params + 1) = 61 then
              (if _byte(cfi, params + 2) = 98 then CfiSideBefore() else if _byte(cfi, params + 2) = 97 then CfiSideAfter() else CfiSideNone())
             else CfiSideNone())
           else CfiSideNone())
        else CfiSideNone()): cfi_side
    in
      case+ _comma_in(cfi, text_end, value_start) of
      | ~CommaAt(comma) =>
        if comma >= value_start then @(side, value_start, comma, comma + 1, text_end)
        else @(side, value_start, text_end, start, start)
      | ~CommaNone() => @(side, value_start, text_end, start, start)
    end
