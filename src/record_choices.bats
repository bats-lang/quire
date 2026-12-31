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

end
