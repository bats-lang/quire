#target native

#include "share/atspre_staload.hats"

#use array as A
#use env as E
#use file as F
#use result as R

staload "clients.sats"

(* sync-clients PWA-DIR: writes the OAuth clients this build signs in with (#184) beside the
   app, as PWA-DIR/sync-clients.json, which src/sync_clients.bats reads as the app starts.
   A client ID is public (it ships in the app), so both are committed in
   scripts/sync-clients.env (#200, #239), and a local build has the same ones as CI:
   GOOGLE_WEB_CLIENT_ID, the Google Cloud project's *Web application* client, which Google's
   Android sign-in takes too; DROPBOX_CLIENT_ID, the Dropbox app's key. A value not of its
   provider's form fails the build. Run from quire's root (keyword: sync clients) *)

(* The file just opened, read whole in an arena of its own; a file of at most 16 MiB (ARENA_MOST, array's largest arena class: a file over it is FileTooLarge, quire#1277) *)
datavtype whole_file =
  | {la,l:agz}{mx,m:pos | m <= mx}{n:nat | n < m}
    whole_ok of ($A.arena(byte, la, mx, m, 1), $A.arrx(byte, l, m, la), int m, int n)
  | whole_err of $F.io_error

fn whole_of_open (opened: $R.result($F.fd, $F.io_error)): whole_file =
  case+ opened of
  | ~$R.err(e) => whole_err(e)
  | ~$R.ok(fd) =>
    (case+ $F.fd_size(fd) of
    | ~$R.err(e) => let
        val () = $R.discard<int><$F.io_error>($F.file_close(fd))
      in whole_err(e) end
    | ~$R.ok(z) =>
      (case+ $A.arena_class_of(z + 1) of
      | ~$A.arena_too_large() => let
          val () = $R.discard<int><$F.io_error>($F.file_close(fd))
        in whole_err($F.FileTooLarge()) end
      | ~$A.arena_fits(class | max) =>
        (case+ $A.arena_create_class<byte>(class | max) of
        | ~$A.arena_none() => let
            val () = $R.discard<int><$F.io_error>($F.file_close(fd))
          in whole_err($F.OutOfMemory()) end
        | ~$A.arena_some(ar) => let
            val p = $A.arena_alloc<byte>(ar, z + 1)
            val read_result = $F.file_read(fd, p, z + 1)
            val () = $R.discard<int><$F.io_error>($F.file_close(fd))
          in
            case+ read_result of
            | ~$R.ok(k) =>
              if k = z then whole_ok(ar, p, z + 1, z)
              else let
                val () = $A.arena_return<byte>(ar, p)
                val () = $A.arena_destroy<byte>(ar)
              in whole_err($F.DeviceError()) end
            | ~$R.err(e) => let
                val () = $A.arena_return<byte>(ar, p)
                val () = $A.arena_destroy<byte>(ar)
              in whole_err(e) end
          end)))

fn whole_free {la,l:agz}{mx,m:pos | m <= mx}
  (ar: $A.arena(byte, la, mx, m, 1), p: $A.arrx(byte, l, m, la)): void = let
  val () = $A.arena_return<byte>(ar, p)
in $A.arena_destroy<byte>(ar) end

(* src[a + i, b) copied to dst[o + i ..) *)
fun copy_range {ls:agz}{ns:pos}{b:nat | b <= ns}{a:nat | a <= b}{ld:agz}{nd:pos}{o:nat | o + (b - a) <= nd}{i:nat | i <= b - a} .<b - a - i>.
  (src: !$A.borrow(byte, ls, ns), a: int a, b: int b, dst: !$A.arr(byte, ld, nd), o: int o, i: int i): void =
  if a + i >= b then ()
  else let
    val () = $A.set<byte>(dst, o + i, int2byte0(peek(src, a + i, b)))
  in copy_range(src, a, b, dst, o, i + 1) end

fun print_range {l:agz}{n:pos}{b:nat | b <= n}{i:nat | i <= b} .<b - i>.
  (src: !$A.borrow(byte, l, n), i: int i, b: int b): void =
  if i >= b then ()
  else let
    val () = print_char(int2char0(peek(src, i, b)))
  in print_range(src, i + 1, b) end

(* The file named by a literal, read whole *)
fn read_named {s:pos | s < 4096} (name: string s): whole_file = let
  val n = g1u2i(string1_length(name))
  val path = $A.alloc<byte>(n + 1)
  val () = $A.write_text(path, 0, $A.text_lit(name), n)
  val @(fz, pbv) = $A.freeze<byte>(path)
  val w = whole_of_open($F.file_open(pbv, n + 1, $F.ReadOnly(), $F.OpenExisting(), 0))
  val () = $A.drop<byte>(fz, pbv)
  val () = $A.free<byte>($A.thaw<byte>(fz))
in w end

#define ENV_FILE "scripts/sync-clients.env"

(* Writes the clients file: PWA-DIR/sync-clients.json holds
   {"googleWebClient": "<google>", "dropboxClient": "<dropbox>"} and a newline, and the line
   of what was written is said *)
fn write_clients {la:agz}{na:pos | na <= 4096}{z:nat | z <= na}{d:nat | d < z}
  {le:agz}{ne:pos}{gb:nat | gb <= ne}{ga:nat | ga <= gb; gb - ga <= GOOGLE_ID_MAX}{db:nat | db <= ne}{da:nat | da <= db; db - da <= DROPBOX_KEY_MAX}
  (args: !$A.borrow(byte, la, na), d: int d, z: int z,
   env: !$A.borrow(byte, le, ne), ga: int ga, gb: int gb, da: int da, db: int db): void = let
  val head = "{\"googleWebClient\": \""
  val middle = "\", \"dropboxClient\": \""
  val tail = "\"}\n"
  val hn = g1u2i(string1_length(head))
  val mn = g1u2i(string1_length(middle))
  val tn = g1u2i(string1_length(tail))
  val gl = gb - ga
  val dl = db - da
  val total = hn + gl + mn + dl + tn
  val content = $A.alloc<byte>(total)
  val () = $A.write_text(content, 0, $A.text_lit(head), hn)
  val () = copy_range(env, ga, gb, content, hn, 0)
  val () = $A.write_text(content, hn + gl, $A.text_lit(middle), mn)
  val () = copy_range(env, da, db, content, hn + gl + mn, 0)
  val () = $A.write_text(content, hn + gl + mn + dl, $A.text_lit(tail), tn)
  val suffix = "/sync-clients.json"
  val sn = g1u2i(string1_length(suffix))
  val pn = z - d + sn + 1
  val path = $A.alloc<byte>(pn)
  val () = copy_range(args, d, z, path, 0, 0)
  val () = $A.write_text(path, z - d, $A.text_lit(suffix), sn)
  val @(pfz, pbv) = $A.freeze<byte>(path)
  val opened = $F.file_open(pbv, pn, $F.WriteOnly(), $F.CreateOrTruncate(), 420)
  val () = $A.drop<byte>(pfz, pbv)
  val () = $A.free<byte>($A.thaw<byte>(pfz))
  val @(cfz, cbv) = $A.freeze<byte>(content)
  val written = (case+ opened of
    | ~$R.ok(fd) => let
        val w = $F.file_write(fd, cbv, total)
        val () = $R.discard<int><$F.io_error>($F.file_close(fd))
      in (case+ w of ~$R.ok(_) => true | ~$R.err(_) => false) end
    | ~$R.err(_) => false): bool
  val () = $A.drop<byte>(cfz, cbv)
  val () = $A.free<byte>($A.thaw<byte>(cfz))
in
  if written then let
    val () = print! ("sync-clients.json: Google client ")
    val () = print_range(env, ga, gb)
    val () = print! (", Dropbox app key ")
    val () = print_range(env, da, db)
  in print_newline() end
  else let
    val () = prerrln! ("error: cannot write sync-clients.json in the given directory")
  in exit_void(1) end
end

fn clients_of {la:agz}{na:pos | na <= 4096}{z:nat | z <= na}{d:nat | d < z}
  {le:agz}{ne:pos}{m:nat | m <= ne}
  (args: !$A.borrow(byte, la, na), d: int d, z: int z, env: !$A.borrow(byte, le, ne), m: int m): void = let
  val @(ga, gb) = client_value(env, m, "GOOGLE_WEB_CLIENT_ID")
  val @(da, db) = client_value(env, m, "DROPBOX_CLIENT_ID")
in
  if gb - ga > 512 then let
    val () = prerrln! ("error: GOOGLE_WEB_CLIENT_ID in scripts/sync-clients.env is not a Google client ID (<number>-<letters>.apps.googleusercontent.com, at most 512 bytes)")
  in exit_void(1) end
  else if ~is_google_id(env, ga, gb) then let
    val () = prerrln! ("error: GOOGLE_WEB_CLIENT_ID in scripts/sync-clients.env is not a Google client ID (<number>-<letters>.apps.googleusercontent.com)")
  in exit_void(1) end
  else if db - da > 64 then let
    val () = prerrln! ("error: DROPBOX_CLIENT_ID in scripts/sync-clients.env is not a Dropbox app key (8 to 64 lowercase letters and digits)")
  in exit_void(1) end
  else if ~is_dropbox_key(env, da, db) then let
    val () = prerrln! ("error: DROPBOX_CLIENT_ID in scripts/sync-clients.env is not a Dropbox app key (8 to 64 lowercase letters and digits)")
  in exit_void(1) end
  else write_clients(args, d, z, env, ga, gb, da, db)
end

(* sync-clients --check and --github-output: the whole of scripts/sync-clients.env is validated (both Google client IDs, and that
   they differ, Play's signing SHA-1 and the Dropbox app key), so the workflows read the file through this command and not with
   sed (quire#1197, keyword: sync clients check). Mode 1 (--check) writes the summary of the clients, as markdown, to stdout;
   mode 2 (--github-output) writes the line `play_signing_sha1=<fingerprint>` of a job's outputs, which the android job compares
   with the upload key's *)
fn check_env {le:agz}{ne:pos}{m:nat | m <= ne}
  (env: !$A.borrow(byte, le, ne), m: int m, mode: int): void = let
  val @(wa, wb) = client_value(env, m, "GOOGLE_WEB_CLIENT_ID")
  val @(aa, ab) = client_value(env, m, "GOOGLE_ANDROID_CLIENT_ID")
  val @(pa, pb) = client_value(env, m, "PLAY_SIGNING_SHA1")
  val @(da, db) = client_value(env, m, "DROPBOX_CLIENT_ID")
in
  if ~is_google_id(env, wa, wb) then let
    val () = prerrln! ("error: scripts/sync-clients.env: GOOGLE_WEB_CLIENT_ID is not a Google client ID")
  in exit_void(1) end
  else if ~is_google_id(env, aa, ab) then let
    val () = prerrln! ("error: scripts/sync-clients.env: GOOGLE_ANDROID_CLIENT_ID is not a Google client ID")
  in exit_void(1) end
  else if same_value(env, wa, wb, aa, ab) then let
    val () = prerrln! ("error: scripts/sync-clients.env: the Web and Android client IDs are the same")
  in exit_void(1) end
  else if ~is_play_sha1(env, pa, pb) then let
    val () = prerrln! ("error: scripts/sync-clients.env: PLAY_SIGNING_SHA1 is not a SHA-1 fingerprint (AA:BB:... in capitals, 20 pairs); without it android.yml would skip the signing-key comparison")
  in exit_void(1) end
  else if ~is_dropbox_key(env, da, db) then let
    val () = prerrln! ("error: scripts/sync-clients.env: DROPBOX_CLIENT_ID is not a Dropbox app key")
  in exit_void(1) end
  else if mode = 2 then let
    val () = print! ("play_signing_sha1=")
    val () = print_range(env, pa, pb)
  in print_newline() end
  else let
    val () = println! ("## Sync clients")
    val () = println! ()
    val () = println! ("All are committed in `scripts/sync-clients.env`.")
    val () = println! ()
    val () = println! ("| Name | |")
    val () = println! ("|---|---|")
    val () = print! ("| Google Web application client | `")
    val () = print_range(env, wa, wb)
    val () = println! ("` |")
    val () = print! ("| Google Android client (upload key) | `")
    val () = print_range(env, aa, ab)
    val () = println! ("` |")
    val () = print! ("| Play app signing SHA-1 | `")
    val () = print_range(env, pa, pb)
    val () = println! ("` |")
    val () = print! ("| Dropbox app key (Quire reader) | `")
    val () = print_range(env, da, db)
    val () = println! ("` |")
    val () = println! ()
    val () = println! ("## Entries to register")
    val () = println! ()
    val () = println! ("* Google, Web application client: JavaScript origins `https://bats-lang.github.io` and `http://localhost:3737`; scope `https://www.googleapis.com/auth/drive.appdata`.")
    val () = println! ("* Google, Android clients: package `dev.middlefield.quire`, one with the upload key's SHA-1 (printed in the summary of check.yml's android job) and one with Play's.")
  in println! ("* Dropbox: redirect URIs `https://bats-lang.github.io/quire/?oauth=dropbox`, `http://localhost:3737/?oauth=dropbox`, `quire://oauth/dropbox`; scopes `files.content.read`, `files.content.write`; App folder; public clients (PKCE) allowed.") end
end

fn run {la:agz}{na:pos | na <= 4096}{z:nat | z <= na}{d:nat | d < z}
  (args: !$A.borrow(byte, la, na), d: int d, z: int z): void =
  (case+ read_named(ENV_FILE) of
  | ~whole_err(_) => let
      val () = prerrln! ("error: cannot read scripts/sync-clients.env (run from quire's root)")
    in exit_void(1) end
  | ~whole_ok(ar, piece, size, len) => let
      val @(fz, bv) = $A.freeze<byte>(piece)
      val () =
        if bytes_are(args, d, z, "--check") then check_env(bv, len, 1)
        else if bytes_are(args, d, z, "--github-output") then check_env(bv, len, 2)
        else clients_of(args, d, z, bv, len)
      val () = $A.drop<byte>(fz, bv)
    in whole_free(ar, $A.thaw<byte>(fz)) end)

(* The first NUL of the 4096 bytes of arguments at or after p, or k *)
fun nul_at {l:agz}{p:nat | p <= 4096} .<4096 - p>.
  (buf: !$A.borrow(byte, l, 4096), p: int p, k: int): [r:nat | p <= r; r <= 4096] int r =
  if p >= 4096 then p
  else if p >= k then p
  else if peek(buf, p, 4096) = 0 then p
  else nul_at(buf, p + 1, k)

fn usage (): void = let
  val () = prerrln! ("usage: sync-clients <pwa-dir> | --check | --github-output")
in exit_void(1) end

implement main0 () = let
  val buf = $A.alloc<byte>(4096)
  val got = $E.args_read(buf, 4096)
  val @(fz, bv) = $A.freeze<byte>(buf)
  val () = (case+ got of
    | ~$R.some(k) => let
        val first = nul_at(bv, 0, k)
      in
        if first >= 4095 then usage()
        else let
          val d = first + 1
          val z = nul_at(bv, d, k)
        in
          if d >= z then usage()
          else if z >= k then usage()
          else run(bv, d, z)
        end
      end
    | ~$R.none() => usage())
  val () = $A.drop<byte>(fz, bv)
in $A.free<byte>($A.thaw<byte>(fz)) end
