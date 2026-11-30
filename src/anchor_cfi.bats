(* anchor_cfi -- Quire's place (a content node and an offset in it) as an EPUB CFI, and a CFI as a place
   (keyword: anchor-cfi, #902, a piece of #603)

   The numbering of the content nodes is content_numbers.bats's (the one render, search and read aloud use), the steps
   are cfi.bats's. An offset is in UTF-16 units of the node's piece, as the page counts them; a CFI's offset is in the
   units of the whole text between two elements, so a text cut into pieces of 64 KiB (#568) gives the same CFI as the
   text uncut. The detail is in .claude/rules/cfi.md. *)

#target wasm begin

#include "share/atspre_staload.hats"

#use array as A
#use xml-tree as X

staload "cut.sats"
staload "cfi.sats"
staload "content_numbers.sats"

(* "epubcfi(/6/N[idref]!steps)" for offset units into content node node of the chapter (the spine item index, its
   idref data[idref_offset, idref_offset + idref_len)): CfiNowhere when the chapter has no such node or the node
   has no such offset (an element has the offset 0 only), CfiNoRoom when it does not fit the buffer *)
#pub fn anchor_cfi {l:agz}{n:pos}{cs:$A.cells}{tree_size:nat}{bl:agz}{bn:pos}{il:agz}{idref_size:pos}{idref_offset,idref_len:nat | idref_offset + idref_len <= idref_size}
  (data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), nodes: !$X.xml_node_list(n, tree_size), node: int, offset: Int, index: Nat,
   idref: !$A.borrow(byte, il, idref_size), idref_offset: int idref_offset, idref_len: int idref_len, buf: !$A.arr(byte, bl, bn), cap: int bn): cfi_written(bn)

implement anchor_cfi {l}{n}{cs}{tree_size}{bl}{bn}{il}{idref_size}{idref_offset,idref_len}
  (data, bytes, nodes, node, offset, index, idref, idref_offset, idref_len, buf, cap) =
  case+ content_place_of(data, bytes, nodes, node) of
  | ~ContentNowhere() => CfiNowhere()
  | ~ContentAtElement(name_offset) =>
    if offset = 0 then cfi_make(data, nodes, name_offset, index, idref, idref_offset, idref_len, buf, cap)
    else CfiNowhere()
  | ~ContentAtPiece(start, stop) =>
    (case+ cfi_position_of_units(data, start, stop, offset) of
     | ~UnitsEnded() => CfiNowhere()
     | ~UnitsAt(position) => cfi_make(data, nodes, position, index, idref, idref_offset, idref_len, buf, cap))

(* The content node and the offset the place of a CFI is (a range's start): ContentAnchorNone when the CFI
   points at nothing in this chapter, or at a place that is in no content node (a tag, a comment, html or body) *)
#pub fn cfi_anchor {l:agz}{n:pos}{cs:$A.cells}{tree_size:nat}{cl:agz}{cn:pos}{len:pos | len <= cn}
  (data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), nodes: !$X.xml_node_list(n, tree_size), cfi: !$A.borrow(byte, cl, cn), len: int len): content_anchor

(* The anchor of a place; its position in the chapter *)
fn _anchor_of_place {l:agz}{n:pos}{cs:$A.cells}{tree_size:nat}
  (data: !$A.borrow(byte, l, n), bytes: !$A.cborrow(l, n, cs), nodes: !$X.xml_node_list(n, tree_size), place: cfi_place): content_anchor =
  case+ place of
  | ~CfiElement(position) => content_anchor_of(data, bytes, nodes, position)
  | ~CfiText(position) => content_anchor_of(data, bytes, nodes, position)
  | ~CfiEmptyText(position) => content_anchor_of(data, bytes, nodes, position)
  | ~CfiNoPlace() => ContentAnchorNone()

implement cfi_anchor (data, bytes, nodes, cfi, len) = let
  val @(start_place, finish_place) = cfi_resolve_range(data, nodes, cfi, len)
  (* a range's end is not an anchor of its own *)
  val () = (case+ finish_place of
    | ~CfiElement(_) => ()
    | ~CfiText(_) => ()
    | ~CfiEmptyText(_) => ()
    | ~CfiNoPlace() => ())
in _anchor_of_place(data, bytes, nodes, start_place) end

end
