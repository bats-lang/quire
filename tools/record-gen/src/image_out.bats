(* image_out -- the text of src/<name>image.bats: a stored record as values, what differs between two, and a record patched with it (keyword: record generator) *)

#include "share/atspre_staload.hats"

#use builder as B

staload "text.sats"
staload "tables.sats"
staload "record_out.sats"

(* The text of src/<name>image.bats for the kind (record generator) *)
#pub fun image_text (r: !$B.sized_rope, t: !table): void

(* The ways of an item of a field: what is written for it, for which fields (record generator) *)
#define ITEM_QUANT 1
#define ITEM_TYPE 2
#define ITEM_IMAGE 3
#define ITEM_FIRST 4
#define ITEM_SECOND 5
#define ITEM_FIELD 6
#define ITEM_NUMBERS 7
#define ITEM_FREE_LINE 8
#define ITEM_COPY_LINE 9
#define ITEM_COPY_ARG 10
#define ITEM_NUMBER_VALUE 11
#define ITEM_OF_LINE 12
#define ITEM_OF_ARG 13
#define ITEM_BACK_LINE 14
#define ITEM_BACK_ARG 15
#define ITEM_FREE_FIELD_LINE 16
#define ITEM_CHOSEN_ARG 17
#define ITEM_STRING_DECL 18
#define ITEM_STRING_LOC 19
#define ITEM_STRING_PARAM 20
#define ITEM_MAKE_LINE 21

(* Whether the way writes the field: some ways only numbers, some only strings (record generator) *)
fn _chosen (way: int, is_int: bool): bool =
  if way = ITEM_NUMBERS then is_int
  else if way = ITEM_NUMBER_VALUE then is_int
  else if way = ITEM_STRING_DECL then ~is_int
  else if way = ITEM_STRING_LOC then ~is_int
  else if way = ITEM_STRING_PARAM then ~is_int
  else if way = ITEM_MAKE_LINE then ~is_int
  else true

fn _named {sn:nat} (r: !$B.sized_rope, before: string sn, name: !text): void = let
  val () = put(r, before)
in put_text(r, name) end

fn _item (r: !$B.sized_rope, name: !text, is_int: bool, way: int): void =
  if way = ITEM_QUANT then let
    val () = _named(r, "{", name)
  in put(r, choose(is_int, ":int}", ":bytes}")) end
  else if way = ITEM_TYPE then let
    val () = _named(r, choose(is_int, "int32v(", "bstr("), name)
  in put(r, ")") end
  else if way = ITEM_IMAGE then _named(r, "image_", name)
  else if way = ITEM_FIRST then _named(r, "first_", name)
  else if way = ITEM_SECOND then _named(r, "second_", name)
  else if way = ITEM_FIELD then _named(r, "field_", name)
  else if way = ITEM_NUMBERS then let
    val () = put_text(r, name)
  in put(r, " = Int") end
  else if way = ITEM_FREE_LINE then let
    val () = _named(r, choose(is_int, "      val () = int32_free(image_", "      val () = bstr_free(image_"), name)
  in put(r, ")\n") end
  else if way = ITEM_COPY_LINE then let
    val () = _named(r, "      val copy_", name)
    val () = _named(r, choose(is_int, " = int32_copy(image_", " = bstr_copy(image_"), name)
  in put(r, ")\n") end
  else if way = ITEM_COPY_ARG then _named(r, "copy_", name)
  else if way = ITEM_NUMBER_VALUE then let
    val () = _named(r, "", name)
  in _named(r, " = int32_value(image_", name) end
  else if way = ITEM_OF_LINE then let
    val () = (if is_int then _named(r, "      val number_", name) else _named(r, "      val text_", name))
    val () = _named(r, choose(is_int, " = int32_copy(field_", " = bstr_of_blist(field_"), name)
  in put(r, ")\n") end
  else if way = ITEM_OF_ARG then _named(r, choose(is_int, "number_", "text_"), name)
  else if way = ITEM_BACK_LINE then let
    val () = (if is_int then _named(r, "      val number_", name) else _named(r, "      val list_", name))
    val () = _named(r, choose(is_int, " = int32_copy(image_", " = blist_of_bstr(image_"), name)
  in put(r, ")\n") end
  else if way = ITEM_BACK_ARG then _named(r, choose(is_int, "number_", "list_"), name)
  else if way = ITEM_FREE_FIELD_LINE then let
    val () = _named(r, choose(is_int, "      val () = int32_free(field_", "      val () = blist_free(field_"), name)
  in put(r, ")\n") end
  else if way = ITEM_CHOSEN_ARG then _named(r, "chosen_", name)
  else if way = ITEM_STRING_DECL then let
    val () = _named(r, "", name)
    val () = _named(r, ": $A.arr(byte, ", name)
    val () = _named(r, "_loc, ", name)
    val () = _named(r, "_len + 1), ", name)
  in _named(r, "_len: int ", name) end
  else if way = ITEM_STRING_LOC then _named(r, "", name)
  else if way = ITEM_STRING_PARAM then let
    val () = _named(r, "", name)
  in _named(r, ", ", name) end
  else ()

(* A way's closing words after the name, where the item ends with one (record generator) *)
fn _item_end (r: !$B.sized_rope, way: int): void =
  if way = ITEM_NUMBER_VALUE then put(r, ")")
  else if way = ITEM_STRING_LOC then put(r, "_loc")
  else if way = ITEM_STRING_PARAM then put(r, "_len")
  else if way = ITEM_STRING_DECL then put(r, "_len")
  else ()

fun _field_items {k:nat}{sn:nat} .<k>. (r: !$B.sized_rope, fs: !fields(k), way: int, sep: string sn, first: bool): bool =
  case+ fs of
  | Fnil() => first
  | Fcons(name, is_int, _, rest) =>
    if _chosen(way, is_int) then let
      val () = (if first then () else put(r, sep))
      val () = _item(r, name, is_int, way)
      val () = _item_end(r, way)
    in _field_items(r, rest, way, sep, false) end
    else _field_items(r, rest, way, sep, first)

fun _group_items {k:nat}{sn:nat} .<k>. (r: !$B.sized_rope, gs: !groups(k), way: int, sep: string sn, first: bool): void =
  case+ gs of
  | Gnil() => ()
  | Gcons(_, _, fs, rest) => _group_items(r, rest, way, sep, _field_items(r, fs, way, sep, first))

(* Each field the way says, with sep between (record generator) *)
fn items {k:nat}{sn:nat} (r: !$B.sized_rope, gs: !groups(k), way: int, sep: string sn): void =
  _group_items(r, gs, way, sep, true)

(* The bit of the group at position (record generator) *)
fun _bit {i:nat} .<i>. (i: int i): [v:pos] int v =
  if i <= 0 then 1 else 2 * _bit(i - 1)

(* The bit of the group of each field, before the first group and after the groups before it (record generator) *)
fn _put_bit {i:nat} (r: !$B.sized_rope, i: int i): void = put_nat(r, _bit(i))

(* The group functions: a bit for each group (record generator) *)
fun _group_bits {k:nat}{i:nat} .<k>. (r: !$B.sized_rope, nm: !names, gs: !groups(k), i: int i): void =
  case+ gs of
  | Gnil() => ()
  | Gcons(tag, _, _, rest) => let
      val () = _named(r, "(* the bit of the group ", tag)
      val () = marks(r, nm, " in a mask of groups (keyword: @A@) *)\n#pub fn @p@_group_")
      val () = put_lower(r, tag)
      val () = marks(r, nm, " (): int\n\nimplement @p@_group_")
      val () = put_lower(r, tag)
      val () = put(r, " () = ")
      val () = _put_bit(r, i)
      val () = put(r, "\n\n")
    in _group_bits(r, nm, rest, i + 1) end

(* The numbers merged: each number of its group's bit (record generator) *)
fun _merge_fields {k:nat}{v:nat} .<k>. (r: !$B.sized_rope, fs: !fields(k), bit: int v, first: bool): bool =
  case+ fs of
  | Fnil() => first
  | Fcons(name, is_int, _, rest) =>
    if is_int then let
      val () = (if first then () else put(r, ", "))
      val () = _named(r, "", name)
      val () = put(r, " = (if $AR.band_int_int(keep_mask, ")
      val () = put_nat(r, bit)
      val () = _named(r, ") <> 0 then kept.", name)
      val () = _named(r, " else other.", name)
      val () = put(r, ")")
    in _merge_fields(r, rest, bit, false) end
    else _merge_fields(r, rest, bit, first)

fun _merge_groups {k:nat}{i:nat} .<k>. (r: !$B.sized_rope, gs: !groups(k), i: int i, first: bool): void =
  case+ gs of
  | Gnil() => ()
  | Gcons(_, _, fs, rest) => _merge_groups(r, rest, i + 1, _merge_fields(r, fs, _bit(i), first))

(* Whether the fields of a group differ in two images, each field a test (record generator) *)
fun _differs {k:nat} .<k>. (r: !$B.sized_rope, fs: !fields(k), first: bool): void =
  case+ fs of
  | Fnil() => ()
  | Fcons(name, is_int, _, rest) => let
      val () = (if first then () else put(r, " || "))
      val () = (if is_int then let
          val () = _named(r, "(int32_value(first_", name)
          val () = _named(r, ") <> int32_value(second_", name)
        in put(r, "))") end
        else let
          val () = _named(r, "(~bstr_equal(first_", name)
          val () = _named(r, ", second_", name)
        in put(r, "))") end)
    in _differs(r, rest, false) end

fun _differs_groups {k:nat}{i:nat} .<k>. (r: !$B.sized_rope, gs: !groups(k), i: int i): void =
  case+ gs of
  | Gnil() => ()
  | Gcons(tag, _, fs, rest) => let
      val () = put(r, "         val differs_")
      val () = put_lower(r, tag)
      val () = put(r, " = (if ")
      val () = _differs(r, fs, true)
      val () = put(r, " then ")
      val () = _put_bit(r, i)
      val () = put(r, " else 0): int\n")
    in _differs_groups(r, rest, i + 1) end

fun _sum_opens {k:nat} .<k>. (r: !$B.sized_rope, gs: !groups(k)): void =
  case+ gs of
  | Gnil() => ()
  | Gcons(_, _, _, rest) => let
      val () = put(r, "$AR.add_int_int(")
    in _sum_opens(r, rest) end

fun _sum_terms {k:nat} .<k>. (r: !$B.sized_rope, gs: !groups(k)): void =
  case+ gs of
  | Gnil() => ()
  | Gcons(tag, _, _, rest) => let
      val () = put(r, ", differs_")
      val () = put_lower(r, tag)
      val () = put(r, ")")
    in _sum_terms(r, rest) end

(* The record patched: whether each group is taken, then each field chosen (record generator) *)
fun _takes {k:nat}{i:nat} .<k>. (r: !$B.sized_rope, gs: !groups(k), i: int i): void =
  case+ gs of
  | Gnil() => ()
  | Gcons(tag, _, _, rest) => let
      val () = put(r, "            val take_")
      val () = put_lower(r, tag)
      val () = put(r, " = $AR.band_int_int(mask, ")
      val () = _put_bit(r, i)
      val () = put(r, ") <> 0\n")
    in _takes(r, rest, i + 1) end

fun _chosen_fields {k:nat} .<k>. (r: !$B.sized_rope, tag: !text, fs: !fields(k)): void =
  case+ fs of
  | Fnil() => ()
  | Fcons(name, is_int, _, rest) => let
      val () = _named(r, "            val chosen_", name)
      val () = put(r, choose(is_int, " = _pick_number(take_", " = _pick_text(take_"))
      val () = put_lower(r, tag)
      val () = _named(r, ", field_", name)
      val () = _named(r, ", image_", name)
      val () = put(r, ")\n")
    in _chosen_fields(r, tag, rest) end

fun _chosen_groups {k:nat} .<k>. (r: !$B.sized_rope, gs: !groups(k)): void =
  case+ gs of
  | Gnil() => ()
  | Gcons(tag, _, fs, rest) => let
      val () = _chosen_fields(r, tag, fs)
    in _chosen_groups(r, rest) end

(* The name of the j-th field of the sort (counted from 0); what is left of j when past the group's (record generator) *)
fun _nth_fields {k:nat} .<k>. (r: !$B.sized_rope, fs: !fields(k), want_int: bool, j: int): int =
  case+ fs of
  | Fnil() => j
  | Fcons(name, is_int, _, rest) =>
    if is_int = want_int then
      (if j = 0 then let val () = put_text(r, name) in ~1 end
       else _nth_fields(r, rest, want_int, j - 1))
    else _nth_fields(r, rest, want_int, j)

fun _nth {k:nat} .<k>. (r: !$B.sized_rope, gs: !groups(k), want_int: bool, j: int): void =
  case+ gs of
  | Gnil() => ()
  | Gcons(_, _, fs, rest) => let
      val left = _nth_fields(r, fs, want_int, j)
    in if left >= 0 then _nth(r, rest, want_int, left) else () end

fun _int_count {k:nat} .<k>. (fs: !fields(k)): [n:nat] int n =
  case+ fs of
  | Fnil() => 0
  | Fcons(_, is_int, _, rest) => if is_int then 1 + _int_count(rest) else _int_count(rest)

fun _ints {k:nat} .<k>. (gs: !groups(k)): [n:nat] int n =
  case+ gs of
  | Gnil() => 0
  | Gcons(_, _, fs, rest) => _int_count(fs) + _ints(rest)

(* The indent of the j-th case of the make: two spaces, and two more for each case before it (record generator) *)
fun _indent {j:nat} .<j>. (r: !$B.sized_rope, j: int j): void =
  if j <= 0 then put(r, "  ")
  else let
    val () = put(r, "  ")
  in _indent(r, j - 1) end

(* The numbers made before the j-th freed (record generator) *)
fun _free_numbers {k:nat}{j,i:nat | i <= j} .<j - i>. (r: !$B.sized_rope, gs: !groups(k), j: int j, i: int i): void =
  if i >= j then ()
  else let
    val () = _indent(r, j)
    val () = put(r, "    val () = int32_free(number_")
    val () = _nth(r, gs, true, i)
    val () = put(r, ")\n")
  in _free_numbers(r, gs, j, i + 1) end

fun _free_array_fields {k:nat}{j:nat} .<k>. (r: !$B.sized_rope, fs: !fields(k), j: int j): void =
  case+ fs of
  | Fnil() => ()
  | Fcons(name, is_int, _, rest) => let
      val () = (if is_int then () else let
          val () = _indent(r, j)
          val () = _named(r, "    val () = $A.free<byte>(", name)
        in put(r, ")\n") end)
    in _free_array_fields(r, rest, j) end

fun _free_arrays {k:nat}{j:nat} .<k>. (r: !$B.sized_rope, gs: !groups(k), j: int j): void =
  case+ gs of
  | Gnil() => ()
  | Gcons(_, _, fs, rest) => let
      val () = _free_array_fields(r, fs, j)
    in _free_arrays(r, rest, j) end

(* The strings of the make, each in the array it takes (record generator) *)
fun _make_text_fields {k:nat}{j:nat} .<k>. (r: !$B.sized_rope, fs: !fields(k), j: int j): void =
  case+ fs of
  | Fnil() => ()
  | Fcons(name, is_int, _, rest) => let
      val () = (if is_int then () else let
          val () = _indent(r, j)
          val () = _named(r, "  val text_", name)
          val () = _named(r, " = bstr_of_array(", name)
          val () = _named(r, ", ", name)
          val () = put(r, "_len)\n")
          val () = _indent(r, j)
          val () = _named(r, "  val () = $A.free<byte>(", name)
        in put(r, ")\n") end)
    in _make_text_fields(r, rest, j) end

fun _make_text_groups {k:nat}{j:nat} .<k>. (r: !$B.sized_rope, gs: !groups(k), j: int j): void =
  case+ gs of
  | Gnil() => ()
  | Gcons(_, _, fs, rest) => let
      val () = _make_text_fields(r, fs, j)
    in _make_text_groups(r, rest, j) end

(* The make: a case for each number, the strings made in the last (record generator) *)
fun _make_cases {k:nat}{j,n:nat | j <= n} .<n - j>. (r: !$B.sized_rope, nm: !names, gs: !groups(k), n: int n, j: int j): void =
  if j >= n then let
    val () = _indent(r, j)
    val () = put(r, "let\n")
    val () = _make_text_groups(r, gs, j)
    val () = _indent(r, j)
    val () = marks(r, nm, "in @C@Imaged(@C@Image(")
    val () = items(r, gs, ITEM_OF_ARG, ", ")
  in put(r, ")) end\n") end
  else let
    val () = _indent(r, j)
    val () = put(r, "case+ int32_make(numbers.")
    val () = _nth(r, gs, true, j)
    val () = put(r, ") of\n")
    val () = _indent(r, j)
    val () = put(r, "| ~I32_unrepresentable() => let\n")
    val () = _free_numbers(r, gs, j, 0)
    val () = _free_arrays(r, gs, j)
    val () = _indent(r, j)
    val () = marks(r, nm, "  in @C@NotImaged() end\n")
    val () = _indent(r, j)
    val () = put(r, "| ~I32_made(number_")
    val () = _nth(r, gs, true, j)
    val () = put(r, ") =>\n")
  in _make_cases(r, nm, gs, n, j + 1) end


fun _string_count {k:nat} .<k>. (fs: !fields(k)): [n:nat] int n =
  case+ fs of
  | Fnil() => 0
  | Fcons(_, is_int, _, rest) => if is_int then _string_count(rest) else 1 + _string_count(rest)

fun _strings {k:nat} .<k>. (gs: !groups(k)): [n:nat] int n =
  case+ gs of
  | Gnil() => 0
  | Gcons(_, _, fs, rest) => _string_count(fs) + _strings(rest)

(* A function for each string of an image: its length and a copy of its bytes (record generator) *)
fun _string_functions {k:nat}{j,n:nat | j <= n} .<n - j>. (r: !$B.sized_rope, nm: !names, gs: !groups(k), n: int n, j: int j): void =
  if j >= n then ()
  else let
    val () = marks(r, nm, "#pub fun @p@_image_")
    val () = _nth(r, gs, false, j)
    val () = line(r, nm, " {@p@_value:@p@x} (image: !@p@_image(@p@_value)): [text_loc:agz][text_len:nat | text_len < 256] @($A.arr(byte, text_loc, text_len + 1), int text_len)")
    val () = line(r, nm, "")
    val () = marks(r, nm, "implement @p@_image_")
    val () = _nth(r, gs, false, j)
    val () = line(r, nm, " {@p@_value} (image) =")
    val () = line(r, nm, "  case+ image of")
    val () = marks(r, nm, "  | @C@Image(")
    val () = items(r, gs, ITEM_IMAGE, ", ")
    val () = put(r, ") => array_of_bstr(image_")
    val () = _nth(r, gs, false, j)
    val () = put(r, ")\n\n")
  in _string_functions(r, nm, gs, n, j + 1) end

(* An image written as a record and read back, the same text for every kind but its names (record generator) *)
fn _image_roundtrip (r: !$B.sized_rope, t: !names): void = let
  val () = line(r, t, "(* An image written as a record and read back: an image of the very @p@. That the bytes read are those written is the checked part (a @p@ written is read back, whatever bytes they are); the image comes out of the record read, not out of the one written. (keyword: @A@) *)")
  val () = line(r, t, "#pub fun @p@_image_roundtrip {@p@_value:@p@x} (image: !@p@_image(@p@_value)): @p@_image(@p@_value)")
  val () = line(r, t, "")
  val () = line(r, t, "implement @p@_image_roundtrip {@p@_value} (image) = let")
  val () = line(r, t, "  val record = @p@_record_new(image)")
  val () = line(r, t, "  val (written | list) = @p@_record_write(record)")
  val () = line(r, t, "  val () = @p@_record_free(record)")
  val () = line(r, t, "  val (whole | byte_count) = blist_len(list)")
  val () = line(r, t, "  val (read_proof | read) = @p@_record_read(list)")
  val () = line(r, t, "  prval same = @p@_enc_dec(whole, written, read_proof)")
  val () = line(r, t, "  val checked = @p@_read_recast(same | read)")
  val () = line(r, t, "in")
  val () = line(r, t, "  case+ checked of")
  val () = line(r, t, "  | ~@QU@_ok(record_read) => let")
  val () = line(r, t, "      val back = @p@_record_image(record_read)")
  val () = line(r, t, "      val () = @p@_record_free(record_read)")
  val () = line(r, t, "    in back end")
  val () = line(r, t, "end")
  val () = line(r, t, "")
in () end

implement image_text (r, t) = let
  val nm = names_of(t)
  val () = (case+ t of
  | Table(_, _, _, _, marker, gs) => let
      val count = groups_count(gs)
      val () = line(r, nm, "(* @p@image -- a stored @p@ as values, indexed by the @p@ they hold: what differs between two, and a record patched with it. Generated by tools/record-gen from tools/record-gen/tables.json (keyword: @A@) *)")
      val () = line(r, nm, "")
      val () = line(r, nm, "#target wasm begin")
      val () = line(r, nm, "")
      val () = line(r, nm, "#include \"share/atspre_staload.hats\"")
      val () = line(r, nm, "")
      val () = line(r, nm, "#use array as A")
      val () = line(r, nm, "#use arith as AR")
      val () = line(r, nm, "")
      val () = line(r, nm, "staload \"bytes.sats\"")
      val () = line(r, nm, "staload \"fields.sats\"")
      val () = line(r, nm, "staload \"schema.sats\"")
      val () = line(r, nm, "staload \"record.sats\"")
      val () = line(r, nm, "staload \"bytesarr.sats\"")
      val () = line(r, nm, "staload \"@p@rec.sats\"")
      val () = line(r, nm, "")
      val () = line(r, nm, "(* A stored @p@ as values: each number as its four bytes, each string in an array that holds it. The index says which @p@ it is. (keyword: @A@) *)")
      val () = line(r, nm, "#pub datavtype @p@_image(@p@x) =")
      val () = put(r, "  | ")
      val () = items(r, gs, ITEM_QUANT, "")
      val () = marks(r, nm, "\n    @C@Image(@p@x_mk(")
      val () = field_list(r, gs, WAY_NAME, ", ")
      val () = put(r, ")) of (")
      val () = items(r, gs, ITEM_TYPE, ", ")
      val () = put(r, ")\n\n")
      val () = line(r, nm, "(* The image of a @p@, or none: a string too long for an array (keyword: @A@) *)")
      val () = line(r, nm, "#pub datavtype @p@_imaged(@p@x) =")
      val () = line(r, nm, "  | {@p@_value:@p@x} @C@Imaged(@p@_value) of @p@_image(@p@_value)")
      val () = line(r, nm, "  | {@p@_value:@p@x} @C@NotImaged(@p@_value) of ()")
      val () = line(r, nm, "")
      val () = line(r, nm, "(* The numbers of a stored @p@, by name (keyword: @A@) *)")
      val () = marks(r, nm, "#pub typedef @p@_numbers = @{")
      val () = items(r, gs, ITEM_NUMBERS, ", ")
      val () = put(r, "}\n\n")
      (* free and copy (record generator) *)
      val () = line(r, nm, "#pub fun @p@_image_free {@p@_value:@p@x} (image: @p@_image(@p@_value)): void")
      val () = line(r, nm, "")
      val () = line(r, nm, "implement @p@_image_free {@p@_value} (image) =")
      val () = line(r, nm, "  case+ image of")
      val () = marks(r, nm, "  | ~@C@Image(")
      val () = items(r, gs, ITEM_IMAGE, ", ")
      val () = put(r, ") => let\n")
      val () = items(r, gs, ITEM_FREE_LINE, "")
      val () = put(r, "    in () end\n\n")
      val () = line(r, nm, "#pub fun @p@_image_copy {@p@_value:@p@x} (image: !@p@_image(@p@_value)): @p@_image(@p@_value)")
      val () = line(r, nm, "")
      val () = line(r, nm, "implement @p@_image_copy {@p@_value} (image) =")
      val () = line(r, nm, "  case+ image of")
      val () = marks(r, nm, "  | @C@Image(")
      val () = items(r, gs, ITEM_IMAGE, ", ")
      val () = put(r, ") => let\n")
      val () = items(r, gs, ITEM_COPY_LINE, "")
      val () = marks(r, nm, "    in @C@Image(")
      val () = items(r, gs, ITEM_COPY_ARG, ", ")
      val () = put(r, ") end\n\n")
      (* the numbers and the strings (record generator) *)
      val () = line(r, nm, "(* The numbers of an image (keyword: @A@) *)")
      val () = line(r, nm, "#pub fun @p@_image_numbers {@p@_value:@p@x} (image: !@p@_image(@p@_value)): @p@_numbers")
      val () = line(r, nm, "")
      val () = line(r, nm, "implement @p@_image_numbers {@p@_value} (image) =")
      val () = line(r, nm, "  case+ image of")
      val () = marks(r, nm, "  | @C@Image(")
      val () = items(r, gs, ITEM_IMAGE, ", ")
      val () = put(r, ") => @{")
      val () = items(r, gs, ITEM_NUMBER_VALUE, ", ")
      val () = put(r, "}\n\n")
      val () = line(r, nm, "(* A string of an image: its length, and a copy of its bytes in an array one longer (keyword: @A@) *)")
      val () = _string_functions(r, nm, gs, _strings(gs), 0)
      (* the groups as bits (record generator) *)
      val () = _group_bits(r, nm, gs, 0)
      val () = line(r, nm, "(* every group (keyword: @A@) *)")
      val () = line(r, nm, "#pub fn @p@_group_all (): int")
      val () = line(r, nm, "")
      val () = marks(r, nm, "implement @p@_group_all () = ")
      val () = put_nat(r, _bit(count) - 1)
      val () = put(r, "\n\n")
      val () = line(r, nm, "(* The numbers of kept in the groups of keep_mask, and the others' of other (keyword: @A@) *)")
      val () = line(r, nm, "#pub fun @p@_numbers_merge (kept: @p@_numbers, other: @p@_numbers, keep_mask: int): @p@_numbers")
      val () = line(r, nm, "")
      val () = marks(r, nm, "implement @p@_numbers_merge (kept, other, keep_mask) = @{")
      val () = _merge_groups(r, gs, 0, true)
      val () = put(r, "}\n\n")
      (* what differs (record generator) *)
      val () = line(r, nm, "(* The groups whose fields differ in two images, as a mask (keyword: @A@) *)")
      val () = line(r, nm, "#pub fun @p@_image_diff {first_value,second_value:@p@x} (first: !@p@_image(first_value), second: !@p@_image(second_value)): int")
      val () = line(r, nm, "")
      val () = line(r, nm, "implement @p@_image_diff {first_value,second_value} (first, second) =")
      val () = line(r, nm, "  case+ first of")
      val () = marks(r, nm, "  | @C@Image(")
      val () = items(r, gs, ITEM_FIRST, ", ")
      val () = put(r, ") =>\n    (case+ second of\n")
      val () = marks(r, nm, "     | @C@Image(")
      val () = items(r, gs, ITEM_SECOND, ", ")
      val () = put(r, ") => let\n")
      val () = _differs_groups(r, gs, 0)
      val () = put(r, "       in ")
      val () = _sum_opens(r, gs)
      val () = put(r, "0")
      val () = _sum_terms(r, gs)
      val () = put(r, " end)\n\n")
      (* to and from a value (record generator) *)
      val () = line(r, nm, "(* The image of a @p@: the very @p@ (keyword: @A@) *)")
      val () = line(r, nm, "#pub fun @p@_image_of {@p@_value:@p@x} (@p@: !@p@v(@p@_value)): @p@_image(@p@_value)")
      val () = line(r, nm, "")
      val () = line(r, nm, "implement @p@_image_of {@p@_value} (@p@) =")
      val () = line(r, nm, "  case+ @p@ of")
      val () = marks(r, nm, "  | @C@V(")
      val () = items(r, gs, ITEM_FIELD, ", ")
      val () = put(r, ") => let\n")
      val () = items(r, gs, ITEM_OF_LINE, "")
      val () = marks(r, nm, "    in @C@Image(")
      val () = items(r, gs, ITEM_OF_ARG, ", ")
      val () = put(r, ") end\n\n")
      val () = line(r, nm, "(* The @p@ an image holds (keyword: @A@) *)")
      val () = line(r, nm, "#pub fun @p@_of_image {@p@_value:@p@x} (image: !@p@_image(@p@_value)): @p@v(@p@_value)")
      val () = line(r, nm, "")
      val () = line(r, nm, "implement @p@_of_image {@p@_value} (image) =")
      val () = line(r, nm, "  case+ image of")
      val () = marks(r, nm, "  | @C@Image(")
      val () = items(r, gs, ITEM_IMAGE, ", ")
      val () = put(r, ") => let\n")
      val () = items(r, gs, ITEM_BACK_LINE, "")
      val () = marks(r, nm, "    in @C@V(")
      val () = items(r, gs, ITEM_BACK_ARG, ", ")
      val () = put(r, ") end\n\n")
      (* the record (record generator) *)
      val () = (if text_len(marker) > 0 then let
          val () = put(r, "(* fixture: ")
          val () = put_text(r, marker)
        in put(r, " *)\n") end
        else ())
      val () = line(r, nm, "(* The image of a stored @p@, as read (keyword: @A@) *)")
      val () = line(r, nm, "#pub fun @p@_record_image {@p@_value:@p@x}{format_version,least_version:int}{kept_extras:extras} (record: !@p@record(@p@_value, format_version, least_version, kept_extras)): @p@_image(@p@_value)")
      val () = line(r, nm, "")
      val () = line(r, nm, "implement @p@_record_image {@p@_value}{format_version,least_version}{kept_extras} (record) =")
      val () = line(r, nm, "  case+ record of @C@Record(_, _, @p@, _) => @p@_image_of(@p@)")
      val () = line(r, nm, "")
      val () = line(r, nm, "(* A new record of an image: the format version this Quire writes, and no chunks kept. It holds the very @p@ the image does. (keyword: @A@) *)")
      val () = line(r, nm, "#pub fun @p@_record_new {@p@_value:@p@x} (image: !@p@_image(@p@_value)): @p@record(@p@_value, 1, 1, ex_nil())")
      val () = line(r, nm, "")
      val () = line(r, nm, "implement @p@_record_new {@p@_value} (image) = @C@Record(1, 1, @p@_of_image(image), EXV_nil())")
      val () = line(r, nm, "")
      val () = line(r, nm, "fn @p@_free_book {@p@_value:@p@x} (@p@: @p@v(@p@_value)): void =")
      val () = line(r, nm, "  case+ @p@ of")
      val () = marks(r, nm, "  | ~@C@V(")
      val () = items(r, gs, ITEM_FIELD, ", ")
      val () = put(r, ") => let\n")
      val () = items(r, gs, ITEM_FREE_FIELD_LINE, "")
      val () = put(r, "    in () end\n\n")
      val () = line(r, nm, "(* A record freed (keyword: @A@) *)")
      val () = line(r, nm, "#pub fun @p@_record_free {@p@_value:@p@x}{format_version,least_version:int}{kept_extras:extras} (record: @p@record(@p@_value, format_version, least_version, kept_extras)): void")
      val () = line(r, nm, "")
      val () = line(r, nm, "implement @p@_record_free {@p@_value}{format_version,least_version}{kept_extras} (record) =")
      val () = line(r, nm, "  case+ record of")
      val () = line(r, nm, "  | ~@C@Record(_, _, @p@, extras) => let")
      val () = line(r, nm, "      val () = @p@_free_book(@p@)")
      val () = line(r, nm, "    in extrasv_free(extras) end")
      val () = line(r, nm, "")
      (* the record patched (record generator) *)
      val () = line(r, nm, "(* The number of the record, or the image's (keyword: @A@) *)")
      val () = line(r, nm, "fn _pick_number {kept_number,other_number:int} (take: bool, kept: int32v(kept_number), other: !int32v(other_number)): [picked_number:int] int32v(picked_number) =")
      val () = line(r, nm, "  if take then let val () = int32_free(kept) in int32_copy(other) end else kept")
      val () = line(r, nm, "")
      val () = line(r, nm, "(* The bytes of the record, or those the image's array holds (keyword: @A@) *)")
      val () = line(r, nm, "fn _pick_text {kept_octets,other_octets:bytes}{kept_len:nat | kept_len < 256} (take: bool, kept: blist(kept_octets, kept_len), other: !bstr(other_octets)): [picked_octets:bytes][picked_len:nat | picked_len < 256] blist(picked_octets, picked_len) =")
      val () = line(r, nm, "  if take then let val () = blist_free(kept) in blist_of_bstr(other) end else kept")
      val () = line(r, nm, "")
      val () = line(r, nm, "(* The record with the groups in the mask taken from the image, and the others as they are (keyword: @A@) *)")
      val () = line(r, nm, "#pub fun @p@_record_patch {record_value,image_value:@p@x}{format_version,least_version:int}{kept_extras:extras} (record: @p@record(record_value, format_version, least_version, kept_extras), image: !@p@_image(image_value), mask: int)")
      val () = line(r, nm, "  : [patched_value:@p@x] @p@record(patched_value, format_version, least_version, kept_extras)")
      val () = line(r, nm, "")
      val () = line(r, nm, "implement @p@_record_patch {record_value,image_value}{format_version,least_version}{kept_extras} (record, image, mask) =")
      val () = line(r, nm, "  case+ record of")
      val () = line(r, nm, "  | ~@C@Record(format_version, least_version, @p@, extras) =>")
      val () = line(r, nm, "    (case+ @p@ of")
      val () = marks(r, nm, "     | ~@C@V(")
      val () = items(r, gs, ITEM_FIELD, ", ")
      val () = put(r, ") =>\n       (case+ image of\n")
      val () = marks(r, nm, "        | @C@Image(")
      val () = items(r, gs, ITEM_IMAGE, ", ")
      val () = put(r, ") => let\n")
      val () = _takes(r, gs, 0)
      val () = _chosen_groups(r, gs)
      val () = marks(r, nm, "          in @C@Record(format_version, least_version, @C@V(")
      val () = items(r, gs, ITEM_CHOSEN_ARG, ", ")
      val () = put(r, "), extras) end))\n\n")
      (* an image made of numbers and strings (record generator) *)
      val () = line(r, nm, "(* An image of numbers and strings (each in an array one longer than the string, which it takes), or none when a number is not one of 32 bits (keyword: @A@) *)")
      val () = marks(r, nm, "#pub fun @p@_image_make {")
      val () = items(r, gs, ITEM_STRING_LOC, ",")
      val () = put(r, ":agz}{")
      val () = field_list(r, gs, WAY_STRING_LEN, ",")
      val () = put(r, ":nat | ")
      val () = field_list(r, gs, WAY_STRING_BOUND, "; ")
      val () = marks(r, nm, "}\n  (numbers: @p@_numbers, ")
      val () = items(r, gs, ITEM_STRING_DECL, ", ")
      val () = marks(r, nm, "): [@p@_value:@p@x] @p@_imaged(@p@_value)\n\n")
      val () = marks(r, nm, "implement @p@_image_make (numbers, ")
      val () = items(r, gs, ITEM_STRING_PARAM, ", ")
      val () = put(r, ") = let\nin\n")
      val () = _make_cases(r, nm, gs, _ints(gs), 0)
      val () = put(r, "end\n\n")
    in () end): void
  val () = _image_roundtrip(r, nm)
  val () = line(r, nm, "end")
in names_free(nm) end
