(* generate -- the record modules written from the tables, or compared with the files there (keyword: record generator) *)

#include "share/atspre_staload.hats"

#use array as A
#use builder as B
#use file as F
#use result as R

staload "text.sats"
staload "tables.sats"
staload "record_out.sats"
staload "image_out.sats"
staload "files.sats"

(* Reads root/tools/record-gen/tables.json, and for each kind writes root/src/<name>rec.bats and
   root/src/<name>image.bats, or (write false) says whether each file holds what would be written;
   whether every one did (record generator) *)
#pub fun generate {sn:nat} (root: string sn, write: bool): bool

(* One module: written, or compared (record generator) *)
fn _one {sn:nat} (root: string sn, t: !table, image: bool, write: bool): bool = let
  val r = $B.sized_rope_create()
  val () = (if image then image_text(r, t) else record_text(r, t))
  val p = (case+ t of
    | Table(name, _, _, _, _, _) =>
      if image then path_of(root, "src/", name, "image.bats") else path_of(root, "src/", name, "rec.bats")): path_made
  val ok = (if write then
      (case+ write_rope(p, r) of
       | ~$R.ok(_) => let
           val () = print! ("wrote ")
         in true end
       | ~$R.err(e) => let
           val () = print_string("error: ")
           val () = print_string($F.io_error_text(e))
           val () = print_string(": cannot write ")
         in false end)
    else
      (if same_as_file(p, r) then let val () = print! ("same: ") in true end
       else let val () = print! ("error: not what the tables make: ") in false end)): bool
  val () = (case+ t of
    | Table(name, _, _, _, _, _) => let
        val () = print! (root, "src/")
        val () = text_print(name)
      in print_string(choose(image, "image.bats\n", "rec.bats\n")) end)
  val () = path_free(p)
in ok end

fun _each {k:nat}{sn:nat} .<k>. (root: string sn, ts: !tables(k), write: bool): bool =
  case+ ts of
  | TablesNil() => true
  | TablesCons(t, rest) => let
      val record_ok = _one(root, t, false, write)
      val image_ok = _one(root, t, true, write)
      val rest_ok = _each(root, rest, write)
    in record_ok && image_ok && rest_ok end

implement generate (root, write) = let
  val empty = text_empty()
  val p = path_of(root, "tools/record-gen/tables.json", empty, "")
  val () = text_free(empty)
  val got = read_whole(p)
  val () = path_free(p)
in
  case+ got of
  | ~WholeNotRead(e) => let
      val () = print_string("error: ")
      val () = print_string($F.io_error_text(e))
      val () = print_string(": cannot read tools/record-gen/tables.json\n")
    in false end
  | ~WholeRead(buf, len) =>
    if len <= 0 then let
      val () = $A.free<byte>(buf)
      val () = println! ("error: tools/record-gen/tables.json is empty")
    in false end
    else let
      val @(frozen, borrowed) = $A.freeze<byte>(buf)
      val @(text, after) = $A.borrow_split<byte>(frozen, borrowed, len)
      val read = tables_of_json(text, len)
      val () = $A.drop<byte>(frozen, $A.borrow_join<byte>(frozen, text, after))
      val () = $A.free<byte>($A.thaw<byte>(frozen))
    in
      case+ read of
      | ~TablesNotRead() => let
          val () = println! ("error: tools/record-gen/tables.json is not the tables' shape (about, substitutes, kinds, releases)")
        in false end
      | ~TablesRead(ts) => let
          val ok = _each(root, ts, write)
          val () = tables_free(ts)
        in ok end
    end
end
