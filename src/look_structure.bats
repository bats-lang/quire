(* look_structure -- where a look puts a screen's way back, a sheet's
   dismissal and a menu's last item (quire#1336, keyword: look structure) *)

#target wasm begin

#include "share/atspre_staload.hats"

staload "ui.sats"
staload "look.sats"

(* Material's structure is the app's own: a pushed screen's bar has an
   arrow and its title after it, a dialog or a note is left at its foot, a
   panel by a cross, a menu by Close. Apple's is the HIG's (read
   2026-12-30, developer.apple.com/design/human-interface-guidelines):

   * Toolbars: "Use the standard Back and Close buttons", the standard
     symbol (the chevron) with no label that says Back, the title in the
     middle;
   * Sheets: "the Done button belongs on the trailing edge" of the sheet's
     top bar, and Toolbars: "Use the prominent style for key actions such
     as Done or Submit";
   * Action sheets: Cancel is "at the bottom of the action sheet".

   Only which element holds a control, its words and its symbol differ. A
   control has one id, made in the slot the structure gives it, so what
   answers a click (the listener of the layer it is in), what focuses it and
   what Back closes are the same in every look, and the listener table has
   no entry more. In the DOM the control stands where it is seen, so the
   order of the focus is the order on the screen *)
#pub datatype structure = MaterialStructure | HigStructure

(* Every look has a structure: one with no line here does not type-check *)
#pub fn structure_of (worn: look): structure

implement structure_of (worn) =
  case+ worn of
  | Material() => MaterialStructure()
  | Hig() => HigStructure()
  | Adwaita() => MaterialStructure()
  | Fluent() => MaterialStructure()

(* The structure the elements stand in: structure_build's first *)
val _standing = ref<structure>(MaterialStructure())

#pub fn structure_standing (): structure

implement structure_standing () = !_standing

(* A sheet's dismissal of words: at the foot in Material, and Done at the
   head's trailing end in Apple's *)
fn _words_dismissal {head_len,foot_len,id_len:pos | head_len < 256; foot_len < 256; id_len < 256}{class_len:pos | class_len < 256}
  (structure: structure, head: string head_len, foot: string foot_len, id: string id_len, class_name: string class_len, kind: dismiss_kind): void = let
  val () = ui_clear(head)
  val () = ui_clear(foot)
in
  case+ structure of
  | MaterialStructure() => ui_text_btn(foot, id, class_name, dismiss_label(kind))
  | HigStructure() => ui_text_btn(head, id, "btn btn-p done", dismiss_label(DismissScreen()))
end

(* A panel's dismissal: a cross named name in Material *)
fn _panel_dismissal {slot_len,id_len,name_len:pos | slot_len < 256; id_len < 256; name_len < 256}
  (structure: structure, slot: string slot_len, id: string id_len, name: string name_len): void = let
  val () = ui_clear(slot)
in
  case+ structure of
  | MaterialStructure() => ui_icon_btn(slot, id, "ibtn", IcClose(), name)
  | HigStructure() => ui_text_btn(slot, id, "btn btn-p done", dismiss_label(DismissScreen()))
end

(* A menu's last item, which leaves it with nothing done *)
fn _menu_end {slot_len,id_len:pos | slot_len < 256; id_len < 256} (structure: structure, slot: string slot_len, id: string id_len): void = let
  val () = ui_clear(slot)
in
  case+ structure of
  | MaterialStructure() => ui_menuitem(slot, id, dismiss_label(DismissSheet()))
  | HigStructure() => ui_menuitem(slot, id, dismiss_label(DismissQuestion()))
end

(* The book menu has no Close in Material: a tap outside it, Escape and
   Back leave it. An action sheet always has its Cancel; the click on it
   is one on no action (quire.bats), which closes the menu *)
fn _book_menu_end (structure: structure): void = let
  val () = ui_clear("card-menu-end")
in
  case+ structure of
  | MaterialStructure() => ()
  | HigStructure() => ui_menuitem("card-menu-end", "card-menu-cancel", dismiss_label(DismissQuestion()))
end

(* A note's sheet has no title in Material; Apple's bar names what it
   is over *)
fn _note_title (structure: structure): void =
  case+ structure of
  | MaterialStructure() => let
      val () = ui_clear("footnote-title")
    in ui_show("footnote-title", false) end
  | HigStructure() => let
      val () = ui_text("footnote-title", "Footnote")
    in ui_show("footnote-title", true) end

fn _back_icon (structure: structure): icon =
  case+ structure of
  | MaterialStructure() => IcBack()
  | HigStructure() => IcPrev()

(* The book search's cross, or Done: its header is made again for each
   search (app_book_search) *)
#pub fn structure_search_close (): void

implement structure_search_close () = _panel_dismissal(!_standing, "search-close-slot", "search-close", "Close search")

fn _put_backs (structure: structure): void = let
  val back = _back_icon(structure)
  val () = ui_icon_set("settings-back", back)
  val () = ui_icon_set("sync-back", back)
  val () = ui_icon_set("dictionaries-back", back)
  val () = ui_icon_set("words-back", back)
  val () = ui_icon_set("review-back", back)
  val () = ui_icon_set("about-back", back)
  val () = ui_icon_set("shelf-back", back)
  val () = ui_icon_set("catalogue-back", back)
  val () = ui_icon_set("back-to-library", back)
in
  (* Book info's says where it goes; Apple's chevron is the stylesheet's
     (structure_rules), so the name is the word alone (WCAG 2.5.3) *)
  case+ structure of
  | MaterialStructure() => ui_text("book-info-back", "\xE2\x86\x90 Library")
  | HigStructure() => ui_text("book-info-back", "Library")
end

fn _put_dismissals (structure: structure): void = let
  val () = !_standing := structure
  val () = _words_dismissal(structure, "collections-head-slot", "collections-foot-slot", "collections-done", "btn btn-p", DismissScreen())
  val () = _words_dismissal(structure, "stats-head-slot", "stats-foot-slot", "stats-done", "btn btn-p", DismissScreen())
  val () = _words_dismissal(structure, "bookshelf-head-slot", "bookshelf-foot-slot", "bookshelf-done", "btn btn-p", DismissScreen())
  val () = _words_dismissal(structure, "catalogues-head-slot", "catalogues-foot-slot", "catalogues-done", "btn btn-p", DismissScreen())
  val () = _words_dismissal(structure, "dictionary-head-slot", "dictionary-foot-slot", "dictionary-close", "btn", DismissSheet())
  val () = _words_dismissal(structure, "footnote-head-slot", "footnote-foot-slot", "footnote-close", "btn", DismissSheet())
  val () = _note_title(structure)
  (* the reading settings' stands at the head in both *)
  val () = (case+ structure of
    | MaterialStructure() => let
        val () = ui_class("typography-close", "btn")
      in ui_text("typography-close", dismiss_label(DismissSheet())) end
    | HigStructure() => let
        val () = ui_class("typography-close", "btn btn-p done")
      in ui_text("typography-close", dismiss_label(DismissScreen())) end)
  val () = _panel_dismissal(structure, "contents-close-slot", "contents-close", "Close")
  val () = _panel_dismissal(structure, "annotations-close-slot", "annotations-close", "Close")
  val () = _panel_dismissal(structure, "catalogue-close-slot", "catalogue-close", "Close catalogue")
  val () = structure_search_close()
  val () = _menu_end(structure, "library-menu-end", "menu-close")
  val () = _menu_end(structure, "sort-menu-end", "sort-menu-done")
  val () = _menu_end(structure, "collection-menu-end", "collection-menu-done")
in _book_menu_end(structure) end

(* Fills the slots of the elements just made; each back item is made with
   Material's arrow (the Sync screen's is made after this) *)
#pub fn structure_build (): void

implement structure_build () = _put_dismissals(MaterialStructure())

fn _put (structure: structure): void = let
  val () = _put_backs(structure)
in _put_dismissals(structure) end

(* The look worn is worn: its structure takes the standing one's place.
   A change of another setting shows the look again, so where the structure
   stands already nothing is made again, and a control that has the focus
   keeps it *)
#pub fn structure_show (worn: look): void

implement structure_show (worn) =
  case+ (structure_of(worn), !_standing) of
  | (MaterialStructure(), MaterialStructure()) => ()
  | (HigStructure(), HigStructure()) => ()
  | (MaterialStructure(), HigStructure()) => _put(MaterialStructure())
  | (HigStructure(), MaterialStructure()) => _put(HigStructure())

(* fixture: look-structure *)

end (* #target wasm *)
