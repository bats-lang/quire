(* data -- the bytes a description names: a text, hexadecimal digits, a PNG, a WAV, pseudo-random bytes, a file, or several of them in a row
   (keyword: test books) *)

#include "share/atspre_staload.hats"

#use array as A
#use builder as B

staload "text.sats"
staload "blob.sats"
staload "media.sats"
staload "value.sats"
staload "files.sats"
staload "zip.sats"
staload "ocf.sats"

#pub datavtype data_made =
  | DataMade of blob
  | DataNotMade of text

(* The bytes a description value names; when it names none, why not (test books) *)
#pub fun data_of (v: !value_v): data_made

(* How an archive entry of a description is kept: a claimed method and what it claims, else damaged, else stored when asked or a
   directory, else deflated (test books) *)
#pub fun entry_kind (why: &refusal >> _, v: !value_v): @(zip_kind, zip_method)

(* The quirks of an archive entry of a description (test books) *)
#pub fun entry_quirks (why: &refusal >> _, v: !value_v): zip_quirks

implement entry_kind (why, v) = let
  val claimed = field(v, "method")
  val claims = not(value_is_null(claimed))
  val method = value_int(why, claimed, "method", 0)
  val method = counted(why, method, 65535, "method")
  val () = value_free(claimed)
in
  if claims then @(ZipClaimed(), method)
  else if field_is_true(v, "damaged") then @(ZipDamaged(), 0)
  else if field_is_true(v, "store") then @(ZipStored(), 0)
  else if field_is_true(v, "directory") then @(ZipStored(), 0)
  else @(ZipDeflated(), 0)
end

fn _reason {sn:nat | sn <= 1000} (reason: string sn): data_made = DataNotMade(text_of_string(reason))

(* What was made, unless something it was made of was refused (test books) *)
fn _unless (why: refusal, made: data_made): data_made =
  case+ why of
  | ~NotRefused() => made
  | ~Refused(reason) => let
      val () = (case+ made of
        | ~DataMade(b) => blob_free(b)
        | ~DataNotMade(later) => text_free(later)): void
    in DataNotMade(reason) end

fn _zip_sizes (why: &refusal >> _, v: !value_v): zip_sizes = let
  val zip64 = field_is_true(v, "zip64")
  val descriptor = field_text(why, v, "descriptor", "none")
  val none = text_is(descriptor, "none")
  val signed = text_is(descriptor, "signed")
  val bare = text_is(descriptor, "bare")
  val () = text_free(descriptor)
in
  if none then (if zip64 then SizesZip64() else SizesBefore())
  else if zip64 then let val () = refuse(why, "an entry has a descriptor or is in ZIP64 form, not both") in SizesZip64() end
  else if signed then SizesAfter()
  else if bare then SizesAfterBare()
  else let val () = refuse(why, "an entry's descriptor is signed or bare") in SizesBefore() end
end

fn _zip_crc (why: &refusal >> _, v: !value_v): zip_crc = let
  val given = field(v, "crc")
  val read = value_number(why, given, "crc")
  val () = value_free(given)
in
  case+ read of
  | ~NoNumber() => CrcOfData()
  | ~NumberRead(c) =>
    if c >= 0 then CrcClaimed(g0int2uint_int_uint(c))
    else let val () = refuse(why, "a claimed crc is a number from 0") in CrcOfData() end
end

fn _zip_local_name (why: &refusal >> _, v: !value_v): zip_local_name =
  if field_present(v, "localName") then let
    val t = field_text(why, v, "localName", "")
    val () = (if length_fits(t) then () else refuse(why, "a name in the archive is over 65535 bytes")): void
  in LocalName(t) end
  else SameName()

(* An extra field of a description: timestamp, unix, sizes, or an object of its id and how many zero bytes it has (test books) *)
fn _zip_extra (why: &refusal >> _, v: !value_v): zip_extra =
  case+ v of
  | VText(t) =>
    if text_is(t, "timestamp") then ExtraTimestamp()
    else if text_is(t, "unix") then ExtraUnix()
    else if text_is(t, "sizes") then ExtraSizes()
    else let val () = refuse(why, "an extra field's name is timestamp, unix or sizes") in ExtraSizes() end
  | VObject(_) => let
      val id0 = field_int(why, v, "id", ~1)
      val id = counted(why, id0, 65535, "id")
      val zeros0 = field_int(why, v, "zeros", 0)
      val zeros = counted(why, zeros0, 65535, "zeros")
    in ExtraOther(id, zeros) end
  | _ => let val () = refuse(why, "an extra field is a name or an object of id and zeros") in ExtraSizes() end

fun _zip_extras {n,i:nat | i <= n} .<n - i>. (why: &refusal >> _, list: !items_v(n), i: int i, n: int n): zip_extras(n - i) =
  if i >= n then ExtrasNil()
  else let
    val item = item_at(list, i)
    val extra = _zip_extra(why, item)
    val () = value_free(item)
  in ExtrasCons(extra, _zip_extras(why, list, i + 1, n)) end

fn _header_extras {kn:nat | kn <= 1000} (why: &refusal >> _, v: !value_v, key: string kn): zip_extras_v = let
  val @(list, n) = field_items(why, v, key)
  val extras = _zip_extras(why, list, 0, n)
  val () = items_free(list)
  val () = (if extras_fit(extras) then () else refuse(why, "the extra fields of a header are over 65535 bytes")): void
in extras end

implement entry_quirks (why, v) = let
  val sizes = _zip_sizes(why, v)
  val flag = (if field_is_true(v, "utf8") then NameUtf8() else NameUnflagged()): zip_name_flag
  val crc = _zip_crc(why, v)
  val holds = (if field_is_true(v, "directory") then HoldsDirectory() else HoldsFile()): zip_holds
  val local_name = _zip_local_name(why, v)
  val local_extras = _header_extras(why, v, "localExtras")
  val central_extras = _header_extras(why, v, "centralExtras")
in ZipQuirks(sizes, flag, crc, holds, local_name, local_extras, central_extras) end

(* How the archive of a description ends (test books) *)
fn _zip_ending (why: &refusal >> _, v: !value_v): zip_ending = let
  val comment = field_text(why, v, "comment", "")
  val () = (if length_fits(comment) then () else refuse(why, "an archive's comment is over 65535 bytes")): void
  val form = (if field_is_true(v, "zip64End") then EndZip64() else EndPlain()): zip_end_form
in ZipEnding(form, comment) end

(* The entries of an archive of a description, or why it could not be made (test books) *)
datavtype zip_listed =
  | ZipListed of zip_entries_v
  | ZipListFailed of text

(* The resources an encryption.xml lists, each its URI and algorithm (test books) *)
fun _items {n,i:nat | i <= n} .<n - i>. (why: &refusal >> _, list: !items_v(n), i: int i, n: int n): encrypted(n - i) =
  if i >= n then EncryptedNil()
  else let
    val e = item_at(list, i)
    val uri = field_text(why, e, "uri", "")
    val algorithm = field_text(why, e, "algorithm", "")
    val () = value_free(e)
  in EncryptedCons(uri, algorithm, _items(why, list, i + 1, n)) end

fn _encryption (v: !value_v): data_made = let
  var why: refusal = NotRefused()
  val @(list, n) = field_items(why, v, "items")
  val items = _items(why, list, 0, n)
  val key_info = field_text(why, v, "keyInfo", "")
  val namespaces = field_text(why, v, "namespaces", "")
  val r = $B.sized_rope_create()
  val () = put_encryption_xml(r, items, key_info, namespaces)
  val () = encrypted_free(items)
  val () = text_free(key_info)
  val () = text_free(namespaces)
  val () = items_free(list)
in _unless(why, DataMade(blob_of_rope(r))) end

fn _blob_of_text (t: !text): blob = let
  val r = $B.sized_rope_create()
  val () = put_text(r, t)
in blob_of_rope(r) end

fun _hex_bytes {l:agz}{c:pos}{n:nat | n <= c}{i:nat | i <= n} .<n - i>.
  (r: !$B.sized_rope, a: !$A.arr(byte, l, c), n: int n, i: int i): bool =
  if i + 1 >= n then i >= n
  else
    (case+ hex_pair_of(byte2int0($A.get<byte>(a, i)), byte2int0($A.get<byte>(a, i + 1))) of
     | ~HexPair(value) => let val () = put_low(r, value) in _hex_bytes(r, a, n, i + 2) end
     | ~NoHexPair() => false)

fn _hex (t: !text): data_made =
  case+ t of
  | Text(a, n) => let
      val r = $B.sized_rope_create()
      val ok = _hex_bytes(r, a, n, 0)
      val b = blob_of_rope(r)
    in
      if ok then DataMade(b)
      else let val () = blob_free(b) in _reason("a hex text is pairs of digits 0-9 a-f") end
    end

fn _png (v: !value_v): data_made = let
  var why: refusal = NotRefused()
  val kind = field_text(why, v, "kind", "solid")
  val width = field_within(why, v, "width", 1, 8191)
  val height = field_within(why, v, "height", 1, 65535)
  val red0 = field_int(why, v, "red", 40)
  val green0 = field_int(why, v, "green", 90)
  val blue0 = field_int(why, v, "blue", 160)
  val red = bounded(red0, 0, 255)
  val green = bounded(green0, 0, 255)
  val blue = bounded(blue0, 0, 255)
  val made = (case+ width of
  | ~NumberOutside() => let
      val () = within_free(height)
      val () = text_free(kind)
    in _reason("a png's width is 1 to 8191") end
  | ~NumberWithin(w) => (case+ height of
  | ~NumberOutside() => let val () = text_free(kind) in _reason("a png's height is 1 to 65535") end
  | ~NumberWithin(h) =>
    if text_is(kind, "noise") then let val () = text_free(kind) in DataMade(png_noise(w, h)) end
    else if text_is(kind, "ink") then let val () = text_free(kind) in DataMade(png_ink(w, h)) end
    else if text_is(kind, "solid") then
      (if red <> red0 then let val () = text_free(kind) in _reason("a colour's channel is 0 to 255") end
       else if green <> green0 then let val () = text_free(kind) in _reason("a colour's channel is 0 to 255") end
       else if blue <> blue0 then let val () = text_free(kind) in _reason("a colour's channel is 0 to 255") end
       else let val () = text_free(kind) in DataMade(png_solid(w, h, red, green, blue)) end)
    else let val () = text_free(kind) in _reason("a png's kind is solid, noise or ink") end)): data_made
in _unless(why, made) end

fn _wav (v: !value_v): data_made = let
  var why: refusal = NotRefused()
  val made = (case+ field_within(why, v, "samples", 0, 16777216) of
    | ~NumberWithin(n) => DataMade(wav_silent(n))
    | ~NumberOutside() => _reason("a wav's samples are 0 to 16777216")): data_made
in _unless(why, made) end

(* The seed a description names, or the program's own when it names none (test books) *)
fn _seed (why: &refusal >> _, v: !value_v): random_seed = let
  val named = field(v, "seed")
  val read = value_number(why, named, "seed")
  val () = value_free(named)
in
  case+ read of
  | ~NoNumber() => OwnSeed()
  | ~NumberRead(i) => let
      val s = bounded(i, 1, 2147483647)
    in
      if s = i then GivenSeed(s)
      else let val () = refuse(why, "seed: a number from 1 to 2147483647 is wanted") in OwnSeed() end
    end
end

fn _random (v: !value_v): data_made = let
  var why: refusal = NotRefused()
  val count = field_within(why, v, "count", 0, 16777216)
  val seed = _seed(why, v)
  val made = (case+ count of
    | ~NumberWithin(n) => DataMade(random_bytes(n, seed))
    | ~NumberOutside() => let val () = seed_free(seed) in _reason("a run of random bytes is 0 to 16777216 long") end): data_made
in _unless(why, made) end

fn _file (t: !text): data_made = let
  val path = path_of("", "", t, "")
in
  case+ read_whole(path) of
  | ~WholeNotRead(_) => let val () = path_free(path) in _reason("a file of a description cannot be read") end
  | ~WholeRead(buf, len) => let
      val () = path_free(path)
      val r = $B.sized_rope_create()
      val whole = Text(buf, len)
      val () = put_text(r, whole)
      val () = text_free(whole)
    in DataMade(blob_of_rope(r)) end
end

(* Appends the pieces of a list one after another, or says why one is not bytes; fuel is how many lists may hold lists (test books) *)
fun _pieces {k,n,i:nat | i <= n} .<k, n - i + 1>. (list: !items_v(n), i: int i, n: int n, r: !$B.sized_rope, fuel: int k): refusal =
  if i >= n then NotRefused()
  else let
    val item = item_at(list, i)
    val made = _data(item, fuel)
    val () = value_free(item)
  in
    case+ made of
    | ~DataNotMade(why) => Refused(why)
    | ~DataMade(b) => let
        val () = put_blob(r, b)
        val () = blob_free(b)
      in _pieces(list, i + 1, n, r, fuel) end
  end

and _zip_entries {k,n,i:nat | i <= n} .<k, n - i + 1>. (list: !items_v(n), i: int i, n: int n, fuel: int k): zip_listed =
  if i >= n then ZipListed(ZipNil())
  else let
    val e = item_at(list, i)
    var why: refusal = NotRefused()
    val name = field_text(why, e, "name", "")
    val () = (if length_fits(name) then () else refuse(why, "a name in the archive is over 65535 bytes")): void
    val given = field(e, "data")
    (* a directory has no data, so a description of one has none either (test books) *)
    val bytes = (if field_is_true(e, "directory") then
        (if value_is_null(given) then DataMade(blob_of_rope($B.sized_rope_create())) else _reason("a directory entry has no data"))
      else _data(given, fuel)): data_made
    val () = value_free(given)
    val @(kind, claimed) = entry_kind(why, e)
    val quirks = entry_quirks(why, e)
    val () = value_free(e)
    val made = _unless(why, bytes)
  in
    case+ made of
    | ~DataNotMade(why) => let val () = text_free(name) val () = quirks_free(quirks) in ZipListFailed(why) end
    | ~DataMade(b) =>
      (case+ _zip_entries(list, i + 1, n, fuel) of
       | ~ZipListFailed(why) => let val () = text_free(name) val () = quirks_free(quirks) val () = blob_free(b) in ZipListFailed(why) end
       | ~ZipListed(rest) => ZipListed(ZipCons(name, kind, claimed, quirks, b, rest)))
  end

(* The archive of the entries of v's zip, ended as v says (test books) *)
and _zip {k:nat} .<k, 1>. (v: !value_v, entries: !value_v, fuel: int k): data_made =
  if fuel <= 0 then _reason("a description nests its bytes too deep")
  else let
    var why: refusal = NotRefused()
    val @(list, n) = items_of(why, entries, "zip")
    val made = (case+ _zip_entries(list, 0, n, fuel - 1) of
      | ~ZipListFailed(reason) => DataNotMade(reason)
      | ~ZipListed(es) => let
          val r = $B.sized_rope_create()
          val outcome = put_zip(r, es, _zip_ending(why, v))
          val b = blob_of_rope(r)
        in
          case+ outcome of
          | ZipPut() => DataMade(b)
          | ZipTooManyEntries() => let val () = blob_free(b) in _reason("an archive holds at most 65535 entries") end
        end): data_made
    val () = items_free(list)
  in _unless(why, made) end

and _data {k:nat} .<k, 0>. (v: !value_v, fuel: int k): data_made =
  case+ v of
  | VText(t) => DataMade(_blob_of_text(t))
  | VObject(_) =>
    if fuel <= 0 then _reason("a description nests its bytes too deep")
    else let
      val f1 = fuel - 1
      val hex = field(v, "hex")
      val png = field(v, "png")
      val wav = field(v, "wav")
      val random = field(v, "random")
      val file = field(v, "file")
      val concat = field(v, "concat")
      val zip = field(v, "zip")
      val encryption = field(v, "encryption")
      val made = (case+ hex of
        | VText(t) => _hex(t)
        | VNull() =>
          if ~value_is_null(png) then _png(png)
          else if ~value_is_null(wav) then _wav(wav)
          else if ~value_is_null(random) then _random(random)
          else (case+ file of
            | VText(t) => _file(t)
            | VNull() =>
              if ~value_is_null(concat) then let
                var why: refusal = NotRefused()
                val @(pieces, n) = items_of(why, concat, "concat")
                val r = $B.sized_rope_create()
                val joined = _pieces(pieces, 0, n, r, f1)
                val () = items_free(pieces)
              in _unless(why, _unless(joined, DataMade(blob_of_rope(r)))) end
              else if ~value_is_null(zip) then _zip(v, zip, f1)
              else if ~value_is_null(encryption) then _encryption(encryption)
              else _reason("bytes are a text or an object of hex, png, wav, random, file, concat, zip or encryption")
            | _ => _reason("file: a text is wanted"))
        | _ => _reason("hex: a text is wanted")): data_made
      val () = value_free(hex)
      val () = value_free(png)
      val () = value_free(wav)
      val () = value_free(random)
      val () = value_free(file)
      val () = value_free(concat)
      val () = value_free(zip)
      val () = value_free(encryption)
    in made end
  | _ => _reason("bytes are a text or an object")

implement data_of (v) = _data(v, 4)
