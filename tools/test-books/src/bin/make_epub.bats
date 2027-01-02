#target native
(* make-epub -- writes book.epub from the description in book.json of the directory it runs in (or made.bin, the bytes of its "bytes" node); what the e2e specs' makeEpub runs (keyword: test books) *)

#include "share/atspre_staload.hats"

#use array as A
#use builder as B
#use file as F

staload "text.sats"
staload "blob.sats"
staload "value.sats"
staload "files.sats"
staload "epub.sats"
staload "data.sats"

fn _failed {sn:nat} (why: string sn): void = let
  val () = print_string("error: ")
  val () = print_string(why)
  val () = print_newline()
  val code = exit(1): int
in () end

fn _write {sn:nat} (name: string sn, book: blob): void = let
  val empty = text_empty()
  val path = path_of("", name, empty, "")
  val () = text_free(empty)
  val r = $B.sized_rope_create()
  val () = put_blob(r, book)
  val () = blob_free(book)
  val outcome = write_when_other(path, r)
  val () = path_free(path)
in
  case+ outcome of
  | ~WroteFile() => ()
  | ~SameFile() => ()
  | ~FileNotWritten(e) => let
      val () = print_string("error: ")
      val () = print_string($F.io_error_text(e))
      val () = print_string(": cannot write ")
      val () = print_string(name)
      val () = print_newline()
      val code = exit(1): int
in () end
end

fn _bytes {s:nat} (v: !value(s)): void = let
  val given = field(v, "bytes")
in
  case+ data_of(given) of
  | ~DataMade(b) => let val () = value_free(given) in _write("made.bin", b) end
  | ~DataNotMade(why) => let
      val () = value_free(given)
      val () = print_string("error: ")
      val () = text_print(why)
      val () = print_newline()
      val () = text_free(why)
      val code = exit(1): int
    in () end
end

fn _epub {s:nat} (v: !value(s)): void =
  case+ make_epub(v) of
  | ~EpubMade(book) => _write("book.epub", book)
  | ~EpubNotMade(why) => let
      val () = print_string("error: ")
      val () = text_print(why)
      val () = print_newline()
      val () = text_free(why)
      val code = exit(1): int
    in () end

fn _made {s:nat} (v: !value(s)): void =
  if field_present(v, "bytes") then _bytes(v) else _epub(v)

implement main0 () = let
  val empty = text_empty()
  val path = path_of("", "book.json", empty, "")
  val () = text_free(empty)
  val got = read_whole(path)
  val () = path_free(path)
in
  case+ got of
  | ~WholeNotRead(e) => let
      val () = print_string("error: ")
      val () = print_string($F.io_error_text(e))
      val () = print_string(": cannot read book.json\n")
      val code = exit(1): int
in () end
  | ~WholeRead(buf, len) =>
    if len <= 0 then let
      val () = $A.free<byte>(buf)
    in _failed("book.json is empty") end
    else let
      val @(frozen, borrowed) = $A.freeze<byte>(buf)
      val @(src, after) = $A.borrow_split<byte>(frozen, borrowed, len)
      val read = value_of_json(src, len)
      val () = $A.drop<byte>(frozen, $A.borrow_join<byte>(frozen, src, after))
      val () = $A.free<byte>($A.thaw<byte>(frozen))
    in
      case+ read of
      | ~ValueRead(v) => let
          val () = _made(v)
        in value_free(v) end
      | ~ValueNotRead() => _failed("book.json is not JSON")
    end
end
