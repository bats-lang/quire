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

#pub datavtype data_made =
  | DataMade of blob
  | DataNotMade of text

(* The bytes a description value names; when it names none, why not (test books) *)
#pub fun data_of (v: !value_v): data_made

(* The number i when it is from lo to hi, as an index of those bounds; any other number is a number in them that is not i, so the caller
   compares the two (test books) *)
fun _mint {lo,hi:nat | lo <= hi} .<hi - lo>. (i: int, lo: int lo, hi: int hi): [n:nat | lo <= n; n <= hi] int n =
  if lo >= hi then lo
  else let
    val mid = lo + (hi - lo) / 2
  in
    if i <= mid then _mint(i, lo, mid) else _mint(i, mid + 1, hi)
  end

fn _reason {sn:nat | sn <= 1000} (why: string sn): data_made = let
  val b = $B.create()
  val () = $B.bput(b, why)
  val @(a, n) = $B.into_arr(b)
in DataNotMade(Text(a, n)) end

fn _blob_of_text (t: !text): blob = let
  val r = $B.sized_rope_create()
  val () = put_text(r, t)
in blob_of_rope(r) end

fn _hex_digit (c: int): int =
  if c >= 48 then (if c <= 57 then c - 48 else (if c >= 97 then (if c <= 102 then c - 87 else ~1) else ~1)) else ~1

fun _hex_bytes {l:agz}{c:pos}{n:nat | n <= c}{i:nat | i <= n} .<n - i>.
  (r: !$B.sized_rope, a: !$A.arr(byte, l, c), n: int n, i: int i): bool =
  if i + 1 >= n then i >= n
  else let
    val high = _hex_digit(byte2int0($A.get<byte>(a, i)))
    val low = _hex_digit(byte2int0($A.get<byte>(a, i + 1)))
  in
    if high < 0 then false
    else if low < 0 then false
    else let val () = put_low(r, high * 16 + low) in _hex_bytes(r, a, n, i + 2) end
  end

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
  val kind = field_text(v, "kind", "solid")
  val w0 = field_int(v, "width", 0)
  val h0 = field_int(v, "height", 0)
  val w = _mint(w0, 1, 8191)
  val h = _mint(h0, 1, 65535)
  val red0 = field_int(v, "red", 40)
  val green0 = field_int(v, "green", 90)
  val blue0 = field_int(v, "blue", 160)
  val red = _mint(red0, 0, 255)
  val green = _mint(green0, 0, 255)
  val blue = _mint(blue0, 0, 255)
in
  if w <> w0 then let val () = text_free(kind) in _reason("a png's width is 1 to 8191") end
  else if h <> h0 then let val () = text_free(kind) in _reason("a png's height is 1 to 65535") end
  else if text_is(kind, "noise") then let val () = text_free(kind) in DataMade(png_noise(w, h)) end
  else if text_is(kind, "ink") then let val () = text_free(kind) in DataMade(png_ink(w, h)) end
  else if text_is(kind, "solid") then
    (if red <> red0 then let val () = text_free(kind) in _reason("a colour's channel is 0 to 255") end
     else if green <> green0 then let val () = text_free(kind) in _reason("a colour's channel is 0 to 255") end
     else if blue <> blue0 then let val () = text_free(kind) in _reason("a colour's channel is 0 to 255") end
     else let val () = text_free(kind) in DataMade(png_solid(w, h, red, green, blue)) end)
  else let val () = text_free(kind) in _reason("a png's kind is solid, noise or ink") end
end

fn _wav (v: !value_v): data_made = let
  val n0 = field_int(v, "samples", ~1)
  val n = _mint(n0, 0, 16777216)
in
  if n <> n0 then _reason("a wav's samples are 0 to 16777216") else DataMade(wav_silent(n))
end

fn _random (v: !value_v): data_made = let
  val n0 = field_int(v, "count", ~1)
  val n = _mint(n0, 0, 16777216)
  val seed = field_int(v, "seed", 0)
in
  if n <> n0 then _reason("a run of random bytes is 0 to 16777216 long")
  else DataMade(random_bytes(n, (if seed = 0 then 0x9e3779b9u else g0int2uint_int_uint(seed))))
end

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

(* The pieces of a list one after another; fuel is how many lists may hold lists (test books) *)
fun _pieces {k,n,i:nat | i <= n} .<k, n - i + 1>. (list: !value_v, i: int i, n: int n, r: !$B.sized_rope, fuel: int k): bool =
  if i >= n then true
  else let
    val item = list_item(list, i)
    val made = _data(item, fuel)
    val () = value_free(item)
  in
    case+ made of
    | ~DataNotMade(why) => let val () = text_free(why) in false end
    | ~DataMade(b) => let
        val () = put_blob(r, b)
        val () = blob_free(b)
      in _pieces(list, i + 1, n, r, fuel) end
  end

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
      val made = (
        if value_is_text(hex) then (case+ hex of VText(t) => _hex(t) | _ => _reason("unreachable"))
        else if ~value_is_null(png) then _png(png)
        else if ~value_is_null(wav) then _wav(wav)
        else if ~value_is_null(random) then _random(random)
        else if value_is_text(file) then (case+ file of VText(t) => _file(t) | _ => _reason("unreachable"))
        else if ~value_is_null(concat) then let
          val r = $B.sized_rope_create()
          val ok = _pieces(concat, 0, list_length(concat), r, f1)
          val b = blob_of_rope(r)
        in
          if ok then DataMade(b)
          else let val () = blob_free(b) in _reason("a piece of a description's bytes is not bytes") end
        end
        else _reason("bytes are a text or an object of hex, png, wav, random, file or concat")): data_made
      val () = value_free(hex)
      val () = value_free(png)
      val () = value_free(wav)
      val () = value_free(random)
      val () = value_free(file)
      val () = value_free(concat)
    in made end
  | _ => _reason("bytes are a text or an object")

implement data_of (v) = _data(v, 4)
