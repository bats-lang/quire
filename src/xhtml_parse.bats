(* xhtml_parse -- the parser xml-tree gives (the same trees, the same
   constructors), with one change: a list of siblings is made by a loop,
   not by a call for each sibling (#423).

   xml-tree's _parse_nodes cons-es a node onto the list parsed by a call
   made after it, so the stack grows by a frame for every sibling that is
   read before the list ends. Wasm's stack is 1 MiB (the compiler's
   stack-size, not set by a package), and a chapter of 9000 paragraphs, all
   siblings in one body, ran out of it: the write below the stack went into
   the module's data, no exception was raised, and the chapter was never
   shown (8800 paragraphs were). Here the siblings are collected last first
   in a loop (a tail call), and put in order by another, so the stack
   holds only the depth of the document, not its width. Everything else
   (the scanners, the attributes, the tolerance of a broken document) is
   xml-tree's, copied; the trees are xml-tree's types, freed by its
   free_nodes. The change is owed upstream, where this file can then go:
   bats-lang/xml-tree *)

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use xml-tree as X

#pub fun xhtml_parse
  {lb:agz}{n:pos}
  (data: !$A.borrow(byte, lb, n), len: int n): [sz:nat] $X.xml_node_list(n, sz)

(* What lies right inside an element and has no node here: nothing but comments, a processing instruction, or a CDATA section or another
   declaration (keyword cfi-import, #1487: crengine has a node for the last two) *)
#pub datatype xhtml_unread = NothingUnread | InstructionUnread | SectionUnread

(* That of the element whose name is at data[name_start], in the chapter data[0, len) *)
#pub fn xhtml_unread_in {lb:agz}{n:pos}{name_start:nat | name_start <= n}
  (data: !$A.borrow(byte, lb, n), len: int n, name_start: int name_start): xhtml_unread

(* Whether each tag and processing instruction of the chapter data[0, len) is a name and attributes in quotes, as crengine reads them: one
   that is not moves every element after it in crengine's tree (Parse and ReadIdent, lvxml.cpp; keyword cfi-import, #1487) *)
#pub fn xhtml_read_alike {lb:agz}{n:pos} (data: !$A.borrow(byte, lb, n), len: int n): bool

fn _at {lb:agz}{n:pos}{p:nat | p < n}
  (data: !$A.borrow(byte, lb, n), p: int p): int =
  byte2int0($A.read<byte>(data, p))

fn _is_ws(c: int): bool =
  c = 32 || c = 9 || c = 10 || c = 13

fn _is_name_char(c: int): bool =
  if c >= 97 then c < 123
  else if c >= 65 then c < 91
  else if c = 58 then true
  else if c >= 48 then c < 58
  else c = 95 || c = 45 || c = 46

(* ============================================================
   Scanning helpers
   ============================================================ *)

fun _skip_ws {lb:agz}{n:pos}{p:nat | p <= n} .<n - p>.
  (data: !$A.borrow(byte, lb, n), len: int n, p: int p): [q:int | p <= q; q <= n] int q =
  if p >= len then p
  else if _is_ws(_at(data, p)) then _skip_ws(data, len, p + 1)
  else p

(* Just past the "-->" that ends a comment, or the end *)
fun _skip_comment {lb:agz}{n:pos}{p:nat | p <= n} .<n - p>.
  (data: !$A.borrow(byte, lb, n), len: int n, p: int p): [q:int | p <= q; q <= n] int q =
  if p + 2 >= len then len
  else if _at(data, p) = 45 && _at(data, p + 1) = 45 && _at(data, p + 2) = 62 then p + 3
  else _skip_comment(data, len, p + 1)

(* Just past the "?>" that ends a processing instruction, or the end *)
fun _skip_pi {lb:agz}{n:pos}{p:nat | p <= n} .<n - p>.
  (data: !$A.borrow(byte, lb, n), len: int n, p: int p): [q:int | p <= q; q <= n] int q =
  if p + 1 >= len then len
  else if _at(data, p) = 63 && _at(data, p + 1) = 62 then p + 2
  else _skip_pi(data, len, p + 1)

(* Just past the '>' that closes a declaration opened depth '<' deep
   (nested ones included), or the end *)
fun _skip_doctype {lb:agz}{n:pos}{p:nat | p <= n} .<n - p>.
  (data: !$A.borrow(byte, lb, n), len: int n, p: int p, depth: int): [q:int | p <= q; q <= n] int q =
  if p >= len then len
  else let val c = _at(data, p) in
    if c = 60 then _skip_doctype(data, len, p + 1, depth + 1)
    else if c = 62 then
      (if depth = 1 then p + 1 else _skip_doctype(data, len, p + 1, depth - 1))
    else _skip_doctype(data, len, p + 1, depth)
  end

fun _scan_name {lb:agz}{n:pos}{p:nat | p <= n} .<n - p>.
  (data: !$A.borrow(byte, lb, n), len: int n, p: int p): [q:int | p <= q; q <= n] int q =
  if p >= len then p
  else if _is_name_char(_at(data, p)) then _scan_name(data, len, p + 1)
  else p

(* The first byte q in [p, e) equal to quote, or e *)
fun _scan_quote {lb:agz}{n:pos}{p,e:nat | p <= e; e <= n} .<e - p>.
  (data: !$A.borrow(byte, lb, n), p: int p, e: int e, quote: int): [q:int | p <= q; q <= e] int q =
  if p >= e then e
  else if _at(data, p) = quote then p
  else _scan_quote(data, p + 1, e, quote)

(* Just past the quote that closes a value, or the end *)
fun _skip_quoted {lb:agz}{n:pos}{p:nat | p <= n} .<n - p>.
  (data: !$A.borrow(byte, lb, n), len: int n, p: int p, quote: int): [q:int | p <= q; q <= n] int q =
  if p >= len then p
  else if _at(data, p) = quote then p + 1
  else _skip_quoted(data, len, p + 1, quote)

(* The first '<' at or after p, or the end *)
fun _scan_text {lb:agz}{n:pos}{p:nat | p <= n} .<n - p>.
  (data: !$A.borrow(byte, lb, n), len: int n, p: int p): [q:int | p <= q; q <= n] int q =
  if p >= len then p
  else if _at(data, p) = 60 then p
  else _scan_text(data, len, p + 1)

(* Just past the next '>', or the end *)
fun _skip_closing {lb:agz}{n:pos}{p:nat | p <= n} .<n - p>.
  (data: !$A.borrow(byte, lb, n), len: int n, p: int p): [q:int | p <= q; q <= n] int q =
  if p >= len then p
  else if _at(data, p) = 62 then p + 1
  else _skip_closing(data, len, p + 1)

(* Where a start tag ends, searching from lo: its '>' at t, the "/>" of
   an empty element at t, or no end before the end of the input. Linear:
   a datatype's cell is never freed (there is no GC). *)
datavtype tag_end(n:int, lo:int) =
  | {t:int | lo <= t; t < n} tag_open(n, lo) of int t
  | {t:int | lo <= t; t + 1 < n} tag_self(n, lo) of int t
  | tag_eof(n, lo) of ()

(* A '>' or '/' inside a quoted attribute value does not end the tag. *)
fun _find_tag_end {lb:agz}{n:pos}{p:nat | p <= n} .<n - p>.
  (data: !$A.borrow(byte, lb, n), len: int n, p: int p): [lo:int | p <= lo] tag_end(n, lo) =
  if p >= len then (tag_eof(): tag_end(n, p))
  else let val c = _at(data, p) in
    if c = 62 then (tag_open(p): tag_end(n, p))
    else if c = 47 then
      (if p + 1 >= len then (tag_eof(): tag_end(n, p))
       else if _at(data, p + 1) = 62 then (tag_self(p): tag_end(n, p))
       else _find_tag_end(data, len, p + 1))
    else if c = 34 || c = 39 then _find_tag_end(data, len, _skip_quoted(data, len, p + 1, c))
    else _find_tag_end(data, len, p + 1)
  end

(* ============================================================
   Attribute parser
   ============================================================ *)

(* The attributes name="value" (or 'value') in [p, e), up to the first
   byte that does not continue one. Each one found consumes its name
   (at least one byte), so the metric n - p decreases. *)
fun _parse_attrs {lb:agz}{n:pos}{p,e:nat | p <= e; e <= n} .<n - p>.
  (data: !$A.borrow(byte, lb, n), len: int n, p: int p, e: int e): [sa:nat] $X.xml_attr_list(n, sa) = let
  val p = _skip_ws(data, len, p)
in
  if p >= e then $X.xml_attrs_nil()
  else if ~_is_name_char(_at(data, p)) then $X.xml_attrs_nil()
  else let
    val name_end = _scan_name(data, len, p + 1)
    val p2 = _skip_ws(data, len, name_end)
  in
    if p2 >= e then $X.xml_attrs_nil()
    else if _at(data, p2) <> 61 then $X.xml_attrs_nil()
    else let
      val p3 = _skip_ws(data, len, p2 + 1)
    in
      if p3 >= e then $X.xml_attrs_nil()
      else let val quote = _at(data, p3) in
        if quote = 34 || quote = 39 then let
          val vs = p3 + 1
          val ve = _scan_quote(data, vs, e, quote)
          (* the rest starts past the closing quote; a value that runs to
             e ends the attributes *)
          val rest = (if ve < e then _parse_attrs(data, len, ve + 1, e) else $X.xml_attrs_nil()): [s:nat] $X.xml_attr_list(n, s)
        in $X.xml_attrs_cons(p, name_end - p, vs, ve - vs, rest) end
        else $X.xml_attrs_nil()
      end
    end
  end
end

(* ============================================================
   Parser: siblings by a loop
   ============================================================ *)

(* list's nodes, last first, put in front of out: list reversed onto out *)
fun _reverse_onto {n:int}{list_size,out_size:nat} .<list_size>.
  (list: $X.xml_node_list(n, list_size), out: $X.xml_node_list(n, out_size)): [sz:nat] $X.xml_node_list(n, sz) =
  case+ list of
  | ~$X.xml_nodes_nil() => out
  | ~$X.xml_nodes_cons(node, rest) => _reverse_onto(rest, $X.xml_nodes_cons(node, out))

(* The nodes read, in order, and where they stopped *)
fn _in_order {n:pos}{so_far_size:nat}{p:nat | p <= n}
  (so_far: $X.xml_node_list(n, so_far_size), p: int p): [sz:nat][q:int | p <= q; q <= n] ($X.xml_node_list(n, sz), int q) = let
  val in_order = _reverse_onto(so_far, $X.xml_nodes_nil())
in (in_order, p) end

(* The nodes from p up to a closing tag ("</") or the end, and where they
   stop; so_far holds those already read, last first. The metric is
   lexicographic as xml-tree's is: every call either moves past at least
   one byte, or (the call to _parse_element at the same position) lowers
   the second component. *)
fun _parse_nodes {lb:agz}{n:pos}{p:nat | p <= n}{so_far_size:nat} .<n - p, 1>.
  (data: !$A.borrow(byte, lb, n), len: int n, p: int p, so_far: $X.xml_node_list(n, so_far_size))
  : [sz:nat][q:int | p <= q; q <= n] ($X.xml_node_list(n, sz), int q) =
  if p >= len then _in_order(so_far, p)
  else if _at(data, p) = 60 then
    if p + 1 >= len then _in_order(so_far, p)
    else let val c2 = _at(data, p + 1) in
      if c2 = 33 then let
        (* <!-- comment -->, or <!DOCTYPE ...> and other declarations *)
        val next = (if p + 3 >= len then _skip_doctype(data, len, p + 2, 1)
          else if _at(data, p + 2) = 45 && _at(data, p + 3) = 45 then _skip_comment(data, len, p + 4)
          else _skip_doctype(data, len, p + 2, 1)): [q:int | p + 2 <= q; q <= n] int q
      in _parse_nodes(data, len, next, so_far) end
      else if c2 = 63 then _parse_nodes(data, len, _skip_pi(data, len, p + 2), so_far)
      else if c2 = 47 then _in_order(so_far, p)
      else let
        val (node, next) = _parse_element(data, len, p)
      in _parse_nodes(data, len, next, $X.xml_nodes_cons(node, so_far)) end
    end
  else let
    (* text: at least the byte at p, which is not '<' *)
    val text_end = _scan_text(data, len, p + 1)
  in _parse_nodes(data, len, text_end, $X.xml_nodes_cons($X.xml_text(p, text_end - p), so_far)) end

(* The element whose '<' is at p, and the position just after it. *)
and _parse_element {lb:agz}{n:pos}{p:nat | p + 1 < n} .<n - p, 0>.
  (data: !$A.borrow(byte, lb, n), len: int n, p: int p)
  : [sz:pos][q:int | p < q; q <= n] ($X.xml_node(n, sz), int q) = let
  val name_start = _skip_ws(data, len, p + 1)
  val name_end = _scan_name(data, len, name_start)
  val name_len = name_end - name_start
  val p2 = _skip_ws(data, len, name_end)
in
  case+ _find_tag_end(data, len, p2) of
  | ~tag_self(t) =>
      ($X.xml_element(name_start, name_len, _parse_attrs(data, len, p2, t), $X.xml_nodes_nil()), t + 2)
  | ~tag_eof() =>
      ($X.xml_element(name_start, name_len, _parse_attrs(data, len, p2, len), $X.xml_nodes_nil()), len)
  | ~tag_open(t) => let
      val attrs = _parse_attrs(data, len, p2, t)
      val (children, c) = _parse_nodes(data, len, t + 1, $X.xml_nodes_nil())
      val node = $X.xml_element(name_start, name_len, attrs, children)
    in
      (* past the closing tag "</name>", when it is there *)
      if c + 1 >= len then (node, c)
      else if _at(data, c) = 60 && _at(data, c + 1) = 47 then let
        val q = _skip_closing(data, len, c + 2)
      in (node, q) end
      else (node, c)
    end
end

implement xhtml_parse {lb}{n} (data, len) = let
  val (nodes, _) = _parse_nodes(data, len, 0, $X.xml_nodes_nil())
in nodes end

(* The rest of an element from p, depth elements deep in it, read as _parse_nodes reads it; found is what was found before p *)
fun _unread_from {lb:agz}{n:pos}{p:nat | p <= n} .<n - p>.
  (data: !$A.borrow(byte, lb, n), len: int n, p: int p, depth: Nat, found: xhtml_unread): xhtml_unread =
  if p >= len then found
  else if _at(data, p) <> 60 then _unread_from(data, len, _scan_text(data, len, p + 1), depth, found)
  else if p + 1 >= len then found
  else let val c = _at(data, p + 1) in
    if c = 33 then
      (if p + 3 >= len then found
       else if _at(data, p + 2) = 45 && _at(data, p + 3) = 45 then _unread_from(data, len, _skip_comment(data, len, p + 4), depth, found)
       else if depth <= 0 then SectionUnread()
       else _unread_from(data, len, _skip_doctype(data, len, p + 2, 1), depth, found))
    else if c = 63 then _unread_from(data, len, _skip_pi(data, len, p + 2), depth, (if depth <= 0 then InstructionUnread() else found))
    else if c = 47 then
      (if depth <= 0 then found else _unread_from(data, len, _skip_closing(data, len, p + 2), depth - 1, found))
    else
      (case+ _find_tag_end(data, len, p + 1) of
       | ~tag_open(t) => _unread_from(data, len, t + 1, depth + 1, found)
       | ~tag_self(t) => _unread_from(data, len, t + 2, depth, found)
       | ~tag_eof() => found)
  end

implement xhtml_unread_in (data, len, name_start) =
  case+ _find_tag_end(data, len, name_start) of
  | ~tag_open(t) => _unread_from(data, len, t + 1, 0, NothingUnread())
  | ~tag_self(_) => NothingUnread()
  | ~tag_eof() => NothingUnread()

(* Past a tag or an instruction that was read, or that it is not one crengine reads as it is written *)
datavtype read_end(n:int, lo:int) =
  | {q:int | lo < q; q <= n} ReadTo(n, lo) of int q
  | NotRead(n, lo)

fn _is_letter (c: int): bool = if c >= 97 then c < 123 else if c >= 65 then c < 91 else false

(* The rest of a name with at most one prefix *)
fun _name_rest {lb:agz}{n:pos}{p:nat | p <= n} .<n - p>.
  (data: !$A.borrow(byte, lb, n), len: int n, p: int p, prefixed: bool): [q:int | p <= q; q <= n] int q =
  if p >= len then p
  else let val c = _at(data, p) in
    if ~_is_name_char(c) then p
    else if c <> 58 then _name_rest(data, len, p + 1, prefixed)
    else if prefixed then p
    else _name_rest(data, len, p + 1, true)
  end

(* The end of the name at p, or p when crengine reads none there: it starts with a letter, and what follows it is no tab *)
fn _read_name {lb:agz}{n:pos}{p:nat | p <= n}
  (data: !$A.borrow(byte, lb, n), len: int n, p: int p): [q:int | p <= q; q <= n] int q =
  if p >= len then p
  else if ~_is_letter(_at(data, p)) then p
  else let
    val name_end = _name_rest(data, len, p + 1, false)
  in
    if name_end >= len then p
    else if _at(data, name_end - 1) = 58 then p
    else let val c = _at(data, name_end) in
      if c = 32 || c = 10 || c = 13 || c = 47 || c = 61 || c = 62 || c = 63 then name_end else p
    end
  end

(* The attributes from p to the end of their tag, or of their processing instruction (instruction), whose first "?>" ends it *)
fun _read_attributes {lb:agz}{n:pos}{p:nat | p <= n} .<n - p>.
  (data: !$A.borrow(byte, lb, n), len: int n, p: int p, instruction: bool): [lo:int | p <= lo] read_end(n, lo) = let
  val at = _skip_ws(data, len, p)
in
  if at >= len then (NotRead(): read_end(n, p))
  else let
    val c = _at(data, at)
    val closed = (if at + 1 >= len then false else _at(data, at + 1) = 62): bool
    val name_end = _read_name(data, len, at)
  in
    if (if instruction then false else c = 62) then (ReadTo(at + 1): read_end(n, p))
    else if (if closed then c = (if instruction then 63 else 47): bool else false) then
      (if at + 2 <= len then (ReadTo(at + 2): read_end(n, p)) else (NotRead(): read_end(n, p)))
    else if name_end <= at then (NotRead(): read_end(n, p))
    else let
      val equals = _skip_ws(data, len, name_end)
    in
      if equals >= len then (NotRead(): read_end(n, p))
      else if _at(data, equals) <> 61 then (NotRead(): read_end(n, p))
      else let
        val opening = _skip_ws(data, len, equals + 1)
      in
        if opening >= len then (NotRead(): read_end(n, p))
        else let val quote = _at(data, opening) in
          if ~(quote = 34 || quote = 39) then (NotRead(): read_end(n, p))
          else let
            val closing = _scan_quote(data, opening + 1, len, quote)
          in
            if closing >= len then (NotRead(): read_end(n, p))
            else if (if instruction then _skip_pi(data, len, opening + 1) <= closing else false) then (NotRead(): read_end(n, p))
            else _read_attributes(data, len, closing + 1, instruction)
          end
        end
      end
    end
  end
end

(* The tag or processing instruction whose name is at p *)
fn _read_tag {lb:agz}{n:pos}{p:nat | p <= n}
  (data: !$A.borrow(byte, lb, n), len: int n, p: int p, instruction: bool): [lo:int | p <= lo] read_end(n, lo) = let
  val name_end = _read_name(data, len, p)
in if name_end <= p then (NotRead(): read_end(n, p)) else _read_attributes(data, len, name_end, instruction) end

(* The closing tag whose name is at p *)
fn _read_closing {lb:agz}{n:pos}{p:nat | p <= n}
  (data: !$A.borrow(byte, lb, n), len: int n, p: int p): [lo:int | p <= lo] read_end(n, lo) = let
  val name_end = _read_name(data, len, p)
  val at = _skip_ws(data, len, name_end)
in
  if name_end <= p then (NotRead(): read_end(n, p))
  else if at >= len then (NotRead(): read_end(n, p))
  else if _at(data, at) = 62 then (ReadTo(at + 1): read_end(n, p))
  else (NotRead(): read_end(n, p))
end

(* Whether "[CDATA[" is at p *)
fn _is_section {lb:agz}{n:pos}{p:nat | p <= n} (data: !$A.borrow(byte, lb, n), len: int n, p: int p): bool =
  if p + 6 >= len then false
  else if _at(data, p) <> 91 then false
  else if _at(data, p + 1) <> 67 then false
  else if _at(data, p + 2) <> 68 then false
  else if _at(data, p + 3) <> 65 then false
  else if _at(data, p + 4) <> 84 then false
  else if _at(data, p + 5) <> 65 then false
  else _at(data, p + 6) = 91

(* Just past the "]]>" that ends a CDATA section, or the end *)
fun _skip_section {lb:agz}{n:pos}{p:nat | p <= n} .<n - p>.
  (data: !$A.borrow(byte, lb, n), len: int n, p: int p): [q:int | p <= q; q <= n] int q =
  if p + 2 >= len then len
  else if _at(data, p) = 93 && _at(data, p + 1) = 93 && _at(data, p + 2) = 62 then p + 3
  else _skip_section(data, len, p + 1)

(* That of data[p, len). A CDATA section is read alike when _parse_nodes, which counts its brackets, stops in it or at its end, with no '<'
   of it after that; another declaration ends at its first '>' to crengine, so the instructions in one are looked at too *)
fun _read_alike_from {lb:agz}{n:pos}{p:nat | p <= n} .<n - p>. (data: !$A.borrow(byte, lb, n), len: int n, p: int p): bool =
  if p >= len then true
  else if _at(data, p) <> 60 then _read_alike_from(data, len, _scan_text(data, len, p + 1))
  else if p + 1 >= len then false
  else let val c = _at(data, p + 1) in
    if c = 33 then
      (if p + 3 >= len then false
       else if _at(data, p + 2) = 45 && _at(data, p + 3) = 45 then _read_alike_from(data, len, _skip_comment(data, len, p + 4))
       else if ~_is_section(data, len, p + 2) then _read_alike_from(data, len, p + 2)
       else let
         val section_end = _skip_section(data, len, p + 2)
         val passed = _skip_doctype(data, len, p + 2, 1)
       in
         if passed > section_end then false
         else if _scan_text(data, len, passed) < section_end then false
         else _read_alike_from(data, len, section_end)
       end)
    else
      (case+ (if c = 63 then _read_tag(data, len, p + 2, true) else if c = 47 then _read_closing(data, len, p + 2)
         else _read_tag(data, len, p + 1, false)): [lo:int | p <= lo] read_end(n, lo) of
       | ~ReadTo(q) => _read_alike_from(data, len, q)
       | ~NotRead() => false)
  end

implement xhtml_read_alike (data, len) = _read_alike_from(data, len, 0)
