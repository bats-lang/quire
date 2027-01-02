(* unzip_tests: an archive that put_zip wrote, read back from a directory of its own: the listing, each entry's file, and each way it cannot be
   read (keyword: test books) *)

#include "share/atspre_staload.hats"

#use array as A
#use builder as B
#use file as F

staload "text.sats"
staload "blob.sats"
staload "files.sats"
staload "zip.sats"
staload "zip_cases.sats"
staload "unzip.sats"

$UNITTEST.run begin

#define ROOT "build/unzip-test/"

fn at_root {sn:nat} (name: string sn): path_made = let
  val empty = text_empty()
  val path = path_of(ROOT, name, empty, "")
  val () = text_free(empty)
in path end

(* Whether the blob was written to the file of that name in the root, which is made; the blob is freed *)
fn written {sn:nat} (name: string sn, b: blob): bool = let
  val root = at_root("")
  val made = make_directory(root)
  val () = path_free(root)
  val r = $B.sized_rope_create()
  val () = put_blob(r, b)
  val () = blob_free(b)
  val path = at_root(name)
  val outcome = write_when_other(path, r)
  val () = path_free(path)
  val there = (case+ made of
    | ~DirectoryThere() => true
    | ~DirectoryNotMade(_) => false): bool
in
  case+ outcome of
  | ~WroteFile() => there
  | ~SameFile() => there
  | ~FileNotWritten(_) => false
end

(* Whether the file of entry i holds the words *)
fn entry_is {i,wn:nat} (i: int i, words: string wn): bool = let
  val path = entry_path(ROOT, i)
  val found = read_whole(path)
  val () = path_free(path)
in
  case+ found of
  | ~WholeNotRead(_) => false
  | ~WholeRead(a, n) => let
      val t = Text(a, n)
      val same = text_is(t, words)
      val () = text_free(t)
    in same end
end

(* How reading an archive ended, without the reason of a failed read or write *)
datatype ended = Read | HasNoDirectory | HasLongDirectory | HasBrokenDirectory | IsNotRead | HasUnwritten

fn ended_as (outcome: unzipped): ended =
  case+ outcome of
  | ~Unzipped() => Read()
  | ~NoDirectory() => HasNoDirectory()
  | ~DirectoryTooLong() => HasLongDirectory()
  | ~DirectoryBroken() => HasBrokenDirectory()
  | ~ArchiveNotRead(_) => IsNotRead()
  | ~EntryNotWritten(_) => HasUnwritten()

(* How reading the file of that name ended, its entries written to the directory *)
fn read_to {dn,sn:nat} (directory: string dn, name: string sn): ended = let
  val r = $B.sized_rope_create()
  val outcome = unzip(directory, at_root(name), r)
  val () = blob_free(blob_of_rope(r))
in ended_as(outcome) end

(* Whether the archive of the file of that name is read and its listing is the words *)
fn listed_as {sn,wn:nat} (name: string sn, words: string wn): bool = let
  val r = $B.sized_rope_create()
  val outcome = ended_as(unzip(ROOT, at_root(name), r))
  val b = blob_of_rope(r)
  val listing = blob_text(b)
  val () = blob_free(b)
in
  case+ listing of
  | ~TextTooLong() => false
  | ~Texted(t) => let
      val same = text_is(t, words)
      val () = text_free(t)
    in
      case+ outcome of
      | Read() => same
      | HasNoDirectory() => false
      | HasLongDirectory() => false
      | HasBrokenDirectory() => false
      | IsNotRead() => false
      | HasUnwritten() => false
    end
end

fn archive_of {k:nat} (es: zip_entries(k), form: zip_end_form, comment: text): blob = let
  val r = $B.sized_rope_create()
  val _ = put_zip(r, es, ZipEnding(form, comment))
in blob_of_rope(r) end

(* a stored entry, a deflated one and a damaged one; the one of method 12 is not listed *)
fn test_four_entries_are_read (): bool =
  written("four.zip", four_entries())
  && listed_as("four.zip", "[{\"name\":\"6d696d6574797065\",\"store\":true,\"data\":true},\n{\"name\":\"4f454250532f612e7868746d6c\",\"store\":false,\"data\":true},\n{\"name\":\"4f454250532f622e7868746d6c\",\"store\":false,\"data\":false}]\n")
  && entry_is(0, "application/epub+zip") && entry_is(1, "<p>one</p><p>two</p>")

(* the quirks a reader passes over: a descriptor, another local name, longer local extra fields, ZIP64 sizes and end, a comment, no bytes at all *)
fn test_quirks_are_read_through (): bool = let
  val local_extras = ExtrasCons(ExtraUnix(), ExtrasCons(ExtraOther(51966, 40), ExtrasNil()))
  val after = ZipQuirks(SizesAfterBare(), NameUtf8(), CrcOfData(), HoldsFile(), LocalName(text_from("stale/a")), local_extras, ExtrasNil())
  val zip64 = ZipQuirks(SizesZip64(), NameUnflagged(), CrcClaimed(7u), HoldsFile(), SameName(), ExtrasNil(), ExtrasNil())
  val es = ZipCons(text_from("a"), ZipDeflated(), 0, after, blob_from("after"),
    ZipCons(text_from("b"), ZipStored(), 0, zip64, blob_from("sixty-four"),
    plain_entry(text_from("c"), ZipStored(), blob_from(""), ZipNil())))
in
  written("quirks.zip", archive_of(es, EndZip64(), text_from("PK")))
  && listed_as("quirks.zip", "[{\"name\":\"61\",\"store\":false,\"data\":true},\n{\"name\":\"62\",\"store\":true,\"data\":true},\n{\"name\":\"63\",\"store\":true,\"data\":true}]\n")
  && entry_is(0, "after") && entry_is(1, "sixty-four") && entry_is(2, "")
end

fn is_no_directory (e: ended): bool = case+ e of HasNoDirectory() => true | _ => false

fn is_long_directory (e: ended): bool = case+ e of HasLongDirectory() => true | _ => false

fn is_broken_directory (e: ended): bool = case+ e of HasBrokenDirectory() => true | _ => false

fn is_not_read (e: ended): bool = case+ e of IsNotRead() => true | _ => false

fn is_unwritten (e: ended): bool = case+ e of HasUnwritten() => true | _ => false

fn test_no_archive_has_no_directory (): bool =
  written("words.zip", blob_from("not a zip")) && is_no_directory(read_to(ROOT, "words.zip"))
  && written("nothing.zip", blob_from("")) && is_no_directory(read_to(ROOT, "nothing.zip"))

(* an end record of one entry whose directory is four other bytes *)
fn test_broken_directory (): bool = let
  val r = $B.sized_rope_create()
  val () = put(r, "byte")
  val () = put_uint_little(r, 0x06054B50u)
  val () = put_u32_little(r, 0)
  val () = put_u16_little(r, 1)
  val () = put_u16_little(r, 1)
  val () = put_u32_little(r, 4)
  val () = put_u32_little(r, 0)
  val () = put_u16_little(r, 0)
in written("broken.zip", blob_of_rope(r)) && is_broken_directory(read_to(ROOT, "broken.zip")) end

fun many_entries {j,k:nat} .<k>. (k: int k, es: zip_entries(j)): zip_entries(j + k) =
  if k <= 0 then es else many_entries(k - 1, plain_entry(text_from("a"), ZipStored(), blob_from(""), es))

(* 47 bytes of the directory for an entry, so 22311 are over its most *)
fn test_directory_too_long (): bool =
  written("many.zip", archive_of(many_entries(22311, ZipNil()), EndPlain(), text_empty()))
  && is_long_directory(read_to(ROOT, "many.zip"))

fn test_no_file_is_not_read (): bool = is_not_read(read_to(ROOT, "none.zip"))

fn test_no_directory_to_write_to (): bool =
  written("four.zip", four_entries()) && is_unwritten(read_to("build/unzip-test/none/", "four.zip"))

end
