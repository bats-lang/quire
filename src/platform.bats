(* platform -- what the platform offers the library: installing the app,
   and keeping its storage *)

(* Installing: Chrome and Edge offer to install the app
   (beforeinstallprompt, which bridge keeps from the page's start, the
   browser's own banner held back); the library menu's Install Quire is
   shown only while there is such an offer, and asks it on a click
   (web.dev/articles/promote-install). iOS Safari has none: the library's
   hint to add Quire to the Home Screen is shown there instead
   (library.bats, is_ios_browser).

   Storage: what the app keeps (IndexedDB) is best effort until it is
   made persistent, and under storage pressure the browser may clear it.
   It is asked for once, after the first book is imported, the moment
   the storage holds something of the reader's: Chrome grants it by the
   site's engagement without asking, Firefox asks the reader, so it is
   not asked before (web.dev/articles/persistent-storage). The library
   menu says which it is: kept, or at risk; the app's own storage
   (Capacitor) is always kept. *)

#target wasm begin

#include "share/atspre_staload.hats"
#use promise as P
#use result as R

staload "ui.sats"
staload BAPP = "wasm.bats-packages.dev/bridge/src/app.sats"
staload BD = "wasm.bats-packages.dev/bridge/src/decompress.sats"
staload STORE = "wasm.bats-packages.dev/bridge/src/storage.sats"
staload BD = "wasm.bats-packages.dev/bridge/src/decompress.sats"
#use result as R

(* ============================================================
   Installing
   ============================================================ *)

(* Install Quire, shown while the browser offers to install it *)
#pub fn platform_install_show (offer: $BAPP.install_offer): void

implement platform_install_show (offer) =
  case+ offer of
  | $BAPP.InstallOffered() => ui_show("menu-install", true)
  | $BAPP.InstallWithdrawn() => ui_show("menu-install", false)

(* The offer, as it is now *)
fn _install_now (): $BAPP.install_offer =
  if $BAPP.install_prompt_available() then $BAPP.InstallOffered() else $BAPP.InstallWithdrawn()

(* Install Quire clicked: the browser's offer shown. How it ends is the
   browser's to show; the offer is used up either way (bridge's listener
   withdraws it) *)
#pub fn platform_install (): void

(* The text of an answer is the platform's own wording, not shown: freed *)
fn _install_text_drop (text: $R.option([n:nat] $BD.dblob(n))): void =
  case+ text of
  | ~$R.some(blob) => $BD.blob_free(blob)
  | ~$R.none() => ()

implement platform_install () =
  $P.finish<$BAPP.install_answer>($BAPP.install_prompt_answer(), llam(answer) =>
    case+ answer of
    | ~$BAPP.InstallAnswerAccepted() => ()
    | ~$BAPP.InstallAnswerDismissed() => ()
    | ~$BAPP.InstallAnswerNoOffer() => platform_install_show(_install_now())
    | ~$BAPP.InstallAnswerRejected(text) => let
        val () = _install_text_drop(text)
      in platform_install_show(_install_now()) end
    | ~$BAPP.InstallAnswerThrown(text) => let
        val () = _install_text_drop(text)
      in platform_install_show(_install_now()) end
    | ~$BAPP.InstallAnswerOdd(text) => _install_text_drop(text)
    | ~$BAPP.InstallAnswerUnexpected(_) => platform_install_show(_install_now()))

(* ============================================================
   Keeping the storage
   ============================================================ *)

(* Whether the browser keeps what the app stores, as last found *)
datatype kept =
  | KeptUnknown     (* not asked yet, or it cannot be made persistent here *)
  | KeptPersisted   (* kept until the reader removes it *)
  | KeptAtRisk      (* the browser may clear it *)

(* Settings' line under Backup says it, in a browser: the Android app's
   storage is its own, kept until the app is removed, so there it says
   nothing (quire#333) *)
fn _kept_show (state: kept): void =
  case+ state of
  | KeptUnknown() => ui_show("settings-storage", false)
  | KeptPersisted() =>
    if $BAPP.is_native_platform() then ui_show("settings-storage", false)
    else let
      val () = ui_text("settings-storage", "This browser keeps your books until you remove them.")
    in ui_show("settings-storage", true) end
  | KeptAtRisk() =>
    if $BAPP.is_native_platform() then ui_show("settings-storage", false)
    else let
      val () = ui_text_long("settings-storage", "This browser may clear your books when it runs short of space. Installing Quire makes that less likely. Keep your EPUB files: a backup holds your places, notes and settings, not the books.")
    in ui_show("settings-storage", true) end

(* The text an answer kept (a refusal's error, an odd answer): nothing here
   shows it, so it is freed *)
fn _kept_free_text (text: $R.option([n:nat] $BD.dblob(n))): void =
  case+ text of
  | ~$R.some(blob) => $BD.blob_free(blob)
  | ~$R.none() => ()

(* Each answer of the platform is its own: only its yes and its no say
   anything about the storage. A call that was rejected or threw, an answer
   that is no boolean and a code the bridge never gives leave the line as
   it was found (unknown): the storage is not claimed kept or at risk *)
fn _kept_of (answer: $STORE.persist_answer): kept =
  case+ answer of
  | ~$STORE.PersistKept() => KeptPersisted()
  | ~$STORE.PersistNotKept() => KeptAtRisk()
  | ~$STORE.PersistRefused(text) => let val () = _kept_free_text(text) in KeptUnknown() end
  | ~$STORE.PersistAnswerOdd(text) => let val () = _kept_free_text(text) in KeptUnknown() end
  | ~$STORE.PersistUnexpected(_) => KeptUnknown()

(* Whether the platform is asked at all: not in the app, whose library, settings and annotations are files of its own storage
   (keyword: kv-store, quire#1458), which the device does not evict, and whose WebView answers false to the question (bridge's
   storage_available, quire#1449) *)
fn _asking (): bool = if $BAPP.is_native_platform() then false else $STORE.storage_available()

(* Whether persistence has been asked for in this run *)
datatype asked = NotAsked | Asked

val _asked = ref<asked>(NotAsked())

(* A book was imported: the storage is asked to be kept, the first time
   in this run *)
#pub fn platform_keep_storage (): void

implement platform_keep_storage () =
  case+ !_asked of
  | Asked() => ()
  | NotAsked() =>
    if ~(_asking()) then ()
    else let
      val () = !_asked := Asked()
    in $P.finish<$STORE.persist_answer>($STORE.storage_persist_answer(), llam(outcome) => _kept_show(_kept_of(outcome))) end

(* ============================================================
   Startup
   ============================================================ *)

(* What the platform offers now: Install Quire while there is an offer,
   and whether the storage is kept, without asking *)
#pub fn platform_start (): void

implement platform_start () = let
  val () = platform_install_show(_install_now())
  val () = _kept_show(KeptUnknown())
in
  if ~(_asking()) then ()
  else $P.finish<$STORE.persist_answer>($STORE.storage_persisted_answer(), llam(outcome) => _kept_show(_kept_of(outcome)))
end

end (* #target wasm *)
