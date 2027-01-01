(* ocf -- what the old maker wrote of EPUB's container format (OCF 3.3): a font masked as section 4.1.2 says, written here
   independently of the app's, and META-INF/encryption.xml of section 4.1 (keyword: test books) *)

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use builder as B
#use sha256 as SHA

staload "text.sats"
staload "blob.sats"

#pub datavtype masked =
  | Masked of blob
  | NoKey of ()

(* The font with its first 1040 bytes xored with the SHA-1 of the identifier without its white space, 20 bytes going round; no key
   when nothing is left of the identifier or it is over 4096 bytes (test books) *)
#pub fun mask_idpf (data: !blob, identifier: !text): masked

(* The font with its first 1024 bytes xored with the 16 bytes of the identifier's UUID (urn:uuid:, its dashes taken out); no key
   when it is not 32 hexadecimal digits (test books) *)
#pub fun mask_adobe (data: !blob, identifier: !text): masked

(* An encrypted resource, its URI and the algorithm's, as encryption.xml lists it (test books) *)
#pub datavtype encrypted(int) =
  | EncryptedNil(0) of ()
  | {k:nat} EncryptedCons(k + 1) of (text, text, encrypted(k))

(* META-INF/encryption.xml for the resources; key_info (an ADEPT resource's, say) is inside the first EncryptedData's, and
   namespaces are more attributes of the root, each as it is written (test books) *)
#pub fun put_encryption_xml {k:nat} (r: !$B.sized_rope, items: !encrypted(k), key_info: !text, namespaces: !text): void

fun _free_encrypted {k:nat} .<k>. (items: encrypted(k)): void =
  case+ items of
  | ~EncryptedNil() => ()
  | ~EncryptedCons(uri, algorithm, rest) => let
      val () = text_free(uri)
      val () = text_free(algorithm)
    in _free_encrypted(rest) end

#pub fun encrypted_free {k:nat} (items: encrypted(k)): void

implement encrypted_free (items) = _free_encrypted(items)

fun _items {k:nat} .<k>. (r: !$B.sized_rope, items: !encrypted(k), key_info: !text, first: bool): void =
  case+ items of
  | EncryptedNil() => ()
  | EncryptedCons(uri, algorithm, rest) => let
      val () = put(r, "  <enc:EncryptedData>\n    <enc:EncryptionMethod Algorithm=\"")
      val () = put_text(r, algorithm)
      val () = put(r, "\"/>\n")
      val () = (if first then (if text_len(key_info) > 0 then let
          val () = put(r, "    ")
          val () = put_text(r, key_info)
        in put(r, "\n") end else ()) else ()): void
      val () = put(r, "    <enc:CipherData><enc:CipherReference URI=\"")
      val () = put_text(r, uri)
      val () = put(r, "\"/></enc:CipherData>\n  </enc:EncryptedData>\n")
    in _items(r, rest, key_info, false) end

implement put_encryption_xml (r, items, key_info, namespaces) = let
  val () = put(r, "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<encryption xmlns=\"urn:oasis:names:tc:opendocument:xmlns:container\" xmlns:enc=\"http://www.w3.org/2001/04/xmlenc#\"")
  val () = put_text(r, namespaces)
  val () = put(r, ">\n")
  val () = _items(r, items, key_info, true)
in put(r, "</encryption>") end

(* The bytes of the blob, the first count xored with the key, which goes round; the rest as they are (test books) *)
fun _xor_chunk {l:agz}{c:pos}{n:nat | n <= c}{lk:agz}{kn:pos}{i:nat | i <= n}{j:nat | j < kn} .<n - i>.
  (r: !$B.sized_rope, a: !$A.arr(byte, l, c), n: int n, key: !$A.arr(byte, lk, kn), kn: int kn, i: int i, j: int j, left: int): @(int, [m:nat | m < kn] int m) =
  if i >= n then @(left, j)
  else let
    val v = byte2int0($A.get<byte>(a, i))
  in
    if left > 0 then let
      val k = byte2int0($A.get<byte>(key, j))
      val () = put_low(r, g0uint2int_uint_int(g0int2uint_int_uint(v) lxor g0int2uint_int_uint(k)))
      val next = (if j + 1 >= kn then 0 else j + 1): [m:nat | m < kn] int m
    in _xor_chunk(r, a, n, key, kn, i + 1, next, left - 1) end
    else let
      val () = put_low(r, v)
    in _xor_chunk(r, a, n, key, kn, i + 1, j, 0) end
  end

(* The position of the key goes on across chunks, so it is counted from what has been masked: j is the amount done mod kn *)
fun _xor_chunks {k:nat}{lk:agz}{kn:pos}{j:nat | j < kn} .<k>.
  (r: !$B.sized_rope, cs: !$B.rope_sized_list(k), key: !$A.arr(byte, lk, kn), kn: int kn, j: int j, left: int): void =
  case+ cs of
  | $B.rope_sized_nil() => ()
  | $B.rope_sized_cons(a, n, rest) => let
      val @(after, j1) = _xor_chunk(r, a, n, key, kn, 0, j, left)
    in _xor_chunks(r, rest, key, kn, j1, after) end

fn _masked {lk:agz}{kn:pos} (data: !blob, key: !$A.arr(byte, lk, kn), kn: int kn, count: int): blob = let
  val r = $B.sized_rope_create()
  val () = (case+ data of
    | Blob(cs, _) => _xor_chunks(r, cs, key, kn, 0, count)): void
in blob_of_rope(r) end

fun _strip {l,lc:agz}{c:pos}{n:pos | n <= c; n <= 4096}{i:nat | i <= n}{kept:nat | kept <= i} .<n - i>.
  (a: !$A.arr(byte, l, c), n: int n, clean: !$A.arr(byte, lc, n), i: int i, kept: int kept): [count:nat | count <= n] int count =
  if i >= n then kept
  else let
    val b = $A.get<byte>(a, i)
    val v = byte2int0(b)
  in
    if v = 32 || v = 9 || v = 13 || v = 10 then _strip(a, n, clean, i + 1, kept)
    else let
      val () = $A.set<byte>(clean, kept, b)
    in _strip(a, n, clean, i + 1, kept + 1) end
  end

implement mask_idpf (data, identifier) =
  case+ identifier of
  | Text(a, n) =>
    if n <= 0 then NoKey()
    else if n > 4096 then NoKey()
    else let
      val clean = $A.alloc<byte>(n)
      val kept = _strip(a, n, clean, 0, 0)
    in
      if kept <= 0 then let val () = $A.free<byte>(clean) in NoKey() end
      else let
        val key = $A.alloc<byte>(20)
        val @(frozen, bytes) = $A.freeze<byte>(clean)
        val () = $SHA.sha1_digest(bytes, kept, key)
        val () = $A.drop<byte>(frozen, bytes)
        val () = $A.free<byte>($A.thaw<byte>(frozen))
        val out = _masked(data, key, 20, 1040)
        val () = $A.free<byte>(key)
      in Masked(out) end
    end

fn _hex_value (c: int): int =
  if c < 48 then ~1 else if c <= 57 then c - 48 else if c < 97 then (if c >= 65 then (if c <= 70 then c - 55 else ~1) else ~1)
  else if c <= 102 then c - 87 else ~1

(* key[kept, 16) from the digits of a[i, n), dashes passed over; how many bytes it got, and ~1 when a digit is none (test books) *)
fun _uuid {l,lk:agz}{c:pos}{n:nat | n <= c}{i:nat | i <= n}{done:nat | done <= 16} .<n - i>.
  (a: !$A.arr(byte, l, c), n: int n, key: !$A.arr(byte, lk, 16), i: int i, done: int done, pending: int, half: bool): int =
  if i >= n then (if half then ~1 else done)
  else let
    val c = byte2int0($A.get<byte>(a, i))
  in
    if c = 45 then _uuid(a, n, key, i + 1, done, pending, half)
    else let
      val d = _hex_value(c)
    in
      if d < 0 then ~1
      else if ~half then _uuid(a, n, key, i + 1, done, d * 16, true)
      else if done >= 16 then ~1
      else let
        val () = $A.set<byte>(key, done, $A.int2byte($AR.low_byte(pending + d)))
      in _uuid(a, n, key, i + 1, done + 1, 0, false) end
    end
  end

(* Where the UUID begins: after the last colon, else at the start (test books) *)
fun _after_colon {l:agz}{c:pos}{n:nat | n <= c}{i:nat | i <= n}{s:nat | s <= n} .<n - i>.
  (a: !$A.arr(byte, l, c), n: int n, i: int i, start: int s): [t:nat | t <= n] int t =
  if i >= n then start
  else if byte2int0($A.get<byte>(a, i)) = 58 then _after_colon(a, n, i + 1, i + 1)
  else _after_colon(a, n, i + 1, start)

implement mask_adobe (data, identifier) =
  case+ identifier of
  | Text(a, n) => let
      val key = $A.alloc<byte>(16)
      val from = _after_colon(a, n, 0, 0)
      val got = _uuid(a, n, key, from, 0, 0, false)
    in
      if got = 16 then let
        val out = _masked(data, key, 16, 1024)
        val () = $A.free<byte>(key)
      in Masked(out) end
      else let val () = $A.free<byte>(key) in NoKey() end
    end
