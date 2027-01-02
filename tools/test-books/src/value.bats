(* value -- a book's description as it is read: the JSON of a description, kept as values that a lookup copies from, so the writer
   holds what it takes and frees it (keyword: test books) *)

#include "share/atspre_staload.hats"

#use array as A
#use builder as B
#use json as J
#use result as R

staload "text.sats"

(* A value, by how many nodes it has; the values of a list also by how many they are (test books) *)
#pub datavtype value(int) =
  | VNull(1) of ()
  | VBool(1) of bool
  | VInt(1) of int
  | VNumber(1) of ()
  | VText(1) of text
  | {s,n:nat} VList(s + 1) of values(s, n)
  | {s:nat} VObject(s + 1) of fields(s)

and values(int, int) =
  | VNil(0, 0) of ()
  | {a,b,n:nat} VCons(a + b + 1, n + 1) of (value(a), values(b, n))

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

(* Why what a description asks for cannot be made: the first reason met, or none so far. It is linear, so whoever makes the thing
   must ask which (test books) *)
#pub datavtype refusal =
  | NotRefused of ()
  | Refused of text

(* Refuses for the reason; a reason met before stays (test books) *)
#pub fun refuse_text (why: &refusal >> _, reason: text): void

#pub fun refuse {sn:nat | sn <= 1000} (why: &refusal >> _, reason: string sn): void

(* The text at key, or the default when the key is not there or null; any other value is refused (test books) *)
#pub fun field_text {kn:nat | kn <= 1000}{dn:nat | dn <= 1000} (why: &refusal >> _, v: !value_v, key: string kn, default: string dn): text

(* Whether the key is there and is not null or false (test books) *)
#pub fun field_is_true {kn:nat} (v: !value_v, key: string kn): bool

(* The whole number at key, or the default when the key is not there or null; any other value is refused (test books) *)
#pub fun field_int {kn:nat | kn <= 1000} (why: &refusal >> _, v: !value_v, key: string kn, default: int): int

(* The items of a list, n of them (test books) *)
#pub vtypedef items_v(n:int) = [s:nat] values(s, n)

(* A copy of the items of the list that name names and how many they are, none for null; any other value is refused (test books) *)
#pub fun items_of {kn:nat | kn <= 1000} (why: &refusal >> _, v: !value_v, name: string kn): [n:nat] @(items_v(n), int n)

(* The items of the list at key, as items_of (test books) *)
#pub fun field_items {kn:nat | kn <= 1000} (why: &refusal >> _, v: !value_v, key: string kn): [n:nat] @(items_v(n), int n)

(* As many nulls as n (test books) *)
#pub fun null_items {n:nat} (n: int n): items_v(n)

(* A copy of the item at i (test books) *)
#pub fun item_at {n,i:nat | i < n} (items: !items_v(n), i: int i): value_v

#pub fun items_free {n:nat} (items: items_v(n)): void

(* The text the value that name names is, or the default for null; any other value is refused (test books) *)
#pub fun value_text {kn:nat | kn <= 1000}{dn:nat | dn <= 1000} (why: &refusal >> _, v: !value_v, name: string kn, default: string dn): text

(* The whole number the value that name names is, or the default for null; any other value is refused (test books) *)
#pub fun value_int {kn:nat | kn <= 1000} (why: &refusal >> _, v: !value_v, name: string kn, default: int): int

(* A whole number of a description, or none where it has none (test books) *)
#pub datavtype number_read =
  | NumberRead of int
  | NoNumber of ()

(* The whole number the value that name names is, or none for null; any other value is refused (test books) *)
#pub fun value_number {kn:nat | kn <= 1000} (why: &refusal >> _, v: !value_v, name: string kn): number_read

(* A number from lo to hi, or that it is none of them (test books) *)
#pub datavtype number_within(int, int) =
  | {lo,hi,n:nat | lo <= n; n <= hi} NumberWithin(lo, hi) of int n
  | {lo,hi:nat} NumberOutside(lo, hi) of ()

#pub fun within_free {lo,hi:nat} (w: number_within(lo, hi)): void

(* The whole number at key when it is there and from lo to hi; a value that is no whole number is refused (test books) *)
#pub fun field_within {kn:nat | kn <= 1000}{lo,hi:nat | lo <= hi} (why: &refusal >> _, v: !value_v, key: string kn, lo: int lo, hi: int hi): number_within(lo, hi)

(* The number i when it is from 0 to most; any other is refused (test books) *)
#pub fun counted {kn:nat | kn <= 1000}{most:nat} (why: &refusal >> _, i: int, most: int most, name: string kn): [n:nat | n <= most] int n

(* Whether the value is null (test books) *)
#pub fun value_is_null (v: !value_v): bool

fn _copy_text (t: !text): text =
  case+ t of
  | Text(a, n) =>
    if n <= 0 then text_empty()
    else let
      val b = $A.alloc<byte>(n)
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
  | VNumber() => VNumber()
  | VText(t) => VText(_copy_text(t))
  | VList(vs) => VList(_copy_values(vs))
  | VObject(fs) => VObject(_copy_fields(fs))

and _copy_values {sz,n:nat} .<sz>. (vs: !values(sz, n)): [m:nat] values(m, n) =
  case+ vs of
  | VNil() => VNil()
  | VCons(v, rest) => VCons(_copy(v), _copy_values(rest))

and _copy_fields {sz:nat} .<sz>. (fs: !fields(sz)): [m:nat] fields(m) =
  case+ fs of
  | FNil() => FNil()
  | FCons(key, v, rest) => FCons(_copy_text(key), _copy(v), _copy_fields(rest))

fun _free {sz:nat} .<sz>. (v: value(sz)): void =
  case+ v of
  | ~VNull() => ()
  | ~VBool(_) => ()
  | ~VInt(_) => ()
  | ~VNumber() => ()
  | ~VText(t) => text_free(t)
  | ~VList(vs) => _free_values(vs)
  | ~VObject(fs) => _free_fields(fs)

and _free_values {sz,n:nat} .<sz>. (vs: values(sz, n)): void =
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

implement items_free (items) = _free_values(items)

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

implement refuse_text (why, reason) =
  case+ why of
  | Refused(_) => text_free(reason)
  | ~NotRefused() => why := Refused(reason)

implement refuse (why, reason) = refuse_text(why, text_of_string(reason))

(* Refuses what name names, for the reason (test books) *)
fn _refuse_named {kn,sn:nat | kn <= 1000; sn <= 1000} (why: &refusal >> _, name: string kn, reason: string sn): void = let
  val b = $B.create()
  val () = $B.bput(b, name)
  val () = $B.bput(b, ": ")
  val () = $B.bput(b, reason)
  val @(a, n) = $B.into_arr(b)
in refuse_text(why, Text(a, n)) end

implement value_text (why, v, name, default) =
  case+ v of
  | VText(t) => _copy_text(t)
  | VNull() => text_of_string(default)
  | _ => let
      val () = _refuse_named(why, name, "a text inside the description is wanted, not another value or bytes beside it")
    in text_empty() end

(* Refuses a v that is there and holds no keys, as its key would be taken for one that is not there (test books) *)
fn _wants_keys {kn:nat | kn <= 1000} (why: &refusal >> _, v: !value_v, key: string kn): void =
  case+ v of
  | VObject(_) => ()
  | VNull() => ()
  | _ => _refuse_named(why, key, "an object that holds it is wanted")

implement field_text (why, v, key, default) = let
  val () = _wants_keys(why, v, key)
  val found = field(v, key)
  val t = value_text(why, found, key, default)
  val () = value_free(found)
in t end

implement value_is_null (v) =
  case+ v of
  | VNull() => true
  | _ => false

implement field_is_true (v, key) = let
  val found = field(v, key)
  val yes = (case+ found of
    | VNull() => false
    | VBool(b) => b
    | _ => true): bool
  val () = value_free(found)
in yes end

implement value_number (why, v, name) =
  case+ v of
  | VInt(i) => NumberRead(i)
  | VNull() => NoNumber()
  | _ => let val () = _refuse_named(why, name, "a whole number below 2147483648 is wanted") in NoNumber() end

implement value_int (why, v, name, default) =
  case+ value_number(why, v, name) of
  | ~NumberRead(i) => i
  | ~NoNumber() => default

implement field_int (why, v, key, default) = let
  val () = _wants_keys(why, v, key)
  val found = field(v, key)
  val i = value_int(why, found, key, default)
  val () = value_free(found)
in i end

fun _length {sz,n,k:nat} .<sz>. (vs: !values(sz, n), before: int k): int (n + k) =
  case+ vs of
  | VNil() => before
  | VCons(_, rest) => _length(rest, before + 1)

implement items_of (why, v, name) =
  case+ v of
  | VList(vs) => let val n = _length(vs, 0) in @(_copy_values(vs), n) end
  | VNull() => @(VNil(), 0)
  | _ => let val () = _refuse_named(why, name, "a list is wanted") in @(VNil(), 0) end

implement field_items (why, v, key) = let
  val found = field(v, key)
  val listed = items_of(why, found, key)
  val () = value_free(found)
in listed end

fun _nulls {n,k,s:nat} .<n>. (n: int n, onto: values(s, k)): [m:nat] values(m, n + k) =
  if n <= 0 then onto else _nulls(n - 1, VCons(VNull(), onto))

implement null_items (n) = _nulls(n, VNil())

fun _nth {sz,n,i:nat | i < n} .<sz>. (vs: !values(sz, n), i: int i): value_v = let
  val+ VCons(v, rest) = vs
in
  if i <= 0 then _copy(v) else _nth(rest, i - 1)
end

implement item_at (items, i) = _nth(items, i)

(* The value of the JSON: a string is its text, a number that is a whole number that fits an int is that, any other number only
   that it is one, and the entries keep their order (test books) *)
fun _of_json {sz:nat} .<sz>. (j: $J.json(sz)): value_v =
  case+ j of
  | ~$J.json_null() => VNull()
  | ~$J.json_bool(b) => VBool(b)
  | ~$J.json_num(a, len, i) => let
      val () = $A.free<byte>(a)
    in
      case+ i of
      | ~$R.some(v) => VInt(v)
      | ~$R.none() => VNumber()
    end
  | ~$J.json_str(a, n) => VText(Text(a, n))
  | ~$J.json_arr(l) => VList(_of_list(l))
  | ~$J.json_obj(e) => VObject(_of_entries(e))

and _of_list {sz:nat} .<sz>. (l: $J.json_list(sz)): [m,n:nat] values(m, n) =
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

implement within_free (w) =
  case+ w of
  | ~NumberWithin(_) => ()
  | ~NumberOutside() => ()

implement field_within (why, v, key, lo, hi) = let
  val () = _wants_keys(why, v, key)
  val found = field(v, key)
  val read = value_number(why, found, key)
  val () = value_free(found)
in
  case+ read of
  | ~NoNumber() => NumberOutside()
  | ~NumberRead(i) => let
      val n = bounded(i, lo, hi)
    in if n = i then NumberWithin(n) else NumberOutside() end
end

implement counted (why, i, most, name) = let
  val n = bounded(i, 0, most)
in
  if n = i then n
  else let
    val b = $B.create()
    val () = $B.bput(b, name)
    val () = $B.bput(b, ": a number from 0 to ")
    val () = $B.put_int(b, most)
    val () = $B.bput(b, " is wanted")
    val @(a, len) = $B.into_arr(b)
    val () = refuse_text(why, Text(a, len))
  in n end
end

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
