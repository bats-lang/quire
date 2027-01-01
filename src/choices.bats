(* choices -- the settings', the library's and a book's choices, each with its
   stored name and its frozen number (quire#1632, keyword: stored choice) *)

(* A stored choice is written as its name; a number is what a record or a
   backup of before names has. Each choice is one datatype indexed by its
   number, so the number a constructor has is in its declaration and nowhere
   else, never changes, and <type>_of_number gives back that very constructor
   by its type. A constructor added takes the next number: the count, its
   name and its place in <type>_of_number are asked for by the compiler.
   A name or a number no constructor has is NotKnown, and what it was read
   for stays as it is.
   No #target: the native tests at the end read it (`bats test`). *)

#include "share/atspre_staload.hats"
#use array as A
#use arith as AR

(* The most bytes a choice's name has *)
#pub stadef CHOICE_NAME_MAX = 32

#pub typedef choice_name = [name_len:pos | name_len <= CHOICE_NAME_MAX] string name_len

(* A choice as a record or a backup holds it, not yet read as one *)
#pub datavtype written_choice =
  | {l:agz}{name_len:nat | name_len <= CHOICE_NAME_MAX} WrittenName of ($A.arr(byte, l, CHOICE_NAME_MAX), int name_len)
  | WrittenNameTooLong of ()  (* a string longer than any name *)
  | WrittenNumber of (int)
  | WrittenOther of ()        (* neither a string nor a whole number *)

#pub fn written_choice_free (written: written_choice): void

implement written_choice_free (written) =
  case+ written of
  | ~WrittenName(name, _) => $A.free<byte>(name)
  | ~WrittenNameTooLong() => () | ~WrittenNumber(_) => () | ~WrittenOther() => ()

#pub datatype not_known = UnknownName | UnknownNumber | NeitherNameNorNumber

(* What was written, read as one of count choices: its number, or why it is none *)
#pub datavtype stored_choice(count:int) =
  | {number:nat | number < count} Chosen(count) of (int number)
  | NotKnown(count) of (not_known)

fun _spells {l:agz}{name_len:nat | name_len <= CHOICE_NAME_MAX}{i:nat | i <= name_len} .<name_len - i>.
  (written: !$A.arr(byte, l, CHOICE_NAME_MAX), name: string name_len, name_len: int name_len, i: int i): bool =
  if i >= name_len then true
  else if byte2int0($A.get<byte>(written, i)) <> char2int0(string_get_at(name, i)) then false
  else _spells(written, name, name_len, i + 1)

fun _named {l:agz}{written_len:nat | written_len <= CHOICE_NAME_MAX}{count:nat}{number:nat | number <= count} .<count - number>.
  (written: !$A.arr(byte, l, CHOICE_NAME_MAX), written_len: int written_len, count: int count,
   name_at: {number:nat | number < count} (int number) -<fun1> choice_name, number: int number): stored_choice(count) =
  if number >= count then NotKnown(UnknownName())
  else let
    val name = name_at(number)
    val name_len = g1u2i(string1_length(name))
  in
    if name_len <> written_len then _named(written, written_len, count, name_at, number + 1)
    else if _spells(written, name, name_len, 0) then Chosen(number)
    else _named(written, written_len, count, name_at, number + 1)
  end

(* written, as one of the count choices whose names name_at gives by number *)
#pub fn choice_read {count:nat}
  (written: written_choice, count: int count, name_at: {number:nat | number < count} (int number) -<fun1> choice_name)
  : stored_choice(count)

implement choice_read {count} (written, count, name_at) =
  case+ written of
  | ~WrittenName(name, name_len) => let
      val found = _named(name, name_len, count, name_at, 0)
      val () = $A.free<byte>(name)
    in found end
  | ~WrittenNameTooLong() => NotKnown(UnknownName())
  | ~WrittenNumber(number) => let
      val number = g1ofg0(number)
    in
      if number < 0 then NotKnown(UnknownNumber())
      else if number < count then Chosen(number)
      else NotKnown(UnknownNumber())
    end
  | ~WrittenOther() => NotKnown(NeitherNameNorNumber())

fun _name_bytes {stored_loc,name_loc:agz}{owner:addr}{n:nat}{name_len:nat | name_len <= CHOICE_NAME_MAX}{position:nat | position + name_len <= n}{i:nat | i <= name_len} .<name_len - i>.
  (stored: !$A.arrx(byte, stored_loc, n, owner), position: int position, name: !$A.arr(byte, name_loc, CHOICE_NAME_MAX), name_len: int name_len, i: int i): void =
  if i >= name_len then ()
  else let
    val () = $A.set<byte>(name, i, $A.get<byte>(stored, position + i))
  in _name_bytes(stored, position, name, name_len, i + 1) end

(* The name a record of bytes holds at position, its length (a byte) and its bytes, and where it ends; neither a name
   nor a number when the record ends in it *)
#pub fn stored_name_at {l:agz}{owner:addr}{n:nat}{position:nat | position <= n}
  (stored: !$A.arrx(byte, l, n, owner), n: int n, position: int position)
  : [stop:nat | position <= stop; stop <= n; position < stop || position == n] @(written_choice, int stop)

implement stored_name_at (stored, n, position) =
  if position >= n then @(WrittenOther(), n)
  else let
    val name_len = $AR.low_byte(byte2int0($A.get<byte>(stored, position)))
    val stop = position + 1 + name_len
  in
    if stop > n then @(WrittenOther(), n)
    else if name_len > 32 then @(WrittenNameTooLong(), stop)
    else let
      val name = $A.alloc<byte>(32)
      val () = _name_bytes(stored, position + 1, name, name_len, 0)
    in @(WrittenName(name, name_len), stop) end
  end

fun _name_onto {l:agz}{owner:addr}{n:nat}{name_len:nat}{position:nat | position + name_len <= n}{i:nat | i <= name_len} .<name_len - i>.
  (out: !$A.arrx(byte, l, n, owner), position: int position, name: string name_len, name_len: int name_len, i: int i): void =
  if i >= name_len then ()
  else let
    val () = $A.write_byte(out, position + i, $AR.byte_of_char(string_get_at(name, i)))
  in _name_onto(out, position, name, name_len, i + 1) end

(* A choice's name in a record of bytes at position, as stored_name_at reads it: its length (a byte) and its bytes; where
   it ends (keyword: stored choice) *)
#pub fn choice_name_put {l:agz}{owner:addr}{n:nat}{position:nat | position + CHOICE_NAME_MAX < n}
  (out: !$A.arrx(byte, l, n, owner), position: int position, name: choice_name)
  : [stop:nat | position < stop; stop <= position + 1 + CHOICE_NAME_MAX] int stop

implement choice_name_put (out, position, name) = let
  val name_len = g1u2i(string1_length(name))
  val () = $A.write_byte(out, position, name_len)
  val () = _name_onto(out, position + 1, name, name_len, 0)
in position + 1 + name_len end

(* The choice read by its name where its number is stored beside it: a number of another choice was written since, by a
   Quire that changes the number and keeps a name it does not know, so it is the later (keyword: stored choice). A
   writer of the name writes that choice's own number beside it, or -1, which is none *)
#pub fn choice_beside_number {count:nat} (read: stored_choice(count), number: int, count: int count): stored_choice(count)

implement choice_beside_number (read, number, count) =
  case+ read of
  | ~NotKnown(why) => NotKnown(why)
  | ~Chosen(named) => let
      val number = g1ofg0(number)
    in if number < 0 then Chosen(named) else if number < count then Chosen(number) else Chosen(named) end

(* The reader's font: Literata, Inter, the book's own, or Atkinson Hyperlegible *)
#pub stadef FONT_COUNT = 4

#pub datatype font_at(number:int) =
  | Literata(0) of () | Inter(1) of () | BookFont(2) of () | Atkinson(3) of ()

#pub typedef font = [number:nat | number < FONT_COUNT] font_at(number)

#pub fn font_number {number:int} (choice: font_at(number)): int number

implement font_number (choice) =
  case+ choice of
  | Literata() => 0 | Inter() => 1 | BookFont() => 2 | Atkinson() => 3

#pub fn font_of_number {number:nat | number < FONT_COUNT} (number: int number): font_at(number)

implement font_of_number (number) =
  if number = 0 then Literata() else if number = 1 then Inter() else if number = 2 then BookFont() else Atkinson()

#pub fn font_name {number:int} (choice: font_at(number)): choice_name

implement font_name (choice) =
  case+ choice of
  | Literata() => "literata" | Inter() => "inter" | BookFont() => "book" | Atkinson() => "atkinson"

fn _font_name_at {number:nat | number < FONT_COUNT} (number: int number): choice_name = font_name(font_of_number(number))

#pub fn font_read (written: written_choice): stored_choice(FONT_COUNT)

implement font_read (written) = choice_read{FONT_COUNT}(written, 4, _font_name_at)

(* fixture: a-choice-after-the-font *)
(* The theme chosen, as it is stored: auto, or one fixed (settings.bats's theme_choice, which is linear) *)
#pub stadef STORED_THEME_COUNT = 6

#pub datatype stored_theme_at(number:int) =
  | StoredAuto(0) of () | StoredLight(1) of () | StoredSepia(2) of () | StoredDark(3) of () | StoredNight(4) of ()
  | StoredGrey(5) of ()

#pub typedef stored_theme = [number:nat | number < STORED_THEME_COUNT] stored_theme_at(number)

#pub fn stored_theme_number {number:int} (choice: stored_theme_at(number)): int number

implement stored_theme_number (choice) =
  case+ choice of
  | StoredAuto() => 0 | StoredLight() => 1 | StoredSepia() => 2 | StoredDark() => 3 | StoredNight() => 4
  | StoredGrey() => 5

#pub fn stored_theme_of_number {number:nat | number < STORED_THEME_COUNT} (number: int number): stored_theme_at(number)

implement stored_theme_of_number (number) =
  if number = 0 then StoredAuto() else if number = 1 then StoredLight() else if number = 2 then StoredSepia() else
  if number = 3 then StoredDark() else if number = 4 then StoredNight() else StoredGrey()

#pub fn stored_theme_name {number:int} (choice: stored_theme_at(number)): choice_name

implement stored_theme_name (choice) =
  case+ choice of
  | StoredAuto() => "auto" | StoredLight() => "light" | StoredSepia() => "sepia" | StoredDark() => "dark"
  | StoredNight() => "night" | StoredGrey() => "grey"

fn _stored_theme_name_at {number:nat | number < STORED_THEME_COUNT} (number: int number): choice_name = stored_theme_name(stored_theme_of_number(number))

#pub fn stored_theme_read (written: written_choice): stored_choice(STORED_THEME_COUNT)

implement stored_theme_read (written) = choice_read{STORED_THEME_COUNT}(written, 6, _stored_theme_name_at)

(* A text's alignment: ragged (WCAG 1.4.8) or justified *)
#pub stadef ALIGNMENT_COUNT = 2

#pub datatype alignment_at(number:int) =
  | Ragged(0) of () | Justified(1) of ()

#pub typedef alignment = [number:nat | number < ALIGNMENT_COUNT] alignment_at(number)

#pub fn alignment_number {number:int} (choice: alignment_at(number)): int number

implement alignment_number (choice) =
  case+ choice of
  | Ragged() => 0 | Justified() => 1

#pub fn alignment_of_number {number:nat | number < ALIGNMENT_COUNT} (number: int number): alignment_at(number)

implement alignment_of_number (number) =
  if number = 0 then Ragged() else Justified()

#pub fn alignment_name {number:int} (choice: alignment_at(number)): choice_name

implement alignment_name (choice) =
  case+ choice of
  | Ragged() => "ragged" | Justified() => "justified"

fn _alignment_name_at {number:nat | number < ALIGNMENT_COUNT} (number: int number): choice_name = alignment_name(alignment_of_number(number))

#pub fn alignment_read (written: written_choice): stored_choice(ALIGNMENT_COUNT)

implement alignment_read (written) = choice_read{ALIGNMENT_COUNT}(written, 2, _alignment_name_at)

(* Whether words are hyphenated *)
#pub stadef HYPHENATION_COUNT = 2

#pub datatype hyphenation_at(number:int) =
  | NoHyphens(0) of () | Hyphenated(1) of ()

#pub typedef hyphenation = [number:nat | number < HYPHENATION_COUNT] hyphenation_at(number)

#pub fn hyphenation_number {number:int} (choice: hyphenation_at(number)): int number

implement hyphenation_number (choice) =
  case+ choice of
  | NoHyphens() => 0 | Hyphenated() => 1

#pub fn hyphenation_of_number {number:nat | number < HYPHENATION_COUNT} (number: int number): hyphenation_at(number)

implement hyphenation_of_number (number) =
  if number = 0 then NoHyphens() else Hyphenated()

#pub fn hyphenation_name {number:int} (choice: hyphenation_at(number)): choice_name

implement hyphenation_name (choice) =
  case+ choice of
  | NoHyphens() => "off" | Hyphenated() => "on"

fn _hyphenation_name_at {number:nat | number < HYPHENATION_COUNT} (number: int number): choice_name = hyphenation_name(hyphenation_of_number(number))

#pub fn hyphenation_read (written: written_choice): stored_choice(HYPHENATION_COUNT)

implement hyphenation_read (written) = choice_read{HYPHENATION_COUNT}(written, 2, _hyphenation_name_at)

(* A book's images: as they are, or dimmed in the dark themes *)
#pub stadef IMAGE_DIMMING_COUNT = 2

#pub datatype image_dimming_at(number:int) =
  | ImagesAsTheyAre(0) of () | ImagesDimmed(1) of ()

#pub typedef image_dimming = [number:nat | number < IMAGE_DIMMING_COUNT] image_dimming_at(number)

#pub fn image_dimming_number {number:int} (choice: image_dimming_at(number)): int number

implement image_dimming_number (choice) =
  case+ choice of
  | ImagesAsTheyAre() => 0 | ImagesDimmed() => 1

#pub fn image_dimming_of_number {number:nat | number < IMAGE_DIMMING_COUNT} (number: int number): image_dimming_at(number)

implement image_dimming_of_number (number) =
  if number = 0 then ImagesAsTheyAre() else ImagesDimmed()

#pub fn image_dimming_name {number:int} (choice: image_dimming_at(number)): choice_name

implement image_dimming_name (choice) =
  case+ choice of
  | ImagesAsTheyAre() => "as-they-are" | ImagesDimmed() => "dimmed"

fn _image_dimming_name_at {number:nat | number < IMAGE_DIMMING_COUNT} (number: int number): choice_name = image_dimming_name(image_dimming_of_number(number))

#pub fn image_dimming_read (written: written_choice): stored_choice(IMAGE_DIMMING_COUNT)

implement image_dimming_read (written) = choice_read{IMAGE_DIMMING_COUNT}(written, 2, _image_dimming_name_at)

(* What a tap on the page does, where: sides (the left quarter back,
   the right on, between them the bars), forward (the top band the
   bars, the left quarter back, anywhere else on), or one hand (the top
   third back, the bottom third on, between them the bars); mirrored
   for a book read right to left (quire.bats's _zone_click) *)
#pub stadef TAP_ZONES_COUNT = 3

#pub datatype tap_zones_at(number:int) =
  | SideZones(0) of () | ForwardZones(1) of () | OneHandZones(2) of ()

#pub typedef tap_zones = [number:nat | number < TAP_ZONES_COUNT] tap_zones_at(number)

#pub fn tap_zones_number {number:int} (choice: tap_zones_at(number)): int number

implement tap_zones_number (choice) =
  case+ choice of
  | SideZones() => 0 | ForwardZones() => 1 | OneHandZones() => 2

#pub fn tap_zones_of_number {number:nat | number < TAP_ZONES_COUNT} (number: int number): tap_zones_at(number)

implement tap_zones_of_number (number) =
  if number = 0 then SideZones() else if number = 1 then ForwardZones() else OneHandZones()

#pub fn tap_zones_name {number:int} (choice: tap_zones_at(number)): choice_name

implement tap_zones_name (choice) =
  case+ choice of
  | SideZones() => "sides" | ForwardZones() => "forward" | OneHandZones() => "one-hand"

fn _tap_zones_name_at {number:nat | number < TAP_ZONES_COUNT} (number: int number): choice_name = tap_zones_name(tap_zones_of_number(number))

#pub fn tap_zones_read (written: written_choice): stored_choice(TAP_ZONES_COUNT)

implement tap_zones_read (written) = choice_read{TAP_ZONES_COUNT}(written, 3, _tap_zones_name_at)

(* The volume keys: the volume's, or they turn the page *)
#pub stadef VOLUME_KEYS_COUNT = 2

#pub datatype volume_keys_at(number:int) =
  | KeysForVolume(0) of () | KeysTurnPages(1) of ()

#pub typedef volume_keys = [number:nat | number < VOLUME_KEYS_COUNT] volume_keys_at(number)

#pub fn volume_keys_number {number:int} (choice: volume_keys_at(number)): int number

implement volume_keys_number (choice) =
  case+ choice of
  | KeysForVolume() => 0 | KeysTurnPages() => 1

#pub fn volume_keys_of_number {number:nat | number < VOLUME_KEYS_COUNT} (number: int number): volume_keys_at(number)

implement volume_keys_of_number (number) =
  if number = 0 then KeysForVolume() else KeysTurnPages()

#pub fn volume_keys_name {number:int} (choice: volume_keys_at(number)): choice_name

implement volume_keys_name (choice) =
  case+ choice of
  | KeysForVolume() => "volume" | KeysTurnPages() => "turn-pages"

fn _volume_keys_name_at {number:nat | number < VOLUME_KEYS_COUNT} (number: int number): choice_name = volume_keys_name(volume_keys_of_number(number))

#pub fn volume_keys_read (written: written_choice): stored_choice(VOLUME_KEYS_COUNT)

implement volume_keys_read (written) = choice_read{VOLUME_KEYS_COUNT}(written, 2, _volume_keys_name_at)

(* The footer's readout: pages left in the chapter, the page of the
   chapter's pages, the chapter of the book's, the time left in the
   chapter, or in the book (where the browser gives them to the page) *)
#pub stadef READOUT_COUNT = 5

#pub datatype readout_at(number:int) =
  | PagesLeft(0) of () | PageOfPages(1) of () | ChapterOfChapters(2) of () | TimeLeftInChapter(3) of ()
  | TimeLeftInBook(4) of ()

#pub typedef readout = [number:nat | number < READOUT_COUNT] readout_at(number)

#pub fn readout_number {number:int} (choice: readout_at(number)): int number

implement readout_number (choice) =
  case+ choice of
  | PagesLeft() => 0 | PageOfPages() => 1 | ChapterOfChapters() => 2 | TimeLeftInChapter() => 3
  | TimeLeftInBook() => 4

#pub fn readout_of_number {number:nat | number < READOUT_COUNT} (number: int number): readout_at(number)

implement readout_of_number (number) =
  if number = 0 then PagesLeft() else if number = 1 then PageOfPages() else
  if number = 2 then ChapterOfChapters() else if number = 3 then TimeLeftInChapter() else TimeLeftInBook()

#pub fn readout_name {number:int} (choice: readout_at(number)): choice_name

implement readout_name (choice) =
  case+ choice of
  | PagesLeft() => "pages-left" | PageOfPages() => "page-of-pages" | ChapterOfChapters() => "chapter-of-chapters"
  | TimeLeftInChapter() => "time-left-in-chapter" | TimeLeftInBook() => "time-left-in-book"

fn _readout_name_at {number:nat | number < READOUT_COUNT} (number: int number): choice_name = readout_name(readout_of_number(number))

#pub fn readout_read (written: written_choice): stored_choice(READOUT_COUNT)

implement readout_read (written) = choice_read{READOUT_COUNT}(written, 5, _readout_name_at)

(* A chapter turned across in pages, or scrolled down, or as the open
   book asks (its rendition:flow of scrolled-doc or scrolled-continuous, or
   roll layout): the setting's default, and what Pages and Scroll replace *)
#pub stadef PAGE_FLOW_COUNT = 3

#pub datatype page_flow_at(number:int) =
  | Paged(0) of () | Scrolled(1) of () | ByBook(2) of ()

#pub typedef page_flow = [number:nat | number < PAGE_FLOW_COUNT] page_flow_at(number)

#pub fn page_flow_number {number:int} (choice: page_flow_at(number)): int number

implement page_flow_number (choice) =
  case+ choice of
  | Paged() => 0 | Scrolled() => 1 | ByBook() => 2

#pub fn page_flow_of_number {number:nat | number < PAGE_FLOW_COUNT} (number: int number): page_flow_at(number)

implement page_flow_of_number (number) =
  if number = 0 then Paged() else if number = 1 then Scrolled() else ByBook()

#pub fn page_flow_name {number:int} (choice: page_flow_at(number)): choice_name

implement page_flow_name (choice) =
  case+ choice of
  | Paged() => "pages" | Scrolled() => "scroll" | ByBook() => "by-book"

fn _page_flow_name_at {number:nat | number < PAGE_FLOW_COUNT} (number: int number): choice_name = page_flow_name(page_flow_of_number(number))

#pub fn page_flow_read (written: written_choice): stored_choice(PAGE_FLOW_COUNT)

implement page_flow_read (written) = choice_read{PAGE_FLOW_COUNT}(written, 3, _page_flow_name_at)

(* Paged, the columns a screen shows: auto (two on a wide screen in
   landscape, else one), one, or two (a spread) *)
#pub stadef COLUMN_COUNT_COUNT = 3

#pub datatype column_count_at(number:int) =
  | AutoColumns(0) of () | OneColumn(1) of () | TwoColumns(2) of ()

#pub typedef column_count = [number:nat | number < COLUMN_COUNT_COUNT] column_count_at(number)

#pub fn column_count_number {number:int} (choice: column_count_at(number)): int number

implement column_count_number (choice) =
  case+ choice of
  | AutoColumns() => 0 | OneColumn() => 1 | TwoColumns() => 2

#pub fn column_count_of_number {number:nat | number < COLUMN_COUNT_COUNT} (number: int number): column_count_at(number)

implement column_count_of_number (number) =
  if number = 0 then AutoColumns() else if number = 1 then OneColumn() else TwoColumns()

#pub fn column_count_name {number:int} (choice: column_count_at(number)): choice_name

implement column_count_name (choice) =
  case+ choice of
  | AutoColumns() => "auto" | OneColumn() => "one" | TwoColumns() => "two"

fn _column_count_name_at {number:nat | number < COLUMN_COUNT_COUNT} (number: int number): choice_name = column_count_name(column_count_of_number(number))

#pub fn column_count_read (written: written_choice): stored_choice(COLUMN_COUNT_COUNT)

implement column_count_read (written) = choice_read{COLUMN_COUNT_COUNT}(written, 3, _column_count_name_at)

(* A ruby's annotations (furigana over a word): shown or hidden *)
#pub stadef RUBY_DISPLAY_COUNT = 2

#pub datatype ruby_display_at(number:int) =
  | RubyHidden(0) of () | RubyShown(1) of ()

#pub typedef ruby_display = [number:nat | number < RUBY_DISPLAY_COUNT] ruby_display_at(number)

#pub fn ruby_display_number {number:int} (choice: ruby_display_at(number)): int number

implement ruby_display_number (choice) =
  case+ choice of
  | RubyHidden() => 0 | RubyShown() => 1

#pub fn ruby_display_of_number {number:nat | number < RUBY_DISPLAY_COUNT} (number: int number): ruby_display_at(number)

implement ruby_display_of_number (number) =
  if number = 0 then RubyHidden() else RubyShown()

#pub fn ruby_display_name {number:int} (choice: ruby_display_at(number)): choice_name

implement ruby_display_name (choice) =
  case+ choice of
  | RubyHidden() => "hidden" | RubyShown() => "shown"

fn _ruby_display_name_at {number:nat | number < RUBY_DISPLAY_COUNT} (number: int number): choice_name = ruby_display_name(ruby_display_of_number(number))

#pub fn ruby_display_read (written: written_choice): stored_choice(RUBY_DISPLAY_COUNT)

implement ruby_display_read (written) = choice_read{RUBY_DISPLAY_COUNT}(written, 2, _ruby_display_name_at)

(* How a book's own sizes reach the page (quire#431): kept in proportion to
   the reader's text size, whatever size the book set its text in, or as
   the publisher set them, the reader's size being the root they are
   relative to ("Respect the publisher's sizes"). The device's own *)
#pub stadef PUBLISHER_SIZES_COUNT = 2

#pub datatype publisher_sizes_at(number:int) =
  | SizesInProportion(0) of () | SizesAsPublished(1) of ()

#pub typedef publisher_sizes = [number:nat | number < PUBLISHER_SIZES_COUNT] publisher_sizes_at(number)

#pub fn publisher_sizes_number {number:int} (choice: publisher_sizes_at(number)): int number

implement publisher_sizes_number (choice) =
  case+ choice of
  | SizesInProportion() => 0 | SizesAsPublished() => 1

#pub fn publisher_sizes_of_number {number:nat | number < PUBLISHER_SIZES_COUNT} (number: int number): publisher_sizes_at(number)

implement publisher_sizes_of_number (number) =
  if number = 0 then SizesInProportion() else SizesAsPublished()

#pub fn publisher_sizes_name {number:int} (choice: publisher_sizes_at(number)): choice_name

implement publisher_sizes_name (choice) =
  case+ choice of
  | SizesInProportion() => "in-proportion" | SizesAsPublished() => "as-published"

fn _publisher_sizes_name_at {number:nat | number < PUBLISHER_SIZES_COUNT} (number: int number): choice_name = publisher_sizes_name(publisher_sizes_of_number(number))

#pub fn publisher_sizes_read (written: written_choice): stored_choice(PUBLISHER_SIZES_COUNT)

implement publisher_sizes_read (written) = choice_read{PUBLISHER_SIZES_COUNT}(written, 2, _publisher_sizes_name_at)

(* Whether a book's own styles are shown (keyword: book styles): on, the book's sheets are in their own layer under the reader's settings; off, the
   book is shown as the app always showed it *)
#pub stadef BOOK_STYLES_COUNT = 2

#pub datatype book_styles_at(number:int) =
  | BookStylesOn(0) of () | BookStylesOff(1) of ()

#pub typedef book_styles = [number:nat | number < BOOK_STYLES_COUNT] book_styles_at(number)

#pub fn book_styles_number {number:int} (choice: book_styles_at(number)): int number

implement book_styles_number (choice) =
  case+ choice of
  | BookStylesOn() => 0 | BookStylesOff() => 1

#pub fn book_styles_of_number {number:nat | number < BOOK_STYLES_COUNT} (number: int number): book_styles_at(number)

implement book_styles_of_number (number) =
  if number = 0 then BookStylesOn() else BookStylesOff()

#pub fn book_styles_name {number:int} (choice: book_styles_at(number)): choice_name

implement book_styles_name (choice) =
  case+ choice of
  | BookStylesOn() => "on" | BookStylesOff() => "off"

fn _book_styles_name_at {number:nat | number < BOOK_STYLES_COUNT} (number: int number): choice_name = book_styles_name(book_styles_of_number(number))

#pub fn book_styles_read (written: written_choice): stored_choice(BOOK_STYLES_COUNT)

implement book_styles_read (written) = choice_read{BOOK_STYLES_COUNT}(written, 2, _book_styles_name_at)

(* What the reader chose in Settings, Design: the device's look (look.bats's
   table), or one look whatever the device (keyword: platform look) *)
#pub stadef LOOK_CHOICE_COUNT = 5

#pub datatype look_choice_at(number:int) =
  | LookAsDevice(0) of () | LookAlwaysMaterial(1) of () | LookAlwaysHig(2) of () | LookAlwaysAdwaita(3) of ()
  | LookAlwaysFluent(4) of ()

#pub typedef look_choice = [number:nat | number < LOOK_CHOICE_COUNT] look_choice_at(number)

#pub fn look_choice_number {number:int} (choice: look_choice_at(number)): int number

implement look_choice_number (choice) =
  case+ choice of
  | LookAsDevice() => 0 | LookAlwaysMaterial() => 1 | LookAlwaysHig() => 2 | LookAlwaysAdwaita() => 3
  | LookAlwaysFluent() => 4

#pub fn look_choice_of_number {number:nat | number < LOOK_CHOICE_COUNT} (number: int number): look_choice_at(number)

implement look_choice_of_number (number) =
  if number = 0 then LookAsDevice() else if number = 1 then LookAlwaysMaterial() else
  if number = 2 then LookAlwaysHig() else if number = 3 then LookAlwaysAdwaita() else LookAlwaysFluent()

#pub fn look_choice_name {number:int} (choice: look_choice_at(number)): choice_name

implement look_choice_name (choice) =
  case+ choice of
  | LookAsDevice() => "device" | LookAlwaysMaterial() => "material" | LookAlwaysHig() => "hig"
  | LookAlwaysAdwaita() => "adwaita" | LookAlwaysFluent() => "fluent"

fn _look_choice_name_at {number:nat | number < LOOK_CHOICE_COUNT} (number: int number): choice_name = look_choice_name(look_choice_of_number(number))

#pub fn look_choice_read (written: written_choice): stored_choice(LOOK_CHOICE_COUNT)

implement look_choice_read (written) = choice_read{LOOK_CHOICE_COUNT}(written, 5, _look_choice_name_at)

(* The bookshelf's look, the reader's decoration of it: the plank its books stand on (keyword: bookshelf) *)
#pub stadef SHELF_LOOK_COUNT = 3

#pub datatype shelf_look_at(number:int) =
  | ShelfDarkWood(0) of () | ShelfPaleWood(1) of () | ShelfPainted(2) of ()

#pub typedef shelf_look = [number:nat | number < SHELF_LOOK_COUNT] shelf_look_at(number)

#pub fn shelf_look_number {number:int} (choice: shelf_look_at(number)): int number

implement shelf_look_number (choice) =
  case+ choice of
  | ShelfDarkWood() => 0 | ShelfPaleWood() => 1 | ShelfPainted() => 2

#pub fn shelf_look_of_number {number:nat | number < SHELF_LOOK_COUNT} (number: int number): shelf_look_at(number)

implement shelf_look_of_number (number) =
  if number = 0 then ShelfDarkWood() else if number = 1 then ShelfPaleWood() else ShelfPainted()

#pub fn shelf_look_name {number:int} (choice: shelf_look_at(number)): choice_name

implement shelf_look_name (choice) =
  case+ choice of
  | ShelfDarkWood() => "dark-wood" | ShelfPaleWood() => "pale-wood" | ShelfPainted() => "painted"

fn _shelf_look_name_at {number:nat | number < SHELF_LOOK_COUNT} (number: int number): choice_name = shelf_look_name(shelf_look_of_number(number))

#pub fn shelf_look_read (written: written_choice): stored_choice(SHELF_LOOK_COUNT)

implement shelf_look_read (written) = choice_read{SHELF_LOOK_COUNT}(written, 3, _shelf_look_name_at)

(* The reading ruler's style, a band that holds the eye to one line: off to begin with, the device's own (keyword: reading ruler, #566) *)
#pub stadef READING_RULER_COUNT = 5

#pub datatype reading_ruler_at(number:int) =
  | RulerOff(0) of () | RulerUnderline(1) of () | RulerGreyBar(2) of () | RulerShade(3) of ()
  | RulerLightbox(4) of ()

#pub typedef reading_ruler = [number:nat | number < READING_RULER_COUNT] reading_ruler_at(number)

#pub fn reading_ruler_number {number:int} (choice: reading_ruler_at(number)): int number

implement reading_ruler_number (choice) =
  case+ choice of
  | RulerOff() => 0 | RulerUnderline() => 1 | RulerGreyBar() => 2 | RulerShade() => 3 | RulerLightbox() => 4

#pub fn reading_ruler_of_number {number:nat | number < READING_RULER_COUNT} (number: int number): reading_ruler_at(number)

implement reading_ruler_of_number (number) =
  if number = 0 then RulerOff() else if number = 1 then RulerUnderline() else if number = 2 then RulerGreyBar() else
  if number = 3 then RulerShade() else RulerLightbox()

#pub fn reading_ruler_name {number:int} (choice: reading_ruler_at(number)): choice_name

implement reading_ruler_name (choice) =
  case+ choice of
  | RulerOff() => "off" | RulerUnderline() => "underline" | RulerGreyBar() => "grey-bar" | RulerShade() => "shade"
  | RulerLightbox() => "lightbox"

fn _reading_ruler_name_at {number:nat | number < READING_RULER_COUNT} (number: int number): choice_name = reading_ruler_name(reading_ruler_of_number(number))

#pub fn reading_ruler_read (written: written_choice): stored_choice(READING_RULER_COUNT)

implement reading_ruler_read (written) = choice_read{READING_RULER_COUNT}(written, 5, _reading_ruler_name_at)

(* The lines the grey bar and the lightbox hold bright (keyword: reading ruler) *)
#pub stadef RULER_LINES_COUNT = 3

#pub datatype ruler_lines_at(number:int) =
  | RulerOneLine(0) of () | RulerThreeLines(1) of () | RulerFiveLines(2) of ()

#pub typedef ruler_lines = [number:nat | number < RULER_LINES_COUNT] ruler_lines_at(number)

#pub fn ruler_lines_number {number:int} (choice: ruler_lines_at(number)): int number

implement ruler_lines_number (choice) =
  case+ choice of
  | RulerOneLine() => 0 | RulerThreeLines() => 1 | RulerFiveLines() => 2

#pub fn ruler_lines_of_number {number:nat | number < RULER_LINES_COUNT} (number: int number): ruler_lines_at(number)

implement ruler_lines_of_number (number) =
  if number = 0 then RulerOneLine() else if number = 1 then RulerThreeLines() else RulerFiveLines()

#pub fn ruler_lines_name {number:int} (choice: ruler_lines_at(number)): choice_name

implement ruler_lines_name (choice) =
  case+ choice of
  | RulerOneLine() => "one" | RulerThreeLines() => "three" | RulerFiveLines() => "five"

fn _ruler_lines_name_at {number:nat | number < RULER_LINES_COUNT} (number: int number): choice_name = ruler_lines_name(ruler_lines_of_number(number))

#pub fn ruler_lines_read (written: written_choice): stored_choice(RULER_LINES_COUNT)

implement ruler_lines_read (written) = choice_read{RULER_LINES_COUNT}(written, 3, _ruler_lines_name_at)

(* The orders the library sorts its books in *)
#pub stadef SORT_ORDER_COUNT = 5

#pub datatype sort_order_at(number:int) =
  | LastOpened(0) of () | ByTitle(1) of () | ByAuthor(2) of () | DateAdded(3) of () | BySeries(4) of ()

#pub typedef sort_order = [number:nat | number < SORT_ORDER_COUNT] sort_order_at(number)

#pub fn sort_order_number {number:int} (choice: sort_order_at(number)): int number

implement sort_order_number (choice) =
  case+ choice of
  | LastOpened() => 0 | ByTitle() => 1 | ByAuthor() => 2 | DateAdded() => 3 | BySeries() => 4

#pub fn sort_order_of_number {number:nat | number < SORT_ORDER_COUNT} (number: int number): sort_order_at(number)

implement sort_order_of_number (number) =
  if number = 0 then LastOpened() else if number = 1 then ByTitle() else if number = 2 then ByAuthor() else
  if number = 3 then DateAdded() else BySeries()

#pub fn sort_order_name {number:int} (choice: sort_order_at(number)): choice_name

implement sort_order_name (choice) =
  case+ choice of
  | LastOpened() => "last-opened" | ByTitle() => "title" | ByAuthor() => "author" | DateAdded() => "date-added"
  | BySeries() => "series"

fn _sort_order_name_at {number:nat | number < SORT_ORDER_COUNT} (number: int number): choice_name = sort_order_name(sort_order_of_number(number))

#pub fn sort_order_read (written: written_choice): stored_choice(SORT_ORDER_COUNT)

implement sort_order_read (written) = choice_read{SORT_ORDER_COUNT}(written, 5, _sort_order_name_at)

(* How the library shows its books: a list, or a grid of covers *)
#pub stadef LAYOUT_COUNT = 2

#pub datatype layout_at(number:int) =
  | ListLayout(0) of () | GridLayout(1) of ()

#pub typedef layout = [number:nat | number < LAYOUT_COUNT] layout_at(number)

#pub fn layout_number {number:int} (choice: layout_at(number)): int number

implement layout_number (choice) =
  case+ choice of
  | ListLayout() => 0 | GridLayout() => 1

#pub fn layout_of_number {number:nat | number < LAYOUT_COUNT} (number: int number): layout_at(number)

implement layout_of_number (number) =
  if number = 0 then ListLayout() else GridLayout()

#pub fn layout_name {number:int} (choice: layout_at(number)): choice_name

implement layout_name (choice) =
  case+ choice of
  | ListLayout() => "list" | GridLayout() => "grid"

fn _layout_name_at {number:nat | number < LAYOUT_COUNT} (number: int number): choice_name = layout_name(layout_of_number(number))

#pub fn layout_read (written: written_choice): stored_choice(LAYOUT_COUNT)

implement layout_read (written) = choice_read{LAYOUT_COUNT}(written, 2, _layout_name_at)

(* The books the library shows: all, those not opened, those being read, those finished *)
#pub stadef BOOK_FILTER_COUNT = 4

#pub datatype book_filter_at(number:int) =
  | AllBooks(0) of () | Unread(1) of () | BeingRead(2) of () | Finished(3) of ()

#pub typedef book_filter = [number:nat | number < BOOK_FILTER_COUNT] book_filter_at(number)

#pub fn book_filter_number {number:int} (choice: book_filter_at(number)): int number

implement book_filter_number (choice) =
  case+ choice of
  | AllBooks() => 0 | Unread() => 1 | BeingRead() => 2 | Finished() => 3

#pub fn book_filter_of_number {number:nat | number < BOOK_FILTER_COUNT} (number: int number): book_filter_at(number)

implement book_filter_of_number (number) =
  if number = 0 then AllBooks() else if number = 1 then Unread() else if number = 2 then BeingRead() else Finished()

#pub fn book_filter_name {number:int} (choice: book_filter_at(number)): choice_name

implement book_filter_name (choice) =
  case+ choice of
  | AllBooks() => "all" | Unread() => "unread" | BeingRead() => "being-read" | Finished() => "finished"

fn _book_filter_name_at {number:nat | number < BOOK_FILTER_COUNT} (number: int number): choice_name = book_filter_name(book_filter_of_number(number))

#pub fn book_filter_read (written: written_choice): stored_choice(BOOK_FILTER_COUNT)

implement book_filter_read (written) = choice_read{BOOK_FILTER_COUNT}(written, 4, _book_filter_name_at)

(* Where a book is kept: on the shelf, hidden, archived, or in the Trash *)
#pub stadef SHELF_COUNT = 4

#pub datatype shelf_at(number:int) =
  | OnShelf(0) of () | Hidden(1) of () | Archived(2) of () | Trash(3) of ()

#pub typedef shelf = [number:nat | number < SHELF_COUNT] shelf_at(number)

#pub fn shelf_number {number:int} (choice: shelf_at(number)): int number

implement shelf_number (choice) =
  case+ choice of
  | OnShelf() => 0 | Hidden() => 1 | Archived() => 2 | Trash() => 3

#pub fn shelf_of_number {number:nat | number < SHELF_COUNT} (number: int number): shelf_at(number)

implement shelf_of_number (number) =
  if number = 0 then OnShelf() else if number = 1 then Hidden() else if number = 2 then Archived() else Trash()

#pub fn shelf_name {number:int} (choice: shelf_at(number)): choice_name

implement shelf_name (choice) =
  case+ choice of
  | OnShelf() => "shelf" | Hidden() => "hidden" | Archived() => "archived" | Trash() => "trash"

(* What a record names a shelf that is not known and has no name to keep (a number of none, or a name too long): a name that
   no shelf has or may ever have, so that it is read as one not known (keyword: stored choice) *)
#pub fn shelf_name_not_known (): choice_name

implement shelf_name_not_known () = "not-known"

fn _shelf_name_at {number:nat | number < SHELF_COUNT} (number: int number): choice_name = shelf_name(shelf_of_number(number))

#pub fn shelf_read (written: written_choice): stored_choice(SHELF_COUNT)

implement shelf_read (written) = choice_read{SHELF_COUNT}(written, 4, _shelf_name_at)

(* The name to store for a shelf that was written as a number (keyword: stored choice) *)
#pub fn shelf_name_of_written_number (number: int): choice_name
implement shelf_name_of_written_number (number) =
  case+ shelf_read(WrittenNumber(number)) of
  | ~Chosen(number) => shelf_name(shelf_of_number(number))
  | ~NotKnown(_) => shelf_name_not_known()

(* An image's type, as a book's cover is kept: NotAnImage for a name of no image
   type (and so for a book with no cover) *)
#pub stadef IMAGE_TYPE_COUNT = 7

#pub datatype image_type_at(number:int) =
  | NotAnImage(0) of () | PngImage(1) of () | JpegImage(2) of () | GifImage(3) of () | SvgImage(4) of () | WebpImage(5) of () | JxlImage(6) of ()

#pub typedef image_type = [number:nat | number < IMAGE_TYPE_COUNT] image_type_at(number)

#pub fn image_type_number {number:int} (choice: image_type_at(number)): int number

implement image_type_number (choice) =
  case+ choice of
  | NotAnImage() => 0 | PngImage() => 1 | JpegImage() => 2 | GifImage() => 3 | SvgImage() => 4 | WebpImage() => 5 | JxlImage() => 6

#pub fn image_type_of_number {number:nat | number < IMAGE_TYPE_COUNT} (number: int number): image_type_at(number)

implement image_type_of_number (number) =
  if number = 0 then NotAnImage() else if number = 1 then PngImage() else if number = 2 then JpegImage() else if number = 3 then GifImage() else if number = 4 then SvgImage() else if number = 5 then WebpImage() else JxlImage()

#pub fn image_type_name {number:int} (choice: image_type_at(number)): choice_name

implement image_type_name (choice) =
  case+ choice of
  | NotAnImage() => "none" | PngImage() => "png" | JpegImage() => "jpeg" | GifImage() => "gif" | SvgImage() => "svg" | WebpImage() => "webp" | JxlImage() => "jxl"

fn _image_type_name_at {number:nat | number < IMAGE_TYPE_COUNT} (number: int number): choice_name = image_type_name(image_type_of_number(number))

#pub fn image_type_read (written: written_choice): stored_choice(IMAGE_TYPE_COUNT)

implement image_type_read (written) = choice_read{IMAGE_TYPE_COUNT}(written, 7, _image_type_name_at)

(* The direction the package gives a title or an author (its dir attribute, or the
   package's): none, left to right, right to left, or by the text's first strong
   character (EPUB 3.3 §5.2.1.1) *)
#pub stadef TEXT_DIRECTION_COUNT = 4

#pub datatype text_direction_at(number:int) =
  | DirUnset(0) of () | DirLtr(1) of () | DirRtl(2) of () | DirAuto(3) of ()

#pub typedef text_direction = [number:nat | number < TEXT_DIRECTION_COUNT] text_direction_at(number)

#pub fn text_direction_number {number:int} (choice: text_direction_at(number)): int number

implement text_direction_number (choice) =
  case+ choice of
  | DirUnset() => 0 | DirLtr() => 1 | DirRtl() => 2 | DirAuto() => 3

#pub fn text_direction_of_number {number:nat | number < TEXT_DIRECTION_COUNT} (number: int number): text_direction_at(number)

implement text_direction_of_number (number) =
  if number = 0 then DirUnset() else if number = 1 then DirLtr() else if number = 2 then DirRtl() else DirAuto()

#pub fn text_direction_name {number:int} (choice: text_direction_at(number)): choice_name

implement text_direction_name (choice) =
  case+ choice of
  | DirUnset() => "unset" | DirLtr() => "ltr" | DirRtl() => "rtl" | DirAuto() => "auto"

fn _text_direction_name_at {number:nat | number < TEXT_DIRECTION_COUNT} (number: int number): choice_name = text_direction_name(text_direction_of_number(number))

#pub fn text_direction_read (written: written_choice): stored_choice(TEXT_DIRECTION_COUNT)

implement text_direction_read (written) = choice_read{TEXT_DIRECTION_COUNT}(written, 4, _text_direction_name_at)

(* The library's view as one number, handed to the settings to save: its sort order (below 8), plus 8 for a grid,
   plus 16 times the filter. The byte a record of before names has; the record has the names *)
#pub fn library_view_state (order: sort_order, grid: layout, filter: book_filter): int

implement library_view_state (order, grid, filter) = sort_order_number(order) + 8 * layout_number(grid) + 16 * book_filter_number(filter)

$UNITTEST.run begin

fun _copy_name {l:agz}{name_len:nat | name_len <= CHOICE_NAME_MAX}{i:nat | i <= name_len} .<name_len - i>.
  (out: !$A.arr(byte, l, CHOICE_NAME_MAX), name: string name_len, name_len: int name_len, i: int i): void =
  if i >= name_len then ()
  else let
    val () = $A.write_byte(out, i, $AR.byte_of_char(string_get_at(name, i)))
  in _copy_name(out, name, name_len, i + 1) end

fn _written (name: choice_name): written_choice = let
  val out = $A.alloc<byte>(32)
  val name_len = g1u2i(string1_length(name))
  val () = _copy_name(out, name, name_len, 0)
in WrittenName(out, name_len) end

fn _is {count:nat} (read: stored_choice(count), wanted: int): bool =
  case+ read of ~Chosen(number) => number = wanted | ~NotKnown(_) => false

fn _is_not_known {count:nat} (read: stored_choice(count)): bool =
  case+ read of ~Chosen(_) => false | ~NotKnown(_) => true

(* Each choice: its name and its frozen number, written out here a second time so that neither changes unseen, then
   every number's constructor, by its name and by its number, back to that number; and a name and a number no
   constructor has are not known *)

fun _font_from {number:nat | number <= FONT_COUNT} .<FONT_COUNT - number>. (number: int number): bool =
  if number >= 4 then true
  else if ~_is(font_read(_written(font_name(font_of_number(number)))), number) then false
  else if ~_is(font_read(WrittenNumber(number)), number) then false
  else _font_from(number + 1)

fn test_font_names_and_numbers (): bool =
  _is(font_read(_written("literata")), 0)
  && _is(font_read(_written("inter")), 1)
  && _is(font_read(_written("book")), 2)
  && _is(font_read(_written("atkinson")), 3)
  && _font_from(0)
  && _is_not_known(font_read(_written("chartreuse"))) && _is_not_known(font_read(WrittenNumber(4)))

fun _stored_theme_from {number:nat | number <= STORED_THEME_COUNT} .<STORED_THEME_COUNT - number>. (number: int number): bool =
  if number >= 6 then true
  else if ~_is(stored_theme_read(_written(stored_theme_name(stored_theme_of_number(number)))), number) then false
  else if ~_is(stored_theme_read(WrittenNumber(number)), number) then false
  else _stored_theme_from(number + 1)

fn test_stored_theme_names_and_numbers (): bool =
  _is(stored_theme_read(_written("auto")), 0)
  && _is(stored_theme_read(_written("light")), 1)
  && _is(stored_theme_read(_written("sepia")), 2)
  && _is(stored_theme_read(_written("dark")), 3)
  && _is(stored_theme_read(_written("night")), 4)
  && _is(stored_theme_read(_written("grey")), 5)
  && _stored_theme_from(0)
  && _is_not_known(stored_theme_read(_written("chartreuse"))) && _is_not_known(stored_theme_read(WrittenNumber(6)))

fun _alignment_from {number:nat | number <= ALIGNMENT_COUNT} .<ALIGNMENT_COUNT - number>. (number: int number): bool =
  if number >= 2 then true
  else if ~_is(alignment_read(_written(alignment_name(alignment_of_number(number)))), number) then false
  else if ~_is(alignment_read(WrittenNumber(number)), number) then false
  else _alignment_from(number + 1)

fn test_alignment_names_and_numbers (): bool =
  _is(alignment_read(_written("ragged")), 0)
  && _is(alignment_read(_written("justified")), 1)
  && _alignment_from(0)
  && _is_not_known(alignment_read(_written("chartreuse"))) && _is_not_known(alignment_read(WrittenNumber(2)))

fun _hyphenation_from {number:nat | number <= HYPHENATION_COUNT} .<HYPHENATION_COUNT - number>. (number: int number): bool =
  if number >= 2 then true
  else if ~_is(hyphenation_read(_written(hyphenation_name(hyphenation_of_number(number)))), number) then false
  else if ~_is(hyphenation_read(WrittenNumber(number)), number) then false
  else _hyphenation_from(number + 1)

fn test_hyphenation_names_and_numbers (): bool =
  _is(hyphenation_read(_written("off")), 0)
  && _is(hyphenation_read(_written("on")), 1)
  && _hyphenation_from(0)
  && _is_not_known(hyphenation_read(_written("chartreuse"))) && _is_not_known(hyphenation_read(WrittenNumber(2)))

fun _image_dimming_from {number:nat | number <= IMAGE_DIMMING_COUNT} .<IMAGE_DIMMING_COUNT - number>. (number: int number): bool =
  if number >= 2 then true
  else if ~_is(image_dimming_read(_written(image_dimming_name(image_dimming_of_number(number)))), number) then false
  else if ~_is(image_dimming_read(WrittenNumber(number)), number) then false
  else _image_dimming_from(number + 1)

fn test_image_dimming_names_and_numbers (): bool =
  _is(image_dimming_read(_written("as-they-are")), 0)
  && _is(image_dimming_read(_written("dimmed")), 1)
  && _image_dimming_from(0)
  && _is_not_known(image_dimming_read(_written("chartreuse"))) && _is_not_known(image_dimming_read(WrittenNumber(2)))

fun _tap_zones_from {number:nat | number <= TAP_ZONES_COUNT} .<TAP_ZONES_COUNT - number>. (number: int number): bool =
  if number >= 3 then true
  else if ~_is(tap_zones_read(_written(tap_zones_name(tap_zones_of_number(number)))), number) then false
  else if ~_is(tap_zones_read(WrittenNumber(number)), number) then false
  else _tap_zones_from(number + 1)

fn test_tap_zones_names_and_numbers (): bool =
  _is(tap_zones_read(_written("sides")), 0)
  && _is(tap_zones_read(_written("forward")), 1)
  && _is(tap_zones_read(_written("one-hand")), 2)
  && _tap_zones_from(0)
  && _is_not_known(tap_zones_read(_written("chartreuse"))) && _is_not_known(tap_zones_read(WrittenNumber(3)))

fun _volume_keys_from {number:nat | number <= VOLUME_KEYS_COUNT} .<VOLUME_KEYS_COUNT - number>. (number: int number): bool =
  if number >= 2 then true
  else if ~_is(volume_keys_read(_written(volume_keys_name(volume_keys_of_number(number)))), number) then false
  else if ~_is(volume_keys_read(WrittenNumber(number)), number) then false
  else _volume_keys_from(number + 1)

fn test_volume_keys_names_and_numbers (): bool =
  _is(volume_keys_read(_written("volume")), 0)
  && _is(volume_keys_read(_written("turn-pages")), 1)
  && _volume_keys_from(0)
  && _is_not_known(volume_keys_read(_written("chartreuse"))) && _is_not_known(volume_keys_read(WrittenNumber(2)))

fun _readout_from {number:nat | number <= READOUT_COUNT} .<READOUT_COUNT - number>. (number: int number): bool =
  if number >= 5 then true
  else if ~_is(readout_read(_written(readout_name(readout_of_number(number)))), number) then false
  else if ~_is(readout_read(WrittenNumber(number)), number) then false
  else _readout_from(number + 1)

fn test_readout_names_and_numbers (): bool =
  _is(readout_read(_written("pages-left")), 0)
  && _is(readout_read(_written("page-of-pages")), 1)
  && _is(readout_read(_written("chapter-of-chapters")), 2)
  && _is(readout_read(_written("time-left-in-chapter")), 3)
  && _is(readout_read(_written("time-left-in-book")), 4)
  && _readout_from(0)
  && _is_not_known(readout_read(_written("chartreuse"))) && _is_not_known(readout_read(WrittenNumber(5)))

fun _page_flow_from {number:nat | number <= PAGE_FLOW_COUNT} .<PAGE_FLOW_COUNT - number>. (number: int number): bool =
  if number >= 3 then true
  else if ~_is(page_flow_read(_written(page_flow_name(page_flow_of_number(number)))), number) then false
  else if ~_is(page_flow_read(WrittenNumber(number)), number) then false
  else _page_flow_from(number + 1)

fn test_page_flow_names_and_numbers (): bool =
  _is(page_flow_read(_written("pages")), 0)
  && _is(page_flow_read(_written("scroll")), 1)
  && _is(page_flow_read(_written("by-book")), 2)
  && _page_flow_from(0)
  && _is_not_known(page_flow_read(_written("chartreuse"))) && _is_not_known(page_flow_read(WrittenNumber(3)))

fun _column_count_from {number:nat | number <= COLUMN_COUNT_COUNT} .<COLUMN_COUNT_COUNT - number>. (number: int number): bool =
  if number >= 3 then true
  else if ~_is(column_count_read(_written(column_count_name(column_count_of_number(number)))), number) then false
  else if ~_is(column_count_read(WrittenNumber(number)), number) then false
  else _column_count_from(number + 1)

fn test_column_count_names_and_numbers (): bool =
  _is(column_count_read(_written("auto")), 0)
  && _is(column_count_read(_written("one")), 1)
  && _is(column_count_read(_written("two")), 2)
  && _column_count_from(0)
  && _is_not_known(column_count_read(_written("chartreuse"))) && _is_not_known(column_count_read(WrittenNumber(3)))

fun _ruby_display_from {number:nat | number <= RUBY_DISPLAY_COUNT} .<RUBY_DISPLAY_COUNT - number>. (number: int number): bool =
  if number >= 2 then true
  else if ~_is(ruby_display_read(_written(ruby_display_name(ruby_display_of_number(number)))), number) then false
  else if ~_is(ruby_display_read(WrittenNumber(number)), number) then false
  else _ruby_display_from(number + 1)

fn test_ruby_display_names_and_numbers (): bool =
  _is(ruby_display_read(_written("hidden")), 0)
  && _is(ruby_display_read(_written("shown")), 1)
  && _ruby_display_from(0)
  && _is_not_known(ruby_display_read(_written("chartreuse"))) && _is_not_known(ruby_display_read(WrittenNumber(2)))

fun _publisher_sizes_from {number:nat | number <= PUBLISHER_SIZES_COUNT} .<PUBLISHER_SIZES_COUNT - number>. (number: int number): bool =
  if number >= 2 then true
  else if ~_is(publisher_sizes_read(_written(publisher_sizes_name(publisher_sizes_of_number(number)))), number) then false
  else if ~_is(publisher_sizes_read(WrittenNumber(number)), number) then false
  else _publisher_sizes_from(number + 1)

fn test_publisher_sizes_names_and_numbers (): bool =
  _is(publisher_sizes_read(_written("in-proportion")), 0)
  && _is(publisher_sizes_read(_written("as-published")), 1)
  && _publisher_sizes_from(0)
  && _is_not_known(publisher_sizes_read(_written("chartreuse"))) && _is_not_known(publisher_sizes_read(WrittenNumber(2)))

fun _book_styles_from {number:nat | number <= BOOK_STYLES_COUNT} .<BOOK_STYLES_COUNT - number>. (number: int number): bool =
  if number >= 2 then true
  else if ~_is(book_styles_read(_written(book_styles_name(book_styles_of_number(number)))), number) then false
  else if ~_is(book_styles_read(WrittenNumber(number)), number) then false
  else _book_styles_from(number + 1)

fn test_book_styles_names_and_numbers (): bool =
  _is(book_styles_read(_written("on")), 0)
  && _is(book_styles_read(_written("off")), 1)
  && _book_styles_from(0)
  && _is_not_known(book_styles_read(_written("chartreuse"))) && _is_not_known(book_styles_read(WrittenNumber(2)))

fun _look_choice_from {number:nat | number <= LOOK_CHOICE_COUNT} .<LOOK_CHOICE_COUNT - number>. (number: int number): bool =
  if number >= 5 then true
  else if ~_is(look_choice_read(_written(look_choice_name(look_choice_of_number(number)))), number) then false
  else if ~_is(look_choice_read(WrittenNumber(number)), number) then false
  else _look_choice_from(number + 1)

fn test_look_choice_names_and_numbers (): bool =
  _is(look_choice_read(_written("device")), 0)
  && _is(look_choice_read(_written("material")), 1)
  && _is(look_choice_read(_written("hig")), 2)
  && _is(look_choice_read(_written("adwaita")), 3)
  && _is(look_choice_read(_written("fluent")), 4)
  && _look_choice_from(0)
  && _is_not_known(look_choice_read(_written("chartreuse"))) && _is_not_known(look_choice_read(WrittenNumber(5)))

fun _shelf_look_from {number:nat | number <= SHELF_LOOK_COUNT} .<SHELF_LOOK_COUNT - number>. (number: int number): bool =
  if number >= 3 then true
  else if ~_is(shelf_look_read(_written(shelf_look_name(shelf_look_of_number(number)))), number) then false
  else if ~_is(shelf_look_read(WrittenNumber(number)), number) then false
  else _shelf_look_from(number + 1)

fn test_shelf_look_names_and_numbers (): bool =
  _is(shelf_look_read(_written("dark-wood")), 0)
  && _is(shelf_look_read(_written("pale-wood")), 1)
  && _is(shelf_look_read(_written("painted")), 2)
  && _shelf_look_from(0)
  && _is_not_known(shelf_look_read(_written("chartreuse"))) && _is_not_known(shelf_look_read(WrittenNumber(3)))

fun _reading_ruler_from {number:nat | number <= READING_RULER_COUNT} .<READING_RULER_COUNT - number>. (number: int number): bool =
  if number >= 5 then true
  else if ~_is(reading_ruler_read(_written(reading_ruler_name(reading_ruler_of_number(number)))), number) then false
  else if ~_is(reading_ruler_read(WrittenNumber(number)), number) then false
  else _reading_ruler_from(number + 1)

fn test_reading_ruler_names_and_numbers (): bool =
  _is(reading_ruler_read(_written("off")), 0)
  && _is(reading_ruler_read(_written("underline")), 1)
  && _is(reading_ruler_read(_written("grey-bar")), 2)
  && _is(reading_ruler_read(_written("shade")), 3)
  && _is(reading_ruler_read(_written("lightbox")), 4)
  && _reading_ruler_from(0)
  && _is_not_known(reading_ruler_read(_written("chartreuse"))) && _is_not_known(reading_ruler_read(WrittenNumber(5)))

fun _ruler_lines_from {number:nat | number <= RULER_LINES_COUNT} .<RULER_LINES_COUNT - number>. (number: int number): bool =
  if number >= 3 then true
  else if ~_is(ruler_lines_read(_written(ruler_lines_name(ruler_lines_of_number(number)))), number) then false
  else if ~_is(ruler_lines_read(WrittenNumber(number)), number) then false
  else _ruler_lines_from(number + 1)

fn test_ruler_lines_names_and_numbers (): bool =
  _is(ruler_lines_read(_written("one")), 0)
  && _is(ruler_lines_read(_written("three")), 1)
  && _is(ruler_lines_read(_written("five")), 2)
  && _ruler_lines_from(0)
  && _is_not_known(ruler_lines_read(_written("chartreuse"))) && _is_not_known(ruler_lines_read(WrittenNumber(3)))

fun _sort_order_from {number:nat | number <= SORT_ORDER_COUNT} .<SORT_ORDER_COUNT - number>. (number: int number): bool =
  if number >= 5 then true
  else if ~_is(sort_order_read(_written(sort_order_name(sort_order_of_number(number)))), number) then false
  else if ~_is(sort_order_read(WrittenNumber(number)), number) then false
  else _sort_order_from(number + 1)

fn test_sort_order_names_and_numbers (): bool =
  _is(sort_order_read(_written("last-opened")), 0)
  && _is(sort_order_read(_written("title")), 1)
  && _is(sort_order_read(_written("author")), 2)
  && _is(sort_order_read(_written("date-added")), 3)
  && _is(sort_order_read(_written("series")), 4)
  && _sort_order_from(0)
  && _is_not_known(sort_order_read(_written("chartreuse"))) && _is_not_known(sort_order_read(WrittenNumber(5)))

fun _layout_from {number:nat | number <= LAYOUT_COUNT} .<LAYOUT_COUNT - number>. (number: int number): bool =
  if number >= 2 then true
  else if ~_is(layout_read(_written(layout_name(layout_of_number(number)))), number) then false
  else if ~_is(layout_read(WrittenNumber(number)), number) then false
  else _layout_from(number + 1)

fn test_layout_names_and_numbers (): bool =
  _is(layout_read(_written("list")), 0)
  && _is(layout_read(_written("grid")), 1)
  && _layout_from(0)
  && _is_not_known(layout_read(_written("chartreuse"))) && _is_not_known(layout_read(WrittenNumber(2)))

fun _book_filter_from {number:nat | number <= BOOK_FILTER_COUNT} .<BOOK_FILTER_COUNT - number>. (number: int number): bool =
  if number >= 4 then true
  else if ~_is(book_filter_read(_written(book_filter_name(book_filter_of_number(number)))), number) then false
  else if ~_is(book_filter_read(WrittenNumber(number)), number) then false
  else _book_filter_from(number + 1)

fn test_book_filter_names_and_numbers (): bool =
  _is(book_filter_read(_written("all")), 0)
  && _is(book_filter_read(_written("unread")), 1)
  && _is(book_filter_read(_written("being-read")), 2)
  && _is(book_filter_read(_written("finished")), 3)
  && _book_filter_from(0)
  && _is_not_known(book_filter_read(_written("chartreuse"))) && _is_not_known(book_filter_read(WrittenNumber(4)))

fun _shelf_from {number:nat | number <= SHELF_COUNT} .<SHELF_COUNT - number>. (number: int number): bool =
  if number >= 4 then true
  else if ~_is(shelf_read(_written(shelf_name(shelf_of_number(number)))), number) then false
  else if ~_is(shelf_read(WrittenNumber(number)), number) then false
  else _shelf_from(number + 1)

fn test_shelf_names_and_numbers (): bool =
  _is(shelf_read(_written("shelf")), 0)
  && _is(shelf_read(_written("hidden")), 1)
  && _is(shelf_read(_written("archived")), 2)
  && _is(shelf_read(_written("trash")), 3)
  && _shelf_from(0)
  && _is_not_known(shelf_read(_written("chartreuse"))) && _is_not_known(shelf_read(WrittenNumber(4)))

fn test_the_name_of_a_shelf_not_known_is_no_shelf (): bool =
  _is_not_known(shelf_read(_written("not-known"))) && _is_not_known(shelf_read(_written(shelf_name_not_known())))

fun _image_type_from {number:nat | number <= IMAGE_TYPE_COUNT} .<IMAGE_TYPE_COUNT - number>. (number: int number): bool =
  if number >= 7 then true
  else if ~_is(image_type_read(_written(image_type_name(image_type_of_number(number)))), number) then false
  else if ~_is(image_type_read(WrittenNumber(number)), number) then false
  else _image_type_from(number + 1)

fn test_image_type_names_and_numbers (): bool =
  _is(image_type_read(_written("none")), 0)
  && _is(image_type_read(_written("png")), 1)
  && _is(image_type_read(_written("jpeg")), 2)
  && _is(image_type_read(_written("gif")), 3)
  && _is(image_type_read(_written("svg")), 4)
  && _is(image_type_read(_written("webp")), 5)
  && _is(image_type_read(_written("jxl")), 6)
  && _image_type_from(0)
  && _is_not_known(image_type_read(_written("chartreuse"))) && _is_not_known(image_type_read(WrittenNumber(7)))

fun _text_direction_from {number:nat | number <= TEXT_DIRECTION_COUNT} .<TEXT_DIRECTION_COUNT - number>. (number: int number): bool =
  if number >= 4 then true
  else if ~_is(text_direction_read(_written(text_direction_name(text_direction_of_number(number)))), number) then false
  else if ~_is(text_direction_read(WrittenNumber(number)), number) then false
  else _text_direction_from(number + 1)

fn test_text_direction_names_and_numbers (): bool =
  _is(text_direction_read(_written("unset")), 0)
  && _is(text_direction_read(_written("ltr")), 1)
  && _is(text_direction_read(_written("rtl")), 2)
  && _is(text_direction_read(_written("auto")), 3)
  && _text_direction_from(0)
  && _is_not_known(text_direction_read(_written("chartreuse"))) && _is_not_known(text_direction_read(WrittenNumber(4)))

fn test_a_name_too_long_is_not_known (): bool = _is_not_known(font_read(WrittenNameTooLong()))
fn test_neither_name_nor_number_is_not_known (): bool = _is_not_known(font_read(WrittenOther()))
fn test_a_number_below_zero_is_not_known (): bool = _is_not_known(font_read(WrittenNumber(~1)))
fn test_a_name_stands_where_its_number_is_none_or_not_known (): bool =
  _is(choice_beside_number(shelf_read(_written("hidden")), ~1, 4), 1)
  && _is(choice_beside_number(shelf_read(_written("hidden")), 4, 4), 1)
  && _is(choice_beside_number(shelf_read(_written("hidden")), 1, 4), 1)
fn test_a_number_written_since_the_name_is_the_choice (): bool = _is(choice_beside_number(shelf_read(_written("hidden")), 2, 4), 2)
fn test_a_name_not_known_is_not_known_beside_a_number (): bool = _is_not_known(choice_beside_number(shelf_read(_written("chartreuse")), 0, 4))
(* a name is the whole word, as it is written: not its start, nor another case *)
fn test_a_part_of_a_name_is_not_known (): bool =
  _is_not_known(font_read(_written("lit"))) && _is_not_known(font_read(_written("literatas"))) && _is_not_known(font_read(_written("Literata")))

(* What choice_name_put writes at position is what stored_name_at reads there, and both end at the same byte *)
fn _put_and_read {position:nat | position < 7} (position: int position, name: choice_name, wanted: int): bool = let
  val out = $A.alloc<byte>(40)
  val put_end = choice_name_put(out, position, name)
  val @(written, read_end) = stored_name_at(out, 40, position)
  val () = $A.free<byte>(out)
in if put_end <> read_end then let val () = written_choice_free(written) in false end else _is(readout_read(written), wanted) end

fn test_a_name_put_is_the_name_read (): bool =
  _put_and_read(0, readout_name(TimeLeftInChapter()), 3) && _put_and_read(6, readout_name(PagesLeft()), 0)

end
