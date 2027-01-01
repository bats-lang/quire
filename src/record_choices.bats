(* record_choices -- the choices that only the stored records hold: an annotation's
   kind, a dictionary's state and files, sync's store and last result, each with
   its stored name and its frozen number, as choices.bats has the others
   (quire#1632, keyword: stored choice) *)

#include "share/atspre_staload.hats"
#use array as A
#use arith as AR

staload "choices.sats"

(* What an annotation is: a bookmark, or a highlight in its style *)
#pub stadef ANNOTATION_KIND_COUNT = 4

#pub datatype annotation_kind_at(number:int) =
  | Bookmark(0) of () | YellowHighlight(1) of () | OrangeHighlight(2) of () | UnderlinedHighlight(3) of ()

#pub typedef annotation_kind = [number:nat | number < ANNOTATION_KIND_COUNT] annotation_kind_at(number)

#pub fn annotation_kind_number {number:int} (choice: annotation_kind_at(number)): int number

implement annotation_kind_number (choice) =
  case+ choice of
  | Bookmark() => 0 | YellowHighlight() => 1 | OrangeHighlight() => 2 | UnderlinedHighlight() => 3

#pub fn annotation_kind_of_number {number:nat | number < ANNOTATION_KIND_COUNT} (number: int number): annotation_kind_at(number)

implement annotation_kind_of_number (number) =
  if number = 0 then Bookmark() else if number = 1 then YellowHighlight() else
  if number = 2 then OrangeHighlight() else UnderlinedHighlight()

#pub fn annotation_kind_name {number:int} (choice: annotation_kind_at(number)): choice_name

implement annotation_kind_name (choice) =
  case+ choice of
  | Bookmark() => "bookmark" | YellowHighlight() => "yellow" | OrangeHighlight() => "orange"
  | UnderlinedHighlight() => "underline"

fn _annotation_kind_name_at {number:nat | number < ANNOTATION_KIND_COUNT} (number: int number): choice_name = annotation_kind_name(annotation_kind_of_number(number))

#pub fn annotation_kind_read (written: written_choice): stored_choice(ANNOTATION_KIND_COUNT)

implement annotation_kind_read (written) = choice_read{ANNOTATION_KIND_COUNT}(written, 4, _annotation_kind_name_at)

(* Where a dictionary is: in Look up, or in the Trash *)
#pub stadef DICT_STATE_COUNT = 2

#pub datatype dict_state_at(number:int) =
  | Installed(0) of () | InTrash(1) of ()

#pub typedef dict_state = [number:nat | number < DICT_STATE_COUNT] dict_state_at(number)

#pub fn dict_state_number {number:int} (choice: dict_state_at(number)): int number

implement dict_state_number (choice) =
  case+ choice of
  | Installed() => 0 | InTrash() => 1

#pub fn dict_state_of_number {number:nat | number < DICT_STATE_COUNT} (number: int number): dict_state_at(number)

implement dict_state_of_number (number) =
  if number = 0 then Installed() else InTrash()

#pub fn dict_state_name {number:int} (choice: dict_state_at(number)): choice_name

implement dict_state_name (choice) =
  case+ choice of
  | Installed() => "installed" | InTrash() => "trash"

fn _dict_state_name_at {number:nat | number < DICT_STATE_COUNT} (number: int number): choice_name = dict_state_name(dict_state_of_number(number))

#pub fn dict_state_read (written: written_choice): stored_choice(DICT_STATE_COUNT)

implement dict_state_read (written) = choice_read{DICT_STATE_COUNT}(written, 2, _dict_state_name_at)

(* A dictionary's files, as they are stored: whether its .dict is compressed (a .dict.dz), and whether it has a .syn *)
#pub stadef DICT_FILES_COUNT = 4

#pub datatype dict_files_at(number:int) =
  | PlainDict(0) of () | CompressedDict(1) of () | PlainDictSynonyms(2) of () | CompressedDictSynonyms(3) of ()

#pub typedef dict_files = [number:nat | number < DICT_FILES_COUNT] dict_files_at(number)

#pub fn dict_files_number {number:int} (choice: dict_files_at(number)): int number

implement dict_files_number (choice) =
  case+ choice of
  | PlainDict() => 0 | CompressedDict() => 1 | PlainDictSynonyms() => 2 | CompressedDictSynonyms() => 3

#pub fn dict_files_of_number {number:nat | number < DICT_FILES_COUNT} (number: int number): dict_files_at(number)

implement dict_files_of_number (number) =
  if number = 0 then PlainDict() else if number = 1 then CompressedDict() else
  if number = 2 then PlainDictSynonyms() else CompressedDictSynonyms()

#pub fn dict_files_name {number:int} (choice: dict_files_at(number)): choice_name

implement dict_files_name (choice) =
  case+ choice of
  | PlainDict() => "plain" | CompressedDict() => "compressed" | PlainDictSynonyms() => "plain-synonyms"
  | CompressedDictSynonyms() => "compressed-synonyms"

fn _dict_files_name_at {number:nat | number < DICT_FILES_COUNT} (number: int number): choice_name = dict_files_name(dict_files_of_number(number))

#pub fn dict_files_read (written: written_choice): stored_choice(DICT_FILES_COUNT)

implement dict_files_read (written) = choice_read{DICT_FILES_COUNT}(written, 4, _dict_files_name_at)

(* The store sync keeps its file in (sync.bats) *)
#pub stadef STORE_KIND_COUNT = 6

#pub datatype store_kind_at(number:int) =
  | NoStoreKind(0) of () | WebDavKind(1) of () | AndroidKind(2) of () | BackupKind(3) of () | DropboxKind(4) of ()
  | FastmailKind(5) of ()

#pub typedef store_kind = [number:nat | number < STORE_KIND_COUNT] store_kind_at(number)

#pub fn store_kind_number {number:int} (choice: store_kind_at(number)): int number

implement store_kind_number (choice) =
  case+ choice of
  | NoStoreKind() => 0 | WebDavKind() => 1 | AndroidKind() => 2 | BackupKind() => 3 | DropboxKind() => 4
  | FastmailKind() => 5

#pub fn store_kind_of_number {number:nat | number < STORE_KIND_COUNT} (number: int number): store_kind_at(number)

implement store_kind_of_number (number) =
  if number = 0 then NoStoreKind() else if number = 1 then WebDavKind() else if number = 2 then AndroidKind() else
  if number = 3 then BackupKind() else if number = 4 then DropboxKind() else FastmailKind()

#pub fn store_kind_name {number:int} (choice: store_kind_at(number)): choice_name

implement store_kind_name (choice) =
  case+ choice of
  | NoStoreKind() => "none" | WebDavKind() => "webdav" | AndroidKind() => "android" | BackupKind() => "backup"
  | DropboxKind() => "dropbox" | FastmailKind() => "fastmail"

fn _store_kind_name_at {number:nat | number < STORE_KIND_COUNT} (number: int number): choice_name = store_kind_name(store_kind_of_number(number))

#pub fn store_kind_read (written: written_choice): stored_choice(STORE_KIND_COUNT)

implement store_kind_read (written) = choice_read{STORE_KIND_COUNT}(written, 6, _store_kind_name_at)

(* How a sync ended (sync.bats says what each is) *)
#pub stadef SYNC_RESULT_COUNT = 42

#pub datatype sync_result_at(number:int) =
  | NotSyncedYet(0) of () | Synced(1) of () | Unreachable(2) of () | WrongCredentials(3) of ()
  | FolderNotFound(4) of () | KeptChanging(5) of () | ServerError(6) of () | TooLarge(7) of () | Damaged(8) of ()
  | NoMemory(9) of () | Blocked(10) of () | Syncing(11) of () | NoAddress(12) of () | SignInAgain(13) of ()
  | NoGoogleAccount(14) of () | NotSetUp(15) of () | GoogleNotRegistered(16) of () | SignInCanceled(17) of ()
  | DropboxSignInAgain(18) of () | DropboxNotSetUp(19) of () | DropboxSignInRefused(20) of ()
  | DropboxSignInCanceled(21) of () | FastmailRefused(22) of () | GoogleSignInFailed(23) of ()
  | GoogleAccountNeeded(24) of () | GoogleUnreachable(25) of () | GoogleConsentShowing(26) of ()
  | GoogleUnexpected(27) of () | GoogleNoAnswer(28) of () | GoogleAsking(29) of () | GoogleNoToken(30) of ()
  | GoogleScriptNotLoaded(31) of () | GoogleRequestThrew(32) of () | GoogleAnswerUnread(33) of ()
  | BackupUnavailable(34) of () | BackupRejected(35) of () | BackupThrown(36) of () | BackupUnexpected(37) of ()
  | BackupReadUnavailable(38) of () | BackupReadRejected(39) of () | BackupReadThrown(40) of ()
  | BackupReadUnexpected(41) of ()

#pub typedef sync_result = [number:nat | number < SYNC_RESULT_COUNT] sync_result_at(number)

#pub fn sync_result_number {number:int} (choice: sync_result_at(number)): int number

implement sync_result_number (choice) =
  case+ choice of
  | NotSyncedYet() => 0 | Synced() => 1 | Unreachable() => 2 | WrongCredentials() => 3 | FolderNotFound() => 4
  | KeptChanging() => 5 | ServerError() => 6 | TooLarge() => 7 | Damaged() => 8 | NoMemory() => 9 | Blocked() => 10
  | Syncing() => 11 | NoAddress() => 12 | SignInAgain() => 13 | NoGoogleAccount() => 14 | NotSetUp() => 15
  | GoogleNotRegistered() => 16 | SignInCanceled() => 17 | DropboxSignInAgain() => 18 | DropboxNotSetUp() => 19
  | DropboxSignInRefused() => 20 | DropboxSignInCanceled() => 21 | FastmailRefused() => 22
  | GoogleSignInFailed() => 23 | GoogleAccountNeeded() => 24 | GoogleUnreachable() => 25
  | GoogleConsentShowing() => 26 | GoogleUnexpected() => 27 | GoogleNoAnswer() => 28 | GoogleAsking() => 29
  | GoogleNoToken() => 30 | GoogleScriptNotLoaded() => 31 | GoogleRequestThrew() => 32 | GoogleAnswerUnread() => 33
  | BackupUnavailable() => 34 | BackupRejected() => 35 | BackupThrown() => 36 | BackupUnexpected() => 37
  | BackupReadUnavailable() => 38 | BackupReadRejected() => 39 | BackupReadThrown() => 40
  | BackupReadUnexpected() => 41

#pub fn sync_result_of_number {number:nat | number < SYNC_RESULT_COUNT} (number: int number): sync_result_at(number)

implement sync_result_of_number (number) =
  if number = 0 then NotSyncedYet() else if number = 1 then Synced() else if number = 2 then Unreachable() else
  if number = 3 then WrongCredentials() else if number = 4 then FolderNotFound() else
  if number = 5 then KeptChanging() else if number = 6 then ServerError() else if number = 7 then TooLarge() else
  if number = 8 then Damaged() else if number = 9 then NoMemory() else if number = 10 then Blocked() else
  if number = 11 then Syncing() else if number = 12 then NoAddress() else if number = 13 then SignInAgain() else
  if number = 14 then NoGoogleAccount() else if number = 15 then NotSetUp() else
  if number = 16 then GoogleNotRegistered() else if number = 17 then SignInCanceled() else
  if number = 18 then DropboxSignInAgain() else if number = 19 then DropboxNotSetUp() else
  if number = 20 then DropboxSignInRefused() else if number = 21 then DropboxSignInCanceled() else
  if number = 22 then FastmailRefused() else if number = 23 then GoogleSignInFailed() else
  if number = 24 then GoogleAccountNeeded() else if number = 25 then GoogleUnreachable() else
  if number = 26 then GoogleConsentShowing() else if number = 27 then GoogleUnexpected() else
  if number = 28 then GoogleNoAnswer() else if number = 29 then GoogleAsking() else
  if number = 30 then GoogleNoToken() else if number = 31 then GoogleScriptNotLoaded() else
  if number = 32 then GoogleRequestThrew() else if number = 33 then GoogleAnswerUnread() else
  if number = 34 then BackupUnavailable() else if number = 35 then BackupRejected() else
  if number = 36 then BackupThrown() else if number = 37 then BackupUnexpected() else
  if number = 38 then BackupReadUnavailable() else if number = 39 then BackupReadRejected() else
  if number = 40 then BackupReadThrown() else BackupReadUnexpected()

#pub fn sync_result_name {number:int} (choice: sync_result_at(number)): choice_name

implement sync_result_name (choice) =
  case+ choice of
  | NotSyncedYet() => "not-synced-yet" | Synced() => "synced" | Unreachable() => "unreachable"
  | WrongCredentials() => "wrong-credentials" | FolderNotFound() => "folder-not-found"
  | KeptChanging() => "kept-changing" | ServerError() => "server-error" | TooLarge() => "too-large"
  | Damaged() => "damaged" | NoMemory() => "no-memory" | Blocked() => "blocked" | Syncing() => "syncing"
  | NoAddress() => "no-address" | SignInAgain() => "sign-in-again" | NoGoogleAccount() => "no-google-account"
  | NotSetUp() => "not-set-up" | GoogleNotRegistered() => "google-not-registered"
  | SignInCanceled() => "sign-in-canceled" | DropboxSignInAgain() => "dropbox-sign-in-again"
  | DropboxNotSetUp() => "dropbox-not-set-up" | DropboxSignInRefused() => "dropbox-sign-in-refused"
  | DropboxSignInCanceled() => "dropbox-sign-in-canceled" | FastmailRefused() => "fastmail-refused"
  | GoogleSignInFailed() => "google-sign-in-failed" | GoogleAccountNeeded() => "google-account-needed"
  | GoogleUnreachable() => "google-unreachable" | GoogleConsentShowing() => "google-consent-showing"
  | GoogleUnexpected() => "google-unexpected" | GoogleNoAnswer() => "google-no-answer"
  | GoogleAsking() => "google-asking" | GoogleNoToken() => "google-no-token"
  | GoogleScriptNotLoaded() => "google-script-not-loaded" | GoogleRequestThrew() => "google-request-threw"
  | GoogleAnswerUnread() => "google-answer-unread" | BackupUnavailable() => "backup-unavailable"
  | BackupRejected() => "backup-rejected" | BackupThrown() => "backup-thrown"
  | BackupUnexpected() => "backup-unexpected" | BackupReadUnavailable() => "backup-read-unavailable"
  | BackupReadRejected() => "backup-read-rejected" | BackupReadThrown() => "backup-read-thrown"
  | BackupReadUnexpected() => "backup-read-unexpected"

fn _sync_result_name_at {number:nat | number < SYNC_RESULT_COUNT} (number: int number): choice_name = sync_result_name(sync_result_of_number(number))

#pub fn sync_result_read (written: written_choice): stored_choice(SYNC_RESULT_COUNT)

implement sync_result_read (written) = choice_read{SYNC_RESULT_COUNT}(written, 42, _sync_result_name_at)

(* A book's choices as its record holds them: its shelf, its cover's type, and the directions of its title and its
   author (title + 4 * author, as bnums has them); a choice this version does not know is its default here and is
   counted, and what the record holds of it is kept by book_names_put. One whose name is lost with its group of the record
   (the number beside a name is -1, which is no choice's) is its default too, as a lost number is, and is lost, not unknown *)
#pub typedef book_choices = @{
  shelf = shelf, shelf_known = bool, cover = image_type, cover_known = bool,
  directions = Int, title_known = bool, author_known = bool, directions_known = bool, not_known = int,
  shelf_lost = bool, cover_lost = bool, directions_lost = bool }

(* The choice whose name (a length byte, then the name) is at position, or its number where the length is 0 or the names
   have ended. A book's record holds four: the shelf's, the cover's, the title's direction's and the author's *)
#pub fn named_or_number_at {l:agz}{n:nat}{position:nat | position <= n}
  (names: !$A.arr(byte, l, n), n: int n, position: int position, number: int): [stop:nat | position <= stop; stop <= n] @(written_choice, int stop)

implement named_or_number_at (names, n, position, number) =
  if position >= n then @(WrittenNumber(number), n)
  else if byte2int0($A.get<byte>(names, position)) = 0 then @(WrittenNumber(number), position + 1)
  else let val @(written, stop) = stored_name_at(names, n, position) in @(written, stop) end

fn _shelf_of (read: stored_choice(SHELF_COUNT)): @(shelf, bool) =
  case+ read of ~Chosen(number) => @(shelf_of_number(number), true) | ~NotKnown(_) => @(OnShelf(), false)

fn _cover_of (read: stored_choice(IMAGE_TYPE_COUNT)): @(image_type, bool) =
  case+ read of ~Chosen(number) => @(image_type_of_number(number), true) | ~NotKnown(_) => @(NotAnImage(), false)

fn _direction_of (read: stored_choice(TEXT_DIRECTION_COUNT)): @(Int, bool) =
  case+ read of ~Chosen(number) => @(number, true) | ~NotKnown(_) => @(0, false)

(* Whether a choice's name is lost: none is there, and the number is the one beside a name *)
fn _is_lost (written: !written_choice): bool = case+ written of WrittenNumber(number) => number = ~1 | _ => false

(* 1 for a choice not known *)
fn _unread (known: bool): int = if known then 0 else 1

#pub fn book_choices_read {l:agz}{n:nat} (names: !$A.arr(byte, l, n), n: int n, shelf_number: Int, cover_number: Int, directions: Int): book_choices

implement book_choices_read (names, n, shelf_number, cover_number, directions) = let
  val author_number = (if directions < 0 then ~1 else directions / 4): Int
  val title_number = (if directions < 0 then ~1 else directions - 4 * author_number): Int
  val @(shelf_written, shelf_end) = named_or_number_at(names, n, 0, shelf_number)
  val @(cover_written, cover_end) = named_or_number_at(names, n, shelf_end, cover_number)
  val @(title_written, title_end) = named_or_number_at(names, n, cover_end, title_number)
  val @(author_written, _) = named_or_number_at(names, n, title_end, author_number)
  val shelf_lost = _is_lost(shelf_written)
  val cover_lost = _is_lost(cover_written)
  val title_lost = _is_lost(title_written)
  val author_lost = _is_lost(author_written)
  val @(shelf, shelf_known) = _shelf_of(choice_beside_number(shelf_read(shelf_written), shelf_number, 4))
  val @(cover, cover_known) = _cover_of(choice_beside_number(image_type_read(cover_written), cover_number, 7))
  val @(title, title_known) = _direction_of(choice_beside_number(text_direction_read(title_written), title_number, 4))
  val @(author, author_known) = _direction_of(choice_beside_number(text_direction_read(author_written), author_number, 4))
  val shelf_known = (if shelf_lost then true else shelf_known): bool
  val cover_known = (if cover_lost then true else cover_known): bool
  val title_known = (if title_lost then true else title_known): bool
  val author_known = (if author_lost then true else author_known): bool
  val directions_known = (if title_known then author_known else false): bool
in
  @{ shelf = shelf, shelf_known = shelf_known, cover = cover, cover_known = cover_known,
     directions = title + 4 * author, title_known = title_known, author_known = author_known, directions_known = directions_known,
     not_known = _unread(shelf_known) + _unread(cover_known) + _unread(directions_known),
     shelf_lost = shelf_lost, cover_lost = cover_lost, directions_lost = (if title_lost then true else author_lost): bool }
end

(* The same where only numbers are stored (the library of before the records) *)
#pub fn book_choices_of_numbers (shelf_number: Int, cover_number: Int, directions: Int): book_choices

implement book_choices_of_numbers (shelf_number, cover_number, directions) = let
  val names = $A.alloc<byte>(1)
  val read = book_choices_read(names, 1, shelf_number, cover_number, directions)
  val () = $A.free<byte>(names)
in read end

(* What a book's record is given for one of its choices: what it holds already, a name no table here has included, or
   the choice's own name (keyword: stored choice) *)
#pub datavtype name_written = NameStays | NameIs of (choice_name)

#pub vtypedef names_written = @{ shelf = name_written, cover = name_written, title = name_written, author = name_written }

(* fixture: a-choice-named-by-its-number *)
(* A direction the app holds as its number, by its name *)
#pub fn direction_named (direction: Int): name_written

implement direction_named (direction) =
  case+ text_direction_read(WrittenNumber(direction)) of
  | ~Chosen(number) => NameIs(text_direction_name(text_direction_of_number(number)))
  | ~NotKnown(_) => NameStays()

fn _is_stay (written: !name_written): bool = case+ written of NameStays() => true | NameIs(_) => false

fn _name_written_free (written: name_written): void = case+ written of ~NameStays() => () | ~NameIs(_) => ()

(* The bytes of names from from to stop, onto out at out_at: where they end *)
fun _bytes_kept {l,out_loc:agz}{size,out_size:nat}{from,stop,out_at:nat | from <= stop; stop <= size; out_at + stop - from <= out_size} .<stop - from>.
  (names: !$A.arr(byte, l, size), from: int from, stop: int stop, out: !$A.arr(byte, out_loc, out_size), out_at: int out_at): int(out_at + stop - from) =
  if from >= stop then out_at
  else let val () = $A.set<byte>(out, out_at, $A.get<byte>(names, from)) in _bytes_kept(names, from + 1, stop, out, out_at + 1) end

(* The most bytes a book's four names take, each after its length *)
#define NAMES_MOST 132

(* The name at position of names, of n bytes, put onto out as written says, 0 where there is none: where the next stored
   name is, and where this one ends in out. A stored name is at most CHOICE_NAME_MAX bytes, and is cut there *)
fn _one_name_put {l,out_loc:agz}{size:nat}{n:nat | n <= size}{position:nat | position <= n}{out_at:nat | out_at + 33 <= NAMES_MOST}
  (names: !$A.arr(byte, l, size), n: int n, position: int position, out: !$A.arr(byte, out_loc, NAMES_MOST), out_at: int out_at, written: name_written)
  : [next,stop:nat | position <= next; next <= n; out_at < stop; stop <= out_at + 33] @(int next, int stop) = let
  val next = (if position >= n then n
    else let
      val end_at = position + 1 + $AR.low_byte(byte2int0($A.get<byte>(names, position)))
    in if end_at > n then n else end_at end): [next:nat | position <= next; next <= n] int next
in
  case+ written of
  | ~NameIs(name) => let val stop = choice_name_put(out, out_at, name) in @(next, stop) end
  | ~NameStays() =>
    if next <= position + 1 then let val () = $A.write_byte(out, out_at, 0) in @(next, out_at + 1) end
    else let
      val name_len = next - position - 1
      val name_len = (if name_len > 32 then 32 else name_len): [len:pos | len <= 32; position + 1 + len <= n] int len
      val () = $A.write_byte(out, out_at, name_len)
      val stop = _bytes_kept(names, position + 1, position + 1 + name_len, out, out_at + 1)
    in @(next, stop) end
end

(* What a book's record holds as names, names being what it holds now, once its choices are written as written says:
   names itself when each stays. What follows the four is kept, where there is room for all of it *)
#pub fn book_names_put {l:agz}{n:nat | n < 256} (names: $A.arr(byte, l, n + 1), n: int n, written: names_written)
  : [put_loc:agz][put:nat | put < 256] @($A.arr(byte, put_loc, put + 1), int put)

implement book_names_put {l}{n} (names, n, written) = let
  val @{ shelf = shelf, cover = cover, title = title, author = author } = written
  val all_stay = (if _is_stay(shelf) then (if _is_stay(cover) then (if _is_stay(title) then _is_stay(author) else false) else false) else false): bool
in
  if all_stay then let
    val () = _name_written_free(shelf)
    val () = _name_written_free(cover)
    val () = _name_written_free(title)
    val () = _name_written_free(author)
  in @(names, n) end
  else let
    val out = $A.alloc<byte>(NAMES_MOST)
    val @(cover_at, shelf_end) = _one_name_put(names, n, 0, out, 0, shelf)
    val @(title_at, cover_end) = _one_name_put(names, n, cover_at, out, shelf_end, cover)
    val @(author_at, title_end) = _one_name_put(names, n, title_at, out, cover_end, title)
    val [rest_at:int, author_end:int] @(rest_at, author_end) = _one_name_put(names, n, author_at, out, title_end, author)
    val rest_end = (if author_end + (n - rest_at) < 256 then n else rest_at): [rest_end:nat | rest_at <= rest_end; rest_end <= n; author_end + rest_end - rest_at < 256] int rest_end
    val put = author_end + (rest_end - rest_at)
    val copy = $A.alloc<byte>(put + 1)
    val rest_onto = _bytes_kept(out, 0, author_end, copy, 0)
    val _ = _bytes_kept(names, rest_at, rest_end, copy, rest_onto)
    val () = $A.free<byte>(out)
    val () = $A.free<byte>(names)
  in @(copy, put) end
end

(* Where the forms with names are stored, and what keeps an older Quire off them (quire#1632, quire#1633, keyword: named
   key). An app of before that knows no names: it would take a name's bytes for numbers, or for nothing stored, and save over
   them. So a form with names is where that app refuses it, or where
   it does not look.

   Refused, by a gate that app has. Each gate's value with names is 2, where it was 1, and this version reads both:
   - a book's record in the library with a name in it: its format version and its least version (its bytes 5 and 6;
     READER, record.bats). That app says a newer Quire wrote it, and leaves it as it is;
   - the sync file and the backup: their "quire" member, which stays their first (file_format_known). That app says it cannot
     read the file, and neither merges it, restores of it, nor writes over it.

   Not seen, under a key of its own, for a record that has no gate. This version reads the key of names first, and the one of
   before names only when there is nothing under it (named_record.bats). <id> is the book's 14 digits, as lib_key has them:

     the record                          with names           its first bytes   before names
     the settings                        "settings"           a JSON object     "set"
     the dictionaries                    "dictionaries"       "QDC2"            "dicts"
     the store sync was set to           "sync-store"         "QS3\n"           "sync"
     how the last sync ended             "sync-last"          "QS2\n"           "sync-state"
     a book's annotations                "annotations/<id>"   "QA4\n"           "a<id>"
     what is kept of a book not here     "unimported/<id>"    "QO2\n"           "o<id>"

   A save writes the key of names alone, and leaves the other as it was: the older app goes on with what it last knew, and
   what it saves there is not read here. A record deleted is deleted under both, so that the older one does not stand in for
   it. Where a later form than these is, a save and a delete leave it and the older one as they are, and say so
   (named_record.bats, keyword: newer form). These keys and numbers never change *)
#pub datavtype stored_record =
  | SettingsStored of () | DictionariesStored of () | SyncStoreStored of () | LastSyncStored of ()
  | AnnotationsStored of (int, int)  (* the book's id *)
  | UnimportedStored of (int, int)

#pub fn stored_record_free (record: stored_record): void

implement stored_record_free (record) =
  case+ record of
  | ~SettingsStored() => () | ~DictionariesStored() => () | ~SyncStoreStored() => () | ~LastSyncStored() => ()
  | ~AnnotationsStored(_, _) => () | ~UnimportedStored(_, _) => ()

(* A key, or what a book's key begins with *)
#pub typedef key_text = [text_len:pos | text_len <= 16] string text_len

#pub fn named_key_text (record: !stored_record): key_text

implement named_key_text (record) =
  case+ record of
  | SettingsStored() => "settings" | DictionariesStored() => "dictionaries" | SyncStoreStored() => "sync-store"
  | LastSyncStored() => "sync-last" | AnnotationsStored(_, _) => "annotations/" | UnimportedStored(_, _) => "unimported/"

#pub fn numbered_key_text (record: !stored_record): key_text

implement numbered_key_text (record) =
  case+ record of
  | SettingsStored() => "set" | DictionariesStored() => "dicts" | SyncStoreStored() => "sync"
  | LastSyncStored() => "sync-state" | AnnotationsStored(_, _) => "a" | UnimportedStored(_, _) => "o"

(* Whether this version reads a sync file or a backup whose "quire" member is this number: 1, before names, or 2, with them *)
#pub fn file_format_known (number: int): bool

implement file_format_known (number) = if number = 1 then true else number = 2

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

fun _annotation_kind_from {number:nat | number <= ANNOTATION_KIND_COUNT} .<ANNOTATION_KIND_COUNT - number>. (number: int number): bool =
  if number >= 4 then true
  else if ~_is(annotation_kind_read(_written(annotation_kind_name(annotation_kind_of_number(number)))), number) then false
  else if ~_is(annotation_kind_read(WrittenNumber(number)), number) then false
  else _annotation_kind_from(number + 1)

fn test_annotation_kind_names_and_numbers (): bool =
  _is(annotation_kind_read(_written("bookmark")), 0)
  && _is(annotation_kind_read(_written("yellow")), 1)
  && _is(annotation_kind_read(_written("orange")), 2)
  && _is(annotation_kind_read(_written("underline")), 3)
  && _annotation_kind_from(0)
  && _is_not_known(annotation_kind_read(_written("chartreuse"))) && _is_not_known(annotation_kind_read(WrittenNumber(4)))

fun _dict_state_from {number:nat | number <= DICT_STATE_COUNT} .<DICT_STATE_COUNT - number>. (number: int number): bool =
  if number >= 2 then true
  else if ~_is(dict_state_read(_written(dict_state_name(dict_state_of_number(number)))), number) then false
  else if ~_is(dict_state_read(WrittenNumber(number)), number) then false
  else _dict_state_from(number + 1)

fn test_dict_state_names_and_numbers (): bool =
  _is(dict_state_read(_written("installed")), 0)
  && _is(dict_state_read(_written("trash")), 1)
  && _dict_state_from(0)
  && _is_not_known(dict_state_read(_written("chartreuse"))) && _is_not_known(dict_state_read(WrittenNumber(2)))

fun _dict_files_from {number:nat | number <= DICT_FILES_COUNT} .<DICT_FILES_COUNT - number>. (number: int number): bool =
  if number >= 4 then true
  else if ~_is(dict_files_read(_written(dict_files_name(dict_files_of_number(number)))), number) then false
  else if ~_is(dict_files_read(WrittenNumber(number)), number) then false
  else _dict_files_from(number + 1)

fn test_dict_files_names_and_numbers (): bool =
  _is(dict_files_read(_written("plain")), 0)
  && _is(dict_files_read(_written("compressed")), 1)
  && _is(dict_files_read(_written("plain-synonyms")), 2)
  && _is(dict_files_read(_written("compressed-synonyms")), 3)
  && _dict_files_from(0)
  && _is_not_known(dict_files_read(_written("chartreuse"))) && _is_not_known(dict_files_read(WrittenNumber(4)))

fun _store_kind_from {number:nat | number <= STORE_KIND_COUNT} .<STORE_KIND_COUNT - number>. (number: int number): bool =
  if number >= 6 then true
  else if ~_is(store_kind_read(_written(store_kind_name(store_kind_of_number(number)))), number) then false
  else if ~_is(store_kind_read(WrittenNumber(number)), number) then false
  else _store_kind_from(number + 1)

fn test_store_kind_names_and_numbers (): bool =
  _is(store_kind_read(_written("none")), 0)
  && _is(store_kind_read(_written("webdav")), 1)
  && _is(store_kind_read(_written("android")), 2)
  && _is(store_kind_read(_written("backup")), 3)
  && _is(store_kind_read(_written("dropbox")), 4)
  && _is(store_kind_read(_written("fastmail")), 5)
  && _store_kind_from(0)
  && _is_not_known(store_kind_read(_written("chartreuse"))) && _is_not_known(store_kind_read(WrittenNumber(6)))

fun _sync_result_from {number:nat | number <= SYNC_RESULT_COUNT} .<SYNC_RESULT_COUNT - number>. (number: int number): bool =
  if number >= 42 then true
  else if ~_is(sync_result_read(_written(sync_result_name(sync_result_of_number(number)))), number) then false
  else if ~_is(sync_result_read(WrittenNumber(number)), number) then false
  else _sync_result_from(number + 1)

fn test_sync_result_names_and_numbers (): bool =
  _is(sync_result_read(_written("not-synced-yet")), 0)
  && _is(sync_result_read(_written("synced")), 1)
  && _is(sync_result_read(_written("unreachable")), 2)
  && _is(sync_result_read(_written("wrong-credentials")), 3)
  && _is(sync_result_read(_written("folder-not-found")), 4)
  && _is(sync_result_read(_written("kept-changing")), 5)
  && _is(sync_result_read(_written("server-error")), 6)
  && _is(sync_result_read(_written("too-large")), 7)
  && _is(sync_result_read(_written("damaged")), 8)
  && _is(sync_result_read(_written("no-memory")), 9)
  && _is(sync_result_read(_written("blocked")), 10)
  && _is(sync_result_read(_written("syncing")), 11)
  && _is(sync_result_read(_written("no-address")), 12)
  && _is(sync_result_read(_written("sign-in-again")), 13)
  && _is(sync_result_read(_written("no-google-account")), 14)
  && _is(sync_result_read(_written("not-set-up")), 15)
  && _is(sync_result_read(_written("google-not-registered")), 16)
  && _is(sync_result_read(_written("sign-in-canceled")), 17)
  && _is(sync_result_read(_written("dropbox-sign-in-again")), 18)
  && _is(sync_result_read(_written("dropbox-not-set-up")), 19)
  && _is(sync_result_read(_written("dropbox-sign-in-refused")), 20)
  && _is(sync_result_read(_written("dropbox-sign-in-canceled")), 21)
  && _is(sync_result_read(_written("fastmail-refused")), 22)
  && _is(sync_result_read(_written("google-sign-in-failed")), 23)
  && _is(sync_result_read(_written("google-account-needed")), 24)
  && _is(sync_result_read(_written("google-unreachable")), 25)
  && _is(sync_result_read(_written("google-consent-showing")), 26)
  && _is(sync_result_read(_written("google-unexpected")), 27)
  && _is(sync_result_read(_written("google-no-answer")), 28)
  && _is(sync_result_read(_written("google-asking")), 29)
  && _is(sync_result_read(_written("google-no-token")), 30)
  && _is(sync_result_read(_written("google-script-not-loaded")), 31)
  && _is(sync_result_read(_written("google-request-threw")), 32)
  && _is(sync_result_read(_written("google-answer-unread")), 33)
  && _is(sync_result_read(_written("backup-unavailable")), 34)
  && _is(sync_result_read(_written("backup-rejected")), 35)
  && _is(sync_result_read(_written("backup-thrown")), 36)
  && _is(sync_result_read(_written("backup-unexpected")), 37)
  && _is(sync_result_read(_written("backup-read-unavailable")), 38)
  && _is(sync_result_read(_written("backup-read-rejected")), 39)
  && _is(sync_result_read(_written("backup-read-thrown")), 40)
  && _is(sync_result_read(_written("backup-read-unexpected")), 41)
  && _sync_result_from(0)
  && _is_not_known(sync_result_read(_written("chartreuse"))) && _is_not_known(sync_result_read(WrittenNumber(42)))


(* A book's four names one after another, as its record holds them, the byte past them 0; "" is no name *)
typedef any_name = [name_len:nat | name_len <= CHOICE_NAME_MAX] string name_len

fun _name_put {l:agz}{at,name_len:nat | at + name_len <= 200}{i:nat | i <= name_len} .<name_len - i>.
  (out: !$A.arr(byte, l, 200), at: int at, name: string name_len, name_len: int name_len, i: int i): void =
  if i >= name_len then ()
  else let val () = $A.write_byte(out, at + i, $AR.byte_of_char(string_get_at(name, i))) in _name_put(out, at, name, name_len, i + 1) end

fn _name_add {l:agz}{at:nat | at <= 160} (out: !$A.arr(byte, l, 200), at: int at, name: any_name): [stop:nat | at < stop; stop <= at + 33] int stop = let
  val name_len = g1u2i(string1_length(name))
  val () = $A.write_byte(out, at, name_len)
  val () = _name_put(out, at + 1, name, name_len, 0)
in at + 1 + name_len end

fn _four_names (shelf: any_name, cover: any_name, title: any_name, author: any_name): [l:agz][n:nat | n < 200] @($A.arr(byte, l, 200), int n) = let
  val out = $A.alloc<byte>(200)
  val at = _name_add(out, 0, shelf)
  val at = _name_add(out, at, cover)
  val at = _name_add(out, at, title)
  val at = _name_add(out, at, author)
in @(out, at) end

(* The choices of a book whose names and numbers are these, as shelf, cover, directions and how many are not known *)
fn _book_reads (shelf: any_name, cover: any_name, title: any_name, author: any_name, shelf_written: Int, cover_written: Int, directions: Int,
                wanted_shelf: int, wanted_cover: int, wanted_directions: int, wanted_not_known: int): bool = let
  val @(names, _) = _four_names(shelf, cover, title, author)
  val read = book_choices_read(names, 200, shelf_written, cover_written, directions)
  val () = $A.free<byte>(names)
in
  shelf_number(read.shelf) = wanted_shelf && image_type_number(read.cover) = wanted_cover
  && read.directions = wanted_directions && read.not_known = wanted_not_known
end

fn test_a_book_s_choices_by_name (): bool =
  _book_reads("hidden", "jpeg", "rtl", "auto", ~1, ~1, ~1, 1, 2, 14, 0)
  && _book_reads("trash", "none", "unset", "ltr", 3, 0, 4, 3, 0, 4, 0)
fn test_a_book_s_choices_by_number (): bool =
  _book_reads("", "", "", "", 2, 6, 13, 2, 6, 13, 0) && _book_reads("", "", "", "", 0, 0, 0, 0, 0, 0, 0)
fn test_a_book_s_choice_by_name_beside_others_by_number (): bool = _book_reads("", "svg", "", "", 1, 4, 2, 1, 4, 2, 0)
fn test_a_book_s_number_written_since_the_name (): bool = _book_reads("hidden", "jpeg", "rtl", "auto", 2, 1, 5, 2, 1, 5, 0)
fn test_a_book_s_names_not_known_are_counted (): bool =
  _book_reads("lent", "jpeg", "rtl", "auto", 0, 2, 14, 0, 2, 14, 1)
  && _book_reads("lent", "heif", "vertical", "auto", 0, 0, 0, 0, 0, 0, 3)
fn test_a_book_s_numbers_not_known_are_counted (): bool =
  _book_reads("", "", "", "", 4, 7, 16, 0, 0, 0, 3)

(* the group of the names gone from a record: each choice is its default and lost, and none is taken for unknown *)
fn test_a_book_s_names_lost_are_defaults_and_lost (): bool = let
  val @(names, _) = _four_names("", "", "", "")
  val read = book_choices_read(names, 200, ~1, ~1, ~1)
  val of_numbers = book_choices_read(names, 200, 0, 0, 0)
  val () = $A.free<byte>(names)
in
  read.shelf_lost && read.cover_lost && read.directions_lost && read.not_known = 0 && shelf_number(read.shelf) = 0
  && ~of_numbers.shelf_lost && ~of_numbers.cover_lost && ~of_numbers.directions_lost
end

fun _same_bytes {l,other_loc:agz}{n,m:nat}{count:nat | count <= n; count <= m}{i:nat | i <= count} .<count - i>.
  (bytes: !$A.arr(byte, l, n), other: !$A.arr(byte, other_loc, m), count: int count, i: int i): bool =
  if i >= count then true
  else if byte2int0($A.get<byte>(bytes, i)) <> byte2int0($A.get<byte>(other, i)) then false
  else _same_bytes(bytes, other, count, i + 1)

fun _bytes_onto {l,other_loc:agz}{n,m:nat}{count:nat | count <= n; count <= m}{i:nat | i <= count} .<count - i>.
  (bytes: !$A.arr(byte, l, n), other: !$A.arr(byte, other_loc, m), count: int count, i: int i): void =
  if i >= count then ()
  else let val () = $A.set<byte>(other, i, $A.get<byte>(bytes, i)) in _bytes_onto(bytes, other, count, i + 1) end

(* Whether the names of a book, put as written says, are the wanted ones *)
fn _put_as (shelf: any_name, author: any_name, written: names_written, wanted_shelf: any_name, wanted_cover: any_name, wanted_title: any_name, wanted_author: any_name): bool = let
  val @(names, n) = _four_names(shelf, "jpeg", "", author)
  val exact = $A.alloc<byte>(n + 1)
  val () = _bytes_onto(names, exact, n, 0)
  val () = $A.free<byte>(names)
  val @(put, put_len) = book_names_put(exact, n, written)
  val @(wanted, wanted_len) = _four_names(wanted_shelf, wanted_cover, wanted_title, wanted_author)
  val same = (if put_len <> wanted_len then false else _same_bytes(put, wanted, put_len, 0)): bool
  val () = $A.free<byte>(put)
  val () = $A.free<byte>(wanted)
in same end

fn test_a_book_s_names_stay_when_nothing_is_written (): bool =
  _put_as("lent", "rtl", @{ shelf = NameStays(), cover = NameStays(), title = NameStays(), author = NameStays() }, "lent", "jpeg", "", "rtl")
fn test_a_moved_book_s_shelf_is_written_by_name_and_the_others_stay (): bool =
  _put_as("lent", "vertical", @{ shelf = NameIs(shelf_name(Trash())), cover = NameStays(), title = NameStays(), author = NameStays() }, "trash", "jpeg", "", "vertical")
fn test_a_book_s_directions_are_written_by_name_and_its_shelf_stays (): bool =
  _put_as("lent", "", @{ shelf = NameStays(), cover = NameStays(), title = direction_named(2), author = direction_named(0) }, "lent", "jpeg", "rtl", "unset")

(* a book with no names yet, or one of before names, has four once each is written *)
fn test_a_new_book_s_choices_are_all_names (): bool = let
  val none = $A.alloc<byte>(1)
  val @(put, put_len) = book_names_put(none, 0, @{ shelf = NameIs(shelf_name(Hidden())), cover = NameIs(image_type_name(NotAnImage())), title = direction_named(1), author = direction_named(3) })
  val read = book_choices_read(put, put_len + 1, ~1, ~1, ~1)
  val () = $A.free<byte>(put)
in
  shelf_number(read.shelf) = 1 && image_type_number(read.cover) = 0 && read.directions = 13 && read.not_known = 0
end

(* a direction no table has gives no name: what the record holds stays *)
fn test_a_direction_not_known_is_not_named (): bool =
  (case+ direction_named(4) of ~NameStays() => true | ~NameIs(_) => false)

(* what a later version keeps after the four names stays *)
fn test_what_follows_the_four_names_stays (): bool = let
  val @(names, n) = _four_names("shelf", "", "", "")
  val exact = $A.alloc<byte>(n + 1)
  val () = _bytes_onto(names, exact, n, 0)
  val () = $A.free<byte>(names)
  (* the record's four are "shelf" and three of none, 9 bytes; a fifth of one byte follows them *)
  val more = $A.alloc<byte>(n + 3)
  val () = _bytes_onto(exact, more, n, 0)
  val () = $A.free<byte>(exact)
  val () = $A.write_byte(more, n, 1)
  val () = $A.write_byte(more, n + 1, 120)
  val @(put, put_len) = book_names_put(more, n + 2, @{ shelf = NameIs(shelf_name(Trash())), cover = NameStays(), title = NameStays(), author = NameStays() })
  val last = (if put_len < 1 then 0 else byte2int0($A.get<byte>(put, put_len - 1))): int
  val () = $A.free<byte>(put)
in put_len = n + 2 && last = 120 end

(* The keys and the files' numbers, written out here a second time so that none changes unseen *)

fun _same_from {text_len:nat}{i:nat | i <= text_len} .<text_len - i>. (text: string text_len, wanted: string text_len, text_len: int text_len, i: int i): bool =
  if i >= text_len then true
  else if char2int0(string_get_at(text, i)) <> char2int0(string_get_at(wanted, i)) then false
  else _same_from(text, wanted, text_len, i + 1)

fn _same_text (text: key_text, wanted: key_text): bool = let
  val text_len = g1u2i(string1_length(text))
  val wanted_len = g1u2i(string1_length(wanted))
in if text_len <> wanted_len then false else _same_from(text, wanted, text_len, 0) end

fn _keys_are (record: stored_record, named: key_text, numbered: key_text): bool = let
  val same = (if _same_text(named_key_text(record), named) then _same_text(numbered_key_text(record), numbered) else false): bool
  val () = stored_record_free(record)
in same end

fn test_record_keys (): bool =
  _keys_are(SettingsStored(), "settings", "set")
  && _keys_are(DictionariesStored(), "dictionaries", "dicts")
  && _keys_are(SyncStoreStored(), "sync-store", "sync")
  && _keys_are(LastSyncStored(), "sync-last", "sync-state")
  && _keys_are(AnnotationsStored(1, 2), "annotations/", "a")
  && _keys_are(UnimportedStored(1, 2), "unimported/", "o")
  && ~_keys_are(SettingsStored(), "settingz", "set")

fn test_file_formats_known (): bool =
  file_format_known(1) && file_format_known(2) && ~file_format_known(0) && ~file_format_known(3)

end
