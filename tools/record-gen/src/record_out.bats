(* record_out -- the text of src/<name>rec.bats: a kind's groups and fields, its proofs and its reads and writes (keyword: record generator) *)

#include "share/atspre_staload.hats"

#use arith as AR
#use builder as B

staload "text.sats"
staload "tables.sats"

(* The kind's name, kind number, result prefix and area keyword, apart from its groups (record generator) *)
#pub datavtype names =
  | {v:nat | v < 256} Names of (text, int v, text, text)

#pub fun names_of (t: !table): names

#pub fun names_free (t: names): void

(* The text of src/<name>rec.bats for the kind (record generator) *)
#pub fun record_text (r: !$B.sized_rope, t: !table): void

(* The line s with the kind's names put for its marks, and a newline: @p@ the name, @U@ it in upper case, @C@ it with
   a capital, @K@ the kind number, @QU@ the result prefix, @ql@ it in lower case, @A@ the area keyword (record generator) *)
#pub fun line {sn:nat} (r: !$B.sized_rope, t: !names, s: string sn): void

(* As line, with no newline (record generator) *)
#pub fun marks {sn:nat} (r: !$B.sized_rope, t: !names, s: string sn): void


(* How many groups, and how many fields in all (record generator) *)
#pub fun groups_count {k:nat} (gs: !groups(k)): int k

(* Each field the way says, those it names, with sep between (record generator) *)
#pub fun field_list {k:nat}{sn:nat} (r: !$B.sized_rope, gs: !groups(k), way: int, sep: string sn): void

(* The ways of field_list: the sort, the name, the numbers' names, the strings' names, the strings' lengths, the
   strings' bounds, the run-time type (record generator) *)
#pub macdef WAY_SORT = 1
#pub macdef WAY_NAME = 2
#pub macdef WAY_INT_NAME = 3
#pub macdef WAY_STRING_NAME = 4
#pub macdef WAY_STRING_LEN = 5
#pub macdef WAY_STRING_BOUND = 6
#pub macdef WAY_DECLARED = 7

fun _groups_count {k:nat} .<k>. (gs: !groups(k)): int k =
  case+ gs of
  | Gnil() => 0
  | Gcons(_, _, _, rest) => 1 + _groups_count(rest)

implement groups_count (gs) = _groups_count(gs)

implement names_of (t) =
  case+ t of
  | Table(name, kind, result, area, _, _) => Names(text_copy(name), kind, text_copy(result), text_copy(area))

implement names_free (t) =
  case+ t of
  | ~Names(name, _, result, area) => let
      val () = text_free(name)
      val () = text_free(result)
    in text_free(area) end

fn _mark {sn:nat}{i:nat | i < sn} (r: !$B.sized_rope, t: !names, s: string sn, n: int sn, i: int i): int =
  case+ t of
  | Names(name, kind, result, area) =>
    if i + 2 < n then let
      val c1 = string_get_at_gint(s, i + 1)
      val c2 = string_get_at_gint(s, i + 2)
    in
      if c2 = '@' then
        (if c1 = 'p' then let val () = put_text(r, name) in 3 end
         else if c1 = 'U' then let val () = put_upper(r, name) in 3 end
         else if c1 = 'C' then let val () = put_capital(r, name) in 3 end
         else if c1 = 'K' then let val () = put_nat(r, kind) in 3 end
         else if c1 = 'A' then let val () = put_text(r, area) in 3 end
         else 0)
      else if i + 3 < n then
        (if string_get_at_gint(s, i + 3) = '@' then
           (if c1 = 'Q' then (if c2 = 'U' then let val () = put_upper(r, result) in 4 end else 0)
            else if c1 = 'q' then (if c2 = 'l' then let val () = put_lower(r, result) in 4 end else 0)
            else 0)
         else 0)
      else 0
    end
    else 0

fun _line {sn:nat}{i:nat | i <= sn} .<sn - i>. (r: !$B.sized_rope, t: !names, s: string sn, n: int sn, i: int i): void =
  if i >= n then ()
  else let
    val c = string_get_at_gint(s, i)
    val taken = (if c = '@' then _mark(r, t, s, n, i) else 0): int
  in
    if taken = 3 then (if i + 3 <= n then _line(r, t, s, n, i + 3) else ())
    else if taken = 4 then (if i + 4 <= n then _line(r, t, s, n, i + 4) else ())
    else let
      val () = $B.sized_rope_put(r, $AR.byte_of_char(c))
    in _line(r, t, s, n, i + 1) end
  end

implement marks (r, t, s) = _line(r, t, s, g1u2i(string1_length(s)), 0)

implement line (r, t, s) = let
  val () = marks(r, t, s)
in put(r, "\n") end

(* One field the way says, or nothing when the way leaves it out; whether it was written (record generator) *)
fn _field_item (r: !$B.sized_rope, name: !text, is_int: bool, way: int): bool =
  if way = WAY_SORT then let
    val () = put(r, choose(is_int, "int", "bytes"))
  in true end
  else if way = WAY_NAME then let val () = put_text(r, name) in true end
  else if way = WAY_INT_NAME then
    (if is_int then let val () = put_text(r, name) in true end else false)
  else if is_int then
    (if way = WAY_DECLARED then let
       val () = put(r, "int32v(")
       val () = put_text(r, name)
       val () = put(r, ")")
     in true end
     else false)
  else if way = WAY_STRING_NAME then let val () = put_text(r, name) in true end
  else if way = WAY_STRING_LEN then let
    val () = put_text(r, name)
    val () = put(r, "_len")
  in true end
  else if way = WAY_STRING_BOUND then let
    val () = put_text(r, name)
    val () = put(r, "_len < 256")
  in true end
  else let
    val () = put(r, "blist(")
    val () = put_text(r, name)
    val () = put(r, ", ")
    val () = put_text(r, name)
    val () = put(r, "_len)")
  in true end

fun _field_items {k:nat}{sn:nat} .<k>. (r: !$B.sized_rope, fs: !fields(k), way: int, sep: string sn, first: bool): bool =
  case+ fs of
  | Fnil() => first
  | Fcons(name, is_int, _, rest) => let
      val () = (if first then () else let
          val chosen = (if way = WAY_SORT then true else if way = WAY_NAME then true
            else if way = WAY_DECLARED then true else if way = WAY_INT_NAME then is_int else ~is_int): bool
        in if chosen then put(r, sep) else () end)
      val written = _field_item(r, name, is_int, way)
    in _field_items(r, rest, way, sep, if written then false else first) end

fun _group_items {k:nat}{sn:nat} .<k>. (r: !$B.sized_rope, gs: !groups(k), way: int, sep: string sn, first: bool): void =
  case+ gs of
  | Gnil() => ()
  | Gcons(_, _, fs, rest) => let
      val still_first = _field_items(r, fs, way, sep, first)
    in _group_items(r, rest, way, sep, still_first) end

implement field_list (r, gs, way, sep) = _group_items(r, gs, way, sep, true)

(* The nests of a group's fields: each field opens one, the last holds the end (record generator) *)
#define NEST_LAYOUT 1
#define NEST_DEFAULT 2
#define NEST_LAYOUT_RUN 3
#define NEST_DEFAULT_RUN 4
#define NEST_VALUE 5
#define NEST_COPY 6
#define NEST_PATTERN 7

fn _nest_open (r: !$B.sized_rope, name: !text, is_int: bool, default: !text, nest: int): void =
  if nest = NEST_LAYOUT then put(r, choose(is_int, "lo_i32(", "lo_str("))
  else if nest = NEST_LAYOUT_RUN then put(r, choose(is_int, "LYV_i32(", "LYV_str("))
  else if nest = NEST_DEFAULT then
    (if is_int then put(r, "fv_i32(0, ")
     else let
       val () = put(r, "fv_str(")
       val () = put_byte_list(r, default, "bcons", "bnil()")
     in put(r, ", ") end)
  else if nest = NEST_DEFAULT_RUN then
    (if is_int then put(r, "FVV_i32(int32_zero(), ")
     else let
       val () = put(r, "FVV_str(")
       val () = put_byte_list(r, default, "blist_cons", "blist_nil()")
     in put(r, ", ") end)
  else let
    val () = (if nest = NEST_VALUE then put(r, choose(is_int, "fv_i32(", "fv_str("))
      else if nest = NEST_COPY then put(r, choose(is_int, "FVV_i32(int32_copy(", "FVV_str(blist_copy("))
      else put(r, choose(is_int, "~FVV_i32(", "~FVV_str(")))
    val () = put_text(r, name)
  in put(r, choose(nest = NEST_COPY, "), ", ", ")) end

fn _nest_end (r: !$B.sized_rope, nest: int): void =
  if nest = NEST_LAYOUT then put(r, "lo_nil()")
  else if nest = NEST_LAYOUT_RUN then put(r, "LYV_nil()")
  else if nest = NEST_DEFAULT then put(r, "fv_nil()")
  else if nest = NEST_VALUE then put(r, "fv_nil()")
  else if nest = NEST_PATTERN then put(r, "~FVV_nil()")
  else put(r, "FVV_nil()")

fun _field_nest {k:nat} .<k>. (r: !$B.sized_rope, fs: !fields(k), nest: int): void =
  case+ fs of
  | Fnil() => _nest_end(r, nest)
  | Fcons(name, is_int, default, rest) => let
      val () = _nest_open(r, name, is_int, default, nest)
      val () = _field_nest(r, rest, nest)
    in put(r, ")") end

(* The proof that the tag of a group is none of the k after it (quire#510, record generator) *)
fun _different_from_later {k:nat} .<k>. (r: !$B.sized_rope, k: int k): void =
  if k <= 0 then put(r, "NOTKNOWN_nil()")
  else let
    val () = put(r, "NOTKNOWN_cons(TAGDIFF_mk(), ")
    val () = _different_from_later(r, k - 1)
  in put(r, ")") end

fn _mode_name (r: !$B.sized_rope, mode: int, capital: bool): void =
  if mode = 0 then put(r, choose(capital, "Req", "req"))
  else if mode = 1 then put(r, choose(capital, "Opt", "opt"))
  else put(r, choose(capital, "Added", "added"))

(* The nests of the groups (record generator) *)
#define GROUP_SPEC 1
#define GROUP_RUN 2
#define GROUP_VALUES 3
#define GROUP_BUILT 4
#define GROUP_PATTERN 5

fun _group_nest {k:nat} .<k>. (r: !$B.sized_rope, gs: !groups(k), nest: int): void =
  case+ gs of
  | Gnil() =>
    if nest = GROUP_SPEC then put(r, "gs_nil()") else if nest = GROUP_RUN then put(r, "SPV_nil()")
    else if nest = GROUP_VALUES then put(r, "gv_nil()") else if nest = GROUP_BUILT then put(r, "GVV_nil()") else put(r, "~GVV_nil()")
  | Gcons(tag, mode, fs, rest) => let
      val () = (if nest = GROUP_SPEC then let
          val () = put(r, "gs_cons(")
          val () = put_byte_list(r, tag, "bcons", "bnil()")
          val () = put(r, ", ")
          val () = _field_nest(r, fs, NEST_LAYOUT)
          val () = put(r, ", m_")
          val () = _mode_name(r, mode, false)
          val () = put(r, "(), ")
          val () = _field_nest(r, fs, NEST_DEFAULT)
        in () end
        else if nest = GROUP_RUN then let
          val () = put(r, "SPV_cons(TAGNOT_mk(), ")
          val () = _different_from_later(r, groups_count(rest))
          val () = put(r, " | ")
          val () = put_byte_list(r, tag, "blist_cons", "blist_nil()")
          val () = put(r, ", ")
          val () = _field_nest(r, fs, NEST_LAYOUT_RUN)
          val () = put(r, ", Mode")
          val () = _mode_name(r, mode, true)
          val () = put(r, "(), ")
          val () = _field_nest(r, fs, NEST_DEFAULT_RUN)
        in () end
        else if nest = GROUP_VALUES then let
          val () = put(r, "gv_cons(")
        in _field_nest(r, fs, NEST_VALUE) end
        else if nest = GROUP_BUILT then let
          val () = put(r, "GVV_cons(")
        in _field_nest(r, fs, NEST_COPY) end
        else let
          val () = put(r, "~GVV_cons(")
        in _field_nest(r, fs, NEST_PATTERN) end)
      val () = put(r, ", ")
      val () = _group_nest(r, rest, nest)
    in put(r, ")") end


(* The proofs, the reads and the writes of the kind, the same text for every kind but its names (record generator) *)
fn _record_proofs (r: !$B.sized_rope, t: !names): void = let
  val () = line(r, t, "")
  val () = line(r, t, "(* what reading a stored @p@ comes to (keyword: @A@) *)")
  val () = line(r, t, "#pub datasort @p@res =")
  val () = line(r, t, "  | @ql@_ok of (@p@x, int, int, extras)")
  val () = line(r, t, "  | @ql@_loss of (@p@x, int, int, extras, lost)")
  val () = line(r, t, "  | @ql@_notquire of ()")
  val () = line(r, t, "  | @ql@_newer of ()")
  val () = line(r, t, "  | @ql@_damaged of ()")
  val () = line(r, t, "")
  val () = line(r, t, "(* @U@ENC(@p@_value, format_version, least_version, kept_extras, octets): octets is the @p@ @p@_value, written in the format format_version, readable from least_version, with the chunks kept_extras kept (keyword: @A@) *)")
  val () = line(r, t, "#pub dataprop @U@ENC(@p@x, int, int, extras, bytes) =")
  val () = line(r, t, "  | {@p@_value:@p@x}{format_version,least_version:int}{kept_extras:extras}{vals:gvals}{octets:bytes}")
  val () = line(r, t, "    @U@ENC_mk(@p@_value, format_version, least_version, kept_extras, octets) of (@U@V(@p@_value, vals), ENCODES(@U@_SPECS, @U@_KIND, rx_mk(format_version, least_version, vals, kept_extras, ab_nil()), octets))")
  val () = line(r, t, "")
  val () = line(r, t, "(* @U@DEC(octets, outcome): reading octets as a @p@ comes to outcome (keyword: @A@) *)")
  val () = line(r, t, "#pub dataprop @U@DEC(bytes, @p@res) =")
  val () = line(r, t, "  | {@p@_value:@p@x}{format_version,least_version:int}{kept_extras:extras}{missing_groups:absent}{vals:gvals}{octets:bytes}")
  val () = line(r, t, "    @U@DEC_ok(octets, @ql@_ok(@p@_value, format_version, least_version, kept_extras)) of (@U@V(@p@_value, vals), DECODES(@U@_SPECS, @U@_KIND, octets, rr_ok(rx_mk(format_version, least_version, vals, kept_extras, missing_groups))))")
  val () = line(r, t, "  | {@p@_value:@p@x}{format_version,least_version:int}{kept_extras:extras}{lost_groups:lost}{missing_groups:absent}{vals:gvals}{octets:bytes}")
  val () = line(r, t, "    @U@DEC_loss(octets, @ql@_loss(@p@_value, format_version, least_version, kept_extras, lost_groups)) of (@U@V(@p@_value, vals), DECODES(@U@_SPECS, @U@_KIND, octets, rr_loss(rx_mk(format_version, least_version, vals, kept_extras, missing_groups), lost_groups)))")
  val () = line(r, t, "  | {octets:bytes} @U@DEC_notquire(octets, @ql@_notquire()) of DECODES(@U@_SPECS, @U@_KIND, octets, rr_notquire())")
  val () = line(r, t, "  | {octets:bytes} @U@DEC_newer(octets, @ql@_newer()) of DECODES(@U@_SPECS, @U@_KIND, octets, rr_newer())")
  val () = line(r, t, "  | {octets:bytes} @U@DEC_damaged(octets, @ql@_damaged()) of DECODES(@U@_SPECS, @U@_KIND, octets, rr_damaged())")
  val () = line(r, t, "")
  val () = line(r, t, "(* @U@EQ(written_value, read_value): the @p@s are one (keyword: @A@) *)")
  val () = line(r, t, "#pub dataprop @U@EQ(@p@x, @p@x) =")
  val () = line(r, t, "  | {@p@_value:@p@x} @U@EQ_refl(@p@_value, @p@_value)")
  val () = line(r, t, "")
  val () = line(r, t, "(* A @p@ written and read back is the @p@ written, in the same format (keyword: @A@) *)")
  val () = line(r, t, "#pub prfun @p@_roundtrip {written_value,read_value:@p@x}{format_version,least_version,read_format_version,read_least_version:int}{kept_extras,read_extras:extras}{octets:bytes}{byte_count:nat}")
  val () = line(r, t, "  (LEN(octets, byte_count), @U@ENC(written_value, format_version, least_version, kept_extras, octets), @U@DEC(octets, @ql@_ok(read_value, read_format_version, read_least_version, read_extras)))")
  val () = line(r, t, "  : (@U@EQ(written_value, read_value), EQI(format_version, read_format_version), EQI(least_version, read_least_version))")
  val () = line(r, t, "")
  val () = line(r, t, "primplement @p@_roundtrip {written_value,read_value}{format_version,least_version,read_format_version,read_least_version}{kept_extras,read_extras}{octets}{byte_count} (whole, written, read) =")
  val () = line(r, t, "  case+ written of")
  val () = line(r, t, "  | @U@ENC_mk(fields_written, encoded) =>")
  val () = line(r, t, "    (case+ read of")
  val () = line(r, t, "     | @U@DEC_ok(fields_read, decoded) => let")
  val () = line(r, t, "         prval EQRR_refl() = decodes_functional(whole, encodes_decodes(encoded), decoded)")
  val () = line(r, t, "         prval @U@V_mk() = fields_written")
  val () = line(r, t, "         prval @U@V_mk() = fields_read")
  val () = line(r, t, "       in (@U@EQ_refl(), EQI_refl(), EQI_refl()) end)")
  val () = line(r, t, "")
  val () = line(r, t, "(* @U@RES(first, second): the results of reading are one (keyword: @A@) *)")
  val () = line(r, t, "#pub dataprop @U@RES(@p@res, @p@res) =")
  val () = line(r, t, "  | {outcome:@p@res} @U@RES_refl(outcome, outcome)")
  val () = line(r, t, "")
  val () = line(r, t, "(* Reading what a @p@ was written as is reading that @p@ (keyword: @A@) *)")
  val () = line(r, t, "#pub prfun @p@_enc_dec {@p@_value:@p@x}{format_version,least_version:int}{kept_extras:extras}{octets:bytes}{byte_count:nat}{outcome:@p@res}")
  val () = line(r, t, "  (LEN(octets, byte_count), @U@ENC(@p@_value, format_version, least_version, kept_extras, octets), @U@DEC(octets, outcome)): @U@RES(outcome, @ql@_ok(@p@_value, format_version, least_version, kept_extras))")
  val () = line(r, t, "")
  val () = line(r, t, "primplement @p@_enc_dec {@p@_value}{format_version,least_version}{kept_extras}{octets}{byte_count}{outcome} (whole, written, read) =")
  val () = line(r, t, "  case+ written of")
  val () = line(r, t, "  | @U@ENC_mk(fields_written, encoded) =>")
  val () = line(r, t, "    (case+ read of")
  val () = line(r, t, "     | @U@DEC_ok(fields_read, decoded) => let")
  val () = line(r, t, "         prval EQRR_refl() = decodes_functional(whole, encodes_decodes(encoded), decoded)")
  val () = line(r, t, "         prval @U@V_mk() = fields_written")
  val () = line(r, t, "         prval @U@V_mk() = fields_read")
  val () = line(r, t, "       in @U@RES_refl() end")
  val () = line(r, t, "     | @U@DEC_loss(_, decoded) =>")
  val () = line(r, t, "       (case+ decodes_functional(whole, encodes_decodes(encoded), decoded) of EQRR_refl() =/=> ())")
  val () = line(r, t, "     | @U@DEC_notquire(decoded) =>")
  val () = line(r, t, "       (case+ decodes_functional(whole, encodes_decodes(encoded), decoded) of EQRR_refl() =/=> ())")
  val () = line(r, t, "     | @U@DEC_newer(decoded) =>")
  val () = line(r, t, "       (case+ decodes_functional(whole, encodes_decodes(encoded), decoded) of EQRR_refl() =/=> ())")
  val () = line(r, t, "     | @U@DEC_damaged(decoded) =>")
  val () = line(r, t, "       (case+ decodes_functional(whole, encodes_decodes(encoded), decoded) of EQRR_refl() =/=> ()))")
  val () = line(r, t, "")
  val () = line(r, t, "(* a @p@ record at run time: its format version, the least version that reads it, the @p@, and the chunks kept (keyword: @A@) *)")
  val () = line(r, t, "#pub datavtype @p@record(@p@x, int, int, extras) =")
  val () = line(r, t, "  | {@p@_value:@p@x}{format_version,least_version:int | 0 <= format_version; format_version < 256; 0 <= least_version; least_version <= READER}{kept_extras:extras}{extra_count:nat}")
  val () = line(r, t, "    @C@Record(@p@_value, format_version, least_version, kept_extras) of (int format_version, int least_version, @p@v(@p@_value), extrasv(@U@_SPECS, kept_extras, extra_count))")
  val () = line(r, t, "")
  val () = line(r, t, "#pub datavtype @p@read(@p@res) =")
  val () = line(r, t, "  | {@p@_value:@p@x}{format_version,least_version:int}{kept_extras:extras} @QU@_ok(@ql@_ok(@p@_value, format_version, least_version, kept_extras)) of @p@record(@p@_value, format_version, least_version, kept_extras)")
  val () = line(r, t, "  | {@p@_value:@p@x}{format_version,least_version:int}{kept_extras:extras}{lost_groups:lost}{lost_count:nat} @QU@_loss(@ql@_loss(@p@_value, format_version, least_version, kept_extras, lost_groups)) of (@p@record(@p@_value, format_version, least_version, kept_extras), lostv(lost_groups, lost_count))")
  val () = line(r, t, "  | @QU@_notquire(@ql@_notquire())")
  val () = line(r, t, "  | @QU@_newer(@ql@_newer())")
  val () = line(r, t, "  | @QU@_damaged(@ql@_damaged())")
  val () = line(r, t, "")
  val () = line(r, t, "#pub fun @p@_record_write {@p@_value:@p@x}{format_version,least_version:int}{kept_extras:extras} (record: !@p@record(@p@_value, format_version, least_version, kept_extras))")
  val () = line(r, t, "  : [octets:bytes][written_len:nat] (@U@ENC(@p@_value, format_version, least_version, kept_extras, octets) | blist(octets, written_len))")
  val () = line(r, t, "")
  val () = line(r, t, "implement @p@_record_write {@p@_value}{format_version,least_version}{kept_extras} (record) =")
  val () = line(r, t, "  case+ record of")
  val () = line(r, t, "  | @C@Record(format_version, least_version, @p@, extras) => let")
  val () = line(r, t, "      val specs = @p@_specs()")
  val () = line(r, t, "      val (fields | vals) = @p@_to_vals(@p@)")
  val () = line(r, t, "      val (written | record_bytes) = record_write(specs, @K@, format_version, least_version, vals, extras)")
  val () = line(r, t, "      val () = gvalsv_free(vals)")
  val () = line(r, t, "      val () = specsv_free(specs)")
  val () = line(r, t, "    in (@U@ENC_mk(fields, written) | record_bytes) end")
  val () = line(r, t, "")
  val () = line(r, t, "#pub fun @p@_record_read {octets:bytes}{byte_count:nat} (list: blist(octets, byte_count)): [outcome:@p@res] (@U@DEC(octets, outcome) | @p@read(outcome))")
  val () = line(r, t, "")
  val () = line(r, t, "implement @p@_record_read {octets}{byte_count} (list) = let")
  val () = line(r, t, "  val specs = @p@_specs()")
  val () = line(r, t, "  val (read | read_outcome) = record_read(specs, @K@, list)")
  val () = line(r, t, "  val () = specsv_free(specs)")
  val () = line(r, t, "in")
  val () = line(r, t, "  case+ read_outcome of")
  val () = line(r, t, "  | ~RR_ok(format_version, least_version, vals, extras, missing) => let")
  val () = line(r, t, "      val (fields | @p@) = @p@_of_vals(vals)")
  val () = line(r, t, "      val () = absentv_free(missing)")
  val () = line(r, t, "    in (@U@DEC_ok(fields, read) | @QU@_ok(@C@Record(format_version, least_version, @p@, extras))) end")
  val () = line(r, t, "  | ~RR_loss(format_version, least_version, vals, extras, lost, missing) => let")
  val () = line(r, t, "      val (fields | @p@) = @p@_of_vals(vals)")
  val () = line(r, t, "      val () = absentv_free(missing)")
  val () = line(r, t, "    in (@U@DEC_loss(fields, read) | @QU@_loss(@C@Record(format_version, least_version, @p@, extras), lost)) end")
  val () = line(r, t, "  | ~RR_notquire() => (@U@DEC_notquire(read) | @QU@_notquire())")
  val () = line(r, t, "  | ~RR_newer() => (@U@DEC_newer(read) | @QU@_newer())")
  val () = line(r, t, "  | ~RR_damaged() => (@U@DEC_damaged(read) | @QU@_damaged())")
  val () = line(r, t, "end")
  val () = line(r, t, "")
  val () = line(r, t, "(* A result of reading as another it is the same as (keyword: @A@) *)")
  val () = line(r, t, "#pub fun @p@_read_recast {first,second:@p@res} (same: @U@RES(first, second) | read: @p@read(first)): @p@read(second)")
  val () = line(r, t, "")
  val () = line(r, t, "implement @p@_read_recast {first,second} (same | read) = let")
  val () = line(r, t, "  prval @U@RES_refl() = same")
  val () = line(r, t, "in read end")
  val () = line(r, t, "")
  val () = line(r, t, "(* A decoding as the decoding it is the same as (keyword: @A@) *)")
  val () = line(r, t, "#pub prfun @p@_dec_recast {octets:bytes}{first,second:@p@res} (@U@RES(first, second), @U@DEC(octets, first)): @U@DEC(octets, second)")
  val () = line(r, t, "")
  val () = line(r, t, "primplement @p@_dec_recast {octets}{first,second} (same, dec) = let")
  val () = line(r, t, "  prval @U@RES_refl() = same")
  val () = line(r, t, "in dec end")
  val () = line(r, t, "")
in () end

implement record_text (r, t) = let
  val nm = names_of(t)
  val () = (case+ t of
  | Table(name, _, _, _, _, gs) => let
      val count = groups_count(gs)
      val () = line(r, nm, "(* @p@rec -- the library's @p@ record: its groups and fields, generated by tools/record-gen from tools/record-gen/tables.json (keyword: @A@) *)")
      val () = line(r, nm, "")
      val () = line(r, nm, "#target wasm begin")
      val () = line(r, nm, "")
      val () = line(r, nm, "#include \"share/atspre_staload.hats\"")
      val () = line(r, nm, "")
      val () = line(r, nm, "staload \"bytes.sats\"")
      val () = line(r, nm, "staload \"crc.sats\"")
      val () = line(r, nm, "staload \"chunk.sats\"")
      val () = line(r, nm, "staload \"seq.sats\"")
      val () = line(r, nm, "staload \"fields.sats\"")
      val () = line(r, nm, "staload \"schema.sats\"")
      val () = line(r, nm, "staload \"record.sats\"")
      val () = line(r, nm, "")
      val () = line(r, nm, "#pub datasort @p@x =")
      val () = marks(r, nm, "  | @p@x_mk of (")
      val () = field_list(r, gs, WAY_SORT, ", ")
      val () = put(r, ")\n\n")
      val () = marks(r, nm, "#pub stadef @U@_SPECS = ")
      val () = _group_nest(r, gs, GROUP_SPEC)
      val () = put(r, "\n\n")
      val () = line(r, nm, "#pub stadef @U@_KIND = @K@")
      val () = line(r, nm, "")
      val () = marks(r, nm, "#pub fun @p@_specs (): specsv(@U@_SPECS, ")
      val () = put_nat(r, count)
      val () = put(r, ")\n\n")
      val () = marks(r, nm, "implement @p@_specs () = ")
      val () = _group_nest(r, gs, GROUP_RUN)
      val () = put(r, "\n\n")
      val () = line(r, nm, "(* @U@V(@p@_value, vals): the values of the groups are the fields of the @p@ @p@_value (keyword: @A@) *)")
      val () = line(r, nm, "#pub dataprop @U@V(@p@x, gvals) =")
      val () = put(r, "  | {")
      val () = field_list(r, gs, WAY_INT_NAME, ",")
      val () = put(r, ":int}{")
      val () = field_list(r, gs, WAY_STRING_NAME, ",")
      val () = put(r, ":bytes}\n")
      val () = marks(r, nm, "    @U@V_mk(@p@x_mk(")
      val () = field_list(r, gs, WAY_NAME, ", ")
      val () = put(r, "), ")
      val () = _group_nest(r, gs, GROUP_VALUES)
      val () = put(r, ")\n\n")
      val () = line(r, nm, "#pub datavtype @p@v(@p@x) =")
      val () = put(r, "  | {")
      val () = field_list(r, gs, WAY_INT_NAME, ",")
      val () = put(r, ":int}{")
      val () = field_list(r, gs, WAY_STRING_NAME, ",")
      val () = put(r, ":bytes}{")
      val () = field_list(r, gs, WAY_STRING_LEN, ",")
      val () = put(r, ":nat | ")
      val () = field_list(r, gs, WAY_STRING_BOUND, "; ")
      val () = put(r, "}\n")
      val () = marks(r, nm, "    @C@V(@p@x_mk(")
      val () = field_list(r, gs, WAY_NAME, ", ")
      val () = put(r, ")) of (")
      val () = field_list(r, gs, WAY_DECLARED, ", ")
      val () = put(r, ")\n\n")
      val () = line(r, nm, "(* The record as the values of its groups, with the proof that they are its fields (keyword: @A@) *)")
      val () = marks(r, nm, "#pub fun @p@_to_vals {@p@_value:@p@x} (@p@: !@p@v(@p@_value)): [vals:gvals] (@U@V(@p@_value, vals) | gvalsv(@U@_SPECS, vals, ")
      val () = put_nat(r, count)
      val () = put(r, "))\n\n")
      val () = line(r, nm, "implement @p@_to_vals {@p@_value} (@p@) =")
      val () = line(r, nm, "  case+ @p@ of")
      val () = marks(r, nm, "  | @C@V(")
      val () = field_list(r, gs, WAY_NAME, ", ")
      val () = marks(r, nm, ") => (@U@V_mk() | \n    ")
      val () = _group_nest(r, gs, GROUP_BUILT)
      val () = put(r, ")\n\n")
      val () = line(r, nm, "(* The record made of the values of its groups, with the proof that they are its fields (keyword: @A@) *)")
      val () = line(r, nm, "#pub fun @p@_of_vals {vals:gvals}{value_count:nat} (vals: gvalsv(@U@_SPECS, vals, value_count)): [@p@_value:@p@x] (@U@V(@p@_value, vals) | @p@v(@p@_value))")
      val () = line(r, nm, "")
      val () = line(r, nm, "implement @p@_of_vals {vals}{value_count} (vals) =")
      val () = line(r, nm, "  case+ vals of")
      val () = put(r, "  | ")
      val () = _group_nest(r, gs, GROUP_PATTERN)
      val () = marks(r, nm, " => (@U@V_mk() | @C@V(")
      val () = field_list(r, gs, WAY_NAME, ", ")
      val () = put(r, "))\n\n")
    in () end): void
  val () = _record_proofs(r, nm)
  val () = line(r, nm, "end")
in names_free(nm) end
