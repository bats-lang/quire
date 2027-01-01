(* value -- a book's description as it is read: the JSON of a description, kept as values that a lookup copies from, so the writer
   holds what it takes and frees it (keyword: test books) *)

#include "share/atspre_staload.hats"

#use array as A
#use builder as B
#use json as J
#use result as R

staload "text.sats"

#pub datavtype value(int) =
  | VNull(1) of ()
  | VBool(1) of bool
  | VInt(1) of int
  | VText(1) of text
  | {s:nat} VList(s + 1) of values(s)
  | {s:nat} VObject(s + 1) of fields(s)

and values(int) =
  | VNil(0) of ()
  | {a,b:nat} VCons(a + b + 1) of (value(a), values(b))

and fields(int) =
  | FNil(0) of ()
  | {a,b:nat} FCons(a + b + 1) of (text, value(a), fields(b))

#pub vtypedef value_v = [s:nat] value(s)

(* The value of a JSON document, or none when it is not one (test books) *)
#pub datavtype value_read =
  | ValueRead of value_v
  | ValueNotRead of ()

#pub fun value_of_json {l:agz}{n:pos} (src: !$A.borrow(byte, l, n), len: int n): value_read

#pub fun value_free (v: value_v): void

(* A copy of the value at key of an object, or null when it is no object or has no such key (test books) *)
#pub fun field {kn:nat} (v: !value_v, key: string kn): value_v

(* A copy of the value (test books) *)
#pub fun value_copy (v: !value_v): value_v

(* The text at key, or the default when it is not there or not a text (test books) *)
#pub fun field_text {kn:nat}{dn:nat | dn <= 1000} (v: !value_v, key: string kn, default: string dn): text

(* Whether the key holds a text (test books) *)
#pub fun field_has_text {kn:nat} (v: !value_v, key: string kn): bool

(* Whether the key is there and is not null or false (test books) *)
#pub fun field_is_true {kn:nat} (v: !value_v, key: string kn): bool

(* The whole number at key, or the default (test books) *)
#pub fun field_int {kn:nat} (v: !value_v, key: string kn, default: int): int

(* The number of items of a list, 0 for any other value (test books) *)
#pub fun list_length (v: !value_v): [n:nat] int n

(* A copy of the item of the list at i, or null (test books) *)
#pub fun list_item (v: !value_v, i: int): value_v

(* The text the value is, or the default (test books) *)
#pub fun value_text {dn:nat | dn <= 1000} (v: !value_v, default: string dn): text

(* The whole number the value is, or the default (test books) *)
#pub fun value_int (v: !value_v, default: int): int

(* Whether the value is a text (test books) *)
#pub fun value_is_text (v: !value_v): bool

(* Whether the value is null (test books) *)
#pub fun value_is_null (v: !value_v): bool

fn _copy_text (t: !text): text =
  case+ t of
  | Text(a, n) =>
    if n >= 1048576 then text_empty()
    else let
      val b = $A.alloc<byte>(n + 1)
      fun loop {l,m:agz}{c,d:pos}{k:nat | k <= c; k <= d}{i:nat | i <= k} .<k - i>.
        (dst: !$A.arr(byte, l, c), src: !$A.arr(byte, m, d), k: int k, i: int i): void =
        if i >= k then ()
        else let val () = $A.set<byte>(dst, i, $A.get<byte>(src, i)) in loop(dst, src, k, i + 1) end
      val () = loop(b, a, n, 0)
    in Text(b, n) end

fun _copy {sz:nat} .<sz>. (v: !value(sz)): value_v =
  case+ v of
  | VNull() => VNull()
  | VBool(b) => VBool(b)
  | VInt(i) => VInt(i)
  | VText(t) => VText(_copy_text(t))
  | VList(vs) => VList(_copy_values(vs))
  | VObject(fs) => VObject(_copy_fields(fs))

and _copy_values {sz:nat} .<sz>. (vs: !values(sz)): [m:nat] values(m) =
  case+ vs of
  | VNil() => VNil()
  | VCons(v, rest) => VCons(_copy(v), _copy_values(rest))

and _copy_fields {sz:nat} .<sz>. (fs: !fields(sz)): [m:nat] fields(m) =
  case+ fs of
  | FNil() => FNil()
  | FCons(key, v, rest) => FCons(_copy_text(key), _copy(v), _copy_fields(rest))

implement value_copy (v) = _copy(v)

fun _free {sz:nat} .<sz>. (v: value(sz)): void =
  case+ v of
  | ~VNull() => ()
  | ~VBool(_) => ()
  | ~VInt(_) => ()
  | ~VText(t) => text_free(t)
  | ~VList(vs) => _free_values(vs)
  | ~VObject(fs) => _free_fields(fs)

and _free_values {sz:nat} .<sz>. (vs: values(sz)): void =
  case+ vs of
  | ~VNil() => ()
  | ~VCons(v, rest) => let
      val () = _free(v)
    in _free_values(rest) end

and _free_fields {sz:nat} .<sz>. (fs: fields(sz)): void =
  case+ fs of
  | ~FNil() => ()
  | ~FCons(key, v, rest) => let
      val () = text_free(key)
      val () = _free(v)
    in _free_fields(rest) end

implement value_free (v) = _free(v)

(* Whether the key's text is the literal (test books) *)
fun _find {sz:nat}{kn:nat} .<sz>. (fs: !fields(sz), key: string kn): value_v =
  case+ fs of
  | FNil() => VNull()
  | FCons(name, v, rest) =>
    if text_is(name, key) then _copy(v) else _find(rest, key)

implement field (v, key) =
  case+ v of
  | VObject(fs) => _find(fs, key)
  | _ => VNull()

fn _text_or {dn:nat | dn <= 1000} (v: !value_v, default: string dn): text =
  case+ v of
  | VText(t) => _copy_text(t)
  | _ => let
      val b = $B.create()
      val () = $B.bput(b, default)
      val @(a, n) = $B.into_arr(b)
    in Text(a, n) end

implement value_text (v, default) = _text_or(v, default)

implement field_text (v, key, default) = let
  val found = field(v, key)
  val t = _text_or(found, default)
  val () = value_free(found)
in t end

implement value_is_text (v) =
  case+ v of
  | VText(_) => true
  | _ => false

implement value_is_null (v) =
  case+ v of
  | VNull() => true
  | _ => false

implement field_has_text (v, key) = let
  val found = field(v, key)
  val yes = value_is_text(found)
  val () = value_free(found)
in yes end

implement field_is_true (v, key) = let
  val found = field(v, key)
  val yes = (case+ found of
    | VNull() => false
    | VBool(b) => b
    | _ => true): bool
  val () = value_free(found)
in yes end

implement value_int (v, default) =
  case+ v of
  | VInt(i) => i
  | _ => default

implement field_int (v, key, default) = let
  val found = field(v, key)
  val i = value_int(found, default)
  val () = value_free(found)
in i end

fun _length {sz,n:nat} .<sz>. (vs: !values(sz), n: int n): [m:nat] int m =
  case+ vs of
  | VNil() => n
  | VCons(_, rest) => _length(rest, n + 1)

implement list_length (v) =
  case+ v of
  | VList(vs) => _length(vs, 0)
  | _ => 0

fun _nth {sz:nat} .<sz>. (vs: !values(sz), i: int): value_v =
  case+ vs of
  | VNil() => VNull()
  | VCons(v, rest) => if i <= 0 then _copy(v) else _nth(rest, i - 1)

implement list_item (v, i) =
  case+ v of
  | VList(vs) => _nth(vs, i)
  | _ => VNull()

(* The value of the JSON: a string is its text, a number that is a whole number that fits an int is that, any other number is null
   (the descriptions hold none), and the entries keep their order (test books) *)
fun _of_json {sz:nat} .<sz>. (j: $J.json(sz)): value_v =
  case+ j of
  | ~$J.json_null() => VNull()
  | ~$J.json_bool(b) => VBool(b)
  | ~$J.json_num(a, len, i) => let
      val () = $A.free<byte>(a)
    in
      case+ i of
      | ~$R.some(v) => VInt(v)
      | ~$R.none() => VNull()
    end
  | ~$J.json_str(a, n) => VText(Text(a, n))
  | ~$J.json_arr(l) => VList(_of_list(l))
  | ~$J.json_obj(e) => VObject(_of_entries(e))

and _of_list {sz:nat} .<sz>. (l: $J.json_list(sz)): [m:nat] values(m) =
  case+ l of
  | ~$J.json_list_nil() => VNil()
  | ~$J.json_list_cons(v, rest) => VCons(_of_json(v), _of_list(rest))

and _of_entries {sz:nat} .<sz>. (e: $J.json_entries(sz)): [m:nat] fields(m) =
  case+ e of
  | ~$J.json_entries_nil() => FNil()
  | ~$J.json_entries_cons(a, klen, v, rest) => FCons(Text(a, klen), _of_json(v), _of_entries(rest))

implement value_of_json (src, len) =
  case+ $J.parse_text(src, len) of
  | ~$R.ok(j) => ValueRead(_of_json(j))
  | ~$R.err(e) => let val _ = $J.parse_error_pos(e) in ValueNotRead() end

(* The number i when it is from lo to hi, as an index of those bounds; any other number gives a number in them that is not i, so the
   caller compares the two (test books) *)
#pub fun bounded {lo,hi:nat | lo <= hi} (i: int, lo: int lo, hi: int hi): [n:nat | lo <= n; n <= hi] int n

fun _bounded {lo,hi:nat | lo <= hi} .<hi - lo>. (i: int, lo: int lo, hi: int hi): [n:nat | lo <= n; n <= hi] int n =
  if lo >= hi then lo
  else let
    val mid = lo + (hi - lo) / 2
  in
    if i <= mid then _bounded(i, lo, mid) else _bounded(i, mid + 1, hi)
  end

implement bounded (i, lo, hi) = _bounded(i, lo, hi)

(* Whether the object has the key, null or not (test books) *)
#pub fun field_present {kn:nat} (v: !value_v, key: string kn): bool

fun _present {sz:nat}{kn:nat} .<sz>. (fs: !fields(sz), key: string kn): bool =
  case+ fs of
  | FNil() => false
  | FCons(name, _, rest) => if text_is(name, key) then true else _present(rest, key)

implement field_present (v, key) =
  case+ v of
  | VObject(fs) => _present(fs, key)
  | _ => false

(* A copy of the value at a key that is given as a text (test books) *)
#pub fun field_by (v: !value_v, key: !text): value_v

fun _find_by {sz:nat} .<sz>. (fs: !fields(sz), key: !text): value_v =
  case+ fs of
  | FNil() => VNull()
  | FCons(name, v, rest) => if text_order(name, key) = 0 then _copy(v) else _find_by(rest, key)

implement field_by (v, key) =
  case+ v of
  | VObject(fs) => _find_by(fs, key)
  | _ => VNull()

(* The value of the JSON a text holds; the text is consumed (test books) *)
#pub fun value_of_text (t: text): value_read

implement value_of_text (t) =
  case+ t of
  | ~Text(a, n) =>
    if n <= 0 then let val () = $A.free<byte>(a) in ValueNotRead() end
    else let
      val @(frozen, borrowed) = $A.freeze<byte>(a)
      val @(src, after) = $A.borrow_split<byte>(frozen, borrowed, n)
      val read = value_of_json(src, n)
      val () = $A.drop<byte>(frozen, $A.borrow_join<byte>(frozen, src, after))
      val () = $A.free<byte>($A.thaw<byte>(frozen))
    in read end
