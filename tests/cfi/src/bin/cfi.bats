#target native

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use file as F
#use result as R
#use xml-tree as X

staload "xhtml_parse.sats"
staload "cfi.sats"

(* What the CFI module does that its types cannot say: the spec's own
   examples, the steps of every position of generated chapters against a
   generator that knows them, and the way back (keyword cfi, #901). *)

val _failures = ref<int>(0)

fn fail (what: string): void = let
  val () = println! ("FAIL ", what)
in !_failures := !_failures + 1 end

fn expect (ok: bool, what: string): void = if ok then () else fail(what)

(* ---------------- the places cfi_resolve answers ---------------- *)

(* What a check expects of a place; place_parts matches every constructor of
   cfi_place (case+), so a constructor added to it fails here *)
datatype place_kind = ElementKind | TextKind | EmptyTextKind | NoPlaceKind

fn place_parts (place: cfi_place): @(place_kind, Int) =
  case+ place of
  | ~CfiElement(offset) => @(ElementKind(), offset)
  | ~CfiText(offset) => @(TextKind(), offset)
  | ~CfiEmptyText(offset) => @(EmptyTextKind(), offset)
  | ~CfiNoPlace() => @(NoPlaceKind(), 0)

fn same_kind (found: place_kind, wanted: place_kind): bool =
  case+ found of
  | ElementKind() => (case+ wanted of | ElementKind() => true | TextKind() => false | EmptyTextKind() => false | NoPlaceKind() => false)
  | TextKind() => (case+ wanted of | ElementKind() => false | TextKind() => true | EmptyTextKind() => false | NoPlaceKind() => false)
  | EmptyTextKind() => (case+ wanted of | ElementKind() => false | TextKind() => false | EmptyTextKind() => true | NoPlaceKind() => false)
  | NoPlaceKind() => (case+ wanted of | ElementKind() => false | TextKind() => false | EmptyTextKind() => false | NoPlaceKind() => true)

fn is_no_place (kind: place_kind): bool = same_kind(kind, NoPlaceKind())
fn is_element (kind: place_kind): bool = same_kind(kind, ElementKind())
fn is_text (kind: place_kind): bool = same_kind(kind, TextKind())

(* What a check expects of a writer's answer; written_parts matches every
   constructor of cfi_written (case+), so a constructor added to it fails here *)
datatype written_kind = WrittenKind | NowhereKind | NoRoomKind

fn written_parts {bn:nat} (written: cfi_written(bn)): [length:nat | length <= bn] @(written_kind, int length) =
  case+ written of
  | ~CfiWritten(length) => @(WrittenKind(), length)
  | ~CfiNowhere() => @(NowhereKind(), 0)
  | ~CfiNoRoom() => @(NoRoomKind(), 0)

fn is_written (kind: written_kind): bool =
  case+ kind of | WrittenKind() => true | NowhereKind() => false | NoRoomKind() => false
fn is_nowhere (kind: written_kind): bool =
  case+ kind of | WrittenKind() => false | NowhereKind() => true | NoRoomKind() => false
fn is_no_room (kind: written_kind): bool =
  case+ kind of | WrittenKind() => false | NowhereKind() => false | NoRoomKind() => true

(* What cfi_put_spine answered: the length, or none when it did not fit *)
fn spine_written_length {bn:nat} (written: cfi_spine_written(bn)): [length:nat | length <= bn] @(bool, int length) =
  case+ written of
  | ~CfiSpineWritten(length) => @(true, length)
  | ~CfiSpineNoRoom() => @(false, 0)

fn same_side (found: cfi_side, wanted: cfi_side): bool =
  case+ found of
  | CfiSideNone() => (case+ wanted of | CfiSideNone() => true | CfiSideBefore() => false | CfiSideAfter() => false)
  | CfiSideBefore() => (case+ wanted of | CfiSideNone() => false | CfiSideBefore() => true | CfiSideAfter() => false)
  | CfiSideAfter() => (case+ wanted of | CfiSideNone() => false | CfiSideBefore() => false | CfiSideAfter() => true)

(* ---------------- text as bytes ---------------- *)

fun fill_bytes {l:agz}{n:pos}{m:nat | m <= n}{i:nat | i <= m} .<m - i>.
  (target: !$A.arr(byte, l, n), text: string m, m: int m, i: int i): void =
  if i >= m then ()
  else let
    val () = $A.write_byte(target, i, $AR.byte_of_char(string_get_at(text, i)))
  in fill_bytes(target, text, m, i + 1) end

(* Whether target[0, m) is text *)
fun same_bytes {l:agz}{n:pos}{m:nat | m <= n}{i:nat | i <= m} .<m - i>.
  (target: !$A.arr(byte, l, n), text: string m, m: int m, i: int i): bool =
  if i >= m then true
  else if byte2int0($A.get<byte>(target, i)) = $AR.byte_of_char(string_get_at(text, i)) then same_bytes(target, text, m, i + 1)
  else false

(* Whether first[0, m) and second[0, m) are the same bytes *)
fun same_arrays {l:agz}{k:agz}{n:pos}{m:nat | m <= n}{i:nat | i <= m} .<m - i>.
  (first: !$A.arr(byte, l, n), second: !$A.arr(byte, k, n), m: int m, i: int i): bool =
  if i >= m then true
  else if byte2int0($A.get<byte>(first, i)) = byte2int0($A.get<byte>(second, i)) then same_arrays(first, second, m, i + 1)
  else false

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

(* ---------------- checks against a chapter ---------------- *)

(* The steps of position are text *)
fn check_of {l:agz}{n:pos}{size:nat}{m:nat | m <= 255}
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), position: Int, text: string m, m: int m, what: string): void = let
  val buf = $A.alloc<byte>(256)
  val clamped = (if position >= 0 then position else 0): Nat
  val @(kind, length) = written_parts(cfi_of(data, nodes, clamped, buf, 256))
  val same = same_bytes(buf, text, m, 0)
  val () = expect(is_written(kind) && length = m, what)
  val () = (if length = m then expect(same, what) else ())
  val () = $A.free<byte>(buf)
in end

(* The steps text lead to kind and position *)
fn check_resolve {l:agz}{n:pos}{size:nat}{m:pos | m <= 255}
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), text: string m, m: int m, kind: place_kind, position: Int, what: string): void = let
  val steps = $A.alloc<byte>(256)
  val () = fill_bytes(steps, text, m, 0)
  val @(steps_frozen, steps_bytes) = $A.freeze<byte>(steps)
  val @(found_kind, found_position) = place_parts(cfi_resolve(data, nodes, steps_bytes, m, 0))
  val () = expect(same_kind(found_kind, kind), what)
  val () = (if is_no_place(kind) then () else expect(found_position = position, what))
  val () = $A.drop<byte>(steps_frozen, steps_bytes)
  val () = $A.free<byte>($A.thaw<byte>(steps_frozen))
in end

(* ---------------- a chapter parsed for a check ---------------- *)

(* Text as a chapter in an array of 4096 bytes (the rest zero), parsed, the
   tree freed after the checks of the three that follow it *)
fn check_spine {l:agz}{n:pos}{size:nat}
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), digits: Int, yyy: Int): void = let
  val idref = $A.alloc<byte>(16)
  val () = fill_bytes(idref, "chap01ref", 9, 0)
  val @(idref_frozen, idref_bytes) = $A.freeze<byte>(idref)
  val made = $A.alloc<byte>(256)
  val position = (if digits >= 0 then digits + 10 else 0): Nat
  val @(made_kind, length) = written_parts(cfi_make(data, nodes, position, 1, idref_bytes, 0, 9, made, 256))
  val () = expect(is_written(made_kind) && length = 51, "make: the length of the whole identifier")
  val whole = same_bytes(made, "epubcfi(/6/4[chap01ref]!/4[body01]/10[para05]/3:10)", 51, 0)
  val () = expect(whole, "make: epubcfi(/6/4[chap01ref]!/4[body01]/10[para05]/3:10)")
  val () = $A.free<byte>(made)
  (* a range: the second y of yyy through the digit 3, as the specification's own *)
  val range = $A.alloc<byte>(256)
  val range_start = (if yyy >= 0 then yyy + 1 else 0): Nat
  val range_end = (if digits >= 0 then digits + 4 else 0): Nat
  val @(range_kind, range_len) = written_parts(cfi_make_range(data, nodes, range_start, range_end, 1, idref_bytes, 0, 9, range, 256))
  val () = expect(is_written(range_kind) && range_len = 58, "range: the length")
  val range_same = same_bytes(range, "epubcfi(/6/4[chap01ref]!/4[body01]/10[para05],/2/1:1,/3:4)", 58, 0)
  val () = expect(range_same, "range: epubcfi(/6/4[chap01ref]!/4[body01]/10[para05],/2/1:1,/3:4)")
  val () = $A.free<byte>(range)
  (* the other two answers of each writer: a position that is nowhere, a buffer too small *)
  val small = $A.alloc<byte>(12)
  val @(small_kind, _) = written_parts(cfi_of(data, nodes, position, small, 12))
  val () = expect(is_no_room(small_kind), "of: the steps do not fit in 12 bytes")
  val @(small_make_kind, _) = written_parts(cfi_make(data, nodes, position, 1, idref_bytes, 0, 9, small, 12))
  val () = expect(is_no_room(small_make_kind), "make: the spine step does not fit in 12 bytes")
  val () = $A.free<byte>(small)
  val spine_buf = $A.alloc<byte>(8)
  val @(spine_fits, _) = spine_written_length(cfi_put_spine(spine_buf, 8, 0, 1, idref_bytes, 0, 9))
  val () = expect(not(spine_fits), "put_spine: the spine step does not fit in 8 bytes")
  val () = $A.free<byte>(spine_buf)
  val spine_room = $A.alloc<byte>(32)
  val @(spine_fits_room, spine_length) = spine_written_length(cfi_put_spine(spine_room, 32, 0, 1, idref_bytes, 0, 9))
  val () = expect(spine_fits_room && spine_length = 16, "put_spine: /6/4[chap01ref]! is 16 bytes")
  val () = $A.free<byte>(spine_room)
  val tight = $A.alloc<byte>(24)
  val @(tight_kind, _) = written_parts(cfi_make(data, nodes, position, 1, idref_bytes, 0, 9, tight, 24))
  val () = expect(is_no_room(tight_kind), "make: the identifier does not fit in 24 bytes")
  val roomy = $A.alloc<byte>(256)
  val @(nowhere_kind, _) = written_parts(cfi_make(data, nodes, 4090, 1, idref_bytes, 0, 9, roomy, 256))
  val () = expect(is_nowhere(nowhere_kind), "make: a position past the chapter is nowhere")
  val @(range_nowhere_kind, _) = written_parts(cfi_make_range(data, nodes, 4090, range_end, 1, idref_bytes, 0, 9, roomy, 256))
  val () = expect(is_nowhere(range_nowhere_kind), "range: a start past the chapter is nowhere")
  val @(range_nowhere_end_kind, _) = written_parts(cfi_make_range(data, nodes, range_start, 4090, 1, idref_bytes, 0, 9, roomy, 256))
  val () = expect(is_nowhere(range_nowhere_end_kind), "range: an end past the chapter is nowhere")
  val @(range_tight_kind, _) = written_parts(cfi_make_range(data, nodes, range_start, range_end, 1, idref_bytes, 0, 9, tight, 24))
  val () = expect(is_no_room(range_tight_kind), "range: the range does not fit in 24 bytes")
  val () = $A.free<byte>(roomy)
  val () = $A.free<byte>(tight)
  val () = $A.drop<byte>(idref_frozen, idref_bytes)
  val () = $A.free<byte>($A.thaw<byte>(idref_frozen))
in end

(* The places of the identifier text, a range or one place *)
fn check_range {l:agz}{n:pos}{size:nat}{m:pos | m <= 255}
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), text: string m, m: int m,
   start_kind: place_kind, start: Int, finish_kind: place_kind, finish: Int, what: string): void = let
  val steps = $A.alloc<byte>(256)
  val () = fill_bytes(steps, text, m, 0)
  val @(steps_frozen, steps_bytes) = $A.freeze<byte>(steps)
  val @(found_start_place, found_finish_place) = cfi_resolve_range(data, nodes, steps_bytes, m)
  val @(found_start_kind, found_start) = place_parts(found_start_place)
  val @(found_finish_kind, found_finish) = place_parts(found_finish_place)
  val () = expect(same_kind(found_start_kind, start_kind), what)
  val () = expect(found_start = start, what)
  val () = expect(same_kind(found_finish_kind, finish_kind), what)
  val () = expect(found_finish = finish, what)
  val () = $A.drop<byte>(steps_frozen, steps_bytes)
  val () = $A.free<byte>($A.thaw<byte>(steps_frozen))
in end

(* cfi_body, cfi_spine and cfi_terminal on text *)
fn check_parts {m:pos | m <= 255}
  (text: string m, m: int m, body_start: Int, body_stop: Int, spine_is_item: bool, spine_item: Int, side: cfi_side, what: string): void = let
  val steps = $A.alloc<byte>(256)
  val () = fill_bytes(steps, text, m, 0)
  val @(steps_frozen, steps_bytes) = $A.freeze<byte>(steps)
  val @(start, stop) = cfi_body(steps_bytes, m)
  val () = expect(start = body_start, what)
  val () = expect(stop = body_stop, what)
  val @(step, _) = cfi_spine(steps_bytes, start, stop)
  val @(found_is_item, found_item) = (case+ step of
    | ~CfiSpineItem(item) => @(true, item)
    | ~CfiNotSpine() => @(false, 0)): @(bool, Int)
  val () = expect(found_is_item = spine_is_item, what)
  val () = (if spine_is_item then expect(found_item = spine_item, what) else ())
  val @(found_side, _, _, _, _) = cfi_terminal(steps_bytes, start, stop)
  val () = expect(same_side(found_side, side), what)
  val () = $A.drop<byte>(steps_frozen, steps_bytes)
  val () = $A.free<byte>($A.thaw<byte>(steps_frozen))
in end

(* The spans cfi_terminal gives for the text assertion of text are before and after *)
fn check_assertion {m:pos | m <= 255}{b,a:nat | b <= 8; a <= 8}
  (text: string m, m: int m, before: string b, b: int b, after: string a, a: int a, what: string): void = let
  val steps = $A.alloc<byte>(256)
  val () = fill_bytes(steps, text, m, 0)
  val @(steps_frozen, steps_bytes) = $A.freeze<byte>(steps)
  val @(start, stop) = cfi_body(steps_bytes, m)
  val @(_, before_lo, before_hi, after_lo, after_hi) = cfi_terminal(steps_bytes, start, stop)
  val () = expect(before_hi - before_lo = b, what)
  val () = expect(after_hi - after_lo = a, what)
  val () = $A.drop<byte>(steps_frozen, steps_bytes)
  val () = $A.free<byte>($A.thaw<byte>(steps_frozen))
in end

(* ---------------- every position of a chapter ---------------- *)

(* Every byte position of the chapter that has steps: the steps resolve to a
   place, and the steps of that place are the same (the place is the position
   itself in a chapter with no comment inside a text); how many there were is
   returned, with the failures in _failures *)
fun round_trip_all {l:agz}{n:pos}{size:nat}{position:nat | position <= n} .<n - position>.
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), size: int n, position: int position, count: Nat): Nat =
  if position >= size then count
  else let
    val made = $A.alloc<byte>(256)
    val @(made_kind, used) = written_parts(cfi_of(data, nodes, position, made, 256))
    val length_made = is_written(made_kind)
    val again = $A.alloc<byte>(256)
    val @(made_frozen, made_bytes) = $A.freeze<byte>(made)
    val @(kind, found) = place_parts(cfi_resolve(data, nodes, made_bytes, used, 0))
    val found_nat = (if found >= 0 then found else 0): Nat
    val @(again_kind, again_length) = written_parts(cfi_of(data, nodes, found_nat, again, 256))
    val () = $A.drop<byte>(made_frozen, made_bytes)
    val made_back = $A.thaw<byte>(made_frozen)
    val identical = same_arrays(made_back, again, used, 0)
    val lead = byte2int0($A.read<byte>(data, position))
    val inside_character = lead >= 128 && lead < 192
    val () = (if length_made then (expect(is_element(kind) || is_text(kind), "round trip: the steps resolve to a place");
                                   expect(inside_character || found = position, "round trip: the place is the position");
                                   expect(is_written(again_kind) && again_length = used, "round trip: the same length of steps");
                                   expect(identical, "round trip: the same steps")) else ())
    val () = $A.free<byte>(made_back)
    val () = $A.free<byte>(again)
  in round_trip_all(data, nodes, size, position + 1, (if length_made then count + 1 else count)) end

(* ---------------- the spec's chapter ---------------- *)

(* chapter01.xhtml of the specification (https://idpf.org/epub/linking/cfi/,
   "Examples"): <body id="body01">, its fifth element the paragraph
   para05, "xxx", <em>yyy</em>, "0123456789", and its eighth the image svgimg *)
#define SPEC_DOC "<html xmlns=\"http://www.w3.org/1999/xhtml\"><head><title>t</title></head><body id=\"body01\"><h1>a</h1><p>b</p><p>c</p><p>d</p><p id=\"para05\">xxx<em>yyy</em>0123456789</p><p>e</p><p>f</p><img id=\"svgimg\" src=\"x.png\"/></body></html>"

fn check_spec (): void = let
  val doc = $A.alloc<byte>(4096)
  val () = fill_bytes(doc, SPEC_DOC, 228, 0)
  val @(doc_frozen, data) = $A.freeze<byte>(doc)
  val nodes = xhtml_parse(data, 4096)
  val digits = find_text(data, 4096, "0123456789", 10, 0)
  val xxx = find_text(data, 4096, "xxx", 3, 0)
  val yyy = find_text(data, 4096, "yyy", 3, 0)
  val image = find_text(data, 4096, "img id", 6, 0)
  val body = find_text(data, 4096, "body id", 7, 0)
  val () = check_of(data, nodes, digits + 10, "/4[body01]/10[para05]/3:10", 26, "spec: right after the digit 9")
  val () = check_of(data, nodes, image, "/4[body01]/16[svgimg]", 21, "spec: the image")
  val () = check_of(data, nodes, xxx, "/4[body01]/10[para05]/1:0", 25, "spec: just before xxx")
  val () = check_of(data, nodes, yyy, "/4[body01]/10[para05]/2/1:0", 27, "spec: just before yyy")
  val () = check_of(data, nodes, yyy + 3, "/4[body01]/10[para05]/2/1:3", 27, "spec: just after yyy")
  val () = check_resolve(data, nodes, "/4[body01]/10[para05]/3:10", 26, TextKind(), digits + 10, "spec: resolve the 9")
  val () = check_resolve(data, nodes, "/4[body01]/16[svgimg]", 21, ElementKind(), image, "spec: resolve the image")
  val () = check_resolve(data, nodes, "/4[body01]/10[para05]/1:0", 25, TextKind(), xxx, "spec: resolve before xxx")
  val () = check_resolve(data, nodes, "/4[body01]/10[para05]/2/1:0", 27, TextKind(), yyy, "spec: resolve before yyy")
  val () = check_resolve(data, nodes, "/4[body01]/10[para05]/2/1:3", 27, TextKind(), yyy + 3, "spec: resolve after yyy")
  (* the ids correct a path: step 12 is not para05, the id is *)
  val () = check_resolve(data, nodes, "/4[body01]/12[para05]/3:10", 26, TextKind(), digits + 10, "an id that is not where the step says is looked for")
  val () = check_resolve(data, nodes, "/4[body01]/12[nowhere]/3:10", 27, NoPlaceKind(), 0, "an id that is nowhere is no place")
  val () = check_resolve(data, nodes, "/4[bogus]/10[para05]/3:10", 25, NoPlaceKind(), 0, "an id nowhere in the chapter is a place of another version of it, no place")
  (* a step past the elements, and the chunk of no text *)
  val () = check_resolve(data, nodes, "/4[body01]/18", 13, EmptyTextKind(), body, "the step after the last element is a place in the body")
  val () = check_resolve(data, nodes, "/4[body01]/20", 13, NoPlaceKind(), 0, "two past the last element is nothing")
  val () = check_resolve(data, nodes, "/4[body01]/1:0", 14, EmptyTextKind(), body, "an empty first chunk")
  val () = check_resolve(data, nodes, "/4[body01]/1:1", 14, NoPlaceKind(), 0, "an offset into an empty chunk")
  val () = check_resolve(data, nodes, "/4[body01]/10[para05]/3:11", 26, NoPlaceKind(), 0, "an offset past the end of the text")
  val () = check_resolve(data, nodes, "/4[body01]/10[para05]/3:0", 25, TextKind(), digits, "the start of a text")
  val () = check_resolve(data, nodes, "/4[body01]/10[para05]/0", 23, TextKind(), xxx, "the virtual step 0")
  val () = check_resolve(data, nodes, "/4[body01]/10[para05]!/4", 24, NoPlaceKind(), 0, "an indirection inside the chapter")
  val () = check_resolve(data, nodes, "/4[body01]/10:3", 15, NoPlaceKind(), 0, "an offset on an element")
  val () = check_resolve(data, nodes, "/4[body01]/10[para05]/3:4[012,456;s=a]", 38, TextKind(), digits + 4, "assertions and side bias are not used to find the place")
  val () = check_resolve(data, nodes, "/4[body01]/10[para05]/2/1:3[;s=b]", 33, TextKind(), yyy + 3, "side bias after an offset")
  val () = check_resolve(data, nodes, "/4[body01]/16[svgimg]~23.5@97.6", 31, ElementKind(), image, "a temporal and spatial offset after an element")
  val () = check_resolve(data, nodes, "/6/4[chap01ref]!/4", 18, NoPlaceKind(), 0, "the spine step is not the chapter's steps")
  val () = check_spine(data, nodes, digits, yyy)
  val () = check_range(data, nodes, "epubcfi(/6/4[chap01ref]!/4[body01]/10[para05],/2/1:1,/3:4)", 58, TextKind(), yyy + 1, TextKind(), digits + 4, "the specification's range")
  val () = check_range(data, nodes, "epubcfi(/6/4[chap01ref]!/4[body01]/10[para05],/3:4)", 51, NoPlaceKind(), 0, NoPlaceKind(), 0, "one comma is not a range")
  val () = check_range(data, nodes, "epubcfi(/6/4[chap01ref]!/4[body01]/10[para05]/3:10)", 51, TextKind(), digits + 10, TextKind(), digits + 10, "one place is both ends")
  val () = check_range(data, nodes, "epubcfi(/6/4[chap01ref]!/4[body01]/10[para05]/2,/1:1,/1:2)", 58, TextKind(), yyy + 1, TextKind(), yyy + 2, "a range inside one element")
  val () = check_parts("epubcfi(/6/4[chap01ref]!/4[body01]/10[para05]/3:10)", 51, 8, 50, true, 4, CfiSideNone(), "the parts of an identifier")
  val () = check_parts("/4[body01]/10[para05]/2/1:3[;s=b]", 33, 0, 33, false, 0, CfiSideBefore(), "side bias before")
  val () = check_parts("/4[body01]/10[para05]/2/1:3[;s=a]", 33, 0, 33, false, 0, CfiSideAfter(), "side bias after")
  val () = check_parts("/4[body01]/10[para05]/3:4[012,456]", 34, 0, 34, false, 0, CfiSideNone(), "no side bias")
  val () = check_assertion("/4[body01]/10[para05]/3:4[012,456]", 34, "012", 3, "456", 3, "the text before and after")
  val spec_positions = round_trip_all(data, nodes, 4096, 0, 0)
  val () = expect(spec_positions > 40, "round trip: the specification's chapter has more than forty positions")
  val () = println! ("the specification's chapter: ", spec_positions, " positions round trip")
  val () = check_assertion("/4[body01]/10[para05]/3:4[,456]", 31, "", 0, "456", 3, "the text after only")
  val () = $X.free_nodes(nodes)
  val () = $A.drop<byte>(doc_frozen, data)
  val () = $A.free<byte>($A.thaw<byte>(doc_frozen))
in end

(* ---------------- a chapter of another reading system ---------------- *)

(* Whether data[at, at + m) is text *)
fun bytes_are {l:agz}{n:pos}{m:nat}{i:nat | i <= m} .<m - i>.
  (data: !$A.borrow(byte, l, n), size: int n, at: Int, text: string m, m: int m, i: int i): bool =
  if i >= m then true
  else if at + i < 0 then false
  else if at + i >= size then false
  else if byte2int0($A.read<byte>(data, at + i)) = $AR.byte_of_char(string_get_at(text, i)) then bytes_are(data, size, at, text, m, i + 1)
  else false

fn close_result (closed: $R.result(int, $F.io_error)): void =
  case+ closed of
  | ~$R.ok(_) => ()
  | ~$R.err(_) => ()

(* The file at path into doc (32768 bytes); the bytes read, 0 when it cannot be *)
fn load_file {l:agz}{m:pos | m < 1048576} (doc: !$A.arr(byte, l, 32768), path: string m, m: int m): Nat = let
  val name = $A.alloc<byte>(m)
  val () = fill_bytes(name, path, m, 0)
  val @(name_frozen, name_bytes) = $A.freeze<byte>(name)
  val opened = $F.file_open(name_bytes, m, $F.ReadOnly(), $F.OpenExisting(), 0)
  val () = $A.drop<byte>(name_frozen, name_bytes)
  val () = $A.free<byte>($A.thaw<byte>(name_frozen))
in
  case+ opened of
  | ~$R.err(_) => 0
  | ~$R.ok(file) => let
      val read = $F.file_read(file, doc, 32768)
      val count = (case+ read of
        | ~$R.ok(k) => k
        | ~$R.err(_) => 0): Nat
      val () = close_result($F.file_close(file))
    in count end
end

(* epub.js's test/epubcfi.js asserts these CFIs for its chapter1.xhtml (the
   fixture is copied as tests/cfi/fixtures/epubjs-chapter1.xhtml): the
   span c001p0004 and the span c001p0007 *)
fn check_epubjs (): void = let
  val doc = $A.alloc<byte>(32768)
  val count = load_file(doc, "fixtures/epubjs-chapter1.xhtml", 30)
  val () = expect(count > 13000, "epub.js: the fixture was read")
  val @(doc_frozen, data) = $A.freeze<byte>(doc)
  val nodes = xhtml_parse(data, 32768)
  val first = find_text(data, 32768, "id=\"c001p0004\">", 15, 0)
  val second = find_text(data, 32768, "id=\"c001p0007\">", 15, 0)
  val first_span = find_text(data, 32768, "<span class=\"audio\" id=\"c001p0004\"", 34, 0)
  val first_text = first + 15
  val second_text = second + 15
  (* "epubcfi(/6/4[chap01ref]!/4/2/10/2[c001p0004]/1:6)": "But lo|ok! here" *)
  val () = check_resolve(data, nodes, "/4/2/10/2[c001p0004]/1:6", 24, TextKind(), first_text + 6, "epub.js: a collapsed range")
  val () = expect(bytes_are(data, 32768, first_text + 6, "ok! here", 8, 0), "epub.js: the text there is ok! here")
  val () = check_of(data, nodes, first_text + 6, "/4/2/10/2[c001p0004]/1:6", 24, "epub.js: the steps of a position in the span")
  (* fromNode: the element, and its text node (no offset) *)
  val () = check_resolve(data, nodes, "/4/2/10/2[c001p0004]", 20, ElementKind(), first_span + 1, "epub.js: the element")
  val () = check_of(data, nodes, first_span + 1, "/4/2/10/2[c001p0004]", 20, "epub.js: the steps of the element")
  val () = check_resolve(data, nodes, "/4/2/10/2[c001p0004]/1", 22, TextKind(), first_text, "epub.js: the text node without an offset")
  (* the range of #fromRange(): epubcfi(/6/4[chap01ref]!/4/2,/10/2[c001p0004]/1:6,/16/2[c001p0007]/1:27) *)
  val () = check_range(data, nodes, "epubcfi(/6/4[chap01ref]!/4/2,/10/2[c001p0004]/1:6,/16/2[c001p0007]/1:27)", 72, TextKind(), first_text + 6, TextKind(), second_text + 27, "epub.js: a range across two paragraphs")
  val idref = $A.alloc<byte>(16)
  val () = fill_bytes(idref, "chap01ref", 9, 0)
  val @(idref_frozen, idref_bytes) = $A.freeze<byte>(idref)
  val made = $A.alloc<byte>(256)
  val start_position = (if first >= 0 then first + 15 + 6 else 0): Nat
  val end_position = (if second >= 0 then second + 15 + 27 else 0): Nat
  val @(made_kind, length) = written_parts(cfi_make_range(data, nodes, start_position, end_position, 1, idref_bytes, 0, 9, made, 256))
  val same = same_bytes(made, "epubcfi(/6/4[chap01ref]!/4/2,/10/2[c001p0004]/1:6,/16/2[c001p0007]/1:27)", 72, 0)
  val () = expect(is_written(made_kind) && length = 72, "epub.js: the range made is the one epub.js makes (length)")
  val () = expect(same, "epub.js: the range made is the one epub.js makes")
  val () = $A.free<byte>(made)
  val () = $A.drop<byte>(idref_frozen, idref_bytes)
  val () = $A.free<byte>($A.thaw<byte>(idref_frozen))
  (* a range inside one paragraph, as epub.js writes it with offset 0: epubcfi(...10/2[c001p0004],/1:0,/1:1) *)
  val () = check_range(data, nodes, "epubcfi(/6/4[chap01ref]!/4/2/10/2[c001p0004],/1:0,/1:1)", 55, TextKind(), first_text, TextKind(), first_text + 1, "epub.js: a range with offset 0")
  val fixture_positions = round_trip_all(data, nodes, 32768, 0, 0)
  val () = expect(fixture_positions > 10000, "epub.js: more than ten thousand positions of the chapter have steps")
  val () = println! ("epub.js's chapter: ", fixture_positions, " positions round trip")
  val () = $X.free_nodes(nodes)
  val () = $A.drop<byte>(doc_frozen, data)
  val () = $A.free<byte>($A.thaw<byte>(doc_frozen))
in end

(* ---------------- generated chapters ---------------- *)

val _doc_len = ref<Nat>(0)
val _log_len = ref<Nat>(0)
val _path_len = ref<Nat>(0)
val _ids = ref<Nat>(0)
val _random = ref<[r:nat | r < 65536] int r>(1)

(* the counts of what the log held, for the summary *)
val _elements_checked = ref<Nat>(0)
val _text_checked = ref<Nat>(0)
val _after_comment_checked = ref<Nat>(0)
val _outside_checked = ref<Nat>(0)

(* a sixteen bit generator that visits every number (as the codec test's) *)
fn next_random (): [value:nat | value < 65536] int value = let
  val state = !_random
  val product = $AR.mul_g1(state, 25173)
  val next = $AR.band_g1($AR.add_g1(product, 13849), 65535)
  val () = !_random := next
in next end

fn choose {bound:pos} (bound: int bound): [chosen:nat | chosen < bound] int chosen = nmod(next_random(), bound)

fn emit {l:agz} (doc: !$A.arr(byte, l, 4096), value: Nat): void = let
  val at = !_doc_len
in
  if at < 4096 then let
    val () = $A.write_byte(doc, at, $AR.low_byte(value))
  in !_doc_len := at + 1 end
  else ()
end

fun emit_text {l:agz}{m:nat}{i:nat | i <= m} .<m - i>.
  (doc: !$A.arr(byte, l, 4096), text: string m, m: int m, i: int i): void =
  if i >= m then ()
  else let
    val () = emit(doc, $AR.byte_of_char(string_get_at(text, i)))
  in emit_text(doc, text, m, i + 1) end

fn log_byte {l:agz} (log: !$A.arr(byte, l, 32768), value: Nat): void = let
  val at = !_log_len
in
  if at < 32768 then let
    val () = $A.write_byte(log, at, $AR.low_byte(value))
  in !_log_len := at + 1 end
  else ()
end

(* value in decimal; value under 10^6 *)
fun log_digits {l:agz}{value:nat}{fuel:nat} .<fuel>.
  (log: !$A.arr(byte, l, 32768), value: int value, fuel: int fuel): void =
  if fuel <= 0 then ()
  else if value < 10 then log_byte(log, 48 + value)
  else let
    val () = log_digits(log, ndiv(value, 10), fuel - 1)
  in log_byte(log, 48 + nmod(value, 10)) end

fn path_byte {l:agz} (path: !$A.arr(byte, l, 512), value: Nat): void = let
  val at = !_path_len
in
  if at < 512 then let
    val () = $A.write_byte(path, at, $AR.low_byte(value))
  in !_path_len := at + 1 end
  else ()
end

fun path_digits {l:agz}{value:nat}{fuel:nat} .<fuel>.
  (path: !$A.arr(byte, l, 512), value: int value, fuel: int fuel): void =
  if fuel <= 0 then ()
  else if value < 10 then path_byte(path, 48 + value)
  else let
    val () = path_digits(path, ndiv(value, 10), fuel - 1)
  in path_byte(path, 48 + nmod(value, 10)) end

(* The path so far into the log *)
fun log_path {ll:agz}{lp:agz}{i:nat | i <= 512} .<512 - i>.
  (log: !$A.arr(byte, ll, 32768), path: !$A.arr(byte, lp, 512), i: int i): void =
  if i >= 512 then ()
  else if i >= !_path_len then ()
  else let
    val () = log_byte(log, $AR.low_byte(byte2int0($A.get<byte>(path, i))))
  in log_path(log, path, i + 1) end

(* An entry of the log: its kind, the position (two bytes), a byte for the
   length of the steps that follow, patched by log_end; where it starts *)
fn log_begin {ll:agz} (log: !$A.arr(byte, ll, 32768), kind: Nat, position: Nat): Nat = let
  val start = !_log_len
  val () = log_byte(log, kind)
  val () = log_byte(log, ndiv(position, 256))
  val () = log_byte(log, nmod(position, 256))
  val () = log_byte(log, 0)
in start end

fn log_end {ll:agz} (log: !$A.arr(byte, ll, 32768), start: Nat): void =
  if start + 3 < 32768 then
    (if !_log_len >= start + 4 then $A.write_byte(log, start + 3, $AR.low_byte(!_log_len - start - 4)) else ())
  else ()

(* the steps of the element at position: the path, which holds its own step *)
fn log_element {ll,lp:agz} (log: !$A.arr(byte, ll, 32768), path: !$A.arr(byte, lp, 512), position: Nat): void = let
  val start = log_begin(log, 1, position)
  val () = log_path(log, path, 0)
in log_end(log, start) end

(* a position in text: the path, the chunk (2 * elements + 1) and the units *)
fn log_text {ll,lp:agz} (log: !$A.arr(byte, ll, 32768), path: !$A.arr(byte, lp, 512), position: Nat, elements: Nat, units: Nat, after_comment: bool): void = let
  val start = log_begin(log, (if after_comment then 3 else 2), position)
  val () = log_path(log, path, 0)
  val () = log_byte(log, 47)
  val () = log_digits(log, 2 * elements + 1, 6)
  val () = log_byte(log, 58)
  val () = log_digits(log, units, 6)
in log_end(log, start) end

fn log_outside {ll:agz} (log: !$A.arr(byte, ll, 32768), position: Nat): void = let
  val start = log_begin(log, 9, position)
in log_end(log, start) end

(* step n of an element on the path, with its id when it has one *)
fn push_step {lp:agz} (path: !$A.arr(byte, lp, 512), step: Nat, id: Nat): void = let
  val () = path_byte(path, 47)
  val () = path_digits(path, step, 6)
in
  if id > 0 then let
    val () = path_byte(path, 91)
    val () = path_byte(path, 105)
    val () = path_digits(path, id, 6)
  in path_byte(path, 93) end
  else ()
end

(* the characters of a text, each a token: its bytes and its UTF-16 units *)
fn emit_token {l:agz} (doc: !$A.arr(byte, l, 4096), token: Nat): Nat =
  if token = 0 then let val () = emit(doc, 97) in 1 end
  else if token = 1 then let val () = emit(doc, 98) in 1 end
  else if token = 2 then let val () = emit(doc, 32) in 1 end
  else if token = 3 then let (* e acute, two bytes *)
    val () = emit(doc, 195)
    val () = emit(doc, 169)
  in 1 end
  else if token = 4 then let (* a character outside the BMP, four bytes and two units *)
    val () = emit(doc, 240)
    val () = emit(doc, 159)
    val () = emit(doc, 152)
    val () = emit(doc, 128)
  in 2 end
  else if token = 5 then let val () = emit_text(doc, "&amp;", 5, 0) in 1 end
  else if token = 6 then let val () = emit_text(doc, "&#x1F600;", 9, 0) in 2 end
  else if token = 7 then let val () = emit_text(doc, "&#233;", 6, 0) in 1 end
  else let val () = emit_text(doc, "&nosuch;", 8, 0) in 8 end

(* count tokens of text in the chunk of elements, after units: each place
   between two tokens is a position; the units after *)
fun gen_text {ld,ll,lp:agz}{count:nat} .<count>.
  (doc: !$A.arr(byte, ld, 4096), log: !$A.arr(byte, ll, 32768), path: !$A.arr(byte, lp, 512), count: int count, elements: Nat, units: Nat): Nat =
  if count <= 0 then units
  else let
    val units_after = units + emit_token(doc, choose(9))
    val () = log_text(log, path, !_doc_len, elements, units_after, false)
  in gen_text(doc, log, path, count - 1, elements, units_after) end

fn emit_name {l:agz} (doc: !$A.arr(byte, l, 4096), name: Nat): void =
  if name = 0 then emit(doc, 112)
  else if name = 1 then let val () = emit(doc, 101) in emit(doc, 109) end
  else if name = 2 then emit(doc, 98)
  else let
    val () = emit(doc, 115)
    val () = emit(doc, 112)
    val () = emit(doc, 97)
  in emit(doc, 110) end

(* count more things in an element at depth: text, elements, comments *)
fun gen_children {ld,ll,lp:agz}{depth,count:nat} .<depth, count>.
  (doc: !$A.arr(byte, ld, 4096), log: !$A.arr(byte, ll, 32768), path: !$A.arr(byte, lp, 512),
   depth: int depth, count: int count, elements: Nat, units: Nat, after_comment: bool): void =
  if count <= 0 then ()
  else if !_doc_len > 3000 then ()
  else let
    val which = choose(9)
  in
    if which <= 2 then let
      (* the first position of a text that follows a comment in a chunk that has text is kind 3 *)
      val () = log_text(log, path, !_doc_len, elements, units, (if units > 0 then after_comment else false))
      val units_after = gen_text(doc, log, path, 1 + choose(5), elements, units)
    in gen_children(doc, log, path, depth, count - 1, elements, units_after, false) end
    else if which <= 4 then
      (if depth >= 1 then let
        val () = gen_element(doc, log, path, depth - 1, elements)
       in gen_children(doc, log, path, depth, count - 1, elements + 1, 0, false) end
       else gen_children(doc, log, path, depth, count - 1, elements, units, after_comment))
    else if which = 5 then let
      val () = emit_text(doc, "<!--", 4, 0)
      val () = log_outside(log, !_doc_len)
      val () = emit_text(doc, "c-->", 4, 0)
    in gen_children(doc, log, path, depth, count - 1, elements, units, true) end
    else if which = 6 then let
      (* white space between elements is a chunk of its own *)
      val () = log_text(log, path, !_doc_len, elements, units, (if units > 0 then after_comment else false))
      val () = emit(doc, 10)
      val () = log_text(log, path, !_doc_len, elements, units + 1, false)
    in gen_children(doc, log, path, depth, count - 1, elements, units + 1, false) end
    else if which = 7 then let
      (* an element with no content *)
      val () = emit(doc, 60)
      val at = !_doc_len
      val () = emit_text(doc, "br/>", 4, 0)
      val saved = !_path_len
      val () = push_step(path, 2 * (elements + 1), 0)
      val () = log_element(log, path, at)
      val () = !_path_len := saved
    in gen_children(doc, log, path, depth, count - 1, elements + 1, 0, false) end
    else gen_children(doc, log, path, depth, count - 1, elements, units, after_comment)
  end

and gen_element {ld,ll,lp:agz}{depth:nat} .<depth, 10000>.
  (doc: !$A.arr(byte, ld, 4096), log: !$A.arr(byte, ll, 32768), path: !$A.arr(byte, lp, 512), depth: int depth, elements: Nat): void = let
  val name = choose(4)
  val id = (if choose(3) = 0 then 1 + choose(9) else 0): Nat
  val () = emit(doc, 60)
  val at = !_doc_len
  val () = emit_name(doc, name)
  val () = (if id > 0 then let
      val () = emit_text(doc, " id=\"i", 6, 0)
      val () = emit(doc, 48 + id)
    in emit(doc, 34) end else ())
  val () = log_outside(log, !_doc_len)
  val () = emit(doc, 62)
  val saved = !_path_len
  val () = push_step(path, 2 * (elements + 1), id)
  val () = log_element(log, path, at)
  val () = gen_children(doc, log, path, depth, 1 + choose(6), 0, 0, false)
  val () = emit(doc, 60)
  val () = log_outside(log, !_doc_len)
  val () = emit(doc, 47)
  val () = emit_name(doc, name)
  val () = emit(doc, 62)
  val () = !_path_len := saved
in end

(* ---------------- chapters built to a shape ---------------- *)

val _first_a = ref<Nat>(0)
val _first_b = ref<Nat>(0)
val _first_c = ref<Nat>(0)
val _first_d = ref<Nat>(0)
val _first_e = ref<Nat>(0)
val _first_f = ref<Nat>(0)

(* thirty-one characters, so that a place in them is told by its offset *)
fn emit_letters {l:agz} (doc: !$A.arr(byte, l, 4096)): void =
  emit_text(doc, "0123456789012345678901234567890", 31, 0)

(* item k (1 to 41) of the division of a chapter shaped as the one KOReader's
   highlight tests are made in (spec/unit/readerhighlight_spec.lua): the 37th
   holds, in a paragraph, text, <b>, text, <i>, text, each of 31 characters;
   the 38th, the 40th and the 41st hold one text of 31 characters in theirs; the
   others are small. The odd ones are a blockquote's paragraph and the even ones a
   paragraph's <strong>, so that the xpointers of those tests name them too *)
fun emit_items {l:agz}{k:nat | k <= 42} .<42 - k>. (doc: !$A.arr(byte, l, 4096), k: int k): void =
  if k > 41 then ()
  else let
    val quoted = nmod(k, 2) = 1
    val () = (if quoted then emit_text(doc, "<blockquote><p>", 15, 0) else emit_text(doc, "<p><strong>", 11, 0))
    val () = (if k = 37 then let
        val () = !_first_a := !_doc_len
        val () = emit_letters(doc)
        val () = emit_text(doc, "<b>b</b>", 8, 0)
        val () = !_first_b := !_doc_len
        val () = emit_letters(doc)
        val () = emit_text(doc, "<i>i</i>", 8, 0)
        val () = !_first_c := !_doc_len
      in emit_letters(doc) end
      else if k = 38 then let val () = !_first_d := !_doc_len in emit_letters(doc) end
      else if k = 40 then let val () = !_first_e := !_doc_len in emit_letters(doc) end
      else if k = 41 then let val () = !_first_f := !_doc_len in emit_letters(doc) end
      else emit(doc, 120))
    val () = (if quoted then emit_text(doc, "</p></blockquote>", 17, 0) else emit_text(doc, "</strong></p>", 13, 0))
  in emit_items(doc, k + 1) end

fn check_made {l:agz}{n:pos}{size:nat}{m:pos | m <= 255}
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), start: Nat, finish: Nat, text: string m, m: int m, what: string): void = let
  val idref = $A.alloc<byte>(16)
  val @(idref_frozen, idref_bytes) = $A.freeze<byte>(idref)
  val made = $A.alloc<byte>(256)
  val @(made_kind, length) = written_parts(cfi_make_range(data, nodes, start, finish, 4, idref_bytes, 0, 0, made, 256))
  val same = same_bytes(made, text, m, 0)
  val () = expect(is_written(made_kind) && length = m, what)
  val () = (if length = m then expect(same, what) else ())
  val () = $A.free<byte>(made)
  val () = $A.drop<byte>(idref_frozen, idref_bytes)
  val () = $A.free<byte>($A.thaw<byte>(idref_frozen))
in end

(* The xpointer text leads to kind and position, in the spine item its DocFragment names (the fifth) *)
fn check_pointer_of {l:agz}{n:pos}{size:nat}{m:pos | m <= 255}
  (data: !$A.borrow(byte, l, n), data_len: int n, nodes: !$X.xml_node_list(n, size), text: string m, m: int m, kind: place_kind, position: Int, what: string): void = let
  val pointer = $A.alloc<byte>(256)
  val () = fill_bytes(pointer, text, m, 0)
  val @(pointer_frozen, pointer_bytes) = $A.freeze<byte>(pointer)
  val @(found_kind, found_position) = place_parts(xpointer_resolve(data, data_len, nodes, pointer_bytes, m, 0))
  val () = expect(same_kind(found_kind, kind), what)
  val () = (if is_no_place(kind) then () else expect(found_position = position, what))
  val @(spine, _) = xpointer_spine(pointer_bytes, 0, m)
  val step = (case+ spine of ~CfiSpineItem(item_step) => item_step | ~CfiNotSpine() => 0): Int
  val () = (if is_no_place(kind) then () else expect(step = 10, what))
  val () = $A.drop<byte>(pointer_frozen, pointer_bytes)
  val () = $A.free<byte>($A.thaw<byte>(pointer_frozen))
in end

(* The same in a chapter of 4096 bytes, as most here are *)
fn check_pointer {l:agz}{size:nat}{m:pos | m <= 255}
  (data: !$A.borrow(byte, l, 4096), nodes: !$X.xml_node_list(4096, size), text: string m, m: int m, kind: place_kind, position: Int, what: string): void =
  check_pointer_of(data, 4096, nodes, text, m, kind, position, what)

(* The quote text, which begins at from, ends at kind and position *)
fn check_quote {l:agz}{n:pos}{size:nat}{m:pos | m <= 255}
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), from: Int, text: string m, m: int m, kind: place_kind, position: Int, what: string): void = let
  val quote = $A.alloc<byte>(256)
  val () = fill_bytes(quote, text, m, 0)
  val @(quote_frozen, quote_bytes) = $A.freeze<byte>(quote)
  val clamped = (if from >= 0 then from else 0): Nat
  val @(found_kind, found_position) = place_parts(quote_end_from(data, nodes, clamped, quote_bytes, m, 0))
  val () = expect(same_kind(found_kind, kind), what)
  val () = (if is_no_place(kind) then () else expect(found_position = position, what))
  val () = $A.drop<byte>(quote_frozen, quote_bytes)
  val () = $A.free<byte>($A.thaw<byte>(quote_frozen))
in end

(* The quote text, whose highlight's ends its file gives as from and finish, ends at kind and position *)
fn check_quote_range {l:agz}{n:pos}{size:nat}{m:pos | m <= 255}
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), from: Int, finish: Int, text: string m, m: int m, kind: place_kind, position: Int, what: string): void = let
  val quote = $A.alloc<byte>(256)
  val () = fill_bytes(quote, text, m, 0)
  val @(quote_frozen, quote_bytes) = $A.freeze<byte>(quote)
  val start_at = (if from >= 0 then from else 0): Nat
  val finish_at = (if finish >= 0 then finish else 0): Nat
  val @(found_kind, found_position) = place_parts(quote_range_end(data, nodes, start_at, finish_at, quote_bytes, m, 0))
  val () = expect(same_kind(found_kind, kind), what)
  val () = (if is_no_place(kind) then () else expect(found_position = position, what))
  val () = $A.drop<byte>(quote_frozen, quote_bytes)
  val () = $A.free<byte>($A.thaw<byte>(quote_frozen))
in end

(* The CFIs KOReader's tests assert for its highlights (koreader/koreader
   spec/unit/readerhighlight_spec.lua at c07752e8c8575ff83888347b96b74586337bc093,
   whose epub is not copied): the steps they name are read in a chapter shaped
   to have them, and the ranges made from the places found are theirs. The
   xpointers those highlights were made from (pos0, pos1) lead to the same places *)
fn check_koreader (): void = let
  val doc = $A.alloc<byte>(4096)
  val () = !_doc_len := 0
  val () = emit_text(doc, "<html><head><title>t</title></head><body><div><div id=\"section_77306\"><h1>a</h1><div>", 85, 0)
  val () = emit_items(doc, 1)
  val () = emit_text(doc, "</div></div></div></body></html>", 32, 0)
  val first_a = !_first_a
  val first_b = !_first_b
  val first_c = !_first_c
  val first_d = !_first_d
  val first_e = !_first_e
  val first_f = !_first_f
  val @(doc_frozen, data) = $A.freeze<byte>(doc)
  val nodes = xhtml_parse(data, 4096)
  val () = expect(first_f > 0, "KOReader: the chapter was built")
  (* a word: "thy" in a paragraph: P,S,E with S and E in the same text *)
  val () = check_range(data, nodes, "epubcfi(/6/10!/4/2/2[section_77306]/4/74/2,/3:28,/3:31)", 55, TextKind(), first_b + 28, TextKind(), first_b + 31, "KOReader: a word")
  val () = check_made(data, nodes, first_b + 28, first_b + 31, "epubcfi(/6/10!/4/2/2[section_77306]/4/74/2,/3:28,/3:31)", 55, "KOReader: a word, made")
  val () = check_range(data, nodes, "epubcfi(/6/10!/4/2/2[section_77306]/4,/74/2/5:25,/76/2/1:7)", 59, TextKind(), first_c + 25, TextKind(), first_d + 7, "KOReader: a text across two blockquotes")
  val () = check_made(data, nodes, first_c + 25, first_d + 7, "epubcfi(/6/10!/4/2/2[section_77306]/4,/74/2/5:25,/76/2/1:7)", 59, "KOReader: a text across two blockquotes, made")
  val () = check_range(data, nodes, "epubcfi(/6/10!/4/2/2[section_77306]/4,/80/2/1:0,/82/2/1:27)", 59, TextKind(), first_e, TextKind(), first_f + 27, "KOReader: a tap")
  val () = check_made(data, nodes, first_e, first_f + 27, "epubcfi(/6/10!/4/2/2[section_77306]/4,/80/2/1:0,/82/2/1:27)", 59, "KOReader: a tap, made")
  val () = check_parts("epubcfi(/6/10!/4/2/2[section_77306]/4,/80/2/1:0,/82/2/1:27)", 59, 8, 58, true, 10, CfiSideNone(), "KOReader: the spine step")
  (* the pos0 and pos1 the same tests assert beside each of those CFIs *)
  val () = check_pointer(data, nodes, "/body[1]/DocFragment[5]/body[1]/div[1]/div[1]/div[1]/blockquote[19]/p[1]/text()[2].28", 85, TextKind(), first_b + 28, "KOReader: the xpointer of the start of a word is its CFI's place")
  val () = check_pointer(data, nodes, "/body[1]/DocFragment[5]/body[1]/div[1]/div[1]/div[1]/blockquote[19]/p[1]/text()[2].31", 85, TextKind(), first_b + 31, "KOReader: the xpointer of the end of a word is its CFI's place")
  val () = check_pointer(data, nodes, "/body[1]/DocFragment[5]/body[1]/div[1]/div[1]/div[1]/blockquote[19]/p[1]/text()[3].25", 85, TextKind(), first_c + 25, "KOReader: the xpointer of the start of a text across two blocks is its CFI's place")
  val () = check_pointer(data, nodes, "/body[1]/DocFragment[5]/body[1]/div[1]/div[1]/div[1]/p[19]/strong[1]/text()[1].7", 80, TextKind(), first_d + 7, "KOReader: the xpointer of the end of a text across two blocks is its CFI's place")
  val () = check_pointer(data, nodes, "/body[1]/DocFragment[5]/body[1]/div[1]/div[1]/div[1]/p[20]/strong[1]/text()[1].0", 80, TextKind(), first_e, "KOReader: the xpointer of the start of a tap is its CFI's place")
  val () = check_pointer(data, nodes, "/body[1]/DocFragment[5]/body[1]/div[1]/div[1]/div[1]/blockquote[21]/p[1]/text()[1].27", 85, TextKind(), first_f + 27, "KOReader: the xpointer of the end of a tap is its CFI's place")
  val () = $X.free_nodes(nodes)
  val () = $A.drop<byte>(doc_frozen, data)
  val () = $A.free<byte>($A.thaw<byte>(doc_frozen))
in end

(* An id with the characters that are escaped: <p id="a,b[c]^d"> *)
fn check_escapes (): void = let
  val doc = $A.alloc<byte>(4096)
  val () = !_doc_len := 0
  val () = emit_text(doc, "<html><body><p id=\"a,b[c]^d=e;f(g)\">x</p><p id=\"b\">y</p></body></html>", 70, 0)
  val @(doc_frozen, data) = $A.freeze<byte>(doc)
  val nodes = xhtml_parse(data, 4096)
  val first = find_text(data, 4096, "p id=\"a,b", 9, 0)
  val () = check_of(data, nodes, first, "/2/2[a^,b^[c^]^^d^=e^;f^(g^)]", 29, "escapes: an id is written with ^ before each special character")
  val () = check_resolve(data, nodes, "/2/2[a^,b^[c^]^^d^=e^;f^(g^)]", 29, ElementKind(), first, "escapes: and read back")
  val x_at = find_text(data, 4096, "x</p>", 5, 0)
  val y_at = find_text(data, 4096, "y</p>", 5, 0)
  val () = check_resolve(data, nodes, "/2/4[a^,b^[c^]^^d^=e^;f^(g^)]/1:1", 33, TextKind(), x_at + 1, "escapes: the id of the first paragraph on the second step is looked for")
  val () = check_resolve(data, nodes, "/2/4[b]/1:0", 11, TextKind(), y_at, "escapes: a plain id")
  val () = check_resolve(data, nodes, "/2/2[b]/1:0", 11, TextKind(), y_at, "escapes: an id that is another element's is looked for")
  val () = $X.free_nodes(nodes)
  val () = $A.drop<byte>(doc_frozen, data)
  val () = $A.free<byte>($A.thaw<byte>(doc_frozen))
in end

(* A text of a character outside the BMP and a reference: <p>x[4 bytes]y&amp;z</p> *)
fn check_astral (): void = let
  val doc = $A.alloc<byte>(4096)
  val () = !_doc_len := 0
  val () = emit_text(doc, "<html><body><p>x", 16, 0)
  val emoji = !_doc_len
  val _ = emit_token(doc, 4)
  val after_emoji = !_doc_len
  val () = emit_text(doc, "y&amp;z</p></body></html>", 25, 0)
  val @(doc_frozen, data) = $A.freeze<byte>(doc)
  val nodes = xhtml_parse(data, 4096)
  val () = check_of(data, nodes, emoji, "/2/2/1:1", 8, "astral: before the character")
  val () = check_of(data, nodes, after_emoji, "/2/2/1:3", 8, "astral: after the character, which is two units")
  val () = check_of(data, nodes, after_emoji + 1, "/2/2/1:4", 8, "astral: after y")
  val () = check_of(data, nodes, after_emoji + 6, "/2/2/1:5", 8, "astral: after the reference, which is one unit")
  val () = check_resolve(data, nodes, "/2/2/1:3", 8, TextKind(), after_emoji, "astral: resolve after the character")
  val () = check_resolve(data, nodes, "/2/2/1:2", 8, TextKind(), emoji, "astral: an offset between the two units is the character's start")
  val () = check_resolve(data, nodes, "/2/2/1:6", 8, TextKind(), after_emoji + 7, "astral: the end of the text")
  val () = check_resolve(data, nodes, "/2/2/1:7", 8, NoPlaceKind(), 0, "astral: past the end of the text")
  val () = $X.free_nodes(nodes)
  val () = $A.drop<byte>(doc_frozen, data)
  val () = $A.free<byte>($A.thaw<byte>(doc_frozen))
in end

(* The xpointers of a chapter written with white space between its elements, and where quotes end in it (keyword cfi-import, #1487):
   crengine keeps white space as one character, and none of it between blocks *)
fn check_pointers (): void = let
  val doc = $A.alloc<byte>(4096)
  val () = !_doc_len := 0
  val () = emit_text(doc, "<html>\n<head><title>t</title></head>\n<body>\n  <h1>One</h1>\n  <p>\n   A  b <i>c</i> <b>d</b></p>\n<pre> a  b</pre><p>x", 115, 0)
  val emoji = !_doc_len
  val _ = emit_token(doc, 4)
  val after_emoji = !_doc_len
  val () = emit_text(doc, "y&amp;z</p></body></html>", 25, 0)
  val @(doc_frozen, data) = $A.freeze<byte>(doc)
  val nodes = xhtml_parse(data, 4096)
  val chapter_body = find_text(data, 4096, "body>", 5, 0)
  val heading = find_text(data, 4096, "h1>One", 6, 0)
  val first_p = find_text(data, 4096, "p>\n   A", 7, 0)
  val letter_a = find_text(data, 4096, "A  b", 4, 0)
  val space_at = find_text(data, 4096, "</i> <b>", 8, 0) + 4
  val pre_at = find_text(data, 4096, "pre> a", 6, 0) + 4
  val last_p = find_text(data, 4096, "p>x", 3, 0)
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p/text().1", 36, TextKind(), letter_a, "xpointers: a run of white space is one character, and no index is the first")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p/text().2", 36, TextKind(), letter_a + 1, "xpointers: after a character")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p/text().3", 36, TextKind(), letter_a + 3, "xpointers: a run of white space inside a text is one")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p/text()[2].0", 39, TextKind(), space_at, "xpointers: white space between two inline elements is a text")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/pre/text().3", 38, TextKind(), pre_at + 3, "xpointers: in a pre each white space counts")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[2]/text().1", 39, TextKind(), emoji, "xpointers: before a character outside the BMP")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[2]/text().2", 39, TextKind(), after_emoji, "xpointers: after it, one character and not two units")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[2]/text().4", 39, TextKind(), after_emoji + 6, "xpointers: after a reference, which is one character")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[2]/text().5", 39, TextKind(), after_emoji + 7, "xpointers: the end of a text")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[2]", 30, ElementKind(), last_p, "xpointers: an element")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body.0", 27, ElementKind(), heading, "xpointers: the first child: white space where a block starts is none")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body.1", 27, ElementKind(), first_p, "xpointers: the second child: white space between two blocks is none")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body.4", 27, ElementKind(), chapter_body, "xpointers: the count of children is the element itself, past its last child")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body.5", 27, NoPlaceKind(), 0, "xpointers: a child past the count of children")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]", 20, ElementKind(), heading, "xpointers: a whole spine item is its first block")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[2]/text().6", 39, NoPlaceKind(), 0, "xpointers: past the end of a text")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[3]/text().0", 39, NoPlaceKind(), 0, "xpointers: an element the chapter has not")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[0]/text().0", 39, NoPlaceKind(), 0, "xpointers: no element is number 0")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p/text()[3].0", 39, NoPlaceKind(), 0, "xpointers: a text the element has not")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/autoBoxing[1]/p/text().0", 50, NoPlaceKind(), 0, "xpointers: a box of an older KOReader is no element")
  val () = check_pointer(data, nodes, "/html/body/p/text().0", 21, NoPlaceKind(), 0, "xpointers: a path in no spine item")
  val () = check_quote(data, nodes, letter_a, "A b c d\na b x", 13, TextKind(), emoji, "quotes: across elements and blocks, white space aside")
  val () = check_quote(data, nodes, after_emoji, "y&z", 3, TextKind(), after_emoji + 7, "quotes: over a reference")
  val () = check_quote(data, nodes, after_emoji, "y&x", 3, NoPlaceKind(), 0, "quotes: another text")
  val () = check_quote(data, nodes, after_emoji, "y&z and more", 12, NoPlaceKind(), 0, "quotes: a text longer than the chapter")
  val () = check_quote(data, nodes, after_emoji, "  ", 2, NoPlaceKind(), 0, "quotes: no text")
  val () = check_quote_range(data, nodes, letter_a, emoji, "A b c d\na b x", 13, TextKind(), emoji, "quotes: the text between two ends")
  val () = check_quote_range(data, nodes, letter_a, letter_a + 5, "A b", 3, TextKind(), letter_a + 4, "quotes: white space before the second end is no other text")
  val () = check_quote_range(data, nodes, letter_a, after_emoji, "A b c d\na b x", 13, NoPlaceKind(), 0, "quotes: ends further apart than the text")
  val () = check_quote_range(data, nodes, letter_a, space_at, "A b c d\na b x", 13, NoPlaceKind(), 0, "quotes: ends nearer than the text")
  val () = check_quote_range(data, nodes, letter_a + 1, emoji, "A b c d\na b x", 13, NoPlaceKind(), 0, "quotes: a start past the text's")
  val () = $X.free_nodes(nodes)
  val () = $A.drop<byte>(doc_frozen, data)
  val () = $A.free<byte>($A.thaw<byte>(doc_frozen))
in end

(* Every name crengine makes a block, and every one it makes an inline block (keyword cfi-import, #1487), as its tables have them at
   koreader/crengine 1243d3359bcacb99f8ed1d57e86b67a1d3ff98c3: written here again, so that a name lost from src/cfi.bats fails *)
#define CRENGINE_FLOW "html body hr form pre blockquote div h1 h2 h3 h4 h5 h6 p output section ol ul li dl dt dd"
#define CRENGINE_TABLE "table caption colgroup col thead tbody tfoot tr th td"
#define CRENGINE_PAGE "address article aside canvas fieldset figcaption figure footer header hgroup legend main nav noscript video center dir menu multicol noframes search listing textarea plaintext xmp"
#define CRENGINE_WIDGET "details dialog summary frame frameset iframe select applet optgroup map track keygen audio source"
#define CRENGINE_FB2 "FictionBook annotation author coverpage epigraph part poem stanza city date email history id isbn keywords lang nickname publisher sequence subtitle v version year"
#define CRENGINE_FB2_DASHED "document-info empty-line publish-info src-title-info title-info book-name book-title custom-info home-page program-used src-lang src-ocr src-url text-author"
#define CRENGINE_INLINE_BLOCKS "button marquee input"

fun _name_stop {m:nat}{at:nat | at <= m} .<m - at>. (names: string m, m: int m, at: int at): [stop:nat | at <= stop; stop <= m] int stop =
  if at >= m then at
  else if $AR.byte_of_char(string_get_at(names, at)) = 32 then at
  else _name_stop(names, m, at + 1)

fun _emit_name {l:agz}{m:nat}{stop:nat | stop <= m}{at:nat | at <= stop} .<stop - at>.
  (doc: !$A.arr(byte, l, 4096), names: string m, m: int m, stop: int stop, at: int at): void =
  if at >= stop then ()
  else let
    val () = emit(doc, $AR.byte_of_char(string_get_at(names, at)))
  in _emit_name(doc, names, m, stop, at + 1) end

(* The white space at before the element is the div's first text, or no text; a later text beside it is no place, since how crengine counts
   there is not shown the same for every such element *)
fn _check_beside {l:agz}{size:nat}
  (data: !$A.borrow(byte, l, 4096), nodes: !$X.xml_node_list(4096, size), inline_block: bool, before: Int): void =
  if inline_block then let
    val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div/text()", 36, TextKind(), before, "xpointers: the white space before an inline block is a text")
  in check_pointer(data, nodes, "/body/DocFragment[5]/body/div/text()[2]", 39, NoPlaceKind(), 0, "xpointers: a later text beside an inline block is no place") end
  else check_pointer(data, nodes, "/body/DocFragment[5]/body/div/text()", 36, NoPlaceKind(), 0, "xpointers: the white space beside a block is no text")

(* The white space on both sides of the element of each name of names[from, m), between two inline elements: none is a text beside a
   block, each is one beside an inline block. The names counted *)
fun check_names {m:nat}{from:nat | from <= m} .<m - from>.
  (names: string m, m: int m, from: int from, inline_block: bool, counted: Nat): Nat =
  if from >= m then counted
  else let
    val stop = _name_stop(names, m, from)
    val failures_before = !_failures
    val doc = $A.alloc<byte>(4096)
    val () = !_doc_len := 0
    val () = emit_text(doc, "<html><body><div><b>a</b>", 25, 0)
    val before = !_doc_len
    val () = emit_text(doc, "\n<", 2, 0)
    val () = _emit_name(doc, names, m, stop, from)
    val () = emit_text(doc, "></", 3, 0)
    val () = _emit_name(doc, names, m, stop, from)
    val () = emit_text(doc, ">", 1, 0)
    val () = emit_text(doc, "\n<u>b</u></div></body></html>", 29, 0)
    val @(doc_frozen, data) = $A.freeze<byte>(doc)
    val nodes = xhtml_parse(data, 4096)
    val () = _check_beside(data, nodes, inline_block, before)
    val () = $X.free_nodes(nodes)
    val () = $A.drop<byte>(doc_frozen, data)
    val () = $A.free<byte>($A.thaw<byte>(doc_frozen))
    val () = (if !_failures > failures_before then let
        val () = print! ("  the name at ", from, " of: ", names)
      in print_newline() end else ())
  in
    if stop >= m then counted + 1
    else check_names(names, m, stop + 1, inline_block, counted + 1)
  end

fn check_all_names (): void = let
  val counted_flow = check_names(CRENGINE_FLOW, 89, 0, false, 0)
  val counted_table = check_names(CRENGINE_TABLE, 53, 0, false, counted_flow)
  val counted_page = check_names(CRENGINE_PAGE, 179, 0, false, counted_table)
  val counted_widget = check_names(CRENGINE_WIDGET, 97, 0, false, counted_page)
  val counted_fb2 = check_names(CRENGINE_FB2, 163, 0, false, counted_widget)
  val counted_fb2_dashed = check_names(CRENGINE_FB2_DASHED, 156, 0, false, counted_fb2)
  val inline_blocks = check_names(CRENGINE_INLINE_BLOCKS, 20, 0, true, 0)
in println! ("crengine's names: ", counted_fb2_dashed, " blocks and ", inline_blocks, " inline blocks") end

(* Every name crengine hides (display: none), by html5.css and by its element table (keyword cfi-import, #1487), at the commit above:
   written here again, so that a name lost from src/cfi.bats fails *)
#define CRENGINE_HIDDEN "area base basefont datalist head link meta noembed param script style template title bgsound binary description genre stylesheet"

(* A line end and the empty element whose name is names[from, stop), with attributes *)
fn _emit_element {l:agz}{m:nat}{from,stop:nat | from <= stop; stop <= m}{attributes_len:nat}
  (doc: !$A.arr(byte, l, 4096), names: string m, m: int m, stop: int stop, from: int from, attributes: string attributes_len, attributes_len: int attributes_len): void = let
  val () = emit_text(doc, "\n<", 2, 0)
  val () = _emit_name(doc, names, m, stop, from)
  val () = _emit_name(doc, attributes, attributes_len, attributes_len, 0)
  val () = emit_text(doc, "></", 3, 0)
  val () = _emit_name(doc, names, m, stop, from)
in emit_text(doc, ">", 1, 0) end

(* The second div's texts: its line end before the hidden element is the first, and what comes after that element is no place *)
fn _check_beside_inline {l:agz}{size:nat}
  (data: !$A.borrow(byte, l, 4096), nodes: !$X.xml_node_list(4096, size), block: bool, line_end: Int): void = let
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div[2]/text()[2].1", 44, NoPlaceKind(), 0, "xpointers: a later text beside a hidden element is no place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div[2].3", 34, NoPlaceKind(), 0, "xpointers: nor is a later child")
in
  if block then ()
  else check_pointer(data, nodes, "/body/DocFragment[5]/body/div[2]/text().0", 41, TextKind(), line_end, "xpointers: beside a hidden element and inline children only, white space is a text")
end

(* The element name with attributes, which crengine hides, in two divs. In the first, beside a block and inline children, no text and no
   child but the first is a place. In the second, beside inline children only, only the first text is, unless the name is a block's (block) *)
fn check_hidden {m:nat}{from,stop:nat | from <= stop; stop <= m}{attributes_len:nat}
  (names: string m, m: int m, stop: int stop, from: int from, attributes: string attributes_len, attributes_len: int attributes_len, block: bool): void = let
  val failures_before = !_failures
  val doc = $A.alloc<byte>(4096)
  val () = !_doc_len := 0
  val () = emit_text(doc, "<html><body><div><p>a</p><b>x</b>", 33, 0)
  val () = _emit_element(doc, names, m, stop, from, attributes, attributes_len)
  val () = emit_text(doc, "tail <i>y</i> more</div><div><b>x</b>", 37, 0)
  val line_end = !_doc_len
  val () = _emit_element(doc, names, m, stop, from, attributes, attributes_len)
  val () = emit_text(doc, "tail <i>y</i> more</div></body></html>", 38, 0)
  val @(doc_frozen, data) = $A.freeze<byte>(doc)
  val nodes = xhtml_parse(data, 4096)
  val first_child = find_text(data, 4096, "p>a", 3, 0)
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div/text().0", 38, NoPlaceKind(), 0, "xpointers: a text beside a block and a hidden element is no place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div/text()[2].3", 41, NoPlaceKind(), 0, "xpointers: nor is a later text there")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div.2", 31, NoPlaceKind(), 0, "xpointers: nor is a child there")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div.0", 31, ElementKind(), first_child, "xpointers: the first child there is a place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div/p/text().1", 40, TextKind(), first_child + 3, "xpointers: so is a text of an element there")
  val () = _check_beside_inline(data, nodes, block, line_end)
  val () = $X.free_nodes(nodes)
  val () = $A.drop<byte>(doc_frozen, data)
  val () = $A.free<byte>($A.thaw<byte>(doc_frozen))
in
  if !_failures > failures_before then let
    val () = print! ("  the name at ", from, " of: ", names, attributes)
  in print_newline() end else ()
end

fun check_hidden_names {m:nat}{from:nat | from <= m} .<m - from>. (names: string m, m: int m, from: int from, counted: Nat): Nat =
  if from >= m then counted
  else let
    val stop = _name_stop(names, m, from)
    val () = check_hidden(names, m, stop, from, "", 0, false)
  in
    if stop >= m then counted + 1
    else check_hidden_names(names, m, stop + 1, counted + 1)
  end

(* What crengine hides by its name, then what it hides by an attribute *)
fn check_all_hidden (): void = let
  val hidden = check_hidden_names(CRENGINE_HIDDEN, 128, 0, 0)
  val () = check_hidden("b", 1, 1, 0, " hidden=\"\"", 10, false)
  val () = check_hidden("p", 1, 1, 0, " hidden=\"hidden\"", 16, true)
  val () = check_hidden("span", 4, 4, 0, " epub:type=\"pagebreak\"", 22, false)
  val () = check_hidden("span", 4, 4, 0, " type=\"pagebreak\"", 17, false)
  val () = check_hidden("input", 5, 5, 0, " id=\"x\" type=\"Hidden\"", 21, false)
in println! ("crengine's hidden names: ", hidden) end

(* White space beside an element crengine hides (keyword cfi-import, #1487). In the body, whose other children are a block and inline ones,
   crengine's first text is "tail ", and not the line end before the script. In the sections, no element is hidden; in the last div, one is,
   among blocks *)
fn check_beside_hidden (): void = let
  val doc = $A.alloc<byte>(4096)
  val () = !_doc_len := 0
  val () = emit_text(doc, "<html><body><p>a</p><b>x</b>\n<script></script>tail <i>y</i> more", 64, 0)
  val () = emit_text(doc, "<section><p>a</p><b>x</b>", 25, 0)
  val beside_span = !_doc_len
  val () = emit_text(doc, "\n<span epub:type=\"noteref\">n</span><i>y</i></section>", 53, 0)
  val () = emit_text(doc, "<section><p>a</p><b>x</b>", 25, 0)
  val beside_link = !_doc_len
  val () = emit_text(doc, "\n<a type=\"pagebreak\">n</a><i>y</i></section>", 44, 0)
  val () = emit_text(doc, "<div><p>a</p>\n<p hidden=\"\">b</p>\n<p>c</p></div></body></html>", 61, 0)
  val @(doc_frozen, data) = $A.freeze<byte>(doc)
  val nodes = xhtml_parse(data, 4096)
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/text().1", 34, NoPlaceKind(), 0, "xpointers: a text of a body with a block and a script is no place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/section/text().0", 42, TextKind(), beside_span, "xpointers: a span of another type is not hidden")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/section[2]/text().0", 45, TextKind(), beside_link, "xpointers: a page break that is no span is not hidden")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div.2", 31, NoPlaceKind(), 0, "xpointers: a child of blocks one of which is hidden is no place")
  val () = $X.free_nodes(nodes)
  val () = $A.drop<byte>(doc_frozen, data)
  val () = $A.free<byte>($A.thaw<byte>(doc_frozen))
in end

(* An element's child by its number (keyword cfi-import, #1487). In the first div, blocks beside inline children, which crengine boxes: only
   the first child is sure. In the second, inline blocks beside inline children: the first child only, and no white space where one
   starts. In the third, elements crengine keeps as a pre, whose inside is no place here *)
fn check_children (): void = let
  val doc = $A.alloc<byte>(4096)
  val () = !_doc_len := 0
  val () = emit_text(doc, "<html><body><div><b>a</b>\n<hgroup>\n<h2>One</h2>\n<p>Two</p></hgroup>\n<i>c</i></div>", 82, 0)
  val () = emit_text(doc, "<div><s>d</s>\n<button>\n<em>e</em></button>\n<input></input>\n<u>last</u></div>", 76, 0)
  val () = emit_text(doc, "<div><listing>f</listing><textarea>g</textarea><plaintext>h</plaintext><xmp>i</xmp></div></body></html>", 103, 0)
  val @(doc_frozen, data) = $A.freeze<byte>(doc)
  val nodes = xhtml_parse(data, 4096)
  val first_inline = find_text(data, 4096, "b>a", 3, 0)
  val group_title = find_text(data, 4096, "h2>One", 6, 0)
  val group_text = find_text(data, 4096, "p>Two", 5, 0)
  val in_button = find_text(data, 4096, "em>e", 4, 0)
  val pre_like = find_text(data, 4096, "xmp>i", 5, 0)
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div/hgroup.0", 38, ElementKind(), group_title, "xpointers: an hgroup's first child is its heading")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div/hgroup.1", 38, ElementKind(), group_text, "xpointers: an hgroup's second child is its paragraph")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div.0", 31, ElementKind(), first_inline, "xpointers: the first child of blocks and inline children together")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div.1", 31, NoPlaceKind(), 0, "xpointers: another child of blocks and inline children together is no place, since crengine boxes the inline ones")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div.3", 31, NoPlaceKind(), 0, "xpointers: nor is their count")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div[2].6", 34, NoPlaceKind(), 0, "xpointers: another child beside a button or an input is no place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div[2]/button.0", 41, ElementKind(), in_button, "xpointers: white space where an inline block starts is none")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div[3]/listing/text().0", 49, NoPlaceKind(), 0, "xpointers: inside a listing is no place, since crengine keeps it as a pre")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div[3]/textarea/text().0", 50, NoPlaceKind(), 0, "xpointers: inside a textarea is no place, since crengine keeps it as a pre")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div[3]/plaintext/text().0", 51, NoPlaceKind(), 0, "xpointers: inside a plaintext is no place, since crengine keeps it as a pre")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div[3]/xmp/text().0", 45, NoPlaceKind(), 0, "xpointers: inside a xmp is no place, since crengine keeps it as a pre")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div[3]/xmp", 36, ElementKind(), pre_like, "xpointers: an element kept as a pre is itself a place")
  val () = $X.free_nodes(nodes)
  val () = $A.drop<byte>(doc_frozen, data)
  val () = $A.free<byte>($A.thaw<byte>(doc_frozen))
in end

(* How many children and texts an element has by what it is and holds (keyword cfi-import, #1487): crengine keeps the white space of an
   inline element that holds blocks only, and makes it a block to its own parent; it gives a table no text, boxes the parts of a ruby, and drops the white space beside a block in a pre too *)
fn check_parents (): void = let
  val doc = $A.alloc<byte>(4096)
  val () = !_doc_len := 0
  val () = emit_text(doc, "<html><body><div><a>\n<h1>One</h1>\n<h2>Two</h2></a></div>", 56, 0)
  val () = emit_text(doc, "<div><a>\n<b>x</b> <i>y</i></a></div>", 36, 0)
  val () = emit_text(doc, "<div><span>in<h3>Three</h3>\n<i>z</i>later</span></div>", 54, 0)
  val () = emit_text(doc, "<section>first<a>\n<h4>Four</h4></a>\n<b>q</b>last</section>", 58, 0)
  val () = emit_text(doc, "<section>first<a><h5>Five</h5>and</a>", 37, 0)
  val () = emit_text(doc, "\n<b>q</b>end</section>", 22, 0)
  val () = emit_text(doc, "<table>\n<tr><td>a</td>\n<td>second</td></tr>\n<tr><td>third</td></tr></table>", 75, 0)
  val () = emit_text(doc, "<ruby>ka<rt>k</rt>ji<rt>j</rt></ruby><ruby><rb>r</rb>\n<rt>s</rt>t</ruby>", 72, 0)
  val () = emit_text(doc, "<pre>code<div>boxed</div>\n<b>y</b>more</pre>", 44, 0)
  val () = emit_text(doc, "<pre>code<b>y</b>\n<i>z</i>kept</pre></body></html>", 50, 0)
  val @(doc_frozen, data) = $A.freeze<byte>(doc)
  val nodes = xhtml_parse(data, 4096)
  val first_heading = find_text(data, 4096, "h1>One", 6, 0)
  val second_heading = find_text(data, 4096, "h2>Two", 6, 0)
  val last_inline = find_text(data, 4096, "i>y", 3, 0)
  val second_cell = find_text(data, 4096, "td>second", 9, 0)
  val second_row = find_text(data, 4096, "tr><td>third", 12, 0)
  val third_cell = find_text(data, 4096, "third", 5, 0)
  val base_text = find_text(data, 4096, "ka<", 3, 0)
  val boxed = find_text(data, 4096, "boxed", 5, 0)
  val kept_text = find_text(data, 4096, "kept", 4, 0)
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div/a.0", 33, ElementKind(), first_heading, "xpointers: the first child of an inline element that holds blocks only")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div/a.1", 33, NoPlaceKind(), 0, "xpointers: another child of an inline element that holds blocks only is no place, since crengine keeps the white space there")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div/a/h2", 34, ElementKind(), second_heading, "xpointers: an element of such an inline element is a place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div[2]/a.3", 36, ElementKind(), last_inline, "xpointers: white space where an inline element starts is a child when it holds no block")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div[3]/span/text()[2].1", 49, NoPlaceKind(), 0, "xpointers: a later text of an inline element that holds a block too is no place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div[3]/span.1", 39, NoPlaceKind(), 0, "xpointers: a child of an inline element that holds a block and text is no place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/section/text()[2].0", 45, NoPlaceKind(), 0, "xpointers: a text beside an inline element that holds blocks only is no place, since crengine makes that a block")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/section.2", 35, NoPlaceKind(), 0, "xpointers: nor is a child there")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/section[2]/text()[2].0", 48, NoPlaceKind(), 0, "xpointers: a text beside an inline element that holds a block and text is no place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/table.1", 33, ElementKind(), second_row, "xpointers: a table's second child is its second row, since crengine gives a table no text (fb2def.h)")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/table/tr.1", 36, ElementKind(), second_cell, "xpointers: white space between the cells of a row is no child")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/table/tr[2]/td/text().1", 49, TextKind(), third_cell + 1, "xpointers: a text of a table's cell is a place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/ruby.1", 32, NoPlaceKind(), 0, "xpointers: another child of a ruby is no place, since crengine boxes its parts")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/ruby/text()[2].1", 42, NoPlaceKind(), 0, "xpointers: a later text of a ruby is no place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/ruby/text().1", 39, TextKind(), base_text + 1, "xpointers: a ruby's first text is a place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/ruby[2]/text()[2].1", 45, NoPlaceKind(), 0, "xpointers: a text of a ruby with white space between its parts is no place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/pre/text()[2].1", 41, NoPlaceKind(), 0, "xpointers: a later text of a pre that holds a block is no place, since crengine drops the white space beside the block")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/pre/div/text().1", 42, TextKind(), boxed + 1, "xpointers: a text of a block in a pre is a place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/pre[2]/text()[3].1", 44, TextKind(), kept_text + 1, "xpointers: white space between the inline elements of a pre is a text")
  val () = $X.free_nodes(nodes)
  val () = $A.drop<byte>(doc_frozen, data)
  val () = $A.free<byte>($A.thaw<byte>(doc_frozen))
in end

(* The names of the elements crengine keeps plainly inline, with text (XS_TAG1I of include/fb2def.h, no display or float in html5.css and
   epub.css, keyword cfi-import, #1487), at the commit above: written here again, so that a name lost from src/cfi.bats fails *)
#define CRENGINE_PLAIN "a b big code em font i nobr s small strike strong tt u abbr acronym bdi bdo blink br cite data del dfn emphasis ins kbd label mark q samp slot spacer span sub sup time var meter progress wbr"

(* Names that are not plainly inline to crengine, or not shown to be, beside which only the first child is a place: images and foreign
   content (XS_TAG1OBJ), a ruby and its parts, what it hides by a case of its own, FB2's own names and a name it has not *)
#define CRENGINE_NOT_PLAIN "img image embed object svg math ruby rb rt rp rbc rtc picture option switch case default pagebreak custom-name button marquee input script"

(* The names of the elements crengine gives no text (allow_text false, include/fb2def.h): the white space inside is no text either *)
#define CRENGINE_TEXTLESS "table colgroup col thead tbody tfoot tr applet track input keygen audio source FictionBook annotation author coverpage epigraph part poem stanza document-info empty-line publish-info src-title-info title-info img image embed"

(* The third child of the div and its third text, at second and at tail, are places when plain, and none is otherwise *)
fn _check_later {l:agz}{size:nat}
  (data: !$A.borrow(byte, l, 4096), nodes: !$X.xml_node_list(4096, size), plain: bool, second: Int, tail: Int): void =
  if plain then let
      val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div.3", 31, ElementKind(), second, "xpointers: a later child among plainly inline elements")
    in check_pointer(data, nodes, "/body/DocFragment[5]/body/div/text()[3].1", 41, TextKind(), tail + 1, "xpointers: a later text among plainly inline elements") end
    else let
      val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div.3", 31, NoPlaceKind(), 0, "xpointers: a later child beside an element that is not plainly inline is no place")
    in check_pointer(data, nodes, "/body/DocFragment[5]/body/div/text()[3].1", 41, NoPlaceKind(), 0, "xpointers: nor is a later text there") end

(* In a div that holds, between texts, two elements of the name names[from, stop) and an i after them: its third child and its later text
   are places when the name is plainly inline, and no place when it is not. Its first child is one always *)
fn check_plain_name {m:nat}{from,stop:nat | from <= stop; stop <= m}
  (names: string m, m: int m, stop: int stop, from: int from, plain: bool): void = let
  val failures_before = !_failures
  val doc = $A.alloc<byte>(4096)
  val () = !_doc_len := 0
  val () = emit_text(doc, "<html><body><div>head<", 22, 0)
  val () = _emit_name(doc, names, m, stop, from)
  val () = emit_text(doc, ">a</", 4, 0)
  val () = _emit_name(doc, names, m, stop, from)
  val () = emit_text(doc, ">\n<", 3, 0)
  val second = !_doc_len
  val () = _emit_name(doc, names, m, stop, from)
  val () = emit_text(doc, ">b</", 4, 0)
  val () = _emit_name(doc, names, m, stop, from)
  val () = emit_text(doc, ">", 1, 0)
  val tail = !_doc_len
  val () = emit_text(doc, "tail<i>c</i></div></body></html>", 32, 0)
  val @(doc_frozen, data) = $A.freeze<byte>(doc)
  val nodes = xhtml_parse(data, 4096)
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div/text().1", 38, TextKind(), 18, "xpointers: a first text that is not white space is a place whatever is beside it")
  val () = _check_later(data, nodes, plain, second, tail)
  val () = $X.free_nodes(nodes)
  val () = $A.drop<byte>(doc_frozen, data)
  val () = $A.free<byte>($A.thaw<byte>(doc_frozen))
in
  if !_failures > failures_before then let
    val () = print! ("  the name at ", from, " of: ", names)
  in print_newline() end else ()
end

(* The pointer steps[0, len), to a text, is no place *)
fn _check_no_text {l:agz}{size:nat}{cl:agz}
  (data: !$A.borrow(byte, l, 4096), nodes: !$X.xml_node_list(4096, size), steps: !$A.borrow(byte, cl, 4096), len: Nat): void =
  if len > 4096 then fail("xpointers: a pointer too long")
  else let
    val @(kind, _) = place_parts(xpointer_resolve(data, 4096, nodes, steps, len, 0))
  in expect(is_no_place(kind), "xpointers: a text of an element crengine gives none is no place") end

(* A first text of white space alone inside an element of the name names[from, stop), which has another element and no other text *)
fn check_textless_name {m:nat}{from,stop:nat | from <= stop; stop <= m} (names: string m, m: int m, stop: int stop, from: int from): void = let
  val failures_before = !_failures
  val doc = $A.alloc<byte>(4096)
  val () = !_doc_len := 0
  val () = emit_text(doc, "<html><body><div><", 18, 0)
  val () = _emit_name(doc, names, m, stop, from)
  val () = emit_text(doc, "><i>x</i>\n<b>y</b></", 20, 0)
  val () = _emit_name(doc, names, m, stop, from)
  val () = emit_text(doc, "></div></body></html>", 21, 0)
  val @(doc_frozen, data) = $A.freeze<byte>(doc)
  val nodes = xhtml_parse(data, 4096)
  val pointer = $A.alloc<byte>(4096)
  val () = !_doc_len := 0
  val () = emit_text(pointer, "/body/DocFragment[5]/body/div/", 30, 0)
  val () = _emit_name(pointer, names, m, stop, from)
  val () = emit_text(pointer, "/text()", 7, 0)
  val pointer_len = !_doc_len
  val @(pointer_frozen, steps) = $A.freeze<byte>(pointer)
  val () = _check_no_text(data, nodes, steps, pointer_len)
  val () = $A.drop<byte>(pointer_frozen, steps)
  val () = $A.free<byte>($A.thaw<byte>(pointer_frozen))
  val () = $X.free_nodes(nodes)
  val () = $A.drop<byte>(doc_frozen, data)
  val () = $A.free<byte>($A.thaw<byte>(doc_frozen))
in
  if !_failures > failures_before then let
    val () = print! ("  the name at ", from, " of: ", names)
  in print_newline() end else ()
end

(* The div's second child is the element at beside, or, beside a part of a table, no place *)
fn _check_block_child {l:agz}{size:nat}
  (data: !$A.borrow(byte, l, 4096), nodes: !$X.xml_node_list(4096, size), in_table: bool, beside: Int): void =
  if in_table then check_pointer(data, nodes, "/body/DocFragment[5]/body/div.1", 31, NoPlaceKind(), 0, "xpointers: a child beside a part of a table with no table is no place")
    else check_pointer(data, nodes, "/body/DocFragment[5]/body/div.1", 31, ElementKind(), beside, "xpointers: a child among blocks only")

(* The second child of a div that holds an element of the name names[from, stop) and a p, with white space around each: the p, or no place
   when the name is a part of a table, which crengine wraps in a table outside one *)
fn check_block_name {m:nat}{from,stop:nat | from <= stop; stop <= m} (names: string m, m: int m, stop: int stop, from: int from, in_table: bool): void = let
  val failures_before = !_failures
  val doc = $A.alloc<byte>(4096)
  val () = !_doc_len := 0
  val () = emit_text(doc, "<html><body><div>", 17, 0)
  val () = _emit_element(doc, names, m, stop, from, "", 0)
  val () = emit_text(doc, "\n<p>x</p>\n</div></body></html>", 30, 0)
  val @(doc_frozen, data) = $A.freeze<byte>(doc)
  val nodes = xhtml_parse(data, 4096)
  val beside = find_text(data, 4096, "p>x", 3, 0)
  val () = _check_block_child(data, nodes, in_table, beside)
  val () = $X.free_nodes(nodes)
  val () = $A.drop<byte>(doc_frozen, data)
  val () = $A.free<byte>($A.thaw<byte>(doc_frozen))
in
  if !_failures > failures_before then let
    val () = print! ("  the name at ", from, " of: ", names)
  in print_newline() end else ()
end

(* What check_each_name checks each name of *)
datatype name_check = CheckPlain | CheckNotPlain | CheckTextless | CheckBlock | CheckTablePart

fun check_each_name {m:nat}{from:nat | from <= m} .<m - from>. (names: string m, m: int m, from: int from, wanted: name_check, counted: Nat): Nat =
  if from >= m then counted
  else let
    val stop = _name_stop(names, m, from)
    val () = (case+ wanted of
      | CheckPlain() => check_plain_name(names, m, stop, from, true)
      | CheckNotPlain() => check_plain_name(names, m, stop, from, false)
      | CheckTextless() => check_textless_name(names, m, stop, from)
      | CheckBlock() => check_block_name(names, m, stop, from, false)
      | CheckTablePart() => check_block_name(names, m, stop, from, true)): void
  in
    if stop >= m then counted + 1
    else check_each_name(names, m, stop + 1, wanted, counted + 1)
  end

fn _names_checked {m:nat} (names: string m, wanted: name_check): Nat = check_each_name(names, g1u2i(string1_length(names)), 0, wanted, 0)

fn check_child_names (): void = let
  val plain = _names_checked(CRENGINE_PLAIN, CheckPlain())
  val not_plain = _names_checked(CRENGINE_NOT_PLAIN, CheckNotPlain())
  val textless = _names_checked(CRENGINE_TEXTLESS, CheckTextless())
  val flow = _names_checked(CRENGINE_FLOW, CheckBlock())
  val table = _names_checked("table", CheckBlock())
  val page = _names_checked(CRENGINE_PAGE, CheckBlock())
  val widget = _names_checked(CRENGINE_WIDGET, CheckBlock())
  val fb2 = _names_checked(CRENGINE_FB2, CheckBlock())
  val fb2_dashed = _names_checked(CRENGINE_FB2_DASHED, CheckBlock())
  val parts = _names_checked("caption colgroup col thead tbody tfoot tr th td", CheckTablePart())
in println! ("crengine's names as children: ", plain, " plainly inline, ", not_plain, " not, ", textless, " with no text, ", flow + table + page + widget + fb2 + fb2_dashed, " blocks and ", parts, " parts of a table") end

(* A table's children and texts (keyword cfi-import, #1487): crengine gives it, its bodies and its rows no text (include/fb2def.h), so a
   well-formed one's children are its elements; what is no part of it, it boxes (initTableRendMethods, lvtinydom.cpp) *)
fn check_tables (): void = let
  val doc = $A.alloc<byte>(4096)
  val () = !_doc_len := 0
  val () = emit_text(doc, "<html><body><table>\n<caption>c</caption>\n<colgroup>\n<col/>\n<col span=\"2\"/>\n</colgroup>\n<tbody>\n<tr>\n<th>h</th>\n<td>d</td>\n</tr>\n<tr><td>e</td></tr>\n</tbody>\n</table>", 165, 0)
  val () = emit_text(doc, "<table>\n<tr><td>f</td></tr>\n<p>stray</p>\n<tr><td>g</td></tr>\n</table>", 69, 0)
  val () = emit_text(doc, "<table><tr>\n<td>i</td>\n<b>stray</b>\n<td>j</td></tr></table></body></html>", 73, 0)
  val @(doc_frozen, data) = $A.freeze<byte>(doc)
  val nodes = xhtml_parse(data, 4096)
  val body_at = find_text(data, 4096, "tbody>\n<tr", 10, 0)
  val group_at = find_text(data, 4096, "colgroup>\n<col/", 15, 0)
  val second_col = find_text(data, 4096, "col span", 8, 0)
  val data_cell = find_text(data, 4096, "td>d", 4, 0)
  val later_row = find_text(data, 4096, "tr><td>e", 8, 0)
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/table.1", 33, ElementKind(), group_at, "xpointers: a table with white space between its parts has only the parts as children")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/table.2", 33, ElementKind(), body_at, "xpointers: a table's third child")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/table/colgroup.1", 42, ElementKind(), second_col, "xpointers: the second column of a group")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/table/tbody.1", 39, ElementKind(), later_row, "xpointers: the second row of a body")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/table/tbody/tr.1", 42, ElementKind(), data_cell, "xpointers: the second cell of a row")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/table/text()", 38, NoPlaceKind(), 0, "xpointers: a table has no text")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/table/tbody/text()", 44, NoPlaceKind(), 0, "xpointers: nor has a table's body")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/table/tbody/tr/text()[2]", 50, NoPlaceKind(), 0, "xpointers: nor has a row")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/table[2].1", 36, NoPlaceKind(), 0, "xpointers: a child of a table that holds a stray element is no place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/table[3]/tr.1", 39, NoPlaceKind(), 0, "xpointers: a child of a row that holds a stray element is no place")
  val () = $X.free_nodes(nodes)
  val () = $A.drop<byte>(doc_frozen, data)
  val () = $A.free<byte>($A.thaw<byte>(doc_frozen))
in end

(* Foreign content (keyword cfi-import, #1487): crengine drops the white space of a MathML container and trims a token's (mathml.cpp), gives an
   svg no text, and ignores the white space an object starts with (OnText, lvtinydom.cpp): only their elements by name are places *)
fn check_foreign (): void = let
  val doc = $A.alloc<byte>(4096)
  val () = !_doc_len := 0
  val () = emit_text(doc, "<html><body><p>one <math>\n<mrow>\n<mi> x </mi>\n<mo>+</mo>\n<mn>2</mn></mrow>\n<mfrac>\n<mi>a</mi>\n<mi>b</mi></mfrac></math> two</p>", 127, 0)
  val () = emit_text(doc, "<div><svg>\n<g>\n<text>t</text>\n<text>v</text></g>\n<title>w</title></svg></div>", 77, 0)
  val () = emit_text(doc, "<div><object>\n<b>k</b>\n<i>m</i> fallback</object></div></body></html>", 69, 0)
  val @(doc_frozen, data) = $A.freeze<byte>(doc)
  val nodes = xhtml_parse(data, 4096)
  val row_at = find_text(data, 4096, "mrow>", 5, 0)
  val fraction_at = find_text(data, 4096, "mfrac>", 6, 0)
  val drawn_text = find_text(data, 4096, "text>v", 6, 0)
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p/math.0", 34, ElementKind(), row_at, "xpointers: the first child of a math is its first element")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div[2]/object.0", 41, ElementKind(), find_text(data, 4096, "b>k", 3, 0), "xpointers: the first child of an object is its first element")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p/math.1", 34, NoPlaceKind(), 0, "xpointers: another child of a math is no place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p/math/mrow.1", 39, NoPlaceKind(), 0, "xpointers: nor is one of a row of it")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p/math/mfrac.1", 40, NoPlaceKind(), 0, "xpointers: nor is one of a fraction")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p/math/mrow", 37, ElementKind(), row_at, "xpointers: an element of a math is a place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p/math/mfrac[1]", 41, ElementKind(), fraction_at, "xpointers: a later element of a math is a place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p/text()[2].1", 39, NoPlaceKind(), 0, "xpointers: a later text beside a math is no place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p/text().1", 36, TextKind(), find_text(data, 4096, "one", 3, 0) + 1, "xpointers: the first text beside a math is a place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div/svg.1", 35, NoPlaceKind(), 0, "xpointers: another child of an svg is no place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div/svg/g.1", 37, NoPlaceKind(), 0, "xpointers: nor is one of a group in an svg")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div/svg/g/text[2]", 43, ElementKind(), drawn_text, "xpointers: an element of an svg is a place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div[2]/object.1", 41, NoPlaceKind(), 0, "xpointers: another child of an object is no place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div[2]/object/text()[2]", 49, NoPlaceKind(), 0, "xpointers: nor is a later text of an object")
  val () = $X.free_nodes(nodes)
  val () = $A.drop<byte>(doc_frozen, data)
  val () = $A.free<byte>($A.thaw<byte>(doc_frozen))
in end

(* What crengine floats or a style moves (keyword cfi-import, #1487): a table and an iframe aligned to a side (html5.css) leave the white
   space beside them in the parent, which a block would not; a style attribute's display or float may do either *)
fn check_floats (): void = let
  val doc = $A.alloc<byte>(4096)
  val () = !_doc_len := 0
  val () = emit_text(doc, "<html><body><div><b>a</b>\n<table align=\"left\"><tr><td>c</td></tr></table>\n<i>d</i>end</div>", 91, 0)
  val () = emit_text(doc, "<div><b>a</b>\n<iframe align=\"RIGHT\"></iframe>\n<i>d</i>end</div>", 63, 0)
  val () = emit_text(doc, "<div><b>a</b>\n<table align=\"center\"><tr><td>c</td></tr></table>\nmiddle</div>", 76, 0)
  val () = emit_text(doc, "<div>\n<p>e</p>\n<table align=\"right\"></table>\n<p>f</p></div>", 59, 0)
  val () = emit_text(doc, "<div>first <span style=\"FLOAT: left\">g</span> <b>h</b> last</div>", 65, 0)
  val () = emit_text(doc, "<div>first <span style=\"display:block\">g</span> <b>h</b> last</div>", 67, 0)
  val () = emit_text(doc, "<div>first <span style=\"color:red\">g</span> <b>h</b> last</div>", 63, 0)
  val () = emit_text(doc, "<div>\n<p>e</p>\n<p>q</p></div></body></html>", 43, 0)
  val @(doc_frozen, data) = $A.freeze<byte>(doc)
  val nodes = xhtml_parse(data, 4096)
  val middle = find_text(data, 4096, "middle", 6, 0)
  val styled_last = find_text(data, 4096, "last</div><div>\n<p>e</p>\n<p>q", 29, 0)
  val block_last = find_text(data, 4096, "p>q", 3, 0)
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div/text()", 36, NoPlaceKind(), 0, "xpointers: the white space beside a table aligned to the left, which crengine floats, is no place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div/text()[2]", 39, NoPlaceKind(), 0, "xpointers: nor is a later text there")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div[2]/text()", 39, NoPlaceKind(), 0, "xpointers: the white space beside an iframe aligned to the right is no place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div[2]/text()[3]", 42, NoPlaceKind(), 0, "xpointers: nor is a later text beside it")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div[3]/text().1", 41, TextKind(), middle, "xpointers: a table aligned to the center is a block, and the white space before the text after it is one character")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div[4].1", 34, NoPlaceKind(), 0, "xpointers: a child beside a floated table is no place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div[5]/text()[3].1", 44, NoPlaceKind(), 0, "xpointers: a later text beside an element a style floats is no place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div[5]/text().1", 41, TextKind(), find_text(data, 4096, "first", 5, 0) + 1, "xpointers: the first text beside it is a place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div[6]/text()[3].1", 44, NoPlaceKind(), 0, "xpointers: a later text beside an element a style makes a block is no place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div[7]/text()[3].2", 44, TextKind(), styled_last + 1, "xpointers: a style of a color changes no count")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div[8].1", 34, ElementKind(), block_last, "xpointers: a block's second block")
  val () = $X.free_nodes(nodes)
  val () = $A.drop<byte>(doc_frozen, data)
  val () = $A.free<byte>($A.thaw<byte>(doc_frozen))
in end

(* Smaller ways a count is another in crengine (keyword cfi-import, #1487): the marks a q's style adds are children of it, white space written
   as a reference is dropped where a block starts too, and what an inline element holds may make it a block *)
fn check_other_counts (): void = let
  val doc = $A.alloc<byte>(4096)
  val () = !_doc_len := 0
  val () = emit_text(doc, "<html><body><p>say <q>one <b>two</b> three</q> <i>x</i></p>", 59, 0)
  val () = emit_text(doc, "<p><b>a</b>&#32;<i>c</i>end</p>", 31, 0)
  val () = emit_text(doc, "<p>in <a>x <span>y<div>z</div></span></a> <i>c</i>end</p>", 57, 0)
  val () = emit_text(doc, "<p>in <a>x <span>y</span></a> <i>c</i>end</p>", 45, 0)
  val () = emit_text(doc, "<p>&#32;<i>c</i>late</p>", 24, 0)
  val () = emit_text(doc, "<ul>\n<li>text<ul><li>n</li></ul>more</li>\n<li>second</li></ul></body></html>", 76, 0)
  val @(doc_frozen, data) = $A.freeze<byte>(doc)
  val nodes = xhtml_parse(data, 4096)
  val quoted = find_text(data, 4096, "three</q>", 9, 0)
  val plain_end = find_text(data, 4096, "end</p><p>&#32;<i>c</i>late", 27, 0)
  val second_item = find_text(data, 4096, "li>second", 9, 0)
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p/q.1", 31, NoPlaceKind(), 0, "xpointers: a child of a q is no place, since its marks are children too")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p/q/text()[2].1", 41, NoPlaceKind(), 0, "xpointers: nor is a later text of a q")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p/q/text().1", 38, TextKind(), find_text(data, 4096, "one ", 4, 0) + 1, "xpointers: the first text of a q is a place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p/text()[2].0", 39, TextKind(), quoted + 9, "xpointers: a q beside is plainly inline")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[2]/text()[2].1", 42, TextKind(), find_text(data, 4096, "end</p>", 7, 0) + 1, "xpointers: white space written as a reference between inline elements is a text")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[5]/text().1", 39, NoPlaceKind(), 0, "xpointers: a text of a block that starts with white space written as a reference is no place, since crengine drops it")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[5]/text()[2].1", 42, NoPlaceKind(), 0, "xpointers: nor is a later one there")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[3]/text()[3].1", 42, NoPlaceKind(), 0, "xpointers: a later text beside an inline element that holds a block deeper is no place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[4]/text()[3].1", 42, TextKind(), plain_end + 1, "xpointers: one beside an inline element that holds plainly inline ones is a place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/ul.1", 30, ElementKind(), second_item, "xpointers: a list's second item")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/ul/li.1", 33, NoPlaceKind(), 0, "xpointers: a child of an item with text and a list is no place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/ul/li/text()[2].1", 43, NoPlaceKind(), 0, "xpointers: nor is a later text there")
  val () = $X.free_nodes(nodes)
  val () = $A.drop<byte>(doc_frozen, data)
  val () = $A.free<byte>($A.thaw<byte>(doc_frozen))
in end

(* A processing instruction is a child of its own to crengine (Parse, lvxml.cpp: an element whose name starts with ?), and a CDATA section a
   text (keyword cfi-import, #1487); xhtml_parse leaves no node for either, so no later child or text beside one is counted *)
fn check_instructions (): void = let
  val doc = $A.alloc<byte>(4096)
  val () = !_doc_len := 0
  val () = emit_text(doc, "<html><body><p>a<?dp n=\"5\"?>b<i>c</i></p>", 41, 0)
  val () = emit_text(doc, "<p><?dp n=\"6\"?> <i>c</i>late</p>", 32, 0)
  val () = emit_text(doc, "<p><?dp n=\"7\"?>Solid <i>c</i></p>", 33, 0)
  val () = emit_text(doc, "<p>first<!-- <?x?> -->second<i id=\"i4\">c</i>third</p>", 53, 0)
  val () = emit_text(doc, "<p><![CDATA[x]]>after<i id=\"i5\">c</i>e</p>", 42, 0)
  val () = emit_text(doc, "<p>in <b>x<?dp n=\"8\"?>y</b> <i>c</i>end</p>", 43, 0)
  val () = emit_text(doc, "<p>last<i>c</i><?dp n=\"4\"?></p>", 31, 0)
  val () = emit_text(doc, "<ul><li>one</li><?dp n=\"9\"?><li id=\"l2\">two</li></ul>", 53, 0)
  val () = emit_text(doc, "<ul><li>one<?dp n=\"10\"?></li><li id=\"l4\">two</li></ul>", 54, 0)
  val () = emit_text(doc, "</body></html>", 14, 0)
  val @(doc_frozen, data) = $A.freeze<byte>(doc)
  val nodes = xhtml_parse(data, 4096)
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p.3", 29, NoPlaceKind(), 0, "xpointers: a child past a processing instruction is no place, since crengine counts that as a child")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p.2", 29, NoPlaceKind(), 0, "xpointers: nor is the one before it in number")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p/text()[2].1", 39, NoPlaceKind(), 0, "xpointers: nor is a later text there")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p/text().1", 36, TextKind(), find_text(data, 4096, "a<?dp", 5, 0) + 1, "xpointers: the first text before a processing instruction is a place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p/i", 29, ElementKind(), find_text(data, 4096, "i>c</i></p><p><?dp n=\"6\"", 24, 0), "xpointers: an element beside a processing instruction is a place by its name")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[2]/text().1", 39, NoPlaceKind(), 0, "xpointers: white space after a processing instruction where a block starts is no place, since crengine keeps it")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[3]/text().2", 39, TextKind(), find_text(data, 4096, "Solid", 5, 0) + 2, "xpointers: a text with letters after a processing instruction is the first text")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[4]/text()[3].1", 42, TextKind(), find_text(data, 4096, "third", 5, 0) + 1, "xpointers: a comment makes two texts of one and is no child, whatever is in it")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[4].2", 32, ElementKind(), find_text(data, 4096, "i id=\"i4\"", 9, 0), "xpointers: the child after two texts a comment parts")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[5]/text().1", 39, NoPlaceKind(), 0, "xpointers: a text beside a CDATA section is no place, since crengine reads the section as a text")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[5]/text()[2].1", 42, NoPlaceKind(), 0, "xpointers: nor is a later one")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[5].1", 32, NoPlaceKind(), 0, "xpointers: nor is a later child beside a CDATA section")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[5]/i", 32, ElementKind(), find_text(data, 4096, "i id=\"i5\"", 9, 0), "xpointers: an element beside a CDATA section is a place by its name")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[6]/text()[3].1", 42, TextKind(), find_text(data, 4096, "end</p>", 7, 0) + 1, "xpointers: a processing instruction inside an inline element changes no count beside that")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[6]/b.1", 34, NoPlaceKind(), 0, "xpointers: and does inside it")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[7].2", 32, NoPlaceKind(), 0, "xpointers: the count of children is no place where the last child is a processing instruction")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/ul.1", 30, NoPlaceKind(), 0, "xpointers: nor is a later child of a list with one between its items")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/ul/li[2]", 34, ElementKind(), find_text(data, 4096, "li id=\"l2\"", 10, 0), "xpointers: an item after one is a place by its name")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/ul[2].1", 33, ElementKind(), find_text(data, 4096, "li id=\"l4\"", 10, 0), "xpointers: one inside an item changes no count of the list")
  val () = $X.free_nodes(nodes)
  val () = $A.drop<byte>(doc_frozen, data)
  val () = $A.free<byte>($A.thaw<byte>(doc_frozen))
in end


(* A style attribute that names white-space changes which white space crengine keeps in its element and all in it (keyword cfi-import, #1487):
   their elements by name and their first children are places, and no text or later child *)
fn check_white_space_styles (): void = let
  val doc = $A.alloc<byte>(4096)
  val () = !_doc_len := 0
  val () = emit_text(doc, "<html><body><p style=\"white-space: pre-wrap\">a  b<i id=\"w1\">c</i>d</p>", 70, 0)
  val () = emit_text(doc, "<div style=\"color:red; WHITE-SPACE:pre\"><p id=\"in\">a <b>x</b> <i id=\"w2\">c</i>d</p></div>", 89, 0)
  val () = emit_text(doc, "<pre style=\"white-space:normal\">k  l<i>c</i>d</pre>", 51, 0)
  val () = emit_text(doc, "<p style=\"color:red\">m  n<i>c</i>d</p>", 38, 0)
  val () = emit_text(doc, "<p><span style=\"white-space:nowrap\">x</span>y<i>c</i>zed</p>", 60, 0)
  val () = emit_text(doc, "</body></html>", 14, 0)
  val @(doc_frozen, data) = $A.freeze<byte>(doc)
  val nodes = xhtml_parse(data, 4096)
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p/text().3", 36, NoPlaceKind(), 0, "xpointers: a text of an element whose style names white-space is no place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p/text()[2].1", 39, NoPlaceKind(), 0, "xpointers: nor is a later one")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p.1", 29, NoPlaceKind(), 0, "xpointers: nor is a later child")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p.0", 29, TextKind(), find_text(data, 4096, "a  b", 4, 0), "xpointers: its first child is a place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p/i", 29, ElementKind(), find_text(data, 4096, "i id=\"w1\"", 9, 0), "xpointers: so is an element of it by its name")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div/p/text().1", 40, NoPlaceKind(), 0, "xpointers: a text of an element inside one whose style names white-space is no place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div/p.3", 33, NoPlaceKind(), 0, "xpointers: nor is a later child of it")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/div/p/i", 33, ElementKind(), find_text(data, 4096, "i id=\"w2\"", 9, 0), "xpointers: an element deeper is a place by its name")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/pre/text().2", 38, NoPlaceKind(), 0, "xpointers: a text of a pre whose style names white-space is no place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/pre/text()[2].1", 41, NoPlaceKind(), 0, "xpointers: nor is a later one there")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[2]/text().2", 39, TextKind(), find_text(data, 4096, "m  n", 4, 0) + 3, "xpointers: a style of a color changes no offset")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[3]/text()[2].1", 42, TextKind(), find_text(data, 4096, "zed", 3, 0) + 1, "xpointers: a style of white-space on a child changes no count beside it")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[3]/span/text().1", 44, NoPlaceKind(), 0, "xpointers: and does inside it")
  val () = $X.free_nodes(nodes)
  val () = $A.drop<byte>(doc_frozen, data)
  val () = $A.free<byte>($A.thaw<byte>(doc_frozen))
in end


(* The paragraphs books are made of (keyword cfi-import, #1487): links, notes, bold, line breaks and images, which are inline to crengine
   (XS_TAG1OBJ, include/fb2def.h, and html5.css), are counted plainly; an image floated, restyled or hidden is not *)
fn check_plain_paragraphs (): void = let
  val doc = $A.alloc<byte>(4096)
  val () = !_doc_len := 0
  val () = emit_text(doc, "<html><body><p>one <a href=\"x\">two</a> three<a href=\"y\"><sup>1</sup></a> <b>bold</b><em>em</em> four<br/>five</p>", 113, 0)
  val () = emit_text(doc, "<p>one <img src=\"a.png\" alt=\"\"/> next <i id=\"p2\">c</i>six</p>", 61, 0)
  val () = emit_text(doc, "<p>one <a href=\"x\"><img src=\"b.png\"/></a> two<i id=\"p3\">c</i>seven</p>", 70, 0)
  val () = emit_text(doc, "<p>one <span><img src=\"c.png\"></img>cap</span> two<i>c</i>eight</p>", 67, 0)
  val () = emit_text(doc, "<p>left <img src=\"d.png\" align=\"left\"/> two<i>c</i>nine</p>", 59, 0)
  val () = emit_text(doc, "<p>one <img src=\"e.png\" style=\"float:right\"/> two<i>c</i>ten</p>", 64, 0)
  val () = emit_text(doc, "<p>one <img src=\"f.png\" style=\"display:block\"/> two<i>c</i>ten</p>", 66, 0)
  val () = emit_text(doc, "<p>one <img src=\"g.png\" hidden=\"\"/> two<i>c</i>ten</p>", 54, 0)
  val () = emit_text(doc, "<p><img src=\"h.png\"/> <b>x</b> eleven</p>", 41, 0)
  val () = emit_text(doc, "<p>one <a href=\"x\"><img src=\"k.png\" align=\"RIGHT\"/></a> two<i>c</i>ten</p>", 74, 0)
  val () = emit_text(doc, "</body></html>", 14, 0)
  val @(doc_frozen, data) = $A.freeze<byte>(doc)
  val nodes = xhtml_parse(data, 4096)
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p/text()[5].2", 39, TextKind(), find_text(data, 4096, "five", 4, 0) + 2, "xpointers: a later text of a paragraph of links, a note, bold and a line break")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p.8", 29, ElementKind(), find_text(data, 4096, "br/>", 4, 0), "xpointers: a later child of it")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p.3", 29, ElementKind(), find_text(data, 4096, "a href=\"y\"", 10, 0), "xpointers: its second link")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p/a[2]/sup/text().1", 45, TextKind(), find_text(data, 4096, "1</sup>", 7, 0) + 1, "xpointers: a note's number in a link")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[2]/text()[2].2", 42, TextKind(), find_text(data, 4096, " next", 5, 0) + 2, "xpointers: a text past an image")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[2]/text()[3].1", 42, TextKind(), find_text(data, 4096, "six", 3, 0) + 1, "xpointers: a later text of a paragraph with an image")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[2].1", 32, ElementKind(), find_text(data, 4096, "img src=\"a.png\"", 15, 0), "xpointers: an image is a child")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[2].3", 32, ElementKind(), find_text(data, 4096, "i id=\"p2\"", 9, 0), "xpointers: a child past an image")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[3]/text()[3].1", 42, TextKind(), find_text(data, 4096, "seven", 5, 0) + 1, "xpointers: a later text past an image in a link")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[3].3", 32, ElementKind(), find_text(data, 4096, "i id=\"p3\"", 9, 0), "xpointers: a child past an image in a link")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[4]/text()[3].1", 42, TextKind(), find_text(data, 4096, "eight", 5, 0) + 1, "xpointers: a later text past an image in a span")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[4]/span.1", 37, TextKind(), find_text(data, 4096, "cap", 3, 0), "xpointers: a text beside an image in a span is a child")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[5]/text()[2].1", 42, NoPlaceKind(), 0, "xpointers: a later text beside an image aligned to the left, which crengine floats, is no place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[5].3", 32, NoPlaceKind(), 0, "xpointers: nor is a later child")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[5]/text().1", 39, TextKind(), find_text(data, 4096, "left ", 5, 0) + 1, "xpointers: the first text beside it is a place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[6]/text()[2].1", 42, NoPlaceKind(), 0, "xpointers: nor is a later text beside an image a style floats")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[7]/text()[2].1", 42, NoPlaceKind(), 0, "xpointers: nor is one beside an image a style makes a block")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[8]/text()[2].1", 42, NoPlaceKind(), 0, "xpointers: nor is one beside a hidden image")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[9]/text().0", 39, TextKind(), find_text(data, 4096, " <b>x</b> eleven", 16, 0), "xpointers: white space between an image and an inline element is a text")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[9]/text()[2].2", 42, TextKind(), find_text(data, 4096, " eleven", 7, 0) + 2, "xpointers: a later text beside that image")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p[10]/text()[2].1", 43, NoPlaceKind(), 0, "xpointers: nor is one beside a link that holds an image aligned to the right")
  val () = $X.free_nodes(nodes)
  val () = $A.drop<byte>(doc_frozen, data)
  val () = $A.free<byte>($A.thaw<byte>(doc_frozen))
in end


(* A style of the document element that names white-space reaches every text (keyword cfi-import, #1487) *)
fn check_styled_root (): void = let
  val doc = $A.alloc<byte>(4096)
  val () = !_doc_len := 0
  val () = emit_text(doc, "<html style=\"white-space:pre-line\"><body><p>a<i>c</i>d</p>", 58, 0)
  val () = emit_text(doc, "</body></html>", 14, 0)
  val @(doc_frozen, data) = $A.freeze<byte>(doc)
  val nodes = xhtml_parse(data, 4096)
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p/text().1", 36, NoPlaceKind(), 0, "xpointers: a text of a document whose first element's style names white-space is no place")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p.1", 29, NoPlaceKind(), 0, "xpointers: nor is a later child")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/p/i", 29, ElementKind(), find_text(data, 4096, "i>c", 3, 0), "xpointers: an element of it is a place by its name")
  val () = $X.free_nodes(nodes)
  val () = $A.drop<byte>(doc_frozen, data)
  val () = $A.free<byte>($A.thaw<byte>(doc_frozen))
in end


(* The chapter, m bytes, has the pointer, k bytes, at kind and position *)
fn check_in {m,k:pos | k <= 255} (chapter: string m, m: int m, pointer: string k, k: int k, kind: place_kind, position: Int, what: string): void = let
  val doc = $A.alloc<byte>(4096)
  val () = !_doc_len := 0
  val () = emit_text(doc, chapter, m, 0)
  val @(doc_frozen, data) = $A.freeze<byte>(doc)
  val nodes = xhtml_parse(data, 4096)
  val () = check_pointer(data, nodes, pointer, k, kind, position, what)
  val () = $X.free_nodes(nodes)
  val () = $A.drop<byte>(doc_frozen, data)
  val () = $A.free<byte>($A.thaw<byte>(doc_frozen))
in end

(* crengine does not close the element it makes of a processing instruction whose data are not attributes, and loses the start of the tag
   after it (Parse, lvxml.cpp), so every later closing tag closes another element (keyword cfi-import, #1487): no pointer of such a chapter
   is a place *)
fn check_malformed_instructions (): void = let
  val () = check_in("<html><body><div><?page 5?><div>one</div><div>two</div></div><div>three</div></body></html>", 91,
    "/body/DocFragment[5]/body/div[2]/text().1", 41, NoPlaceKind(), 0, "xpointers: a text after an instruction that is not attributes is no place")
  val () = check_in("<html><body><div><?page 5?><div>one</div><div>two</div></div><div>three</div></body></html>", 91,
    "/body/DocFragment[5]/body/div/div[2]/text().1", 45, NoPlaceKind(), 0, "xpointers: nor is one beside it")
  val () = check_in("<html><body><div><?page 5?><div>one</div><div>two</div></div><div>three</div></body></html>", 91,
    "/body/DocFragment[5]/body/div[2]", 32, NoPlaceKind(), 0, "xpointers: nor is an element by its name")
  val () = check_in("<html><body><div><?page 5?><div>one</div><div>two</div></div><div>three</div></body></html>", 91,
    "/body/DocFragment[5]/body/div.0", 31, NoPlaceKind(), 0, "xpointers: nor is a first child")
  val () = check_in("<html><body><div><?page 5?><div>one</div><div>two</div></div><div>three</div></body></html>", 91,
    "/body/DocFragment[5]", 20, NoPlaceKind(), 0, "xpointers: nor is the chapter itself")
  val () = check_in("<html><body><p>a</p><p>b</p><?page 5?></body></html>", 52,
    "/body/DocFragment[5]/body/p/text().1", 36, NoPlaceKind(), 0, "xpointers: nor is a text before it")
  val () = check_in("<?page 5?><html><body><p>a</p></body></html>", 44,
    "/body/DocFragment[5]/body/p/text().1", 36, NoPlaceKind(), 0, "xpointers: nor is a text of a chapter that starts with one")
  val () = check_in("<html><body><div><?page n=5?><div>one</div><div>two</div></div><div>three</div></body></html>", 93,
    "/body/DocFragment[5]/body/div[2]/text().1", 41, NoPlaceKind(), 0, "xpointers: an instruction with a value that is not quoted")
  val () = check_in("<html><body><div><?page break?><div>one</div><div>two</div></div><div>three</div></body></html>", 95,
    "/body/DocFragment[5]/body/div[2]/text().1", 41, NoPlaceKind(), 0, "xpointers: one with a name and no value")
  val () = check_in("<html><body><div><?page n=\"5\" 6?><div>one</div><div>two</div></div><div>three</div></body></html>", 97,
    "/body/DocFragment[5]/body/div[2]/text().1", 41, NoPlaceKind(), 0, "xpointers: one with more after an attribute")
  val () = check_in("<html><body><div><?page n=\"a?>b\"?><div>one</div><div>two</div></div><div>three</div></body></html>", 98,
    "/body/DocFragment[5]/body/div[2]/text().1", 41, NoPlaceKind(), 0, "xpointers: one that ends inside a quote")
  val () = check_in("<html><body><div><?_page n=\"5\"?><div>one</div><div>two</div></div><div>three</div></body></html>", 96,
    "/body/DocFragment[5]/body/div[2]/text().1", 41, NoPlaceKind(), 0, "xpointers: one with a name crengine does not read")
  val () = check_in("<html><body><p>a</p><?page n=\"5\"", 32,
    "/body/DocFragment[5]/body/p/text().1", 36, NoPlaceKind(), 0, "xpointers: one with no end")
  val () = check_in("<html><body><div><?page n=\"5\"?><div>one</div><div>two</div></div><div>three</div></body></html>", 95,
    "/body/DocFragment[5]/body/div[2]/text().1", 41, TextKind(), 71, "xpointers: an instruction of attributes changes no element after it")
  val () = check_in("<html><body><div><?page n=\"5\" of='a>b' ?><div>one</div><div>two</div></div><div>three</div></body></html>", 105,
    "/body/DocFragment[5]/body/div/div[2]/text().1", 45, TextKind(), 61, "xpointers: nor does one of two attributes")
  val () = check_in("<html><body><div><?page?><div>one</div><div>two</div></div><div>three</div></body></html>", 89,
    "/body/DocFragment[5]/body/div[2]/text().1", 41, TextKind(), 65, "xpointers: nor does one of none")
  val () = check_in("<html><body><div><div>one</div><div>two</div></div><div>three</div></body></html>", 81,
    "/body/DocFragment[5]/body/div[2]/text().1", 41, TextKind(), 57, "xpointers: a chapter with no instruction")
  val () = check_in("<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<?xml-stylesheet href=\"a.css\" type=\"text/css\"?>\n<html><body><p>a</p></body></html>", 121,
    "/body/DocFragment[5]/body/p/text().1", 36, TextKind(), 103, "xpointers: a chapter with the declaration and a style sheet's instruction")
  val () = check_in("<html><body><!-- <?page 5?> --><p>a</p></body></html>", 53,
    "/body/DocFragment[5]/body/p/text().1", 36, TextKind(), 35, "xpointers: what is in a comment is no instruction")
  val () = check_in("<html><body><p><![CDATA[<?page 5?>]]></p><p>b</p></body></html>", 63,
    "/body/DocFragment[5]/body/p[2]/text().1", 39, TextKind(), 45, "xpointers: nor is what is in a CDATA section")
in end

(* The same of a tag crengine reads otherwise than it is written (ReadIdent, lvxml.cpp, ends a name at no tab), and of a CDATA section
   xhtml_parse ends elsewhere *)
fn check_malformed_tags (): void = let
  val () = check_in("<html><body><div><div\tclass=\"a\">one</div><div>two</div></div><div>three</div></body></html>", 91,
    "/body/DocFragment[5]/body/div[2]/text().1", 41, NoPlaceKind(), 0, "xpointers: a chapter with a tab after an element's name is no place, since crengine skips that tag")
  val () = check_in("<html><body><div><div class\t=\"a\">one</div><div>two</div></div><div>three</div></body></html>", 92,
    "/body/DocFragment[5]/body/div[2]/text().1", 41, NoPlaceKind(), 0, "xpointers: nor is one with a tab after an attribute's name")
  val () = check_in("<html><body><div><div>one</div\t><div>two</div></div><div>three</div></body></html>", 82,
    "/body/DocFragment[5]/body/div[2]/text().1", 41, NoPlaceKind(), 0, "xpointers: nor is one with a tab in a closing tag")
  val () = check_in("<html><body><div><div 5>one</div><div>two</div></div><div>three</div></body></html>", 83,
    "/body/DocFragment[5]/body/div[2]/text().1", 41, NoPlaceKind(), 0, "xpointers: nor is one with a tag that is not attributes")
  val () = check_in("<html><body><div><div hidden>one</div><div>two</div></div><div>three</div></body></html>", 88,
    "/body/DocFragment[5]/body/div[2]/text().1", 41, NoPlaceKind(), 0, "xpointers: nor is one with an attribute with no value, which Quire does not see")
  val () = check_in("<html><body><div><div _a=\"b\">one</div><div>two</div></div><div>three</div></body></html>", 88,
    "/body/DocFragment[5]/body/div[2]/text().1", 41, NoPlaceKind(), 0, "xpointers: nor is one with an attribute whose name crengine does not read")
  val () = check_in("<html><body><div><div\n class=\"a\"\t\tepub:type='b' >one</div ><div>two</div></div><div>three</div></body></html>", 109,
    "/body/DocFragment[5]/body/div[2]/text().1", 41, TextKind(), 85, "xpointers: line ends, a tab between attributes and a prefix are read")
  val () = check_in("<html><body><div><div><![CDATA[x<y]]>q</div><div>s</div>></div><div>two</div></body></html>", 91,
    "/body/DocFragment[5]/body/div/div[2]/text().1", 45, NoPlaceKind(), 0, "xpointers: nor is one with a CDATA section that has an open bracket")
  val () = check_in("<html><body><p><![CDATA[x>y]]>a</p><p>b</p></body></html>", 57,
    "/body/DocFragment[5]/body/p[2]/text().1", 39, TextKind(), 39, "xpointers: a closing bracket in a CDATA section changes no element after it")
in end

(* crengine makes the names of a book's tags and attributes lower case (m_citags of LVHTMLParser, lvxml.cpp) *)
fn check_upper_case (): void = let
  val () = check_in("<html><body><p>a <span STYLE=\"float:left\">x</span> b<i>c</i>end</p></body></html>", 81,
    "/body/DocFragment[5]/body/p/text()[2].1", 39, NoPlaceKind(), 0, "xpointers: a text past an element a STYLE floats is no place")
  val () = check_in("<html><body><p Style=\"white-space:pre\">a <b>x</b> b<i>c</i>end</p></body></html>", 80,
    "/body/DocFragment[5]/body/p/text().1", 36, NoPlaceKind(), 0, "xpointers: nor is one of an element whose Style names white-space")
  val () = check_in("<html><body><p>a <img ALIGN=\"left\"/> b<i>c</i>end</p></body></html>", 67,
    "/body/DocFragment[5]/body/p/text()[2].1", 39, NoPlaceKind(), 0, "xpointers: nor is one past an image with an ALIGN to a side")
  val () = check_in("<html><body><p>a <span HIDDEN=\"\">x</span> b<i>c</i>end</p></body></html>", 72,
    "/body/DocFragment[5]/body/p/text()[2].1", 39, NoPlaceKind(), 0, "xpointers: nor is one past an element with HIDDEN")
  val () = check_in("<html><body><p>a <span epub:TYPE=\"pagebreak\">x</span> b<i>c</i>end</p></body></html>", 84,
    "/body/DocFragment[5]/body/p/text()[2].1", 39, NoPlaceKind(), 0, "xpointers: nor is one past a page break whose TYPE says so")
  val () = check_in("<html><body><p>a <span CLASS=\"x\">x</span> b<i>c</i>end</p></body></html>", 72,
    "/body/DocFragment[5]/body/p/text()[2].1", 39, TextKind(), 42, "xpointers: another attribute in upper case changes no count")
  val () = check_in("<html><body><p>a <B>x</B> b<i>c</i>end</p></body></html>", 56,
    "/body/DocFragment[5]/body/p/text()[2].1", 39, NoPlaceKind(), 0, "xpointers: an element with an upper case letter is not known, so a later text beside it is no place")
  val () = check_in("<html><body><p>a <B>x</B> b<i>c</i>end</p></body></html>", 56,
    "/body/DocFragment[5]/body/p.2", 29, NoPlaceKind(), 0, "xpointers: nor is a later child")
  val () = check_in("<html><body><P>a</P><p>b</p><p>c</p></body></html>", 50,
    "/body/DocFragment[5]/body/p[2]/text().1", 39, NoPlaceKind(), 0, "xpointers: nor is an element after one of its name in upper case, which crengine counts")
  val () = check_in("<html><body><P>a</P><p>b</p></body></html>", 42,
    "/body/DocFragment[5]/body/p/text().1", 36, NoPlaceKind(), 0, "xpointers: nor is that one itself")
  val () = check_in("<html><body><DIV>a</DIV><p>b</p><p>c</p></body></html>", 54,
    "/body/DocFragment[5]/body/p[2]/text().1", 39, TextKind(), 36, "xpointers: one of another name changes no count")
in end

(* A chapter's soft hyphens, written as they are and as a reference: KOReader's text has none (keyword cfi-import, #1487) *)
fn check_soft_hyphens (): void = let
  val doc = $A.alloc<byte>(4096)
  val () = !_doc_len := 0
  val () = emit_text(doc, "<html><body><p>", 15, 0)
  val start = !_doc_len
  val () = emit_text(doc, "co", 2, 0)
  val () = emit(doc, 194)
  val () = emit(doc, 173)
  val () = emit_text(doc, "op&#173;er", 10, 0)
  val stop = !_doc_len
  val () = emit_text(doc, "&#32;x</p></body></html>", 24, 0)
  val @(doc_frozen, data) = $A.freeze<byte>(doc)
  val nodes = xhtml_parse(data, 4096)
  val () = check_quote(data, nodes, start, "cooper", 6, TextKind(), stop, "quotes: soft hyphens are passed")
  val () = check_quote_range(data, nodes, start, start + 4, "co", 2, TextKind(), start + 2, "quotes: a soft hyphen before the second end is no other text")
  val () = check_quote_range(data, nodes, start, start + 12, "coop", 4, TextKind(), start + 6, "quotes: a soft hyphen written as a reference before the second end is none either")
  val () = check_quote_range(data, nodes, start, stop + 5, "cooper", 6, TextKind(), stop, "quotes: nor is white space written as a reference")
  val () = $X.free_nodes(nodes)
  val () = $A.drop<byte>(doc_frozen, data)
  val () = $A.free<byte>($A.thaw<byte>(doc_frozen))
in end

(* A pre's texts as crengine keeps them (keyword cfi-import, #1487): the line end right after its tag is dropped, a tab is spaces to
   the next multiple of 8 columns, a line starts in column 1 and a carriage return before a line feed is none. The first pre is a
   line feed, a tab, "ab", a tab, "c", a line feed, a tab and "d": 7 spaces, "ab", 6 spaces, "c", a line feed, 7 spaces and "d" *)
fn check_pre_texts (): void = let
  val doc = $A.alloc<byte>(4096)
  val () = !_doc_len := 0
  val () = emit_text(doc, "<html><body><pre>\n", 18, 0)
  val tabbed = !_doc_len
  val () = emit(doc, 9)
  val () = emit_text(doc, "ab", 2, 0)
  val () = emit(doc, 9)
  val () = emit_text(doc, "c\n", 2, 0)
  val () = emit(doc, 9)
  val () = emit_text(doc, "d</pre><pre>", 12, 0)
  val () = emit(doc, 13)
  val () = emit_text(doc, "\na", 2, 0)
  val () = emit(doc, 13)
  val () = emit_text(doc, "\n", 1, 0)
  val returned = !_doc_len
  val () = emit_text(doc, "b</pre><pre><b>\n", 16, 0)
  val inner = !_doc_len
  val () = emit_text(doc, "x</b>\n", 6, 0)
  val later = !_doc_len
  val () = emit_text(doc, "y</pre><pre>&#10;", 17, 0)
  val referred = !_doc_len
  val () = emit_text(doc, "z</pre></body></html>", 21, 0)
  val @(doc_frozen, data) = $A.freeze<byte>(doc)
  val nodes = xhtml_parse(data, 4096)
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/pre/text().0", 38, TextKind(), tabbed, "xpointers: the line feed right after a pre's tag is dropped")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/pre.0", 31, TextKind(), tabbed, "xpointers: a pre's first child starts after that line feed")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/pre/text().7", 38, TextKind(), tabbed + 1, "xpointers: a tab where a line starts is 7 spaces")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/pre/text().15", 39, TextKind(), tabbed + 4, "xpointers: a tab is spaces to the next multiple of 8 columns")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/pre/text().24", 39, TextKind(), tabbed + 7, "xpointers: a line end starts the columns again")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/pre/text().26", 39, NoPlaceKind(), 0, "xpointers: past the end of a text with tabs")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/pre[2]/text().2", 41, TextKind(), returned, "xpointers: a carriage return and a line feed are one character, and none right after a pre's tag")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/pre[3]/b/text().1", 43, TextKind(), inner, "xpointers: the line feed of an element inside a pre counts")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/pre[3]/text().1", 41, TextKind(), later, "xpointers: so does the line feed of a pre's later text")
  val () = check_pointer(data, nodes, "/body/DocFragment[5]/body/pre[4]/text().0", 41, TextKind(), referred, "xpointers: a line feed written as a reference is dropped too")
  val () = $X.free_nodes(nodes)
  val () = $A.drop<byte>(doc_frozen, data)
  val () = $A.free<byte>($A.thaw<byte>(doc_frozen))
in end

(* target[at, at + count) := value *)
fun fill_same {l:agz}{n:pos}{at,count:nat | at + count <= n}{value:nat | value < 256}{i:nat | i <= count} .<count - i>.
  (target: !$A.arr(byte, l, n), at: int at, count: int count, value: int value, i: int i): void =
  if i >= count then ()
  else let
    val () = $A.write_byte(target, at + i, value)
  in fill_same(target, at, count, value, i + 1) end

(* target[at, at + m) := text *)
fun fill_text_at {l:agz}{n:pos}{at,m:nat | at + m <= n}{i:nat | i <= m} .<m - i>.
  (target: !$A.arr(byte, l, n), at: int at, text: string m, m: int m, i: int i): void =
  if i >= m then ()
  else let
    val () = $A.write_byte(target, at + i, $AR.byte_of_char(string_get_at(text, i)))
  in fill_text_at(target, at, text, m, i + 1) end

(* Texts of over 8192 characters, which crengine cuts into several (TEXT_SPLIT_SIZE; keyword cfi-import, #1487): a paragraph of 8000
   letters a from 15, a space and 400 letters b from 8016, cut after the space; one of 8193 letters c from 8423, cut at 8192 *)
fn check_long_texts (): void = let
  val doc = $A.alloc<byte>(16640)
  val () = fill_text_at(doc, 0, "<html><body><p>", 15, 0)
  val () = fill_same(doc, 15, 8000, 97, 0)
  val () = fill_same(doc, 8015, 1, 32, 0)
  val () = fill_same(doc, 8016, 400, 98, 0)
  val () = fill_text_at(doc, 8416, "</p><p>", 7, 0)
  val () = fill_same(doc, 8423, 8193, 99, 0)
  val () = fill_text_at(doc, 16616, "</p></body></html>", 18, 0)
  val @(doc_frozen, data) = $A.freeze<byte>(doc)
  val nodes = xhtml_parse(data, 16640)
  val () = check_pointer_of(data, 16640, nodes, "/body/DocFragment[5]/body/p/text().5", 36, TextKind(), 20, "xpointers: the first of a long text's pieces")
  val () = check_pointer_of(data, 16640, nodes, "/body/DocFragment[5]/body/p/text()[2].3", 39, TextKind(), 8019, "xpointers: a long text goes on in a second one after its last space")
  val () = check_pointer_of(data, 16640, nodes, "/body/DocFragment[5]/body/p.1", 29, TextKind(), 8016, "xpointers: the second piece of a long text is a child")
  val () = check_pointer_of(data, 16640, nodes, "/body/DocFragment[5]/body/p/text().8002", 39, NoPlaceKind(), 0, "xpointers: past the end of a long text's first piece")
  val () = check_pointer_of(data, 16640, nodes, "/body/DocFragment[5]/body/p/text()[3].0", 39, NoPlaceKind(), 0, "xpointers: a piece a long text has not")
  val () = check_pointer_of(data, 16640, nodes, "/body/DocFragment[5]/body/p[2]/text()[2].1", 42, TextKind(), 16616, "xpointers: a long text with no space is cut at 8192 characters")
  val () = $X.free_nodes(nodes)
  val () = $A.drop<byte>(doc_frozen, data)
  val () = $A.free<byte>($A.thaw<byte>(doc_frozen))
in end

(* ---------------- checking a log against a chapter ---------------- *)

fn log_get {l:agz} (log: !$A.arr(byte, l, 32768), at: Int): [v:nat | v < 256] int v =
  if at < 0 then 0 else if at >= 32768 then 0 else $AR.low_byte(byte2int0($A.get<byte>(log, at)))

(* whether buf[0, length) is log[from, from + length) *)
fun same_as_log {lb:agz}{ll:agz}{n:nat}{i:nat | i <= n} .<n - i>.
  (buf: !$A.arr(byte, lb, 256), log: !$A.arr(byte, ll, 32768), from: Int, n: int n, i: int i): bool =
  if i >= n then true
  else if i >= 256 then false
  else if byte2int0($A.get<byte>(buf, i)) = log_get(log, from + i) then same_as_log(buf, log, from, n, i + 1)
  else false

fun log_into {lb:agz}{ll:agz}{n:nat}{i:nat | i <= n} .<n - i>.
  (buf: !$A.arr(byte, lb, 256), log: !$A.arr(byte, ll, 32768), from: Int, n: int n, i: int i): void =
  if i >= n then ()
  else if i >= 256 then ()
  else let
    val () = $A.write_byte(buf, i, log_get(log, from + i))
  in log_into(buf, log, from, n, i + 1) end

(* One entry of the log, in the chapter parsed as nodes *)
fn check_entry {l:agz}{n:pos}{size:nat}{ll:agz}
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), log: !$A.arr(byte, ll, 32768), at: Int, seed: Int): void = let
  val kind = log_get(log, at)
  val position = log_get(log, at + 1) * 256 + log_get(log, at + 2)
  val length = log_get(log, at + 3)
  val made = $A.alloc<byte>(256)
  val @(produced_kind, produced) = written_parts(cfi_of(data, nodes, position, made, 256))
  val steps = $A.alloc<byte>(256)
  val () = log_into(steps, log, at + 4, length, 0)
  val same = same_as_log(made, log, at + 4, length, 0)
  val () = (if kind = 9 then expect(is_nowhere(produced_kind), "outside: no steps for a position in a tag or a comment")
    else if kind = 1 then expect(is_written(produced_kind) && produced = length && same, "an element's steps")
    else expect(is_written(produced_kind) && produced = length && same, "a text position's steps"))
  val @(steps_frozen, steps_bytes) = $A.freeze<byte>(steps)
  val @(found_kind, found_position) = place_parts(cfi_resolve(data, nodes, steps_bytes, length, 0))
  val () = (if kind = 1 then (expect(is_element(found_kind), "an element's steps resolve to an element"); expect(found_position = position, "an element's steps resolve to the element")) else ())
  val () = (if kind = 2 then (expect(is_text(found_kind), "a text position's steps resolve to text"); expect(found_position = position, "a text position's steps resolve to it")) else ())
  val () = (if kind = 3 then expect(is_text(found_kind), "a text position after a comment resolves to text") else ())
  (* and the position found has the same steps *)
  val again = $A.alloc<byte>(256)
  val found_nat = (if found_position >= 0 then found_position else 0): Nat
  val @(again_kind, again_length) = written_parts(cfi_of(data, nodes, found_nat, again, 256))
  val () = (if kind = 3 then (if is_text(found_kind) then expect(is_written(again_kind) && again_length = length, "the position found after a comment has the same steps") else ()) else ())
  val again_same = same_as_log(again, log, at + 4, length, 0)
  val () = (if kind = 3 then (if is_text(found_kind) then expect(again_same, "the position found after a comment has the same steps (bytes)") else ()) else ())
  val () = $A.drop<byte>(steps_frozen, steps_bytes)
  val () = $A.free<byte>($A.thaw<byte>(steps_frozen))
  val () = $A.free<byte>(again)
  val () = $A.free<byte>(made)
  val () = (if kind = 1 then !_elements_checked := !_elements_checked + 1
    else if kind = 2 then !_text_checked := !_text_checked + 1
    else if kind = 3 then !_after_comment_checked := !_after_comment_checked + 1
    else !_outside_checked := !_outside_checked + 1)
in end

fun check_log {l:agz}{n:pos}{size:nat}{ll:agz}{fuel:nat} .<fuel>.
  (data: !$A.borrow(byte, l, n), nodes: !$X.xml_node_list(n, size), log: !$A.arr(byte, ll, 32768), at: Int, stop: Int, seed: Int, fuel: int fuel): void =
  if fuel <= 0 then ()
  else if at + 4 > stop then ()
  else let
    val () = check_entry(data, nodes, log, at, seed)
  in check_log(data, nodes, log, at + 4 + log_get(log, at + 3), stop, seed, fuel - 1) end

(* The chapter made with seed, every position the generator recorded checked *)
fn check_generated (seed: [s:nat | s < 65536] int s): void = let
  val doc = $A.alloc<byte>(4096)
  val log = $A.alloc<byte>(32768)
  val path = $A.alloc<byte>(512)
  val () = !_doc_len := 0
  val () = !_log_len := 0
  val () = !_path_len := 0
  val () = !_ids := 0
  val () = !_random := seed
  val () = emit_text(doc, "<?xml version=\"1.0\"?>\n<!DOCTYPE html>\n<", 39, 0)
  val html_at = !_doc_len
  val () = emit_text(doc, "html>", 5, 0)
  val () = log_element(log, path, html_at)
  val () = gen_children(doc, log, path, 3, 12, 0, 0, false)
  val () = emit_text(doc, "</html>", 7, 0)
  val @(doc_frozen, data) = $A.freeze<byte>(doc)
  val nodes = xhtml_parse(data, 4096)
  val () = check_log(data, nodes, log, 0, !_log_len, seed, 4000)
  val () = $X.free_nodes(nodes)
  val () = $A.drop<byte>(doc_frozen, data)
  val () = $A.free<byte>($A.thaw<byte>(doc_frozen))
  val () = $A.free<byte>(log)
  val () = $A.free<byte>(path)
in end

fun check_seeds {from:nat | from <= 400} .<400 - from>. (from: int from): void =
  if from >= 400 then ()
  else let
    val () = check_generated(from)
  in check_seeds(from + 1) end

implement main0 () = let
  val () = check_spec()
  val () = check_epubjs()
  val () = check_koreader()
  val () = check_pointers()
  val () = check_all_names()
  val () = check_all_hidden()
  val () = check_beside_hidden()
  val () = check_children()
  val () = check_parents()
  val () = check_child_names()
  val () = check_tables()
  val () = check_foreign()
  val () = check_floats()
  val () = check_other_counts()
  val () = check_instructions()
  val () = check_white_space_styles()
  val () = check_plain_paragraphs()
  val () = check_styled_root()
  val () = check_malformed_instructions()
  val () = check_malformed_tags()
  val () = check_upper_case()
  val () = check_soft_hyphens()
  val () = check_pre_texts()
  val () = check_long_texts()
  val () = check_astral()
  val () = check_escapes()
  val () = check_seeds(1)
  val () = println! ("generated chapters: seeds 1 to 399; positions checked: ", !_elements_checked, " elements, ", !_text_checked, " in text, ", !_after_comment_checked, " in text after a comment, ", !_outside_checked, " outside")
  val () = if !_failures > 0 then println! ("failures: ", !_failures) else println! ("all ok")
in () end
