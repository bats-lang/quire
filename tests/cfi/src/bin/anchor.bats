#target native

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use xml-tree as X

staload "xhtml_parse.sats"
staload "cfi.sats"
staload "content_numbers.sats"
staload "anchor_cfi.sats"

(* What the mapping of a content node and an offset to a CFI and back does that its types cannot say
   (keyword anchor-cfi, #902): the numbering of the nodes of a chapter, the round trip of every node and
   offset of the chapters below, and a text cut into pieces. The numbering rule is content_numbers.bats's
   own, the cut is the stand-in's (tests/cfi/src/cut.bats). *)

val _failures = ref<int>(0)

fn fail (what: string): void = let
  val () = println! ("FAIL ", what)
in !_failures := !_failures + 1 end

fn expect (ok: bool, what: string): void = if ok then () else fail(what)

fun fill_bytes {l:agz}{n:pos}{m:nat | m <= n}{i:nat | i <= m} .<m - i>.
  (target: !$A.arr(byte, l, n), text: string m, m: int m, i: int i): void =
  if i >= m then ()
  else let
    val () = $A.write_byte(target, i, $AR.byte_of_char(string_get_at(text, i)))
  in fill_bytes(target, text, m, i + 1) end

(* target[at, at + m) := text *)
fun fill_text_at {l:agz}{n:pos}{m:nat}{at:nat | at + m <= n}{i:nat | i <= m} .<m - i>.
  (target: !$A.arr(byte, l, n), at: int at, text: string m, m: int m, i: int i): void =
  if i >= m then ()
  else let
    val () = $A.write_byte(target, at + i, $AR.byte_of_char(string_get_at(text, i)))
  in fill_text_at(target, at, text, m, i + 1) end

(* data[at, at + count) := the letter a *)
fun fill_letters {l:agz}{n:pos}{count:nat}{at:nat | at + count <= n} .<count>.
  (target: !$A.arr(byte, l, n), at: int at, count: int count): void =
  if count <= 0 then ()
  else let
    val () = $A.write_byte(target, at, 97)
  in fill_letters(target, at + 1, count - 1) end

(* The first position at or after from where text is in data[0, size), or -1 *)
fun find_text {l:agz}{n:pos}{m:pos}{from:nat | from <= n} .<n - from>.
  (data: !$A.borrow(byte, l, n), size: int n, text: string m, m: int m, from: int from): Int =
  if from >= size then ~1
  else if from + m > size then ~1
  else let
    fun matches {k:nat | k <= m} .<m - k>. (data: !$A.borrow(byte, l, n), k: int k): bool =
      if k >= m then true
      else if from + k >= size then false
      else if byte2int0($A.read<byte>(data, from + k)) = $AR.byte_of_char(string_get_at(text, k)) then matches(data, k + 1)
      else false
  in
    if matches(data, 0) then from else find_text(data, size, text, m, from + 1)
  end

(* Whether first[0, m) of the borrow and second[0, m) are the same bytes *)
fun same_bytes {l:agz}{k:agz}{n:pos}{m:nat | m <= n}{i:nat | i <= m} .<m - i>.
  (first: !$A.borrow(byte, l, n), second: !$A.arr(byte, k, n), m: int m, i: int i): bool =
  if i >= m then true
  else if byte2int0($A.read<byte>(first, i)) = byte2int0($A.get<byte>(second, i)) then same_bytes(first, second, m, i + 1)
  else false

(* What an answer of the writers is: written (and its length), or not *)
datatype written_kind = WrittenKind | NowhereKind | NoRoomKind

fn written_parts {bn:nat} (written: cfi_written(bn)): [length:nat | length <= bn] @(written_kind, int length) =
  case+ written of
  | ~CfiWritten(length) => @(WrittenKind(), length)
  | ~CfiNowhere() => @(NowhereKind(), 0)
  | ~CfiNoRoom() => @(NoRoomKind(), 0)

fn is_written (kind: written_kind): bool =
  case+ kind of | WrittenKind() => true | NowhereKind() => false | NoRoomKind() => false

(* The place of content node node in the chapter, as a kind and the bytes: 1 an element at start, 2 a piece
   [start, stop), 0 nowhere *)
fn place_parts {n:int} (place: content_place(n)): @(int, int, int) =
  case+ place of
  | ~ContentAtElement(name_offset) => @(1, name_offset, name_offset)
  | ~ContentAtPiece(start, stop) => @(2, start, stop)
  | ~ContentNowhere() => @(0, 0, 0)

(* The anchor of the CFI written in the first length bytes of a buffer of 512, none when nothing was written *)
fn anchor_if_written {l:agz}{n:pos}{cs:$A.cells}{size:nat}{cl:agz}{length:nat | length <= 512}
  (data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), nodes: !$X.xml_node_list(n, size), cfi: !$A.borrow(byte, cl, 512), length: int length): content_anchor =
  if length > 0 then cfi_anchor(data, bytes, nodes, cfi, length) else ContentAnchorNone()

(* The anchor's node and offset made a CFI again: as long as the first, the same bytes, and the place it was made
   from (or the start of the pair of units the offset is inside of, or the end of the text before, at a border) *)
fn check_again {l:agz}{n:pos}{cs:$A.cells}{size:nat}{il:agz}{fl:agz}{length:nat | length <= 512}
  (data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), nodes: !$X.xml_node_list(n, size), idref: !$A.borrow(byte, il, 16),
   first_bytes: !$A.borrow(byte, fl, 512), length: int length, node: int, offset: Int, found_node: Nat, found_offset: Nat, what: string): void = let
  val second = $A.alloc<byte>(512)
  val @(again_kind, again_length) = written_parts(anchor_cfi(data, bytes, nodes, found_node, found_offset, 1, idref, 0, 9, second, 512))
  val () = expect(is_written(again_kind) && again_length = length, what)
  val identical = same_bytes(first_bytes, second, length, 0)
  val () = expect(again_length != length || identical, what)
  val () = expect((found_node = node && (found_offset = offset || found_offset + 1 = offset)) || found_node < node, what)
  val () = $A.free<byte>(second)
in end

(* node and offset made a CFI (whether they have one) and the CFI is read back to a place that has the same CFI;
   the place is the node and offset itself unless offset is at a border of two texts, where it is the end of the
   one before (n2 < node) *)
fn check_one {l:agz}{n:pos}{cs:$A.cells}{size:nat}{il:agz}
  (data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), nodes: !$X.xml_node_list(n, size), idref: !$A.borrow(byte, il, 16),
   node: int, offset: Int, what: string): bool = let
  val first = $A.alloc<byte>(512)
  val @(kind, length) = written_parts(anchor_cfi(data, bytes, nodes, node, offset, 1, idref, 0, 9, first, 512))
in
  case+ kind of
  | NowhereKind() => let val () = $A.free<byte>(first) in false end
  | NoRoomKind() => let
      val () = fail(what)
      val () = $A.free<byte>(first)
    in false end
  | WrittenKind() => let
      val @(first_frozen, first_bytes) = $A.freeze<byte>(first)
      val found = anchor_if_written(data, bytes, nodes, first_bytes, length)
      val () = (case+ found of
        | ~ContentAnchorNone() => fail(what)
        | ~ContentAnchorAt(found_node, found_offset) =>
          check_again(data, bytes, nodes, idref, first_bytes, length, node, offset, found_node, found_offset, what))
      val () = $A.drop<byte>(first_frozen, first_bytes)
      val () = $A.free<byte>($A.thaw<byte>(first_frozen))
    in true end
end

(* Whether first[0, m) and second[0, m) are the same bytes *)
fun same_arrays {l:agz}{k:agz}{n:pos}{m:nat | m <= n}{i:nat | i <= m} .<m - i>.
  (first: !$A.arr(byte, l, n), second: !$A.arr(byte, k, n), m: int m, i: int i): bool =
  if i >= m then true
  else if byte2int0($A.get<byte>(first, i)) = byte2int0($A.get<byte>(second, i)) then same_arrays(first, second, m, i + 1)
  else false

(* Whether node and offset have the CFI that cfi_make writes for byte position of the chapter: the text as it is
   whole, which knows nothing of pieces *)
fn same_as_position {l:agz}{n:pos}{cs:$A.cells}{size:nat}{il:agz}{position:nat}
  (data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), nodes: !$X.xml_node_list(n, size), idref: !$A.borrow(byte, il, 16),
   node: int, offset: Int, position: int position): bool = let
  val first = $A.alloc<byte>(512)
  val @(kind, length) = written_parts(anchor_cfi(data, bytes, nodes, node, offset, 1, idref, 0, 9, first, 512))
  val second = $A.alloc<byte>(512)
  val @(whole_kind, whole_length) = written_parts(cfi_make(data, nodes, position, 1, idref, 0, 9, second, 512))
  val identical = same_arrays(first, second, length, 0)
  val same = is_written(kind) && is_written(whole_kind) && length = whole_length && identical
  val () = $A.free<byte>(first)
  val () = $A.free<byte>(second)
in same end

(* The offsets of node from offset by step, while they have a CFI: how many *)
fun check_offsets {l:agz}{n:pos}{cs:$A.cells}{size:nat}{il:agz}{fuel:nat} .<fuel>.
  (data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), nodes: !$X.xml_node_list(n, size), idref: !$A.borrow(byte, il, 16),
   node: int, offset: Int, step: Int, what: string, fuel: int fuel): int =
  if fuel <= 0 then 0
  else if check_one(data, bytes, nodes, idref, node, offset, what) then 1 + check_offsets(data, bytes, nodes, idref, node, offset + step, step, what, fuel - 1)
  else 0

(* Every node from node on, each at every offset (by step): how many offsets in all *)
fun check_nodes {l:agz}{n:pos}{cs:$A.cells}{size:nat}{il:agz}{fuel:nat} .<fuel>.
  (data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), nodes: !$X.xml_node_list(n, size), idref: !$A.borrow(byte, il, 16),
   node: int, step: Int, what: string, fuel: int fuel): int =
  if fuel <= 0 then 0
  else let
    val count = check_offsets(data, bytes, nodes, idref, node, 0, step, what, 400000)
  in
    if count <= 0 then 0 else count + check_nodes(data, bytes, nodes, idref, node + 1, step, what, fuel - 1)
  end

(* A chapter of n bytes in data (rest zero) as a barr: what a check of it needs, then the chapter given back *)
fn with_chapter {l:agz}{n:pos}(doc: $A.arr(byte, l, n), size: int n, step: Int, what: string, wanted_nodes: int): void = let
  val (_ | whole) = $A.barr_of_arr(doc)
  val @(frozen, cells) = $A.barr_freeze(whole)
  val data = $A.cborrow_view(frozen, cells)
  val nodes = xhtml_parse(data, size)
  val idref_array = $A.alloc<byte>(16)
  val () = fill_bytes(idref_array, "chap01ref", 9, 0)
  val @(idref_frozen, idref) = $A.freeze<byte>(idref_array)
  val checked = check_nodes(data, cells, nodes, idref, 0, step, what, 100000)
  val () = expect(checked > wanted_nodes, what)
  val () = println! (what, ": ", checked, " offsets checked")
  (* the first node past the last has no place *)
  val () = $A.drop<byte>(idref_frozen, idref)
  val () = $A.free<byte>($A.thaw<byte>(idref_frozen))
  val () = $X.free_nodes(nodes)
  val () = $A.cborrow_view_drop(frozen, data)
  val () = $A.cborrow_drop(frozen, cells)
  val back = $A.barr_thaw(frozen)
in $A.free<byte>($A.barr_to_arr(back)) end

(* ---------------- the numbering of a chapter ---------------- *)

#define NUMBERED "<html><head><title>T</title><style>p{}</style></head><body><p id=\"first\">Hello &amp; <b>wor</b>ld<br/>x</p><img src=\"i.png\"/><p>&#x1F600;ab</p></body></html>"

fn check_numbering (): void = let
  val doc = $A.alloc<byte>(157)
  val () = fill_bytes(doc, NUMBERED, 157, 0)
  val (_ | whole) = $A.barr_of_arr(doc)
  val @(frozen, cells) = $A.barr_freeze(whole)
  val data = $A.cborrow_view(frozen, cells)
  val nodes = xhtml_parse(data, 157)
  val idref_array = $A.alloc<byte>(16)
  val () = fill_bytes(idref_array, "chap01ref", 9, 0)
  val @(idref_frozen, idref) = $A.freeze<byte>(idref_array)
  (* head (title, style) takes no number; html and body none; p is 0, its text 1, b 2, its text 3, "ld" 4, br 5, "x" 6, img 7, p 8, its text 9 *)
  val @(kind0, at0, _) = place_parts(content_place_of(data, cells, nodes, 0))
  val () = expect(kind0 = 1 && at0 = find_text(data, 157, "p id=", 5, 0), "numbering: the first paragraph is node 0")
  val @(kind1, start1, stop1) = place_parts(content_place_of(data, cells, nodes, 1))
  val () = expect(kind1 = 2 && start1 = find_text(data, 157, "Hello", 5, 0) && stop1 - start1 = 12, "numbering: its text is node 1")
  val @(kind2, at2, _) = place_parts(content_place_of(data, cells, nodes, 2))
  val () = expect(kind2 = 1 && at2 = find_text(data, 157, "b>wor", 5, 0), "numbering: b is node 2")
  val @(kind5, at5, _) = place_parts(content_place_of(data, cells, nodes, 5))
  val () = expect(kind5 = 1 && at5 = find_text(data, 157, "br/", 3, 0), "numbering: br is node 5")
  val @(kind7, at7, _) = place_parts(content_place_of(data, cells, nodes, 7))
  val () = expect(kind7 = 1 && at7 = find_text(data, 157, "img src", 7, 0), "numbering: img is node 7")
  val @(kind9, start9, _) = place_parts(content_place_of(data, cells, nodes, 9))
  val () = expect(kind9 = 2 && start9 = find_text(data, 157, "&#x1F600;", 9, 0), "numbering: the last text is node 9")
  val @(kind10, _, _) = place_parts(content_place_of(data, cells, nodes, 10))
  val () = expect(kind10 = 0, "numbering: there is no node 10")
  (* the offsets of a text are its UTF-16 units: "Hello &amp; " is 8 and the astral reference and "ab" are 4 *)
  val () = expect(check_one(data, cells, nodes, idref, 1, 8, "units: the end of Hello &amp;"), "units: the end of Hello &amp; has a CFI")
  val () = expect(not(check_one(data, cells, nodes, idref, 1, 9, "units: past the end")), "units: past the end has none")
  val () = expect(check_one(data, cells, nodes, idref, 9, 4, "units: the astral reference and ab"), "units: 4 units of the last text")
  val () = expect(not(check_one(data, cells, nodes, idref, 9, 5, "units: past the end")), "units: 5 is past the last text")
  val () = expect(not(check_one(data, cells, nodes, idref, 0, 1, "units: an element")), "units: an element has the offset 0 only")
  val () = $A.drop<byte>(idref_frozen, idref)
  val () = $A.free<byte>($A.thaw<byte>(idref_frozen))
  val () = $X.free_nodes(nodes)
  val () = $A.cborrow_view_drop(frozen, data)
  val () = $A.cborrow_drop(frozen, cells)
  val back = $A.barr_thaw(frozen)
in $A.free<byte>($A.barr_to_arr(back)) end

(* ---------------- round trips ---------------- *)

#define WITH_COMMENT "<html><head><title>T</title></head><body><div id=\"d1\"><p>one<!--c-->two<em>th</em>ree</p><p/><ul><li>a</li><li><!--c-->b</li></ul><br/></div>tail</body></html>"

fn check_round_trips (): void = let
  val first = $A.alloc<byte>(157)
  val () = fill_bytes(first, NUMBERED, 157, 0)
  val () = with_chapter(first, 157, 1, "round trip: numbered chapter", 15)
  val second = $A.alloc<byte>(159)
  val () = fill_bytes(second, WITH_COMMENT, 159, 0)
  val () = with_chapter(second, 159, 1, "round trip: comments, an empty element, text after a block", 15)
in end

(* ---------------- a text cut into pieces ---------------- *)

(* a paragraph of 140000 letters: the stand-in cuts it at 65535, 65535 and 8930 bytes, nodes 1, 2 and 3 *)
fn check_cut (): void = let
  val doc = $A.alloc<byte>(140033)
  val () = fill_bytes(doc, "<html><body><p>", 15, 0)
  val () = fill_letters(doc, 15, 140000)
  val () = fill_text_at(doc, 140015, "</p></body></html>", 18, 0)
  val (_ | whole) = $A.barr_of_arr(doc)
  val @(frozen, cells) = $A.barr_freeze(whole)
  val data = $A.cborrow_view(frozen, cells)
  val nodes = xhtml_parse(data, 140033)
  val idref_array = $A.alloc<byte>(16)
  val () = fill_bytes(idref_array, "chap01ref", 9, 0)
  val @(idref_frozen, idref) = $A.freeze<byte>(idref_array)
  val @(kind1, start1, stop1) = place_parts(content_place_of(data, cells, nodes, 1))
  val @(kind2, start2, stop2) = place_parts(content_place_of(data, cells, nodes, 2))
  val @(kind3, start3, stop3) = place_parts(content_place_of(data, cells, nodes, 3))
  val @(kind4, _, _) = place_parts(content_place_of(data, cells, nodes, 4))
  val () = expect(kind1 = 2 && start1 = 15 && stop1 = 15 + 65535, "cut: the first piece")
  val () = expect(kind2 = 2 && start2 = stop1 && stop2 = start2 + 65535, "cut: the second piece")
  val () = expect(kind3 = 2 && start3 = stop2 && stop3 = 15 + 140000, "cut: the last piece")
  val () = expect(kind4 = 0, "cut: three pieces and no more")
  (* the CFI of an offset in a piece is the CFI of the byte in the whole text *)
  val () = expect(same_as_position(data, cells, nodes, idref, 2, 10, 15 + 65535 + 10), "cut: the second piece, offset 10, is the whole text's 65545")
  val () = expect(same_as_position(data, cells, nodes, idref, 3, 8929, 15 + 139999), "cut: the last piece, its last offset but one")
  val () = expect(same_as_position(data, cells, nodes, idref, 1, 65534, 15 + 65534), "cut: the first piece, its last offset but one")
  val checked = check_nodes(data, cells, nodes, idref, 0, 997, "round trip: a text of three pieces", 100)
  val () = expect(checked > 100, "cut: the offsets of every piece have a CFI")
  val () = println! ("round trip: a text of three pieces: ", checked, " offsets checked")
  val () = $A.drop<byte>(idref_frozen, idref)
  val () = $A.free<byte>($A.thaw<byte>(idref_frozen))
  val () = $X.free_nodes(nodes)
  val () = $A.cborrow_view_drop(frozen, data)
  val () = $A.cborrow_drop(frozen, cells)
  val back = $A.barr_thaw(frozen)
in $A.free<byte>($A.barr_to_arr(back)) end

implement main0 () = let
  val () = check_numbering()
  val () = check_round_trips()
  val () = check_cut()
  val () = if !_failures > 0 then println! ("failures: ", !_failures) else println! ("all ok")
in () end
