(* device -- the device's facts that end the report of a lost store (keyword: device-facts, quire#1479): the storage's
   quota and usage when the loss was found (bridge's storage_estimate), the WebView's version and the time it was last
   updated, and the app's install and last update times, its signing key's fingerprint and its id (bridge's
   package_info, Android's package manager). Each outcome of each atom is said in words of its own, the unexpected
   ones with what JS wrote down; a fact not yet answered is said as being read, and a fact the platform has no way to
   give as not on this platform. The report (notice.bats) holds the texts and puts them at its end *)

#target wasm begin

#include "share/atspre_staload.hats"
#use array as A
#use json as J
#use result as R

staload BD = "wasm.bats-packages.dev/bridge/src/decompress.sats"
staload SE = "wasm.bats-packages.dev/bridge/src/storage_estimate.sats"
staload PI = "wasm.bats-packages.dev/bridge/src/package_info.sats"

(* A fact's lines hold at most 256 KiB, so the three facts (768 KiB) always fit the report's 1 MiB after its first
   lines; what does not fit a fact is cut visibly, with CUT_SAID at its end (keyword: device-cut) *)
#define TEXT_MOST 262144
#define CUT_SAID "\n[the fact is cut here: a fact holds 256 KiB]"
#define CUT_SAID_LEN 45

(* A fact's lines as the report puts them, each after a newline: the first n bytes of the array, its whole size *)
#pub datavtype device_text = {l:agz}{n:pos | n <= 262144} DeviceText of ($A.arr(byte, l, n), int n)

#pub fn device_text_free (text: device_text): void

(* What a check of an atom's presence came to: ask it, or its words already *)
#pub datavtype device_presence =
  | DeviceAsk
  | DeviceSaid of device_text

(* The storage's line: being read; after the check of navigator.storage.estimate; after its answer *)
#pub fn device_storage_pending (): device_text
#pub fn device_storage_presence (presence: $SE.estimate_presence): device_presence
#pub fn device_storage_answer (answer: $SE.estimate_answer): device_text

(* The WebView's line, the same way, from the package-info plugin's getWebViewPackage *)
#pub fn device_webview_pending (): device_text
#pub fn device_webview_presence (presence: $PI.package_presence): device_presence
#pub fn device_webview_answer (outcome: $PI.webview_package_outcome): device_text

(* The app's four lines (installed, last updated, signing key, id), the same way, from getAppPackage *)
#pub fn device_app_pending (): device_text
#pub fn device_app_presence (presence: $PI.package_presence): device_presence
#pub fn device_app_answer (outcome: $PI.app_package_outcome): device_text

implement device_text_free (text) = let
  val ~DeviceText(bytes, _) = text
in $A.free<byte>(bytes) end

(* ============================================================
   Writing the words
   ============================================================ *)

(* Every writer below puts what fits and stops only when the line is full, so a fact that lost anything is TEXT_MOST
   bytes long, which _text_of says (keyword: device-cut) *)
fun _put_prefix {l:agz}{n:nat}{at:nat | at <= TEXT_MOST}{j:nat | j <= n} .<n - j>.
  (out: !$A.arr(byte, l, TEXT_MOST), at: int at, text: $A.text(n), n: int n, j: int j)
  : [stop:nat | at <= stop; stop <= TEXT_MOST] int stop =
  if j >= n then at
  else if at >= TEXT_MOST then at
  else let
    val () = $A.set<byte>(out, at, $A.text_get(text, j))
  in _put_prefix(out, at + 1, text, n, j + 1) end

fn _put {l:agz}{n:nat}{at:nat | at <= TEXT_MOST}
  (out: !$A.arr(byte, l, TEXT_MOST), at: int at, text: string n): [stop:nat | at <= stop; stop <= TEXT_MOST] int stop = let
  val n = g1u2i(string1_length(text))
in
  if at + n > TEXT_MOST then _put_prefix(out, at, $A.text_lit(text), n, 0)
  else let
    val () = $A.write_text(out, at, $A.text_lit(text), n)
  in at + n end
end

fun _put_array {l,b:agz}{size:nat}{count:nat | count <= size}{at:nat | at <= TEXT_MOST}{j:nat | j <= count} .<count - j>.
  (out: !$A.arr(byte, l, TEXT_MOST), at: int at, bytes: !$A.arr(byte, b, size), count: int count, j: int j)
  : [stop:nat | at <= stop; stop <= TEXT_MOST] int stop =
  if j >= count then at
  else if at >= TEXT_MOST then at
  else let
    val () = $A.set<byte>(out, at, $A.get<byte>(bytes, j))
  in _put_array(out, at + 1, bytes, count, j + 1) end

(* The digits of v without its sign, the most significant first *)
fun _put_digits {l:agz}{at:nat | at <= TEXT_MOST}{k:nat} .<k>.
  (out: !$A.arr(byte, l, TEXT_MOST), at: int at, v: int, k: int k): [stop:nat | at <= stop; stop <= TEXT_MOST] int stop = let
  val above = v / 10
  val rest = v - above * 10
  val digit = (if rest < 0 then 0 - rest else rest): int
  val at = (if k <= 0 then at else if above <> 0 then _put_digits(out, at, above, k - 1) else at): [s:nat | at <= s; s <= TEXT_MOST] int s
in
  if at < TEXT_MOST then let
    val () = $A.set<byte>(out, at, int2byte0(48 + digit))
  in at + 1 end
  else at
end

fn _put_int {l:agz}{at:nat | at <= TEXT_MOST}
  (out: !$A.arr(byte, l, TEXT_MOST), at: int at, v: int): [stop:nat | at <= stop; stop <= TEXT_MOST] int stop = let
  val at = (if v < 0 then _put(out, at, "-") else at): [s:nat | at <= s; s <= TEXT_MOST] int s
in _put_digits(out, at, v, 10) end

(* A blob's bytes, as many as there is room for *)
fn _put_blob {l:agz}{n:nat}{at:nat | at <= TEXT_MOST}
  (out: !$A.arr(byte, l, TEXT_MOST), at: int at, blob: !$BD.dblob(n)): [stop:nat | at <= stop; stop <= TEXT_MOST] int stop = let
  val n = $BD.blob_len(blob)
  val room = TEXT_MOST - at
  val count = (if n < room then n else room): [c:nat | c <= n; c <= TEXT_MOST - at] int c
in
  if count <= 0 then at
  else let
    val piece = $A.alloc<byte>(count)
    val () = $BD.blob_read(blob, 0, piece, count)
    val stop = _put_array(out, at, piece, count, 0)
    val () = $A.free<byte>(piece)
  in stop end
end

fn _put_type {l:agz}{at:nat | at <= TEXT_MOST}
  (out: !$A.arr(byte, l, TEXT_MOST), at: int at, kind: $SE.estimate_type): [stop:nat | at <= stop; stop <= TEXT_MOST] int stop =
  case+ kind of
  | $SE.TypeUndefined() => _put(out, at, "undefined")
  | $SE.TypeObject() => _put(out, at, "object")
  | $SE.TypeBoolean() => _put(out, at, "boolean")
  | $SE.TypeNumber() => _put(out, at, "number")
  | $SE.TypeBigint() => _put(out, at, "bigint")
  | $SE.TypeString() => _put(out, at, "string")
  | $SE.TypeSymbol() => _put(out, at, "symbol")
  | $SE.TypeFunction() => _put(out, at, "function")
  | $SE.TypeOther() => _put(out, at, "of no type named here")

fn _put_form {l:agz}{at:nat | at <= TEXT_MOST}
  (out: !$A.arr(byte, l, TEXT_MOST), at: int at, form: $SE.estimate_form): [stop:nat | at <= stop; stop <= TEXT_MOST] int stop =
  case+ form of
  | $SE.FormJson() => _put(out, at, "as JSON")
  | $SE.FormString() => _put(out, at, "as String of it, JSON gave none")
  | $SE.FormType() => _put(out, at, "as its type, String threw")
  | $SE.FormTypeKept() => _put(out, at, "as its type, its text could not be kept")

(* A value JS wrote down: its type, and its text as JS wrote it *)
fn _put_value {l:agz}{at:nat | at <= TEXT_MOST}
  (out: !$A.arr(byte, l, TEXT_MOST), at: int at, value: $SE.estimate_value): [stop:nat | at <= stop; stop <= TEXT_MOST] int stop = let
  val ~$SE.EstimateValue(kind, text) = value
  val at = _put(out, at, "a value of type ")
  val at = _put_type(out, at, kind)
in
  case+ text of
  | ~$SE.TextWhole(form, blob) => let
      val at = _put(out, at, ", written ")
      val at = _put_form(out, at, form)
      val at = _put(out, at, ": ")
      val stop = _put_blob(out, at, blob)
      val () = $BD.blob_free(blob)
    in stop end
  | ~$SE.TextCut(form, whole, bytes) => let
      val at = _put(out, at, ", written ")
      val at = _put_form(out, at, form)
      val at = _put(out, at, ", of ")
      val at = _put_int(out, at, whole)
      val at = _put(out, at, " bytes, the first 1 MiB kept: ")
      val stop = _put_array(out, at, bytes, 1048576, 0)
      val () = $A.free<byte>(bytes)
    in stop end
  | ~$SE.TextUndefined() => _put(out, at, ", with no text")
  | ~$SE.TextNotKept() => _put(out, at, ", whose text could not be kept")
end

(* A text JS kept with a code it never gives, or nothing *)
fn _put_raw {l:agz}{at:nat | at <= TEXT_MOST}
  (out: !$A.arr(byte, l, TEXT_MOST), at: int at, raw: $R.option($SE.estimate_raw)): [stop:nat | at <= stop; stop <= TEXT_MOST] int stop =
  case+ raw of
  | ~$R.none() => _put(out, at, "nothing")
  | ~$R.some(kept) => (case+ kept of
    | ~$SE.RawWhole(blob) => let
        val at = _put(out, at, "the text: ")
        val stop = _put_blob(out, at, blob)
        val () = $BD.blob_free(blob)
      in stop end
    | ~$SE.RawCut(whole, bytes) => let
        val at = _put(out, at, "a text of ")
        val at = _put_int(out, at, whole)
        val at = _put(out, at, " bytes, the first 1 MiB kept: ")
        val stop = _put_array(out, at, bytes, 1048576, 0)
        val () = $A.free<byte>(bytes)
      in stop end)

fn _put_package_bytes {l:agz}{at:nat | at <= TEXT_MOST}
  (out: !$A.arr(byte, l, TEXT_MOST), at: int at, text: $PI.package_bytes): [stop:nat | at <= stop; stop <= TEXT_MOST] int stop = let
  val ~$PI.PackageBytes(bytes, n) = text
  val stop = _put_array(out, at, bytes, n, 0)
  val () = $A.free<byte>(bytes)
in stop end

(* A time the package manager gave: milliseconds since 1970, as its digits *)
fn _put_time {l:agz}{at:nat | at <= TEXT_MOST}
  (out: !$A.arr(byte, l, TEXT_MOST), at: int at, time: $PI.package_bytes): [stop:nat | at <= stop; stop <= TEXT_MOST] int stop = let
  val at = _put_package_bytes(out, at, time)
in _put(out, at, " (milliseconds since 1970, as the package manager gave them)") end

fn _put_version {l:agz}{at:nat | at <= TEXT_MOST}
  (out: !$A.arr(byte, l, TEXT_MOST), at: int at, version: $PI.package_version): [stop:nat | at <= stop; stop <= TEXT_MOST] int stop =
  case+ version of
  | ~$PI.PackageVersionNone() => _put(out, at, ", with no version name")
  | ~$PI.PackageVersionEmpty() => _put(out, at, ", with an empty version name")
  | ~$PI.PackageVersionText(text) => _put_package_bytes(out, _put(out, at, " version "), text)

fn _put_message {l:agz}{at:nat | at <= TEXT_MOST}
  (out: !$A.arr(byte, l, TEXT_MOST), at: int at, message: $PI.package_message): [stop:nat | at <= stop; stop <= TEXT_MOST] int stop =
  case+ message of
  | ~$PI.PackageMessageEmpty() => _put(out, at, ", with an empty message")
  | ~$PI.PackageMessageText(text) => _put_package_bytes(out, _put(out, at, ", with the message: "), text)

fun _put_digests {l:agz}{at:nat | at <= TEXT_MOST}{k:pos} .<k>.
  (out: !$A.arr(byte, l, TEXT_MOST), at: int at, digests: $PI.package_digests(k)): [stop:nat | at <= stop; stop <= TEXT_MOST] int stop =
  case+ digests of
  | ~$PI.PackageDigestLast(digest) => _put_package_bytes(out, at, digest)
  | ~$PI.PackageDigestMore(digest, rest) => let
      val at = _put_package_bytes(out, at, digest)
    in _put_digests(out, _put(out, at, ", "), rest) end

fn _put_said {l:agz}{at:nat | at <= TEXT_MOST}
  (out: !$A.arr(byte, l, TEXT_MOST), at: int at, said: $PI.package_said): [stop:nat | at <= stop; stop <= TEXT_MOST] int stop =
  case+ said of
  | $PI.SaidAnswer() => _put(out, at, "the plugin's answer")
  | $PI.SaidRejection() => _put(out, at, "the plugin's rejection")

fn _put_field {l:agz}{at:nat | at <= TEXT_MOST}
  (out: !$A.arr(byte, l, TEXT_MOST), at: int at, field: $PI.package_field): [stop:nat | at <= stop; stop <= TEXT_MOST] int stop =
  case+ field of
  | $PI.FieldPackageName() => _put(out, at, "packageName")
  | $PI.FieldVersionName() => _put(out, at, "versionName")
  | $PI.FieldFirstInstallTime() => _put(out, at, "firstInstallTime")
  | $PI.FieldLastUpdateTime() => _put(out, at, "lastUpdateTime")
  | $PI.FieldSigningCertificates() => _put(out, at, "signingCertificatesSha256")
  | $PI.FieldWebViewPackage() => _put(out, at, "webViewPackage")
  | $PI.FieldCode() => _put(out, at, "code")
  | $PI.FieldMessage() => _put(out, at, "message")

fn _put_flaw {l:agz}{at:nat | at <= TEXT_MOST}
  (out: !$A.arr(byte, l, TEXT_MOST), at: int at, flaw: $PI.package_flaw): [stop:nat | at <= stop; stop <= TEXT_MOST] int stop =
  case+ flaw of
  | $PI.FlawMissing() => _put(out, at, " is missing")
  | $PI.FlawNotString() => _put(out, at, " is not a string")
  | $PI.FlawEmpty() => _put(out, at, " is empty")
  | $PI.FlawNotDigits() => _put(out, at, " is not decimal digits")
  | $PI.FlawNotList() => _put(out, at, " is not a list")
  | $PI.FlawNoCertificate() => _put(out, at, " lists no certificate")
  | $PI.FlawNotDigest() => _put(out, at, " has an entry that is not 64 lowercase hex digits")
  | $PI.FlawNotObject() => _put(out, at, " is neither an object nor null")
  | $PI.FlawCodeUnknown() => _put(out, at, " is one no method documents")
  | $PI.FlawCodeNotThisMethod() => _put(out, at, " is one only another method documents")

fn _put_parse_error {l:agz}{at:nat | at <= TEXT_MOST}
  (out: !$A.arr(byte, l, TEXT_MOST), at: int at, error: $J.parse_error): [stop:nat | at <= stop; stop <= TEXT_MOST] int stop = let
  val @(name, where_) = (case+ error of
    | ~$J.UnexpectedEnd(p) => @("UnexpectedEnd", p)
    | ~$J.UnexpectedByte(p) => @("UnexpectedByte", p)
    | ~$J.BadNumber(p) => @("BadNumber", p)
    | ~$J.NumberTooLong(p) => @("NumberTooLong", p)
    | ~$J.StringTooLong(p) => @("StringTooLong", p)
    | ~$J.ControlInString(p) => @("ControlInString", p)
    | ~$J.BadEscape(p) => @("BadEscape", p)
    | ~$J.BadHex(p) => @("BadHex", p)
    | ~$J.InvalidUtf8(p) => @("InvalidUtf8", p)
    | ~$J.TooDeep(p) => @("TooDeep", p)
    | ~$J.TrailingData(p) => @("TrailingData", p)): @([n:pos | n < 32] string n, int)
  val at = _put(out, at, name)
  val at = _put(out, at, " at byte ")
in _put_int(out, at, where_) end

(* What the package-info atoms did not recognise, in one line: what it was, and what JS wrote down *)
fn _put_unexpected {l:agz}{at:nat | at <= TEXT_MOST}
  (out: !$A.arr(byte, l, TEXT_MOST), at: int at, odd: $PI.package_unexpected): [stop:nat | at <= stop; stop <= TEXT_MOST] int stop = let
  val at = _put(out, at, "unexpected: ")
in
  case+ odd of
  | ~$PI.PackageNotJson(said, value) => let
      val at = _put_said(out, at, said)
      val at = _put(out, at, " is not written as JSON, it is ")
    in _put_value(out, at, value) end
  | ~$PI.PackageUnparsed(said, error, value) => let
      val at = _put_said(out, at, said)
      val at = _put(out, at, " does not parse as JSON (")
      val at = _put_parse_error(out, at, error)
      val at = _put(out, at, "), it is ")
    in _put_value(out, at, value) end
  | ~$PI.PackageNotObject(said, value) => let
      val at = _put_said(out, at, said)
      val at = _put(out, at, " is not a JSON object, it is ")
    in _put_value(out, at, value) end
  | ~$PI.PackageFieldOdd(said, field, flaw, value) => let
      val at = _put(out, at, "the field ")
      val at = _put_field(out, at, field)
      val at = _put(out, at, " of ")
      val at = _put_said(out, at, said)
      val at = _put_flaw(out, at, flaw)
      val at = _put(out, at, ", in ")
    in _put_value(out, at, value) end
  | ~$PI.PackageThrown(where_, value) => let
      val at = (case+ where_ of
        | $PI.PluginLookupThrew() => _put(out, at, "looking the package-info plugin up threw, as Quire called it, ")
        | $PI.MethodLookupThrew() => _put(out, at, "looking the plugin's method up threw ")
        | $PI.CallThrew() => _put(out, at, "the plugin's method threw ")): [s:nat | at <= s; s <= TEXT_MOST] int s
    in _put_value(out, at, value) end
  | ~$PI.PackageNoPromise(value) => let
      val at = _put(out, at, "the plugin's method gave no promise but ")
    in _put_value(out, at, value) end
  | ~$PI.PackageCodeOdd(code, raw) => let
      val at = _put(out, at, "answer code ")
      val at = _put_int(out, at, code)
      val at = _put(out, at, ", which JS never gives, kept with ")
    in _put_raw(out, at, raw) end
end

(* The words from out[0, at) as a fact's text, and the room let go; a full line, which may have lost words, ends
   with CUT_SAID in its last bytes (keyword: device-cut) *)
fn _text_of {l:agz}{at:pos | at <= TEXT_MOST} (out: $A.arr(byte, l, TEXT_MOST), at: int at): device_text = let
  val () = (if at >= TEXT_MOST then $A.write_text(out, TEXT_MOST - CUT_SAID_LEN, $A.text_lit(CUT_SAID), CUT_SAID_LEN) else ())
  val text = $A.alloc<byte>(at)
  fun copy {t:agz}{j:nat | j <= at} .<at - j>.
    (text: !$A.arr(byte, t, at), out: !$A.arr(byte, l, TEXT_MOST), j: int j): void =
    if j >= at then ()
    else let val () = $A.set<byte>(text, j, $A.get<byte>(out, j)) in copy(text, out, j + 1) end
  val () = copy(text, out, 0)
  val () = $A.free<byte>(out)
in DeviceText(text, at) end

(* A fact's line: its label (which starts with a newline), then what is put after it *)
fn _line {n:pos | n < 256} (label: string n): [l:agz] @($A.arr(byte, l, TEXT_MOST), [at:pos | at <= TEXT_MOST] int at) = let
  val out = $A.alloc<byte>(TEXT_MOST)
  val n = g1u2i(string1_length(label))
  val () = $A.write_text(out, 0, $A.text_lit(label), n)
in @(out, n) end

(* A line of a label and words alone *)
fn _said {n,w:pos | n < 256} (label: string n, words: string w): device_text = let
  val @(out, at) = _line(label)
  val at = _put(out, at, words)
in _text_of(out, at) end

(* ============================================================
   The storage's quota and usage
   ============================================================ *)

#define STORAGE_LABEL "\nStorage quota and usage: "

implement device_storage_pending () = _said(STORAGE_LABEL, "being read")

implement device_storage_presence (presence) =
  case+ presence of
  | ~$SE.EstimateAvailable() => DeviceAsk()
  | ~$SE.EstimateNotAvailable() => DeviceSaid(_said(STORAGE_LABEL, "not on this platform: there is no navigator.storage.estimate"))
  | ~$SE.EstimatePresenceThrown(value) => let
      val @(out, at) = _line(STORAGE_LABEL)
      val at = _put_value(out, _put(out, at, "unexpected: looking navigator.storage.estimate up threw, as Quire checked for it, "), value)
    in DeviceSaid(_text_of(out, at)) end
  | ~$SE.EstimatePresenceUnexpected(code, raw) => let
      val @(out, at) = _line(STORAGE_LABEL)
      val at = _put_int(out, _put(out, at, "unexpected: presence code "), code)
      val at = _put_raw(out, _put(out, at, ", which JS never gives, kept with "), raw)
    in DeviceSaid(_text_of(out, at)) end

fn _storage_words {l:agz}{at:nat | at <= TEXT_MOST}
  (out: !$A.arr(byte, l, TEXT_MOST), at: int at, answer: $SE.estimate_answer): [stop:nat | at <= stop; stop <= TEXT_MOST] int stop =
  case+ answer of
  | ~$SE.EstimateIs(usage, quota, value) => let
      val at = _put_blob(out, at, usage)
      val () = $BD.blob_free(usage)
      val at = _put(out, at, " bytes used of a quota of ")
      val at = _put_blob(out, at, quota)
      val () = $BD.blob_free(quota)
      val () = $SE.estimate_value_free(value)
    in _put(out, at, " bytes") end
  | ~$SE.EstimateRefused(value) => _put_value(out, _put(out, at, "refused, with "), value)
  | ~$SE.EstimateLookupThrown(value) =>
    _put_value(out, _put(out, at, "unexpected: looking navigator.storage.estimate up threw, as Quire called it, "), value)
  | ~$SE.EstimateThrown(value) => _put_value(out, _put(out, at, "unexpected: navigator.storage.estimate() threw "), value)
  | ~$SE.EstimateNoPromise(value) =>
    _put_value(out, _put(out, at, "unexpected: navigator.storage.estimate() gave no promise but "), value)
  | ~$SE.EstimateAnswerOdd(answered, usage, quota) => let
      val at = _put_value(out, _put(out, at, "unexpected: an answer whose usage or quota is not a whole number of bytes: the answer is "), answered)
      val at = _put_value(out, _put(out, at, "; its usage "), usage)
    in _put_value(out, _put(out, at, "; its quota "), quota) end
  | ~$SE.EstimateUsageThrown(answered, what) => let
      val at = _put_value(out, _put(out, at, "unexpected: reading the usage of the answer threw "), what)
    in _put_value(out, _put(out, at, "; the answer is "), answered) end
  | ~$SE.EstimateQuotaThrown(answered, usage, what) => let
      val at = _put_value(out, _put(out, at, "unexpected: reading the quota of the answer threw "), what)
      val at = _put_value(out, _put(out, at, "; the answer is "), answered)
    in _put_value(out, _put(out, at, "; its usage "), usage) end
  | ~$SE.EstimateUnexpected(code, first, second, third) => let
      val at = _put_int(out, _put(out, at, "unexpected: answer code "), code)
      val at = _put_raw(out, _put(out, at, ", which JS never gives, kept with "), first)
      val at = _put_raw(out, _put(out, at, "; then "), second)
    in _put_raw(out, _put(out, at, "; then "), third) end

implement device_storage_answer (answer) = let
  val @(out, at) = _line(STORAGE_LABEL)
  val at = _storage_words(out, at, answer)
in _text_of(out, at) end

(* ============================================================
   The package-info plugin: its presence, its rejections
   ============================================================ *)

(* What the check of the plugin came to, after its label (one line) *)
fn _presence_words {l:agz}{at:nat | at <= TEXT_MOST}
  (out: !$A.arr(byte, l, TEXT_MOST), at: int at, presence: $PI.package_presence): [stop:nat | at <= stop; stop <= TEXT_MOST] int stop =
  case+ presence of
  | ~$PI.PackageAvailable() => _put(out, at, "there is the package-info plugin")
  | ~$PI.PackageNotAvailable() => _put(out, at, "not on this platform: there is no package-info plugin")
  | ~$PI.PackagePresenceThrown(value) => _put_value(out, _put(out, at, "unexpected: looking the package-info plugin up threw, as Quire checked for it, "), value)
  | ~$PI.PackagePresenceUnexpected(code, raw) => let
      val at = _put_int(out, _put(out, at, "unexpected: presence code "), code)
    in _put_raw(out, _put(out, at, ", which JS never gives, kept with "), raw) end

fn _rejected {l:agz}{at:nat | at <= TEXT_MOST}
  (out: !$A.arr(byte, l, TEXT_MOST), at: int at, message: $PI.package_message, value: $SE.estimate_value)
  : [stop:nat | at <= stop; stop <= TEXT_MOST] int stop = let
  val at = _put_message(out, at, message)
in _put_value(out, _put(out, at, "; the rejection is "), value) end

fn _unimplemented {l:agz}{at:nat | at <= TEXT_MOST}
  (out: !$A.arr(byte, l, TEXT_MOST), at: int at, rejection: $R.option($SE.estimate_value)): [stop:nat | at <= stop; stop <= TEXT_MOST] int stop =
  case+ rejection of
  | ~$R.none() => _put(out, at, "not on this platform: there was no package-info plugin to call")
  | ~$R.some(value) => _put_value(out, _put(out, at, "not on this platform: the package-info plugin answered UNIMPLEMENTED, with "), value)

(* ============================================================
   The WebView's version and date
   ============================================================ *)

#define WEBVIEW_LABEL "\nWebView version and date: "

implement device_webview_pending () = _said(WEBVIEW_LABEL, "being read")

implement device_webview_presence (presence) =
  case+ presence of
  | ~$PI.PackageAvailable() => DeviceAsk()
  | ~$PI.PackageNotAvailable() => let
      val @(out, at) = _line(WEBVIEW_LABEL)
      val at = _presence_words(out, at, $PI.PackageNotAvailable())
    in DeviceSaid(_text_of(out, at)) end
  | ~$PI.PackagePresenceThrown(value) => let
      val @(out, at) = _line(WEBVIEW_LABEL)
      val at = _presence_words(out, at, $PI.PackagePresenceThrown(value))
    in DeviceSaid(_text_of(out, at)) end
  | ~$PI.PackagePresenceUnexpected(code, raw) => let
      val @(out, at) = _line(WEBVIEW_LABEL)
      val at = _presence_words(out, at, $PI.PackagePresenceUnexpected(code, raw))
    in DeviceSaid(_text_of(out, at)) end

fn _webview_words {l:agz}{at:nat | at <= TEXT_MOST}
  (out: !$A.arr(byte, l, TEXT_MOST), at: int at, outcome: $PI.webview_package_outcome): [stop:nat | at <= stop; stop <= TEXT_MOST] int stop =
  case+ outcome of
  | ~$PI.WebViewPackageIs(name, version, updated, value) => let
      val at = _put_package_bytes(out, at, name)
      val at = _put_version(out, at, version)
      val at = _put_time(out, _put(out, at, ", last updated "), updated)
      val () = $SE.estimate_value_free(value)
    in at end
  | ~$PI.WebViewPackageNone(value) => let
      val () = $SE.estimate_value_free(value)
    in _put(out, at, "none: the package manager reports no WebView package") end
  | ~$PI.WebViewPackageRefused(code, message, value) => let
      val at = (case+ code of
        | $PI.WebViewUnexpected() => _put(out, at, "refused: UNEXPECTED")
        | $PI.WebViewInvalidOptions() => _put(out, at, "refused: INVALID_OPTIONS")): [s:nat | at <= s; s <= TEXT_MOST] int s
    in _rejected(out, at, message, value) end
  | ~$PI.WebViewPackageUnimplemented(rejection) => _unimplemented(out, at, rejection)
  | ~$PI.WebViewPackageUnexpected(odd) => _put_unexpected(out, at, odd)

implement device_webview_answer (outcome) = let
  val @(out, at) = _line(WEBVIEW_LABEL)
  val at = _webview_words(out, at, outcome)
in _text_of(out, at) end

(* ============================================================
   The app's install and update times, signing key and id
   ============================================================ *)

#define APP_INSTALLED "\nApp installed: "
#define APP_UPDATED "\nApp last updated: "
#define APP_KEY "\nSigning key fingerprint: "
#define APP_ID "\nApp id: "
#define APP_ANSWER "\nApp package answer: "
#define APP_SEE "unexpected (the App package answer line says what)"

(* The three lines after the first, each with the same words *)
fn _app_rest {l:agz}{at:nat | at <= TEXT_MOST}{w:pos}
  (out: !$A.arr(byte, l, TEXT_MOST), at: int at, words: string w): [stop:nat | at <= stop; stop <= TEXT_MOST] int stop = let
  val at = _put(out, _put(out, at, APP_UPDATED), words)
  val at = _put(out, _put(out, at, APP_KEY), words)
in _put(out, _put(out, at, APP_ID), words) end

(* The four lines with the same words, after the first label *)
fn _app_same {l:agz}{at:nat | at <= TEXT_MOST}{w:pos}
  (out: !$A.arr(byte, l, TEXT_MOST), at: int at, words: string w): [stop:nat | at <= stop; stop <= TEXT_MOST] int stop =
  _app_rest(out, _put(out, at, words), words)

implement device_app_pending () = let
  val @(out, at) = _line(APP_INSTALLED)
  val at = _app_same(out, at, "being read")
in _text_of(out, at) end

implement device_app_presence (presence) =
  case+ presence of
  | ~$PI.PackageAvailable() => DeviceAsk()
  | ~$PI.PackageNotAvailable() => let
      val @(out, at) = _line(APP_INSTALLED)
      val at = _app_same(out, at, "not on this platform: there is no package-info plugin")
    in DeviceSaid(_text_of(out, at)) end
  | ~$PI.PackagePresenceThrown(value) => let
      val @(out, at) = _line(APP_INSTALLED)
      val at = _put(out, _app_same(out, at, APP_SEE), APP_ANSWER)
      val at = _presence_words(out, at, $PI.PackagePresenceThrown(value))
    in DeviceSaid(_text_of(out, at)) end
  | ~$PI.PackagePresenceUnexpected(code, raw) => let
      val @(out, at) = _line(APP_INSTALLED)
      val at = _put(out, _app_same(out, at, APP_SEE), APP_ANSWER)
      val at = _presence_words(out, at, $PI.PackagePresenceUnexpected(code, raw))
    in DeviceSaid(_text_of(out, at)) end

fn _app_words {l:agz}{at:nat | at <= TEXT_MOST}
  (out: !$A.arr(byte, l, TEXT_MOST), at: int at, outcome: $PI.app_package_outcome): [stop:nat | at <= stop; stop <= TEXT_MOST] int stop =
  case+ outcome of
  | ~$PI.AppPackageIs(name, version, installed, updated, digests, value) => let
      val at = _put_time(out, at, installed)
      val at = _put_time(out, _put(out, at, APP_UPDATED), updated)
      val at = _put_digests(out, _put(out, at, APP_KEY), digests)
      val at = _put(out, at, " (SHA-256 of each signing certificate)")
      val at = _put_package_bytes(out, _put(out, at, APP_ID), name)
      val () = $PI.package_version_free(version)
      val () = $SE.estimate_value_free(value)
    in at end
  | ~$PI.AppPackageRefused(code, message, value) => let
      val words = (case+ code of
        | $PI.AppNameNotFound() => "refused: NAME_NOT_FOUND"
        | $PI.AppUnexpected() => "refused: UNEXPECTED"
        | $PI.AppInvalidOptions() => "refused: INVALID_OPTIONS"): [w:pos | w < 64] string w
      val at = _put(out, _app_same(out, at, words), APP_ANSWER)
    in _rejected(out, _put(out, at, words), message, value) end
  | ~$PI.AppPackageUnimplemented(rejection) => (case+ rejection of
    | ~$R.none() => _app_same(out, at, "not on this platform: there was no package-info plugin to call")
    | ~$R.some(value) => let
        val at = _app_same(out, at, "not on this platform: the package-info plugin answered UNIMPLEMENTED")
        val at = _put(out, at, APP_ANSWER)
      in _unimplemented(out, at, $R.some(value)) end)
  | ~$PI.AppPackageUnexpected(odd) => let
      val at = _put(out, _app_same(out, at, APP_SEE), APP_ANSWER)
    in _put_unexpected(out, at, odd) end

implement device_app_answer (outcome) = let
  val @(out, at) = _line(APP_INSTALLED)
  val at = _app_words(out, at, outcome)
in _text_of(out, at) end

end (* #target wasm *)
