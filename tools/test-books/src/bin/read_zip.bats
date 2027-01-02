#target native
(* read-zip -- writes the entries of archive.zip, of the directory it runs in, to the files entry-0, entry-1, ... beside it, and their listing to
   entries.json; what the e2e specs' readZip runs (keyword: test books) *)

#include "share/atspre_staload.hats"

#use builder as B
#use file as F

staload "text.sats"
staload "blob.sats"
staload "files.sats"
staload "unzip.sats"

fn _failed {sn:nat} (why: string sn): void = let
  val () = print_string("error: ")
  val () = print_string(why)
  val () = print_newline()
  val code = exit(1): int
in () end

fn _failed_for {sn:nat} (e: $F.io_error, what: string sn): void = let
  val () = print_string("error: ")
  val () = print_string($F.io_error_text(e))
  val () = print_string(": ")
in _failed(what) end

fn _path {sn:nat} (name: string sn): path_made = let
  val empty = text_empty()
  val path = path_of("", name, empty, "")
  val () = text_free(empty)
in path end

implement main0 () = let
  val r = $B.sized_rope_create()
in
  case+ unzip("", _path("archive.zip"), r) of
  | ~Unzipped() => let
      val path = _path("entries.json")
      val outcome = write_when_other(path, r)
      val () = path_free(path)
    in
      case+ outcome of
      | ~WroteFile() => ()
      | ~SameFile() => ()
      | ~FileNotWritten(e) => _failed_for(e, "cannot write entries.json")
    end
  | ~NoDirectory() => let val () = blob_free(blob_of_rope(r)) in _failed("archive.zip has no central directory") end
  | ~DirectoryTooLong() => let val () = blob_free(blob_of_rope(r)) in _failed("the central directory of archive.zip is over 1048576 bytes") end
  | ~DirectoryBroken() => let val () = blob_free(blob_of_rope(r)) in _failed("the central directory of archive.zip holds something that is no entry") end
  | ~ArchiveNotRead(e) => let val () = blob_free(blob_of_rope(r)) in _failed_for(e, "cannot read archive.zip") end
  | ~EntryNotWritten(e) => let val () = blob_free(blob_of_rope(r)) in _failed_for(e, "cannot write an entry of archive.zip") end
end
