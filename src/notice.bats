(* notice -- what the reader is told when something fails, and that a
   copy was made: the error banner (role alert, over both views, until
   it is dismissed) and the copy status (role status, for a moment).
   WCAG 2.2 SC 4.1.3 puts errors in an alert and success in a status;
   the copy status is apart from the Undo toast, so it never makes an
   Undo offer final *)

#target wasm begin

#include "share/atspre_staload.hats"
#use array as A
#use promise as P
#use result as R

staload "ui.sats"
staload TM = "wasm.bats-packages.dev/bridge/src/timer.sats"
staload IDB = "wasm.bats-packages.dev/bridge/src/idb.sats"
staload KV = "wasm.bats-packages.dev/bridge/src/kv.sats"
staload BD = "wasm.bats-packages.dev/bridge/src/decompress.sats"
staload BAPP = "wasm.bats-packages.dev/bridge/src/app.sats"
staload CB = "wasm.bats-packages.dev/bridge/src/clipboard.sats"
staload "version.sats"
staload "mem.sats"
staload "device.sats"
staload SE = "wasm.bats-packages.dev/bridge/src/storage_estimate.sats"
staload PI = "wasm.bats-packages.dev/bridge/src/package_info.sats"

(* Where the error banner sits: at the top of the window (the reader with
   its bars away, and before any view is shown), in the library's flow
   above its header, or under the reader's top bar. The view says it
   (banner_place_set) as it changes, instead of the stylesheet asking
   `#bats-root:has(...)`: a :has() on the root that holds the chapter is
   re-evaluated over its whole subtree at every change of the page's
   chrome, which cost 16 to 27 ms a change on a 5 MB chapter, four times a
   page turn (#423) *)
#pub datatype banner_place = BannerAtTop | BannerInLibrary | BannerUnderBars

#pub fn banner_place_set (place: banner_place): void

implement banner_place_set (place) =
  case+ place of
  | BannerAtTop() => ui_attr("error-banner", AClass, "banner")
  | BannerInLibrary() => ui_attr("error-banner", AClass, "banner in-library")
  | BannerUnderBars() => ui_attr("error-banner", AClass, "banner under-bars")

(* Where the Undo toast sits: above the reader's bottom bar, or, in the
   library, which has no bottom bar, near the foot of the window (#412).
   The view says it as it changes, as it does the banner's place *)
#pub datatype toast_place = ToastOverReader | ToastInLibrary

#pub fn toast_place_set (place: toast_place): void

implement toast_place_set (place) =
  case+ place of
  | ToastOverReader() => ui_attr("undo-toast", AClass, "toast")
  | ToastInLibrary() => ui_attr("undo-toast", AClass, "toast in-library")

(* Whether the error banner is up *)
val _banner_up = ref<bool>(false)

#define DETAILS_MAX 1048576
datavtype details =
  | NoDetails
  | {l:agz}{details_len:pos | details_len <= DETAILS_MAX} Details of ($A.arr(byte, l, DETAILS_MAX), int details_len)

fn _details_free (held: details): void =
  case+ held of
  | ~NoDetails() => ()
  | ~Details(text, _) => $A.free<byte>(text)

val _details = ref<details>(NoDetails())

fn _details_swap (held: details): details = let
  var previous: details = held
  val () = ref_exch_elt<details>(_details, previous)
in previous end

(* The banner's Copy details and Report, shown or hidden *)
fn _details_buttons (shown: bool): void = let
  val () = ui_show("error-copy", shown)
in ui_show("error-report", shown) end

(* The details of the last unexpected failure are kept after its banner
   goes (a plain error, its Dismiss, a new import), so the reader can
   still copy them from About (quire#374; Firefox keeps its troubleshooting
   information on about:support, with a Copy text to clipboard button,
   apart from whatever raised the problem, and Radiacode's and Zoho's
   Android apps attach diagnostics from their settings: a settings or
   About place, not the alert): a later failure's details replace them, and
   they are held in memory only, never stored *)
(* The failure whose report ends with the device's facts, made again as each fact is answered (keyword: device-facts,
   quire#1479): none once any other report replaces it *)
typedef failure_name = [n:pos | n < 64] string n

val _loss_reported = ref<bool>(false)
val _loss_name = ref<failure_name>("LibraryLost")

fn _details_set (held: details): void = let
  val shown = (case+ held of Details(_, _) => true | NoDetails() => false): bool
  val () = !_loss_reported := false
  val () = _details_free(_details_swap(held))
in _details_buttons(shown) end

(* Whether the details of an unexpected failure are kept *)
#pub fn notice_details_kept (): bool

implement notice_details_kept () = let
  val held = _details_swap(NoDetails())
  val kept = (case+ held of Details(_, _) => true | NoDetails() => false): bool
  val () = _details_free(_details_swap(held))
in kept end

fn _banner_show (): void = let
  val () = !_banner_up := true
in ui_show("error-banner", true) end

(* The reader's next step shows as the banner's Reopen Quire button only
   when reopening is the step *)
fn _reopen_show (shown: bool): void = ui_show("error-reopen", shown)

(* The error banner, saying text[0, text_len): a sync's result, whose
   words and next step sync makes from its own `sync_result` *)
#pub fn notice_sync_said {l:agz}{n:pos}{text_len:nat | text_len <= n; text_len < 65536}
  (text: $A.arr(byte, l, n), text_len: int text_len): void

(* The error banner, saying text[0, text_len), and Reopen Quire when
   reopen. Private: what the banner says is a failure, in words made here
   (notice_say), so a message cannot go without a next step (#360) *)
fn _error_buf_with {l:agz}{n:pos}{text_len:nat | text_len <= n; text_len < 65536}
  (text: $A.arr(byte, l, n), text_len: int text_len, reopen: bool, reported: bool): void = let
  val () = _details_buttons(reported)
  val () = _reopen_show(reopen)
  val () = ui_text_buf("error-text", text, text_len)
in _banner_show() end

fn _error_buf {l:agz}{n:pos}{text_len:nat | text_len <= n; text_len < 65536}
  (text: $A.arr(byte, l, n), text_len: int text_len, reopen: bool): void =
  _error_buf_with(text, text_len, reopen, false)

implement notice_sync_said (text, text_len) = _error_buf(text, text_len, false)

fn _put_text {l:agz}{cap:pos}{n:nat}{at:nat | at <= cap}
  (out: !$A.arr(byte, l, cap), cap: int cap, at: int at, text: string n)
  : [stop:nat | at <= stop; stop <= cap] int stop = let
  val n = g1u2i(string1_length(text))
in
  if at + n > cap then at
  else let
    val () = $A.write_text(out, at, $A.text_lit(text), n)
  in at + n end
end


fun _put_bytes {l,b:agz}{size:nat}{bytes_len:nat | bytes_len <= size}{at:nat | at <= DETAILS_MAX}{j:nat | j <= bytes_len} .<bytes_len - j>.
  (out: !$A.arr(byte, l, DETAILS_MAX), at: int at, bytes: !$A.arr(byte, b, size), bytes_len: int bytes_len, j: int j)
  : [stop:nat | at <= stop; stop <= DETAILS_MAX] int stop =
  if j >= bytes_len then at
  else if at >= DETAILS_MAX then at
  else let
    val () = $A.set<byte>(out, at, $A.get<byte>(bytes, j))
  in _put_bytes(out, at + 1, bytes, bytes_len, j + 1) end

fn _put_detail {l:agz}{n:nat}{at:nat | at <= DETAILS_MAX}
  (out: !$A.arr(byte, l, DETAILS_MAX), at: int at, text: string n)
  : [stop:nat | at <= stop; stop <= DETAILS_MAX] int stop =
  _put_text(out, DETAILS_MAX, at, text)

#pub datavtype unexpected_case =
  | {n:pos | n < 64} CaseNamed of string n
  | {n:pos | n < 64} CaseNumbered of (string n, int)
  | {n,e:pos | n < 64; e < 64} CaseUnparsed of (string n, string e, int)
  | {n,f:pos | n < 64; f < 64} CaseFlawed of (string n, string f)

#pub datavtype answer_shown =
  | NoAnswer
  | {l:agz}{size:pos}{n:nat | n <= size}{f:pos | f < 64} AnswerShown of (string f, $A.arr(byte, l, size), int n)
  | {l:agz}{size:pos}{n:nat | n <= size}{f:pos | f < 64} AnswerCut of (string f, $A.arr(byte, l, size), int n, int)

#pub fn answer_shown_free (answer: answer_shown): void

implement answer_shown_free (answer) =
  case+ answer of
  | ~NoAnswer() => ()
  | ~AnswerShown(_, bytes, _) => $A.free<byte>(bytes)
  | ~AnswerCut(_, bytes, _, _) => $A.free<byte>(bytes)

fun _digits_put {l:agz}{at:pos | at <= 12} .<at>. (out: !$A.arr(byte, l, 12), at: int at, v: int): [start:nat | start < at] int start = let
  val rest = v - (v / 10) * 10
  val digit = (if rest < 0 then 0 - rest else rest): int
  val () = $A.set<byte>(out, at - 1, int2byte0(48 + digit))
in if at <= 1 then at - 1 else if v / 10 = 0 then at - 1 else _digits_put(out, at - 1, v / 10) end

fn _put_minus {l:agz}{at:nat | at <= DETAILS_MAX}
  (out: !$A.arr(byte, l, DETAILS_MAX), at: int at, negative: bool)
  : [stop:nat | at <= stop; stop <= DETAILS_MAX] int stop =
  if negative then _put_detail(out, at, "-") else at

fn _put_number {l:agz}{at:nat | at <= DETAILS_MAX}
  (out: !$A.arr(byte, l, DETAILS_MAX), at: int at, v: int)
  : [stop:nat | at <= stop; stop <= DETAILS_MAX] int stop = let
  val digits = $A.alloc<byte>(12)
  val start = _digits_put(digits, 12, v)
  val at = _put_detail(out, at, " ")
  val at = _put_minus(out, at, v < 0)
  val stop = _put_bytes(out, at, digits, 12, start)
  val () = $A.free<byte>(digits)
in stop end

fn _put_case {l:agz}{at:nat | at <= DETAILS_MAX}
  (out: !$A.arr(byte, l, DETAILS_MAX), at: int at, which: $R.option(unexpected_case))
  : [stop:nat | at <= stop; stop <= DETAILS_MAX] int stop =
  case+ which of
  | ~$R.none() => at
  | ~$R.some(~CaseNamed(name)) => _put_detail(out, _put_detail(out, at, "\nCase: "), name)
  | ~$R.some(~CaseNumbered(name, number)) =>
    _put_number(out, _put_detail(out, _put_detail(out, at, "\nCase: "), name), number)
  | ~$R.some(~CaseFlawed(name, flaw)) =>
    _put_detail(out, _put_detail(out, _put_detail(out, _put_detail(out, at, "\nCase: "), name), ", "), flaw)
  | ~$R.some(~CaseUnparsed(name, error, place)) => let
      val at = _put_detail(out, _put_detail(out, at, "\nCase: "), name)
      val at = _put_detail(out, _put_detail(out, at, ", json: "), error)
    in _put_number(out, _put_detail(out, at, " at"), place) end

fun _key_from {b:agz}{size:nat}{n:nat | n <= size}{j:nat}{k:nat | k <= 13} .<13 - k>.
  (bytes: !$A.arr(byte, b, size), n: int n, j: int j, k: int k): bool =
  if k >= 13 then true
  else if j + k >= n then false
  else if byte2int0($A.get<byte>(bytes, j + k)) <> char2int0(string_get_at("\"accessToken\"", k)) then false
  else _key_from(bytes, n, j, k + 1)

fun _past_colon {b:agz}{size:nat}{n:nat | n <= size}{j:nat | j <= n} .<n - j>.
  (bytes: !$A.arr(byte, b, size), n: int n, j: int j): [k:nat | j <= k; k <= n] int k =
  if j >= n then j
  else let
    val c = byte2int0($A.get<byte>(bytes, j))
  in if c = 32 || c = 9 || c = 10 || c = 13 || c = 58 then _past_colon(bytes, n, j + 1) else j end

fun _string_end {b:agz}{size:nat}{n:nat | n <= size}{j:nat | j <= n} .<n - j>.
  (bytes: !$A.arr(byte, b, size), n: int n, j: int j): [k:nat | j <= k; k <= n] int k =
  if j >= n then j
  else let
    val c = byte2int0($A.get<byte>(bytes, j))
  in
    if c = 34 then j
    else if c = 92 then (if j + 2 <= n then _string_end(bytes, n, j + 2) else n)
    else _string_end(bytes, n, j + 1)
  end

fun _put_range {l,b:agz}{size:nat}{k:nat | k <= size}{at:nat | at <= DETAILS_MAX}{j:nat | j <= k} .<k - j>.
  (out: !$A.arr(byte, l, DETAILS_MAX), at: int at, bytes: !$A.arr(byte, b, size), j: int j, k: int k)
  : [stop:nat | at <= stop; stop <= DETAILS_MAX] int stop =
  if j >= k then at
  else if at >= DETAILS_MAX then at
  else let
    val () = $A.set<byte>(out, at, $A.get<byte>(bytes, j))
  in _put_range(out, at + 1, bytes, j + 1, k) end

(* An accessToken's string value is hidden: it is a credential, and
   the details are pasted into issues *)
fun _put_hiding {l,b:agz}{size:nat}{n:nat | n <= size}{at:nat | at <= DETAILS_MAX}{j:nat | j <= n} .<n - j>.
  (out: !$A.arr(byte, l, DETAILS_MAX), at: int at, bytes: !$A.arr(byte, b, size), n: int n, j: int j)
  : [stop:nat | at <= stop; stop <= DETAILS_MAX] int stop =
  if j >= n then at
  else if at >= DETAILS_MAX then at
  else if j + 13 > n then let
    val () = $A.set<byte>(out, at, $A.get<byte>(bytes, j))
  in _put_hiding(out, at + 1, bytes, n, j + 1) end
  else if ~_key_from(bytes, n, j, 0) then let
    val () = $A.set<byte>(out, at, $A.get<byte>(bytes, j))
  in _put_hiding(out, at + 1, bytes, n, j + 1) end
  else let
    val at = _put_detail(out, at, "\"accessToken\"")
    val k = _past_colon(bytes, n, j + 13)
    val at = _put_range(out, at, bytes, j + 13, k)
  in
    if k >= n then at
    else if byte2int0($A.get<byte>(bytes, k)) <> 34 then _put_hiding(out, at, bytes, n, k)
    else let
      val e = _string_end(bytes, n, k + 1)
      val at = _put_detail(out, at, "\"[hidden,")
      val at = _put_number(out, at, e - k - 1)
      val at = _put_detail(out, at, " bytes]\"")
    in if e >= n then at else _put_hiding(out, at, bytes, n, e + 1) end
  end

fn _put_answer {l:agz}{at:nat | at <= DETAILS_MAX}
  (out: !$A.arr(byte, l, DETAILS_MAX), at: int at, answer: answer_shown)
  : [stop:nat | at <= stop; stop <= DETAILS_MAX] int stop =
  case+ answer of
  | ~NoAnswer() => _put_detail(out, at, "\nAnswer: none")
  | ~AnswerShown(form, bytes, n) => let
      val at = _put_detail(out, at, "\nAnswer, ")
      val at = _put_detail(out, at, form)
      val at = _put_detail(out, at, ": ")
      val stop = _put_hiding(out, at, bytes, n, 0)
      val () = $A.free<byte>(bytes)
    in stop end
  | ~AnswerCut(form, bytes, n, whole) => let
      val at = _put_detail(out, at, "\nAnswer, ")
      val at = _put_detail(out, at, form)
      val at = _put_detail(out, at, ", cut: its first")
      val at = _put_number(out, at, n)
      val at = _put_detail(out, at, " bytes of")
      val at = _put_number(out, at, whole)
      val at = _put_detail(out, at, ": ")
      val stop = _put_hiding(out, at, bytes, n, 0)
      val () = $A.free<byte>(bytes)
    in stop end

fn _put_code {l:agz}{at:nat | at <= DETAILS_MAX}
  (out: !$A.arr(byte, l, DETAILS_MAX), at: int at, code: $R.option([c:pos | c < 64] string c))
  : [stop:nat | at <= stop; stop <= DETAILS_MAX] int stop =
  case+ code of
  | ~$R.some(name) => _put_detail(out, _put_detail(out, at, "\nCode: "), name)
  | ~$R.none() => at

fn _details_end {l:agz}{at:nat | at <= DETAILS_MAX}
  (out: !$A.arr(byte, l, DETAILS_MAX), at: int at): [stop:nat | stop <= DETAILS_MAX] int stop =
  if at < DETAILS_MAX then at
  else let
    val () = $A.write_text(out, DETAILS_MAX - 44, $A.text_lit("\n[the details are cut here: they hold 1 MiB]"), 44)
  in DETAILS_MAX end

#pub fn notice_failure {said_loc:agz}{said_size:pos}
  {said_len:nat | said_len <= said_size; said_len < 65536}{doing_len:pos | doing_len < 128}{call_len:pos | call_len < 64}{code_len:pos | code_len < 64}
  (said: $A.arr(byte, said_loc, said_size), said_len: int said_len, doing: string doing_len, call: string call_len,
   code: string code_len, answer: answer_shown): void

fn _failure_said {said_loc:agz}{said_size:pos}
  {said_len:nat | said_len <= said_size; said_len < 65536}{doing_len:pos | doing_len < 128}{call_len:pos | call_len < 64}
  (said: $A.arr(byte, said_loc, said_size), said_len: int said_len, doing: string doing_len, call: string call_len,
   which: $R.option(unexpected_case), code: $R.option([c:pos | c < 64] string c), answer: answer_shown): void = let
  val out = $A.alloc<byte>(DETAILS_MAX)
  val at = _put_detail(out, 0, "Quire ")
  val at = _put_detail(out, at, quire_version())
  val at = _put_detail(out, at, " (")
  val at = _put_detail(out, at, quire_commit_short())
  val at = _put_detail(out, at, ")")
  val at = _put_detail(out, at, "\nPlatform: ")
  val at = _put_detail(out, at, (if $BAPP.is_native_platform() then "Android app" else "web browser"))
  val at = _put_detail(out, at, "\nWhile: ")
  val at = _put_detail(out, at, doing)
  val at = _put_detail(out, at, "\nCall: ")
  val at = _put_detail(out, at, call)
  val at = _put_case(out, at, which)
  val at = _put_code(out, at, code)
  val at = _put_answer(out, at, answer)
  val at = _details_end(out, at)
  val () = (if at > 0 then _details_set(Details(out, at))
    else let val () = $A.free<byte>(out) in _details_set(NoDetails()) end)
  val () = _reopen_show(false)
  val () = ui_text_buf("error-text", said, said_len)
in _banner_show() end

implement notice_failure (said, said_len, doing, call, code, answer) =
  _failure_said(said, said_len, doing, call, $R.none(), $R.some(code), answer)

#pub fn notice_unexpected {doing_len:pos | doing_len < 128}{call_len:pos | call_len < 64}
  (doing: string doing_len, call: string call_len, which: unexpected_case, answer: answer_shown): void

implement notice_unexpected (doing, call, which, answer) = let
  val said = $A.alloc<byte>(512)
  val at = _put_text(said, 512, 0, "An unexpected error occurred while ")
  val at = _put_text(said, 512, at, doing)
  val at = _put_text(said, 512, at, ". Copy the details and post them in a report.")
in _failure_said(said, at, doing, call, $R.some(which), $R.none(), answer) end

fn _plugin_error_length {n:nat} (n: int n): [size:nat | size <= n; size <= 4096] int size =
  if n <= 4096 then n else 4096

fn _plugin_error_room {size:nat | size <= 4096} (size: int size): [room:pos | size <= room; room <= 4096] int room =
  if size > 0 then size else 1

(* The rotation lock was refused by the app's plugin: said with what to
   do (the lock is no longer offered, the details go in a report) and the
   plugin's error as it wrote it, kept in the details (none when it could
   not be written down). A refusal is not "the device cannot lock": the
   plugin said no, and what it said is the report's. *)
#pub fn notice_rotation_refused (error: $R.option([n:nat] $BD.dblob(n))): void

fn _plugin_error_shown {n:nat} (blob: $BD.dblob(n)): answer_shown = let
  val n = $BD.blob_len(blob)
  val size = _plugin_error_length(n)
  val out = $A.alloc<byte>(_plugin_error_room(size))
  val () = $BD.blob_read(blob, 0, out, size)
  val () = $BD.blob_free(blob)
in
  if size < n then AnswerCut("as the plugin wrote it", out, size, n)
  else AnswerShown("as the plugin wrote it", out, size)
end

implement notice_rotation_refused (error) = let
  val answer = (case+ error of
    | ~$R.some(blob) => _plugin_error_shown(blob)
    | ~$R.none() => NoAnswer()): answer_shown
  val said = $A.alloc<byte>(512)
  val at = _put_text(said, 512, 0, "The device refused to lock the rotation, so Lock rotation is no longer offered. Copy the details and post them in a report.")
in _failure_said(said, at, "locking the rotation", "orientation_lock_current", $R.none(), $R.some("LockRefused"), answer) end

(* A text's share came back as a failure the share sheet does not show
   (keyword: share-text-answer): said with the call and which outcome it was
   as the code, and what the platform wrote, kept in the details (none when
   it could not be written down) *)
#pub fn notice_share_failed {code_len:pos | code_len < 64} (code: string code_len, error: $R.option([n:nat] $BD.dblob(n))): void

implement notice_share_failed (code, error) = let
  val answer = (case+ error of
    | ~$R.some(blob) => _plugin_error_shown(blob)
    | ~$R.none() => NoAnswer()): answer_shown
  val said = $A.alloc<byte>(512)
  val at = _put_text(said, 512, 0, "The text could not be shared. Copy the details and post them in a report.")
in _failure_said(said, at, "sharing text", "share_text_answer", $R.none(), $R.some(code), answer) end

(* A file's share came back as a failure the share sheet does not show
   (keyword: share-file-answer): as notice_share_failed, for share_file_answer *)
#pub fn notice_file_share_failed {code_len:pos | code_len < 64} (code: string code_len, error: $R.option([n:nat] $BD.dblob(n))): void

implement notice_file_share_failed (code, error) = let
  val answer = (case+ error of
    | ~$R.some(blob) => _plugin_error_shown(blob)
    | ~$R.none() => NoAnswer()): answer_shown
  val said = $A.alloc<byte>(512)
  val at = _put_text(said, 512, 0, "The file could not be shared. Copy the details and post them in a report.")
in _failure_said(said, at, "sharing a file", "share_file_answer", $R.none(), $R.some(code), answer) end

(* Opening a browser tab came back as a failure the sign-in's status card
   does not say (keyword: tab-open-answer): as notice_share_failed, for
   browser_tab_open_answer *)
#pub fn notice_tab_open_failed {code_len:pos | code_len < 64} (code: string code_len, error: $R.option([n:nat] $BD.dblob(n))): void

implement notice_tab_open_failed (code, error) = let
  val answer = (case+ error of
    | ~$R.some(blob) => _plugin_error_shown(blob)
    | ~$R.none() => NoAnswer()): answer_shown
  val said = $A.alloc<byte>(512)
  val at = _put_text(said, 512, 0, "The sign-in page could not be opened in a browser tab. Copy the details and post them in a report.")
in _failure_said(said, at, "opening the sign-in page", "browser_tab_open_answer", $R.none(), $R.some(code), answer) end

(* A hex digit's character for 0 to 15 *)
fn _hex_char (digit: int): int =
  if digit < 10 then 48 + digit else 87 + digit

(* value divided by 16, j times *)
fun _shift_down {j:nat} .<j>. (value: int, j: int j): int =
  if j <= 0 then value else _shift_down(value / 16, j - 1)

(* value (not negative) as k hex digits, most significant first *)
fun _put_hex {l:agz}{at:nat | at <= DETAILS_MAX}{k:nat} .<k>.
  (out: !$A.arr(byte, l, DETAILS_MAX), at: int at, value: int, k: int k)
  : [stop:nat | at <= stop; stop <= DETAILS_MAX] int stop =
  if k <= 0 then at
  else if at >= DETAILS_MAX then at
  else let
    val shifted = _shift_down(value, k - 1)
    val rest = shifted - (shifted / 16) * 16
    val digit = (if rest < 0 then 0 - rest else rest): int
    val () = $A.set<byte>(out, at, int2byte0(_hex_char(digit)))
  in _put_hex(out, at + 1, value, k - 1) end

(* What is known of a stored record that could not be used. The details
   are data built here, in one place (quire#507): a field a later change
   learns (the groups lost or substituted, each one's CRC: quire#510) is
   one more field of the note and one more line of _put_note, not a
   string made where the record is read.
   No book text and no title is in a note: a book's id is a hash of its
   file, and the head is the record's first 12 bytes, which are its
   format (the magic, the kind and the versions), as a crash report
   keeps a file's header and not its content. *)
#pub datatype record_which =
  | NoteBook
  | NoteIndex

#pub datatype record_fault =
  | FaultDamaged
  | FaultNewer
  | FaultNotQuire

#pub datavtype record_note =
  | RecordNote of (record_which, int, int, record_fault, int, int, int, int, int)

(* The notes of the records the last read of the library could not use,
   as text, how many there are and how many are written (the first 16) *)
#define NOTES_KEPT 16
val _notes = ref<details>(NoDetails())
val _notes_seen = ref<int>(0)

(* Starts the notes of a read over *)
#pub fn notice_notes_clear (): void

fn _notes_swap (held: details): details = let
  var previous: details = held
  val () = ref_exch_elt<details>(_notes, previous)
in previous end

implement notice_notes_clear () = let
  val () = _details_free(_notes_swap(NoDetails()))
in !_notes_seen := 0 end

fn _put_which {l:agz}{at:nat | at <= DETAILS_MAX}
  (out: !$A.arr(byte, l, DETAILS_MAX), at: int at, which: record_which, id_high: int, id_low: int)
  : [stop:nat | at <= stop; stop <= DETAILS_MAX] int stop =
  case+ which of
  | NoteBook() => let
      val at = _put_detail(out, at, "\nBook record ")
    in _put_hex(out, _put_hex(out, at, id_high, 7), id_low, 7) end
  | NoteIndex() => _put_detail(out, at, "\nCollections record")

fn _put_fault {l:agz}{at:nat | at <= DETAILS_MAX}
  (out: !$A.arr(byte, l, DETAILS_MAX), at: int at, fault: record_fault)
  : [stop:nat | at <= stop; stop <= DETAILS_MAX] int stop =
  case+ fault of
  | FaultDamaged() => _put_detail(out, at, ": damaged")
  | FaultNewer() => _put_detail(out, at, ": written by a newer Quire")
  | FaultNotQuire() => _put_detail(out, at, ": not a Quire record")

fn _put_note {l:agz}{at:nat | at <= DETAILS_MAX}
  (out: !$A.arr(byte, l, DETAILS_MAX), at: int at, note: record_note)
  : [stop:nat | at <= stop; stop <= DETAILS_MAX] int stop =
  case+ note of
  | ~RecordNote(which, id_high, id_low, fault, length, head0, head1, head2, head3) => let
      val at = _put_which(out, at, which, id_high, id_low)
      val at = _put_fault(out, at, fault)
      val at = _put_detail(out, at, ", ")
      val at = _put_number(out, at, length)
      val at = _put_detail(out, at, " bytes, first bytes ")
      val at = _put_hex(out, at, head0, 6)
      val at = _put_hex(out, at, head1, 6)
      val at = _put_hex(out, at, head2, 6)
    in _put_hex(out, at, head3, 6) end

(* The note written after text[0, at), the notes so far *)
fn _note_appended {l:agz}{at:nat | at <= DETAILS_MAX}
  (text: $A.arr(byte, l, DETAILS_MAX), at: int at, note: record_note): details = let
  val stop = _put_note(text, at, note)
in
  if stop > 0 then Details(text, stop)
  else let val () = $A.free<byte>(text) in NoDetails() end
end

#pub fn notice_record_note (note: record_note): void

implement notice_record_note (note) = let
  val seen = !_notes_seen
  val () = !_notes_seen := seen + 1
in
  if seen >= NOTES_KEPT then (case+ note of ~RecordNote(_, _, _, _, _, _, _, _, _) => ())
  else let
    val kept = (case+ _notes_swap(NoDetails()) of
      | ~NoDetails() => _note_appended($A.alloc<byte>(DETAILS_MAX), 0, note)
      | ~Details(text, text_len) => _note_appended(text, text_len, note)): details
  in _details_free(_notes_swap(kept)) end
end

(* Where Quire runs: its words say "the browser" only in one *)
#pub datatype host =
  | InBrowser
  | InApp

fn _host (): host = if $BAPP.is_native_platform() then InApp() else InBrowser()

(* What failed. Every banner says one of these, and its words and its
   next step are made from it by two total matches (_what_put,
   remedy_of), so a failure added without either does not type-check *)
#pub datatype failure =
  | LibraryNotAdded
  | HandedBookNotAdded
  | SettingsNotRead
  | CataloguesNotRead
  | DictionariesNotRead
  | SyncStoreNotKnown
  | BookChoiceNotKnown
  | SyncAnnotationsNotKnown
  | AnnotationsNotRead
  | BookStorageFailed
  | BookReplacedElsewhere
  | PartNotRead
  | StorageFull
  | RecordFromNewerQuire
  (* what a newer Quire wrote is read, and what this one would write of it is not (keyword: newer form, quire#1632) *)
  | KeptForNewerQuire
  | RecordDamaged
  | RecordNotQuires
  | BooksNotRead
  | BooksNotReadCanSetAside
  | AsideNotRead
  | AsideIncomplete
  | DetailsDamaged
  | CollectionsNotRead
  | CollectionsNotReadCanSetAside
  | NarrationNotPlayable
  | RotationNotLockable
  | GrantNotTaken
  | GrantNoAnswer
  | TextNotCopied
  | DetailsNotCopied
  | HighlightNotSelected
  | SelectionNotEnded
  | WordsNotStored
  | WordsFull
  (* the library's records are gone and no backup was found to restore (keyword: store-restore, quire#1460) *)
  | LibraryLost

(* What failed to a file or book that has a name *)
#pub datatype named_failure =
  | NotAnEpub
  | ArchiveSplit
  | CompressionNotAllowed
  | ContainerDamaged
  | PackageMissing
  | PackageDamaged
  | ReadingNotFinished
  | NotKeptInLibrary
  | FileEmpty
  | FileNotRead
  | BookFileNotStored
  | ProtectedByAdept
  | ProtectedByLcp
  | ProtectedByFairPlay
  | ProtectedByKobo
  | ProtectedUnknown

(* The next step a banner offers: words, and for ReopenQuire a button *)
#pub datatype remedy =
  | ReopenQuire
  | LibraryScreenSays
  | ImportAgain
  | ReplaceDamagedCopy
  | OtherChapterOrReplace
  | ChooseAnotherFile
  | UpdateQuire
  | ReopenOrUpdate
  | FreeSpace
  | OpenAgain
  | ReopenForNewFile
  | RemoveGrantByHand
  | UseDeviceRotation
  | CopyByHand
  | RestoreBackup
  | SetAsideInSettings
  | SetAsideAgain
  | TryNextPhrase
  | SelectByHand
  | TapToEndSelection
  | ReadWhereItCameFrom
  | DeleteSomeWords

fn remedy_of (failed: failure): remedy =
  case+ failed of
  | LibraryNotAdded() => LibraryScreenSays()
  | HandedBookNotAdded() => LibraryScreenSays()
  | SettingsNotRead() => ReopenQuire()
  | CataloguesNotRead() => ReopenQuire()
  | DictionariesNotRead() => ReopenQuire()
  | SyncStoreNotKnown() => UpdateQuire()
  | BookChoiceNotKnown() => UpdateQuire()
  | SyncAnnotationsNotKnown() => UpdateQuire()
  | AnnotationsNotRead() => ReopenQuire()
  | BookStorageFailed() => OpenAgain()
  | BookReplacedElsewhere() => ReopenForNewFile()
  | PartNotRead() => OtherChapterOrReplace()
  | StorageFull() => FreeSpace()
  | RecordFromNewerQuire() => UpdateQuire()
  | KeptForNewerQuire() => ReopenOrUpdate()
  | RecordDamaged() => RestoreBackup()
  | RecordNotQuires() => RestoreBackup()
  | BooksNotRead() => RestoreBackup()
  | BooksNotReadCanSetAside() => SetAsideInSettings()
  | AsideNotRead() => ReopenQuire()
  | AsideIncomplete() => SetAsideAgain()
  | DetailsDamaged() => RestoreBackup()
  | CollectionsNotRead() => RestoreBackup()
  | CollectionsNotReadCanSetAside() => SetAsideInSettings()
  | NarrationNotPlayable() => TryNextPhrase()
  | RotationNotLockable() => UseDeviceRotation()
  | GrantNotTaken() => RemoveGrantByHand()
  | GrantNoAnswer() => RemoveGrantByHand()
  | TextNotCopied() => CopyByHand()
  | DetailsNotCopied() => CopyByHand()
  | HighlightNotSelected() => SelectByHand()
  | SelectionNotEnded() => TapToEndSelection()
  | WordsNotStored() => ReopenQuire()
  | WordsFull() => DeleteSomeWords()
  | LibraryLost() => RestoreBackup()

fn named_remedy_of (failed: named_failure): remedy =
  case+ failed of
  | NotAnEpub() => ChooseAnotherFile()
  | ArchiveSplit() => ChooseAnotherFile()
  | CompressionNotAllowed() => ChooseAnotherFile()
  | ContainerDamaged() => ChooseAnotherFile()
  | PackageMissing() => ChooseAnotherFile()
  | PackageDamaged() => ChooseAnotherFile()
  | ReadingNotFinished() => ImportAgain()
  | NotKeptInLibrary() => ReopenQuire()
  | FileEmpty() => ChooseAnotherFile()
  | FileNotRead() => ChooseAnotherFile()
  | BookFileNotStored() => FreeSpace()
  | ProtectedByAdept() => ReadWhereItCameFrom()
  | ProtectedByLcp() => ReadWhereItCameFrom()
  | ProtectedByFairPlay() => ReadWhereItCameFrom()
  | ProtectedByKobo() => ReadWhereItCameFrom()
  | ProtectedUnknown() => ReadWhereItCameFrom()

(* What a failure's Copy details holds, besides Quire's version and the
   platform and the failure's name (quire#507). Total, so a failure added
   without saying what its details are does not type-check
   (tests/static/reject/notice-without-details): a failure that is a
   stored thing or a book that could not be read has details; the few that
   are the platform's refusal of a request (a copy, a selection, a rotation
   lock, a grant, a narration) say they have none, and leave the details
   of the failure before them in place *)
datatype detail_source =
  | FromFailureAlone
  | FromRecordNotes
  | FromStores
  | NothingToReport

fn detail_source_of (failed: failure): detail_source =
  case+ failed of
  | LibraryNotAdded() => FromFailureAlone()
  | HandedBookNotAdded() => FromFailureAlone()
  | SettingsNotRead() => FromFailureAlone()
  | CataloguesNotRead() => FromFailureAlone()
  | DictionariesNotRead() => FromFailureAlone()
  | SyncStoreNotKnown() => FromFailureAlone()
  | BookChoiceNotKnown() => FromFailureAlone()
  | SyncAnnotationsNotKnown() => FromFailureAlone()
  | AnnotationsNotRead() => FromFailureAlone()
  | BookStorageFailed() => FromFailureAlone()
  | BookReplacedElsewhere() => FromFailureAlone()
  | PartNotRead() => FromFailureAlone()
  | StorageFull() => FromFailureAlone()
  | RecordFromNewerQuire() => FromRecordNotes()
  | KeptForNewerQuire() => FromFailureAlone()
  | RecordDamaged() => FromRecordNotes()
  | RecordNotQuires() => FromRecordNotes()
  | BooksNotRead() => FromRecordNotes()
  | BooksNotReadCanSetAside() => FromRecordNotes()
  | AsideNotRead() => FromRecordNotes()
  | AsideIncomplete() => FromRecordNotes()
  | DetailsDamaged() => FromRecordNotes()
  | CollectionsNotRead() => FromRecordNotes()
  | CollectionsNotReadCanSetAside() => FromRecordNotes()
  | NarrationNotPlayable() => NothingToReport()
  | RotationNotLockable() => NothingToReport()
  | GrantNotTaken() => NothingToReport()
  | GrantNoAnswer() => NothingToReport()
  | TextNotCopied() => NothingToReport()
  | DetailsNotCopied() => NothingToReport()
  | HighlightNotSelected() => NothingToReport()
  | SelectionNotEnded() => NothingToReport()
  | WordsNotStored() => FromFailureAlone()
  | WordsFull() => NothingToReport()
  | LibraryLost() => FromStores()

(* The failure's name in the details: the constructor's, as an issue can
   search it *)
fn _failure_name (failed: failure): [n:pos | n < 64] string n =
  case+ failed of
  | LibraryNotAdded() => "LibraryNotAdded"
  | HandedBookNotAdded() => "HandedBookNotAdded"
  | SettingsNotRead() => "SettingsNotRead"
  | CataloguesNotRead() => "CataloguesNotRead"
  | DictionariesNotRead() => "DictionariesNotRead"
  | SyncStoreNotKnown() => "SyncStoreNotKnown"
  | BookChoiceNotKnown() => "BookChoiceNotKnown"
  | SyncAnnotationsNotKnown() => "SyncAnnotationsNotKnown"
  | AnnotationsNotRead() => "AnnotationsNotRead"
  | BookStorageFailed() => "BookStorageFailed"
  | BookReplacedElsewhere() => "BookReplacedElsewhere"
  | PartNotRead() => "PartNotRead"
  | StorageFull() => "StorageFull"
  | RecordFromNewerQuire() => "RecordFromNewerQuire"
  | KeptForNewerQuire() => "KeptForNewerQuire"
  | RecordDamaged() => "RecordDamaged"
  | RecordNotQuires() => "RecordNotQuires"
  | BooksNotRead() => "BooksNotRead"
  | BooksNotReadCanSetAside() => "BooksNotReadCanSetAside"
  | AsideNotRead() => "AsideNotRead"
  | AsideIncomplete() => "AsideIncomplete"
  | DetailsDamaged() => "DetailsDamaged"
  | CollectionsNotRead() => "CollectionsNotRead"
  | CollectionsNotReadCanSetAside() => "CollectionsNotReadCanSetAside"
  | NarrationNotPlayable() => "NarrationNotPlayable"
  | RotationNotLockable() => "RotationNotLockable"
  | GrantNotTaken() => "GrantNotTaken"
  | GrantNoAnswer() => "GrantNoAnswer"
  | TextNotCopied() => "TextNotCopied"
  | DetailsNotCopied() => "DetailsNotCopied"
  | HighlightNotSelected() => "HighlightNotSelected"
  | SelectionNotEnded() => "SelectionNotEnded"
  | WordsNotStored() => "WordsNotStored"
  | WordsFull() => "WordsFull"
  | LibraryLost() => "LibraryLost"

fn _named_failure_name (failed: named_failure): [n:pos | n < 64] string n =
  case+ failed of
  | NotAnEpub() => "NotAnEpub"
  | ArchiveSplit() => "ArchiveSplit"
  | CompressionNotAllowed() => "CompressionNotAllowed"
  | ContainerDamaged() => "ContainerDamaged"
  | PackageMissing() => "PackageMissing"
  | PackageDamaged() => "PackageDamaged"
  | ReadingNotFinished() => "ReadingNotFinished"
  | NotKeptInLibrary() => "NotKeptInLibrary"
  | FileEmpty() => "FileEmpty"
  | FileNotRead() => "FileNotRead"
  | BookFileNotStored() => "BookFileNotStored"
  | ProtectedByAdept() => "ProtectedByAdept"
  | ProtectedByLcp() => "ProtectedByLcp"
  | ProtectedByFairPlay() => "ProtectedByFairPlay"
  | ProtectedByKobo() => "ProtectedByKobo"
  | ProtectedUnknown() => "ProtectedUnknown"

fn _put_number_at {l:agz}{cap:pos}{at:nat | at <= cap}
  (out: !$A.arr(byte, l, cap), cap: int cap, at: int at, v: int): [stop:nat | at <= stop; stop <= cap] int stop = let
  val digits = $A.alloc<byte>(12)
  val start = _digits_put(digits, 12, v)
  fun copy {d,o:agz}{c:pos}{j:nat | j <= 12}{k:nat | k <= c} .<12 - j>.
    (out: !$A.arr(byte, o, c), cap: int c, at: int k, digits: !$A.arr(byte, d, 12), j: int j)
    : [stop:nat | k <= stop; stop <= c] int stop =
    if j >= 12 then at
    else if at >= cap then at
    else let
      val () = $A.set<byte>(out, at, $A.get<byte>(digits, j))
    in copy(out, cap, at + 1, digits, j + 1) end
  val stop = copy(out, cap, at, digits, start)
  val () = $A.free<byte>(digits)
in stop end

fun _copy_name {l,o:agz}{n,c:pos}{name_len:nat | name_len <= n; name_len < 256}{at:nat | at + name_len <= c}{j:nat | j <= name_len} .<name_len - j>.
  (name: !$A.arr(byte, l, n), name_len: int name_len, out: !$A.arr(byte, o, c), at: int at, j: int j)
  : int(at + name_len) =
  if j >= name_len then at + name_len
  else let
    val () = $A.set<byte>(out, at + j, $A.get<byte>(name, j))
  in _copy_name(name, name_len, out, at, j + 1) end

(* What happened, without its next step and without a final period;
   part is the chapter (from 1) a PartNotRead names, 0 for the contents *)
fn _what_put {l:agz}{at:nat | at <= 512}
  (out: !$A.arr(byte, l, 512), at: int at, failed: failure, where_: host, part: int)
  : [stop:nat | at <= stop; stop <= 512] int stop =
  case+ failed of
  | LibraryNotAdded() => _put_text(out, 512, at, "Books cannot be added until Quire can read your library")
  | HandedBookNotAdded() => _put_text(out, 512, at, "This book was not added: Quire could not read your library")
  | SettingsNotRead() => _put_text(out, 512, at, "Quire could not read your settings, so it is using the defaults and changes will not be saved")
  | CataloguesNotRead() => _put_text(out, 512, at, "Quire could not read your catalogues, so changes to them will not be saved")
  | DictionariesNotRead() => _put_text(out, 512, at, "Quire could not read your dictionaries, so changes to them will not be saved")
  | SyncStoreNotKnown() => _put_text(out, 512, at, "A newer Quire chose where this device syncs to, so sync is off here")
  | BookChoiceNotKnown() => _put_text(out, 512, at, "A newer Quire kept a book's shelf, cover or text direction that this one does not know: the book is shown without it, and what was kept is not changed")
  | SyncAnnotationsNotKnown() => _put_text(out, 512, at, "A newer Quire made highlights this one does not know, so sync leaves them out: they stay on the device they were made on")
  | AnnotationsNotRead() => _put_text(out, 512, at, "This book's highlights and notes could not be read, so new ones cannot be made and the old ones are kept")
  | BookStorageFailed() => _put_text(out, 512, at, "This book could not be read from storage")
  | BookReplacedElsewhere() => _put_text(out, 512, at, "This book was replaced with another file in another tab, so Quire stopped reading the old one and went back to the library")
  | PartNotRead() =>
    if part > 0 then let
      val at = _put_text(out, 512, at, "Chapter ")
      val at = _put_number_at(out, 512, at, part)
    in _put_text(out, 512, at, " of this book could not be read") end
    else _put_text(out, 512, at, "The contents of this book could not be read")
  | StorageFull() =>
    (case+ where_ of
    | InBrowser() => _put_text(out, 512, at, "Quire could not save your changes: the browser's storage may be full")
    | InApp() => _put_text(out, 512, at, "Quire could not save your changes: the device's storage may be full"))
  | RecordFromNewerQuire() => _put_text(out, 512, at, "A book's stored record was written by a newer Quire, so changes to it are not saved")
  | KeptForNewerQuire() => _put_text(out, 512, at, "A newer Quire wrote some of what is stored here, so this one reads it and does not change it: what you change of it here is not saved")
  | RecordDamaged() => _put_text(out, 512, at, "A book's stored record is damaged, so changes to it are not saved and your other books are saved")
  | RecordNotQuires() => _put_text(out, 512, at, "A book's stored record is not one Quire wrote, so changes to it are not saved")
  | BooksNotRead() => _put_text(out, 512, at, "Some books in your library could not be read, so they are left as they are and not shown")
  | AsideNotRead() => _put_text(out, 512, at, "Quire could not read your library to set those records aside, so nothing was changed")
  | AsideIncomplete() => _put_text(out, 512, at, "Some records could not be set aside, and nothing was lost")
  | BooksNotReadCanSetAside() => _put_text(out, 512, at, "Some books in your library could not be read, so they are left as they are and not shown")
  | DetailsDamaged() => _put_text(out, 512, at, "Some details of your library were damaged and show as defaults, and the rest of it is intact")
  | CollectionsNotRead() => _put_text(out, 512, at, "Your collections could not be read, so they are left as they are and not shown")
  | CollectionsNotReadCanSetAside() => _put_text(out, 512, at, "Your collections could not be read, so they are left as they are and not shown")
  | NarrationNotPlayable() => _put_text(out, 512, at, "This narration cannot be played")
  | RotationNotLockable() => _put_text(out, 512, at, "This device does not let Quire lock the rotation, so Lock rotation is no longer offered")
  | GrantNotTaken() => _put_text(out, 512, at, "Google didn't take back Quire's access to Drive")
  | GrantNoAnswer() => _put_text(out, 512, at, "Google didn't answer when Quire took back its access to Drive")
  | TextNotCopied() =>
    (case+ where_ of
    | InBrowser() => _put_text(out, 512, at, "The text could not be copied: the browser did not allow it")
    | InApp() => _put_text(out, 512, at, "The text could not be copied: the device did not allow it"))
  | DetailsNotCopied() =>
    (case+ where_ of
    | InBrowser() => _put_text(out, 512, at, "The details could not be copied: the browser did not allow it")
    | InApp() => _put_text(out, 512, at, "The details could not be copied: the device did not allow it"))
  | HighlightNotSelected() => _put_text(out, 512, at, "That highlight could not be selected, so its range is unchanged")
  | SelectionNotEnded() => _put_text(out, 512, at, "The highlight was saved, but the selection could not be cleared")
  | WordsNotStored() => _put_text(out, 512, at, "This word could not be kept in your words")
  | WordsFull() => _put_text(out, 512, at, "This word was not kept: your words are full")
  | LibraryLost() => _put_text(out, 512, at, "Your library is no longer stored on this device: Quire found none of its books here, and the device kept no backup of it")

(* What happened to the file or book named, after its name *)
fn _named_what_put {l:agz}{at:nat | at <= 512}
  (out: !$A.arr(byte, l, 512), at: int at, failed: named_failure): [stop:nat | at <= stop; stop <= 512] int stop =
  case+ failed of
  | NotAnEpub() => _put_text(out, 512, at, " is not an EPUB: it has no container.xml, so it could not be imported")
  | ArchiveSplit() => _put_text(out, 512, at, " is a zip split into segments, which an EPUB may not be, so it could not be imported")
  | CompressionNotAllowed() => _put_text(out, 512, at, " has a file compressed in a way an EPUB may not use (only Deflate or none), so it could not be imported")
  | ContainerDamaged() => _put_text(out, 512, at, " has a damaged container.xml, so it could not be imported")
  | PackageMissing() => _put_text(out, 512, at, " has no package document (.opf), so it could not be imported")
  | PackageDamaged() => _put_text(out, 512, at, " has a damaged package document (.opf), so it could not be imported")
  | ReadingNotFinished() => _put_text(out, 512, at, " was not finished being read, so it was not imported")
  | NotKeptInLibrary() => _put_text(out, 512, at, " could not be added to your library")
  | FileEmpty() => _put_text(out, 512, at, " is empty, so it could not be imported")
  | FileNotRead() => _put_text(out, 512, at, " could not be read")
  | BookFileNotStored() => _put_text(out, 512, at, " is open, but its file could not be stored, so it will not open next time")
  | ProtectedByAdept() => _put_text(out, 512, at, " is protected by Adobe DRM (ADEPT), which Quire cannot open, so it was not imported")
  | ProtectedByLcp() => _put_text(out, 512, at, " is protected by Readium LCP, which Quire cannot open, so it was not imported")
  | ProtectedByFairPlay() => _put_text(out, 512, at, " is protected by Apple FairPlay DRM, which Quire cannot open, so it was not imported")
  | ProtectedByKobo() => _put_text(out, 512, at, " is protected by Kobo DRM, which Quire cannot open, so it was not imported")
  | ProtectedUnknown() => _put_text(out, 512, at, " is encrypted by a DRM that Quire does not know and cannot open, so it was not imported")

(* The next step, after the sentence it follows: it starts with its
   own separator *)
fn _remedy_put {l:agz}{at:nat | at <= 512}
  (out: !$A.arr(byte, l, 512), at: int at, next: remedy, where_: host): [stop:nat | at <= stop; stop <= 512] int stop =
  case+ next of
  | ReopenQuire() => _put_text(out, 512, at, ". Reopen Quire to try again.")
  | LibraryScreenSays() => _put_text(out, 512, at, ". The library screen says why and what to do; then open or share the book again.")
  | ImportAgain() => _put_text(out, 512, at, ". Import the book again and choose Replace when Quire says it is already in your library.")
  | ReplaceDamagedCopy() => _put_text(out, 512, at, ". The copy Quire stored is damaged: import the book again from the file you have and choose Replace when Quire says it is already in your library.")
  | OtherChapterOrReplace() => _put_text(out, 512, at, ". Choose another chapter in the contents, or import the book again and choose Replace.")
  | ChooseAnotherFile() => _put_text(out, 512, at, ". Choose another file, or get the book again from where you had it.")
  | UpdateQuire() => _put_text(out, 512, at, ". Update Quire.")
  | ReopenOrUpdate() => _put_text(out, 512, at, ". Reopen Quire to get the newer one, or update it.")
  | FreeSpace() =>
    (case+ where_ of
    | InBrowser() => _put_text(out, 512, at, ". Free some space in the browser and try again.")
    | InApp() => _put_text(out, 512, at, ". Free some space on the device and try again."))
  | ReopenForNewFile() => _put_text(out, 512, at, ". Reopen Quire to read the new file.")
  | OpenAgain() => _put_text(out, 512, at, ". Quire tried three times; the book is still stored, so try opening it again in a moment.")
  | RemoveGrantByHand() => _put_text(out, 512, at, ": remove it in your Google account, under Security, Your connections to third-party apps.")
  | UseDeviceRotation() => _put_text(out, 512, at, ". Turn the device's own rotation lock on instead.")
  | CopyByHand() => _put_text(out, 512, at, ". Select the text and copy it yourself.")
  | RestoreBackup() => _put_text(out, 512, at, ". Restore a backup in Settings to bring back what is missing.")
  | SetAsideAgain() => _put_text(out, 512, at, ". Press Set aside unreadable records in Settings to try those again.")
  | SetAsideInSettings() => _put_text(out, 512, at, ". Settings can set them aside.")
  | TryNextPhrase() => _put_text(out, 512, at, ". Try Next phrase, or read the book without the narration.")
  | SelectByHand() => _put_text(out, 512, at, ". Press and hold the text to select it yourself, then use the toolbar.")
  | TapToEndSelection() => _put_text(out, 512, at, ". Tap elsewhere on the page to end the selection.")
  | DeleteSomeWords() => _put_text(out, 512, at, ". Delete words you no longer need in Words, then look it up again.")
  | ReadWhereItCameFrom() => _put_text(out, 512, at, ". Quire opens books without DRM only: read this one in the app it came from, or get a copy without DRM.")

fn _reopens (next: remedy): bool =
  case+ next of
  | ReopenQuire() => true
  | LibraryScreenSays() => false
  | ImportAgain() => false
  | ReplaceDamagedCopy() => false
  | OtherChapterOrReplace() => false
  | ChooseAnotherFile() => false
  | UpdateQuire() => false
  | ReopenOrUpdate() => true
  | FreeSpace() => false
  | OpenAgain() => false
  | ReopenForNewFile() => true
  | RemoveGrantByHand() => false
  | UseDeviceRotation() => false
  | CopyByHand() => false
  | RestoreBackup() => false
  | SetAsideInSettings() => false
  | SetAsideAgain() => false
  | TryNextPhrase() => false
  | SelectByHand() => false
  | TapToEndSelection() => false
  | ReadWhereItCameFrom() => false
  | DeleteSomeWords() => false

fn _put_counted {l:agz}{at:nat | at <= DETAILS_MAX}{n:nat}
  (out: !$A.arr(byte, l, DETAILS_MAX), at: int at, label: string n, count: int, shown: bool): [stop:nat | at <= stop; stop <= DETAILS_MAX] int stop =
  if shown then _put_number(out, _put_detail(out, at, label), count) else at

fn _put_seen {l:agz}{at:nat | at <= DETAILS_MAX}
  (out: !$A.arr(byte, l, DETAILS_MAX), at: int at, seen: int): [stop:nat | at <= stop; stop <= DETAILS_MAX] int stop =
  if seen > 0 then _put_number(out, _put_detail(out, at, "\nRecords that could not be used in the last read:"), seen)
  else at

fn _put_unlisted {l:agz}{at:nat | at <= DETAILS_MAX}
  (out: !$A.arr(byte, l, DETAILS_MAX), at: int at, seen: int): [stop:nat | at <= stop; stop <= DETAILS_MAX] int stop =
  if seen > NOTES_KEPT then _put_number(out, _put_detail(out, at, "\nand more, not listed:"), seen - NOTES_KEPT)
  else at

fn _put_listed {l:agz}{at:nat | at <= DETAILS_MAX}
  (out: !$A.arr(byte, l, DETAILS_MAX), at: int at, held: details): [stop:nat | at <= stop; stop <= DETAILS_MAX] int stop =
  case+ held of
  | ~NoDetails() => at
  | ~Details(text, text_len) => let
      val stop = _put_bytes(out, at, text, text_len, 0)
      val () = $A.free<byte>(text)
    in stop end

(* Which stores held anything when a book's file was found gone (keyword:
   store-lost, quire#1449): the library's records as many as are loaded, and
   what the start's reads of the settings and of the kept view found. A
   whole store lost shows as none of them held; one book's file lost as all
   of them held *)
#pub datatype store_found = StoreHeld | StoreEmpty | StoreUnread

val _settings_found = ref<store_found>(StoreUnread())
val _view_found = ref<store_found>(StoreUnread())
val _records_held = ref<int>(0)

#pub fn notice_settings_found (found: store_found): void
implement notice_settings_found (found) = !_settings_found := found

#pub fn notice_view_found (found: store_found): void
implement notice_view_found (found) = !_view_found := found

(* Why a stored book could not be reopened, one constructor for each cause a reopen can answer (quire#1448), indexed by
   the number of the outcome it says (`book_opening` in src/import.bats has the same numbers), so a cause said as another
   does not type-check (tests/static/reject/reopen-said-folded). Its words, its next step and its name are three total
   matches, as a failure's are *)
#pub datatype reopen_failure(int) =
  | BookFileLost(2) of ()
  | BookFileEmptied(3) of ()
  | StoredNoContainer(4) of ()
  | StoredSplit(5) of ()
  | StoredCompression(6) of ()
  | StoredContainerDamaged(7) of ()
  | StoredNoPackagePath(8) of ()
  | StoredNoPackage(9) of ()
  | StoredPackageDamaged(10) of ()

(* A stored book could not be reopened, for the cause failed; records is how many records the library holds *)
#pub fn notice_say_reopen {c:int} (failed: reopen_failure(c), records: int): void

(* The next step of a failed reopen, by the number of its cause: import again only for a file not stored (2), replace
   the stored copy for a cause of a stored file (3 to 10), so a cause given the other's step does not type-check
   (tests/static/reject/reopen-remedy-folded) *)
datatype reopen_remedy(int) =
  | ReopenImportAgain(2) of ()
  | {c:int | 3 <= c; c <= 10} ReopenReplaceCopy(c) of ()

(* Not stored: the file is gone, so the book is imported again; any other cause: the stored copy is there and damaged,
   so it is replaced from the reader's own file *)
fn _reopen_remedy_of {c:int} (failed: reopen_failure(c)): reopen_remedy(c) =
  case+ failed of
  | BookFileLost() => ReopenImportAgain()
  | BookFileEmptied() => ReopenReplaceCopy()
  | StoredNoContainer() => ReopenReplaceCopy()
  | StoredSplit() => ReopenReplaceCopy()
  | StoredCompression() => ReopenReplaceCopy()
  | StoredContainerDamaged() => ReopenReplaceCopy()
  | StoredNoPackagePath() => ReopenReplaceCopy()
  | StoredNoPackage() => ReopenReplaceCopy()
  | StoredPackageDamaged() => ReopenReplaceCopy()

fn _reopen_remedy_said {c:int} (next: reopen_remedy(c)): remedy =
  case+ next of
  | ReopenImportAgain() => ImportAgain()
  | ReopenReplaceCopy() => ReplaceDamagedCopy()

(* A cause's words, with the number of the cause written beside them in the same arm, so the words of one cause given
   for another do not type-check (tests/static/reject/reopen-words-folded): its name in the details (the constructor's,
   as an issue can search it), and what happened, without its next step and without a final period *)
fn _reopen_words {c:int} (failed: reopen_failure(c)): [n,w:pos | n < 64; w < 256] @(int c, string n, string w) =
  case+ failed of
  | BookFileLost() => @(2, "BookFileLost", "This book's file is not in Quire's storage, so it could not be opened")
  | BookFileEmptied() => @(3, "BookFileEmptied", "This book's stored file is empty, so it could not be opened")
  | StoredNoContainer() => @(4, "StoredNoContainer", "This book's stored file is no longer an EPUB: it has no container.xml")
  | StoredSplit() => @(5, "StoredSplit", "This book's stored file reads as a zip split into segments, which an EPUB may not be")
  | StoredCompression() => @(6, "StoredCompression", "This book's stored file has a file compressed in a way an EPUB may not use (only Deflate or none)")
  | StoredContainerDamaged() => @(7, "StoredContainerDamaged", "This book's stored file has a damaged container.xml")
  | StoredNoPackagePath() => @(8, "StoredNoPackagePath", "This book's stored file names no package document (.opf)")
  | StoredNoPackage() => @(9, "StoredNoPackage", "This book's stored file has no package document (.opf)")
  | StoredPackageDamaged() => @(10, "StoredPackageDamaged", "This book's stored file has a damaged package document (.opf)")

(* The library's records are gone and no backup was found to restore: the report names each store and what it
   held (keyword: store-restore, quire#1460); records is how many records the library holds *)
#pub fn notice_say_library_lost (records: int): void

fn _put_found {l:agz}{at:nat | at <= DETAILS_MAX}
  (out: !$A.arr(byte, l, DETAILS_MAX), at: int at, found: store_found): [stop:nat | at <= stop; stop <= DETAILS_MAX] int stop =
  case+ found of
  | StoreHeld() => _put_detail(out, at, "held")
  | StoreEmpty() => _put_detail(out, at, "empty")
  | StoreUnread() => _put_detail(out, at, "unread")

(* The device's facts (keyword: device-facts, quire#1479): each the words device.bats made of its atom's outcome, as
   it was when the loss was found, or being read until it is answered; none before any loss *)
datavtype fact_held = FactNone | FactHeld of device_text

fn _fact_free (held: fact_held): void =
  case+ held of
  | ~FactNone() => ()
  | ~FactHeld(text) => device_text_free(text)

val _storage_fact = ref<fact_held>(FactNone())
val _webview_fact = ref<fact_held>(FactNone())
val _app_fact = ref<fact_held>(FactNone())

(* Which reading of the facts is the newest: the answers of an older one are let go *)
val _facts_reading = ref<int>(0)

fn _fact_swap (slot: ref(fact_held), held: fact_held): fact_held = let
  var previous: fact_held = held
  val () = ref_exch_elt<fact_held>(slot, previous)
in previous end

fn _put_fact {l:agz}{at:nat | at <= DETAILS_MAX}
  (out: !$A.arr(byte, l, DETAILS_MAX), at: int at, slot: ref(fact_held)): [stop:nat | at <= stop; stop <= DETAILS_MAX] int stop =
  case+ _fact_swap(slot, FactNone()) of
  | ~FactNone() => at
  | ~FactHeld(text) => let
      val @DeviceText(bytes, n) = text
      val stop = _put_bytes(out, at, bytes, n, 0)
      prval () = fold@(text)
      val () = _fact_free(_fact_swap(slot, FactHeld(text)))
    in stop end

fn _put_device {l:agz}{at:nat | at <= DETAILS_MAX}
  (out: !$A.arr(byte, l, DETAILS_MAX), at: int at): [stop:nat | at <= stop; stop <= DETAILS_MAX] int stop = let
  val at = _put_fact(out, at, _storage_fact)
  val at = _put_fact(out, at, _webview_fact)
in _put_fact(out, at, _app_fact) end

fn _put_stores {l:agz}{at:nat | at <= DETAILS_MAX}
  (out: !$A.arr(byte, l, DETAILS_MAX), at: int at): [stop:nat | at <= stop; stop <= DETAILS_MAX] int stop = let
  val at = _put_counted(out, at, "\nLibrary records:", !_records_held, true)
  val at = _put_detail(out, at, "\nSettings: ")
  val at = _put_found(out, at, !_settings_found)
  val at = _put_detail(out, at, "\nKept view: ")
  val at = _put_found(out, at, !_view_found)
in _put_device(out, at) end

fn _put_records {l:agz}{at:nat | at <= DETAILS_MAX}
  (out: !$A.arr(byte, l, DETAILS_MAX), at: int at, source: detail_source)
  : [stop:nat | at <= stop; stop <= DETAILS_MAX] int stop =
  case+ source of
  | FromRecordNotes() => let
      val seen = !_notes_seen
      val held = _notes_swap(NoDetails())
      val at = _put_seen(out, at, seen)
      val at = _put_listed(out, at, held)
      val at = _put_unlisted(out, at, seen)
      val () = !_notes_seen := 0
    in at end
  | FromStores() => _put_stores(out, at)
  | FromFailureAlone() => at
  | NothingToReport() => at

(* The details of a failure, kept for Copy details and About (quire#507):
   Quire's version, the platform, the failure's name, the chapter or the
   length of the file's name when it has one, and, for a failure of
   records, how many the last read could not use and a line for each of
   the first 16. Nothing else: no book text, no title or file name, no
   credential. It says so in its own words, so the reader sees what they
   are sending before they send it (Firefox's about:support and Signal's
   debug log both say what a report holds; neither holds the user's
   content) *)
fn _report_of {name_len:pos | name_len < 64}
  (name: string name_len, part: int, file_name_len: int, source: detail_source): details = let
      val out = $A.alloc<byte>(DETAILS_MAX)
      val at = _put_detail(out, 0, "Quire ")
      val at = _put_detail(out, at, quire_version())
      val at = _put_detail(out, at, "\nPlatform: ")
      val at = _put_detail(out, at, (if $BAPP.is_native_platform() then "Android app" else "web browser"))
      val at = _put_detail(out, at, "\nFailure: ")
      val at = _put_detail(out, at, name)
      val at = _put_counted(out, at, "\nChapter:", part, part > 0)
      val at = _put_counted(out, at, "\nFile name length:", file_name_len, file_name_len >= 0)
      val at = _put_detail(out, at, "\nThis holds only the above and, for records, their ids, sizes and first bytes: no book text, titles or passwords.")
      val at = _put_records(out, at, source)
      val at = _details_end(out, at)
    in
      if at > 0 then Details(out, at)
      else let val () = $A.free<byte>(out) in NoDetails() end
    end

fn _report_make {name_len:pos | name_len < 64}
  (name: string name_len, part: int, file_name_len: int, source: detail_source): bool =
  if (case+ source of
    | NothingToReport() => true
    | FromFailureAlone() => false
    | FromRecordNotes() => false
    | FromStores() => false): bool then false
  else let
    val () = _details_set(_report_of(name, part, file_name_len, source))
  in true end

(* The report of a lost store, which its device's facts end: made again as each fact is answered *)
fn _loss_report_make {name_len:pos | name_len < 64} (name: string name_len): bool = let
  val () = _details_set(_report_of(name, 0, ~1, FromStores()))
  val () = !_loss_name := name
  val () = !_loss_reported := true
in true end

(* A fact answered: kept, when it is of the newest reading, and the loss report made again with it, in place (its
   banner's buttons as they are) *)
fn _fact_said (slot: ref(fact_held), reading: int, text: device_text): void =
  if reading <> !_facts_reading then device_text_free(text)
  else let
    val () = _fact_free(_fact_swap(slot, FactHeld(text)))
  in
    if !_loss_reported then _details_free(_details_swap(_report_of(!_loss_name, 0, ~1, FromStores()))) else ()
  end

(* The facts read when a loss is found: each said being read, then its atom's presence checked and, where there is
   one, its answer asked *)
fn _facts_read (): void = let
  val reading = !_facts_reading + 1
  val () = !_facts_reading := reading
  val () = _fact_free(_fact_swap(_storage_fact, FactHeld(device_storage_pending())))
  val () = _fact_free(_fact_swap(_webview_fact, FactHeld(device_webview_pending())))
  val () = _fact_free(_fact_swap(_app_fact, FactHeld(device_app_pending())))
  val () = (case+ device_storage_presence($SE.storage_estimate_available()) of
    | ~DeviceSaid(text) => _fact_said(_storage_fact, reading, text)
    | ~DeviceAsk() => $P.finish<$SE.estimate_answer>($SE.storage_estimate_answer(), llam(answer) =>
        _fact_said(_storage_fact, reading, device_storage_answer(answer))))
  val () = (case+ device_webview_presence($PI.webview_package_available()) of
    | ~DeviceSaid(text) => _fact_said(_webview_fact, reading, text)
    | ~DeviceAsk() => $P.finish<$PI.webview_package_outcome>($PI.webview_package_answer(), llam(outcome) =>
        _fact_said(_webview_fact, reading, device_webview_answer(outcome))))
in
  case+ device_app_presence($PI.app_package_available()) of
  | ~DeviceSaid(text) => _fact_said(_app_fact, reading, text)
  | ~DeviceAsk() => $P.finish<$PI.app_package_outcome>($PI.app_package_answer(), llam(outcome) =>
      _fact_said(_app_fact, reading, device_app_answer(outcome)))
end

(* The error banner, saying what failed and what to do next (the one
   place the reader's words for a failure are made, #360) *)
#pub fn notice_say (failed: failure): void

(* The same for a chapter (from 1) that could not be read, which it
   names; 0 is the contents *)
#pub fn notice_say_part (chapter: int): void

fn _say (failed: failure, part: int): void = let
  val where_ = _host()
  val next = remedy_of(failed)
  val name = _failure_name(failed)
  val reported = _report_make(name, part, ~1, detail_source_of(failed))
  val out = $A.alloc<byte>(512)
  val at = _what_put(out, 0, failed, where_, part)
  val at = _remedy_put(out, at, next, where_)
in _error_buf_with(out, at, _reopens(next), reported) end

implement notice_say (failed) = _say(failed, 0)

(* A failure whose report names the stores, with the count of the library's records it gives *)
fn _say_stores (failed: failure, records: int): void = let
  val () = !_records_held := records
  val () = _facts_read()
  val where_ = _host()
  val next = remedy_of(failed)
  val reported = _loss_report_make(_failure_name(failed))
  val out = $A.alloc<byte>(512)
  val at = _what_put(out, 0, failed, where_, 0)
  val at = _remedy_put(out, at, next, where_)
in _error_buf_with(out, at, _reopens(next), reported) end

implement notice_say_library_lost (records) = _say_stores(LibraryLost(), records)

(* The report says the cause and which stores held anything (store-lost): a store lost across the board shows with
   any cause *)
implement notice_say_reopen (failed, records) = let
  val () = !_records_held := records
  val where_ = _host()
  val next = _reopen_remedy_said(_reopen_remedy_of(failed))
  val @(_, name, what) = _reopen_words(failed)
  val () = _facts_read()
  val reported = _loss_report_make(name)
  val out = $A.alloc<byte>(512)
  val at = _put_text(out, 512, 0, what)
  val at = _remedy_put(out, at, next, where_)
in _error_buf_with(out, at, _reopens(next), reported) end

implement notice_say_part (chapter) = _say(PartNotRead(), chapter)

(* The same, for the file or book whose name is name[0, name_len) *)
#pub fn notice_say_named {l:agz}{n:pos}{name_len:nat | name_len <= n; name_len < 256}
  (name: !$A.arr(byte, l, n), name_len: int name_len, failed: named_failure): void

implement notice_say_named (name, name_len, failed) = let
  val where_ = _host()
  val next = named_remedy_of(failed)
  val reported = _report_make(_named_failure_name(failed), 0, name_len, FromFailureAlone())
  val out = $A.alloc<byte>(512)
  val at = _copy_name(name, name_len, out, 0, 0)
  val at = _named_what_put(out, at, failed)
  val at = _remedy_put(out, at, next, where_)
in _error_buf_with(out, at, _reopens(next), reported) end

(* fixture: the-error-banner-goes-its-dismiss *)
(* The error banner goes (its Dismiss button, or a new import) *)
#pub fn notice_dismiss (): void

implement notice_dismiss () = let
  val () = !_banner_up := false
  val () = _details_buttons(false)
in ui_show("error-banner", false) end

(* Whether this session has said that a save failed: when storage is
   full every later save fails too, and a banner at each page turn is
   the overuse of alerts SC 4.1.3 warns about, so it is said once *)
val _save_failure_told = ref<bool>(false)

(* Ends a write of the reader's own data to storage (an IndexedDB put):
   NotStored (the transaction aborted, as it does when storage is full)
   shows the banner, once a session. It never takes the place
   of a message still up (the failure of a book's own file names the
   book, and says to free space too): it waits for a later failure *)
#pub fn save_failed (): void

(* An answer of kv's write, freed: bridge's own disposer is not seen from here, so each constructor is named
   (keyword: kv-store, quire#1458) *)
#pub fn kv_stored_free (stored: $KV.kv_stored): void

fn _said_free (said: $R.option([n:nat] $BD.dblob(n))): void =
  case+ said of
  | ~$R.some(blob) => $BD.blob_free(blob)
  | ~$R.none() => ()

implement kv_stored_free (stored) =
  case+ stored of
  | ~$KV.KvStored() => ()
  | ~$KV.KvNotStoredIdb() => ()
  | ~$KV.KvWriteNotHere() => ()
  | ~$KV.KvWriteRejected(said) => _said_free(said)
  | ~$KV.KvRenameRejected(said) => _said_free(said)
  | ~$KV.KvWriteThrown(said) => _said_free(said)
  | ~$KV.KvBatchMalformed() => ()
  | ~$KV.KvJournalMalformed() => ()
  | ~$KV.KvWriteUnexpected(_) => ()

(* Ends a write through bridge's kv (keyword: kv-store, quire#1458): each write that was not kept is said as
   save_failed says it, once a session; that message names no cause, so what the plugin said is freed with it *)
#pub fn kv_save_checked {s:$P.promise_state} (saving: $P.promise($KV.kv_stored, s)): void

implement save_failed () =
  if !_save_failure_told then ()
  else if !_banner_up then ()
  else let
    val () = !_save_failure_told := true
  in notice_say(StorageFull()) end

implement kv_save_checked (saving) = $P.finish<$KV.kv_stored>(saving, llam(status) =>
  case+ status of
  | ~$KV.KvStored() => ()
  | ~$KV.KvNotStoredIdb() => save_failed()
  | ~$KV.KvWriteNotHere() => save_failed()
  | ~$KV.KvWriteRejected(said) => let val () = _said_free(said) in save_failed() end
  | ~$KV.KvRenameRejected(said) => let val () = _said_free(said) in save_failed() end
  | ~$KV.KvWriteThrown(said) => let val () = _said_free(said) in save_failed() end
  | ~$KV.KvBatchMalformed() => save_failed()
  | ~$KV.KvJournalMalformed() => save_failed()
  | ~$KV.KvWriteUnexpected(_) => save_failed())

(* How long the copy status stays, in milliseconds *)
#define COPIED_SHOWN 2000

(* The number of the last copy said: a later one keeps the status up *)
val _copied_serial = ref<int>(0)

(* The copy status says "Copied", for a moment *)
#pub fn notice_copied (): void

implement notice_copied () = let
  val serial = !_copied_serial + 1
  val () = !_copied_serial := serial
  val () = ui_text("copy-status", "Copied")
  val () = ui_show("copy-status", true)
in
  (* a timer's status carries nothing *)
  $P.finish<Int>($P.vow($TM.timer_set(COPIED_SHOWN)), llam(_) =>
    if !_copied_serial = serial then ui_show("copy-status", false) else ())
end

fn _details_copied {l:agz}{count:pos | count <= DETAILS_MAX} (text: !$A.arr(byte, l, DETAILS_MAX), count: int count)
  : [c:agz] $A.arr(byte, c, count) = let
  val copy = $A.alloc<byte>(count)
  fun fill {c:agz}{j:nat | j <= count} .<count - j>.
    (copy: !$A.arr(byte, c, count), text: !$A.arr(byte, l, DETAILS_MAX), j: int j): void =
    if j >= count then ()
    else let val () = $A.set<byte>(copy, j, $A.get<byte>(text, j)) in fill(copy, text, j + 1) end
  val () = fill(copy, text, 0)
in copy end

#pub fn notice_details_copy (): void

implement notice_details_copy () =
  case+ _details_swap(NoDetails()) of
  | ~NoDetails() => ()
  | ~Details(text, text_len) => let
      val copy = _details_copied(text, text_len)
      val () = _details_free(_details_swap(Details(text, text_len)))
      val @(frozen, bytes) = $A.freeze<byte>(copy)
      (* a copy that failed is said: the reader would otherwise paste
         something stale *)
      val () = $P.finish<$CB.copied>($CB.clipboard_write(bytes, text_len), llam(copied) =>
        case+ copied of
        | $CB.Copied() => notice_copied()
        | $CB.NotCopied() => notice_say(DetailsNotCopied()))
    in release_bytes(frozen, bytes) end

end (* #target wasm *)
