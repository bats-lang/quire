(* clients: the pure parts of sync-clients, the OAuth client IDs of scripts/sync-clients.env (keyword: sync clients) *)

#include "share/atspre_staload.hats"

#use array as A

(* The longest value of a client ID that is read: an ID of either provider is far shorter (keyword: sync clients) *)
#pub stadef GOOGLE_ID_MAX = 512
#pub stadef DROPBOX_KEY_MAX = 64

(* The byte at p of the first m bytes of src, 0 outside them *)
#pub fn peek {l:agz}{n:pos}{m:nat | m <= n}{p:int}
  (src: !$A.borrow(byte, l, n), p: int p, m: int m): int

implement peek (src, p, m) =
  if p < 0 then 0
  else if p >= m then 0
  else byte2int0($A.read<byte>(src, p))

(* The first newline of src[p, m), or m *)
fun line_end {l:agz}{n:pos}{m:nat | m <= n}{p:nat | p <= m} .<m - p>.
  (src: !$A.borrow(byte, l, n), p: int p, m: int m): [r:nat | p <= r; r <= m] int r =
  if p >= m then p
  else if peek(src, p, m) = 10 then p
  else line_end(src, p + 1, m)

(* Whether src at p holds the ks bytes of key from i on and then "=" *)
fun key_at {l:agz}{n:pos}{m:nat | m <= n}{p:int}{ks:nat}{i:nat | i <= ks} .<ks - i>.
  (src: !$A.borrow(byte, l, n), m: int m, p: int p, key: string ks, ks: int ks, i: int i): bool =
  if i >= ks then peek(src, p + ks, m) = 61
  else if peek(src, p + i, m) = char2int0(string_get_at(key, i)) then key_at(src, m, p, key, ks, i + 1)
  else false

(* The value of the first line of src[0, m) that starts with "key=", as its bytes [a, b) up to the
   line's end; (m, m) when no line does (an empty value, which no ID is) *)
#pub fn client_value {l:agz}{n:pos}{m:nat | m <= n}{ks:nat}
  (src: !$A.borrow(byte, l, n), m: int m, key: string ks): [a,b:nat | a <= b; b <= m] @(int a, int b)

fun value_from {l:agz}{n:pos}{m:nat | m <= n}{ks:nat}{p:nat | p <= m} .<m - p>.
  (src: !$A.borrow(byte, l, n), m: int m, key: string ks, ks: int ks, p: int p): [a,b:nat | a <= b; b <= m] @(int a, int b) =
  if p >= m then @(m, m)
  else let
    val e = line_end(src, p, m)
  in
    if key_at(src, m, p, key, ks, 0) then
      (if p + ks + 1 <= e then @(p + ks + 1, e) else @(e, e))
    else if e >= m then @(m, m)
    else value_from(src, m, key, ks, e + 1)
  end

implement client_value (src, m, key) = value_from(src, m, key, g1u2i(string1_length(key)), 0)

(* The first index of src[p, b) whose byte is not of the kind (0: a digit, 1: a lowercase letter or a digit), or b *)
fun run_of {l:agz}{n:pos}{b:nat | b <= n}{p:nat | p <= b} .<b - p>.
  (src: !$A.borrow(byte, l, n), p: int p, b: int b, kind: int): [r:nat | p <= r; r <= b] int r = let
  val c = peek(src, p, b)
  val digit = (c >= 48 && c <= 57): bool
  val letter = (c >= 97 && c <= 122): bool
in
  if p >= b then p
  else if digit then run_of(src, p + 1, b, kind)
  else if kind = 1 && letter then run_of(src, p + 1, b, kind)
  else p
end

(* Whether src[p, b) is the bytes of s *)
fun lit_at {l:agz}{n:pos}{b:nat | b <= n}{p:int}{ks:nat}{i:nat | i <= ks} .<ks - i>.
  (src: !$A.borrow(byte, l, n), p: int p, b: int b, s: string ks, ks: int ks, i: int i): bool =
  if i >= ks then p + ks = b
  else if peek(src, p + i, b) = char2int0(string_get_at(s, i)) then lit_at(src, p, b, s, ks, i + 1)
  else false

(* Whether src[a, b) is a Google client ID: <digits>-<lowercase letters and digits>.apps.googleusercontent.com,
   every byte of it (what GOOGLE_WEB_CLIENT_ID is) *)
#pub fn is_google_id {l:agz}{n:pos}{b:nat | b <= n}{a:nat | a <= b}
  (src: !$A.borrow(byte, l, n), a: int a, b: int b): bool

implement is_google_id (src, a, b) = let
  val d = run_of(src, a, b, 0)
in
  if d <= a then false
  else if d >= b then false
  else if peek(src, d, b) <> 45 then false
  else let
    val w = run_of(src, d + 1, b, 1)
  in
    if w <= d + 1 then false
    else lit_at(src, w, b, ".apps.googleusercontent.com", 27, 0)
  end
end

(* Whether src[a, b) is a Dropbox app key: 8 to 64 lowercase letters and digits, all of it *)
#pub fn is_dropbox_key {l:agz}{n:pos}{b:nat | b <= n}{a:nat | a <= b}
  (src: !$A.borrow(byte, l, n), a: int a, b: int b): bool

implement is_dropbox_key (src, a, b) =
  if b - a < 8 then false
  else run_of(src, a, b, 1) = b

(* Whether src[a, b) is the bytes of s (an argument of the command is a flag) *)
#pub fn bytes_are {l:agz}{n:pos}{b:nat | b <= n}{a:nat | a <= b}{ks:nat}
  (src: !$A.borrow(byte, l, n), a: int a, b: int b, s: string ks): bool

implement bytes_are (src, a, b, s) = lit_at(src, a, b, s, g1u2i(string1_length(s)), 0)

(* Whether src[a, b) is a SHA-1 fingerprint: 20 pairs of capital hex digits, joined by colons (AA:BB:...), all of it
   (what PLAY_SIGNING_SHA1 is; keyword: sync clients check) *)
#pub fn is_play_sha1 {l:agz}{n:pos}{b:nat | b <= n}{a:nat | a <= b}
  (src: !$A.borrow(byte, l, n), a: int a, b: int b): bool

fun sha1_from {l:agz}{n:pos}{b:nat | b <= n}{a:nat | a <= b}{i:nat | i <= 59} .<59 - i>.
  (src: !$A.borrow(byte, l, n), a: int a, b: int b, i: int i): bool =
  if i >= 59 then true
  else let
    val c = peek(src, a + i, b)
    val hex = ((c >= 48 && c <= 57) || (c >= 65 && c <= 70)): bool
    val colon = (c = 58): bool
    val separator = (i % 3 = 2): bool
  in
    if separator then (if colon then sha1_from(src, a, b, i + 1) else false)
    else if hex then sha1_from(src, a, b, i + 1)
    else false
  end

implement is_play_sha1 (src, a, b) = if b - a = 59 then sha1_from(src, a, b, 0) else false

(* Whether src[a, b) and src[c, e) are the same bytes *)
#pub fn same_value {l:agz}{n:pos}{b:nat | b <= n}{a:nat | a <= b}{e:nat | e <= n}{c:nat | c <= e}
  (src: !$A.borrow(byte, l, n), a: int a, b: int b, c: int c, e: int e): bool

fun same_from {l:agz}{n:pos}{b:nat | b <= n}{a:nat | a <= b}{e:nat | e <= n}{c:nat | c <= e}{k:nat | k <= b - a} .<b - a - k>.
  (src: !$A.borrow(byte, l, n), a: int a, b: int b, c: int c, e: int e, k: int k): bool =
  if a + k >= b then true
  else if peek(src, a + k, b) = peek(src, c + k, e) then same_from(src, a, b, c, e, k + 1)
  else false

implement same_value (src, a, b, c, e) = if b - a = e - c then same_from(src, a, b, c, e, 0) else false

(* What is wrong with the first of the env file's four clients that is wrong, in the order the command says them (quire#1197): 0 none,
   1 the Web client ID is no Google ID, 2 the Android one is not, 3 they are the same, 4 Play's SHA-1 is no fingerprint, 5 the Dropbox key is no key *)
#pub fn env_problem {l:agz}{n:pos}{m:nat | m <= n}
  (env: !$A.borrow(byte, l, n), m: int m): [p:nat | p <= 5] int p

implement env_problem (env, m) = let
  val @(wa, wb) = client_value(env, m, "GOOGLE_WEB_CLIENT_ID")
  val @(aa, ab) = client_value(env, m, "GOOGLE_ANDROID_CLIENT_ID")
  val @(pa, pb) = client_value(env, m, "PLAY_SIGNING_SHA1")
  val @(da, db) = client_value(env, m, "DROPBOX_CLIENT_ID")
in
  if ~is_google_id(env, wa, wb) then 1
  else if ~is_google_id(env, aa, ab) then 2
  else if same_value(env, wa, wb, aa, ab) then 3
  else if ~is_play_sha1(env, pa, pb) then 4
  else if ~is_dropbox_key(env, da, db) then 5
  else 0
end
