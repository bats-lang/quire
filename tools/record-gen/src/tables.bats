(* tables -- the record tables (tables.json) read into the kinds, their groups and fields (keyword: record generator) *)

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use json as J
#use result as R

staload "text.sats"

(* A group's fields: the name, whether it is a 32-bit number (else a string of up to 255 bytes), and what stands
   in for it when its group is lost: the substitute the tables name, else the empty string (record generator) *)
#pub datavtype fields(int) =
  | Fnil(0) of ()
  | {k:nat} Fcons(k + 1) of (text, bool, text, fields(k))

(* The groups of a kind: tag, mode (0 req, 1 opt, 2 added) and fields, in the order written (record generator) *)
#pub datavtype groups(int) =
  | Gnil(0) of ()
  | {k,f:nat} Gcons(k + 1) of (text, int, fields(f), groups(k))

(* A kind of record: its name, its kind number, the prefix of its read results, the area keyword of its comments,
   the fixture marker above its record_image (empty for none) and its groups (record generator) *)
#pub datavtype table =
  | {g:nat}{v:nat | v < 256} Table of (text, int v, text, text, text, groups(g))

#pub datavtype tables(int) =
  | TablesNil(0) of ()
  | {k:nat} TablesCons(k + 1) of (table, tables(k))

(* The tables read from the text of tables.json, or none when it is not their shape (record generator) *)
#pub datavtype tables_read =
  | {k:nat} TablesRead of tables(k)
  | TablesNotRead of ()

#pub fun tables_of_json {l:agz}{n:pos} (src: !$A.borrow(byte, l, n), len: int n): tables_read

#pub fun tables_free {k:nat} (ts: tables(k)): void

#pub fun table_free (t: table): void

#pub fun groups_free {k:nat} (gs: groups(k)): void

#pub fun fields_free {k:nat} (fs: fields(k)): void

fun _fields_free {k:nat} .<k>. (fs: fields(k)): void =
  case+ fs of
  | ~Fnil() => ()
  | ~Fcons(name, _, default, rest) => let
      val () = text_free(name)
      val () = text_free(default)
    in _fields_free(rest) end

fun _groups_free {k:nat} .<k>. (gs: groups(k)): void =
  case+ gs of
  | ~Gnil() => ()
  | ~Gcons(tag, _, fs, rest) => let
      val () = text_free(tag)
      val () = fields_free(fs)
    in _groups_free(rest) end

implement table_free (t) =
  case+ t of
  | ~Table(name, _, result, area, marker, gs) => let
      val () = text_free(name)
      val () = text_free(result)
      val () = text_free(area)
      val () = text_free(marker)
    in groups_free(gs) end

fun _tables_free {k:nat} .<k>. (ts: tables(k)): void =
  case+ ts of
  | ~TablesNil() => ()
  | ~TablesCons(t, rest) => let
      val () = table_free(t)
    in _tables_free(rest) end

(* The substitutes: a field's name and the string that stands in for it (record generator) *)
datavtype subs(int) =
  | SubsNil(0) of ()
  | {k:nat} SubsCons(k + 1) of (text, text, subs(k))

vtypedef subs_v = [k:nat] subs(k)

fun _subs_free {k:nat} .<k>. (s: subs(k)): void =
  case+ s of
  | ~SubsNil() => ()
  | ~SubsCons(name, value, rest) => let
      val () = text_free(name)
      val () = text_free(value)
    in _subs_free(rest) end

(* The substitute of the field name, else the empty string (record generator) *)
fun _substitute {k:nat} .<k>. (s: !subs(k), name: !text): text =
  case+ s of
  | SubsNil() => text_empty()
  | SubsCons(sub_name, value, rest) =>
    if text_eq(sub_name, name) then text_copy(value) else _substitute(rest, name)

datavtype maybe_text =
  | SomeText of text
  | NoText of ()

fn _text_of (v: $J.json_v): maybe_text =
  case+ v of
  | ~$J.json_str(a, n) => SomeText(Text(a, n))
  | _ => let val () = $J.json_free(v) in NoText() end

datavtype popped =
  | Popped of ($J.json_v, $J.json_list_v)
  | NotPopped of ()

fn _pop (l: $J.json_list_v): popped =
  case+ l of
  | ~$J.json_list_cons(v, rest) => Popped(v, rest)
  | ~$J.json_list_nil() => NotPopped()

(* Whether the list has nothing left; it is freed (record generator) *)
fn _ends (l: $J.json_list_v): bool =
  case+ l of
  | ~$J.json_list_nil() => true
  | _ => let val () = $J.json_list_free(l) in false end

datavtype maybe_list =
  | SomeList of $J.json_list_v
  | NoList of ()

fn _list_of (v: $J.json_v): maybe_list =
  case+ v of
  | ~$J.json_arr(l) => SomeList(l)
  | _ => let val () = $J.json_free(v) in NoList() end

(* Two texts, the whole list (record generator) *)
datavtype pair =
  | Pair of (text, text)
  | NoPair of ()

fn _pair_of (v: $J.json_v): pair =
  case+ _list_of(v) of
  | ~NoList() => NoPair()
  | ~SomeList(l) =>
    (case+ _pop(l) of
     | ~NotPopped() => NoPair()
     | ~Popped(first, rest) =>
       (case+ _text_of(first) of
        | ~NoText() => let val () = $J.json_list_free(rest) in NoPair() end
        | ~SomeText(a) =>
          (case+ _pop(rest) of
           | ~NotPopped() => let val () = text_free(a) in NoPair() end
           | ~Popped(second, rest2) =>
             (case+ _text_of(second) of
              | ~NoText() => let
                  val () = text_free(a)
                  val () = $J.json_list_free(rest2)
                in NoPair() end
              | ~SomeText(b) =>
                if _ends(rest2) then Pair(a, b)
                else let
                  val () = text_free(a)
                  val () = text_free(b)
                in NoPair() end))))

datavtype maybe_subs =
  | {k:nat} SomeSubs of subs(k)
  | NoSubs of ()

fun _subs_of {sz:nat} .<sz>. (l: $J.json_list(sz)): maybe_subs =
  case+ l of
  | ~$J.json_list_nil() => SomeSubs(SubsNil())
  | ~$J.json_list_cons(v, rest) =>
    (case+ _pair_of(v) of
     | ~NoPair() => let val () = $J.json_list_free(rest) in NoSubs() end
     | ~Pair(name, value) =>
       (case+ _subs_of(rest) of
        | ~NoSubs() => let
            val () = text_free(name)
            val () = text_free(value)
          in NoSubs() end
        | ~SomeSubs(s) => SomeSubs(SubsCons(name, value, s))))

datavtype maybe_fields =
  | {k:nat} SomeFields of fields(k)
  | NoFields of ()

fun _fields_of {sz:nat}{j:nat} .<sz>. (s: !subs(j), l: $J.json_list(sz)): maybe_fields =
  case+ l of
  | ~$J.json_list_nil() => SomeFields(Fnil())
  | ~$J.json_list_cons(v, rest) =>
    (case+ _pair_of(v) of
     | ~NoPair() => let val () = $J.json_list_free(rest) in NoFields() end
     | ~Pair(name, kind) => let
         val is_int = text_is(kind, "i")
         val is_string = text_is(kind, "s")
         val () = text_free(kind)
       in
         if is_int || is_string then
           (case+ _fields_of(s, rest) of
            | ~NoFields() => let val () = text_free(name) in NoFields() end
            | ~SomeFields(fs) => let
                val default = _substitute(s, name)
              in SomeFields(Fcons(name, is_int, default, fs)) end)
         else let
           val () = text_free(name)
           val () = $J.json_list_free(rest)
         in NoFields() end
       end)

(* The mode of a group: 0 req, 1 opt, 2 added, ~1 none of them (record generator) *)
fn _mode_of (t: !text): int =
  if text_is(t, "req") then 0
  else if text_is(t, "opt") then 1
  else if text_is(t, "added") then 2
  else ~1

datavtype maybe_group =
  | {f:nat} SomeGroup of (text, int, fields(f))
  | NoGroup of ()

(* A group: tag, mode, fields and, read over, a note (record generator) *)
fn _group_of {j:nat} (s: !subs(j), v: $J.json_v): maybe_group =
  case+ _list_of(v) of
  | ~NoList() => NoGroup()
  | ~SomeList(l) =>
    (case+ _pop(l) of
     | ~NotPopped() => NoGroup()
     | ~Popped(tag_value, rest) =>
       (case+ _text_of(tag_value) of
        | ~NoText() => let val () = $J.json_list_free(rest) in NoGroup() end
        | ~SomeText(tag) =>
          (case+ _pop(rest) of
           | ~NotPopped() => let val () = text_free(tag) in NoGroup() end
           | ~Popped(mode_value, rest2) =>
             (case+ _text_of(mode_value) of
              | ~NoText() => let
                  val () = text_free(tag)
                  val () = $J.json_list_free(rest2)
                in NoGroup() end
              | ~SomeText(mode_text) => let
                  val mode = _mode_of(mode_text)
                  val () = text_free(mode_text)
                in
                  if mode < 0 then let
                    val () = text_free(tag)
                    val () = $J.json_list_free(rest2)
                  in NoGroup() end
                  else (case+ _pop(rest2) of
                    | ~NotPopped() => let val () = text_free(tag) in NoGroup() end
                    | ~Popped(fields_value, rest3) => let
                        val () = $J.json_list_free(rest3)
                      in
                        case+ _list_of(fields_value) of
                        | ~NoList() => let val () = text_free(tag) in NoGroup() end
                        | ~SomeList(field_list) =>
                          (case+ _fields_of(s, field_list) of
                           | ~NoFields() => let val () = text_free(tag) in NoGroup() end
                           | ~SomeFields(fs) => SomeGroup(tag, mode, fs))
                      end)
                end))))

datavtype maybe_groups =
  | {k:nat} SomeGroups of groups(k)
  | NoGroups of ()

fun _groups_of {sz:nat}{j:nat} .<sz>. (s: !subs(j), l: $J.json_list(sz)): maybe_groups =
  case+ l of
  | ~$J.json_list_nil() => SomeGroups(Gnil())
  | ~$J.json_list_cons(v, rest) =>
    (case+ _group_of(s, v) of
     | ~NoGroup() => let val () = $J.json_list_free(rest) in NoGroups() end
     | ~SomeGroup(tag, mode, fs) =>
       (case+ _groups_of(s, rest) of
        | ~NoGroups() => let
            val () = text_free(tag)
            val () = fields_free(fs)
          in NoGroups() end
        | ~SomeGroups(gs) => SomeGroups(Gcons(tag, mode, fs, gs))))

(* The value of the next entry when its key is key, with the entries after it (record generator) *)
datavtype keyed =
  | Keyed of ($J.json_v, $J.json_entries_v)
  | NotKeyed of ()

fn _keyed {sn:nat} (ents: $J.json_entries_v, key: string sn): keyed =
  case+ ents of
  | ~$J.json_entries_nil() => NotKeyed()
  | ~$J.json_entries_cons(a, klen, v, rest) => let
      val name = Text(a, klen)
      val same = text_is(name, key)
      val () = text_free(name)
    in
      if same then Keyed(v, rest)
      else let
        val () = $J.json_free(v)
        val () = $J.json_entries_free(rest)
      in NotKeyed() end
    end

datavtype keyed_text =
  | KeyedText of (text, $J.json_entries_v)
  | NotKeyedText of ()

fn _keyed_text {sn:nat} (ents: $J.json_entries_v, key: string sn): keyed_text =
  case+ _keyed(ents, key) of
  | ~NotKeyed() => NotKeyedText()
  | ~Keyed(v, rest) =>
    (case+ _text_of(v) of
     | ~SomeText(t) => KeyedText(t, rest)
     | ~NoText() => let val () = $J.json_entries_free(rest) in NotKeyedText() end)

datavtype maybe_entries =
  | SomeEntries of $J.json_entries_v
  | NoEntries of ()

fn _entries_of (v: $J.json_v): maybe_entries =
  case+ v of
  | ~$J.json_obj(ents) => SomeEntries(ents)
  | _ => let val () = $J.json_free(v) in NoEntries() end

(* A kind number from 1 to 255 (record generator) *)
datavtype kind_number =
  | {v:nat | v < 256} KindNumber of int v
  | NoKindNumber of ()

fn _kind_of (v: $J.json_v): kind_number =
  case+ v of
  | ~$J.json_num(a, _, value) => let
      val () = $A.free<byte>(a)
    in
      case+ value of
      | ~$R.some(k) => if k >= 1 then (if k <= 255 then KindNumber($AR.low_byte(k)) else NoKindNumber()) else NoKindNumber()
      | ~$R.none() => NoKindNumber()
    end
  | _ => let val () = $J.json_free(v) in NoKindNumber() end

datavtype maybe_table =
  | SomeTable of table
  | NoTable of ()

(* A kind: its entries name, kind, result, area, marker and groups, in that order (record generator) *)
fn _table_of {j:nat} (s: !subs(j), v: $J.json_v): maybe_table =
  case+ _entries_of(v) of
  | ~NoEntries() => NoTable()
  | ~SomeEntries(ents) =>
    (case+ _keyed_text(ents, "name") of
     | ~NotKeyedText() => NoTable()
     | ~KeyedText(name, ents1) =>
       (case+ _keyed(ents1, "kind") of
        | ~NotKeyed() => let val () = text_free(name) in NoTable() end
        | ~Keyed(kind_value, ents2) =>
          (case+ _kind_of(kind_value) of
           | ~NoKindNumber() => let
               val () = text_free(name)
               val () = $J.json_entries_free(ents2)
             in NoTable() end
           | ~KindNumber(kind) =>
             (case+ _keyed_text(ents2, "result") of
              | ~NotKeyedText() => let val () = text_free(name) in NoTable() end
              | ~KeyedText(result, ents3) =>
                (case+ _keyed_text(ents3, "area") of
                 | ~NotKeyedText() => let
                     val () = text_free(name)
                     val () = text_free(result)
                   in NoTable() end
                 | ~KeyedText(area, ents4) =>
                   (case+ _keyed_text(ents4, "marker") of
                    | ~NotKeyedText() => let
                        val () = text_free(name)
                        val () = text_free(result)
                        val () = text_free(area)
                      in NoTable() end
                    | ~KeyedText(marker, ents5) =>
                      (case+ _keyed(ents5, "groups") of
                       | ~NotKeyed() => let
                           val () = text_free(name)
                           val () = text_free(result)
                           val () = text_free(area)
                           val () = text_free(marker)
                         in NoTable() end
                       | ~Keyed(groups_value, ents6) => let
                           val () = $J.json_entries_free(ents6)
                           val gs = (case+ _list_of(groups_value) of
                             | ~NoList() => NoGroups()
                             | ~SomeList(l) => _groups_of(s, l)): maybe_groups
                         in
                           case+ gs of
                           | ~SomeGroups(g) => SomeTable(Table(name, kind, result, area, marker, g))
                           | ~NoGroups() => let
                               val () = text_free(name)
                               val () = text_free(result)
                               val () = text_free(area)
                               val () = text_free(marker)
                             in NoTable() end
                         end)))))))

fun _tables_of {sz:nat}{j:nat} .<sz>. (s: !subs(j), l: $J.json_list(sz)): tables_read =
  case+ l of
  | ~$J.json_list_nil() => TablesRead(TablesNil())
  | ~$J.json_list_cons(v, rest) =>
    (case+ _table_of(s, v) of
     | ~NoTable() => let val () = $J.json_list_free(rest) in TablesNotRead() end
     | ~SomeTable(t) =>
       (case+ _tables_of(s, rest) of
        | ~TablesNotRead() => let val () = table_free(t) in TablesNotRead() end
        | ~TablesRead(ts) => TablesRead(TablesCons(t, ts))))

(* The document: about (read over), substitutes, kinds and releases (read over), in that order (record generator) *)
fn _document_of (v: $J.json_v): tables_read =
  case+ _entries_of(v) of
  | ~NoEntries() => TablesNotRead()
  | ~SomeEntries(ents) =>
    (case+ _keyed(ents, "about") of
     | ~NotKeyed() => TablesNotRead()
     | ~Keyed(about, ents1) => let
         val () = $J.json_free(about)
       in
         case+ _keyed(ents1, "substitutes") of
         | ~NotKeyed() => TablesNotRead()
         | ~Keyed(subs_value, ents2) =>
           (case+ _list_of(subs_value) of
            | ~NoList() => let val () = $J.json_entries_free(ents2) in TablesNotRead() end
            | ~SomeList(subs_list) =>
              (case+ _subs_of(subs_list) of
               | ~NoSubs() => let val () = $J.json_entries_free(ents2) in TablesNotRead() end
               | ~SomeSubs(s) =>
                 (case+ _keyed(ents2, "kinds") of
                  | ~NotKeyed() => let val () = _subs_free(s) in TablesNotRead() end
                  | ~Keyed(kinds_value, ents3) =>
                    (case+ _keyed(ents3, "releases") of
                     | ~NotKeyed() => let
                         val () = _subs_free(s)
                         val () = $J.json_free(kinds_value)
                       in TablesNotRead() end
                     | ~Keyed(releases, ents4) => let
                         val () = $J.json_free(releases)
                         val () = $J.json_entries_free(ents4)
                         val read = (case+ _list_of(kinds_value) of
                           | ~NoList() => TablesNotRead()
                           | ~SomeList(l) => _tables_of(s, l)): tables_read
                         val () = _subs_free(s)
                       in read end))))
       end)

implement tables_of_json (src, len) =
  case+ $J.parse_text(src, len) of
  | ~$R.ok(v) => _document_of(v)
  | ~$R.err(e) => let val _ = $J.parse_error_pos(e) in TablesNotRead() end

implement fields_free (fs) = _fields_free(fs)

implement groups_free (gs) = _groups_free(gs)

implement tables_free (ts) = _tables_free(ts)
