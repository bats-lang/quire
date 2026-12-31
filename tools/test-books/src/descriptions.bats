(* descriptions -- dictionaries.json read into the dictionaries it describes (keyword: test books) *)

#include "share/atspre_staload.hats"

#use array as A
#use json as J
#use result as R

staload "text.sats"

(* Pairs of texts in StarDict's order of their first: a headword and its article, or another form and the headword it
   leads to (test books) *)
#pub datavtype pairs(int) =
  | Pnil(0) of ()
  | {k:nat} Pcons(k + 1) of (text, text, pairs(k))

(* A dictionary: its directory, its name, the form of its articles (sametypesequence), whether they are dictzip, the
   .idx's size and idxoffsetbits its .ifo says (each empty for what is true), its entries and its synonyms (test books) *)
#pub datavtype dictionary =
  | {e,s:nat} Dictionary of (text, text, text, bool, text, text, pairs(e), pairs(s))

#pub datavtype dictionaries(int) =
  | DictionariesNil(0) of ()
  | {k:nat} DictionariesCons(k + 1) of (dictionary, dictionaries(k))

(* The dictionaries read, or none when the text is not their shape (test books) *)
#pub datavtype dictionaries_read =
  | {k:nat} DictionariesRead of dictionaries(k)
  | DictionariesNotRead of ()

#pub fun dictionaries_of_json {l:agz}{n:pos} (src: !$A.borrow(byte, l, n), len: int n): dictionaries_read

#pub fun dictionary_free (d: dictionary): void

#pub fun dictionaries_free {k:nat} (ds: dictionaries(k)): void

fun _pairs_free {k:nat} .<k>. (ps: pairs(k)): void =
  case+ ps of
  | ~Pnil() => ()
  | ~Pcons(first, second, rest) => let
      val () = text_free(first)
      val () = text_free(second)
    in _pairs_free(rest) end

implement dictionary_free (d) =
  case+ d of
  | ~Dictionary(directory, name, form, _, index_size, offset_bits, entries, synonyms) => let
      val () = text_free(directory)
      val () = text_free(name)
      val () = text_free(form)
      val () = text_free(index_size)
      val () = text_free(offset_bits)
      val () = _pairs_free(entries)
    in _pairs_free(synonyms) end

fun _dictionaries_free {k:nat} .<k>. (ds: dictionaries(k)): void =
  case+ ds of
  | ~DictionariesNil() => ()
  | ~DictionariesCons(d, rest) => let
      val () = dictionary_free(d)
    in _dictionaries_free(rest) end

implement dictionaries_free (ds) = _dictionaries_free(ds)

(* The pairs with one more, before the first that is not below it (test books) *)
fun _insert {k:nat} .<k>. (first: text, second: text, ps: pairs(k)): pairs(k + 1) =
  case+ ps of
  | ~Pnil() => Pcons(first, second, Pnil())
  | ~Pcons(other, value, rest) =>
    if text_order(other, first) < 0 then Pcons(other, value, _insert(first, second, rest))
    else Pcons(first, second, Pcons(other, value, rest))

datavtype maybe_text =
  | SomeText of text
  | NoText of ()

fn _text_of (v: $J.json_v): maybe_text =
  case+ v of
  | ~$J.json_str(a, n) => SomeText(Text(a, n))
  | _ => let val () = $J.json_free(v) in NoText() end

datavtype maybe_list =
  | SomeList of $J.json_list_v
  | NoList of ()

fn _list_of (v: $J.json_v): maybe_list =
  case+ v of
  | ~$J.json_arr(l) => SomeList(l)
  | _ => let val () = $J.json_free(v) in NoList() end

(* The next text of a list, with what is after it (test books) *)
datavtype next_text =
  | NextText of (text, $J.json_list_v)
  | NoNextText of ()

fn _next_text (l: $J.json_list_v): next_text =
  case+ l of
  | ~$J.json_list_nil() => NoNextText()
  | ~$J.json_list_cons(v, rest) =>
    (case+ _text_of(v) of
     | ~SomeText(t) => NextText(t, rest)
     | ~NoText() => let val () = $J.json_list_free(rest) in NoNextText() end)

(* Whether the list has nothing left; it is freed (test books) *)
fn _ends (l: $J.json_list_v): bool =
  case+ l of
  | ~$J.json_list_nil() => true
  | _ => let val () = $J.json_list_free(l) in false end

(* Two texts, the whole list (test books) *)
datavtype pair =
  | Pair of (text, text)
  | NoPair of ()

fn _pair_of (v: $J.json_v): pair =
  case+ _list_of(v) of
  | ~NoList() => NoPair()
  | ~SomeList(l) =>
    (case+ _next_text(l) of
     | ~NoNextText() => NoPair()
     | ~NextText(first, rest) =>
       (case+ _next_text(rest) of
        | ~NoNextText() => let val () = text_free(first) in NoPair() end
        | ~NextText(second, after) =>
          if _ends(after) then Pair(first, second)
          else let
            val () = text_free(first)
            val () = text_free(second)
          in NoPair() end))

datavtype maybe_pairs =
  | {k:nat} SomePairs of pairs(k)
  | NoPairs of ()

(* The pairs of a list, sorted (test books) *)
fun _pairs_of {sz:nat} .<sz>. (l: $J.json_list(sz)): maybe_pairs =
  case+ l of
  | ~$J.json_list_nil() => SomePairs(Pnil())
  | ~$J.json_list_cons(v, rest) =>
    (case+ _pair_of(v) of
     | ~NoPair() => let val () = $J.json_list_free(rest) in NoPairs() end
     | ~Pair(first, second) =>
       (case+ _pairs_of(rest) of
        | ~NoPairs() => let
            val () = text_free(first)
            val () = text_free(second)
          in NoPairs() end
        | ~SomePairs(ps) => SomePairs(_insert(first, second, ps))))

(* The value of the next entry when its key is key, with the entries after it (test books) *)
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

datavtype maybe_entries =
  | SomeEntries of $J.json_entries_v
  | NoEntries of ()

fn _entries_of (v: $J.json_v): maybe_entries =
  case+ v of
  | ~$J.json_obj(ents) => SomeEntries(ents)
  | _ => let val () = $J.json_free(v) in NoEntries() end

(* The text at key, taken from the entries, or an empty one with found false; the entries left are what is after it, or
   none when it was not there (test books) *)
fn _take_text {sn:nat} (ents: $J.json_entries_v, key: string sn, found: &bool >> bool): @(text, $J.json_entries_v) =
  case+ _keyed(ents, key) of
  | ~NotKeyed() => let val () = found := false in @(text_empty(), $J.json_entries_nil()) end
  | ~Keyed(v, rest) =>
    (case+ _text_of(v) of
     | ~SomeText(t) => @(t, rest)
     | ~NoText() => let val () = found := false in @(text_empty(), rest) end)

(* The pairs at key, as _take_text (test books) *)
fn _take_pairs {sn:nat} (ents: $J.json_entries_v, key: string sn, found: &bool >> bool): @([k:nat] pairs(k), $J.json_entries_v) =
  case+ _keyed(ents, key) of
  | ~NotKeyed() => let val () = found := false in @(Pnil(), $J.json_entries_nil()) end
  | ~Keyed(v, rest) =>
    (case+ _list_of(v) of
     | ~NoList() => let val () = found := false in @(Pnil(), rest) end
     | ~SomeList(l) =>
       (case+ _pairs_of(l) of
        | ~SomePairs(ps) => @(ps, rest)
        | ~NoPairs() => let val () = found := false in @(Pnil(), rest) end))

datavtype maybe_dictionary =
  | SomeDictionary of dictionary
  | NoDictionary of ()

(* A dictionary: the entries of its object are in the order the document says (test books) *)
fn _dictionary_of (v: $J.json_v): maybe_dictionary =
  case+ _entries_of(v) of
  | ~NoEntries() => NoDictionary()
  | ~SomeEntries(ents) => let
      var found: bool = true
      val @(directory, ents) = _take_text(ents, "directory", found)
      val @(name, ents) = _take_text(ents, "name", found)
      val @(form, ents) = _take_text(ents, "form", found)
      val @(articles, ents) = _take_text(ents, "articles", found)
      val @(index_size, ents) = _take_text(ents, "index_size", found)
      val @(offset_bits, ents) = _take_text(ents, "offset_bits", found)
      val @(entries, ents) = _take_pairs(ents, "entries", found)
      val @(synonyms, ents) = _take_pairs(ents, "synonyms", found)
      val () = $J.json_entries_free(ents)
      val zipped = text_is(articles, "dictzip")
      val known = (if zipped then true else text_is(articles, "plain")): bool
      val () = text_free(articles)
      val made = Dictionary(directory, name, form, zipped, index_size, offset_bits, entries, synonyms)
    in
      if found then (if known then SomeDictionary(made) else let val () = dictionary_free(made) in NoDictionary() end)
      else let val () = dictionary_free(made) in NoDictionary() end
    end

fun _dictionaries_of {sz:nat} .<sz>. (l: $J.json_list(sz)): dictionaries_read =
  case+ l of
  | ~$J.json_list_nil() => DictionariesRead(DictionariesNil())
  | ~$J.json_list_cons(v, rest) =>
    (case+ _dictionary_of(v) of
     | ~NoDictionary() => let val () = $J.json_list_free(rest) in DictionariesNotRead() end
     | ~SomeDictionary(d) =>
       (case+ _dictionaries_of(rest) of
        | ~DictionariesNotRead() => let val () = dictionary_free(d) in DictionariesNotRead() end
        | ~DictionariesRead(ds) => DictionariesRead(DictionariesCons(d, ds))))

(* The document: about (read over), then dictionaries (test books) *)
fn _document_of (v: $J.json_v): dictionaries_read =
  case+ _entries_of(v) of
  | ~NoEntries() => DictionariesNotRead()
  | ~SomeEntries(ents) =>
    (case+ _keyed(ents, "about") of
     | ~NotKeyed() => DictionariesNotRead()
     | ~Keyed(about, ents1) => let
         val () = $J.json_free(about)
       in
         case+ _keyed(ents1, "dictionaries") of
         | ~NotKeyed() => DictionariesNotRead()
         | ~Keyed(listed, ents2) => let
             val () = $J.json_entries_free(ents2)
           in
             case+ _list_of(listed) of
             | ~NoList() => DictionariesNotRead()
             | ~SomeList(l) => _dictionaries_of(l)
           end
       end)

implement dictionaries_of_json (src, len) =
  case+ $J.parse_text(src, len) of
  | ~$R.ok(v) => _document_of(v)
  | ~$R.err(e) => let val _ = $J.parse_error_pos(e) in DictionariesNotRead() end
