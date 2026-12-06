(* look -- which look the page wears: Material or Apple's HIG, chosen from
   what bridge reads of the platform and the reader's Design setting
   (quire#688, quire#1334, keyword: platform look) *)

(* The rule is the table in `look_of`, quire#688's rows: the app shell (a
   WebView of Android, a WKWebView of iOS) and anything bridge cannot tell is
   Material; in a browser, iOS and iPadOS are HIG in WebKit (every iOS browser
   draws with it) and Material in any other engine, a Mac is HIG in Safari
   (WebKit) and Firefox (Gecko) and Material in Chrome (Blink); the rest is
   Material. The reader's Design setting (Device, Material, Apple) is
   look_of's first argument, so the setting is one more column of the one
   table, not a second place that decides. The look is a typed value matched
   with case+, so a platform with no look does not type-check. Only the
   choice is made here: each look's own rules follow in quire#1335. *)

#target wasm begin

#include "share/atspre_staload.hats"

staload "ui.sats"
staload PL = "wasm.bats-packages.dev/bridge/src/platform.sats"

(* The two looks *)
#pub datatype look = Material | Hig

(* What bridge read, without the texts it keeps for the unexpected: a look
   needs only which case it was *)
#pub datatype look_engine =
  | LookEngineBlink
  | LookEngineWebKit
  | LookEngineGecko
  | LookEngineUnexpected

#pub datatype look_os =
  | LookOsAndroid
  | LookOsIos
  | LookOsIpadOs
  | LookOsMacOs
  | LookOsWindows
  | LookOsLinux
  | LookOsChromeOs
  | LookOsUnexpected

#pub datatype look_shell =
  | LookShellBrowser
  | LookShellApp
  | LookShellWebView
  | LookShellUnexpected

(* What the reader chose in Settings, Design: the device's look (the
   table), or one look whatever the device *)
#pub datatype look_choice = LookAsDevice | LookAlwaysMaterial | LookAlwaysHig

(* An iPhone or an iPad: WebKit is HIG. That is Safari, and Chrome and
   Firefox there too, which draw with WebKit (bridge reads CriOS/ and FxiOS/
   as WebKit): the research's choice in quire#688, keyed on engine and system
   as Ionic keys on the device, where the owner's table says Chrome on any
   system is Material; bridge reads no brand to follow that. An engine read
   as Blink or Gecko there is Material, the brand's own row of the owner's
   table, and one nobody knows is Material *)
fn _apple_mobile_look (engine: look_engine): look =
  case+ engine of
  | LookEngineBlink() => Material()
  | LookEngineWebKit() => Hig()
  | LookEngineGecko() => Material()
  | LookEngineUnexpected() => Material()

(* A Mac: Safari (WebKit) and Firefox (Gecko) are HIG, Chrome and the other
   Blink browsers are Material; an engine nobody knows is Material *)
fn _mac_look (engine: look_engine): look =
  case+ engine of
  | LookEngineBlink() => Material()
  | LookEngineWebKit() => Hig()
  | LookEngineGecko() => Hig()
  | LookEngineUnexpected() => Material()

(* A page in a browser: the system and, on Apple's systems, the engine *)
fn _browser_look (engine: look_engine, os: look_os): look =
  case+ os of
  | LookOsAndroid() => Material()
  | LookOsIos() => _apple_mobile_look(engine)
  | LookOsIpadOs() => _apple_mobile_look(engine)
  | LookOsMacOs() => _mac_look(engine)
  | LookOsWindows() => Material()
  | LookOsLinux() => Material()
  | LookOsChromeOs() => Material()
  | LookOsUnexpected() => Material()

(* The device's look: every shell and every browser's system written out *)
fn _device_look (engine: look_engine, os: look_os, shell: look_shell): look =
  case+ shell of
  | LookShellBrowser() => _browser_look(engine, os)
  | LookShellApp() => Material()
  | LookShellWebView() => Material()
  | LookShellUnexpected() => Material()

(* The look: the whole table, the reader's choice first, no wildcard
   anywhere in it, so a new case is a compile error here *)
#pub fn look_of (choice: look_choice, engine: look_engine, os: look_os, shell: look_shell): look

implement look_of (choice, engine, os, shell) =
  case+ choice of
  | LookAsDevice() => _device_look(engine, os, shell)
  | LookAlwaysMaterial() => Material()
  | LookAlwaysHig() => Hig()

(* The root's data-look: the look as a word *)
#pub fn look_name (the_look: look): [name_len:pos | name_len < 256] string name_len

implement look_name (the_look) =
  case+ the_look of
  | Material() => "material"
  | Hig() => "hig"

fn _engine_class (engine: $PL.engine_reading): look_engine =
  case+ engine of
  | ~$PL.EngineBlink() => LookEngineBlink()
  | ~$PL.EngineWebKit() => LookEngineWebKit()
  | ~$PL.EngineGecko() => LookEngineGecko()
  | ~$PL.EngineUnexpected(_, fact) => let
      val () = $PL.platform_fact_free(fact)
    in LookEngineUnexpected() end

fn _os_class (os: $PL.os_reading): look_os =
  case+ os of
  | ~$PL.OsAndroid() => LookOsAndroid()
  | ~$PL.OsIos() => LookOsIos()
  | ~$PL.OsIpadOs() => LookOsIpadOs()
  | ~$PL.OsMacOs() => LookOsMacOs()
  | ~$PL.OsWindows() => LookOsWindows()
  | ~$PL.OsLinux() => LookOsLinux()
  | ~$PL.OsChromeOs() => LookOsChromeOs()
  | ~$PL.OsUnexpected(_, agent, agent_platform, navigator_platform, touch) => let
      val () = $PL.platform_fact_free(agent)
      val () = $PL.platform_fact_free(agent_platform)
      val () = $PL.platform_fact_free(navigator_platform)
      val () = $PL.platform_fact_free(touch)
    in LookOsUnexpected() end

fn _shell_class (shell: $PL.shell_reading): look_shell =
  case+ shell of
  | ~$PL.ShellBrowser() => LookShellBrowser()
  | ~$PL.ShellApp(_) => LookShellApp()
  | ~$PL.ShellWebView() => LookShellWebView()
  | ~$PL.ShellUnexpected(_, fact) => let
      val () = $PL.platform_fact_free(fact)
    in LookShellUnexpected() end

(* The look of the page it runs in, for the reader's choice. With no
   navigator each read of bridge comes back as its own Unexpected (bridge's
   platform_fact catches the throw and says it), so the table answers
   Material. The platform is read again at each call: a few of navigator's
   values, at a change of the settings *)
fn _look_read (choice: look_choice): look =
  case+ $PL.platform_read() of
  | ~$PL.PlatformIs(engine, os, shell) =>
    look_of(choice, _engine_class(engine), _os_class(os), _shell_class(shell))

(* The look shown: the root says it (data-look), and the rules of a look are
   written against it. A data attribute and not a class: the root's class is
   the theme's, written whole at each change of the theme (settings.bats,
   _apply_theme), and the look is not the theme's to know *)
#pub fn look_show (choice: look_choice): void

implement look_show (choice) = ui_attr("bats-root", ALook, look_name(_look_read(choice)))

(* fixture: look-of *)

end (* #target wasm *)
