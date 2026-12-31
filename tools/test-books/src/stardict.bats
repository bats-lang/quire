(* stardict -- the files of a StarDict dictionary, as StarDict's doc/StarDictFileFormat gives them (keyword: test books) *)

#include "share/atspre_staload.hats"

#use builder as B

staload "text.sats"
staload "descriptions.sats"
staload "dictzip.sats"

(* A file of a dictionary: its key=value head, its headwords, its articles, its other forms (test books) *)
#pub datatype part = IfoPart | IdxPart | DictPart | SynPart

(* Whether every synonym leads to a headword of the dictionary (test books) *)
#pub fun synonyms_lead (d: !dictionary): bool

(* Whether the dictionary has synonyms, so a .syn (test books) *)
#pub fun has_synonyms (d: !dictionary): bool

(* Whether the articles are a .dict.dz, else a .dict (test books) *)
#pub fun is_zipped (d: !dictionary): bool

(* Appends the bytes of the file (test books) *)
#pub fun put_part (r: !$B.sized_rope, d: !dictionary, p: part): void

(* The place of the headword among the entries, counted from at, or ~1 when it is none of them (test books) *)
fun _place {k:nat} .<k>. (ps: !pairs(k), word: !text, at: int): int =
  case+ ps of
  | Pnil() => ~1
  | Pcons(first, _, rest) => if text_order(first, word) = 0 then at else _place(rest, word, at + 1)

fun _all_lead {k,e:nat} .<k>. (synonyms: !pairs(k), entries: !pairs(e)): bool =
  case+ synonyms of
  | Pnil() => true
  | Pcons(_, word, rest) => if _place(entries, word, 0) < 0 then false else _all_lead(rest, entries)

implement synonyms_lead (d) =
  case+ d of
  | Dictionary(_, _, _, _, _, _, entries, synonyms) => _all_lead(synonyms, entries)

fun _count {k:nat} .<k>. (ps: !pairs(k)): int k =
  case+ ps of
  | Pnil() => 0
  | Pcons(_, _, rest) => 1 + _count(rest)

implement has_synonyms (d) =
  case+ d of
  | Dictionary(_, _, _, _, _, _, _, synonyms) => _count(synonyms) > 0

implement is_zipped (d) =
  case+ d of
  | Dictionary(_, _, _, zipped, _, _, _, _) => zipped

(* The bytes of the .idx: each headword, a NUL, and two numbers of four bytes (test books) *)
fun _index_size {k:nat} .<k>. (ps: !pairs(k)): [n:nat] int n =
  case+ ps of
  | Pnil() => 0
  | Pcons(word, _, rest) => let
      val size = text_len(word)
      val others = _index_size(rest)
    in size + 9 + others end

fn _put_line {sn:nat} (r: !$B.sized_rope, key: string sn, value: !text): void = let
  val () = put(r, key)
  val () = put_text(r, value)
in put(r, "\n") end

fn _put_number {sn:nat}{v:nat} (r: !$B.sized_rope, key: string sn, v: int v): void = let
  val () = put(r, key)
  val () = put_nat(r, v)
in put(r, "\n") end

fn _put_ifo (r: !$B.sized_rope, d: !dictionary): void =
  case+ d of
  | Dictionary(_, name, form, _, index_size, offset_bits, entries, synonyms) => let
      val () = put(r, "StarDict's dict ifo file\nversion=2.4.2\n")
      val () = _put_line(r, "bookname=", name)
      val () = _put_number(r, "wordcount=", _count(entries))
      val forms = _count(synonyms)
      val () = (if forms > 0 then _put_number(r, "synwordcount=", forms) else ()): void
      val () = (if text_len(index_size) > 0 then _put_line(r, "idxfilesize=", index_size)
        else _put_number(r, "idxfilesize=", _index_size(entries))): void
      val () = (if text_len(offset_bits) > 0 then _put_line(r, "idxoffsetbits=", offset_bits) else ()): void
      val () = _put_line(r, "sametypesequence=", form)
    in put(r, "description=Made for the e2e tests\n") end

(* Each headword, with where its article starts and its length (test books) *)
fun _put_idx {k:nat} .<k>. (r: !$B.sized_rope, ps: !pairs(k), offset: int): void =
  case+ ps of
  | Pnil() => ()
  | Pcons(word, article, rest) => let
      val size = text_len(article)
      val () = put_text(r, word)
      val () = put_low(r, 0)
      val () = put_u32_big(r, offset)
      val () = put_u32_big(r, size)
    in _put_idx(r, rest, offset + size) end

(* Each other form, with the place of its headword among the entries (test books) *)
fun _put_syn {k,e:nat} .<k>. (r: !$B.sized_rope, synonyms: !pairs(k), entries: !pairs(e)): void =
  case+ synonyms of
  | Pnil() => ()
  | Pcons(word, target, rest) => let
      val () = put_text(r, word)
      val () = put_low(r, 0)
      val () = put_u32_big(r, _place(entries, target, 0))
    in _put_syn(r, rest, entries) end

fun _put_articles {k:nat} .<k>. (r: !$B.sized_rope, ps: !pairs(k)): void =
  case+ ps of
  | Pnil() => ()
  | Pcons(_, article, rest) => let
      val () = put_text(r, article)
    in _put_articles(r, rest) end

fun _zip_articles {k:nat} .<k>. (z: dictzip, ps: !pairs(k)): dictzip =
  case+ ps of
  | Pnil() => z
  | Pcons(_, article, rest) => let
      val z = dictzip_text(z, article)
    in _zip_articles(z, rest) end

implement put_part (r, d, p) =
  case+ p of
  | IfoPart() => _put_ifo(r, d)
  | IdxPart() =>
    (case+ d of
     | Dictionary(_, _, _, _, _, _, entries, _) => _put_idx(r, entries, 0))
  | DictPart() =>
    (case+ d of
     | Dictionary(_, _, _, zipped, _, _, entries, _) =>
       if zipped then put_dictzip(r, _zip_articles(dictzip_create(), entries))
       else _put_articles(r, entries))
  | SynPart() =>
    (case+ d of
     | Dictionary(_, _, _, _, _, _, entries, synonyms) => _put_syn(r, synonyms, entries))
