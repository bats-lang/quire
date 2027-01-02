(* import -- EPUB files into the library, and stored books reopened *)

#target wasm begin

#include "share/atspre_staload.hats"
#use array as A
#use arith as AR
#use promise as P
#use result as R
#use sha256 as SHA
#use str as S
#use xml-tree as X
#use zip as Z

staload "choices.sats"
staload "ui.sats"
staload "notice.sats"
staload "modal.sats"
staload "book.sats"
staload "text_proved.sats"
staload "outside_chain.sats"
staload "zipcheck.sats"
staload "paths.sats"
staload "epub_xml.sats"
staload "entity.sats"
staload "library.sats"
staload "stored_key.sats"
staload "backup.sats"
staload "annot.sats"
staload "chapter_hrefs.sats"
staload "file_version.sats"
staload "mem.sats"
staload "clock.sats"
staload "app.sats"
staload "platform.sats"
staload IDB = "wasm.bats-packages.dev/bridge/src/idb.sats"
staload KV = "wasm.bats-packages.dev/bridge/src/kv.sats"
staload BAPP = "wasm.bats-packages.dev/bridge/src/app.sats"
staload "unreadable.sats"
staload "stored_file.sats"
staload BF = "wasm.bats-packages.dev/bridge/src/file.sats"
staload TM = "wasm.bats-packages.dev/bridge/src/timer.sats"
staload BD = "wasm.bats-packages.dev/bridge/src/decompress.sats"
staload BE = "wasm.bats-packages.dev/bridge/src/external.sats"

(* ============================================================
   What the open book is
   ============================================================ *)

(* The key of the library book in the book cell (0 when it holds none
   of them): an import leaves its book there, and opening a book from
   the library puts it there *)
val _open_key = ref<int>(0)

#pub fn open_key_get (): int
implement open_key_get () = !_open_key

#pub fn open_key_set (key: int): void
implement open_key_set (key) = !_open_key := key

(* ============================================================
   Progress and errors
   ============================================================ *)

(* The name of the file being imported (for its error banner) *)
datavtype kept_name =
  | {l:agz}{n:pos | n <= 200} KeptName of ($A.arr(byte, l, n), int n)
  | NoKeptName of ()

val _kept_name = ref<kept_name>(NoKeptName())

fn _kept_name_free (name: kept_name): void =
  case+ name of
  | ~KeptName(name_bytes, _) => $A.free<byte>(name_bytes)
  | ~NoKeptName() => ()

fn _kept_name_put (name: kept_name): void = let
  var previous: kept_name = name
  val () = ref_exch_elt<kept_name>(_kept_name, previous)
in _kept_name_free(previous) end

fn _kept_name_take (): kept_name = let
  var name: kept_name = NoKeptName()
  val () = ref_exch_elt<kept_name>(_kept_name, name)
in name end

fn _at_most_200 {name_len:pos} (name_len: int name_len): [kept_len:pos | kept_len <= 200; kept_len <= name_len] int kept_len =
  if name_len > 200 then 200 else name_len

(* A file's name (its first 200 bytes), for the banner of its import *)
fn _name_of (name: $R.option([name_size:nat] $BD.dblob(name_size))): kept_name =
  case+ name of
  | ~$R.none() => NoKeptName()
  | ~$R.some(blob) => let
      val name_len = $BD.blob_len(blob)
    in
      if name_len <= 0 then let val () = $BD.blob_free(blob) in NoKeptName() end
      else let
        val kept_len = _at_most_200(name_len)
        val name_bytes = $A.alloc<byte>(kept_len)
        val () = $BD.blob_read(blob, 0, name_bytes, kept_len)
        val () = $BD.blob_free(blob)
      in KeptName(name_bytes, kept_len) end
    end

(* text's bytes at buffer[start, start + text_len), from position on *)
fun _put_text {l:agz}{n:pos}{text_len:nat}{start:nat | start + text_len <= n}{position:nat | position <= text_len} .<text_len - position>.
  (buffer: !$A.arr(byte, l, n), start: int start, text: string text_len, text_len: int text_len, position: int position): int(start + text_len) =
  if position >= text_len then start + text_len
  else let
    val () = $A.set<byte>(buffer, start + position, $A.int2byte($AR.byte_of_char(string_get_at(text, position))))
  in _put_text(buffer, start, text, text_len, position + 1) end

fn _put_string {l:agz}{n:pos}{text_len:nat}{start:nat | start + text_len <= n}
  (buffer: !$A.arr(byte, l, n), start: int start, text: string text_len): int(start + text_len) =
  _put_text(buffer, start, text, g1u2i(string1_length(text)), 0)

(* source[0, count) to target[start, start + count), from position on *)
fun _copy_into {source_loc,target_loc:agz}{source_size,count:nat | count <= source_size}{target_size:nat}{start:nat | start + count <= target_size}{position:nat | position <= count} .<count - position>.
  (source: !$A.arr(byte, source_loc, source_size), count: int count, target: !$A.arr(byte, target_loc, target_size), start: int start, position: int position): void =
  if position >= count then ()
  else let
    val () = $A.set<byte>(target, start + position, $A.get<byte>(source, position))
  in _copy_into(source, count, target, start, position + 1) end

(* name at buffer[0, name_len), or "The file"; name_len *)
fn _name_into {l:agz} (buffer: !$A.arr(byte, l, 512), name: kept_name): [name_len:nat | name_len <= 200] int name_len =
  case+ name of
  | ~KeptName(name_bytes, name_len) => let
      val () = _copy_into(name_bytes, name_len, buffer, 0, 0)
      val () = $A.free<byte>(name_bytes)
    in name_len end
  | ~NoKeptName() => _put_string(buffer, 0, "The file")

(* Shows the error banner for the file being imported, saying how it
   failed (only a book that declares its protection is blamed on DRM,
   by _protection_check; a damaged one never is) *)
fn _error (cause: named_failure): void = let
  val message = $A.alloc<byte>(512)
  val name_end = _name_into(message, _kept_name_take())
  val () = notice_say_named(message, name_end, cause)
  val () = $A.free<byte>(message)
in ui_show("import-progress", false) end

(* The import card: stage text and progress in percent *)
fn _stage {text_len:pos | text_len < 256} (text: string text_len, percent: [percent:nat | percent <= 100] int percent): void = let
  val () = ui_show("import-progress", true)
  val () = ui_text("import-status", text)
in ui_place("import-fill", PWidth, percent * 10) end

fn _stage_name (): void =
  case+ _kept_name_take() of
  | ~KeptName(name_bytes, name_len) => let
      val name_copy = $A.alloc<byte>(name_len)
      val () = _copy_into(name_bytes, name_len, name_copy, 0, 0)
      val () = ui_text_buf("import-count", name_copy, name_len)
    in _kept_name_put(KeptName(name_bytes, name_len)) end
  | ~NoKeptName() => let
      val () = ui_text("import-count", "EPUB")
    in _kept_name_put(NoKeptName()) end

(* ============================================================
   The file's identity: its SHA-256
   ============================================================ *)

(* book id: the proved SHA-256 (#834) *)
fun _hash_loop {l:agz}{file_size:nat}{offset:nat | offset <= file_size} .<file_size - offset>.
  (book_file: !$BF.infile(file_size), file_size: int file_size, offset: int offset, hasher: !$SHA.proved_ctx, chunk: !$A.arr(byte, l, 1048576)): void =
  if offset >= file_size then ()
  else let
    val chunk_len = (if file_size - offset < 1048576 then file_size - offset else 1048576): [chunk_len:pos | chunk_len <= 1048576; offset + chunk_len <= file_size] int chunk_len
    val () = $BF.file_read(book_file, offset, chunk, chunk_len)
    val () = $SHA.proved_update(hasher, chunk, chunk_len)
  in _hash_loop(book_file, file_size, offset + chunk_len, hasher, chunk) end

fn _file_id {file_size:nat} (book_file: !$BF.infile(file_size), file_size: int file_size): @(Int, Int) = let
  val hasher = $SHA.proved_init()
  val chunk = $A.alloc<byte>(1048576)
  val () = _hash_loop(book_file, file_size, 0, hasher, chunk)
  val () = $A.free<byte>(chunk)
  val hex_digest = $A.alloc<byte>(64)
  val () = $SHA.proved_finish(hasher, hex_digest)
  val id = lib_id_of_hex(hex_digest)
  val () = $A.free<byte>(hex_digest)
in id end

(* ============================================================
   Opening the archive: container.xml, then the OPF
   ============================================================ *)

(* What to do with the OPF once it is read: nothing (a stored book
   reopened), add a new book to the library, add it as a new book without
   asking whether it is a newer file of one that is there (the reader said
   it is not), or replace the stored file of library book library_index.
   The index is true for a reopen, false for an import, and an archive's
   outcome has the same (quire#1448, keyword: reopen-held) *)
datatype import_mode(bool) = Reopen(true) | AddNew(false) | AddAlone(false) | Replace(false)

fn _is_reopen {reopen:bool} (mode: import_mode(reopen)): bool =
  case+ mode of Reopen() => true | AddNew() => false | AddAlone() => false | Replace() => false

(* Why an archive could not be opened: no container.xml, or one that
   could not be read; no package (OPF) path in it, no package there, or
   one that could not be read; the book not finished, or not put in the
   library; or the book declares a protection Quire cannot open (quire#427).
   Indexed by whether it is a reopen's and by its number. A reopen can answer
   only the seven of an archive (numbered as book_opening's), so a reopen
   cannot be typed as answering the others: its protection was checked at
   import, it adds nothing to the library, and it holds its book itself
   (book_hold), so the book is always finished *)
datatype archive_failure(bool, int) =
  | {reopen:bool} NoContainer(reopen, 4) of ()
  | {reopen:bool} SplitArchive(reopen, 5) of ()
  | {reopen:bool} OtherCompression(reopen, 6) of ()
  | {reopen:bool} ContainerNotRead(reopen, 7) of ()
  | {reopen:bool} NoPackagePath(reopen, 8) of ()
  | {reopen:bool} NoPackage(reopen, 9) of ()
  | {reopen:bool} PackageNotRead(reopen, 10) of ()
  | NotFinished(false, 11) of ()
  | NotInLibrary(false, 12) of ()
  | DrmAdept(false, 13) of ()
  | DrmLcp(false, 14) of ()
  | DrmFairPlay(false, 15) of ()
  | DrmKobo(false, 16) of ()
  | DrmUnknown(false, 17) of ()

(* How opening an archive went: a book added or replaced (its key), a
   stored book reopened, a file that looks like a newer one of a book in
   the library (its index there: nothing was changed, the reader is
   asked), or a failure. A book replaced is the key of the book, with the
   chapters' hrefs of the new file, for the place and the notes to be
   found in it. Indexed as the mode: only a reopen is reopened, and only
   an import adds, replaces or asks *)
datavtype archive_outcome(bool) =
  | BookAdded(false) of Int
  | BookReplaced(false) of (Int, hrefs)
  | BookLooksLike(false) of Int
  | BookReopened(true) of ()
  | {reopen:bool}{number:int} ArchiveFailed(reopen) of archive_failure(reopen, number)

(* An import's outcome, as it rides a promise *)
vtypedef import_archive = archive_outcome(false)

(* written out: an alias is not a type of this package's to the orphan rule (bats#565) *)
implement $P.dispose<archive_outcome(false)>(outcome) =
  case+ outcome of
  | ~BookAdded(_) => ()
  | ~BookReplaced(_, found) => hrefs_free(found)
  | ~BookLooksLike(_) => ()
  | ~ArchiveFailed(_cause) => ()

(* Where an archive is read from (keyword: reopen-held): a reopen holds its book (book_hold), an import reads the book
   cell by its serial, which a reopen can take while the import waits (another import cannot, keyword: import-turn) *)
datavtype archive_source(bool, int) =
  | {file_size:pos} SourceHeld(true, file_size) of book_held(file_size)
  | {file_size:pos} SourceCell(false, file_size) of int

(* Whether the book read was opened: a held book always is; an import's may have lost the cell to another *)
datatype source_opened(bool) =
  | {reopen:bool} SourceOpened(reopen) of ()
  | SourceTaken(false) of ()

fn _source_read {reopen:bool}{file_size:pos}{name_loc:agz}{name_size:pos}
  (source: !archive_source(reopen, file_size), file_size: int file_size, name: !$A.borrow(byte, name_loc, name_size), name_size: int name_size)
  : zip_got(file_size) =
  case+ source of
  | @SourceHeld(held) => let
      val got = book_held_read(held, file_size, name, name_size)
      prval () = fold@(source)
    in got end
  | @SourceCell(serial) => let
      val got = book_zip_read(serial, file_size, name, name_size)
      prval () = fold@(source)
    in got end

(* The book read let go: an archive that failed *)
fn _source_abandon {reopen:bool}{file_size:int} (source: archive_source(reopen, file_size)): void =
  case+ source of
  | ~SourceHeld(held) => book_held_close(held)
  | ~SourceCell(serial) => book_abandon(serial)

(* An import's book left in the cell while the reader is asked (BookLooksLike) *)
fn _source_left {file_size:int} (source: archive_source(false, file_size)): void =
  case+ source of
  | ~SourceCell(_) => ()

(* The book read opened with its OPF's regions *)
fn _source_open {reopen:bool}{file_size:pos}{data_offset:nat}{data_size:pos | data_offset + data_size <= file_size; data_size <= 268435456}{name_offset:nat}{name_len:pos | name_offset + name_len <= file_size; name_len < 65536}
  (source: archive_source(reopen, file_size), file_size: int file_size, data_offset: int data_offset, data_size: int data_size, method: $Z.compression, name_offset: int name_offset, name_len: int name_len)
  : source_opened(reopen) =
  case+ source of
  | ~SourceHeld(held) => let
      val () = book_held_open(held, data_offset, data_size, method, name_offset, name_len)
    in SourceOpened() end
  | ~SourceCell(serial) =>
    if book_finish(serial, file_size, data_offset, data_size, method, name_offset, name_len) then SourceOpened() else SourceTaken()

(* An archive with no container.xml: refused for what it is (zipcheck), or not an EPUB *)
fn _container_missing {reopen:bool} (): [number:int] archive_failure(reopen, number) =
  case+ book_refusal() of
  | ZipAllowed() => NoContainer()
  | ZipSplit() => SplitArchive()
  | ZipOtherCompression() => OtherCompression()

(* Why an archive could not be imported, matched case by case *)
fn _archive_named {number:int} (cause: archive_failure(false, number)): named_failure =
  case+ cause of
  | NoContainer() => NotAnEpub()
  | SplitArchive() => ArchiveSplit()
  | OtherCompression() => CompressionNotAllowed()
  | ContainerNotRead() => ContainerDamaged()
  | NoPackagePath() => PackageMissing()
  | NoPackage() => PackageMissing()
  | PackageNotRead() => PackageDamaged()
  | NotFinished() => ReadingNotFinished()
  | NotInLibrary() => NotKeptInLibrary()
  | DrmAdept() => ProtectedByAdept()
  | DrmLcp() => ProtectedByLcp()
  | DrmFairPlay() => ProtectedByFairPlay()
  | DrmKobo() => ProtectedByKobo()
  | DrmUnknown() => ProtectedUnknown()

(* target[offset + position, offset + count) := source[position, count) *)
fun _put_after {source_loc,target_loc:agz}{source_size,target_size:pos}{count:nat | count <= source_size}{offset:nat | offset + count <= target_size}{position:nat | position <= count} .<count - position>.
  (source: !$A.arr(byte, source_loc, source_size), target: !$A.arr(byte, target_loc, target_size), offset: int offset, count: int count, position: int position): void =
  if position >= count then ()
  else let
    val () = $A.set<byte>(target, offset + position, $A.get<byte>(source, position))
  in _put_after(source, target, offset, count, position + 1) end

(* The accessibility metadata, stored under 'z' for book (id_high, id_low): the
   words of its features and level (epub_xml.bats, keyword: a11y-words), then its
   summary's text with its references decoded (quire#1653). The record that was
   under 'y', with the features as bits of a number, is no longer read: it comes
   from the book's file and is in no backup or sync file, so a book imported
   before has none until it is opened or imported again *)
fn _store_a11y {l:agz}{n:pos}
  (data: !$A.borrow(byte, l, n), flags: int, summary: xspan(n), id_high: Int, id_low: Int): void = let
  val @(summary_offset, summary_len) = (case+ summary of
    | ~xspan_at(offset, span_len) => (if span_len < 65536 then @(offset, span_len) else @(0, 0))
    | ~xspan_none() => @(0, 0)): [offset,span_len:nat | offset + span_len <= n; span_len < 65536] @(int offset, int span_len)
  val decoded = $A.alloc<byte>(summary_len + 1)
  val decoded_len = decode_text(data, summary_offset, summary_len, decoded)
  val words = $A.alloc<byte>(600)
  val words_len = a11y_words_write(words, flags)
  val record = $A.alloc<byte>(words_len + decoded_len)
  val () = _put_after(words, record, 0, words_len, 0)
  val () = _put_after(decoded, record, words_len, decoded_len, 0)
  val () = $A.free<byte>(words)
  val () = $A.free<byte>(decoded)
  val @(record_frozen, record_bytes) = $A.freeze<byte>(record)
  val key = lib_key(122, id_high, id_low)
  val @(key_frozen, key_bytes) = $A.freeze<byte>(key)
  (* ignored: losing the record only hides it until the next opening,
     and a full storage is told by the saves that matter *)
  val () = $P.finish<$KV.kv_stored>($KV.kv_put(key_bytes, 15, record_bytes, words_len + decoded_len), llam(stored) => kv_stored_free(stored))
  val () = release_bytes(key_frozen, key_bytes)
in release_bytes(record_frozen, record_bytes) end

(* The cover, the entry named dir(opf) + href, stored under 'c' for book
   (id_high, id_low); its type, NotAnImage when there is none *)
fn _store_cover {file_size:pos}{l:agz}{n:pos}{href_offset,href_len:nat | href_offset + href_len <= n}{opf_name_offset:nat}{opf_name_len:pos | opf_name_offset + opf_name_len <= file_size; opf_name_len < 65536}
  (serial: int, file_size: int file_size, opf_name_offset: int opf_name_offset, opf_name_len: int opf_name_len,
   data: !$A.borrow(byte, l, n), n: int n, href_offset: int href_offset, href_len: int href_len, id_high: Int, id_low: Int): image_type = let
  val href_path_len = src_end(data, href_offset, href_len)
in
  if href_path_len <= 0 then NotAnImage()
  else if href_path_len >= 65536 then NotAnImage()
  else let
    val opf_name = $A.alloc<byte>(opf_name_len)
    val _ = book_read(serial, file_size, opf_name_offset, opf_name, opf_name_len)
    val dir_len = path_dir_end(opf_name, opf_name_len)
    val () = $A.free<byte>(opf_name)
    val path_size = dir_len + href_path_len
    val path = $A.alloc<byte>(path_size)
    val _ = book_read(serial, file_size, opf_name_offset, path, dir_len)
    val () = $S.copy_from_borrow(data, href_offset, n, path, dir_len, path_size, href_path_len)
    val decoded_len = path_unescape(path, path_size, dir_len)
    val resolved_len = path_norm_in(path, path_size, decoded_len)
  in
    if resolved_len <= 0 then let val () = $A.free<byte>(path) in NotAnImage() end
    else let
      val exact = $A.alloc<byte>(resolved_len)
      val path = $S.copy_arr_region(path, 0, path_size, exact, resolved_len, resolved_len)
      val () = $A.free<byte>(path)
      val @(exact_frozen, exact_bytes) = $A.freeze<byte>(exact)
      val image = image_type_of(exact_bytes, resolved_len)
      val got = book_zip_read(serial, file_size, exact_bytes, resolved_len)
      val () = release_bytes(exact_frozen, exact_bytes)
    in
      case+ got of
      | ~ZipMissing() => NotAnImage()
      | ~ZipGot(owner, cover_data, cover_size, cover_method, _, _, _) =>
        case+ cover_method of
        | $Z.Stored() => let
          val @(cover_frozen, cover_bytes) = $A.freeze<byte>(cover_data)
          val key = lib_key(99, id_high, id_low)
          val @(key_frozen, key_bytes) = $A.freeze<byte>(key)
          (* ignored: a cover not stored shows as the placeholder *)
          val () = $P.finish<$KV.kv_stored>($KV.kv_put(key_bytes, 15, cover_bytes, cover_size), llam(stored) => kv_stored_free(stored))
          val () = release_bytes(key_frozen, key_bytes)
          val () = $A.drop<byte>(cover_frozen, cover_bytes)
          val () = piece_free(owner, $A.thaw<byte>(cover_frozen))
        in image end
        | $Z.Deflated() => let
          val @(cover_frozen, cover_bytes) = $A.freeze<byte>(cover_data)
          val decompressing = decompress(cover_bytes, cover_size, zip_compression(cover_method))
          val () = $A.drop<byte>(cover_frozen, cover_bytes)
          val () = piece_free(owner, $A.thaw<byte>(cover_frozen))
          val () = $P.finish<decompressed>(decompressing, llam(cover_inflated) =>
            case+ take_decompressed(cover_inflated) of
            | ~NoContentBytes() => ()
            | ~ContentBytes(content_owner, content, content_size) => let
                val @(content_frozen, content_bytes) = $A.freeze<byte>(content)
                val key = lib_key(99, id_high, id_low)
                val @(key_frozen, key_bytes) = $A.freeze<byte>(key)
                (* ignored: a cover not stored shows as the placeholder *)
                val () = $P.finish<$KV.kv_stored>($KV.kv_put(key_bytes, 15, content_bytes, content_size), llam(stored) => kv_stored_free(stored))
                val () = release_bytes(key_frozen, key_bytes)
                val () = $A.drop<byte>(content_frozen, content_bytes)
              in piece_free(content_owner, $A.thaw<byte>(content_frozen)) end)
        in image end
    end
  end
end

(* A reopen keeps the cover stored at import; an import stores the one its OPF names *)
fn _cover_of {reopen:bool}{file_size:pos}{l:agz}{n:pos}{tree_size:nat}{opf_name_offset:nat}{opf_name_len:pos | opf_name_offset + opf_name_len <= file_size; opf_name_len < 65536}
  (source: !archive_source(reopen, file_size), file_size: int file_size, opf_name_offset: int opf_name_offset, opf_name_len: int opf_name_len, opf_bytes: !$A.borrow(byte, l, n), n: int n,
   nodes: !$X.xml_node_list(n, tree_size), id_high: Int, id_low: Int): image_type =
  case+ source of
  | @SourceHeld(_) => let
      prval () = fold@(source)
    in NotAnImage() end
  | @SourceCell(serial) => let
      val cell_serial = serial
      prval () = fold@(source)
    in
      case+ find_cover_href(opf_bytes, n, nodes) of
      | ~xspan_at(href_offset, href_len) => _store_cover(cell_serial, file_size, opf_name_offset, opf_name_len, opf_bytes, n, href_offset, href_len, id_high, id_low)
      | ~xspan_none() => NotAnImage()
    end

(* The store of the book of key's file (in a new import, or over its
   old one) has ended: when it failed, the banner says so by its title.
   The book is open, but nothing can open it again once it is closed,
   so this is said each time *)
fn _title_into {l:agz} (buffer: !$A.arr(byte, l, 512), key: Int): [name_len:nat | name_len < 256] int name_len = let
  val @(title, title_len) = lib_text(lib_index_of_key(key), TitleText())
in
  if title_len > 0 then let
    val () = _copy_into(title, title_len, buffer, 0, 0)
    val () = $A.free<byte>(title)
  in title_len end
  else let
    val () = $A.free<byte>(title)
  in _put_string(buffer, 0, "This book") end
end

fn _book_not_stored (key: Int): void = let
  val message = $A.alloc<byte>(512)
  val name_end = _title_into(message, key)
  val () = notice_say_named(message, name_end, BookFileNotStored())
in $A.free<byte>(message) end

fn _book_store_checked (storing: $P.promise(file_kept, $P.Chained), key: Int): void =
  $P.finish<file_kept>(storing, llam(kept) =>
    case+ kept of
    | ~FileKept() => ()
    | ~FileNotKeptIdb() => _book_not_stored(key)
    | ~FileNotKeptKv(found) => let val () = failure_found_free(found) in _book_not_stored(key) end
    | ~FileNotKeptEmpty() => _book_not_stored(key)
    | ~FileNotKeptTooLarge() => _book_not_stored(key)
    | ~FileNotKeptNoBook() => _book_not_stored(key))

(* The open book's file stored under key: in the app a file of its own files, which the WebView's eviction of
   IndexedDB does not reach (keyword: kv-store, quire#1449; the library, the settings and the annotations are
   there since quire#1458); in a browser IndexedDB, from the JS side, as before *)
fn _book_file_put {lk:agz} (key: !$A.borrow(byte, lk, 15)): $P.promise(file_kept, $P.Chained) =
  if $BAPP.is_native_platform() then whole_put(key, 15, book_whole())
  else idb_file_kept(book_idb_put(key, 15))

(* The book's file, stored under 'b' *)
fn _store_file (id_high: Int, id_low: Int): $P.promise(file_kept, $P.Chained) = let
  val key = lib_key(98, id_high, id_low)
  val @(key_frozen, key_bytes) = $A.freeze<byte>(key)
  val storing = _book_file_put(key_bytes)
  (* the outside copy beside it, for the renderer (keyword: outside-chain): a copy that is not stored leaves the book without
     book styles, as a book of the old library has none, so it is not the book's failure *)
  val outside_storing = outside_book_put(key_bytes, 15)
  val () = release_bytes(key_frozen, key_bytes)
  val () = $P.finish<outside_put>(outside_storing, llam(_) => ())
in storing end

(* A new book added to the library from the OPF opf_bytes[0, n), whose
   file is in the book cell (file_size bytes): its file stored under 'b' *)
fn _opf_add {file_size:pos}{l:agz}{n:pos}{series_offset,series_len:nat | series_offset + series_len <= n}
  (opf_bytes: !$A.borrow(byte, l, n), n: int n, title: xspan(n), author: xspan(n), cover: image_type,
   series_offset: int series_offset, series_len: int series_len, series_position: Int, file_size: int file_size,
   text_directions: Int, id_high: Int, id_low: Int): import_archive = let
  val storing = _store_file(id_high, id_low)
  val @(title_offset, title_len) = (case+ title of ~xspan_at(offset, span_len) => @(offset, span_len) | ~xspan_none() => @(0, 0)): [offset,span_len:nat | offset + span_len <= n] @(int offset, int span_len)
  val @(author_offset, author_len) = (case+ author of ~xspan_at(offset, span_len) => @(offset, span_len) | ~xspan_none() => @(0, 0)): [offset,span_len:nat | offset + span_len <= n] @(int offset, int span_len)
  val key = lib_add(id_high, id_low, opf_bytes, n, title_offset, title_len, author_offset, author_len, series_offset, series_len, series_position, file_size, cover, $TM.epoch_minutes(), text_directions)
  val () = _book_store_checked(storing, key)
  (* the storage holds a book of the reader's now: asked to be kept *)
  val () = (if key > 0 then platform_keep_storage() else ())
in if key > 0 then BookAdded(key) else ArchiveFailed(NotInLibrary()) end

(* The chapters' hrefs of the package, when a book is replaced by it (none otherwise) *)
fn _hrefs_when {l:agz}{n:pos}{tree_size:nat}
  (replacing: bool, opf_bytes: !$A.borrow(byte, l, n), n: int n, nodes: !$X.xml_node_list(n, tree_size)): hrefs =
  if replacing then hrefs_of_package(opf_bytes, n, nodes) else NoHrefs()

(* After the OPF of book `serial` (file_size bytes) is read: in AddAlone
   adds the book to the library, in Replace updates library book
   library_index (the file stored is the one of the book's id, the
   other's when it is a corrected file); stores the file under 'b' in both *)
fn _opf_store {reopen:bool}{file_size:pos}{l:agz}{n:pos}{compressed_offset:nat}{compressed_size:pos | compressed_offset + compressed_size <= file_size; compressed_size <= 268435456}{opf_name_offset:nat}{opf_name_len:pos | opf_name_offset + opf_name_len <= file_size; opf_name_len < 65536}
  (source: archive_source(reopen, file_size), file_size: int file_size, opf_bytes: !$A.borrow(byte, l, n), n: int n,
   compressed_offset: int compressed_offset, compressed_size: int compressed_size, method: $Z.compression, opf_name_offset: int opf_name_offset, opf_name_len: int opf_name_len,
   mode: import_mode(reopen), library_index: Int, id_high: Int, id_low: Int): archive_outcome(reopen) = let
  val nodes = $X.parse_document(opf_bytes, n)
  val @(title, author) = walk_opf_metadata(opf_bytes, nodes)
  val text_directions = opf_text_directions(opf_bytes, nodes)
  val cover = _cover_of(source, file_size, opf_name_offset, opf_name_len, opf_bytes, n, nodes, id_high, id_low)
  (* its series, for the library's order *)
  val @(series, series_position_found) = opf_series(opf_bytes, nodes)
  val series_position = g1ofg0(series_position_found)
  (* its accessibility metadata, for Book info *)
  val @(a11y_flags, summary) = opf_a11y(opf_bytes, nodes)
  (* at each opening too: a book imported before the record was words has none yet (keyword: a11y-words) *)
  val () = _store_a11y(opf_bytes, a11y_flags, summary, id_high, id_low)
  (* its chapters' names, for the place and the notes of a book it replaces *)
  val replacing = (case+ mode of Replace() => true | Reopen() => false | AddNew() => false | AddAlone() => false): bool
  val new_hrefs = _hrefs_when(replacing, opf_bytes, n, nodes)
  val () = $X.free_nodes(nodes)
  val opened = _source_open(source, file_size, compressed_offset, compressed_size, method, opf_name_offset, opf_name_len)
  val @(series_offset, series_len) = (case+ series of ~xspan_at(offset, span_len) => @(offset, span_len) | ~xspan_none() => @(0, 0)): [offset,span_len:nat | offset + span_len <= n] @(int offset, int span_len)
in
  case+ opened of
  | SourceTaken() => let
    val () = xspan_free(title)
    val () = xspan_free(author)
    val () = hrefs_free(new_hrefs)
  in ArchiveFailed(NotFinished()) end
  | SourceOpened() => (case+ mode of
  | Reopen() => let
      (* a record that lost its title, author, series, direction of text or size is rebuilt from the file it is
         read from (quire#510): what the book's own file says stands where a placeholder stood *)
      val @(title_offset, title_len) = (case+ title of ~xspan_at(offset, span_len) => @(offset, span_len) | ~xspan_none() => @(0, 0)): [offset,span_len:nat | offset + span_len <= n] @(int offset, int span_len)
      val @(author_offset, author_len) = (case+ author of ~xspan_at(offset, span_len) => @(offset, span_len) | ~xspan_none() => @(0, 0)): [offset,span_len:nat | offset + span_len <= n] @(int offset, int span_len)
      val rebuilt = lib_rebuild(lib_index_of_id(id_high, id_low), opf_bytes, n, title_offset, title_len, author_offset, author_len, series_offset, series_len, series_position, file_size, text_directions)
      val () = (if rebuilt then lib_save() else ())
      val () = hrefs_free(new_hrefs)
    in BookReopened() end
  | AddNew() => let
      val () = hrefs_free(new_hrefs)
    in _opf_add(opf_bytes, n, title, author, cover, series_offset, series_len, series_position, file_size, text_directions, id_high, id_low) end
  | AddAlone() => let
      val () = hrefs_free(new_hrefs)
    in _opf_add(opf_bytes, n, title, author, cover, series_offset, series_len, series_position, file_size, text_directions, id_high, id_low) end
  | Replace() => let
      val storing = _store_file(id_high, id_low)
      val () = xspan_free(title)
      val () = xspan_free(author)
      (* the reader asked for the book again: one archived or in the Trash is
         back on the shelf; a hidden one stays hidden, as every other thing
         the reader made stays (quire#425). The place and the notes are kept
         by where their chapters went (_reanchor) *)
      val () = (case+ lib_nums(library_index) of ~$R.none() => () | ~$R.some(record) => let
        val shelf_after = (case+ record.shelf of
          | Hidden() => Hidden()
          | OnShelf() => OnShelf()
          | Archived() => OnShelf()
          | Trash() => OnShelf()): shelf
      in lib_nums_set(library_index, @{
        key = record.key, id_high = record.id_high, id_low = record.id_low, shelf = shelf_after, added = record.added, opened = record.opened,
        chapter = record.chapter, chapters = record.chapters, page = record.page, pages = record.pages, anchor = record.anchor,
        file_size = file_size, cover = (if is_image(cover) then cover else record.cover), done = record.done, series_position = series_position, collections = record.collections, minutes_read = record.minutes_read, pages_read = record.pages_read, finished_at = record.finished_at,
        (* back on the shelf: a change sync passes on *)
        shelf_modified = (if same_shelf(record.shelf, shelf_after) then record.shelf_modified else stamp_now()), collections_modified = record.collections_modified,
        finished_modified = record.finished_modified, minutes_elsewhere = record.minutes_elsewhere, pages_elsewhere = record.pages_elsewhere,
    place_modified = record.place_modified, place_declined = record.place_declined, progress_weighted = record.progress_weighted, text_directions = text_directions, want_to_read = record.want_to_read, want_modified = record.want_modified }) end)
      val () = lib_series_set(library_index, opf_bytes, n, series_offset, series_len)
      val key = (case+ lib_nums(library_index) of
        | ~$R.some(record) => record.key
        | ~$R.none() => ~21): Int
      val () = _book_store_checked(storing, key)
    in
      if key > 0 then BookReplaced(key, new_hrefs)
      else let val () = hrefs_free(new_hrefs) in ArchiveFailed(NotInLibrary()) end
    end)
end

(* After the OPF of book `serial` is read. A file whose title and author are
   those of a book in the library (the same book, or another that is
   named alike) is not added at once: nothing is changed and the reader
   is asked (BookLooksLike), since a corrected file of a book is, for the
   reader, that book; the OPF's own is read again after the answer
   (quire#425) *)
fn _opf_done {reopen:bool}{file_size:pos}{l:agz}{n:pos}{compressed_offset:nat}{compressed_size:pos | compressed_offset + compressed_size <= file_size; compressed_size <= 268435456}{opf_name_offset:nat}{opf_name_len:pos | opf_name_offset + opf_name_len <= file_size; opf_name_len < 65536}
  (source: archive_source(reopen, file_size), file_size: int file_size, opf_bytes: !$A.borrow(byte, l, n), n: int n,
   compressed_offset: int compressed_offset, compressed_size: int compressed_size, method: $Z.compression, opf_name_offset: int opf_name_offset, opf_name_len: int opf_name_len,
   mode: import_mode(reopen), library_index: Int, id_high: Int, id_low: Int): archive_outcome(reopen) =
  case+ mode of
  | AddNew() => let
      val nodes = $X.parse_document(opf_bytes, n)
      val @(title, author) = walk_opf_metadata(opf_bytes, nodes)
      val @(title_offset, title_len) = (case+ title of ~xspan_at(offset, span_len) => @(offset, span_len) | ~xspan_none() => @(0, 0)): [offset,span_len:nat | offset + span_len <= n] @(int offset, int span_len)
      val @(author_offset, author_len) = (case+ author of ~xspan_at(offset, span_len) => @(offset, span_len) | ~xspan_none() => @(0, 0)): [offset,span_len:nat | offset + span_len <= n] @(int offset, int span_len)
      val similar = lib_find_similar(opf_bytes, n, title_offset, title_len, author_offset, author_len)
      val () = $X.free_nodes(nodes)
    in
      if similar >= 0 then let
        val () = _source_left(source)
      in BookLooksLike(similar) end
      else _opf_store(source, file_size, opf_bytes, n, compressed_offset, compressed_size, method, opf_name_offset, opf_name_len, mode, library_index, id_high, id_low)
    end
  | Reopen() => _opf_store(source, file_size, opf_bytes, n, compressed_offset, compressed_size, method, opf_name_offset, opf_name_len, mode, library_index, id_high, id_low)
  | AddAlone() => _opf_store(source, file_size, opf_bytes, n, compressed_offset, compressed_size, method, opf_name_offset, opf_name_len, mode, library_index, id_high, id_low)
  | Replace() => _opf_store(source, file_size, opf_bytes, n, compressed_offset, compressed_size, method, opf_name_offset, opf_name_len, mode, library_index, id_high, id_low)

(* The package document the container.xml names, path[0, path_len) being its
   full-path: a URL from the container's root, so percent-escapes are decoded and
   "./" and a leading "/" resolved (quire#433); frees path *)
fn _read_package {reopen:bool}{file_size:pos}{l:agz}{path_len:pos | path_len < 65536}
  (source: !archive_source(reopen, file_size), file_size: int file_size, path: $A.arr(byte, l, path_len), path_len: int path_len): zip_got(file_size) = let
  val decoded_len = path_unescape(path, path_len, 0)
  val resolved_len = path_norm_in(path, path_len, decoded_len)
  val exact_len = (if resolved_len <= 0 then 1 else resolved_len): [exact_len:pos | exact_len <= path_len] int exact_len
  val exact = $A.alloc<byte>(exact_len)
  val path = $S.copy_arr_region(path, 0, path_len, exact, exact_len, exact_len)
  val () = $A.free<byte>(path)
  val @(exact_frozen, exact_bytes) = $A.freeze<byte>(exact)
  val got = _source_read(source, file_size, exact_bytes, exact_len)
  val () = release_bytes(exact_frozen, exact_bytes)
in got end

(* Reads the container.xml and OPF of the book of source (the file_size-byte
   file just held or put in the book cell), then _opf_done; how that went *)
fn _open_archive_read {reopen:bool}{file_size:pos}
  (source: archive_source(reopen, file_size), file_size: int file_size, mode: import_mode(reopen), library_index: Int, id_high: Int, id_low: Int)
  : archive_outcome(reopen) = let
  var container_chars = @[char][22]('M', 'E', 'T', 'A', '-', 'I', 'N', 'F', '/', 'c', 'o', 'n', 't', 'a', 'i', 'n', 'e', 'r', '.', 'x', 'm', 'l')
  val container_name = $S.from_char_array(container_chars, 22)
  val @(name_frozen, name_bytes) = $A.freeze<byte>(container_name)
  val container = _source_read(source, file_size, name_bytes, 22)
  val () = release_bytes(name_frozen, name_bytes)
in
  case+ container of
  | ~ZipMissing() => let
      (* an archive refused for what it is (zipcheck) says so *)
      val cause = _container_missing{reopen}()
      val () = _source_abandon(source)
    in ArchiveFailed(cause) end
  | ~ZipGot(container_owner, container_data, container_size, container_method, _, _, _) => let
      (* the entry's bytes are lent as a barr and taken with its proofs (#1164, a piece of #850); an entry of
         over 1048576 bytes is taken whole too (arena-text) *)
      val taken_text = (let
          val (container_length, container_lent | container_barr) = $A.barr_of_arrx(container_data)
          val @(container_back, text) = take_text_proved(container_length | entry_method_of(container_method), container_barr, container_size)
          val () = piece_free(container_owner, $A.barr_to_arrx(container_lent | container_back))
        in text end): [kind:$Z.inflate_kind][cs:$A.cells] text_taken(kind, cs)
    in
      case+ taken_text of
      | ~TextTaken(_, _, _, _ | xml_owner, xml_buffer, xml_size) => let
          val @(xml_frozen, xml_cells) = $A.barr_freeze(xml_buffer)
          val xml_bytes = $A.cborrow_view(xml_frozen, xml_cells)
          val nodes = $X.parse_document(xml_bytes, xml_size)
          val opf_path = walk_rootfile_nodes(xml_bytes, nodes)
          val () = $X.free_nodes(nodes)
        in
            case+ opf_path of
            | ~xspan_none() => let
                val () = $A.cborrow_view_drop(xml_frozen, xml_bytes)
                val () = $A.cborrow_drop(xml_frozen, xml_cells)
                val () = text_give_back(xml_owner, $A.barr_thaw(xml_frozen))
                val () = _source_abandon(source)
              in ArchiveFailed(NoPackagePath()) end
            | ~xspan_at(opf_path_offset, opf_path_len) =>
              (* The OPF's path names a zip entry, so it is shorter than
                 65536 bytes (a zip name's limit): checked here *)
              if opf_path_len <= 0 then let
                val () = $A.cborrow_view_drop(xml_frozen, xml_bytes)
                val () = $A.cborrow_drop(xml_frozen, xml_cells)
                val () = text_give_back(xml_owner, $A.barr_thaw(xml_frozen))
                val () = _source_abandon(source)
              in ArchiveFailed(NoPackagePath()) end
              else if opf_path_len >= 65536 then let
                val () = $A.cborrow_view_drop(xml_frozen, xml_bytes)
                val () = $A.cborrow_drop(xml_frozen, xml_cells)
                val () = text_give_back(xml_owner, $A.barr_thaw(xml_frozen))
                val () = _source_abandon(source)
              in ArchiveFailed(NoPackagePath()) end
              else let
                val path_buffer = $A.alloc<byte>(opf_path_len)
                val () = $S.copy_from_borrow(xml_bytes, opf_path_offset, xml_size, path_buffer, 0, opf_path_len, opf_path_len)
                val () = $A.cborrow_view_drop(xml_frozen, xml_bytes)
                val () = $A.cborrow_drop(xml_frozen, xml_cells)
                val () = text_give_back(xml_owner, $A.barr_thaw(xml_frozen))
                val opf_entry = _read_package(source, file_size, path_buffer, opf_path_len)
                val () = (if ~_is_reopen(mode) then _stage("Reading metadata", 60) else ())
              in
                case+ opf_entry of
                | ~ZipMissing() => let val () = _source_abandon(source) in ArchiveFailed(NoPackage()) end
                | ~ZipGot(opf_owner, opf_data, opf_compressed_size, opf_method, opf_offset, opf_name_offset, opf_name_len) => let
                    (* the entry's bytes are lent as a barr and taken with its proofs (#1165, a piece of #850) *)
                    val taken_opf = (let
                        val (opf_length, opf_lent | opf_barr) = $A.barr_of_arrx(opf_data)
                        val @(opf_back, text) = take_text_proved(opf_length | entry_method_of(opf_method), opf_barr, opf_compressed_size)
                        val () = piece_free(opf_owner, $A.barr_to_arrx(opf_lent | opf_back))
                      in text end): [kind:$Z.inflate_kind][cs:$A.cells] text_taken(kind, cs)
                  in
                    case+ taken_opf of
                    | ~TextTaken(_, _, _, _ | opf_content_owner, opf_content, opf_size) => let
                        val @(opf_frozen, opf_cells) = $A.barr_freeze(opf_content)
                        val opf_bytes = $A.cborrow_view(opf_frozen, opf_cells)
                        val outcome = _opf_done(source, file_size, opf_bytes, opf_size, opf_offset, opf_compressed_size, opf_method, opf_name_offset, opf_name_len, mode, library_index, id_high, id_low)
                        val () = $A.cborrow_view_drop(opf_frozen, opf_bytes)
                        val () = $A.cborrow_drop(opf_frozen, opf_cells)
                        val () = text_give_back(opf_content_owner, $A.barr_thaw(opf_frozen))
                      in outcome end
                    | other => let
                        val () = text_taken_free(other)
                        val () = _source_abandon(source)
                      in ArchiveFailed(PackageNotRead()) end
                  end
              end
          end
      | other => let
          val () = text_taken_free(other)
          val () = _source_abandon(source)
        in ArchiveFailed(ContainerNotRead()) end
    end
end

(* ============================================================
   Declared protection (quire#427)
   ============================================================ *)

(* What a book declares about its protection, found before it is read:
   a licence or rights file of a scheme (Readium LCP's license.lcpl,
   Apple FairPlay's sinf.xml, Adobe ADEPT's rights.xml), or an
   encryption.xml that names that scheme or an algorithm that is not a
   font obfuscation. Only what a book says is believed: a damaged book
   that declares nothing is damaged, never DRM *)
datatype protection =
  | Unprotected
  | AdeptProtected
  | LcpProtected
  | FairPlayProtected
  | KoboProtected
  | UnknownProtected

implement $P.dispose<protection>(_) = ()

(* Whether the book being imported, book `serial` of file_size bytes,
   has an entry named name[0, name_len) (read, and let go: book_find_entry
   answers only for a book that is open) *)
fn _has_entry {file_size:pos}{l:agz}{name_len:pos}
  (serial: int, file_size: int file_size, name: $A.arr(byte, l, name_len), name_len: int name_len): bool = let
  val @(name_frozen, name_bytes) = $A.freeze<byte>(name)
  val got = book_zip_read(serial, file_size, name_bytes, name_len)
  val () = release_bytes(name_frozen, name_bytes)
in
  case+ got of
  | ~ZipMissing() => false
  | ~ZipGot(owner, data, _, _, _, _, _) => let
      val @(data_frozen, data_bytes) = $A.freeze<byte>(data)
      val () = $A.drop<byte>(data_frozen, data_bytes)
      val () = piece_free(owner, $A.thaw<byte>(data_frozen))
    in true end
end

fn _protection_of (found: encryption_found): protection =
  case+ found of
  | EncryptionNone() => Unprotected()
  | EncryptionAdept() => AdeptProtected()
  | EncryptionLcp() => LcpProtected()
  | EncryptionKobo() => KoboProtected()
  | EncryptionUnknownAlgorithm() => UnknownProtected()

(* What the book of key serial declares: its licence and rights files
   first, then its encryption.xml *)
fn _protection_check {file_size:pos} (serial: int, file_size: int file_size): $P.promise(protection, $P.Chained) = let
  var license_chars = @[char][21]('M', 'E', 'T', 'A', '-', 'I', 'N', 'F', '/', 'l', 'i', 'c', 'e', 'n', 's', 'e', '.', 'l', 'c', 'p', 'l')
  val license_name = $S.from_char_array(license_chars, 21)
  var sinf_chars = @[char][17]('M', 'E', 'T', 'A', '-', 'I', 'N', 'F', '/', 's', 'i', 'n', 'f', '.', 'x', 'm', 'l')
  val sinf_name = $S.from_char_array(sinf_chars, 17)
  var rights_chars = @[char][19]('M', 'E', 'T', 'A', '-', 'I', 'N', 'F', '/', 'r', 'i', 'g', 'h', 't', 's', '.', 'x', 'm', 'l')
  val rights_name = $S.from_char_array(rights_chars, 19)
in
  if _has_entry(serial, file_size, license_name, 21) then let
    val () = $A.free<byte>(sinf_name)
    val () = $A.free<byte>(rights_name)
  in $P.ret<protection>(LcpProtected()) end
  else if _has_entry(serial, file_size, sinf_name, 17) then let
    val () = $A.free<byte>(rights_name)
  in $P.ret<protection>(FairPlayProtected()) end
  else if _has_entry(serial, file_size, rights_name, 19) then $P.ret<protection>(AdeptProtected())
  else let
    var encryption_chars = @[char][23]('M', 'E', 'T', 'A', '-', 'I', 'N', 'F', '/', 'e', 'n', 'c', 'r', 'y', 'p', 't', 'i', 'o', 'n', '.', 'x', 'm', 'l')
    val encryption_name = $S.from_char_array(encryption_chars, 23)
    val @(name_frozen, name_bytes) = $A.freeze<byte>(encryption_name)
    val encryption = book_zip_read(serial, file_size, name_bytes, 23)
    val () = release_bytes(name_frozen, name_bytes)
  in
    case+ encryption of
    | ~ZipMissing() => $P.ret<protection>(Unprotected())
    | ~ZipGot(encryption_owner, encryption_data, encryption_size, encryption_method, _, _, _) => let
        (* the entry's bytes are lent as a barr and taken with its proofs (#1166, a piece of #850); an entry of
           over 1048576 bytes is taken whole too (arena-text) *)
        val taken_text = (let
            val (data_length, data_lent | data_barr) = $A.barr_of_arrx(encryption_data)
            val @(data_back, text) = take_text_proved(data_length | entry_method_of(encryption_method), data_barr, encryption_size)
            val () = piece_free(encryption_owner, $A.barr_to_arrx(data_lent | data_back))
          in text end): [kind:$Z.inflate_kind][cs:$A.cells] text_taken(kind, cs)
      in
        case+ taken_text of
        | ~TextTaken(_, _, _, _ | xml_owner, xml_buffer, xml_size) => let
            val @(xml_frozen, xml_cells) = $A.barr_freeze(xml_buffer)
            val xml_bytes = $A.cborrow_view(xml_frozen, xml_cells)
            val nodes = $X.parse_document(xml_bytes, xml_size)
            val found = encryption_of(xml_bytes, xml_size, nodes)
            val () = $X.free_nodes(nodes)
            val () = $A.cborrow_view_drop(xml_frozen, xml_bytes)
            val () = $A.cborrow_drop(xml_frozen, xml_cells)
            val () = text_give_back(xml_owner, $A.barr_thaw(xml_frozen))
          in $P.ret<protection>(_protection_of(found)) end
        (* an encryption.xml that cannot be read declares nothing *)
        | other => let val () = text_taken_free(other) in $P.ret<protection>(Unprotected()) end
      end
  end
end

(* The book an import just added takes claim, the record a backup kept for it; an import that added no
   book lets it go (keyword: claim-before-add) *)
fn _claim_settled (outcome: !import_archive, claim: backup_claim, id_high: Int, id_low: Int): void =
  case+ outcome of
  | BookAdded(key) => let
      val book_index = lib_index_of_key(key)
    in if book_index >= 0 then backup_claim_take(book_index, id_high, id_low, claim) else backup_claim_free(claim) end
  | _ => backup_claim_free(claim)

(* _open_archive_read of book `serial` as a new book, in the step that reads the record a backup kept for it: the read
   is issued when nothing is left before the add, so a record written before it is what it reads, one written while it
   is pending is given to it (backup_orphan_put), and the book is added and takes it with nothing drawn between
   (keyword: claim-before-add, quire#1474) *)
fn _open_archive_claimed {file_size:pos} (serial: int, file_size: int file_size, mode: import_mode(false), library_index: Int, id_high: Int, id_low: Int)
  : $P.promise(import_archive, $P.Chained) =
  $P.and_then<backup_claim><import_archive>(backup_claim_read(id_high, id_low), llam(claim) =>
    (* a reopen took the book cell while the read was pending: this book was not finished being read *)
    if book_serial() <> serial then let
      val () = backup_claim_free(claim)
    in $P.ret<import_archive>(ArchiveFailed(NotFinished())) end
    else let
      val outcome = _open_archive_read(SourceCell(serial), file_size, mode, library_index, id_high, id_low)
      val () = _claim_settled(outcome, claim, id_high, id_low)
    in $P.ret<import_archive>(outcome) end)

(* Reads the container.xml and OPF of book `serial` being imported, once the
   book is known to declare no protection Quire cannot open (a stored book was
   checked when it was imported, and its reopen reads its archive with
   _open_archive_read alone); the promise resolves with how that went *)
fn _open_archive {file_size:pos} (serial: int, file_size: int file_size, mode: import_mode(false), library_index: Int, id_high: Int, id_low: Int)
  : $P.promise(import_archive, $P.Chained) =
  $P.and_then<protection><import_archive>(_protection_check(serial, file_size), llam(found) =>
    case+ found of
    | Unprotected() =>
      (case+ mode of
       | Replace() => $P.ret<import_archive>(_open_archive_read(SourceCell(serial), file_size, mode, library_index, id_high, id_low))
       | AddNew() => _open_archive_claimed(serial, file_size, mode, library_index, id_high, id_low)
       | AddAlone() => _open_archive_claimed(serial, file_size, mode, library_index, id_high, id_low))
    | AdeptProtected() => let val () = book_abandon(serial) in $P.ret<import_archive>(ArchiveFailed(DrmAdept())) end
    | LcpProtected() => let val () = book_abandon(serial) in $P.ret<import_archive>(ArchiveFailed(DrmLcp())) end
    | FairPlayProtected() => let val () = book_abandon(serial) in $P.ret<import_archive>(ArchiveFailed(DrmFairPlay())) end
    | KoboProtected() => let val () = book_abandon(serial) in $P.ret<import_archive>(ArchiveFailed(DrmKobo())) end
    | UnknownProtected() => let val () = book_abandon(serial) in $P.ret<import_archive>(ArchiveFailed(DrmUnknown())) end)

(* ============================================================
   Import
   ============================================================ *)

(* A file waiting for the answer to "already in the library": the file,
   its size, id and the library book it matches, with the resolver the
   answer resolves while it is asked (Asked), and without it once it
   is answered (Answered). The resolver is linear: it is resolved once,
   by the answer, and there is no id that could name a resolver no
   longer there. *)
(* The answer to "already in the library" *)
datatype duplicate_answer = ReplaceIt | SkipIt

implement $P.dispose<duplicate_answer>(_) = ()

(* How an import went: the book added (or put back over its old file),
   by its key; it was already in the library and kept as it was after the
   reader said skip (Kept); it was already in the library and, as a file
   handed to the app, was not asked about but is that book, by its key
   (Held, keyword: handed-intent); or it failed (why is already said) *)
#pub datavtype import_outcome = Added of Int | Kept of () | Held of Int | Failed of ()

(* An import's outcome let go: what it was is already reported *)
#pub fn import_outcome_free (outcome: import_outcome): void
implement import_outcome_free (outcome) =
  case+ outcome of ~Added(_) => () | ~Kept() => () | ~Held(_) => () | ~Failed() => ()

#pub implement $P.dispose<import_outcome>(outcome) = import_outcome_free(outcome)

datavtype duplicate =
  | {file_size:pos} Asked of ($BF.infile(file_size), int file_size, Int, Int, Int, $P.resolver(duplicate_answer))
  | {file_size:pos} Answered of ($BF.infile(file_size), int file_size, Int, Int, Int)
  | NoDuplicate of ()

val _duplicate = ref<duplicate>(NoDuplicate())

fn _duplicate_take (): duplicate = let
  var waiting: duplicate = NoDuplicate()
  val () = ref_exch_elt<duplicate>(_duplicate, waiting)
in waiting end

(* Puts waiting in; a file still held there is closed (imports go one after
   another, so none is) *)
fn _duplicate_put (waiting: duplicate): void = let
  var previous: duplicate = waiting
  val () = ref_exch_elt<duplicate>(_duplicate, previous)
in
  case+ previous of
  | ~Asked(book_file, _, _, _, _, resolver) => let
      val () = $BF.file_close(book_file)
    in $P.resolve<duplicate_answer>(resolver, SkipIt()) end
  | ~Answered(book_file, _, _, _, _) => $BF.file_close(book_file)
  | ~NoDuplicate() => ()
end

(* The answer to "already in the library": replace (true) or skip *)
fn _duplicate_answer (replace: bool): void = let
  (* skipped: the file's import card goes at once *)
  val () = (if replace then () else ui_show("import-progress", false))
in
  case+ _duplicate_take() of
  | ~Asked(book_file, file_size, id_high, id_low, library_index, resolver) => let
      val () = _duplicate_put(Answered(book_file, file_size, id_high, id_low, library_index))
    in $P.resolve<duplicate_answer>(resolver, (if replace then ReplaceIt() else SkipIt())) end
  | other => _duplicate_put(other)
end

(* The library changed: kept and shown *)
fn _library_changed (): void = let
  val () = lib_sort(lib_sort_get())
  val () = lib_save()
in lib_render() end

(* The book key was replaced by a file whose chapters are those of
   map's new file: its place is where its chapter went, in that chapter
   at the same place, else at the start of the chapter of the same number
   when there are as many, else of the first (quire#425). Nothing changes
   when the chapters are the same ones in the same order *)
fn _place_moved (key: Int, map: !chapter_map): void =
  if chapter_map_unchanged(map) then ()
  else
    case+ lib_nums(lib_index_of_key(key)) of
    | ~$R.none() => ()
    | ~$R.some(record) => let
        val kept = (chapter_map_target(map, record.chapter) >= 0): bool
        val chapter_after = chapter_map_place(map, record.chapter)
        val chapters_after = chapter_map_new_count(map)
      in
        lib_nums_set(lib_index_of_key(key), @{
          key = record.key, id_high = record.id_high, id_low = record.id_low, shelf = record.shelf, added = record.added, opened = record.opened,
          chapter = chapter_after, chapters = (if record.chapters > 0 then chapters_after else 0),
          page = (if kept then record.page else 0), pages = (if kept then record.pages else 0), anchor = (if kept then record.anchor else ~1),
          file_size = record.file_size, cover = record.cover, done = record.done, series_position = record.series_position, collections = record.collections,
          minutes_read = record.minutes_read, pages_read = record.pages_read, finished_at = record.finished_at,
          shelf_modified = record.shelf_modified, collections_modified = record.collections_modified,
          finished_modified = record.finished_modified, minutes_elsewhere = record.minutes_elsewhere, pages_elsewhere = record.pages_elsewhere,
          (* the weights of the chapters are another file's: counted again as it is read *)
          place_modified = record.place_modified, place_declined = record.place_declined, progress_weighted = 0, text_directions = record.text_directions, want_to_read = record.want_to_read, want_modified = record.want_modified })
      end

(* The book key was replaced by a file with id (file_high, file_low), whose
   chapters' hrefs are new_hrefs (consumed): the file it is made from is
   kept (for another tab to find), the hrefs of the old file are read and
   the chapters of the two compared, the place and the notes are moved to
   where their chapters went. The promise resolves with how many notes moved. *)
fn _reanchor (key: Int, new_hrefs: hrefs, file_high: Int, file_low: Int): $P.promise(int, $P.Chained) =
  case+ lib_nums(lib_index_of_key(key)) of
  | ~$R.none() => let
      val () = hrefs_free(new_hrefs)
    in $P.ret<int>(0) end
  | ~$R.some(record) => let
      val id_high = record.id_high
      val id_low = record.id_low
      val old_chapters = record.chapters
      val () = file_version_store(id_high, id_low, file_high, file_low)
    in
      $P.and_then<hrefs><int>(hrefs_load(id_high, id_low), llam(old_hrefs) => let
        val counted = hrefs_count(new_hrefs)
        val new_chapters = (if counted >= 0 then counted else old_chapters): Int
        val () = hrefs_store(id_high, id_low, hrefs_copy(new_hrefs))
        val map = chapter_map_make(old_hrefs, old_chapters, new_hrefs, new_chapters)
        val () = _place_moved(key, map)
      in annot_reanchor(id_high, id_low, map) end)
    end

(* An archive opened and its book put in the library (added, or replaced
   by the file with id (file_high, file_low)): the import's end, or a
   failure said *)
fn _import_added (key: Int): $P.promise(import_outcome, $P.Chained) = let
  val () = _stage("Adding to library", 90)
  val () = open_key_set(key)
  val () = _library_changed()
  val () = ui_show("import-progress", false)
  val () = _kept_name_put(NoKeptName())
in $P.ret<import_outcome>(Added(key)) end

fn _import_finish (outcome: import_archive, file_high: Int, file_low: Int): $P.promise(import_outcome, $P.Chained) =
  case+ outcome of
  | ~BookAdded(key) => _import_added(key)
  | ~BookReplaced(key, new_hrefs) =>
    $P.and_then<int><import_outcome>(_reanchor(key, new_hrefs, file_high, file_low), llam(_) => _import_added(key))
  (* an import neither reopens nor fails silently, and asks only once *)
  | ~BookLooksLike(_) => let
      val () = _error(NotKeptInLibrary())
    in $P.ret<import_outcome>(Failed()) end
  | ~ArchiveFailed(cause) => let
      val () = _error(_archive_named(cause))
    in $P.ret<import_outcome>(Failed()) end

(* The file just opened (book `serial`, file_size bytes, whose id is
   (id_high, id_low)) looks like a newer file of the library book at
   index similar: the reader is asked whether it replaces that book (its
   place, notes, shelf and collections kept by the chapters' names) or is a
   book of its own *)
fn _ask_newer {file_size:pos} (serial: int, file_size: int file_size, similar: Int, id_high: Int, id_low: Int): $P.promise(import_outcome, $P.Chained) = let
  val similar_key = (case+ lib_nums(similar) of ~$R.some(record) => record.key | ~$R.none() => ~1): Int
  val @(title, title_len) = lib_text(similar, TitleText())
  val message = $A.alloc<byte>(512)
  val () = _copy_into(title, title_len, message, 0, 0)
  val () = $A.free<byte>(title)
  val text_end = _put_string(message, title_len, " is in your library, and this file looks like a corrected version of it. Replace keeps your place, highlights and notes where their chapters are still there; Add as new book keeps both.")
  val asked = modal_open(QNewerFile(), "Newer file of a book?")
  val () = modal_text(message, text_end)
in
  $P.and_then<reply><import_outcome>(asked, llam(reply_given) =>
    (* a reopen may have taken the book cell while the question was open *)
    if book_serial() <> serial then let
      val () = ui_show("import-progress", false)
      val () = _error(ReadingNotFinished())
    in $P.ret<import_outcome>(Failed()) end
    else
      case+ reply_given of
      | Accepted() =>
        (case+ lib_nums(lib_index_of_key(similar_key)) of
         | ~$R.none() => let
             val () = book_abandon(serial)
             val () = ui_show("import-progress", false)
             val () = _error(NotKeptInLibrary())
           in $P.ret<import_outcome>(Failed()) end
         | ~$R.some(record) =>
           _import_finish(_open_archive_read(SourceCell(serial), file_size, Replace(), lib_index_of_key(similar_key), record.id_high, record.id_low), id_high, id_low))
      | Declined() =>
        $P.and_then<import_archive><import_outcome>(_open_archive_claimed(serial, file_size, AddAlone(), ~1, id_high, id_low),
          llam(outcome) => _import_finish(outcome, id_high, id_low)))
end

(* Imports the file_size-byte book_file with id (id_high, id_low) as a
   new book (library_index < 0) or over library book library_index *)
fn _import_go {file_size:pos} (book_file: $BF.infile(file_size), file_size: int file_size, id_high: Int, id_low: Int, library_index: Int): $P.promise(import_outcome, $P.Chained) = let
  val () = _stage("Opening archive", 30)
  (* the last book's file leaves the cell: that book is opened again from storage *)
  val () = open_key_set(0)
  val serial = book_begin(book_file, file_size)
  val mode = (if library_index < 0 then AddNew() else Replace()): import_mode(false)
in
  $P.and_then<import_archive><import_outcome>(_open_archive(serial, file_size, mode, library_index, id_high, id_low), llam(outcome) =>
    case+ outcome of
    | ~BookLooksLike(similar) => _ask_newer(serial, file_size, similar, id_high, id_low)
    | other => _import_finish(other, id_high, id_low))
end

(* A book already in the library, brought again by the reader's own pick: asked whether it replaces
   the one held *)
fn _import_asking {file_size:pos} (book_file: $BF.infile(file_size), file_size: int file_size, id_high: Int, id_low: Int, library_index: Int): $P.promise(import_outcome, $P.Chained) = let
    val @(answer_promise, resolver) = $P.create<duplicate_answer>()
    val () = _duplicate_put(Asked(book_file, file_size, id_high, id_low, library_index, resolver))
    val @(title, title_len) = lib_text(library_index, TitleText())
    val message = $A.alloc<byte>(320)
    val () = _copy_into(title, title_len, message, 0, 0)
    val () = $A.free<byte>(title)
    val text_end = _put_string(message, title_len, " is already in your library.")
    val () = $P.finish<reply>(modal_open(QDuplicate(), "Already in library"), llam(reply_given) =>
      case+ reply_given of
      | Accepted() => _duplicate_answer(true)
      | Declined() => _duplicate_answer(false))
    val () = modal_text(message, text_end)
  in
    $P.and_then<duplicate_answer><import_outcome>($P.vow(answer_promise), llam(answer) =>
      case+ _duplicate_take() of
      | ~NoDuplicate() => let
          val () = ui_show("import-progress", false)
        in $P.ret<import_outcome>(Failed()) end
      | ~Asked(waiting_file, _, _, _, _, waiting_resolver) => let
          val () = $BF.file_close(waiting_file)
          val () = $P.resolve<duplicate_answer>(waiting_resolver, SkipIt())
          val () = ui_show("import-progress", false)
        in $P.ret<import_outcome>(Failed()) end
      | ~Answered(waiting_file, waiting_size, waiting_high, waiting_low, waiting_index) =>
        (case+ answer of
        | ReplaceIt() => _import_go(waiting_file, waiting_size, waiting_high, waiting_low, waiting_index)
        | SkipIt() => let
            val () = $BF.file_close(waiting_file)
            val () = ui_show("import-progress", false)
          in $P.ret<import_outcome>(Kept()) end))
  end

(* What a file already in the library is answered with: asked, when the
   reader picked it (they may mean a corrected file), or that book, when
   the file was handed to the app from outside it (an intent, the share
   target): the same bytes, so nothing to replace, and the reader asked
   for the book, not a question (keyword: handed-intent) *)
datatype held_policy = AskReader | OpenHeld

(* BOOKS_READ: the stored library's reading has ended and its books are in memory, so a book added now is added to them
   (quire#1525). Its constructor is local to _books_reading, which waits for that reading *)
local
dataprop BOOKS_READ_() = BooksReadProof of ()
in
stadef BOOKS_READ = BOOKS_READ_

datavtype books_reading =
  | BooksRead of (BOOKS_READ() | )
  | BooksUnread of ()

implement $P.dispose<books_reading>(reading) =
  case+ reading of ~BooksRead(_ | ) => () | ~BooksUnread() => ()

fn _books_reading (): $P.promise(books_reading, $P.Chained) =
  $P.and_then<library_settled><books_reading>(lib_settled(), llam(how) =>
    case+ how of
    | SettledRead() => $P.ret<books_reading>(BooksRead(BooksReadProof() | ))
    | SettledUnread() => $P.ret<books_reading>(BooksUnread()))
end

(* Imports book_file, of file_size bytes, whose name is kept, into the library read (the proof) *)
fn _import_into {file_size:nat} (pf: BOOKS_READ() | book_file: $BF.infile(file_size), file_size: int file_size, policy: held_policy): $P.promise(import_outcome, $P.Chained) = let
  val () = _stage_name()
  val () = _stage("Reading file", 10)
  val () = notice_dismiss()
in
  if file_size <= 0 then let
    val () = $BF.file_close(book_file)
    val () = _error(FileEmpty())
  in $P.ret<import_outcome>(Failed()) end
  else let
    val @(id_high, id_low) = _file_id(book_file, file_size)
    val library_index = lib_find(id_high, id_low)
  in
    if library_index < 0 then _import_go(book_file, file_size, id_high, id_low, ~1)
    else (case+ lib_nums(library_index) of
      | ~$R.none() => _import_go(book_file, file_size, id_high, id_low, ~1)
      | ~$R.some(record) =>
        (* An archived book is restored by importing it again, and so is
           one in the Trash that was handed over (the reader asked for it) *)
        if same_shelf(record.shelf, Archived()) then _import_go(book_file, file_size, id_high, id_low, library_index)
        else (case+ policy of
          | AskReader() => _import_asking(book_file, file_size, id_high, id_low, library_index)
          | OpenHeld() =>
            if same_shelf(record.shelf, Trash()) then _import_go(book_file, file_size, id_high, id_low, library_index)
            else let
              val () = $BF.file_close(book_file)
              val () = _kept_name_put(NoKeptName())
              val () = ui_show("import-progress", false)
            in $P.ret<import_outcome>(Held(record.key)) end))
  end
end

(* An import's turn (keyword: import-turn, quire#1531): the book cell, the outside slot, the kept name, the import card and
   the question are one import's at a time. An import begins when the one asked for before it has ended *)
datatype import_ended = ImportEnded

implement $P.dispose<import_ended>(_) = ()

vtypedef import_end = $P.promise(import_ended, $P.Chained)

(* The end of the import asked for last *)
val _last_import_end = ref<import_end>($P.ret<import_ended>(ImportEnded()))

(* How many turns were asked for *)
val _turns_asked = ref<int>(0)

(* A turn asked for: the end of the one before it, and the resolver of its own, linear, so a turn is always passed on *)
fn _turn_ask (): @(import_end, $P.resolver(import_ended)) = let
  val () = !_turns_asked := !_turns_asked + 1
  val @(ending, resolver) = $P.create<import_ended>()
  var last: import_end = $P.vow(ending)
  val () = ref_exch_elt<import_end>(_last_import_end, last)
in @(last, resolver) end

(* An import in its turn, once the library's reading has ended: its name and its file's outside copy (the slot's) are put
   where the import reads them *)
fn _import_begun {file_size:nat}
  (book_file: $BF.infile(file_size), file_size: int file_size, name: kept_name, outside: outside_file, policy: held_policy): $P.promise(import_outcome, $P.Chained) =
  $P.and_then<books_reading><import_outcome>(_books_reading(), llam(reading) =>
    case+ reading of
    | ~BooksRead(pf | ) => let
        val () = _kept_name_put(name)
        val () = outside_slot_put(outside)
      in _import_into(pf | book_file, file_size, policy) end
    (* a book added to a library that could not be read could not be
       kept without saving that library over the one stored (#174) *)
    | ~BooksUnread() => let
        val () = $BF.file_close(book_file)
        val () = _kept_name_free(name)
        val () = outside_file_free(outside)
        val () = notice_say(LibraryNotAdded())
      in $P.ret<import_outcome>(Failed()) end)

(* Imports book_file, of file_size bytes, in its turn: every import comes here (a file picked, dropped, fetched from a
   catalogue or handed to the app) *)
fn _import_file {file_size:nat}
  (book_file: $BF.infile(file_size), file_size: int file_size, name: kept_name, outside: outside_file, policy: held_policy): $P.promise(import_outcome, $P.Chained) = let
  val @(previous_end, resolver) = _turn_ask()
  val importing = $P.and_then<import_ended><import_outcome>(previous_end, llam(_) =>
    _import_begun(book_file, file_size, name, outside, policy))
in
  $P.and_then<import_outcome><import_outcome>(importing, llam(outcome) => let
    val () = $P.resolve<import_ended>(resolver, ImportEnded())
  in $P.ret<import_outcome>(outcome) end)
end

(* A turn taken and passed on, again while another import was asked for behind it. A metric needs the bound *)
#define IMPORT_RESTS 1000

fun _imports_rest {rounds:nat} .<rounds>. (rounds: int rounds): $P.promise(int, $P.Chained) = let
  val @(previous_end, resolver) = _turn_ask()
  val asked = !_turns_asked
in
  $P.and_then<import_ended><int>(previous_end, llam(_) => let
    val behind = (!_turns_asked <> asked): bool
    val () = $P.resolve<import_ended>(resolver, ImportEnded())
  in
    if behind then (if rounds > 0 then _imports_rest(rounds - 1) else $P.ret<int>(0))
    else $P.ret<int>(0)
  end)
end

(* Resolves once no import is going on or waiting, so a book opened then does not take the book cell of one (keyword:
   import-turn) *)
#pub fn imports_rested (): $P.promise(int, $P.Chained)

implement imports_rested () = _imports_rest(IMPORT_RESTS)

(* "<name> could not be read.", for a file that came but could not be
   read *)
fn _unread (name: kept_name): void = let
  val message = $A.alloc<byte>(512)
  val name_end = _name_into(message, name)
  val () = notice_say_named(message, name_end, FileNotRead())
in $A.free<byte>(message) end

(* Imports the file an open promise resolved with, outside its outside copy *)
fn _import_opened (opened: $BF.opened, outside: outside_file): $P.promise(import_outcome, $P.Chained) =
  case+ opened of
  (* gone from the input before it was read: nothing to import *)
  | ~$BF.NotOpened() => let
      val () = outside_file_free(outside)
    in $P.ret<import_outcome>(Failed()) end
  | ~$BF.OpenFailed() => let
      val () = outside_file_free(outside)
      val () = _unread(NoKeptName())
    in $P.ret<import_outcome>(Failed()) end
  | ~$BF.Opened(book_file) => let
      val file_size = $BF.file_size(book_file)
      val name = _name_of($BF.file_name(book_file))
    in _import_file(book_file, file_size, name, outside, AskReader()) end

(* Imports book_file, of file_size bytes, fetched from a catalogue: its
   name (for its progress and errors) is name[0, name_len), the book's
   title there. The promise resolves with how the import went *)
#pub fn import_fetched {file_size:nat}{l:agz}{n:pos}{name_len:nat | name_len <= n}
  (book_file: $BF.infile(file_size), file_size: int file_size, name: !$A.arr(byte, l, n), name_len: int name_len): $P.promise(import_outcome, $P.Chained)

implement import_fetched (book_file, file_size, name, name_len) = let
  val kept = (if name_len <= 0 then NoKeptName()
    else let
      val kept_len = _at_most_200(name_len)
      val name_bytes = $A.alloc<byte>(kept_len)
      val () = _copy_into(name, kept_len, name_bytes, 0, 0)
    in KeptName(name_bytes, kept_len) end): kept_name
  (* a fetched file has no outside copy *)
in _import_file(book_file, file_size, kept, OutsideFileNone(), AskReader()) end

(* fixture: where-picked-files-come-from-the *)
(* Where picked files come from: the file input import-file, or the
   empty library's empty-import-file, or the last drop *)
datatype import_source = FileInput | EmptyFileInput | Dropped

(* How many picks have files not read yet: the inputs are cleared when none has, so a pick made while another's files are
   imported keeps its own (keyword: import-turn) *)
val _picks_going = ref<int>(0)

fn _pick_begun (): void = !_picks_going := !_picks_going + 1

fn _pick_ended (): void = let
  val () = !_picks_going := !_picks_going - 1
in if !_picks_going = 0 then app_import_input() else () end

(* Imports files file_index to file_count - 1 of source, one after
   another *)
fun _import_seq {file_index,file_count:nat | file_index <= file_count} .<file_count - file_index>.
  (source: import_source, file_index: int file_index, file_count: int file_count): void =
  if file_index >= file_count then
    (case+ source of FileInput() => _pick_ended() | EmptyFileInput() => _pick_ended() | Dropped() => ())
  else let
    val picking = outside_book_pick((case+ source of FileInput() => 0 | EmptyFileInput() => 1 | Dropped() => 2), file_index)
    val opened = (case+ source of
      | FileInput() => let
        val input_id = $A.alloc<byte>(11)
        val () = $A.write_text(input_id, 0, $A.text_lit("import-file"), 11)
        val @(id_frozen, id_bytes) = $A.freeze<byte>(input_id)
        val opened = $BF.file_open_at(id_bytes, 11, file_index)
        val () = release_bytes(id_frozen, id_bytes)
      in opened end
      | EmptyFileInput() => let
        val input_id = $A.alloc<byte>(17)
        val () = $A.write_text(input_id, 0, $A.text_lit("empty-import-file"), 17)
        val @(id_frozen, id_bytes) = $A.freeze<byte>(input_id)
        val opened = $BF.file_open_at(id_bytes, 17, file_index)
        val () = release_bytes(id_frozen, id_bytes)
      in opened end
      | Dropped() => $BF.dropped_open_at(file_index)): $P.promise($BF.opened, $P.Chained)
  in
    (* each import's result is already reported (_import_opened shows
       the error banner on a failure, and a duplicate is answered in its
       own dialog): the next file is imported whatever it was *)
    $P.finish<import_outcome>($P.and_then<outside_file><import_outcome>(picking, llam(outside) =>
      $P.and_then<$BF.opened><import_outcome>(opened, llam(opened) => _import_opened(opened, outside))), llam(outcome) => let
      val () = import_outcome_free(outcome)
    in
      _import_seq(source, file_index + 1, file_count) end)
  end

(* Imports the files picked in the file input import-file *)
#pub fn import_picked (): void

implement import_picked () = let
  val input_id = $A.alloc<byte>(11)
  val () = $A.write_text(input_id, 0, $A.text_lit("import-file"), 11)
  val @(id_frozen, id_bytes) = $A.freeze<byte>(input_id)
  val file_count = $BF.file_count(id_bytes, 11)
  val () = release_bytes(id_frozen, id_bytes)
  val () = _pick_begun()
in _import_seq(FileInput(), 0, file_count) end

(* Imports the files picked in the empty library's file input *)
#pub fn import_picked_empty (): void

implement import_picked_empty () = let
  val input_id = $A.alloc<byte>(17)
  val () = $A.write_text(input_id, 0, $A.text_lit("empty-import-file"), 17)
  val @(id_frozen, id_bytes) = $A.freeze<byte>(input_id)
  val file_count = $BF.file_count(id_bytes, 17)
  val () = release_bytes(id_frozen, id_bytes)
  val () = _pick_begun()
in _import_seq(EmptyFileInput(), 0, file_count) end

(* Imports the files of the last drop *)
#pub fn import_dropped (): void

implement import_dropped () = _import_seq(Dropped(), 0, $BF.dropped_count())

(* Imports a file handed to the app from outside it; the promise
   resolves when its import is done, as an import's does. A book the
   library already holds is not asked about: Held, with its key
   (handed-intent) *)
#pub fn import_external (handed: $BE.external): $P.promise(import_outcome, $P.Chained)

(* ignored: the import's result is already reported, as each one's of
   _import_seq *)
implement import_external (handed) =
  case+ handed of
  | ~$BE.ExternalUnreadable(name) => let
      val () = _unread(_name_of(name))
    in $P.ret<import_outcome>(Failed()) end
  | ~$BE.External(book_file, name) => let
      val file_size = $BF.file_size(book_file)
    (* a handed-over file has no outside copy *)
    in _import_file(book_file, file_size, _name_of(name), OutsideFileNone(), OpenHeld()) end

(* ============================================================
   Reopening a stored book
   ============================================================ *)

(* How a stored book's opening went, each outcome its own (quire#1448): opened; its file could not be read from storage,
   which another try may mend (#174); a later book, or the library, asked for before its file was read, so the book in hand is left as it is
   (keyword: load-superseded); its file not stored (an archived book), stored empty, or stored and failing as an
   archive for one of the seven causes a reopen can answer. A reopen can answer nothing else (archive_failure's index:
   no protection, NotFinished or NotInLibrary, and no book added, replaced or alike), so none has a constructor. The
   index is the outcome's number, which archive_failure shares from 4 to 10 and notice.bats's reopen_failure from 2 to
   10, so _reopen_failed and reopen_failure_of cannot say one cause as another *)
#pub datatype book_opening(int) =
  | BookOpened(0) of ()
  | BookFileUnreadable(1) of ()
  | BookNotStored(2) of ()
  | BookFileEmpty(3) of ()
  | BookNoContainer(4) of ()
  | BookSplitArchive(5) of ()
  | BookOtherCompression(6) of ()
  | BookContainerNotRead(7) of ()
  | BookNoPackagePath(8) of ()
  | BookNoPackage(9) of ()
  | BookPackageNotRead(10) of ()
  | BookSuperseded(11) of ()

(* A stored book's opening, whichever its outcome, as it rides a promise *)
#pub datavtype book_opened = {outcome:int} OpeningEnded of book_opening(outcome)

implement $P.dispose<book_opened>(ended) = case+ ended of ~OpeningEnded(_) => ()

(* What the notice says of a failed reopen, the cause of the same number (tests/static/reject/reopen-said-folded) *)
#pub fn reopen_failure_of {c:int | 2 <= c; c <= 10} (opening: book_opening(c)): reopen_failure(c)

implement reopen_failure_of (opening) =
  case+ opening of
  | BookNotStored() => BookFileLost()
  | BookFileEmpty() => BookFileEmptied()
  | BookNoContainer() => StoredNoContainer()
  | BookSplitArchive() => StoredSplit()
  | BookOtherCompression() => StoredCompression()
  | BookContainerNotRead() => StoredContainerDamaged()
  | BookNoPackagePath() => StoredNoPackagePath()
  | BookNoPackage() => StoredNoPackage()
  | BookPackageNotRead() => StoredPackageDamaged()

(* A stored book whose archive no longer opens: the cause of the same number (tests/static/reject/reopen-failed-folded;
   each case written, so a new one must be placed here) *)
fn _reopen_failed {c:int} (cause: archive_failure(true, c)): book_opening(c) =
  case+ cause of
  | NoContainer() => BookNoContainer()
  | SplitArchive() => BookSplitArchive()
  | OtherCompression() => BookOtherCompression()
  | ContainerNotRead() => BookContainerNotRead()
  | NoPackagePath() => BookNoPackagePath()
  | NoPackage() => BookNoPackage()
  | PackageNotRead() => BookPackageNotRead()

(* fixture: the-archive-answer-of-a-reopen *)
(* Puts library book (id_high, id_low), whose key is key, in the book cell from
   its stored file, for opening number opening *)
fn _open_stored_once (opening: int, key: int, id_high: Int, id_low: Int): $P.promise(book_opened, $P.Chained) = let
  val file_key = lib_key(98, id_high, id_low)
  val @(key_frozen, key_bytes) = $A.freeze<byte>(file_key)
  val stored = stored_file_get(key_bytes, 15)
  val () = release_bytes(key_frozen, key_bytes)
in
  $P.and_then<stored_lookup><book_opened>(stored, llam(found) =>
    if ~opening_stands(opening) then let val () = stored_lookup_free(found) in $P.ret<book_opened>(OpeningEnded(BookSuperseded())) end
    else case+ found of
    | ~StoredFileAbsent() => $P.ret<book_opened>(OpeningEnded(BookNotStored()))
    (* the app's file holds no bytes: stored empty, as a browser's found file of none (below) *)
    | ~StoredFileEmpty() => $P.ret<book_opened>(OpeningEnded(BookFileEmpty()))
    | ~StoredFileUnreadable() => $P.ret<book_opened>(OpeningEnded(BookFileUnreadable()))
    | ~StoredFileFound(book_file) => let
        (* its outside copy first, for the slot (keyword: outside-chain) *)
        val outside_key = lib_key(98, id_high, id_low)
        val @(outside_frozen, outside_bytes) = $A.freeze<byte>(outside_key)
        val outside_getting = outside_book_get(outside_bytes, 15)
        val () = release_bytes(outside_frozen, outside_bytes)
      in
        $P.and_then<outside_file><book_opened>(outside_getting, llam(outside) =>
          if ~opening_stands(opening) then let
            val () = outside_file_free(outside)
            val () = $BF.file_close(book_file)
          in $P.ret<book_opened>(OpeningEnded(BookSuperseded())) end
          else let
            val () = outside_slot_put(outside)
            val file_size = $BF.file_size(book_file)
          in
            if file_size <= 0 then let val () = $BF.file_close(book_file) in $P.ret<book_opened>(OpeningEnded(BookFileEmpty())) end
            else (case+ book_hold(book_file, file_size) of
              (* held, not put in the cell, so it is always finished (keyword: reopen-held) *)
              | ~HoldMade(held) =>
                (case+ _open_archive_read(SourceHeld(held), file_size, Reopen(), ~1, id_high, id_low) of
                 | ~BookReopened() => let val () = open_key_set(key) in $P.ret<book_opened>(OpeningEnded(BookOpened())) end
                 | ~ArchiveFailed(cause) => $P.ret<book_opened>(OpeningEnded(_reopen_failed(cause))))
              | ~HoldNotArchive() => $P.ret<book_opened>(OpeningEnded(_reopen_failed(_container_missing{true}()))))
          end)
      end)
end

(* How many times a read of storage that failed is made again, and the
   wait before the first of them (doubling): a failed read of a stored
   file is usually transient (IndexedDB's UnknownError is low memory or
   a disk hiccup, MDN; Dexie's workaround for Chromium's after a restart
   is to open it again), so Quire retries it itself, three times in
   1.75 s, and says so, before it asks the reader for anything. One
   reader, no contention: no jitter *)
#define STORAGE_RETRIES 3
#define STORAGE_FIRST_WAIT_MS 250

fun _open_stored_try {tries:nat} .<tries>.
  (number: int, key: int, id_high: Int, id_low: Int, tries: int tries, wait_ms: int): $P.promise(book_opened, $P.Chained) =
  $P.and_then<book_opened><book_opened>(_open_stored_once(number, key, id_high, id_low), llam(ended) => let
    val+ ~OpeningEnded(opening) = ended
  in
    case+ opening of
    | BookFileUnreadable() =>
      if tries <= 0 then $P.ret<book_opened>(OpeningEnded(opening))
      else let
        val () = ui_text("chapter-title", "Loading... (storage was slow, trying again)")
      in
        $P.and_then<Int><book_opened>($P.vow($TM.timer_set(wait_ms)), llam(_) =>
          _open_stored_try(number, key, id_high, id_low, tries - 1, wait_ms * 2))
      end
    | BookOpened() => $P.ret<book_opened>(OpeningEnded(opening))
    | BookSuperseded() => $P.ret<book_opened>(OpeningEnded(opening))
    | BookNotStored() => $P.ret<book_opened>(OpeningEnded(opening))
    | BookFileEmpty() => $P.ret<book_opened>(OpeningEnded(opening))
    | BookNoContainer() => $P.ret<book_opened>(OpeningEnded(opening))
    | BookSplitArchive() => $P.ret<book_opened>(OpeningEnded(opening))
    | BookOtherCompression() => $P.ret<book_opened>(OpeningEnded(opening))
    | BookContainerNotRead() => $P.ret<book_opened>(OpeningEnded(opening))
    | BookNoPackagePath() => $P.ret<book_opened>(OpeningEnded(opening))
    | BookNoPackage() => $P.ret<book_opened>(OpeningEnded(opening))
    | BookPackageNotRead() => $P.ret<book_opened>(OpeningEnded(opening)) end)

(* Library book (id_high, id_low), whose key is key, opened from its stored file, for opening number number (opening_next) *)
#pub fn open_stored (number: int, key: int, id_high: Int, id_low: Int): $P.promise(book_opened, $P.Chained)

implement open_stored (number, key, id_high, id_low) =
  _open_stored_try(number, key, id_high, id_low, STORAGE_RETRIES, STORAGE_FIRST_WAIT_MS)

end (* #target wasm *)
