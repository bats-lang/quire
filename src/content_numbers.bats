(* content_numbers -- how a chapter's content nodes are numbered, as a function of its parsed tree, written once
   (#902, a piece of #603)

   A content node is what render makes in the page: an element, and each piece of a text (a text of 64 KiB or more is
   cut into pieces by cut.bats, #568). Render, search and read aloud each walk the tree and number them in document
   order, and a stored place is a node's number and an offset in it, so the walks must number alike. The rule is here
   once:

   * head, title, meta, link, style and script take no number and their children are not entered (head's links to
     sheets are render's business); html and body take none either, and their children are numbered where they are;
   * br, hr, img and image take one number each, and their children are not entered;
   * any other element takes one number, and its children follow;
   * a text takes as many numbers as it has pieces (pieces_find), a text of white space between blocks and a text in
     a math element included.

   `content_element_of` says which of those an element is, and render, search and read aloud match on it, so none
   keeps its own list of names. The mapping to and from the chapter's source is here too, over the same rule:
   `content_place_of` finds where a node is (an element's name or a piece of a text), `content_anchor_of` the node
   and the offset (in UTF-16 units of the piece, as the page counts them) of a byte position. A position at the
   border of two pieces of a text, or of two texts that a comment splits, is the end of the earlier one: the two
   places have the same steps in a CFI *)

#target wasm begin

#include "share/atspre_staload.hats"

#use array as A
#use xml-tree as X

staload "epub_xml.sats"
staload "cut.sats"
staload "cfi.sats"

(* What an element is to the numbering *)
#pub datatype content_element =
  | ContentHead
  | ContentSkipped
  | ContentStyle
  | ContentHtml
  | ContentBody
  | ContentBreak
  | ContentRule
  | ContentImage
  | ContentSvgImage
  | ContentOther

(* Which an element is, by its name: head (no number, its links are render's), title, meta, link, style and script
   (no number), html and body (none, transparent), br, hr, img and image (one number, no children entered), any other
   (one number and its children) *)
#pub fn content_element_of {l:agz}{n:pos}{name_offset,name_len:nat | name_offset + name_len <= n}
  (data: !$A.borrow(byte, l, n), name_offset: int name_offset, name_len: int name_len): content_element

implement content_element_of {l}{n}{name_offset,name_len} (data, name_offset, name_len) = let
  fn is {pattern_len:pos} (data: !$A.borrow(byte, l, n), pattern: &(@[char][pattern_len]), pattern_len: int pattern_len): bool =
    xml_name_eq(data, name_offset, name_len, pattern, pattern_len)
  var head = @[char][4]('h', 'e', 'a', 'd')
  var title = @[char][5]('t', 'i', 't', 'l', 'e')
  var meta = @[char][4]('m', 'e', 't', 'a')
  var link = @[char][4]('l', 'i', 'n', 'k')
  var style = @[char][5]('s', 't', 'y', 'l', 'e')
  var script = @[char][6]('s', 'c', 'r', 'i', 'p', 't')
  var html = @[char][4]('h', 't', 'm', 'l')
  var body = @[char][4]('b', 'o', 'd', 'y')
  var break_ = @[char][2]('b', 'r')
  var rule = @[char][2]('h', 'r')
  var image = @[char][3]('i', 'm', 'g')
  var svg_image = @[char][5]('i', 'm', 'a', 'g', 'e')
in
  if is(data, head, 4) then ContentHead()
  else if is(data, title, 5) then ContentSkipped()
  else if is(data, meta, 4) then ContentSkipped()
  else if is(data, link, 4) then ContentSkipped()
  else if is(data, style, 5) then ContentStyle()
  else if is(data, script, 6) then ContentSkipped()
  else if is(data, html, 4) then ContentHtml()
  else if is(data, body, 4) then ContentBody()
  else if is(data, break_, 2) then ContentBreak()
  else if is(data, rule, 2) then ContentRule()
  else if is(data, image, 3) then ContentImage()
  else if is(data, svg_image, 5) then ContentSvgImage()
  else ContentOther()
end

(* Where a content node is in a chapter of n bytes: an element's name offset, the bytes [start, stop) of a piece of a
   text, or nowhere (the chapter has no such node) *)
#pub datavtype content_place(n:int) =
  | {name_offset:nat | name_offset <= n} ContentAtElement(n) of (int name_offset)
  | {start,stop:nat | start <= stop; stop <= n} ContentAtPiece(n) of (int start, int stop)
  | ContentNowhere(n)

(* The node and the offset a byte position is, or none: the position is in no node (a tag, a comment, a skipped
   element, html or body) *)
#pub datavtype content_anchor =
  | ContentAnchorAt of (Nat, Nat)
  | ContentAnchorNone

(* The bytes [start, stop) of the piece number index (from 0) of the text of text_len bytes at offset: the text itself
   when it is under 64 KiB, else cut as cut_find cuts it (the last piece, when index is past the count) *)
fun _piece_range {l:agz}{n:pos}{cs:$A.cells}{offset,text_len:nat | offset + text_len <= n} .<text_len>.
  (bytes: !$A.cborrow(l, n, cs), offset: int offset, text_len: int text_len, index: int)
  : [start,stop:nat | start <= stop; stop <= n] @(int start, int stop) =
  if text_len < 65536 then @(offset, offset + text_len)
  else let
    val (_ | cut) = cut_find(bytes, offset, text_len)
  in
    if index <= 0 then @(offset, offset + cut)
    else _piece_range(bytes, offset + cut, text_len - cut, index - 1)
  end

(* How far a walk looking for a node got: the next number to give, or the place found *)
datavtype find_walk(n:int) =
  | FindNext(n) of (int)
  | FindFound(n) of (content_place(n))

fun _find_nodes {l:agz}{n:pos}{cs:$A.cells}{tree_size:nat} .<tree_size, 1>.
  (data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), nodes: !$X.xml_node_list(n, tree_size), target: int, next: int): find_walk(n) =
  case+ nodes of
  | $X.xml_nodes_cons(node, rest) =>
    (case+ _find_node(data, bytes, node, target, next) of
     | ~FindFound(place) => FindFound(place)
     | ~FindNext(after) => _find_nodes(data, bytes, rest, target, after))
  | $X.xml_nodes_nil() => FindNext(next)

and _find_node {l:agz}{n:pos}{cs:$A.cells}{tree_size:pos} .<tree_size, 0>.
  (data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), node: !$X.xml_node(n, tree_size), target: int, next: int): find_walk(n) =
  case+ node of
  | $X.xml_text(offset, text_len) => let
      val (_ | count) = pieces_find(bytes, offset, text_len)
    in
      if target < next + count then let
          val @(start, stop) = _piece_range(bytes, offset, text_len, target - next)
        in FindFound(ContentAtPiece(start, stop)) end
      else FindNext(next + count)
    end
  | $X.xml_element(name_offset, name_len, _, children) =>
    (case+ content_element_of(data, name_offset, name_len) of
     | ContentHead() => FindNext(next)
     | ContentSkipped() => FindNext(next)
     | ContentStyle() => FindNext(next)
     | ContentHtml() => _find_nodes(data, bytes, children, target, next)
     | ContentBody() => _find_nodes(data, bytes, children, target, next)
     | ContentBreak() => if target = next then FindFound(ContentAtElement(name_offset)) else FindNext(next + 1)
     | ContentRule() => if target = next then FindFound(ContentAtElement(name_offset)) else FindNext(next + 1)
     | ContentImage() => if target = next then FindFound(ContentAtElement(name_offset)) else FindNext(next + 1)
     | ContentSvgImage() => if target = next then FindFound(ContentAtElement(name_offset)) else FindNext(next + 1)
     | ContentOther() =>
       if target = next then FindFound(ContentAtElement(name_offset))
       else _find_nodes(data, bytes, children, target, next + 1))

(* Where content node number node is: render's numbering over the tree *)
#pub fn content_place_of {l:agz}{n:pos}{cs:$A.cells}{tree_size:nat}
  (data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), nodes: !$X.xml_node_list(n, tree_size), node: int): content_place(n)

implement content_place_of (data, bytes, nodes, node) =
  case+ _find_nodes(data, bytes, nodes, node, 0) of
  | ~FindFound(place) => place
  | ~FindNext(_) => ContentNowhere()

(* The piece of the text of text_len bytes at offset that holds position (position <= offset + text_len): its number
   from index and its bytes; the first piece that does, so a position at a border is the earlier piece's end *)
fun _piece_of {l:agz}{n:pos}{cs:$A.cells}{offset,text_len:nat | offset + text_len <= n}{position:nat | position <= offset + text_len}{index:nat} .<text_len>.
  (bytes: !$A.cborrow(l, n, cs), offset: int offset, text_len: int text_len, position: int position, index: int index)
  : [found:nat][start,stop:nat | start <= stop; stop <= n; position <= stop] @(int found, int start, int stop) =
  if text_len < 65536 then @(index, offset, offset + text_len)
  else let
    val (_ | cut) = cut_find(bytes, offset, text_len)
  in
    if position <= offset + cut then @(index, offset, offset + cut)
    else _piece_of(bytes, offset + cut, text_len - cut, position, index + 1)
  end

(* How far a walk looking for a position got: the next number to give, or the node and the offset *)
datavtype anchor_walk =
  | AnchorNext of (Nat)
  | AnchorFound of (Nat, Nat)

fun _anchor_nodes {l:agz}{n:pos}{cs:$A.cells}{tree_size:nat}{position:nat} .<tree_size, 1>.
  (data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), nodes: !$X.xml_node_list(n, tree_size), position: int position, next: Nat): anchor_walk =
  case+ nodes of
  | $X.xml_nodes_cons(node, rest) =>
    (case+ _anchor_node(data, bytes, node, position, next) of
     | ~AnchorFound(found_node, found_offset) => AnchorFound(found_node, found_offset)
     | ~AnchorNext(after) => _anchor_nodes(data, bytes, rest, position, after))
  | $X.xml_nodes_nil() => AnchorNext(next)

and _anchor_node {l:agz}{n:pos}{cs:$A.cells}{tree_size:pos}{position:nat} .<tree_size, 0>.
  (data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), node: !$X.xml_node(n, tree_size), position: int position, next: Nat): anchor_walk =
  case+ node of
  | $X.xml_text(offset, text_len) => let
      val (_ | count) = pieces_find(bytes, offset, text_len)
    in
      if position < offset then AnchorNext(next + count)
      else if position > offset + text_len then AnchorNext(next + count)
      else let
        val @(index, start, stop) = _piece_of(bytes, offset, text_len, position, 0)
        val units = cfi_units_of_span(data, start, stop, position)
      in AnchorFound(next + index, units) end
    end
  | $X.xml_element(name_offset, name_len, _, children) =>
    (case+ content_element_of(data, name_offset, name_len) of
     | ContentHead() => AnchorNext(next)
     | ContentSkipped() => AnchorNext(next)
     | ContentStyle() => AnchorNext(next)
     | ContentHtml() => _anchor_nodes(data, bytes, children, position, next)
     | ContentBody() => _anchor_nodes(data, bytes, children, position, next)
     | ContentBreak() => if position = name_offset then AnchorFound(next, 0) else AnchorNext(next + 1)
     | ContentRule() => if position = name_offset then AnchorFound(next, 0) else AnchorNext(next + 1)
     | ContentImage() => if position = name_offset then AnchorFound(next, 0) else AnchorNext(next + 1)
     | ContentSvgImage() => if position = name_offset then AnchorFound(next, 0) else AnchorNext(next + 1)
     | ContentOther() =>
       if position = name_offset then AnchorFound(next, 0)
       else _anchor_nodes(data, bytes, children, position, next + 1))

(* The content node and the offset (UTF-16 units into the piece) that byte position of the chapter is *)
#pub fn content_anchor_of {l:agz}{n:pos}{cs:$A.cells}{tree_size:nat}{position:int}
  (data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), nodes: !$X.xml_node_list(n, tree_size), position: int position): content_anchor

implement content_anchor_of {l}{n}{cs}{tree_size}{position} (data, bytes, nodes, position) =
  if position < 0 then ContentAnchorNone()
  else
    (case+ _anchor_nodes(data, bytes, nodes, position, 0) of
     | ~AnchorFound(node, offset) => ContentAnchorAt(node, offset)
     | ~AnchorNext(_) => ContentAnchorNone())

end
