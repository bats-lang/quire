(* unzip -- an archive's entries as the specs read them back: each entry's bytes in a file of their own, and a listing of their names.
   The central directory and the inflate are the zip package's, the ones the app uses (keyword: test books) *)

#target native
#include "share/atspre_staload.hats"

#use array as A
#use builder as B
#use file as F
#use result as R
#use zip as Z

staload "text.sats"
staload "value.sats"
staload "files.sats"

(* What became of an archive: its entries are written, or why not (test books) *)
#pub datavtype unzipped =
  | Unzipped of ()
  | NoDirectory of ()
  | DirectoryTooLong of ()
  | DirectoryBroken of ()
  | ArchiveNotRead of $F.io_error
  | EntryNotWritten of $F.io_error

(* Writes entry k of the archive at path to the file entry-k of the directory (a name that ends in a slash, or none), and appends the listing to r,
   a JSON list of { name, store, data }: the name's hexadecimal digits, whether the bytes were kept as they are, and whether the
   entry has its file, which one that cannot be inflated, or lies outside the archive, has not. An entry of a method that is neither
   stored nor deflated is not listed, as the app's reader has it (test books) *)
#pub fun unzip {dn:nat} (directory: string dn, archive: path_made, r: !$B.sized_rope): unzipped

(* The file of entry i (test books) *)
#pub fun entry_path {dn:nat}{i:nat} (directory: string dn, i: int i): path_made

(* What became of an entry's data (test books) *)
datavtype kept =
  | Kept of ()
  | NotInflated of ()
  | DataNotRead of $F.io_error
  | DataNotWritten of $F.io_error

implement entry_path (directory, i) = let
  val b = $B.create()
  val () = $B.put_int(b, i)
  val @(a, n) = $B.into_arr(b)
  val name = Text(a, n)
  val path = path_of(directory, "entry-", name, "")
  val () = text_free(name)
in path end

(* The largest archive read, in bytes: 1 GiB (test books) *)
stadef ARCHIVE_MOST = 1073741824

(* What a read of the archive gave: all the bytes asked for, or why not; a file that ends before them is a device's error, as
   read_whole has it (test books) *)
datavtype filled =
  | Filled of ()
  | NotFilled of $F.io_error

(* Fills buf from the offset at of the file, i bytes of it read (test books) *)
fun _fill {l,m:agz}{n,c:pos}{at,i:nat | i <= n; at + n <= ARCHIVE_MOST} .<n - i>.
  (f: !$F.fd, at: int at, buf: !$A.arr(byte, l, n), n: int n, chunk: !$A.arr(byte, m, c), c: int c, i: int i): filled =
  if i >= n then Filled()
  else (case+ $F.file_read_at(f, chunk, c, 0, at + i) of
    | ~$F.ReadAtFailed(e) => NotFilled(e)
    | ~$F.ReadAtEnd() => NotFilled($F.DeviceError())
    | ~$F.ReadAtSome(k) => let
        fun copy {j,w:nat | j <= w; w <= c; i + w <= n} .<w - j>.
          (buf: !$A.arr(byte, l, n), chunk: !$A.arr(byte, m, c), j: int j, w: int w): void =
          if j >= w then ()
          else let val () = $A.set<byte>(buf, i + j, $A.get<byte>(chunk, j)) in copy(buf, chunk, j + 1, w) end
      in
        if k <= n - i then let
          val () = copy(buf, chunk, 0, k)
        in _fill(f, at, buf, n, chunk, c, i + k) end
        else let val () = copy(buf, chunk, 0, n - i) in Filled() end
      end)

(* A path as the borrow of its bytes that the file package takes, and back (test books) *)
datavtype lent = {l:agz}{n:pos | n < 4096} Lent of ($A.frozen(byte, l, n, 1), $A.borrow(byte, l, n), int n)

fn _lent_free (p: lent): void = let
  val ~Lent(frozen, borrowed, _) = p
  val () = $A.drop<byte>(frozen, borrowed)
in $A.free<byte>($A.thaw<byte>(frozen)) end

fn _reader_gone {start,size:nat} (read: $Z.reader_fate(start, size)): void =
  case+ read of
  | ~$Z.reader_ended(_ | ) => ()
  | ~$Z.reader_closed_early() => ()
  | ~$Z.reader_lost(_) => ()

(* Why an inflate stopped, when the reader and the writer were both still good (test books) *)
fn _stopped (failure: $Z.inflate_failure): kept =
  case+ failure of
  | $Z.failure_malformed() => NotInflated()
  | $Z.failure_read() => DataNotRead($F.DeviceError())
  | $Z.failure_write() => DataNotWritten($F.DeviceError())
  | $Z.failure_too_large() => DataNotWritten($F.FileTooLarge())

(* The deflated bytes [at, at + size) of the archive inflated into the file at out (test books) *)
fn _inflate {at,size:nat} (archive: !lent, at: int at, size: int size, out: !lent): kept = let
  val+ Lent(_, archive_name, an) = archive
  val+ Lent(_, out_name, on) = out
in
  case+ $F.content_reader_open_range(archive_name, an, at, size) of
  | ~$R.err(e) => DataNotRead(e)
  | ~$R.ok(reader) =>
    (case+ $F.content_create(out_name, on, 420) of
     | ~$R.err(e) => let val () = $F.content_reader_close(reader) in DataNotWritten(e) end
     | ~$R.ok(writer) =>
       (case+ $Z.inflate_proved(reader, writer, at, size) of
        | ~$Z.inflated_done(_, _, _, _, _ | _) => Kept()
        | ~$Z.inflated_decoded_unsaved(_, _ | e) => DataNotWritten(e)
        | ~$Z.inflated_stopped(failure, read, written) =>
          (case+ written of
           | ~$Z.writer_lost(e) => let val () = _reader_gone(read) in DataNotWritten(e) end
           | ~$Z.writer_held(_ | ) =>
             (case+ read of
              | ~$Z.reader_lost(e) => DataNotRead(e)
              | ~$Z.reader_ended(_ | ) => _stopped(failure)
              | ~$Z.reader_closed_early() => _stopped(failure)))))
end

(* Writes the first k bytes of the chunk (test books) *)
fn _write_first {l:agz}{c,k:pos | k <= c} (out: !$F.fd, chunk: $A.arr(byte, l, c), k: int k): @($A.arr(byte, l, c), $R.result(int, $F.io_error)) = let
  val @(frozen, borrowed) = $A.freeze<byte>(chunk)
  val @(first, after) = $A.borrow_split<byte>(frozen, borrowed, k)
  val wrote = (case+ $F.file_write(out, first, k) of
    | ~$R.ok(n) => $R.ok(n)
    | ~$R.err(e) => $R.err(e)): $R.result(int, $F.io_error)
  val () = $A.drop<byte>(frozen, $A.borrow_join<byte>(frozen, first, after))
in @($A.thaw<byte>(frozen), wrote) end

fn _smaller {j,k:pos} (j: int j, k: int k): [w:pos | w <= j; w <= k] int w = if j <= k then j else k

(* The bytes [at + i, at + size) of the archive appended to out (test books) *)
fun _copy {l:agz}{c:pos}{at,size,i:nat | i <= size; at + size <= ARCHIVE_MOST} .<size - i>.
  (f: !$F.fd, out: !$F.fd, chunk: $A.arr(byte, l, c), c: int c, at: int at, size: int size, i: int i): @($A.arr(byte, l, c), kept) =
  if i >= size then @(chunk, Kept())
  else (case+ $F.file_read_at(f, chunk, c, 0, at + i) of
    | ~$F.ReadAtFailed(e) => @(chunk, DataNotRead(e))
    | ~$F.ReadAtEnd() => @(chunk, DataNotRead($F.DeviceError()))
    | ~$F.ReadAtSome(k) => let
        val w = _smaller(k, size - i)
        val @(chunk, wrote) = _write_first(out, chunk, w)
      in
        case+ wrote of
        | ~$R.ok(_) => _copy(f, out, chunk, c, at, size, i + w)
        | ~$R.err(e) => @(chunk, DataNotWritten(e))
      end)

(* The stored bytes [at, at + size) of the archive in the file at out (test books) *)
fn _stored {l:agz}{c:pos}{at,size:nat | at + size <= ARCHIVE_MOST}
  (f: !$F.fd, chunk: $A.arr(byte, l, c), c: int c, at: int at, size: int size, out: !lent): @($A.arr(byte, l, c), kept) = let
  val+ Lent(_, name, n) = out
in
  case+ $F.file_open(name, n, $F.WriteOnly(), $F.CreateOrTruncate(), 420) of
  | ~$R.err(e) => @(chunk, DataNotWritten(e))
  | ~$R.ok(fd) => let
      val @(chunk, copied) = _copy(f, fd, chunk, c, at, size, 0)
      val closed = $F.file_close(fd)
    in
      case+ closed of
      | ~$R.ok(_) => @(chunk, copied)
      | ~$R.err(e) =>
        (case+ copied of
         | ~Kept() => @(chunk, DataNotWritten(e))
         | ~NotInflated() => @(chunk, DataNotWritten(e))
         | ~DataNotRead(first) => @(chunk, DataNotRead(first))
         | ~DataNotWritten(first) => @(chunk, DataNotWritten(first)))
    end
end

fun _hex_digits {l:agz}{s:pos}{i,stop:nat | i <= stop; stop <= s} .<stop - i>. (r: !$B.sized_rope, a: !$A.arr(byte, l, s), i: int i, stop: int stop): void =
  if i >= stop then ()
  else let
    fn digit (r: !$B.sized_rope, v: int): void = put_low(r, (if v < 10 then 48 + v else 87 + v): int)
    val v = byte2int0($A.get<byte>(a, i))
    val () = digit(r, v / 16)
    val () = digit(r, v mod 16)
  in _hex_digits(r, a, i + 1, stop) end

fn _put_flag (r: !$B.sized_rope, yes: bool): void = if yes then put(r, "true") else put(r, "false")

(* The data of an entry whose local header was read (or not) and which lies at the span (test books) *)
fn _entry {l:agz}{c:pos}{z:nat | z <= ARCHIVE_MOST}
  (archive: !lent, f: !$F.fd, chunk: $A.arr(byte, l, c), c: int c, got: filled, span: $R.option($Z.zip_span(z)), out: path_made): @($A.arr(byte, l, c), kept) =
  case+ got of
  | ~NotFilled(e) => let
      val () = path_free(out)
      val () = (case+ span of
        | ~$R.some(~$Z.zip_span_mk(_, _, _, _)) => ()
        | ~$R.none() => ()): void
    in @(chunk, DataNotRead(e)) end
  | ~Filled() =>
    (case+ span of
     | ~$R.none() => let val () = path_free(out) in @(chunk, NotInflated()) end
     | ~$R.some(~$Z.zip_span_mk(at, size, method, _)) =>
       (case+ out of
        | ~PathTooLong() => @(chunk, DataNotWritten($F.InvalidFilename()))
        | ~PathMade(a, n) => let
            val @(frozen, borrowed) = $A.freeze<byte>(a)
            val out = Lent(frozen, borrowed, n)
            val done = (case+ method of
              | $Z.Stored() => _stored(f, chunk, c, at, size, out)
              | $Z.Deflated() => @(chunk, _inflate(archive, at, size, out))): @($A.arr(byte, l, c), kept)
            val () = _lent_free(out)
          in done end))

(* The entries from the i-th: each one's file written and the entry listed (test books) *)
fun _entries {dn:nat}{l,m:agz}{z:nat | z <= ARCHIVE_MOST}{s:pos}{c:pos}{k,i:nat} .<k>.
  (directory: string dn, archive: !lent, f: !$F.fd, z: int z, names: $A.arr(byte, l, s), chunk: $A.arr(byte, m, c), c: int c,
   refs: $Z.zip_refs(z, s, k), i: int i, r: !$B.sized_rope): unzipped =
  case+ refs of
  | ~$Z.zip_refs_nil() => let val () = $A.free<byte>(names) val () = $A.free<byte>(chunk) in Unzipped() end
  | ~$Z.zip_refs_cons(header_at, kept_size, method, size, name_at, name_size, rest) => let
      val out = entry_path(directory, i)
      val header = $A.alloc<byte>(30)
      val got = _fill(f, header_at, header, 30, chunk, c, 0)
      val span = $Z.find_data_at(header, header_at, kept_size, method, size, z)
      val () = $A.free<byte>(header)
      val @(chunk, outcome) = _entry(archive, f, chunk, c, got, span, out)
      val () = (if i > 0 then put(r, ",\n") else ()): void
      val () = put(r, "{\"name\":\"")
      val () = _hex_digits(r, names, name_at, name_at + name_size)
      val () = put(r, "\",\"store\":")
      val () = _put_flag(r, (case+ method of
        | $Z.Stored() => true
        | $Z.Deflated() => false): bool)
      val () = put(r, ",\"data\":")
    in
      case+ outcome of
      | ~Kept() => let
          val () = put(r, "true}")
        in _entries(directory, archive, f, z, names, chunk, c, rest, i + 1, r) end
      | ~NotInflated() => let
          val () = put(r, "false}")
        in _entries(directory, archive, f, z, names, chunk, c, rest, i + 1, r) end
      | ~DataNotRead(e) => let
          val () = $A.free<byte>(names)
          val () = $A.free<byte>(chunk)
          val () = $Z.zip_refs_free(rest)
        in ArchiveNotRead(e) end
      | ~DataNotWritten(e) => let
          val () = $A.free<byte>(names)
          val () = $A.free<byte>(chunk)
          val () = $Z.zip_refs_free(rest)
        in EntryNotWritten(e) end
    end

(* The entries of the archive of z bytes, whose last t are tail (test books) *)
fn _archive {dn:nat}{z:pos | z <= ARCHIVE_MOST} (directory: string dn, archive: !lent, f: !$F.fd, z: int z, r: !$B.sized_rope): unzipped = let
  val t = (if z <= 65633 then z else 65633): [t:pos | t <= z; t <= 65633] int t
  val chunk = $A.alloc<byte>(65536)
  val tail = $A.alloc<byte>(t)
  val got = _fill(f, z - t, tail, t, chunk, 65536, 0)
  val found = $Z.find_cd(tail, t, z)
  val () = $A.free<byte>(tail)
in
  case+ found of
  | ~$R.none() => let
      val () = $A.free<byte>(chunk)
    in
      case+ got of
      | ~Filled() => NoDirectory()
      | ~NotFilled(e) => ArchiveNotRead(e)
    end
  | ~$R.some(found_directory) => let
      val s = $Z.cd_size(found_directory)
      val at = $Z.cd_offset(found_directory)
    in
      case+ got of
      | ~NotFilled(e) => let
          val ~$Z.zip_cd_mk(_, _, _) = found_directory
          val () = $A.free<byte>(chunk)
        in ArchiveNotRead(e) end
      | ~Filled() =>
        if s > 1048576 then let
          val ~$Z.zip_cd_mk(_, _, _) = found_directory
          val () = $A.free<byte>(chunk)
        in DirectoryTooLong() end
        else let
          val names = $A.alloc<byte>(s)
          val got = _fill(f, at, names, s, chunk, 65536, 0)
          val refs = $Z.cd_refs(names, found_directory, z)
          val ~$Z.zip_cd_mk(_, _, _) = found_directory
        in
          case+ refs of
          | ~$R.none() => let
              val () = $A.free<byte>(names)
              val () = $A.free<byte>(chunk)
            in
              case+ got of
              | ~Filled() => DirectoryBroken()
              | ~NotFilled(e) => ArchiveNotRead(e)
            end
          | ~$R.some(entries) =>
            (case+ got of
             | ~Filled() => _entries(directory, archive, f, z, names, chunk, 65536, entries, 0, r)
             | ~NotFilled(e) => let
                 val () = $A.free<byte>(names)
                 val () = $A.free<byte>(chunk)
                 val () = $Z.zip_refs_free(entries)
               in ArchiveNotRead(e) end)
        end
    end
end

fn _opened {dn:nat} (directory: string dn, archive: !lent, r: !$B.sized_rope): unzipped = let
  val+ Lent(_, name, n) = archive
in
  case+ $F.file_open(name, n, $F.ReadOnly(), $F.OpenExisting(), 0) of
  | ~$R.err(e) => ArchiveNotRead(e)
  | ~$R.ok(f) => let
      val outcome = (case+ $F.fd_size(f) of
        | ~$R.err(e) => ArchiveNotRead(e)
        | ~$R.ok(z) =>
          if z <= 0 then NoDirectory()
          else if z > 1073741824 then ArchiveNotRead($F.FileTooLarge())
          else _archive(directory, archive, f, z, r)): unzipped
      val () = $R.discard<int><$F.io_error>($F.file_close(f))
    in outcome end
end

implement unzip (directory, archive, r) =
  case+ archive of
  | ~PathTooLong() => ArchiveNotRead($F.InvalidFilename())
  | ~PathMade(a, n) => let
      val @(frozen, borrowed) = $A.freeze<byte>(a)
      val lent_archive = Lent(frozen, borrowed, n)
      val () = put(r, "[")
      val outcome = _opened(directory, lent_archive, r)
      val () = put(r, "]\n")
      val () = _lent_free(lent_archive)
    in outcome end
