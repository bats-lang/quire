(* look -- which look the page wears: Material or Apple's HIG, chosen once
   from what bridge reads of the platform (quire#688, keyword: platform look) *)

(* The rule is the table in `look_of`: the app shell (a WebView of Android, a
   WKWebView of iOS) and anything bridge cannot tell is Material; in a browser
   every system that is Apple's but a Mac is HIG on iOS and iPadOS (every
   browser there draws with WebKit) and on a Mac Safari and Firefox, never
   Chrome; the rest is Material. The look is a typed value matched with case+,
   so a platform with no look does not type-check, and nothing else decides it.
   Only the choice is made here: each look's own rules follow in tickets of their
   own (.claude/rules/interface.md, "The look"). *)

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

(* A Mac: Safari (WebKit) and Firefox (Gecko) are HIG, Chrome and the other
   Blink browsers are Material; an engine nobody knows is Material *)
fn _mac_look (engine: look_engine): look =
  case+ engine of
  | LookEngineBlink() => Material()
  | LookEngineWebKit() => Hig()
  | LookEngineGecko() => Hig()
  | LookEngineUnexpected() => Material()

(* A page in a browser: the system decides, the engine only on a Mac *)
fn _browser_look (engine: look_engine, os: look_os): look =
  case+ os of
  | LookOsAndroid() => Material()
  | LookOsIos() => Hig()
  | LookOsIpadOs() => Hig()
  | LookOsMacOs() => _mac_look(engine)
  | LookOsWindows() => Material()
  | LookOsLinux() => Material()
  | LookOsChromeOs() => Material()
  | LookOsUnexpected() => Material()

(* The look of a platform: the whole table, every shell and every browser's
   system written out (no wildcard), so a new case is a compile error here *)
#pub fn look_of (engine: look_engine, os: look_os, shell: look_shell): look

implement look_of (engine, os, shell) =
  case+ shell of
  | LookShellBrowser() => _browser_look(engine, os)
  | LookShellApp() => Material()
  | LookShellWebView() => Material()
  | LookShellUnexpected() => Material()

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

(* The look of the page it runs in. With no navigator each read of bridge
   comes back as its own Unexpected (bridge's platform_fact catches the throw
   and says it), so the table answers Material: no separate check is made *)
#pub fn look_read (): look

implement look_read () =
  case+ $PL.platform_read() of
  | ~$PL.PlatformIs(engine, os, shell) =>
    look_of(_engine_class(engine), _os_class(os), _shell_class(shell))

(* The look is chosen once, as the app starts: the root says it (data-look),
   and the rules of a look are written against it *)
#pub fn look_start (): void

implement look_start () = ui_attr("bats-root", ALook, look_name(look_read()))

(* fixture: look-of *)

end (* #target wasm *)
