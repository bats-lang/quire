(* make_books -- every book of the descriptions written under dist/made-books/ (keyword: test books) *)

#include "share/atspre_staload.hats"

#use array as A
#use builder as B
#use file as F

staload "text.sats"
staload "descriptions.sats"
staload "stardict.sats"
staload "files.sats"

(* The dictionaries of the description, or none when it cannot be read or is refused (test books) *)
#pub datavtype dictionaries_there =
  | {k:nat} DictionariesThere of dictionaries(k)
  | DictionariesNotThere of ()

(* The dictionaries of root/tools/test-books/dictionaries.json; why not is printed when they cannot be read (test books) *)
#pub fun read_dictionaries {sn:nat} (root: string sn): dictionaries_there

(* Writes each dictionary's files to root/dist/made-books/<its directory>/test.<ifo, idx, dict or dict.dz, syn>; whether
   every one is there, what is not being printed (test books) *)
#pub fun make_books {sn:nat} (root: string sn): bool

fn _cannot {sn:nat} (why: string, directory: !text, suffix: string sn): void = let
  val () = print_string("error: ")
  val () = print_string(why)
  val () = print_string(": cannot make dist/made-books/")
  val () = text_print(directory)
  val () = print_string(suffix)
in print_newline() end

implement read_dictionaries (root) = let
  val empty = text_empty()
  val path = path_of(root, "tools/test-books/dictionaries.json", empty, "")
  val () = text_free(empty)
  val got = read_whole(path)
  val () = path_free(path)
in
  case+ got of
  | ~WholeNotRead(e) => let
      val () = print_string("error: ")
      val () = print_string($F.io_error_text(e))
      val () = print_string(": cannot read tools/test-books/dictionaries.json\n")
    in DictionariesNotThere() end
  | ~WholeRead(buf, len) =>
    if len <= 0 then let
      val () = $A.free<byte>(buf)
      val () = println! ("error: tools/test-books/dictionaries.json is empty")
    in DictionariesNotThere() end
    else let
      val @(frozen, borrowed) = $A.freeze<byte>(buf)
      val @(src, after) = $A.borrow_split<byte>(frozen, borrowed, len)
      val read = dictionaries_of_json(src, len)
      val () = $A.drop<byte>(frozen, $A.borrow_join<byte>(frozen, src, after))
      val () = $A.free<byte>($A.thaw<byte>(frozen))
    in
      case+ read of
      | ~DictionariesRead(ds) => DictionariesThere(ds)
      | ~SynonymLeadsNowhere(directory) => let
          val () = _cannot("a synonym leads to no headword", directory, "/test.syn")
          val () = text_free(directory)
        in DictionariesNotThere() end
      | ~DictionariesNotRead() => let
          val () = println! ("error: tools/test-books/dictionaries.json is not the dictionaries' shape (about, dictionaries)")
        in DictionariesNotThere() end
    end
end

(* One file of the dictionary (test books) *)
fn _one {rn,sn:nat} (root: string rn, d: !dictionary, p: part, suffix: string sn): bool = let
  val r = $B.sized_rope_create()
  val () = put_part(r, d, p)
in
  case+ d of
  | Dictionary(directory, _, _, _, _, _, _, _) => let
      val path = path_of(root, "dist/made-books/", directory, suffix)
      val outcome = write_when_other(path, r)
      val () = path_free(path)
    in
      case+ outcome of
      | ~WroteFile() => true
      | ~SameFile() => true
      | ~FileNotWritten(e) => let val () = _cannot($F.io_error_text(e), directory, suffix) in false end
    end
end

fn _directory {rn:nat} (root: string rn, d: !dictionary): bool =
  case+ d of
  | Dictionary(directory, _, _, _, _, _, _, _) => let
      val path = path_of(root, "dist/made-books/", directory, "")
      val outcome = make_directory(path)
      val () = path_free(path)
    in
      case+ outcome of
      | ~DirectoryThere() => true
      | ~DirectoryNotMade(e) => let val () = _cannot($F.io_error_text(e), directory, "") in false end
    end

fn _dictionary {rn:nat} (root: string rn, d: !dictionary): bool =
  if ~_directory(root, d) then false
  else let
    val ifo_there = _one(root, d, IfoPart(), "/test.ifo")
    val idx_there = _one(root, d, IdxPart(), "/test.idx")
    val dict_there = (if is_zipped(d) then _one(root, d, DictPart(), "/test.dict.dz") else _one(root, d, DictPart(), "/test.dict")): bool
    val syn_there = (if has_synonyms(d) then _one(root, d, SynPart(), "/test.syn") else true): bool
  in ifo_there && idx_there && dict_there && syn_there end

fun _each {k:nat}{rn:nat} .<k>. (root: string rn, ds: !dictionaries(k)): bool =
  case+ ds of
  | DictionariesNil() => true
  | DictionariesCons(d, rest) => let
      val there = _dictionary(root, d)
      val rest_there = _each(root, rest)
    in there && rest_there end

implement make_books (root) =
  case+ read_dictionaries(root) of
  | ~DictionariesNotThere() => false
  | ~DictionariesThere(ds) => let
      val there = _each(root, ds)
      val () = dictionaries_free(ds)
    in there end
