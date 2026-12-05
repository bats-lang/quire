(* clients_tests: the tests of sync-clients's pure parts (keyword: sync clients tests) *)

#include "share/atspre_staload.hats"

#use array as A
#use builder as B

staload "clients.sats"

fun same {l:agz}{n:pos}{m:nat | m <= n}{a:int}{lw:agz}{nw:pos}{k:nat | k <= nw}{i:nat | i <= k} .<k - i>.
  (x: !$A.borrow(byte, l, n), a: int a, m: int m, y: !$A.borrow(byte, lw, nw), k: int k, i: int i): bool =
  if i >= k then true
  else if peek(x, a + i, m) = peek(y, i, k) then same(x, a, m, y, k, i + 1)
  else false

(* Whether the value of key in the text (under 4096 bytes) is want *)
fn value_is {s:nat | s < 4096}{ks:nat}{w:pos | w < 4096} (text: string s, key: string ks, want: string w): bool = let
  var b = $B.create()
  val () = $B.bput(b, text)
  val @(arr, len) = $B.to_arr(b)
  val @(fz, bv) = $A.freeze<byte>(arr)
  val @(a, e) = client_value(bv, len, key)
  var c = $B.create()
  val () = $B.bput(c, want)
  val @(warr, wlen) = $B.to_arr(c)
  val @(wfz, wbv) = $A.freeze<byte>(warr)
  val ok = (if e - a = wlen then same(bv, a, len, wbv, wlen, 0) else false): bool
  val () = $A.drop<byte>(fz, bv)
  val () = $A.drop<byte>(wfz, wbv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
  val () = $A.free<byte>($A.thaw<byte>(wfz))
in ok end

(* Whether the text is empty as the value of key in the text *)
fn value_empty {s:nat | s < 4096}{ks:nat} (text: string s, key: string ks): bool = let
  var b = $B.create()
  val () = $B.bput(b, text)
  val @(arr, len) = $B.to_arr(b)
  val @(fz, bv) = $A.freeze<byte>(arr)
  val @(a, e) = client_value(bv, len, key)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in e = a end

(* Whether a text of up to 512 bytes is a Google client ID *)
fn google_ok {s:nat | s <= 512} (text: string s): bool = let
  var b = $B.create()
  val () = $B.bput(b, text)
  val @(arr, len) = $B.to_arr(b)
  val @(fz, bv) = $A.freeze<byte>(arr)
  val ok = is_google_id(bv, 0, len)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in ok end

(* Whether a text of up to 64 bytes is a Dropbox app key *)
fn dropbox_ok {s:nat | s <= 64} (text: string s): bool = let
  var b = $B.create()
  val () = $B.bput(b, text)
  val @(arr, len) = $B.to_arr(b)
  val @(fz, bv) = $A.freeze<byte>(arr)
  val ok = is_dropbox_key(bv, 0, len)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in ok end

(* Whether a text of up to 128 bytes is a SHA-1 fingerprint *)
fn sha1_ok {s:nat | s <= 128} (text: string s): bool = let
  var b = $B.create()
  val () = $B.bput(b, text)
  val @(arr, len) = $B.to_arr(b)
  val @(fz, bv) = $A.freeze<byte>(arr)
  val ok = is_play_sha1(bv, 0, len)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in ok end

(* Whether the two halves of a text of up to 128 bytes, cut at k, are the same bytes *)
fn halves_same {s:nat | s <= 128}{k:int} (text: string s, k: int k): bool = let
  var b = $B.create()
  val () = $B.bput(b, text)
  val @(arr, len) = $B.to_arr(b)
  val @(fz, bv) = $A.freeze<byte>(arr)
  val ok = (if k >= 0 then (if k <= len then same_value(bv, 0, k, k, len) else false) else false): bool
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in ok end

(* Whether the text is the flag *)
fn flag_is {s:nat | s <= 128}{w:nat} (text: string s, flag: string w): bool = let
  var b = $B.create()
  val () = $B.bput(b, text)
  val @(arr, len) = $B.to_arr(b)
  val @(fz, bv) = $A.freeze<byte>(arr)
  val ok = bytes_are(bv, 0, len, flag)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in ok end

(* The first problem env_problem finds in a text (under 4096 bytes) of the four lines, 0 when none *)
fn problem_of {s:nat | s < 4096} (text: string s): int = let
  var b = $B.create()
  val () = $B.bput(b, text)
  val @(arr, len) = $B.to_arr(b)
  val @(fz, bv) = $A.freeze<byte>(arr)
  val p = env_problem(bv, len)
  val () = $A.drop<byte>(fz, bv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in p end

$UNITTEST.run begin

fn test_value_the_committed_google_line (): bool =
  value_is("A=1\nGOOGLE_WEB_CLIENT_ID=162611675413-0501vhs5c72jqbu1e2brlj7tcf9rv5og.apps.googleusercontent.com\nB=2\n",
    "GOOGLE_WEB_CLIENT_ID", "162611675413-0501vhs5c72jqbu1e2brlj7tcf9rv5og.apps.googleusercontent.com")

fn test_value_last_line_without_newline (): bool = value_is("A=1\nDROPBOX_CLIENT_ID=qypgdkl7ay6om4g", "DROPBOX_CLIENT_ID", "qypgdkl7ay6om4g")

fn test_value_a_longer_name_is_not_the_name (): bool =
  value_is("GOOGLE_ANDROID_CLIENT_ID=x\nGOOGLE_WEB_CLIENT_ID=y\n", "GOOGLE_WEB_CLIENT_ID", "y")

fn test_value_a_comment_is_not_a_line (): bool =
  value_is("# GOOGLE_WEB_CLIENT_ID=x\nGOOGLE_WEB_CLIENT_ID=y\n", "GOOGLE_WEB_CLIENT_ID", "y")

fn test_value_the_first_line_wins (): bool = value_is("K=1\nK=2\n", "K", "1")

fn test_value_missing_is_empty (): bool = value_empty("A=1\n", "K")

fn test_value_empty_is_empty (): bool = value_empty("K=\nA=1\n", "K")

fn test_value_a_name_without_equals_is_not_the_name (): bool = value_empty("K\nKK=2\n", "K")

fn test_google_the_committed_id (): bool =
  google_ok("162611675413-0501vhs5c72jqbu1e2brlj7tcf9rv5og.apps.googleusercontent.com")

fn test_google_empty (): bool = ~google_ok("")

fn test_google_no_number (): bool = ~google_ok("-abc.apps.googleusercontent.com")

fn test_google_no_dash (): bool = ~google_ok("123abc.apps.googleusercontent.com")

fn test_google_no_name (): bool = ~google_ok("123-.apps.googleusercontent.com")

fn test_google_capital_in_the_name (): bool = ~google_ok("123-Abc.apps.googleusercontent.com")

fn test_google_a_letter_in_the_number (): bool = ~google_ok("12a3-abc.apps.googleusercontent.com")

fn test_google_other_host (): bool = ~google_ok("123-abc.apps.googleusercontent.org")

fn test_google_host_with_more_after (): bool = ~google_ok("123-abc.apps.googleusercontent.com.evil")

fn test_google_a_dot_in_the_name (): bool = ~google_ok("123-a.b.apps.googleusercontent.com")

fn test_google_a_trailing_space (): bool = ~google_ok("123-abc.apps.googleusercontent.com ")

fn test_dropbox_the_committed_key (): bool = dropbox_ok("qypgdkl7ay6om4g")

fn test_dropbox_eight_is_enough (): bool = dropbox_ok("abcdefg1")

fn test_dropbox_seven_is_few (): bool = ~dropbox_ok("abcdef1")

fn test_dropbox_sixty_four_is_enough (): bool =
  dropbox_ok("abcdefghijklmnopqrstuvwxyz0123456789abcdefghijklmnopqrstuvwxyz01")

fn test_dropbox_capital (): bool = ~dropbox_ok("Abcdefg1x")

fn test_dropbox_a_dash (): bool = ~dropbox_ok("abcdefg-1x")

fn test_dropbox_empty (): bool = ~dropbox_ok("")

fn test_sha1_the_committed_one (): bool = sha1_ok("5A:48:49:13:05:9A:CC:B8:B3:81:35:81:67:BA:1E:DD:66:0C:27:97")

fn test_sha1_lowercase (): bool = ~sha1_ok("5a:48:49:13:05:9a:cc:b8:b3:81:35:81:67:ba:1e:dd:66:0c:27:97")

fn test_sha1_a_pair_short (): bool = ~sha1_ok("5A:48:49:13:05:9A:CC:B8:B3:81:35:81:67:BA:1E:DD:66:0C:27")

fn test_sha1_a_pair_long (): bool = ~sha1_ok("5A:48:49:13:05:9A:CC:B8:B3:81:35:81:67:BA:1E:DD:66:0C:27:97:00")

fn test_sha1_no_colons (): bool = ~sha1_ok("5A4849130 59ACCB8B3813581 67BA1EDD660C2797AB")

fn test_sha1_a_dash_for_a_colon (): bool = ~sha1_ok("5A-48:49:13:05:9A:CC:B8:B3:81:35:81:67:BA:1E:DD:66:0C:27:97")

fn test_sha1_a_letter_past_f (): bool = ~sha1_ok("5A:48:49:13:05:9A:CC:B8:B3:81:35:81:67:BA:1E:DD:66:0C:27:9G")

fn test_sha1_empty (): bool = ~sha1_ok("")

fn test_same_value_equal (): bool = halves_same("abcabc", 3)

fn test_same_value_different (): bool = ~halves_same("abcabd", 3)

fn test_same_value_lengths_differ (): bool = ~halves_same("abcab", 3)

fn test_same_value_empty (): bool = halves_same("", 0)

fn test_flag_is_the_check (): bool = flag_is("--check", "--check")

fn test_flag_is_not_a_prefix (): bool = ~flag_is("--check", "--check-more")

fn test_flag_is_not_longer (): bool = ~flag_is("--check-more", "--check")


fn test_sha1_slash_before_zero (): bool = ~sha1_ok("/A:48:49:13:05:9A:CC:B8:B3:81:35:81:67:BA:1E:DD:66:0C:27:97")

fn test_sha1_slash_before_zero_second (): bool = ~sha1_ok("5/:48:49:13:05:9A:CC:B8:B3:81:35:81:67:BA:1E:DD:66:0C:27:97")

fn test_sha1_colon_after_nine (): bool = ~sha1_ok(":A:48:49:13:05:9A:CC:B8:B3:81:35:81:67:BA:1E:DD:66:0C:27:97")

fn test_sha1_colon_after_nine_second (): bool = ~sha1_ok("5::48:49:13:05:9A:CC:B8:B3:81:35:81:67:BA:1E:DD:66:0C:27:97")

fn test_sha1_at_before_a (): bool = ~sha1_ok("@A:48:49:13:05:9A:CC:B8:B3:81:35:81:67:BA:1E:DD:66:0C:27:97")

fn test_sha1_at_before_a_second (): bool = ~sha1_ok("5@:48:49:13:05:9A:CC:B8:B3:81:35:81:67:BA:1E:DD:66:0C:27:97")

fn test_sha1_g_after_f (): bool = ~sha1_ok("GA:48:49:13:05:9A:CC:B8:B3:81:35:81:67:BA:1E:DD:66:0C:27:97")

fn test_sha1_g_after_f_second (): bool = ~sha1_ok("5G:48:49:13:05:9A:CC:B8:B3:81:35:81:67:BA:1E:DD:66:0C:27:97")

fn test_sha1_backtick_before_lowercase_a (): bool = ~sha1_ok("`A:48:49:13:05:9A:CC:B8:B3:81:35:81:67:BA:1E:DD:66:0C:27:97")

fn test_sha1_backtick_before_lowercase_a_second (): bool = ~sha1_ok("5`:48:49:13:05:9A:CC:B8:B3:81:35:81:67:BA:1E:DD:66:0C:27:97")

fn test_sha1_lowercase_g (): bool = ~sha1_ok("gA:48:49:13:05:9A:CC:B8:B3:81:35:81:67:BA:1E:DD:66:0C:27:97")

fn test_sha1_lowercase_g_second (): bool = ~sha1_ok("5g:48:49:13:05:9A:CC:B8:B3:81:35:81:67:BA:1E:DD:66:0C:27:97")

fn test_sha1_zero_ends_ok (): bool = sha1_ok("00:48:49:13:05:9A:CC:B8:B3:81:35:81:67:BA:1E:DD:66:0C:27:97")

fn test_sha1_nine_ends_ok (): bool = sha1_ok("99:48:49:13:05:9A:CC:B8:B3:81:35:81:67:BA:1E:DD:66:0C:27:97")

fn test_sha1_capital_a_ends_ok (): bool = sha1_ok("AA:48:49:13:05:9A:CC:B8:B3:81:35:81:67:BA:1E:DD:66:0C:27:97")

fn test_sha1_capital_f_ends_ok (): bool = sha1_ok("FF:48:49:13:05:9A:CC:B8:B3:81:35:81:67:BA:1E:DD:66:0C:27:97")

fn test_env_all_good (): bool = problem_of("GOOGLE_WEB_CLIENT_ID=1-a.apps.googleusercontent.com\nGOOGLE_ANDROID_CLIENT_ID=2-b.apps.googleusercontent.com\nPLAY_SIGNING_SHA1=5A:48:49:13:05:9A:CC:B8:B3:81:35:81:67:BA:1E:DD:66:0C:27:97\nDROPBOX_CLIENT_ID=abcdefg1\n") = 0

fn test_env_web_not_google (): bool = problem_of("GOOGLE_WEB_CLIENT_ID=x\nGOOGLE_ANDROID_CLIENT_ID=2-b.apps.googleusercontent.com\nPLAY_SIGNING_SHA1=5A:48:49:13:05:9A:CC:B8:B3:81:35:81:67:BA:1E:DD:66:0C:27:97\nDROPBOX_CLIENT_ID=abcdefg1\n") = 1

fn test_env_android_not_google (): bool = problem_of("GOOGLE_WEB_CLIENT_ID=1-a.apps.googleusercontent.com\nGOOGLE_ANDROID_CLIENT_ID=x\nPLAY_SIGNING_SHA1=5A:48:49:13:05:9A:CC:B8:B3:81:35:81:67:BA:1E:DD:66:0C:27:97\nDROPBOX_CLIENT_ID=abcdefg1\n") = 2

fn test_env_same_ids (): bool = problem_of("GOOGLE_WEB_CLIENT_ID=1-a.apps.googleusercontent.com\nGOOGLE_ANDROID_CLIENT_ID=1-a.apps.googleusercontent.com\nPLAY_SIGNING_SHA1=5A:48:49:13:05:9A:CC:B8:B3:81:35:81:67:BA:1E:DD:66:0C:27:97\nDROPBOX_CLIENT_ID=abcdefg1\n") = 3

fn test_env_play_bad (): bool = problem_of("GOOGLE_WEB_CLIENT_ID=1-a.apps.googleusercontent.com\nGOOGLE_ANDROID_CLIENT_ID=2-b.apps.googleusercontent.com\nPLAY_SIGNING_SHA1=5a\nDROPBOX_CLIENT_ID=abcdefg1\n") = 4

fn test_env_dropbox_bad (): bool = problem_of("GOOGLE_WEB_CLIENT_ID=1-a.apps.googleusercontent.com\nGOOGLE_ANDROID_CLIENT_ID=2-b.apps.googleusercontent.com\nPLAY_SIGNING_SHA1=5A:48:49:13:05:9A:CC:B8:B3:81:35:81:67:BA:1E:DD:66:0C:27:97\nDROPBOX_CLIENT_ID=X\n") = 5

fn test_env_web_before_android_when_both_bad (): bool = problem_of("GOOGLE_WEB_CLIENT_ID=x\nGOOGLE_ANDROID_CLIENT_ID=x\nPLAY_SIGNING_SHA1=5A:48:49:13:05:9A:CC:B8:B3:81:35:81:67:BA:1E:DD:66:0C:27:97\nDROPBOX_CLIENT_ID=abcdefg1\n") = 1

fn test_env_same_before_play_when_both_bad (): bool = problem_of("GOOGLE_WEB_CLIENT_ID=1-a.apps.googleusercontent.com\nGOOGLE_ANDROID_CLIENT_ID=1-a.apps.googleusercontent.com\nPLAY_SIGNING_SHA1=5a\nDROPBOX_CLIENT_ID=abcdefg1\n") = 3

fn test_env_play_before_dropbox_when_both_bad (): bool = problem_of("GOOGLE_WEB_CLIENT_ID=1-a.apps.googleusercontent.com\nGOOGLE_ANDROID_CLIENT_ID=2-b.apps.googleusercontent.com\nPLAY_SIGNING_SHA1=5a\nDROPBOX_CLIENT_ID=X\n") = 4

fn test_env_missing_lines (): bool = problem_of("") = 1

end
