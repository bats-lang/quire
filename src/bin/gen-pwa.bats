#target native
(* gen-pwa -- generate PWA shell for quire *)

#include "share/atspre_staload.hats"

#use array as A
#use arith as AR
#use builder as B
#use file as F
#use pwa as P
#use result as R
#use str as S
#use wasm.bats-packages.dev/bridge as BR

staload "version.sats"

(* Writes what b holds to the file at name: added to its end, or in
   place of what it held (mode) *)
fn _write_file {nn:pos | nn < 256}{n:nat | n <= $B.BUILDER_CAP} (name: string nn, b: $B.builder(n), mode: $F.opening): void = let
  var path = $B.create()
  val () = $B.bput(path, name)
  val () = $B.put_char(path, 0)
  val @(path_bytes, _) = $B.to_arr(path)
  val @(path_frozen, path_borrow) = $A.freeze<byte>(path_bytes)
  val opened = $F.file_open(path_borrow, 524288, $F.WriteOnly(), mode, 420)
  val () = $A.drop<byte>(path_frozen, path_borrow)
  val () = $A.free<byte>($A.thaw<byte>(path_frozen))
  val @(content, content_len) = $B.to_arr(b)
  val @(content_frozen, content_borrow) = $A.freeze<byte>(content)
in
  case+ opened of
  | ~$R.ok(fd) => let
      val () = (if content_len > 0 then let
          val @(written, rest) = $A.borrow_split<byte>(content_frozen, content_borrow, content_len)
          val () = $R.discard<int><$F.io_error>((case+ $F.file_write(fd, written, content_len) of
            | ~$R.ok(w) => $R.ok(w) | ~$R.err(e) => $R.err(e)): $R.result(int, $F.io_error))
          val () = $A.drop<byte>(content_frozen, $A.borrow_join<byte>(content_frozen, written, rest))
        in $A.free<byte>($A.thaw<byte>(content_frozen)) end
        else let
          val () = $A.drop<byte>(content_frozen, content_borrow)
        in $A.free<byte>($A.thaw<byte>(content_frozen)) end)
    in $R.discard<int><$F.io_error>($F.file_close(fd)) end
  | ~$R.err(_) => let
      val () = $A.drop<byte>(content_frozen, content_borrow)
    in $A.free<byte>($A.thaw<byte>(content_frozen)) end
end

(* Appends to the Android project's android-release.gradle (which
   build-android.sh appends to the app's build.gradle) the version of the
   commit built from (#219): versionName is the version About shows, and
   versionCode the commit count plus an offset (#989), so it grows from
   release to release and is the same for the same commit. Set after pwa's
   run-number version code, it is the one Gradle takes. A shallow clone
   cannot count: no versionCode block is appended and the answer is false
   (_generate then exits 1; the project pwa wrote before keeps its fallback
   code), so no wrong code is ever released *)
fn _android_version (): bool =
  case+ quire_version_code() of
  | ~VersionCodeShallow() => let
      val () = println! ("gen-pwa: the clone is shallow, so the commits cannot be counted for the Android version code; fetch the whole history (fetch-depth: 0)")
    in false end
  | ~VersionCode(code) => let
      var b = $B.create()
      val () = $B.bput(b, "\n// Appended by quire's gen-pwa: the version of the commit built from (#219)\n")
      val () = $B.bput(b, "android {\n    defaultConfig {\n        versionCode ")
      val () = $B.put_int(b, code)
      val () = $B.bput(b, "\n        versionName '")
      val () = $B.bput(b, quire_version())
      val () = $B.bput(b, " (")
      val () = $B.bput(b, quire_commit_short())
      val () = $B.bput(b, ")")
      val () = $B.bput(b, "'\n    }\n}\n")
      val () = _write_file("dist/android/android-release.gradle", b, $F.CreateOrAppend())
    in true end

(* The scheme the app is opened at: Dropbox's sign-in in the system's
   browser comes back to quire://oauth/dropbox (#184) *)
#define APP_SCHEME "quire"

(* Whether c may be a URI scheme's character (RFC 3986: a letter, then
   letters, digits, "+", "-" or "."; Android matches schemes in lower
   case only, so a letter is a lowercase one); first: its first *)
fn _scheme_char (c: char, first: bool): bool =
  if c >= 'a' && c <= 'z' then true
  else if first then false
  else if c >= '0' && c <= '9' then true
  else c = '+' || c = '-' || c = '.'

fun _scheme_from {ns:nat}{i:nat | i <= ns} .<ns - i>. (scheme: string ns, n: int ns, i: int i): bool =
  if i >= n then true
  else if ~_scheme_char(string_get_at(scheme, i), i = 0) then false
  else _scheme_from(scheme, n, i + 1)

(* Whether scheme is a URI scheme Android can match *)
fn _is_scheme {ns:nat} (scheme: string ns): bool = let
  val n = g1u2i(string1_length(scheme))
in if n <= 0 then false else _scheme_from(scheme, n, 0) end

(* The Android project's intent filters (build-android.sh adds them to
   MainActivity): pwa's, which open EPUBs and take them shared, then
   quire's own, which lets the system's browser open the app at
   APP_SCHEME's addresses (VIEW, DEFAULT, BROWSABLE: RFC 8252's
   private-use scheme). Whether the scheme is one is checked here: one
   that is not fails the build, rather than an app whose sign-in never
   comes back. *)
fn _intent_filters (): bool =
  if ~_is_scheme(APP_SCHEME) then let
    val () = println! ("gen-pwa: \"", APP_SCHEME, "\" is not a URI scheme Android can match")
  in false end
  else let
    var b = $B.create()
    val () = $P.build_intent_filters(b, "application/epub+zip")
    val () = $B.bput(b, "            <intent-filter>\n")
    val () = $B.bput(b, "                <action android:name=\"android.intent.action.VIEW\" />\n")
    val () = $B.bput(b, "                <category android:name=\"android.intent.category.DEFAULT\" />\n")
    val () = $B.bput(b, "                <category android:name=\"android.intent.category.BROWSABLE\" />\n")
    val () = $B.bput(b, "                <data android:scheme=\"")
    val () = $B.bput(b, APP_SCHEME)
    val () = $B.bput(b, "\" />\n")
    val () = $B.bput(b, "            </intent-filter>\n")
    val () = _write_file("dist/android/intent-filters.xml", b, $F.CreateOrTruncate())
  in true end

(* The page's bridge.js with the book sections (bridge's produce_bridge_app_package_info: the outside reads, keyword: outside-chain,
   the image error atom of bridge#277, the media play atom of bridge#292, kv and the outside files kept in the app's
   files, keyword: outside-copy, quire#1474, the keys of bats-outside listed for the start-up move, bridge#341, and the
   storage estimate and package info the loss report reads, keyword: device-facts, quire#1479): pwa's create_pwa writes the
   bridge without it, and the reader needs to be told which image the engine
   failed to draw, to show its manifest fallback (quire#1061).
   Written over the file pwa wrote, with the same wasm name and root *)
fn _bridge_with_image_error (): void = let
  var b = $B.create()
  val () = $BR.produce_bridge_app_package_info(b, "app.wasm", "bats-root")
in _write_file("dist/pwa/bridge.js", b, $F.CreateOrTruncate()) end

(* The path of name as the bytes file calls take: name, then a NUL *)
fn _path_of {nn:pos | nn < 256} (name: string nn): [l:agz] $A.arr(byte, l, 524288) = let
  var path = $B.create()
  val () = $B.bput(path, name)
  val () = $B.put_char(path, 0)
  val @(path_bytes, _) = $B.to_arr(path)
in path_bytes end

(* The size of the file at name, or ~1 when it cannot be had (it is
   not there) *)
fn _size_of {nn:pos | nn < 256} (name: string nn): int = let
  val path_bytes = _path_of(name)
  val @(path_frozen, path_borrow) = $A.freeze<byte>(path_bytes)
  val size = $F.file_size(path_borrow, 524288)
  val () = $A.drop<byte>(path_frozen, path_borrow)
  val () = $A.free<byte>($A.thaw<byte>(path_frozen))
in
  case+ size of
  | ~$R.ok(s) => s
  | ~$R.err(_) => ~1
end

(* The owner's execute bit of a file's mode (S_IXUSR, 0100) *)
#define OWNER_EXECUTE 64

(* Whether the file at name is executable by its owner (the mode
   build-android.sh is written with is 0755) *)
fn _is_executable {nn:pos | nn < 256} (name: string nn): bool = let
  val path_bytes = _path_of(name)
  val @(path_frozen, path_borrow) = $A.freeze<byte>(path_bytes)
  val mode = $F.file_mode(path_borrow, 524288)
  val () = $A.drop<byte>(path_frozen, path_borrow)
  val () = $A.free<byte>($A.thaw<byte>(path_frozen))
in
  case+ mode of
  | ~$R.ok(m) => (m / OWNER_EXECUTE) % 2 = 1
  | ~$R.err(_) => false
end

(* Whether needle begins at i or after it in the first k bytes of hay *)
fun _find_from {l:agz}{n:pos}{k:nat | k <= n}{lp:agz}{np:pos}{i:nat | i <= k + 1} .<k + 1 - i>.
  (hay: !$A.arr(byte, l, n), k: int k, needle: !$A.borrow(byte, lp, np), np: int np, i: int i): bool =
  if i + np > k then false
  else if $S.match_at_arr(hay, i, needle, np) then true
  else _find_from(hay, k, needle, np, i + 1)

(* The bytes of a file _file_has reads (the files checked are a few hundred bytes) *)
#define FILE_HAS_READ 65536

(* Whether the file at name holds needle in its first FILE_HAS_READ bytes *)
fn _file_has {nn:pos | nn < 256}{np:pos | np < 256} (name: string nn, needle: string np): bool = let
  val path_bytes = _path_of(name)
  val @(path_frozen, path_borrow) = $A.freeze<byte>(path_bytes)
  val opened = $F.file_open(path_borrow, 524288, $F.ReadOnly(), $F.OpenExisting(), 0)
  val () = $A.drop<byte>(path_frozen, path_borrow)
  val () = $A.free<byte>($A.thaw<byte>(path_frozen))
  val np = g1u2i(string1_length(needle))
  val needle_bytes = $A.alloc<byte>(np)
  val () = $A.write_text(needle_bytes, 0, $A.text_lit(needle), np)
  val @(needle_frozen, needle_borrow) = $A.freeze<byte>(needle_bytes)
  val hay: [l:agz] $A.arr(byte, l, FILE_HAS_READ) = $A.alloc<byte>(FILE_HAS_READ)
  val found = (case+ opened of
    | ~$R.ok(fd) => let
        val got = $F.file_read(fd, hay, FILE_HAS_READ)
        val () = $R.discard<int><$F.io_error>($F.file_close(fd))
      in
        case+ got of
        | ~$R.ok(k) => _find_from(hay, k, needle_borrow, np, 0)
        | ~$R.err(_) => false
      end
    | ~$R.err(_) => false): bool
  val () = $A.free<byte>(hay)
  val () = $A.drop<byte>(needle_frozen, needle_borrow)
  val () = $A.free<byte>($A.thaw<byte>(needle_frozen))
in found end

(* Says what is wrong when ok is not true *)
fn _expect (ok: bool, what: string): bool =
  if ok then true
  else let val () = println! ("gen-pwa: ", what) in false end

(* What generating wrote is there, each missing piece said, so no workflow step tests the output again (#1198) *)
fn _verify (): bool = let
  val page = _expect(_size_of("dist/pwa/index.html") >= 0, "dist/pwa/index.html is missing")
  val bridge = _expect(_size_of("dist/pwa/bridge.js") >= 0, "dist/pwa/bridge.js is missing")
  val wasm = _expect(_size_of("dist/pwa/app.wasm") >= 0, "dist/pwa/app.wasm is missing")
  val icon_small = _expect(_size_of("dist/pwa/icon-192.png") > 0, "dist/pwa/icon-192.png is missing or empty")
  val icon_large = _expect(_size_of("dist/pwa/icon-512.png") > 0, "dist/pwa/icon-512.png is missing or empty")
  val script = _expect(_is_executable("dist/android/build-android.sh"), "dist/android/build-android.sh is missing or not executable")
  val app_id = _expect(_file_has("dist/android/capacitor.config.json", "\"appId\": \"dev.middlefield.quire\""),
    "dist/android/capacitor.config.json does not name the appId dev.middlefield.quire")
  val epub = _expect(_file_has("dist/android/intent-filters.xml", "android:mimeType=\"application/epub+zip\""),
    "dist/android/intent-filters.xml does not open application/epub+zip")
in page && bridge && wasm && icon_small && icon_large && script && app_id && epub end

(* The PWA and the Android project, generated from the app's build *)
fn _generate (): void = let
  (* The bundled fonts (the stylesheet names them) and the app's icons,
     copied next to the page: each path followed by a NUL (the array
     starts zeroed) *)
  val f1 = "assets/fonts/literata-latin.woff2"
  val f2 = "assets/fonts/literata-italic-latin.woff2"
  val f3 = "assets/fonts/inter-latin.woff2"
  val f4 = "assets/icons/icon-192.png"
  val f5 = "assets/icons/icon-512.png"
  val f6 = "assets/fonts/atkinson-400-normal.woff2"
  val f7 = "assets/fonts/atkinson-700-normal.woff2"
  val f8 = "assets/fonts/atkinson-400-italic.woff2"
  val f9 = "assets/fonts/atkinson-700-italic.woff2"
  (* the icons' face (style.bats's _fonts) *)
  val f10 = "assets/fonts/material-symbols-subset.woff2"
  (* the math face (book_rules.bats, keyword: math font): the OpenType MATH table Chromium needs, unmodified *)
  val f11 = "assets/fonts/latinmodern-math.otf"
  val n1 = g1u2i(string1_length(f1))
  val n2 = g1u2i(string1_length(f2))
  val n3 = g1u2i(string1_length(f3))
  val n4 = g1u2i(string1_length(f4))
  val n5 = g1u2i(string1_length(f5))
  val n6 = g1u2i(string1_length(f6))
  val n7 = g1u2i(string1_length(f7))
  val n8 = g1u2i(string1_length(f8))
  val n9 = g1u2i(string1_length(f9))
  val n10 = g1u2i(string1_length(f10))
  val n11 = g1u2i(string1_length(f11))
  val n = n1 + n2 + n3 + n4 + n5 + n6 + n7 + n8 + n9 + n10 + n11 + 11
  val assets = $A.alloc<byte>(n)
  val () = $A.write_text(assets, 0, $A.text_lit(f1), n1)
  val () = $A.write_text(assets, n1 + 1, $A.text_lit(f2), n2)
  val () = $A.write_text(assets, n1 + n2 + 2, $A.text_lit(f3), n3)
  val () = $A.write_text(assets, n1 + n2 + n3 + 3, $A.text_lit(f4), n4)
  val () = $A.write_text(assets, n1 + n2 + n3 + n4 + 4, $A.text_lit(f5), n5)
  val p6 = n1 + n2 + n3 + n4 + n5 + 5
  val () = $A.write_text(assets, p6, $A.text_lit(f6), n6)
  val () = $A.write_text(assets, p6 + n6 + 1, $A.text_lit(f7), n7)
  val () = $A.write_text(assets, p6 + n6 + n7 + 2, $A.text_lit(f8), n8)
  val () = $A.write_text(assets, p6 + n6 + n7 + n8 + 3, $A.text_lit(f9), n9)
  val () = $A.write_text(assets, p6 + n6 + n7 + n8 + n9 + 4, $A.text_lit(f10), n10)
  val () = $A.write_text(assets, p6 + n6 + n7 + n8 + n9 + n10 + 5, $A.text_lit(f11), n11)
  (* installed, the system opens EPUBs with it and shares them with it *)
  val () = $P.create_pwa_opening("Quire", "dev.bats.quire",
    "dist/release/quire.wasm", "app.wasm", "dist/pwa",
    assets, n, n, "application/epub+zip", ".epub")
  val () = _bridge_with_image_error()
  val () = $A.free<byte>(assets)
  val () = println! ("PWA generated in dist/pwa/")
  (* The Capacitor project around it; its id is the one Quire is
     published under on Google Play. It opens EPUBs, and is shared
     them; and it is opened at quire:// addresses, as Dropbox's sign-in
     in the system's browser comes back (quire://oauth/dropbox): its
     intent filters are written again, with that scheme's. The locked
     form: its build-android.sh installs from scripts/android/pnpm-lock.yaml
     (copied beside it by check.yml), keyword: android lock. The minimum
     SDK level is 29, Android 10: below it the WebView may not decode JPEG XL
     (keyword: android min-sdk, #1092, #1061; pwa#308 is the form) *)
  val () = $P.create_android_locked_min_sdk("Quire", "dev.middlefield.quire", "../pwa", "dist/android", "application/epub+zip", 29)
  val versioned = _android_version()
in
  if ~versioned then exit(1)
  else if ~_intent_filters() then exit(1)
  else if _verify() then println! ("Android project generated in dist/android/")
  else exit(1)
end

(* `gen-pwa test [--timings <dir>] [-- <playwright args>]` runs the e2e
   suite against the generated dist/pwa (pwa's test_run, bats-lang/pwa#82:
   served at a port the kernel picks, one run a machine slot, the
   @serial tests alone first); anything else generates *)
implement main0 () =
  if $P.test_wanted() then let
    val status = $P.test_run()
  in if status <> 0 then exit_void(status) else () end
  else _generate()
