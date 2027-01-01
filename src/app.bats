(* app -- the app's elements, made once at startup *)

#target wasm begin

#include "share/atspre_staload.hats"
#use array as A

staload "ui.sats"
staload "style.sats"
staload "size_rules.sats"
staload "book_rules.sats"
staload "ruler_rules.sats"
staload "bookshelf_rules.sats"
staload "look_rules.sats"
staload "look_structure.sats"
staload BAPP = "wasm.bats-packages.dev/bridge/src/app.sats"
staload "version.sats"

(* The gestures the first book teaches (#384): each has its words, so a
   gesture added without them does not type-check *)
datatype gesture = TapSides | TapMiddle

fn gesture_hint (gesture: gesture): [text_len:pos | text_len < 256] string text_len =
  case+ gesture of
  | TapSides() => "Tap the sides to turn pages. "
  | TapMiddle() => "Tap the middle for the menu."

(* Where the hint lies: in a band the page's text keeps clear of, the top
   one (above the first line, the status bar's inset away) or the bottom
   one (the footer's); there is no case for the page's middle *)
datatype hint_band = TopBand | BottomBand

fn hint_band (): hint_band = TopBand()

fn hint_class (band: hint_band): [class_len:pos | class_len < 256] string class_len =
  case+ band of
  | TopBand() => "hint hint-top"
  | BottomBand() => "hint hint-bottom"

fn _hide {id_len:pos | id_len < 256} (id: string id_len): void = ui_show(id, false)

(* Where the way out of a screen, a sheet or a menu stands is the look's
   (look_structure.bats, keyword: look structure): _slot is an empty place
   it can be made in, and _head a sheet's title and the slot beside it, which
   is a bar in Apple's look alone. Neither makes a box in Material's *)
fn _slot {parent_len,id_len:pos | parent_len < 256; id_len < 256} (parent: string parent_len, id: string id_len): void = ui_el(parent, id, TSpan, "slot")

fn _head {parent_len,id_len:pos | parent_len < 256; id_len < 256} (parent: string parent_len, id: string id_len): void = ui_el(parent, id, TDiv, "mhd")

(* Whether the line that describes a switch is drawn (quire#592, keyword
   switch-note): a row is the label alone and its description is read out
   only, unless the row says NoteFooter, so a visible line is a decision
   made at the row and a case a reviewer sees *)
datatype switch_note = NoteHidden | NoteFooter

fn switch_note_class (note: switch_note): [class_len:pos | class_len < 256] string class_len =
  case+ note of
  | NoteHidden() => "sabout readout"
  | NoteFooter() => "sabout"

(* Each element made again to reset it is made only here, so each id is
   made at one place (tests/static/ids.py) *)

(* The import controls' file inputs, with no file chosen: the bar's
   (an icon button) and the empty library's (a button of words); both
   are always there and the library shows the one that fits (quire#404,
   #375), so a picked file is never lost to a control being made again *)
#pub fn app_import_input (): void
implement app_import_input () = let
  val () = ui_clear("import-button")
  val () = ui_clear("empty-import")
  val () = ui_file_input_icon("import-button", "import-file", IcAdd(), "Import EPUB", ".epub,application/epub+zip", true)
in ui_file_input("empty-import", "empty-import-file", "Import EPUB", ".epub,application/epub+zip", true) end

(* The Settings screen's backup file input, with no file chosen *)
#pub fn app_backup_input (): void
implement app_backup_input () =
  ui_file_input("settings-restore", "backup-file", "Restore backup", ".json,application/json", false)

(* The annotations panel's Import, with no file chosen: a file of annotations another reading system made, a Readium
   annotation set, what epub.js's reader kept, or KOReader's book settings or JSON export (quire#904, keyword: cfi-import) *)
#pub fn app_annotations_input (): void
implement app_annotations_input () =
  ui_file_input("annotations-import", "annotations-file", "Import", ".annotation,.json,.lua,application/json,application/rd-annotations+json", false)

(* The dictionaries' file input, with no file chosen: a dictionary's
   files are picked together *)
#pub fn app_dictionary_input (): void
implement app_dictionary_input () =
  ui_file_input("dictionary-import", "dictionary-file", "Import dictionary", ".ifo,.idx,.dict,.dz,.syn", true)

(* The fields that add a catalogue, empty: its name and its address *)
#pub fn app_catalogue_form (): void
implement app_catalogue_form () = let
  val () = ui_clear("catalogue-form")
  val () = ui_form_field("catalogue-form", "catalogue-name-label", "catalogue-name", FormName, "mname", "Catalogue name", "Project Gutenberg")
in ui_form_field("catalogue-form", "catalogue-address-label", "catalogue-address", FormUrl, "mname", "Catalogue URL", "https://example.com/opds") end

(* The catalogue's search field, empty, and its button *)
#pub fn app_catalogue_search (): void
implement app_catalogue_search () = let
  val () = ui_clear("catalogue-search-bar")
  val () = ui_field("catalogue-search-bar", "catalogue-search", FSearch, "search", "Search the catalogue")
in ui_text_btn("catalogue-search-bar", "catalogue-search-go", "btn", "Search") end

(* The library's search field, empty, and its (hidden) clear button *)
#pub fn app_library_search (): void
implement app_library_search () = let
  val () = ui_clear("library-search-box")
  val () = ui_field("library-search-box", "library-search", FSearch, "search", "Search the library")
  val () = ui_icon_btn("library-search-box", "library-search-clear", "ibtn sclear", IcClose, "Clear search")
in _hide("library-search-clear") end

(* The book search's field, empty, and its close button *)
#pub fn app_book_search (): void
implement app_book_search () = let
  val () = ui_clear("search-header")
  val () = ui_field("search-header", "search-field", FSearch, "search", "Search in book")
  val () = _slot("search-header", "search-close-slot")
in structure_search_close() end

(* The library view: toolbar, import progress, the list of books and the
   empty-library message *)
fn _library (): void = let
  val () = ui_el("bats-root", "library", TDiv, "lib")
  val () = ui_role("library", RMain)
  (* a shelf's own screen (Hidden, Archived, Trash; quire#404): a back
     button and its name, in place of the bar while it is shown *)
  val () = ui_el("library", "shelf-header", TDiv, "bar")
  val () = ui_icon_btn("shelf-header", "shelf-back", "ibtn", IcBack, "Back")
  val () = ui_el("shelf-header", "shelf-title", TH1, "ttl")
  val () = ui_text("shelf-title", "Hidden")
  (* the same menu as the library's: the other shelves are one entry
     away. Empty Trash is on the Trash's own screen, beside its heading,
     and only while it holds something (as Drive's Trash has its Empty
     trash, quire#385) *)
  val () = ui_icon_btn("shelf-header", "shelf-more", "ibtn", IcMore, "More options")
  val () = _hide("shelf-header")
  (* one row: the name, Import, the sort and view menu, the overflow
     menu (quire#376, #404: Material 3's top app bar, a title and up to
     three actions) *)
  val () = ui_el("library", "library-bar", TDiv, "bar")
  val () = ui_el("library-bar", "library-title", TH1, "ttl")
  val () = ui_text("library-title", "Quire")
  val () = ui_el("library-bar", "import-button", TDiv, "ibtn")
  val () = ui_icon_btn("library-bar", "sort-menu-button", "ibtn", IcSort, "Sort and view")
  (* the library's other actions, Settings first: Material's overflow
     menu, not a gear, which would say it goes straight to Settings
     (quire#333) *)
  val () = ui_icon_btn("library-bar", "library-menu-button", "ibtn", IcMore, "More options")
  val () = ui_el("library-bar", "library-search-box", TDiv, "sfield")
  val () = app_library_search()
  (* on iOS Safari (the stylesheet shows it only there), once the
     library has a book: installing is how its books are kept *)
  val () = ui_el("library", "install-hint", TDiv, "ihint")
  val () = ui_role("install-hint", RStatus)
  val () = ui_add("install-hint", "install-hint-text", TSpan)
  val () = ui_text("install-hint-text", "Add Quire to your Home Screen to keep your books: tap Share, then Add to Home Screen.")
  val () = ui_text_btn("install-hint", "install-hint-dismiss", "btn", "Got it")
  (* import progress *)
  val () = ui_el("library", "import-progress", TDiv, "imp")
  val () = ui_role("import-progress", RStatus)
  val () = ui_el("import-progress", "import-count", TDiv, "imp-n")
  val () = ui_el("import-progress", "import-status", TDiv, "imp-s")
  val () = ui_el("import-progress", "import-bar", TDiv, "imp-bar")
  val () = ui_el("import-bar", "import-fill", TDiv, "imp-fill")
  val () = _hide("import-progress")
  (* the view: which books, and as a list or a grid of covers *)
  val () = ui_el("library", "library-view", TDiv, "lview")
  val () = ui_el("library-view", "filter-books", TDiv, "seg")
  val () = ui_named("filter-books", NGroup, "Show")
  (* the four filters wrap two and two, never three and one (library-screen:
     two kinds of control, aligned) *)
  val () = ui_el("filter-books", "filter-books-first", TDiv, "segpair")
  val () = ui_text_btn("filter-books-first", "filter-books-all", "sbtn", "All")
  val () = ui_text_btn("filter-books-first", "filter-unread", "sbtn", "Unread")
  val () = ui_el("filter-books", "filter-books-second", TDiv, "segpair")
  val () = ui_text_btn("filter-books-second", "filter-reading", "sbtn", "Reading")
  val () = ui_text_btn("filter-books-second", "filter-finished", "sbtn", "Finished")
  (* the Trash's heading: what it holds and how much room, that it is
     kept until emptied, and Empty beside it (quire#385) *)
  val () = ui_el("library-view", "trash-panel", TDiv, "tpanel")
  val () = ui_el("trash-panel", "trash-head", TDiv, "thead")
  val () = ui_el("trash-head", "trash-summary", TDiv, "tsum")
  val () = ui_el("trash-head", "trash-head-actions", TDiv, "tacts")
  val () = _hide("trash-head")
  (* the reader's collections: one button naming the collection shown,
     once there is one, opening the collection menu (library-screen) *)
  val () = ui_text_btn("library-view", "collection-button", "btn cpick", "Collection: ")
  val () = ui_el("collection-button", "collection-current", TSpan, "cval")
  val () = ui_el("collection-button", "collection-caret", TSpan, "ccaret")
  val () = ui_text("collection-caret", "\xE2\x96\xBE")
  val () = ui_attr("collection-caret", AHidden, "true")
  val () = _hide("collection-button")
  (* the dictionaries in the Trash, under its books (dictionary.bats) *)
  val () = ui_el("trash-panel", "trash-dictionaries", TDiv, "sfields")
  val () = ui_el("trash-dictionaries", "trash-dictionaries-title", TDiv, "a11yg")
  val () = ui_text("trash-dictionaries-title", "Dictionaries in the Trash")
  val () = ui_add("trash-dictionaries", "trash-dictionaries-list", TDiv)
  val () = _hide("trash-dictionaries")
  (* the book last opened and not finished *)
  val () = ui_el("library", "continue-reading", TDiv, "cont")
  val () = ui_named("continue-reading", NRegion, "Continue reading")
  val () = ui_el("continue-reading", "continue-title", TDiv, "conth")
  val () = ui_text("continue-title", "Continue reading")
  val () = ui_el("continue-reading", "continue-list", TDiv, "list")
  val () = _hide("continue-reading")
  (* the books *)
  val () = ui_el("library", "book-list", TDiv, "list")
  val () = ui_named("book-list", NRegion, "Books")
  val () = ui_el("library", "library-empty", TDiv, "empty")
  (* an empty library offers what to do (#375): import a book, or get
     free ones from a catalogue *)
  val () = ui_el("library", "library-empty-actions", TDiv, "eacts")
  val () = ui_el("library-empty-actions", "empty-import", TDiv, "btn btn-p")
  val () = ui_text_btn("library-empty-actions", "empty-catalogues", "btn", "Get free books")
  (* a reader who has Quire on another device is told how books and
     places come over: sync (quire#501) *)
  val () = ui_text_btn("library-empty-actions", "empty-sync", "btn", "Sync with another device")
  val () = _hide("library-empty-actions")
  (* when the library could not be read for a reason a second read could
     change (the failure's HOPE, ui_try_again_show) *)
  val () = ui_text_btn("library", "library-try-again", "btn btn-p", "Try again")
  val () = _hide("library-try-again")
  val () = app_import_input()
in ui_text("library-empty", "No books yet. Import an EPUB file to start reading, or get free books from a catalogue.") end

(* The book menu (its More button, a right-click or a long press on a
   card) *)
fn _context_menu (): void = let
  val () = ui_el("bats-root", "card-menu", TDiv, "ovl")
  val () = ui_el("card-menu", "card-menu-box", TDiv, "menu")
  val () = ui_named("card-menu-box", NMenu, "Book menu")
  (* a book in the Trash is restored from its first item (quire#385) *)
  val () = ui_menuitem("card-menu-box", "card-menu-restore", "Restore")
  (* grouped, as Material 3's menus group by a divider: reading and what
     is known of the book; filing it; and, set apart, taking it out of
     view (quire#386) *)
  val () = ui_menuitem("card-menu-box", "card-menu-read", "Read")
  val () = ui_menuitem("card-menu-box", "card-menu-info", "Book info")
  val () = ui_menuitem("card-menu-box", "card-menu-collections", "Collections")
  (* the want-to-read mark, put and taken off here; its words say which (keyword: bookshelf) *)
  val () = ui_menuitem("card-menu-box", "card-menu-want", "Add to Want to read")
  val () = ui_el("card-menu-box", "card-menu-divider", TDiv, "msep")
  val () = ui_role("card-menu-divider", RSeparator)
  val () = ui_menuitem("card-menu-box", "card-menu-hide", "Hide")
  val () = ui_menuitem("card-menu-box", "card-menu-archive", "Archive")
  val () = ui_removal_item("card-menu-box", "card-menu-trash", RemoveToTrash())
  val () = _slot("card-menu-box", "card-menu-end")
in _hide("card-menu") end

(* A book's collections: a toggle for each, and a new one *)
fn _collections (): void = let
  val () = ui_el("bats-root", "collections-menu", TDiv, "ovl")
  val () = ui_el("collections-menu", "collections-box", TDiv, "menu")
  val () = ui_labelled("collections-box", NDialog, "collections-title")
  val () = _head("collections-box", "collections-head")
  val () = ui_el("collections-head", "collections-title", TDiv, "mtitle")
  val () = ui_text("collections-title", "Collections")
  val () = _slot("collections-head", "collections-head-slot")
  val () = ui_el("collections-box", "collections-none", TDiv, "cnone")
  val () = ui_text("collections-none", "No collections yet")
  val () = ui_el("collections-box", "collections-list", TDiv, "seg cseg")
  val () = ui_text_btn("collections-box", "collections-new", "btn", "New collection")
  val () = _slot("collections-box", "collections-foot-slot")
in _hide("collections-menu") end

(* A labelled number of the reading statistics *)
fn _stat {row_id_len,label_id_len,value_id_len:pos | row_id_len < 256; label_id_len < 256; value_id_len < 256}{label_len:pos | label_len < 256}
  (row_id: string row_id_len, label_id: string label_id_len, value_id: string value_id_len, label: string label_len): void = let
  val () = ui_el("stats-box", row_id, TDiv, "srow")
  val () = ui_add(row_id, label_id, TSpan)
  val () = ui_text(label_id, label)
in ui_add(row_id, value_id, TB) end

(* The reading statistics: the time read today, this week, the days
   read in a row and the books finished this year, and the daily goal *)
fn _stats (): void = let
  val () = ui_el("bats-root", "stats-panel", TDiv, "ovl")
  val () = ui_el("stats-panel", "stats-box", TDiv, "menu")
  val () = ui_labelled("stats-box", NDialog, "stats-title")
  val () = _head("stats-box", "stats-head")
  val () = ui_el("stats-head", "stats-title", TDiv, "mtitle")
  val () = ui_text("stats-title", "Reading statistics")
  val () = _slot("stats-head", "stats-head-slot")
  val () = _stat("stats-today-row", "stats-today-label", "stats-today", "Today")
  val () = _stat("stats-week-row", "stats-week-label", "stats-week", "Last 7 days")
  val () = _stat("stats-streak-row", "stats-streak-label", "stats-streak", "Days in a row")
  val () = _stat("stats-finished-row", "stats-finished-label", "stats-finished", "Finished this year")
  val () = ui_el("stats-box", "stats-goal-title", TDiv, "a11yg")
  val () = ui_text("stats-goal-title", "Daily goal")
  val () = ui_el("stats-box", "stats-goal", TDiv, "seg")
  val () = ui_named("stats-goal", NGroup, "Daily goal")
  val () = ui_text_btn("stats-goal", "stats-goal-off", "sbtn", "Off")
  val () = ui_text_btn("stats-goal", "stats-goal-10", "sbtn", "10 min")
  val () = ui_text_btn("stats-goal", "stats-goal-20", "sbtn", "20 min")
  val () = ui_text_btn("stats-goal", "stats-goal-30", "sbtn", "30 min")
  val () = ui_text_btn("stats-goal", "stats-goal-60", "sbtn", "1 h")
  val () = _slot("stats-box", "stats-foot-slot")
in _hide("stats-panel") end

(* The bookshelf (keyword: bookshelf): a shelf of the spines of the books
   read and one of the books wanted (library.bats fills them), and the
   shelf's look the reader chooses, kept with the settings *)
fn _bookshelf (): void = let
  val () = ui_el("bats-root", "bookshelf-panel", TDiv, "ovl")
  val () = ui_el("bookshelf-panel", "bookshelf-box", TDiv, "menu shelfbox look-dark")
  val () = ui_labelled("bookshelf-box", NDialog, "bookshelf-title")
  val () = _head("bookshelf-box", "bookshelf-head")
  val () = ui_el("bookshelf-head", "bookshelf-title", TDiv, "mtitle")
  val () = ui_text("bookshelf-title", "Bookshelf")
  val () = _slot("bookshelf-head", "bookshelf-head-slot")
  val () = ui_el("bookshelf-box", "bookshelf-read-title", TDiv, "a11yg")
  val () = ui_text("bookshelf-read-title", "Read")
  val () = ui_list("bookshelf-box", "bookshelf-read", "shelfrow")
  val () = ui_el("bookshelf-box", "bookshelf-want-title", TDiv, "a11yg")
  val () = ui_text("bookshelf-want-title", "Want to read")
  val () = ui_list("bookshelf-box", "bookshelf-want", "shelfrow")
  val () = ui_el("bookshelf-box", "bookshelf-look-title", TDiv, "a11yg")
  val () = ui_text("bookshelf-look-title", "Shelf")
  val () = ui_el("bookshelf-box", "bookshelf-look", TDiv, "seg")
  val () = ui_named("bookshelf-look", NGroup, "Shelf")
  val () = ui_text_btn("bookshelf-look", "bookshelf-look-dark", "sbtn", "Dark wood")
  val () = ui_text_btn("bookshelf-look", "bookshelf-look-pale", "sbtn", "Pale wood")
  val () = ui_text_btn("bookshelf-look", "bookshelf-look-painted", "sbtn", "Painted")
  val () = _slot("bookshelf-box", "bookshelf-foot-slot")
in _hide("bookshelf-panel") end

(* The dictionaries Look up reads without a connection: each one's
   name and language with Remove, and the import of another (its
   language chosen first, then its files) *)
fn _dictionaries (): void = let
  (* a screen like Sync's and Settings' (#389): a row that ends in a
     chevron opens a screen, never a dialog *)
  val () = ui_el("bats-root", "dictionaries-panel", TDiv, "info")
  val () = ui_labelled("dictionaries-panel", NDialog, "dictionaries-title")
  val () = ui_screen_bar("dictionaries-panel", "dictionaries-bar", "dictionaries-back", "dictionaries-title", "Dictionaries")
  val () = ui_el("dictionaries-panel", "dictionaries-box", TDiv, "info-in")
  val () = ui_el("dictionaries-box", "dictionaries-none", TDiv, "cnone")
  val () = ui_text("dictionaries-none", "No dictionaries yet")
  val () = ui_el("dictionaries-box", "dictionaries-list", TDiv, "sgroup")
  val () = ui_el("dictionaries-box", "dictionary-language-row", TDiv, "srow")
  val () = ui_el("dictionary-language-row", "dictionary-language-label", TSpan, "slabel")
  val () = ui_text("dictionary-language-label", "Language")
  val () = ui_field("dictionary-language-row", "dictionary-language", FChoice, "ssel", "Dictionary language")
  val () = ui_el("dictionaries-box", "dictionary-import", TDiv, "btn")
  val () = app_dictionary_input()
  val () = ui_el("dictionaries-box", "dictionaries-status", TDiv, "cnone")
  val () = ui_role("dictionaries-status", RStatus)
in _hide("dictionaries-panel") end

(* The words looked up: a screen of the ones kept, with tabs, a book filter and rows (keyword: vocabulary) *)
fn _words_screen (): void = let
  val () = ui_el("bats-root", "words-screen", TDiv, "info")
  val () = ui_labelled("words-screen", NDialog, "words-title")
  val () = ui_screen_bar("words-screen", "words-bar", "words-back", "words-title", "Words")
  val () = ui_el("words-screen", "words-box", TDiv, "info-in")
  val () = ui_el("words-box", "words-tabs", TDiv, "seg")
  val () = ui_named("words-tabs", NGroup, "Words shown")
  val () = ui_text_btn("words-tabs", "words-tab-learning", "sbtn", "Learning")
  val () = ui_text_btn("words-tabs", "words-tab-mastered", "sbtn", "Mastered")
  val () = ui_el("words-box", "words-book-row", TDiv, "srow")
  val () = ui_el("words-book-row", "words-book-label", TSpan, "slabel")
  val () = ui_text("words-book-label", "Book")
  val () = ui_field("words-book-row", "words-book", FChoice, "ssel", "Book")
  val () = ui_el("words-box", "words-actions", TDiv, "srow")
  val () = ui_named("words-actions", NGroup, "Words actions")
  val () = ui_text_btn("words-actions", "words-review", "btn btn-p", "Review")
  val () = ui_text_btn("words-actions", "words-share", "btn", "Share as CSV")
  val () = ui_el("words-box", "words-status", TDiv, "sabout")
  val () = ui_role("words-status", RStatus)
  val () = ui_el("words-box", "words-none", TDiv, "cnone")
  val () = ui_text_long("words-none", "No words yet. Select a word in a book and use Look up; it is kept here with its sentence.")
  val () = ui_el("words-box", "words-list", TDiv, "sgroup")
  val () = ui_el("words-box", "words-more", TDiv, "sabout")
  val () = ui_text_long("words-more", "More words are not shown here. Choose a book to see them.")
in _hide("words-screen") end

(* The review of the words that are due (keyword: vocabulary) *)
fn _review_screen (): void = let
  val () = ui_el("bats-root", "review-screen", TDiv, "info")
  val () = ui_labelled("review-screen", NDialog, "review-title")
  val () = ui_screen_bar("review-screen", "review-bar", "review-back", "review-title", "Review")
  val () = ui_el("review-screen", "review-box", TDiv, "info-in")
  val () = ui_el("review-box", "review-progress", TDiv, "sabout")
  val () = ui_role("review-progress", RStatus)
  val () = ui_el("review-box", "review-card", TDiv, "sgroup")
  val () = ui_el("review-card", "review-word", TDiv, "mtitle")
  val () = ui_el("review-card", "review-sentence", TDiv, "snip")
  val () = ui_el("review-box", "review-empty", TDiv, "cnone")
  val () = ui_text_long("review-empty", "Nothing is due. Words come back to be reviewed on the schedule Got it and Forgot set.")
  val () = ui_el("review-box", "review-buttons", TDiv, "mbtns")
  val () = ui_text_btn("review-buttons", "review-show", "btn btn-p", "Show definition")
  val () = ui_text_btn("review-buttons", "review-forgot", "btn", "Forgot")
  val () = ui_text_btn("review-buttons", "review-known", "btn btn-p", "Got it")
in _hide("review-screen") end

(* A word looked up in a dictionary, over the page: the headword, its
   article (as text), the dictionary's name, the same word looked up
   online, and Close *)
fn _dictionary (): void = let
  val () = ui_el("bats-root", "dictionary-panel", TDiv, "sheet")
  val () = ui_named("dictionary-panel", NModal, "Dictionary")
  val () = _head("dictionary-panel", "dictionary-head")
  val () = ui_el("dictionary-head", "dictionary-word", TDiv, "mtitle")
  val () = _slot("dictionary-head", "dictionary-head-slot")
  val () = ui_el("dictionary-panel", "dictionary-article", TDiv, "fntext dart")
  val () = ui_el("dictionary-panel", "dictionary-source", TDiv, "hstyle")
  val () = ui_el("dictionary-panel", "dictionary-bar", TDiv, "srow sfoot")
  val () = ui_link_out("dictionary-bar", "dictionary-online", "btn linkout", "Look up online")
  val () = ui_el("dictionary-bar", "dictionary-spacer", TSpan, "grow")
  val () = _slot("dictionary-bar", "dictionary-foot-slot")
in _hide("dictionary-panel") end

(* The OPDS catalogues books are got from: each one's name, opening
   it, and Remove; and another added by its name and address *)
fn _catalogues (): void = let
  val () = ui_el("bats-root", "catalogues-panel", TDiv, "ovl")
  val () = ui_el("catalogues-panel", "catalogues-box", TDiv, "menu")
  val () = ui_labelled("catalogues-box", NDialog, "catalogues-title")
  val () = _head("catalogues-box", "catalogues-head")
  val () = ui_el("catalogues-head", "catalogues-title", TDiv, "mtitle")
  val () = ui_text("catalogues-title", "Catalogues")
  val () = _slot("catalogues-head", "catalogues-head-slot")
  val () = ui_el("catalogues-box", "catalogues-none", TDiv, "cnone")
  val () = ui_text("catalogues-none", "No catalogues yet")
  val () = ui_add("catalogues-box", "catalogues-list", TDiv)
  val () = ui_el("catalogues-box", "catalogue-form", TDiv, "cform")
  val () = ui_named("catalogue-form", NGroup, "Add catalogue")
  val () = app_catalogue_form()
  val () = ui_text_btn("catalogues-box", "catalogue-add", "btn", "Add catalogue")
  val () = ui_el("catalogues-box", "catalogues-status", TDiv, "cnone")
  val () = ui_role("catalogues-status", RStatus)
  val () = _slot("catalogues-box", "catalogues-foot-slot")
in _hide("catalogues-panel") end

(* A catalogue, browsed: Back to the page before, the page's title and
   Close; its search, what it says (loading, or why it cannot be read),
   its entries, and its next and previous pages *)
fn _catalogue (): void = let
  val () = ui_el("bats-root", "catalogue-panel", TDiv, "panel")
  val () = ui_labelled("catalogue-panel", NDialog, "catalogue-title")
  val () = ui_el("catalogue-panel", "catalogue-header", TDiv, "ph")
  val () = ui_icon_btn("catalogue-header", "catalogue-back", "ibtn", IcBack, "Back")
  val () = ui_el("catalogue-header", "catalogue-title", TSpan, "grow")
  val () = _slot("catalogue-header", "catalogue-close-slot")
  val () = ui_el("catalogue-panel", "catalogue-search-bar", TDiv, "sbar")
  val () = app_catalogue_search()
  val () = ui_el("catalogue-panel", "catalogue-status", TDiv, "snav")
  val () = ui_role("catalogue-status", RStatus)
  val () = ui_el("catalogue-panel", "catalogue-list", TDiv, "plist")
  val () = ui_named("catalogue-list", NRegion, "Entries")
  val () = ui_el("catalogue-panel", "catalogue-pages", TDiv, "snav")
  val () = ui_text_btn("catalogue-pages", "catalogue-previous", "btn", "Previous")
  val () = ui_text_btn("catalogue-pages", "catalogue-next", "btn", "Next")
in _hide("catalogue-panel") end

(* The library menu (the bar's overflow, More options, quire#333):
   Settings first, About Quire beside it, then the library's other
   screens *)
fn _library_menu (): void = let
  val () = ui_el("bats-root", "library-menu", TDiv, "ovl")
  val () = ui_el("library-menu", "library-menu-box", TDiv, "menu")
  val () = ui_named("library-menu-box", NMenu, "Library menu")
  val () = ui_menuitem("library-menu-box", "menu-settings", "Settings")
  (* sync is the way to a new phone, so it is two taps from the library
     (the menu, then Sync), not three through Settings (quire#501) *)
  val () = ui_menuitem("library-menu-box", "menu-sync", "Sync")
  (* next to Settings, as About is under Settings' own *)
  val () = ui_menuitem("library-menu-box", "menu-about", "About Quire")
  val () = ui_menuitem("library-menu-box", "menu-catalogues", "Catalogues")
  val () = ui_menuitem("library-menu-box", "menu-stats", "Reading statistics")
  (* the books read and wanted, as spines on a shelf (keyword: bookshelf) *)
  val () = ui_menuitem("library-menu-box", "menu-bookshelf", "Bookshelf")
  (* the words looked up, kept with their sentence (keyword: vocabulary) *)
  val () = ui_menuitem("library-menu-box", "menu-words", "Words")
  (* the shelves apart from the library, each a screen of its own (#404) *)
  val () = ui_menuitem("library-menu-box", "menu-hidden", "Hidden")
  val () = ui_menuitem("library-menu-box", "menu-archived", "Archived")
  val () = ui_menuitem("library-menu-box", "menu-trash", "Trash")
  (* shown only while the browser offers to install the app, whose
     offer a click asks for (platform.bats) *)
  val () = ui_menuitem("library-menu-box", "menu-install", "Install Quire")
  val () = _hide("menu-install")
  val () = _slot("library-menu-box", "library-menu-end")
in _hide("library-menu") end

(* The sort and view menu (the bar's Sort and view, quire#377, #404):
   the order the books are in and how they are laid out, each group's
   current choice checked *)
fn _sort_menu (): void = let
  val () = ui_el("bats-root", "sort-menu", TDiv, "ovl")
  val () = ui_el("sort-menu", "sort-menu-box", TDiv, "menu")
  val () = ui_named("sort-menu-box", NMenu, "Sort and view")
  val () = ui_el("sort-menu-box", "sort-by-group", TDiv, "mgroup")
  val () = ui_named("sort-by-group", NGroup, "Sort by")
  val () = ui_el("sort-by-group", "sort-by-title", TDiv, "mhead")
  val () = ui_text("sort-by-title", "Sort by")
  val () = ui_menu_choice("sort-by-group", "sort-last-opened", "Last opened")
  val () = ui_menu_choice("sort-by-group", "sort-title", "Title")
  val () = ui_menu_choice("sort-by-group", "sort-author", "Author")
  val () = ui_menu_choice("sort-by-group", "sort-date-added", "Date added")
  val () = ui_menu_choice("sort-by-group", "sort-series", "Series")
  val () = ui_el("sort-menu-box", "view-as-group", TDiv, "mgroup")
  val () = ui_named("view-as-group", NGroup, "View as")
  val () = ui_el("view-as-group", "view-as-title", TDiv, "mhead")
  val () = ui_text("view-as-title", "View as")
  val () = ui_menu_choice("view-as-group", "view-list", "List")
  val () = ui_menu_choice("view-as-group", "view-grid", "Grid")
  val () = _slot("sort-menu-box", "sort-menu-end")
in _hide("sort-menu") end

(* A switch, a row of its own (in parent): a button named by its label
   alone (a toggle, aria-pressed off at first), holding a drawn track and
   its knob (decorative, hidden from assistive technology; the stylesheet
   moves the knob and fills the track when it is pressed), and the text
   that describes it (quire#300), which the button points to and which
   is drawn only when the row's note says NoteFooter (quire#592, keyword
   switch-note) *)
fn _switch_row {parent_len,row_len,button_len,track_len,knob_len,about_len:pos | parent_len < 256; row_len < 256; button_len < 256; track_len < 256; knob_len < 256; about_len < 256}
  {label_len,text_len:pos | label_len < 256; text_len < 256}
  (parent: string parent_len, row: string row_len, button: string button_len, track: string track_len,
   knob: string knob_len, about: string about_len, label: string label_len, text: string text_len,
   note: switch_note): void = let
  val () = ui_el(parent, row, TDiv, "srow stack")
  val () = ui_text_btn(row, button, "sbtn switch", label)
  val () = ui_attr(button, APressed, "false")
  val () = ui_el(button, track, TSpan, "track")
  val () = ui_attr(track, AHidden, "true")
  val () = ui_el(track, knob, TSpan, "knob")
  val () = ui_el(row, about, TSpan, switch_note_class(note))
  val () = ui_text(about, text)
in ui_attr(button, ADescribedBy, about) end

(* The collection menu (the library's Collection button, library-screen):
   which collection is shown, with the current one checked, and the
   Rename and Delete of the one shown *)
fn _collection_menu (): void = let
  val () = ui_el("bats-root", "collection-menu", TDiv, "ovl")
  val () = ui_el("collection-menu", "collection-menu-box", TDiv, "menu")
  val () = ui_named("collection-menu-box", NMenu, "Collection")
  val () = ui_el("collection-menu-box", "collection-menu-list", TDiv, "mgroup")
  val () = ui_named("collection-menu-list", NGroup, "Show collection")
  val () = ui_el("collection-menu-box", "collection-menu-actions", TDiv, "mgroup")
  val () = ui_el("collection-menu-actions", "collection-menu-divider", TDiv, "msep")
  val () = ui_role("collection-menu-divider", RSeparator)
  val () = ui_menuitem("collection-menu-actions", "collection-rename", "Rename collection")
  val () = ui_menuitem("collection-menu-actions", "collection-delete", "Delete collection")
  val () = _slot("collection-menu-box", "collection-menu-end")
in _hide("collection-menu") end

(* fixture: the-settings-screen-opened-from-the *)
(* The Settings screen, opened from the library menu:
   one screen of groups, each complex area a screen of its own opened
   from a row that says its state (Android's settings pattern). Sync
   (its row says whether it is on and how the last sync went, from
   sync_summary_show), the dictionaries, the backup (exported, or one
   restored), the daily reading goal (the statistics panel has it too),
   and the resets, each offered back by the Undo toast *)
fn _settings_screen (): void = let
  val () = ui_el("bats-root", "settings-screen", TDiv, "info")
  val () = ui_labelled("settings-screen", NDialog, "settings-title")
  val () = ui_screen_bar("settings-screen", "settings-bar", "settings-back", "settings-title", "Settings")
  val () = ui_el("settings-screen", "settings-box", TDiv, "info-in")
  (* the groups (#380; Android's settings): a heading and one card, each
     row of a card the whole width of it, its name, a line of what it is
     or its state, and a chevron *)
  val () = ui_el("settings-box", "settings-data-title", TDiv, "a11yg")
  val () = ui_text("settings-data-title", "Sync and dictionaries")
  val () = ui_el("settings-box", "settings-data", TDiv, "cardgroup")
  (* sync: its screen, and its state *)
  val () = ui_nav_row("settings-data", "settings-sync-row", "settings-sync", "settings-sync-state", "Sync", "Off")
  val () = ui_role("settings-sync-state", RStatus)
  (* the dictionaries' screen *)
  val () = ui_nav_row("settings-data", "settings-dictionaries-row", "settings-dictionaries", "settings-dictionaries-about",
    "Dictionaries", "Offline lookup for the words you select")
  (* the words looked up are kept, with their sentence, in Words (keyword: vocabulary) *)
  val () = _switch_row("settings-data", "settings-words-row", "settings-words-keep", "settings-words-keep-track",
    "settings-words-keep-knob", "settings-words-keep-about", "Keep the words I look up", "Saves each word with its sentence, to review in Words", NoteHidden())
  (* the backup *)
  val () = ui_el("settings-box", "settings-data-about", TDiv, "sabout")
  val () = ui_text_long("settings-data-about", "Moving to a new phone? Sync keeps your places, shelves and notes the same on your devices; a backup below holds them in a file. Neither holds the books' files: keep your EPUB files.")
  val () = ui_el("settings-box", "settings-backup-title", TDiv, "a11yg")
  val () = ui_text("settings-backup-title", "Backup")
  val () = ui_el("settings-box", "settings-backup", TDiv, "srow")
  val () = ui_named("settings-backup", NGroup, "Backup")
  val () = ui_text_btn("settings-backup", "settings-export-backup", "btn", "Export backup")
  val () = ui_el("settings-backup", "settings-restore", TDiv, "btn")
  val () = app_backup_input()
  (* what a backup holds, in the browser and in the app alike: the
     books' files are not in it *)
  val () = ui_el("settings-box", "settings-backup-note", TDiv, "sabout")
  val () = ui_text_long("settings-backup-note", "A backup holds your settings, places, shelves, collections, notes and reading log, not the books' files: keep your EPUB files. Restoring one can be undone.")
  (* in a browser, whether it keeps the books, once that is known
     (platform.bats): a backup does not hold them (quire#333) *)
  val () = ui_el("settings-box", "settings-storage", TDiv, "sabout")
  val () = _hide("settings-storage")
  (* what the library holds that cannot be read (#374), shown only then *)
  val () = ui_el("settings-box", "settings-aside", TDiv, "srow")
  val () = ui_named("settings-aside", NGroup, "Records Quire cannot read")
  val () = ui_el("settings-aside", "settings-aside-text", TDiv, "sabout")
  val () = ui_role("settings-aside-text", RStatus)
  val () = ui_text_btn("settings-aside", "settings-set-aside", "btn", "Set aside unreadable records")
  val () = _hide("settings-aside")
  (* the daily reading goal *)
  val () = ui_el("settings-box", "settings-goal-title", TDiv, "a11yg")
  val () = ui_text("settings-goal-title", "Reading goal")
  val () = ui_el("settings-box", "settings-goal", TDiv, "seg")
  val () = ui_named("settings-goal", NGroup, "Daily reading goal")
  val () = ui_text_btn("settings-goal", "settings-goal-off", "sbtn", "Off")
  val () = ui_text_btn("settings-goal", "settings-goal-10", "sbtn", "10 min")
  val () = ui_text_btn("settings-goal", "settings-goal-20", "sbtn", "20 min")
  val () = ui_text_btn("settings-goal", "settings-goal-30", "sbtn", "30 min")
  val () = ui_text_btn("settings-goal", "settings-goal-60", "sbtn", "1 h")
  (* the About screen, above the resets (they are the last thing, and
     the Undo toast that follows one is over nothing else) *)
  val () = ui_el("settings-box", "settings-about-title", TDiv, "a11yg")
  val () = ui_text("settings-about-title", "About")
  val () = ui_el("settings-box", "settings-about-group", TDiv, "cardgroup")
  val () = ui_nav_row("settings-about-group", "settings-about-row", "settings-about", "settings-about-summary",
    "About Quire", "Version, home page, privacy policy and terms")
  (* the resets, named by what they reset, each with a line, each
     offered back by the Undo toast *)
  val () = ui_el("settings-box", "settings-reset-title", TDiv, "a11yg")
  val () = ui_text("settings-reset-title", "Reset")
  val () = ui_el("settings-box", "settings-reset", TDiv, "cardgroup")
  val () = ui_named("settings-reset", NGroup, "Reset")
  val () = ui_el("settings-reset", "settings-reset-settings-row", TDiv, "srow stack")
  val () = ui_text_btn("settings-reset-settings-row", "settings-reset-settings", "btn", "Reset reading settings")
  val () = ui_el("settings-reset-settings-row", "settings-reset-settings-about", TSpan, "sabout")
  val () = ui_text_long("settings-reset-settings-about", "Puts every setting of the reading settings sheet (theme, text, page, turning, screen, reading aloud) back to what it was at first. Your books stay.")
  val () = ui_el("settings-reset", "settings-factory-reset-row", TDiv, "srow stack")
  val () = ui_text_btn("settings-factory-reset-row", "settings-factory-reset", "btn", "Remove all books")
  val () = ui_el("settings-factory-reset-row", "settings-factory-reset-about", TSpan, "sabout")
  val () = ui_text_long("settings-factory-reset-about", "Moves every book to the Trash and resets the settings. Undo brings them back.")
in _hide("settings-screen") end

(* A link of the About screen to one of the pages published beside the
   app (homepage/, by deploy.yml): path, relative to the app's own
   address, in a browser, so the app is the same wherever it is served
   (quire#217); in the Android app, whose own address is the device's,
   the published page's https address, which the WebView hands to the
   system's browser *)
fn _about_page {id_len,label_len:pos | id_len < 256; label_len < 256}{path_len,address_len:pos | path_len < 240; address_len < 240}
  (id: string id_len, label: string label_len, path: string path_len, address: string address_len): void =
  if $BAPP.is_native_platform() then ui_link_out_https("about-links", id, "btn linkout", label, address)
  else ui_link_out_path("about-links", id, "btn linkout", label, path)

(* The About screen, opened from Settings, the same in the web app and
   the Android app: the app's name, what it is, and links out of the app
   to its home page, privacy policy and terms. The pages are
   published beside the app but are not the app's: the service worker
   leaves them to the network. A link out opens in a new tab on the web;
   on Android the WebView hands an address outside the app to the
   system's browser *)
fn _about_screen (): void = let
  val () = ui_el("bats-root", "about-screen", TDiv, "info")
  val () = ui_labelled("about-screen", NDialog, "about-title")
  val () = ui_screen_bar("about-screen", "about-bar", "about-back", "about-title", "About Quire")
  val () = ui_el("about-screen", "about-box", TDiv, "info-in")
  val () = ui_el("about-box", "about-text", TDiv, "sabout")
  val () = ui_text_long("about-text", "Quire, an EPUB reader. Your books and reading data are kept on this device.")
  (* the version, as a bug report should give it (#219) *)
  val () = ui_el("about-box", "about-version-row", TDiv, "srow")
  val () = ui_add("about-version-row", "about-version-label", TSpan)
  val () = ui_text("about-version-label", "Version")
  val () = ui_add("about-version-row", "about-version", TB)
  val @(version_text, version_len) = quire_version_text()
  val () = ui_text_buf("about-version", version_text, version_len)
  (* the details of the last unexpected error, for a report, once one
     has happened (shown when About opens, `_about_open`) *)
  val () = ui_text_btn("about-box", "about-error-copy", "btn", "Copy last error details")
  val () = _hide("about-error-copy")
  val () = ui_el("about-box", "about-links", TDiv, "sfields")
  val () = ui_named("about-links", NGroup, "Links")
  val () = _about_page("about-home", "Home page", "homepage/", "bats-lang.github.io/quire/homepage/")
  val () = _about_page("about-privacy", "Privacy policy", "homepage/privacy.html", "bats-lang.github.io/quire/homepage/privacy.html")
  val () = _about_page("about-terms", "Terms of service", "homepage/terms.html", "bats-lang.github.io/quire/homepage/terms.html")
in _hide("about-screen") end

(* The dialog: its buttons' labels and tones are set when it opens *)
fn _modal (): void = let
  val () = ui_el("bats-root", "dialog", TDiv, "ovl")
  val () = ui_el("dialog", "dialog-box", TDiv, "mbox")
  val () = ui_labelled("dialog-box", NModal, "dialog-title")
  val () = ui_el("dialog-box", "dialog-title", TDiv, "mtitle")
  val () = ui_add("dialog-box", "dialog-text", TDiv)
  val () = ui_field("dialog-box", "dialog-note", FText, "mta", "Note")
  val () = _hide("dialog-note")
  val () = ui_add("dialog-box", "dialog-name-box", TDiv)
  val () = _hide("dialog-name-box")
  val () = ui_el("dialog-box", "dialog-buttons", TDiv, "mbtns")
  val () = ui_text_btn("dialog-buttons", "dialog-button1", "btn", "-")
  val () = ui_text_btn("dialog-buttons", "dialog-button2", "btn btn-p", "-")
in _hide("dialog") end

(* The error banner, over the library and the reader alike, until it is
   dismissed; the copy status, apart from the Undo toast (notice.bats);
   and the offer of a new version *)
fn _notices (): void = let
  val () = ui_el("bats-root", "error-banner", TDiv, "banner")
  val () = ui_role("error-banner", RAlert)
  val () = ui_add("error-banner", "error-text", TSpan)
  val () = ui_text_btn("error-banner", "error-copy", "btn", "Copy details")
  val () = _hide("error-copy")
  val () = ui_link_out_https("error-banner", "error-report", "btn linkout", "Report", "github.com/bats-lang/quire/issues")
  val () = _hide("error-report")
  val () = ui_text_btn("error-banner", "error-reopen", "btn", "Reopen Quire")
  val () = _hide("error-reopen")
  val () = ui_icon_btn("error-banner", "error-dismiss", "ibtn", IcClose, "Dismiss")
  val () = _hide("error-banner")
  (* and the same in words, read out (book-edge) *)
  val () = ui_el("bats-root", "edge-status", TDiv, "toast tedge")
  val () = ui_role("edge-status", RStatus)
  val () = _hide("edge-status")
  val () = ui_el("bats-root", "copy-status", TDiv, "toast tcopy")
  val () = ui_role("copy-status", RStatus)
  val () = _hide("copy-status")
  (* a new version is served: it is offered, never forced (quire.bats'
     _build_watch) *)
  val () = ui_el("bats-root", "update-toast", TDiv, "toast tnew")
  val () = ui_role("update-toast", RStatus)
  val () = ui_add("update-toast", "update-text", TSpan)
  val () = ui_text("update-text", "A new version of Quire is ready.")
  val () = ui_text_btn("update-toast", "update-reload", "btn", "Reload")
  val () = ui_icon_btn("update-toast", "update-dismiss", "ibtn", IcClose, "Dismiss")
in _hide("update-toast") end

(* The Undo toast: what was just done, and a way back *)
fn _undo_toast (): void = let
  val () = ui_el("bats-root", "undo-toast", TDiv, "toast")
  val () = ui_role("undo-toast", RStatus)
  val () = ui_add("undo-toast", "undo-text", TSpan)
  val () = ui_text_btn("undo-toast", "undo-button", "btn", "Undo")
  val () = ui_icon_btn("undo-toast", "undo-dismiss", "ibtn", IcClose, "Dismiss")
in _hide("undo-toast") end

(* A labelled row of the book info view *)
fn _row {row_id_len,label_id_len:pos | row_id_len < 256; label_id_len < 256}{label_len:pos | label_len < 256} (row_id: string row_id_len, label_id: string label_id_len, label: string label_len): void = let
  val () = ui_el("book-info-inner", row_id, TDiv, "irow")
  val () = ui_add(row_id, label_id, TSpan)
  val () = ui_text(label_id, label)
in end

(* The book info view *)
fn _info (): void = let
  val () = ui_el("bats-root", "book-info", TDiv, "info")
  val () = ui_named("book-info", NDialog, "Book info")
  val () = ui_el("book-info", "book-info-inner", TDiv, "info-in")
  val () = ui_text_btn("book-info-inner", "book-info-back", "btn", "\xE2\x86\x90 Library")
  val () = ui_img("book-info-inner", "book-info-cover", "icov")
  val () = ui_el("book-info-inner", "book-info-title", TDiv, "it")
  (* the author on the page's own ground, not .ba's, which is the card's *)
  val () = ui_el("book-info-inner", "book-info-author", TDiv, "info-author")
  val () = ui_text_btn("book-info-inner", "book-info-read", "btn btn-p", "Read")
  val () = _row("info-series-row", "info-series-label", "Series")
  val () = ui_add("info-series-row", "info-series", TB)
  val () = _row("info-progress-row", "info-progress-label", "Progress")
  val () = ui_add("info-progress-row", "info-progress", TB)
  val () = _row("info-added-row", "info-added-label", "Added")
  val () = ui_add("info-added-row", "info-added", TB)
  val () = _row("info-last-read-row", "info-last-read-label", "Last read")
  val () = ui_add("info-last-read-row", "info-last-read", TB)
  val () = _row("info-size-row", "info-size-label", "Size")
  val () = ui_add("info-size-row", "info-size", TB)
  val () = _row("info-time-row", "info-time-label", "Time read")
  val () = ui_add("info-time-row", "info-time", TB)
  val () = _row("info-speed-row", "info-speed-label", "Speed")
  val () = ui_add("info-speed-row", "info-speed", TB)
  (* the book's accessibility metadata (lib_a11y_show) *)
  val () = ui_el("book-info-inner", "book-info-a11y", TDiv, "a11y")
  val () = ui_named("book-info-a11y", NRegion, "Accessibility")
  val () = ui_el("book-info-a11y", "book-info-a11y-title", TDiv, "a11yt")
  val () = ui_text("book-info-a11y-title", "Accessibility")
  val () = ui_el("book-info-a11y", "book-info-a11y-list", TDiv, "a11yl")
  val () = ui_el("book-info-inner", "book-info-buttons", TDiv, "mbtns")
  val () = ui_text_btn("book-info-buttons", "book-info-hide", "btn", "Hide")
  val () = ui_text_btn("book-info-buttons", "book-info-archive", "btn", "Archive")
  val () = ui_removal_button("book-info-buttons", "book-info-trash", RemoveToTrash())
in _hide("book-info") end

(* The reader: its bars, the content, the scrubber, the selection
   toolbar and the back-after-a-jump button *)
fn _reader (): void = let
  val () = ui_el("bats-root", "reader", TDiv, "rv")
  val () = ui_role("reader", RMain)
  val () = ui_el("reader", "reader-top-bar", TDiv, "top")
  val () = ui_named("reader-top-bar", NNavigation, "Book")
  val () = ui_icon_btn("reader-top-bar", "back-to-library", "ibtn", IcBack, "Back to library")
  val () = ui_el("reader-top-bar", "chapter-title", TDiv, "ctitle")
  val () = ui_role("chapter-title", RHeading)
  val () = ui_icon_btn("reader-top-bar", "bookmark-button", "ibtn", IcBookmark, "Bookmark this page")
  val () = ui_attr("bookmark-button", APressed, "false")
  val () = ui_icon_btn("reader-top-bar", "search-button", "ibtn", IcSearch, "Search in book")
  val () = ui_el("reader", "page", TDiv, "caf")
  (* shown (by the typography's style) exactly when a screen shows two
     columns, so the reader can tell *)
  val () = ui_el("reader", "spread-probe", TDiv, "sprobe")
  val () = ui_attr("page", ATabindex, "0")
  (* the page turn's gesture region (quire.bats's PAGE_REGION) *)
  val () = ui_attr("page", AGestureRegion, "1")
  val () = ui_named("page", NDocument, "Page")
  (* a page turn (reader.bats): the shade over the incoming page, and
     over it the page being left, a copy of the page in turn-sheet,
     sliding off; both shown only while a page turns, decorative, and
     taps go through them to the page *)
  val () = ui_el("reader", "turn-shade", TDiv, "shade")
  val () = ui_attr("turn-shade", AHidden, "true")
  val () = _hide("turn-shade")
  (* a turn refused at the book's first or last page (reader.bats, book-edge): a bar on the edge pushed against *)
  val () = ui_el("reader", "book-edge", TDiv, "edge")
  val () = ui_attr("book-edge", AHidden, "true")
  val () = _hide("book-edge")
  (* page-turn is laid out even while no page turns (idle: hidden), so
     the copy kept in it is ready for a turn (reader.bats) *)
  val () = ui_el("reader", "page-turn", TDiv, "turn idle")
  val () = ui_attr("page-turn", AHidden, "true")
  val () = ui_el("page-turn", "turn-sheet", TDiv, "leaf")
  val () = ui_el("page-turn", "turn-gap", TDiv, "tgap")
  (* the running footer, shown while the bars are hidden; what it says
     the page indicator (a status) says too, so it is not read out *)
  (* a bookmarked page's mark in the page's top-right corner, which
     shows while the bars are hidden (annot_star, #388): drawn, not read
     out (the star in the top bar says it) *)
  (* the reading ruler (keyword: reading ruler): drawn, never read out, taking no tap *)
  val () = ui_el("reader", "ruler", TDiv, "ruler")
  val () = ui_attr("ruler", AHidden, "true")
  val () = ui_el("ruler", "ruler-before", TDiv, "ruler-veil ruler-before")
  val () = ui_el("ruler", "ruler-band", TDiv, "ruler-band")
  val () = ui_el("ruler", "ruler-after", TDiv, "ruler-veil ruler-after")
  val () = ui_el("reader", "bookmark-mark", TDiv, "bmk")
  val () = ui_attr("bookmark-mark", AHidden, "true")
  val () = ui_el("reader", "footer", TDiv, "foot")
  val () = ui_attr("footer", AHidden, "true")
  val () = ui_el("footer", "footer-title", TSpan, "pgt")
  val () = ui_el("footer", "footer-readout", TSpan, "rdo")
  val () = ui_el("footer", "footer-book", TSpan, "pgn")
  val () = ui_el("footer", "footer-page", TSpan, "pgn")
  val () = ui_text_btn("reader", "jump-back", "pback", "\xE2\x86\xA9 Back")
  val () = _hide("jump-back")
  (* the first book's hint on turning pages: read out as it shows, and
     taps go through it to the page *)
  val () = ui_el("reader", "turn-hint", TDiv, hint_class(hint_band()))
  val () = ui_role("turn-hint", RStatus)
  val () = ui_el("turn-hint", "turn-hint-sides", TSpan, "hint-part")
  val () = ui_text("turn-hint-sides", gesture_hint(TapSides()))
  val () = ui_el("turn-hint", "turn-hint-middle", TSpan, "hint-part")
  val () = ui_text("turn-hint-middle", gesture_hint(TapMiddle()))
  val () = _hide("turn-hint")
  (* scrolled, the chapter's last screen goes on to the next *)
  val () = ui_text_btn("reader", "next-chapter", "pback nextch", "Next chapter \xE2\x86\x92")
  val () = _hide("next-chapter")
  val () = ui_el("reader", "selection-toolbar-floor", TDiv, "seltbfloor")
  val () = ui_el("reader", "selection-toolbar", TDiv, "seltb")
  val () = ui_named("selection-toolbar", NToolbar, "Selection")
  (* the first row: Highlight (in the style last used, drawn as a
     swatch), then what is used most; More turns it into the second
     (quire#378) *)
  val () = ui_el("selection-toolbar", "selection-primary", TDiv, "seltbrow")
  val () = ui_text_btn("selection-primary", "selection-highlight", "btn hlmark hl-yellow", "Highlight")
  val () = ui_text_btn("selection-primary", "selection-note", "btn", "Note")
  val () = ui_text_btn("selection-primary", "selection-copy", "btn", "Copy")
  (* the selection looked up in a dictionary the reader imported, shown
     instead of the online one below when it has the word *)
  val () = ui_text_btn("selection-primary", "selection-define", "btn", "Look up")
  val () = _hide("selection-define")
  (* the selection looked up in a dictionary of the book's language (its
     href follows the selection) *)
  val () = ui_link_out("selection-primary", "selection-lookup", "btn linkout", "Look up online")
  (* shared, cited by the book (sharing.bats), where the platform
     shares *)
  val () = ui_text_btn("selection-primary", "selection-share", "btn", "Share")
  val () = _hide("selection-share")
  (* the second row: a swatch for each highlight style, each one tap
     (named by style_label, as the annotations list names it), then
     Search and, where the platform speaks, Read aloud *)
  val () = ui_el("selection-toolbar", "selection-overflow", TDiv, "seltbrow")
  val () = ui_swatch_btn("selection-overflow", "selection-yellow", "swatch swatch-yellow", style_label(Yellow()))
  val () = ui_swatch_btn("selection-overflow", "selection-orange", "swatch swatch-orange", style_label(Orange()))
  val () = ui_swatch_btn("selection-overflow", "selection-underlined", "swatch swatch-under", style_label(Underlined()))
  val () = ui_text_btn("selection-overflow", "selection-search", "btn", "Search")
  (* read aloud from the selection (read_aloud.bats), where the
     platform speaks *)
  val () = ui_text_btn("selection-overflow", "selection-read", "btn", "Read from here")
  val () = _hide("selection-read")
  val () = _hide("selection-overflow")
  val () = ui_icon_btn("selection-toolbar", "selection-more", "btn", IcMore, "More")
  val () = ui_attr("selection-more", AExpanded, "false")
  val () = _hide("selection-toolbar")
  (* the bottom bar, in two rows (#274): the progress row (where the
     page is, "6 of 40 in chapter · 1%", over the scrubber, with the
     page turns at its ends) and the tools row, its buttons spread
     evenly *)
  val () = ui_el("reader", "reader-bottom-bar", TDiv, "bot")
  val () = ui_named("reader-bottom-bar", NToolbar, "Page controls")
  val () = ui_el("reader-bottom-bar", "progress-label", TDiv, "plab")
  val () = ui_el("progress-label", "page-indicator", TDiv, "pinfo")
  val () = ui_named("page-indicator", NStatus, "Page")
  val () = ui_el("page-indicator", "indicator-title", TSpan, "pgt")
  (* " · page ", which a phone's bar has no room for, nor for the title:
     there they are left to screen readers, and the title is in the top
     bar *)
  val () = ui_el("page-indicator", "indicator-label", TSpan, "pgw")
  val () = ui_el("page-indicator", "indicator-pages", TSpan, "pgn")
  (* between the place and the percentage; not read out *)
  val () = ui_el("progress-label", "progress-separator", TSpan, "psep")
  val () = ui_attr("progress-separator", AHidden, "true")
  val () = ui_text("progress-separator", "\xC2\xB7")
  val () = ui_el("progress-label", "scrubber-percent", TSpan, "pct")
  (* a chapter at a time, shown where there is a chapter to go to (#388) *)
  val () = ui_icon_btn("reader-bottom-bar", "chapter-previous", "ibtn pchprev", IcPhrasePrevious, "Previous chapter")
  val () = _hide("chapter-previous")
  val () = ui_icon_btn("reader-bottom-bar", "previous-page", "ibtn pprev", IcPrev, "Previous page")
  (* scrubber *)
  val () = ui_el("reader-bottom-bar", "scrubber", TDiv, "scr")
  val () = ui_el("scrubber", "scrubber-track", TDiv, "trk")
  val () = ui_named("scrubber-track", NSlider, "Place in book")
  val () = ui_el("scrubber-track", "scrubber-line", TDiv, "trk-l")
  val () = ui_el("scrubber-track", "scrubber-fill", TDiv, "trk-f")
  val () = ui_add("scrubber-track", "scrubber-ticks", TDiv)
  val () = ui_el("scrubber-track", "scrubber-thumb", TDiv, "thumb")
  val () = ui_el("scrubber-track", "scrubber-tip", TDiv, "tip")
  val () = ui_role("scrubber-tip", RTooltip)
  val () = _hide("scrubber-tip")
  val () = ui_icon_btn("reader-bottom-bar", "next-page", "ibtn pnext", IcNext, "Next page")
  val () = ui_icon_btn("reader-bottom-bar", "chapter-next", "ibtn pchnext", IcPhraseNext, "Next chapter")
  val () = _hide("chapter-next")
  val () = ui_el("reader-bottom-bar", "tools-row", TDiv, "tools")
  val () = ui_icon_btn("tools-row", "contents-button", "ibtn", IcContents, "Contents")
  val () = ui_icon_btn("tools-row", "typography-button", "ibtn", IcFont, "Reading settings")
  val () = ui_icon_btn("tools-row", "annotations-button", "ibtn", IcNotes, "Annotations")
  (* read aloud from the page shown, or paused (read_aloud.bats), shown
     only where the platform speaks *)
  val () = ui_icon_btn("tools-row", "read-aloud", "ibtn", IcSpeak, "Read aloud")
  val () = ui_attr("read-aloud", APressed, "false")
  val () = _hide("read-aloud")
  (* a book with Media Overlays is read aloud by its own narration
     instead (narration.bats): its controls, shown only for such a book
     (the reader's _narration_offered) *)
  val () = ui_el("tools-row", "narration-controls", TDiv, "ngrp")
  val () = ui_named("narration-controls", NGroup, "Narration")
  val () = ui_icon_btn("narration-controls", "narration-toggle", "ibtn", IcSpeak, "Read aloud")
  val () = ui_attr("narration-toggle", APressed, "false")
  val () = ui_icon_btn("narration-controls", "narration-previous", "ibtn", IcPhrasePrevious, "Previous phrase")
  val () = ui_icon_btn("narration-controls", "narration-next", "ibtn", IcPhraseNext, "Next phrase")
  (* shown inside a table, list, figure or aside, named for it *)
  val () = ui_text_btn("narration-controls", "narration-leave", "ibtn nleave", "Skip table")
  val () = _hide("narration-leave")
  val () = _hide("narration-controls")
  (* what plays the narration: no controls of its own, and not read out *)
  val () = ui_audio("reader", "narration")
in _hide("reader") end

(* The contents panel: the book's table of contents and its bookmarks *)
fn _toc (): void = let
  val () = ui_el("bats-root", "contents-panel", TDiv, "panel")
  val () = ui_named("contents-panel", NModal, "Contents")
  val () = ui_el("contents-panel", "contents-header", TDiv, "ph")
  val () = ui_el("contents-header", "contents-tabs", TSpan, "tabs")
  val () = ui_named("contents-tabs", NTablist, "Contents and bookmarks")
  val () = ui_tab("contents-tabs", "contents-tab", "Contents", "contents-list", true)
  val () = ui_tab("contents-tabs", "bookmarks-tab", "Bookmarks", "bookmarks-list", false)
  (* the print pages, for a book that lists them *)
  val () = ui_tab("contents-tabs", "pages-tab", "Pages", "pages-list", false)
  val () = _hide("pages-tab")
  val () = ui_el("contents-header", "contents-spacer", TSpan, "grow")
  val () = _slot("contents-header", "contents-close-slot")
  (* the way back from a jump, kept past the button's 10 s while there is
     a position to go back to (reader_back_row) *)
  val () = ui_text_btn("contents-panel", "contents-back", "pi", "Back to where you were")
  val () = _hide("contents-back")
  val () = ui_el("contents-panel", "contents-list", TDiv, "plist")
  val () = ui_labelled("contents-list", NTabpanel, "contents-tab")
  val () = ui_el("contents-panel", "bookmarks-list", TDiv, "plist")
  val () = ui_labelled("bookmarks-list", NTabpanel, "bookmarks-tab")
  val () = _hide("bookmarks-list")
  val () = ui_el("contents-panel", "pages-list", TDiv, "plist")
  val () = ui_labelled("pages-list", NTabpanel, "pages-tab")
  val () = _hide("pages-list")
in _hide("contents-panel") end

(* A choice of where taps turn pages, a line of its own: its button,
   holding a drawing of the page's zones (decorative, hidden from
   assistive technology: back the edge's tint, forward the accent),
   its name, and a line that says what each zone does, which is part of
   its name (quire.bats's _taps_describe writes it, the other way round
   for a book read right to left) *)
fn _tap_choice {id_len,map_len,class_len,label_len,about_len:pos | id_len < 256; map_len < 256; class_len < 256; label_len < 256; about_len < 256}
  {back_len,forward_len:pos | back_len < 256; forward_len < 256}
  (id: string id_len, map: string map_len, map_class: string class_len, label: string label_len,
   back: string back_len, forward: string forward_len, about: string about_len): void = let
  val () = ui_text_btn("taps-choice", id, "sbtn tapbtn", label)
  val () = ui_el(id, map, TSpan, map_class)
  val () = ui_attr(map, AHidden, "true")
  val () = ui_el(map, back, TSpan, "tzb")
  val () = ui_el(map, forward, TSpan, "tzf")
in ui_el(id, about, TSpan, "tapabout") end

(* A tab of the reading settings' sheet and the panel it shows: the
   panel is named by its tab, and only the chosen tab's is shown, the
   only one of them in the Tab order (quire.bats's _sheet_tab_choose:
   WAI-ARIA's tabs pattern, its focus moved by the arrow keys). The
   panels lie one over another in one cell (.tabpanels), so the sheet is
   as tall as its tallest tab and does not move as the tabs are switched
   (#301); one not chosen (.unchosen) keeps its room but is not seen,
   focused or read out *)
fn _sheet_tab {tab_len,label_len,panel_len:pos | tab_len < 256; label_len < 256; panel_len < 256}
  (tab: string tab_len, label: string label_len, panel: string panel_len, chosen: bool): void = let
  val () = ui_tab("typography-tabs", tab, label, panel, chosen)
  val () = ui_attr(tab, ATabindex, (if chosen then "0" else "-1"): [value_len:pos | value_len < 256] string value_len)
  val () = ui_el("typography-panels", panel, TDiv,
    (if chosen then "tabpanel" else "tabpanel unchosen"): [class_len:pos | class_len < 256] string class_len)
in ui_labelled(panel, NTabpanel, tab) end

(* The reading settings' sheet (#288): every reading setting, in named
   tabs within the one sheet, as Kindle's Aa menu has them (Themes,
   Font, Layout, More), so each is one tap away and nothing opens over
   the sheet. Look: how the text looks (the theme, the font, its size,
   its spacings, ruby, dimmed images). Page: how it is laid on the page
   (pages or scrolled, pages on screen, margins, justified,
   hyphenated) and the screen around it. Turning: how pages are turned,
   by taps and by the volume keys. Read aloud: its speed and voice, or
   a narrated book's. Reset to defaults, under them all, resets them
   all *)
fn _settings (): void = let
  val () = ui_el("bats-root", "typography-panel", TDiv, "sheet")
  val () = ui_named("typography-panel", NModal, "Reading settings")
  (* its head, held at its top as it scrolls (.shead): Close and the
     tabs are always in reach, in full screen too (#275) *)
  val () = ui_el("typography-panel", "typography-head", TDiv, "shead")
  val () = ui_el("typography-head", "typography-title", TSpan, "grow")
  val () = ui_text("typography-title", "Reading settings")
  val () = ui_text_btn("typography-head", "typography-close", "btn", dismiss_label(DismissSheet()))
  val () = ui_el("typography-head", "typography-tabs", TDiv, "tabs")
  val () = ui_named("typography-tabs", NTablist, "Reading settings")
  (* the tabs' panels, in one cell *)
  val () = ui_el("typography-panel", "typography-panels", TDiv, "tabpanels")
  val () = _sheet_tab("typography-look-tab", "Look", "typography-look", true)
  val () = _sheet_tab("typography-page-tab", "Page", "typography-page", false)
  val () = _sheet_tab("typography-turning-tab", "Turning", "typography-turning", false)
  (* where the platform speaks, or the book is narrated (the reader's
     _narration_offered, read_aloud.bats's aloud_offer) *)
  val () = _sheet_tab("typography-aloud-tab", "Read aloud", "typography-aloud", false)
  (* Look *)
  val () = ui_el("typography-look", "theme-row", TDiv, "srow stack")
  val () = ui_el("theme-row", "theme-label", TSpan, "slabel")
  val () = ui_text("theme-label", "Theme")
  val () = ui_el("theme-row", "theme-choice", TDiv, "seg themes")
  val () = ui_named("theme-choice", NGroup, "Theme")
  (* Auto follows the clock, so it has no palette of its own to draw; each
     fixed theme is a swatch of its palette (quire#501), its word shown and
     its name the word and "theme" (#863) *)
  val () = ui_text_btn("theme-choice", "theme-auto", "sbtn", "Auto")
  val () = ui_worded_swatch_btn("theme-choice", "theme-light", "themesw th-light", "Light", "Light theme")
  val () = ui_worded_swatch_btn("theme-choice", "theme-sepia", "themesw th-sepia", "Sepia", "Sepia theme")
  val () = ui_worded_swatch_btn("theme-choice", "theme-dark", "themesw th-dark", "Dark", "Dark theme")
  val () = ui_worded_swatch_btn("theme-choice", "theme-night", "themesw th-night", "Night", "Night theme")
  val () = ui_worded_swatch_btn("theme-choice", "theme-grey", "themesw th-grey", "Grey", "Grey theme")
  (* the chosen theme said in words (set by settings.bats's _show_controls) *)
  val () = ui_el("theme-row", "theme-current", TSpan, "sabout")
  (* the look the app wears: the device's, or Material, Apple's HIG,
     GNOME's Adwaita or Windows' Fluent whatever the device (quire#1334,
     quire#1434, quire#1433, keyword: platform look) *)
  val () = ui_el("typography-look", "design-row", TDiv, "srow")
  val () = ui_el("design-row", "design-label", TSpan, "slabel")
  val () = ui_text("design-label", "Design")
  val () = ui_el("design-row", "design-choice", TDiv, "seg")
  val () = ui_named("design-choice", NGroup, "Design")
  val () = ui_text_btn("design-choice", "design-device", "sbtn", "Device")
  val () = ui_text_btn("design-choice", "design-material", "sbtn", "Material")
  val () = ui_text_btn("design-choice", "design-apple", "sbtn", "Apple")
  val () = ui_text_btn("design-choice", "design-adwaita", "sbtn", "Adwaita")
  val () = ui_text_btn("design-choice", "design-fluent", "sbtn", "Fluent")
  val () = ui_el("typography-look", "font-row", TDiv, "srow stack")
  val () = ui_el("font-row", "font-label", TSpan, "slabel")
  val () = ui_text("font-label", "Font")
  val () = ui_el("font-row", "font-choice", TDiv, "seg fonts")
  val () = ui_named("font-choice", NGroup, "Font")
  val () = ui_text_btn("font-choice", "font-literata", "sbtn own-font-literata", "Literata")
  val () = ui_text_btn("font-choice", "font-inter", "sbtn own-font-inter", "Inter")
  (* a preference for some readers: not a fix for dyslexia (the evidence
     for such fonts is weak; letter spacing is the help that has it) *)
  val () = ui_text_btn("font-choice", "font-atkinson", "sbtn own-font-atkinson", "Atkinson")
  val () = ui_text_btn("font-choice", "font-book", "sbtn own-font-book", "Book")
  (* the sliders' rows: their sliders are made at the settings'
     values (set_sliders) *)
  val () = ui_el("typography-look", "size-row", TDiv, "srow")
  val () = ui_el("typography-look", "line-height-row", TDiv, "srow")
  val () = ui_el("typography-look", "paragraph-row", TDiv, "srow")
  val () = ui_el("typography-look", "letter-row", TDiv, "srow")
  val () = ui_el("typography-look", "word-row", TDiv, "srow")
  (* a ruby's annotations (furigana) shown or hidden: offered only once
     a chapter of the open book has shown a ruby (reader_ruby_forget,
     the reader's _ruby_mark) *)
  val () = ui_el("typography-look", "ruby-row", TDiv, "srow")
  val () = ui_el("ruby-row", "ruby-label", TSpan, "slabel")
  val () = ui_text("ruby-label", "Pronunciation (ruby)")
  val () = ui_el("ruby-row", "ruby-choice", TDiv, "seg")
  val () = ui_named("ruby-choice", NGroup, "Pronunciation over the characters (ruby)")
  val () = ui_text_btn("ruby-choice", "ruby-show", "sbtn", "Show")
  val () = ui_text_btn("ruby-choice", "ruby-hide", "sbtn", "Hide")
  val () = _hide("ruby-row")
  (* a book's images dimmed in the dark themes *)
  val () = _switch_row("typography-look", "dim-row", "dim-images-switch", "dim-images-track",
    "dim-images-knob", "dim-images-about", "Dim images in the dark themes", "Softens a book's pictures in the dark themes", NoteHidden())
  (* a book's sizes in proportion to the text size, or as its publisher set them (quire#431) *)
  val () = _switch_row("typography-look", "publisher-sizes-row", "publisher-sizes-switch", "publisher-sizes-track",
    "publisher-sizes-knob", "publisher-sizes-about", "Respect the publisher's sizes",
    "Off, your text size is the book's text size and its other sizes follow in proportion. On, the book keeps the sizes its publisher chose", NoteHidden())
  (* a book's own styles shown, under the reader's settings, or not (keyword: book styles) *)
  val () = _switch_row("typography-look", "book-styles-row", "book-styles-switch", "book-styles-track",
    "book-styles-knob", "book-styles-about", "Book's styles",
    "On, the book's own colours, fonts and layout show, with your text size, font, spacing and theme still winning. Off, the book is shown plainly", NoteHidden())
  (* the reading ruler's style, and its height where the style has one (keyword: reading ruler, #566) *)
  val () = ui_el("typography-look", "ruler-row", TDiv, "srow")
  val () = ui_el("ruler-row", "ruler-label", TSpan, "slabel")
  val () = ui_text("ruler-label", "Reading ruler")
  val () = ui_el("ruler-row", "ruler-choice", TDiv, "seg")
  val () = ui_named("ruler-choice", NGroup, "Reading ruler")
  val () = ui_text_btn("ruler-choice", "ruler-off", "sbtn", "Off")
  val () = ui_text_btn("ruler-choice", "ruler-underline", "sbtn", "Underline")
  val () = ui_text_btn("ruler-choice", "ruler-grey-bar", "sbtn", "Grey bar")
  val () = ui_text_btn("ruler-choice", "ruler-shade", "sbtn", "Shade")
  val () = ui_text_btn("ruler-choice", "ruler-lightbox", "sbtn", "Lightbox")
  val () = ui_el("typography-look", "ruler-lines-row", TDiv, "srow")
  val () = ui_el("ruler-lines-row", "ruler-lines-label", TSpan, "slabel")
  val () = ui_text("ruler-lines-label", "Ruler height")
  val () = ui_el("ruler-lines-row", "ruler-lines-choice", TDiv, "seg")
  val () = ui_named("ruler-lines-choice", NGroup, "Ruler height")
  val () = ui_text_btn("ruler-lines-choice", "ruler-lines-one", "sbtn", "1 line")
  val () = ui_text_btn("ruler-lines-choice", "ruler-lines-three", "sbtn", "3 lines")
  val () = ui_text_btn("ruler-lines-choice", "ruler-lines-five", "sbtn", "5 lines")
  val () = _hide("ruler-lines-row")
  (* Page: pages turned across, or the chapter scrolled down *)
  val () = ui_el("typography-page", "layout-row", TDiv, "srow")
  val () = ui_el("layout-row", "layout-label", TSpan, "slabel")
  val () = ui_text("layout-label", "Layout")
  val () = ui_el("layout-row", "layout-choice", TDiv, "seg")
  val () = ui_named("layout-choice", NGroup, "Layout")
  val () = ui_text_btn("layout-choice", "layout-pages", "sbtn", "Pages")
  val () = ui_text_btn("layout-choice", "layout-scroll", "sbtn", "Scroll")
  (* paged, one column a screen or two: a spread *)
  val () = ui_el("typography-page", "columns-row", TDiv, "srow")
  val () = ui_el("columns-row", "columns-label", TSpan, "slabel")
  val () = ui_text("columns-label", "Pages on screen")
  val () = ui_el("columns-row", "columns-choice", TDiv, "seg")
  val () = ui_named("columns-choice", NGroup, "Pages on screen")
  val () = ui_text_btn("columns-choice", "columns-auto", "sbtn", "Auto")
  val () = ui_text_btn("columns-choice", "columns-one", "sbtn", "One")
  val () = ui_text_btn("columns-choice", "columns-two", "sbtn", "Two")
  val () = ui_el("typography-page", "margins-row", TDiv, "srow")
  (* the text's alignment (justified, its lines' ends even, or ragged)
     and hyphenation, each a named group, so its buttons are announced
     with what they set *)
  val () = _switch_row("typography-page", "align-row", "justify-switch", "justify-track",
    "justify-knob", "justify-about", "Justify text", "Lines end evenly at both edges", NoteHidden())
  val () = _switch_row("typography-page", "hyphens-row", "hyphenation-switch", "hyphenation-track",
    "hyphenation-knob", "hyphenation-about", "Hyphenation", "Breaks long words at the end of a line", NoteHidden())
  (* the screen (quire#300): full screen, the rotation locked (as
     Kindle's Layout tab locks the orientation), and (in the Android
     app) the brightness, each a row of its own, shown only where it can
     be had (screen_controls.bats). Full screen and the lock are each a
     switch, its name and a drawn track whose knob moves when it is on
     (aria-pressed), with a line saying what it does; the brightness, a
     slider and a switch *)
  val () = ui_el("typography-page", "screen-row", TDiv, "sgroup")
  val () = _switch_row("screen-row", "screen-fullscreen-row", "screen-fullscreen", "screen-fullscreen-track",
    "screen-fullscreen-knob", "screen-fullscreen-about", "Full screen while reading", "Hides the status and navigation bars while you read; the menus and the library show them", NoteHidden())
  val () = _switch_row("screen-row", "screen-lock-row", "screen-lock", "screen-lock-track",
    "screen-lock-knob", "screen-lock-about", "Lock rotation", "Keeps the page in its current orientation when the device turns", NoteHidden())
  (* a slider that dims or brightens the screen as it moves (quire#392:
     a select of percentages could not be seen before it was chosen), and
     a switch for the device's own, as Kindle's "Use system brightness"
     and Moon+ Reader's brightness slider with its system checkbox have:
     its own brightness while Quire is shown, or the device's, never the
     device's setting changed *)
  val () = ui_el("screen-row", "screen-brightness-row", TDiv, "srow stack")
  val () = ui_el("screen-brightness-row", "screen-brightness-slider", TDiv, "srow")
  val () = ui_el("screen-brightness-row", "screen-brightness-about", TSpan, "sabout")
  val () = ui_text("screen-brightness-about", "Changes the screen only while Quire is open")
  val () = _switch_row("screen-row", "screen-brightness-system-row", "screen-brightness-system", "screen-brightness-system-track",
    "screen-brightness-system-knob", "screen-brightness-system-about", "Same as device", "Uses the brightness the device is set to", NoteHidden())
  val () = _hide("screen-row")
  (* Turning: by taps where (each zone drawn, mirrored for a book read
     right to left), and by the volume keys, where the app has them
     (quire.bats's _sheet_open) *)
  val () = ui_el("typography-turning", "taps-row", TDiv, "srow tapsrow")
  val () = ui_el("taps-row", "taps-label", TSpan, "slabel")
  val () = ui_text("taps-label", "Tap to turn pages")
  val () = ui_el("taps-row", "taps-choice", TDiv, "seg taps")
  val () = ui_named("taps-choice", NGroup, "Tap to turn pages")
  val () = _tap_choice("taps-sides", "taps-sides-map", "tapmap sides", "Sides",
    "taps-sides-back", "taps-sides-forward", "taps-sides-about")
  val () = _tap_choice("taps-forward", "taps-forward-map", "tapmap forward", "Forward",
    "taps-forward-back", "taps-forward-forward", "taps-forward-about")
  val () = _tap_choice("taps-one-hand", "taps-one-hand-map", "tapmap onehand", "One hand",
    "taps-one-hand-back", "taps-one-hand-forward", "taps-one-hand-about")
  val () = ui_el("typography-turning", "pictures-about", TSpan, "sabout")
  val () = ui_text("pictures-about", "Double-tap a picture, or press and hold it, to see it full screen.")
  val () = _switch_row("typography-turning", "volume-row", "volume-keys-turn", "volume-keys-track",
    "volume-keys-knob", "volume-keys-about", "Turn pages with volume keys", "The volume buttons turn the page, not the volume", NoteHidden())
  val () = _hide("volume-row")
  (* Read aloud: its speed and voice (the voices of the book's
     language), offered and kept by read_aloud.bats, where the platform
     speaks *)
  (* two rows, each with its own label and select, so each is named by
     the words it shows (WCAG 2.5.3, #389) *)
  val () = ui_el("typography-aloud", "speech-row", TDiv, "sgroup")
  val () = ui_el("speech-row", "speech-rate-row", TDiv, "srow")
  val () = ui_el("speech-rate-row", "speech-rate-label", TSpan, "slabel")
  val () = ui_text("speech-rate-label", "Reading speed")
  val () = ui_field("speech-rate-row", "speech-rate", FChoice, "ssel", "Reading speed")
  val () = ui_el("speech-row", "speech-voice-row", TDiv, "srow")
  val () = ui_el("speech-voice-row", "speech-voice-label", TSpan, "slabel")
  val () = ui_text("speech-voice-label", "Voice")
  val () = ui_field("speech-voice-row", "speech-voice", FChoice, "ssel", "Voice")
  val () = _hide("speech-row")
  (* a book's narration: its speed (its slider is made at the settings'
     value, set_sliders) and whether page numbers and notes are read,
     both offered only for a book that has one *)
  val () = ui_el("typography-aloud", "narration-speed-row", TDiv, "srow")
  val () = _hide("narration-speed-row")
  val () = ui_el("typography-aloud", "narration-skip-row", TDiv, "srow")
  val () = ui_el("narration-skip-row", "narration-skip-label", TSpan, "slabel")
  val () = ui_text("narration-skip-label", "Page numbers and notes")
  val () = ui_el("narration-skip-row", "narration-skip-choice", TDiv, "seg")
  val () = ui_named("narration-skip-choice", NGroup, "Page numbers and notes")
  val () = ui_text_btn("narration-skip-choice", "narration-skip", "sbtn", "Skip")
  val () = ui_text_btn("narration-skip-choice", "narration-read", "sbtn", "Read")
  val () = _hide("narration-skip-row")
  (* reset, away from Close and asked first: every tab's settings *)
  val () = ui_el("typography-panel", "typography-foot", TDiv, "srow sfoot sfoot-after")
  val () = ui_text_btn("typography-foot", "typography-reset", "link", "Reset reading settings")
  (* the foot above ends the body; this empty held strip (the .sfoot rules: sticky, the inset and
     the least space of the sheet's ground) keeps the sheet's bottom clear of the system bar as the
     held foot did (#1184, #341; no stylesheet bytes: the sheet's budget is full) *)
  val () = ui_el("typography-panel", "typography-guard", TDiv, "sfoot")
in _hide("typography-panel") end

(* The search panel *)
fn _search (): void = let
  val () = ui_el("bats-root", "search-panel", TDiv, "panel panel-r")
  val () = ui_named("search-panel", NModal, "Search in book")
  val () = ui_el("search-panel", "search-header", TDiv, "sbar")
  val () = app_book_search()
  val () = ui_el("search-panel", "search-status", TDiv, "snav")
  val () = ui_role("search-status", RStatus)
  val () = ui_el("search-panel", "search-results", TDiv, "plist")
  val () = ui_named("search-results", NRegion, "Results")
  (* the results' bar, over the page once one is opened *)
  val () = ui_el("reader", "search-nav", TDiv, "snavf")
  val () = ui_named("search-nav", NToolbar, "Search results")
  val () = ui_icon_btn("search-nav", "search-previous", "ibtn", IcPrev, "Previous result")
  val () = ui_add("search-nav", "search-count", TSpan)
  val () = ui_role("search-count", RStatus)
  val () = ui_icon_btn("search-nav", "search-next", "ibtn", IcNext, "Next result")
  val () = ui_icon_btn("search-nav", "search-nav-close", "ibtn", IcClose, "Close search")
  val () = _hide("search-nav")
in _hide("search-panel") end

(* The annotations panel *)
fn _annotations (): void = let
  val () = ui_el("bats-root", "annotations-panel", TDiv, "panel panel-r")
  val () = ui_named("annotations-panel", NModal, "Annotations")
  val () = ui_el("annotations-panel", "annotations-header", TDiv, "ph")
  val () = ui_el("annotations-header", "annotations-spacer", TSpan, "grow")
  val () = ui_text("annotations-spacer", "Annotations")
  val () = ui_text_btn("annotations-header", "annotations-export", "btn", "Export")
  (* the export shared, as a file where the platform shares files
     (sharing.bats) *)
  val () = ui_text_btn("annotations-header", "annotations-share", "btn", "Share")
  val () = _hide("annotations-share")
  (* annotations another reading system made, imported into the book (keyword: cfi-import) *)
  val () = ui_el("annotations-header", "annotations-import", TDiv, "btn")
  val () = app_annotations_input()
  val () = _slot("annotations-header", "annotations-close-slot")
  (* how far an import has got, while it runs (keyword: import-slice) *)
  val () = ui_el("annotations-panel", "annotations-import-progress", TDiv, "imp-s")
  val () = ui_role("annotations-import-progress", RStatus)
  val () = _hide("annotations-import-progress")
  (* which highlights are listed: every one, or one style's *)
  val () = ui_el("annotations-panel", "annotations-filter", TDiv, "seg afilter")
  val () = ui_named("annotations-filter", NGroup, "Show")
  val () = ui_text_btn("annotations-filter", "filter-all", "sbtn", "All")
  val () = ui_text_btn("annotations-filter", "filter-yellow", "sbtn", style_label(Yellow()))
  val () = ui_text_btn("annotations-filter", "filter-orange", "sbtn", style_label(Orange()))
  val () = ui_text_btn("annotations-filter", "filter-underlined", "sbtn", style_label(Underlined()))
  (* each style's swatch, after its name (the name says it; the swatch is
     the colour it is drawn in) *)
  val () = ui_el("filter-yellow", "filter-yellow-swatch", TSpan, "sw sw-yellow")
  val () = ui_el("filter-orange", "filter-orange-swatch", TSpan, "sw sw-orange")
  val () = ui_el("filter-underlined", "filter-underlined-swatch", TSpan, "sw sw-under")
  val () = ui_el("annotations-panel", "annotations-list", TDiv, "plist")
in _hide("annotations-panel") end

(* A note, opened over the page from its reference: its text, a way to
   the note itself, and Close *)
fn _note (): void = let
  val () = ui_el("bats-root", "footnote", TDiv, "sheet")
  val () = ui_named("footnote", NModal, "Footnote")
  val () = _head("footnote", "footnote-head")
  val () = ui_el("footnote-head", "footnote-title", TDiv, "mtitle")
  val () = _slot("footnote-head", "footnote-head-slot")
  val () = ui_el("footnote", "footnote-text", TDiv, "fntext")
  val () = ui_el("footnote", "footnote-bar", TDiv, "srow sfoot")
  val () = ui_text_btn("footnote-bar", "footnote-go", "btn", "Go to note")
  (* a link out of the book asks first: this opens it, in another tab *)
  val () = ui_link_out("footnote-bar", "footnote-open", "btn linkout", "Open link")
  val () = ui_el("footnote-bar", "footnote-spacer", TSpan, "grow")
  val () = _slot("footnote-bar", "footnote-foot-slot")
in _hide("footnote") end

(* A book's image, full screen: fitted, zoomed with the fingers or the
   Zoom buttons, and scrolled (image_viewer.bats); the image is the page's, whose alt says what it shows *)
fn _image_viewer (): void = let
  val () = ui_el("bats-root", "image-viewer", TDiv, "imview")
  val () = ui_named("image-viewer", NModal, "Image")
  val () = ui_el("image-viewer", "image-box", TDiv, "imbox")
  (* the zoom's gesture region (quire.bats's IMAGE_REGION): a pinch *)
  val () = ui_attr("image-box", AGestureRegion, "2")
  val () = ui_img("image-box", "image-full", "imimg")
  val () = ui_icon_btn("image-viewer", "image-close", "ibtn imclose", IcClose, "Close")
  (* the single-pointer way to zoom (WCAG 2.5.1: a pinch is a path the
     fingers draw, and a mouse or the keyboard has none) *)
  val () = ui_el("image-viewer", "image-zoom-bar", TDiv, "imzoom")
  val () = ui_named("image-zoom-bar", NToolbar, "Zoom")
  val () = ui_text_btn("image-zoom-bar", "image-zoom-out", "btn", "Zoom out")
  val () = ui_text_btn("image-zoom-bar", "image-zoom-in", "btn", "Zoom in")
in _hide("image-viewer") end

(* What makes the reader's panels modal (layer.bats): the scrim over the
   reader while one is open, which a tap closes it by, and the focus
   stops before and after the panels, which send the focus round to the
   open panel's last or first element, so Tab keeps to it. The stops
   take the focus only while a panel is open *)
fn _scrim (): void = let
  val () = ui_el("bats-root", "panel-scrim", TDiv, "scrim")
  val () = _hide("panel-scrim")
  val () = ui_el("bats-root", "focus-wrap-start", TDiv, "fstop")
in ui_attr("focus-wrap-start", ATabindex, "-1") end

fn _focus_wrap_end (): void = let
  val () = ui_el("bats-root", "focus-wrap-end", TDiv, "fstop")
in ui_attr("focus-wrap-end", ATabindex, "-1") end

(* Makes every element of the app, in the root element bats-root *)
#pub fn app_build (): void

implement app_build () = let
  (* the page's loading screen goes *)
  val () = ui_clear("bats-root")
  val () = ui_class("bats-root", "app th-light")
  val () = ui_add("bats-root", "style-sheet", TStyle)
  val @(css, css_len) = app_style()
  val () = ui_text_buf("style-sheet", css, css_len)
  val () = ui_add("bats-root", "style-adaptive", TStyle)
  val @(adaptive_css, adaptive_css_len) = adaptive_style()
  val () = ui_text_buf("style-adaptive", adaptive_css, adaptive_css_len)
  val () = ui_add("bats-root", "style-sizes", TStyle)
  val @(sizes_css, sizes_css_len) = size_style()
  val () = ui_text_buf("style-sizes", sizes_css, sizes_css_len)
  (* Apple's, Adwaita's and Fluent's switches' motion, a query of the system's motion setting in an element with no layer and no font face
     (look_rules.bats's motion_style, keyword: fonts-with-media) *)
  val () = ui_add("bats-root", "style-motion", TStyle)
  val @(motion_css, motion_css_len) = motion_style()
  val () = ui_text_buf("style-motion", motion_css, motion_css_len)
  val () = ui_add("bats-root", "style-ruler-rules", TStyle)
  val @(ruler_css, ruler_css_len) = ruler_style()
  val () = ui_text_buf("style-ruler-rules", ruler_css, ruler_css_len)
  (* the bookshelf's rules, a style element of their own as the ruler's are (keyword: bookshelf) *)
  val () = ui_add("bats-root", "style-bookshelf-rules", TStyle)
  val @(bookshelf_css, bookshelf_css_len) = bookshelf_style()
  val () = ui_text_buf("style-bookshelf-rules", bookshelf_css, bookshelf_css_len)
  val () = ui_add("bats-root", "style-book", TStyle)
  val @(book_css, book_css_len) = book_style()
  val () = ui_text_buf("style-book", book_css, book_css_len)
  (* the book's ::first-letter colour, written by reader.bats only for a book whose sheet names it (keyword: book first-letter) *)
  val () = ui_add("bats-root", "style-book-first-letter", TStyle)
  val () = ui_add("bats-root", "style-book-first-line", TStyle)
  (* the reader's justify and hyphenation for a book, set by settings.bats (keyword: book css) *)
  val () = ui_add("bats-root", "style-book-vars", TStyle)
  val () = ui_add("bats-root", "style-type", TStyle)
  (* where the reading ruler lies, written by reading_ruler.bats *)
  val () = ui_add("bats-root", "style-ruler", TStyle)
  val () = ui_add("bats-root", "style-fonts", TStyle)
  (* for a moment, as fonts arrive: reader.bats's _tcy_refit *)
  val () = ui_add("bats-root", "style-tcy", TStyle)
  (* what of a chapter is held back while the place is shown: reader.bats (keyword: rest-held) *)
  val () = ui_add("bats-root", "style-held", TStyle)
  val () = _notices()
  val () = _library()
  val () = _context_menu()
  val () = _collections()
  val () = _stats()
  val () = _bookshelf()
  val () = _library_menu()
  val () = _sort_menu()
  val () = _collection_menu()
  val () = _settings_screen()
  val () = _about_screen()
  val () = _info()
  val () = _reader()
  val () = _scrim()
  val () = _toc()
  val () = _settings()
  val () = _search()
  val () = _annotations()
  val () = _note()
  val () = _image_viewer()
  val () = _dictionaries()
  val () = _words_screen()
  val () = _review_screen()
  val () = _dictionary()
  val () = _focus_wrap_end()
  val () = _catalogues()
  val () = _catalogue()
  val () = _undo_toast()
  val () = _modal()
in structure_build() end

end (* #target wasm *)
